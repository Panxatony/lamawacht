import Foundation

/// Eine bestehende TCP-Verbindung eines Clients zu Ollama.
public struct ClientConnection: Codable, Sendable, Equatable, Identifiable {
    public let ip: String
    public let port: Int
    /// Programmname; nur bei Clients auf diesem Mac bekannt.
    public let process: String?

    public var id: String { "\(ip)#\(port)" }
}

public enum ConnectionScanner {
    public static let lsofPath = "/usr/sbin/lsof"

    /// `nil`, wenn lsof nicht ausgeführt werden konnte.
    public static func scan(port: Int) async -> [ClientConnection]? {
        let arguments = ["-nP", "-iTCP:\(port)", "-sTCP:ESTABLISHED", "-Fpcn"]
        guard let data = await Subprocess.output(of: lsofPath, arguments) else { return nil }
        return parse(String(decoding: data, as: UTF8.self), port: port, ownPID: getpid())
    }

    /// Wertet die feldweise Ausgabe (`-F pcn`) aus. Gezählt wird die Serverseite;
    /// die Clientseite liefert bei lokalen Verbindungen nur den Programmnamen.
    static func parse(_ output: String, port: Int, ownPID: Int32) -> [ClientConnection] {
        struct Peer: Hashable {
            let ip: String
            let port: Int
        }
        var pid: Int32 = 0
        var command = ""
        var clients: [Peer] = []
        var owners: [Peer: (pid: Int32, command: String)] = [:]

        for line in output.split(separator: "\n") {
            let value = line.dropFirst()
            switch line.first {
            case "p": pid = Int32(value) ?? 0
            case "c": command = String(value)
            case "n":
                let ends = value.components(separatedBy: "->")
                guard ends.count == 2, let local = endpoint(ends[0]), let remote = endpoint(ends[1]) else { continue }
                if local.port == port {
                    clients.append(Peer(ip: remote.ip, port: remote.port))
                } else {
                    owners[Peer(ip: local.ip, port: local.port)] = (pid, command)
                }
            default: break
            }
        }

        var seen: Set<Peer> = []
        return clients.compactMap { peer in
            let owner = owners[peer]
            guard owner?.pid != ownPID, seen.insert(peer).inserted else { return nil }
            return ClientConnection(ip: peer.ip, port: peer.port, process: owner?.command)
        }
        .sorted { ($0.ip, $0.port) < ($1.ip, $1.port) }
    }

    private static func endpoint(_ text: String) -> (ip: String, port: Int)? {
        guard let colon = text.lastIndex(of: ":"), let port = Int(text[text.index(after: colon)...]) else { return nil }
        return (normalizedIP(String(text[..<colon])), port)
    }
}
