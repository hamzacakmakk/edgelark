# Edgelark — Ürün ve Uygulama Planı

Son güncelleme: 2026-09-21

---

## 1. Ürün tezi

Piyasada parçalar tek tek var: Codenotch (AI limit), Raycast (launcher), Dropover
(shelf), NotchNook (notch), Bartender. Hepsi birbirinden bağımsız.

Edgelark'ın tek farkı:

> **Bağlam motoru.** Uygulama hangi projede olduğunu bilir ve ekranın *tüm kenarları*
> o projeye göre yeniden şekillenir.

Cursor'da `matchcut` reposuna geçildiği an: sol kenardaki notlar `matchcut` notları
olur, üstteki halka o repoda koşan Claude Code agent'ını gösterir, sağ kenardaki shelf
o projenin dosyalarını tutar, müzik o projenin focus preset'ine geçer, gün sonunda
"bugün matchcut'ta ne yaptın" kartı çıkar. Hiçbir pencere açmadan.

Tek tek özellikler kopyalanabilir; bu omurga kopyalanamaz.

Hedef kitlenin gerçek acısı "not tutamıyorum" değil — **bağlam kaybı**. 4 agent koşuyor,
3 repo açık, hangisi bitti, ne yapıyordum.

---

## 2. Etkileşim modeli — Kenar Sistemi

Ekran çevresi 8 **zone**'a bölünür: 4 köşe + 4 kenar ortası. Her zone'a bir modül panel
bağlanır, kullanıcı değiştirebilir.

```
 ┌──[HUD: AI limitleri]──────────────────────┐
 │ ⌜ Sessions          Project Radar      ⌝ │
 │                                           │
 [Notlar]                            [Shelf] │
 │                                           │
 │ ⌞ Now Playing        Günün Özeti       ⌟ │
 └──────[Komut Paleti]───────────────────────┘
```

### Jestler

| Jest | Sonuç |
|---|---|
| İmleci zone'a değdir | 120 ms sonra **peek** (küçük ipucu şeridi) |
| Peek'te 250 ms daha dur | Panel tam açılır (spring) |
| Tıkla | Pinlenir, imleç çıkınca kapanmaz |
| İmleci uzaklaştır | 400 ms grace, sonra kapanır |
| Option + sürükle | Paneli o kenarda kaydır |
| Dosyayı kenara sürükle | Shelf otomatik açılır (drag-aware zone) |
| Kısayol (⌃⌥N vb.) | İmleçsiz, doğrudan aç |

### Kritik davranışlar

- **Yanlış tetiklenme koruması**: imleç hızı eşiğin üstündeyse tetikleme. Kenara doğru
  yavaşlayarak gitmek niyettir; hızla geçmek değil.
- **Fullscreen / Space farkındalığı**: panel aktif Space'te ve fullscreen uygulamanın
  üstünde (`.canJoinAllSpaces` + `.stationary`).
- **Çoklu monitör**: zone'lar aktif ekrana taşınır, her ekran için ayrı yapılandırma.
- **Menü çubuğu çakışması**: üst kenar yalnız notch/menubar dışı bölgeleri kullanır.

---

## 3. Modüller

### Faz 2 — Agent HUD (hook)

Claude Code, Codex, Cursor, Copilot limitleri: halkalar + reset countdown.

Codenotch'tan farkı: yalnız limit değil **agent session durumu**. Hangi repoda, kaç
dakikadır koşuyor, bitti mi, input mu bekliyor. Bittiğinde kenar boyunca ince ışık
dalgası + ilgili uygulamayı öne alma.

Veri kaynağı: `~/.claude/projects/*/*.jsonl`, `~/.claude/history.jsonl`, `sessions/` —
FSEvents ile lokal dosya izleme. (Codenotch keychain/SQLite yolunu kullanıyor; session
farkındalığı için dosya tabanlı yaklaşım daha sağlam.)

### Faz 3 — Context Engine + Scratch Notes (omurga, öncelikli)

**Context Engine** (görünmez):
- Accessibility API ile frontmost app + pencere başlığı → repo yolu çözümlemesi
  (VS Code / Cursor / Xcode / Terminal / iTerm başlık formatları için ayrı parser)
- Git durumu: branch, dirty count, ahead/behind, son commit
- Değişimde tüm modüllere `contextDidChange(project:)` yayını

**Scratch Notes**: proje-scoped, kenardan çıkan markdown. Açılışta imleç hazır,
Escape'te kaydedip kapanır. Markdown + kod bloğu + checkbox. Dosyalar kullanıcıda:
`~/.../Notes/<proje>.md` — lock-in yok, güven kazanır.

### Faz 4 — Now Playing, Shelf, Session

**Now Playing**: macOS 15.4'ten sonra `MediaRemote` entitlement'a bağlandı, üçüncü
parti erişemiyor. Seçilen yol: **ScriptingBridge ile Spotify + Apple Music doğrudan**
(Automation izni) **+ Spotify Web API** (playlist / focus preset kontrolü).
Alternatif olarak `mediaremote-adapter` yöntemi (SIP kapatmadan) yedekte.
Fark: proje başına playlist ve ses seviyesi hafızası.

