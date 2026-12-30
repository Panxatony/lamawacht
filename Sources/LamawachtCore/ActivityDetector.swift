import Foundation

/// Schätzt allein aus `/api/ps`, ob ein Modell gerade rechnet.
///
/// Ollama meldet das nicht direkt. Beobachtet an 0.40.x:
/// - Bei der ersten Anfrage nach dem Laden wandert `expires_at` mit der Uhr mit.
/// - Bei späteren Anfragen bleibt der alte Wert bis zum Ende stehen. Läuft er dabei ab,
///   ohne dass das Modell verschwindet, ist eine Anfrage aktiv.
/// - Am Ende springt `expires_at` nach vorn.
///
/// Eine kürzere Folgeanfrage ist während der Laufzeit also nicht erkennbar.
public struct ActivityDetector: Sendable {
    private struct Sample {
        let expiresAt: Date
        let time: Date
    }

    private var samples: [String: Sample] = [:]
    /// Zeitpunkt, zu dem zuletzt eine Aktivität erkennbar war.
    public private(set) var lastActivity: Date?

    public init() {}

    public mutating func update(models: [RunningModel], serverDate: Date?, now: Date = .now) -> Bool {
        var generating = false
        var next: [String: Sample] = [:]
        for model in models {
            guard let expires = model.expiresAt else { continue }
            next[model.name] = Sample(expiresAt: expires, time: now)

            // 3 s Reserve: Der Date-Header hat nur Sekundenauflösung.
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
