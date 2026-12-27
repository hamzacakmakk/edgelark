import XCTest

@testable import Edgelark

/// Üst kenar tetikleyicileri: notch'lu ekranda orta zone notch'un kendisidir,
/// köşeler ekranın en üst piksel sırasında (menü çubuğunun içinde) durur.
nonisolated final class ScreenTopologyNotchTests: XCTestCase {
    @MainActor
    func testTopCenterZoneExistsOnEveryScreen() {
        let topology = ScreenTopology.shared
        topology.rebuild()
        for layout in topology.layouts {
            let top = layout.zones.first { $0.zone == Zone(.top, .center) }
            XCTAssertNotNil(top, "Üst-orta zone \(layout.id) ekranında yok")
            guard let top else { continue }
            XCTAssertGreaterThan(top.triggerRect.width, 30, "Üst-orta tetikleyici çok dar")
            // Tetikleyici ekranın en üstüne dayanmalı — imleç itilince ulaşılabilir olsun.
            XCTAssertEqual(top.triggerRect.maxY, layout.frame.maxY, accuracy: 0.5)
        }
    }

    /// Asıl jest: imleci yukarı dayamak. O anda `NSEvent.mouseLocation.y` tam
    /// olarak `frame.maxY` olur ve `CGRect.contains` yarı açık olduğu için hiçbir
    /// şey tutmazdı — üst paneller bu yüzden açılmıyordu.
    @MainActor
    func testEnUstPikselSirasiZoneCozer() {
        let topology = ScreenTopology.shared
        topology.rebuild()
        for layout in topology.layouts {
            for zoneLayout in layout.zones where zoneLayout.zone.edge == .top {
                let point = CGPoint(x: zoneLayout.triggerRect.midX, y: layout.frame.maxY)
                XCTAssertEqual(
                    layout.zone(at: point),
                    zoneLayout.zone,
                    "\(zoneLayout.zone.id): imleç en üste dayalıyken zone çözülmeli"
                )
            }
        }
    }

    /// Aynı nokta için ekranın kendisi de bulunabilmeli; bulunamazsa `hitTest`
    /// zone'a hiç bakmaz ve yakınlık yoklaması da kapanır.
    @MainActor
    func testEnUstPikselSirasindaEkranBulunur() {
        let topology = ScreenTopology.shared
        topology.rebuild()
        for layout in topology.layouts {
            let point = CGPoint(x: layout.frame.midX, y: layout.frame.maxY)
            XCTAssertFalse(layout.frame.contains(point), "CGRect.contains hâlâ yarı açık olmalı")
            XCTAssertEqual(topology.layout(containing: point)?.id, layout.id)
            XCTAssertNotNil(topology.hitTest(point), "En üst sıra bir zone'a düşmeli")
        }
    }

    /// İç bölgede kalan bir nokta hiçbir zone'a düşmemeli — kapalı aralık
    /// gevşetmesi hit-test'i geneline yaymamalı.
    @MainActor
    func testIcBolgeHalaBosDoner() {
        let topology = ScreenTopology.shared
        topology.rebuild()
        for layout in topology.layouts {
            let point = CGPoint(x: layout.frame.midX, y: layout.frame.midY)
            XCTAssertNil(layout.zone(at: point))
        }
    }

    @MainActor
    func testTopCornersTouchScreenTop() {
        let topology = ScreenTopology.shared
        topology.rebuild()
        for layout in topology.layouts {
            for anchor in [ZoneAnchor.start, .end] {
                guard let z = layout.zones.first(where: { $0.zone == Zone(.top, anchor) }) else { continue }
                XCTAssertEqual(z.triggerRect.maxY, layout.frame.maxY, accuracy: 0.5)
            }
        }
    }
}

extension ScreenTopologyNotchTests {
    /// Notch'lu ekranda üst-orta tetikleyici notch'tan geniştir ve notch'u kapsar.
    @MainActor
    func testTopCenterCoversNotchAndCenterBand() {
        let topology = ScreenTopology.shared
        topology.rebuild()
        for layout in topology.layouts {
            guard let notch = layout.notchRect,
                  let top = layout.zones.first(where: { $0.zone == Zone(.top, .center) }) else { continue }
            XCTAssertTrue(top.triggerRect.contains(notch), "üst-orta notch'u kapsamalı")
            XCTAssertGreaterThanOrEqual(top.triggerRect.width, 260 - 0.5)
            XCTAssertEqual(top.triggerRect.height, layout.topInset, accuracy: 0.5)
        }
    }
}

extension ScreenTopologyNotchTests {
    /// Dock'un kenarındaki orta zone kurulmaz; köşeler kalır.
    @MainActor
    func testDockEdgeCenterZoneIsAbsent() {
        let topology = ScreenTopology.shared
        topology.rebuild()
        let dock = topology.dockEdge
        for layout in topology.layouts {
            let ids = Set(layout.zones.map(\.zone))
            if dock != .top {
                XCTAssertFalse(ids.contains(Zone(dock, .center)), "Dock kenarının orta zone'u olmamalı")
            }
            XCTAssertTrue(ids.contains(Zone(.bottom, .start)))
            XCTAssertTrue(ids.contains(Zone(.bottom, .end)))
        }
        XCTAssertTrue(ScreenTopology.isDockZone(Zone(.bottom, .center), dockEdge: .bottom))
        XCTAssertFalse(ScreenTopology.isDockZone(Zone(.bottom, .start), dockEdge: .bottom))
        XCTAssertFalse(ScreenTopology.isDockZone(Zone(.top, .center), dockEdge: .top))
    }

    /// Yan kenar baştan sona tetiklemeli. Eskiden yalnız ortadaki 260 pt'lik
    /// şerit zone'du; imleci kenara biraz yukarıdan ya da aşağıdan itmek hiçbir
    /// şey açmıyordu ("yanlara götürüyorum, bazen hiçbir şey olmuyor").
    @MainActor
    func testYanKenarBoydanBoyaTetikler() {
        let topology = ScreenTopology.shared
        topology.rebuild()
        let gap = TopologyMetrics.default.zoneGap
        for layout in topology.layouts {
            let frame = layout.frame
            let low = frame.minY + gap + 1
            let high = frame.maxY - layout.topInset - gap - 1
            let sides: [(Zone, CGFloat)] = [
                (Zone(.leading, .center), frame.minX),
                (Zone(.trailing, .center), frame.maxX - 1),
            ]
            for (zone, x) in sides where layout.zones.contains(where: { $0.zone == zone }) {
                for fraction in stride(from: 0.0, through: 1.0, by: 0.1) {
                    let point = CGPoint(x: x, y: low + (high - low) * fraction)
                    XCTAssertEqual(
                        topology.hitTest(point)?.zone,
                        zone,
                        "\(zone.id): y=\(Int(point.y)) yan kenarda zone'a düşmeli"
                    )
                }
            }
        }
    }
}
