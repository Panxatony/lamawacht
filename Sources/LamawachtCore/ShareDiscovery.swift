import Foundation
import Network
import SystemConfiguration

/// Ein Mac im selben Netz, der seine Messdaten freigibt.
public struct DiscoveredServer: Sendable, Equatable, Identifiable {
    public let name: String
    /// Adresse seines Ollama-Servers.
    public let address: String

    public var id: String { address }
}

public enum DiscoveryEvent: Sendable, Equatable {
    case found([DiscoveredServer])
    case failed(String)
}

/// Bonjour-Suche nach Freigaben. Die Angaben sind unbestätigt, erst der Code weist die Gegenseite aus.
public enum ShareDiscovery {
    static let serviceType = "_lamawacht._tcp"

    /// Beispiel: `macbook.local`. Bleibt auch bei wechselnder IP-Adresse gültig.
    static var localHostName: String? {
        (SCDynamicStoreCopyLocalHostName(nil) as String?).map { $0 + ".local" }
    }

    static func service(ollamaPort: Int) -> NWListener.Service {
        var record = NWTXTRecord()
        record["host"] = localHostName
        record["port"] = String(ollamaPort)
        return NWListener.Service(type: serviceType, txtRecord: record)
    }

    /// Sucht, bis der lesende Task abgebrochen wird. Dieser Mac selbst wird ausgelassen.
    public static func servers() -> AsyncStream<DiscoveryEvent> {
        AsyncStream { continuation in
            let browser = NWBrowser(for: .bonjourWithTXTRecord(type: serviceType, domain: nil), using: NWParameters())
            browser.browseResultsChangedHandler = { results, _ in
                let servers = results.compactMap { result -> DiscoveredServer? in
                    guard case .service(let name, _, _, _) = result.endpoint,
                          case .bonjour(let record) = result.metadata else { return nil }
                    return server(name: name, host: record["host"], port: record["port"])
                }
                // Derselbe Mac kann über mehrere Schnittstellen auftauchen.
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
