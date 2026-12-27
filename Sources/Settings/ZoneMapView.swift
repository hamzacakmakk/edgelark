import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Sürükle-bırak

/// `ModuleID` düz metin olarak taşınır (`"notes"` gibi). Kenar haritası bırakılan
/// metni bilinen modül listesine karşı doğrular; rastgele metin kabul edilmez.
nonisolated extension ModuleID: Transferable {
    public static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: \.rawValue, importing: ModuleID.init(_:))
    }
}

// MARK: - Zone adları

public extension Zone {
    /// Kullanıcıya gösterilen ad: "Sol kenar", "Sağ üst köşe" gibi.
    var localizedTitle: String {
        switch (edge, anchor) {
        case (.top, .start): String(localized: "Top left corner")
        case (.top, .center): String(localized: "Top edge")
        case (.top, .end): String(localized: "Top right corner")
        case (.bottom, .start): String(localized: "Bottom left corner")
        case (.bottom, .center): String(localized: "Bottom edge")
        case (.bottom, .end): String(localized: "Bottom right corner")
        case (.leading, .center): String(localized: "Left edge")
        case (.trailing, .center): String(localized: "Right edge")
        case (.leading, .start): String(localized: "Left edge, top")
        case (.leading, .end): String(localized: "Left edge, bottom")
        case (.trailing, .start): String(localized: "Right edge, top")
        case (.trailing, .end): String(localized: "Right edge, bottom")
        }
    }
}

// MARK: - Harita

/// Ekranı temsil eden yuvarlak dikdörtgen ve kenarlarının içindeki 8 slot.
///
/// System Settings › Masaüstü ve Dock › Sıcak Köşeler'in dili: ekran mock'u
/// `quaternary` dolgu + ince kenar, slotlar kenara yaslanmış yuvarlak kareler.
/// Dolu slot accent zeminde modül sembolü, boş slot kesikli çerçeve. Notch'lu
/// ekranda üst-orta slot notch'un altında durur. Slota tıklamak gerçek bir
/// `NSMenu` açar; slotlar birbirine sürüklenerek yer değiştirir (dolu hedefle
/// takas). VoiceOver'da harita 8 öğedir: her slot kenar adı (etiket) + modül adı
/// (değer) olarak okunur.
public struct ZoneMapView: View {
    /// Haritanın boyu.
    public enum Style {
        /// Kenarlar sekmesi: 288×176 ekran, 36 pt slot.
        case full
        /// Onboarding: 256×160 ekran, 32 pt slot.
        case compact
    }

    private let model: SettingsModel
    private let style: Style

    /// Ekranda notch var mı? `NSScreen.main` üzerinden okunur; harita gerçek
    /// donanımı yansıtır.
    private let hasNotch: Bool

    public init(model: SettingsModel, style: Style = .full) {
        self.init(model: model, style: style, hasNotch: (NSScreen.main?.safeAreaInsets.top ?? 0) > 0)
    }

    /// Notch'u dışarıdan sabitleyen başlatıcı — önizleme ve görsel testler için.
    init(model: SettingsModel, style: Style, hasNotch: Bool) {
        self.model = model
        self.style = style
        self.hasNotch = hasNotch
    }

    private var screenSize: CGSize {
        switch style {
        case .full: CGSize(width: 288, height: 176)
        case .compact: CGSize(width: 256, height: 160)
        }
    }

    private var slotSize: CGFloat {
        switch style {
        case .full: 36
        case .compact: 32
        }
    }

    /// Slotların ekran kenarına uzaklığı.
    private var inset: CGFloat { Metrics.grid }

    private var notchSize: CGSize {
        CGSize(width: (screenSize.width * 0.22).rounded(), height: style == .full ? 10 : 8)
    }

    public var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(.quaternary)
            .strokeBorder(.separator, lineWidth: 1)
            .frame(width: screenSize.width, height: screenSize.height)
            .overlay(alignment: .top) {
                if hasNotch {
                    UnevenRoundedRectangle(
                        bottomLeadingRadius: notchSize.height / 2,
                        bottomTrailingRadius: notchSize.height / 2,
                        style: .continuous
                    )
                    .fill(.black)
                    .frame(width: notchSize.width, height: notchSize.height)
                }
            }
            .accessibilityHidden(true)
            .overlay(alignment: .topLeading) { slot(Zone(.top, .start)) }
            .overlay(alignment: .top) { slot(Zone(.top, .center)).padding(.top, hasNotch ? notchSize.height : 0) }
            .overlay(alignment: .topTrailing) { slot(Zone(.top, .end)) }
            .overlay(alignment: .leading) { slot(Zone(.leading, .center)) }
            .overlay(alignment: .trailing) { slot(Zone(.trailing, .center)) }
            .overlay(alignment: .bottomLeading) { slot(Zone(.bottom, .start)) }
            .overlay(alignment: .bottom) { slot(Zone(.bottom, .center)) }
            .overlay(alignment: .bottomTrailing) { slot(Zone(.bottom, .end)) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(String(localized: "Edge map"))
    }

    private func slot(_ zone: Zone) -> some View {
        ZoneSlotView(model: model, zone: zone, size: slotSize)
            .padding(inset)
    }
}

// MARK: - Slot

/// Tek bir zone'un düğmesi: tıkla → menü, sürükle → taşı, bırak → takas.
private struct ZoneSlotView: View {
    let model: SettingsModel
    let zone: Zone
    let size: CGFloat

    @State private var anchor = MenuAnchor()
    @State private var menu = ZoneSlotMenu()
    @State private var isTargeted = false

