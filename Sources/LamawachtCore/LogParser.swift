import Foundation

/// Token-Zahlen einer Anfrage.
public struct TokenUsage: Codable, Sendable, Equatable {
    /// Gesamte Eingabe, einschließlich der Token aus dem Prompt-Cache.
    public let input: Int
    /// Davon wirklich neu berechnet.
    public let evaluated: Int
    public let output: Int
    /// Ausgabegeschwindigkeit in Token pro Sekunde.
    public let outputRate: Double?

    public var cached: Int { max(0, input - evaluated) }
}

/// Stand einer laufenden Rechnung, so wie llama-server ihn zuletzt gemeldet hat.
public struct RequestProgress: Codable, Sendable, Equatable, Identifiable {
    public enum Phase: Codable, Sendable, Equatable {
        /// Der Prompt wird verarbeitet. Bei kurzen Prompts meldet das Log keinen Anteil.
        case prompt(fraction: Double?, rate: Double?)
        /// Die Ausgabe läuft. Zahlen kommen erst nach einigen Sekunden, dann etwa alle 3 s.
        case output(tokens: Int?, rate: Double?)
    }

    public let id: String
    public let phase: Phase
}

/// Metadaten einer abgeschlossenen Anfrage. Inhalte kommen hier bewusst nicht vor.
public struct RequestEntry: Codable, Sendable, Equatable, Identifiable {
    public let id: Int
    public let date: Date
    public let status: Int
    public let duration: TimeInterval
    public let clientIP: String
    public let method: String
    public let path: String
    /// `nil`, wenn das Log keine Zahlen enthält oder die Zuordnung nicht eindeutig ist.
    public let tokens: TokenUsage?

    /// Anfragen, bei denen ein Modell rechnet.
    static func isInference(method: String, path: String) -> Bool {
        method == "POST" && ["/api/chat", "/api/generate", "/api/embed", "/api/embeddings", "/v1/chat/completions",
                             "/v1/completions", "/v1/responses", "/v1/messages", "/v1/embeddings"].contains(path)
    }

    /// Reine Statusabfragen, wie sie auch dieser Monitor selbst erzeugt.
    public var isStatusPoll: Bool {
        method == "HEAD" || (method == "GET" && ["/", "/api/ps", "/api/version", "/api/tags"].contains(path))
    }
}

extension [RequestEntry] {
    /// Kürzt eine Liste (neueste zuerst). Statusabfragen haben ein eigenes, kleineres Limit:
    /// Der Monitor erzeugt sie laufend und würde sonst die echten Anfragen verdrängen.
    public func trimmed(requests: Int, polls: Int) -> [RequestEntry] {
        var requests = requests
        var polls = polls
        return filter {
            if $0.isStatusPoll { polls -= 1; return polls >= 0 }
            requests -= 1
            return requests >= 0
        }
    }
}

/// Liest aus dem Ollama-Log nur GIN-Zugriffszeilen sowie Start-/Stopp-Marker,
/// Fortschritt und Token-Zahlen der Rechen-Slots. Alles andere wird sofort verworfen.
public struct LogParser: Sendable {
    private struct Slot: Hashable {
        let id: Int
        let task: Int
    }

    private struct Work {
        var input: Int?
        var evaluated: Int?
        var output: Int?
        var evaluationTime = 0.0
        var outputTime = 0.0
        var phase = RequestProgress.Phase.prompt(fraction: nil, rate: nil)
    }

    /// Fertig gerechnet, wartet auf die zugehörige Zugriffszeile.
    private struct Finished {
        let usage: TokenUsage?
        let time: TimeInterval
    }

    private var partial = Data()
    private var nextID = 0
    private var activeSlots: [Slot: Work] = [:]
    private var finished: [Finished] = []

    public var isGenerating: Bool { !activeSlots.isEmpty }

    /// Laufende Rechnungen, die älteste zuerst.
    public var progress: [RequestProgress] {
        activeSlots.sorted { ($0.key.task, $0.key.id) < ($1.key.task, $1.key.id) }
            .map { RequestProgress(id: "\($0.key.id)-\($0.key.task)", phase: $0.value.phase) }
    }

    public init() {}

    /// Verarbeitet neue Bytes und gibt die darin abgeschlossenen Anfragen zurück.
    public mutating func consume(_ data: Data) -> [RequestEntry] {
        var entries: [RequestEntry] = []
        partial.append(data)
        while let newline = partial.firstIndex(of: 0x0A) {
            if let entry = parse(line: partial[partial.startIndex..<newline]) { entries.append(entry) }
            partial = partial[partial.index(after: newline)...]
        }
        // Überlange Zeilen sind nie eine der gesuchten; nicht im Speicher halten.
        partial = partial.count > 4096 ? Data([0x3F]) : Data(partial)
        return entries
    }

    /// Nach Log-Rotation oder wenn kein Modell mehr geladen ist.
    public mutating func resetActivity() {
        activeSlots = [:]
        finished = []
    }

    public mutating func discardPartialLine() {
        partial = Data()
    }

