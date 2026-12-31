# -*- coding: utf-8 -*-
"""One-off generator of tools_ru/ru_patch/patches.json for the AiLive RU localization patcher."""

import json
import os

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
OUT = os.path.join(HERE, 'ru_patch', 'patches.json')

ORIG_BLOCK = """    do
        local okF, full = pcall(function() return ht:getFullHeight() end)
        if okF and type(full) == "number" and full > _useH then
            local newH = math.min(full, math.max(_availH, _useH))
            local ny = _transBottom - newH
            if ny < _ceiling then ny = _ceiling end
            ht.properties.maxVisibleHeight = newH
            ht.properties.y = ny
            if tt and tt.properties then tt.properties.y = ny - Helper.scaleY(26) end
        end
    end"""

NEW_BLOCK = """    -- RU chat window fix: the table's own height is set to the content the engine measured
    -- (never to the old rows x 19 estimate), so the dark plate hugs the text: no gap above the
    -- choice block and no bar under a short reply. A transcript longer than the ceiling scrolls,
    -- as before. A failed measurement falls back to the old estimate instead of freezing the layout.
    do
        local okF, full = pcall(function() return ht:getFullHeight() end)
        local okT, tth = pcall(function() return tt:getFullHeight() end)
        local _stdH = tonumber(Helper.standardButtonHeight) or 26
        local _tth = (okT and type(tth) == "number" and tth > 0) and tth or Helper.scaleY(_stdH)
        if _tth < Helper.scaleY(20) or _tth > Helper.scaleY(90) then _tth = Helper.scaleY(_stdH) end
        local _contentH = (okF and type(full) == "number" and full > 0) and full or _useH
        local newH = math.min(_contentH, _availH)
        local ny = _transBottom - newH
        if ny < _ceiling then ny = _ceiling end
        ht.properties.maxVisibleHeight = newH
        ht.properties.y = ny
        tt.properties.y = ny - _tth
    end"""

ORIG_HT_BG = """local ht = frame:addTable(3, { tabOrder = menu._tab, x = px, y = ty, width = tw,
                                   maxVisibleHeight = _useH,     -- #382b: overflow SCROLLS, not overflows
                                   backgroundID = "solid",
                                   backgroundColor = TOK.plate,
                                   highlightMode = "off" })"""
NEW_HT_BG = """local ht = frame:addTable(3, { tabOrder = menu._tab, x = px, y = ty, width = tw,
                                   maxVisibleHeight = _useH,     -- #382b: overflow SCROLLS, not overflows
                                   backgroundID = "solid",
                                   backgroundColor = TOK.plate,
                                   backgroundPadding = 0,        -- RU: no dark rim: the transcript plate is exactly its table
                                   highlightMode = "off" })"""

ORIG_TT_BG = """local tt = frame:addTable(6, { tabOrder = menu._tab, x = px,
                                   y = ty - Helper.scaleY(26), width = tw,
                                   backgroundID = "solid",
                                   backgroundColor = TOK.plate,
                                   highlightMode = "off" })"""
NEW_TT_BG = """local tt = frame:addTable(6, { tabOrder = menu._tab, x = px,
                                   y = ty - Helper.scaleY(26), width = tw,
                                   backgroundID = "solid",
                                   backgroundColor = TOK.plate,
                                   backgroundPadding = 0,        -- RU: no dark rim: the header plate is exactly its table
                                   highlightMode = "off" })"""

ORIG_CT_BG = """local ct = frame:addTable(12, { tabOrder = menu._tab, x = px, y = _choiceY, width = tw,
                                   backgroundID = "solid",
                                   backgroundColor = TOK.plate,
                                   highlightMode = "off" })"""
NEW_CT_BG = """local ct = frame:addTable(12, { tabOrder = menu._tab, x = px, y = _choiceY, width = tw,
                                   backgroundID = "solid",
                                   backgroundColor = TOK.plate,
                                   backgroundPadding = 0,        -- RU: no dark rim: the choices plate is exactly its table
                                   highlightMode = "off" })"""

ORIG_CHAN_ROW = """        local row = ht:addRow(false, {})"""

NEW_CHAN_ROW = """        local row = ht:addRow(false, o.rowBg and { bgColor = o.rowBg } or {})   -- RU: optional dark plate behind a message (expanded channel)"""

ORIG_COMM_DRAW = """            local okd, ed = pcall(A.ChanDraw, t, rv, { name = npcName, font = "Zekton Italic", gfs = font(8), fs = font(10), clean = ascii,
                col = { you = TOK.you, them = TOK.npc, dir = { r = 175, g = 175, b = 215, a = 100 }, muted = TOK.label,"""

NEW_COMM_DRAW = """            local okd, ed = pcall(A.ChanDraw, t, rv, { name = npcName, font = "Zekton Italic", gfs = font(8), fs = font(10), clean = ascii,
                rowBg = TOK.plate,   -- RU: a dark plate behind every message of the expanded channel
                col = { you = TOK.you, them = TOK.npc, dir = { r = 175, g = 175, b = 215, a = 100 }, muted = TOK.label,"""

ORIG_COMM_FALLBACK = """        local you = (h.role == "user")
        local r = t:addRow(false, {})"""

NEW_COMM_FALLBACK = """        local you = (h.role == "user")
        local r = t:addRow(false, { bgColor = TOK.plate })   -- RU: the same dark plate as the ChanDraw rows"""

ORIG_HUB_RESET = r"""        it.set = function(v) if br and br.TuneSet then return br.TuneSet(key, v) end; return false end
    else"""

NEW_HUB_RESET = r"""        it.set = function(v) if br and br.TuneSet then return br.TuneSet(key, v) end; return false end
        -- RU: the row's own default (aic_tune TuneDefault), for the DEFAULT button next to the edit box
        it.reset = function() if br and br.TuneSet and br.TuneDefault then return br.TuneSet(key, br.TuneDefault(key)) end; return false end
    else"""

ORIG_HUB_TEXT = r"""                elseif it.kind == "text" then
                    -- CLAUDE LOCAL-ADDR-1: type it, press Enter; a value the row does not take is said, and the old one kept
                    hub.textNote = hub.textNote or {}
                    cr[1]:createText(ascii(hub.textNote[it.id] or "Type it"), { color = TOK.accent, halign = "right", wordwrap = true })
                    local curv = tostring(it.get() or "")
                    cr[2]:setColSpan(2):createEditBox({ height = Helper.standardButtonHeight, defaultText = ascii(curv) })
                    cr[2].handlers.onEditBoxDeactivated = function(_, typed, _, confirmed)
                        if typed == nil or typed == curv then return end
                        local okS, took = pcall(it.set, typed)
                        hub.textNote[it.id] = (okS and took) and "Set" or "Not taken - kept the old one"
                        hub.refresh()
                    end"""

NEW_HUB_TEXT = r"""                elseif it.kind == "text" then
                    -- CLAUDE LOCAL-ADDR-1: type it, press Enter; a value the row does not take is said, and the old one kept
                    -- RU: the value is the box's real text (not only a placeholder), so focusing it no longer wipes the
                    -- setting; a DEFAULT button beside it puts the row's own default back (the language prompt, an address)
                    hub.textNote = hub.textNote or {}
                    cr[1]:createText(ascii(hub.textNote[it.id] or "Type it"), { color = TOK.accent, halign = "right", wordwrap = true })
                    local curv = tostring(it.get() or "")
                    local eb = cr[2]:setColSpan(2):createEditBox({ height = Helper.standardButtonHeight, defaultText = "Type it" })
                    if curv ~= "" then eb:setText(ascii(curv), {}) end
                    cr[2].handlers.onEditBoxDeactivated = function(_, typed, _, confirmed)
                        if typed == nil or typed == curv then return end
                        local okS, took = pcall(it.set, typed)
                        hub.textNote[it.id] = (okS and took) and "Set" or "Not taken - kept the old one"
                        hub.refresh()
                    end
                    cr[4]:createButton({ active = true }):setText("DEFAULT", { halign = "center" })
                    cr[4].handlers.onClick = function()
                        local okS, took = pcall(it.reset)
                        hub.textNote[it.id] = (okS and took) and "Set" or "Not taken - kept the old one"
                        hub.refresh()
                    end"""

ORIG_BOARD_TEXT = r"""        elseif it.kind == "text" then
            -- CLAUDE LOCAL-ADDR-1 (live 673: the address and model rows drew no box on this board - the classic page had the branch,
            -- this one did not): type it, press Enter; a value the row does not take is said, and the old one kept
            hub.textNote = hub.textNote or {}
            cr[1]:createText(asc(hub.textNote[it.id] or "Type it"), { color = C.cyan, fontsize = K.font(7), halign = "right", wordwrap = true })
            local okV, cv = pcall(function() return it.get and it.get() end)
            local curv = tostring((okV and cv) or "")
            cr[2]:setColSpan(3):createEditBox({ height = Helper.standardButtonHeight, defaultText = asc(curv) })
            cr[2].handlers.onEditBoxDeactivated = function(_, typed)
                if typed == nil or typed == curv then return end
                local okS, took = pcall(it.set, typed)
                hub.textNote[it.id] = (okS and took) and "Set" or "Not taken - kept the old one"
                hub.refresh()
            end"""

NEW_BOARD_TEXT = r"""        elseif it.kind == "text" then
            -- CLAUDE LOCAL-ADDR-1 (live 673: the address and model rows drew no box on this board - the classic page had the branch,
            -- this one did not): type it, press Enter; a value the row does not take is said, and the old one kept
            -- RU: the value is the box's real text (not only a placeholder), so focusing it no longer wipes the setting;
            -- a DEFAULT button beside it puts the row's own default back (the language prompt, an address)
            hub.textNote = hub.textNote or {}
            cr[1]:createText(asc(hub.textNote[it.id] or "Type it"), { color = C.cyan, fontsize = K.font(7), halign = "right", wordwrap = true })
            local okV, cv = pcall(function() return it.get and it.get() end)
            local curv = tostring((okV and cv) or "")
            local eb = cr[2]:setColSpan(2):createEditBox({ height = Helper.standardButtonHeight, defaultText = "Type it" })
            if curv ~= "" then eb:setText(asc(curv), {}) end
            cr[2].handlers.onEditBoxDeactivated = function(_, typed)
                if typed == nil or typed == curv then return end
                local okS, took = pcall(it.set, typed)
                hub.textNote[it.id] = (okS and took) and "Set" or "Not taken - kept the old one"
                hub.refresh()
            end
            cr[4]:createButton({ active = true, bgColor = C.btn, highlightColor = C.head }):setText("DEFAULT", { halign = "center", fontsize = K.font(7) })
            cr[4].handlers.onClick = act(function()
                local okS, took = pcall(it.reset)
                hub.textNote[it.id] = (okS and took) and "Set" or "Not taken - kept the old one"
            end)"""

ORIG_BOARD_SEARCH = r"""-- pure: the rows whose name, help, tab or group hold every word typed (any case), in list order, at most max (default 40)
function A.SetBoardSearch(items, q, gfn, max)
    local words = {}
    for w in s(q):lower():gmatch("%S+") do words[#words + 1] = w end
    if #words == 0 then return {} end
    local out, cap = {}, tonumber(max) or 40
    for _, it in ipairs(type(items) == "table" and items or {}) do
        if type(it) == "table" then
            local hay = (s(it.label) .. " " .. s(it.note) .. " " .. s(it.cat) .. " " .. s(groupOf(it, gfn))):lower()
            local all = true
            for _, w in ipairs(words) do if not hay:find(w, 1, true) then all = false break end end
            if all then out[#out + 1] = it; if #out >= cap then break end end
        end
    end
    return out
end"""

NEW_BOARD_SEARCH = r"""-- RU: string.lower may be locale-aware and is not safe for UTF-8 - fold ASCII and the Russian capitals by hand
local function ruLower(x)
    x = x:gsub("[A-Z]", function(c) return string.char(c:byte() + 32) end)
    x = x:gsub("\208([\144-\159])", function(c) return "\208" .. string.char(c:byte() + 32) end)   -- A-P
    x = x:gsub("\208([\160-\175])", function(c) return "\209" .. string.char(c:byte() - 32) end)   -- R-YA
    x = x:gsub("\208\129", "\209\145")   -- YO
    return x
end

-- pure: the rows whose name, help, tab or group hold every word typed (any case), in list order, at most max (default 40)
-- RU: a Russian word finds the row by the Russian text the screen shows (aic_ru.lua A.RuText), as well as by the English one
function A.SetBoardSearch(items, q, gfn, max)
    local words = {}
    for w in ruLower(s(q)):gmatch("%S+") do words[#words + 1] = w end
    if #words == 0 then return {} end
    local out, cap = {}, tonumber(max) or 40
    local tr = A.RuText or A.RuTranslate
    local function ru(x)
        if type(tr) ~= "function" then return x end
        local ok, r = pcall(tr, x)
        return (ok and type(r) == "string") and r or x
    end
    for _, it in ipairs(type(items) == "table" and items or {}) do
        if type(it) == "table" then
            local label, note, cat, grp = s(it.label), s(it.note), s(it.cat), s(groupOf(it, gfn))
            local hay = ruLower(label .. " " .. note .. " " .. cat .. " " .. grp .. " " ..
                               ru(label) .. " " .. ru(note) .. " " .. ru(cat) .. " " .. ru(grp))
            local all = true
            for _, w in ipairs(words) do if not hay:find(w, 1, true) then all = false break end end
            if all then out[#out + 1] = it; if #out >= cap then break end end
        end
    end
    return out
end"""

ORIG_UIX_GOV = r"""function AI_Influence.GovernorCommand(text)
    local t = tostring(text or "")
    local low = t:lower()
    if not low:find("governor", 1, true) then return nil end
    for _, k in ipairs({ "dismiss", "relieve", "revoke", "no longer governor", "step down", "stand down" }) do
        if low:find(k, 1, true) then return { kind = "dismiss" } end
    end
    local appoint = false
    for _, k in ipairs({ "appoint", "make you", "you are now", "you're now", "name you" }) do
        if low:find(k, 1, true) then appoint = true break end
    end
    if not appoint then return nil end
    local s = t:match("[Gg]overnor of%s+(.-)[%.;:!]") or t:match("[Gg]overnor of%s+(.+)$") or ""
    local sectors = {}
    for part in (s:gsub("%s+and%s+", ","):gsub(",%s*", ",") .. ","):gmatch("([^,]+),") do
        part = part:gsub("^%s+", ""):gsub("%s+$", ""):gsub("^the%s+", "")
        if part ~= "" and #sectors < math.max(1, math.min(3, tonumber(AI_Influence.GOV_SECTORS) or 2)) then sectors[#sectors + 1] = part end   -- SETTINGS: sectors per governor
    end
    return { kind = "appoint", sectors = sectors, text = t:sub(1, 600) }
end"""

