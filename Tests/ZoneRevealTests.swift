import CoreGraphics
import XCTest

@testable import Edgelark

/// Modül isteğiyle açılan panellerin (agent bitti, dosya sürükleniyor) pinlenmeden
/// gösterilip kendiliğinden kapanması; Escape ve dışarı tıklama davranışı.
nonisolated final class ZoneRevealTests: XCTestCase {
    @MainActor private var zone: Zone { Zone(.top, .center) }
    @MainActor private var other: Zone { Zone(.leading, .center) }

    @MainActor
    func testRevealExpandsWithoutPinning() {
        var state = ZoneHoverState()
        let outcome = state.reveal(zone, at: 10, holdFor: 8)

        XCTAssertEqual(state.phase(for: zone), .expanded)
        XCTAssertFalse(state.pinnedZones.contains(zone))
        XCTAssertEqual(outcome.nextDeadline ?? 0, 18, accuracy: 1e-6)
    }

    @MainActor
    func testRevealedPanelClosesAfterHoldWhenPointerAbsent() {
        var state = ZoneHoverState()
        _ = state.reveal(zone, at: 10, holdFor: 8)

        _ = state.advance(to: 17.9)
        XCTAssertEqual(state.phase(for: zone), .expanded)

        let outcome = state.advance(to: 18.01)
        XCTAssertEqual(state.phase(for: zone), .hidden)
        XCTAssertTrue(outcome.changes.contains { $0.zone == zone && $0.phase == .hidden })
    }

    @MainActor
    func testPointerArrivingCancelsAutoClose() {
        var state = ZoneHoverState()
        _ = state.reveal(zone, at: 10, holdFor: 8)

        // İmleç panele geldi: otomatik kapanma iptal, normal hover devralır.
        _ = state.pointerMoved(to: CGPoint(x: 700, y: 890), zone: zone, at: 12)
        _ = state.advance(to: 30)
        XCTAssertEqual(state.phase(for: zone), .expanded)

        // İmleç çıktı: normal grace ile kapanır.
        _ = state.pointerMoved(to: CGPoint(x: 700, y: 500), zone: nil, at: 31)
        _ = state.advance(to: 31 + ZoneHoverTuning.default.graceInterval + 0.01)
        XCTAssertEqual(state.phase(for: zone), .hidden)
    }

    @MainActor
    func testRevealDoesNotTouchPinnedPanel() {
        var state = ZoneHoverState()
        _ = state.open(zone, at: 1)
        XCTAssertEqual(state.phase(for: zone), .pinned)

        _ = state.reveal(zone, at: 2, holdFor: 8)
        XCTAssertEqual(state.phase(for: zone), .pinned)
        _ = state.advance(to: 100)
        XCTAssertEqual(state.phase(for: zone), .pinned)
    }

    @MainActor
    func testRepeatedRevealsDoNotAccumulateIntoPin() {
        // Kullanıcının şikâyeti: her turn sonunda tekrar açılan panel kapanmıyordu.
        var state = ZoneHoverState()
        for i in 0..<5 {
            _ = state.reveal(zone, at: TimeInterval(i * 3), holdFor: 8)
        }
        XCTAssertFalse(state.pinnedZones.contains(zone))
        _ = state.advance(to: 12 + 8.01)
        XCTAssertEqual(state.phase(for: zone), .hidden)
    }

    @MainActor
    func testDismissUnpinnedKeepsPinned() {
        var state = ZoneHoverState()
        _ = state.open(other, at: 1)          // pinli
        _ = state.reveal(zone, at: 1, holdFor: 8)

        let outcome = state.dismissUnpinned(at: 2)
        XCTAssertEqual(state.phase(for: zone), .hidden)
        XCTAssertEqual(state.phase(for: other), .pinned)
        XCTAssertTrue(outcome.changes.contains { $0.zone == zone && $0.phase == .hidden })
        XCTAssertFalse(outcome.changes.contains { $0.zone == other })
    }

    @MainActor
    func testDismissClosesEvenPinned() {
        var state = ZoneHoverState()
        _ = state.open(zone, at: 1)
        _ = state.dismiss(zone, at: 2)
        XCTAssertEqual(state.phase(for: zone), .hidden)
        XCTAssertTrue(state.isQuiescent)
    }

    /// Escape'ten sonra fare kıpırdamazsa panel hareketsizlik kuralıyla geri
    /// açılmamalı; imleç çıkıp yeniden girince normal davranış döner.
    @MainActor
    func testDismissWhileHoveredStaysClosedUntilPointerLeaves() {
        var state = ZoneHoverState()
        let t = ZoneHoverTuning.default
        _ = state.pointerMoved(to: CGPoint(x: 735, y: 600), zone: nil, at: 0.9)
        _ = state.pointerMoved(to: CGPoint(x: 735, y: 950), zone: zone, at: 1.0)
        _ = state.advance(to: 2)
        XCTAssertEqual(state.phase(for: zone), .expanded)

        let dismissed = state.dismiss(zone, at: 3)
        XCTAssertNil(dismissed.nextDeadline)
        _ = state.advance(to: 10)
        XCTAssertEqual(state.phase(for: zone), .hidden)
        // Zone içinde kıpırdamak da açmaz.
        _ = state.pointerMoved(to: CGPoint(x: 740, y: 950), zone: zone, at: 11)
        _ = state.advance(to: 12)
        XCTAssertEqual(state.phase(for: zone), .hidden)

        // Çık ve yavaşça yeniden gir: açılır.
        _ = state.pointerMoved(to: CGPoint(x: 740, y: 600), zone: nil, at: 13)
        _ = state.pointerMoved(to: CGPoint(x: 740, y: 950), zone: zone, at: 14)
        _ = state.advance(to: 14 + t.peekDelay + t.expandDelay + t.velocityWindow + 0.01)
        XCTAssertEqual(state.phase(for: zone), .expanded)
    }

    /// Kullanıcı bir panelin içindeyken başka modülün kendiliğinden açılması o
    /// paneli kapatmamalı (Oturum'da Başla → Notlar açılıp Oturum kayboluyordu).
    @MainActor
    func testRevealDoesNotStealHoveredPanel() {
        var state = ZoneHoverState()
        _ = state.pointerMoved(to: CGPoint(x: 735, y: 600), zone: nil, at: 0.9)
        _ = state.pointerMoved(to: CGPoint(x: 735, y: 950), zone: zone, at: 1.0)
        _ = state.advance(to: 2)
        XCTAssertEqual(state.phase(for: zone), .expanded)

        let outcome = state.reveal(other, at: 3, holdFor: 8)
        XCTAssertTrue(outcome.changes.isEmpty)
        XCTAssertEqual(state.phase(for: zone), .expanded)
        XCTAssertEqual(state.phase(for: other), .hidden)
    }

    @MainActor
    func testDismissUnpinnedWhileHoveredDoesNotBounceBack() {
        var state = ZoneHoverState()
        _ = state.pointerMoved(to: CGPoint(x: 735, y: 600), zone: nil, at: 0.9)
        _ = state.pointerMoved(to: CGPoint(x: 735, y: 950), zone: zone, at: 1.0)
        _ = state.advance(to: 2)
        _ = state.dismissUnpinned(at: 3)
        _ = state.advance(to: 10)
        XCTAssertEqual(state.phase(for: zone), .hidden)
    }
}

