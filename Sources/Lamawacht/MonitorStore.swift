import AppKit
import Observation
import LamawachtCore

enum ServerStatus: Equatable {
    case unreachable, idle, loaded, generating

    var title: String {
        switch self {
        case .unreachable: "Nicht erreichbar"
        case .idle: "Bereit, kein Modell geladen"
        case .loaded: "Modell geladen"
        case .generating: "Generiert gerade"
        }
    }

    var color: NSColor {
        switch self {
        case .unreachable: .systemGray
        case .idle: .systemGreen
        case .loaded: .systemOrange
        case .generating: .systemRed
        }
    }
}

/// Frei vergebener Name für eine Client-IP.
struct ClientName: Codable, Equatable, Identifiable {
    var id = UUID()
    var ip: String
    var name: String
}

/// Verbindung zur Freigabe einer anderen Lamawacht-Instanz.
enum RemoteLink: Equatable {
    case off, connecting, connected
    case failed(String)
}

/// Hält den Zustand der Oberfläche und steuert alle Abfragen.
///
/// Ist nichts sichtbar, laufen nur eine seltene `/api/ps`-Abfrage und das Mitlesen des Logs.
/// Jede API-Abfrage erzeugt eine Zeile im Ollama-Log, daher der größere Abstand.
@MainActor @Observable
final class MonitorStore {
    private static let visibleInterval = Duration.milliseconds(1500)
    private static let hiddenInterval = Duration.seconds(5)
    private static let maxRequests = 200
    private static let maxPolls = 50
    private static let maxSharedRequests = 100
    private static let maxSharedPolls = 20

    // MARK: Einstellungen

    private(set) var host: OllamaHost
    var clientNames: [ClientName] {
        didSet { defaults.set(try? JSONEncoder().encode(clientNames), forKey: "clientNames") }
    }
    var hidesStatusPolls: Bool {
        didSet { defaults.set(hidesStatusPolls, forKey: "hidesStatusPolls") }
    }

    /// Gibt Messdaten dieses Macs an andere Lamawacht-Instanzen weiter. Standardmäßig aus.
    var isSharing: Bool {
        didSet {
            guard isSharing != oldValue else { return }
            defaults.set(isSharing, forKey: "isSharing")
            updateSharing()
        }
    }
    /// Code der eigenen Freigabe.
    private(set) var shareCode: ShareCode
    /// Codes fremder Freigaben je Host.
    private var remoteCodes: [String: String] {
        didSet { defaults.set(remoteCodes, forKey: "remoteCodes") }
    }

    // MARK: Zustand

    private(set) var shareStatus: ShareStatus?
    private(set) var remoteLink = RemoteLink.off

    private(set) var isReachable = false
    private(set) var version: String?
    private(set) var runningModels: [RunningModel] = []
    private(set) var availableModels: [AvailableModel] = []
    /// `nil`, wenn lsof nicht nutzbar ist.
    private(set) var connections: [ClientConnection]?
    private(set) var requests: [RequestEntry] = []
    /// Laufende Anfragen laut Log; nur lokal bekannt.
    private(set) var progress: [RequestProgress] = []
    private(set) var isLogReadable = false
    private(set) var system: SystemMetrics?
    private(set) var power: PowerMetrics?
    private(set) var lastActivity: Date?
    private(set) var unloading: Set<String> = []
    private(set) var unloadError: String?
    private(set) var updateStates: [String: UpdateState] = [:]
    private(set) var pulls: [String: PullProgress] = [:]
    private(set) var pullErrors: [String: String] = [:]
    private(set) var isLocal: Bool
    private(set) var toolChecks: [ToolCheck] = []
    /// Serverzeit minus lokale Zeit.
    private(set) var clockOffset: TimeInterval = 0
    private var logSaysGenerating = false
    private var apiSaysGenerating = false
    private(set) var pulseDimmed = false

    var status: ServerStatus {
        if !isReachable { .unreachable }
        else if logSaysGenerating || apiSaysGenerating { .generating }
        else if !runningModels.isEmpty { .loaded }
        else { .idle }
    }

    /// Ob Log, Verbindungen und Hardware bekannt sind: lokal oder über eine Freigabe.
    var hasDetails: Bool { isLocal || remoteLink == .connected }

    var remoteCode: ShareCode? { remoteCodes[host.host].flatMap { ShareCode($0) } }

    var visibleRequests: [RequestEntry] {
        hidesStatusPolls ? requests.filter { !$0.isStatusPoll } : requests
    }

