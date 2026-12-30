import Foundation

/// Estimates from `/api/ps` alone whether a model is currently computing.
///
/// Ollama does not report this directly. Observed with 0.40.x:
/// - During the first request after loading, `expires_at` moves along with the clock.
/// - During later requests the old value stays until the end. If it expires
///   without the model disappearing, a request is active.
/// - At the end, `expires_at` jumps forward.
///
/// A shorter follow-up request therefore cannot be detected while it runs.
public struct ActivityDetector: Sendable {
    private struct Sample {
        let expiresAt: Date
        let time: Date
    }

    private var samples: [String: Sample] = [:]
    /// When activity was last detected.
    public private(set) var lastActivity: Date?

    public init() {}

    public mutating func update(models: [RunningModel], serverDate: Date?, now: Date = .now) -> Bool {
        var generating = false
        var next: [String: Sample] = [:]
        for model in models {
            guard let expires = model.expiresAt else { continue }
            next[model.name] = Sample(expiresAt: expires, time: now)

            // 3 s margin: the Date header only has a resolution of one second.
            if expires < (serverDate ?? now).addingTimeInterval(-3) { generating = true }

            if let previous = samples[model.name] {
                let elapsed = now.timeIntervalSince(previous.time)
                let shift = expires.timeIntervalSince(previous.expiresAt)
                if shift > 0.05 { lastActivity = now }
                if elapsed > 0.3, abs(shift - elapsed) < 0.25 * elapsed { generating = true }
            }
        }
        samples = next
        if generating { lastActivity = now }
        return generating
    }
}
