import CryptoKit
import Foundation
import Network

/// Access code of a share: 20 random characters, i.e. 100 bits.
///
/// The length is necessary because a short code could be brute-forced
/// from a recorded handshake.
public struct ShareCode: Sendable, Equatable {
    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    private static let length = 20

    private let characters: String

    public static func random() -> ShareCode {
        // Swift's default generator is cryptographically secure.
        ShareCode(characters: String((0..<length).map { _ in alphabet.randomElement()! }))
    }

    private init(characters: String) {
        self.characters = characters
    }

    /// Tolerates lowercase, separators, and mixing up O/0 and I, L/1.
    public init?(_ input: String) {
        let text = input.uppercased().filter { $0.isLetter || $0.isNumber }
            .replacing("O", with: "0").replacing("I", with: "1").replacing("L", with: "1")
        guard text.count == Self.length, text.allSatisfy(Self.alphabet.contains) else { return nil }
        characters = text
    }

    /// In groups of four, for reading aloud or typing.
    public var formatted: String {
        stride(from: 0, to: Self.length, by: 4)
            .map { String(characters.dropFirst($0).prefix(4)) }.joined(separator: "-")
    }

    var key: SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(characters.utf8)),
                               info: Data("lamawacht-share-v1".utf8), outputByteCount: 32)
    }
}

/// Everything a share transmits: the same metadata the app shows locally.
public struct ShareSnapshot: Codable, Sendable, Equatable {
    /// `nil` means unchanged since the last message.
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

/// The only byte a client ever sends.
enum ShareMode: UInt8 {
    /// Requests and progress only, while nothing is visible on the client.
    case compact = 0x63
    /// Hardware and connections as well.
    case full = 0x66
}

public enum ShareDefaults {
    public static let port: UInt16 = 11435
}

/// TLS 1.2 with a pre-shared key: both sides must know the code
/// before a single byte of payload is exchanged. No certificates involved.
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
    // Detects peers that went to sleep or disappeared.
    tcp.enableKeepalive = true
    tcp.keepaliveIdle = 5
    tcp.keepaliveInterval = 3
    tcp.keepaliveCount = 3
    return NWParameters(tls: tls, tcp: tcp)
}