    // MARK: Intern

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var client: OllamaClient
    @ObservationIgnored private var detector = ActivityDetector()
    @ObservationIgnored private var tailer = LogTailer()
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var pulseTask: Task<Void, Never>?
    @ObservationIgnored private var visibleWindows: Set<ObjectIdentifier> = []
    @ObservationIgnored private var server: ShareServer?
    @ObservationIgnored private var shareTask: Task<Void, Never>?
    @ObservationIgnored private let registry = RegistryClient()
    @ObservationIgnored private var updateCheck: Task<Void, Never>?
    @ObservationIgnored private var pullTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var emptyPolls = 0
    @ObservationIgnored private var lastDetails: ContinuousClock.Instant?

    init() {
        let address = defaults.string(forKey: "host") ?? OllamaHost.defaultAddress
        let host = OllamaHost(address) ?? OllamaHost(OllamaHost.defaultAddress)!
        self.host = host
        isLocal = host.isLocal
        client = OllamaClient(host: host)
        clientNames = defaults.data(forKey: "clientNames")
            .flatMap { try? JSONDecoder().decode([ClientName].self, from: $0) }
            ?? []
        hidesStatusPolls = defaults.object(forKey: "hidesStatusPolls") as? Bool ?? true
        isSharing = defaults.bool(forKey: "isSharing")
        remoteCodes = defaults.dictionary(forKey: "remoteCodes") as? [String: String] ?? [:]
        if let saved = defaults.string(forKey: "shareCode").flatMap({ ShareCode($0) }) {
            shareCode = saved
        } else {
            shareCode = .random()
            defaults.set(shareCode.formatted, forKey: "shareCode")
        }
        toolChecks = ToolCheck.run()
        restart()
        updateSharing()
    }

    func checkTools() {
        toolChecks = ToolCheck.run()
        restart()
    }

    /// Übernimmt eine neue Adresse. `false`, wenn sie ungültig ist.
    func setHost(_ text: String) -> Bool {
        guard let new = OllamaHost(text) else { return false }
        guard new != host else { return true }
        defaults.set(new.url.absoluteString, forKey: "host")
        updateCheck?.cancel()
        updateCheck = nil
        pullTasks.values.forEach { $0.cancel() }
        pullTasks = [:]
        updateStates = [:]
        pulls = [:]
        pullErrors = [:]
        client.invalidate()
        client = OllamaClient(host: new)
        host = new
        isReachable = false
        version = nil
        runningModels = []
        availableModels = []
        remoteLink = .off
        clearDetails()
        lastActivity = nil
        unloadError = nil
        apiSaysGenerating = false
        detector = ActivityDetector()
        tailer = LogTailer()
        lastDetails = nil
        failures = 0
        restart()
        updateSharing()
        return true
    }

    func setVisible(_ visible: Bool, window: ObjectIdentifier) {
        let before = visibleWindows.isEmpty
        if visible { visibleWindows.insert(window) } else { visibleWindows.remove(window) }
        if before != visibleWindows.isEmpty { restart() }
    }

    func name(for ip: String) -> String? {
        if let known = clientNames.first(where: { $0.ip == ip && !$0.name.isEmpty }) { return known.name }
        guard ip == "::1" || ip.hasPrefix("127.") else { return nil }
        return isLocal ? "Dieser Mac" : "Ollama-Mac"
    }

    func unload(_ model: RunningModel) {
        let client = client
        unloading.insert(model.name)
        unloadError = nil
        Task {
            do { try await client.unload(model: model.name) } catch {
                unloadError = "\(model.name): \(error.localizedDescription)"
            }
            unloading.remove(model.name)
            restart()
        }
    }

    // MARK: Freigabe

    /// Trennt alle verbundenen Macs; sie brauchen danach den neuen Code.
    func renewShareCode() {
        shareCode = .random()
        defaults.set(shareCode.formatted, forKey: "shareCode")
        stopSharing()
        updateSharing()
    }

    /// Speichert den Code für den eingestellten Host; leer entfernt ihn. `false`, wenn er ungültig ist.
    func setRemoteCode(_ text: String) -> Bool {
        if text.trimmingCharacters(in: .whitespaces).isEmpty {
            remoteCodes[host.host] = nil
        } else {
            guard let code = ShareCode(text) else { return false }
            remoteCodes[host.host] = code.formatted
        }
        remoteLink = .off
        clearDetails()
        restart()
        return true
    }

