import SwiftUI

/// Ayarlar penceresinin kökü: solda sidebar, sağda seçili sekmenin `Form`'u.
///
/// System Settings'in birebir dili (`PLAN.md` bölüm 5, madde 8). Pencere boyutu
/// sabittir; `Settings` sahnesine `.windowResizability(.contentSize)` eklenmelidir:
///
/// ```swift
/// Settings { SettingsRootView(model: delegate.settingsModel) }
///     .windowResizability(.contentSize)
/// ```
public struct SettingsRootView: View {
    /// Pencerenin sabit boyutu.
    public static let windowSize = CGSize(width: 720, height: 480)

    @Bindable private var model: SettingsModel

    public init(model: SettingsModel) {
        self.model = model
    }

    public var body: some View {
        NavigationSplitView {
            List(SettingsPane.allCases, selection: $model.selectedPane) { pane in
                SidebarRow(pane: pane)
                    .tag(pane)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: Metrics.grid * 22, ideal: Metrics.grid * 24, max: Metrics.grid * 26)
        } detail: {
            detail(for: model.selectedPane)
                .navigationTitle(model.selectedPane.title)
        }
        .toolbar(removing: .sidebarToggle)
        .frame(width: Self.windowSize.width, height: Self.windowSize.height)
    }

    @ViewBuilder
    private func detail(for pane: SettingsPane) -> some View {
        switch pane {
        case .general: GeneralSettingsView(model: model)
        case .edges: EdgesSettingsView(model: model)
        case .modules: ModulesSettingsView(model: model)
        case .shortcuts: ShortcutsSettingsView(model: model)
        case .permissions: PermissionsSettingsView(model: model)
        case .about: AboutSettingsView()
        }
    }
}

// MARK: - Sidebar satırı

/// System Settings'teki gibi renkli yuvarlatılmış kare içinde simge + ad.
private struct SidebarRow: View {
    let pane: SettingsPane

    var body: some View {
        Label {
            Text(pane.title)
        } icon: {
            Image(systemName: pane.symbolName)
                .symbolRenderingMode(.monochrome)
                .font(.callout.weight(.medium))
                .foregroundStyle(.white)
                .frame(width: Metrics.grid * 2.5, height: Metrics.grid * 2.5)
                .background(
                    RoundedRectangle(cornerRadius: Metrics.grid / 2 + 1, style: .continuous)
                        .fill(tint)
                )
                .accessibilityHidden(true)
        }
    }

    /// System Settings'in bölme renkleri: Genel gri, gizlilik mavi, vb.
    private var tint: Color {
        switch pane {
        case .general: .gray
        case .edges: .indigo
        case .modules: .orange
        case .shortcuts: .teal
        case .permissions: .blue
        case .about: .gray
        }
    }
}

// MARK: - Önizleme

#if DEBUG
#Preview("Settings") {
    SettingsRootView(model: .preview)
}
#endif
