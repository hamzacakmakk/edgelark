import AppKit
import Observation
import SwiftUI

// MARK: - Notlar modülü

/// Proje-scoped scratch notlar.
///
/// Her projenin kendi `.md` dosyası vardır ve bu dosya **kullanıcının kendi
/// klasöründe** durur (varsayılan `~/Documents/Edgelark/Notes/`). Bağlam değiştiğinde
/// modül önce yazılmamış değişiklikleri kaydeder, sonra yeni projenin dosyasına geçer;
/// proje çözümlenemiyorsa `Genel.md` dosyasına düşer.
///
/// Shell'in bilmesi gerekenler:
/// - Panel açılırken `panelWillAppear()`, kapanırken `panelWillDisappear()` çağrılır.
/// - `onDismissRequest` kurulmalıdır (ya da `.edgelarkModuleRequestsDismiss` dinlenir).
/// - Panel penceresi key yapılmalıdır, aksi halde editöre imleç düşmez.
@Observable
public final class NotesModule: WorkspaceModule {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    // MARK: WorkspaceModule

    public static let id: ModuleID = .notes
    public let title = String(localized: "Notes")
    public let symbolName = "note.text"
    public var preferredZones: [Zone] { [Zone(.leading, .center)] }
    public var intrinsicSize: PanelSize { .tall }
    /// Editör sabit yükseklik ister; boş notta panel küçülüp büyümesin.
    public var hugsContent: Bool { false }

    public var peekView: AnyView {
        AnyView(NotesPeek(edge: hostEdge, unfinishedCount: unfinishedTaskCount))
    }

    public var expandedView: AnyView {
        AnyView(NotesPanel(module: self))
    }

    // MARK: Shell'in kurduğu alanlar

    /// Panelin hangi kenarda durduğu — peek şeridinin yönü için. Shell ayarlar.
    public var hostEdge: ScreenEdge = .leading

    /// Panel kapatılmak istendiğinde çağrılır. Shell kurar; modül Shell'i tanımaz.
    @ObservationIgnored public var onDismissRequest: ((ModuleID) -> Void)?

    // MARK: Gözlemlenen durum

    /// Editördeki metin. Yazma yolu tek: `editorDidChangeText(_:)`.
    public private(set) var text: String = ""
    /// Şu an açık olan not dosyası.
    public private(set) var noteURL: URL?
    /// Panelde gösterilen kapsam adı: proje adı veya "Genel".
    public private(set) var scopeTitle: String = NotesIndex.fallbackBaseName
    /// Diske yazılmamış değişiklik var mı?
    public private(set) var isDirty = false
    /// Son başarılı kaydetme anı.
    public private(set) var lastSavedAt: Date?
    /// Kullanıcıya gösterilecek hata. Kaydetme başarısızsa burası dolar ve panel
    /// kapanmaz — sessiz veri kaybı yok.
    public private(set) var errorMessage: String?
    /// Nottaki görevler.
    public private(set) var tasks: [NoteTask] = []
    /// Tamamlanmamış görev sayısı — peek rozeti.
    public private(set) var unfinishedTaskCount = 0
    /// Değeri her arttığında editör imleci kendine alır.
    public private(set) var focusToken = 0
    /// Dosya değiştirme / okuma sürüyor.
    public private(set) var isLoading = false

    // MARK: İç durum

    /// Diskle son senkron olduğumuz metin — çakışma çözümünün referansı.
    @ObservationIgnored private var baseline = ""
    @ObservationIgnored private let fileStore: FileStore
    @ObservationIgnored private let settings: EdgelarkSettings
    @ObservationIgnored private var activeProject: Project?
    @ObservationIgnored private var autosaveTask: Task<Void, Never>?
    @ObservationIgnored private var workQueue: Task<Void, Never>?
    @ObservationIgnored private var appendObserver: (any NSObjectProtocol)?

