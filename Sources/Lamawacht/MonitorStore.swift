import AppKit
import Observation
import LamawachtCore

enum ServerStatus: Equatable {
    case unreachable, idle, loaded, generating

    var title: String {
        switch self {
        case .unreachable: String(localized: "Not Reachable")
        case .idle: String(localized: "Ready, No Model Loaded")
        case .loaded: String(localized: "Model Loaded")
        case .generating: String(localized: "Generating")
        }
    }

    var symbolName: String {
        switch self {
        case .unreachable: "network.slash"
        case .idle: "cpu"
        case .loaded: "cpu.fill"
        case .generating: "bolt.fill"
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

/// User-defined name for a client IP.
struct ClientName: Codable, Equatable, Identifiable {
    var id = UUID()
    var ip: String
    var name: String
}

/// Connection to the share of another Lamawacht instance.
enum RemoteLink: Equatable {
    case off, connecting, connected
    case failed(String)
}

/// Holds the UI state and controls all polling.
///
/// While nothing is visible, only an infrequent `/api/ps` poll and the log follower run.
/// Every API call writes a line to the Ollama log, hence the longer interval.
@MainActor @Observable
final class MonitorStore {
    private static let visibleInterval = Duration.milliseconds(1500)
    private static let hiddenInterval = Duration.seconds(5)
    private static let maxRequests = 200
    private static let maxPolls = 50
    private static let maxSharedRequests = 100
    private static let maxSharedPolls = 20

    // MARK: Settings

    private(set) var host: OllamaHost
    var clientNames: [ClientName] {
        didSet { defaults.set(try? JSONEncoder().encode(clientNames), forKey: "clientNames") }
    }
    var hidesStatusPolls: Bool {
        didSet { defaults.set(hidesStatusPolls, forKey: "hidesStatusPolls") }
    }

    /// Passes measurements of this Mac on to other Lamawacht instances. Off by default.
    var isSharing: Bool {
        didSet {
            guard isSharing != oldValue else { return }
            defaults.set(isSharing, forKey: "isSharing")
            updateSharing()
        }
    }
    /// Code of our own share.
    private(set) var shareCode: ShareCode
    /// Codes of other shares, by host.
    private var remoteCodes: [String: String] {
        didSet { defaults.set(remoteCodes, forKey: "remoteCodes") }
    }

    // MARK: State

    private(set) var shareStatus: ShareStatus?
    private(set) var remoteLink = RemoteLink.off

    private(set) var isReachable = false
    private(set) var version: String?
    private(set) var runningModels: [RunningModel] = []
    private(set) var availableModels: [AvailableModel] = []
    /// `nil` if lsof is not usable.
    private(set) var connections: [ClientConnection]?
    private(set) var requests: [RequestEntry] = []
    /// Running requests from the log, local or received through a share.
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
    /// Server time minus local time.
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

    /// Whether log, connections and hardware are known: locally or through a share.
    var hasDetails: Bool { isLocal || remoteLink == .connected }

    var remoteCode: ShareCode? { remoteCodes[host.host].flatMap { ShareCode($0) } }

    var visibleRequests: [RequestEntry] {
        hidesStatusPolls ? requests.filter { !$0.isStatusPoll } : requests
    }

    // MARK: Internals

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

    /// Applies a new address. `false` if it is invalid.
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
        return isLocal ? String(localized: "This Mac") : String(localized: "Ollama Mac")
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

    // MARK: Sharing

    /// Disconnects all connected Macs; they need the new code afterwards.
    func renewShareCode() {
        shareCode = .random()
        defaults.set(shareCode.formatted, forKey: "shareCode")
        stopSharing()
        updateSharing()
    }

    /// Stores the code for the configured host; empty removes it. `false` if it is invalid.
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

    /// Shares only what this Mac measures itself, never data of a remote server.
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

    /// Keeps the connection to the Ollama Mac's share alive and re-establishes it when needed.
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

    // MARK: Model updates

    var isCheckingUpdates: Bool { updateStates.values.contains(.checking) }

    /// Compares all models with the Ollama registry. Runs only on demand.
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
            // Cancelled: cancelUpdate or setHost has already cleaned up.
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

    // MARK: Polling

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
            // After a failure, retry sooner to confirm it.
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
                // The header only has a resolution of one second; small differences are noise.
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

    /// Version and model list rarely change; every 30 s is enough.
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
            // Apply even when cancelled: the tailer does not deliver these bytes again.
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
                    try? await Task.sleep(for: .seconds(1))
                }
            }
        } else if !shouldPulse, let task = pulseTask {
            task.cancel()
            pulseTask = nil
            pulseDimmed = false
        }
    }

    /// Writes only real changes so that SwiftUI does not redraw needlessly.
    private func assign<T: Equatable>(_ path: ReferenceWritableKeyPath<MonitorStore, T>, _ value: T) {
        if self[keyPath: path] != value { self[keyPath: path] = value }
    }
}
