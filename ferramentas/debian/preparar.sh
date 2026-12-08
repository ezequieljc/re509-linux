#!/bin/sh
# Roda NO COMPUTADOR (Debian/Ubuntu, sem precisar de root): baixa o Debian 12
# para MIPS (mipsel) e gera debian12-mipsel.tar.gz pra mandar pro aparelho.
# Precisa de: apt (pra baixar o debootstrap), fakeroot e o keyring do Debian
# (pacote debian-archive-keyring).
#   sh preparar.sh [pasta_de_trabalho]
set -e
W=${1:-./debian-re509}
mkdir -p "$W"; W=$(cd "$W" && pwd)
cd "$W"
[ -d ds ] || { apt download debootstrap && dpkg-deb -x debootstrap_*.deb ds; }
cat > estagio1.sh <<FIM
#!/bin/sh
set -e
export PATH=\$PATH:/usr/sbin:/sbin DEBOOTSTRAP_DIR=$W/ds/usr/share/debootstrap
rm -rf $W/raiz
$W/ds/usr/sbin/debootstrap --foreign --arch=mipsel --variant=minbase \\
  --keyring=/usr/share/keyrings/debian-archive-bookworm-stable.gpg \\
  --include=python3,python3-pip,python3-venv,ca-certificates,nano,less,procps,curl,iproute2,iputils-ping,tzdata \\
  bookworm $W/raiz http://deb.debian.org/debian
tar -C $W/raiz --exclude='./dev/*' --exclude='./proc/*' --exclude='./sys/*' -czf $W/debian12-mipsel.tar.gz .
FIM
fakeroot sh estagio1.sh
ls -la "$W/debian12-mipsel.tar.gz"
echo "Agora mande pro aparelho e rode instalar-no-aparelho.sh (veja docs/debian.md)."
