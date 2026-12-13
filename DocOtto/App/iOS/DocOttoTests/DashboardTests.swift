import DocOttoDiagnostics
import XCTest
@testable import DocOtto

/// Tests for the dashboard layout rules and value display (no screen involved).
final class DashboardLayoutTests: XCTestCase {
    private let three = DashboardLayout(widgets: [
        DashboardWidget(sensor: .speed),
        DashboardWidget(sensor: .rpm),
        DashboardWidget(sensor: .coolant),
    ])

    func testStandardLayoutHasAtLeastFiveWidgets() {
        // Phase 2 deliverable: "customizable dashboard with 5+ widgets".
        XCTAssertGreaterThanOrEqual(DashboardLayout.standard.widgets.count, 5)
    }

    func testMoveEarlierSwapsWithThePreviousWidget() {
        var layout = three
        layout.moveEarlier(.rpm)
        XCTAssertEqual(layout.widgets.map(\.sensor), [.rpm, .speed, .coolant])
    }

    func testMovingPastEitherEndChangesNothing() {
        var layout = three
        layout.moveEarlier(.speed)
        layout.moveLater(.coolant)
        XCTAssertEqual(layout, three)
    }

    func testRemoveAndAddUpdateHiddenSensors() {
        var layout = three
        layout.remove(.rpm)
        XCTAssertNil(layout.position(of: .rpm))
        XCTAssertTrue(layout.hiddenSensors.contains(.rpm))

        layout.add(.rpm)
        XCTAssertEqual(layout.widgets.last?.sensor, .rpm)
        XCTAssertFalse(layout.hiddenSensors.contains(.rpm))
        XCTAssertEqual(layout.hiddenSensors.count, LivePID.allCases.count - 3)
    }

    func testTheLastWidgetCannotBeRemoved() {
        var layout = DashboardLayout(widgets: [DashboardWidget(sensor: .speed)])
        XCTAssertFalse(layout.canRemoveWidget)
        layout.remove(.speed)
        XCTAssertEqual(layout.widgets.map(\.sensor), [.speed])
    }

    func testToggleSizeOnlyChangesThatWidget() {
        var layout = three
        layout.toggleSize(.rpm)
        XCTAssertEqual(layout.widgets.map(\.size), [.small, .large, .small])
        layout.toggleSize(.rpm)
        XCTAssertEqual(layout, three)
    }

    func testRowsPairSmallWidgetsAndGiveLargeOnesTheirOwnRow() {
        XCTAssertEqual(three.rows.map { $0.widgets.map(\.sensor) }, [[.speed, .rpm], [.coolant]])

        var layout = three
        layout.toggleSize(.rpm) // speed (small), rpm (large), coolant (small)
        XCTAssertEqual(layout.rows.map { $0.widgets.map(\.sensor) }, [[.speed], [.rpm], [.coolant]])
    }

    func testEncodeUsesPIDNumbersAndDecodesBack() {
        var layout = three
        layout.toggleSize(.coolant)
        XCTAssertEqual(layout.encoded(), "0D:small,0C:small,05:large")
        XCTAssertEqual(DashboardLayout.decode(layout.encoded()), layout)
    }

    func testDecodeSkipsUnknownAndDuplicateEntriesAndRejectsGarbage() {
        let decoded = DashboardLayout.decode("0D:large,FF:small,0C,0D:small")
        XCTAssertEqual(decoded?.widgets, [
            DashboardWidget(sensor: .speed, size: .large),
            DashboardWidget(sensor: .rpm),
        ])
        XCTAssertNil(DashboardLayout.decode(""))
        XCTAssertNil(DashboardLayout.decode("not a layout"))
    }

    func testUnsupportedAndMissingValuesShowADash() {
        let format: (Double) -> String = { "\($0)" }
        let unsupported = DashboardValues.display(for: .rpm, value: 900, isSupported: false, format: format)
        XCTAssertEqual(unsupported.text, "—")
        XCTAssertEqual(unsupported.status, .unsupported)

        let missing = DashboardValues.display(for: .rpm, value: nil, isSupported: true, format: format)
        XCTAssertEqual(missing.text, "—")
        XCTAssertEqual(missing.status, .unavailable)
    }

    func testHotCoolantIsAWarning() {
        let format: (Double) -> String = { "\(Int($0))°C" }
        let hot = DashboardValues.display(for: .coolant, value: 115, isSupported: true, format: format)
        let fine = DashboardValues.display(for: .coolant, value: 90, isSupported: true, format: format)
        XCTAssertEqual(hot.status, .warning)
        XCTAssertEqual(hot.text, "115°C")
        XCTAssertEqual(fine.status, .normal)
    }

