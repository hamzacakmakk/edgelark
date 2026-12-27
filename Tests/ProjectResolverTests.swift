import XCTest

@testable import Edgelark

/// Pencere başlığı ayrıştırıcılarının testleri.
///
/// Başlık okuma PLAN.md risk tablosundaki en kırılgan noktadır: her editörün biçimi
/// sürümle değişebilir. Bu yüzden her aile için gerçek başlık örnekleri ve bozuk /
/// beklenmedik girdiler burada sabitlenir.
nonisolated final class ProjectResolverTests: XCTestCase {
    // MARK: - VS Code ailesi (VS Code / Cursor / Antigravity / Windsurf)

    func testVSCodeStandardTitle() {
        let hint = WindowTitleParser.parseVSCode("WorkContext.swift — edgelark")
        XCTAssertEqual(hint.projectName, "edgelark")
        XCTAssertEqual(hint.fileName, "WorkContext.swift")
        XCTAssertNil(hint.path)
    }

    func testVSCodeDirtyMarkerIsStripped() {
        let hint = WindowTitleParser.parseVSCode("● PanelWindow.swift — edgelark")
        XCTAssertEqual(hint.projectName, "edgelark")
        XCTAssertEqual(hint.fileName, "PanelWindow.swift")
    }

    func testVSCodeWithAppNameSuffix() {
        let hint = WindowTitleParser.parseVSCode("index.tsx — matchcut — Visual Studio Code")
        XCTAssertEqual(hint.projectName, "matchcut")
        XCTAssertEqual(hint.fileName, "index.tsx")
    }

    func testCursorTitle() {
        let hint = WindowTitleParser.parseVSCode("ContextEngine.swift — edgelark")
        XCTAssertEqual(hint.projectName, "edgelark")
    }

    func testWindsurfTitleWithAppSuffix() {
        let hint = WindowTitleParser.parseVSCode("app.py — dmv-paid-ua — Windsurf")
        XCTAssertEqual(hint.projectName, "dmv-paid-ua")
        XCTAssertEqual(hint.fileName, "app.py")
    }

    func testAntigravityTitleWithAppSuffix() {
        let hint = WindowTitleParser.parseVSCode("main.go — edgelark — Antigravity")
        XCTAssertEqual(hint.projectName, "edgelark")
    }

    func testVSCodeRemoteTagIsStripped() {
        let hint = WindowTitleParser.parseVSCode("extension.ts — my-ext [SSH: dev-box]")
        XCTAssertEqual(hint.projectName, "my-ext")
    }

    func testVSCodeMultiRootWorkspaceSuffix() {
        let hint = WindowTitleParser.parseVSCode("main.py — my-project (Workspace)")
        XCTAssertEqual(hint.projectName, "my-project")
    }

    func testVSCodeFolderOnly() {
        let hint = WindowTitleParser.parseVSCode("edgelark")
        XCTAssertEqual(hint.projectName, "edgelark")
        XCTAssertNil(hint.fileName)
    }

    func testVSCodeSingleFileWithoutFolderHasNoProject() {
        let hint = WindowTitleParser.parseVSCode("README.md")
        XCTAssertNil(hint.projectName)
        XCTAssertEqual(hint.fileName, "README.md")
        XCTAssertTrue(hint.isEmpty)
    }

    func testVSCodeRootPathTitle() {
        let hint = WindowTitleParser.parseVSCode("settings.json — ~/Developer/edgelark")
        XCTAssertEqual(hint.path, "~/Developer/edgelark")
        XCTAssertNil(hint.projectName)
    }

    // MARK: - Xcode

    func testXcodeProjectAndFile() {
        let hint = WindowTitleParser.parseXcode("Edgelark — WorkContext.swift")
        XCTAssertEqual(hint.projectName, "Edgelark")
        XCTAssertEqual(hint.fileName, "WorkContext.swift")
    }

    func testXcodeProjectPackageExtensionStripped() {
        let hint = WindowTitleParser.parseXcode("Edgelark.xcodeproj")
        XCTAssertEqual(hint.projectName, "Edgelark")
    }

    func testXcodeWorkspaceTitle() {
        let hint = WindowTitleParser.parseXcode("MatchCut.xcworkspace — AppDelegate.swift")
        XCTAssertEqual(hint.projectName, "MatchCut")
        XCTAssertEqual(hint.fileName, "AppDelegate.swift")
    }

    func testXcodeEditedSuffixIgnored() {
        let hint = WindowTitleParser.parseXcode("Edgelark — ContextEngine.swift — Edited")
        XCTAssertEqual(hint.projectName, "Edgelark")
        XCTAssertEqual(hint.fileName, "ContextEngine.swift")
    }

    func testXcodeStandaloneFileWindowHasNoProject() {
        let hint = WindowTitleParser.parseXcode("README.md")
        XCTAssertNil(hint.projectName)
        XCTAssertEqual(hint.fileName, "README.md")
    }

    // MARK: - JetBrains

    func testJetBrainsEnDashTitle() {
        let hint = WindowTitleParser.parseJetBrains("edgelark – Main.kt")
        XCTAssertEqual(hint.projectName, "edgelark")
        XCTAssertEqual(hint.fileName, "Main.kt")
    }

    func testJetBrainsBracketPathIsPreferred() {
        let hint = WindowTitleParser.parseJetBrains("edgelark [~/Developer/edgelark] – src/Main.java")
        XCTAssertEqual(hint.path, "~/Developer/edgelark")
        XCTAssertEqual(hint.projectName, "edgelark")
        XCTAssertEqual(hint.fileName, "Main.java")
    }

    func testJetBrainsDerivesRootFromAbsoluteFilePath() {
        let hint = WindowTitleParser.parseJetBrains("matchcut – ~/Developer/matchcut/src/App.java")
        XCTAssertEqual(hint.path, "~/Developer/matchcut")
        XCTAssertEqual(hint.projectName, "matchcut")
    }

    func testJetBrainsWelcomeWindowIsEmpty() {
        let hint = WindowTitleParser.parseJetBrains("Welcome to IntelliJ IDEA")
        XCTAssertTrue(hint.isEmpty)
    }

    // MARK: - Terminal.app

    func testAppleTerminalFolderName() {
        let hint = WindowTitleParser.parseAppleTerminal("edgelark — -zsh — 80×24")
        XCTAssertEqual(hint.projectName, "edgelark")
        XCTAssertNil(hint.path)
    }

    func testAppleTerminalFullPath() {
        let hint = WindowTitleParser.parseAppleTerminal("~/Desktop/main/github/edgelark — -zsh — 120×30")
        XCTAssertEqual(hint.path, "~/Desktop/main/github/edgelark")
    }

    func testAppleTerminalUserHostPrefix() {
        let hint = WindowTitleParser.parseAppleTerminal("hamza@MacBook-Pro: ~/src/edgelark")
        XCTAssertEqual(hint.path, "~/src/edgelark")
    }

    func testAppleTerminalProcessOnlyTitleIsEmpty() {
        let hint = WindowTitleParser.parseAppleTerminal("bash — 80×24")
        XCTAssertTrue(hint.isEmpty)
    }

    func testAppleTerminalRunningCommandKeepsFolder() {
        let hint = WindowTitleParser.parseAppleTerminal("edgelark — claude — 120×30")
        XCTAssertEqual(hint.projectName, "edgelark")
    }

    // MARK: - iTerm2

    func testITermWindowNumberPrefixIsStripped() {
        let hint = WindowTitleParser.parseITerm("1. ~/Desktop/main/github/edgelark")
        XCTAssertEqual(hint.path, "~/Desktop/main/github/edgelark")
    }

    func testITermFolderAndJob() {
        let hint = WindowTitleParser.parseITerm("edgelark — zsh")
        XCTAssertEqual(hint.projectName, "edgelark")
    }

    func testITermShellIntegrationTitle() {
        let hint = WindowTitleParser.parseITerm("hamza@Mac: ~/src/dmv (zsh)")
        XCTAssertEqual(hint.path, "~/src/dmv")
    }

    func testITermJobOnlyTitleIsEmpty() {
        let hint = WindowTitleParser.parseITerm("12. nvim")
        XCTAssertTrue(hint.isEmpty)
    }

    // MARK: - Ghostty / Alacritty / kitty / WezTerm

    func testGhosttyPathTitle() {
        let hint = WindowTitleParser.parseGenericTerminal("~/Desktop/edgelark")
        XCTAssertEqual(hint.path, "~/Desktop/edgelark")
    }

    func testKittyFolderAndJobTitle() {
        let hint = WindowTitleParser.parseGenericTerminal("edgelark: zsh")
        XCTAssertEqual(hint.projectName, "edgelark")
    }

    func testWezTermUserHostTitle() {
        let hint = WindowTitleParser.parseGenericTerminal("hamza@mac: ~/src/edgelark")
        XCTAssertEqual(hint.path, "~/src/edgelark")
    }

    func testAlacrittyDefaultTitleIsEmpty() {
        let hint = WindowTitleParser.parseGenericTerminal("Alacritty")
        XCTAssertTrue(hint.isEmpty)
    }

    func testNeovimInTerminalExposesPath() {
        let hint = WindowTitleParser.parseGenericTerminal("WorkContext.swift (~/Desktop/edgelark) - NVIM")
        XCTAssertEqual(hint.path, "~/Desktop/edgelark")
    }

    // MARK: - Bozuk / beklenmedik başlıklar (asla çökmemeli)

    func testEmptyAndWhitespaceTitles() {
        for family in EditorFamily.allCases {
            XCTAssertTrue(WindowTitleParser.parse(title: "", family: family).isEmpty)
            XCTAssertTrue(WindowTitleParser.parse(title: "    ", family: family).isEmpty)
            XCTAssertTrue(WindowTitleParser.parse(title: "\n\t", family: family).isEmpty)
        }
    }

    func testSeparatorOnlyTitles() {
        XCTAssertTrue(WindowTitleParser.parseVSCode("—").isEmpty)
        XCTAssertTrue(WindowTitleParser.parseVSCode(" — — — ").isEmpty)
        XCTAssertTrue(WindowTitleParser.parseXcode(" – ").isEmpty)
        XCTAssertTrue(WindowTitleParser.parseAppleTerminal(" - ").isEmpty)
    }

    func testMarkerOnlyTitleIsEmpty() {
        XCTAssertTrue(WindowTitleParser.parseVSCode("●").isEmpty)
        XCTAssertTrue(WindowTitleParser.parseVSCode("● ").isEmpty)
    }

    func testVeryLongAndUnicodeTitlesDoNotCrash() {
        let long = String(repeating: "a", count: 20_000) + " — " + String(repeating: "b", count: 20_000)
        _ = WindowTitleParser.parseVSCode(long)
        _ = WindowTitleParser.parseXcode("🚀 — 🛰️.swift")
        _ = WindowTitleParser.parseJetBrains("ünïcödé – ßestand.java")
        _ = WindowTitleParser.parseAppleTerminal("日本語 — -zsh — 80×24")
        _ = WindowTitleParser.parseGenericTerminal("🔥")
    }

    func testTitleWithNewlinesIsNormalized() {
        let hint = WindowTitleParser.parseVSCode("WorkContext.swift\n — \tedgelark")
        XCTAssertEqual(hint.projectName, "edgelark")
    }

    func testUnknownFamilyNeverResolves() {
        let hint = WindowTitleParser.parse(title: "Inbox — Mail", bundleID: "com.apple.mail")
        XCTAssertTrue(hint.isEmpty)
    }

    func testNilTitleIsEmpty() {
        XCTAssertTrue(WindowTitleParser.parse(title: nil, bundleID: "com.microsoft.VSCode").isEmpty)
    }

    // MARK: - Değişken başlıklar aynı projeyi vermeli

    /// Gerçek makineden alınmış başlık: koşan bir komutun çevirici animasyonu
    /// başlığı saniyede birkaç kez değiştirir. Proje özeti değişmediği sürece
    /// `ContextEngine` yeniden çözümleme planlamaz — düz debounce böyle bir akışta
    /// hiç tetiklenmezdi.
    func testSpinnerAnimationDoesNotChangeProjectHint() {
        let first = WindowTitleParser.parseAppleTerminal(
            "github — ◐ macOS productivity app ekosistemi — caffeinate ◂ claude — 204×60"
        )
        let second = WindowTitleParser.parseAppleTerminal(
            "github — ◑ macOS productivity app ekosistemi — caffeinate ◂ claude — 204×60"
        )
        XCTAssertEqual(first.projectName, "github")
        XCTAssertEqual(first.projectName, second.projectName)
        XCTAssertEqual(first.path, second.path)
    }

    /// Aynı projede dosya değiştirmek proje adını değiştirmez.
    func testSwitchingFilesKeepsSameProject() {
        let first = WindowTitleParser.parseVSCode("● ContextEngine.swift — edgelark")
        let second = WindowTitleParser.parseVSCode("ProjectIndex.swift — edgelark")
        XCTAssertEqual(first.projectName, second.projectName)
        XCTAssertNotEqual(first.fileName, second.fileName)
    }

    // MARK: - Bundle kimliği → aile eşlemesi

    func testEditorFamilyMapping() {
        XCTAssertEqual(EditorFamily.from(bundleID: "com.microsoft.VSCode"), .vsCode)
        XCTAssertEqual(EditorFamily.from(bundleID: "com.todesktop.230313mzl4w4u92"), .vsCode) // Cursor
        XCTAssertEqual(EditorFamily.from(bundleID: "com.exafunction.windsurf"), .vsCode)
        XCTAssertEqual(EditorFamily.from(bundleID: "com.google.antigravity"), .vsCode)
        XCTAssertEqual(EditorFamily.from(bundleID: "com.apple.dt.Xcode"), .xcode)
        XCTAssertEqual(EditorFamily.from(bundleID: "com.jetbrains.intellij"), .jetBrains)
        XCTAssertEqual(EditorFamily.from(bundleID: "com.google.android.studio"), .jetBrains)
        XCTAssertEqual(EditorFamily.from(bundleID: "com.apple.Terminal"), .appleTerminal)
        XCTAssertEqual(EditorFamily.from(bundleID: "com.googlecode.iterm2"), .iTerm)
        XCTAssertEqual(EditorFamily.from(bundleID: "com.mitchellh.ghostty"), .terminal)
        XCTAssertEqual(EditorFamily.from(bundleID: "net.kovidgoyal.kitty"), .terminal)
        XCTAssertEqual(EditorFamily.from(bundleID: "com.github.wez.wezterm"), .terminal)
        XCTAssertEqual(EditorFamily.from(bundleID: "org.alacritty"), .terminal)
        XCTAssertEqual(EditorFamily.from(bundleID: "com.apple.Safari"), .other)
        XCTAssertEqual(EditorFamily.from(bundleID: nil), .other)
        XCTAssertEqual(EditorFamily.from(bundleID: ""), .other)
    }

    func testTerminalFamilyFlag() {
        XCTAssertTrue(EditorFamily.appleTerminal.isTerminal)
        XCTAssertTrue(EditorFamily.iTerm.isTerminal)
        XCTAssertTrue(EditorFamily.terminal.isTerminal)
        XCTAssertFalse(EditorFamily.vsCode.isTerminal)
        XCTAssertFalse(EditorFamily.xcode.isTerminal)
    }

    // MARK: - Süreç ağacı / lsof ayrıştırma (terminal çalışma dizini yedeği)

    func testProcessTreeParsing() {
        let output = """
          100  1
          200  100
          300  200
          400  1
        """
        let tree = ProjectResolver.parseProcessTree(output)
        XCTAssertEqual(tree[1]?.sorted(), [100, 400])
        XCTAssertEqual(tree[100], [200])
        XCTAssertEqual(ProjectResolver.descendants(of: 100, in: tree).sorted(), [200, 300])
        XCTAssertTrue(ProjectResolver.descendants(of: 999, in: tree).isEmpty)
    }

    func testProcessTreeIgnoresGarbageLines() {
        let tree = ProjectResolver.parseProcessTree("PID PPID\nabc def\n\n  12 3\n")
        XCTAssertEqual(tree[3], [12])
        XCTAssertEqual(tree.count, 1)
    }

    func testLsofWorkingDirectoryParsing() {
        let output = """
        p4210
        fcwd
        n/Users/ada/Desktop/main/github/edgelark
        p4288
        fcwd
        n/Users/ada/src/dmv
        """
        let directories = ProjectResolver.parseLsofWorkingDirectories(output)
        XCTAssertEqual(directories[4210], "/Users/ada/Desktop/main/github/edgelark")
        XCTAssertEqual(directories[4288], "/Users/ada/src/dmv")
    }

    func testLsofParsingIgnoresRelativeAndMalformedLines() {
        let directories = ProjectResolver.parseLsofWorkingDirectories("garbage\np\nnrelative/path\nx\n")
        XCTAssertTrue(directories.isEmpty)
    }

    // MARK: - İndeks ad normalleştirme

    func testIndexNameNormalization() {
        XCTAssertEqual(ProjectIndex.normalize("My Project"), "myproject")
        XCTAssertEqual(ProjectIndex.normalize("my-project"), "myproject")
        XCTAssertEqual(ProjectIndex.normalize("my_project"), "myproject")
        XCTAssertEqual(ProjectIndex.normalize("Edgelark"), "edgelark")
        XCTAssertEqual(ProjectIndex.normalize("  "), "")
    }

    func testRepositoryRootLookupOnTemporaryRepo() throws {
        let base = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("edgelark-tests-\(UUID().uuidString)", isDirectory: true)
        let repo = base.appendingPathComponent("sample-repo", isDirectory: true)
        let nested = repo.appendingPathComponent("Sources/Deep", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: repo.appendingPathComponent(".git", isDirectory: true),
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: base) }

        XCTAssertEqual(
            ProjectIndex.repositoryRoot(containing: nested.path),
            repo.standardizedFileURL.path
        )
        XCTAssertNil(ProjectIndex.repositoryRoot(containing: base.path))
        XCTAssertNil(ProjectIndex.repositoryRoot(containing: "/bu/yol/yok"))
    }

    func testIndexScanFindsRepositoriesAndSkipsNoise() throws {
        let base = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("edgelark-scan-\(UUID().uuidString)", isDirectory: true)
        let fileManager = FileManager.default
        let repo = base.appendingPathComponent("group/alpha", isDirectory: true)
        try fileManager.createDirectory(
            at: repo.appendingPathComponent(".git", isDirectory: true),
            withIntermediateDirectories: true
        )
        // İç içe depo: indekse girmemeli.
        try fileManager.createDirectory(
            at: repo.appendingPathComponent("vendor/beta/.git", isDirectory: true),
            withIntermediateDirectories: true
        )
        // Depo olmayan klasör.
        try fileManager.createDirectory(
            at: base.appendingPathComponent("group/not-a-repo", isDirectory: true),
            withIntermediateDirectories: true
        )
        defer { try? fileManager.removeItem(at: base) }

        let repos = ProjectIndex.scan(roots: [base.path], maxDepth: 3)
        XCTAssertEqual(repos.map(\.name), ["alpha"])
        XCTAssertEqual(repos.first?.path, repo.standardizedFileURL.path)
    }
}
