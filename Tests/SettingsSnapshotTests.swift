import AppKit
import SwiftUI
import XCTest

@testable import Edgelark

/// Ayarlar ve onboarding'in görsel denetimi: her sekme ve her adım, açık ve koyu
/// görünümde PNG'ye basılır. Test "geçti" demek görüntülerin üretildiği demektir;
/// tasarımın doğruluğu PNG'lere bakılarak denetlenir.
///
/// Çıktı dizini `EDGELARK_SNAPSHOT_DIR` ortam değişkenidir; `xcodebuild`'e
/// `TEST_RUNNER_EDGELARK_SNAPSHOT_DIR=/yol make test` ile geçer. Verilmezse geçici
/// dizin altına `edgelark-design/` yazılır ve yol test günlüğüne düşer.
///
/// Sınıf `nonisolated`, üyeler `@MainActor` ve `async`: varsayılan MainActor
/// izolasyonundaki sınıflar senkron testte görev bağlamı dışında serbest kalınca
/// çöküyor (bkz. `SettingsModelTests` notu).
nonisolated final class SettingsSnapshotTests: XCTestCase {
    // MARK: Ayarlar

    @MainActor
    func testSettingsPanesRender() async throws {
        // Gerçek pencere açar (~10 sn); yalnız tasarım geçişinde, açıkça istenince koşar:
        // TEST_RUNNER_EDGELARK_SNAPSHOT_DIR=<dizin> make test
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EDGELARK_SNAPSHOT_DIR"] != nil, "EDGELARK_SNAPSHOT_DIR verilmedi")

        for pane in SettingsPane.allCases {
            for dark in [false, true] {
                let model = SettingsModel.preview
                model.selectedPane = pane
                let url = try await Self.capture(
                    SettingsRootView(model: model),
                    size: SettingsRootView.windowSize,
                    dark: dark,
                    name: "settings-\(pane.rawValue)"
                )
                XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), url.path)
            }
        }
    }

    // MARK: Onboarding

    @MainActor
    func testOnboardingStepsRender() async throws {
        // Gerçek pencere açar (~10 sn); yalnız tasarım geçişinde, açıkça istenince koşar:
        // TEST_RUNNER_EDGELARK_SNAPSHOT_DIR=<dizin> make test
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EDGELARK_SNAPSHOT_DIR"] != nil, "EDGELARK_SNAPSHOT_DIR verilmedi")

        for step in OnboardingStep.allCases {
            for dark in [false, true] {
                let model = SettingsModel.preview
                let url = try await Self.capture(
                    OnboardingView(model: model, initialStep: step) {},
                    size: OnboardingView.size,
                    dark: dark,
                    name: "onboarding-\(step.ordinal)-\(step)"
                )
                XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), url.path)
            }
        }
    }

    // MARK: - Yakalama

    /// Görünümü gerçek bir `NSWindow` içinde gösterip ekrandaki hâlini yazar.
    ///
    /// Koyu görünüm pencere `appearance`'ıyla verilir ki hem SwiftUI hem AppKit
    /// katmanları aynı temayı görsün. Ölçek ekranın kendi ölçeğidir (Retina'da 2×).
    @MainActor
    private static func capture(
        _ content: some View,
        size: CGSize,
        dark: Bool,
        name: String
    ) async throws -> URL {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.titlebarAppearsTransparent = true
        let host = NSHostingView(rootView: content)
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        // Ekran dışındaki pencerede `NavigationSplitView` sütunlarını kurmuyor;
        // pencere ekranda ve anahtar olmalı ki sidebar ve vurgulu düğmeler
        // gerçek (etkin) hâlleriyle çizilsin.
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }

        // SwiftUI'nin AppKit destekli katmanları (split view, liste) bir run-loop
        // turu sonra yerleşir; `.task` ile tazelenen izin rozetleri de burada dolar.
        for _ in 0..<4 {
            host.layoutSubtreeIfNeeded()
            // `Task.sleep` ana aktörü boşaltır ama tablo görünümleri satırlarını
            // ancak ana run-loop'un varsayılan modunda döner; onu açıkça döndür.
            spinMainRunLoop(seconds: 0.15)
            try await Task.sleep(for: .milliseconds(50))
        }
        window.displayIfNeeded()

        let directory = try outputDirectory()
        let url = directory.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png")
        let png = try windowImage(window)
        try png.write(to: url, options: .atomic)
        return url
    }

    /// Pencerenin ekrandaki hâlini pencere sunucusundan PNG olarak alır.
    ///
    /// `cacheDisplay` ve `CALayer.render` SwiftUI'nin `_NSGraphicsView` katmanlarını
    /// (Form, List, sidebar) boş bırakıyor; `ImageRenderer` ise AppKit destekli
    /// denetimleri hiç çizmiyor. Gerçek görüntü yalnız pencere sunucusunda var.
    /// `CGWindowListCreateImage` Swift'te "kullanılamaz" işaretli ama kendi
    /// penceremiz için ekran kaydı izni istemeden çalışıyor; `dlsym` ile çağrılır.
    @MainActor
    private static func windowImage(_ window: NSWindow) throws -> Data {
        typealias CreateImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW),
              let symbol = dlsym(handle, "CGWindowListCreateImage")
        else { throw SnapshotError.capture }
        let createImage = unsafeBitCast(symbol, to: CreateImage.self)
        let options = CGWindowImageOption.boundsIgnoreFraming.rawValue | CGWindowImageOption.bestResolution.rawValue
        guard let image = createImage(
            .null,
            CGWindowListOption.optionIncludingWindow.rawValue,
            CGWindowID(window.windowNumber),
            options
        )?.takeRetainedValue(), image.width > 1 else {
            throw SnapshotError.capture
        }
        guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw SnapshotError.encode
        }
        return png
    }

    /// `RunLoop.run(until:)` async bağlamdan çağrılamaz; senkron sarmalayıcı.
    @MainActor
    private static func spinMainRunLoop(seconds: TimeInterval) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }

    private static func outputDirectory() throws -> URL {
        let environment = ProcessInfo.processInfo.environment["EDGELARK_SNAPSHOT_DIR"]
        let directory = environment.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("edgelark-design", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private enum SnapshotError: Error {
        case capture
        case encode
    }
}
