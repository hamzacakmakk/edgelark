import AppKit
import CoreGraphics
import Foundation
import Testing
import UniformTypeIdentifiers
import XCTest

@testable import Edgelark

// MARK: - Yardımcılar

/// Sırayla önceden verilmiş yanıtları döndüren sahte Spotlight; çağrı sayısını tutar.
private nonisolated final class FakeScreenCaptureAttribute: ScreenCaptureAttributeProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [Bool?]
    private let fallback: Bool?
    private var calls = 0

    init(_ answers: [Bool?], then fallback: Bool? = nil) {
        self.answers = answers
        self.fallback = fallback
    }

    var callCount: Int {
        lock.withLock { calls }
    }

    func isScreenCapture(_ url: URL) -> Bool? {
        lock.withLock {
            calls += 1
            return answers.isEmpty ? fallback : answers.removeFirst()
        }
    }
}

private nonisolated final class ScreenshotTemporaryDirectory {
    let url: URL

    init() throws {
        url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "edgelark-shelf-shot-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}

/// Hızlı test zamanlamaları.
private nonisolated func fastVerifier(_ attributes: any ScreenCaptureAttributeProviding) -> ScreenshotVerifier {
    ScreenshotVerifier(
        attributes: attributes,
        attributeRetries: 3,
        attributeRetryInterval: .milliseconds(10),
        stableInterval: .milliseconds(30),
        maximumStabilityChecks: 20
    )
}

// MARK: - Öznitelik doğrulama

@Suite("Raf: ekran görüntüsü doğrulama")
struct ScreenshotVerifierTests {
    @Test("Öznitelik geç gelirse yeniden denenir ve kabul edilir")
    func attributeArrivesLate() async {
        let fake = FakeScreenCaptureAttribute([nil, nil, true])
        let verifier = fastVerifier(fake)
        #expect(await verifier.isScreenCapture(URL(fileURLWithPath: "/tmp/x.png")))
        #expect(fake.callCount == 3)
    }

    @Test("Öznitelik hiç gelmezse ilk deneme + 3 yeniden denemeden sonra reddedilir")
    func attributeNeverArrives() async {
        let fake = FakeScreenCaptureAttribute([], then: nil)
        let verifier = fastVerifier(fake)
        #expect(await verifier.isScreenCapture(URL(fileURLWithPath: "/tmp/x.png")) == false)
        #expect(fake.callCount == 4)
    }

    @Test("Öznitelik false ise yeniden denenmez; ad kalıbı önemsizdir")
    func attributeFalse() async {
        let fake = FakeScreenCaptureAttribute([false])
        let verifier = fastVerifier(fake)
        // Yerelleştirilmiş ekran görüntüsü adı taşısa da öznitelik belirleyicidir.
        #expect(await verifier.isScreenCapture(URL(fileURLWithPath: "/tmp/Ekran Resmi 2026-09-21 10.00.00.png")) == false)
        #expect(fake.callCount == 1)
    }

    @Test("Varsayılan yeniden deneme bütçesi 1 sn içinde 3 denemedir")
    func defaultRetryBudget() {
        let verifier = ScreenshotVerifier()
        #expect(verifier.attributeRetries == 3)
        #expect(verifier.attributeRetryInterval * verifier.attributeRetries <= .seconds(1))
        #expect(verifier.stableInterval == .milliseconds(300))
    }

    @Test("Yazımı biten dosya kabul edilir, olmayan dosya reddedilir")
    func waitsForStableSize() async throws {
        let directory = try ScreenshotTemporaryDirectory()
        let file = directory.url.appending(path: "a.png")
        try Data(repeating: 1, count: 128).write(to: file)
        let verifier = fastVerifier(FakeScreenCaptureAttribute([true]))
        #expect(await verifier.waitUntilWritten(file))
        #expect(await verifier.verify(file))
        #expect(await verifier.waitUntilWritten(directory.url.appending(path: "yok.png")) == false)
    }

    /// Android emülatörü, iOS Simulator ve üçüncü parti araçlar PNG'yi kendileri
    /// yazar; `kMDItemIsScreenCapture` hiç oluşmaz, dosya Spotlight'a bile
    /// girmeyebilir. Kullanıcı için bunlar da ekran görüntüsüdür.
    @Test("Öznitelik hiç oluşmazsa ad ve tür kalıbına düşülür")
    func fallsBackToNameWhenAttributeNeverAppears() async throws {
        let directory = try ScreenshotTemporaryDirectory()
        let file = directory.url.appending(path: "Screenshot_1790098214.png")
        try Data("png".utf8).write(to: file)

        let verifier = fastVerifier(FakeScreenCaptureAttribute([], then: nil))
        #expect(await verifier.verify(file))
    }

    /// Öznitelik `false` ise macOS dosyaya bakmış ve "değil" demiştir; ad kalıbı
    /// onu geçersiz kılmamalı.
    @Test("Öznitelik açıkça false ise ad kalıbına bakılmaz")
    func explicitFalseBeatsName() async throws {
        let directory = try ScreenshotTemporaryDirectory()
        let file = directory.url.appending(path: "Screenshot_1790098214.png")
        try Data("png".utf8).write(to: file)

        let verifier = fastVerifier(FakeScreenCaptureAttribute([false]))
        #expect(await verifier.verify(file) == false)
    }

    @Test("Öznitelik yokken ada uymayan dosya alınmaz")
    func unrelatedFileIsIgnored() async throws {
        let directory = try ScreenshotTemporaryDirectory()
        let file = directory.url.appending(path: "fatura-2026.png")
        try Data("png".utf8).write(to: file)

        let verifier = fastVerifier(FakeScreenCaptureAttribute([], then: nil))
        #expect(await verifier.verify(file) == false)
    }

    @Test("Ada uyan ama görsel olmayan dosya alınmaz")
    func nonImageWithMatchingNameIsIgnored() async throws {
        let directory = try ScreenshotTemporaryDirectory()
        let file = directory.url.appending(path: "screenshot-notlari.txt")
        try Data("not".utf8).write(to: file)

        let verifier = fastVerifier(FakeScreenCaptureAttribute([], then: nil))
        #expect(await verifier.verify(file) == false)
    }

    @Test("Ad kalıbı: tanınan ve tanınmayan adlar")
    func namePatterns() {
        #expect(ScreenshotNaming.looksLikeScreenshot("Screenshot_1790098214.png"))
        #expect(ScreenshotNaming.looksLikeScreenshot("Simulator Screenshot - iPhone 17 - 2026.png"))
        #expect(ScreenshotNaming.looksLikeScreenshot("Screen Shot 2019-04-01.png"))
        #expect(ScreenshotNaming.looksLikeScreenshot("Ekran Resmi 2026-09-22 20.30.14.png"))
        #expect(ScreenshotNaming.looksLikeScreenshot("ekran görüntüsü 3.png"))
        #expect(ScreenshotNaming.looksLikeScreenshot("SCREENSHOT.PNG"))
        #expect(!ScreenshotNaming.looksLikeScreenshot("fatura-2026.png"))
        #expect(!ScreenshotNaming.looksLikeScreenshot("kapak.jpg"))
    }

    @Test("Boş dosya yazım bitmemiş sayılır")
    func emptyFileNeverStable() async throws {
        let directory = try ScreenshotTemporaryDirectory()
        let file = directory.url.appending(path: "bos.png")
        try Data().write(to: file)
        let verifier = ScreenshotVerifier(
            attributes: FakeScreenCaptureAttribute([true]),
            stableInterval: .milliseconds(5),
            maximumStabilityChecks: 3
        )
        #expect(await verifier.waitUntilWritten(file) == false)
    }
}

// MARK: - Konum

@Suite("Raf: ekran görüntüsü klasörü")
struct ScreenshotLocationTests {
    private func suite() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "edgelark.tests.screencapture.\(UUID().uuidString)"))
    }

    @Test("Ayar yoksa ~/Desktop")
    func defaultsToDesktop() throws {
        #expect(ScreenshotLocation.resolve(defaults: try suite()) == ScreenshotLocation.desktop)
        #expect(ScreenshotLocation.resolve(defaults: nil) == ScreenshotLocation.desktop)
        #expect(ScreenshotLocation.desktop.path.hasSuffix("/Desktop"))
    }

    @Test("Tilde genişletilir, klasör varsa kullanılır")
    func expandsTilde() throws {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let name = "edgelark-shot-\(UUID().uuidString)"
        let folder = home.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let defaults = try suite()
        defaults.set("~/\(name)", forKey: ScreenshotLocation.locationKey)
        #expect(ScreenshotLocation.resolve(defaults: defaults).path == folder.standardizedFileURL.path)
    }

    @Test("Olmayan ya da dosya olan konum ~/Desktop'a düşer")
    func invalidLocationFallsBack() throws {
        let defaults = try suite()
        defaults.set("/yok/böyle/bir/klasör", forKey: ScreenshotLocation.locationKey)
        #expect(ScreenshotLocation.resolve(defaults: defaults) == ScreenshotLocation.desktop)
        defaults.set("   ", forKey: ScreenshotLocation.locationKey)
        #expect(ScreenshotLocation.resolve(defaults: defaults) == ScreenshotLocation.desktop)
    }
}

