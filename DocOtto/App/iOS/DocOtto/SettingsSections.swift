import SwiftUI

// Sections added to the Settings tab for Use Case 6 (Settings).
// The Scanner / Last scan sections stay in ContentView.swift.

struct DisplaySettingsSection: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Section {
            Picker("Appearance", selection: $settings.appearance) {
                ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Keep screen awake", isOn: $settings.keepScreenAwake)
        } header: {
            Text("Display")
        } footer: {
            Text("Keep screen awake stops the iPhone from locking while Doc Otto is open, so a scan isn't interrupted.")
        }
    }
}

struct UnitsSettingsSection: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Section {
            Picker("Distance & speed", selection: $settings.distanceUnit) {
                ForEach(DistanceUnit.allCases) { Text($0.title).tag($0) }
            }
            Picker("Temperature", selection: $settings.temperatureUnit) {
                ForEach(TemperatureUnit.allCases) { Text($0.title).tag($0) }
            }
            LabeledContent("Preview") {
                Text("\(settings.formatSpeed(kmh: 100)) · \(settings.formatTemperature(celsius: 90))")
                    .monospacedDigit()
            }
        } header: {
            Text("Units")
        } footer: {
            Text("Used by Live data and History.")
        }
    }
}

struct DeveloperSettingsSection: View {
    var body: some View {
        Section("Developer") {
            NavigationLink {
                DatabaseDemoView()
            } label: {
                Label("Central database", systemImage: "externaldrive.connected.to.line.below")
            }
        }
    }
}

struct AboutSettingsSection: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var confirmingReset = false

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }

    var body: some View {
        Section("About") {
            LabeledContent("Version", value: version)
            Link(destination: URL(string: "https://github.com/GovanyS1/doc-otto")!) {
                Label("Source on GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
            }
            Button("Reset settings to defaults", role: .destructive) {
                confirmingReset = true
            }
            .confirmationDialog(
                "Reset display and unit settings?",
                isPresented: $confirmingReset,
                titleVisibility: .visible
            ) {
                Button("Reset", role: .destructive) { settings.resetToDefaults() }
            } message: {
                Text("Scanner connection and the saved database key are not affected.")
            }
        }
    }
}
