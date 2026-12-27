import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Bölümler

/// Panelde gösterilen üç bölüm: sabitlenenler, aktif projenin kopyaları, gerisi.
///
/// Arama bu aşamada uygulanır; ⌘1–⌘9 ve ok tuşları ``ordered`` sırasını kullanır.
nonisolated public struct ClipboardSections: Equatable, Sendable {
    /// Sabitlenen öğeler (projeden bağımsız).
    public let pinned: [ClipboardItem]
    /// Aktif projeye etiketli, sabitlenmemiş öğeler. Proje yoksa boş.
    public let project: [ClipboardItem]
    /// Geri kalan her şey (etiketsiz + başka projeler).
    public let other: [ClipboardItem]

    public init(pinned: [ClipboardItem], project: [ClipboardItem], other: [ClipboardItem]) {
        self.pinned = pinned
        self.project = project
        self.other = other
    }

    public static let empty = ClipboardSections(pinned: [], project: [], other: [])

    /// Öğeleri böler ve aramaya göre süzer. Her bölüm en yeni başta.
    public static func partition(
        _ items: [ClipboardItem],
        activeProjectID: String?,
        query: String = ""
    ) -> ClipboardSections {
        let sorted = items
            .filter { $0.matches(query) }
            .sorted { $0.copiedAt > $1.copiedAt }
        var pinned: [ClipboardItem] = []
        var project: [ClipboardItem] = []
        var other: [ClipboardItem] = []
        for item in sorted {
            if item.isPinned {
                pinned.append(item)
            } else if let activeProjectID, item.projectID == activeProjectID {
                project.append(item)
            } else {
                other.append(item)
            }
        }
        return ClipboardSections(pinned: pinned, project: project, other: other)
    }

    /// Ekrandaki sıra: sabitlenenler, bu proje, diğer.
    public var ordered: [ClipboardItem] { pinned + project + other }

    public var count: Int { pinned.count + project.count + other.count }
    public var isEmpty: Bool { count == 0 }
}

// MARK: - Modül

/// Pano geçmişi: proje kapsamlı clipboard yöneticisi.
///
/// Genel pano 0,5 sn'de bir yoklanır (``ClipboardWatcher``); her yeni kopya o anki
/// projeye ve ön plandaki uygulamaya etiketlenir. Panelde tıklanan öğe panoya geri
/// konur ve panel kapanır — kullanıcı ⌘V ile yapıştırır (Raycast dili).
///
/// Shell / AppDelegate'in bilmesi gerekenler:
/// - `start()` açılışta, `stop()` kapanışta çağrılır (izleyici).
/// - Panel açılırken `panelWillAppear(on:)` arama alanına odak ister, ⌘1–⌘9 / ok
///   tuşları / Return için yerel klavye monitörünü kurar; kapanırken kaldırır.
/// - Geri koyduktan sonra `.edgelarkModuleRequestsDismiss` (`moduleID = "clipboard"`) yollar.
/// - "Rafa gönder" `.edgelarkShelfAddRequest` yollar; Raf tarafı dinleyici eklemeli.
@Observable
public final class ClipboardModule: WorkspaceModule {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    // Yoklama `stop()` ile, klavye monitörü `panelWillDisappear()` ile kaldırılır.
    nonisolated deinit {}

    // MARK: WorkspaceModule

    public static let id: ModuleID = .clipboard
    public let title = String(localized: "Clipboard")
    public let symbolName = "doc.on.clipboard"
    /// Sağ-alt köşe; alt orta Dock'undur.
    public var preferredZones: [Zone] { [Zone(.bottom, .end)] }
    public var intrinsicSize: PanelSize { .tall }
    public var hugsContent: Bool { true }

    public var peekView: AnyView {
        AnyView(ClipboardPeek(edge: hostEdge, symbol: latestItem?.symbolName))
    }

    /// En son kopyalanan öğe (sabitlemeden bağımsız) — peek bunun simgesini gösterir.
    public var latestItem: ClipboardItem? {
        items.max { $0.copiedAt < $1.copiedAt }
    }

    public var expandedView: AnyView {
        AnyView(ClipboardPanel(module: self))
    }

    // MARK: Shell'in kurduğu alanlar

    /// Panelin yaslandığı kenar — peek yönü için.
    public var hostEdge: ScreenEdge = .bottom

    /// Panel görünümünün yaşadığı pencere; kısayollar yalnız bu pencere key iken yakalanır.
    @ObservationIgnored public weak var hostWindow: NSWindow?

    // MARK: Gözlemlenen durum

