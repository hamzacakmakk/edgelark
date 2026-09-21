import OSLog

/// `PerchLog.context`'in MainActor dışından kullanılabilen eşleniği.
///
/// `Sources/Core/PerchLog.swift` varsayılan MainActor yalıtımındadır; aktörlerden
/// (`ProjectIndex`, `ProjectResolver`, `GitInspector`) ve C geri çağırmalarından
/// çağrılamaz. Aynı alt sisteme ve kategoriye yazar, dolayısıyla Console.app'te
/// "com.hamzacakmak.perch" filtresiyle `PerchLog` kayıtlarıyla birlikte görünür.
///
/// MainActor'daki kod (ContextEngine, FrontmostWatcher) doğrudan `PerchLog`
/// kullanmaya devam eder.
nonisolated enum ContextLog {
    static let context = Logger(subsystem: "com.hamzacakmak.perch", category: "context")
}
