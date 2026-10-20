# Como lançar uma versão

Só a pessoa mantenedora lança. O binário distribuído é assinado com **Developer ID** e **notarizado** pela Apple; quem prefere pode compilar do código-fonte (`scripts/bundle.sh`).

## Passo a passo

1. Atualize `VERSION` em `scripts/bundle.sh` e o `CHANGELOG.md`.
2. `swift test` verde e `PRIVACY.md` em dia com o que mudou.
3. Uma vez: `xcrun notarytool store-credentials borracha-notary --apple-id <id> --team-id <team>`.
4. `BORRACHA_SIGN_ID="Developer ID Application: Nome (TEAMID)" scripts/release.sh` (use `BORRACHA_DRY_RUN=1` para conferir sem enviar).
5. Crie a tag `vX.Y.Z` e publique `build/Borracha-X.Y.Z.zip` e o `.sha256` em *GitHub Releases*, com o trecho do changelog.
6. Depois, um cask no Homebrew apontando para o zip e o sha256.

## Reprodutibilidade

O build depende só do Swift Package (sem dependências externas além do BorderBeamKit, que está dentro do repositório). Qualquer pessoa gera o app com `scripts/bundle.sh`; sem certificado, ele é assinado ad-hoc (`BORRACHA_SIGN_ID=-`) e o macOS pede o Acesso Total ao Disco de novo a cada build.

## Estado

`scripts/release.sh` foi escrito mas **não foi executado** (exige conta paga e certificado Developer ID). Revise antes da primeira versão pública.
