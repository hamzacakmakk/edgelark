import AppKit
import SwiftUI

// MARK: - Peek

/// Raf modülünün kapalıyken kenarda görünen ipucu şeridi.
///
/// Rozet öğe sayısıdır; raf boşken rozet yok. Ekranda rafa uygun bir sürükleme
/// sürüyorsa şerit accent renge döner — "buraya bırakabilirsin" ipucu.
///
/// Yeni bir ekran görüntüsü rafa girince çip `Motion.confirm` ile bir kez atar ve
/// 5 sn accent renkli "yeni" rozeti taşır (Reduce Motion'da nabız yerine fade).
public struct ShelfPeek: View {
    private let edge: ScreenEdge
    private let count: Int
    private let isDragActive: Bool
    private let showsNewBadge: Bool
    private let pulseToken: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bump = false

    public init(edge: ScreenEdge, count: Int, isDragActive: Bool, showsNewBadge: Bool = false, pulseToken: Int = 0) {
        self.edge = edge
        self.count = count
        self.isDragActive = isDragActive
        self.showsNewBadge = showsNewBadge
        self.pulseToken = pulseToken
    }

    public var body: some View {
        PeekStripLayout(edge: edge, tint: tint) {
            Image(systemName: isDragActive ? "tray.and.arrow.down" : "tray.full")
                .symbolRenderingMode(.hierarchical)
                .font(.perchCaption)
                .foregroundStyle(.secondary)
            if let badge {
                PerchBadge(badge, tint: isDragActive ? .accentColor : .secondary)
            }
            if showsNewBadge {
                PerchBadge("yeni", tint: .accentColor)
                    .transition(.opacity)
            }
        }
        .scaleEffect(bump ? 1.08 : 1)
        .animation(Motion.value, value: count)
        .animation(Motion.value, value: isDragActive)
        .animation(Motion.adaptive(Motion.value, reduceMotion: reduceMotion), value: showsNewBadge)
        .onChange(of: pulseToken) { _, _ in pulseOnce() }
    }

    private var tint: Color {
        isDragActive || showsNewBadge ? .accentColor : .secondary
    }

    /// Bir kez atar: `Motion.confirm` ile büyür, `Motion.value` ile yerine oturur.
    /// Reduce Motion'da ölçek değişmez; rozetin fade'i yeterli ipucudur.
    private func pulseOnce() {
        guard !reduceMotion else { return }
        withAnimation(Motion.confirm) { bump = true }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            withAnimation(Motion.value) { bump = false }
        }
    }

    private var badge: String? {
        guard count > 0 else { return nil }
        return count > 99 ? "99+" : "\(count)"
    }
}

// MARK: - Boş durum

/// Raf panelinin boş durum metinleri.
///
/// İki gerçek ayrı ayrı sorulur: izleyici kuruldu mu (``ShelfModule/isWatchingScreenshots``)
/// ve tercih açık mı (``ShelfModule/capturesScreenshots``). İkisi birden doğru
/// değilken ekran görüntüsü rafa düşmez — o hâlde "izliyor" yazmak yalan olur.
nonisolated public enum ShelfEmptyState {
    /// Raf boş.
    /// - Parameters:
    ///   - isWatchingScreenshots: Ekran görüntüsü klasörü izleniyor mu?
    ///   - capturesScreenshots: `shelf.capturesScreenshots` tercihi.
    public static func empty(isWatchingScreenshots: Bool, capturesScreenshots: Bool) -> PerchEmptyStateContent {
        let isCatchingScreenshots = isWatchingScreenshots && capturesScreenshots
        guard isCatchingScreenshots else {
            return PerchEmptyStateContent(
                title: String(localized: "Buraya sürükle"),
                symbol: "tray",
                description: String(localized: "Dosya, bağlantı, metin ya da görsel bırak; öğeler projeye göre ayrılır."),
                status: PerchEmptyStateStatus(String(localized: "Ekran görüntüsü izleme kapalı"), isLive: false),
                hint: PerchEmptyStateHint(String(localized: "panodakini rafa ekler"), keys: "⌘⇧V")
            )
        }
        return PerchEmptyStateContent(
            title: String(localized: "Buraya sürükle"),
            symbol: "tray",
            description: String(localized: "Dosya, bağlantı, metin ya da görsel bırak. Panodaki için ⌘⇧V."),
            status: PerchEmptyStateStatus(String(localized: "Ekran görüntülerini izliyor"), isLive: true),
            hint: PerchEmptyStateHint(String(localized: "aldığın ekran görüntüsü buraya düşer"), keys: "⌘⇧4")
        )
    }
}

// MARK: - Panel

/// Raf panelinin tamamı: başlık, bölümlü liste (aktif proje / Genel), eylem çubuğu.
/// Panelin tamamı bırakma hedefidir; hedeflenirken accent vurgusu çizilir.
public struct ShelfPanel: View {
    private let module: ShelfModule

    @State private var isDropTargeted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(module: ShelfModule) {
        self.module = module
    }

