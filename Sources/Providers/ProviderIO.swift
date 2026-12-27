import Foundation
import SQLite3

/// Sağlayıcıların ortak, MainActor'dan bağımsız yardımcıları:
/// dosya kuyruğu okuma, süreç canlılığı, zaman aşımlı CLI çağrısı, salt-okunur SQLite.
///
/// Hepsi `nonisolated`'dır; ağır iş asla MainActor'da yapılmaz.
nonisolated public enum ProviderIO {

    // MARK: - Dosya

    /// Bir dosyanın **son** `maxBytes` baytını okur ve satırlara böler.
    ///
    /// Claude Code oturum kayıtları 11 MB'a kadar çıkabiliyor; tamamını okumak
    /// hem yavaş hem gereksiz. İlk (muhtemelen yarım) satır atılır.
    public static func tailLines(of url: URL, maxBytes: Int = 512 * 1024) -> [String] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }

        let size = (try? handle.seekToEnd()) ?? 0
        let offset = size > UInt64(maxBytes) ? size - UInt64(maxBytes) : 0
        try? handle.seek(toOffset: offset)
        guard let data = try? handle.readToEnd(), !data.isEmpty else { return [] }

        // Bölme **bayt** üzerinden yapılır, `String` üzerinden değil.
        // `String.split(separator:)` grafem kümesi sınırlarını çözer; 1 MB'lık bir
        // transcript kuyruğunda bu tek başına yoklamanın neredeyse tamamını yiyordu
        // (örnekleme: sağlayıcı süresinin %95'i `Collection.split`'te). Satır sonu
        // ASCII bir bayt; onu aramak için Unicode'a girmeye gerek yok.
        var lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true)
            .map { String(decoding: $0, as: UTF8.self) }
        // Kuyruktan okuduysak ilk satır yarım kalmış olabilir.
        if offset > 0, !lines.isEmpty { lines.removeFirst() }
        return lines
    }

    /// Bir dosyanın ilk satırını okur (Codex `session_meta` için).
    public static func firstLine(of url: URL, maxBytes: Int = 128 * 1024) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maxBytes), !data.isEmpty else { return nil }
        // Aynı sebeple bayt üzerinden: bkz. `tailLines`.
        return data.split(separator: UInt8(ascii: "\n"), maxSplits: 1, omittingEmptySubsequences: true)
            .first
            .map { String(decoding: $0, as: UTF8.self) }
    }

    /// Dosyanın son değişiklik zamanı; okunamazsa `nil`.
    public static func modificationDate(of url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    /// Bir dizindeki dosyaları, verilen uzantıya göre süzüp değişiklik zamanına
    /// göre **yeniden eskiye** sıralar.
    public static func filesByRecency(
        in directory: URL,
        pathExtension: String?,
        limit: Int = .max
    ) -> [(url: URL, modified: Date)] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else { return [] }

        return entries
            .filter { pathExtension == nil || $0.pathExtension == pathExtension }
            .compactMap { url -> (URL, Date)? in
                guard let values = try? url.resourceValues(forKeys: Set(keys)),
                      values.isRegularFile == true,
                      let modified = values.contentModificationDate
                else { return nil }
                return (url, modified)
            }
            .sorted { $0.1 > $1.1 }
            .prefix(limit)
            .map { (url: $0.0, modified: $0.1) }
    }

    /// Bir ağacın altındaki tüm dosyaları değişiklik zamanına göre sıralar.
    /// Codex `sessions/YYYY/MM/DD/` gibi tarih ağaçları için.
    public static func filesByRecencyRecursive(
        in directory: URL,
        pathExtension: String?,
        limit: Int = 40
    ) -> [(url: URL, modified: Date)] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        guard let walker = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var found: [(URL, Date)] = []
        for case let url as URL in walker {
            if let pathExtension, url.pathExtension != pathExtension { continue }
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true,
                  let modified = values.contentModificationDate
            else { continue }
            found.append((url, modified))
        }
        return found.sorted { $0.1 > $1.1 }.prefix(limit).map { (url: $0.0, modified: $0.1) }
    }

    // MARK: - Süreç

    /// Verilen pid hâlâ yaşıyor mu? `kill(pid, 0)` ile sinyal göndermeden sorar.
    ///
    /// `EPERM` de "yaşıyor ama bize ait değil" demektir, canlı sayılır.
    public static func processIsAlive(_ pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    // MARK: - Zaman

    /// Kesirli saniyeli ve kesirsiz ISO 8601 damgalarını çözer.
    /// Claude Code `2026-09-21T11:11:21.650Z`, Codex ise her iki biçimi de yazıyor.
    /// `Date.ISO8601FormatStyle` `Sendable`'dır; `ISO8601DateFormatter` değildir,
    /// bu yüzden Swift 6 katı eşzamanlılığında biçim stilleri kullanılır.
    public static func parseISO8601(_ text: String) -> Date? {
        guard !text.isEmpty else { return nil }
        if let date = try? iso8601Fractional.parse(text) { return date }
        return try? iso8601Plain.parse(text)
    }

    private static let iso8601Fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let iso8601Plain = Date.ISO8601FormatStyle()

    /// `yyyy-MM-dd` biçimindeki bir günü UTC gün başına çevirir
    /// (Copilot `quota_reset_date`).
    public static func parseDayStamp(_ text: String) -> Date? {
        try? dayStyle.parse(text)
    }

    private static let dayStyle = Date.ISO8601FormatStyle(
        dateSeparator: .dash,
        timeZone: TimeZone(identifier: "UTC") ?? .gmt
    )
    .year().month().day()

    /// Milisaniye cinsinden epoch damgasını `Date`'e çevirir (Claude Code `startedAt`).
    public static func dateFromEpochMilliseconds(_ milliseconds: Double) -> Date? {
        guard milliseconds > 0, milliseconds.isFinite else { return nil }
        return Date(timeIntervalSince1970: milliseconds / 1000)
    }

    /// Saniye cinsinden epoch damgasını `Date`'e çevirir (Codex `resets_at`).
    public static func dateFromEpochSeconds(_ seconds: Double) -> Date? {
        guard seconds > 0, seconds.isFinite else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    // MARK: - Yardımcı komutlar

    /// Bir yardımcı programı olağan kurulum yollarında ve `PATH` içinde arar.
    ///
    /// Edgelark bir accessory uygulama olarak Finder'dan açıldığında kabuk `PATH`'i
    /// miras almaz; bu yüzden Homebrew yolları elle denenir.
    public static func locateExecutable(_ name: String) -> URL? {
        var candidates = [
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "/usr/bin/\(name)",
            "/bin/\(name)",
        ]
        if let path = ProcessInfo.processInfo.environment["PATH"] {
            candidates.append(contentsOf: path.split(separator: ":").map { "\($0)/\(name)" })
        }
        for candidate in candidates where FileManager.default.isExecutableFile(atPath: candidate) {
            return URL(fileURLWithPath: candidate)
        }
        return nil
    }

    /// Bir yardımcı programı zaman aşımlı ve **iptal edilebilir** biçimde çalıştırır.
    ///
    /// Ağ çağrısı yapan sağlayıcılar (Copilot `gh api`) bu yolu kullanır:
    /// `Task` iptal edilirse süreç sonlandırılır, `timeout` dolarsa da öyle.
    public static func run(
        _ executable: URL,
        arguments: [String],
        timeout: TimeInterval = 10,
        environment: [String: String]? = nil
    ) async throws -> CommandResult {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment ?? ProcessInfo.processInfo.environment
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice

        let box = ProcessBox(process)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<CommandResult, any Error>) in
                let resumed = ResumeGate()
                let out = PipeDrain()
                let err = PipeDrain()
                process.terminationHandler = { finished in
                    // Borular süreç koşarken boşaltılıyor; burada yalnız EOF beklenir.
                    // Boruyu devralan bir torun süreç EOF'u geciktirebilir: en çok
                    // 1 sn beklenir, o ana kadar okunan döner.
                    let status = finished.terminationStatus
                    DispatchQueue.global(qos: .utility).async {
                        _ = out.group.wait(timeout: .now() + 1)
                        _ = err.group.wait(timeout: .now() + 1)
                        guard resumed.claim() else { return }
                        continuation.resume(
                            returning: CommandResult(
                                status: status,
                                standardOutput: out.data,
                                standardError: err.data
                            )
                        )
                    }
                }
                do {
                    try process.run()
                } catch {
                    if resumed.claim() { continuation.resume(throwing: error) }
                    return
                }
                // Borular yalnız sonlanmada okunursa 64 KB'ı aşan çıktıda süreç
                // yazamaz, çıkamaz; zaman aşımına kadar kilitlenirdi.
                out.start(outPipe.fileHandleForReading)
                err.start(errPipe.fileHandleForReading)
                // Zaman aşımı gözcüsü — süreç asılı kalırsa öldürür.
                Task.detached {
                    try? await Task.sleep(for: .seconds(timeout))
                    box.terminate()
                    if resumed.claim() {
                        continuation.resume(throwing: ProviderError.timedOut(seconds: Int(timeout)))
                    }
                }
            }
        } onCancel: {
            box.terminate()
        }
    }

    /// Bir görevin sonucunu en çok `seconds` kadar bekler.
    ///
    /// Görev süresi içinde bitmezse iptal edilir ve `ProviderError.timedOut`
    /// fırlatılır — ama görevin bitmesi **beklenmez**: senkron bir çağrıda
    /// (keychain, `security`) asılı kalmış bir yoklama iptali duymaz; onu
    /// beklemek çağıranı da sonsuza dek dondururdu. Çağıran iptal edilirse
    /// görev de iptal edilir ve hemen `CancellationError` fırlatılır.
    public static func awaitResult<T: Sendable>(
        of task: Task<T, any Error>,
        deadline seconds: TimeInterval
    ) async throws -> T {
        let race = DeadlineRace<T>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, any Error>) in
                race.install(continuation)
                let timer = Task.detached {
                    try? await Task.sleep(for: .seconds(seconds))
                    guard !Task.isCancelled else { return }
                    if race.finish(.failure(ProviderError.timedOut(seconds: Int(seconds.rounded())))) {
                        task.cancel()
                    }
                }
                Task.detached {
                    let outcome = await task.result
                    timer.cancel()
                    race.finish(outcome)
                }
            }
        } onCancel: {
            task.cancel()
            race.finish(.failure(CancellationError()))
        }
    }

    /// Bir yardımcı komutun sonucu.
    public struct CommandResult: Sendable {
        public var status: Int32
        public var standardOutput: Data
        public var standardError: Data

        /// Standart çıktının metin hâli.
        public var text: String { String(decoding: standardOutput, as: UTF8.self) }
        /// Standart hatanın ilk satırı — kullanıcıya gösterilecek kadar kısa.
        public var errorLine: String {
            String(decoding: standardError, as: UTF8.self)
                .split(separator: "\n").first.map(String.init)?
                .trimmingCharacters(in: .whitespaces) ?? "unknown error"
        }
    }

    // MARK: - SQLite (salt okunur)

    /// VS Code türevlerinin `state.vscdb` dosyasından anahtar/değer okur.
    ///
    /// Dosya editör tarafından açık olabilir; bu yüzden salt-okunur URI ile
    /// açılır, başarısız olursa geçici bir kopya üzerinden denenir.
    public static func readKeyValueTable(
        at url: URL,
        table: String,
        keyColumn: String = "key",
        valueColumn: String = "value",
        keyPrefixes: [String]
    ) throws -> [String: String] {
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw ProviderError.notInstalled(url.lastPathComponent)
        }
        do {
            return try readKeyValueTableDirect(
                path: "file:\(url.path)?mode=ro",
                table: table,
                keyColumn: keyColumn,
                valueColumn: valueColumn,
                keyPrefixes: keyPrefixes
            )
        } catch {
            // Kilitli olabilir — anlık kopya üzerinden oku.
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent("edgelark-\(UUID().uuidString).sqlite")
            defer { try? FileManager.default.removeItem(at: copy) }
            try FileManager.default.copyItem(at: url, to: copy)
            return try readKeyValueTableDirect(
                path: "file:\(copy.path)?mode=ro",
                table: table,
                keyColumn: keyColumn,
                valueColumn: valueColumn,
                keyPrefixes: keyPrefixes
            )
        }
    }

    private static func readKeyValueTableDirect(
        path: String,
        table: String,
        keyColumn: String,
        valueColumn: String,
        keyPrefixes: [String]
    ) throws -> [String: String] {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK, let database = handle else {
            if handle != nil { sqlite3_close(handle) }
            throw ProviderError.schemaChanged(String(localized: "Couldn't open SQLite"))
        }
        defer { sqlite3_close(database) }

        // Tablo/sütun adları şemadan gelir, kullanıcı girdisinden değil;
        // değerler yine de bind edilir.
        let clause = keyPrefixes.isEmpty
            ? ""
            : " WHERE " + keyPrefixes.indices.map { "\(keyColumn) LIKE ?\($0 + 1)" }.joined(separator: " OR ")
        let sql = "SELECT \(keyColumn), \(valueColumn) FROM \(table)\(clause)"

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let query = statement else {
            throw ProviderError.schemaChanged(String(localized: "Couldn't read table `\(table)`"))
        }
        defer { sqlite3_finalize(query) }

        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, prefix) in keyPrefixes.enumerated() {
            sqlite3_bind_text(query, Int32(index + 1), prefix, -1, transient)
        }

        var rows: [String: String] = [:]
        while sqlite3_step(query) == SQLITE_ROW {
            guard let keyPointer = sqlite3_column_text(query, 0) else { continue }
            let key = String(cString: keyPointer)
            let value: String
            if let textPointer = sqlite3_column_text(query, 1) {
                value = String(cString: textPointer)
            } else if let blob = sqlite3_column_blob(query, 1) {
                let count = Int(sqlite3_column_bytes(query, 1))
                value = String(decoding: Data(bytes: blob, count: count), as: UTF8.self)
            } else {
                continue
            }
            rows[key] = value
        }
        return rows
    }
}

