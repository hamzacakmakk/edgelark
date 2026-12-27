import SwiftUI

// MARK: - İçerik

/// Modülün boş dururken ne yaptığını söyleyen durum satırı.
///
/// ``isLive`` sözleşmedir: yalnız izleyici **gerçekten** çalışıyorken `true`
/// olur. Kullanıcı "izliyor" yazısını görünce beklemeye başlar; boşuna
/// beklememesi için bu bayrak izleyicinin gerçek hâlinden okunur, tercihten
/// ya da temenniden değil.
nonisolated public struct EdgelarkEmptyStateStatus: Equatable, Sendable {
    /// Kısa durum metni — "İzliyor", "İzleme kapalı".
    public let text: String
    /// İzleyici çalışıyor mu? Yalnız `true` iken canlılık noktası çizilir.
    public let isLive: Bool

    public init(_ text: String, isLive: Bool) {
        self.text = text
        self.isLive = isLive
    }
}

/// Kullanıcıya ne yapacağını söyleyen tek satır; gerekiyorsa başında tuş rozeti.
///
/// Tek satır bilinçli: boş panelde okunacak şey ne kadar azsa, yapılacak şey o
/// kadar belli oluyor.
nonisolated public struct EdgelarkEmptyStateHint: Equatable, Sendable {
    /// Rozette gösterilen kısayol — "⌘C", "⌘⇧4". Kısayol yoksa `nil`.
    public let keys: String?
    /// Rozetin yanındaki kısa yönerge.
    public let text: String

    public init(_ text: String, keys: String? = nil) {
        self.keys = keys
        self.text = text
    }
}

/// Bir boş durumun bütün metinleri.
///
/// Saf değer tipi: hangi cümlenin yazılacağına modüller karar verir, görünüm
/// yalnız çizer. Karar görünümden ayrı durduğu için test edilebilir — özellikle
/// "izliyor" iddiasının nerede çıkıp nerede çıkmadığı.
nonisolated public struct EdgelarkEmptyStateContent: Equatable, Sendable {
    public let title: String
    public let symbol: String
    public let description: String?
    public let status: EdgelarkEmptyStateStatus?
    public let hint: EdgelarkEmptyStateHint?

    /// - Parameters:
    ///   - title: Tek satırlık başlık.
    ///   - symbol: SF Symbol adı.
    ///   - description: Bir–iki satır açıklama.
    ///   - status: Canlılık satırı; modül hiçbir şey izlemiyorsa `nil`.
    ///   - hint: "Şunu yap" satırı.
    public init(
        title: String,
        symbol: String,
        description: String? = nil,
        status: EdgelarkEmptyStateStatus? = nil,
        hint: EdgelarkEmptyStateHint? = nil
    ) {
        self.title = title
        self.symbol = symbol
        self.description = description
        self.status = status
        self.hint = hint
    }
}

// MARK: - Görünüm

/// Panel boş durumu: simge + başlık + canlılık satırı + açıklama + ipucu + tek düğme.
///
/// `ContentUnavailableView`'ın panel ölçeğine indirilmiş hâli: başlık satır
/// ölçeğinde, gerisi caption. Panel yine içeriği kadar kalır; boş durum paneli
/// şişirmez.
///
/// Boş panel kullanıcıya "bu ne işe yarıyor" dedirtmemeli: modül izliyorsa bunu
/// söyler, neyi beklediğini yazar ve tek bir hareketi işaret eder.
public struct EdgelarkEmptyState<Action: View>: View {
    private let content: EdgelarkEmptyStateContent
    private let action: Action

    /// Modülün ürettiği hazır içerikle.
    public init(_ content: EdgelarkEmptyStateContent, @ViewBuilder action: () -> Action) {
        self.content = content
        self.action = action()
    }

    /// - Parameters:
    ///   - title: Tek satırlık başlık.
    ///   - symbol: SF Symbol adı.
    ///   - description: İsteğe bağlı bir–iki satır açıklama.
    ///   - status: İsteğe bağlı canlılık satırı.
    ///   - hint: İsteğe bağlı "şunu yap" satırı.
    ///   - action: İsteğe bağlı tek düğme; `.borderless` ve accent renkte çizilir.
    public init(
        _ title: String,
        symbol: String,
        description: String? = nil,
        status: EdgelarkEmptyStateStatus? = nil,
        hint: EdgelarkEmptyStateHint? = nil,
        @ViewBuilder action: () -> Action
    ) {
        self.init(
            EdgelarkEmptyStateContent(
                title: title,
                symbol: symbol,
                description: description,
                status: status,
                hint: hint
            ),
            action: action
        )
    }

