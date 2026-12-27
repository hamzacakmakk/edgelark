import AppKit
import Foundation

/// Kenar Sistemi'nin geometri sabitleri. Tetikleme şeritlerinin kalınlığı ve
/// zone'ların kenar boyunca uzunluğu buradan ayarlanır.
public struct TopologyMetrics: Equatable, Sendable {
    /// Tetikleme şeridinin kenara dik kalınlığı (pt). İmleç ekran kenarında
    /// durduğu için ince bir bant yeterlidir ve yanlış tetiklenmeyi azaltır.
    public var triggerThickness: CGFloat
    /// Köşe zone'larının kenar boyunca uzunluğu (pt).
    public var cornerLength: CGFloat
    /// Kenar ortası zone'larının kenar boyunca uzunluğu (pt).
    public var centerLength: CGFloat
    /// Köşe ve orta zone'lar arasında bırakılan boşluk (pt).
    public var zoneGap: CGFloat
    /// Panelin ekran kenarlarına bırakacağı pay (pt).
    public var panelMargin: CGFloat

    public init(
        triggerThickness: CGFloat = 6,
        cornerLength: CGFloat = 160,
        centerLength: CGFloat = 260,
        zoneGap: CGFloat = 24,
        panelMargin: CGFloat = 16
    ) {
        self.triggerThickness = triggerThickness
        self.cornerLength = cornerLength
        self.centerLength = centerLength
        self.zoneGap = zoneGap
        self.panelMargin = panelMargin
    }

    public static let `default` = TopologyMetrics()
}

/// Tek bir zone'un ekran koordinatlarındaki tetikleme dikdörtgeni.
public struct ZoneLayout: Equatable, Sendable, Identifiable {
    public let zone: Zone
    /// İmlecin bu zone'u tetiklemesi için içine girmesi gereken dikdörtgen.
    public let triggerRect: CGRect

    public var id: String { zone.id }

    public init(zone: Zone, triggerRect: CGRect) {
        self.zone = zone
        self.triggerRect = triggerRect
    }
}

/// Bir ekranın tüm zone geometrisi. `ScreenTopology` üretir; ekran yapılandırması
/// değişene kadar sabit kalır, dolayısıyla hit-test ayırma yapmadan çalışır.
public struct ScreenLayout: Equatable, Sendable, Identifiable {
    /// `CGDirectDisplayID` — ekran yapılandırması değişse de aynı fiziksel ekranı işaret eder.
    public let id: CGDirectDisplayID
    /// Ekranın tam çerçevesi (AppKit global koordinatları, y yukarı).
    public let frame: CGRect
    /// Menü çubuğu ve Dock düşülmüş çerçeve.
    public let visibleFrame: CGRect
    /// Üst kenarda menü çubuğu + notch için bırakılan pay.
    public let topInset: CGFloat
    /// Donanım notch'unun ekran koordinatlarındaki dikdörtgeni; yoksa `nil`.
    public let notchRect: CGRect?
    /// Hiçbir zone'a değmeyen iç bölge. İmleç buradaysa hit-test'ten erken çıkılır.
    public let interiorRect: CGRect
    /// Bu ekranda geçerli zone'lar. Notch nedeniyle tamamen yutulan zone burada yer almaz.
    public let zones: [ZoneLayout]

    public init(
        id: CGDirectDisplayID,
        frame: CGRect,
        visibleFrame: CGRect,
        topInset: CGFloat,
        notchRect: CGRect?,
        interiorRect: CGRect,
        zones: [ZoneLayout]
    ) {
        self.id = id
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.topInset = topInset
        self.notchRect = notchRect
        self.interiorRect = interiorRect
        self.zones = zones
    }

    /// Verilen noktadaki zone; hiçbirine değmiyorsa `nil`. En fazla 8 dikdörtgen
    /// karşılaştırması yapar ve iç bölgede anında çıkar.
    public func zone(at point: CGPoint) -> Zone? {
        if interiorRect.contains(point) { return nil }
        for layout in zones where layout.triggerRect.contains(point) {
            return layout.zone
        }
        // Ekranın en üst piksel sırası — bkz. `containsInclusive`. Ayrı ve ikinci
        // geçiş: kesin eşleşme varsa o kazansın, komşu şeritler karışmasın.
        for layout in zones where layout.triggerRect.containsInclusive(point) {
            return layout.zone
        }
        return nil
    }

