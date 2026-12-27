import AppKit
import Observation
import SwiftUI

// MARK: - Shell sözleşmesi

// `edgelarkModuleRequestsExpand` Core'da (`ModuleNotifications.swift`) tanımlıdır;
// bu modül `userInfo`'ya ek olarak `reason` ve `sessionID` de koyar.
public extension Notification.Name {
    /// Bir agent oturumu koşmayı bıraktı (bitti ya da girdi bekliyor).
    ///
    /// Bilgilendirmedir: Session ve Günün Özeti modülleri de bunu dinleyebilir.
    ///
    /// `userInfo`: ``EdgelarkNotificationKey`` altındaki `providerID`, `sessionID`,
    /// `projectPath`, `state`, `title`, `hostBundleID`.
    static let edgelarkAgentSessionDidFinish =
        Notification.Name("com.hamzacakmak.edgelark.agent.sessionDidFinish")
}

/// ``Notification/userInfo`` anahtarları. Değerlerin tamamı `String`'dir —
/// bildirimler süreç içi ama aktörler arası geçtiği için basit tutulur.
nonisolated public enum EdgelarkNotificationKey {
    /// Shell'in okuduğu anahtarla aynı — bkz. `EdgelarkModuleNotification.moduleIDKey`.
    public static let moduleID = EdgelarkModuleNotification.moduleIDKey
    public static let reason = "reason"
    public static let providerID = "providerID"
    public static let sessionID = "sessionID"
    public static let projectPath = "projectPath"
    public static let state = "state"
    public static let title = "title"
    public static let hostBundleID = "hostBundleID"
}

/// ``Notification/Name/edgelarkModuleRequestsExpand`` için standart gerekçeler.
nonisolated public enum EdgelarkExpandReason {
    /// Bir agent oturumu bitti.
    public static let agentSessionFinished = "agent-session-finished"
    /// Bir agent kullanıcıdan girdi bekliyor.
    public static let agentSessionWaiting = "agent-session-waiting"
}

// MARK: - Tercihler

/// Agent HUD'ın kullanıcı tercihleri.
///
/// Varsayılanlar `PLAN.md` bölüm 5 madde 9'a uyar: **ses kapalı**. Bildirim ve
/// otomatik genişletme açık, uygulamayı öne alma kapalı — kullanıcının
/// odağını izinsiz çalmayız.
@MainActor
@Observable
public final class AgentHUDPreferences {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    public static let shared = AgentHUDPreferences()

