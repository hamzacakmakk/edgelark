#if DEBUG
import Foundation

/// Uçtan uca kenar testi için kanca (yalnız Debug).
///
/// Fareyi sentetik olayla sürmek Erişilebilirlik izni ister; terminalin ya da
/// geliştirme aracının bu izni çoğu zaman yoktur, Edgelark'ın vardır. TCC izni
/// "sorumlu süreç"e bağlar: Edgelark'ın başlattığı alt süreç Edgelark'ın iznini taşır.
/// `EDGELARK_EDGE_HARNESS` ortam değişkeni bir çalıştırılabilir dosyayı gösteriyorsa
/// açılıştan kısa süre sonra o dosya Edgelark'ın PID'iyle başlatılır
/// (bkz. `Scripts/edge-harness.swift`, `make edge-test`).
enum DebugHarness {
    static func launchIfRequested() {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["EDGELARK_EDGE_HARNESS"], !path.isEmpty else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = [String(ProcessInfo.processInfo.processIdentifier)]
            + (env["EDGELARK_EDGE_HARNESS_ARGS"]?.split(separator: " ").map(String.init) ?? [])
        if let out = env["EDGELARK_EDGE_HARNESS_OUT"] {
            FileManager.default.createFile(atPath: out, contents: nil)
            let handle = FileHandle(forWritingAtPath: out)
            process.standardOutput = handle
            process.standardError = handle
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            do {
                try process.run()
                EdgelarkLog.app.notice("Edge test harness launched: \(path, privacy: .public)")
            } catch {
                EdgelarkLog.app.error("Couldn't launch edge test harness: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
#endif
