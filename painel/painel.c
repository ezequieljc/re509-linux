/*
 * painel - interface web do RE509 (terminal + Wi-Fi + sistema).
 *
 * Um processo so, sem threads: poll() em cima do socket de escuta, das
 * conexoes HTTP e dos terminais (pty). Feito pra caber no RE509
 * (MIPS 530 MHz, pouca RAM) e compilar estatico com musl.
 *
 *   painel [-p porta] [-w pasta_web] [-c pasta_conf]
 *   painel --definir-senha [-c pasta_conf]      (le a senha da entrada)
 *
 * Seguranca: login com senha (crypt SHA-512 em pasta_conf/web.senha),
 * cookie de sessao HttpOnly/SameSite=Strict e cabecalho X-Painel
 * obrigatorio em todo POST (bloqueia requisicoes vindas de outros sites).
 * Nao tem HTTPS: use so na rede de casa.
 */
#define _GNU_SOURCE
#include <ctype.h>
#include <crypt.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <pty.h>
#include <signal.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define MAX_CLIENTES 32
#define MAX_TERMS 4
#define MAX_SESSOES 8
#define MAX_PEDIDO (256 * 1024)
#define TAM_ANEL (128 * 1024)
#define ESPERA_LEITURA 20      /* s: long-poll do terminal */
#define TERM_OCIOSO 600        /* s sem ninguem lendo -> fecha o terminal */
#define DURACAO_SESSAO (12 * 3600)

static const char *dir_web = "/data/servidor/web";
static const char *dir_conf = "/data/servidor";
static const char *prog_wifi = "/data/servidor/wifi";
static int porta = 8080;
static const char *raiz_debian = "/data/debian";   /* Debian 12 opcional (docs/debian.md) */

static int tem_debian(void) {
    char c[512]; snprintf(c, sizeof c, "%s/bin/bash", raiz_debian);
    return access(c, X_OK) == 0;
}

/* ------------------------------------------------------------ utilidades */

static long agora(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (long)t.tv_sec;
}

typedef struct { char *p; size_t n, cap; } buf_t;

static void buf_add(buf_t *b, const void *d, size_t n) {
    if (b->n + n + 1 > b->cap) {
        size_t c = b->cap ? b->cap : 1024;
        while (c < b->n + n + 1) c *= 2;
        char *q = realloc(b->p, c);
        if (!q) return;
        b->p = q; b->cap = c;
    }
    memcpy(b->p + b->n, d, n);
    b->n += n;
    b->p[b->n] = 0;
}
static void buf_printf(buf_t *b, const char *fmt, ...) {
    char tmp[2048];
    va_list ap; va_start(ap, fmt);
    int n = vsnprintf(tmp, sizeof tmp, fmt, ap);
    va_end(ap);
    if (n > 0) buf_add(b, tmp, n < (int)sizeof tmp ? (size_t)n : sizeof tmp - 1);
}
static void buf_free(buf_t *b) { free(b->p); b->p = NULL; b->n = b->cap = 0; }

static void sem_bloqueio(int fd) { fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK); }

static int ler_arquivo(const char *caminho, buf_t *out, size_t max) {
    int fd = open(caminho, O_RDONLY);
    if (fd < 0) return -1;
    char tmp[8192];
    ssize_t r;
    while ((r = read(fd, tmp, sizeof tmp)) > 0) {
        buf_add(out, tmp, r);
        if (out->n > max) break;
    }
    close(fd);
    return 0;
}

static int aleatorio(void *d, size_t n) {
    int fd = open("/dev/urandom", O_RDONLY);
    if (fd < 0) return -1;
    ssize_t r = read(fd, d, n);
    close(fd);
    return r == (ssize_t)n ? 0 : -1;
}

/* Roda um programa SEM shell (argv direto) e captura a saida. Bloqueia
 * no maximo `limite` segundos. Retorna o codigo de saida ou -1. */
