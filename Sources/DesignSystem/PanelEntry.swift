import Observation
import SwiftUI

/// Panelin "az önce açıldı" anını SwiftUI katmanına taşıyan kutu.
///
/// Faz bilgisi Shell'in görünüm modelinde duruyor ama açılış ölçeği pencerenin
/// işi: paneli etkileşime açan taraf pencere. Sayacın değeri önemsiz — ölçek
/// animasyonu değerin *değişmesiyle* tetiklenir. Bayrak olsaydı panel kapalıyken
/// de küçük kalması gerekirdi ve peek şeridi sürekli %96 çizilirdi.
@Observable
public final class PanelEntryState {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    /// Panel her açıldığında artar.
    public private(set) var opens = 0

    public init() {}

    /// Açılış animasyonunu bir kez tetikler.
    public func open() { opens += 1 }
}

public extension View {
    /// Panel açılırken içeriği yaslandığı kenardan doğru büyüterek yerine oturtur.
    ///
    /// Kayma animasyonunu Shell'in sahne görünümü yürütüyor; ölçek buraya ayrı
    /// düşüyor çünkü "açıldı" anını yalnız pencere biliyor. İkisi aynı yayı
    /// (`Motion.panel`) kullandığı için tek bir hareket gibi okunur.
    ///
    /// - Parameters:
    ///   - edge: Panelin yaslandığı kenar; büyümenin çıpası bundan gelir.
    ///   - state: Pencerenin açılışta tetiklediği sayaç.
    func edgelarkPanelEntry(edge: ScreenEdge, state: PanelEntryState) -> some View {
        modifier(PanelEntryScale(edge: edge, state: state))
    }
}

/// `edgelarkPanelEntry(edge:state:)`'in gövdesi.
private struct PanelEntryScale: ViewModifier {
    let edge: ScreenEdge
    let state: PanelEntryState

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scale: CGFloat = 1

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale, anchor: anchor)
            .onChange(of: state.opens) { play() }
    }

    /// Panel yapıştığı kenardan büyür. Merkezden büyüseydi açılışın ilk
    /// karelerinde panelle ekran kenarı arasında boşluk açılıyor, panel kenardan
    /// kopmuş gibi duruyordu.
    private var anchor: UnitPoint {
        switch edge {
        case .top: .top
        case .bottom: .bottom
        case .leading: .leading
        case .trailing: .trailing
        }
    }

    /// Reduce Motion açıkken ölçek hiç oynamaz; geriye yalnız sönme kalır
    /// (`Motion.adaptive`'in sahnedeki karşılığı).
    private func play() {
        guard !reduceMotion else { return }

        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) { scale = Motion.panelEntryScale }

        // Başlangıç ölçeği ile yay aynı güncellemede uygulanınca SwiftUI ikisini
        // birleştirip animasyonu yutuyor; yay bir sonraki tura bırakılıyor.
        Task { withAnimation(Motion.panel) { scale = 1 } }
    }
}
