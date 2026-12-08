# Hardware e sistema do RE509

Tudo aqui foi levantado no meu aparelho (hardware 1.4.4, firmware 3.4.1) pelo
SSH, só lendo. O app `sonda` do pendrive mostra boa parte disso na tela.

## Processador e memória

- SoC **ALi M3921** (`/proc/cpuinfo` mostra "ALi M36"), núcleo **MIPS 24KEc**,
  ~530 BogoMIPS, little-endian.
- **Ponto flutuante funciona com hard-float.** O `/proc/cpuinfo` diz
  `FPU V0.0` e eu achava que não tinha FPU, mas um teste com `sqrt` em laço
  compilado com hard-float rodou certo e 5x mais rápido que com soft-float.
  É o que permite rodar os binários do Debian ([debian.md](debian.md)). O
  Dropbear e o painel são soft-float (`mipsel-linux-musleabi`) e não ligam pra
  isso.
- O bootloader passa `mem=256M`, mas o Linux só vê **112 MB**: o resto fica
  com vídeo e o coprocessador.
- De fábrica sobram ~42 MB livres. A interface da TV (`EitvUI` +
  `EitvNclServer`) come uns 35 MB.

## Flash

NAND de 2 GB (`ali_nand`) e um chip NOR SPI de 4 MB.

| mtd | Nome | Tamanho | Uso |
|---|---|---|---|
| mtd0 | PMI | 1 MB | tabela de boot do chip |
| mtd1 | bootmedia | 8 MB | logo de boot |
| mtd2 | see | 8 MB | firmware do coprocessador (vídeo/segurança) |
| mtd3 | kernel | 16 MB | kernel |
| mtd4 | rootfs | 288 MB | UBI, montado em `/` (**rw**, 141 MB livres) |
| mtd5 | userfs1 | 112 MB | UBI, `/update` |
| mtd6 | userfs2 | 1,5 GB | UBI, `/data`, quase vazio |
| mtd7 | sflash | 4 MB | NOR, bootloader e variáveis (`fw_printenv`) |

O `/` é gravável e persiste. Ou seja: dá pra mudar o sistema sem regravar
firmware, e dá pra estragar também. Faça backup antes
([ferramentas/backup](../ferramentas/backup/fazer_backup.sh)).

As ferramentas de flash já vêm no aparelho: `nanddump`, `nandwrite`,
`flash_erase`, `ubinfo`, `ubiupdatevol`, `flashcp`.

## Boot

```
kernel -> busybox init (/etc/inittab) -> /etc/init.d/rcS -> S??* em ordem
  S00mnt-data.ubi    monta /data
  S00mnt-update.ubi  monta /update
  S10mdev            hotplug (monta pendrive em /mnt/usb)
  S50appswitch       chama /root/start.sh em segundo plano
```

`/root/start.sh` é um laço infinito: mata `wpa_supplicant` e `udhcpc`, liga o
`/root/eitv_watchdog.sh` e abre a `EitvUI`. O watchdog da EITV mata a interface
se ela não atualizar `/tmp/ping` em 10 s, e aí o laço recomeça, derrubando o
Wi-Fi junto. Quem conecta o Wi-Fi é a própria interface, com uma rede só, em
`/root/wpa_supplicant.conf`. Por isso o modo servidor tira a interface da jogada.

Tem um shell root na serial (`ttyS0::respawn:-/bin/sh`), se você abrir a caixa.

## Kernel

- Linux 3.12.20 (`3.12.20S3921`), compilado em 2017, sem `/proc/config.gz`.
- USB: `usbhid`, `hid-generic`, `usb-storage`, `cdc_acm`, `usbserial`.
- Wi-Fi USB: `r8188eu`, `rtl8192cu`, `rt2800usb`, `rt73usb`, `rt2500usb`.
- Entrada: `evdev` e `uinput` (teclado e mouse USB são reconhecidos).
- **Sem Bluetooth.** Um combo teclado/mouse 2,4 GHz com receptor USB funciona,
  porque aparece como USB comum.
- Framebuffer: `fb0` 852x960, `fb1` 1280x720 32 bits (camada gráfica), `fb2`
  1920x1080 8 bits.
- `/dev/watchdog` existe mas **não use** (ver [problemas](problemas.md)).

## BusyBox

1.22.1, com `ash`, `vi`, `wget`, `crond`, `tar`, `xz`, `ifconfig`, `ip`,
`udhcpc`, `udhcpd`, `telnet`, `tftp`, `nslookup`, `netstat`, `top` e mais.
Não tem `ntpd`: o relógio começa em 1970 a cada boot.

## Ginga

Middleware da EITV em `/EITV`, NCLua com Lua 5.1. Os apps rodam como **root**,
com `io.popen` liberado. Detalhes em [apps-ginga.md](apps-ginga.md).
