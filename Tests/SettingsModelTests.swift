import Foundation
import SwiftUI
import XCTest

@testable import Edgelark

// MARK: - Sahte modüller

// Tüm sahte sınıflar açık `deinit {}` taşır ve model kuran testler `async`tir:
// varsayılan MainActor izolasyonunda açık deinit'i olmayan bir sınıf, görev
// bağlamı dışında serbest bırakılınca `swift_task_deinitOnExecutor` yoluna girer ve
// macOS 26.0 çalışma zamanında `malloc` hatasıyla çöker. `ModuleRegistry` ve
// `EdgelarkSettings` bu durumda olduğu için onları üreten testler bir Task içinde
// (yani `async`) koşar; kendi sahtelerimiz açık deinit ile düz yolu kullanır.

/// `ModuleRegistry.resetLayout()` yalnız kayıtlı modülleri dağıtır; bu yüzden
/// testlerde `preferredZones`'u belli üç sahte modül kaydedilir.
@Observable
private final class StubNotesModule: WorkspaceModule {
    static let id = ModuleID.notes
    let title = "Notlar"
    let symbolName = "note.text"
    let preferredZones = [Zone(.leading, .center)]
    var peekView: AnyView { AnyView(EmptyView()) }
    var expandedView: AnyView { AnyView(EmptyView()) }
    func contextDidChange(_ context: WorkContext) {}
    deinit {}
}

@Observable
private final class StubHUDModule: WorkspaceModule {
    static let id = ModuleID.agentHUD
    let title = "Agent'lar"
    let symbolName = "circle.hexagongrid"
    let preferredZones = [Zone(.top, .center)]
    var peekView: AnyView { AnyView(EmptyView()) }
    var expandedView: AnyView { AnyView(EmptyView()) }
    func contextDidChange(_ context: WorkContext) {}
    deinit {}
}

@Observable
private final class StubShelfModule: WorkspaceModule {
    static let id = ModuleID.shelf
    let title = "Raf"
    let symbolName = "tray"
    let preferredZones = [Zone(.trailing, .center)]
    var peekView: AnyView { AnyView(EmptyView()) }
    var expandedView: AnyView { AnyView(EmptyView()) }
    func contextDidChange(_ context: WorkContext) {}
    deinit {}
}

// MARK: - Sahte sistem kaynakları

private final class StubLoginItem: LoginItemController {
    var status: LaunchAtLoginStatus = .notRegistered
    var failure: (any Error)?

    deinit {}

    func register() throws {
        if let failure { throw failure }
        status = .enabled
    }

    func unregister() throws {
        if let failure { throw failure }
        status = .notRegistered
    }
}

private final class StubPermissionProbe: PermissionProbe {
    var accessibility = false
    var notifications: NotificationPermissionStatus = .notDetermined
    var automation: [AutomationTarget: AutomationPermissionStatus] = [:]
    var requestCount = 0

    deinit {}

    func accessibilityGranted() -> Bool { accessibility }
    func notificationStatus() async -> NotificationPermissionStatus { notifications }
    func requestNotifications() async -> NotificationPermissionStatus {
        requestCount += 1
        notifications = .authorized
        return notifications
    }
    func automationStatus(for target: AutomationTarget) async -> AutomationPermissionStatus {
        automation[target] ?? .notDetermined
    }
}

private struct StubError: LocalizedError {
    var errorDescription: String? { "kayıt başarısız" }
}

// MARK: - Testler

