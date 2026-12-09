import LauncherCore
import SwiftUI
import UniformTypeIdentifiers

struct LauncherView: View {
    @StateObject private var model = LauncherModel()
    @State private var showsImporter = false
    @State private var importZIP = false
    @State private var activeSheet: LauncherSheet?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    runtimeNotice
                    if model.games.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "externaldrive")
                                .font(.largeTitle)
                                .foregroundStyle(.secondary)
                            Text("No installations")
                                .font(.headline)
                            Text("Import a legally owned PC game folder or ZIP archive to check its files.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                    } else {
                        ForEach(model.games) { game in
                            Button {
                                activeSheet = .details(game)
                            } label: {
                                GameRow(game: game)
                            }
                            .buttonStyle(.plain)
                            .disabled(model.isBusy)
                            .swipeActions {
                                Button("Delete", role: .destructive) {
                                    model.remove(game)
                                }
                                .disabled(model.isBusy)
                            }
                        }
                    }
                } header: {
                    Text("Installed games")
                } footer: {
                    Text("Imported files stay in this app's sandbox. This launcher does not run or modify Windows game binaries.")
                }

                Section("Import") {
                    Button {
                        importZIP = false
                        showsImporter = true
                    } label: {
                        Label("Import game folder", systemImage: "folder.badge.plus")
                    }
                    .disabled(model.isBusy)
                    Button {
                        importZIP = true
                        showsImporter = true
                    } label: {
                        Label("Import ZIP archive", systemImage: "archivebox")
                    }
                    .disabled(model.isBusy)
                    if let activityMessage = model.activityMessage {
                        ProgressView(activityMessage)
                    }
                }
            }
            .navigationTitle("MSC Launcher")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        activeSheet = .settings
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .disabled(model.isBusy)
                    .accessibilityLabel("Settings")
                }
            }
            .fileImporter(
                isPresented: $showsImporter,
                allowedContentTypes: [importZIP ? .zip : .folder],
                allowsMultipleSelection: false,
                onCompletion: handleImport
            )
            .sheet(item: $activeSheet) { sheet in
                switch sheet {
                case .settings:
                    SettingsView()
                case .details(let game):
                    InstallationDetailsView(game: game) { selectedGame in
                        try await model.revalidate(selectedGame)
                    }
                }
            }
            .alert(
                "Launcher",
                isPresented: Binding(
                    get: { model.errorMessage != nil },
                    set: { if !$0 { model.errorMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) { model.errorMessage = nil }
            } message: {
                Text(model.errorMessage ?? "")
            }
            .onAppear(perform: model.reload)
        }
    }

    private var runtimeNotice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("iOS game runtime unavailable", systemImage: "info.circle.fill")
                .font(.headline)
                .foregroundStyle(.orange)
            Text("This app imports and validates files only. A compatible iOS runtime is not included, so launching is disabled.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button("Launch") {}
                .disabled(true)
                .accessibilityHint("Unavailable because no compatible iOS game runtime is included.")
        }
        .padding(.vertical, 4)
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            model.importItem(at: url, isZIP: importZIP)
        case .failure(let error):
            if (error as NSError).code == NSUserCancelledError {
                return
            }
            model.errorMessage = error.localizedDescription
        }
    }
}

private enum LauncherSheet: Identifiable {
    case settings
    case details(InstalledGame)

    var id: String {
        switch self {
        case .settings:
            return "settings"
        case .details(let game):
            return "details-\(game.id.uuidString)"
        }
    }
}

private struct GameRow: View {
    let game: InstalledGame

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: game.validation.isStructurallyValid ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(game.validation.isStructurallyValid ? .green : .orange)
            VStack(alignment: .leading, spacing: 4) {
                Text(game.name).font(.headline)
                Text(game.validation.isStructurallyValid ? "Required files found" : "Needs attention")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }
}
