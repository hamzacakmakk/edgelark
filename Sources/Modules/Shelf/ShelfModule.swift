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
/// - `.edgelarkDragSessionDidBegin/End` bildirimleri peek şeridini vurgular.
/// - `start()` ekran görüntüsü izleyicisini kurar; `stop()` bırakır. Yeni ekran
///   görüntüsünde (tercih açıksa) `.edgelarkModuleRequestsExpand` yollanır,
///   `userInfo["reason"] == "screenshot"`.
@Observable
public final class ShelfModule: WorkspaceModule {
    // MARK: WorkspaceModule

    public static let id: ModuleID = .shelf
    public let title = String(localized: "Shelf")
    public let symbolName = "tray.full"
    public var preferredZones: [Zone] { [Zone(.trailing, .center)] }
    public var intrinsicSize: PanelSize { .tall }

    public var peekView: AnyView {
        AnyView(ShelfPeek(
            edge: hostEdge,
            count: items.count,
            isDragActive: isDragSessionActive,
            showsNewBadge: freshScreenshotID != nil,
            pulseToken: freshScreenshotToken
        ))
    }

    /// `.edgelarkModuleRequestsExpand` gerekçesi: yeni ekran görüntüsü rafa girdi.
    public static let screenshotExpandReason = "screenshot"
    /// `.edgelarkModuleRequestsExpand` gerekçe anahtarı (diğer modüllerle aynı ad).
    public static let expandReasonKey = "reason"
    /// Yeni ekran görüntüsü rozetinin peek'te kaldığı süre.
    public static let freshScreenshotBadgeDuration: Duration = .seconds(5)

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
    /// Son 5 sn içinde rafa giren ekran görüntüsü; peek "yeni" rozetini gösterir.
    public private(set) var freshScreenshotID: UUID?
    /// Her yeni ekran görüntüsünde artar; peek bir kez nabız atar.
    public private(set) var freshScreenshotToken = 0
    /// Şu an metni okunan öğe.
    public private(set) var recognizingItemID: UUID?
    /// Ekran görüntüsü klasörü izleniyor mu? Boş durum "izliyor" diyebilmek için
    /// izleyicinin kurulmuş olmasına bakar; tercih ayrı bir sorudur.
    public private(set) var isWatchingScreenshots = false

    // MARK: İç durum

    @ObservationIgnored private let store: ShelfStore
    @ObservationIgnored private let settings: EdgelarkSettings
    @ObservationIgnored private let thumbnailer: ShelfThumbnailer
    @ObservationIgnored private let ocr: ShelfOCR
    @ObservationIgnored private let center: NotificationCenter
    @ObservationIgnored private let makeScreenshotWatcher: () -> ScreenshotWatcher
    @ObservationIgnored private var screenshotWatcher: ScreenshotWatcher?
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []
    @ObservationIgnored private var keyMonitor: Any?
    @ObservationIgnored private var workQueue: Task<Void, Never>?
    @ObservationIgnored private var transientTask: Task<Void, Never>?
    @ObservationIgnored private var freshTask: Task<Void, Never>?
    @ObservationIgnored private var ocrQueue: [UUID] = []
    @ObservationIgnored private var ocrTask: Task<Void, Never>?

    /// - Parameters:
    ///   - store: Disk katmanı; testler geçici klasörlü örnek verir.
    ///   - settings: Öğe üst sınırı ve ekran görüntüsü tercihleri buradan okunur.
    ///   - thumbnailer: Küçük resim üreticisi.
    ///   - ocr: Görsel metin tanıyıcı; testler sahte tanıyıcılı örnek verir.
    ///   - center: Sürükleme oturumu bildirimlerinin dinlendiği, açılma isteğinin
    ///     yollandığı merkez.
    ///   - makeScreenshotWatcher: `start()`'ta kurulan izleyici.
    public init(
        store: ShelfStore = .shared,
        settings: EdgelarkSettings = .shared,
        thumbnailer: ShelfThumbnailer = .shared,
        ocr: ShelfOCR = .shared,
        center: NotificationCenter = .default,
        makeScreenshotWatcher: @escaping () -> ScreenshotWatcher = { ScreenshotWatcher() }
    ) {
        self.store = store
        self.settings = settings
        self.thumbnailer = thumbnailer
        self.ocr = ocr
        self.center = center
        self.makeScreenshotWatcher = makeScreenshotWatcher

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
        installAddRequestObserver()
    }

    /// Başka modüllerin (ör. Pano'nun "Rafa gönder"i) rafa öğe eklemesi. Modüller
    /// birbirini tanımaz; yalnız metin/URL gönderir.
    private func installAddRequestObserver() {
        observers.append(center.addObserver(forName: .edgelarkShelfAddRequest, object: nil, queue: .main) { [weak self] note in
            let text = note.userInfo?[EdgelarkShelfAddRequestKey.text] as? String
            let urlString = note.userInfo?[EdgelarkShelfAddRequestKey.url] as? String
            MainActor.assumeIsolated {
                guard let self else { return }
                if let urlString, let url = URL(string: urlString) {
                    self.add(url.isFileURL ? .file(url) : .link(url))
                } else if let text, !text.isEmpty {
                    self.add(.text(text))
                }
            }
        })
    }

