import SwiftUI
import LamawachtCore

/// Erscheint beim ersten Start und zeigt, welche Hilfsmittel vorhanden sind.
struct SetupView: View {
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Willkommen bei Lamawacht").font(.title2.weight(.semibold))
            Text("Diese Hilfsmittel nutzt die App, wenn Ollama auf diesem Mac läuft. Für einen entfernten Server werden sie nicht gebraucht.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ToolCheckList()
            HStack {
                SettingsLink { Text("Server einstellen …") }
                Spacer()
                Button("Fertig") { dismissWindow(id: "setup") }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear {
            UserDefaults.standard.set(true, forKey: "didFinishSetup")
            NSApp.activate()
        }
    }
}

struct ToolCheckList: View {
    @Environment(MonitorStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(store.toolChecks) { tool in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: tool.isAvailable ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(tool.isAvailable ? .green : .orange)
                        .accessibilityLabel(tool.isAvailable ? "Vorhanden" : "Fehlt")
                    VStack(alignment: .leading, spacing: 3) {
                        Text(tool.name).fontWeight(.medium)
                        Text(tool.purpose).font(.caption).foregroundStyle(.secondary)
                        if !tool.isAvailable {
                            Text(tool.hint).font(.caption).fixedSize(horizontal: false, vertical: true)
                            if let command = tool.command {
                                HStack {
                                    Text(command).font(.caption.monospaced()).textSelection(.enabled)
                                    Button("Befehl kopieren", systemImage: "doc.on.doc") {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(command, forType: .string)
                                    }
                                    .labelStyle(.iconOnly).buttonStyle(.borderless).help("Befehl kopieren")
                                }
                            }
                        }
                    }
                }
            }
            Button("Erneut prüfen") { store.checkTools() }.controlSize(.small)
        }
    }
}
