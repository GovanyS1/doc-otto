import DocOttoDiagnostics
import SwiftUI

@main
struct DocOttoApp: App {
    @StateObject private var model = ScanViewModel()
    @StateObject private var settings = AppSettings()
    @StateObject private var history = ScanHistoryStore()
    @StateObject private var garage = GarageStore()
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab: AppTab = .scan

    var body: some Scene {
        WindowGroup {
            TabView(selection: $selectedTab) {
                ContentView(model: model, onOpenSettings: { selectedTab = .settings })
                    .tabItem { Label("Scan", systemImage: "waveform.path.ecg") }
                    .tag(AppTab.scan)

                LiveDataView(model: model)
                    .tabItem { Label("Live", systemImage: "speedometer") }
                    .tag(AppTab.live)

                HistoryView(history: history)
                .tabItem { Label("History", systemImage: "clock.arrow.circlepath") }
                .tag(AppTab.history)

                GarageView(store: garage)
                .tabItem { Label("Garage", systemImage: "car") }
                .tag(AppTab.garage)

                PrototypeSettingsView(model: model)
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppTab.settings)
            }
                // SwiftUI supplies the native floating Liquid Glass tab bar on
                // iOS 26+ and a standard system tab bar on earlier versions.
                .tint(OttoTheme.accent)
                .environmentObject(settings)
                .environmentObject(garage)
                .preferredColorScheme(settings.appearance.colorScheme)
                .onAppear { settings.applyScreenAwake() }
                // Save every finished scan to History.
                .onChange(of: model.result) { scan in
                    guard let scan else { return }
                    history.record(date: scan.finishedAt, codes: scan.faultRead.faults.map(\.code),
                                   sample: model.isDemo)
                }
                .onChange(of: model.genericResult) { scan in
                    guard let scan else { return }
                    history.record(date: scan.finishedAt, codes: scan.codes.map(\.code), sample: model.isDemo)
                }
                .onChange(of: selectedTab) { tab in
                    if tab != .live { model.stopLive() }
                }
                .onChange(of: scenePhase) { phase in
                    // A permission alert makes the app inactive; only backgrounding
                    // ends a scan, so the Local Network prompt can be answered.
                    if phase == .background { model.suspend() }
                }
                .task {
                    #if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("--demo") {
                        model.startDemo()
                    }
                    #endif
                }
        }
    }
}

private enum AppTab: Hashable {
    case scan
    case live
    case history
    case garage
    case settings
}

private struct LiveDataView: View {
    @ObservedObject var model: ScanViewModel
    @EnvironmentObject private var settings: AppSettings
    @State private var showConnection = false

    private var isELM: Bool { model.medium == .bluetooth || model.wifiProtocol == .standard }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { showConnection = true } label: {
                        HStack {
                            Image(systemName: model.medium == .wifi ? "wifi" : "antenna.radiowaves.left.and.right")
                            VStack(alignment: .leading) {
                                Text(isELM ? "ELM327 connection" : "BMW ENET selected")
                                Text(model.connectionSummary).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption)
                        }
                    }
                    .disabled(model.isScanning || model.isLive)
                    if model.isScanning {
                        Text("Finish the fault scan before starting live data.")
                    } else if !isELM || !model.hasConnection {
                        Text("Select a Bluetooth LE adapter or choose Universal OBD-II (ELM327) over Wi-Fi.")
                    } else {
                        Button {
                            if model.isLive { model.stopLive() } else { model.startLive() }
                        } label: {
                            Label(model.isLive ? "Stop monitoring" : "Start monitoring",
                                  systemImage: model.isLive ? "stop.fill" : "play.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(model.isLive ? Color.red : OttoTheme.accent)
                    }
                    if let error = model.liveError {
                        Text(error).foregroundStyle(.red)
                    }
                } footer: {
                    Text("Read-only monitoring stops when you leave Live or put the app in the background.")
                }

                if model.isLive && model.sensors.isEmpty {
                    HStack {
                        ProgressView()
                        Text("Finding supported sensors…")
                    }
                } else if model.isLive {
                    Section {
                        ForEach(model.sensors, id: \.self) { pid in
                            TimelineView(.periodic(from: .now, by: 1)) { context in
                                HStack {
                                    Text(pid.title)
                                    Spacer()
                                    if let sample = model.readings[pid],
                                       context.date.timeIntervalSince(sample.time) < 5 {
                                        Text(formatted(sample.value, for: pid))
                                            .font(.headline.monospacedDigit())
                                            .foregroundStyle(OttoTheme.accent)
                                    } else {
                                        Text("—").foregroundStyle(.secondary)
                                            .accessibilityLabel("Unavailable")
                                    }
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                    } header: {
                        Text("Supported sensors (\(model.sensors.count))")
                    } footer: {
                        Text("A dash means the reading is missing, ambiguous or more than five seconds old.")
                    }
                } else if isELM && model.hasConnection {
                    Section("Before connecting") {
                        Text("Turn on the ignition and connect to your adapter. Only sensors supported by your vehicle will appear.")
                    }
                }
            }
            .navigationTitle("Live Data")
            .sheet(isPresented: $showConnection) { ConnectionView(model: model) }
        }
    }

    private func formatted(_ value: Double, for pid: LivePID) -> String {
        switch pid {
        case .speed: return settings.formatSpeed(kmh: value)
        case .coolant, .oil, .intake: return settings.formatTemperature(celsius: value)
        case .rpm: return String(format: "%.0f rpm", value)
        case .manifold: return String(format: "%.0f kPa", value)
        case .voltage: return String(format: "%.2f V", value)
        case .airflow: return String(format: "%.2f g/s", value)
        case .timing: return String(format: "%.1f°", value)
        default: return String(format: "%.1f%%", value)
        }
    }
}

private extension LivePID {
    var title: String {
        switch self {
        case .rpm: return "Engine speed"
        case .speed: return "Vehicle speed"
        case .coolant: return "Coolant"
        case .voltage: return "Control module voltage"
        case .load: return "Engine load"
        case .throttle: return "Throttle position"
        case .intake: return "Intake air"
        case .oil: return "Engine oil temperature"
        case .manifold: return "Manifold absolute pressure"
        case .airflow: return "Mass airflow"
        case .fuel: return "Fuel level"
        case .timing: return "Ignition timing"
        case .shortTrim1: return "Short-term fuel trim · Bank 1"
        case .longTrim1: return "Long-term fuel trim · Bank 1"
        case .shortTrim2: return "Short-term fuel trim · Bank 2"
        case .longTrim2: return "Long-term fuel trim · Bank 2"
        }
    }
}
