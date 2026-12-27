import CoreGraphics

/// Edgelark'ın tüm ölçü sabitleri. 8 pt grid ve concentric köşe yarıçapı kuralı
/// (`PLAN.md` bölüm 5, madde 6) burada tek noktadan tanımlanır.
///
/// Modüller kendi sayılarını uydurmaz; boşluk gerektiğinde `grid` katları kullanılır.
public enum Metrics {
    /// Temel grid birimi. Tüm boşluklar bunun katıdır.
    public nonisolated static let grid: CGFloat = 8

    /// Panel iç kenar boşluğu.
    public nonisolated static let gutter: CGFloat = 16

    /// Panel içindeki dikey iç boşluk; yatay `gutter`ın altındadır.
    ///
    /// Yatayda 16, dikeyde 12: satırların kendi minimum yüksekliği zaten nefes
    /// payı veriyor, dikeyde de 16 verilince başlık bandı içerikten kopuyor ve
    /// panel gereksiz uzuyordu. Bölüm bandlarının (başlık, gövde, eylem çubuğu)
    /// hepsi bu değeri kullanır, yoksa bandlar farklı yükseklikte oturuyor.
    public nonisolated static let gutterVertical: CGFloat = 12

    /// Panel dış köşe yarıçapı.
    public nonisolated static let cornerOuter: CGFloat = 16

    /// Panel içindeki elemanların köşe yarıçapı. Dış yarıçapla concentric olması için
    /// aradaki fark bir iç boşluk kadardır (16 − 6 = 10).
    public nonisolated static let cornerInner: CGFloat = 10

    /// Panel içi satırların minimum yüksekliği.
    public nonisolated static let rowHeight: CGFloat = 28

    /// Bölüm başlığının minimum yüksekliği. Satırdan (`rowHeight`) bilerek
    /// alçaktır: aynı yükseklikte olunca başlık da bir satır gibi okunuyordu.
    public nonisolated static let sectionHeight: CGFloat = 24

    /// Satır başındaki sembol sütununun genişliği.
    ///
    /// Panel başlığındaki simge ile satırlardaki SF Symbol aynı sütuna oturmalı;
    /// ikisi de bu genişliği kullanır, yoksa başlık satırlara göre kayıyor.
    public nonisolated static let symbolColumn: CGFloat = 20

    /// Rozetin yatay iç boşluğu — kapsülün metni sarmalaması için.
    public nonisolated static let badgeInsetHorizontal: CGFloat = 6

    /// Rozetin dikey iç boşluğu. Grid'in çeyreği: rozet satır yüksekliğini
    /// büyütmeden kapsül hâlinde kalsın.
    public nonisolated static let badgeInsetVertical: CGFloat = 2

    /// Kullanım halkasının varsayılan dış çapı. Satır yüksekliğiyle aynıdır ki
    /// halka taşıyan satır diğerlerinden uzun olmasın.
    public nonisolated static let ringDiameter: CGFloat = 28

    /// Halka kalınlığı. İçteki dönen yay bunun yarısıdır.
    public nonisolated static let ringLine: CGFloat = 3

    /// Kapalı hâldeki ipucu şeridinin kalınlığı.
    public nonisolated static let peekThickness: CGFloat = 6

    /// Kapalı hâldeki ipucu şeridinin uzunluğu.
    public nonisolated static let peekLength: CGFloat = 72

    /// Peek çipinin (sembol/rozet/halka kutusu) iç kalınlığı; her modülde aynıdır.
    public nonisolated static let peekChip: CGFloat = 24

    /// Peek şeridinde gezinen parlaklığın uzunluğu (pt). Şerit uzunluğunun
    /// yaklaşık üçte biri: daha kısası kıpırtı, daha uzunu şeridi komple yakar.
    public nonisolated static let peekSweepLength: CGFloat = 26

    /// Panelin alt eylem çubuğunun yüksekliği.
    public nonisolated static let actionBar: CGFloat = 32

    /// Retina ekranda saç teli çizgi. Ayırıcılar ve kenar vurguları bunu kullanır.
    public nonisolated static let hairline: CGFloat = 1 / 3

    /// Increase Contrast açıkken kenar bu kalınlığa çıkar. Saç teli kontrast
    /// modunda kayboluyordu; 1 pt sistemin kendi kontrast kenarıyla aynı.
    public nonisolated static let hairlineStrong: CGFloat = 1

    /// Yüzeyin ortam gölgesinin yarıçapı: geniş ve soluk, derinliği bu verir.
    public nonisolated static let shadowAmbient: CGFloat = 18

    /// Ortam gölgesinin ekranın içine doğru kaçışı.
    public nonisolated static let shadowDepth: CGFloat = 6

    /// Temas gölgesinin yarıçapı: dar ve yüzeyin hemen altında, kenarı arka
    /// plandan ayırır. Tek katman gölge ya bulanık ya da sert görünüyordu.
    public nonisolated static let shadowContact: CGFloat = 3
}
