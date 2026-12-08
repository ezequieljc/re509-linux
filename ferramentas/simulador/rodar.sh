#!/bin/sh
# Roda um app NCLua no simulador. Uso: rodar.sh <pasta source> <script.lua> [teclas]
# Precisa de lua5.1 + lua-socket extraidos em $LUAX (apt-get download + dpkg-deb -x, sem root).
LUAX=${LUAX:?defina LUAX com a pasta onde extraiu lua5.1 e lua-socket (veja docs/apps-ginga.md)}
export LD_LIBRARY_PATH=$LUAX/usr/lib/x86_64-linux-gnu
export LUA_PATH="$LUAX/usr/share/lua/5.1/?.lua;;"
export LUA_CPATH="$LUAX/usr/lib/x86_64-linux-gnu/lua/5.1/?.so;;"
SIM=$(cd "$(dirname "$0")" && pwd)/ginga_sim.lua
cd "$1" && shift && exec "$LUAX/usr/bin/lua5.1" "$SIM" . "$@"
