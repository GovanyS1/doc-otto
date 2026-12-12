import XCTest
import DocOttoDiagnostics
@testable import DocOtto

final class HistoryAnalyticsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func session(daysAgo: Double, coolant: Double?) -> ScanSession {
        ScanSession(date: now.addingTimeInterval(-daysAgo * 86_400), codes: [],
                    readings: coolant.map { [.coolantTemp: $0] } ?? [:], sample: false)
    }

    func testReportUsesOnlySessionsInTimeFrame() throws {
        let sessions = [session(daysAgo: 40, coolant: 300), session(daysAgo: 20, coolant: 190),
                        session(daysAgo: 5, coolant: 210), session(daysAgo: 1, coolant: nil)]
        let report = try XCTUnwrap(HistoryAnalytics.report(sessions, reading: .coolantTemp, frame: .days30, now: now))
        XCTAssertEqual(report.points.map(\.value), [190, 210]) // oldest first
        XCTAssertEqual(report.average, 200, accuracy: 1e-9)
        XCTAssertEqual(report.highest, 210)
        XCTAssertEqual(report.lowest, 190)
    }

    func testReportIsNilWithoutData() {
        XCTAssertNil(HistoryAnalytics.report([session(daysAgo: 1, coolant: nil)],
                                             reading: .coolantTemp, frame: .days7, now: now))
    }

    func testSessionsAreNewestFirst() {
        let result = HistoryAnalytics.inTimeFrame(
            [session(daysAgo: 10, coolant: 1), session(daysAgo: 2, coolant: 1), session(daysAgo: 100, coolant: 1)],
            .days30, now: now)
        XCTAssertEqual(result.map(\.date), [now.addingTimeInterval(-2 * 86_400), now.addingTimeInterval(-10 * 86_400)])
    }

    @MainActor
    func testLegacyRecordsKeepCodesWithoutInferringVehicleOrCompleteness() throws {
        let suite = "HistoryAnalyticsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let legacy = #"[{"id":"DEE29E02-70D7-44E6-AE8C-0D378CA3C008","date":42,"codes":["P0128"],"readings":[],"sample":false}]"#
        defaults.set(Data(legacy.utf8), forKey: "docotto.history.sessions")
        let store = ScanHistoryStore(defaults: defaults)
        let prior = try XCTUnwrap(store.sessions.first)
        XCTAssertEqual(prior.codes, ["P0128"])
        XCTAssertNil(prior.details)
        store.record(date: now, codes: [], sample: true)
        XCTAssertEqual(ScanHistoryStore(defaults: defaults).sessions.last, prior)
    }

    func testRevisionOneHistoryWithoutCategoryStatusStillDecodes() throws {
        let record = #"""
        {"id":"DEE29E02-70D7-44E6-AE8C-0D378CA3C008","date":42,"codes":["P0133"],"readings":[],"sample":false,
         "details":{"phase":"partial","categories":[{"name":"Stored","codes":["P0133"]},
                    {"name":"Pending","codes":[]},{"name":"Permanent"}],
                    "vehicle":{"vin":"1HGCM82633A004352","profileID":"vin-1HGCM82633A004352","mismatch":true}}}
        """#
        let session = try JSONDecoder().decode(ScanSession.self, from: Data(record.utf8))
        XCTAssertEqual(session.details?.phase, .partial)
        XCTAssertEqual(session.details?.categories.map(\.status), [.complete, .complete, .unavailable])
        XCTAssertEqual(session.details?.categories.map(\.countText), ["1", "0", "Unavailable"])
        XCTAssertEqual(session.details?.vehicle?.profileID, "vin-1HGCM82633A004352")
        XCTAssertEqual(session.details?.vehicle?.mismatch, true)
        let encoded = try JSONEncoder().encode(session)
        XCTAssertEqual(try JSONDecoder().decode(ScanSession.self, from: encoded), session)
    }

    @MainActor
    func testStorePersistsSessions() {
        let suite = "HistoryAnalyticsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = ScanHistoryStore(defaults: defaults)
        store.record(date: now, codes: ["P0128"], sample: true)
        XCTAssertEqual(ScanHistoryStore(defaults: defaults).sessions.first?.codes, ["P0128"])
    }
}
