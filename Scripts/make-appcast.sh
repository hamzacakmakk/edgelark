#!/usr/bin/env bash
# Sparkle appcast üretimi: dist/ içindeki DMG'den generate_appcast ile
# appcast.xml üretir; docs/appcast.xml'e (yedek) ve EDGELARK_SITE_DIR'e kopyalar.
# Yayın: appcast, public `edgelark-site` deposundan GitHub Pages ile servis edilir
# EDGELARK_SITE_DIR varsayılanı ../edgelark-site; oradan `git commit && git push` gerekir.
#
# - EdDSA imzası keychain'deki özel anahtarla atılır (generate_keys ile üretilen).
# - Sürüm notları CHANGELOG.md'deki `## [<sürüm>]` bölümünden alınır ve
#   appcast'e gömülür (--embed-release-notes).
# - Var olan docs/appcast.xml önce dist/'e kopyalanır; böylece eski sürümlerin
#   girdileri korunur, yalnız yeni sürüm eklenir.
#
# Ortam:
#   VERSION               Varsayılan project.yml MARKETING_VERSION.
#   DOWNLOAD_URL_PREFIX   Varsayılan https://github.com/<repo>/releases/download/v<sürüm>/
#   SPARKLE_BIN           generate_appcast'ın bulunduğu klasör (otomatik aranır).
#   DRY_RUN=1
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

VERSION="${VERSION:-$(project_setting MARKETING_VERSION)}"
[[ -n "$VERSION" ]] || die "Sürüm okunamadı."
DMG="$DIST_DIR/$APP_NAME-$VERSION.dmg"
NOTES_FILE="$DIST_DIR/$APP_NAME-$VERSION.md"
APPCAST_OUT="$DIST_DIR/appcast.xml"
APPCAST_DOCS="$ROOT_DIR/docs/appcast.xml"
EDGELARK_SITE_DIR="${EDGELARK_SITE_DIR:-$ROOT_DIR/../edgelark-site}"
DOWNLOAD_URL_PREFIX="${DOWNLOAD_URL_PREFIX:-https://github.com/$GITHUB_REPO/releases/download/v$VERSION/}"
CHANGELOG="$ROOT_DIR/CHANGELOG.md"

# --- generate_appcast'ı bul -------------------------------------------------

find_generate_appcast() {
  local candidates=()
  [[ -n "${SPARKLE_BIN:-}" ]] && candidates+=("$SPARKLE_BIN/generate_appcast")
  # Makefile'ın derivedDataPath'i (make build sonrası burada olur)
  candidates+=("$BUILD_DIR/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast")
  # SwiftPM yerel çözümlemesi
  candidates+=("$ROOT_DIR/.build/artifacts/sparkle/Sparkle/bin/generate_appcast")
  candidates+=("$ROOT_DIR/.build/checkouts/Sparkle/bin/generate_appcast")
  # Xcode'un varsayılan DerivedData'sı
  local dd
  for dd in "$HOME"/Library/Developer/Xcode/DerivedData/"$APP_NAME"-*/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast; do
    [[ -e "$dd" ]] && candidates+=("$dd")
  done
  # Homebrew cask (brew install --cask sparkle)
  for dd in /opt/homebrew/Caskroom/sparkle/*/bin/generate_appcast /usr/local/Caskroom/sparkle/*/bin/generate_appcast; do
    [[ -e "$dd" ]] && candidates+=("$dd")
  done
  # xcodebuild'in bildirdiği BUILD_DIR → DerivedData kökü
  if [[ -d "$ROOT_DIR/$APP_NAME.xcodeproj" ]]; then
    local build_products
    build_products="$(xcodebuild -project "$ROOT_DIR/$APP_NAME.xcodeproj" -scheme "$APP_NAME" -showBuildSettings 2>/dev/null \
      | sed -nE 's/^[[:space:]]*BUILD_DIR = (.*)$/\1/p' | head -1 || true)"
    if [[ -n "$build_products" ]]; then
      candidates+=("$(dirname "$(dirname "$build_products")")/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast")
    fi
  fi
  if command -v generate_appcast >/dev/null 2>&1; then
    candidates+=("$(command -v generate_appcast)")
  fi

  local c
  for c in "${candidates[@]}"; do
    if [[ -x "$c" ]]; then
      printf '%s\n' "$c"
      return 0
    fi
  done
  return 1
}

GENERATE_APPCAST="$(find_generate_appcast || true)"
if [[ -z "$GENERATE_APPCAST" ]]; then
  HELP="generate_appcast bulunamadı. 'make build' Sparkle paketini build/SourcePackages altına indirir; ya da: brew install --cask sparkle. Elle: SPARKLE_BIN=/yol/Sparkle/bin"
  if is_dry; then
    warn "$HELP"
    GENERATE_APPCAST="generate_appcast"
  else
    die "$HELP"
  fi
