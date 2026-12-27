import AppKit
import SwiftUI
import UniformTypeIdentifiers
import XCTest

@testable import Edgelark

/// Raf modülünün AppKit'e bağlı davranışları: bağlam bölümleme, bırakma,
/// pano ve `PanelWindow` içindeki `NSHostingView`'ın sürükleme türlerini kaydetmesi.
///
/// Sınıf `nonisolated`: `XCTestCase` başlatıcıları nonisolated; üyeler tek tek
/// `@MainActor`.
nonisolated final class ShelfDropTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "edgelark-shelf-drop-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    @MainActor
    private func makeModule() throws -> ShelfModule {
        let suite = try XCTUnwrap(UserDefaults(suiteName: "edgelark.tests.shelf.\(UUID().uuidString)"))
        return ShelfModule(
            store: ShelfStore(directory: directory),
            settings: EdgelarkSettings(defaults: suite),
            thumbnailer: ShelfThumbnailer(),
            center: NotificationCenter()
        )
    }

    // MARK: - Bağlam

    @MainActor
    func testDroppedItemIsTaggedWithActiveProjectAndPartitioned() async throws {
        let module = try makeModule()
        await module.awaitPendingWork()

        module.add(.text("genel not"))
        await module.awaitPendingWork()

        let project = Project(root: URL(fileURLWithPath: "/Users/h/code/matchcut"), name: "matchcut")
        module.contextDidChange(WorkContext(project: project))
        module.add(.text("proje notu"))
        await module.awaitPendingWork()

        XCTAssertEqual(module.items.count, 2)
        XCTAssertEqual(module.sections.project.map(\.displayName), ["proje notu"])
        XCTAssertEqual(module.sections.general.map(\.displayName), ["genel not"])
        XCTAssertEqual(module.sections.project.first?.projectID, project.id)
        XCTAssertEqual(module.scopeTitle, "matchcut")

        // Proje çözümlenemeyince her şey Genel'e düşer, hiçbir şey kaybolmaz.
        module.contextDidChange(.unknown)
        XCTAssertTrue(module.sections.project.isEmpty)
        XCTAssertEqual(module.sections.general.count, 2)
        XCTAssertEqual(module.scopeTitle, "Genel")

        module.remove(try XCTUnwrap(module.items.first))
        await module.awaitPendingWork()
        XCTAssertEqual(module.items.count, 1)
    }

    // MARK: - Bırakma (NSItemProvider)

    @MainActor
    func testHandleDropReadsTextProviderAndDetectsLink() async throws {
        let module = try makeModule()
        await module.awaitPendingWork()

        let text = NSItemProvider(object: "https://example.com/dosya" as NSString)
        let plain = NSItemProvider(object: "düz metin" as NSString)
        XCTAssertTrue(module.handleDrop([text, plain]))

        await waitUntil { module.items.count == 2 }
        await module.awaitPendingWork()
        let kinds = Set(module.items.map(\.kind))
        XCTAssertEqual(kinds, [.link, .text])
    }

    @MainActor
    func testHandleDropReadsFileURLProvider() async throws {
        let module = try makeModule()
        await module.awaitPendingWork()

        let file = directory.appending(path: "bırakılan.txt")
        try Data("x".utf8).write(to: file)
        let provider = NSItemProvider(object: file as NSURL)
        XCTAssertTrue(module.handleDrop([provider]))

        await waitUntil { module.items.count == 1 }
        await module.awaitPendingWork()
        let item = try XCTUnwrap(module.items.first)
        XCTAssertEqual(item.kind, .file)
        XCTAssertEqual(item.displayName, "bırakılan.txt")
        XCTAssertEqual(item.resolvedFileURL()?.lastPathComponent, "bırakılan.txt")
    }

    @MainActor
    func testHandleDropRejectsUnreadableProviders() throws {
        let module = try makeModule()
        let empty = NSItemProvider()
        XCTAssertFalse(module.handleDrop([empty]))
        XCTAssertFalse(module.handleDrop([]))
    }

    // MARK: - Pano (⌘⇧V)

    @MainActor
    func testAddFromPasteboardReadsStringImageAndFile() async throws {
        let module = try makeModule()
        await module.awaitPendingWork()
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("edgelark.tests.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }

        pasteboard.clearContents()
        pasteboard.setString("https://apple.com", forType: .string)
        module.addFromPasteboard(pasteboard)
        await module.awaitPendingWork()
        XCTAssertEqual(module.items.first?.kind, .link)
        XCTAssertEqual(module.transientMessage, "Panodan eklendi")

        pasteboard.clearContents()
        pasteboard.setData(Data([0x89, 0x50, 0x4E, 0x47]), forType: .png)
        module.addFromPasteboard(pasteboard)
        await module.awaitPendingWork()
        XCTAssertEqual(module.items.first?.kind, .image)

        let file = directory.appending(path: "pano.txt")
        try Data("x".utf8).write(to: file)
        pasteboard.clearContents()
        pasteboard.writeObjects([file as NSURL])
        module.addFromPasteboard(pasteboard)
        await module.awaitPendingWork()
        XCTAssertEqual(module.items.first?.kind, .file)

        pasteboard.clearContents()
        module.addFromPasteboard(pasteboard)
        XCTAssertEqual(module.transientMessage, "Panoda uygun içerik yok")
        XCTAssertEqual(module.items.count, 3)
    }

    @MainActor
    func testCopyWritesItemToPasteboard() throws {
        let module = try makeModule()
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("edgelark.tests.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }

        module.copy(ShelfItem(content: .text("kopya")), to: pasteboard)
        XCTAssertEqual(pasteboard.string(forType: .string), "kopya")

        let url = URL(string: "https://example.com")!
        module.copy(ShelfItem(content: .link(url, title: nil)), to: pasteboard)
        XCTAssertEqual(pasteboard.string(forType: .string), url.absoluteString)
        XCTAssertNotNil(pasteboard.data(forType: .URL))
    }

    // MARK: - Dışa sürükleme

    @MainActor
    func testDragProviderExposesExpectedTypes() throws {
        let file = directory.appending(path: "dışarı.txt")
        try Data("x".utf8).write(to: file)
        let bookmark = try file.bookmarkData()

        let fileProvider = ShelfDragWriter.itemProvider(for: ShelfItem(content: .file(file, bookmark: bookmark)))
        XCTAssertTrue(fileProvider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier))

        let linkProvider = ShelfDragWriter.itemProvider(for: ShelfItem(content: .link(URL(string: "https://x.y")!, title: "Başlık")))
        XCTAssertTrue(linkProvider.hasItemConformingToTypeIdentifier(UTType.url.identifier))
        XCTAssertTrue(linkProvider.hasItemConformingToTypeIdentifier("public.url-name"))

        let textProvider = ShelfDragWriter.itemProvider(for: ShelfItem(content: .text("metin")))
        XCTAssertTrue(textProvider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier))

        let imageProvider = ShelfDragWriter.itemProvider(for: ShelfItem(content: .image(Data([1]))))
        XCTAssertTrue(imageProvider.hasItemConformingToTypeIdentifier(UTType.png.identifier))
    }

    // MARK: - PanelWindow bırakma kaydı

    /// `PanelWindow` içindeki `NSHostingView`, SwiftUI `onDrop` nedeniyle sürükleme
    /// türlerini AppKit'e kaydediyor mu? Kayıt yoksa bırakma hiç gelmez.
    @MainActor
    func testPanelWindowHostingViewRegistersDropTypes() async throws {
        let module = try makeModule()
        let window = PanelWindow(
            zone: Zone(.trailing, .center),
            contentRect: CGRect(x: -10_000, y: -10_000, width: 360, height: 560),
            rootView: AnyView(module.expandedView.edgelarkScreenEdge(.trailing))
        )
        defer { window.close() }
        window.setInteractive(true)
        window.orderFrontRegardless()
        window.contentView?.layoutSubtreeIfNeeded()

        await waitUntil { Self.registeredDragTypes(in: window.contentView).isEmpty == false }

        // SwiftUI, `onDrop` için AppKit'e genel türleri (`public.data`, `public.item`)
        // kaydeder ve asıl süzmeyi `draggingEntered`'da yapar. Dolayısıyla beklenen,
        // dosya URL'sinin kayıtlı türlerden birine *uyması*dır.
        let registered = Self.registeredDragTypes(in: window.contentView)
        XCTAssertFalse(registered.isEmpty, "NSHostingView hiçbir sürükleme türü kaydetmedi")
        let acceptsFileURL = registered.contains { type in
            guard let registeredType = UTType(type.rawValue) else { return false }
            return UTType.fileURL.conforms(to: registeredType)
        }
        XCTAssertTrue(acceptsFileURL, "Dosya URL'si kayıtlı türlere uymuyor: \(registered.map(\.rawValue))")
        XCTAssertFalse(window.ignoresMouseEvents, "Açık panel fare/bırakma olaylarını yok saymamalı")
    }

    // MARK: - Yardımcılar

    @MainActor
    private static func registeredDragTypes(in view: NSView?) -> [NSPasteboard.PasteboardType] {
        guard let view else { return [] }
        var types = view.registeredDraggedTypes
        for subview in view.subviews {
            types.append(contentsOf: registeredDragTypes(in: subview))
        }
        return types
    }

    /// Koşul sağlanana ya da süre dolana kadar bekler. MainActor askıdayken ana
    /// döngü serbesttir; sağlayıcı geri çağrıları ve SwiftUI yerleşimi bu arada işler.
    @MainActor
    private func waitUntil(
        timeout: TimeInterval = 5,
        _ condition: @MainActor () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }
}
