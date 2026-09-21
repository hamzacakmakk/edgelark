import SwiftUI

/// Kenarlar sekmesi: 8 zone'un haritası, modül → konum özeti, yerleşimi sıfırla.
///
/// Harita `Form`'un dışında, pencere zemininde durur — System Settings › Ekranlar'ın
/// düzen önizlemesi gibi. (macOS'ta gruplu `Form` satır zeminini şeffaflaştırmaya
/// izin vermiyor; kart içinde kart görünmesin diye harita forma girmez.)
public struct EdgesSettingsView: View {
    private let model: SettingsModel

    public init(model: SettingsModel) {
        self.model = model
    }

    public var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: Metrics.grid) {
                ZoneMapView(model: model, style: .full)
                Text(String(localized: "Slota tıklayıp modül seçin; sürükleyerek yer değiştirin."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, Metrics.gutter)

            summary
        }
    }

    private var summary: some View {
        Form {
            Section {
                ForEach(model.modules) { module in
                    LabeledContent {
                        Text(location(of: module))
                            .foregroundStyle(.secondary)
                    } label: {
                        Label(module.title, systemImage: module.symbolName)
                    }
                }
                LabeledContent {
                    Button(String(localized: "Sıfırla…")) {
                        model.resetLayout()
                    }
                } label: {
                    Text(String(localized: "Varsayılan yerleşim"))
                    Text(String(localized: "Her modül tercih ettiği kenara döner."))
                }
            } header: {
                Text(String(localized: "Yerleşim"))
            }
        }
        .formStyle(.grouped)
    }

    private func location(of module: ModuleDescriptor) -> String {
        guard let zone = model.zone(for: module.id) else {
            return String(localized: "Yerleşmemiş")
        }
        return zone.localizedTitle
    }
}

// MARK: - Önizleme

#if DEBUG
#Preview("Kenarlar") {
    EdgesSettingsView(model: .preview)
        .frame(width: 520, height: 480)
}
#endif
