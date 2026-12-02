# Psicopata: le o log gravado pelo addon (SavedVariables) e mostra um
# relatorio. O WoW ignora este arquivo (nao esta no TOC). Criado por CLAD Holland.
#
# Uso:
#   python -I lerlog.py                 # sessao mais recente, achando o arquivo sozinho
#   python -I lerlog.py --sessao 2      # outra sessao (1 = mais antiga)
#   python -I lerlog.py --tudo          # rastro e autoteste completos
#   python -I lerlog.py --arquivo X.lua # outro arquivo
#
# O arquivo fica em WTF\Account\<conta>\SavedVariables\Psicopata.lua e so e
# atualizado quando o jogo grava: /reload (/psicopata salvar), troca de
# personagem ou saida do jogo.
import glob
import os
import re
import sys
import time

# Tools -> Psicopata -> AddOns -> Interface -> pasta do cliente (_forever_), onde fica a WTF
CLIENT_DIR = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), *([os.pardir] * 4)))
DEFAULT_GLOB = os.path.join(CLIENT_DIR, "WTF", "Account", "*", "SavedVariables", "Psicopata.lua")
ADDON = "Psicopata"
VARIABLE = "PsicopataLog"

NUMBER = re.compile(r"-?(?:0[xX][0-9a-fA-F]+|\d+\.?\d*(?:[eE][-+]?\d+)?|\.\d+(?:[eE][-+]?\d+)?)")
NAME_EQ = re.compile(r"([A-Za-z_][A-Za-z0-9_]*)\s*=(?!=)")
DIGITS = re.compile(r"\d{1,3}")


class Parser:
    def __init__(self, text):
        self.s = text
        self.i = 0
        self.n = len(text)

    def ws(self):
        while self.i < self.n:
            c = self.s[self.i]
            if c in " \t\r\n":
                self.i += 1
            elif self.s.startswith("--", self.i):
                if self.s.startswith("--[[", self.i):
                    j = self.s.find("]]", self.i + 4)
                    self.i = self.n if j < 0 else j + 2
                else:
                    j = self.s.find("\n", self.i)
                    self.i = self.n if j < 0 else j + 1
            else:
                break

    def value(self):
        self.ws()
        c = self.s[self.i]
        if c == "{":
            return self.table()
        if c in "\"'":
            return self.string()
        for word, val in (("true", True), ("false", False), ("nil", None)):
            if self.s.startswith(word, self.i):
                self.i += len(word)
                return val
        m = NUMBER.match(self.s, self.i)
        if m:
            self.i = m.end()
            t = m.group(0)
            if "x" in t.lower():
                return int(t, 16)
            return float(t) if any(ch in t for ch in ".eE") else int(t)
        raise ValueError("valor inesperado na posição %d: %r" % (self.i, self.s[self.i:self.i + 40]))

    def string(self):
        q = self.s[self.i]
        self.i += 1
        out = []
        while True:
            c = self.s[self.i]
            if c == "\\":
                nx = self.s[self.i + 1]
                if nx == "n":
                    out.append("\n")
                    self.i += 2
                elif nx == "t":
                    out.append("\t")
                    self.i += 2
                elif nx == "r":
                    out.append("\r")
                    self.i += 2
                elif nx == "\n":
                    out.append("\n")
                    self.i += 2
                elif nx.isdigit():
                    m = DIGITS.match(self.s, self.i + 1)
                    out.append(chr(int(m.group(0))))
                    self.i = m.end()
                else:
                    out.append(nx)
                    self.i += 2
            elif c == q:
                self.i += 1
                break
            else:
                out.append(c)
                self.i += 1
        return "".join(out)

    def table(self):
        self.i += 1
        arr, d = [], {}
        while True:
            self.ws()
            if self.s[self.i] == "}":
                self.i += 1
                break
            if self.s[self.i] == "[":
                self.i += 1
                k = self.value()
                self.ws()
                assert self.s[self.i] == "]", "esperava ]"
                self.i += 1
                self.ws()
                assert self.s[self.i] == "=", "esperava ="
                self.i += 1
                d[k] = self.value()
            else:
                m = NAME_EQ.match(self.s, self.i)
                if m and m.group(1) not in ("true", "false", "nil"):
                    self.i = m.end()
                    d[m.group(1)] = self.value()
                else:
                    arr.append(self.value())
            self.ws()
            if self.i < self.n and self.s[self.i] in ",;":
                self.i += 1
        if arr and not d:
            return arr
        for idx, v in enumerate(arr, 1):
            d[idx] = v
        return d


def parse_file(text):
    p = Parser(text)
    result = {}
    while True:
        p.ws()
        if p.i >= p.n:
            break
        m = NAME_EQ.match(p.s, p.i)
        if not m:
            raise ValueError("esperava NOME = valor na posição %d" % p.i)
        p.i = m.end()
        result[m.group(1)] = p.value()
    return result


def as_list(v):
    if v is None:
        return []
    if isinstance(v, list):
        return v
    if isinstance(v, dict):
        return [v[k] for k in sorted(v, key=lambda x: (not isinstance(x, int), x))]
    return [v]


def lines(text, limit):
    parts = str(text or "").splitlines()
    out = parts[:limit]
    if len(parts) > limit:
        out.append("... (+%d linhas)" % (len(parts) - limit))
    return out


