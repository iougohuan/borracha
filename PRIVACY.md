# Privacidade · Privacy

**Português** · [English](#english)

O Borracha trabalha **só no seu Mac**. Não tem conta, não tem servidor, não tem telemetria, não tem análise de uso e não se atualiza sozinho. O código inteiro está neste repositório para quem quiser conferir.

## O que o app lê

| O quê | Para quê |
|---|---|
| Nome, tamanho, datas e tipo dos arquivos em **Desktop, Downloads e Documentos** | Varredura, arquivos parados, duplicatas, organização |
| **Início do texto** de PDFs, textos simples e prints (OCR do próprio macOS) | Busca por conteúdo e classificação por tema. Só roda se o índice estiver ligado |
| Pastas de projetos, worktrees do git, caches do Xcode, Docker, processos | Modo dev |
| Uso de disco, memória, CPU, bateria e iCloud Drive | Tela Mac |
| Qual app está em primeiro plano e por quanto tempo | Memória: "o que você mais usa" |

Por que pede **Acesso Total ao Disco**: sem ele o macOS esconde partes de Documentos, Desktop e Downloads. O app não usa essa permissão para ler outras pastas, e o `PathGuard` recusa qualquer ação fora da sua pasta pessoal.

## O que o app grava (tudo em `~/Library/Application Support/Borracha/`)

| Arquivo | Conteúdo |
|---|---|
| `memory.sqlite` | Hábitos aprendidos: extensão, pasta, site de origem e faixa de tamanho de arquivos movidos ou apagados; regras ("arquivos .pdf costumam ir para…"); regras automáticas; uso diário de apps. **Nunca o conteúdo dos arquivos.** Os eventos expiram em 90 dias |
| `index.sqlite` | Índice da busca: nome, pasta, tema, **começo do texto** de PDFs, textos e prints, e vetores de sentido. Documentos pessoais e financeiros (RG, passaporte, extratos, contratos, impostos) entram **só pelo nome e tema**, nunca pelo texto. Apague e desligue na tela Buscar |
| `journal.json` | Histórico do que o Borracha fez, para o Desfazer |
| `ocr-cache.json` | Texto lido dos prints (evita ler de novo) |
| `assistant-state.json` | O resumo da última varredura que o Assistente consulta (nomes, caminhos, tamanhos, datas) |
| `backups/` | Cópia dos arquivos que o git ignora (ex.: `.env`) de um worktree removido, para o Desfazer |

Você controla tudo na tela **Memória**: ver, desligar por fonte, pausar, exportar (JSON), apagar uma regra ou **esquecer tudo**. Para apagar tudo à mão, feche o app e remova a pasta acima.

## O que sai do Mac

O app em si **não faz nenhuma chamada para a internet**. O único tráfego dele é para o seu próprio computador (`127.0.0.1`): Ollama (porta 11434) e LM Studio (porta 1234), para a IA local.

O Assistente funciona em três níveis, e **você escolhe**:

1. **Sem IA** — tudo funciona (varredura, memória, busca por palavras e sentido, sugestões).
2. **IA local** (Apple Intelligence, Ollama, LM Studio) — roda no seu Mac. Nada sai.
3. **IA na nuvem** — usa o `claude` (Claude Code) que *você* instalou e logou. O Borracha não guarda sua chave nem faz a chamada: ele só deixa um servidor MCP de **somente leitura** (`borracha-mcp`) à disposição do CLI. O que o modelo na nuvem pode ver quando responde:
   - nomes, caminhos, tamanhos e datas de itens da varredura (dev, arquivos parados, duplicatas, instaladores);
   - os nomes e temas sugeridos para prints (derivados do texto da imagem);
   - as frases dos hábitos aprendidos (ex.: "você costuma limpar na sexta");
   - o estado do Mac (disco, memória…) e o histórico de ações;
   - o resultado da busca (`buscar_arquivos`): **só nome, pasta, tipo e data**, nunca o texto dos arquivos.

   O conteúdo dos arquivos nunca entra nessas respostas. Os termos do provedor (Anthropic) valem para o que o CLI enviar.

A IA nunca apaga nada: ela propõe um plano e **você aplica**. Tudo vai para o Lixo e dá para desfazer.

---

## English

Borracha works **only on your Mac**. No account, no server, no telemetry, no analytics, no auto-update. The whole code is in this repository.

**What it reads:** file names, sizes, dates and types in Desktop, Downloads and Documents; the **beginning of the text** of PDFs, plain text files and screenshots (macOS on-device OCR) when the search index is on; dev folders, git worktrees, Xcode/Docker caches and processes; disk, memory, CPU, battery and iCloud Drive usage; which app is frontmost and for how long. Full Disk Access is requested only because macOS hides parts of those folders; the `PathGuard` refuses any action outside your home folder.

**What it stores** (`~/Library/Application Support/Borracha/`): `memory.sqlite` (learned habits and rules, never file contents; raw events expire after 90 days), `index.sqlite` (search index: names, folders, topics, the start of text, sense vectors; personal and financial documents are indexed by **name and topic only**), `journal.json` (undo history), `ocr-cache.json`, `assistant-state.json` (the scan summary the Assistant reads), and `backups/` (git-ignored files from removed worktrees, for Undo). The **Memory** screen lets you view, pause, export, delete rules or **forget everything**; the **Search** screen lets you erase and disable the index.

**What leaves the Mac:** the app makes **no internet calls**; it only talks to `127.0.0.1` (Ollama, LM Studio). With the cloud tier, the `claude` CLI you installed and signed into can read, through a read-only MCP server, names, paths, sizes and dates of scan items, suggested names for screenshots (derived from their text), learned habit sentences, Mac stats, action history and search results (name, folder, type, date only). **File contents are never sent.** The AI never deletes anything: it proposes a plan and you apply it; everything goes to the Trash and can be undone.