    public var body: some View {
        VStack(spacing: Metrics.grid / 2) {
            Image(systemName: content.symbol)
                .symbolRenderingMode(.hierarchical)
                .font(.title2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
                .padding(.bottom, Metrics.grid / 2)
            Text(content.title)
                .font(.edgelarkRowTitle.weight(.semibold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let status = content.status {
                StatusLine(status: status)
            }
            if let description = content.description {
                Text(description)
                    .font(.edgelarkCaption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let hint = content.hint {
                HintLine(hint: hint)
                    .padding(.top, Metrics.grid / 4)
            }
            action
                .buttonStyle(.borderless)
                .tint(.accentColor)
                .font(.edgelarkRowTitle)
                .padding(.top, Metrics.grid / 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Metrics.grid * 2)
        .accessibilityElement(children: .combine)
    }
}

public extension EdgelarkEmptyState where Action == EmptyView {
    /// Düğmesiz boş durum.
    init(
        _ title: String,
        symbol: String,
        description: String? = nil,
        status: EdgelarkEmptyStateStatus? = nil,
        hint: EdgelarkEmptyStateHint? = nil
    ) {
        self.init(title, symbol: symbol, description: description, status: status, hint: hint) { EmptyView() }
    }

    /// Modülün ürettiği hazır içerikle, düğmesiz.
    init(_ content: EdgelarkEmptyStateContent) {
        self.init(content) { EmptyView() }
    }
}

// MARK: - Parçalar

/// Canlılık satırı: nokta + kısa metin.
private struct StatusLine: View {
    let status: EdgelarkEmptyStateStatus

    var body: some View {
        HStack(spacing: Metrics.grid / 2) {
            LiveDot(isLive: status.isLive)
            Text(status.text)
                .font(.edgelarkCaption)
                .foregroundStyle(status.isLive ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Canlılık noktası. Yanıp sönmez: yavaşça solup geri parlar — "buradayım,
/// bekliyorum" demeye bu yetiyor, dikkat çalmaya çalışan bir işaret boş panelde
/// gürültüden başka bir şey değil. Reduce Motion'da hiç kıpırdamaz.
///
/// İzleyici çalışmıyorsa nokta sabit ve soluk: yeri korunur, iddia edilmez.
private struct LiveDot: View {
    let isLive: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false

    var body: some View {
        Circle()
            .fill(isLive ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
            .frame(width: Metrics.grid / 2 + Metrics.grid / 4, height: Metrics.grid / 2 + Metrics.grid / 4)
            .opacity(dim ? 0.4 : 1)
            .onAppear(perform: restart)
            .onChange(of: isLive) { _, _ in restart() }
            .accessibilityHidden(true)
    }

    /// Nefes `Motion` bandının dışında bilinçli duruyor: 300 ms'lik bir spring
    /// burada nabız gibi çarpardı; istenen şey sakin bir soluk alıp verme.
    private func restart() {
        guard isLive, !reduceMotion else {
            withAnimation(nil) { dim = false }
            return
        }
        dim = false
        withAnimation(.smooth(duration: 1.6).repeatForever(autoreverses: true)) { dim = true }
    }
}

/// İpucu satırı: tuş rozeti + tek cümle.
private struct HintLine: View {
    let hint: EdgelarkEmptyStateHint

    var body: some View {
        HStack(spacing: Metrics.grid / 2) {
            if let keys = hint.keys {
                KeyBadge(keys: keys)
            }
            Text(hint.text)
                .font(.edgelarkCaption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Tuş rozeti. Mono ölçek kısayolu cümleden ayırır; kullanıcı satırı okumadan
/// önce hangi tuşa basacağını görür.
private struct KeyBadge: View {
    let keys: String

    var body: some View {
        Text(keys)
            .font(.edgelarkMono)
            .foregroundStyle(.primary)
            .lineLimit(1)
            .padding(.horizontal, Metrics.grid / 2)
            .padding(.vertical, Metrics.grid / 8)
            .background(
                RoundedRectangle(cornerRadius: Metrics.grid / 2, style: .continuous)
                    .fill(.quaternary.opacity(0.6))
            )
    }
}
