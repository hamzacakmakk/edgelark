import AppKit
import SwiftUI

/// Kısayollar sekmesi: her eylemin global tuş bileşimi, kaydedici ve çakışma uyarısı.
///
/// Kayıt sırasında yerel bir klavye monitörü kurulur ve tuş yutulur — yoksa basılan
/// bileşim Ayarlar penceresine de gider. ⎋ kaydı iptal eder, ⌫ kısayolu kapatır.
public struct ShortcutsSettingsView: View {
    private let model: SettingsModel
    /// Şu an kaydedilen eylem; kayıt yokken `nil`.
    @State private var recording: ShortcutAction?
    /// Kullanıcının bastığı bileşim başka bir eyleme aitse gösterilen uyarı.
    @State private var takenBy: String?

    public init(model: SettingsModel) {
        self.model = model
    }

    public var body: some View {
        Form {
            Section {
                ForEach(model.shortcuts.bindings) { binding in
                    row(binding)
                }
            } header: {
                Text(String(localized: "Global kısayollar her uygulamanın üstünde çalışır."))
            } footer: {
                footer
            }

            Section {
                LabeledContent {
                    Button(String(localized: "Varsayılanlara Döndür")) {
                        model.shortcuts.resetAll()
                    }
                    .disabled(model.shortcuts.usesDefaults)
                } label: {
                    Text(String(localized: "Tüm kısayollar"))
                    Text(String(localized: "Varsayılanlar ⌃⌥ bileşimleridir: ⌘'li kısayolların çoğu bir uygulamada bir işe yarıyor ve global kısayol onları çalar."))
                }
            }
        }
        .formStyle(.grouped)
        .onDisappear { stopRecording() }
    }

    // MARK: Satır

    @ViewBuilder
    private func row(_ binding: ShortcutManager.Binding) -> some View {
        LabeledContent {
            HStack(spacing: Metrics.grid) {
                if binding.isConflicting {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .help(String(localized: "Bu bileşimi başka bir uygulama kullanıyor."))
                }
                recorderButton(binding)
                Button {
                    model.shortcuts.resetShortcut(for: binding.action)
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .buttonStyle(.borderless)
                .help(String(localized: "Varsayılana döndür"))
                .disabled(model.shortcuts.isDefault(binding.action))
            }
        } label: {
            Label(binding.title, systemImage: binding.symbolName)
        }
    }

    private func recorderButton(_ binding: ShortcutManager.Binding) -> some View {
        Button {
            if recording == binding.action {
                stopRecording()
            } else {
                startRecording(binding.action)
            }
        } label: {
            Text(buttonTitle(binding))
                .font(.perchMono)
                .frame(minWidth: Metrics.grid * 9)
        }
        .buttonStyle(.bordered)
        .tint(recording == binding.action ? .accentColor : nil)
        .accessibilityLabel(
            binding.shortcut.map { String(localized: "\(binding.title) kısayolu: \($0.displayString)") }
                ?? String(localized: "\(binding.title) kısayolu yok")
        )
    }

    private func buttonTitle(_ binding: ShortcutManager.Binding) -> String {
        if recording == binding.action { return String(localized: "Tuşlara bas…") }
        return binding.shortcut?.displayString ?? String(localized: "Yok")
    }

    @ViewBuilder private var footer: some View {
        if let takenBy {
            Label(
                String(localized: "Bu bileşim “\(takenBy)” eylemine atanmış."),
                systemImage: "exclamationmark.circle"
            )
            .foregroundStyle(.orange)
        } else if recording != nil {
            Text(String(localized: "⎋ vazgeç · ⌫ kısayolu kaldır"))
        } else {
            Text(String(localized: "Bir kısayola tıklayıp yeni bileşimi tuşla."))
        }
    }

    // MARK: Kayıt

    private func startRecording(_ action: ShortcutAction) {
        recording = action
        takenBy = nil
        ShortcutRecorder.shared.start { event in
            handle(event, for: action)
        }
    }

    private func stopRecording() {
        ShortcutRecorder.shared.stop()
        recording = nil
        takenBy = nil
    }

    /// - Returns: `true` ise olay yutulur (Ayarlar penceresine gitmez).
    private func handle(_ event: NSEvent, for action: ShortcutAction) -> Bool {
        // ⎋ vazgeç, ⌫ kısayolu kaldır.
        if event.keyCode == 53 {
            stopRecording()
            return true
        }
        if event.keyCode == 51 {
            model.shortcuts.setShortcut(nil, for: action)
            stopRecording()
            return true
        }

        let shortcut = PerchShortcut(keyCode: event.keyCode, modifiers: event.modifierFlags)
        guard shortcut.isValid else {
            // Yalnız değiştiriciye ya da tanınmayan tuşa basıldı: kayıt sürsün.
            return true
        }
        if let owner = model.shortcuts.owner(of: shortcut, excluding: action) {
            takenBy = model.shortcuts.bindings.first { $0.action == owner }?.title
            return true
        }
        model.shortcuts.setShortcut(shortcut, for: action)
        stopRecording()
        return true
    }
}

// MARK: - Kaydedici

/// Kayıt sırasındaki yerel klavye monitörü.
///
/// Ayrı bir tip: SwiftUI görünümü yeniden çizildiğinde monitörün yaşam döngüsü
/// bozulmasın. Aynı anda yalnız bir kayıt olabilir.
@MainActor
final class ShortcutRecorder {
    static let shared = ShortcutRecorder()

    private var monitor: Any?

    init() {}
    deinit {}

    /// - Parameter handler: Yakalanan olay; `true` dönerse olay yutulur.
    func start(handler: @escaping (NSEvent) -> Bool) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            let swallow: Bool = MainActor.assumeIsolated { handler(event) }
            return swallow ? nil : event
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
