import CoreGraphics
import Foundation

/// Ekranın hangi kenarına yaslandığımız.
nonisolated public enum ScreenEdge: String, CaseIterable, Codable, Sendable {
    case top, bottom, leading, trailing

    /// Bu kenar boyunca paneller yatay mı dizilir?
    public var isHorizontal: Bool { self == .top || self == .bottom }
}

/// Bir kenar üzerindeki konum. Kenar Sistemi 8 zone'dan oluşur:
/// 4 kenar ortası + 4 köşe.
nonisolated public enum ZoneAnchor: String, CaseIterable, Codable, Sendable {
    /// Kenarın ortası.
    case center
    /// Kenarın başlangıç köşesi (üst/alt için sol, yan kenarlar için üst).
    case start
    /// Kenarın bitiş köşesi.
    case end
}

/// Ekran çevresindeki tetikleme bölgesi. Her zone en fazla bir modül barındırır.
nonisolated public struct Zone: Hashable, Codable, Sendable, Identifiable {
    public let edge: ScreenEdge
    public let anchor: ZoneAnchor

    public init(_ edge: ScreenEdge, _ anchor: ZoneAnchor) {
        self.edge = edge
        self.anchor = anchor
    }

    public var id: String { "\(edge.rawValue).\(anchor.rawValue)" }

    /// Kenar Sistemi'nin varsayılan 8 zone'u: 4 kenar ortası + 4 köşe.
    /// Köşeler üst ve alt kenarların uçlarıyla temsil edilir.
    public static let all: [Zone] = [
        Zone(.top, .center), Zone(.top, .start), Zone(.top, .end),
        Zone(.bottom, .center), Zone(.bottom, .start), Zone(.bottom, .end),
        Zone(.leading, .center), Zone(.trailing, .center),
    ]
}

/// Bir panelin açıkken talep ettiği boyut. Shell bunu ekrana sığacak şekilde kırpar.
nonisolated public struct PanelSize: Hashable, Sendable {
    public var width: CGFloat
    public var height: CGFloat

    public init(width: CGFloat, height: CGFloat) {
        self.width = width
        self.height = height
    }

    public static let compact = PanelSize(width: 320, height: 180)
    public static let regular = PanelSize(width: 380, height: 420)
    public static let tall = PanelSize(width: 360, height: 560)
}

/// Panelin görünürlük aşaması. Shell yönetir, modüller yalnız okur.
nonisolated public enum PanelPhase: Equatable, Sendable {
    /// Tamamen gizli.
    case hidden
    /// İmleç zone'a değdi; ince ipucu şeridi görünür.
    case peek
    /// Tam açık.
    case expanded
    /// Tam açık ve imleç çıkınca kapanmayacak şekilde pinlenmiş.
    case pinned

    /// Panel içeriği görünür ve etkileşimli mi (`.expanded` veya `.pinned`).
    public var isOpen: Bool { self == .expanded || self == .pinned }
}
