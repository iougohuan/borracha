# Referências de UI/UX

Pesquisa feita em 19/10/2026 para redesenhar o Borracha.
Legenda: **[V]** verificado numa fonte aberta durante a pesquisa · **[I]** inferência, sem checagem.

## Comparativo

| App | Navegação | Tamanho e risco | Ação destrutiva | Modelo |
|---|---|---|---|---|
| **MacPrune** | Abas no topo ou sidebar (o usuário escolhe): Overview, Disk Map, Clean, Large Files, Apps, AI Usage, Monitor. Popover no menu bar com 3 abas [V] | Disk Map em retângulos proporcionais. Níveis "safe to clean", "review before cleaning" e "handle with care" [V] | Move para a Lixeira; "nada é movido sem sua confirmação" [V] | Grátis com limites por lote; Pro por compra única (US$7,99 em promoção, preço cheio US$19,99) [V] |
| **CleanMyMac (2024+)** | Sidebar com 6 módulos: Smart Care, Cleanup, Protection, Performance, Applications, My Clutter. Assistente no canto inferior esquerdo [V] | Nota de saúde do Mac; Space Lens em bolhas [V] | Revisão antes de remover; fluxo exato não documentado [I] | A partir de US$39,95/ano ou licença única de US$119,95 [V] |
| **Raycast** | Launcher em lista; Quick AI pelo Tab; ⌘K abre o Action Panel; janela de AI com sidebar de chats e seletor de modelo [V] | n/a | Ações destrutivas em vermelho [V] | Freemium; AI no Pro [V] |
| **DaisyDisk** | Lista de discos e depois mapa em anéis [V] | Anéis; ignora clones APFS e hard links [V] | Apaga de vez, com arquivos do sistema protegidos [V]; "Collector" como área de staging [I] | Compra única [I] |
| **CleanShot X** | Overlay de Quick Access e histórico filtrável [V] | n/a | Apaga direto pelo histórico [V] | Compra única ou Cloud [I] |
| **Hazel** | Pastas à esquerda, regras à direita, editor "condições → ações" [I] | n/a | Regras de lixeira e App Sweep [V] | Compra única [I] |
| **Pearcleaner** | Lista ou grade de apps, gerenciador de ambiente dev, monitor Sentinel [V] | n/a | Full Disk Access + Privileged Helper [V] | Open source, em pausa desde o fim de 2025 [V] |
| **Mole (CLI)** | `clean`, `uninstall`, `optimize`, `analyze`, `status`, `purge` [V] | Barras e navegação Vim [V] | `--dry-run` em tudo; `mo history`; whitelist persistente; alguns comandos apagam de vez [V] | Open source [V] |
| **Spotlight (macOS 26)** | Ações, Quick Keys, ⌘3 ações, ⌘4 histórico do clipboard [V] | n/a | n/a | Do sistema |

## Padrões para adotar

1. **Risco em 3 níveis** (MacPrune): Seguro, Revisar, Cuidado. Exemplo: worktree com mudança não commitada entra como "Cuidado".
2. **Lixeira por padrão, com desfazer** (MacPrune, Mole): toast "Desfazer" + histórico.
3. **Prévia antes de agir** (Mole `--dry-run`): a IA propõe um plano, você revisa e aplica.
4. **"Nunca sugerir isto"** em cada item (whitelist do Mole).
5. **Action Panel com ⌘K** (Raycast): ↵ faz a ação principal, ⌘K abre todas as ações, as destrutivas ficam em vermelho e por último.
6. **Tab vira chat** (Quick AI do Raycast), levando o contexto da seleção.
7. **Sidebar curta e sem jargão** (CleanMyMac 2024): no máximo 6 ou 7 itens.
8. **Um botão "Varrer tudo"** (Smart Care) que devolve cards de resumo.
9. **Mapa de espaço** (DaisyDisk, Space Lens, Disk Map do MacPrune) com drill-down e Quick Look na tecla Espaço.
10. **Menu bar em tiles** (CleanMyMac Menu, MacPrune).
11. **Overlay depois de cada print e histórico com busca por OCR** (CleanShot X).
12. **Regras visíveis e editáveis** (Hazel): toda automação da IA vira uma regra "Se… então…".
13. **App Intents** para expor ações no Spotlight e no Atalhos [I].

## Anti-padrões

- Números alarmistas como gancho ("5,5 GB de lixo!"). O site da MacPaw usa esse tipo de frase [V].
- Nota de saúde vermelha para assustar; paywall que só aparece depois de mostrar o lixo encontrado [I].
- Itens "Revisar" ou "Cuidado" já marcados por padrão [I].
- Apagar de vez sem aviso (Mole `clean`/`purge`, DaisyDisk) [V].
- Varredura longa sem progresso nem estimativa (o My Clutter levou cerca de 25 min em 4 TB) [V].
- IA que executa direto do chat, sem mostrar o plano.
- Jargão no nível de cima, como "DerivedData" no nome de um módulo.

## URLs

- MacPrune: https://macprune.com (imagens em `/assets/screens/*.webp` e `/demo/tray-icon.png`)
- CleanMyMac:
  - MacStories: https://www.macstories.net/reviews/macpaw-updates-cleanmymac-with-a-fresh-design-and-new-tools/
  - 9to5Mac: https://9to5mac.com/2024/10/16/macpaw-releases-major-update-to-cleanmymac-with-fresh-design-and-new-features
  - Site oficial: https://macpaw.com/cleanmymac
  - Space Lens: https://macpaw.com/news/cleanmymac-space-lens-revamp
- Raycast:
  - AI: https://www.raycast.com/core-features/ai
  - Action Panel: https://manual.raycast.com/action-panel
- DaisyDisk: https://daisydiskapp.com
- CleanShot X: https://cleanshot.com/features
- Hazel: https://www.noodlesoft.com
- Pearcleaner: https://github.com/alienator88/Pearcleaner
- Mole: https://github.com/tw93/Mole
- Spotlight no macOS 26: https://www.tomsguide.com/computing/macos/ive-been-using-the-new-spotlight-in-macos-tahoe-26-and-its-an-absolute-game-changer
- Crítica a "cleaners": https://mjtsai.com/blog/2018/04/09/stay-away-from-advanced-mac-cleaner/

Não pesquisados por falta de tempo de rede: Sensei, iStat Menus, Stats, AppCleaner e Alfred.