NEW_UIX_GOV = r"""do
-- RU: the same appointment / dismissal read from Russian words ("назначаю тебя губернатором Бездны",
-- "увольняю с должности губернатора"). The model never appoints anyone - this deterministic reader is the
-- only path - so it has to hear Russian as well as English. A case form of a sector name ("Бездны") is
-- matched to the real sector name the game shows ("Бездна").
local function ruLowerGov(s)
    s = tostring(s or "")
    s = s:gsub("[A-Z]", function(c) return string.char(c:byte() + 32) end)
    s = s:gsub("\208([\144-\159])", function(c) return "\208" .. string.char(c:byte() + 32) end)   -- A-P
    s = s:gsub("\208([\160-\175])", function(c) return "\209" .. string.char(c:byte() - 32) end)   -- R-YA
    s = s:gsub("\208\129", "\209\145")   -- YO
    return s
end
local function ruGovSector(name)
    local low = ruLowerGov(name)
    if low == "" then return nil end
    local ok, res = pcall(function()
        if not (GetClusters and GetSectors and GetComponentData) then return nil end
        local best
        for _, cl in ipairs(GetClusters(true) or {}) do
            for _, secObj in ipairs(GetSectors(cl) or {}) do
                local nm = GetComponentData(secObj, "name")
                if nm and nm ~= "" then
                    local nlow = ruLowerGov(nm)
                    if low:find(nlow, 1, true) then return nm end
                    local stem = (AI_Influence.UClip and AI_Influence.UClip(nlow, 5)) or nlow
                    if #stem >= 8 and low:find(stem, 1, true) then best = best or nm end
                end
            end
        end
        return best
    end)
    return ok and res or nil
end
local function ruGovernorCommand(t)
    local low = ruLowerGov(t)
    if not low:find("убернатор", 1, true) then return nil end   -- "губернатор" / "Губернатор" and every case form
    for _, k in ipairs({ "увольня", "уволить", "снимаю", "снять с должности", "освобожда", "освободить",
                         "отстраня", "отстранить", "отзываю", "отозвать", "больше не губернатор", "не будешь губернатор",
                         "разжаловать", "лишаю должности", "сложи полномочия", "сдай полномочия" }) do
        if low:find(k, 1, true) then return { kind = "dismiss" } end
    end
    -- A question or a talk ABOUT governors is not an order: "Кого назначить губернатором?", "Может, назначить...?",
    -- "Я хочу назначить тебя губернатором", "Ты будешь губернатором?", "Обсудим, кто станет губернатором".
    if t:find("?", 1, true) then return nil end
    local words = " " .. low:gsub("[^A-Za-z\128-\255]+", " ") .. " "
    for _, k in ipairs({ "как насчет", "как насчёт", "что если", "а что если", "стоит ли", "может быть",
                         "назначить ли", "кого назначить", "кто будет", "кто станет", "хотелось бы", "хотел бы",
                         "хотела бы", "можно ли", "нужно ли", "надо ли", "пора назначить", "предлагаю назначить",
                         "давай назначим", "давайте назначим" }) do
        if low:find(k, 1, true) then return nil end
    end
    for _, k in ipairs({ "может", "возможно", "наверное", "пожалуй", "хочу", "хочется", "хочешь", "хотите",
                         "желаешь", "желаете", "хотел", "хотела", "хотелось", "стоит", "следует", "нужно", "надо",
                         "кого", "кто", "кому", "кем", "обсудим", "обсудить", "поговорим", "поговорить", "подумаем",
                         "подумать", "рассмотрим", "предлагаю", "предложить", "если", "станет", "стал", "стала",
                         "будет", "сможешь", "можете", "мог", "могла", "можно", "ли", "бы", "давай", "давайте",
                         "вопрос", "вопросы" }) do
        if words:find(" " .. k .. " ", 1, true) then return nil end
    end
    local appoint = false
    for _, k in ipairs({ "назначаю", "назначь", "назначил", "назначила", "назначу", "назначим",
                         "делаю тебя", "делаю вас", "объявляю тебя", "объявляю вас", "ставлю тебя", "ставлю вас",
                         "нарекаю тебя", "нарекаю вас", "будешь губернатор", "станешь губернатор",
                         "прими должность", "принимай должность", "прими назначение", "принимай назначение",
                         "примешь должность", "принять должность", "примешь назначение", "принять назначение",
                         "назначени", "на роль губернатора", "на должность губернатора" }) do
        if low:find(k, 1, true) then appoint = true break end
    end
    if not appoint then return nil end
    local p = low:find("убернатор", 1, true)
    local rest = t:sub(p + #"убернатор")
    rest = rest:gsub("^[^%s%p]*", ""):gsub("^%s+", "")
    rest = rest:match("^([^%.;:!]+)") or ""
    local sectors = {}
    for raw in (rest:gsub("%s+и%s+", ","):gsub(",%s*", ",") .. ","):gmatch("([^,]+),") do
        local part = raw:gsub("^%s+", ""):gsub("%s+$", "")
        if part ~= "" and #sectors < math.max(1, math.min(3, tonumber(AI_Influence.GOV_SECTORS) or 2)) then
            sectors[#sectors + 1] = ruGovSector(part) or part
        end
    end
    return { kind = "appoint", sectors = sectors, text = t:sub(1, 600) }
end
    AI_Influence._RuGovernorCommand = ruGovernorCommand
end

function AI_Influence.GovernorCommand(text)
    local t = tostring(text or "")
    local low = t:lower()
    if not low:find("governor", 1, true) then
        local okR, ru = pcall(AI_Influence._RuGovernorCommand, t)
        if okR and ru then return ru end
        return nil
    end
    for _, k in ipairs({ "dismiss", "relieve", "revoke", "no longer governor", "step down", "stand down" }) do
        if low:find(k, 1, true) then return { kind = "dismiss" } end
    end
    local appoint = false
    for _, k in ipairs({ "appoint", "make you", "you are now", "you're now", "name you" }) do
        if low:find(k, 1, true) then appoint = true break end
    end
    if not appoint then return nil end
    local s = t:match("[Gg]overnor of%s+(.-)[%.;:!]") or t:match("[Gg]overnor of%s+(.+)$") or ""
    local sectors = {}
    for part in (s:gsub("%s+and%s+", ","):gsub(",%s*", ",") .. ","):gmatch("([^,]+),") do
        part = part:gsub("^%s+", ""):gsub("%s+$", ""):gsub("^%sthe%s+", "")
        if part ~= "" and #sectors < math.max(1, math.min(3, tonumber(AI_Influence.GOV_SECTORS) or 2)) then sectors[#sectors + 1] = part end   -- SETTINGS: sectors per governor
    end
    return { kind = "appoint", sectors = sectors, text = t:sub(1, 600) }
end
"""


ORIG_UIX_GOV_PREV = r"""do
-- RU: the same appointment / dismissal read from Russian words ("назначаю тебя губернатором Бездны",
-- "увольняю с должности губернатора"). The model never appoints anyone - this deterministic reader is the
-- only path - so it has to hear Russian as well as English. A case form of a sector name ("Бездны") is
-- matched to the real sector name the game shows ("Бездна").
local function ruLowerGov(s)
    s = tostring(s or "")
    s = s:gsub("[A-Z]", function(c) return string.char(c:byte() + 32) end)
    s = s:gsub("\208([\144-\159])", function(c) return "\208" .. string.char(c:byte() + 32) end)   -- A-P
    s = s:gsub("\208([\160-\175])", function(c) return "\209" .. string.char(c:byte() - 32) end)   -- R-YA
    s = s:gsub("\208\129", "\209\145")   -- YO
    return s
end
-- first n characters of a UTF-8 string, never cut in half ("Бездна" -> "Безд"): a case form of a sector name
-- ("Бездны") shares the stem, so the real name the game shows is found
local function ruStem(s, n)
    local out, k = {}, 0
    for ch in tostring(s or ""):gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        k = k + 1
        if k > n then break end
        out[k] = ch
    end
    return table.concat(out)
end
local function ruGovSector(name)
    local low = ruLowerGov(name)
    if low == "" then return nil end
    local ok, res = pcall(function()
        if not (GetClusters and GetSectors and GetComponentData) then return nil end
        local best
        for _, cl in ipairs(GetClusters(true) or {}) do
            for _, secObj in ipairs(GetSectors(cl) or {}) do
                local nm = GetComponentData(secObj, "name")
                if nm and nm ~= "" then
                    local nlow = ruLowerGov(nm)
                    if low:find(nlow, 1, true) then return nm end
                    local stem = ruStem(nlow, 4)
                    if #stem >= 8 and low:find(stem, 1, true) then best = best or nm end
                end
            end
        end
        return best
    end)
    return ok and res or nil
end
local function ruGovernorCommand(t)
    local low = ruLowerGov(t)
    if not low:find("убернатор", 1, true) then return nil end   -- "губернатор" / "Губернатор" and every case form
    for _, k in ipairs({ "увольня", "уволить", "снимаю", "снять с должности", "освобожда", "освободить",
                         "отстраня", "отстранить", "отзываю", "отозвать", "больше не губернатор", "не будешь губернатор", "не губернатор", "не губернатором",
                         "разжаловать", "лишаю должности", "сложи полномочия", "сдай полномочия" }) do
        if low:find(k, 1, true) then return { kind = "dismiss" } end
    end
    -- A question or a talk ABOUT governors is not an order: "Кого назначить губернатором?", "Может, назначить...?",
    -- "Я хочу назначить тебя губернатором", "Ты будешь губернатором?", "Обсудим, кто станет губернатором".
    if t:find("?", 1, true) then return nil end
    local words = " " .. low:gsub("[^A-Za-z\128-\255]+", " ") .. " "
    for _, k in ipairs({ "как насчет", "как насчёт", "что если", "а что если", "стоит ли", "может быть",
                         "назначить ли", "кого назначить", "кто будет", "кто станет", "хотелось бы", "хотел бы",
                         "хотела бы", "можно ли", "нужно ли", "надо ли", "пора назначить", "предлагаю назначить",
                         "давай назначим", "давайте назначим" }) do
        if low:find(k, 1, true) then return nil end
    end
    for _, k in ipairs({ "может", "возможно", "наверное", "пожалуй", "хочу", "хочется", "хочешь", "хотите",
                         "желаешь", "желаете", "хотел", "хотела", "хотелось", "стоит", "следует", "нужно", "надо",
                         "кого", "кто", "кому", "кем", "обсудим", "обсудить", "поговорим", "поговорить", "подумаем",
                         "подумать", "рассмотрим", "предлагаю", "предложить", "если", "станет", "стал", "стала",
                         "будет", "сможешь", "можете", "мог", "могла", "можно", "ли", "бы", "давай", "давайте",
                         "вопрос", "вопросы" }) do
        if words:find(" " .. k .. " ", 1, true) then return nil end
    end
    local appoint = false
    for _, k in ipairs({ "назначаю", "назначь", "назначил", "назначила", "назначу", "назначим",
                         "делаю тебя", "делаю вас", "объявляю тебя", "объявляю вас", "ставлю тебя", "ставлю вас",
                         "нарекаю тебя", "нарекаю вас", "будешь губернатор", "станешь губернатор",
                         "прими должность", "принимай должность", "прими назначение", "принимай назначение",
                         "примешь должность", "принять должность", "примешь назначение", "принять назначение",
                         "назначени", "на роль губернатора", "на должность губернатора",
                         "теперь губернатор", "теперь ты губернатор", "ты губернатор", "вы губернатор",
                         "назначен", "назначена", "назначены", "назначено", "назначьте" }) do
        if low:find(k, 1, true) then appoint = true break end
    end
    if not appoint then return nil end
    local p = low:find("убернатор", 1, true)
    local rest = t:sub(p + #"убернатор")
    rest = rest:gsub("^[^%s%p]*", ""):gsub("^%s+", "")
    rest = rest:match("^([^%.;:!]+)") or ""
    local sectors = {}
    for raw in (rest:gsub("%s+и%s+", ","):gsub(",%s*", ",") .. ","):gmatch("([^,]+),") do
        local part = raw:gsub("^%s+", ""):gsub("%s+$", "")
        if part ~= "" and #sectors < math.max(1, math.min(3, tonumber(AI_Influence.GOV_SECTORS) or 2)) then
            sectors[#sectors + 1] = ruGovSector(part) or part
        end
    end
    return { kind = "appoint", sectors = sectors, text = t:sub(1, 600) }
end
    AI_Influence._RuGovernorCommand = ruGovernorCommand
end

function AI_Influence.GovernorCommand(text)
    local t = tostring(text or "")
    local low = t:lower()
    if not low:find("governor", 1, true) then
        local okR, ru = pcall(AI_Influence._RuGovernorCommand, t)
        if okR and ru then return ru end
        return nil
    end
    for _, k in ipairs({ "dismiss", "relieve", "revoke", "no longer governor", "step down", "stand down" }) do
        if low:find(k, 1, true) then return { kind = "dismiss" } end
    end
    local appoint = false
    for _, k in ipairs({ "appoint", "make you", "you are now", "you're now", "name you" }) do
        if low:find(k, 1, true) then appoint = true break end
    end
    if not appoint then return nil end
    local s = t:match("[Gg]overnor of%s+(.-)[%.;:!]") or t:match("[Gg]overnor of%s+(.+)$") or ""
    local sectors = {}
    for part in (s:gsub("%s+and%s+", ","):gsub(",%s*", ",") .. ","):gmatch("([^,]+),") do
        part = part:gsub("^%s+", ""):gsub("%s+$", ""):gsub("^%sthe%s+", "")
        if part ~= "" and #sectors < math.max(1, math.min(3, tonumber(AI_Influence.GOV_SECTORS) or 2)) then sectors[#sectors + 1] = part end   -- SETTINGS: sectors per governor
    end
    return { kind = "appoint", sectors = sectors, text = t:sub(1, 600) }
end
"""

ORIG_UIX_DIAG_IO = r"""-- RU: a small file log for the Russian patches (the game's debug.log is not always written).
-- The X4 sandbox exposes no C library through ffi (only the game's own exports), so the log goes
-- through the game's own io library (lua51_64.dll, as aic_journal.lua does) into the save folder.
-- Every failure is swallowed: the log is a diagnostic, never a feature.
local ruDiagLib, ruDiagTried = nil, false
local function ruDiagIo()
    if ruDiagTried then return ruDiagLib end
    ruDiagTried = true
    if type(io) == "table" and type(io.open) == "function" then ruDiagLib = io; return io end
    if type(package) == "table" and type(package.loadlib) == "function" then
        for _, pn in ipairs({ "lua51_64.dll", ".\\lua51_64.dll" }) do
            local okL, f = pcall(package.loadlib, pn, "luaopen_io")
            if okL and type(f) == "function" then
                local okO, lib = pcall(f)
                if okO and type(lib) == "table" and type(lib.open) == "function" then ruDiagLib = lib; return lib end
            end
        end
    end
    return nil
end
local function ruDiagPath()
    local okP, f = pcall(function() return ffi.string(ffi.C.GetSaveFolderPath()) end)
    if okP and f and f ~= "" then return (tostring(f):gsub("[/\\]+$", "")) .. "/aic_ru_diag.txt" end
    return "aic_ru_diag.txt"
end
local function ruDiag(msg)
    pcall(function()
        local lib = ruDiagIo()
        if not lib then return end
        local fh = lib.open(ruDiagPath(), "ab")
        if not fh then return end
        fh:write(tostring(msg) .. string.char(10))
        fh:close()
    end)
end
pcall(ffi.cdef, "const char* GetSaveFolderPath(void);")   -- a game export (aic_journal.lua declares the same)
AI_Influence.RuDiag = ruDiag
ruDiag("LOAD aic_uix.lua loaded rev=" .. tostring(LOAD_REVISION))
"""

ORIG_UIX_DIAG_OLD = r"""-- RU: a small file log for the Russian patches (the game's debug.log is not always written). Writes
-- aic_ru_diag.txt next to the game executable; every failure is swallowed.
ffi.cdef [[
    void* fopen(const char* name, const char* mode);
    int fwrite(const void* data, int size, int count, void* stream);
    int fclose(void* stream);
]]
local function ruDiag(msg)
    pcall(function()
        local f = ffi.C.fopen("aic_ru_diag.txt", "a")
        if f ~= nil then
            local str = tostring(msg) .. string.char(10)
            ffi.C.fwrite(str, 1, #str, f)
            ffi.C.fclose(f)
        end
    end)
end
AI_Influence.RuDiag = ruDiag
"""

