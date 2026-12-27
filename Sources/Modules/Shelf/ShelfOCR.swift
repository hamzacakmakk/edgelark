import CoreGraphics
import Foundation
import ImageIO
import Vision

// MARK: - Metin tanıma

/// Raf görsellerindeki metni Vision ile okur.
///
/// `VNRecognizeTextRequest` `.accurate` düzeyinde, Türkçe + İngilizce, dil düzeltmesi
/// açık çalışır. Tüm iş actor üzerinde — MainActor dışında — yürür ve Vision çağrısı
/// senkron olduğu için actor aynı anda tek görsel işler. Tanıyıcı enjekte edilebilir;
/// testler Vision'a gitmeden sahte parçalar verir.
///
/// Vision izin istemez; görsel diskten ya da bellekten okunur.
public actor ShelfOCR {
    /// Uygulama genelinde paylaşılan örnek.
    public static let shared = ShelfOCR()

    /// Tanınan tek bir metin parçası ve Vision'ın normalize (0–1, sol alt köken)
    /// sınır kutusu.
    nonisolated public struct Fragment: Equatable, Sendable {
        public var text: String
        public var boundingBox: CGRect

        public init(_ text: String, boundingBox: CGRect) {
            self.text = text
            self.boundingBox = boundingBox
        }
    }

    /// Taranacak görselin kaynağı.
    nonisolated public enum Source: Sendable, Equatable {
        /// Diskteki görsel dosyası (ekran görüntüsü, sürüklenen resim).
        case file(URL)
        /// Bellekteki kodlanmış görsel (PNG/JPEG/TIFF).
        case data(Data)
    }

    /// OCR hataları.
    nonisolated public enum Failure: LocalizedError, Equatable {
        /// Görsel çözülemedi (dosya yok, biçim tanınmadı).
        case unreadableImage

        public var errorDescription: String? {
            switch self {
            case .unreadableImage: String(localized: "Couldn't read the image")
            }
        }
    }

    /// Görselden parça çıkaran işlev. Varsayılanı Vision'dır.
    public typealias Recognizer = @Sendable (CGImage) throws -> [Fragment]

    /// Tercih edilen tanıma dilleri, öncelik sırasıyla.
    nonisolated public static let preferredLanguages = ["tr-TR", "en-US"]

    /// Saklanan metnin üst sınırı; dizin şişmesin.
    nonisolated public static let maximumTextLength = 8_000

    private let recognizer: Recognizer

    public init(recognizer: @escaping Recognizer = { try ShelfOCR.visionFragments(in: $0) }) {
        self.recognizer = recognizer
    }

    // MARK: Giriş noktaları

    /// Kaynaktaki görseli çözer ve metni okur.
    /// - Returns: Satırlara birleştirilmiş metin; metin yoksa boş dize.
    public func recognizeText(in source: Source) throws -> String {
        guard let image = Self.image(from: source) else { throw Failure.unreadableImage }
        return try recognizeText(in: image)
    }

    /// Bir `CGImage`'daki metni okur.
    public func recognizeText(in image: CGImage) throws -> String {
        Self.joinedText(try recognizer(image))
    }

    // MARK: Birleştirme

    /// Vision parçalarını okuma sırasına dizer ve metne çevirir.
    ///
    /// Aynı satırdaki parçalar (dikey merkezleri, kısa olanın yüksekliğinin
    /// yarısından yakın) soldan sağa boşlukla birleşir; satırlar yukarıdan aşağıya
    /// `\n` ile. Boşluklar kırpılır, boş parçalar atılır, satır içi fazla boşluk
    /// teke iner. Sonuç ``maximumTextLength``'e kırpılır.
    nonisolated public static func joinedText(_ fragments: [Fragment]) -> String {
        let cleaned = fragments.compactMap { fragment -> Fragment? in
            let text = fragment.text
                .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
                .joined(separator: " ")
            return text.isEmpty ? nil : Fragment(text, boundingBox: fragment.boundingBox)
        }
        // Vision kökeni sol alttadır: büyük `midY` yukarıdadır.
        let sorted = cleaned.sorted {
            $0.boundingBox.midY == $1.boundingBox.midY
                ? $0.boundingBox.minX < $1.boundingBox.minX
                : $0.boundingBox.midY > $1.boundingBox.midY
        }

        var lines: [[Fragment]] = []
        for fragment in sorted {
            if let last = lines.last?.last, isSameLine(last, fragment) {
                lines[lines.count - 1].append(fragment)
            } else {
                lines.append([fragment])
            }
        }
        let text = lines
            .map { line in line.sorted { $0.boundingBox.minX < $1.boundingBox.minX }.map(\.text).joined(separator: " ") }
            .joined(separator: "\n")
        return text.count > maximumTextLength ? String(text.prefix(maximumTextLength)) : text
    }

    nonisolated private static func isSameLine(_ a: Fragment, _ b: Fragment) -> Bool {
        let tolerance = min(a.boundingBox.height, b.boundingBox.height) / 2
        return abs(a.boundingBox.midY - b.boundingBox.midY) < max(tolerance, 0.0001)
    }

    // MARK: Görsel çözme

    /// Kaynağı `CGImage`'a çevirir; EXIF yönü uygulanmaz (ekran görüntülerinde yok,
    /// Vision yön bilgisi olmadan da yatay metni okur).
    nonisolated static func image(from source: Source) -> CGImage? {
        let imageSource: CGImageSource?
        switch source {
        case let .file(url):
            imageSource = CGImageSourceCreateWithURL(url as CFURL, nil)
        case let .data(data):
            imageSource = CGImageSourceCreateWithData(data as CFData, nil)
        }
        guard let imageSource, CGImageSourceGetCount(imageSource) > 0 else { return nil }
        return CGImageSourceCreateImageAtIndex(imageSource, 0, nil)
    }

    // MARK: Vision

    /// Vision ile metin parçaları: `.accurate`, `tr-TR` + `en-US`, dil düzeltmesi açık.
    /// Desteklenmeyen dil (eski revizyon) isteği bozmasın diye desteklenenlerle kesişir.
    nonisolated public static func visionFragments(in image: CGImage) throws -> [Fragment] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let supported = (try? request.supportedRecognitionLanguages()) ?? []
        let languages = preferredLanguages.filter { supported.isEmpty || supported.contains($0) }
        request.recognitionLanguages = languages.isEmpty ? ["en-US"] : languages

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            return Fragment(candidate.string, boundingBox: observation.boundingBox)
        }
    }
}
