# O que deu errado no caminho

## O watchdog reinicia o aparelho na hora

O chip tem `/dev/watchdog` e eu queria usar pra reiniciar sozinho se travasse.
Abrir o dispositivo **reinicia o aparelho no mesmo instante**. Testei com o
`watchdog` do BusyBox e com um programa meu que configurava o tempo logo depois
do `open()` e gravava cada passo na flash com `fsync`. O log parou em "antes do
open". Não sobra nem um microssegundo pra configurar. Sem o fonte do driver não
tem o que fazer, por isso o modo servidor usa `kernel.panic` e o vigia no lugar.

## Dropbear recusava a chave

O Dropbear confere as permissões de cada pasta do caminho até o
`authorized_keys`. No pendrive (FAT32) e no `/tmp` todo mundo pode escrever, e
ele recusa sem dar erro claro. O
[patch](../ferramentas/dropbear/permissoes-pastas.patch) desliga só essa
conferência. A chave continua obrigatória.

## Dropbear e o re-exec

Versões novas do Dropbear se reexecutam a cada conexão (`fexecve`). No QEMU
isso falha, e não vi vantagem em arriscar no kernel 3.12, então está desligado
no `localoptions.h` (`DROPBEAR_REEXEC 0`).

## O Wi-Fi caía junto com a interface

O `/root/start.sh` mata o `wpa_supplicant` toda vez que a interface da TV
reinicia, e o watchdog da EITV reinicia a interface se ela engasgar 10 s. Pra
um servidor isso é péssimo. Foi o motivo de o modo servidor não abrir a
interface.

## Ler `/proc/kallsyms` trava a sessão

Num processador de 530 MHz, `grep` no `/proc/kallsyms` levou mais de 2 minutos.
Não é travamento, é só lento.

## Backup e SSH ao mesmo tempo

Durante o backup (leitura da flash + criptografia do SSH) o processador fica no
talo e novas conexões SSH podem dar timeout. Espere terminar.
