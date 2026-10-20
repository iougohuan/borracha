# Borracha

**Português** · [English](README.en.md)

Limpador e organizador inteligente para macOS. Ele analisa o conteúdo dos seus arquivos, organiza prints e downloads, encontra arquivos em linguagem natural e controla o espaço e a memória que ferramentas de dev e IA consomem (worktrees, Docker, Xcode, simuladores). O raciocínio vem da IA que você já assina.

## Rodar

```bash
scripts/install.sh
```

Gera o app, assina com o seu certificado Apple Development e instala em `/Applications/Borracha.app`. Como o caminho e a assinatura não mudam, o Acesso Total ao Disco concedido uma vez continua valendo depois de cada atualização. (`scripts/bundle.sh` só gera em `build/`, sem instalar.)

O ícone de borracha aparece na barra de menu, e **⌥⌘B** abre a command bar de qualquer lugar (Tab pergunta ao Assistente). O Assistente usa o Claude Code instalado e logado neste Mac (`claude`, depois `/login`). Para ver todos os arquivos, ative **Acesso Total ao Disco** para o Borracha em Ajustes do Sistema › Privacidade e Segurança.

```bash
swift test
BORRACHA_REAL_SCAN=1 swift test --filter RealScan     # modo dev nos seus dados reais, só leitura
BORRACHA_REAL_CLAUDE=1 swift test --filter RealClaude # conversa real com o Claude Code (usa a assinatura)
BORRACHA_MEMORY_DB=/tmp/teste.sqlite scripts/install.sh # usa um banco de memória à parte (testes e capturas)
```

Desenvolvimento: `--open <seção>` abre a janela ao iniciar, e `--snapshots <pasta>` varre, salva um PNG de cada seção e da command bar e sai.

## Estrutura

| Caminho | O que faz |
|---|---|
| `Sources/BorrachaCore/PathGuard.swift` | Trava de segurança: só dentro da home e nunca em pastas protegidas |
| `Sources/BorrachaCore/FullDiskAccess.swift` | Detecta o Full Disk Access e abre os Ajustes |
| `Sources/BorrachaCore/Scanner.swift` | Varre Desktop, Downloads e Documentos, com metadados do Spotlight (último uso, print) |
| `Sources/BorrachaCore/ActionJournal.swift` | Diário persistente em `~/Library/Application Support/Borracha/journal.json` |
| `Sources/BorrachaCore/ActionExecutor.swift` | Único ponto que altera o disco (mover, mandar para o Lixo, desfazer) |
| `Sources/BorrachaCore/TimeArchive.swift` | Pasta de tempo `~/Arquivo/AAAA/MM Mês/` |
| `Sources/BorrachaCore/Dev/` | Modo dev: worktrees, node_modules/builds, Xcode, simuladores, Docker, caches e processos |
| `Sources/BorrachaCore/System/` | Dados do Mac: disco (com purgável), memória (swap e pressão), CPU, bateria, iCloud Drive e apps mais pesados |
| `Sources/BorrachaCore/Memory/` | Memória local: banco SQLite, observador de pastas e do Lixo (FSEvents), regras aprendidas |
| `Sources/BorrachaCore/AI/` | IA local: detecção (Ollama, LM Studio, Apple Intelligence), sessão com ferramentas dentro do app, escolha do provedor e nível de privacidade |
| `Sources/BorrachaCore/Assistant/` | Assistente: snapshot que a IA lê, servidor MCP e o provedor Claude Code |
| `Sources/borracha-mcp/` | Executável do servidor MCP (só leitura), iniciado pelo Claude Code |
| `Sources/BorrachaCore/Content/` | Duplicatas por conteúdo, instaladores de apps já instalados, leitura de PDF/texto/imagem e classificação por tema |
| `Sources/BorrachaCore/Search/` | Localizador: interpretação da pergunta, índice SQLite com FTS5, vetores de sentido (NaturalLanguage) e indexador |
| `Sources/Borracha/` | App SwiftUI: menu bar e janela (Visão geral, Buscar, Sugestões, Mac, Assistente, Arquivos, Prints, Dev, Espaço, Memória, Histórico) |
| `Resources/Localizable.xcstrings` | Traduções: o texto em português é a chave, o inglês é a tradução |

## Privacidade em uma frase

Tudo roda no seu Mac: sem conta, sem telemetria, sem chamadas de rede (só `127.0.0.1` para a IA local), e a IA nunca executa nada, ela propõe e você aplica. Detalhes em [PRIVACY.md](PRIVACY.md).

## Contribuir

[CONTRIBUTING.md](CONTRIBUTING.md) · [SECURITY.md](SECURITY.md) · [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) · [CHANGELOG.md](CHANGELOG.md) · [como lançar uma versão](docs/RELEASING.md)

## Docs

- Plano (local-first, memória offline, open source): [docs/PLANO.md](docs/PLANO.md)
- Visão e roadmap: [docs/VISION.md](docs/VISION.md)

## Licença

[Apache-2.0](LICENSE). Código de terceiros e suas licenças: [docs/THIRD-PARTY.md](docs/THIRD-PARTY.md).