// MARK: - OCR birleştirme

@Suite("Raf: OCR metin birleştirme")
struct ShelfOCRJoinTests {
    private func box(x: CGFloat, y: CGFloat, width: CGFloat = 0.2, height: CGFloat = 0.04) -> CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }

    @Test("Satırlar yukarıdan aşağıya, parçalar soldan sağa dizilir")
    func readingOrder() {
        let fragments = [
            ShelfOCR.Fragment("alt satır", boundingBox: box(x: 0.1, y: 0.2)),
            ShelfOCR.Fragment("dünya", boundingBox: box(x: 0.5, y: 0.805)),
            ShelfOCR.Fragment("Merhaba", boundingBox: box(x: 0.1, y: 0.8)),
            ShelfOCR.Fragment("orta", boundingBox: box(x: 0.1, y: 0.5)),
        ]
        #expect(ShelfOCR.joinedText(fragments) == "Merhaba dünya\norta\nalt satır")
    }

    @Test("Boşluklar kırpılır, boş parçalar atılır, iç boşluk teke iner")
    func whitespaceCleanup() {
        let fragments = [
            ShelfOCR.Fragment("  Build   succeeded \n", boundingBox: box(x: 0.1, y: 0.9)),
            ShelfOCR.Fragment("   ", boundingBox: box(x: 0.1, y: 0.5)),
            ShelfOCR.Fragment("", boundingBox: box(x: 0.1, y: 0.3)),
            ShelfOCR.Fragment("0 hata", boundingBox: box(x: 0.1, y: 0.1)),
        ]
        #expect(ShelfOCR.joinedText(fragments) == "Build succeeded\n0 hata")
    }

    @Test("Metin yoksa boş dize")
    func emptyInput() {
        #expect(ShelfOCR.joinedText([]).isEmpty)
    }

    @Test("Uzun metin üst sınıra kırpılır")
    func truncatesLongText() {
        let long = String(repeating: "a", count: ShelfOCR.maximumTextLength + 500)
        let text = ShelfOCR.joinedText([ShelfOCR.Fragment(long, boundingBox: box(x: 0, y: 0.5))])
        #expect(text.count == ShelfOCR.maximumTextLength)
    }

    @Test("Sahte tanıyıcıyla veri kaynağı okunur; bozuk veri hata verir")
    func recognizerInjection() async throws {
        let ocr = ShelfOCR { _ in
            [ShelfOCR.Fragment("İkinci", boundingBox: CGRect(x: 0, y: 0.1, width: 0.3, height: 0.05)),
             ShelfOCR.Fragment("Birinci", boundingBox: CGRect(x: 0, y: 0.7, width: 0.3, height: 0.05))]
        }
        let png = try #require(ShelfOCRTestImage.png(lines: ["x"]))
        #expect(try await ocr.recognizeText(in: .data(png)) == "Birinci\nİkinci")
        await #expect(throws: ShelfOCR.Failure.unreadableImage) {
            try await ocr.recognizeText(in: .data(Data("görsel değil".utf8)))
        }
        await #expect(throws: ShelfOCR.Failure.unreadableImage) {
            try await ocr.recognizeText(in: .file(URL(fileURLWithPath: "/yok/böyle.png")))
        }
    }
}

