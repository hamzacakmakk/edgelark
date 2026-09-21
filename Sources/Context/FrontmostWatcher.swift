import AppKit
import ApplicationServices
import Foundation
import Observation

/// Ön plandaki uygulamanın anlık durumu.
public nonisolated struct FrontmostSnapshot: Sendable, Equatable {
    /// Bundle kimliği — izin olmasa da her zaman okunabilir.
    public var bundleID: String?
    /// Uygulamanın görünen adı.
    public var appName: String?
    /// Süreç kimliği; terminal çalışma dizini yoklamasında kullanılır.
    public var processID: pid_t
    /// Odaklı pencerenin başlığı. Erişilebilirlik izni yoksa `nil`.
    public var windowTitle: String?
    /// Başlık okunabiliyor mu? (İzin durumu — kullanıcıya açıklamak için.)
    public var accessibilityAvailable: Bool

    public init(
        bundleID: String? = nil,
        appName: String? = nil,
        processID: pid_t = 0,
        windowTitle: String? = nil,
        accessibilityAvailable: Bool = false
    ) {
        self.bundleID = bundleID
        self.appName = appName
        self.processID = processID
        self.windowTitle = windowTitle
        self.accessibilityAvailable = accessibilityAvailable
    }
}

/// Ön plandaki uygulamayı ve odaklı pencere başlığını izler.
///
/// Uygulama değişimi `NSWorkspace.shared.notificationCenter` üzerinden
/// (`didActivateApplicationNotification`), başlık değişimi Erişilebilirlik API'siyle
/// (`AXObserver` + `kAXFocusedWindowChangedNotification` /
/// `kAXTitleChangedNotification`) izlenir.
///
/// Yoklama (polling) yalnız **son çare**dir: gözlemci kurulamadığında devreye girer
/// ve 2 saniyeden sık çalışmaz.
///
/// Erişilebilirlik izni yoksa çökmez; yalnız bundle kimliği ve uygulama adıyla
/// çalışmaya devam eder ve bunu bir kez günlüğe yazar.
///
/// Kaynaklar `stop()` ile bırakılır — `deinit` MainActor yalıtımlı olmadığı için
/// temizlik `deinit`'te yapılamaz.
@Observable
public final class FrontmostWatcher {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    /// Son yayımlanan durum.
    public private(set) var snapshot: FrontmostSnapshot?

    /// Durum değiştiğinde çağrılır. `ContextEngine` buraya bağlanır.
    @ObservationIgnored
    public var onChange: ((FrontmostSnapshot) -> Void)?

    @ObservationIgnored private var workspaceObservers: [any NSObjectProtocol] = []
    @ObservationIgnored private var axObserver: AXObserver?
    @ObservationIgnored private var observedPID: pid_t?
    @ObservationIgnored private var observedApplication: AXUIElement?
    @ObservationIgnored private var observedWindow: AXUIElement?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var didLogMissingPermission = false
    @ObservationIgnored private var isRunning = false

    /// Son çare yoklama aralığı. 2 sn'den sık olmaz.
    @ObservationIgnored private let pollInterval: TimeInterval

    public init(pollInterval: TimeInterval = 2.0) {
        self.pollInterval = max(2.0, pollInterval)
    }

