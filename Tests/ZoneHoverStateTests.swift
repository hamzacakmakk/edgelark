import CoreGraphics
import XCTest

@testable import Edgelark

/// Hover durum makinesinin eşik ve geçiş testleri.
///
/// `ZoneHoverState` saf bir değer tipidir ve zamanı dışarıdan alır; bu yüzden
/// burada gerçek zamanlayıcı beklenmez, saat simüle edilir.
/// `XCTestCase` başlatıcıları nonisolated olduğu için sınıfın kendisi
/// `nonisolated`; durum makinesi MainActor izolasyonunda olduğundan testler
/// tek tek `@MainActor` işaretlenir.
nonisolated final class ZoneHoverStateTests: XCTestCase {
    @MainActor private var zone: Zone { Zone(.leading, .center) }
    @MainActor private var other: Zone { Zone(.trailing, .center) }
    @MainActor private var tuning: ZoneHoverTuning { .default }
    private let epsilon: TimeInterval = 0.002

    // MARK: - Yardımcılar

    /// İmleci yavaşça (eşiğin çok altında) zone'a sokar.
    @MainActor
    @discardableResult
    private func enterSlowly(
        _ state: inout ZoneHoverState,
        _ zone: Zone,
        at time: TimeInterval
    ) -> ZoneHoverOutcome {
        _ = state.pointerMoved(to: CGPoint(x: 40, y: 400), zone: nil, at: time - 0.2)
        return state.pointerMoved(to: CGPoint(x: 2, y: 400), zone: zone, at: time)
    }

    /// Zone'u `.expanded` hâline getirir ve o anın zamanını döndürür.
    @MainActor
    @discardableResult
    private func expand(
        _ state: inout ZoneHoverState,
        _ zone: Zone,
        from time: TimeInterval
    ) -> TimeInterval {
        enterSlowly(&state, zone, at: time)
        let expandedAt = time + tuning.peekDelay + tuning.expandDelay + epsilon
        _ = state.advance(to: expandedAt)
        XCTAssertEqual(state.phase(for: zone), .expanded)
        return expandedAt
    }

    // MARK: - Gecikme eşikleri

    @MainActor
    func testPeekArrivesAfterPeekDelay() throws {
        var state = ZoneHoverState()
        let entry = enterSlowly(&state, zone, at: 1.0)

        XCTAssertEqual(state.phase(for: zone), .hidden)
        XCTAssertTrue(entry.changes.isEmpty)
        XCTAssertEqual(try XCTUnwrap(entry.nextDeadline), 1.0 + tuning.peekDelay, accuracy: 1e-6)

        // Eşiğin hemen altı: hâlâ gizli.
        _ = state.advance(to: 1.0 + tuning.peekDelay - epsilon)
        XCTAssertEqual(state.phase(for: zone), .hidden)

        // Eşik doldu: peek.
        let outcome = state.advance(to: 1.0 + tuning.peekDelay + epsilon)
        XCTAssertEqual(state.phase(for: zone), .peek)
        XCTAssertEqual(outcome.changes, [ZoneHoverChange(zone: zone, phase: .peek)])
    }

    @MainActor
    func testExpandArrivesAfterExpandDelay() {
        var state = ZoneHoverState()
        enterSlowly(&state, zone, at: 1.0)

        let peekAt = 1.0 + tuning.peekDelay
        _ = state.advance(to: peekAt + epsilon)
        XCTAssertEqual(state.phase(for: zone), .peek)

        // Peek eşiğinin dolduğu an temel alınır; tik gecikmesi toplam süreyi kaydırmaz.
        _ = state.advance(to: peekAt + tuning.expandDelay - epsilon)
        XCTAssertEqual(state.phase(for: zone), .peek)

        _ = state.advance(to: peekAt + tuning.expandDelay + epsilon)
        XCTAssertEqual(state.phase(for: zone), .expanded)
    }

    @MainActor
    func testSingleLateTickProducesBothTransitions() {
        var state = ZoneHoverState()
        enterSlowly(&state, zone, at: 1.0)

        // Tik geç geldi: peek ve expanded tek turda uygulanır.
        let outcome = state.advance(to: 1.0 + tuning.peekDelay + tuning.expandDelay + epsilon)
        XCTAssertEqual(
            outcome.changes,
            [
                ZoneHoverChange(zone: zone, phase: .peek),
                ZoneHoverChange(zone: zone, phase: .expanded),
            ]
        )
        XCTAssertEqual(state.phase(for: zone), .expanded)
        XCTAssertNil(outcome.nextDeadline)
    }

    @MainActor
    func testLeavingBeforePeekDelayNeverOpens() {
        var state = ZoneHoverState()
        enterSlowly(&state, zone, at: 1.0)

        _ = state.pointerMoved(to: CGPoint(x: 500, y: 400), zone: nil, at: 1.0 + tuning.peekDelay / 2)
        _ = state.advance(to: 5.0)

        XCTAssertEqual(state.phase(for: zone), .hidden)
        XCTAssertTrue(state.isQuiescent)
    }

    // MARK: - Hız koruması

    @MainActor
    func testFastPointerDoesNotArmTriggerWhileMoving() throws {
        var state = ZoneHoverState()

        // 900 pt / 0.05 s = 18.000 pt/s — eşiğin çok üstünde.
        _ = state.pointerMoved(to: CGPoint(x: 900, y: 400), zone: nil, at: 0.0)
        let entry = state.pointerMoved(to: CGPoint(x: 0, y: 400), zone: zone, at: 0.05)

        XCTAssertGreaterThan(state.pointerSpeed, tuning.velocityThreshold)
        // Peek sayacı kurulmaz; yalnız hareketsizlik penceresi için yeniden değerlendirme
        // zamanlanır (kenara fırlatma jesti bu sayede çalışır).
        let recheck = try XCTUnwrap(entry.nextDeadline)
        XCTAssertEqual(recheck, 0.05 + tuning.velocityWindow, accuracy: 1e-6)

        // İmleç zone içinde hızlı hareket etmeye devam ediyor: hareketsizlik yok,
        // sayaç yine kurulmaz.
        _ = state.pointerMoved(to: CGPoint(x: 2, y: 380), zone: zone, at: 0.10)
        _ = state.pointerMoved(to: CGPoint(x: 1, y: 420), zone: zone, at: 0.14)
        _ = state.pointerMoved(to: CGPoint(x: 3, y: 360), zone: zone, at: 0.18)
        _ = state.advance(to: 0.20)
        XCTAssertEqual(state.phase(for: zone), .hidden)

        // Çıkıp gitti: hiçbir şey açılmaz.
        _ = state.pointerMoved(to: CGPoint(x: 500, y: 400), zone: nil, at: 0.22)
        _ = state.advance(to: 2.0)
        XCTAssertEqual(state.phase(for: zone), .hidden)
        XCTAssertTrue(state.isQuiescent)
    }

    @MainActor
    func testSlowingDownInsideZoneArmsTrigger() throws {
        var state = ZoneHoverState()
        _ = state.pointerMoved(to: CGPoint(x: 900, y: 400), zone: nil, at: 0.0)
        _ = state.pointerMoved(to: CGPoint(x: 0, y: 400), zone: zone, at: 0.05)
        XCTAssertEqual(state.phase(for: zone), .hidden)

        // İmleç kenarda yavaşladı: niyet belli, sayaç şimdi kurulur.
        let slowed = state.pointerMoved(to: CGPoint(x: 1, y: 400), zone: zone, at: 1.0)
        XCTAssertLessThan(state.pointerSpeed, tuning.velocityThreshold)
        XCTAssertEqual(try XCTUnwrap(slowed.nextDeadline), 1.0 + tuning.peekDelay, accuracy: 1e-6)

        _ = state.advance(to: 1.0 + tuning.peekDelay + epsilon)
        XCTAssertEqual(state.phase(for: zone), .peek)
    }

    @MainActor
    func testVelocityThresholdIsConfigurable() {
        var state = ZoneHoverState(tuning: ZoneHoverTuning(velocityThreshold: 100_000))
        _ = state.pointerMoved(to: CGPoint(x: 900, y: 400), zone: nil, at: 0.0)
        let entry = state.pointerMoved(to: CGPoint(x: 0, y: 400), zone: zone, at: 0.05)

        // Eşik yükseltilince aynı hareket artık "hızlı" sayılmaz.
        XCTAssertNotNil(entry.nextDeadline)
        _ = state.advance(to: 0.05 + tuning.peekDelay + epsilon)
        XCTAssertEqual(state.phase(for: zone), .peek)
    }

    // MARK: - Grace period

    @MainActor
    func testGracePeriodKeepsPanelBriefly() throws {
        var state = ZoneHoverState()
        let expandedAt = expand(&state, zone, from: 1.0)

        let leftAt = expandedAt + 0.1
        let exit = state.pointerMoved(to: CGPoint(x: 700, y: 400), zone: nil, at: leftAt)
        XCTAssertEqual(state.phase(for: zone), .expanded, "Grace dolmadan kapanmaz")
        XCTAssertEqual(try XCTUnwrap(exit.nextDeadline), leftAt + tuning.graceInterval, accuracy: 1e-6)

        _ = state.advance(to: leftAt + tuning.graceInterval - epsilon)
        XCTAssertEqual(state.phase(for: zone), .expanded)

        let closed = state.advance(to: leftAt + tuning.graceInterval + epsilon)
        XCTAssertEqual(state.phase(for: zone), .hidden)
        XCTAssertEqual(closed.changes, [ZoneHoverChange(zone: zone, phase: .hidden)])
        XCTAssertTrue(state.isQuiescent)
    }

    @MainActor
    func testReturningWithinGraceCancelsClose() {
        var state = ZoneHoverState()
        let expandedAt = expand(&state, zone, from: 1.0)

        _ = state.pointerMoved(to: CGPoint(x: 700, y: 400), zone: nil, at: expandedAt + 0.1)
        // Grace dolmadan geri dönüldü.
        _ = state.pointerMoved(to: CGPoint(x: 2, y: 400), zone: zone, at: expandedAt + 0.2)
        _ = state.advance(to: expandedAt + 5.0)

        XCTAssertEqual(state.phase(for: zone), .expanded)
    }

    // MARK: - Pin davranışı

    @MainActor
    func testClickPinsAndSurvivesPointerExit() {
        var state = ZoneHoverState()
        let expandedAt = expand(&state, zone, from: 1.0)

        let pinned = state.clicked(in: zone, at: expandedAt)
        XCTAssertEqual(state.phase(for: zone), .pinned)
        XCTAssertEqual(pinned.changes, [ZoneHoverChange(zone: zone, phase: .pinned)])

        // İmleç çıktı: pinli panel kapanmaz, grace bile kurulmaz.
        let exit = state.pointerMoved(to: CGPoint(x: 700, y: 400), zone: nil, at: expandedAt + 0.1)
        XCTAssertNil(exit.nextDeadline)
        _ = state.advance(to: expandedAt + 10)
        XCTAssertEqual(state.phase(for: zone), .pinned)
        XCTAssertEqual(state.pinnedZones, [zone])
    }

    @MainActor
    func testSecondClickUnpinsBackToExpanded() {
        var state = ZoneHoverState()
        let expandedAt = expand(&state, zone, from: 1.0)
        _ = state.clicked(in: zone, at: expandedAt)

        // İmleç hâlâ zone'un içinde: açık kalır.
        let unpinned = state.clicked(in: zone, at: expandedAt + 1.0)
        XCTAssertEqual(state.phase(for: zone), .expanded)
        XCTAssertEqual(unpinned.changes, [ZoneHoverChange(zone: zone, phase: .expanded)])

        // Şimdi çıkınca normal grace işler.
        let leftAt = expandedAt + 1.1
        _ = state.pointerMoved(to: CGPoint(x: 700, y: 400), zone: nil, at: leftAt)
        _ = state.advance(to: leftAt + tuning.graceInterval + epsilon)
        XCTAssertEqual(state.phase(for: zone), .hidden)
    }

    @MainActor
    func testPanelBodyClickDoesNotUnpin() {
        var state = ZoneHoverState()
        let expandedAt = expand(&state, zone, from: 1.0)
        _ = state.clicked(in: zone, at: expandedAt)

        // Modülün kendi düğmesine basmak paneli çözmemeli.
        let outcome = state.clicked(in: zone, at: expandedAt + 0.5, allowsUnpin: false)
        XCTAssertTrue(outcome.changes.isEmpty)
        XCTAssertEqual(state.phase(for: zone), .pinned)
    }

    @MainActor
    func testUnpinningWhilePointerIsOutsideStartsGrace() throws {
        var state = ZoneHoverState()
        let expandedAt = expand(&state, zone, from: 1.0)
        _ = state.clicked(in: zone, at: expandedAt)
        _ = state.pointerMoved(to: CGPoint(x: 700, y: 400), zone: nil, at: expandedAt + 0.1)

        let unpinAt = expandedAt + 1.0
        let outcome = state.clicked(in: zone, at: unpinAt)
        XCTAssertEqual(state.phase(for: zone), .expanded)
        XCTAssertEqual(try XCTUnwrap(outcome.nextDeadline), unpinAt + tuning.graceInterval, accuracy: 1e-6)

        _ = state.advance(to: unpinAt + tuning.graceInterval + epsilon)
        XCTAssertEqual(state.phase(for: zone), .hidden)
    }

    @MainActor
    func testOpenShortcutPinsWithoutPointer() {
        var state = ZoneHoverState()
        _ = state.open(zone, at: 1.0)
        XCTAssertEqual(state.phase(for: zone), .pinned)
        _ = state.advance(to: 100)
        XCTAssertEqual(state.phase(for: zone), .pinned)
    }

    // MARK: - Tek panel kuralı

    @MainActor
    func testOnlyOneZoneCanBeExpanded() {
        var state = ZoneHoverState()
        let firstAt = expand(&state, zone, from: 1.0)

        _ = state.pointerMoved(to: CGPoint(x: 700, y: 400), zone: nil, at: firstAt + 0.01)
        let secondAt = expand(&state, other, from: firstAt + 0.3)

        XCTAssertEqual(state.phase(for: other), .expanded)
        XCTAssertEqual(state.phase(for: zone), .hidden, "İkinci panel açılınca ilki kapanır")
        XCTAssertLessThan(firstAt, secondAt)
    }

    @MainActor
    func testPinnedZoneSurvivesAnotherExpansion() {
        var state = ZoneHoverState()
        let firstAt = expand(&state, zone, from: 1.0)
        _ = state.clicked(in: zone, at: firstAt)

        _ = state.pointerMoved(to: CGPoint(x: 700, y: 400), zone: nil, at: firstAt + 0.01)
        _ = expand(&state, other, from: firstAt + 0.3)

        XCTAssertEqual(state.phase(for: zone), .pinned)
        XCTAssertEqual(state.phase(for: other), .expanded)
    }

    // MARK: - Sıfırlama

    @MainActor
    func testResetClosesEverythingIncludingPinned() {
        var state = ZoneHoverState()
        let expandedAt = expand(&state, zone, from: 1.0)
        _ = state.clicked(in: zone, at: expandedAt)

        let outcome = state.reset()
        XCTAssertEqual(outcome.changes, [ZoneHoverChange(zone: zone, phase: .hidden)])
        XCTAssertNil(outcome.nextDeadline)
        XCTAssertTrue(state.isQuiescent)
        XCTAssertEqual(state.phase(for: zone), .hidden)
    }

    @MainActor
    func testQuiescentUntilPointerTouchesZone() {
        var state = ZoneHoverState()
        XCTAssertTrue(state.isQuiescent)

        state.observePointer(at: CGPoint(x: 500, y: 400), time: 0.0)
        XCTAssertTrue(state.isQuiescent, "Zone dışı hareket durum makinesini uyandırmaz")

        enterSlowly(&state, zone, at: 1.0)
        XCTAssertFalse(state.isQuiescent)
    }
}
