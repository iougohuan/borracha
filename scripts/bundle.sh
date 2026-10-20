#!/usr/bin/env bash
# Gera build/Borracha.app a partir do Swift Package.
# Uso: scripts/bundle.sh [debug|release]   (padrão: release)
set -euo pipefail

CONFIG="${1:-release}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/Borracha.app"
VERSION="0.1.0"

cd "$ROOT"
swift build -c "$CONFIG"
BIN="$(swift build -c "$CONFIG" --show-bin-path)/Borracha"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Borracha"
cp "$(dirname "$BIN")/borracha-mcp" "$APP/Contents/MacOS/borracha-mcp"
# Ícone do app (fontes e camadas para o Icon Composer em Resources/AppIcon)
cp "$ROOT/Resources/AppIcon/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
# Recursos dos módulos (BorderBeamKit: paletas e o shader compilado em default.metallib).
for bundle in "$(dirname "$BIN")"/*.bundle; do
  [ -e "$bundle" ] && cp -R "$bundle" "$APP/Contents/Resources/"
done

# Textos traduzidos: o catálogo (pt-BR é a chave, inglês é a tradução) vira .lproj dentro do app.
# O português não precisa de tabela (a chave já é o texto), mas a pasta pt-BR.lproj existe
# para o macOS entender que o app fala português.
L10N="$ROOT/Resources/Localizable.xcstrings"
if [ -f "$L10N" ]; then
  L10N_OUT="$(mktemp -d)"
  xcrun xcstringstool compile --output-directory "$L10N_OUT" "$L10N"
  for lproj in "$L10N_OUT"/*.lproj; do cp -R "$lproj" "$APP/Contents/Resources/"; done
  rm -rf "$L10N_OUT"
  mkdir -p "$APP/Contents/Resources/pt-BR.lproj"
  : > "$APP/Contents/Resources/pt-BR.lproj/Localizable.strings"
  # Descrições de permissão (aparecem nos pedidos do macOS) em cada idioma.
  mkdir -p "$APP/Contents/Resources/en.lproj"
  cat > "$APP/Contents/Resources/en.lproj/InfoPlist.strings" <<'STRINGS'
"NSDesktopFolderUsageDescription" = "Borracha organizes and cleans files on your Desktop.";
"NSDocumentsFolderUsageDescription" = "Borracha finds idle files in Documents.";
"NSDownloadsFolderUsageDescription" = "Borracha organizes old and duplicate downloads.";
STRINGS
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>app.borracha</string>
  <key>CFBundleName</key><string>Borracha</string>
  <key>CFBundleDisplayName</key><string>Borracha</string>
  <key>CFBundleExecutable</key><string>Borracha</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>CFBundleDevelopmentRegion</key><string>pt-BR</string>
  <key>CFBundleLocalizations</key><array><string>pt-BR</string><string>en</string></array>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <!-- App só de barra de menu: sem ícone no Dock -->
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSDesktopFolderUsageDescription</key><string>O Borracha organiza e limpa arquivos do seu Desktop.</string>
  <key>NSDocumentsFolderUsageDescription</key><string>O Borracha encontra arquivos parados em Documentos.</string>
  <key>NSDownloadsFolderUsageDescription</key><string>O Borracha organiza downloads antigos e duplicados.</string>
</dict>
</plist>
PLIST

# Assinatura com identidade fixa: o macOS amarra as permissões (Acesso Total ao Disco)
# à assinatura, então assinar sempre com o mesmo certificado mantém as permissões entre builds.
# Usa BORRACHA_SIGN_ID, senão o primeiro certificado "Apple Development" do Keychain,
# senão ad-hoc (aí as permissões são pedidas de novo a cada build).
# Para distribuir: Developer ID + notarização.
SIGN_ID="${BORRACHA_SIGN_ID:-$(security find-identity -v -p codesigning 2>/dev/null \
  | sed -n 's/.*"\(Apple Development[^"]*\)".*/\1/p' | head -1)}"
SIGN_ID="${SIGN_ID:--}"
# BORRACHA_RELEASE=1 liga o runtime reforçado e o carimbo de tempo, exigidos pela notarização da Apple.
SIGN_FLAGS=()
[ "${BORRACHA_RELEASE:-}" = "1" ] && SIGN_FLAGS=(--options runtime --timestamp)
codesign --force ${SIGN_FLAGS[@]+"${SIGN_FLAGS[@]}"} --sign "$SIGN_ID" "$APP/Contents/MacOS/borracha-mcp"
for bundle in "$APP/Contents/Resources/"*.bundle; do
  [ -e "$bundle" ] && codesign --force ${SIGN_FLAGS[@]+"${SIGN_FLAGS[@]}"} --sign "$SIGN_ID" "$bundle"
done
codesign --force ${SIGN_FLAGS[@]+"${SIGN_FLAGS[@]}"} --sign "$SIGN_ID" "$APP"
echo "Assinado com: $([ "$SIGN_ID" = "-" ] && echo "ad-hoc" || echo "$SIGN_ID")"

echo "Pronto: $APP"
