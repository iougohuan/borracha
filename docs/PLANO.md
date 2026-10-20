# Plano: local-first, memória offline e open source

Atualizado em 19/10/2026. Substitui a seção 7 (MVP em fases) do [VISION.md](VISION.md) e passa a valer para todo o resto.

O Borracha vai ser um app **open source de produtividade**. Isso muda o que "pronto" quer dizer: não basta funcionar no Mac do autor. Precisa ser confiável para quem lê o código, funcionar sem internet e sem conta, e guardar tudo que aprende **só no Mac da pessoa**.

---

## 1. Princípios

1. **Local-first.** Nenhum dado sai do Mac por padrão. Sem telemetria, sem conta, sem servidor nosso.
2. **Funciona sem IA.** Varrer, organizar, buscar, memória e regras valem com todas as IAs desligadas. A IA melhora o resultado; nunca é requisito.
3. **A IA é de quem usa.** Três níveis, do mais privado ao menos (ver seção 2). Nenhum custo de IA fica com o projeto.
4. **Memória transparente.** O que o app aprendeu é legível, editável, exportável e apagável com um clique. Sem caixa-preta.
5. **Ação segura.** Plano antes de agir, Lixo e Desfazer sempre (já é assim hoje).
6. **Código auditável.** Sem dependência opaca, permissões explicadas e build reproduzível por qualquer pessoa.

## 2. Camada de IA em três níveis

| Nível | O que é | Internet | Conteúdo dos arquivos |
|---|---|---|---|
| **0 · Sem IA** | Regras, memória, busca por texto, heurísticas de nome e tema | não | só no Mac |
| **1 · IA local** | Modelo rodando no Mac da pessoa: **Apple Intelligence** (Foundation Models, macOS 26), **Ollama**, **LM Studio**, MLX (servidor em `localhost`) | não | pode ler trechos, porque não sai do Mac |
| **2 · IA na nuvem** | Assinatura via Claude Code ou Codex instalados, ou chave de API própria | sim | **só metadados** e trechos curtos, e só nas pastas que a pessoa liberar |

- O Borracha **detecta sozinho** o que há disponível (Ollama na porta 11434, LM Studio na 1234, Apple Intelligence ligada, `claude`, `codex`) e oferece a melhor opção.
- Cada recurso declara se precisa de IA e **degrada com elegância**: sem IA, classifica por heurística; com IA local, por modelo; com nuvem, só com autorização.
- Modelos locais pequenos têm contexto curto e erram mais. Por isso as ferramentas devolvem resumos já legíveis e o plano sempre passa pela revisão da pessoa.
- Os três níveis usam as **mesmas ferramentas** (`resumo`, `listar_dev`, `memoria`…). Muda só quem as chama.

**Resultado do teste ao vivo (19/10/2026, Ollama `qwen2.5:3b`, 3 bilhões de parâmetros):**
sem ajuda, o modelo acertou 2 de 5 execuções; inventava ids em planos, escrevia marcadores vazios em vez de consultar o Mac e citava o nome da ferramenta em vez de chamá-la. O que corrigiu, e vale para qualquer IA:
- o servidor **recusa** planos com ids inexistentes ou de risco "cuidado" e devolve os ids válidos;
- no primeiro passo de cada pergunta a IA local é **obrigada** a chamar uma ferramenta;
- se o modelo só **cita** uma ferramenta, o app a executa por ele;
- se ele propõe um plano sem olhar a lista, o app **lista por ele**; e se pediram um plano e ele para, o app lembra uma vez do próximo passo.

Com isso: 5 de 5. Um modelo de 3 bilhões é o mínimo; para respostas melhores, modelos de 7 a 8 bilhões (por exemplo `qwen2.5:7b` ou `llama3.1:8b`).

## 3. Memória offline

**O que guarda:** só metadados (extensão, pasta, origem do download, tamanho em faixas, datas, ação tomada). **Nunca** o conteúdo dos arquivos.

**Onde:** `~/Library/Application Support/Borracha/memory.sqlite`, em SQLite (a biblioteca do próprio macOS, sem dependência externa), modo WAL.

| Tabela | Para quê |
|---|---|
| `events` | Registro bruto: arquivo apareceu, foi movido, foi para o Lixo, foi aberto, ação aceita, desfeita ou ignorada. **Expira em 90 dias.** |
| `rules` | O que foi **aprendido**, em frase legível, com confiança e quantas vezes foi visto. Não expira. |
| `feedback` | Aceitar, desmarcar, desfazer e "nunca sugerir" do Borracha. |
| `index` | Fica em arquivo à parte, `index.sqlite` (fase 5): nome, pasta, tema e começo do texto de PDFs, textos e prints, com FTS5 e vetores de sentido. Documentos pessoais e financeiros só pelo nome. Apagável e desligável. |

**Como aprende:** sinais da seção "O que o Borracha aprenderia" do [VISION.md](VISION.md): onde salva, o que apaga, o que usa, quando limpa. Uma regra só nasce depois de se repetir (ex.: 3 vezes) e começa com confiança baixa.

**Controle da pessoa:**
- tela **Memória** para ver, corrigir, pausar e apagar cada regra;
- chave **por fonte** (Lixo, pastas observadas, apps) e um botão de pausar tudo;
- **Exportar e importar** em JSON (portabilidade e backup);
- **Esquecer tudo** apaga o banco;
- **Pastas excluídas** nunca são observadas.