    public init(fileStore: FileStore = .shared, settings: EdgelarkSettings = .shared) {
        self.fileStore = fileStore
        self.settings = settings

        // Başka modüller (ör. Session özeti) nota metin ekletmek için bu bildirimi
        // gönderir; Notes kimseyi tanımaz, yalnız metni alır.
        appendObserver = NotificationCenter.default.addObserver(
            forName: .edgelarkNotesAppendRequest, object: nil, queue: .main
        ) { [weak self] note in
            let text = note.userInfo?[EdgelarkSessionNotificationKey.text] as? String
            MainActor.assumeIsolated {
                guard let self, let text, !text.isEmpty else { return }
                self.append(line: text)
            }
        }

        let directory = settings.notesDirectory
        enqueue { [weak self] in
            guard let self else { return }
            do {
                try await fileStore.setNotesDirectory(directory)
                try await fileStore.prepareDirectories()
            } catch {
                self.report(error)
            }
            await self.loadNote(for: nil)
        }
    }

    // MARK: Bağlam

    /// Kullanıcı başka bir projeye geçti: **önce kaydet, sonra geç.**
    public func contextDidChange(_ context: WorkContext) {
        let project = context.project
        guard project?.id != activeProject?.id else { return }
        activeProject = project

        enqueue { [weak self] in
            guard let self else { return }
            await self.flushPendingSave()
            await self.loadNote(for: project)
        }
    }

    public func handle(_ intent: ModuleIntent) async {
        switch intent {
        case .primary:
            requestFocus()
        case .refresh:
            await reloadFromDisk()
        case let .text(line):
            append(line: line)
        case let .named(name):
            if name == "reveal" { revealInFinder() }
        }
    }

    // MARK: Panel yaşam döngüsü

    /// Panel açılıyor: imleç hazırlanır, dosya diskten tazelenir.
    ///
    /// Dosya Edgelark dışında değiştiyse diskteki hâli kazanır; editörde yazılmamış
    /// metin varsa kaybolmaz, `## Edgelark'tan kurtarılan` başlığıyla altına eklenir.
    public func panelWillAppear(on edge: ScreenEdge) {
        hostEdge = edge
        panelWillAppear()
    }

    public func panelWillAppear() {
        requestFocus()
        enqueue { [weak self] in
            await self?.reloadFromDisk()
        }
    }

    /// Panel kapanıyor: bekleyen değişiklikler yazılır.
    public func panelWillDisappear() {
        enqueue { [weak self] in
            await self?.flushPendingSave()
        }
    }

    /// Escape: önce kaydet, sonra Shell'den kapanma iste.
    /// Kaydetme başarısızsa panel kapanmaz — hata görünür kalır.
    public func requestDismiss() {
        enqueue { [weak self] in
            guard let self else { return }
            let saved = await self.flushPendingSave()
            guard saved else { return }
            self.onDismissRequest?(Self.id)
            NotificationCenter.default.post(
                name: .edgelarkModuleRequestsDismiss,
                object: nil,
                userInfo: [EdgelarkModuleNotification.moduleIDKey: Self.id.rawValue]
            )
        }
    }

    /// Editöre odaklanma isteği. Editör `focusToken` değişimini izler.
    public func requestFocus() {
        focusToken &+= 1
    }

    // MARK: Editör köprüsü

    /// Editör metni değiştirdi: sayaçlar tazelenir, otomatik kaydetme kurulur.
    public func editorDidChangeText(_ newText: String) {
        guard newText != text else { return }
        text = newText
        isDirty = newText != baseline
        recomputeTasks()
        scheduleAutosave()
    }

    /// Markdown düzenlemesini uygular (görev listesi ve kısayollar için).
    public func apply(_ edit: NoteTextEdit) {
        editorDidChangeText(edit.applied(to: text))
    }

    /// Görevi işaretler / işareti kaldırır.
    public func setTask(_ task: NoteTask, done: Bool) {
        guard tasks.contains(task) else { return }
        apply(NoteMarkdown.setDone(done, for: task, in: text))
    }

    /// Notun sonuna bir satır ekler (komut paletinden gelen metin).
    public func append(line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var next = text
        if !next.isEmpty, !next.hasSuffix("\n") { next += "\n" }
        next += trimmed + "\n"
        editorDidChangeText(next)
        enqueue { [weak self] in
            await self?.saveIfNeeded()
        }
    }

    /// Not dosyasını Finder'da gösterir — "notlar sende" sözünün somut hâli.
    public func revealInFinder() {
        guard let noteURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([noteURL])
    }

