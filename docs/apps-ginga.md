# Apps Ginga pelo pendrive

O portal Ginga desses conversores morreu, mas o aparelho continua abrindo apps
de um pendrive: pasta `ginga/NOME/` na raiz, com um `MANIFEST`, e o app aparece
quando você aperta **GINGA** no controle.

```
ginga/meu-app/
├── MANIFEST        JSON: nome, ícone, ponto de entrada
├── icon.png        ícone (na raiz do app, ao lado do MANIFEST)
└── source/
    ├── main.ncl    NCL que chama o Lua
    └── app.lua
```

Use um `appId` diferente pra cada app (os daqui usam 65590 em diante).

## O que o Lua pode fazer

Testado com o app `sonda`:

| | |
|---|---|
| Tela | `canvas`, 1280x720, fonte `Tiresias` |
| Controle | `event` classe `key`: `CURSOR_UP/DOWN/LEFT/RIGHT`, `ENTER`, `RED`, `GREEN`, `YELLOW`, `BLUE`, números |
| Arquivos | `io.open` lê e grava; o diretório atual é a pasta `source` do app |
| Comandos | `io.popen` funciona, **como root**. `os.execute` não existe |
| Rede | eventos NCLua classe `tcp` e LuaSocket (`socket`, `socket.http`, `ltn12`, `mime`) |
| Código nativo | `package.loadlib` / `.so` MIPS (o tavinho-play usa) |

Sair do app: `event.post('out', {class='ncl', type='presentation', action='stop', label=''})`.

## Pegadinhas

- O evento `start` às vezes chega antes do `event.register`. Os apps daqui
  usam um `event.timer(200, ...)` de segurança.
- No TCP do NCLua, o `disconnect` da conexão anterior chega **atrasado** e
  pode ser confundido com o fim da próxima. Compare `e.connection`.
- O `connection` é um userdata, não um número.
- Imagem baixada: grave com `io.open` e abra com `canvas:new(arquivo)`.
  PNG e JPEG funcionam.

## Testar no computador

`ferramentas/simulador` tem um simulador mínimo de NCLua (canvas falso, timers,
TCP de verdade, LuaSocket). Precisa de `lua5.1` e `lua-socket`; dá pra extrair
os `.deb` sem instalar:

```sh
mkdir lua && cd lua
apt-get download lua5.1 liblua5.1-0 lua-socket
for f in *.deb; do dpkg-deb -x $f x; done
export LUAX=$PWD/x
../ferramentas/simulador/rodar.sh ../pendrive/ginga/re509-linux/source app.lua YELLOW
```

Os argumentos depois do script são teclas apertadas em sequência. Com
`SIM_SEGUNDOS=10` os timers esperam de verdade (bom pra testar servidor).
