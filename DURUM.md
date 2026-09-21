# Perch — Durum

## 2026-09-21 (akşam) — Faz 0-3 main'de, uygulama çalışıyor

**Build:** `make build` ✅ · `make test` ✅ **167 test** (126 XCTest + 41 Swift Testing)
**Çalışıyor:** menü çubuğunda 🐦, çökme yok. Erişilebilirlik izni verilince kenar
sistemi ve pencere başlığı okuma kendiliğinden devreye giriyor.

### Main'de olanlar
| Katman | Durum | Not |
|---|---|---|
| Core | ✅ | Sözleşmeler `nonisolated`; `panelWillAppear/Disappear` kancaları; modül→Shell bildirimleri (`requestsDismiss`, `requestsExpand`) |
| DesignSystem | ✅ | macOS 26 `.glassEffect`, 15'te `NSVisualEffectView`; Reduce Motion/Transparency içeride; `UsageRing`, `PanelChrome`, `PeekStrip` |
| Shell | ✅ | 8 zone, hover durum makinesi (120/250/400 ms, 1200 pt/s hız koruması), pin, çoklu monitör, notch geometrisi; açık panel key window |
| Context Engine | ✅ | AX + `AXObserver`; VS Code ailesi/Cursor/Xcode/JetBrains/Terminal/iTerm/Ghostty… parser'ları; repo indeksi (15 depo/55 ms); git tek çağrı 1.5 s timeout; 300 ms debounce + başlık özeti (spinner titremesi düzeltildi) |
| Store + Notes | ✅ | `~/Documents/Perch/Notes/<proje>.md`, lock-in yok; Escape→kaydet-kapat; ⌘↩ checkbox; çakışmada disk kazanır, yazılmamış metin `## Perch'ten kurtarılan` altına |
| Providers + Agent HUD | ✅ | Claude Code (`~/.claude/sessions/*.json` + `projects/*.jsonl`), Codex (`token_count.rate_limits`), Copilot (`gh api`), Cursor (kurulu değil → `needsAuth`); backoff 60 s→15 dk diskte; oturum bitti → sistem bildirimi + panel aç |

### Bilinçli kararlar
- **Claude kotası uydurulmuyor.** Anthropic hesap kotasını yerelde hiçbir yere yazmıyor;
  sağlayıcı 5 saatlik pencerenin reset saatini ve token toplamını veriyor, oran yalnız
  kullanıcı `perch.provider.claude.tokenBudget` tanımlarsa hesaplanıyor.
- Hiçbir sağlayıcı `.official` değil — hepsi satıcının iç uçları, `.derived`.
- Açık panel gövdesine tıklama pinler ama çözmez; çözmek için kenar şeridine tıklanır
  (modülün düğmesine basmak paneli kapatmasın).
- Zone→modül ataması tek `UserDefaults` anahtarında (`perch.shell.zoneAssignments`).

### Sıradaki
1. Canlı dogfood: AX izni ver → sol kenarda Notlar, üstte Agent HUD; Cursor'da repo
   değiştir → notlar değişiyor mu
2. Ayarlar penceresi (System Settings dili), onboarding izin akışı (Faz 5)
3. Now Playing (ScriptingBridge + Spotify Web API), Shelf, Session (Faz 4)
4. Sparkle + notarization + Polar lisans

### Faz 0 (öğlen)
Repo, XcodeGen, çekirdek sözleşmeler, `docs/design/design-system-api.md`.
Kararlar: Perch · min macOS 15 · Context Engine önce · Developer ID + Polar (MAS yok).
