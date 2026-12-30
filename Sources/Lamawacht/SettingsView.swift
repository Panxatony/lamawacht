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
                    TextField("Adresse", text: $address, prompt: Text(OllamaHost.defaultAddress)).onSubmit(applyAddress)
                    Button("Übernehmen", action: applyAddress)
                }
                search
                if isAddressInvalid {
                    Text("Ungültige Adresse. Beispiel: http://192.0.2.10:11434").font(.caption).foregroundStyle(.red)
                }
                Text(store.isLocal ? "Lokaler Server: alle Anzeigen verfügbar."
                                   : "Entfernter Server: ohne Freigabe-Code nur Daten der Ollama-API.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if store.isLocal { ownShare } else { remoteShare }
            SwiftUI.Section("Anzeige") {
                Toggle("Statusabfragen in der Anfrageliste ausblenden", isOn: $store.hidesStatusPolls)
                Toggle("Bei der Anmeldung starten", isOn: Binding(get: { startsAtLogin }, set: setLogin))
                if let loginMessage { Text(loginMessage).font(.caption).foregroundStyle(.secondary) }
            }
            SwiftUI.Section("Bekannte Clients") {
                ForEach($store.clientNames) { $client in
                    HStack {
                        TextField("IP", text: $client.ip, prompt: Text("IP-Adresse")).labelsHidden()
                        TextField("Name", text: $client.name, prompt: Text("Name")).labelsHidden()
                        Button("Entfernen", systemImage: "minus.circle") {
                            store.clientNames.removeAll { $0.id == client.id }
                        }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                    }
                }
                Button("Client hinzufügen", systemImage: "plus") {
                    store.clientNames.append(ClientName(ip: "", name: ""))
                }
            }
            SwiftUI.Section("Hilfsmittel auf diesem Mac") { ToolCheckList() }
            SwiftUI.Section { LabeledContent("Lamawacht", value: Self.version) }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 600)
        .onAppear {
            address = store.host.url.absoluteString
            remoteCode = store.remoteCode?.formatted ?? ""
            refreshLogin()
        }
    }

    /// Aus der Info.plist, zum Beispiel „Version 1.1 (2)“.
    private static let version: String = {
        let info = Bundle.main.infoDictionary
        guard let version = info?["CFBundleShortVersionString"] as? String,
              let build = info?["CFBundleVersion"] as? String else { return "Entwicklungsversion" }
        return "Version \(version) (\(build))"
    }()

    private func applyAddress() {
        isAddressInvalid = !store.setHost(address)
        guard !isAddressInvalid else { return }
        address = store.host.url.absoluteString
        remoteCode = store.remoteCode?.formatted ?? ""
        isCodeInvalid = false
    }

    // MARK: Suche

    @ViewBuilder private var search: some View {
        HStack {
            Text("Anderer Mac im selben Netz")
            Spacer()
            if isSearching { ProgressView().controlSize(.small) }
            Button(isSearching ? "Suche beenden" : "Suchen") { isSearching.toggle() }
        }
        .task(id: isSearching) { if isSearching { await runSearch() } }
        ForEach(found) { server in
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(server.name)
                    Text(server.address).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Auswählen") { select(server) }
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
                searchMessage = "Noch nichts gefunden. Auf dem anderen Mac muss die Freigabe eingeschaltet sein. In einem anderen Netz findet ihn die Suche nicht, dann die Adresse oben eintragen."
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

    // MARK: Freigabe

    private var ownShare: some View {
        @Bindable var store = store
        return SwiftUI.Section("Freigabe für andere Macs") {
            Toggle("Messdaten dieses Macs freigeben", isOn: $store.isSharing)
            if store.isSharing {
                LabeledContent("Code") {
                    HStack {
                        Text(store.shareCode.formatted).font(.body.monospaced()).textSelection(.enabled)
                        Button("Code kopieren", systemImage: "doc.on.doc") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(store.shareCode.formatted, forType: .string)
                        }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).help("Code kopieren")
                    }
                }
                HStack {
                    Text(shareStatus).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Neuer Code …") { confirmsNewCode = true }.controlSize(.small)
                }
                .confirmationDialog("Neuen Code erzeugen?", isPresented: $confirmsNewCode) {
                    Button("Neuer Code") { store.renewShareCode() }
                } message: {
                    Text("Verbundene Macs werden getrennt und brauchen den neuen Code.")
                }
            }
            Text("Verschlüsselt und nur lesend. Wer den Code kennt, sieht Anfragen mit IP-Adressen, Verbindungen und Hardwarewerte, nie Prompts oder Antworten.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var remoteShare: some View {
        SwiftUI.Section("Freigabe des Ollama-Macs") {
            HStack {
                TextField("Code", text: $remoteCode, prompt: Text("XXXX-XXXX-XXXX-XXXX-XXXX")).onSubmit(applyCode)
                    .focused($isCodeFocused)
                Button("Übernehmen", action: applyCode)
            }
            if isCodeInvalid {
                Text("Der Code hat 20 Zeichen, zum Beispiel ABCD-1234-…").font(.caption).foregroundStyle(.red)
            }
            Text(linkStatus).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var shareStatus: String {
        guard let status = store.shareStatus else { return "Aus" }
        return switch status.phase {
        case .starting: "Wird gestartet …"
        case .running(let port): "Aktiv auf Port \(String(port)), \(status.clients == 1 ? "1 Mac" : "\(status.clients) Macs") verbunden"
        case .failed(let message): "Fehler: \(message)"
        }
    }

    private var linkStatus: String {
        switch store.remoteLink {
        case .off: "Den Code zeigt Lamawacht auf dem Ollama-Mac unter Einstellungen → Freigabe für andere Macs."
        case .connecting: "Verbindung wird aufgebaut …"
        case .connected: "Verbunden"
        case .failed(let message): "Nicht verbunden: \(message)"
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
            loginMessage = "Nicht möglich: \(error.localizedDescription)"
        }
    }

    private func refreshLogin() {
        let status = SMAppService.mainApp.status
        startsAtLogin = status == .enabled || status == .requiresApproval
        loginMessage = status == .requiresApproval ? "Bitte in den Systemeinstellungen unter „Anmeldeobjekte“ erlauben." : nil
    }
}
