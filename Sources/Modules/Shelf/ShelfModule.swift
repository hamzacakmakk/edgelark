import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Raf modülü

/// Dosya, bağlantı, metin ve görsel parçalarının park yeri.
///
/// Sürükle-bırak farkındalığı: Shell'deki `DragReveal` bir dosya kenara
/// sürüklendiğinde paneli açar; modül yalnız bırakılanı alır. Bırakılan öğe o anki
/// projeye etiketlenir; panelde aktif projenin öğeleri üstte, gerisi "Genel"
/// altında durur. Hiçbir öğe gizlenmez — park edilen şey kaybolmaz.
///
/// Shell'in bilmesi gerekenler:
/// - Panel açılırken `panelWillAppear(on:)`, kapanırken `panelWillDisappear()` çağrılır.
/// - Panel açıkken ⌘⇧V panodakini rafa ekler (yerel klavye monitörü).
/// - `.perchDragSessionDidBegin/End` bildirimleri peek şeridini vurgular.
@Observable
public final class ShelfModule: WorkspaceModule {
    // MARK: WorkspaceModule

    public static let id: ModuleID = .shelf
    public let title = "Raf"
    public let symbolName = "tray.full"
    public var preferredZones: [Zone] { [Zone(.trailing, .center)] }
    public var intrinsicSize: PanelSize { .tall }

    public var peekView: AnyView {
        AnyView(ShelfPeek(edge: hostEdge, count: items.count, isDragActive: isDragSessionActive))
    }

    public var expandedView: AnyView {
        AnyView(ShelfPanel(module: self))
    }

    // MARK: Shell'in kurduğu alanlar

    /// Panelin hangi kenarda durduğu — peek şeridinin yönü için. Shell ayarlar.
    public var hostEdge: ScreenEdge = .trailing

    /// Panel görünümünün yaşadığı pencere. Görünüm bildirir; ⌘⇧V yalnız bu
    /// pencere key iken yakalanır ki Notlar panelinden kısayol çalınmasın.
    @ObservationIgnored public weak var hostWindow: NSWindow?

    // MARK: Gözlemlenen durum

    /// Tüm öğeler, en yeni başta.
    public private(set) var items: [ShelfItem] = []
    /// Panelde gösterilen bölümler: aktif proje + Genel.
    public private(set) var sections = ShelfSections(project: [], general: [])
    /// Aktif proje; bırakılan öğeler buna etiketlenir.
    public private(set) var activeProject: Project?
    /// Ekranda bir sürükleme sürüyor ve raf hedef — peek vurgulanır.
    public private(set) var isDragSessionActive = false
    /// Panel açık mı?
    public private(set) var isPanelVisible = false
    /// Kullanıcıya gösterilecek hata; sessiz veri kaybı yok.
    public private(set) var errorMessage: String?
    /// Kısa süreli geri bildirim ("Kopyalandı").
    public private(set) var transientMessage: String?
    /// Diskten okuma sürüyor.
    public private(set) var isLoading = false

    // MARK: İç durum

    @ObservationIgnored private let store: ShelfStore
    @ObservationIgnored private let settings: PerchSettings
    @ObservationIgnored private let thumbnailer: ShelfThumbnailer
    @ObservationIgnored private let center: NotificationCenter
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []
    @ObservationIgnored private var keyMonitor: Any?
    @ObservationIgnored private var workQueue: Task<Void, Never>?
    @ObservationIgnored private var transientTask: Task<Void, Never>?

    /// - Parameters:
    ///   - store: Disk katmanı; testler geçici klasörlü örnek verir.
    ///   - settings: Öğe üst sınırı buradan okunur.
    ///   - thumbnailer: Küçük resim üreticisi.
    ///   - center: Sürükleme oturumu bildirimlerinin dinlendiği merkez.
    public init(
        store: ShelfStore = .shared,
        settings: PerchSettings = .shared,
        thumbnailer: ShelfThumbnailer = .shared,
        center: NotificationCenter = .default
    ) {
        self.store = store
        self.settings = settings
        self.thumbnailer = thumbnailer
        self.center = center

        let limit = settings.shelfMaximumItemCount
        enqueue { [weak self] in
            guard let self else { return }
            self.isLoading = true
            defer { self.isLoading = false }
            do {
                self.items = try await store.setMaximumItemCount(limit)
                self.recomputeSections()
            } catch {
                self.report(error)
            }
        }
        installDragSessionObservers()
    }

