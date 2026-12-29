-- aic_campaigns_boardui.lua - UI-28 FLEET > CAMPAIGNS, drawn (the approved "AiLive UI - Every Screen" canvas, Campaigns board;
-- UI-CANVAS-4). The FLEET board (aic_fleet_boardui.lua) draws the view strip - THE OPERATIONS ROOM | CAMPAIGNS - and hands this
-- view the space below it. Three columns in X4's own widgets, the CORPS method:
--   left    CAMPAIGNS KNOWN TO YOU (a card each; pick one)
--   middle  the picked campaign: its aim, then its operations and their missions (pick a row)
--   right   SELECTED: what is known of the row and how old it is, WHAT YOU CAN DO, WHAT HAPPENED
-- Every fact comes from aic_campaigns_board.lua (pure, campaignsboardgate) over Codex's read model UndertakingView(). Three
-- tables; with the strip and the hub's own, well under the engine's 21. Every row is selectable so each table scrolls by itself.
-- ASCII only in every literal.

AI_Influence = AI_Influence or {}

local function log(m) if DebugError then DebugError("[AICHAT][CAMPB] " .. tostring(m)) end end

local ui = AI_Influence._campUI or {}
AI_Influence._campUI = ui

-- the FLEET board's palette (Main.dc.html / Campaigns.dc.html)
local C = {
    cyan = { r = 79, g = 195, b = 255, a = 100 }, amber = { r = 245, g = 165, b = 36, a = 100 }, red = { r = 226, g = 96, b = 76, a = 100 },
    green = { r = 61, g = 220, b = 132, a = 100 }, grey = { r = 143, g = 182, b = 216, a = 100 }, panel = { r = 7, g = 17, b = 29, a = 100 },
    card = { r = 10, g = 26, b = 43, a = 100 }, head = { r = 13, g = 63, b = 104, a = 100 }, sel = { r = 26, g = 122, b = 194, a = 100 },
    ink = { r = 4, g = 8, b = 15, a = 100 }, value = { r = 226, g = 240, b = 253, a = 100 }, label = { r = 143, g = 182, b = 216, a = 100 },
    soft = { r = 207, g = 230, b = 251, a = 100 }, clear = { r = 0, g = 0, b = 0, a = 0 },
}
local TONE = { good = C.green, accent = C.cyan, gold = C.amber, dim = C.grey, label = C.label, bad = C.red }

