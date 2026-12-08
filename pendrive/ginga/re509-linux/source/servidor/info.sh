#!/bin/sh
# Informacoes do sistema para o painel web (chave=valor + blocos).
read up _ < /proc/uptime
echo "uptime=${up%.*}"
echo "carga=$(cut -d' ' -f1-3 /proc/loadavg)"
awk '/^MemTotal/ {t=$2} /^MemFree/ {f=$2} /^Buffers/ {b=$2} /^Cached/ {c=$2} END {print "mem_total=" t; print "mem_livre=" f+b+c}' /proc/meminfo
df -k / /data 2>/dev/null | awk 'NR>1 {print "disco_" ($6=="/" ? "raiz" : "data") "=" $3 " " $2}'
echo "kernel=$(uname -r)"
echo "debian=$(cat /data/debian/etc/debian_version 2>/dev/null)"
echo "modo=$(cat /tmp/modo_re509 2>/dev/null)"
echo "temp=$(cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null)"
echo "--- reinicios"
tail -n 10 /data/servidor/reinicios.log 2>/dev/null
echo "--- log"
grep -vE 'Child connection|Pubkey auth|Exit \(root\)|Sending |adding dns|deleting routers|udhcpc \(v|Not backgrounding|SIOCSIWAP' /tmp/servidor.log 2>/dev/null | tail -n 40
