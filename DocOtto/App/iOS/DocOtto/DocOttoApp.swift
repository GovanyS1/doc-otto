import DocOttoDiagnostics
import SwiftUI

@main
struct DocOttoApp: App {
    @StateObject private var model = ScanViewModel()
    @StateObject private var settings = AppSettings()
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
                .environmentObject(auth)
                .fullScreenCover(isPresented: Binding(get: { auth.session == nil }, set: { _ in })) {AuthView(auth: auth, settings: settings)}
                .task { await auth.refreshIfNeeded(apiKey: settings.databaseKey) }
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

// The Live tab (connection, monitoring and the customizable dashboard) is in LiveDataView.swift.
