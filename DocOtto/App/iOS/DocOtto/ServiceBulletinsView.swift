import SwiftUI

// Keep the bulletin's published calendar date across device time zones.
private let bulletinDateFormat = Date.FormatStyle(date: .abbreviated, time: .omitted, timeZone: .gmt)

struct ServiceBulletinsView: View {
    private enum Lookup {
        case savedVIN(String)
        case vehicle(RecallVehicle)
    }

    private struct Request {
        let id = UUID()
        let lookup: Lookup
    }

    private let savedVIN: String?
    @State private var year: String
    @State private var make: String
    @State private var model: String
    @State private var request: Request?
    @State private var state = BulletinResultsSection.State.idle
    @State private var query = ""
    @State private var visibleLimit = BulletinResultsSection.batchSize

    init(vehicle: VehicleProfile) {
        let details = vehicle.recallVehicle
        savedVIN = vehicle.sampleData || VINValidation.error(for: vehicle.vin) != nil ? nil : vehicle.vin
        _year = State(initialValue: details?.year ?? "")
        _make = State(initialValue: details?.make ?? "")
        _model = State(initialValue: details?.model ?? "")
    }

    var body: some View {
        List {
            BulletinSearchSection(
                year: $year, make: $make, model: $model, isLoading: request != nil,
                lookupVIN: savedVIN.map { vin in { start(.savedVIN(vin)) } },
                search: { start(.vehicle($0)) }
            )
            BulletinResultsSection(state: state, query: $query, visibleLimit: $visibleLimit)
        }
        .navigationTitle("Service Bulletins")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: request?.id) {
            guard let request else { return }
            await load(request)
        }
    }

    private func start(_ lookup: Lookup) {
        guard request == nil else { return }
        query = ""
        visibleLimit = BulletinResultsSection.batchSize
        state = .loading
        request = Request(lookup: lookup)
    }

    private func load(_ search: Request) async {
        defer {
            if request?.id == search.id { request = nil }
        }

        do {
            let vehicle: RecallVehicle
            switch search.lookup {
            case let .savedVIN(vin):
                vehicle = try await NHTSARecallClient().decodeVehicle(vin: vin)
                try Task.checkCancellation()
                year = vehicle.year
                make = vehicle.make
                model = vehicle.model
            case let .vehicle(details):
                vehicle = details
            }

            let bulletins = try await NHTSABulletinClient().bulletins(for: vehicle)
            try Task.checkCancellation()
            state = .results(vehicle, bulletins)
        } catch {
            if Task.isCancelled {
                if request?.id == search.id { state = .idle }
            } else if (error as? NHTSARecallClient.Failure) == .vehicleNotDecoded {
                state = .unableToDecode
            } else {
                state = .unavailable
            }
        }
    }
}

private struct BulletinSearchSection: View {
    @Binding var year: String
    @Binding var make: String
    @Binding var model: String
    let isLoading: Bool
    let lookupVIN: (() -> Void)?
    let search: (RecallVehicle) -> Void

    private var vehicle: RecallVehicle? {
        RecallVehicle(year: year, make: make, model: model)
    }

    var body: some View {
        Section {
            if let lookupVIN {
                Button("Find bulletins using saved VIN", action: lookupVIN)
            }
            TextField("Model year", text: $year).keyboardType(.numberPad)
            TextField("Make", text: $make).textInputAutocapitalization(.words).autocorrectionDisabled()
            TextField("Model", text: $model).textInputAutocapitalization(.words).autocorrectionDisabled()
            Button("Search bulletins") {
                if let vehicle { search(vehicle) }
            }
            .disabled(vehicle == nil)
        } header: {
            Text("NHTSA manufacturer communications")
        } footer: {
            Text("Results are for the model year, make and model. Check each bulletin for applicable trims and build dates.")
        }
        .disabled(isLoading)
    }
}

private struct BulletinResultsSection: View {
    enum State {
        case idle
        case loading
        case results(RecallVehicle, [NHTSABulletin])
        case unableToDecode
        case unavailable
    }

    static let batchSize = 10
    let state: State
    @Binding var query: String
    @Binding var visibleLimit: Int

    var body: some View {
        switch state {
        case .idle:
            EmptyView()
        case .loading:
            Section { ProgressView("Looking up bulletins…") }
        case .unableToDecode:
            Section { Text("NHTSA couldn’t identify the vehicle from its saved VIN. Enter its model year, make and model to search.") }
        case .unavailable:
            Section { Text("The NHTSA lookup didn’t finish. Check your connection and try again.") }
        case let .results(vehicle, bulletins):
            let matches = NHTSABulletin.filtered(bulletins, by: query)
            Section {
                if bulletins.isEmpty {
                    Text("NHTSA returned no manufacturer communications for this search. Check the model year, make and model.")
                } else {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Filter bulletins by keyword or ID", text: $query)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onChange(of: query) { _ in visibleLimit = Self.batchSize }
                        if !query.isEmpty {
                            Button { query = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Clear filter")
                        }
                    }
                    if matches.isEmpty {
                        Text("No matching bulletins. Try another keyword or clear the filter.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(matches.prefix(visibleLimit)) { bulletin in
                        NavigationLink {
                            BulletinDetailView(bulletin: bulletin)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(bulletin.title)
                                if let summary = bulletin.summary, !summary.isEmpty {
                                    Text(summary)
                                        .lineLimit(2)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                if let date = bulletin.date {
                                    Text(date, format: bulletinDateFormat)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    if visibleLimit < matches.count {
                        Button {
                            visibleLimit += Self.batchSize
                        } label: {
                            HStack {
                                Text("Load more")
                                Spacer()
                                Text("\(visibleLimit) of \(matches.count) shown")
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

private struct BulletinDetailView: View {
    private enum DocumentState {
        case loading
        case loaded([NHTSABulletinDocument])
        case unavailable
    }

    let bulletin: NHTSABulletin
    @State private var state = DocumentState.loading
    @State private var attempt = 0

    var body: some View {
        List {
            Section("Manufacturer communication") {
                Text(bulletin.title).font(.headline)
                LabeledContent("NHTSA ID", value: String(bulletin.id))
                if let number = bulletin.manufacturerCommunicationNumber, number != bulletin.title {
                    LabeledContent("Bulletin number", value: number)
                }
                if let date = bulletin.date {
                    LabeledContent("Issued") {
                        Text(date, format: bulletinDateFormat)
                    }
                }
                if let components = bulletin.components, !components.isEmpty {
                    LabeledContent("Components", value: components.map(\.name).formatted(.list(type: .and)))
                }
            }
            if let summary = bulletin.summary, !summary.isEmpty {
                Section("NHTSA summary") { Text(summary) }
            }
            Section("Original documents") {
                switch state {
                case .loading:
                    ProgressView("Looking up documents…")
                case .unavailable:
                    Text("NHTSA documents are temporarily unavailable.")
                    Button("Try again") {
                        state = .loading
                        attempt += 1
                    }
                case let .loaded(documents):
                    if documents.isEmpty { Text("NHTSA lists no documents for this communication.") }
                    ForEach(documents) { document in
                        if let url = document.officialURL {
                            Link(destination: url) { Text(document.title) }
                        }
                    }
                }
            }
        }
        .navigationTitle("Bulletin details")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: attempt) {
            guard case .loading = state else { return }
            do {
                let documents = try await NHTSABulletinClient().documents(for: bulletin)
                try Task.checkCancellation()
                state = .loaded(documents)
            } catch {
                if !Task.isCancelled { state = .unavailable }
            }
        }
    }
}
