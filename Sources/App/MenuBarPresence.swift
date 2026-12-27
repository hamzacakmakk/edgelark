import AppKit
import Foundation
import Observation

// MARK: - Gerçekler

/// Menü çubuğunun umursadığı ham veri.
///
/// Modüllerin kendisiyle değil bu ara katmanla çalışılır: menü çubuğu kararları
/// böylece ne AppKit'e ne de modül nesnelerine bağlı kalır, saf bir fonksiyonla
/// sınanabilir (`MenuBarPresenceModel`).
nonisolated public struct MenuBarFacts: Equatable, Sendable {
    /// Süren Deep Work oturumu; yoksa `nil`.
    public var session: Session?
    /// Menü çubuğuna çıkan tek kota — en sıkışık sağlayıcınınki.
    public var quota: Quota?

    public init(session: Session? = nil, quota: Quota? = nil) {
        self.session = session
        self.quota = quota
    }

    /// Süren oturumun menü çubuğuna yansıyan yanı.
    nonisolated public struct Session: Equatable, Sendable {
        /// Planlanan süreden kalan; açık uçlu oturumda `nil`.
        public var remaining: TimeInterval?
        /// Oturumun başından beri geçen süre.
        public var elapsed: TimeInterval
        /// Duraklatılmış mı? Duraklatılmış oturum ne azalır ne biter.
        public var isPaused: Bool

        public init(remaining: TimeInterval? = nil, elapsed: TimeInterval = 0, isPaused: Bool = false) {
            self.remaining = remaining
            self.elapsed = elapsed
            self.isPaused = isPaused
        }
    }

    /// Tek bir sağlayıcının kota durumu.
    nonisolated public struct Quota: Equatable, Sendable {
        /// Kullanıcıya gösterilen sağlayıcı adı ("Claude Code").
        public var providerName: String
        /// Kalan yüzde; ölçülemediyse `nil` — **asla 0 uydurulmaz**.
        public var remainingPercent: Int?
        /// Satıcı hız sınırı uyguluyor ya da kota tamamen dolmuş; ikisi de
        /// kullanıcı için aynı sonucu doğurur: agent şimdi koşmaz.
        public var isRateLimited: Bool

        public init(providerName: String, remainingPercent: Int? = nil, isRateLimited: Bool = false) {
            self.providerName = providerName
            self.remainingPercent = remainingPercent
            self.isRateLimited = isRateLimited
        }
    }
}

// MARK: - Gösterilecek durum

/// Menü çubuğunda gösterilecek **tek** satır.
///
/// Menü çubuğu dar: en çok bir işaret + birkaç karakter. Ayrıntı menünün
/// başındaki özet satırına, oradan da panellere bırakılır.
nonisolated public struct MenuBarStatus: Equatable, Sendable {
    /// İşaretin hangi hâlde çizileceği.
    nonisolated public enum Mark: Equatable, Sendable {
        /// Sade marka işareti; rengi sistem verir (bkz. `docs/design/brand.md`).
        case brand
        /// Kota kritik: aynı işaret, semantik uyarı renginde. Marka rengi
        /// değildir — marka rengi yalnız uygulama ikonunda yaşar.
        case warning
    }

    /// İşaretin hâli.
    public var mark: Mark
    /// İşaretin yanındaki kısa metin (`24′`); yoksa `nil`.
    public var title: String?
    /// Metin vurgulu çizilsin mi — oturum bitmek üzere.
    public var isEmphasized: Bool
    /// Menünün başındaki özet satırı; gösterilecek veri yoksa `nil`.
    public var summary: String?
    /// VoiceOver etiketi: simge tek başına hiçbir şey söylemez.
    public var accessibilityLabel: String

    public init(
        mark: Mark = .brand,
        title: String? = nil,
        isEmphasized: Bool = false,
        summary: String? = nil,
        accessibilityLabel: String = MenuBarPresenceModel.appName
    ) {
        self.mark = mark
        self.title = title
        self.isEmphasized = isEmphasized
        self.summary = summary
        self.accessibilityLabel = accessibilityLabel
    }
}

// MARK: - Karar

