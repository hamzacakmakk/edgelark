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
        case (.top, .start): String(localized: "Sol üst köşe")
        case (.top, .center): String(localized: "Üst kenar")
        case (.top, .end): String(localized: "Sağ üst köşe")
        case (.bottom, .start): String(localized: "Sol alt köşe")
        case (.bottom, .center): String(localized: "Alt kenar")
        case (.bottom, .end): String(localized: "Sağ alt köşe")
        case (.leading, .center): String(localized: "Sol kenar")
        case (.trailing, .center): String(localized: "Sağ kenar")
        case (.leading, .start): String(localized: "Sol kenar, üst")
        case (.leading, .end): String(localized: "Sol kenar, alt")
        case (.trailing, .start): String(localized: "Sağ kenar, üst")
        case (.trailing, .end): String(localized: "Sağ kenar, alt")
        }
    }
}

// MARK: - Harita

/// Ekranı temsil eden dikdörtgen ve kenarlarındaki 8 slot.
///
/// System Settings › Masaüstü ve Dock › Sıcak Köşeler'in dili: köşelerde ve kenar
/// ortalarında sistem düğmeleri. Slota tıklamak gerçek bir `NSMenu` açar; slotlar
/// birbirine sürüklenerek yer değiştirir (dolu hedefle takas). VoiceOver'da harita
/// 8 öğedir: her slot kenar adı (etiket) + modül adı (değer) olarak okunur.
public struct ZoneMapView: View {
    /// Haritanın boyu.
    public enum Style {
        /// Kenarlar sekmesi: simge + ad.
        case full
        /// Onboarding: yalnız simge.
        case compact
    }

    private let model: SettingsModel
    private let style: Style

    public init(model: SettingsModel, style: Style = .full) {
        self.model = model
        self.style = style
    }

    private var screenSize: CGSize {
        switch style {
        case .full: CGSize(width: Metrics.grid * 42, height: Metrics.grid * 26)
        case .compact: CGSize(width: Metrics.grid * 32, height: Metrics.grid * 20)
        }
    }

    private var slotWidth: CGFloat {
        switch style {
        case .full: Metrics.grid * 13
        case .compact: Metrics.grid * 4
        }
    }

    /// Düğme yüksekliği için pay; slotlar ekranın kenarına yarı yarıya biner.
    private var slotHeight: CGFloat { Metrics.rowHeight }

    public var body: some View {
        RoundedRectangle(cornerRadius: Metrics.cornerInner, style: .continuous)
            .fill(.quaternary)
            .strokeBorder(.separator, lineWidth: 1)
            .frame(width: screenSize.width, height: screenSize.height)
            .accessibilityHidden(true)
            .overlay(alignment: .topLeading) { slot(Zone(.top, .start)).offset(x: -slotWidth / 2, y: -slotHeight / 2) }
            .overlay(alignment: .top) { slot(Zone(.top, .center)).offset(y: -slotHeight / 2) }
            .overlay(alignment: .topTrailing) { slot(Zone(.top, .end)).offset(x: slotWidth / 2, y: -slotHeight / 2) }
            .overlay(alignment: .leading) { slot(Zone(.leading, .center)).offset(x: -slotWidth / 2) }
            .overlay(alignment: .trailing) { slot(Zone(.trailing, .center)).offset(x: slotWidth / 2) }
            .overlay(alignment: .bottomLeading) { slot(Zone(.bottom, .start)).offset(x: -slotWidth / 2, y: slotHeight / 2) }
            .overlay(alignment: .bottom) { slot(Zone(.bottom, .center)).offset(y: slotHeight / 2) }
            .overlay(alignment: .bottomTrailing) { slot(Zone(.bottom, .end)).offset(x: slotWidth / 2, y: slotHeight / 2) }
            .padding(.horizontal, slotWidth / 2)
            .padding(.vertical, slotHeight / 2)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(String(localized: "Kenar haritası"))
    }

    private func slot(_ zone: Zone) -> some View {
        ZoneSlotView(model: model, zone: zone, style: style, width: slotWidth)
    }
}

// MARK: - Slot

/// Tek bir zone'un düğmesi: tıkla → menü, sürükle → taşı, bırak → takas.
private struct ZoneSlotView: View {
    let model: SettingsModel
    let zone: Zone
    let style: ZoneMapView.Style
    let width: CGFloat

    @State private var anchor = MenuAnchor()
    @State private var menu = ZoneSlotMenu()
    @State private var isTargeted = false

    private var descriptor: ModuleDescriptor? { model.descriptor(in: zone) }

    var body: some View {
        let descriptor = descriptor
        Button {
            menu.present(
                from: anchor.view,
                modules: model.modules,
                current: descriptor?.id
            ) { chosen in
                model.assign(chosen, to: zone)
            }
        } label: {
            label(for: descriptor)
                .frame(width: width)
        }
        .buttonStyle(.bordered)
        .controlSize(style == .compact ? .small : .regular)
        .background(MenuAnchorView(anchor: anchor))
        .overlay {
            if isTargeted {
                RoundedRectangle(cornerRadius: Metrics.grid / 2 + 1, style: .continuous)
                    .strokeBorder(.tint, lineWidth: 2)
            }
        }
        .help(descriptor?.title ?? String(localized: "Boş"))
        .accessibilityLabel(zone.localizedTitle)
        .accessibilityValue(descriptor?.title ?? String(localized: "Boş"))
        .accessibilityHint(String(localized: "Modül seçmek için etkinleştirin; taşımak için başka bir slota sürükleyin."))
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
        let title = descriptor?.title ?? String(localized: "Boş")
        let symbol = descriptor?.symbolName ?? "plus"
        switch style {
        case .full:
            Label(title, systemImage: symbol)
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
                .foregroundStyle(descriptor == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
        case .compact:
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
                .foregroundStyle(descriptor == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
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
        let empty = NSMenuItem(title: String(localized: "Boş"), action: #selector(choose(_:)), keyEquivalent: "")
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
#Preview("Kenar haritası") {
    VStack(spacing: Metrics.gutter * 2) {
        ZoneMapView(model: .preview, style: .full)
        ZoneMapView(model: .preview, style: .compact)
    }
    .padding(Metrics.gutter * 2)
}
#endif
