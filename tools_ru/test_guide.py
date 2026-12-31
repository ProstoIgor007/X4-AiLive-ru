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

# RU: "Speak to AI" must take a free slot of the action menu, never cover the vanilla Hire (fee) on top_left
md = open(os.path.join(HERE, '..', '..', '..', 'md', 'ai_influence_conversation.xml'), encoding='utf-8').read()
i = md.find('section="AIInf_Speak"')
assert i > 0, "Speak to AI choice not found"
blk = md[max(0, i - 2500):i + 1500]
assert 'position="top_left"' in blk and 'position="left"' in blk, "Speak to AI has no position - it covers Hire (fee)"
assert 'event.object.isplayerowned"' in blk, "Speak to AI position does not depend on the NPC being hired"
assert 'position="bottom_left"' in blk and 'event.object == event.object.station.tradenpc' in blk, "the station manager has top_left taken by the Live Stream - Speak to AI needs slot 3 (bottom_left)"
assert 'isplayerowned?' not in md, "MD has no exists-test on isplayerowned: the choice cue dies and the button disappears"
assert '$aicWillOpen' in blk and 'add_player_choice_return text="{1002,2}"' in blk, "Hail must not offer Speak to AI over an already open chat"
print("SPEAK TO AI SLOT TESTS PASSED")

# RU: the interact menu lines are vanilla's menu - aic_remotecomm.lua translates them itself
rc = open(os.path.join(HERE, 'aic_remotecomm.lua'), encoding='utf-8').read()
assert 'tr("Comm-link (AiLive)")' in rc and 'tr("Battle Tracker (AiLive)")' in rc, "interact menu texts are not translated"
assert 'tr("Your chain of command, its orders and the enemy picture as you know it")' in rc, "battle tracker tooltip is not translated"
print("INTERACT MENU TESTS PASSED")

