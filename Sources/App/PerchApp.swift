import AppKit
import SwiftUI

@main
struct PerchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // Perch bir accessory uygulamadır: pencere sunmaz, Dock'ta görünmez.
        // Tüm arayüz Shell'in yönettiği kenar panellerinde ve menü çubuğunda yaşar.
        Settings {
            PlaceholderSettingsView()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        installStatusItem()
        PerchLog.app.info("Perch başladı")
    }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(
            systemSymbolName: "bird",
            accessibilityDescription: "Perch"
        )
        item.button?.image?.isTemplate = true

        let menu = NSMenu()
        menu.addItem(
            withTitle: "Ayarlar…",
            action: #selector(openSettings),
            keyEquivalent: ","
        ).target = self
        menu.addItem(.separator())
        menu.addItem(
            withTitle: "Perch'ten Çık",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        item.menu = menu
        statusItem = item
    }

    @objc private func openSettings() {
        NSApp.activate(ignoringOtherApps: true)
        if #available(macOS 14.0, *) {
            NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        }
    }
}

/// Faz 5'te gerçek ayarlar paneliyle değiştirilecek.
private struct PlaceholderSettingsView: View {
    var body: some View {
        Text("Perch")
            .font(.title3)
            .padding(40)
            .frame(width: 420, height: 220)
    }
}
