# -*- coding: utf-8 -*-
"""Проверка PlanFromOrderText на русском тексте боевого приказа (SMESC)."""
import io, os, sys
import lupa
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')

HERE = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'ui', 'addons', 'ai_influence_chat')
src = open(os.path.join(HERE, 'aic_uix.lua'), encoding='utf-8').read()
a = src.index('function AI_Influence.PlanFromOrderText(text)')
b = src.index('\nend\n', a) + len('\nend\n')
fn = src[a:b]
# ruLowerGov is local to the governor do-block; PlanFromOrderText carries its own copy, so nothing
# is loaded here - a call to a global that does not exist must fail the test (live 2026-12-31).
low = ''

L = lupa.LuaRuntime(unpack_returned_tuples=True)
L.execute('AI_Influence = {}')
L.execute(low)
L.execute(fn)

cases = {
    'RU phases, intent, plan B': (
        'SITUATION - enemy: три рейдера в Нептуне; friendly: два эсминца; limits: не входить в ЗЕМ. '
        'MISSION - уничтожить рейдеров в Нептуне. '
        'EXECUTION - intent: расчистить сектор до подхода торговых караванов; '
        'phases: Фаза 1: сбор у шахтёров, построение у врат; Фаза 2: удар по эсминцу, готово когда враг уничтожен; '
        'Фаза 3: удержание позиции, конец когда подойдёт подкрепление; '
        'tasks: прикрыть шахтёров, атаковать флагман; '
        'if если враг уйдёт, то держать позицию. '
        'SUPPORT - supply: полный трюм. COMMAND - in command: Рена Гляйсер.'
    ),
    'RU short': (
        'MISSION - взять сектор. EXECUTION - phases: Этап 1: разведка у врат; Этап 2: удар по станции. '
        'План Б: если подойдёт подкрепление, то отойти к вратам.'
    ),
    'EN baseline': (
        'MISSION - take the sector. EXECUTION - intent: clear it; phases: Phase 1: sweep the gate; '
        'Phase 2: strike the station, done when the station is gone. If they reinforce, fall back.'
    ),
    'RU one phase only': 'phases: Фаза 1: только одна фаза.',
}
f = L.eval('AI_Influence.PlanFromOrderText')
for name, text in cases.items():
    p = f(text)
    print('==', name)
    if p is None:
        print('   nil')
        continue
    print('   intent:', p.intent)
    for i in range(1, len(p.phases) + 1):
        ph = p.phases[i]
        print('   phase', i, '|', ph.name, '|', ph.status, '|', ph.tasks, '|', ph.done_when)
    if p.branches[1] is not None:
        print('   branch:', p.branches[1]['when'], '=>', p.branches[1]['then'])
