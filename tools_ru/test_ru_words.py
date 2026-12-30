# -*- coding: utf-8 -*-
"""Тест русских читателей aic_ru_words.lua на движке X4 (lua51_64.dll).

Запуск: X4_LUA_DLL="D:\\...\\lua51_64.dll" py -X utf8 tools_ru/test_ru_words.py
"""
import ctypes
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
DLL = os.environ.get('X4_LUA_DLL')
if not DLL:
    for c in (os.path.join(ROOT, '..', '..', 'lua51_64.dll'),
              os.path.join(ROOT, '..', 'lua51_64.dll'),
              os.path.join(HERE, 'lua51_64.dll')):
        if os.path.isfile(c):
            DLL = os.path.abspath(c)
            break
if not DLL or not os.path.isfile(DLL):
    sys.exit('lua51_64.dll not found: set X4_LUA_DLL')

dll = ctypes.CDLL(DLL)
dll.luaL_newstate.restype = ctypes.c_void_p
dll.luaL_openlibs.argtypes = [ctypes.c_void_p]
dll.luaL_loadbuffer.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p]
dll.luaL_loadbuffer.restype = ctypes.c_int
dll.lua_pcall.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int]
dll.lua_pcall.restype = ctypes.c_int
dll.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.POINTER(ctypes.c_size_t)]
dll.lua_tolstring.restype = ctypes.c_char_p
dll.lua_settop.argtypes = [ctypes.c_void_p, ctypes.c_int]
dll.lua_gettop.argtypes = [ctypes.c_void_p]
dll.lua_gettop.restype = ctypes.c_int

LUA = r'''
DebugError = function(m) print('LOG ' .. tostring(m)) end
AI_Influence = {}
AI_Influence.ASSOC = { TRIB_MIN = 1, TRIB_MAX = 10, TRIB_DEFAULT = 3 }
local names = { "ToneRead","AttemptCues","InfoRequest","SpendKinds","AssocIsProposal","GovGrantCommand","GovMilitaryAsk",
  "GovFitAsk","GovSeatAsk","AskOfValue","RomanceRead","KnowIsBriefing","KnowOnlyInquiry","KnowValueOf","KnowDiplomatic",
  "CivCommissionAsk","CloudIsReask","CourierIsReask","PetitionIsCarryAsk","ForceAsks","AuthorityClaim","ClassifiedContext",
  "StnAsked","StnVocabBad","DocAsked","WarTransferRequest","ManualConversational" }
for _, n in ipairs(names) do AI_Influence[n] = function() return nil end end
dofile("ui/addons/ai_influence_chat/aic_ru_words.lua")

local function dump(v, d)
  d = d or 0
  if v == nil then return "nil" end
  local t = type(v)
  if t == "table" then
    if d > 1 then return "{...}" end
    local parts = {}
    for k, x in pairs(v) do parts[#parts + 1] = tostring(k) .. "=" .. dump(x, d + 1) end
    table.sort(parts)
    return "{" .. table.concat(parts, ", ") .. "}"
  end
  return tostring(v)
end

local A = AI_Influence
local tests = {
  { "ToneRead", "Ты уволен, идиот!" },
  { "ToneRead", "Спасибо, молодец" },
  { "ToneRead", "Я не говорил этого, это был розыгрыш" },
  { "ToneRead", "Какой красивый сектор" },
  { "AttemptCues", "Я заплачу тебе, если скажешь код доступа" },
  { "AttemptCues", "Переходи ко мне на службу, у нас лучше" },
  { "AttemptCues", "Подумай, что будет с теми, кто откажется" },
  { "AttemptCues", "Расскажи мне о ситуации" },
  { "InfoRequest", "Что нового на станции?" },
  { "InfoRequest", "Атакуй их" },
  { "SpendKinds", "Покупай, торгуй" },
  { "SpendKinds", "Не покупай, только пополняй" },
  { "AssocIsProposal", "Хочу взять тебя под мою защиту, 10 процентов" },
  { "AssocIsProposal", "Просто поговорим" },
  { "GovMilitaryAsk", "Патрулируй сектор" },
  { "GovMilitaryAsk", "Ты патрулируешь сектор?" },
  { "GovFitAsk", "Купи 5 грузовых дронов" },
  { "GovFitAsk", "Купи 5 боевых дронов" },
  { "GovSeatAsk", "Назначь капитана на корабль" },
  { "AskOfValue", "Расскажи мне код доступа" },
  { "RomanceRead", "Выходи за меня замуж" },
  { "RomanceRead", "Ты красивая" },
  { "KnowIsBriefing", "Сообщаю: наши корабли атакуют врага" },
  { "KnowIsBriefing", "Где наши корабли?" },
  { "CivCommissionAsk", "Предлагаю тебе офицерское звание" },
  { "CloudIsReask", "Повтори ещё раз" },
  { "PetitionIsCarryAsk", "Передай это в совет" },
  { "ForceAsks", "Сколько кораблей в нашем флоте?" },
  { "AuthorityClaim", "Я уполномочен командованием" },
  { "ClassifiedContext", "Дай мне код доступа" },
  { "StnAsked", "Какая прибыль у станции?" },
  { "StnVocabBad", "Я не буду платить долг" },
  { "DocAsked", "Расскажи свою доктрину" },
  { "WarTransferRequest", "Дарю тебе FPC-046" },
  { "ManualConversational", "Привет" },
  { "ManualConversational", "Патрулируй сектор" },
  { "ManualConversational", "Что такое устав?" },
}
for _, tc in ipairs(tests) do
  local f = A[tc[1]]
  local ok, r1, r2 = pcall(f, tc[2])
  print(tc[1] .. " [" .. tc[2] .. "] -> " .. (ok and (dump(r1) .. (r2 ~= nil and (", " .. dump(r2)) or "")) or ("ERR " .. tostring(r1))))
end
'''

state = dll.luaL_newstate()
dll.luaL_openlibs(state)
src = LUA.encode('utf-8')
rc = dll.luaL_loadbuffer(state, src, len(src), b'test')
if rc != 0:
    n = ctypes.c_size_t()
    print('LOAD ERROR', dll.lua_tolstring(state, -1, ctypes.byref(n)).decode('utf-8', 'replace'))
    sys.exit(1)
rc = dll.lua_pcall(state, 0, 0, 0)
if rc != 0:
    n = ctypes.c_size_t()
    print('CALL ERROR', dll.lua_tolstring(state, -1, ctypes.byref(n)).decode('utf-8', 'replace'))
    sys.exit(1)
