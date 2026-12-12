import SwiftUI
import DocOttoDiagnostics
import Charts

/// History tab: choose Chart or Text, then view a reading report or the scan sessions.
struct HistoryView: View {
    @ObservedObject var history: ScanHistoryStore

    private enum Format { case chart, text }
    private enum Route: Hashable { case chartOptions, report, sessions }

    @State private var format: Format = .chart
    @State private var reading: ReadingType = .coolantTemp
    @State private var frame: TimeFrame = .days30
    @State private var path: [Route] = []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    Text("Review past scans and spot trends over time.")
                        .foregroundStyle(.secondary)
                }

                if history.sessions.isEmpty {
                    Section {
                        Text("No scans yet. Run a scan from the Scan tab first.")
                        Button("Explore with sample history") { history.loadSampleHistory() }
                    }
                } else {
                    Section("How do you want to view your data?") {
                        Picker("View as", selection: $format) {
                            Text("Chart · one reading over time").tag(Format.chart)
                            Text("Text · each scan session").tag(Format.text)
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    }

                    Section("Recent scans") {
                        ForEach(history.sessions.prefix(3)) { SessionRow(session: $0) }
                    }

                    Section {
                        Button("Continue") {
                            path = [format == .chart ? .chartOptions : .sessions]
                        }
                        .fontWeight(.semibold)
                    }

                    Section {
                        Button("Reload sample history") { history.loadSampleHistory() }
                        Button("Clear history", role: .destructive) { history.clear() }
                    }
                }
            }
            .navigationTitle("History")
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .chartOptions:
                    ChartOptionsView(reading: $reading, frame: $frame) { path.append(.report) }
                case .report:
                    ReportView(report: HistoryAnalytics.report(history.sessions, reading: reading, frame: frame),
                               reading: reading, frame: frame)
                case .sessions:
                    SessionsView(sessions: history.sessions, frame: $frame)
                }
            }
        }
    }
}

private struct ChartOptionsView: View {
    @Binding var reading: ReadingType
    @Binding var frame: TimeFrame
    let onGenerate: () -> Void

    var body: some View {
        Form {
            Section("1  Choose a reading") {
                Picker("Reading", selection: $reading) {
                    ForEach(ReadingType.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            Section("2  Choose a time frame") {
                TimeFramePicker(frame: $frame)
            }
            Section {
                Button("Generate report", action: onGenerate)
                    .fontWeight(.semibold)
            }
        }
        .navigationTitle("Chart options")
    }
}

private struct TimeFramePicker: View {
    @Binding var frame: TimeFrame

    var body: some View {
        Picker("Time frame", selection: $frame) {
            ForEach(TimeFrame.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
    }
}

private struct ReportView: View {
    let report: ReadingReport?
    let reading: ReadingType
    let frame: TimeFrame

    var body: some View {
        List {
            if let report {
                Section {
                    HStack {
                        stat("Average", report.average)
                        stat("Highest", report.highest)
                        stat("Lowest", report.lowest)
                    }
                }
                Section {
                    Chart(report.points) { point in
                        LineMark(x: .value("Date", point.date), y: .value(reading.title, point.value))
                        PointMark(x: .value("Date", point.date), y: .value(reading.title, point.value))
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                    .foregroundStyle(OttoTheme.accent)
                    .frame(height: 200)
                } footer: {
                    Text("\(report.points.count) scan sessions. Sample readings until real drives are logged.")
                }
            } else {
                Text("No \(reading.title.lowercased()) data in this time frame. Try a longer time frame.")
            }
        }
        .navigationTitle(reading.title)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .top) {
            Text("Last \(frame.days) days")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func stat(_ label: String, _ value: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text("\(value.formatted(.number.precision(.fractionLength(value >= 100 ? 0 : 1)))) \(reading.unit)")
                .font(.headline)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct SessionsView: View {
    let sessions: [ScanSession]
    @Binding var frame: TimeFrame

    var body: some View {
        let shown = HistoryAnalytics.inTimeFrame(sessions, frame)
        List {
            Section {
                TimeFramePicker(frame: $frame)
                LabeledContent("Sessions", value: "\(shown.count)")
                LabeledContent("Recorded codes", value: "\(shown.reduce(0) { $0 + $1.codes.count })")
                let incomplete = shown.filter { !$0.sample && $0.details?.phase != .complete }.count
                if incomplete > 0 {
                    LabeledContent("Incomplete or unverified scans", value: "\(incomplete)")
                }
            }
            Section("Newest first") {
                if shown.isEmpty {
                    Text("No scan sessions in this time frame.").foregroundStyle(.secondary)
                }
                ForEach(shown) { SessionRow(session: $0) }
            }
        }
        .navigationTitle("Scan sessions")
    }
}

private struct SessionRow: View {
    let session: ScanSession

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(session.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if session.sample {
                    Text("SAMPLE").font(.caption2.weight(.bold)).foregroundStyle(OttoTheme.accent)
                }
            }
            if let details = session.details {
                Text(details.phase.title).font(.caption.weight(.semibold))
                if let vehicle = details.vehicle {
                    Text(vehicle.label).font(.caption)
                    if vehicle.mismatch {
                        Text("VIN mismatch with Garage selection at scan start.")
                            .font(.caption).foregroundStyle(OttoTheme.amber)
                    }
                }
                if details.phase != .complete {
                    Text(details.categories.map { "\($0.name): \($0.countText)" }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(details.categories, id: \.name) { category in
                        if category.status == .partial, let detail = category.detail {
                            Text("\(category.name): \(detail)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } else if !session.sample {
                Text("Legacy scan · vehicle and completeness unknown")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !session.codes.isEmpty || session.details?.phase == .complete || (session.sample && session.details == nil) {
                Text(session.codes.isEmpty ? "No codes" : session.codes.joined(separator: "  "))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
