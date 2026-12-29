import AppKit
import TrackpadGesturesCore

final class MacroActionRunner {
    func run(_ action: MacroAction, completion: @escaping (Result<Void, Error>) -> Void) {
        switch action {
        case .openApplication(let path):
            let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, FileManager.default.fileExists(atPath: trimmed) else {
                DispatchQueue.main.async {
                    completion(.failure(MacroValidationError.invalidApplicationPath("Application not found at \(trimmed).")))
                }
                return
            }
            let url = URL(fileURLWithPath: trimmed)
            let config = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.openApplication(at: url, configuration: config) { _, error in
                DispatchQueue.main.async {
                    if let error = error {
                        completion(.failure(error))
                    } else {
                        completion(.success(()))
                    }
                }
            }

        case .openURL(let raw):
            switch MacroAction.validateURL(raw) {
            case .failure(let err):
                DispatchQueue.main.async {
                    completion(.failure(err))
                }
            case .success(let url):
                let config = NSWorkspace.OpenConfiguration()
                NSWorkspace.shared.open(url, configuration: config) { _, error in
                    DispatchQueue.main.async {
                        if let error = error {
                            completion(.failure(error))
                        } else {
                            completion(.success(()))
                        }
                    }
                }
            }

        case .runShortcut(let rawName):
            let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else {
                DispatchQueue.main.async {
                    completion(.failure(MacroValidationError.emptyShortcutName))
                }
                return
            }

            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
                process.arguments = ["run", name]
                let errPipe = Pipe()
                process.standardError = errPipe
                process.standardOutput = FileHandle.nullDevice

                do {
                    try process.run()
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    let errText = String(data: errData, encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

                    DispatchQueue.main.async {
                        if process.terminationStatus == 0 {
                            completion(.success(()))
                        } else {
                            let detail = errText.isEmpty ? "Exited with status \(process.terminationStatus)." : errText
                            completion(.failure(NSError(
                                domain: "TrackpadGestures.Shortcut",
                                code: Int(process.terminationStatus),
                                userInfo: [NSLocalizedDescriptionKey: "Shortcut \"\(name)\" failed: \(detail)"]
                            )))
                        }
                    }
                } catch {
                    DispatchQueue.main.async {
                        completion(.failure(error))
                    }
                }
            }
        }
    }
}
