#!/bin/sh
# Volta o RE509 ao normal (interface da TV no boot). Por SSH:  sh /data/servidor/desinstalar.sh
# Mantem /data/servidor e /data/debian (apague a mao se quiser: rm -rf /data/servidor /data/debian).
RAIZ=${RAIZ:-}
D=$RAIZ/data/servidor
[ -f "$D/original/S50appswitch" ] || { echo "ERRO: nao achei o S50appswitch original em $D/original"; exit 1; }
cp -p "$D/original/S50appswitch" "$RAIZ/etc/init.d/S50appswitch"
rm -f "$RAIZ/etc/init.d/S45servidor" "$RAIZ/usr/bin/wifi" "$RAIZ/usr/bin/painel-senha" "$RAIZ/usr/bin/debian"
sync
echo "DESINSTALADO. No proximo boot o aparelho volta a ser so conversor de TV."
