import Foundation
import LamawachtCore

enum Format {
    static func bytes(_ value: Int64) -> String { value.formatted(.byteCount(style: .file)) }
    static func memory(_ value: Int64) -> String { value.formatted(.byteCount(style: .memory)) }
    static func percent(_ value: Double) -> String { value.formatted(.percent.precision(.fractionLength(0))) }
    static func watts(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) + " W" }

    static func rate(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0))) + " Token/s"
    }

    static func tokens(_ usage: TokenUsage) -> String {
        let rate = usage.outputRate.map { " · \(Format.rate($0))" } ?? ""
        return "\(usage.input.formatted()) ein · \(usage.output.formatted()) aus\(rate)"
    }

    static func duration(_ seconds: TimeInterval) -> String {
        switch seconds {
        case ..<0.001: "<1 ms"
        case ..<1: "\(Int((seconds * 1000).rounded())) ms"
        case ..<60: seconds.formatted(.number.precision(.fractionLength(0...1))) + " s"
        default: clock(seconds)
        }
    }

    static func expiry(_ date: Date, now: Date) -> String {
        let rest = date.timeIntervalSince(now)
        // keep_alive -1 results in a date in the distant future.
        if rest > 365 * 86400 { return "Bleibt dauerhaft geladen" }
        if rest <= 0 { return "Haltezeit abgelaufen, wird nach der laufenden Anfrage entladen" }
        return "Entladen in \(clock(rest))"
    }

    private static func clock(_ seconds: TimeInterval) -> String {
        let pattern: Duration.TimeFormatStyle.Pattern = seconds >= 3600 ? .hourMinuteSecond : .minuteSecond
        return Duration.seconds(seconds.rounded()).formatted(.time(pattern: pattern))
    }
}
