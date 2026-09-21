import CoreGraphics
import XCTest

@testable import Perch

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
}