/// Ayarlar modelinin zone atama / yer değiştirme, modül açma-kapama ve
/// süre sınırları mantığı. Sınıf `nonisolated`, üyeler `@MainActor`
/// (`XCTestCase` başlatıcıları nonisolated olduğu için) ve `async`
/// (dosyanın başındaki deinit notu).
nonisolated final class SettingsModelTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "com.hamzacakmak.edgelark.tests.settings.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    private let leading = Zone(.leading, .center)
    private let trailing = Zone(.trailing, .center)
    private let top = Zone(.top, .center)
    private let bottom = Zone(.bottom, .center)

    /// Üç sahte modül kayıtlı, yerleşim `preferredZones`'a göre yapılmış model.
    @MainActor
    private func makeModel(
        loginItem: StubLoginItem = StubLoginItem(),
        probe: StubPermissionProbe = StubPermissionProbe()
    ) -> (SettingsModel, ModuleRegistry, EdgelarkSettings) {
        let registry = ModuleRegistry(defaults: defaults)
        let modules: [any WorkspaceModule] = [StubNotesModule(), StubHUDModule(), StubShelfModule()]
        registry.register(modules)
        let settings = EdgelarkSettings(defaults: defaults)
        let model = SettingsModel(
            registry: registry,
            settings: settings,
            moduleDescriptors: modules.map(ModuleDescriptor.init),
            agentHUDPreferences: AgentHUDPreferences(defaults: defaults),
            loginItem: loginItem,
            permissionProbe: probe
        )
        return (model, registry, settings)
    }

    // MARK: Modül özeti

    @MainActor
    func testDescriptorsReadOnlyIdentityTitleAndSymbol() async {
        let (model, _, _) = makeModel()
        XCTAssertEqual(model.modules.map(\.id), [.notes, .agentHUD, .shelf])
        XCTAssertEqual(model.descriptor(for: .notes)?.title, "Notlar")
        XCTAssertEqual(model.descriptor(for: .shelf)?.symbolName, "tray")
        XCTAssertNil(model.descriptor(for: .radar))
    }

    // MARK: Zone atama

    @MainActor
    func testInitialLayoutFollowsPreferredZones() async {
        let (model, _, _) = makeModel()
        XCTAssertEqual(model.moduleID(in: leading), .notes)
        XCTAssertEqual(model.moduleID(in: top), .agentHUD)
        XCTAssertEqual(model.moduleID(in: trailing), .shelf)
        XCTAssertNil(model.moduleID(in: bottom))
    }

    @MainActor
    func testAssignMovesModuleOutOfPreviousZone() async {
        let (model, _, _) = makeModel()
        model.assign(.notes, to: bottom)
        XCTAssertEqual(model.moduleID(in: bottom), .notes)
        XCTAssertNil(model.moduleID(in: leading), "Bir modül aynı anda tek zone'da durur")
        XCTAssertEqual(model.zone(for: .notes), bottom)
    }

    @MainActor
    func testAssignNilEmptiesZone() async {
        let (model, _, _) = makeModel()
        model.assign(nil, to: leading)
        XCTAssertNil(model.moduleID(in: leading))
        XCTAssertNil(model.zone(for: .notes))
    }

    @MainActor
    func testAssignOverwritesOccupiedZone() async {
        let (model, _, _) = makeModel()
        model.assign(.shelf, to: leading)
        XCTAssertEqual(model.moduleID(in: leading), .shelf)
        XCTAssertNil(model.moduleID(in: trailing), "Raf eski yerinden ayrıldı")
        XCTAssertNil(model.zone(for: .notes), "Ezilen modül yerleşimsiz kalır; takas için move kullanılır")
    }

    @MainActor
    func testAssignRejectsUnknownModule() async {
        let (model, _, _) = makeModel()
        model.assign(.radar, to: bottom)
        XCTAssertNil(model.moduleID(in: bottom))
    }

    @MainActor
    func testAssignmentPersistsToDefaults() async {
        let (model, _, _) = makeModel()
        model.assign(.notes, to: bottom)
        let raw = defaults.dictionary(forKey: ModuleRegistry.assignmentsDefaultsKey) as? [String: String]
        XCTAssertEqual(raw?[bottom.id], ModuleID.notes.rawValue)
        XCTAssertNil(raw?[leading.id])
    }

    // MARK: Yer değiştirme

    @MainActor
    func testMoveToEmptyZoneRelocates() async {
        let (model, _, _) = makeModel()
        XCTAssertTrue(model.move(.notes, to: bottom))
        XCTAssertEqual(model.moduleID(in: bottom), .notes)
        XCTAssertNil(model.moduleID(in: leading))
    }

    @MainActor
    func testMoveToOccupiedZoneSwaps() async {
        let (model, _, _) = makeModel()
        XCTAssertTrue(model.move(.notes, to: trailing))
        XCTAssertEqual(model.moduleID(in: trailing), .notes)
        XCTAssertEqual(model.moduleID(in: leading), .shelf, "Yerinden edilen modül kaynağa geçer")
        XCTAssertEqual(model.moduleID(in: top), .agentHUD, "Üçüncü modüle dokunulmaz")
    }

    @MainActor
    func testMoveToSameZoneIsNoOp() async {
        let (model, _, _) = makeModel()
        XCTAssertFalse(model.move(.notes, to: leading))
        XCTAssertEqual(model.moduleID(in: leading), .notes)
    }

    @MainActor
    func testMoveUnknownModuleIsRejected() async {
        let (model, _, _) = makeModel()
        XCTAssertFalse(model.move(.radar, to: bottom))
        XCTAssertNil(model.moduleID(in: bottom))
    }

    @MainActor
    func testResetLayoutRestoresPreferredZones() async {
        let (model, _, _) = makeModel()
        model.move(.notes, to: trailing)
        model.assign(.agentHUD, to: bottom)
        model.resetLayout()
        XCTAssertEqual(model.moduleID(in: leading), .notes)
        XCTAssertEqual(model.moduleID(in: top), .agentHUD)
        XCTAssertEqual(model.moduleID(in: trailing), .shelf)
        XCTAssertNil(model.moduleID(in: bottom))
    }

    // MARK: Modül açma / kapama

    @MainActor
    func testModulesAreEnabledByDefault() async {
        let (model, _, settings) = makeModel()
        XCTAssertTrue(model.isModuleEnabled(.notes))
        XCTAssertTrue(settings.disabledModules.isEmpty)
    }

    @MainActor
    func testDisablingModuleNotifiesAndPersists() async {
        let (model, _, settings) = makeModel()
        var events: [(ModuleID, Bool)] = []
        model.onModuleToggle = { events.append(($0, $1)) }

        model.setModule(.notes, enabled: false)
        XCTAssertFalse(model.isModuleEnabled(.notes))
        XCTAssertEqual(settings.disabledModules, [.notes])
        XCTAssertEqual(defaults.stringArray(forKey: EdgelarkDefaultsKeys.disabledModules.name), ["notes"])
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.0, .notes)
        XCTAssertEqual(events.first?.1, false)

        model.setModule(.notes, enabled: true)
        XCTAssertTrue(model.isModuleEnabled(.notes))
        XCTAssertTrue(settings.disabledModules.isEmpty)
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events.last?.1, true)
    }

    @MainActor
    func testTogglingToSameStateDoesNotNotify() async {
        let (model, _, _) = makeModel()
        var count = 0
        model.onModuleToggle = { _, _ in count += 1 }
        model.setModule(.notes, enabled: true)
        XCTAssertEqual(count, 0)
    }

    @MainActor
    func testDisabledModuleKeepsItsZone() async {
        let (model, _, _) = makeModel()
        model.setModule(.notes, enabled: false)
        XCTAssertEqual(model.moduleID(in: leading), .notes, "Kapatmak yerleşimi bozmaz")
    }

    // MARK: Süre sınırları

    @MainActor
    func testDefaultTuningMatchesShellDefaults() async {
        let (model, _, settings) = makeModel()
        XCTAssertEqual(settings.hoverTuning, .default)
        XCTAssertEqual(model.tuning.hover, .default)
        XCTAssertEqual(model.tuning.revealHoldDuration, 8)
        XCTAssertTrue(model.usesDefaultTuning)
    }

    @MainActor
    func testTuningValuesAreClampedToRanges() async {
        let (model, _, _) = makeModel()
        model.peekDelay = 5
        model.expandDelay = -1
        model.graceInterval = 100
        model.revealHoldDuration = 0.5
        XCTAssertEqual(model.peekDelay, EdgelarkSettings.hoverPeekDelayRange.upperBound)
        XCTAssertEqual(model.expandDelay, EdgelarkSettings.hoverExpandDelayRange.lowerBound)
        XCTAssertEqual(model.graceInterval, EdgelarkSettings.hoverGraceIntervalRange.upperBound)
        XCTAssertEqual(model.revealHoldDuration, EdgelarkSettings.revealHoldDurationRange.lowerBound)
    }

    @MainActor
    func testTuningChangePublishesShellTuning() async {
        let (model, _, _) = makeModel()
        var received: [ShellTuning] = []
        model.onTuningChange = { received.append($0) }

        model.peekDelay = 0.2
        model.revealHoldDuration = 12

        XCTAssertEqual(received.count, 2)
        XCTAssertEqual(received.last?.hover.peekDelay ?? 0, 0.2, accuracy: 1e-9)
        XCTAssertEqual(received.last?.hover.expandDelay, ZoneHoverTuning.default.expandDelay)
        XCTAssertEqual(received.last?.hover.velocityThreshold, ZoneHoverTuning.default.velocityThreshold, "Hız koruması kullanıcıya açılmaz")
        XCTAssertEqual(received.last?.revealHoldDuration, 12)
        XCTAssertFalse(model.usesDefaultTuning)
    }

    @MainActor
    func testResetTuningRestoresDefaultsAndPublishes() async {
        let (model, _, _) = makeModel()
        model.peekDelay = 0.3
        model.graceInterval = 1.0
        var received: ShellTuning?
        model.onTuningChange = { received = $0 }

        model.resetTuning()

        XCTAssertTrue(model.usesDefaultTuning)
        XCTAssertEqual(received?.hover, .default)
        XCTAssertEqual(received?.revealHoldDuration, 8)
        XCTAssertNil(defaults.object(forKey: EdgelarkDefaultsKeys.hoverPeekDelay.name))
    }

    @MainActor
    func testStoredOutOfRangeValueIsClampedOnRead() async {
        defaults.set(99.0, forKey: EdgelarkDefaultsKeys.hoverPeekDelay.name)
        let (model, _, _) = makeModel()
        XCTAssertEqual(model.peekDelay, EdgelarkSettings.hoverPeekDelayRange.upperBound)
    }

    // MARK: Genel

    @MainActor
    func testHidingMenuBarIconNotifiesVisibility() async {
        let (model, _, settings) = makeModel()
        var visible: [Bool] = []
        model.onMenuBarIconVisibilityChange = { visible.append($0) }

        model.hidesMenuBarIcon = true
        model.hidesMenuBarIcon = true
        model.hidesMenuBarIcon = false

        XCTAssertEqual(visible, [false, true])
        XCTAssertFalse(settings.hidesMenuBarIcon)
    }

    @MainActor
    func testLaunchAtLoginReflectsControllerAndReportsErrors() async {
        let loginItem = StubLoginItem()
        let (model, _, _) = makeModel(loginItem: loginItem)
        model.refreshLaunchAtLogin()
        XCTAssertFalse(model.launchesAtLogin)

        model.setLaunchAtLogin(true)
        XCTAssertTrue(model.launchesAtLogin)
        XCTAssertNil(model.launchAtLoginError)

        loginItem.failure = StubError()
        model.setLaunchAtLogin(false)
        XCTAssertEqual(model.launchAtLoginError, "kayıt başarısız")
        XCTAssertTrue(model.launchesAtLogin, "Hata durumunda gerçek durum gösterilir")
    }

    @MainActor
    func testNotesDirectoryChangeNotifiesOnce() async {
        let (model, _, settings) = makeModel()
        var received: [URL] = []
        model.onNotesDirectoryChange = { received.append($0) }
        let target = URL(fileURLWithPath: "/tmp/edgelark-notes-test")

        model.setNotesDirectory(target)
        model.setNotesDirectory(target)

        XCTAssertEqual(received, [target.standardizedFileURL])
        XCTAssertEqual(settings.notesDirectory, target.standardizedFileURL)
        XCTAssertFalse(model.usesDefaultNotesDirectory)

        model.resetNotesDirectory()
        XCTAssertTrue(model.usesDefaultNotesDirectory)
        XCTAssertEqual(received.count, 2)
    }

    // MARK: İzinler

    @MainActor
    func testRefreshPermissionsReadsAllThree() async {
        let probe = StubPermissionProbe()
        probe.accessibility = true
        probe.notifications = .denied
        probe.automation = [.spotify: .granted]
        let (model, _, _) = makeModel(probe: probe)

        XCTAssertNil(model.permissions.refreshedAt)
        await model.refreshPermissions()

        XCTAssertTrue(model.permissions.accessibility)
        XCTAssertEqual(model.permissions.notifications, .denied)
        XCTAssertEqual(model.permissions.automation(for: .spotify), .granted)
        XCTAssertEqual(model.permissions.automation(for: .music), .notDetermined)
        XCTAssertNotNil(model.permissions.refreshedAt)
    }

    @MainActor
    func testRequestNotificationsUpdatesStatus() async {
        let probe = StubPermissionProbe()
        let (model, _, _) = makeModel(probe: probe)
        await model.requestNotifications()
        XCTAssertEqual(probe.requestCount, 1)
        XCTAssertEqual(model.permissions.notifications, .authorized)
    }

    // MARK: Onboarding

    @MainActor
    func testOnboardingFlagDefaultsToFalseAndPersists() async {
        let settings = EdgelarkSettings(defaults: defaults)
        XCTAssertFalse(settings.hasCompletedOnboarding)
        settings.hasCompletedOnboarding = true
        XCTAssertTrue(EdgelarkSettings(defaults: defaults).hasCompletedOnboarding)
    }

    @MainActor
    func testOnboardingStepsAdvanceInOrder() async {
        XCTAssertEqual(OnboardingStep.welcome.next, .accessibility)
        XCTAssertEqual(OnboardingStep.accessibility.next, .edges)
        XCTAssertEqual(OnboardingStep.edges.next, .ready)
        XCTAssertNil(OnboardingStep.ready.next)
        XCTAssertEqual(OnboardingStep.allCases.count, 4)
    }

    // MARK: Zone adları

    @MainActor
    func testEveryZoneHasAReadableTitle() async {
        for zone in Zone.all {
            XCTAssertFalse(zone.localizedTitle.isEmpty, zone.id)
        }
        XCTAssertEqual(Set(Zone.all.map(\.localizedTitle)).count, Zone.all.count, "Adlar benzersiz")
    }
}
