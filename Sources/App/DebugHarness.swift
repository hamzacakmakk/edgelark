#if DEBUG
import Foundation

/// Uçtan uca kenar testi için kanca (yalnız Debug).
///
/// Fareyi sentetik olayla sürmek Erişilebilirlik izni ister; terminalin ya da
/// geliştirme aracının bu izni çoğu zaman yoktur, Perch'ün vardır. TCC izni
/// "sorumlu süreç"e bağlar: Perch'ün başlattığı alt süreç Perch'ün iznini taşır.
/// `PERCH_EDGE_HARNESS` ortam değişkeni bir çalıştırılabilir dosyayı gösteriyorsa
/// açılıştan kısa süre sonra o dosya Perch'ün PID'iyle başlatılır
/// (bkz. `Scripts/edge-harness.swift`, `make edge-test`).
enum DebugHarness {
    static func launchIfRequested() {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["PERCH_EDGE_HARNESS"], !path.isEmpty else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = [String(ProcessInfo.processInfo.processIdentifier)]
            + (env["PERCH_EDGE_HARNESS_ARGS"]?.split(separator: " ").map(String.init) ?? [])
        if let out = env["PERCH_EDGE_HARNESS_OUT"] {
            FileManager.default.createFile(atPath: out, contents: nil)
            let handle = FileHandle(forWritingAtPath: out)
            process.standardOutput = handle
            process.standardError = handle
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            do {
                try process.run()
                PerchLog.app.notice("Kenar test aracı başlatıldı: \(path, privacy: .public)")
            } catch {
                PerchLog.app.error("Kenar test aracı başlatılamadı: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
#endif
