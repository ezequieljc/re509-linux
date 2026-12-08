-- RE509 Linux 1.0.0
-- VERDE    liga/religa o SSH (porta 2222, so com chave) - precisa de rede
-- AMARELO  roda ../comandos.sh do pendrive e grava a saida em ../saida.txt (sem rede)
-- AZUL     instala o modo servidor (aperte duas vezes para confirmar)
-- VERMELHO sai (o SSH continua ligado)
local ev = require('event')

local W, H = canvas:attrSize()
W = tonumber(W) or 1280; H = tonumber(H) or 720
local scale = math.min(W / 1280, H / 720)
local function px(n) return math.max(1, math.floor(n * scale + 0.5)) end

local titulo = 'iniciando...'
local corTitulo = {255, 220, 120}
local linhas = {}
local ip = nil
local confirmarAte = 0
local started = false

local function fonte(s)
  if not pcall(function() canvas:attrFont('Tiresias', px(s), 'normal') end) then
    pcall(function() canvas:attrFont('sans', px(s), 'normal') end)
  end
end

local function desenhar()
  canvas:attrColor(0, 0, 0, 255); canvas:clear()
  canvas:attrColor(14, 20, 36, 255); canvas:drawRect('fill', 0, 0, W, H)
  canvas:attrColor(150, 30, 30, 255); canvas:drawRect('fill', 0, 0, W, px(76))
  canvas:attrColor(250, 245, 240, 255); fonte(34)
  canvas:drawText(px(40), px(20), 'RE509 LINUX')
  fonte(24); canvas:drawText(px(700), px(28), ip and ('IP ' .. ip .. '  porta 2222') or 'sem rede')
  canvas:attrColor(corTitulo[1], corTitulo[2], corTitulo[3], 255); fonte(30)
  canvas:drawText(px(40), px(110), titulo)
  canvas:attrColor(200, 215, 230, 255); fonte(20)
  local y = 165
  for i = math.max(1, #linhas - 15), #linhas do
    local t = linhas[i]; if #t > 95 then t = t:sub(1, 94) .. '~' end
    canvas:drawText(px(40), px(y), t); y = y + 28
  end
  canvas:attrColor(150, 170, 190, 255); fonte(19)
  canvas:drawText(px(40), px(640), 'VERDE liga SSH    AMARELO roda comandos.sh do pendrive    AZUL instala modo servidor')
  canvas:drawText(px(40), px(670), 'VERMELHO sai (o SSH continua ligado)')
  canvas:flush()
end

local function status(t, cor) titulo = t; corTitulo = cor or {255, 220, 120}; desenhar() end
local VERDE, VERM, AMAR = {120, 230, 140}, {255, 120, 110}, {255, 220, 120}

local function rodar(cmd)
  local ok, saida = pcall(function()
    local p = io.popen(cmd .. ' 2>&1'); local s = p:read('*a'); p:close(); return s
  end)
  return ok and (saida or '') or ('erro: ' .. tostring(saida))
end

local function mostrar(saida)
  linhas = {}
  for l in saida:gmatch('[^\n]+') do linhas[#linhas + 1] = l end
end

local function lerIp()
  local s = rodar('ifconfig wlan0')
  ip = s:match('inet addr:(%d+%.%d+%.%d+%.%d+)')
  return ip
end

local function ligarSsh()
  status('ligando o SSH...')
  local saida = rodar('sh iniciar_ssh.sh')
  mostrar(saida)
  if saida:find('\nOK') or saida:find('^OK') or saida:find('JA_RODANDO') then
    status('SSH no ar:  ssh -p 2222 root@' .. tostring(ip or '?'), VERDE)
  else
    status('SSH nao ligou (veja abaixo)', VERM)
  end
end

local function rodarComandos()
  local f = io.open('../comandos.sh', 'rb')
  if not f then
    mostrar('Crie o arquivo comandos.sh na pasta ginga/re509-linux do pendrive\n'
      .. '(ao lado do MANIFEST) com os comandos Linux que quer rodar.\n'
      .. 'A saida vai para saida.txt na mesma pasta.')
    status('nao achei comandos.sh', VERM)
    return
  end
  f:close()
  status('rodando comandos.sh...')
  rodar('sh ../comandos.sh > ../saida.txt 2>&1; echo "--- fim, codigo $?" >> ../saida.txt; sync')
  local s = io.open('../saida.txt', 'rb')
  local txt = s and s:read('*a') or '(sem saida)'
  if s then s:close() end
  mostrar(txt)
  status('pronto: saida gravada em saida.txt', VERDE)
end

local function instalar()
  if os.time() > confirmarAte then
    confirmarAte = os.time() + 10
    mostrar('Isso grava no aparelho: SSH e Wi-Fi passam a subir sozinhos no boot e a\n'
      .. 'interface da TV deixa de abrir (modo servidor). Da para desfazer depois.\n'
      .. 'Sem adaptador Wi-Fi isso nao tem utilidade.\n\nAperte AZUL de novo em 10 segundos para confirmar.')
    status('instalar o modo servidor?', AMAR)
    return
  end
  confirmarAte = 0
  status('instalando...')
  local saida = rodar('sh instalar.sh')
  mostrar(saida)
  if saida:find('INSTALADO') then status('instalado: tire da tomada e ligue de novo', VERDE)
  else status('instalacao nao concluida (veja abaixo)', VERM) end
end

local function iniciar()
  if started then return end
  started = true
  desenhar()
  ev.timer(100, function()
    local ok, e = pcall(function()
      if lerIp() then ligarSsh()
      else
        mostrar('Sem rede: o SSH precisa de um adaptador Wi-Fi conectado.\n'
          .. 'Sem adaptador voce ainda pode usar o AMARELO: escreva comandos em\n'
          .. 'comandos.sh no pendrive e leia o resultado em saida.txt.')
        status('sem rede', AMAR)
      end
    end)
    if not ok then status('erro: ' .. tostring(e), VERM) end
  end)
end

ev.register(function(e)
  local ok, err = pcall(function()
    if e.class == 'ncl' and e.type == 'presentation' and e.action == 'start' and (not e.label or e.label == '') then
      iniciar()
    elseif e.class == 'key' and e.type == 'press' then
      local k = tostring(e.key or '')
      if k == 'RED' or k == 'F1' then
        ev.post('out', {class = 'ncl', type = 'presentation', action = 'stop', label = ''})
      elseif k == 'GREEN' or k == 'F2' then lerIp(); ligarSsh()
      elseif k == 'YELLOW' or k == 'F3' then rodarComandos()
      elseif k == 'BLUE' or k == 'F4' then instalar() end
    end
  end)
  if not ok then status('erro: ' .. tostring(err), VERM) end
end)
ev.timer(200, function() if not started then pcall(iniciar) end end)
