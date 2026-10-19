# Borracha · marca

Registro vivo da identidade visual. Atualizar a cada rodada de feedback.

## Status (19/10/2026)

- **Cor e estilo da interface:** aprovados na rodada 2 (caminho Bicolor).
- **Ícone:** aprovado na rodada 8. Arquivos e camadas em `Resources/AppIcon/`.
- Ainda falta: aplicar os tokens no `Theme.swift`, montar o `.icon` no Icon Composer e testar as seis aparências do macOS 26.

## Essência

- **Frase sensorial:** grafite fosco sob luz baixa, e um ponto de cor macia: a borracha.
- **Metáfora:** lápis e borracha. Tudo que o app faz dá para apagar e refazer.
- **Personalidade:** a borracha do estojo da escola: gentil, um pouco gasta, de confiança. Apaga só o que você manda.
- **Tom:** calmo, preciso, gentil. Nunca alarmista.

## Cor

| Token | Valor | Uso |
|---|---|---|
| accent.fill | #2C67FC | CTA, check, seleção. Texto branco por cima (4,7:1). |
| accent.text | #94B7FD | Texto e ícone em azul sobre o grafite (9,2:1). |
| light.blue | #2C67FC a 40–60% | Luz ambiente atrás do vidro. |
| light.red | #E8403F | Só luz ambiente e ícone. Nunca botão, link ou alerta. |
| canvas | #121212 | Fundo. |
| raised | #1C1C1D | Cards e painéis. |
| riscos | Seguro #5FD7C9 · Revisar #F2C14E · Cuidado #FF8A6B | Sempre com forma e texto, não só cor. |

O azul é o lado azul da borracha escolar. Fica entre o azul do sistema (#0A84FF, 255°) e o índigo da Linear (275°), com croma no limite do sRGB.

## Interface (regras da rodada 2)

1. Azul é ação, vermelho é luz.
2. Um azul preenchido por tela: o CTA principal. O resto é pílula grafite com luz de 1 px no topo.
3. Borda bicolor (vermelho → azul) só na command bar e no Assistente.
4. Estados vazios são objetos no mesmo material da interface.
5. Grafite neutro; o calor vem da luz vermelha.
6. Metadados em mono versal ("ORGANIZADOS 12/48", "LIDO NO SEU MAC").

## Ícone

A borracha escolar vermelha e azul, em 3D, saindo de um bolso grafite com boca em U e filete claro na borda. O lado vermelho tem o canto gasto. Sem rótulo e sem fundo atrás da borracha.

- Renderizado em three.js (`Resources/AppIcon/source/scene.html`), câmera ortográfica.
- Bolso vetorial (`Resources/AppIcon/layers/3-bolso.svg`).

## Não fazer

- Magenta ou roxo de acento (território do CleanMyMac).
- Azul do sistema (#0A84FF) como acento.
- Vermelho em botão ou alerta da marca.
- Borracha branca vista de frente: vira folha de papel.
- Copiar o gesto de uma referência e encaixar a borracha nele (rodada 3).
- Contornos e brilhos desenhados à mão para simular volume (rodada 6): use render 3D.
- Farelos em 3D sobre o bolso: parecem comprimidos.

## Histórico das folhas

| Rodada | Link |
|---|---|
| 1 · caminhos de acento | https://claude.ai/artifact/R1zT3BCV5ryumsUnd9Czjp |
| 2 · Bicolor aceso | https://claude.ai/artifact/BaKKYcXaWf2jNAxEMPExoC |
| 3 · ícones a partir de refs | https://claude.ai/artifact/2cdLfpLFQaaJBdacA4t3Zp |
| 4 · ícone pelo raciocínio | https://claude.ai/artifact/N37r9jcsEK8xKj8EqhX9tt |
| 5 · borracha com capa | https://claude.ai/artifact/HuDhuepWpwzZVJRWUBA2o9 |
| 6 · bolso vetorial | https://claude.ai/artifact/3PBhGT2cCFnYLCaSbkUhRK |
| 7 · borracha em 3D | https://claude.ai/artifact/Vq56gXgb62HGGy6p1JVmyX |
| 8 · aprovado | https://claude.ai/artifact/4H5nvwAQqeaFj1ANv2XXFd |

Acervo de referências e gosto: https://claude.ai/artifact/M9fBRgwb6tbWx7i6yp3y1m