ORIG_UIX_DIAG = r"""ffi.cdef [[
    void AddPlayerLogEntry(const char* category, const char* title, const char* text);
    int64_t GetCurrentUTCDataTime(void);
]]
"""

NEW_UIX_DIAG_BODY = r"""-- RU: a small file log for the Russian patches (the game's debug.log is not always written).
-- The X4 sandbox exposes no C library through ffi (only the game's own exports), so the log goes
-- through the game's own io library (lua51_64.dll, as aic_journal.lua does) into the save folder.
-- Wrapped in a do-block: LuaJIT allows only 200 top-level locals in a chunk and this file is at the limit.
-- Every failure is swallowed: the log is a diagnostic, never a feature.
do
    local lib, tried = nil, false
    local function ruDiagIo()
        if tried then return lib end
        tried = true
        if type(io) == "table" and type(io.open) == "function" then lib = io; return io end
        if type(package) == "table" and type(package.loadlib) == "function" then
            for _, pn in ipairs({ "lua51_64.dll", ".\\lua51_64.dll" }) do
                local okL, f = pcall(package.loadlib, pn, "luaopen_io")
                if okL and type(f) == "function" then
                    local okO, l = pcall(f)
                    if okO and type(l) == "table" and type(l.open) == "function" then lib = l; return l end
                end
            end
        end
        return nil
    end
    local function ruDiagPath()
        local okP, f = pcall(function() return ffi.string(ffi.C.GetSaveFolderPath()) end)
        if okP and f and f ~= "" then return (tostring(f):gsub("[/\\]+$", "")) .. "/aic_ru_diag.txt" end
        return "aic_ru_diag.txt"
    end
    pcall(ffi.cdef, "const char* GetSaveFolderPath(void);")   -- a game export (aic_journal.lua declares the same)
    AI_Influence.RuDiag = function(msg)
        pcall(function()
            local l = ruDiagIo()
            if not l then return end
            local fh = l.open(ruDiagPath(), "ab")
            if not fh then return end
            fh:write(tostring(msg) .. string.char(10))
            fh:close()
        end)
    end
end
AI_Influence.RuDiag("LOAD aic_uix.lua loaded rev=" .. tostring(LOAD_REVISION))
"""
NEW_UIX_DIAG = ORIG_UIX_DIAG + NEW_UIX_DIAG_BODY

ORIG_UIX_OPEN = r"""        local initial = context["initial"] or context["$initial"]
        termMenu._pendingInitial = (initial ~= nil and initial ~= "") and initial or nil
        termMenu._openRequested = true"""

ORIG_UIX_OPEN_RUDIAG = r"""        local initial = context["initial"] or context["$initial"]
        termMenu._pendingInitial = (initial ~= nil and initial ~= "") and initial or nil
        -- RU: the compact chat has just been opened. Opening it over the expanded channel (design 1c) makes
        -- the engine close that channel and the native conversation return to its first section; MD raises
        -- AIChat.close at once and the chat vanished the moment it appeared (the wheel was left on "Back",
        -- Escape stopped working). The AIChat.close handler spares a chat this fresh for a few seconds.
        termMenu._ruOpenedAt = (GetCurTime and GetCurTime()) or 0
        ruDiag("open: requested (expandedActive=" .. tostring((rawget(_G, "AIC_Comm_Menu") or {}).active) .. ")")
        termMenu._openRequested = true"""

OLD_UIX_OPEN = r"""        local initial = context["initial"] or context["$initial"]
        termMenu._pendingInitial = (initial ~= nil and initial ~= "") and initial or nil
        -- RU: the compact chat has just been opened. Opening it over the expanded channel (design 1c) makes
        -- the engine close that channel and the native conversation return to its first section; MD raises
        -- AIChat.close at once and the chat vanished the moment it appeared (the wheel was left on "Back",
        -- Escape stopped working). The AIChat.close handler spares a chat this fresh for a few seconds.
        termMenu._ruOpenedAt = (GetCurTime and GetCurTime()) or 0
        AI_Influence.RuDiag("open: requested (expandedActive=" .. tostring((rawget(_G, "AIC_Comm_Menu") or {}).active) .. ")")
        termMenu._openRequested = true"""

NEW_UIX_OPEN = r"""        local initial = context["initial"] or context["$initial"]
        termMenu._pendingInitial = (initial ~= nil and initial ~= "") and initial or nil
        -- RU: the compact chat has just been opened. Opening it over the expanded channel (design 1c) makes
        -- the engine close that channel and the native conversation return to its first section; MD raises
        -- AIChat.close at once and the chat vanished the moment it appeared (the wheel was left on "Back",
        -- Escape stopped working). The AIChat.close handler spares a chat this fresh for a few seconds.
        termMenu._ruOpenedAt = (GetCurTime and GetCurTime()) or 0
        AI_Influence._ruForceClose = nil
        AI_Influence.RuDiag("open: requested (expandedActive=" .. tostring((rawget(_G, "AIC_Comm_Menu") or {}).active) .. ")")
        termMenu._openRequested = true"""

ORIG_UIX_OPEN_V1 = r"""        local initial = context["initial"] or context["$initial"]
        termMenu._pendingInitial = (initial ~= nil and initial ~= "") and initial or nil
        -- RU: "Speak to AI" picked while the expanded channel (design 1c) is still open: close that channel
        -- QUIETLY first (a hand-off, no ReturnFromMenu). Otherwise the engine closes it through
        -- comm.onCloseElement -> closeMenuAndReturn -> the native conversation returns to its first section
        -- -> MD raises AIChat.close -> the compact chat just opened is closed at once, the wheel is left on
        -- "Back" and Escape stops working.
        local cmC = rawget(_G, "AIC_Comm_Menu")
        if cmC and cmC.active and cmC.handOff then pcall(cmC.handOff) end
        termMenu._openRequested = true"""

ORIG_UIX_OPEN_V2 = r"""        local initial = context["initial"] or context["$initial"]
        termMenu._pendingInitial = (initial ~= nil and initial ~= "") and initial or nil
        -- RU: "Speak to AI" picked while the expanded channel (design 1c) is still open: close that channel
        -- QUIETLY (a hand-off, no ReturnFromMenu) and ask MD to reopen the chat on the NEXT frame, the same
        -- way the hub/sheet hand-off does (AI_Influence.LeaveConvSurface). Opening the compact chat in this
        -- very call fails: the engine is still closing the expanded menu, so the compact one never shows.
        -- (Closing it through closeMenuAndReturn returned the native conversation to its first section, MD
        -- raised AIChat.close and the compact chat was closed at once, the wheel left on "Back".)
        local cmC = rawget(_G, "AIC_Comm_Menu")
        if cmC and cmC.active and cmC.handOff then
            pcall(cmC.handOff)
            termMenu._ruPendingOpen = (GetCurTime and GetCurTime()) or 0
            termMenu._ruSavedInitial = termMenu._pendingInitial
            local ev = rawget(_G, "AddUITriggeredEvent")
            if ev then pcall(ev, "ai_influence", "reopen_chat", {}) end
            return
        end
        termMenu._ruPendingOpen = nil
        if termMenu._ruSavedInitial and termMenu._pendingInitial == nil then termMenu._pendingInitial = termMenu._ruSavedInitial end
        termMenu._ruSavedInitial = nil
        termMenu._openRequested = true"""

ORIG_UIX_CLOSE = r"""    RegisterEvent("AIChat.close", function()
        local m = rawget(_G, "X4_Terminal_Menu")
        local _ih = false; if AI_Influence.InspectConvEnded then"""

ORIG_UIX_CLOSE_RUDIAG = r"""    RegisterEvent("AIChat.close", function()
        local m = rawget(_G, "X4_Terminal_Menu")
        -- RU: a chat that has only just been opened is NOT closed by a stale conversation return. The
        -- expanded channel closing over "Speak to AI" makes the native conversation return to its first
        -- section (or cancel) and MD raises AIChat.close in the same breath: the compact chat vanished
        -- at once, the wheel stayed on "Back" and Escape stopped working. Let the fresh chat stand.
        if m and m.active and m._ruOpenedAt then
            local _ruT = (GetCurTime and GetCurTime()) or 0
            if _ruT - m._ruOpenedAt < 3 then
                ruDiag("close ignored: chat opened " .. string.format("%.2f", _ruT - m._ruOpenedAt) .. " s ago")
                AI_Influence._convTop = nil
                return
            end
        end
        ruDiag("close: normal (openedAgo=" .. tostring(m and m._ruOpenedAt and ((GetCurTime and GetCurTime()) or 0) - m._ruOpenedAt or -1) .. ")")
        local _ih = false; if AI_Influence.InspectConvEnded then"""

OLD_UIX_CLOSE = r"""    RegisterEvent("AIChat.close", function()
        local m = rawget(_G, "X4_Terminal_Menu")
        -- RU: a chat that has only just been opened is NOT closed by a stale conversation return. The
        -- expanded channel closing over "Speak to AI" makes the native conversation return to its first
        -- section (or cancel) and MD raises AIChat.close in the same breath: the compact chat vanished
        -- at once, the wheel stayed on "Back" and Escape stopped working. Let the fresh chat stand.
        if m and m.active and m._ruOpenedAt then
            local _ruT = (GetCurTime and GetCurTime()) or 0
            if _ruT - m._ruOpenedAt < 3 then
                AI_Influence.RuDiag("close ignored: chat opened " .. string.format("%.2f", _ruT - m._ruOpenedAt) .. " s ago")
                AI_Influence._convTop = nil
                return
            end
        end
        AI_Influence.RuDiag("close: normal (openedAgo=" .. tostring(m and m._ruOpenedAt and ((GetCurTime and GetCurTime()) or 0) - m._ruOpenedAt or -1) .. ")")
        local _ih = false; if AI_Influence.InspectConvEnded then"""

NEW_UIX_CLOSE = r"""    RegisterEvent("AIChat.close", function()
        local m = rawget(_G, "X4_Terminal_Menu")
        -- RU: a chat that has only just been opened is NOT closed by a stale conversation return. The
        -- expanded channel closing over "Speak to AI" makes the native conversation return to its first
        -- section (or cancel) and MD raises AIChat.close in the same breath: the compact chat vanished
        -- at once, the wheel stayed on "Back" and Escape stopped working. Let the fresh chat stand.
        if m and m.active and m._ruOpenedAt then
            local _ruT = (GetCurTime and GetCurTime()) or 0
            -- RU: the player's own Back/END ends the chat at any age (_ruForceClose, set by EndConversationFromBack)
            if not AI_Influence._ruForceClose and _ruT - m._ruOpenedAt < 3 then
                AI_Influence.RuDiag("close ignored: chat opened " .. string.format("%.2f", _ruT - m._ruOpenedAt) .. " s ago")
                AI_Influence._convTop = nil
                return
            end
        end
        AI_Influence._ruForceClose = nil
        AI_Influence.RuDiag("close: normal (openedAgo=" .. tostring(m and m._ruOpenedAt and ((GetCurTime and GetCurTime()) or 0) - m._ruOpenedAt or -1) .. ")")
        local _ih = false; if AI_Influence.InspectConvEnded then"""

UIX_CLOSE_OLD_LINE = '        if m and m.active and m.closeMenu and not _ih then pcall(m.closeMenu) end' + chr(10)

UIX_CLOSE_NEW = """        -- RU: Back in the native action wheel raises AIChat.close after the conversation has already stepped back;
        -- closeMenu() (closeMenuAndReturn / closeMenuAndCancel) could leave the ENGINE menu on screen when the
        -- overlay frame was already detached, so the chat never closed. Close the overlay(s) quietly in the
        -- engine - no return, no auto menu, no sound.
        if not _ih then
            local ruInspect = (m and m.active and AI_Influence.InspectClose and AI_Influence.InspectClose(m, "esc"))
            if not ruInspect then
                local function ruQuietClose(mn)
                    if not (mn and mn.active) then return end
                    if AI_Influence.P2SttCancel then pcall(AI_Influence.P2SttCancel) end
                    local H = rawget(_G, "Helper")
                    if H and H.closeMenu then pcall(H.closeMenu, mn, nil, false, false) end
                    if mn.cleanup then pcall(mn.cleanup) end
                end
                ruQuietClose(m)
                ruQuietClose(rawget(_G, "AIC_Comm_Menu"))
            end
        end
"""

MD_RETURN_ANCHOR = """        <!-- #228d: Back to the top level = the player LEFT the speak flow; close the overlay. This
             deliberately does NOT fire on conversation start - raising close there ran the Lua
             close path while the NATIVE conversation menu was opening (Ken's stuck wheel). -->
"""

MD_SPEAK_ANCHOR = """        <add_player_choice_sub section="AIInf_Speak" text="'Speak to AI'" selectable="not $aicOutOfRange" tooltip="if $aicOutOfRange then 'Out of range: ' + event.object.sector.knownname + '. Go there' + (if $aicRangeMode == 2 then ', place a satellite there,' else '') + ' or order one of your pilots to carry a message.' else ''"/>"""

MD_SPEAK_NEW = """        <!-- RU: "Speak to AI" takes a FREE slot. Without a position the choice landed on top_left -
             the vanilla Hire (fee) button - and covered it. A hired NPC has top_left free; the station
             manager (the station's trade NPC) has top_left taken by the vanilla "Show me the Live Stream",
             so he takes bottom_left (slot 3) - empty in vanilla for a hired NPC that is not casual; any
             other (not hired) NPC takes left (slot 2), which the station NPC menu leaves empty.
             RU: a channel that opens the chat at once (Hail, a second hail) shows no Speak to AI - the
             chat is already open and the button only re-opened it behind a Back. Hail shows Goodbye. -->
        <set_value name="$aicWillOpen" exact="false"/>
        <do_if value="not $aicOutOfRange">
          <do_if value="event.param == 'aic_speak'">
            <set_value name="$aicWillOpen" exact="true"/>
          </do_if>
          <do_elseif value="event.param == 'default' and @md.ai_influence_conversation.State.$hailActor == event.object and player.age - @md.ai_influence_conversation.State.$hailAt lt 2s">
            <set_value name="$aicWillOpen" exact="true"/>
          </do_elseif>
        </do_if>
        <do_if value="$aicWillOpen">
          <do_if value="event.param == 'aic_speak'">
            <add_player_choice_return text="{1002,2}" position="bottom_right"/>
          </do_if>
        </do_if>
        <do_else>
          <do_if value="event.object.isplayerowned">
            <do_if value="event.object.station != null and event.object == event.object.station.tradenpc">
              <!-- RU: the station manager (the station's trade NPC) already has top_left taken by the vanilla
                   "Show me the Live Stream" choice (md/conversations.xml), so Speak to AI takes slot 3 (bottom_left),
                   which vanilla leaves empty for a hired NPC that is not casual. -->
              <add_player_choice_sub section="AIInf_Speak" text="'Speak to AI'" position="bottom_left" selectable="not $aicOutOfRange" tooltip="if $aicOutOfRange then 'Out of range: ' + event.object.sector.knownname + '. Go there' + (if $aicRangeMode == 2 then ', place a satellite there,' else '') + ' or order one of your pilots to carry a message.' else ''"/>
            </do_if>
            <do_else>
              <add_player_choice_sub section="AIInf_Speak" text="'Speak to AI'" position="top_left" selectable="not $aicOutOfRange" tooltip="if $aicOutOfRange then 'Out of range: ' + event.object.sector.knownname + '. Go there' + (if $aicRangeMode == 2 then ', place a satellite there,' else '') + ' or order one of your pilots to carry a message.' else ''"/>
            </do_else>
          </do_if>
          <do_else>
            <add_player_choice_sub section="AIInf_Speak" text="'Speak to AI'" position="left" selectable="not $aicOutOfRange" tooltip="if $aicOutOfRange then 'Out of range: ' + event.object.sector.knownname + '. Go there' + (if $aicRangeMode == 2 then ', place a satellite there,' else '') + ' or order one of your pilots to carry a message.' else ''"/>
          </do_else>
        </do_else>"""

