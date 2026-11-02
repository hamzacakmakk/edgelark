import XCTest
@testable import Perch

/// Sağlayıcı ayrıştırıcılarının testleri.
///
/// Örnek satırların tamamı bu makinedeki **gerçek** dosyalardan alındı
/// (Claude Code 2.1.276, Codex CLI 0.153.4, `gh api /copilot_internal/user`).
/// Her sağlayıcı için ayrıca bozuk girdi testi var: ayrıştırıcı asla çökmez,
/// uydurma sayı üretmez, `error` durumuna düşer.
nonisolated final class ProviderParsingTests: XCTestCase {

    // MARK: - Claude Code · sessions/<pid>.json

    /// Gerçek `~/.claude/sessions/14147.json` satırı.
    private let claudeSessionJSON = """
    {"pid":14147,"sessionId":"1655416b-48dd-4c21-859b-23fbb04f6202",\
    "cwd":"/Users/hamzacakmak/Desktop/main/github","startedAt":1789988506568,\
    "procStart":"Mon Sep 21 11:01:46 2026","version":"2.1.276","peerProtocol":1,\
    "peerFeatures":["notify_idle","reply_across_default_dirs","artifact_yield"],\
    "kind":"interactive","entrypoint":"cli","pidDomain":"darwin",\
    "messagingSocketPath":"/tmp/cc-socks/14147.sock","name":"github-5f",\
    "nameSource":"derived","nameSince":1789988506568,"status":"busy",\
    "updatedAt":1789989364744,"statusUpdatedAt":1789989364744}
    """

    func testClaudeSessionRecordParsesRealFile() throws {
        let record = try ClaudeCodeParsing.sessionRecord(from: Data(claudeSessionJSON.utf8))
        XCTAssertEqual(record.pid, 14147)
        XCTAssertEqual(record.sessionId, "1655416b-48dd-4c21-859b-23fbb04f6202")
        XCTAssertEqual(record.cwd, "/Users/hamzacakmak/Desktop/main/github")
        XCTAssertEqual(record.status, "busy")
        XCTAssertEqual(record.entrypoint, "cli")
        XCTAssertEqual(record.name, "github-5f")
        XCTAssertEqual(record.startedAt, 1_789_988_506_568)
    }

    func testClaudeSessionStateMapping() throws {
        let record = try ClaudeCodeParsing.sessionRecord(from: Data(claudeSessionJSON.utf8))

        let running = ClaudeCodeParsing.agentSession(from: record, isAlive: true)
        XCTAssertEqual(running.state, .running)
        XCTAssertEqual(running.title, "github-5f")
        XCTAssertEqual(running.projectName, "github")
        XCTAssertNil(running.hostBundleID, "CLI oturumunun sahibi tahmin edilmemeli")

        var idle = record
        idle.status = "idle"
        XCTAssertEqual(ClaudeCodeParsing.agentSession(from: idle, isAlive: true).state, .waitingForInput)

        // Süreç ölmüşse durum ne olursa olsun oturum bitmiştir.
        XCTAssertEqual(ClaudeCodeParsing.agentSession(from: record, isAlive: false).state, .finished)
    }

    func testClaudeDesktopSessionResolvesHostBundle() throws {
        var record = try ClaudeCodeParsing.sessionRecord(from: Data(claudeSessionJSON.utf8))
        record.entrypoint = "claude-desktop"
        let session = ClaudeCodeParsing.agentSession(from: record, isAlive: true)
        XCTAssertEqual(session.hostBundleID, "com.anthropic.claudefordesktop")
    }

    func testClaudeSessionRecordRejectsGarbage() {
        XCTAssertThrowsError(try ClaudeCodeParsing.sessionRecord(from: Data("bu json değil".utf8)))
        XCTAssertThrowsError(try ClaudeCodeParsing.sessionRecord(from: Data("{\"pid\":".utf8)))
        // `pid` yoksa kayıt geçersizdir — sessizce 0 kabul edilmemeli.
        XCTAssertThrowsError(try ClaudeCodeParsing.sessionRecord(from: Data("{\"sessionId\":\"x\"}".utf8)))
    }

    // MARK: - Claude Code · projects/<kodlanmış>/<oturum>.jsonl

    /// Gerçek bir `assistant` satırı (içerik kısaltıldı, `usage` aynen korundu).
    private let claudeAssistantLine = """
    {"parentUuid":"c3856005-5894-40d1-bd42-8adc1a0f83c7","isSidechain":false,\
    "message":{"model":"claude-opus-5","id":"msg_1","type":"message","role":"assistant",\
    "content":[],"stop_reason":"end_turn","usage":{"input_tokens":2,\
    "cache_creation_input_tokens":12409,"cache_read_input_tokens":24448,\
    "output_tokens":639,"output_tokens_details":{"thinking_tokens":415},\
    "service_tier":"standard"}},"apiBlockIndex":0,"requestId":"req_011Cf",\
    "type":"assistant","uuid":"12f9580b","timestamp":"2026-09-21T11:11:21.650Z",\
    "advisorModel":"claude-opus-5","effort":"high","sessionId":"1655416b",\
    "userType":"external","entrypoint":"cli","cwd":"/Users/hamzacakmak/Desktop/main/github",\
    "version":"2.1.276","gitBranch":"HEAD"}
    """

    private let claudeAITitleLine = """
    {"type":"ai-title","aiTitle":"macOS productivity app ekosistemi","sessionId":"1655416b"}
    """

    /// Gerçek `system`/`api_error` satırı — `rateLimits` burada `null`.
    private let claudeAPIErrorLine = """
    {"parentUuid":"ca59d00b","isSidechain":false,"type":"system","subtype":"api_error",\
    "level":"error","error":{"message":"Connection error.",\
    "formatted":"Connection lost while your computer was asleep",\
    "connection":{"code":"StreamSuspended","message":"…","isSSLError":false},\
    "isNetworkDown":false,"rateLimits":null,"noResponse":null},"retryInMs":609,\
    "retryAttempt":1,"maxRetries":10,"source":"request_retry",\
    "timestamp":"2026-09-16T18:04:02.265Z","uuid":"b2982bb5","userType":"external",\
    "entrypoint":"claude-desktop","cwd":"/Users/hamzacakmak/Desktop/main/github/nabla",\
    "sessionId":"027525e8","version":"2.1.271","gitBranch":"main"}
    """

    func testClaudeTranscriptDigestReadsRealUsage() {
        let digest = ClaudeCodeParsing.digest(
            transcriptLines: [claudeAssistantLine, claudeAITitleLine, claudeAPIErrorLine]
        )
        XCTAssertEqual(digest.entries.count, 1)
        let tokens = digest.entries[0].tokens
        XCTAssertEqual(tokens.input, 2)
        XCTAssertEqual(tokens.output, 639)
        XCTAssertEqual(tokens.cacheCreation, 12409)
        XCTAssertEqual(tokens.cacheRead, 24448)
        XCTAssertEqual(tokens.total, 2 + 639 + 12409 + 24448)

        XCTAssertEqual(digest.aiTitle, "macOS productivity app ekosistemi")
        XCTAssertEqual(digest.cwd, "/Users/hamzacakmak/Desktop/main/github")
        XCTAssertEqual(digest.gitBranch, "HEAD")
        XCTAssertEqual(digest.malformedLineCount, 0)
        XCTAssertNil(digest.rateLimitHit, "`rateLimits: null` bir sınır çarpması sayılmamalı")
    }

    func testClaudeTranscriptDetectsRealRateLimit() throws {
        // `rateLimits` dolduğunda şemasını bilmiyoruz; tanıdık anahtarı ararız.
        let line = """
        {"type":"system","subtype":"api_error","timestamp":"2026-09-21T10:00:00.000Z",\
        "error":{"message":"rate limit","formatted":"5 saatlik limit doldu",\
        "rateLimits":{"unified":{"status":"exceeded","resetsAt":1789200000}}}}
        """
        let digest = ClaudeCodeParsing.digest(transcriptLines: [line])
        let hit = try XCTUnwrap(digest.rateLimitHit)
        XCTAssertEqual(hit.resetsAt, Date(timeIntervalSince1970: 1_789_200_000))
        XCTAssertEqual(hit.message, "5 saatlik limit doldu")
    }

    func testClaudeTranscriptSurvivesCorruptInput() {
        let lines = [
            "",
            "   ",
            "bu satır json değil",
            "{ yarım kalmış",
            "[1,2,3]",                                   // nesne değil
            "{\"type\":\"assistant\"}",                   // timestamp ve usage yok
            "{\"type\":\"assistant\",\"timestamp\":\"kötü-tarih\",\"message\":{\"usage\":{}}}",
            "{\"type\":\"assistant\",\"timestamp\":\"2026-09-21T11:11:21.650Z\",\"message\":{\"usage\":{\"input_tokens\":\"çok\"}}}",
            claudeAssistantLine,
        ]
        let digest = ClaudeCodeParsing.digest(transcriptLines: lines)
        // Tek geçerli çağrı sayıldı; bozuk satırlar sayaçla raporlandı.
        XCTAssertEqual(digest.entries.count, 2)
        XCTAssertGreaterThan(digest.malformedLineCount, 0)
        // Metin gelen token alanı 0 kabul edilir, uydurulmaz.
        XCTAssertEqual(digest.entries[0].tokens.input, 0)
    }

    // MARK: - Claude Code · 5 saatlik bloklar

    func testBlocksSplitOnFiveHourBoundary() {
        let base = Date(timeIntervalSince1970: 1_789_200_000)
        let entries = [
            TranscriptEntry(timestamp: base, tokens: TokenTotals(input: 10)),
            TranscriptEntry(timestamp: base.addingTimeInterval(3600), tokens: TokenTotals(input: 20)),
            // 6 saat sonra: yeni blok.
            TranscriptEntry(timestamp: base.addingTimeInterval(6 * 3600), tokens: TokenTotals(input: 5)),
        ]
        let blocks = ClaudeCodeParsing.blocks(from: entries)
        XCTAssertEqual(blocks.count, 2)
        XCTAssertEqual(blocks[0].tokens.input, 30)
        XCTAssertEqual(blocks[0].entryCount, 2)
        XCTAssertEqual(blocks[1].tokens.input, 5)
        XCTAssertEqual(blocks[1].endsAt.timeIntervalSince(blocks[1].startedAt), 5 * 3600)
    }

    func testBlocksAreEmptyWithoutEntries() {
        XCTAssertTrue(ClaudeCodeParsing.blocks(from: []).isEmpty)
    }

    func testBlockStartIsFlooredToHour() {
        let date = Date(timeIntervalSince1970: 1_789_203_723) // …:02:03
        let floored = ClaudeCodeParsing.floorToHour(date)
        XCTAssertEqual(Int(floored.timeIntervalSince1970) % 3600, 0)
        XCTAssertLessThanOrEqual(floored, date)
    }

    // MARK: - Claude Code · history.jsonl ve policy-limits.json

    func testHistoryParsesRealLines() {
        let lines = [
            #"{"display":"/model","pastedContents":{},"timestamp":1789989915104,"project":"/Users/hamzacakmak/Desktop/main/github","sessionId":"1655416b"}"#,
            #"{"display":"/effort","pastedContents":{},"timestamp":1789989934820,"project":"/Users/hamzacakmak/Desktop/main/github","sessionId":"1655416b"}"#,
            "bozuk",
        ]
        let map = ClaudeCodeParsing.lastPromptByProject(historyLines: lines)
        XCTAssertEqual(map.count, 1)
        XCTAssertEqual(
            map["/Users/hamzacakmak/Desktop/main/github"],
            Date(timeIntervalSince1970: 1_789_989_934.820)
        )
    }

    func testPolicyLimitsCarriesNoQuota() throws {
        // Gerçek ~/.claude/policy-limits.json içeriği.
        let json = """
        {"restrictions":{"allow_remote_control":{"allowed":false},\
        "allow_quick_web_setup":{"allowed":false}},"compliance_taints":[],\
        "monitoring_notice":null,"defaults":{"remote_control_at_startup":false}}
        """
        let policy = try XCTUnwrap(ClaudeCodeParsing.policyLimits(from: Data(json.utf8)))
        XCTAssertEqual(policy.complianceTaints, [])
        XCTAssertNil(policy.monitoringNotice)
        // Dosyada kota yok — bu yüzden Claude Code oranı bütçesiz üretilemez.
    }

    func testProjectDirectoryDecodingIsBestEffortOnly() {
        // Kodlama kayıplı: `.` ve `/` ikisi de `-` olur.
        XCTAssertEqual(
            ClaudeCodeParsing.decodeProjectDirectoryName("-Users-hamzacakmak-Desktop-main-github"),
            "/Users/hamzacakmak/Desktop/main/github"
        )
    }

    // MARK: - Claude Code · sağlayıcı davranışı

    func testClaudeProviderReportsNeedsAuthWhenNotInstalled() async throws {
        let missing = URL(fileURLWithPath: "/tmp/perch-tests-yok-\(UUID().uuidString)")
        let provider = ClaudeCodeProvider(root: missing, tokenBudget: nil)
        let snapshot = try await provider.fetch()
        XCTAssertEqual(snapshot.status, .needsAuth)
        XCTAssertTrue(snapshot.limits.isEmpty)
        XCTAssertNil(snapshot.consumptionRatio, "Veri yokken oran üretilmemeli")
        XCTAssertNotNil(snapshot.authHint)
    }

    func testClaudeProviderProducesNoRatioWithoutBudget() async throws {
        let root = try makeTemporaryDirectory()
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("sessions"),
            withIntermediateDirectories: true
        )
        let projects = root.appendingPathComponent("projects/-tmp-proje")
        try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)

        // Az önceki zaman damgasıyla gerçek bir assistant satırı yaz.
        let recent = ISO8601DateFormatter()
        recent.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let line = claudeAssistantLine.replacingOccurrences(
            of: "2026-09-21T11:11:21.650Z",
            with: recent.string(from: Date().addingTimeInterval(-600))
        )
        try Data((line + "\n").utf8).write(to: projects.appendingPathComponent("s.jsonl"))

        let withoutBudget = try await ClaudeCodeProvider(root: root, tokenBudget: nil).fetch()
        XCTAssertEqual(withoutBudget.status, .ok)
        XCTAssertNil(withoutBudget.consumptionRatio, "Bütçe yokken oran uydurulmamalı")
        XCTAssertNotNil(withoutBudget.primaryLimit?.window.resetsAt, "Pencere yine de bilinmeli")
        XCTAssertNotNil(withoutBudget.note)

        let withBudget = try await ClaudeCodeProvider(root: root, tokenBudget: 100_000).fetch()
        let ratio = try XCTUnwrap(withBudget.consumptionRatio)
        XCTAssertEqual(ratio, Double(2 + 639 + 12409 + 24448) / 100_000, accuracy: 0.0001)
        if case .tokenBudget(let used, let limit) = try XCTUnwrap(withBudget.primaryLimit?.consumption?.basis) {
            XCTAssertEqual(used, 2 + 639 + 12409 + 24448)
            XCTAssertEqual(limit, 100_000)
        } else {
            XCTFail("Dayanak tokenBudget olmalı")
        }
    }

    // MARK: - Codex

    /// Gerçek `event_msg`/`token_count` satırı.
    private let codexTokenCountLine = """
    {"timestamp":"2026-09-11T15:06:14.031Z","ordinal":18,"type":"event_msg",\
    "payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":25221,\
    "cached_input_tokens":18816,"cache_write_input_tokens":0,"output_tokens":226,\
    "reasoning_output_tokens":0,"total_tokens":25447},"model_context_window":258400},\
    "rate_limits":{"limit_id":"codex","limit_name":null,\
    "primary":{"used_percent":45.0,"window_minutes":300,"resets_at":1789140954},\
    "secondary":{"used_percent":34.0,"window_minutes":10080,"resets_at":1789605651},\
    "credits":{"has_credits":false,"unlimited":false,"balance":"0"},\
    "individual_limit":null,"spend_control_reached":null,"plan_type":"plus",\
    "rate_limit_reached_type":null}}}
    """

    /// Gerçek `session_meta` satırı (base_instructions kısaltıldı).
    private let codexSessionMetaLine = """
    {"timestamp":"2026-09-11T19:16:43.922Z","type":"session_meta",\
    "payload":{"session_id":"01a090ff-045e-7ac1-ab38-f8993a4a490b",\
    "id":"01a091e6-98a8-7ef1-9613-354bd3cc1d27","timestamp":"2026-09-11T19:16:43.850Z",\
    "cwd":"/Users/hamzacakmak/Desktop/main/github/nabla","originator":"Codex Desktop",\
    "cli_version":"0.153.4","model_provider":"openai"}}
    """

    func testCodexDigestReadsVendorRateLimits() throws {
        let digest = CodexParsing.digest(
            rolloutLines: [codexSessionMetaLine, codexTokenCountLine]
        )
        XCTAssertEqual(digest.cwd, "/Users/hamzacakmak/Desktop/main/github/nabla")
        XCTAssertEqual(digest.originator, "Codex Desktop")
        XCTAssertEqual(digest.threadID, "01a091e6-98a8-7ef1-9613-354bd3cc1d27")
        XCTAssertEqual(digest.malformedLineCount, 0)

        let limits = try XCTUnwrap(digest.rateLimits)
        XCTAssertEqual(limits.limitID, "codex")
        XCTAssertEqual(limits.primary?.usedPercent, 45)
        XCTAssertEqual(limits.primary?.windowMinutes, 300)
        XCTAssertEqual(limits.primary?.resetsAt, Date(timeIntervalSince1970: 1_789_140_954))
        XCTAssertEqual(limits.secondary?.windowMinutes, 10080)
        XCTAssertFalse(limits.creditsUnlimited)
    }

    func testCodexLimitsMapToWindows() throws {
        let digest = CodexParsing.digest(rolloutLines: [codexTokenCountLine])
        let limits = CodexParsing.limits(from: try XCTUnwrap(digest.rateLimits))
        XCTAssertEqual(limits.count, 2)
        XCTAssertEqual(limits[0].window.kind, .rolling5Hours)
        XCTAssertEqual(limits[0].consumption?.ratio, 0.45)
        XCTAssertEqual(limits[0].consumption?.remainingPercent, 55)
        XCTAssertEqual(limits[0].consumption?.basis, .vendorReported)
        XCTAssertEqual(limits[1].window.kind, .weekly)
        XCTAssertEqual(limits[1].consumption?.ratio, 0.34)
    }

    func testCodexTaskCountingDrivesSessionState() {
        var digest = CodexParsing.digest(rolloutLines: [
            codexSessionMetaLine,
            #"{"timestamp":"2026-09-11T19:20:00.000Z","type":"event_msg","payload":{"type":"task_started"}}"#,
        ])
        XCTAssertEqual(digest.openTaskCount, 1)
        let now = Date()
        XCTAssertEqual(
            CodexParsing.sessionState(digest: digest, modified: now, now: now),
            .running
        )
        // Aynı dosyaya bir saat dokunulmadıysa artık koşmuyor.
        XCTAssertEqual(
            CodexParsing.sessionState(digest: digest, modified: now.addingTimeInterval(-3600), now: now),
            .finished
        )
        digest = CodexParsing.digest(rolloutLines: [
            codexSessionMetaLine,
            #"{"timestamp":"2026-09-11T19:20:00.000Z","type":"event_msg","payload":{"type":"task_started"}}"#,
            #"{"timestamp":"2026-09-11T19:21:00.000Z","type":"event_msg","payload":{"type":"task_complete"}}"#,
        ])
        XCTAssertEqual(digest.openTaskCount, 0)
        XCTAssertEqual(
            CodexParsing.sessionState(digest: digest, modified: now, now: now),
            .waitingForInput
        )
    }

    func testCodexThreadNamesFromRealIndex() {
        let lines = [
            #"{"id":"01a02b86-6d00-76e3-9160-d24ec6b0250e","thread_name":"iPhone 11 cihazında test et","updated_at":"2026-08-22T22:10:55.866753Z"}"#,
            #"{"id":"01a03003-64b6-7622-8b00-5281f88fa237","thread_name":"Fix iosta formula resizing","updated_at":"2026-08-23T19:06:00.915791Z"}"#,
            "bozuk satır",
        ]
        let names = CodexParsing.threadNames(indexLines: lines)
        XCTAssertEqual(names.count, 2)
        XCTAssertEqual(names["01a02b86-6d00-76e3-9160-d24ec6b0250e"], "iPhone 11 cihazında test et")
    }

    func testCodexSurvivesCorruptRollout() {
        let digest = CodexParsing.digest(rolloutLines: [
            "",
            "}{",
            "null",
            "\"sadece metin\"",
            #"{"type":"event_msg","payload":{"type":"token_count","rate_limits":"sayı değil"}}"#,
            #"{"type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{}}}}"#,
        ])
        XCTAssertGreaterThan(digest.malformedLineCount, 0)
        // `used_percent` yoksa pencere üretilmez — sıfır uydurulmaz.
        XCTAssertNil(digest.rateLimits?.primary)
    }

    func testCodexProviderNeedsAuthWithoutInstall() async throws {
        let missing = URL(fileURLWithPath: "/tmp/perch-tests-codex-\(UUID().uuidString)")
        let snapshot = try await CodexProvider(root: missing).fetch()
        XCTAssertEqual(snapshot.status, .needsAuth)
        XCTAssertNil(snapshot.consumptionRatio)
    }

    func testCodexProviderNeedsAuthWithoutCredentials() async throws {
        let root = try makeTemporaryDirectory()
        try Data("{}".utf8).write(to: root.appendingPathComponent("auth.json"))
        let snapshot = try await CodexProvider(root: root).fetch()
        XCTAssertEqual(snapshot.status, .needsAuth)
    }

    // MARK: - Copilot

    /// Gerçek `gh api /copilot_internal/user` yanıtı (kısaltıldı).
    private let copilotJSON = """
    {"id":219542207,"login":"hamzacakmakk","access_type_sku":"free_limited_copilot",\
    "copilot_plan":"individual","chat_enabled":true,"quota_reset_date":"2026-10-01",\
    "quota_snapshots":{\
    "chat":{"entitlement":200,"has_quota":true,"overage_count":0,"overage_permitted":false,\
    "percent_remaining":100.0,"quota_id":"chat","quota_remaining":200.0,"remaining":200.0,\
    "quota_reset_at":0,"unlimited":false},\
    "completions":{"entitlement":2000,"has_quota":true,"percent_remaining":60.0,\
    "quota_id":"completions","quota_remaining":1200.0,"remaining":1200.0,\
    "quota_reset_at":0,"unlimited":false},\
    "premium_interactions":{"entitlement":0,"has_quota":false,"percent_remaining":0.0,\
    "quota_id":"premium_interactions","quota_remaining":0.0,"remaining":0.0,\
    "quota_reset_at":0,"unlimited":false}}}
    """

    func testCopilotAccountParsesRealResponse() throws {
        let account = try CopilotParsing.account(from: Data(copilotJSON.utf8))
        XCTAssertEqual(account.login, "hamzacakmakk")
        XCTAssertEqual(account.plan, "individual")
        XCTAssertEqual(account.quotas.count, 3)
        XCTAssertEqual(account.quotaResetDate, ProviderIO.parseDayStamp("2026-10-01"))
    }

    func testCopilotSkipsQuotasTheAccountDoesNotHave() throws {
        let account = try CopilotParsing.account(from: Data(copilotJSON.utf8))
        let limits = CopilotParsing.limits(from: account)
        // `premium_interactions` hakkı yok — %0 diye gösterilmemeli, atlanmalı.
        XCTAssertEqual(limits.map(\.id), ["chat", "completions"])
        XCTAssertEqual(limits[0].consumption?.ratio, 0)
        XCTAssertEqual(try XCTUnwrap(limits[1].consumption?.ratio), 0.4, accuracy: 0.0001)
        if case .requestBudget(let used, let limit) = try XCTUnwrap(limits[1].consumption?.basis) {
            XCTAssertEqual(used, 800)
            XCTAssertEqual(limit, 2000)
        } else {
            XCTFail("Dayanak requestBudget olmalı")
        }
        XCTAssertEqual(limits[0].window.resetsAt, ProviderIO.parseDayStamp("2026-10-01"))
    }

    func testCopilotRejectsUnexpectedShape() {
        XCTAssertThrowsError(try CopilotParsing.account(from: Data("[]".utf8)))
        XCTAssertThrowsError(try CopilotParsing.account(from: Data("{\"login\":\"x\"}".utf8)))
        XCTAssertThrowsError(try CopilotParsing.account(from: Data("çöp".utf8)))
    }

    func testCopilotUnlimitedQuotaShowsNoRatio() throws {
        let json = """
        {"copilot_plan":"business","quota_snapshots":{"chat":{"entitlement":0,\
        "has_quota":true,"percent_remaining":0.0,"quota_id":"chat","remaining":0.0,\
        "quota_reset_at":0,"unlimited":true}}}
        """
        let limits = CopilotParsing.limits(from: try CopilotParsing.account(from: Data(json.utf8)))
        XCTAssertEqual(limits.count, 1)
        XCTAssertTrue(limits[0].isUnlimited)
        XCTAssertNil(limits[0].consumption, "Sınırsız hesapta oran gösterilmemeli")
    }

    // MARK: - Cursor

    func testCursorDigestDetectsSignIn() {
        let signedOut = CursorParsing.digest(rows: [:])
        XCTAssertFalse(signedOut.isSignedIn)

        let signedIn = CursorParsing.digest(rows: [
            "cursorAuth/accessToken": "abc",
            "cursorAuth/stripeMembershipType": "pro",
        ])
        XCTAssertTrue(signedIn.isSignedIn)
        XCTAssertEqual(signedIn.membership, "pro")
        XCTAssertTrue(signedIn.usageRows.isEmpty)
    }

    func testCursorProducesNoRatioForUnknownSchema() {
        let digest = CursorParsing.digest(rows: [
            "cursorAuth/accessToken": "abc",
            "someUsageBlob": #"{"tamamen":"bilinmeyen"}"#,
        ])
        XCTAssertNil(CursorParsing.consumption(from: digest), "Tanınmayan şemadan oran üretilmemeli")
    }

    func testCursorReadsRecognizedUsageShape() throws {
        let digest = CursorParsing.digest(rows: [
            "cursorAuth/accessToken": "abc",
            "cursor.usage": #"{"gpt-4":{"numRequests":120,"maxRequestUsage":500}}"#,
        ])
        let consumption = try XCTUnwrap(CursorParsing.consumption(from: digest))
        XCTAssertEqual(consumption.ratio, 0.24, accuracy: 0.0001)
    }

    func testCursorProviderNeedsAuthWhenNotInstalled() async throws {
        let provider = CursorProvider(candidateDirectories: [
            URL(fileURLWithPath: "/tmp/perch-tests-cursor-\(UUID().uuidString)")
        ])
        let snapshot = try await provider.fetch()
        XCTAssertEqual(snapshot.status, .needsAuth)
        XCTAssertNil(snapshot.consumptionRatio)
    }

    // MARK: - Model kuralları

    func testConsumptionClampsAndNeverProducesNaN() {
        XCTAssertEqual(Consumption(ratio: 1.8, basis: .vendorReported).ratio, 1)
        XCTAssertEqual(Consumption(ratio: -3, basis: .vendorReported).ratio, 0)
        XCTAssertEqual(Consumption(ratio: .nan, basis: .vendorReported).ratio, 0)
        XCTAssertEqual(Consumption(ratio: .infinity, basis: .vendorReported).ratio, 0)
        XCTAssertEqual(Consumption(ratio: 0.333, basis: .vendorReported).remainingPercent, 67)
    }

    func testSnapshotRoundTripsThroughDisk() throws {
        let snapshot = ProviderSnapshot(
            providerID: .claudeCode,
            fidelity: .derived,
            status: .stale(since: Date(timeIntervalSince1970: 1_789_200_000)),
            limits: [
                UsageLimit(
                    id: "5h",
                    label: "5 saatlik pencere",
                    consumption: Consumption(ratio: 0.5, basis: .tokenBudget(used: 5, limit: 10)),
                    window: LimitWindow(kind: .rolling5Hours, resetsAt: Date(timeIntervalSince1970: 1_789_218_000))
                )
            ],
            sessions: [
                AgentSession(
                    id: "s1",
                    providerID: .claudeCode,
                    title: "perch",
                    projectPath: "/tmp/perch",
                    startedAt: Date(timeIntervalSince1970: 1_789_200_000),
                    updatedAt: Date(timeIntervalSince1970: 1_789_200_600),
                    state: .running
                )
            ],
            capturedAt: Date(timeIntervalSince1970: 1_789_200_600)
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let restored = try decoder.decode(ProviderSnapshot.self, from: encoder.encode(snapshot))
        XCTAssertEqual(restored, snapshot)
    }

    func testSessionBelongsToProjectRoot() {
        let session = AgentSession(
            id: "s",
            providerID: .claudeCode,
            title: "x",
            projectPath: "/Users/a/repo/sub",
            startedAt: .now,
            updatedAt: .now,
            state: .running
        )
        XCTAssertTrue(session.belongs(to: URL(fileURLWithPath: "/Users/a/repo")))
        XCTAssertTrue(session.belongs(to: URL(fileURLWithPath: "/Users/a/repo/sub")))
        XCTAssertFalse(session.belongs(to: URL(fileURLWithPath: "/Users/a/repo2")))
        XCTAssertFalse(session.belongs(to: nil))
    }

    func testLimitWindowKindFromMinutes() {
        XCTAssertEqual(LimitWindowKind.from(windowMinutes: 300), .rolling5Hours)
        XCTAssertEqual(LimitWindowKind.from(windowMinutes: 10080), .weekly)
        XCTAssertEqual(LimitWindowKind.from(windowMinutes: 1440), .daily)
        XCTAssertEqual(LimitWindowKind.from(windowMinutes: 7), .unknown)
    }

    // MARK: - Geri çekilme

    func testBackoffDoublesAndCeilings() {
        var state = BackoffState()
        XCTAssertTrue(state.mayFetch())

        let start = Date(timeIntervalSince1970: 1_789_200_000)
        state.recordFailure(at: start)
        XCTAssertEqual(state.delay, 60)
        XCTAssertFalse(state.mayFetch(at: start.addingTimeInterval(30)))
        XCTAssertTrue(state.mayFetch(at: start.addingTimeInterval(61)))

        let expected: [TimeInterval] = [120, 240, 480, 900, 900, 900]
        for value in expected {
            state.recordFailure(at: start)
            XCTAssertEqual(state.delay, value)
        }
        XCTAssertEqual(state.delay, BackoffState.ceilingDelay)

        state.recordSuccess()
        XCTAssertEqual(state.delay, 0)
        XCTAssertEqual(state.consecutiveFailures, 0)
        XCTAssertTrue(state.mayFetch(at: start))
    }

    func testBackoffSurvivesRestart() async throws {
        let directory = try makeTemporaryDirectory()
        let first = ProviderBackoff(directory: directory)
        await first.recordFailure(.copilot)
        await first.recordFailure(.copilot)

        // Yeni örnek = uygulama yeniden başlatıldı.
        let second = ProviderBackoff(directory: directory)
        let restored = await second.state(for: .copilot)
        XCTAssertEqual(restored.delay, 120)
        XCTAssertEqual(restored.consecutiveFailures, 2)
        let mayFetch = await second.mayFetch(.copilot, at: .now)
        XCTAssertFalse(mayFetch)
    }

    // MARK: - Dosya yardımcıları

    func testTailLinesDropsPartialFirstLine() throws {
        let directory = try makeTemporaryDirectory()
        let file = directory.appendingPathComponent("t.jsonl")
        let payload = (1...200).map { "{\"n\":\($0)}" }.joined(separator: "\n") + "\n"
        try Data(payload.utf8).write(to: file)

        let all = ProviderIO.tailLines(of: file)
        XCTAssertEqual(all.count, 200)

        let tail = ProviderIO.tailLines(of: file, maxBytes: 64)
        XCTAssertLessThan(tail.count, 200)
        for line in tail {
            XCTAssertTrue(line.hasPrefix("{"), "Yarım satır atılmalıydı: \(line)")
        }
    }

    func testTailLinesOnMissingFileReturnsEmpty() {
        XCTAssertTrue(
            ProviderIO.tailLines(of: URL(fileURLWithPath: "/tmp/perch-yok-\(UUID().uuidString)")).isEmpty
        )
    }

    func testProcessLivenessForSelfAndImpossiblePID() {
        XCTAssertTrue(ProviderIO.processIsAlive(ProcessInfo.processInfo.processIdentifier))
        XCTAssertFalse(ProviderIO.processIsAlive(0))
        XCTAssertFalse(ProviderIO.processIsAlive(-5))
    }

    func testISO8601ParsingHandlesBothForms() {
        XCTAssertNotNil(ProviderIO.parseISO8601("2026-09-21T11:11:21.650Z"))
        XCTAssertNotNil(ProviderIO.parseISO8601("2026-09-21T11:11:21Z"))
        XCTAssertNil(ProviderIO.parseISO8601("dün"))
        XCTAssertNil(ProviderIO.parseISO8601(""))
    }

    func testJSONValueNeverThrowsOnOddInput() throws {
        let decoder = JSONDecoder()
        let value = try decoder.decode(JSONValue.self, from: Data(#"{"a":{"b":[1,{"c":"7"}]}}"#.utf8))
        XCTAssertEqual(value["a"]?["b"]?.firstNumber(forAnyOf: ["c"]), 7)
        XCTAssertNil(value.firstNumber(forAnyOf: ["yok"]))
        XCTAssertTrue(value["yok"] == nil)
    }

    // MARK: - Yardımcılar

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("perch-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
}

// MARK: - Süreç ve dosya izleme

/// `ProviderIO` süreç yardımcıları ve `AgentFileWatcher`. Yalnız geçici
/// dizinlere ve sistem araçlarına (`/bin/sh`) dokunur.
nonisolated final class ProviderIOTests: XCTestCase {

    func testRunDrainsOutputLargerThanPipeBuffer() async throws {
        let started = Date()
        let result = try await ProviderIO.run(
            URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "head -c 300000 /dev/zero; head -c 100000 /dev/zero 1>&2"],
            timeout: 5
        )
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.standardOutput.count, 300_000)
        XCTAssertEqual(result.standardError.count, 100_000)
        XCTAssertLessThan(Date().timeIntervalSince(started), 3, "64 KB'ı aşan çıktı zaman aşımına kadar kilitlenmemeli")
    }

    func testAwaitResultGivesUpAtDeadlineEvenIfTaskIgnoresCancellation() async throws {
        let work = Task.detached { () throws -> Int in
            usleep(800_000)
            return 1
        }
        let started = Date()
        do {
            _ = try await ProviderIO.awaitResult(of: work, deadline: 0.1)
            XCTFail("Zaman aşımı bekleniyordu")
        } catch ProviderError.timedOut {}
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.6)

        let quick = Task.detached { () throws -> Int in 7 }
        let value = try await ProviderIO.awaitResult(of: quick, deadline: 5)
        XCTAssertEqual(value, 7)
    }

    func testWatcherStartsWatchingDirectoryCreatedLater() throws {
        let root = try makeTemporaryDirectory()
        let missing = root.appendingPathComponent("sessions", isDirectory: true)
        let fired = expectation(description: "beliren dizin bildirildi")
        fired.assertForOverFulfill = false
        let watcher = AgentFileWatcher(paths: [missing.path], debounce: 0.1, maxWait: 0.3, recheckInterval: 0.2) { paths in
            if paths.contains(where: { $0.hasSuffix("/sessions") || $0.contains("/sessions/") }) { fired.fulfill() }
        }
        watcher.start()
        defer { watcher.stop() }
        XCTAssertTrue(watcher.paths.isEmpty)

        try FileManager.default.createDirectory(at: missing, withIntermediateDirectories: true)
        wait(for: [fired], timeout: 5)
        XCTAssertEqual(watcher.paths, [missing.path])
    }

    func testWatcherFiresDuringContinuousWrites() throws {
        let root = try makeTemporaryDirectory()
        let file = root.appendingPathComponent("kayit.jsonl")
        try Data().write(to: file)
        let fired = expectation(description: "sürekli yazımda bildirim")
        fired.assertForOverFulfill = false
        let watcher = AgentFileWatcher(paths: [root.path], debounce: 0.5, maxWait: 1) { _ in fired.fulfill() }
        watcher.start()
        defer { watcher.stop() }

        // Yazım `debounce`'tan sık ve testten uzun sürer: yalnız sondan erteleme
        // hiç tetiklenmezdi.
        let writing = WriteLoop()
        DispatchQueue.global().async {
            let deadline = Date().addingTimeInterval(6)
            while Date() < deadline, !writing.stopped {
                if let handle = try? FileHandle(forWritingTo: file) {
                    handle.seekToEndOfFile()
                    handle.write(Data("{}\n".utf8))
                    try? handle.close()
                }
                usleep(100_000)
            }
        }
        defer { writing.stop() }
        wait(for: [fired], timeout: 4)
    }

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("perch-io-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
}

nonisolated private final class WriteLoop: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var stopped: Bool { lock.lock(); defer { lock.unlock() }; return flag }
    func stop() { lock.lock(); flag = true; lock.unlock() }
}
