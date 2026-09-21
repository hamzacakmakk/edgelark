# Perch DesignSystem — API sözleşmesi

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
    public static let hairline: CGFloat = 1 / 3
}
```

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
public struct PerchSurface<Content: View>: View {
    public init(cornerRadius: CGFloat = Metrics.cornerOuter,
                tint: Color? = nil,
                @ViewBuilder content: () -> Content)
}

public extension View {
    /// Yakın duran birden fazla cam eleman bu container içinde gruplanır
    /// (macOS 26'da NSGlassEffectContainerView davranışı).
    func perchGlassGroup(spacing: CGFloat = Metrics.grid) -> some View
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

## PerchRow — panel içi satır

System Settings satır dili: solda sembol + başlık, sağda değer.

```swift
public struct PerchRow<Trailing: View>: View {
    public init(_ title: String,
                symbol: String? = nil,
                subtitle: String? = nil,
                @ViewBuilder trailing: () -> Trailing)
}
```

## PanelChrome — panel iskeleti

Her modülün `expandedView`'ı bunun içine sarılır. Başlık, içerik, alt eylem çubuğu.

```swift
public struct PanelChrome<Content: View, Actions: View>: View {
    public init(title: String,
                symbol: String,
                subtitle: String? = nil,
                @ViewBuilder content: () -> Content,
                @ViewBuilder actions: () -> Actions)
}
```

## PeekStrip — kapalı hâldeki ipucu

```swift
public struct PeekStrip: View {
    /// Kenara yaslanmış ince şerit. Asla etkileşimli değil.
    public init(edge: ScreenEdge, symbol: String, tint: Color = .secondary, badge: String? = nil)
}
```

## Tipografi

```swift
public extension Font {
    static let perchPanelTitle: Font   // .system(.headline, design: .rounded)
    static let perchRowTitle: Font     // .system(.body)
    static let perchCaption: Font      // .system(.caption)
    static let perchMono: Font         // .system(.caption, design: .monospaced)
}
```

Hardcoded `.system(size:)` yasak — yalnız semantik ölçekler.

## Erişilebilirlik

- Her `UsageRing` için `accessibilityValue` yüzde olarak verilir.
- Panel açıldığında VoiceOver odağı `PanelChrome` başlığına taşınır.
- `@Environment(\.accessibilityReduceMotion)` ve `\.accessibilityReduceTransparency`
  DesignSystem içinde okunur; modüller bunu tekrar kontrol etmez.
