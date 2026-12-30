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
            ToolCheck(name: "lsof", purpose: String(localized: "Active client connections"),
                      isAvailable: files.isExecutableFile(atPath: ConnectionScanner.lsofPath),
                      hint: String(localized: "Part of macOS, expected at \(ConnectionScanner.lsofPath)."), command: nil),
            ToolCheck(name: String(localized: "Ollama log"), purpose: String(localized: "Recent requests and generation status"),
                      isAvailable: files.isReadableFile(atPath: logPath),
                      hint: String(localized: "Expected at \(logPath). Created when Ollama runs as a Homebrew service."),
                      command: "brew services start ollama"),
            ToolCheck(name: "macmon", purpose: String(localized: "Power draw in watts (optional)"),
                      isAvailable: Macmon.find() != nil,
                      hint: String(localized: "Without macmon, only the power display is missing; the app reads GPU and memory itself."), command: "brew install macmon"),
        ]
    }
}