MD_RETURN_INS = """        <!-- RU: Back in the action wheel returns to the top section - cancel the native conversation so Back
             ends the whole dialogue with the NPC instead of stepping the wheel one action back. -->
        <do_if value="md.ai_influence_conversation.State.$devNoConv != 1 and md.ai_influence_conversation.State.$current_npc? and md.ai_influence_conversation.State.$current_npc.exists">
          <cancel_conversation actor="md.ai_influence_conversation.State.$current_npc" force="true"/>
        </do_if>
"""

NEW_UIX_CLOSE2 = r"""    RegisterEvent("AIChat.close", function()
        local m = rawget(_G, "X4_Terminal_Menu")
        -- RU: a chat that has only just been opened is NOT closed by a stale conversation return. The
        -- expanded channel closing over "Speak to AI" makes the native conversation return to its first
        -- section (or cancel) and MD raises AIChat.close in the same breath: the compact chat vanished
        -- at once, the wheel stayed on "Back" and Escape stopped working. Let the fresh chat stand.
        if m and m.active and m._ruOpenedAt then
            local _ruT = (GetCurTime and GetCurTime()) or 0
            local _ruDt = _ruT - m._ruOpenedAt
            -- RU: the player's own Back/END ends the chat at any age (_ruForceClose, set by
            -- EndConversationFromBack). Only the expanded-channel hand-off is ignored (it returns in 0.05 s,
            -- measured in the diag log); a chat opened with no expanded channel is spared a split second.
            if not AI_Influence._ruForceClose and ((m._ruExpandedAtOpen and _ruDt < 1) or _ruDt < 0.15) then
                AI_Influence.RuDiag("close ignored: chat opened " .. string.format("%.2f", _ruDt) .. " s ago")
                AI_Influence._convTop = nil
                return
            end
        end
        AI_Influence._ruForceClose = nil
        AI_Influence.RuDiag("close: normal (openedAgo=" .. tostring(m and m._ruOpenedAt and ((GetCurTime and GetCurTime()) or 0) - m._ruOpenedAt or -1) .. ")")
        local _ih = false; if AI_Influence.InspectConvEnded then"""

NEW_UIX_OPEN2 = r"""        local initial = context["initial"] or context["$initial"]
        termMenu._pendingInitial = (initial ~= nil and initial ~= "") and initial or nil
        -- RU: the compact chat has just been opened. Opening it over the expanded channel (design 1c) makes
        -- the engine close that channel and the native conversation return to its first section; MD raises
        -- AIChat.close at once and the chat vanished the moment it appeared (the wheel was left on "Back",
        -- Escape stopped working). The AIChat.close handler spares a chat this fresh for a few seconds.
        termMenu._ruOpenedAt = (GetCurTime and GetCurTime()) or 0
        AI_Influence._ruForceClose = nil
        -- RU: was the expanded channel still open when the chat was asked to open? Only that hand-off makes
        -- the engine return to the top section without the player pressing Back (see AIChat.close and MD
        -- On_returned_top). The return is stamped in MD so On_returned_top does not cancel the conversation.
        termMenu._ruExpandedAtOpen = (rawget(_G, "AIC_Comm_Menu") or {}).active and true or false
        if termMenu._ruExpandedAtOpen then
            local ruEv = rawget(_G, "AddUITriggeredEvent")
            if ruEv then pcall(ruEv, "ai_influence", "chat_open_exp", {}) end
        end
        AI_Influence.RuDiag("open: requested (expandedActive=" .. tostring(termMenu._ruExpandedAtOpen) .. ")")
        termMenu._openRequested = true"""

MD_RETURN_INS2 = """        <!-- RU: Back in the action wheel returns to the top section - cancel the native conversation so Back
             ends the whole dialogue with the NPC. EXCEPT a return right after the chat was asked to open over
             the expanded channel: that is the engine closing the channel, NOT the player's Back - keep it. -->
        <do_if value="not (@md.ai_influence_conversation.State.$ruChatOpenExpAt and player.age - @md.ai_influence_conversation.State.$ruChatOpenExpAt lt 1s)">
          <do_if value="md.ai_influence_conversation.State.$devNoConv != 1 and md.ai_influence_conversation.State.$current_npc? and md.ai_influence_conversation.State.$current_npc.exists">
            <cancel_conversation actor="md.ai_influence_conversation.State.$current_npc" force="true"/>
          </do_if>
        </do_if>
"""

MD_CUE_EXP = """    <!-- RU: the compact chat was asked to open over the expanded channel (design 1c): the engine closes that
         channel and the native conversation returns to its first section at once - that return is not the
         player's Back, so On_returned_top keeps the conversation (and the chat) for a second. -->
    <cue name="RU_chat_open_exp" instantiate="true" namespace="this">
      <conditions>
        <check_any>
          <event_ui_triggered screen="'ai_influence'" control="'chat_open_exp'"/>
          <event_object_signalled object="player.entity" param="'aic_rt'" param2="'chat_open_exp'"/>
        </check_any>
      </conditions>
      <actions>
        <set_value name="md.ai_influence_conversation.State.$ruChatOpenExpAt" exact="player.age"/>
      </actions>
    </cue>
"""


ORIG_UIX_FALLBACK = r"""            if H and H.closeMenu then pcall(H.closeMenu, m, "close", false, false) end
            if OpenMenu then pcall(OpenMenu, m.name, nil, nil, true) end
        end
    end
"""



ORIG_RCOMM_LOG = r"""local function log(msg)
    if DebugError then DebugError("[AICHAT][RCOMM] " .. tostring(msg)) end
end"""

NEW_RCOMM_LOG = r"""local function log(msg)
    if DebugError then DebugError("[AICHAT][RCOMM] " .. tostring(msg)) end
    -- RU: the same line goes to the Russian diagnostic file (aic_ru_diag.txt), see AI_Influence.RuDiag
    if AI_Influence and AI_Influence.RuDiag then pcall(AI_Influence.RuDiag, "RCOMM " .. tostring(msg)) end
end"""

RCOMM_TR = r"""-- RU: the interact menu is vanilla's own menu, so the widget hooks of aic_ru.lua never see the lines we insert
-- into it - translate them here through the same dictionary (aic_ru_dict.lua, loaded after this file).
local function tr(s)
    local f = AI_Influence and AI_Influence.RuTranslate
    if type(f) == "function" then
        local ok, r = pcall(f, s)
        if ok and type(r) == "string" and r ~= "" then return r end
    end
    return s
end

"""

RCOMM_COMM_ANCHOR = r"""                menu.insertInteractionContent("main", { type = "comm", text = "Comm-link (AiLive)", script = function() return remoteComm(menu) end,
                    mouseOverText = "Open a channel to whoever is in command aboard - then choose Speak to AI" })"""

RCOMM_COMM_NEW = r"""                menu.insertInteractionContent("main", { type = "comm", text = tr("Comm-link (AiLive)"), script = function() return remoteComm(menu) end,
                    mouseOverText = tr("Open a channel to whoever is in command aboard - then choose Speak to AI") })"""

RCOMM_TALK_ANCHOR = r"""                menu.insertInteractionContent("main", { type = "aic_talk", text = name and ("Hail " .. name) or "Hail whoever is in command",
                    script = function() return talk(menu, actor, name) end,
                    mouseOverText = "Open a channel" .. (name and (" to " .. name) or "") })"""

RCOMM_TALK_NEW = r"""                menu.insertInteractionContent("main", { type = "aic_talk", text = name and (tr("Hail: ") .. name) or tr("Hail whoever is in command"),
                    script = function() return talk(menu, actor, name) end,
                    mouseOverText = name and (tr("Open a channel to ") .. name) or tr("Open a channel") })"""

RCOMM_TRACKER_ANCHOR = r"""                menu.insertInteractionContent("main", { type = "aic_tracker", text = "Battle Tracker (AiLive)",
                    script = function() return openTracker(menu) end,
                    mouseOverText = "Your chain of command, its orders and the enemy picture as you know it" })"""

RCOMM_TRACKER_NEW = r"""                menu.insertInteractionContent("main", { type = "aic_tracker", text = tr("Battle Tracker (AiLive)"),
                    script = function() return openTracker(menu) end,
                    mouseOverText = tr("Your chain of command, its orders and the enemy picture as you know it") })"""

RCOMM_TR_ANCHOR = NEW_RCOMM_LOG

ORIG_COMM_BACK = r"""function comm.onCloseElement()
    if comm._handoff then comm._handoff = nil; comm.handOff(); return end
    if AI_Influence.InspectClose and AI_Influence.InspectClose(comm, "esc") then return end   -- #896 C1 a backstop (M3 keeps a stop out of this channel; the officer's chat only)
    comm.close(AI_Influence._convTop == true)
end
"""

OLD_COMM_BACK = r"""function comm.onCloseElement()
    if comm._handoff then comm._handoff = nil; comm.handOff(); return end
    if AI_Influence.InspectClose and AI_Influence.InspectClose(comm, "esc") then return end   -- #896 C1 a backstop (M3 keeps a stop out of this channel; the officer's chat only)
    -- RU: Back in the expanded channel ends the conversation with the NPC, the same way END does.
    -- Returning to the native wheel here mixed the wheel and the chat up (a compact chat picked from
    -- that wheel kept the wheel on screen and vanished a few seconds later).
    local ev = rawget(_G, "AddUITriggeredEvent")
    if ev then pcall(ev, "ai_influence", "conv_end", {}) end
    comm.close(true)
end
"""

NEW_COMM_BACK = r"""function comm.onCloseElement(dueToClose)
    if comm._handoff then comm._handoff = nil; comm.handOff(); return end
    if AI_Influence.InspectClose and AI_Influence.InspectClose(comm, "esc") then return end   -- #896 C1 a backstop (M3 keeps a stop out of this channel; the officer's chat only)
    -- RU: Back/Escape in the expanded channel ends the conversation with the NPC, the same way END does:
    -- MD cancels the native conversation and this menu closes in the engine with no return and no auto
    -- menu. Returning to the wheel here (closeMenuAndReturn) stepped the conversation one action back and
    -- left the chat and the wheel mixed up.
    if dueToClose == "back" or dueToClose == "close" or dueToClose == nil then
        if AI_Influence.EndConversationFromBack then
            AI_Influence.EndConversationFromBack(comm)
        else
            local ev = rawget(_G, "AddUITriggeredEvent")
            if ev then pcall(ev, "ai_influence", "conv_end", {}) end
            local H = rawget(_G, "Helper")
            if H and H.closeMenu then pcall(H.closeMenu, comm, nil, false, false) end
        end
        comm.cleanup()
        return
    end
    -- the engine closed us because another menu opened over us: close quietly, keep the conversation
    comm.handOff()
end
"""

ORIG_MENU_BACK = r"""function menu.onCloseElement()
    local p2 = rawget(_G, "AI_Influence")
    if p2 and p2.P2SttCancel then pcall(p2.P2SttCancel) end
    if menu._handoff then
        menu._handoff = nil
        log("onCloseElement: hand-off to another surface - conversation kept")
        -- #508f the engine asked us to close and we never did, so it kept this menu "open": the next "Speak
        -- to AI" logged "OpenMenu returned OK" and drew nothing (found in game after chat -> FLEET -> CLOSE).
        -- Close it in the ENGINE with no close reason: per vanilla helper.lua that runs no CancelConversation
        -- and no sound, so the conversation underneath is kept, which is what a hand-off means.
        refreshHelper()
        if Helper and Helper.closeMenu then pcall(Helper.closeMenu, menu, nil, false, false) end
        menu.frame = nil
        menu.active = false
        menu.typing = false
        return
    end
    menu.closeMenu()
end
"""

OLD_MENU_BACK = r"""function menu.onCloseElement()
    local p2 = rawget(_G, "AI_Influence")
    if p2 and p2.P2SttCancel then pcall(p2.P2SttCancel) end
    if menu._handoff then
        menu._handoff = nil
        log("onCloseElement: hand-off to another surface - conversation kept")
        -- #508f the engine asked us to close and we never did, so it kept this menu "open": the next "Speak
        -- to AI" logged "OpenMenu returned OK" and drew nothing (found in game after chat -> FLEET -> CLOSE).
        -- Close it in the ENGINE with no close reason: per vanilla helper.lua that runs no CancelConversation
        -- and no sound, so the conversation underneath is kept, which is what a hand-off means.
        refreshHelper()
        if Helper and Helper.closeMenu then pcall(Helper.closeMenu, menu, nil, false, false) end
        menu.frame = nil
        menu.active = false
        menu.typing = false
        return
    end
    -- RU: Back in the compact chat closes only this window and returns to the action wheel (a chat opened
    -- below the conversation's top level). END still ends the whole conversation with the NPC.
    refreshHelper()
    if AI_Influence.InspectClose and AI_Influence.InspectClose(menu, "esc") then return end
    if menu.active and menu.frame and Helper then
        AI_Influence.CloseConvMenu(menu)
    end
    menu.cleanup()
end
"""

NEW_MENU_BACK = r"""-- RU: Back/Escape ends the WHOLE conversation with the NPC (the player's rule: Back cancels the dialogue
-- and closes the chat). closeMenuAndReturn only stepped the conversation one action back - the wheel came
-- back under a half-closed chat and everything after that misbehaved. So: ask MD to cancel the native
-- conversation, close this menu in the engine with NO return and NO auto menu, and let the close pass the
-- fresh-chat guard in the AIChat.close handler (it spares a chat opened less than 3 s ago).
function AI_Influence.EndConversationFromBack(m)
    AI_Influence._ruForceClose = true
    local ev = rawget(_G, "AddUITriggeredEvent")
    if ev then pcall(ev, "ai_influence", "conv_end", {}) end
    local H = rawget(_G, "Helper")
    -- RU: hand CancelConversation to the engine as the DEFERRED result of closeMenu (the same thing
    -- vanilla closeMenuAndCancel does, but with allowAutoMenu = false so the action wheel does not come
    -- back under the closed chat). The old immediate CancelConversation() ran before the menu was gone
    -- and the standard action menu stayed open after Back.
    local cm = rawget(_G, "closeMenu")
    local cc = rawget(_G, "CancelConversation")
    if cm and cc then
        pcall(cm, m, cc, false)
    elseif H and H.closeMenu then
        pcall(H.closeMenu, m, nil, false, false)
    end
    if not (cm and cc) then
        local uc = rawget(_G, "UnsuspendConversation")
        if uc then pcall(uc) end
        if cc then pcall(cc) end
    end
    if AI_Influence.RuDiag then pcall(AI_Influence.RuDiag, "back: conversation ended (menu=" .. tostring(m and m.name) .. ")") end
end

function menu.onCloseElement(dueToClose)
    local p2 = rawget(_G, "AI_Influence")
    if p2 and p2.P2SttCancel then pcall(p2.P2SttCancel) end
    if menu._handoff then
        menu._handoff = nil
        log("onCloseElement: hand-off to another surface - conversation kept")
        -- #508f the engine asked us to close and we never did, so it kept this menu "open": the next "Speak
        -- to AI" logged "OpenMenu returned OK" and drew nothing (found in game after chat -> FLEET -> CLOSE).
        -- Close it in the ENGINE with no close reason: per vanilla helper.lua that runs no CancelConversation
        -- and no sound, so the conversation underneath is kept, which is what a hand-off means.
        refreshHelper()
        if Helper and Helper.closeMenu then pcall(Helper.closeMenu, menu, nil, false, false) end
        menu.frame = nil
        menu.active = false
        menu.typing = false
        return
    end
    -- RU: Back/Escape in the compact chat ends the whole conversation with the NPC (like END).
    if dueToClose == "back" or dueToClose == "close" or dueToClose == nil then
        if AI_Influence.EndConversationFromBack then AI_Influence.EndConversationFromBack(menu) end
        menu.cleanup()
        return
    end
    menu.closeMenu()
end
"""


