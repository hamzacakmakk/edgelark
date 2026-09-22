import AppKit
import Foundation

/// Uyku / uyanma / ekran kilidi olaylarını tek yerden dağıtan gözlemci.
///
/// Neden gerekli: macOS uykuya girip döndüğünde — dizüstünün kapağını kapatıp
/// açmak dâhil — `NSEvent.addGlobalMonitorForEvents` ile kurulmuş monitörler
/// sessizce ölebiliyor. Uygulama ayakta kalır, süreç çalışır, ama fare olayı bir
/// daha hiç gelmez: kenar panelleri açılmaz, sürükleme algılanmaz. Tek çare
/// monitörleri uyanışta yeniden kurmaktır.
///
/// Dinlenen kaynaklar üç ayrı yerde yaşadığı için burada toplanır:
/// - `NSWorkspace.shared.notificationCenter` — sistem ve ekran uykusu, oturum
///   değişimi.
/// - `DistributedNotificationCenter` — ekran kilidi (`com.apple.screenIsLocked`).
/// - `NSApplication.didChangeScreenParametersNotification` `ScreenTopology`'de
///   ayrıca dinlenir; buraya karışmaz.
///
/// Aynı uyanışta birden çok bildirim gelir (ör. `didWake` + `screensDidWake` +
/// `screenIsUnlocked`); `coalesceInterval` içinde gelenler tek olay sayılır.
@MainActor
public final class SystemActivityObserver {
    /// Uygulama genelinde paylaşılan örnek.
    public static let shared = SystemActivityObserver()

    /// Bu aralıkta üst üste gelen uyanış bildirimleri tek olaya indirilir (s).
    public var coalesceInterval: TimeInterval = 1.0

    /// Abonelik tutamacı; `remove(_:)` ile bırakılır.
    public struct Token: Hashable, Sendable {
        fileprivate let value: Int
    }

    private struct Subscriber {
        let onWake: () -> Void
        let onSleep: () -> Void
    }

    private var subscribers: [Int: Subscriber] = [:]
    private var nextToken = 0
    private var observers: [any NSObjectProtocol] = []
    private var distributedObservers: [any NSObjectProtocol] = []
    private var lastWakeAt: TimeInterval = -.greatestFiniteMagnitude
    private let clock: @MainActor () -> TimeInterval

    public init(clock: @escaping @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.clock = clock
        installObservers()
    }

    deinit {
        MainActor.assumeIsolated {
            observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
            distributedObservers.forEach(DistributedNotificationCenter.default().removeObserver)
        }
    }

    /// Uyanış ve uyku geri çağrılarını kaydeder.
    @discardableResult
    public func addObserver(
        onWake: @escaping () -> Void,
        onSleep: @escaping () -> Void = {}
    ) -> Token {
        nextToken += 1
        subscribers[nextToken] = Subscriber(onWake: onWake, onSleep: onSleep)
        return Token(value: nextToken)
    }

    /// Aboneliği bırakır.
    public func remove(_ token: Token) {
        subscribers[token.value] = nil
    }

    // MARK: - Dahili

    private func installObservers() {
        let workspace = NSWorkspace.shared.notificationCenter
        let wakeNames: [Notification.Name] = [
            NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidWakeNotification,
            NSWorkspace.sessionDidBecomeActiveNotification,
        ]
        let sleepNames: [Notification.Name] = [
            NSWorkspace.willSleepNotification,
            NSWorkspace.screensDidSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification,
        ]

        for name in wakeNames {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { [weak self] in self?.wake(source: name.rawValue) }
            })
        }
        for name in sleepNames {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { [weak self] in self?.sleep(source: name.rawValue) }
            })
        }

        // Ekran kilidi uykuya girmeden de olur (hemen kilitle, kapağı kapat-aç).
        let distributed = DistributedNotificationCenter.default()
        distributedObservers.append(distributed.addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { [weak self] in self?.wake(source: "screenIsUnlocked") }
        })
        distributedObservers.append(distributed.addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { [weak self] in self?.sleep(source: "screenIsLocked") }
        })
    }

    private func wake(source: String) {
        let now = clock()
        guard now - lastWakeAt >= coalesceInterval else { return }
        lastWakeAt = now
        PerchLog.shell.info("Sistem uyandı (\(source, privacy: .public)) — izleyiciler yenileniyor")
        for subscriber in subscribers.values {
            subscriber.onWake()
        }
    }

    private func sleep(source: String) {
        PerchLog.shell.debug("Sistem uykuya gidiyor (\(source, privacy: .public))")
        for subscriber in subscribers.values {
            subscriber.onSleep()
        }
    }
}
