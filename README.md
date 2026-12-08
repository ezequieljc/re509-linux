# RE509 Linux

Anotações de como transformei um conversor de TV digital **Multilaser RE509**
num terminal Linux acessível por SSH. É um daqueles conversores que o governo
distribuiu na migração pra TV digital: tem muita casa com um parado na gaveta,
e dentro dele roda um Linux completo, com root, que dá pra aproveitar.

O resultado é uma caixinha que gasta uns 5 W, fica ligada num canto da casa sem
tela nenhuma, conecta sozinha no Wi-Fi e aceita SSH. Serve pra aprender Linux,
rodar scripts, agendar tarefas, monitorar a rede, coisas assim. Não é um
computador rápido (é um MIPS de 530 MHz com 112 MB de RAM), mas é um Linux de
verdade que custou zero.

Nada aqui troca o firmware. O app roda do pendrive pelo próprio Ginga do
aparelho, e o "modo servidor" só adiciona um script de boot e muda uma linha de
outro. Dá pra desfazer.

## O aparelho

| | |
|---|---|
| Modelo | Multilaser RE509 (testado: hardware 1.4.4, firmware 3.4.1) |
| SoC | ALi M3921, MIPS 24KEc ~530 MHz, little-endian |
| RAM | 112 MB pro Linux (~42 MB livres de fábrica, ~78 MB no modo servidor) |
| Flash | NAND de 2 GB (UBI) + NOR de 4 MB com o bootloader |
| Sistema | Linux 3.12.20, BusyBox 1.22.1, middleware Ginga da EITV |
| USB | 2.0 (no meu, adaptador Wi-Fi e pendrive funcionaram juntos; se o seu tiver uma porta só, use um hub) |
| Bluetooth | não tem, nem no kernel |

Mais detalhes (partições, boot, o que tem no kernel) em
[docs/hardware.md](docs/hardware.md).

## Funciona em outros modelos?

Fiz tudo no RE509. O **RE510** é da mesma família: mesmo middleware, mesmo
controle e a mesma forma de rodar app pelo pendrive (foi um projeto pro RE510
que me mostrou esse caminho, ver créditos). Então o app deve abrir nele sem
mudança. O instalador do modo servidor confere o script de boot antes de gravar
qualquer coisa e desiste se encontrar algo diferente do esperado, então testar
num modelo parecido não estraga nada.

Se você testar em outro modelo, abre uma issue contando o resultado.

## Adaptador Wi-Fi: precisa?

Pra usar de verdade, **sim**. O aparelho não tem Wi-Fi nem porta de rede.
Sem rede não tem SSH, não tem modo servidor, não tem nada que dependa de
internet.

O kernel já vem com driver pra estes chips, então um adaptador USB baratinho
com um deles funciona direto:

- Realtek **RTL8188EU / RTL8188ETV** (`r8188eu`) — é o que eu uso
- Realtek RTL8188CUS / RTL8192CU (`rtl8192cu`)
- Ralink/MediaTek RT2870, RT3070, RT5370 (`rt2800usb`), RT73 (`rt73usb`)

Dá pra brincar **sem** adaptador, pelo pendrive (explico no passo a passo), mas
é bem limitado: você escreve os comandos num arquivo no computador, pluga o
pendrive, aperta um botão e lê a saída depois. Serve pra explorar o aparelho e
pra ver se vale a pena comprar o adaptador.

## Passo a passo

### 1. Gerar sua chave SSH (no computador)

O SSH aqui só aceita chave, não tem senha.

```sh
ssh-keygen -t ed25519 -f ~/.ssh/re509
```

Copie o conteúdo de `~/.ssh/re509.pub` para
`pendrive/ginga/re509-linux/source/ssh/authorized_keys` (substitui o texto de
exemplo que está lá).

### 2. Preparar o pendrive

Pendrive em **FAT32**. Copie a pasta `pendrive/ginga` deste repositório para a
raiz dele, ficando assim:

```
PENDRIVE/
└── ginga/
    ├── re509-linux/
    └── sonda/        (opcional, diagnóstico)
```

### 3a. Com adaptador Wi-Fi (o caminho recomendado)

1. Pluga o adaptador e o pendrive e conecta no Wi-Fi pelo menu
   do conversor, como faria normalmente.
2. Aperta **GINGA** no controle e abre **RE509 Linux**. Se ele tiver rede,
   liga o SSH sozinho e mostra o IP na tela.
3. No computador:
   ```sh
   ssh -i ~/.ssh/re509 -p 2222 root@IP_QUE_APARECEU
   ```

Pronto, você está dentro como root. Nesse ponto o SSH roda da memória e some
quando o aparelho desliga. Pra ele subir sozinho em todo boot, sem pendrive e
sem tela, instale o modo servidor (passo 4).

### 3b. Sem adaptador Wi-Fi (só pelo pendrive)

1. Na pasta `ginga/re509-linux` do pendrive, crie um `comandos.sh` com o que
   você quer rodar (tem um `comandos.sh.exemplo` lá).
2. Pluga no conversor, abre **RE509 Linux** e aperta **AMARELO**.
3. Leva o pendrive de volta pro computador e abre o `saida.txt`, que aparece
   na mesma pasta.

