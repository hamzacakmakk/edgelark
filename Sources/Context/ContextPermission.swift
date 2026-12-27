import AppKit
import ApplicationServices
import Foundation
import Observation

/// Erişilebilirlik izninin durumunu izleyen gözlemci.
///
/// macOS izin verildiğinde bildirim yayınlamaz; tek güvenilir yol yoklamadır.
/// Bu yüzden **yalnız izin yokken** 2 saniyede bir denetlenir, izin verildiği anda
/// yoklama durur ve `onGranted` bir kez çağrılır.
@Observable
public final class ContextPermissionWatcher {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    /// İznin son bilinen durumu.
    public private(set) var isTrusted: Bool

    /// İzin verildiğinde bir kez çağrılır — Context Engine kendini burada tazeler.
    @ObservationIgnored
    public var onGranted: (() -> Void)?

    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private let pollInterval: TimeInterval

    /// - Parameter pollInterval: İzin yokken denetim aralığı (saniye).
    public init(pollInterval: TimeInterval = 2.0) {
        self.pollInterval = pollInterval
        self.isTrusted = AccessibilityPermission.isTrusted
    }

    /// İzin yoksa yoklamayı başlatır. İzin zaten varsa hiçbir şey yapmaz.
    public func start() {
        guard !isTrusted, pollTask == nil else { return }
        let interval = pollInterval
        // Gözlemci serbest kalırsa döngü bir sonraki turda kendiliğinden biter.
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled, let self else { return }
                self.poll()
            }
        }
        EdgelarkLog.context.notice("No Accessibility access — polling for permission")
    }

    /// Yoklamayı durdurur.
    public func stop() {
        pollTask?.cancel()
        pollTask = nil
    }

    private func poll() {
        guard AccessibilityPermission.isTrusted else { return }
        isTrusted = true
        stop()
        EdgelarkLog.context.notice("Accessibility access granted — window title reading enabled")
        onGranted?()
    }
}
