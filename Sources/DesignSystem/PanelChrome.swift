import SwiftUI

/// Panel iskeleti: başlık, içerik ve alt eylem çubuğu. Her modülün `expandedView`'ı
/// bunun içine sarılır.
///
/// `PanelChrome` cam yüzeyi kendisi kurar (`PerchSurface`) — Shell paneli ikinci bir
/// yüzeyle sarmalamaz.
///
/// Kenar farkındalığı: bileşen bağlı olduğu kenarı `\.perchScreenEdge` ortamından
/// okur. Başlık her zaman panelin yapıştığı kenara en yakın tarafta durur, bu yüzden
/// alt kenara bağlı panelde yığın ters çevrilir. Yan kenarlarda eylem çubuğu o kenara
/// doğru hizalanır.
public struct PanelChrome<Content: View, Actions: View>: View {
    private let title: String
    private let symbol: String
    private let subtitle: String?
    /// Metin yerine küçük bir görünüm (ör. oynatıcı simgesi + ad). Verilmişse
    /// `subtitle` metni çizilmez.
    private let subtitleView: AnyView?
    /// Verilirse başlığın solundaki SF Symbol yerine çizilir (ör. oynatıcının simgesi).
    private let iconView: AnyView?
    private let content: Content
    private let actions: Actions

    @Environment(\.perchScreenEdge) private var edge
    @AccessibilityFocusState private var titleFocused: Bool

    /// - Parameters:
    ///   - title: Panel başlığı; panel açıldığında VoiceOver odağı buraya taşınır.
    ///   - symbol: Başlığın solundaki SF Symbol adı.
    ///   - subtitle: Başlığın altındaki bağlam satırı — genelde aktif proje.
    ///   - content: Panelin gövdesi.
    ///   - actions: Alt eylem çubuğu. Boşsa çubuk ve ayırıcısı hiç çizilmez.
    public init(
        title: String,
        symbol: String,
        subtitle: String? = nil,
        @ViewBuilder content: () -> Content,
        @ViewBuilder actions: () -> Actions
    ) {
        self.title = title
        self.symbol = symbol
        self.subtitle = subtitle
        self.subtitleView = nil
        self.iconView = nil
        self.content = content()
        self.actions = actions()
    }

    /// Alt başlık olarak metin yerine küçük bir görünüm alan biçim — örneğin
    /// Çalan panelinde oynatıcının simgesi + adı. Görünüm caption ölçeğinde ve
    /// ikincil renkte çizilir; tek satır kalır. Sözleşmedeki asıl imzaya **ek**tir.
    ///
    /// - Parameters:
    ///   - title: Panel başlığı.
    ///   - symbol: Başlığın solundaki SF Symbol adı.
    ///   - subtitleView: Başlığın altındaki bağlam satırı; genelde bir `HStack`.
    ///   - content: Panelin gövdesi.
    ///   - actions: Alt eylem çubuğu.
    public init(
        title: String,
        symbol: String,
        @ViewBuilder subtitleView: () -> some View,
        @ViewBuilder content: () -> Content,
        @ViewBuilder actions: () -> Actions
    ) {
        self.title = title
        self.symbol = symbol
        self.subtitle = nil
        self.subtitleView = AnyView(subtitleView())
        self.iconView = nil
        self.content = content()
        self.actions = actions()
    }

    /// Başlık simgesi olarak SF Symbol yerine özel bir görünüm alan biçim — Çalan
    /// panelinde oynatıcının gerçek uygulama simgesi. 20×20 pt'ye sığdırılır.
    /// Sözleşmedeki asıl imzaya **ek**tir.
    public init(
        title: String,
        symbol: String,
        @ViewBuilder icon: () -> some View,
        @ViewBuilder subtitleView: () -> some View,
        @ViewBuilder content: () -> Content,
        @ViewBuilder actions: () -> Actions
    ) {
        self.title = title
        self.symbol = symbol
        self.subtitle = nil
        self.subtitleView = AnyView(subtitleView())
        self.iconView = AnyView(icon())
        self.content = content()
        self.actions = actions()
    }

