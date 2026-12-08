#!/bin/sh
# Roda NO APARELHO: instala o Debian 12 preparado por preparar.sh em /data/debian.
#   sh instalar-no-aparelho.sh /caminho/debian12-mipsel.tar.gz
# Demora (o segundo estagio instala ~150 pacotes num MIPS de 530 MHz).
# Log em /data/debian-instalacao.log
set -e
PACOTE=$1
R=/data/debian
LOG=/data/debian-instalacao.log
[ "$(id -u)" = 0 ] || { echo "precisa ser root"; exit 1; }

if [ ! -x "$R/debootstrap/debootstrap" ] && [ ! -x "$R/bin/bash" ]; then
  [ -s "$PACOTE" ] || { echo "uso: $0 debian12-mipsel.tar.gz"; exit 1; }
  echo "extraindo em $R..."
  mkdir -p "$R"
  tar -xzf "$PACOTE" -C "$R"
  sync
fi

if [ -x "$R/debootstrap/debootstrap" ]; then
  montado() { grep -q " $1 " /proc/mounts; }
  montado "$R/proc"    || mount -t proc proc "$R/proc"
  montado "$R/sys"     || mount -t sysfs sysfs "$R/sys"
  montado "$R/dev"     || mount -o bind /dev "$R/dev"
  montado "$R/dev/pts" || mount -o bind /dev/pts "$R/dev/pts"
  echo "segundo estagio (log em $LOG)..."
  chroot "$R" /usr/bin/env -i HOME=/root PATH=/usr/sbin:/usr/bin:/sbin:/bin \
    /debootstrap/debootstrap --second-stage >>"$LOG" 2>&1
fi

# Ajustes do Debian para viver dentro do aparelho
cat > "$R/etc/apt/sources.list" <<'EOF'
deb http://deb.debian.org/debian bookworm main
deb http://deb.debian.org/debian bookworm-updates main
deb http://security.debian.org/debian-security bookworm-security main
EOF
# sem cache de traducoes e sem recomendados: economiza flash e RAM
cat > "$R/etc/apt/apt.conf.d/90re509" <<'EOF'
APT::Install-Recommends "false";
Acquire::Languages "none";
EOF
echo re509 > "$R/etc/hostname"
grep -q re509-debian "$R/root/.bashrc" 2>/dev/null || cat >> "$R/root/.bashrc" <<'EOF'
# re509-debian
PS1='\[\e[1;31m\]debian\[\e[0m\]@re509:\w\$ '
alias ls='ls --color=auto'
EOF
rm -f "$R/var/cache/apt/archives/"*.deb
sync
echo "DEBIAN PRONTO em $R ($(du -sh "$R" | cut -f1)). Entre com: debian"
