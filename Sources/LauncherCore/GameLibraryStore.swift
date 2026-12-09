import Foundation

public struct InstalledGame: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public let directoryName: String
    public let importedAt: Date
    public let validation: ValidationReport

    public init(id: UUID, name: String, directoryName: String, importedAt: Date, validation: ValidationReport) {
        self.id = id
        self.name = name
        self.directoryName = directoryName
        self.importedAt = importedAt
        self.validation = validation
    }
}

public enum DiagnosticOperation: String, Codable, Equatable, Sendable {
    case importGame
    case validation
    case deleteGame

    public var displayName: String {
        switch self {
        case .importGame: return "Import"
        case .validation: return "Validation"
        case .deleteGame: return "Delete"
        }
    }
}

public struct DiagnosticEvent: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let operation: DiagnosticOperation
    public let gameName: String
    public let occurredAt: Date
    public let summary: String

    fileprivate init(operation: DiagnosticOperation, gameName: String, summary: String) {
        self.id = UUID()
        self.operation = operation
        self.gameName = gameName
        self.occurredAt = Date()
        self.summary = summary
    }
}

private struct LibraryState: Codable {
    var games: [InstalledGame] = []
    var operations: [DiagnosticEvent] = []
}

public enum GameLibraryError: Error, LocalizedError {
    case sourceIsNotDirectory
    case sourceIsNotZIP
    case catalogUnreadable
    case gameNotFound
    case storageUnavailable(String)
    case rollbackFailed(String, String)

    public var errorDescription: String? {
        switch self {
        case .sourceIsNotDirectory:
            return "The selected item is not a folder."
        case .sourceIsNotZIP:
            return "Choose a ZIP archive to import."
        case .catalogUnreadable:
            return "The installed-games catalog could not be read."
        case .gameNotFound:
            return "The selected installation no longer exists."
        case .storageUnavailable(let reason):
            return "The game library is unavailable: \(reason)"
        case .rollbackFailed(let original, let rollback):
            return "The operation failed (\(original)) and its rollback also failed (\(rollback))."
        }
    }
}

public final class GameLibraryStore: @unchecked Sendable {
    public let rootURL: URL
    private let catalogURL: URL
    private let fileManager: FileManager
    private let lock = NSRecursiveLock()

    public init(rootURL: URL, fileManager: FileManager = .default) throws {
        self.rootURL = rootURL
        self.catalogURL = rootURL.appendingPathComponent("installed-games.json")
        self.fileManager = fileManager
        try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
    }

    public static func applicationStore(fileManager: FileManager = .default) throws -> GameLibraryStore {
        guard let applicationSupport = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try GameLibraryStore(
            rootURL: applicationSupport.appendingPathComponent("MySummerCarLauncher/GameLibrary"),
            fileManager: fileManager
        )
    }

    public func installedGames() throws -> [InstalledGame] {
        lock.lock()
        defer { lock.unlock() }
        return try loadState().games.sorted { $0.importedAt > $1.importedAt }
    }

    public func recentOperations(limit: Int = 25) throws -> [DiagnosticEvent] {
        lock.lock()
        defer { lock.unlock() }
        let boundedLimit = max(0, min(limit, 100))
        return Array(
            try loadState().operations
                .sorted { $0.occurredAt > $1.occurredAt }
                .prefix(boundedLimit)
        )
    }

