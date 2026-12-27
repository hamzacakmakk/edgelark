import AppKit
import Foundation
import Testing

@testable import Edgelark

// MARK: - Model

@Suite("Pano: model")
struct ClipboardItemTests {
    @Test("Tek satırlık şemalı URL bağlantıdır, gerisi metin")
    func captureClassification() {
        #expect(ClipboardCapture(string: " https://apple.com/x \n") == .link(URL(string: "https://apple.com/x")!))
        #expect(ClipboardCapture(string: "apple.com") == .text("apple.com"))
        #expect(ClipboardCapture(string: "bak: https://apple.com") == .text("bak: https://apple.com"))
        #expect(ClipboardCapture(string: "   \n") == nil)
    }

    @Test("Metin kırpılmadan saklanır")
    func textIsVerbatim() {
        #expect(ClipboardCapture(string: "  girintili\n") == .text("  girintili\n"))
    }

    @Test("Kod sezgisi")
    func codeHeuristic() {
        #expect(ClipboardItem.looksLikeCode("let x = foo(bar) { $0 }"))
        #expect(ClipboardItem.looksLikeCode("$ make test"))
        #expect(ClipboardItem.looksLikeCode("func a() {\n    return 1\n}"))
        #expect(ClipboardItem.looksLikeCode("NSPasteboard.general.changeCount"))
        #expect(!ClipboardItem.looksLikeCode("Toplantı yarın saat üçte, gündem ekte."))
        #expect(!ClipboardItem.looksLikeCode("Merhaba"))
        #expect(!ClipboardItem.looksLikeCode("hamza@example.com"))
        #expect(ClipboardItem.looksLikeCode("EDGELARK_DIR=/tmp/snap make test"))
        #expect(ClipboardItem.looksLikeCode("xcodebuild -scheme Edgelark test"))
    }

    @Test("Erişilebilirlik etiketi tür: önizleme biçimindedir")
    func accessibilityLabel() {
        let item = ClipboardItem(content: .text("ilk satır\nikinci satır"))
        #expect(item.accessibilityLabel == "Metin: ilk satır ikinci satır")
        let link = ClipboardItem(content: .link(URL(string: "https://apple.com")!))
        #expect(link.accessibilityLabel == "Bağlantı: https://apple.com")
    }

    @Test("Arama büyük/küçük harf ve aksan duyarsız")
    func search() {
        let item = ClipboardItem(content: .text("Çalışma Notu"))
        #expect(item.matches("çalışma"))
        #expect(item.matches("CALISMA"))
        #expect(!item.matches("raf"))
        #expect(item.matches("  "))
    }

    @Test("Bölümler: sabitlenenler, bu proje, diğer")
    func sections() {
        let now = Date.now
        let items = [
            ClipboardItem(copiedAt: now, projectID: "/p", content: .text("a")),
            ClipboardItem(copiedAt: now.addingTimeInterval(-10), projectID: "/q", content: .text("b")),
            ClipboardItem(copiedAt: now.addingTimeInterval(-20), projectID: "/q", isPinned: true, content: .text("c")),
            ClipboardItem(copiedAt: now.addingTimeInterval(-30), content: .text("d")),
        ]
        let sections = ClipboardSections.partition(items, activeProjectID: "/p")
        #expect(sections.pinned.map(\.preview) == ["c"])
        #expect(sections.project.map(\.preview) == ["a"])
        #expect(sections.other.map(\.preview) == ["b", "d"])
        #expect(sections.ordered.map(\.preview) == ["c", "a", "b", "d"])

        let noProject = ClipboardSections.partition(items, activeProjectID: nil)
        #expect(noProject.project.isEmpty)
        #expect(noProject.other.count == 3)

        let searched = ClipboardSections.partition(items, activeProjectID: "/p", query: "d")
        #expect(searched.ordered.map(\.preview) == ["d"])
    }
}

// MARK: - Depo