    /// Bir zone'un tetikleme dikdörtgeni.
    public func triggerRect(for zone: Zone) -> CGRect? {
        zones.first { $0.zone == zone }?.triggerRect
    }
}

/// İmlecin hangi ekranda hangi zone'a değdiği.
public struct ZoneHit: Equatable, Sendable {
    public let zone: Zone
    public let screen: ScreenLayout

    public init(zone: Zone, screen: ScreenLayout) {
        self.zone = zone
        self.screen = screen
    }
}

/// Ekran geometrisi motoru.
///
/// Her `NSScreen` için 8 zone'un tetikleme dikdörtgenlerini önceden hesaplar; böylece
/// `mouseMoved` başına düşen iş yalnız bir dikdörtgen taramasıdır. Menü çubuğu ve
/// donanım notch bölgesi üst kenarın tetikleme alanından çıkarılır. Ekran
/// yapılandırması değişince (`NSApplication.didChangeScreenParametersNotification`)
/// tüm yerleşim yeniden kurulur.
@MainActor
public final class ScreenTopology {
    /// Uygulama genelinde paylaşılan örnek.
    public static let shared = ScreenTopology()

    /// Geometri sabitleri. Değiştirildiğinde yerleşim yeniden hesaplanır.
    public var metrics: TopologyMetrics {
        didSet { if metrics != oldValue { rebuild() } }
    }

    /// Ekran başına hesaplanmış yerleşimler.
    public private(set) var layouts: [ScreenLayout] = []

    /// Ekran yapılandırması değişip yerleşim yeniden kurulduğunda çağrılır.
    public var onChange: (() -> Void)?
    private var dockObserver: (any NSObjectProtocol)?

    /// Dock'un yaslandığı kenar. O kenarın orta zone'u kullanılmaz: imleci oraya
    /// itmek Dock'u çağırır, Edgelark araya girmez. Dock köşelere kadar uzanmaz;
    /// köşe zone'ları kalır.
    public private(set) var dockEdge: ScreenEdge = ScreenTopology.readDockEdge()

    /// `com.apple.dock` tercihlerinden Dock konumu (`orientation`: bottom/left/right).
    public static func readDockEdge() -> ScreenEdge {
        let orientation = UserDefaults(suiteName: "com.apple.dock")?.string(forKey: "orientation") ?? "bottom"
        switch orientation {
        case "left": return .leading
        case "right": return .trailing
        default: return .bottom
        }
    }

    /// Bir zone Dock'un yerinde mi (yerleşim haritası bunu "Dock" olarak gösterir).
    public static func isDockZone(_ zone: Zone, dockEdge: ScreenEdge = readDockEdge()) -> Bool {
        zone.anchor == .center && zone.edge == dockEdge && dockEdge != .top
    }

    private var observer: (any NSObjectProtocol)?

