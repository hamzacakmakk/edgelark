import XCTest

@testable import Edgelark

/// `git status --porcelain=v2 --branch` + `git log -1` çıktısının ayrıştırma testleri.
///
/// Çıktı biçimi git'in kararlı sözleşmesidir; yine de bozuk/eksik çıktıda asla
/// uydurma veri üretilmediği burada sabitlenir.
nonisolated final class GitInspectorTests: XCTestCase {
    private let separator = "\u{1E}"

    func testCleanRepositoryStatus() {
        let status = """
        # branch.oid 1a2b3c4d
        # branch.head main
        # branch.upstream origin/main
        # branch.ab +0 -0
        """
        let snapshot = GitInspector.parseStatus(status)
        XCTAssertEqual(snapshot?.branch, "main")
        XCTAssertEqual(snapshot?.dirtyCount, 0)
        XCTAssertEqual(snapshot?.ahead, 0)
        XCTAssertEqual(snapshot?.behind, 0)
    }

    func testDirtyCountAndAheadBehind() {
        let status = """
        # branch.oid 1a2b3c4d
        # branch.head faz-3-context
        # branch.upstream origin/faz-3-context
        # branch.ab +2 -1
        1 .M N... 100644 100644 100644 aaa bbb Sources/Context/ContextEngine.swift
        1 M. N... 100644 100644 100644 ccc ddd Sources/Context/GitInspector.swift
        2 R. N... 100644 100644 100644 eee fff R100 yeni.swift\teski.swift
        u UU N... 100644 100644 100644 100644 ggg hhh iii cakisan.swift
        ? Sources/Context/Yeni.swift
        ! build/
        """
        let snapshot = GitInspector.parseStatus(status)
        XCTAssertEqual(snapshot?.branch, "faz-3-context")
        // 2 değişmiş + 1 yeniden adlandırılmış + 1 çakışma + 1 izlenmeyen = 5.
        // Yok sayılan ("!") kirli sayılmaz.
        XCTAssertEqual(snapshot?.dirtyCount, 5)
        XCTAssertEqual(snapshot?.ahead, 2)
        XCTAssertEqual(snapshot?.behind, 1)
    }

    func testDetachedHeadHasNoBranch() {
        let status = """
        # branch.oid 1a2b3c4d
        # branch.head (detached)
        """
        let snapshot = GitInspector.parseStatus(status)
        XCTAssertNotNil(snapshot)
        XCTAssertNil(snapshot?.branch)
    }

    func testNonRepositoryOutputReturnsNil() {
        XCTAssertNil(GitInspector.parseStatus(""))
        XCTAssertNil(GitInspector.parseStatus("fatal: not a git repository"))
        XCTAssertNil(GitInspector.parse(combinedOutput: ""))
        XCTAssertNil(GitInspector.parse(combinedOutput: "çöp\nveri" + "\u{1E}" + "başka çöp"))
    }

    func testCombinedOutputWithCommit() {
        let combined = """
        # branch.oid 1a2b3c4d
        # branch.head main
        # branch.ab +0 -0
        ? notlar.md
        """ + separator + "Faz 3: bağlam motoru\u{0}1758412800\n"

        let snapshot = GitInspector.parse(combinedOutput: combined)
        XCTAssertEqual(snapshot?.branch, "main")
        XCTAssertEqual(snapshot?.dirtyCount, 1)
        XCTAssertEqual(snapshot?.lastCommitSubject, "Faz 3: bağlam motoru")
        XCTAssertEqual(snapshot?.lastCommitDate, Date(timeIntervalSince1970: 1_758_412_800))
    }

    func testEmptyRepositoryHasStatusButNoCommit() {
        // Henüz commit yok: `git log` hata verir, çıktı boş kalır.
        let combined = """
        # branch.oid (initial)
        # branch.head main
        """ + separator + "\n"

        let snapshot = GitInspector.parse(combinedOutput: combined)
        XCTAssertEqual(snapshot?.branch, "main")
        XCTAssertNil(snapshot?.lastCommitSubject)
        XCTAssertNil(snapshot?.lastCommitDate)
    }

    func testCommitWithoutTimestampKeepsSubject() {
        let combined = """
        # branch.oid abc
        # branch.head main
        """ + separator + "yalnız konu satırı"

        let snapshot = GitInspector.parse(combinedOutput: combined)
        XCTAssertEqual(snapshot?.lastCommitSubject, "yalnız konu satırı")
        XCTAssertNil(snapshot?.lastCommitDate)
    }

    /// Zaman aşımı kesin: SIGTERM'i yok sayan süreç de öldürülür, kuyruk beklemez.
    func testProcessRunnerTimeoutIsBounded() async throws {
        let started = Date.now
        let result = await ProcessRunner.run("/bin/sh", ["-c", "trap '' TERM; sleep 10"], timeout: 0.3)
        let output = try XCTUnwrap(result)
        XCTAssertTrue(output.timedOut)
        XCTAssertFalse(output.isUsable)
        XCTAssertLessThan(Date.now.timeIntervalSince(started), 3)
    }

    /// Boruyu devralan torun süreç (`sh` → `sleep`) okumayı kilitlemez.
    func testProcessRunnerDoesNotWaitForGrandchildHoldingPipe() async throws {
        let started = Date.now
        let result = await ProcessRunner.run("/bin/sh", ["-c", "sleep 10 & echo ok"], timeout: 2)
        let output = try XCTUnwrap(result)
        XCTAssertEqual(output.exitCode, 0)
        XCTAssertLessThan(Date.now.timeIntervalSince(started), 3)
    }

    /// Gerçek bir depoda dal ve son commit okunur (iki ayrı `git` çağrısı).
    func testInspectorReadsRealRepository() async throws {
        guard let git = GitInspector.gitExecutable else { throw XCTSkip("git yok") }
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("edgelark-git-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for arguments in [
            ["init", "-q", "-b", "deneme"],
            ["-c", "user.name=P", "-c", "user.email=p@p", "commit", "-q", "--allow-empty", "-m", "ilk commit"],
        ] {
            let result = await ProcessRunner.run(git, ["-C", directory.path] + arguments, timeout: 10)
            try XCTSkipUnless(result?.isUsable == true, "git kurulamadı")
        }
        try Data("x".utf8).write(to: directory.appending(path: "kirli.txt"))

        let snapshot = await GitInspector().snapshot(for: directory)
        XCTAssertEqual(snapshot?.branch, "deneme")
        XCTAssertEqual(snapshot?.dirtyCount, 1)
        XCTAssertEqual(snapshot?.lastCommitSubject, "ilk commit")
        XCTAssertNotNil(snapshot?.lastCommitDate)
    }

    /// Depo olmayan bir klasörde `nil` döner, hiçbir şey uydurulmaz.
    func testInspectorReturnsNilForNonRepository() async throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("edgelark-nogit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let inspector = GitInspector()
        let snapshot = await inspector.snapshot(for: directory)
        XCTAssertNil(snapshot)
    }

    /// Var olmayan bir yol da sessizce `nil` döner — çökme yok.
    func testInspectorReturnsNilForMissingPath() async {
        let inspector = GitInspector()
        let snapshot = await inspector.snapshot(for: URL(fileURLWithPath: "/bu/yol/kesinlikle/yok"))
        XCTAssertNil(snapshot)
    }
}

