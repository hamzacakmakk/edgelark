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

/// Onboarding penceresinin içeriği: 4 adım, altta ilerleme ve düğmeler.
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
                .padding(Metrics.gutter * 2)
                .id(step)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .trailing)))

            Divider()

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
        VStack(spacing: Metrics.gutter) {
            EdgeSystemIllustration()
                .frame(width: Metrics.grid * 28, height: Metrics.grid * 18)
                .accessibilityHidden(true)

            Text(String(localized: "Perch'e hoş geldiniz"))
                .font(.title.weight(.semibold))

            VStack(alignment: .leading, spacing: Metrics.grid) {
                Label(String(localized: "Araçlarınız ekranın kenarlarına tüner; imleci kenara götürünce açılır."), systemImage: "rectangle.inset.filled")
                Label(String(localized: "Hangi projede olduğunuzu bilir; notlar ve agent'lar o projeye göre değişir."), systemImage: "point.3.connected.trianglepath.dotted")
                Label(String(localized: "Notlarınız kendi klasörünüzde düz metin olarak durur."), systemImage: "doc.text")
            }
            .labelStyle(OnboardingLabelStyle())
        }
    }

    private var accessibility: some View {
        VStack(spacing: Metrics.gutter) {
            Image(systemName: "hand.raised")
                .symbolRenderingMode(.hierarchical)
                .font(.largeTitle)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)

            Text(String(localized: "Erişilebilirlik izni"))
                .font(.title.weight(.semibold))

            Text(String(localized: "Perch bu izni iki şey için ister: imleç ekran kenarına gelince paneli açmak ve öndeki pencerenin başlığından hangi projede olduğunuzu anlamak. Tuş vuruşlarınızı okumaz."))
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: Metrics.grid * 52)

            StatusBadge(
                granted: accessibilityGranted,
                text: accessibilityGranted
                    ? String(localized: "Verildi")
                    : String(localized: "Henüz verilmedi")
            )
        }
    }

    private var edges: some View {
        VStack(spacing: Metrics.gutter) {
            Text(String(localized: "Kenarları seçin"))
                .font(.title.weight(.semibold))

            Text(String(localized: "Varsayılan yerleşim budur. Bir slota tıklayıp modülü değiştirebilirsiniz; Ayarlar › Kenarlar'dan her zaman düzenlenir."))
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: Metrics.grid * 52)

            ZoneMapView(model: model, style: .compact)
        }
    }

    private var ready: some View {
        VStack(spacing: Metrics.gutter) {
            Image(systemName: "checkmark.circle")
                .symbolRenderingMode(.hierarchical)
                .font(.largeTitle)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)

            Text(String(localized: "Hazır"))
                .font(.title.weight(.semibold))

            VStack(alignment: .leading, spacing: Metrics.grid) {
                Label(tip(for: .notes, fallback: String(localized: "İmleci sol kenara götürün: notlarınız orada.")), systemImage: "note.text")
                Label(tip(for: .agentHUD, fallback: String(localized: "İmleci üst kenara götürün: agent'larınız ve limitleriniz orada.")), systemImage: "circle.hexagongrid")
                Label(String(localized: "Panele tıklayınca sabitlenir; Escape ile kapanır."), systemImage: "pin")
            }
            .labelStyle(OnboardingLabelStyle())
        }
    }

    /// Modülün gerçekten durduğu kenarı söyleyen ipucu; yerleşmemişse genel cümle.
    private func tip(for id: ModuleID, fallback: String) -> String {
        guard let zone = model.zone(for: id), let module = model.descriptor(for: id) else { return fallback }
        return String(localized: "İmleci \(zone.localizedTitle.lowercased()) bölgesine götürün: \(module.title) orada.")
    }

    // MARK: Alt çubuk

    private var footer: some View {
        HStack(spacing: Metrics.grid) {
            Text(String(localized: "Adım \(step.ordinal) / \(OnboardingStep.allCases.count)"))
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer()

            switch step {
            case .welcome:
                primaryButton(String(localized: "Başla")) { advance() }
            case .accessibility:
                if accessibilityGranted {
                    primaryButton(String(localized: "Devam")) { advance() }
                } else {
                    Button(String(localized: "Sonra")) { advance() }
                    primaryButton(String(localized: "İzin Ver")) { requestAccessibility() }
                }
            case .edges:
                primaryButton(String(localized: "Bu İyi")) { advance() }
            case .ready:
                primaryButton(String(localized: "Bitti")) { onFinish() }
            }
        }
    }

    private func primaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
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

// MARK: - Yardımcılar

/// Simge sabit genişlikte, metin sarılır.
private struct OnboardingLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.grid) {
            configuration.icon
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.tint)
                .frame(width: Metrics.grid * 3)
            configuration.title
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Kenar sisteminin çizimi: ekran, kenarlardaki ipucu şeritleri ve sol kenarda açık
/// bir panel. Resim dosyası yok; tamamı şekil ve semantik renk.
private struct EdgeSystemIllustration: View {
    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let strip = CGSize(width: Metrics.peekLength * 0.6, height: Metrics.peekThickness)
            ZStack {
                RoundedRectangle(cornerRadius: Metrics.cornerInner, style: .continuous)
                    .fill(.quaternary)
                    .strokeBorder(.separator, lineWidth: 1)

                // Kenar ortalarındaki şeritler.
                Capsule().fill(.tint)
                    .frame(width: strip.width, height: strip.height)
                    .position(x: size.width / 2, y: strip.height)
                Capsule().fill(.tint)
                    .frame(width: strip.width, height: strip.height)
                    .position(x: size.width / 2, y: size.height - strip.height)
                Capsule().fill(.tint)
                    .frame(width: strip.height, height: strip.width)
                    .position(x: size.width - strip.height, y: size.height / 2)

                // Köşe noktaları.
                ForEach(0..<4, id: \.self) { index in
                    Circle().fill(.tint.opacity(0.6))
                        .frame(width: strip.height, height: strip.height)
                        .position(
                            x: index % 2 == 0 ? Metrics.grid : size.width - Metrics.grid,
                            y: index < 2 ? Metrics.grid : size.height - Metrics.grid
                        )
                }

                // Sol kenarda açık panel.
                RoundedRectangle(cornerRadius: Metrics.grid, style: .continuous)
                    .fill(.background)
                    .shadow(color: .black.opacity(0.12), radius: Metrics.grid / 2, y: 1)
                    .overlay(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: Metrics.grid / 2) {
                            Capsule().fill(.secondary).frame(width: size.width * 0.18, height: 3)
                            Capsule().fill(.tertiary).frame(width: size.width * 0.26, height: 3)
                            Capsule().fill(.tertiary).frame(width: size.width * 0.22, height: 3)
                        }
                        .padding(Metrics.grid)
                    }
                    .frame(width: size.width * 0.36, height: size.height * 0.6)
                    .position(x: size.width * 0.2, y: size.height / 2)
            }
        }
    }
}

// MARK: - Önizleme

#if DEBUG
#Preview("Onboarding") {
    OnboardingView(model: .preview) {}
}
#endif
