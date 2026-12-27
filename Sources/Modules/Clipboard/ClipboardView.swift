import AppKit
import SwiftUI

// MARK: - Peek

/// Pano modülünün kapalıyken kenarda görünen ipucu: son kopyanın tür simgesi.
/// Sayı rozeti yok — geçmişin kaç öğe olduğu bilgi değil, gürültü.
public struct ClipboardPeek: View {
    private let edge: ScreenEdge
    private let symbol: String?

    /// - Parameters:
    ///   - edge: Şeridin yaslandığı kenar.
    ///   - symbol: Son öğenin tür simgesi; geçmiş boşsa modül simgesi.
    public init(edge: ScreenEdge, symbol: String?) {
        self.edge = edge
        self.symbol = symbol
    }

    public var body: some View {
        PeekStripLayout(edge: edge) {
            Image(systemName: symbol ?? "doc.on.clipboard")
                .symbolRenderingMode(.hierarchical)
                .font(.edgelarkCaption)
                .foregroundStyle(.secondary)
                .contentTransition(.symbolEffect(.replace))
        }
        .animation(Motion.value, value: symbol)
    }
}

// MARK: - Boş durum

/// Pano panelinin boş durum metinleri.
///
/// Görünümden ayrı ve saf: "izliyor" iddiası yalnız izleyici gerçekten
/// çalışırken çıkmalı, bu da ancak karar çizimden ayrıldığında sınanabiliyor.
nonisolated public enum ClipboardEmptyState {
    /// Geçmiş hiç dolmamış.
    /// - Parameter isWatching: ``ClipboardModule/isWatching`` — yoklama sürüyor mu?
    public static func history(isWatching: Bool) -> EdgelarkEmptyStateContent {
        guard isWatching else {
            // İzleyici durmuşken ne "bekliyor" denir ne de kopyala denir: kullanıcı
            // kopyalar ve hiçbir şey olmaz.
            return EdgelarkEmptyStateContent(
                title: String(localized: "Not watching the clipboard"),
                symbol: "doc.on.clipboard",
                description: String(localized: "What you copy isn't being saved right now. History starts building again once watching is back on."),
                status: EdgelarkEmptyStateStatus(String(localized: "Watching is off"), isLive: false)
            )
        }
        return EdgelarkEmptyStateContent(
            title: String(localized: "Waiting for your first copy"),
            symbol: "doc.on.clipboard",
            description: String(localized: "Click a row to put it back on the clipboard, then paste with ⌘V."),
            status: EdgelarkEmptyStateStatus(String(localized: "Watching"), isLive: true),
            hint: EdgelarkEmptyStateHint(String(localized: "copy something and it lands here"), keys: "⌘C")
        )
    }

    /// Arama hiçbir şeyle eşleşmedi.
    public static func noResults(query: String) -> EdgelarkEmptyStateContent {
        EdgelarkEmptyStateContent(
            title: String(localized: "No results"),
            symbol: "magnifyingglass",
            description: String(localized: "Nothing you copied matches “\(query)”."),
            hint: EdgelarkEmptyStateHint(String(localized: "clears the search"), keys: "⎋")
        )
    }
}

// MARK: - Panel

/// Pano panelinin tamamı: arama, bölümlü liste, eylem çubuğu.
///
/// Tıklanan satır panoya geri konur ve panel kapanır. Klavye: yazmak arar, ↑/↓
/// seçer, Return geri koyar, ⌘1–⌘9 ilk dokuz öğeyi doğrudan geri koyar, Escape
/// önce aramayı temizler sonra paneli kapatır (monitör modülde).
public struct ClipboardPanel: View {
    private let module: ClipboardModule

    @FocusState private var isSearchFocused: Bool
    @State private var confirmsClear = false
    @State private var confirmResetTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(module: ClipboardModule) {
        self.module = module
    }

