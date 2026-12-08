-- Simulador minimo do NCLua para testar apps no notebook.
-- Uso: lua5.1 ginga_sim.lua <pasta-source> <script.lua> [teclas...]
-- canvas = registra chamadas; event = fila com timers; tcp = via python3.
local dir, script = arg[1], arg[2]
local teclas = {}
for i = 3, #arg do teclas[#teclas + 1] = arg[i] end

local fila, timers, agora, handlers = {}, {}, 0, {}
local saida_texto = {}

local Canvas = {}
Canvas.__index = Canvas
local function novoCanvas(w, h) return setmetatable({w = w, h = h}, Canvas) end
function Canvas:attrSize() return self.w, self.h end
function Canvas:attrColor() end
function Canvas:attrFont() end
function Canvas:clear() saida_texto = {} end
function Canvas:drawRect() end
function Canvas:drawText(x, y, t) saida_texto[#saida_texto + 1] = t end
function Canvas:compose() end
function Canvas:flush() end
function Canvas:new(path)
  local f = io.open(path, 'rb'); if not f then error('nao achei ' .. path) end
  local d = f:read('*a'); f:close()
  if d:sub(1, 2) == '\255\216' then return novoCanvas(-1, -1) end -- JPEG: tamanho nao lido
  if d:sub(2, 4) ~= 'PNG' then error('nao e imagem') end
  local function u32(i) local a, b, c, e = d:byte(i, i + 3) return ((a * 256 + b) * 256 + c) * 256 + e end
  return novoCanvas(u32(17), u32(21))
end
canvas = novoCanvas(1280, 720)

local conns, nconn = {}, 0
local function tcpPost(e)
  if e.type == 'connect' then
    nconn = nconn + 1
    conns[nconn] = {host = e.host, port = e.port}
    fila[#fila + 1] = {class = 'tcp', type = 'connect', host = e.host, port = e.port, connection = nconn}
  elseif e.type == 'data' then
    local c = conns[e.connection]
    local tmp = os.tmpname()
    local f = io.open(tmp, 'wb'); f:write(e.value); f:close()
    local p = io.popen(string.format([[python3 -I -c "
import socket,sys
s=socket.create_connection(('%s',%d),5);s.sendall(open('%s','rb').read())
d=b''
while True:
  b=s.recv(65536)
  if not b: break
  d+=b
sys.stdout.buffer.write(d)"]], c.host, c.port, tmp))
    local resp = p:read('*a'); p:close(); os.remove(tmp)
    -- entrega em pedacos, como uma rede real
    for i = 1, #resp, 1400 do
      fila[#fila + 1] = {class = 'tcp', type = 'data', connection = e.connection, value = resp:sub(i, i + 1399)}
    end
    -- o RE509 avisa o fechamento pelo servidor com um 'disconnect' atrasado
    timers[#timers + 1] = {t = agora + 50, f = function()
      fila[#fila + 1] = {class = 'tcp', type = 'disconnect', connection = e.connection}
    end}
  elseif e.type == 'disconnect' then
    conns[e.connection] = nil
  end
end

local eventmod = {
  register = function(h) handlers[#handlers + 1] = h end,
  timer = function(ms, f) timers[#timers + 1] = {t = agora + ms, f = f} end,
  post = function(dst, e)
    if type(dst) == 'table' then e = dst end
    if e.class == 'tcp' then tcpPost(e)
    elseif e.class == 'ncl' and e.action == 'stop' then print('>> app pediu para encerrar'); os.exit(0) end
  end,
  uptime = function() return agora end,
}
package.preload['event'] = function() return eventmod end
-- como no RE509: LuaSocket ja carregado como global 'socket' (se existir aqui)
do local ok, sk = pcall(require, 'socket'); if ok then socket = sk end end
-- SIM_SEGUNDOS=N: tempo real (timers esperam de verdade) por N segundos
local REAL = tonumber(os.getenv('SIM_SEGUNDOS') or '')
local inicioReal = socket and socket.gettime and socket.gettime() or os.time()
local function relogio() return socket and socket.gettime and socket.gettime() or os.time() end
event = eventmod

-- roda de dentro da pasta do app, como o aparelho faz
local ok = os.execute('cd ' .. dir) -- so valida
local chunk = assert(loadfile(dir .. '/' .. script))
local oldopen = io.open
io.open = function(p, m)
  if p:sub(1, 1) ~= '/' then p = dir .. '/' .. p end
  return oldopen(p, m)
end
chunk()
fila[#fila + 1] = {class = 'ncl', type = 'presentation', action = 'start'}

for passo = 1, (REAL and 1e9 or 2000) do
  if REAL and relogio() - inicioReal > REAL then break end
  if #fila > 0 then
    local e = table.remove(fila, 1)
    for _, h in ipairs(handlers) do h(e) end
  elseif #timers > 0 then
    table.sort(timers, function(a, b) return a.t < b.t end)
    local t = table.remove(timers, 1)
    if REAL and socket and socket.sleep and t.t > agora then socket.sleep((t.t - agora) / 1000) end
    agora = t.t
    t.f()
  elseif #teclas > 0 then
    local k = table.remove(teclas, 1)
    fila[#fila + 1] = {class = 'key', type = 'press', key = k}
  else
    break
  end
end
print('==== ultima tela ====')
for _, t in ipairs(saida_texto) do print(t) end