/// Metin çizilmiş PNG; gerçek Vision denemeleri ve anlık görüntüler için.
nonisolated enum ShelfOCRTestImage {
    static func png(lines: [String], size: CGSize = CGSize(width: 900, height: 320)) -> Data? {
        let image = NSImage(size: size, flipped: true) { rect in
            NSColor.white.setFill()
            rect.fill()
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 34),
                .foregroundColor: NSColor.black,
            ]
            for (index, line) in lines.enumerated() {
                (line as NSString).draw(at: NSPoint(x: 30, y: 40 + CGFloat(index) * 80), withAttributes: attributes)
            }
            return true
        }
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}

// MARK: - Codable geriye uyum

@Suite("Raf: OCR alanları geriye uyumlu")
struct ShelfOCRCodableTests {
    @Test("Eski öğe JSON'u recognizedText nil, isScreenshot false çözülür")
    func legacyItemJSON() throws {
        let json = """
        {"id":"7B0E8B7C-2C6A-4C43-9A3E-2B0A8C1F0A11","addedAt":0,"kind":"text","text":"eski"}
        """
        let item = try JSONDecoder().decode(ShelfItem.self, from: Data(json.utf8))
        #expect(item.recognizedText == nil)
        #expect(item.isScreenshot == false)
        #expect(item.content == .text("eski"))
    }

