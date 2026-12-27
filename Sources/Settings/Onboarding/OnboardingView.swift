import SwiftUI

// MARK: - Adımlar

/// İlk çalıştırma akışının adımları. Her adım tek konu, hepsi atlanabilir
/// (`PLAN.md` bölüm 5, madde 10 — toplu izin duvarı yok).
public enum OnboardingStep: Int, CaseIterable, Sendable {
    case welcome
    case accessibility
    case edges
    case ready

    /// Sıradaki adım; son adımda `nil`.
    public var next: OnboardingStep? {
        OnboardingStep(rawValue: rawValue + 1)
    }

    /// Kaçıncı adım (1'den başlar).
    public var ordinal: Int { rawValue + 1 }
}

// MARK: - Görünüm

/// Onboarding penceresinin içeriği: 4 adım, altta ilerleme noktaları ve düğmeler.
///
/// Her adım aynı iskelet: üstte görsel, `title` başlık, en fazla iki cümlelik
/// `body` açıklama. Alt çubukta solda 4 nokta, sağda birincil düğme
/// (`.borderedProminent`) ve varsa solunda ikincil (`.bordered`). Adım geçişi
/// Reduce Motion açıkken yalnız fade.
public struct OnboardingView: View {
    private let model: SettingsModel
    private let onFinish: () -> Void

    @State private var step: OnboardingStep = .welcome
    @State private var accessibilityGranted = AccessibilityPermission.isTrusted
    @State private var cancelAccessibilityWatch: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// - Parameters:
    ///   - model: Kenar haritası için ayar modeli.
    ///   - initialStep: Açılışta gösterilecek adım; önizleme ve görsel testler için.
    ///   - onFinish: "Bitti" ya da son adımdan çıkışta çağrılır; pencereyi kapatır.
    public init(
        model: SettingsModel,
        initialStep: OnboardingStep = .welcome,
        onFinish: @escaping () -> Void
    ) {
        self.model = model
        self.onFinish = onFinish
        _step = State(initialValue: initialStep)
    }

    public var body: some View {
        VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, Metrics.gutter * 2)
                .id(step)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .trailing)))

            footer
                .padding(Metrics.gutter)
        }
        .frame(width: OnboardingView.size.width, height: OnboardingView.size.height)
        .animation(Motion.adaptive(Motion.panel, reduceMotion: reduceMotion), value: step)
        .onDisappear { cancelAccessibilityWatch?() }
    }

    /// Pencerenin içerik boyutu.
    public static let size = CGSize(width: 560, height: 420)

    // MARK: İçerik

    @ViewBuilder
    private var content: some View {
        switch step {
        case .welcome: welcome
        case .accessibility: accessibility
        case .edges: edges
        case .ready: ready
        }
    }

    private var welcome: some View {
        StepLayout(
            title: String(localized: "Welcome to Edgelark"),
            description: String(localized: "Your tools sit at the edges of the screen and open when you push the pointer there. Notes and agents know which project you're in.")
        ) {
            EdgeSystemIllustration()
                .frame(width: 240, height: 150)
                .accessibilityHidden(true)
        }
    }

    private var accessibility: some View {
        StepLayout(
            title: String(localized: "Accessibility Access"),
            description: String(localized: "Needed to open panels when the pointer reaches an edge, and to tell your project from the front window's title. Your keystrokes are never read.")
        ) {
            StepSymbol(name: "accessibility")
        } trailing: {
            StatusBadge(
                granted: accessibilityGranted,
                text: accessibilityGranted
                    ? String(localized: "Granted")
                    : String(localized: "Not granted yet")
            )
        }
    }

    private var edges: some View {
        StepLayout(
            title: String(localized: "Choose Your Edges"),
            description: String(localized: "This is the default layout; click a slot to change its module. You can always edit it in Settings › Edges.")
        ) {
            ZoneMapView(model: model, style: .compact)
        }
    }

    private var ready: some View {
        StepLayout(
            title: String(localized: "Ready"),
            description: readyDescription
        ) {
            StepSymbol(name: "checkmark.circle")
        }
    }

    /// Modüllerin gerçekten durduğu kenarları söyleyen iki cümle.
    private var readyDescription: String {
        let placements = [ModuleID.notes, .agentHUD].compactMap { id -> String? in
            guard let zone = model.zone(for: id), let module = model.descriptor(for: id) else { return nil }
            return String(localized: "\(zone.localizedTitle.lowercased()) for \(module.title)")
        }
        let first = placements.isEmpty
            ? String(localized: "Push the pointer to the edge of the screen; your modules are there.")
            : String(localized: "Push the pointer to an edge: \(placements.joined(separator: ", ")).")
        return first + " " + String(localized: "Click a panel to pin it; Escape closes it.")
    }

    // MARK: Alt çubuk

    private var footer: some View {
        HStack(spacing: Metrics.grid) {
            StepDots(current: step)

            Spacer()

            switch step {
            case .welcome:
                primaryButton(String(localized: "Get Started")) { advance() }
            case .accessibility:
                if accessibilityGranted {
                    primaryButton(String(localized: "Continue")) { advance() }
                } else {
                    secondaryButton(String(localized: "Later")) { advance() }
                    primaryButton(String(localized: "Allow…")) { requestAccessibility() }
                }
            case .edges:
                primaryButton(String(localized: "Continue")) { advance() }
            case .ready:
                primaryButton(String(localized: "Done")) { onFinish() }
            }
        }
    }

    private func primaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
    }

    private func secondaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.bordered)
    }

    private func advance() {
        cancelAccessibilityWatch?()
        cancelAccessibilityWatch = nil
        if let next = step.next {
            step = next
        } else {
            onFinish()
        }
    }

    /// Sistem diyaloğunu açar ve izin verilene kadar yoklar; rozet canlı yeşile döner.
    private func requestAccessibility() {
        AccessibilityPermission.check(prompt: true)
        cancelAccessibilityWatch?()
        cancelAccessibilityWatch = AccessibilityPermission.waitForTrust {
            accessibilityGranted = true
        }
    }
}

