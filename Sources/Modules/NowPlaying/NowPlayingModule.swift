import AppKit
import Observation
import SwiftUI

/// Çalan — Spotify ve Müzik için kenar paneli.
///
/// Peek'te küçük kapak küpü ve çalıyorsa üç çubuklu ses dalgası; açıkken kapak,
/// parça, ilerleme (sürüklenerek seek), ⏮ ⏯ ⏭ ve ses kaydırıcısı. Oynatıcılarla
/// konuşma işi ``MediaCoordinator``'da; bu modül yalnız Shell sözleşmesini,
/// klavye kısayollarını ve **focus preset** hafızasını taşır.
///
/// Focus preset: bir projede parça çalarken parça o projeye yazılır. Kullanıcı
/// projeye geri döndüğünde ve o an başka bir şey çalıyorsa (ya da hiçbir şey
/// çalmıyorsa) panelde "Bu projede: <parça>" satırı ve ▶ görünür. **Otomatik
/// oynatma yoktur.**
///
/// İzin (`PLAN.md` §5.10): Automation diyaloğu uygulama açılışında değil,
/// kullanıcı paneli **ilk kez açtığında** çıkar — ilk AppleEvent o anda gider.
///
/// Shell'in bilmesi gerekenler:
/// - `panelWillAppear(on:)` yoklamayı 1 sn'ye çıkarır, `panelWillDisappear()` 10 sn'ye düşürür.
/// - `start()` / `stop()` AppDelegate'ten çağrılır (kapalıyken hafif yoklama için).
@Observable
public final class NowPlayingModule: WorkspaceModule {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    // MARK: WorkspaceModule

    public static let id: ModuleID = .nowPlaying
    public let title = String(localized: "Now Playing")
    public let symbolName = "music.note"
    public var preferredZones: [Zone] { [Zone(.bottom, .start)] }

    /// Üst sınır: kapak satırı + ilerleme + kontroller + ses çubuğu; preset satırı ya
    /// da izin uyarısı varken bir satır daha. Panel içeriği kadar kalır.
    public var intrinsicSize: PanelSize {
        var size = PanelSize(width: PanelSize.compact.width, height: 300)
        if projectPreset != nil || deniedPlayer != nil {
            size.height += Metrics.rowHeight + Metrics.grid
        }
        return size
    }

    public var peekView: AnyView {
        AnyView(NowPlayingPeek(module: self))
    }

    public var expandedView: AnyView {
        AnyView(NowPlayingPanel(module: self))
    }

    // MARK: Gözlemlenen durum

    /// Oynatıcı durumu ve kontrollerin tek kaynağı.
    public let coordinator: MediaCoordinator
    /// Panelin hangi kenarda durduğu — peek yönü için. Shell ayarlar.
    public var hostEdge: ScreenEdge = .bottom
    /// Context Engine'den gelen son bağlam.
    public private(set) var context: WorkContext = .unknown
    /// Aktif projede en son çalan ve şu an çalmayan parça; yoksa `nil`.
    public private(set) var projectPreset: FocusPreset?
    /// Değeri her arttığında panel klavye odağını kendine alır.
    public private(set) var focusToken = 0

    @ObservationIgnored private let presets: FocusPresetStore

    /// - Parameters:
    ///   - coordinator: Oynatıcı koordinatörü. Varsayılan Spotify + Müzik.
    ///   - presets: Proje başına parça hafızası.
    public init(
        coordinator: MediaCoordinator = MediaCoordinator(),
        presets: FocusPresetStore = FocusPresetStore()
    ) {
        self.coordinator = coordinator
        self.presets = presets
        coordinator.onSnapshotChange = { [weak self] snapshot in
            self?.snapshotDidChange(snapshot)
        }
    }

    /// Kapalı hâldeki hafif yoklamayı başlatır. AppDelegate açılışta çağırır.
    public func start() {
        coordinator.start()
    }

    /// Yoklamayı durdurur.
    public func stop() {
        coordinator.stop()
    }

    // MARK: Bağlam

    /// Proje değişti: yeni projenin preset'i hesaplanır. Hiçbir şey çalınmaz.
    public func contextDidChange(_ context: WorkContext) {
        self.context = context
        recomputeProjectPreset()
    }

    public func handle(_ intent: ModuleIntent) async {
        switch intent {
        case .primary:
            coordinator.playPause()
        case .refresh:
            await coordinator.refresh()
        case let .named(name):
            switch name {
            case "playPause": coordinator.playPause()
            case "next": coordinator.next()
            case "previous": coordinator.previous()
            case "playPreset": playProjectPreset()
            case "openSettings": MediaCoordinator.openAutomationSettings()
            default: break
            }
        case .text:
            break
        }
    }

    // MARK: Panel yaşam döngüsü

    /// Panel açılıyor: yoklama sıklaşır, klavye odağı istenir. İlk açılışta
    /// Automation diyaloğu burada çıkabilir.
    public func panelWillAppear(on edge: ScreenEdge) {
        hostEdge = edge
        focusToken &+= 1
        coordinator.panelDidAppear()
    }

    /// Panel kapanıyor: hafif yoklamaya dönülür.
    public func panelWillDisappear() {
        coordinator.panelDidDisappear()
    }

    // MARK: Türetilmiş durum

    /// Çalışan ama izni reddedilmiş ilk oynatıcı; panel "izin ver" satırı gösterir.
    public var deniedPlayer: MediaPlayerID? {
        coordinator.runningPlayers.first { coordinator.authorization[$0] == .denied }
    }

    /// Şu an bir parça çalıyor mu?
    public var isPlaying: Bool {
        coordinator.snapshot?.isPlaying ?? false
    }

    /// Kurulu oynatıcılar — boş durumdaki "aç" düğmeleri için.
    public var installedPlayers: [MediaPlayerID] {
        MediaPlayerID.allCases.filter(\.isInstalled)
    }

    /// Oynatıcılar şu an yoklanıyor mu? Koordinatör panel açıkken saniyede bir
    /// yokluyor; boş durumun "izliyor" iddiası yalnız buna dayanır.
    public var isWatching: Bool { coordinator.isPanelVisible }

    // MARK: Focus preset

    /// "Bu projede" satırındaki ▶: parçayı ilgili oynatıcıda çalar.
    public func playProjectPreset() {
        guard let preset = projectPreset else { return }
        coordinator.play(trackID: preset.trackID, on: preset.playerID)
    }

    /// Aktif proje için preset'i döndürür (testler ve görünüm).
    public func storedPreset(forProjectID projectID: String) -> FocusPreset? {
        presets.preset(for: projectID)
    }

    private func snapshotDidChange(_ snapshot: NowPlayingSnapshot?) {
        if let snapshot, snapshot.isPlaying, let project = context.project {
            presets.remember(FocusPreset(snapshot), for: project.id)
        }
        recomputeProjectPreset()
    }

    /// Preset satırı yalnız kayıtlı parça şu an çalandan **farklıysa** görünür;
    /// aynı parça zaten çalıyorsa satır gürültüdür.
    private func recomputeProjectPreset() {
        guard let project = context.project, let stored = presets.preset(for: project.id) else {
            projectPreset = nil
            return
        }
        if let current = coordinator.snapshot,
           current.playerID == stored.playerID,
           current.trackID == stored.trackID {
            projectPreset = nil
        } else {
            projectPreset = stored
        }
    }
}