    private var descriptor: ModuleDescriptor? { model.descriptor(in: zone) }
    /// Dock bu kenardaysa slot kullanılamaz; harita bunu "Dock" olarak gösterir.
    private var isDock: Bool { ScreenTopology.isDockZone(zone) }

    /// Slot köşesi: ekranın 12 pt köşesinin içinde, sidebar simgeleriyle aynı dil.
    private let cornerRadius: CGFloat = 8

    var body: some View {
        if isDock {
            dockSlot
        } else {
            interactiveSlot
        }
    }

    /// Dock'un yeri: seçilemez, sürüklenemez; simgesi söyler.
    private var dockSlot: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(.quaternary)
            .overlay {
                Image(systemName: "dock.rectangle")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .frame(width: size, height: size)
            .help(String(localized: "The Dock is here; this edge isn't used"))
            .accessibilityLabel(zone.localizedTitle)
            .accessibilityValue(String(localized: "Dock"))
    }

    private var interactiveSlot: some View {
        let descriptor = descriptor
        return Button {
            menu.present(
                from: anchor.view,
                modules: model.modules,
                current: descriptor?.id
            ) { chosen in
                model.assign(chosen, to: zone)
            }
        } label: {
            label(for: descriptor)
                .frame(width: size, height: size)
                .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .background(MenuAnchorView(anchor: anchor))
        .overlay {
            if isTargeted {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(.tint, lineWidth: 2)
            }
        }
        .help(descriptor?.title ?? String(localized: "Empty"))
        .accessibilityLabel(zone.localizedTitle)
        .accessibilityValue(descriptor?.title ?? String(localized: "Empty"))
        .accessibilityHint(String(localized: "Activate to choose a module; drag to another slot to move it."))
        .modifier(DraggableIfPresent(id: descriptor?.id, title: descriptor?.title ?? ""))
        .dropDestination(for: ModuleID.self) { items, _ in
            guard let id = items.first else { return false }
            return model.move(id, to: zone)
        } isTargeted: { targeted in
            isTargeted = targeted
        }
    }

    @ViewBuilder
    private func label(for descriptor: ModuleDescriptor?) -> some View {
        if let descriptor {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(.tint)
                .overlay {
                    Image(systemName: descriptor.symbolName)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.white)
                }
        } else {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(.tertiary, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .overlay {
                    Image(systemName: "plus")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.tertiary)
                }
        }
    }
}

/// Boş slot sürüklenemez; dolu slot modül kimliğini taşır.
private struct DraggableIfPresent: ViewModifier {
    let id: ModuleID?
    let title: String

    func body(content: Content) -> some View {
        if let id {
            content.draggable(id) {
                Label(title, systemImage: "arrow.up.and.down.and.arrow.left.and.right")
                    .padding(Metrics.grid)
            }
        } else {
            content
        }
    }
}

// MARK: - Gerçek menü

/// Menünün altına konumlanacağı görünmez AppKit çapası. Tıklamaları yutmaz.
@MainActor
private final class MenuAnchor {
    weak var view: NSView?

    // Açık deinit: bkz. `SettingsModel.deinit` notu. Sekme değişince SwiftUI bu
    // nesneyi görev bağlamı dışında bırakır.
    deinit {}
}

private struct MenuAnchorView: NSViewRepresentable {
    let anchor: MenuAnchor

    func makeNSView(context: Context) -> PassthroughView {
        let view = PassthroughView()
        anchor.view = view
        return view
    }

    func updateNSView(_ nsView: PassthroughView, context: Context) {
        anchor.view = nsView
    }

    final class PassthroughView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// Slot menüsünü `NSMenu` olarak açar. SwiftUI `Menu` mouse-down'da açıldığı için
/// sürüklemeyle çakışır; gerçek menü mouse-up'ta açılır ve sürükleme serbest kalır.
@MainActor
private final class ZoneSlotMenu: NSObject {
    private var onSelect: ((ModuleID?) -> Void)?

    // Açık deinit: bkz. `SettingsModel.deinit` notu.
    deinit {}

    func present(
        from anchor: NSView?,
        modules: [ModuleDescriptor],
        current: ModuleID?,
        onSelect: @escaping (ModuleID?) -> Void
    ) {
        self.onSelect = onSelect
        let menu = NSMenu()
        for module in modules {
            let item = NSMenuItem(title: module.title, action: #selector(choose(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = module.id.rawValue
            item.image = NSImage(systemSymbolName: module.symbolName, accessibilityDescription: nil)
            item.state = module.id == current ? .on : .off
            menu.addItem(item)
        }
        if !modules.isEmpty {
            menu.addItem(.separator())
        }
        let empty = NSMenuItem(title: String(localized: "Empty"), action: #selector(choose(_:)), keyEquivalent: "")
        empty.target = self
        empty.state = current == nil ? .on : .off
        menu.addItem(empty)

        if let anchor {
            // AppKit koordinatları: (0, 0) görünümün sol altı → menü düğmenin altına açılır.
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -Metrics.grid / 2), in: anchor)
        } else {
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
    }

    @objc private func choose(_ sender: NSMenuItem) {
        let id = (sender.representedObject as? String).map(ModuleID.init(_:))
        onSelect?(id)
    }
}

// MARK: - Önizleme

#if DEBUG
#Preview("Edge map") {
    VStack(spacing: Metrics.gutter * 2) {
        ZoneMapView(model: .preview, style: .full, hasNotch: true)
        ZoneMapView(model: .preview, style: .compact, hasNotch: false)
    }
    .padding(Metrics.gutter * 2)
}
#endif
