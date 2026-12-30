import Foundation

/// Metadaten einer abgeschlossenen Anfrage. Inhalte kommen hier bewusst nicht vor.
public struct RequestEntry: Sendable, Equatable, Identifiable {
    public let id: Int
    public let date: Date
    public let status: Int
    public let duration: TimeInterval
    public let clientIP: String
    public let method: String
    public let path: String

    /// Reine Statusabfragen, wie sie auch dieser Monitor selbst erzeugt.
    public var isStatusPoll: Bool {
        method == "HEAD" || (method == "GET" && ["/", "/api/ps", "/api/version", "/api/tags"].contains(path))
    }
}

/// Liest aus dem Ollama-Log nur zwei Zeilenarten: GIN-Zugriffszeilen und die
/// Start-/Stopp-Marker der Rechen-Slots. Alles andere wird sofort verworfen.
public struct LogParser: Sendable {
    private struct Slot: Hashable {
        let id: Int
        let task: Int
    }

    private var partial = Data()
    private var nextID = 0
    private var activeSlots: Set<Slot> = []

    public var isGenerating: Bool { !activeSlots.isEmpty }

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
        activeSlots = []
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
        return RequestEntry(id: nextID, date: date, status: status, duration: duration,
                            clientIP: normalizedIP(String(m.9)), method: String(m.10), path: path)
    }

    private mutating func parseSlot(_ line: String) {
        guard let m = line.prefixMatch(of: /slot\s+(launch_slot_|release): id\s+(\d+) \| task (\d+) \| (processing task|stop processing)/),
              let id = Int(m.2), let task = Int(m.3) else { return }
        let slot = Slot(id: id, task: task)
        if m.4 == "processing task" { activeSlots.insert(slot) } else { activeSlots.remove(slot) }
    }
}

/// Entfernt IPv6-Klammern und das Präfix IPv4-kompatibler Adressen.
func normalizedIP(_ text: String) -> String {
    var ip = text.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
    if ip.hasPrefix("::ffff:"), ip.contains(".") { ip.removeFirst(7) }
    return ip
}