    // MARK: Klasör

    /// Kullanıcı not klasörünü değiştirdi. Mevcut dosyalar isteğe bağlı olarak taşınır.
    public func applyNotesDirectory(_ url: URL, movingExistingFiles: Bool = true) {
        settings.notesDirectory = url
        enqueue { [weak self] in
            guard let self else { return }
            await self.flushPendingSave()
            do {
                let skipped = try await self.fileStore.moveNotes(to: url, movingExistingFiles: movingExistingFiles)
                if !skipped.isEmpty {
                    EdgelarkLog.store.notice("Notes that couldn't be moved: \(skipped.count, privacy: .public)")
                }
            } catch {
                self.report(error)
            }
            await self.loadNote(for: self.activeProject)
        }
    }

    // MARK: Kaydetme

    /// Bekleyen otomatik kaydetmeyi iptal edip hemen yazar.
    /// - Returns: Yazma başarılıysa `true`.
    @discardableResult
    public func flushPendingSave() async -> Bool {
        autosaveTask?.cancel()
        autosaveTask = nil
        return await saveIfNeeded()
    }

    /// Değişiklik varsa diske yazar. Hata olursa yutulmaz: `errorMessage` dolar.
    @discardableResult
    public func saveIfNeeded(force: Bool = false) async -> Bool {
        guard force || isDirty else { return true }
        guard let url = noteURL else { return false }

        let pending = text
        do {
            _ = try await fileStore.write(pending, to: url)
            baseline = pending
            isDirty = text != baseline
            lastSavedAt = .now
            errorMessage = nil
            return true
        } catch {
            report(error)
            return false
        }
    }

    private func scheduleAutosave() {
        autosaveTask?.cancel()
        let delay = settings.notesAutosaveDelay
        autosaveTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.enqueue { [weak self] in
                await self?.saveIfNeeded()
            }
        }
    }

    // MARK: Yükleme

    private func loadNote(for project: Project?) async {
        isLoading = true
        defer { isLoading = false }
        do {
            let url = try await fileStore.noteURL(for: project)
            let snapshot = try await fileStore.snapshot(of: url)
            noteURL = url
            scopeTitle = project?.name ?? NotesIndex.fallbackBaseName
            text = snapshot?.text ?? ""
            baseline = text
            isDirty = false
            errorMessage = nil
            recomputeTasks()
        } catch {
            report(error)
        }
    }

    /// Diskteki hâli alır ve çakışmayı çözer.
    private func reloadFromDisk() async {
        guard let url = noteURL else {
            await loadNote(for: activeProject)
            return
        }
        do {
            let snapshot = try await fileStore.snapshot(of: url)
            let disk = snapshot?.text ?? ""
            switch NoteMerge.resolve(base: baseline, disk: disk, local: text) {
            case .unchanged:
                baseline = disk
                isDirty = false
            case let .useDisk(diskText):
                text = diskText
                baseline = diskText
                isDirty = false
                recomputeTasks()
            case .keepLocal:
                break
            case let .merged(mergedText):
                text = mergedText
                isDirty = true
                recomputeTasks()
                EdgelarkLog.store.notice(
                    "Merged a note conflict: \(url.lastPathComponent, privacy: .public)"
                )
                await saveIfNeeded(force: true)
            }
            errorMessage = nil
        } catch {
            report(error)
        }
    }

    // MARK: Yardımcılar

    private func recomputeTasks() {
        tasks = NoteMarkdown.tasks(in: text)
        unfinishedTaskCount = tasks.count { !$0.isDone }
    }

    private func report(_ error: any Error) {
        if let storeError = error as? FileStoreError {
            errorMessage = storeError.shortDescription
        } else {
            errorMessage = error.localizedDescription
        }
        EdgelarkLog.store.error("Notes: \(error.localizedDescription, privacy: .public)")
    }

    /// Disk işlerini sıraya alır: iki bağlam değişimi üst üste gelse bile
    /// "önce kaydet, sonra geç" sırası bozulmaz.
    private func enqueue(_ operation: @escaping @MainActor () async -> Void) {
        let previous = workQueue
        workQueue = Task { @MainActor in
            await previous?.value
            await operation()
        }
    }
}
