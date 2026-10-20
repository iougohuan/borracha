# Segurança · Security

**Português** · [English](#english)

O Borracha mexe em arquivos do usuário, então a segurança é parte do produto.

## Como reportar uma vulnerabilidade

Use o **relato privado de vulnerabilidades do GitHub** (aba *Security* › *Report a vulnerability* deste repositório). Não abra uma issue pública antes da correção. Você deve receber uma resposta em até 7 dias.

## O que consideramos vulnerabilidade

- Qualquer forma de o app **alterar, mover ou apagar arquivos fora da pasta pessoal** do usuário, ou dentro das pastas protegidas (`PathGuard`).
- Qualquer caminho em que uma **IA (ou texto de arquivo, nome de arquivo ou saída de ferramenta)** consiga executar uma ação **sem o usuário aplicar** o plano, ou incluir itens de risco "cuidado" num plano.
- O servidor MCP (`borracha-mcp`) fazer algo além de **ler** o resumo da varredura e o índice de busca.
- Vazamento de **conteúdo de arquivos** para a rede ou para uma IA na nuvem.
- Execução de comandos além da lista fixa (`git`, `xcrun`, `docker`) ou injeção de argumentos.
- Escape de `PathGuard` por link simbólico ou caminho (`..`, `/var` ↔ `/private/var`).

## Invariantes que os testes protegem

1. Só o `ActionExecutor` altera o disco; tudo passa pelo `PathGuard`, vai para o Lixo (não apaga de vez) e entra no diário com Desfazer.
2. O servidor MCP é somente leitura; `propor_plano` não executa nada.
3. O servidor recusa planos com ids inexistentes ou itens de risco "cuidado"; a interface repete a checagem.
4. O app não faz chamadas de rede além de `127.0.0.1` (IA local).
5. Documentos pessoais e financeiros não têm o texto indexado.

## Versões com correção

Enquanto o projeto estiver na série 0.x, só a versão mais recente recebe correções.

---

## English

Borracha touches users' files, so security is part of the product.

**Reporting:** use GitHub's **private vulnerability reporting** (*Security* tab › *Report a vulnerability*). Please don't open a public issue before a fix is out. You should get a reply within 7 days.

**In scope:** any way to modify/move/delete files outside the home folder or inside protected folders (`PathGuard`); any path where an AI (or file text, file name or tool output) can trigger an action without the user applying the plan, or put "care"-level items in a plan; the MCP server doing more than reading the scan summary and the search index; leaking file **contents** to the network or a cloud AI; running commands beyond the fixed allow-list (`git`, `xcrun`, `docker`) or argument injection; `PathGuard` escapes via symlinks or paths.

**Invariants covered by tests:** only `ActionExecutor` changes the disk (through `PathGuard`, to the Trash, journaled with Undo); the MCP server is read-only; plans with unknown ids or "care" items are refused by the server and again by the UI; no network calls except `127.0.0.1`; personal and financial documents are never text-indexed.

While the project is on 0.x, only the latest release receives fixes.