@Suite("Pano: depo")
struct ClipboardStoreTests {
    private func makeStore(limit: Int = 300) throws -> ClipboardStore {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "edgelark-clipboard-\(UUID().uuidString)", directoryHint: .isDirectory)
        return ClipboardStore(directory: url, maximumItemCount: limit)
    }

    @Test("Tekrar kopyalanan öğe üste taşınır, kopya açılmaz")
    func dedupe() async throws {
        let store = try makeStore()
        let base = Date(timeIntervalSince1970: 1_000)
        let first = try await store.record(.text("a"), projectID: nil, sourceBundleID: "x", copiedAt: base)
        try await store.record(.text("b"), projectID: nil, sourceBundleID: "x", copiedAt: base.addingTimeInterval(1))
        let again = try await store.record(.text("a"), projectID: "/p", sourceBundleID: "y", copiedAt: base.addingTimeInterval(2))
        let items = try await store.items()
        #expect(items.count == 2)
        #expect(again.id == first.id)
        #expect(items.first?.id == first.id)
        #expect(items.first?.sourceBundleID == "y")
        #expect(items.first?.projectID == "/p")
    }

    @Test("Sınır aşılınca en eski sabitlenmemiş düşer; sabitlenen muaf")
    func limitAndPinning() async throws {
        let store = try makeStore(limit: 2)
        let base = Date(timeIntervalSince1970: 1_000)
        let oldest = try await store.record(.text("1"), projectID: nil, sourceBundleID: nil, copiedAt: base)
        try await store.setPinned(true, id: oldest.id)
        try await store.record(.text("2"), projectID: nil, sourceBundleID: nil, copiedAt: base.addingTimeInterval(1))
        try await store.record(.text("3"), projectID: nil, sourceBundleID: nil, copiedAt: base.addingTimeInterval(2))
        try await store.record(.text("4"), projectID: nil, sourceBundleID: nil, copiedAt: base.addingTimeInterval(3))
        let items = try await store.items()
        #expect(items.map(\.preview) == ["1", "4", "3"])
        #expect(items.first?.isPinned == true)
    }

    @Test("Görsel blob'a yazılır, diskten geri okunur, silinince blob gider")
    func imageRoundTrip() async throws {
        let store = try makeStore()
        let data = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])
        let item = try await store.record(.image(data), projectID: "/p", sourceBundleID: nil)
        let blob = await store.blobURL(for: item.id)
        #expect(FileManager.default.fileExists(atPath: blob.path))

        await store.invalidate()
        let reloaded = try await store.items()
        #expect(reloaded.first?.content == .image(data))
        #expect(reloaded.first?.projectID == "/p")

        try await store.remove(id: item.id)
        #expect(!FileManager.default.fileExists(atPath: blob.path))
    }

    @Test("Diskten okunan görsel aynı kopyayla eşleşir, yeni öğe açılmaz")
    func imageDedupeAfterReload() async throws {
        let store = try makeStore()
        let data = Data([0x89, 0x50, 0x4E, 0x47, 4, 5, 6])
        let first = try await store.record(.image(data), projectID: nil, sourceBundleID: nil)
        await store.invalidate()
        let again = try await store.record(.image(data), projectID: nil, sourceBundleID: nil)
        #expect(again.id == first.id)
        #expect(try await store.items().count == 1)
        #expect(try await store.items().first?.content == .image(data))
    }

    @Test("Temizle sabitlenenleri korur")
    func clearKeepsPinned() async throws {
        let store = try makeStore()
        let keep = try await store.record(.text("kalır"), projectID: nil, sourceBundleID: nil)
        try await store.setPinned(true, id: keep.id)
        try await store.record(.text("gider"), projectID: nil, sourceBundleID: nil)
        let after = try await store.removeAll()
        #expect(after.map(\.id) == [keep.id])
        #expect(try await store.removeAll(includingPinned: true).isEmpty)
    }

    @Test("Sıra diskten dönüşte korunur (kesirli saniye)")
    func orderSurvivesReload() async throws {
        let store = try makeStore()
        let base = Date(timeIntervalSince1970: 1_000.1)
        try await store.record(.text("önce"), projectID: nil, sourceBundleID: nil, copiedAt: base)
        try await store.record(.text("sonra"), projectID: nil, sourceBundleID: nil, copiedAt: base.addingTimeInterval(0.2))
        await store.invalidate()
        #expect(try await store.items().map(\.preview) == ["sonra", "önce"])
    }
}

// MARK: - İzleyici

@Suite("Pano: izleyici ve gizlilik")
struct ClipboardWatcherTests {
    @MainActor
    private func makePasteboard() -> NSPasteboard {
        NSPasteboard(name: NSPasteboard.Name("com.hamzacakmak.edgelark.tests.\(UUID().uuidString)"))
    }

    @Test("Yeni metin yakalanır; değişiklik yoksa hiçbir şey")
    @MainActor
    func capturesText() async {
        let pasteboard = makePasteboard()
        let watcher = ClipboardWatcher(pasteboard: pasteboard, frontmostBundleID: { "com.apple.Terminal" })
        var captured: [(ClipboardCapture, String?)] = []
        watcher.onCapture = { captured.append(($0, $1)) }
        #expect(watcher.poll() == nil)

        pasteboard.clearContents()
        pasteboard.setString("merhaba", forType: .string)
        #expect(watcher.poll() == .text("merhaba"))
        #expect(watcher.poll() == nil)
        #expect(captured.count == 1)
        #expect(captured.first?.1 == "com.apple.Terminal")
        pasteboard.releaseGlobally()
    }