    public init(metrics: TopologyMetrics = .default) {
        self.metrics = metrics
        rebuild()
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.rebuild()
                self.onChange?()
            }
        }
        // Dock konumu değişince (Sistem Ayarları › Masaüstü ve Dock) zone'lar yeniden kurulur.
        dockObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.dock.prefchanged"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { [weak self] in
                guard let self else { return }
                self.rebuild()
                self.onChange?()
            }
        }
    }

    deinit {
        MainActor.assumeIsolated {
            if let observer {
                NotificationCenter.default.removeObserver(observer)
            }
        }
    }

    /// Noktanın bulunduğu ekranın yerleşimi.
    ///
    /// Önce kesin eşleşme aranır — çoklu monitörde bitişik iki ekranın paylaştığı
    /// kenarda doğru ekran seçilsin. Bulunamazsa kapalı aralıkla bakılır:
    /// imleç ekranın en üstüne dayandığında hiçbir ekran `contains` ile tutmaz.
    public func layout(containing point: CGPoint) -> ScreenLayout? {
        layouts.first { $0.frame.contains(point) }
            ?? layouts.first { $0.frame.containsInclusive(point) }
    }

    /// Ekran kimliğine göre yerleşim.
    public func layout(id: CGDirectDisplayID) -> ScreenLayout? {
        layouts.first { $0.id == id }
    }

    /// İmlecin bulunduğu ekrandaki yerleşim; çözümlenemezse ilk ekran.
    public var activeLayout: ScreenLayout? {
        layout(containing: NSEvent.mouseLocation) ?? layouts.first
    }

    /// İmleç konumundan zone çözümlemesi. Zone'lar yalnız imlecin bulunduğu ekranda
    /// aktiftir — çoklu monitörde kenarlar imleci takip eder.
    public func hitTest(_ point: CGPoint) -> ZoneHit? {
        guard let screen = layout(containing: point) else { return nil }
        guard let zone = screen.zone(at: point) else { return nil }
        return ZoneHit(zone: zone, screen: screen)
    }

    /// Modülün talep ettiği boyutu ekrana sığacak şekilde kırpar.
    public func clampedSize(_ size: PanelSize, on screen: ScreenLayout) -> CGSize {
        let area = screen.visibleFrame
        let maxWidth = max(160, area.width - metrics.panelMargin * 2)
        let maxHeight = max(120, area.height - metrics.panelMargin * 2)
        return CGSize(
            width: min(size.width, maxWidth),
            height: min(size.height, maxHeight)
        )
    }

    /// Panelin ekrandaki nihai (açık hâldeki) çerçevesi. Panel kenara yaslanır ve
    /// ekrandan taşmayacak şekilde kırpılır.
    public func panelFrame(for zone: Zone, on screen: ScreenLayout, size: PanelSize) -> CGRect {
        let clamped = clampedSize(size, on: screen)
        let area = screen.visibleFrame
        let margin = metrics.panelMargin
        var origin = CGPoint.zero

        switch zone.edge {
        case .top:
            origin.y = area.maxY - clamped.height
            origin.x = horizontalOrigin(anchor: zone.anchor, width: clamped.width, area: area, margin: margin)
        case .bottom:
            origin.y = area.minY
            origin.x = horizontalOrigin(anchor: zone.anchor, width: clamped.width, area: area, margin: margin)
        case .leading:
            origin.x = area.minX
            origin.y = verticalOrigin(anchor: zone.anchor, height: clamped.height, area: area, margin: margin)
        case .trailing:
            origin.x = area.maxX - clamped.width
            origin.y = verticalOrigin(anchor: zone.anchor, height: clamped.height, area: area, margin: margin)
        }

        return CGRect(origin: origin, size: clamped)
    }

    /// Tüm ekranlar için zone dikdörtgenlerini yeniden hesaplar.
    public func rebuild() {
        dockEdge = Self.readDockEdge()
        layouts = NSScreen.screens.map { Self.makeLayout(for: $0, metrics: metrics, dockEdge: dockEdge) }
        let count = layouts.count
        EdgelarkLog.shell.debug("Screen topology built: \(count, privacy: .public) screens")
    }

    // MARK: - Panel yerleşimi

    private func horizontalOrigin(
        anchor: ZoneAnchor,
        width: CGFloat,
        area: CGRect,
        margin: CGFloat
    ) -> CGFloat {
        switch anchor {
        case .start: area.minX + margin
        case .end: area.maxX - width - margin
        case .center: area.midX - width / 2
        }
    }

    private func verticalOrigin(
        anchor: ZoneAnchor,
        height: CGFloat,
        area: CGRect,
        margin: CGFloat
    ) -> CGFloat {
        // AppKit'te y yukarı doğru büyür: `.start` kenarın üst ucu demektir.
        switch anchor {
        case .start: area.maxY - height - margin
        case .end: area.minY + margin
        case .center: area.midY - height / 2
        }
    }

    // MARK: - Ekran başına geometri

    private static func makeLayout(for screen: NSScreen, metrics: TopologyMetrics, dockEdge: ScreenEdge) -> ScreenLayout {
        let frame = screen.frame
        let visible = screen.visibleFrame

        // Menü çubuğu payı: notch'lu ekranlarda `safeAreaInsets.top`, diğerlerinde
        // frame ile visibleFrame farkı doğru sonucu verir.
        let menuBarHeight = max(0, frame.maxY - visible.maxY)
        let topInset = max(menuBarHeight, screen.safeAreaInsets.top)
        let notch = notchRect(for: screen, topInset: topInset)

        let thickness = metrics.triggerThickness
        var zones: [ZoneLayout] = []

        // Üst kenar. İmleç ekranın en üstüne itildiğinde menü çubuğunun içine düşer;
        // menü çubuğunun altındaki ince şeride "kenara itme" jestiyle ulaşılamaz.
        // Bu yüzden tetikleme bandı ekranın EN ÜST piksel sırasıdır (menü çubuğunun
        // içinde). Notch'lu ekranlarda orta zone'un tetikleyicisi notch'un kendisidir —
        // Codenotch/NotchNook dili: imleci notch'a it, panel notch'un altından çıkar.
        let topBandY = frame.maxY - thickness
        for anchor in [ZoneAnchor.start, .center, .end] {
            if anchor == .center, let notch {
                // Notch'un kendisi + iki yanındaki menü çubuğu boşluğu, tam yükseklik.
                // "Üst orta" notch'tan geniştir; kullanıcı 20 pt sağa itince de gelsin.
                let span = alongEdgeSpan(anchor: .center, start: frame.minX, end: frame.maxX, metrics: metrics)
                let band = CGRect(x: span.origin, y: frame.maxY - topInset, width: span.length, height: topInset)
                zones.append(ZoneLayout(zone: Zone(.top, .center), triggerRect: band.union(notch)))
                continue
            }
            let span = alongEdgeSpan(anchor: anchor, start: frame.minX, end: frame.maxX, metrics: metrics)
            let rect = CGRect(x: span.origin, y: topBandY, width: span.length, height: thickness)
            guard let trimmed = rect.subtractingHorizontally(notch) else { continue }
            zones.append(ZoneLayout(zone: Zone(.top, anchor), triggerRect: trimmed))
        }

        // Alt kenar. Dock alttaysa orta zone yok — orası Dock'un.
        for anchor in [ZoneAnchor.start, .center, .end] {
            if anchor == .center, dockEdge == .bottom { continue }
            let span = alongEdgeSpan(anchor: anchor, start: frame.minX, end: frame.maxX, metrics: metrics)
            let rect = CGRect(x: span.origin, y: frame.minY, width: span.length, height: thickness)
            zones.append(ZoneLayout(zone: Zone(.bottom, anchor), triggerRect: rect))
        }

        // Yan kenarlar — tek zone, kenarın neredeyse tamamı. Köşeler üst/alt
        // kenarların uçlarına aittir; yalnız uçlarda `zoneGap` kadar pay kalır
        // (sıcak köşe, alt köşe zone'u). Eskiden ortadaki 260 pt'lik şeritti:
        // imleci yan kenara o şeridin üstünden ya da altından itmek hiçbir şey
        // açmıyordu ve kenarın dörtte üçü ölüydü.
        let sideStart = frame.minY + metrics.zoneGap
        let sideSpan = (
            origin: sideStart,
            length: max(0, frame.maxY - topInset - metrics.zoneGap - sideStart)
        )
        if dockEdge != .leading {
            zones.append(
                ZoneLayout(
                    zone: Zone(.leading, .center),
                    triggerRect: CGRect(x: frame.minX, y: sideSpan.origin, width: thickness, height: sideSpan.length)
                )
            )
        }
        if dockEdge != .trailing {
            zones.append(
                ZoneLayout(
                    zone: Zone(.trailing, .center),
                    triggerRect: CGRect(
                        x: frame.maxX - thickness,
                        y: sideSpan.origin,
                        width: thickness,
                        height: sideSpan.length
                    )
                )
            )
        }

        // Hiçbir zone'a değmeyen iç bölge — hit-test'te erken çıkış için.
        let interior = CGRect(
            x: frame.minX + thickness,
            y: frame.minY + thickness,
            width: max(0, frame.width - thickness * 2),
            height: max(0, frame.height - topInset - thickness * 2)
        )

        return ScreenLayout(
            id: displayID(for: screen),
            frame: frame,
            visibleFrame: visible,
            topInset: topInset,
            notchRect: notch,
            interiorRect: interior,
            zones: zones.filter { $0.triggerRect.width > 1 && $0.triggerRect.height > 1 }
        )
    }

    /// Kenar boyunca zone'un başlangıcı ve uzunluğu.
    private static func alongEdgeSpan(
        anchor: ZoneAnchor,
        start: CGFloat,
        end: CGFloat,
        metrics: TopologyMetrics
    ) -> (origin: CGFloat, length: CGFloat) {
        let total = max(0, end - start)
        switch anchor {
        case .start:
            let length = min(metrics.cornerLength, total)
            return (start, length)
        case .end:
            let length = min(metrics.cornerLength, total)
            return (end - length, length)
        case .center:
            let free = max(0, total - (metrics.cornerLength + metrics.zoneGap) * 2)
            let length = min(metrics.centerLength, free)
            return (start + (total - length) / 2, length)
        }
    }

    /// Donanım notch'unun dikdörtgeni. `auxiliaryTopLeftArea` ile
    /// `auxiliaryTopRightArea` arasında kalan boşluk notch'tur.
    private static func notchRect(for screen: NSScreen, topInset: CGFloat) -> CGRect? {
        guard screen.safeAreaInsets.top > 0,
              let left = screen.auxiliaryTopLeftArea,
              let right = screen.auxiliaryTopRightArea,
              screen.frame.width - left.width - right.width > 0
        else { return nil }
        // Genişliklerden hesaplanır: yardımcı alanların orijini ekranın kendi
        // koordinatında da gelebiliyor; dahilî ekran global x = 0'da değilken
        // (solda harici ana ekran) `left.maxX` notch'u kaydırıyordu.
        return CGRect(
            x: screen.frame.minX + left.width,
            y: screen.frame.maxY - topInset,
            width: screen.frame.width - left.width - right.width,
            height: topInset
        )
    }

    private static func displayID(for screen: NSScreen) -> CGDirectDisplayID {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        return (screen.deviceDescription[key] as? NSNumber)?.uint32Value ?? 0
    }
}

