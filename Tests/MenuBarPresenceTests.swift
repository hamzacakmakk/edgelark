import XCTest

@testable import Edgelark

/// Menü çubuğu kuralı: durumdan gösterime giden eşleme. Sınanan şey saf
/// `MenuBarPresenceModel`; `NSStatusItem` kurulmaz, saat okunmaz, tercih
/// dışarıdan verilir — testler deterministik ve headless kalır.
nonisolated final class MenuBarPresenceTests: XCTestCase {

    // MARK: Sade hâl

    /// Ne oturum ne kota varsa menü çubuğu bugünkü hâlinde kalır: yalnız marka
    /// işareti, metin yok, menüde özet satırı yok.
    func testBosDurumdaSadeIsaret() {
        let status = MenuBarPresenceModel.status(for: MenuBarFacts())

        XCTAssertEqual(status.mark, .brand)
        XCTAssertNil(status.title)
        XCTAssertFalse(status.isEmphasized)
        XCTAssertNil(status.summary, "Veri yokken özet satırı hiç gösterilmemeli")
        XCTAssertEqual(status.accessibilityLabel, "Edgelark")
    }

    // MARK: Oturum

    /// Süren oturum: işaretin yanında kalan dakika, vurgusuz; özet satırı açık
    /// dille aynı şeyi söyler.
    func testSurenOturumKalanDakikayiGosterir() {
        let facts = MenuBarFacts(session: .init(remaining: 24 * 60, elapsed: 60))
        let status = MenuBarPresenceModel.status(for: facts)

        XCTAssertEqual(status.title, "24′")
        XCTAssertFalse(status.isEmphasized)
        XCTAssertEqual(status.mark, .brand)
        XCTAssertEqual(status.summary, "Oturum: 24 dk kaldı")
        XCTAssertEqual(status.accessibilityLabel, "Edgelark — Oturum: 24 dk kaldı")
    }

    /// Geri sayım yukarı yuvarlanır: son dakika `1′` görünür, `0′` yalnız
    /// planlanan süre gerçekten dolduğunda yazar.
    func testGeriSayimYukariYuvarlanir() {
        XCTAssertEqual(MenuBarPresenceModel.title(for: .init(remaining: 24 * 60 + 1)), "25′")
        XCTAssertEqual(MenuBarPresenceModel.title(for: .init(remaining: 30)), "1′")
        XCTAssertEqual(MenuBarPresenceModel.title(for: .init(remaining: 0)), "0′")
    }

    /// Eşiğin altına inince metin vurgulanır; üstündeyken vurgulanmaz.
    func testBitmekUzereOturumVurgulanir() {
        let sonDakikalar = MenuBarFacts(session: .init(remaining: 4 * 60, elapsed: 21 * 60))
        XCTAssertTrue(MenuBarPresenceModel.status(for: sonDakikalar).isEmphasized)

        let esikUstu = MenuBarFacts(
            session: .init(remaining: MenuBarPresenceModel.endingSoonThreshold + 1, elapsed: 60)
        )
        XCTAssertFalse(MenuBarPresenceModel.status(for: esikUstu).isEmphasized)
    }

    /// Duraklatılmış oturum bitmez: kalan süre eşiğin altında olsa bile
    /// vurgulanmaz, özet duraklamayı söyler.
    func testDuraklatilmisOturumVurgulanmaz() {
        let facts = MenuBarFacts(session: .init(remaining: 60, elapsed: 24 * 60, isPaused: true))
        let status = MenuBarPresenceModel.status(for: facts)

        XCTAssertEqual(status.title, "1′")
        XCTAssertFalse(status.isEmphasized)
        XCTAssertEqual(status.summary, "Oturum: duraklatıldı")
    }

    /// Açık uçlu oturumda geri sayılacak bir şey yok; geçen süre yazılır ve
    /// hiçbir zaman vurgulanmaz.
    func testAcikUcluOturumGecenSureyiGosterir() {
        let facts = MenuBarFacts(session: .init(remaining: nil, elapsed: 12 * 60 + 40))
        let status = MenuBarPresenceModel.status(for: facts)

        XCTAssertEqual(status.title, "12′")
        XCTAssertFalse(status.isEmphasized)
        XCTAssertEqual(status.summary, "Oturum: 12 dk sürüyor")
    }

    // MARK: Kota

    /// Kota rahatken işaret sade kalır ama özet satırı yine de kalanı söyler.
    func testRahatKotaIsaretiDegistirmez() {
        let facts = MenuBarFacts(quota: .init(providerName: "Claude Code", remainingPercent: 82))
        let status = MenuBarPresenceModel.status(for: facts)

        XCTAssertEqual(status.mark, .brand)
        XCTAssertNil(status.title, "Kota tek başına menü çubuğuna metin yazmaz")
        XCTAssertEqual(status.summary, "Claude Code: kalan %82")
    }

    /// Kota dolmak üzereyken işaret uyarı varyantına döner.
    func testKritikKotaIsaretiUyariyaCevirir() {
        let esik = MenuBarPresenceModel.criticalRemainingPercent
        let kritik = MenuBarFacts(quota: .init(providerName: "Codex", remainingPercent: esik))
        XCTAssertEqual(MenuBarPresenceModel.status(for: kritik).mark, .warning)

        let rahat = MenuBarFacts(quota: .init(providerName: "Codex", remainingPercent: esik + 1))
        XCTAssertEqual(MenuBarPresenceModel.status(for: rahat).mark, .brand)
    }

    /// Hız sınırı: kalan yüzde ölçülemese bile işaret uyarır.
    func testHizSiniriUyariUretir() {
        let facts = MenuBarFacts(quota: .init(providerName: "Codex", remainingPercent: nil, isRateLimited: true))
        let status = MenuBarPresenceModel.status(for: facts)

        XCTAssertEqual(status.mark, .warning)
        XCTAssertEqual(status.summary, "Codex: hız sınırı")
    }

    /// Oturum ve kota aynı anda konuşabilir ama satır tek kalır: uyarı renkli
    /// işaret + sayaç, özette ikisi bir arada.
    func testOturumVeKotaTekSatirdaBirlesir() {
        let facts = MenuBarFacts(
            session: .init(remaining: 24 * 60, elapsed: 60),
            quota: .init(providerName: "Claude Code", remainingPercent: 4)
        )
        let status = MenuBarPresenceModel.status(for: facts)

        XCTAssertEqual(status.mark, .warning)
        XCTAssertEqual(status.title, "24′")
        XCTAssertEqual(status.summary, "Oturum: 24 dk kaldı · Claude Code: kalan %4")
    }

    // MARK: Tercih

    /// `general.menuBarShowsLiveStatus` kapalıyken hiçbir şey sızmaz.
    func testTercihKapaliykenSadeIsaret() {
        let facts = MenuBarFacts(
            session: .init(remaining: 60, elapsed: 24 * 60),
            quota: .init(providerName: "Claude Code", remainingPercent: 0, isRateLimited: true)
        )
        let status = MenuBarPresenceModel.status(for: facts, showsLiveStatus: false)

        XCTAssertEqual(status, MenuBarStatus(), "Kapalıyken durum varsayılan sade hâl olmalı")
    }

    // MARK: Sağlayıcı görüntüleri

    /// Görüntülerden en sıkışık kota seçilir; ölçülemeyen ve sınırsız limitler
    /// hiç sayılmaz (uydurma sayı yok).
    func testEnSikisikKotaSecilir() {
        let quota = MenuBarPresenceModel.quota(
            from: [
                snapshot(.claudeCode, limits: [limit("5h", remainingPercent: 60)]),
                snapshot(.codex, limits: [limit("5h", remainingPercent: 70), limit("week", remainingPercent: 12)]),
                snapshot(.cursor, limits: [limit("chat", remainingPercent: nil)]),
                snapshot(.copilot, limits: [limit("chat", remainingPercent: 1, isUnlimited: true)]),
            ],
            displayNames: [.codex: "Codex"]
        )

        XCTAssertEqual(quota?.providerName, "Codex")
        XCTAssertEqual(quota?.remainingPercent, 12)
        XCTAssertFalse(quota?.isRateLimited ?? true)
    }

    /// Hiçbir sağlayıcı ölçüm vermediyse kota yok — menü çubuğu susar.
    func testOlcumsuzGoruntulerKotaUretmez() {
        let quota = MenuBarPresenceModel.quota(from: [
            snapshot(.claudeCode, limits: []),
            snapshot(.cursor, limits: [limit("chat", remainingPercent: nil)]),
        ])
        XCTAssertNil(quota)
    }

    /// Satıcının hız sınırı görüntüde hata mesajı olarak yaşar; daha az kalanı
    /// olan bir sağlayıcı varken bile o öne geçer. Kotası tamamen dolmuş
    /// sağlayıcı da hız sınırı sayılır.
    func testHizSiniriDigerKotalariGecer() {
        let message = ProviderError.rateLimited(until: .now).localizedDescription
        let quota = MenuBarPresenceModel.quota(
            from: [
                snapshot(.claudeCode, limits: [limit("5h", remainingPercent: 3)]),
                snapshot(.codex, status: .error(message), limits: [limit("5h", remainingPercent: 40)]),
            ],
            displayNames: [.codex: "Codex"]
        )

        XCTAssertEqual(quota?.providerName, "Codex")
        XCTAssertTrue(quota?.isRateLimited ?? false)

        let dolu = MenuBarPresenceModel.quota(from: [
            snapshot(.claudeCode, limits: [limit("5h", remainingPercent: 0)]),
        ])
        XCTAssertTrue(dolu?.isRateLimited ?? false, "Kotası biten sağlayıcı da agent koşturamaz")
    }

    /// Sıradan bir hata (kurulu değil, komut hatası) hız sınırı sayılmaz.
    func testSiradanHataHizSiniriSayilmaz() {
        let snapshot = snapshot(.copilot, status: .error("gh bu makinede bulunamadı"))
        XCTAssertFalse(MenuBarPresenceModel.isRateLimited(snapshot))
    }

    // MARK: Yardımcılar

    private func snapshot(
        _ id: ProviderID,
        status: ProviderStatus = .ok,
        limits: [UsageLimit] = []
    ) -> ProviderSnapshot {
        ProviderSnapshot(
            providerID: id,
            fidelity: .official,
            status: status,
            limits: limits,
            capturedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }

    private func limit(_ id: String, remainingPercent: Int?, isUnlimited: Bool = false) -> UsageLimit {
        UsageLimit(
            id: id,
            label: id,
            consumption: remainingPercent.map {
                Consumption(ratio: Double(100 - $0) / 100, basis: .vendorReported)
            },
            window: LimitWindow(kind: .rolling5Hours),
            isUnlimited: isUnlimited
        )
    }
}
