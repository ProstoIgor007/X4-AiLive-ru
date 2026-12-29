-- aic_pressure_boardui.lua - UI-CANVAS-14 POWER > PRESSURE (Ken approved 2026-11-08; "AiLive UI - Every Screen" v79, Pressure).
-- The economic pressure realms put on each other (aic_econ.lua #890: councils warn, impose, tighten, lift, comply and defy, on
-- dated grounds, with a demand) and the patrols that stopped you (aic_inspect.lua #896: what was found, what you tried, the
-- officer's ruling). Read only: A._econ (warn, sanc, hist) and A._insp.hist - no model call, no new state. You are never a party
-- to a sanction until D1-ECON is ruled, so the board says what one MEANS for you, never that you are in one.
-- SETTINGS: ECONOMIC > STATECRAFT and INSPECTIONS govern the systems; OTHER > INTERFACE "PRESSURE shows" ALL REALMS* / ONLY WHERE
-- SOMETHING STANDS governs this view's list (A.PRESSB.shows). Who reads it: the player - who may want warships from you, whose
-- stations may run short, what the patrols did. The CORPS method: 3 tables + the hub's 2 + the strip = 6 of the engine's 21.

AI_Influence = AI_Influence or {}
local A = AI_Influence
A.PRESSB = A.PRESSB or { shows = 1 }   -- SETTINGS (aic_tune.lua o_pressShows): 1 ALL REALMS, 2 ONLY WHERE SOMETHING STANDS
local PB = A.PRESSB

local function log(m) if DebugError then DebugError("[AICHAT][PRESSURE] " .. tostring(m)) end end   -- not [PRESS]: that is the news press
local function s(x) return tostring(x == nil and "" or x) end
local function num(x, d) local n = tonumber(x); if n == nil then return d end; return n end
local function ago(sec)
    local t = (A.TimeAgo and A.TimeAgo(math.max(0, num(sec, 0)) / 3600)) or ""
    return (t ~= "") and t or "earlier"
end
local function hleft(sec) return math.max(1, math.ceil(math.max(0, num(sec, 0)) / 3600)) .. " h left" end
local function cr(n)
    n = math.floor(tonumber(n) or 0)
    local t = tostring(math.abs(n)):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return ((n < 0) and "-" or "") .. t .. " Cr"
end
-- batch 427 (live 426): the record's words as a player reads them - aic_econ.lua writes a demand key, "pays N", "stops trade with
-- <id>" or "dealt with <id> anyway" there (28 characters at most); never a raw key, a bare number or a faction id
local function wordsOf(w, fname, demand)
    w = s(w)
    if w == "" then return "" end
    local key, n = w:match("^([%w_:]+) (%d+)$")
    if key and (key:find("_", 1, true) or key:find(":", 1, true)) then return demand(key) .. ": " .. cr(n) end
    n = w:match("^pays (%d+)$")
    if n then return "paid " .. cr(n) end
    local x = w:match("^stops trade with ([%w_]+)")
    if x then return "stops warship trade with " .. fname(x) end
    x = w:match("^dealt with ([%w_]+)")
    if x then return "dealt with " .. fname(x) .. " anyway" end
    if w:match("^[%w_:]+$") and (w:find("_", 1, true) or w:find(":", 1, true)) then return demand(w) end
    return w
end
local KIND = { warn = "WARNED", impose = "IMPOSED", tighten = "TIGHTENED", lift = "LIFTED", comply = "MET", defy = "DEFIED", expire = "RAN OUT",
               lapse = "LAPSED", broke = "BROKE", lost = "ENDED", off = "LIFTED", peace = "LIFTED" }
local KIND_TEXT = { warn = "warned", impose = "imposed a sanction on", tighten = "tightened its sanction on", lift = "lifted its sanction on",
                    expire = "saw its sanction run out on", lapse = "let its warning lapse to",
                    lost = "lost its case against", off = "dropped its pressure on (statecraft switched off)",
                    peace = "made peace and lifted its pressure on" }
-- live 1108b447: aic_econ.lua records an ANSWER with the answering realm first - hist("comply"|"defy", fac, g) and
-- hist("broke", from, by) put the realm under pressure before the one that made the demand. The board read every entry as
-- "issuer verb target" and filed it under the second realm: Segaris's demand met by Terran printed as "Terran Protectorate had
-- its demand met by Segaris Pioneers - paid 28,550,000 Cr", under Segaris. An answer is the target's own record line.
local ANSWER = { comply = "met the demand of", defy = "defied", broke = "broke its word to" }
local VERDICT = { seize = "seized the goods", confiscate = "confiscated the goods", look_away = "looked away", by_the_book = "went by the book",
                  release = "let you go", fine = "fined you", bribe = "took a bribe" }
local TRIED = { persuade = "persuade", bribe = "bribe", deceive = "deceive", threaten = "threaten", comply = "comply", hide = "hide" }

-- pure: the page. o = { econ, insp, now (the sanctions' clock), gnow (the stops' clock), fname(id), demand(dm), cause(rec),
-- shows (1 | 2) } -> { realms, near = n, stops, means, ... }
function A.PressureFacts(o)
    o = o or {}
    local Z = o.econ or {}
    local now, gnow = num(o.now, 0), num(o.gnow, 0)
    local fname = o.fname or function(id) return s(id) end
    local demand = o.demand or function(dm) return s(dm) end
    local cause = o.cause or function(rec) return s(rec and rec.why) end
    local by = {}   -- target realm -> its row
    local function row(id)
        id = s(id)
        if not by[id] then by[id] = { fac = id, name = fname(id), items = {}, record = {}, inForce = 0, sanc = 0, warn = 0 } end
        return by[id]
    end
    for _, r in pairs(Z.sanc or {}) do
        if type(r) == "table" and num(r.untilT, 0) > now then
            local t = row(r.on)
            local tier = math.floor(num(r.tier, 1))
            t.items[#t.items + 1] = { kind = (tier >= 2) and "FULL SANCTION" or "TRADE SANCTION", sort = 1, from = fname(r.by),
                clock = "imposed " .. ago(now - num(r.t0, now)) .. " - " .. hleft(num(r.untilT, now) - now),
                ground = cause(r), demand = demand(r.demand) .. ((num(r.amount, 0) > 0) and (": " .. cr(r.amount)) or ""),
                means = "No warship is sold, given or bought between " .. fname(r.by) .. " and " .. fname(r.on) .. "; no new supply run between"
                    .. " them; their relations grow colder, but it is never war." .. ((tier >= 2) and " A FULL sanction also ends any supply pact"
                    .. " between them." or "") }
            t.inForce, t.sanc = t.inForce + 1, t.sanc + 1
            t.tier = math.max(num(t.tier, 0), tier)
        end
    end
    for wb, l in pairs(Z.warn or {}) do
        for on, w in pairs(type(l) == "table" and l or {}) do
            if type(w) == "table" then
                local t = row(on)
                local due = num(w.tDeliv or w.t, now) + num((o.cfg or A.ECON or {}).WARN_H, 24) * 3600
                t.items[#t.items + 1] = { kind = "WARNING", sort = 2, from = fname(wb),
                    clock = "warned " .. ago(now - num(w.tDeliv or w.t, now)) .. ((due > now)
                        and (" - answer due within " .. math.max(1, math.ceil((due - now) / 3600)) .. " h") or " - its answer is overdue"),
                    ground = cause(w), demand = demand(w.demand) .. ((num(w.amount, 0) > 0) and (": " .. cr(w.amount)) or ""),
                    means = "Nothing changes yet. If the demand is not met, " .. fname(wb) .. "'s council may impose a sanction at a later sitting." }
                t.inForce, t.warn = t.inForce + 1, t.warn + 1
            end
        end
    end
    -- the record: "time|kind|by>on|words", newest first
    local hist = Z.hist or {}
    for i = #hist, 1, -1 do
        local tt, k, b, on, words = s(hist[i]):match("^([%d%.]+)|([%w_]+)|([^>]*)>([^|]*)|?(.*)$")
        if tt and s(on) ~= "" and s(b) ~= "" then   -- batch 427: "statecraft switched off" names no realm - no row for it
            local target = ANSWER[k] and b or on   -- the realm under pressure owns the line
            local t
            if not (o.shows == 2 and not by[s(target)]) then t = row(target) end   -- ONLY WHERE SOMETHING STANDS: no row for a history-only realm
            if t and #t.record < 8 then
                local said = ANSWER[k] and (fname(b) .. " " .. ANSWER[k] .. " " .. fname(on)) or (fname(b) .. " " .. (KIND_TEXT[k] or k) .. " " .. fname(on))
                t.record[#t.record + 1] = { when = ago(now - num(tt, now)), chip = KIND[k] or string.upper(k),
                    text = said .. ((s(words) ~= "") and (" - " .. wordsOf(words, fname, demand)) or "") .. "." }
            end
        end
    end
    local realms, near = {}, 0
    for _, t in pairs(by) do
        if t.inForce > 0 then
            t.chip = (t.sanc > 0) and ((num(t.tier, 1) >= 2) and "FULL SANCTION" or "TRADE SANCTION") or "WARNING"
            t.col = (t.sanc > 0) and "bad" or "warn"
            near = near + 1
        else
            t.chip, t.col = "QUIET", "dim"
        end
        t.line = (t.inForce > 0) and ((t.sanc > 0 and (t.sanc .. ((t.sanc == 1) and " sanction" or " sanctions")) or "")
            .. ((t.sanc > 0 and t.warn > 0) and ", " or "") .. (t.warn > 0 and (t.warn .. ((t.warn == 1) and " warning" or " warnings")) or "") .. " in force")
            or ((#t.record > 0) and ("nothing in force - last: " .. string.lower(t.record[1].chip) .. " " .. t.record[1].when) or "nothing in force")
        table.sort(t.items, function(a, b) return a.sort < b.sort end)
        if t.inForce > 0 or o.shows ~= 2 then realms[#realms + 1] = t end
    end
    table.sort(realms, function(a, b)
        if a.inForce ~= b.inForce then return a.inForce > b.inForce end
        return s(a.name) < s(b.name)
    end)
    -- what it means for you: who cannot buy warships from whom; whose stations may run short
    local means = {}
    for _, r in pairs(Z.sanc or {}) do
        if type(r) == "table" and num(r.untilT, 0) > now then
            means[#means + 1] = "WARSHIP TRADE: " .. fname(r.on) .. " and " .. fname(r.by) .. " cannot buy warships from each other - either"
                .. " may ask you."
            means[#means + 1] = "TRADE: no new supply runs between them - " .. fname(r.on) .. "'s stations may run short."
        end
    end
    -- your stops, newest first
    local stops = {}
    local H = (o.insp and o.insp.hist) or {}
    for i = #H, 1, -1 do
        local h = H[i]
        if type(h) == "table" then
            local tried = {}
            for a in s(h.attempts):gmatch("[^,]+") do tried[#tried + 1] = TRIED[a] or a end
            stops[#stops + 1] = { when = ago(gnow - num(h.t, gnow)),
                who = s(h.officer ~= nil and h.officer or "An officer") .. " of " .. fname(h.fac),
                found = (num(h.value, 0) > 0) and ("found goods worth " .. cr(h.value) .. ((s(h.wares) ~= "") and (" (" .. s(h.wares) .. ")") or ""))
                    or "found nothing to hold you for",
                tried = (#tried > 0) and ("you tried: " .. table.concat(tried, ", ")) or "you tried nothing",
                ruling = VERDICT[s(h.verdict)] or ((s(h.verdict) ~= "") and s(h.verdict):gsub("_", " ") or "made no ruling"),
                lied = h.lied and true or false }
            if #stops >= 6 then break end
        end
    end
    -- batch 428 (live 427): with quiet realms hidden by the setting, "no council has warned anyone yet" was false - say what is hidden
    local hidden = 0
    if o.shows == 2 then for _ in ipairs(hist) do hidden = hidden + 1 end end
    return { realms = realms, near = near, means = means, stops = stops,
             empty = ((o.shows == 2) and (hidden > 0)) and ("No realm has a warning or a sanction in force now. Realms with only a record are"
                 .. " hidden by your setting (OTHER > INTERFACE \"PRESSURE shows\").")
                 or "No realm is under pressure, and no council has warned or sanctioned anyone yet.",
             count = (near > 0) and (near .. ((near == 1) and " realm" or " realms") .. " under pressure") or "nothing in force",
             settings = "SETTINGS: ECONOMIC > STATECRAFT and INSPECTIONS govern sanctions and stops; OTHER > INTERFACE \"PRESSURE shows\" "
                 .. ((o.shows == 2) and "ONLY WHERE SOMETHING STANDS" or "ALL REALMS") .. "." }
end

-- live 1108b446: this board shared its state table with the NEWS paper (aic_press_ui.lua). ui.xml loads this file first, so after a
-- /reloadui the paper inherited { sel = nil } with no view and its first visit failed ("concatenate field 'view'"). Own key.
local ui = A._pressureUI or { sel = nil }
A._pressureUI = ui
local C = {
    cyan = { r = 79, g = 195, b = 255, a = 100 }, amber = { r = 245, g = 165, b = 36, a = 100 }, red = { r = 226, g = 96, b = 76, a = 100 },
    green = { r = 61, g = 220, b = 132, a = 100 }, grey = { r = 143, g = 182, b = 216, a = 100 }, panel = { r = 7, g = 17, b = 29, a = 100 },
    card = { r = 10, g = 26, b = 43, a = 100 }, head = { r = 13, g = 63, b = 104, a = 100 }, sel = { r = 26, g = 122, b = 194, a = 100 },
    value = { r = 226, g = 240, b = 253, a = 100 }, label = { r = 143, g = 182, b = 216, a = 100 }, soft = { r = 207, g = 230, b = 251, a = 100 },
    clear = { r = 0, g = 0, b = 0, a = 0 },
}
local TONE = { bad = C.red, warn = C.amber, dim = C.grey }

local function draw(frame, x, y, w, h)
    local hub = rawget(_G, "AIC_Hub_Menu")
    local K = hub and hub.kit
    local Helper = rawget(_G, "Helper")
    if not (K and Helper) then return end
    local SX = Helper.scaleX
    local asc = K.ascii or function(t) return tostring(t) end
    local function act(fn) return function() local ok, e = pcall(fn); if not ok then log("action failed: " .. tostring(e)) end; hub.refresh() end end
    local function tbl(cols, props)
        props.tabOrder = K.nextTab()
        props.highlightMode = props.highlightMode or "off"
        props.backgroundID, props.backgroundColor = "solid", props.backgroundColor or C.panel
        return frame:addTable(cols, props)
    end
    local function head(t, cols, title, right)
        local r = t:addRow(true, { bgColor = C.head })
        r[1]:setColSpan(right and (cols - 1) or cols):createText("  " .. asc(title), { color = C.soft, fontsize = K.font(9) })
        if right then r[cols]:createText(asc(right), { color = C.label, fontsize = K.font(7), halign = "right" }) end
    end
    local function line(t, cols, text, col, fs)
        local r = t:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(cols):createText(asc(text), { color = col or C.label, fontsize = fs or K.font(8), wordwrap = true })
    end
    local F = A.PressureFacts({ econ = A._econ, insp = A._insp, now = (GetCurTime and GetCurTime()) or 0,
        gnow = (A.GameSeconds and A.GameSeconds()) or 0, fname = function(id) return (A.FacDisplay and A.FacDisplay(nil, id, "A realm"))
            or (A.FactionName and A.FactionName(id)) or "A realm" end,
        demand = A.EconDemandText, cause = A.EconCauseOf, cfg = A.ECON, shows = tonumber(PB.shows) == 2 and 2 or 1 })
    local gap = SX(10)
    local lw = math.floor(w * 0.26)
    local cw = math.floor(w * 0.44)
    local rw = w - lw - cw - 2 * gap
    local cx, rx = x + lw + gap, x + lw + cw + 2 * gap

    local lt = tbl(3, { x = x, y = y, width = lw, maxVisibleHeight = h })
    lt:setColWidthPercent(3, 40)
    head(lt, 3, "PRESSURE", F.count)
    if #F.realms == 0 then line(lt, 3, F.empty, C.value) end
    local cur
    for _, r in ipairs(F.realms) do if r.fac == ui.sel then cur = r end end
    cur = cur or F.realms[1]
    for _, r in ipairs(F.realms) do
        local on = (cur and r.fac == cur.fac)
        local row = lt:addRow(true, { bgColor = on and C.sel or C.card })
        row[1]:setColSpan(2):createButton({ active = true, bgColor = on and C.sel or C.card, highlightColor = C.sel })
            :setText(asc(r.name), { halign = "left", fontsize = K.font(8) })
        row[1].handlers.onClick = act(function() ui.sel = r.fac end)
        row[3]:createText(asc(r.chip), { color = TONE[r.col] or C.label, fontsize = K.font(7), halign = "right" })
        line(lt, 3, "  " .. r.line, C.label, K.font(7))
    end
    if hub.keepScroll then hub.keepScroll("press_realms", lt) end

    local ct = tbl(3, { x = cx, y = y, width = cw, maxVisibleHeight = h })
    ct:setColWidthPercent(1, 24); ct:setColWidthPercent(2, 38)
    if not cur then
        head(ct, 3, "IN FORCE")
        line(ct, 3, "Nothing in force.", C.label, K.font(7))
    else
        -- live 454: "TERRAN PROTECTORATE - IN FORCE" over "Nothing stands against it now" read as a status that contradicted itself
        head(ct, 3, string.upper(cur.name) .. ((#cur.items == 0) and " - NOTHING IN FORCE" or " - IN FORCE"))
        if #cur.items == 0 then line(ct, 3, "Nothing stands against it now.", C.label, K.font(7)) end
        for _, it in ipairs(cur.items) do
            local r = ct:addRow(true, { bgColor = C.card })
            r[1]:createText(asc("  " .. it.kind), { color = (it.sort == 1) and C.red or C.amber, fontsize = K.font(7) })
            r[2]:setColSpan(2):createText(asc("from " .. it.from .. " - " .. it.clock), { color = C.value, fontsize = K.font(7) })
            line(ct, 3, "    GROUND: " .. it.ground, C.label, K.font(7))
            line(ct, 3, "    DEMAND: " .. it.demand, C.label, K.font(7))
            line(ct, 3, "    IT MEANS: " .. it.means, C.grey, K.font(7))
        end
        head(ct, 3, "THE RECORD")
        if #cur.record == 0 then line(ct, 3, "  Nothing on record.", C.label, K.font(7)) end
        for _, e in ipairs(cur.record) do
            local r = ct:addRow(true, { bgColor = C.card })
            r[1]:createText(asc("  " .. e.when), { color = C.value, fontsize = K.font(7) })
            r[2]:createText(asc(e.chip), { color = C.cyan, fontsize = K.font(7) })
            r[3]:createText(asc(e.text), { color = C.label, fontsize = K.font(7), wordwrap = true })
        end
    end
    if hub.keepScroll then hub.keepScroll("press_force", ct) end

    local rt = tbl(1, { x = rx, y = y, width = rw, maxVisibleHeight = h })
    head(rt, 1, "WHAT IT MEANS FOR YOU")
    if #F.means == 0 then line(rt, 1, "Nothing: no sanction stands.", C.label, K.font(7)) end
    for _, m in ipairs(F.means) do line(rt, 1, "- " .. m, C.label, K.font(7)) end
    head(rt, 1, "YOUR STOPS")
    if #F.stops == 0 then line(rt, 1, "No patrol has held you over contraband.", C.label, K.font(7)) end
    for _, st in ipairs(F.stops) do
        line(rt, 1, st.when .. " - " .. st.who .. ": " .. st.ruling .. ".", C.value, K.font(7))
        line(rt, 1, "    " .. st.found .. "; " .. st.tried .. "." .. (st.lied and " Your story was caught out." or ""), C.label, K.font(7))
    end
    line(rt, 1, F.settings, C.grey, K.font(7))
    if hub.keepScroll then hub.keepScroll("press_you", rt) end
end

A.PressureBoardDraw = draw
A.ACCT_VIEWS = A.ACCT_VIEWS or {}
A.ACCT_VIEWS.PRESSURE = { label = "PRESSURE", order = 50, draw = draw }
log("aic_pressure_boardui.lua loaded")
