import AppKit
import SwiftUI

/// Hakkında sekmesi: simge, ad, sürüm, güncelleme ve lisans satırları.
///
/// GitHub bağlantısı yok (depo özel). "Güncellemeleri Denetle" Sparkle gelene
/// kadar devre dışıdır — düğme görünür ki kullanıcı nereden güncelleyeceğini bilsin.
public struct AboutSettingsView: View {
    public init() {}

    public var body: some View {
        Form {
            Section {
                HStack(spacing: Metrics.gutter) {
                    Image(nsImage: NSApplication.shared.applicationIconImage)
                        .resizable()
                        .frame(width: Metrics.grid * 8, height: Metrics.grid * 8)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Metrics.grid / 2) {
                        Text(Self.appName)
                            .font(.title2.weight(.semibold))
                        Text(Self.versionLine)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                .accessibilityElement(children: .combine)
            }

            Section {
                LabeledContent {
                    Button(String(localized: "Güncellemeleri Denetle…")) {}
                        .disabled(true)
                } label: {
                    Text(String(localized: "Güncellemeler"))
                    Text(String(localized: "Sparkle ile gelecek."))
                }

                LabeledContent {
                    Text(String(localized: "Ücretsiz sürüm"))
                        .foregroundStyle(.secondary)
                } label: {
                    Text(String(localized: "Lisans"))
                    Text(String(localized: "Lisans anahtarı girişi yakında."))
                }
            }

            Section {
                Text(Self.copyright)
                    .font(.callout)
                    .foregroundStyle(.secondary)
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
