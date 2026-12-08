// Painel web do RE509: login, terminal (xterm.js + long-poll), Wi-Fi e sistema.
'use strict';

const $ = (s) => document.querySelector(s);

async function api(caminho, opcoes = {}) {
  const r = await fetch('/api' + caminho, {
    method: opcoes.metodo || 'GET',
    body: opcoes.corpo,
    credentials: 'same-origin',
    headers: opcoes.metodo === 'POST' ? { 'X-Painel': '1' } : {},
  });
  if (r.status === 401 && caminho !== '/entrar' && caminho !== '/senha') { mostrarLogin(); throw new Error('sessao'); }
  return r;
}

function msg(el, texto, tipo) { el.textContent = texto; el.className = 'msg ' + (tipo || ''); }

function kv(texto) {
  const o = {};
  for (const l of texto.split('\n')) { const i = l.indexOf('='); if (i > 0) o[l.slice(0, i)] = l.slice(i + 1); }
  return o;
}

function dl(el, pares) {
  el.replaceChildren();
  for (const [k, v] of pares) {
    const dt = document.createElement('dt'); dt.textContent = k;
    const dd = document.createElement('dd'); dd.textContent = v || '—';
    el.append(dt, dd);
  }
}

// ------------------------------------------------------------- login

function mostrarLogin() {
  $('#tela-painel').hidden = true;
  $('#tela-login').hidden = false;
  $('#senha').focus();
}

async function mostrarPainel() {
  $('#tela-login').hidden = true;
  $('#tela-painel').hidden = false;
  trocarAba(sessionStorage.getItem('aba') || 'terminal');
}

$('#form-login').addEventListener('submit', async (e) => {
  e.preventDefault();
  const m = $('#msg-login');
  msg(m, 'entrando...');
  const r = await api('/entrar', { metodo: 'POST', corpo: $('#senha').value });
  if (r.ok) { $('#senha').value = ''; msg(m, ''); mostrarPainel(); }
  else msg(m, await r.text(), 'erro');
});

$('#sair').addEventListener('click', async () => {
  terminal.parar();
  await api('/sair', { metodo: 'POST' }).catch(() => {});
  mostrarLogin();
});

// ------------------------------------------------------------- abas

let timerAba = null;
function trocarAba(nome) {
  sessionStorage.setItem('aba', nome);
  for (const b of document.querySelectorAll('nav button')) b.classList.toggle('ativa', b.dataset.aba === nome);
  for (const a of document.querySelectorAll('.aba')) a.hidden = a.id !== 'aba-' + nome;
  clearInterval(timerAba);
  if (nome === 'terminal') terminal.abrir();
  if (nome === 'wifi') { atualizarWifi(); timerAba = setInterval(atualizarEstadoWifi, 10000); }
  if (nome === 'sistema') { atualizarSistema(); timerAba = setInterval(atualizarSistema, 15000); }
}
for (const b of document.querySelectorAll('nav button')) b.addEventListener('click', () => trocarAba(b.dataset.aba));

// ------------------------------------------------------------- terminal

