import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import Edgelark

// MARK: - Tür tespiti

@Suite("Raf: tür tespiti")
struct ShelfDraftDetectionTests {
    @Test("Dosya URL'si dosyadır, web URL'si bağlantıdır")
    func urlClassification() {
        #expect(ShelfDraft(url: URL(fileURLWithPath: "/tmp/a.txt")) == .file(URL(fileURLWithPath: "/tmp/a.txt")))
        let web = URL(string: "https://example.com/x")!
        #expect(ShelfDraft(url: web) == .link(web))
    }

    @Test("Bağlantıya benzeyen metin bağlantıya yükseltilir")
    func urlLikeStringBecomesLink() {
        #expect(ShelfDraft(string: "  https://example.com/path?q=1 \n") == .link(URL(string: "https://example.com/path?q=1")!))
        #expect(ShelfDraft(string: "mailto:a@b.co")?.kind == .link)
        #expect(ShelfDraft(string: "file:///tmp/x.pdf")?.kind == .file)
    }

    @Test("Şemasız veya boşluklu metin bağlantı sayılmaz")
    func plainTextStaysText() {
        #expect(ShelfDraft(string: "example.com") == .text("example.com"))
        #expect(ShelfDraft(string: "bak: https://example.com") == .text("bak: https://example.com"))
        #expect(ShelfDraft(string: "https://") == .text("https://"))
        #expect(ShelfDraft(string: "çok satırlı\nmetin")?.kind == .text)
    }

    @Test("Boş metin rafa girmez")
    func emptyStringIsNil() {
        #expect(ShelfDraft(string: "") == nil)
        #expect(ShelfDraft(string: "   \n\t") == nil)
    }

    @Test("Dosya simgesi içerik türüne göre incelir")
    func fileSymbols() {
        let pdf = ShelfItem(content: .file(URL(fileURLWithPath: "/tmp/rapor.pdf"), bookmark: Data()))
        let png = ShelfItem(content: .file(URL(fileURLWithPath: "/tmp/ekran.png"), bookmark: Data()))
        let folder = ShelfItem(content: .file(URL(fileURLWithPath: "/tmp/klasör/", isDirectory: true), bookmark: Data()))
        #expect(pdf.symbolName == "doc.richtext")
        #expect(png.symbolName == "photo")
        #expect(folder.symbolName == "folder")
    }

    @Test("Görünen ad ve erişilebilirlik etiketi tür + ad biçimindedir")
    func displayNamesAndAccessibility() {
        let text = ShelfItem(content: .text("ilk satır\nikinci satır"))
        #expect(text.displayName == "ilk satır")
        #expect(text.accessibilityLabel == "Metin: ilk satır")

        let link = ShelfItem(content: .link(URL(string: "https://developer.apple.com/docs")!, title: nil))
        #expect(link.displayName == "developer.apple.com")
        #expect(link.accessibilityLabel == "Bağlantı: developer.apple.com")

        let titled = ShelfItem(content: .link(URL(string: "https://x.y")!, title: "Başlık"))
        #expect(titled.displayName == "Başlık")

        let long = ShelfItem(content: .text(String(repeating: "a", count: 100)))
        #expect(long.displayName.count == ShelfItem.maximumDisplayNameLength + 1)
        #expect(long.displayName.hasSuffix("…"))

        let image = ShelfItem(content: .image(Data(repeating: 0, count: 2048)))
        #expect(image.displayName == "Görsel")
        #expect(image.accessibilityLabel == "Görsel: Görsel")
    }

    @Test("Proje adı depo kökünün son bileşenidir")
    func projectName() {
        let item = ShelfItem(projectID: "/Users/h/code/matchcut", content: .text("x"))
        #expect(item.projectName == "matchcut")
        #expect(ShelfItem(content: .text("x")).projectName == nil)
    }
}

// MARK: - Codable

@Suite("Raf: Codable gidiş-dönüş")
struct ShelfItemCodableTests {
    private static let samples: [ShelfItem] = [
        ShelfItem(
            id: UUID(),
            addedAt: Date(timeIntervalSince1970: 1_700_000_000),
            projectID: "/Users/h/code/edgelark",
            content: .file(URL(fileURLWithPath: "/Users/h/Desktop/tasarım.sketch"), bookmark: Data([1, 2, 3]))
        ),
        ShelfItem(content: .link(URL(string: "https://example.com/a?b=c")!, title: "Örnek")),
        ShelfItem(content: .link(URL(string: "https://example.com")!, title: nil)),
        ShelfItem(content: .text("çok satırlı\nmetin — ü ğ ş")),
        ShelfItem(content: .image(Data((0..<64).map { UInt8($0) }))),
    ]

