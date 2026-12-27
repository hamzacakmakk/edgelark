import AppKit
import Foundation
import Synchronization

// MARK: - Sonuç tipleri

/// Bir script çalıştırmasının döndürdüğü değer.
///
/// `NSAppleEventDescriptor` `Sendable` değildir; kuyrukta okunup burada düz
/// değerlere çevrilir. Metin dönen scriptler `text`, görsel dönenler `data` kullanır.
nonisolated public struct AppleScriptValue: Sendable, Equatable {
    /// Sonucun metin hâli (`stringValue`). Metne çevrilemiyorsa `nil`.
    public var text: String?
    /// Sonucun ham baytları (`data`). Artwork gibi ikili sonuçlar için.
    public var data: Data?

    public init(text: String? = nil, data: Data? = nil) {
        self.text = text
        self.data = data
    }
}

/// Script çalıştırmasının başarısızlık nedenleri. AppleEvent hata kodlarından
/// ``classify(code:message:)`` ile türetilir.
nonisolated public enum AppleScriptFailure: Error, Sendable, Equatable {
    /// Script derlenemedi (sözdizimi ya da sözlük çözümlenemedi).
    case compileFailed(String)
    /// Edgelark tarafındaki 2 sn sınır ya da AppleEvent zaman aşımı (`-1712`).
    case timeout
    /// Automation izni reddedildi (`-1743`, `errAEEventNotPermitted`).
    case automationDenied
    /// Hedef uygulama çalışmıyor (`-600`, `-609`).
    case targetNotRunning
    /// İstenen nesne yok (`-1728`) — ör. parça yükleyince "current track".
    case noSuchObject
    /// Diğer script hataları.
    case scriptError(code: Int, message: String)

    /// AppleEvent hata kodunu anlamlı duruma çevirir.
    public static func classify(code: Int, message: String) -> AppleScriptFailure {
        switch code {
        case -1743: .automationDenied
        case -600, -609: .targetNotRunning
        case -1712: .timeout
        case -1728: .noSuchObject
        default: .scriptError(code: code, message: message)
        }
    }
}

/// Çalıştırma sonucu: değer ya da hata.
nonisolated public enum AppleScriptOutcome: Sendable {
    case success(AppleScriptValue)
    case failure(AppleScriptFailure)
}

// MARK: - Runner

