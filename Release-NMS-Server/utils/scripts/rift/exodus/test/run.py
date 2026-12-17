"""Runs a Lua test file with lupa (Lua 5.1). Usage: python run.py <file.lua> [args...]
The Lua file sees EXO (this folder's parent) and ARGS. Exit code 1 on a Lua error or when the file returns false."""
import os, sys
import lupa.lua51 as l

here = os.path.dirname(os.path.abspath(__file__))
exo = os.path.dirname(here)
L = l.LuaRuntime(unpack_returned_tuples=True)
g = L.globals()
g.EXO = exo
g.ARGS = L.table_from(sys.argv[2:])
L.execute('package.path = EXO .. "/lua_modules/?.lua;" .. EXO .. "/test/?.lua;" .. EXO .. "/../seb_siege/lua_modules/?.lua;" .. package.path')
run = L.eval('function(p) local f, e = loadfile(p) if not f then error(e) end return f() end')
try:
    ok = run(os.path.abspath(sys.argv[1]))
except Exception as e:
    print("LUA ERROR:", e)
    sys.exit(1)
sys.exit(1 if ok is False else 0)