    deinit {
        MainActor.assumeIsolated {
            observers.forEach(center.removeObserver)
            removeKeyMonitor()
        }
    }

    // MARK: Bağlam

    /// Kullanıcı başka bir projeye geçti: bölümler yeniden kurulur, öğeler kalır.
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
            addFromPasteboard()
        case .refresh:
            await reload()
        case let .text(text):
            if let draft = ShelfDraft(string: text) { add(draft) }
        case let .named(name):
            switch name {
            case "paste": addFromPasteboard()
            case "clear": removeAllInScope()
            default: break
            }
        }
    }

    // MARK: Panel yaşam döngüsü

    public func panelWillAppear(on edge: ScreenEdge) {
        hostEdge = edge
        isPanelVisible = true
        installKeyMonitor()
    }

    public func panelWillDisappear() {
        isPanelVisible = false
        removeKeyMonitor()
    }

    // MARK: Ekleme

    /// Taslağı rafa ekler ve aktif projeye etiketler.
    public func add(_ draft: ShelfDraft, title: String? = nil) {
        let projectID = activeProject?.id
        enqueue { [weak self] in
            guard let self else { return }
            do {
                _ = try await self.store.add(draft, projectID: projectID, linkTitle: title)
                self.items = try await self.store.items()
                self.recomputeSections()
                self.errorMessage = nil
            } catch {
                self.report(error)
            }
        }
    }

    /// Panodakini rafa ekler (⌘⇧V veya eylem çubuğu).
    public func addFromPasteboard(_ pasteboard: NSPasteboard = .general) {
        let drafts = ShelfPasteboardReader.drafts(from: pasteboard)
        guard !drafts.isEmpty else {
            showTransient("Panoda uygun içerik yok")
            return
        }
        for entry in drafts { add(entry.draft, title: entry.title) }
        showTransient(drafts.count == 1 ? "Panodan eklendi" : "\(drafts.count) öğe eklendi")
    }

    /// Panele bırakılan sağlayıcıları işler. Senkron olarak kabul/ret döner;
    /// içerik arka planda okunup eklenir.
    /// - Returns: En az bir sağlayıcı okunabilir türdeyse `true`.
    public func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        let readable = providers.filter(ShelfDropReader.canRead)
        guard !readable.isEmpty else { return false }
        Task { @MainActor [weak self] in
            for provider in readable {
                guard let self, let result = await ShelfDropReader.draft(from: provider) else { continue }
                self.add(result.draft, title: result.title)
            }
        }
        return true
    }

    // MARK: Öğe eylemleri

    /// Öğeyi raftan siler; görselse blob'u da gider.
    public func remove(_ item: ShelfItem) {
        enqueue { [weak self] in
            guard let self else { return }
            do {
                self.items = try await self.store.remove(id: item.id)
                self.recomputeSections()
                await self.thumbnailer.forget(item.id)
                self.errorMessage = nil
            } catch {
                self.report(error)
            }
        }
    }

    /// Aktif kapsamdaki (proje ya da Genel) tüm öğeleri siler.
    public func removeAllInScope() {
        let projectID = activeProject?.id
        enqueue { [weak self] in
            guard let self else { return }
            do {
                self.items = try await self.store.removeAll(projectID: projectID)
                self.recomputeSections()
                self.errorMessage = nil
            } catch {
                self.report(error)
            }
        }
    }

    /// Öğeyi panoya kopyalar: dosya URL'si, bağlantı, metin veya görsel.
    public func copy(_ item: ShelfItem, to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        switch item.content {
        case .file:
            guard let url = item.resolvedFileURL() else { return }
            pasteboard.writeObjects([url as NSURL])
        case let .link(url, _):
            pasteboard.writeObjects([url as NSURL, url.absoluteString as NSString])
        case let .text(text):
            pasteboard.setString(text, forType: .string)
        case let .image(data):
            pasteboard.setData(data, forType: .png)
        }
        showTransient("Kopyalandı")
    }

    /// Dosyayı Finder'da seçili gösterir; dosya değilse hiçbir şey yapmaz.
    public func revealInFinder(_ item: ShelfItem) {
        guard let url = item.resolvedFileURL() else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Dosyayı varsayılan uygulamada, bağlantıyı tarayıcıda açar.
    public func open(_ item: ShelfItem) {
        switch item.content {
        case .file:
            guard let url = item.resolvedFileURL() else { return }
            NSWorkspace.shared.open(url)
        case let .link(url, _):
            NSWorkspace.shared.open(url)
        case .text, .image:
            break
        }
    }

    /// Satırın dışarıya sürüklenirken sunduğu içerik.
    public func itemProvider(for item: ShelfItem) -> NSItemProvider {
        ShelfDragWriter.itemProvider(for: item)
    }

    /// Satır küçük resmi; arka planda üretilir.
    public func thumbnail(for item: ShelfItem, pointSize: CGFloat, scale: CGFloat) async -> CGImage? {
        await thumbnailer.thumbnail(for: item, pointSize: pointSize, scale: scale)
    }

    // MARK: Yükleme

    /// Sıradaki tüm disk işleri bitene kadar bekler (testler ve kapanış için).
    public func awaitPendingWork() async {
        await workQueue?.value
    }

    /// Diskten yeniden okur (başka bir süreç dizini değiştirdiyse).
    public func reload() async {
        isLoading = true
        defer { isLoading = false }
        do {
            await store.invalidate()
            items = try await store.items()
            recomputeSections()
            errorMessage = nil
        } catch {
            report(error)
        }
    }

    // MARK: Klavye (⌘⇧V)

    /// Yalnız panel açıkken kurulur. Olay bizim penceremize geliyorsa yutulur.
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
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "v" else {
            return false
        }
        addFromPasteboard()
        return true
    }

    // MARK: Sürükleme oturumu

    /// `DragReveal` sürükleme başlayınca/bitince haber verir; peek vurgulanır.
    private func installDragSessionObservers() {
        // `Notification` Sendable değil; kimlik closure sınırını geçmeden çıkarılır.
        observers.append(center.addObserver(
            forName: .perchDragSessionDidBegin, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[PerchModuleNotification.moduleIDKey] as? String
            MainActor.assumeIsolated {
                guard let self, raw == Self.id.rawValue else { return }
                self.isDragSessionActive = true
            }
        })
        observers.append(center.addObserver(
            forName: .perchDragSessionDidEnd, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isDragSessionActive = false
            }
        })
    }

    // MARK: Yardımcılar

    private func recomputeSections() {
        sections = ShelfSections.partition(items, activeProjectID: activeProject?.id)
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

    private func report(_ error: any Error) {
        if let storeError = error as? ShelfStoreError {
            errorMessage = storeError.shortDescription
        } else {
            errorMessage = error.localizedDescription
        }
        PerchLog.store.error("Raf: \(error.localizedDescription, privacy: .public)")
    }

    /// Disk işlerini sıraya alır; ekleme ve silme birbirinin üstüne binmez.
    private func enqueue(_ operation: @escaping @MainActor () async -> Void) {
        let previous = workQueue
        workQueue = Task { @MainActor in
            await previous?.value
            await operation()
        }
    }
}