private extension CGRect {
    /// `contains` gibi, ama üst ve sağ kenarı da içeri sayar.
    ///
    /// `CGRect.contains` yarı açıktır: `maxX` ve `maxY` **dışarıdadır**. İmleç
    /// ekranın en üst piksel sırasına dayandığında `NSEvent.mouseLocation.y` tam
    /// olarak `frame.maxY` döner (Quartz'ta `y == 0` olan sıra), dolayısıyla ne
    /// ekran çerçevesi ne de üst tetikleme şeridi onu tutar — imleci yukarı itmek,
    /// yani üst panellerin asıl jesti, hiç çalışmıyordu. Üstelik aynı anda
    /// `ZoneManager.isNearEdge` de `false` dönüp yakınlık yoklamasını kapatıyordu:
    /// menü çubuğundayken `mouseMoved` gelmediği için Edgelark tamamen kör kalıyordu.
    ///
    /// Alt ve sol kenarda sorun yok (`minX`/`minY` zaten dahil), sağ kenarda da yok
    /// (imleç `maxX`'e değil `maxX - 0.02`'ye konuyor).
    func containsInclusive(_ point: CGPoint) -> Bool {
        point.x >= minX && point.x <= maxX && point.y >= minY && point.y <= maxY
    }

    /// Dikdörtgenden yatay bir aralığı çıkarır ve kalan en geniş parçayı döndürür.
    /// Kesişme yoksa dikdörtgen olduğu gibi döner; tamamen yutulmuşsa `nil`.
    func subtractingHorizontally(_ other: CGRect?) -> CGRect? {
        guard let other, other.minX < maxX, other.maxX > minX else { return self }
        let leftWidth = max(0, other.minX - minX)
        let rightWidth = max(0, maxX - other.maxX)
        if leftWidth <= 1, rightWidth <= 1 { return nil }
        if leftWidth >= rightWidth {
            return CGRect(x: minX, y: minY, width: leftWidth, height: height)
        }
        return CGRect(x: other.maxX, y: minY, width: rightWidth, height: height)
    }
}
