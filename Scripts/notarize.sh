#!/usr/bin/env bash
# Apple notarization: notarytool submit --wait → stapler staple.
#
# Kullanım:
#   Scripts/notarize.sh [dist/Edgelark.app | dist/Edgelark-1.0.0.dmg]
#   (varsayılan dist/Edgelark.app)
#
# .app için önce zip'lenir (ditto), zip gönderilir, bilet .app'e zımbalanır.
# .dmg doğrudan gönderilir ve zımbalanır.
#
# Ortam:
#   NOTARY_PROFILE   notarytool keychain profili (varsayılan "edgelark-notary").
#                    Yoksa store-credentials komutu tam olarak yazdırılır.
#   DRY_RUN=1        Gönderim yapmaz.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

TARGET="${1:-$DIST_DIR/$APP_NAME.app}"
PROFILE="${NOTARY_PROFILE:-edgelark-notary}"

STORE_HELP="Profil oluşturmak için (bir kez):
   xcrun notarytool store-credentials \"$PROFILE\" \\
     --apple-id \"APPLE_ID_EPOSTANIZ\" \\
     --team-id \"TEAM_ID\" \\
     --password \"xxxx-xxxx-xxxx-xxxx\"
   Parola: appleid.apple.com → Sign-In and Security → App-Specific Passwords → + (adı: notarytool).
   Bkz. docs/RELEASE.md §2."

require_path "$TARGET" "Önce Scripts/build-release.sh (ya da make-dmg.sh) çalıştırın."

# Profil var mı? notarytool kimlik bilgilerini keychain'de bu servis adıyla tutar.
profile_exists() {
  security find-generic-password -s "com.apple.gke.notary.tool" -a "$PROFILE" >/dev/null 2>&1 \
    || xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1
}

if ! profile_exists; then
  if is_dry; then
    warn "notarytool profili '$PROFILE' bulunamadı (kuru koşu, devam ediliyor)."
    printf '   %s\n' "$STORE_HELP" >&2
  else
    die "notarytool profili '$PROFILE' bulunamadı.
$STORE_HELP"
  fi
fi

SUBMISSION="$TARGET"
CLEANUP=""
case "$TARGET" in
  *.app)
    SUBMISSION="$BUILD_DIR/$(basename "$TARGET" .app)-notarize.zip"
    CLEANUP="$SUBMISSION"
    log "Zip'leniyor (ditto --keepParent): $SUBMISSION"
    run mkdir -p "$BUILD_DIR"
    run rm -f "$SUBMISSION"
    run ditto -c -k --keepParent "$TARGET" "$SUBMISSION"
    ;;
  *.dmg|*.pkg|*.zip)
    ;;
  *)
    die "Desteklenmeyen hedef: $TARGET (.app, .dmg, .pkg, .zip)"
    ;;
esac

log "Notarization'a gönderiliyor: $SUBMISSION (profil: $PROFILE, --wait)"
if is_dry; then
  run xcrun notarytool submit "$SUBMISSION" --keychain-profile "$PROFILE" --wait --timeout 30m
  run xcrun stapler staple "$TARGET"
  [[ -n "$CLEANUP" ]] && run rm -f "$CLEANUP"
  log "[kuru] Notarization atlandı."
  exit 0
fi

mkdir -p "$LOG_DIR"
SUBMIT_LOG="$LOG_DIR/notarize-$(basename "$TARGET").log"
if ! xcrun notarytool submit "$SUBMISSION" --keychain-profile "$PROFILE" --wait --timeout 30m >"$SUBMIT_LOG" 2>&1; then
  warn "notarytool submit başarısız ($SUBMIT_LOG):"
  tail -n 20 "$SUBMIT_LOG" >&2
  exit 1
fi

SUBMISSION_ID="$(grep -m1 -E '^\s*id:' "$SUBMIT_LOG" | awk '{print $2}')"
STATUS="$(grep -E '^\s*status:' "$SUBMIT_LOG" | tail -1 | awk '{print $2}')"
log "Gönderim $SUBMISSION_ID → durum: ${STATUS:-?}"

if [[ "$STATUS" != "Accepted" ]]; then
  warn "Notarization kabul edilmedi. Ayrıntılı günlük:"
  printf '   xcrun notarytool log %s --keychain-profile "%s"\n' "$SUBMISSION_ID" "$PROFILE" >&2
  xcrun notarytool log "$SUBMISSION_ID" --keychain-profile "$PROFILE" 2>/dev/null | head -60 >&2 || true
  exit 1
fi

log "Bilet zımbalanıyor: $TARGET"
xcrun stapler staple "$TARGET"
xcrun stapler validate "$TARGET"

[[ -n "$CLEANUP" ]] && rm -f "$CLEANUP"

log "Gatekeeper değerlendirmesi"
case "$TARGET" in
  *.app) spctl -a -vv "$TARGET" 2>&1 | sed 's/^/   /' ;;
  *.dmg) spctl -a -vv -t open --context context:primary-signature "$TARGET" 2>&1 | sed 's/^/   /' ;;
esac

log "Notarize edildi: $TARGET"
