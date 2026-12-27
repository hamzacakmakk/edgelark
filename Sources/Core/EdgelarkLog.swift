import OSLog

/// Alt sistem başına logger'lar. `log(...)` yerine bunları kullan;
/// Console.app'te "com.hamzacakmak.edgelark" ile filtrelenebilir.
nonisolated public enum EdgelarkLog {
    private static let subsystem = "com.hamzacakmak.edgelark"

    public static let app = Logger(subsystem: subsystem, category: "app")
    public static let shell = Logger(subsystem: subsystem, category: "shell")
    public static let context = Logger(subsystem: subsystem, category: "context")
    public static let provider = Logger(subsystem: subsystem, category: "provider")
    public static let store = Logger(subsystem: subsystem, category: "store")
    public static let ui = Logger(subsystem: subsystem, category: "ui")
}