const terminal = (() => {
  let term = null, ajuste = null, id = null, pos = 0, rodando = false, fila = [], enviando = false;
  let tipo = sessionStorage.getItem('tipo') || 'aparelho', geracao = 0;
  const dicas = { aparelho: 'BusyBox do aparelho (root)', debian: 'Debian 12 · apt, python3, pip' };

  function marcarTipo() {
    for (const b of document.querySelectorAll('.seletor button')) b.classList.toggle('ativo', b.dataset.tipo === tipo);
    $('#term-dica').textContent = dicas[tipo];
  }

  // fecha o terminal atual e abre outro (do tipo escolhido) na mesma tela
  function reabrir(novoTipo) {
    tipo = novoTipo || tipo;
    sessionStorage.setItem('tipo', tipo);
    marcarTipo();
    const velho = id;
    id = null; pos = 0; fila = []; geracao++;
    sessionStorage.removeItem('term');
    term.reset();
    if (velho) api(`/term/fechar?id=${velho}`, { metodo: 'POST' }).catch(() => {});
    term.focus();
  }
  const dec = new TextEncoder();

  function criar() {
    term = new Terminal({
      cursorBlink: true, fontSize: 14, scrollback: 5000,
      fontFamily: 'ui-monospace, "DejaVu Sans Mono", Menlo, monospace',
      theme: { background: '#000000', foreground: '#e6e8ec', cursor: '#d23a3a', selectionBackground: '#3a3f4b' },
    });
    ajuste = new FitAddon.FitAddon();
    term.loadAddon(ajuste);
    term.open($('#terminal'));
    term.onData((d) => { fila.push(d); enviar(); });
    new ResizeObserver(() => redimensionar()).observe($('#terminal'));
    for (const b of document.querySelectorAll('.seletor button'))
      b.addEventListener('click', () => { if (b.dataset.tipo !== tipo) reabrir(b.dataset.tipo); });
    $('#term-novo').addEventListener('click', () => reabrir());
    api('/recursos').then((r) => r.text()).then((t) => {
      const deb = kv(t).debian === '1';
      $('.seletor button[data-tipo=debian]').hidden = !deb;
      if (!deb && tipo === 'debian') reabrir('aparelho');
    }).catch(() => {});
    marcarTipo();
  }

  let timerTam = null;
  function redimensionar() {
    if (!term || $('#aba-terminal').hidden) return;
    ajuste.fit();
    clearTimeout(timerTam);
    timerTam = setTimeout(() => {
      if (id) api(`/term/tamanho?id=${id}&cols=${term.cols}&linhas=${term.rows}`, { metodo: 'POST' }).catch(() => {});
    }, 200);
  }

  async function enviar() {
    if (enviando || !id) return;
    enviando = true;
    try {
      while (fila.length) {
        const d = fila.join(''); fila = [];
        await api(`/term/escrever?id=${id}`, { metodo: 'POST', corpo: dec.encode(d) });
      }
    } catch (e) { /* a leitura cuida de reabrir */ }
    enviando = false;
  }

  async function novo() {
    const g = geracao;
    const r = await api(`/term/novo?cols=${term.cols}&linhas=${term.rows}&tipo=${tipo}`, { metodo: 'POST' });
    if (!r.ok) throw new Error(await r.text());
    const novoId = await r.text();
    if (g !== geracao) {   // trocaram de terminal enquanto este abria: descarta
      api(`/term/fechar?id=${novoId}`, { metodo: 'POST' }).catch(() => {});
      return;
    }
    id = novoId; pos = 0;
    sessionStorage.setItem('term', id);
  }

  async function ler() {
    while (rodando) {
      try {
        const g = geracao;
        if (!id) await novo();
        if (g !== geracao) continue;          // trocaram de terminal enquanto abria
        const r = await api(`/term/ler?id=${id}&pos=${pos}`);
        if (g !== geracao) continue;          // resposta de um terminal que ja foi fechado
        if (r.status === 404) { id = null; term.write('\r\n\x1b[33m[terminal fechado, abrindo outro]\x1b[0m\r\n'); continue; }
        if (!r.ok) throw new Error(r.status);
        const dados = new Uint8Array(await r.arrayBuffer());
        if (g !== geracao) continue;
        pos = Number(r.headers.get('X-Pos') || pos);
        if (dados.length) term.write(dados);
        if (r.headers.get('X-Fim') === '1') {
          term.write('\r\n\x1b[33m[sessão encerrada, aperte Enter para abrir outra]\x1b[0m\r\n');
          id = null; sessionStorage.removeItem('term');
          await new Promise((ok) => { const s = term.onData(() => { s.dispose(); ok(); }); });
          fila = [];
        }
      } catch (e) {
        if (e.message === 'sessao') { rodando = false; return; }
        await new Promise((ok) => setTimeout(ok, 1500));
      }
    }
  }

  return {
    abrir() {
      if (!term) criar();
      setTimeout(() => { redimensionar(); term.focus(); }, 0);
      if (rodando) return;
      rodando = true;
      id = sessionStorage.getItem('term'); pos = 0;   // reabre a mesma sessao depois de recarregar
      ler();
    },
    parar() { rodando = false; },
  };
})();

// ------------------------------------------------------------- Wi-Fi

function barras(nivel) {   // nivel 0..4
  const s = document.createElement('span'); s.className = 'barras';
  for (let i = 1; i <= 4; i++) { const b = document.createElement('i'); b.style.height = (i * 25) + '%'; if (i <= nivel) b.className = 'on'; s.append(b); }
  return s;
}