    public func importFolder(at sourceURL: URL, name: String? = nil) throws -> InstalledGame {
        lock.lock()
        defer { lock.unlock() }
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: sourceURL.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw GameLibraryError.sourceIsNotDirectory
        }
        return try importContent(name: name ?? sourceURL.deletingPathExtension().lastPathComponent) { stagingURL in
            try fileManager.copyItem(at: sourceURL, to: stagingURL)
        }
    }

    public func importZIP(at sourceURL: URL, name: String? = nil) throws -> InstalledGame {
        lock.lock()
        defer { lock.unlock() }
        guard sourceURL.pathExtension.lowercased() == "zip" else {
            throw GameLibraryError.sourceIsNotZIP
        }
        return try importContent(name: name ?? sourceURL.deletingPathExtension().lastPathComponent) { stagingURL in
            try ZIPArchiveImporter.extract(archiveURL: sourceURL, to: stagingURL, fileManager: fileManager)
        }
    }

    public func remove(_ game: InstalledGame) throws {
        lock.lock()
        defer { lock.unlock() }
        var state = try loadState()
        guard let index = state.games.firstIndex(where: { $0.id == game.id }) else {
            throw GameLibraryError.gameNotFound
        }
        let record = state.games[index]
        let directoryURL = try installationDirectory(named: record.directoryName)
        let removalURL = rootURL.appendingPathComponent(".deleting-\(record.id.uuidString)")
        let directoryExists = fileManager.fileExists(atPath: directoryURL.path)
        if directoryExists {
            try fileManager.moveItem(at: directoryURL, to: removalURL)
        }
        state.games.remove(at: index)
        appendOperation(
            DiagnosticEvent(
                operation: .deleteGame,
                gameName: record.name,
                summary: "Removed the installation from the library."
            ),
            to: &state
        )
        do {
            try save(state)
        } catch {
            let saveError = error
            if directoryExists {
                do {
                    try fileManager.moveItem(at: removalURL, to: directoryURL)
                } catch {
                    throw GameLibraryError.rollbackFailed(
                        saveError.localizedDescription,
                        error.localizedDescription
                    )
                }
            }
            throw saveError
        }
        if directoryExists {
            try fileManager.removeItem(at: removalURL)
        }
    }

    public func revalidate(_ game: InstalledGame) throws -> InstalledGame {
        lock.lock()
        defer { lock.unlock() }
        var state = try loadState()
        guard let index = state.games.firstIndex(where: { $0.id == game.id }) else {
            throw GameLibraryError.gameNotFound
        }
        let storedGame = state.games[index]
        let gameDirectory = try installationDirectory(named: storedGame.directoryName)
        let report = InstallationValidator.validate(at: gameDirectory, fileManager: fileManager)
        let updatedGame = InstalledGame(
            id: storedGame.id,
            name: storedGame.name,
            directoryName: storedGame.directoryName,
            importedAt: storedGame.importedAt,
            validation: report
        )
        state.games[index] = updatedGame
        appendOperation(
            DiagnosticEvent(
                operation: .validation,
                gameName: storedGame.name,
                summary: validationSummary(report)
            ),
            to: &state
        )
        try save(state)
        return updatedGame
    }

    public func directory(for game: InstalledGame) -> URL {
        rootURL.appendingPathComponent(game.directoryName)
    }

    private func importContent(
        name: String,
        populate: (URL) throws -> Void
    ) throws -> InstalledGame {
        let id = UUID()
        let stagingURL = rootURL.appendingPathComponent(".staging-\(id.uuidString)")
        let safeName = sanitizedDirectoryName(name)
        let directoryName = "\(safeName)-\(id.uuidString.prefix(8))"
        let finalURL = rootURL.appendingPathComponent(directoryName)
        var finalDirectoryCreated = false

        do {
            try populate(stagingURL)
            let gameRoot = locateGameRoot(in: stagingURL)
            let validation = InstallationValidator.validate(at: gameRoot, fileManager: fileManager)
            try fileManager.moveItem(at: gameRoot, to: finalURL)
            finalDirectoryCreated = true
            if gameRoot != stagingURL {
                try fileManager.removeItem(at: stagingURL)
            }

            let game = InstalledGame(
                id: id,
                name: name,
                directoryName: directoryName,
                importedAt: Date(),
                validation: validation
            )
            var state = try loadState()
            state.games.append(game)
            appendOperation(
                DiagnosticEvent(
                    operation: .importGame,
                    gameName: name,
                    summary: validationSummary(validation)
                ),
                to: &state
            )
            try save(state)
            return game
        } catch {
            if finalDirectoryCreated {
                try? fileManager.removeItem(at: finalURL)
            }
            try? fileManager.removeItem(at: stagingURL)
            throw error
        }
    }

    private func locateGameRoot(in stagingURL: URL) -> URL {
        if looksLikeGameFolder(stagingURL) {
            return stagingURL
        }
        guard let children = try? fileManager.contentsOfDirectory(
            at: stagingURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return stagingURL
        }
        let directories = children.filter {
            (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
        if directories.count == 1, looksLikeGameFolder(directories[0]) {
            return directories[0]
        }
        return stagingURL
    }

    private func looksLikeGameFolder(_ url: URL) -> Bool {
        let executable = url.appendingPathComponent("mysummercar.exe")
        let dataDirectory = url.appendingPathComponent("mysummercar_Data", isDirectory: true)
        return fileManager.fileExists(atPath: executable.path)
            || fileManager.fileExists(atPath: dataDirectory.path)
    }

    private func sanitizedDirectoryName(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_ "))
        let cleaned = name.unicodeScalars
            .map { allowed.contains($0) ? String($0) : "-" }
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "My-Summer-Car" : cleaned
    }

    private func loadState() throws -> LibraryState {
        guard fileManager.fileExists(atPath: catalogURL.path) else {
            return LibraryState()
        }
        do {
            let data = try Data(contentsOf: catalogURL)
            let decoder = JSONDecoder()
            if let state = try? decoder.decode(LibraryState.self, from: data) {
                return state
            }
            if let games = try? decoder.decode([InstalledGame].self, from: data) {
                return LibraryState(games: games)
            }
            throw GameLibraryError.catalogUnreadable
        } catch {
            throw GameLibraryError.catalogUnreadable
        }
    }

    private func save(_ state: LibraryState) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(state).write(to: catalogURL, options: .atomic)
    }

    private func installationDirectory(named directoryName: String) throws -> URL {
        let directoryURL = rootURL.appendingPathComponent(directoryName).standardizedFileURL
        guard directoryURL.deletingLastPathComponent() == rootURL.standardizedFileURL else {
            throw GameLibraryError.gameNotFound
        }
        return directoryURL
    }

    private func validationSummary(_ report: ValidationReport) -> String {
        "Required: \(InstallationValidator.requiredPaths.count); missing: \(report.missingFiles.count); empty: \(report.emptyFiles.count); Unity: \(report.unityVersion ?? "unknown")."
    }

    private func appendOperation(_ event: DiagnosticEvent, to state: inout LibraryState) {
        state.operations.append(event)
        if state.operations.count > 100 {
            state.operations.removeFirst(state.operations.count - 100)
        }
    }
}
