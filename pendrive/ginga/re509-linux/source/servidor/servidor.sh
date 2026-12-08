#!/bin/sh
# RE509 - vigia do modo servidor. Iniciado por /etc/init.d/S45servidor.
# A cada 20 s: mantem o SSH (porta 2222) e, no modo servidor, o Wi-Fi.
# Se em 10 min apos o boot nunca conectar, liga a interface da TV (fallback).
# Se ja conectou e perder a rede: 10 min -> reinicia o Wi-Fi; 20 min -> reinicia o aparelho.
B=/data/servidor
LOG=/tmp/servidor.log
CONF=$B/wifi.conf
CTRL=/var/run/wpa_supplicant
log() { echo "$(date '+%d/%m %H:%M:%S') $*" >> $LOG; }
agora() { cut -d. -f1 /proc/uptime; }

MODO=$(cat /tmp/modo_re509 2>/dev/null); [ -n "$MODO" ] || MODO=tv
log "vigia iniciado, modo=$MODO (panic=$(cat /proc/sys/kernel/panic))"
ja_conectou=0
sem_ip=0
reset_feito=0
ultimo_ok=$(agora)
LIMITE_RESET_WIFI=600
LIMITE_REBOOT=1200
# testes: /tmp/teste_limites pode redefinir os limites (some ao reiniciar)
[ -f /tmp/teste_limites ] && . /tmp/teste_limites
REINICIOS=$B/reinicios.log

ssh_vivo() { [ -f /tmp/servidor_ssh.pid ] && kill -0 "$(cat /tmp/servidor_ssh.pid)" 2>/dev/null; }
ssh_iniciar() {
  log "ligando SSH"
  "$B/bin/dropbear" -F -r "$B/ssh/hostkey" -D "$B/ssh" -p 2222 -P /tmp/servidor_ssh.pid </dev/null >>$LOG 2>&1 &
}

tem_ip() { [ -f /tmp/simular_sem_rede ] && return 1; ip -4 addr show wlan0 2>/dev/null | grep -q 'inet '; }
wpa_estado() { wpa_cli -i wlan0 -p $CTRL status 2>/dev/null | sed -n 's/^wpa_state=//p'; }
wifi_cuidar() {
  [ -d /sys/class/net/wlan0 ] || { log "sem wlan0 (adaptador Wi-Fi?)"; return; }
  ip link show wlan0 2>/dev/null | grep -q '<.*UP' || ifconfig wlan0 up
  if ! pidof wpa_supplicant >/dev/null; then
    log "ligando wpa_supplicant"
    ifconfig wlan0 up
    wpa_supplicant -B -Dwext -i wlan0 -c "$CONF" >>$LOG 2>&1
    sleep 3
  fi
  if [ "$(wpa_estado)" = COMPLETED ]; then
    if ! pidof udhcpc >/dev/null; then
      log "associado a $(wpa_cli -i wlan0 -p $CTRL status 2>/dev/null | sed -n 's/^ssid=//p'); pedindo IP"
      udhcpc -i wlan0 -b -t 5 -T 5 >>$LOG 2>&1
    elif ! tem_ip; then
      sem_ip=$((sem_ip + 1))
      if [ "$sem_ip" -ge 3 ]; then log "sem IP ha 1 min: reiniciando udhcpc"; killall udhcpc; sem_ip=0; fi
    fi
  fi
  if tem_ip; then
    [ "$ja_conectou" = 1 ] || log "conectado: $(ip -4 addr show wlan0 | sed -n 's/.*inet \([0-9.]*\).*/\1/p')"
    ja_conectou=1; sem_ip=0
  fi
}

sem_rede_cuidar() {
  if tem_ip; then ultimo_ok=$(agora); reset_feito=0; return; fi
  [ "$ja_conectou" = 1 ] || return
  sem=$(( $(agora) - ultimo_ok ))
  if [ "$sem" -ge "$LIMITE_REBOOT" ]; then
    log "sem rede ha ${sem}s: REINICIANDO o aparelho"
    echo "reinicio por falta de rede: ${sem}s sem rede, uptime $(agora)s, $(date)" >> $REINICIOS
    tail -n 50 $REINICIOS > $REINICIOS.tmp && mv $REINICIOS.tmp $REINICIOS
    sync; reboot; sleep 120
  elif [ "$sem" -ge "$LIMITE_RESET_WIFI" ] && [ "$reset_feito" = 0 ]; then
    log "sem rede ha ${sem}s: reiniciando o Wi-Fi"
    killall udhcpc wpa_supplicant 2>/dev/null
    ifconfig wlan0 down; sleep 2; ifconfig wlan0 up
    reset_feito=1
  fi
}

ir_para_tv() {
  log "FALLBACK: sem rede em 10 min, ligando a interface da TV neste boot"
  killall udhcpc wpa_supplicant 2>/dev/null
  MODO=tv; echo tv > /tmp/modo_re509
  /root/start.sh </dev/null >/dev/null 2>&1 &
}

# sinal de vida para outros scripts
while :; do
  ssh_vivo || ssh_iniciar
  if [ "$MODO" = servidor ]; then
    wifi_cuidar
    sem_rede_cuidar
    if [ "$ja_conectou" = 0 ] && [ "$(agora)" -gt 600 ]; then ir_para_tv; fi
  fi
  # log nao cresce para sempre (fica na RAM)
  [ "$(wc -c < $LOG)" -gt 200000 ] && tail -c 100000 $LOG > $LOG.tmp && mv $LOG.tmp $LOG
  date +%s > /tmp/servidor_vivo
  sleep 20
done