**Offline de ponta a ponta:** a busca semântica usa embeddings do próprio macOS (framework NaturalLanguage), no aparelho.

**Proteção em disco:** o banco fica na pasta da pessoa e é protegido pelo FileVault. Criptografia própria do arquivo fica como opção futura.

## 4. Open source: o que preparar

| Área | O que fazer |
|---|---|
| **Licença** | Escolher e adicionar `LICENSE` (decisão da pessoa; ver seção 6) |
| **Higiene do repositório** | Tirar de docs, testes e exemplos nomes de projetos, caminhos pessoais e e-mails; revisar o histórico do git antes de publicar |
| **Dependências** | Listar e conferir a licença de cada uma (hoje: BorderBeamKit); nenhuma biblioteca de rede ou de telemetria |
| **Documentação** | `README` (o que o app lê e grava, por que pede Acesso Total ao Disco), `CONTRIBUTING`, `SECURITY`, `CODE_OF_CONDUCT` e um `PRIVACY.md` curto |
| **Internacionalização** | Hoje o texto está fixo em português. Migrar para String Catalog (pt-BR e inglês) antes de abrir para contribuições |
| **Build** | Qualquer pessoa gera o app com o próprio certificado (`BORRACHA_SIGN_ID`, já suportado) ou sem assinatura |
| **Releases** | Binários assinados com Developer ID e **notarizados** pela pessoa mantenedora; publicação no GitHub Releases e, depois, num Homebrew cask |
| **Marcas** | Nomes como Claude, ChatGPT e Ollama aparecem só para descrever compatibilidade (sem logos nem nomes no produto); conferir também o nome "Borracha" |
| **Segurança** | Manter as travas (`PathGuard`, lista de ferramentas permitidas, plano antes de agir) e cobrir cada uma com teste |

## 5. Roadmap atualizado

Estado: **fases 0 a 5 e 6 (abertura) preparadas** (base, prints, modo dev, Assistente com a assinatura, memória local) mais a seção Mac. A licença é Apache-2.0.

| Fase | Entrega | Funciona offline? |
|---|---|---|
| **4a · Memória** | `memory.sqlite`, captura passiva de eventos (pastas, Lixo, feedback), tela **Memória** com exportar, pausar e esquecer | sim · **feita** |
| **4b · IA local** | Provedores Apple Intelligence, Ollama e LM Studio; detecção automática; política de privacidade por nível | sim · **feita**. Testada ao vivo com o Ollama (`qwen2.5:3b`): 5 de 5. Apple Intelligence testada ao vivo (20/10/2026): 5 de 5 depois de tornar o nível de risco obrigatório em `listar_dev`; antes errava o filtro e listava itens "cuidado" como seguros |
| **4c · Conteúdo** | Duplicatas por conteúdo (hash; ignora cópias dentro de projetos), instaladores de apps já instalados, leitura de PDF, texto e imagem (OCR) e classificação por tema, organização `~/Arquivo/<tema>/<ano>/<mês>` | sim · **feita**. Classificação por palavras-chave; refinar com IA local fica para depois |
| **4d · Proatividade** | Sugestões a partir da memória (mover como você costuma, Lixo só para tipos descartáveis, instaladores e cópias), tela Sugestões e cartão no popover, "Agora não" e "Nunca sugerir", regras automáticas ("Sempre fazer isso") em Downloads e Desktop com Histórico e Desfazer; desfazer uma ação automática desliga a regra | sim · **feita** |
| **5 · Localizador** | Busca em linguagem natural (nome, texto de PDFs e prints, sentido), entende tipo e época, FTS5 + embeddings locais do macOS, tela Buscar, busca na command bar (⌘↵ mostra no Finder) e ferramenta `buscar_arquivos` do Assistente | sim · **feita**. Índice em `index.sqlite` (separado da memória), que a pessoa apaga e desliga na tela Buscar; documentos pessoais e financeiros entram só pelo nome |
| **6 · Abertura** | Licença, higiene, i18n pt-BR/inglês, `CONTRIBUTING`, `SECURITY`, `CODE_OF_CONDUCT`, `PRIVACY`, CI, build reproduzível, script de release notarizado | n/a · **preparada**. Falta: release notarizado (exige Developer ID), histórico novo ou não, e publicar o repositório |

Trabalho que **atravessa as fases**, sem esperar a 6: higiene do repositório (nada novo com dado pessoal) e testes de privacidade (nada vai para a rede sem o nível 2 ligado).

## 6. Decisões que são da pessoa

1. **Licença.** Recomendação: **Apache-2.0** (permissiva, com concessão de patentes). Alternativas: MIT (mais simples) ou GPLv3 (obriga derivados a continuarem abertos).
2. **Aprendizado ligado ou desligado por padrão.** Recomendação: ligado, com um aviso claro na primeira vez e tudo visível na tela Memória.
3. **Idiomas.** Sugestão: português e inglês desde a primeira versão pública.
4. **Quando abrir.** Opções: já, para construir em público, ou depois da fase 4. Recomendação: abrir **depois da 4a**, quando a memória e as promessas de privacidade já estiverem no código.
5. **Auditoria do repositório antes de publicar.** Conferir arquivos com nomes de projetos, caminhos pessoais e e-mails, e o histórico do git. Fica combinado de rodar quando a pessoa autorizar.
