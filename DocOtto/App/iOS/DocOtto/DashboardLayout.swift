import DocOttoDiagnostics
import Foundation

// Customizable Live dashboard (Use Case #12, FR #10): layout rules, value display
// and labeled sample readings. Nothing here draws on screen, so it is easy to test.
// Each widget shows one standard Mode 01 sensor (`LivePID`).

/// `small` takes half the screen width, `large` takes the full width.
enum DashboardWidgetSize: String {
    case small
    case large

    var toggled: DashboardWidgetSize { self == .small ? .large : .small }
}

/// One widget that is ON the dashboard: which sensor it shows and how big it is.
struct DashboardWidget: Equatable, Identifiable {
    let sensor: LivePID
    var size: DashboardWidgetSize = .small

    var id: LivePID { sensor }
}

/// A row on screen: one large widget, or one or two small widgets side by side.
struct DashboardRow: Identifiable, Equatable {
    let widgets: [DashboardWidget]

    var id: String { widgets.map { String($0.sensor.rawValue) }.joined(separator: "+") }
}

/// The dashboard layout for ONE Garage vehicle.
///
/// `widgets` lists the widgets that are shown, in screen order (left to right,
/// top to bottom). A sensor that is not in the list is hidden.
///
/// This is a struct, so assigning it to another variable makes a separate copy.
/// That is what makes Cancel work: the view model edits a copy (`draftLayout`)
/// and the saved layout (`savedLayout`) only changes when you tap Save Layout.
struct DashboardLayout: Equatable {
    var widgets: [DashboardWidget]

    /// Sensors that are not on the dashboard right now (listed under "Add widgets").
    var hiddenSensors: [LivePID] {
        LivePID.allCases.filter { sensor in !widgets.contains { $0.sensor == sensor } }
    }

    /// Use Case #12, extension 5a: the user may not remove the very last widget.
    var canRemoveWidget: Bool { widgets.count > 1 }

    /// Groups the widgets into screen rows. Two small widgets share a row;
    /// a large widget always gets a row to itself.
    var rows: [DashboardRow] {
        var result: [DashboardRow] = []
        var waitingSmall: DashboardWidget?
        for widget in widgets {
            if widget.size == .large {
                if let small = waitingSmall {
                    result.append(DashboardRow(widgets: [small]))
                    waitingSmall = nil
                }
                result.append(DashboardRow(widgets: [widget]))
            } else if let small = waitingSmall {
                result.append(DashboardRow(widgets: [small, widget]))
                waitingSmall = nil
            } else {
                waitingSmall = widget
            }
        }
        if let small = waitingSmall {
            result.append(DashboardRow(widgets: [small]))
        }
        return result
    }

    func position(of sensor: LivePID) -> Int? {
        widgets.firstIndex { $0.sensor == sensor }
    }

    mutating func moveEarlier(_ sensor: LivePID) { move(sensor, by: -1) }

    mutating func moveLater(_ sensor: LivePID) { move(sensor, by: 1) }

    private mutating func move(_ sensor: LivePID, by offset: Int) {
        guard let from = position(of: sensor) else { return }
        let to = from + offset
        guard widgets.indices.contains(to) else { return }
        widgets.swapAt(from, to)
    }

    mutating func remove(_ sensor: LivePID) {
        guard canRemoveWidget else { return }
        widgets.removeAll { $0.sensor == sensor }
    }

    mutating func add(_ sensor: LivePID) {
        guard position(of: sensor) == nil else { return }
        widgets.append(DashboardWidget(sensor: sensor))
    }

    mutating func toggleSize(_ sensor: LivePID) {
        guard let index = position(of: sensor) else { return }
        widgets[index].size = widgets[index].size.toggled
    }

    /// Short text such as "0D:small,0C:large" (Mode 01 PID numbers in hex), so the
    /// saved value stays stable even if sensor names change. A Supabase version
    /// could store this same text in a column.
    func encoded() -> String {
        widgets
            .map { String(format: "%02X", $0.sensor.rawValue) + ":" + $0.size.rawValue }
            .joined(separator: ",")
    }

