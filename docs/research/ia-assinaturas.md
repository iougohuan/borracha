# Chat próprio usando a assinatura do usuário

Pesquisa de 19/10/2026. Legenda: **[C]** confirmado por fonte · **[I]** inferência.

## Resumo

- **Nenhum provedor oferece um "OAuth de assinatura" aberto para apps de terceiros** [C].
- **O caminho que funciona e é defensável:** o Borracha chama o **CLI oficial que o próprio usuário instalou e no qual ele mesmo fez login** (`claude`, `codex`). As ferramentas do Borracha entram nesse CLI por MCP.
- **O que é proibido:** fazer o login OAuth dentro do Borracha ou ler e reutilizar tokens. Anthropic e Google proíbem isso explicitamente.

## Por provedor

| Provedor | Caminho com a assinatura | Status | Risco |
|---|---|---|---|
| **Claude** (Pro/Max) | Chamar o binário `claude` não modificado, já logado pelo usuário: `claude -p --output-format stream-json --input-format stream-json` | Permitido como "usuário final no Claude Code não modificado" [C]. O Help Center (07/10/2026) diz que dá para usar o Agent SDK, `claude -p` e apps de terceiros com os limites da assinatura [C] | Médio: a doc avisa que `--bare` (que não usa a assinatura) vai virar padrão do `-p` [C] |
| **ChatGPT** (Plus/Pro) | `codex app-server`: JSON-RPC por stdio, o mesmo protocolo da extensão do VS Code e do Xcode. Login "Sign in with ChatGPT" feito pelo fluxo da OpenAI no navegador [C] | Open source, mas a própria doc diz que não é suportado para produção e que o schema muda [C]. Oferecer o login no próprio app exige o programa de parceiros anunciado no DevDay de 29/09/2026 [C] | Médio |
| **Grok** (SuperGrok) | Sem caminho oficial para terceiros [C]. O Warp tem OAuth (12/10/2026); extensões comunitárias reutilizam o client_id do Grok CLI e recebem 403 [C] | Imaturo | Alto: usar chave de API por enquanto |
| **Gemini** (AI Pro) | O FAQ do Gemini CLI chama de "violação direta" usar o OAuth dele em software de terceiro, com risco de suspensão [C] | Não permitido | Alto: usar chave do AI Studio |

### Como outros apps fazem

| App | Como |
|---|---|
| **Zed** | Roda Claude Agent, Codex e Gemini CLI via ACP; o login fica com o próprio agente [C] |
| **Cline/Roo** | Provedor "Claude Code" que chama o CLI local; OAuth do ChatGPT desde jan/2026 [C] |
| **Warp** | ChatGPT e SuperGrok por OAuth [C] |
| **Raycast** | v2.3 (11/09/2026) conecta conta Claude ou ChatGPT nos planos pagos; o mecanismo não é público [C] |
| **OpenCode** | Perdeu o OAuth do Claude depois de um pedido legal da Anthropic (fev–mar/2026) [C] |

## Nesta máquina

- **Claude Code 2.1.282** em `~/.local/bin/claude`. O `--help` confirma `--print`, `--output-format`/`--input-format stream-json`, `--mcp-config`, `--strict-mcp-config`, `--tools`, `--allowedTools`, `--permission-mode` e `--append-system-prompt`.
- **Codex CLI 0.162.0-alpha** embutido em `/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex`, com `exec`, `app-server` (experimental) e `app-server generate-ts`. Existe `~/.codex`.
- **Ollama** instalado, parado no momento.

## Arquitetura recomendada [I]

Ordem de implementação:

1. **ClaudeCLIProvider**: chama o `claude` do usuário.
   - Não usar `--bare`; rodar num diretório de trabalho vazio em Application Support, para não carregar `CLAUDE.md` e hooks de outros projetos.
   - `--strict-mcp-config --mcp-config <borracha>`.
   - Só as ferramentas do Borracha liberadas (`--tools`/`--allowedTools`), nunca Bash, Edit ou Write.
   - Se não houver login: mostrar "abra o Terminal, rode `claude` e faça `/login`". Nunca ler credenciais.
2. **CodexAppServerProvider**: usa `thread/start` e `turn/start`.
   - Ferramentas via MCP, que é mais estável que `dynamicTools`.
   - Se não houver conta, `account/login/start` abre o login da OpenAI no navegador.
   - Detectar o binário no PATH ou dentro do ChatGPT.app.
3. **Apple Foundation Models** (macOS 26): grátis, offline e privado.
   - O protocolo `Tool` com `@Generable` encaixa direto no Swift.
   - O contexto é de cerca de 4K tokens [C], então serve para pedidos simples.
4. **Ollama**: modelos locais com tool calling.
5. **Chave de API** (Anthropic, OpenAI, Gemini, xAI, OpenRouter), guardada no Keychain.
6. **Grok e Gemini por assinatura**: não por enquanto.

**Ferramentas:**
- Um helper MCP por stdio dentro do bundle (`borracha-mcp`) fala com o app e serve aos dois CLIs.
- Para APIs e modelos locais, as mesmas ferramentas viram definições nativas.

**Regra que vale para qualquer provedor:** ação destrutiva nunca roda direto.
- A IA chama `propose_plan`.
- A interface mostra o cartão de plano.
- O usuário aplica, e só então o executor age (com diário e desfazer).

```swift
protocol AIProvider {
    var id: String { get }
    var displayName: String { get }
    var billing: Billing { get }               // .userSubscriptionViaCLI, .apiKey, .local
    func availability() async -> Availability  // .ready, .needsInstall, .needsLogin, .unsupported
    func send(_ message: String, session: ChatSession, tools: [BorrachaTool])
        -> AsyncThrowingStream<ChatEvent, Error>
    func cancel(session: ChatSession)
}

enum ChatEvent {
    case textDelta(String)
    case toolCall(id: String, name: String, arguments: Data)
    case toolResult(id: String)
    case planProposed(Plan)
    case usage(Usage)
    case done(sessionID: String)
}
```

**Nunca fazer:**
- OAuth de Claude ou Gemini dentro do app.
- Ler `~/.claude`, `~/.codex`, `~/.gemini` ou o Keychain deles.
- Falsificar headers de cliente.
- Embutir uma cópia modificada do Claude Code.
- Usar marcas dos provedores no nome ou no logo do produto.

**Distribuição:** chamar CLIs do usuário não funciona dentro da App Sandbox. O Borracha sai fora da Mac App Store, com Developer ID e notarização (já era necessário por causa do Full Disk Access).

## Fontes

- https://code.claude.com/docs/en/legal-and-compliance
- https://code.claude.com/docs/en/headless
- https://support.claude.com/en/articles/15036540-use-the-claude-agent-sdk-with-your-claude-plan
- https://winbuzzer.com/2026/02/19/anthropic-bans-claude-subscription-oauth-in-third-party-apps-xcxwbn/
- https://www.shareuhack.com/en/posts/opencode-anthropic-legal-controversy-2026
- https://learn.chatgpt.com/docs/app-server
- https://developers.openai.com/codex/auth
- https://thenewstack.io/sign-in-with-chatgpt/
- https://geminicli.com/docs/resources/faq/
- https://docs.warp.dev/agents/inference/grok-subscription/
- https://zed.dev/docs/ai/external-agents
- https://raycast.com/changelog/macos/2-3
- https://docs.cline.bot/provider-config/openai-codex
- https://developer.apple.com/documentation/foundationmodels
