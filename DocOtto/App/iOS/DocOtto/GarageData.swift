import Foundation

// Garage: local vehicle profiles, VIN entry, active vehicle selection, and
// sample-only warranty/recall content. Android counterpart: GarageData.kt

struct WarrantyItem: Equatable {
    let title: String
    let detail: String
}

struct RecallNotice: Equatable {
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
    let recalls: [RecallNotice]
    let sampleData: Bool
    let lastSelected: Date?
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

/// Local prototype state. Profile selection is kept separate from the views so a
/// future VIN decoder or manufacturer data source can replace the samples.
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

    func select(_ vehicle: VehicleProfile) {
        activeID = vehicle.id
        defaults.set(vehicle.id, forKey: activeKey)
        vehicle.lastSelected = .now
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
            recalls: [
                RecallNotice(title: "Example notice", detail: "Sample recall content for layout demonstration only."),
            ],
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
            recalls: [],
            sampleData: true
        )
    }
}