**Shelf**: dosya / link / snippet park yeri, drag-aware, proje-scoped.

**Session**: tek tıkla DND, müzik, timer, notlar; bitince ne yapıldığını logla.

### Faz 6 — Radar, Palet, Özet

**Project Radar**: GitHub Actions durumu, açık PR'lar, review istekleri, Linear.
**Komut Paleti**: Raycast'e rakip değil; projelere/sessionlara/notlara/agent
aksiyonlarına scoped.
**Günün Özeti**: commit'ler, token harcaması, focus süresi → paylaşılabilir kart
(organik büyüme motoru).

---

## 4. Teknik mimari

```
edgelark/
├── project.yml                  # XcodeGen — .xcodeproj repoda yok
├── Makefile                     # gen / build / run / sign / release
├── Sources/
│   ├── App/                     # NSApplication delegate, LSUIElement, lifecycle
│   ├── Shell/                   # Panel motoru
│   │   ├── ZoneManager.swift        # 8 zone, hit-testing, hover state machine
│   │   ├── PanelWindow.swift        # NSPanel: nonactivating, .statusBar level
│   │   ├── PanelPresenter.swift     # spring animasyonları, peek -> expand
│   │   └── ScreenTopology.swift     # multi-monitor, Space, notch geometrisi
│   ├── Context/                 # Bağlam motoru
│   │   ├── FrontmostWatcher.swift   # AX API + NSWorkspace notifications
│   │   ├── ProjectResolver.swift    # pencere başlığı -> repo yolu
│   │   └── GitInspector.swift
│   ├── Modules/                 # AgentHUD / Notes / NowPlaying / Shelf / Session / Radar
│   ├── Providers/               # Claude / Codex / Cursor / Copilot adaptörleri
│   ├── DesignSystem/            # Tokens, Glass, Ring, Row, Chrome
│   ├── Store/                   # GRDB (SQLite) + UserDefaults + dosya
│   └── Settings/                # System Settings görünümlü panel
├── Tests/
├── docs/design/                 # frame spec'leri, ölçüler
├── docs/plans/                  # modül bazlı detay planlar
└── Scripts/                     # sign-local.sh, notarize.sh, appcast.sh
```

### Module protokolü

Ekosistemi mümkün kılan sözleşme. v3'te üçüncü parti eklenti sistemine dönüşür —
Codenotch'ta provider'lar hardcoded, Edgelark baştan açık tasarlanıyor.

```swift
protocol WorkspaceModule: AnyObject {
    static var id: ModuleID { get }
    var preferredZones: [Zone] { get }          // nereye yakışır
    var peekView: AnyView { get }               // kapalıyken görünen ipucu
    var expandedView: AnyView { get }           // açıkken
    var intrinsicSize: PanelSize { get }
    func contextDidChange(_ ctx: WorkContext)   // proje değişti
    func handle(_ intent: ModuleIntent) async   // komut paletinden / kısayoldan
}
```

### Stack kararları

- Swift 6.2, strict concurrency
- SwiftUI-first; `NSPanel` ve AX API için AppKit köprüsü
- **XcodeGen + SPM** — `.xcodeproj` üretilir, repoya girmez (AI destekli geliştirme için kritik)
- Sparkle — EdDSA imzalı appcast, GitHub Pages
- GRDB (SQLite), lokal-first. Bulut yok; v2'de opsiyonel CloudKit
- **Minimum macOS 15**, macOS 26'da `@available` ile tam Liquid Glass
- **Dağıtım: Developer ID + notarization, doğrudan indirme.** Mac App Store değil —
  Accessibility + Automation izinleri MAS sandbox'ında çalışmıyor. Pazarlık edilemez.

---

## 5. Apple sadakati — denetim listesi

"Güzel olsun" değil, her PR'da kontrol edilen kurallar.

1. **Tipografi**: yalnız SF Pro / SF Pro Rounded / SF Mono. Semantik ölçekler
   (`.title3`, `.body`, `.caption`), hardcoded pt yok.
2. **İkon**: yalnız SF Symbols 7. `.hierarchical` / `.palette` rendering,
   halkalarda variable color.