    public var body: some View {
        PerchSurface {
            VStack(spacing: 0) {
                if isMirrored {
                    if hasActions {
                        actionRow
                        Divider()
                    }
                    contentSection
                    Divider()
                    header
                } else {
                    header
                    Divider()
                    contentSection
                    if hasActions {
                        Divider()
                        actionRow
                    }
                }
            }
        }
        .onAppear { titleFocused = true }
    }

    // MARK: - Bölümler

    private var header: some View {
        HStack(spacing: Metrics.grid) {
            if let iconView {
                iconView
                    .frame(width: 20, height: 20)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: symbol)
                    .symbolRenderingMode(.hierarchical)
                    .font(.perchPanelTitle)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: Metrics.grid / 4) {
                Text(title)
                    .font(.perchPanelTitle)
                    .foregroundStyle(.primary)
                if let subtitleView {
                    subtitleView
                        .font(.perchCaption)
                        .foregroundStyle(.secondary)
                } else if let subtitle {
                    Text(subtitle)
                        .font(.perchCaption)
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, Metrics.gutter)
        .padding(.vertical, Metrics.grid + Metrics.grid / 2)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityFocused($titleFocused)
    }

    private var contentSection: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Metrics.gutter)
            .padding(.vertical, Metrics.grid + Metrics.grid / 2)
    }

    /// Eylem çubuğu: yalnız `.borderless` düğmeler; metin mesajları caption.
    /// Düğme metni satır ölçeğindedir, mesajlar kendi caption'ını verir.
    private var actionRow: some View {
        HStack(spacing: Metrics.grid * 1.5) { actions }
            .buttonStyle(.borderless)
            .foregroundStyle(.primary)
            .font(.perchRowTitle)
            .frame(maxWidth: .infinity, minHeight: Metrics.actionBar, alignment: actionsAlignment)
            .padding(.horizontal, Metrics.gutter)
            .padding(.vertical, Metrics.grid / 2)
    }

    // MARK: - Kenar davranışı

    /// Alt kenara yapışan panelde başlık aşağıda kalır ki kenara en yakın parça olsun.
    private var isMirrored: Bool { edge == .bottom }

    private var actionsAlignment: Alignment {
        switch edge {
        case .leading: .leading
        case .trailing, .top, .bottom: .trailing
        }
    }

    private var hasActions: Bool { Actions.self != EmptyView.self }
}

public extension PanelChrome where Actions == EmptyView {
    /// Alt eylem çubuğu olmayan panel. Sözleşmedeki asıl imzanın kolaylık biçimidir.
    init(
        title: String,
        symbol: String,
        subtitle: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.init(title: title, symbol: symbol, subtitle: subtitle, content: content) { EmptyView() }
    }

    /// Alt eylem çubuğu olmayan, alt başlığı görünüm olan panel.
    init(
        title: String,
        symbol: String,
        @ViewBuilder subtitleView: () -> some View,
        @ViewBuilder content: () -> Content
    ) {
        self.init(title: title, symbol: symbol, subtitleView: subtitleView, content: content) { EmptyView() }
    }
}

public extension View {
    /// Eylem çubuğundaki birincil düğme: yine `.borderless`, ama accent renkte ve
    /// yarı kalın. `enabled` `false` ise sıradan düğme gibi kalır (ör. planlanan
    /// süre dolmadan "Bitir").
    func perchPrimaryAction(_ enabled: Bool = true) -> some View {
        modifier(PerchPrimaryActionModifier(enabled: enabled))
    }
}

private struct PerchPrimaryActionModifier: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        content
            .buttonStyle(.borderless)
            .foregroundStyle(enabled ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
            .fontWeight(enabled ? .semibold : .regular)
    }
}
