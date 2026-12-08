#!/bin/bash
# Compila o Dropbear estatico para o RE509 (MIPS32r2 little-endian, sem FPU).
# Nao precisa de root nem de toolchain instalada: baixa o Zig e usa como compilador.
# Uso: ./compilar.sh [pasta-de-trabalho]   -> gera dropbearmulti ao lado deste script
set -euo pipefail
AQUI=$(cd "$(dirname "$0")" && pwd)
W=${1:-$AQUI/build}
ZIG_VER=0.17.1
ZIG_SHA=3581863e3cbcfd0fce0efc682ce7e9e93da96668a977791d356a26d2a7e9b17a
DB_VER=2026.94
mkdir -p "$W" && cd "$W"

[ -x zig/zig ] || {
  [ -f zig-x86_64-linux-$ZIG_VER.tar.xz ] || curl -fsSLO https://ziglang.org/download/$ZIG_VER/zig-x86_64-linux-$ZIG_VER.tar.xz
  echo "$ZIG_SHA  zig-x86_64-linux-$ZIG_VER.tar.xz" | sha256sum -c
  mkdir -p zig && tar -xJf zig-x86_64-linux-$ZIG_VER.tar.xz -C zig --strip-components=1
}
[ -d dropbear-$DB_VER ] || {
  [ -f dropbear-$DB_VER.tar.bz2 ] || curl -fsSLO https://matt.ucc.asn.au/dropbear/releases/dropbear-$DB_VER.tar.bz2
  [ -f SHA256SUM.asc ] || curl -fsSLO https://matt.ucc.asn.au/dropbear/releases/SHA256SUM.asc
  grep " dropbear-$DB_VER.tar.bz2\$" SHA256SUM.asc | sha256sum -c
  tar -xjf dropbear-$DB_VER.tar.bz2
  patch -d dropbear-$DB_VER -p1 < "$AQUI/permissoes-pastas.patch"
  cp "$AQUI/localoptions.h" dropbear-$DB_VER/
}
export ZIG_GLOBAL_CACHE_DIR=$W/zigcache ZIG_LOCAL_CACHE_DIR=$W/zigcache
for t in cc ar ranlib; do
  sub=$t; [ $t = cc ] && sub="cc -target mipsel-linux-musleabi -mcpu=mips32r2"
  printf '#!/bin/sh\nexec %s %s "$@"\n' "$W/zig/zig" "$sub" > $t.sh; chmod +x $t.sh
done
cd dropbear-$DB_VER
CC=$W/cc.sh AR=$W/ar.sh RANLIB=$W/ranlib.sh CFLAGS=-Os LDFLAGS=-static \
  ./configure --host=mipsel-linux-musl --enable-static --disable-zlib --disable-syslog \
  --disable-wtmp --disable-wtmpx --disable-lastlog --disable-utmp --disable-utmpx \
  --disable-pututline --disable-pututxline > ../configure.log
make -j"$(nproc)" PROGRAMS="dropbear dropbearkey scp dbclient" MULTI=1 STATIC=1 LDFLAGS="-static -s" > ../make.log 2>&1
cp dropbearmulti "$AQUI/dropbearmulti"
file "$AQUI/dropbearmulti"