ORIG_MARKET_WORDS = r"""local WORDS = { " buy ", " buying ", " buys ", " purchase ", " sell ", " selling ", " sells ", " sale ", " price ", " prices ", " priced ",
    " cost ", " costs ", " cheap ", " cheapest ", " market ", " markets ", " goods ", " wares ", " ware ", " cargo ", " trade ", " trading ",
    " stock ", " offer ", " offers ", " profit ", " demand " }"""

NEW_MARKET_WORDS = ORIG_MARKET_WORDS + r"""
-- RU: the same test for Russian trade words (MarketAsks lowercases the text and pads it with spaces)
for _, w in ipairs({ " куп", " покуп", " прода", " цен", " стоим", " дешев", " дёшев", " рын", " товар", " груз", " торг",
    " запас", " предлож", " прибыл", " спрос", " ассортимент", " скол" }) do WORDS[#WORDS + 1] = w end"""



ORIG_UIX_ORDERS = "    -- take / place <ID> under your command | into your squadron" + chr(10)

NEW_UIX_ORDERS = '\n    -- RU: Russian orders. The words the player types in Russian (the same recovery as the English lines below).\n    do\n        local function ruLow(s)\n            s = tostring(s or "")\n            s = s:gsub("[A-Z]", function(c) return string.char(c:byte() + 32) end)\n            s = s:gsub("\\208([\\144-\\159])", function(c) return "\\208" .. string.char(c:byte() + 32) end)\n            s = s:gsub("\\208([\\160-\\175])", function(c) return "\\209" .. string.char(c:byte() - 32) end)\n            s = s:gsub("\\208\\129", "\\209\\145")\n            return s\n        end\n        local ru = ruLow(text)\n        local function ruHas(...)\n            for _, w in ipairs({ ... }) do if ru:find(w, 1, true) then return true end end\n            return false\n        end\n        -- take <ID> under your command / into your squadron\n        if ruHas("под своё команд", "под свое команд", "под твоё команд", "под твое команд", "под твоим команд",\n                 "в свою эскадриль", "в свою эскадр", "в свой флот", "в твою эскадриль")\n            and ruHas("возьм", "бер", "прими", "принять", "включ") then\n            for id in string.gmatch(text, "%f[%w](%u%u%u%-%d%d%d)%f[%W]") do\n                if not have["form_up|" .. id] then out[#out + 1] = { verb = "form_up", ship = id, count = 1 } end\n            end\n        end\n        -- formation: клин / линия / колонна / круг / крест\n        if ruHas("формаци", "строй", "перестро", "клин", "в линию", "колонн", "кильватер", "в круг", "круго", "крест") and not have["formation|"] then\n            local shape\n            if ruHas("клин", "клином", "углом", "клинья") then shape = "v"\n            elseif ruHas("лини", "в линию") then shape = "line"\n            elseif ruHas("колонн", "кильватер") then shape = "column"\n            elseif ruHas("в круг", "круго", "по кругу") then shape = "circle"\n            elseif ruHas("крест", "крестом") then shape = "cross" end\n            if shape then out[#out + 1] = { verb = "formation", shape = shape } end\n        end\n        -- you are relieved / stand down from the mission\n        if ruHas("снять с команд", "снимаю тебя с", "снимаю с должност", "снять с должност", "освобождаю от должност",\n                 "освободить от команд", "отстраняю тебя", "отстраняю от команд", "больше не командуешь")\n            and not have["relieve|"] then\n            out[#out + 1] = { verb = "relieve" }\n        end\n        -- hold position (never on a question)\n        if not text:find("?", 1, true) and not have["hold|"]\n            and ruHas("держи позиц", "держите позиц", "стой на месте", "оставайся на месте", "оставайся здесь",\n                      "оставайтесь здесь", "не двигайся", "не двигайтесь", "жди здесь", "стой здесь") then\n            out[#out + 1] = { verb = "hold" }\n        end\n    end\n' + ORIG_UIX_ORDERS