    @ObservationIgnored private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Keys.notifyOnSessionEnd: true,
            Keys.autoExpandOnSessionEnd: true,
            Keys.activateHostAppOnSessionEnd: false,
            Keys.playSound: false,
            Keys.showsLivePeek: true,
            Keys.minimumRunSecondsForWaitingAlert: 45,
            Keys.approvalsStayInFrontmostTerminal: false,
        ])
    }

    /// "Girdi bekliyor" uyarısı için oturumun en az kaç saniye koşmuş olması gerekir.
    /// Kullanıcı Claude Code ile sohbet ederken her turn sonu `idle`'a düşer; kısa
    /// turlar uyarı üretmesin, yalnız uzun agent koşuları üretsin.
    public var minimumRunSecondsForWaitingAlert: TimeInterval {
        get { access(keyPath: \.minimumRunSecondsForWaitingAlert); return defaults.double(forKey: Keys.minimumRunSecondsForWaitingAlert) }
        set { withMutation(keyPath: \.minimumRunSecondsForWaitingAlert) { defaults.set(newValue, forKey: Keys.minimumRunSecondsForWaitingAlert) } }
    }

    /// `UserDefaults` anahtarları — Ayarlar paneli (Faz 5) aynılarını yazar.
    public enum Keys {
        public static let notifyOnSessionEnd = "edgelark.agentHUD.notifyOnSessionEnd"
        public static let autoExpandOnSessionEnd = "edgelark.agentHUD.autoExpandOnSessionEnd"
        public static let activateHostAppOnSessionEnd = "edgelark.agentHUD.activateHostAppOnSessionEnd"
        public static let minimumRunSecondsForWaitingAlert = "edgelark.agentHUD.minimumRunSecondsForWaitingAlert"
        public static let playSound = "edgelark.agentHUD.playSound"
        public static let hiddenProviders = "edgelark.agentHUD.hiddenProviders"
        public static let pinnedProviders = "edgelark.agentHUD.pinnedProviders"
        public static let showsLivePeek = "edgelark.agentHUD.showsLivePeek"
        public static let approvalsStayInFrontmostTerminal = "edgelark.agentHUD.approvalsStayInFrontmostTerminal"
    }

    /// Agent'ın terminali öndeyse izin sorusu terminalde kalsın mı? Varsayılan
    /// kapalı: soru her zaman çentikten iner. Açıkken terminale bakan kullanıcı
    /// soruyu orada görür; ilk sürümde açıktı ve "panel hiç gelmiyor" sanıldı.
    public var approvalsStayInFrontmostTerminal: Bool {
        get { access(keyPath: \.approvalsStayInFrontmostTerminal); return defaults.bool(forKey: Keys.approvalsStayInFrontmostTerminal) }
        set { withMutation(keyPath: \.approvalsStayInFrontmostTerminal) { defaults.set(newValue, forKey: Keys.approvalsStayInFrontmostTerminal) } }
    }

    /// Bir agent koşarken kenar şeridi canlansın mı?
    ///
    /// Şerit her zaman ekranda; oynayan bir eleman bazı kullanıcılar için dikkat
    /// dağıtıcı. Kapalıyken "koşuyor" bilgisi yalnız şeridin renginden okunur.
    public var showsLivePeek: Bool {
        get { access(keyPath: \.showsLivePeek); return defaults.bool(forKey: Keys.showsLivePeek) }
        set { withMutation(keyPath: \.showsLivePeek) { defaults.set(newValue, forKey: Keys.showsLivePeek) } }
    }

    /// Kullanıcının açıkça gizlediği sağlayıcılar (`ProviderID.rawValue`).
    public var hiddenProviders: Set<String> {
        get { access(keyPath: \.hiddenProviders); return Set(defaults.stringArray(forKey: Keys.hiddenProviders) ?? []) }
        set { withMutation(keyPath: \.hiddenProviders) { defaults.set(Array(newValue).sorted(), forKey: Keys.hiddenProviders) } }
    }

    /// Kullanıcının veri üretmese de göstermek istediği sağlayıcılar.
    public var pinnedProviders: Set<String> {
        get { access(keyPath: \.pinnedProviders); return Set(defaults.stringArray(forKey: Keys.pinnedProviders) ?? []) }
        set { withMutation(keyPath: \.pinnedProviders) { defaults.set(Array(newValue).sorted(), forKey: Keys.pinnedProviders) } }
    }

    /// Oturum bittiğinde sistem bildirimi gönder. Varsayılan: **açık**.
    public var notifyOnSessionEnd: Bool {
        get { access(keyPath: \.notifyOnSessionEnd); return defaults.bool(forKey: Keys.notifyOnSessionEnd) }
        set { withMutation(keyPath: \.notifyOnSessionEnd) { defaults.set(newValue, forKey: Keys.notifyOnSessionEnd) } }
    }

    /// Oturum bittiğinde paneli otomatik genişlet. Varsayılan: **açık**.
    public var autoExpandOnSessionEnd: Bool {
        get { access(keyPath: \.autoExpandOnSessionEnd); return defaults.bool(forKey: Keys.autoExpandOnSessionEnd) }
        set { withMutation(keyPath: \.autoExpandOnSessionEnd) { defaults.set(newValue, forKey: Keys.autoExpandOnSessionEnd) } }
    }

    /// Oturum bittiğinde ilgili uygulamayı öne al. Varsayılan: **kapalı**.
    public var activateHostAppOnSessionEnd: Bool {
        get {
            access(keyPath: \.activateHostAppOnSessionEnd)
            return defaults.bool(forKey: Keys.activateHostAppOnSessionEnd)
        }
        set {
            withMutation(keyPath: \.activateHostAppOnSessionEnd) {
                defaults.set(newValue, forKey: Keys.activateHostAppOnSessionEnd)
            }
        }
    }

    /// Bildirim sesi. Varsayılan: **kapalı** (`PLAN.md` bölüm 5, madde 9).
    public var playSound: Bool {
        get { access(keyPath: \.playSound); return defaults.bool(forKey: Keys.playSound) }
        set { withMutation(keyPath: \.playSound) { defaults.set(newValue, forKey: Keys.playSound) } }
    }
}

