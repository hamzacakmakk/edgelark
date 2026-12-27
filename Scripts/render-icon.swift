#!/usr/bin/env swift
// Edgelark marka işaretini kodla çizer: uygulama ikonu, menü çubuğu işareti, landing görselleri.
//
// İşaret: ikonu boydan boya kesen parlak bir kenar çizgisine tünemiş ötücü kuş.
// Tüm geometri bu dosyada; hazır görsel yok.
//
//   swift Scripts/render-icon.swift            # varsayılan: tüm çıktılar (Sources/App/Assets.xcassets)
//   swift Scripts/render-icon.swift icon out.png 1024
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

/// Marka paleti (docs/design/brand.md).
enum Palette {
    static let night = RGB(0x1E2463)      // zemin üstü
    static let violet = RGB(0x4B31B6)     // zemin altı
    static let glow = RGB(0x8B73FF)       // kuşun arkasındaki ışık
    static let wing = RGB(0x5A3CC8)       // kanat tonu
    static let mark = RGB(0xFFFFFF)
}

// MARK: - Geometri (y aşağı; 0…1 birim kare içinde)

/// Kuş silüeti: sağa bakan ötücü kuş, sivri kuyruk. `rect` kuşun sınır kutusu;
/// ayaklar kutunun alt kenarına değer — tünek oradadır.
/// - Parameter legWidth: Bacak kalınlığı, kutu genişliğine oranla. Küçük
///   boyutlarda kalınlaşır ki bacaklar kaybolmasın.
func birdPath(in rect: CGRect, legWidth: CGFloat = 0.036) -> CGPath {
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
    }
    let path = CGMutablePath()
    // Gövde + baş tek sürekli eğri: gaga ucundan başlayıp saat yönünde.
    path.move(to: p(1.000, 0.285))                                                          // gaga ucu
    path.addCurve(to: p(0.850, 0.330), control1: p(0.95, 0.31), control2: p(0.90, 0.33))    // gaga alt
    path.addCurve(to: p(0.660, 0.800), control1: p(0.95, 0.47), control2: p(0.90, 0.76))    // göğüs
    path.addCurve(to: p(0.330, 0.735), control1: p(0.52, 0.84), control2: p(0.41, 0.80))    // karın
    path.addCurve(to: p(0.045, 0.905), control1: p(0.23, 0.80), control2: p(0.12, 0.88))    // kuyruk alt
    path.addCurve(to: p(0.010, 0.835), control1: p(0.015, 0.915), control2: p(-0.005, 0.87)) // kuyruk ucu
    path.addCurve(to: p(0.500, 0.330), control1: p(0.15, 0.62), control2: p(0.30, 0.37))    // sırt
    path.addCurve(to: p(0.705, 0.060), control1: p(0.52, 0.17), control2: p(0.60, 0.06))    // ense
    path.addCurve(to: p(0.870, 0.235), control1: p(0.80, 0.06), control2: p(0.865, 0.14))   // alın
    path.addCurve(to: p(1.000, 0.285), control1: p(0.91, 0.255), control2: p(0.96, 0.27))   // gaga üst
    path.closeSubpath()
    // Ayaklar: tüneğe inen iki ince bacak.
    let legW = rect.width * legWidth
    for x in [0.50, 0.62] as [CGFloat] {
        let top = p(x, 0.78)
        path.addRoundedRect(
            in: CGRect(x: top.x - legW / 2, y: top.y, width: legW, height: rect.maxY - top.y),
            cornerWidth: legW / 2, cornerHeight: legW / 2
        )
    }
    return path
}

/// Kanat: gövdenin üstünde hafif ton farkı (yalnız büyük boyutlarda).
func wingPath(in rect: CGRect) -> CGPath {
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
    }
    let path = CGMutablePath()
    path.move(to: p(0.56, 0.40))
    path.addCurve(to: p(0.70, 0.62), control1: p(0.68, 0.42), control2: p(0.74, 0.53))
    path.addCurve(to: p(0.20, 0.78), control1: p(0.58, 0.74), control2: p(0.36, 0.80))
    path.addCurve(to: p(0.56, 0.40), control1: p(0.32, 0.62), control2: p(0.44, 0.44))
    path.closeSubpath()
    return path
}

func eyeRect(in rect: CGRect) -> CGRect {
    let d = rect.width * 0.06
    return CGRect(x: rect.minX + 0.755 * rect.width - d / 2, y: rect.minY + 0.185 * rect.height - d / 2, width: d, height: d)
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

func capsule(_ rect: CGRect) -> CGPath {
    let r = min(rect.width, rect.height) / 2
    return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
}

func gradient(_ colors: [CGColor]) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: nil)!
}

