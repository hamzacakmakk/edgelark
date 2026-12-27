import Foundation
import Testing

@testable import Edgelark

// MARK: - Dosya adı türetme

@Suite("Not dosyası adı türetme")
struct NoteFileNamingTests {
    @Test("Proje yoksa Genel.md")
    func fallbackFile() {
        var index = NotesIndex()
        #expect(index.resolveFileName(for: nil) == "Genel.md")
    }

    @Test("Proje adı doğrudan dosya adı olur")
    func plainProjectName() {
        var index = NotesIndex()
        let project = Project(root: URL(fileURLWithPath: "/Users/h/code/matchcut"), name: "matchcut")
        #expect(index.resolveFileName(for: project) == "matchcut.md")
    }

    @Test("Aynı proje her seferinde aynı dosyayı alır")
    func stableAcrossCalls() {
        var index = NotesIndex()
        let project = Project(root: URL(fileURLWithPath: "/Users/h/code/edgelark"), name: "edgelark")
        let first = index.resolveFileName(for: project)
        let second = index.resolveFileName(for: project)
        #expect(first == second)
        #expect(index.fileName(forProjectID: project.id) == first)
    }

    @Test("Yol ayıracı ve iki nokta dosya adına sızmaz")
    func sanitizesSeparators() {
        let name = NotesIndex.sanitizedBaseName("../etc:passwd/x")
        #expect(!name.contains("/"))
        #expect(!name.contains(":"))
        #expect(!name.hasPrefix("."))
    }

    @Test("Boş veya yalnız işaretten oluşan ad Genel'e düşer")
    func emptyNameFallsBack() {
        #expect(NotesIndex.sanitizedBaseName("   ") == "Genel")
        #expect(NotesIndex.sanitizedBaseName("...") == "Genel")
        #expect(NotesIndex.sanitizedBaseName("") == "Genel")
    }

    @Test("Çok uzun ad kırpılır")
    func longNameIsTrimmed() {
        let long = String(repeating: "a", count: 200)
        #expect(NotesIndex.sanitizedBaseName(long).count == NotesIndex.maximumBaseNameLength)
    }

    @Test("Türkçe karakterler korunur")
    func keepsTurkishCharacters() {
        #expect(NotesIndex.sanitizedBaseName("günlük-özet") == "günlük-özet")
    }
}

// MARK: - Ad çakışması

@Suite("Ad çakışması çözümü")
struct NoteFileConflictTests {
    @Test("Aynı adlı iki farklı depo ayrı dosyalara yazar")
    func collidingNamesGetHash() {
        var index = NotesIndex()
        let first = Project(root: URL(fileURLWithPath: "/Users/h/work/app"), name: "app")
        let second = Project(root: URL(fileURLWithPath: "/Users/h/personal/app"), name: "app")

        let firstName = index.resolveFileName(for: first)
        let secondName = index.resolveFileName(for: second)

        #expect(firstName == "app.md")
        #expect(secondName != firstName)
        #expect(secondName == "app-\(NotesIndex.pathHash(second.root)).md")
    }

    @Test("Çakışma çözümü kalıcıdır")
    func conflictResolutionIsStable() {
        var index = NotesIndex()
        let first = Project(root: URL(fileURLWithPath: "/a/app"), name: "app")
        let second = Project(root: URL(fileURLWithPath: "/b/app"), name: "app")
        _ = index.resolveFileName(for: first)
        let secondName = index.resolveFileName(for: second)
        #expect(index.resolveFileName(for: second) == secondName)
        #expect(index.resolveFileName(for: first) == "app.md")
    }

    @Test("Genel adlı bir proje Genel.md dosyasını gasp edemez")
    func fallbackFileIsReserved() {
        var index = NotesIndex()
        let project = Project(root: URL(fileURLWithPath: "/Users/h/code/Genel"), name: "Genel")
        let name = index.resolveFileName(for: project)
        #expect(name != "Genel.md")
        #expect(index.resolveFileName(for: nil) == "Genel.md")
    }

    @Test("Büyük/küçük harf farkı çakışma sayılır")
    func caseInsensitiveCollision() {
        var index = NotesIndex()
        let first = Project(root: URL(fileURLWithPath: "/a/Edgelark"), name: "Edgelark")
        let second = Project(root: URL(fileURLWithPath: "/b/edgelark"), name: "edgelark")
        #expect(index.resolveFileName(for: first) == "Edgelark.md")
        #expect(index.resolveFileName(for: second) != "edgelark.md")
    }
}

// MARK: - Checkbox sayımı

