#!/bin/bash
# Backup completo do RE509 pelo SSH. So LE do aparelho; nada e gravado nele.
# Cada imagem: lida 1x para o notebook (sha256 do fluxo) e 1x so para sha256 no aparelho.
set -u -o pipefail
S="${RE509_SSH:-$(dirname "$0")/../re509-ssh}"
D="${1:-backup-re509}/$(date +%Y-%m-%d_%H%M)"
mkdir -p "$D"; cd "$D" || exit 1
log() { echo "$(date +%T) $*" | tee -a backup.log; }

pegar() { # nome  comando-no-aparelho
  local nome=$1 cmd=$2
  log "lendo $nome ..."
  local t0=$SECONDS
  local h1
  h1=$("$S" -o BatchMode=yes "$cmd" | tee >(zstd -q -T0 -10 -o "$nome.zst") | sha256sum | cut -d' ' -f1) || { log "ERRO lendo $nome"; return 1; }
  sleep 1
  local h2
  h2=$("$S" -o BatchMode=yes "$cmd | sha256sum" | cut -d' ' -f1)
  local tam; tam=$(zstd -lv "$nome.zst" 2>/dev/null | awk '/Decompressed Size/ {print $3,$4}')
  if [ "$h1" = "$h2" ]; then
    echo "$h1  $nome" >> SHA256SUMS
    log "OK $nome ($tam, $((SECONDS-t0))s) sha256=$h1"
  else
    log "DIFERENTE $nome: notebook=$h1 aparelho=$h2"; echo "$nome" >> FALHAS
  fi
}

log "destino $D"
"$S" -o BatchMode=yes 'cat /proc/mtd; echo; cat /proc/cmdline; echo; ubinfo -a; echo; mtdinfo -a; echo; cat /proc/cpuinfo; cat /proc/meminfo; uname -a; df; cat /proc/mounts; lsusb; cat /proc/bus/input/devices' > info.txt 2>&1
for n in 0 1 2 3; do
  pegar "mtd${n}_oob.bin" "nanddump -q --bb=dumpbad -o /dev/mtd$n"
done
for n in 0 1 2 3 4 5; do
  pegar "mtd${n}.bin" "nanddump -q --bb=padbad /dev/mtd$n"
done
pegar "mtd7_sflash.bin" "cat /dev/mtd7"
pegar "ubi0_0_rootfs.ubifs" "cat /dev/ubi0_0"
pegar "ubi5_0_userfs1.ubifs" "cat /dev/ubi5_0"
log "arquivos (tar) ..."
"$S" -o BatchMode=yes 'cd / && tar -cf - $(ls / | grep -vE "^(proc|sys|dev|tmp|mnt|data|update)$")' | zstd -q -T0 -10 -o rootfs_arquivos.tar.zst && log "OK rootfs_arquivos.tar.zst"
"$S" -o BatchMode=yes 'cd / && tar -cf - data update' | zstd -q -T0 -10 -o data_update_arquivos.tar.zst && log "OK data_update_arquivos.tar.zst"
log "FIM. $(ls | wc -l) arquivos, $(du -sh . | cut -f1). Falhas: $(cat FALHAS 2>/dev/null | tr '\n' ' ')"
