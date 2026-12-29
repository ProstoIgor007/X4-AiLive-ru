-- aic_corps_boardui.lua - #877 THE CORPS BOARD, drawn (Ken 2026-10-26: "the core, like with the chain of command, right now that
-- whole UI looks kind of bland ... half the screen is empty"; on the concept canvas: "build out what you have designed, as
-- faithfully as possible"). The concept's Main board, in X4's own widgets:
--
--   the establishment ribbon   OFFICER CORPS, the E0-E6 ladder as hexes, what the next tier still needs, six vitals
--   Orders of the Day + log    the decisions waiting on you (confirm, appoint, assign, promote, find) and what happened
--   the chain of command       medallion cards (his people, ringed by his post), rank bars, live status, the lines between
--                              them; three lenses: CHAIN (ships), BONDS (mentors, rivals, shipmates), READINESS (the force)
--   squadron colours           each command's patch, callsign and motto
--   the officer file           his line in his own voice, traits, skills, ribbons, record, career, bonds, the watch, actions
--   the open billet            who it leaves without a commander, and who could take it
--   the memorial               the fallen, what they did, and what their comrades say
-- Every fact comes from aic_corps_board.lua (pure, gated) over the stores the rest of the mod keeps. X4 has no free-drawing
-- widget: the lines between the cards are thin icon rows in the chart's table (a parent spans its children's leaf columns, so
-- one spanning cell carries each horizontal bar without the inter-cell gaps). ASCII only in every literal.
-- Widget offsets (measured from vanilla): a button's ICON y is from the top; its TEXT y is from the centre, positive UP
-- (menu_ship_configuration: setText y = h/2 - th/2 puts it on top). Cells here use scaling = false and real pixels.

AI_Influence = AI_Influence or {}

local function log(m) if DebugError then DebugError("[AICHAT][BOARD] " .. tostring(m)) end end

local ui = AI_Influence._corpsUI or { focus = nil, sel = nil, pend = nil, asked = -1000, msg = nil }
AI_Influence._corpsUI = ui

-- the concept's palette (Main.dc.html), beside the hub's tokens
local C = {
    cyan = { r = 79, g = 195, b = 255, a = 100 }, amber = { r = 245, g = 165, b = 36, a = 100 }, gold = { r = 224, g = 184, b = 79, a = 100 },
    red = { r = 255, g = 90, b = 79, a = 100 }, green = { r = 61, g = 220, b = 132, a = 100 }, grey = { r = 138, g = 150, b = 166, a = 100 },
    card = { r = 10, g = 23, b = 38, a = 100 }, cardSel = { r = 13, g = 42, b = 69, a = 100 }, vac = { r = 6, g = 14, b = 24, a = 100 },
    vacSel = { r = 11, g = 34, b = 56, a = 100 }, head = { r = 13, g = 63, b = 104, a = 100 }, line = { r = 42, g = 106, b = 160, a = 100 },
    lineDim = { r = 42, g = 90, b = 128, a = 100 }, vacRing = { r = 63, g = 127, b = 179, a = 100 }, you = { r = 10, g = 28, b = 20, a = 100 },
    track = { r = 14, g = 34, b = 54, a = 100 }, watch = { r = 10, g = 18, b = 32, a = 100 }, ink = { r = 4, g = 8, b = 15, a = 100 },
    white = { r = 255, g = 255, b = 255, a = 100 }, clear = { r = 0, g = 0, b = 0, a = 0 }, panel = { r = 7, g = 17, b = 29, a = 100 },
    label = { r = 143, g = 182, b = 216, a = 100 }, value = { r = 226, g = 240, b = 253, a = 100 }, soft = { r = 207, g = 230, b = 251, a = 100 },
}
AI_Influence.CORPS_BOARD_COLOURS = C
-- the board's tone keys (aic_corps_board.lua speaks TOK names) -> the concept's colours
local function tone(k)
    return ({ npc = C.amber, accent = C.cyan, gold = C.gold, bad = C.red, good = C.green, dim = C.grey, label = C.label, value = C.value })[k] or C.label
end
local LOGTONE = { npc = C.amber, bad = C.red, dim = C.grey, gold = C.gold, good = C.cyan, accent = C.cyan, label = C.label }
local BONDTONE = { mentor = C.gold, rivalry = C.red, shipmates = C.cyan, comrades = C.green }   -- comrades: RELATIONSHIPS-1

