import Foundation
import Testing

@testable import Edgelark

/// Kenar şeridinin canlılık kuralı.
///
/// Şerit her zaman ekranda duruyor; ne zaman oynayacağı görsel bir tercih değil,
/// bir sözleşme. Kural saf bir fonksiyonda yaşıyor ki görünümü çalıştırmadan
/// doğrulanabilsin.
@Suite("Peek şeridi canlılığı")
struct PeekActivityTests {
    @Test("Koşan agent varsa ve tercih açıksa şerit canlanır")
    func runsWhenAgentRuns() {
        #expect(
            AgentHUDPeekActivity.resolve(hasRunningSession: true, livePeekEnabled: true) == .running
        )
    }

    @Test("Koşan agent yoksa şerit durur")
    func idleWhenNothingRuns() {
        #expect(
            AgentHUDPeekActivity.resolve(hasRunningSession: false, livePeekEnabled: true) == .idle
        )
    }

    /// Ayarlardaki anahtar gerçekten kapatabilmeli; "kapalı ama yine oynuyor"
    /// olmamalı.
    @Test("Tercih kapalıyken koşan agent olsa da şerit durur")
    func preferenceWins() {
        #expect(
            AgentHUDPeekActivity.resolve(hasRunningSession: true, livePeekEnabled: false) == .idle
        )
        #expect(
            AgentHUDPeekActivity.resolve(hasRunningSession: false, livePeekEnabled: false) == .idle
        )
    }

    /// Tercih varsayılanı açık; kullanıcı hiç dokunmadan görsün.
    @Test("Varsayılan açık")
    func defaultsToOn() {
        let suite = "edgelark.tests.peek.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = AgentHUDPreferences(defaults: defaults)
        #expect(preferences.showsLivePeek)
    }

    @Test("Tercih diske yazılır ve geri okunur")
    func preferenceRoundTrips() {
        let suite = "edgelark.tests.peek.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = AgentHUDPreferences(defaults: defaults)
        preferences.showsLivePeek = false
        #expect(!preferences.showsLivePeek)
        #expect(!AgentHUDPreferences(defaults: defaults).showsLivePeek)
    }
}