    @Test("Gizli, geçici ve otomatik işaretli içerik asla kaydedilmez")
    @MainActor
    func skipsConcealed() async {
        let pasteboard = makePasteboard()
        let watcher = ClipboardWatcher(pasteboard: pasteboard, frontmostBundleID: { nil })
        for marker in ClipboardPrivacy.excludedTypes {
            pasteboard.clearContents()
            pasteboard.declareTypes([.string, marker], owner: nil)
            pasteboard.setString("parola123", forType: .string)
            pasteboard.setData(Data(), forType: marker)
            #expect(watcher.poll() == nil, "\(marker.rawValue) kaydedilmemeli")
        }
        pasteboard.releaseGlobally()
    }

    @Test("1 MB üstü atlanır")
    @MainActor
    func skipsLarge() async {
        let pasteboard = makePasteboard()
        let watcher = ClipboardWatcher(pasteboard: pasteboard, frontmostBundleID: { nil })
        pasteboard.clearContents()
        pasteboard.setString(String(repeating: "a", count: ClipboardPrivacy.maximumByteCount + 1), forType: .string)
        #expect(watcher.poll() == nil)
        pasteboard.clearContents()
        pasteboard.setData(Data(count: ClipboardPrivacy.maximumByteCount + 1), forType: .png)
        #expect(watcher.poll() == nil)
        #expect(await watcher.pendingImageRead?.value == nil)
        pasteboard.releaseGlobally()
    }

    @Test("Görsel MainActor'da okunmaz: arka planda okunup bildirilir")
    @MainActor
    func imageReadInBackground() async {
        let pasteboard = makePasteboard()
        let watcher = ClipboardWatcher(pasteboard: pasteboard, frontmostBundleID: { "com.apple.Preview" })
        var captured: [(ClipboardCapture, String?)] = []
        watcher.onCapture = { captured.append(($0, $1)) }
        let png = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])
        pasteboard.clearContents()
        pasteboard.setData(png, forType: .png)

        #expect(watcher.poll() == nil, "görsel senkron okunmamalı")
        #expect(await watcher.pendingImageRead?.value == .image(png))
        #expect(captured.count == 1)
        #expect(captured.first?.0 == .image(png))
        #expect(captured.first?.1 == "com.apple.Preview")
        pasteboard.releaseGlobally()
    }

    @Test("Görsel okunurken yeni kopya gelirse eski okuma bildirilmez")
    @MainActor
    func staleImageReadDropped() async {
        let pasteboard = makePasteboard()
        let watcher = ClipboardWatcher(pasteboard: pasteboard, frontmostBundleID: { nil })
        var captured: [ClipboardCapture] = []
        watcher.onCapture = { capture, _ in captured.append(capture) }
        pasteboard.clearContents()
        pasteboard.setData(Data([0x89, 0x50, 0x4E, 0x47]), forType: .png)
        #expect(watcher.poll() == nil)
        let read = watcher.pendingImageRead
        pasteboard.clearContents()
        pasteboard.setString("yeni", forType: .string)
        #expect(await read?.value == nil)
        #expect(watcher.poll() == .text("yeni"))
        #expect(captured == [.text("yeni")])
        pasteboard.releaseGlobally()
    }

    @Test("Yok sayılan uygulamanın kopyası kaydedilmez")
    @MainActor
    func ignoredApps() async {
        let pasteboard = makePasteboard()
        let watcher = ClipboardWatcher(
            pasteboard: pasteboard,
            ignoredBundleIDs: { ["com.1password.1password"] },
            frontmostBundleID: { "com.1password.1password" }
        )
        pasteboard.clearContents()
        pasteboard.setString("gizli", forType: .string)
        #expect(watcher.poll() == nil)
        pasteboard.releaseGlobally()
    }

    @Test("Edgelark'ın kendi geri koyması yeni kopya sayılmaz")
    @MainActor
    func ownWritesIgnored() async {
        let pasteboard = makePasteboard()
        let watcher = ClipboardWatcher(pasteboard: pasteboard, frontmostBundleID: { nil })
        ClipboardPasteboardWriter.write(ClipboardItem(content: .text("geri")), to: pasteboard)
        watcher.acknowledgeOwnWrite()
        #expect(watcher.poll() == nil)
        #expect(pasteboard.string(forType: .string) == "geri")
        pasteboard.releaseGlobally()
    }

    @Test("Bağlantı ve dosya türleri doğru okunur")
    @MainActor
    func linkAndFile() async {
        let pasteboard = makePasteboard()
        let watcher = ClipboardWatcher(pasteboard: pasteboard, frontmostBundleID: { nil })
        pasteboard.clearContents()
        pasteboard.writeObjects([URL(string: "https://apple.com")! as NSURL])
        #expect(watcher.poll() == .link(URL(string: "https://apple.com")!))

        pasteboard.clearContents()
        let file = URL(fileURLWithPath: "/tmp/edgelark-test.txt")
        pasteboard.writeObjects([file as NSURL])
        #expect(watcher.poll()?.kind == .file)
        pasteboard.releaseGlobally()
    }
}

