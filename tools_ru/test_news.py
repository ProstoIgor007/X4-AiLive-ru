# -*- coding: utf-8 -*-
"""Проверка перевода строк газеты и новостей (aic_ru.lua ruTranslateAll)."""
import io, os, sys
import lupa

HERE = os.path.dirname(os.path.abspath(__file__))
CHAT = os.path.join(HERE, '..', 'ui', 'addons', 'ai_influence_chat')
L = lupa.LuaRuntime(unpack_returned_tuples=True)
L.execute("AI_Influence = {}; Helper = {}; function log() end; Helper.createFrameHandle = function() end")
for f in ('aic_ru_dict.lua', 'aic_ru.lua'):
    L.execute(io.open(os.path.join(CHAT, f), encoding='utf-8').read())

RT = L.eval('AI_Influence.RuText')
cases = [
    "this hour", "5 h ago", "3 d ago", "Argon Prime5 h ago", "Argon Primethis hour",
    "  4 NEW SINCE YOU LAST LOOKED", "AWAITING ANSWER - lapses in 7 h",
    "DEVELOPING - 3 UPDATES", "4 REPORTS - CLOSED",
    "one story - 3 reports folded in", "one story - 1 report",
    "Your standing: Friendly", "- the council of Terran Protectorate",
    "PROCLAMATION OF THE COUNCIL OF Argon Federation",
    "PROCLAMATION OF Administrator Nerra - Argon Federation",
    "    HAIL Administrator Nerra (Argon Federation)",
    "Hail Administrator Nerra of Argon Federation",
    "Argon Federation vs Xenon", "Argon Federation  to  Xenon",
    "Argon Federation +2 vs Xenon",
    "They have been at war for 5 hours.", "They have been at war for less than an hour.",
    "It struck 4 stations before it was beaten.", "Outbreak aboard Argon Prime",
    "Epidemic spreads to 4 stations", "It began aboard Argon Prime.",
    "2 stations have been declared clear. 1 is still fighting it. Medical services are overwhelmed.",
    "No council sat in the last 3 days.", "No council sat in the last day.",
    "The councils sat 2 times: 1 move, 0 held.",
    "Held: Argon Federation, Xenon.", "Argon Federation held: \"We stay.\"",
    "3 major battles were reported.", "1 major battle was reported.",
    "A major battle in Family Zhin: Argon Federation lost 3, Xenon lost 5.",
    "A major battle in Family Zhin: Argon Federation lost 3, Xenon lost 5, and 2 others lost 7 between them.",
    "Argon Federation declared war on Xenon", "Argon Federation made peace with Xenon",
    "Argon Federation sued for peace with Xenon", "Argon Federation broke its alliance with Xenon",
    "Argon Federation and Xenon ended their war",
    "War broke out between Argon Federation and Xenon",
    "Relations between Argon Federation and Xenon changed",
    "They are at war now.", "They are hostile now.", "They are neutral now.",
    "The fighting is over, but they remain hostile.", "They are on friendly terms now.", "They are allies now.",
    "Relations between them warm.", "Relations between them cool.", "Relations between them hold steady.",
    "A station in Argon Prime is short of energy",
    "Argon Prime in its sector is short of the wares it builds with",
    "Argon Prime in Black Hole Sun is short of refit and resupply stores",
    "The hull is worth about 12.5 million Cr.", "The hull is worth about 250,000 Cr.",
    "No major battle was reported.", "Nothing waits on an answer.",
    "No war began and no peace was made.", "No new feud between captains, and none ended.",
    "The epidemic is over", "An outbreak is spreading",
    "WAR AND PEACE", "WAITING ON AN ANSWER", "FEUDS", "THE FRONTS",
    "AT ITS PEAK", "EASING", "SPREADING", "ANNOUNCED",
    "  THE FRONT LINES    DEVELOPING - 3 UPDATES",
    "(a report the paper could not word)",
]
bad = 0
for s in cases:
    r = RT(s)
    flag = 'ok ' if r != s else 'MISS'
    if r == s:
        bad += 1
    print(flag, repr(s), '=>', repr(r))
print('missed:', bad)
