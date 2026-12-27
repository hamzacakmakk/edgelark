import XCTest

@testable import Edgelark

/// Sağlayıcı görünürlük kuralı: veri üretmeyen (kurulu olmayan / giriş yapılmamış)
/// sağlayıcı kendiliğinden görünmez; kullanıcı seçimi kalıcıdır ve kuralı ezer.
nonisolated final class AgentHUDVisibilityTests: XCTestCase {
    private func snapshot(_ id: ProviderID, _ status: ProviderStatus, sessions: [AgentSession] = []) -> ProviderSnapshot {
        ProviderSnapshot(providerID: id, fidelity: .derived, status: status, sessions: sessions)
    }

    @MainActor
    func testOnlyProvidersWithDataAreShownByDefault() {
        XCTAssertTrue(AgentHUDModule.producesData(snapshot(.claudeCode, .ok)))
        XCTAssertTrue(AgentHUDModule.producesData(snapshot(.codex, .stale(since: .now))))
        XCTAssertFalse(AgentHUDModule.producesData(snapshot(.cursor, .needsAuth)))
        XCTAssertFalse(AgentHUDModule.producesData(snapshot(.copilot, .error("gh yok"))))
    }

    @MainActor
    func testProviderWithSessionsIsShownEvenWithoutLimits() {
        let session = AgentSession(
            id: "s1", providerID: .claudeCode, title: "edgelark", projectPath: "/tmp/edgelark",
            startedAt: .now, updatedAt: .now, state: .running
        )
        XCTAssertTrue(AgentHUDModule.producesData(snapshot(.claudeCode, .needsAuth, sessions: [session])))
    }

    @MainActor
    func testUserChoicePersistsAndOverridesRule() {
        let suite = "edgelark.tests.hud.visibility.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = AgentHUDPreferences(defaults: defaults)

        XCTAssertTrue(prefs.hiddenProviders.isEmpty)
        prefs.hiddenProviders = ["claude-code"]
        prefs.pinnedProviders = ["cursor"]

        let reloaded = AgentHUDPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.hiddenProviders, ["claude-code"])
        XCTAssertEqual(reloaded.pinnedProviders, ["cursor"])
    }
}