Os comandos rodam como root, então cuidado com o que você coloca ali. Esse modo
existe pra explorar; pra usar o aparelho no dia a dia o adaptador Wi-Fi é
necessário.

### 4. Modo servidor (SSH e Wi-Fi no boot)

Com o modo servidor o aparelho vira um servidor de canto: liga na tomada, entra
no Wi-Fi e sobe o SSH sozinho, sem pendrive e sem TV. A interface do conversor
deixa de abrir (libera uns 35 MB de RAM), mas dá pra voltar.

Pelo app: aperte **AZUL** duas vezes. Ou pelo SSH, com o pendrive plugado:

```sh
sh /mnt/usb/ginga/re509-linux/source/instalar.sh
```

O instalador confere tudo antes de gravar (firmware esperado, sua chave, pelo
menos uma rede Wi-Fi) e pode ser rodado de novo sem problema. A rede vem da que
você configurou no menu do conversor, ou de um `wifi.txt` na pasta
`ginga/re509-linux` (veja o `wifi.txt.exemplo`; dá pra pôr várias).

Depois é tirar da tomada e ligar de novo. Em uns 100 segundos ele está na rede.

Como funciona por dentro e o que ele faz quando algo dá errado:
[docs/modo-servidor.md](docs/modo-servidor.md).

## Uso no dia a dia

### Pelo navegador

O modo servidor vem com um painel web em `http://IP_DO_APARELHO:8080`:
terminal no navegador, Wi-Fi (ver, procurar, adicionar e remover redes) e
informações do sistema. Defina a senha uma vez pelo SSH com `painel-senha`.

![Painel web com o Debian e o neofetch](docs/prints/3-debian.png)

Mais prints e como funciona: [docs/painel-web.md](docs/painel-web.md).

### Pelo SSH

```sh
wifi                         # rede, IP e sinal
wifi lista                   # redes salvas
wifi procurar                # redes por perto
wifi adicionar "Rede" "senha"
wifi remover "Rede"
```

Vai trocar de roteador? Adicione a rede nova (pelo painel ou com `wifi adicionar`) **antes** de
desligar a velha. Ele guarda as duas e entra na que estiver disponível.

**Reserve o IP do aparelho no roteador** (reserva de DHCP). Sem tela, se o IP
mudar você vai ter que caçar ele na rede.

## Debian 12 e Python

O sistema do aparelho não tem Python nem gerenciador de pacotes, mas a CPU é
`mipsel`, que o Debian 12 ainda suporta. Dá pra colocar um Debian inteiro em
`/data/debian` (~300 MB) e entrar com `chroot`, sem mexer no sistema dele:

```sh
debian                   # bash do Debian: apt, python3, pip...
debian python3 script.py
```

Como preparar e instalar: [docs/debian.md](docs/debian.md).

## Voltar ao normal

```sh
sh /data/servidor/desinstalar.sh   # pelo SSH, nao precisa do pendrive
```

Ou, sem SSH: pendrive com um arquivo vazio chamado `re509-modo-tv` na raiz,
plugado na hora de ligar, faz ele abrir a interface da TV naquele boot.

## Avisos

- **Faça backup antes de mexer** em qualquer coisa além do que está aqui. Tem
  um script em [ferramentas/backup](ferramentas/backup/fazer_backup.sh) que
  copia a flash inteira pelo SSH, conferindo cada parte.
- **Não abra `/dev/watchdog`.** O driver da ALi reinicia o aparelho no
  instante em que ele é aberto. Perdi três reinícios descobrindo isso, está em
  [docs/problemas.md](docs/problemas.md).
- O Linux dele é de 2017 e roda tudo como root. **Não exponha as portas 2222
  e 8080 pra internet.** O painel é HTTP sem criptografia. Pra acessar de
  fora, use uma VPN.

## Estrutura

```
pendrive/ginga/re509-linux/   app pro pendrive (SSH, comandos, instalador, painel)
painel/                       painel web: servidor em C + página (xterm.js)
pendrive/ginga/sonda/         app de diagnóstico (rede, arquivos, sistema)
ferramentas/dropbear/         como compilar o SSH (Zig + patch)
ferramentas/backup/           backup completo da flash pelo SSH
ferramentas/debian/           gerar e instalar o Debian 12 no /data
ferramentas/simulador/        simulador NCLua pra testar apps no PC
ferramentas/re509-ssh         atalho pra entrar no aparelho
docs/                         hardware, apps Ginga, modo servidor, problemas
```

## Créditos

- [Guga-Tavinho/tavinho-play](https://github.com/Guga-Tavinho/tavinho-play):
  um player de vídeo pro RE510. Foi lendo esse projeto que descobri que dava
  pra rodar app próprio pelo pendrive, sem portal Ginga.
- [Dropbear SSH](https://matt.ucc.asn.au/dropbear/dropbear.html), de Matt
  Johnston (licença MIT, em `pendrive/ginga/re509-linux/source/bin/`).
- [xterm.js](https://xtermjs.org), o terminal do painel (licença MIT, em
  `painel/web/`).

## Licença

MIT, veja [LICENSE](LICENSE). O Dropbear e o xterm.js têm as licenças deles.
