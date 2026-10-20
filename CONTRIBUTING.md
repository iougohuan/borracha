# Como contribuir · Contributing

**Português** · [English](#english)

Obrigado por querer ajudar. O Borracha é um app de Mac em SwiftUI, local-first e sem telemetria. Issues e PRs em português ou inglês são bem-vindos.

## Rodar e testar

Precisa de macOS 14+ e Xcode com Swift 6.

```bash
swift build
swift test                      # testes automáticos (não tocam nos seus arquivos)
scripts/bundle.sh               # gera build/Borracha.app (assinatura ad-hoc se você não tiver certificado)
BORRACHA_SIGN_ID="Apple Development: Seu Nome (ID)" scripts/install.sh   # instala em /Applications mantendo as permissões
```

Testes que usam dados reais (só leitura) ou IAs de verdade ficam desligados por padrão e são ligados por variável: `BORRACHA_REAL_SCAN`, `BORRACHA_REAL_CLAUDE`, `BORRACHA_REAL_OLLAMA`, `BORRACHA_REAL_APPLE` (veja o README). Para capturar telas sem tocar na sua memória: `BORRACHA_MEMORY_DB=/tmp/x.sqlite BORRACHA_INDEX_DB=/tmp/y.sqlite Borracha --snapshots <pasta>`.

## Regras que não mudam

Estas regras protegem os arquivos de quem usa o app. PRs que as quebram não são aceitos.

1. **Só o `ActionExecutor` altera o disco**, sempre depois do `PathGuard`, indo para o Lixo (nunca apagar de vez) e registrando no diário com Desfazer.
2. **A IA nunca executa nada.** Ela propõe um plano; quem aplica é a pessoa. O servidor MCP é somente leitura.
3. **Nada sai do Mac.** Sem telemetria, sem chamadas de rede (só `127.0.0.1` para a IA local) e sem dependências de rede. `PrivacyTests` confere isso.
4. **A memória guarda metadados, nunca o conteúdo dos arquivos.** O índice de busca guarda o começo do texto, e nunca de documentos pessoais ou financeiros.
5. **Funciona sem IA.** Todo recurso novo precisa degradar com elegância quando não há IA.
6. **Ação irreversível avisa.** Comandos de ferramentas e processos encerrados não têm desfazer: a interface precisa dizer isso.

## Como fazer uma boa contribuição

- Abra uma issue antes de mudanças grandes, para alinhar a ideia.
- Cada ferramenta nova do Assistente entra no `MCPServer`, na lista `tools`, nos três provedores (Claude, IA local, Apple Intelligence) e ganha teste.
- Texto da interface: use literais do SwiftUI (`Text("…")`) ou `String(localized:)` e adicione a tradução em `Resources/Localizable.xcstrings` (pt-BR é o idioma base, inglês é o segundo).
- Siga o estilo do código ao redor (nomes em inglês, comentários em português, Swift 6 sem avisos de concorrência).
- Inclua testes. Funções puras (parser, regras, sugestões) são fáceis de testar; veja `Tests/BorrachaCoreTests`.
- Mensagens de commit curtas e no imperativo ("Corrige…", "Adiciona…").

## Antes de abrir o PR

- [ ] `swift test` passa
- [ ] Nenhum dado pessoal, caminho seu ou chave nos arquivos
- [ ] Se mexeu em texto da interface: pt-BR e inglês
- [ ] Se mexeu no que a IA vê ou no que é gravado: `PRIVACY.md` atualizado

## Licença

Ao contribuir, você concorda que seu código segue a licença [Apache-2.0](LICENSE) do projeto.

---

## English

Thanks for helping. Borracha is a local-first, telemetry-free SwiftUI Mac app. Issues and PRs in Portuguese or English are welcome.

**Build & test** (macOS 14+, Swift 6): `swift build`, `swift test` (never touches your files), `scripts/bundle.sh` (ad-hoc signed app in `build/`), `scripts/install.sh` (installs to `/Applications`, use `BORRACHA_SIGN_ID` to keep permissions between builds). Live tests are opt-in via `BORRACHA_REAL_SCAN`, `BORRACHA_REAL_CLAUDE`, `BORRACHA_REAL_OLLAMA`, `BORRACHA_REAL_APPLE`.

**Rules that don't change:** (1) only `ActionExecutor` changes the disk, after `PathGuard`, to the Trash, journaled with Undo; (2) the AI never executes anything, it proposes and the person applies, and the MCP server is read-only; (3) nothing leaves the Mac (no telemetry, no network except `127.0.0.1`, enforced by `PrivacyTests`); (4) memory stores metadata, never file contents, and the search index never stores text of personal/financial documents; (5) every feature must work without AI; (6) irreversible actions must say so.

**Good contributions:** open an issue first for big changes; new Assistant tools go in `MCPServer`, in all three providers, with tests; UI text goes through SwiftUI literals or `String(localized:)` plus `Resources/Localizable.xcstrings` (pt-BR base, English second); match the surrounding style; add tests.

**PR checklist:** `swift test` passes; no personal data; UI text in both languages; `PRIVACY.md` updated if you changed what the AI sees or what is stored. Contributions are under the project's [Apache-2.0](LICENSE) license.
