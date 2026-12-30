import Foundation

/// Prüft, welche externen Hilfsmittel vorhanden sind. Installiert selbst nichts.
public struct ToolCheck: Sendable, Equatable, Identifiable {
    public let name: String
    public let purpose: String
    public let isAvailable: Bool
    /// Was der Nutzer tun kann, wenn es fehlt.
    public let hint: String
    /// Kopierbarer Befehl, falls es einen gibt.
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
