import SwiftUI

/// Garage tab: vehicle list, add by VIN, vehicle overview, Warranty & Recalls.
/// Android counterpart: GarageScreen.kt
struct GarageView: View {
    @ObservedObject var store: GarageStore

    private enum Route: Hashable { case overview, warrantyRecalls }

    @State private var path: [Route] = []
    @State private var showingAddVehicle = false

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section("Your vehicles") {
                    ForEach(
                        store.vehicles.sorted {
                            ($0.lastSelected ?? .distantPast) >
                            ($1.lastSelected ?? .distantPast)
                    }
                    ) { vehicle in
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
                    VehicleOverviewView(vehicle: store.activeVehicle) { path.append(.warrantyRecalls) }
                case .warrantyRecalls:
                    WarrantyRecallsView(vehicle: store.activeVehicle)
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
                    Text("Enter VIN")
                } footer: {
                    Text("\(vin.count)/17 characters. This prototype stores the VIN on this phone only. Letters and numbers; no L, O, or Q.")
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
                    Text("Vehicle details and care information are sample data until a future data source is connected.")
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
                    placeholder("Service Bulletins", "Placeholder — bulletin retrieval will be added later.")
                    placeholder("Service Manual", "Placeholder - service m")
                    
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

private struct WarrantyRecallsView: View {
    let vehicle: VehicleProfile?

    var body: some View {
        List {
            Section {
                Text(vehicle?.name ?? "No active vehicle").font(.headline)
                SampleBanner()
                Text("This screen contains sample information for the prototype. It is not verified manufacturer or government data and does not indicate that a recall applies to this vehicle.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Warranty coverage") {
                if let items = vehicle?.warrantyCoverage, !items.isEmpty {
                    ForEach(items, id: \.title) { item(title: $0.title, detail: $0.detail) }
                } else {
                    Text("No sample warranty information is available for this vehicle.").foregroundStyle(.secondary)
                }
            }

            Section("Recall notices") {
                if let notices = vehicle?.recalls, !notices.isEmpty {
                    ForEach(notices, id: \.title) { item(title: $0.title, detail: $0.detail) }
                } else {
                    Text("No sample recall notices are available. This is not a recall clearance or official VIN lookup.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Warranty & Recalls")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func item(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline.weight(.semibold))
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

/// Card shown on the Scan screen for the vehicle selected in Garage.
struct ActiveVehicleCard: View {
    let vehicle: VehicleProfile

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Active vehicle").font(.subheadline.weight(.semibold))
            Text(vehicle.name)
            Text("VIN: \(vehicle.vin)").font(.caption.monospaced()).foregroundStyle(.secondary)
            Text("Manage vehicle details in Garage.").font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(OttoTheme.card, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }
}
