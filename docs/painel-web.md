# Painel web

Uma página no navegador pra cuidar do aparelho sem abrir o SSH: terminal,
Wi-Fi e informações do sistema. Fica em `http://IP_DO_APARELHO:8080`.

![Terminal](prints/2-terminal.png)

![Debian no painel, com neofetch](prints/3-debian.png)

| | |
|---|---|
| ![Login](prints/1-login.png) | ![Wi-Fi](prints/4-wifi.png) |
| ![Sistema](prints/5-sistema.png) | |

## O que tem

- **Terminal**: um shell de verdade (root) no navegador, com cores, `vi`,
  `top` etc. Recarregar a página não perde a sessão. Se o
  [Debian](debian.md) estiver instalado, aparece um botão pra trocar entre o
  shell do aparelho (BusyBox) e o bash do Debian.
- **Wi-Fi**: rede atual, IP e sinal; redes salvas (com botão de remover);
  procurar redes por perto; adicionar rede nova. É o mesmo comando `wifi` do
  SSH por baixo.
- **Sistema**: tempo ligado, memória, espaço na flash, log do vigia,
  reinícios por falta de rede, trocar a senha do painel e reiniciar o aparelho.

A "carga" na aba Sistema fica sempre perto de 7. Não é processador ocupado:
são threads do firmware da TV que ficam paradas esperando o hardware e entram
na conta do Linux. O que vale olhar é o `top`.

## Como é feito

O servidor é um programa em C (`painel/painel.c`), um processo só, sem threads,
compilado estático pra MIPS do mesmo jeito que o Dropbear. Fica com uns 160 KB
e usa menos de 1 MB de RAM. Não tem nada de PHP, Python ou Node, que nem cabem
direito no aparelho.

O terminal usa o [xterm.js](https://xtermjs.org) no navegador. Do lado do
aparelho é um `forkpty` com `/bin/sh`; a saída fica num buffer e o navegador
busca com long-poll (a requisição fica esperando até ter coisa nova). Não usei
WebSocket pra manter o servidor simples.

O vigia (`servidor.sh`) liga o painel no boot e religa se ele cair, igual faz
com o SSH. Os arquivos ficam em `/data/servidor/web/`, já comprimidos em gzip
(o xterm.js cai de 480 KB pra 120 KB, o que faz diferença no Wi-Fi do
aparelho).

## Instalação

O instalador do modo servidor já põe o painel, se encontrar o binário em
`pendrive/ginga/re509-linux/source/bin/painel`. Depois de instalar, defina a
senha pelo SSH:

```sh
painel-senha
```

Sem senha definida o painel não deixa ninguém entrar. A senha fica com hash
SHA-512 em `/data/servidor/web.senha`.

Pra compilar de novo: `painel/compilar.sh` (precisa do Zig, o mesmo do
Dropbear).

## Segurança

- É **HTTP puro, sem criptografia**. Use só na rede de casa. Pra acessar de
  fora, VPN, nunca abra a porta 8080 no roteador.
- O terminal é root. Quem tem a senha tem o aparelho.
- Sessão por cookie `HttpOnly` e `SameSite=Strict`, e toda ação exige um
  cabeçalho que só a própria página manda. Isso impede outro site aberto no
  seu navegador de mandar comandos pro aparelho.
- Senha errada espera 1 segundo antes de responder.
- O Wi-Fi é configurado chamando o script `wifi` direto, sem passar pelo
  shell, então nome de rede com caractere estranho não vira comando.

## Busca de redes e o driver do Wi-Fi

O driver do adaptador (RTL8188EU) tem um defeito: se você manda procurar
redes enquanto está conectado, a conexão continua de pé mas fica lentíssima
(medi ~300 bytes/s) até reassociar. Por isso o `wifi procurar` reassocia
sozinho 2 segundos depois de mostrar o resultado. A conexão pisca uns
segundos e volta normal. Detalhes em [problemas.md](problemas.md).