/// Kenara fırlatma: hızlı giriş sayaç kurmaz, ama imleç kenarda durunca kurulur.
nonisolated final class ZoneFlickTests: XCTestCase {
    @MainActor private var zone: Zone { Zone(.top, .center) }

    @MainActor
    func testFastFlickThenStillnessOpensPanel() throws {
        var state = ZoneHoverState()
        let t = ZoneHoverTuning.default
        // 400 pt'yi 40 ms'de → 10.000 pt/s, eşiğin çok üstünde.
        _ = state.pointerMoved(to: CGPoint(x: 735, y: 500), zone: nil, at: 1.00)
        _ = state.pointerMoved(to: CGPoint(x: 735, y: 700), zone: nil, at: 1.02)
        let entry = state.pointerMoved(to: CGPoint(x: 735, y: 940), zone: zone, at: 1.04)
        XCTAssertEqual(state.phase(for: zone), .hidden)
        // Hızlı girişte de bir sonraki değerlendirme zamanlanmalı (hareketsizlik penceresi).
        let recheck = try XCTUnwrap(entry.nextDeadline)
        XCTAssertEqual(recheck, 1.04 + t.velocityWindow, accuracy: 1e-6)

        // İmleç kenarda duruyor, yeni olay yok: pencere dolunca sayaç kurulur.
        _ = state.advance(to: recheck + 0.001)
        XCTAssertEqual(state.phase(for: zone), .hidden)
        _ = state.advance(to: recheck + t.peekDelay + 0.001)
        XCTAssertEqual(state.phase(for: zone), .peek)
        _ = state.advance(to: recheck + t.peekDelay + t.expandDelay + 0.002)
        XCTAssertEqual(state.phase(for: zone), .expanded)
    }

    @MainActor
    func testFastPassThroughStillDoesNotTrigger() {
        var state = ZoneHoverState()
        _ = state.pointerMoved(to: CGPoint(x: 735, y: 500), zone: nil, at: 1.00)
        _ = state.pointerMoved(to: CGPoint(x: 735, y: 940), zone: zone, at: 1.02)
        // Zone'dan hemen çıktı: hareketsizlik hiç oluşmadı.
        _ = state.pointerMoved(to: CGPoint(x: 735, y: 600), zone: nil, at: 1.05)
        _ = state.advance(to: 3)
        XCTAssertEqual(state.phase(for: zone), .hidden)
        XCTAssertTrue(state.isQuiescent)
    }
}
