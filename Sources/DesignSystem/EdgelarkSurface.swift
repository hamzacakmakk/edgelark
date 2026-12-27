import AppKit
import SwiftUI

/// Yüzeyin yükseltisi: gölgesinin ne kadar geniş olduğu ve ne kadar uzağa düştüğü.
///
/// İki basamak yetiyor — ekrandan ayrılan panel ve kenarda duran küçük çip.
public enum EdgelarkElevation: Sendable {
    /// Açık panel; ekrandan belirgin biçimde ayrılır.
    case panel
    /// Peek çipi gibi küçük kutular.
    case chip

    /// Gölge ölçülerinin çarpanı. 24 pt'lik çipe panel gölgesi vurulunca gölge
    /// kutudan büyük kalıyor ve kenarda leke gibi duruyordu; çip yarı yükseklikte.
    var shadowScale: CGFloat { self == .panel ? 1 : 0.5 }
}

/// Edgelark'ın tek cam katmanı. Panel, peek şeridi ve açılır kartlar bunun içine girer.
///
/// Üç görsel yol vardır ve üçü de aynı köşe yarıçapını, aynı saç teli kenarını ve
/// aynı gölgeyi üretir — yalnız dolgu değişir:
///
/// - macOS 26+: SwiftUI `.glassEffect(...)` (Liquid Glass). Asıl yol budur;
///   diğer ikisi aynı geometriyi taklit eder.
/// - macOS 15: `NSVisualEffectView` `.hudWindow` / `.behindWindow` fallback.
/// - Reduce Transparency açık: opak `windowBackgroundColor` dolgusu.
///
/// Erişilebilirlik kontrolü burada yapılır; modüller Reduce Transparency'yi
/// bir daha sorgulamaz. Kenar bilgisi `\.edgelarkScreenEdge` ortamından okunur:
/// gölge her zaman ekranın içine düşer.
public struct EdgelarkSurface<Content: View>: View {
    private let cornerRadius: CGFloat
    private let tint: Color?
    private let elevation: EdgelarkElevation
    private let content: Content

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.edgelarkScreenEdge) private var edge

    /// - Parameters:
    ///   - cornerRadius: Dış köşe yarıçapı. İç elemanlar `Metrics.cornerInner` kullanır.
    ///   - tint: Cam üzerine bindirilen isteğe bağlı renk; `nil` ise nötr cam.
    ///   - elevation: Gölgenin ağırlığı. Küçük kutular `.chip` verir.
    ///   - content: Yüzeyin içeriği. Kendi iç boşluğunu kendisi verir.
    public init(
        cornerRadius: CGFloat = Metrics.cornerOuter,
        tint: Color? = nil,
        elevation: EdgelarkElevation = .panel,
        @ViewBuilder content: () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.tint = tint
        self.elevation = elevation
        self.content = content()
    }

    public var body: some View {
        filled
            .clipShape(shape)
            .overlay { shape.strokeBorder(border, lineWidth: borderWidth) }
            .background { shadowed }
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    @ViewBuilder private var filled: some View {
        if reduceTransparency {
            content.background {
                shape
                    .fill(Color(nsColor: .windowBackgroundColor))
                    .overlay { shape.fill(tint ?? .clear) }
            }
        } else if #available(macOS 26, *) {
            content.glassEffect(.regular.tint(tint), in: shape)
        } else {
            content.background {
                VisualEffectBackdrop()
                    .overlay { shape.fill((tint ?? .clear).opacity(SurfaceInk.fallbackTint)) }
            }
        }
    }

    // MARK: - Kenar

    /// Saç teli kenar: üst ucunda ışık, alt ucunda ayırıcı rengi.
    ///
    /// Tek renk kenar camı düz bir kartona çeviriyordu — macOS 26'nın cam kenarı
    /// ışığı üstten alır ve aşağı inerken söner.
    ///
    /// Parlama yalnız gerçekten cam olan yolda çizilir. Opak yüzeyde (Reduce
    /// Transparency) beyaz uç, açık temada arka planla aynı renge geliyor ve
    /// panelin üst kenarı kayboluyordu; Increase Contrast'ta da kenarın işi süs
    /// değil, sınırı belli etmek. İki durumda da düz ayırıcı rengi kalır.
    private var border: AnyShapeStyle {
        guard !reduceTransparency, contrast != .increased else {
            return AnyShapeStyle(Color(nsColor: .separatorColor))
        }
        return AnyShapeStyle(
            LinearGradient(
                colors: [
                    Color.white.opacity(colorScheme == .dark ? SurfaceInk.rimDark : SurfaceInk.rimLight),
                    Color(nsColor: .separatorColor),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private var borderWidth: CGFloat {
        contrast == .increased ? Metrics.hairlineStrong : Metrics.hairline
    }

    // MARK: - Gölge

    /// Gölge camı rasterize etmeden yuvarlak şekilden üretilir; cam görünümünün
    /// üstüne `.shadow` uygulamak sınırlayıcı dikdörtgenin gölgesini çiziyordu.
    ///
    /// İki katman bindirilir: dar ve koyu **temas** gölgesi yüzeyin kenarını arka
    /// plandan ayırır, geniş ve soluk **ortam** gölgesi derinliği verir. Tek
    /// katmanla ya bulanık bir hale ya da sert bir çerçeve çıkıyordu.
    private var shadowed: some View {
        shape
            .fill(Color.black.opacity(SurfaceInk.shadowCarrier))
            .shadow(
                color: shadowColor(SurfaceInk.contactOpacity),
                radius: Metrics.shadowContact * elevation.shadowScale
            )
            .shadow(
                color: shadowColor(SurfaceInk.ambientOpacity),
                radius: Metrics.shadowAmbient * elevation.shadowScale,
                x: shadowOffset.width,
                y: shadowOffset.height
            )
    }

    /// Ortam gölgesi her zaman ekranın *içine* kaçar.
    ///
    /// Panel kenara yapışık durduğu ve pencere tam panel boyunda olduğu için
    /// dışarı düşen gölge pencere sınırında kırpılıyor, yani hiç görünmüyordu.
    /// Işık kaynağı olarak ekranın kendisini sayıyoruz: gölge içeri düşünce
    /// panel gerçekten kenardan kalkmış gibi duruyor.
    private var shadowOffset: CGSize {
        let depth = Metrics.shadowDepth * elevation.shadowScale
        switch edge {
        case .top: return CGSize(width: 0, height: depth)
        case .bottom: return CGSize(width: 0, height: -depth)
        case .leading: return CGSize(width: depth, height: 0)
        case .trailing: return CGSize(width: -depth, height: 0)
        }
    }

    private func shadowColor(_ opacity: Double) -> Color {
        Color(nsColor: .shadowColor).opacity(opacity)
    }
}

/// Cam kenarının ve gölgesinin ışık değerleri.
///
/// Genel tiplerde saklanan `static let` tanımlanamadığı için ayrı bir isim
/// alanında durur; yoksa hepsi `EdgelarkSurface`'ın içinde olurdu.
enum SurfaceInk {
    /// Kenarın üst ucundaki parlama, koyu temada: cam ince bir ışık şeridiyle biter.
    static let rimDark: Double = 0.22

    /// Aynı parlama açık temada daha güçlü — arka plan zaten açık olduğu için
    /// soluk beyaz görünmüyor.
    static let rimLight: Double = 0.5

    /// Temas gölgesinin opaklığı.
    static let contactOpacity: Double = 0.12

    /// Ortam gölgesinin opaklığı.
    static let ambientOpacity: Double = 0.2

    /// Gölgeyi taşıyan şeklin dolgusu. Tamamen saydam bir şekil gölge üretmiyor,
    /// bu yüzden görünmeyecek kadar az opak bir dolgu veriliyor.
    static let shadowCarrier: Double = 0.001

    /// macOS 15 fallback'inde tint'in cam üstündeki payı.
    static let fallbackTint: Double = 0.18

    /// Peek şeridinin uçlarındaki sönme. Şerit ekran kenarında sürekli durduğu
    /// için uçları kesik bitince göz takılıyordu; uçlar sönünce kenara karışıyor.
    static let peekFade: Double = 0.2

    /// Koşan bir iş varken şerit boyunca gezinen parlaklığın tepe opaklığı.
    /// Taban gradyanın üstünde okunur ama dikkat çalmaz.
    static let peekSweep: Double = 0.9

    /// Şeridin ortasındaki en parlak nokta. Tam opak değil: her zaman ekranda
    /// duran bir çizgi dikkat çalmamalı.
    static let peekCore: Double = 0.85
}

public extension View {
    /// Yakın duran cam elemanları tek bir cam gövdesi gibi davranacak şekilde gruplar.
    ///
    /// macOS 26'da `GlassEffectContainer` (yani `NSGlassEffectContainerView`) davranışı:
    /// birbirine yaklaşan yüzeyler birleşir ve tek bir kırılma üretir. macOS 15'te
    /// gruplamanın karşılığı yoktur, görünüm olduğu gibi döner.
    func edgelarkGlassGroup(spacing: CGFloat = Metrics.grid) -> some View {
        EdgelarkGlassGroup(spacing: spacing) { self }
    }
}

/// `edgelarkGlassGroup(spacing:)` için sürüm ayrımını tek yerde tutan sarmalayıcı.
private struct EdgelarkGlassGroup<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        if #available(macOS 26, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

/// macOS 15 cam fallback'i: HUD malzemesi, pencere arkasını bulanıklaştırır.
///
/// `NSVisualEffectView` köşe yuvarlamayı kendi yapmaz; yarıçap ve gölge
/// `EdgelarkSurface` tarafında verilir ki iki yol birebir aynı geometriye otursun.
struct VisualEffectBackdrop: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.isEmphasized = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}