// MARK: - Modül

/// Agent HUD — Edgelark'ın ilk kancası.
///
/// Peek'te sağlayıcı başına küçük halkalar; açıkken sağlayıcı satırları,
/// kalan yüzde, reset geri sayımı ve altında koşan oturumlar. Codenotch'tan
/// farkı budur: yalnız limit değil, **hangi agent hangi projede hâlâ koşuyor**.
@MainActor
@Observable
public final class AgentHUDModule: WorkspaceModule {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}


    // MARK: WorkspaceModule

    public static let id = ModuleID.agentHUD
    public let title = String(localized: "Agents")
    public let symbolName = "circle.hexagongrid"
    public let preferredZones: [Zone] = [Zone(.top, .center)]
    public let intrinsicSize: PanelSize = .regular

    public var peekView: AnyView { AnyView(AgentHUDPeekView(module: self)) }
    public var expandedView: AnyView { AnyView(AgentHUDPanelView(module: self)) }

    // MARK: Durum

    /// Kullanım verisinin tek kaynağı.
    public let store: UsageStore
    /// Claude Code izin istekleri.
    public let approvals: ApprovalCenter
    /// Context Engine'den gelen son bağlam.
    public private(set) var context: WorkContext = .unknown
    /// Panelde geçici olarak gösterilen kullanıcı mesajı (ör. "komut kopyalandı").
    public private(set) var transientMessage: String?
    /// Yoklama ve dosya izleme ayakta mı? Boş panelin "yokluyor" iddiası buna dayanır.
    public private(set) var isWatching = false
    /// Panelin yaslandığı kenar — peek şeridinin yönü için. Shell `panelWillAppear` ile verir.
    public var hostEdge: ScreenEdge = .top

    /// Kenar şeridi bir agent koşarken canlansın mı? (Ayarlar › Modüller)
    ///
    /// `preferences` `@ObservationIgnored` ama kendisi `@Observable`: okuma onun
    /// kendi izlemesine düşer, tercih değişince görünüm yeniden çizilir.
    public var showsLivePeek: Bool { preferences.showsLivePeek }

    @ObservationIgnored private let preferences: AgentHUDPreferences
    @ObservationIgnored private let notifier: SessionNotifier
    @ObservationIgnored private let center: NotificationCenter

    public init(
        store: UsageStore = UsageStore(),
        approvals: ApprovalCenter = ApprovalCenter(),
        preferences: AgentHUDPreferences = .shared,
        notifier: SessionNotifier = .shared,
        notificationCenter: NotificationCenter = .default
    ) {
        self.store = store
        self.approvals = approvals
        self.preferences = preferences
        self.notifier = notifier
        self.center = notificationCenter
        store.onSessionTransition = { [weak self] transition in
            self?.handle(transition)
        }
        approvals.hostBundleID = { [weak self] sessionID in
            self?.store.snapshots.lazy.flatMap(\.sessions).first { $0.id == sessionID }?.hostBundleID
        }
    }

    /// Modülü çalıştırır: bildirim izni istenir, yoklama başlar.
    public func start() {
        notifier.prepare()
        store.start()
        approvals.start()
        isWatching = true
    }

    /// Modülü durdurur.
    public func stop() {
        approvals.stop()
        store.stop()
        isWatching = false
    }

    public func contextDidChange(_ context: WorkContext) {
        self.context = context
    }

    /// Panel açılıyor: kota "direkt güncel" olsun diye tüm sağlayıcılar yeniden
    /// yoklanır. Geri çekilme penceresi içindeki sağlayıcı atlanır (`force` yok),
    /// yani hızlı aç-kapa yoklama fırtınası üretmez.
    ///
    /// Panel açılınca kota 10 sn'den eskiyse tazelenir. Panel İLK açıldığında
    /// sağlayıcılara bir kez keychain diyaloğu hakkı verilir (PLAN §5.10: izin
    /// uygulama açılışında değil, kullanıcı ilgili yere geldiğinde istenir).
    public func panelWillAppear(on edge: ScreenEdge) {
        hostEdge = edge
        let firstOpen = !hasOpenedPanelOnce
        hasOpenedPanelOnce = true
        Task {
            if firstOpen {
                await store.grantKeychainPrompt()
            } else {
                await store.refreshIfStale(olderThan: 10)
            }
        }
    }

    @ObservationIgnored private var hasOpenedPanelOnce = false

    /// Son başarılı yoklamanın anı — eylem çubuğundaki "az önce / 24 sn önce" için.
    /// Tam tur bitmişse onun zamanı; yoksa görüntülerin en yenisi (önbellekten
    /// gelen eski okumalar dahil — "3 sa önce" dürüst bir cevaptır). Hiç yoksa `nil`.
    public var lastRefreshedAt: Date? {
        if let sweep = store.lastRefreshedAt { return sweep }
        return store.snapshots.map(\.capturedAt).filter { $0 > .distantPast }.max()
    }

    public func handle(_ intent: ModuleIntent) async {
        switch intent {
        case .primary, .refresh:
            await store.refreshAll()
        case .named(let name) where name.hasPrefix("refresh:"):
            await store.refresh(ProviderID(String(name.dropFirst("refresh:".count))), force: true)
        case .named, .text:
            break
        }
    }

    /// Gürültü filtresi. Uyarı üretmeyen durumlar:
    /// - kısa bir turdan sonra girdi beklemeye geçiş (kullanıcı zaten sohbet ediyor)
    /// - oturumu barındıran uygulama ön planda (kullanıcı zaten bakıyor)
    private func shouldAlert(for transition: SessionTransition) -> Bool {
        if transition.newState == .waitingForInput,
           let ran = transition.runDuration,
           ran < preferences.minimumRunSecondsForWaitingAlert {
            EdgelarkLog.ui.debug("Short turn (\(Int(ran), privacy: .public) s) — no alert: \(transition.session.title, privacy: .public)")
            return false
        }
        if let host = transition.session.hostBundleID,
           host == context.frontmostBundleID {
            EdgelarkLog.ui.debug("Host app is frontmost — no alert: \(transition.session.title, privacy: .public)")
            return false
        }
        return true
    }

    // MARK: Sağlayıcı görünürlüğü

    /// HUD'da yer alan sağlayıcılar.
    ///
    /// Kural: kullanıcı açıkça gizlediyse gizli; açıkça eklediyse görünür; aksi
    /// hâlde yalnız **veri üretenler** görünür (taze/eski okuma ya da oturum).
    /// Kurulu olmayan veya giriş yapılmamış sağlayıcı yer kaplamaz; "+" menüsünden
    /// eklenebilir.
    public var visibleSnapshots: [ProviderSnapshot] {
        store.snapshots.filter { isVisible($0) }
    }

    /// "+" menüsünde listelenen, şu an gizli sağlayıcılar.
    public var hiddenSnapshots: [ProviderSnapshot] {
        store.snapshots.filter { !isVisible($0) }
    }

    /// Kullanıcının **elle** gizlediği sağlayıcılar. Boş panelde "hiç sağlayıcı yok"
    /// ile "sen gizledin" ayrı cümleler; veri üretmediği için düşenler buraya girmez.
    public var explicitlyHiddenSnapshots: [ProviderSnapshot] {
        store.snapshots.filter { preferences.hiddenProviders.contains($0.providerID.rawValue) }
    }

    public func isVisible(_ snapshot: ProviderSnapshot) -> Bool {
        let id = snapshot.providerID.rawValue
        if preferences.hiddenProviders.contains(id) { return false }
        if preferences.pinnedProviders.contains(id) { return true }
        return Self.producesData(snapshot)
    }

    /// Sağlayıcı kendiliğinden görünmeyi hak ediyor mu: veri var ya da oturum var.
    public static func producesData(_ snapshot: ProviderSnapshot) -> Bool {
        switch snapshot.status {
        case .ok, .stale: return true
        case .needsAuth, .error: return !snapshot.sessions.isEmpty
        }
    }

    /// Kullanıcı seçimi: göster/gizle. Otomatik kuralı ezer ve kalıcıdır.
    public func setProvider(_ id: ProviderID, visible: Bool) {
        var hidden = preferences.hiddenProviders
        var pinned = preferences.pinnedProviders
        if visible {
            hidden.remove(id.rawValue)
            pinned.insert(id.rawValue)
        } else {
            pinned.remove(id.rawValue)
            hidden.insert(id.rawValue)
        }
        preferences.hiddenProviders = hidden
        preferences.pinnedProviders = pinned
    }

    // MARK: Yanıt bekleyenler

    /// Görünür sağlayıcılardaki, kullanıcıdan girdi bekleyen oturumlar — en uzun
    /// süredir bekleyen önce. Gizli sağlayıcının oturumu sayılmaz; kullanıcı onu
    /// görmek istemedi.
    public var waitingSessions: [AgentSession] {
        visibleSnapshots
            .flatMap { $0.sessions.filter { $0.state == .waitingForInput } }
            .sorted { $0.updatedAt < $1.updatedAt }
    }

    /// Bekleyen oturuma gitmek: oturumu barındıran uygulama biliniyorsa o, yoksa
    /// Terminal öne alınır. Çalışmıyorsa açılır — kullanıcı satıra kendisi tıkladı.
    public func activateHost(of session: AgentSession) {
        let bundleID = session.hostBundleID ?? Self.terminalBundleID
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
            running.activate()
            return
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            EdgelarkLog.ui.notice("Couldn't find the app to bring forward: \(bundleID, privacy: .public)")
            return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// CLI oturumları için varsayılan hedef.
    static let terminalBundleID = "com.apple.Terminal"

    // MARK: Sıralama ve vurgu

    /// Aktif projenin kökü — `contextDidChange` ile gelir.
    public var activeProjectRoot: URL? { context.project?.root }

    /// Bir görüntünün oturumlarını panel sırasına sokar:
    /// **aktif projeye ait olanlar en üstte**, sonra koşanlar, sonra son etkinlik.
    public func orderedSessions(in snapshot: ProviderSnapshot) -> [AgentSession] {
        let root = activeProjectRoot
        return snapshot.sessions.sorted { lhs, rhs in
            let leftActive = lhs.belongs(to: root)
            let rightActive = rhs.belongs(to: root)
            if leftActive != rightActive { return leftActive }
            let leftRank = Self.rank(lhs.state)
            let rightRank = Self.rank(rhs.state)
            if leftRank != rightRank { return leftRank < rightRank }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    /// Satır aktif projeye ait mi? Vurgulama buna bakar.
    public func isHighlighted(_ session: AgentSession) -> Bool {
        session.belongs(to: activeProjectRoot)
    }

    private static func rank(_ state: SessionState) -> Int {
        switch state {
        case .running: 0
        case .waitingForInput: 1
        case .finished: 2
        }
    }

    // MARK: Eylemler

    /// Tek bir sağlayıcıyı yeniden yoklar (satıra tıklama).
    public func refresh(_ id: ProviderID) {
        Task { await store.refresh(id, force: true) }
    }

    /// `needsAuth` satırındaki eylem düğmesi.
    ///
    /// İpucu metninde ters tırnak içinde bir komut varsa panoya kopyalanır;
    /// yoksa yalnız yeniden yoklama yapılır. Edgelark kullanıcının terminaline
    /// izinsiz komut yazmaz.
    public func performAuthAction(for snapshot: ProviderSnapshot) {
        if let command = Self.command(in: snapshot.authHint) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(command, forType: .string)
            transientMessage = String(localized: "Copied `\(command)` to the clipboard")
        } else {
            transientMessage = nil
        }
        // Kullanıcı açıkça istedi: keychain diyaloğu (gerekiyorsa) bu tıklamayla çıkar.
        Task { await store.grantKeychainPrompt() }
    }

    /// `needsAuth` düğmesinin başlığı.
    public func authActionTitle(for snapshot: ProviderSnapshot) -> String {
        Self.command(in: snapshot.authHint) == nil ? String(localized: "Try again") : String(localized: "Copy command")
    }

    /// İpucu metnindeki ters tırnaklı komutu çıkarır.
    static func command(in hint: String?) -> String? {
        guard let hint else { return nil }
        let parts = hint.split(separator: "`", omittingEmptySubsequences: false)
        guard parts.count >= 3 else { return nil }
        let command = String(parts[1]).trimmingCharacters(in: .whitespaces)
        return command.isEmpty ? nil : command
    }

    // MARK: Oturum geçişleri

    /// Bir oturum koşmayı bıraktığında: bildirim + panel genişletme isteği +
    /// (istenirse) uygulamayı öne alma.
    private func handle(_ transition: SessionTransition) {
        if transition.newState == .finished {
            approvals.forgetSession(transition.session.id)
        }
        guard transition.isCompletion else { return }
        guard shouldAlert(for: transition) else { return }
        EdgelarkLog.ui.info(
            """
            Session state changed: \(transition.session.title, privacy: .public) \
            \(transition.previousState.rawValue, privacy: .public) → \
            \(transition.newState.rawValue, privacy: .public)
            """
        )

        notifier.notify(transition)

        center.post(
            name: .edgelarkAgentSessionDidFinish,
            object: nil,
            userInfo: [
                EdgelarkNotificationKey.providerID: transition.session.providerID.rawValue,
                EdgelarkNotificationKey.sessionID: transition.session.id,
                EdgelarkNotificationKey.projectPath: transition.session.projectPath ?? "",
                EdgelarkNotificationKey.state: transition.newState.rawValue,
                EdgelarkNotificationKey.title: transition.session.title,
                EdgelarkNotificationKey.hostBundleID: transition.session.hostBundleID ?? "",
            ]
        )

        if preferences.autoExpandOnSessionEnd {
            center.post(
                name: .edgelarkModuleRequestsExpand,
                object: nil,
                userInfo: [
                    EdgelarkNotificationKey.moduleID: Self.id.rawValue,
                    EdgelarkNotificationKey.reason: transition.newState == .finished
                        ? EdgelarkExpandReason.agentSessionFinished
                        : EdgelarkExpandReason.agentSessionWaiting,
                    EdgelarkNotificationKey.sessionID: transition.session.id,
                ]
            )
        }

        if preferences.activateHostAppOnSessionEnd,
           let bundleID = transition.session.hostBundleID {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            running.first?.activate()
        }
    }
}
