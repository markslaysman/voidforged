"""Read a Lua table literal file ("return { ... }") as Python data.

Enough for MacroQuest/Triune config files: tables with ["key"]=value,
key=value or positional values; strings, numbers, true/false/nil; -- comments.
Tables whose keys are all 1..n become lists. Nothing is executed.
"""

import re

_TOKEN = re.compile(r"""
    \s+ | --\[\[.*?\]\] | --[^\n]* |
    (?P<str>"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*') |
    (?P<num>-?(?:0x[0-9a-fA-F]+|\d+\.?\d*(?:[eE][-+]?\d+)?|\.\d+)) |
    (?P<name>[A-Za-z_][A-Za-z0-9_]*) |
    (?P<sym>[{}\[\]=,;])
""", re.S | re.X)

_ESC = {"n": "\n", "t": "\t", "r": "\r", "\\": "\\", '"': '"', "'": "'"}


def _tokens(text):
    pos = 0
    out = []
    while pos < len(text):
        m = _TOKEN.match(text, pos)
        if not m:
            raise ValueError(f"lua: unexpected {text[pos:pos + 20]!r} at {pos}")
        pos = m.end()
        kind = m.lastgroup
        if kind:
            out.append((kind, m.group(kind)))
    return out


def _unquote(s):
    body = s[1:-1]
    return re.sub(r"\\(.)", lambda m: _ESC.get(m.group(1), m.group(1)), body)


class _Parser:
    def __init__(self, toks):
        self.t = toks
        self.i = 0

    def peek(self):
        return self.t[self.i] if self.i < len(self.t) else (None, None)

    def take(self, want=None):
        tok = self.peek()
        if want and tok[1] != want:
            raise ValueError(f"lua: expected {want!r}, got {tok[1]!r}")
        self.i += 1
        return tok

    def value(self):
        kind, v = self.peek()
        if v == "{":
            return self.table()
        self.i += 1
        if kind == "str":
            return _unquote(v)
        if kind == "num":
            return int(v, 16) if v.lower().startswith(("0x", "-0x")) else (float(v) if any(ch in v for ch in ".eE") else int(v))
        if kind == "name":
            return {"true": True, "false": False, "nil": None}.get(v, v)
        raise ValueError(f"lua: unexpected {v!r}")

    def table(self):
        self.take("{")
        d = {}
        n = 0
        while self.peek()[1] != "}":
            kind, v = self.peek()
            if v == "[":
                self.take("[")
                key = self.value()
                self.take("]")
                self.take("=")
                d[key] = self.value()
            elif kind == "name" and self.i + 1 < len(self.t) and self.t[self.i + 1][1] == "=":
                self.i += 2
                d[v] = self.value()
            else:
                n += 1
                d[n] = self.value()
            if self.peek()[1] in (",", ";"):
                self.i += 1
        self.take("}")
        if d and all(isinstance(k, int) for k in d) and sorted(d) == list(range(1, len(d) + 1)):
            return [d[k] for k in range(1, len(d) + 1)]
        return d


def load(path):
    text = open(path, encoding="utf-8", errors="replace").read()
    toks = _tokens(text)
    p = _Parser(toks)
    if p.peek() == ("name", "return"):
        p.i += 1
    return p.value()
