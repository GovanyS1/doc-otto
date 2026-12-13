import Foundation

struct NHTSABulletin: Decodable, Identifiable {
    struct Component: Decodable {
        let name: String
    }

    let id: Int
    let manufacturerCommunicationNumber: String?
    let subject: String?
    let summary: String?
    let communicationDate: String?
    let components: [Component]?

    enum CodingKeys: String, CodingKey {
        case id = "nhtsaIdNumber"
        case manufacturerCommunicationNumber, subject, summary, communicationDate, components
    }

    var title: String {
        if let subject, !subject.isEmpty { return subject }
        if let manufacturerCommunicationNumber, !manufacturerCommunicationNumber.isEmpty {
            return manufacturerCommunicationNumber
        }
        return String(localized: "NHTSA communication \(id)")
    }

    static func filtered(_ bulletins: [Self], by query: String) -> [Self] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return bulletins }
        return bulletins.filter { bulletin in
            let fields = [bulletin.title, bulletin.summary, bulletin.manufacturerCommunicationNumber, String(bulletin.id)]
            return fields.contains { $0?.localizedStandardContains(term) == true }
                || bulletin.components?.contains { $0.name.localizedStandardContains(term) } == true
        }
    }

    var date: Date? {
        communicationDate.flatMap { try? Date.ISO8601FormatStyle().parse($0) }
    }
}

struct NHTSABulletinDocument: Decodable, Identifiable {
    let id: Int
    let summary: String?
    let fileName: String?
    private let url: URL?

    var officialURL: URL? {
        guard let url, url.scheme == "https", url.host == "static.nhtsa.gov" else { return nil }
        return url
    }

    var title: String {
        if let summary, !summary.isEmpty { return summary }
        if let fileName, !fileName.isEmpty { return fileName }
        return String(localized: "NHTSA document")
    }
}

struct NHTSABulletinClient {
    enum Failure: Error {
        case serviceUnavailable
    }

    private struct SearchResponse: Decodable {
        struct Vehicle: Decodable {
            struct SafetyIssues: Decodable {
                let manufacturerCommunications: [NHTSABulletin]?
            }

            let safetyIssues: SafetyIssues?
        }

        struct Metadata: Decodable {
            struct Pagination: Decodable {
                let nextUrl: String?
            }

            let status: Int
            let pagination: Pagination?
        }

        let meta: Metadata
        let results: [Vehicle]
    }

    private struct DocumentResponse: Decodable {
        struct SafetyIssues: Decodable {
            struct Communication: Decodable {
                let nhtsaIdNumber: Int
                let associatedDocuments: [NHTSABulletinDocument]?
            }

            let manufacturerCommunications: [Communication]
        }

        let results: [SafetyIssues]
    }

    private let fetch: (URL) async throws -> (Data, Int)

    init(fetch: @escaping (URL) async throws -> (Data, Int) = NHTSARecallClient().fetch) {
        self.fetch = fetch
    }

    func bulletins(for vehicle: RecallVehicle) async throws -> [NHTSABulletin] {
        var bulletins: [Int: NHTSABulletin] = [:]
        var offset = 0

        while true {
            try Task.checkCancellation()
            guard let url = NHTSARecallClient.url(host: "api.nhtsa.gov", path: "/vehicles/byYmmt", query: [
                URLQueryItem(name: "modelYear", value: vehicle.year),
                URLQueryItem(name: "make", value: vehicle.make),
                URLQueryItem(name: "model", value: vehicle.model),
                URLQueryItem(name: "data", value: "manufacturercommunications"),
                URLQueryItem(name: "productDetail", value: "minimal"),
                URLQueryItem(name: "offset", value: String(offset)),
            ]) else { throw Failure.serviceUnavailable }

            let (data, status) = try await fetch(url)
            guard status == 200,
                  let page = try? JSONDecoder().decode(SearchResponse.self, from: data),
                  page.meta.status == 200 else { throw Failure.serviceUnavailable }

            // Vehicle variants can repeat the same manufacturer communication.
            for variant in page.results {
                for bulletin in variant.safetyIssues?.manufacturerCommunications ?? [] where bulletins[bulletin.id] == nil {
                    bulletins[bulletin.id] = bulletin
                }
            }

            guard let next = page.meta.pagination?.nextUrl else { break }
            let nextOffset = URLComponents(string: next)?.queryItems?
                .first(where: { $0.name == "offset" })?.value.flatMap { Int($0) }
            guard let nextOffset, nextOffset > offset else { throw Failure.serviceUnavailable }
            offset = nextOffset
        }

        return bulletins.values.sorted {
            if $0.communicationDate == $1.communicationDate { return $0.id > $1.id }
            return ($0.communicationDate ?? "") > ($1.communicationDate ?? "")
        }
    }

    func documents(for bulletin: NHTSABulletin) async throws -> [NHTSABulletinDocument] {
        guard let url = NHTSARecallClient.url(host: "api.nhtsa.gov", path: "/safetyIssues/byNhtsaId", query: [
            URLQueryItem(name: "nhtsaId", value: String(bulletin.id)),
            URLQueryItem(name: "filter", value: "issueType"),
            URLQueryItem(name: "filterValue", value: "manufacturerCommunications"),
        ]) else { throw Failure.serviceUnavailable }

        let (data, status) = try await fetch(url)
        guard status == 200,
              let response = try? JSONDecoder().decode(DocumentResponse.self, from: data),
              let match = response.results.lazy.flatMap(\.manufacturerCommunications)
                .first(where: { $0.nhtsaIdNumber == bulletin.id }) else { throw Failure.serviceUnavailable }

        var seen = Set<Int>()
        return (match.associatedDocuments ?? []).filter { $0.officialURL != nil && seen.insert($0.id).inserted }
    }
}
