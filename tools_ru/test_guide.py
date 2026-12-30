# -*- coding: utf-8 -*-
import io, os, sys
import lupa
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')

HERE = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'ui', 'addons', 'ai_influence_chat')
L = lupa.LuaRuntime(unpack_returned_tuples=True)
src = open('tools_ru/test_templates3.py', encoding='utf-8').read()
harness = src.split("harness = r'''")[1].split("'''")[0]
L.execute(harness)
L.execute("""-- RU: the engine's AddUITriggeredEvent is a plain function; the hook must not index it
__NOTIFIED = {}
function AddUITriggeredEvent(ns, ev, data) __NOTIFIED[#__NOTIFIED + 1] = data end
""")
L.execute(open(os.path.join(HERE, 'aic_ru_dict.lua'), encoding='utf-8').read())
L.execute(open(os.path.join(HERE, 'aic_ru.lua'), encoding='utf-8').read())

tail = r'''
local f = Helper.createFrameHandle({ name = "test" }, {})
local t = f:addTable(2, {})
local function T(s)
    local r = t:addRow(false, {})
    r[1]:createText(s, {})
    return r[1].text
end
local function check(s, want)
    local got = T(s)
    if got ~= want then
        print("FAIL: " .. s)
        print("  got:  [" .. tostring(got) .. "]")
        print("  want: [" .. tostring(want) .. "]")
        error("guide test failed")
    end
end

check("THE GUIDE", "РУКОВОДСТВО")
check("16 pages", "16 страниц")
check("28 words", "28 слов")
check("3 of 9 done", "3 из 9 готово")
check("YOUR FIRST DAYS  3 / 9", "ВАШИ ПЕРВЫЕ ДНИ  3 / 9")
check("SHOW ME - CORPS", "ПОКАЗАТЬ - КОРПУС")
check("OPEN CORPS", "ОТКРЫТЬ КОРПУС")
check("Getting started: FIRST DAYS   SETTINGS > OTHER > INTERFACE", "Начало работы: ПЕРВЫЕ ДНИ   НАСТРОЙКИ > ПРОЧЕЕ > ИНТЕРФЕЙС")
check("FOUND - 12", "НАЙДЕНО - 12")
check("FOUND - 12, THE FIRST 8 SHOWN", "НАЙДЕНО - 12, ПОКАЗАНЫ ПЕРВЫЕ 8")
check("20105 people serve you. Find one by name above - or speak with them and press THEIR FILE on the channel.",
      "20105 чел. на службе. Найдите по имени выше — или поговорите с ними и нажмите ИХ ДЕЛО в канале.")
check("COMPANIONS - 0 OF 6", "СПУТНИКИ - 0 ИЗ 6")
check("All 6 companion slots are taken", "Все 6 мест спутников заняты")
check("Not used: this line binds them to you instead of telling their past.", "Не используется: эта строка привязывает их к вам, а не рассказывает их прошлое.")
check("MOD GUIDE", "РУКОВОДСТВО ПО МОДУ")
check("HAIL ONE OF YOUR CAPTAINS", "ВЫЗОВИТЕ СВОЕГО КАПИТАНА")
check("TALKING TO PEOPLE", "РАЗГОВОР С ЛЮДЬМИ")
check("WARNO", "ПРЕДВАРИТЕЛЬНЫЙ ПРИКАЗ")
check("FRAGO", "ИЗМЕНЕНИЕ ПРИКАЗА")
check("A change to an order already given.", "Изменение уже отданного приказа.")
check("The purpose and the finished picture.", "Цель и итоговая картина.")
check("The part of the plan that matters most.", "Часть плана, которая важнее всего.")
check("A warning order, 'get ready, an order is coming'.", "Предварительный приказ: \"готовься, приказ уже идёт\".")
check("Weapons hold (fire only if fired on), weapons tight (only declared enemies, the default), weapons free (any hostile).", "Огонь запрещён (только в ответ на огонь), огонь ограничен (только по объявленным врагам, по умолчанию), огонь свободен (по любому противнику).")
check("Wingman", "Ведомый")
check("Spouse", "Супруг")
check("Name", "Имя")
check("Serves", "Служит")
check("We met", "Мы познакомились")
check("where - or: you pick", "где — или: ты выбери")
check("OPEN THE SETUP GUIDE", "ОТКРЫТЬ РУКОВОДСТВО ПО НАСТРОЙКЕ")
check("Your first days 3 of 9: read the news. Next: check your account.", "Ваши первые дни 3 из 9: ПРОЧТИТЕ НОВОСТИ. Далее: ПРОВЕРЬТЕ СЧЁТ.")
check("Your first days 3 of 9: read the news.", "Ваши первые дни 3 из 9: ПРОЧТИТЕ НОВОСТИ.")
check("Your first days: all 9 done. The guide stays in the hub under THE WORLD.", "Ваши первые дни: готово всё (9). Руководство остаётся в окне, в разделе МИР.")
AddUITriggeredEvent("ai_influence", "action", { type = "show_notification", message = "Your first days 3 of 9: read the news. Next: check your account." })
AddUITriggeredEvent("ai_influence", "action", { type = "show_notification", message = "plain text" })
assert(#__NOTIFIED == 2, "notifications lost")
assert(__NOTIFIED[1].message == "Ваши первые дни 3 из 9: ПРОЧТИТЕ НОВОСТИ. Далее: ПРОВЕРЬТЕ СЧЁТ.", "notification not translated: " .. tostring(__NOTIFIED[1].message))
assert(__NOTIFIED[2].message == "plain text", "plain notification changed")
print("NOTIFY TESTS PASSED")
print("GUIDE TESTS PASSED")
'''
L.execute(tail)

# RU: the MOD GUIDE button must open THE GUIDE view of the GUIDE tab, not the last view chosen
wb = open(os.path.join(HERE, 'aic_world_boardui.lua'), encoding='utf-8').read()
assert 'if A._guideUI then A._guideUI.view = "GUIDE" end; hub.tab = "GUIDE"' in wb, "MOD GUIDE handler does not switch to THE GUIDE view"
print("MOD GUIDE BUTTON TESTS PASSED")
