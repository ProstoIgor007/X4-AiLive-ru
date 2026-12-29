-- aic_lossfile.lua - UI-CANVAS-19 CORPS > MEMORIAL > LOSS FILES (the "AiLive UI - Every Screen" canvas, LossFile artboard; approved by
-- Ken 2026-11-12 "I approve your recommendations keep it documented and build it out"). CLAUDE (Codex paused).
-- Each lost ship as one story in the order it happened, from what the records already hold - nothing is invented:
--   THE HOUR    where and to whom she was lost, what was there, who told you (the loss log, aic_search.lua / aic_lossarc.lua)
--   THE DAY     the order she flew and the hearing on it - who was heard, by whom, the finding and its reason (aic_board.lua);
--               or the plain reason there was none
--   THE LESSON  how long your officers still keep a lone ship out of that sector, and what else was lost there
--   THE PEOPLE  who was aboard and what became of them (the missing-in-action register)
-- A loss with nothing but its line in the log says so. The only button hails the officer who was heard.
-- SETTINGS > MILITARY > OFFICERS "The memorial shows" LOSS FILES* / NAMES ONLY (m_memorial -> A.LOSSARC.files 1 / 0); NAMES ONLY is
-- the memorial as it was. A view: no model call, nothing stored. Gate: tools/lossfilegate_test.py. ASCII only.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][LOSSFILE] " .. tostring(m)) end end
local function s(x) return tostring(x == nil and "" or x) end

A.LOSSARC = A.LOSSARC or {}
if A.LOSSARC.files == nil then A.LOSSARC.files = 1 end   -- "The memorial shows" 1 LOSS FILES* / 0 NAMES ONLY
A._lossFileUI = A._lossFileUI or { sel = nil }            -- this view's own state key

local function agoH(h)
    h = math.max(0, math.floor(tonumber(h) or 0))
    if h < 1 then return "within the hour" end
    if h < 48 then return h .. ((h == 1) and " hour ago" or " hours ago") end
    return math.floor(h / 24) .. " days ago"
end
local FINDING = { ["exonerated"] = { "EXONERATED", "good" }, ["commendation"] = { "COMMENDED", "good" }, ["concern noted"] = { "CONCERN NOTED", "warn" },
    ["reprimand"] = { "REPRIMAND", "warn" }, ["relief recommended"] = { "RELIEF RECOMMENDED", "bad" } }
local STATE = { fallen = { "FALLEN", "bad" }, adrift = { "ADRIFT", "warn" }, recovered = { "RECOVERED", "good" } }