    /// Freigegeben wird nur, was dieser Mac selbst misst, nie Daten eines entfernten Servers.
    private func updateSharing() {
        guard isSharing, isLocal else { return stopSharing() }
        guard server == nil else { return }
        let server = ShareServer()
        self.server = server
        shareStatus = ShareStatus()
        let code = shareCode
        let ollamaPort = host.port
        shareTask = Task {
            await server.start(code: code, ollamaPort: ollamaPort)
            await publish()
            for await status in server.statusUpdates {
                guard !Task.isCancelled else { return }
                let detailsChanged = status.wantsDetails != (shareStatus?.wantsDetails ?? false)
                shareStatus = status
                if detailsChanged { restart() }
            }
        }
    }

    private func stopSharing() {
        guard let server else { return }
        self.server = nil
        shareTask?.cancel()
        shareTask = nil
        let hadDetails = shareStatus?.wantsDetails ?? false
        shareStatus = nil
        Task { await server.stop() }
        if hadDetails { restart() }
    }

    private func publish() async {
        guard let server else { return }
        await server.publish(ShareSnapshot(
            requests: requests.trimmed(requests: Self.maxSharedRequests, polls: Self.maxSharedPolls), progress: progress,
            isGenerating: logSaysGenerating, isLogReadable: isLogReadable,
            system: system, power: power, connections: connections))
    }

    /// Hält die Verbindung zur Freigabe des Ollama-Macs und baut sie bei Bedarf neu auf.
    private func followRemote(_ code: ShareCode, details: Bool) async {
        while !Task.isCancelled {
            if remoteLink == .off { remoteLink = .connecting }
            for await event in ShareClient.events(host: host.host, code: code, details: details) {
                guard !Task.isCancelled else { return }
                switch event {
                case .connected: break
                case .snapshot(let snapshot):
                    apply(snapshot)
                    assign(\.remoteLink, .connected)
                case .failed(let message):
                    assign(\.remoteLink, .failed(message))
                    clearDetails()
                }
                updatePulse()
            }
            try? await Task.sleep(for: details ? .seconds(3) : .seconds(10), tolerance: .seconds(1))
        }
    }

    private func apply(_ snapshot: ShareSnapshot) {
        if let requests = snapshot.requests { assign(\.requests, requests) }
        assign(\.progress, snapshot.progress)
        assign(\.logSaysGenerating, snapshot.isGenerating)
        assign(\.isLogReadable, snapshot.isLogReadable)
        assign(\.system, snapshot.system)
        assign(\.power, snapshot.power)
        assign(\.connections, snapshot.connections)
    }

    private func clearDetails() {
        requests = []
        progress = []
        connections = nil
        system = nil
        power = nil
        logSaysGenerating = false
        isLogReadable = false
    }

    // MARK: Modell-Updates

    var isCheckingUpdates: Bool { updateStates.values.contains(.checking) }

    /// Vergleicht alle Modelle mit der Ollama-Registry. Läuft nur auf Knopfdruck.
    func checkForUpdates() {
        updateCheck?.cancel()
        let models = availableModels
        updateStates = Dictionary(models.map { ($0.name, .checking) }, uniquingKeysWith: { a, _ in a })
        updateCheck = Task {
            for model in models {
                let state = await registry.check(model)
                guard !Task.isCancelled else { return }
                updateStates[model.name] = state
            }
        }
    }

    func update(_ model: AvailableModel) {
        let name = model.name
        guard pullTasks[name] == nil else { return }
        let client = client
        pulls[name] = PullProgress()
        pullErrors[name] = nil
        pullTasks[name] = Task {
            var failure: String?
            do {
                try await client.pull(model: name) { [weak self] progress in
                    await self?.report(progress, for: name)
                }
            } catch {
                failure = error.localizedDescription
            }
            // Abgebrochen: cancelUpdate oder setHost haben schon aufgeräumt.
            guard !Task.isCancelled else { return }
            pullTasks[name] = nil
            pulls[name] = nil
            pullErrors[name] = failure
            if failure == nil { updateStates[name] = .current }
            lastDetails = nil
            restart()
        }
    }

    func cancelUpdate(_ model: AvailableModel) {
        pullTasks.removeValue(forKey: model.name)?.cancel()
        pulls[model.name] = nil
    }

    private func report(_ progress: PullProgress, for name: String) {
        if pulls[name] != nil, !Task.isCancelled { pulls[name] = progress }
    }

    // MARK: Abfragen