/// Durumdan gösterime giden saf eşleme.
///
/// AppKit'e dokunmaz, saat okumaz, paylaşılan bir duruma bakmaz: aynı girdi hep
/// aynı çıktıyı verir. Menü çubuğunun tüm kuralları burada yaşar,
/// `MenuBarPresence` yalnız bu kararı çizer.
nonisolated public enum MenuBarPresenceModel {
    /// Marka adı — metin yokken VoiceOver'ın okuduğu tek şey.
    public static let appName = "Edgelark"

    /// Oturumun "bitmek üzere" sayıldığı eşik. Beş dakika, kullanıcının işini
    /// toparlamaya başlaması için anlamlı en kısa süre; daha erken vurgulamak
    /// menü çubuğunu oturumun yarısında uyarıya çevirirdi.
    public static let endingSoonThreshold: TimeInterval = 5 * 60

    /// Kotanın kritik sayıldığı kalan yüzde. Altında yeni bir agent koşusu
    /// planlamak risklidir; kullanıcı bunu panel açmadan bilmeli.
    public static let criticalRemainingPercent = 10

    // MARK: Durum

    /// Gerçeklerden menü çubuğu satırını üretir.
    ///
    /// Öncelik değil **birleşim**: işaretin hâlini kota, yanındaki metni oturum
    /// belirler. İkisi aynı anda konuşabilir (uyarı renkli işaret + `24′`) ama
    /// satır yine tek kalır — menü çubuğunda ikinci bir rozete yer yok.
    ///
    /// - Parameter showsLiveStatus: `general.menuBarShowsLiveStatus`. Kapalıyken
    ///   simge de menü özeti de susar; kullanıcı "menü çubuğum sade olsun"
    ///   dediğinde yarım bir sadelik anlamsız olurdu.
    public static func status(for facts: MenuBarFacts, showsLiveStatus: Bool = true) -> MenuBarStatus {
        guard showsLiveStatus else { return MenuBarStatus() }
        let summary = summary(for: facts)
        return MenuBarStatus(
            mark: facts.quota.map(isCritical) == true ? .warning : .brand,
            title: facts.session.map(title(for:)),
            isEmphasized: facts.session.map(isEndingSoon) ?? false,
            summary: summary,
            accessibilityLabel: summary.map { String(localized: "Edgelark — \($0)") } ?? appName
        )
    }

    /// Kota kullanıcının dikkatini hak ediyor mu?
    public static func isCritical(_ quota: MenuBarFacts.Quota) -> Bool {
        if quota.isRateLimited { return true }
        guard let percent = quota.remainingPercent else { return false }
        return percent <= criticalRemainingPercent
    }

    /// Oturum bitmek üzere mi? Duraklatılmış oturum bitmez; vurgulanmaz.
    public static func isEndingSoon(_ session: MenuBarFacts.Session) -> Bool {
        guard !session.isPaused, let remaining = session.remaining else { return false }
        return remaining <= endingSoonThreshold
    }

    /// İşaretin yanındaki sayaç metni.
    ///
    /// Saniye yazılmaz: metin her saniye yeniden ölçülürse menü çubuğundaki
    /// komşu simgeler oynar. Dakika hem yeterli hem — monospaced rakamla —
    /// sabit genişliktedir.
    public static func title(for session: MenuBarFacts.Session) -> String {
        if let remaining = session.remaining {
            // Geri sayım yukarı yuvarlanır: son dakika `1′` görünür, `0′` yalnız
            // planlanan süre gerçekten dolduğunda yazar.
            return minutes(Int(ceil(max(0, remaining) / 60)))
        }
        // Açık uçlu oturumda geri sayılacak bir şey yok; geçen süre yazılır.
        return minutes(Int(max(0, session.elapsed) / 60))
    }

    /// Menünün başındaki özet satırı; gösterilecek veri yoksa `nil`.
    public static func summary(for facts: MenuBarFacts) -> String? {
        var parts: [String] = []
        if let session = facts.session { parts.append(sessionSummary(session)) }
        if let quota = facts.quota { parts.append(quotaSummary(quota)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: Sağlayıcı görüntüleri

    /// Görüntüler arasından menü çubuğuna çıkacak tek kotayı seçer: hız sınırı
    /// yemiş sağlayıcı her şeyi geçer, sonra en az kalanı olan.
    ///
    /// Ölçülemeyen ve "sınırsız" bildirilen limitler hiç sayılmaz — menü çubuğu
    /// da panel gibi uydurma sayı göstermez.
    /// - Parameter displayNames: `UsageStore.displayName(for:)` sonuçları;
    ///   sağlayıcı listesine bağlı kalmamak için dışarıdan verilir.
    public static func quota(
        from snapshots: [ProviderSnapshot],
        displayNames: [ProviderID: String] = [:]
    ) -> MenuBarFacts.Quota? {
        var best: MenuBarFacts.Quota?
        for snapshot in snapshots {
            let tightest = snapshot.limits
                .filter { !$0.isUnlimited }
                .compactMap { $0.consumption?.remainingPercent }
                .min()
            let rateLimited = isRateLimited(snapshot)
            guard rateLimited || tightest != nil else { continue }
            let candidate = MenuBarFacts.Quota(
                providerName: displayNames[snapshot.providerID] ?? snapshot.providerID.rawValue,
                remainingPercent: tightest,
                // Kota tamamen dolduysa kullanıcı için satıcının 429'undan farkı yok.
                isRateLimited: rateLimited || tightest == 0
            )
            if best.map({ severity(candidate) > severity($0) }) ?? true { best = candidate }
        }
        return best
    }

    /// Satıcı hız sınırı görüntüde yalnız hata mesajı olarak yaşar
    /// (bkz. `UsageStore.degrade`). Aranan metin elle yazılmaz, `ProviderError`
    /// enum'unun kendisinden türetilir: mesaj güncellenince eşleşme sessizce
    /// kırılmasın.
    public static func isRateLimited(_ snapshot: ProviderSnapshot) -> Bool {
        guard case let .error(message) = snapshot.status else { return false }
        return message.hasPrefix(rateLimitMarker)
    }

    private static let rateLimitMarker: String = {
        let text = ProviderError.rateLimited(until: .distantPast).errorDescription ?? ""
        return text.components(separatedBy: " — ").first ?? text
    }()

    /// Kotaların sıralaması: hız sınırı en üstte, sonra en az kalan.
    private static func severity(_ quota: MenuBarFacts.Quota) -> Int {
        if quota.isRateLimited { return .max }
        guard let percent = quota.remainingPercent else { return -1 }
        return 100 - percent
    }

    // MARK: Metinler

    private static func minutes(_ value: Int) -> String {
        // Prime işareti (′) dakikanın evrensel kısaltması: "dk" iki karakter
        // daha yer kaplar, menü çubuğunda her piksel komşu simgeden çalınır.
        "\(value)′"
    }

    private static func sessionSummary(_ session: MenuBarFacts.Session) -> String {
        if session.isPaused {
            return String(localized: "Session: paused")
        }
        if let remaining = session.remaining {
            return String(localized: "Session: \(SessionFormatting.duration(remaining)) left")
        }
        return String(localized: "Session: \(SessionFormatting.duration(session.elapsed)) elapsed")
    }

    private static func quotaSummary(_ quota: MenuBarFacts.Quota) -> String {
        if quota.isRateLimited {
            return String(localized: "\(quota.providerName): rate limited")
        }
        guard let percent = quota.remainingPercent else {
            return String(localized: "\(quota.providerName): quota unavailable")
        }
        return String(localized: "\(quota.providerName): \(percent)% left")
    }
}

// MARK: - Menü çubuğu

/// `NSStatusItem`'ı besleyen tip: modüllerin durumunu dinler, menü çubuğundaki
/// işareti ve menünün başındaki özet satırını günceller.
///
/// `AppDelegate`'ten ayrı durmasının nedeni sahiplik: simgenin ne göstereceği
/// uygulamanın kurulum sırasıyla değil modüllerin durumuyla ilgilidir, ve o
/// kural (`MenuBarPresenceModel`) testlerle korunur.
///
/// Gözlem için `withObservationTracking` seçildi, yeni bir bildirim değil:
/// sayaç (saniyede bir) ve kota (30 sn'de bir) zaten `@Observable` durumda
/// yaşıyor; ayrı bir `Notification` tanımlamak aynı gerçeğin ikinci bir
/// kaynağını yaratırdı.
@MainActor
public final class MenuBarPresence {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    private let agentHUD: AgentHUDModule
    private let session: SessionModule
    private let settings: EdgelarkSettings

    private var statusItem: NSStatusItem?
    /// En son çizilen durum; aynıysa AppKit hiç rahatsız edilmez.
    private var rendered: MenuBarStatus?
    private var isStopped = false

    public init(agentHUD: AgentHUDModule, session: SessionModule, settings: EdgelarkSettings = .shared) {
        self.agentHUD = agentHUD
        self.session = session
        self.settings = settings
    }

    // MARK: Kurulum

    /// Simgeyi menü çubuğuna kurar ve durumu dinlemeye başlar.
    /// - Parameter menu: Tıklanınca açılacak menü; başlık satırlarını
    ///   `AppDelegate` `menuNeedsUpdate`'te tazeler.
    public func install(menu: NSMenu) {
        guard statusItem == nil else { return }
        // Değişken genişlik: sayaç belirip kaybolurken işaret kırpılmasın.
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.menu = menu
        statusItem = item
        refresh()
        observe()
    }

    /// Kullanıcı "Menü Çubuğu Simgesini Gizle" dediğinde.
    public var isVisible: Bool {
        get { statusItem?.isVisible ?? false }
        set { statusItem?.isVisible = newValue }
    }

    /// Uygulama kapanırken: gözlem yeniden kurulmaz, simge bardan çekilir.
    public func stop() {
        isStopped = true
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
        }
        statusItem = nil
    }

    // MARK: Durum

    /// O anki karar. Menü ve çizim buradan okur.
    public var status: MenuBarStatus {
        MenuBarPresenceModel.status(for: currentFacts(), showsLiveStatus: settings.menuBarShowsLiveStatus)
    }

    /// Menünün başındaki tıklanamaz özet satırı; gösterilecek veri yoksa `nil`.
    public func summaryItem() -> NSMenuItem? {
        guard let summary = status.summary else { return nil }
        let item = NSMenuItem(title: summary, action: nil, keyEquivalent: "")
        // Eylemi olmayan satır `autoenablesItems` ile zaten sönük çizilir; açıkça
        // yazılması niyeti belli eder: bu satır bir düğme değil, bir başlık.
        item.isEnabled = false
        return item
    }

    /// Simgeyi o anki duruma göre yeniden çizer.
    public func refresh() {
        let status = status
        guard rendered != status else { return }
        rendered = status
        apply(status)
    }

    // MARK: Çizim

    private func apply(_ status: MenuBarStatus) {
        guard let button = statusItem?.button else { return }
        button.image = Self.markImage
        // Marka işareti template'tir; rengi normalde sistem verir. Kota kritikken
        // semantik uyarı rengi bindirilir — marka rengi değil, uygulamanın her
        // yerinde "dikkat" demek olan turuncu (bkz. Agent HUD satırları).
        button.contentTintColor = status.mark == .warning ? .systemOrange : nil
        if let title = status.title {
            button.imagePosition = .imageLeading
            button.attributedTitle = Self.attributedTitle(title, emphasized: status.isEmphasized)
        } else {
            button.imagePosition = .imageOnly
            button.attributedTitle = NSAttributedString()
        }
        button.setAccessibilityLabel(status.accessibilityLabel)
    }

    /// Marka işareti (kenara tünemiş kuş); katalogda yoksa SF Symbol yedeği.
    private static let markImage: NSImage? = {
        let image = NSImage(named: "MenuBarMark")
            ?? NSImage(systemSymbolName: "bird", accessibilityDescription: MenuBarPresenceModel.appName)
        image?.accessibilityDescription = MenuBarPresenceModel.appName
        image?.isTemplate = true
        return image
    }()

    private static func attributedTitle(_ text: String, emphasized: Bool) -> NSAttributedString {
        // Monospaced rakam: 24′ → 23′ geçişinde metnin genişliği değişmesin,
        // yanındaki menü çubuğu simgeleri her dakika yerinden oynamasın.
        // Punto sistemden alınır, elle yazılmaz: menü çubuğunun kendi tipografi
        // ölçeğidir (`Typography.swift` semantik ölçekleri SwiftUI içindir).
        let font = NSFont.monospacedDigitSystemFont(
            ofSize: NSFont.menuBarFont(ofSize: 0).pointSize,
            weight: emphasized ? .semibold : .regular
        )
        var attributes: [NSAttributedString.Key: Any] = [.font: font]
        // Bitmek üzere olan oturum, işaret sade kalsa bile fark edilsin.
        if emphasized { attributes[.foregroundColor] = NSColor.systemOrange }
        // Baştaki boşluk işaretle sayacı ayırır; `imagePosition` aradaki payı
        // kendiliğinden vermiyor.
        return NSAttributedString(string: " " + text, attributes: attributes)
    }

    // MARK: Gözlem

    /// Modüllerin `@Observable` durumunu izler ve her değişimde bir kez çizer.
    private func observe() {
        guard !isStopped else { return }
        withObservationTracking {
            _ = currentFacts()
            _ = settings.menuBarShowsLiveStatus
        } onChange: { [weak self] in
            // `onChange` değişimden **önce** çağrılır; yeni değeri okumak için bir
            // sonraki tura geçilir. Aynı hop gözlemi de yeniden kurar —
            // `withObservationTracking` tek atımlıktır.
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refresh()
                self.observe()
            }
        }
    }

    private func currentFacts() -> MenuBarFacts {
        MenuBarFacts(session: sessionFact(), quota: quotaFact())
    }

    private func sessionFact() -> MenuBarFacts.Session? {
        let engine = session.engine
        guard let current = engine.session else { return nil }
        // Motorun `now`'u okunur, `Date.now` değil: uyku/uyanma boyunca doğru
        // kalan tek zaman kaynağı odur, üstelik gözlemlenebilirdir.
        let now = engine.now
        return MenuBarFacts.Session(
            remaining: current.remaining(at: now),
            elapsed: current.elapsed(at: now),
            isPaused: current.isPaused
        )
    }

    private func quotaFact() -> MenuBarFacts.Quota? {
        // Yalnız HUD'da görünen sağlayıcılar: kullanıcının gizlediği bir sağlayıcı
        // menü çubuğunu da uyarmamalı.
        let snapshots = agentHUD.visibleSnapshots
        let names = Dictionary(
            snapshots.map { ($0.providerID, agentHUD.store.displayName(for: $0.providerID)) },
            uniquingKeysWith: { first, _ in first }
        )
        return MenuBarPresenceModel.quota(from: snapshots, displayNames: names)
    }
}
