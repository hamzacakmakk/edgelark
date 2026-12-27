#!/usr/bin/env bash
# Sürüm çıkarma akışı — tek komut, sırayla:
#
#   1. Ön kontroller: temiz çalışma ağacı, araçlar, etiket çakışması
#   2. Sürümü project.yml MARKETING_VERSION'dan oku; CURRENT_PROJECT_VERSION'ı 1 artır
#   3. CHANGELOG.md'de `## [<sürüm>]` yoksa `## [Unreleased]`'i o sürüme terfi ettir
#   4. build-release.sh   → dist/Edgelark.app
#   5. notarize.sh        → .app notarize + staple
#   6. make-dmg.sh        → dist/Edgelark-<sürüm>.dmg (imzalı + notarize)
#   7. make-appcast.sh    → docs/appcast.xml
#   8. git commit + git tag v<sürüm>   (PUSH ETMEZ)
#
# Sürüm numarasını (MARKETING_VERSION) bu betik artırmaz; onu sen belirlersin.
#
# Ortam:
#   DEVELOPMENT_TEAM, NOTARY_PROFILE, SIGNING_IDENTITY  → alt betiklere geçer
#   ALLOW_DIRTY=1     Kirli çalışma ağacıyla devam et (önerilmez)
#   DRY_RUN=1         Hiçbir şey derlemez, imzalamaz, dosya değiştirmez, commit atmaz
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

VERSION="$(project_setting MARKETING_VERSION)"
BUILD_NUMBER="$(project_setting CURRENT_PROJECT_VERSION)"
[[ -n "$VERSION" && -n "$BUILD_NUMBER" ]] || die "project.yml'den sürüm okunamadı."
NEW_BUILD_NUMBER=$((BUILD_NUMBER + 1))
TAG="v$VERSION"
TODAY="$(date +%Y-%m-%d)"
CHANGELOG="$ROOT_DIR/CHANGELOG.md"
DMG="$DIST_DIR/$APP_NAME-$VERSION.dmg"

is_dry && log "KURU KOŞU — hiçbir şey derlenmez, imzalanmaz, yazılmaz."
log "Sürüm: $APP_NAME $VERSION · build $BUILD_NUMBER → $NEW_BUILD_NUMBER · etiket $TAG"

# --- 1. Ön kontroller ---------------------------------------------------------

log "Ön kontroller"
for tool in xcodegen xcodebuild git hdiutil; do
  command -v "$tool" >/dev/null 2>&1 || die "'$tool' bulunamadı."
done

if [[ -n "$(git status --porcelain)" ]]; then
  if [[ "${ALLOW_DIRTY:-0}" == "1" ]] || is_dry; then
    warn "Çalışma ağacı kirli; devam ediliyor."
  else
    die "Çalışma ağacı kirli. Önce commit atın ya da ALLOW_DIRTY=1 verin."
  fi
fi

BRANCH="$(git rev-parse --abbrev-ref HEAD)"
[[ "$BRANCH" == "main" ]] || warn "Dal '$BRANCH' (main değil). Etiket bu daldan atılacak."

if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
  die "Etiket $TAG zaten var. project.yml → MARKETING_VERSION değerini artırın."
fi

if [[ -f "$CHANGELOG" ]] && ! grep -q "^## \[$VERSION\]" "$CHANGELOG"; then
  if ! grep -q "^## \[Unreleased\]" "$CHANGELOG"; then
    die "CHANGELOG.md'de ne '## [$VERSION]' ne de '## [Unreleased]' var."
  fi
  PROMOTE_CHANGELOG=1
else
  PROMOTE_CHANGELOG=0
fi

# Uzun derlemeden önce: imza, notarization ve güncelleme anahtarı hazır mı?
preflight() { if is_dry; then warn "$1"; else die "$1"; fi; }
# Yerel Developer ID varsa klasik yol (notarytool), yoksa Xcode'daki hesap kullanılır.
if security find-identity -v -p codesigning | grep "${SIGNING_IDENTITY:-Developer ID Application}" >/dev/null; then
  VIA_XCODE=0
  xcrun notarytool history --keychain-profile "${NOTARY_PROFILE:-edgelark-notary}" >/dev/null 2>&1 \
    || preflight "notarytool profili '${NOTARY_PROFILE:-edgelark-notary}' yok ya da geçersiz (docs/RELEASE.md §2)."
else
  VIA_XCODE=1
  log "Yerel Developer ID yok; imza ve notarization Xcode hesabıyla yapılacak."
