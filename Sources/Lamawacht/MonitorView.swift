import SwiftUI
import LamawachtCore

struct MonitorView: View {
    let isPopover: Bool
    @Environment(MonitorStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @State private var confirming: String?
    @State private var confirmingUpdate: String?

    var body: some View {
        VStack(spacing: 0) {
            header.padding(12)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if store.isReachable, !store.progress.isEmpty { runningRequests }
                    if let system = store.system { hardware(system) }
                    runningModels
                    if store.hasDetails {
                        connections
                        requests
                    } else {
                        Label(remoteHint, systemImage: "network").font(.caption).foregroundStyle(.secondary)
                    }
                    availableModels
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
            Divider()
            footer.padding(.horizontal, 12).padding(.vertical, 8)
        }
        .background(WindowVisibility { store.setVisible($0, window: $1) })
    }

    // MARK: Kopf und Fuß

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(Color(nsColor: store.status.color)).frame(width: 10, height: 10).padding(.top, 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(store.status.title).font(.headline)
                Text(store.host.url.absoluteString + (store.version.map { " · Version \($0)" } ?? ""))
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                if !store.hasDetails, store.status == .loaded, let last = store.lastActivity {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text("Zuletzt aktiv vor \(Format.duration(max(0, context.date.timeIntervalSince(last)).rounded()))")
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
    }

    private var footer: some View {
        HStack(spacing: 14) {
            if isPopover {
                Button("Im Fenster öffnen", systemImage: "macwindow") {
                    openWindow(id: "monitor")
                    NSApp.activate()
                }
            }
            Button("Einstellungen", systemImage: "gearshape") {
                openSettings()
                NSApp.activate()
            }
            Spacer()
            Button("Beenden", systemImage: "power") { NSApp.terminate(nil) }
        }
        .labelStyle(.iconOnly).buttonStyle(.borderless)
    }

    // MARK: Abschnitte

    private var remoteHint: String {
        switch store.remoteLink {
        case .off, .connected:
            "Entfernter Server: Für Verbindungen, Anfragen und Hardware auf dem Ollama-Mac die Freigabe von Lamawacht einschalten und hier den Code eintragen."
        case .connecting: "Verbindung zur Freigabe wird aufgebaut …"
        case .failed(let message): "Freigabe nicht verfügbar: \(message)"
        }
    }

    private var runningRequests: some View {
        Section(store.progress.count == 1 ? "Laufende Anfrage" : "Laufende Anfragen") {
            ForEach(store.progress) { ProgressRow(phase: $0.phase) }
        }
    }

    private func hardware(_ system: SystemMetrics) -> some View {
        Section("Hardware") {
            if let gpu = system.gpuUsage {
                Meter(title: "GPU", value: gpu, text: Format.percent(gpu))
            }
            if let used = system.ramUsed {
                Meter(title: "Speicher", value: Double(used) / Double(system.ramTotal),
                      text: "\(Format.memory(used)) von \(Format.memory(system.ramTotal))")
            }
            if let power = store.power {
                HStack {
                    Text("Leistung")
                    Spacer()
                    Text([power.gpuWatts.map { "GPU \(Format.watts($0))" }, power.chipWatts.map { "Chip \(Format.watts($0))" }]
                        .compactMap(\.self).joined(separator: " · "))
                        .foregroundStyle(.secondary).monospacedDigit()
                }
                .font(.callout)
            }
        }
    }

    private var runningModels: some View {
        Section("Geladene Modelle") {
            if store.runningModels.isEmpty { Placeholder(store.isReachable ? "Kein Modell geladen" : "Keine Verbindung zu Ollama") }
            ForEach(store.runningModels) { model in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(model.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if store.unloading.contains(model.name) {
                            ProgressView().controlSize(.small)
                        } else {
                            Button("Entladen", systemImage: "eject") { confirming = model.name }
                                .labelStyle(.iconOnly).buttonStyle(.borderless).help("Modell entladen")
                        }
                    }
                    Text([Format.bytes(model.size), "\(Format.percent(model.vramFraction)) im GPU-Speicher",
                          model.contextLength.map { "Kontext \($0.formatted())" }].compactMap(\.self).joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                    if let expires = model.expiresAt {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(Format.expiry(expires, now: context.date.addingTimeInterval(store.clockOffset)))
                                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    // Eigene Rückfrage statt Dialog: Ein Dialog würde das Popover schließen.
                    if confirming == model.name {
                        HStack {
                            Text("Wirklich entladen?").font(.callout)
                            Spacer()
                            Button("Abbrechen") { confirming = nil }
                            Button("Entladen", role: .destructive) {
                                confirming = nil
                                store.unload(model)
                            }
                        }
                        .controlSize(.small).padding(.top, 2)
                    }
                }
            }
            if let error = store.unloadError {
                Text("Entladen fehlgeschlagen: \(error)").font(.caption).foregroundStyle(.red)
            }
        }
    }

    private var connections: some View {
        Section("Aktive Verbindungen") {
            if let connections = store.connections {
                if connections.isEmpty { Placeholder("Keine Clients verbunden") }
                ForEach(Dictionary(grouping: connections, by: \.ip).sorted { $0.key < $1.key }, id: \.key) { ip, group in
                    HStack {
                        ClientLabel(ip: ip, extra: Set(group.compactMap(\.process)).sorted().joined(separator: ", "))
                        Spacer()
                        Text(group.count == 1 ? "1 Verbindung" : "\(group.count) Verbindungen").foregroundStyle(.secondary)
                    }
                    .font(.callout)
                }
            } else {
                Placeholder("Wird ermittelt …")
            }
        }
    }

    private var requests: some View {
        Section("Letzte Anfragen") {
            if !store.isLogReadable {
                Placeholder("Ollama-Log nicht lesbar")
            } else if store.visibleRequests.isEmpty {
                Placeholder("Noch keine Anfragen")
            }
            ForEach(store.visibleRequests.prefix(isPopover ? 6 : 100)) { entry in
                HStack(spacing: 8) {
                    Text(entry.date, format: .dateTime.hour().minute().second())
                        .foregroundStyle(.secondary)
                    Text("\(entry.status)").foregroundStyle(entry.status < 400 ? Color.green : .red)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(entry.method) \(entry.path)").lineLimit(1).truncationMode(.middle)
                        ClientLabel(ip: entry.clientIP, extra: "").foregroundStyle(.secondary)
                        if let tokens = entry.tokens {
                            Text(Format.tokens(tokens)).foregroundStyle(.secondary)
                                .help("\(tokens.cached.formatted()) Eingabe-Token kamen aus dem Cache, \(tokens.evaluated.formatted()) wurden neu berechnet")
                        }
                    }
                    Spacer(minLength: 4)
                    Text(Format.duration(entry.duration)).foregroundStyle(.secondary)
                }
                .font(.caption).monospacedDigit()
            }
        }
    }

    private var availableModels: some View {
        Section("Verfügbare Modelle (\(store.availableModels.count))") {
            ForEach(store.availableModels) { model in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(model.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text([model.details?.parameterSize, model.details?.quantizationLevel, Format.bytes(model.size)]
                            .compactMap(\.self).joined(separator: " · "))
                            .foregroundStyle(.secondary)
                        if store.pulls[model.name] == nil, store.updateStates[model.name] != .notCheckable {
                            Button("Aktualisieren", systemImage: "arrow.down.circle") { confirmingUpdate = model.name }
                                .labelStyle(.iconOnly).buttonStyle(.borderless).help("Modell aktualisieren")
                        }
                    }
                    if let state = store.updateStates[model.name] { UpdateLabel(state: state) }
                    if let progress = store.pulls[model.name] {
                        HStack {
                            ProgressView(value: progress.fraction)
                            if progress.fraction != nil {
                                Text("\(Format.bytes(progress.completed)) von \(Format.bytes(progress.total))")
                                    .foregroundStyle(.secondary).monospacedDigit()
                            }
                            Button("Abbrechen") { store.cancelUpdate(model) }.controlSize(.small)
                        }
                    }
                    if let error = store.pullErrors[model.name] {
                        Text("Aktualisierung fehlgeschlagen: \(error)").foregroundStyle(.red)
                    }
                    if confirmingUpdate == model.name {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Ollama lädt die aktuelle Fassung und ersetzt die vorhandene. Geänderte Teile können mehrere GB groß sein.")
                                .fixedSize(horizontal: false, vertical: true)
                            HStack {
                                Spacer()
                                Button("Abbrechen") { confirmingUpdate = nil }
                                Button("Aktualisieren") {
                                    confirmingUpdate = nil
                                    store.update(model)
                                }
                            }
                            .controlSize(.small)
                        }
                    }
                }
                .font(.caption)
            }
            if !store.availableModels.isEmpty {
                Button("Auf Updates prüfen") { store.checkForUpdates() }
                    .controlSize(.small).disabled(store.isCheckingUpdates)
                    .help("Fragt registry.ollama.ai ab und überträgt dabei nur die Modellnamen")
            }
        }
    }
}

