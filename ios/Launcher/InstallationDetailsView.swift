import LauncherCore
import SwiftUI

struct InstallationDetailsView: View {
    @State private var game: InstalledGame
    @State private var isRevalidating = false
    @State private var revalidationError: String?
    @Environment(\.dismiss) private var dismiss
    @AppStorage("showDiagnostics") private var showDiagnostics = true
    private let onRevalidate: (InstalledGame) async throws -> InstalledGame

    init(
        game: InstalledGame,
        onRevalidate: @escaping (InstalledGame) async throws -> InstalledGame
    ) {
        _game = State(initialValue: game)
        self.onRevalidate = onRevalidate
    }

    var body: some View {
        NavigationStack {
            List {
                Section("File validation") {
                    LabeledContent("Status", value: game.validation.isStructurallyValid ? "Structure found" : "Incomplete")
                    LabeledContent("Unity version", value: game.validation.unityVersion ?? "Not detected")
                    if showDiagnostics {
                        ForEach(game.validation.missingFiles, id: \.self) { path in
                            Label("Missing: \(path)", systemImage: "xmark.circle")
                                .foregroundStyle(.red)
                        }
                        ForEach(game.validation.emptyFiles, id: \.self) { path in
                            Label("Empty: \(path)", systemImage: "exclamationmark.circle")
                                .foregroundStyle(.orange)
                        }
                    }
                    Button {
                        isRevalidating = true
                        Task { @MainActor in
                            defer { isRevalidating = false }
                            do {
                                game = try await onRevalidate(game)
                                revalidationError = nil
                            } catch {
                                revalidationError = error.localizedDescription
                            }
                        }
                    } label: {
                        if isRevalidating {
                            ProgressView("Rechecking files…")
                        } else {
                            Label("Revalidate installation", systemImage: "arrow.clockwise")
                        }
                    }
                    .disabled(isRevalidating)
                    if let revalidationError {
                        Text(revalidationError)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
                Section("Runtime") {
                    Label("Unavailable on iOS", systemImage: "nosign")
                    Text("Validation confirms only that required files exist and are non-empty. It does not establish authenticity, compatibility, or playability.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("Import") {
                    LabeledContent("Imported", value: game.importedAt.formatted(date: .abbreviated, time: .shortened))
                    Text(game.directoryName)
                        .font(.footnote.monospaced())
                        .textSelection(.enabled)
                }
            }
            .navigationTitle(game.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
