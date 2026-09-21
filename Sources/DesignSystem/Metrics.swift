import CoreGraphics

/// Perch'in tüm ölçü sabitleri. 8 pt grid ve concentric köşe yarıçapı kuralı
/// (`PLAN.md` bölüm 5, madde 6) burada tek noktadan tanımlanır.
///
/// Modüller kendi sayılarını uydurmaz; boşluk gerektiğinde `grid` katları kullanılır.
public enum Metrics {
    /// Temel grid birimi. Tüm boşluklar bunun katıdır.
    public nonisolated static let grid: CGFloat = 8

    /// Panel iç kenar boşluğu.
    public nonisolated static let gutter: CGFloat = 16

    /// Panel dış köşe yarıçapı.
    public nonisolated static let cornerOuter: CGFloat = 16

    /// Panel içindeki elemanların köşe yarıçapı. Dış yarıçapla concentric olması için
    /// aradaki fark bir iç boşluk kadardır (16 − 6 = 10).
    public nonisolated static let cornerInner: CGFloat = 10

    /// Panel içi satırların minimum yüksekliği.
    public nonisolated static let rowHeight: CGFloat = 28

    /// Kapalı hâldeki ipucu şeridinin kalınlığı.
    public nonisolated static let peekThickness: CGFloat = 6

    /// Kapalı hâldeki ipucu şeridinin uzunluğu.
    public nonisolated static let peekLength: CGFloat = 72

    /// Peek çipinin (sembol/rozet/halka kutusu) iç kalınlığı; her modülde aynıdır.
    public nonisolated static let peekChip: CGFloat = 24

    /// Panelin alt eylem çubuğunun yüksekliği.
    public nonisolated static let actionBar: CGFloat = 32

    /// Retina ekranda saç teli çizgi. Ayırıcılar ve kenar vurguları bunu kullanır.
    public nonisolated static let hairline: CGFloat = 1 / 3
}
