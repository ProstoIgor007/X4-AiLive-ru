# -*- coding: utf-8 -*-
"""Приказ, написанный моделью JSON-ом внутри текста reply: разбор и чистка текста."""
import io, json as pyjson, os, sys
import lupa
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')

HERE = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'ui', 'addons', 'ai_influence_chat')
src = open(os.path.join(HERE, 'aic_uix.lua'), encoding='utf-8').read()
a = src.index('function AI_Influence.OrdersJsonSpan(s)')
b = src.index('\nfunction AI_Influence.ParseStructuredReply(raw)', a)
fn = src[a:b]

L = lupa.LuaRuntime(unpack_returned_tuples=True)
L.execute('AI_Influence = {}')
L.execute('log = function() end')


def to_lua(o):
    if isinstance(o, dict):
        return L.table_from({k: to_lua(v) for k, v in o.items()})
    if isinstance(o, list):
        return L.table_from([to_lua(v) for v in o])
    return o


def pydecode(s):
    return to_lua(pyjson.loads(s))


L.globals().json = L.table_from({'decode': pydecode})
L.execute(fn)

cases = {
    'JSON в тексте reply (валидный внешний JSON)': '{"reply":"Отдано. Иду в общий удар... {\\"orders\\":[{\\"verb\\":\\"engage\\",\\"aggression\\":70,\\"weakfirst\\":true}]}","internal_thoughts":"x"}',
    'JSON в обычном тексте': 'Отдано. Иду в общий удар... {"orders":[{"verb":"engage","aggression":70,"weakfirst":true}]}',
    'JSON как поле orders (норма)': '{"reply":"Отдано.","orders":[{"verb":"engage","aggression":70,"weakfirst":true}]}',
    'Нет JSON': 'Просто ответ без приказа.',
}
for name, raw in cases.items():
    orders = L.eval('AI_Influence.OrdersInText')(raw)
    clean = L.eval('AI_Influence.StripOrdersJson')(raw)
    print('==', name)
    if orders is not None:
        print('   orders:', [orders[i]['verb'] for i in range(1, len(orders) + 1)])
    else:
        print('   orders: nil')
    print('   clean:', clean[:120])
