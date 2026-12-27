#!/usr/bin/env bash
# Dağıtım betiklerinin ortak yardımcıları. Doğrudan çalıştırılmaz; diğer
# betikler `source` eder.
#
#   DRY_RUN=1   Hiçbir komut çalıştırılmaz, yapılacak iş `[kuru]` önekiyle yazılır.
#               İmzalama, notarization, git yazma — hiçbiri olmaz.
#
# Tüm betikler repo kökünden (ROOT_DIR) çalışır; hangi klasörden çağrıldığı önemsizdir.

DRY_RUN="${DRY_RUN:-0}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${BUILD_DIR:-$ROOT_DIR/build}"
DIST_DIR="${DIST_DIR:-$ROOT_DIR/dist}"
LOG_DIR="$BUILD_DIR/logs"
APP_NAME="Edgelark"
SCRIPTS_DIR="$ROOT_DIR/Scripts"

# GitHub deposu: DMG'ler Releases'e, appcast edgelark-site deposuna gider.
GITHUB_REPO="${GITHUB_REPO:-hamzacakmakk/edgelark}"
APPCAST_URL="${APPCAST_URL:-https://hamzacakmakk.github.io/edgelark-site/appcast.xml}"

cd "$ROOT_DIR"

log()  { printf '→ %s\n' "$*"; }
warn() { printf '⚠ %s\n' "$*" >&2; }
die()  { printf '✗ %s\n' "$*" >&2; exit 1; }
is_dry() { [[ "$DRY_RUN" == "1" ]]; }

# Komutu çalıştırır; kuru koşuda yalnız yazdırır.
run() {
  if is_dry; then
    printf '  [kuru]'
    printf ' %q' "$@"
    printf '\n'
  else
    "$@"
  fi
}

# Uzun çıktılı komutları (xcodebuild, notarytool) log dosyasına yazar;
# başarısız olursa son 40 satırı gösterip çıkar.
run_logged() {
  local name="$1"; shift
  if is_dry; then
    printf '  [kuru]'
    printf ' %q' "$@"
    printf '\n'
    return 0
  fi
  mkdir -p "$LOG_DIR"
  local logfile="$LOG_DIR/$name.log"
  if ! "$@" >"$logfile" 2>&1; then
    warn "'$name' başarısız. Son satırlar ($logfile):"
    tail -n 40 "$logfile" >&2
    exit 1
  fi
}

# project.yml'den bir build ayarını okur (MARKETING_VERSION, CURRENT_PROJECT_VERSION…).
project_setting() {
  sed -nE "s/^[[:space:]]*$1:[[:space:]]*\"?([^\"[:space:]]*)\"?[[:space:]]*$/\1/p" "$ROOT_DIR/project.yml" | head -1
}

# Zorunlu ortam değişkeni. Yoksa nasıl sağlanacağını anlatır; kuru koşuda uyarıp geçer.
require_env() {
  local name="$1" help="$2"
  if [[ -z "${!name:-}" ]]; then
    if is_dry; then
      warn "$name tanımlı değil (kuru koşu, devam ediliyor)."
      printf '   %s\n' "$help" >&2
    else
      die "$name tanımlı değil. $help"
    fi
  fi
}

# Bir dosya/klasör yoksa: kuru koşuda uyar, değilse çık.
require_path() {
  local path="$1" help="$2"
  if [[ ! -e "$path" ]]; then
    if is_dry; then
      warn "$path yok (kuru koşu, devam ediliyor). $help"
    else
      die "$path yok. $help"
    fi
  fi
}

# Keychain'de verilen imza kimliği var mı? Kuru koşuda yalnız uyarır.
require_signing_identity() {
  local identity="$1"
  if security find-identity -v -p codesigning 2>/dev/null | grep -q "$identity"; then
    return 0
  fi
  local help="'$identity' sertifikası keychain'de yok. Xcode > Settings > Accounts > (hesap) > Manage Certificates > + > Developer ID Application. Bkz. docs/RELEASE.md §1."
  if is_dry; then
    warn "$help"
  else
    die "$help"
  fi
}
