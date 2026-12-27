import Foundation

/// Claude Code'a Edgelark'ın izin kancasını kurar ve kaldırır.
///
/// İki dosyaya dokunur, ikisi de kullanıcının açık isteğiyle (Ayarlar'daki anahtar):
/// - `~/.claude/hooks/edgelark-permission.sh` — isteği Edgelark'ın soketine iletir.
/// - `~/.claude/settings.json` — `hooks.PermissionRequest` altına tek bir girdi.
///   Kullanıcının diğer ayarları ve kancaları olduğu gibi kalır; ilk kurulumda
///   dosyanın bir kopyası `settings.json.edgelark-backup` olarak saklanır.
///
/// Betik, Edgelark kapalıysa ya da soket yoksa hiçbir şey yazmadan çıkar; Claude
/// Code o zaman kendi sorusunu terminalde sorar. Kurulu kalması zararsızdır.
@MainActor
public final class ClaudeHookInstaller {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    public static let shared = ClaudeHookInstaller()

    /// Kanca betiğinin adı; ayarlardaki girdiyi tanımak için de kullanılır.
    nonisolated static let scriptName = "edgelark-permission.sh"
    /// Kancanın en uzun bekleme süresi (sn). Süre dolarsa terminal sorar.
    nonisolated static let timeoutSeconds = 600

    private let claudeDirectory: URL
    private let socketURL: URL
    private let fileManager = FileManager.default

    public init(
        claudeDirectory: URL = EdgelarkPaths.home.appendingPathComponent(".claude", isDirectory: true),
        socketURL: URL = ApprovalServer.socketURL
    ) {
        self.claudeDirectory = claudeDirectory
        self.socketURL = socketURL
    }

    var settingsURL: URL { claudeDirectory.appendingPathComponent("settings.json") }
    var scriptURL: URL { claudeDirectory.appendingPathComponent("hooks", isDirectory: true).appendingPathComponent(Self.scriptName) }
    private var backupURL: URL { claudeDirectory.appendingPathComponent("settings.json.edgelark-backup") }

    /// Claude Code kurulu görünüyor mu (`~/.claude` var mı)?
    public var isClaudeCodePresent: Bool {
        fileManager.fileExists(atPath: claudeDirectory.path)
    }

    /// Son bilinen kurulum durumu; hiç bakılmadıysa `nil`. Ayarlar görünümü
    /// her kurulduğunda `settings.json`'ı ana iş parçacığında okumasın diye.
    public private(set) var lastKnownInstalled: Bool?

    /// Kanca hem ayarlarda kayıtlı hem betik yerinde mi? Diske bakar.
    public var isInstalled: Bool {
        let installed = Self.checkInstalled(scriptURL: scriptURL, settingsURL: settingsURL)
        lastKnownInstalled = installed
        return installed
    }

    /// ``isInstalled``'ın aynısı, dosya okuması MainActor dışında.
    public func refreshInstalled() async -> Bool {
        let installed = await Self.checkInstalledInBackground(scriptURL: scriptURL, settingsURL: settingsURL)
        lastKnownInstalled = installed
        return installed
    }

    @concurrent
    private nonisolated static func checkInstalledInBackground(scriptURL: URL, settingsURL: URL) async -> Bool {
        checkInstalled(scriptURL: scriptURL, settingsURL: settingsURL)
    }