    /// Tüm öğeler: sabitlenenler önce, en yeni başta.
    public private(set) var items: [ClipboardItem] = []
    /// Panelde gösterilen, aramaya göre süzülmüş bölümler.
    public private(set) var sections: ClipboardSections = .empty
    /// Aktif proje; yeni kopyalar buna etiketlenir.
    public private(set) var activeProject: Project?
    /// Arama metni. Değişince bölümler yeniden süzülür, seçim başa döner.
    public var searchQuery: String = "" {
        didSet {
            guard searchQuery != oldValue else { return }
            recomputeSections()
            selectedIndex = 0
        }
    }
    /// Klavyeyle seçili satırın ``ClipboardSections/ordered`` içindeki sırası.
    public private(set) var selectedIndex = 0
    /// Değeri her arttığında arama alanı odak ister.
    public private(set) var focusToken = 0
    /// Panel açık mı?
    public private(set) var isPanelVisible = false
    /// İzleyici çalışıyor mu?
    public private(set) var isWatching = false
    /// Kullanıcıya gösterilecek hata.
    public private(set) var errorMessage: String?
    /// Kısa süreli geri bildirim ("Rafa gönderildi").
    public private(set) var transientMessage: String?

    // MARK: İç durum

    @ObservationIgnored private let store: ClipboardStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let pasteboard: NSPasteboard
    @ObservationIgnored private let center: NotificationCenter
    @ObservationIgnored private let watcher: ClipboardWatcher
    @ObservationIgnored private var keyMonitor: Any?
    @ObservationIgnored private var workQueue: Task<Void, Never>?
    @ObservationIgnored private var transientTask: Task<Void, Never>?

    /// - Parameters:
    ///   - store: Disk katmanı; testler geçici klasörlü örnek verir.
    ///   - defaults: `clipboard.maximumItemCount` ve `clipboard.ignoredBundleIDs` buradan okunur.
    ///   - pasteboard: İzlenen ve geri yazılan pano.
    ///   - center: Dismiss ve Raf isteklerinin yollandığı merkez.
    ///   - frontmostBundleID: Kaynak uygulamayı veren kapanış.
    public init(
        store: ClipboardStore = .shared,
        defaults: UserDefaults = .standard,
        pasteboard: NSPasteboard = .general,
        center: NotificationCenter = .default,
        frontmostBundleID: @escaping () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
    ) {
        self.store = store
        self.defaults = defaults
        self.pasteboard = pasteboard
        self.center = center
        self.watcher = ClipboardWatcher(
            pasteboard: pasteboard,
            ignoredBundleIDs: {
                let raw = [String].edgelarkRead(from: defaults, key: EdgelarkDefaultsKeys.clipboardIgnoredBundleIDs.name)
                    ?? EdgelarkDefaultsKeys.clipboardIgnoredBundleIDs.defaultValue
                return Set(raw)
            },
            frontmostBundleID: frontmostBundleID
        )
        watcher.onCapture = { [weak self] capture, source in
            self?.record(capture, sourceBundleID: source)
        }

        let limit = maximumItemCount
        enqueue { [weak self] in
            guard let self else { return }
            do {
                self.items = try await store.setMaximumItemCount(limit)
                self.recomputeSections()
            } catch {
                self.report(error)
            }
        }
    }

    /// `clipboard.maximumItemCount`; 10–5000 arasına kırpılır.
    public var maximumItemCount: Int {
        let value = Int.edgelarkRead(from: defaults, key: EdgelarkDefaultsKeys.clipboardMaximumItemCount.name)
            ?? EdgelarkDefaultsKeys.clipboardMaximumItemCount.defaultValue
        return max(10, min(value, 5_000))
    }

    // MARK: Yaşam döngüsü

    /// Pano izlemeyi başlatır. AppDelegate açılışta çağırır.
    public func start() {
        watcher.start()
        isWatching = true
    }

    /// Pano izlemeyi durdurur ve klavye monitörünü kaldırır.
    public func stop() {
        watcher.stop()
        isWatching = false
        removeKeyMonitor()
    }

    // MARK: Bağlam

    /// Proje değişti: bölümler yeniden gruplanır; sonraki kopyalar yeni projeye etiketlenir.
    public func contextDidChange(_ context: WorkContext) {
        guard context.project?.id != activeProject?.id else { return }
        activeProject = context.project
        recomputeSections()
    }

    /// Panel başlığının altındaki kapsam: proje adı veya "Genel".
    public var scopeTitle: String {
        activeProject?.name ?? NotesIndex.fallbackBaseName
    }

    public func handle(_ intent: ModuleIntent) async {
        switch intent {
        case .primary:
            focusToken &+= 1
        case .refresh:
            await reload()
        case let .text(text):
            searchQuery = text
            focusToken &+= 1
        case let .named(name):
            switch name {
            case "clear": clearHistory()
            case "restoreFirst": restoreSelected()
            default: break
            }
        }
    }

    // MARK: Panel yaşam döngüsü

