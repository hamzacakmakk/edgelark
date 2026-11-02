import CoreGraphics
import Foundation

/// Hover durum makinesinin ayarlanabilir eşikleri.
///
/// Değerler PLAN.md bölüm 2'deki jest tablosundan gelir. Tamamı ayarlanabilir
/// bırakıldı; his oturmazsa dokunulacak tek yer burasıdır.
public struct ZoneHoverTuning: Equatable, Sendable {
    /// İmleç zone'a girdikten kaç saniye sonra `.peek` gösterilir.
    public var peekDelay: TimeInterval
    /// `.peek` hâlinde kaç saniye daha durulursa `.expanded` olunur.
    public var expandDelay: TimeInterval
    /// İmleç çıktıktan sonra panelin kapanması için beklenen süre.
    public var graceInterval: TimeInterval
    /// İmleç hızının ölçüldüğü pencere (saniye).
    public var velocityWindow: TimeInterval
    /// Bu hızın (pt/s) üstünde tetikleme yapılmaz. Kenara doğru yavaşlayarak
    /// gitmek niyettir; kenardan hızla geçmek değil.
    public var velocityThreshold: CGFloat

    public init(
        peekDelay: TimeInterval = 0.120,
        expandDelay: TimeInterval = 0.250,
        graceInterval: TimeInterval = 0.400,
        velocityWindow: TimeInterval = 0.100,
        velocityThreshold: CGFloat = 1200
    ) {
        self.peekDelay = peekDelay
        self.expandDelay = expandDelay
        self.graceInterval = graceInterval
        self.velocityWindow = velocityWindow
        self.velocityThreshold = velocityThreshold
    }

    public static let `default` = ZoneHoverTuning()
}

/// Tek bir zone için uygulanacak faz değişimi.
public struct ZoneHoverChange: Equatable, Sendable {
    public let zone: Zone
    public let phase: PanelPhase

    public init(zone: Zone, phase: PanelPhase) {
        self.zone = zone
        self.phase = phase
    }
}

/// Durum makinesinin bir girdiye verdiği yanıt.
public struct ZoneHoverOutcome: Equatable, Sendable {
    /// Ekrana yansıtılacak faz değişimleri (sırayla uygulanır).
    public let changes: [ZoneHoverChange]
    /// Bir sonraki zamanlayıcı anı (durum makinesinin saat tabanında).
    /// `nil` ise bekleyen geçiş yoktur, zamanlayıcı kapatılabilir.
    public let nextDeadline: TimeInterval?

    public init(changes: [ZoneHoverChange] = [], nextDeadline: TimeInterval? = nil) {
        self.changes = changes
        self.nextDeadline = nextDeadline
    }

    /// Değişiklik yok, zamanlayıcı da gerekmiyor.
    public static let idle = ZoneHoverOutcome()
}

/// Kenar panellerinin hover durum makinesi.
///
/// Saf bir değer tipidir: AppKit'e, zamanlayıcıya veya ekrana bağımlı değildir.
/// Zaman dışarıdan verilir (`at time:`), dolayısıyla testlerde saat simüle edilerek
/// tüm geçişler deterministik biçimde doğrulanabilir. `ZoneManager` yalnız bu tipe
/// olay besler ve dönen `ZoneHoverOutcome`'ı panellere uygular.
///
/// Geçişler:
/// - imleç zone'a girdi → `peekDelay` sonra `.peek`
/// - `.peek` hâlinde `expandDelay` daha kaldı → `.expanded`
/// - imleç çıktı → `graceInterval` sonra `.hidden`
/// - tıklama → `.pinned`; tekrar tıklama → `.expanded`
/// - imleç hızı `velocityThreshold` üstündeyse sayaç hiç başlamaz
/// - aynı anda yalnız bir panel `.expanded` olabilir (pinlenmişler hariç)
public struct ZoneHoverState: Equatable, Sendable {
    /// Eşikler. Çalışma sırasında değiştirilebilir.
    public var tuning: ZoneHoverTuning

    /// Yalnız `.hidden` olmayan zone'lar tutulur.
    public private(set) var phases: [Zone: PanelPhase] = [:]

    private var hoveredZone: Zone?
    /// Peek sayacının başladığı an. İmleç hızlıysa `nil` kalır.
    private var armedAt: TimeInterval?
    /// `.peek` fazına geçilen an.
    private var peekAt: TimeInterval?
    /// Zone başına kapanma son tarihi.
    private var graceDeadlines: [Zone: TimeInterval] = [:]
    private var samples: [PointerSample] = []
    /// Kullanıcının üstündeyken kapattığı zone. İmleç oradan çıkana kadar yeniden
    /// tetiklenmez: Escape'e basıp fareyi oynatmayan kullanıcıya hareketsizlik
    /// kuralı (bkz. `resolve` adım 0) paneli 370 ms sonra geri açıyordu.
    private var suppressedZone: Zone?