DATA = {
    "schema": 1,
    "name": "AiLive Russian localization (RU)",
    "version": "1.0",
    "files": [
        {"id": "ru_dict", "src": "files/aic_ru_dict.lua",
         "dst": "ui/addons/ai_influence_chat/aic_ru_dict.lua",
         "description": "Russian interface dictionary (generated)"},
        {"id": "ru_hook", "src": "files/aic_ru.lua",
         "dst": "ui/addons/ai_influence_chat/aic_ru.lua",
         "description": "Widget hook that shows the dictionary text"},
        {"id": "langprompt", "src": "files/aic_langprompt.lua",
         "dst": "ui/addons/ai_influence_chat/aic_langprompt.lua",
         "description": "Language prompt for the neural network (SETTINGS > OTHER > PROMPTS)"},
        {"id": "ru_words", "src": "files/aic_ru_words.lua",
         "dst": "ui/addons/ai_influence_chat/aic_ru_words.lua",
         "description": "Russian words for the deterministic text readers (market, attempts, orders, governor)"},
    ],
    "patches": [
        {
            "id": "ui_xml_langprompt",
            "file": "ui.xml",
            "kind": "insert_before",
            "anchor": '    <file name="ui/addons/ai_influence_chat/aic_tune.lua" />',
            "content": '    <!-- RU localization: the language prompt is a setting of its own (SETTINGS > OTHER > PROMPTS) -->\n'
                       '    <file name="ui/addons/ai_influence_chat/aic_langprompt.lua" />\n',
            "marker": "aic_langprompt.lua",
            "required": True,
            "description": "ui.xml: load the language prompt module before aic_tune.lua",
        },
        {
            "id": "ui_xml_ru",
            "file": "ui.xml",
            "kind": "insert_before",
            "anchor": "  </environment>",
            "content": '    <!-- RU localization: dictionary first, then the widget hook that shows its Russian text -->\n'
                       '    <file name="ui/addons/ai_influence_chat/aic_ru_dict.lua" />\n'
                       '    <file name="ui/addons/ai_influence_chat/aic_ru.lua" />\n',
            "marker": "aic_ru_dict.lua",
            "required": True,
            "description": "ui.xml: load the dictionary, then the widget hook",
        },
        {
            "id": "ui_xml_ru_words",
            "file": "ui.xml",
            "kind": "insert_before",
            "anchor": "  </environment>",
            "content": '    <!-- RU localization: Russian words for the deterministic text readers (loaded last) -->\n'
                       '    <file name="ui/addons/ai_influence_chat/aic_ru_words.lua" />\n',
            "marker": "aic_ru_words.lua",
            "required": False,
            "description": "ui.xml: load the Russian readers after every mod module",
        },
        {
            "id": "hub_other_tab",
            "file": "ui/addons/ai_influence_chat/aic_hub.lua",
            "kind": "regex_replace",
            "pattern": r'(OTHER\s*=\s*\{[^\n}]*?)(\s*\})([^\n]*)',
            "repl": r'\1, "PROMPTS"\2\3   -- + RU PROMPTS',
            "require_contains": '"LAWS"',
            "skip_if_contains": '"PROMPTS"',
            "marker": "PROMPTS",
            "required": True,
            "description": "aic_hub.lua: add the PROMPTS tab to SETTINGS > OTHER",
        },
        {
            "id": "hub_langprompt_setting",
            "file": "ui/addons/ai_influence_chat/aic_hub.lua",
            "kind": "insert_before",
            "anchor": '    { "o_backend", "OTHER", "CONNECTION", "choice", "Conversation service",',
            "content": '    -- RU localization: the prompt that asks the neural network to answer in Russian (aic_langprompt.lua)\n'
                       '    { "o_langPrompt", "OTHER", "PROMPTS", "text", "Neural network language prompt",\n'
                       '      "This instruction is added to the system message of every request to the neural network and asks it to write its answers"\n'
                       '      .. " in Russian. JSON keys, ids, enum values and command words stay exactly as the prompt gives them. Clear the line and"\n'
                       '      .. " press Enter to turn it off. Type it and press Enter." },\n',
            "marker": "o_langPrompt",
            "required": True,
            "description": "aic_hub.lua: register the language prompt setting on the PROMPTS tab",
        },
        {
            "id": "tune_langprompt",
            "file": "ui/addons/ai_influence_chat/aic_tune.lua",
            "kind": "insert_after",
            "anchor": '      put = function(v) return A.LocalSetModel(v) end, reads = { "aic_local.lua", "model = A.LOCAL.model" } },   -- CLAUDE LOCAL-ADDR-1',
            "content": '\n    -- RU localization: the language instruction added to the system message of every request (aic_langprompt.lua)\n'
                       '    { key = "o_langPrompt", kind = "text", path = "LANG_PROMPT.text", need = "LangPromptSet",\n'
                       '      clean = function(v) return A.LangPromptClean and A.LangPromptClean(v) end,\n'
                       '      put = function(v) return A.LangPromptSet(v) end, reads = { "aic_langprompt.lua", "A.LANG_PROMPT.text" } },',
            "marker": "o_langPrompt",
            "required": True,
            "description": "aic_tune.lua: make the language prompt a saved setting",
        },
        {
            "id": "uix_langprompt",
            "file": "ui/addons/ai_influence_chat/aic_uix.lua",
            "kind": "insert_before",
            "anchor": '    -- CLAUDE AGENT-WAYS LOCAL-1 (Codex please review): a server on this PC gets the strict turn order its template demands (aic_local.lua)',
            "content": '    -- RU localization: the language prompt (SETTINGS > OTHER > PROMPTS) rides the system message of every request\n'
                       '    if AI_Influence.LangPromptApply then body.messages = AI_Influence.LangPromptApply(body.messages) end\n',
            "marker": "LangPromptApply",
            "required": True,
            "description": "aic_uix.lua: attach the language prompt to every request",
        },
        {
            "id": "settings_search_ru",
            "file": "ui/addons/ai_influence_chat/aic_settings_board.lua",
            "kind": "replace",
            "anchor": ORIG_BOARD_SEARCH,
            "content": NEW_BOARD_SEARCH,
            "marker": "RU: a Russian word finds the row by the Russian text the screen shows",
            "required": False,
            "description": "aic_settings_board.lua: settings search also matches Russian words",
        },
        {
            "id": "hub_text_reset",
            "file": "ui/addons/ai_influence_chat/aic_hub.lua",
            "kind": "replace",
            "anchor": ORIG_HUB_RESET,
            "content": NEW_HUB_RESET,
            "marker": "it.reset = function() if br and br.TuneSet and br.TuneDefault",
            "required": False,
            "description": "aic_hub.lua: a text setting knows its own default",
        },
        {
            "id": "hub_text_button",
            "file": "ui/addons/ai_influence_chat/aic_hub.lua",
            "kind": "replace",
            "anchor": ORIG_HUB_TEXT,
            "content": NEW_HUB_TEXT,
            "marker": "a DEFAULT button beside it puts the row's own default back",
            "required": False,
            "description": "aic_hub.lua: text setting shows its value and a DEFAULT button (classic settings)",
        },
        {
            "id": "board_text_button",
            "file": "ui/addons/ai_influence_chat/aic_settings_boardui.lua",
            "kind": "replace",
            "anchor": ORIG_BOARD_TEXT,
            "content": NEW_BOARD_TEXT,
            "marker": "a DEFAULT button beside it puts the row's own default back",
            "required": False,
            "description": "aic_settings_boardui.lua: text setting shows its value and a DEFAULT button (settings board)",
        },
        {
            "id": "uix_gov_ru",
            "file": "ui/addons/ai_influence_chat/aic_uix.lua",
            "kind": "replace",
            "anchor": ORIG_UIX_GOV + "\n\n",
            "content": NEW_UIX_GOV + "\n",
            "marker": "A question or a talk ABOUT governors is not an order",
            "required": False,
            "description": "aic_uix.lua: the governor appointment/dismissal reader also hears Russian words",
        },
        {
            "id": "uix_gov_ru_update",
            "file": "ui/addons/ai_influence_chat/aic_uix.lua",
            "kind": "replace",
            "anchor": ORIG_UIX_GOV_PREV,
            "content": NEW_UIX_GOV,
            "marker": "AI_Influence.UClip(nlow, 5)",
            "required": False,
            "description": "aic_uix.lua: updates an earlier Russian governor reader (before the question/discussion guard)",
        },
        {
            "id": "market_ru_words",
            "file": "ui/addons/ai_influence_chat/aic_market.lua",
            "kind": "replace",
            "anchor": ORIG_MARKET_WORDS,
            "content": NEW_MARKET_WORDS,
            "marker": "Russian trade words",
            "required": False,
            "description": "aic_market.lua: a Russian question about prices or goods is read as a market question",
        },
        {
            "id": "uix_ru_orders",
            "file": "ui/addons/ai_influence_chat/aic_uix.lua",
            "kind": "replace",
            "anchor": ORIG_UIX_ORDERS,
            "content": NEW_UIX_ORDERS,
            "marker": "RU: Russian orders.",
            "required": False,
            "description": "aic_uix.lua: Russian fleet orders (form up, formation, relieve, hold position) are read from the player's words",
        },
        {
            "id": "uix_ru_diag",
            "file": "ui/addons/ai_influence_chat/aic_uix.lua",
            "kind": "replace",
            "anchor": ORIG_UIX_DIAG,
            "content": NEW_UIX_DIAG,
            "marker": "a small file log for the Russian patches",
            "required": False,
            "description": "aic_uix.lua: ruDiag - a small file log (aic_ru_diag.txt) for the Russian patches",
        },
        {
            "id": "uix_ru_diag_update",
            "file": "ui/addons/ai_influence_chat/aic_uix.lua",
            "kind": "replace",
            "anchor": ORIG_UIX_DIAG_OLD,
            "content": NEW_UIX_DIAG_BODY,
            "marker": "through the game's own io library",
            "required": False,
            "description": "aic_uix.lua: updates the diagnostic log (it used ffi fopen, which the X4 sandbox does not expose; now io via lua51_64.dll, in the save folder)",
        },
        {
            "id": "uix_ru_diag_do",
            "file": "ui/addons/ai_influence_chat/aic_uix.lua",
            "kind": "replace",
            "anchor": ORIG_UIX_DIAG_IO,
            "content": NEW_UIX_DIAG_BODY,
            "marker": "Wrapped in a do-block",
            "required": False,
            "description": "aic_uix.lua: wraps the diagnostic log in a do-block (LuaJIT allows only 200 top-level locals; aic_uix.lua is at the limit)",
        },
        {
            "id": "rcomm_diag",
            "file": "ui/addons/ai_influence_chat/aic_remotecomm.lua",
            "kind": "replace",
            "anchor": ORIG_RCOMM_LOG,
            "content": NEW_RCOMM_LOG,
            "marker": "the same line goes to the Russian diagnostic file",
            "required": False,
            "description": "aic_remotecomm.lua: remote comm-link log also goes to aic_ru_diag.txt (why the map offers no Hail)",
        },
        {
            "id": "rcomm_tr",
            "file": "ui/addons/ai_influence_chat/aic_remotecomm.lua",
            "kind": "insert_before",
            "anchor": RCOMM_TR_ANCHOR,
            "content": RCOMM_TR,
            "marker": "local function tr(s)",
            "required": False,
            "description": "aic_remotecomm.lua: tr() translates the lines the mod inserts into the vanilla interact menu (widget hooks never see them)",
        },
        {
            "id": "rcomm_comm_ru",
            "file": "ui/addons/ai_influence_chat/aic_remotecomm.lua",
            "kind": "replace",
            "anchor": RCOMM_COMM_ANCHOR,
            "content": RCOMM_COMM_NEW,
            "marker": 'tr("Comm-link (AiLive)")',
            "required": False,
            "description": "aic_remotecomm.lua: the Comm-link (AiLive) entry and its tooltip are translated",
        },
        {
            "id": "rcomm_talk_ru",
            "file": "ui/addons/ai_influence_chat/aic_remotecomm.lua",
            "kind": "replace",
            "anchor": RCOMM_TALK_ANCHOR,
            "content": RCOMM_TALK_NEW,
            "marker": 'tr("Hail: ")',
            "required": False,
            "description": "aic_remotecomm.lua: the Hail <name> entry and its tooltip are translated",
        },
        {
            "id": "rcomm_tracker_ru",
            "file": "ui/addons/ai_influence_chat/aic_remotecomm.lua",
            "kind": "replace",
            "anchor": RCOMM_TRACKER_ANCHOR,
            "content": RCOMM_TRACKER_NEW,
            "marker": 'tr("Battle Tracker (AiLive)")',
            "required": False,
            "description": "aic_remotecomm.lua: the Battle Tracker entry and its tooltip are translated",
        },
        {
            "id": "uix_close_grace",
            "file": "ui/addons/ai_influence_chat/aic_uix.lua",
            "kind": "replace",
            "anchor": ORIG_UIX_CLOSE,
            "content": NEW_UIX_CLOSE,
            "marker": "a chat that has only just been opened is NOT closed by a stale conversation return",
            "required": False,
            "description": "aic_uix.lua: a just-opened chat is not closed by the stale conversation return that the expanded channel raises",
        },
        {
            "id": "uix_close_grace_diag",
            "file": "ui/addons/ai_influence_chat/aic_uix.lua",
            "kind": "replace",
            "anchor": ORIG_UIX_CLOSE_RUDIAG,
            "content": NEW_UIX_CLOSE,
            "marker": "AI_Influence.RuDiag(\"close ignored",
            "required": False,
            "description": "aic_uix.lua: the close grace calls AI_Influence.RuDiag (ruDiag is local to its do-block; the global call crashed the AIChat.close handler)",
        },
        {
            "id": "uix_open_mark",
            "file": "ui/addons/ai_influence_chat/aic_uix.lua",
            "kind": "replace",
            "anchor": ORIG_UIX_OPEN,
            "content": NEW_UIX_OPEN,
            "marker": "AIChat.close handler spares a chat this fresh",
            "required": False,
            "description": "aic_uix.lua: marks the moment the compact chat opens (the close grace reads it)",
        },
        {
            "id": "uix_open_mark_diag",
            "file": "ui/addons/ai_influence_chat/aic_uix.lua",
            "kind": "replace",
            "anchor": ORIG_UIX_OPEN_RUDIAG,
            "content": NEW_UIX_OPEN,
            "marker": "AI_Influence.RuDiag(\"open: requested",
            "required": False,
            "description": "aic_uix.lua: the open mark calls AI_Influence.RuDiag (ruDiag is local to its do-block; the global call crashed the AIChat.open handler)",
        },
        {
            "id": "uix_open_mark_from_v2",
            "file": "ui/addons/ai_influence_chat/aic_uix.lua",
            "kind": "replace",
            "anchor": ORIG_UIX_OPEN_V2,
            "content": NEW_UIX_OPEN,
            "marker": "AIChat.close handler spares a chat this fresh",
            "required": False,
            "description": "aic_uix.lua: replaces the hand-off reopen with the open mark (earlier Russian copy)",
        },
        {
            "id": "uix_open_mark_from_v1",
            "file": "ui/addons/ai_influence_chat/aic_uix.lua",
            "kind": "replace",
            "anchor": ORIG_UIX_OPEN_V1,
            "content": NEW_UIX_OPEN,
            "marker": "AIChat.close handler spares a chat this fresh",
            "required": False,
            "description": "aic_uix.lua: replaces the first hand-off with the open mark (older Russian copy)",
        },
        {
            "id": "chan_row_bg",
            "file": "ui/addons/ai_influence_chat/aic_chan.lua",
            "kind": "replace",
            "anchor": ORIG_CHAN_ROW,
            "content": NEW_CHAN_ROW,
            "marker": "RU: optional dark plate behind a message (expanded channel)",
            "required": False,
            "group": "chat-fix",
            "description": "aic_chan.lua: ChanDraw can paint a dark plate behind a message row",
        },
        {
            "id": "comm_draw_bg",
            "file": "ui/addons/ai_influence_chat/aic_comm.lua",
            "kind": "replace",
            "anchor": ORIG_COMM_DRAW,
            "content": NEW_COMM_DRAW,
            "marker": "RU: a dark plate behind every message of the expanded channel",
            "required": False,
            "group": "chat-fix",
            "description": "aic_comm.lua: the expanded channel passes the dark plate to ChanDraw",
        },
        {
            "id": "comm_fallback_bg",
            "file": "ui/addons/ai_influence_chat/aic_comm.lua",
            "kind": "replace",
            "anchor": ORIG_COMM_FALLBACK,
            "content": NEW_COMM_FALLBACK,
            "marker": "RU: the same dark plate as the ChanDraw rows",
            "required": False,
            "group": "chat-fix",
            "description": "aic_comm.lua: the fallback transcript rows get the same dark plate",
        },
        {
            "id": "menu_chat_ht_bgpad",
            "file": "ui/addons/ai_influence_chat/aic_menu.lua",
            "kind": "replace",
            "anchor": ORIG_HT_BG,
            "content": NEW_HT_BG,
            "marker": "no dark rim: the transcript plate is exactly its table",
            "required": False,
            "group": "chat-fix",
            "description": "aic_menu.lua: transcript table has no dark rim around its rows",
        },
        {
            "id": "menu_chat_tt_bgpad",
            "file": "ui/addons/ai_influence_chat/aic_menu.lua",
            "kind": "replace",
            "anchor": ORIG_TT_BG,
            "content": NEW_TT_BG,
            "marker": "no dark rim: the header plate is exactly its table",
            "required": False,
            "group": "chat-fix",
            "description": "aic_menu.lua: header table has no dark rim around its row",
        },
        {
            "id": "menu_chat_ct_bgpad",
            "file": "ui/addons/ai_influence_chat/aic_menu.lua",
            "kind": "replace",
            "anchor": ORIG_CT_BG,
            "content": NEW_CT_BG,
            "marker": "no dark rim: the choices plate is exactly its table",
            "required": False,
            "group": "chat-fix",
            "description": "aic_menu.lua: choice block table has no dark rim over the transcript",
        },
        {
            "id": "menu_chat_fix",
            "file": "ui/addons/ai_influence_chat/aic_menu.lua",
            "kind": "replace",
            "anchor": ORIG_BLOCK,
            "content": NEW_BLOCK,
            "marker": "local _contentH",
            "required": False,
            "group": "chat-fix",
            "description": "aic_menu.lua: chat window height from the built table (no gap, no black bars)",
        },
        {
            "id": "comm_back_ends",
            "file": "ui/addons/ai_influence_chat/aic_comm.lua",
            "kind": "replace",
            "anchor": ORIG_COMM_BACK,
            "content": NEW_COMM_BACK,
            "marker": "Back/Escape in the expanded channel ends the conversation with the NPC",
            "required": False,
            "description": "aic_comm.lua: Back in the expanded channel ends the conversation with the NPC (like END) instead of returning to the native wheel",
        },
        {
            "id": "menu_back_ends",
            "file": "ui/addons/ai_influence_chat/aic_menu.lua",
            "kind": "replace",
            "anchor": ORIG_MENU_BACK,
            "content": NEW_MENU_BACK,
            "marker": "Back/Escape ends the WHOLE conversation with the NPC",
            "required": False,
            "description": "aic_menu.lua: Back/Escape in the compact chat ends the whole conversation with the NPC (no return to the wheel, no auto menu)",
        },
        {
            "id": "menu_back_ends_v2",
            "file": "ui/addons/ai_influence_chat/aic_menu.lua",
            "kind": "replace",
            "anchor": OLD_MENU_BACK,
            "content": NEW_MENU_BACK,
            "marker": "Back/Escape ends the WHOLE conversation with the NPC",
            "required": False,
            "description": "aic_menu.lua: updates an earlier Russian copy (the old 'back returns to the wheel' patch) to the Back-ends-conversation fix",
        },
        {
            "id": "comm_back_ends_v2",
            "file": "ui/addons/ai_influence_chat/aic_comm.lua",
            "kind": "replace",
            "anchor": OLD_COMM_BACK,
            "content": NEW_COMM_BACK,
            "marker": "Back/Escape in the expanded channel ends the conversation with the NPC",
            "required": False,
            "description": "aic_comm.lua: updates an earlier Russian copy to the Back-ends-conversation fix (no ReturnFromMenu, no auto menu)",
        },
        {
            "id": "uix_close_force",
            "file": "ui/addons/ai_influence_chat/aic_uix.lua",
            "kind": "replace",
            "anchor": OLD_UIX_CLOSE,
            "content": NEW_UIX_CLOSE,
            "marker": "the player's own Back/END ends the chat at any age",
            "required": False,
            "description": "aic_uix.lua: the close grace lets the player's own Back/END through at any age (_ruForceClose)",
        },
        {
            "id": "uix_open_force_reset",
            "file": "ui/addons/ai_influence_chat/aic_uix.lua",
            "kind": "replace",
            "anchor": OLD_UIX_OPEN,
            "content": NEW_UIX_OPEN,
            "marker": "termMenu._ruOpenedAt = (GetCurTime and GetCurTime()) or 0\n        AI_Influence._ruForceClose = nil",
            "required": False,
            "description": "aic_uix.lua: clears the force-close flag when the compact chat opens",
        },
        {
            "id": "uix_close_quiet",
            "file": "ui/addons/ai_influence_chat/aic_uix.lua",
            "kind": "replace",
            "anchor": UIX_CLOSE_OLD_LINE,
            "content": UIX_CLOSE_NEW,
            "marker": "ruQuietClose",
            "required": False,
            "description": "aic_uix.lua: AIChat.close closes the overlay(s) quietly in the engine (Back in the native action wheel really closes the chat)",
        },
        {
            "id": "md_back_cancels",
            "file": "md/ai_influence_conversation.xml",
            "kind": "insert_after",
            "anchor": MD_RETURN_ANCHOR,
            "content": MD_RETURN_INS,
            "marker": "RU: Back in the action wheel returns to the top section",
            "required": False,
            "description": "md: Back in the native action wheel cancels the conversation (ends the whole dialogue with the NPC)",
        },
        {
            "id": "uix_close_grace_exp",
            "file": "ui/addons/ai_influence_chat/aic_uix.lua",
            "kind": "replace",
            "anchor": NEW_UIX_CLOSE,
            "content": NEW_UIX_CLOSE2,
            "marker": "m._ruExpandedAtOpen and _ruDt < 1",
            "required": False,
            "description": "aic_uix.lua: the close grace no longer swallows a real Back - only the expanded-channel hand-off return is ignored",
        },
        {
            "id": "uix_open_exp_flag",
            "file": "ui/addons/ai_influence_chat/aic_uix.lua",
            "kind": "replace",
            "anchor": NEW_UIX_OPEN,
            "content": NEW_UIX_OPEN2,
            "marker": "termMenu._ruExpandedAtOpen",
            "required": False,
            "description": "aic_uix.lua: remember whether the expanded channel was open at the chat open and tell MD",
        },
        {
            "id": "md_back_cancels_v2",
            "file": "md/ai_influence_conversation.xml",
            "kind": "replace",
            "anchor": MD_RETURN_INS,
            "content": MD_RETURN_INS2,
            "marker": "EXCEPT a return right after the chat was asked to open over",
            "required": False,
            "description": "md: the expanded-channel hand-off return keeps the conversation; a real Back still cancels it",
        },
        {
            "id": "md_chat_open_exp_stamp",
            "file": "md/ai_influence_conversation.xml",
            "kind": "insert_before",
            "anchor": '    <cue name="On_returned_top" instantiate="true" namespace="this">',
            "content": MD_CUE_EXP,
            "marker": "RU_chat_open_exp",
            "required": False,
            "description": "md: stamp the moment the chat was asked to open over the expanded channel",
        },
        {
            "id": "md_speak_free_slot",
            "file": "md/ai_influence_conversation.xml",
            "kind": "replace",
            "anchor": MD_SPEAK_ANCHOR,
            "content": MD_SPEAK_NEW,
            "marker": "the station manager (the station's trade NPC) already has top_left taken",
            "required": False,
            "description": "md: the Speak to AI choice takes a free slot (left for a station NPC, top_left for a hired one) instead of covering Hire (fee)",
        },
        {
            "id": "world_mod_guide",
            "file": "ui/addons/ai_influence_chat/aic_world_boardui.lua",
            "kind": "insert_after",
            "anchor": '        gg[1].handlers.onClick = act(function() hub.tab = "GUIDE" end)\n    end',
            "content": '\n    if hub.extraTabs and hub.extraTabs.GUIDE then   -- RU: the handbook of the mod itself, under the buttons above\n        local mg = nt:addRow(true, { bgColor = C.clear })\n        mg[1]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel }):setText("MOD GUIDE", { halign = "center", fontsize = K.font(7) })\n        mg[1].handlers.onClick = act(function() if A._guideUI then A._guideUI.view = "GUIDE" end; hub.tab = "GUIDE" end)\n    end',
            "marker": "MOD GUIDE",
            "required": False,
            "description": "aic_world_boardui.lua: the MOD GUIDE button under the GETTING STARTED button (opens the GUIDE tab on THE GUIDE view)",
        },
    ],
}

