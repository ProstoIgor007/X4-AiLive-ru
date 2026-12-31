-- aic_ru.lua - Russian interface translation layer for x4 AiLive (RU localization)
--
-- The mod draws every screen itself (X4 widget prototypes: cell:createText, button:setText, ...).
-- Its literals are English, so this file wraps the widget prototypes once (when Helper exists) and
-- translates any string found in AI_Influence.RU_DICT (aic_ru_dict.lua) on its way to the screen.
-- Logic never sees the translated text: ids, keys and comparisons stay English.
--
-- Loaded last from ui.xml. Does nothing until Helper.createFrameHandle is reachable (the MD 1 s
-- poll event AIChat.poll is used as the trigger, the same lazy-Helper pattern the mod uses).

AI_Influence = AI_Influence or {}
local A = AI_Influence
local DICT = A.RU_DICT or {}

local function log(m) if DebugError then DebugError("[AICHAT][RU] " .. tostring(m)) end end

-- ---- pure: one UI string -> Russian (exact, then trimmed, then whitespace-collapsed) -----------------------
function A.RuTranslate(s)
    if type(s) ~= "string" or s == "" then return s end
    local t = DICT[s]
    if t ~= nil then return t end
    local lead, body, tail = s:match("^(%s*)(.-)(%s*)$")
    if body and body ~= "" and body ~= s then
        t = DICT[body]
        if t ~= nil then return lead .. t .. tail end
    end
    local norm = s:gsub("%s+", " ")
    if norm ~= s then
        t = DICT[norm]
        if t ~= nil then return t end
    end
    return s
end

-- ---- composed lines: the mod glues a live value to a fixed phrase (numbers, keys, labels) -------------------
-- Each template rebuilds such a line in Russian; the fixed parts come from the dictionary.
local ruTranslateAll

-- Russian plural for a number: ruPlural(n, "корабль", "корабля", "кораблей")
local function ruPlural(n, one, few, many)
    n = tonumber(n) or 0
    local m100, m10 = n % 100, n % 10
    if m10 == 1 and m100 ~= 11 then return one end
    if m10 >= 2 and m10 <= 4 and not (m100 >= 12 and m100 <= 14) then return few end
    return many
end

-- Cyrillic upper case: string.upper works on bytes and mangles UTF-8 in the game's Lua
local RU_UP = {}
do
    local lo, up = "абвгдеёжзийклмнопрстуфхцчшщъыьэюя", "АБВГДЕЁЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯ"
    local i, j = 1, 1
    while i <= #lo do
        local bl = lo:byte(i)
        local bu = up:byte(j)
        local nl = (bl >= 0xD0 and bl < 0xE0) and 2 or ((bl >= 0xE0) and 3 or 1)
        local nu = (bu >= 0xD0 and bu < 0xE0) and 2 or ((bu >= 0xE0) and 3 or 1)
        RU_UP[lo:sub(i, i + nl - 1)] = up:sub(j, j + nu - 1)
        i, j = i + nl, j + nu
    end
end
local RU_LO = {}
do
    local lo, up = "абвгдеёжзийклмнопрстуфхцчшщъыьэюя", "АБВГДЕЁЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯ"
    local i, j = 1, 1
    while i <= #lo do
        local bl = lo:byte(i)
        local bu = up:byte(j)
        local nl = (bl >= 0xD0 and bl < 0xE0) and 2 or ((bl >= 0xE0) and 3 or 1)
        local nu = (bu >= 0xD0 and bu < 0xE0) and 2 or ((bu >= 0xE0) and 3 or 1)
        RU_LO[up:sub(j, j + nu - 1)] = lo:sub(i, i + nl - 1)
        i, j = i + nl, j + nu
    end