static int rodar(char *const argv[], buf_t *out, int limite) {
    int p[2];
    if (pipe(p) < 0) return -1;
    pid_t pid = fork();
    if (pid < 0) { close(p[0]); close(p[1]); return -1; }
    if (pid == 0) {
        dup2(p[1], 1); dup2(p[1], 2);
        close(p[0]); close(p[1]);
        int nul = open("/dev/null", O_RDONLY);
        if (nul >= 0) { dup2(nul, 0); close(nul); }
        for (int fd = 3; fd < 256; fd++) close(fd);
        execv(argv[0], argv);
        _exit(127);
    }
    close(p[1]);
    long fim = agora() + limite;
    char tmp[4096];
    for (;;) {
        struct pollfd pf = { p[0], POLLIN, 0 };
        long resta = fim - agora();
        if (resta <= 0) { kill(pid, SIGKILL); break; }
        int r = poll(&pf, 1, (int)resta * 1000);
        if (r <= 0) continue;
        ssize_t n = read(p[0], tmp, sizeof tmp);
        if (n <= 0) break;
        if (out->n < 256 * 1024) buf_add(out, tmp, n);
    }
    close(p[0]);
    int st = 0;
    waitpid(pid, &st, 0);
    return WIFEXITED(st) ? WEXITSTATUS(st) : -1;
}

/* ------------------------------------------------------------ senha */

static void caminho_senha(char *s, size_t n) { snprintf(s, n, "%s/web.senha", dir_conf); }

static int senha_confere(const char *senha) {
    char cam[512]; caminho_senha(cam, sizeof cam);
    buf_t h = {0};
    if (ler_arquivo(cam, &h, 512) < 0 || h.n == 0) { buf_free(&h); return 0; }
    while (h.n && (h.p[h.n - 1] == '\n' || h.p[h.n - 1] == '\r')) h.p[--h.n] = 0;
    const char *c = crypt(senha, h.p);
    int ok = c && strcmp(c, h.p) == 0;
    buf_free(&h);
    return ok;
}

static int senha_definir(const char *senha) {
    static const char abc[] = "./0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz";
    unsigned char r[16];
    if (strlen(senha) < 6 || aleatorio(r, sizeof r) < 0) return -1;
    char sal[40] = "$6$";
    for (int i = 0; i < 16; i++) sal[3 + i] = abc[r[i] % 64];
    sal[19] = '$'; sal[20] = 0;
    const char *h = crypt(senha, sal);
    if (!h || strncmp(h, "$6$", 3) != 0) return -1;
    char cam[512], tmp[520];
    caminho_senha(cam, sizeof cam);
    snprintf(tmp, sizeof tmp, "%s.novo", cam);
    int fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (fd < 0) return -1;
    int ok = write(fd, h, strlen(h)) == (ssize_t)strlen(h) && write(fd, "\n", 1) == 1;
    fsync(fd); close(fd);
    if (!ok || rename(tmp, cam) < 0) return -1;
    return 0;
}

/* ------------------------------------------------------------ sessoes */

typedef struct { char token[65]; long expira; } sessao_t;
static sessao_t sessoes[MAX_SESSOES];

static const char *sessao_nova(void) {
    unsigned char r[32];
    if (aleatorio(r, sizeof r) < 0) return NULL;
    int livre = 0; long menor = 0;
    for (int i = 0; i < MAX_SESSOES; i++) {
        if (sessoes[i].expira < agora()) { livre = i; break; }
        if (!menor || sessoes[i].expira < menor) { menor = sessoes[i].expira; livre = i; }
    }
    for (int i = 0; i < 32; i++) sprintf(sessoes[livre].token + 2 * i, "%02x", r[i]);
    sessoes[livre].expira = agora() + DURACAO_SESSAO;
    return sessoes[livre].token;
}

static int sessao_valida(const char *tok) {
    if (!tok || strlen(tok) != 64) return 0;
    for (int i = 0; i < MAX_SESSOES; i++)
        if (sessoes[i].expira > agora() && strcmp(sessoes[i].token, tok) == 0) return 1;
    return 0;
}

static void sessao_apagar(const char *tok) {
    for (int i = 0; tok && i < MAX_SESSOES; i++)
        if (strcmp(sessoes[i].token, tok) == 0) sessoes[i].expira = 0;
}

/* ------------------------------------------------------------ terminais */

typedef struct {
    int ativo, fd, terminou;
    pid_t pid;
    unsigned id;
    unsigned char anel[TAM_ANEL];
    uint64_t total;          /* bytes ja produzidos desde o inicio */
    long ultimo_uso;
} term_t;
static term_t terms[MAX_TERMS];
static unsigned prox_id = 1;

static term_t *term_achar(unsigned id) {
    for (int i = 0; i < MAX_TERMS; i++)
        if (terms[i].ativo && terms[i].id == id) return &terms[i];
    return NULL;
}

