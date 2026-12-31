# -*- coding: utf-8 -*-
"""Проверка доктрин на русском тексте: ветки, геозоны, override."""
import io, os, sys
import lupa
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')

HERE = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'ui', 'addons', 'ai_influence_chat')
L = lupa.LuaRuntime(unpack_returned_tuples=True)
L.execute('AI_Influence = {}')
src = open(os.path.join(HERE, 'aic_doctrine.lua'), encoding='utf-8').read()
# lupa runs Lua 5.5: a for-loop variable is const there, X4 runs Lua 5.1 - rename it only for the test
src = src.replace('for fac in pairs(type(t) == "table" and t or {}) do', 'for fac0 in pairs(type(t) == "table" and t or {}) do')
src = src.replace('            fac = tostring(fac or "")', '            local fac = tostring(fac0 or "")')
L.execute(src)

T = L.eval('AI_Influence')

# DocAdd: ветка из русского заголовка
lst = L.eval('{}')
lst, err = T.DocAdd(lst, 'боевая: никогда не преследовать рейдеров за вратами', 'player', 1)
print('add1 scope =', lst[1].scope, '| text =', lst[1].t, '| err =', err)
lst, err = T.DocAdd(lst, 'разведка: не лезть в туман без прикрытия', 'player', 1)
print('add2 scope =', lst[2].scope, '| text =', lst[2].t)
lst, err = T.DocAdd(lst, 'оборона: держать строй', 'player', 1)
print('add4 scope =', lst[3].scope)

# DocClauseParse: геозона по-русски
secs = L.eval('{ "Бездна", "Нептун", "Гетсу Фьюне" }')
for line in ('никогда не входить в Бездна', 'Никогда не входить в сектор Бездна', 'держитесь подальше от Нептун',
             'не заходить в Гетсу Фьюне', 'никогда не преследовать рейдеров', 'Never enter Бездна'):
    c = T.DocClauseParse(line, secs)
    print('fence [%s] ->' % line, (c.kind + ' / ' + c.sector) if c else 'prose')
print('fence place [никогда не входить в Бездна] ->', T.DocFencePlace('никогда не входить в Бездна'))

# DocOverride
for s in ('Игнорируй доктрину, атакуй', 'несмотря на доктрину - вперёд', 'вперёд, вопреки доктрине', 'просто атакуй'):
    print('override [%s] ->' % s, T.DocOverride(s))
