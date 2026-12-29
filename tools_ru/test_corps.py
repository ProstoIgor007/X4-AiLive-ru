# -*- coding: utf-8 -*-
"""Шаблоны вкладки КОРПУС (приказы дня, журнал корпуса, памятник): проверка перевода."""
import io
import sys
import os
import lupa

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8", errors="replace")

HERE = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'ui', 'addons', 'ai_influence_chat')
L = lupa.LuaRuntime(unpack_returned_tuples=True)

harness = r'''
Helper = {}
local widgetPrototypes = {}
local widgetMetatables = {}
local function mk(name, base)
    widgetPrototypes[name] = {}
    widgetMetatables[name] = { __index = widgetPrototypes[name] }
    if base then setmetatable(widgetPrototypes[name], widgetMetatables[base]) end
end
mk("cell")
mk("text", "cell")
mk("table")
mk("frame")
function widgetPrototypes.cell:createText(text, properties)
    self.type = "text"; self.properties = properties or {}; self.text = text
    setmetatable(self, widgetMetatables.text)
    return self
end
function widgetPrototypes.table:addRow(rowdata, properties)
    local row = { table = self }
    local cell = { row = row, index = 1, type = "cell", properties = {}, handlers = {} }
    setmetatable(cell, widgetMetatables.cell)
    row[1] = cell
    return row
end
function widgetPrototypes.frame:addTable(n, properties)
    local t = { numcolumns = n, properties = properties or {} }
    setmetatable(t, widgetMetatables.table)
    return t
end
Helper.createFrameHandle = function(menu, properties)
    local f = { menu = menu, type = "frame", properties = properties or {} }
    setmetatable(f, widgetMetatables.frame)
    return f
end
'''

L.execute(harness)
L.execute(open(HERE + r"\aic_ru_dict.lua", encoding="utf-8").read())
L.execute(open(HERE + r"\aic_ru.lua", encoding="utf-8").read())

