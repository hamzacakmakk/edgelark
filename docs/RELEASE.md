# Perch — Sürüm çıkarma

Sıfırdan ilk sürüme kadar her adım, komutuyla. Bir kez yapılanlar (§1–§4) ve her
sürümde tekrarlananlar (§5) ayrılmıştır.

Dağıtım modeli: **Developer ID + notarization, doğrudan indirme** (DMG, GitHub
Releases). Güncellemeler **Sparkle** ile, EdDSA imzalı appcast **GitHub Pages**'te
(`docs/appcast.xml`). Mac App Store yok — gerekçe `PLAN.md` §6.

```
make release
  └─ Scripts/release.sh
       ├─ build-release.sh   xcodegen → archive (Release) → export (developer-id) → dist/Perch.app
       ├─ notarize.sh        notarytool submit --wait → stapler staple
       ├─ make-dmg.sh        hdiutil (Perch.app + Applications) → codesign → notarize
       ├─ make-appcast.sh    generate_appcast (EdDSA, keychain) → docs/appcast.xml
       └─ git commit + git tag v<sürüm>     (push etmez)
```

Her betik `DRY_RUN=1` ile kuru çalışır — hiçbir şey derlemez, imzalamaz, yazmaz:

```sh
DRY_RUN=1 make release
```

---

## 1. Apple Developer hesabı ve Developer ID sertifikası (bir kez)

