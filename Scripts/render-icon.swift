#!/usr/bin/env swift
// Perch marka işaretini kodla çizer: uygulama ikonu, menü çubuğu işareti, landing görselleri.
//
// İşaret: ekranı temsil eden yuvarlak dikdörtgenin üst kenarına tünemiş bir kuş.
// Tüm geometri bu dosyada; hazır görsel yok. Yeniden üretmek için:
//
//   swift Scripts/render-icon.swift            # varsayılan: tüm çıktılar (Sources/App/Assets.xcassets)
//   swift Scripts/render-icon.swift icon A out.png 1024
//   swift Scripts/render-icon.swift icon B out.png 1024
//   swift Scripts/render-icon.swift menubar out.png 36
//
// Ayrıntı: docs/design/brand.md

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Renkler

struct RGB {
    let r, g, b: CGFloat
    init(_ hex: UInt32) {
        r = CGFloat((hex >> 16) & 0xFF) / 255
        g = CGFloat((hex >> 8) & 0xFF) / 255
        b = CGFloat(hex & 0xFF) / 255
    }
    func cg(_ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
}

enum Variant: String {
    /// Derin gece mavisi → menekşe zemin, beyaz işaret.
    case a = "A"
    /// Buzlu açık zemin, koyu işaret.
    case b = "B"

    var backgroundTop: RGB { self == .a ? RGB(0x1A2256) : RGB(0xF7F9FC) }
    var backgroundBottom: RGB { self == .a ? RGB(0x5A3CC8) : RGB(0xD5DEEA) }
    var mark: RGB { self == .a ? RGB(0xFFFFFF) : RGB(0x1B2146) }
}

// MARK: - Geometri (y aşağı; 0…1 birim kare içinde)

/// Kuş silüeti: sağa bakan, tombul, kısa kuyruklu. `rect` kuşun sınır kutusu.
/// Ayaklar kutunun alt kenarına değer — tünek oradadır.
func birdPath(in rect: CGRect) -> CGPath {
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
    }
    let path = CGMutablePath()
    // Gövde + baş tek sürekli eğri: gagadan başlayıp saat yönünde.
    path.move(to: p(1.00, 0.28))                                     // gaga ucu
    path.addLine(to: p(0.85, 0.36))                                  // gaga alt
    path.addCurve(to: p(0.62, 0.88), control1: p(0.93, 0.56), control2: p(0.86, 0.86)) // göğüs
    path.addCurve(to: p(0.22, 0.68), control1: p(0.42, 0.90), control2: p(0.30, 0.80)) // karın
    path.addLine(to: p(0.02, 0.76))                                  // kuyruk alt
    path.addLine(to: p(0.00, 0.62))                                  // kuyruk ucu
    path.addCurve(to: p(0.50, 0.30), control1: p(0.18, 0.44), control2: p(0.34, 0.30)) // sırt
    path.addCurve(to: p(0.70, 0.02), control1: p(0.48, 0.14), control2: p(0.58, 0.02)) // ense
    path.addCurve(to: p(0.86, 0.20), control1: p(0.80, 0.02), control2: p(0.86, 0.10)) // alın
    path.closeSubpath()
    // Ayaklar: tüneğe inen iki kısa bacak.
    let legW = rect.width * 0.055
    for x in [0.44, 0.58] as [CGFloat] {
        let top = p(x, 0.80)
        path.addRoundedRect(
            in: CGRect(x: top.x - legW / 2, y: top.y, width: legW, height: rect.maxY - top.y),
            cornerWidth: legW / 2, cornerHeight: legW / 2
        )
    }
    return path
}

func eyeRect(in rect: CGRect) -> CGRect {
    let d = rect.width * 0.075
    return CGRect(x: rect.minX + 0.72 * rect.width - d / 2, y: rect.minY + 0.16 * rect.height - d / 2, width: d, height: d)
}

func roundedRect(_ r: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

// MARK: - Çizim

func makeContext(_ size: Int) -> CGContext {
    let ctx = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    // y aşağı koordinat, 1024 birimlik tasarım tuvali.
    ctx.translateBy(x: 0, y: CGFloat(size))
    ctx.scaleBy(x: CGFloat(size) / 1024, y: -CGFloat(size) / 1024)
    ctx.interpolationQuality = .high
    ctx.setShouldAntialias(true)
    return ctx
}

/// Ekran + kuş yerleşimi (1024 tuvalde). İkon ve menü işareti aynı oranları paylaşır.
struct Layout {
    let screen: CGRect
    let screenRadius: CGFloat
    let stroke: CGFloat
    let bird: CGRect

    static let icon = Layout(
        screen: CGRect(x: 232, y: 469, width: 560, height: 348),
        screenRadius: 64,
        stroke: 40,
        bird: CGRect(x: 420, y: 207, width: 340, height: 262)
    )
}

func drawIcon(_ variant: Variant, size: Int) -> CGImage {
    let ctx = makeContext(size)
    // macOS ikon ızgarası: 1024 tuval, 824 içerik karesi, ~185 köşe yarıçapı.
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = roundedRect(tile, 185)

    // Zemin + alt gölge.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 10), blur: 20, color: CGColor(gray: 0, alpha: 0.30))
    ctx.addPath(tilePath)
    ctx.setFillColor(variant.backgroundBottom.cg())
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()
    let gradient = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
        colors: [variant.backgroundTop.cg(), variant.backgroundBottom.cg()] as CFArray,
        locations: [0, 1]
    )!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 300, y: 100), end: CGPoint(x: 724, y: 924),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    // Üstten hafif ışık: katman hissi.
    let sheen = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
        colors: [CGColor(gray: 1, alpha: variant == .a ? 0.14 : 0.5), CGColor(gray: 1, alpha: 0)] as CFArray,
        locations: [0, 1]
    )!
    ctx.drawLinearGradient(sheen, start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 520), options: [.drawsBeforeStartLocation])
    ctx.restoreGState()

    // İnce iç kenar çizgisi.
    ctx.saveGState()
    ctx.addPath(roundedRect(tile.insetBy(dx: 1.5, dy: 1.5), 183.5))
    ctx.setStrokeColor(CGColor(gray: 1, alpha: variant == .a ? 0.18 : 0.7))
    ctx.setLineWidth(3)
    ctx.strokePath()
    ctx.restoreGState()

    drawMark(ctx, layout: .icon, color: variant.mark, glass: true, variant: variant)
    return ctx.makeImage()!
}

