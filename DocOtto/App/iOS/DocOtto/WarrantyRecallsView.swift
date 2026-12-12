import SwiftUI

struct WarrantyRecallsView: View {
    private enum Lookup {
        case savedVIN(String)
        case vehicle(RecallVehicle)
    }

    private struct Request {
        let id = UUID()
        let lookup: Lookup
    }

    private enum LookupState {
        case idle
        case loading
        case results(RecallVehicle, [NHTSARecall])
        case unableToDecode
        case unavailable
    }

    let vehicle: VehicleProfile?
    private let savedVIN: String?
    @State private var year: String
    @State private var make: String
    @State private var model: String
    @State private var request: Request?
    @State private var state = LookupState.idle

    init(vehicle: VehicleProfile?) {
        self.vehicle = vehicle
        let initialVehicle = vehicle?.recallVehicle
        if let vin = vehicle?.vin, VINValidation.error(for: vin) == nil {
            savedVIN = vin
        } else {
            savedVIN = nil
        }
        _year = State(wrappedValue: initialVehicle?.year ?? "")
        _make = State(wrappedValue: initialVehicle?.make ?? "")
        _model = State(wrappedValue: initialVehicle?.model ?? "")
    }

    var body: some View {
        List {
            Section { Text(vehicle?.name ?? "No active vehicle").font(.headline) }
            WarrantyCoverageSection(items: vehicle?.warrantyCoverage ?? [])
            lookupFields
            RecallResultsSection(state: state)
            if let url = NHTSARecallClient.officialRecallURL(vin: savedVIN) {
                Section {
                    Link("Check VIN on NHTSA.gov", destination: url)
                }
            }
        }
        .navigationTitle("Warranty & Recalls")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: request?.id) {
            guard let request, isLoading else { return }
            await load(request.lookup)
        }
    }

    private var lookupFields: some View {
        Section {
            if let savedVIN {
                Button("Find recalls using saved VIN") { start(.savedVIN(savedVIN)) }
                    .disabled(isLoading)
            }

            TextField("Model year", text: $year)
                .keyboardType(.numberPad)
                .disabled(isLoading)
            TextField("Make", text: $make)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .disabled(isLoading)
            TextField("Model", text: $model)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .disabled(isLoading)

            Button("Search by year, make and model") {
                if let enteredVehicle { start(.vehicle(enteredVehicle)) }
            }
            .disabled(enteredVehicle == nil || isLoading)
        } header: {
            Text("NHTSA recall lookup")
        } footer: {
            Text("Model-level campaigns can apply to some vehicles of the same year, make and model. Use the official VIN check to see unrepaired recalls reported for a specific vehicle.")
        }
    }

    private var enteredVehicle: RecallVehicle? {
        RecallVehicle(year: year, make: make, model: model)
    }

    private var isLoading: Bool {
        if case .loading = state { return true }
        return false
    }

    private func start(_ lookup: Lookup) {
        state = .loading
        request = Request(lookup: lookup)
    }

    private func load(_ lookup: Lookup) async {
        do {
            let client = NHTSARecallClient()
            let vehicle: RecallVehicle
            switch lookup {
            case let .savedVIN(vin):
                vehicle = try await client.decodeVehicle(vin: vin)
                try Task.checkCancellation()
                year = vehicle.year
                make = vehicle.make
                model = vehicle.model
            case let .vehicle(details):
                vehicle = details
            }
            let recalls = try await client.recalls(for: vehicle)
            try Task.checkCancellation()
            state = .results(vehicle, recalls)
        } catch {
            guard !Task.isCancelled else { return }
            if (error as? NHTSARecallClient.Failure) == .vehicleNotDecoded {
                state = .unableToDecode
            } else {
                state = .unavailable
            }
        }
    }

    private struct RecallResultsSection: View {
        let state: LookupState

        var body: some View {
            switch state {
            case .idle:
                EmptyView()
            case .loading:
                Section { ProgressView("Looking up recalls…") }
            case .unableToDecode:
                Section { Text("NHTSA couldn’t identify this vehicle from the saved VIN. Enter its year, make and model to search.") }
            case .unavailable:
                Section { Text("The NHTSA lookup didn’t finish. Check your internet connection and try again.") }
            case let .results(vehicle, recalls):
                Section {
                    if recalls.isEmpty {
                        Text("NHTSA returned no campaigns for this search. Check the year, make and model.")
                    } else {
                        ForEach(recalls) { recall in
                            NavigationLink {
                                NHTSARecallDetailView(recall: recall)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(recall.component ?? recall.id)
                                    Text("NHTSA campaign \(recall.id)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                } header: {
                    Text(vehicle.title)
                }
            }
        }
    }
}

private struct WarrantyCoverageSection: View {
    let items: [WarrantyItem]

    var body: some View {
        Section("Sample warranty coverage") {
            if items.isEmpty {
                Text("No sample warranty information is available for this vehicle.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(items, id: \.title) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).font(.subheadline.weight(.semibold))
                        Text(item.detail).font(.caption).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

private struct NHTSARecallDetailView: View {
    let recall: NHTSARecall

    var body: some View {
        List {
            Section("NHTSA campaign") {
                Text(recall.id)
                if let component = recall.component { Text(component) }
                if let manufacturer = recall.manufacturer { Text(manufacturer) }
                if recall.parkIt == true { Text("NHTSA lists this campaign as Park It.") }
                if recall.parkOutside == true { Text("NHTSA lists this campaign as Park Outside.") }
            }
            if let summary = recall.summary, !summary.isEmpty {
                Section("Summary") { Text(summary) }
            }
            if let consequence = recall.consequence, !consequence.isEmpty {
                Section("Safety risk") { Text(consequence) }
            }
            if let remedy = recall.remedy, !remedy.isEmpty {
                Section("Remedy") { Text(remedy) }
            }
        }
        .navigationTitle("Recall details")
        .navigationBarTitleDisplayMode(.inline)
    }
}
