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

    // MARK: Header and footer

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: store.status.symbolName)
                .foregroundStyle(Color(nsColor: store.status.color))
                .frame(width: 18).padding(.top, 2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(store.status.title).font(.headline)
                Text(verbatim: [store.host.url.absoluteString, store.version.map { String(localized: "Version \($0)") }].compactMap(\.self).joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                if !store.hasDetails, store.status == .loaded, let last = store.lastActivity {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text("Last active \(Format.duration(max(0, context.date.timeIntervalSince(last)).rounded())) ago")
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
    }

    private var footer: some View {
        HStack(spacing: 6) {
            if isPopover {
                Button("Open in Window", systemImage: "macwindow") {
                    openWindow(id: "monitor")
                    NSApp.activate()
                }
                .help("Open in Window")
            }
            Button("Settings", systemImage: "gearshape") {
                openSettings()
                NSApp.activate()
            }
            .help("Settings")
            Spacer()
            Button("Quit Lamawacht", systemImage: "power") { NSApp.terminate(nil) }
                .help("Quit Lamawacht")
        }
        .buttonStyle(.icon)
    }

    // MARK: Sections

    private var remoteHint: String {
        switch store.remoteLink {
        case .off, .connected:
            String(localized: "Remote server: to see connections, requests and hardware, turn on sharing in Lamawacht on the Ollama Mac and enter the code in the settings here.")
        case .connecting: String(localized: "Connecting to the share…")
        case .failed(let message): String(localized: "Share not available: \(message)")
        }
    }

    private var runningRequests: some View {
        Section(store.progress.count == 1 ? "Current Request" : "Current Requests") {
            ForEach(store.progress) { ProgressRow(phase: $0.phase) }
        }
    }

    private func hardware(_ system: SystemMetrics) -> some View {
        Section("Hardware") {
            if let gpu = system.gpuUsage {
                Meter(title: "GPU", value: gpu, text: Format.percent(gpu))
            }
            if let used = system.ramUsed {
                Meter(title: "Memory", value: Double(used) / Double(system.ramTotal),
                      text: String(localized: "\(Format.memory(used)) of \(Format.memory(system.ramTotal))"))
            }
            if let power = store.power {
                HStack {
                    Text("Power")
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
        Section("Loaded Models") {
            if store.runningModels.isEmpty { Placeholder(store.isReachable ? "No model loaded" : "No connection to Ollama") }
            ForEach(store.runningModels) { model in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(model.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if store.unloading.contains(model.name) {
                            ProgressView().controlSize(.small)
                        } else {
                            Button("Unload", systemImage: "eject") { confirming = model.name }
                                .buttonStyle(.icon).help("Unload model")
                        }
                    }
                    Text([Format.bytes(model.size), String(localized: "\(Format.percent(model.vramFraction)) in GPU memory"),
                          model.contextLength.map { String(localized: "Context \($0.formatted())") }].compactMap(\.self).joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                    if let expires = model.expiresAt {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(Format.expiry(expires, now: context.date.addingTimeInterval(store.clockOffset)))
                                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    // Inline confirmation instead of a dialog: a dialog would close the popover.
                    if confirming == model.name {
                        HStack {
                            Text("Unload this model?").font(.callout)
                            Spacer()
                            Button("Cancel") { confirming = nil }
                            Button("Unload") {
                                confirming = nil
                                store.unload(model)
                            }
                        }
                        .controlSize(.small).padding(.top, 2)
                    }
                }
            }
            if let error = store.unloadError {
                ErrorLabel("Unloading failed: \(error)").font(.caption)
            }
        }
    }

    private var connections: some View {
        Section("Active Connections") {
            if let connections = store.connections {
                if connections.isEmpty { Placeholder("No clients connected") }
                ForEach(Dictionary(grouping: connections, by: \.ip).sorted { $0.key < $1.key }, id: \.key) { ip, group in
                    HStack {
                        ClientLabel(ip: ip, extra: Set(group.compactMap(\.process)).sorted().joined(separator: ", "))
                        Spacer()
                        Text(group.count == 1 ? "1 connection" : "\(group.count.formatted()) connections").foregroundStyle(.secondary)
                    }
                    .font(.callout)
                }
            } else {
                Placeholder("Checking…")
            }
        }
    }

    private var requests: some View {
        Section("Recent Requests") {
            if !store.isLogReadable {
                Placeholder("Ollama log not readable")
            } else if store.visibleRequests.isEmpty {
                Placeholder("No requests yet")
            }
            ForEach(store.visibleRequests.prefix(isPopover ? 6 : 100)) { entry in
                HStack(spacing: 8) {
                    Text(entry.date, format: .dateTime.hour().minute().second())
                        .foregroundStyle(.secondary)
                    Text(verbatim: "\(entry.status)").fontWeight(entry.status < 400 ? .regular : .bold)
                        .foregroundStyle(entry.status < 400 ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: "\(entry.method) \(entry.path)").lineLimit(1).truncationMode(.middle)
                        ClientLabel(ip: entry.clientIP, extra: "").foregroundStyle(.secondary)
                        if let tokens = entry.tokens {
                            Text(Format.tokens(tokens)).foregroundStyle(.secondary)
                                .help("\(tokens.cached.formatted()) input tokens came from the cache, \(tokens.evaluated.formatted()) were computed")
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
        Section("Available Models (\(store.availableModels.count.formatted()))") {
            ForEach(store.availableModels) { model in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(model.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text([model.details?.parameterSize, model.details?.quantizationLevel, Format.bytes(model.size)]
                            .compactMap(\.self).joined(separator: " · "))
                            .foregroundStyle(.secondary)
                        if store.pulls[model.name] == nil, store.updateStates[model.name] != .notCheckable {
                            Button("Update", systemImage: "arrow.down.circle") { confirmingUpdate = model.name }
                                .buttonStyle(.icon).help("Update model")
                        }
                    }
                    if let state = store.updateStates[model.name] { UpdateLabel(state: state) }
                    if let progress = store.pulls[model.name] {
                        HStack {
                            ProgressView(value: progress.fraction)
                            if progress.fraction != nil {
                                Text("\(Format.bytes(progress.completed)) of \(Format.bytes(progress.total))")
                                    .foregroundStyle(.secondary).monospacedDigit()
                            }
                            Button("Cancel") { store.cancelUpdate(model) }.controlSize(.small)
                        }
                    }
                    if let error = store.pullErrors[model.name] {
                        ErrorLabel("Update failed: \(error)")
                    }
                    if confirmingUpdate == model.name {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Ollama downloads the current version and replaces the existing one. Changed parts can be several GB in size.")
                                .fixedSize(horizontal: false, vertical: true)
                            HStack {
                                Spacer()
                                Button("Cancel") { confirmingUpdate = nil }
                                Button("Update") {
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
                Button("Check for Updates") { store.checkForUpdates() }
                    .controlSize(.small).disabled(store.isCheckingUpdates)
                    .help("Queries registry.ollama.ai and transmits only the model names")
            }
        }
    }
}

// MARK: Components

/// Borderless icon button with a hit target above the 20 pt minimum Apple gives for macOS.
struct IconButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role, action: configuration.trigger) {
            configuration.label.labelStyle(.iconOnly).frame(minWidth: 24, minHeight: 24).contentShape(.rect)
        }
        .buttonStyle(.borderless)
    }
}

extension PrimitiveButtonStyle where Self == IconButtonStyle {
    static var icon: IconButtonStyle { IconButtonStyle() }
}

/// The icon carries the colour; red text at this size would not have enough contrast.
struct ErrorLabel: View {
    private let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        Label { Text(text) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red) }
    }
}

private struct Section<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content

    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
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
    let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }
    var body: some View { Text(text).font(.callout).foregroundStyle(.secondary) }
}

private struct Meter: View {
    let title: LocalizedStringKey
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
        case .checking: Text("Checking for update…").foregroundStyle(.secondary)
        case .current: Label("Up to date", systemImage: "checkmark").foregroundStyle(.secondary)
        case .available: Label { Text("Update available").fontWeight(.medium) } icon: {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(.orange)
            }
        case .notCheckable: Text("Cannot be checked (not in the Ollama registry)").foregroundStyle(.secondary)
        case .failed(let message): ErrorLabel("Check failed: \(message)")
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
        case .prompt: String(localized: "Processing prompt")
        case .output: String(localized: "Generating response")
        }
    }

    private var detail: String {
        switch phase {
        case .prompt(let fraction, let rate): join(fraction.map(Format.percent), rate)
        case .output(let tokens, let rate): join(tokens.map { String(localized: "\($0.formatted()) tokens") }, rate)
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

/// Reports whether the enclosing window can really be seen (fully covered counts as invisible).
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
            // Do not change state during a running view update.
            let id = ObjectIdentifier(self)
            Task { onChange(visible, id) }
        }
    }
}