def main():
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    args = sys.argv[1:]
    path = None
    which = None
    full = "--tudo" in args
    if "--arquivo" in args:
        path = args[args.index("--arquivo") + 1]
    if "--sessao" in args:
        which = int(args[args.index("--sessao") + 1])
    if not path:
        found = sorted(glob.glob(DEFAULT_GLOB), key=os.path.getmtime, reverse=True)
        if not found:
            print("Nenhum %s.lua encontrado em %s" % (ADDON, DEFAULT_GLOB))
            print("O jogo ainda não gravou: entre no jogo com o addon e use /psicopata salvar (ou saia do jogo).")
            return 1
        path = found[0]
    st = os.stat(path)
    age = time.time() - st.st_mtime
    print("arquivo:", path)
    print("gravado em: %s (há %d min)" % (time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(st.st_mtime)), age // 60))
    data = parse_file(open(path, encoding="utf-8", errors="replace").read())
    log = data.get(VARIABLE)
    if not isinstance(log, dict):
        print("O arquivo não tem %s (versão do addon sem o log?)." % VARIABLE)
        return 1
    sessions = as_list(log.get("sessions"))
    print("sessões no log: %d" % len(sessions))
    for i, s in enumerate(sessions, 1):
        print("  %d: %s .. %s  %s  addon %s%s  erros %d" % (
            i, s.get("start"), s.get("stop") or "(sem fim: jogo aberto ou travou)", s.get("char"),
            s.get("addon"), (" (código %s)" % s.get("code")) if s.get("code") else "", len(as_list(s.get("errors")))))
    if not sessions:
        return 0
    s = sessions[(which or len(sessions)) - 1]
    print()
    print("=" * 78)
    print("SESSÃO %s  %s .. %s" % (which or len(sessions), s.get("start"), s.get("stop") or "?"))
    print("personagem %s (%s, nível %s)  addon %s%s  cliente %s (interface %s, %s)" % (
        s.get("char"), s.get("class"), s.get("level"), s.get("addon"),
        (" (código %s)" % s.get("code")) if s.get("code") else "", s.get("build"), s.get("interface"), s.get("locale")))

    diag = s.get("diag") or {}
    if diag:
        print()
        print("--- DIAGNÓSTICO (%s, %s)" % (diag.get("reason"), diag.get("at")))
        missing = [k for k, v in (diag.get("api") or {}).items() if v == "AUSENTE"]
        print("APIs ausentes:", ", ".join(sorted(missing)) if missing else "nenhuma")
        print("manipulador de erros:", diag.get("errorHandler"), "| instância:", diag.get("instance"),
              "| menu nas opções do jogo:", diag.get("settings"))
        print("chat:", diag.get("chat"))
        if diag.get("escondido"):
            print("avisos escondidos:", diag.get("escondido"))
        print("jogador:", diag.get("me"))
        print("lugar:", diag.get("place"))
        ex = diag.get("examples") or {}
        print("exemplo de abate:  ", ex.get("kill"))
        print("exemplo de derrota:", ex.get("death"))
        print("dados:", diag.get("data"))
        print("addons:", {k: v for k, v in (diag.get("addons") or {}).items() if v})
        if full:
            print("opções:", diag.get("options"))
            print("APIs:", diag.get("api"))

    test = s.get("selftest")
    if test:
        print()
        print("--- AUTOTESTE (%s): %s ok, %s com erro, %s passos" % (test.get("at"), test.get("ok"), test.get("fail"), test.get("steps")))
        for r in as_list(test.get("results")):
            if full or str(r).startswith("ERRO") or " - " in str(r):
                print("  " + str(r))

    errors = as_list(s.get("errors"))
    mine = [e for e in errors if e.get("mine")]
    other = [e for e in errors if not e.get("mine")]
    print()
    print("--- ERROS DO ADDON: %d" % len(mine))
    for e in mine:
        print()
        print("[%s] x%s  tipo=%s  onde=%s" % (e.get("at"), e.get("n"), e.get("kind"), e.get("where")))
        print("  " + str(e.get("msg")))
        if e.get("stack"):
            print("  pilha:")
            for ln in lines(e.get("stack"), 14):
                print("    " + ln)
        if e.get("locals"):
            print("  variáveis:")
            for ln in lines(e.get("locals"), 16 if not full else 200):
                print("    " + ln)
    print()
    print("--- ERROS DE OUTROS ADDONS: %d" % len(other))
    for e in other:
        print("  [%s] x%s %s: %s" % (e.get("at"), e.get("n"), e.get("addon"), lines(e.get("msg"), 1)[0] if e.get("msg") else ""))

    counts = s.get("counts")
    if isinstance(counts, dict) and counts:
        print()
        print("--- CONTADORES (vezes nesta sessão, sem limite)")
        for k in sorted(counts, key=str):
            print("  %-50s %s" % (k, counts[k]))

    trace = as_list(s.get("trace"))
    print()
    show = trace if full else trace[-80:]
    print("--- RASTRO: %d linhas%s" % (len(trace), "" if full or len(trace) <= 80 else " (últimas 80; --tudo mostra todas)"))
    for t in show:
        print("  " + str(t))

    # erros de carregamento (arquivos do TOC, XML) ficam no log do proprio jogo
    framexml = os.path.join(os.path.dirname(path), *([os.pardir] * 4), "Logs", "FrameXML.log")
    framexml = os.path.normpath(framexml)
    if os.path.isfile(framexml):
        hits = [ln.rstrip() for ln in open(framexml, encoding="utf-8", errors="replace") if ADDON in ln]
        print()
        print("--- Logs\\FrameXML.log (gravado em %s): %d linhas sobre o addon" % (
            time.strftime("%Y-%m-%d %H:%M", time.localtime(os.path.getmtime(framexml))), len(hits)))
        for ln in hits[-20:]:
            print("  " + ln)
    return 0


if __name__ == "__main__":
    sys.exit(main())