// MARK: - Modül

@Suite("Pano: modül")
struct ClipboardModuleTests {
    @MainActor
    private func makeModule(center: NotificationCenter = NotificationCenter()) -> (ClipboardModule, NSPasteboard) {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "edgelark-clipboard-module-\(UUID().uuidString)", directoryHint: .isDirectory)
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("com.hamzacakmak.edgelark.tests.\(UUID().uuidString)"))
        let defaults = UserDefaults(suiteName: "com.hamzacakmak.edgelark.tests.clipboard.\(UUID().uuidString)")!
        let module = ClipboardModule(
            store: ClipboardStore(directory: directory),
            defaults: defaults,
            pasteboard: pasteboard,
            center: center,
            frontmostBundleID: { "com.apple.Safari" }
        )
        return (module, pasteboard)
    }

    @Test("Kimlik, başlık, zone ve boyut sözleşmesi")
    @MainActor
    func contract() async {
        let (module, pasteboard) = makeModule()
        #expect(ClipboardModule.id == .clipboard)
        #expect(module.title == "Pano")
        #expect(module.symbolName == "doc.on.clipboard")
        #expect(module.preferredZones == [Zone(.bottom, .end)])
        #expect(module.intrinsicSize == .tall)
        #expect(module.hugsContent)
        #expect(module.maximumItemCount == 300)
        pasteboard.releaseGlobally()
    }

    @Test("Yeni kopya aktif projeye etiketlenir, bölümler yeniden gruplanır")
    @MainActor
    func projectTagging() async {
        let (module, pasteboard) = makeModule()
        let project = Project(root: URL(fileURLWithPath: "/tmp/edgelark"), name: "edgelark")
        module.contextDidChange(WorkContext(project: project))

        pasteboard.clearContents()
        pasteboard.setString("proje içi", forType: .string)
        module.pollNow()
        await module.awaitPendingWork()
        #expect(module.items.first?.projectID == project.id)
        #expect(module.items.first?.sourceBundleID == "com.apple.Safari")
        #expect(module.sections.project.count == 1)

        module.contextDidChange(WorkContext(project: nil))
        #expect(module.sections.project.isEmpty)
        #expect(module.sections.other.count == 1)
        pasteboard.releaseGlobally()
    }

    @Test("Geri koyma panoya yazar, yeni öğe açmaz ve paneli kapatır")
    @MainActor
    func restoreDismisses() async {
        let center = NotificationCenter()
        let (module, pasteboard) = makeModule(center: center)
        module.record(.text("birinci"), sourceBundleID: nil, copiedAt: .now.addingTimeInterval(-5))
        module.record(.text("ikinci"), sourceBundleID: nil)
        await module.awaitPendingWork()

        let dismissedModule = ClipboardTestBox<String?>(nil)
        let token = center.addObserver(forName: .edgelarkModuleRequestsDismiss, object: nil, queue: nil) { note in
            dismissedModule.value = note.userInfo?[EdgelarkModuleNotification.moduleIDKey] as? String
        }
        module.restore(at: 1)
        await module.awaitPendingWork()
        #expect(pasteboard.string(forType: .string) == "birinci")
        #expect(module.pollNow() == nil)
        #expect(module.items.count == 2)
        #expect(module.items.first?.preview == "birinci")
        #expect(dismissedModule.value == "clipboard")
        center.removeObserver(token)
        pasteboard.releaseGlobally()
    }

    @Test("Rafa gönder metin ya da url taşır")
    @MainActor
    func sendToShelf() async {
        let center = NotificationCenter()
        let (module, pasteboard) = makeModule(center: center)
        let box = ClipboardTestBox<[[String: String]]>([])
        let token = center.addObserver(forName: .edgelarkShelfAddRequest, object: nil, queue: nil) { note in
            box.value.append(note.userInfo as? [String: String] ?? [:])
        }
        module.sendToShelf(ClipboardItem(content: .text("not")))
        module.sendToShelf(ClipboardItem(content: .link(URL(string: "https://apple.com")!)))
        let payloads = box.value
        #expect(payloads.count == 2)
        #expect(payloads.first?[EdgelarkShelfAddRequestKey.text] == "not")
        #expect(payloads.last?[EdgelarkShelfAddRequestKey.url] == "https://apple.com")
        #expect(!module.canSendToShelf(ClipboardItem(content: .image(Data([1])))))
        center.removeObserver(token)
        pasteboard.releaseGlobally()
    }
}

/// Senkron bildirim gözlemcisinden değer taşımak için (queue: nil → aynı iş parçacığı).
private final class ClipboardTestBox<Value>: @unchecked Sendable {
    var value: Value
    init(_ value: Value) { self.value = value }
}