    /// Reads text made by `encoded()`. Unknown entries are skipped. Returns nil if
    /// nothing usable is left, so the caller can fall back to `.standard`.
    static func decode(_ text: String) -> DashboardLayout? {
        var widgets: [DashboardWidget] = []
        for part in text.split(separator: ",") {
            let pieces = part.trimmingCharacters(in: .whitespaces).split(separator: ":").map(String.init)
            guard let first = pieces.first,
                  let number = UInt8(first, radix: 16),
                  let sensor = LivePID(rawValue: number),
                  !widgets.contains(where: { $0.sensor == sensor }) else { continue }
            let size = pieces.count > 1 ? DashboardWidgetSize(rawValue: pieces[1]) ?? .small : .small
            widgets.append(DashboardWidget(sensor: sensor, size: size))
        }
        return widgets.isEmpty ? nil : DashboardLayout(widgets: widgets)
    }

    /// Use Case #12, extension 2a: the preset used when a car has no saved layout.
    static let standard = DashboardLayout(widgets: [
        DashboardWidget(sensor: .speed),
        DashboardWidget(sensor: .rpm),
        DashboardWidget(sensor: .coolant),
        DashboardWidget(sensor: .throttle),
        DashboardWidget(sensor: .load),
        DashboardWidget(sensor: .voltage),
        DashboardWidget(sensor: .fuel, size: .large),
    ])

    /// The "Minimalist" quick preset from the Use Case #12 open issues.
    static let minimal = DashboardLayout(widgets: [
        DashboardWidget(sensor: .speed, size: .large),
        DashboardWidget(sensor: .coolant, size: .large),
    ])
}

// MARK: - What a widget shows

enum DashboardValueStatus {
    case normal
    case warning
    case unavailable
    case unsupported
}

/// The text one widget displays, plus an optional note under it.
struct DashboardValueDisplay: Equatable {
    let text: String
    var status: DashboardValueStatus = .normal
    var note: String?
}

enum DashboardValues {
    /// Matches the Live list rule: older readings appear as a dash.
    static let staleAfter: TimeInterval = 5
    /// Coolant above this (°C, about 230°F) is shown in amber with a note.
    static let coolantWarningCelsius = 110.0

    /// `value` is in the sensor's native metric unit, or nil when there is no
    /// fresh reading. `format` turns it into text using the user's Settings units.
    static func display(
        for sensor: LivePID,
        value: Double?,
        isSupported: Bool,
        format: (Double) -> String
    ) -> DashboardValueDisplay {
        guard isSupported else {
            return DashboardValueDisplay(text: "—", status: .unsupported, note: "Not supported by this car")
        }
        guard let value else {
            return DashboardValueDisplay(text: "—", status: .unavailable, note: "No recent reading")
        }
        if sensor == .coolant, value > coolantWarningCelsius {
            return DashboardValueDisplay(text: format(value), status: .warning, note: "Running hot")
        }
        return DashboardValueDisplay(text: format(value))
    }
}

// MARK: - Sample readings

/// Synthetic values for every sensor, in native metric units, so the dashboard
/// can be tried without an adapter. The screen always labels them as samples.
struct DashboardSampleReadings {
    private var speed = 40.0 // km/h
    private var coolant = 60.0 // °C
    private var fuel = 62.0 // %

    mutating func next() -> [LivePID: Double] {
        speed = min(max(speed + Double.random(in: -6...6), 0), 110)
        coolant = coolant < 90 ? coolant + 1.5 : 90 + Double.random(in: 0...4)
        fuel = max(fuel - 0.01, 5)
        let throttle = min(max(14 + speed * 0.25 + Double.random(in: -3...3), 0), 100)
        let load = min(max(18 + throttle * 0.8 + Double.random(in: -4...4), 0), 100)

        var values: [LivePID: Double] = [:]
        values[.rpm] = 750 + speed * 22 + Double.random(in: -50...50)
        values[.speed] = speed
        values[.coolant] = coolant
        values[.voltage] = 14.1 + Double.random(in: -0.2...0.2)
        values[.load] = load
        values[.throttle] = throttle
        values[.intake] = 28 + Double.random(in: -1...1)
        values[.oil] = coolant + 6
        values[.manifold] = 30 + load * 0.7
        values[.airflow] = 2.5 + speed * 0.15
        values[.fuel] = fuel
        values[.timing] = 8 + speed * 0.1
        values[.shortTrim1] = Double.random(in: -3...3)
        values[.longTrim1] = 1.6
        values[.shortTrim2] = Double.random(in: -3...3)
        values[.longTrim2] = -0.8
        return values
    }
}
