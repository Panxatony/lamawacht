import CryptoKit
import Foundation
import Network

/// Zugangscode der Freigabe: 20 zufällige Zeichen, also 100 Bit.
///
/// Die Länge ist nötig, weil sich ein kurzer Code aus einem mitgeschnittenen
/// Verbindungsaufbau durch Ausprobieren ermitteln ließe.
public struct ShareCode: Sendable, Equatable {
    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    private static let length = 20

    private let characters: String

    public static func random() -> ShareCode {
        // Swifts Standardgenerator ist kryptografisch sicher.
        ShareCode(characters: String((0..<length).map { _ in alphabet.randomElement()! }))
    }

    private init(characters: String) {
        self.characters = characters
    }

    /// Verzeiht Kleinschreibung, Trennzeichen und die Verwechslung von O/0 und I, L/1.
    public init?(_ input: String) {
        let text = input.uppercased().filter { $0.isLetter || $0.isNumber }
            .replacing("O", with: "0").replacing("I", with: "1").replacing("L", with: "1")
        guard text.count == Self.length, text.allSatisfy(Self.alphabet.contains) else { return nil }
        characters = text
    }

    /// In Vierergruppen, zum Ablesen.
    public var formatted: String {
        stride(from: 0, to: Self.length, by: 4)
            .map { String(characters.dropFirst($0).prefix(4)) }.joined(separator: "-")
    }

    var key: SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(characters.utf8)),
                               info: Data("lamawacht-share-v1".utf8), outputByteCount: 32)
    }
}

/// Alles, was eine Freigabe überträgt: dieselben Metadaten, die die App lokal anzeigt.
public struct ShareSnapshot: Codable, Sendable, Equatable {
    /// `nil` heißt: unverändert seit der letzten Nachricht.
    public var requests: [RequestEntry]?
    public var progress: [RequestProgress]
    public var isGenerating: Bool
    public var isLogReadable: Bool
    public var system: SystemMetrics?
    public var power: PowerMetrics?
    public var connections: [ClientConnection]?

    public init(requests: [RequestEntry]?, progress: [RequestProgress], isGenerating: Bool, isLogReadable: Bool,
                system: SystemMetrics?, power: PowerMetrics?, connections: [ClientConnection]?) {
        self.requests = requests
        self.progress = progress
        self.isGenerating = isGenerating
        self.isLogReadable = isLogReadable
        self.system = system
        self.power = power
        self.connections = connections
    }
}

/// Das einzige Byte, das ein Client je sendet.
enum ShareMode: UInt8 {
    /// Nur Anfragen und Fortschritt, solange beim Client nichts sichtbar ist.
    case compact = 0x63
    /// Zusätzlich Hardware und Verbindungen.
    case full = 0x66
}

public enum ShareDefaults {
    public static let port: UInt16 = 11435
}

/// TLS 1.2 mit vorab geteiltem Schlüssel: Beide Seiten müssen den Code kennen,
/// bevor ein einziges Byte Nutzdaten fließt. Zertifikate sind nicht im Spiel.
func shareParameters(code: ShareCode) -> NWParameters {
    let tls = NWProtocolTLS.Options()
    let options = tls.securityProtocolOptions
    let key = code.key.withUnsafeBytes { DispatchData(bytes: $0) }
    let identity = Data("lamawacht".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
    sec_protocol_options_add_pre_shared_key(options, key as __DispatchData, identity as __DispatchData)
    sec_protocol_options_append_tls_ciphersuite(options, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
    sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
    sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)

    let tcp = NWProtocolTCP.Options()
    tcp.noDelay = true
    tcp.connectionTimeout = 5
    // Erkennt schlafende oder verschwundene Gegenstellen.
    tcp.enableKeepalive = true
    tcp.keepaliveIdle = 5
    tcp.keepaliveInterval = 3
    tcp.keepaliveCount = 3
    return NWParameters(tls: tls, tcp: tcp)
}