static void term_fechar(term_t *t) {
    if (!t->ativo) return;
    if (t->pid > 0) { kill(-t->pid, SIGHUP); kill(t->pid, SIGHUP); }
    if (t->fd >= 0) close(t->fd);
    t->fd = -1;
    t->ativo = 0;
}

static term_t *term_novo(int cols, int linhas, int debian) {
    term_t *t = NULL;
    for (int i = 0; i < MAX_TERMS; i++) if (!terms[i].ativo) { t = &terms[i]; break; }
    if (!t) {   /* reaproveita o mais antigo sem uso */
        t = &terms[0];
        for (int i = 1; i < MAX_TERMS; i++) if (terms[i].ultimo_uso < t->ultimo_uso) t = &terms[i];
        term_fechar(t);
    }
    struct winsize ws = { (unsigned short)(linhas > 0 ? linhas : 24), (unsigned short)(cols > 0 ? cols : 80), 0, 0 };
    int fd;
    pid_t pid = forkpty(&fd, NULL, NULL, &ws);
    if (pid < 0) return NULL;
    if (pid == 0) {
        for (int i = 3; i < 256; i++) close(i);
        setenv("TERM", "xterm-256color", 1);
        setenv("HOME", "/root", 1);
        setenv("PATH", "/data/servidor:/data/servidor/bin:/usr/bin:/bin:/usr/sbin:/sbin", 1);
        setenv("PS1", "root@re509:$PWD# ", 1);   /* o ash do aparelho nao entende \u \w */
        chdir("/root");
        if (debian) {   /* o script monta /proc etc. e entra no chroot com bash -l */
            char s[512]; snprintf(s, sizeof s, "%s/debian", dir_conf);
            execl("/bin/sh", "sh", s, (char *)NULL);
        }
        execl("/bin/sh", "-sh", (char *)NULL);
        _exit(127);
    }
    sem_bloqueio(fd);
    memset(t, 0, sizeof *t);
    t->ativo = 1; t->fd = fd; t->pid = pid; t->id = prox_id++;
    t->ultimo_uso = agora();
    return t;
}

static void term_ler_pty(term_t *t) {
    unsigned char tmp[4096];
    for (;;) {
        ssize_t n = read(t->fd, tmp, sizeof tmp);
        if (n > 0) {
            for (ssize_t i = 0; i < n; i++) t->anel[(t->total + i) % TAM_ANEL] = tmp[i];
            t->total += n;
            continue;
        }
        if (n < 0 && (errno == EAGAIN || errno == EINTR)) return;
        t->terminou = 1;   /* EOF ou EIO: o shell saiu */
        close(t->fd); t->fd = -1;
        return;
    }
}

/* ------------------------------------------------------------ HTTP */

typedef struct {
    int fd, ativo;
    buf_t in, out;
    size_t enviado;
    int pronto_para_enviar;
    /* long-poll de terminal pendente */
    int esperando;
    unsigned term_id;
    uint64_t pos;
    long prazo;
} cliente_t;
static cliente_t clientes[MAX_CLIENTES];

typedef struct {
    char metodo[8], caminho[512], query[512];
    const char *corpo; size_t corpo_n;
    const char *cookie, *aceita_gzip, *x_painel;
} pedido_t;

static const char *cabecalho(const char *cab, const char *nome, char *dest, size_t n) {
    size_t ln = strlen(nome);
    for (const char *l = cab; l && *l; ) {
        const char *fim = strstr(l, "\r\n");
        if (!fim) break;
        if ((size_t)(fim - l) > ln && strncasecmp(l, nome, ln) == 0 && l[ln] == ':') {
            const char *v = l + ln + 1;
            while (*v == ' ') v++;
            size_t m = fim - v; if (m >= n) m = n - 1;
            memcpy(dest, v, m); dest[m] = 0;
            return dest;
        }
        l = fim + 2;
    }
    return NULL;
}

static int param(const char *q, const char *nome, char *dest, size_t n) {
    size_t ln = strlen(nome);
    for (const char *p = q; p && *p; ) {
        if (strncmp(p, nome, ln) == 0 && p[ln] == '=') {
            p += ln + 1;
            size_t i = 0;
            while (*p && *p != '&' && i + 1 < n) dest[i++] = *p++;
            dest[i] = 0;
            return 1;
        }
        p = strchr(p, '&'); if (p) p++;
    }
    return 0;
}

static const char *cookie_sessao(const char *cookies, char *dest, size_t n) {
    if (!cookies) return NULL;
    const char *p = strstr(cookies, "sessao=");
    if (!p) return NULL;
    p += 7;
    size_t i = 0;
    while (*p && *p != ';' && i + 1 < n) dest[i++] = *p++;
    dest[i] = 0;
    return dest;
}