3. **Malzeme**: macOS 26'da `NSGlassEffectView` / `.glassEffect()`, yakın elemanlar
   `NSGlassEffectContainerView` ile gruplanır. macOS 15'te `NSVisualEffectView
   .hudWindow` fallback, `@available(macOS 26, *)` ile koşullu.
4. **Hareket**: yalnız Apple spring'leri — `.snappy` (panel aç/kapa), `.smooth`
   (değer geçişleri), `.bouncy` (onay). Custom easing yok. 200–350 ms bandı.
5. **Renk**: semantik renkler + sistem accent color. Marka rengi yalnız logo ve
   onboarding'de.
6. **Grid**: 8 pt. Köşe yarıçapları concentric (dış 16 -> iç 10).
7. **Erişilebilirlik**: Reduce Motion (spring -> fade), Reduce Transparency
   (glass -> solid), Increase Contrast, tam klavye navigasyonu, VoiceOver etiketleri.
   **Faz 5'te değil, her modülle birlikte.** Apple hissi burada.
8. **Ayarlar**: System Settings'in birebir dili — sidebar + `Form` + `LabeledContent`.
9. **Ses**: yalnız sistem sesleri, varsayılan kapalı.
10. **İlk çalıştırma**: izinler tek tek, nedeni açıklanarak, atlanabilir şekilde.
    Toplu izin duvarı yok.

---

## 6. Yol haritası

| Faz | İçerik | Çıktı |
|---|---|---|
| **0** | Repo, `project.yml`, Makefile, çekirdek sözleşmeler, menubar app iskeleti, `sign-local.sh` | Build alınıyor |
| **1** | Shell: ZoneManager + PanelWindow + hover state machine + multi-monitor · DesignSystem | Kenarlardan panel çıkıyor, his oturmuş |
| **2** | Context Engine + Scratch Notes | **Omurga çalışıyor — ürünün farkı kanıtlanmış** |
| **3** | Agent HUD + Claude Code / Codex / Cursor provider'ları | **Günlük kullanıma giriyor (dogfood)** |
| **4** | Now Playing + Shelf + Session | Ekosistem hissi |
| **5** | Ayarlar, onboarding, erişilebilirlik geçişi, Sparkle, notarization | **Public beta** |
| **6** | Radar, komut paleti, günün özeti, lisanslama | **1.0 lansmanı** |

Fazlar paralel subagent'larla sürülür; her faz bağımsız klasörlere bölünerek eşzamanlı yazılır.

### Gelir modeli

**Mac App Store'da abonelik satılamıyor — teknik sebep, tercih değil.**

MAS zorunlu sandbox ister. Edgelark'ın çekirdeği sandbox'ta çalışmaz:

| Edgelark'ın ihtiyacı | Sandbox'ta durumu |
|---|---|
| Accessibility API (başka uygulamaların pencere başlığını okumak) | Yasak — Context Engine tamamen ölür |
| Global mouse tracking / CGEvent tap | Yasak — Kenar Sistemi'nin tamamı ölür |
| AppleEvents -> Spotify, Apple Music | Yalnız temporary-exception ile, review'da kırılgan |
| Rastgele repo yollarını okumak (git durumu) | Yalnız kullanıcı tek tek seçerse |

StoreKit yalnız MAS'tan dağıtılan uygulamada çalışır, dolayısıyla StoreKit de yok.
Bu kategorinin tamamı aynı sebeple MAS dışında: Raycast, Alfred, CleanShot X,
Bartender, Dropover, NotchNook, Rectangle Pro.

**Seçilen yol:** Developer ID + notarization, doğrudan indirme; ödeme **Polar**
(geliştirici odaklı, merchant of record, %4) veya **Lemon Squeezy** (%5) ile.
Merchant of record oldukları için KDV/vergi beyanını onlar üstlenir — Türkiye'den
satarken bu belirleyici.

Marj karşılaştırması: MAS %15-30 kesinti · Polar/LS %4-5 kesinti.

Fiyat: Free (Agent HUD + Notes) / Pro 8 USD ay · 69 USD lifetime.

**Sonra değerlendirilecek:** Setapp (aylık sabit gelir, kurulu kullanıcı tabanı) ve
MAS'ta yalnız Notes + Shelf içeren kısıtlı "Edgelark Lite" (huni üstü). İkisi de 1.0'dan
sonra.

Lansman: Product Hunt + HN "Show HN" + X'te build-in-public.

---

## 7. Riskler

| Risk | Azaltma |
|---|---|
| MediaRemote kapalı | ScriptingBridge + Spotify Web API (bkz. Faz 4) |
| Provider'ların iç API'leri değişir | Hata **görünür** olsun (`stale` / `needsAuth`), uydurma sayı asla |
| AX API ile pencere okuma kırılgan | Editör başına parser + fallback: aktif Terminal cwd, son açılan repo |
| "Widget yığını" algısı | Lansman anlatısı bağlam motoru üzerine kurulur, özellik listesi üzerine değil |
| Hover paneller rahatsız eder | Hız eşiği + grace period + her zone kapatılabilir + tamamen kısayol modu |

---

## 8. Alınmış kararlar

| Karar | Seçim | Gerekçe |
|---|---|---|
| İsim | **Edgelark** | edge + lark: ekran kenarına konan ötücü kuş; ilk ad "Perch" başka bir uygulamayla çakıştı |
| Minimum macOS | **15+**, 26'da tam Liquid Glass | Pazarın ~%90'ı, iki görsel yol maliyeti kabul edilebilir |
| İlk omurga modülü | **Context Engine + Notlar** | Ürünün tek gerçek farkı; önce bu kanıtlanmalı |
| Dağıtım | Developer ID, doğrudan | MAS sandbox Accessibility/Automation'a izin vermiyor |
| Proje dosyası | XcodeGen | `.xcodeproj` diff'lenemez, AI destekli geliştirmeyi kilitler |