    @Test("Yeni alanlar gidiş-dönüşte korunur; varsayılanlar JSON'a yazılmaz")
    func roundTrip() throws {
        let item = ShelfItem(
            content: .file(URL(fileURLWithPath: "/tmp/Ekran Resmi.png"), bookmark: Data([1])),
            recognizedText: "Merhaba\ndünya",
            isScreenshot: true
        )
        let decoded = try JSONDecoder().decode(ShelfItem.self, from: JSONEncoder().encode(item))
        #expect(decoded == item)

        let plain = try JSONEncoder().encode(ShelfItem(content: .text("x")))
        let object = try #require(JSONSerialization.jsonObject(with: plain) as? [String: Any])
        #expect(object["recognizedText"] == nil)
        #expect(object["isScreenshot"] == nil)
    }

    @Test("Eski index.json yüklenir; OCR sonucu diske yazılır ve geri okunur")
    func legacyIndexOnDisk() async throws {
        let directory = try ScreenshotTemporaryDirectory()
        let legacy = """
        {
          "version" : 1,
          "items" : [
            { "addedAt" : "2026-01-01T10:00:00Z", "id" : "7B0E8B7C-2C6A-4C43-9A3E-2B0A8C1F0A11",
              "kind" : "file", "url" : "file:///tmp/eski.png", "bookmark" : "" },
            { "addedAt" : "2026-01-01T09:00:00Z", "id" : "7B0E8B7C-2C6A-4C43-9A3E-2B0A8C1F0A12",
              "kind" : "text", "text" : "not" }
          ]
        }
        """
        try Data(legacy.utf8).write(to: directory.url.appending(path: "index.json"))

        let store = ShelfStore(directory: directory.url)
        let items = try await store.items()
        #expect(items.count == 2)
        #expect(items.allSatisfy { $0.recognizedText == nil && !$0.isScreenshot })
        #expect(items.first?.needsOCR == true, "eski görsel dosyası panel açılınca taranmalı")
        #expect(items.last?.needsOCR == false)

        let id = try #require(items.first?.id)
        try await store.setRecognizedText("fatura 1234", forID: id)
        let reopened = try await ShelfStore(directory: directory.url).items()
        #expect(reopened.first?.recognizedText == "fatura 1234")
        #expect(reopened.first?.needsOCR == false)
    }
}

