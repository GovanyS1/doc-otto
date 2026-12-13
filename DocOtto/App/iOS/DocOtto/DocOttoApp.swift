import DocOttoDiagnostics
import SwiftUI

@main
struct DocOttoApp: App {
    @StateObject private var model = ScanViewModel()
    @StateObject private var settings = AppSettings()
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab: AppTab = .scan

    var body: some Scene {
        WindowGroup {
            TabView(selection: $selectedTab) {
                ContentView(model: model, onOpenSettings: { selectedTab = .settings })
                    .ottoTab(.scan)

                LiveDataView(model: model)
                    .ottoTab(.live)

                HistoryView(history: model.history)
                    .ottoTab(.history)

                GarageView(store: model.garage)
                    .ottoTab(.garage)

                PrototypeSettingsView(model: model)
                    .ottoTab(.settings)
            }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if !AppTab.usesNativeGlass {
                        FloatingTabBar(selection: $selectedTab)
                    }
                }
                .tint(OttoTheme.accent)
                .environmentObject(settings)
                .environmentObject(model.garage)
                .preferredColorScheme(settings.appearance.colorScheme)
                .onAppear { settings.applyScreenAwake() }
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

private enum AppTab: String, CaseIterable {
    case scan = "Scan"
    case live = "Live"
    case history = "History"
    case garage = "Garage"
    case settings = "Settings"

    static var usesNativeGlass: Bool {
        #if compiler(>=6.2)
        if #available(iOS 26, *) { return true }
        #endif
        return false
    }

    var symbol: String {
        switch self {
        case .scan: return "waveform.path.ecg"
        case .live: return "speedometer"
        case .history: return "clock.arrow.circlepath"
        case .garage: return "car"
        case .settings: return "gearshape"
        }
    }
}

private extension View {
    func ottoTab(_ tab: AppTab) -> some View {
        self.toolbar(AppTab.usesNativeGlass ? .automatic : .hidden, for: .tabBar)
            .tabItem { Label(tab.rawValue, systemImage: tab.symbol) }
            .tag(tab)
    }
}

// Keep the system TabView and its navigation stacks on older SDKs and devices.
private struct FloatingTabBar: View {
    @Binding var selection: AppTab
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Namespace private var highlight

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases, id: \.self) { tab in
                let active = selection == tab
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                        selection = tab
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 22, weight: .medium))
                            .frame(height: 24)
                        Text(tab.rawValue)
                            .font(.caption2.weight(.medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .foregroundStyle(active ? OttoTheme.accent : Color.primary)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background {
                        if active {
                            Capsule()
                                .fill(Color.black.opacity(reduceTransparency ? 1 : 0.85))
                                .matchedGeometryEffect(id: "selection", in: highlight)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(tab.rawValue))
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(4)
        .background {
            if reduceTransparency {
                Capsule().fill(Color(uiColor: .secondarySystemBackground))
            } else {
                Capsule().fill(.regularMaterial)
            }
        }
        .overlay {
            Capsule().strokeBorder(
                LinearGradient(colors: [.white.opacity(0.32), .primary.opacity(0.06), .white.opacity(0.18)],
                               startPoint: .top, endPoint: .bottom), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
        .frame(maxWidth: 540)
        .padding(.horizontal, 18)
        .padding(.bottom, 6)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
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
                    if model.demoMode {
                        DemoModeLabel()
                    } else {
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
                    }
                    if model.isScanning {
                        Text("Finish the fault scan before starting live data.")
                    } else if !model.demoMode && (!isELM || !model.hasConnection) {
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
                } else if !model.demoMode && isELM && model.hasConnection {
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
