import XCTest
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
    func testStorePersistsSessions() {
        let suite = "HistoryAnalyticsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = ScanHistoryStore(defaults: defaults)
        store.record(date: now, codes: ["P0128"], sample: true)
        XCTAssertEqual(ScanHistoryStore(defaults: defaults).sessions.first?.codes, ["P0128"])
    }
}
