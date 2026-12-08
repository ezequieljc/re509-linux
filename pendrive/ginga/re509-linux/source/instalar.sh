#!/bin/sh
# Instala o "modo servidor" no RE509: SSH (porta 2222) e Wi-Fi sobem sozinhos no boot.
# Roda pelo app RE509 Linux (botao AZUL) ou por SSH:  sh instalar.sh
# Confere tudo ANTES de gravar. Pode rodar de novo sem problema.
# RAIZ=/algum/dir sh instalar.sh  -> instala dentro de outro diretorio (teste).
ORIGEM=$(cd "$(dirname "$0")" && pwd)
RAIZ=${RAIZ:-}
D=$RAIZ/data/servidor
S50=$RAIZ/etc/init.d/S50appswitch
erro() { echo "ERRO: $*"; exit 1; }

echo "== conferindo"
[ "$(id -u)" = 0 ] || erro "precisa rodar como root"
[ -f "$S50" ] || erro "nao achei $S50 (firmware diferente do esperado)"
if grep -q modo_re509 "$S50"; then echo "S50appswitch ja modificado (reinstalacao)"
elif grep -qx "/root/start.sh &" "$S50"; then echo "S50appswitch original encontrado"
else erro "S50appswitch diferente do esperado; nada foi alterado"; fi
grep -qE '^(ssh-ed25519|ssh-rsa|ecdsa-sha2)' "$ORIGEM/ssh/authorized_keys" 2>/dev/null \
  || erro "coloque sua chave publica em ssh/authorized_keys (veja o README)"
[ -x "$ORIGEM/bin/dropbearmulti" ] || chmod 755 "$ORIGEM/bin/dropbearmulti" 2>/dev/null
[ -s "$ORIGEM/bin/dropbearmulti" ] || erro "faltando bin/dropbearmulti"

# rede Wi-Fi: wifi.txt do pendrive > lista ja instalada > rede configurada no menu da TV
WIFI_ORIGEM=""
if [ -s "$ORIGEM/../wifi.txt" ]; then WIFI_ORIGEM=txt
elif [ -s "$D/wifi.conf" ]; then WIFI_ORIGEM=manter
elif grep -q 'ssid=' /root/wpa_supplicant.conf 2>/dev/null; then WIFI_ORIGEM=menu
else erro "nenhuma rede Wi-Fi: configure no menu da TV ou crie wifi.txt (veja o README)"; fi
echo "Wi-Fi: origem=$WIFI_ORIGEM"

echo "== gravando"
set -e
mkdir -p "$D/bin" "$D/ssh" "$D/original" "$RAIZ/usr/bin"
cp "$ORIGEM/servidor/servidor.sh" "$ORIGEM/servidor/S45servidor" "$ORIGEM/servidor/wifi" "$ORIGEM/servidor/LEIA-ME" \
   "$ORIGEM/servidor/info.sh" "$ORIGEM/servidor/painel-senha" "$ORIGEM/servidor/debian" "$ORIGEM/desinstalar.sh" "$D/"
chmod 755 "$D/servidor.sh" "$D/S45servidor" "$D/wifi" "$D/info.sh" "$D/painel-senha" "$D/debian" "$D/desinstalar.sh"
ln -sf /data/servidor/debian "$RAIZ/usr/bin/debian"
# painel web (opcional: so se o binario estiver no pendrive)
if [ -s "$ORIGEM/bin/painel" ]; then
  cp "$ORIGEM/bin/painel" "$D/bin/painel"; chmod 755 "$D/bin/painel"
  mkdir -p "$D/web"; cp "$ORIGEM/web/"* "$D/web/"
  ln -sf /data/servidor/painel-senha "$RAIZ/usr/bin/painel-senha"
fi
cp "$ORIGEM/bin/dropbearmulti" "$D/bin/dropbearmulti"; chmod 755 "$D/bin/dropbearmulti"
for n in dropbear dropbearkey scp dbclient; do ln -sf dropbearmulti "$D/bin/$n"; done
cp "$ORIGEM/ssh/authorized_keys" "$D/ssh/authorized_keys"; chmod 600 "$D/ssh/authorized_keys"
if [ ! -s "$D/ssh/hostkey" ]; then
  if [ -s "$ORIGEM/ssh/hostkey" ]; then cp "$ORIGEM/ssh/hostkey" "$D/ssh/hostkey"
  else "$D/bin/dropbearkey" -t ed25519 -f "$D/ssh/hostkey" >/dev/null 2>&1; fi
  chmod 600 "$D/ssh/hostkey"
fi
case $WIFI_ORIGEM in
  txt)
    printf 'ctrl_interface=/var/run/wpa_supplicant\n' > "$D/wifi.conf"
    rede=""
    while IFS= read -r linha || [ -n "$linha" ]; do
      linha=$(printf '%s' "$linha" | tr -d '\r')
      case "$linha" in
        rede=*) rede=${linha#rede=} ;;
        senha=*) [ -n "$rede" ] && wpa_passphrase "$rede" "${linha#senha=}" | grep -v '^[[:space:]]*#psk=' >> "$D/wifi.conf"; rede="" ;;
      esac
    done < "$ORIGEM/../wifi.txt"
    grep -q 'ssid=' "$D/wifi.conf" || { echo "ERRO: wifi.txt sem rede valida"; exit 1; } ;;
  menu) cp /root/wpa_supplicant.conf "$D/wifi.conf" ;;
esac
chmod 600 "$D/wifi.conf"
[ -f "$D/original/S50appswitch" ] || cp -p "$S50" "$D/original/S50appswitch"
cp "$D/S45servidor" "$RAIZ/etc/init.d/S45servidor"; chmod 755 "$RAIZ/etc/init.d/S45servidor"
grep -q modo_re509 "$S50" || sed -i 's|^/root/start.sh &$|[ "$(cat /tmp/modo_re509 2>/dev/null)" = servidor ] \|\| /root/start.sh \&|' "$S50"
ln -sf /data/servidor/wifi "$RAIZ/usr/bin/wifi"
sync
echo "redes salvas: $(sed -n 's/^[[:space:]]*ssid="\(.*\)"$/\1/p' "$D/wifi.conf" | tr '\n' ' ')"
echo "digital SSH: $("$D/bin/dropbearkey" -y -f "$D/ssh/hostkey" 2>/dev/null | grep -i fingerprint)"
[ -s "$D/web.senha" ] || [ ! -s "$D/bin/painel" ] || echo "Painel web: defina a senha com  painel-senha  (pelo SSH) antes de usar."
echo "INSTALADO. Reinicie o aparelho (tire da tomada) para entrar no modo servidor."