-- pure: the files, newest first. inp = { losses = A._mia.losses, mia = A._mia.list, boards = A._boards.list, pending = A._boards.pending,
-- hourNow, warnHours }. Every sentence comes from a field of a record; a missing field is left out, never guessed.
-- pure (632, live 2026-11-13: the file showed the briefing sent with the order - "... SITUATION RIGHT NOW: sector ...; your hull
-- 100%; ..."): the order as the order. The briefing after it is cut, and the operation's "//" reads as a dash.
function A.LossOrderWords(order)
    local t = s(order)
    local cut = t:find("%s*SITUATION RIGHT NOW", 1)
    if cut then t = t:sub(1, cut - 1) end
    t = t:gsub("%s*//%s*", " - "):gsub("%s+$", "")
    return t
end
function A.LossFiles(inp)
    inp = type(inp) == "table" and inp or {}
    local losses = type(inp.losses) == "table" and inp.losses or {}
    local mia = type(inp.mia) == "table" and inp.mia or {}
    local boards = type(inp.boards) == "table" and inp.boards or {}
    local pending = type(inp.pending) == "table" and inp.pending or {}
    local now, warn = tonumber(inp.hourNow) or 0, tonumber(inp.warnHours) or 0
    local out = {}
    -- CLAUDE (Codex paused) 631 (live 2026-11-13: two ships named Helios lost in one sector, and the new one's file listed the
    -- officer who fell with the old one): each person belongs to ONE loss - the one he commanded (the same record key), else the
    -- loss of that name and place nearest in time to when he went missing (the older one when the record has no time for him).
    local owner = {}
    for mi, m in ipairs(mia) do
        if type(m) == "table" then
            local best, bestScore
            for j = 1, #losses do
                local o = losses[j]
                if type(o) == "table" and s(o.ship) ~= "" and s(m.ship) == s(o.ship) and (s(m.sector) == s(o.sector) or s(m.sector) == "") then
                    local score
                    if s(m.seed) ~= "" and s(m.seed) == s(o.seed) then score = -1
                    elseif tonumber(m.d) and tonumber(o.d) then score = math.abs(tonumber(o.d) - tonumber(m.d))
                    else score = 1e9 end
                    if not best or score < bestScore then best, bestScore = j, score end
                end
            end
            owner[mi] = best
        end
    end
    for i = #losses, 1, -1 do
        local e = losses[i]
        if type(e) == "table" and s(e.ship) ~= "" then
            local age = now - (tonumber(e.d) or now)
            local f = { key = s(e.id) .. ":" .. s(e.d), ship = s(e.ship), code = s(e.id), sector = s(e.sector), when = agoH(age), who = s(e.name) }
            f.where = "Lost in " .. ((f.sector ~= "" and f.sector ~= "?") and f.sector or "a sector not on record")
                .. ((A.LossKiller and A.LossKiller(e)) or "")
            -- THE HOUR
            f.hour = {}
            if e.scanned then
                local hn, ours = tonumber(e.hostn), tonumber(e.ours)
                if hn then f.hour[#f.hour + 1] = (hn > 0) and (hn .. ((hn == 1) and " hostile ship was" or " hostile ships were") .. " counted there after the loss.")
                    or "No hostile ship was counted there after the loss." end
                if ours then f.hour[#f.hour + 1] = (ours > 0) and (ours .. ((ours == 1) and " other ship of yours was" or " other ships of yours were") .. " in the sector.")
                    or "No other ship of yours was in the sector." end
            end
            if s(e.callBy) ~= "" then
                f.callBy = s(e.callBy)
                f.call = s(e.call)
            end
            -- THE DAY
            f.day = {}
            if s(e.order) ~= "" then
                -- 630 (live 2026-11-13: "She flew this order from KGB-762"): the record keeps the ship's code; the roster names its officer
                local from = s(e.from)
                if type(inp.ships) == "table" and s(inp.ships[from]) ~= "" then from = s(inp.ships[from])
                else   -- 632: a ship since lost is not on the roster - its officer is in these same records
                    for _, o in ipairs(losses) do
                        if type(o) == "table" and s(o.id) ~= "" and s(o.id) == from and s(o.name) ~= "" then from = s(o.name) break end
                    end
                end
                f.day[#f.day + 1] = "She flew this order" .. ((from ~= "" and from ~= "player") and (" from " .. from) or ((from == "player") and " of yours" or ""))
                    .. ": \"" .. A.LossOrderWords(e.order) .. "\""
            end
            local hid = "order:" .. s(e.id) .. ":" .. s(e.d)
            for _, b in ipairs(boards) do
                if type(b) == "table" and s(b.id) == hid then
                    local fd = FINDING[s(b.finding)] or { string.upper(s(b.finding)), "dim" }
                    f.hearing = { heard = s(b.who), board = s(b.board), finding = fd[1], tone = fd[2], reason = s(b.reason), words = s(b.statement), tok = s(b.tok) }
                end
            end
            -- CLAUDE (Codex paused) 633 (live 2026-11-13: HAIL offered for an officer who had since fallen): the officer who was
            -- heard may have been lost himself. His newest row on the missing list says so - fallen or adrift, he takes no hail.
            if f.hearing and f.hearing.tok ~= "" then
                local bestD
                for _, m in ipairs(mia) do
                    if type(m) == "table" and s(m.seed) ~= "" and ("npc" .. s(m.seed):gsub("%-", "m")) == f.hearing.tok then
                        local md = tonumber(m.d) or 0
                        if not bestD or md >= bestD then
                            bestD = md
                            f.hearing.gone = (s(m.state) == "fallen" and "FALLEN") or (s(m.state) == "adrift" and "ADRIFT") or nil
                        end
                    end
                end
            end
            if not f.hearing then
                if pending[hid] then f.noHearing = "A hearing on the order she flew is waiting to sit."
                elseif s(e.from) == "player" then f.noHearing = "No hearing: the order was your own."
                elseif e.relay then f.noHearing = "No hearing: the order named this ship and was passed down as given."
                elseif s(e.order) == "" or s(e.from) == "" then f.noHearing = "No hearing: she flew no officer's order."
                else f.noHearing = "No hearing is on record for this loss." end
            end
            -- THE LESSON
            local left = math.floor(warn - age)
            if warn > 0 and left > 0 and f.sector ~= "" and f.sector ~= "?" then
                f.lesson = "Your officers keep a lone ship out of " .. f.sector .. " for " .. left .. ((left == 1) and " more hour" or " more hours")
                    .. " unless the mission needs it. They go around, go in company, or tell you why."
                f.lessonChip, f.lessonTone = left .. " H LEFT", "warn"
            elseif warn <= 0 then
                f.lesson = "Your officers are not asked to remember where ships were lost."
                f.lessonChip, f.lessonTone = "OFF", "dim"
            else
                f.lesson = "This loss no longer counts on its own when your officers plan."
                f.lessonChip, f.lessonTone = "NO LONGER WEIGHED", "dim"
            end
            local also = {}
            for j = #losses, 1, -1 do
                local o = losses[j]
                if j ~= i and type(o) == "table" and s(o.sector) == f.sector and f.sector ~= "" and s(o.ship) ~= "" and #also < 4 then also[#also + 1] = "the " .. s(o.ship) end
            end
            if #also > 0 then f.also = "Also lost in " .. f.sector .. ": " .. table.concat(also, ", ") .. "." end
            -- THE PEOPLE
            f.people = {}
            for mi, m in ipairs(mia) do
                if type(m) == "table" and owner[mi] == i and s(m.name) ~= "" then   -- 631: his own loss only
                    local st = STATE[s(m.state)] or { string.upper(s(m.state)), "dim" }
                    f.people[#f.people + 1] = { name = s(m.name), state = st[1], tone = st[2], crew = m.crew and true or false }
                end
            end
            f.bare = (#f.hour == 0 and f.callBy == nil and #f.day == 0 and not f.hearing and #f.people == 0)
            out[#out + 1] = f
        end
    end
    return out
end

local C = {
    amber = { r = 245, g = 165, b = 36, a = 100 }, red = { r = 226, g = 96, b = 76, a = 100 }, green = { r = 61, g = 220, b = 132, a = 100 },
    grey = { r = 143, g = 182, b = 216, a = 100 }, panel = { r = 7, g = 17, b = 29, a = 100 }, card = { r = 10, g = 26, b = 43, a = 100 },
    head = { r = 13, g = 63, b = 104, a = 100 }, sel = { r = 26, g = 122, b = 194, a = 100 }, value = { r = 226, g = 240, b = 253, a = 100 },
    label = { r = 143, g = 182, b = 216, a = 100 }, soft = { r = 207, g = 230, b = 251, a = 100 }, clear = { r = 0, g = 0, b = 0, a = 0 },
}
local TONE = { good = C.green, bad = C.red, warn = C.amber, dim = C.grey }

local function gather()
    local hourNow = 0
    pcall(function() hourNow = (A.GameDay and tonumber(A.GameDay())) or 0 end)
    local mia = type(A._mia) == "table" and A._mia or {}
    local bd = type(A._boards) == "table" and A._boards or {}
    local ships = {}   -- 630: ship code -> the officer aboard (or the ship by name), for "She flew this order from ..."
    for _, o in ipairs(A._corpsOfficersAll or A._corpsOfficers or {}) do
        if type(o) == "table" and tostring(o.id or "") ~= "" then
            local nm = (tostring(o.name or "") ~= "") and tostring(o.name) or ((tostring(o.ship or "") ~= "") and ("the " .. tostring(o.ship)) or "")
            if nm ~= "" then ships[tostring(o.id)] = nm end
        end
    end
    return { losses = mia.losses, mia = mia.list, boards = bd.list, pending = bd.pending, hourNow = hourNow, warnHours = tonumber(A.LOSSARC.warnHours) or 0, ships = ships }
end

-- drawn inside CORPS (aic_corps_boardui.lua hands over the board's body rectangle)
function A.LossFilesDraw(frame, x, y, w, h)
    local hub = rawget(_G, "AIC_Hub_Menu")
    local K = hub and hub.kit
    local Helper = rawget(_G, "Helper")
    if not (K and Helper and frame) then return end
    local SX = Helper.scaleX
    local asc = K.ascii or function(t) return tostring(t) end
    local ui = A._lossFileUI
    local function act(fn) return function() local ok, e = pcall(fn); if not ok then log("action failed: " .. tostring(e)) end; hub.refresh() end end
    local function tbl(cols, props)
        props.tabOrder = K.nextTab()
        props.highlightMode = props.highlightMode or "off"
        props.backgroundID, props.backgroundColor = "solid", props.backgroundColor or C.panel
        return frame:addTable(cols, props)
    end
    local function head(t, cols, title, right, tone)
        local r = t:addRow(true, { bgColor = C.head })
        r[1]:setColSpan(right and (cols - 1) or cols):createText("  " .. asc(title), { color = C.soft, fontsize = K.font(9) })
        if right then r[cols]:createText(asc(right), { color = tone or C.label, fontsize = K.font(7), halign = "right" }) end
    end
    local function line(t, cols, text, col, fs)
        local r = t:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(cols):createText(asc(text), { color = col or C.label, fontsize = fs or K.font(8), wordwrap = true })
    end
    local F = A.LossFiles(gather())
    local gap = SX(10)
    local lw = math.floor(w * 0.30)
    local rw = w - lw - gap

    -- ================================================================ LEFT: the ships lost, newest first
    local lt = tbl(2, { x = x, y = y, width = lw, maxVisibleHeight = h })
    lt:setColWidthPercent(2, 34)
    head(lt, 2, "SHIPS LOST", #F .. ((#F == 1) and " ship" or " ships"))
    if #F == 0 then line(lt, 2, "  No ship of yours has been lost.", C.label, K.font(8)) end
    local cur
    for _, f in ipairs(F) do
        if ui.sel == nil then ui.sel = f.key end
        local on = (ui.sel == f.key)
        if on then cur = f end
        local r = lt:addRow(true, { bgColor = on and C.card or C.clear })
        r[1]:createButton({ active = true, bgColor = on and C.sel or C.head, highlightColor = C.sel }):setText(asc("  The " .. f.ship .. "  " .. f.code), { halign = "left", fontsize = K.font(8) })
        r[1].handlers.onClick = act(function() ui.sel = f.key end)
        r[2]:createText(asc(f.hearing and f.hearing.finding or f.when), { color = f.hearing and (TONE[f.hearing.tone] or C.grey) or C.label, fontsize = K.font(7), halign = "center" })
        line(lt, 2, "  " .. f.where .. ((f.who ~= "") and (" - " .. f.who) or "") .. (f.hearing and (" - " .. f.when) or ""), C.label, K.font(7))
    end
    if not cur then cur = F[1]; if cur then ui.sel = cur.key end end
    line(lt, 2, "The memorial shows: LOSS FILES. SETTINGS > MILITARY > OFFICERS.", C.grey, K.font(7))
    if hub.keepScroll then hub.keepScroll("lossfile_list", lt) end

    -- ================================================================ RIGHT: one loss, in the order it happened
    local rt = tbl(3, { x = x + lw + gap, y = y, width = rw, maxVisibleHeight = h })
    rt:setColWidthPercent(1, 26); rt:setColWidthPercent(3, 20)
    if not cur then
        head(rt, 3, "LOSS FILES")
        line(rt, 3, "  A ship of yours that is destroyed is kept here with what followed: who told you, the hearing, what your officers took from it, and who was aboard.", C.label, K.font(8))
        return
    end
    local tr = rt:addRow(true, { bgColor = C.card })
    tr[1]:setColSpan(2):createText(asc("  The " .. cur.ship .. "  " .. cur.code), { color = C.value, fontsize = K.font(11) })
    tr[3]:createText(asc(cur.when), { color = C.label, fontsize = K.font(8), halign = "right" })
    line(rt, 3, "  " .. cur.where .. ((cur.who ~= "") and (". Commanded by " .. cur.who .. ".") or "."), C.soft, K.font(8))
    if cur.bare then
        line(rt, 3, "  Only the ship, the place and her commander are on record for this loss.", C.label, K.font(8))
    end
    head(rt, 3, "THE HOUR")
    if cur.callBy then
        line(rt, 3, "  " .. cur.callBy .. " told you:", C.label, K.font(7))
        if cur.call ~= "" then line(rt, 3, "  " .. cur.call, C.value, K.font(8)) end
    elseif not cur.bare then
        line(rt, 3, "  No call is on record for this loss.", C.label, K.font(7))
    end
    for _, t in ipairs(cur.hour) do line(rt, 3, "  " .. t, C.soft, K.font(8)) end
    head(rt, 3, "THE DAY", cur.hearing and cur.hearing.finding or nil, cur.hearing and TONE[cur.hearing.tone] or nil)
    for _, t in ipairs(cur.day) do line(rt, 3, "  " .. t, C.soft, K.font(8)) end
    if cur.hearing then
        local hr = rt:addRow(true, { bgColor = C.clear })
        hr[1]:setColSpan(2):createText(asc("  Heard: " .. cur.hearing.heard .. ((cur.hearing.board ~= "") and (". The board: " .. cur.hearing.board .. ".") or ".")), { color = C.value, fontsize = K.font(8), wordwrap = true })
        local seed = cur.hearing.tok:match("^npc(.+)$")
        if cur.hearing.gone then   -- 633: fallen or adrift since the hearing - nobody to hail
            hr[3]:createText(asc(cur.hearing.gone), { color = (cur.hearing.gone == "FALLEN") and TONE.bad or TONE.warn, fontsize = K.font(7), halign = "right" })
        elseif seed and A.CorpsHail then
            seed = seed:gsub("^m", "-")
            hr[3]:createButton({ active = true, bgColor = C.sel, highlightColor = C.head }):setText(asc("HAIL " .. string.upper(cur.hearing.heard)), { halign = "center", fontsize = K.font(7) })
            hr[3].handlers.onClick = act(function() A.CorpsHail(seed, cur.hearing.heard) end)
        else
            hr[3]:createText(" ", { fontsize = K.font(7) })
        end
        if cur.hearing.words ~= "" then line(rt, 3, "  They said: \"" .. cur.hearing.words .. "\"", C.soft, K.font(8)) end
        if cur.hearing.reason ~= "" then line(rt, 3, "  The board's reason: " .. cur.hearing.reason, C.label, K.font(8)) end
    else
        line(rt, 3, "  " .. s(cur.noHearing), C.label, K.font(8))
    end
    head(rt, 3, "THE LESSON", cur.lessonChip, TONE[cur.lessonTone])
    line(rt, 3, "  " .. cur.lesson, C.soft, K.font(8))
    if cur.also then line(rt, 3, "  " .. cur.also, C.label, K.font(7)) end
    head(rt, 3, "THE PEOPLE")
    if #cur.people == 0 then line(rt, 3, "  Nobody aboard is on the register.", C.label, K.font(8)) end
    for _, p in ipairs(cur.people) do
        local r = rt:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(2):createText(asc("  " .. p.name .. (p.crew and " (crew)" or "")), { color = C.value, fontsize = K.font(8) })
        r[3]:createText(asc(p.state), { color = TONE[p.tone] or C.grey, fontsize = K.font(7), halign = "right" })
    end
    if hub.keepScroll then hub.keepScroll("lossfile_one", rt) end
end

log("aic_lossfile.lua loaded (the memorial shows " .. ((tonumber(A.LOSSARC.files) ~= 0) and "loss files" or "names only") .. ")")
