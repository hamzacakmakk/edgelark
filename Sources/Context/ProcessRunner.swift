import Foundation

/// MainActor dışında çalışan, zaman aşımlı harici komut çalıştırıcı.
///
/// Context Engine'in `git`, `ps` ve `lsof` çağrıları buradan geçer. Çalıştırma
/// kendi seri kuyruğunda yapılır; böylece Swift Concurrency'nin işbirlikçi
/// havuzundaki bir iş parçacığı bloklanmaz ve arayüz asla beklemez.
///
/// Zaman aşımı kesindir: süreç önce `SIGTERM`, yanıt vermezse `SIGKILL` ile
/// sonlandırılır; boruyu açık tutan bir torun süreç olsa bile kuyruk en geç
/// `timeout + ~1 sn` sonra serbest kalır.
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

    /// Hangi seri kuyrukta çalışılacağı.
    public enum Lane: Sendable {
        /// Bağlam çözümlemesi (`git`, `ps`, `lsof`): sık, kısa.
        case context
        /// Kullanıcının başlattığı iş (`shortcuts run`): seyrek, uzun sürebilir.
        /// Bağlam kuyruğunu tıkamasın diye ayrı kuyrukta.
        case user
    }

    /// Süreçlerin çalıştığı seri kuyruk. Bilinçli olarak tek kuyruk:
    /// bağlam çözümlemesi hiçbir zaman paralel onlarca süreç doğurmamalı.
    private static let queue = DispatchQueue(
        label: "com.hamzacakmak.edgelark.context.process",
        qos: .utility
    )

    /// Kullanıcı işlerinin kuyruğu (bkz. ``Lane/user``).
    private static let userQueue = DispatchQueue(
        label: "com.hamzacakmak.edgelark.process.user",
        qos: .userInitiated
    )

    /// `SIGTERM`'den sonra `SIGKILL`'e kadar tanınan süre.
    static let terminationGrace: TimeInterval = 0.5
    /// Süreç bittikten sonra borunun kapanması için beklenen en uzun süre.
    /// Boruyu devralan bir torun süreç (ör. kabuk altında koşan `git`) bu süreyi
    /// aşarsa okuma bırakılır; kuyruk bekletilmez.
    static let drainGrace: TimeInterval = 0.5

    /// Komutu arka planda çalıştırır ve çıktısını döndürür.
    ///
    /// - Parameters:
    ///   - executable: Çalıştırılabilir dosyanın tam yolu (`PATH` araması yapılmaz).
    ///   - arguments: Argümanlar.
    ///   - timeout: Saniye cinsinden üst sınır; aşılırsa süreç sonlandırılır.
    ///   - lane: Hangi seri kuyrukta çalışılacağı.
    /// - Returns: Süreç hiç başlatılamadıysa `nil`.
    public static func run(
        _ executable: String,
        _ arguments: [String],
        timeout: TimeInterval = 1.5,
        lane: Lane = .context
    ) async -> Output? {
        let target = lane == .user ? userQueue : queue
        return await withCheckedContinuation { continuation in
            target.async {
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

        // `waitUntilExit()` yerine sinyal: SIGTERM'i yok sayan bir süreçte de
        // bekleme süreyle sınırlı kalır.
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }

        do {
            try process.run()
        } catch {
            // `git` kurulu değilse veya yol yanlışsa: sessizce vazgeç.
            return nil
        }

        // Boruyu süreç bitmeden önce boşaltmak zorunludur; aksi halde büyük
        // çıktılarda (çok kirli bir depo) süreç boru dolduğunda kilitlenir.
        // Okuma ayrı iş parçacığında: boru kapanmazsa bu kuyruk beklemez.
        let reader = PipeDrain(pipe.fileHandleForReading)
        reader.start()

        var timedOut = false
        if exited.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            process.terminate()
            if exited.wait(timeout: .now() + terminationGrace) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                _ = exited.wait(timeout: .now() + terminationGrace)
            }
        }

        let data = reader.wait(timeout: drainGrace) ?? Data()
        let exitCode: Int32 = process.isRunning ? -1 : process.terminationStatus

        return Output(
            exitCode: exitCode,
            text: String(data: data, encoding: .utf8) ?? "",
            timedOut: timedOut
        )
    }
}

/// Boruyu arka planda sonuna kadar okuyan küçük yardımcı.
///
/// Okuma `readDataToEndOfFile` ile bloklayarak yapılır ama çağıran yalnız
/// ``wait(timeout:)`` kadar bekler. Süre dolarsa okuyucu bırakılır; boru
/// kapandığında (son yazan süreç çıktığında) kendiliğinden biter.
/// Durum tek kilit arkasında; `@unchecked Sendable` bu yüzden güvenli.
private nonisolated final class PipeDrain: @unchecked Sendable {
    private let handle: FileHandle
    private let done = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var data: Data?

    init(_ handle: FileHandle) {
        self.handle = handle
    }

    func start() {
        DispatchQueue.global(qos: .utility).async { [self] in
            let read = handle.readDataToEndOfFile()
            lock.lock()
            data = read
            lock.unlock()
            done.signal()
        }
    }

    /// Okuma bittiyse veriyi döndürür; süre içinde bitmezse `nil`.
    func wait(timeout: TimeInterval) -> Data? {
        guard done.wait(timeout: .now() + timeout) == .success else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return data
    }
}