let redeAtual = '';
async function atualizarEstadoWifi() {
  const e = kv(await (await api('/wifi/estado')).text());
  redeAtual = e.rede || '';
  const estados = { COMPLETED: 'conectado', SCANNING: 'procurando', ASSOCIATING: 'associando', DISCONNECTED: 'desconectado', INACTIVE: 'inativo' };
  dl($('#wifi-estado'), [['Rede', e.rede], ['Estado', estados[e.estado] || e.estado], ['IP', e.ip], ['Sinal', e.sinal ? e.sinal + '%' : ''], ['Modo', e.modo]]);
  $('#wifi-barra').style.width = (Number(e.sinal) || 0) + '%';
}

async function atualizarSalvas() {
  const ul = $('#wifi-salvas');
  const linhas = (await (await api('/wifi/lista')).text()).split('\n').filter((l) => l.trim());
  ul.replaceChildren();
  for (const l of linhas) {
    const nome = l.replace(/^\*?\s+/, '').replace(/\s+\(conectado\)$/, '');
    const li = document.createElement('li');
    const n = document.createElement('span'); n.className = 'nome'; n.textContent = nome;
    li.append(n);
    if (l.startsWith('*')) { const t = document.createElement('span'); t.className = 'etiqueta'; t.textContent = 'conectado'; li.append(t); }
    const b = document.createElement('button'); b.className = 'mini discreto'; b.textContent = 'remover';
    b.addEventListener('click', () => removerRede(nome));
    li.append(b);
    ul.append(li);
  }
}

async function atualizarWifi() {
  await Promise.all([atualizarEstadoWifi(), atualizarSalvas()]).catch(() => {});
}

async function removerRede(nome) {
  const aviso = nome === redeAtual
    ? `"${nome}" é a rede em que ele está agora. Se remover, ele desconecta e você pode perder o acesso. Remover mesmo?`
    : `Remover a rede "${nome}"?`;
  if (!confirm(aviso)) return;
  const r = await api('/wifi/remover', { metodo: 'POST', corpo: nome });
  msg($('#msg-wifi'), (await r.text()).trim(), r.ok ? 'ok' : 'erro');
  atualizarWifi();
}

$('#wifi-procurar').addEventListener('click', async () => {
  const ul = $('#wifi-perto'), b = $('#wifi-procurar');
  b.disabled = true; b.textContent = 'Procurando...';
  try {
    const r = await api('/wifi/procurar');
    const t = await r.text();
    ul.replaceChildren();
    if (!r.ok) { const li = document.createElement('li'); li.textContent = t; ul.append(li); return; }
    for (const l of t.split('\n').filter((x) => x.includes('\t'))) {
      const [sinal, nome] = l.split('\t');
      const n = Number(sinal);
      // alguns drivers dao dBm (negativo), outros (como o do RE509) dao 0..100
      const nivel = n < 0 ? (n >= -55 ? 4 : n >= -65 ? 3 : n >= -75 ? 2 : n >= -85 ? 1 : 0)
                          : (n >= 75 ? 4 : n >= 50 ? 3 : n >= 30 ? 2 : n >= 10 ? 1 : 0);
      const dbm = n < 0 ? n + ' dBm' : n + '%';
      const li = document.createElement('li');
      const s = document.createElement('span'); s.className = 'nome'; s.textContent = nome; s.title = dbm;
      const usar = document.createElement('button'); usar.className = 'mini'; usar.textContent = 'usar';
      usar.addEventListener('click', () => { $('#nova-rede').value = nome; $('#nova-senha').focus(); });
      li.append(barras(nivel), s, usar);
      ul.append(li);
    }
    if (!ul.children.length) { const li = document.createElement('li'); li.textContent = 'nenhuma rede encontrada'; ul.append(li); }
  } finally { b.disabled = false; b.textContent = 'Procurar'; }
});

$('#form-wifi').addEventListener('submit', async (e) => {
  e.preventDefault();
  const rede = $('#nova-rede').value.trim(), senha = $('#nova-senha').value;
  const m = $('#msg-wifi');
  if (!rede) return msg(m, 'escreva o nome da rede', 'erro');
  if (senha.length < 8 || senha.length > 63) return msg(m, 'a senha precisa ter de 8 a 63 caracteres', 'erro');
  if (rede.includes('\n') || senha.includes('\n')) return msg(m, 'nome ou senha inválidos', 'erro');
  msg(m, 'salvando...');
  const r = await api('/wifi/adicionar', { metodo: 'POST', corpo: rede + '\n' + senha });
  msg(m, (await r.text()).trim().replace(/\n/g, ' '), r.ok ? 'ok' : 'erro');
  if (r.ok) { $('#nova-senha').value = ''; atualizarWifi(); }
});

