import AppKit
import ApplicationServices
import Foundation

/// Accessibility (Erişilebilirlik) izni akışı.
///
/// Global fare izleme ve ileride Context Engine'in pencere başlığı okuması bu izne
/// bağlıdır. İzin yoksa hiçbir şey çökmez: `ZoneManager` pasif kalır, kullanıcı izni
/// verdiği anda izleme kendiliğinden devreye girer.
///
/// PLAN.md bölüm 5, madde 10: izinler tek tek ve nedeni açıklanarak istenir —
/// toplu izin duvarı yok. Bu yüzden `requestPrompt()` yalnız kullanıcı açıkça
/// istediğinde çağrılmalıdır; uygulama açılışında sessizce `isTrusted` okunur.
nonisolated public enum AccessibilityPermission {
    /// Uygulama şu an güvenilir mi? Sistem diyaloğu göstermez.
    public static var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    /// `kAXTrustedCheckOptionPrompt` global bir `var` olduğu için Swift 6'da
    /// doğrudan okunamaz; değeri sabit olan anahtarı elle yazıyoruz.
    private static let promptOptionKey = "AXTrustedCheckOptionPrompt"

    /// İzni kontrol eder ve gerekiyorsa sistem diyaloğunu gösterir.
    /// - Parameter prompt: `true` ise macOS'un "İzin ver" diyaloğu açılır.
    /// - Returns: Çağrı anındaki güven durumu.
    @discardableResult
    public static func check(prompt: Bool) -> Bool {
        let options = [promptOptionKey: prompt]
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    /// Sistem Ayarları > Gizlilik ve Güvenlik > Erişilebilirlik panelini açar.
    @MainActor
    public static func openSystemSettings() {
        let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        )
        guard let url else { return }
        NSWorkspace.shared.open(url)
    }

    /// İzin verilene kadar belirli aralıklarla yoklar.
    ///
    /// Erişilebilirlik izni verildiğinde sistem bildirim yayınlamaz; tek güvenilir
    /// yol yoklamadır. İzin geldiğinde `onGranted` çağrılır ve yoklama durur.
    /// - Returns: Yoklamayı erken durdurmak için kullanılan iptal bloğu.
    @discardableResult
    @MainActor
    public static func waitForTrust(
        interval: TimeInterval = 1.5,
        onGranted: @escaping () -> Void
    ) -> () -> Void {
        if isTrusted {
            onGranted()
            return {}
        }
        let task = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                if Task.isCancelled { return }
                if isTrusted {
                    EdgelarkLog.shell.info("Accessibility access granted, starting edge tracking")
                    onGranted()
                    return
                }
            }
        }
        return { task.cancel() }
    }
}