fi
log "generate_appcast: $GENERATE_APPCAST"

# --- Sürüm notları ------------------------------------------------------------

# CHANGELOG.md'den `## [<sürüm>]` başlığı ile bir sonraki `## ` arasını alır.
release_notes() {
  [[ -f "$CHANGELOG" ]] || return 1
  awk -v ver="$VERSION" '
    /^## \[/ { if (found) exit; if (index($0, "## [" ver "]") == 1) { found = 1; next } }
    found { print }
  ' "$CHANGELOG" | sed -e :a -e '/^\n*$/{$d;N;ba' -e '}'
}

NOTES="$(release_notes || true)"
if [[ -z "$NOTES" ]] && is_dry; then
  # release.sh kuru koşuda CHANGELOG'u terfi ettirmez; notların nereden geleceğini göster.
  NOTES="$(VERSION=Unreleased release_notes || true)"
  [[ -n "$NOTES" ]] && log "[kuru] '## [$VERSION]' henüz yok; notlar '## [Unreleased]'den gösteriliyor (release.sh terfi ettirecek)."
fi
if [[ -z "$NOTES" ]]; then
  warn "CHANGELOG.md'de '## [$VERSION]' bölümü yok ya da boş; appcast sürüm notu içermeyecek."
else
  log "Sürüm notları CHANGELOG.md'den alındı ($VERSION):"
  printf '%s\n' "$NOTES" | sed 's/^/   /'
fi

require_path "$DMG" "Önce Scripts/make-dmg.sh çalıştırın."

if is_dry; then
  log "[kuru] Yapılacaklar:"
  [[ -f "$APPCAST_DOCS" ]] && printf '  [kuru] cp %q %q  (eski girdiler korunur)\n' "$APPCAST_DOCS" "$APPCAST_OUT"
  [[ -n "$NOTES" ]] && printf '  [kuru] sürüm notları → %q\n' "$NOTES_FILE"
  run "$GENERATE_APPCAST" \
    --download-url-prefix "$DOWNLOAD_URL_PREFIX" \
    --link "https://github.com/$GITHUB_REPO" \
    --embed-release-notes \
    -o "$APPCAST_OUT" \
    "$DIST_DIR"
  run cp "$APPCAST_OUT" "$APPCAST_DOCS"
  log "[kuru] Appcast yayın adresi: $APPCAST_URL"
  exit 0
fi

mkdir -p "$DIST_DIR"
if [[ -f "$APPCAST_DOCS" ]]; then
  log "Var olan appcast dist/'e alınıyor (eski girdiler korunur)"
  cp "$APPCAST_DOCS" "$APPCAST_OUT"
fi
if [[ -n "$NOTES" ]]; then
  printf '%s\n' "$NOTES" >"$NOTES_FILE"
fi

log "Appcast üretiliyor (EdDSA imzası keychain'den)"
"$GENERATE_APPCAST" \
  --download-url-prefix "$DOWNLOAD_URL_PREFIX" \
  --link "https://github.com/$GITHUB_REPO" \
  --embed-release-notes \
  -o "$APPCAST_OUT" \
  "$DIST_DIR"

[[ -f "$APPCAST_OUT" ]] || die "generate_appcast appcast.xml üretmedi. EdDSA anahtarı için: generate_keys (docs/RELEASE.md §3)."
# generate_appcast anahtar yoksa hata vermez, imzasız girdi yazar; o sürüm güncellenemez.
if [[ "$(grep -c '<enclosure' "$APPCAST_OUT")" != "$(grep '<enclosure' "$APPCAST_OUT" | grep -c 'sparkle:edSignature=')" ]]; then
  die "Appcast'te EdDSA imzası olmayan girdi var. Keychain'deki anahtar SUPublicEDKey ile eşleşmiyor (docs/RELEASE.md §3)."
fi
mkdir -p "$(dirname "$APPCAST_DOCS")"
cp "$APPCAST_OUT" "$APPCAST_DOCS"
if [[ -d "$EDGELARK_SITE_DIR" ]]; then
  cp "$APPCAST_OUT" "$EDGELARK_SITE_DIR/appcast.xml"
  log "edgelark-site güncellendi: $EDGELARK_SITE_DIR/appcast.xml — yayın için: (cd $EDGELARK_SITE_DIR && git add appcast.xml && git commit -m 'appcast' && git push)"
else
  warn "EDGELARK_SITE_DIR bulunamadı ($EDGELARK_SITE_DIR) — appcast'i elle edgelark-site deposuna kopyala."
fi
rm -f "$NOTES_FILE"

log "Appcast → $APPCAST_DOCS"
grep -E "sparkle:version=|sparkle:shortVersionString=|<enclosure" "$APPCAST_DOCS" | head -6 | sed 's/^/   /' || true
log "Yayın adresi: $APPCAST_URL"