    private mutating func parse(line: Data) -> RequestEntry? {
        guard line.count <= 1024 else { return nil }
        if line.starts(with: Self.ginPrefix) {
            return parseRequest(String(decoding: line, as: UTF8.self))
        }
        if line.starts(with: Self.slotPrefix) {
            parseSlot(String(decoding: line, as: UTF8.self))
        }
        return nil
    }

    private static let ginPrefix = Data("[GIN] ".utf8)
    private static let slotPrefix = Data("slot ".utf8)

    private mutating func parseRequest(_ line: String) -> RequestEntry? {
        let pattern = /\[GIN\] (\d{4})\/(\d\d)\/(\d\d) - (\d\d):(\d\d):(\d\d) \|\s*(\d{3}) \|\s*(\S+) \|\s*(\S+) \|\s*([A-Z]+)\s+"([^"]*)"\s*/
        guard let m = line.wholeMatch(of: pattern), let status = Int(m.7),
              let duration = GoTime.duration(String(m.8)) else { return nil }
        let parts = DateComponents(year: Int(m.1), month: Int(m.2), day: Int(m.3),
                                   hour: Int(m.4), minute: Int(m.5), second: Int(m.6))
        guard let date = Calendar(identifier: .gregorian).date(from: parts) else { return nil }
        nextID += 1
        // Query-Teile könnten Nutzdaten enthalten und werden abgeschnitten.
        let path = String(m.11.prefix { $0 != "?" })
        let method = String(m.10)
        let tokens = RequestEntry.isInference(method: method, path: path) ? takeUsage(duration: duration) : nil
        return RequestEntry(id: nextID, date: date, status: status, duration: duration,
                            clientIP: normalizedIP(String(m.9)), method: method, path: path, tokens: tokens)
    }

    /// Die Zugriffszeile nennt keinen Slot, folgt aber direkt auf dessen Ende. Eindeutig ist das nur,
    /// wenn genau eine Rechnung wartet, die auch in die Dauer der Anfrage passt.
    private mutating func takeUsage(duration: TimeInterval) -> TokenUsage? {
        defer { finished = [] }
        guard finished.count == 1, finished[0].time <= duration + 0.1 else { return nil }
        return finished[0].usage
    }

    private mutating func parseSlot(_ line: String) {
        guard let m = line.prefixMatch(of: /slot\s+\S+: id\s+(\d+) \| task (\d+) \|\s+/),
              let id = Int(m.1), let task = Int(m.2) else { return }
        let slot = Slot(id: id, task: task)
        let text = line[m.range.upperBound...]

        if text.hasPrefix("processing task") {
            // Reste einer Anfrage ohne Zugriffszeile nicht der nächsten zuschreiben.
            if activeSlots.isEmpty { finished = [] }
            activeSlots[slot] = Work()
        } else if text.hasPrefix("stop processing") {
            guard let work = activeSlots.removeValue(forKey: slot) else { return }
            var usage: TokenUsage?
            if let evaluated = work.evaluated, let output = work.output {
                usage = TokenUsage(input: work.input ?? evaluated, evaluated: evaluated, output: output,
                                   outputRate: work.outputTime > 0 ? Double(output) / work.outputTime : nil)
            }
            finished.append(Finished(usage: usage, time: work.evaluationTime + work.outputTime))
        } else if text.hasPrefix("new prompt"), let n = text.firstMatch(of: /task\.n_tokens = (\d+)/) {
            activeSlots[slot]?.input = Int(n.1)
        } else if let p = text.prefixMatch(of: /prompt processing, .*progress = ([\d.]+), .*\/ ([\d.]+) tokens per second/) {
            activeSlots[slot]?.phase = .prompt(fraction: Double(p.1), rate: Double(p.2))
        } else if text.hasPrefix("init sampler") {
            // Kommt, sobald der Prompt vollständig eingereiht ist.
            activeSlots[slot]?.phase = .output(tokens: nil, rate: nil)
        } else if let g = text.prefixMatch(of: /n_gen =\s+(\d+), tg =\s+([\d.]+) t\/s/) {
            activeSlots[slot]?.phase = .output(tokens: Int(g.1), rate: Double(g.2))
        } else if let t = text.prefixMatch(of: /(prompt eval|eval) time =\s+([\d.]+) ms \/\s+(\d+) tokens/),
                  let milliseconds = Double(t.2) {
            if t.1 == "eval" {
                activeSlots[slot]?.output = Int(t.3)
                activeSlots[slot]?.outputTime = milliseconds / 1000
            } else {
                activeSlots[slot]?.evaluated = Int(t.3)
                activeSlots[slot]?.evaluationTime = milliseconds / 1000
            }
        }
    }
}

/// Entfernt IPv6-Klammern und das Präfix IPv4-kompatibler Adressen.
func normalizedIP(_ text: String) -> String {
    var ip = text.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
    if ip.hasPrefix("::ffff:"), ip.contains(".") { ip.removeFirst(7) }
    return ip
}