// MARK: - Arama ve görünen metinler

@Suite("Raf: OCR arama ve alt yazı")
struct ShelfOCRSearchTests {
    @Test("items(matching:) ad ve OCR metninde, aksan/harf duyarsız arar")
    func searchMatchesNameAndOCR() async throws {
        let directory = try ScreenshotTemporaryDirectory()
        let store = ShelfStore(directory: directory.url)
        let shot = ShelfItem(
            addedAt: .now,
            content: .file(URL(fileURLWithPath: "/tmp/Ekran Resmi 10.00.png"), bookmark: Data()),
            recognizedText: "Iğdır Şube TOPLAM 1.250 ₺\nfatura no 42",
            isScreenshot: true
        )
        let note = ShelfItem(addedAt: .now.addingTimeInterval(-10), content: .text("toplantı notu"))
        try await store.add(shot)
        try await store.add(note)

        #expect(try await store.items(matching: "igdir sube").map(\.id) == [shot.id])
        #expect(try await store.items(matching: "FATURA").map(\.id) == [shot.id])
        #expect(try await store.items(matching: "ekran resmi").map(\.id) == [shot.id])
        #expect(try await store.items(matching: "top").map(\.id) == [shot.id, note.id])
        #expect(try await store.items(matching: "fatura notu").isEmpty)
        #expect(try await store.items(matching: "  ").count == 2)
    }

    @Test("Alt yazı OCR'ın ilk dolu satırıdır; yoksa kaynak")
    func subtitleUsesFirstLine() {
        var item = ShelfItem(content: .file(URL(fileURLWithPath: "/tmp/shots/a.png"), bookmark: Data()), isScreenshot: true)
        #expect(item.subtitle == "shots")
        item.recognizedText = ""
        #expect(item.subtitle == "shots")
        item.recognizedText = "\n  \n  İlk satır  \nikinci"
        #expect(item.subtitle == "İlk satır")
        #expect(item.accessibilityLabel == "Ekran Görüntüsü: a.png")
    }

    @Test("OCR adayları: görsel, ekran görüntüsü, görsel dosyası")
    func candidates() {
        #expect(ShelfItem(content: .image(Data())).isOCRCandidate)
        #expect(ShelfItem(content: .file(URL(fileURLWithPath: "/tmp/a.jpg"), bookmark: Data())).isOCRCandidate)
        #expect(ShelfItem(content: .file(URL(fileURLWithPath: "/tmp/a.pdf"), bookmark: Data())).isOCRCandidate == false)
        #expect(ShelfItem(content: .file(URL(fileURLWithPath: "/tmp/a"), bookmark: Data()), isScreenshot: true).isOCRCandidate)
        #expect(ShelfItem(content: .text("x")).isOCRCandidate == false)
        #expect(ShelfItem(content: .image(Data()), recognizedText: "").needsOCR == false)
    }
}

// MARK: - Tercihler

