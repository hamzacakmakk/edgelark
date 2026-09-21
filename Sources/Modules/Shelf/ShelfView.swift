import AppKit
import SwiftUI

// MARK: - Peek

/// Raf modülünün kapalıyken kenarda görünen ipucu şeridi.
///
/// Rozet öğe sayısıdır; raf boşken rozet yok. Ekranda rafa uygun bir sürükleme
/// sürüyorsa şerit accent renge döner — "buraya bırakabilirsin" ipucu.
public struct ShelfPeek: View {
    private let edge: ScreenEdge
    private let count: Int
    private let isDragActive: Bool

    public init(edge: ScreenEdge, count: Int, isDragActive: Bool) {
        self.edge = edge
        self.count = count
        self.isDragActive = isDragActive
    }

    public var body: some View {
        PeekStrip(
            edge: edge,
            symbol: isDragActive ? "tray.and.arrow.down" : "tray.full",
            tint: isDragActive ? .accentColor : .secondary,
            badge: badge
        )
        .animation(Motion.value, value: count)
        .animation(Motion.value, value: isDragActive)
    }

    private var badge: String? {
        guard count > 0 else { return nil }
        return count > 99 ? "99+" : "\(count)"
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
            .buttonStyle(.accessoryBar)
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
        ContentUnavailableView {
            Label("Buraya sürükle", systemImage: "tray")
        } description: {
            Text("Dosya, bağlantı, metin veya görsel bırak.\nPanodakini eklemek için ⌘⇧V.")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 0) {
                let sections = module.sections
                if !sections.project.isEmpty {
                    sectionHeader(module.scopeTitle, count: sections.project.count)
                    rows(sections.project, showsProject: false)
                }
                if !sections.project.isEmpty, !sections.general.isEmpty {
                    Divider().padding(.vertical, Metrics.grid / 2)
                }
                if !sections.general.isEmpty {
                    if module.activeProject != nil {
                        sectionHeader(NotesIndex.fallbackBaseName, count: sections.general.count)
                    }
                    rows(sections.general, showsProject: module.activeProject != nil)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .animation(Motion.adaptive(Motion.value, reduceMotion: reduceMotion), value: module.items.count)
    }

    private func sectionHeader(_ title: String, count: Int) -> some View {
        HStack(spacing: Metrics.grid / 2) {
            Text(title)
            Spacer(minLength: 0)
            Text("\(count)")
                .font(.perchMono)
        }
        .font(.perchCaption)
        .foregroundStyle(.secondary)
        .padding(.vertical, Metrics.grid / 2)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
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
            Text(module.items.isEmpty ? "Boş" : "\(module.items.count) öğe")
                .font(.perchCaption)
                .foregroundStyle(.secondary)
        }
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
                    Text(item.sourceDescription)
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

            Text(item.addedAt, format: .relative(presentation: .named))
                .font(.perchCaption)
                .foregroundStyle(.tertiary)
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
        .accessibilityAction(named: Text("Sil")) { module.remove(item) }
        .accessibilityAction(named: Text(openTitle)) { module.open(item) }
        .task(id: item.id) {
            thumbnail = await module.thumbnail(for: item, pointSize: Self.thumbnailSize, scale: displayScale)
        }
    }

    @ViewBuilder private var thumbnailView: some View {
        if let thumbnail {
            Image(decorative: thumbnail, scale: displayScale)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: Metrics.grid / 2, style: .continuous))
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
        Divider()
        Button("Sil", systemImage: "trash", role: .destructive) { module.remove(item) }
    }

    private var openTitle: String {
        switch item.content {
        case .file: "Finder'da Göster"
        case .link: "Tarayıcıda Aç"
        case .text, .image: "Aç"
        }
    }

    private var accessibilityValue: String {
        var parts = [item.sourceDescription]
        if showsProject, let project = item.projectName { parts.append(project) }
        parts.append(item.addedAt.formatted(.relative(presentation: .named)))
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