    public func panelWillAppear(on edge: ScreenEdge) {
        hostEdge = edge
        isPanelVisible = true
        selectedIndex = 0
        focusToken &+= 1
        installKeyMonitor()
    }

    /// Panel kapanıyor: arama sıfırlanır (bir sonraki açılış temiz başlar).
    public func panelWillDisappear() {
        isPanelVisible = false
        removeKeyMonitor()
        searchQuery = ""
    }

    // MARK: Kayıt

    /// Yakalanan kopyayı aktif projeye etiketleyip geçmişe işler.
    public func record(_ capture: ClipboardCapture, sourceBundleID: String?, copiedAt: Date = .now) {
        let projectID = activeProject?.id
        enqueue { [weak self] in
            guard let self else { return }
            do {
                _ = try await self.store.record(
                    capture, projectID: projectID, sourceBundleID: sourceBundleID, copiedAt: copiedAt
                )
                self.items = try await self.store.items()
                self.recomputeSections()
                self.errorMessage = nil
            } catch {
                self.report(error)
            }
        }
    }

    // MARK: Öğe eylemleri

    /// Öğeyi panoya geri koyar, üste taşır ve panelin kapanmasını ister.
    /// Kullanıcı ardından ⌘V ile yapıştırır.
    public func restore(_ item: ClipboardItem) {
        guard ClipboardPasteboardWriter.write(item, to: pasteboard) else {
            errorMessage = String(localized: "File not found")
            return
        }
        // Kendi yazdığımız değişiklik yeni kopya sayılmaz.
        watcher.acknowledgeOwnWrite()
        enqueue { [weak self] in
            guard let self else { return }
            do {
                self.items = try await self.store.touch(id: item.id)
                self.recomputeSections()
            } catch {
                self.report(error)
            }
        }
        center.post(
            name: .edgelarkModuleRequestsDismiss,
            object: nil,
            userInfo: [EdgelarkModuleNotification.moduleIDKey: Self.id.rawValue]
        )
    }

    /// Ekrandaki sırada `index`'inci öğeyi geri koyar (⌘1 → 0). Yoksa hiçbir şey olmaz.
    public func restore(at index: Int) {
        let ordered = sections.ordered
        guard ordered.indices.contains(index) else { return }
        restore(ordered[index])
    }

    /// Klavyeyle seçili satırı geri koyar (Return).
    public func restoreSelected() {
        restore(at: selectedIndex)
    }

    /// Klavye seçimini `delta` kadar kaydırır (↑ / ↓).
    public func moveSelection(by delta: Int) {
        let count = sections.count
        guard count > 0 else { return }
        selectedIndex = min(max(selectedIndex + delta, 0), count - 1)
    }

    /// Satırın seçili olup olmadığı.
    public func isSelected(_ item: ClipboardItem) -> Bool {
        let ordered = sections.ordered
        return ordered.indices.contains(selectedIndex) && ordered[selectedIndex].id == item.id
    }

    /// ⌘1–⌘9 kısayolunun numarası (1–9); ilk dokuz öğe dışında `nil`.
    public func shortcutNumber(for item: ClipboardItem) -> Int? {
        guard let index = sections.ordered.prefix(9).firstIndex(where: { $0.id == item.id }) else { return nil }
        return index + 1
    }

    /// Sabitler ya da sabitlemesini çözer.
    public func togglePin(_ item: ClipboardItem) {
        let pinned = !item.isPinned
        enqueue { [weak self] in
            guard let self else { return }
            do {
                self.items = try await self.store.setPinned(pinned, id: item.id)
                self.recomputeSections()
            } catch {
                self.report(error)
            }
        }
    }

    /// Öğeyi geçmişten siler.
    public func remove(_ item: ClipboardItem) {
        enqueue { [weak self] in
            guard let self else { return }
            do {
                self.items = try await self.store.remove(id: item.id)
                self.recomputeSections()
            } catch {
                self.report(error)
            }
        }
    }

    /// Sabitlenmemiş tüm öğeleri siler; sabitlenenler kalır.
    public func clearHistory() {
        enqueue { [weak self] in
            guard let self else { return }
            do {
                self.items = try await self.store.removeAll(includingPinned: false)
                self.recomputeSections()
                self.selectedIndex = 0
            } catch {
                self.report(error)
            }
        }
    }

    /// Öğe Rafa gönderilebilir mi? Görseller şimdilik gönderilmez (bildirim yalnız
    /// metin ve URL taşır).
    public func canSendToShelf(_ item: ClipboardItem) -> Bool {
        item.kind != .image
    }

