#!/usr/bin/env bash
# Sürüm derlemesi: xcodegen → xcodebuild archive (Release) → Developer ID export.
#
# Çıktı: dist/Edgelark.app (Developer ID ile imzalı, hardened runtime, entitlements'lı).
# Notarization ayrı adımdır: Scripts/notarize.sh
#
# Ortam:
#   DEVELOPMENT_TEAM   Apple Team ID (zorunlu). developer.apple.com/account → Membership.
#   SIGNING_IDENTITY   Varsayılan "Developer ID Application" (tam ad da verilebilir).
#   DRY_RUN=1          Derlemez, imzalamaz; yapacaklarını yazar.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

TEAM_HELP="Apple Developer Program üyeliği gerekir (99 USD/yıl). Team ID: developer.apple.com/account → Membership details → Team ID. Sonra: export DEVELOPMENT_TEAM=XXXXXXXXXX"
require_env DEVELOPMENT_TEAM "$TEAM_HELP"
TEAM="${DEVELOPMENT_TEAM:-TEAMID}"
IDENTITY="${SIGNING_IDENTITY:-Developer ID Application}"

ARCHIVE="$BUILD_DIR/$APP_NAME.xcarchive"
EXPORT_OPTIONS="$BUILD_DIR/ExportOptions.plist"
APP_OUT="$DIST_DIR/$APP_NAME.app"

VERSION="$(project_setting MARKETING_VERSION)"
BUILD_NUMBER="$(project_setting CURRENT_PROJECT_VERSION)"
[[ -n "$VERSION" && -n "$BUILD_NUMBER" ]] || die "project.yml'den MARKETING_VERSION / CURRENT_PROJECT_VERSION okunamadı."

log "Sürüm derlemesi: $APP_NAME $VERSION ($BUILD_NUMBER) · takım $TEAM · kimlik '$IDENTITY'"
require_signing_identity "$IDENTITY"

log "Xcode projesi üretiliyor (xcodegen)"
run xcodegen generate --quiet

log "Arşivleniyor: $ARCHIVE"
run rm -rf "$ARCHIVE"
run_logged archive xcodebuild \
  -project "$APP_NAME.xcodeproj" \
  -scheme "$APP_NAME" \
  -configuration Release \
  -derivedDataPath "$BUILD_DIR" \
  -archivePath "$ARCHIVE" \
  archive \
  DEVELOPMENT_TEAM="$TEAM" \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY="$IDENTITY" \
  ENABLE_HARDENED_RUNTIME=YES \
  CODE_SIGNING_REQUIRED=YES \
  CODE_SIGNING_ALLOWED=YES \
  OTHER_CODE_SIGN_FLAGS="--timestamp"

log "ExportOptions.plist yazılıyor: $EXPORT_OPTIONS (method: developer-id)"
export_options_plist() {
  cat <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>developer-id</string>
	<key>teamID</key>
	<string>$TEAM</string>
	<key>signingStyle</key>
	<string>manual</string>
	<key>signingCertificate</key>
	<string>$IDENTITY</string>
	<key>destination</key>
	<string>export</string>
</dict>
</plist>
PLIST
}
if is_dry; then
  printf '  [kuru] içerik:\n'
  export_options_plist | sed 's/^/     /'
else
  mkdir -p "$BUILD_DIR"
  export_options_plist >"$EXPORT_OPTIONS"
fi

log "Dışa aktarılıyor: $APP_OUT"
run mkdir -p "$DIST_DIR"
run rm -rf "$APP_OUT"
run_logged export xcodebuild \
  -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportOptionsPlist "$EXPORT_OPTIONS" \
  -exportPath "$DIST_DIR"

if is_dry; then
  log "[kuru] İmza doğrulaması atlandı."
  exit 0
fi

[[ -d "$APP_OUT" ]] || die "Export sonrası $APP_OUT bulunamadı; $LOG_DIR/export.log'a bakın."

log "İmza doğrulanıyor"
codesign --verify --deep --strict --verbose=2 "$APP_OUT"
codesign -dvv "$APP_OUT" 2>&1 | grep -E "Authority=|TeamIdentifier=|Identifier=" | sed 's/^/   /'
log "Entitlements"
codesign -d --entitlements :- "$APP_OUT" 2>/dev/null | grep -E "apple-events" | sed 's/^/   /' || warn "apple-events entitlement görünmüyor"
log "Sparkle çerçevesi"
codesign --verify --strict "$APP_OUT/Contents/Frameworks/Sparkle.framework" && echo "   Sparkle.framework imzalı"

# Apple, içteki tek bir ad-hoc yardımcı yüzünden bütün paketi reddeder; göndermeden yakala.
log "İçteki yardımcılar (hepsi $TEAM ile imzalı olmalı)"
while IFS= read -r -d '' nested; do
  info="$(codesign -dvv "$nested" 2>&1 || true)"
  [[ "$info" == *"TeamIdentifier=$TEAM"* && "$info" == *"runtime"* ]] \
    || die "İmza eksik: ${nested#"$APP_OUT"/} (takım kimliği ya da hardened runtime yok)."
done < <(find "$APP_OUT/Contents" -type d -name Current -prune -o \
  \( -name '*.xpc' -o -name '*.app' -o -name '*.framework' -o -name Autoupdate \) -print0)
echo "   tamam"

log "Hazır: $APP_OUT — sıradaki adım: Scripts/notarize.sh \"$APP_OUT\""