func drawIcon(size: Int) -> CGImage {
    let ctx = makeContext(size)
    // 64 px ve altında ayrıntı (kanat, göz, şerit parıltısı) atılır, çizgiler kalınlaşır.
    let small = size <= 64
    // macOS ikon ızgarası: 1024 tuval, 824 içerik karesi, ~185 köşe yarıçapı.
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = roundedRect(tile, 185)

    // Zemin + alt gölge.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 10), blur: 20, color: CGColor(gray: 0, alpha: 0.30))
    ctx.addPath(tilePath)
    ctx.setFillColor(Palette.violet.cg())
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()
    ctx.drawLinearGradient(gradient([Palette.night.cg(), Palette.violet.cg()]),
                           start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 924),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    // Kuşun arkasında yumuşak ışık.
    let glowCenter = CGPoint(x: 540, y: 420)
    ctx.drawRadialGradient(gradient([Palette.glow.cg(0.55), Palette.glow.cg(0)]),
                           startCenter: glowCenter, startRadius: 0, endCenter: glowCenter, endRadius: 420, options: [])

    // Kenarın altı: ekranın camı, aşağı doğru sönen hafif aydınlık.
    let edgelarkY: CGFloat = 700
    ctx.drawLinearGradient(gradient([CGColor(gray: 1, alpha: 0.13), CGColor(gray: 1, alpha: 0)]),
                           start: CGPoint(x: 512, y: edgelarkY), end: CGPoint(x: 512, y: 924), options: [])

    // Tünek: ikonu boydan boya kesen parlak kenar çizgisi.
    let thickness: CGFloat = small ? 32 : 22
    ctx.saveGState()
    if !small { ctx.setShadow(offset: .zero, blur: 22, color: Palette.mark.cg(0.9)) }
    ctx.addPath(capsule(CGRect(x: 60, y: edgelarkY - thickness / 2, width: 904, height: thickness)))
    ctx.setFillColor(Palette.mark.cg())
    ctx.fillPath()
    ctx.restoreGState()
    ctx.restoreGState()

    // İnce iç kenar çizgisi.
    ctx.saveGState()
    ctx.addPath(roundedRect(tile.insetBy(dx: 1.5, dy: 1.5), 183.5))
    ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.16))
    ctx.setLineWidth(3)
    ctx.strokePath()
    ctx.restoreGState()

    // Kuş.
    let bird = CGRect(x: 262, y: 250, width: 500, height: edgelarkY - 250)
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    ctx.saveGState()
    if !small {
        ctx.setShadow(offset: CGSize(width: 0, height: 8), blur: 18, color: CGColor(gray: 0, alpha: 0.35))
    }
    ctx.addPath(birdPath(in: bird, legWidth: small ? 0.052 : 0.036))
    ctx.setFillColor(Palette.mark.cg())
    ctx.fillPath()
    ctx.restoreGState()
    if !small {
        ctx.addPath(wingPath(in: bird))
        ctx.setFillColor(Palette.wing.cg(0.16))
        ctx.fillPath()
        // Göz: zemini gösteren küçük delik.
        ctx.saveGState()
        ctx.setBlendMode(.clear)
        ctx.fillEllipse(in: eyeRect(in: bird))
        ctx.restoreGState()
    }
    ctx.endTransparencyLayer()
    return ctx.makeImage()!
}

/// Menü çubuğu şablonu: siyah + alfa, 18 pt. Kuş + kenar çizgisi; göz ve kanat yok.
func drawMenuBar(size: Int) -> CGImage {
    let ctx = makeContext(size)
    // 18 pt'lik kutuda: 1 pt = 1024/18 birim.
    let u: CGFloat = 1024 / 18
    let black = RGB(0x000000).cg()
    // Çizgi 1.5 pt, @2x'te tam piksele oturur.
    ctx.addPath(capsule(CGRect(x: 0.5 * u, y: 14.5 * u, width: 17 * u, height: 1.5 * u)))
    let bird = CGRect(x: 2.75 * u, y: 2.0 * u, width: 12.5 * u, height: 13.25 * u)
    ctx.addPath(birdPath(in: bird, legWidth: 0.09))
    ctx.setFillColor(black)
    ctx.fillPath()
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

switch args.first {
case "icon":
    let out = args.count > 1 ? args[1] : "icon.png"
    let size = args.count > 2 ? Int(args[2]) ?? 1024 : 1024
    write(drawIcon(size: size), to: out)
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
        write(drawIcon(size: pt * scale), to: "\(iconSet)/icon_\(pt)x\(pt)\(suffix).png")
    }
    write(drawMenuBar(size: 18), to: "\(assets)/MenuBarMark.imageset/menubar.png")
    write(drawMenuBar(size: 36), to: "\(assets)/MenuBarMark.imageset/menubar@2x.png")
    if args.first == "--site", args.count > 1 {
        write(drawIcon(size: 256), to: "\(args[1])/icon.png")
        write(drawIcon(size: 64), to: "\(args[1])/favicon.png")
    }
}
