import Foundation
import Network

public enum ShareEvent: Sendable, Equatable {
    case connected
    case snapshot(ShareSnapshot)
    case failed(String)
}

public enum ShareClient {
    private static let maxMessage = 1 << 20
    private static let timeout = 10

    /// Connects to a share. The stream ends with the connection;
    /// cancelling the consuming task closes it.
    public static func events(host: String, port: UInt16 = ShareDefaults.port, code: ShareCode,
                              details: Bool) -> AsyncStream<ShareEvent> {
        AsyncStream { continuation in
            let queue = DispatchQueue(label: "lamawacht.share.client")
            let connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port) ?? .any,
                                          using: shareParameters(code: code))
            let finish: @Sendable (String) -> Void = { message in
                continuation.yield(.failed(message))
                continuation.finish()
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let mode: ShareMode = details ? .full : .compact
                    connection.send(content: Data([mode.rawValue]), completion: .idempotent)
                    continuation.yield(.connected)
                    read(connection, buffer: Data(), continuation)
                case .waiting(let error), .failed(let error): finish(describe(error))
                case .cancelled: continuation.finish()
                default: break
                }
            }
            continuation.onTermination = { _ in connection.cancel() }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + .seconds(timeout)) {
                if connection.state != .ready { finish(String(localized: "No response")) }
            }
        }
    }

    private static func read(_ connection: NWConnection, buffer: Data, _ continuation: AsyncStream<ShareEvent>.Continuation) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { data, _, isComplete, error in
            var buffer = buffer + (data ?? Data())
            while let newline = buffer.firstIndex(of: 0x0A) {
                guard let snapshot = try? JSONDecoder().decode(ShareSnapshot.self, from: buffer[..<newline]) else {
                    continuation.yield(.failed(String(localized: "Unreadable data. Are both Macs running the same version?")))
                    continuation.finish()
                    return
                }
                continuation.yield(.snapshot(snapshot))
                buffer = Data(buffer[buffer.index(after: newline)...])
            }
            if isComplete || error != nil || buffer.count > maxMessage {
                continuation.yield(.failed(String(localized: "Disconnected")))
                continuation.finish()
            } else {
                read(connection, buffer: buffer, continuation)
            }
        }
    }

    private static func describe(_ error: NWError) -> String {
        switch error {
        case .tls: String(localized: "Code rejected")
        case .posix(.ECONNREFUSED): String(localized: "Sharing is turned off on the Ollama Mac")
        case .posix(.ETIMEDOUT), .posix(.EHOSTUNREACH), .posix(.EHOSTDOWN), .posix(.ENETUNREACH): String(localized: "Ollama Mac not reachable")
        default: error.localizedDescription
        }
    }
}