static void responder(cliente_t *c, int cod, const char *tipo, const char *extra,
                      const void *corpo, size_t n) {
    const char *txt = cod == 200 ? "OK" : cod == 204 ? "No Content" : cod == 400 ? "Bad Request" :
                      cod == 401 ? "Unauthorized" : cod == 403 ? "Forbidden" : cod == 404 ? "Not Found" :
                      cod == 409 ? "Conflict" : cod == 413 ? "Payload Too Large" : "Internal Server Error";
    buf_printf(&c->out, "HTTP/1.1 %d %s\r\nContent-Type: %s\r\nContent-Length: %zu\r\n"
               "Connection: close\r\nX-Content-Type-Options: nosniff\r\n"
               "X-Frame-Options: DENY\r\nReferrer-Policy: no-referrer\r\n%s\r\n",
               cod, txt, tipo, n, extra ? extra : "");
    if (n) buf_add(&c->out, corpo, n);
    c->pronto_para_enviar = 1;
}
static void responder_txt(cliente_t *c, int cod, const char *s) {
    responder(c, cod, "text/plain; charset=utf-8", "Cache-Control: no-store\r\n", s, strlen(s));
}

static void servir_arquivo(cliente_t *c, const pedido_t *p) {
    const char *nome = p->caminho[1] ? p->caminho + 1 : "index.html";
    for (const char *s = nome; *s; s++)          /* so nomes simples, nada de ../ */
        if (!(isalnum((unsigned char)*s) || *s == '.' || *s == '-' || *s == '_') || (s[0] == '.' && s[1] == '.')) {
            responder_txt(c, 404, "nao encontrado"); return;
        }
    const char *ext = strrchr(nome, '.');
    const char *tipo = !ext ? "application/octet-stream" :
        !strcmp(ext, ".html") ? "text/html; charset=utf-8" :
        !strcmp(ext, ".js") ? "application/javascript; charset=utf-8" :
        !strcmp(ext, ".css") ? "text/css; charset=utf-8" :
        !strcmp(ext, ".png") ? "image/png" : !strcmp(ext, ".svg") ? "image/svg+xml" : "application/octet-stream";
    char cam[1024];
    buf_t d = {0};
    int gz = 0;
    if (p->aceita_gzip && strstr(p->aceita_gzip, "gzip")) {
        snprintf(cam, sizeof cam, "%s/%s.gz", dir_web, nome);
        if (ler_arquivo(cam, &d, 4 << 20) == 0) gz = 1;
    }
    if (!gz) {
        snprintf(cam, sizeof cam, "%s/%s", dir_web, nome);
        if (ler_arquivo(cam, &d, 4 << 20) < 0) { responder_txt(c, 404, "nao encontrado"); return; }
    }
    char extra[256];
    snprintf(extra, sizeof extra, "%sCache-Control: %s\r\nContent-Security-Policy: default-src 'self'; style-src 'self' 'unsafe-inline'\r\n",
             gz ? "Content-Encoding: gzip\r\nVary: Accept-Encoding\r\n" : "",
             ext && !strcmp(ext, ".html") ? "no-cache" : "max-age=3600");
    responder(c, 200, tipo, extra, d.p, d.n);
    buf_free(&d);
}

/* devolve o que o terminal produziu a partir de `pos` */
static void term_responder(cliente_t *c, term_t *t, uint64_t pos) {
    uint64_t ini = pos;
    if (ini > t->total) ini = t->total;
    if (t->total - ini > TAM_ANEL) ini = t->total - TAM_ANEL;
    size_t n = (size_t)(t->total - ini);
    unsigned char *d = malloc(n ? n : 1);
    for (size_t i = 0; i < n; i++) d[i] = t->anel[(ini + i) % TAM_ANEL];
    char extra[160];
    snprintf(extra, sizeof extra, "Cache-Control: no-store\r\nX-Pos: %llu\r\nX-Fim: %d\r\n",
             (unsigned long long)t->total, t->terminou && t->fd < 0);
    responder(c, 200, "application/octet-stream", extra, d, n);
    free(d);
    c->esperando = 0;
}

