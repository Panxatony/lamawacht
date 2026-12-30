import Foundation

/// Checks which external tools are available. Never installs anything itself.
public struct ToolCheck: Sendable, Equatable, Identifiable {
    public let name: String
    public let purpose: String
    public let isAvailable: Bool
    /// What the user can do if it is missing.
    public let hint: String
    /// Command to copy, if there is one.
    public let command: String?

    public var id: String { name }

    public static func run(logPath: String = LogTailer.defaultPath) -> [ToolCheck] {
        let files = FileManager.default
        return [
            ToolCheck(name: "lsof", purpose: "Aktive Client-Verbindungen",
                      isAvailable: files.isExecutableFile(atPath: ConnectionScanner.lsofPath),
                      hint: "Gehört zu macOS und sollte unter \(ConnectionScanner.lsofPath) liegen.", command: nil),
            ToolCheck(name: "Ollama-Log", purpose: "Letzte Anfragen und Generierung",
                      isAvailable: files.isReadableFile(atPath: logPath),
                      hint: "Erwartet unter \(logPath). Entsteht, wenn Ollama als Brew-Dienst läuft.",
                      command: "brew services start ollama"),
            ToolCheck(name: "macmon", purpose: "Leistung in Watt (optional)",
                      isAvailable: Macmon.find() != nil,
                      hint: "Ohne macmon fehlt nur die Leistungsanzeige; GPU und Speicher liest die App selbst.", command: "brew install macmon"),
        ]
    }
}
