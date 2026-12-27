# Edgelark DesignSystem — API sözleşmesi

Bu dosya `Sources/DesignSystem/` altındaki tiplerin **bağlayıcı** arayüzüdür.
Paralel çalışan tüm modüller bu isimlere göre yazar. İmzalar değişirse burası
önce güncellenir.

Apple sadakati kuralları için `PLAN.md` bölüm 5'e bak. Özet: SF Pro / SF Symbols 7
dışında hiçbir şey, semantik renkler, Apple spring'leri, 8 pt grid, Reduce Motion ve
Reduce Transparency ilk günden desteklenir.

---

## Metrics

```swift
public enum Metrics {
    public static let grid: CGFloat = 8          // tüm boşluklar bunun katı
    public static let gutter: CGFloat = 16       // panel iç kenar boşluğu
    public static let cornerOuter: CGFloat = 16  // panel dış yarıçapı
    public static let cornerInner: CGFloat = 10  // iç eleman yarıçapı (concentric)
    public static let rowHeight: CGFloat = 28
    public static let peekThickness: CGFloat = 6 // kapalı şeridin kalınlığı
    public static let peekLength: CGFloat = 72   // kapalı şeridin uzunluğu
    public static let peekChip: CGFloat = 24     // peek çipinin iç kalınlığı
    public static let actionBar: CGFloat = 32    // panel alt eylem çubuğu yüksekliği
    public static let hairline: CGFloat = 1 / 3
}
```

Boşluk kuralı: `PanelChrome` içeriğe zaten `gutter` yatay + 12 pt dikey verir; modüller
üstüne padding koymaz. Satır arası `grid`, bölüm arası 12, daha fazlası yok.

## Motion

Yalnız bu üç animasyon kullanılır. Custom easing yasak.

```swift
public enum Motion {
    public static let panel: Animation      // .snappy(duration: 0.28)  — aç/kapa
    public static let value: Animation      // .smooth(duration: 0.22)  — sayı/oran geçişi
    public static let confirm: Animation    // .bouncy(duration: 0.32)  — onay, tamamlanma

    /// Reduce Motion açıksa spring yerine sade fade döner.
    public static func adaptive(_ base: Animation, reduceMotion: Bool) -> Animation
}
```

## Surface — cam katmanı

macOS 26'da `.glassEffect()`, macOS 15'te `NSVisualEffectView(.hudWindow)`.
Reduce Transparency açıksa ikisi de opak dolguya düşer.

```swift
public struct EdgelarkSurface<Content: View>: View {
    public init(cornerRadius: CGFloat = Metrics.cornerOuter,
                tint: Color? = nil,
                @ViewBuilder content: () -> Content)
}

public extension View {
    /// Yakın duran birden fazla cam eleman bu container içinde gruplanır
    /// (macOS 26'da NSGlassEffectContainerView davranışı).
    func edgelarkGlassGroup(spacing: CGFloat = Metrics.grid) -> some View
}
```

## UsageRing — halka göstergesi

Agent HUD'ın ana görseli. Variable color SF Symbol değil, çizilmiş halka.

```swift
public struct UsageRing: View {
    /// - progress: 0...1 tüketim oranı
    /// - active: true ise içeride ince dönen yay
    /// - waiting: true ise kehribar nabız (girdi bekliyor)
    public init(progress: Double,
                diameter: CGFloat = 28,
                lineWidth: CGFloat = 3,
                active: Bool = false,
                waiting: Bool = false,
                tint: Color = .accentColor,
                label: String? = nil)
}
```

## EdgelarkRow — panel içi satır

System Settings satır dili: solda sembol + başlık, sağda değer.

```swift
public struct EdgelarkRow<Trailing: View>: View {
    /// - symbolTint: sembolün rengi; `nil` ikincil. Yalnız durum taşıyan satırlar verir.
    public init(_ title: String,
                symbol: String? = nil,
                symbolTint: Color? = nil,
                subtitle: String? = nil,
                @ViewBuilder trailing: () -> Trailing)
}
```

Sol simge 20 pt sabit sütun, başlık `.edgelarkRowTitle`, alt yazı `.edgelarkCaption` ikincil,
sağdaki değer satır ölçeğinde ve `monospacedDigit`. Modüller kendi satırını uydurmaz;
olay listeleri, oturumlar ve görevler de bu satırla çizilir.