@Suite("Checkbox sayımı")
struct CheckboxCountingTests {
    @Test("Tamamlanmamış görevler sayılır")
    func countsUnfinished() {
        let text = """
        # matchcut

        - [ ] render kuyruğu
        - [x] ffmpeg köprüsü
        - [ ] hata ekranı
        """
        #expect(NoteMarkdown.unfinishedTaskCount(in: text) == 2)
        #expect(NoteMarkdown.tasks(in: text).count == 3)
    }

    @Test("Büyük X de işaretli sayılır, girinti bozmaz")
    func uppercaseAndIndent() {
        let text = "  - [X] bitti\n\t- [ ] sürüyor"
        let tasks = NoteMarkdown.tasks(in: text)
        #expect(tasks.count == 2)
        #expect(tasks[0].isDone)
        #expect(!tasks[1].isDone)
        #expect(NoteMarkdown.unfinishedTaskCount(in: text) == 1)
    }

    @Test("Kod bloğundaki örnek checkbox sayılmaz")
    func ignoresCodeBlocks() {
        let text = """
        - [ ] gerçek görev

        ```markdown
        - [ ] örnek görev
        ```

        - [ ] ikinci gerçek görev
        """
        #expect(NoteMarkdown.unfinishedTaskCount(in: text) == 2)
    }

    @Test("Checkbox yoksa sayım sıfır")
    func noTasks() {
        #expect(NoteMarkdown.unfinishedTaskCount(in: "sadece düz metin\n- madde") == 0)
        #expect(NoteMarkdown.unfinishedTaskCount(in: "") == 0)
    }

    @Test("Görev başlığı ve erişilebilirlik değerleri")
    func taskAccessibility() {
        let tasks = NoteMarkdown.tasks(in: "- [ ] hata ekranı\n- [x] bitti")
        #expect(tasks[0].title == "hata ekranı")
        #expect(tasks[0].accessibilityValue == "İşaretsiz")
        #expect(tasks[1].accessibilityValue == "İşaretli")
    }
}

// MARK: - Markdown dönüşümleri

@Suite("Markdown dönüşümleri")
struct MarkdownTransformTests {
    @Test("Düz satır checkbox'a çevrilir")
    func plainLineBecomesCheckbox() {
        #expect(NoteMarkdown.addingCheckbox(to: "render kuyruğu") == "- [ ] render kuyruğu")
    }

    @Test("Madde imi tekrarlanmaz")
    func bulletIsNotDuplicated() {
        #expect(NoteMarkdown.addingCheckbox(to: "- render kuyruğu") == "- [ ] render kuyruğu")
        #expect(NoteMarkdown.addingCheckbox(to: "* madde") == "- [ ] madde")
    }

    @Test("Girinti korunur")
    func indentIsPreserved() {
        #expect(NoteMarkdown.addingCheckbox(to: "    alt madde") == "    - [ ] alt madde")
        #expect(NoteMarkdown.removingCheckbox(from: "    - [x] alt madde") == "    alt madde")
    }

    @Test("Checkbox geri alınır")
    func checkboxIsRemoved() {
        #expect(NoteMarkdown.removingCheckbox(from: "- [ ] görev") == "görev")
        #expect(NoteMarkdown.removingCheckbox(from: "- [x] görev") == "görev")
        #expect(NoteMarkdown.removingCheckbox(from: "düz satır") == "düz satır")
    }

    @Test("⌘↩ imlecin satırını dönüştürür")
    func toggleConversionAtCaret() throws {
        let text = "ilk satır\nikinci satır"
        let caret = NSRange(location: 12, length: 0) // ikinci satırın içi
        let edit = try #require(NoteMarkdown.toggleCheckboxConversion(in: text, selection: caret))
        #expect(edit.applied(to: text) == "ilk satır\n- [ ] ikinci satır")
    }

