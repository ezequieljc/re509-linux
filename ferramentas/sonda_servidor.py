#!/usr/bin/env python3
"""Servidor de teste para a Sonda do RE509.

Responde na rede local:
  GET  /ping       -> texto curto (testa se o app tem rede)
  GET  /img.png    -> imagem PNG 480x270 (testa baixar + mostrar imagem)
  GET  /img.jpg    -> mesma imagem em JPEG
  POST /log        -> o app manda o relatorio; grava em sonda_relatorio.txt
Tudo que chega e impresso no terminal e anotado em sonda_acessos.log.
"""
import http.server, struct, zlib, time, os, sys

AQUI = os.path.dirname(os.path.abspath(__file__))
PORTA = int(sys.argv[1]) if len(sys.argv) > 1 else 8765


def gerar_png(w=480, h=270):
    raw = bytearray()
    for y in range(h):
        raw.append(0)
        for x in range(w):
            # gradiente + quadriculado, facil de reconhecer na TV
            xadrez = ((x // 30) + (y // 30)) % 2
            r = int(255 * x / w)
            g = 160 if xadrez else 60
            b = int(255 * y / h)
            raw += bytes((r, g, b))

    def chunk(t, d):
        c = t + d
        return struct.pack('>I', len(d)) + c + struct.pack('>I', zlib.crc32(c) & 0xffffffff)

    return (b'\x89PNG\r\n\x1a\n'
            + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0))
            + chunk(b'IDAT', zlib.compress(bytes(raw), 9))
            + chunk(b'IEND', b''))


PNG = gerar_png()


def gerar_jpg(png):
    import subprocess
    try:
        return subprocess.run(['convert', 'png:-', '-quality', '80', 'jpg:-'],
                              input=png, capture_output=True, check=True).stdout
    except Exception as e:
        print('sem JPEG:', e)
        return b''


JPG = gerar_jpg(PNG)


def anotar(msg):
    linha = time.strftime('%H:%M:%S ') + msg
    print(linha, flush=True)
    with open(os.path.join(AQUI, 'sonda_acessos.log'), 'a') as f:
        f.write(linha + '\n')


class H(http.server.BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.0'

    def responder(self, corpo, tipo):
        self.send_response(200)
        self.send_header('Content-Type', tipo)
        self.send_header('Content-Length', str(len(corpo)))
        self.send_header('Connection', 'close')
        self.end_headers()
        self.wfile.write(corpo)

    def do_GET(self):
        anotar(f'GET {self.path} de {self.client_address[0]} UA={self.headers.get("User-Agent")}')
        if self.path.startswith('/ping'):
            self.responder(b'PONG-RE509 ' + time.strftime('%H:%M:%S').encode(), 'text/plain')
        elif self.path.startswith('/img.png'):
            self.responder(PNG, 'image/png')
        elif self.path.startswith('/img.jpg'):
            self.responder(JPG, 'image/jpeg')
        else:
            self.responder(b'ok', 'text/plain')

    def do_POST(self):
        n = int(self.headers.get('Content-Length') or 0)
        corpo = self.rfile.read(n) if n else b''
        anotar(f'POST {self.path} de {self.client_address[0]} ({len(corpo)} bytes)')
        if self.path.startswith('/log'):
            with open(os.path.join(AQUI, 'sonda_relatorio.txt'), 'ab') as f:
                f.write(b'\n===== ' + time.strftime('%Y-%m-%d %H:%M:%S').encode() + b' =====\n' + corpo + b'\n')
            print(corpo.decode('utf-8', 'replace'), flush=True)
        self.responder(b'gravado', 'text/plain')

    def log_message(self, *a):
        pass


if __name__ == '__main__':
    anotar(f'servidor da sonda ouvindo na porta {PORTA}')
    http.server.ThreadingHTTPServer(('0.0.0.0', PORTA), H).serve_forever()