/* corpo "linha1\nlinha2" -> separa em duas strings (sem \r) */
static int duas_linhas(const pedido_t *p, char *a, size_t na, char *b, size_t nb) {
    const char *nl = memchr(p->corpo, '\n', p->corpo_n);
    size_t la = nl ? (size_t)(nl - p->corpo) : p->corpo_n;
    if (la >= na) return 0;
    memcpy(a, p->corpo, la); a[la] = 0;
    if (la && a[la - 1] == '\r') a[la - 1] = 0;
    b[0] = 0;
    if (nl) {
        size_t lb = p->corpo_n - la - 1;
        if (lb >= nb) return 0;
        memcpy(b, nl + 1, lb); b[lb] = 0;
        size_t m = strlen(b);
        while (m && (b[m - 1] == '\n' || b[m - 1] == '\r')) b[--m] = 0;
    }
    return 1;
}

static void api(cliente_t *c, pedido_t *p) {
    char tok[80];
    int post = strcmp(p->metodo, "POST") == 0;
    const char *rota = p->caminho + 4;   /* depois de "/api" */

    if (post && !p->x_painel) { responder_txt(c, 403, "falta o cabecalho X-Painel"); return; }

    if (!strcmp(rota, "/entrar") && post) {
        char senha[256];
        if (p->corpo_n >= sizeof senha) { responder_txt(c, 400, "senha grande demais"); return; }
        memcpy(senha, p->corpo, p->corpo_n); senha[p->corpo_n] = 0;
        char cam[512]; struct stat st; caminho_senha(cam, sizeof cam);
        if (stat(cam, &st) < 0) { responder_txt(c, 409, "sem senha definida: rode painel-senha pelo SSH"); return; }
        if (!senha_confere(senha)) { sleep(1); responder_txt(c, 401, "senha errada"); return; }
        const char *t = sessao_nova();
        if (!t) { responder_txt(c, 500, "erro"); return; }
        char extra[256];
        snprintf(extra, sizeof extra, "Cache-Control: no-store\r\nSet-Cookie: sessao=%s; Path=/; HttpOnly; SameSite=Strict; Max-Age=%d\r\n", t, DURACAO_SESSAO);
        responder(c, 200, "text/plain; charset=utf-8", extra, "ok", 2);
        return;
    }

    if (!sessao_valida(cookie_sessao(p->cookie, tok, sizeof tok))) { responder_txt(c, 401, "entre de novo"); return; }

    if (!strcmp(rota, "/sessao")) { responder_txt(c, 200, "ok"); return; }
    if (!strcmp(rota, "/recursos")) { responder_txt(c, 200, tem_debian() ? "debian=1\n" : "debian=0\n"); return; }
    if (!strcmp(rota, "/sair") && post) {
        sessao_apagar(tok);
        responder(c, 200, "text/plain", "Set-Cookie: sessao=; Path=/; Max-Age=0\r\n", "ok", 2);
        return;
    }

    /* ---- terminal */
    if (!strncmp(rota, "/term/", 6)) {
        char v[32]; unsigned id = param(p->query, "id", v, sizeof v) ? (unsigned)strtoul(v, NULL, 10) : 0;
        const char *acao = rota + 6;
        if (!strcmp(acao, "novo") && post) {
            int cols = param(p->query, "cols", v, sizeof v) ? atoi(v) : 80;
            int lin = param(p->query, "linhas", v, sizeof v) ? atoi(v) : 24;
            int deb = param(p->query, "tipo", v, sizeof v) && !strcmp(v, "debian");
            if (deb && !tem_debian()) { responder_txt(c, 404, "Debian nao instalado"); return; }
            term_t *t = term_novo(cols, lin, deb);
            if (!t) { responder_txt(c, 500, "nao consegui abrir o terminal"); return; }
            char r[32]; snprintf(r, sizeof r, "%u", t->id);
            responder_txt(c, 200, r);
            return;
        }
        term_t *t = term_achar(id);
        if (!t) { responder_txt(c, 404, "terminal fechado"); return; }
        t->ultimo_uso = agora();
        if (!strcmp(acao, "ler")) {
            uint64_t pos = param(p->query, "pos", v, sizeof v) ? strtoull(v, NULL, 10) : 0;
            if (pos < t->total || (t->terminou && t->fd < 0)) { term_responder(c, t, pos); return; }
            c->esperando = 1; c->term_id = id; c->pos = pos; c->prazo = agora() + ESPERA_LEITURA;
            return;
        }
        if (!strcmp(acao, "escrever") && post) {
            if (t->fd >= 0 && p->corpo_n) {
                size_t feito = 0;
                while (feito < p->corpo_n) {
                    ssize_t w = write(t->fd, p->corpo + feito, p->corpo_n - feito);
                    if (w > 0) { feito += w; continue; }
                    if (w < 0 && errno == EAGAIN) { usleep(2000); continue; }
                    break;
                }
            }
            responder(c, 204, "text/plain", "Cache-Control: no-store\r\n", "", 0);
            return;
        }
        if (!strcmp(acao, "tamanho") && post) {
            struct winsize ws = {0};
            ws.ws_col = param(p->query, "cols", v, sizeof v) ? atoi(v) : 80;
            ws.ws_row = param(p->query, "linhas", v, sizeof v) ? atoi(v) : 24;
            if (t->fd >= 0) ioctl(t->fd, TIOCSWINSZ, &ws);
            responder(c, 204, "text/plain", "", "", 0);
            return;
        }
        if (!strcmp(acao, "fechar") && post) { term_fechar(t); responder(c, 204, "text/plain", "", "", 0); return; }
        responder_txt(c, 404, "acao desconhecida");
        return;
    }

    /* ---- Wi-Fi (via o script wifi, sem shell no meio) */
    if (!strncmp(rota, "/wifi/", 6)) {
        const char *acao = rota + 6;
        buf_t o = {0};
        int r = -1;
        char w[256]; snprintf(w, sizeof w, "%s", prog_wifi);
        if (!strcmp(acao, "estado") || !strcmp(acao, "lista") || !strcmp(acao, "procurar")) {
            char *argv[] = { w, (char *)(strcmp(acao, "estado") ? acao : "texto"), NULL };
            r = rodar(argv, &o, 25);
        } else if (!strcmp(acao, "adicionar") && post) {
            char rede[128], senha[128];
            if (!duas_linhas(p, rede, sizeof rede, senha, sizeof senha) || !rede[0]) { responder_txt(c, 400, "mande rede e senha"); return; }
            char *argv[] = { w, "adicionar", rede, senha, NULL };
            r = rodar(argv, &o, 15);
        } else if (!strcmp(acao, "remover") && post) {
            char rede[128], nada[4];
            if (!duas_linhas(p, rede, sizeof rede, nada, sizeof nada) || !rede[0]) { responder_txt(c, 400, "mande a rede"); return; }
            char *argv[] = { w, "remover", rede, NULL };
            r = rodar(argv, &o, 15);
        } else { responder_txt(c, 404, "acao desconhecida"); return; }
        responder(c, r == 0 ? 200 : 409, "text/plain; charset=utf-8", "Cache-Control: no-store\r\n", o.p ? o.p : "", o.n);
        buf_free(&o);
        return;
    }

    /* ---- sistema */
    if (!strcmp(rota, "/sistema")) {
        buf_t o = {0};
        char info[512]; snprintf(info, sizeof info, "%s/info.sh", dir_conf);
        char *argv[] = { "/bin/sh", info, NULL };
        rodar(argv, &o, 15);
        responder(c, 200, "text/plain; charset=utf-8", "Cache-Control: no-store\r\n", o.p ? o.p : "", o.n);
        buf_free(&o);
        return;
    }
    if (!strcmp(rota, "/senha") && post) {
        char atual[256], nova[256];
        if (!duas_linhas(p, atual, sizeof atual, nova, sizeof nova)) { responder_txt(c, 400, "mande a senha atual e a nova"); return; }
        if (!senha_confere(atual)) { sleep(1); responder_txt(c, 401, "senha atual errada"); return; }
        if (senha_definir(nova) < 0) { responder_txt(c, 400, "a senha nova precisa ter pelo menos 6 caracteres"); return; }
        for (int i = 0; i < MAX_SESSOES; i++) if (strcmp(sessoes[i].token, tok)) sessoes[i].expira = 0;
        responder_txt(c, 200, "senha trocada");
        return;
    }
    if (!strcmp(rota, "/reiniciar") && post) {
        responder_txt(c, 200, "reiniciando");
        if (fork() == 0) { sleep(2); sync(); execl("/sbin/reboot", "reboot", (char *)NULL); _exit(1); }
        return;
    }
    responder_txt(c, 404, "rota desconhecida");
}

