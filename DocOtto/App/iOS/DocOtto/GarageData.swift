import Foundation
import Combine

// Garage: local vehicle profiles, VIN entry, active vehicle selection, and
// sample warranty content. Android counterpart: GarageData.kt

struct WarrantyItem: Equatable {
    let title: String
    let detail: String
}

struct VehicleProfile: Identifiable, Equatable {
    let id: String
    let name: String
    let vin: String
    let odometerMiles: Int?
    let averageMPG: Double?
    let adapterStatus: String?
    let warrantyCoverage: [WarrantyItem]
    let recallVehicle: RecallVehicle?
    let sampleData: Bool
}

enum VINValidation {
    /// Keeps letters and digits only, uppercased, up to 17 characters.
    static func sanitize(_ input: String) -> String {
        String(input.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(17))
    }

    /// Returns an error message, or nil when the VIN is acceptable.
    static func error(for vin: String) -> String? {
        if vin.count != 17 { return "Enter exactly 17 letters or numbers for the VIN." }
        if vin.contains(where: { "IOQ".contains($0) }) { return "VINs cannot contain the letters I, O, or Q." }
        return nil
    }
}

/// Identity at scan time, never inferred from whatever is currently selected.
struct ScanVehicle: Codable, Equatable {
    let vin: String?
    let profileID: String?
    let mismatch: Bool

    var label: String {
        guard let vin else { return "Unidentified vehicle · VIN unavailable" }
        let name = "Vehicle ending \(vin.suffix(4))"
        return profileID == nil ? "\(name) · not in Garage" : "\(name) · Garage match"
    }
}

/// Locally stored vehicle profiles and the active selection.
@MainActor
final class GarageStore: ObservableObject {
    @Published private(set) var vehicles: [VehicleProfile]
    @Published private var activeID: String?

    private let defaults: UserDefaults
    private let activeKey = "docotto.garage.activeVehicleID"
    private let vinsKey = "docotto.garage.userVINs"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = (defaults.stringArray(forKey: "docotto.garage.userVINs") ?? [])
            .map { GarageSampleData.userVehicle(vin: $0) }
        let all = GarageSampleData.sampleVehicles + saved
        vehicles = all
        activeID = defaults.string(forKey: "docotto.garage.activeVehicleID") ?? all.first?.id
    }

    var activeVehicle: VehicleProfile? {
        vehicles.first { $0.id == activeID } ?? vehicles.first
    }

    func identify(scannedVIN: String?, selectedAtStart: VehicleProfile?) -> ScanVehicle {
        // Never trim a long or malformed scan into a match via the text entry sanitizer.
        guard let vin = scannedVIN?.uppercased(), VINValidation.error(for: vin) == nil,
              VINValidation.sanitize(vin) == vin else {
            return ScanVehicle(vin: nil, profileID: nil, mismatch: false)
        }
        let match = vehicles.first { !$0.sampleData && $0.vin == vin }
        let mismatch = selectedAtStart.map { $0.sampleData || $0.vin != vin } ?? false
        return ScanVehicle(vin: vin, profileID: match?.id, mismatch: mismatch)
    }

    func select(_ vehicle: VehicleProfile) {
        activeID = vehicle.id
        defaults.set(vehicle.id, forKey: activeKey)
    }

    func addVehicle(vin: String) {
        let normalized = vin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if let existing = vehicles.first(where: { $0.vin == normalized }) {
            select(existing)
            return
        }
        let vehicle = GarageSampleData.userVehicle(vin: normalized)
        vehicles.append(vehicle)
        let builtInIDs = Set(GarageSampleData.sampleVehicles.map(\.id))
        defaults.set(vehicles.filter { !builtInIDs.contains($0.id) }.map(\.vin), forKey: vinsKey)
        select(vehicle)
    }
}

enum GarageSampleData {
    static let sampleVehicles = [
        VehicleProfile(
            id: "sample-civic",
            name: "2020 Honda Civic",
            vin: "SAMPLEVIN2020CIVIC",
            odometerMiles: 48_210,
            averageMPG: 34.2,
            adapterStatus: "Connected",
            warrantyCoverage: [
                WarrantyItem(title: "Basic limited warranty", detail: "Sample coverage through 2023 or 36,000 miles."),
                WarrantyItem(title: "Powertrain warranty", detail: "Sample coverage through 2025 or 60,000 miles."),
            ],
            recallVehicle: RecallVehicle(year: "2020", make: "Honda", model: "Civic"),
            sampleData: true
        ),
    ]

    static func userVehicle(vin: String) -> VehicleProfile {
        VehicleProfile(
            id: "vin-\(vin)",
            name: "Vehicle ending \(vin.suffix(4))",
            vin: vin,
            odometerMiles: nil,
            averageMPG: nil,
            adapterStatus: "Not connected",
            warrantyCoverage: [],
            recallVehicle: nil,
            sampleData: false
        )
    }
}
