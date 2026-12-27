import SwiftUI

/// Bir modülün kararlı kimliği. Yapılandırmada ve kısayollarda bu değer saklanır,
/// dolayısıyla asla değiştirilmez.
nonisolated public struct ModuleID: Hashable, Codable, Sendable, RawRepresentable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }

    public static let agentHUD = ModuleID("agent-hud")
    public static let notes = ModuleID("notes")
    public static let nowPlaying = ModuleID("now-playing")
    public static let shelf = ModuleID("shelf")
    public static let session = ModuleID("session")
    public static let radar = ModuleID("radar")
    public static let clipboard = ModuleID("clipboard")
    public static let calendar = ModuleID("calendar")
}

/// Bir modüle dışarıdan gelen komut: kısayol, komut paleti veya başka bir modül.
nonisolated public enum ModuleIntent: Equatable, Sendable {
    /// Modülün ana eylemi — panel açıldığında odaklanılacak şey.
    case primary
    /// Serbest metin girdisi (komut paletinden).
    case text(String)
    /// Sağlayıcı verisini yeniden çek.
    case refresh
    /// Modüle özel, ada göre çözümlenen eylem.
    case named(String)
}

/// Edgelark'ın ekosistem sözleşmesi. Her kenar paneli bunu uygular.
///
/// Shell yalnız bu protokolü bilir: modülün ne yaptığını değil, nereye yakıştığını,
/// kapalıyken ne gösterdiğini ve bağlam değişince haberdar edilmesi gerektiğini bilir.
/// Üçüncü parti eklenti sistemi ileride bu protokolün üzerine kurulacak.
@MainActor
public protocol WorkspaceModule: AnyObject, Observable {
    /// Kararlı kimlik.
    static var id: ModuleID { get }

    /// Kullanıcıya gösterilen ad.
    var title: String { get }

    /// Peek şeridinde ve ayarlarda kullanılan SF Symbol adı.
    var symbolName: String { get }

    /// Modülün doğal olarak yakıştığı zone'lar — ilk kurulumda buradan yerleştirilir.
    /// Kullanıcı her zaman başka bir zone'a taşıyabilir.
    var preferredZones: [Zone] { get }

    /// Panel açıkken talep edilen boyut. `hugsContent` true ise bu bir ÜST SINIRDIR:
    /// panel içeriği kadar yer kaplar, içerik sığmazsa bu boyuta kadar büyür.
    var intrinsicSize: PanelSize { get }

    /// Panel içeriğini sarar mı (varsayılan) yoksa `intrinsicSize`'ı tam doldurur mu?
    /// Sabit yükseklik isteyen editör benzeri modüller (Notlar) `false` döner.
    var hugsContent: Bool { get }

    /// Kapalıyken kenarda görünen ince ipucu. Tek satır, sembol + en fazla birkaç
    /// karakter. Hiçbir zaman etkileşimli değildir.
    @ViewBuilder var peekView: AnyView { get }

    /// Panel açıkken görünen tam arayüz.
    @ViewBuilder var expandedView: AnyView { get }

    /// Kullanıcı başka bir projeye geçti. Modül kendi içeriğini yeniden kapsamlandırır.
    func contextDidChange(_ context: WorkContext)

    /// Dışarıdan komut geldi.
    func handle(_ intent: ModuleIntent) async

    /// Panel görünür olmak üzere (`.expanded` veya `.pinned`'a geçiş). Modül odak
    /// ister, diskten tazeler, veri çeker. `edge` panelin yaslandığı kenar.
    func panelWillAppear(on edge: ScreenEdge)

    /// Panel gizlenmek üzere. Modül bekleyen kayıtları yazar, zamanlayıcıları durdurur.
    func panelWillDisappear()
}

public extension WorkspaceModule {
    var intrinsicSize: PanelSize { .regular }
    var hugsContent: Bool { true }
    func handle(_ intent: ModuleIntent) async {}
    func panelWillAppear(on edge: ScreenEdge) {}
    func panelWillDisappear() {}
}