// MARK: - Adım iskeleti

/// Üstte görsel, ortada başlık + açıklama, isteğe bağlı bir alt öğe. Hepsi ortalı.
private struct StepLayout<Visual: View, Trailing: View>: View {
    let title: String
    let description: String
    @ViewBuilder let visual: () -> Visual
    @ViewBuilder let trailing: () -> Trailing

    init(
        title: String,
        description: String,
        @ViewBuilder visual: @escaping () -> Visual,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
        self.title = title
        self.description = description
        self.visual = visual
        self.trailing = trailing
    }

    var body: some View {
        VStack(spacing: Metrics.gutter) {
            visual()

            VStack(spacing: Metrics.grid) {
                Text(title)
                    .font(.title.bold())
                Text(description)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 400)
            }

            trailing()
        }
    }
}

/// Adımın büyük sembolü: hiyerarşik, accent renkli.
private struct StepSymbol: View {
    let name: String

    var body: some View {
        Image(systemName: name)
            .symbolRenderingMode(.hierarchical)
            .font(.largeTitle)
            .imageScale(.large)
            .foregroundStyle(.tint)
            .frame(height: 64)
            .accessibilityHidden(true)
    }
}

/// İlerleme noktaları: 4 nokta, geçerli olan koyu.
private struct StepDots: View {
    let current: OnboardingStep

