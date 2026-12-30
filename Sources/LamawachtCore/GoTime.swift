import Foundation

/// Parser für die Zeitformate, die Go (und damit Ollama) ausgibt.
public enum GoTime {
    /// RFC 3339 mit 0 bis 9 Nachkommastellen, z. B. `2026-12-30T20:34:49.515742+01:00`.
    public static func date(_ text: String) -> Date? {
        guard let match = text.wholeMatch(of: /(\d+-\d\d-\d\dT\d\d:\d\d:\d\d)(\.\d+)?(Z|[+-]\d\d:\d\d)/),
              let base = try? Date(String(match.1 + match.3), strategy: .iso8601)
        else { return nil }
        let fraction = match.2.flatMap { Double("0" + $0) } ?? 0
        return base.addingTimeInterval(fraction)
    }

    /// Go-Dauer in Sekunden, z. B. `4ms`, `17.21s`, `1m23s`, `76.542µs`.
    public static func duration(_ text: String) -> TimeInterval? {
        var rest = Substring(text)
        guard !rest.isEmpty else { return nil }
        if rest == "0" { return 0 }
        var total = 0.0
        while !rest.isEmpty {
            // "µs" kommt in zwei Unicode-Schreibweisen vor.
            guard let match = rest.prefixMatch(of: /(\d+(?:\.\d+)?)(ns|us|\u{00B5}s|\u{03BC}s|ms|h|m|s)/),
                  let value = Double(match.1)
            else { return nil }
            let factor: Double = switch match.2 {
            case "h": 3600
            case "m": 60
            case "s": 1
            case "ms": 1e-3
            case "ns": 1e-9
            default: 1e-6
            }
            total += value * factor
            rest = rest[match.range.upperBound...]
        }
        return total
    }
}