TESTS = [
    # ladder
    ("  E1 - Element", "  E1 - Элемент"),
    ("  Command weight 362 - enough for Task Group; it waits on heavy hulls 3 / 5, sectors held 2 / 4",
     "  Вес командования 362 - достаточно для Тактическая группа; ждёт: тяжёлых корпусов 3 / 5, секторов 2 / 4"),
    ("  Command weight 362 - next tier at 350", "  Вес командования 362 - следующее звание при 350"),
    ("  Command weight 362 - the full establishment", "  Вес командования 362 - полный состав"),
    ("TO REACH E2 - TASK GROUP", "ДО E2 - ТАКТИЧЕСКАЯ ГРУППА"),
    ("Heavy hulls 3 / 5", "Тяжёлые корпуса 3 / 5"),
    ("XL hulls 1 / 2", "Корпуса XL 1 / 2"),
    ("Sectors held 2 / 4", "Сектора 2 / 4"),
    ("Command weight 12 / 25", "Вес командования 12 / 25"),
    ("No formal command billets yet. Your captains command their own ships; the Officer Corps opens at E1 Element when your command reaches a weight of 25.",
     "Формальных командных должностей пока нет. Ваши капитаны командуют своими кораблями; Офицерский корпус открывается на уровне E1 Элемент, когда вес командования достигает 25."),
    # decisions counter and bulk buttons
    ("  1-5 of 12 decisions", "  1-5 из 12 решений"),
    ("KEEP ALL ACTING (3)", "ОСТАВИТЬ ВСЕХ И.О. (3)"),
    ("CONFIRM: KEEP ALL 3 ACTING?", "ПОДТВЕРДИТЬ: ОСТАВИТЬ ВСЕХ И.О. (3)?"),
    ("CONFIRM ALL (5)", "ПОДТВЕРДИТЬ ВСЕХ (5)"),
    ("CONFIRM: CONFIRM ALL 5?", "ПОДТВЕРДИТЬ: ПОДТВЕРДИТЬ ВСЕХ (5)?"),
    ("CONFIRM HAIL?", "ПОДТВЕРДИТЬ: ВЫЗВАТЬ?"),
    ("VACANCY", "ВАКАНСИЯ"),
    ("PROMOTION", "ПОВЫШЕНИЕ"),
    ("KEEP ACTING", "ОСТАВИТЬ И.О."),
    ("DISMISS", "ОТКЛОНИТЬ"),
    # MISSING
    ("Jon Doe is adrift - lost with the Storm in Argon Prime, day 12.",
     "Jon Doe дрейфует - пропал с кораблём Storm в Argon Prime, день 12."),
    ("Jon Doe is adrift - lost with the Storm, day 12.",
     "Jon Doe дрейфует - пропал с кораблём Storm, день 12."),
    ("A Teladi Company agent is at large - 2 approaches. No case officer is on it.",
     "Агент Teladi Company на свободе - приближается 2. Делом никто не занимается."),
    ("Jon Doe is at large. No case officer is on it.", "Jon Doe на свободе. Делом никто не занимается."),
    # CONFIRM
    ("Jon Doe has held Flotilla 1 as acting Lieutenant for 4 days. Ann recommends Sam.",
     "Jon Doe занимает должность Флотилия 1 как и.о. лейтенанта уже 4 дня. Ann рекомендует Sam."),
    ("Jon Doe has held Task Group 2A as acting Lieutenant Commander for 1 day. Ann advises waiting.",
     "Jon Doe занимает должность Тактическая группа 2A как и.о. лейтенант-коммандера уже 1 день. Ann советует подождать."),
    # POSTING / ACTING
    ("Jon Doe has held Flotilla 1 as acting Lieutenant for 4 days. A Commander outranks this Lieutenant command; Flotilla 2 has no Commander - post them there.",
     "Jon Doe занимает должность Флотилия 1 как и.о. лейтенанта уже 4 дня. Коммандер старше по званию, чем эта должность лейтенанта; в составе Флотилия 2 нет коммандера - назначьте туда."),
    ("A Commander outranks this Lieutenant command; Flotilla 2 has no Commander - post them there.",
     "Коммандер старше по званию, чем эта должность лейтенанта; в составе Флотилия 2 нет коммандера - назначьте туда."),
    ("A Commander cannot be confirmed as Lieutenant - promote first, in person.",
     "Коммандер нельзя утвердить как Лейтенант - сначала повысьте, лично."),
    ("Flotilla 1 has no Lieutenant. 2 officers are eligible.", "Флотилия 1: нет лейтенанта. Подходит 2 офицера."),
    ("Flotilla 1 has no Lieutenant. 1 officer is eligible.", "Флотилия 1: нет лейтенанта. Подходит 1 офицер."),
    ("Ann proposes Sam for Flotilla 1 (acting). Good officer.", "Ann предлагает Sam на должность Флотилия 1 (и.о.). Good officer."),
    # CAREER
    ("Ann would send Sam on a patrol of the front at Hatikvah's Choice I for 30 minutes. Reason.",
     "Ann отправил бы Sam на патрулирование фронта у Hatikvah's Choice I на 30 минут. Reason."),
    ("Ann orders Sam on a mining run in Second Contact (one hold; nothing bought or sold).",
     "Ann отдаёт приказ Sam на добывающий рейс в Second Contact (один трюм; ничего не покупается и не продаётся)."),
    ("Ann puts Sam up for the commanding officer's promotion review.",
     "Ann выдвигает Sam на рассмотрение повышения у командующего."),
    # PROMOTION
    ("Sam's record meets the regulations for Lieutenant Commander. Ann recommends the promotion. Promotion is given in person.",
     "Послужной список Sam соответствует требованиям для звания лейтенант-коммандера. Ann рекомендует повышение. Повышение даётся лично."),
    ("Sam's record meets the regulations for Lieutenant. Promotion is given in person.",
     "Послужной список Sam соответствует требованиям для звания лейтенанта. Повышение даётся лично."),
    ("There is no place free in that grade yet: its open place is owed to Jon Doe, who already holds the rank.",
     "В этом звании пока нет свободного места: оно обещано Jon Doe, кто уже имеет это звание."),
    ("The commanding officer has deferred it: not now.",
     "Командующий отложил это: not now."),
    ("It is with the commanding officer for review.", "Это у командующего на рассмотрении."),
    # CORPS LOG
    ("Jon Doe lost in action - Flotilla 1.", "Jon Doe погиб в бою - Флотилия 1."),
    ("Jon Doe relieved of Flotilla 1 by your order.", "Jon Doe отстранён от должности Флотилия 1 вашим приказом."),
    ("Jon Doe relieved of Flotilla 1 by your order - drunk.", "Jon Doe отстранён от должности Флотилия 1 вашим приказом - drunk."),
    ("Jon Doe left Flotilla 1 on promotion to Commander.", "Jon Doe оставил должность Флотилия 1 в связи с повышением до звания коммандера."),
    ("Jon Doe passed over for Flotilla 1; Ann appointed.", "Jon Doe обойдён при назначении на должность Флотилия 1; назначен Ann."),
    ("Jon Doe relieved of Flotilla 1 (drunk).", "Jon Doe отстранён от должности Флотилия 1 (drunk)."),
    ("Jon Doe confirmed in command of Flotilla 1.", "Jon Doe утверждён в командовании Флотилия 1."),
    ("Jon Doe is acting again in Flotilla 1: the confirmation needs a promotion first.",
     "Jon Doe снова и.о. на должности Флотилия 1: для утверждения сначала нужно повышение."),
    ("Jon Doe took acting command of Flotilla 1.", "Jon Doe принял временное командование Флотилия 1."),
    ("Jon Doe posted as acting Lieutenant, Flotilla 1.", "Jon Doe назначен и.о. лейтенанта на должность Флотилия 1."),
    ("Jon Doe posted as Lieutenant, Flotilla 1.", "Jon Doe назначен на должность Флотилия 1 в звании лейтенант."),
    ("Jon Doe posted as EXERCISE ACTING Lieutenant, Flotilla 1.", "Jon Doe назначен на учебную должность и.о. лейтенанта, Флотилия 1."),
    ("Jon Doe posted as kept acting by your decision, Flotilla 1.", "Jon Doe: оставлен и.о. вашим решением - Флотилия 1."),
    ("establishment raised to E1 Element", "Состав расширен до E1 Элемент."),
    ("establishment reduced to E3 Squadron", "Состав сокращён до E3 Эскадра."),
    ("Jon Doe: returned to Flotilla 1 (from the fleet school)", "Jon Doe: вернулся на должность Флотилия 1 (из флотского училища)."),
    ("Jon Doe: the exercise is over: 2 exercise seat(s) vacated", "Jon Doe: Учения окончены: освобождено 2 учебные должности."),
    ("Exercise: 3 posts held by pilots of the non-commissioned ranks passed to officers.",
     "Учения: 3 должности, занятые пилотами неофицерских званий, переданы офицерам."),
    ("Exercise: 3 posts held by pilots of the non-commissioned ranks vacated; 1 passed to officers.",
     "Учения: освобождено 3 должности; 1 передано офицерам."),
    ("Jon Doe: reduced to Lieutenant by order, without a hearing; the corps marks it",
     "Jon Doe: понижен до звания лейтенанта приказом, без слушания; корпус это отметит."),
    ("Jon Doe: barred from promotion and posting until service day 30 (drunk)",
     "Jon Doe: запрет на повышение и назначение до служебного дня 30 (drunk)."),
    ("Jon Doe: an order on him withdrawn by your order before it took effect",
     "Jon Doe: приказ о нём отозван вашим приказом до вступления в силу."),
    ("Jon Doe CAREER recommends Sam for Lieutenant.", "Jon Doe: рекомендует Sam на звание лейтенанта."),
    ("Jon Doe CAREER bar from promotion and posting lifted by your order",
     "Jon Doe: запрет на повышение и назначение снят вашим приказом."),
    ("Jon Doe CAREER bar from promotion and posting ran out",
     "Jon Doe: срок запрета на повышение и назначение истёк."),
    ("Jon Doe CAREER the hand-over of his ship was never made - filed after 30 service days",
     "Jon Doe: передача его корабля так и не состоялась - сдано в архив через 30 служебных дней."),
    ("Jon Doe CAREER keeps the ships under the Storm - the release was never confirmed",
     "Jon Doe: оставляет корабли под командованием Storm - освобождение так и не подтверждено."),
    ("Jon Doe CAREER keeps the ships under the Storm - no order given in 30 service days",
     "Jon Doe: оставляет корабли под командованием Storm - приказ не отдан за 30 служебных дней."),
    ("Jon Doe CAREER keeps the ships under the Storm by your order",
     "Jon Doe: оставляет корабли под командованием Storm по вашему приказу."),
    # CORPS LOG FEED
    ("Jon Doe adrift after the Storm was lost - Flotilla 1.", "Jon Doe дрейфует после гибели корабля Storm - Флотилия 1."),
    ("Jon Doe adrift after a ship of ours was lost - Flotilla 1.", "Jon Doe дрейфует после гибели нашего корабля - Флотилия 1."),
    ("Jon Doe left Flotilla 1 when the Storm was lost.", "Jon Doe оставил должность Флотилия 1, когда корабль Storm был потерян."),
    ("Jon Doe lost in action with the Storm - Flotilla 1.", "Jon Doe погиб в бою вместе с кораблём Storm - Флотилия 1."),
    ("Jon Doe decorated: Bronze Comet, Fleet Cross and 2 more",
     "Jon Doe — награды: Бронзовая комета, Крест Флота, и ещё 2"),
    ("Jon Doe lost with the Storm.", "Jon Doe погиб вместе с кораблём Storm."),
    ("Jon Doe recovered after the Storm was lost.", "Jon Doe найден после гибели корабля Storm."),
    ("Jon Doe adrift in Argon Prime after the Storm was lost.", "Jon Doe дрейфует в Argon Prime после гибели корабля Storm."),
    ("Jon Doe, crew, lost with the Storm.", "Jon Doe, экипаж, погиб вместе с кораблём Storm."),
    ("3 crew lost with the Storm.", "Погибло 3 члена экипажа вместе с кораблём Storm."),
    ("this hour", "в этот час"),
    ("36 h ago", "36 ч назад"),
    ("3 days ago", "3 дня назад"),
    ("earlier", "ранее"),
    # IN MEMORIAM
    ("Lost with the Storm in Argon Prime, day 12.  Served 5 days.",
     "Погиб с кораблём Storm в Argon Prime, день 12.  Служба: 5 дней."),
    ("Lost with a ship of ours, day 12.", "Погиб с нашим кораблём, день 12."),
    ("Served from day 7.", "Служба с дня 7."),
    ("3 OFFICERS LOST  12 CREW", "ПОТЕРЯНО: 3 ОФИЦЕРА  ЭКИПАЖ: 12"),
    ("1 OFFICER LOST", "ПОТЕРЯНО: 1 ОФИЦЕР"),
    ("5 DAYS OF SERVICE", "5 ДНЕЙ СЛУЖБЫ"),
    # answers
    ("Not done: nothing to confirm", "Не выполнено: нечего подтвердить"),
    ("Not done: that seat is not held acting", "Не выполнено: эта должность не занята и.о."),
    ("Not posted: The ship is not known.", "Не назначен: Корабль неизвестен."),
    ("Not ordered: The officer is not eligible.", "Приказ не отдан: The officer is not eligible."),
    ("Not changed: Ready for Commander.", "Не изменено: Ready for Commander."),
    ("Jon Doe stays acting.", "Jon Doe остаётся и.о."),
    ("3 officers kept acting.", "Оставлено и.о.: 3"),
    ("2 officers confirmed in the appointment; 1 posted to a command of their rank.",
     "Утверждено в должности: 2; назначено на командование своего звания: 1."),
    ("1 officer confirmed in the appointment.", "Утверждено в должности: 1."),
    ("1 posted to a command of their rank.", "Назначено на командование своего звания: 1."),
    ("Jon Doe posted as ACTING Flotilla 1.", "Jon Doe назначен и.о. на должность Флотилия 1."),
    ("Jon Doe posted to Flotilla 1.", "Jon Doe назначен на должность Флотилия 1."),
    ("Jon Doe confirmed in Flotilla 1.", "Jon Doe утверждён в должности Флотилия 1."),
    ("Jon Doe appointed to Flotilla 1.", "Jon Doe назначен на должность Флотилия 1."),
    ("Jon Doe relieved of Flotilla 1.", "Jon Doe отстранён от должности Флотилия 1."),
    # personnel / clearance / settlement / upkeep
    ("Jon Doe's ship was not taken: no free seat.", "Корабль Jon Doe не принят: no free seat."),
    ("Ann holds the Storm as Lieutenant with 2 ships still under her. Release them, or keep them under her?",
     "Ann командует кораблём Storm в звании лейтенанта; под её началом всё ещё 2 корабля. Освободить их или оставить под её началом?"),
    ("Ann holds a post again - Storm S-1, though barred from posting until service day 30.",
     "Ann снова занимает должность - Storm S-1, но запрет на назначение действует до служебного дня 30."),
    ("Ann holds a post again - Storm S-1.", "Ann снова занимает должность - Storm S-1."),
    ("Ann's access remains suspended. The review needs another sitting.",
     "Доступ Ann остаётся приостановленным. Нужно ещё одно заседание."),
    ("Ann's access was revoked. Flotilla 1 requires SECRET. Relieve them of this post, or keep them with access restricted?",
     "Доступ Ann был отозван. Должность Флотилия 1 требует допуска СЕКРЕТ. Отстранить от этой должности или оставить с ограниченным доступом?"),
    ("Argon Federation owes 5000 Cr. Offers collection of 10 Advanced Electronics (500 Cr each; up to 5000 Cr). Stock may change; only goods received reduce the debt.",
     "Argon Federation должен 5000 кр. Предлагает оплату товарами: 10 Advanced Electronics (по 500 кр. за штуку; до 5000 кр.). Запас может измениться; долг уменьшают только полученные товары."),
    ("COLLECTION: 10 Advanced Electronics (500 Cr each; up to 5000 Cr). Received 4/10; 3000 Cr still owed. Dock a ship with compatible free cargo space; 6 hours remain.",
     "СБОР: 10 Advanced Electronics (по 500 кр. за штуку; до 5000 кр.). Получено 4/10; всё ещё должны 3000 кр. Пристыкуйте корабль с подходящим свободным трюмом; осталось 6 часов."),
    ("2 requests for repairs and supplies wait for you - 1 urgent.",
     "Вас ждут 2 заявки на ремонт и снабжение - 1 срочная."),
    ("5 requests for repairs and supplies wait for you.", "Вас ждут 5 заявок на ремонт и снабжение."),
]

script = ["local f = Helper.createFrameHandle({ name = 'test' }, {})", "local t = f:addTable(2, {})",
          "local function T(s) local r = t:addRow(false, {}) r[1]:createText(s, {}) return r[1].text end",
          "local fails, n = 0, 0",
          "local function check(s, want) n = n + 1 local got = T(s) if got ~= want then fails = fails + 1 print('FAIL: ' .. s) print('  got:  [' .. got .. ']') print('  want: [' .. want .. ']') end end"]
for src, want in TESTS:
    script.append('check("%s", "%s")' % (src.replace("\\", "\\\\").replace('"', '\\"'),
                                         want.replace("\\", "\\\\").replace('"', '\\"')))
script.append("print('tests: ' .. n .. ', fails: ' .. fails)")
L.execute("\n".join(script))
