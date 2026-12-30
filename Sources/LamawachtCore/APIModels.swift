import Foundation

/// Antwort von `GET /api/version`.
struct VersionResponse: Decodable {
    let version: String
}

/// Antwort von `GET /api/ps`.
struct RunningModelsResponse: Decodable {
    let models: [RunningModel]
}

/// Antwort von `GET /api/tags`.
struct AvailableModelsResponse: Decodable {
    let models: [AvailableModel]
}

public struct ModelDetails: Decodable, Sendable, Equatable {
    public let parameterSize: String?
    public let quantizationLevel: String?
    /// Maximale Kontextlänge des Modells (nur in `/api/tags`).
    public let contextLength: Int?

    enum CodingKeys: String, CodingKey {
        case parameterSize = "parameter_size"
        case quantizationLevel = "quantization_level"
        case contextLength = "context_length"
    }
}

/// Ein geladenes Modell aus `/api/ps`.
public struct RunningModel: Decodable, Sendable, Equatable, Identifiable {
    public let name: String
    public let size: Int64
    public let sizeVRAM: Int64
    /// Tatsächlich belegte Kontextlänge.
    public let contextLength: Int?
    public let expiresAt: Date?
    public let details: ModelDetails?

    public var id: String { name }

    /// Anteil des Modells im GPU-Speicher (0…1).
    public var vramFraction: Double {
        size > 0 ? min(1, Double(sizeVRAM) / Double(size)) : 0
    }

    enum CodingKeys: String, CodingKey {
        case name, size, details
        case sizeVRAM = "size_vram"
        case contextLength = "context_length"
        case expiresAt = "expires_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        size = try c.decode(Int64.self, forKey: .size)
        sizeVRAM = try c.decodeIfPresent(Int64.self, forKey: .sizeVRAM) ?? 0
        contextLength = try c.decodeIfPresent(Int.self, forKey: .contextLength)
        expiresAt = try c.decodeIfPresent(String.self, forKey: .expiresAt).flatMap(GoTime.date)
        details = try c.decodeIfPresent(ModelDetails.self, forKey: .details)
    }

    init(name: String, size: Int64 = 1, sizeVRAM: Int64 = 1, expiresAt: Date?) {
        self.name = name
        self.size = size
        self.sizeVRAM = sizeVRAM
        self.contextLength = nil
        self.expiresAt = expiresAt
        self.details = nil
    }
}

/// Ein installiertes Modell aus `/api/tags`.
public struct AvailableModel: Decodable, Sendable, Equatable, Identifiable {
    public let name: String
    public let size: Int64
    public let digest: String?
    public let details: ModelDetails?

    public var id: String { name }
}
