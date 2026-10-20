# Auditoria para abrir o código

Feita em 19/10/2026, só leitura, sobre o `main` (26 commits, 84 arquivos). O repositório no GitHub (`iougohuan/borracha`) está **privado**: nada foi exposto.

## Resultado em uma frase

O código está limpo. Para abrir, não falta nenhuma decisão (identificador trocado, e-mail mantido) e criar os arquivos de comunidade.

## O que foi verificado

| Verificação | Resultado |
|---|---|
| Segredos (chaves de API, tokens, chaves privadas) no código e no histórico | **nenhum** |
| Nomes dos seus projetos (Escala Church, Bibly, Collective…) no código atual e no histórico | **nenhum** |
| Caminhos e e-mail pessoais no código atual | nenhum (o identificador agora é o neutro `app.borracha`) |
| Dependências | uma, o **BorderBeamKit** (MIT, dentro do repositório, listado em `docs/THIRD-PARTY.md`); o resto é framework do macOS |
| Rede | **o app não faz nenhuma chamada para a internet** (sem telemetria, sem análise de uso, sem atualização automática). O único tráfego do próprio app é para o **seu Mac** (`127.0.0.1`: Ollama na porta 11434 e LM Studio na 1234, só para a IA local). A internet só aparece nos CLIs que a pessoa instalou (`claude`, `codex`) |
| Processos externos | só `git`, `xcrun`, `docker` (lista fixa no executor), `mdfind`, `ps`, `lsof` e os CLIs de IA |
| Arquivos grandes ou binários | só o ícone do app (`Resources/AppIcon`, até 600 KB); nada de dados |
| Licença | `LICENSE` Apache-2.0 e `NOTICE` presentes |

## O que precisa de decisão antes de abrir

1. ~~Identificador do app~~ **Resolvido:** agora é `app.borracha`.
2. **E-mail nos commits.** Decisão: manter o e-mail atual. Os commits têm `iougohuan@gmail.com` como autor. Para esconder, é preciso reescrever o histórico com um e-mail `noreply`.

A decisão 2 fica resolvida se o projeto público começar de um **histórico novo** (um commit inicial limpo), em vez de abrir o histórico atual.

## Feito na fase 6

`CONTRIBUTING.md`, `SECURITY.md`, `CODE_OF_CONDUCT.md`, `PRIVACY.md`, `CHANGELOG.md`, CI, modelos de issue e PR, `scripts/release.sh` (não executado), teste que impede chamadas de rede e interface em pt-BR e inglês.

## O que ainda falta (versão antiga da lista)

- `CONTRIBUTING.md`, `SECURITY.md`, `CODE_OF_CONDUCT.md` e `PRIVACY.md` (o que o app lê e grava, e por que pede Acesso Total ao Disco).
- Textos da interface em String Catalog (hoje fixos em português); inglês como segundo idioma.
- Releases assinados com Developer ID e notarizados, pela pessoa mantenedora.

## Já corrigido nesta auditoria

- `.gitignore` agora ignora `.claude/` (hoje só uma exclusão local do seu repositório cobre isso, e outra pessoa que clonasse acabaria versionando as pastas de trabalho do Claude Code).
