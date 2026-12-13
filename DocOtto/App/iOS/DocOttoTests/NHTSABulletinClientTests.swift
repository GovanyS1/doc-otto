import Foundation
import Testing
@testable import DocOtto

struct NHTSABulletinClientTests {
    @Test func filtersAllBulletinsBeforeLimitingVisibleRows() {
        let results = (1...12).map { id in
            NHTSABulletin(id: id, manufacturerCommunicationNumber: "TSB-#" + String(id),
                          subject: "Inspection", summary: id > 10 ? "Oil leak" : nil,
                          communicationDate: nil, components: id == 12 ? [.init(name: "Engine")] : nil)
        }
        #expect(NHTSABulletin.filtered(results, by: "  OIL  ").map(\.id) == [11, 12])
        #expect(NHTSABulletin.filtered(results, by: "engine").map(\.id) == [12])
        #expect(NHTSABulletin.filtered(results, by: "tsb-#11").map(\.id) == [11])
        #expect(NHTSABulletin.filtered(results, by: "inspection").count == 12)
        #expect(NHTSABulletin.filtered(results, by: "  ").count == 12)
        #expect(NHTSABulletin.filtered(results, by: "brakes").isEmpty)
    }

    @Test func searchesAllPagesAndDeduplicatesAcrossVariants() async throws {
        let client = NHTSABulletinClient { url in
            let query = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            #expect(url.path == "/vehicles/byYmmt")
            #expect(query.contains(URLQueryItem(name: "data", value: "manufacturercommunications")))
            #expect(query.contains(URLQueryItem(name: "model", value: "Model Plus+")))
            #expect(url.absoluteString.contains("Model%20Plus%2B"))
            let offset = query.first { $0.name == "offset" }?.value
            switch offset {
            case "0":
                return (Data("""
                {
                  "meta":{"status":200,"pagination":{"nextUrl":"https://api.nhtsa.gov/vehicles/byYmmt?offset=2"}},
                  "results":[
                    {"safetyIssues":{"manufacturerCommunications":[{"nhtsaIdNumber":1,"subject":"Older","communicationDate":"2020-10-01T00:00:00Z"}]}},
                    {"safetyIssues":{"manufacturerCommunications":[{"nhtsaIdNumber":1,"subject":"Older"}]}}
                  ]
                }
                """.utf8), 200)
            case "2":
                return (Data("""
                {
                  "meta":{"status":200,"pagination":{"nextUrl":null}},
                  "results":[{"safetyIssues":{"manufacturerCommunications":[{"nhtsaIdNumber":2,"manufacturerCommunicationNumber":"TSB-2","communicationDate":"2021-04-01T00:00:00Z"}]}}]
                }
                """.utf8), 200)
            default:
                Issue.record("Unexpected page offset")
                throw NHTSABulletinClient.Failure.serviceUnavailable
            }
        }
        let vehicle = try #require(RecallVehicle(year: "2020", make: "Sample", model: "Model Plus+"))
        let results = try await client.bulletins(for: vehicle)
        #expect(results.map(\.id) == [2, 1])
        #expect(results.first?.title == "TSB-2")
        #expect(results.first?.date != nil)
    }

    @Test func distinguishesEmptyResultsFromServiceFailure() async throws {
        let vehicle = try #require(RecallVehicle(year: "2020", make: "Sample", model: "Example"))
        let empty = Data(#"{"meta":{"status":200},"results":[]}"#.utf8)
        let available = NHTSABulletinClient { _ in (empty, 200) }
        let unavailable = NHTSABulletinClient { _ in (empty, 503) }
        #expect(try await available.bulletins(for: vehicle).isEmpty)
        await #expect(throws: NHTSABulletinClient.Failure.self) {
            try await unavailable.bulletins(for: vehicle)
        }
    }

    @Test func resolvesOriginalDocumentsForTheSelectedCommunication() async throws {
        let bulletin = try JSONDecoder().decode(
            NHTSABulletin.self, from: Data(#"{"nhtsaIdNumber":123}"#.utf8)
        )
        let client = NHTSABulletinClient { url in
            let query = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            #expect(url.path == "/safetyIssues/byNhtsaId")
            #expect(query.contains(URLQueryItem(name: "nhtsaId", value: "123")))
            #expect(query.contains(URLQueryItem(name: "filterValue", value: "manufacturerCommunications")))
            return (Data("""
            {"results":[{"manufacturerCommunications":[
              {"nhtsaIdNumber":124,"associatedDocuments":[]},
              {"nhtsaIdNumber":123,"associatedDocuments":[
                {"id":7,"summary":"Dealer letter","url":"https://static.nhtsa.gov/odi/tsbs/2020/sample.pdf"},
                {"id":8,"fileName":"offsite.pdf","url":"https://example.com/offsite.pdf"}
              ]}
            ]}]}
            """.utf8), 200)
        }
        let documents = try await client.documents(for: bulletin)
        #expect(documents.map(\.id) == [7])
        #expect(documents.first?.title == "Dealer letter")
    }
}
