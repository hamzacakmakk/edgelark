import Foundation
import SwiftUI
import Testing

@testable import Edgelark

// MARK: - Yardımcılar

private nonisolated var utcCalendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}

/// 2026-09-21 00:00:00 UTC + gün/saat/dakika.
private nonisolated func at(_ hour: Int, _ minute: Int = 0, day: Int = 0) -> Date {
    Date(timeIntervalSince1970: 1_789_948_800 + TimeInterval(day * 86_400 + hour * 3600 + minute * 60))
}

private nonisolated func event(
    _ id: String,
    _ title: String,
    _ start: Date,
    minutes: Int = 30,
    allDay: Bool = false
) -> CalendarEvent {
    CalendarEvent(
        eventIdentifier: id, title: title, start: start,
        end: start.addingTimeInterval(TimeInterval(minutes * 60)),
        isAllDay: allDay, calendarTitle: "İş"
    )
}

/// Boş durumun kullanıcıya görünen bütün metni.
private nonisolated func allText(_ content: EdgelarkEmptyStateContent) -> String {
    [
        content.title,
        content.description ?? "",
        content.status?.text ?? "",
        content.hint?.keys ?? "",
        content.hint?.text ?? "",
    ].joined(separator: " ")
}

/// Metin "izliyorum" diyor mu? Türkçe büyük İ yüzünden `lowercased()` güvenilmez;
/// iki yazım da elle aranır.
private nonisolated func claimsWatching(_ content: EdgelarkEmptyStateContent) -> Bool {
    let text = allText(content)
    return text.contains("İzliyor") || text.contains("izliyor")
}

// MARK: - Sözleşme

@Suite("Boş durum: yalan söylemez")
struct EmptyStateHonestyTests {
    /// Her modülün "izleyici kapalı" hâli. Listeye yeni modül girdikçe burası büyür.
    private var stoppedStates: [EdgelarkEmptyStateContent] {
        [
            ClipboardEmptyState.history(isWatching: false),
            ShelfEmptyState.empty(isWatchingScreenshots: false, capturesScreenshots: true),
            ShelfEmptyState.empty(isWatchingScreenshots: true, capturesScreenshots: false),
            ShelfEmptyState.empty(isWatchingScreenshots: false, capturesScreenshots: false),
            CalendarEmptyState.day(events: [], now: at(12), calendar: utcCalendar, isWatching: false),
            NowPlayingEmptyState.content(
                runningPlayers: [.spotify], installedPlayers: [.spotify], isWatching: false
            ),
            AgentHUDEmptyState.content(explicitlyHiddenCount: 0, isWatching: false),
            NotesEmptyState.emptyNote(hasFile: false),
            SessionEmptyState.idle(projectName: "edgelark", hasFocusShortcut: true),
        ]
    }

    /// Her modülün "izleyici açık" hâli.
    private var runningStates: [EdgelarkEmptyStateContent] {
        [
            ClipboardEmptyState.history(isWatching: true),
            ShelfEmptyState.empty(isWatchingScreenshots: true, capturesScreenshots: true),
            CalendarEmptyState.day(events: [], now: at(12), calendar: utcCalendar, isWatching: true),
            NowPlayingEmptyState.content(
                runningPlayers: [.spotify], installedPlayers: [.spotify], isWatching: true
            ),
            AgentHUDEmptyState.content(explicitlyHiddenCount: 0, isWatching: true),
            NotesEmptyState.emptyNote(hasFile: true),
        ]
    }

    @Test("İzleyici kapalıyken hiçbir modül canlı görünmez")
    func stoppedModulesAreNotLive() {
        for content in stoppedStates {
            #expect(content.status?.isLive != true, "canlı nokta yanıyor: \(content.title)")
        }
    }

    @Test("İzleyici kapalıyken hiçbir metin 'izliyor' demez")
    func stoppedModulesDoNotClaimWatching() {
        for content in stoppedStates {
            #expect(!claimsWatching(content), "yalan iddia: \(allText(content))")
        }
    }

    @Test("'İzliyor' yazan her metnin canlı noktası da yanar")
    func watchingClaimImpliesLiveDot() {
        for content in runningStates + stoppedStates where claimsWatching(content) {
            #expect(content.status?.isLive == true, "iddia var, nokta yok: \(content.title)")
        }
    }

