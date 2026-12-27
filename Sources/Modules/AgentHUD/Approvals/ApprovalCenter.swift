import AppKit
import Observation

/// Claude Code'dan gelen izin isteklerinin kuyruğu ve kararları.
///
/// Akış: kanca betiği isteği `ApprovalServer`'a yollar → burada kuyruğa girer,
/// Agent'lar paneli çentikten iner → kullanıcı Onayla / Reddet / Terminalde
/// yanıtla der → yanıt kancaya döner. Karar verilmezse `timeout` sonunda soru
/// terminale bırakılır; Edgelark hiçbir isteği kendiliğinden onaylamaz.
///
/// Tek istisna kullanıcının kendi koyduğu kapsamdır: "bu oturumda hep izin ver"
/// denen kapsamdaki sonraki istekler o oturum için sormadan onaylanır. Kapsamlar
/// yalnız bellekte tutulur, Edgelark kapanınca unutulur, riskli isteklere uygulanmaz.
@MainActor
@Observable
public final class ApprovalCenter {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    /// Bekleyen istekler, gelme sırasıyla.
    public private(set) var pending: [ApprovalRequest] = []

    /// Oturum başına "hep izin ver" kapsamları.
    @ObservationIgnored private var scopes: [String: [AllowScope]] = [:]
    @ObservationIgnored private var responders: [UUID: @MainActor (ApprovalDecision) -> Void] = [:]
    @ObservationIgnored private var timeouts: [UUID: Task<Void, Never>] = [:]
    /// Paneli biz açtıysak kuyruk boşalınca kapatırız; kullanıcı açtıysa dokunmayız.
    @ObservationIgnored private var openedPanel = false

    @ObservationIgnored private let server: ApprovalServer
    @ObservationIgnored private let preferences: AgentHUDPreferences
    @ObservationIgnored private let center: NotificationCenter
    /// Oturumu barındıran uygulama (terminal, editör) — `UsageStore`'dan.
    @ObservationIgnored public var hostBundleID: (String) -> String? = { _ in nil }
    /// Öndeki uygulama. Testlerde değiştirilir.
    @ObservationIgnored public var frontmostBundleID: () -> String? = {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }
    /// Karar verilmezse soru bu kadar sonra terminale bırakılır. Kanca betiğinin
    /// kendi süresinden (`ClaudeHookInstaller.timeoutSeconds`) önce dolmalı.
    @ObservationIgnored public var timeout: Duration = .seconds(570)

    public init(
        server: ApprovalServer = ApprovalServer(),
        preferences: AgentHUDPreferences = .shared,
        notificationCenter: NotificationCenter = .default
    ) {
        self.server = server
        self.preferences = preferences
        self.center = notificationCenter
        server.onRequest = { [weak self] payload, id, respond in
            guard let self else { respond(.passToTerminal); return }
            self.receive(payload, id: id, respond: respond)
        }
        server.onCancel = { [weak self] id in
            self?.remove(id, notify: false)
        }
    }

    public func start() { server.start() }
    public func stop() {
        for id in pending.map(\.id) { decide(id, .passToTerminal) }
        server.stop()
    }

    // MARK: Gelen istek

    /// Sunucudan (veya testten) gelen isteği işler.
    func receive(_ payload: PermissionRequestPayload, id: UUID, respond: @escaping @MainActor (ApprovalDecision) -> Void) {
        // Kullanıcının bu oturum için verdiği kapsam isteği karşılıyorsa sormadan onayla.
        if scopes[payload.sessionID, default: []].contains(where: { $0.covers(payload) }) {
            EdgelarkLog.ui.info("Permission approved by scope: \(payload.toolName, privacy: .public)")
            respond(.allow)
            return
        }
        // Kullanıcı zaten agent'ın terminaline bakıyorsa soru orada kalsın; iki
        // yerden birden sorulmasın.
        if preferences.approvalsStayInFrontmostTerminal,
           let host = hostBundleID(payload.sessionID),
           host == frontmostBundleID() {
            respond(.passToTerminal)
            return
        }

        let request = ApprovalRequest(payload: payload, id: id)
        pending.append(request)
        responders[id] = respond
        timeouts[id] = Task { [weak self, timeout] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            self?.decide(id, .passToTerminal)
        }
        EdgelarkLog.ui.info("Permission request: \(payload.toolName, privacy: .public) · \(request.projectName ?? "?", privacy: .public)")
        if pending.count == 1 { announce() }
    }

    // MARK: Kararlar

    public func allow(_ request: ApprovalRequest) { decide(request.id, .allow) }
    public func deny(_ request: ApprovalRequest) { decide(request.id, .deny) }
    public func passToTerminal(_ request: ApprovalRequest) { decide(request.id, .passToTerminal) }

    /// Onaylar ve kapsamı bu oturum için hatırlar. Kuyrukta aynı kapsama giren
    /// başka istek varsa onlar da onaylanır.
    public func allowAlways(_ request: ApprovalRequest) {
        guard let scope = request.scope else { allow(request); return }
        scopes[request.payload.sessionID, default: []].append(scope)
        decide(request.id, .allow)
        for other in pending where other.payload.sessionID == request.payload.sessionID && scope.covers(other.payload) {
            decide(other.id, .allow)
        }
    }

    /// Oturum bitti; kapsamları unutulur.
    public func forgetSession(_ sessionID: String) {
        scopes[sessionID] = nil
    }

    private func decide(_ id: UUID, _ decision: ApprovalDecision) {
        guard let respond = responders.removeValue(forKey: id) else { return }
        respond(decision)
        remove(id, notify: true)
    }

    private func remove(_ id: UUID, notify: Bool) {
        timeouts.removeValue(forKey: id)?.cancel()
        responders[id] = nil
        pending.removeAll { $0.id == id }
        if pending.isEmpty, openedPanel {
            openedPanel = false
            center.post(
                name: .edgelarkModuleRequestsDismiss,
                object: nil,
                userInfo: [EdgelarkModuleNotification.moduleIDKey: ModuleID.agentHUD.rawValue]
            )
        }
    }

    // MARK: Duyuru

    /// İlk istek gelince panel çentikten iner. Klavye odağı alınmaz: kullanıcı
    /// editörde yazarken tuşlar panele kaçıp bir şeyi onaylamasın.
    private func announce() {
        openedPanel = true
        center.post(
            name: .edgelarkModuleRequestsOpen,
            object: nil,
            userInfo: [EdgelarkModuleNotification.moduleIDKey: ModuleID.agentHUD.rawValue]
        )
        if preferences.playSound {
            NSSound(named: "Funk")?.play()
        }
    }
}