    public var body: some View {
        PanelChrome(
            title: module.title,
            symbol: module.symbolName,
            subtitle: module.scopeTitle
        ) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } actions: {
            statusLabel
            Spacer(minLength: Metrics.grid)
            clearButton
        }
        .background {
            ClipboardWindowReader { module.hostWindow = $0 }
        }
        .onExitCommand { module.requestDismiss() }
    }

    // MARK: Gövde

    @ViewBuilder private var content: some View {
        if module.items.isEmpty {
            EdgelarkEmptyState(ClipboardEmptyState.history(isWatching: module.isWatching))
        } else {
            VStack(alignment: .leading, spacing: Metrics.grid) {
                searchField
                if module.sections.isEmpty {
                    EdgelarkEmptyState(ClipboardEmptyState.noResults(query: module.searchQuery))
                } else {
                    list
                }
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: Metrics.grid / 2 + Metrics.grid / 4) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search history", text: queryBinding)
                .textFieldStyle(.plain)
                .font(.edgelarkRowTitle)
                .focused($isSearchFocused)
                .accessibilityLabel("Search clipboard history")
                .onSubmit { module.restoreSelected() }
            if !module.searchQuery.isEmpty {
                Button {
                    module.searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.borderless)
                .help("Clear search")
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, Metrics.grid)
        .frame(minHeight: Metrics.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: Metrics.cornerInner, style: .continuous)
                .fill(.quaternary.opacity(0.6))
        )
        .onAppear { isSearchFocused = true }
        .onChange(of: module.focusToken) { isSearchFocused = true }
    }

    private var queryBinding: Binding<String> {
        Binding(
            get: { module.searchQuery },
            set: { module.searchQuery = $0 }
        )
    }

    private var list: some View {
        ScrollViewReader { proxy in
            HuggingScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    let sections = module.sections
                    let hasProject = module.activeProject != nil
                    section(String(localized: "Pinned Items"), sections.pinned, isFirst: true)
                    section(String(localized: "This project"), sections.project, isFirst: sections.pinned.isEmpty)
                    section(
                        hasProject || !sections.pinned.isEmpty ? String(localized: "Other") : String(localized: "History"),
                        sections.other,
                        isFirst: sections.pinned.isEmpty && sections.project.isEmpty
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: module.selectedIndex) { _, index in
                let ordered = module.sections.ordered
                guard ordered.indices.contains(index) else { return }
                withAnimation(Motion.adaptive(Motion.value, reduceMotion: reduceMotion)) {
                    proxy.scrollTo(ordered[index].id)
                }
            }
        }
        .animation(Motion.adaptive(Motion.value, reduceMotion: reduceMotion), value: module.items.map(\.id))
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [ClipboardItem], isFirst: Bool) -> some View {
        if !items.isEmpty {
            EdgelarkSectionHeader(title) {
                EdgelarkBadge("\(items.count)")
            }
            .accessibilityLabel("\(title), items: \(items.count)")
            .padding(.top, isFirst ? 0 : Metrics.grid)
            ForEach(items) { item in
                ClipboardRow(item: item, module: module)
                    .id(item.id)
            }
        }
    }

    // MARK: Alt çubuk

    @ViewBuilder private var statusLabel: some View {
        if let errorMessage = module.errorMessage {
            Label(errorMessage, systemImage: "exclamationmark.triangle")
                .font(.edgelarkCaption)
                .foregroundStyle(.red)
                .accessibilityLabel("Error: \(errorMessage)")
        } else if let message = module.transientMessage {
            Text(message)
                .font(.edgelarkCaption)
                .foregroundStyle(.secondary)
                .transition(.opacity)
        } else if !module.searchQuery.isEmpty {
            Text("\(module.sections.count) results · ↩ to copy back")
                .font(.edgelarkCaption)
                .foregroundStyle(.secondary)
        } else if !module.items.isEmpty {
            Text("\(module.items.count) items · ⌘1–9 to copy back")
                .font(.edgelarkCaption)
                .foregroundStyle(.secondary)
        }
        // Geriye kalan tek hâl geçmişin boş olması; izlemenin sürüp sürmediğini
        // artık boş durumun kendisi söylüyor, alt çubukta tekrarlanmıyor.
    }

    /// İki adımlı temizleme: ilk tık "Temizle?" sorusuna döner, 3 sn içinde ikinci
    /// tık sabitlenmemiş tüm öğeleri siler.
    @ViewBuilder private var clearButton: some View {
        if module.items.contains(where: { !$0.isPinned }) {
            clearButtonBody
        }
    }

    private var clearButtonBody: some View {
        Button {
            if confirmsClear {
                module.clearHistory()
                confirmsClear = false
                confirmResetTask?.cancel()
            } else {
                confirmsClear = true
                confirmResetTask?.cancel()
                confirmResetTask = Task {
                    try? await Task.sleep(for: .seconds(3))
                    guard !Task.isCancelled else { return }
                    confirmsClear = false
                }
            }
        } label: {
            if confirmsClear {
                Text("Clear?")
                    .foregroundStyle(.red)
            } else {
                Image(systemName: "trash")
            }
        }
        .help("Clear everything that isn't pinned")
        .accessibilityLabel(confirmsClear ? String(localized: "Confirm clearing") : String(localized: "Clear history"))
        .accessibilityHint("Pinned items stay")
    }
}

// MARK: - Satır

/// Tek geçmiş öğesi: tür simgesi, iki satırlık önizleme, kaynak uygulama simgesi
/// ve göreli zaman.
///
/// Tıkla → panoya geri koy. Dışarıya sürüklenebilir; sağ tık menüsü ve VoiceOver
/// eylemleri sabitle/sil/Rafa gönder sunar.
struct ClipboardRow: View {
    let item: ClipboardItem
    let module: ClipboardModule

    @State private var isHovered = false