/// `ContextEngine`'in yayın kuralı: aynı içerik yeniden yayımlanmaz.
nonisolated final class ContextEngineContentTests: XCTestCase {
    @MainActor
    func testSameContentIgnoresResolvedAt() {
        let project = Project(root: URL(fileURLWithPath: "/tmp/edgelark"), name: "edgelark")
        let first = WorkContext(
            frontmostBundleID: "com.microsoft.VSCode",
            frontmostAppName: "Code",
            project: project,
            resolvedAt: Date(timeIntervalSince1970: 0)
        )
        let second = WorkContext(
            frontmostBundleID: "com.microsoft.VSCode",
            frontmostAppName: "Code",
            project: project,
            resolvedAt: Date(timeIntervalSince1970: 9_999)
        )
        XCTAssertNotEqual(first, second, "resolvedAt farklı olduğu için Equatable eşit değildir")
        XCTAssertTrue(ContextEngine.hasSameContent(first, second), "içerik aynı olduğu için yeniden yayın yapılmaz")
    }

    @MainActor
    func testDifferentProjectIsNewContent() {
        let a = WorkContext(project: Project(root: URL(fileURLWithPath: "/tmp/a"), name: "a"))
        let b = WorkContext(project: Project(root: URL(fileURLWithPath: "/tmp/b"), name: "b"))
        XCTAssertFalse(ContextEngine.hasSameContent(a, b))
    }

    @MainActor
    func testGitSnapshotMapsToCoreType() {
        let snapshot = GitSnapshot(
            branch: "main",
            dirtyCount: 3,
            ahead: 1,
            behind: 2,
            lastCommitSubject: "Faz 3",
            lastCommitDate: Date(timeIntervalSince1970: 1000)
        )
        let status = ContextEngine.gitStatus(from: snapshot)
        XCTAssertEqual(status.branch, "main")
        XCTAssertEqual(status.dirtyCount, 3)
        XCTAssertEqual(status.ahead, 1)
        XCTAssertEqual(status.behind, 2)
        XCTAssertEqual(status.lastCommitSubject, "Faz 3")
        XCTAssertEqual(status.lastCommitDate, Date(timeIntervalSince1970: 1000))
    }
}
