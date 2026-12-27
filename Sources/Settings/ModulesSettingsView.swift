import AppKit
import SwiftUI

/// Modüller sekmesi: her modül tek `Section`; ilk satır açma/kapama anahtarı,
/// altında modüle özel seçenekler.
///
/// Seçenekler açılır grup değil, aynı bölümün koşullu satırlarıdır: modül
/// kapalıyken görünmezler (System Settings'te açılır grup nadirdir).
/// Notlar → klasör + otomatik kaydetme; Agent HUD → bildirim tercihleri.
public struct ModulesSettingsView: View {
    private let model: SettingsModel

    public init(model: SettingsModel) {
        self.model = model
    }

    public var body: some View {
        Form {
            ForEach(model.modules) { module in
                Section {
                    Toggle(isOn: enabledBinding(for: module.id)) {
                        Label(module.title, systemImage: module.symbolName)
                        Text(subtitle(for: module))
                    }

                    if model.isModuleEnabled(module.id) {
                        options(for: module.id)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Satır yardımcıları

    private func subtitle(for module: ModuleDescriptor) -> String {
        guard model.isModuleEnabled(module.id) else {
            return String(localized: "Off — hidden from the edge, keeps its place.")
        }
        guard let zone = model.zone(for: module.id) else {
            return String(localized: "Not placed on an edge.")
        }
        return zone.localizedTitle
    }

    @ViewBuilder
    private func options(for id: ModuleID) -> some View {
        switch id {
        case .notes:
            NotesOptions(model: model)
        case .agentHUD:
            AgentHUDOptions(preferences: model.agentHUDPreferences)
        default:
            EmptyView()
        }
    }

    private func enabledBinding(for id: ModuleID) -> Binding<Bool> {
        Binding(
            get: { model.isModuleEnabled(id) },
            set: { model.setModule(id, enabled: $0) }
        )
    }
}

// MARK: - Notlar

/// Not klasörü ve otomatik kaydetme gecikmesi.
private struct NotesOptions: View {
    let model: SettingsModel

    /// Sunulan gecikme seçenekleri (ms). Kullanıcının `defaults write` ile verdiği
    /// başka bir değer varsa listeye eklenir; hiçbir seçim sessizce kaybolmaz.
    private static let presets = [300, 500, 800, 1500, 3000, 5000]

    var body: some View {
        LabeledContent {
            Button(String(localized: "Show in Finder")) {
                NSWorkspace.shared.activateFileViewerSelecting([model.notesDirectory])
            }
            Button(String(localized: "Choose…")) { chooseDirectory() }
        } label: {
            Text(String(localized: "Folder"))
            Text(abbreviatedPath)
                .truncationMode(.middle)
                .lineLimit(1)
        }

        if !model.usesDefaultNotesDirectory {
            LabeledContent {
                Button(String(localized: "Restore Default")) { model.resetNotesDirectory() }
            } label: {
                Text(String(localized: "Default folder"))
                Text(String(localized: "Notes move back to Documents › Edgelark."))
            }
        }

        Picker(selection: autosaveBinding) {
            ForEach(autosaveOptions, id: \.self) { milliseconds in
                Text(Self.format(milliseconds: milliseconds)).tag(milliseconds)
            }
        } label: {
            Text(String(localized: "Autosave"))
            Text(String(localized: "The note is written to disk this long after you stop typing."))
        }
    }

    private var abbreviatedPath: String {
        (model.notesDirectory.path as NSString).abbreviatingWithTildeInPath
    }

    private var autosaveOptions: [Int] {
        let current = model.notesAutosaveDelayMilliseconds
        guard !Self.presets.contains(current) else { return Self.presets }
        return (Self.presets + [current]).sorted()
    }

    private var autosaveBinding: Binding<Int> {
        Binding(
            get: { model.notesAutosaveDelayMilliseconds },
            set: { model.notesAutosaveDelayMilliseconds = $0 }
        )
    }

    private static func format(milliseconds: Int) -> String {
        if milliseconds < 1000 {
            return String(localized: "\(milliseconds) ms")
        }
        if milliseconds % 1000 == 0 {
            return String(localized: "\(milliseconds / 1000) s")
        }
        let seconds = Double(milliseconds) / 1000
        return String(localized: "\(seconds.formatted(.number.precision(.fractionLength(1)))) s")
    }

    private func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = model.notesDirectory
        panel.prompt = String(localized: "Choose")
        panel.message = String(localized: "Choose where to keep your notes. Existing notes move there; files with the same name aren't overwritten.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.setNotesDirectory(url)
    }
}

// MARK: - Agent HUD

/// Oturum bitince ne olsun: bildirim, panel, uygulama, ses.
private struct AgentHUDOptions: View {
    @Bindable var preferences: AgentHUDPreferences

    var body: some View {
        Toggle(isOn: $preferences.notifyOnSessionEnd) {
            Text(String(localized: "Notify When a Session Ends"))
            Text(String(localized: "Sends a system notification."))
        }
        Toggle(isOn: $preferences.autoExpandOnSessionEnd) {
            Text(String(localized: "Open the Panel Automatically"))
            Text(String(localized: "The panel opens without the pointer and closes by itself if you ignore it."))
        }
        Toggle(isOn: $preferences.activateHostAppOnSessionEnd) {
            Text(String(localized: "Bring the App Forward"))
            Text(String(localized: "Brings forward the editor or terminal the agent runs in."))
        }
        Toggle(isOn: $preferences.showsLivePeek) {
            Text(String(localized: "Animate the Edge Strip While Running"))
            Text(String(localized: "A glow travels along the strip while an agent works. When off, only the strip's color tells you it's running."))
        }
        Toggle(isOn: $preferences.playSound) {
            Text(String(localized: "Play Sound"))
            Text(String(localized: "A system sound with the notification. Off by default."))
        }
        ApprovalSettingsRows(preferences: preferences)
    }
}

// MARK: - Önizleme

#if DEBUG
#Preview("Modules") {
    ModulesSettingsView(model: .preview)
        .frame(width: 520, height: 480)
}
#endif
