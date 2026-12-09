import Foundation
import ZIPFoundation

public enum ZIPArchiveError: Error, LocalizedError {
    case cannotOpenArchive
    case unsafeEntryPath(String)
    case unsupportedEntry(String)
    case checksumMismatch(String)
    case archiveTooLarge
    case tooManyEntries
    case emptyArchive

    public var errorDescription: String? {
        switch self {
        case .cannotOpenArchive:
            return "The selected file is not a readable ZIP archive."
        case .unsafeEntryPath(let path):
            return "The ZIP contains an unsafe file path: \(path)"
        case .unsupportedEntry(let path):
            return "The ZIP contains an unsupported symbolic link: \(path)"
        case .checksumMismatch(let path):
            return "The ZIP checksum does not match for: \(path)"
        case .archiveTooLarge:
            return "The ZIP expands beyond the 20 GiB safety limit."
        case .tooManyEntries:
            return "The ZIP contains more than 100,000 entries."
        case .emptyArchive:
            return "The ZIP archive contains no files."
        }
    }
}

public enum ZIPArchiveImporter {
    public static let maximumUncompressedBytes: UInt64 = 20 * 1024 * 1024 * 1024
    public static let maximumEntryCount = 100_000

    public static func extract(
        archiveURL: URL,
        to destinationURL: URL,
        fileManager: FileManager = .default
    ) throws {
        guard let archive = Archive(url: archiveURL, accessMode: .read) else {
            throw ZIPArchiveError.cannotOpenArchive
        }

        try fileManager.createDirectory(at: destinationURL, withIntermediateDirectories: true)
        var extractedBytes: UInt64 = 0
        var entryCount = 0

        for entry in archive {
            entryCount += 1
            guard entryCount <= maximumEntryCount else {
                throw ZIPArchiveError.tooManyEntries
            }
            guard entry.type != .symlink else {
                throw ZIPArchiveError.unsupportedEntry(entry.path)
            }
            guard entry.type == .file || entry.type == .directory else {
                throw ZIPArchiveError.unsupportedEntry(entry.path)
            }

            let relativePath = try safeRelativePath(entry.path)
            let outputURL = destinationURL.appendingPathComponent(relativePath)
                .standardizedFileURL
            let destinationPath = destinationURL.standardizedFileURL.path
            guard outputURL.path.hasPrefix(destinationPath + "/") else {
                throw ZIPArchiveError.unsafeEntryPath(entry.path)
            }

            if entry.type == .directory {
                try fileManager.createDirectory(at: outputURL, withIntermediateDirectories: true)
                continue
            }

            let entrySize = entry.uncompressedSize
            guard entrySize <= maximumUncompressedBytes - extractedBytes else {
                throw ZIPArchiveError.archiveTooLarge
            }
            extractedBytes += entrySize
            try fileManager.createDirectory(
                at: outputURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let checksum = try archive.extract(entry, to: outputURL, skipCRC32: false)
            guard checksum == entry.checksum else {
                throw ZIPArchiveError.checksumMismatch(entry.path)
            }
        }

        guard entryCount > 0 else {
            throw ZIPArchiveError.emptyArchive
        }
    }

    static func safeRelativePath(_ path: String) throws -> String {
        let normalized = path.replacingOccurrences(of: "\\", with: "/")
        let components = normalized.split(separator: "/", omittingEmptySubsequences: true)
        guard !normalized.hasPrefix("/"),
              !components.isEmpty,
              !components.contains(where: { $0 == "." || $0 == ".." }),
              !components[0].contains(":") else {
            throw ZIPArchiveError.unsafeEntryPath(path)
        }
        return components.joined(separator: "/")
    }
}