    public var body: some View {
        PanelChrome(
            title: module.title,
            symbol: module.symbolName,
            subtitle: module.scopeTitle
        ) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } actions: {
            statusLabel
            Spacer(minLength: Metrics.grid)
            Button {
                module.addFromPasteboard()
            } label: {
                Image(systemName: "doc.on.clipboard")
            }
            .keyboardShortcut("v", modifiers: [.command, .shift])
            .help("Panodakini rafa ekle (⌘⇧V)")
            .accessibilityLabel("Panodakini rafa ekle")
        }
        .overlay { dropHighlight }
        .onDrop(of: ShelfDropReader.acceptedTypes, isTargeted: $isDropTargeted) { providers in
            module.handleDrop(providers)
        }
        .background {
            WindowReader { module.hostWindow = $0 }
        }
        .animation(Motion.adaptive(Motion.value, reduceMotion: reduceMotion), value: isDropTargeted)
    }

    // MARK: Bölümler

    @ViewBuilder private var content: some View {
        if module.sections.isEmpty {
            emptyState
        } else {
            list
        }
    }

    private var emptyState: some View {
        PerchEmptyState(ShelfEmptyState.empty(
            isWatchingScreenshots: module.isWatchingScreenshots,
            capturesScreenshots: module.capturesScreenshots
        ))
    }

    private var list: some View {
        HuggingScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                let sections = module.sections
                if !sections.project.isEmpty {
                    sectionHeader(module.scopeTitle, count: sections.project.count)
                    rows(sections.project, showsProject: false)
                }
                if !sections.general.isEmpty {
                    if module.activeProject != nil {
                        sectionHeader(NotesIndex.fallbackBaseName, count: sections.general.count)
                            .padding(.top, sections.project.isEmpty ? 0 : Metrics.grid)
                    }
                    rows(sections.general, showsProject: module.activeProject != nil)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .animation(Motion.adaptive(Motion.value, reduceMotion: reduceMotion), value: module.items.count)
    }

    private func sectionHeader(_ title: String, count: Int) -> some View {
        PerchSectionHeader(title) {
            PerchBadge("\(count)")
        }
        .accessibilityLabel("\(title), \(count) öğe")
    }

    private func rows(_ items: [ShelfItem], showsProject: Bool) -> some View {
        ForEach(items, id: \.id) { item in
            ShelfRow(item: item, module: module, showsProject: showsProject)
        }
    }

    // MARK: Alt çubuk

    @ViewBuilder private var statusLabel: some View {
        if let errorMessage = module.errorMessage {
            Label(errorMessage, systemImage: "exclamationmark.triangle")
                .font(.perchCaption)
                .foregroundStyle(.red)
                .accessibilityLabel("Hata: \(errorMessage)")
        } else if let message = module.transientMessage {
            Text(message)
                .font(.perchCaption)
                .foregroundStyle(.secondary)
                .transition(.opacity)
        } else if module.isLoading {
            ProgressView()
                .controlSize(.small)
        } else {
            // Raf boşken "Boş" demek modülün çalışıp çalışmadığını gizliyordu;
            // boş hâlde alt çubuk da ekran görüntüsü izlemesinin hâlini söyler.
            Text(statusText)
                .font(.perchCaption)
                .foregroundStyle(.secondary)
        }
    }

    private var statusText: String {
        guard module.items.isEmpty else { return String(localized: "\(module.items.count) öğe") }
        return module.isWatchingScreenshots && module.capturesScreenshots
            ? String(localized: "Ekran görüntüleri izleniyor")
            : String(localized: "Boş")
    }

    // MARK: Bırakma vurgusu

    /// `PLAN.md` bölüm 5: accent %15 dolgu + saç teli accent kenar. Dış köşeyle
    /// aynı yarıçap — vurgu cam yüzeyin tam üstüne oturur.
    @ViewBuilder private var dropHighlight: some View {
        if isDropTargeted {
            let shape = RoundedRectangle(cornerRadius: Metrics.cornerOuter, style: .continuous)
            shape
                .fill(Color.accentColor.opacity(0.15))
                .overlay { shape.strokeBorder(Color.accentColor, lineWidth: Metrics.hairline) }
                .allowsHitTesting(false)
                .transition(.opacity)
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Satır

/// Tek raf öğesi: küçük resim/simge, ad, kaynak, göreli zaman.
///
/// Dışarıya sürüklenebilir; sağ tık menüsü ve VoiceOver eylemleri aynı komutları
/// sunar. Çift tık açar.
struct ShelfRow: View {
    let item: ShelfItem
    let module: ShelfModule
    let showsProject: Bool

    @State private var thumbnail: CGImage?
    @Environment(\.displayScale) private var displayScale

    /// Küçük resim kenarı: 4 grid.
    private static let thumbnailSize: CGFloat = Metrics.grid * 4

    var body: some View {
        HStack(spacing: Metrics.grid) {
            thumbnailView
                .frame(width: Self.thumbnailSize, height: Self.thumbnailSize)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Metrics.grid / 4) {
                Text(item.displayName)
                    .font(.perchRowTitle)
                    .foregroundStyle(.primary)
                HStack(spacing: Metrics.grid / 2) {
                    if item.recognizedTextFirstLine != nil {
                        Image(systemName: "text.viewfinder")
                            .symbolRenderingMode(.hierarchical)
                    }
                    Text(item.subtitle)
                        .truncationMode(item.recognizedTextFirstLine != nil ? .tail : .middle)
                    if showsProject, let project = item.projectName {
                        Text("·")
                        Text(project)
                    }
                }
                .font(.perchCaption)
                .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .truncationMode(.middle)

            Spacer(minLength: Metrics.grid)

            Text(item.addedAt, format: .relative(presentation: .named).locale(Locale(identifier: "tr_TR")))
                .font(.perchCaption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.vertical, Metrics.grid / 2)
        .frame(minHeight: Metrics.rowHeight)
        .contentShape(Rectangle())
        .onDrag {
            module.itemProvider(for: item)
        } preview: {
            dragPreview
        }
        .onTapGesture(count: 2) { module.open(item) }
        .contextMenu { menuItems }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.accessibilityLabel)
        .accessibilityValue(accessibilityValue)
        .accessibilityAction(named: Text("Kopyala")) { module.copy(item) }
        .accessibilityActions {
            if hasRecognizedText {
                Button("Metni Kopyala") { module.copyRecognizedText(item) }
            }
            if case .file = item.content {
                Button("Finder'da Göster") { module.revealInFinder(item) }
            }
        }
        .accessibilityAction(named: Text("Sil")) { module.remove(item) }
        .accessibilityAction(named: Text(openTitle)) { module.open(item) }
        .task(id: item.id) {
            thumbnail = await module.thumbnail(for: item, pointSize: Self.thumbnailSize, scale: displayScale)
        }
    }

    @ViewBuilder private var thumbnailView: some View {
        if let thumbnail {
            let shape = RoundedRectangle(cornerRadius: Metrics.grid / 2, style: .continuous)
            Image(decorative: thumbnail, scale: displayScale)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .clipShape(shape)
                // Beyaz zeminli ekran görüntüsü açık panelde kaybolmasın: saç teli kenar.
                .overlay {
                    if item.isOCRCandidate {
                        shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: Metrics.hairline)
                    }
                }
        } else {
            Image(systemName: item.symbolName)
                .symbolRenderingMode(.hierarchical)
                .font(.perchPanelTitle)
                .foregroundStyle(.secondary)
        }
    }

    private var dragPreview: some View {
        Label(item.displayName, systemImage: item.symbolName)
            .font(.perchRowTitle)
            .lineLimit(1)
            .padding(.horizontal, Metrics.grid)
            .padding(.vertical, Metrics.grid / 2)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: Metrics.cornerInner, style: .continuous))
    }

    @ViewBuilder private var menuItems: some View {
        switch item.content {
        case .file:
            Button("Finder'da Göster", systemImage: "folder") { module.revealInFinder(item) }
            Button("Aç", systemImage: "arrow.up.forward.app") { module.open(item) }
        case .link:
            Button("Tarayıcıda Aç", systemImage: "safari") { module.open(item) }
        case .text, .image:
            EmptyView()
        }
        Button("Kopyala", systemImage: "doc.on.doc") { module.copy(item) }
        if item.isOCRCandidate {
            Button("Metni Kopyala", systemImage: "text.viewfinder") { module.copyRecognizedText(item) }
                .disabled(!hasRecognizedText)
        }
        Divider()
        Button("Sil", systemImage: "trash", role: .destructive) { module.remove(item) }
    }

    /// OCR metin buldu mu?
    private var hasRecognizedText: Bool {
        item.recognizedText?.isEmpty == false
    }

    /// Varsayılan VoiceOver eylemi; dosyada "Finder'da Göster" ayrı eylemdir.
    private var openTitle: String {
        switch item.content {
        case .file: "Aç"
        case .link: "Tarayıcıda Aç"
        case .text, .image: "Aç"
        }
    }

    private var accessibilityValue: String {
        var parts = [item.sourceDescription]
        if let firstLine = item.recognizedTextFirstLine { parts.append("Metin: \(firstLine)") }
        if showsProject, let project = item.projectName { parts.append(project) }
        parts.append(item.addedAt.formatted(.relative(presentation: .named).locale(Locale(identifier: "tr_TR"))))
        return parts.joined(separator: ", ")
    }
}

// MARK: - Pencere köprüsü

/// Görünümün yaşadığı `NSWindow`'u modüle bildirir; ⌘⇧V yalnız o pencerede yakalanır.
private struct WindowReader: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void

    func makeNSView(context: Context) -> WindowReaderView {
        let view = WindowReaderView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ nsView: WindowReaderView, context: Context) {
        nsView.onWindow = onWindow
        nsView.onWindow?(nsView.window)
    }
}

private final class WindowReaderView: NSView {
    var onWindow: ((NSWindow?) -> Void)?

    /// Açık deinit: örtük deinit macOS 15 hedefinde isolated-deinit back-deploy
    /// shim'ine düşer ve macOS 26'da çöker (bkz. `PerchSettings.deinit`).
    deinit {}

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindow?(window)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
