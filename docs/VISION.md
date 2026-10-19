# Borracha: visão do produto

> Um limpador de Mac que entende o que seus arquivos são, e não só quanto ocupam.
> O raciocínio vem da IA que você já assina (Claude, ChatGPT, Grok).

Rascunho 0.1, de 19/10/2026. Referência de mercado: a engenharia reversa do MacPrune 2.2.0 (`MacPrune-engenharia-reversa.md`).

---

## 1. O problema

Limpadores como o MacPrune e o CleanMyMac decidem por **regra de caminho**: "cache é lixo", "arquivo com mais de 90 dias em Downloads é velho". Eles não sabem:

- se aquele PDF de 2023 é um contrato importante ou um boleto já pago;
- quais dos 400 prints no Desktop ainda importam e do que eles são;
- qual worktree, imagem Docker ou simulador ainda está ligado a um projeto ativo.

O resultado é limpeza tímida (pouco espaço liberado) ou arriscada (apaga o que não devia). Além disso, nada é organizado: a bagunça volta na semana seguinte.

## 2. A proposta

**Borracha** é um app de Mac em quatro camadas:

1. **Coleta local**: varre o disco, lê metadados do Spotlight, faz OCR de prints e mede uso real (último acesso, vínculo com projetos).
2. **Raciocínio com a sua IA**: a assinatura que você escolher classifica relevância, explica e sugere ações.
3. **Ações seguras**: mover, arquivar, agrupar ou mandar para o Lixo, sempre com prévia e desfazer.
4. **Rotina**: organiza continuamente, não só quando você lembra de "limpar".

## 3. Pilares (a sua ideia, estruturada)

### 3.1 Arquivos antigos com análise de conteúdo
- Detecta arquivos parados (último acesso, última abertura, data de criação) e lê o **conteúdo** (texto, OCR, metadados) para julgar relevância: "boleto pago", "instalador já instalado", "cópia de um arquivo que existe no Drive".
- Sugere uma ação por grupo: **apagar**, **mover para o Arquivo**, **manter**. Cada sugestão vem com o motivo em uma frase.
- **Organização por tempo** automática: `Arquivo/2026/2026-10 Outubro/…`, opcionalmente com subpasta por tipo ou tema.

### 3.2 Prints e downloads
- OCR e descrição de cada print **localmente** (Apple Vision), agrupados por tema ou app ("prints do Figma do projeto X", "comprovantes", "erros de terminal").
- Renomeia de `Captura de Tela 2026-10-19 às 10.31.22.png` para `2026-10-19 Figma - Checkout Pay-in-4.png`.
- Mantém o Desktop e o Downloads limpos com regras: depois de N dias, os arquivos vão para a pasta de tempo; os importantes recebem tag.

### 3.3 Localizador inteligente
- Busca em linguagem natural: "aquele print do erro do Supabase de semana passada", "o contrato que a Jane mandou".
- Combina índice local (Spotlight + OCR + embeddings) com a IA para reordenar os resultados e explicar por que cada um apareceu.
- Integração com o Mac: atalho global, tags do Finder, Quick Look e App Intents/Shortcuts.

### 3.4 Modo dev / IA
Espaço e memória consumidos por quem trabalha com Claude Code, Cursor, Codex, Xcode e Docker:

| Fonte | O que detectar | Ação sugerida |
|---|---|---|
| Git worktrees (`.claude/worktrees`, `git worktree list`) | branch já mergeada ou sem commit há X dias | remover worktree + branch local |
| `node_modules`, `.venv`, `target/`, `build/` | projeto não aberto há X dias | apagar (é recriável) |
| Docker | imagens órfãs, volumes sem container, VM inflada | `docker system prune` guiado |
| Xcode | DerivedData de projetos removidos, DeviceSupport antigos, Archives | apagar |
| Simuladores | runtimes não usados, devices indisponíveis | `xcrun simctl delete unavailable` |
| Apps de IA | caches de Claude, Cursor, ChatGPT; modelos Ollama/LM Studio não usados | limpar cache, remover modelo |
| Memória | servidores MCP, `llama-server`, dev servers esquecidos, Simulator aberto | encerrar com um clique |

Regra de ouro: **nunca** tocar em histórico ou sessões do Claude Code e do Codex sem confirmação explícita. O MacPrune trata esses dados como "lixo", e isso é um risco.

### 3.5 O que o Borracha aprenderia (memória local)

