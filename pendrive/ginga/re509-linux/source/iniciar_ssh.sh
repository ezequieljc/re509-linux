#!/bin/sh
# Liga o SSH (Dropbear) do pendrive. Roda a partir da pasta source do app.
# Nada e gravado no aparelho: tudo vai para /tmp (memoria) e some ao desligar.
APP=$(pwd)
R=${R:-/tmp/re509ssh}
PORTA=${PORTA:-2222}
mkdir -p "$R/auth"
grep -qE '^(ssh-ed25519|ssh-rsa|ecdsa-sha2)' "$APP/ssh/authorized_keys" 2>/dev/null || { echo "ERRO coloque sua chave publica em ssh/authorized_keys"; exit 1; }
echo "PASSWD $(grep '^root:' /etc/passwd 2>&1)"
echo "IP $(ifconfig 2>/dev/null | grep 'inet addr' | grep -v '127.0.0.1' | sed 's/.*inet addr:\([0-9.]*\).*/\1/' | tr '\n' ' ')"
if [ -f "$R/pid" ] && kill -0 "$(cat "$R/pid")" 2>/dev/null; then
  echo "JA_RODANDO pid $(cat "$R/pid")"
  exit 0
fi
cp "$APP/bin/dropbearmulti" "$R/dropbearmulti" && chmod 755 "$R/dropbearmulti" || { echo "ERRO ao copiar o binario"; exit 1; }
for n in dropbear dropbearkey scp dbclient; do ln -sf "$R/dropbearmulti" "$R/$n"; done
cp "$APP/ssh/authorized_keys" "$R/auth/authorized_keys"
chmod 700 "$R/auth"; chmod 600 "$R/auth/authorized_keys"
if [ -s "$APP/ssh/hostkey" ]; then
  cp "$APP/ssh/hostkey" "$R/hostkey"
else
  "$R/dropbearkey" -t ed25519 -f "$R/hostkey" > "$R/keygen.log" 2>&1 || { echo "ERRO dropbearkey"; cat "$R/keygen.log"; exit 1; }
  cp "$R/hostkey" "$APP/ssh/hostkey"
fi
echo "DIGITAL $("$R/dropbearkey" -y -f "$R/hostkey" 2>&1 | grep -i fingerprint)"
rm -f "$R/pid"
if command -v setsid >/dev/null 2>&1; then INICIO=setsid; else INICIO=nohup; fi
$INICIO "$R/dropbear" -F -r "$R/hostkey" -D "$R/auth" -p "$PORTA" -P "$R/pid" < /dev/null > "$R/log" 2>&1 &
echo $! > "$R/pid.shell"
sleep 2
if [ -f "$R/pid" ] && kill -0 "$(cat "$R/pid")" 2>/dev/null; then
  echo "OK pid $(cat "$R/pid") porta $PORTA"
elif kill -0 "$(cat "$R/pid.shell")" 2>/dev/null; then
  echo "OK pid $(cat "$R/pid.shell") porta $PORTA"
else
  echo "FALHOU"
  cat "$R/log"
fi
