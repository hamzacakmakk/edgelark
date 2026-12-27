import Foundation

// MARK: - Reflog satırı

/// `.git/logs/HEAD` dosyasındaki tek satır.
///
/// Biçim: `<eski> <yeni> <ad> <e-posta> <zaman> <saat dilimi>\t<mesaj>`.
/// Mesaj `eylem: konu` şeklindedir; `commit: Faz 4`, `commit (amend): düzelt`,
/// `checkout: moving from a to b`, `reset: moving to HEAD~1` gibi.
nonisolated public struct ReflogEntry: Hashable, Sendable {
    public var oldHash: String
    public var newHash: String
    public var authorName: String
    public var authorEmail: String
    public var date: Date
    /// Mesajın iki noktaya kadar olan kısmı: `commit`, `commit (amend)`, `checkout`…
    public var action: String
    /// Mesajın iki noktadan sonrası, kırpılmış.
    public var subject: String

    public init(
        oldHash: String,
        newHash: String,
        authorName: String,
        authorEmail: String,
        date: Date,
        action: String,
        subject: String
    ) {
        self.oldHash = oldHash
        self.newHash = newHash
        self.authorName = authorName
        self.authorEmail = authorEmail
        self.date = date
        self.action = action
        self.subject = subject
    }

    /// Yeni bir commit üreten kayıt mı? `commit`, `commit (amend)`, `commit (initial)`,
    /// `commit (merge)` sayılır; `checkout`, `reset`, `pull`, `rebase` sayılmaz.
    public var isCommit: Bool { action.hasPrefix("commit") }
}

