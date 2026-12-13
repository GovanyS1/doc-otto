import Combine
import DocOttoDiagnostics
import Foundation

// MARK: - Saving layouts

/// Where dashboard layouts are saved and loaded, one layout per Garage vehicle.
///
/// The view model only talks to this protocol. To move saving to Supabase later,
/// write another store with these two functions and pass it to
/// `DashboardViewModel(store:)`. The screen code does not change.
protocol DashboardLayoutStore {
    /// Returns the saved layout for this vehicle, or nil if none was saved.
    func loadLayout(for vehicleID: String?) async throws -> DashboardLayout?
    /// Saves the layout for this vehicle. Throws if saving fails.
    func saveLayout(_ layout: DashboardLayout, for vehicleID: String?) async throws
}

/// Saves layouts on the device (`UserDefaults`), so it works offline.
struct UserDefaultsDashboardLayoutStore: DashboardLayoutStore {
    var defaults: UserDefaults = .standard

    private func key(for vehicleID: String?) -> String {
        "docotto.dashboard.layout.\(vehicleID ?? "no-vehicle")"
    }

    func loadLayout(for vehicleID: String?) async throws -> DashboardLayout? {
        defaults.string(forKey: key(for: vehicleID)).flatMap(DashboardLayout.decode)
    }

    func saveLayout(_ layout: DashboardLayout, for vehicleID: String?) async throws {
        defaults.set(layout.encoded(), forKey: key(for: vehicleID))
    }
}

// MARK: - View model

/// The dashboard's "brain": which layout is saved for the active Garage vehicle,
/// the copy being edited, and the sample readings. `LiveDataView` draws whatever
/// is in here and calls these functions when buttons are tapped.
///
/// Real sensor values stay in `ScanViewModel` (`readings`, `sensors`, `isLive`).
@MainActor
final class DashboardViewModel: ObservableObject {
    /// The Garage vehicle whose layout is shown (nil if the Garage is empty).
    @Published private(set) var vehicleID: String?
    /// The layout last saved for that vehicle.
    @Published private(set) var savedLayout: DashboardLayout = .standard
    /// The copy being edited. nil means we are NOT in edit mode.
    @Published private(set) var draftLayout: DashboardLayout?
    @Published private(set) var isLoading = true
    @Published private(set) var isSaving = false
    /// Synthetic values shown, clearly labeled, while no adapter is monitoring.
    @Published private(set) var sampleValues: [LivePID: Double]
    /// Set to true to show the "Discard unsaved layout changes?" alert.
    @Published var showDiscardAlert = false
    /// A short message shown at the bottom of the screen, such as "Layout saved".
    @Published private(set) var message: String?

    private let store: DashboardLayoutStore
    private var samples: DashboardSampleReadings
    private var loadTask: Task<Void, Never>?
    private var hasSelectedVehicle = false

    init(store: DashboardLayoutStore = UserDefaultsDashboardLayoutStore()) {
        var generator = DashboardSampleReadings()
        self.store = store
        self.sampleValues = generator.next()
        self.samples = generator
    }

    var isEditing: Bool { draftLayout != nil }
    var hasUnsavedChanges: Bool { draftLayout.map { $0 != savedLayout } ?? false }
    /// What the screen shows: the draft while editing, otherwise the saved layout.
    var layoutOnScreen: DashboardLayout { draftLayout ?? savedLayout }

    // MARK: Vehicle

    /// Called when the Live tab appears and whenever the active Garage vehicle changes.
    func selectVehicle(_ id: String?) {
        guard !hasSelectedVehicle || id != vehicleID else { return }
        hasSelectedVehicle = true
        if isEditing {
            draftLayout = nil
            showDiscardAlert = false
            message = "You switched cars, so unsaved layout changes were discarded."
        }
        vehicleID = id
        loadLayout()
    }

    private func loadLayout() {
        let vehicleID = self.vehicleID
        isLoading = true
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            guard let self else { return }
            var loaded: DashboardLayout?
            var failed = false
            do {
                loaded = try await self.store.loadLayout(for: vehicleID)
            } catch {
                failed = true
            }
            // If the car changed while this was loading, ignore this result.
            guard !Task.isCancelled, vehicleID == self.vehicleID else { return }
            // No saved layout yet (or loading failed): use the default preset.
            self.savedLayout = loaded ?? .standard
            self.isLoading = false
            if failed {
                self.message = "Couldn't load your saved layout, so the default is shown."
            }
        }
    }

    // MARK: Edit mode

    func startEditing() {
        guard !isLoading, !isEditing else { return }
        draftLayout = savedLayout
    }

    func moveEarlier(_ sensor: LivePID) { draftLayout?.moveEarlier(sensor) }

    func moveLater(_ sensor: LivePID) { draftLayout?.moveLater(sensor) }

    func toggleSize(_ sensor: LivePID) { draftLayout?.toggleSize(sensor) }

    func addWidget(_ sensor: LivePID) { draftLayout?.add(sensor) }

    func removeWidget(_ sensor: LivePID) {
        guard let draft = draftLayout else { return }
        guard draft.canRemoveWidget else {
            message = "Your dashboard needs at least one widget."
            return
        }
        draftLayout?.remove(sensor)
    }

    func applyPreset(_ preset: DashboardLayout) {
        guard isEditing else { return }
        draftLayout = preset
    }

    func saveLayout() {
        guard let draft = draftLayout, !isSaving else { return }
        let vehicleID = self.vehicleID
        isSaving = true
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.store.saveLayout(draft, for: vehicleID)
                // Only update the screen if the same car is still selected.
                if vehicleID == self.vehicleID {
                    self.savedLayout = draft
                    self.draftLayout = nil
                    self.message = "Layout saved"
                }
            } catch {
                // Stay in edit mode so the user doesn't lose their changes.
                self.message = "Couldn't save your layout. Please try again."
            }
            self.isSaving = false
        }
    }

    /// Use Case #12, extension 7a: ask before throwing away unsaved changes.
    func cancelEditing() {
        guard isEditing, !isSaving else { return }
        if hasUnsavedChanges {
            showDiscardAlert = true
        } else {
            draftLayout = nil
        }
    }

    func discardChanges() {
        draftLayout = nil
        showDiscardAlert = false
    }

    func clearMessage() {
        message = nil
    }

    // MARK: Sample readings

    /// Refreshes `sampleValues` once per second until the calling task is cancelled.
    /// `LiveDataView` runs this from `.task`, which stops it when Live goes away.
    func runSampleReadings() async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            sampleValues = samples.next()
        }
    }
}
