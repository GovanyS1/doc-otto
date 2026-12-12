import XCTest
@testable import DocOtto

@MainActor
final class GarageStoreTests: XCTestCase {
    private func makeDefaults() -> (UserDefaults, String) {
        let suite = "GarageStoreTests-\(UUID().uuidString)"
        return (UserDefaults(suiteName: suite)!, suite)
    }

    func testStartsWithSampleVehicleActive() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = GarageStore(defaults: defaults)
        XCTAssertEqual(store.activeVehicle?.id, "sample-civic")
    }

    func testAddedVehiclePersistsAndBecomesActive() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = GarageStore(defaults: defaults)
        store.addVehicle(vin: "1hgcm82633a004352")

        let reloaded = GarageStore(defaults: defaults)
        XCTAssertEqual(reloaded.vehicles.count, 2)
        XCTAssertEqual(reloaded.activeVehicle?.vin, "1HGCM82633A004352")
        XCTAssertEqual(reloaded.activeVehicle?.name, "Vehicle ending 4352")
    }

    func testAddingSameVINSelectsExistingVehicle() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = GarageStore(defaults: defaults)
        store.addVehicle(vin: "1HGCM82633A004352")
        store.select(store.vehicles[0])
        store.addVehicle(vin: "1HGCM82633A004352")
        XCTAssertEqual(store.vehicles.count, 2)
        XCTAssertEqual(store.activeVehicle?.vin, "1HGCM82633A004352")
    }

    func testKnownAndUnknownScansNeverFallBackToSelectedOrSampleProfile() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = GarageStore(defaults: defaults)
        let civic = store.activeVehicle
        let vin = "1HGCM82633A004352"
        store.addVehicle(vin: vin)
        let active = store.activeVehicle
        XCTAssertEqual(active?.sampleData, false)
        let known = store.identify(scannedVIN: vin.lowercased(), selectedAtStart: active)
        XCTAssertEqual(known.profileID, active?.id)
        XCTAssertFalse(known.mismatch)
        let unknown = store.identify(scannedVIN: "00000000000000002", selectedAtStart: active)
        XCTAssertTrue(unknown.mismatch)
        XCTAssertEqual(unknown.vin, "00000000000000002")
        XCTAssertNil(unknown.profileID)
        XCTAssertNil(store.identify(scannedVIN: nil, selectedAtStart: active).profileID)
        XCTAssertNil(store.identify(scannedVIN: vin + "X", selectedAtStart: active).profileID)
        XCTAssertNil(store.identify(scannedVIN: civic?.vin, selectedAtStart: civic).profileID)
        let other = store.identify(scannedVIN: vin, selectedAtStart: civic)
        XCTAssertTrue(other.mismatch)
        XCTAssertEqual(other.profileID, active?.id)
        XCTAssertEqual(store.activeVehicle, active)
    }

    func testVINValidation() {
        XCTAssertEqual(VINValidation.sanitize("1hg-cm8 2633a004352xyz"), "1HGCM82633A004352")
        XCTAssertNil(VINValidation.error(for: "1HGCM82633A004352"))
        XCTAssertNotNil(VINValidation.error(for: "1HGCM82633A00435"))
        XCTAssertNotNil(VINValidation.error(for: "1HGCM82633A00435O"))
    }
}