/// Reflog ayrıştırıcısı. Saf fonksiyonlar; testlenebilir.
nonisolated public enum ReflogParser {
    /// Tek satırı ayrıştırır. Sekme yoksa veya başlık eksikse `nil`.
    public static func parse(line: String) -> ReflogEntry? {
        guard let tab = line.firstIndex(of: "\t") else { return nil }
        let header = line[line.startIndex..<tab]
        let message = line[line.index(after: tab)...].trimmingCharacters(in: .whitespacesAndNewlines)

        let tokens = header.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        // en az: eski yeni ad <e-posta> zaman dilim
        guard tokens.count >= 6 else { return nil }
        let oldHash = tokens[0]
        let newHash = tokens[1]
        guard Self.isHex(oldHash), Self.isHex(newHash) else { return nil }
        let timezone = tokens[tokens.count - 1]
        let timestamp = tokens[tokens.count - 2]
        let email = tokens[tokens.count - 3]
        guard let seconds = TimeInterval(timestamp), email.hasPrefix("<"), email.hasSuffix(">") else {
            return nil
        }
        _ = timezone
        let name = tokens[2..<(tokens.count - 3)].joined(separator: " ")

        let action: String
        let subject: String
        if let colon = message.firstIndex(of: ":") {
            action = String(message[message.startIndex..<colon]).trimmingCharacters(in: .whitespaces)
            subject = String(message[message.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        } else {
            action = message
            subject = ""
        }

        return ReflogEntry(
            oldHash: oldHash,
            newHash: newHash,
            authorName: name,
            authorEmail: String(email.dropFirst().dropLast()),
            date: Date(timeIntervalSince1970: seconds),
            action: action,
            subject: subject
        )
    }

    /// Birden fazla satırı ayrıştırır; bozuk satırlar atlanır.
    public static func parse(lines text: String) -> [ReflogEntry] {
        text.split(separator: "\n", omittingEmptySubsequences: true).compactMap { parse(line: String($0)) }
    }

    private static func isHex(_ value: String) -> Bool {
        !value.isEmpty && value.allSatisfy { $0.isHexDigit }
    }
}

// MARK: - Git dizini çözümleme

/// Depo kökünden `logs/HEAD` yolunu bulur. Worktree'lerde `.git` bir dosyadır
/// (`gitdir: …`); o durumda asıl git dizini takip edilir.
nonisolated public enum GitDirectoryResolver {
    /// Depo kökünün git dizini (`.git` klasörü ya da worktree'nin gitdir'i).
    public static func gitDirectory(for root: URL) -> URL? {
        let dotGit = root.appending(path: ".git", directoryHint: .checkFileSystem)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dotGit.path, isDirectory: &isDirectory) else { return nil }
        if isDirectory.boolValue { return dotGit }

        guard let text = try? String(contentsOf: dotGit, encoding: .utf8) else { return nil }
        for rawLine in text.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("gitdir:") else { continue }
            let path = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
            guard !path.isEmpty else { return nil }
            if path.hasPrefix("/") {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
            return root.appending(path: path, directoryHint: .isDirectory).standardizedFileURL
        }
        return nil
    }

    /// `logs/HEAD` dosyasının yolu; depo değilse `nil`. Dosyanın var olması şart değildir.
    public static func headLogURL(for root: URL) -> URL? {
        gitDirectory(for: root)?
            .appending(path: "logs", directoryHint: .isDirectory)
            .appending(path: "HEAD", directoryHint: .notDirectory)
    }
}

// MARK: - İzleyici

/// Aktif projenin `.git/logs/HEAD` dosyasını `DispatchSource` ile izler ve yeni
/// eklenen satırları ayrıştırıp bildirir.
///
/// Yalnız izleme başladıktan **sonra** eklenen satırlar bildirilir; eski commit'ler
/// oturuma yazılmaz. Dosya yerinde küçülürse (gc, reflog expire) okuma konumu
/// dosyanın yeni sonuna çekilir; kalan eski satırlar yeniden bildirilmez.
/// Dosya silinip yeniden oluşturulursa (`rename`/`delete`; `reflog expire` dosyayı
/// kilit dosyası üzerinden yeniden yazar) izleme yeniden kurulur ve okuma yeni
/// dosyanın **sonundan** başlar — yeniden yazılan geçmiş oturuma dökülmez. Dosya
/// o an yoksa artan aralıklarla (0,5 sn → 30 sn) yeniden denenir.
nonisolated public final class GitCommitWatcher: @unchecked Sendable {
    /// Bildirilen kayıtları alan geri çağrı; MainActor'dan bağımsızdır.
    public typealias Handler = @Sendable ([ReflogEntry]) -> Void

    /// İzlenen dosya.
    public let logURL: URL

    private let handler: Handler
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var source: (any DispatchSourceFileSystemObject)?
    private var offset: UInt64 = 0
    private var stopped = false

    /// Yeniden açma denemeleri arasındaki ilk ve en uzun bekleme.
    static let reopenInitialDelay: TimeInterval = 0.5
    static let reopenMaximumDelay: TimeInterval = 30

    /// - Parameters:
    ///   - logURL: `logs/HEAD` yolu (bkz. ``GitDirectoryResolver/headLogURL(for:)``).
    ///   - queue: Olayların işleneceği kuyruk; varsayılan kendi seri kuyruğu.
    ///   - handler: Yeni satırlar geldiğinde çağrılır (yalnız ayrıştırılabilenler).
    public init(
        logURL: URL,
        queue: DispatchQueue = DispatchQueue(label: "com.hamzacakmak.edgelark.session.gitwatch", qos: .utility),
        handler: @escaping Handler
    ) {
        self.logURL = logURL
        self.queue = queue
        self.handler = handler
    }

    /// Depo kökünden izleyici kurar; depo değilse `nil`.
    public convenience init?(projectRoot: URL, handler: @escaping Handler) {
        guard let url = GitDirectoryResolver.headLogURL(for: projectRoot) else { return nil }
        self.init(logURL: url, handler: handler)
    }

    deinit { stop() }

    /// İzlemeyi başlatır. Dosya henüz yoksa `false` döner; çağıran taraf daha sonra
    /// yeniden deneyebilir.
    @discardableResult
    public func start() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        stopped = false
        return openSourceLocked()
    }

    /// İzlemeyi durdurur. İkinci çağrı zararsızdır.
    public func stop() {
        lock.lock()
        stopped = true
        let current = source
        source = nil
        lock.unlock()
        current?.cancel()
    }

    /// Dosyanın o anki uzunluğu; okunamıyorsa 0.
    private func currentSize() -> UInt64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: logURL.path)
        return (attributes?[.size] as? NSNumber)?.uint64Value ?? 0
    }

    /// Kilit tutulurken çağrılır.
    private func openSourceLocked() -> Bool {
        guard source == nil else { return true }
        let descriptor = open(logURL.path, O_EVTONLY)
        guard descriptor >= 0 else { return false }

        offset = currentSize()
        let created = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .extend, .delete, .rename],
            queue: queue
        )
        created.setEventHandler { [weak self] in
            guard let self else { return }
            self.handle(events: created.data)
        }
        created.setCancelHandler {
            close(descriptor)
        }
        created.resume()
        source = created
        return true
    }

    private func handle(events: DispatchSource.FileSystemEvent) {
        if events.contains(.delete) || events.contains(.rename) {
            reopenAfterDelay()
            return
        }
        drainNewLines()
    }

    /// Dosya yer değiştirdi: mevcut kaynağı kapat, kısa süre sonra yeniden aç.
    private func reopenAfterDelay() {
        lock.lock()
        let current = source
        source = nil
        let isStopped = stopped
        lock.unlock()
        current?.cancel()
        guard !isStopped else { return }
        scheduleReopen(after: Self.reopenInitialDelay)
    }

    /// Yeniden açmayı dener; dosya yoksa bekleme ikiye katlanarak (en çok
    /// ``reopenMaximumDelay``) yeniden dener. `stop()` zinciri keser.
    private func scheduleReopen(after delay: TimeInterval) {
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            guard !self.stopped else { self.lock.unlock(); return }
            // Konum `openSourceLocked` içinde yeni dosyanın boyutuna kurulur:
            // yeniden yazılan dosya baştan okunursa bütün geçmiş commit'ler
            // etkin oturuma yeni commit diye düşer.
            let opened = self.openSourceLocked()
            self.lock.unlock()
            if !opened {
                self.scheduleReopen(after: Self.nextReopenDelay(after: delay))
            }
        }
    }

    /// Bir sonraki yeniden açma beklemesi: ikiye katlanır, üst sınırda kalır.
    static func nextReopenDelay(after delay: TimeInterval) -> TimeInterval {
        min(max(delay, reopenInitialDelay) * 2, reopenMaximumDelay)
    }

    /// Son okunan konumdan dosya sonuna kadar olan satırları ayrıştırıp bildirir.
    private func drainNewLines() {
        lock.lock()
        guard !stopped else { lock.unlock(); return }
        let size = currentSize()
        if size < offset { offset = size }
        let start = offset
        lock.unlock()

        guard size > start, let handle = try? FileHandle(forReadingFrom: logURL) else { return }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: start)
        } catch {
            return
        }
        guard let data = try? handle.readToEnd(), !data.isEmpty,
              let text = String(data: data, encoding: .utf8)
        else { return }

        // Yarım satır (git yazmayı henüz bitirmemiş) bir sonraki olaya bırakılır.
        let complete: Substring
        if let lastNewline = text.lastIndex(of: "\n") {
            complete = text[text.startIndex...lastNewline]
        } else {
            return
        }
        let consumed = UInt64(complete.utf8.count)

        lock.lock()
        offset = start + consumed
        lock.unlock()

        let entries = ReflogParser.parse(lines: String(complete))
        guard !entries.isEmpty else { return }
        handler(entries)
    }
}
