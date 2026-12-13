import Foundation
import Testing
@testable import DocOtto

struct NHTSARecallClientTests {
    @Test func vinDecodeSendsOnlyModelIdentifyingCharacters() throws {
        let url = try #require(NHTSARecallClient.vehicleLookupURL(vin: "1hgcm82633a004352"))
        #expect(url.host == "vpic.nhtsa.dot.gov")
        #expect(url.path == "/api/vehicles/DecodeVinValues/1HGCM826*3A")
        #expect(NHTSARecallClient.vehicleLookupURL(vin: "SAMPLEVIN2020CIVIC") == nil)
    }

    @Test func officialSearchOpensSavedVINOrFallsBackToManualEntry() throws {
        let base = "https://www.nhtsa.gov/recalls"
        let url = try #require(NHTSARecallClient.officialRecallURL(vin: "1hgcm82633a004352"))
        #expect(url.absoluteString == base + "?vymm=1HGCM82633A004352")
        #expect(NHTSARecallClient.officialRecallURL(vin: nil)?.absoluteString == base)
        #expect(NHTSARecallClient.officialRecallURL(vin: "SAMPLEVIN2020CIVIC")?.absoluteString == base)
    }

    @Test func searchEncodesModelNamesWithSpacesAndPlusSigns() throws {
        let vehicle = try #require(RecallVehicle(year: " 1998 ", make: " Honda ", model: "EV Plus+"))
        let url = try #require(NHTSARecallClient.recallLookupURL(for: vehicle))
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.queryItems == [
            URLQueryItem(name: "make", value: "Honda"),
            URLQueryItem(name: "model", value: "EV Plus+"),
            URLQueryItem(name: "modelYear", value: "1998"),
        ])
        #expect(components.percentEncodedQuery?.contains("EV%20Plus%2B") == true)
        #expect(RecallVehicle(year: "98", make: "Honda", model: "Accord") == nil)
    }

    @Test func documentedEmptyPayloadCanArriveWithHTTP400() throws {
        let data = Data(#"{"Count":0,"Message":"Results returned successfully","results":[]}"#.utf8)
        #expect(try NHTSARecallClient.decodeRecalls(data, status: 400).isEmpty)
        #expect(throws: NHTSARecallClient.Failure.serviceUnavailable) {
            try NHTSARecallClient.decodeRecalls(data, status: 503)
        }
        #expect(throws: NHTSARecallClient.Failure.serviceUnavailable) {
            try NHTSARecallClient.decodeRecalls(Data(), status: 400)
        }
    }

    @Test func decodesCampaignAndDeduplicatesByCampaignNumber() throws {
        let data = Data("""
        {
          "Count": 2,
          "results": [
            {"NHTSACampaignNumber":"00V000001","Component":"BRAKES","Remedy":"Inspect the system.","parkIt":true},
            {"NHTSACampaignNumber":"00V000001","Component":"BRAKES"}
          ]
        }
        """.utf8)
        let recalls = try NHTSARecallClient.decodeRecalls(data, status: 200)
        #expect(recalls.map(\.id) == ["00V000001"])
        #expect(recalls.first?.remedy == "Inspect the system.")
        #expect(recalls.first?.parkIt == true)
    }
}
