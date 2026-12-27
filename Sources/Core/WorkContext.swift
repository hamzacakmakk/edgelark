import Foundation

/// Kullanıcının o an içinde olduğu iş bağlamı. Context Engine üretir,
/// tüm modüller buna göre yeniden şekillenir. Edgelark'ın omurgası budur.
nonisolated public struct WorkContext: Equatable, Sendable {
    /// Ön plandaki uygulamanın bundle identifier'ı.
    public var frontmostBundleID: String?
    /// Ön plandaki uygulamanın görünen adı.
    public var frontmostAppName: String?
    /// Çözümlenebildiyse aktif proje.
    public var project: Project?
    /// Bu bağlamın üretildiği an.
    public var resolvedAt: Date

    public init(
        frontmostBundleID: String? = nil,
        frontmostAppName: String? = nil,
        project: Project? = nil,
        resolvedAt: Date = .now
    ) {
        self.frontmostBundleID = frontmostBundleID
        self.frontmostAppName = frontmostAppName
        self.project = project
        self.resolvedAt = resolvedAt
    }

    /// Hiçbir şey çözümlenemediğinde kullanılan boş bağlam.
    public static let unknown = WorkContext()
}

/// Çözümlenmiş bir çalışma projesi. Genellikle bir git deposu.
nonisolated public struct Project: Equatable, Hashable, Sendable, Identifiable {
    /// Depo kökünün dosya yolu.
    public var root: URL
    /// Görünen ad — genellikle kök klasörün adı.
    public var name: String
    /// Git durumu; depo değilse nil.
    public var git: GitStatus?

    public init(root: URL, name: String, git: GitStatus? = nil) {
        self.root = root
        self.name = name
        self.git = git
    }

    /// Modüllerin proje başına veri anahtarlamak için kullandığı kararlı kimlik.
    public var id: String { root.standardizedFileURL.path }
}

/// Bir projenin git anlık görüntüsü. Ucuz olacak şekilde okunur, sık tazelenir.
nonisolated public struct GitStatus: Equatable, Hashable, Sendable {
    public var branch: String?
    /// Çalışma ağacında değişmiş dosya sayısı.
    public var dirtyCount: Int
    /// Upstream'in kaç commit önünde.
    public var ahead: Int
    /// Upstream'in kaç commit gerisinde.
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