    deinit {
        MainActor.assumeIsolated {
            observers.forEach(center.removeObserver)
            removeKeyMonitor()
            screenshotWatcher?.stop()
            ocrTask?.cancel()
            freshTask?.cancel()
        }
    }

    // MARK: Ekran görüntüsü izleme

    /// Ekran görüntüsü klasörünü izlemeye başlar. Tercih kapalıyken de kurulur ama
    /// yeni dosyaları doğrulamaz — tercih uygulamayı yeniden başlatmadan işler.
    public func start() {
        guard screenshotWatcher == nil else { return }
        let watcher = makeScreenshotWatcher()
        let settings = settings
        watcher.isEnabled = { settings.shelfCapturesScreenshots }
        watcher.onScreenshot = { [weak self] url in
            Task { @MainActor [weak self] in
                await self?.ingestScreenshot(at: url)
            }
        }
        watcher.start()
        screenshotWatcher = watcher
        isWatchingScreenshots = true
    }

    /// İzlemeyi durdurur.
    public func stop() {
        screenshotWatcher?.stop()
        screenshotWatcher = nil
        isWatchingScreenshots = false
    }

    /// `shelf.capturesScreenshots` tercihi. Boş durum bunu izleyicinin hâliyle
    /// birlikte okur: izleyici ayakta ama tercih kapalıysa hiçbir şey rafa düşmez.
    public var capturesScreenshots: Bool { settings.shelfCapturesScreenshots }

    /// Doğrulanmış bir ekran görüntüsünü rafa alır: aktif projeye etiketler,
    /// peek'te "yeni" rozetini 5 sn gösterir, tercih açıksa paneli açtırır ve
    /// metnini okur. Tercih kapalıysa ya da dosya zaten raftaysa `nil`.
    @discardableResult
    public func ingestScreenshot(at url: URL) async -> ShelfItem? {
        guard settings.shelfCapturesScreenshots else { return nil }
        let standardized = url.standardizedFileURL
        guard !items.contains(where: { $0.url?.standardizedFileURL == standardized }) else { return nil }
        let projectID = activeProject?.id
        let item: ShelfItem? = await perform { [weak self] in
            guard let self else { return nil }
            do {
                let item = try await self.store.add(.file(standardized), projectID: projectID, isScreenshot: true)
                self.items = try await self.store.items()
                self.recomputeSections()
                self.errorMessage = nil
                return item
            } catch {
                self.report(error)
                return nil
            }
        }
        guard let item else { return nil }

        markFresh(item.id)
        if settings.shelfRevealsOnScreenshot {
            center.post(
                name: .edgelarkModuleRequestsExpand,
                object: nil,
                userInfo: [
                    EdgelarkModuleNotification.moduleIDKey: Self.id.rawValue,
                    Self.expandReasonKey: Self.screenshotExpandReason,
                ]
            )
        }
        scheduleOCR(for: [item.id])
        return item
    }

    /// Peek rozetini açar ve süre dolunca kapatır; yeni ekran görüntüsü süreyi sıfırlar.
    private func markFresh(_ id: UUID) {
        freshScreenshotID = id
        freshScreenshotToken &+= 1
        freshTask?.cancel()
        freshTask = Task { [weak self] in
            try? await Task.sleep(for: Self.freshScreenshotBadgeDuration)
            guard !Task.isCancelled, let self, self.freshScreenshotID == id else { return }
            self.freshScreenshotID = nil
        }
    }

    // MARK: Metin tanıma (OCR)

    /// Öğeleri OCR kuyruğuna ekler. Aynı anda tek görsel işlenir; kuyruktaki ya da
    /// zaten taranmış öğe tekrar girmez.
    public func scheduleOCR(for ids: [UUID]) {
        for id in ids where !ocrQueue.contains(id) && id != recognizingItemID {
            ocrQueue.append(id)
        }
        guard ocrTask == nil, !ocrQueue.isEmpty else { return }
        ocrTask = Task { [weak self] in
            await self?.drainOCRQueue()
        }
    }

    /// Kuyruk boşalana dek bekler (testler için).
    public func awaitPendingOCR() async {
        while let task = ocrTask {
            await task.value
        }
    }

    private func drainOCRQueue() async {
        while !ocrQueue.isEmpty, !Task.isCancelled {
            let id = ocrQueue.removeFirst()
            guard let item = items.first(where: { $0.id == id }), item.needsOCR,
                  let source = Self.ocrSource(for: item)
            else { continue }
            recognizingItemID = id
            let text: String
            do {
                text = try await ocr.recognizeText(in: source)
            } catch {
                // Okunamayan görsel "metin yok" sayılır; her açılışta yeniden denenmez.
                EdgelarkLog.store.notice("Shelf OCR: \(error.localizedDescription, privacy: .public)")
                text = ""
            }
            recognizingItemID = nil
            await perform { [weak self] in
                guard let self else { return }
                do {
                    self.items = try await self.store.setRecognizedText(text, forID: id)
                    self.recomputeSections()
                } catch {
                    self.report(error)
                }
            }
        }
        ocrTask = nil
    }

