import SwiftUI
import LamawachtCore

@main
struct LamawachtApp: App {
    @State private var store = MonitorStore()
    private let isFirstLaunch = !UserDefaults.standard.bool(forKey: "didFinishSetup")

    var body: some Scene {
        MenuBarExtra {
            MonitorView(isPopover: true)
                .frame(width: 380, height: 600)
                .environment(store)
        } label: {
            Image(nsImage: StatusIcon.image(for: store.status, dimmed: store.pulseDimmed))
                .accessibilityLabel("Ollama: \(store.status.title)")
        }
        .menuBarExtraStyle(.window)

        Window("Lamawacht", id: "monitor") {
            MonitorView(isPopover: false)
                .frame(minWidth: 380, minHeight: 400)
                .environment(store)
        }
        .defaultSize(width: 420, height: 680)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        Window("Setup", id: "setup") {
            SetupView().environment(store)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(isFirstLaunch ? .presented : .suppressed)
        .restorationBehavior(.disabled)

        Settings {
            SettingsView().environment(store)
        }
    }
}

/// Coloured menu bar icons. macOS would tint a template image. Every status also has its own
/// shape, because colour alone would not be distinguishable for everyone.
@MainActor
enum StatusIcon {
    private static var cache: [String: NSImage] = [:]

    static func image(for status: ServerStatus, dimmed: Bool) -> NSImage {
        let key = "\(status)-\(dimmed)"
        if let image = cache[key] { return image }
        let color = dimmed ? status.color.withAlphaComponent(0.35) : status.color
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
            .applying(.init(paletteColors: [color]))
        let image = NSImage(systemSymbolName: status.symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) ?? NSImage()
        image.isTemplate = false
        cache[key] = image
        return image
    }
}
