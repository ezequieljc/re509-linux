#!/usr/bin/env python3
"""Abre o painel num Chromium sem tela, navega pelas abas e tira prints.

Uso: prints.py URL SENHA PASTA_SAIDA [largura altura]
     ANONIMIZAR="IP_REAL=IP_FALSO,REDE=OutraRede" prints.py ...
     (troca esses textos na tela antes de cada print e renomeia as redes
      vizinhas pra Vizinho_1, Vizinho_2... pra poder publicar os prints)
Fala o protocolo DevTools direto por WebSocket (so biblioteca padrao).
Tambem falha se aparecer erro de JavaScript ou de CSP no console.
"""
import base64, http.client, json, os, socket, struct, subprocess, sys, tempfile, time

URL, SENHA, SAIDA = sys.argv[1], sys.argv[2], sys.argv[3]
LARG = int(sys.argv[4]) if len(sys.argv) > 4 else 1280
ALT = int(sys.argv[5]) if len(sys.argv) > 5 else 800
PORTA = 9229
_an = os.environ.get('ANONIMIZAR')
TROCAS = dict(x.split('=', 1) for x in _an.split(',')) if _an else None
os.makedirs(SAIDA, exist_ok=True)


class WS:
    def __init__(self, url):
        host, resto = url[len('ws://'):].split('/', 1)
        h, p = host.split(':')
        self.s = socket.create_connection((h, int(p)))
        chave = base64.b64encode(os.urandom(16)).decode()
        self.s.sendall((f'GET /{resto} HTTP/1.1\r\nHost: {host}\r\nUpgrade: websocket\r\n'
                        f'Connection: Upgrade\r\nSec-WebSocket-Key: {chave}\r\n'
                        'Sec-WebSocket-Version: 13\r\n\r\n').encode())
        r = b''
        while b'\r\n\r\n' not in r:
            r += self.s.recv(4096)
        self.resto = r.split(b'\r\n\r\n', 1)[1]

    def enviar(self, txt):
        d = txt.encode()
        cab = bytearray([0x81])
        n = len(d)
        if n < 126: cab.append(0x80 | n)
        elif n < 65536: cab += bytes([0x80 | 126]) + struct.pack('>H', n)
        else: cab += bytes([0x80 | 127]) + struct.pack('>Q', n)
        m = os.urandom(4)
        self.s.sendall(bytes(cab) + m + bytes(b ^ m[i % 4] for i, b in enumerate(d)))

    def _ler(self, n):
        while len(self.resto) < n:
            self.resto += self.s.recv(65536)
        d, self.resto = self.resto[:n], self.resto[n:]
        return d

    def receber(self):
        msg = b''
        while True:
            b1, b2 = self._ler(2)
            n = b2 & 0x7f
            if n == 126: n = struct.unpack('>H', self._ler(2))[0]
            elif n == 127: n = struct.unpack('>Q', self._ler(8))[0]
            msg += self._ler(n)
            if b1 & 0x80:
                return msg.decode('utf-8', 'replace')


class Pagina:
    def __init__(self, ws):
        self.ws, self.n, self.erros = ws, 0, []

    def cmd(self, metodo, **params):
        self.n += 1
        meu = self.n
        self.ws.enviar(json.dumps({'id': meu, 'method': metodo, 'params': params}))
        while True:
            m = json.loads(self.ws.receber())
            if m.get('method') == 'Runtime.exceptionThrown':
                self.erros.append(m['params']['exceptionDetails'].get('exception', {}).get('description', str(m['params'])))
            elif m.get('method') == 'Log.entryAdded' and m['params']['entry']['level'] == 'error':
                self.erros.append(m['params']['entry']['text'])
            elif m.get('method') == 'Runtime.consoleAPICalled' and m['params']['type'] == 'error':
                self.erros.append(str(m['params']['args']))
            if m.get('id') == meu:
                if 'error' in m: raise RuntimeError(m['error'])
                return m.get('result', {})

    def js(self, expr):
        r = self.cmd('Runtime.evaluate', expression=expr, awaitPromise=True, returnByValue=True)
        if 'exceptionDetails' in r: raise RuntimeError(r['exceptionDetails'])
        return r.get('result', {}).get('value')

    def esperar(self, expr, limite=15):
        fim = time.time() + limite
        while time.time() < fim:
            if self.js(expr): return True
            time.sleep(0.2)
        raise TimeoutError(expr)

    def print(self, nome):
        time.sleep(0.6)
        if TROCAS is not None:
            self.js("""(() => {
              const t = %s;
              const conhecidas = new Set(Object.values(t));
              let n = 0;
              for (const el of document.querySelectorAll('#wifi-perto .nome'))
                if (!conhecidas.has(el.textContent) && !t[el.textContent]) el.textContent = 'Vizinho_' + (++n);
              const w = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
              for (let no; (no = w.nextNode());)
                for (const [a, b] of Object.entries(t)) if (no.nodeValue.includes(a)) no.nodeValue = no.nodeValue.split(a).join(b);
              for (const i of document.querySelectorAll('input'))
                for (const [a, b] of Object.entries(t)) if (i.value === a) i.value = b;
            })()""" % json.dumps(TROCAS))
            time.sleep(0.2)
        d = self.cmd('Page.captureScreenshot', format='png')['data']
        with open(os.path.join(SAIDA, nome), 'wb') as f:
            f.write(base64.b64decode(d))
        print('print:', nome)


