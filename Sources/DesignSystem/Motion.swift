import SwiftUI

/// Perch'in izin verilen tüm animasyonları. Custom easing yasaktır
/// (`PLAN.md` bölüm 5, madde 4): yalnız Apple spring'leri, 200–350 ms bandında.
public enum Motion {
    /// Panel aç/kapa — kenardan çıkış ve geri çekilme.
    public nonisolated static let panel: Animation = .snappy(duration: 0.28)

    /// Sayı, oran ve yay geçişleri.
    public nonisolated static let value: Animation = .smooth(duration: 0.22)

    /// Onay ve tamamlanma geri bildirimi.
    public nonisolated static let confirm: Animation = .bouncy(duration: 0.32)

    /// Reduce Motion açıkken spring yerine kullanılan geçiş süresi.
    public nonisolated static let fadeDuration: TimeInterval = 0.15

    /// Reduce Motion açıksa `base` yerine kısa ve düz bir fade döndürür.
    ///
    /// Düz `linear` burada bilinçli istisnadır: hareketi taklit etmeyen, yalnız
    /// opaklık çaprazlaması yapan bir geçiş isteniyor — Apple'ın "prefers cross-fade"
    /// davranışının karşılığı.
    public nonisolated static func adaptive(_ base: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? .linear(duration: fadeDuration) : base
    }
}
