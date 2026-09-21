import SwiftUI

private struct PerchScreenEdgeKey: EnvironmentKey {
    nonisolated static let defaultValue: ScreenEdge = .top
}

public extension EnvironmentValues {
    /// Bu görünümün bağlı olduğu ekran kenarı.
    ///
    /// `PanelChrome` ve `PeekStrip` yönlerini buradan okur. Shell, paneli sunarken
    /// zone'un kenarını `perchScreenEdge(_:)` ile yerleştirir; modüller bu değeri
    /// kendileri ayarlamaz.
    nonisolated var perchScreenEdge: ScreenEdge {
        get { self[PerchScreenEdgeKey.self] }
        set { self[PerchScreenEdgeKey.self] = newValue }
    }
}

public extension View {
    /// Alt ağaçtaki DesignSystem bileşenlerine hangi ekran kenarında olduklarını bildirir.
    ///
    /// Shell bunu panel kökünde bir kez uygular; kenar farkındalığı gereken her
    /// bileşen değeri ortamdan alır, böylece imzaları kenar parametresiyle kirlenmez.
    func perchScreenEdge(_ edge: ScreenEdge) -> some View {
        environment(\.perchScreenEdge, edge)
    }
}
