import AppKit
import SwiftUI
import XCTest

@testable import Perch

/// Ayarlar ve onboarding'in görsel denetimi: her sekme ve her adım, açık ve koyu
/// görünümde PNG'ye basılır. Test "geçti" demek görüntülerin üretildiği demektir;
/// tasarımın doğruluğu PNG'lere bakılarak denetlenir.
///
/// Çıktı dizini `PERCH_SNAPSHOT_DIR` ortam değişkenidir; `xcodebuild`'e
/// `TEST_RUNNER_PERCH_SNAPSHOT_DIR=/yol make test` ile geçer. Verilmezse geçici
/// dizin altına `perch-design/` yazılır ve yol test günlüğüne düşer.
///
/// Sınıf `nonisolated`, üyeler `@MainActor` ve `async`: varsayılan MainActor
/// izolasyonundaki sınıflar senkron testte görev bağlamı dışında serbest kalınca
/// çöküyor (bkz. `SettingsModelTests` notu).
nonisolated final class SettingsSnapshotTests: XCTestCase {
    // MARK: Ayarlar

    @MainActor
    func testSettingsPanesRender() async throws {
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

    /// Görünümü gerçek bir `NSWindow` içinde barındırıp 2× bitmap olarak yazar.
    ///
    /// `ImageRenderer` yalnız SwiftUI'nin kendi çizdiği katmanları basar; macOS'ta
    /// `List`, `NavigationSplitView`, `Toggle`, `Slider` ve `Picker` AppKit
    /// destekli olduğundan boş çıkar. Pencere ekran dışında açılır, bir tur
    /// bekleyip `cacheDisplay` ile çizilir; koyu görünüm pencere `appearance`'ıyla
    /// verilir ki hem SwiftUI hem AppKit katmanları aynı temayı görsün.
    @MainActor
    private static func capture(
        _ content: some View,
        size: CGSize,
        dark: Bool,
        name: String
    ) async throws -> URL {
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: size),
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
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }

        // SwiftUI'nin AppKit destekli katmanları (split view, liste) bir run-loop
        // turu sonra yerleşir; `.task` ile tazelenen izin rozetleri de burada dolar.
        for _ in 0..<3 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(120))
        }

        let pixelSize = NSSize(width: size.width * 2, height: size.height * 2)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(pixelSize.width),
            pixelsHigh: Int(pixelSize.height),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw SnapshotError.bitmap
        }
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)

        guard let png = rep.representation(using: .png, properties: [:]) else {
            throw SnapshotError.encode
        }
        let directory = try outputDirectory()
        let url = directory.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png")
        try png.write(to: url, options: .atomic)
        return url
    }

    private static func outputDirectory() throws -> URL {
        let environment = ProcessInfo.processInfo.environment["PERCH_SNAPSHOT_DIR"]
        let directory = environment.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("perch-design", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private enum SnapshotError: Error {
        case bitmap
        case encode
    }
}