// MARK: Bausteine

private struct Section<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            content
        }
    }
}

private struct Placeholder: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.callout).foregroundStyle(.tertiary) }
}

private struct Meter: View {
    let title: String
    let value: Double
    let text: String

    var body: some View {
        VStack(spacing: 3) {
            HStack {
                Text(title)
                Spacer()
                Text(text).foregroundStyle(.secondary).monospacedDigit()
            }
            .font(.callout)
            ProgressView(value: min(1, max(0, value)))
        }
    }
}

private struct UpdateLabel: View {
    let state: UpdateState

    var body: some View {
        switch state {
        case .checking: Text("Wird geprüft …").foregroundStyle(.secondary)
        case .current: Label("Aktuell", systemImage: "checkmark").foregroundStyle(.green)
        case .available: Label("Update verfügbar", systemImage: "arrow.down").foregroundStyle(.orange)
        case .notCheckable: Text("Nicht prüfbar (nicht in der Ollama-Registry)").foregroundStyle(.secondary)
        case .failed(let message): Text("Prüfung fehlgeschlagen: \(message)").foregroundStyle(.red)
        }
    }
}

private struct ProgressRow: View {
    let phase: RequestProgress.Phase

    var body: some View {
        VStack(spacing: 3) {
            HStack {
                Text(title)
                Spacer()
                Text(detail).foregroundStyle(.secondary).monospacedDigit()
            }
            .font(.callout)
            if case .prompt(let fraction?, _) = phase { ProgressView(value: min(1, max(0, fraction))) }
        }
    }