    var body: some View {
        HStack(spacing: Metrics.grid) {
            ForEach(OnboardingStep.allCases, id: \.rawValue) { step in
                Circle()
                    .fill(step == current ? AnyShapeStyle(.primary) : AnyShapeStyle(.quaternary))
                    .frame(width: Metrics.grid, height: Metrics.grid)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Step \(current.ordinal) of \(OnboardingStep.allCases.count)"))
    }
}

/// Karşılama çizimi: marka işaretinin büyük hâli — ekranı temsil eden yuvarlak
/// dikdörtgen, üst kenarına tünemiş kuş ve dört kenarda ipucu şeritleri. Marka rengi
/// burada serbest (`PLAN.md` §5.5); işaretin geometrisi `Scripts/render-icon.swift` ile
/// aynıdır (`docs/design/brand.md`). Resim dosyası yok.
private struct EdgeSystemIllustration: View {
    /// Marka gradyanı: gece mavisi → menekşe (ikon zemini).
    private static let night = Color(red: 0x1A / 255, green: 0x22 / 255, blue: 0x56 / 255)
    private static let violet = Color(red: 0x5A / 255, green: 0x3C / 255, blue: 0xC8 / 255)
    /// Kuş koyu pencere zemininde de seçilsin diye gradyanın açık ucu.
    private static let lilac = Color(red: 0x7B / 255, green: 0x61 / 255, blue: 0xFF / 255)

    private static let birdSize = CGSize(width: 84, height: 74)

    var body: some View {
        VStack(spacing: 0) {
            bird
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 36)
                // Ayaklar ekranın üst çizgisine basar.
                .padding(.bottom, -3)
                .zIndex(1)
            screen
        }
    }

    private var bird: some View {
        EdgelarkBirdShape()
            .fill(LinearGradient(colors: [Self.lilac, Self.violet], startPoint: .top, endPoint: .bottom))
            .overlay {
                // Göz: zemini gösteren küçük delik.
                GeometryReader { proxy in
                    Circle()
                        .frame(width: proxy.size.width * 0.06, height: proxy.size.width * 0.06)
                        .position(x: proxy.size.width * 0.755, y: proxy.size.height * 0.185)
                        .blendMode(.destinationOut)
                }
            }
            .compositingGroup()
            .frame(width: Self.birdSize.width, height: Self.birdSize.height)
    }

    private var screen: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(LinearGradient(colors: [Self.night, Self.violet], startPoint: .topLeading, endPoint: .bottomTrailing))
            .strokeBorder(.white.opacity(0.18), lineWidth: 1)
            .overlay(alignment: .top) { horizontalStrip.padding(.top, Metrics.grid / 2) }
            .overlay(alignment: .bottom) { horizontalStrip.padding(.bottom, Metrics.grid / 2) }
            .overlay(alignment: .leading) { verticalStrip.padding(.leading, Metrics.grid / 2) }
            .overlay(alignment: .trailing) { verticalStrip.padding(.trailing, Metrics.grid / 2) }
    }

    private var horizontalStrip: some View {
        Capsule()
            .fill(.white.opacity(0.7))
            .frame(width: Metrics.peekLength, height: Metrics.peekThickness)
    }

    private var verticalStrip: some View {
        Capsule()
            .fill(.white.opacity(0.7))
            .frame(width: Metrics.peekThickness, height: Metrics.peekLength)
    }
}

/// Marka kuşu: sağa bakan ötücü kuş, sivri kuyruk; ayakları çerçevenin alt kenarına değer.
/// Noktalar `Scripts/render-icon.swift` › `birdPath` ile birebir aynıdır.
private struct EdgelarkBirdShape: Shape {
    nonisolated func path(in rect: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        var path = Path()
        path.move(to: p(1.000, 0.285))
        path.addCurve(to: p(0.850, 0.330), control1: p(0.95, 0.31), control2: p(0.90, 0.33))
        path.addCurve(to: p(0.660, 0.800), control1: p(0.95, 0.47), control2: p(0.90, 0.76))
        path.addCurve(to: p(0.330, 0.735), control1: p(0.52, 0.84), control2: p(0.41, 0.80))
        path.addCurve(to: p(0.045, 0.905), control1: p(0.23, 0.80), control2: p(0.12, 0.88))
        path.addCurve(to: p(0.010, 0.835), control1: p(0.015, 0.915), control2: p(-0.005, 0.87))
        path.addCurve(to: p(0.500, 0.330), control1: p(0.15, 0.62), control2: p(0.30, 0.37))
        path.addCurve(to: p(0.705, 0.060), control1: p(0.52, 0.17), control2: p(0.60, 0.06))
        path.addCurve(to: p(0.870, 0.235), control1: p(0.80, 0.06), control2: p(0.865, 0.14))
        path.addCurve(to: p(1.000, 0.285), control1: p(0.91, 0.255), control2: p(0.96, 0.27))
        path.closeSubpath()
        let legWidth = rect.width * 0.05
        for x in [0.50, 0.62] as [CGFloat] {
            let top = p(x, 0.78)
            path.addRoundedRect(
                in: CGRect(x: top.x - legWidth / 2, y: top.y, width: legWidth, height: rect.maxY - top.y),
                cornerSize: CGSize(width: legWidth / 2, height: legWidth / 2)
            )
        }
        return path
    }
}

// MARK: - Önizleme

#if DEBUG
#Preview("Onboarding") {
    OnboardingView(model: .preview) {}
}

#Preview("Onboarding — Edges") {
    OnboardingView(model: .preview, initialStep: .edges) {}
}
#endif
