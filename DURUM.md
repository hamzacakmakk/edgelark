# Perch — Durum

## 2026-09-21

**Faz 0 tamam.**

- Repo kuruldu: `github.com/hamzacakmakk/perch` (private)
- XcodeGen + Makefile build sistemi çalışıyor — `make build` → BUILD SUCCEEDED
- `Sources/Core/` çekirdek sözleşmeler yazıldı: `Zone`, `PanelSize`, `PanelPhase`,
  `WorkContext`, `Project`, `GitStatus`, `WorkspaceModule`, `ModuleIntent`, `PerchLog`
- `Sources/App/` accessory app iskeleti: LSUIElement, menü çubuğu öğesi
- `docs/design/design-system-api.md` — paralel geliştirme için bağlayıcı API sözleşmesi
- Kararlar: isim **Perch**, min **macOS 15** (26'da Liquid Glass), omurga olarak
  **Context Engine önce**, dağıtım **Developer ID + Polar** (MAS sandbox'ı Accessibility'yi
  öldürdüğü için App Store yok — gerekçe `PLAN.md` bölüm 6)

**Sıradaki:** Faz 1-3 beş paralel iş kolunda — DesignSystem, Shell (panel motoru),
Context Engine, Store + Notes, Providers + Agent HUD.
