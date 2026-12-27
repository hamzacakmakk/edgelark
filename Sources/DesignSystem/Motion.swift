import SwiftUI

/// Edgelark'ın izin verilen tüm animasyonları. Custom easing yasaktır
/// (`PLAN.md` bölüm 5, madde 4): yalnız Apple spring'leri, 200–350 ms bandında.
public enum Motion {
    /// Panel aç/kapa süresi.
    ///
    /// Kapanışta pencere animasyon bitene kadar ekranda tutuluyor (Shell'in
    /// çıkış gecikmesi 0.30 sn); süre onun altında kalmalı, yoksa panel
    /// kapanışını bitiremeden pencere ekrandan kalkıyor.
    public nonisolated static let panelDuration: TimeInterval = 0.28

    /// `.snappy`'nin kendi yay sıçraması. Apple sabiti; `panelBounce` bunun
    /// üstüne bindiği için burada yazılı.
    public nonisolated static let snappyBounce: Double = 0.15

    /// Panelin kenardan çıkarken yaptığı ek sıçrama.
    ///
    /// Düz `.snappy` panel yerine otururken frene basmış gibi duruyordu; küçük
    /// bir aşma panelin "oturduğunu" hissettiriyor. Sıçrama bilerek düşük:
    /// panel her hover'da açıldığı için abartılı yay yorucu oluyor.
    public nonisolated static let panelExtraBounce: Double = 0.05

    /// Panel aç/kapa — kenardan çıkış ve geri çekilme.
    public nonisolated static let panel: Animation = .snappy(
        duration: panelDuration,
        extraBounce: panelExtraBounce
    )

    /// `panel` yayının toplam sıçraması. Aynı yayı Core Animation tarafında
    /// kurmak gerektiğinde (`CASpringAnimation(perceptualDuration:bounce:)`)
    /// SwiftUI ile birebir aynı eğri çıksın diye tek yerden okunur.
    public nonisolated static let panelBounce: Double = snappyBounce + panelExtraBounce

    /// Panel açılırken başladığı ölçek.
    ///
    /// Kayma tek başına panelin "kaydırıldığını" anlatıyor ama "büyüdüğünü"
    /// anlatmıyor; %4'lük büyüme macOS'un pencere açılışındaki his. Daha büyük
    /// bir fark cam kenarında bulanıklık bırakıyor.
    public nonisolated static let panelEntryScale: CGFloat = 0.96

    /// Sayı, oran ve yay geçişleri.
    public nonisolated static let value: Animation = .smooth(duration: 0.22)

    /// Onay ve tamamlanma geri bildirimi.
    public nonisolated static let confirm: Animation = .bouncy(duration: 0.32)

    /// Reduce Motion açıkken spring yerine kullanılan geçiş süresi.
    public nonisolated static let fadeDuration: TimeInterval = 0.15

    /// Peek şeridinde gezinen parlaklığın bir uçtan diğerine geçme süresi (s).
    /// Nabız gibi değil, akış gibi olsun diye yavaş.
    public nonisolated static let peekSweepDuration: TimeInterval = 1.6

    /// Reduce Motion açıksa `base` yerine kısa ve düz bir fade döndürür.
    ///
    /// Düz `linear` burada bilinçli istisnadır: hareketi taklit etmeyen, yalnız
    /// opaklık çaprazlaması yapan bir geçiş isteniyor — Apple'ın "prefers cross-fade"
    /// davranışının karşılığı.
    public nonisolated static func adaptive(_ base: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? .linear(duration: fadeDuration) : base
    }
}