    private func restart() {
        tasks.forEach { $0.cancel() }
        isLocal = host.isLocal
        let visible = !visibleWindows.isEmpty
        tasks = [Task { await pollAPI(visible: visible) }]
        if isLocal {
            tasks.append(Task { await followLog() })
            if visible || shareStatus?.wantsDetails == true {
                tasks.append(Task { await pollSystem() })
                if let macmon = Macmon.find() { tasks.append(Task { await followPower(macmon) }) }
            } else {
                power = nil
            }
        } else if let code = remoteCode {
            tasks.append(Task { await followRemote(code, details: visible) })
        }
    }

    private func pollAPI(visible: Bool) async {
        while !Task.isCancelled {
            await refreshModels()
            if visible, isReachable { await refreshDetails() }
            // Nach einem Fehlschlag schneller nachfassen, um ihn zu bestätigen.
            let retry = failures == 1
            try? await Task.sleep(for: visible || retry ? Self.visibleInterval : Self.hiddenInterval,
                                  tolerance: .milliseconds(visible ? 100 : 1000))
        }
    }

    private func refreshModels() async {
        do {
            let snapshot = try await client.runningModels()
            guard !Task.isCancelled else { return }
            failures = 0
            let now = Date.now
            assign(\.apiSaysGenerating, detector.update(models: snapshot.models, serverDate: snapshot.serverDate, now: now))
            assign(\.lastActivity, detector.lastActivity)
            assign(\.runningModels, snapshot.models)
            if let serverDate = snapshot.serverDate {
                // Der Header hat nur Sekundenauflösung; kleine Abweichungen sind Rauschen.
                let offset = serverDate.timeIntervalSince(now)
                assign(\.clockOffset, abs(offset) < 2 ? 0 : offset.rounded())
            }
            if !isReachable { lastDetails = nil }
            assign(\.isReachable, true)

            emptyPolls = snapshot.models.isEmpty ? emptyPolls + 1 : 0
            if isLocal, emptyPolls >= 2, logSaysGenerating {
                await tailer.resetActivity()
                logSaysGenerating = false
                progress = []
            }
        } catch {
            guard !Task.isCancelled else { return }
            failures += 1
            if failures >= 2 {
                assign(\.isReachable, false)
                assign(\.runningModels, [])
                assign(\.apiSaysGenerating, false)
            }
        }
        updatePulse()
    }

    /// Version und Modellliste ändern sich selten; alle 30 s genügt.
    private func refreshDetails() async {
        if let last = lastDetails, last.duration(to: .now) < .seconds(30) { return }
        let version = try? await client.version()
        let models = try? await client.availableModels()
        guard !Task.isCancelled else { return }
        if let version { assign(\.version, version) }
        if let models {
            assign(\.availableModels, models)
            lastDetails = .now
        }
    }

    private func followLog() async {
        while !Task.isCancelled {
            let update = await tailer.poll()
            // Auch bei Abbruch übernehmen: Diese Bytes liefert der Tailer kein zweites Mal.
            guard isLocal else { return }
            assign(\.isLogReadable, update != nil)
            assign(\.logSaysGenerating, update?.isGenerating ?? false)
            assign(\.progress, update?.progress ?? [])
            if let entries = update?.entries, !entries.isEmpty {
                requests = (entries.reversed() + requests).trimmed(requests: Self.maxRequests, polls: Self.maxPolls)
            }
            updatePulse()
            await publish()
            try? await Task.sleep(for: .seconds(1), tolerance: .milliseconds(200))
        }
    }

    private func pollSystem() async {
        let port = host.port
        while !Task.isCancelled {
            assign(\.system, SystemMetrics.read())
            let found = await ConnectionScanner.scan(port: port)
            guard !Task.isCancelled else { return }
            assign(\.connections, found)
            await publish()
            try? await Task.sleep(for: .seconds(2), tolerance: .milliseconds(200))
        }
    }

    private func followPower(_ executable: String) async {
        for await value in Macmon.metrics(executable: executable) {
            if Task.isCancelled { return }
            assign(\.power, value)
        }
    }

    private func updatePulse() {
        let shouldPulse = status == .generating && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if shouldPulse, pulseTask == nil {
            pulseTask = Task {
                while !Task.isCancelled {
                    pulseDimmed.toggle()
                    try? await Task.sleep(for: .milliseconds(600))
                }
            }
        } else if !shouldPulse, let task = pulseTask {
            task.cancel()
            pulseTask = nil
            pulseDimmed = false
        }
    }

    /// Schreibt nur echte Änderungen, damit SwiftUI nicht unnötig neu zeichnet.
    private func assign<T: Equatable>(_ path: ReferenceWritableKeyPath<MonitorStore, T>, _ value: T) {
        if self[keyPath: path] != value { self[keyPath: path] = value }
    }
}