    @Test("Dört tür de kayıpsız kodlanır")
    func roundTrip() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        for sample in Self.samples {
            let data = try encoder.encode(sample)
            let decoded = try decoder.decode(ShelfItem.self, from: data)
            #expect(decoded.id == sample.id)
            #expect(decoded.projectID == sample.projectID)
            #expect(decoded.content == sample.content)
            #expect(abs(decoded.addedAt.timeIntervalSince(sample.addedAt)) < 1)
        }
    }

    @Test("JSON'da tür ayırıcı 'kind' anahtarı vardır")
    func kindDiscriminator() throws {
        let data = try JSONEncoder().encode(ShelfItem(content: .text("x")))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["kind"] as? String == "text")
        #expect(object["text"] as? String == "x")
        #expect(object["image"] == nil)
    }

    @Test("Liste olarak da kodlanır")
    func arrayRoundTrip() throws {
        let data = try JSONEncoder().encode(Self.samples)
        let decoded = try JSONDecoder().decode([ShelfItem].self, from: data)
        #expect(decoded.map(\.content) == Self.samples.map(\.content))
    }
}

// MARK: - Proje filtreleme

@Suite("Raf: proje filtreleme")
struct ShelfSectionsTests {
    private func item(_ text: String, project: String?, at seconds: TimeInterval) -> ShelfItem {
        ShelfItem(addedAt: Date(timeIntervalSince1970: seconds), projectID: project, content: .text(text))
    }

    @Test("Aktif proje üstte, gerisi Genel'de, hiçbir öğe kaybolmaz")
    func partitionByProject() {
        let items = [
            item("a", project: "/p/one", at: 10),
            item("b", project: nil, at: 20),
            item("c", project: "/p/two", at: 30),
            item("d", project: "/p/one", at: 40),
        ]
        let sections = ShelfSections.partition(items, activeProjectID: "/p/one")
        #expect(sections.project.map(\.displayName) == ["d", "a"])
        #expect(sections.general.map(\.displayName) == ["c", "b"])
        #expect(sections.count == items.count)
    }

    @Test("Proje yokken her şey Genel'dedir, en yeni başta")
    func noProjectShowsEverything() {
        let items = [
            item("eski", project: "/p/one", at: 1),
            item("yeni", project: nil, at: 2),
        ]
        let sections = ShelfSections.partition(items, activeProjectID: nil)
        #expect(sections.project.isEmpty)
        #expect(sections.general.map(\.displayName) == ["yeni", "eski"])
    }

    @Test("Boş raf")
    func empty() {
        let sections = ShelfSections.partition([], activeProjectID: "/p")
        #expect(sections.isEmpty)
    }
}

// MARK: - Depo

@Suite("Raf: depo")
struct ShelfStoreTests {
    @Test("Ekleme, silme ve kalıcılık")
    func addRemovePersist() async throws {
        let directory = try TemporaryDirectory()
        let store = ShelfStore(directory: directory.url)

        let link = try await store.add(.link(URL(string: "https://example.com")!), projectID: "/p/one")
        let text = try await store.add(.text("merhaba"), projectID: nil)
        #expect(try await store.items().map(\.id) == [text.id, link.id])

        // Yeni bir örnek diskten okur — önbellek değil.
        let reopened = ShelfStore(directory: directory.url)
        let loaded = try await reopened.items()
        #expect(loaded.count == 2)
        #expect(loaded.first?.content == .text("merhaba"))
        #expect(loaded.last?.projectID == "/p/one")

        let remaining = try await store.remove(id: link.id)
        #expect(remaining.map(\.id) == [text.id])
        #expect(try await ShelfStore(directory: directory.url).items().count == 1)

        // Olmayan kimliği silmek hata değildir.
        _ = try await store.remove(id: UUID())
    }

    @Test("Dosya taslağı bookmark alır ve dosya çözümlenir")
    func fileDraftGetsBookmark() async throws {
        let directory = try TemporaryDirectory()
        let file = directory.url.appending(path: "belge.txt")
        try Data("x".utf8).write(to: file)
        let store = ShelfStore(directory: directory.url)

        let item = try await store.add(.file(file), projectID: nil)
        guard case let .file(url, bookmark) = item.content else {
            Issue.record("Dosya bekleniyordu: \(item.content)")
            return
        }
        #expect(url.lastPathComponent == "belge.txt")
        #expect(!bookmark.isEmpty)
        #expect(item.resolvedFileURL()?.standardizedFileURL.lastPathComponent == "belge.txt")
    }