local function draw(frame, x, y, w, h)
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local Helper = rawget(_G, "Helper")
    local A = AI_Influence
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
        r[1]:setColSpan(right and (cols - 1) or cols):createText("  " .. title, { color = C.soft, fontsize = K.font(9) })
        if right then r[cols]:createText(asc(right), { color = C.label, fontsize = K.font(8), halign = "right" }) end
    end
    local function line(t, cols, text, col, fs, bg)
        local r = t:addRow(true, { bgColor = bg or C.clear })
        r[1]:setColSpan(cols):createText(asc(text), { color = col or C.label, fontsize = fs or K.font(8), wordwrap = true })
        return r
    end
    -- a pick: a plain button (border = fill), lit when it is the one picked
    local function pick(cell, text, on, fn, col)
        local bg = on and C.sel or C.card
        cell:createButton({ active = true, bgColor = bg, highlightColor = C.sel, borderColor = bg })
            :setText(asc(text), { color = on and C.ink or (col or C.value), fontsize = K.font(8) })
        cell.handlers.onClick = act(fn)
    end

    local view = (A.UndertakingView and A.UndertakingView()) or { rows = {} }
    local B = A.CampaignBoard(view, A.FactionName)
    local cur
    for _, c in ipairs(B.camps) do if c.id == ui.camp then cur = c end end
    cur = cur or B.camps[1]
    if cur then ui.camp = cur.id end
    local sel
    for _, r in ipairs(cur and cur.rows or {}) do if r.id == ui.row then sel = r end end
    sel = sel or (cur and cur.rows[1])
    if sel then ui.row = sel.id end

    local gap = SX(12)
    local lw, rw = math.floor(w * 0.22), math.floor(w * 0.26)
    local cw = w - lw - rw - gap * 2
    local cx, rx = x + lw + gap, x + w - rw

    -- ================================================================ LEFT: CAMPAIGNS KNOWN TO YOU
    local lt = tbl(2, { x = x, y = y, width = lw, maxVisibleHeight = h })
    lt:setColWidthPercent(2, 30)
    head(lt, 2, "CAMPAIGNS KNOWN TO YOU", tostring(B.counts.known))
    if #B.camps == 0 then
        line(lt, 2, "  No campaign of another realm is known to you.", C.value)
        line(lt, 2, "  When a realm's council commits to a war aim it becomes a named, classified campaign. You learn of it only when "
            .. "someone who knows it reports to you - one of your agents. INTEL shows your network.", C.label, K.font(7))
    end
    for _, c in ipairs(B.camps) do
        local on = (cur and c.id == cur.id)
        local bg = on and C.head or C.card
        local r1 = lt:addRow(true, { bgColor = bg })
        pick(r1[1], c.name, on, function() ui.camp, ui.row = c.id, nil end, c.found and C.value or C.label)
        r1[2]:createText(c.life, { color = TONE[c.tone] or C.label, fontsize = K.font(7), halign = "center" })
        line(lt, 2, "  " .. c.purpose, C.soft, K.font(7), bg)
        line(lt, 2, "  " .. c.who .. ((c.theatre ~= "") and (" - " .. c.theatre) or ""), C.label, K.font(7), bg)
        line(lt, 2, "  seen " .. c.seen .. "  |  " .. c.parts, C.label, K.font(7), bg)
        line(lt, 2, " ", C.clear, K.font(3))
    end
    line(lt, 2, "  A campaign is an aim with an end: a theatre, the ships it may take. What you see is what your sources found, "
        .. "as it stood when they saw it.", C.label, K.font(7))
    if hub.keepScroll then hub.keepScroll("campb_list", lt) end

    -- ================================================================ MIDDLE: the campaign, its operations and missions
    local mt = tbl(5, { x = cx, y = y, width = cw, maxVisibleHeight = h })
    mt:setColWidthPercent(2, 16); mt:setColWidthPercent(3, 13); mt:setColWidthPercent(4, 15); mt:setColWidthPercent(5, 13)
    local hr = mt:addRow(true, { bgColor = C.head })
    hr[1]:setColSpan(3):createText("  " .. asc(cur and ("CAMPAIGN " .. cur.name) or "NO CAMPAIGN PICKED"), { color = C.soft, fontsize = K.font(9) })
    hr[4]:setColSpan(2):createText(asc(cur and cur.theatre or ""), { color = C.soft, fontsize = K.font(8), halign = "right" })
    if cur then
        line(mt, 5, "  " .. cur.purpose, C.value, K.font(8))
        line(mt, 5, "  " .. cur.who .. "  |  seen " .. cur.seen, C.label, K.font(7))
        local ch = mt:addRow(true, { bgColor = C.clear })
        for i, t in ipairs({ "OPERATION / MISSION - TASK", "ANSWERS FOR IT", "STAGE", "LAST WORD", "ITS AIM MET" }) do
            ch[i]:createText(" " .. t, { color = C.label, fontsize = K.font(7) })
        end
        for _, r in ipairs(cur.rows) do
            local on = (sel and r.id == sel.id)
            local rr = mt:addRow(true, { bgColor = on and C.head or C.clear })
            pick(rr[1], string.rep("  ", r.depth) .. r.title, on, function() ui.row = r.id end)
            rr[2]:createText(asc(r.who), { color = C.value, fontsize = K.font(7), wordwrap = true })
            rr[3]:createText(r.life, { color = TONE[r.tone] or C.label, fontsize = K.font(7) })
            rr[4]:createText(r.word, { color = C.soft, fontsize = K.font(7) })
            rr[5]:createText(r.met, { color = C.label, fontsize = K.font(7) })
            line(mt, 5, string.rep("  ", r.depth + 1) .. r.task, C.soft, K.font(7), on and C.head or C.clear)
        end
        line(mt, 5, "  A mission done does not make its operation done. PAUSED holds new orders - ships keep the ones they have. "
            .. "CLOSED is not won: it says why it closed.", C.label, K.font(7))
    else
        -- live 213: with nothing known the old line asked the player to pick a campaign that was not there
        line(mt, 5, (#B.camps == 0) and "  Nothing to show yet - no campaign is known to you."
            or "  Pick a campaign on the left to see its operations and missions.", C.label)
    end
    if hub.keepScroll then hub.keepScroll("campb_rows|" .. tostring(ui.camp), mt) end

    -- ================================================================ RIGHT: SELECTED
    local st = tbl(2, { x = rx, y = y, width = rw, maxVisibleHeight = h })
    st:setColWidthPercent(1, 30)
    head(st, 2, "SELECTED", sel and sel.life or nil)
    if not sel then
        line(st, 2, "  Nothing picked.", C.label)
    else
        line(st, 2, "  " .. sel.title, C.value, K.font(9))
        for _, f in ipairs(sel.fields) do
            local r = st:addRow(true, { bgColor = C.clear })
            r[1]:createText("  " .. f[1], { color = C.label, fontsize = K.font(7) })
            r[2]:createText(asc(f[2]), { color = C.soft, fontsize = K.font(7), wordwrap = true })
        end
        head(st, 2, "WHAT YOU CAN DO")
        if #sel.actions == 0 then
            line(st, 2, "  Nothing here is yours to order: this is another realm's campaign, known to you through your sources.", C.label, K.font(7))
        end
        for _, a in ipairs(sel.actions) do
            local r = st:addRow(true, { bgColor = C.clear })
            r[1]:createText("  " .. asc(a.label), { color = a.on and C.cyan or C.grey, fontsize = K.font(7) })
            r[2]:createText(asc(a.why), { color = C.label, fontsize = K.font(7), wordwrap = true })
        end
        head(st, 2, "WHAT HAPPENED")
        for _, t in ipairs(sel.history) do line(st, 2, "  " .. t, C.label, K.font(7)) end
    end
end

AI_Influence.CampaignsBoardDraw = draw
log("aic_campaigns_boardui.lua loaded")
