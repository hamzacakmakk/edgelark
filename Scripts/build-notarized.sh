#!/usr/bin/env bash
# Tek adımda imzalı + notarize edilmiş uygulama, Xcode'daki Apple hesabıyla:
# archive → Developer ID (Xcode'un bulut sertifikası) → Apple'a yükle → onayı bekle → dist/Edgelark.app
#
# Yerel Developer ID sertifikası ve uygulama parolası GEREKMEZ; Xcode > Settings > Accounts'ta
# hesap sahibi oturum açmış olmalı. Yerel sertifikayla çalışan yol: build-release.sh + notarize.sh
#
# Ortam:
#   DEVELOPMENT_TEAM   Apple Team ID (zorunlu)
#   DRY_RUN=1
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

require_env DEVELOPMENT_TEAM "Team ID: developer.apple.com/account → Membership details."
TEAM="${DEVELOPMENT_TEAM:-TEAMID}"
ARCHIVE="$BUILD_DIR/$APP_NAME.xcarchive"
OPTIONS="$BUILD_DIR/ExportUpload.plist"
OUT="$BUILD_DIR/notarized"
APP_OUT="$DIST_DIR/$APP_NAME.app"

require_signing_identity "Apple Development"
run xcodegen generate --quiet

log "Arşivleniyor: $ARCHIVE"
run rm -rf "$ARCHIVE" "$OUT"
run_logged archive xcodebuild -project "$APP_NAME.xcodeproj" -scheme "$APP_NAME" -configuration Release \
  -derivedDataPath "$BUILD_DIR" -archivePath "$ARCHIVE" archive \
  DEVELOPMENT_TEAM="$TEAM" CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Apple Development" \
  ENABLE_HARDENED_RUNTIME=YES CODE_SIGNING_REQUIRED=YES CODE_SIGNING_ALLOWED=YES \
  OTHER_CODE_SIGN_FLAGS="--timestamp"

if ! is_dry; then
  rm -f "$OPTIONS"
  plutil -create xml1 "$OPTIONS"
  plutil -insert method -string developer-id "$OPTIONS"
  plutil -insert destination -string upload "$OPTIONS"
  plutil -insert teamID -string "$TEAM" "$OPTIONS"
  plutil -insert signingStyle -string automatic "$OPTIONS"
fi

log "Developer ID ile imzalanıp Apple'a yükleniyor"
run_logged upload xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$OPTIONS" \
  -exportPath "$BUILD_DIR/upload" -allowProvisioningUpdates

if is_dry; then
  run xcodebuild -exportNotarizedApp -archivePath "$ARCHIVE" -exportPath "$OUT"
  exit 0
fi

log "Apple'ın onayı bekleniyor (en çok 30 dk)"
for _ in $(seq 1 90); do
  if xcodebuild -exportNotarizedApp -archivePath "$ARCHIVE" -exportPath "$OUT" >"$LOG_DIR/notarized.log" 2>&1; then break; fi
  sleep 20
done
[[ -d "$OUT/$APP_NAME.app" ]] || { tail -n 20 "$LOG_DIR/notarized.log" >&2; die "Onay alınamadı. Xcode > Organizer'da durumuna bak."; }

mkdir -p "$DIST_DIR"; rm -rf "$APP_OUT"
ditto "$OUT/$APP_NAME.app" "$APP_OUT"
codesign --verify --deep --strict "$APP_OUT"
xcrun stapler validate "$APP_OUT"
spctl -a -vv "$APP_OUT"
log "Hazır: $APP_OUT"
