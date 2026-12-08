#!/bin/sh
# Compila o painel pro RE509 (MIPS, estatico) e monta a pasta web do pendrive.
# Precisa do Zig (https://ziglang.org); passe o caminho em ZIG se nao estiver no PATH.
#   ./compilar.sh
set -e
cd "$(dirname "$0")"
ZIG=${ZIG:-zig}
DEST=../pendrive/ginga/re509-linux/source

"$ZIG" cc -target mipsel-linux-musleabi -mcpu=mips32r2 -Os -Wall -static -s \
  -o "$DEST/bin/painel" painel.c
echo "binario: $DEST/bin/painel ($(wc -c < "$DEST/bin/painel") bytes)"

# xterm.js: baixe @xterm/xterm e @xterm/addon-fit do npm e coloque em web/
# (xterm.js, xterm.css, addon-fit.js). Ja vem junto neste repositorio.
mkdir -p "$DEST/web"
rm -f "$DEST/web/"*
cp web/* "$DEST/web/"
for f in "$DEST/web/"*.js "$DEST/web/"*.css "$DEST/web/"*.html "$DEST/web/"*.svg; do
  gzip -9 -n -k -f "$f"
done
echo "web: $(du -sh "$DEST/web" | cut -f1)"