    public init(tuning: ZoneHoverTuning = .default) {
        self.tuning = tuning
    }

    // MARK: - Sorgular

    /// Bir zone'un güncel fazı.
    public func phase(for zone: Zone) -> PanelPhase {
        phases[zone] ?? .hidden
    }

    /// İmlecin içinde bulunduğu zone.
    public var currentZone: Zone? { hoveredZone }

    /// Son ölçüm penceresindeki imleç hızı (pt/s). Ölçülemiyorsa 0.
    public var pointerSpeed: CGFloat { measuredSpeed() ?? 0 }

    /// Hiçbir panel görünmüyor, bekleyen geçiş de yok. `ZoneManager` bu durumda
    /// `mouseMoved` başına hiçbir iş yapmaz.
    public var isQuiescent: Bool {
        phases.isEmpty && hoveredZone == nil && graceDeadlines.isEmpty
    }

    /// Pinlenmiş zone'lar.
    public var pinnedZones: Set<Zone> {
        Set(phases.filter { $0.value == .pinned }.keys)
    }

    // MARK: - Girdiler

    /// Yalnız hız örneği kaydeder; faz hesabı yapmaz. İmleç hiçbir zone'a yakın
    /// değilken kullanılır — hız penceresi sıcak kalır ama iş yapılmaz.
    public mutating func observePointer(at location: CGPoint, time: TimeInterval) {
        record(location, time)
    }

    /// İmleç hareket etti. `zone` imlecin o an içinde olduğu zone'dur; açık bir
    /// panelin üstündeyken de o panelin zone'u verilir.
    public mutating func pointerMoved(
        to location: CGPoint,
        zone: Zone?,
        at time: TimeInterval
    ) -> ZoneHoverOutcome {
        record(location, time)
        let fast = isMovingFast()
        var changes: [ZoneHoverChange] = []

        if zone != hoveredZone {
            if let previous = hoveredZone {
                beginGrace(previous, at: time)
            }
            hoveredZone = zone
            armedAt = nil
            peekAt = nil
            suppressedZone = nil

            if let zone {
                graceDeadlines[zone] = nil
                switch phase(for: zone) {
                case .hidden:
                    // Hızlı geçişte sayaç başlamaz; imleç yavaşlayınca kurulur.
                    armedAt = fast ? nil : time
                case .peek:
                    peekAt = time
                case .expanded, .pinned:
                    break
                }
            }
        } else if let zone, phase(for: zone) == .hidden, zone != suppressedZone {
            if fast {
                armedAt = nil
            } else if armedAt == nil {
                armedAt = time
            }
        }

        resolve(at: time, into: &changes)
        return ZoneHoverOutcome(changes: changes, nextDeadline: nextDeadline())
    }

    /// Zamanlayıcı tiki. Süresi dolan geçişleri uygular.
    public mutating func advance(to time: TimeInterval) -> ZoneHoverOutcome {
        var changes: [ZoneHoverChange] = []
        resolve(at: time, into: &changes)
        return ZoneHoverOutcome(changes: changes, nextDeadline: nextDeadline())
    }

    /// Tıklama. Görünür bir panel pinlenir; pinliyken tekrar tıklanırsa
    /// `.expanded`'a düşer ve normal grace davranışına döner.
    /// - Parameter allowsUnpin: `false` ise pinli panel çözülmez. Açık panelin
    ///   gövdesine yapılan tıklamalar (modülün kendi etkileşimi) paneli kapatmasın diye
    ///   `ZoneManager` yalnız kenar şeridinden gelen tıklamalarda `true` geçer.
    public mutating func clicked(
        in zone: Zone?,
        at time: TimeInterval,
        allowsUnpin: Bool = true
    ) -> ZoneHoverOutcome {
        var changes: [ZoneHoverChange] = []
        if let zone {
            if phase(for: zone) == .pinned {
                guard allowsUnpin else {
                    return ZoneHoverOutcome(changes: [], nextDeadline: nextDeadline())
                }
                set(.expanded, for: zone, into: &changes)
                if hoveredZone != zone {
                    graceDeadlines[zone] = time + tuning.graceInterval
                }
            } else {
                pin(zone, into: &changes)
            }
        }
        resolve(at: time, into: &changes)
        return ZoneHoverOutcome(changes: changes, nextDeadline: nextDeadline())
    }

    /// Bir zone'u doğrudan aç (kısayol / komut paleti). Pinlenmiş sayılır,
    /// böylece imleç olmadan da açık kalır.
    public mutating func open(_ zone: Zone, at time: TimeInterval) -> ZoneHoverOutcome {
        var changes: [ZoneHoverChange] = []
        pin(zone, into: &changes)
        resolve(at: time, into: &changes)
        return ZoneHoverOutcome(changes: changes, nextDeadline: nextDeadline())
    }

