-- aic_people_boardui.lua - UI-CANVAS-17 INFLUENCE > THE PEOPLE (the "AiLive UI - Every Screen" canvas, People artboard; approved by Ken
-- 2026-11-12 "I approve your recommendations keep it documented and build it out"). A VIEW: it reads what aic_patronage.lua and
-- aic_rumours.lua already hold and changes nothing.
--   LEFT    every realm whose people have an opinion of you, set beside what they think of their own crown
--   CENTRE  one realm: THEIR PEOPLE ON YOU and ON THEIR CROWN with the reasons on record, WHAT THEIR COUNCIL HEARS (only when you
--           outshine its government), WHAT THEY DEMAND OF YOU and whether you kept it
--   RIGHT   YOUR GIFTS, HOW THE PEOPLE ARE WON, where its settings are
-- No button decides anything: gifts are offered in conversation, demands are answered by what you do.
-- SETTINGS that govern it: SOCIAL > WORLD "Gifts to other realms' people", "Largest gift", "A gift's goodwill" (GIFT-FADE-1), "How
-- rulers read a popular commander"; POLITICAL > DIPLOMACY "Rulers make demands of you", "Time to meet a demand". Gate: tools/peopleboardgate_test.py.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][PEOPLEBOARD] " .. tostring(m)) end end
local function s(x) return tostring(x == nil and "" or x) end

A._peopleUI = A._peopleUI or { sel = nil }   -- this board's own state key (never shared with another board)
local NOT_REALM = { player = true, xenon = true, khaak = true }

local function signed(n) return string.format("%+d", math.floor((tonumber(n) or 0) + 0.5)) end
local function ago(secs)
    secs = math.max(0, tonumber(secs) or 0)
    if secs < 3600 then return math.max(1, math.floor(secs / 60)) .. " min ago" end
    if secs < 86400 then return math.floor(secs / 3600) .. " h ago" end
    local d = math.floor(secs / 86400)
    return d .. ((d == 1) and " day ago" or " days ago")
end
local function credits(n)
    local str = tostring(math.floor((tonumber(n) or 0) + 0.5))
    return str:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "") .. " Cr"
end