O Borracha aprende com o que você faz, **só no seu Mac, só com metadados** (nunca o conteúdo dos arquivos), para ficar mais proativo. Detalhes e armazenamento em [PLANO.md](PLANO.md#3-memória-offline).

| Sinal | Como é observado | O que se aprende |
|---|---|---|
| **Onde você salva** | Mudanças em Downloads, Desktop e Documentos (FSEvents) e a origem do download (`kMDItemWhereFroms`) | "PDFs do banco X vão para `Documentos/Financeiro`" |
| **O que você apaga** | O que entra no Lixo, mais o que você aceita, desmarca, desfaz ou marca como "nunca sugerir" | "Instaladores .dmg você apaga em poucos dias" |
| **O que você usa** | Último uso e contagem de uso do Spotlight, apps em primeiro plano, projetos abertos | "Downloads de mais de 30 dias você ignora" |
| **Seus hábitos** | Quando você limpa e quando os prints se acumulam | "Você costuma limpar na sexta" |

As regras aprendidas são frases legíveis, que você vê, edita, exporta e apaga na tela **Memória**. O aprendizado é opt-in por fonte e pode ser pausado.

## 4. IA: a sua, em três níveis

> **Atualizado em 19/10/2026.** O Borracha funciona **sem IA** e usa a IA que a própria pessoa tem: modelo local no Mac (Apple Intelligence, Ollama, LM Studio) ou assinatura na nuvem. Os níveis, o que cada um enxerga e as regras de privacidade estão em [PLANO.md](PLANO.md#2-camada-de-ia-em-três-níveis). O resto desta seção cobre o nível da nuvem.

## 4.1 "Usar a minha assinatura": como fazer de verdade

Atualizado com a pesquisa de 19/10/2026 ([docs/research/ia-assinaturas.md](research/ia-assinaturas.md)). Nenhum provedor oferece um "login de assinatura" aberto para apps de terceiros. O caminho permitido é o Borracha **conversar na própria interface** chamando o CLI oficial que você instalou e no qual você fez login. As ferramentas do Borracha entram nesse CLI por MCP.

1. **Claude**: pelo `claude` instalado (Claude Code), em modo headless com JSON em streaming. Usa os limites da sua assinatura Pro/Max.
2. **ChatGPT**: pelo `codex app-server`. O login com a conta ChatGPT é feito pela tela da OpenAI.
3. **Apple Intelligence** (Foundation Models): grátis, offline e privado, para pedidos simples.
4. **Ollama**: modelos locais.
5. **Chave de API** (Anthropic, OpenAI, Gemini, xAI, OpenRouter), guardada no Keychain.
6. **Grok e Gemini por assinatura**: sem caminho permitido hoje; usar chave de API.

**Nunca** fazer o login OAuth dentro do Borracha, nem ler tokens de `~/.claude`, `~/.codex` ou do Keychain. Como extra, o mesmo servidor MCP também deixa você chamar o Borracha de dentro do Claude Desktop ou do ChatGPT.

**Privacidade por padrão**: o conteúdo bruto não sai do Mac. A IA na nuvem recebe resumos e metadados (nome, tipo, datas, trecho de OCR curto), e você decide por pasta o que pode ser enviado.

## 5. Segurança das ações

O que já existe no MacPrune e vale manter:
- tudo vai para o Lixo, nunca `rm` direto;
- bloqueio de caminhos do sistema e da home inteira;
- lista de processos críticos que não podem ser fechados.

O que fazer melhor:
- **Plano antes de agir**: a IA gera um plano (lista de movimentos e exclusões) que aparece como diff para você aprovar, item a item ou em lote.
- **Diário de ações** com desfazer (movimentos são revertíveis; exclusões ficam no Lixo e são rastreadas).
- **Nunca apagar o que a IA não viu**, e nunca seguir instruções encontradas dentro de arquivos (risco de prompt injection via PDF ou print).

## 6. Arquitetura proposta

```
┌──────────── Borracha.app (SwiftUI, menu bar + janela) ────────────┐
│  UI: Limpeza · Organizar · Buscar · Dev                            │
├────────────────────────────────────────────────────────────────────┤
│  Core (Swift)                                                      │
│   • Scanner: FileManager/FSEvents + NSMetadataQuery (Spotlight)    │
│   • Extratores: PDFKit, Vision OCR, QuickLook thumbnails           │
│   • Índice: SQLite + FTS5 + embeddings locais                      │
│   • Planner: gera planos de ação → revisão → executor com undo     │
│   • Dev probes: git, docker, xcrun simctl, ps/lsof                 │
├────────────────────────────────────────────────────────────────────┤
│  Memória local: SQLite (events, rules, feedback, index FTS5)       │
├────────────────────────────────────────────────────────────────────┤
│  IA (opcional): nível 0 sem IA · 1 local (Apple, Ollama, LM Studio)│
│                 · 2 nuvem (CLI da assinatura, chave própria)       │
└────────────────────────────────────────────────────────────────────┘
```

**Por que Swift nativo e não Tauri como o MacPrune?** Os diferenciais estão em APIs da Apple: Vision (OCR), Spotlight, Quick Look, tags do Finder, App Intents e o menu bar nativo. Em Swift tudo isso é direto. O Tauri exigiria ponte via `objc2` para cada uma.
Distribuição: Developer ID + notarização, fora da App Store (é preciso Full Disk Access e acesso a outras pastas).

## 7. Fases

O roadmap vigente está em [PLANO.md](PLANO.md#5-roadmap-atualizado). Resumo:

| Fase | Entrega | Estado |
|---|---|---|
| **0 a 3** | Base segura, prints, modo dev e Assistente com a assinatura | feitas |
| **Mac** | Disco, memória, CPU, bateria e iCloud em valores absolutos | feita |
| **4a** | Memória local (`memory.sqlite`) e tela Memória | próxima |
| **4b** | IA local: Apple Intelligence, Ollama, LM Studio | planejada |
| **4c** | Conteúdo dos arquivos, duplicatas e classificação | planejada |
| **4d** | Proatividade: regras derivadas e sugestões | planejada |
| **5** | Localizador em linguagem natural, offline | planejada |
| **6** | Abertura do código: licença, higiene, i18n, release | planejada |

## 8. Perguntas em aberto

- Público: dev/designer que usa IA (nicho claro) ou usuário geral de Mac?
- Modelo: o app será **open source** (ver [PLANO.md](PLANO.md#6-decisões-que-são-da-pessoa)): licença, quando abrir e idiomas ainda são decisões em aberto. Como a IA é de quem usa, o custo do projeto é baixo.
- Ponte com CLIs: confirmar se os termos de Claude Code, Codex e Grok permitem uso headless por outro app.
- Nome: "Borracha" funciona em PT; para o mercado global, avaliar alternativas.