perfil = tempfile.mkdtemp()
cr = subprocess.Popen(['chromium', '--headless=new', f'--remote-debugging-port={PORTA}', f'--user-data-dir={perfil}',
                       f'--window-size={LARG},{ALT}', '--no-first-run', '--disable-gpu', 'about:blank'],
                      stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
try:
    for _ in range(50):
        try:
            c = http.client.HTTPConnection('127.0.0.1', PORTA, timeout=1); c.request('GET', '/json')
            alvos = json.loads(c.getresponse().read()); break
        except OSError:
            time.sleep(0.2)
    ws = next(a['webSocketDebuggerUrl'] for a in alvos if a['type'] == 'page')
    p = Pagina(WS(ws))
    for d in ('Runtime.enable', 'Log.enable', 'Page.enable'): p.cmd(d)
    p.cmd('Emulation.setDeviceMetricsOverride', width=LARG, height=ALT, deviceScaleFactor=1, mobile=LARG < 700)

    p.cmd('Page.navigate', url=URL)
    p.esperar("!document.querySelector('#tela-login').hidden")
    p.print('1-login.png')

    p.js("document.querySelector('#senha').value='errada'; document.querySelector('#form-login').requestSubmit()")
    p.esperar("document.querySelector('#msg-login').textContent.includes('errada')")
    p.js(f"document.querySelector('#senha').value={json.dumps(SENHA)}; document.querySelector('#form-login').requestSubmit()")
    p.esperar("!document.querySelector('#tela-painel').hidden")
    p.esperar("document.querySelector('.xterm-rows') && document.querySelector('.xterm-rows').textContent.trim().length > 0")
    p.js("document.querySelector('.xterm-helper-textarea').focus()")
    for linha in ['uname -a', 'free', 'df -h / /data 2>/dev/null || df -h /', 'ls /']:
        p.cmd('Input.insertText', text=linha)
        p.cmd('Input.dispatchKeyEvent', type='keyDown', key='Enter', code='Enter', windowsVirtualKeyCode=13, text='\r')
        p.cmd('Input.dispatchKeyEvent', type='keyUp', key='Enter', code='Enter', windowsVirtualKeyCode=13)
        time.sleep(0.6)
    p.esperar("document.querySelector('.xterm-rows').textContent.includes('Mem')")
    p.print('2-terminal.png')

    def digitar(linha):
        p.cmd('Input.insertText', text=linha)
        p.cmd('Input.dispatchKeyEvent', type='keyDown', key='Enter', code='Enter', windowsVirtualKeyCode=13, text='\r')
        p.cmd('Input.dispatchKeyEvent', type='keyUp', key='Enter', code='Enter', windowsVirtualKeyCode=13)

    # Debian (so se o aparelho tiver): troca o shell e roda o neofetch
    p.esperar("!document.querySelector('.seletor button[data-tipo=debian]').hidden", 10)
    p.js("document.querySelector('.seletor button[data-tipo=debian]').click()")
    p.esperar("document.querySelector('.xterm-rows').textContent.includes('@re509')", 40)
    p.js("document.querySelector('.xterm-helper-textarea').focus()")
    digitar('clear; neofetch; python3 --version')
    p.esperar("document.querySelector('.xterm-rows').textContent.includes('Python 3')", 120)
    p.print('3-debian.png')

    p.js("document.querySelector('nav button[data-aba=wifi]').click()")
    p.esperar("document.querySelectorAll('#wifi-salvas li').length > 0")
    p.js("document.querySelector('#wifi-procurar').click()")
    p.esperar("document.querySelectorAll('#wifi-perto li .nome').length > 0", 20)
    p.js("document.querySelector('#wifi-perto li button').click()")
    p.print('4-wifi.png')

    p.js("document.querySelector('nav button[data-aba=sistema]').click()")
    p.esperar("document.querySelectorAll('#sis-info dt').length > 0")
    p.print('5-sistema.png')

    p.js("document.querySelector('nav button[data-aba=terminal]').click()")
    p.esperar("document.querySelector('.xterm-rows').textContent.includes('Python 3')")
    p.js("location.reload()")
    p.esperar("!document.querySelector('#tela-painel').hidden && document.querySelector('.xterm-rows') && document.querySelector('.xterm-rows').textContent.includes('Python 3')", 30)
    print('recarregar a pagina manteve a sessao do terminal: OK')

    erros = [e for e in p.erros if 'favicon' not in e and '401' not in e]
    if erros:
        print('ERROS NO NAVEGADOR:'); [print(' ', e) for e in erros]; sys.exit(1)
    print('sem erros de JavaScript/CSP')
finally:
    cr.terminate()
