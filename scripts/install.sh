#!/usr/bin/env bash
# Gera o app e instala em /Applications/Borracha.app, substituindo a versão anterior.
# Mesmo caminho e mesma assinatura a cada instalação = as permissões continuam valendo.
# Uso: scripts/install.sh [debug|release]   (padrão: release)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="/Applications/Borracha.app"

"$ROOT/scripts/bundle.sh" "${1:-release}"

# Fecha qualquer Borracha aberto (instalado ou rodando da pasta build).
pkill -x Borracha 2>/dev/null || true
sleep 1

rm -rf "$DEST"
ditto "$ROOT/build/Borracha.app" "$DEST"
echo "Instalado em $DEST"
open "$DEST"
