import AppKit
import SwiftUI

/// Modüller sekmesi: her modül için açık/kapalı ve modüle özel seçenekler.
///
/// Notlar → klasör + otomatik kaydetme; Agent HUD → bildirim tercihleri. Diğer
/// modüller şimdilik yalnız toggle taşır.
public struct ModulesSettingsView: View {
    private let model: SettingsModel
    @State private var expanded: Set<ModuleID> = []

    public init(model: SettingsModel) {
        self.model = model
    }

    public var body: some View {
        Form {
            ForEach(model.modules) { module in
                Section {
                    LabeledContent {
                        Toggle(module.title, isOn: enabledBinding(for: module.id))
                            .labelsHidden()
                            .toggleStyle(.switch)
                    } label: {
                        Label(module.title, systemImage: module.symbolName)
                        Text(subtitle(for: module))
                    }

                    if hasOptions(module.id) {
                        DisclosureGroup(isExpanded: expansionBinding(for: module.id)) {
                            options(for: module.id)
                        } label: {
                            Text(String(localized: "Seçenekler"))
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Satır yardımcıları

    private func subtitle(for module: ModuleDescriptor) -> String {
        guard model.isModuleEnabled(module.id) else {
            return String(localized: "Kapalı — kenarda görünmez, yerleşimi korunur.")
        }
        guard let zone = model.zone(for: module.id) else {
            return String(localized: "Bir kenara yerleşmemiş.")
        }
        return zone.localizedTitle
    }

    private func hasOptions(_ id: ModuleID) -> Bool {
        id == .notes || id == .agentHUD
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

    private func expansionBinding(for id: ModuleID) -> Binding<Bool> {
        Binding(
            get: { expanded.contains(id) },
            set: { open in
                if open {
                    expanded.insert(id)
                } else {
                    expanded.remove(id)
                }
            }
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
            HStack(spacing: Metrics.grid) {
                Button(String(localized: "Seç…")) { chooseDirectory() }
                Button(String(localized: "Finder'da Göster")) {
                    NSWorkspace.shared.activateFileViewerSelecting([model.notesDirectory])
                }
                if !model.usesDefaultNotesDirectory {
                    Button(String(localized: "Varsayılana Dön")) { model.resetNotesDirectory() }
                }
            }
        } label: {
            Text(String(localized: "Klasör"))
            Text(abbreviatedPath)
                .truncationMode(.middle)
                .lineLimit(1)
        }

        Picker(selection: autosaveBinding) {
            ForEach(autosaveOptions, id: \.self) { milliseconds in
                Text(Self.format(milliseconds: milliseconds)).tag(milliseconds)
            }
        } label: {
            Text(String(localized: "Otomatik Kaydetme"))
            Text(String(localized: "Yazma durduktan sonra not bu kadar süre içinde diske yazılır."))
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
            return String(localized: "\(milliseconds / 1000) sn")
        }
        let seconds = Double(milliseconds) / 1000
        return String(localized: "\(seconds.formatted(.number.precision(.fractionLength(1)))) sn")
    }

    private func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = model.notesDirectory
        panel.prompt = String(localized: "Seç")
        panel.message = String(localized: "Notların tutulacağı klasörü seçin. Mevcut notlar oraya taşınır; aynı adlı dosya varsa üzerine yazılmaz.")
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
            Text(String(localized: "Oturum Bitince Bildir"))
            Text(String(localized: "Sistem bildirimi gönderilir."))
        }
        Toggle(isOn: $preferences.autoExpandOnSessionEnd) {
            Text(String(localized: "Paneli Kendiliğinden Aç"))
            Text(String(localized: "Panel imleç beklemeden açılır; ilgilenmezseniz kendiliğinden kapanır."))
        }
        Toggle(isOn: $preferences.activateHostAppOnSessionEnd) {
            Text(String(localized: "Uygulamayı Öne Al"))
            Text(String(localized: "Agent'ın koştuğu editör ya da terminal öne getirilir."))
        }
        Toggle(isOn: $preferences.playSound) {
            Text(String(localized: "Ses Çal"))
            Text(String(localized: "Bildirimle birlikte sistem sesi. Varsayılan kapalı."))
        }
    }
}

// MARK: - Önizleme

#if DEBUG
#Preview("Modüller") {
    ModulesSettingsView(model: .preview)
        .frame(width: 520, height: 480)
}
#endif
