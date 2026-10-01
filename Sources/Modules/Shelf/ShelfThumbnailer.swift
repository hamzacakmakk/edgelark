import CoreGraphics
import Foundation
import ImageIO
import QuickLookThumbnailing
import UniformTypeIdentifiers

// MARK: - Görsel kodlama

/// Görsel baytlarını disk için normalize eder. AppKit'e dokunmaz; yalnız ImageIO
/// kullanır, dolayısıyla her iş parçacığında güvenlidir.
nonisolated public enum ShelfImageCodec {
    /// Zaten sıkıştırılmış (PNG/JPEG/GIF/HEIC/WebP) veriyi olduğu gibi bırakır;
    /// TIFF gibi sıkıştırmasız biçimleri PNG'ye çevirir. Çevrilemezse özgün veri döner.
    public static func normalized(_ data: Data) -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let typeIdentifier = CGImageSourceGetType(source),
              let type = UTType(typeIdentifier as String)
        else { return data }
        if compactTypes.contains(where: { type.conforms(to: $0) }) { return data }
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return data }
        return pngData(from: image) ?? data
    }

    /// Bir `CGImage`'ı PNG olarak kodlar.
    public static func pngData(from image: CGImage) -> Data? {
        let buffer = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(buffer, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return buffer as Data
    }

    /// Küçük resim: en uzun kenar `maxPixelSize` pikseli geçmez, EXIF yönü uygulanır.
    public static func thumbnail(from data: Data, maxPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static let compactTypes: [UTType] = [.png, .jpeg, .gif, .heic, .heif, .webP]
}

// MARK: - Küçük resimler

/// Raf satırlarının küçük resimleri. Dosyalar için Quick Look (küçük resim yoksa
/// dosya simgesi), görsel öğeler için ImageIO. Bağlantı ve metinde küçük resim yok —
/// satır tür simgesini gösterir.
///
/// Üretim MainActor dışında yürür; sonuç kimliğe göre önbelleklenir, başarısız
/// denemeler tekrarlanmaz. Önbellek `cacheLimit` küçük resimle sınırlıdır: raftan
/// toplu silinen ya da sınırdan düşen öğelerin kaydı tek tek unutulmaz, sınır
/// olmasa uygulama açık kaldıkça birikirdi.
public actor ShelfThumbnailer {
    /// Uygulama genelinde paylaşılan örnek.
    public static let shared = ShelfThumbnailer()

    private var cache: [UUID: CGImage] = [:]
    /// Önbelleğe giriş sırası; sınır aşılınca en eski düşer.
    private var order: [UUID] = []
    private var failures: Set<UUID> = []
    private let cacheLimit: Int

    /// - Parameter cacheLimit: Bellekte tutulacak küçük resim sayısı.
    public init(cacheLimit: Int = 256) {
        self.cacheLimit = max(1, cacheLimit)
    }

    /// Öğenin küçük resmi; üretilemiyorsa `nil`.
    /// - Parameters:
    ///   - item: Raf öğesi.
    ///   - pointSize: Kare kenar uzunluğu (pt).
    ///   - scale: Ekran ölçeği (`displayScale`).
    public func thumbnail(for item: ShelfItem, pointSize: CGFloat, scale: CGFloat) async -> CGImage? {
        if let cached = cache[item.id] { return cached }
        if failures.contains(item.id) { return nil }

        let image: CGImage?
        switch item.content {
        case .file:
            guard let url = item.resolvedFileURL() else { return nil }
            image = await Self.fileThumbnail(at: url, pointSize: pointSize, scale: scale)
        case let .image(data):
            image = ShelfImageCodec.thumbnail(from: data, maxPixelSize: Int(pointSize * scale))
        case .link, .text:
            image = nil
        }

        if let image {
            remember(image, for: item.id)
        } else {
            failures.insert(item.id)
        }
        return image
    }

    /// Öğenin önbellek kaydını düşürür (silme sonrası).
    public func forget(_ id: UUID) {
        cache[id] = nil
        order.removeAll { $0 == id }
        failures.remove(id)
    }

    private func remember(_ image: CGImage, for id: UUID) {
        if cache.updateValue(image, forKey: id) == nil { order.append(id) }
        while order.count > cacheLimit {
            cache[order.removeFirst()] = nil
        }
    }

    /// Quick Look: önce gerçek küçük resim, yoksa dosya simgesi.
    nonisolated private static func fileThumbnail(at url: URL, pointSize: CGFloat, scale: CGFloat) async -> CGImage? {
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: pointSize, height: pointSize),
            scale: scale,
            representationTypes: [.icon, .thumbnail]
        )
        return await withCheckedContinuation { continuation in
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
                continuation.resume(returning: representation?.cgImage)
            }
        }
    }
}
