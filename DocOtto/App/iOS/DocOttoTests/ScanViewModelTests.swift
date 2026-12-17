import XCTest
import DocOttoDiagnostics
@testable import DocOtto

@MainActor
final class ScanViewModelTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let suite = "DocOttoTests.\(UUID().uuidString)"
        return UserDefaults(suiteName: suite)!
    }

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

    private func report(_ model: ScanViewModel) throws -> [String: Any] {
        let data = try Data(contentsOf: model.exportReport())
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func useManualBMW(_ model: ScanViewModel) {
        model.wifiProtocol = .bmwENET
        model.autoDiscoverENET = false
    }

    func testStartsWithoutGuessedEndpointOrDemoResults() {
        let model = ScanViewModel(defaults: defaults())
        XCTAssertEqual(model.host, "")
        XCTAssertEqual(model.phase, .idle)
        XCTAssertNil(model.result)
        XCTAssertFalse(model.isDemo)
        XCTAssertFalse(model.canExport)
    }

    func testRealScanReturnsCodesAndExportsTheEndpointAndMasks() async throws {
        let mock = TestTransport(faults: [0x59, 0x02, 0x08, 0x12, 0x34, 0x56, 0x08])
        let model = ScanViewModel(defaults: defaults(), transportFactory: { _, _ in mock })
        useManualBMW(model)
        model.host = "192.168.4.1"
        model.startScan()
        try await waitFor { !model.isScanning }
        XCTAssertEqual(model.phase, .partial)
        XCTAssertEqual(model.scanDetails?.unavailableCategories, ["Pending"])
        XCTAssertEqual(model.scanDetails?.categories.map(\.countText), ["Unavailable", "1"])
        XCTAssertEqual(model.history.sessions.first?.codes, ["123456"])
        XCTAssertEqual(model.result?.vin, "00000000000000002")
        XCTAssertEqual(model.result?.faultRead.faults.first?.code, "123456")
        XCTAssertTrue(mock.closed)
        let json = try report(model)
        XCTAssertEqual(json["source"] as? String, "vehicle")
        XCTAssertEqual(json["host"] as? String, "192.168.4.1")
        XCTAssertEqual(json["evaluated_status_mask_hex"] as? String, "08")
        XCTAssertEqual(json["unavailable_status_mask_hex"] as? String, "04")
        XCTAssertEqual(json["dtc_status"] as? String, "partial")
        XCTAssertEqual(json["unavailable_categories"] as? [String], ["Pending"])
        XCTAssertEqual(json["phase"] as? String, "partial")
    }

    func testFailedRescanClearsSuccessAndExportsUnknownNotAnEmptyList() async throws {
        var attempt = 0
        let model = ScanViewModel(defaults: defaults(), transportFactory: { _, _ in
            attempt += 1
            return TestTransport(faults: [0x59, 0x02, 0xFF], failure: attempt == 2 ? .timeout : nil)
        })
        useManualBMW(model)
        model.host = "192.168.4.1"
        model.startScan()
        try await waitFor { !model.isScanning }
        XCTAssertEqual(model.result?.faultRead.faults.count, 0)
        let empty = try report(model)
        XCTAssertEqual((empty["faults"] as? [Any])?.count, 0)
        XCTAssertEqual(empty["dtc_status"] as? String, "success")

        model.startScan()
        XCTAssertNil(model.result, "A previous clean scan must disappear immediately.")
        try await waitFor { !model.isScanning }
        XCTAssertEqual(model.phase, .failed)
        XCTAssertNil(model.result)
        let failed = try report(model)
        XCTAssertTrue(failed["faults"] is NSNull)
        XCTAssertEqual(failed["dtc_status"] as? String, "unknown")
        XCTAssertEqual(failed["phase"] as? String, "failed")
        XCTAssertEqual(model.history.sessions.first?.details?.phase, .failed)
        XCTAssertEqual(model.history.sessions.first?.details?.categories.map(\.status), [.notAttempted, .notAttempted])
        XCTAssertNil(failed["obd_modes"])
        XCTAssertEqual((failed["category_status"] as? [String: String])?["Pending"], "not_attempted")
        XCTAssertFalse((failed["errors"] as? [String] ?? []).isEmpty)
    }

    func testInvalidEndpointClearsPreviousResultWithoutCreatingTransport() async throws {
        var creations = 0
        let model = ScanViewModel(defaults: defaults(), transportFactory: { _, _ in
            creations += 1
            return TestTransport()
        })
        useManualBMW(model)
        model.host = "192.168.4.1"
        model.startScan()
        try await waitFor { !model.isScanning }
        XCTAssertNotNil(model.result)
        model.host = "https://example.com"
        model.startScan()
        XCTAssertEqual(model.phase, .failed)
        XCTAssertNil(model.result)
        XCTAssertEqual(creations, 1)
        XCTAssertTrue(try report(model)["faults"] is NSNull)
    }

    func testCancelClosesTransportAndLateEventsCannotResurrectTheScan() async throws {
        let mock = GatedTransport()
        var callback: ((WireEvent) -> Void)?
        let model = ScanViewModel(defaults: defaults(), transportFactory: { _, onEvent in
            callback = onEvent
            return mock
        })
        useManualBMW(model)
        model.host = "192.168.4.1"
        model.startScan()
        try await waitFor { mock.openStarted }
        model.cancel()
        XCTAssertTrue(mock.closed)
        XCTAssertEqual(model.phase, .cancelled)
        XCTAssertNil(model.result)
        XCTAssertFalse(model.isScanning)
        let count = model.events.count
        callback?(try wireEvent("late callback"))
        XCTAssertEqual(model.events.count, count)
        XCTAssertEqual(model.history.sessions.count, 1)
        XCTAssertEqual(model.history.sessions.first?.details?.phase, .cancelled)
        XCTAssertNil(model.history.sessions.first?.details?.vehicle?.profileID)
        XCTAssertEqual(try report(model)["phase"] as? String, "cancelled")
        mock.release()
        try await Task.sleep(nanoseconds: 5_000_000)
        XCTAssertEqual(model.phase, .cancelled)
        XCTAssertNil(model.result)
        XCTAssertTrue(try report(model)["faults"] is NSNull)
    }

    func testOldRunCannotOverwriteNewRunAfterCancellation() async throws {
        let old = GatedTransport()
        var attempts = 0
        let model = ScanViewModel(defaults: defaults(), transportFactory: { _, _ in
            attempts += 1
            return attempts == 1 ? old : TestTransport()
        })
        useManualBMW(model)
        model.host = "192.168.4.1"
        model.startScan()
        try await waitFor { old.openStarted }
        model.cancel()
        model.startScan()
        try await waitFor { !model.isScanning }
        XCTAssertEqual(model.phase, .complete)
        let result = model.result
        old.release()
        try await Task.sleep(nanoseconds: 5_000_000)
        XCTAssertEqual(model.phase, .complete)
        XCTAssertEqual(model.result, result)
    }

    func testActiveRunFreezesEndpointAndRejectsOverlappingScans() async throws {
        let gated = GatedTransport()
        var configuredHosts: [String] = []
        let model = ScanViewModel(defaults: defaults(), transportFactory: { configuration, _ in
            configuredHosts.append(configuration.host)
            return gated
        })
        useManualBMW(model)
        model.host = "192.168.4.1"
        model.startScan()
        try await waitFor { gated.openStarted }
        model.host = "192.168.4.2"
        model.startScan()
        model.startDemo()
        XCTAssertEqual(configuredHosts, ["192.168.4.1"])
        XCTAssertFalse(model.isDemo)
        gated.release()
        try await waitFor { !model.isScanning }
        XCTAssertEqual(model.phase, .complete)
        XCTAssertEqual(model.endpointHost, "192.168.4.1")
        XCTAssertEqual(try report(model)["host"] as? String, "192.168.4.1")
        XCTAssertEqual(model.host, "192.168.4.2")
    }

    func testDemoModeRunsScanAndLiveWithoutHardware() async throws {
        let storage = defaults()
        let model = ScanViewModel(defaults: storage, demoDelayNanoseconds: 0, channelFactory: { _ in
            XCTFail("Demo must bypass the adapter")
            throw DiagnosticError.disconnected
        })
        useManualBMW(model)
        XCTAssertFalse(model.demoMode)
        XCTAssertFalse(model.hasConnection)
        model.setDemoMode(true)
        model.startScan()
        model.setDemoMode(false)
        XCTAssertTrue(model.demoMode)
        try await waitFor { !model.isScanning }
        XCTAssertEqual(model.phase, .complete)
        XCTAssertEqual(model.genericResult?.codes.map(\.code), ["P0133", "P0420"])
        XCTAssertNil(model.scanDetails?.vehicle)
        XCTAssertTrue(model.history.sessions.isEmpty)
        XCTAssertEqual(try report(model)["source"] as? String, "demo")

        model.startLive()
        try await waitFor { model.readings.count == LivePID.allCases.count }
        XCTAssertEqual(model.sensors, LivePID.allCases)
        let first = try XCTUnwrap(model.readings[.rpm]?.value)
        try await waitFor { model.readings[.rpm]?.value != first }
        XCTAssertTrue(model.isLive)
        XCTAssertNil(model.liveError)

        model.stopLive()
        XCTAssertFalse(model.isLive)
        XCTAssertTrue(model.demoMode, "Stopping monitoring must not exit Demo mode.")
        XCTAssertTrue(model.sensors.isEmpty)
        XCTAssertTrue(model.readings.isEmpty)
        model.startLive()
        try await waitFor { model.readings[.rpm] != nil }
        XCTAssertTrue(model.isLive)

        model.setDemoMode(false)
        XCTAssertFalse(model.isLive)
        XCTAssertTrue(model.readings.isEmpty)
        XCTAssertNil(model.scanDetails)
        XCTAssertFalse(model.isDemo)
        XCTAssertEqual(model.wifiProtocol, .bmwENET)
        model.startLive()
        XCTAssertNotNil(model.liveError)
    }

    func testDemoNeverCreatesNetworkTransportAndIsExplicitInReport() async throws {
        var creations = 0
        let model = ScanViewModel(defaults: defaults(), demoDelayNanoseconds: 0, transportFactory: { _, _ in
            creations += 1
            return TestTransport()
        })
        model.garage.addVehicle(vin: "00000000000000001")
        model.startDemo()
        XCTAssertTrue(model.isDemo)
        try await waitFor { !model.isScanning }
        XCTAssertEqual(creations, 0)
        XCTAssertEqual(model.phase, .complete)
        XCTAssertEqual(model.genericResult?.codes.map(\.code), ["P0133", "P0420"])
        let json = try report(model)
        XCTAssertEqual(json["source"] as? String, "demo")
        XCTAssertEqual(json["demo"] as? Bool, true)
        XCTAssertTrue(json["host"] is NSNull)
        XCTAssertEqual(json["vehicle_association"] as? String, "demo")
        XCTAssertEqual(json["vin"] as? String, "00000000000000001")
        XCTAssertNil(model.scannedVIN, "A synthetic VIN is never a verified vehicle identity.")
        XCTAssertNil(model.scanDetails?.vehicle)
        XCTAssertTrue(model.history.sessions.first?.sample == true)
        model.reset()
        XCTAssertNil(model.scanDetails)
        XCTAssertEqual(model.phase, .idle)
        XCTAssertNil(model.result)
        XCTAssertFalse(model.isDemo)
        XCTAssertFalse(model.canExport)
    }

    func testLiveOwnsConnectionAndStopsOnBackground() async throws {
        let fake = GenericTestChannel()
        fake.live = true
        let model = ScanViewModel(defaults: defaults(), channelFactory: { _ in fake })
        model.host = "192.168.4.1"
        model.startLive()
        model.startScan()
        XCTAssertFalse(model.isScanning)
        try await waitFor { model.readings[.rpm]?.value == 1726 }
        XCTAssertEqual(model.sensors, [.rpm])
        XCTAssertFalse(fake.commands.contains("ATDPN"), "Fault scan protocol lookup must not change Live.")
        model.suspend()
        XCTAssertTrue(fake.closed)
        XCTAssertFalse(model.isLive)
        XCTAssertTrue(model.readings.isEmpty)
        XCTAssertNil(model.genericResult)
    }

    func testLiveRejectsENETBeforeOpeningChannel() {
        let model = ScanViewModel(defaults: defaults(), channelFactory: { _ in
            XCTFail("Unexpected ELM connection")
            return GenericTestChannel()
        })
        model.wifiProtocol = .bmwENET
        model.startLive()
        XCTAssertFalse(model.isLive)
        XCTAssertNotNil(model.liveError)
    }

    func testGenericWiFiSendsStandardOBDRequestsAndExportsCodes() async throws {
        let fake = GenericTestChannel()
        let model = ScanViewModel(defaults: defaults(), channelFactory: { _ in fake })
        try model.saveConnection(medium: .wifi, wifiProtocol: .standard,
            host: "192.168.4.1", port: "35000", peripheralID: nil, peripheralName: "",
            blePreset: .ffe0, service: "", write: "", notify: "", withResponse: false)
        model.startScan()
        try await waitFor { !model.isScanning }
        XCTAssertEqual(model.phase, .partial)
        XCTAssertEqual(model.genericResult?.storedCodes, ["P0133"])
        XCTAssertEqual(model.scanDetails?.categories.map(\.countText), ["1", "0", "Unavailable"])
        XCTAssertEqual(model.history.sessions.first?.codes, ["P0133"])
        let json = try report(model)
        XCTAssertEqual(json["dtc_status"] as? String, "partial")
        XCTAssertEqual(json["stored_codes"] as? [String], ["P0133"])
        XCTAssertTrue(json["permanent_codes"] is NSNull)
        XCTAssertEqual(json["unavailable_categories"] as? [String], ["Permanent"])
        XCTAssertEqual(try report(model)["transport"] as? String, "Generic SAE J1979 / ELM327")
        XCTAssertEqual(try report(model)["port"] as? Int, 35000)
        XCTAssertTrue(fake.commands.contains("03"))
        XCTAssertFalse(fake.commands.contains("22F190"))
        XCTAssertTrue(fake.closed)
    }

    func testPartialEmptyScanPersistsUnknownCategoriesAndUnidentifiedVehicle() async throws {
        let storage = defaults()
        let fake = GenericTestChannel()
        fake.replies = ["03": "43 00", "07": "NO DATA", "0A": "NO DATA"]
        let model = ScanViewModel(defaults: storage, channelFactory: { _ in fake })
        model.garage.addVehicle(vin: "1HGCM82633A004352")
        model.host = "192.168.4.1"
        model.startScan()
        try await waitFor { !model.isScanning }
        let details = try XCTUnwrap(model.scanDetails)
        XCTAssertEqual(details.phase, .partial)
        XCTAssertEqual(details.phase.title, "Scan partially completed")
        XCTAssertEqual(details.categories.map(\.countText), ["0", "Unavailable", "Unavailable"])
        XCTAssertNil(details.vehicle?.vin)
        XCTAssertNil(details.vehicle?.profileID)
        XCTAssertEqual(ScanHistoryStore(defaults: storage).sessions.first?.details, details)
        let json = try report(model)
        XCTAssertEqual(json["phase"] as? String, "partial")
        XCTAssertEqual(json["stored_codes"] as? [String], [])
        XCTAssertTrue(json["pending_codes"] is NSNull)
        XCTAssertTrue(json["permanent_codes"] is NSNull)
        XCTAssertEqual(json["vehicle_association"] as? String, "unidentified")
    }

    func testCompleteGenericScanWithUnavailableVINIsNotAssignedToCivic() async throws {
        let fake = GenericTestChannel()
        fake.replies = ["03": "43 00", "07": "47 00", "0A": "4A 00"]
        let model = ScanViewModel(defaults: defaults(), channelFactory: { _ in fake })
        model.host = "192.168.4.1"
        model.startScan()
        try await waitFor { !model.isScanning }
        XCTAssertEqual(model.phase, .complete)
        XCTAssertEqual(model.scanDetails?.categories.map(\.countText), ["0", "0", "0"])
        XCTAssertNil(model.scanDetails?.vehicle?.profileID)
        XCTAssertEqual(model.history.sessions.first?.sample, false)
        XCTAssertEqual(try report(model)["dtc_status"] as? String, "success")
    }

    func testEmptyBMWReadWithOnlyPendingSupportedIsNotClean() async throws {
        let mock = TestTransport(faults: [0x59, 0x02, 0x04])
        let model = ScanViewModel(defaults: defaults(), transportFactory: { _, _ in mock })
        useManualBMW(model)
        model.host = "192.168.4.1"
        model.startScan()
        try await waitFor { !model.isScanning }
        XCTAssertEqual(model.phase, .partial)
        XCTAssertEqual(model.scanDetails?.categories.map(\.countText), ["0", "Unavailable"])
        XCTAssertEqual(model.history.sessions.first?.details?.unavailableCategories, ["Confirmed"])
        XCTAssertNil(model.history.sessions.first?.details?.vehicle?.profileID)
        XCTAssertEqual(try report(model)["unavailable_status_mask_hex"] as? String, "08")
    }

    func testBMWScanMatchesOtherVINWithoutRelabellingHistoryOrChangingGarage() async throws {
        let storage = defaults()
        let mock = GatedTransport()
        let model = ScanViewModel(defaults: storage, transportFactory: { _, _ in mock })
        let scannedVIN = "00000000000000002"
        model.garage.addVehicle(vin: scannedVIN)
        let scanned = try XCTUnwrap(model.garage.activeVehicle)
        model.garage.addVehicle(vin: "1HGCM82633A004352")
        let selected = try XCTUnwrap(model.garage.activeVehicle)
        useManualBMW(model)
        model.host = "192.168.4.1"
        model.startScan()
        try await waitFor { mock.openStarted }
        model.garage.select(scanned)
        mock.release()
        try await waitFor { !model.isScanning }
        XCTAssertEqual(model.scanDetails?.vehicle?.mismatch, true, "Compare to selection at scan start.")
        XCTAssertEqual(model.scanDetails?.vehicle?.profileID, scanned.id)
        model.garage.select(selected)
        let saved = try XCTUnwrap(ScanHistoryStore(defaults: storage).sessions.first)
        XCTAssertEqual(saved.details?.vehicle?.vin, scannedVIN)
        XCTAssertEqual(saved.details?.vehicle?.profileID, scanned.id)
        XCTAssertEqual(try report(model)["vin_mismatch"] as? Bool, true)
        XCTAssertEqual(try report(model)["vehicle_association"] as? String, "garage")
        XCTAssertEqual(model.garage.activeVehicle, selected)
    }

    func testGenericKnownVINMatchesActiveProfileAndKeepsCategoryCodes() async throws {
        let fake = GenericTestChannel()
        let vin = "1HGCM82633A004352"
        fake.replies = ["0902": "490201" + vin.utf8.map { String(format: "%02X", $0) }.joined(),
                        "03": "43 01 01 33", "07": "47 01 03 00", "0A": "NO DATA"]
        let model = ScanViewModel(defaults: defaults(), channelFactory: { _ in fake })
        model.garage.addVehicle(vin: vin)
        model.host = "192.168.4.1"
        model.startScan()
        try await waitFor { !model.isScanning }
        let saved = try XCTUnwrap(model.history.sessions.first)
        XCTAssertEqual(saved.details?.vehicle?.profileID, model.garage.activeVehicle?.id)
        XCTAssertEqual(saved.details?.vehicle?.mismatch, false)
        XCTAssertEqual(saved.details?.phase, .partial)
        XCTAssertEqual(saved.details?.categories[1].codes, ["P0300"])
        XCTAssertEqual(saved.codes, ["P0133", "P0300"])
    }

    private func vinReply(_ vin: String) -> String {
        "490201" + vin.utf8.map { String(format: "%02X", $0) }.joined()
    }

    private func genericModel(_ channel: GenericTestChannel, storage: UserDefaults? = nil) -> ScanViewModel {
        let model = ScanViewModel(defaults: storage ?? defaults(), channelFactory: { _ in channel })
        model.host = "192.168.4.1"
        return model
    }

    private func modes(_ json: [String: Any]) throws -> [String: [String: Any]] {
        try XCTUnwrap(json["diagnostic_modes"] as? [String: [String: Any]])
    }

    func testPartialECUCoverageRetainsCodesAndDetailsAcrossReportLogAndHistory() async throws {
        let storage = defaults()
        let fake = GenericTestChannel()
        fake.replies = ["03": "43 01 01 33\r7F 03 12", "07": "7F 07 12\r47 01 03 00", "0A": "NO DATA"]
        let model = genericModel(fake, storage: storage)
        model.startScan()
        try await waitFor { !model.isScanning }
        let details = try XCTUnwrap(model.scanDetails)
        XCTAssertEqual(details.phase, .partial)
        XCTAssertEqual(details.categories.map(\.status), [.partial, .partial, .unavailable])
        XCTAssertEqual(details.categories.map(\.countText), ["1 · Partial", "1 · Partial", "Unavailable"])
        XCTAssertEqual(details.unavailableCategories, ["Permanent"])
        let saved = try XCTUnwrap(ScanHistoryStore(defaults: storage).sessions.first)
        XCTAssertEqual(saved.codes, ["P0133", "P0300"])
        XCTAssertEqual(saved.details, details)
        let explanation = try XCTUnwrap(details.categories[1].detail)
        XCTAssertFalse(explanation.isEmpty)
        XCTAssertTrue(model.events.contains { $0.message.contains("07: partial") && $0.message.contains(explanation) })
        let json = try report(model)
        let modes = try modes(json)
        XCTAssertEqual(json["scan_status"] as? String, "partial")
        XCTAssertEqual(json["obd_modes"] as? [String], ["01 00", "09 02", "03", "07", "0A"])
        XCTAssertEqual(modes["03"]?["status"] as? String, "partial")
        XCTAssertEqual(modes["03"]?["codes"] as? [String], ["P0133"])
        XCTAssertEqual(modes["07"]?["codes"] as? [String], ["P0300"])
        XCTAssertEqual(modes["07"]?["detail"] as? String, explanation)
        XCTAssertEqual(modes["0A"]?["status"] as? String, "unavailable")
        XCTAssertTrue(modes["0A"]?["codes"] is NSNull)
        XCTAssertEqual(json["pending_codes"] as? [String], ["P0300"])
    }

    func testPartialEmptyUnsupportedAndCompleteEmptyRemainDistinct() async throws {
        let fake = GenericTestChannel()
        fake.replies = ["03": "43 00\r7F 03 12", "07": "47 00", "0A": "7F 0A 11"]
        let model = genericModel(fake)
        model.startScan()
        try await waitFor { !model.isScanning }
        XCTAssertEqual(model.phase, .partial)
        XCTAssertEqual(model.scanDetails?.categories.map(\.countText), ["0 · Partial", "0", "Unsupported"])
        let modes = try modes(report(model))
        XCTAssertEqual(modes["03"]?["status"] as? String, "partial")
        XCTAssertEqual(modes["07"]?["codes"] as? [String], [])
        XCTAssertEqual(modes["0A"]?["status"] as? String, "unsupported")
        XCTAssertTrue(modes["0A"]?["codes"] is NSNull)
    }

    func testOptionalTimeoutDoesNotReportAnUnissuedRequest() async throws {
        let fake = GenericTestChannel()
        fake.timeoutCommand = "07"
        let model = genericModel(fake)
        model.startScan()
        try await waitFor { !model.isScanning }
        XCTAssertEqual(model.phase, .partial)
        XCTAssertFalse(fake.commands.contains("0A"))
        XCTAssertEqual(model.scanDetails?.categories.map(\.countText), ["1", "Failed", "Not attempted"])
        let json = try report(model)
        let modes = try modes(json)
        XCTAssertEqual(json["obd_modes"] as? [String], ["01 00", "09 02", "03", "07"])
        XCTAssertEqual(modes["03"]?["codes"] as? [String], ["P0133"])
        XCTAssertEqual(modes["07"]?["status"] as? String, "failed")
        XCTAssertEqual(modes["0A"]?["status"] as? String, "not_attempted")
        XCTAssertTrue(modes["0A"]?["codes"] is NSNull)
        XCTAssertEqual(model.history.sessions.first?.details?.categories.map(\.status),
                       [.complete, .failed, .notAttempted])
        XCTAssertTrue(model.events.contains { $0.message.contains("0A: not attempted") })
    }

    func testCancellationDuringModePreservesEarlierResponsesAndFreezesEvidence() async throws {
        let vin = "1HGCM82633A004352"
        let storage = defaults()
        let fake = GenericTestChannel()
        fake.replies["0902"] = vinReply(vin)
        fake.pauseCommand = "07"
        let model = genericModel(fake, storage: storage)
        model.garage.addVehicle(vin: vin)
        let profile = try XCTUnwrap(model.garage.activeVehicle)
        model.startScan()
        try await waitFor { fake.commands.contains("07") }
        XCTAssertEqual(model.scannedVIN, vin)
        model.cancel()
        let snapshot = try XCTUnwrap(model.scanDetails)
        XCTAssertEqual(snapshot.vehicle?.vin, vin)
        XCTAssertEqual(snapshot.vehicle?.profileID, profile.id)
        XCTAssertEqual(snapshot.vehicle?.mismatch, false)
        XCTAssertEqual(ScanHistoryStore(defaults: storage).sessions.first?.details, snapshot)
        XCTAssertEqual(snapshot.phase, .cancelled)
        XCTAssertEqual(snapshot.categories.map(\.status), [.complete, .failed, .notAttempted])
        XCTAssertEqual(snapshot.categories.first?.codes, ["P0133"])
        XCTAssertTrue(snapshot.categories[1].detail?.contains("Cancelled") == true)
        let json = try report(model)
        let modes = try modes(json)
        XCTAssertEqual(json["scan_status"] as? String, "cancelled")
        XCTAssertEqual(json["vin"] as? String, vin)
        XCTAssertEqual(json["vehicle_association"] as? String, "garage")
        XCTAssertEqual(json["vin_mismatch"] as? Bool, false)
        XCTAssertEqual(modes["0902"]?["status"] as? String, "complete")
        XCTAssertEqual(json["obd_modes"] as? [String], ["01 00", "09 02", "03", "07"])
        XCTAssertEqual(modes["03"]?["codes"] as? [String], ["P0133"])
        XCTAssertEqual(modes["07"]?["status"] as? String, "failed")
        XCTAssertEqual(modes["0A"]?["status"] as? String, "not_attempted")
        XCTAssertTrue(json["faults"] is NSNull)
        await Task.yield()
        XCTAssertFalse(fake.commands.contains("0A"))
        XCTAssertEqual(model.scanDetails, snapshot)
        XCTAssertEqual(model.history.sessions.count, 1)
        XCTAssertEqual(model.history.sessions.first?.codes, ["P0133"])
    }

    func testCancelWhileReadingStoredCodesKeepsKnownVINAndOriginalGarageMismatch() async throws {
        let vin = "1HGCM82633A004352"
        let fake = GenericTestChannel()
        fake.replies["0902"] = vinReply(vin)
        fake.pauseCommand = "03"
        let model = genericModel(fake)
        model.garage.addVehicle(vin: vin)
        let matched = try XCTUnwrap(model.garage.activeVehicle)
        model.garage.addVehicle(vin: "00000000000000002")
        model.startScan()
        try await waitFor { fake.commands.contains("03") }
        XCTAssertEqual(model.scannedVIN, vin, "Identity must be known before the DTC response.")
        model.garage.select(matched)
        model.cancel()
        XCTAssertEqual(model.phase, .cancelled)
        let saved = try XCTUnwrap(model.history.sessions.first)
        XCTAssertEqual(saved.details?.vehicle?.profileID, matched.id)
        XCTAssertEqual(saved.details?.vehicle?.mismatch, true)
        XCTAssertEqual(saved.details?.categories.map(\.status), [.failed, .notAttempted, .notAttempted])
        let json = try report(model)
        XCTAssertEqual(json["vin"] as? String, vin)
        XCTAssertEqual(json["vin_mismatch"] as? Bool, true)
        XCTAssertTrue(json["faults"] is NSNull)
    }

    func testBackgroundAfterVINRetainsUnknownVehicleWithoutUsingGarageSelection() async throws {
        let vin = "1HGCM82633A004352"
        let fake = GenericTestChannel()
        fake.replies["0902"] = vinReply(vin)
        fake.pauseCommand = "03"
        let model = genericModel(fake)
        model.garage.addVehicle(vin: "00000000000000002")
        model.startScan()
        try await waitFor { fake.commands.contains("03") }
        model.suspend()
        XCTAssertEqual(model.phase, .cancelled)
        XCTAssertEqual(model.scannedVIN, vin)
        let identity = try XCTUnwrap(model.history.sessions.first?.details?.vehicle)
        XCTAssertEqual(identity.vin, vin)
        XCTAssertNil(identity.profileID)
        XCTAssertTrue(identity.mismatch)
        let json = try report(model)
        XCTAssertEqual(json["vin"] as? String, vin)
        XCTAssertEqual(json["vehicle_association"] as? String, "unmatched")
    }

    func testTransportFailureAfterVINRetainsIdentityButNotASuccessfulScan() async throws {
        let vin = "1HGCM82633A004352"
        let fake = GenericTestChannel()
        fake.replies["0902"] = vinReply(vin)
        fake.timeoutCommand = "03"
        let model = genericModel(fake)
        model.garage.addVehicle(vin: vin)
        model.startScan()
        try await waitFor { !model.isScanning }
        XCTAssertNil(model.genericResult)
        XCTAssertEqual(model.phase, .failed)
        XCTAssertEqual(model.history.sessions.first?.details?.vehicle?.profileID, "vin-\(vin)")
        let json = try report(model)
        XCTAssertEqual(json["vin"] as? String, vin)
        XCTAssertEqual(json["scan_status"] as? String, "failed")
        XCTAssertEqual(try modes(json)["03"]?["status"] as? String, "failed")
        XCTAssertTrue(json["faults"] is NSNull)
    }

    func testMalformedStoredDataKeepsVerifiedVINAndResetClearsOnlyCurrentIdentity() async throws {
        let vin = "1HGCM82633A004352"
        let fake = GenericTestChannel()
        fake.replies = ["0902": vinReply(vin), "03": "43 01 01"]
        let model = genericModel(fake)
        model.startScan()
        try await waitFor { !model.isScanning }
        XCTAssertEqual(model.phase, .failed)
        XCTAssertEqual(model.scannedVIN, vin)
        XCTAssertEqual(model.scanDetails?.categories.first?.status, .unavailable)
        XCTAssertNil(model.scanDetails?.vehicle?.profileID, "Do not link to sample Civic.")
        XCTAssertEqual(try report(model)["vin"] as? String, vin)
        model.reset()
        XCTAssertNil(model.scannedVIN)
        XCTAssertNil(model.scanDetails)
        XCTAssertFalse(model.canExport)
        XCTAssertEqual(model.history.sessions.first?.details?.vehicle?.vin, vin)
    }

    func testConsecutiveScansClearVINBeforeReadingDifferentUnavailableOrInvalidVINs() async throws {
        let first = "1HGCM82633A004352"
        let second = "00000000000000002"
        let replies = [vinReply(first), vinReply(second), "NO DATA", vinReply("1HGCM82633A00435I")]
        var index = 0
        let model = ScanViewModel(defaults: defaults(), channelFactory: { _ in
            let channel = GenericTestChannel()
            channel.replies["0902"] = replies[index]
            index += 1
            return channel
        })
        model.garage.addVehicle(vin: first)
        model.garage.addVehicle(vin: second)
        model.host = "192.168.4.1"
        let expected: [String?] = [first, second, nil, nil]
        for vin in expected {
            model.startScan()
            XCTAssertNil(model.scannedVIN)
            try await waitFor { !model.isScanning }
            XCTAssertEqual(model.scannedVIN, vin)
            XCTAssertEqual(model.scanDetails?.vehicle?.profileID, vin.map { "vin-\($0)" })
            let json = try report(model)
            XCTAssertEqual(json["vin"] as? String, vin)
            if vin == nil { XCTAssertTrue(json["vin"] is NSNull) }
        }
        XCTAssertEqual(model.phase, .failed, "An invalid VIN response still fails the scan.")
        XCTAssertEqual(model.history.sessions.compactMap { $0.details?.vehicle?.vin }, [second, first])
    }

    func testLateVINFromCancelledRequestCannotReplaceNextVehicle() async throws {
        let old = GenericTestChannel()
        var release: CheckedContinuation<String, Never>?
        old.delayedVIN = { await withCheckedContinuation { release = $0 } }
        let next = GenericTestChannel()
        let vin = "1HGCM82633A004352"
        next.replies["0902"] = vinReply(vin)
        var channels = [old, next]
        let model = ScanViewModel(defaults: defaults(), channelFactory: { _ in channels.removeFirst() })
        model.host = "192.168.4.1"
        model.garage.addVehicle(vin: vin)
        model.startScan()
        try await waitFor { release != nil }
        model.cancel()
        XCTAssertNil(model.scannedVIN)
        XCTAssertNil(model.scanDetails?.vehicle?.profileID)
        XCTAssertTrue(try report(model)["vin"] is NSNull)
        model.startScan()
        try await waitFor { !model.isScanning }
        old.closed = false // Wait for the cancelled reader's deferred disconnect.
        release?.resume(returning: vinReply("00000000000000002"))
        try await waitFor { old.closed }
        XCTAssertEqual(model.scannedVIN, vin)
        XCTAssertEqual(try report(model)["vin"] as? String, vin)
        XCTAssertEqual(model.history.sessions.count, 2)
        XCTAssertNil(model.history.sessions.last?.details?.vehicle?.vin)
    }

    func testBMWENETCancellationAfterValidatedVINRetainsGarageMatch() async throws {
        let transport = TestTransport()
        transport.pauseFaults = true
        let model = ScanViewModel(defaults: defaults(), transportFactory: { _, _ in transport })
        useManualBMW(model)
        model.host = "192.168.4.1"
        let vin = "00000000000000002"
        model.garage.addVehicle(vin: vin)
        model.startScan()
        try await waitFor { transport.faultsRequested }
        XCTAssertEqual(model.scannedVIN, vin)
        model.cancel()
        XCTAssertEqual(model.phase, .cancelled)
        XCTAssertNil(model.result)
        XCTAssertEqual(model.history.sessions.first?.details?.vehicle?.profileID, "vin-\(vin)")
        let json = try report(model)
        XCTAssertEqual(json["vin"] as? String, vin)
        XCTAssertEqual(json["vehicle_association"] as? String, "garage")
        XCTAssertTrue(json["faults"] is NSNull)
    }

    func testBMWENETMalformedFaultsPreserveVerifiedVINWithoutAssociatingSample() async throws {
        let transport = TestTransport(faults: [0x59, 0x02, 0x0C, 0xA0])
        let model = ScanViewModel(defaults: defaults(), transportFactory: { _, _ in transport })
        useManualBMW(model)
        model.host = "192.168.4.1"
        model.startScan()
        try await waitFor { !model.isScanning }
        XCTAssertEqual(model.phase, .failed)
        XCTAssertNil(model.result)
        XCTAssertNil(model.history.sessions.first?.details?.vehicle?.profileID)
        XCTAssertEqual(model.history.sessions.first?.details?.vehicle?.vin, "00000000000000002")
        XCTAssertEqual(try report(model)["vin"] as? String, "00000000000000002")
    }

    func testImmediateCancelReportsNoAttempts() throws {
        let fake = GenericTestChannel()
        let model = genericModel(fake)
        model.startScan()
        model.cancel()
        let json = try report(model)
        XCTAssertEqual(json["obd_modes"] as? [String], [])
        XCTAssertTrue(try modes(json).values.allSatisfy { $0["status"] as? String == "not_attempted" })
        XCTAssertTrue(fake.commands.isEmpty)
    }

    func testProbeFailureStopsBeforeVINAndDTCModes() async throws {
        let fake = GenericTestChannel()
        fake.timeoutCommand = "0100"
        let model = genericModel(fake)
        model.startScan()
        try await waitFor { !model.isScanning }
        let json = try report(model)
        let modes = try modes(json)
        XCTAssertEqual(model.phase, .failed)
        XCTAssertEqual(json["obd_modes"] as? [String], ["01 00"])
        XCTAssertEqual(modes["0100"]?["status"] as? String, "failed")
        XCTAssertEqual(modes["0902"]?["status"] as? String, "not_attempted")
        XCTAssertEqual(modes["03"]?["status"] as? String, "not_attempted")
        XCTAssertTrue(json["faults"] is NSNull)
    }

    func testMissingVINAndTruncatedCANNeverExposePhantomP0101() async throws {
        let fake = GenericTestChannel()
        fake.replies = ["ATDPN": "A6", "0902": "NO DATA", "03": "43 01 01"]
        let model = genericModel(fake)
        model.startScan()
        try await waitFor { !model.isScanning }
        let json = try report(model)
        let modes = try modes(json)
        XCTAssertEqual(model.phase, .failed)
        XCTAssertEqual(json["obd_modes"] as? [String], ["01 00", "09 02", "03"])
        XCTAssertTrue(modes["03"]?["codes"] is NSNull)
        XCTAssertEqual(modes["07"]?["status"] as? String, "not_attempted")
        XCTAssertTrue(json["faults"] is NSNull)
        XCTAssertEqual(model.history.sessions.first?.codes, [])
    }

    func testMissingBLESelectionCannotStartScan() throws {
        let model = ScanViewModel(defaults: defaults())
        XCTAssertThrowsError(try model.saveConnection(medium: .bluetooth, wifiProtocol: .standard,
            host: "", port: "35000", peripheralID: nil, peripheralName: "",
            blePreset: .ffe0, service: "", write: "", notify: "", withResponse: false))
    }

    func testBackgroundSuspensionCancelsAndKeepsStatusUnknown() async throws {
        let gated = GatedTransport()
        let model = ScanViewModel(defaults: defaults(), transportFactory: { _, _ in gated })
        useManualBMW(model)
        model.host = "192.168.4.1"
        model.startScan()
        try await waitFor { gated.openStarted }
        model.suspend()
        XCTAssertEqual(model.phase, .cancelled)
        XCTAssertTrue(gated.closed)
        XCTAssertTrue(model.errorMessage?.contains("background") == true)
        XCTAssertTrue(try report(model)["faults"] is NSNull)
        gated.release()
    }

    func testAutomaticENETDiscoveryScansWithoutTypedGateway() async throws {
        var connections: [String] = []
        let model = ScanViewModel(defaults: defaults(), transportFactory: { configuration, _ in
            connections.append(configuration.host)
            return TestTransport()
        }, gatewayDiscovery: { [ENETGateway(host: "169.254.1.17", vin: "WBA00000000000000")] })
        try model.saveConnection(medium: .wifi, wifiProtocol: .bmwENET,
            host: "", port: "35000", peripheralID: nil, peripheralName: "",
            blePreset: .ffe0, service: "", write: "", notify: "", withResponse: false,
            autoDiscoverENET: true)
        XCTAssertTrue(model.hasConnection)
        XCTAssertTrue(model.connectionSummary.contains("Automatic"))
        model.startScan()
        try await waitFor { !model.isScanning }
        XCTAssertEqual(model.phase, .complete)
        XCTAssertEqual(model.host, "", "Discovered IP must not overwrite the manual fallback preference")
        XCTAssertEqual(connections, ["169.254.1.17"])
        XCTAssertEqual(try report(model)["host"] as? String, "169.254.1.17")
        XCTAssertEqual(try report(model)["port"] as? Int, 6801)
    }

    func testAutomaticDiscoveryFailureNeverPretendsTheCarHasNoCodes() async throws {
        var created = false
        let model = ScanViewModel(defaults: defaults(), transportFactory: { _, _ in
            created = true
            return TestTransport()
        }, gatewayDiscovery: { [] })
        model.wifiProtocol = .bmwENET
        model.startScan()
        try await waitFor { !model.isScanning }
        XCTAssertEqual(model.phase, .failed)
        XCTAssertFalse(created)
        XCTAssertNil(model.result)
        XCTAssertTrue(try report(model)["faults"] is NSNull)
        XCTAssertTrue(model.errorMessage?.contains("Manual IP") == true)
    }

    func testAutomaticDiscoveryRejectsMultipleGateways() async throws {
        var created = false
        let model = ScanViewModel(defaults: defaults(), transportFactory: { _, _ in
            created = true
            return TestTransport()
        }, gatewayDiscovery: { [ENETGateway(host: "169.254.1.1"), ENETGateway(host: "169.254.2.1")] })
        model.wifiProtocol = .bmwENET
        model.startScan()
        try await waitFor { !model.isScanning }
        XCTAssertEqual(model.phase, .failed)
        XCTAssertFalse(created)
        XCTAssertTrue(model.errorMessage?.contains("Multiple") == true)
    }

    func testAutomaticDiscoveryCancellationCannotOpenLateConnection() async throws {
        var created = false
        var completeDiscovery: CheckedContinuation<[ENETGateway], Never>?
        let model = ScanViewModel(defaults: defaults(), transportFactory: { _, _ in
            created = true
            return TestTransport()
        }, gatewayDiscovery: {
            await withCheckedContinuation { completeDiscovery = $0 }
        })
        model.wifiProtocol = .bmwENET
        model.startScan()
        try await waitFor { completeDiscovery != nil }
        model.cancel()
        completeDiscovery?.resume(returning: [ENETGateway(host: "169.254.1.1")])
        try await Task.sleep(nanoseconds: 5_000_000)
        XCTAssertFalse(created)
        XCTAssertEqual(model.phase, .cancelled)
        XCTAssertTrue(try report(model)["faults"] is NSNull)
    }

    private func wireEvent(_ message: String) throws -> WireEvent {
        let data = try JSONSerialization.data(withJSONObject: [
            "time": 0, "direction": "info", "text": message
        ])
        return try JSONDecoder().decode(WireEvent.self, from: data)
    }
}
@MainActor
private final class GenericTestChannel: AdapterCommandChannel {
    var live = false
    var replies: [String: String] = [:]
    var timeoutCommand: String?
    var pauseCommand: String?
    var delayedVIN: (() async -> String)?
    var commands: [String] = []
    var closed = false
    func connect() async throws {}
    func command(_ command: String) async throws -> String {
        commands.append(command)
        if command == "0902", let delayedVIN { return await delayedVIN() }
        if command == timeoutCommand { throw DiagnosticError.timeout }
        if command == pauseCommand { try await Task.sleep(nanoseconds: 5_000_000_000) }
        if let reply = replies[command] { return reply }
        switch command {
        case "ATZ": return "ELM327"
        case "ATE0", "ATL0", "ATS0", "ATH0", "ATSP0": return "OK"
        case "0100": return live ? "410000100000" : "4100BE3FA813"
        case "010C": return "410C1AF8"
        case "ATDPN": return "A6"
        case "0902": return "NO DATA"
        case "03": return "43010133"
        case "07": return "4700"
        case "0A": return "NO DATA"
        default: throw DiagnosticError.adapter("Unexpected command \(command)")
        }
    }
    func disconnect() { closed = true }
}

