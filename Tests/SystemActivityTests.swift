import AppKit
import XCTest

@testable import Edgelark

/// Uykudan dönüş akışı.
///
/// Dizüstünün kapağını kapatıp açınca global fare monitörleri sessizce ölüyor ve
/// kenar panelleri bir daha hiç açılmıyordu. `SystemActivityObserver` bu uyanışı
/// duyurur, `ZoneManager` ve `DragReveal` monitörlerini yeniden kurar. Buradaki
/// testler duyurunun kendisini doğrular: hangi bildirimler uyanış sayılır, aynı
/// uyanışın kaç kez yayıldığı ve aboneliğin bırakılabildiği.
nonisolated final class SystemActivityTests: XCTestCase {
    /// Elle ilerletilen saat. Sınıf olmalı: gözlemcinin sakladığı closure onu
    /// yakalar ve test gövdesi yakalamadan sonra ilerletir.
    @MainActor
    private final class TestClock {
        var now: TimeInterval = 0
        deinit {}
    }

    /// Testler gerçek `NSWorkspace` bildirim merkezine yazar; paylaşılan örneğe
    /// dokunmamak için her test kendi gözlemcisini kurar.
    @MainActor
    private func makeObserver(_ clock: TestClock) -> SystemActivityObserver {
        SystemActivityObserver(clock: { clock.now })
    }

    @MainActor
    func testSistemUyanisiAboneyeUlasir() {
        let observer = makeObserver(TestClock())
        var wakes = 0
        observer.addObserver(onWake: { wakes += 1 })

        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.didWakeNotification, object: nil
        )

        XCTAssertEqual(wakes, 1)
    }

    @MainActor
    func testEkranUyanmasiVeKilitAcilmasiDaUyanistir() {
        let clock = TestClock()
        let observer = makeObserver(clock)
        var wakes = 0
        observer.addObserver(onWake: { wakes += 1 })

        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.screensDidWakeNotification, object: nil
        )
        clock.now += 5
        DistributedNotificationCenter.default().post(
            name: Notification.Name("com.apple.screenIsUnlocked"), object: nil
        )
        // Dağıtılmış bildirim başka bir süreçten gelir; teslim çalışma döngüsünden geçer.
        RunLoop.current.run(until: .now + 0.3)

        XCTAssertGreaterThanOrEqual(wakes, 1, "Ekran uyanışı uyanış sayılmalı")
    }

    /// Tek bir uyanışta `didWake` + `screensDidWake` + `sessionDidBecomeActive`
    /// arka arkaya gelir; monitörler üç kez sökülüp takılmasın.
    @MainActor
    func testAyniUyanistakiBildirimlerTekOlayaIniyor() {
        let clock = TestClock()
        let observer = makeObserver(clock)
        observer.coalesceInterval = 1.0
        var wakes = 0
        observer.addObserver(onWake: { wakes += 1 })

        let center = NSWorkspace.shared.notificationCenter
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        clock.now += 0.2
        center.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        clock.now += 0.2
        center.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)

        XCTAssertEqual(wakes, 1)

        // Aralık geçtikten sonra gelen gerçekten yeni bir uyanıştır.
        clock.now += 2
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        XCTAssertEqual(wakes, 2)
    }

    @MainActor
    func testUykuBildirimiAyriKanaldanGelir() {
        let observer = makeObserver(TestClock())
        var sleeps = 0
        observer.addObserver(onWake: {}, onSleep: { sleeps += 1 })

        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.willSleepNotification, object: nil
        )

        XCTAssertEqual(sleeps, 1)
    }

    @MainActor
    func testAbonelikBirakilabilir() {
        let observer = makeObserver(TestClock())
        var wakes = 0
        let token = observer.addObserver(onWake: { wakes += 1 })

        observer.remove(token)
        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.didWakeNotification, object: nil
        )

        XCTAssertEqual(wakes, 0)
    }

    /// Kenar yakınlığı yoklamasının durma koşulu: imleç hiçbir zone'da değil.
    /// Eskiden koşul `isQuiescent` idi ve pinli bir panel varken durum hiç
    /// sakinleşmediği için yoklama 30 Hz'de sonsuza dek dönüyordu.
    @MainActor
    func testPinliPanelVarkenImlecCikincaZoneBosalir() {
        let zone = Zone(.top, .center)
        var state = ZoneHoverState()

        _ = state.pointerMoved(to: CGPoint(x: 100, y: 900), zone: zone, at: 0)
        _ = state.clicked(in: zone, at: 0.5)
        XCTAssertEqual(state.phase(for: zone), .pinned)
        XCTAssertEqual(state.currentZone, zone)

        _ = state.pointerMoved(to: CGPoint(x: 500, y: 400), zone: nil, at: 1.0)

        XCTAssertNil(state.currentZone, "İmleç zone'dan çıktı; yoklama durabilmeli")
        XCTAssertFalse(state.isQuiescent, "Pinli panel dururken durum sakinleşmez")
    }
}