    @Test("Olmayan dosya için bookmark hatası yayılır")
    func missingFileFails() async throws {
        let directory = try TemporaryDirectory()
        let store = ShelfStore(directory: directory.url)
        await #expect(throws: ShelfStoreError.self) {
            _ = try await store.add(.file(directory.url.appending(path: "yok.txt")), projectID: nil)
        }
        #expect(try await store.items().isEmpty)
    }

    @Test("Görsel blob'a yazılır, dizine gömülmez, silinince blob da gider")
    func imageBlobs() async throws {
        let directory = try TemporaryDirectory()
        let store = ShelfStore(directory: directory.url)
        let bytes = Data((0..<256).map { UInt8($0 % 256) })

        let item = try await store.add(.image(bytes), projectID: nil)
        let blob = await store.blobURL(for: item.id)
        #expect(FileManager.default.fileExists(atPath: blob.path))
        #expect(try Data(contentsOf: blob) == bytes)

        let index = try String(contentsOf: directory.url.appending(path: "index.json"), encoding: .utf8)
        #expect(index.contains(item.id.uuidString))
        #expect(!index.contains(bytes.base64EncodedString()))

        let reopened = try await ShelfStore(directory: directory.url).items()
        #expect(reopened.first?.content == .image(bytes))

        _ = try await store.remove(id: item.id)
        #expect(!FileManager.default.fileExists(atPath: blob.path))
    }

    @Test("Üst sınır aşılınca en eskiler düşer")
    func limitEvictsOldest() async throws {
        let directory = try TemporaryDirectory()
        let store = ShelfStore(directory: directory.url, maximumItemCount: 3)

        for index in 0..<5 {
            _ = try await store.add(.text("öğe \(index)"), projectID: nil, addedAt: Date(timeIntervalSince1970: TimeInterval(index)))
        }
        let items = try await store.items()
        #expect(items.count == 3)
        #expect(items.map(\.displayName) == ["öğe 4", "öğe 3", "öğe 2"])

        // Sınır küçültülünce fazlalık hemen düşer.
        let trimmed = try await store.setMaximumItemCount(1)
        #expect(trimmed.map(\.displayName) == ["öğe 4"])
        #expect(try await ShelfStore(directory: directory.url).items().count == 1)
    }

    @Test("Düşen görselin blob'u da silinir")
    func evictedImageBlobIsDeleted() async throws {
        let directory = try TemporaryDirectory()
        let store = ShelfStore(directory: directory.url, maximumItemCount: 1)
        let first = try await store.add(.image(Data([1, 2, 3])), projectID: nil, addedAt: Date(timeIntervalSince1970: 1))
        _ = try await store.add(.text("sonra"), projectID: nil, addedAt: Date(timeIntervalSince1970: 2))
        let blob = await store.blobURL(for: first.id)
        #expect(!FileManager.default.fileExists(atPath: blob.path))
    }

    @Test("Proje bazlı toplu silme")
    func removeAllForProject() async throws {
        let directory = try TemporaryDirectory()
        let store = ShelfStore(directory: directory.url)
        _ = try await store.add(.text("a"), projectID: "/p/one")
        _ = try await store.add(.text("b"), projectID: nil)
        _ = try await store.add(.text("c"), projectID: "/p/one")

        let remaining = try await store.removeAll(projectID: "/p/one")
        #expect(remaining.map(\.displayName) == ["b"])
    }

    @Test("Bağlantı başlığı sonradan güncellenir")
    func updatesLinkTitle() async throws {
        let directory = try TemporaryDirectory()
        let store = ShelfStore(directory: directory.url)
        let link = try await store.add(.link(URL(string: "https://example.com")!), projectID: nil)
        try await store.setTitle("Örnek Sayfa", forLinkID: link.id)
        #expect(try await store.items().first?.displayName == "Örnek Sayfa")
    }

    @Test("Bozuk dizin hata olarak yayılır")
    func corruptIndexThrows() async throws {
        let directory = try TemporaryDirectory()
        try Data("{ bozuk".utf8).write(to: directory.url.appending(path: "index.json"))
        let store = ShelfStore(directory: directory.url)
        await #expect(throws: ShelfStoreError.self) {
            _ = try await store.items()
        }
    }

    @Test("Varsayılan yol Application Support altındadır")
    func defaultDirectory() {
        #expect(ShelfStore.defaultDirectory.path.hasSuffix("Application Support/Edgelark/Shelf"))
    }
}

