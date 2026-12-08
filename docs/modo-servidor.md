# Modo servidor

O objetivo: deixar o aparelho num canto, sem tela e sem pendrive, e ele
sempre voltar sozinho com Wi-Fi e SSH.

## O que o instalador muda

| Onde | O quê |
|---|---|
| `/data/servidor/` | pasta nova: SSH, chave, lista de Wi-Fi, vigia, comando `wifi` |
| `/etc/init.d/S45servidor` | arquivo novo: decide o modo e liga o vigia em segundo plano |
| `/etc/init.d/S50appswitch` | **uma linha**: só abre a interface da TV fora do modo servidor |
| `/usr/bin/wifi` | link para `/data/servidor/wifi` |
| `/usr/bin/painel-senha` | link para `/data/servidor/painel-senha` |

O `S50appswitch` original fica em `/data/servidor/original/`.

A linha alterada:

```sh
# antes
/root/start.sh &
# depois
[ "$(cat /tmp/modo_re509 2>/dev/null)" = servidor ] || /root/start.sh &
```

Se o `S45servidor` falhar por qualquer motivo, `/tmp/modo_re509` não existe e
o aparelho abre a interface da TV como sempre. O boot nunca fica esperando o
vigia.

## O vigia (`servidor.sh`)

A cada 20 segundos:

- SSH (Dropbear, porta 2222) caiu → religa
- painel web (porta 8080) caiu → religa (ver [painel-web.md](painel-web.md))
- `wlan0` desligada → liga
- `wpa_supplicant` não está rodando → liga com `/data/servidor/wifi.conf`
- associado mas sem IP → (re)inicia o `udhcpc`

E as proteções:

| Situação | O que acontece |
|---|---|
| Nunca conectou, 10 min depois do boot | abre a interface da TV (pra você arrumar o Wi-Fi pelo menu) |
| Já conectou e o roteador parou de responder por 2 min | reassocia o Wi-Fi |
| ... por 10 min | reinicia o Wi-Fi |
| ... por 20 min | reinicia o aparelho, anota em `/data/servidor/reinicios.log` |
| Kernel panic / oops | reinicia em 10 s (`kernel.panic=10`, `panic_on_oops=1`) |
| Congelamento total sem panic | **não coberto** (o watchdog do chip não é utilizável) |

"Ter rede" é ter IP **e** o roteador responder ping. Se o roteador nunca
respondeu desde o boot (tem roteador que bloqueia ping), vale só o IP.

Log do vigia: `/tmp/servidor.log` (fica na RAM, some no boot).

## Modo TV

- `touch /data/servidor/MODO_TV` → volta a ser conversor em todo boot
- pendrive com arquivo `re509-modo-tv` na raiz → só naquele boot
- automático, sem rede em 10 min → só naquele boot

## Testando sem esperar 20 minutos

O vigia lê `/tmp/teste_limites` na partida e finge que está sem rede se existir
`/tmp/simular_sem_rede`. Os dois ficam no `/tmp`, então somem no reboot que o
próprio teste provoca:

```sh
printf 'LIMITE_RESET_WIFI=40\nLIMITE_REBOOT=80\n' > /tmp/teste_limites
kill $(pidof servidor.sh); /data/servidor/servidor.sh </dev/null >/dev/null 2>&1 &
touch /tmp/simular_sem_rede
# ~40 s: reinicia o Wi-Fi; ~80 s: reinicia o aparelho
```

No meu, o aparelho volta em uns 100 segundos depois de um reboot.