ORIG_UIX_PLAN = r"""function AI_Influence.PlanFromOrderText(text)
    text = tostring(text or "")
    local low = string.lower(text)
    -- Batch221 F1: players write "Phase one" as well as "Phase 1". Read whole tokens,
    -- preserving original offsets/body; never rewrite the player's prose or invent another phase.
    local numbers = { one = 1, two = 2, three = 3, four = 4, five = 5, six = 6, seven = 7, eight = 8, nine = 9 }
    local function phaseNumber(token)
        return token:match("^%d+$") and tonumber(token) or numbers[token:lower()]
    end
    local starts = {}
    local pos = 1
    while true do
        local a, b, token = string.find(low, "%f[%a]phase%f[%A]%s*(%w+)%f[%W]", pos)
        if not a then break end
        local num = phaseNumber(token)
        if num then starts[#starts + 1] = { a = a, b = b, n = num } end
        pos = b + 1
    end
    -- the same number can be mentioned again ("move to Phase 2 when..."): keep the first mention of each
    local seen, ph = {}, {}
    for _, st in ipairs(starts) do
        if not seen[st.n] then seen[st.n] = true; ph[#ph + 1] = st end
    end
    if #ph < 2 then return nil end
    -- a phase runs to the NEXT DISTINCT phase (re-mentions like "Phase 1 ends when..." stay inside it)
    local function stopAt(from, nextPhase)
        local e = nextPhase or (#text + 1)
        for _, key in ipairs({ "branch", "4%s*service", "service support", "5%s*command", "command and signal" }) do
            local k = string.find(low, key, from)
            if k and k < e then e = k end
        end
        return e
    end
    local plan = { phases = {}, branches = {} }
    local ia = string.find(low, "intent", 1, true)
    if ia then
        local seg = string.sub(text, ia, ia + 300)
        plan.intent = (string.match(seg, "^[Ii][Nn][Tt][Ee][Nn][Tt]%s*[-:]?%s*([^%.]+)") or ""):gsub("^%s+", "")
        local es = string.match(text, "[Ee]nd state%s*[-:]?%s*([^%.]+)")
        if es and es ~= "" then plan.intent = plan.intent .. "; end state: " .. es end
    end
    for k, st in ipairs(ph) do
        local seg = string.sub(text, st.b + 1, stopAt(st.b + 1, ph[k + 1] and ph[k + 1].a) - 1)
        -- #524 "PHASE 1 (FORM): ..." names the phase in brackets; take it, and keep it out of the tasks
        local pname = string.match(seg, "^%s*%(([%a %-]+)%)")
        if pname then seg = seg:gsub("^%s*%([%a %-]+%)%s*[-:]?", " ", 1) end
        local name = pname or string.match(seg, "^%s*([%a ]-)%s*[-:]") or string.match(seg, "^%s*(%a+)") or ("phase " .. st.n)
        local lseg = string.lower(seg)
        local dw = nil
        for _, key in ipairs({ "ends when", "done when", "complete when", "until" }) do
            local d = string.find(lseg, key, 1, true)
            if d then dw = (string.match(string.sub(seg, d + #key), "^%s*([^%.]+)")) break end
        end
        local body = seg
        if dw then
            local d2 = string.find(lseg, "ends when", 1, true) or string.find(lseg, "done when", 1, true)
            if d2 then body = string.sub(seg, 1, d2 - 1) end
            -- the "Phase 1" that introduced "ends when" belongs to that sentence, not to the tasks
            body = body:gsub("(%f[%a][Pp][Hh][Aa][Ss][Ee]%f[%A]%s*)(%w+)%s*$", function(prefix, token)
                return phaseNumber(token) and "" or (prefix .. token)
            end)
        end
        plan.phases[#plan.phases + 1] = {
            name = (name ~= "" and name or ("phase " .. st.n)):gsub("^%s+", ""):gsub("%s+$", ""),
            status = (k == 1) and "active" or "pending",
            tasks = body:gsub("^%s*[%a ]-%s*[-:]%s*", "", 1),
            done_when = dw,
        }
    end
    local ba = string.find(low, "branch", 1, true)
    if ba then
        local seg = string.sub(text, ba, stopAt(ba + 6) - 1)
        local w, t = string.match(seg, "[Ii]f%s+(.-),%s*(.-)%.?%s*$")
        if w then plan.branches[1] = { ["when"] = w, ["then"] = t } end
    end
    return plan
end
"""

NEW_UIX_PLAN = r"""function AI_Influence.PlanFromOrderText(text)
    text = tostring(text or "")
    -- RU: the player's order may be written in Russian ("Фаза 1: ... Фаза 2: ...", "Замысел: ...",
    -- "если ..., то ..."). string.lower is not safe for Cyrillic (it is byte-wise and depends on the C
    -- locale), so lower it the same UTF-8-safe way the governor reader does (offsets unchanged) and read
    -- the Russian keys beside the English ones. The plan shape is unchanged: FlattenPlan still writes
    -- PHASE N ... in English, so every reader keeps working.
    -- NOTE: the governor reader's ruLowerGov is local to its own do-block (not visible here), so this
    -- function carries its own copy: ASCII + Cyrillic byte-wise lower case, length and offsets unchanged.
    local function _ruLow(s)
        s = tostring(s or "")
        s = s:gsub("[A-Z]", function(c) return string.char(c:byte() + 32) end)
        s = s:gsub("\208([\144-\159])", function(c) return "\208" .. string.char(c:byte() + 32) end)
        s = s:gsub("\208([\160-\175])", function(c) return "\209" .. string.char(c:byte() - 32) end)
        s = s:gsub("\208\129", "\209\145")
        return s
    end
    local low = _ruLow(text)
    -- Batch221 F1: players write "Phase one" as well as "Phase 1". Read whole tokens,
    -- preserving original offsets/body; never rewrite the player's prose or invent another phase.
    local numbers = { one = 1, two = 2, three = 3, four = 4, five = 5, six = 6, seven = 7, eight = 8, nine = 9 }
    local function phaseNumber(token)
        return token:match("^%d+$") and tonumber(token) or numbers[token:lower()]
    end
    local starts = {}
    local pos = 1
    while true do
        local a, b, token = string.find(low, "%f[%a]phase%f[%A]%s*(%w+)%f[%W]", pos)
        if not a then break end
        local num = phaseNumber(token)
        if num then starts[#starts + 1] = { a = a, b = b, n = num } end
        pos = b + 1
    end
    -- RU: "Фаза 1" / "Этап 1" - a Russian order numbers its phases the same way
    for _, key in ipairs({ "фаза", "этап" }) do
        local p2 = 1
        while true do
            local a, b, num = string.find(low, key .. "%s*(%d+)", p2)
            if not a then break end
            local prev = (a > 1) and string.byte(low, a - 1) or 0
            if not (prev >= 208 or (prev >= 65 and prev <= 90) or (prev >= 97 and prev <= 122)) then
                starts[#starts + 1] = { a = a, b = b, n = tonumber(num) }
            end
            p2 = b + 1
        end
    end
    table.sort(starts, function(x, y) return x.a < y.a end)
    -- the same number can be mentioned again ("move to Phase 2 when..."): keep the first mention of each
    local seen, ph = {}, {}
    for _, st in ipairs(starts) do
        if not seen[st.n] then seen[st.n] = true; ph[#ph + 1] = st end
    end
    if #ph < 2 then return nil end
    -- a phase runs to the NEXT DISTINCT phase (re-mentions like "Phase 1 ends when..." stay inside it)
    local function stopAt(from, nextPhase)
        local e = nextPhase or (#text + 1)
        for _, key in ipairs({ "branch", "4%s*service", "service support", "5%s*command", "command and signal",
                               "план б", "ветка", "4%.?%s*служба", "служба и обеспечение", "5%.?%s*командование", "командование и связь" }) do
            local k = string.find(low, key, from)
            if k and k < e then e = k end
        end
        return e
    end
    local plan = { phases = {}, branches = {} }
    local ia = string.find(low, "intent", 1, true)
    if not ia then ia = string.find(low, "замысел", 1, true) end
    if ia then
        local seg = string.sub(text, ia, ia + 300)
        -- the window is cut by bytes: never leave half a Cyrillic letter at its end
        do
            local n = #seg
            local i = n
            while i > 0 and seg:byte(i) >= 0x80 and seg:byte(i) < 0xC0 do i = i - 1 end
            if i > 0 and seg:byte(i) >= 0xC0 then
                local b = seg:byte(i)
                local need = (b >= 0xF0) and 3 or (b >= 0xE0) and 2 or 1
                if n - i < need then seg = seg:sub(1, i - 1) end
            end
        end
        plan.intent = (string.match(seg, "^[Ii][Nn][Tt][Ee][Nn][Tt]%s*[-:]?%s*([^%.]+)") or ""):gsub("^%s+", "")
        if plan.intent == "" then
            -- RU: "Замысел: <one sentence>"
            local rest = string.sub(text, ia + #"замысел"):gsub("^%s*[-:]*%s*", "")
            plan.intent = (rest:match("^([^%.]+)") or ""):gsub("^%s+", ""):gsub("%s+$", "")
        end
        local es = string.match(text, "[Ee]nd state%s*[-:]?%s*([^%.]+)")
        if es and es ~= "" then plan.intent = plan.intent .. "; end state: " .. es end
    end
    for k, st in ipairs(ph) do
        local seg = string.sub(text, st.b + 1, stopAt(st.b + 1, ph[k + 1] and ph[k + 1].a) - 1)
        -- #524 "PHASE 1 (FORM): ..." names the phase in brackets; take it, and keep it out of the tasks
        local pname = string.match(seg, "^%s*%(([%a %-]+)%)")
        if pname then seg = seg:gsub("^%s*%([%a %-]+%)%s*[-:]?", " ", 1) end
        local name = pname or string.match(seg, "^%s*([%a ]-)%s*[-:]") or string.match(seg, "^%s*(%a+)")
        -- RU: "Фаза 1 (Сбор): ..." / "Фаза 1: сбор у шахтёров" - %a is ASCII only, so read the name whole
        if not name or name == "" then
            local cyr = string.match(seg, "^%s*%(([^%)]-)%)")
            if cyr then pname = cyr; seg = seg:gsub("^%s*%([^%)]-%)%s*[-:]?", " ", 1); name = cyr end
        end
        if not name or name == "" then
            local fseg = seg:gsub("^%s*[-:]%s*", "")
            local first = string.match(fseg, "^%s*([^%-%:;,%.]+)")
            if first and #first <= 60 then name = first end
        end
        name = name or ("phase " .. st.n)
        local lseg = _ruLow(seg)
        local dw = nil
        local dwKey
        for _, key in ipairs({ "ends when", "done when", "complete when", "until",
                               "готово когда", "конец когда", "завершено когда", "пока не" }) do
            local d = string.find(lseg, key, 1, true)
            if d then dw = (string.match(string.sub(seg, d + #key), "^%s*([^%.]+)")); dwKey = key break end
        end
        local body = seg
        if dw then
            local d2 = string.find(lseg, dwKey, 1, true)
            if d2 then body = string.sub(seg, 1, d2 - 1) end
            -- the "Phase 1" that introduced "ends when" belongs to that sentence, not to the tasks
            body = body:gsub("(%f[%a][Pp][Hh][Aa][Ss][Ee]%f[%A]%s*)(%w+)%s*$", function(prefix, token)
                return phaseNumber(token) and "" or (prefix .. token)
            end)
        end
        plan.phases[#plan.phases + 1] = {
            name = (name ~= "" and name or ("phase " .. st.n)):gsub("^%s+", ""):gsub("%s+$", ""),
            status = (k == 1) and "active" or "pending",
            tasks = body:gsub("^%s*[%a ]-%s*[-:]%s*", "", 1),
            done_when = dw,
        }
    end
    local ba = string.find(low, "branch", 1, true)
    if not ba then ba = string.find(low, "план б", 1, true) end
    if not ba then ba = string.find(low, "ветка", 1, true) end
    if not ba then
        -- RU: "если <условие>, то <действие>" is the branch even without the word "ветка"
        local e = string.find(low, "если", 1, true)
        if e then
            local tail = string.sub(low, e)
            if string.find(tail, ", то", 1, true) or string.find(tail, " то ", 1, true) then ba = e end
        end
    end
    if ba then
        local seg = string.sub(text, ba, stopAt(ba + 6) - 1)
        local w, t = string.match(seg, "[Ii]f%s+(.-),%s*(.-)%.?%s*$")
        if not w then
            -- RU: "если <условие>, то <действие>" (or "Если ... то ..." without a comma)
            w, t = string.match(seg, "[Ее]сли%s+(.-)[,%s]+то%s*(.-)%.?%s*$")
            if not w then w, t = string.match(seg, "[Ее]сли%s+(.-),%s*(.-)%.?%s*$") end
        end
        -- the branch belongs to EXECUTION: drop the SUPPORT / COMMAND sections that follow a composed SMESC order
        if t then
            t = t:gsub("%s+[Ss][Uu][Pp][Pp][Oo][Rr][Tt]%s*%-.*$", "")
            t = t:gsub("%s+[Cc][Oo][Mm][Mm][Aa][Nn][Dd]%s*%-.*$", "")
        end
        if w then plan.branches[1] = { ["when"] = w, ["then"] = t } end
    end
    return plan
end
"""

ORIG_DOC_BRANCH = r"""function AI_Influence.DocBranch(scope)
    local s = tostring(scope or ""):lower()
    for _, b in ipairs(AI_Influence.DOC_BRANCHES) do if b == s then return b end end
    return BRANCH_ALIAS[s] or "command"
end
"""

NEW_DOC_BRANCH_RU = r"""-- RU: the same branches under their Russian names ("боевая: никогда не преследовать...")
local BRANCH_RU = { ["командование"] = "command", ["общая"] = "command", ["боевая"] = "combat", ["бой"] = "combat",
    ["наступление"] = "offensive", ["атака"] = "offensive", ["оборона"] = "defensive", ["защита"] = "defensive",
    ["снабжение"] = "supply", ["торговля"] = "supply", ["добыча"] = "extraction", ["строительство"] = "construction",
    ["разведка"] = "recon" }
-- UTF-8-safe lower: string.lower is byte-wise and leaves Cyrillic alone in the game (or mangles it elsewhere)
local function docLower(s)
    s = tostring(s or "")
    s = s:gsub("[A-Z]", function(c) return string.char(c:byte() + 32) end)
    s = s:gsub("\208([\144-\159])", function(c) return "\208" .. string.char(c:byte() + 32) end)   -- A-P
    s = s:gsub("\208([\160-\175])", function(c) return "\209" .. string.char(c:byte() - 32) end)   -- R-YA
    s = s:gsub("\208\129", "\209\145")   -- YO
    return s
end"""

ORIG_DOC_ADD_LINE = r"""    if sc and AI_Influence.DOC_SCOPES[sc:lower()] then scope, t = sc:lower(), rest end"""

NEW_DOC_ADD_RU = r"""    if scope == "general" then
        -- RU: a Russian heading ("боевая: ...", "разведка: ...") names the branch too
        local rsc, rrest = t:match("^([^%s:]+)%s*:%s*(.+)$")
        local b = rsc and BRANCH_RU[docLower(rsc)]
        if b then scope, t = b, rrest end
    end"""

NEW_DOC_FENCE_NORM = r"""-- RU: the same fences in Russian ("никогда не входить в Бездна", "держаться подальше от ...")
local FENCE_PATTERNS_RU = { "^никогда не входить в (.+)$", "^не входить в (.+)$", "^не заходить в (.+)$",
    "^никогда не заходить в (.+)$", "^никогда не лететь в (.+)$", "^не лететь в (.+)$",
    "^держаться подальше от (.+)$", "^держитесь подальше от (.+)$", "^никогда не в (.+)$",
    "^никаких кораблей в (.+)$", "^не посылать корабли в (.+)$", "^не отправлять корабли в (.+)$",
    "^не входить в сектор (.+)$", "^никогда не входить в сектор (.+)$", "^избегать (.+)$" }
local function normSec(s)
    s = docLower(s):gsub("[%.!;,]+$", ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub("^the ", ""):gsub("%s+sector$", "")
    return s
end"""

