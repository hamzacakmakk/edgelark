#!/usr/bin/env bash
# Yerel geliştirme için kararlı bir kendinden imzalı sertifikayla imzalar.
# Amaç: her derlemeden sonra Accessibility izninin sıfırlanmasını ve
# keychain sorularını önlemek.
set -euo pipefail

APP_PATH="${1:-build/Build/Products/Debug/Edgelark.app}"
CERT_NAME="Edgelark Local Dev"

if ! security find-certificate -c "$CERT_NAME" >/dev/null 2>&1; then
  echo "→ '$CERT_NAME' sertifikası yok."
  echo "  Keychain Access > Certificate Assistant > Create a Certificate…"
  echo "  Ad: $CERT_NAME | Type: Code Signing | Self Signed Root"
  exit 1
fi

codesign --force --deep --sign "$CERT_NAME" \
  --options runtime \
  --entitlements Sources/App/Edgelark.entitlements \
  "$APP_PATH" 2>/dev/null || \
codesign --force --deep --sign "$CERT_NAME" "$APP_PATH"

echo "→ imzalandı: $APP_PATH"
codesign -dv "$APP_PATH" 2>&1 | grep -E "Authority|Identifier" || true
