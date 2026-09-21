import Foundation

/// Bir deponun git anlık görüntüsü — `GitStatus`'un MainActor dışındaki eşleniği.
///
/// `Core/WorkContext.swift` içindeki `GitStatus` varsayılan MainActor yalıtımında
/// olduğu için aktör içinde üretilemez; `ContextEngine` bu yapıyı MainActor'da
/// `GitStatus`'a çevirir.
public nonisolated struct GitSnapshot: Sendable, Equatable {
    public var branch: String?
    public var dirtyCount: Int
    public var ahead: Int
    public var behind: Int
    public var lastCommitSubject: String?
    public var lastCommitDate: Date?

    public init(
        branch: String? = nil,
        dirtyCount: Int = 0,
        ahead: Int = 0,
        behind: Int = 0,
        lastCommitSubject: String? = nil,
        lastCommitDate: Date? = nil
    ) {
        self.branch = branch
        self.dirtyCount = dirtyCount
        self.ahead = ahead
        self.behind = behind
        self.lastCommitSubject = lastCommitSubject
        self.lastCommitDate = lastCommitDate
    }
}

/// Bir depo kökü için git durumunu üretir.
///
/// Kurallar:
/// - Tek süreç çağrısı: `git status --porcelain=v2 --branch` ve
///   `git log -1` aynı kabuk çağrısında toplanır.
/// - Çağrılar arka planda, 1.5 sn zaman aşımıyla.
/// - Sonuç en fazla 3 sn önbelleklenir; paneller sık sorsa bile disk yorulmaz.
/// - Depo değilse, `git` kurulu değilse veya komut hata verirse **sessizce `nil`**.
///   Asla çökme, asla uydurma veri (PLAN.md risk tablosu).
public actor GitInspector {
    private struct CacheEntry {
        var snapshot: GitSnapshot?
        var storedAt: Date
    }

    private let cacheTTL: TimeInterval
    private let timeout: TimeInterval
    private var cache: [String: CacheEntry] = [:]

    public init(cacheTTL: TimeInterval = 3.0, timeout: TimeInterval = 1.5) {
        self.cacheTTL = cacheTTL
        self.timeout = timeout
    }

    /// Depo kökü için durum üretir. Depo değilse `nil`.
    public func snapshot(for root: URL) async -> GitSnapshot? {
        let path = root.standardizedFileURL.path
        if let entry = cache[path], Date.now.timeIntervalSince(entry.storedAt) < cacheTTL {
            return entry.snapshot
        }

        guard let git = Self.gitExecutable else {
            ContextLog.context.debug("git bulunamadı — git durumu atlanıyor")
            cache[path] = CacheEntry(snapshot: nil, storedAt: .now)
            return nil
        }

        let script = """
        \(Self.shellQuoted(git)) -C "$0" status --porcelain=v2 --branch
        printf '\\036'
        \(Self.shellQuoted(git)) -C "$0" log -1 --format=%s%x00%ct
        """

        let output = await ProcessRunner.run("/bin/sh", ["-c", script, path], timeout: timeout)
        let snapshot = output.flatMap { Self.parse(combinedOutput: $0.text) }
        cache[path] = CacheEntry(snapshot: snapshot, storedAt: .now)
        if snapshot == nil {
            ContextLog.context.debug("git durumu okunamadı (depo değil veya hata)")
        }
        return snapshot
    }

    /// Önbelleği temizler — örneğin bir commit sonrası anında tazeleme için.
    public func invalidate(_ root: URL? = nil) {
        if let root {
            cache[root.standardizedFileURL.path] = nil
        } else {
            cache.removeAll()
        }
    }

    // MARK: - Ayrıştırma (saf, test edilebilir)

    /// Birleşik çıktıyı ayrıştırır. Depo değilse `nil`.
    ///
    /// Beklenen biçim: `status --porcelain=v2 --branch` çıktısı, `0x1E` ayracı,
    /// ardından `log -1 --format=%s%x00%ct` çıktısı.
    public nonisolated static func parse(combinedOutput: String) -> GitSnapshot? {
        let sections = combinedOutput.components(separatedBy: "\u{1E}")
        let statusText = sections.first ?? ""
        guard let snapshot = parseStatus(statusText) else { return nil }

        var result = snapshot
        if sections.count > 1, let commit = parseLog(sections[1]) {
            result.lastCommitSubject = commit.subject
            result.lastCommitDate = commit.date
        }
        return result
    }

    /// `git status --porcelain=v2 --branch` çıktısını ayrıştırır.
    /// Hiç `# branch.` satırı yoksa burası bir depo değildir → `nil`.
    public nonisolated static func parseStatus(_ text: String) -> GitSnapshot? {
        var snapshot = GitSnapshot()
        var sawBranchHeader = false

        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            if line.hasPrefix("# branch.") {
                sawBranchHeader = true
                let fields = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
                guard fields.count >= 3 else { continue }
                switch fields[1] {
                case "branch.head":
                    let head = String(fields[2])
                    // Ayrık HEAD'de dal adı yoktur.
                    snapshot.branch = (head == "(detached)") ? nil : head
                case "branch.ab":
                    // "+2 -1"
                    for token in fields[2].split(separator: " ") {
                        if token.hasPrefix("+") { snapshot.ahead = Int(token.dropFirst()) ?? 0 }
                        if token.hasPrefix("-") { snapshot.behind = Int(token.dropFirst()) ?? 0 }
                    }
                default:
                    break
                }
                continue
            }

            // 1: değişmiş, 2: yeniden adlandırılmış, u: çakışmış, ?: izlenmeyen.
            // "!" (yok sayılan) kirli sayılmaz.
            switch line.first {
            case "1", "2", "u", "?":
                if line.dropFirst().first == " " {
                    snapshot.dirtyCount += 1
                }
            default:
                break
            }
        }

        return sawBranchHeader ? snapshot : nil
    }

    /// `git log -1 --format=%s%x00%ct` çıktısını ayrıştırır.
    public nonisolated static func parseLog(_ text: String) -> (subject: String, date: Date?)? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.components(separatedBy: "\u{0}")
        let subject = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !subject.isEmpty else { return nil }
        var date: Date?
        if parts.count > 1,
           let seconds = TimeInterval(parts[1].trimmingCharacters(in: .whitespacesAndNewlines)) {
            date = Date(timeIntervalSince1970: seconds)
        }
        return (subject, date)
    }

    // MARK: - git ikilisi

    /// Kullanılacak `git` yolu.
    ///
    /// `/usr/bin/git` yalnız geliştirici araçları kuruluysa kullanılır: aksi halde
    /// macOS "Komut Satırı Araçlarını Yükle" diyaloğunu açar ve bu, arka planda
    /// çalışan bir uygulamada kabul edilemez.
    nonisolated static let gitExecutable: String? = {
        let fileManager = FileManager.default
        let candidates = [
            "/opt/homebrew/bin/git",
            "/usr/local/bin/git",
            "/Library/Developer/CommandLineTools/usr/bin/git",
            "/Applications/Xcode.app/Contents/Developer/usr/bin/git",
        ]
        for candidate in candidates where fileManager.isExecutableFile(atPath: candidate) {
            return candidate
        }
        let developerDirectories = [
            "/Library/Developer/CommandLineTools",
            "/Applications/Xcode.app/Contents/Developer",
        ]
        if developerDirectories.contains(where: { fileManager.fileExists(atPath: $0) }),
           fileManager.isExecutableFile(atPath: "/usr/bin/git") {
            return "/usr/bin/git"
        }
        return nil
    }()

    /// Kabuk betiğine gömülecek yolu tek tırnakla güvenceye alır.
    nonisolated static func shellQuoted(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
