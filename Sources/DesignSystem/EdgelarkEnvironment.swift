import SwiftUI

private struct EdgelarkScreenEdgeKey: EnvironmentKey {
    nonisolated static let defaultValue: ScreenEdge = .top
}

public extension EnvironmentValues {
    /// Bu görünümün bağlı olduğu ekran kenarı.
    ///
    /// `PanelChrome` ve `PeekStrip` yönlerini buradan okur. Shell, paneli sunarken
    /// zone'un kenarını `edgelarkScreenEdge(_:)` ile yerleştirir; modüller bu değeri
    /// kendileri ayarlamaz.
    nonisolated var edgelarkScreenEdge: ScreenEdge {
        get { self[EdgelarkScreenEdgeKey.self] }
        set { self[EdgelarkScreenEdgeKey.self] = newValue }
    }
}

public extension View {
    /// Alt ağaçtaki DesignSystem bileşenlerine hangi ekran kenarında olduklarını bildirir.
    ///
    /// Shell bunu panel kökünde bir kez uygular; kenar farkındalığı gereken her
    /// bileşen değeri ortamdan alır, böylece imzaları kenar parametresiyle kirlenmez.
    func edgelarkScreenEdge(_ edge: ScreenEdge) -> some View {
        environment(\.edgelarkScreenEdge, edge)
    }
}
