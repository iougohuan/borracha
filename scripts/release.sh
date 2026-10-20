#!/usr/bin/env bash
# Gera o app assinado com Developer ID, notarizado e grampeado, e o empacota em
# build/Borracha-<versão>.dmg (arrastar para Aplicativos) e build/Borracha-<versão>.zip.
# Só a pessoa mantenedora roda isto (precisa de conta paga no Apple Developer Program).
#
# Uma vez só, guarde as credenciais da notarização no Keychain:
#   xcrun notarytool store-credentials borracha-notary --apple-id SEU_ID --team-id SEU_TEAM
# Depois:
#   BORRACHA_SIGN_ID="Developer ID Application: Seu Nome (TEAMID)" scripts/release.sh
# Para conferir os passos sem Apple (assinatura ad-hoc, sem notarizar):
#   BORRACHA_DRY_RUN=1 BORRACHA_SIGN_ID=- scripts/release.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROFILE="${BORRACHA_NOTARY_PROFILE:-borracha-notary}"
DRY="${BORRACHA_DRY_RUN:-}"
: "${BORRACHA_SIGN_ID:?Defina BORRACHA_SIGN_ID com o certificado \"Developer ID Application: …\"}"
if [ "$DRY" != "1" ]; then
  case "$BORRACHA_SIGN_ID" in
    "Developer ID Application"*) ;;
    *) echo "BORRACHA_SIGN_ID precisa ser um certificado \"Developer ID Application\" (para distribuir fora da App Store)." >&2; exit 1 ;;
  esac
fi

VERSION="$(sed -n 's/^VERSION="\(.*\)"/\1/p' "$ROOT/scripts/bundle.sh" | head -1)"
APP="$ROOT/build/Borracha.app"
ZIP="$ROOT/build/Borracha-$VERSION.zip"
DMG="$ROOT/build/Borracha-$VERSION.dmg"
SIGN_FLAGS=()
[ "$BORRACHA_SIGN_ID" != "-" ] && SIGN_FLAGS=(--timestamp)

make_zip() { rm -f "$ZIP"; ditto -c -k --keepParent "$APP" "$ZIP"; }

echo "1/7 Testes"
(cd "$ROOT" && swift test)

echo "2/7 App assinado com runtime reforçado"
BORRACHA_RELEASE=1 "$ROOT/scripts/bundle.sh" release
codesign --verify --deep --strict --verbose=2 "$APP"
make_zip

if [ "$DRY" != "1" ]; then
  echo "3/7 Notarização do app (pode levar alguns minutos)"
  xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait
  echo "4/7 Grampear o ticket no app e refazer o zip"
  xcrun stapler staple "$APP"
  xcrun stapler validate "$APP"
  make_zip
else
  echo "3-4/7 (dry run) sem notarização do app"
fi

echo "5/7 Imagem de disco (.dmg) com atalho para Aplicativos"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/Borracha.app"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "Borracha" -srcfolder "$STAGE" -ov -format UDZO -fs HFS+ "$DMG" >/dev/null
codesign --force ${SIGN_FLAGS[@]+"${SIGN_FLAGS[@]}"} --sign "$BORRACHA_SIGN_ID" "$DMG"
hdiutil verify "$DMG" >/dev/null

if [ "$DRY" = "1" ]; then
  echo "Dry run: parou antes de enviar para a Apple."
else
  echo "6/7 Notarização do .dmg"
  xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
  echo "7/7 Grampear o .dmg e conferir o Gatekeeper"
  xcrun stapler staple "$DMG"
  xcrun stapler validate "$DMG"
  spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
  spctl --assess --type execute --verbose=2 "$APP"
fi
(cd "$ROOT/build" && shasum -a 256 "Borracha-$VERSION.dmg" "Borracha-$VERSION.zip" | tee "Borracha-$VERSION.sha256")
echo "Pronto: $DMG e $ZIP"