    private var title: String {
        switch phase {
        case .prompt: "Prompt wird verarbeitet"
        case .output: "Antwort wird erzeugt"
        }
    }

    private var detail: String {
        switch phase {
        case .prompt(let fraction, let rate): join(fraction.map(Format.percent), rate)
        case .output(let tokens, let rate): join(tokens.map { "\($0.formatted()) Token" }, rate)
        }
    }

    private func join(_ value: String?, _ rate: Double?) -> String {
        [value, rate.map(Format.rate)].compactMap(\.self).joined(separator: " · ")
    }
}

private struct ClientLabel: View {
    let ip: String
    let extra: String
    @Environment(MonitorStore.self) private var store

    var body: some View {
        let name = store.name(for: ip)
        Text([name, extra.isEmpty ? nil : extra, ip].compactMap(\.self).joined(separator: " · "))
            .lineLimit(1).truncationMode(.middle)
    }
}

/// Meldet, ob das umgebende Fenster wirklich zu sehen ist (auch verdeckt zählt als unsichtbar).
private struct WindowVisibility: NSViewRepresentable {
    let onChange: (Bool, ObjectIdentifier) -> Void

    func makeNSView(context: Context) -> TrackingView { TrackingView(onChange: onChange) }
    func updateNSView(_ view: TrackingView, context: Context) {}
    static func dismantleNSView(_ view: TrackingView, coordinator: ()) { view.report(false) }

    final class TrackingView: NSView {
        private let onChange: (Bool, ObjectIdentifier) -> Void

        init(onChange: @escaping (Bool, ObjectIdentifier) -> Void) {
            self.onChange = onChange
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            NotificationCenter.default.removeObserver(self)
            if let window {
                NotificationCenter.default.addObserver(self, selector: #selector(occlusionChanged),
                                                       name: NSWindow.didChangeOcclusionStateNotification, object: window)
            }
            occlusionChanged()
        }

        @objc private func occlusionChanged() {
            report(window?.occlusionState.contains(.visible) ?? false)
        }

        func report(_ visible: Bool) {
            // Nicht während eines laufenden View-Updates den Zustand ändern.
            let id = ObjectIdentifier(self)
            Task { onChange(visible, id) }
        }
    }
}
