import Foundation
import XCTest
import ZIPFoundation
@testable import LauncherCore

final class LauncherCoreTests: XCTestCase {
    func testValidatorReportsMissingAndEmptyRequiredFiles() throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        try writeRequiredFiles(in: root)
        try FileManager.default.removeItem(
            at: root.appendingPathComponent("mysummercar_Data/level0")
        )
        try Data().write(to: root.appendingPathComponent("mysummercar.exe"))

        let report = InstallationValidator.validate(at: root)
        XCTAssertFalse(report.isStructurallyValid)
        XCTAssertEqual(report.missingFiles, ["mysummercar_Data/level0"])
        XCTAssertEqual(report.emptyFiles, ["mysummercar.exe"])
        XCTAssertEqual(report.unityVersion, "5.0.0f4")
    }

    func testValidatorAcceptsCompleteNonemptyStructure() throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        try writeRequiredFiles(in: root)

        XCTAssertTrue(InstallationValidator.validate(at: root).isStructurallyValid)
    }

    func testRequiredPathsMatchTheFullInstallationContract() {
        XCTAssertEqual(InstallationValidator.requiredPaths.count, 36)
        XCTAssertEqual(Set(InstallationValidator.requiredPaths).count, 36)
    }

    func testZipImportExtractsStoredAndDeflatedEntriesAndRejectsTraversal() throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let archiveURL = root.appendingPathComponent("game.zip")
        let archive = try XCTUnwrap(Archive(url: archiveURL, accessMode: .create))
        let stored = Data("stored".utf8)
        let deflated = Data("compressed game data".utf8)
        try add(stored, to: archive, at: "Game/readme.txt", method: .none)
        try add(deflated, to: archive, at: "Game/data.bin", method: .deflate)

        let destination = root.appendingPathComponent("extracted")
        try ZIPArchiveImporter.extract(archiveURL: archiveURL, to: destination)
        XCTAssertEqual(
            try Data(contentsOf: destination.appendingPathComponent("Game/readme.txt")),
            stored
        )
        XCTAssertEqual(
            try Data(contentsOf: destination.appendingPathComponent("Game/data.bin")),
            deflated
        )
        XCTAssertThrowsError(try ZIPArchiveImporter.safeRelativePath("../outside.txt"))
        XCTAssertThrowsError(try ZIPArchiveImporter.safeRelativePath("C:/outside.txt"))
    }

    func testZipImportRejectsChecksumMismatch() throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let archiveURL = root.appendingPathComponent("corrupted.zip")
        do {
            let archive = try XCTUnwrap(Archive(url: archiveURL, accessMode: .create))
            try add(Data("payload".utf8), to: archive, at: "payload.bin", method: .deflate)
        }

        var archiveData = try Data(contentsOf: archiveURL)
        let centralDirectorySignature = Data([0x50, 0x4b, 0x01, 0x02])
        let centralDirectory = try XCTUnwrap(archiveData.range(of: centralDirectorySignature))
        archiveData[centralDirectory.lowerBound + 16] ^= 0x01
        try archiveData.write(to: archiveURL)

        XCTAssertThrowsError(
            try ZIPArchiveImporter.extract(
                archiveURL: archiveURL,
                to: root.appendingPathComponent("extracted")
            )
        ) { error in
            guard let zipError = error as? ZIPArchiveError else {
                return XCTFail("Expected a ZIP error, got \(error)")
            }
            guard case .checksumMismatch = zipError else {
                return XCTFail("Expected a CRC mismatch, got \(error)")
            }
        }
    }

    func testLibraryPersistsImportedFolderAndRemovesIt() throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try writeRequiredFiles(in: source)
        let store = try GameLibraryStore(rootURL: root.appendingPathComponent("library"))

        let installed = try store.importFolder(at: source, name: "My Summer Car")
        XCTAssertEqual(try store.installedGames(), [installed])
        XCTAssertTrue(installed.validation.isStructurallyValid)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.directory(for: installed).path))
        XCTAssertEqual(try store.recentOperations().map(\.operation), [.importGame])

        try store.remove(installed)
        XCTAssertTrue(try store.installedGames().isEmpty)
        XCTAssertEqual(
            Set(try store.recentOperations().map(\.operation)),
            Set([.importGame, .deleteGame])
        )
    }

    func testLibraryRevalidatesAndPersistsReportAndActivity() throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try writeRequiredFiles(in: source)
        let store = try GameLibraryStore(rootURL: root.appendingPathComponent("library"))
        let installed = try store.importFolder(at: source, name: "My Summer Car")

        try FileManager.default.removeItem(
            at: store.directory(for: installed).appendingPathComponent("mysummercar_Data/level3")
        )
        let updated = try store.revalidate(installed)

        XCTAssertEqual(updated.validation.missingFiles, ["mysummercar_Data/level3"])
        XCTAssertEqual(try store.installedGames(), [updated])
        let operations = try store.recentOperations()
        XCTAssertTrue(operations.contains { $0.operation == .validation })
        XCTAssertTrue(operations.contains { $0.operation == .importGame })
        XCTAssertTrue(try store.recentOperations(limit: 0).isEmpty)
    }

    func testLibraryImportsWrappedZIPAndStoresValidationReport() throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let archiveURL = root.appendingPathComponent("My Summer Car.zip")
        let archive = try XCTUnwrap(Archive(url: archiveURL, accessMode: .create))
        for path in InstallationValidator.requiredPaths {
            try add(Data("present".utf8), to: archive, at: "My Summer Car/\(path)", method: .deflate)
        }
        let store = try GameLibraryStore(rootURL: root.appendingPathComponent("library"))

        let installed = try store.importZIP(at: archiveURL)
        XCTAssertTrue(installed.validation.isStructurallyValid)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: store.directory(for: installed).appendingPathComponent("mysummercar.exe").path
        ))
        XCTAssertEqual(try store.installedGames(), [installed])
    }

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func writeRequiredFiles(in root: URL) throws {
        for relativePath in InstallationValidator.requiredPaths {
            let fileURL = root.appendingPathComponent(relativePath)
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let contents = relativePath == "mysummercar_Data/mainData"
                ? Data("Unity 5.0.0f4".utf8)
                : Data("present".utf8)
            try contents.write(to: fileURL)
        }
    }

    private func add(
        _ data: Data,
        to archive: Archive,
        at path: String,
        method: CompressionMethod
    ) throws {
        try archive.addEntry(
            with: path,
            type: .file,
            uncompressedSize: Int64(data.count),
            compressionMethod: method,
            provider: { position, size in
                let start = Int(position)
                return data.subdata(in: start..<min(start + size, data.count))
            }
        )
    }
}
