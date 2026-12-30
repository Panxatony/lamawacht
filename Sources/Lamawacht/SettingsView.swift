import ServiceManagement
import SwiftUI
import LamawachtCore

struct SettingsView: View {
    @Environment(MonitorStore.self) private var store
    @State private var address = ""
    @State private var isAddressInvalid = false
    @State private var remoteCode = ""
    @State private var isCodeInvalid = false
    @State private var confirmsNewCode = false
    @State private var isSearching = false
    @State private var found: [DiscoveredServer] = []
    @State private var searchMessage: String?
    @FocusState private var isCodeFocused: Bool
    @State private var startsAtLogin = false
    @State private var loginMessage: String?

    var body: some View {
        @Bindable var store = store
        Form {
            SwiftUI.Section("Server") {
                HStack {
                    TextField("Address", text: $address, prompt: Text(OllamaHost.defaultAddress)).onSubmit(applyAddress)
                    Button("Apply", action: applyAddress)
                }
                search
                if isAddressInvalid {
                    ErrorLabel("Enter an address such as \("http://192.0.2.10:11434")").font(.caption)
                }
                Text(store.isLocal ? "Local server: everything is available."
                                   : "Remote server: without a sharing code, only data from the Ollama API.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if store.isLocal { ownShare } else { remoteShare }
            SwiftUI.Section("General") {
                Toggle("Hide status polls in the request list", isOn: $store.hidesStatusPolls)
                Toggle("Launch at login", isOn: Binding(get: { startsAtLogin }, set: setLogin))
                if let loginMessage { Text(loginMessage).font(.caption).foregroundStyle(.secondary) }
            }
            SwiftUI.Section("Known Clients") {
                ForEach($store.clientNames) { $client in
                    HStack {
                        TextField("IP", text: $client.ip, prompt: Text("IP address")).labelsHidden()
                        TextField("Name", text: $client.name, prompt: Text("Name")).labelsHidden()
                        Button("Remove", systemImage: "minus.circle") {
                            store.clientNames.removeAll { $0.id == client.id }
                        }
                        .buttonStyle(.icon).help("Remove")
                    }
                }
                Button("Add Client", systemImage: "plus") {
                    store.clientNames.append(ClientName(ip: "", name: ""))
                }
            }
            SwiftUI.Section("Tools on This Mac") { ToolCheckList() }
            SwiftUI.Section { LabeledContent { Text(Self.version) } label: { Text(verbatim: "Lamawacht") } }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 600)
        .onAppear {
            address = store.host.url.absoluteString
            remoteCode = store.remoteCode?.formatted ?? ""
            refreshLogin()
        }
    }

    /// From Info.plist, e.g. "Version 1.1 (2)".
    private static let version: String = {
        let info = Bundle.main.infoDictionary
        guard let version = info?["CFBundleShortVersionString"] as? String,
              let build = info?["CFBundleVersion"] as? String else { return String(localized: "Development version") }
        return String(localized: "Version \(version) (\(build))")
    }()

    private func applyAddress() {
        isAddressInvalid = !store.setHost(address)
        guard !isAddressInvalid else { return }
        address = store.host.url.absoluteString
        remoteCode = store.remoteCode?.formatted ?? ""
        isCodeInvalid = false
    }

    // MARK: Discovery

    @ViewBuilder private var search: some View {
        HStack {
            Text("Another Mac on the same network")
            Spacer()
            if isSearching { ProgressView().controlSize(.small) }
            Button(isSearching ? "Stop Searching" : "Search") { isSearching.toggle() }
        }
        .task(id: isSearching) { if isSearching { await runSearch() } }
        ForEach(found) { server in
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(server.name)
                    Text(server.address).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Select") { select(server) }
            }
        }
        if let searchMessage { Text(searchMessage).font(.caption).foregroundStyle(.secondary) }
    }

    private func runSearch() async {
        found = []
        searchMessage = nil
        let hint = Task {
            try await Task.sleep(for: .seconds(5))
            if found.isEmpty, searchMessage == nil {
                searchMessage = String(localized: "Nothing found yet. Sharing must be turned on on the other Mac. The search cannot find Macs on a different network; in that case, enter the address above.")
            }
        }
        for await event in ShareDiscovery.servers() {
            switch event {
            case .found(let servers):
                found = servers
                if !servers.isEmpty { searchMessage = nil }
            case .failed(let message): searchMessage = message
            }
        }
        hint.cancel()
    }

    private func select(_ server: DiscoveredServer) {
        address = server.address
        applyAddress()
        isSearching = false
        found = []
        searchMessage = nil
        if store.remoteCode == nil { isCodeFocused = true }
    }

    // MARK: Sharing

    private var ownShare: some View {
        @Bindable var store = store
        return SwiftUI.Section("Sharing with Other Macs") {
            Toggle("Share measurements of this Mac", isOn: $store.isSharing)
            if store.isSharing {
                LabeledContent("Code") {
                    HStack {
                        Text(store.shareCode.formatted).font(.body.monospaced()).textSelection(.enabled)
                        Button("Copy Code", systemImage: "doc.on.doc") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(store.shareCode.formatted, forType: .string)
                        }
                        .buttonStyle(.icon).help("Copy Code")
                    }
                }
                HStack {
                    Text(shareStatus).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("New Code…") { confirmsNewCode = true }.controlSize(.small)
                }
                .confirmationDialog("Generate a new code?", isPresented: $confirmsNewCode) {
                    Button("New Code") { store.renewShareCode() }
                } message: {
                    Text("Connected Macs are disconnected and need the new code.")
                }
            }
            Text("Encrypted and read-only. Anyone with the code sees requests with IP addresses, connections and hardware values, never prompts or responses.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var remoteShare: some View {
        SwiftUI.Section("Sharing by the Ollama Mac") {
            HStack {
                TextField("Code", text: $remoteCode, prompt: Text(verbatim: "XXXX-XXXX-XXXX-XXXX-XXXX")).onSubmit(applyCode)
                    .focused($isCodeFocused)
                Button("Apply", action: applyCode)
            }
            if isCodeInvalid {
                ErrorLabel("The code has 20 characters. Copy it from Lamawacht on the Ollama Mac.").font(.caption)
            }
            Text(linkStatus).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var shareStatus: String {
        guard let status = store.shareStatus else { return String(localized: "Off") }
        return switch status.phase {
        case .starting: String(localized: "Starting…")
        case .running(let port): String(localized: "Active on port \(String(port)), connected: \(status.clients == 1 ? String(localized: "1 Mac") : String(localized: "\(status.clients.formatted()) Macs"))")
        case .failed(let message): String(localized: "Sharing failed: \(message)")
        }
    }

    private var linkStatus: String {
        switch store.remoteLink {
        case .off: String(localized: "Lamawacht on the Ollama Mac shows the code under Settings → Sharing with Other Macs.")
        case .connecting: String(localized: "Connecting…")
        case .connected: String(localized: "Connected")
        case .failed(let message): String(localized: "Not connected: \(message)")
        }
    }

    private func applyCode() {
        isCodeInvalid = !store.setRemoteCode(remoteCode)
        if !isCodeInvalid { remoteCode = store.remoteCode?.formatted ?? "" }
    }

    private func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            refreshLogin()
        } catch {
            refreshLogin()
            loginMessage = String(localized: "Not possible: \(error.localizedDescription)")
        }
    }

    private func refreshLogin() {
        let status = SMAppService.mainApp.status
        startsAtLogin = status == .enabled || status == .requiresApproval
        loginMessage = status == .requiresApproval ? String(localized: "Allow it in System Settings under Login Items.") : nil
    }
}
