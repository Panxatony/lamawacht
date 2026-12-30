import Foundation

public enum OllamaError: LocalizedError, Equatable {
    case badStatus(Int)
    case pullFailed(String)
    case pullIncomplete

    public var errorDescription: String? {
        switch self {
        case .badStatus(let code): String(localized: "Ollama responded with HTTP \(String(code))")
        case .pullFailed(let message): message
        case .pullIncomplete: String(localized: "Ollama ended the update early")
        }
    }
}

/// Talks to the configured host only: no redirects,
/// no proxy, no cache, no cookies.
public final class OllamaClient: Sendable {
    public struct RunningSnapshot: Sendable {
        public let models: [RunningModel]
        /// Server time from the `Date` header; compensates for clock differences.
        public let serverDate: Date?
    }

    public let host: OllamaHost
    private let session: URLSession

    public init(host: OllamaHost) {
        self.host = host
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 4
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.connectionProxyDictionary = [:]
        config.httpMaximumConnectionsPerHost = 2
        session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }

    /// Closes open connections; the client cannot be used afterwards.
    public func invalidate() {
        session.invalidateAndCancel()
    }

    public func version() async throws -> String {
        try await get("api/version", as: VersionResponse.self).0.version
    }

    public func runningModels() async throws -> RunningSnapshot {
        let (body, response) = try await get("api/ps", as: RunningModelsResponse.self)
        let date = response.value(forHTTPHeaderField: "Date").flatMap(Self.httpDate)
        return RunningSnapshot(models: body.models, serverDate: date)
    }

    public func availableModels() async throws -> [AvailableModel] {
        try await get("api/tags", as: AvailableModelsResponse.self).0.models
    }

    /// Unloads a model. Sends no prompt and discards the response.
    public func unload(model: String) async throws {
        struct Body: Encodable {
            let model: String
            let keep_alive = 0
            let stream = false
        }
        var request = URLRequest(url: host.url.appending(path: "api/generate"), timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Body(model: model))
        let (_, response) = try await session.data(for: request)
        try Self.check(response)
    }

    /// Downloads the current version of a model through Ollama. Cancelling the task cancels the download;
    /// Ollama reuses the parts already downloaded on the next attempt.
    public func pull(model: String, onProgress: @Sendable (PullProgress) async -> Void) async throws {
        struct Body: Encodable {
            let model: String
        }
        // No line arrives for a long time while large files are being verified.
        var request = URLRequest(url: host.url.appending(path: "api/pull"), timeoutInterval: 900)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Body(model: model))
        let (bytes, response) = try await session.bytes(for: request)
        try Self.check(response)

        var progress = PullProgress()
        var lastReport = ContinuousClock.now - .seconds(1)
        for try await line in bytes.lines {
            try progress.apply(JSONDecoder().decode(PullProgress.Event.self, from: Data(line.utf8)))
            if lastReport.duration(to: .now) > .milliseconds(250) {
                lastReport = .now
                await onProgress(progress)
            }
        }
        guard progress.isFinished else { throw OllamaError.pullIncomplete }
    }

    private func get<T: Decodable>(_ path: String, as type: T.Type) async throws -> (T, HTTPURLResponse) {
        let (data, response) = try await session.data(from: host.url.appending(path: path))
        let http = try Self.check(response)
        return (try JSONDecoder().decode(T.self, from: data), http)
    }

    @discardableResult
    private static func check(_ response: URLResponse) throws -> HTTPURLResponse {
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard http.statusCode == 200 else { throw OllamaError.badStatus(http.statusCode) }
        return http
    }

    static func httpDate(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: text)
    }
}

final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}
