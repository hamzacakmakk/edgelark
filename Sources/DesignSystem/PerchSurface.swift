import AppKit
import SwiftUI

/// Perch'in tek cam katmanı. Panel, peek şeridi ve açılır kartlar bunun içine girer.
///
/// Üç görsel yol vardır ve üçü de aynı köşe yarıçapını, aynı saç teli kenarını ve
/// aynı gölgeyi üretir — yalnız dolgu değişir:
///
/// - macOS 26+: SwiftUI `.glassEffect(...)` (Liquid Glass).
/// - macOS 15: `NSVisualEffectView` `.hudWindow` / `.behindWindow` fallback.
/// - Reduce Transparency açık: opak `windowBackgroundColor` dolgusu.
///
/// Erişilebilirlik kontrolü burada yapılır; modüller Reduce Transparency'yi
/// bir daha sorgulamaz.
public struct PerchSurface<Content: View>: View {
    private let cornerRadius: CGFloat
    private let tint: Color?
    private let content: Content

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    /// - Parameters:
    ///   - cornerRadius: Dış köşe yarıçapı. İç elemanlar `Metrics.cornerInner` kullanır.
    ///   - tint: Cam üzerine bindirilen isteğe bağlı renk; `nil` ise nötr cam.
    ///   - content: Yüzeyin içeriği. Kendi iç boşluğunu kendisi verir.
    public init(
        cornerRadius: CGFloat = Metrics.cornerOuter,
        tint: Color? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.tint = tint
        self.content = content()
    }

    public var body: some View {
        filled
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: Metrics.hairline)
            }
            // Gölge, camı rasterize etmeden yuvarlak şekilden üretilir; cam görünümünün
            // üstüne `.shadow` uygulamak sınırlayıcı dikdörtgenin gölgesini çiziyordu.
            .background {
                shape
                    .fill(Color.black.opacity(0.001))
                    .shadow(color: Color(nsColor: .shadowColor).opacity(0.22), radius: 12, y: 4)
            }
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
                    .overlay { shape.fill((tint ?? .clear).opacity(0.18)) }
            }
        }
    }
}

public extension View {
    /// Yakın duran cam elemanları tek bir cam gövdesi gibi davranacak şekilde gruplar.
    ///
    /// macOS 26'da `GlassEffectContainer` (yani `NSGlassEffectContainerView`) davranışı:
    /// birbirine yaklaşan yüzeyler birleşir ve tek bir kırılma üretir. macOS 15'te
    /// gruplamanın karşılığı yoktur, görünüm olduğu gibi döner.
    func perchGlassGroup(spacing: CGFloat = Metrics.grid) -> some View {
        PerchGlassGroup(spacing: spacing) { self }
    }
}

/// `perchGlassGroup(spacing:)` için sürüm ayrımını tek yerde tutan sarmalayıcı.
private struct PerchGlassGroup<Content: View>: View {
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
/// `PerchSurface` tarafında verilir ki iki yol birebir aynı geometriye otursun.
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