-- pure: the board's whole picture from the stores. inp = { now, outshine, realms = { { fac, name, you, youWhy, crown, crownWhy } },
-- gifts = A._patron.gifts, demands = A._patron.demands, kinds = A.DEMAND_KINDS }. Only what is on record is said.
function A.PeopleBoardFacts(inp)
    inp = type(inp) == "table" and inp or {}
    local now, line = tonumber(inp.now) or 0, tonumber(inp.outshine) or 20
    local gifts = type(inp.gifts) == "table" and inp.gifts or {}
    local demands = type(inp.demands) == "table" and inp.demands or {}
    local kinds = type(inp.kinds) == "table" and inp.kinds or {}
    local week = now - 7 * 86400
    local out = { realms = {}, gifts = {}, outshone = 0 }
    for _, r in ipairs(type(inp.realms) == "table" and inp.realms or {}) do
        local fac = s(r.fac)
        local you = math.floor((tonumber(r.you) or 0) + 0.5)
        local crown = tonumber(r.crown)
        local gw, gn, glist = 0, 0, {}
        for i = #gifts, 1, -1 do
            local g = gifts[i]
            if type(g) == "table" and s(g.fac) == fac and (tonumber(g.t) or 0) >= week then
                gw, gn = gw + (tonumber(g.amt) or 0), gn + 1
                glist[#glist + 1] = "you gave them " .. credits(g.amt) .. ((s(g.why) ~= "") and (" " .. s(g.why)) or "") .. " (" .. ago(now - (tonumber(g.t) or now)) .. ")"
            end
        end
        local dl, open = {}, 0
        for i = #demands, 1, -1 do
            local d = demands[i]
            if type(d) == "table" and s(d.fac) == fac then
                local k = kinds[s(d.kind)]
                local what = (type(k) == "table" and s(k.you) ~= "") and s(k.you) or s(d.kind)
                what = what:sub(1, 1):upper() .. what:sub(2) .. "."
                local chip, tone
                if d.state == "OPEN" then
                    open = open + 1
                    chip, tone = "OPEN - " .. math.max(0, math.floor(((tonumber(d.due) or now) - now) / 3600)) .. " h", "warn"
                elseif d.state == "MET" then chip, tone = "KEPT", "good"
                else chip, tone = "DEFIED", "bad" end
                -- 620 (live 2026-11-13: "He kept to it until the time you gave ran out"): the outcome is kept in the ruler's words
                -- (aic_patronage.lua: he = the commander, you = the ruler); the commander reads it in his own
                local how = s(d.how)
                if how == "he kept to it until the time you gave ran out" then how = "you kept to it until its time ran out"
                else how = how:gsub("^he ", "you "):gsub("^his ", "your ") end
                dl[#dl + 1] = { when = ago(now - (tonumber(d.t) or now)), chip = chip, tone = tone,
                    text = what .. ((how ~= "") and (" " .. how:sub(1, 1):upper() .. how:sub(2) .. ".") or "") }
            end
        end
        if you ~= 0 or gn > 0 or #dl > 0 then
            local shines = crown ~= nil and you >= line and you > crown
            if shines then out.outshone = out.outshone + 1 end
            local chip, tone = "EVEN", "dim"
            if shines then chip, tone = "LOVE YOU MORE", "warn"
            elseif you < 0 then chip, tone = "COLD TO YOU", "bad"
            elseif crown ~= nil and crown > you then chip, tone = "CROWN HIGHER", "good" end
            local youWhy = {}
            if s(r.youWhy) ~= "" then youWhy[#youWhy + 1] = s(r.youWhy) end
            for _, g in ipairs(glist) do youWhy[#youWhy + 1] = g end
            local crownWhy = {}
            for _, w in ipairs(type(r.crownWhy) == "table" and r.crownWhy or {}) do crownWhy[#crownWhy + 1] = s(w) end
            local hears
            if shines then
                hears = "Their council hears that its people now speak more warmly of you (" .. signed(you) .. ") than of their own government ("
                    .. signed(crown) .. ((#crownWhy > 0) and (": " .. table.concat(crownWhy, "; ")) or "") .. ")."
                    .. ((gn > 0) and (" You have given their people " .. credits(gw) .. " in " .. gn .. ((gn == 1) and " gift" or " gifts") .. " this week.") or "")
                    .. " What that means is their ruler's to decide."
            elseif crown == nil then
                hears = "Nothing is known of how their people see their own government yet."
            elseif you < line then   -- 620 (live: "you do not outshine its government (+0 against -100)"): say which bar is not met
                hears = "Nothing about you: their people are not yet warm to you (" .. signed(you) .. "; it takes " .. signed(line) .. ")."
            else
                hears = "Nothing about you: their people still think more of their own government (" .. signed(crown) .. ") than of you ("
                    .. signed(you) .. ")."
            end
            out.realms[#out.realms + 1] = { fac = fac, name = s(r.name), you = you, crown = crown, chip = chip, tone = tone, shines = shines,
                line = "on you " .. signed(you) .. ((crown ~= nil) and (" - their crown " .. signed(crown)) or "")
                    .. ((gn > 0) and (" - " .. gn .. ((gn == 1) and " gift" or " gifts") .. " this week") or "")
                    .. ((open > 0) and (" - " .. open .. ((open == 1) and " demand open" or " demands open")) or ""),
                youChip = (you >= line) and "WARM" or ((you < 0) and "COLD" or "MILD"),
                -- 620 (live: a crown at -100 wore STANDS): how their people see it, in the words used for you
                crownChip = shines and "OUTSHONE" or ((crown == nil) and "" or ((crown >= line) and "WARM" or ((crown < 0) and "COLD" or "MILD"))),
                youWhy = youWhy, crownWhy = crownWhy, hears = hears, demands = dl }
        end
    end
    table.sort(out.realms, function(a, b) if a.you ~= b.you then return a.you > b.you end return a.name < b.name end)
    local tot = 0
    for i = #gifts, 1, -1 do
        local g = gifts[i]
        if type(g) == "table" then
            if (tonumber(g.t) or 0) >= week then tot = tot + (tonumber(g.amt) or 0) end
            if #out.gifts < 8 then
                out.gifts[#out.gifts + 1] = { when = ago(now - (tonumber(g.t) or now)), amt = credits(g.amt),
                    what = s(g.name) .. ((s(g.name) ~= "" and s(g.why) ~= "") and " - " or "") .. s(g.why),   -- the name is the caller's (never a raw id, #85)
                    fade = (A.GiftFadeText and A.GiftFadeText(g, now)) or "" }   -- GIFT-FADE-1: worth when given, now, and when it is gone
            end
        end
    end
    out.giftSum = credits(tot) .. " this week"
    out.count = #out.realms .. ((#out.realms == 1) and " realm" or " realms") .. " - you outshine " .. out.outshone .. ((out.outshone == 1) and " crown" or " crowns")
    return out
end

-- GIFT-FADE-1: the first rule follows SETTINGS > SOCIAL > WORLD "A gift's goodwill" (A.PATRON.lasting)
A.PEOPLE_BOARD_GIFT_RULE = {
    [1] = "- A gift reaches their people, not their crown's plans: it warms what they say of you; most of that fades in a few days, a quarter of it lasts (at most +5 with one realm).",
    [0] = "- A gift reaches their people, not their crown's plans: it warms what they say of you, then fades unless you give them new reasons.",
}
A.PEOPLE_BOARD_RULES = {
    "- A gift reaches their people, not their crown's plans: it warms what they say of you, then fades unless you give them new reasons.",
    "- Their crown is judged on what it has really done: peace or a war dragging on, losing or winning, sectors lost, stations short.",
    "- When they speak more warmly of you than of their own government (you at +20 or more), its council hears it at its next sitting.",
    "- Its ruler decides what you are: someone to court, a danger to answer with a demand or a summons, or a name to tarnish with a story.",
    "- A demand can be kept or defied. A defiance presses their council to sit; what follows is theirs.",
}
A.PEOPLE_BOARD_SETTINGS = "SETTINGS > SOCIAL > WORLD: gifts to other realms' people, the largest gift, a gift's goodwill, how rulers read a popular commander."
    .. " SETTINGS > POLITICAL > DIPLOMACY: rulers' demands, the time to meet one."

local C = {
    amber = { r = 245, g = 165, b = 36, a = 100 }, red = { r = 226, g = 96, b = 76, a = 100 }, cyan = { r = 79, g = 195, b = 255, a = 100 },
    green = { r = 61, g = 220, b = 132, a = 100 }, grey = { r = 143, g = 182, b = 216, a = 100 }, panel = { r = 7, g = 17, b = 29, a = 100 },
    card = { r = 10, g = 26, b = 43, a = 100 }, head = { r = 13, g = 63, b = 104, a = 100 }, sel = { r = 26, g = 122, b = 194, a = 100 },
    value = { r = 226, g = 240, b = 253, a = 100 }, label = { r = 143, g = 182, b = 216, a = 100 }, soft = { r = 207, g = 230, b = 251, a = 100 },
    track = { r = 14, g = 34, b = 54, a = 100 }, clear = { r = 0, g = 0, b = 0, a = 0 },
}
local TONE = { good = C.green, bad = C.red, warn = C.amber, dim = C.grey }
-- a realm as the player reads it: its census name, else the game's name for it - never the raw id (#85)
local function realmName(fac, pic)
    local nm = (type(pic) == "table") and pic.name or nil
    if A.FacDisplay then return s(A.FacDisplay(nm, fac, "A realm")) end
    return (s(nm) ~= "") and s(nm) or "A realm"
end

-- the stores, read (never waited on): every realm with a census picture, the commander's standing faded to now, its crown's
local function gather()
    local now = (GetCurTime and tonumber(GetCurTime())) or 0
    local realms = {}
    for fac, pic in pairs(type(A._strat) == "table" and A._strat or {}) do
        if type(pic) == "table" and not NOT_REALM[fac] then
            local you = (A.CommanderStanding and A.CommanderStanding(fac, now)) or 0
            local crown, why
            if A.CrownStanding then crown, why = A.CrownStanding(pic) end
            local rec = A._opinion and A._opinion.m and A._opinion.m[fac] and A._opinion.m[fac].player
            realms[#realms + 1] = { fac = fac, name = realmName(fac, pic), you = you, youWhy = (type(rec) == "table") and rec.why or "", crown = crown, crownWhy = why }
        end
    end
    local gifts = {}
    for _, g in ipairs((type(A._patron) == "table" and type(A._patron.gifts) == "table") and A._patron.gifts or {}) do
        gifts[#gifts + 1] = { fac = g.fac, amt = g.amt, why = g.why, t = g.t, w = g.w, k = g.k, name = realmName(g.fac, A._strat and A._strat[g.fac]) }
    end
    return { now = now, outshine = A.PATRON_K and A.PATRON_K.outshine or 20, realms = realms, gifts = gifts,
        demands = (type(A._patron) == "table" and A._patron.demands) or {}, kinds = A.DEMAND_KINDS or {} }
end

local function draw(frame, x, y, w, h)
    local hub = rawget(_G, "AIC_Hub_Menu")
    local K = hub and hub.kit
    local Helper = rawget(_G, "Helper")
    if not (K and Helper) then return end
    local SX, SY = Helper.scaleX, Helper.scaleY
    local asc = K.ascii or function(t) return tostring(t) end
    local ui = A._peopleUI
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
    local F = A.PeopleBoardFacts(gather())
    local gap = SX(10)
    local lw = math.floor(w * 0.27)
    local rw = math.floor(w * 0.25)
    local cw = w - lw - rw - 2 * gap
    local cx, rx = x + lw + gap, x + lw + cw + 2 * gap

    -- ================================================================ LEFT: every realm whose people have an opinion of you
    local lt = tbl(2, { x = x, y = y, width = lw, maxVisibleHeight = h })
    lt:setColWidthPercent(2, 38)
    head(lt, 2, "THE PEOPLE", F.count)
    if #F.realms == 0 then line(lt, 2, "  No realm's people speak of you yet.", C.label, K.font(8)) end
    local cur
    for _, r in ipairs(F.realms) do
        if ui.sel == nil then ui.sel = r.fac end
        local on = (ui.sel == r.fac)
        if on then cur = r end
        local row = lt:addRow(true, { bgColor = on and C.card or C.clear })
        row[1]:createButton({ active = true, bgColor = on and C.sel or C.head, highlightColor = C.sel }):setText(asc("  " .. r.name), { halign = "left", fontsize = K.font(8) })
        row[1].handlers.onClick = act(function() ui.sel = r.fac end)
        row[2]:createText(asc(r.chip), { color = TONE[r.tone] or C.grey, fontsize = K.font(7), halign = "center" })
        line(lt, 2, "  " .. r.line, C.label, K.font(7))
    end
    if not cur then cur = F.realms[1]; if cur then ui.sel = cur.fac end end
    if hub.keepScroll then hub.keepScroll("people_list", lt) end

    -- ================================================================ CENTRE: one realm
    local ct = tbl(3, { x = cx, y = y, width = cw, maxVisibleHeight = h })
    ct:setColWidthPercent(1, 16); ct:setColWidthPercent(3, 18)
    if not cur then
        head(ct, 3, "THE PEOPLE")
        line(ct, 3, "  Their opinion of you comes from what you have really done for them: a gift to their people, a deed they heard of, a story traced back to you.", C.label, K.font(8))
    else
        head(ct, 3, string.upper(cur.name))
        local _Cm = rawget(_G, "Color")
        local function side(title, v, chip, tone, why, none)
            local r = ct:addRow(true, { bgColor = C.card })
            r[1]:setColSpan(2):createText(asc("  " .. title .. "   " .. ((v ~= nil) and signed(v) or "not known")), { color = C.value, fontsize = K.font(9) })
            r[3]:createText(asc(chip), { color = tone, fontsize = K.font(7), halign = "right" })
            if v ~= nil then
                local pct = math.floor((math.max(-100, math.min(100, v)) + 100) / 2)
                local br = ct:addRow(true, { bgColor = C.clear })
                br[1]:setColSpan(3):createStatusBar({ current = pct, start = pct, max = 100, valueColor = tone,
                    markerColor = _Cm and _Cm["statusbar_marker_hidden"], cellBGColor = C.track, width = math.max(1, cw), height = SY(4), scaling = false })
            end
            if #why == 0 then line(ct, 3, "  " .. none, C.label, K.font(7)) end
            for _, t in ipairs(why) do line(ct, 3, "  - " .. t, C.soft, K.font(7)) end
        end
        side("THEIR PEOPLE ON YOU", cur.you, cur.youChip, (cur.you >= 20) and C.green or ((cur.you < 0) and C.red or C.amber), cur.youWhy, "Nothing on record.")
        side("THEIR PEOPLE ON THEIR CROWN", cur.crown, cur.crownChip, cur.shines and C.amber or C.grey, cur.crownWhy, "Nothing on record.")
        head(ct, 3, "WHAT THEIR COUNCIL HEARS")
        line(ct, 3, "  " .. cur.hears, C.value, K.font(8))
        head(ct, 3, "WHAT THEY DEMAND OF YOU")
        if #cur.demands == 0 then line(ct, 3, "  Their council has demanded nothing of you.", C.label, K.font(8)) end
        for _, d in ipairs(cur.demands) do
            local r = ct:addRow(true, { bgColor = C.card })
            r[1]:createText(asc("  " .. d.when), { color = C.label, fontsize = K.font(7) })
            r[2]:createText(asc(d.text), { color = C.value, fontsize = K.font(7), wordwrap = true })
            r[3]:createText(asc(d.chip), { color = TONE[d.tone] or C.grey, fontsize = K.font(7), halign = "right" })
        end
    end
    if hub.keepScroll then hub.keepScroll("people_one", ct) end

    -- ================================================================ RIGHT: your gifts, how the people are won, its settings
    local rt = tbl(2, { x = rx, y = y, width = rw, maxVisibleHeight = h })
    rt:setColWidthPercent(1, 30)
    head(rt, 2, "YOUR GIFTS", F.giftSum)
    if #F.gifts == 0 then line(rt, 2, "  None.", C.label, K.font(7)) end
    for _, g in ipairs(F.gifts) do
        local r = rt:addRow(true, { bgColor = C.clear })
        r[1]:createText(asc("  " .. g.when), { color = C.label, fontsize = K.font(7) })
        r[2]:createText(asc(g.amt .. " - " .. g.what), { color = C.value, fontsize = K.font(7), wordwrap = true })
        if s(g.fade) ~= "" then   -- GIFT-FADE-1
            local r2 = rt:addRow(true, { bgColor = C.clear })
            r2[2]:createText(asc(g.fade), { color = C.grey, fontsize = K.font(7), wordwrap = true })
        end
    end
    head(rt, 2, "HOW THE PEOPLE ARE WON")
    local lastMode = (tonumber((A.PATRON or {}).lasting) == 0) and 0 or 1
    for i, t in ipairs(A.PEOPLE_BOARD_RULES) do line(rt, 2, (i == 1 and A.PEOPLE_BOARD_GIFT_RULE[lastMode]) or t, C.soft, K.font(7)) end
    line(rt, 2, A.PEOPLE_BOARD_SETTINGS, C.grey, K.font(7))
    if hub.keepScroll then hub.keepScroll("people_how", rt) end
end

A.PeopleBoardDraw = draw
log("aic_people_boardui.lua loaded")
