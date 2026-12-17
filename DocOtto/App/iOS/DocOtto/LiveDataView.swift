import DocOttoDiagnostics
import SwiftUI
import UIKit

/// The Live tab: adapter connection and monitoring controls (Use Case #4) above the
/// customizable dashboard (Use Case #12).
///
/// Normal mode shows one widget per chosen sensor. Monitored values come from
/// `ScanViewModel` while monitoring; otherwise clearly labeled sample values are shown.
/// Edit mode (slider button) lets the user reorder, resize, remove and add widgets,
/// then Save Layout or Cancel. Each Garage vehicle keeps its own layout.
struct LiveDataView: View {
    @ObservedObject var model: ScanViewModel
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var garage: GarageStore
    @StateObject private var dashboard = DashboardViewModel()
    @State private var showConnection = false

    private var isELM: Bool { model.medium == .bluetooth || model.wifiProtocol == .standard }
    private var isDemoMonitoring: Bool { model.demoMode && model.isLive }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    if !dashboard.isEditing {
                        connectionCard
                    }
                    dataSourceLine

                    if dashboard.isLoading {
                        ProgressView()
                            .tint(OttoTheme.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 40)
                    } else if model.isLive && model.sensors.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Finding supported sensors…")
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        if dashboard.isEditing {
                            Text("Use the arrows to change the order, resize or remove widgets, then tap Save Layout.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        // Re-checks every second so readings older than five seconds turn into a dash.
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            widgetGrid(now: context.date)
                        }
                        if dashboard.isEditing {
                            addWidgetsSection
                            presetsSection
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 24)
                .padding(.bottom, 36)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
                .animation(.default, value: dashboard.layoutOnScreen)
                .animation(.default, value: dashboard.isEditing)
            }
            .background(OttoTheme.background)
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                if isDemoMonitoring {
                    // Keep Stop available while scrolling or editing the dashboard.
                    monitoringButton
                        .frame(maxWidth: 600)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                        .background(.bar)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if dashboard.isEditing {
                    editBar
                }
            }
            .overlay(alignment: .bottom) { messageBanner }
            .animation(.default, value: dashboard.message)
            .alert("Discard unsaved layout changes?", isPresented: $dashboard.showDiscardAlert) {
                Button("Discard", role: .destructive) { dashboard.discardChanges() }
                Button("Keep Editing", role: .cancel) {}
            } message: {
                Text("Your dashboard will go back to the last layout you saved.")
            }
            .sheet(isPresented: $showConnection) { ConnectionView(model: model) }
            // Each Garage vehicle has its own layout.
            .onAppear { dashboard.selectVehicle(garage.activeVehicle?.id) }
            .onChange(of: garage.activeVehicle?.id) { id in dashboard.selectVehicle(id) }
            .task { await dashboard.runSampleReadings() }
            // Hides the message banner a few seconds after it appears.
            .task(id: dashboard.message) {
                guard let message = dashboard.message else { return }
                UIAccessibility.post(notification: .announcement, argument: message)
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                if !Task.isCancelled { dashboard.clearMessage() }
            }
        }
    }

    // MARK: Top of the screen

    private var header: some View {
        HStack(alignment: .center) {
            Text(dashboard.isEditing ? "Customize Dashboard" : "Live Data")
                .font(.system(.title, design: .rounded).weight(.bold))
            Spacer()
            if !dashboard.isEditing {
                Button {
                    dashboard.startEditing()
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.title3.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .background(OttoTheme.accent.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(OttoTheme.accent)
                .disabled(dashboard.isLoading)
                .accessibilityLabel("Customize dashboard")
                .accessibilityIdentifier("customizeDashboard")
            }
        }
    }

    private var monitoringButton: some View {
        Button {
            if model.isLive { model.stopLive() } else { model.startLive() }
        } label: {
            Label(model.isLive ? "Stop monitoring" : "Start monitoring",
                  systemImage: model.isLive ? "stop.fill" : "play.fill")
                .frame(maxWidth: .infinity, minHeight: 32)
        }
        .buttonStyle(.borderedProminent)
        .tint(model.isLive ? Color.red : OttoTheme.accent)
        .accessibilityIdentifier(model.isLive ? "stopLiveMonitoring" : "startLiveMonitoring")
    }

    /// Connection row and monitoring controls.
    private var connectionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.demoMode {
                DemoModeLabel()
            } else {
                Button { showConnection = true } label: {
                    HStack {
                        Image(systemName: model.medium == .wifi ? "wifi" : "antenna.radiowaves.left.and.right")
                            .foregroundStyle(OttoTheme.accent)
                        VStack(alignment: .leading) {
                            Text(isELM ? "ELM327 connection" : "BMW ENET selected")
                            Text(model.connectionSummary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.isScanning || model.isLive)
            }

            if model.isScanning {
                Text("Finish the fault scan before starting live data.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if !model.demoMode && (!isELM || !model.hasConnection) {
                Text("Select a Bluetooth LE adapter or choose Universal OBD-II (ELM327) over Wi-Fi.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if !isDemoMonitoring {
                monitoringButton

                if !model.demoMode && !model.isLive {
                    Text("Turn on the ignition and connect to your adapter. Widgets for sensors your vehicle doesn't support will show a dash.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let error = model.liveError {
                Text(error)
                    .font(.subheadline)
                    .foregroundStyle(.red)
            }

            Text("Read-only monitoring stops when you leave Live or put the app in the background.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(OttoTheme.card, in: RoundedRectangle(cornerRadius: 18))
    }

    /// Which car the layout belongs to, and whether the numbers are real or samples.
    private var dataSourceLine: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Layout for \(garage.activeVehicle?.name ?? "no vehicle")", systemImage: "car")
                .font(.subheadline.weight(.semibold))
            HStack(spacing: 6) {
                if model.isLive && !model.demoMode {
                    Text("Live readings")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(OttoTheme.accent.opacity(0.15), in: Capsule())
                        .foregroundStyle(OttoTheme.accent)
                } else {
                    Text("Sample readings · not from your vehicle")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(OttoTheme.amber.opacity(0.15), in: Capsule())
                        .foregroundStyle(OttoTheme.amber)
                        .accessibilityIdentifier("sampleReadingsLabel")
                }
            }
            Text("Choose a different vehicle in Garage.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Widgets

    /// Rows of widgets. Two small widgets share a row; a large one fills the row.
    private func widgetGrid(now: Date) -> some View {
        let layout = dashboard.layoutOnScreen
        return VStack(spacing: 12) {
            ForEach(layout.rows) { row in
                HStack(alignment: .top, spacing: 12) {
                    ForEach(row.widgets) { widget in
                        card(for: widget, in: layout, now: now)
                    }
                    // Keeps a lone small widget at half width instead of stretching it.
                    if row.widgets.count == 1, row.widgets[0].size == .small {
                        Color.clear.frame(maxWidth: .infinity)
                    }
                }
                // Lets both cards in a row grow to the same height.
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func card(for widget: DashboardWidget, in layout: DashboardLayout, now: Date) -> some View {
        let position = layout.position(of: widget.sensor) ?? 0
        let sensor = widget.sensor
        return DashboardWidgetCard(
            widget: widget,
            display: display(for: sensor, now: now),
            isEditing: dashboard.isEditing,
            canMoveEarlier: position > 0,
            canMoveLater: position < layout.widgets.count - 1,
            canRemove: layout.canRemoveWidget,
            onMoveEarlier: { dashboard.moveEarlier(sensor) },
            onMoveLater: { dashboard.moveLater(sensor) },
            onToggleSize: { dashboard.toggleSize(sensor) },
            onRemove: { dashboard.removeWidget(sensor) }
        )
    }

    /// Adapter or demo values while monitoring (fresh ones only), otherwise sample values.
    private func display(for sensor: LivePID, now: Date) -> DashboardValueDisplay {
        if model.isLive {
            let fresh = model.readings[sensor].flatMap { sample in
                now.timeIntervalSince(sample.time) < DashboardValues.staleAfter ? sample.value : nil
            }
            return DashboardValues.display(
                for: sensor,
                value: fresh,
                isSupported: model.sensors.contains(sensor),
                format: { formatted($0, for: sensor) }
            )
        }
        return DashboardValues.display(
            for: sensor,
            value: dashboard.sampleValues[sensor],
            isSupported: true,
            format: { formatted($0, for: sensor) }
        )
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

    // MARK: Edit mode extras

    private var addWidgetsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Add widgets")
                .font(.title3.weight(.bold))
                .padding(.top, 8)

            let hidden = dashboard.layoutOnScreen.hiddenSensors
            if hidden.isEmpty {
                Text("Every sensor is already on your dashboard.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(hidden, id: \.self) { sensor in
                HStack(spacing: 12) {
                    Image(systemName: sensor.symbol)
                        .foregroundStyle(OttoTheme.accent)
                        .frame(width: 28)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(sensor.title)
                            .font(.subheadline.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        if model.isLive && !model.sensors.isEmpty && !model.sensors.contains(sensor) {
                            Text("Not supported by this car")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button {
                        dashboard.addWidget(sensor)
                    } label: {
                        Label("Add", systemImage: "plus")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .frame(height: 36)
                            .background(OttoTheme.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.black)
                    .accessibilityLabel("Add \(sensor.title)")
                }
                .padding(12)
                .background(OttoTheme.card, in: RoundedRectangle(cornerRadius: 14))
            }
        }
    }

    private var presetsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Or start from a preset")
                .font(.title3.weight(.bold))
                .padding(.top, 8)
            HStack(spacing: 10) {
                presetButton("Default", layout: .standard)
                presetButton("Minimal", layout: .minimal)
            }
        }
    }

    private func presetButton(_ title: String, layout: DashboardLayout) -> some View {
        Button {
            dashboard.applyPreset(layout)
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 18)
                .frame(height: 36)
                .overlay(Capsule().strokeBorder(OttoTheme.accent, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .foregroundStyle(OttoTheme.accent)
    }

    /// Cancel / Save Layout, pinned above the tab bar while editing.
    private var editBar: some View {
        HStack(spacing: 12) {
            Button {
                dashboard.cancelEditing()
            } label: {
                Text("Cancel")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(OttoTheme.card, in: RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("cancelLayout")

            Button {
                dashboard.saveLayout()
            } label: {
                HStack(spacing: 8) {
                    if dashboard.isSaving {
                        ProgressView()
                            .tint(.black)
                    }
                    Text(dashboard.isSaving ? "Saving…" : "Save Layout")
                }
                .font(.headline)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(OttoTheme.accent, in: RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.black)
            .accessibilityIdentifier("saveLayout")
        }
        .disabled(dashboard.isSaving)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.bar)
    }

    @ViewBuilder
    private var messageBanner: some View {
        if let message = dashboard.message {
            Text(message)
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.thinMaterial, in: Capsule())
                .padding(.horizontal, 20)
                .padding(.bottom, dashboard.isEditing ? 84 : 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityHidden(true) // Already read aloud as an announcement.
        }
    }
}

// MARK: - One widget

/// One dashboard widget: sensor name, value and an optional note.
/// In edit mode it gets a cyan border (the "visual edit indicator") and edit buttons.
private struct DashboardWidgetCard: View {
    let widget: DashboardWidget
    let display: DashboardValueDisplay
    let isEditing: Bool
    let canMoveEarlier: Bool
    let canMoveLater: Bool
    let canRemove: Bool
    let onMoveEarlier: () -> Void
    let onMoveLater: () -> Void
    let onToggleSize: () -> Void
    let onRemove: () -> Void

    private var title: String { widget.sensor.title }

    private var valueColor: Color {
        switch display.status {
        case .warning: return OttoTheme.amber
        case .unavailable, .unsupported: return .secondary
        case .normal: return .primary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Label(title, systemImage: widget.sensor.symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)

                Text(display.text)
                    .monospacedDigit()
                    .font(.system(widget.size == .large ? .largeTitle : .title2, design: .rounded).weight(.bold))
                    .foregroundStyle(valueColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .accessibilityLabel(display.text == "—" ? "Unavailable" : display.text)

                if let note = display.note {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(valueColor)
                }
            }
            // A screen reader reads this part as one sentence, e.g. "Vehicle speed, 42 mph".
            .accessibilityElement(children: .combine)

            if isEditing {
                editControls
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(OttoTheme.card, in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            if isEditing {
                RoundedRectangle(cornerRadius: 18)
                    .strokeBorder(OttoTheme.accent, lineWidth: 2)
            }
        }
    }

    private var editControls: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                iconButton("chevron.left", label: "Move \(title) earlier", enabled: canMoveEarlier, action: onMoveEarlier)
                iconButton("chevron.right", label: "Move \(title) later", enabled: canMoveLater, action: onMoveLater)
                iconButton("trash", label: "Remove \(title)", enabled: canRemove, action: onRemove)
            }
            Button(action: onToggleSize) {
                Text(widget.size == .small ? "Make wide" : "Make narrow")
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 40)
            }
            .buttonStyle(.plain)
            .foregroundStyle(OttoTheme.accent)
            .accessibilityLabel(widget.size == .small ? "Make \(title) wide" : "Make \(title) narrow")
        }
    }

    private func iconButton(
        _ symbol: String,
        label: String,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(width: 40, height: 40)
                .background(OttoTheme.accent.opacity(enabled ? 0.12 : 0.05), in: Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? OttoTheme.accent : Color.secondary)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

// MARK: - Sensor names and icons

extension LivePID {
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

    /// SF Symbol shown next to the sensor name.
    var symbol: String {
        switch self {
        case .rpm: return "gauge.with.dots.needle.67percent"
        case .speed: return "speedometer"
        case .coolant, .intake, .oil: return "thermometer"
        case .voltage: return "bolt"
        case .load: return "scalemass"
        case .throttle: return "arrow.up.circle"
        case .manifold: return "rectangle.compress.vertical"
        case .airflow: return "wind"
        case .fuel: return "fuelpump"
        case .timing: return "timer"
        case .shortTrim1, .longTrim1, .shortTrim2, .longTrim2: return "slider.horizontal.3"
        }
    }
}
