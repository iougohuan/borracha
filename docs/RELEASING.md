# Como lançar uma versão

Só a pessoa mantenedora lança. O binário distribuído é assinado com **Developer ID** e **notarizado** pela Apple; quem prefere pode compilar do código-fonte (`scripts/bundle.sh`).

## Passo a passo

1. Atualize `VERSION` em `scripts/bundle.sh` e o `CHANGELOG.md`.
2. `swift test` verde e `PRIVACY.md` em dia com o que mudou.
3. Uma vez: `xcrun notarytool store-credentials borracha-notary --apple-id <id> --team-id <team>`.
4. `BORRACHA_SIGN_ID="Developer ID Application: Nome (TEAMID)" scripts/release.sh` (para conferir sem a Apple: `BORRACHA_DRY_RUN=1 BORRACHA_SIGN_ID=- scripts/release.sh`, que gera um `.dmg` e um `.zip` com assinatura ad-hoc).
5. Crie a tag `vX.Y.Z` e publique `build/Borracha-X.Y.Z.dmg`, o `.zip` e o `.sha256` em *GitHub Releases*, com o trecho do changelog. O `.dmg` é o instalador: abre uma janela para arrastar o app para Aplicativos.
6. Depois, um cask no Homebrew apontando para o zip e o sha256.

## Reprodutibilidade

O build depende só do Swift Package (sem dependências externas além do BorderBeamKit, que está dentro do repositório). Qualquer pessoa gera o app com `scripts/bundle.sh`; sem certificado, ele é assinado ad-hoc (`BORRACHA_SIGN_ID=-`) e o macOS pede o Acesso Total ao Disco de novo a cada build.

## Estado

O `.dmg` e o `.zip` foram gerados e verificados em *dry run* (assinatura ad-hoc). Os passos de **notarização e grampeamento nunca foram executados** (exigem conta paga e certificado Developer ID): revise e rode uma vez antes da primeira versão pública.
