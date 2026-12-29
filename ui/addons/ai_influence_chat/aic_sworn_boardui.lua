-- aic_sworn_boardui.lua - UI-CANVAS-16 POWER > SWORN TO YOU (Ken approved 2026-11-08; "AiLive UI - Every Screen" v81, Sworn).
-- Each realm sworn to you: its three estates (aic_estates.lua #813; Ken 2026-10-25 "a vassal faction should still be able to
-- think for itself"), its tension against the revolt line, what moved it over the last ticks, and what you can really do.
-- Read only: A._vassals (the estates, persisted by MD), A._strat (census pictures - its wars), A._estHist (the last ticks,
-- written by aic_estates.lua, this session only) and the existing requests (aic_assoc.lua A.AssocSuzerainRequest; the release
-- behind CONFIRM exactly as POWER's overview does it). No model call, no new state.
-- SETTINGS: POLITICAL > VASSALS "Estates revolt at tension" (75*, 50-95 or OFF) moves the drawn line; OFF = no line, only its
-- council can renounce. Who reads it: the player, deciding whether to protect a realm, ask less of it or bring it peace before
-- it rises. The CORPS method: 4 tables + the hub's 2 + the strip = 7 of the engine's 21. ASCII only in every literal.

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(m) if DebugError then DebugError("[AICHAT][SWORN] " .. tostring(m)) end end
local function s(x) return tostring(x == nil and "" or x) end
local function num(x, d) local n = tonumber(x); if n == nil then return d end; return n end
-- 58.25 -> "58.3", 22 -> "22"
local function n1(v) v = math.floor((tonumber(v) or 0) * 10 + 0.5) / 10; return (v == math.floor(v)) and string.format("%d", v) or string.format("%.1f", v) end
-- a per-tick change as the canvas writes it: "+0.5", "-0.75", "0"
local function sign(v)
    v = tonumber(v) or 0
    if math.abs(v) < 0.005 then return "0" end
    local t = string.format("%.2f", math.abs(v)):gsub("0+$", ""):gsub("%.$", "")
    return (v > 0 and "+" or "-") .. t
end
local function ago(hours)
    local t = (A.TimeAgo and A.TimeAgo(hours)) or ""
    return (t ~= "") and t or "earlier"
end

-- pure: every realm sworn to the player, as the board shows it. o = { vassals, strat, hist, est, now (seconds), name(v, pic),
-- suzreq(v) } -> { realms = { ... }, near = n }. Nothing is guessed: a realm with no census picture yet says its war is unknown.
function A.SwornFacts(o)
    o = o or {}
    local E = o.est or A.ESTATES or {}
    local R, RT = num(E.REVOLT, 75), num(E.REVOLT_TICKS, 2)
    local SOC, MIL = num(E.SOC_DISAPPROVES, 25), num(E.MIL_DISAPPROVES, 50)
    local BURDEN, WU, WP = num(E.BURDEN, 0.25), num(E.WAR_UNPROTECTED, -0.75), num(E.WAR_PROTECTED, 0.5)
    local PEACE, REST = num(E.PEACE, 0.5), num(E.REST, 60)
    local LU, LP, DECAY = num(E.LOSS_UNPROTECTED, 4), num(E.LOSS_PROTECTED, 1), num(E.MIL_DECAY, 2)
    local now = num(o.now, 0)
    local list, near = {}, 0
    for v, e in pairs(o.vassals or {}) do
        if type(e) == "table" and s(e.s) == "player" then
            local pic = o.strat and o.strat[v] or nil
            local hap, mil = num(e.hap, 50), num(e.mil, 0)
            local tension = math.floor(0.5 * (100 - hap) + 0.5 * mil + 0.5)
            local trib, guard, hot = num(e.trib, 5), num(e.guard, 0), num(e.hot, 0)
            local wars = (pic and A.EstateWars) and A.EstateWars(pic) or nil
            local r = { fac = v, name = (o.name and o.name(v, pic)) or "A sworn realm", hap = hap, mil = mil, tension = tension,
                        trib = trib, guard = guard, hot = hot, wars = wars, revolt = R }
            if R > 0 and (tension >= R - 10 or hot > 0) then r.chip, r.col = "NEAR REVOLT", "bad"; near = near + 1
            elseif hap < SOC or mil >= MIL or (R > 0 and tension >= R * 0.6) then r.chip, r.col = "UNEASY", "warn"
            else r.chip, r.col = "CALM", "good" end
            r.line = "loyalty " .. n1(hap) .. " - grievance " .. n1(mil) .. " - tension " .. tension
                .. ((R > 0) and (" of " .. R) or " (no revolt line)") .. ((hot > 0) and (" - over the line " .. hot .. " of " .. RT .. " ticks") or "")
            local word = (trib <= 3) and "light" or ((trib <= 5) and "moderate" or "heavy")
            r.sworn = (e.ageH ~= nil) and ago(num(e.ageH, 0)) or "on record"
            r.tribute = trib .. "% (" .. word .. ")"
            r.protection = (guard > 0) and (guard .. " of your warships in its home") or "none of your warships in its home"
            r.sub = "sworn " .. r.sworn .. " - tribute " .. r.tribute .. " - your warships in its home: " .. ((guard > 0) and guard or "none")
            -- the people, from what moves them now (aic_estates.lua EstatesStep's own rules)
            local w = {}
            if trib > 3 then
                w[#w + 1] = "Tribute at " .. trib .. "% costs it " .. sign((trib - 3) * BURDEN):sub(2) .. " loyalty a tick (" .. (trib - 3)
                    .. " points above 3 x " .. sign(BURDEN):sub(2) .. ")."
            else
                w[#w + 1] = "Tribute at " .. trib .. "% costs it nothing extra."
            end
            if wars == nil then
                w[#w + 1] = "Whether it is at war is not known until the next census."
            elseif wars > 0 then
                w[#w + 1] = (guard > 0) and ("At war, and your warships stand in its home: " .. sign(WP) .. " a tick.")
                    or ("At war with no warship of yours in its home: " .. sign(WU) .. " a tick.")
            elseif hap < REST then
                w[#w + 1] = "At peace, it settles toward " .. REST .. " (" .. sign(PEACE) .. " a tick)."
            elseif hap > REST then
                w[#w + 1] = "At peace, it eases back toward " .. REST .. " (" .. sign(-PEACE / 2) .. " a tick)."
            else
                w[#w + 1] = "At peace and settled at " .. REST .. "."
            end
            r.hapWhy = table.concat(w, " ")
            r.hapChip = (hap < SOC) and "DISAPPROVE" or "LOYAL"
            r.milChip = (mil >= MIL) and "DISAPPROVE" or ((mil > 0) and "GRUMBLING" or "CONTENT")
            r.milWhy = ((mil >= MIL) and ("Over " .. MIL .. ": its captains disapprove. ") or "")
                .. "Each ship it loses at war adds " .. LU .. " with no warship of yours in its home, " .. LP .. " with one; otherwise the"
                .. " grievance fades by " .. DECAY .. " a tick."
            if hap < SOC and mil >= MIL then
                r.council, r.councilChip = "Pressed to sit", "PRESSED"
                r.councilWhy = "Its people and its captains both disapprove, so its council is pressed to sit with that as its reason - it may"
                    .. " renounce the oath."
            else
                r.council, r.councilChip = "Holds", "HOLDS"
                r.councilWhy = "Only its council may renounce the oath in peace, and nothing about its estates presses it to sit now."
            end
            r.tensionWhy = "Half the people's disloyalty (" .. n1(100 - hap) .. " / 2 = " .. n1((100 - hap) / 2) .. ") plus half the captains'"
                .. " grievance (" .. n1(mil) .. " / 2 = " .. n1(mil / 2) .. ")."
                .. ((R > 0) and (" At " .. R .. " or above for " .. RT .. " ticks running the realm REVOLTS - the oath broken by force,"
                    .. " whatever its council would choose." .. ((hot > 0) and (" Over the line now: " .. hot .. " of " .. RT .. ".") or ""))
                    or " Revolt is OFF in SETTINGS: it never rises by force; only its council can renounce.")
            -- what moved it: the last ticks aic_estates.lua saw this session, newest first
            r.ticks = {}
            for _, t in ipairs((o.hist and o.hist[s(v)]) or {}) do
                local why = s(t.why)
                why = (why == "") and "At peace: loyalty settles toward " .. REST .. ", the grievance fades." or (why:sub(1, 1):upper() .. why:sub(2) .. ".")
                r.ticks[#r.ticks + 1] = { when = ago((now - num(t.t, now)) / 3600), h = "people " .. sign(t.d), m = "capt " .. sign(t.dm),
                                          hBad = num(t.d, 0) < 0, mBad = num(t.dm, 0) > 0, why = why }
            end
            -- a request already standing: the council decides; no second press
            local req = o.suzreq and o.suzreq(v) or nil
            if type(req) == "table" then
                r.standing = "Your " .. ((req.kind == "call") and "call to arms" or "counsel of peace") .. " stands - asked "
                    .. ago((now - num(req.t, now)) / 3600) .. "; its council decides."
            end
            r.asks = (req == nil)
            r.oath = { { "SWORN", r.sworn }, { "TRIBUTE", r.tribute .. ", from what it holds" }, { "PROTECTION", r.protection },
                       { "IT KEEPS", "its sectors and stations - the oath binds its policy, not its property" },
                       { "IT ENDS", "by your release (CONFIRM), by its council renouncing it in peace" .. ((R > 0) and ", or by revolt" or "") } }
            list[#list + 1] = r
        end
    end
    table.sort(list, function(a, b) if a.tension ~= b.tension then return a.tension > b.tension end return s(a.name) < s(b.name) end)
    return { realms = list, near = near, revolt = R,
             levers = {
                 "Protect it: station your warships in its home. At war, a protected realm's people gain loyalty (" .. sign(WP)
                     .. " a tick) instead of losing it (" .. sign(WU) .. "), and its captains lose ships with you beside them, not alone.",
                 "Ask less: every tribute point above 3% costs its people " .. sign(BURDEN):sub(2) .. " loyalty a tick. Tribute is set in"
                     .. " the oath's terms.",
                 "Bring peace: in peace loyalty settles toward " .. REST .. " and the grievance fades. COUNSEL PEACE asks its council - it"
                     .. " decides.",
                 "You cannot order its mood. Calls to arms and counsel go to its council, which may refuse." },
             settings = "SETTINGS: POLITICAL > VASSALS - Estates revolt at tension " .. ((R > 0) and tostring(R) or "OFF")
                 .. " (the line and the REVOLT mark follow it)." }
end

local ui = A._swornUI or { sel = nil }
A._swornUI = ui

local C = {
    cyan = { r = 79, g = 195, b = 255, a = 100 }, amber = { r = 245, g = 165, b = 36, a = 100 }, red = { r = 226, g = 96, b = 76, a = 100 },
    green = { r = 61, g = 220, b = 132, a = 100 }, grey = { r = 143, g = 182, b = 216, a = 100 }, panel = { r = 7, g = 17, b = 29, a = 100 },
    card = { r = 10, g = 26, b = 43, a = 100 }, head = { r = 13, g = 63, b = 104, a = 100 }, track = { r = 14, g = 34, b = 54, a = 100 },
    sel = { r = 26, g = 122, b = 194, a = 100 }, value = { r = 226, g = 240, b = 253, a = 100 },
    label = { r = 143, g = 182, b = 216, a = 100 }, soft = { r = 207, g = 230, b = 251, a = 100 }, clear = { r = 0, g = 0, b = 0, a = 0 },
}
local TONE = { good = C.green, warn = C.amber, bad = C.red }

local function draw(frame, x, y, w, h)
    local hub = rawget(_G, "AIC_Hub_Menu")
    local K = hub and hub.kit
    local Helper = rawget(_G, "Helper")
    if not (K and Helper) then return end
    local SX, SY = Helper.scaleX, Helper.scaleY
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
        return r
    end
    local function line(t, cols, text, col, fs)
        local r = t:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(cols):createText(asc(text), { color = col or C.label, fontsize = fs or K.font(8), wordwrap = true })
        return r
    end
    local function bar(t, cols, pct, col, width)
        local r = t:addRow(true, { bgColor = C.clear })
        local _Cm = rawget(_G, "Color")
        r[1]:setColSpan(cols):createStatusBar({ current = math.max(0, math.min(100, pct)), start = math.max(0, math.min(100, pct)), max = 100,
            valueColor = col, markerColor = _Cm and _Cm["statusbar_marker_hidden"], cellBGColor = C.track,
            width = math.max(1, math.floor(width)), height = SY(5), scaling = false })
    end

    local now = (GetCurTime and GetCurTime()) or 0
    local F = A.SwornFacts({ vassals = A._vassals, strat = A._strat, hist = A._estHist, est = A.ESTATES, now = now,
        name = function(v, pic) return (A.FacDisplay and A.FacDisplay(pic and pic.name, v, "A sworn realm")) or (pic and pic.name) or "A sworn realm" end,
        suzreq = function(v) return A.AssocSuzReq and A.AssocSuzReq(A._stratSt, v, now) or nil end })
    local gap = SX(10)
    local lw = math.floor(w * 0.28)
    local cw = math.floor(w * 0.42)
    local rw = w - lw - cw - 2 * gap
    local cx, rx = x + lw + gap, x + lw + cw + 2 * gap

    -- ---------------------------------------------------------------- left: the realms sworn to you
    local lt = tbl(3, { x = x, y = y, width = lw, maxVisibleHeight = h })
    lt:setColWidthPercent(3, 34)
    head(lt, 3, "SWORN TO YOU", #F.realms .. ((#F.realms == 1) and " realm" or " realms") .. ((F.near > 0) and (" - " .. F.near .. " near revolt") or ""))
    if #F.realms == 0 then
        line(lt, 3, "No realm is sworn to you.", C.value)
    end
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
        bar(lt, 3, r.tension, (r.tension >= ((r.revolt > 0) and (r.revolt - 15) or 60)) and C.red or C.amber, lw)
    end
    if hub.keepScroll then hub.keepScroll("sworn_realms", lt) end
    if not cur then return end

    -- ---------------------------------------------------------------- centre: its estates, tension, what moved it
    local hE = math.floor(h * 0.62)
    local et = tbl(4, { x = cx, y = y, width = cw, maxVisibleHeight = hE })
    et:setColWidthPercent(1, 30); et:setColWidthPercent(2, 30); et:setColWidthPercent(3, 20)
    head(et, 4, string.upper(cur.name))
    line(et, 4, cur.sub, C.soft, K.font(7))
    local function estate(label, value, chip, chipBad, pct, mark, why)
        local r = et:addRow(true, { bgColor = C.card })
        r[1]:createText(asc("  " .. label), { color = C.value, fontsize = K.font(8) })
        r[2]:createText(asc(value), { color = C.value, fontsize = K.font(8) })
        r[3]:setColSpan(2):createText(asc(chip), { color = chipBad and C.red or C.green, fontsize = K.font(7), halign = "right" })
        if pct then bar(et, 4, pct, chipBad and C.red or C.green, cw) end
        if mark then line(et, 4, "    " .. mark, C.grey, K.font(7)) end
        line(et, 4, "    " .. why, C.label, K.font(7))
    end
    local E = A.ESTATES or {}
    estate("THE PEOPLE", n1(cur.hap) .. " / 100", cur.hapChip, cur.hapChip == "DISAPPROVE", cur.hap,
        "loyalty to the oath - under " .. num(E.SOC_DISAPPROVES, 25) .. " they disapprove", cur.hapWhy)
    estate("THE CAPTAINS", n1(cur.mil) .. " / 100", cur.milChip, cur.milChip == "DISAPPROVE", cur.mil,
        "grievance - over " .. num(E.MIL_DISAPPROVES, 50) .. " they disapprove", cur.milWhy)
    estate("THE COUNCIL", cur.council, cur.councilChip, cur.councilChip == "PRESSED", nil,
        "the leaders - only they may renounce the oath in peace", cur.councilWhy)
    local tr = et:addRow(true, { bgColor = C.head })
    tr[1]:setColSpan(2):createText("  TENSION", { color = C.soft, fontsize = K.font(9) })
    tr[3]:setColSpan(2):createText(asc(cur.tension .. ((cur.revolt > 0) and ("  REVOLT " .. cur.revolt) or "  NO REVOLT LINE")),
        { color = (cur.col == "bad") and C.red or C.value, fontsize = K.font(8), halign = "right" })
    line(et, 4, "half the people's disloyalty + half the captains' grievance", C.grey, K.font(7))
    bar(et, 4, cur.tension, (cur.col == "bad") and C.red or C.amber, cw)
    line(et, 4, cur.tensionWhy, C.label, K.font(7))
    if hub.keepScroll then hub.keepScroll("sworn_estates", et) end

    local tk = tbl(3, { x = cx, y = y + hE + gap, width = cw, maxVisibleHeight = h - hE - gap })
    tk:setColWidthPercent(1, 30); tk:setColWidthPercent(2, 35)
    head(tk, 3, "WHAT MOVED IT - THE LAST TICKS")
    if #cur.ticks == 0 then
        line(tk, 3, "  No tick seen since the game loaded. Its estates are judged at each politics tick, and this list fills as they come.",
            C.label, K.font(7))
    end
    for _, t in ipairs(cur.ticks) do
        local r = tk:addRow(true, { bgColor = C.card })
        r[1]:createText(asc("  " .. t.when), { color = C.value, fontsize = K.font(7) })
        r[2]:createText(asc(t.h), { color = t.hBad and C.red or C.green, fontsize = K.font(7) })
        r[3]:createText(asc(t.m), { color = t.mBad and C.red or C.green, fontsize = K.font(7) })
        line(tk, 3, "    " .. t.why, C.label, K.font(7))
    end
    if hub.keepScroll then hub.keepScroll("sworn_ticks", tk) end

    -- ---------------------------------------------------------------- right: what you can do, the oath
    local at = tbl(3, { x = rx, y = y, width = rw, maxVisibleHeight = h })
    head(at, 3, "WHAT YOU CAN DO")
    for _, l in ipairs(F.levers) do line(at, 3, "- " .. l, C.label, K.font(7)) end
    if cur.standing then line(at, 3, cur.standing, C.amber, K.font(7)) end
    local br = at:addRow(true, { bgColor = C.clear })
    if cur.asks then
        -- #815 a request is not destructive: one press asks their council (as POWER's overview)
        for i, kind in ipairs({ "call", "peace" }) do
            br[i]:createButton({ active = A.AssocSuzerainRequest ~= nil, bgColor = C.head, highlightColor = C.sel })
                :setText((kind == "call") and "CALL TO ARMS" or "COUNSEL PEACE", { halign = "center", fontsize = K.font(7) })
            br[i].handlers.onClick = act(function() A.AssocSuzerainRequest(cur.fac, kind) end)
        end
    else
        br[1]:setColSpan(2):createText("", {})
    end
    -- #794 releasing a realm from its oath is your own act, behind CONFIRM (the same two presses as POWER's overview)
    local pend = A._power and A._power.pend
    local arm = pend and pend.v == cur.fac
    br[3]:createButton({ active = A._power ~= nil, bgColor = arm and C.red or C.head, highlightColor = C.sel })
        :setText(arm and "CONFIRM RELEASE" or "RELEASE", { halign = "center", fontsize = K.font(7) })
    br[3].handlers.onClick = act(function()
        if arm then
            A._power.pend = nil
            AddUITriggeredEvent("ai_influence", "pol_release", { v = cur.fac, mode = "peaceful" })
            log("RELEASE " .. tostring(cur.fac) .. " from the oath - the commander's own act (SWORN TO YOU)")
            A._power.released = A._power.released or {}
            A._power.released[cur.fac] = true
            A._power.asked = -1000
        else
            A._power.pend = { v = cur.fac }
        end
    end)
    head(at, 3, "THE OATH")
    for _, kv in ipairs(cur.oath) do
        local r = at:addRow(true, { bgColor = C.card })
        r[1]:createText(asc("  " .. kv[1]), { color = C.grey, fontsize = K.font(7) })
        r[2]:setColSpan(2):createText(asc(kv[2]), { color = C.value, fontsize = K.font(7), wordwrap = true })
    end
    line(at, 3, F.settings, C.grey, K.font(7))
    if hub.keepScroll then hub.keepScroll("sworn_do", at) end
end

A.SwornBoardDraw = draw
-- the POWER sub-view strip (aic_account.lua A.AcctStrip) draws registered views in its own strip, after REQUESTS
A.ACCT_VIEWS = A.ACCT_VIEWS or {}
A.ACCT_VIEWS.SWORN = { label = "SWORN TO YOU", order = 60, draw = draw }
log("aic_sworn_boardui.lua loaded")