/* tenta interpretar o pedido acumulado; 0 = ainda falta chegar coisa */
static int processar(cliente_t *c) {
    char *fim_cab = c->in.p ? strstr(c->in.p, "\r\n\r\n") : NULL;
    if (!fim_cab) {
        if (c->in.n > 16384) { responder_txt(c, 400, "cabecalho grande demais"); return 1; }
        return 0;
    }
    size_t tam_cab = fim_cab - c->in.p + 4;
    char v[64];
    char *linha2 = strstr(c->in.p, "\r\n") + 2;   /* existe: fim_cab tambem e "\r\n" */
    fim_cab[2] = 0;                               /* busca so nos cabecalhos */
    size_t corpo_n = cabecalho(linha2, "Content-Length", v, sizeof v) ? strtoul(v, NULL, 10) : 0;
    fim_cab[2] = '\r';
    if (corpo_n > MAX_PEDIDO) { responder_txt(c, 413, "grande demais"); return 1; }
    if (c->in.n < tam_cab + corpo_n) return 0;

    pedido_t p; memset(&p, 0, sizeof p);
    char alvo[1024];
    if (sscanf(c->in.p, "%7s %1023s", p.metodo, alvo) != 2) { responder_txt(c, 400, "pedido invalido"); return 1; }
    char *q = strchr(alvo, '?');
    if (q) { *q = 0; snprintf(p.query, sizeof p.query, "%s", q + 1); }
    snprintf(p.caminho, sizeof p.caminho, "%s", alvo);
    p.corpo = c->in.p + tam_cab;
    p.corpo_n = corpo_n;

    static char ck[512], gz[128], xp[16];
    char *linhas = strstr(c->in.p, "\r\n");
    char salvo = c->in.p[tam_cab - 2];
    c->in.p[tam_cab - 2] = 0;   /* limita a busca de cabecalhos */
    p.cookie = cabecalho(linhas + 2, "Cookie", ck, sizeof ck);
    p.aceita_gzip = cabecalho(linhas + 2, "Accept-Encoding", gz, sizeof gz);
    p.x_painel = cabecalho(linhas + 2, "X-Painel", xp, sizeof xp);
    c->in.p[tam_cab - 2] = salvo;

    if (!strncmp(p.caminho, "/api/", 5)) api(c, &p);
    else if (!strcmp(p.metodo, "GET")) servir_arquivo(c, &p);
    else responder_txt(c, 404, "nao encontrado");
    return 1;
}

