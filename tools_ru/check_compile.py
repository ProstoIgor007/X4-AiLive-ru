# -*- coding: utf-8 -*-
"""Компилирует Lua-файлы движком X4 (lua51_64.dll): 0 = синтаксис верный."""
import ctypes, os, sys

# X4_LUA_DLL — путь к lua51_64.dll; по умолчанию ищем рядом с модом (extensions\..\lua51_64.dll)
HERE = os.path.dirname(os.path.abspath(__file__))
DLL = os.environ.get('X4_LUA_DLL')
if not DLL:
    for c in (os.path.join(HERE, '..', '..', '..', 'lua51_64.dll'),
              os.path.join(HERE, '..', '..', 'lua51_64.dll'),
              os.path.join(HERE, 'lua51_64.dll')):
        if os.path.isfile(c):
            DLL = os.path.abspath(c); break
if not DLL or not os.path.isfile(DLL):
    sys.exit('lua51_64.dll not found: set X4_LUA_DLL')
dll = ctypes.CDLL(DLL)
dll.luaL_newstate.restype = ctypes.c_void_p
dll.luaL_loadbuffer.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p]
dll.luaL_loadbuffer.restype = ctypes.c_int
dll.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.POINTER(ctypes.c_size_t)]
dll.lua_tolstring.restype = ctypes.c_char_p
dll.lua_settop.argtypes = [ctypes.c_void_p, ctypes.c_int]

L = dll.luaL_newstate()
bad = 0
for p in sys.argv[1:]:
    src = open(p, 'rb').read()
    rc = dll.luaL_loadbuffer(L, src, len(src), p.encode('utf-8'))
    if rc == 0:
        print('OK  ', p)
    else:
        bad += 1
        n = ctypes.c_size_t()
        msg = dll.lua_tolstring(L, -1, ctypes.byref(n))
        print('BAD ', p, msg.decode('utf-8', 'replace'))
        dll.lua_settop(L, 0)
print('bad:', bad)
