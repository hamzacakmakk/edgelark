#!/usr/bin/env bash
# DMG üretimi: Edgelark.app + Applications kısayolu, sade (arka plan görseli yok).
# Ardından DMG imzalanır ve notarize edilir (Scripts/notarize.sh).
#
# Çıktı: dist/Edgelark-<sürüm>.dmg — volume adı "Edgelark <sürüm>".
#
# Ortam:
#   VERSION            Varsayılan project.yml MARKETING_VERSION.
#   APP_PATH           Varsayılan dist/Edgelark.app (build-release.sh çıktısı).
#   SIGNING_IDENTITY   Varsayılan "Developer ID Application".
#   NOTARY_PROFILE     notarize.sh'e geçer.
#   SKIP_NOTARIZE=1    DMG'yi notarize etme (yalnız yerel deneme).
#   UNSIGNED_DMG=1     DMG'yi imzalama ve gönderme. Yerel Developer ID yoksa kullanılır; içindeki
#                      uygulama notarize ve zımbalı olduğu için Gatekeeper'dan geçer.
#   DRY_RUN=1
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

VERSION="${VERSION:-$(project_setting MARKETING_VERSION)}"
APP_PATH="${APP_PATH:-$DIST_DIR/$APP_NAME.app}"
IDENTITY="${SIGNING_IDENTITY:-Developer ID Application}"
[[ -n "$VERSION" ]] || die "Sürüm okunamadı (VERSION ya da project.yml MARKETING_VERSION)."

DMG="$DIST_DIR/$APP_NAME-$VERSION.dmg"
VOLUME="$APP_NAME $VERSION"
STAGING="$BUILD_DIR/dmg-staging"

require_path "$APP_PATH" "Önce Scripts/build-release.sh çalıştırın."
[[ "${UNSIGNED_DMG:-0}" == "1" ]] || require_signing_identity "$IDENTITY"

log "DMG hazırlanıyor: $DMG (volume: '$VOLUME')"
run rm -rf "$STAGING"
run mkdir -p "$STAGING" "$DIST_DIR"
run cp -R "$APP_PATH" "$STAGING/"
run ln -s /Applications "$STAGING/Applications"

# Eski DMG kalmışsa hdiutil -ov ile ezilir; yine de temiz başlayalım.
run rm -f "$DMG"
run_logged dmg hdiutil create \
  -volname "$VOLUME" \
  -srcfolder "$STAGING" \
  -ov \
  -format UDZO \
  -fs HFS+ \
  "$DMG"
run rm -rf "$STAGING"

if [[ "${UNSIGNED_DMG:-0}" == "1" ]]; then
  is_dry || xcrun stapler validate "$APP_PATH" >/dev/null || die "Uygulama notarize edilmemiş; imzasız DMG'ye konmaz."
  log "Hazır: $DMG (imzasız DMG, notarize uygulama)"
  exit 0
fi

log "DMG imzalanıyor ('$IDENTITY', timestamp)"
run codesign --force --sign "$IDENTITY" --timestamp "$DMG"
if ! is_dry; then
  codesign --verify --verbose=2 "$DMG"
fi

if [[ "${SKIP_NOTARIZE:-0}" == "1" ]]; then
  warn "SKIP_NOTARIZE=1: DMG notarize edilmedi (dağıtma!)."
else
  log "DMG notarize ediliyor"
  "$SCRIPTS_DIR/notarize.sh" "$DMG"
fi

if ! is_dry; then
  size="$(du -h "$DMG" | cut -f1)"
  log "Hazır: $DMG ($size)"
else
  log "[kuru] Hazır olacak: $DMG"
fi
