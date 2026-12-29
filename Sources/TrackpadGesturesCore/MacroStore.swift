import Foundation

public struct MacroStorageEnvelope: Codable, Equatable {
    public var version: Int
    public var macros: [MacroDefinition]

    public init(version: Int = 1, macros: [MacroDefinition]) {
        self.version = version
        self.macros = macros
    }
}

public struct MacroLoadResult: Equatable {
    public var macros: [MacroDefinition]
    public var errorMessage: String?
    public var backupURL: URL?

    public init(macros: [MacroDefinition], errorMessage: String? = nil, backupURL: URL? = nil) {
        self.macros = macros
        self.errorMessage = errorMessage
        self.backupURL = backupURL
    }
}

public final class MacroStore {
    public let fileURL: URL
    private let fileManager: FileManager

    public init(fileURL: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        if let fileURL = fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
            self.fileURL = appSupport
                .appendingPathComponent("TrackpadGestures", isDirectory: true)
                .appendingPathComponent("macros.json", isDirectory: false)
        }
    }

    public func load() -> MacroLoadResult {
        guard fileManager.fileExists(atPath: fileURL.path) else {
            return MacroLoadResult(macros: [])
        }

        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            let backup = backupCorruptFile()
            return MacroLoadResult(
                macros: [],
                errorMessage: "Failed to read macros file: \(error.localizedDescription)",
                backupURL: backup
            )
        }

        do {
            let envelope = try JSONDecoder().decode(MacroStorageEnvelope.self, from: data)
            guard envelope.version == 1 else {
                let backup = backupCorruptFile()
                return MacroLoadResult(
                    macros: [],
                    errorMessage: "Unsupported macros file version (\(envelope.version)).",
                    backupURL: backup
                )
            }

            var seenIDs = Set<UUID>()
            for macro in envelope.macros {
                if !seenIDs.insert(macro.id).inserted {
                    let backup = backupCorruptFile()
                    return MacroLoadResult(
                        macros: [],
                        errorMessage: "Macros file contains duplicate macro IDs.",
                        backupURL: backup
                    )
                }
                if let err = macro.validateStructure() {
                    let backup = backupCorruptFile()
                    return MacroLoadResult(
                        macros: [],
                        errorMessage: "Macros file validation failed: \(err.description)",
                        backupURL: backup
                    )
                }
            }

            return MacroLoadResult(macros: envelope.macros)
        } catch {
            let backup = backupCorruptFile()
            return MacroLoadResult(
                macros: [],
                errorMessage: "Macros file is corrupt and could not be parsed.",
                backupURL: backup
            )
        }
    }

    public func save(_ macros: [MacroDefinition]) throws {
        let dir = fileURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)

        let envelope = MacroStorageEnvelope(version: 1, macros: macros)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(envelope)
        try data.write(to: fileURL, options: .atomic)
    }

    private func backupCorruptFile() -> URL? {
        let dir = fileURL.deletingLastPathComponent()
        let baseName = fileURL.deletingPathExtension().lastPathComponent
        let ext = fileURL.pathExtension.isEmpty ? "json" : fileURL.pathExtension
        let stamp = Int(Date().timeIntervalSince1970)

        var candidate = dir.appendingPathComponent("\(baseName).corrupt-\(stamp).\(ext)")
        var suffix = 1
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(baseName).corrupt-\(stamp)-\(suffix).\(ext)")
            suffix += 1
        }

        do {
            try fileManager.copyItem(at: fileURL, to: candidate)
            return candidate
        } catch {
            return nil
        }
    }
}
