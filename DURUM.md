# Perch — Durum

## 2026-09-21 (gece) — Faz 4-5 main'de, ikinci dalga tamam

**Build:** `make build` ✅ · `make test` ✅ **369 test** (213 XCTest + 156 Swift Testing)
**Çalışıyor:** menü çubuğunda 🐦; Agent HUD (üst), Notlar (sol), Oturum (üst-sol),
Çalan (alt-sol), Raf (sağ) kayıtlı; Ayarlar ⌘, ile; ilk açılışta onboarding.
Elle doğrulanacak (UI): kenar haritasında sürükle-bırak, `SMAppService` imzasız
Debug'da hata verebilir, Finder'dan Raf'a sürükleme, Spotify açıkken Çalan. Sparkle 2.10 linkli, appcast public sitede.

### Bugün eklenenler (ikinci dalga, 5 paralel agent)
| Katman | Durum | Not |
|---|---|---|
| Session (Deep Work) | ✅ | Zaman damgalı süre, `active.json` kurtarma, `.git/logs/HEAD` commit izleme, Kısayol ile DND (`shortcuts run`), planlanan süre bildirimi, `DailySummary`; özet "Notlara ekle" → `.perchNotesAppendRequest` |
| Now Playing | ✅ | Spotify + Müzik **AppleEvents** (`NSAppleScript`, derlenmiş+önbellekli, 2 sn timeout, tek script'te tüm alanlar); Automation izni ilk panel açılışında; proje başına "bu projede çalıyordu" preset; artwork LRU + disk önbelleği |
| Shelf | ✅ | Dosya/link/metin/görsel; `index.json` + blob; dışa sürükleme; ⌘⇧V; QuickLook thumbnail. `Shell/DragReveal.swift`: Finder'dan modülün zone'una sürükleyince 150 ms'de açılır, bırakılmazsa 2 sn'de kapanır |
| Dağıtım | ✅ | Sparkle SPM + `UpdateController` (EdDSA anahtarı boşken kapalı), `Perch.entitlements`, `build-release/notarize/make-dmg/make-appcast/release.sh` (`DRY_RUN=1` geçti), `docs/RELEASE.md`, `CHANGELOG.md` |
| Lisans | ✅ | Polar `license-keys/validate`, Keychain, 24 sa yeniden doğrulama, 7 gün offline grace; `FeatureGate` — free: Agent HUD + Notlar; Pro: Çalan, Raf, Oturum, Radar. `PerchPolarOrganizationID` boşken her şey free |
| Ayarlar + Onboarding | ✅ | System Settings dili: Genel (girişte başlat, menü simgesi, 4 hover kaydırıcısı) / Kenarlar (8 zone haritası, sürükle-bırak, NSMenu) / Modüller (aç-kapa, Notlar klasörü, HUD tercihleri) / İzinler (AX, Otomasyon, Bildirim — sormadan okunur) / Hakkında. 4 adımlı onboarding; izin isteği artık orada. Kapalı modül zone'unu korur |

### Kota gerçek zamanlı (gece)
- **Claude Code:** keychain `Claude Code-credentials` (en yeni öğe) → `GET api.anthropic.com/api/oauth/usage`
  (`anthropic-beta: oauth-2025-04-20`) → `limits[]` (session/weekly_all/weekly_opus, percent, resets_at);
  fidelity `.official`. Keychain diyaloğu yalnız panel ilk açılışında / eylem düğmesinde;
  zamanlayıcı okumaları etkileşimsiz, `security find-generic-password` yedek yolu (Codenotch).
- **Codex:** `~/.codex/auth.json` → `GET chatgpt.com/backend-api/wham/usage` (`ChatGPT-Account-Id`)
  → `rate_limit.primary_window/secondary_window`. API-anahtarı modunda rollout JSONL.
- Kadans: 30 sn; panel açılınca `refreshIfStale(10)`; reset anında otomatik yoklama; 429'da
  `Retry-After` beklemesi; ağ yoksa son resmî okuma `stale`. Uydurma sayı yok.
- HUD: üstte "YANIT BEKLİYOR" (tıkla → uygulamayı öne al), "az önce" tazelik, canlı geri sayım;
  "türetilmiş" → "tahmini" (resmî veride rozet yok). Çalan başlığında oynatıcının gerçek simgesi.

### Tasarım geçişi (akşam)
- Paneller içeriği sarar (`hugsContent`, `HuggingScrollView`); `intrinsicSize` üst sınır.
- İki agent, "görmeden düzeltme yok" kuralıyla (offscreen render → PNG → bak):
  DesignSystem'e `PerchBadge`, `PerchSectionHeader`, `PerchEmptyState`,
  `PeekStripLayout`, `perchPrimaryAction`; HUD/Session/Çalan/Raf/Notlar satır dili
  tek; Çalan Müzik mini-oynatıcı düzeni; Ayarlar ve onboarding System Settings dili.
- Snapshot testleri: `TEST_RUNNER_PERCH_SNAPSHOT_DIR=<dizin> make test` (Ayarlar
  gerçek pencere açar, isteğe bağlı; paneller offscreen, hep koşar).
- Üst kenar: notch ∪ orta bant tetikler; kenara 48 pt yaklaşınca konum 30 Hz yoklanır
  (menü çubuğu/notch üzerinde mouseMoved gelmiyor); fırlat→dur→açılır.
- Pencere gölgesi kapalı (kare artefakt); halkalar çerçeve içinde çizilir.
- Agent HUD: veri üretmeyen sağlayıcı gizli, "+" menüsüyle ekle/çıkar.

### Erişilebilirlik izni neden 1 saat yedi (bir daha olmasın)
macOS TCC, Accessibility kaydını **imza + bundle ID + yol** üçlüsüne bağlıyor.
İlk build ad-hoc/imzasızdı → kaydı yol-anahtarlı oluştu; `tccutil reset <bundleID>`
bunu silemiyor. Sonraki imzalı build'ler o hayalet kayda takıldı: liste "açık"
gösterdi, `AXIsProcessTrusted()` false döndü, prompt yeni satır açmadı. Ayrıca
Sistem Ayarları listesi açıkken **bayat** kalıyor; taze okumak için kapatıp aç.
Çözüm (kalıcı): Apple Development imzası + Debug için `com.hamzacakmak.perch.debug`
+ `~/Applications/Perch Dev.app` sabit yol (`make run`). Hayalet satır listeden
"−" ile kaldırılır. Teşhis araçları: `AXIsProcessTrusted` menüde "izin gerekli"
satırı; `log stream --predicate 'subsystem == "com.hamzacakmak.perch"'` (info
kayıtları `log show`'da görünmez); `SecCodeCheckValidityWithErrors` ile TCC'nin
imza denetimi taklit edilebilir.

### Bugün düzeltilen iki gerçek hata
1. **Panel kapanmıyordu.** Agent HUD "girdi bekliyor" isteği `open()` ile pinliyordu;
   Claude Code sohbetinde her turn sonu idle → panel sürekli açılıp kilitleniyordu.
   Artık `reveal` (pinlemez, 8 sn), Escape / dışarı tıklama kapatır, gövde tıklaması
   pinlemez; 45 sn altı turlarda uyarı yok; barındıran uygulama ön plandaysa uyarı yok.
2. **Isolated deinit çökmesi.** macOS 15 hedefi + varsayılan MainActor izolasyonu:
   açık deinit'i olmayan sınıflar Task dışında serbest kalınca
   `swift_task_deinitOnExecutorMainActorBackDeploy` → `malloc` hatası. Üç agent
   bağımsız buldu. 23 sınıfa `nonisolated deinit {}` eklendi (`scratchpad/deinit_sweep.py`
   mantığı: deinit'i olmayan her `class`). **Kural: yeni MainActor sınıfına açık deinit yaz.**

### Yayın altyapısı
- `github.com/hamzacakmakk/perch-site` (public): landing + `appcast.xml` →
  `https://hamzacakmakk.github.io/perch-site/appcast.xml` (HTTP 200). `make appcast`
  oraya kopyalar; yayın için orada `git push`.
- Kullanıcıdan bekleyenler (`docs/RELEASE.md`): Apple Developer Program + Developer ID
  sertifikası, `notarytool` profili, `generate_keys` → `SUPublicEDKey`, Polar Org ID.
  DMG'ler için private repo Releases herkese açık değil — ilk beta'da `perch-site`'a
  veya R2'ye.

### Sıradaki
1. Canlı dogfood: AX izni, Finder'dan Raf'a sürükleme, Spotify açıkken Çalan, Oturum
2. Faz 6: Project Radar (GitHub Actions/PR), komut paleti, Günün Özeti kartı
3. `noteEdited` sinyali (Notes → Session), Now Playing'in `perchSessionDidStart`'ı dinlemesi

### Faz 0-3 (öğlen/akşam) — özet
Detay git geçmişinde. Core/DesignSystem/Shell/Context/Notes/Providers+HUD beş agent'la yazıldı, 215 testle main'e girdi.

### Faz 0 (öğlen)
Repo, XcodeGen, çekirdek sözleşmeler, `docs/design/design-system-api.md`.
Kararlar: Perch · min macOS 15 · Context Engine önce · Developer ID + Polar (MAS yok).
