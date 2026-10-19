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

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.iougo.borracha</string>
  <key>CFBundleName</key><string>Borracha</string>
  <key>CFBundleDisplayName</key><string>Borracha</string>
  <key>CFBundleExecutable</key><string>Borracha</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>CFBundleDevelopmentRegion</key><string>pt-BR</string>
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

# Assinatura ad-hoc para rodar localmente. Para distribuir: Developer ID + notarização.
# Atenção: a cada assinatura ad-hoc nova o macOS pode pedir o Full Disk Access de novo.
codesign --force --sign - "$APP/Contents/MacOS/borracha-mcp"
codesign --force --sign - "$APP"

echo "Pronto: $APP"