    /// İzlemeyi başlatır ve mevcut durumu hemen yayımlar.
    public func start() {
        guard !isRunning else { return }
        isRunning = true

        let center = NSWorkspace.shared.notificationCenter
        let names: [Notification.Name] = [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
        ]
        for name in names {
            let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleFrontmostChange()
                }
            }
            workspaceObservers.append(observer)
        }

        if !AccessibilityPermission.isTrusted {
            logMissingPermissionOnce()
        }
        handleFrontmostChange()
    }

    /// İzlemeyi durdurur.
    public func stop() {
        guard isRunning else { return }
        isRunning = false
        let center = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            center.removeObserver(observer)
        }
        workspaceObservers.removeAll()
        stopPolling()
        detachAXObserver()
    }

    /// Durumu elle tazeler — izin sonradan verildiğinde `ContextEngine` çağırır.
    public func refresh() {
        handleFrontmostChange()
    }

    // MARK: - Ön plan değişimi

    private func handleFrontmostChange() {
        guard let app = NSWorkspace.shared.frontmostApplication else {
            publish(FrontmostSnapshot(accessibilityAvailable: AccessibilityPermission.isTrusted))
            return
        }

        let pid = app.processIdentifier
        if observedPID != pid {
            detachAXObserver()
            attachAXObserver(pid: pid)
        }

        publishSnapshot(for: app)
    }

    private func publishSnapshot(for app: NSRunningApplication) {
        let trusted = AccessibilityPermission.isTrusted
        if !trusted { logMissingPermissionOnce() }

        let snapshot = FrontmostSnapshot(
            bundleID: app.bundleIdentifier,
            appName: app.localizedName,
            processID: app.processIdentifier,
            windowTitle: trusted ? Self.focusedWindowTitle(pid: app.processIdentifier) : nil,
            accessibilityAvailable: trusted
        )
        publish(snapshot)
    }

    private func publish(_ new: FrontmostSnapshot) {
        guard snapshot != new else { return }
        snapshot = new
        onChange?(new)
    }

    private func logMissingPermissionOnce() {
        guard !didLogMissingPermission else { return }
        didLogMissingPermission = true
        PerchLog.context.notice(
            "Erişilebilirlik izni yok — bağlam yalnız uygulama kimliğiyle sınırlı çalışıyor"
        )
    }

    // MARK: - Erişilebilirlik

    /// Verilen sürecin odaklı pencere başlığını okur.
    ///
    /// İzin yoksa veya pencere yoksa `nil`. Yanıt vermeyen uygulamalar arayüzü
    /// kilitlemesin diye mesajlaşma zaman aşımı kısa tutulur.
    public nonisolated static func focusedWindowTitle(pid: pid_t) -> String? {
        guard AXIsProcessTrusted(), pid > 0 else { return nil }
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.25)
        guard let window = focusedWindow(of: application) else { return nil }
        return title(of: window)
    }

    /// Uygulamanın odaklı (yoksa ana) penceresi.
    nonisolated static func focusedWindow(of application: AXUIElement) -> AXUIElement? {
        for attribute in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(application, attribute as CFString, &value) == .success,
                  let value else { continue }
            guard CFGetTypeID(value) == AXUIElementGetTypeID() else { continue }
            // swiftlint:disable:next force_cast
            return (value as! AXUIElement)
        }
        return nil
    }

    /// Bir AX elemanının başlığı.
    nonisolated static func title(of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &value) == .success,
              let title = value as? String else { return nil }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func attachAXObserver(pid: pid_t) {
        observedPID = pid
        guard AccessibilityPermission.isTrusted, pid > 0 else {
            stopPolling()
            return
        }

        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.25)
        observedApplication = application

        var observer: AXObserver?
        let created = AXObserverCreate(pid, perchAXObserverCallback, &observer)
        guard created == .success, let observer else {
            PerchLog.context.debug("AXObserver kurulamadı (pid \(pid, privacy: .public)) — yoklamaya düşülüyor")
            startPolling()
            return
        }

        axObserver = observer
        let context = Unmanaged.passUnretained(self).toOpaque()
        var attached = false
        for notification in [
            kAXFocusedWindowChangedNotification,
            kAXMainWindowChangedNotification,
            kAXWindowMiniaturizedNotification,
            kAXTitleChangedNotification,
        ] {
            let result = AXObserverAddNotification(observer, application, notification as CFString, context)
            if result == .success { attached = true }
        }

        CFRunLoopAddSource(
            CFRunLoopGetMain(),
            AXObserverGetRunLoopSource(observer),
            .defaultMode
        )

        observeFocusedWindowTitle()

        if attached {
            stopPolling()
        } else {
            // Uygulama hiç bildirim kabul etmedi (bazı Electron ve oyun kabukları).
            PerchLog.context.debug("AX bildirimi eklenemedi (pid \(pid, privacy: .public)) — yoklamaya düşülüyor")
            startPolling()
        }
    }

    /// Başlık bildirimini odaklı pencereye bağlar. Odak penceresi değiştikçe
    /// yeniden bağlanır — çoğu uygulama `kAXTitleChanged`'i pencereden yayar.
    private func observeFocusedWindowTitle() {
        guard let observer = axObserver, let application = observedApplication else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()

        if let previous = observedWindow {
            AXObserverRemoveNotification(observer, previous, kAXTitleChangedNotification as CFString)
        }
        guard let window = Self.focusedWindow(of: application) else {
            observedWindow = nil
            return
        }
        observedWindow = window
        AXObserverAddNotification(observer, window, kAXTitleChangedNotification as CFString, context)
    }

    private func detachAXObserver() {
        if let observer = axObserver {
            if let application = observedApplication {
                for notification in [
                    kAXFocusedWindowChangedNotification,
                    kAXMainWindowChangedNotification,
                    kAXWindowMiniaturizedNotification,
                    kAXTitleChangedNotification,
                ] {
                    AXObserverRemoveNotification(observer, application, notification as CFString)
                }
            }
            if let window = observedWindow {
                AXObserverRemoveNotification(observer, window, kAXTitleChangedNotification as CFString)
            }
            CFRunLoopRemoveSource(
                CFRunLoopGetMain(),
                AXObserverGetRunLoopSource(observer),
                .defaultMode
            )
        }
        axObserver = nil
        observedApplication = nil
        observedWindow = nil
        observedPID = nil
    }

    /// AX bildirimi geldi: odak penceresi değişmiş olabilir, başlığı yeniden oku.
    fileprivate func axNotificationFired() {
        observeFocusedWindowTitle()
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        publishSnapshot(for: app)
    }

    // MARK: - Son çare: yoklama

    private func startPolling() {
        guard pollTask == nil else { return }
        let interval = pollInterval
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled, let self else { return }
                guard let app = NSWorkspace.shared.frontmostApplication else { continue }
                self.publishSnapshot(for: app)
            }
        }
    }

    private func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }
}

/// `AXObserver` C geri çağırması.
///
/// Çalışma döngüsü kaynağı ana döngüye eklendiği için bu fonksiyon ana iş
/// parçacığında çalışır; `MainActor.assumeIsolated` bu yüzden güvenlidir.
private nonisolated func perchAXObserverCallback(
    _ observer: AXObserver,
    _ element: AXUIElement,
    _ notification: CFString,
    _ context: UnsafeMutableRawPointer?
) {
    guard let context else { return }
    let watcher = Unmanaged<FrontmostWatcher>.fromOpaque(context).takeUnretainedValue()
    MainActor.assumeIsolated {
        watcher.axNotificationFired()
    }
}
