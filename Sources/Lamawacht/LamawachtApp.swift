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

        Window("Einrichtung", id: "setup") {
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

/// Farbige Symbole für die Menüleiste. Als Template-Bild würde macOS sie einfärben.
@MainActor
enum StatusIcon {
    private static var cache: [String: NSImage] = [:]

    static func image(for status: ServerStatus, dimmed: Bool) -> NSImage {
        let key = "\(status)-\(dimmed)"
        if let image = cache[key] { return image }
        let color = dimmed ? status.color.withAlphaComponent(0.35) : status.color
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
            .applying(.init(paletteColors: [color]))
        let image = NSImage(systemSymbolName: "cpu.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(config) ?? NSImage()
        image.isTemplate = false
        cache[key] = image
        return image
    }
}