    /// Bir zone'u imleçsiz, **pinlemeden** açar (agent bitti, dosya sürükleniyor).
    /// İmleç panelin üstünde değilse `duration` sonra kendiliğinden kapanır; imleç
    /// gelirse normal hover davranışı devralır. Pinli bir panele dokunmaz.
    public mutating func reveal(
        _ zone: Zone,
        at time: TimeInterval,
        holdFor duration: TimeInterval
    ) -> ZoneHoverOutcome {
        var changes: [ZoneHoverChange] = []
        // Kullanıcı başka bir açık panelin içindeyse ona dokunulmaz: modülün
        // kendiliğinden açılması (agent bitti, oturum başladı) "aynı anda tek
        // panel" kuralıyla o paneli kapatıyor, kullanıcının elinden alıyordu.
        if let hovered = hoveredZone, hovered != zone, phase(for: hovered).isOpen {
            return ZoneHoverOutcome(changes: [], nextDeadline: nextDeadline())
        }
        if phase(for: zone) != .pinned {
            expand(zone, into: &changes)
            if hoveredZone != zone {
                graceDeadlines[zone] = time + duration
            }
        }
        resolve(at: time, into: &changes)
        return ZoneHoverOutcome(changes: changes, nextDeadline: nextDeadline())
    }

    /// Pinli olmayan tüm panelleri kapat (panel dışına tıklama, Escape).
    public mutating func dismissUnpinned(at time: TimeInterval) -> ZoneHoverOutcome {
        var changes: [ZoneHoverChange] = []
        for zone in phases.keys.sorted(by: { $0.id < $1.id }) where phase(for: zone) != .pinned {
            graceDeadlines[zone] = nil
            set(.hidden, for: zone, into: &changes)
        }
        armedAt = nil
        peekAt = nil
        if let hoveredZone, phase(for: hoveredZone) == .hidden {
            suppressedZone = hoveredZone
        }
        resolve(at: time, into: &changes)
        return ZoneHoverOutcome(changes: changes, nextDeadline: nextDeadline())
    }

    /// Tek bir zone'u kapat (modülün kendi kapatma isteği, ör. Escape). Pinli olsa
    /// da kapanır; imleç hâlâ zone'un üstündeyse yeniden tetiklenmesin diye sayaçlar
    /// sıfırlanır — kullanıcı çıkıp tekrar girmeden panel geri gelmez.
    public mutating func dismiss(_ zone: Zone, at time: TimeInterval) -> ZoneHoverOutcome {
        var changes: [ZoneHoverChange] = []
        graceDeadlines[zone] = nil
        if hoveredZone == zone {
            armedAt = nil
            peekAt = nil
            suppressedZone = zone
        }
        set(.hidden, for: zone, into: &changes)
        resolve(at: time, into: &changes)
        return ZoneHoverOutcome(changes: changes, nextDeadline: nextDeadline())
    }

    /// Her şeyi kapat. Ekran yapılandırması değişince veya izleme durdurulunca
    /// çağrılır; pinlenmiş paneller de kapanır.
    public mutating func reset() -> ZoneHoverOutcome {
        var changes: [ZoneHoverChange] = []
        for zone in phases.keys.sorted(by: { $0.id < $1.id }) {
            changes.append(ZoneHoverChange(zone: zone, phase: .hidden))
        }
        phases.removeAll()
        graceDeadlines.removeAll()
        samples.removeAll()
        hoveredZone = nil
        armedAt = nil
        peekAt = nil
        suppressedZone = nil
        return ZoneHoverOutcome(changes: changes, nextDeadline: nil)
    }

    // MARK: - Geçiş çözümleme

    private mutating func resolve(at time: TimeInterval, into changes: inout [ZoneHoverChange]) {
        // 0. Hızlı girişte sayaç kurulmaz; ama imleç ekran kenarında DURUR ve yeni
        //    fare olayı gelmez. Hareketsizlik hız penceresi kadar sürdüyse imleç
        //    yavaşlamış demektir: sayaç, durduğu anın üstüne kurulur. Böylece kenara
        //    fırlatmak (sıcak köşe jesti) da çalışır, hızla geçip gitmek yine çalışmaz.
        if let zone = hoveredZone,
           zone != suppressedZone,
           armedAt == nil,
           phase(for: zone) == .hidden,
           let stillSince = stillnessStart(at: time) {
            armedAt = stillSince
        }

        // 1. Grace süresi dolanlar kapanır (pinlenmişler hariç).
        for (zone, deadline) in graceDeadlines.sorted(by: { $0.key.id < $1.key.id }) where deadline <= time {
            graceDeadlines[zone] = nil
            if phase(for: zone) != .pinned {
                set(.hidden, for: zone, into: &changes)
            }
        }

        // 2. Peek eşiği.
        if let zone = hoveredZone,
           let armed = armedAt,
           phase(for: zone) == .hidden,
           time - armed >= tuning.peekDelay {
            set(.peek, for: zone, into: &changes)
            // Eşiğin dolduğu an temel alınır; tik gecikmesi toplam süreyi kaydırmaz.
            peekAt = armed + tuning.peekDelay
            armedAt = nil
        }

        // 3. Expand eşiği.
        if let zone = hoveredZone,
           let peeked = peekAt,
           phase(for: zone) == .peek,
           time - peeked >= tuning.expandDelay {
            expand(zone, into: &changes)
            peekAt = nil
        }
    }