    @Test("İzleyici açıkken modüller canlı ve başlıkları dolu")
    func runningModulesAreLive() {
        for content in runningStates {
            #expect(content.status?.isLive == true, "canlı değil: \(content.title)")
            #expect(!content.title.isEmpty)
            #expect(!content.symbol.isEmpty)
        }
    }
}

// MARK: - Pano

@Suite("Boş durum: Pano")
struct ClipboardEmptyStateTests {
    @Test("İzlerken ilk kopyayı bekler ve ⌘C'yi gösterir")
    func watching() {
        let content = ClipboardEmptyState.history(isWatching: true)
        #expect(content.title == "İlk kopyanı bekliyor")
        #expect(content.status == EdgelarkEmptyStateStatus("İzliyor", isLive: true))
        #expect(content.hint?.keys == "⌘C")
        #expect(content.hint?.text == "bir şey kopyala, buraya düşsün")
        // Tıklamanın ne yaptığı yazmalı: kullanıcı satıra basıp hiçbir şey olmadığını sanmasın.
        #expect(content.description?.contains("panoya geri konur") == true)
        #expect(content.description?.contains("⌘V") == true)
    }

    @Test("İzlemezken kopyalamaya çağırmaz")
    func stopped() {
        let content = ClipboardEmptyState.history(isWatching: false)
        #expect(content.title == "Pano izlenmiyor")
        #expect(content.status == EdgelarkEmptyStateStatus("İzleme kapalı", isLive: false))
        #expect(content.hint == nil)
        #expect(content.description?.contains("kaydedilmiyor") == true)
    }

    @Test("Arama sonuçsuzken sorguyu yazar, canlılık iddia etmez")
    func noResults() {
        let content = ClipboardEmptyState.noResults(query: "raf")
        #expect(content.title == "Sonuç yok")
        #expect(content.description == "“raf” ile eşleşen kopya yok.")
        #expect(content.status == nil)
        #expect(content.hint?.keys == "⎋")
    }
}

// MARK: - Raf

@Suite("Boş durum: Raf")
struct ShelfEmptyStateTests {
    @Test("İzleyici ve tercih birlikte açıkken ekran görüntüsü sözü verilir")
    func watchingAndEnabled() {
        let content = ShelfEmptyState.empty(isWatchingScreenshots: true, capturesScreenshots: true)
        #expect(content.status == EdgelarkEmptyStateStatus("Ekran görüntülerini izliyor", isLive: true))
        #expect(content.hint?.keys == "⌘⇧4")
        #expect(content.description?.contains("Dosya, bağlantı, metin ya da görsel") == true)
    }

    @Test("Tercih kapalıyken ekran görüntüsü sözü verilmez")
    func preferenceOff() {
        let content = ShelfEmptyState.empty(isWatchingScreenshots: true, capturesScreenshots: false)
        #expect(content.status == EdgelarkEmptyStateStatus("Ekran görüntüsü izleme kapalı", isLive: false))
        #expect(content.hint?.keys == "⌘⇧V")
        #expect(!allText(content).contains("⌘⇧4"))
    }

    @Test("Tercih açık ama izleyici kurulmamışken de söz verilmez")
    func watcherDown() {
        let content = ShelfEmptyState.empty(isWatchingScreenshots: false, capturesScreenshots: true)
        #expect(content.status?.isLive == false)
        #expect(!allText(content).contains("⌘⇧4"))
        // Bırakma davetiyesi her hâlde durur: raf sürükle-bırakla da çalışıyor.
        #expect(content.title == "Buraya sürükle")
    }
}

// MARK: - Takvim

@Suite("Boş durum: Takvim")
struct CalendarEmptyStateTests {
    private func content(_ events: [CalendarEvent], now: Date, isWatching: Bool = true) -> EdgelarkEmptyStateContent {
        CalendarEmptyState.day(events: events, now: now, calendar: utcCalendar, isWatching: isWatching)
    }

    @Test("Hiç toplantı yoksa gün boş, yarın da boş")
    func nothingAtAll() {
        let result = content([], now: at(12))
        #expect(result.title == "Bugün toplantı yok")
        #expect(result.description == "Yarın da boş.")
        #expect(result.status == EdgelarkEmptyStateStatus("Takvimi izliyor", isLive: true))
    }