    /// Öğeyi Raf'a göndermek için `.edgelarkShelfAddRequest` yollar.
    public func sendToShelf(_ item: ClipboardItem) {
        var info: [String: String] = [EdgelarkShelfAddRequestKey.sourceModuleID: Self.id.rawValue]
        switch item.content {
        case let .text(text):
            info[EdgelarkShelfAddRequestKey.text] = text
        case let .link(url):
            info[EdgelarkShelfAddRequestKey.url] = url.absoluteString
        case .file:
            guard let url = item.resolvedFileURL() else { return }
            info[EdgelarkShelfAddRequestKey.url] = url.absoluteString
        case .image:
            return
        }
        center.post(name: .edgelarkShelfAddRequest, object: nil, userInfo: info)
        showTransient(String(localized: "Sent to Shelf"))
    }

    /// Satırın dışarıya sürüklenirken sunduğu içerik.
    public func itemProvider(for item: ClipboardItem) -> NSItemProvider {
        switch item.content {
        case let .text(text):
            return NSItemProvider(object: text as NSString)
        case let .link(url):
            return NSItemProvider(object: url as NSURL)
        case let .image(data):
            let provider = NSItemProvider()
            let type = ClipboardPasteboardWriter.isPNG(data) ? UTType.png : UTType.tiff
            provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .all) { @Sendable completion in
                completion(data, nil)
                return nil
            }
            return provider
        case .file:
            guard let url = item.resolvedFileURL() else { return NSItemProvider() }
            let provider = NSItemProvider(object: url as NSURL)
            let bytes = url.dataRepresentation
            provider.registerDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier, visibility: .all) { @Sendable completion in
                completion(bytes, nil)
                return nil
            }
            return provider
        }
    }

    /// Panelin kapanmasını ister (Escape).
    public func requestDismiss() {
        center.post(
            name: .edgelarkModuleRequestsDismiss,
            object: nil,
            userInfo: [EdgelarkModuleNotification.moduleIDKey: Self.id.rawValue]
        )
    }

    // MARK: Yükleme

    /// Sıradaki tüm disk işleri bitene kadar bekler (testler için).
    public func awaitPendingWork() async {
        await workQueue?.value
    }

    /// Diskten yeniden okur.
    public func reload() async {
        do {
            await store.invalidate()
            items = try await store.items()
            recomputeSections()
            errorMessage = nil
        } catch {
            report(error)
        }
    }

    /// İzleyicinin tek adımını hemen çalıştırır (testler ve komut paleti için).
    @discardableResult
    public func pollNow() -> ClipboardCapture? {
        watcher.poll()
    }

    // MARK: Klavye

    /// ⌘1–⌘9, ↑/↓, Return ve Escape. Yalnız panel açıkken ve olay bizim
    /// penceremize geliyorsa yakalanır; arama alanı odaktayken de çalışır.
    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let handled: Bool = MainActor.assumeIsolated { [weak self] in
                guard let self else { return false }
                return self.handleKeyDown(event)
            }
            return handled ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        guard isPanelVisible, let hostWindow, event.window === hostWindow else { return false }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if flags == [.command], let character = event.charactersIgnoringModifiers?.first,
           let digit = character.wholeNumberValue, (1...9).contains(digit) {
            restore(at: digit - 1)
            return true
        }
        guard flags.isEmpty else { return false }
        switch event.keyCode {
        case 125: // ↓
            moveSelection(by: 1)
            return true
        case 126: // ↑
            moveSelection(by: -1)
            return true
        case 36, 76: // Return, Enter
            guard !sections.isEmpty else { return false }
            restoreSelected()
            return true
        case 53: // Escape
            if !searchQuery.isEmpty {
                searchQuery = ""
            } else {
                requestDismiss()
            }
            return true
        default:
            return false
        }
    }

    // MARK: Yardımcılar

    private func recomputeSections() {
        sections = ClipboardSections.partition(items, activeProjectID: activeProject?.id, query: searchQuery)
        if selectedIndex >= sections.count { selectedIndex = max(0, sections.count - 1) }
    }

    private func showTransient(_ message: String) {
        transientMessage = message
        transientTask?.cancel()
        transientTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            self?.transientMessage = nil
        }
    }

    /// Hata kısa hâliyle gösterilir; log'a içerik değil yalnız hata metni gider.
    private func report(_ error: any Error) {
        if let storeError = error as? ClipboardStoreError {
            errorMessage = storeError.shortDescription
        } else {
            errorMessage = error.localizedDescription
        }
        EdgelarkLog.store.error("Clipboard: \(error.localizedDescription, privacy: .public)")
    }

    /// Disk işlerini sıraya alır; kayıt ve silme birbirinin üstüne binmez.
    private func enqueue(_ operation: @escaping @MainActor () async -> Void) {
        let previous = workQueue
        workQueue = Task { @MainActor in
            await previous?.value
            await operation()
        }
    }
}