    /// İmleç en az `velocityWindow` boyunca hareketsizse, hareketsizliğin başladığı an.
    private func stillnessStart(at time: TimeInterval) -> TimeInterval? {
        guard let last = samples.last else { return nil }
        let stillSince = last.time + tuning.velocityWindow
        return time >= stillSince ? stillSince : nil
    }

    private func nextDeadline() -> TimeInterval? {
        var candidates: [TimeInterval] = Array(graceDeadlines.values)
        if let zone = hoveredZone {
            if let armed = armedAt, phase(for: zone) == .hidden {
                candidates.append(armed + tuning.peekDelay)
            } else if armedAt == nil, phase(for: zone) == .hidden, zone != suppressedZone,
                      let last = samples.last {
                // Hızlı giriş: hareketsizlik penceresi dolunca yeniden değerlendir.
                candidates.append(last.time + tuning.velocityWindow)
            }
            if let peeked = peekAt, phase(for: zone) == .peek {
                candidates.append(peeked + tuning.expandDelay)
            }
        }
        return candidates.min()
    }

    private mutating func beginGrace(_ zone: Zone, at time: TimeInterval) {
        switch phase(for: zone) {
        case .hidden, .pinned:
            break
        case .peek, .expanded:
            graceDeadlines[zone] = time + tuning.graceInterval
        }
    }

    private mutating func expand(_ zone: Zone, into changes: inout [ZoneHoverChange]) {
        if suppressedZone == zone { suppressedZone = nil }
        demoteOtherExpanded(except: zone, into: &changes)
        set(.expanded, for: zone, into: &changes)
    }

    private mutating func pin(_ zone: Zone, into changes: inout [ZoneHoverChange]) {
        if suppressedZone == zone { suppressedZone = nil }
        demoteOtherExpanded(except: zone, into: &changes)
        graceDeadlines[zone] = nil
        if hoveredZone == zone {
            armedAt = nil
            peekAt = nil
        }
        set(.pinned, for: zone, into: &changes)
    }

    /// Aynı anda yalnız bir panel `.expanded` olabilir; pinlenmişlere dokunulmaz.
    private mutating func demoteOtherExpanded(except zone: Zone, into changes: inout [ZoneHoverChange]) {
        let snapshot = phases
        for (other, phase) in snapshot.sorted(by: { $0.key.id < $1.key.id })
        where other != zone && phase == .expanded {
            graceDeadlines[other] = nil
            set(.hidden, for: other, into: &changes)
        }
    }

    private mutating func set(_ phase: PanelPhase, for zone: Zone, into changes: inout [ZoneHoverChange]) {
        guard self.phase(for: zone) != phase else { return }
        if phase == .hidden {
            phases[zone] = nil
        } else {
            phases[zone] = phase
        }
        changes.append(ZoneHoverChange(zone: zone, phase: phase))
    }

    // MARK: - Hız ölçümü

    private struct PointerSample: Equatable, Sendable {
        let point: CGPoint
        let time: TimeInterval
    }

    private mutating func record(_ point: CGPoint, _ time: TimeInterval) {
        samples.append(PointerSample(point: point, time: time))
        let cutoff = time - tuning.velocityWindow
        // Pencere dışındakiler atılır ama hız ölçülebilsin diye en az iki örnek kalır.
        while samples.count > 2, let first = samples.first, first.time < cutoff {
            samples.removeFirst()
        }
        if samples.count > 64 {
            samples.removeFirst(samples.count - 64)
        }
    }

    private func measuredSpeed() -> CGFloat? {
        guard samples.count >= 2 else { return nil }
        let elapsed = samples[samples.count - 1].time - samples[0].time
        guard elapsed > 0 else { return nil }
        var distance: CGFloat = 0
        for index in 1..<samples.count {
            let a = samples[index - 1].point
            let b = samples[index].point
            distance += hypot(b.x - a.x, b.y - a.y)
        }
        return distance / CGFloat(elapsed)
    }

    private func isMovingFast() -> Bool {
        guard let speed = measuredSpeed() else { return false }
        return speed > tuning.velocityThreshold
    }
}
