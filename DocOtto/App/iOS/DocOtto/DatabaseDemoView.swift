import SwiftUI

/// Settings > Developer > Central database.
/// Demonstrates saving to and retrieving from the team's Supabase database.
struct DatabaseDemoView: View {
    @EnvironmentObject private var settings: AppSettings

    @State private var keyDraft = ""
    @State private var rows: [DemoRow] = []
    @State private var lastInserted: DemoRow?
    @State private var status = "Not connected yet."
    @State private var isWorking = false
    @State private var errorText: String?

    var body: some View {
        List {
            Section {
                LabeledContent("Project", value: SupabaseDemoClient.projectURL.host ?? "")
                LabeledContent("Table", value: "public.\(SupabaseDemoClient.table)")
                LabeledContent("Key", value: settings.databaseKey == nil ? "Not set" : "Saved in Keychain")
            } header: {
                Text("Supabase")
            }

            Section {
                SecureField("sb_publishable_…", text: $keyDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Save key") {
                    settings.saveDatabaseKey(keyDraft)
                    keyDraft = ""
                    status = settings.databaseKey == nil ? "Key removed." : "Key saved."
                }
                .disabled(keyDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                if settings.hasDatabaseKey {
                    Button("Remove saved key", role: .destructive) {
                        settings.saveDatabaseKey("")
                        status = "Key removed."
                    }
                }
            } header: {
                Text("Publishable key")
            } footer: {
                Text("Supabase dashboard → Connect → copy the publishable key. It is stored only in this iPhone's Keychain, never in the repository.")
            }

            Section {
                Button {
                    Task { await insert() }
                } label: {
                    Label("Save a test row", systemImage: "square.and.arrow.up")
                }
                Button {
                    Task { await load() }
                } label: {
                    Label("Load recent rows", systemImage: "square.and.arrow.down")
                }
            } header: {
                Text("Demo")
            } footer: {
                HStack(spacing: 8) {
                    if isWorking { ProgressView() }
                    Text(status)
                }
            }
            .disabled(isWorking || settings.databaseKey == nil)

            if let lastInserted {
                Section("Just saved") {
                    rowView(lastInserted)
                }
            }

            if !rows.isEmpty {
                Section("Most recent rows (\(rows.count))") {
                    ForEach(rows) { rowView($0) }
                }
            }
        }
        .navigationTitle("Central database")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Database error", isPresented: Binding(
            get: { errorText != nil }, set: { if !$0 { errorText = nil } }
        )) {
            Button("OK", role: .cancel) { errorText = nil }
        } message: {
            Text(errorText ?? "")
        }
    }

    private func rowView(_ row: DemoRow) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("id = \(row.id)").font(.body.monospaced())
            Text(row.createdAt).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func client() -> SupabaseDemoClient? {
        guard let key = settings.databaseKey else { return nil }
        return SupabaseDemoClient(apiKey: key)
    }

    private func insert() async {
        guard let client = client() else { return }
        isWorking = true
        status = "Saving…"
        defer { isWorking = false }
        do {
            let inserted = try await client.insertDemoRow()
            lastInserted = inserted.first
            status = "Saved row \(inserted.first?.id ?? "?"). Loading recent rows…"
            rows = try await client.fetchRecent()
            status = "Saved and retrieved \(rows.count) rows."
        } catch {
            status = "Failed."
            errorText = error.localizedDescription
        }
    }

    private func load() async {
        guard let client = client() else { return }
        isWorking = true
        status = "Loading…"
        defer { isWorking = false }
        do {
            rows = try await client.fetchRecent()
            status = "Retrieved \(rows.count) rows."
        } catch {
            status = "Failed."
            errorText = error.localizedDescription
        }
    }
}