    /// OCR girdisi: görsel verisi ya da dosyanın güncel konumu.
    static func ocrSource(for item: ShelfItem) -> ShelfOCR.Source? {
        switch item.content {
        case let .image(data):
            return .data(data)
        case .file:
            return item.resolvedFileURL().map { .file($0) }
        case .link, .text:
            return nil
        }
    }

    /// Öğenin tanınan metnini panoya kopyalar. Metin yoksa hiçbir şey yapmaz.
    public func copyRecognizedText(_ item: ShelfItem, to pasteboard: NSPasteboard = .general) {
        guard let text = item.recognizedText, !text.isEmpty else {
            showTransient(String(localized: "No text in the image"))
            return
        }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        showTransient(String(localized: "Text copied"))
    }

    /// Aramaya uyan öğeler (ad + OCR metni + içerik), en yeni başta.
    public func items(matching query: String) -> [ShelfItem] {
        items.filter { $0.matches(query) }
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
        // Eski sürümden kalan ya da OCR'ı yarıda kalmış görseller panel açılınca taranır.
        scheduleOCR(for: items.filter(\.needsOCR).map(\.id))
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
                let item = try await self.store.add(draft, projectID: projectID, linkTitle: title)
                self.items = try await self.store.items()
                self.recomputeSections()
                self.errorMessage = nil
                if item.needsOCR { self.scheduleOCR(for: [item.id]) }
            } catch {
                self.report(error)
            }
        }
    }

    /// Panodakini rafa ekler (⌘⇧V veya eylem çubuğu).
    public func addFromPasteboard(_ pasteboard: NSPasteboard = .general) {
        let drafts = ShelfPasteboardReader.drafts(from: pasteboard)
        guard !drafts.isEmpty else {
            showTransient(String(localized: "Nothing usable on the clipboard"))
            return
        }
        for entry in drafts { add(entry.draft, title: entry.title) }
        showTransient(drafts.count == 1 ? String(localized: "Added from clipboard") : String(localized: "\(drafts.count) items added"))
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
        showTransient(String(localized: "Copied"))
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
            forName: .edgelarkDragSessionDidBegin, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[EdgelarkModuleNotification.moduleIDKey] as? String
            MainActor.assumeIsolated {
                guard let self, raw == Self.id.rawValue else { return }
                self.isDragSessionActive = true
            }
        })
        observers.append(center.addObserver(
            forName: .edgelarkDragSessionDidEnd, object: nil, queue: .main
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
        EdgelarkLog.store.error("Shelf: \(error.localizedDescription, privacy: .public)")
    }

    /// Disk işlerini sıraya alır; ekleme ve silme birbirinin üstüne binmez.
    private func enqueue(_ operation: @escaping @MainActor () async -> Void) {
        let previous = workQueue
        workQueue = Task { @MainActor in
            await previous?.value
            await operation()
        }
    }

    /// `enqueue` gibi sıraya girer, sonucu döndürür.
    private func perform<T: Sendable>(_ operation: @escaping @MainActor () async -> T) async -> T {
        let previous = workQueue
        let task = Task { @MainActor in
            await previous?.value
            return await operation()
        }
        workQueue = Task { @MainActor in _ = await task.value }
        return await task.value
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
            let provider = NSItemProvider()
            // Finder ve çoğu uygulama `public.file-url` bekler.
            let bytes = url.dataRepresentation
            provider.registerDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier, visibility: .all) { @Sendable completion in
                completion(bytes, nil)
                return nil
            }
            // Görsel dosyasının metni: metin alanına bırakınca OCR metni yapışır,
            // dosya kabul eden hedefler dosya URL'sini seçer. NSURL de kendi düz
            // metnini (yolu) sunduğu için OCR metni ondan önce kaydedilir — ilk
            // kayıt kazanır.
            registerRecognizedText(of: item, on: provider)
            provider.registerObject(url as NSURL, visibility: .all)
            provider.suggestedName = url.lastPathComponent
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
            registerRecognizedText(of: item, on: provider)
            return provider
        }
    }

    /// OCR metni varsa düz metin (`public.utf8-plain-text`) olarak eklenir.
    static func registerRecognizedText(of item: ShelfItem, on provider: NSItemProvider) {
        guard let text = item.recognizedText, !text.isEmpty, let data = text.data(using: .utf8) else { return }
        provider.registerDataRepresentation(forTypeIdentifier: UTType.utf8PlainText.identifier, visibility: .all) { @Sendable completion in
            completion(data, nil)
            return nil
        }
    }
}
