import ServiceManagement
import SwiftUI

/// Genel sekmesi: girişte başlat, menü çubuğu simgesi, kenar hassasiyeti.
public struct GeneralSettingsView: View {
    @Bindable private var model: SettingsModel
    @State private var confirmHideIcon = false

    public init(model: SettingsModel) {
        self.model = model
    }

    public var body: some View {
        Form {
            Section {
                Toggle(isOn: launchAtLoginBinding) {
                    Text(String(localized: "Launch at Login"))
                    Text(launchAtLoginDescription)
                }

                if model.launchAtLoginStatus == .requiresApproval {
                    LabeledContent {
                        Button(String(localized: "Open Login Items")) {
                            SMAppService.openSystemSettingsLoginItems()
                        }
                    } label: {
                        Text(String(localized: "Waiting for approval"))
                        Text(String(localized: "Turn on Edgelark in System Settings › General › Login Items."))
                    }
                }

                if let error = model.launchAtLoginError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                }

                Toggle(isOn: hideIconBinding) {
                    Text(String(localized: "Hide Menu Bar Icon"))
                    Text(String(localized: "To reach Settings, open Edgelark again from Finder or Spotlight."))
                }

                Toggle(isOn: liveStatusBinding) {
                    Text(String(localized: "Live Status in Menu Bar"))
                    Text(String(localized: "Shows the time left in a session next to the icon, and tints the icon when a quota is critical."))
                }
                // Simge gizliyken gösterilecek bir işaret yok; satır sönük durur.
                .disabled(model.hidesMenuBarIcon)
            }

            Section {
                DurationRow(
                    title: String(localized: "Peek delay"),
                    subtitle: String(localized: "Before the hint strip appears."),
                    value: $model.peekDelay,
                    range: EdgelarkSettings.hoverPeekDelayRange,
                    step: 0.01,
                    unit: .milliseconds
                )
                DurationRow(
                    title: String(localized: "Open delay"),
                    subtitle: String(localized: "Before the panel opens while you rest on the strip."),
                    value: $model.expandDelay,
                    range: EdgelarkSettings.hoverExpandDelayRange,
                    step: 0.01,
                    unit: .milliseconds
                )
                DurationRow(
                    title: String(localized: "Close grace"),
                    subtitle: String(localized: "How long the panel stays after the pointer leaves."),
                    value: $model.graceInterval,
                    range: EdgelarkSettings.hoverGraceIntervalRange,
                    step: 0.05,
                    unit: .milliseconds
                )
                DurationRow(
                    title: String(localized: "Self-opening panel"),
                    subtitle: String(localized: "How long a panel opened by a finished agent stays."),
                    value: $model.revealHoldDuration,
                    range: EdgelarkSettings.revealHoldDurationRange,
                    step: 1,
                    unit: .seconds
                )
                LabeledContent {
                    Button(String(localized: "Restore Defaults")) {
                        model.resetTuning()
                    }
                    .disabled(model.usesDefaultTuning)
                } label: {
                    Text(String(localized: "Default timings"))
                }
            } header: {
                Text(String(localized: "Edge Sensitivity"))
            } footer: {
                Text(String(localized: "Changes apply to the edges right away."))
            }
        }
        .formStyle(.grouped)
        .onAppear { model.refreshLaunchAtLogin() }
        .alert(
            String(localized: "Hide the menu bar icon?"),
            isPresented: $confirmHideIcon
        ) {
            Button(String(localized: "Hide")) { model.hidesMenuBarIcon = true }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: {
            Text(String(localized: "With the icon hidden, you can only reach Settings and Quit by opening Edgelark again from Finder or Spotlight. Edge panels keep working."))
        }
    }

    // MARK: Bağlamalar

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { model.launchesAtLogin },
            set: { model.setLaunchAtLogin($0) }
        )
    }

    private var hideIconBinding: Binding<Bool> {
        Binding(
            get: { model.hidesMenuBarIcon },
            set: { hide in
                if hide {
                    confirmHideIcon = true
                } else {
                    model.hidesMenuBarIcon = false
                }
            }
        )
    }

    /// Doğrudan tercihe bağlanır: bu anahtarı Shell'e duyurmaya gerek yok,
    /// `MenuBarPresence` `EdgelarkSettings`'i kendisi gözlüyor.
    private var liveStatusBinding: Binding<Bool> {
        Binding(
            get: { model.settings.menuBarShowsLiveStatus },
            set: { model.settings.menuBarShowsLiveStatus = $0 }
        )
    }

    private var launchAtLoginDescription: String {
        switch model.launchAtLoginStatus {
        case .enabled:
            String(localized: "Edgelark will be ready in the menu bar when you log in.")
        case .notRegistered:
            String(localized: "Saves you opening Edgelark by hand each time.")
        case .requiresApproval:
            String(localized: "Registered; waiting for approval in System Settings.")
        case .notFound:
            String(localized: "This build can't be registered as a login item (unsigned, or outside Applications).")
        }
    }
}

// MARK: - Süre satırı

/// Kaydırıcı + değer etiketi. Etiket sütunu başlık ve kısa açıklama taşır.
private struct DurationRow: View {
    enum Unit {
        case milliseconds
        case seconds
    }

    let title: String
    let subtitle: String
    @Binding var value: TimeInterval
    let range: ClosedRange<TimeInterval>
    let step: TimeInterval
    let unit: Unit

    var body: some View {
        LabeledContent {
            // Sabit genişlik: kaydırıcı sütunu büyüyüp etiket sütununu sıkıştırmasın.
            Slider(value: $value, in: range, step: step, label: { Text(title) })
                .labelsHidden()
                .accessibilityValue(formatted)
                .frame(width: Metrics.grid * 20)
            Text(formatted)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: Metrics.grid * 7, alignment: .trailing)
                .accessibilityHidden(true)
        } label: {
            Text(title)
            Text(subtitle)
        }
    }

    private var formatted: String {
        switch unit {
        case .milliseconds:
            String(localized: "\(Int((value * 1000).rounded())) ms")
        case .seconds:
            String(localized: "\(Int(value.rounded())) s")
        }
    }
}

// MARK: - Önizleme

#if DEBUG
#Preview("General") {
    GeneralSettingsView(model: .preview)
        .frame(width: 520, height: 480)
}
#endif
