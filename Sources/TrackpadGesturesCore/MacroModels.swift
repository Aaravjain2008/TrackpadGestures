import Foundation

public struct StrokePoint: Codable, Equatable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public enum MacroAction: Codable, Equatable {
    case openApplication(path: String)
    case openURL(urlString: String)
    case runShortcut(name: String)

    public var displayDescription: String {
        switch self {
        case .openApplication(let path):
            let appName = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            return "Open App: \(appName.isEmpty ? path : appName)"
        case .openURL(let urlString):
            return "Open URL: \(urlString)"
        case .runShortcut(let name):
            return "Shortcut: \(name)"
        }
    }

    public static let allowedURLSchemes: Set<String> = ["http", "https", "spotify", "music"]

    public static func validateURL(_ raw: String) -> Result<URL, MacroValidationError> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .failure(.invalidURL("URL cannot be empty."))
        }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              allowedURLSchemes.contains(scheme) else {
            return .failure(.invalidURL("URL must use one of: http, https, spotify, music."))
        }
        if scheme == "http" || scheme == "https" {
            guard let host = url.host, !host.isEmpty else {
                return .failure(.invalidURL("HTTP/HTTPS URL must include a host."))
            }
        } else {
            let afterScheme = trimmed.dropFirst(scheme.count + 1)
            let stripped = afterScheme.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !stripped.isEmpty else {
                return .failure(.invalidURL("URL must include a target after \(scheme):"))
            }
        }
        return .success(url)
    }
}

public enum MacroValidationError: Error, Equatable, CustomStringConvertible {
    case emptyName
    case invalidSampleCount
    case invalidSamplePoints
    case straightLineSample(index: Int)
    case tooSimilar(existingName: String, score: Double)
    case invalidApplicationPath(String)
    case invalidURL(String)
    case emptyShortcutName

    public var description: String {
        switch self {
        case .emptyName:
            return "Macro name cannot be empty."
        case .invalidSampleCount:
            return "Exactly 3 symbol samples are required."
        case .invalidSamplePoints:
            return "Each sample must contain valid stroke points."
        case .straightLineSample(let index):
            return "Sample \(index + 1) is basically a straight line. Draw a distinct symbol."
        case .tooSimilar(let existingName, let score):
            let pct = Int((score * 100.0).rounded())
            return "This symbol is too similar (\(pct)%) to existing macro \"\(existingName)\"."
        case .invalidApplicationPath(let reason):
            return reason
        case .invalidURL(let reason):
            return reason
        case .emptyShortcutName:
            return "Shortcut name cannot be empty."
        }
    }
}

public struct MacroDefinition: Codable, Equatable, Identifiable {
    public static let requiredSampleCount = 3

    public var id: UUID
    public var name: String
    public var samples: [[StrokePoint]]
    public var action: MacroAction

    public init(id: UUID = UUID(), name: String, samples: [[StrokePoint]], action: MacroAction) {
        self.id = id
        self.name = name
        self.samples = samples
        self.action = action
    }

    public func validateStructure() -> MacroValidationError? {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .emptyName
        }
        if samples.count != Self.requiredSampleCount {
            return .invalidSampleCount
        }
        for sample in samples {
            if sample.count < 2 || sample.contains(where: { !$0.x.isFinite || !$0.y.isFinite }) {
                return .invalidSamplePoints
            }
        }
        switch action {
        case .openApplication(let path):
            if path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return .invalidApplicationPath("Please choose an application.")
            }
        case .openURL(let raw):
            if case .failure(let err) = MacroAction.validateURL(raw) {
                return err
            }
        case .runShortcut(let shortcutName):
            if shortcutName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return .emptyShortcutName
            }
        }
        return nil
    }
}
