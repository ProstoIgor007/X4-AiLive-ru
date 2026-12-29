-- aic_fleet_boardui.lua - UI-17 THE FLEET BOARD, drawn (the approved "AiLive UI - Every Screen" canvas, Main board: the
-- operations room). Three columns in X4's own widgets, the CORPS method (aic_corps_boardui.lua):
--   left    WAITING ON YOU (the Orders of the Day; each opens CORPS, where its action lives) / LOSSES AND RECORD
--   middle  OPERATIONS UNDER WAY (two cards a row, the state chips as filters) / ORDER FLOW (YOUR ORDERS | YOUR OFFICERS' ORDERS)
--   right   ENEMY SITUATION (seen by our ships / reported) / GOVERNORS AND CARGO
-- Every fact comes from aic_fleet_board.lua (pure, fleetboardgate) over the stores the FLEET tab already reads. Six tables:
-- with the hub's two that is eight, well under the engine's 21 (a console opened over a full tab loses its own, live 18537).
-- Every row is selectable so each table scrolls by itself. ASCII only in every literal.
-- SETTINGS > MILITARY > TRACKING "FLEET tab look": BOARD (this) / CLASSIC (aic_hub.lua tabFleet, unchanged).

AI_Influence = AI_Influence or {}

local function log(m) if DebugError then DebugError("[AICHAT][FLEETB] " .. tostring(m)) end end

local ui = AI_Influence._fleetUI or { filter = "ALL", flow = "MINE" }
AI_Influence._fleetUI = ui

-- the concept's palette (Main.dc.html), the CORPS board's own where they meet
local C = {
    cyan = { r = 79, g = 195, b = 255, a = 100 }, amber = { r = 245, g = 165, b = 36, a = 100 }, red = { r = 226, g = 96, b = 76, a = 100 },
    green = { r = 61, g = 220, b = 132, a = 100 }, grey = { r = 143, g = 182, b = 216, a = 100 }, panel = { r = 7, g = 17, b = 29, a = 100 },
    card = { r = 10, g = 26, b = 43, a = 100 }, head = { r = 13, g = 63, b = 104, a = 100 }, track = { r = 15, g = 82, b = 136, a = 45 },
    sel = { r = 26, g = 122, b = 194, a = 100 }, ink = { r = 4, g = 8, b = 15, a = 100 }, value = { r = 226, g = 240, b = 253, a = 100 },
    label = { r = 143, g = 182, b = 216, a = 100 }, soft = { r = 207, g = 230, b = 251, a = 100 }, clear = { r = 0, g = 0, b = 0, a = 0 },
}
local TONE = { good = C.green, accent = C.cyan, bad = C.red, dim = C.grey, npc = C.amber, gold = C.amber, label = C.label, value = C.value }
local STATE_COL = { ["UNDER WAY"] = C.green, WAITING = C.amber, FAILED = C.red, STANDING = C.cyan, IDLE = C.grey, ALL = C.sel }

local function now() local ok, t = pcall(function() return GetCurTime and GetCurTime() end); return (ok and tonumber(t)) or 0 end
local function seedTok(seed) return "npc" .. (tostring(seed or ""):gsub("%-", "m")) end
local function clock(t)
    local ok, s = pcall(function() return Helper.convertGameTimeToXTimeString(t) end)
    return (ok and type(s) == "string" and s:match("(%d%d:%d%d)$")) or ""
end

-- Codex 29cccc6: the reply to optrack_ask - the same reading aic_tracker.lua keeps, then the board redraws (TRACKED again)
function AI_Influence.FleetOnOptrack(_, id)
    AI_Influence._opTracked = (id and id ~= "") and tostring(id) or nil
    local h = rawget(_G, "AIC_Hub_Menu")
    if h and h.active and h.tab == "FLEET" and h.refresh then pcall(h.refresh) end
end
if RegisterEvent then RegisterEvent("AIChat.optrack", AI_Influence.FleetOnOptrack) end

local function draw(frame, x, y, w, h)
    local hub = AIC_Hub_Menu
    -- after a load or a UI reload, ask once which operation the Mission Manager tracks (a query - it never untracks; live
    -- 196: a reload drew TRACK on the tracked operation until it was pressed again)
    if not ui.trackAsked then
        ui.trackAsked = true
        if AddUITriggeredEvent then pcall(function() AddUITriggeredEvent("ai_influence", "optrack_ask") end) end   -- GEMINI UI-EVENT-2ARG-1 (#200)
    end
    local K = hub.kit
    local Helper = rawget(_G, "Helper")
    local A = AI_Influence
    local SX = Helper.scaleX
    -- model text carries typographic spaces and dashes the game font draws as "?" (live 187: "Phase?1", U+202F): every text cell folds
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
        r[1]:setColSpan(right and (cols - 1) or cols):createText("  " .. title, { color = C.soft, fontsize = K.font(9) })
        if right then r[cols]:createText(asc(right), { color = C.label, fontsize = K.font(8), halign = "right" }) end
    end
    local function line(t, cols, text, col, fs)
        local r = t:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(cols):createText(asc(text), { color = col or C.label, fontsize = fs or K.font(8), wordwrap = true })
        return r
    end
    -- the hover fill must not be the label's own colour (live 166: "YOUR OFFICERS' ORDERS" vanished under the cursor)
    local function chip(cell, label, col, fn, on)
        cell:createButton({ active = fn ~= nil, bgColor = on and col or C.card, highlightColor = on and col or C.head, borderColor = col })
            :setText(label, { halign = "center", color = on and C.ink or col, fontsize = K.font(7) })
        if fn then cell.handlers.onClick = act(fn) end
    end

    -- ================================================================ FLEET > OPERATION (UI-CANVAS-11, approved 2026-11-14; canvas
    -- Operation.dc.html): the operation picked here or OPENed from an officer's card, read from Codex's A.OperationLine (DEC98). Three
    -- columns: THE ELEMENTS | the phases (tabs, what starts each, the task cards, THE RELAY) | what an officer can be given and the
    -- two SETTINGS > MILITARY > ORDERS rows that govern it. Seven tables; with the hub's two and the strip, ten (the engine allows 21).
    local TONE_OP = { good = C.green, accent = C.cyan, bad = C.red, dim = C.grey, npc = C.amber }
    local function opCards()
        local snapO = A._tracker
        local rowsO = (snapO and A.TrackerRows) and A.TrackerRows(snapO) or {}
        return A.FleetOps(rowsO, {}, A.OpNameIn, seedTok, nil).cards
    end
    local function drawOperation(x, y, w, h)
        local list, pick = A.FleetOperationPick(opCards(), ui.opCmd, A._opTracked)
        if pick ~= ui.opCmd then ui.opCmd, ui.opPhase = pick, nil end
        local card
        for _, c in ipairs(list) do if c.id == pick then card = c end end
        if pick and A.OperationLineRefresh then pcall(A.OperationLineRefresh, pick); ui.opAskAt = (GetCurRealTime and GetCurRealTime()) or 0 end
        local pic = (pick and A.OperationLine) and A.OperationLine(pick) or nil
        ui.opFp = A.FleetOperationFp(pic)
        local V = A.FleetOperationView(pic, { menu = A.OP_CFG and A.OP_CFG.menu, relay = A.MD_TUNE and A.MD_TUNE.oprelay,
            lead = card and card.who or "", pick = ui.opPhase, cmdid = pick })
        if not pick then V.empty = "No officer has an operation of their own right now. When one does, it opens here, or from OPEN on their card in the operations room." end
        local gap = SX(12)
        -- the head: the operation's name, whose it is, where it stands; the other operations on file as chips
        local ht = tbl(6, { x = x, y = y, width = w })
        for i = 1, 5 do ht:setColWidthPercent(i, 16) end
        local hr1 = ht:addRow(true, { bgColor = C.clear })
        hr1[1]:setColSpan(2):createText(asc(V.title), { color = C.cyan, fontsize = K.font(10) })
        hr1[3]:setColSpan(3):createText(asc(V.lead or ""), { color = C.soft, fontsize = K.font(8) })
        hr1[6]:createText(asc(V.status or ""), { color = TONE_OP[V.statusTone or "dim"] or C.label, fontsize = K.font(8), halign = "right" })
        if #list > 1 then
            local hr2 = ht:addRow(true, { bgColor = C.clear })
            for i = 1, math.min(#list, 6) do
                local c = list[i]
                chip(hr2[i], asc((c.opName and c.opName ~= "") and c.opName or c.who), C.cyan, function() ui.opCmd, ui.opPhase = c.id, nil end, c.id == pick)
            end
        end
        local okH, fh = pcall(function() return ht:getFullHeight() end)
        local sh = ((okH and tonumber(fh)) or SX(30)) + SX(8)
        y, h = y + sh, h - sh
        local lw, rw = math.floor(w * 0.16), math.floor(w * 0.245)
        local cw = w - lw - rw - gap * 2
        local cx, rx = x + lw + gap, x + w - rw
        -- LEFT: THE ELEMENTS
        local et = tbl(1, { x = x, y = y, width = lw, maxVisibleHeight = h })
        head(et, 1, "THE ELEMENTS")
        if #V.elements == 0 then line(et, 1, "  " .. (V.empty and "No element to show." or "No element has a task yet."), C.label) end
        for _, e in ipairs(V.elements) do
            local r1 = et:addRow(true, { bgColor = C.card })
            r1[1]:createText("  " .. asc(e.name), { color = C.value, fontsize = K.font(8), wordwrap = true })
            if e.id ~= "" and e.id ~= e.name then line(et, 1, "  " .. e.id, C.label, K.font(7)) end
            line(et, 1, "  " .. e.now, TONE_OP[e.tone] or C.label, K.font(7))
        end
        if hub.keepScroll then hub.keepScroll("fleetop_el", et) end
        -- MIDDLE: the phase tabs, what starts the phase, its tasks two to a row
        local ty = y
        if #V.phases > 0 then
            local pt = tbl(#V.phases, { x = cx, y = ty, width = cw })
            local pr = pt:addRow(true, { bgColor = C.clear })
            for i, p in ipairs(V.phases) do
                chip(pr[i], asc(p.label), TONE_OP[p.tone] or C.cyan, function() ui.opPhase = p.n end, p.n == V.pick)
            end
            local okP, ph = pcall(function() return pt:getFullHeight() end)
            ty = ty + ((okP and tonumber(ph)) or SX(26)) + SX(6)
        end
        local hRel = math.floor((h - (ty - y)) * 0.32)
        local tt = tbl(4, { x = cx, y = ty, width = cw, maxVisibleHeight = h - (ty - y) - hRel - gap })
        tt:setColWidthPercent(1, 30); tt:setColWidthPercent(2, 20); tt:setColWidthPercent(3, 30)
        local P = V.phases[V.pick or 0]
        if V.empty then
            line(tt, 4, "  " .. V.empty, V.reading and C.label or C.amber)
        elseif P then
            line(tt, 4, "  " .. P.when, C.soft)
            for i = 1, #P.tasks, 2 do
                local r1, r2, r3, r4 = tt:addRow(true, { bgColor = C.head }), tt:addRow(true, { bgColor = C.card }), tt:addRow(true, { bgColor = C.card }), tt:addRow(true, { bgColor = C.card })
                local r5 = tt:addRow(true, { bgColor = C.clear })
                for side, t in ipairs({ P.tasks[i], P.tasks[i + 1] }) do
                    local c0 = (side - 1) * 2 + 1
                    if t then
                        r1[c0]:createText(" " .. asc(t.verb), { color = C.cyan, fontsize = K.font(8) })
                        r1[c0 + 1]:createText(asc(t.state) .. " ", { color = TONE_OP[t.tone] or C.label, fontsize = K.font(7), halign = "right" })
                        r2[c0]:setColSpan(2):createText(" " .. asc(t.element), { color = C.value, fontsize = K.font(8), wordwrap = true })
                        r3[c0]:setColSpan(2):createText(" " .. asc(t.what), { color = C.soft, fontsize = K.font(7), wordwrap = true })
                        r4[c0]:setColSpan(2):createText(" Done when: " .. asc(t.done), { color = C.label, fontsize = K.font(7), wordwrap = true })
                    end
                end
                r5[1]:setColSpan(4):createText(" ", { fontsize = K.font(4) })
            end
        end
        if hub.keepScroll then hub.keepScroll("fleetop_tasks|" .. tostring(V.pick), tt) end
        -- MIDDLE: THE RELAY - written orders carried between elements
        local rt = tbl(3, { x = cx, y = y + h - hRel, width = cw, maxVisibleHeight = hRel })
        rt:setColWidthPercent(1, 5); rt:setColWidthPercent(3, 18)
        local rh = rt:addRow(true, { bgColor = C.head })
        rh[1]:setColSpan(3):createText("  THE RELAY - WRITTEN ORDERS CARRIED BETWEEN ELEMENTS", { color = C.amber, fontsize = K.font(9) })
        if #V.relays == 0 then line(rt, 3, "  " .. (V.empty and "Nothing to show." or "No written orders are being carried in this operation."), C.label) end
        for _, r in ipairs(V.relays) do
            local rr = rt:addRow(true, { bgColor = C.clear })
            rr[1]:createText(" " .. r.n, { color = C.amber, fontsize = K.font(7) })
            rr[2]:createText(asc(r.text), { color = C.value, fontsize = K.font(7), wordwrap = true })
            rr[3]:createText(asc(r.state) .. " ", { color = TONE_OP[r.tone] or C.label, fontsize = K.font(7), halign = "right" })
        end
        -- RIGHT: what an officer can be given (the mission menu as SETTINGS has it), and the two rows that govern this screen
        local hMenu = math.floor(h * 0.66)
        local mt = tbl(2, { x = rx, y = y, width = rw, maxVisibleHeight = hMenu })
        mt:setColWidthPercent(1, 26)
        head(mt, 2, "WHAT AN OFFICER CAN BE GIVEN")
        for _, m in ipairs(V.menu) do
            local mr = mt:addRow(true, { bgColor = C.clear })
            mr[1]:createText("  " .. m[1], { color = C.cyan, fontsize = K.font(7) })
            mr[2]:createText(m[2], { color = C.soft, fontsize = K.font(7), wordwrap = true })
        end
        local st = tbl(2, { x = rx, y = y + hMenu + gap, width = rw, maxVisibleHeight = h - hMenu - gap })
        st:setColWidthPercent(1, 55)
        local sr0 = st:addRow(true, { bgColor = C.head })
        sr0[1]:createText("  SETTINGS (MILITARY > ORDERS)", { color = C.soft, fontsize = K.font(9) })
        chip(sr0[2], "SETTINGS", C.cyan, function() hub.tab = "SETTINGS" end, false)
        for _, sv in ipairs(V.settings) do
            local sr = st:addRow(true, { bgColor = C.clear })
            sr[1]:createText("  " .. sv.name, { color = C.value, fontsize = K.font(7), wordwrap = true })
            sr[2]:createText(sv.value .. " ", { color = C.cyan, fontsize = K.font(7), halign = "right" })
        end
    end

    -- ================================================================ the FLEET views (UI-28, UI-CANVAS-4 approved 2026-11-03):
    -- THE OPERATIONS ROOM | CAMPAIGNS | OPERATION. The strip says what is known and the two SETTINGS > MILITARY > AI FORCES rows;
    -- CAMPAIGNS (aic_campaigns_boardui.lua) and OPERATION (above) draw in the space below. A view that fails to draw falls back to
    -- the room for the session.
    if A.CampaignsBoardDraw and A.CampaignBoard then
        local camp, oper = (ui.view == "CAMPAIGNS"), (ui.view == "OPERATION")
        local okB, B = pcall(A.CampaignBoard, (A.UndertakingView and A.UndertakingView()) or { rows = {} }, A.FactionName)
        if not okB then B = { counts = { known = 0, under = 0, closed = 0 } } end
        local cfg = A.CampaignSettingsWords(A.UNDERTAKING_CFG)
        local vt = tbl(6, { x = x, y = y, width = w })
        vt:setColWidthPercent(1, 15); vt:setColWidthPercent(2, 11); vt:setColWidthPercent(3, 11); vt:setColWidthPercent(4, 21); vt:setColWidthPercent(5, 20)
        local vr = vt:addRow(true, { bgColor = C.clear })
        chip(vr[1], "THE OPERATIONS ROOM", C.cyan, function() ui.view = "ROOM" end, not camp and not oper)
        chip(vr[2], "CAMPAIGNS " .. tostring(B.counts.known), C.cyan, function() ui.view = "CAMPAIGNS" end, camp)
        chip(vr[3], "OPERATION", C.cyan, function() ui.view = "OPERATION" end, oper)
        vr[4]:createText("  campaigns: " .. B.counts.known .. " known - " .. B.counts.under .. " under way - " .. B.counts.closed .. " closed",
            { color = C.soft, fontsize = K.font(8) })
        vr[5]:createText("AI realms' campaigns: " .. cfg.mode, { color = cfg.on and C.label or C.amber, fontsize = K.font(7) })
        vr[6]:createText("agents may report: " .. cfg.access, { color = C.label, fontsize = K.font(7), halign = "right" })
        local okH, fh = pcall(function() return vt:getFullHeight() end)
        local sh = ((okH and tonumber(fh)) or SX(26)) + SX(8)
        y, h = y + sh, h - sh
        if camp then
            local ok, e = pcall(A.CampaignsBoardDraw, frame, x, y, w, h)
            if ok then return end
            ui.view = "ROOM"
            log("CAMPAIGNS view FAILED, the operations room from now on: " .. tostring(e))
        elseif oper then
            local ok, e = pcall(drawOperation, x, y, w, h)
            if ok then return end
            ui.view = "ROOM"
            log("OPERATION view FAILED, the operations room from now on: " .. tostring(e))
        end
    end

    -- ---------------------------------------------------------------- the stores (asked for, never waited on)
    local snap = A._tracker
    if A.TrackerRequest and not snap and not A._trackerAsked then pcall(A.TrackerRequest) end
    if A.BattlesHydrate then pcall(A.BattlesHydrate) end
    if A.NegDealsRequest then pcall(A.NegDealsRequest) end
    local rows = (snap and A.TrackerRows) and A.TrackerRows(snap) or {}
    local orders = {}
    if type(A._corps) == "table" and A.CorpsOrders then
        local ok, o = pcall(A.CorpsOrders, A._corps, A._corpsOfficers or {}, { day = (A.GameDay and A.GameDay()) or 0, registry = A._rankRegistry,
            honours = A._honours, mia = A._mia, poi = A._ciPoi, reviews = A._corps.review, career = A._career })
        if ok and type(o) == "table" then orders = o end
    elseif A.CorpsEnsure and not ui.corpsAsked then ui.corpsAsked = true; pcall(A.CorpsEnsure, function() hub.refresh() end) end
    local waiting, waitToks = A.FleetWaiting(orders)
    local ops = A.FleetOps(rows, waitToks, A.OpNameIn, seedTok, A.FleetFlowFailed(A._flow))
    local live, names = {}, {}
    for _, o in ipairs((snap and snap.officers) or {}) do live[o.id] = o.order; names[o.id] = (o.pilot ~= "" and o.pilot) or o.name end
    local flow = A.FleetFlow(A._flow, live, names, clock)
    local nowH = (A.GameDay and A.GameDay()) or nil   -- live 267: "how long ago", not a raw hour or a mislabelled day
    local losses = A.FleetLosses(A._battles and A._battles.list, A.BattleOwnLosses, nowH)
    if A.MiaHydrate and not ui.miaAsked then ui.miaAsked = true; pcall(A.MiaHydrate) end
    local shipLosses = A.FleetShipLosses(A._mia and A._mia.losses, A._mia and A._mia.list, nowH)

    local gap = SX(12)
    local lw, rw = math.floor(w * 0.204), math.floor(w * 0.224)
    local cw = w - lw - rw - gap * 2
    local cx, rx = x + lw + gap, x + w - rw
    local hTop = math.floor(h * 0.5) - math.floor(gap / 2)

    -- ================================================================ LEFT: WAITING ON YOU
    local wt = tbl(2, { x = x, y = y, width = lw, maxVisibleHeight = hTop })
    wt:setColWidthPercent(1, 72)
    head(wt, 2, "WAITING ON YOU", tostring(#waiting))
    if #waiting == 0 then
        line(wt, 2, (type(A._corps) == "table") and "  Nothing waits on your decision." or "  Reading the Officer Corps records...", C.label)
    end
    for _, it in ipairs(waiting) do
        local r = wt:addRow(true, { bgColor = C.card })
        r[1]:createText("  " .. it.kind, { color = TONE[it.col] or C.amber, fontsize = K.font(7) })
        chip(r[2], "CORPS", C.cyan, function() hub.tab = "CORPS" end, false)
        line(wt, 2, "  " .. it.text, C.value, K.font(8))
    end
    if hub.keepScroll then hub.keepScroll("fleetb_wait", wt) end

    -- ================================================================ LEFT: LOSSES AND RECORD
    local lt = tbl(2, { x = x, y = y + hTop + gap, width = lw, maxVisibleHeight = h - hTop - gap })
    lt:setColWidthPercent(1, 22)
    head(lt, 2, "LOSSES AND RECORD")
    if #losses + #shipLosses == 0 then line(lt, 2, "  No ship of ours lost, and no battle of ours on record.", C.label) end
    for _, l in ipairs(shipLosses) do
        local r = lt:addRow(true, { bgColor = C.clear })
        r[1]:createText("  " .. l.when, { color = C.label, fontsize = K.font(7) })
        r[2]:createText(asc(l.text), { color = C.red, fontsize = K.font(8), wordwrap = true })
    end
    for _, l in ipairs(losses) do
        local r = lt:addRow(true, { bgColor = C.clear })
        r[1]:createText("  " .. l.when, { color = C.label, fontsize = K.font(7) })
        r[2]:createText(asc(l.text), { color = l.bad and C.red or C.value, fontsize = K.font(8), wordwrap = true })
    end

    -- ================================================================ MIDDLE: OPERATIONS UNDER WAY
    local ot = tbl(6, { x = cx, y = y, width = cw, maxVisibleHeight = hTop })
    for i = 1, 5 do ot:setColWidthPercent(i, 16) end
    -- sweep 234: one officer on the board is "1 OFFICER", never "1 OFFICERS"
    head(ot, 6, "OPERATIONS UNDER WAY", A.FleetBoardCountText(ops.cards, A._corps))   -- 634: LEADERS when a pilot leads too
    local fr = ot:addRow(true, { bgColor = C.clear })
    local states = { "UNDER WAY", "WAITING", "FAILED", "STANDING", "IDLE", "ALL" }
    for i, k in ipairs(states) do
        chip(fr[i], k .. " " .. tostring(ops.counts[k] or 0), STATE_COL[k], function() ui.filter = k end, ui.filter == k)
    end
    local shown = A.FleetFilter(ops.cards, ui.filter)
    if #shown == 0 then line(ot, 6, (snap and "  No officer in this state." or "  The first fleet report is on its way."), C.label) end
    for i = 1, #shown, 2 do
        local a, b = shown[i], shown[i + 1]
        local r1, r2, r3 = ot:addRow(true, { bgColor = C.card }), ot:addRow(true, { bgColor = C.card }), ot:addRow(true, { bgColor = C.clear })
        for side, c in ipairs({ a, b }) do
            if c then
                local c0 = (side - 1) * 3 + 1
                r1[c0]:createText(" " .. c.state, { color = STATE_COL[c.state] or C.label, fontsize = K.font(7) })
                -- live 235: a long post was cut ("Task Group 2B Element 2 (actin...") - the title wraps
                -- 633: the leader by rank, as the CORPS board has him (a pilot of the non-commissioned ranks reads as one)
                local okT, ttl = pcall(function() return A.FleetWhoTitle and A.FleetWhoTitle(c.seed, A._corps, A._corpsOfficersAll or A._corpsOfficers, A._rankRegistry) end)
                ttl = (okT and type(ttl) == "string" and ttl ~= "") and (ttl .. " ") or ""
                -- UI-CANVAS-11: an officer with an operation of his own has OPEN - FLEET > OPERATION on that operation
                local opens = c.mission and tostring(c.id):match("^%u%u%u%-%d%d%d$") and A.OperationLine ~= nil
                local tcell = r1[c0 + 1]
                if not opens then tcell = tcell:setColSpan(2) end
                tcell:createText(asc(ttl .. c.who .. ((c.post ~= "") and (" - " .. c.post) or "")), { color = C.value, fontsize = K.font(8), wordwrap = true })
                if opens then chip(r1[c0 + 2], "OPEN", C.cyan, function() ui.view, ui.opCmd, ui.opPhase = "OPERATION", c.id, nil end, false) end
                local words = " " .. ((c.op ~= "") and c.op or "no mission") .. "  |  now: " .. c.now
                    .. ((c.where ~= "") and (" in " .. c.where) or "") .. "  |  "
                    -- live 235: the count is the ships under them; "0 ships" read as flying nothing
                    .. ((c.ships == 0) and "own ship only" or (c.ships .. " ship" .. (c.ships == 1 and "" or "s") .. " under them"))
                    .. ((c.idle > 0) and (" (" .. c.idle .. " idle)") or "")
                if c.mission and c.id ~= "" then
                    -- #753 TRACK his operation in the Mission Manager - one entry at a time, its objective his ship (the classic page's
                    -- own request; live 2026-11-04 the board had lost it). Untracking removes only the entry; the operation goes on.
                    r2[c0]:setColSpan(2):createText(asc(words), { color = C.label, fontsize = K.font(7), wordwrap = true })
                    local tracked = (A._opTracked == c.id)
                    r2[c0 + 2]:createButton({ active = true, bgColor = tracked and C.sel or C.head,
                            mouseOverText = tracked and "Stop tracking this operation (it goes on)" or "Track this operation in the Mission Manager" })
                        :setText(tracked and "TRACKED" or "TRACK", { halign = "center", color = tracked and C.green or C.value, fontsize = K.font(7) })
                    r2[c0 + 2].handlers.onClick = act(function()
                        local seen = A._planSeen and A._planSeen[c.id] or ""
                        AddUITriggeredEvent("ai_influence", "track_op", { cmdid = c.id, on = tracked and 0 or 1,
                            brief = A.PlanBriefing and A.PlanBriefing(seen) or "",
                            title = (c.opName and c.opName ~= "") and ("Operation " .. c.opName) or "" })
                        A._opTracked = (not tracked) and c.id or nil
                    end)
                else
                    r2[c0]:setColSpan(3):createText(asc(words), { color = C.label, fontsize = K.font(7), wordwrap = true })
                end
            end
        end
        r3[1]:setColSpan(6):createText(" ", { fontsize = K.font(4) })
    end
    if hub.keepScroll then hub.keepScroll("fleetb_ops|" .. ui.filter, ot) end

    -- ================================================================ MIDDLE: ORDER FLOW
    local ft = tbl(5, { x = cx, y = y + hTop + gap, width = cw, maxVisibleHeight = h - hTop - gap })
    ft:setColWidthPercent(1, 8); ft:setColWidthPercent(2, 18); ft:setColWidthPercent(3, 30); ft:setColWidthPercent(4, 24)
    local hr = ft:addRow(true, { bgColor = C.head })
    hr[1]:setColSpan(2):createText("  ORDER FLOW", { color = C.soft, fontsize = K.font(9) })   -- 915 live: the suffix was cut off
    chip(hr[3], "YOUR ORDERS", C.cyan, function() ui.flow = "MINE" end, ui.flow == "MINE")
    chip(hr[4], "YOUR OFFICERS' ORDERS", C.cyan, function() ui.flow = "CHAIN" end, ui.flow == "CHAIN")
    -- 914 TRAFFIC-CONTROL-1 S2: ENCOUNTERS - ships your officers stopped, the exchange between the two captains, the outcome
    chip(hr[5], "ENCOUNTERS", C.cyan, function() ui.flow = "ENC"; ui.encSel = nil end, ui.flow == "ENC")
    local ch = ft:addRow(true, { bgColor = C.clear })
    local heads = (ui.flow == "ENC") and { "WHEN", "OUR OFFICER", "WHY STOPPED", "THE OTHER SHIP", "OUTCOME" }
        or { "WHEN", "WHO", "WHAT WAS SAID", "ORDER", "OUTCOME" }
    for i, t in ipairs(heads) do ch[i]:createText(" " .. t, { color = C.label, fontsize = K.font(7) }) end
    if ui.flow == "ENC" then
        local okE, ev = pcall(function() return A.EncountersView and A.EncountersView(20) end)
        local enc = A.FleetEncounterRows(okE and ev or nil, (GetCurTime and GetCurTime() or 0) / 3600)
        if enc.empty then line(ft, 5, "  " .. enc.empty, C.label) end
        for _, e in ipairs(enc.rows) do
            local r = ft:addRow(true, { bgColor = (ui.encSel == e.id) and C.head or C.clear })
            r[1]:createText(" " .. e.when, { color = C.label, fontsize = K.font(7) })
            r[2]:createText(asc(e.who), { color = C.value, fontsize = K.font(7), wordwrap = true })
            r[3]:createText(asc(e.said), { color = C.soft, fontsize = K.font(7), wordwrap = true })
            r[4]:createText(asc(e.order), { color = C.value, fontsize = K.font(7), wordwrap = true })
            r[5]:createText(asc(e.out), { color = TONE[e.col] or C.label, fontsize = K.font(7), wordwrap = true })
            local br = ft:addRow(true, { bgColor = C.clear })
            chip(br[4], (ui.encSel == e.id) and "HIDE" or "VIEW", C.cyan, function() ui.encSel = (ui.encSel == e.id) and nil or e.id end, ui.encSel == e.id)
            if e.live and A.EncounterCutIn then chip(br[5], "CUT IN", C.cyan, function() pcall(A.EncounterCutIn, e.id) end, false) end
            if ui.encSel == e.id then
                for _, tl in ipairs(A.FleetEncounterTranscript(e)) do line(ft, 5, "    " .. asc(tl), C.soft, K.font(7)) end
            end
        end
        -- 926 SURRENDER-1: PRIZES TAKEN - ships that struck their colours (A.PrizeLogView; nothing drawn when not kept)
        local okP, pv = pcall(function() return A.PrizeLogView and A.PrizeLogView(10) end)
        local prz = A.FleetPrizeRows and A.FleetPrizeRows(okP and pv or nil, (GetCurTime and GetCurTime() or 0) / 3600) or nil
        if prz then
            local pr = ft:addRow(true, { bgColor = C.head })
            pr[1]:setColSpan(5):createText("  PRIZES TAKEN", { color = C.soft, fontsize = K.font(8) })
            if prz.empty then line(ft, 5, "  " .. prz.empty, C.label) end
            for _, p in ipairs(prz.rows) do
                local r = ft:addRow(true, { bgColor = C.clear })
                r[1]:createText(" " .. p.when, { color = C.label, fontsize = K.font(7) })
                r[2]:createText(asc(p.by), { color = C.value, fontsize = K.font(7), wordwrap = true })
                r[3]:createText("struck their colours", { color = C.soft, fontsize = K.font(7) })
                r[4]:createText(asc(p.ship .. ((p.from ~= "") and (", " .. p.from) or "")), { color = C.value, fontsize = K.font(7), wordwrap = true })
                r[5]:createText(asc(p.fate), { color = C.green, fontsize = K.font(7), wordwrap = true })
            end
        end
    end
    local list = (ui.flow == "CHAIN") and flow.chain or flow.mine
    if ui.flow == "ENC" then list = {} end
    local fnote = (ui.flow ~= "ENC" and A.FleetFlowNote and A.FleetFlowNote(flow, ui.flow)) or {}
    if fnote.empty then line(ft, 5, "  " .. fnote.empty, C.label) end
    for _, f in ipairs(list) do
        local r = ft:addRow(true, { bgColor = C.clear })
        r[1]:createText(" " .. f.when, { color = C.label, fontsize = K.font(7) })
        r[2]:createText(asc(f.who), { color = C.value, fontsize = K.font(7), wordwrap = true })
        r[3]:createText(asc(f.said), { color = C.soft, fontsize = K.font(7), wordwrap = true })
        r[4]:createText(asc(f.order), { color = C.value, fontsize = K.font(7), wordwrap = true })
        r[5]:createText(asc(f.out .. ((f.why ~= "") and (" - " .. f.why) or "")), { color = TONE[f.col] or C.label, fontsize = K.font(7), wordwrap = true })
    end
    if fnote.foot then line(ft, 5, "  " .. fnote.foot, C.label, K.font(7)) end
    if ui.flow ~= "ENC" then line(ft, 5, "  this session, newest first", C.label, K.font(7)) end
    if hub.keepScroll then hub.keepScroll("fleetb_flow|" .. ui.flow, ft) end

    -- ================================================================ RIGHT: ENEMY SITUATION
    local et = tbl(2, { x = rx, y = y, width = rw, maxVisibleHeight = hTop })
    et:setColWidthPercent(1, 34)
    head(et, 2, "ENEMY SITUATION")
    local seen = (snap and snap.hostiles) or {}
    local told = A.TrackerReported and A.TrackerReported(A._intelMirror, 4) or {}
    if #seen + #told == 0 then line(et, 2, "  No hostile seen near your people, and nothing reported.", C.label) end
    for _, s in ipairs(seen) do
        local r = et:addRow(true, { bgColor = C.clear })
        r[1]:createText("  " .. tostring(s.sector ~= "" and s.sector or "?"), { color = C.amber, fontsize = K.font(7), wordwrap = true })
        r[2]:createText(asc(s.n .. " hostile (" .. s.s .. " S / " .. s.m .. " M / " .. s.l .. " L) - nearest " .. tostring(s.nearest) .. ", "
            .. s.km .. " km - seen by " .. tostring(names[s.cmdr] or s.cmdr)), { color = C.value, fontsize = K.font(7), wordwrap = true })
    end
    for _, s in ipairs(told) do
        local r = et:addRow(true, { bgColor = C.clear })
        r[1]:createText("  REPORTED", { color = C.cyan, fontsize = K.font(7) })
        r[2]:createText(asc(((A.IntelText and A.IntelText(s)) or tostring(s.tt or "")) .. " - " .. ((A.IntelProvenance and A.IntelProvenance(s)) or "reported")),
            { color = C.label, fontsize = K.font(7), wordwrap = true })
    end

    -- ================================================================ RIGHT: GOVERNORS AND CARGO
    local gt = tbl(2, { x = rx, y = y + hTop + gap, width = rw, maxVisibleHeight = h - hTop - gap })
    gt:setColWidthPercent(1, 34)
    head(gt, 2, "GOVERNORS AND CARGO")
    local govs = (snap and snap.governors) or {}
    local deals = A._negDeals or {}
    if #govs + #deals == 0 then line(gt, 2, "  No governor seated, and no cargo on its way.", C.label) end
    for _, g in ipairs(govs) do
        local r = gt:addRow(true, { bgColor = C.clear })
        r[1]:createText("  " .. ((g.who ~= "") and g.who or "governor"), { color = C.green, fontsize = K.font(7), wordwrap = true })
        r[2]:createText(tostring(g.sectors) .. " - " .. tostring(g.station) .. (((g.kills or 0) + (g.losses or 0) > 0) and (" - " .. g.kills .. " kills / " .. g.losses .. " lost") or ""),
            { color = C.value, fontsize = K.font(7), wordwrap = true })
    end
    for _, d in ipairs(deals) do
        local ok, wd = pcall(A.NegDealWords, d)
        if ok and wd then
            local r = gt:addRow(true, { bgColor = C.clear })
            r[1]:createText("  " .. wd.what, { color = C.amber, fontsize = K.font(7), wordwrap = true })
            r[2]:createText(asc(wd.where .. " - " .. wd.who .. " - " .. wd.state), { color = wd.good and C.green or C.value, fontsize = K.font(7), wordwrap = true })
        end
    end
end

AI_Influence.FleetBoardDraw = draw
-- UI-CANVAS-11: while FLEET > OPERATION is open the hub asks every second whether to redraw. The native picture is asked for again
-- every 5 s (the getter keeps one for 15 s and throttles a repeat within 2 s); the view redraws only when what it drew has moved.
function AI_Influence.OperationBoardWatch()
    local A = AI_Influence
    if ui.view ~= "OPERATION" or not ui.opCmd or not A.OperationLine then return false end
    local nowR = (GetCurRealTime and tonumber(GetCurRealTime())) or 0
    if A.OperationLineRefresh and nowR - (tonumber(ui.opAskAt) or 0) >= 5 then
        ui.opAskAt = nowR
        pcall(A.OperationLineRefresh, ui.opCmd)
    end
    local fp = A.FleetOperationFp(A.OperationLine(ui.opCmd))
    if fp ~= ui.opFp then ui.opFp = fp; return true end
    return false
end

if AIC_Hub_Menu then
    AIC_Hub_Menu.extraTabs = AIC_Hub_Menu.extraTabs or {}
    AIC_Hub_Menu.extraTabs.FLEETBOARD = draw
    log("FLEET board registered")
else
    log("FLEET board NOT registered - the hub is not loaded")
end
log("aic_fleet_boardui.lua loaded")