// MARK: - Ayarlar

@Suite("Raf: ayarlar")
struct ShelfSettingsTests {
    @Test("Öğe üst sınırı varsayılanı 200, aralığa kırpılır")
    func maximumItemCount() throws {
        let suite = try #require(UserDefaults(suiteName: "edgelark.tests.\(UUID().uuidString)"))
        let settings = EdgelarkSettings(defaults: suite)
        #expect(settings.shelfMaximumItemCount == 200)
        settings.shelfMaximumItemCount = 5
        #expect(settings.shelfMaximumItemCount == 10)
        settings.shelfMaximumItemCount = 500
        #expect(settings.shelfMaximumItemCount == 500)
    }
}

// MARK: - Sürükleme yönlendirme

@Suite("Raf: sürükleme yönlendirme")
struct DragRouteTests {
    @Test("Dosya, görsel, bağlantı ve metin türleri Raf'a gider")
    func defaultRoutesResolveToShelf() {
        let routes = DragReveal.defaultRoutes
        #expect(DragReveal.module(forPasteboardTypes: ["public.file-url"], routes: routes) == .shelf)
        #expect(DragReveal.module(forPasteboardTypes: ["public.png"], routes: routes) == .shelf)
        #expect(DragReveal.module(forPasteboardTypes: ["public.tiff", "public.url"], routes: routes) == .shelf)
        #expect(DragReveal.module(forPasteboardTypes: ["public.url", "public.utf8-plain-text"], routes: routes) == .shelf)
        #expect(DragReveal.module(forPasteboardTypes: ["public.utf8-plain-text"], routes: routes) == .shelf)
    }

    @Test("Bilinmeyen veya boş tür eşleşmez")
    func unknownTypesDoNotMatch() {
        let routes = DragReveal.defaultRoutes
        #expect(DragReveal.module(forPasteboardTypes: [], routes: routes) == nil)
        #expect(DragReveal.module(forPasteboardTypes: ["com.apple.finder.node", "dyn.abc"], routes: routes) == nil)
        #expect(DragReveal.module(forPasteboardTypes: ["NSFilenamesPboardType"], routes: routes) == nil)
    }

    @Test("Tablo sırası önceliktir")
    func routeOrderIsPriority() {
        let routes = [DragRoute(.text, .notes), DragRoute(.url, .shelf)]
        #expect(DragReveal.module(forPasteboardTypes: ["public.url", "public.utf8-plain-text"], routes: routes) == .notes)
        #expect(DragReveal.module(forPasteboardTypes: ["public.url"], routes: routes) == .shelf)
    }
}

// MARK: - Görsel kodlama

@Suite("Raf: görsel kodlama")
struct ShelfImageCodecTests {
    private func sampleImage() throws -> CGImage {
        let context = try #require(CGContext(
            data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        return try #require(context.makeImage())
    }

    private func encode(_ image: CGImage, as type: UTType) throws -> Data {
        let buffer = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(buffer, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return buffer as Data
    }

    @Test("TIFF PNG'ye çevrilir, PNG olduğu gibi kalır")
    func normalizesTiffToPng() throws {
        let image = try sampleImage()
        let tiff = try encode(image, as: .tiff)
        let normalized = ShelfImageCodec.normalized(tiff)
        #expect(normalized.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]))

        let png = try encode(image, as: .png)
        #expect(ShelfImageCodec.normalized(png) == png)
    }

    @Test("Görsel olmayan veri dokunulmadan döner")
    func nonImageDataPassesThrough() {
        let junk = Data("bu bir görsel değil".utf8)
        #expect(ShelfImageCodec.normalized(junk) == junk)
        #expect(ShelfImageCodec.thumbnail(from: junk, maxPixelSize: 32) == nil)
    }

    @Test("Küçük resim en uzun kenarı sınırlar")
    func thumbnailRespectsMaxSize() throws {
        let png = try encode(try sampleImage(), as: .png)
        let thumbnail = try #require(ShelfImageCodec.thumbnail(from: png, maxPixelSize: 4))
        #expect(max(thumbnail.width, thumbnail.height) <= 4)
    }
}

// MARK: - Yardımcı

/// Test süresince yaşayan geçici klasör; kapsam bitince silinir.
private final class TemporaryDirectory {
    let url: URL

    init() throws {
        url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "edgelark-shelf-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}
