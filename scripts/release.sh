#!/usr/bin/env bash
# Gera o app assinado com Developer ID, notarizado e grampeado, e o empacota em build/Borracha-<versão>.zip.
# Só a pessoa mantenedora roda isto (precisa de conta paga no Apple Developer Program).
#
# Uma vez só, guarde as credenciais da notarização no Keychain:
#   xcrun notarytool store-credentials borracha-notary --apple-id SEU_ID --team-id SEU_TEAM
# Depois:
#   BORRACHA_SIGN_ID="Developer ID Application: Seu Nome (TEAMID)" scripts/release.sh
# Para só conferir os passos sem notarizar: BORRACHA_DRY_RUN=1 ...
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROFILE="${BORRACHA_NOTARY_PROFILE:-borracha-notary}"
: "${BORRACHA_SIGN_ID:?Defina BORRACHA_SIGN_ID com o certificado \"Developer ID Application: …\"}"
case "$BORRACHA_SIGN_ID" in
  "Developer ID Application"*) ;;
  *) echo "BORRACHA_SIGN_ID precisa ser um certificado \"Developer ID Application\" (para distribuir fora da App Store)." >&2; exit 1 ;;
esac

VERSION="$(sed -n 's/^VERSION="\(.*\)"/\1/p' "$ROOT/scripts/bundle.sh" | head -1)"
APP="$ROOT/build/Borracha.app"
ZIP="$ROOT/build/Borracha-$VERSION.zip"

echo "1/5 Testes"
(cd "$ROOT" && swift test)

echo "2/5 App assinado com runtime reforçado"
BORRACHA_RELEASE=1 "$ROOT/scripts/bundle.sh" release
codesign --verify --deep --strict --verbose=2 "$APP"

echo "3/5 Pacote para enviar"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

if [ "${BORRACHA_DRY_RUN:-}" = "1" ]; then
  echo "Dry run: parou antes de enviar para a Apple. Pacote em $ZIP"
  exit 0
fi

echo "4/5 Notarização (pode levar alguns minutos)"
xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait

echo "5/5 Grampear o ticket e refazer o pacote"
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
spctl --assess --type execute --verbose=2 "$APP"
(cd "$ROOT/build" && shasum -a 256 "Borracha-$VERSION.zip" | tee "Borracha-$VERSION.zip.sha256")
echo "Pronto: $ZIP"