    @Test("⌘↩ checkbox satırında geri alır")
    func toggleConversionUndo() throws {
        let text = "- [x] görev"
        let edit = try #require(
            NoteMarkdown.toggleCheckboxConversion(in: text, selection: NSRange(location: 0, length: 0))
        )
        #expect(edit.applied(to: text) == "görev")
    }

    @Test("Seçili satırların hepsi dönüşür")
    func toggleConversionOverSelection() throws {
        let text = "bir\niki\nüç"
        let selection = NSRange(location: 0, length: (text as NSString).length)
        let edit = try #require(NoteMarkdown.toggleCheckboxConversion(in: text, selection: selection))
        #expect(edit.applied(to: text) == "- [ ] bir\n- [ ] iki\n- [ ] üç")
    }

    @Test("Karışık seçimde hepsi checkbox olur, hepsi checkbox'sa geri alınır")
    func mixedSelectionBecomesCheckboxes() throws {
        let mixed = "- [ ] bir\niki"
        let selection = NSRange(location: 0, length: (mixed as NSString).length)
        let first = try #require(NoteMarkdown.toggleCheckboxConversion(in: mixed, selection: selection))
        let converted = first.applied(to: mixed)
        #expect(converted == "- [ ] bir\n- [ ] iki")

        let second = try #require(
            NoteMarkdown.toggleCheckboxConversion(
                in: converted,
                selection: NSRange(location: 0, length: (converted as NSString).length)
            )
        )
        #expect(second.applied(to: converted) == "bir\niki")
    }

    @Test("Görev işaretlemek yalnız tek karakteri değiştirir")
    func setDoneTouchesOneCharacter() throws {
        let text = "- [ ] görev"
        let task = try #require(NoteMarkdown.tasks(in: text).first)
        let edit = NoteMarkdown.setDone(true, for: task, in: text)
        #expect(edit.range.length == 1)
        #expect(edit.applied(to: text) == "- [x] görev")

        let toggledBack = NoteMarkdown.setDone(false, for: try #require(NoteMarkdown.tasks(in: "- [x] görev").first), in: "- [x] görev")
        #expect(toggledBack.applied(to: "- [x] görev") == "- [ ] görev")
    }

    @Test("Checkbox işaretine tıklama isabet testi")
    func hitTestingOnMarker() {
        let text = "- [ ] görev"
        #expect(NoteMarkdown.task(atMarkerOffset: 3, in: text) != nil) // parantez içi
        #expect(NoteMarkdown.task(atMarkerOffset: 9, in: text) == nil) // başlık metni
    }

    @Test("Vurgulamada başlık, kod bloğu, checkbox ve link tanınır")
    func highlightsCoverSyntax() {
        let text = """
        # Başlık

        - [ ] görev
        [bağlantı](https://example.com)

        ```swift
        let x = 1
        ```
        """
        let kinds = NoteMarkdown.highlights(in: text).map(\.kind)
        #expect(kinds.contains { if case .heading = $0 { true } else { false } })
        #expect(kinds.contains { if case .checkbox = $0 { true } else { false } })
        #expect(kinds.contains { if case .link = $0 { true } else { false } })
        #expect(kinds.contains { if case .codeBlock = $0 { true } else { false } })
        #expect(kinds.contains { if case .codeFence = $0 { true } else { false } })
    }
}

// MARK: - Çakışma (dosya dışarıdan değişti)

@Suite("Diskle çakışma çözümü")
struct NoteMergeTests {
    @Test("Değişiklik yoksa dokunulmaz")
    func unchanged() {
        #expect(NoteMerge.resolve(base: "a", disk: "a", local: "a") == .unchanged)
    }

    @Test("Yazılmamış değişiklik yoksa disk gösterilir")
    func diskWins() {
        #expect(NoteMerge.resolve(base: "a", disk: "b", local: "a") == .useDisk("b"))
    }

    @Test("Disk değişmediyse yerel metin korunur")
    func keepsLocal() {
        #expect(NoteMerge.resolve(base: "a", disk: "a", local: "a yazıyorum") == .keepLocal)
    }

    @Test("Çakışmada disk kazanır ama yerel metin kurtarılır")
    func mergesWithRescueHeading() throws {
        let resolution = NoteMerge.resolve(base: "ortak", disk: "dışarıda değişti", local: "burada yazdım")
        guard case let .merged(merged) = resolution else {
            Issue.record("Birleştirme beklenmişti: \(resolution)")
            return
        }
        #expect(merged.hasPrefix("dışarıda değişti"))
        #expect(merged.contains(NoteMerge.rescueHeading))
        #expect(merged.contains("burada yazdım"))
    }

    @Test("Yerel metin boşsa kurtarma başlığı eklenmez")
    func emptyLocalIsNotRescued() {
        #expect(NoteMerge.merge(disk: "disk", rescuing: "   \n") == "disk")
    }
}

// MARK: - FileStore

@Suite("FileStore disk katmanı")
struct FileStoreTests {
    @Test("Atomik yazma ve geri okuma")
    func writeAndRead() async throws {
        let directory = try TemporaryDirectory()
        let store = FileStore(notesDirectory: directory.url)
        let url = directory.url.appending(path: "Genel.md")

        _ = try await store.write("merhaba\n- [ ] görev\n", to: url)
        let snapshot = try await store.snapshot(of: url)

        #expect(snapshot?.text == "merhaba\n- [ ] görev\n")
        #expect(snapshot?.modificationDate != nil)
        #expect(try String(contentsOf: url, encoding: .utf8) == "merhaba\n- [ ] görev\n")
    }