/// `Process`'e iptal/zaman aşımı yollarından güvenle dokunmak için ince sarmalayıcı.
nonisolated private final class ProcessBox: @unchecked Sendable {
    private let process: Process
    private let lock = NSLock()

    init(_ process: Process) { self.process = process }

    func terminate() {
        lock.lock(); defer { lock.unlock() }
        if process.isRunning { process.terminate() }
    }
}

/// Bir borunun çıktısını süreç koşarken arka planda toplar.
nonisolated private final class PipeDrain: @unchecked Sendable {
    let group = DispatchGroup()
    private let lock = NSLock()
    private var collected = Data()

    var data: Data {
        lock.lock(); defer { lock.unlock() }
        return collected
    }

    func start(_ handle: FileHandle) {
        group.enter()
        DispatchQueue.global(qos: .utility).async { [self] in
            // Parça parça: EOF gelmeden de o ana kadarki çıktı okunabilsin.
            let descriptor = handle.fileDescriptor
            var buffer = [UInt8](repeating: 0, count: 64 * 1024)
            while true {
                let count = buffer.withUnsafeMutableBytes { read(descriptor, $0.baseAddress, $0.count) }
                if count > 0 {
                    lock.lock()
                    collected.append(contentsOf: buffer[0..<count])
                    lock.unlock()
                } else if count < 0, errno == EINTR {
                    continue
                } else {
                    break
                }
            }
            group.leave()
        }
    }
}

