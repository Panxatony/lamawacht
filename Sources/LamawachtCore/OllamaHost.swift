import Foundation

/// Geprüfte Basisadresse eines Ollama-Servers.
public struct OllamaHost: Sendable, Equatable {
    public static let defaultAddress = "http://127.0.0.1:11434"

    public let url: URL
    public let host: String
    public let port: Int

    /// Akzeptiert auch Eingaben ohne Schema oder Port und verwirft Pfade.
    public init?(_ input: String) {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "http://" + text }
        guard let parts = URLComponents(string: text),
              let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil
        else { return nil }

        var clean = URLComponents()
        clean.scheme = scheme
        clean.host = host
        clean.port = parts.port ?? (scheme == "https" ? 443 : 11434)
        guard let url = clean.url, let port = clean.port, (1...65535).contains(port) else { return nil }
        self.url = url
        self.host = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
        self.port = port
    }

    /// Ob der Server auf diesem Mac läuft. Nur dann sind lsof, Log und macmon aussagekräftig.
    public var isLocal: Bool {
        if host == "localhost" || host == "::1" || host.hasPrefix("127.") { return true }
        if host == ProcessInfo.processInfo.hostName.lowercased() { return true }
        if host == ShareDiscovery.localHostName?.lowercased() { return true }
        return Self.interfaceAddresses().contains(host)
    }

    static func interfaceAddresses() -> Set<String> {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var result: Set<String> = []
        for entry in sequence(first: list, next: { $0?.pointee.ifa_next }) {
            guard let address = entry?.pointee.ifa_addr,
                  [AF_INET, AF_INET6].contains(Int32(address.pointee.sa_family)) else { continue }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &buffer, socklen_t(buffer.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
            let text = String(decoding: bytes, as: UTF8.self)
            result.insert(String(text.prefix { $0 != "%" }).lowercased())
        }
        return result
    }
}
