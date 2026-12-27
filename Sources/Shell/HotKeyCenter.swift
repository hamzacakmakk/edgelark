import AppKit
import Carbon.HIToolbox

/// Global kısayolların kaydedildiği tek yer.
///
/// Carbon'un `RegisterEventHotKey`'i kullanılır. Neden `NSEvent` global monitörü
/// değil: global monitör Erişilebilirlik izni ister, olayı **yutamaz** (kısayol
/// ön plandaki uygulamaya da gider) ve uykudan dönüşte sessizce ölür. Carbon
/// kısayolları izin gerektirmez, olayı sahiplenir ve sistem tarafından yönetilir.
/// Apple bu API'yi hâlâ kaldırmadı; Shortcut kaydeden hemen her Mac uygulaması
/// (Raycast, Alfred, Rectangle) aynısını yapıyor.
///
/// Çakışma: macOS'un ya da başka bir uygulamanın kaptığı bir bileşim
/// `RegisterEventHotKey` tarafından reddedilir; `register` `false` döner ve
/// Ayarlar bunu kullanıcıya söyler.
@MainActor
public final class HotKeyCenter {
    /// Uygulama genelinde paylaşılan örnek.
    public static let shared = HotKeyCenter()

    private struct Entry {
        let ref: EventHotKeyRef
        let shortcut: EdgelarkShortcut
        let handler: () -> Void
    }

    /// `'PRCH'` — kısayollarımızın Carbon imzası.
    private static let signature: OSType = 0x5052_4348

    private var entries: [UInt32: Entry] = [:]
    private var actionIDs: [String: UInt32] = [:]
    private var nextID: UInt32 = 1
    private var eventHandler: EventHandlerRef?

    public init() {}

    deinit {
        MainActor.assumeIsolated {
            unregisterAll()
            if let eventHandler { RemoveEventHandler(eventHandler) }
        }
    }

    /// Kayıtlı kısayollar (eylem anahtarı → bileşim). Ayarlar bunu gösterir.
    public var registered: [String: EdgelarkShortcut] {
        var result: [String: EdgelarkShortcut] = [:]
        for (key, id) in actionIDs {
            if let entry = entries[id] { result[key] = entry.shortcut }
        }
        return result
    }

    /// Bir eylemi kısayola bağlar. Aynı eylem için eski kayıt önce silinir.
    /// - Returns: Sistem bileşimi verdiyse `true`; başka bir uygulama kapmışsa `false`.
    @discardableResult
    public func register(_ shortcut: EdgelarkShortcut, for key: String, handler: @escaping () -> Void) -> Bool {
        unregister(key)
        guard shortcut.isValid else { return false }
        installEventHandlerIfNeeded()

        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        let status = RegisterEventHotKey(
            UInt32(shortcut.keyCode),
            shortcut.carbonModifiers,
            hotKeyID,
            GetEventDispatcherTarget(),
            0,
            &ref
        )
        guard status == noErr, let ref else {
            EdgelarkLog.shell.notice(
                "Couldn't register shortcut (\(shortcut.displayString, privacy: .public)) — another app may be using it"
            )
            return false
        }
        entries[id] = Entry(ref: ref, shortcut: shortcut, handler: handler)
        actionIDs[key] = id
        return true
    }

    /// Eylemin kısayolunu bırakır.
    public func unregister(_ key: String) {
        guard let id = actionIDs.removeValue(forKey: key), let entry = entries.removeValue(forKey: id) else { return }
        UnregisterEventHotKey(entry.ref)
    }

    /// Tüm kısayolları bırakır.
    public func unregisterAll() {
        for entry in entries.values { UnregisterEventHotKey(entry.ref) }
        entries.removeAll()
        actionIDs.removeAll()
    }

    /// Carbon geri çağrısından gelir.
    fileprivate func fire(_ id: UInt32) {
        entries[id]?.handler()
    }

    private func installEventHandlerIfNeeded() {
        guard eventHandler == nil else { return }
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(
            GetEventDispatcherTarget(),
            edgelarkHotKeyEventHandler,
            1,
            &spec,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandler
        )
    }
}

/// Carbon geri çağrısı. `@convention(c)` olabilmesi için izolasyonsuz ve
/// yakalamasız; olay ana iş parçacığında teslim edilir.
private nonisolated func edgelarkHotKeyEventHandler(
    _ callRef: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )
    guard status == noErr, let userData else { return status }
    let id = hotKeyID.id
    // Ham işaretçi `Sendable` değil; izolasyon sınırını tam sayı olarak geçer.
    let center = UInt(bitPattern: userData)
    MainActor.assumeIsolated {
        guard let raw = UnsafeMutableRawPointer(bitPattern: center) else { return }
        Unmanaged<HotKeyCenter>.fromOpaque(raw).takeUnretainedValue().fire(id)
    }
    return noErr
}
