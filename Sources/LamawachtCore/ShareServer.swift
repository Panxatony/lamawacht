import Foundation
import Network

public struct ShareStatus: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        case starting
        case running(port: UInt16)
        case failed(String)
    }

    public var phase = Phase.starting
    public var clients = 0
    /// Whether any client wants hardware and connection data.
    public var wantsDetails = false

    public init() {}
}

/// Passes measurements on to other Lamawacht instances. Send-only: apart from the mode byte,
/// incoming data is never interpreted, and any further byte closes the connection.
public actor ShareServer {
    private static let maxClients = 8
    private static let handshakeTimeout = 10

    private final class Client {
        let connection: NWConnection
        var mode: ShareMode?
        var lastSent: ShareSnapshot?
        var isSending = false

        init(connection: NWConnection) { self.connection = connection }
    }

    /// Network callbacks and the actor share one queue, which makes `assumeIsolated` below valid.
    private nonisolated let queue = DispatchSerialQueue(label: "lamawacht.share.server")
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    public nonisolated let statusUpdates: AsyncStream<ShareStatus>
    private let statusContinuation: AsyncStream<ShareStatus>.Continuation
    private var status = ShareStatus() {
        didSet { if status != oldValue { statusContinuation.yield(status) } }
    }

    private var listener: NWListener?
    private var clients: [ObjectIdentifier: Client] = [:]
    private var current: ShareSnapshot?

    public init() {
        (statusUpdates, statusContinuation) = AsyncStream.makeStream()
    }

    /// With `ollamaPort`, the share announces itself via Bonjour for as long as it runs.
    public func start(code: ShareCode, port: UInt16 = ShareDefaults.port, ollamaPort: Int? = nil) {
        guard listener == nil else { return }
        let parameters = shareParameters(code: code)
        parameters.allowLocalEndpointReuse = true
        do {
            let listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: port) ?? .any)
            listener.stateUpdateHandler = { [weak self] state in
                self?.assumeIsolated { $0.listenerChanged(state) }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.assumeIsolated { $0.accept(connection) }
            }
            if let ollamaPort { listener.service = ShareDiscovery.service(ollamaPort: ollamaPort) }
            self.listener = listener
            listener.start(queue: queue)
        } catch {
            status.phase = .failed(error.localizedDescription)
        }
    }

    /// Stops sharing and disconnects all clients. The server cannot be reused afterwards.
    public func stop() {
        listener?.cancel()
        listener = nil
        clients.values.forEach { $0.connection.cancel() }
        clients = [:]
        statusContinuation.finish()
    }

    public func publish(_ snapshot: ShareSnapshot) {
        current = snapshot
        clients.values.forEach { send(to: $0) }
    }

    private func listenerChanged(_ state: NWListener.State) {
        switch state {
        case .ready:
            status.phase = .running(port: listener?.port?.rawValue ?? 0)
        case .waiting(let error), .failed(let error):
            if case .posix(.EADDRINUSE) = error {
                status.phase = .failed(String(localized: "The port is already in use"))
            } else {
                status.phase = .failed(ShareDiscovery.describe(error))
            }
        default: break
        }
    }

    private func accept(_ connection: NWConnection) {
        guard listener != nil, clients.count < Self.maxClients else {
            connection.cancel()
            return
        }
        let client = Client(connection: connection)
        let id = ObjectIdentifier(client)
        clients[id] = client
        connection.stateUpdateHandler = { [weak self] state in
            self?.assumeIsolated { $0.connectionChanged(id, state) }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + .seconds(Self.handshakeTimeout)) { [weak self] in
            self?.assumeIsolated { if $0.clients[id]?.mode == nil { $0.drop(id) } }
        }
    }

    private func connectionChanged(_ id: ObjectIdentifier, _ state: NWConnection.State) {
        switch state {
        case .ready: receiveMode(id)
        case .waiting, .failed, .cancelled: drop(id)
        default: break
        }
    }

    private func receiveMode(_ id: ObjectIdentifier) {
        clients[id]?.connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self] data, _, _, _ in
            self?.assumeIsolated {
                guard let client = $0.clients[id], let mode = data?.first.flatMap(ShareMode.init) else { return $0.drop(id) }
                client.mode = mode
                $0.updateCounts()
                $0.send(to: client)
                $0.watchForEnd(id)
            }
        }
    }

    /// Only fires when the client disconnects or sends data it is not allowed to send.
    private func watchForEnd(_ id: ObjectIdentifier) {
        clients[id]?.connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self] _, _, _, _ in
            self?.assumeIsolated { $0.drop(id) }
        }
    }

    private func drop(_ id: ObjectIdentifier) {
        guard let client = clients.removeValue(forKey: id) else { return }
        client.connection.cancel()
        updateCounts()
    }

    private func updateCounts() {
        let ready = clients.values.filter { $0.mode != nil }
        var next = status
        next.clients = ready.count
        next.wantsDetails = ready.contains { $0.mode == .full }
        status = next
    }

    /// Sends only changes and never more than one message at a time; a slow client
    /// then gets the latest state right away.
    private func send(to client: Client) {
        guard let mode = client.mode, !client.isSending, var snapshot = current else { return }
        if mode == .compact {
            snapshot.system = nil
            snapshot.power = nil
            snapshot.connections = nil
        }
        guard snapshot != client.lastSent else { return }
        var message = snapshot
        if let last = client.lastSent, last.requests == snapshot.requests { message.requests = nil }
        guard var data = try? JSONEncoder().encode(message) else { return }
        data.append(0x0A)

        client.lastSent = snapshot
        client.isSending = true
        let id = ObjectIdentifier(client)
        client.connection.send(content: data, completion: .contentProcessed { [weak self] error in
            self?.assumeIsolated {
                guard let client = $0.clients[id] else { return }
                if error != nil { return $0.drop(id) }
                client.isSending = false
                $0.send(to: client)
            }
        })
    }
}
