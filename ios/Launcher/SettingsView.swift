import LauncherCore
import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("showDiagnostics") private var showDiagnostics = true
    @State private var operations: [DiagnosticEvent] = []
    @State private var diagnosticError: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Diagnostics") {
                    Toggle("Show import and validation details", isOn: $showDiagnostics)
                    if showDiagnostics {
                        LabeledContent("App storage", value: "On this device")
                        LabeledContent("Game runtime", value: "Not available")
                    }
                }
                Section("Recent activity") {
                    if showDiagnostics {
                        if let diagnosticError {
                            Text(diagnosticError)
                                .foregroundStyle(.red)
                        } else if operations.isEmpty {
                            Text("No import, validation, or delete operations yet.")
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(operations) { event in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("\(event.operation.displayName): \(event.gameName)")
                                        .font(.subheadline.weight(.semibold))
                                    Text(event.summary)
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                    Text(event.occurredAt.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                        Button("Refresh activity log", action: loadOperations)
                    } else {
                        Text("Enable diagnostics to view recent activity.")
                            .foregroundStyle(.secondary)
                    }
                    Text("The last 25 operations are stored locally; the log contains no file contents.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("About") {
                    Text("My Summer Car Launcher is an iOS file importer and installation checker, not a game port.")
                    Text("Imported files remain in the app's private sandbox and are not uploaded.")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                loadOperations()
            }
        }
    }

    private func loadOperations() {
        do {
            let store = try GameLibraryStore.applicationStore()
            operations = try store.recentOperations(limit: 25)
            diagnosticError = nil
        } catch {
            diagnosticError = error.localizedDescription
        }
    }
}