# RU: memories (HE REMEMBERS / the Dossier) are rebuilt in Russian at display time
L.execute(r'''
local R = AI_Influence.RuMemory
local function eq(got, want)
    if got ~= want then
        print("FAIL mem: [" .. tostring(got) .. "]")
        print("  want:   [" .. tostring(want) .. "]")
        error("memory test failed")
    end
end
eq(R("We talked at Argon Prime; the commander paid 500 credits; the commander tried to talk me round and I was not moved."),
   "Мы говорили в Argon Prime; командир заплатил 500 Кр; командир пытался меня переубедить, но не преуспел.")
eq(R("Just now at Mars: We talked; the commander tried to hire me away and I agreed."),
   "Только что в Mars: Мы говорили; командир пытался меня переманить, и я согласился.")
eq(R("Spoke with you at Argon Prime - 4 exchanges; the commander paid 200 credits"),
   "Говорили с вами в Argon Prime — 4 реплики; командир заплатил 200 Кр")
eq(R("2 hours ago at Mars: We talked at Mars."), "2 часа назад в Mars: Мы говорили в Mars.")
eq(R("Some of my orders could not be carried out."), "Некоторые мои приказы не удалось выполнить.")
eq(R("I reported to Commander Lee: SITREP ready"), "Я доложил Commander Lee: SITREP ready")
eq(R("Я уже помню это по-русски."), "Я уже помню это по-русски.")
eq(R("the commander relieved me of my mission"), "the commander relieved me of my mission")
print("MEMORY TESTS PASSED")
-- RU: screens 2026-12-30 - the remaining interface lines (officer file, corps, government, councils, inbox)


''')
L.execute(r'''
local T = AI_Influence.RuText
local function eq(got, want)
    if got ~= want then
        print("FAIL ui: [" .. tostring(got) .. "]")
        print("  want:  [" .. tostring(want) .. "]")
        error("screen test failed")
    end
end
eq(T("HOLDING - Земной протекторат space"), "ВЛАДЕНИЕ - пространство Земной протекторат")
eq(T("HOLDING - MARS"), "ВЛАДЕНИЕ - MARS")
eq(T("MARS - SECTOR GOVERNMENT"), "MARS - ПРАВИТЕЛЬСТВО СЕКТОРА")
eq(T("In post for 0 days"), "В должности 0 дней")
eq(T("HUNT - ENGAGE ON SIGHT - UP TO ONE JUMP"), "ОХОТА - АТАКОВАТЬ ПРИ ВИДЕ - ДО ОДНОГО ПРЫЖКА")
eq(T("2 UNREAD"), "2 непрочитанных")
eq(T("CONTACT UPDATE - Гетсу Фьюне"), "ОБНОВЛЕНИЕ КОНТАКТА - Гетсу Фьюне")
eq(T("HAIL Рена Гляйсер"), "ВЫЗОВ: Рена Гляйсер")
eq(T("WORKERS - STEADY (appeal 50 of 100)"), "РАБОЧИЕ - СТАБИЛЬНО (привлекательность 50 из 100)")
eq(T("Policy: Balanced rations and dues"), "Политика: сбалансированный паёк и взносы")
eq(T("This month: 0 workers arrived, 21 left"), "В этом месяце: прибыло 0, ушло 21")
eq(T("Driving them away: war"), "Отталкивает их: война")
eq(T("Room for 3605 more in the sector's habitats"), "Есть место ещё для 3605 в жилых отсеках сектора")
eq(T("Кремний has run out - production is waiting for it (2,360 in store)"), "Кремний закончился — производство ждёт его (на складе 2,360)")
eq(T("46 - steady (recommends one, asks your leave)"), "46 - уверен (рекомендует вариант, просит разрешения)")
eq(T("ADMIRAL - THE FLEET"), "АДМИРАЛ - ФЛОТ")
eq(T("Admiral - the Fleet"), "Адмирал - Флот")
eq(T("at war with Яки. War-weariness: unwearied - at war for 0 h."), "воюет с Яки. Военная усталость: не устали - воюют 0 ч.")
eq(T("15 places under direct rule: Пояс астероидов, Марс, Венера, Земля and 11 more."), "15 мест под прямым управлением: Пояс астероидов, Марс, Венера, Земля и ещё 11")
eq(T("RECORDS 1 MIN AGO"), "ЗАПИСИ 1 минуту назад")
eq(T("REDUCE TO LIEUTENANT, TAKE THE SHIP, OUT OF THE CHAIN (BAR 24)"), "СНИЗИТЬ ДО ЛЕЙТЕНАНТА, ЗАБРАТЬ КОРАБЛЬ, ВНЕ ЦЕПОЧКИ (ПЛАНКА 24)")
eq(T("TAKE THE SHIP: YES"), "ЗАБРАТЬ КОРАБЛЬ: ДА")
eq(T("RELIEVE OF POST: YES (THE BAR TAKES IT)"), "СНЯТЬ С ДОЛЖНОСТИ: ДА (ПЛАНКА ЭТО СДЕЛАЕТ)")
eq(T("0 battles, 0 kills"), "0 боёв, уничтожено 0")
eq(T("Loyalty"), "Верность")
eq(T("WHAT THEY REMEMBER OF YOU"), "ЧТО ОНИ ПОМНЯТ О ВАС")
eq(T("HONOURS - 2 awards"), "НАГРАДЫ - 2")
eq(T("no council called - next sitting ~3 min"), "совет не созван — следующее заседание через ~3 min")
eq(T("trade pact offered - accepted by Аргонская Федерация at С-2"), "предложен торговый пакт — принято: Аргонская Федерация at С-2")
eq(T("2 more of our stations ran out of energy cells: Ксенон destroyed our ПАР Одиссей V around Годость Императора IV"),
   "Ещё у 2 наших станций закончились энергоячейки: Ксенон уничтожил нашу ПАР Одиссей V в секторе Годость Императора IV")
eq(T("Fleet school"), "Флотское училище")
eq(T("this hour Workforce shift (war): +1 arrived in Пояс астероидов from Марс."), "в этот час: Смена рабочей силы (война): прибыло 1 в Пояс астероидов из Марс.")
eq(T("Urgent supply request from APF Agr. Защитная платформа"), "Срочный запрос на поставку от APF Agr. Защитная платформа")
eq(T("46 - bold (acts on own judgement, tells you)"), "46 - решителен (действует по своему разумению, сообщает вам)")
eq(T("RECON"), "РАЗВЕДКА")
eq(T("campaigns: 0 known - 0 under way - 0 closed"), "кампании: известно 0 — в работе 0 — закрыто 0")
eq(T("Read:  persuade: risky  |  threaten: even  |  deceive: risky"), "Шансы:  убедить: рискованно  |  угрожать: поровну  |  обмануть: рискованно")
eq(T("SETTINGS (MILITARY > ORDERS)"), "НАСТРОЙКИ (ВОЕННЫЕ > ПРИКАЗЫ)")
print("SCREEN TESTS PASSED")
''')