## EdgelarkSectionHeader — bölüm başlığı

Finder kenar çubuğu dili: büyük harfli ikincil caption, sağda isteğe bağlı rozet.

```swift
public struct EdgelarkSectionHeader<Trailing: View>: View {
    public init(_ title: String, @ViewBuilder trailing: () -> Trailing)
    public init(_ title: String)   // Trailing == EmptyView
}
```

## EdgelarkBadge — rozet

Tek rozet stili: `.caption2` mono rakam, `tint` metin + soluk dolgu. Peek şeridi,
bölüm adetleri ve kısa durumlar bunu kullanır.

```swift
public struct EdgelarkBadge: View {
    public init(_ text: String, tint: Color = .secondary)
}
```

## EdgelarkEmptyState — boş durum

Simge + tek satır + isteğe bağlı açıklama ve tek `.borderless` düğme. Panel yine
içeriği kadar kalır.

```swift
public struct EdgelarkEmptyState<Action: View>: View {
    public init(_ title: String, symbol: String, description: String? = nil,
                @ViewBuilder action: () -> Action)
    public init(_ title: String, symbol: String, description: String? = nil) // düğmesiz
}
```

## PanelChrome — panel iskeleti

Her modülün `expandedView`'ı bunun içine sarılır. Başlık, içerik, alt eylem çubuğu.
Eylem çubuğu `Metrics.actionBar` boyundadır ve yalnız `.borderless` düğme taşır
(stil çubukta uygulanır); birincil düğme `edgelarkPrimaryAction()` ile accent ve yarı
kalın olur. Metin mesajları `.edgelarkCaption`.

```swift
public extension View {
    func edgelarkPrimaryAction(_ enabled: Bool = true) -> some View
}
```

```swift
public struct PanelChrome<Content: View, Actions: View>: View {
    public init(title: String,
                symbol: String,
                subtitle: String? = nil,
                @ViewBuilder content: () -> Content,
                @ViewBuilder actions: () -> Actions)

    /// Alt başlık metin yerine küçük bir görünüm (ör. oynatıcı simgesi + ad).
    /// Caption ölçeğinde, ikincil renkte ve tek satır çizilir. Asıl imzaya EKtir.
    public init(title: String,
                symbol: String,
                @ViewBuilder subtitleView: () -> some View,
                @ViewBuilder content: () -> Content,
                @ViewBuilder actions: () -> Actions)
}
```

Alt başlıkta simge taşıyan modül (Çalan: Spotify/Müzik'in gerçek uygulama simgesi)
`subtitleView` ile 16 pt simge + `Text` verir; simge `accessibilityHidden`, ad metin
olarak kalır ki başlık VoiceOver'da "Çalan, Spotify" okunsun.

## PeekStrip — kapalı hâldeki ipucu

```swift
public struct PeekStrip: View {
    /// Kenara yaslanmış ince şerit. Asla etkileşimli değil.
    public init(edge: ScreenEdge, symbol: String, tint: Color = .secondary, badge: String? = nil)
}

/// Şerit + çip iskeleti. Sembol yerine kapak ya da halka gösteren modüller bunu kullanır;
/// çipin içeriği kenara göre yatay/dikey dizilir. Kalınlık, yarıçap ve çip boyu her
/// modülde aynıdır.
public struct PeekStripLayout<Content: View>: View {
    public init(edge: ScreenEdge, tint: Color = .secondary, @ViewBuilder content: () -> Content)
}
```

Rozet her yerde `EdgelarkBadge`'dir. Agent HUD çipte 14 pt halkalar (aralık 4) gösterir.

## Tipografi

```swift
public extension Font {
    static let edgelarkPanelTitle: Font   // .system(.headline, design: .rounded)
    static let edgelarkRowTitle: Font     // .system(.body)
    static let edgelarkCaption: Font      // .system(.caption)
    static let edgelarkMono: Font         // .system(.caption, design: .monospaced)
}
```

Hardcoded `.system(size:)` yasak — yalnız semantik ölçekler.

## Erişilebilirlik

- Her `UsageRing` için `accessibilityValue` yüzde olarak verilir.
- Panel açıldığında VoiceOver odağı `PanelChrome` başlığına taşınır.
- `@Environment(\.accessibilityReduceMotion)` ve `\.accessibilityReduceTransparency`
  DesignSystem içinde okunur; modüller bunu tekrar kontrol etmez.