end
local function ruLower(s)
    if type(s) ~= "string" then return s end
    local out, i = {}, 1
    while i <= #s do
        local b = s:byte(i)
        local c, n
        if b < 0x80 then c, n = s:sub(i, i), 1
        elseif b < 0xE0 then c, n = s:sub(i, i + 1), 2
        elseif b < 0xF0 then c, n = s:sub(i, i + 2), 3
        else c, n = s:sub(i, i + 3), 4 end
        out[#out + 1] = RU_LO[c] or (n == 1 and string.lower(c) or c)
        i = i + n
    end
    return table.concat(out)
end

local function ruUpper(s)
    if type(s) ~= "string" then return s end
    local out, i = {}, 1
    while i <= #s do
        local b = s:byte(i)
        local c, n
        if b < 0x80 then c, n = s:sub(i, i), 1
        elseif b < 0xE0 then c, n = s:sub(i, i + 1), 2
        elseif b < 0xF0 then c, n = s:sub(i, i + 2), 3
        else c, n = s:sub(i, i + 3), 4 end
        out[#out + 1] = RU_UP[c] or (n == 1 and string.upper(c) or c)
        i = i + n
    end
    return table.concat(out)
end

-- a piece of a joined line: the dictionary word, or the same word with the full stop the mod appends
local ruTemplate
local function ruPart(p)
    local t = A.RuTranslate(p)
    if t ~= p then return t, true end
    if p:sub(-1) == "." and #p > 2 then
        local base = p:sub(1, -2)
        local tb = A.RuTranslate(base)
        if tb ~= base then return tb .. ".", true end
    end
    if ruTemplate then
        local tt = ruTemplate(p)
        if tt then return tt, true end
    end
    return p, false
end

-- a corps scope or role as the board prints it: "Flotilla 1", "Task Group 2A Element 1", "the Fleet"
local function ruScope(t)
    if type(t) ~= "string" then return t end
    local a = A.RuTranslate(t)
    if a ~= t then return a end
    local head, num = t:match("^(.+) (%d+)$")
    if head then
        local e = head:match("^(.-) Element$")
        if e then return ruScope(e) .. " Элемент " .. num end
        local s = head:match("^(.-) Ship$")
        if s then return ruScope(s) .. " Корабль " .. num end
        local th = A.RuTranslate(head)
        if th ~= head then return th .. " " .. num end
    end
    local head2, num2 = t:match("^(.+) (%d+%a)$")
    if head2 then
        local th = A.RuTranslate(head2)
        if th ~= head2 then return th .. " " .. num2 end
    end
    return t
end

-- a rank in the genitive the Russian sentence needs: "Lieutenant" -> "лейтенанта"
local function ruRankOf(rank)
    local rk = A.RuTranslate(rank)
    if rk == rank then return rk end
    rk = ruLower(rk:sub(1, 2)) .. rk:sub(3)
    if rk:match("[^аеёиоуыэюяйь]$") then rk = rk .. "а" end
    return rk
end

ruTemplate = function(s)

    -- ==== COMM RAIL: left and right columns of the comm window (aic_comm.lua, aic_uix.lua) ====
    do
        local c1, c2
        -- "She has not recorded anything about you yet."
        if s == "She has not recorded anything about you yet." then return "Она пока ничего о вас не записала." end
        if s == "He has not recorded anything about you yet." then return "Он пока ничего о вас не записал." end
        -- "Nothing on record to cite yet. Leverage is built from what she has actually seen you do."
        if s == "Nothing on record to cite yet. Leverage is built from what she has actually seen you do." then
            return "Пока нечего цитировать. Рычаг строится из того, что она действительно видела своими глазами."
        end
        if s == "Nothing on record to cite yet. Leverage is built from what he has actually seen you do." then
            return "Пока нечего цитировать. Рычаг строится из того, что он действительно видел своими глазами."
        end
        -- "ALLIED  28" (relation word and its number)
        c1, c2 = s:match("^([A-Z]+)  (%-?%d+)$")
        if c1 then
            local t = A.RuTranslate(c1)
            if t ~= c1 then return t .. "  " .. c2 end
        end
        -- "encrypted - <sector>"
        c1 = s:match("^encrypted %- (.+)$")
        if c1 then return "шифровано - " .. c1 end
        -- "Authority Tier 3"
        c1 = s:match("^Authority Tier (%d+)$")
        if c1 then return "Уровень полномочий " .. c1 end
        -- "Authority - <scope>"
        c1 = s:match("^Authority %- (.+)$")
        if c1 then return "Полномочия - " .. c1 end
        -- "NEUTRAL - 2 detected lies"
        c1, c2 = s:match("^(.-) %- (%d+) detected lies?$")
        if c1 then
            local t = A.RuTranslate(c1)
            return t .. " - замечено " .. c2 .. " " .. ruPlural(c2, "ложь", "лжи", "лжей")
        end
        -- "ON THE TABLE - <kind>"
        c1 = s:match("^ON THE TABLE %- (.+)$")
        if c1 then
            local t = A.RuTranslate(c1)
            return "НА СТОЛЕ - " .. t
        end
    end

    -- ==== CORPS BOARD: the ladder, the Orders of the Day and the Corps Log (aic_corps_board.lua, aic_corps_boardui.lua, aic_corps.lua) ====
    do
    local c1, c2, c3, c4, c5, c6
    -- the board glues a CONFIRM base to its advice: "X has held S as acting R for N days. <advice> <way>" - split it
    if s:find(" has held ", 1, true) and s:find(". ", 1, true) then
        local pp, ch, pos, nn = {}, false, 1, #s
        while pos <= nn do
            local a, b = s:find(". ", pos, true)
            local pc = a and s:sub(pos, a) or s:sub(pos)
            local t = A.RuTranslate(pc)
            if t == pc then t = ruTemplate(pc) or pc end
            if t ~= pc then ch = true end
            pp[#pp + 1] = t
            if not a then break end
            pos = b + 1
        end
        if ch and #pp >= 2 then return table.concat(pp, " ") end
    end
    -- CAREER lines: "<who> CAREER <what>" (A.CorpsLogLine) - the what is translated by the rules below
    c1, c2 = s:match("^([^%.]-) CAREER (.+)$")
    if c1 then
        local t = ruTemplate(c2)
        if t and t:sub(1, 1) == " " then t = t:sub(2) end
        return c1 .. ": " .. (t or c2)
    end
    -- "E1 - Element" / "TO REACH E2 - TASK GROUP"
    c1, c2 = s:match("^E(%d+) %- (.+)$")
    if c1 then
        local tn = A.RuTranslate(c2)
        if tn ~= c2 then return "E" .. c1 .. " - " .. tn end
    end
    c1, c2 = s:match("^TO REACH (E%d+) %- ([^%.]+)$")
    if c1 then
        local tn = A.RuTranslate(c2)
        if tn == c2 then
            local tc = c2:lower():gsub("(%a)(%w*)", function(a, w) return a:upper() .. w end)
            tn = A.RuTranslate(tc)
        end
        return "ДО " .. c1 .. " - " .. ruUpper(tn)
    end
    -- "Command weight 12 - enough for Task Group; it waits on heavy hulls 3 / 5, sectors held 2 / 4"
    c1, c2, c3 = s:match("^Command weight (%d+) %- enough for ([^;]+); it waits on (.+)$")
    if c1 then
        local tn = A.RuTranslate(c2)
        local wp = {}
        for p in (c3 .. ","):gmatch("(.-),%s*") do
            local t = A.RuTranslate(p)
            if t == p then t = ruTemplate(p) or p end
            wp[#wp + 1] = t
        end
        return "Вес командования " .. c1 .. " - достаточно для " .. tn .. "; ждёт: " .. table.concat(wp, ", ")
    end
    c1, c2 = s:match("^Command weight (%d+) %- next tier at (%d+)$")
    if c1 then return "Вес командования " .. c1 .. " - следующее звание при " .. c2 end
    c1 = s:match("^Command weight (%d+) %- the full establishment$")
    if c1 then return "Вес командования " .. c1 .. " - полный состав" end
    c1, c2 = s:match("^Heavy hulls (%d+) / (%d+)$")
    if c1 then return "Тяжёлые корпуса " .. c1 .. " / " .. c2 end
    c1, c2 = s:match("^XL hulls (%d+) / (%d+)$")
    if c1 then return "Корпуса XL " .. c1 .. " / " .. c2 end
    c1, c2 = s:match("^Sectors held (%d+) / (%d+)$")
    if c1 then return "Сектора " .. c1 .. " / " .. c2 end
    c1, c2 = s:match("^Command weight (%d+) / (%d+)$")
    if c1 then return "Вес командования " .. c1 .. " / " .. c2 end
    c1, c2 = s:match("^heavy hulls (%d+) / (%d+)$")
    if c1 then return "тяжёлых корпусов " .. c1 .. " / " .. c2 end
    c1, c2 = s:match("^xl hulls (%d+) / (%d+)$")
    if c1 then return "корпусов XL " .. c1 .. " / " .. c2 end
    c1, c2 = s:match("^sectors held (%d+) / (%d+)$")
    if c1 then return "секторов " .. c1 .. " / " .. c2 end
    c1, c2 = s:match("^command weight (%d+) / (%d+)$")
    if c1 then return "вес командования " .. c1 .. " / " .. c2 end
    -- "No formal command billets yet. Your captains command their own ships; the Officer Corps opens at E1 Element when your command reaches a weight of 25."
    c1, c2 = s:match("^No formal command billets yet%. Your captains command their own ships; the Officer Corps opens at (.+) when your command reaches a weight of (%d+)%.$")
    if c1 then
        local tt, tn = c1:match("^(E%d+) (.+)$")
        local tier = tt and (tt .. " " .. A.RuTranslate(tn)) or c1
        return "Формальных командных должностей пока нет. Ваши капитаны командуют своими кораблями; Офицерский корпус открывается на уровне " .. tier .. ", когда вес командования достигает " .. c2 .. "."
    end
    -- "1-5 of 12 decisions"
    c1, c2, c3 = s:match("^(%d+)%-(%d+) of (%d+) decisions$")
    if c1 then return c1 .. "-" .. c2 .. " из " .. c3 .. " " .. ruPlural(c3, "решения", "решений", "решений") end
    -- bulk buttons: "KEEP ALL ACTING (3)" / "CONFIRM: KEEP ALL 3 ACTING?" / "CONFIRM ALL (5)" / "CONFIRM: CONFIRM ALL 5?" / "CONFIRM <label>?"
    c1 = s:match("^KEEP ALL ACTING %((%d+)%)$")
    if c1 then return "ОСТАВИТЬ ВСЕХ И.О. (" .. c1 .. ")" end
    c1 = s:match("^CONFIRM: KEEP ALL (%d+) ACTING%?$")
    if c1 then return "ПОДТВЕРДИТЬ: ОСТАВИТЬ ВСЕХ И.О. (" .. c1 .. ")?" end
    c1 = s:match("^CONFIRM ALL %((%d+)%)$")
    if c1 then return "ПОДТВЕРДИТЬ ВСЕХ (" .. c1 .. ")" end
    c1 = s:match("^CONFIRM: CONFIRM ALL (%d+)%?$")
    if c1 then return "ПОДТВЕРДИТЬ: ПОДТВЕРДИТЬ ВСЕХ (" .. c1 .. ")?" end
    c1 = s:match("^CONFIRM ([^%?]+)%?$")
    if c1 then
        local l = A.RuTranslate(c1)
        if l == c1 then l = ruTemplate(c1) or c1 end
        return "ПОДТВЕРДИТЬ: " .. l .. "?"
    end
    -- MISSING: "<name> is adrift - lost with the <ship> in <sector>, day <d>."
    c1, c2, c3, c4 = s:match("^([^%.]-) is adrift %- lost with the ([^%.]-) in (.-), day (%d+)%.$")
    if c1 then return c1 .. " дрейфует - пропал с кораблём " .. c2 .. " в " .. c3 .. ", день " .. c4 .. "." end
    c1, c2, c3 = s:match("^([^%.]-) is adrift %- lost with the (.-), day (%d+)%.$")
    if c1 then return c1 .. " дрейфует - пропал с кораблём " .. c2 .. ", день " .. c3 .. "." end
    c1, c2, c3 = s:match("^([^%.]-) is adrift %- lost with the ([^%.]-) in (.-)%.$")
    if c1 then return c1 .. " дрейфует - пропал с кораблём " .. c2 .. " в " .. c3 .. "." end
    c1, c2 = s:match("^([^%.]-) is adrift %- lost with the (.-)%.$")
    if c1 then return c1 .. " дрейфует - пропал с кораблём " .. c2 .. "." end
    -- "A Teladi Company agent" / "An Argon Federation agent"
    c1 = s:match("^An? ([^%.]+) agent$")
    if c1 then return "Агент " .. c1 end
    -- SECURITY: "<who> is at large - N approaches. No case officer is on it."
    c1, c2 = s:match("^([^%.]-) is at large %- (%d+) approaches%. No case officer is on it%.$")
    if c1 then
        if c1:match("^An? .+ agent$") then c1 = ruTemplate(c1) or c1 end
        return c1 .. " на свободе - приближается " .. c2 .. ". Делом никто не занимается."
    end
    c1 = s:match("^([^%.]-) is at large%. No case officer is on it%.$")
    if c1 then
        if c1:match("^An? .+ agent$") then c1 = ruTemplate(c1) or c1 end
        return c1 .. " на свободе. Делом никто не занимается."
    end
    c1, c2 = s:match("^([^%.]-) is at large %- (%d+) approaches%.$")
    if c1 then
        if c1:match("^An? .+ agent$") then c1 = ruTemplate(c1) or c1 end
        return c1 .. " на свободе - приближается " .. c2 .. "."
    end
    c1 = s:match("^([^%.]-) is at large%.$")
    if c1 then
        if c1:match("^An? .+ agent$") then c1 = ruTemplate(c1) or c1 end
        return c1 .. " на свободе."
    end
    if s == "No case officer is on it." then return "Делом никто не занимается." end
    -- CONFIRM: "<name> has held <scope> as acting <rank> for N day(s)." + advice
    c1, c2, c3, c4 = s:match("^([^%.]-) has held ([^%.]-) as acting ([^%.]+) for (%d+) days?%.$")
    if c1 then return c1 .. " занимает должность " .. ruScope(c2) .. " как и.о. " .. ruRankOf(c3) .. " уже " .. c4 .. " " .. ruPlural(c4, "день", "дня", "дней") .. "." end
    -- POSTING: "A <own> outranks this <rank> command; <scope> has no <own> - post them there."
    c1, c2, c3, c4 = s:match("^A ([^%.]-) outranks this (.+) command; ([^%.]-) has no ([^%.]-) %- post them there%.$")
    if c1 then
        local r1 = A.RuTranslate(c1)
        return r1 .. " старше по званию, чем эта должность " .. ruRankOf(c2) .. "; в составе " .. ruScope(c3) .. " нет " .. ruRankOf(c4) .. " - назначьте туда."
    end
    -- ACTING: "A <own> cannot be confirmed as <rank> - promote first, in person."
    c1, c2 = s:match("^A ([^%.]-) cannot be confirmed as (.+) %- promote first, in person%.$")
    if c1 then return A.RuTranslate(c1) .. " нельзя утвердить как " .. A.RuTranslate(c2) .. " - сначала повысьте, лично." end
    -- VACANCY: "<scope> has no <rank>." + "N officer(s) is/are eligible."
    c1, c2 = s:match("^([^%.]-) has no ([^%.]+)%.$")
    if c1 then
        local sc = ruScope(c1)
        if sc ~= c1 then
            return sc .. ": нет " .. ruRankOf(c2) .. "."
        end
    end
    -- "N officer is eligible." / "N officers are eligible."
    c1 = s:match("^(%d+) officer is eligible%.$")
    if c1 then return "Подходит " .. c1 .. " " .. ruPlural(c1, "офицер", "офицера", "офицеров") .. "." end
    c1 = s:match("^(%d+) officers are eligible%.$")
    if c1 then return "Подходит " .. c1 .. " " .. ruPlural(c1, "офицер", "офицера", "офицеров") .. "." end
    -- POSTING proposal: "<by> proposes <name> for <scope> (acting)."
    c1, c2, c3 = s:match("^([^%.]-) proposes ([^%.]+) for ([^%.]+)%.$")
    if c1 then
        local act = c3:match("^([^%.]-) %(acting%)$")
        return c1 .. " предлагает " .. c2 .. " на должность " .. ruScope(act or c3) .. ((act ~= nil) and " (и.о.)" or "") .. "."
    end
    -- CAREER: "<by> would send <name> on <task>." / "<by> orders <name> on <task>." / "<by> puts <name> up for the commanding officer's promotion review."
    c1, c2, c3 = s:match("^([^%.]-) would send ([^%.]+) on ([^%.]+)%.$")
    if c1 then return c1 .. " отправил бы " .. c2 .. " на " .. (ruTemplate(c3) or c3) .. "." end
    c1, c2, c3 = s:match("^([^%.]-) orders ([^%.]+) on ([^%.]+)%.$")
    if c1 then return c1 .. " отдаёт приказ " .. c2 .. " на " .. (ruTemplate(c3) or c3) .. "." end
    c1, c2 = s:match("^([^%.]-) puts ([^%.]+) up for the commanding officer's promotion review%.$")
    if c1 then return c1 .. " выдвигает " .. c2 .. " на рассмотрение повышения у командующего." end
    c1, c2 = s:match("^([^%.]-) authorizes officer training for ([^%.]+)%.$")
    if c1 then return c1 .. " разрешает офицерскую подготовку для " .. c2 .. "." end
    c1, c2 = s:match("^([^%.]-) declines officer training for ([^%.]+)%.$")
    if c1 then return c1 .. " отклоняет офицерскую подготовку для " .. c2 .. "." end
    c1, c2 = s:match("^([^%.]-) defers promotion for ([^%.]+)%.$")
    if c1 then return c1 .. " откладывает повышение для " .. c2 .. "." end
    -- the task words (A.CareerTaskWords)
    if s == "reconnaissance of the next sector over" then return "разведку соседнего сектора" end
    c1 = s:match("^a mining run in (.+) %(one hold; nothing bought or sold%)$")
    if c1 then return "добывающий рейс в " .. c1 .. " (один трюм; ничего не покупается и не продаётся)" end
    c1, c2 = s:match("^a patrol of the front at (.+) for (%d+) minutes$")
    if c1 then return "патрулирование фронта у " .. c1 .. " на " .. c2 .. " " .. ruPlural(c2, "минуту", "минуты", "минут") end
    c1, c2 = s:match("^an operation: hold and patrol (.+) with his ships for (%d+) minutes$")
    if c1 then return "операцию: удерживать и патрулировать " .. c1 .. " его кораблями " .. c2 .. " " .. ruPlural(c2, "минуту", "минуты", "минут") end
    c1 = s:match("^a reconnaissance sweep of (.+)$")
    if c1 then return "разведывательный облёт " .. c1 end
    -- PROMOTION: "<name>'s record meets the regulations for <rank>." + advice + A.CorpsPromoWay
    c1, c2 = s:match("^([^%.]-)'s record meets the regulations for ([^%.]+)%.$")
    if c1 then
        return "Послужной список " .. c1 .. " соответствует требованиям для звания " .. ruRankOf(c2) .. "."
    end
    c1, c2, c3 = s:match("^recommends ([^%.]+) for ([^%.]+)%.$")
    if c1 then return "рекомендует " .. c1 .. " на звание " .. ruRankOf(c2) .. "." end
    if s == "recommends the promotion." then return "рекомендует повышение." end
    if s == "advises waiting." then return "советует подождать." end
    c1 = s:match("^([^%.]-) recommends the promotion%.$")
    if c1 then return c1 .. " рекомендует повышение." end
    c1, c2, c3 = s:match("^([^%.]-) recommends ([^%.]+) for ([^%.]+)%.$")
    if c1 then
        local rk = ruRankOf(c3)
        return c1 .. " рекомендует " .. c2 .. " на звание " .. rk .. "."
    end
    c1, c2 = s:match("^([^%.]-) recommends ([^%.]+)%.$")
    if c1 then return c1 .. " рекомендует " .. c2 .. "." end
    c1 = s:match("^([^%.]-) advises waiting%.$")
    if c1 then return c1 .. " советует подождать." end
    c1 = s:match("^The commanding officer has deferred it: (.*)%.$")
    if c1 then return "Командующий отложил это: " .. c1 .. "." end
    if s == "The commanding officer has deferred it." then return "Командующий отложил это." end
    c1 = s:match("^There is no place free in that grade yet: its open place is owed to (.-), who already holds the rank%.$")
    if c1 then return "В этом звании пока нет свободного места: оно обещано " .. c1 .. ", кто уже имеет это звание." end
    c1 = s:match("^There is no place free in that grade yet: its open places are owed to (.-), who already hold the rank%.$")
    if c1 then return "В этом звании пока нет свободного места: они обещаны " .. c1 .. ", кто уже имеет это звание." end
    if s == "There is no place free in that grade yet." then return "В этом звании пока нет свободного места." end
    if s == "It is with the commanding officer for review." then return "Это на рассмотрении у командующего." end
    if s == "Promotion is given in person." then return "Повышение производится лично." end
    -- ---- CORPS LOG (A.CorpsLogLine / A.CorpsLogFeed)
    c1, c2 = s:match("^([^%.]-) lost in action %- ([^%.]+)%.$")
    if c1 then return c1 .. " погиб в бою - " .. ruScope(c2) .. "." end
    c1, c2, c3 = s:match("^([^%.]-) relieved of ([^%.]-) by your order %- ([^%.]+)%.$")
    if c1 then return c1 .. " отстранён от должности " .. ruScope(c2) .. " вашим приказом - " .. c3 .. "." end
    c1, c2 = s:match("^([^%.]-) relieved of ([^%.]-) by your order%.$")
    if c1 then return c1 .. " отстранён от должности " .. ruScope(c2) .. " вашим приказом." end
    c1, c2, c3 = s:match("^([^%.]-) left ([^%.]-) on promotion to ([^%.]+)%.$")
    if c1 then
        return c1 .. " оставил должность " .. ruScope(c2) .. " в связи с повышением до звания " .. ruRankOf(c3) .. "."
    end
    c1, c2, c3 = s:match("^([^%.]-) passed over for ([^%.]+); ([^%.]+) appointed%.$")
    if c1 then return c1 .. " обойдён при назначении на должность " .. ruScope(c2) .. "; назначен " .. c3 .. "." end
    c1, c2, c3 = s:match("^([^%.]-) relieved of ([^%.]-) %(([^%)]+)%)%.$")
    if c1 then return c1 .. " отстранён от должности " .. ruScope(c2) .. " (" .. c3 .. ")." end
    c1, c2 = s:match("^([^%.]-) confirmed in command of ([^%.]+)%.$")
    if c1 then return c1 .. " утверждён в командовании " .. ruScope(c2) .. "." end
    c1, c2 = s:match("^([^%.]-) is acting again in ([^%.]+): the confirmation needs a promotion first%.$")
    if c1 then return c1 .. " снова и.о. на должности " .. ruScope(c2) .. ": для утверждения сначала нужно повышение." end
    c1, c2 = s:match("^([^%.]-) took acting command of ([^%.]+)%.$")
    if c1 then return c1 .. " принял временное командование " .. ruScope(c2) .. "." end
    c1, c2, c3 = s:match("^([^%.]-) posted as ([^%.]+), ([^%.]+)%.$")
    if c1 then
        if c2 == "kept acting by your decision" then return c1 .. ": оставлен и.о. вашим решением - " .. ruScope(c3) .. "." end
        local ex = c2:match("^EXERCISE ACTING (.+)$")
        if ex then return c1 .. " назначен на учебную должность и.о. " .. ruRankOf(ex) .. ", " .. ruScope(c3) .. "." end
        local ac = c2:match("^acting (.+)$")
        if ac then return c1 .. " назначен и.о. " .. ruRankOf(ac) .. " на должность " .. ruScope(c3) .. "." end
        return c1 .. " назначен на должность " .. ruScope(c3) .. " в звании " .. ruLower(A.RuTranslate(c2)) .. "."
    end
    c1, c2, c3 = s:match("^establishment (raised) to (E%d+) (.+)$")
    if c1 then return "Состав расширен до " .. c2 .. " " .. A.RuTranslate(c3) .. "." end
    c1, c2, c3 = s:match("^establishment (reduced) to (E%d+) (.+)$")
    if c1 then return "Состав сокращён до " .. c2 .. " " .. A.RuTranslate(c3) .. "." end
    c1, c2 = s:match("^([^%.]-): returned to ([^%.]+) %(from the fleet school%)$")
    if c1 then return c1 .. ": вернулся на должность " .. ruScope(c2) .. " (из флотского училища)." end
    c1, c2 = s:match("^([^%.]-: )the exercise is over: (%d+) exercise seat%(s%) vacated$")
    if c1 then return c1 .. "Учения окончены: освобождено " .. c2 .. " " .. ruPlural(c2, "учебная должность", "учебные должности", "учебных должностей") .. "." end
    c2 = s:match("^the exercise is over: (%d+) exercise seat%(s%) vacated$")
    if c2 then return "Учения окончены: освобождено " .. c2 .. " " .. ruPlural(c2, "учебная должность", "учебные должности", "учебных должностей") .. "." end
    c1, c2 = s:match("^([^%.]-: )Exercise: (%d+) posts? held by pilots of the non%-commissioned ranks passed to officers%.$")
    if c1 then return c1 .. "Учения: " .. c2 .. " " .. ruPlural(c2, "должность", "должности", "должностей") .. ", занятые пилотами неофицерских званий, переданы офицерам." end
    c2 = s:match("^Exercise: (%d+) posts? held by pilots of the non%-commissioned ranks passed to officers%.$")
    if c2 then return "Учения: " .. c2 .. " " .. ruPlural(c2, "должность", "должности", "должностей") .. ", занятые пилотами неофицерских званий, переданы офицерам." end
    c1, c2, c3 = s:match("^([^%.]-: )Exercise: (%d+) posts? held by pilots of the non%-commissioned ranks vacated; (%d+) passed to officers%.$")
    if c1 then return c1 .. "Учения: освобождено " .. c2 .. " " .. ruPlural(c2, "должность", "должности", "должностей") .. "; " .. c3 .. " передано офицерам." end
    c2, c3 = s:match("^Exercise: (%d+) posts? held by pilots of the non%-commissioned ranks vacated; (%d+) passed to officers%.$")
    if c2 then return "Учения: освобождено " .. c2 .. " " .. ruPlural(c2, "должность", "должности", "должностей") .. "; " .. c3 .. " передано офицерам." end
    c1, c2 = s:match("^([^%.]-): reduced to ([^%.]+) by order, without a hearing; the corps marks it$")
    if c1 then
        return c1 .. ": понижен до звания " .. ruRankOf(c2) .. " приказом, без слушания; корпус это отметит."
    end
    c1, c2, c3 = s:match("^([^%.]-): barred from promotion and posting until service day (%d+) %((.*)%)$")
    if c1 then return c1 .. ": запрет на повышение и назначение до служебного дня " .. c2 .. " (" .. ruTranslateAll(c3) .. ")." end
    c1 = s:match("^([^%.]-): an order on him withdrawn by your order before it took effect$")
    if c1 then return c1 .. ": приказ о нём отозван вашим приказом до вступления в силу." end
    if s == "bar from promotion and posting lifted by your order" then return "запрет на повышение и назначение снят вашим приказом." end
    if s == "bar from promotion and posting ran out" then return "срок запрета на повышение и назначение истёк." end
    c1 = s:match("^the hand%-over of his ship was never made %- filed after (%d+) service days$")
    if c1 then return "передача его корабля так и не состоялась - сдано в архив через " .. c1 .. " " .. ruPlural(c1, "служебный день", "служебных дня", "служебных дней") .. "." end
    c1 = s:match("^keeps the ships under the ([^%.]-) %- the release was never confirmed$")
    if c1 then return "оставляет корабли под командованием " .. c1 .. " - освобождение так и не подтверждено." end
    c1, c2 = s:match("^keeps the ships under the ([^%.]-) %- no order given in (%d+) service days$")
    if c1 then return "оставляет корабли под командованием " .. c1 .. " - приказ не отдан за " .. c2 .. " " .. ruPlural(c2, "служебный день", "служебных дня", "служебных дней") .. "." end
    c1 = s:match("^keeps the ships under the ([^%.]-) by your order$")
    if c1 then return "оставляет корабли под командованием " .. c1 .. " по вашему приказу." end
    -- A.CorpsLogFeed
    c1, c2, c3 = s:match("^([^%.]-) adrift after the ([^%.]-) was lost %- ([^%.]+)%.$")
    if c1 then return c1 .. " дрейфует после гибели корабля " .. c2 .. " - " .. ruScope(c3) .. "." end
    c1, c2 = s:match("^([^%.]-) adrift after a ship of ours was lost %- ([^%.]+)%.$")
    if c1 then return c1 .. " дрейфует после гибели нашего корабля - " .. ruScope(c2) .. "." end
    c1, c2, c3 = s:match("^([^%.]-) left ([^%.]-) when the ([^%.]-) was lost%.$")
    if c1 then return c1 .. " оставил должность " .. ruScope(c2) .. ", когда корабль " .. c3 .. " был потерян." end
    c1, c2 = s:match("^([^%.]-) left ([^%.]-) when a ship of ours was lost%.$")
    if c1 then return c1 .. " оставил должность " .. ruScope(c2) .. ", когда наш корабль был потерян." end
    c1, c2, c3 = s:match("^([^%.]-) lost in action with the ([^%.]-) %- ([^%.]+)%.$")
    if c1 then return c1 .. " погиб в бою вместе с кораблём " .. c2 .. " - " .. ruScope(c3) .. "." end
    c1, c2 = s:match("^([^%.]-) lost in action with a ship of ours %- ([^%.]+)%.$")
    if c1 then return c1 .. " погиб в бою вместе с нашим кораблём - " .. ruScope(c2) .. "." end
    c1, c2 = s:match("^([^%.]-) decorated: (.+)$")
    if c1 then
        local list = c2:gsub(" and (%d+) more$", ", и ещё %1")
        local hp = {}
        for p in (list .. ","):gmatch("(.-),%s*") do
            local t = A.RuTranslate(p)
            hp[#hp + 1] = t
        end
        return c1 .. " — награды: " .. table.concat(hp, ", ")
    end
    c1, c2 = s:match("^([^%.]-), crew, lost with the (.-)%.$")
    if c1 then return c1 .. ", экипаж, погиб вместе с кораблём " .. c2 .. "." end
    c1 = s:match("^([^%.]-), crew, lost with a ship of ours%.$")
    if c1 then return c1 .. ", экипаж, погиб вместе с нашим кораблём." end
    c1, c2 = s:match("^(%d+) crew lost with the (.-)%.$")
    if c1 then return "Погибло " .. c1 .. " " .. ruPlural(c1, "член экипажа", "члена экипажа", "членов экипажа") .. " вместе с кораблём " .. c2 .. "." end
    c1 = s:match("^(%d+) crew lost with a ship of ours%.$")
    if c1 then return "Погибло " .. c1 .. " " .. ruPlural(c1, "член экипажа", "члена экипажа", "членов экипажа") .. " вместе с нашим кораблём." end
    c1, c2 = s:match("^([^%.]-) lost with the (.-)%.$")
    if c1 then return c1 .. " погиб вместе с кораблём " .. c2 .. "." end
    c1 = s:match("^([^%.]-) lost with a ship of ours%.$")
    if c1 then return c1 .. " погиб вместе с нашим кораблём." end
    c1, c2 = s:match("^([^%.]-) recovered after the ([^%.]-) was lost%.$")
    if c1 then return c1 .. " найден после гибели корабля " .. c2 .. "." end
    c1 = s:match("^([^%.]-) recovered after a ship of ours was lost%.$")
    if c1 then return c1 .. " найден после гибели нашего корабля." end
    c1, c2, c3 = s:match("^([^%.]-) adrift in ([^%.]-) after the ([^%.]-) was lost%.$")
    if c1 then return c1 .. " дрейфует в " .. c2 .. " после гибели корабля " .. c3 .. "." end
    c1, c2 = s:match("^([^%.]-) adrift in ([^%.]-) after a ship of ours was lost%.$")
    if c1 then return c1 .. " дрейфует в " .. c2 .. " после гибели нашего корабля." end
    c1, c2 = s:match("^([^%.]-) adrift after the ([^%.]-) was lost%.$")
    if c1 then return c1 .. " дрейфует после гибели корабля " .. c2 .. "." end
    c1 = s:match("^([^%.]-) adrift after a ship of ours was lost%.$")
    if c1 then return c1 .. " дрейфует после гибели нашего корабля." end
    -- In Memoriam (A.CorpsFallenLine)
    c1, c2, c3, c4 = s:match("^Lost with the ([^%.]-) in (.-), day (%d+)%.(.*)$")
    if c1 then return "Погиб с кораблём " .. c1 .. " в " .. c2 .. ", день " .. c3 .. "." .. ruTranslateAll(c4) end
    c1, c2, c3 = s:match("^Lost with the (.-), day (%d+)%.(.*)$")
    if c1 then return "Погиб с кораблём " .. c1 .. ", день " .. c2 .. "." .. ruTranslateAll(c3) end
    c1, c2, c3 = s:match("^Lost with a ship of ours in (.-), day (%d+)%.(.*)$")
    if c1 then return "Погиб с нашим кораблём в " .. c1 .. ", день " .. c2 .. "." .. ruTranslateAll(c3) end
    c1, c2 = s:match("^Lost with a ship of ours, day (%d+)%.(.*)$")
    if c1 then return "Погиб с нашим кораблём, день " .. c1 .. "." .. ruTranslateAll(c2) end
    c1 = s:match("^Served (%d+) days?%.$")
    if c1 then return "Служба: " .. c1 .. " " .. ruPlural(c1, "день", "дня", "дней") .. "." end
    c1 = s:match("^Served from day (%d+)%.$")
    if c1 then return "Служба с дня " .. c1 .. "." end
    -- the In Memoriam header
    c1, c2 = s:match("^(%d+) OFFICERS? LOST  (%d+) CREW$")
    if c1 then return "ПОТЕРЯНО: " .. c1 .. " " .. ruPlural(c1, "ОФИЦЕР", "ОФИЦЕРА", "ОФИЦЕРОВ") .. "  ЭКИПАЖ: " .. c2 end
    c1 = s:match("^(%d+) OFFICERS? LOST$")
    if c1 then return "ПОТЕРЯНО: " .. c1 .. " " .. ruPlural(c1, "ОФИЦЕР", "ОФИЦЕРА", "ОФИЦЕРОВ") end
    c1 = s:match("^(%d+) DAYS? OF SERVICE$")
    if c1 then return c1 .. " " .. ruPlural(c1, "ДЕНЬ", "ДНЯ", "ДНЕЙ") .. " СЛУЖБЫ" end
    -- the board's answers (ui.msg)
    c1 = s:match("^Not done: (.*)$")
    if c1 then return "Не выполнено: " .. ruTranslateAll(c1) end
    c1 = s:match("^Not posted: (.*)$")
    if c1 then return "Не назначен: " .. ruTranslateAll(c1) end
    c1 = s:match("^Not ordered: (.*)$")
    if c1 then return "Приказ не отдан: " .. ruTranslateAll(c1) end
    c1 = s:match("^Not changed: (.*)$")
    if c1 then return "Не изменено: " .. ruTranslateAll(c1) end
    c1 = s:match("^(.+) stays acting%.$")
    if c1 then return c1 .. " остаётся и.о." end
    c1 = s:match("^(%d+) officers? kept acting%.$")
    if c1 then return "Оставлено и.о.: " .. c1 end
    c1, c2 = s:match("^(%d+) officers? confirmed in the appointment; (%d+) posted to a command of their rank%.$")
    if c1 then return "Утверждено в должности: " .. c1 .. "; назначено на командование своего звания: " .. c2 .. "." end
    c1 = s:match("^(%d+) officers? confirmed in the appointment%.$")
    if c1 then return "Утверждено в должности: " .. c1 .. "." end
    c1 = s:match("^(%d+) posted to a command of their rank%.$")
    if c1 then return "Назначено на командование своего звания: " .. c1 .. "." end
    c1, c2 = s:match("^([^%.]-) posted as ACTING ([^%.]+)%.$")
    if c1 then return c1 .. " назначен и.о. на должность " .. ruScope(c2) .. "." end
    c1, c2 = s:match("^([^%.]-) posted to ([^%.]+)%.$")
    if c1 then return c1 .. " назначен на должность " .. ruScope(c2) .. "." end
    c1, c2 = s:match("^([^%.]-) confirmed in ([^%.]+)%.$")
    if c1 then return c1 .. " утверждён в должности " .. ruScope(c2) .. "." end
    c1, c2 = s:match("^([^%.]-) appointed to ([^%.]+)%.$")
    if c1 then return c1 .. " назначен на должность " .. ruScope(c2) .. "." end
    c1, c2 = s:match("^([^%.]-) relieved of ([^%.]+)%.$")
    if c1 then return c1 .. " отстранён от должности " .. ruScope(c2) .. "." end
    -- time stamps (A.FleetAgo / A.TimeAgo)
    c1 = s:match("^(%d+) days ago$")
    if c1 then return c1 .. " " .. ruPlural(c1, "день", "дня", "дней") .. " назад" end
    -- PERSONNEL: "<n>'s ship was not taken: <why>." / "<new> holds the <ship> as Lieutenant with N ship(s) still under her. ..."
    c1, c2 = s:match("^([^%.]-)'s ship was not taken: (.*)%.$")
    if c1 then return "Корабль " .. c1 .. " не принят: " .. ruTranslateAll(c2) .. "." end
    c1, c2, c3 = s:match("^([^%.]-) holds the ([^%.]-) as Lieutenant with (%d+) ships? still under her%. Release them, or keep them under her%?$")
    if c1 then return c1 .. " командует кораблём " .. c2 .. " в звании лейтенанта; под её началом всё ещё " .. c3 .. " " .. ruPlural(c3, "корабль", "корабля", "кораблей") .. ". Освободить их или оставить под её началом?" end
    c1, c2, c3 = s:match("^([^%.]-) holds a post again %- (.-), though barred from posting until service day (%d+)%.$")
    if c1 then return c1 .. " снова занимает должность - " .. c2 .. ", но запрет на назначение действует до служебного дня " .. c3 .. "." end
    c1, c2 = s:match("^([^%.]-) holds a post again %- (.+)%.$")
    if c1 then return c1 .. " снова занимает должность - " .. c2 .. "." end
    -- CLEARANCE REVIEW HELD / CLEARANCE AND POST
    c1, c2 = s:match("^([^%.]-)'s access remains suspended%. (.*)$")
    if c1 then return "Доступ " .. c1 .. " остаётся приостановленным. " .. ruTranslateAll(c2) end
    c1, c2, c3 = s:match("^([^%.]-)'s access was revoked%. ([^%.]-) requires ([^%.]+)%. Relieve them of this post, or keep them with access restricted%?$")
    if c1 then return "Доступ " .. c1 .. " был отозван. Должность " .. ruScope(c2) .. " требует допуска " .. A.RuTranslate(c3) .. ". Отстранить от этой должности или оставить с ограниченным доступом?" end
    -- SETTLEMENT: "<fac> owes <left> Cr. Offers collection of <text>. Stock may change; only goods received reduce the debt."
    c1, c2, c3 = s:match("^([^%.]-) owes ([%d%.]+) Cr%. Offers collection of (.*)%. Stock may change; only goods received reduce the debt%.$")
    if c1 then return c1 .. " должен " .. c2 .. " кр. Предлагает оплату товарами: " .. (ruTemplate(c3) or c3) .. ". Запас может измениться; долг уменьшают только полученные товары." end
    c1, c2, c3, c4 = s:match("^(%d+) (.+) %((%d+) Cr each; up to (%d+) Cr%)$")
    if c1 then return c1 .. " " .. c2 .. " (по " .. c3 .. " кр. за штуку; до " .. c4 .. " кр.)" end
    c1, c2, c3, c4, c5 = s:match("^COLLECTION: (.*)%. Received (%d+)/(%d+); ([%d%.]+) Cr still owed%. Dock a ship with compatible free cargo space; (%d+) hours remain%.$")
    if c1 then return "СБОР: " .. (ruTemplate(c1) or c1) .. ". Получено " .. c2 .. "/" .. c3 .. "; всё ещё должны " .. c4 .. " кр. Пристыкуйте корабль с подходящим свободным трюмом; осталось " .. c5 .. " " .. ruPlural(c5, "час", "часа", "часов") .. "." end
    -- REQUESTS (A.UpkeepBoardLine)
    c1, c2 = s:match("^(%d+) requests for repairs and supplies wait for you %- (%d+) urgent%.$")
    if c1 then return "Вас ждут " .. c1 .. " " .. ruPlural(c1, "заявка", "заявки", "заявок") .. " на ремонт и снабжение - " .. c2 .. " " .. ruPlural(c2, "срочная", "срочные", "срочных") .. "." end
    c1 = s:match("^(%d+) requests for repairs and supplies wait for you%.$")
    if c1 then return "Вас ждут " .. c1 .. " " .. ruPlural(c1, "заявка", "заявки", "заявок") .. " на ремонт и снабжение." end
    end
    -- "Uses <model> (the default). <rest>" / "Uses <model>. <rest>" (layer status line)
    local lm, lr = s:match("^Uses (.-) %(the default%)%.(.*)$")
    if lm then return "Использует " .. lm .. " (по умолчанию)." .. ruTranslateAll(lr) end
    local lm2, lr2 = s:match("^Uses ([^%.]+)%.(.*)$")
    if lm2 then return "Использует " .. lm2 .. "." .. ruTranslateAll(lr2) end
    -- "Last hour: N calls, $0.0123. <rest>"
    local hn, hw, hsum, hr = s:match("^Last hour: (%d+) (%a+), %$([%d%.]+)%.(.*)$")
    if hn then
        local word = (hn == "1") and "вызов" or "вызовов"
        return "За последний час: " .. hn .. " " .. word .. ", $" .. hsum .. "." .. ruTranslateAll(hr)
    end
    -- "Pressing a model gives <layer> its own model. <rest>"
    local pl, pr = s:match("^Pressing a model gives (.+) its own model%.(.*)$")
    if pl then return "Нажатие на модель даёт " .. A.RuTranslate(pl) .. " свою собственную модель." .. ruTranslateAll(pr) end
    -- "<layer> FAILING - using the default. <rest>"
    local fl, fr = s:match("^(.+) FAILING %- using the default%. (.*)$")
    if fl then return A.RuTranslate(fl) .. " С ОШИБКОЙ - используется дефолт. " .. ruTranslateAll(fr) end
    -- "open deals - cargo on its way (N)"
    local od = s:match("^open deals %- cargo on its way %((%d+)%)$")
    if od then return "открытые сделки - груз в пути (" .. od .. ")" end
    -- "(revised from: <text>)"
    local rv = s:match("^%(revised from: (.+)%)$")
    if rv then return "(пересмотрено с: " .. rv .. ")" end
    -- "N plans share R ordinary reviews per real hour: about M minutes each if shared equally."
    local pn, pr2, pm = s:match("^(%d+) plans share (%d+) ordinary reviews per real hour: about (%S+) minutes each if shared equally%.$")
    if pn then
        return pn .. " планов делят " .. pr2 .. " обычных проверок за реальный час: около " .. pm .. " минут на каждую при равном распределении."
    end
    -- "Erased: N of M people remembered you; T conversation record(s) and R report(s) gone."
    local en, em, et, er = s:match("^Erased: (%d+) of (%d+) people remembered you; (%d+) conversation record%(s%) and (%d+) report%(s%) gone%.$")
    if en then
        return "Стёрто: " .. en .. " из " .. em .. " людей вспомнили вас; " .. et .. " записей разговоров и " .. er .. " отчётов утрачено."
    end
    -- "Default CTRL + SHIFT + U. Rebind: press REBIND, ..." (key binding note)
    local keys, tail = s:match("^Default (.-)(%. Rebind: .*)$")
    if keys then
        local t = DICT[tail]
        if t then return "По умолчанию " .. keys .. t end
    end
    -- "<master label> is OFF - this changes nothing until it is ON."
    local head, rest = s:match("^(.-) (is OFF %- this changes nothing until it is ON%.?)$")
    if head and rest then
        local r = DICT[rest]
        if r then return A.RuTranslate(head) .. " " .. r end
    end
    -- "CHANGED - default <value>"
    local dv = s:match("^CHANGED %- default (.+)$")
    if dv then return "ИЗМЕНЕНО - по умолчанию " .. A.RuTranslate(dv) end
    -- "<category> > <group>: <value> - default <value>"
    local left, defv = s:match("^(.-) %- default (.+)$")
    if left then return A.RuTranslate(left) .. " - по умолчанию " .. A.RuTranslate(defv) end
    -- "N systems working, N held by the hourly thinking budget, N failing, <rest>."
    local a, b, c, r = s:match("^(%d+) systems working, (%d+) held by the hourly thinking budget, (%d+) failing, (.+)%.$")
    if a then
        local w, o, q = r:match("^(%d+) not due yet, (%d+) OVERDUE, (%d+) not run yet$")
        if w then
            r = w .. " ещё не наступили, " .. o .. " ПРОСРОЧЕНО, " .. q .. " ещё не запускались"
        else
            w, o = r:match("^(%d+) not due yet, (%d+) OVERDUE$")
            if w then
                r = w .. " ещё не наступили, " .. o .. " ПРОСРОЧЕНО"
            else
                q = r:match("^(%d+) not run yet$")
                if q then r = q .. " ещё не запускались" end
            end
        end
        return a .. " систем работают, " .. b .. " удерживает почасовой лимит мышления, " .. c .. " с ошибками, " .. r .. "."
    end
    -- "N plans on watch; ordinary reviews are held." / "... are as needed."
    local n, pt = s:match("^(%d+) (plans on watch; ordinary reviews are .+)$")
    if n then
        local t = DICT[pt]
        if t then return n .. " " .. t end
    end
    -- "<value> (N changed by you)"
    local base, cn = s:match("^(.-) %((%d+) changed by you%)$")
    if base then return A.RuTranslate(base) .. " (изменено вами: " .. cn .. ")" end
    -- "<value> - N changed, M kept"
    local b2, ch, kp = s:match("^(.-) %- (%d+) changed, (%d+) kept$")
    if b2 then return A.RuTranslate(b2) .. " - изменено " .. ch .. ", сохранено " .. kp end
    -- "<value> - WAITING FOR GAME"
    local b3 = s:match("^(.-) %- WAITING FOR GAME$")
    if b3 then return A.RuTranslate(b3) .. " - ОЖИДАНИЕ ИГРЫ" end
    -- "<value> - YOUR CHOICE"
    local b4 = s:match("^(.-) %- YOUR CHOICE$")
    if b4 then return A.RuTranslate(b4) .. " - ВАШ ВЫБОР" end
    -- "[+]  GROUP   (N)" / "[-]  GROUP   (N)" (settings group header)
    local sign, gname, gn = s:match("^(%[.%])%s+(.-)%s+%((%d+)%)$")
    if sign then
        local t = A.RuTranslate(gname)
        if t ~= gname then return sign .. "  " .. t .. "   (" .. gn .. ")" end
    end
    -- "[+]  TITLE" / "[-]  TITLE" (folded reference header: HOW TO ISSUE IT, A FULL EXAMPLE ORDER, ...)
    local sign2, rname = s:match("^(%[.%])%s+(.+)$")
    if sign2 then
        local t = A.RuTranslate(rname)
        if t ~= rname then return sign2 .. "  " .. t end
    end
    -- "S    1. SITUATION  -  what is going on" (operation order section header)
    local let, ttl, sub = s:match("^([A-Z])%s+(%d+%.%s*[%u][%u ]-)%s+%-%s+(.+)$")
    if let then
        local t1, t2 = A.RuTranslate(ttl), A.RuTranslate(sub)
        if t1 ~= ttl or t2 ~= sub then return let .. "    " .. t1 .. "  -  " .. t2 end
    end
    -- "    - item" (a bullet under a rank section)
    local dash, item = s:match("^(%-%s+)(.+)$")
    if dash then
        local t = A.RuTranslate(item)
        if t ~= item then return dash .. t end
    end
    -- "e.g. \"<example>\"\n<why>" (the guidance line of an order field)
    local ex, why = s:match("^e%.g%. \"(.-)\"\n(.+)$")
    if ex then
        local te, tw = A.RuTranslate(ex), A.RuTranslate(why)
        if te ~= ex or tw ~= why then return "напр. «" .. te .. "»\n" .. tw end
    end
    -- "N of M lines filled" / "N of M" / "N / M characters, as pasted"
    local n1, n2 = s:match("^(%d+) of (%d+) lines filled$")
    if n1 then return n1 .. " из " .. n2 .. " строк заполнено" end
    local n3, n4 = s:match("^(%d+) of (%d+)$")
    if n3 then return n3 .. " из " .. n4 end
    local c1, c2 = s:match("^(%d+) / (%d+) characters, as pasted$")
    if c1 then return c1 .. " / " .. c2 .. " символов, как вставлено" end
    -- "N ships in M wings - of 64 at most"
    local sh, wi = s:match("^(%d+) ships? in (%d+) wings? %- of 64 at most$")
    if sh then
        return sh .. " " .. ruPlural(sh, "корабль", "корабля", "кораблей") .. " в " .. wi .. " "
            .. ruPlural(wi, "крыле", "крыльях", "крыльях") .. " - максимум 64"
    end
    -- "N officers in your corps"
    local oc = s:match("^(%d+) officers? in your corps$")
    if oc then return oc .. " " .. ruPlural(oc, "офицер", "офицера", "офицеров") .. " в вашем корпусе" end
    -- "ADMIRAL  (OPCOM)" / "PRIVATE  (PVT)" (the rank header: title and its abbreviation)
    local rk, c2 = s:match("^(.+)%s+%((%u+)%)$")
    if rk then
        rk = rk:gsub("%s+$", "")
        local t1, t2 = A.RuTranslate(rk), A.RuTranslate(c2)
        if rk == "PRIVATE" then t1 = "РЯДОВОЙ" end   -- the rank, not "private" in the other sense
        if t1 ~= rk or t2 ~= c2 then return t1 .. "  (" .. t2 .. ")" end
    end
    -- "PVT  Private" / "E-1  JUNIOR" (a ladder button: abbreviation and title, or grade and group)
    local ab, rest = s:match("^([%u%d][%u%d%-%.]*)  ([^ ].*)$")
    if ab then
        local t = A.RuTranslate(rest)
        if t ~= rest then return ab .. "  " .. t end
    end
    -- "<NAME>  (by command)" / "<NAME>  (acting)"
    local nmc = s:match("^(.+)  %(by command%)$")
    if nmc then return A.RuTranslate(nmc) .. "  (по приказу)" end
    local nma = s:match("^(.+)  %(acting%)$")
    if nma then return A.RuTranslate(nma) .. "  (и.о.)" end
    -- "<NAME> - <scope> (a <rank>)" (an officer acting in a post)
    local pn, psc, ph = s:match("^(.+) %- (.+) %(a (.+)%)$")
    if pn then
        local th = A.RuTranslate(ph)
        if th ~= ph then return A.RuTranslate(pn) .. " - " .. A.RuTranslate(psc) .. " (" .. th .. ")" end
    end
    -- "  N non-commissioned member(s) in your fleet"
    local nc = s:match("^(%d+) non%-commissioned member[s]? in your fleet$")
    if nc then
        return nc .. " " .. ruPlural(nc, "военнослужащий", "военнослужащих", "военнослужащих")
            .. " рядового и сержантского состава в вашем флоте"
    end
    -- "  MILITARY > PERSONNEL - Small-craft pilots serve as: <mode>. Enlisted rank names: <set>."
    local mode, nset = s:match("^MILITARY > PERSONNEL %- Small%-craft pilots serve as: (.+)%. Enlisted rank names: (.+)$")
    if mode then
        local tm = A.RuTranslate(mode)
        local ns = nset:gsub("%.$", "")
        return "ВОЕННЫЕ > ЛИЧНЫЙ СОСТАВ - Пилоты малых кораблей служат как: " .. tm
            .. ". Названия званий: " .. A.RuTranslate(ns) .. "."
    end
    -- "<text>  Grades: <grades>"
    local gr1, gr2 = s:match("^(.+)  Grades: (.+)$")
    if gr1 then return A.RuTranslate(gr1) .. "  Звания: " .. gr2 end
    -- "N officers" (the holders count on a doctrine page)
    local ofc = s:match("^(%d+) officers?$")
    if ofc then return ofc .. " " .. ruPlural(ofc, "офицер", "офицера", "офицеров") end
    -- "  and N more - each officer's file in CORPS holds the full record."
    local more = s:match("^and (%d+) more %- each officer's file in CORPS holds the full record%.$")
    if more then
        return "и ещё " .. more .. " - полный послужной список каждого офицера хранится в КОРПУСЕ."
    end
    -- "  N realm keeps rules you have no source for (SETTINGS > POLITICAL > COUNCILS)."
    local rl = s:match("^(%d+) realms? keeps? rules you have no source for %(SETTINGS > POLITICAL > COUNCILS%)%.$")
    if rl then
        return rl .. " " .. ruPlural(rl, "мир хранит правило", "мира хранят правила", "миров хранят правила")
            .. ", источника которых у вас нет (НАСТРОЙКИ > ПОЛИТИЧЕСКИЙ > СОВЕТЫ)."
    end
    -- "OPEN COMM: <NAME>" / "SEND TO <NAME>" (the order's send button)
    local nm = s:match("^OPEN COMM: (.+)$")
    if nm then return "ОТКРЫТЬ СВЯЗЬ: " .. nm end
    local nm2 = s:match("^SEND TO (.+)$")
    if nm2 then return "ОТПРАВИТЬ " .. nm2 end
    -- "Too long for one message by N characters - shorten a line, or send the rest afterwards as a second order."
    local over = s:match("^Too long for one message by (%d+) characters %- shorten a line, or send the rest afterwards as a second order%.$")
    if over then
        return "Слишком длинно для одного сообщения на " .. over .. " " .. ruPlural(over, "символ", "символа", "символов")
            .. " - сократите строку или отправьте остальное позже вторым приказом."
    end
    -- "commanding the <ship>" / "pilot of the <ship>" (the rail's job line, aic_rank.lua RankRailLines)
    local cs = s:match("^commanding the (.+)$")
    if cs then return "командует «" .. cs .. "»" end
    local ps = s:match("^pilot of the (.+)$")
    if ps then return "пилот «" .. ps .. "»" end
    -- "Lieutenant (acting)" (a rank raised to a seat)
    local ra = s:match("^(.+) %(acting%)$")
    if ra then
        local t = A.RuTranslate(ra)
        if t ~= ra then return t .. " (и.о.)" end
    end
    -- "YOUR CREW - STEADY" (the rail's loyalty word for your own captain)
    local cw = s:match("^YOUR CREW %- (.+)$")
    if cw then
        local t = A.RuTranslate(cw)
        if t ~= cw then return "ВАШ ЭКИПАЖ - " .. t end
    end
    -- ---- OFFICES OF STATE: "GOV 1  Task assigned ..." (a warrant clause: the id, then its words)
    local g2 = s:match("^GOV 2%s+Retask up to (%d+) different civilian ships per review, one order per ship%.$")
    if g2 then return "GOV 2  Переназначать до " .. g2 .. " разных гражданских кораблей за смотр, по одному приказу на корабль." end
    -- "GOV 1  Task assigned civilian ships within your sectors and their training during reviews: <list>." (the list is built live)
    local g1, g1l = s:match("^(GOV 1%s+Task assigned civilian ships within your sectors and their training during reviews: )(.+)%.$")
    if g1 then
        local parts, changed = {}, false
        for p in (g1l .. ","):gmatch("(.-),%s*") do
            local t = A.RuTranslate(p)
            if t ~= p then changed = true end
            parts[#parts + 1] = t
        end
        if changed then
            return "GOV 1  Задача: назначать гражданские корабли в своих секторах и их обучение на смотрах: "
                .. table.concat(parts, ", ") .. "."
        end
    end
    local gid, gtx = s:match("^(GOV %d+)%s+(.+)$")
    if gid then
        local t = A.RuTranslate(gtx)
        if t ~= gtx then return gid .. "  " .. t end
    end
    -- "HAIL THE MANAGER - <station>" / "  Then say: \"I appoint you governor of <sector>.\"" / "  Duties: <text>"
    local hm = s:match("^HAIL THE MANAGER %- (.+)$")
    if hm then return "ВЫЗВАТЬ МЕНЕДЖЕРА - " .. hm end
    local tg = s:match("^Then say: \"I appoint you governor of (.+)%.?\"$")
    if tg then return "Затем скажите: «Я назначаю вас губернатором сектора " .. tg .. "»." end
    local du = s:match("^Duties: (.+)$")
    if du then return "Обязанности: " .. ruTranslateAll(du) end
    -- "  No decision of government waits on you.  <why> - on CORPS."
    local gw1, gw2 = s:match("^(%s*No decision of government waits on you%.  )(.-) %- on CORPS%.$")
    if gw1 then
        return gw1 .. "Ни одно решение правительства не ждёт вас.  " .. A.RuTranslate(gw2) .. " - в КОРПУСЕ."
    end
    -- ---- THE CODE page (aic_law_ui.lua)
    -- "PART I   INTERPRETATION AND APPLICATION"
    local pno, pti = s:match("^PART (%S+)   (.+)$")
    if pno then
        local t = A.RuTranslate(pti)
        if t ~= pti then return "ЧАСТЬ " .. pno .. "   " .. t end
    end
    -- " Division 3  -  Responsibility for Offences"
    local dno, dti = s:match("^Division (%d+)  %-  (.+)$")
    if dno then
        local t = A.RuTranslate(dti)
        if t ~= dti then return " Раздел " .. dno .. "  -  " .. t end
    end
    -- "Part II, Service Offences   /   Division 1, Misconduct of Commanders..." (the section header line)
    local hp, hrest = s:match("^Part (%S+), (.+)$")
    if hp and hrest:find("   /   Division ", 1, true) then
        local hpt, hd, hdt, tail = hrest:match("^(.-)   /   Division (%d+), (.-)   /   (.*)$")
        if not hpt then hpt, hd, hdt = hrest:match("^(.-)   /   Division (%d+), (.+)$") end
        if hpt then
            local t1, t2 = A.RuTranslate(hpt), A.RuTranslate(hdt)
            local t3 = tail and A.RuTranslate(tail) or nil
            if t1 ~= hpt or t2 ~= hdt or (t3 and t3 ~= tail) then
                local out = "Часть " .. hp .. ", " .. t1 .. "   /   Раздел " .. hd .. ", " .. t2
                if t3 then out = out .. "   /   " .. t3 end
                return out
            end
        end
    end
    -- ---- LawVariantNotes / LawRulings (aic_law.lua): "A capital offence under X.", "No trial: X is enforced without a court."
    local vn1 = s:match("^Under (.+) death is mandatory: he shall suffer death%.$")
    if vn1 then return A.RuTranslate(vn1) .. ": смерть обязательна, он будет приговорён к смерти." end
    local vn2 = s:match("^A capital offence under (.+)%.$")
    if vn2 then return "Преступление, наказуемое смертью: " .. A.RuTranslate(vn2) .. "." end
    local vn3 = s:match("^Death needs: (.+)%.$")
    if vn3 then return "Для смерти нужно: " .. A.RuTranslate(vn3) .. "." end
    local vn4 = s:match("^Not a capital offence under (.+)%.$")
    if vn4 then return "Не преступление, наказуемое смертью: " .. A.RuTranslate(vn4) .. "." end
    local vn5 = s:match("^(.+) allows no sentence of death%.$")
    if vn5 then return A.RuTranslate(vn5) .. " не допускает смертного приговора." end
    local vn6 = s:match("^(.+) allows no imprisonment for life%.$")
    if vn6 then return A.RuTranslate(vn6) .. " не допускает пожизненного заключения." end
    local vn7 = s:match("^(.+) imprisons no one%.$")
    if vn7 then return A.RuTranslate(vn7) .. " никого не заключает в тюрьму." end
    local vn8 = s:match("^Graver under (.+) than in the Fleet's Code%.$")
    if vn8 then return "Строже, чем в Кодексе Флота: " .. A.RuTranslate(vn8) .. "." end
    local vn9, vne = s:match("^(.+) convicts on (.+)%.$")
    if vn9 then
        local te = A.RuTranslate(vne)
        if te ~= vne then return A.RuTranslate(vn9) .. " осуждает по: " .. te .. "." end
    end
    local vn10 = s:match("^No trial: (.+) is enforced without a court%.$")
    if vn10 then return "Суда нет: " .. A.RuTranslate(vn10) .. " - исполняется без суда." end
    -- "an ally's agent: expelled" (LawRulings, then the first letter raised by the page)
    -- "Held: <realm>, <realm>." (PressWeekLines: the realms a council kept)
    if s:match("^Held: .+%.$") then return "Удержано: " .. s:match("^Held: (.+)%.$") .. "." end
    local rw, rv = s:match("^([^:]+): (.+)$")
    if rw then
        local lw = rw:gsub("^%u", string.lower)
        local tw = A.RuTranslate(lw)
        if tw ~= lw then return tw .. ": " .. A.RuTranslate(rv) end
    end
    -- "SCALE OF PUNISHMENTS   (Protectorate Service Code art. 139)"
    local sc = s:match("^SCALE OF PUNISHMENTS   %((.-)%)$")
    if sc then
        local pre, num = sc:match("^(.-) art%. (%S+)$")
        if pre then return "ШКАЛА НАКАЗАНИЙ   (" .. A.RuTranslate(pre) .. " ст. " .. num .. ")" end
        return "ШКАЛА НАКАЗАНИЙ   (" .. sc .. ")"
    end
    -- "Protectorate Service Code art. 78   HIGH TREASON AND TREASON" / "Writ of Xaar s.78   TREASON"
    local hpre, hnum, hti = s:match("^(.-) art%. (%S+)   (.+)$")
    if hpre then
        local tp, tt = A.RuTranslate(hpre), A.RuTranslate(hti)
        if tp ~= hpre or tt ~= hti then return tp .. " ст. " .. hnum .. "   " .. tt end
    end
    local hpre2, hnum2, hti2 = s:match("^(.-) s%.(%d[%d%.]*)   (.+)$")
    if hpre2 then
        local tp, tt = A.RuTranslate(hpre2), A.RuTranslate(hti2)
        if tp ~= hpre2 or tt ~= hti2 then return tp .. " s." .. hnum2 .. "   " .. tt end
    end
    -- "CITED  -  <who cited it>"
    local cf = s:match("^CITED  %-  (.+)$")
    if cf then return "ЦИТИРУЕТСЯ  -  " .. cf end
    -- "SEARCH  \"q\"  -  nothing found" / "SEARCH  \"q\"  -  N sections"
    local sq, sr = s:match("^SEARCH  \"(.-)\"  %-  (.+)$")
    if sq then
        if sr == "nothing found" then return "ПОИСК «" .. sq .. "»  -  ничего не найдено" end
        local n = sr:match("^(%d+) sections?$")
        if n then
            return "ПОИСК «" .. sq .. "»  -  " .. n .. " " .. ruPlural(n, "раздел", "раздела", "разделов")
        end
    end
    -- "Not in the Code: s.1, s.2. A section is cited exactly as printed."
    local nc = s:match("^Not in the Code: (.+)%. A section is cited exactly as printed%.$")
    if nc then return "Нет в Кодексе: " .. nc .. ". Раздел цитируется точно как напечатан." end
    -- "...and N more - add a word to narrow it."
    local am = s:match("^%.%.%.and (%d+) more %- add a word to narrow it%.$")
    if am then return "…и ещё " .. am .. " - добавьте слово, чтобы сузить поиск." end
    -- "s.87 Title: in force, set out in the Schedule (Sch.)." / "s.99: not adopted into the Code (Sch.)."
    local sch1, sch2 = s:match("^(.-): in force, set out in the Schedule %(Sch%.%)%.$")
    if sch1 then return sch1 .. ": действует, изложен в Приложении (Sch.)." end
    local sch3 = s:match("^(.-): not adopted into the Code %(Sch%.%)%.$")
    if sch3 then return sch3 .. ": не включён в Кодекс (Sch.)." end
    -- "The law of the <realm>. <what differs>" (a foreign power's front page)
    local rn, rd = s:match("^The law of the (.-)%. (.*)$")
    if rn then
        return "Закон: " .. A.RuTranslate(rn) .. ". " .. ruTranslateAll(rd)
    end
    -- "None: <code> is enforced without a court."
    local ntr = s:match("^None: (.+) is enforced without a court%.$")
    if ntr then return "Нет: " .. A.RuTranslate(ntr) .. " - исполняется без суда." end
    -- "N held" (an office's holders line)
    local hd2 = s:match("^(%d+) held$")
    if hd2 then return hd2 .. " " .. ruPlural(hd2, "занимает", "занимают", "занимают") end
    -- "<punishment>  -  <what it means in game>" / "...  (Not under <code>.)"
    local pn2, pv2 = s:match("^(.-)  %(Not under (.+)%.%)$")
    if pn2 then return A.RuTranslate(pn2) .. "  (Не по " .. pv2 .. ".)" end
    local da, db = s:match("^(.+)  %-  (.+)$")
    if da then
        local t1, t2 = A.RuTranslate(da), A.RuTranslate(db)
        if t1 ~= da or t2 ~= db then return t1 .. "  -  " .. t2 end
    end
    -- "declared war, except high treason." - a translated phrase with a full stop the mod adds after the value
    if s:sub(-1) == "." and #s > 2 then
        local base = s:sub(1, -2)
        local t = A.RuTranslate(base)
        if t ~= base then return t .. "." end
    end
    -- "CSD Schedule" / "Writ of Xaar Schedule" (a citation of the Schedule)
    local sp = s:match("^(.-) Schedule$")
    if sp and sp ~= "" then return A.RuTranslate(sp) .. " Приложение" end
    -- "a; b; c" (a list the mod joins with semicolons: capital offences, administrative consequences)
    if s:find("; ", 1, true) then
        local parts, changed = {}, false
        local rest = s
        while true do
            local a, b = rest:find("; ", 1, true)
            local p = a and rest:sub(1, a - 1) or rest
            local t, ch = ruPart(p)
            if ch then changed = true end
            parts[#parts + 1] = t
            if not a then break end
            rest = rest:sub(b + 1)
        end
        if changed and #parts >= 2 then return table.concat(parts, "; ") end
    end
    -- "block <codex> is missing (aic_rows_codex.lua)" (a diagnostics line in the hub)
    local bm = s:match("^block (.+) is missing %(aic_rows_codex%.lua%)$")
    if bm then return "блок " .. bm .. " отсутствует (aic_rows_codex.lua)" end
    -- "<faction> <role>" (the rail's sub line: the faction name comes from the game, the role is English)
    local sfa, sro = s:match("^(.-) (%l+)$")
    if sfa and sfa ~= "" then
        local hi = false
        for k = 1, #sfa do if sfa:byte(k) > 127 then hi = true; break end end
        if hi then
            local t = A.RuTranslate(sro)
            if t ~= sro then return sfa .. " " .. t end
        end
    end
    -- ==== GUIDE (aic_guide_ui.lua) and YOUR PEOPLE (aic_past.lua): the strip, the list headings and the buttons ====
    do
        local c1, c2, c3, c4
        -- "YOUR FIRST DAYS  3 / 9"
        c1, c2 = s:match("^YOUR FIRST DAYS  (%d+) / (%d+)$")
        if c1 then return "ВАШИ ПЕРВЫЕ ДНИ  " .. c1 .. " / " .. c2 end
        -- "3 of 9 done"
        c1, c2 = s:match("^(%d+) of (%d+) done$")
        if c1 then return c1 .. " из " .. c2 .. " готово" end
        -- "15 pages" / "28 words"
        c1 = s:match("^(%d+) pages$")
        if c1 then return c1 .. " " .. ruPlural(c1, "страница", "страницы", "страниц") end
        c1 = s:match("^(%d+) words$")
        if c1 then return c1 .. " " .. ruPlural(c1, "слово", "слова", "слов") end
        -- "Getting started: FIRST DAYS   SETTINGS > OTHER > INTERFACE"
        c1, c2 = s:match("^Getting started: (.-)   SETTINGS > OTHER > INTERFACE$")
        if c1 then
            local m = A.RuTranslate(c1)
            local sp = A.RuTranslate("SETTINGS > OTHER > INTERFACE")
            return "Начало работы: " .. m .. "   " .. sp
        end
        -- "SHOW ME - CORPS" / "OPEN CORPS"
        c1 = s:match("^SHOW ME %- ([%u]+)$")
        if c1 then
            local t = A.RuTranslate(c1)
            if t ~= c1 then return "ПОКАЗАТЬ - " .. t end
        end
        c1 = s:match("^OPEN ([%u]+)$")
        if c1 then
            local t = A.RuTranslate(c1)
            if t ~= c1 then return "ОТКРЫТЬ " .. t end
        end
        -- "FOUND - 12" / "FOUND - 12, THE FIRST 8 SHOWN"
        c1, c2 = s:match("^FOUND %- (%d+), THE FIRST (%d+) SHOWN$")
        if c1 then return "НАЙДЕНО - " .. c1 .. ", ПОКАЗАНЫ ПЕРВЫЕ " .. c2 end
        c1 = s:match("^FOUND %- (%d+)$")
        if c1 then return "НАЙДЕНО - " .. c1 end
        -- "20105 people serve you. Find one by name above - or speak with them and press THEIR FILE on the channel."
        c1 = s:match("^(%d+) people serve you%. Find one by name above %- or speak with them and press THEIR FILE on the channel%.$")
        if c1 then return c1 .. " чел. на службе. Найдите по имени выше — или поговорите с ними и нажмите ИХ ДЕЛО в канале." end
        -- "COMPANIONS - 0 OF 6"
        c1, c2 = s:match("^COMPANIONS %- (%d+) OF (%d+)$")
        if c1 then return "СПУТНИКИ - " .. c1 .. " ИЗ " .. c2 end
        -- "All 6 companion slots are taken"
        c1 = s:match("^All (%d+) companion slots are taken$")
        if c1 then return "Все " .. c1 .. " " .. ruPlural(c1, "место спутника занято", "места спутников заняты", "мест спутников заняты") end
        -- "Not used: this line binds them to you instead of telling their past."
        c1 = s:match("^Not used: this line (.-)%.$")
        if c1 then return "Не используется: эта строка " .. A.RuTranslate(c1) .. "." end
        -- "Your first days 3 of 9: read the news. Next: check your account." (A.GuideNotice, a notification)
        c1, c2, c3, c4 = s:match("^Your first days (%d+) of (%d+): (.-)%. Next: (.+)%.$")
        if c1 then
            return "Ваши первые дни " .. c1 .. " из " .. c2 .. ": " .. A.RuTranslate(string.upper(c3)) .. ". Далее: " .. A.RuTranslate(string.upper(c4)) .. "."
        end
        c1, c2, c3 = s:match("^Your first days (%d+) of (%d+): (.-)%.$")
        if c1 then return "Ваши первые дни " .. c1 .. " из " .. c2 .. ": " .. A.RuTranslate(string.upper(c3)) .. "." end
        c1 = s:match("^Your first days: all (%d+) done%. The guide stays in the hub under THE WORLD%.$")
        if c1 then return "Ваши первые дни: готово всё (" .. c1 .. "). Руководство остаётся в окне, в разделе МИР." end
    end

    -- "WORD   WORD   +12" / "   s.2   Definitions" (parts joined by three spaces: a rail label, a contents row)
    if s:find("   ", 1, true) then
        local parts, changed, rest = {}, false, s
        while true do
            local a, b = rest:find("   ", 1, true)
            local p = a and rest:sub(1, a - 1) or rest
            local lead = p:match("^(%s*)")
            local body = p:match("^%s*(.-)%s*$")
            local t = body
            if body ~= "" then
                local tb, ch = ruPart(body)
                t = tb
                if ch then changed = true end
            end
            parts[#parts + 1] = lead .. t
            if not a then break end
            rest = rest:sub(b + 1)
        end
        if changed and #parts >= 2 then return table.concat(parts, "   ") end
    end
    do
    -- ==== NEWS: the newspaper, the wire and the press lines (aic_press_ui.lua, aic_press_data.lua, aic_uix.lua) ====
    local p1, p2, p3, p4, parts, changed, pos, n, piece, t
    -- "N h ago" / "N d ago" / "this hour" (PressAgo, NewsAge); a place glued to the age ("<sector>this hour")
    p1 = s:match("^(%d+) h ago$")
    if p1 then return p1 .. " ч назад" end
    p1 = s:match("^(%d+) d ago$")
    if p1 then return p1 .. " дн. назад" end
    p1 = s:match("^(.-)this hour$")
    if p1 then return p1 .. "в этот час" end
    p1, p2 = s:match("^(.-)(%d+) h ago$")
    if p1 then return p1 .. p2 .. " ч назад" end
    p1, p2 = s:match("^(.-)(%d+) d ago$")
    if p1 then return p1 .. p2 .. " дн. назад" end
    -- "  N NEW SINCE YOU LAST LOOKED"
    p1 = s:match("^(%d+) NEW SINCE YOU LAST LOOKED$")
    if p1 then return "НОВЫХ С ПОСЛЕДНЕГО ПРОСМОТРА: " .. p1 end
    -- "AWAITING ANSWER - lapses in N h"
    p1 = s:match("^AWAITING ANSWER %- lapses in (%d+) h$")
    if p1 then return "ОЖИДАЕТ ОТВЕТА - осталось " .. p1 .. " ч" end
    -- "DEVELOPING - N UPDATES" / "N REPORTS - CLOSED"
    p1 = s:match("^DEVELOPING %- (%d+) UPDATES$")
    if p1 then return "РАЗВИВАЕТСЯ - ОБНОВЛЕНИЙ: " .. p1 end
    p1 = s:match("^(%d+) REPORTS %- CLOSED$")
    if p1 then return "СООБЩЕНИЙ: " .. p1 .. " - ЗАКРЫТО" end
    -- "one story - N report" / "one story - N reports folded in"
    p1 = s:match("^one story %- (%d+) report$")
    if p1 then return "одна история - " .. p1 .. " сообщение" end
    p1 = s:match("^one story %- (%d+) reports folded in$")
    if p1 then return "одна история - объединено сообщений: " .. p1 end
    -- "Your standing: <word>"
    p1 = s:match("^Your standing: (.+)$")
    if p1 then return "Ваше отношение: " .. A.RuTranslate(p1) end
    -- "- the council of <realm>"
    p1 = s:match("^%- the council of (.+)$")
    if p1 then return "- совет: " .. p1 end
    -- "PROCLAMATION OF THE COUNCIL OF <realm>" / "PROCLAMATION OF <leader> - <realm>"
    p1 = s:match("^PROCLAMATION OF THE COUNCIL OF (.+)$")
    if p1 then return "ПРОВОЗГЛАШЕНИЕ СОВЕТА: " .. p1 end
    p1 = s:match("^PROCLAMATION OF (.+)$")
    if p1 then return "ПРОВОЗГЛАШЕНИЕ: " .. p1 end
    -- "HAIL <rep> (<name>)" (the paper's envoy button) / "Hail <rep> of <name>"
    p1, p2 = s:match("^HAIL (.-) %((.-)%)$")
    if p1 then return "ВЫЗВАТЬ: " .. p1 .. " (" .. p2 .. ")" end
    p1, p2 = s:match("^Hail (.-) of (.+)$")
    if p1 then return "Вызвать: " .. p1 .. " из " .. p2 end
    -- "A vs B" (PressVs)
    p1, p2 = s:match("^(.-) vs (.+)$")
    if p1 and p1 ~= "" and p2 ~= "" then return p1 .. " против " .. p2 end
    -- "A  to  B" (the front page's two sides)
    p1, p2 = s:match("^(.-)  to  (.+)$")
    if p1 and p1 ~= "" and p2 ~= "" then return p1 .. " - " .. p2 end
    -- "A +N vs B" (PressVsShort)
    p1, p2, p3 = s:match("^(.-) %+(%d+) vs (.+)$")
    if p1 then return p1 .. " и ещё " .. p2 .. " против " .. p3 end
    -- "They have been at war for N hours."
    p1 = s:match("^They have been at war for (%d+) hours?%.$")
    if p1 then return "Они воюют уже " .. p1 .. " " .. ruPlural(p1, "час", "часа", "часов") .. "." end
    -- the epidemic's headline and deck (PressPlagueWords)
    p1 = s:match("^It struck (%d+) station[s]? before it was beaten%.$")
    if p1 then return "Пострадало станций: " .. p1 .. ", прежде чем эпидемию удалось победить." end
    p1 = s:match("^Outbreak aboard (.+)$")
    if p1 then return "Вспышка на станции " .. p1 end
    p1 = s:match("^It began aboard (.+)%.$")
    if p1 then return "Началось на станции " .. p1 .. "." end
    p1 = s:match("^Epidemic spreads to (%d+) stations$")
    if p1 then return "Эпидемия охватила станций: " .. p1 end
    p1 = s:match("^(%d+) station has been declared clear%.$")
    if p1 then return "Станций объявлено чистыми: " .. p1 .. "." end
    p1 = s:match("^(%d+) stations have been declared clear%.$")
    if p1 then return "Станций объявлено чистыми: " .. p1 .. "." end
    p1 = s:match("^(%d+) is still fighting it%.$")
    if p1 then return "Всё ещё борется: " .. p1 .. "." end
    p1 = s:match("^(%d+) are still fighting it%.$")
    if p1 then return "Всё ещё борются: " .. p1 .. "." end
    -- the week's span ("the last day" / "the last 3 days") and the councils' week (PressWeekLines)
    if s == "the last day" then return "последний день" end
    p1 = s:match("^the last (%d+) days$")
    if p1 then return "последние " .. p1 .. " " .. ruPlural(p1, "день", "дня", "дней") end
    p1 = s:match("^No council sat in (.+)%.$")
    if p1 then return "За " .. (ruTemplate(p1) or p1) .. " совет не заседал." end
    p1, p2, p3 = s:match("^The councils sat (%d+) %a+: (%d+) %a+, (%d+) held%.$")
    if p1 then return "Заседаний советов: " .. p1 .. "; решений: " .. p2 .. "; удержано: " .. p3 .. "." end
    p1, p2 = s:match("^(.-) held: \"(.*)\"$")
    if p1 and p1 ~= "" then return p1 .. " удержала: «" .. p2 .. "»" end
    p1 = s:match("^(%d+) major battle was reported%.$")
    if p1 then return "Сообщалось о " .. p1 .. " крупном сражении." end
    p1 = s:match("^(%d+) major battles were reported%.$")
    if p1 then return "Сообщалось о " .. p1 .. " крупных сражениях." end
    -- a battle's public line (BattlePublicLine): "A major battle in <sector>: <a> lost N, <b> lost M."
    p1, p2 = s:match("^A major battle in (.-): (.+)%.$")
    if p1 then
        parts, changed = {}, false
        for pc in (p2 .. ", "):gmatch("(.-), ") do
            t = pc
            p3, p4 = pc:match("^(.-) lost (%d+)$")
            if p3 then
                t = p3 .. ": потери " .. p4
            else
                p3, p4 = pc:match("^and (%d+) others lost (%d+) between them$")
                if p3 then
                    t = "и ещё " .. p3 .. " сторон потеряли " .. p4 .. " вместе"
                else
                    p3, p4 = pc:match("^(%d+) forces lost (%d+) between them$")
                    if p3 then t = p3 .. " сторон потеряли " .. p4 .. " вместе"
                    elseif pc == "and others" then t = "и другие" end
                end
            end
            if t ~= pc then changed = true end
            parts[#parts + 1] = t
        end
        if changed then return "Крупное сражение: " .. p1 .. ". " .. table.concat(parts, ", ") .. "." end
    end
    -- NewsCompose (aic_uix.lua): a council's move (NEWS_MOVES)
    p1, p2 = s:match("^(.-) declared war on (.+)$")
    if p1 and p1 ~= "" then return p1 .. " - " .. p2 .. ": война объявлена" end
    p1, p2 = s:match("^(.-) made peace with (.+)$")
    if p1 and p1 ~= "" then return p1 .. " - " .. p2 .. ": мир заключён" end
    p1, p2 = s:match("^(.-) surrendered to (.+)$")
    if p1 and p1 ~= "" then return p1 .. " - " .. p2 .. ": капитуляция" end
    p1, p2 = s:match("^(.-) sued for peace with (.+)$")
    if p1 and p1 ~= "" then return p1 .. " - " .. p2 .. ": просьба о мире" end
    p1, p2 = s:match("^(.-) refused peace with (.+)$")
    if p1 and p1 ~= "" then return p1 .. " - " .. p2 .. ": отказ от мира" end
    p1, p2 = s:match("^(.-) issued an ultimatum to (.+)$")
    if p1 and p1 ~= "" then return p1 .. " - " .. p2 .. ": ультиматум" end
    p1, p2 = s:match("^(.-) denounced (.+)$")
    if p1 and p1 ~= "" then return p1 .. " - " .. p2 .. ": осуждение" end
    p1, p2 = s:match("^(.-) demanded reparations from (.+)$")
    if p1 and p1 ~= "" then return p1 .. " - " .. p2 .. ": требование репараций" end
    p1, p2 = s:match("^(.-) offered an alliance to (.+)$")
    if p1 and p1 ~= "" then return p1 .. " - " .. p2 .. ": предложен союз" end
    p1, p2 = s:match("^(.-) entered an alliance with (.+)$")
    if p1 and p1 ~= "" then return p1 .. " - " .. p2 .. ": союз заключён" end
    p1, p2 = s:match("^(.-) broke its alliance with (.+)$")
    if p1 and p1 ~= "" then return p1 .. " - " .. p2 .. ": союз разорван" end
    -- a peace, a war, a change of relations
    p1, p2 = s:match("^(.-) and (.+) ended their war$")
    if p1 and p1 ~= "" then return p1 .. " - " .. p2 .. ": война окончена" end
    p1, p2 = s:match("^War broke out between (.+) and (.+)$")
    if p1 then return p1 .. " - " .. p2 .. ": вспыхнула война" end
    p1, p2 = s:match("^Relations between (.+) and (.+) changed$")
    if p1 then return p1 .. " - " .. p2 .. ": отношения изменились" end
    -- a shortage (NEWS_CRISES)
    p1 = s:match("^A station in (.+) is short of energy$")
    if p1 then return "Станция в " .. p1 .. ": нехватка энергии" end
    p1 = s:match("^A station in (.+) is short of the wares it builds with$")
    if p1 then return "Станция в " .. p1 .. ": нехватка товаров для производства" end
    p1 = s:match("^A station in (.+) is short of refit and resupply stores$")
    if p1 then return "Станция в " .. p1 .. ": нехватка припасов для ремонта и снабжения" end
    p1 = s:match("^(.+) in its sector is short of energy$")
    if p1 then return p1 .. " в своём секторе: нехватка энергии" end
    p1 = s:match("^(.+) in its sector is short of the wares it builds with$")
    if p1 then return p1 .. " в своём секторе: нехватка товаров для производства" end
    p1 = s:match("^(.+) in its sector is short of refit and resupply stores$")
    if p1 then return p1 .. " в своём секторе: нехватка припасов для ремонта и снабжения" end
    p1, p2 = s:match("^(.+) in (.+) is short of energy$")
    if p1 then return p1 .. " (" .. p2 .. "): нехватка энергии" end
    p1, p2 = s:match("^(.+) in (.+) is short of the wares it builds with$")
    if p1 then return p1 .. " (" .. p2 .. "): нехватка товаров для производства" end
    p1, p2 = s:match("^(.+) in (.+) is short of refit and resupply stores$")
    if p1 then return p1 .. " (" .. p2 .. "): нехватка припасов для ремонта и снабжения" end
    -- "The hull is worth about N million Cr." / "... N Cr."
    p1 = s:match("^The hull is worth about ([%d%.]+) million Cr%.$")
    if p1 then return "Корпус стоит около " .. p1 .. " млн кр." end
    p1 = s:match("^The hull is worth about ([%d,]+) Cr%.$")
    if p1 then return "Корпус стоит около " .. p1 .. " кр." end
    -- a deck of several sentences (the epidemic's deck, a battle's tail): translate what can be translated, piece by piece
    if s:find(". ", 1, true) then
        parts, changed, pos = {}, false, 1
        n = #s
        while pos <= n do
            p1, p2 = s:find(". ", pos, true)
            piece = p1 and s:sub(pos, p1) or s:sub(pos)
            t = A.RuTranslate(piece)
            if t == piece then
                p3 = ruTemplate(piece)
                if p3 then t = p3 end
            end
            if t ~= piece then changed = true end
            parts[#parts + 1] = t
            if not p1 then break end
            pos = p2 + 1
        end
        if changed and #parts >= 2 then return table.concat(parts, " ") end
    end
    end
    -- ==== RU: screens 2026-12-30 (officer file, corps, government, councils, inbox, orders) ====
    do
        local c1, c2, c3, c4
        -- "HOLDING - <owner> space" / "<owner> space" (government file)
        c1 = s:match("^HOLDING %- (.+) space$")
        if c1 then return "ВЛАДЕНИЕ - пространство " .. c1 end
        c1 = s:match("^(.+) space$")
        if c1 then return "пространство " .. c1 end
        -- "<name> - SECTOR GOVERNMENT"
        c1 = s:match("^(.+) %- SECTOR GOVERNMENT$")
        if c1 then return c1 .. " - ПРАВИТЕЛЬСТВО СЕКТОРА" end
        -- "HOLDING - <NAME>"
        c1 = s:match("^HOLDING %- (.+)$")
        if c1 then return "ВЛАДЕНИЕ - " .. c1 end
        -- "Holding - <sector>" / "Holding" (where the officer's ship stands)
        c1 = s:match("^Holding %- (.+)$")
        if c1 then return "Держит - " .. c1 end
        if s == "Holding" then return "Держит" end
        -- "In post for N days" / "Acting for N days"
        c1 = s:match("^In post for (%d+) days?$")
        if c1 then return "В должности " .. c1 .. " " .. ruPlural(c1, "день", "дня", "дней") end
        c1 = s:match("^Acting for (%d+) days?$")
        if c1 then return "И.о. " .. c1 .. " " .. ruPlural(c1, "день", "дня", "дней") end
        -- "N battles, M kills"
        c1, c2 = s:match("^(%d+) battles, (%d+) kills$")
        if c1 then return c1 .. " " .. ruPlural(c1, "бой", "боя", "боёв") .. ", уничтожено " .. c2 end
        -- "ADMIRAL - THE FLEET" / "Admiral - the Fleet"
        c1 = s:match("^(.+) %- THE FLEET$")
        if c1 then
            local t = A.RuTranslate(c1)
            if t == c1 then t = A.RuTranslate(c1:lower():gsub("(%a)(%w*)", function(a, w) return a:upper() .. w end)) end
            return ruUpper(t) .. " - ФЛОТ"
        end
        c1 = s:match("^(.+) %- the Fleet$")
        if c1 then
            local t = A.RuTranslate(c1)
            return t .. " - Флот"
        end
        -- "46 - steady (recommends one, asks your leave)" (Confidence line in the officer file)
        c1, c2, c3 = s:match("^(%d+) %- (unsure) %((.-)%)$")
        if not c1 then c1, c2, c3 = s:match("^(%d+) %- (steady) %((.-)%)$") end
        if not c1 then c1, c2, c3 = s:match("^(%d+) %- (bold) %((.-)%)$") end
        if c1 then
            local band = ({ unsure = "не уверен", steady = "уверен", bold = "решителен" })[c2]
            local adv = ({ ["offers choices, asks you to decide"] = "предлагает варианты, просит решить вас",
                           ["acts on own judgement, tells you"] = "действует по своему разумению, сообщает вам",
                           ["recommends one, asks your leave"] = "рекомендует вариант, просит разрешения" })[c3]
            if band and adv then return c1 .. " - " .. band .. " (" .. adv .. ")" end
        end
        -- "15 places under direct rule: A, B and 11 more."
        c1, c2 = s:match("^(%d+) places under direct rule: (.*)$")
        if c1 then
            local names, n = c2:match("^(.*) and (%d+) more%.?$")
            if names then c2 = names .. " и ещё " .. n end
            return c1 .. " " .. ruPlural(c1, "место", "места", "мест") .. " под прямым управлением: " .. c2
        end
        -- standing orders line: "HUNT - ENGAGE ON SIGHT - UP TO ONE JUMP"
        c1, c2, c3 = s:match("^(%u[%u ]+) %- (%u[%u ]+) %- (%u[%u ]+)$")
        if c1 then
            local a, b, c = A.RuTranslate(c1), A.RuTranslate(c2), A.RuTranslate(c3)
            if a ~= c1 and b ~= c2 and c ~= c3 then return a .. " - " .. b .. " - " .. c end
        end
        -- "N UNREAD"
        c1 = s:match("^(%d+) UNREAD$")
        if c1 then return c1 .. " " .. ruPlural(c1, "непрочитанное", "непрочитанных", "непрочитанных") end
        -- inbox titles
        for _, p in ipairs({ { "^CONTACT UPDATE %- (.+)$", "ОБНОВЛЕНИЕ КОНТАКТА - " },
                             { "^CONTACT ENDED %- (.+)$", "КОНТАКТ ЗАВЕРШЁН - " },
                             { "^AFTER ACTION %- (.+)$", "ПОСЛЕ БОЯ - " },
                             { "^URGENT STATION %- (.+)$", "СРОЧНО НА СТАНЦИИ - " },
                             { "^URGENT CONTACT %- (.+)$", "СРОЧНО: КОНТАКТ - " } }) do
            c1 = s:match(p[1])
            if c1 then return p[2] .. c1 end
        end
        c1 = s:match("^URGENT (.+)$")
        if c1 then return "СРОЧНО: " .. c1 end
        -- "GNN WIRE - 8 items (part 1)"
        c1, c2 = s:match("^GNN WIRE %- (%d+) items %(part (%d+)%)$")
        if c1 then return "ЛЕНТА GNN - " .. c1 .. " " .. ruPlural(c1, "материал", "материала", "материалов") .. " (часть " .. c2 .. ")" end
        -- "Your first days 7 of 9"
        c1, c2 = s:match("^Your first days (%d+) of (%d+)$")
        if c1 then return "Ваши первые дни " .. c1 .. " из " .. c2 end
        -- "RECORDS 1 MIN AGO"
        c1, c2 = s:match("^([A-Z]+) (%d+) MIN AGO$")
        if c1 then
            local t = A.RuTranslate(c1)
            return (t ~= c1 and t or c1) .. " " .. c2 .. " " .. ruPlural(c2, "минуту", "минуты", "минут") .. " назад"
        end
        -- "HAIL <NAME>" / "HAIL THE MANAGER - <station>"
        c1 = s:match("^HAIL THE MANAGER %- (.+)$")
        if c1 then return "ВЫЗВАТЬ МЕНЕДЖЕРА - " .. c1 end
        c1 = s:match("^HAIL (.+)$")
        if c1 then return "ВЫЗОВ: " .. c1 end
        -- "Fleet Career Manager since service day N: ..."
        c1, c2 = s:match("^Fleet Career Manager since service day (%d+): (.*)$")
        if c1 then return "Менеджер карьеры флота с " .. c1 .. "-го служебного дня: " .. c2 end
        -- discipline orders
        c1 = s:match("^REDUCE TO LIEUTENANT, TAKE THE SHIP, OUT OF THE CHAIN %(BAR (%d+)%)$")
        if c1 then return "СНИЗИТЬ ДО ЛЕЙТЕНАНТА, ЗАБРАТЬ КОРАБЛЬ, ВНЕ ЦЕПОЧКИ (ПЛАНКА " .. c1 .. ")" end
        c1 = s:match("^TAKE THE SHIP: (YES)$")
        if not c1 then c1 = s:match("^TAKE THE SHIP: (NO)$") end
        if c1 then return "ЗАБРАТЬ КОРАБЛЬ: " .. (c1 == "YES" and "ДА" or "НЕТ") end
        c1, c2 = s:match("^RELIEVE OF POST: YES %(THE (BAR) TAKES IT%)$")
        if not c1 then c1, c2 = s:match("^RELIEVE OF POST: YES %(THE (REDUCTION) TAKES IT%)$") end
        if c1 then return "СНЯТЬ С ДОЛЖНОСТИ: ДА (" .. (c1 == "BAR" and "ПЛАНКА" or "ПОНИЖЕНИЕ") .. " ЭТО СДЕЛАЕТ)" end
        c1 = s:match("^RELIEVE OF POST: (YES)$")
        if not c1 then c1 = s:match("^RELIEVE OF POST: (NO)$") end
        if c1 then return "СНЯТЬ С ДОЛЖНОСТИ: " .. (c1 == "YES" and "ДА" or "НЕТ") end
        -- councils / strategy (aic_strategy.lua)
        c1 = s:match("^relations with (.+) are hostile %(enemies, not yet at war%)$")
        if c1 then return "отношения с " .. c1 .. ": враждебные (враги, ещё не война)" end
        c1, c2 = s:match("^historic rivalry with (.+): (.*)$")
        if c1 then return "историческое соперничество с " .. c1 .. ": " .. c2 end
        c1, c2, c3, c4 = s:match("^(.+) is weak %((%d+) warships to our (%d+)%) and already at war with (.+)$")
        if c1 then return c1 .. " слаб (" .. c2 .. " военных кораблей против наших " .. c3 .. ") и уже воюет с " .. c4 end
        c1, c2 = s:match("^(.+) has (%d+) stations inside our sectors$")
        if c1 then return c1 .. ": " .. c2 .. " " .. ruPlural(c2, "станция", "станции", "станций") .. " в наших секторах" end
        c1, c2 = s:match("^at war with (.+)%. War%-weariness: (.*)$")
        if c1 then
            local w = c2
            local a, b = c2:match("^unwearied %- at war for (%d+) h%.$")
            if a then w = "не устали - воюют " .. a .. " ч." end
            local r, l = c2:match("^unwearied %- at war with (%d+) realms, the longest (%d+) h%.$")
            if r then w = "не устали - воюют с " .. r .. " " .. ruPlural(r, "государством", "государствами", "государствами") .. ", дольше всего " .. l .. " ч." end
            return "воюет с " .. c1 .. ". Военная усталость: " .. w
        end
        c1 = s:match("^founded on: (.*)$")
        if c1 then return "основано на: " .. c1 end
        c1 = s:match("^(%d+) more of our stations ran out of energy cells$")
        if c1 then return "ещё " .. c1 .. " " .. ruPlural(c1, "наша станция осталась", "наши станции остались", "наших станций остались") .. " без энергоячеек" end
        c1 = s:match("^TO BECOME A DOMINION: own 5 sectors %(you: (%d+)%)$")
        if c1 then return "ЧТОБЫ СТАТЬ ДОМИНИОНОМ: владеть 5 секторами (у вас: " .. c1 .. ")" end
        -- workforce / steward (government file)
        c1, c2 = s:match("^Policy: (.*)$")
        if c1 then
            local p = ({ ["Generous rations and open docks"] = "щедрый паёк и открытые доки",
                         ["Welcoming quarters and steady rations"] = "уютные казармы и стабильный паёк",
                         ["Balanced rations and dues"] = "сбалансированный паёк и взносы",
                         ["Strict levies and tight rations"] = "строгие сборы и урезанный паёк",
                         ["Harsh dues and ration cuts"] = "жёсткие сборы и урезание пайка" })[c1]
            if p then return "Политика: " .. p end
        end
        c1, c2, c3 = s:match("^WORKERS %- (%a+) %(appeal (%d+) of 100%)$")
        if c1 then
            local b = ({ thriving = "ПРОЦВЕТАЮТ", steady = "СТАБИЛЬНО", strained = "НАПРЯЖЁННО", bleeding = "ТЕРЯЮТ ЛЮДЕЙ" })[c1:lower()] or c1
            return "РАБОЧИЕ - " .. b .. " (привлекательность " .. c2 .. " из 100)"
        end
        c1, c2, c3 = s:match("^This month: (%d+) workers? arrived, (%d+) left$")
        if c1 then return "В этом месяце: прибыло " .. c1 .. ", ушло " .. c2 end
        c1 = s:match("^Driving them away: (.*)$")
        if c1 then
            local t = c1
            t = t:gsub("war", "война"):gsub("plague", "эпидемия")
            t = t:gsub("(%d+) hostile ship", "%1 враждебный корабль"):gsub("(%d+) hostile ships", "%1 враждебных кораблей")
            return "Отталкивает их: " .. t
        end
        c1 = s:match("^Room for (%d+) more in the sector's habitats$")
        if c1 then return "Есть место ещё для " .. c1 .. " в жилых отсеках сектора" end
        -- "X has run out - production is waiting for it (N in store)"
        c1, c2 = s:match("^(.+) has run out %- production is waiting for it %(([%d,]+) in store%)$")
        if c1 then return c1 .. " закончился — производство ждёт его (на складе " .. c2 .. ")" end
        -- "no cargo drones aboard (room for N drones)"
        c1 = s:match("^no cargo drones aboard %(room for (%d+) drones%)$")
        if c1 then return "на борту нет грузовых дронов (место для " .. c1 .. " дронов)" end
        if s == "nobody lives aboard (it has no housing)" then return "на борту никто не живёт (нет жилья)" end
        -- "X already engaging under standing combat orders."
        c1 = s:match("^(.+) already engaging under standing combat orders%.$")
        if c1 then return c1 .. " уже вступает в бой по постоянным боевым приказам." end
        -- "Workforce shift (war): +1 arrived in X from Y."
        c1, c2, c3, c4 = s:match("^Workforce shift %((.-)%)%: %+?(%d+) arrived in (.+) from (.+)$")
        if c1 then
            local cause = ({ war = "война", plague = "эпидемия", opportunity = "возможность" })[c1] or c1
            return "Смена рабочей силы (" .. cause .. "): прибыло " .. c2 .. " в " .. c3 .. " из " .. c4
        end
        -- RU: the rest of the screen lines seen live 2026-12-30 (honours, councils, trade answers, inbox, log)
        c1, c2 = s:match("^(%d+) more of our stations ran out of energy cells%: (.+)$")
        if c1 then
            local d = ruTemplate(c2) or c2
            return "Ещё у " .. c1 .. " наших станций закончились энергоячейки: " .. d
        end
        c1, c2, c3 = s:match("^(.+) destroyed our (.+) around (.+)$")
        if c1 then return c1 .. " уничтожил нашу " .. c2 .. " в секторе " .. c3 end
        c1 = s:match("^the council was called into session%: (.+)$")
        if c1 then return "совет был созван: " .. (ruTemplate(c1) or c1) end
        c1 = s:match("^this hour (.+)$")
        if c1 then return "в этот час: " .. (ruTemplate(c1) or c1) end
        c1 = s:match("^HONOURS %- (%d+) awards?$")
        if c1 then return "НАГРАДЫ - " .. c1 end
        c1 = s:match("^HONOURS %- (.+)$")
        if c1 then return "НАГРАДЫ - " .. c1 end
        c1 = s:match("^no council called %- next sitting (.+)$")
        if c1 then return "совет не созван — следующее заседание через " .. c1 end
        if s == "no council called" then return "совет не созван" end
        if s == "the councils are not sitting (SETTINGS)" then return "советы не заседают (НАСТРОЙКИ)" end
        c1, c2 = s:match("^(%d+) realms? called %- next sitting (.+)$")
        if c1 then return "созвано государств: " .. c1 .. " — следующее заседание через " .. c2 end
        c1 = s:match("^(%d+) realms? called$")
        if c1 then return "созвано государств: " .. c1 end
        c1 = s:match("^only sittings that involve (.+)$")
        if c1 then return "только заседания с участием: " .. c1 end
        c1, c2 = s:match("^(.-) %- accepted by (.+) %- the war is over$")
        if c1 then return (A.RuTranslate(c1)) .. " — принято: " .. c2 .. " — война окончена" end
        c1, c2 = s:match("^(.-) %- accepted by (.+)$")
        if c1 then return (A.RuTranslate(c1)) .. " — принято: " .. c2 end
        c1, c2 = s:match("^(.-) %- refused by (.+)$")
        if c1 then return (A.RuTranslate(c1)) .. " — отклонено: " .. c2 end
        c1, c2 = s:match("^(.-) %- countered by (.+)$")
        if c1 then return (A.RuTranslate(c1)) .. " — встречное предложение от: " .. c2 end
        c1 = s:match("^Urgent supply request from (.+)$")
        if c1 then return "Срочный запрос на поставку от " .. c1 end
        c1 = s:match("^EXAM RESULT %- (.+)$")
        if c1 then return "РЕЗУЛЬТАТ ЭКЗАМЕНА - " .. c1 end
        c1 = s:match("^signed %- (.+)$")
        if c1 then return "подписано — " .. c1 end
        -- RU: FLEET > OPERATIONS ROOM header, the officer menu and the dice read line (live 2026-12-30)
        c1 = s:match("^CAMPAIGNS (%d+)$")
        if c1 then return "КАМПАНИИ " .. c1 end
        c1, c2, c3 = s:match("^campaigns: (%d+) known %- (%d+) under way %- (%d+) closed$")
        if c1 then return "кампании: известно " .. c1 .. " — в работе " .. c2 .. " — закрыто " .. c3 end
        c1 = s:match("^AI realms' campaigns: (.+)$")
        if c1 then return "кампании ИИ-государств: " .. (A.RuTranslate(c1)) end
        c1 = s:match("^agents may report: (.+)$")
        if c1 then return "агенты могут сообщать: " .. (A.RuTranslate(c1)) end
        c1 = s:match("^Read:%s*(.+)$")
        if c1 then
            local idw = ({ persuade = "убедить", bribe = "подкупить", threaten = "угрожать", deceive = "обмануть", poach = "переманить" })
            local bw = ({ ["near-certain"] = "почти наверняка", likely = "вероятно", even = "поровну", risky = "рискованно",
                          ["long shot"] = "почти безнадёжно", ["refused for now"] = "пока отказ" })
            local parts, any = {}, false
            for p in (c1 .. "  |  "):gmatch("(.-)%s*|%s*") do
                local id, band = p:match("^(%a+):%s*(.+)$")
                if id and idw[id] then any = true; parts[#parts + 1] = idw[id] .. ": " .. (bw[band] or band) end
            end
            if c1:find("he may be bluffing", 1, true) then any = true; parts[#parts + 1] = "возможно, он блефует" end
            if any then return "Шансы:  " .. table.concat(parts, "  |  ") end
        end
        -- RU: FLEET > OPERATIONS ROOM - the board count, the state chips, the officer cards, the order flow
        local c3, c4, c5, c6, c7, c8
        c1, c2 = s:match("^(%d+) (OFFICERS?) ON THE BOARD$")
        if c1 then return c1 .. " " .. ruPlural(c1, "ОФИЦЕР", "ОФИЦЕРА", "ОФИЦЕРОВ") .. " НА ДОСКЕ" end
        c1, c2 = s:match("^(%d+) (LEADERS?) ON THE BOARD$")
        if c1 then return c1 .. " " .. ruPlural(c1, "ЛИДЕР", "ЛИДЕРА", "ЛИДЕРОВ") .. " НА ДОСКЕ" end
        local chipW = { ["UNDER WAY"] = "В ХОДУ", WAITING = "ЖДУТ", FAILED = "ОШИБКА", STANDING = "НЕСУТ СЛУЖБУ",
                        IDLE = "БЕЗ ЗАДАЧ", ALL = "ВСЕ" }
        c1, c2 = s:match("^([%u ]+) (%d+)$")
        if c1 and chipW[c1] then return chipW[c1] .. " " .. c2 end
        -- "no mission  |  now: trade run in Neptune  |  own ship only (3 idle)"
        c1, c2, c3 = s:match("^(.-)  %|  now: (.-)  %|  (.-)$")
        if c1 then
            local ow = ({ ["trade run"] = "торговый рейс", ["auto-trade"] = "автоторговля", ["purchase run"] = "рейс закупки",
                ["sales run"] = "рейс продажи", trade = "торговля", ["auto-mine"] = "автодобыча", mining = "добыча",
                hold = "удержание позиции", patrol = "патруль", ["police patrol"] = "полицейский патруль", raid = "рейд",
                attack = "атака", escort = "эскорт", guard = "охрана", dock = "док", move = "переход", retreat = "отход",
                boarding = "абордаж", scouting = "разведка", prospecting = "поиск ресурсов", repair = "ремонт",
                resupply = "пополнение запасов", decommission = "утилизация", salvage = "спасение обломков",
                ["collection run"] = "рейс сбора", rescue = "спасение", undock = "отстыковка", ["deposit run"] = "рейс сдачи",
                ["replacement ship order"] = "заказ корабля замены", ["fleet supply"] = "снабжение флота",
                ["no orders"] = "без приказов" })
            local op = c1
            if op == "no mission" then op = "нет задания" elseif op == "their mission" then op = "своя операция" end
            local now = ow[c2] or c2
            local w0, sec0 = c2:match("^(.-) in (.+)$")
            if w0 then now = (ow[w0] or w0) .. " в " .. sec0 end
            local ships = c3
            local idle = ships:match("^(.-) %((%d+) idle%)$")
            if idle then ships = idle end
            local idleN = c3:match("%((%d+) idle%)$")
            if ships == "own ship only" then ships = "только свой корабль"
            else
                local n2, w2 = ships:match("^(%d+) ships? under them$")
                if n2 then ships = n2 .. " " .. ruPlural(n2, "корабль", "корабля", "кораблей") .. " в подчинении" end
            end
            if idleN then ships = ships .. " (" .. idleN .. " без задач)" end
            return op .. "  |  сейчас: " .. now .. "  |  " .. ships
        end
        c1 = s:match("^You %-> (.+)$")
        if c1 then return "Вы → " .. c1 end
        if s == "on record" then return "в записи" end
        -- ORDER FLOW outcome + reason ("UNDER WAY - their ship is on it now")
        local flowWhy = { ["their ship is on it now"] = "их корабль уже выполняет это", ["ran to its end"] = "выполнен до конца",
            ["cancelled before it finished"] = "отменён до завершения", ["replaced by a newer order"] = "заменён новым приказом",
            ["could no longer be carried out"] = "больше не может быть выполнен", ["the end was not seen"] = "конец не зафиксирован" }
        c1, c2 = s:match("^([%u ]+) %- (.+)$")
        if c1 and flowWhy[c2] then return (A.RuTranslate(c1)) .. " — " .. flowWhy[c2] end
        -- "N hostile (S S / M M / L L) - nearest NAME, KM km - seen by WHO"
        c1, c2, c3, c4, c5, c6, c7, c8 = s:match("^(%d+) hostile %((%d+) S / (%d+) M / (%d+) L%) %- nearest (.-), ([%d,%.]+) km %- seen by (.+)$")
        if c1 then
            return "врагов: " .. c1 .. " (" .. c2 .. " S / " .. c3 .. " M / " .. c4 .. " L) — ближайший: " .. c5 .. ", " .. c6
                .. " км — видит: " .. c7
        end
        -- "Sector - Station - K kills / L lost"
        c1, c2, c3, c4 = s:match("^(.-) %- (.+) %- (%d+) kills / (%d+) lost$")
        if c1 then return c1 .. " — " .. c2 .. " — убито: " .. c3 .. " / потеряно: " .. c4 end
        -- RU: the officer file (A.CareerPathLines, A.AppointEvidence, the bonds line, the clearance and the chart button)
        c1, c2 = s:match("^Next: (.+) %- only time stands between them and it: (%d+) days?%.$")
        if c1 then return "Следующее: " .. (A.RuTranslate(c1)) .. " — осталось только время: " .. c2 .. " " .. ruPlural(c2, "день", "дня", "дней") .. "." end
        c1 = s:match("^Next: (.+)%.$")
        if c1 then return "Следующее: " .. (A.RuTranslate(c1)) .. "." end
        c1 = s:match("^Ready for (.+) %- promotion is given in person%.$")
        if c1 then return "Готов к званию " .. (A.RuTranslate(c1)) .. " — повышение даётся лично." end
        c1 = s:match("^Their record meets (.+); there is no place available in that grade%.$")
        if c1 then return "Их послужной список соответствует званию " .. (A.RuTranslate(c1)) .. "; свободной должности в этом звании нет." end
        if s == "The highest rank of the corps." then return "Высшее звание корпуса." end
        -- "[OPERATIONS] the Order of Merit, ... - tour 1/5, operations 0/3"
        c1, c2, c3 = s:match("^%[([%u ]+)%] (.-) %- (.+)$")
        if c1 and c1 ~= "" and (c1 == "OPERATIONS" or c1 == "IN ACTION" or c1 == "BY ORDERS" or c1 == "A POSTING"
                or c1 == "TIME" or c1 == "THE FLEET" or c1 == "IN PERSON") then
            local lev = ({ OPERATIONS = "ОПЕРАЦИИ", ["IN ACTION"] = "В БОЮ", ["BY ORDERS"] = "ПО ПРИКАЗАМ",
                           ["A POSTING"] = "НАЗНАЧЕНИЕ", TIME = "ВРЕМЯ", ["THE FLEET"] = "ФЛОТ", ["IN PERSON"] = "ЛИЧНО" })[c1]
            local what = c2
            local req = ({ ["the Order of Merit, a Silver Nova or a second Bronze Comet"] = "орден Заслуг, Серебряная Нова или второй Бронзовый Комета",
                ["a Fleet Commendation, Bronze Comet or Meritorious Service Medal"] = "благодарность Флота, Бронзовая Комета или медаль За образцовую службу",
                ["the Order of Merit or a Silver Nova"] = "орден Заслуг или Серебряная Нова",
                ["the Distinguished Command Medal or the Fleet Cross"] = "медаль Отличного командования или Крест Флота",
                ["a command of their own (the Command in Space insignia)"] = "собственное командование (знак «Командование в космосе»)",
                ["a flag command (the Flag Command star)"] = "флагманское командование (звезда «Флагманское командование»)",
                ["a flag command held"] = "занимает флагманское командование",
                ["service in at least one campaign"] = "служба хотя бы в одной кампании",
                ["service in at least two campaigns"] = "служба хотя бы в двух кампаниях",
                ["campaign service and two battle stars"] = "служба в кампаниях и две боевые звезды",
                ["a warfare qualification (Void Warfare pin, Strike Wings, Deep Recon badge or Logistics device)"] = "боевая квалификация (знак «Война в пустоте», Ударные крылья, знак Глубокой разведки или знак Логистики)",
                ["personal decoration"] = "личная награда" })
            what = req[what] or what
            what = what:gsub("^(%d+) personal decorations?$", function(n) return n .. " " .. ruPlural(n, "личная награда", "личные награды", "личных наград") end)
            local prog = c3
            prog = prog:gsub("tour (%d+)/(%d+)", "выслуга %1/%2")
            prog = prog:gsub("operations (%d+)/(%d+)", "операции %1/%2")
            prog = prog:gsub("campaigns (%d+)/(%d+)", "кампании %1/%2")
            prog = prog:gsub("battle stars (%d+)/(%d+)", "боевые звёзды %1/%2")
            prog = prog:gsub("decorations (%d+)/(%d+)", "награды %1/%2")
            prog = prog:gsub("recon (%d+)/(%d+)", "разведка %1/%2")
            prog = prog:gsub("logistics (%d+)/(%d+)", "логистика %1/%2")
            prog = prog:gsub("(%d+) more days?", "%1 " .. "дн.")
            prog = prog:gsub("(%d+) open seats? he could take", function(n) return "свободных должностей: " .. n end)
            prog = prog:gsub("no open seat he could take", "свободных должностей нет")
            prog = prog:gsub("^needs a (.+)'s seat$", "нужна должность %1")
            return "[" .. lev .. "] " .. what .. " — " .. prog
        end
        c1, c2 = s:match("^%[THE FLEET%] (.+) %- one rank below %- acting appointment only$")
        if c1 then return "[ФЛОТ] " .. c1 .. " — на ступень ниже — только временное назначение" end
        c1 = s:match("^%[THE FLEET%] (.+)$")
        if c1 then return "[ФЛОТ] " .. (A.RuTranslate(c1)) end
        c1, c2, c3, c4 = s:match("^(.-), (%d+) decorations?%(s%), (%d+) ships?%(s%) under him, now holds (.+)$")
        if c1 then
            return c1 .. ", наград: " .. c2 .. ", кораблей под началом: " .. c3 .. ", сейчас занимает " .. ruScope(c4)
        end
        c1, c2, c3 = s:match("^(%d+) decorations?%(s%), (%d+) ships?%(s%) under him$")
        if c1 then return "наград: " .. c1 .. ", кораблей под началом: " .. c2 end
        c1, c2, c3, c4 = s:match("^(.-), (%d+) decorations?, (%d+) ships? under him, now holds (.+)$")
        if c1 then
            return c1 .. ", наград: " .. c2 .. ", кораблей под началом: " .. c3 .. ", сейчас занимает " .. ruScope(c4)
        end
        c1, c2 = s:match("^(%d+) decorations?, (%d+) ships? under him$")
        if c1 then return "наград: " .. c1 .. ", кораблей под началом: " .. c2 end
        c1 = s:match("^(%d+) decoration%(s%)$")
        if c1 then return "наград: " .. c1 end
        c1 = s:match("^(%d+) ship%(s%) under him$")
        if c1 then return "кораблей под началом: " .. c1 end
        if s == "protege of" then return "протеже" end
        c1 = s:match("^protege of (.+)$")
        if c1 then return "протеже " .. c1 end
        c1 = s:match("^now holds (.+)$")
        if c1 then return "сейчас занимает " .. ruScope(c1) end
        c1 = s:match("^(.-) %- one rank below %- acting appointment only$")
        if c1 then return c1 .. " — на ступень ниже — только временное назначение" end
        c1 = s:match("^(.-) %- one rank below %- acting appointment only %- promote him first %(a separate decision; a field promotion makes him acting in the rank%)$")
        if c1 then return c1 .. " — на ступень ниже — только временное назначение — сначала повысьте (отдельное решение; полевое повышение делает его и.о. в этом звании)" end
        -- RU: bonds ("Rival of X - took Y's command", "disputed the board's ...")
        local bondWhy = function(w)
            local a = w:match("^took (.-)'s command$")
            if a then return "занял командование: " .. a end
            a = w:match("^disputed the board's (.+)$")
            if a then
                local f = ({ reprimand = "выговор", concern = "замечание", relief = "отстранение" })[a] or a
                return "оспорил решение комиссии: " .. f
            end
            return A.RuTranslate(w)
        end
        c1, c2 = s:match("^Rival of (.-) %- (.+)$")
        if c1 then return "Соперник " .. c1 .. " — " .. bondWhy(c2) end
        c1 = s:match("^Rival of (.+)$")
        if c1 then return "Соперник " .. c1 end
        c1 = s:match("^Protege of (.+)$")
        if c1 then return "Протеже " .. c1 end
        c1 = s:match("^Mentor to (.+)$")
        if c1 then return "Наставник " .. c1 end
        c1 = s:match("^Served with (.+)$")
        if c1 then return "Служил с " .. c1 end
        -- lower-case bonds on the officers' cards ("rival of X", "served with X", "fought beside X")
        c1, c2 = s:match("^rival of (.-) %- (.+)$")
        if c1 then return "соперник: " .. c1 .. " — " .. bondWhy(c2) end
        c1 = s:match("^rival of (.+)$")
        if c1 then return "соперник: " .. c1 end
        c1 = s:match("^protege of (.+)$")
        if c1 then return "протеже: " .. c1 end
        c1 = s:match("^mentor to (.+)$")
        if c1 then return "наставник: " .. c1 end
        c1 = s:match("^served with (.+)$")
        if c1 then return "служил с: " .. c1 end
        c1 = s:match("^fought beside (.+)$")
        if c1 then return "сражался вместе: " .. c1 end
        if s == "since your records began" then return "с начала ваших записей" end
        c1 = s:match("^SHOW (.-) ON THE CHART$")
        if c1 then return "ПОКАЗАТЬ " .. string.upper(ruScope(c1)) .. " НА КАРТЕ" end
        if s == "SHOW ON THE CHART" then return "ПОКАЗАТЬ НА КАРТЕ" end
        -- "Катерина Джеймс advises waiting: <reason>" / " advises waiting on <scope>: <reason>"
        c1, c2, c3 = s:match("^(.+) advises waiting on (.+): (.+)$")
        if c1 then return c1 .. " советует подождать с " .. ruScope(c2) .. ": " .. c3 end
        c1, c2 = s:match("^(.+) advises waiting: (.+)$")
        if c1 then return c1 .. " советует подождать: " .. c2 end
        c1, c2, c3 = s:match("^(.+) recommends (.+): (.+)$")
        if c1 then return c1 .. " рекомендует " .. c2 .. ": " .. c3 end
        -- RU: DOCTRINE - the standing break-off lines and their states
        c1, c2 = s:match("^Break off at hull: (%d+)%% hull$")
        if c1 then return "Отход при корпусе: " .. c1 .. "% корпуса" end
        c1, c2 = s:match("^Break off at shield: (%d+)%% shields$")
        if c1 then return "Отход при щитах: " .. c1 .. "% щитов" end
        c1 = s:match("^Obeyed exactly: every captain breaks off at (%d+)%%%.$")
        if c1 then return "Исполняется точно: каждый капитан отходит при " .. c1 .. "%." end
        if s == "BUILT LINE" then return "ТИПОВАЯ НОРМА" end
        if s == "YOUR ORDER" then return "ВАШ ПРИКАЗ" end
        if s == "OFF" then return "ВЫКЛ" end
        if s == "Each crew moves it with its piloting and morale: a veteran crew stays in longer." then
            return "Каждый экипаж сдвигает его своим пилотированием и боевым духом: опытный экипаж держится дольше."
        end
        if s == "Shields never send a captain out of the fight." then return "Щиты никогда не уводят капитана из боя." end
        if s == "Withdraw when badly hurt is OFF: under fire, your captains do not withdraw on these lines." then
            return "Отход при тяжёлых повреждениях ВЫКЛ: под огнём ваши капитаны не отходят по этим нормам."
        end
        -- RU: FLEET > OPERATION - the title, the phase tabs, the task cards, the relay
        c1 = s:match("^OPERATION (.+)$")
        if c1 then return "ОПЕРАЦИЯ " .. string.upper(c1) end
        c1 = s:match("^(.-)'s operation$")
        if c1 then return "операция: " .. c1 end
        c1, c2 = s:match("^PHASE (%d+) OF (%d+)$")
        if c1 then return "ЭТАП " .. c1 .. " ИЗ " .. c2 end
        c1, c2 = s:match("^PHASE (%d+) %- (.+)$")
        if c1 then return "ЭТАП " .. c1 .. " — " .. (A.RuTranslate(c2)) end
        if s == "This officer has no operation on file." then return "У этого офицера нет операции." end
        c1 = s:match("^(.-) has no operation on file%.$")
        if c1 then return c1 .. " — операции нет." end
        c1, c2 = s:match("^Waits for Phase (%d+): it begins only when every task there has really ended%. Until then its orders are held, never sent early%.$")
        if c1 then return "Ждёт этап " .. c1 .. ": он начинается, только когда все задачи там действительно завершены. До этого его приказы держатся и никогда не отправляются раньше." end
        c1 = s:match("^Began when every task of Phase (%d+) had really ended%.$")
        if c1 then return "Начат, когда все задачи этапа " .. c1 .. " действительно завершились." end
        c1 = s:match("^(.+) Ended: the end of each task was seen%.$")
        if c1 then
            local base = ruTemplate(c1) or c1
            return base .. " Закончено: конец каждой задачи был виден."
        end
        c1 = s:match("^(.+) It has passed, but its end was not seen on record%.$")
        if c1 then
            local base = ruTemplate(c1) or c1
            return base .. " Он прошёл, но его конец не зафиксирован."
        end
        c1, c2 = s:match("^Target: (.+) %- for (%d+) min$")
        if c1 then return "Цель: " .. c1 .. " — на " .. c2 .. " мин" end
        c1, c2 = s:match("^Target: (.+) %- for (%d+) s$")
        if c1 then return "Цель: " .. c1 .. " — на " .. c2 .. " с" end
        c1 = s:match("^Target: (.+)$")
        if c1 then return "Цель: " .. c1 end
        c1 = s:match("^No target named%. %- for (%d+) min$")
        if c1 then return "Цель не названа — на " .. c1 .. " мин" end
        c1 = s:match("^No target named%. %- for (%d+) s$")
        if c1 then return "Цель не названа — на " .. c1 .. " с" end
        c1 = s:match("^Done when: (.+)$")
        if c1 then return "Готово когда: " .. (ruTemplate(c1) or A.RuTranslate(c1)) end
        c1 = s:match("^held for Phase (%d+)$")
        if c1 then return "держится до этапа " .. c1 end
        c1 = s:match("^Phase (%d+) done$")
        if c1 then return "этап " .. c1 .. " завершён" end
        c1, c2, c3, c4 = s:match("^Phase (%d+): orders from (.-) to (.-) by courier ?(.*)%.$")
        if c1 then
            return "Этап " .. c1 .. ": приказы от " .. c2 .. " к " .. c3
                .. ((c4 ~= "" and c4 ~= nil) and (" — курьером " .. c4) or " — курьером") .. "."
        end
        c1, c2, c3 = s:match("^Phase (%d+): orders from (.-) to (.-) by comms%.$")
        if c1 then return "Этап " .. c1 .. ": приказы от " .. c2 .. " к " .. c3 .. " — по связи." end
        c1, c2, c3 = s:match("^Phase (%d+): orders from (.-) to (.-)%.$")
        if c1 then return "Этап " .. c1 .. ": приказы от " .. c2 .. " к " .. c3 .. "." end
    end
    return nil
end

function ruTranslateAll(s)
    local t = A.RuTranslate(s)
    if t ~= s then return t end
    local lead, body, tail = s:match("^(%s*)(.-)(%s*)$")
    if body and body ~= "" and body ~= s then
        -- RU: a screen draws many labels with a leading "  " ("  ORDER FLOW", "  YOUR ORDER", "  REPORTED").
        -- The dictionary is keyed on the bare text, so look the trimmed body up before the templates.
        local tb = A.RuTranslate(body)
        if tb ~= body then return lead .. tb .. tail end
        t = ruTemplate(body)
        if t then return lead .. t .. tail end
    else
        t = ruTemplate(s)
        if t then return t end
    end
    return s
end

-- ---- properties: translate the text-bearing fields of a widget property table ------------------------------
local PROP_TEXT_KEYS = { "mouseOverText", "defaultText", "text", "title", "tooltip", "helpOverlayText" }

local function trProps(props)
    if type(props) ~= "table" then return props end
    local out = nil
    for i = 1, #PROP_TEXT_KEYS do
        local k = PROP_TEXT_KEYS[i]
        local v = props[k]
        if type(v) == "string" then
            local tv = ruTranslateAll(v)
            if tv ~= v then
                if not out then
                    out = {}
                    for kk, vv in pairs(props) do out[kk] = vv end
                end
                out[k] = tv
            end
        end
    end
    return out or props
end

-- ---- dropdown options: copy the list only when an option label actually changes ---------------------------
local function trOptions(options)
    if type(options) ~= "table" then return options end
    local out = nil
    for i = 1, #options do
        local o = options[i]
        if type(o) == "table" and type(o.text) == "string" then
            local tv = ruTranslateAll(o.text)
            if tv ~= o.text then
                if not out then
                    out = {}
                    for ii = 1, #options do out[ii] = options[ii] end
                end
                local o2 = {}
                for k, v in pairs(o) do o2[k] = v end
                o2.text = tv
                out[i] = o2
            end
        end
    end
    return out or options
end

local function protoOf(obj)
    local mt = getmetatable(obj)
    return mt and mt.__index or nil
end

-- ---- setText/setText2 on button / icon / editbox / slidercell prototypes ------------------------------------
local function wrapSetText(proto)
    if type(proto) ~= "table" or proto._aicRuSetText then return end
    proto._aicRuSetText = true
    local names = { "setText", "setText2" }
    for i = 1, #names do
        local name = names[i]
        local orig = proto[name]
        if type(orig) == "function" then
            proto[name] = function(self, text, properties)
                if type(text) == "string" then text = ruTranslateAll(text) end
                properties = trProps(properties)
                return orig(self, text, properties)
            end
        end
    end
end

local function hookCellWidget(cell)
    local p = protoOf(cell)
    if p then wrapSetText(p) end
end

-- ---- cell prototypes: createText / createButton / createDropDown / createEditBox / ... ----------------------
local function hookCell(cell)
    local p = protoOf(cell)
    if type(p) ~= "table" or p._aicRuCell then return end
    p._aicRuCell = true

    local oCreateText = p.createText
    if type(oCreateText) == "function" then
        p.createText = function(self, text, properties)
            if type(text) == "string" then text = ruTranslateAll(text) end
            properties = trProps(properties)
            return oCreateText(self, text, properties)
        end
    end

    local oCreateBoxText = p.createBoxText
    if type(oCreateBoxText) == "function" then
        p.createBoxText = function(self, text, properties)
            if type(text) == "string" then text = ruTranslateAll(text) end
            properties = trProps(properties)
            return oCreateBoxText(self, text, properties)
        end
    end

    local oCreateButton = p.createButton
    if type(oCreateButton) == "function" then
        p.createButton = function(self, properties)
            properties = trProps(properties)
            local r = oCreateButton(self, properties)
            hookCellWidget(self)
            return r
        end
    end

    local oCreateDropDown = p.createDropDown
    if type(oCreateDropDown) == "function" then
        p.createDropDown = function(self, options, properties)
            options = trOptions(options)
            properties = trProps(properties)
            local r = oCreateDropDown(self, options, properties)
            hookCellWidget(self)
            return r
        end
    end

    local oCreateEditBox = p.createEditBox
    if type(oCreateEditBox) == "function" then
        p.createEditBox = function(self, properties)
            properties = trProps(properties)
            local r = oCreateEditBox(self, properties)
            hookCellWidget(self)
            return r
        end
    end

    local oCreateCheckBox = p.createCheckBox
    if type(oCreateCheckBox) == "function" then
        p.createCheckBox = function(self, checked, properties)
            properties = trProps(properties)
            local r = oCreateCheckBox(self, checked, properties)
            hookCellWidget(self)
            return r
        end
    end

    local oCreateIcon = p.createIcon
    if type(oCreateIcon) == "function" then
        p.createIcon = function(self, icon, properties)
            properties = trProps(properties)
            local r = oCreateIcon(self, icon, properties)
            hookCellWidget(self)
            return r
        end
    end

    local oCreateSliderCell = p.createSliderCell
    if type(oCreateSliderCell) == "function" then
        p.createSliderCell = function(self, ...)
            local r = oCreateSliderCell(self, ...)
            hookCellWidget(self)
            return r
        end
    end
end

-- ---- row prototype: hook the first cell of every row ------------------------------------------------------
local function hookRow(row)
    if type(row) ~= "table" then return end
    local cell = row[1]
    if cell then hookCell(cell) end
end

local function hookTable(tbl)
    local p = protoOf(tbl)
    if type(p) ~= "table" or p._aicRuTable then return end
    p._aicRuTable = true
    local oAddRow = p.addRow
    if type(oAddRow) == "function" then
        p.addRow = function(self, ...)
            local r = oAddRow(self, ...)
            hookRow(r)
            return r
        end
    end
end

local function hookFrame(frame)
    local p = protoOf(frame)
    if type(p) ~= "table" or p._aicRuFrame then return end
    p._aicRuFrame = true
    local oAddTable = p.addTable
    if type(oAddTable) == "function" then
        p.addTable = function(self, ...)
            local t = oAddTable(self, ...)
            hookTable(t)
            return t
        end
    end
end

-- ---- install: wrap Helper.createFrameHandle once ----------------------------------------------------------
-- RU: the mod shows its notifications through AddUITriggeredEvent - the message is translated, nothing else.
-- It is wrapped here, after the widget hooks, and guarded: a missing or changed engine function must never
-- stop the interface translation from installing.
local function hookNotifications()
    local H = rawget(_G, "Helper")
    local oEvent = rawget(_G, "AddUITriggeredEvent")
    if type(oEvent) ~= "function" or H._aicRuEvent then return end
    H._aicRuEvent = true
    _G.AddUITriggeredEvent = function(ns, ev, data, ...)
        if type(data) == "table" and data.type == "show_notification" and type(data.message) == "string" then
            local t = ruTranslateAll(data.message)
            if t ~= data.message then data.message = t end
        end
        return oEvent(ns, ev, data, ...)
    end
end


-- ---- RU: memories (HE REMEMBERS / the Dossier) ------------------------------------------------
-- The stored record is the model's wire text: English templates written by the mod's systems, with
-- markers ([episode], [tag], "the player") that the memory code reads. Nothing stored changes here.
-- What the player READS goes through FactForDisplay -> MemProse -> MemTidy (HubMemories calls it),
-- so this layer rebuilds that reading in Russian: HubMemories is wrapped, the record stays as filed.
-- A memory written by the model in Russian, or an English one whose shape is not known here, is
-- returned word for word.
local RU_MEM_ATTEMPT = {
    ["the commander tried to talk me round and I was not moved"] = "командир пытался меня переубедить, но не преуспел",
    ["the commander tried to talk me round and half convinced me"] = "командир пытался меня переубедить и наполовину убедил",
    ["the commander tried to talk me round and won me over"] = "командир пытался меня переубедить и убедил меня",
    ["the commander tried to talk me round and won me over completely"] = "командир пытался меня переубедить и полностью убедил меня",
    ["the commander offered me a bribe and I turned it down"] = "командир предложил мне взятку, но я отказался",
    ["the commander offered me a bribe and I was tempted"] = "командир предложил мне взятку, и я заколебался",
    ["the commander offered me a bribe and I took it"] = "командир предложил мне взятку, и я её взял",
    ["the commander offered me a bribe and I took it gladly"] = "командир предложил мне взятку, и я с радостью её взял",
    ["the commander threatened me and it did not frighten me"] = "командир мне угрожал, но меня это не испугало",
    ["the commander threatened me and it shook me"] = "командир мне угрожал, и я дрогнул",
    ["the commander threatened me and it worked"] = "командир мне угрожал, и это сработало",
    ["the commander threatened me and it frightened me badly"] = "командир мне угрожал, и я сильно испугался",
    ["the commander tried to deceive me and I saw through it"] = "командир пытался меня обмануть, но я это раскусил",
    ["the commander tried to deceive me and I was not sure what to believe"] = "командир пытался меня обмануть, и я не знал, чему верить",
    ["the commander tried to hire me away and I said no"] = "командир пытался меня переманить, но я отказался",
    ["the commander tried to hire me away and I thought about it"] = "командир пытался меня переманить, и я задумался",
    ["the commander tried to hire me away and I agreed"] = "командир пытался меня переманить, и я согласился",
    ["the commander tried to hire me away and I agreed at once"] = "командир пытался меня переманить, и я сразу согласился",
}
local RU_MEM_GEN = {
    ["and it did not work"] = "и это не сработало",
    ["and it half worked"] = "и это сработало наполовину",
    ["and it worked"] = "и это сработало",
    ["and it worked well"] = "и это сработало как надо",
}
local RU_MEM_NUM = { none = "ни одного", one = "один", two = "два", three = "три", four = "четыре", five = "пять",
    six = "шесть", seven = "семь", eight = "восемь", nine = "девять", ten = "десять" }

local function ruMemAttempt(part)
    local t = RU_MEM_ATTEMPT[part]
    if t then return t end
    local ci, tail = part:match("^the commander tried to (%a+) me (and .*)$")
    if ci and tail and RU_MEM_GEN[tail] then
        return "командир пытался повлиять на меня (" .. ci .. "), " .. RU_MEM_GEN[tail]
    end
    return nil
end

-- one "part" of a memory sentence: "We talked at X", "the commander paid 500 credits", an attempt
local function ruMemPart(part)
    local p = part
    local where = p:match("^We talked at (.+)$")
    if where then return "Мы говорили в " .. where end
    if p == "We talked" then return "Мы говорили" end
    local paid = p:match("^the commander paid ([%d,]+) credits$")
    if paid then return "командир заплатил " .. paid .. " Кр" end
    local began = p:match('^the commander began with "(.*)"$')
    if began then return "командир начал с «" .. began .. "»" end
    local a = ruMemAttempt(p)
    if a then return a end
    return p
end

-- "We talked at Argon Prime; the commander paid 500 credits; attempts" -> Russian, parts joined by "; "
local function ruMemBody(s)
    s = tostring(s or "")
    local tailDot = (s:sub(-1) == ".") and "." or ""
    if tailDot == "." then s = s:sub(1, -2) end
    local out = {}
    for part in (s .. ";"):gmatch("%s*(.-)%s*;") do
        if part ~= "" then out[#out + 1] = ruMemPart(part) end
    end
    if #out == 0 then return nil end
    return table.concat(out, "; ") .. tailDot
end

local function ruMemWhen(when)
    if when == "Just now" then return "Только что" end
    if when == "An hour ago" then return "Час назад" end
    if when == "A day ago" then return "День назад" end
    local n, unit = when:match("^(%d+) (%a+)$")
    if not n then return nil end
    n = tonumber(n) or 0
    if unit == "hour" or unit == "hours" then return tostring(n) .. " " .. ruPlural(n, "час", "часа", "часов") .. " назад" end
    if unit == "day" or unit == "days" then return tostring(n) .. " " .. ruPlural(n, "день", "дня", "дней") .. " назад" end
    return nil
end

-- pure: the stamp of a conversation memory -> "Just now", "An hour ago", "3 hours ago", ... + where + rest
-- (Lua patterns have no alternation, so every shape is tried on its own)
local RU_MEM_STAMP = { "Just now", "An hour ago", "A day ago" }
local function ruMemStamp(s)
    for _, w in ipairs(RU_MEM_STAMP) do
        local where, rest = s:match("^" .. w .. " at ([^:]+): (.*)$")
        if where then return w, where, rest end
        rest = s:match("^" .. w .. ": (.*)$")
        if rest then return w, nil, rest end
    end
    local n, unit, where, rest = s:match("^(%d+) (hours?) ago at ([^:]+): (.*)$")
    if n then return n .. " " .. unit, where, rest end
    n, unit, rest = s:match("^(%d+) (hours?) ago: (.*)$")
    if n then return n .. " " .. unit, nil, rest end
    n, unit, where, rest = s:match("^(%d+) (days?) ago at ([^:]+): (.*)$")
    if n then return n .. " " .. unit, where, rest end
    n, unit, rest = s:match("^(%d+) (days?) ago: (.*)$")
    if n then return n .. " " .. unit, nil, rest end
    return nil
end

-- pure: one displayed memory line -> Russian (the same line when its shape is not known here)
function A.RuMemory(s)
    if type(s) ~= "string" or s == "" then return s end
    -- 1. a stamped conversation: "Just now at Argon Prime: We talked at ...; ..."
    local when, where, rest = ruMemStamp(s)
    if when then
        local w = ruMemWhen(when)
        if w then
            local body = ruMemBody(rest) or rest
            if where then return w .. " в " .. where .. ": " .. body end
            return w .. ": " .. body
        end
    end
    -- 2. an unsummarised conversation: "We talked at Argon Prime; ..."
    if s:match("^We talked") then
        local b = ruMemBody(s)
        if b then return b end
    end
    -- 3. the older reading of the same record: "Spoke with you at X - N exchanges; ..."
    local where2, n, tail = s:match("^Spoke with you at ([^%-]+) %- (%d+) exchanges(.*)$")
    if not n then n, tail = s:match("^Spoke with you %- (%d+) exchanges(.*)$") end
    if n then
        local rest2 = tostring(tail or ""):gsub("^;%s*", "")
        local out = "Говорили с вами" .. (where2 and (" в " .. where2) or "") .. " — " .. n .. " " .. ruPlural(n, "реплика", "реплики", "реплик")
        if rest2 ~= "" then
            local b = ruMemBody(rest2)
            if b then out = out .. "; " .. b:gsub("^the commander", "командир") end
        end
        return out
    end
    -- 4. the receipts of orders that did not happen
    local lead, body = s:match("^(Orders of mine that could not be carried out): (.*)$")
    if lead then return "Мои приказы, которые не удалось выполнить: " .. body end
    if s == "Some of my orders could not be carried out." then return "Некоторые мои приказы не удалось выполнить." end
    local ol = s:match("^The commander gave the order directly: (.*)%. It is in effect%.$")
    if ol then return "Командир отдал приказ напрямую: " .. ol .. ". Он действует." end
    -- 5. after-action records (MemTidy's openings)
    if s:match("^After a fight in which no ship was lost on either side: ") then
        return "После боя, в котором ни одна сторона не потеряла ни одного корабля: " .. s:match("^After a fight in which no ship was lost on either side: (.*)$")
    end
    local l, k, rest3 = s:match("^After a fight in which we lost (%a+) and destroyed (%a+): (.*)$")
    if l and RU_MEM_NUM[l] and RU_MEM_NUM[k] then
        return "После боя, в котором мы потеряли " .. RU_MEM_NUM[l] .. " и уничтожили " .. RU_MEM_NUM[k] .. ": " .. rest3
    end
    -- 6. a relayed report
    local to, said = s:match("^I reported to ([^:]+): (.*)$")
    if to then return "Я доложил " .. to .. ": " .. said end
    return s
end

-- RU: HubMemories is what both HE REMEMBERS (aic_comm.lua) and the Dossier tab (aic_hub.lua) read.
local function hookMemories()
    if A._ruHubMem or type(A.HubMemories) ~= "function" then return end
    A._ruHubMem = true
    local orig = A.HubMemories
    A.HubMemories = function(...)
        local r = orig(...)
        if type(r) == "table" then
            for _, e in ipairs(r) do
                if type(e) == "table" and type(e.event) == "string" then
                    local t = A.RuMemory(e.event)
                    if t ~= e.event then e.event = t end
                end
            end
        end
        return r
    end
end
hookMemories()

local function install()
    local H = rawget(_G, "Helper")
    if type(H) ~= "table" or type(H.createFrameHandle) ~= "function" then return false end
    if H._aicRuHooked then return true end
    local oCreate = H.createFrameHandle
    H.createFrameHandle = function(menu, properties)
        local f = oCreate(menu, properties)
        if f then hookFrame(f) end
        return f
    end
    H._aicRuHooked = true
    pcall(hookNotifications)
    log("hooks installed (" .. tostring(next(DICT) ~= nil and "dictionary loaded" or "empty dictionary") .. ")")
    return true
end

A.RuText = ruTranslateAll   -- RU: the full translator (dictionary + composed lines) for other modules (settings search)
A.RuInstall = install
local installed = install()

if not installed and type(RegisterEvent) == "function" then
    RegisterEvent("AIChat.poll", function()
        if not installed then installed = install() end
    end)
end

log("aic_ru.lua loaded")