    func testSampleReadingsCoverEverySensor() {
        var samples = DashboardSampleReadings()
        let values = samples.next()
        XCTAssertEqual(Set(values.keys), Set(LivePID.allCases))
    }
}

/// Keeps layouts in memory so tests don't touch the real saved data.
private final class InMemoryDashboardLayoutStore: DashboardLayoutStore {
    struct SaveFailed: Error {}

    var layouts: [String: DashboardLayout] = [:]
    var failSaves = false

    func loadLayout(for vehicleID: String?) async throws -> DashboardLayout? {
        layouts[vehicleID ?? "none"]
    }

    func saveLayout(_ layout: DashboardLayout, for vehicleID: String?) async throws {
        if failSaves { throw SaveFailed() }
        layouts[vehicleID ?? "none"] = layout
    }
}

/// Tests for edit mode, saving and per-vehicle layouts in the view model.
@MainActor
final class DashboardViewModelTests: XCTestCase {
    private func waitFor(
        _ condition: @escaping @MainActor () -> Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        let deadline = Date().addingTimeInterval(2)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTAssertTrue(condition(), "Operation did not settle", file: file, line: line)
    }

    private func loadedModel(
        store: InMemoryDashboardLayoutStore,
        vehicle: String = "car-a"
    ) async throws -> DashboardViewModel {
        let model = DashboardViewModel(store: store)
        model.selectVehicle(vehicle)
        try await waitFor { !model.isLoading }
        return model
    }

    func testVehicleWithNoSavedLayoutShowsTheStandardPreset() async throws {
        let model = try await loadedModel(store: InMemoryDashboardLayoutStore())
        XCTAssertEqual(model.savedLayout, .standard)
        XCTAssertFalse(model.isEditing)
    }

    func testEachVehicleKeepsItsOwnLayout() async throws {
        let store = InMemoryDashboardLayoutStore()
        let model = try await loadedModel(store: store)

        model.startEditing()
        model.removeWidget(.speed)
        model.saveLayout()
        try await waitFor { !model.isEditing }

        XCTAssertNil(store.layouts["car-a"]?.position(of: .speed))
        XCTAssertEqual(model.message, "Layout saved")

        model.selectVehicle("car-b")
        try await waitFor { !model.isLoading }
        XCTAssertEqual(model.savedLayout, .standard)

        model.selectVehicle("car-a")
        try await waitFor { !model.isLoading }
        XCTAssertNil(model.savedLayout.position(of: .speed))
    }

    func testSwitchingVehiclesWhileEditingDiscardsTheDraft() async throws {
        let model = try await loadedModel(store: InMemoryDashboardLayoutStore())
        model.startEditing()
        model.toggleSize(.speed)

        model.selectVehicle("car-b")
        XCTAssertFalse(model.isEditing)
        XCTAssertNotNil(model.message)
        try await waitFor { !model.isLoading }
        XCTAssertEqual(model.vehicleID, "car-b")
    }

    func testCancelWithChangesAsksBeforeDiscarding() async throws {
        let model = try await loadedModel(store: InMemoryDashboardLayoutStore())
        model.startEditing()
        model.toggleSize(.speed)

        model.cancelEditing()
        XCTAssertTrue(model.showDiscardAlert)
        XCTAssertTrue(model.isEditing)

        model.discardChanges()
        XCTAssertFalse(model.isEditing)
        XCTAssertEqual(model.layoutOnScreen, .standard)
    }

    func testCancelWithoutChangesLeavesEditModeRightAway() async throws {
        let model = try await loadedModel(store: InMemoryDashboardLayoutStore())
        model.startEditing()
        model.cancelEditing()
        XCTAssertFalse(model.showDiscardAlert)
        XCTAssertFalse(model.isEditing)
    }

    func testFailedSaveKeepsTheUserInEditMode() async throws {
        let store = InMemoryDashboardLayoutStore()
        store.failSaves = true
        let model = try await loadedModel(store: store)

        model.startEditing()
        model.addWidget(.oil)
        model.saveLayout()
        try await waitFor { !model.isSaving }

        XCTAssertTrue(model.isEditing)
        XCTAssertEqual(model.savedLayout, .standard)
        XCTAssertEqual(model.message, "Couldn't save your layout. Please try again.")
    }

    func testRemovingTheLastWidgetShowsAMessage() async throws {
        let store = InMemoryDashboardLayoutStore()
        store.layouts["car-a"] = DashboardLayout(widgets: [DashboardWidget(sensor: .speed)])
        let model = try await loadedModel(store: store)

        model.startEditing()
        model.removeWidget(.speed)
        XCTAssertEqual(model.layoutOnScreen.widgets.map(\.sensor), [.speed])
        XCTAssertEqual(model.message, "Your dashboard needs at least one widget.")
    }
}
