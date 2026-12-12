import Foundation
import Combine
import DocOttoDiagnostics

// Historical Data Analytics (bare minimum, per the DocOtto Prototype document):
// past scan sessions, plus one reading charted over a chosen time frame.
// Android counterpart: DocOtto/App/Android/.../HistoryData.kt

enum ReadingType: String, CaseIterable, Identifiable, Codable {
    case coolantTemp, engineRPM, batteryVoltage, speed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .coolantTemp: return "Coolant temp"
        case .engineRPM: return "Engine RPM"
        case .batteryVoltage: return "Battery voltage"
        case .speed: return "Speed"
        }
    }

    var unit: String {
        switch self {
        case .coolantTemp: return "°F"
        case .engineRPM: return "rpm"
        case .batteryVoltage: return "V"
        case .speed: return "mph"
        }
    }
}

enum TimeFrame: Int, CaseIterable, Identifiable {
    case days7 = 7, days30 = 30, days90 = 90, year1 = 365

    var id: Int { rawValue }
    var days: Int { rawValue }
    var title: String {
        switch self {
        case .days7: return "7D"
        case .days30: return "30D"
        case .days90: return "90D"
        case .year1: return "1Y"
        }
    }
}

enum ScanPhase: String, Codable {
    case idle, connecting, readingVIN, readingFaults, complete, partial, failed, cancelled

    var isActive: Bool {
        self == .connecting || self == .readingVIN || self == .readingFaults
    }

    var title: String {
        switch self {
        case .complete: return "Scan completed"
        case .partial: return "Scan partially completed"
        case .failed: return "Scan failed"
        case .cancelled: return "Scan cancelled"
        case .idle: return "No scan results yet."
        case .connecting, .readingVIN, .readingFaults: return "Scanning…"
        }
    }
}

struct ScanCategory: Codable, Equatable {
    let name: String
    /// nil means no reliable codes. Only an explicit empty reply has a count of zero.
    let codes: [String]?
    let status: OBDModeStatus
    let detail: String?

    init(name: String, codes: [String]?, status: OBDModeStatus? = nil, detail: String? = nil) {
        self.name = name
        self.codes = codes
        self.status = status ?? (codes == nil ? .unavailable : .complete)
        self.detail = detail
    }

    // Revision 1 stored nil/[]/codes but no per-category status or explanation.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(name: try values.decode(String.self, forKey: .name),
                  codes: try values.decodeIfPresent([String].self, forKey: .codes),
                  status: try values.decodeIfPresent(OBDModeStatus.self, forKey: .status),
                  detail: try values.decodeIfPresent(String.self, forKey: .detail))
    }

    var countText: String {
        switch status {
        case .complete: return codes.map { String($0.count) } ?? "Unavailable"
        case .partial: return codes.map { "\($0.count) · Partial" } ?? "Unavailable"
        case .unsupported: return "Unsupported"
        case .unavailable: return "Unavailable"
        case .failed: return "Failed"
        case .notAttempted: return "Not attempted"
        }
    }
}

struct ScanDetails: Codable, Equatable {
    let phase: ScanPhase
    let categories: [ScanCategory]
    let vehicle: ScanVehicle? // Demo scans have no real vehicle.

    var unavailableCategories: [String] {
        categories.filter { $0.status == .unavailable }.map(\.name)
    }
}

/// One saved scan session. `readings` holds one average value per reading for that drive.
struct ScanSession: Codable, Identifiable, Equatable {
    var id = UUID()
    let date: Date
    let codes: [String]
    let readings: [ReadingType: Double]
    let sample: Bool
    // Missing on legacy records. Do not infer a clean read or a Garage vehicle.
    var details: ScanDetails? = nil
}

struct ReadingPoint: Identifiable, Equatable {
    let date: Date
    let value: Double
    var id: Date { date }
}

struct ReadingReport: Equatable {
    let points: [ReadingPoint] // oldest first
    let average: Double
    let highest: Double
    let lowest: Double
}

enum HistoryAnalytics {
    static func inTimeFrame(_ sessions: [ScanSession], _ frame: TimeFrame, now: Date = Date()) -> [ScanSession] {
        let cutoff = now.addingTimeInterval(-Double(frame.days) * 86_400)
        return sessions.filter { $0.date >= cutoff }.sorted { $0.date > $1.date }
    }

    /// Returns nil when no session in the time frame recorded this reading.
    static func report(_ sessions: [ScanSession], reading: ReadingType, frame: TimeFrame,
                       now: Date = Date()) -> ReadingReport? {
        let points = inTimeFrame(sessions, frame, now: now)
            .compactMap { s in s.readings[reading].map { ReadingPoint(date: s.date, value: $0) } }
            .sorted { $0.date < $1.date }
        guard !points.isEmpty else { return nil }
        let values = points.map(\.value)
        return ReadingReport(points: points,
                             average: values.reduce(0, +) / Double(values.count),
                             highest: values.max()!,
                             lowest: values.min()!)
    }
}

/// Clearly labeled sample sessions so the screens work before real logged drives exist.
enum SampleHistory {
    static func generate(now: Date = Date()) -> [ScanSession] {
        (0..<12).map { i in
            let daysAgo = 2 + i * 7 // one drive a week for ~12 weeks
            let codes: [String]
            switch i {
            case 0: codes = ["P0128"]
            case 4: codes = ["P0171", "P0300"]
            default: codes = []
            }
            return ScanSession(
                date: now.addingTimeInterval(-Double(daysAgo) * 86_400),
                codes: codes,
                readings: [
                    .coolantTemp: 188 + Double(11 - i) * 2.5 + Double(i % 3) * 3, // slowly rising
                    .engineRPM: 1900 + Double(i % 4) * 120,
                    .batteryVoltage: 14.1 - Double(i % 3) * 0.2,
                    .speed: 28 + Double(i % 5) * 4,
                ],
                sample: true
            )
        }
    }
}

/// Saves scan sessions on the phone (cloud sync can replace this later).
@MainActor
final class ScanHistoryStore: ObservableObject {
    @Published private(set) var sessions: [ScanSession]

    private let defaults: UserDefaults
    private let key = "docotto.history.sessions"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key),
           let saved = try? JSONDecoder().decode([ScanSession].self, from: data) {
            sessions = saved
        } else {
            sessions = []
        }
    }

    func record(date: Date, codes: [String], sample: Bool, details: ScanDetails? = nil) {
        save(sessions + [ScanSession(date: date, codes: codes, readings: [:], sample: sample,
                                     details: details)])
    }

    func loadSampleHistory() {
        save(SampleHistory.generate() + sessions.filter { !$0.sample })
    }

    func clear() { save([]) }

    private func save(_ list: [ScanSession]) {
        sessions = Array(list.sorted { $0.date > $1.date }.prefix(200))
        if let data = try? JSONEncoder().encode(sessions) {
            defaults.set(data, forKey: key)
        }
    }
}
