import SwiftUI
import LamawachtCore

/// Appears on first launch and shows which tools are available.
struct SetupView: View {
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Welcome to Lamawacht").font(.title2.weight(.semibold))
            Text("The app uses these tools when Ollama runs on this Mac. They are not needed for a remote server.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ToolCheckList()
            HStack {
                SettingsLink { Text("Configure Server…") }
                Spacer()
                Button("Done") { dismissWindow(id: "setup") }.keyboardShortcut(.defaultAction)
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
                        .accessibilityLabel(tool.isAvailable ? "Available" : "Missing")
                    VStack(alignment: .leading, spacing: 3) {
                        Text(tool.name).fontWeight(.medium)
                        Text(tool.purpose).font(.caption).foregroundStyle(.secondary)
                        if !tool.isAvailable {
                            Text(tool.hint).font(.caption).fixedSize(horizontal: false, vertical: true)
                            if let command = tool.command {
                                HStack {
                                    Text(command).font(.caption.monospaced()).textSelection(.enabled)
                                    Button("Copy Command", systemImage: "doc.on.doc") {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(command, forType: .string)
                                    }
                                    .buttonStyle(.icon).help("Copy Command")
                                }
                            }
                        }
                    }
                }
            }
            Button("Check Again") { store.checkTools() }.controlSize(.small)
        }
    }
}
