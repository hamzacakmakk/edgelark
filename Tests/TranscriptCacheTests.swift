import Foundation
import Testing

@testable import Edgelark

/// Transcript özeti önbelleği.
///
/// Edgelark'ın kasmasının tek büyük kaynağı buydu: her yoklamada on iki transcript
/// dosyası baştan okunup ayrıştırılıyordu, oysa yoklamalar arasında yalnız aktif
/// oturumun dosyası değişiyor. Bu testler önbelleğin **ne zaman** hesapladığını
/// kilitliyor — hızlanma bir kez kazanılıp sessizce kaybedilmesin.
@Suite("Transcript özeti önbelleği")
struct TranscriptCacheTests {
    private func makeURL(_ name: String = "a.jsonl") -> URL {
        URL(fileURLWithPath: "/tmp/edgelark-tests/\(name)")
    }

    @Test("Aynı boyut ve tarihte yeniden hesaplamaz")
    func reusesWhenUnchanged() {
        let cache = TranscriptDigestCache()
        let url = makeURL()
        let stamp = Date(timeIntervalSince1970: 1_000)
        var computations = 0

        func read() -> TranscriptDigest {
            cache.digest(for: url, size: 42, modified: stamp) {
                computations += 1
                var digest = TranscriptDigest()
                digest.cwd = "/proje"
                return digest
            }
        }

        #expect(read().cwd == "/proje")
        #expect(read().cwd == "/proje")
        #expect(read().cwd == "/proje")
        #expect(computations == 1)
    }

    @Test("Boyut değişince yeniden hesaplar")
    func recomputesWhenSizeChanges() {
        let cache = TranscriptDigestCache()
        let url = makeURL()
        let stamp = Date(timeIntervalSince1970: 1_000)
        var computations = 0

        _ = cache.digest(for: url, size: 42, modified: stamp) { computations += 1; return TranscriptDigest() }
        _ = cache.digest(for: url, size: 99, modified: stamp) { computations += 1; return TranscriptDigest() }
        #expect(computations == 2)
    }

    /// Dosya aynı boyutta kalıp içeriği değişebilir (üzerine yazma); tarih
    /// değişimi tek başına yeniden hesaplamayı tetiklemeli.
    @Test("Değişiklik tarihi değişince yeniden hesaplar")
    func recomputesWhenDateChanges() {
        let cache = TranscriptDigestCache()
        let url = makeURL()
        var computations = 0

        _ = cache.digest(for: url, size: 42, modified: Date(timeIntervalSince1970: 1_000)) {
            computations += 1
            return TranscriptDigest()
        }
        _ = cache.digest(for: url, size: 42, modified: Date(timeIntervalSince1970: 2_000)) {
            computations += 1
            return TranscriptDigest()
        }
        #expect(computations == 2)
    }

    @Test("Ayrı dosyalar ayrı kayıt tutar")
    func keysByPath() {
        let cache = TranscriptDigestCache()
        let stamp = Date(timeIntervalSince1970: 1_000)
        var computations = 0

        for name in ["a.jsonl", "b.jsonl", "a.jsonl"] {
            _ = cache.digest(for: makeURL(name), size: 42, modified: stamp) {
                computations += 1
                return TranscriptDigest()
            }
        }
        #expect(computations == 2)
    }

    /// Eski oturumların dosyaları aday listesinden düşünce önbellek de düşürmeli;
    /// aylarca çalışan bir uygulamada kayıt sonsuza dek birikmemeli.
    @Test("Aday olmayan dosyalar önbellekten düşer")
    func prunesDroppedFiles() {
        let cache = TranscriptDigestCache()
        let stamp = Date(timeIntervalSince1970: 1_000)
        var computations = 0

        func read(_ name: String) {
            _ = cache.digest(for: makeURL(name), size: 42, modified: stamp) {
                computations += 1
                return TranscriptDigest()
            }
        }

        read("a.jsonl")
        read("b.jsonl")
        #expect(computations == 2)

        cache.prune(keeping: [makeURL("b.jsonl").path])
        read("b.jsonl")
        #expect(computations == 2, "Tutulan dosya yeniden hesaplanmamalı")
        read("a.jsonl")
        #expect(computations == 3, "Düşürülen dosya yeniden hesaplanmalı")
    }
}