// MARK: - Pano okuma (⌘⇧V)

/// `NSPasteboard`'dan raf taslakları çıkarır. Öncelik: dosya → görsel → bağlantı → metin.
@MainActor
public enum ShelfPasteboardReader {
    /// Bir taslak ve varsa bağlantı başlığı.
    public typealias Entry = (draft: ShelfDraft, title: String?)

    /// Sayfa başlığını taşıyan pano türü (Safari, Chrome).
    public static let urlNameType = NSPasteboard.PasteboardType("public.url-name")

    public static func drafts(from pasteboard: NSPasteboard) -> [Entry] {
        let fileOptions: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: fileOptions) as? [URL], !urls.isEmpty {
            return urls.map { (ShelfDraft.file($0), nil) }
        }
        if let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff) {
            return [(.image(data), nil)]
        }
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL],
           let url = urls.first(where: { !$0.isFileURL }) {
            return [(.link(url), pasteboard.string(forType: urlNameType))]
        }
        if let string = pasteboard.string(forType: .string), let draft = ShelfDraft(string: string) {
            return [(draft, nil)]
        }
        return []
    }
}

// MARK: - Bırakma okuma (NSItemProvider)

/// Panele bırakılan `NSItemProvider`'ları taslağa çevirir.
/// Öncelik: dosya → görsel → bağlantı → metin.
@MainActor
public enum ShelfDropReader {
    /// Panelin kabul ettiği içerik türleri (`onDrop(of:)`).
    public static let acceptedTypes: [UTType] = [
        .fileURL, .url, .image, .png, .jpeg, .tiff, .utf8PlainText, .plainText, .text,
    ]

