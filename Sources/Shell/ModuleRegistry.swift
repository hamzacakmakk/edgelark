import Foundation
import Observation

/// Modül kaydı ve zone yerleşimi.
///
/// Shell hangi modülün ne yaptığını bilmez; yalnız hangi zone'da hangi modülün
/// oturduğunu bilir. İlk kurulumda modüller `preferredZones` sırasına göre boş
/// zone'lara yerleştirilir, sonrasında yerleşim kullanıcıya aittir ve
/// `UserDefaults`'ta `[Zone.id: ModuleID]` olarak saklanır.
@MainActor
@Observable
public final class ModuleRegistry {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    /// Yerleşimin saklandığı `UserDefaults` anahtarı.
    nonisolated public static let assignmentsDefaultsKey = "edgelark.shell.zoneAssignments"

    /// Kayıtlı modüller.
    public private(set) var modules: [ModuleID: any WorkspaceModule] = [:]

    /// Zone kimliğinden modül kimliğine yerleşim tablosu.
    public private(set) var assignments: [String: ModuleID] = [:]

    /// En son yayınlanan bağlam. Sonradan kaydolan modüller bunu hemen alır.
    public private(set) var context: WorkContext = .unknown

    /// Bir zone'un modülü değiştiğinde çağrılır (panel içeriğini tazelemek için).
    public var onAssignmentChange: ((Zone) -> Void)?

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        loadAssignments()
    }

    // MARK: - Kayıt

    /// Bir modülü kaydeder ve yerleşimi yoksa `preferredZones`'a göre yerleştirir.
    public func register(_ module: any WorkspaceModule) {
        let id = type(of: module).id
        modules[id] = module
        module.contextDidChange(context)
        placeIfNeeded(id, preferred: module.preferredZones)
    }

    /// Birden fazla modülü sırayla kaydeder.
    public func register(_ newModules: [any WorkspaceModule]) {
        for module in newModules { register(module) }
    }

    /// Modülü kayıttan düşürür ve bağlı olduğu zone'u boşaltır.
    public func unregister(_ id: ModuleID) {
        modules[id] = nil
        for (zoneID, assigned) in assignments where assigned == id {
            assignments[zoneID] = nil
            if let zone = Self.zone(forID: zoneID) { onAssignmentChange?(zone) }
        }
        persistAssignments()
    }

    // MARK: - Yerleşim

    /// Zone'da oturan modül.
    public func module(for zone: Zone) -> (any WorkspaceModule)? {
        guard let id = assignments[zone.id] else { return nil }
        // Kullanıcının kapattığı modül zone'unu korur ama panel üretmez;
        // yeniden açınca aynı yere döner.
        guard EdgelarkSettings.shared.isModuleEnabled(id) else { return nil }
        return modules[id]
    }

    /// Modül açılıp kapandığında Shell'in o zone'u tazelemesi için çağrılır.
    public func moduleAvailabilityDidChange(_ id: ModuleID) {
        guard let zone = zone(for: id) else { return }
        onAssignmentChange?(zone)
    }

    /// Modülün oturduğu zone.
    public func zone(for id: ModuleID) -> Zone? {
        guard let zoneID = assignments.first(where: { $0.value == id })?.key else { return nil }
        return Self.zone(forID: zoneID)
    }

    /// Bir zone'a modül atar. `nil` verilirse zone boşaltılır. Modül başka bir
    /// zone'da oturuyorsa oradan taşınır — bir modül aynı anda tek zone'da durur.
    public func assign(_ id: ModuleID?, to zone: Zone) {
        var touched: Set<String> = [zone.id]
        if let id {
            for (zoneID, assigned) in assignments where assigned == id && zoneID != zone.id {
                assignments[zoneID] = nil
                touched.insert(zoneID)
            }
        }
        assignments[zone.id] = id
        persistAssignments()
        for zoneID in touched {
            if let changed = Self.zone(forID: zoneID) { onAssignmentChange?(changed) }
        }
    }

    /// Tüm yerleşimi siler ve kayıtlı modülleri `preferredZones`'a göre yeniden dağıtır.
    public func resetLayout() {
        let previous = assignments
        assignments.removeAll()
        for (id, module) in modules.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            placeIfNeeded(id, preferred: module.preferredZones, persist: false)
        }
        persistAssignments()
        for zoneID in Set(previous.keys).union(assignments.keys) {
            if let zone = Self.zone(forID: zoneID) { onAssignmentChange?(zone) }
        }
    }

    /// Yerleşimi olan zone'lar.
    public var occupiedZones: [Zone] {
        Zone.all.filter { assignments[$0.id] != nil }
    }

    // MARK: - Bağlam yayını

    /// Kullanıcı başka bir projeye geçti. Tüm kayıtlı modüllere yayılır.
    public func contextDidChange(_ context: WorkContext) {
        guard context != self.context else { return }
        self.context = context
        for module in modules.values {
            module.contextDidChange(context)
        }
        EdgelarkLog.shell.debug(
            "Context broadcast: \(context.project?.name ?? "—", privacy: .public)"
        )
    }

    /// Bir modüle komut gönderir.
    public func handle(_ intent: ModuleIntent, for id: ModuleID) async {
        guard let module = modules[id] else { return }
        await module.handle(intent)
    }

    // MARK: - Kalıcılık

    private func placeIfNeeded(_ id: ModuleID, preferred: [Zone], persist: Bool = true) {
        guard !assignments.values.contains(id) else { return }
        let candidates = preferred + Zone.all
        guard let zone = candidates.first(where: { assignments[$0.id] == nil }) else {
            EdgelarkLog.shell.notice("No free zone left, couldn't place \(id.rawValue, privacy: .public)")
            return
        }
        assignments[zone.id] = id
        if persist { persistAssignments() }
        onAssignmentChange?(zone)
    }

    private func loadAssignments() {
        guard let raw = defaults.dictionary(forKey: Self.assignmentsDefaultsKey) as? [String: String] else {
            return
        }
        let valid = Set(Zone.all.map(\.id))
        assignments = raw.reduce(into: [:]) { result, entry in
            guard valid.contains(entry.key) else { return }
            result[entry.key] = ModuleID(entry.value)
        }
    }

    private func persistAssignments() {
        let raw = assignments.mapValues(\.rawValue)
        defaults.set(raw, forKey: Self.assignmentsDefaultsKey)
    }

    private static func zone(forID id: String) -> Zone? {
        Zone.all.first { $0.id == id }
    }
}