static void cliente_fechar(cliente_t *c) {
    if (c->fd >= 0) close(c->fd);
    buf_free(&c->in); buf_free(&c->out);
    memset(c, 0, sizeof *c);
    c->fd = -1;
}

/* ------------------------------------------------------------ main */

static int definir_senha_cli(void) {
    char s[256];
    if (!fgets(s, sizeof s, stdin)) return 1;
    s[strcspn(s, "\r\n")] = 0;
    if (senha_definir(s) < 0) { fprintf(stderr, "erro: a senha precisa ter pelo menos 6 caracteres\n"); return 1; }
    printf("senha do painel definida\n");
    return 0;
}

int main(int argc, char **argv) {
    int so_senha = 0;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "-p") && i + 1 < argc) porta = atoi(argv[++i]);
        else if (!strcmp(argv[i], "-w") && i + 1 < argc) dir_web = argv[++i];
        else if (!strcmp(argv[i], "-c") && i + 1 < argc) dir_conf = argv[++i];
        else if (!strcmp(argv[i], "-x") && i + 1 < argc) prog_wifi = argv[++i];
        else if (!strcmp(argv[i], "-d") && i + 1 < argc) raiz_debian = argv[++i];
        else if (!strcmp(argv[i], "--definir-senha")) so_senha = 1;
        else { fprintf(stderr, "uso: painel [-p porta] [-w web] [-c conf] [-x wifi] [-d raiz_debian] | --definir-senha\n"); return 2; }
    }
    if (so_senha) return definir_senha_cli();

    signal(SIGPIPE, SIG_IGN);
    signal(SIGCHLD, SIG_DFL);
    for (int i = 0; i < MAX_CLIENTES; i++) clientes[i].fd = -1;
    for (int i = 0; i < MAX_TERMS; i++) terms[i].fd = -1;

    int s = socket(AF_INET, SOCK_STREAM, 0);
    int um = 1;
    setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &um, sizeof um);
    struct sockaddr_in a = { .sin_family = AF_INET, .sin_port = htons(porta), .sin_addr.s_addr = htonl(INADDR_ANY) };
    if (bind(s, (struct sockaddr *)&a, sizeof a) < 0 || listen(s, 16) < 0) { perror("bind/listen"); return 1; }
    sem_bloqueio(s);
    fprintf(stderr, "painel ouvindo na porta %d\n", porta);

    for (;;) {
        struct pollfd pf[1 + MAX_CLIENTES + MAX_TERMS];
        int quem[1 + MAX_CLIENTES + MAX_TERMS];   /* >=0 cliente, <0 terminal -(i+1) */
        int n = 0;
        pf[n].fd = s; pf[n].events = POLLIN; quem[n++] = 1000;
        for (int i = 0; i < MAX_CLIENTES; i++) {
            cliente_t *c = &clientes[i];
            if (!c->ativo || c->esperando) continue;
            pf[n].fd = c->fd; pf[n].events = c->pronto_para_enviar ? POLLOUT : POLLIN; quem[n++] = i;
        }
        for (int i = 0; i < MAX_TERMS; i++)
            if (terms[i].ativo && terms[i].fd >= 0) { pf[n].fd = terms[i].fd; pf[n].events = POLLIN; quem[n++] = -(i + 1); }

        poll(pf, n, 1000);
        long t_agora = agora();

        for (int k = 0; k < n; k++) {
            if (!pf[k].revents) continue;
            if (quem[k] == 1000) {
                int fd;
                while ((fd = accept(s, NULL, NULL)) >= 0) {
                    cliente_t *c = NULL;
                    for (int i = 0; i < MAX_CLIENTES; i++) if (!clientes[i].ativo) { c = &clientes[i]; break; }
                    if (!c) { close(fd); continue; }
                    sem_bloqueio(fd);
                    setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &um, sizeof um);
                    memset(c, 0, sizeof *c);
                    c->fd = fd; c->ativo = 1; c->prazo = t_agora + 30;
                }
            } else if (quem[k] < 0) {
                term_ler_pty(&terms[-quem[k] - 1]);
            } else {
                cliente_t *c = &clientes[quem[k]];
                if (c->pronto_para_enviar) {
                    ssize_t w = write(c->fd, c->out.p + c->enviado, c->out.n - c->enviado);
                    if (w > 0) c->enviado += w;
                    if ((w < 0 && errno != EAGAIN) || c->enviado >= c->out.n) cliente_fechar(c);
                } else {
                    char tmp[8192];
                    ssize_t r = read(c->fd, tmp, sizeof tmp);
                    if (r <= 0) { if (r == 0 || errno != EAGAIN) cliente_fechar(c); continue; }
                    buf_add(&c->in, tmp, r);
                    if (c->in.n > MAX_PEDIDO + 16384) { cliente_fechar(c); continue; }
                    processar(c);
                }
            }
        }

        /* long-polls: responde quem tem novidade ou estourou o prazo */
        for (int i = 0; i < MAX_CLIENTES; i++) {
            cliente_t *c = &clientes[i];
            if (!c->ativo) continue;
            if (c->esperando) {
                term_t *t = term_achar(c->term_id);
                if (!t) { c->esperando = 0; responder_txt(c, 404, "terminal fechado"); continue; }
                if (t->total > c->pos || (t->terminou && t->fd < 0) || t_agora >= c->prazo) term_responder(c, t, c->pos);
            } else if (!c->pronto_para_enviar && t_agora > c->prazo) {
                cliente_fechar(c);   /* conexao parada sem mandar pedido */
            }
        }
        /* terminais: recolhe shells mortos e fecha os abandonados */
        for (int i = 0; i < MAX_TERMS; i++) {
            term_t *t = &terms[i];
            if (!t->ativo) continue;
            if (t->pid > 0 && waitpid(t->pid, NULL, WNOHANG) == t->pid) { t->pid = 0; t->terminou = 1; }
            int alguem = 0;
            for (int j = 0; j < MAX_CLIENTES; j++) if (clientes[j].ativo && clientes[j].esperando && clientes[j].term_id == t->id) alguem = 1;
            if (!alguem && t_agora - t->ultimo_uso > TERM_OCIOSO) term_fechar(t);
            else if (t->terminou && t->fd < 0 && !alguem && t_agora - t->ultimo_uso > 30) term_fechar(t);
        }
        /* filhos soltos (reboot); os shells dos terminais sao recolhidos acima */
        for (pid_t z; (z = waitpid(-1, NULL, WNOHANG)) > 0; )
            for (int i = 0; i < MAX_TERMS; i++) if (terms[i].ativo && terms[i].pid == z) { terms[i].pid = 0; terms[i].terminou = 1; }
    }
}
