import os
import lupa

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
L.execute(open(os.path.join(HERE, 'aic_ru_dict.lua'), encoding='utf-8').read())
L.execute(open(os.path.join(HERE, 'aic_ru.lua'), encoding='utf-8').read())

L.execute(r'''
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
        local i = 1
        while i <= #got and i <= #want and got:sub(i, i) == want:sub(i, i) do i = i + 1 end
        print("FAIL: " .. s)
        print("  len got=" .. #got .. " want=" .. #want .. " first diff at " .. i)
        print("  got:  [" .. got:sub(math.max(1, i - 10), i + 30) .. "]")
        print("  want: [" .. want:sub(math.max(1, i - 10), i + 30) .. "]")
        error("template test failed")
    end
end

check("S    1. SITUATION  -  what is going on", "S    1. ОБСТАНОВКА  -  что происходит")
check("M    2. MISSION  -  one sentence", "M    2. ЗАДАЧА  -  одно предложение")
check("E    3. EXECUTION  -  how it will be done", "E    3. ИСПОЛНЕНИЕ  -  как это будет сделано")
check("S    4. SERVICE AND SUPPORT  -  keeping it going", "S    4. СЛУЖБА И ОБЕСПЕЧЕНИЕ  -  как это поддерживать")
check("C    5. COMMAND AND SIGNAL  -  who is in charge", "C    5. КОМАНДОВАНИЕ И СВЯЗЬ  -  кто отвечает")
check("    - full operational command of every ship given to them", "    - полное оперативное командование каждым данным им кораблём")
check("e.g. \"Xenon raiders, about six fighters, last seen at the Hatikvah gate\"\nWho, how many, where. 'Unknown' is a real answer - the officer will scout before committing.",
      "напр. «Ксенонские рейдеры, около шести истребителей, последний раз замечены у врат Hatikvah»\nКто, сколько, где. «Неизвестно» - полноценный ответ: офицер проведёт разведку перед тем, как вступать.")
check("0 of 13 lines filled", "0 из 13 строк заполнено")
check("0 of 3", "0 из 3")
check("0 / 2000 characters, as pasted", "0 / 2000 символов, как вставлено")
check("[+]  HOW TO ISSUE IT", "[+]  КАК ЕГО ВЫДАТЬ")
check("[+]  A FULL EXAMPLE ORDER", "[+]  ПОЛНЫЙ ПРИМЕР ПРИКАЗА")
check("[+]  WORDS YOU WILL HEAR", "[+]  СЛОВА, КОТОРЫЕ ВЫ УСЛЫШИТЕ")
check("64 ships in 10 wings - of 64 at most", "64 корабля в 10 крыльях - максимум 64")
check("1 ship in 1 wing - of 64 at most", "1 корабль в 1 крыле - максимум 64")
check("  119 officers in your corps", "  119 офицеров в вашем корпусе")
check("  1 officer in your corps", "  1 офицер в вашем корпусе")
check("ADMIRAL  (OPCOM)", "АДМИРАЛ  (ОПКОМ)")
check("REAR ADMIRAL  (OPCOM)", "КОНТР-АДМИРАЛ  (ОПКОМ)")
check("OPEN COMM: IVAN", "ОТКРЫТЬ СВЯЗЬ: IVAN")
check("SEND TO IVAN", "ОТПРАВИТЬ IVAN")
check("Too long for one message by 5 characters - shorten a line, or send the rest afterwards as a second order.",
      "Слишком длинно для одного сообщения на 5 символов - сократите строку или отправьте остальное позже вторым приказом.")
check("Too long for one message by 1 characters - shorten a line, or send the rest afterwards as a second order.",
      "Слишком длинно для одного сообщения на 1 символ - сократите строку или отправьте остальное позже вторым приказом.")

check("  12 non-commissioned members in your fleet", "  12 военнослужащих рядового и сержантского состава в вашем флоте")
check("  1 non-commissioned member in your fleet", "  1 военнослужащий рядового и сержантского состава в вашем флоте")
check("  MILITARY > PERSONNEL - Small-craft pilots serve as: OFFICERS. Enlisted rank names: NAVY.", "  ВОЕННЫЕ > ЛИЧНЫЙ СОСТАВ - Пилоты малых кораблей служат как: ОФИЦЕРЫ. Названия званий: ФЛОТ.")
check("PVT  Private", "PVT  Рядовой")
check("PRIVATE  (PVT)", "РЯДОВОЙ  (PVT)")
check("E-1  JUNIOR", "E-1  МЛАДШИЙ")
check("IVAN  (by command)", "IVAN  (по приказу)")
check("IVAN  (acting)", "IVAN  (и.о.)")
check("  12 officers", "  12 офицеров")
check("  1 officer", "  1 офицер")
check("  and 3 more - each officer's file in CORPS holds the full record.", "  и ещё 3 - полный послужной список каждого офицера хранится в КОРПУСЕ.")
check("  3 realms keep rules you have no source for (SETTINGS > POLITICAL > COUNCILS).", "  3 мира хранят правила, источника которых у вас нет (НАСТРОЙКИ > ПОЛИТИЧЕСКИЙ > СОВЕТЫ).")

print("ALL TEMPLATE-3 TESTS PASSED")
''')