/// MainActor dışında çalışan, derlenmiş script önbellekli, zaman aşımlı
/// AppleScript çalıştırıcı.
///
/// - Scriptler kendi seri kuyruğunda yürür; AppleEvent gönderimi Swift Concurrency
///   havuzundaki bir iş parçacığını ya da MainActor'ı asla bloklamaz.
/// - Aynı kaynak metni bir kez derlenir, sonra tekrar kullanılır (`NSAppleScript`
///   derlemesi pahalıdır: hedef uygulamanın sözlüğü çözümlenir).
/// - Her çağrı Edgelark tarafında `timeout` ile sınırlanır. Uygulama askıdaysa ya da
///   Automation diyaloğu bekliyorsa çağıran taraf `.timeout` alır ve arayüz
///   donmaz. Çağıranı zaman aşımıyla dönmüş bir iş sırası geldiğinde **hiç
///   çalıştırılmaz**: bayat yoklamalar birikip uygulamayı yeniden uyandırmaz.
/// - Hedef uygulama verilirse (`targetBundleID`) iş sırası geldiğinde süreç
///   listesine yeniden bakılır; uygulama bu arada kapandıysa AppleEvent gitmez —
///   `tell application id` kapanmış uygulamayı yeniden başlatırdı.
/// - Yoklamalar (`coalescing: true`) aynı script yoldayken yeniden kuyruğa
///   girmez. Kullanıcı komutları kuyruktaki yoklamaların önüne geçer.
///
/// Seri kuyruk bilinçli: aynı anda iki script gönderilirse ikincisi bekler,
/// hedef uygulama AppleEvent yağmuruna tutulmaz.
nonisolated public final class AppleScriptRunner: Sendable {
    /// Uygulama genelinde paylaşılan örnek.
    public static let shared = AppleScriptRunner()

    /// Varsayılan üst sınır. `PLAN.md` gereği 2 saniye.
    public static let defaultTimeout: Duration = .seconds(2)

    private let queue: DispatchQueue

    /// Derlenmiş scriptler. **Yalnız `queue` üzerinde** okunur ve yazılır;
    /// `NSAppleScript` iş parçacığı güvenli değildir.
    nonisolated(unsafe) private var compiled: [String: NSAppleScript] = [:]

    /// Bekleyen işler ve yoldaki birleştirilebilir scriptler.
    private let pending = Mutex(PendingJobs())

    public init(label: String = "com.hamzacakmak.edgelark.media.applescript") {
        queue = DispatchQueue(label: label, qos: .userInitiated)
    }

    /// Scripti arka planda çalıştırır.
    ///
    /// - Parameters:
    ///   - source: AppleScript kaynak metni. Aynı metin tekrar gelirse derlenmiş hâli kullanılır.
    ///   - timeout: Edgelark tarafındaki üst sınır; aşılırsa `.failure(.timeout)` döner.
    ///   - targetBundleID: Scriptin konuştuğu uygulama. Verilirse çalıştırmadan hemen
    ///     önce çalışıp çalışmadığına bakılır; çalışmıyorsa `.targetNotRunning`.
    ///   - coalescing: Yoklama gibi tekrarlanan işler için `true`: aynı script hâlâ
    ///     yoldaysa yenisi kuyruğa girmez, hemen `.timeout` döner. Bu işler kuyrukta
    ///     kullanıcı komutlarının arkasında kalır.
    public func run(
        _ source: String,
        timeout: Duration = AppleScriptRunner.defaultTimeout,
        targetBundleID: String? = nil,
        coalescing: Bool = false
    ) async -> AppleScriptOutcome {
        let gate = ContinuationGate()
        return await withCheckedContinuation { continuation in
            gate.install(continuation)
            let job = Job(source: source, targetBundleID: targetBundleID, coalescing: coalescing, gate: gate)
            let accepted = pending.withLock { state -> Bool in
                if coalescing {
                    guard !state.coalescingInFlight.contains(source) else { return false }
                    state.coalescingInFlight.insert(source)
                    state.background.append(job)
                } else {
                    state.foreground.append(job)
                }
                return true
            }
            guard accepted else {
                // Aynı yoklama hâlâ yanıt bekliyor: uygulama meşgul, üstüne yığma.
                gate.resume(with: .failure(.timeout))
                return
            }
            queue.async { [self] in
                self.drainOne()
            }
            Task {
                try? await Task.sleep(for: timeout)
                gate.resume(with: .failure(.timeout))
            }
        }
    }

    /// Önbelleği boşaltır (hedef uygulama güncellenince sözlük değişmiş olabilir).
    public func invalidateCache() {
        queue.async { [self] in
            self.compiled.removeAll()
        }
    }

    // MARK: Kuyruk tarafı

    /// Kuyruktan bir iş alır ve çalıştırır. Her `run` bir `drainOne` ekler, her
    /// `drainOne` bir iş tüketir; sıra yalnız öncelik için değişir (önce komutlar).
    /// Yalnız `queue` üzerinde çağrılır.
    private func drainOne() {
        let next = pending.withLock { state -> Job? in
            if !state.foreground.isEmpty { return state.foreground.removeFirst() }
            if !state.background.isEmpty { return state.background.removeFirst() }
            return nil
        }
        guard let job = next else { return }
        defer {
            if job.coalescing {
                pending.withLock { _ = $0.coalescingInFlight.remove(job.source) }
            }
        }
        // Çağıran çoktan zaman aşımıyla döndü: sonuç atılacak, AppleEvent gönderme.
        guard job.gate.isWaiting else { return }
        if let target = job.targetBundleID,
           NSRunningApplication.runningApplications(withBundleIdentifier: target).isEmpty {
            job.gate.resume(with: .failure(.targetNotRunning))
            return
        }
        job.gate.resume(with: executeSynchronously(job.source))
    }

    /// Senkron çalıştırma. Yalnız `queue` üzerinde çağrılır.
    private func executeSynchronously(_ source: String) -> AppleScriptOutcome {
        let script: NSAppleScript
        if let cached = compiled[source] {
            script = cached
        } else {
            guard let fresh = NSAppleScript(source: source) else {
                return .failure(.compileFailed(String(localized: "Source text is empty")))
            }
            var compileError: NSDictionary?
            guard fresh.compileAndReturnError(&compileError) else {
                let failure = Self.failure(from: compileError)
                if case .scriptError(_, let message) = failure {
                    return .failure(.compileFailed(message))
                }
                return .failure(failure)
            }
            compiled[source] = fresh
            script = fresh
        }

        var executeError: NSDictionary?
        let descriptor = script.executeAndReturnError(&executeError)
        if let executeError {
            return .failure(Self.failure(from: executeError))
        }
        return .success(AppleScriptValue(text: descriptor.stringValue, data: descriptor.data))
    }

    private static func failure(from error: NSDictionary?) -> AppleScriptFailure {
        let code = (error?[NSAppleScript.errorNumber] as? Int) ?? 0
        let message = (error?[NSAppleScript.errorMessage] as? String)
            ?? (error?[NSAppleScript.errorBriefMessage] as? String)
            ?? String(localized: "Unknown AppleScript error")
        return AppleScriptFailure.classify(code: code, message: message)
    }
}

// MARK: - Bekleyen işler

/// Kuyruğa alınmış tek script.
nonisolated private struct Job: Sendable {
    let source: String
    let targetBundleID: String?
    let coalescing: Bool
    let gate: ContinuationGate
}

/// `AppleScriptRunner`'ın kilit arkasındaki iş listesi.
nonisolated private struct PendingJobs: Sendable {
    /// Kullanıcı komutları; önce bunlar çalışır.
    var foreground: [Job] = []
    /// Yoklamalar ve kapak çekimi.
    var background: [Job] = []
    /// Kuyrukta ya da çalışmakta olan birleştirilebilir scriptlerin kaynakları.
    var coalescingInFlight: Set<String> = []
}

// MARK: - Continuation kapısı

/// Bir continuation'ı **tek bir kez** sürdürür. Kuyruk ve zaman aşımı görevi
/// yarışır; ilk gelen kazanır, ikincisi sessizce yok sayılır.
nonisolated private final class ContinuationGate: Sendable {
    private let slot = Mutex<CheckedContinuation<AppleScriptOutcome, Never>?>(nil)

    func install(_ continuation: CheckedContinuation<AppleScriptOutcome, Never>) {
        slot.withLock { $0 = continuation }
    }

    /// Çağıran hâlâ sonucu bekliyor mu? (Zaman aşımı kazandıysa `false`.)
    var isWaiting: Bool {
        slot.withLock { $0 != nil }
    }

    func resume(with outcome: AppleScriptOutcome) {
        let continuation = slot.withLock { slot -> CheckedContinuation<AppleScriptOutcome, Never>? in
            let current = slot
            slot = nil
            return current
        }
        continuation?.resume(returning: outcome)
    }
}
