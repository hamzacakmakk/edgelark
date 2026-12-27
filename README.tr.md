# Edgelark

Ekranının kenarını çalışma alanına çeviren yerel bir macOS menü çubuğu uygulaması.

[English](README.md) · [Site](https://hamzacakmakk.github.io/edgelark-site/tr/)

![Edgelark demosu](docs/media/demo.gif)

İmleci kenara götürünce panel açılır, uzaklaşınca kapanır. Edgelark öndeki pencerenin
başlığını ve git deposunu okur; notlar, pano ve raf çalıştığın projeye göre değişir.

## Modüller

| Modül | Varsayılan kenar | Ne yapar |
|---|---|---|
| **Agent'lar** | Üst, çentik | Claude Code, Codex, Copilot ve Cursor kotası, koşan ve yanıt bekleyen oturumlar. Claude Code izinlerini çentikten onaylayabilir. |
| **Notlar** | Sol | Projeye göre düz Markdown notlar, seçtiğin klasörde. |
| **Raf** | Sağ | Dosya, bağlantı, metin, görsel bırak. Yeni ekran görüntüleri OCR ile okunmuş olarak iner. |
| **Takvim** | Sağ üst | Sıradaki toplantı, geri sayım, tek tıkla katılma. |
| **Oturum** | Sol üst | Commit'lerini ve biten agent'ları kaydeden odak zamanlayıcısı. |
| **Çalan** | Sol alt | Spotify ve Müzik kontrolü. |
| **Pano** | Sağ alt | Projeye göre aranabilir kopyalama geçmişi. |

## Kurulum

[**Son DMG'yi indir**](https://github.com/hamzacakmakk/edgelark/releases/latest), aç ve Edgelark'ı
Applications klasörüne sürükle. macOS 15 ve üstü gerekir; Apple Silicon ve Intel'de çalışır. İlk
açılışta Erişilebilirlik izni ister, izin olmadan paneller açılmaz.

## Derleme

Xcode 26+ ve XcodeGen gerekir.

```sh
brew install xcodegen
git clone https://github.com/hamzacakmakk/edgelark.git
cd edgelark
make run
```

**İmza:** Varsayılan derleme sertifika istemez (ad-hoc). macOS Erişilebilirlik iznini imzaya
bağladığı için izin yeniden derleyince düşebilir. Apple Development sertifikan varsa
`Config/Signing.local.xcconfig.example` dosyasını `Config/Signing.local.xcconfig` olarak
kopyalayıp Team ID'ni yaz. İzin bozulursa:
`tccutil reset Accessibility com.hamzacakmak.edgelark.debug`.

Arayüz varsayılan olarak İngilizcedir; macOS Türkçeyse Türkçe açılır. İzinler, gizlilik ve
katkı bilgisi [İngilizce README](README.md)'de.

## Lisans

[MIT](LICENSE)