@Suite("Raf: ekran görüntüsü tercihleri")
struct ShelfScreenshotPreferenceTests {
    @Test("İkisi de varsayılan açık, kalıcı ve kapatılabilir")
    func defaults() throws {
        let name = "edgelark.tests.shelfshot.\(UUID().uuidString)"
        let suite = try #require(UserDefaults(suiteName: name))
        let settings = EdgelarkSettings(defaults: suite)
        #expect(settings.shelfCapturesScreenshots)
        #expect(settings.shelfRevealsOnScreenshot)
        settings.shelfCapturesScreenshots = false
        settings.shelfRevealsOnScreenshot = false
        #expect(suite.bool(forKey: "shelf.capturesScreenshots") == false)
        #expect(suite.object(forKey: "shelf.revealsOnScreenshot") as? Bool == false)
        let reread = EdgelarkSettings(defaults: suite)
        #expect(reread.shelfCapturesScreenshots == false)
        #expect(reread.shelfRevealsOnScreenshot == false)
        #expect(EdgelarkDefaultsKeys.shelfCapturesScreenshots.name == "shelf.capturesScreenshots")
        #expect(EdgelarkDefaultsKeys.shelfRevealsOnScreenshot.name == "shelf.revealsOnScreenshot")
    }
}

// MARK: - Modül ve izleyici (AppKit)

nonisolated final class ShelfScreenshotModuleTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "edgelark-shelf-shotmod-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    @MainActor
    private func makeModule(
        center: NotificationCenter,
        configure: (EdgelarkSettings) -> Void = { _ in }
    ) throws -> ShelfModule {
        let suite = try XCTUnwrap(UserDefaults(suiteName: "edgelark.tests.shelfshot.\(UUID().uuidString)"))
        let settings = EdgelarkSettings(defaults: suite)
        configure(settings)
        let ocr = ShelfOCR { _ in
            [ShelfOCR.Fragment("Build succeeded", boundingBox: CGRect(x: 0.1, y: 0.8, width: 0.4, height: 0.05)),
             ShelfOCR.Fragment("0 hata", boundingBox: CGRect(x: 0.1, y: 0.4, width: 0.2, height: 0.05))]
        }
        return ShelfModule(
            store: ShelfStore(directory: directory.appending(path: "shelf", directoryHint: .isDirectory)),
            settings: settings,
            thumbnailer: ShelfThumbnailer(),
            ocr: ocr,
            center: center
        )
    }

    private func writeScreenshot(named name: String = "Ekran Resmi 2026-09-21 10.00.00.png") throws -> URL {
        let url = directory.appending(path: name)
        try XCTUnwrap(ShelfOCRTestImage.png(lines: ["Build succeeded"])).write(to: url)
        return url
    }

    @MainActor
    func testIngestTagsProjectRevealsAndRecognizesText() async throws {
        let center = NotificationCenter()
        let module = try makeModule(center: center)
        await module.awaitPendingWork()
        let project = Project(root: URL(fileURLWithPath: "/tmp/edgelark"), name: "edgelark")
        module.contextDidChange(WorkContext(project: project))

        let expand = XCTNSNotificationExpectation(name: .edgelarkModuleRequestsExpand, object: nil, notificationCenter: center)
        expand.handler = { note in
            note.userInfo?[EdgelarkModuleNotification.moduleIDKey] as? String == "shelf"
                && note.userInfo?["reason"] as? String == "screenshot"
        }

        let url = try writeScreenshot()
        let item = await module.ingestScreenshot(at: url)
        await fulfillment(of: [expand], timeout: 1)

        let added = try XCTUnwrap(item)
        XCTAssertTrue(added.isScreenshot)
        XCTAssertEqual(added.projectID, project.id)
        XCTAssertEqual(module.sections.project.map(\.id), [added.id])
        XCTAssertEqual(module.freshScreenshotID, added.id)
        XCTAssertEqual(module.freshScreenshotToken, 1)

        await module.awaitPendingOCR()
        XCTAssertEqual(module.items.first?.recognizedText, "Build succeeded\n0 hata")
        XCTAssertEqual(module.items.first?.subtitle, "Build succeeded")
        XCTAssertEqual(module.items(matching: "hata").map(\.id), [added.id])

        // Aynı dosya ikinci kez gelmez.
        let again = await module.ingestScreenshot(at: url)
        XCTAssertNil(again)
        XCTAssertEqual(module.items.count, 1)
    }

    @MainActor
    func testPreferencesDisableCaptureAndReveal() async throws {
        let center = NotificationCenter()
        let posted = FakeScreenCaptureAttribute([])
        let token = center.addObserver(forName: .edgelarkModuleRequestsExpand, object: nil, queue: nil) { _ in
            // Sayaç olarak sahte sağlayıcının çağrı sayısı kullanılır (kilitli, Sendable).
            _ = posted.isScreenCapture(URL(fileURLWithPath: "/"))
        }
        defer { center.removeObserver(token) }

        let off = try makeModule(center: center) { $0.shelfCapturesScreenshots = false }
        await off.awaitPendingWork()
        let none = await off.ingestScreenshot(at: try writeScreenshot(named: "a.png"))
        XCTAssertNil(none)
        XCTAssertTrue(off.items.isEmpty)

        let quiet = try makeModule(center: center) { $0.shelfRevealsOnScreenshot = false }
        await quiet.awaitPendingWork()
        let item = await quiet.ingestScreenshot(at: try writeScreenshot(named: "b.png"))
        XCTAssertNotNil(item)
        XCTAssertEqual(posted.callCount, 0, "tercih kapalıyken panel açılmaz")
        XCTAssertNotNil(quiet.freshScreenshotID, "rozet yine de görünür")
        await quiet.awaitPendingOCR()
    }

    @MainActor
    func testPanelAppearanceRecognizesMissingText() async throws {
        let module = try makeModule(center: NotificationCenter())
        await module.awaitPendingWork()
        module.add(.text("metin OCR'lanmaz"))
        await module.awaitPendingWork()
        await module.awaitPendingOCR()
        XCTAssertNil(module.items.first?.recognizedText)

        module.add(.image(try XCTUnwrap(ShelfOCRTestImage.png(lines: ["x"]))))
        await module.awaitPendingWork()
        await module.awaitPendingOCR()
        XCTAssertEqual(module.items.first?.recognizedText, "Build succeeded\n0 hata")

        module.panelWillAppear(on: .trailing)
        await module.awaitPendingOCR()
        XCTAssertEqual(module.items.filter(\.needsOCR).count, 0)
        module.panelWillDisappear()
    }

    @MainActor
    func testCopyRecognizedTextAndDragOffersFileAndText() async throws {
        let url = try writeScreenshot()
        let item = ShelfItem(
            content: .file(url, bookmark: try ShelfStore.bookmark(for: url)),
            recognizedText: "Merhaba dünya",
            isScreenshot: true
        )
        let module = try makeModule(center: NotificationCenter())
        await module.awaitPendingWork()

        let pasteboard = NSPasteboard(name: NSPasteboard.Name("edgelark.tests.ocr.\(UUID().uuidString)"))
        module.copyRecognizedText(item, to: pasteboard)
        XCTAssertEqual(pasteboard.string(forType: .string), "Merhaba dünya")
        pasteboard.releaseGlobally()

        let provider = ShelfDragWriter.itemProvider(for: item)
        XCTAssertTrue(provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier))
        XCTAssertTrue(provider.hasItemConformingToTypeIdentifier(UTType.utf8PlainText.identifier))

        let text: String? = await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(for: .utf8PlainText) { data, _ in
                continuation.resume(returning: data.flatMap { String(data: $0, encoding: .utf8) })
            }
        }
        XCTAssertEqual(text, "Merhaba dünya")
        let fileData: Data? = await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(for: .fileURL) { data, _ in
                continuation.resume(returning: data)
            }
        }
        let fileURL = fileData.flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
        XCTAssertEqual(fileURL?.standardizedFileURL.path, url.standardizedFileURL.path)

        // OCR metni olmayan dosya düz metin sunmaz (NSURL'in kendi yolu dışında).
        let plain = ShelfItem(content: .file(url, bookmark: Data()))
        let plainProvider = ShelfDragWriter.itemProvider(for: plain)
        XCTAssertTrue(plainProvider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier))
    }

    @MainActor
    func testWatcherReportsOnlyVerifiedNewFiles() async throws {
        let watched = directory.appending(path: "watched", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: watched, withIntermediateDirectories: true)
        // Önceden var olan dosya bildirilmez.
        try Data(repeating: 1, count: 64).write(to: watched.appending(path: "eski.png"))

        let attributes = FakeScreenCaptureAttribute([], then: true)
        let watcher = ScreenshotWatcher(
            resolveDirectory: { watched },
            verifier: fastVerifier(attributes),
            locationCheckInterval: .seconds(60)
        )
        var reported: [String] = []
        watcher.onScreenshot = { reported.append($0.lastPathComponent) }
        watcher.start()
        defer { watcher.stop() }
        XCTAssertEqual(watcher.directory?.standardizedFileURL, watched.standardizedFileURL)

        // Gizli geçici dosya atlanır; görünür dosya doğrulanıp bildirilir.
        try Data(repeating: 2, count: 64).write(to: watched.appending(path: ".Ekran Resmi geçici.png"))
        try Data(repeating: 3, count: 256).write(to: watched.appending(path: "Screenshot 1.png"))

        let deadline = Date.now.addingTimeInterval(3)
        while reported.isEmpty, Date.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(reported, ["Screenshot 1.png"])

        // Tercih kapalıyken yeni dosya doğrulanmaz bile.
        watcher.isEnabled = { false }
        let callsBefore = attributes.callCount
        try Data(repeating: 4, count: 64).write(to: watched.appending(path: "Screenshot 2.png"))
        watcher.scan()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(reported, ["Screenshot 1.png"])
        XCTAssertEqual(attributes.callCount, callsBefore)
    }

    /// Klasör silinip yeniden oluşturulursa izleme ölü düğümde kalmaz, yeniden kurulur.
    @MainActor
    func testWatcherRearmsAfterDirectoryRecreated() async throws {
        let watched = directory.appending(path: "watched3", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: watched, withIntermediateDirectories: true)
        let watcher = ScreenshotWatcher(
            resolveDirectory: { watched },
            verifier: fastVerifier(FakeScreenCaptureAttribute([], then: true)),
            locationCheckInterval: .seconds(60)
        )
        var reported: [String] = []
        watcher.onScreenshot = { reported.append($0.lastPathComponent) }
        watcher.start()
        defer { watcher.stop() }

        try FileManager.default.removeItem(at: watched)
        try FileManager.default.createDirectory(at: watched, withIntermediateDirectories: true)
        // Yeniden kurulma ~0,5 sn sonra.
        try await Task.sleep(for: .milliseconds(900))
        try Data(repeating: 5, count: 128).write(to: watched.appending(path: "Screenshot yeni.png"))

        let deadline = Date.now.addingTimeInterval(3)
        while reported.isEmpty, Date.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(reported, ["Screenshot yeni.png"])
    }

    @MainActor
    func testWatcherRejectsNonScreenshots() async throws {
        let watched = directory.appending(path: "watched2", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: watched, withIntermediateDirectories: true)
        let attributes = FakeScreenCaptureAttribute([], then: false)
        let watcher = ScreenshotWatcher(resolveDirectory: { watched }, verifier: fastVerifier(attributes))
        var reported: [URL] = []
        watcher.onScreenshot = { reported.append($0) }
        watcher.start()
        defer { watcher.stop() }

        try Data(repeating: 1, count: 64).write(to: watched.appending(path: "Ekran Resmi 2026.png"))
        let deadline = Date.now.addingTimeInterval(1.5)
        while attributes.callCount == 0, Date.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertGreaterThan(attributes.callCount, 0)
        XCTAssertTrue(reported.isEmpty, "adı ekran görüntüsüne benzese de öznitelik false")
    }
}