    @Test("Olmayan dosya hata değil, nil")
    func missingFileIsNil() async throws {
        let directory = try TemporaryDirectory()
        let store = FileStore(notesDirectory: directory.url)
        let snapshot = try await store.snapshot(of: directory.url.appending(path: "yok.md"))
        #expect(snapshot == nil)
    }

    @Test("Yazma hatası yutulmaz, yayılır")
    func writeErrorPropagates() async throws {
        let directory = try TemporaryDirectory()
        let store = FileStore(notesDirectory: directory.url)
        // Dosya olan bir yolu klasör gibi kullanmak createDirectory'yi düşürür.
        let blocker = directory.url.appending(path: "engel")
        try Data("x".utf8).write(to: blocker)

        await #expect(throws: FileStoreError.self) {
            _ = try await store.write("veri", to: blocker.appending(path: "not.md"))
        }
    }

    @Test("Not klasörü değiştirilebilir ve dosyalar taşınır")
    func movesNotesToNewDirectory() async throws {
        let source = try TemporaryDirectory()
        let destination = try TemporaryDirectory()
        let store = FileStore(notesDirectory: source.url)
        _ = try await store.write("not", to: source.url.appending(path: "Genel.md"))

        let skipped = try await store.moveNotes(to: destination.url)
        #expect(skipped.isEmpty)
        #expect(await store.notesDirectory == destination.url.standardizedFileURL)
        #expect(FileManager.default.fileExists(atPath: destination.url.appending(path: "Genel.md").path))
        #expect(!FileManager.default.fileExists(atPath: source.url.appending(path: "Genel.md").path))
    }

    @Test("Disk düzeni: notlar kullanıcının klasöründe, dahili veri ayrı")
    func diskLayout() {
        #expect(FileStore.supportRoot.path.contains("Application Support/Edgelark"))
        #expect(FileStore.defaultNotesDirectory.path.hasSuffix("Documents/Edgelark/Notes"))
        #expect(FileStore.dataDirectory.path.hasSuffix("Edgelark/Data"))
    }
}

// MARK: - Ayarlar

@Suite("EdgelarkDefaults")
struct EdgelarkDefaultsTests {
    @Test("Zone ataması yazılır, okunur ve tek zone'da kalır")
    func zoneAssignment() throws {
        let suite = try #require(UserDefaults(suiteName: "edgelark.tests.\(UUID().uuidString)"))
        let settings = EdgelarkSettings(defaults: suite)

        settings.assign(.notes, to: Zone(.leading, .center))
        #expect(settings.moduleID(in: Zone(.leading, .center)) == .notes)

        settings.assign(.notes, to: Zone(.trailing, .center))
        #expect(settings.moduleID(in: Zone(.leading, .center)) == nil)
        #expect(settings.zone(for: .notes) == Zone(.trailing, .center))

        settings.assign(nil, to: Zone(.trailing, .center))
        #expect(settings.zone(for: .notes) == nil)
    }

    @Test("Zone kimliği metinden çözümlenir")
    func zoneIDRoundTrip() {
        let zone = Zone(.bottom, .end)
        #expect(Zone(zoneID: zone.id) == zone)
        #expect(Zone(zoneID: "saçma") == nil)
    }

    @Test("Not klasörü varsayılanı ve geçersiz kılma")
    func notesDirectoryOverride() throws {
        let suite = try #require(UserDefaults(suiteName: "edgelark.tests.\(UUID().uuidString)"))
        let settings = EdgelarkSettings(defaults: suite)

        #expect(settings.usesDefaultNotesDirectory)
        #expect(settings.notesDirectory == FileStore.defaultNotesDirectory)

        let custom = URL(fileURLWithPath: "/tmp/edgelark-notlar")
        settings.notesDirectory = custom
        #expect(!settings.usesDefaultNotesDirectory)
        #expect(settings.notesDirectory == custom.standardizedFileURL)

        settings.resetNotesDirectory()
        #expect(settings.usesDefaultNotesDirectory)
    }

    @Test("Otomatik kaydetme gecikmesi 800 ms")
    func autosaveDelayDefault() throws {
        let suite = try #require(UserDefaults(suiteName: "edgelark.tests.\(UUID().uuidString)"))
        let settings = EdgelarkSettings(defaults: suite)
        #expect(settings.notesAutosaveDelayMilliseconds == 800)
    }
}

// MARK: - Yardımcı

/// Test süresince yaşayan geçici klasör; kapsam bitince silinir.
private final class TemporaryDirectory {
    let url: URL

    init() throws {
        url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "edgelark-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}