    @Test("Bugünküler bittiyse başlık bunu söyler")
    func todayIsOver() {
        let result = content([event("a", "Standup", at(9))], now: at(18))
        #expect(result.title == "Bugünkü toplantılar bitti")
    }

    @Test("Yarının ilk toplantısı saatiyle yazılır")
    func tomorrowIsListed() {
        let single = content([event("b", "Retro", at(9, 30, day: 1))], now: at(18))
        #expect(single.description == "Yarın tek toplantı: 09:30 Retro.")

        let many = content(
            [event("c", "Demo", at(14, 0, day: 1)), event("b", "Retro", at(9, 30, day: 1))],
            now: at(18)
        )
        #expect(many.description == "Yarın 2 toplantı var; ilki 09:30 Retro.")
    }

    @Test("Yarın yalnız tüm gün olayı varsa o yazılır")
    func tomorrowAllDayOnly() {
        let result = content([event("d", "Tatil", at(0, day: 1), minutes: 1440, allDay: true)], now: at(18))
        #expect(result.description == "Yarın tüm gün: Tatil.")
    }

    @Test("İzleme durmuşsa canlı nokta sönük")
    func notWatching() {
        let result = content([], now: at(12), isWatching: false)
        #expect(result.status == EdgelarkEmptyStateStatus("Takvim izlenmiyor", isLive: false))
    }
}

// MARK: - Çalan

@Suite("Boş durum: Çalan")
struct NowPlayingEmptyStateTests {
    @Test("Oynatıcı kurulu değilse kurulum söylenir, izleme iddia edilmez")
    func noneInstalled() {
        let content = NowPlayingEmptyState.content(
            runningPlayers: [], installedPlayers: [], isWatching: true
        )
        #expect(content.title == "Spotify ya da Müzik kurulu değil")
        #expect(content.status == nil)
    }

    @Test("Kurulu ama kapalıysa açmaya çağırır")
    func installedButClosed() {
        let content = NowPlayingEmptyState.content(
            runningPlayers: [], installedPlayers: [.spotify, .appleMusic], isWatching: true
        )
        #expect(content.title == "Oynatıcı açık değil")
        #expect(content.description == "Spotify ya da Müzik aç ve bir şey çal; parça, süre ve kontroller buraya gelir.")
        #expect(content.status == EdgelarkEmptyStateStatus("Oynatıcıları izliyor", isLive: true))

        // Tek oynatıcı kuruluysa olmayanın adı anılmaz.
        let single = NowPlayingEmptyState.content(
            runningPlayers: [], installedPlayers: [.appleMusic], isWatching: true
        )
        #expect(single.description == "Müzik aç ve bir şey çal; parça, süre ve kontroller buraya gelir.")
    }

    @Test("Oynatıcı açıkken hangisi olduğu yazılır")
    func runningWithoutTrack() {
        let content = NowPlayingEmptyState.content(
            runningPlayers: [.appleMusic], installedPlayers: [.appleMusic], isWatching: true
        )
        #expect(content.title == "Müzik açık, parça yok")
    }

    @Test("Zaman aşımı ayrı cümle; yoklamanın sürdüğü söylenir")
    func timeout() {
        let content = NowPlayingEmptyState.content(
            runningPlayers: [.spotify], installedPlayers: [.spotify], isWatching: true, lastError: .timeout
        )
        #expect(content.title == "Spotify yanıt vermiyor")
        #expect(content.description?.contains("Yoklama sürüyor") == true)
    }

    @Test("Panel kapalıyken yoklama iddia edilmez")
    func notPolling() {
        let content = NowPlayingEmptyState.content(
            runningPlayers: [.spotify], installedPlayers: [.spotify], isWatching: false
        )
        #expect(content.status == EdgelarkEmptyStateStatus("Oynatıcı izlenmiyor", isLive: false))
    }
}

// MARK: - Agent HUD, Notlar, Oturum

