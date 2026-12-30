import Foundation

enum Subprocess {
    /// Führt ein Programm ohne Shell aus und liefert stdout; stderr wird verworfen.
    static func output(of executable: String, _ arguments: [String], timeout: TimeInterval = 5) async -> Data? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                let pipe = Pipe()
                process.executableURL = URL(filePath: executable)
                process.arguments = arguments
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = pipe
                process.standardError = FileHandle.nullDevice
                do { try process.run() } catch {
                    continuation.resume(returning: nil)
                    return
                }
                let pid = process.processIdentifier
                let watchdog = DispatchWorkItem { kill(pid, SIGKILL) }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: watchdog)
                let data = try? pipe.fileHandleForReading.readToEnd()
                watchdog.cancel()
                process.waitUntilExit()
                continuation.resume(returning: process.terminationReason == .exit ? data ?? Data() : nil)
            }
        }
    }
}
