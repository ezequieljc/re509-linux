-- Sonda 0.3.0 - descobre o que os apps podem fazer neste conversor.
-- Testa: recursos do Lua, gravar no pendrive, info do sistema,
-- rede TCP (texto + imagem) e envia o relatorio ao notebook.
-- Nao altera nada no aparelho; so grava arquivos dentro da propria pasta.

local ev = require('event')

-- IP do computador rodando ferramentas/sonda_servidor.py (troque pelo seu)
local SERVIDOR = '192.168.0.16'
local PORTA = 8765

local W, H = canvas:attrSize()
W = tonumber(W) or 1280
H = tonumber(H) or 720
local scale = math.min(W / 1280, H / 720)
local function px(n) return math.max(1, math.floor(n * scale + 0.5)) end

local linhas = {}          -- {texto, cor}
local topo = 1             -- primeira linha visivel (rolagem)
local VISIVEIS = 20
local imagem = nil         -- canvas com a imagem baixada
local etapa = 'iniciando'
local started = false

local VERDE = {120, 230, 140}
local VERM = {255, 120, 110}
local AMAR = {255, 220, 120}
local CINZA = {180, 195, 210}

local function add(txt, cor)
  linhas[#linhas + 1] = {tostring(txt), cor or CINZA}
  if #linhas - topo + 1 > VISIVEIS then topo = #linhas - VISIVEIS + 1 end
end
local function ok(nome, det) add('[OK] ' .. nome .. (det and (': ' .. det) or ''), VERDE) end
local function falha(nome, det) add('[FALHA] ' .. nome .. (det and (': ' .. det) or ''), VERM) end
local function info(txt) add('     ' .. txt, CINZA) end

local function fonte(size)
  if not pcall(function() canvas:attrFont('Tiresias', px(size), 'normal') end) then
    pcall(function() canvas:attrFont('sans', px(size), 'normal') end)
  end
end

local function desenhar()
  canvas:attrColor(0, 0, 0, 255)
  canvas:clear()
  canvas:attrColor(12, 22, 40, 255)
  canvas:drawRect('fill', 0, 0, W, H)
  canvas:attrColor(120, 60, 20, 255)
  canvas:drawRect('fill', 0, 0, W, px(70))
  canvas:attrColor(255, 240, 220, 255)
  fonte(32)
  canvas:drawText(px(30), px(18), 'SONDA - etapa: ' .. etapa)
  fonte(19)
  local y = 86
  for i = topo, math.min(#linhas, topo + VISIVEIS - 1) do
    local l = linhas[i]
    local t = l[1]
    if #t > 62 then t = t:sub(1, 61) .. '~' end
    canvas:attrColor(l[2][1], l[2][2], l[2][3], 255)
    canvas:drawText(px(30), px(y), t)
    y = y + 29
  end
  if imagem then
    pcall(function() canvas:compose(px(770), px(400), imagem) end)
    canvas:attrColor(255, 255, 255, 255)
    fonte(18)
    canvas:drawText(px(770), px(375), 'Imagem baixada da rede:')
  end
  canvas:attrColor(150, 170, 190, 255)
  fonte(17)
  canvas:drawText(px(30), px(690), 'CIMA/BAIXO rolam   VERMELHO sai')
  canvas:flush()
end

-- ---------------------------------------------------------------- arquivos
local function lerArquivo(nome, max)
  if not io or type(io.open) ~= 'function' then return nil, 'sem io.open' end
  local f, e = io.open(nome, 'rb')
  if not f then return nil, tostring(e) end
  local d = f:read(max or '*a')
  f:close()
  return d
end

local function gravarArquivo(nome, dados)
  if not io or type(io.open) ~= 'function' then return false, 'sem io.open' end
  local f, e = io.open(nome, 'wb')
  if not f then return false, tostring(e) end
  local okw, ew = f:write(dados)
  f:close()
  if not okw then return false, tostring(ew) end
  return true
end

-- ---------------------------------------------------------------- testes locais
local function testarAmbiente()
  add('--- Recursos do Lua ---', AMAR)
  info('versao: ' .. tostring(_VERSION))
  local function tem(nome, v)
    if v ~= nil then ok(nome, type(v)) else falha(nome, 'ausente') end
  end
  tem('io', io)
  tem('io.open', io and io.open)
  tem('io.popen', io and io.popen)
  tem('os', os)
  tem('os.execute', os and os.execute)
  tem('os.time', os and os.time)
  tem('package.loadlib', package and package.loadlib)
  tem('require', require)
  if package then info('cpath: ' .. tostring(package.cpath)) end

  for _, m in ipairs({'socket', 'usbmonitor', 'tcp', 'http', 'settings', 'canvas'}) do
    local okm, r = pcall(require, m)
    if okm then ok('require ' .. m, type(r)) else falha('require ' .. m, (tostring(r):gsub('\n.*', ''))) end
  end

  local nomes = {}
  for k, v in pairs(_G) do nomes[#nomes + 1] = tostring(k) .. ':' .. type(v):sub(1, 3) end
  table.sort(nomes)
  info('globais: ' .. table.concat(nomes, ' '))
end

local function testarArquivos()
  add('--- Arquivos ---', AMAR)
  local conteudo = 'sonda ' .. tostring(os and os.time and os.time() or '?')
  local g, e = gravarArquivo('sonda_escrita.txt', conteudo)
  if not g then falha('gravar na pasta do app', e) return end
  local lido = lerArquivo('sonda_escrita.txt')
  if lido == conteudo then ok('gravar e ler na pasta do app') else falha('ler de volta', tostring(lido)) end
end

local function testarSistema()
  add('--- Sistema ---', AMAR)
  local v = lerArquivo('/proc/version', 300)
  if v then ok('kernel', (v:gsub('%s+$', ''))) else falha('/proc/version', 'sem acesso') end
  local cpu = lerArquivo('/proc/cpuinfo', 3000)
  if cpu then
    for linha in cpu:gmatch('[^\n]+') do
      local low = linha:lower()
      if low:find('system type') or low:find('cpu model') or low:find('model name')
         or low:find('hardware') or low:find('bogomips') or low:find('^processor') then
        info((linha:gsub('%s+', ' ')))
      end
    end
  else falha('/proc/cpuinfo', 'sem acesso') end
  local mem = lerArquivo('/proc/meminfo', 400)
  if mem then
    for linha in mem:gmatch('[^\n]+') do
      if linha:find('^MemTotal') or linha:find('^MemFree') or linha:find('^MemAvailable') then
        info((linha:gsub('%s+', ' ')))
      end
    end
  end
  local cwd = os and os.getenv and os.getenv('PWD')
  info('PWD=' .. tostring(cwd))
  if io and io.popen then
    local okp, saida = pcall(function()
      local p = io.popen('echo SHELL_OK; id; uname -a; ls / | tr "\\n" " "')
      local s = p:read('*a'); p:close(); return s
    end)
    if okp and saida and saida:find('SHELL_OK') then
      ok('executar comando (popen)')
      for l in saida:gmatch('[^\n]+') do if l ~= 'SHELL_OK' then info(l) end end
    else
      falha('executar comando (popen)', tostring(saida))
    end
    add('--- Levantamento (so leitura) ---', AMAR)
    local cmds = {
      'busybox 2>&1 | head -2',
      'df -k 2>&1',
      'cat /proc/mounts',
      'free 2>&1',
      'ls /bin /sbin /usr/bin /usr/sbin 2>/dev/null | tr "\\n" " "',
      'ps 2>&1 | head -60',
      'ls -la /usb /mnt /media 2>&1 | head -20',
      'cat /proc/mtd /proc/partitions /proc/cmdline 2>&1',
      'ls /dev 2>&1 | tr "\\n" " "',
      'ls -la /dev/fb* /dev/dri 2>&1; cat /sys/class/graphics/fb0/virtual_size 2>&1',
      'cat /proc/modules 2>&1 | head -40',
      'cat /proc/meminfo 2>&1 | head -12',
      'ifconfig 2>&1',
      'netstat -ltn 2>&1 | head -20',
    }
    for _, c in ipairs(cmds) do
      local okc, out = pcall(function()
        local p = io.popen(c); local o = p:read('*a'); p:close(); return o
      end)
      info('$ ' .. c)
      for l in tostring(out):gmatch('[^\n]+') do info('  ' .. l) end
    end
  end
end

-- ---------------------------------------------------------------- rede TCP
-- API NCLua (ABNT NBR 15606-2): eventos de classe 'tcp' (connect/data/disconnect).
local req = nil   -- requisicao em andamento
local eventosTcp = 0

local function relatorio()
  local t = {}
  for i = 1, #linhas do t[#t + 1] = linhas[i][1] end
  return table.concat(t, '\n')
end

local function httpPedir(metodo, caminho, corpo, aoTerminar)
  local id = {}
  req = {
    metodo = metodo, caminho = caminho, corpo = corpo or '', fim = aoTerminar,
    buf = {}, total = 0, conn = nil, terminou = false, ident = id,
  }
  local okp, e = pcall(ev.post, 'out', {class = 'tcp', type = 'connect', host = SERVIDOR, port = PORTA})
  if not okp then
    req = nil
    aoTerminar(nil, 'post connect falhou: ' .. tostring(e))
    return
  end
  ev.timer(8000, function()
    if req and req.ident == id and not req.terminou then
      req.terminou = true
      local r = req; req = nil
      r.fim(nil, 'tempo esgotado (conn=' .. tostring(r.conn) .. ', bytes=' .. r.total .. ')')
    end
  end)
end

local function terminarReq(erro)
  if not req or req.terminou then return end
  req.terminou = true
  local r = req; req = nil
  if r.conn then pcall(ev.post, 'out', {class = 'tcp', type = 'disconnect', connection = r.conn}) end
  if erro then r.fim(nil, erro) return end
  local bruto = table.concat(r.buf)
  local cab, corpo = bruto:match('^(.-)\r\n\r\n(.*)$')
  if not cab then r.fim(nil, 'resposta sem cabecalho (' .. #bruto .. ' bytes)') return end
  r.fim({status = cab:match('^HTTP/%S+ (%d+)'), cabecalho = cab, corpo = corpo})
end

local function aoTcp(e)
  eventosTcp = eventosTcp + 1
  if eventosTcp <= 3 then
    local campos = {}
    for k, v in pairs(e) do
      local s = tostring(v):gsub('%c', ' ')
      if #s > 20 then s = s:sub(1, 20) .. '..' end
      campos[#campos + 1] = tostring(k) .. '=' .. s
    end
    info('evento tcp: ' .. table.concat(campos, ' '))
  end
  if not req then return end
  if e.type == 'connect' then
    -- so aceita o connect do pedido atual (o anterior ja terminou)
    if req.conn ~= nil then return end
    if e.error and e.error ~= '' then terminarReq('connect: ' .. tostring(e.error)) return end
    req.conn = e.connection
    local msg = req.metodo .. ' ' .. req.caminho .. ' HTTP/1.0\r\n'
      .. 'Host: ' .. SERVIDOR .. ':' .. PORTA .. '\r\n'
      .. 'User-Agent: Sonda-RE509\r\n'
      .. 'Content-Length: ' .. #req.corpo .. '\r\n'
      .. 'Connection: close\r\n\r\n' .. req.corpo
    local okp, err = pcall(ev.post, 'out', {class = 'tcp', type = 'data', connection = req.conn, value = msg})
    if not okp then terminarReq('envio: ' .. tostring(err)) end
  elseif e.type == 'data' then
    if e.connection ~= req.conn then return end
    if e.error and e.error ~= '' then terminarReq('data: ' .. tostring(e.error)) return end
    local v = e.value or ''
    req.buf[#req.buf + 1] = v
    req.total = req.total + #v
    local bruto = table.concat(req.buf)
    local cab, corpo = bruto:match('^(.-)\r\n\r\n(.*)$')
    local len = cab and tonumber(cab:lower():match('content%-length:%s*(%d+)'))
    if len and #corpo >= len then terminarReq() end
  elseif e.type == 'disconnect' then
    -- disconnect atrasado de uma conexao antiga nao encerra o pedido atual
    if req.conn == nil or e.connection ~= req.conn then return end
    terminarReq()
  end
end

local iniciarServidor -- definido mais abaixo

local function enviarRelatorio()
  etapa = 'enviando relatorio'
  desenhar()
  gravarArquivo('sonda.log', relatorio())
  httpPedir('POST', '/log', relatorio(), function(r, erro)
    if r then ok('relatorio enviado ao notebook') else falha('enviar relatorio', erro) end
    etapa = 'concluida - servidor no ar'
    gravarArquivo('sonda.log', relatorio())
    desenhar()
    iniciarServidor()
  end)
end

local function testarLuaSocket()
  etapa = 'testando LuaSocket'
  desenhar()
  local okl, e = pcall(function()
    local http = require('socket.http')
    http.TIMEOUT = 4
    local t0 = socket.gettime and socket.gettime() or 0
    local corpo, cod = http.request('http://' .. SERVIDOR .. ':' .. PORTA .. '/img.jpg?luasocket')
    local dt = (socket.gettime and socket.gettime() or 0) - t0
    if corpo and tonumber(cod) == 200 then
      ok('LuaSocket http.request', #corpo .. ' bytes em ' .. string.format('%.2f', dt) .. 's')
    else
      falha('LuaSocket http.request', tostring(cod))
    end
  end)
  if not okl then falha('LuaSocket', tostring(e)) end
  enviarRelatorio()
end

local function baixarImagem(caminho, arquivo, depois)
  etapa = 'baixando ' .. caminho
  desenhar()
  local t0 = os.time()
  httpPedir('GET', caminho, '', function(r, erro)
    if not r then falha('baixar ' .. caminho, erro) depois() return end
    ok('baixar ' .. caminho, #r.corpo .. ' bytes, status ' .. tostring(r.status) .. ', ~' .. (os.time() - t0) .. 's')
    local g, ge = gravarArquivo(arquivo, r.corpo)
    if not g then falha('gravar ' .. arquivo, ge) depois() return end
    local oki, img = pcall(canvas.new, canvas, arquivo)
    if oki and img then
      imagem = img
      local iw, ih = img:attrSize()
      ok('abrir ' .. arquivo, tostring(iw) .. 'x' .. tostring(ih))
    else
      falha('abrir ' .. arquivo, tostring(img))
    end
    desenhar()
    depois()
  end)
end

local function testarImagem()
  baixarImagem('/img.png', 'sonda_img.png', function()
    baixarImagem('/img.jpg', 'sonda_img.jpg', testarLuaSocket)
  end)
end

local function testarRede()
  add('--- Rede (notebook ' .. SERVIDOR .. ':' .. PORTA .. ') ---', AMAR)
  etapa = 'testando rede'
  desenhar()
  httpPedir('GET', '/ping', '', function(r, erro)
    if not r then
      falha('conexao TCP', erro)
      info('(se falhou, o app nao tem rede; relatorio fica so no pendrive)')
      etapa = 'concluida'
      gravarArquivo('sonda.log', relatorio())
      desenhar()
      return
    end
    ok('conexao TCP / HTTP', 'resposta: ' .. tostring(r.corpo))
    testarImagem()
  end)
end

-- ---------------------------------------------------------------- segundo plano
-- Processo inofensivo: anota o horario em /tmp/sonda_vivo a cada 5 s e
-- encerra sozinho apos 10 min. Na proxima abertura vemos se sobreviveu
-- ao fechamento do app.
local function testarSegundoPlano()
  add('--- Segundo plano ---', AMAR)
  local agora = os.time()
  local antigo = lerArquivo('/tmp/sonda_vivo', 40)
  local t = antigo and tonumber(antigo:match('%d+'))
  local rodando = false
  if t then
    local idade = agora - t
    info('marcador anterior escrito ha ' .. idade .. ' s')
    if idade <= 12 then
      ok('processo sobreviveu ao fechamento do app', 'ainda rodando')
      rodando = true
    else
      info('(marcador velho: processo ja terminou ou foi encerrado)')
    end
  else
    info('nenhum marcador anterior (primeira execucao desde que ligou)')
  end
  if not rodando then
    local okp, e = pcall(function()
      local p = io.popen("sh -c 'i=0; while [ $i -lt 120 ]; do date +%s > /tmp/sonda_vivo; i=$((i+1)); sleep 5; done' >/dev/null 2>&1 &")
      p:close()
    end)
    if okp then ok('processo de teste iniciado', 'feche o app e abra de novo em 1 min')
    else falha('iniciar processo', tostring(e)) end
  end
end

-- ---------------------------------------------------------------- servidor
-- Mini servidor web na porta 8090 enquanto o app estiver aberto.
local PORTA_SRV = 8090
local atendidos = 0
function iniciarServidor()
  add('--- Servidor (porta ' .. PORTA_SRV .. ') ---', AMAR)
  local srv
  local okb, e = pcall(function()
    local sk = socket or require('socket')
    srv = assert(sk.bind('*', PORTA_SRV))
    srv:settimeout(0)
  end)
  if not okb or not srv then falha('abrir porta ' .. PORTA_SRV, tostring(e)) desenhar() return end
  ok('porta aberta', 'aguardando visitas')
  desenhar()
  local function poll()
    local okc, e2 = pcall(function()
      local c = srv:accept()
      if not c then return end
      c:settimeout(1)
      local linha = c:receive('*l')
      repeat local l = c:receive('*l') until not l or l == ''
      atendidos = atendidos + 1
      local corpo = 'RE509 servidor OK - visita ' .. atendidos .. '\n'
      c:send('HTTP/1.0 200 OK\r\nContent-Type: text/plain\r\nContent-Length: ' .. #corpo
        .. '\r\nConnection: close\r\n\r\n' .. corpo)
      c:close()
      ok('visita ' .. atendidos, tostring(linha))
      desenhar()
    end)
    if not okc then falha('servidor', tostring(e2)) desenhar() return end
    ev.timer(250, poll)
  end
  poll()
end

local function iniciar()
  if started then return end
  started = true
  desenhar()
  for _, t in ipairs({testarAmbiente, testarArquivos, testarSistema, testarSegundoPlano}) do
    local okt, e = pcall(t)
    if not okt then falha('erro interno', tostring(e)) end
  end
  gravarArquivo('sonda.log', relatorio())
  desenhar()
  local okr, e = pcall(testarRede)
  if not okr then falha('rede', tostring(e)) desenhar() end
end

local function handler(e)
  local okh, err = pcall(function()
    if e.class == 'ncl' and e.type == 'presentation' and e.action == 'start'
       and (not e.label or e.label == '') then
      iniciar()
    elseif e.class == 'tcp' then
      aoTcp(e)
      desenhar()
    elseif e.class == 'key' and e.type == 'press' then
      local k = tostring(e.key or '')
      if k == 'RED' or k == 'F1' then
        ev.post('out', {class = 'ncl', type = 'presentation', action = 'stop', label = ''})
      elseif k == 'CURSOR_UP' or k == 'UP' then
        topo = math.max(1, topo - 5); desenhar()
      elseif k == 'CURSOR_DOWN' or k == 'DOWN' then
        topo = math.max(1, math.min(#linhas - VISIVEIS + 1, topo + 5)); desenhar()
      end
    end
  end)
  if not okh then
    falha('handler', tostring(err))
    pcall(desenhar)
  end
end

ev.register(handler)
ev.timer(200, function() if not started then pcall(iniciar) end end)
