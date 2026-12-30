import Foundation
import Network
import Testing
@testable import LamawachtCore

@Suite(.timeLimit(.minutes(1))) struct ShareTests {
    private let code = ShareCode.random()

    private func snapshot(generating: Bool) -> ShareSnapshot {
        let entry = RequestEntry(id: 1, date: Date(timeIntervalSince1970: 1000), status: 200, duration: 1.5,
                                 clientIP: "192.0.2.20", method: "POST", path: "/api/chat",
                                 tokens: TokenUsage(input: 20, evaluated: 1, output: 300, outputRate: 25))
        return ShareSnapshot(requests: [entry],
                             progress: generating ? [RequestProgress(id: "0-1", phase: .prompt(fraction: 0.5, rate: 600))] : [],
                             isGenerating: generating, isLogReadable: true, system: SystemMetrics.read(), power: nil,
                             connections: [ClientConnection(ip: "192.0.2.20", port: 5000, process: nil)])
    }

    /// Startet einen Server auf einem freien Port nur für diesen Test.
    private func startServer() async throws -> (ShareServer, UInt16) {
        let server = ShareServer()
        await server.start(code: code, port: 0)
        for await status in server.statusUpdates {
            if case .running(let port) = status.phase { return (server, port) }
            if case .failed(let message) = status.phase { Issue.record("\(message)"); break }
        }
        throw CancellationError()
    }

    @Test func codeRoundTripsAndForgivesTyping() throws {
        #expect(code.formatted.count == 24)
        #expect(ShareCode(code.formatted.lowercased().replacing("-", with: " ")) == code)
        #expect(ShareCode("OIL0-0000-0000-0000-0000") == ShareCode("0110-0000-0000-0000-0000"))
        #expect(ShareCode("ABCD") == nil)
        #expect(ShareCode("UUUU-UUUU-UUUU-UUUU-UUUU") == nil)
        #expect(ShareCode.random() != code)
    }

    @Test func deliversSnapshotThenOnlyChanges() async throws {
        let (server, port) = try await startServer()
        let first = snapshot(generating: false)
        await server.publish(first)
        var received: [ShareSnapshot] = []
        for await event in ShareClient.events(host: "127.0.0.1", port: port, code: code, details: true) {
            if case .failed(let message) = event { Issue.record("\(message)") }
            guard case .snapshot(let value) = event else { continue }
            received.append(value)
            if received.count == 1 {
                await server.publish(first)
                await server.publish(snapshot(generating: true))
            } else { break }
        }
        await server.stop()
        #expect(received.first == first)
        #expect(received.last?.isGenerating == true)
        #expect(received.last?.requests == nil)
    }

    @Test func validatesDiscoveredServers() {
        #expect(ShareDiscovery.server(name: "Mac", host: "anderer-mac.local", port: "11434")
            == DiscoveredServer(name: "Mac", address: "http://anderer-mac.local:11434"))
        #expect(ShareDiscovery.server(name: "Mac", host: ShareDiscovery.localHostName, port: "11434") == nil)
        for (host, port) in [(nil, "1"), ("example.com", "80"), ("a@b.local", "80"), ("mac.local", nil), ("mac.local", "99999")] as [(String?, String?)] {
            #expect(ShareDiscovery.server(name: "Mac", host: host, port: port) == nil)
        }
    }

    @Test func compactModeOmitsHardwareAndConnections() async throws {
        let (server, port) = try await startServer()
        await server.publish(snapshot(generating: true))
        for await event in ShareClient.events(host: "127.0.0.1", port: port, code: code, details: false) {
            guard case .snapshot(let value) = event else { continue }
            #expect(value.system == nil && value.connections == nil)
            #expect(value.requests?.count == 1)
            break
        }
        await server.stop()
    }

    @Test func wrongCodeGetsNothing() async throws {
        let (server, port) = try await startServer()
        await server.publish(snapshot(generating: true))
        var events: [ShareEvent] = []
        for await event in ShareClient.events(host: "127.0.0.1", port: port, code: .random(), details: true) { events.append(event) }
        await server.stop()
        #expect(events == [.failed("Code abgelehnt")])
    }

    @Test func plainConnectionGetsNoData() async throws {
        let (server, port) = try await startServer()
        await server.publish(snapshot(generating: true))
        let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        connection.start(queue: .global())
        connection.send(content: Data("fGET / HTTP/1.1\r\n\r\n".utf8), completion: .idempotent)
        let data = await withCheckedContinuation { result in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, _ in result.resume(returning: data ?? Data()) }
        }
        connection.cancel()
        await server.stop()
        // Höchstens eine kurze TLS-Fehlermeldung, nie Nutzdaten.
        #expect(data.count < 16)
        #expect(!String(decoding: data, as: UTF8.self).contains("api"))
    }

    @Test func stopDisconnectsClientsAndRefusesNewOnes() async throws {
        let (server, port) = try await startServer()
        await server.publish(snapshot(generating: false))
        var last: ShareEvent?
        for await event in ShareClient.events(host: "127.0.0.1", port: port, code: code, details: true) {
            if case .snapshot = event { await server.stop() }
            last = event
        }
        #expect(last == .failed("Verbindung getrennt"))
        var retry: [ShareEvent] = []
        for await event in ShareClient.events(host: "127.0.0.1", port: port, code: code, details: true) { retry.append(event) }
        #expect(retry == [.failed("Freigabe ist auf dem Ollama-Mac nicht aktiv")])
    }
}
