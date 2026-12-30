import Foundation

/// Leistungswerte aus `macmon pipe`. Dafür gibt es keine öffentliche macOS-Schnittstelle.
public struct PowerMetrics: Codable, Sendable, Equatable {
    public let gpuWatts: Double?
    /// Leistung des gesamten Chips.
    public let chipWatts: Double?

    private enum CodingKeys: String, CodingKey {
        case gpuPower = "gpu_power"
        case chipPower = "chip_power"
        case allPower = "all_power"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        gpuWatts = try c.decodeIfPresent(Double.self, forKey: .gpuPower)
        // `all_power` heißt der Wert in macmon vor 0.12.
        chipWatts = try c.decodeIfPresent(Double.self, forKey: .chipPower)
            ?? c.decodeIfPresent(Double.self, forKey: .allPower)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(gpuWatts, forKey: .gpuPower)
        try c.encodeIfPresent(chipWatts, forKey: .chipPower)
    }
}

public enum Macmon {
    static let searchPaths = ["/opt/homebrew/bin/macmon", "/usr/local/bin/macmon"]

    public static func find() -> String? {
        searchPaths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Startet `macmon pipe`. Wird der lesende Task abgebrochen, endet auch der Prozess.
    public static func metrics(executable: String) -> AsyncStream<PowerMetrics> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let process = Process()
            let pipe = Pipe()
            process.executableURL = URL(filePath: executable)
            process.arguments = ["pipe"]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch {
                continuation.finish()
                return
            }
            let pid = process.processIdentifier
            let reader = Task.detached(priority: .utility) {
                do {
                    for try await line in pipe.fileHandleForReading.bytes.lines {
                        if let value = try? JSONDecoder().decode(PowerMetrics.self, from: Data(line.utf8)) {
                            continuation.yield(value)
                        }
                    }
                } catch {}
                continuation.finish()
            }
            continuation.onTermination = { reason in
                if case .cancelled = reason { kill(pid, SIGTERM) }
                reader.cancel()
            }
        }
    }
}
