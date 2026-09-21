import SwiftUI

/// Kenarlar sekmesi: 8 zone'un haritası, modül → konum özeti, yerleşimi sıfırla.
public struct EdgesSettingsView: View {
    private let model: SettingsModel

    public init(model: SettingsModel) {
        self.model = model
    }

    public var body: some View {
        Form {
            Section {
                ZoneMapView(model: model, style: .full)
                    .frame(maxWidth: .infinity)
            } footer: {
                Text(String(localized: "Bir slota tıklayıp modül seçin ya da bir modülü başka bir slota sürükleyin. Dolu bir slota bırakınca ikisi yer değiştirir."))
            }

            Section {
                ForEach(model.modules) { module in
                    LabeledContent {
                        Text(location(of: module))
                            .foregroundStyle(.secondary)
                    } label: {
                        Label(module.title, systemImage: module.symbolName)
                    }
                }
                Button(String(localized: "Yerleşimi Sıfırla")) {
                    model.resetLayout()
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
