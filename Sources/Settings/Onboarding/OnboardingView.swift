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
            title: String(localized: "Perch'e Hoş Geldiniz"),
            description: String(localized: "Araçlarınız ekranın kenarlarında durur; imleci kenara götürünce açılır. Notlar ve agent'lar hangi projede olduğunuzu bilir.")
        ) {
            EdgeSystemIllustration()
                .frame(width: 240, height: 150)
                .accessibilityHidden(true)
        }
    }

    private var accessibility: some View {
        StepLayout(
            title: String(localized: "Erişilebilirlik İzni"),
            description: String(localized: "İmleç kenara gelince paneli açmak ve öndeki pencerenin başlığından projeyi anlamak için gerekir. Tuş vuruşlarınız okunmaz.")
        ) {
            StepSymbol(name: "accessibility")
        } trailing: {
            StatusBadge(
                granted: accessibilityGranted,
                text: accessibilityGranted
                    ? String(localized: "Verildi")
                    : String(localized: "Henüz verilmedi")
            )
        }
    }

    private var edges: some View {
        StepLayout(
            title: String(localized: "Kenarları Seçin"),
            description: String(localized: "Varsayılan yerleşim budur; bir slota tıklayıp modülü değiştirebilirsiniz. Ayarlar › Kenarlar'dan her zaman düzenlenir.")
        ) {
            ZoneMapView(model: model, style: .compact)
        }
    }

    private var ready: some View {
        StepLayout(
            title: String(localized: "Hazır"),
            description: readyDescription
        ) {
            StepSymbol(name: "checkmark.circle")
        }
    }

    /// Modüllerin gerçekten durduğu kenarları söyleyen iki cümle.
    private var readyDescription: String {
        let placements = [ModuleID.notes, .agentHUD].compactMap { id -> String? in
            guard let zone = model.zone(for: id), let module = model.descriptor(for: id) else { return nil }
            return String(localized: "\(module.title) için \(zone.localizedTitle.lowercased())")
        }
        let first = placements.isEmpty
            ? String(localized: "İmleci ekranın kenarına götürün; modülleriniz orada.")
            : String(localized: "İmleci kenara götürün: \(placements.joined(separator: ", ")).")
        return first + " " + String(localized: "Panele tıklayınca sabitlenir; Escape ile kapanır.")
    }

    // MARK: Alt çubuk

    private var footer: some View {
        HStack(spacing: Metrics.grid) {
            StepDots(current: step)

            Spacer()

            switch step {
            case .welcome:
                primaryButton(String(localized: "Başla")) { advance() }
            case .accessibility:
                if accessibilityGranted {
                    primaryButton(String(localized: "Devam")) { advance() }
                } else {
                    secondaryButton(String(localized: "Sonra")) { advance() }
                    primaryButton(String(localized: "İzin Ver…")) { requestAccessibility() }
                }
            case .edges:
                primaryButton(String(localized: "Devam")) { advance() }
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
        .accessibilityLabel(String(localized: "Adım \(current.ordinal) / \(OnboardingStep.allCases.count)"))
    }
}

/// Kenar sisteminin çizimi: ekranı temsil eden yuvarlak dikdörtgen ve dört kenarın
/// ortasında accent renkli ipucu şeritleri. Resim dosyası yok.
private struct EdgeSystemIllustration: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(.quaternary)
            .strokeBorder(.separator, lineWidth: 1)
            .overlay(alignment: .top) { horizontalStrip.padding(.top, Metrics.grid / 2) }
            .overlay(alignment: .bottom) { horizontalStrip.padding(.bottom, Metrics.grid / 2) }
            .overlay(alignment: .leading) { verticalStrip.padding(.leading, Metrics.grid / 2) }
            .overlay(alignment: .trailing) { verticalStrip.padding(.trailing, Metrics.grid / 2) }
    }

    private var horizontalStrip: some View {
        Capsule()
            .fill(.tint)
            .frame(width: Metrics.peekLength, height: Metrics.peekThickness)
    }

    private var verticalStrip: some View {
        Capsule()
            .fill(.tint)
            .frame(width: Metrics.peekThickness, height: Metrics.peekLength)
    }
}

// MARK: - Önizleme

#if DEBUG
#Preview("Onboarding") {
    OnboardingView(model: .preview) {}
}

#Preview("Onboarding — Kenarlar") {
    OnboardingView(model: .preview, initialStep: .edges) {}
}
#endif
