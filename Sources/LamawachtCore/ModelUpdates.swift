import CryptoKit
import Foundation

public enum UpdateState: Sendable, Equatable {
    case checking
    case current
    case available
    /// Created locally or from another source.
    case notCheckable
    case failed(String)
}

/// Asks the Ollama registry for the state of a model. The only connection outside the
/// configured host; only on demand, and only the model name is transmitted.
public final class RegistryClient: Sendable {
    private static let registry = URL(string: "https://registry.ollama.ai")!
    private let session: URLSession

    public init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }

    /// The digest from `/api/tags` is the SHA-256 of the manifest that the registry serves as well.
    public func check(_ model: AvailableModel) async -> UpdateState {
        guard let local = model.digest, let url = Self.manifestURL(for: model.name) else { return .notCheckable }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.docker.distribution.manifest.v2+json", forHTTPHeaderField: "Accept")
        request.setValue("Lamawacht", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: request)
            switch (response as? HTTPURLResponse)?.statusCode {
            case 200:
                let remote = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                return remote == local ? .current : .available
            case 404: return .notCheckable
            case let code: return .failed(String(localized: "The registry responded with HTTP \(String(code ?? 0))"))
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// `name[:tag]` or `namespace/name[:tag]`; other registries are not queried.
    static func manifestURL(for name: String) -> URL? {
        guard let match = name.wholeMatch(of: /(?:([\w.-]+)\/)?([\w.-]+)(?::([\w.-]+))?/) else { return nil }
        let parts = [match.1.map(String.init) ?? "library", String(match.2), match.3.map(String.init) ?? "latest"]
        guard !parts.contains(where: { $0.allSatisfy { $0 == "." } }) else { return nil }
        return registry.appending(path: "v2/\(parts[0])/\(parts[1])/manifests/\(parts[2])")
    }
}

/// Progress of a `POST /api/pull`, summed over all layers.
public struct PullProgress: Sendable, Equatable {
    struct Event: Decodable {
        let status: String?
        let digest: String?
        let total: Int64?
        let completed: Int64?
        let error: String?
    }

    private var layers: [String: (total: Int64, completed: Int64)] = [:]
    public private(set) var isFinished = false

    public init() {}

    public var total: Int64 { layers.values.reduce(0) { $0 + $1.total } }
    public var completed: Int64 { layers.values.reduce(0) { $0 + $1.completed } }
    /// `nil` while nothing is being transferred (fetching the manifest, verifying, writing).
    public var fraction: Double? { total > 0 && completed < total ? Double(completed) / Double(total) : nil }

    mutating func apply(_ event: Event) throws {
        if let error = event.error { throw OllamaError.pullFailed(error) }
        if let digest = event.digest, let total = event.total {
            layers[digest] = (total, event.completed ?? 0)
        }
        if event.status == "success" { isFinished = true }
    }

    public static func == (a: PullProgress, b: PullProgress) -> Bool {
        a.total == b.total && a.completed == b.completed && a.isFinished == b.isFinished
    }
}
