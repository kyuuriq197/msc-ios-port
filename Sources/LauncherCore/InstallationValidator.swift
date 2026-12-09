import Foundation

public struct ValidationReport: Codable, Equatable, Sendable {
    public let missingFiles: [String]
    public let emptyFiles: [String]
    public let unityVersion: String?

    public var isStructurallyValid: Bool {
        missingFiles.isEmpty && emptyFiles.isEmpty
    }

    public init(missingFiles: [String], emptyFiles: [String], unityVersion: String?) {
        self.missingFiles = missingFiles
        self.emptyFiles = emptyFiles
        self.unityVersion = unityVersion
    }
}

public enum InstallationValidator {
    public static let requiredPaths = [
        "mysummercar.exe",
        "mysummercar_Data/mainData",
        "mysummercar_Data/Mono/mono.dll",
        "mysummercar_Data/level0",
        "mysummercar_Data/level1",
        "mysummercar_Data/level2",
        "mysummercar_Data/level3",
        "mysummercar_Data/resources.assets",
        "mysummercar_Data/resources.resource",
        "mysummercar_Data/sharedassets0.assets",
        "mysummercar_Data/sharedassets1.assets",
        "mysummercar_Data/sharedassets1.resource",
        "mysummercar_Data/sharedassets2.assets",
        "mysummercar_Data/sharedassets2.resource",
        "mysummercar_Data/sharedassets3.assets",
        "mysummercar_Data/sharedassets3.resource",
        "mysummercar_Data/sharedassets4.assets",
        "mysummercar_Data/sharedassets4.resource",
        "mysummercar_Data/Managed/Assembly-CSharp.dll",
        "mysummercar_Data/Managed/Assembly-CSharp-firstpass.dll",
        "mysummercar_Data/Managed/Assembly-UnityScript.dll",
        "mysummercar_Data/Managed/Assembly-UnityScript-firstpass.dll",
        "mysummercar_Data/Managed/Boo.Lang.dll",
        "mysummercar_Data/Managed/cInput.dll",
        "mysummercar_Data/Managed/ES2.dll",
        "mysummercar_Data/Managed/HOTween.dll",
        "mysummercar_Data/Managed/Mono.Security.dll",
        "mysummercar_Data/Managed/MoodkieSecurity.dll",
        "mysummercar_Data/Managed/mscorlib.dll",
        "mysummercar_Data/Managed/PlayMaker.dll",
        "mysummercar_Data/Managed/System.Core.dll",
        "mysummercar_Data/Managed/System.dll",
        "mysummercar_Data/Managed/System.Drawing.dll",
        "mysummercar_Data/Managed/UnityEngine.dll",
        "mysummercar_Data/Managed/UnityEngine.UI.dll",
        "mysummercar_Data/Managed/UnityScript.Lang.dll"
    ]

    public static func validate(at root: URL, fileManager: FileManager = .default) -> ValidationReport {
        var missing: [String] = []
        var empty: [String] = []

        for relativePath in requiredPaths {
            let fileURL = root.appendingPathComponent(relativePath)
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: fileURL.path, isDirectory: &isDirectory),
                  !isDirectory.boolValue else {
                missing.append(relativePath)
                continue
            }

            if let attributes = try? fileManager.attributesOfItem(atPath: fileURL.path),
               let size = attributes[.size] as? NSNumber,
               size.int64Value == 0 {
                empty.append(relativePath)
            }
        }

        let mainDataURL = root.appendingPathComponent("mysummercar_Data/mainData")
        let version = unityVersion(in: mainDataURL)
        return ValidationReport(missingFiles: missing, emptyFiles: empty, unityVersion: version)
    }

    private static func unityVersion(in url: URL) -> String? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber,
              size.int64Value <= 64 * 1024 * 1024,
              let data = try? Data(contentsOf: url, options: [.mappedIfSafe]) else {
            return nil
        }
        let text = String(decoding: data, as: UTF8.self)
        guard let expression = try? NSRegularExpression(pattern: #"\d+\.\d+\.\d+f\d+"#) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = expression.firstMatch(in: text, range: range),
              let matchRange = Range(match.range, in: text) else {
            return nil
        }
        return String(text[matchRange])
    }
}