ORIG_DOC_NORMSEC = r"""local function normSec(s)
    s = tostring(s or ""):lower():gsub("[%.!;,]+$", ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub("^the ", ""):gsub("%s+sector$", "")
    return s
end"""

ORIG_DOC_CLAUSE = r"""function AI_Influence.DocClauseParse(text, sectors)
    local t = normSec(text)
    for _, pat in ipairs(FENCE_PATTERNS) do
        local place = t:match(pat)
        if place then
            place = normSec(place)
            for _, s in ipairs(sectors or {}) do
                if normSec(s) == place then return { kind = "geofence", sector = s, text = tostring(text) } end
            end
            return nil   -- a fence on a place we cannot name exactly blocks nothing
        end
    end
    return nil
end
"""

NEW_DOC_CLAUSE = r"""function AI_Influence.DocClauseParse(text, sectors)
    local t = normSec(text)
    for _, pat in ipairs(FENCE_PATTERNS) do
        local place = t:match(pat)
        if place then
            place = normSec(place)
            for _, s in ipairs(sectors or {}) do
                if normSec(s) == place then return { kind = "geofence", sector = s, text = tostring(text) } end
            end
            return nil   -- a fence on a place we cannot name exactly blocks nothing
        end
    end
    -- RU: Russian fences (case-insensitive, the sector name is compared in lower case too)
    local tr = docLower(t)
    for _, pat in ipairs(FENCE_PATTERNS_RU) do
        local place = tr:match(pat)
        if place then
            place = normSec(docLower(place)):gsub("^сектор%s+", ""):gsub("%s+сектор$", "")
            for _, s in ipairs(sectors or {}) do
                if docLower(normSec(s)) == place then return { kind = "geofence", sector = s, text = tostring(text) } end
            end
            return nil   -- a fence on a place we cannot name exactly blocks nothing
        end
    end
    return nil
end
"""

ORIG_DOC_FENCEPLACE = r"""function AI_Influence.DocFencePlace(text)
    local t = normSec(text)
    for _, pat in ipairs(FENCE_PATTERNS) do
        local place = t:match(pat)
        if place then return normSec(place) end
    end
    return nil
end
"""

NEW_DOC_FENCEPLACE = r"""function AI_Influence.DocFencePlace(text)
    local t = normSec(text)
    for _, pat in ipairs(FENCE_PATTERNS) do
        local place = t:match(pat)
        if place then return normSec(place) end
    end
    local tr = docLower(t)
    for _, pat in ipairs(FENCE_PATTERNS_RU) do
        local place = tr:match(pat)
        if place then return (normSec(docLower(place)):gsub("^сектор%s+", ""):gsub("%s+сектор$", "")) end
    end
    return nil
end
"""

ORIG_DOC_OVERRIDE = r"""function AI_Influence.DocOverride(said)
    local t = " " .. tostring(said or ""):lower() .. " "
    for _, k in ipairs({ "override doctrine", "override the doctrine", "override our doctrine", "regardless of doctrine", "regardless of our doctrine",
                         "ignore doctrine", "ignore the doctrine", "despite doctrine", "despite our doctrine", "doctrine aside", "set doctrine aside" }) do
        if t:find(k, 1, true) then return true end
    end
    return false
end
"""

NEW_DOC_OVERRIDE = r"""function AI_Influence.DocOverride(said)
    local t = " " .. tostring(said or ""):lower() .. " "
    for _, k in ipairs({ "override doctrine", "override the doctrine", "override our doctrine", "regardless of doctrine", "regardless of our doctrine",
                         "ignore doctrine", "ignore the doctrine", "despite doctrine", "despite our doctrine", "doctrine aside", "set doctrine aside" }) do
        if t:find(k, 1, true) then return true end
    end
    -- RU: "несмотря на доктрину", "игнорируй доктрину", "вопреки доктрине", "отменить доктрину"
    local tr = docLower(said)
    for _, k in ipairs({ "несмотря на доктрину", "несмотря на нашу доктрину", "вопреки доктрине", "вопреки нашей доктрине",
                         "игнорируй доктрину", "игнорировать доктрину", "отменить доктрину", "отмени доктрину", "доктрина не важна" }) do
        if tr:find(k, 1, true) then return true end
    end
    return false
end
"""

# ---- localization03: Russian readers for the battle order (SMESC) and the doctrine document ----

# ---- приказ, написанный моделью JSON-ом внутри текста reply (localization03) ----
ORIG_PROV_ORDERS = """        .. ' CLEARLY given you one of these orders in this exchange, also include'"""
NEW_PROV_ORDERS = """        .. ' CLEARLY given you one of these orders in this exchange, also include'
        .. ' "orders" as a field of its OWN at the top level of the same JSON, beside "reply" -'"""

ORIG_PROV_REPLY = """        .. ' the ONLY thing the player hears. It is never a status line, a confirmation or a receipt.'
        .. ' Even when you are also taking an action, SPEAK first - react to it, have an opinion,'
        .. ' sound like someone with a stake in what is happening>",'"""
NEW_PROV_REPLY = """        .. ' the ONLY thing the player hears. It is never a status line, a confirmation or a receipt.'
        .. ' It carries NO JSON, field names or brackets: an order goes in the "orders" field, never in reply.'
        .. ' Even when you are also taking an action, SPEAK first - react to it, have an opinion,'
        .. ' sound like someone with a stake in what is happening>",'"""

ORIG_UIX_ORDERS_TEXT = """function AI_Influence.ParseStructuredReply(raw)"""
NEW_UIX_ORDERS_TEXT = r"""-- RU: the model sometimes writes the order JSON into the "reply" TEXT instead of the "orders" field
-- (live 2026-12-30: "Отдано. Иду в общий удар... {\"orders\":[{\"verb\":\"engage\",...}]}" - the step
-- never ran and the raw JSON was read out in the chat). Read the first balanced {...} that carries
-- "orders" and decodes; the order then runs as if it had been in the field, and the text is cleaned.
function AI_Influence.OrdersJsonSpan(s)
    s = tostring(s or "")
    if not s:find('"orders"', 1, true) then return nil end
    local dec = json and json.decode
    if not dec then return nil end
    local n = #s
    for i = 1, n do
        if s:sub(i, i) == "{" then
            local depth, inStr, esc = 0, false, false
            for j = i, n do
                local c = s:sub(j, j)
                if inStr then
                    if esc then esc = false
                    elseif c == "\\" then esc = true
                    elseif c == '"' then inStr = false end
                elseif c == '"' then inStr = true
                elseif c == "{" then depth = depth + 1
                elseif c == "}" then
                    depth = depth - 1
                    if depth == 0 then
                        local frag = s:sub(i, j)
                        if frag:find('"orders"', 1, true) then
                            local ok, obj = pcall(dec, frag)
                            if ok and type(obj) == "table" and type(obj.orders) == "table" then return i, j end
                        end
                        break
                    end
                end
            end
        end
    end
    return nil
end
-- the orders a reply text carries (a reply seen inside a JSON string has its quotes escaped)
function AI_Influence.OrdersInText(s)
    s = tostring(s or "")
    if not s:find('"orders"', 1, true) then
        local un = s:gsub('\\"', '"')
        if un == s then return nil end
        s = un
    end
    local a, b = AI_Influence.OrdersJsonSpan(s)
    if not a then return nil end
    local ok, obj = pcall(json.decode, s:sub(a, b))
    if ok and type(obj) == "table" and type(obj.orders) == "table" then return obj.orders end
    return nil
end
-- the same text without that JSON block
function AI_Influence.StripOrdersJson(s)
    s = tostring(s or "")
    local a, b = AI_Influence.OrdersJsonSpan(s)
    if not a then return s end
    local out = s:sub(1, a - 1):gsub("%s+$", "")
    local tail = s:sub(b + 1):gsub("^%s+", "")
    if out ~= "" and tail ~= "" then out = out .. " " end
    local r = (out .. tail):gsub("^%s+", "")
    return (r:gsub("%s+$", ""))
end

"""

ORIG_UIX_ORDERS_STRIP = """        local order = (type(obj.order) == "string" and obj.order ~= "") and obj.order or nil
        return obj.reply, updates, topics, commitment, persona, order, false"""
NEW_UIX_ORDERS_STRIP = """        local order = (type(obj.order) == "string" and obj.order ~= "") and obj.order or nil
        -- RU: the order JSON must not be read out in the chat: strip it when it landed in the reply text
        local rep = obj.reply
        if type(obj.orders) ~= "table" then
            local clean = AI_Influence.StripOrdersJson(rep)
            if clean ~= rep then
                log("ORDERS - the reply text carried the order JSON; stripped from the spoken line")
                rep = clean
            end
        end
        return rep, updates, topics, commitment, persona, order, false"""

ORIG_UIX_ORDERS_FROM_REPLY = """                local oko, objo = AI_Influence.DecodeReplyJson(raw)
                local olist = (oko and type(objo) == "table" and type(objo.orders) == "table") and objo.orders or nil"""
NEW_UIX_ORDERS_FROM_REPLY = """                local oko, objo = AI_Influence.DecodeReplyJson(raw)
                local olist = (oko and type(objo) == "table" and type(objo.orders) == "table") and objo.orders or nil
                if not olist then
                    -- RU: the model wrote the order JSON into the reply text instead of the "orders" field -
                    -- read it from there (live 2026-12-30) so the order still runs
                    local _src = (oko and type(objo) == "table" and type(objo.reply) == "string") and objo.reply or raw
                    local _in = AI_Influence.OrdersInText and AI_Influence.OrdersInText(_src)
                    if _in then
                        olist = _in
                        log("ORDERS - read from the reply text (the model wrote the JSON there, not in the orders field)")
                    end
                end"""

RU_PATCHES = [
        {
            "id": "uix_plan_ru",
            "file": "ui/addons/ai_influence_chat/aic_uix.lua",
            "kind": "replace",
            "anchor": ORIG_UIX_PLAN,
            "content": NEW_UIX_PLAN,
            "marker": "local function _ruLow(s)",
            "required": False,
            "description": "aic_uix.lua: PlanFromOrderText reads a Russian battle order (Фаза/Этап, Замысел, План Б/Ветка, если ... то ..., готово когда) with a UTF-8-safe lower case and a safe 300-byte window",
        },
        {
            "id": "doc_ru_lower",
            "file": "ui/addons/ai_influence_chat/aic_doctrine.lua",
            "kind": "insert_after",
            "anchor": ORIG_DOC_BRANCH,
            "content": "\n" + NEW_DOC_BRANCH_RU + "\n",
            "marker": "local BRANCH_RU =",
            "required": False,
            "description": "aic_doctrine.lua: Russian branch names (боевая:, разведка:, ...) and a UTF-8-safe docLower",
        },
        {
            "id": "doc_ru_add",
            "file": "ui/addons/ai_influence_chat/aic_doctrine.lua",
            "kind": "insert_after",
            "anchor": ORIG_DOC_ADD_LINE,
            "content": "\n" + NEW_DOC_ADD_RU,
            "marker": "BRANCH_RU[docLower(rsc)]",
            "required": False,
            "description": "aic_doctrine.lua: DocAdd takes the branch from a Russian heading",
        },
        {
            "id": "doc_ru_fence_norm",
            "file": "ui/addons/ai_influence_chat/aic_doctrine.lua",
            "kind": "replace",
            "anchor": ORIG_DOC_NORMSEC,
            "content": NEW_DOC_FENCE_NORM,
            "marker": "FENCE_PATTERNS_RU",
            "required": False,
            "description": "aic_doctrine.lua: Russian geofence patterns and normSec lowering Cyrillic safely",
        },
        {
            "id": "doc_ru_clause",
            "file": "ui/addons/ai_influence_chat/aic_doctrine.lua",
            "kind": "replace",
            "anchor": ORIG_DOC_CLAUSE,
            "content": NEW_DOC_CLAUSE,
            "marker": "docLower(normSec(s)) == place",
            "required": False,
            "description": "aic_doctrine.lua: DocClauseParse reads a Russian geofence (никогда не входить в <сектор>, держитесь подальше от <сектор>)",
        },
        {
            "id": "doc_ru_fenceplace",
            "file": "ui/addons/ai_influence_chat/aic_doctrine.lua",
            "kind": "replace",
            "anchor": ORIG_DOC_FENCEPLACE,
            "content": NEW_DOC_FENCEPLACE,
            "marker": "if place then return (normSec(docLower(place))",
            "required": False,
            "description": "aic_doctrine.lua: DocFencePlace names the place of a Russian geofence too (blocks-nothing warning)",
        },
        {
            "id": "doc_ru_override",
            "file": "ui/addons/ai_influence_chat/aic_doctrine.lua",
            "kind": "replace",
            "anchor": ORIG_DOC_OVERRIDE,
            "content": NEW_DOC_OVERRIDE,
            "marker": "docLower(said)",
            "required": False,
            "description": "aic_doctrine.lua: DocOverride lifts the doctrine guard on Russian words (несмотря на доктрину, игнорируй доктрину, вопреки доктрине)",
        },
        {
            "id": "prov_orders_field",
            "file": "ui/addons/ai_influence_chat/aic_providers.lua",
            "kind": "replace",
            "anchor": ORIG_PROV_ORDERS,
            "content": NEW_PROV_ORDERS,
            "marker": "as a field of its OWN at the top level of the same JSON",
            "required": False,
            "description": "aic_providers.lua: \"orders\" is a top-level field beside \"reply\", never inside the reply text",
        },
        {
            "id": "prov_reply_no_json",
            "file": "ui/addons/ai_influence_chat/aic_providers.lua",
            "kind": "replace",
            "anchor": ORIG_PROV_REPLY,
            "content": NEW_PROV_REPLY,
            "marker": "It carries NO JSON, field names or brackets",
            "required": False,
            "description": "aic_providers.lua: the reply carries no JSON, field names or brackets",
        },
        {
            "id": "uix_orders_in_text",
            "file": "ui/addons/ai_influence_chat/aic_uix.lua",
            "kind": "insert_before",
            "anchor": ORIG_UIX_ORDERS_TEXT,
            "content": NEW_UIX_ORDERS_TEXT,
            "marker": "function AI_Influence.OrdersInText",
            "required": False,
            "description": "aic_uix.lua: OrdersInText/StripOrdersJson - read the order JSON the model wrote into the reply text",
        },
        {
            "id": "uix_orders_strip",
            "file": "ui/addons/ai_influence_chat/aic_uix.lua",
            "kind": "replace",
            "anchor": ORIG_UIX_ORDERS_STRIP,
            "content": NEW_UIX_ORDERS_STRIP,
            "marker": "the reply text carried the order JSON; stripped from the spoken line",
            "required": False,
            "description": "aic_uix.lua: ParseStructuredReply strips the order JSON out of the spoken reply",
        },
        {
            "id": "uix_orders_from_reply",
            "file": "ui/addons/ai_influence_chat/aic_uix.lua",
            "kind": "replace",
            "anchor": ORIG_UIX_ORDERS_FROM_REPLY,
            "content": NEW_UIX_ORDERS_FROM_REPLY,
            "marker": "read from the reply text (the model wrote the JSON there",
            "required": False,
            "description": "aic_uix.lua: orders read from the reply text still run when the model did not use the orders field",
        },
    ]
DATA["patches"].extend(RU_PATCHES)

os.makedirs(os.path.dirname(OUT), exist_ok=True)
with open(OUT, 'w', encoding='utf-8') as f:
    json.dump(DATA, f, ensure_ascii=False, indent=2)
    f.write('\n')

print('wrote', OUT, 'patches:', len(DATA['patches']))