AI_Influence.CORPS_BOARD_MAX_TABLES = 8   -- ribbon, orders+log, lens bar, chart, colours/bonds, file (+ the hub's 2) - X4 stops at 21
AI_Influence.CORPS_BOARD_LEAVES = 6       -- leaf columns on the chart; more is reached by drilling
AI_Influence.CORPS_ORDERS_PAGE_SIZE = 5   -- COR-11; SETTINGS > MILITARY > OFFICERS, persisted by Tune

local function now()
    local ok, t = pcall(function() return GetCurTime and GetCurTime() end)
    return (ok and tonumber(t)) or 0
end
local function playerName()
    local ok, n = pcall(function() local ffi = require("ffi"); return ffi.string(ffi.C.GetPlayerName()) end)
    return (ok and n and n ~= "") and n or "You"
end

-- pure: the squadron mark on a patch ("Flotilla 1" -> F1, "Squadron 2" -> S2, "Task Group 2B" -> 2B, "Battle Group 1" -> BG1)
function AI_Influence.CorpsMark(scope)
    scope = tostring(scope or "")
    local tg, el = scope:match("^Task Group (%w+) Element (%w+)")
    if tg then return tg .. "-" .. el end
    local n = scope:match("^Task Group (%w+)$") if n then return n end
    n = scope:match("^Battle Group (%w+)$") if n then return "BG" .. n end
    n = scope:match("^Flotilla (%w+)$") if n then return "F" .. n end
    n = scope:match("^Squadron (%w+)$") if n then return "S" .. n end
    n = scope:match("^Element (%w+)$") if n then return n end
    if scope:find("^Fleet") then return "FL" end
    return scope:sub(1, 3):upper()
end
-- pure: a command's colours - stable per billet (the same patch every time), unclaimed while the seat is empty
local SCHEMES = { "tempest", "talon", "lantern", "warden", "verdant" }
local SCHEME_EDGE = { tempest = C.gold, talon = { r = 217, g = 221, b = 227, a = 100 }, lantern = C.amber, warden = C.cyan, verdant = C.green,
                      unclaimed = { r = 63, g = 106, b = 144, a = 100 } }
function AI_Influence.CorpsPatch(billet, occupied)
    if not occupied then return "unclaimed" end
    local h = 0
    for i = 1, #tostring(billet or "") do h = (h * 31 + tostring(billet):byte(i)) % 9973 end
    return SCHEMES[(h % #SCHEMES) + 1]
end
-- pure: trait words for the file (card.dnd, 0..10 each) -> { k, v, warn }
local TRAITS = {
    { "nerve", "NERVE", { "Timid", "Cautious", "Steady", "Bold", "Hot-headed" }, { true, false, false, false, true } },
    { "duty", "DUTY", { "Careless", "Lax", "Dutiful", "Diligent", "Devoted" }, { true, true, false, false, false } },
    { "suspicion", "SUSPICION", { "Trusting", "Open", "Wary", "Watchful", "Paranoid" }, { false, false, false, false, true } },
    { "greed", "GREED", { "Modest", "Restrained", "Practical", "Ambitious", "Grasping" }, { false, false, false, true, true } },
}
function AI_Influence.CorpsTraitWords(dnd)
    local out = {}
    for _, t in ipairs(TRAITS) do
        local v = type(dnd) == "table" and tonumber(dnd[t[1]]) or nil
        if v then
            local i = math.max(1, math.min(5, math.floor(v / 2.2) + 1))
            out[#out + 1] = { k = t[2], v = t[3][i], warn = t[4][i] }
        else
            out[#out + 1] = { k = t[2], v = "?", unknown = true }
        end
    end
    return out
end
-- pure: how fit an officer looks for a seat, in two words of the corps' own judgement
function AI_Influence.CorpsFitWord(o, dnd)
    local c = tonumber(o and o.skills and o.skills.combined) or 0
    local w = (c >= 55 and "Sharp") or (c >= 33 and "Capable") or "Green"
    local tw = {}
    for _, t in ipairs(AI_Influence.CorpsTraitWords(dnd)) do if not t.unknown and #tw < 2 then tw[#tw + 1] = t.v:lower() end end
    return w .. ((#tw > 0) and (" - " .. table.concat(tw, ", ")) or "")
end

-- live: a hail raised with the hub still open started the officer's channel BEHIND the hub, and the chat closed again 0.17 s
-- later, cancelling the conversation ("closing a chat opened at the conversation's top level"). The hub closes first; the
-- channel then opens on a clear screen (over a live chat the hub is a surface of that chat - the player ends it first).
function AI_Influence.CorpsHail(seed, name)
    local hub = AIC_Hub_Menu
    if not seed or seed == "" then return false, "no officer" end
    if hub and hub.overComm then return false, "End the current channel first." end
    log("HAIL " .. tostring(name) .. " (seed " .. tostring(seed) .. ") - closing the hub, then the channel")
    if hub and hub.close then pcall(hub.close) end
    pcall(function() AddUITriggeredEvent("ai_influence", "corps_hail", { seed = tostring(seed) }) end)
    return true
end

local function draw(frame, x, y, w, h)
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local TOK, Helper = K.TOK, rawget(_G, "Helper")
    local A = AI_Influence
    local SX, SY = Helper.scaleX, Helper.scaleY
    -- A BUTTON'S ICON IS DRAWN SMALLER THAN ASKED: vanilla createIconPropertyInfo takes 2 * configButtonBorderSize (2 px) off
    -- its width and height and moves it by the border. A 2 px line asked of a button became negative and the engine rejected
    -- the whole frame ("Invalid icon height" -> "Aborting display of frame", live 2026-10-26: the hub froze on any officer
    -- with a bond); dots and ribbons were squashed to 1 px. Every button icon here asks for the size it means plus the border.
    local BB = tonumber(Helper.configButtonBorderSize) or 2
    local function BI(p)
        if p.width then p.width = p.width + 2 * BB end
        if p.height then p.height = p.height + 2 * BB end
        if p.x then p.x = math.max(0, p.x - BB) end
        if p.y then p.y = math.max(0, p.y - BB) end
        return p
    end
    local tables = 0
    local function tbl(cols, props)
        tables = tables + 1
        props.tabOrder = K.nextTab()
        props.highlightMode = props.highlightMode or "off"
        props.backgroundID, props.backgroundColor = "solid", props.backgroundColor or C.panel
        return frame:addTable(cols, props)
    end
    local function RBf() return { bgColor = C.clear, borderBelow = false } end   -- a row that draws nothing of its own (fresh: Helper fills it in)
    local function act(fn) return function() local ok, e = pcall(fn); if not ok then log("action failed: " .. tostring(e)) end; hub.refresh() end end
    -- an OUTLINED button needs an opaque background: X4 draws the border as a full rectangle behind the background, so a
    -- clear background left a solid block of the border colour with the label invisible on it (live 2026-10-26)
    local function btn(cell, label, col, primary, fn, fs)
        cell:createButton({ active = true, bgColor = primary and col or C.panel, highlightColor = primary and col or C.track, borderColor = col })
            :setText(label, { halign = "center", color = primary and C.ink or col, fontsize = fs or K.font(8) })
        cell.handlers.onClick = act(fn)
    end

    -- ---------------------------------------------------------------- the records the board reads (asked for, never waited on)
    if now() - (ui.asked or -1000) > 10 then
        ui.asked = now()
        pcall(function() AddUITriggeredEvent("ai_influence", "corps_scope") end)   -- GEMINI UI-EVENT-2ARG-1 (#200)
    end
    local st = A._corps
    if type(st) ~= "table" then
        A.CorpsEnsure(function() hub.refresh() end)
        K.note(frame, x, y, w, "Reading the Officer Corps records...", TOK.dim)
        return
    end
    if A._rankRegistry == nil and A.RankRegistryEnsure and not ui.regWait then ui.regWait = true; A.RankRegistryEnsure(function() hub.refresh() end) end
    if A._honours == nil and A.HonoursEnsure and not ui.honWait then ui.honWait = true; pcall(A.HonoursEnsure, function() hub.refresh() end) end
    if A.MiaHydrate and not ui.miaAsked then ui.miaAsked = true; pcall(A.MiaHydrate) end
    if A.MentorHydrate and not ui.mentorAsked then ui.mentorAsked = true; pcall(A.MentorHydrate, function() hub.refresh() end) end
    if A._ciPoi == nil and A.LoadCard and not A._ciAsked then
        A._ciAsked = true
        A.LoadCard("aic_ai_agents", function(card) A._ciPoi = type(card) == "table" and card.poi or {}; hub.refresh() end)
    end
    local officers = A._corpsOfficers or {}
    local day = (A.GameDay and A.GameDay()) or 0
    if not ui.repaired and #officers > 0 and type(A._rankRegistry) == "table" and A.CorpsRepairConfirmed then
        ui.repaired = true
        local fixed, relieve, plan = A.CorpsRepairConfirmed(st, officers, A._rankRegistry, day)
        -- #886/#887 S1 (Personnel Core v2 4.9, EC7): a seat is never changed inside a draw - the plan runs on the next poll
        -- (aic_personnel.lua); only with that module not running does the old acting-again repair run here
        if A.PersonnelRepairLater then
            if #fixed + #(relieve or {}) > 0 then A.PersonnelRepairLater(plan, relieve) end
        elseif #fixed > 0 and A.CorpsRepairApply then
            fixed = A.CorpsRepairApply(st, plan, day)
            log("REPAIR: " .. #fixed .. " seat(s) confirmed above the holder's rank are acting again: " .. table.concat(fixed, ", "))
            if A.CorpsSave then A.CorpsSave() end
        end
    end
    local L = A.CorpsLayout()
    if A.CareerEnsure and A._career == nil then pcall(A.CareerEnsure, function() hub.refresh() end) end
    local ctx = { day = day, registry = A._rankRegistry, honours = A._honours, mia = A._mia, poi = A._ciPoi, reviews = st.review, career = A._career }
    ctx.bonds = A.CorpsBonds(st, officers, A._mentor, day, A._battles and A._battles.list, A._boards and A._boards.list)   -- RELATIONSHIPS-1
    local byTok = {}
    for _, o in ipairs(officers) do byTok[o.token] = o end
    ui.cards = ui.cards or {}
    local function card(tok)
        return A.CorpsReadCard(tok, 30, hub.refresh)
    end

    local gap = SX(12)
    local lw, rw = math.floor(w * 0.197), math.floor(w * 0.229)
    local cw = w - lw - rw - gap * 2
    local cx, rx = x + lw + gap, x + w - rw
    local bodyBottom = y + h

    -- ================================================================ THE ESTABLISHMENT RIBBON
    local lad = A.CorpsLadder(st)
    local vit = A.CorpsVitals(st, officers, ctx.honours, ctx.mia)
    -- 13 columns: X4's hard cap (widget_fullscreen config.tableRows.maxCols; live 2026-10-26, 14 here failed the frame
    -- and reloaded the whole UI). title | seven tiers | progress (2) | vitals (3)
    local rt = tbl(13, { x = x, y = y, width = w })
    rt:setColWidthPercent(1, 17)
    for i = 2, 8 do rt:setColWidthPercent(i, 5.5) end
    for i = 9, 10 do rt:setColWidthPercent(i, 12.9) end
    rt:setColWidthPercent(11, 5.4)
    rt:setColWidthPercent(12, 5.4)
    local hexW, hexH = SX(38), SX(44)
    local tierW = math.floor(w * 0.055)
    -- rows 2-4 carry buttons (the progress bar, the chips): X4 allows a button only in a SELECTABLE row - "Invalid cell
    -- content. Button defined in an unselectable row." failed the frame and reloaded the UI (live 2026-10-26)
    local r1, r2, r3, r4 = rt:addRow(false, RBf()), rt:addRow(true, RBf()), rt:addRow(true, RBf()), rt:addRow(true, RBf())
    r1[1]:createText("  OFFICER CORPS", { color = C.label, fontsize = K.font(8) })
    local curName = (A.CORPS_TIER_NAME[lad.cur] or ""):gsub("^E%d ", "")
    if A.DEBUG_FULL_CHAIN == true then curName = curName .. " (TEST)" end
    r2[1]:createText("  E" .. lad.cur .. " - " .. curName, { color = C.value, fontsize = K.font(15) })
    r3[1]:createText("  Command weight " .. lad.score .. ((lad.next and lad.next.waits) and (" - enough for " .. K.ascii(lad.next.name) .. "; it waits on " .. lad.next.waits)
        or (lad.next and (" - next tier at " .. lad.next.need) or " - the full establishment")), { color = C.label, fontsize = K.font(8), wordwrap = true })
    for i, t in ipairs(lad.tiers) do
        local big = t.state == "cur"
        local iw, ih = big and SX(46) or hexW, big and SX(52) or hexH
        local ix = math.max(0, math.floor((tierW - iw) / 2))
        local tw = math.floor(#t.code * K.font(big and 10 or 8) * 0.62)   -- Zekton: about 0.62 em a glyph
        -- an icon's text is laid out from the CELL's corner over the icon's width (live: the codes sat beside the hexes), so it
        -- takes the icon's own x offset, and a y that centres one line in the hex
        r1[i + 1]:createIcon("aic_corps_hex_" .. t.state, { scaling = false, width = iw, height = ih, x = ix, color = C.white })
            :setText(t.code, { halign = "left", x = ix + math.max(0, math.floor((iw - tw) / 2)), y = math.max(0, math.floor((ih - K.rowH(1)) / 2)), fontsize = K.font(big and 10 or 8),
                color = (t.state == "next") and C.amber or ((t.state == "future") and C.grey or C.value) })
        r2[i + 1]:createText(K.ascii(t.name), { halign = "center", fontsize = K.font(8), color = big and C.value or ((t.state == "next") and C.amber or C.label) })
    end
    if lad.next then
        r1[9]:setColSpan(2):createText("TO REACH E" .. lad.next.t .. " - " .. string.upper(K.ascii(lad.next.name)), { color = C.label, fontsize = K.font(8) })
        local barW = math.floor(w * 0.258)
        r2[9]:setColSpan(2):createButton({ active = true, scaling = false, height = SY(8), bgColor = C.track, highlightColor = C.track, borderColor = C.track })
            :setIcon("solid", BI({ width = math.max(1, math.floor(barW * lad.next.pct)), height = SY(8), x = 0, y = 0, color = C.cyan }))
        for i, ch in ipairs(lad.next.chips) do
            if i <= 3 then
                local col = ch.ok and C.label or C.amber
                local cr = (i <= 2) and r3 or r4   -- two chips a row
                cr[8 + ((i - 1) % 2) + 1]:createButton({ active = true, bgColor = C.panel, highlightColor = C.panel, borderColor = col })
                    :setText(K.ascii(ch.text), { halign = "center", color = col, fontsize = K.font(7) })
            end
        end
    else
        r1[9]:setColSpan(2):createText("THE FULL ESTABLISHMENT", { color = C.label, fontsize = K.font(8) })
    end
    local V = { { tostring(vit.officers), "OFFICERS", C.value }, { vit.occupied .. "/" .. vit.authorised, "BILLETS", C.value }, { tostring(vit.acting), "ACTING", C.amber },
                { tostring(vit.vacant), "VACANT", C.cyan }, { tostring(vit.decorated), "DECORATED", C.gold }, { tostring(vit.lost), "LOST", C.red } }
    for i, v in ipairs(V) do
        local nr, kr = (i <= 3) and r1 or r3, (i <= 3) and r2 or r4
        local col = 10 + ((i - 1) % 3) + 1
        nr[col]:createText(v[1], { color = v[3], fontsize = K.font(12) })
        kr[col]:createText(v[2], { color = C.label, fontsize = K.font(7) })
    end
    local y2 = y + rt:getFullHeight() + SY(10)
    local bodyH = bodyBottom - y2

    -- ================================================================ ORDERS OF THE DAY + THE CORPS LOG (one table)
    local orders = A.CorpsOrders(st, officers, ctx)
    local pageSize = tonumber(A.CORPS_ORDERS_PAGE_SIZE) or 5
    if pageSize ~= 5 and pageSize ~= 10 and pageSize ~= 20 then pageSize = 5 end
    if ui.ordersSize ~= pageSize then ui.ordersPage, ui.ordersSize, ui.pend = 1, pageSize, nil end
    local pages = math.max(1, math.ceil(#orders / pageSize))
    local page = math.max(1, math.min(pages, math.floor(tonumber(ui.ordersPage) or 1)))
    ui.ordersPage = page
    local first, last = (page - 1) * pageSize + 1, math.min(page * pageSize, #orders)
    local lt = tbl(3, { x = x, y = y2, width = lw, maxVisibleHeight = bodyH })
    local iconW = SX(40)
    lt:setColWidth(1, iconW, false)
    lt:setColWidthPercent(2, 44)
    local oh = lt:addRow(false, { bgColor = C.head, borderBelow = false })
    oh[1]:setColSpan(2):createText("  ORDERS OF THE DAY", { color = C.value, fontsize = K.font(10), cellBGColor = C.head })
    oh[3]:createText(tostring(#orders) .. "  ", { color = (#orders > 0) and C.amber or C.label, fontsize = K.font(10), halign = "right", cellBGColor = C.head })
    if #orders == 0 then
        local r = lt:addRow(true, {})
        r[1]:setColSpan(3):createText("  Nothing waits on you. The corps is in order.", { color = C.label, fontsize = K.font(8), wordwrap = true })
    end
    -- COR-11: reach every existing decision without changing the queue or issuing an order.
    local function orderNav()
        if pages <= 1 then return end
        local r = lt:addRow(true, {})
        r[1]:setColSpan(2)
        if page > 1 then
            btn(r[1], "PREVIOUS", C.cyan, false, function() ui.ordersPage, ui.pend = page - 1, nil end)
        else
            r[1]:createText("PREVIOUS", { color = C.grey, fontsize = K.font(8), halign = "center" })
        end
        if page < pages then
            btn(r[3], "NEXT", C.cyan, false, function() ui.ordersPage, ui.pend = page + 1, nil end)
        else
            r[3]:createText("NEXT", { color = C.grey, fontsize = K.font(8), halign = "center" })
        end
    end
    if #orders > 0 then
        local r = lt:addRow(false, {})
        r[1]:setColSpan(3):createText("  " .. first .. "-" .. last .. " of " .. #orders .. " decisions", { color = C.label, fontsize = K.font(8) })
    end
    orderNav()
    -- KEEP ALL ACTING: several officers acting above their rank, settled in two presses instead of one item at a time
    local actingIds = {}
    for _, o in ipairs(orders) do if o.kind == "ACTING" and o.billet then actingIds[#actingIds + 1] = o.billet end end
    if #actingIds >= 2 then
        local key = "ord|keepall"
        local armed = ui.pend and ui.pend.kind == key
        local r = lt:addRow(true, {})
        r[1]:setColSpan(3)
        btn(r[1], armed and ("CONFIRM: KEEP ALL " .. #actingIds .. " ACTING?") or ("KEEP ALL ACTING (" .. #actingIds .. ")"), tone("npc"), false, function()
            if not armed then ui.pend = { kind = key }; return end
            ui.pend = nil
            local n, why = A.CorpsKeepActingLive(actingIds)
            log("ORDER KEEP ALL ACTING -> " .. tostring(n) .. " seat(s)")
            ui.msg, ui.msgBad = (n > 0) and (n .. " officer" .. (n == 1 and "" or "s") .. " kept acting.") or ("Not done: " .. tostring(why or "nothing to keep")), n == 0
        end)
    end
    -- CONFIRM ALL (live #1107b375: once the chain fill stopped blocking confirmation, about 15 lieutenants in lieutenant billets
    -- each offered CONFIRM): every confirmable acting officer in two presses - each through its own confirmation, so every check holds
    -- CLAUDE OVER-RANK-1 (Ken 2026-11-14): CONFIRM ALL also posts every acting officer who outranks their seat to the vacant command
    -- of their own rank the board found for them (aic_corps_board.lua CorpsOverRankMoves; the POSTING order's a.over) - each through
    -- the same posting path as a single POST, so every check holds
    local confirmable, postable = {}, {}
    for _, o in ipairs(orders) do
        local a = o.act and o.act[1]
        if o.kind == "CONFIRM" and a and a.act == "confirm" and a.arg then confirmable[#confirmable + 1] = { bid = a.arg, rank = a.rank }
        elseif o.kind == "POSTING" and a and a.act == "post" and a.over and a.arg and o.token then postable[#postable + 1] = { bid = a.arg, rank = a.rank, token = o.token } end
    end
    local total = #confirmable + #postable
    if total >= 2 and A.AppointConfirmLive then
        local key = "ord|confirmall"
        local armed = ui.pend and ui.pend.kind == key
        local r = lt:addRow(true, {})
        r[1]:setColSpan(3)
        btn(r[1], armed and ("CONFIRM: CONFIRM ALL " .. total .. "?") or ("CONFIRM ALL (" .. total .. ")"), tone("npc"), false, function()
            if not armed then ui.pend = { kind = key }; return end
            ui.pend = nil
            local n, posted, lastWhy = 0, 0, nil
            for _, c in ipairs(confirmable) do
                local ok, why = A.AppointConfirmLive(c.bid, c.rank)
                if ok then n = n + 1 else lastWhy = why end
            end
            for _, c in ipairs(postable) do
                local who = byTok[c.token]
                local ok, why = false, "they are not on the roster"
                if who and A.CorpsPost then ok, why = A.CorpsPost(c.bid, who, c.rank, false) end
                if ok then posted = posted + 1 else lastWhy = why end
            end
            log("ORDER CONFIRM ALL -> " .. n .. " of " .. #confirmable .. " confirmed, " .. posted .. " of " .. #postable .. " posted to a command of their rank"
                .. (lastWhy and (" (last refusal: " .. tostring(lastWhy) .. ")") or ""))
            local done = n + posted
            local parts = {}
            if n > 0 then parts[#parts + 1] = n .. " officer" .. (n == 1 and "" or "s") .. " confirmed in the appointment" end
            if posted > 0 then parts[#parts + 1] = posted .. " posted to a command of their rank" end
            ui.msg, ui.msgBad = (done > 0) and (table.concat(parts, "; ") .. ((done < total) and (" (" .. (total - done) .. " not: " .. tostring(lastWhy) .. ")") or "") .. ".")
                or ("Not done: " .. tostring(lastWhy or "nothing to confirm")), done == 0
        end)
    end
    for i = first, last do
        local o = orders[i]
        if o then
            local col = tone(o.color)
            local ra = lt:addRow(true, { borderBelow = false })
            ra[1]:createIcon(o.icon, { scaling = false, width = SX(30), height = SX(30), x = SX(4), y = SY(4), color = C.white })
            ra[2]:setColSpan(2):createText(o.kind, { color = col, fontsize = K.font(7), y = SY(4) })
            local rb = lt:addRow(true, { borderBelow = false })
            rb[2]:setColSpan(2):createText(K.ascii(o.text), { color = C.value, fontsize = K.font(8), wordwrap = true })
            local rc = lt:addRow(true, {})
            local rd = (#(o.act or {}) >= 3) and lt:addRow(true, {}) or nil   -- a third decision gets a row of its own
            if rd then rd[2]:setColSpan(2) end
            for j, a in ipairs(o.act or {}) do
                if j <= 3 then
                    local cell = (j <= 2) and rc[j + 1] or rd[2]
                    local key = "ord|" .. tostring(a.act) .. "|" .. tostring(a.arg) .. "|" .. tostring(a.offer or "")
                    local armed = ui.pend and ui.pend.kind == key
                    local label = armed and ("CONFIRM " .. a.label .. "?") or a.label
                    btn(cell, label, col, j == 1, function()
                        log("ORDER " .. tostring(o.kind) .. " " .. tostring(a.label) .. " (" .. tostring(a.act) .. " " .. tostring(a.arg) .. ")")
                        if a.act == "confirm" then
                            if not armed then ui.pend = { kind = key }; return end
                            ui.pend = nil
                            local ok, why = A.AppointConfirmLive(a.arg, a.rank)
                            ui.msg, ui.msgBad = ok and "Confirmed in the appointment." or ("Not done: " .. tostring(why)), not ok
                        elseif a.act == "select" then
                            ui.sel, ui.pend, ui.msg = a.arg, nil, nil
                            -- the seat is shown on the chart: its parent's parent at the top, unless that is beyond the establishment
                            local p = L.byId[a.arg] and L.byId[a.arg].parent
                            local gp = p and L.byId[p] and L.byId[p].parent
                            ui.focus = (gp and A.CorpsState(st, gp) ~= "locked" and gp) or (p and A.CorpsState(st, p) ~= "locked" and p) or a.arg
                            if o.kind == "CONFIRM" then ui.reviewFor = a.arg end
                            log("ORDER -> seat " .. tostring(a.arg) .. " selected, chart from " .. tostring(ui.focus))
                        elseif a.act == "post" then
                            -- #878 a superior's proposal: the player's CONFIRM posts through the same path as his own pick
                            if not armed then ui.pend = { kind = key }; return end
                            ui.pend = nil
                            local who = byTok[o.token]
                            local ok, why = false, "they are not on the roster"
                            if who then ok, why = A.CorpsPost(a.arg, who, a.rank, a.acting) end
                            if ok and A.CareerDismiss then A.CareerDismiss("POSTING", a.arg) end
                            ui.msg, ui.msgBad = ok and (tostring(who.name) .. " posted to " .. tostring(L.byId[a.arg].scope) .. ".") or ("Not posted: " .. tostring(why)), not ok
                        elseif a.act == "order" then
                            -- #878 the player orders his commander's advice: it is sent when the two can speak
                            local ok, msg = false, "that task is no longer possible"
                            if A.CareerOrderAdvice then ok, msg = A.CareerOrderAdvice(a.arg) end
                            ui.msg, ui.msgBad = ok and tostring(msg or "Ordered.") or ("Not ordered: " .. tostring(msg) .. "."), not ok
                        elseif a.act == "keep" then
                            -- KEEP ACTING: your decision that he stays acting; the item returns only when something changes
                            local n, why = A.CorpsKeepActingLive(a.arg)
                            local who = byTok[o.token]
                            ui.msg, ui.msgBad = (n > 0) and (tostring(who and who.name or "The officer") .. " stays acting.") or ("Not done: " .. tostring(why or "that seat is not held acting")), n == 0
                        elseif a.act == "dismiss" then
                            if A.CareerDismiss then A.CareerDismiss(a.what, a.arg, true) end   -- #878d remembered: not offered again for a day
                        elseif (a.act == "inkind" or a.act == "inkind_decline" or a.act == "inkind_withdraw") and A.InKindOrderAct then
                            if a.two and not armed then ui.pend = { kind = key };return end
                            ui.pend=nil
                            local ok,msg=A.InKindOrderAct(a);ui.msg,ui.msgBad=msg,not ok
                        elseif a.act == "req_open" and A.UpkeepOpen then
                            A.UpkeepOpen()
                        elseif a.act == "intel" then
                            hub.tab = "INTEL"
                        elseif a.act == "hail" then
                            local off = byTok[o.token]
                            local ok, why = A.CorpsHail(tostring(off and off.seed or a.arg), off and off.name)
                            if not ok then ui.msg, ui.msgBad = why, true end
                        elseif tostring(a.act):sub(1, 5) == "pers_" and A.PersonnelOrderAct then
                            -- #886/#887 S1 an open order of the Admiral's (aic_personnel.lua): RELEASE arms on the first press
                            if a.two and not armed then ui.pend = { kind = key }; return end
                            ui.pend = nil
                            local ok, msg = A.PersonnelOrderAct(a)
                            ui.msg, ui.msgBad = tostring(msg or (ok and "Done." or "Not done.")), not ok
                        end
                    end)
                end
            end
        end
    end
    orderNav()
    -- the corps log: a diamond and a thread down the page, how long ago above each line (TIME-WORDS, DEC-111; was "DAY 36")
    local lh = lt:addRow(false, { bgColor = C.head, borderBelow = false })
    lh[1]:setColSpan(3):createText("  CORPS LOG", { color = C.value, fontsize = K.font(10), cellBGColor = C.head })
    local feed = A.CorpsLogFeed(st, ctx.honours, ctx.mia, officers, 8)
    if #feed == 0 then
        local r = lt:addRow(true, {})
        r[1]:setColSpan(3):createText("  No postings on record.", { color = C.label, fontsize = K.font(8) })
    end
    local textW = lw - iconW
    for _, e in ipairs(feed) do
        local col = LOGTONE[e.kind] or C.label
        local ra = lt:addRow(true, { borderBelow = false })
        ra[1]:createIcon("aic_corps_diamond", { scaling = false, width = SX(9), height = SX(9), x = math.floor(iconW / 2 - SX(5)), y = SY(5), color = col })
        ra[2]:setColSpan(2):createText(K.ascii(A.CorpsLogWhen(e.d, ctx.day)), { color = C.label, fontsize = K.font(7) })
        local rb = lt:addRow(true, { borderBelow = false })
        local lines = (K.textLines and K.textLines(e.text, textW)) or 1
        rb[1]:createIcon("solid", { scaling = false, width = 1, height = math.max(1, K.rowH(lines)), x = math.floor(iconW / 2 - 1), color = C.line })
        rb[2]:setColSpan(2):createText(K.ascii(e.text), { color = C.value, fontsize = K.font(8), wordwrap = true })
    end
    if hub.keepScroll then hub.keepScroll("corps_orders|" .. pageSize .. "|" .. page, lt) end

    -- ================================================================ THE LENS BAR (and the other views)
    ui.lens = ui.lens or "chain"
    ui.bview = ui.bview or "board"
    local root = A.CorpsRoot(st)
    if not ui.focus or not L.byId[ui.focus] or A.CorpsState(st, ui.focus) == "locked" then ui.focus = root end
    local ht = tbl(10, { x = cx, y = y2, width = cw })
    for i, p in ipairs({ 21, 7, 7, 9.5, 10, 8, 8.5, 8, 8.5 }) do ht:setColWidthPercent(i, p) end   -- UI-25: OFFICES joins the views; EXAM-1: SCHOOL
    local hr = ht:addRow(true, { bgColor = C.head })
    hr[1]:createText("  " .. ((ui.bview == "memorial") and "THE FLEET REMEMBERS" or ((ui.bview == "roster") and "OFFICER ROSTER" or ((ui.bview == "offices") and "OFFICES" or ((ui.bview == "school") and "THE FLEET SCHOOL" or "CHAIN OF COMMAND")))),
        { color = C.value, fontsize = K.font(10), cellBGColor = C.head })
    for i, l in ipairs({ { "chain", "CHAIN" }, { "bonds", "BONDS" }, { "readiness", "READINESS" } }) do
        local on = ui.bview == "board" and ui.lens == l[1]
        hr[i + 1]:createButton({ active = true, bgColor = on and TOK.sel or C.panel, highlightColor = TOK.sel })
            :setText(l[2], { halign = "center", color = on and C.value or C.label, fontsize = K.font(8) })
        hr[i + 1].handlers.onClick = act(function() ui.lens, ui.bview = l[1], "board" end)
    end
    local parentOfFocus = ui.focus and L.byId[ui.focus] and L.byId[ui.focus].parent
    if ui.bview == "board" and ui.focus ~= root and parentOfFocus then
        hr[5]:createButton({ active = true, bgColor = C.panel, highlightColor = TOK.sel })
            :setText("UP: " .. K.clip(L.byId[parentOfFocus].scope, 16), { halign = "center", color = C.cyan, fontsize = K.font(8) })
        hr[5].handlers.onClick = act(function() ui.focus = (parentOfFocus and A.CorpsState(st, parentOfFocus) ~= "locked") and parentOfFocus or root end)
    elseif ui.bview == "board" and ui.focus and L.byId[ui.focus] then
        -- not drilled in: the slot names the command the chart shows (live: an empty cell read as a blank box)
        hr[5]:createText(string.upper(K.clip(L.byId[ui.focus].scope, 18)), { halign = "center", color = C.label, fontsize = K.font(8), cellBGColor = C.head })
    end
    for i, v in ipairs({ { "roster", "ROSTER" }, { "offices", "OFFICES" }, { "school", "SCHOOL" }, { "honours", "HONOURS" }, { "memorial", "MEMORIAL" } }) do
        local on = ui.bview == v[1]
        hr[i + 5]:createButton({ active = true, bgColor = on and TOK.sel or C.panel, highlightColor = TOK.sel })
            :setText(v[2], { halign = "center", color = on and C.value or C.cyan, fontsize = K.font(8) })
        hr[i + 5].handlers.onClick = act(function()
            if v[1] == "honours" then hub.tab, hub.docPage = "DOCTRINE", "HONOURS AND AWARDS"
            else ui.bview = (ui.bview == v[1]) and "board" or v[1] end
        end)
    end
    local ty = y2 + ht:getFullHeight() + SY(6)

    if ui.bview == "roster" then
        -- the classic roster and service record (aic_corps_ui.lua), in the board's centre and right columns
        local function rhead(t, text, span) local r = t:addRow(false, { bgColor = TOK.header }); r[1]:setColSpan(span or 1):createText("  " .. string.upper(K.ascii(text)), { color = TOK.heading, fontsize = K.font(11) }) end
        local function rkv(t, l, v, c) local r = t:addRow(false, {}); r[1]:createText(K.ascii(l), { color = TOK.label }); r[2]:createText(K.ascii(v), { color = c or TOK.value, halign = "right" }) end
        local function rline(t, text, color, span) local r = t:addRow(false, {}); r[1]:setColSpan(span or 2):createText(K.ascii(text), { color = color or TOK.label, wordwrap = true }) end
        A.CorpsRosterDraw(frame, tbl, rhead, rkv, rline, cx, ty, cw, bodyBottom - ty, rx, rw, y2, K, TOK, hub)
        AI_Influence._corpsUITables = tables
        return
    end

    -- ================================================================ UI-25 OFFICES (aic_offices_boardui.lua), centre and right columns
    if ui.bview == "offices" and A.OfficesBoardDraw then
        A.OfficesBoardDraw(frame, tbl, act, cx, ty, cw, bodyBottom - ty, rx, rw, ui, K, C, hub)
        AI_Influence._corpsUITables = tables
        return
    end

    -- ================================================================ EXAM-1 SCHOOL (aic_school_boardui.lua), centre and right columns
    if ui.bview == "school" and A.SchoolBoardDraw then
        A.SchoolBoardDraw(frame, tbl, act, cx, ty, cw, bodyBottom - ty, rx, rw, ui, K, C, hub)
        AI_Influence._corpsUITables = tables
        return
    end

    -- ================================================================ THE MEMORIAL
    if ui.bview == "memorial" and A.LossFilesDraw and tonumber(A.LOSSARC and A.LOSSARC.files) ~= 0 then
        -- CLAUDE (Codex paused) 616 UI-CANVAS-19: the memorial as loss files (aic_lossfile.lua); NAMES ONLY (SETTINGS) keeps the list below
        -- 620 (live 2026-11-13: the loss files drawn over the chain chart and the officer file): the draw ends here, as every
        -- other view's does, and the files take the centre and right columns
        A.LossFilesDraw(frame, cx, ty, (rx + rw) - cx, bodyBottom - ty)
        AI_Influence._corpsUITables = tables
        return
    elseif ui.bview == "memorial" then
        local fallen = A.CorpsFallen(st, ctx.honours, ctx.mia)
        local mt = tbl(4, { x = cx, y = ty, width = cw, maxVisibleHeight = bodyBottom - ty })
        mt:setColWidth(1, SX(84), false)
        mt:setColWidthPercent(2, 34)
        mt:setColWidthPercent(3, 30)
        local svc = 0
        for _, f in ipairs(fallen) do
            local rec = f.token and ctx.honours and ctx.honours[f.token]
            svc = svc + math.max(0, (tonumber(f.d) or 0) - (tonumber(rec and rec.since) or tonumber(f.d) or 0))
        end
        local sr = mt:addRow(false, RBf())
        sr[1]:setColSpan(2):createText("  In Memoriam", { color = C.value, fontsize = K.font(15) })
        local nOff, nCrew = #fallen, 0   -- CLAUDE 584: officers and crew are counted apart
        if A.CorpsFallenCount then nOff, nCrew = A.CorpsFallenCount(fallen) end
        sr[3]:createText(nOff .. " OFFICER" .. ((nOff == 1) and "" or "S") .. " LOST" .. ((nCrew > 0) and ("  " .. nCrew .. " CREW") or ""),
            { color = C.red, fontsize = K.font(8), halign = "right" })
        -- live 233: "1 DAYS OF SERVICE" - one day is singular, as the officer count beside it already is
        sr[4]:createText(svc .. " DAY" .. ((svc == 1) and "" or "S") .. " OF SERVICE  ", { color = C.label, fontsize = K.font(8), halign = "right" })
        if #fallen == 0 then
            local r = mt:addRow(true, {})
            r[1]:setColSpan(4):createText("  No officer of the corps has been lost.", { color = C.label, fontsize = K.font(9) })
        end
        for _, f in ipairs(fallen) do
            local rec = f.token and ctx.honours and ctx.honours[f.token]
            local reg = f.token and ctx.registry and ctx.registry[f.token]
            local rk = (reg and reg.r) or (rec and rec.promos and rec.promos[1] and rec.promos[1].to) or nil
            local ra = mt:addRow(true, { borderBelow = false })
            ra[1]:createIcon("aic_corps_med_unknown_lost", { scaling = false, width = SX(52), height = SX(60), x = SX(14), color = C.white })
            local from = tonumber(rec and rec.since)
            ra[2]:setColSpan(3):createButton({ active = true, scaling = false, height = SX(60), bgColor = C.clear, highlightColor = C.clear, borderColor = C.clear })
                :setText(string.upper(K.ascii(f.crew and "Crew" or (rk and A.CorpsTitle(rk) or "Officer"))), { halign = "left", x = SX(4), y = SY(16), color = C.grey, fontsize = K.font(8) })
                :setText2(K.ascii(f.name or "An officer of the corps"), { halign = "left", x = SX(4), y = -SY(4), color = C.value, fontsize = K.font(13) })
            local rb = mt:addRow(true, { borderBelow = false })
            rb[2]:setColSpan(3):createText(K.ascii(A.CorpsFallenLine and A.CorpsFallenLine(f, from)
                or ("Lost with the " .. tostring(f.ship or "ship") .. ((f.sector and f.sector ~= "") and (" in " .. f.sector) or "")
                    .. ", day " .. tostring(f.d) .. "." .. (from and ("  Served from day " .. from .. ".") or ""))), { color = C.soft, fontsize = K.font(9), wordwrap = true })
            local rack = rec and A.HonoursRack and A.HonoursRack(rec) or {}
            local shown = 0
            local rr = mt:addRow(true, { borderBelow = false })
            for _, rb2 in ipairs(rack) do
                if rb2.kind ~= "insignia" and shown < 2 then
                    shown = shown + 1
                    rr[shown + 1]:createButton({ active = true, scaling = false, height = SY(18), bgColor = C.clear, highlightColor = C.clear, borderColor = C.clear })
                        :setIcon("aic_ribbon_" .. tostring(rb2.code), BI({ width = SX(56), height = SX(14), x = 0, y = math.floor((SY(18) - SX(14)) / 2), color = C.white }))
                        :setText(K.clip(K.ascii(rb2.text), 30), { halign = "left", x = SX(62), color = C.label, fontsize = K.font(7) })
                end
            end
            local words = A.CorpsEulogy and A.CorpsEulogy(f) or nil
            if words then
                local rq = mt:addRow(true, { borderBelow = false })
                rq[2]:setColSpan(3):createText(K.ascii('"' .. words.text .. '"'), { color = C.soft, fontsize = K.font(9), wordwrap = true })
                local rby = mt:addRow(true, { borderBelow = false })
                rby[2]:setColSpan(3):createText(K.ascii("- " .. words.by), { color = C.label, fontsize = K.font(8) })
            end
            mt:addRow(false, { bgColor = C.clear })[1]:setColSpan(4):createText(" ", { fontsize = K.font(4) })
        end
        if hub.keepScroll then hub.keepScroll("corps_memorial", mt) end
        AI_Influence._corpsUITables = tables
        return
    end

    -- ================================================================ THE CHAIN OF COMMAND
    if not root then
        K.note(frame, cx, ty, cw, "No formal command billets yet. Your captains command their own ships; the Officer Corps opens at "
            .. A.CORPS_TIER_NAME[1] .. " when your command reaches a weight of " .. A.CORPS_SCOPE.need[1] .. ".", C.label)
        tables = tables + 1
    else
        ui.sel = (ui.sel and L.byId[ui.sel]) and ui.sel or ui.focus
        local tr = A.CorpsTree(st, ui.focus, AI_Influence.CORPS_BOARD_LEAVES)
        local n = tr.cols * 2
        local bs = tonumber(Helper.borderSize) or 3
        local hc = math.floor((cw - (n - 1) * bs) / n)
        local function spanW(k) return k * hc + (k - 1) * bs end
        local cardW = spanW(2)
        local compact = cardW < SX(200)
        local ct = tbl(n, { x = cx, y = ty, width = cw, backgroundColor = C.panel, maxVisibleHeight = bodyBottom - ty })
        for i = 1, n - 1 do ct:setColWidth(i, hc, false) end
        local function startOf(e) return (e.col - 1) * 2 + 1 + (e.span - 1) end
        local stateCol = { filled = C.cyan, acting = C.amber, vacant = C.lineDim, locked = C.grey, over = C.red }
        local function lineFor(id)
            local s = A.CorpsState(st, id)
            return (s == "acting" and C.amber) or ((s == "vacant" or s == "locked") and C.lineDim) or C.line
        end
        -- the player above it all (or, drilled in, the way back up). A focus with no billet above it - a post kept over the
        -- establishment once the testbed is switched off (live 2026-11-03: the Fleet at E4, "TAB CORPS FAILED ...:562") - sits
        -- under the Commander-in-Chief too; there is no "up" to name.
        local yr = ct:addRow(true, RBf())
        local rootStart = startOf(tr.levels[1][1])
        if ui.focus == root then
            yr[rootStart]:setColSpan(2):createButton({ active = true, scaling = false, height = SY(30), bgColor = C.you, highlightColor = C.you, borderColor = C.green })
                :setText("COMMANDER-IN-CHIEF", { halign = "left", x = SX(10), color = C.green, fontsize = K.font(7) })
                :setText2(K.clip(K.ascii(playerName()), 22), { halign = "right", x = SX(10), color = C.value, fontsize = K.font(10) })
        elseif not (parentOfFocus and L.byId[parentOfFocus]) then
            -- a post above the establishment (the OVER ESTABLISHMENT strip opened it) has nothing above it: the way back is down
            -- to the top of the chart (batch 156 - live, the Fleet view had no way back; the Commander-in-Chief row did nothing)
            yr[rootStart]:setColSpan(2):createButton({ active = true, scaling = false, height = SY(30), bgColor = C.card, highlightColor = C.cardSel, borderColor = C.cyan })
                :setText("BACK TO " .. string.upper(K.clip(K.ascii(tostring((L.byId[root] or {}).scope or "the chart")), 20)), { halign = "center", color = C.cyan, fontsize = K.font(8) })
            yr[rootStart].handlers.onClick = act(function() ui.focus, ui.sel = root, root end)
        else
            yr[rootStart]:setColSpan(2):createButton({ active = true, scaling = false, height = SY(30), bgColor = C.card, highlightColor = C.cardSel, borderColor = C.cyan })
                :setText("UP TO " .. string.upper(K.clip(L.byId[parentOfFocus].scope, 20)), { halign = "center", color = C.cyan, fontsize = K.font(8) })
            yr[rootStart].handlers.onClick = act(function() ui.focus = (A.CorpsState(st, parentOfFocus) ~= "locked") and parentOfFocus or root end)
        end
        -- an occupied post above the establishment is real command (granted while the testbed was on, kept when it went off):
        -- name it under the Commander-in-Chief so it never vanishes from the chart, and let it be opened (live 2026-11-03: the
        -- Admiral of the Fleet was missing at E4 while Flotilla 1's ships "answer to Akira Jackson")
        if ui.focus == root then
            local over, p, guard = nil, L.byId[root] and L.byId[root].parent, 0
            while p and L.byId[p] and guard < 8 do
                if st.seat[p] and A.CorpsState(st, p) == "over" then over = p end
                p, guard = L.byId[p].parent, guard + 1
            end
            if over then
                local ob, oocc = L.byId[over], st.seat[over]
                local orow = ct:addRow(true, RBf())
                orow[rootStart]:setColSpan(2):createButton({ active = true, scaling = false, height = SY(30), bgColor = C.card, highlightColor = C.cardSel, borderColor = C.red })
                    :setText("OVER ESTABLISHMENT", { halign = "left", x = SX(10), color = C.red, fontsize = K.font(7) })
                    -- rank and name only, 22 at most: at 30 ("ADMIRAL Akira Jackson - the...") it ran over the label in game
                    -- (batch 154); the card it opens names the post
                    :setText2(K.clip(K.ascii(string.upper(A.CorpsTitle(ob.rank)) .. " " .. tostring(oocc.n or "?")), 22),
                        { halign = "right", x = SX(10), color = C.value, fontsize = K.font(9) })
                orow[rootStart].handlers.onClick = act(function() ui.focus, ui.sel = over, over end)
                log("CHAIN over-establishment post shown: " .. tostring(over) .. " " .. tostring(oocc.n))
            end
        end
        local function stub(row, start, col, hgt)
            row[start]:setColSpan(2):createIcon("solid", { scaling = false, width = SX(2), height = hgt, x = math.floor(cardW / 2) - 1, color = col })
        end
        -- the chart fills the column: everything with a set height grows together (cards, medallions, lines), up to 1.45x
        local patchH = SX(54) + K.rowH(1) + SY(24)
        local est = 3 * (SY(compact and 44 or 56) + K.rowH(1) + SY(18) + SY(20)) + 2 * (2 * SY(12) + SY(2)) + SY(30) + SY(12) + SY(20) + K.rowH(1)
        local vs = math.max(1, math.min(1.45, (bodyBottom - ty - patchH) / math.max(1, est)))
        local JH = math.floor(SY(12) * vs)
        stub(ct:addRow(false, RBf()), rootStart, C.line, JH)

        -- one level of cards: four rows that read as one card each
        local function cardRows(entries)
            local R1, R2, R3, R4 = ct:addRow(true, RBf()), ct:addRow(true, RBf()), ct:addRow(true, RBf()), ct:addRow(true, RBf())
            for _, e in ipairs(entries) do
                if e.id then
                    local s0 = startOf(e)
                    local b, s, occ = L.byId[e.id], A.CorpsState(st, e.id), st.seat[e.id]
                    local sel = ui.sel == e.id
                    local pick = act(function() ui.sel, ui.pend, ui.msg, ui.reviewFor = e.id, nil, nil, nil end)
                    local function cell(row) row[s0]:setColSpan(2); return row[s0] end
                    local H1 = math.floor(SY(compact and 44 or 56) * vs)
                    if occ then
                        local o = byTok[occ.t]
                        local bg = sel and C.cardSel or C.card
                        local ring = occ.a and C.amber or C.cyan
                        local mh = H1 - SY(8)
                        local mw = math.floor(mh * 52 / 60)
                        local tx = mw + SX(14)
                        local rk = occ.r or b.rank
                        local c1 = cell(R1)
                        -- DEC-97 the rank insignia in the look SETTINGS chose: acting in amber, the open file's officer in cyan.
                        -- An acting officer wears the post's insignia, marked acting (the canvas: Yannet Keppel, acting commodore,
                        -- wears the commodore's star in amber); live 247 drew the holder's own Lieutenant arrowhead instead.
                        local insig = A.CorpsInsignia(occ.a and b.rank or rk, occ.a and "acting" or (sel and "sel" or "conf"), "small")
                        local wide = (not compact) and insig
                        c1:createButton({ active = true, scaling = false, height = H1, bgColor = bg, highlightColor = C.cardSel, borderColor = sel and C.cyan or bg })
                            :setIcon(A.CorpsMedallion(o and o.race, occ.a and "acting" or "conf"), BI({ width = mw, height = mh, x = SX(6), y = math.floor((H1 - mh) / 2), color = C.white }))
                            -- live 248: the 30-px list icon was too small to read; at 40 px the rank line gives it room (22 letters)
                            :setText(K.clip(string.upper(A.CorpsTitle(b.rank)) .. (occ.a and " - ACTING" or ""), compact and 16 or (wide and 22 or 26)),
                                { halign = "left", x = tx, y = math.floor(H1 / 4), color = occ.a and C.amber or C.label, fontsize = K.font(7) })
                            :setText2(K.clip(K.ascii(occ.n or "?"), compact and 14 or 22), { halign = "left", x = tx, y = -SY(6), color = C.value, fontsize = K.font(compact and 9 or 11) })
                        if wide then
                            c1:setIcon2(insig, BI({ width = SX(40), height = SX(27), x = cardW - SX(46), y = SY(3), color = C.white }))
                        end
                        c1.handlers.onClick = pick
                        cell(R2):createText(K.clip(K.ascii(b.scope), 30), { color = C.label, fontsize = K.font(7), x = tx, cellBGColor = bg })
                        local stt = A.CorpsStatusOf(o)
                        local c3 = cell(R3)
                        c3:createButton({ active = true, scaling = false, height = math.floor(SY(18) * vs), bgColor = bg, highlightColor = C.cardSel, borderColor = bg })
                            :setIcon("aic_corps_dot", BI({ width = SX(7), height = SX(7), x = tx, y = math.floor((math.floor(SY(18) * vs) - SX(7)) / 2), color = tone(stt.pip) }))
                            :setText(K.clip(K.ascii(stt.text), compact and 20 or 34), { halign = "left", x = tx + SX(12), color = C.soft, fontsize = K.font(7) })
                        c3.handlers.onClick = pick
                        -- the footer: his ship (CHAIN), the force under him (READINESS), or his bonds (BONDS)
                        local foot, fcol = K.ascii(tostring(o and o.ship or occ.s or "")), C.label
                        if ui.lens == "readiness" then
                            local f = A.CorpsCommandForce(st, e.id, officers)
                            foot = (f.total > 0) and ("S" .. f.s .. "  M" .. f.m .. "  L" .. f.l .. "  XL" .. f.xl) or "no ships under command"
                            if o and o.hull then foot = foot .. " - hull " .. math.floor(o.hull) .. "%" end
                        elseif ui.lens == "bonds" then
                            foot, fcol = "no bonds on record", C.grey
                            for _, bd in ipairs(ctx.bonds) do
                                if bd.a == occ.t or bd.b == occ.t then
                                    local other = (bd.a == occ.t) and bd.bn or bd.an
                                    foot, fcol = ((bd.kind == "mentor") and ((bd.a == occ.t) and "mentor to " or "protege of ") or ((bd.kind == "rivalry") and "rival of " or ((bd.kind == "comrades") and "fought beside " or "served with ")))
                                        .. K.ascii(tostring(other)), BONDTONE[bd.kind]
                                    break
                                end
                            end
                        end
                        local c4 = cell(R4)
                        c4:createButton({ active = true, scaling = false, height = math.floor(SY(20) * vs), bgColor = bg, highlightColor = C.cardSel, borderColor = bg })
                            :setText(K.clip(foot, compact and 22 or 34), { halign = "left", x = SX(8), color = fcol, fontsize = K.font(7) })
                        local rack = (ctx.honours and A.HonoursRack) and A.HonoursRack(ctx.honours[occ.t]) or {}
                        for _, rr in ipairs(rack) do
                            if rr.kind ~= "insignia" and not compact then
                                c4:setIcon2("aic_ribbon_" .. tostring(rr.code), BI({ width = SX(28), height = SX(7), x = cardW - SX(34), y = math.floor((math.floor(SY(20) * vs) - SX(7)) / 2), color = C.white }))
                                break
                            end
                        end
                        c4.handlers.onClick = pick
                    else
                        local open = (s == "vacant") and #A.CorpsCandidatesShown(st, e.id, officers, ctx.registry) or 0   -- CLAUDE CORPS-RP-1
                        local ring = (s == "locked") and C.grey or ((open > 0) and C.cyan or C.vacRing)
                        local bg = sel and C.vacSel or C.vac
                        local c1 = cell(R1)
                        local ms = H1 - SY(12)
                        c1:createButton({ active = true, scaling = false, height = H1, bgColor = bg, highlightColor = C.vacSel, borderColor = sel and C.cyan or ring })
                            :setIcon((open > 0) and "aic_corps_med_vacant_open" or "aic_corps_med_vacant", BI({ width = ms, height = ms, x = SX(8), y = math.floor((H1 - ms) / 2), color = C.white }))
                            :setText((s == "locked") and "LOCKED" or ((s == "over") and "OVER ESTABLISHMENT" or "OPEN BILLET"), { halign = "left", x = ms + SX(18), y = math.floor(H1 / 4), color = ring, fontsize = K.font(7) })
                            :setText2(A.CorpsTitle(b.rank), { halign = "left", x = ms + SX(18), y = -SY(6), color = C.value, fontsize = K.font(compact and 9 or 10) })
                        c1.handlers.onClick = pick
                        cell(R2):createText(K.clip(K.ascii(b.scope), 30), { color = C.label, fontsize = K.font(7), x = ms + SX(18), cellBGColor = bg })
                        local note = (s == "locked") and ("opens at a larger establishment") or ((open > 0) and (open .. " eligible - appoint one >") or "nobody eligible yet")
                        local c3 = cell(R3)
                        c3:createButton({ active = true, scaling = false, height = math.floor(SY(18) * vs), bgColor = bg, highlightColor = C.vacSel, borderColor = bg })
                            :setText(note, { halign = "left", x = SX(8), color = ring, fontsize = K.font(7) })
                        c3.handlers.onClick = pick
                        cell(R4):createText(" ", { fontsize = K.font(4), cellBGColor = bg })
                    end
                end
            end
        end
        -- the lines from one level to the next: the parent's stub, one bar across its children, a stub into each child
        local function joints(parents, kids)
            local any = false
            for _, k in ipairs(kids) do if k.id then any = true end end
            if not any then return end
            local J1, J2, J3 = ct:addRow(false, RBf()), ct:addRow(false, RBf()), ct:addRow(false, RBf())
            for _, p in ipairs(parents) do
                local mine = {}
                for _, k in ipairs(kids) do if k.id and (k.parent == p.id or (not k.parent and #parents == 1)) then mine[#mine + 1] = k end end
                if p.id and #mine > 0 then
                    stub(J1, startOf(p), lineFor(p.id), JH)
                    local fs, ls = startOf(mine[1]), startOf(mine[#mine])
                    if ls > fs then
                        local wspan = ls - fs + 2
                        J2[fs]:setColSpan(wspan):createIcon("solid", { scaling = false, width = spanW(wspan) - cardW + SX(2), height = SY(2), x = math.floor(cardW / 2) - 1, color = C.line })
                    else
                        stub(J2, fs, C.line, SY(2))
                    end
                    for _, k in ipairs(mine) do stub(J3, startOf(k), lineFor(k.id), JH) end
                end
            end
        end
        local lv1, lv2, lv3 = tr.levels[1], tr.levels[2], tr.levels[3]
        for _, e in ipairs(lv2) do e.parent = ui.focus end
        cardRows(lv1)
        joints(lv1, lv2)
        cardRows(lv2)
        joints(lv2, lv3)
        cardRows(lv3)
        -- the lieutenants (the level below the chart), as chips under their commander, and the officers without a post
        local chips = ct:addRow(true, RBf())
        local anyChip = false
        for _, e in ipairs(lv3) do
            if e.id and A.CorpsState(st, e.id) ~= "locked" then
                local names = {}
                for _, cid in ipairs(A.CorpsVisibleChildren(st, e.id)) do if st.seat[cid] then names[#names + 1] = st.seat[cid].n end end
                if #names > 0 then
                    anyChip = true
                    local s0 = startOf(e)
                    chips[s0]:setColSpan(2):createButton({ active = true, scaling = false, height = SY(20), bgColor = C.card, highlightColor = C.cardSel, borderColor = C.lineDim })
                        :setText(K.clip(K.ascii(names[1]), 18) .. ((#names > 1) and ("  +" .. (#names - 1)) or ""), { halign = "left", x = SX(8), color = C.soft, fontsize = K.font(7) })
                    chips[s0].handlers.onClick = act(function() ui.focus, ui.sel = e.id, e.id end)
                end
            end
        end
        if not anyChip then chips[1]:createText(" ", { fontsize = K.font(4) }) end
        local unposted = 0
        for _, o in ipairs(A.CorpsOfficerList and A.CorpsOfficerList(st, officers) or officers) do if not st.by[o.token] then unposted = unposted + 1 end end   -- CLAUDE NCM-1 UI
        local ur = ct:addRow(true, RBf())
        ur[1]:setColSpan(n):createButton({ active = true, bgColor = C.clear, highlightColor = C.track, borderColor = C.clear })
            :setText(unposted .. " officer" .. ((unposted == 1) and "" or "s") .. " without a post - open the roster", { halign = "left", x = SX(10), color = C.label, fontsize = K.font(8) })
        ur[1].handlers.onClick = act(function() ui.bview = "roster" end)
        ty = ty + ct:getFullHeight() + SY(8)

        -- ============================================================ SQUADRON COLOURS (or, under BONDS, the bonds themselves)
        local bh = bodyBottom - ty
        if bh > SY(60) then
            if ui.lens == "bonds" then
                local bt = tbl(3, { x = cx, y = ty, width = cw, maxVisibleHeight = bh })
                bt:setColWidth(1, SX(40), false)
                bt:setColWidthPercent(2, 40)
                local r0 = bt:addRow(false, { bgColor = C.head })
                r0[1]:setColSpan(3):createText("  BONDS IN THE CORPS", { color = C.value, fontsize = K.font(9), cellBGColor = C.head })
                if #ctx.bonds == 0 then
                    local r = bt:addRow(true, {})
                    r[1]:setColSpan(3):createText("  No mentors, rivals, shipmates or comrades on record yet.", { color = C.label, fontsize = K.font(8) })
                end
                for _, bd in ipairs(ctx.bonds) do
                    local r = bt:addRow(true, {})
                    r[1]:createIcon("solid", { scaling = false, width = SX(22), height = SY(2), x = SX(8), y = SY(9), color = BONDTONE[bd.kind] })
                    r[2]:createText(K.ascii(tostring(bd.an) .. " and " .. tostring(bd.bn)), { color = C.value, fontsize = K.font(8) })
                    r[3]:createText(K.ascii(bd.label .. (bd.since and (", " .. A.CorpsDaysWord(bd.since, ctx.day, "for")) or "")), { color = BONDTONE[bd.kind], fontsize = K.font(8) })
                end
            else
                local picks = {}
                for _, e in ipairs(lv1) do if e.id then picks[#picks + 1] = e.id end end
                for _, e in ipairs(lv2) do if e.id and #picks < 4 then picks[#picks + 1] = e.id end end
                for _, e in ipairs(lv3) do if e.id and #picks < 4 and st.seat[e.id] then picks[#picks + 1] = e.id end end
                local pt = tbl(8, { x = cx, y = ty, width = cw, maxVisibleHeight = bh })
                local pw = SX(60)
                for i = 1, 7, 2 do pt:setColWidth(i, pw, false) end
                for i = 2, 6, 2 do pt:setColWidth(i, math.floor((cw - pw * 4 - bs * 7) / 4), false) end
                local p1, p2 = pt:addRow(true, RBf()), pt:addRow(false, RBf())   -- p1 holds buttons: selectable
                for i, bid in ipairs(picks) do
                    local b, occ = L.byId[bid], st.seat[bid]
                    local o = occ and byTok[occ.t]
                    local sch = A.CorpsPatch(bid, occ ~= nil)
                    local edge = SCHEME_EDGE[sch]
                    local named = o and o.factory == false and o.ship and o.ship ~= ""
                    p1[i * 2 - 1]:createIcon("aic_corps_patch_" .. sch, { scaling = false, width = SX(50), height = SX(54), x = SX(4), color = C.white })
                        :setText(A.CorpsMark(b.scope), { halign = "left", x = SX(4) + math.max(0, math.floor((SX(50) - #A.CorpsMark(b.scope) * K.font(8) * 0.62) / 2)), y = SY(6), color = edge, fontsize = K.font(8) })
                    p1[i * 2]:createButton({ active = true, scaling = false, height = SX(54), bgColor = C.clear, highlightColor = C.clear, borderColor = C.clear })
                        :setText(named and string.upper(K.clip(K.ascii(o.ship), 18)) or "- - -", { halign = "left", x = SX(4), y = SY(14), color = edge, fontsize = K.font(9) })
                        :setText2(K.clip(K.ascii(b.scope .. (occ and (" - " .. tostring(occ.n)) or " - no commander")), 30), { halign = "left", x = SX(4), y = -SY(4), color = C.label, fontsize = K.font(7) })
                    local motto = A.CorpsMotto and A.CorpsMotto(bid, occ) or nil
                    p2[i * 2 - 1]:setColSpan(2):createText(K.clip(K.ascii(motto and ('"' .. motto .. '"') or (occ and (named and "No motto yet." or "Colours not chosen - the flagship has no name.") or "Colours chosen by its first commander.")), 44),
                        { color = motto and C.soft or C.grey, fontsize = K.font(7) })
                end
                if #picks == 0 then p1[1]:setColSpan(8):createText("  No commands to fly colours yet.", { color = C.label, fontsize = K.font(8) }) end
            end
        end
    end

    -- ================================================================ THE OFFICER FILE / THE OPEN BILLET
    local fth = bodyBottom - y2
    if hub.overComm then fth = math.max(K.rowH(6), math.min(fth, math.floor((Helper.viewHeight or 1080) * 0.62) - y2)) end
    local ft = tbl(12, { x = rx, y = y2, width = rw, maxVisibleHeight = fth })
    local fw = math.floor(rw / 12)
    for i = 1, 11 do ft:setColWidthPercent(i, 8.33) end
    local id = ui.sel
    local b, s, occ = id and L.byId[id], id and A.CorpsState(st, id), id and st.seat[id]
    local fh = ft:addRow(false, { bgColor = C.head })
    fh[1]:setColSpan(12):createText("  " .. (occ and "OFFICER FILE" or "OPEN BILLET"), { color = C.value, fontsize = K.font(10), cellBGColor = C.head })
    local function fline(text, col, fs, bg)
        local r = ft:addRow(true, { borderBelow = false })
        r[1]:setColSpan(12):createText(K.ascii(text), { color = col or C.label, fontsize = fs or K.font(8), wordwrap = true, cellBGColor = bg })
        return r
    end
    local function label(text)
        local r = ft:addRow(false, { borderBelow = false })
        r[1]:setColSpan(12):createText(text, { color = C.label, fontsize = K.font(7) })
    end
    if not b then
        fline("  Select a seat on the chart.", C.label)
    elseif occ then
        local f = A.CorpsFile(st, occ.t, officers, ctx)
        local o = byTok[occ.t]
        local cd = card(occ.t)
        local ring = occ.a and C.amber or C.cyan
        -- head: the medallion, his name, his rank and command
        local HH = SY(86)
        local mh = HH - SY(8)
        local mw = math.floor(mh * 52 / 60)
        -- DEC-97 the large insignia at the head of the file, in the look SETTINGS chose (the name gives it room)
        local big = A.CorpsInsignia(occ.a and b.rank or (occ.r or b.rank), occ.a and "acting" or "conf", "large")   -- acting: the post's insignia
        local hr0 = ft:addRow(true, { borderBelow = false })
        hr0[1]:setColSpan(12):createButton({ active = true, scaling = false, height = HH, bgColor = C.clear, highlightColor = C.clear, borderColor = C.clear })
            :setIcon(f and f.medallion or A.CorpsMedallion(nil, occ.a and "acting" or "conf"), BI({ width = mw, height = mh, x = SX(8), y = SY(4), color = C.white }))
            :setText(K.clip(K.ascii(occ.n or "?"), big and 20 or 26), { halign = "left", x = mw + SX(20), y = SY(16), color = C.value, fontsize = K.font(14) })
            :setText2(K.clip(K.ascii(f and f.rankLine or ""), big and 32 or 40), { halign = "left", x = mw + SX(20), y = -SY(10), color = ring, fontsize = K.font(8) })
        if big then
            local asp = A.CorpsInsigniaAspect and A.CorpsInsigniaAspect("large") or 1
            local ih = (asp > 2) and SY(34) or ((asp > 1.2) and SY(40) or SY(64))
            local iw = math.floor(ih * asp)
            hr0[1]:setIcon2(big, BI({ width = iw, height = ih, x = rw - iw - SX(12), y = math.floor((HH - ih) / 2), color = C.white }))
        end
        if f and f.tour then
            local r = ft:addRow(true, { borderBelow = false })
            r[1]:setColSpan(12):createText(K.ascii(f.tour), { color = C.label, fontsize = K.font(8), x = mw + SX(20) })
        end
        if f then
            local r = ft:addRow(true, { borderBelow = false })
            r[1]:setColSpan(12):createButton({ active = true, scaling = false, height = SY(20), bgColor = C.clear, highlightColor = C.clear, borderColor = C.clear })
                :setIcon("aic_corps_dot", BI({ width = SX(8), height = SX(8), x = mw + SX(20), y = math.floor((SY(20) - SX(8)) / 2), color = tone(f.status.pip) }))
                :setText(K.clip(K.ascii(f.status.text), 44), { halign = "left", x = mw + SX(34), color = C.soft, fontsize = K.font(8) })
        end
        -- his line, in his own voice (cached; asked for in the background). Live 322: the line arrived, or changed, after the file
        -- opened and its wrapped height pushed HAIL down under the cursor (two missed clicks) - the slot is always QUOTE_LINES high,
        -- reserved before the line arrives, and the line is clipped to fit it (textLines' own conservative glyph width)
        local quote = A.CorpsVoiceLine and A.CorpsVoiceLine(occ.t, o, f, ui.cards[occ.t]) or nil
        if f then
            local QUOTE_LINES = 3
            local r = ft:addRow(true, { borderBelow = false })
            local px = math.max(4, Helper.scaleX(math.floor(9 * 0.95)))   -- live 325/332: 0.62 and 0.78 still let ~140 characters wrap to four (measured ~40 a line)
            local budget = math.max(24, QUOTE_LINES * math.max(12, math.floor((rw - fw) / px)) - 4)
            local q = quote and K.clip(K.ascii('"' .. quote .. '"'), budget) or " "
            -- live 324: three lines of the line's own font stand taller than three standard rows (HAIL still moved ~one line) -
            -- the slot is three of the quote's lines, with room to spare, so the row never grows when the line arrives
            r[1]:createIcon("solid", { scaling = false, width = SX(2), height = math.floor(K.rowH(QUOTE_LINES) * 1.6), x = math.floor(fw / 2), color = quote and ring or C.clear })
            r[2]:setColSpan(11):createText(q, { color = C.soft, fontsize = K.font(9), wordwrap = true })
        end
        local cv = A.ClearanceRecordView and A.ClearanceRecordView(cd)
        if cv then
            label(" SECURITY CLEARANCE")
            fline("  " .. cv.level .. " - " .. cv.status, cv.tone == "warn" and C.amber or C.soft, K.font(8))
            if cv.pending then fline("  " .. cv.pending, C.amber, K.font(7)) end
        end
        -- traits
        local tw = A.CorpsTraitWords(type(cd) == "table" and cd.dnd or nil)
        local ta, tb = ft:addRow(false, { borderBelow = false }), ft:addRow(true, {})
        for i, t in ipairs(tw) do
            local c0 = (i - 1) * 3 + 1
            ta[c0]:setColSpan(3):createText(" " .. t.k, { color = C.label, fontsize = K.font(6), cellBGColor = C.card })
            tb[c0]:setColSpan(3):createText(" " .. t.v, { color = t.unknown and C.grey or (t.warn and C.amber or C.value), fontsize = K.font(9), cellBGColor = C.card })
        end
        -- skills, as five diamonds each (the engine's 0..15)
        if f and #f.skills > 0 then
            for i = 1, #f.skills, 2 do
                local r = ft:addRow(true, { borderBelow = false })
                for j = 0, 1 do
                    local sk = f.skills[i + j]
                    if sk then
                        local pipsN = math.max(0, math.min(5, math.floor((tonumber(sk.v) or 0) / 3 + 0.5)))
                        local half = math.floor(rw / 2)
                        r[1 + j * 6]:setColSpan(6):createButton({ active = true, scaling = false, height = SY(18), bgColor = C.clear, highlightColor = C.clear, borderColor = C.clear })
                            :setText(sk.k, { halign = "left", x = SX(4), color = C.label, fontsize = K.font(8) })
                            :setIcon("aic_corps_pips_" .. pipsN, BI({ width = SX(66), height = SX(12), x = half - SX(76), y = math.floor((SY(18) - SX(12)) / 2), color = C.white }))
                    end
                end
            end
        end
        -- the record: three numbers
        if f then
            local rv, rk2 = ft:addRow(false, { borderBelow = false }), ft:addRow(false, {})
            for i, rr in ipairs(f.record) do
                rv[(i - 1) * 4 + 1]:setColSpan(4):createText(rr.v .. "  ", { color = C.value, fontsize = K.font(12), halign = "right" })
                rk2[(i - 1) * 4 + 1]:setColSpan(4):createText(rr.k .. "  ", { color = C.label, fontsize = K.font(6), halign = "right" })
            end
            -- his ribbons
            local shown = 0
            for _, rr in ipairs(f.ribbons or {}) do
                if rr.kind ~= "insignia" and shown < 3 then
                    shown = shown + 1
                    local r = ft:addRow(true, { borderBelow = false })
                    r[1]:setColSpan(12):createButton({ active = true, scaling = false, height = SY(16), bgColor = C.clear, highlightColor = C.clear, borderColor = C.clear })
                        :setIcon("aic_ribbon_" .. tostring(rr.code), BI({ width = SX(40), height = SX(10), x = SX(4), y = math.floor((SY(16) - SX(10)) / 2), color = C.white }))
                        :setText(K.clip(K.ascii(rr.text), 46), { halign = "left", x = SX(52), color = C.soft, fontsize = K.font(7) })
                end
            end
            -- career: dots along a line, the present one amber
            local car = {}
            for i = math.min(6, #f.career), 1, -1 do car[#car + 1] = f.career[i] end
            if #car > 0 then
                label(" CAREER")
                local per = math.max(2, math.floor(12 / math.max(1, #car)))
                local cdots, cr, cdd = ft:addRow(false, { borderBelow = false }), ft:addRow(false, { borderBelow = false }), ft:addRow(false, {})
                for i, c in ipairs(car) do
                    local c0 = (i - 1) * per + 1
                    if c0 <= 12 then
                        local spanC = math.min(per, 13 - c0)
                        local cwid = fw * spanC
                        cdots[c0]:setColSpan(spanC):createIcon("aic_corps_dot", { scaling = false, width = SX(10), height = SX(10), x = math.floor(cwid / 2 - SX(5)), color = (i == #car) and C.amber or C.line })
                        cr[c0]:setColSpan(spanC):createText(K.ascii(c.r), { halign = "center", color = C.value, fontsize = K.font(7) })
                        cdd[c0]:setColSpan(spanC):createText(K.ascii(c.d), { halign = "center", color = C.label, fontsize = K.font(6) })
                    end
                end
            end
            -- #878 the PATH: his next rank and what stands between him and it (the regulations' own words), and what moves each
            if A.CareerProjection and A.CareerPathLines then
                local proj = A.CareerProjection(ctx.honours and ctx.honours[occ.t], (o and A.CorpsRankOf) and A.CorpsRankOf(o, ctx.registry) or occ.r, o, st, day)
                -- live #1107b390: with a CO review under way the path no longer says "given in person" (the task line says who decides)
                local enP = A._career and A._career.endorse and A._career.endorse[occ.t]
                local inReview = type(enP) == "table" and enP.reviewState ~= nil and proj and enP.rank == proj.next
                for i, ln in ipairs(A.CareerPathLines(proj)) do
                    local txt = ln.text
                    if i == 1 and inReview and proj.ready then txt = "Ready for " .. ((A.CorpsTitle and A.CorpsTitle(proj.next)) or tostring(proj.next)) .. "." end
                    if i <= 6 then fline("  " .. txt, tone(ln.tone), K.font(7)) end
                end
                local task = A.CareerTaskLine and A.CareerTaskLine(occ.t) or nil
                if task then fline("  " .. task, C.cyan, K.font(7)) end
            end
            -- CLAUDE (Codex paused) 587 RANK-STYLE-1 part 2: orders carried down his chain, orders given around him (aic_bypass.lua)
            local chainLine = A.BypassRecordLine and A.BypassRecordLine(st, occ.t) or nil
            if chainLine then fline("  " .. chainLine, C.soft, K.font(7)) end
            -- bonds
            for i, bd in ipairs(f.bonds or {}) do
                if i <= 3 then
                    local r = ft:addRow(true, { borderBelow = false })
                    r[1]:setColSpan(12):createButton({ active = true, scaling = false, height = SY(18), bgColor = C.clear, highlightColor = C.clear, borderColor = C.clear })
                        :setIcon("solid", BI({ width = SX(18), height = SY(2), x = SX(4), y = math.floor(SY(18) / 2) - 1, color = BONDTONE[bd.kind] }))
                        :setText(K.clip(K.ascii(bd.t .. "  " .. bd.who), 48), { halign = "left", x = SX(30), color = C.value, fontsize = K.font(8) })
                end
            end
            -- the watch
            local wtext = (#(f.watch or {}) > 0) and table.concat(f.watch, " ") or "Nothing on file."
            local r = ft:addRow(true, {})
            local lines = (K.textLines and K.textLines(wtext, rw - fw)) or 1
            r[1]:createIcon("aic_corps_watch", { scaling = false, width = SX(16), height = SX(16), x = math.floor((fw - SX(16)) / 2), color = C.label, cellBGColor = C.watch })
            r[2]:setColSpan(11):createText(K.ascii(wtext), { color = C.soft, fontsize = K.font(8), wordwrap = true, cellBGColor = C.watch, minRowHeight = K.rowH(lines) })
        end
        -- CLAUDE SPEC-EMERGENCE-1 E1 (#175, Ken 2026-11-29): STANDING ORDERS - what he does with his own command without asking.
        -- Each button cycles one order (aic_standing.lua); the full words go in the line under them.
        if o and A.StandingIntent and tostring(o.seed or "") ~= "" then
            local skey = tostring(o.seed)
            local si = A.StandingIntent(skey)
            label(" STANDING ORDERS")
            local sr = ft:addRow(true, {})
            for k, fld in ipairs({ "mission", "roe", "leash" }) do
                local c0 = (k - 1) * 4 + 1
                sr[c0]:setColSpan(4)
                btn(sr[c0], A.STANDING_SHORT[fld][si[fld]], si.set and C.cyan or C.label, false, function()
                    local okS, lineS = A.StandingCycle(skey, fld)
                    ui.msg, ui.msgBad = okS and (tostring(occ.n) .. ": " .. tostring(lineS)) or ("Not changed: " .. tostring(lineS)), not okS
                end, K.font(7))
            end
            fline("  " .. A.StandingLine(skey) .. (si.set and "" or " (default)"), C.soft, K.font(7))
        end
        -- actions
        local ar = ft:addRow(true, {})
        local acts = { { "HAIL", C.cyan, function()
            local ok, why = A.CorpsHail(tostring(o and o.seed or ""), occ.n)
            if not ok then ui.msg, ui.msgBad = why, true end
        end } }
        local ownRank = (o and A.CorpsRankOf) and A.CorpsRankOf(o, ctx.registry) or occ.r
        local RNk = {}
        for i, k in ipairs(A.CORPS_RANKS or {}) do RNk[k] = i end
        if occ.a and (RNk[tostring(ownRank)] or 0) < (RNk[b.rank] or 99) then
            fline("  A " .. A.CorpsTitle(ownRank) .. " cannot be confirmed as " .. A.CorpsTitle(b.rank) .. " - promote first, in person.", C.amber, K.font(7))
        elseif occ.a then
            local key = "conf|" .. id
            local armed = ui.pend and ui.pend.kind == key
            acts[#acts + 1] = { armed and "CONFIRM?" or ("CONFIRM AS " .. string.upper(A.CORPS_ABBR[b.rank] or b.rank)), C.amber, function()
                if not armed then ui.pend = { kind = key }; return end
                ui.pend = nil
                local ok, why = A.AppointConfirmLive(id, ownRank)
                ui.msg, ui.msgBad = ok and (tostring(occ.n) .. " confirmed in " .. b.scope .. ".") or ("Not done: " .. tostring(why)), not ok
            end, true }
        end
        local rkey = "rel|" .. id
        local rarmed = ui.pend and ui.pend.kind == rkey
        acts[#acts + 1] = { rarmed and "RELIEVE?" or "RELIEVE", C.red, function()
            if not rarmed then ui.pend = { kind = rkey }; return end
            ui.pend = nil
            -- #886/#887 S1 (Personnel Core v2 4.9): the one relief entry - his senior subordinate succeeds ACTING, it is announced
            if A.PersonnelRelieve then
                local okR, whyR = A.PersonnelRelieve(id, { why = "", by = "order of the Commander-in-Chief", kind = "relief" })
                ui.msg, ui.msgBad = okR and (tostring(occ.n) .. " relieved of " .. b.scope .. ".") or ("Not done: " .. tostring(whyR)), not okR
            else
                A.CorpsUnpost(id, "relieved by the player")
                ui.msg, ui.msgBad = tostring(occ.n) .. " relieved of " .. b.scope .. ".", false
            end
        end }
        -- EXAM-1: set them the convoy escort exam (CORPS > SCHOOL sets it, replays it and keeps the record)
        if o and A.ExamStart then acts[#acts + 1] = { "EXAM", C.cyan, function() ui.schoolFor, ui.schoolSel, ui.bview, ui.schoolView, ui.pend = o, o.token, "school", "school", nil end } end
        acts[#acts + 1] = { "DOSSIER", C.cyan, function() ui.bview, ui.selOfficer = "roster", occ.t end }
        -- two a row: four in one row clipped "CONFIRM AS CDRE" (live)
        for i, a in ipairs(acts) do
            local row = ar
            if i > 2 then
                if i % 2 == 1 then ui._actRow = ft:addRow(true, {}) end
                row = ui._actRow
            end
            local c0 = ((i - 1) % 2) * 6 + 1
            row[c0]:setColSpan(6)
            btn(row[c0], a[1], a[2], a[4], a[3], K.font(7))
        end
        ui._actRow = nil
        if #A.CorpsVisibleChildren(st, id) > 0 and id ~= ui.focus then
            local r = ft:addRow(true, {})
            btn(r[1]:setColSpan(12), "SHOW " .. string.upper(K.clip(b.scope, 20)) .. " ON THE CHART", C.cyan, false, function() ui.focus = id end, K.font(7))
        end
        if occ.a then
            local r = ft:addRow(true, {})
            btn(r[1]:setColSpan(12), (ui.reviewFor == id) and "HIDE THE APPOINTMENT REVIEW" or "APPOINTMENT REVIEW", C.amber, false,
                function() ui.reviewFor = (ui.reviewFor ~= id) and id or nil end, K.font(7))
        end
        if ui.msg then fline("  " .. ui.msg, ui.msgBad and C.red or C.green) end
        -- the appointment review (an acting command): the superior's advice, then confirm him or appoint another
        if occ.a and ui.reviewFor == id and A.AppointList then
            label(" APPOINTMENT REVIEW")
            local rv = st.review and st.review[id]
            if rv and rv.pick then fline(" " .. tostring(rv.by) .. (rv.pick == "wait" and " advises waiting: " or (" recommends " .. tostring(rv.pick) .. ": ")) .. tostring(rv.reason), C.soft)
            elseif rv and rv.none then fline(" No officer above this command - the decision is yours alone.", C.label)
            else fline(" Awaiting the review of the officer above this command.", C.label) end
            for _, c in ipairs(A.AppointList(st, id, officers, ctx.registry)) do
                local oo = c.o
                local key = "app|" .. id .. "|" .. tostring(oo.token)
                local armed = ui.pend and ui.pend.kind == key
                local r = ft:addRow(true, { borderBelow = false })
                r[1]:setColSpan(8):createText(" " .. K.clip(K.ascii(oo.name), 26) .. (c.incumbent and "  (acting)" or ""), { color = c.incumbent and C.amber or C.value, fontsize = K.font(8) })
                r[9]:setColSpan(4)
                btn(r[9], armed and "CONFIRM?" or (c.incumbent and "CONFIRM" or "APPOINT"), c.incumbent and C.amber or C.cyan, armed, function()
                    if not armed then ui.pend = { kind = key }; return end
                    ui.pend = nil
                    local ok, why
                    if c.incumbent then ok, why = A.AppointConfirmLive(id, c.rank) else ok, why = A.AppointReplaceLive(id, oo, c.rank, c.acting) end
                    ui.msg, ui.msgBad = ok and (tostring(oo.name) .. (c.incumbent and " confirmed in " or " appointed to ") .. b.scope .. ".") or ("Not done: " .. tostring(why)), not ok
                end, K.font(7))
                if A.AppointEvidence then fline("   " .. A.AppointEvidence(oo, c.rank), C.label, K.font(7)) end
            end
        end
    else
        -- an open (or locked) seat: what its emptiness costs, and who could take it
        fline("  " .. A.CorpsTitle(b.rank) .. " - " .. b.scope, C.value, K.font(14))
        if s == "locked" then
            fline("  Closed: the command it would lead is not yet large enough.", C.label)
        else
            local reps = A.CorpsReportsTo(st, id)
            local sup = A.CorpsSuperiorOf(st, id)
            fline("  Nobody holds this seat." .. ((#reps > 0) and (" " .. #reps .. ((#reps == 1) and " command reports" or " commands report") .. " over it, straight to ") or " Its ships answer to ")
                .. (sup and tostring(sup.n) or "you") .. ".", C.soft)
            label("  WHO COULD TAKE IT")
            local cands, civHid = A.CorpsCandidatesShown(st, id, officers, ctx.registry)   -- CLAUDE CORPS-RP-1
            if #cands == 0 then
                fline("  Nobody in the corps holds the rank for this seat yet.", C.label)
            else   -- live 406 (Ken): only 4 of 7 were drawn and the 5th could not be appointed - every one is listed; the file scrolls
                fline("  " .. #cands .. ((#cands == 1) and " officer could take it." or " officers could take it."), C.label, K.font(7))
            end
            if (civHid or 0) > 0 then   -- CLAUDE CORPS-RP-1: the hidden civilians are counted, never silently gone
                fline("  " .. civHid .. ((civHid == 1) and " civilian pilot is" or " civilian pilots are") .. " not listed (SETTINGS > MILITARY > PROMOTIONS).", C.label, K.font(7))
            end
            for i, cnd in ipairs(cands) do
                do
                    local oo = cnd.o
                    local r = ft:addRow(true, { borderBelow = false })
                    r[1]:setColSpan(12):createButton({ active = true, scaling = false, height = SY(22), bgColor = C.card, highlightColor = C.cardSel, borderColor = C.card })
                        :setText(K.clip(K.ascii(oo.name), 24), { halign = "left", x = SX(8), color = C.value, fontsize = K.font(10) })
                        :setText2(cnd.title .. "  ", { halign = "right", color = C.label, fontsize = K.font(7) })   -- live 408: "Acting <rank>" read as their status; the button says how they would serve
                    r[1].handlers.onClick = act(function() ui.bview, ui.selOfficer = "roster", oo.token end)
                    local cdd = card(oo.token)
                    fline("   " .. A.CorpsFitWord(oo, type(cdd) == "table" and cdd.dnd or nil), C.cyan, K.font(8), C.card)
                    fline("   " .. (cnd.current and ("Would move " .. ((cnd.move == "across") and "across" or "up") .. " from " .. L.byId[cnd.current].scope .. " and leave it to be filled.")   -- 756
                        or ("Commands the " .. tostring(oo.ship) .. ", without a post.")), C.soft, K.font(8), C.card)
                    local key = "post|" .. id .. "|" .. tostring(oo.token)
                    local armed = ui.pend and ui.pend.kind == key
                    local rb = ft:addRow(true, {})
                    rb[1]:setColSpan(12)
                    btn(rb[1], armed and "CONFIRM THE APPOINTMENT?" or ("APPOINT AS " .. (cnd.acting and "ACTING " or "") .. string.upper(A.CorpsTitle(b.rank))), C.cyan, i == 1 or armed, function()
                        if not armed then ui.pend = { kind = key }; return end
                        ui.pend = nil
                        local ok, why = A.CorpsPost(id, oo, cnd.rank, cnd.acting)
                        ui.msg, ui.msgBad = ok and (tostring(oo.name) .. (cnd.acting and " posted as ACTING " or " posted to ") .. b.scope .. ".") or ("Not posted: " .. tostring(why)), not ok
                    end, K.font(7))
                end
            end
            if ui.msg then fline("  " .. ui.msg, ui.msgBad and C.red or C.green) end
        end
    end
    if hub.keepScroll then hub.keepScroll("corps_file|" .. tostring(id), ft) end
    AI_Influence._corpsUITables = tables
end

AI_Influence.CorpsBoardDraw = draw
if AIC_Hub_Menu then
    AIC_Hub_Menu.extraTabs = AIC_Hub_Menu.extraTabs or {}
    AIC_Hub_Menu.extraTabs.CORPS = draw
    log("CORPS board registered")
else
    log("CORPS board NOT registered - the hub is not loaded")
end
log("aic_corps_boardui.lua loaded")
