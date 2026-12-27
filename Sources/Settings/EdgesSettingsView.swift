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
                Text(String(localized: "Click a slot to pick a module; drag to move it."))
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
                    Button(String(localized: "Reset…")) {
                        model.resetLayout()
                    }
                } label: {
                    Text(String(localized: "Default layout"))
                    Text(String(localized: "Every module returns to its preferred edge."))
                }
            } header: {
                Text(String(localized: "Layout"))
            }
        }
        .formStyle(.grouped)
    }

    private func location(of module: ModuleDescriptor) -> String {
        guard let zone = model.zone(for: module.id) else {
            return String(localized: "Not placed")
        }
        return zone.localizedTitle
    }
}

// MARK: - Önizleme

#if DEBUG
#Preview("Edges") {
    EdgesSettingsView(model: .preview)
        .frame(width: 520, height: 480)
}
#endif