/// ``ProviderIO/awaitResult(of:deadline:)`` yarışının durumu: ilk biten
/// (görev, zaman aşımı ya da iptal) continuation'ı sonlandırır.
nonisolated private final class DeadlineRace<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, any Error>?
    /// Continuation kurulmadan gelen sonuç (ör. çok erken iptal).
    private var early: Result<T, any Error>?
    private var done = false

    func install(_ continuation: CheckedContinuation<T, any Error>) {
        lock.lock()
        if let early {
            self.early = nil
            lock.unlock()
            continuation.resume(with: early)
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    /// Yarışı kazanan buysa `true`.
    @discardableResult
    func finish(_ outcome: Result<T, any Error>) -> Bool {
        lock.lock()
        guard !done else { lock.unlock(); return false }
        done = true
        guard let continuation else {
            early = outcome
            lock.unlock()
            return true
        }
        self.continuation = nil
        lock.unlock()
        continuation.resume(with: outcome)
        return true
    }
}

/// Bir continuation'ın yalnız bir kez resume edilmesini garanti eder.
nonisolated private final class ResumeGate: @unchecked Sendable {
    private var used = false
    private let lock = NSLock()

    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if used { return false }
        used = true
        return true
    }
}

// MARK: - Esnek JSON

/// Şeması bilinmeyen JSON parçalarını çökmeden gezmek için değer tipi.
///
/// Claude Code'un `error.rateLimits` alanı bu makinede hep `null` geldi; alan
/// dolduğunda şeklini bilmediğimiz için tahmin etmek yerine bu tiple gezip
/// tanıdığımız anahtarları arıyoruz.
nonisolated public enum JSONValue: Hashable, Codable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null; return }
        if let value = try? container.decode(Bool.self) { self = .bool(value); return }
        if let value = try? container.decode(Double.self) { self = .number(value); return }
        if let value = try? container.decode(String.self) { self = .string(value); return }
        if let value = try? container.decode([JSONValue].self) { self = .array(value); return }
        if let value = try? container.decode([String: JSONValue].self) { self = .object(value); return }
        self = .null
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    /// Nesne alanına erişim; nesne değilse `nil`.
    public subscript(key: String) -> JSONValue? {
        if case .object(let dictionary) = self { return dictionary[key] }
        return nil
    }

    /// Sayı değeri; sayı ya da sayıya benzeyen metin ise döner.
    public var doubleValue: Double? {
        switch self {
        case .number(let value): value
        case .string(let value): Double(value)
        default: nil
        }
    }

    /// Metin değeri.
    public var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    /// `null` mu?
    public var isNull: Bool { self == .null }

    /// Ağaçta verilen anahtarlardan **herhangi birini** derinlemesine arar,
    /// ilk bulduğu sayıyı döndürür. Bilinmeyen şemalarda tek kancamız budur.
    public func firstNumber(forAnyOf keys: Set<String>, depthLimit: Int = 6) -> Double? {
        guard depthLimit > 0 else { return nil }
        switch self {
        case .object(let dictionary):
            for (key, value) in dictionary where keys.contains(key) {
                if let number = value.doubleValue { return number }
            }
            for value in dictionary.values {
                if let number = value.firstNumber(forAnyOf: keys, depthLimit: depthLimit - 1) {
                    return number
                }
            }
            return nil
        case .array(let values):
            for value in values {
                if let number = value.firstNumber(forAnyOf: keys, depthLimit: depthLimit - 1) {
                    return number
                }
            }
            return nil
        default:
            return nil
        }
    }
}
