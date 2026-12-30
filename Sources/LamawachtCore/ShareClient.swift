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

    /// Verbindet sich mit einer Freigabe. Der Strom endet mit der Verbindung;
    /// Abbrechen des lesenden Tasks trennt sie.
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
                if connection.state != .ready { finish("Keine Antwort") }
            }
        }
    }

    private static func read(_ connection: NWConnection, buffer: Data, _ continuation: AsyncStream<ShareEvent>.Continuation) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { data, _, isComplete, error in
            var buffer = buffer + (data ?? Data())
            while let newline = buffer.firstIndex(of: 0x0A) {
                guard let snapshot = try? JSONDecoder().decode(ShareSnapshot.self, from: buffer[..<newline]) else {
                    continuation.yield(.failed("Unverständliche Daten. Läuft auf beiden Macs dieselbe Version?"))
                    continuation.finish()
                    return
                }
                continuation.yield(.snapshot(snapshot))
                buffer = Data(buffer[buffer.index(after: newline)...])
            }
            if isComplete || error != nil || buffer.count > maxMessage {
                continuation.yield(.failed("Verbindung getrennt"))
                continuation.finish()
            } else {
                read(connection, buffer: buffer, continuation)
            }
        }
    }

    private static func describe(_ error: NWError) -> String {
        switch error {
        case .tls: "Code abgelehnt"
        case .posix(.ECONNREFUSED): "Freigabe ist auf dem Ollama-Mac nicht aktiv"
        case .posix(.ETIMEDOUT), .posix(.EHOSTUNREACH), .posix(.EHOSTDOWN), .posix(.ENETUNREACH): "Ollama-Mac nicht erreichbar"
        default: error.localizedDescription
        }
    }
}
