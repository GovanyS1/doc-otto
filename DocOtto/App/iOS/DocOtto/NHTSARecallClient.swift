import Foundation

struct RecallVehicle: Equatable {
    let year: String
    let make: String
    let model: String

    init?(year: String, make: String, model: String) {
        let year = year.trimmingCharacters(in: .whitespacesAndNewlines)
        let make = make.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard year.count == 4, year.utf8.allSatisfy({ (48...57).contains($0) }),
              !make.isEmpty, !model.isEmpty else { return nil }
        self.year = year
        self.make = make
        self.model = model
    }

    var title: String { "\(year) \(make) \(model)" }
}

struct NHTSARecall: Decodable, Identifiable {
    let id: String
    let component: String?
    let manufacturer: String?
    let summary: String?
    let consequence: String?
    let remedy: String?
    let parkIt: Bool?
    let parkOutside: Bool?

    enum CodingKeys: String, CodingKey {
        case id = "NHTSACampaignNumber"
        case component = "Component"
        case manufacturer = "Manufacturer"
        case summary = "Summary"
        case consequence = "Consequence"
        case remedy = "Remedy"
        case parkIt
        case parkOutside = "parkOutSide"
    }
}

struct NHTSARecallClient {
    enum Failure: Error, Equatable {
        case vehicleNotDecoded
        case serviceUnavailable
    }

    private struct VehicleResponse: Decodable {
        struct Vehicle: Decodable {
            let modelYear: String?
            let make: String?
            let model: String?

            enum CodingKeys: String, CodingKey {
                case modelYear = "ModelYear"
                case make = "Make"
                case model = "Model"
            }
        }

        let results: [Vehicle]

        enum CodingKeys: String, CodingKey {
            case results = "Results"
        }
    }

    private struct RecallResponse: Decodable {
        let count: Int
        let results: [NHTSARecall]

        enum CodingKeys: String, CodingKey {
            case count = "Count"
            case results
        }
    }

    func decodeVehicle(vin: String) async throws -> RecallVehicle {
        guard let url = Self.vehicleLookupURL(vin: vin) else { throw Failure.vehicleNotDecoded }
        let (data, status) = try await fetch(url)
        guard status == 200,
              let result = try? JSONDecoder().decode(VehicleResponse.self, from: data) else {
            throw Failure.serviceUnavailable
        }
        guard let match = result.results.first,
              let vehicle = RecallVehicle(year: match.modelYear ?? "", make: match.make ?? "",
                                          model: match.model ?? "") else {
            throw Failure.vehicleNotDecoded
        }
        return vehicle
    }

    func recalls(for vehicle: RecallVehicle) async throws -> [NHTSARecall] {
        guard let url = Self.recallLookupURL(for: vehicle) else { throw Failure.serviceUnavailable }
        let (data, status) = try await fetch(url)
        return try Self.decodeRecalls(data, status: status)
    }

    static func vehicleLookupURL(vin: String) -> URL? {
        let vin = vin.uppercased()
        guard VINValidation.error(for: vin) == nil, VINValidation.sanitize(vin) == vin else { return nil }
        // vPIC can identify the model without the check digit or production sequence.
        let partialVIN = "\(vin.prefix(8))*\(vin.dropFirst(9).prefix(2))"
        return url(host: "vpic.nhtsa.dot.gov", path: "/api/vehicles/DecodeVinValues/\(partialVIN)",
                   query: [URLQueryItem(name: "format", value: "json")])
    }

    static func recallLookupURL(for vehicle: RecallVehicle) -> URL? {
        url(host: "api.nhtsa.gov", path: "/recalls/recallsByVehicle", query: [
            URLQueryItem(name: "make", value: vehicle.make),
            URLQueryItem(name: "model", value: vehicle.model),
            URLQueryItem(name: "modelYear", value: vehicle.year),
        ])
    }

    static func officialRecallURL(vin: String?) -> URL? {
        // NHTSA's recall search uses vymm for both VIN and model searches.
        var query: [URLQueryItem] = []
        if let vin = vin?.uppercased(), VINValidation.error(for: vin) == nil,
           VINValidation.sanitize(vin) == vin {
            query = [URLQueryItem(name: "vymm", value: vin)]
        }
        return url(host: "www.nhtsa.gov", path: "/recalls", query: query)
    }

    static func decodeRecalls(_ data: Data, status: Int) throws -> [NHTSARecall] {
        guard status == 200 || status == 400,
              let response = try? JSONDecoder().decode(RecallResponse.self, from: data),
              response.count == response.results.count,
              status == 200 || response.results.isEmpty else {
            throw Failure.serviceUnavailable
        }
        // NHTSA identifies each campaign by its campaign number.
        var seen: Set<String> = []
        return response.results.filter { seen.insert($0.id).inserted }
    }

    private func fetch(_ url: URL) async throws -> (Data, Int) {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw Failure.serviceUnavailable }
        return (data, http.statusCode)
    }

    private static func url(host: String, path: String, query: [URLQueryItem]) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = path
        components.queryItems = query.isEmpty ? nil : query
        // NHTSA parses query values as form data, where a literal plus would become a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }
}
