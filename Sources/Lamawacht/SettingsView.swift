import ServiceManagement
import SwiftUI
import LamawachtCore

struct SettingsView: View {
    @Environment(MonitorStore.self) private var store
    @State private var address = ""
    @State private var isAddressInvalid = false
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
                if isAddressInvalid {
                    Text("Ungültige Adresse. Beispiel: http://192.0.2.10:11434").font(.caption).foregroundStyle(.red)
                }
                Text(store.isLocal ? "Lokaler Server: alle Anzeigen verfügbar."
                                   : "Entfernter Server: nur Daten der Ollama-API.")
                    .font(.caption).foregroundStyle(.secondary)
            }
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
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 600)
        .onAppear {
            address = store.host.url.absoluteString
            refreshLogin()
        }
    }

    private func applyAddress() {
        isAddressInvalid = !store.setHost(address)
        if !isAddressInvalid { address = store.host.url.absoluteString }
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
