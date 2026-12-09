import Foundation
import LauncherCore
import SwiftUI

@MainActor
final class LauncherModel: ObservableObject {
    @Published private(set) var games: [InstalledGame] = []
    @Published var errorMessage: String?
    @Published private(set) var activityMessage: String?

    var isBusy: Bool { activityMessage != nil }

    private let store: GameLibraryStore?
    private(set) var setupError: String?

    init() {
        do {
            store = try GameLibraryStore.applicationStore()
        } catch {
            store = nil
            setupError = error.localizedDescription
        }
    }

    func reload() {
        guard let store else {
            errorMessage = setupError ?? "The library could not be initialized."
            return
        }
        do {
            games = try store.installedGames()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func importItem(at url: URL, isZIP: Bool) {
        guard let store else {
            errorMessage = setupError ?? "The library could not be initialized."
            return
        }
        activityMessage = "Copying and checking files…"
        let accessGranted = url.startAccessingSecurityScopedResource()
        Task {
            defer {
                if accessGranted {
                    url.stopAccessingSecurityScopedResource()
                }
                activityMessage = nil
            }
            do {
                _ = try await Task.detached(priority: .userInitiated) {
                    if isZIP {
                        return try store.importZIP(at: url)
                    }
                    return try store.importFolder(at: url)
                }.value
                reload()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func remove(_ game: InstalledGame) {
        guard let store else { return }
        activityMessage = "Removing imported files…"
        Task {
            defer { activityMessage = nil }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try store.remove(game)
                }.value
                reload()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func revalidate(_ game: InstalledGame) async throws -> InstalledGame {
        guard let store else {
            throw GameLibraryError.storageUnavailable(
                setupError ?? "The library could not be initialized."
            )
        }
        activityMessage = "Rechecking required files…"
        defer { activityMessage = nil }
        let updatedGame = try await Task.detached(priority: .userInitiated) {
            try store.revalidate(game)
        }.value
        reload()
        return updatedGame
    }
}
