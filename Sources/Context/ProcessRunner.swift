import Foundation

/// MainActor dışında çalışan, zaman aşımlı harici komut çalıştırıcı.
///
/// Context Engine'in `git`, `ps` ve `lsof` çağrıları buradan geçer. Çalıştırma
/// kendi seri kuyruğunda yapılır; böylece Swift Concurrency'nin işbirlikçi
/// havuzundaki bir iş parçacığı bloklanmaz ve arayüz asla beklemez.
///
/// Gizlilik: yalnız komut çıktısı okunur. Hiçbir dosya içeriği okunmaz,
/// hiçbir veri ağa gitmez.
public nonisolated enum ProcessRunner {
    /// Bir komutun sonucu. `stdout` dışındaki her şey yok sayılır.
    public struct Output: Sendable, Equatable {
        /// Sürecin çıkış kodu.
        public var exitCode: Int32
        /// Standart çıktının UTF-8 metni.
        public var text: String
        /// Zaman aşımına uğrayıp öldürüldü mü?
        public var timedOut: Bool

        /// Çıktının güvenle kullanılabileceği durum.
        public var isUsable: Bool { exitCode == 0 && !timedOut }
    }

    /// Süreçlerin çalıştığı seri kuyruk. Bilinçli olarak tek kuyruk:
    /// bağlam çözümlemesi hiçbir zaman paralel onlarca süreç doğurmamalı.
    private static let queue = DispatchQueue(
        label: "com.hamzacakmak.perch.context.process",
        qos: .utility
    )

    /// Komutu arka planda çalıştırır ve çıktısını döndürür.
    ///
    /// - Parameters:
    ///   - executable: Çalıştırılabilir dosyanın tam yolu (`PATH` araması yapılmaz).
    ///   - arguments: Argümanlar.
    ///   - timeout: Saniye cinsinden üst sınır; aşılırsa süreç sonlandırılır.
    /// - Returns: Süreç hiç başlatılamadıysa `nil`.
    public static func run(
        _ executable: String,
        _ arguments: [String],
        timeout: TimeInterval = 1.5
    ) async -> Output? {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: runSynchronously(executable, arguments, timeout: timeout))
            }
        }
    }

    /// Senkron çalıştırma. MainActor'dan **asla** çağrılmaz.
    static func runSynchronously(
        _ executable: String,
        _ arguments: [String],
        timeout: TimeInterval
    ) -> Output? {
        guard FileManager.default.isExecutableFile(atPath: executable) else { return nil }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        let pipe = Pipe()
        process.standardOutput = pipe

        // Kullanıcının kabuk yapılandırmasına bağlı sürprizleri kapat:
        // pager açılmasın, kimlik sorulmasın, çıktı yerelleştirilmesin.
        var environment = ProcessInfo.processInfo.environment
        environment["GIT_OPTIONAL_LOCKS"] = "0"
        environment["GIT_PAGER"] = "cat"
        environment["GIT_TERMINAL_PROMPT"] = "0"
        environment["GIT_CONFIG_NOSYSTEM"] = "0"
        environment["LC_ALL"] = "C"
        process.environment = environment

        do {
            try process.run()
        } catch {
            // `git` kurulu değilse veya yol yanlışsa: sessizce vazgeç.
            return nil
        }

        let watchdog = TerminationWatchdog(process)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
            watchdog.terminate()
        }

        // Boruyu süreç bitmeden önce boşaltmak zorunludur; aksi halde büyük
        // çıktılarda (çok kirli bir depo) süreç boru dolduğunda kilitlenir.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.finish()

        return Output(
            exitCode: process.terminationStatus,
            text: String(data: data, encoding: .utf8) ?? "",
            timedOut: watchdog.didTimeOut
        )
    }
}

/// Zaman aşımında süreci sonlandıran küçük kilit korumalı sarmalayıcı.
///
/// `Process` `Sendable` değildir; erişim tek bir kilit arkasında toplandığı için
/// `@unchecked Sendable` burada güvenlidir.
private nonisolated final class TerminationWatchdog: @unchecked Sendable {
    private let lock = NSLock()
    private let process: Process
    private var finished = false
    private var timedOut = false

    init(_ process: Process) {
        self.process = process
    }

    /// Zaman aşımı geldi: süreç hâlâ koşuyorsa öldür.
    func terminate() {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return }
        timedOut = true
        if process.isRunning {
            process.terminate()
        }
    }

    /// Süreç normal bitti.
    func finish() {
        lock.lock()
        finished = true
        lock.unlock()
    }

    /// Zaman aşımına uğradı mı?
    var didTimeOut: Bool {
        lock.lock()
        defer { lock.unlock() }
        return timedOut
    }
}