    /// Sayfa başlığını taşıyan tür.
    public static let urlNameType = UTType("public.url-name")

    /// Sağlayıcı kabul edilen türlerden birini taşıyor mu?
    public static func canRead(_ provider: NSItemProvider) -> Bool {
        acceptedTypes.contains { provider.hasItemConformingToTypeIdentifier($0.identifier) }
    }

    /// Sağlayıcının içeriğini okur. Okunamazsa `nil`.
    public static func draft(from provider: NSItemProvider) async -> ShelfPasteboardReader.Entry? {
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
           let data = await loadData(provider, type: .fileURL),
           let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL {
            return (.file(url), nil)
        }
        for type in [UTType.png, .jpeg, .tiff, .image]
        where provider.hasItemConformingToTypeIdentifier(type.identifier) {
            if let data = await loadData(provider, type: type), !data.isEmpty {
                return (.image(data), nil)
            }
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
           let data = await loadData(provider, type: .url),
           let url = URL(dataRepresentation: data, relativeTo: nil) {
            var title: String?
            if let urlNameType, provider.hasItemConformingToTypeIdentifier(urlNameType.identifier),
               let nameData = await loadData(provider, type: urlNameType) {
                title = String(data: nameData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return (ShelfDraft(url: url), title?.isEmpty == false ? title : nil)
        }
        for type in [UTType.utf8PlainText, .plainText, .text]
        where provider.hasItemConformingToTypeIdentifier(type.identifier) {
            if let data = await loadData(provider, type: type),
               let string = String(data: data, encoding: .utf8),
               let draft = ShelfDraft(string: string) {
                return (draft, nil)
            }
        }
        return nil
    }

    private static func loadData(_ provider: NSItemProvider, type: UTType) async -> Data? {
        await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(for: type) { @Sendable data, _ in
                continuation.resume(returning: data)
            }
        }
    }
}

// MARK: - Dışa sürükleme

/// Raf satırının dışarıya sürüklenirken pano'ya yazdığı içerik.
@MainActor
public enum ShelfDragWriter {
    public static func itemProvider(for item: ShelfItem) -> NSItemProvider {
        switch item.content {
        case .file:
            let url = item.resolvedFileURL() ?? item.url
            guard let url else { return NSItemProvider() }
            let provider = NSItemProvider(object: url as NSURL)
            // Finder ve çoğu uygulama `public.file-url` bekler; NSURL'in kendi
            // kaydına ek olarak açıkça sunulur.
            let bytes = url.dataRepresentation
            provider.registerDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier, visibility: .all) { @Sendable completion in
                completion(bytes, nil)
                return nil
            }
            return provider
        case let .link(url, title):
            let provider = NSItemProvider(object: url as NSURL)
            if let title, let data = title.data(using: .utf8) {
                provider.registerDataRepresentation(forTypeIdentifier: "public.url-name", visibility: .all) { @Sendable completion in
                    completion(data, nil)
                    return nil
                }
            }
            return provider
        case let .text(text):
            return NSItemProvider(object: text as NSString)
        case let .image(data):
            let provider = NSItemProvider()
            provider.registerDataRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { @Sendable completion in
                completion(data, nil)
                return nil
            }
            return provider
        }
    }
}
