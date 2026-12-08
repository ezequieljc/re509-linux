# Debian 12 dentro do aparelho

O sistema do RE509 é um BusyBox de 2017: não tem Python, não tem gerenciador
de pacotes, não tem quase nada. Mas a CPU é MIPS32r2 little-endian, que é
exatamente o que o Debian chama de `mipsel`, e o Debian 12 (bookworm) foi a
última versão lançada pra essa arquitetura. Então dá pra colocar um Debian
inteiro numa pasta do `/data` e entrar nele com `chroot`.

Nada do sistema do aparelho muda. O Debian vive só em `/data/debian` e usa o
mesmo kernel; a interface da TV e o modo servidor continuam iguais.

```sh
debian                    # abre o bash do Debian
apt install htop          # apt normal
python3 meu_script.py
debian python3 -c 'print(1+1)'   # rodar um comando direto, de fora
```

## Ponto flutuante

Eu achava que o chip não tinha FPU, mas um programa compilado com float de
hardware (o que o Debian usa) roda e é 5 vezes mais rápido que o mesmo
programa com float por software. Então ou o chip tem FPU ou o kernel emula
muito bem; na prática, os binários do Debian funcionam.

## Instalação

São dois estágios, porque o aparelho é lento demais pra baixar e conferir
tudo sozinho:

1. **No computador** (Debian/Ubuntu, sem root), baixa os pacotes pra mipsel,
   confere a assinatura do Debian e gera um `.tar.gz` (~110 MB):

   ```sh
   sh ferramentas/debian/preparar.sh
   ```

2. **Manda pro aparelho e instala** (o segundo estágio instala os pacotes lá
   dentro e leva uns bons minutos):

   ```sh
   ssh -p 2222 root@IP 'cat > /data/debian12-mipsel.tar.gz' < debian-re509/debian12-mipsel.tar.gz
   ssh -p 2222 root@IP 'sh -s /data/debian12-mipsel.tar.gz' < ferramentas/debian/instalar-no-aparelho.sh
   ```

   Se cair no meio, rode de novo: ele continua de onde parou.

O comando `debian` já vem com o modo servidor (`/usr/bin/debian`), e o
[painel web](painel-web.md) ganha um botão **Debian** no terminal quando ele
está instalado.

![Debian no painel](prints/3-debian.png)

Vem com: Python 3.11, pip, venv, curl, nano, less, procps, ping, iproute2.

## Relógio

O aparelho não tem bateria nem NTP e acorda em 1970. O `apt` e o HTTPS
recusam data errada, então o comando `debian` acerta a hora pelo cabeçalho
`Date` do servidor do Debian (por HTTP comum) quando vê um ano antigo.

## O que esperar

É um processador de 530 MHz com 112 MB de RAM. Script de automação, bot,
servidor pequeno, coleta de dados: tranquilo. Compilar coisa grande ou
numpy pesado: dá, mas lento. Cada Python aberto come uns 10 MB de RAM.