/// Ekran çerçevesi + tünemiş kuş. `glass` açıkken ekranın içi yarı saydam dolgu ve
/// kuşun altında yumuşak gölge — ikonun derinlik katmanı.
func drawMark(_ ctx: CGContext, layout: Layout, color: RGB, glass: Bool, variant: Variant?) {
    let screenPath = roundedRect(layout.screen, layout.screenRadius)
    let inner = layout.screen.insetBy(dx: layout.stroke / 2, dy: layout.stroke / 2)

    ctx.beginTransparencyLayer(auxiliaryInfo: nil)

    if glass {
        ctx.saveGState()
        ctx.addPath(roundedRect(inner, layout.screenRadius - layout.stroke / 2))
        ctx.setFillColor(color.cg(variant == .a ? 0.16 : 0.10))
        ctx.fillPath()
        ctx.restoreGState()
    }

    ctx.addPath(screenPath)
    ctx.setStrokeColor(color.cg())
    ctx.setLineWidth(layout.stroke)
    ctx.strokePath()

    // Kuş: kenarın merkez çizgisine oturur.
    var bird = layout.bird
    bird.size.height = layout.screen.minY - bird.minY + layout.stroke * 0.1
    ctx.saveGState()
    if glass {
        ctx.setShadow(offset: CGSize(width: 0, height: 6), blur: 14, color: CGColor(gray: 0, alpha: variant == .a ? 0.35 : 0.18))
    }
    ctx.addPath(birdPath(in: bird))
    ctx.setFillColor(color.cg())
    ctx.fillPath()
    ctx.restoreGState()

    if glass {
        // Göz: zemini gösteren küçük delik.
        ctx.saveGState()
        ctx.setBlendMode(.clear)
        ctx.fillEllipse(in: eyeRect(in: bird))
        ctx.restoreGState()
    }

    ctx.endTransparencyLayer()
}

/// Menü çubuğu şablonu: siyah + alfa, 18 pt. Çizgiler kalın, göz yok.
func drawMenuBar(size: Int) -> CGImage {
    let ctx = makeContext(size)
    // 18 pt'lik kutuda: 1 pt = 1024/18 birim.
    let u: CGFloat = 1024 / 18
    let layout = Layout(
        // Çizgi merkezleri yarım piksele oturur: dış kenarlar @2x'te tam piksel.
        screen: CGRect(x: 1.75 * u, y: 9.75 * u, width: 14.5 * u, height: 6.5 * u),
        screenRadius: 2.0 * u,
        stroke: 1.5 * u,
        bird: CGRect(x: 5.0 * u, y: 1.0 * u, width: 11.0 * u, height: 8.5 * u)
    )
    drawMark(ctx, layout: layout, color: RGB(0x000000), glass: false, variant: nil)
    return ctx.makeImage()!
}

func write(_ image: CGImage, to path: String) {
    let url = URL(fileURLWithPath: path)
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    // 72 dpi: asset kataloğu @1x/@2x'i dosya adından ve Contents.json'dan okur.
    CGImageDestinationAddImage(dest, image, [kCGImagePropertyDPIWidth: 72, kCGImagePropertyDPIHeight: 72] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { fatalError("yazılamadı: \(path)") }
    print("→ \(path) (\(image.width)px)")
}

// MARK: - Giriş

let args = Array(CommandLine.arguments.dropFirst())
let chosen = Variant.a  // docs/design/brand.md: seçilen varyant

switch args.first {
case "icon":
    let variant = Variant(rawValue: args.count > 1 ? args[1] : "A") ?? chosen
    let out = args.count > 2 ? args[2] : "icon.png"
    let size = args.count > 3 ? Int(args[3]) ?? 1024 : 1024
    write(drawIcon(variant, size: size), to: out)
case "menubar":
    let out = args.count > 1 ? args[1] : "menubar.png"
    let size = args.count > 2 ? Int(args[2]) ?? 36 : 36
    write(drawMenuBar(size: size), to: out)
default:
    // Tüm repo çıktıları. Script'in yerinden depo kökünü bulur.
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().path
    let assets = "\(root)/Sources/App/Assets.xcassets"
    let iconSet = "\(assets)/AppIcon.appiconset"
    // Klasik macOS boyut seti: her boyut vektörden ayrı çizilir (küçültme yok).
    for (pt, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
        let suffix = scale == 2 ? "@2x" : ""
        write(drawIcon(chosen, size: pt * scale), to: "\(iconSet)/icon_\(pt)x\(pt)\(suffix).png")
    }
    write(drawMenuBar(size: 18), to: "\(assets)/MenuBarMark.imageset/menubar.png")
    write(drawMenuBar(size: 36), to: "\(assets)/MenuBarMark.imageset/menubar@2x.png")
    if args.first == "--site", args.count > 1 {
        write(drawIcon(chosen, size: 256), to: "\(args[1])/icon.png")
        write(drawIcon(chosen, size: 64), to: "\(args[1])/favicon.png")
    }
}
