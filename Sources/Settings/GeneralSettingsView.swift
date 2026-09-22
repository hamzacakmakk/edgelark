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
                    Text(String(localized: "Girişte Başlat"))
                    Text(launchAtLoginDescription)
                }

                if model.launchAtLoginStatus == .requiresApproval {
                    LabeledContent {
                        Button(String(localized: "Giriş Öğelerini Aç")) {
                            SMAppService.openSystemSettingsLoginItems()
                        }
                    } label: {
                        Text(String(localized: "Onay bekliyor"))
                        Text(String(localized: "Sistem Ayarları › Genel › Giriş Öğeleri'nde Perch'i açın."))
                    }
                }

                if let error = model.launchAtLoginError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                }

                Toggle(isOn: hideIconBinding) {
                    Text(String(localized: "Menü Çubuğu Simgesini Gizle"))
                    Text(String(localized: "Ayarlar'a Perch'i Finder ya da Spotlight'tan yeniden açarak ulaşırsınız."))
                }

                Toggle(isOn: liveStatusBinding) {
                    Text(String(localized: "Menü Çubuğunda Canlı Durum"))
                    Text(String(localized: "Süren oturumun kalan süresi işaretin yanında, kota kritikse işaret uyarı renginde."))
                }
                // Simge gizliyken gösterilecek bir işaret yok; satır sönük durur.
                .disabled(model.hidesMenuBarIcon)
            }

            Section {
                DurationRow(
                    title: String(localized: "Peek gecikmesi"),
                    subtitle: String(localized: "İpucu şeridinin belirmesi."),
                    value: $model.peekDelay,
                    range: PerchSettings.hoverPeekDelayRange,
                    step: 0.01,
                    unit: .milliseconds
                )
                DurationRow(
                    title: String(localized: "Açılma gecikmesi"),
                    subtitle: String(localized: "Şeritte durunca panelin açılması."),
                    value: $model.expandDelay,
                    range: PerchSettings.hoverExpandDelayRange,
                    step: 0.01,
                    unit: .milliseconds
                )
                DurationRow(
                    title: String(localized: "Kapanma payı"),
                    subtitle: String(localized: "İmleç çıkınca panelin açık kalması."),
                    value: $model.graceInterval,
                    range: PerchSettings.hoverGraceIntervalRange,
                    step: 0.05,
                    unit: .milliseconds
                )
                DurationRow(
                    title: String(localized: "Kendiliğinden açılan panel"),
                    subtitle: String(localized: "Agent bitince açılan panelin kalma süresi."),
                    value: $model.revealHoldDuration,
                    range: PerchSettings.revealHoldDurationRange,
                    step: 1,
                    unit: .seconds
                )
                LabeledContent {
                    Button(String(localized: "Varsayılanlara Dön")) {
                        model.resetTuning()
                    }
                    .disabled(model.usesDefaultTuning)
                } label: {
                    Text(String(localized: "Varsayılan süreler"))
                }
            } header: {
                Text(String(localized: "Kenar Hassasiyeti"))
            } footer: {
                Text(String(localized: "Değişiklikler kenarlara hemen uygulanır."))
            }
        }
        .formStyle(.grouped)
        .onAppear { model.refreshLaunchAtLogin() }
        .alert(
            String(localized: "Menü çubuğu simgesi gizlensin mi?"),
            isPresented: $confirmHideIcon
        ) {
            Button(String(localized: "Gizle")) { model.hidesMenuBarIcon = true }
            Button(String(localized: "Vazgeç"), role: .cancel) {}
        } message: {
            Text(String(localized: "Simge gizlenince Ayarlar'a ve çıkış komutuna yalnız Perch'i Finder ya da Spotlight'tan yeniden açarak ulaşabilirsiniz. Kenar panelleri çalışmaya devam eder."))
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
    /// `MenuBarPresence` `PerchSettings`'i kendisi gözlüyor.
    private var liveStatusBinding: Binding<Bool> {
        Binding(
            get: { model.settings.menuBarShowsLiveStatus },
            set: { model.settings.menuBarShowsLiveStatus = $0 }
        )
    }

    private var launchAtLoginDescription: String {
        switch model.launchAtLoginStatus {
        case .enabled:
            String(localized: "Perch oturum açıldığında menü çubuğunda hazır olur.")
        case .notRegistered:
            String(localized: "Perch'i her oturumda elle açmanız gerekmez.")
        case .requiresApproval:
            String(localized: "Kayıt yapıldı; Sistem Ayarları'nda onay bekliyor.")
        case .notFound:
            String(localized: "Bu build giriş öğesi olarak kaydedilemiyor (imzasız ya da Uygulamalar dışında).")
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
            String(localized: "\(Int(value.rounded())) sn")
        }
    }
}

// MARK: - Önizleme

#if DEBUG
#Preview("Genel") {
    GeneralSettingsView(model: .preview)
        .frame(width: 520, height: 480)
}
#endif