1. [developer.apple.com/programs](https://developer.apple.com/programs/) → Apple
   Developer Program üyeliği (99 USD/yıl). Bireysel hesap yeterli.
2. Team ID: [developer.apple.com/account](https://developer.apple.com/account) →
   **Membership details** → *Team ID* (10 karakter, örn. `XXQ8D37WSC`).
3. Sertifika: Xcode → **Settings → Accounts** → hesabı ekle → **Manage
   Certificates…** → **+** → **Developer ID Application**. Sertifika ve özel anahtarı
   giriş keychain'ine yazılır.
4. Doğrula:

   ```sh
   security find-identity -v -p codesigning | grep "Developer ID Application"
   ```

   Çıktıda `Developer ID Application: Adınız (TEAMID)` görünmeli.

5. Team ID'yi kabuk profiline ekle (`~/.zshrc`):

   ```sh
   export DEVELOPMENT_TEAM=XXXXXXXXXX
   ```

> Sertifikayı yedekle: Keychain Access → sertifika → sağ tık → Export → `.p12`
> (`.gitignore`'da). Kaybolursa yeni sertifika üretilir; eski imzalar geçerli kalır.

## 2. Notarization kimlik bilgileri (bir kez)

1. Uygulamaya özel parola: [appleid.apple.com](https://appleid.apple.com) →
   **Sign-In and Security → App-Specific Passwords → +** (ad: `notarytool`).
2. Profili keychain'e kaydet:

   ```sh
   xcrun notarytool store-credentials "perch-notary" \
     --apple-id "APPLE_ID_EPOSTANIZ" \
     --team-id "$DEVELOPMENT_TEAM" \
     --password "xxxx-xxxx-xxxx-xxxx"
   ```

3. Doğrula (boş liste dönmesi normaldir):

   ```sh
   xcrun notarytool history --keychain-profile "perch-notary"
   ```

Betikler profili `NOTARY_PROFILE` ortam değişkeninden okur; varsayılan `perch-notary`.

## 3. Sparkle EdDSA anahtarı ve `SUPublicEDKey` (bir kez)

Sparkle güncellemeleri EdDSA ile imzalar. Özel anahtar keychain'de kalır, açık
anahtar `Info.plist`'e girer. **Tek bir anahtar çifti yeter**; kaybedilirse eski
sürümler yeni güncellemeleri kabul etmez — yedekle.

1. `generate_keys` Sparkle paketiyle gelir; `make build` sonrası buradadır:

   ```sh
   build/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys
   ```

   Çıktı:

   ```
   A key has been generated and saved in your keychain. Add the `SUPublicEDKey` key to
   the Info.plist of each app for which you intend to use Sparkle for distributing
   updates. It should appear like this:

       <key>SUPublicEDKey</key>
       <string>pAo9…base64…=</string>
   ```

2. Bu base64 değeri `Sources/App/Info.plist` içindeki boş `SUPublicEDKey`'e yaz.
   Boşken `UpdateController` güncelleyiciyi hiç başlatmaz (Debug'da da başlatmaz).

3. Özel anahtarı yedekle (şifreli bir yere; repoya asla):

   ```sh
   build/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys -x ~/Desktop/perch-sparkle-private.key
   ```

   Başka Mac'e taşımak için: `generate_keys -f perch-sparkle-private.key`.

## 4. Appcast yayını — public `perch-site` deposu (kuruldu)

Uygulama deposu private; ücretsiz hesapta private repoda GitHub Pages çalışmaz.
Bu yüzden appcast ve landing page ayrı, public bir depoda:
`github.com/hamzacakmakk/perch-site` → `https://hamzacakmakk.github.io/perch-site/`.

- `make appcast` çıktıyı otomatik `../perch-site/appcast.xml`'e kopyalar
  (`PERCH_SITE_DIR` ile yol değiştirilebilir).
- Yayınlamak için: `cd ../perch-site && git add appcast.xml && git commit -m "appcast vX" && git push`
- Doğrulama: `curl -sI https://hamzacakmakk.github.io/perch-site/appcast.xml | head -1` → `HTTP/2 200`

DMG'ler uygulama deposunun GitHub Releases'ında durur; private repoda release
asset'leri **herkese açık indirilemez**. İlk beta'da DMG'yi de `perch-site`'a
(veya Cloudflare R2 gibi bir depoya) koy ve `make-appcast.sh --download-url-prefix`'i
ona göre ayarla.

## 5. Sürüm çıkarma (her sürümde)

1. `project.yml` → `MARKETING_VERSION` değerini yeni sürüme çek (örn. `0.2.0`).
   `CURRENT_PROJECT_VERSION`'a dokunma; betik artırır.
2. `CHANGELOG.md` → `## [Unreleased]` altına değişiklikleri yaz (kullanıcı görecek).
   Betik bunu `## [0.2.0] - YYYY-MM-DD` başlığına taşır.
3. Temiz çalışma ağacıyla:

   ```sh
   make release
   ```

   Ne olur: build numarası artar → Release archive → Developer ID export →
   notarize (.app) → DMG → notarize (.dmg) → `docs/appcast.xml` → commit `Sürüm v0.2.0`
   → tag `v0.2.0`. **Push etmez.**

4. Betiğin sonunda yazdığı adımlar:

   ```sh
   git push origin main --follow-tags
   gh release create v0.2.0 dist/Perch-0.2.0.dmg --title "Perch 0.2.0" --notes-file <(…)
   curl -s https://hamzacakmakk.github.io/perch-site/appcast.xml | head -20
   ```

5. Eski sürümde menü çubuğu → **Güncellemeleri Denetle…** ile uçtan uca doğrula.

### Parça parça

```sh
make build-release    # yalnız dist/Perch.app
make notarize         # yalnız .app notarize + staple
make dmg              # DMG + imza + notarize
make appcast          # docs/appcast.xml
```

### Ortam değişkenleri

| Değişken | Varsayılan | Açıklama |
|---|---|---|
| `DEVELOPMENT_TEAM` | — (zorunlu) | Apple Team ID |
| `SIGNING_IDENTITY` | `Developer ID Application` | codesign kimliği |
| `NOTARY_PROFILE` | `perch-notary` | notarytool keychain profili |
| `DOWNLOAD_URL_PREFIX` | `https://github.com/hamzacakmakk/perch/releases/download/v<sürüm>/` | DMG'nin indirileceği kök |
| `SPARKLE_BIN` | otomatik | `generate_appcast`'ın klasörü |
| `SKIP_NOTARIZE` | `0` | `make-dmg.sh` için; yalnız yerel deneme |
| `ALLOW_DIRTY` | `0` | kirli ağaçla `release.sh` |
| `DRY_RUN` | `0` | kuru koşu |

### Sorun giderme

- **`errSecInternalComponent` / "no identity found"** — Keychain kilitli ya da
  sertifika yanlış keychain'de. `security unlock-keychain login.keychain-db`.
- **Notarization `Invalid`** — betik `notarytool log` çıktısını gösterir. En sık:
  hardened runtime kapalı, timestamp yok, entitlements eksik. `build-release.sh`
  bunların hepsini ayarlar; `codesign -dvv --entitlements :- dist/Perch.app` ile bak.
- **Sparkle "update is improperly signed"** — `SUPublicEDKey` ile keychain'deki özel
  anahtar eşleşmiyor. `generate_keys -p` açık anahtarı yazdırır; plist ile karşılaştır.
- **Appcast'te sürüm görünmüyor** — `docs/appcast.xml` push edildi mi, Pages `docs/`
  kökünden mi yayınlıyor (`curl -sI …/appcast.xml`).
- **`generate_appcast` bulunamadı** — `make build` paketi indirir; ya da
  `brew install --cask sparkle` ve `SPARKLE_BIN=/opt/homebrew/Caskroom/sparkle/<sürüm>/bin`.

## 6. Polar lisansı (satış açıldığında)

1. [polar.sh](https://polar.sh) → organizasyon → ürün "Perch Pro" → **Benefits →
   License Keys** (aktivasyon limiti: 3, süre: abonelik için otomatik).
2. **Settings → General → Organization ID**'yi `Sources/App/Info.plist` →
   `PerchPolarOrganizationID`'ye yaz. Boşken lisans sistemi tamamen kapalıdır.
3. Doğrulama ucu kimlik gerektirmez: `POST /v1/customer-portal/license-keys/validate`.
   Ağ katmanı `Sources/Licensing/PolarLicenseClient.swift`, testler
   `Tests/LicensingTests.swift`.
