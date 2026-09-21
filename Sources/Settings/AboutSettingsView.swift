import AppKit
import SwiftUI

/// Hakkında sekmesi: ortalı simge, ad, sürüm ve güncelleme düğmesi; altında
/// lisans satırı ve telif dipnotu.
///
/// GitHub bağlantısı yok (depo özel). "Güncellemeleri Denetle" Sparkle gelene
/// kadar devre dışıdır — düğme görünür ki kullanıcı nereden güncelleyeceğini bilsin.
public struct AboutSettingsView: View {
    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            // Kimlik bloğu `Form`'un dışında: macOS'ta gruplu form satır zeminini
            // şeffaflaştırmıyor, kart içinde ortalı simge System Settings dili değil.
            VStack(spacing: Metrics.grid) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .frame(width: 64, height: 64)
                    .accessibilityHidden(true)
                Text(Self.appName)
                    .font(.title2.weight(.semibold))
                Text(Self.versionLine)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Button(String(localized: "Güncellemeleri Denetle…")) {}
                    .buttonStyle(.bordered)
                    .disabled(true)
                    .help(String(localized: "Sparkle ile gelecek."))
                    .padding(.top, Metrics.grid)
            }
            .padding(.top, Metrics.gutter)
            .accessibilityElement(children: .contain)

            details
        }
    }

    private var details: some View {
        Form {
            Section {
                LabeledContent {
                    Text(String(localized: "Ücretsiz sürüm"))
                        .foregroundStyle(.secondary)
                } label: {
                    Text(String(localized: "Lisans"))
                    Text(String(localized: "Lisans anahtarı girişi yakında."))
                }
                LabeledContent {
                    Text(String(localized: "Sparkle ile gelecek."))
                        .foregroundStyle(.secondary)
                } label: {
                    Text(String(localized: "Güncellemeler"))
                }
            } footer: {
                Text(Self.copyright)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Bundle bilgisi

    private static var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? "Perch"
    }

    /// "Sürüm 0.1.0 (1)" — `CFBundleShortVersionString (CFBundleVersion)`.
    static var versionLine: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return String(localized: "Sürüm \(short) (\(build))")
    }

    private static var copyright: String {
        Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String
            ?? "© 2026 Hamza Çakmak"
    }
}

// MARK: - Önizleme

#if DEBUG
#Preview("Hakkında") {
    AboutSettingsView()
        .frame(width: 520, height: 480)
}
#endif
