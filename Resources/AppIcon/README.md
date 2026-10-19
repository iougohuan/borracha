# Ícone do Borracha

Aprovado na rodada 8 da marca, em 19/10/2026: a borracha escolar vermelha e azul, em 3D, saindo de um bolso grafite.
Folha da rodada: https://claude.ai/artifact/4H5nvwAQqeaFj1ANv2XXFd

## Arquivos

| Arquivo | Uso |
|---|---|
| `AppIcon.icns` | Ícone do app. O `scripts/bundle.sh` copia para `Contents/Resources` e o `Info.plist` aponta para ele (`CFBundleIconFile`). Já vem no grid do macOS: corpo de 824 px num quadro de 1024, com sombra. |
| `icone-1024.png` | Mestre em 1024 px, recortado no formato do ícone, sem margem. Para site, loja e materiais. |
| `layers/1-fundo.png` | Fundo para o Icon Composer: gradiente grafite #2E2E32 → #222225, quadrado cheio. |
| `layers/2-borracha.png` | Borracha 3D com fundo transparente, já na posição final. |
| `layers/3-bolso.svg` e `.png` | Bolso: boca em U e filete claro na borda, sem sombra desenhada. |
| `source/scene.html` | Cena three.js que renderiza a borracha. |

## Montar no Icon Composer

1. Criar um ícone novo para macOS.
2. Fundo: `1-fundo.png`, ou a cor sólida #28282B.
3. Grupo de baixo: `2-borracha.png`, com vidro em intensidade baixa (a borracha já tem luz própria).
4. Grupo de cima: `3-bolso.svg`, com sombra ligada (é ela que escurece a borracha logo acima da boca) e reflexo na borda.
5. Conferir as seis aparências: padrão, escuro, claro e escuro transparentes, claro e escuro tingidos. No tingido, as duas metades da borracha precisam continuar com valores diferentes.
6. Salvar como `AppIcon.icon`. Quando o projeto ganhar um alvo do Xcode, o `.icon` substitui o `.icns`.

## Renderizar a borracha de novo

```bash
cd Resources/AppIcon/source && python3 -m http.server 8765
```

Abrir no navegador (fundo transparente, só a borracha):

`http://127.0.0.1:8765/scene.html?solo=1&size=1024&ortho=1.6&camz=10&camy=3.6&look=0.3&w=2.1&h=2.6&depth=0.72&wear=0.72&ey=-1.1&ez=-0.1&env=0.35&spot=22&key=1.3`

Depois recortar pela área opaca e posicionar com 64% da largura do ícone, a 18% da esquerda e 11% do topo.
