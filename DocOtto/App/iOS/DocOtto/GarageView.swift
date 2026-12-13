import SwiftUI

/// Garage tab: vehicle list, add by VIN, vehicle overview, Warranty & Recalls.
/// Android counterpart: GarageScreen.kt
struct GarageView: View {
    @ObservedObject var store: GarageStore

    private enum Route: Hashable { case overview, warrantyRecalls, serviceBulletins }

    @State private var path: [Route] = []
    @State private var showingAddVehicle = false

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section("Your vehicles") {
                    ForEach(store.vehicles) { vehicle in
                        Button {
                            store.select(vehicle)
                            path = [.overview]
                        } label: {
                            VehicleRow(vehicle: vehicle, isActive: store.activeVehicle?.id == vehicle.id)
                        }
                        .foregroundStyle(.primary)
                    }
                }

                Section {
                    Button("Add vehicle") { showingAddVehicle = true }
                        .fontWeight(.semibold)
                }
            }
            .navigationTitle("Garage")
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .overview:
                    VehicleOverviewView(
                        vehicle: store.activeVehicle,
                        onWarranty: { path.append(.warrantyRecalls) },
                        onBulletins: { path.append(.serviceBulletins) }
                    )
                case .warrantyRecalls:
                    WarrantyRecallsView(vehicle: store.activeVehicle)
                case .serviceBulletins:
                    if let vehicle = store.activeVehicle {
                        ServiceBulletinsView(vehicle: vehicle)
                    }
                }
            }
            .sheet(isPresented: $showingAddVehicle) {
                AddVehicleView { vin in
                    store.addVehicle(vin: vin)
                    showingAddVehicle = false
                    path = [.overview]
                }
            }
        }
    }
}

private struct VehicleRow: View {
    let vehicle: VehicleProfile
    let isActive: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(vehicle.name).font(.headline)
                Spacer()
                if isActive {
                    Text("ACTIVE").font(.caption2.weight(.bold)).foregroundStyle(OttoTheme.accent)
                }
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
            Text("VIN: \(vehicle.vin)").font(.caption.monospaced()).foregroundStyle(.secondary)
            if vehicle.sampleData {
                Text("Sample vehicle profile").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

private struct AddVehicleView: View {
    let onAdd: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var vin = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                 Section {
                    Button("Scan VIN") {
                        // TODO: Implement VIN scanner
                    }
                    .fontWeight(.semibold)  
                }
                
                Section {
                    TextField("17-character VIN", text: $vin)
                        .font(.body.monospaced())
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .onChange(of: vin) { newValue in
                            let cleaned = VINValidation.sanitize(newValue)
                            if cleaned != newValue { vin = cleaned }
                            error = nil
                        }
                } header: {
                    Text("Enter VIN Manually")
                } footer: {
                    Text("\(vin.count)/17 characters. This prototype stores the VIN on this phone only. Letters and numbers; no I, O, or Q.")
                }

                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }

                Section {
                    Text("Where can I find my VIN?")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                    Text("Look on the driver's side dashboard, the driver's door jamb or your vehicle registration.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section {
                    Text("After saving, open Warranty & Recalls to search NHTSA for this vehicle.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Add vehicle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        error = VINValidation.error(for: vin)
                        if error == nil { onAdd(vin) }
                    }
                }
            }
        }
    }
}

private struct VehicleOverviewView: View {
    let vehicle: VehicleProfile?
    let onWarranty: () -> Void
    let onBulletins: () -> Void

    var body: some View {
        List {
            if let vehicle {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(vehicle.name).font(.title2.weight(.bold))
                        Text("VIN: \(vehicle.vin)").font(.caption.monospaced()).foregroundStyle(.secondary)
                        if vehicle.sampleData { SampleBanner() }
                    }
                }
                Section {
                    LabeledContent("Odometer", value: vehicle.odometerMiles.map { "\($0.formatted()) mi" } ?? "Unavailable")
                    LabeledContent("Average MPG",
                                   value: vehicle.averageMPG.map { "\($0.formatted(.number.precision(.fractionLength(1)))) MPG" } ?? "Unavailable")
                    LabeledContent("Adapter status", value: vehicle.adapterStatus ?? "Unavailable")
                }
                Section("Vehicle care") {
                    Button("Warranty & Recalls", action: onWarranty)
                    placeholder("Repair log", "Placeholder — repair history will be added later.")
                    Button("Service Bulletins", action: onBulletins)
                    placeholder("Service Manual", "Placeholder - service manuals will be added later.")
                    
                }
            } else {
                Text("No active vehicle. Return to Garage and select or add a vehicle.")
            }
        }
        .navigationTitle("Vehicle overview")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func placeholder(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).foregroundStyle(.secondary)
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct SampleBanner: View {
    var body: some View {
        Text("SAMPLE DATA — visual-only prototype")
            .font(.caption.weight(.bold))
            .foregroundStyle(OttoTheme.accent)
    }
}

/// After a real scan, show its own identity rather than borrowing the current selection.
struct ActiveVehicleCard: View {
    let vehicle: VehicleProfile
    let scanned: ScanVehicle?
    let demo: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if demo {
                Text("Demo vehicle").font(.subheadline.weight(.semibold))
                Text("Synthetic scan · not linked to Garage")
            } else if let scanned {
                Text("Scanned vehicle").font(.subheadline.weight(.semibold))
                Text(scanned.label)
                if let vin = scanned.vin {
                    Text("VIN: \(vin)").font(.caption.monospaced()).foregroundStyle(.secondary)
                    if scanned.mismatch || vehicle.sampleData || vehicle.vin != vin {
                        Text(scanned.mismatch ? "VIN mismatch with the Garage selection at scan start."
                             : "VIN mismatch with the current Garage selection.")
                            .font(.caption.weight(.semibold)).foregroundStyle(OttoTheme.amber)
                    }
                }
            } else {
                Text("Active vehicle").font(.subheadline.weight(.semibold))
                Text(vehicle.name)
                Text("VIN: \(vehicle.vin)").font(.caption.monospaced()).foregroundStyle(.secondary)
                if vehicle.sampleData { SampleBanner() }
            }
            Text("Manage vehicle details in Garage.").font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(OttoTheme.card, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }
}
