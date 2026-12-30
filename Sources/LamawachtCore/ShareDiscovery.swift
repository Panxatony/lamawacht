import Foundation
import Network
import SystemConfiguration

/// A Mac on the same network that shares its measurements.
public struct DiscoveredServer: Sendable, Equatable, Identifiable {
    public let name: String
    /// Address of its Ollama server.
    public let address: String

    public var id: String { address }
}

public enum DiscoveryEvent: Sendable, Equatable {
    case found([DiscoveredServer])
    case failed(String)
}

/// Bonjour search for shares. The records are unverified; only the code authenticates the other side.
public enum ShareDiscovery {
    static let serviceType = "_lamawacht._tcp"

    /// Example: `macbook.local`. Stays valid when the IP address changes.
    static var localHostName: String? {
        (SCDynamicStoreCopyLocalHostName(nil) as String?).map { $0 + ".local" }
    }

    static func service(ollamaPort: Int) -> NWListener.Service {
        var record = NWTXTRecord()
        record["host"] = localHostName
        record["port"] = String(ollamaPort)
        return NWListener.Service(type: serviceType, txtRecord: record)
    }

    /// Searches until the consuming task is cancelled. Skips this Mac itself.
    public static func servers() -> AsyncStream<DiscoveryEvent> {
        AsyncStream { continuation in
            let browser = NWBrowser(for: .bonjourWithTXTRecord(type: serviceType, domain: nil), using: NWParameters())
            browser.browseResultsChangedHandler = { results, _ in
                let servers = results.compactMap { result -> DiscoveredServer? in
                    guard case .service(let name, _, _, _) = result.endpoint,
                          case .bonjour(let record) = result.metadata else { return nil }
                    return server(name: name, host: record["host"], port: record["port"])
                }
                // The same Mac can show up on several interfaces.
                let unique = Dictionary(servers.map { ($0.address, $0) }, uniquingKeysWith: { a, _ in a })
                continuation.yield(.found(unique.values.sorted { $0.name < $1.name }))
            }
            browser.stateUpdateHandler = { state in
                switch state {
                case .waiting(let error), .failed(let error):
                    continuation.yield(.failed(describe(error)))
                    if case .failed = state { continuation.finish() }
                default: break
                }
            }
            continuation.onTermination = { _ in browser.cancel() }
            browser.start(queue: DispatchQueue(label: "lamawacht.share.browser"))
        }
    }

    static func server(name: String, host: String?, port: String?) -> DiscoveredServer? {
        guard let host, host.wholeMatch(of: /[A-Za-z0-9-]+\.local/) != nil, let port = port.flatMap({ Int($0) }),
              let ollama = OllamaHost("http://\(host):\(port)"), !ollama.isLocal else { return nil }
        return DiscoveredServer(name: name, address: ollama.url.absoluteString)
    }

    static func describe(_ error: NWError) -> String {
        if case .dns(let code) = error, code == kDNSServiceErr_PolicyDenied {
            return "Zugriff auf das lokale Netzwerk fehlt. Erlauben unter Systemeinstellungen → Datenschutz & Sicherheit → Lokales Netzwerk."
        }
        return error.localizedDescription
    }
}