@Suite("Boş durum: Agent HUD, Notlar, Oturum")
struct RemainingEmptyStateTests {
    @Test("Agent HUD gizlenmiş sağlayıcıyı ayrı cümleyle söyler")
    func agentHUDHidden() {
        let none = AgentHUDEmptyState.content(explicitlyHiddenCount: 0, isWatching: true)
        #expect(none.title == "Çalışan agent yok")
        #expect(none.status == EdgelarkEmptyStateStatus("Sağlayıcıları yokluyor", isLive: true))

        let hidden = AgentHUDEmptyState.content(explicitlyHiddenCount: 2, isWatching: true)
        #expect(hidden.title == "Sağlayıcıların hepsi gizli")
        #expect(hidden.description == "Gizlediğin 2 sağlayıcı var.")
        #expect(hidden.hint?.text == "+ menüsünden geri aç")
    }

    @Test("Agent HUD yoklama durunca bunu söyler")
    func agentHUDStopped() {
        let content = AgentHUDEmptyState.content(explicitlyHiddenCount: 0, isWatching: false)
        #expect(content.status == EdgelarkEmptyStateStatus("Yoklama durdu", isLive: false))
    }

    @Test("Notlar boş notta kaydetmeyi ve kısayolu söyler")
    func notesEmpty() {
        let content = NotesEmptyState.emptyNote(hasFile: true)
        #expect(content.title == "Bu not boş")
        #expect(content.description == "Yazmaya başla; yazdıkların kendiliğinden diske yazılır.")
        #expect(content.status == EdgelarkEmptyStateStatus("Yazdıkça kaydediyor", isLive: true))
        #expect(content.hint?.keys == "⌘↩")
    }

    @Test("Not dosyası yoksa kaydetme sözü verilmez")
    func notesWithoutFile() {
        let content = NotesEmptyState.emptyNote(hasFile: false)
        #expect(content.title == "Not dosyası açılamadı")
        #expect(content.status == EdgelarkEmptyStateStatus("Kaydetme kapalı", isLive: false))
        #expect(content.hint == nil)
    }

    @Test("Oturum boştayken sayacın durduğunu söyler")
    func sessionIdle() {
        let withProject = SessionEmptyState.idle(projectName: "edgelark", hasFocusShortcut: true)
        #expect(withProject.title == "Oturum yok")
        #expect(withProject.description == "Başlayınca commit'lerin ve biten agent'ların edgelark oturumuna yazılır.")
        #expect(withProject.status == EdgelarkEmptyStateStatus("Sayaç durdu", isLive: false))
        #expect(withProject.hint?.keys == "↩")
        #expect(withProject.hint?.text == "başlat: Rahatsız Etmeyin açılır, sayaç döner")

        let withoutProject = SessionEmptyState.idle(projectName: nil, hasFocusShortcut: false)
        #expect(withoutProject.description == "Proje çözümlenmedi; oturum genel olarak kaydedilir.")
        // Kısayol bağlı değilken Rahatsız Etmeyin sözü verilmez.
        #expect(withoutProject.hint?.text == "başlat, sayaç dönsün")
    }
}

// MARK: - Görünüm sözleşmesi

@Suite("Boş durum: görünüm sözleşmesi")
struct EdgelarkEmptyStateViewTests {
    @Test("Eski çağrı biçimleri derlenmeye devam eder")
    @MainActor
    func legacyInitializers() {
        let plain = EdgelarkEmptyState("Başlık", symbol: "tray")
        #expect(type(of: plain) == EdgelarkEmptyState<EmptyView>.self)

        let described = EdgelarkEmptyState("Başlık", symbol: "tray", description: "Açıklama")
        #expect(type(of: described) == EdgelarkEmptyState<EmptyView>.self)

        let acting = EdgelarkEmptyState("Başlık", symbol: "tray", description: "Açıklama") {
            Button("Aç") {}
        }
        #expect(type(of: acting) == EdgelarkEmptyState<Button<Text>>.self)
    }

    @Test("Modül içeriği düğmeyle ve düğmesiz çizilebilir")
    @MainActor
    func contentInitializers() {
        let content = ClipboardEmptyState.history(isWatching: true)
        #expect(type(of: EdgelarkEmptyState(content)) == EdgelarkEmptyState<EmptyView>.self)
        #expect(type(of: EdgelarkEmptyState(content) { Button("Aç") {} }) == EdgelarkEmptyState<Button<Text>>.self)
    }
}