    private nonisolated static func checkInstalled(scriptURL: URL, settingsURL: URL) -> Bool {
        guard FileManager.default.isExecutableFile(atPath: scriptURL.path),
              let data = try? Data(contentsOf: settingsURL), !data.isEmpty,
              let settings = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return false }
        return containsEdgelarkHook(settings)
    }

    // MARK: Kur / kaldır

    public func install() throws {
        try fileManager.createDirectory(at: scriptURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(Self.script(socketPath: socketURL.path).utf8).write(to: scriptURL, options: .atomic)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let settings = try readSettings()
        if fileManager.fileExists(atPath: settingsURL.path), !fileManager.fileExists(atPath: backupURL.path) {
            try fileManager.copyItem(at: settingsURL, to: backupURL)
        }
        try writeSettings(Self.addingEdgelarkHook(to: settings, command: Self.command(for: scriptURL)))
        EdgelarkLog.ui.info("Claude Code permission hook installed")
    }

    public func uninstall() throws {
        if fileManager.fileExists(atPath: settingsURL.path) {
            let settings = try readSettings()
            if Self.containsEdgelarkHook(settings) {
                try writeSettings(Self.removingEdgelarkHook(from: settings))
            }
        }
        try? fileManager.removeItem(at: scriptURL)
        EdgelarkLog.ui.info("Claude Code permission hook removed")
    }

    // MARK: Dosya

    private func readSettings() throws -> [String: Any] {
        guard fileManager.fileExists(atPath: settingsURL.path) else { return [:] }
        let data = try Data(contentsOf: settingsURL)
        if data.isEmpty { return [:] }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw InstallError.unreadableSettings
        }
        return object
    }

    private func writeSettings(_ settings: [String: Any]) throws {
        try fileManager.createDirectory(at: claudeDirectory, withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try (data + Data("\n".utf8)).write(to: settingsURL, options: .atomic)
    }

    public enum InstallError: LocalizedError {
        case unreadableSettings

        public var errorDescription: String? {
            String(localized: "Couldn't read ~/.claude/settings.json (not valid JSON). The file was left untouched.")
        }
    }

    // MARK: Saf yardımcılar (testlenir)

    /// Kanca betiği. Soket yoksa ya da bağlantı kurulamazsa sessizce çıkar.
    nonisolated static func script(socketPath: String) -> String {
        """
        #!/bin/sh
        # Edgelark: forwards Claude Code's permission prompt to the Edgelark panel.
        # Prints nothing if Edgelark isn't running; Claude Code then asks in the terminal.
        # To remove: Edgelark › Settings › Modules › Agents.
        SOCK='\(socketPath.replacingOccurrences(of: "'", with: "'\\''"))'
        [ -S "$SOCK" ] || exit 0
        /usr/bin/curl -s --unix-socket "$SOCK" --max-time \(timeoutSeconds - 10) \\
          -H 'Content-Type: application/json' --data-binary @- \\
          http://edgelark/v1/permission || true
        exit 0

        """
    }

    /// Ayarlardaki komut. Yolda boşluk olabilir; tırnaklanır.
    nonisolated static func command(for script: URL) -> String {
        "\"\(script.path)\""
    }

    nonisolated static func containsEdgelarkHook(_ settings: [String: Any]) -> Bool {
        let groups = (settings["hooks"] as? [String: Any])?["PermissionRequest"] as? [[String: Any]] ?? []
        return groups.contains(where: isEdgelarkGroup)
    }

    nonisolated static func addingEdgelarkHook(to settings: [String: Any], command: String) -> [String: Any] {
        var settings = removingEdgelarkHook(from: settings)
        var hooks = settings["hooks"] as? [String: Any] ?? [:]
        var groups = hooks["PermissionRequest"] as? [[String: Any]] ?? []
        groups.append([
            "matcher": "",
            "hooks": [["type": "command", "command": command, "timeout": timeoutSeconds]],
        ])
        hooks["PermissionRequest"] = groups
        settings["hooks"] = hooks
        return settings
    }

    nonisolated static func removingEdgelarkHook(from settings: [String: Any]) -> [String: Any] {
        var settings = settings
        guard var hooks = settings["hooks"] as? [String: Any],
              let groups = hooks["PermissionRequest"] as? [[String: Any]] else { return settings }
        let remaining = groups.filter { !isEdgelarkGroup($0) }
        if remaining.isEmpty {
            hooks["PermissionRequest"] = nil
        } else {
            hooks["PermissionRequest"] = remaining
        }
        settings["hooks"] = hooks.isEmpty ? nil : hooks
        return settings
    }

    private nonisolated static func isEdgelarkGroup(_ group: [String: Any]) -> Bool {
        let entries = group["hooks"] as? [[String: Any]] ?? []
        return entries.contains { ($0["command"] as? String)?.contains(scriptName) == true }
    }
}