@MainActor
private class TestTransport: DMETransport {
    let faults: [UInt8]
    let failure: DiagnosticError?
    var pauseFaults = false
    private(set) var faultsRequested = false
    private(set) var closed = false

    init(faults: [UInt8] = [0x59, 0x02, 0xFF, 0x12, 0x34, 0x56, 0x08],
         failure: DiagnosticError? = nil) {
        self.faults = faults
        self.failure = failure
    }

    func open() async throws {
        if let failure { throw failure }
    }

    func request(_ request: DMERequest) async throws -> [UInt8] {
        switch request {
        case .vin: return [0x62, 0xF1, 0x90] + Array("00000000000000002".utf8)
        case .pendingAndConfirmedFaults:
            faultsRequested = true
            if pauseFaults { try await Task.sleep(nanoseconds: 5_000_000_000) }
            return faults
        }
    }

    func close() { closed = true }
}

/// Deliberately uncooperative transport exercises stale asynchronous completions.
@MainActor
private final class GatedTransport: TestTransport {
    private(set) var openStarted = false
    private var continuation: CheckedContinuation<Void, Never>?

    override func open() async throws {
        openStarted = true
        await withCheckedContinuation { continuation = $0 }
    }

    func release() {
        continuation?.resume()
        continuation = nil
    }
}
