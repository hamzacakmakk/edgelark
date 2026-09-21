# Perch — marka

## İşaret

**Perch = tünek.** İşaret, ekranı temsil eden yuvarlak dikdörtgenin **üst kenarına
tünemiş küçük bir kuş**. Tek görselde iki şey söyler: araçlar ekranın *kenarında*
yaşar (kenar sistemi) ve orada sessizce bekler (tünek). Metin veya harf yok.

- Kuş sağa bakar: ileriye, çalışılan işe.
- Ayaklar ekran çerçevesinin çizgisine basar; kuş çerçeveden ayrı bir obje değil,
  kenarın parçasıdır.
- Geometri sade: bir yuvarlak dikdörtgen çizgisi + tek parça kuş silüeti. Büyük boyutta
  göz (zemini gösteren delik) ve hafif gölge var; küçük boyutlarda bunlar kendiliğinden
  kaybolur, silüet kalır.

## Varyant seçimi

İki varyant çizildi (`Scripts/render-icon.swift icon A|B`):

| | Zemin | İşaret |
|---|---|---|
| **A (seçilen)** | Gece mavisi → menekşe gradyan | Beyaz |
| B | Buzlu açık gri-mavi | Koyu lacivert |

**A seçildi**, çünkü:

1. **Listelerde ayırt edilir.** Sistem Ayarları › Erişilebilirlik, Hakkında ve Finder
   listelerinde komşu ikonların çoğu açık/gri zeminli; B bunların arasında kayboluyor,
   A 32–64 px'te bile ilk bakışta seçiliyor.
2. **Küçükte daha okunur.** Beyaz silüet koyu zeminde 32 px'te kuş + çerçeve olarak
   okunuyor; B'de koyu kuş ile koyu çerçeve birleşip tek leke oluyor.
3. **Koyu modda doğal.** A açık ve koyu masaüstünde aynı derecede iyi durur; B koyu
   modda parlak bir kare olarak sırıtır.
4. **Marka rengi tek yerde yaşar.** Arayüz sistem accent'i kullandığı için (PLAN §5.5)
   markanın rengi ikonda net olmalı; gradyan bu rengi taşır.

## Renkler

| Ad | Hex | Kullanım |
|---|---|---|
| Gece mavisi | `#1A2256` | Gradyan başı (sol üst) |
| Menekşe | `#5A3CC8` | Gradyan sonu (sağ alt), landing vurgu (açık mod) |
| Leylak | `#7B61FF` | Onboarding kuşu (koyu zeminde okunur ton) |
| Açık menekşe | `#8B73FF` | Landing vurgu (koyu mod) |
| Beyaz | `#FFFFFF` | İkon işareti |

## Kullanım kuralları

- **Marka rengi yalnız** uygulama ikonu, onboarding karşılama çizimi ve landing'de
  (`PLAN.md` §5.5). Uygulamanın geri kalanı semantik renkler + sistem accent.
- **Menü çubuğu işareti template'tir** (siyah + alfa, `isTemplate = true`); rengi sistem
  verir, marka rengi uygulanmaz. Görsel yoksa `bird` SF Symbol'e düşer.
- İşaret döndürülmez, aynalanmaz (kuş hep sağa bakar), kuş çerçeveden ayrılmaz.
- İkon zemini üzerine metin, rozet, sürüm numarası eklenmez.
- Minimum boyut: ikon 16 px (silüet), menü işareti 18 pt.

## Izgara

- Tuval 1024 × 1024; içerik karesi 824 (100 pt iç boşluk), köşe yarıçapı 185.
- Alt gölge: y +10, blur 20, siyah %30. Üstten hafif beyaz parıltı, 3 px iç kenar çizgisi.
- Ekran çerçevesi: 560 × 348, köşe 64, çizgi 40; içi işaret renginin %16'sı (cam katmanı).
- Kuş: 340 × 266 sınır kutusu, çerçevenin sağ yarısında; ayaklar çizgi merkezinde biter.
- Menü işareti (18 pt): çerçeve 14.5 × 6.5 pt, çizgi 1.5 pt (dış kenarlar @2x'te tam
  piksel), kuş 11 × 8.9 pt.

## Dosyalar

| Dosya | İçerik |
|---|---|
| `Scripts/render-icon.swift` | Tüm geometri ve renkler; tek doğruluk kaynağı |
| `Sources/App/Assets.xcassets/AppIcon.appiconset/` | Klasik mac seti 16…512@2x (10 PNG) |
| `Sources/App/Assets.xcassets/MenuBarMark.imageset/` | 18 / 36 px template |
| `Sources/Settings/Onboarding/OnboardingView.swift` | `EdgeSystemIllustration` + `PerchBirdShape` (aynı kuş noktaları, SwiftUI) |
| `perch-site/icon.png`, `perch-site/favicon.png` | 256 / 64 px, landing |

`project.yml` → `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`. Derleme ürününde
`Contents/Resources/AppIcon.icns` + `Assets.car` oluşur, `Info.plist`'e
`CFBundleIconFile` / `CFBundleIconName` = `AppIcon` yazılır.

## Yeniden üretme

```sh
# Uygulama ikonu seti + menü çubuğu işareti (Sources/App/Assets.xcassets)
swift Scripts/render-icon.swift

# Aynısı + landing görselleri
swift Scripts/render-icon.swift --site ../perch-site

# Tek görsel (karşılaştırma, önizleme)
swift Scripts/render-icon.swift icon A /tmp/perch-A.png 1024
swift Scripts/render-icon.swift icon B /tmp/perch-B.png 1024
swift Scripts/render-icon.swift menubar /tmp/menubar.png 36
```

Kuşun şekli değişirse `birdPath` (script) ve `PerchBirdShape` (onboarding) birlikte
güncellenir; noktalar birebir aynıdır.
