# Borracha

Limpador e organizador inteligente para macOS. Ele analisa o conteúdo dos seus arquivos, organiza prints e downloads, encontra arquivos em linguagem natural e controla o espaço e a memória que ferramentas de dev e IA consomem (worktrees, Docker, Xcode, simuladores). O raciocínio vem da IA que você já assina.

## Rodar

```bash
scripts/bundle.sh && open build/Borracha.app
```

O ícone de borracha aparece na barra de menu. Para ver todos os arquivos, ative **Acesso Total ao Disco** para o Borracha em Ajustes do Sistema › Privacidade e Segurança.

```bash
swift test
```

## Estrutura (fase 0)

| Caminho | O que faz |
|---|---|
| `Sources/BorrachaCore/PathGuard.swift` | Trava de segurança: só dentro da home e nunca em pastas protegidas |
| `Sources/BorrachaCore/FullDiskAccess.swift` | Detecta o Full Disk Access e abre os Ajustes |
| `Sources/BorrachaCore/Scanner.swift` | Varre Desktop, Downloads e Documentos, com metadados do Spotlight (último uso, print) |
| `Sources/BorrachaCore/ActionJournal.swift` | Diário persistente em `~/Library/Application Support/Borracha/journal.json` |
| `Sources/BorrachaCore/ActionExecutor.swift` | Único ponto que altera o disco (mover, mandar para o Lixo, desfazer) |
| `Sources/BorrachaCore/TimeArchive.swift` | Pasta de tempo `~/Arquivo/AAAA/MM Mês/` |
| `Sources/Borracha/` | App SwiftUI: menu bar, janela (Visão geral, Arquivos parados, Diário) |

## Docs

- Visão e roadmap: [docs/VISION.md](docs/VISION.md)
- Pesquisa de mercado: [docs/research/MacPrune-engenharia-reversa.md](docs/research/MacPrune-engenharia-reversa.md)