// ------------------------------------------------------------- sistema

function duracao(s) {
  s = Number(s) || 0;
  const d = Math.floor(s / 86400), h = Math.floor(s % 86400 / 3600), m = Math.floor(s % 3600 / 60);
  return (d ? d + 'd ' : '') + (d || h ? h + 'h ' : '') + m + 'min';
}

function medidor(rotulo, usado, total, unidade) {
  const div = document.createElement('div'); div.className = 'medidor';
  const rot = document.createElement('div'); rot.className = 'rot';
  const a = document.createElement('span'); a.textContent = rotulo;
  const b = document.createElement('span'); b.textContent = `${usado} / ${total} ${unidade}`;
  rot.append(a, b);
  const tr = document.createElement('div'); tr.className = 'trilho';
  const f = document.createElement('div'); f.style.width = Math.min(100, total ? usado / total * 100 : 0) + '%';
  tr.append(f); div.append(rot, tr);
  return div;
}

async function atualizarSistema() {
  const t = await (await api('/sistema')).text();
  // secoes separadas por linhas "--- nome"
  const secoes = { cab: [] }; let atual = 'cab';
  for (const l of t.split('\n')) { const m = l.match(/^--- (\w+)$/); if (m) { atual = m[1]; secoes[atual] = []; } else secoes[atual].push(l); }
  const cab = secoes.cab.join('\n'), rein = (secoes.reinicios || []).join('\n'), log = (secoes.log || []).join('\n');
  const i = kv(cab);
  dl($('#sis-info'), [['Ligado há', duracao(i.uptime)], ['Carga', i.carga], ['Modo', i.modo], ['Kernel', i.kernel],
    ['Debian', i.debian ? 'Debian ' + i.debian + ' em /data/debian' : 'não instalado'],
    ...(i.temp ? [['Temperatura', (Number(i.temp) / 1000).toFixed(0) + ' °C']] : [])]);
  const mb = (k) => Math.round(Number(k) / 1024);
  const box = $('#sis-barras'); box.replaceChildren();
  const memT = mb(i.mem_total), memL = mb(i.mem_livre);
  box.append(medidor('Memória', memT - memL, memT, 'MB'));
  for (const [nome, ch] of [['Sistema (/)', 'disco_raiz'], ['Dados (/data)', 'disco_data']]) {
    if (!i[ch]) continue;
    const [u, tot] = i[ch].split(' ');
    box.append(medidor(nome, mb(u), mb(tot), 'MB'));
  }
  $('#sis-reinicios').textContent = rein.trim() || 'nenhum';
  const pre = $('#sis-log');
  const noFim = pre.scrollTop + pre.clientHeight >= pre.scrollHeight - 5;
  pre.textContent = log.trim();
  if (noFim) pre.scrollTop = pre.scrollHeight;
}

$('#form-senha').addEventListener('submit', async (e) => {
  e.preventDefault();
  const m = $('#msg-senha');
  const r = await api('/senha', { metodo: 'POST', corpo: $('#senha-atual').value + '\n' + $('#senha-nova').value });
  msg(m, (await r.text()).trim(), r.ok ? 'ok' : 'erro');
  if (r.ok) { $('#senha-atual').value = ''; $('#senha-nova').value = ''; }
});

$('#reiniciar').addEventListener('click', async () => {
  if (!confirm('Reiniciar o aparelho agora?')) return;
  await api('/reiniciar', { metodo: 'POST' });
  msg($('#msg-reiniciar'), 'reiniciando... a página volta sozinha quando ele subir', 'ok');
  terminal.parar();
  // espera ele desligar de verdade antes de procurar de volta
  setTimeout(() => {
    const volta = setInterval(async () => {
      try { const r = await fetch('/api/sessao', { credentials: 'same-origin' }); if (r.status) { clearInterval(volta); location.reload(); } } catch (e) {}
    }, 5000);
  }, 30000);
});

// ------------------------------------------------------------- início

(async () => {
  try {
    const r = await fetch('/api/sessao', { credentials: 'same-origin' });
    if (r.ok) mostrarPainel(); else mostrarLogin();
  } catch (e) { mostrarLogin(); }
})();
