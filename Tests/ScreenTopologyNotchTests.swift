import XCTest

@testable import Perch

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