fi
[[ -n "$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$ROOT_DIR/Sources/App/Info.plist")" ]] \
  || preflight "Info.plist'te SUPublicEDKey boş; bu sürümü kuranlar güncelleme alamaz (docs/RELEASE.md §3)."

# --- 2. Build numarasını artır -------------------------------------------------

log "project.yml: CURRENT_PROJECT_VERSION \"$BUILD_NUMBER\" → \"$NEW_BUILD_NUMBER\""
if is_dry; then
  printf '  [kuru] sed -i "" -E "s/^(\\s*CURRENT_PROJECT_VERSION:\\s*)\\"%s\\"/\\1\\"%s\\"/" project.yml\n' "$BUILD_NUMBER" "$NEW_BUILD_NUMBER"
else
  sed -i '' -E "s/^([[:space:]]*CURRENT_PROJECT_VERSION:[[:space:]]*)\"$BUILD_NUMBER\"/\1\"$NEW_BUILD_NUMBER\"/" "$ROOT_DIR/project.yml"
  [[ "$(project_setting CURRENT_PROJECT_VERSION)" == "$NEW_BUILD_NUMBER" ]] || die "project.yml güncellenemedi."
fi

# Hata olursa neyin değiştiğini söyle.
on_error() {
  local code=$?
  if [[ $code -ne 0 ]] && ! is_dry; then
    warn "Sürüm akışı yarıda kesildi. project.yml (build numarası) ve CHANGELOG.md değişmiş olabilir:"
    warn "  git checkout -- project.yml CHANGELOG.md   ile geri alabilirsiniz."
  fi
}
trap on_error EXIT

# --- 3. CHANGELOG --------------------------------------------------------------

if [[ "$PROMOTE_CHANGELOG" == "1" ]]; then
  log "CHANGELOG.md: '## [Unreleased]' → '## [$VERSION] - $TODAY' (Unreleased boş kalır)"
  if is_dry; then
    printf '  [kuru] CHANGELOG.md düzenlenecek\n'
  else
    # Unreleased başlığından hemen sonra yeni sürüm başlığı eklenir; içerik altına kayar.
    awk -v ver="$VERSION" -v day="$TODAY" '
      /^## \[Unreleased\]/ { print; print ""; print "## [" ver "] - " day; next }
      { print }
    ' "$CHANGELOG" >"$CHANGELOG.tmp" && mv "$CHANGELOG.tmp" "$CHANGELOG"
  fi
else
  log "CHANGELOG.md: '## [$VERSION]' bölümü mevcut"
fi

# --- 4–7. Derle → notarize → DMG → appcast -----------------------------------

if [[ "$VIA_XCODE" == "1" ]]; then
  log "─── build-notarized.sh"
  "$SCRIPTS_DIR/build-notarized.sh"
  export UNSIGNED_DMG=1
else
  log "─── build-release.sh"
  "$SCRIPTS_DIR/build-release.sh"

  log "─── notarize.sh (app)"
  "$SCRIPTS_DIR/notarize.sh" "$DIST_DIR/$APP_NAME.app"
fi

log "─── make-dmg.sh (DMG + imza + notarize)"
"$SCRIPTS_DIR/make-dmg.sh"

log "─── make-appcast.sh"
"$SCRIPTS_DIR/make-appcast.sh"

# --- 8. Commit + tag -----------------------------------------------------------

log "Git: sürüm commit'i ve etiket $TAG"
run git add project.yml CHANGELOG.md docs/appcast.xml
run git commit -m "Sürüm $TAG" -m "Build $NEW_BUILD_NUMBER · DMG notarize edildi · appcast güncellendi"
run git tag -a "$TAG" -m "$APP_NAME $VERSION"

trap - EXIT

# --- Sonraki adımlar (elle) ----------------------------------------------------

cat <<NEXT

✓ Sürüm $VERSION hazır. Push EDİLMEDİ. Sıradaki adımlar:

  1. Değişiklikleri ve etiketi gönder:
       git push origin $BRANCH --follow-tags

  2. GitHub Release oluştur ve DMG'yi yükle (appcast bu adrese bakar):
       gh release create $TAG "$DMG" \\
         --title "$APP_NAME $VERSION" --notes-file <(awk '/^## \\[$VERSION\\]/{f=1;next} /^## \\[/{f=0} f' CHANGELOG.md)

  3. Appcast'i yayınla (edgelark-site deposu); birkaç dakika içinde burada görünür:
       (cd ../edgelark-site && git add appcast.xml && git commit -m "appcast $TAG" && git push)
       curl -s $APPCAST_URL | head -20

  4. Eski sürümde "Güncellemeleri Denetle" ile doğrula.
NEXT
