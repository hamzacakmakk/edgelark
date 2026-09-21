import AppKit
import ApplicationServices
import Foundation
import Observation

/// Context Engine'in ihtiyaç duyduğu Erişilebilirlik (Accessibility) izni.
///
/// İzin yoksa Perch çökmez, yalnız **körleşir**: `NSWorkspace` üzerinden ön plandaki
/// uygulamanın bundle kimliğini ve adını görmeye devam eder, pencere başlığını
/// okuyamaz. Bu durumda proje çözümlemesi yalnız terminal çalışma dizini ve son
/// bilinen proje üzerinden yürür.
///
/// Not: Shell iş kolunda `AccessibilityPermission.swift` de bulunabilir; birleştirmede
/// bu iki tip tekilleştirilecek.
public nonisolated enum ContextPermission: Sendable {
    /// Şu an Erişilebilirlik API'si kullanılabilir mi? Diyalog **göstermez**.
    public static var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    /// İzni denetler.
    ///
    /// - Parameter prompt: `true` ise sistem izin diyaloğu bir kez gösterilir.
    ///   Onboarding dışında `false` geçilmelidir — PLAN.md bölüm 5, madde 10:
    ///   toplu izin duvarı yok.
    @discardableResult
    public static func check(prompt: Bool = false) -> Bool {
        // `kAXTrustedCheckOptionPrompt` SDK'da `var` olarak tanımlı ve Swift 6'da
        // eşzamanlılık-güvenli sayılmıyor; anahtarın değeri sabittir, doğrudan yazılır.
        let options = ["AXTrustedCheckOptionPrompt": prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// Sistem Ayarları > Gizlilik ve Güvenlik > Erişilebilirlik bölmesini açar.
    @MainActor
    public static func openSystemSettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        ) else { return }
        NSWorkspace.shared.open(url)
    }
}

/// Erişilebilirlik izninin durumunu izleyen gözlemci.
///
/// macOS izin verildiğinde bildirim yayınlamaz; tek güvenilir yol yoklamadır.
/// Bu yüzden **yalnız izin yokken** 2 saniyede bir denetlenir, izin verildiği anda
/// yoklama durur ve `onGranted` bir kez çağrılır.
@Observable
public final class ContextPermissionWatcher {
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
        self.isTrusted = ContextPermission.isTrusted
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
        PerchLog.context.notice("Erişilebilirlik izni yok — izin yoklaması başladı")
    }

    /// Yoklamayı durdurur.
    public func stop() {
        pollTask?.cancel()
        pollTask = nil
    }

    private func poll() {
        guard ContextPermission.isTrusted else { return }
        isTrusted = true
        stop()
        PerchLog.context.notice("Erişilebilirlik izni verildi — pencere başlığı okuma açıldı")
        onGranted?()
    }
}
