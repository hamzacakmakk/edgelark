# Edgelark — marka

## İşaret

**Edgelark = edge + lark:** ekranın kenarına konan ötücü kuş. İşaret, **ikonu boydan boya kesen parlak bir kenar çizgisine
tünemiş ötücü kuş**. Çizgi ekranın kenarıdır: araçlar orada yaşar (kenar sistemi) ve
sessizce bekler (tünek). Çizginin altı hafifçe aydınlık — ekranın camı. Metin veya
harf yok.

- Kuş sağa bakar: ileriye, çalışılan işe. Sivri kuyruk, yuvarlak göğüs, kısa gaga.
- Ayaklar çizginin ortasına basar; kuş kenarın parçasıdır.
- Büyük boyutta göz (zemini gösteren delik), kanat tonu, kuş gölgesi ve çizgi
  parıltısı var. 64 px ve altında bunlar atılır, çizgi ve bacaklar kalınlaşır.

## Ad

Ad her yerde tek biçimde yazılır: **Edgelark** (paket kimliğinde `edgelark`).
Uygulama 2026-12-27'ye kadar "Perch" adını taşıyordu; aynı işi yapan aynı adlı
bir uygulama olduğu için değiştirildi.

## Tarihçe

İlk işaret (2026-09) kalın çerçeveli bir ekranın üstünde küçük, çubuk kuyruklu bir
kuştu; oyuncak gibi duruyordu. 2026-11'de yeniden çizildi. Kuşun altı için üç yön
denendi (ince çerçeveli monitör, trafik ışıklı macOS penceresi, yalnız kenar
çizgisi); en sade ve küçükte en iyi okunan **yalnız kenar çizgisi** seçildi.

## Renkler

| Ad | Hex | Kullanım |
|---|---|---|
| Gece mavisi | `#1E2463` | Zemin gradyanı üstü |
| Menekşe | `#4B31B6` | Zemin gradyanı altı |
| Işık | `#8B73FF` | Kuşun arkasındaki ışık; landing vurgu (koyu mod) |
| Leylak (onboarding) | `#7B61FF` | Onboarding kuşu (koyu zeminde okunur ton) |
| Beyaz | `#FFFFFF` | Kuş ve kenar çizgisi |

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
- Alt gölge: y +10, blur 20, siyah %30. İnce iç kenar çizgisi 3 px, beyaz %16.
- Işık: kuşun arkasında (540, 420) merkezli, 420 yarıçaplı radyal.
- Kenar çizgisi (tünek): y = 700, ikonu boydan boya keser (karo sınırında kırpılır),
  kalınlık 22 (küçükte 32), beyaz parıltı. Altı beyaz %13 → %0 gradyan.
- Kuş: 500 × 450 sınır kutusu (262, 250); ayaklar çizginin merkezinde biter.
- Menü işareti (18 pt): kuş 12.5 × 13.25 pt, altında 17 pt'lik çizgi, kalınlık 1.5 pt.

## Dosyalar

| Dosya | İçerik |
|---|---|
| `Scripts/render-icon.swift` | Tüm geometri ve renkler; tek doğruluk kaynağı |
| `Sources/App/Assets.xcassets/AppIcon.appiconset/` | Klasik mac seti 16…512@2x (10 PNG) |
| `Sources/App/Assets.xcassets/MenuBarMark.imageset/` | 18 / 36 px template |
| `Sources/Settings/Onboarding/OnboardingView.swift` | `EdgeSystemIllustration` + `EdgelarkBirdShape` (aynı kuş noktaları, SwiftUI) |
| `edgelark-site/icon.png`, `edgelark-site/favicon.png` | 256 / 64 px, landing |

`project.yml` → `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`. Derleme ürününde
`Contents/Resources/AppIcon.icns` + `Assets.car` oluşur, `Info.plist`'e
`CFBundleIconFile` / `CFBundleIconName` = `AppIcon` yazılır.

## Yeniden üretme

```sh
# Uygulama ikonu seti + menü çubuğu işareti (Sources/App/Assets.xcassets)
swift Scripts/render-icon.swift

# Aynısı + landing görselleri
swift Scripts/render-icon.swift --site ../edgelark-site

# Tek görsel (önizleme)
swift Scripts/render-icon.swift icon /tmp/edgelark.png 1024
swift Scripts/render-icon.swift menubar /tmp/menubar.png 36
```

Kuşun şekli değişirse `birdPath` (script) ve `EdgelarkBirdShape` (onboarding) birlikte
güncellenir; noktalar birebir aynıdır.