    /// Kaynak uygulama simgesinin kenarı.
    private static let appIconSize: CGFloat = 14
    private static let locale = AppLocale.current

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.grid) {
            Image(systemName: item.symbolName)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.secondary)
                .frame(width: Metrics.grid * 2 + Metrics.grid / 2, alignment: .center)
                .accessibilityHidden(true)

            Text(item.preview)
                .font(item.isCodeLike ? .edgelarkMono : .edgelarkRowTitle)
                .foregroundStyle(.primary)
                .lineLimit(2)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: Metrics.grid / 2) {
                if let icon = ClipboardAppIcons.icon(for: item.sourceBundleID) {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: Self.appIconSize, height: Self.appIconSize)
                        .accessibilityHidden(true)
                }
                // SwiftUI biçimin kendi yerel ayarını ortamınkiyle ezer; Türkçe ortamdan verilir.
                Text(item.copiedAt, format: .relative(presentation: .numeric, unitsStyle: .abbreviated))
                    .environment(\.locale, Self.locale)
                    .font(.edgelarkCaption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .fixedSize()
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
        }
        .padding(.vertical, Metrics.grid / 2)
        .padding(.horizontal, Metrics.grid / 2)
        .frame(minHeight: Metrics.rowHeight)
        .background {
            if module.isSelected(item) || isHovered {
                RoundedRectangle(cornerRadius: Metrics.cornerInner / 2 + 1, style: .continuous)
                    .fill(module.isSelected(item) ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.quinary))
            }
        }
        .padding(.horizontal, -Metrics.grid / 2)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture { module.restore(item) }
        .onDrag {
            module.itemProvider(for: item)
        } preview: {
            Label(item.preview, systemImage: item.symbolName)
                .font(.edgelarkRowTitle)
                .lineLimit(1)
                .padding(.horizontal, Metrics.grid)
                .padding(.vertical, Metrics.grid / 2)
                .background(
                    Color(nsColor: .windowBackgroundColor),
                    in: RoundedRectangle(cornerRadius: Metrics.cornerInner, style: .continuous)
                )
        }
        .contextMenu { menuItems }
        .help(helpText)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.accessibilityLabel)
        .accessibilityValue(accessibilityValue)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Puts it back on the clipboard")
        .accessibilityAction { module.restore(item) }
        .accessibilityAction(named: Text(item.isPinned ? String(localized: "Unpin") : String(localized: "Pin"))) { module.togglePin(item) }
        .accessibilityAction(named: Text("Send to Shelf")) {
            if module.canSendToShelf(item) { module.sendToShelf(item) }
        }
        .accessibilityAction(named: Text("Delete")) { module.remove(item) }
    }

    @ViewBuilder private var menuItems: some View {
        Button("Put on Clipboard", systemImage: "doc.on.clipboard") { module.restore(item) }
        Button(
            item.isPinned ? String(localized: "Unpin") : String(localized: "Pin"),
            systemImage: item.isPinned ? "pin.slash" : "pin"
        ) { module.togglePin(item) }
        Button("Send to Shelf", systemImage: "tray.and.arrow.down") { module.sendToShelf(item) }
            .disabled(!module.canSendToShelf(item))
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { module.remove(item) }
    }

    private var helpText: String {
        guard let number = module.shortcutNumber(for: item) else { return String(localized: "Put back on the clipboard") }
        return String(localized: "Put back on the clipboard (⌘\(number))")
    }

    private var accessibilityValue: String {
        var parts: [String] = []
        if item.isPinned { parts.append(String(localized: "Pinned")) }
        if let name = ClipboardAppIcons.name(for: item.sourceBundleID) { parts.append(name) }
        parts.append(item.copiedAt.formatted(.relative(presentation: .named).locale(Self.locale)))
        if let number = module.shortcutNumber(for: item) { parts.append(String(localized: "Command \(number)")) }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Uygulama simgeleri

/// Kaynak uygulamanın simgesi ve adı; bundle kimliğine göre önbelleklenir.
@MainActor
enum ClipboardAppIcons {
    private static var icons: [String: NSImage] = [:]
    private static var names: [String: String] = [:]
    private static var missing: Set<String> = []

    static func icon(for bundleID: String?) -> NSImage? {
        guard let bundleID, !missing.contains(bundleID) else { return nil }
        if let cached = icons[bundleID] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            missing.insert(bundleID)
            return nil
        }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icons[bundleID] = icon
        return icon
    }

    static func name(for bundleID: String?) -> String? {
        guard let bundleID, !missing.contains(bundleID) else { return nil }
        if let cached = names[bundleID] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            missing.insert(bundleID)
            return nil
        }
        let name = FileManager.default.displayName(atPath: url.path)
            .replacingOccurrences(of: ".app", with: "")
        names[bundleID] = name
        return name
    }
}

// MARK: - Pencere köprüsü

/// Görünümün yaşadığı `NSWindow`'u modüle bildirir; kısayollar yalnız o pencerede yakalanır.
private struct ClipboardWindowReader: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void

    func makeNSView(context: Context) -> ClipboardWindowReaderView {
        let view = ClipboardWindowReaderView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ nsView: ClipboardWindowReaderView, context: Context) {
        nsView.onWindow = onWindow
        nsView.onWindow?(nsView.window)
    }
}

private final class ClipboardWindowReaderView: NSView {
    var onWindow: ((NSWindow?) -> Void)?

    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindow?(window)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
