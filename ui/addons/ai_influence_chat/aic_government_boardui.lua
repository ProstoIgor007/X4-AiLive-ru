-- aic_government_boardui.lua - GB1 GOVERNMENT tab, drawn (the approved GOVERNMENT canvas, UI-CANVAS-9 / DEC-100; the Government
-- UI spec's slice GB1 "the tab and your territory"). The CORPS method, X4's own widgets:
--   top     the ribbon: realm and size word, HOLDINGS - TERRITORY - DOMINION, the counts (a cell only when its fact is fed)
--   left    ORDERS OF THE DAY (decisions only - none exist before #903 G1), STANDING (direct rule, once, never counted), THE LOG
--   centre  lenses CHAIN / SECTORS (the others come with their slices); the realm's head card; SYSTEMS AND SECTORS
--   right   the picked place: who governs it or DIRECT RULE, your stations there, HAIL its governor
-- Facts from aic_government_board.lua (pure, govboardgate), read from Codex's A.GovernmentLine. The tab is listed only while that
-- getter exists (aic_hub TAB_NEEDS), so before it ships the hub is exactly as it was. Four tables: with the hub's two, six.
-- The board never reads the engine while drawing and redraws only when the getter's fingerprint changes (gb_refresh).
-- ASCII only in every literal.

AI_Influence = AI_Influence or {}

local function log(m) if DebugError then DebugError("[AICHAT][GOVB] " .. tostring(m)) end end

local ui = AI_Influence._govUI or { lens = "CHAIN", sel = nil, silenced = {}, folded = {} }
AI_Influence._govUI = ui

local C = {
    cyan = { r = 79, g = 195, b = 255, a = 100 }, amber = { r = 245, g = 165, b = 36, a = 100 }, green = { r = 61, g = 220, b = 132, a = 100 },
    gold = { r = 212, g = 175, b = 55, a = 100 }, panel = { r = 7, g = 17, b = 29, a = 100 }, card = { r = 10, g = 26, b = 43, a = 100 },
    head = { r = 13, g = 63, b = 104, a = 100 }, track = { r = 15, g = 45, b = 74, a = 100 }, sel = { r = 26, g = 122, b = 194, a = 100 },
    value = { r = 226, g = 240, b = 253, a = 100 }, label = { r = 143, g = 182, b = 216, a = 100 }, soft = { r = 207, g = 230, b = 251, a = 100 },
    clear = { r = 0, g = 0, b = 0, a = 0 },
}

local function now()
    local ok, t = pcall(function() return GetCurTime and GetCurTime() end)
    return (ok and tonumber(t)) or 0
end

-- CLAUDE 860 GOV-COMMISSION-1: the governors' ship orders move the board too (Gemini's A.GovShipOrders, read only)
local function shipFp()
    local A = AI_Influence
    if type(A.GovShipOrders) ~= "function" then return "" end
    local ok, rows = pcall(A.GovShipOrders, "player")
    if not ok or type(rows) ~= "table" then return "" end
    local parts = {}
    for _, r in ipairs(rows) do if type(r) == "table" then parts[#parts + 1] = tostring(r.id) .. ":" .. tostring(r.state) end end
    return "|ships" .. table.concat(parts, ",")
end

-- the hub's onUpdate asks this every gb_refresh seconds while the tab is open: true = something changed, redraw
function AI_Influence.GovBoardWatch()
    local A = AI_Influence
    if A.GovernmentRefresh then pcall(A.GovernmentRefresh) end   -- CLAUDE GB1 383: the picture arrives from MD a moment later
    local fp
    if ui.realm and ui.realm ~= "player" and A.GovernmentLine then   -- CLAUDE GB2 436: a foreign realm's own fingerprint
        local ok, line = pcall(A.GovernmentLine, ui.realm)
        fp = "abroad|" .. A.GovAbroadFingerprint(ok and line or nil)
    else
        fp = A.GovFingerprint(A.GovLineRead("player")) .. shipFp()
    end
    if fp ~= ui.fp then return true end
    return false
end
-- true while the board last drew without its picture (the hub then looks every second, not every gb_refresh seconds)
function AI_Influence.GovBoardPending() return ui.pending == true end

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
        if props.highlightMode == nil then props.highlightMode = "off" end
        props.backgroundID, props.backgroundColor = "solid", props.backgroundColor or C.panel
        return frame:addTable(cols, props)
    end
    local function head(t, cols, title)
        local r = t:addRow(true, { bgColor = C.head })
        r[1]:setColSpan(cols):createText("  " .. title, { color = C.soft, fontsize = K.font(9) })
    end
    local function line(t, cols, text, col, fs)
        local r = t:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(cols):createText(asc(text), { color = col or C.label, fontsize = fs or K.font(7), wordwrap = true })
        return r
    end
    local function button(cell, label, on, fn, col)
        cell:createButton({ active = on, bgColor = on and C.panel or C.card, highlightColor = C.track })
            :setText(asc(label), { halign = "center", color = on and (col or C.cyan) or C.label, fontsize = K.font(7) })
        if on then cell.handlers.onClick = act(fn) end
    end

    -- ================================================================ CLAUDE GB2 436: the realms you can open (Codex's GovernmentRealms;
    -- nil -> GB1 exactly as before). A realm the setting no longer admits falls back to yours.
    local realms = A.GovRealmList and A.GovRealmList() or nil
    ui.realm = ui.realm or "player"
    local found = false
    for _, r in ipairs(realms or {}) do if r.id == (ui.realm or "player") then found = true end end
    if not found then ui.realm = "player" end
    local function realmPicker(t, cols)
        if not realms or #realms < 2 then return end
        -- batch 437 (live 436): on your own realm 22 rows pushed ORDERS OF THE DAY off the top - the list folds there to one row
        if (ui.realm or "player") == "player" and not ui.realmsOpen then
            local fr = t:addRow(true, { bgColor = C.track })
            fr[1]:setColSpan(cols):createButton({ active = true, bgColor = C.track, highlightColor = C.track })
                :setText(asc("[+] OTHER REALMS (" .. (#realms - 1) .. ")"), { halign = "left", color = C.cyan, fontsize = K.font(7) })
            fr[1].handlers.onClick = act(function() ui.realmsOpen = true end)
            return
        end
        local hr = t:addRow(true, { bgColor = C.head })
        hr[1]:setColSpan(cols):createButton({ active = true, bgColor = C.head, highlightColor = C.track })
            :setText(asc("[-] REALMS (" .. #realms .. ")"), { halign = "left", color = C.soft, fontsize = K.font(9) })
        hr[1].handlers.onClick = act(function() ui.realmsOpen, ui.realm, ui.sel = false, "player", nil end)
        for _, r in ipairs(realms) do
            local on = (ui.realm or "player") == r.id
            local rr = t:addRow(true, { bgColor = on and C.track or C.clear })
            rr[1]:setColSpan(cols):createButton({ active = true, bgColor = on and C.sel or C.panel, highlightColor = C.track })
                :setText(asc("  " .. r.name), { halign = "left", color = on and C.value or C.label, fontsize = K.font(7) })
            rr[1].handlers.onClick = act(function() ui.realm, ui.sel = r.id, nil end)
        end
    end
    if ui.realm ~= "player" then
        if A.GovernmentRefresh then pcall(A.GovernmentRefresh) end
        local okL, raw = pcall(A.GovernmentLine, ui.realm)
        raw = okL and raw or nil
        ui.fp, ui.pending = "abroad|" .. A.GovAbroadFingerprint(raw), false
        local abroad = (type(A.GOV_ABROAD) == "table" and tonumber(A.GOV_ABROAD.facts)) or 1
        local F = A.GovAbroadFacts(raw, { now = now(), abroad = abroad })
        log("AIC GOVB abroad realm=" .. tostring(ui.realm) .. " sectors=" .. tostring(F and #F.sectors or -1) .. " met=" .. tostring(F and #F.met or -1)
            .. " reports=" .. tostring(F and #F.reports or -1) .. " act=" .. tostring(F ~= nil and F.act ~= nil) .. " abroad=" .. tostring(abroad))
        if hub.overComm then h = math.max(K.rowH(6), math.min(h, math.floor((Helper.viewHeight or 1080) * 0.74) - y)) end
        local gap = SX(12)
        local rb = tbl(2, { x = x, y = y, width = w })
        rb:setColWidthPercent(1, 64)
        local r1 = rb:addRow(true, { bgColor = C.card })
        r1[1]:createText(asc("  " .. string.upper(F and F.name or "this realm") .. " - AS YOU KNOW IT"), { color = C.value, fontsize = K.font(10) })
        r1[2]:createText(asc(F and (#F.sectors .. " SECTOR" .. ((#F.sectors == 1) and "" or "S") .. " ON YOUR MAP") or ""), { color = C.value, fontsize = K.font(8),
            mouseOverText = asc("Only sectors you have seen. A sector you have not seen is not counted.") })
        local top = y + rb:getFullHeight() + Helper.scaleY(10)
        local bh = h - (top - y)
        local lw, rw = math.floor(w * 0.22), math.floor(w * 0.30)
        local cw = w - lw - rw - 2 * gap
        local cx, rx = x + lw + gap, x + lw + gap + cw + gap
        -- LEFT: the realms
        local lt = tbl(1, { x = x, y = top, width = lw, maxVisibleHeight = bh })
        realmPicker(lt, 1)
        if hub.keepScroll then hub.keepScroll("gov_left_abroad", lt) end
        -- CENTRE: the realm, its last public act, the map you have seen
        local ct = tbl(2, { x = cx, y = top, width = cw, maxVisibleHeight = bh })
        ct:setColWidthPercent(1, 50)
        if not F then
            head(ct, 2, "NOT OPEN TO YOU")
            line(ct, 2, "  This realm is not open on your board. SETTINGS > POLITICAL > GOVERNMENT > Realms you can open.", C.label)
        else
            head(ct, 2, "THE REALM")
            line(ct, 2, "  " .. F.head, C.gold, K.font(8))
            head(ct, 2, "ITS LAST PUBLIC ACT")
            if F.act then
                line(ct, 2, "  " .. F.act.headline, C.value, K.font(8))
                if F.act.statement ~= "" then line(ct, 2, "  \"" .. F.act.statement .. "\"", C.soft) end
                line(ct, 2, "  " .. F.act.when .. ((F.act.when ~= "") and " - " or "") .. "from the " .. F.act.source, C.label)
            else
                line(ct, 2, "  " .. F.actNone, C.label)
            end
            head(ct, 2, "THE MAP YOU HAVE SEEN")
            line(ct, 2, "  " .. F.sectorLine, C.label)
            for _, s in ipairs(F.sectors) do
                local sr = ct:addRow(true, { bgColor = C.clear })
                sr[1]:createText(asc("  " .. s.name), { color = C.value, fontsize = K.font(7) })
                sr[2]:createText(asc(s.where or ""), { color = C.label, fontsize = K.font(7) })
            end
        end
        if hub.keepScroll then hub.keepScroll("gov_centre_abroad|" .. tostring(ui.realm), ct) end
        -- RIGHT: what you know that the galaxy does not
        local rt = tbl(2, { x = rx, y = top, width = rw, maxVisibleHeight = bh })
        rt:setColWidthPercent(1, 46)
        head(rt, 2, "PEOPLE YOU HAVE MET")
        if F and #F.met > 0 then
            for _, m in ipairs(F.met) do
                local mr = rt:addRow(true, { bgColor = C.clear })
                mr[1]:createText(asc("  " .. m.name), { color = C.value, fontsize = K.font(7) })
                mr[2]:createText(asc(m.what .. ((m.what ~= "") and " - " or "") .. m.when), { color = C.label, fontsize = K.font(7), wordwrap = true })
            end
        else
            line(rt, 2, "  " .. ((F and F.metNone) or "Not available yet."), C.label)
        end
        head(rt, 2, "YOUR AGENTS REPORT")
        if F and #F.reports > 0 then
            for _, r in ipairs(F.reports) do
                line(rt, 2, "  " .. r.text .. (r.disputed and "  (DISPUTED)" or ""), r.disputed and C.amber or C.soft)
                line(rt, 2, "  " .. r.conf .. ((r.conf ~= "" and r.when ~= "") and " - " or "") .. r.when, C.label)
            end
        else
            line(rt, 2, "  " .. ((F and F.reportsNone) or "Not available yet."), C.label)
        end
        line(rt, 2, "  SETTINGS > POLITICAL > GOVERNMENT: Realms you can open, Other governments show.", C.label)
        if hub.keepScroll then hub.keepScroll("gov_right_abroad", rt) end
        return
    end

    local lineData = A.GovLineRead("player")
    if A.GovernmentRefresh then pcall(A.GovernmentRefresh) end   -- CLAUDE GB1 383: Codex's owner throttles this to one request per 5 s
    ui.fp = A.GovFingerprint(lineData) .. shipFp()
    local tnow = now()
    local B = A.GovBoard(lineData, { now = tnow, silenced = ui.silenced, folded = ui.folded })
    log("AIC GOVB draw units=" .. tostring(B and #B.units or 0) .. " fp=" .. string.sub(tostring(ui.fp), 1, 40))
    -- live #1107b395: the first draw after a load says "not available yet" until MD's answer lands; until then the hub looks again
    -- every second instead of every gb_refresh seconds (AI_Influence.GovBoardPending)
    ui.pending = (not B) or (not B.unitsOn)
    if not B then
        local t = tbl(1, { x = x, y = y, width = w })
        line(t, 1, "  Your government is not available yet.", C.label, K.font(9))
        return
    end
    -- the conversation keep-out band (spec 0.5): over a live channel the board ends at y 0.74
    if hub.overComm then h = math.max(K.rowH(6), math.min(h, math.floor((Helper.viewHeight or 1080) * 0.74) - y)) end
    local gap = SX(12)

    -- ================================================================ TOP: THE RIBBON
    local rb = tbl(4, { x = x, y = y, width = w })
    rb:setColWidthPercent(1, 46); rb:setColWidthPercent(2, 18); rb:setColWidthPercent(3, 18)
    local r1 = rb:addRow(true, { bgColor = C.card })
    r1[1]:createText(asc("  " .. string.upper(B.realmName) .. " - " .. B.size), { color = C.value, fontsize = K.font(10) })
    for i, c in ipairs(B.ribbon[1]) do
        r1[i + 1]:createText(asc(c.k .. "  " .. c.v), { color = C.value, fontsize = K.font(8), mouseOverText = asc(c.why) })
    end
    local r2 = rb:addRow(true, { bgColor = C.card })
    local lad = {}
    for _, l in ipairs(B.ladder) do lad[#lad + 1] = l.on and ("[" .. l.w .. "]") or l.w end
    r2[1]:createText(asc("  " .. table.concat(lad, " - ")), { color = C.label, fontsize = K.font(8) })
    for i, c in ipairs(B.ribbon[2]) do
        r2[i + 1]:createText(asc(c.k .. "  " .. c.v), { color = C.value, fontsize = K.font(8), mouseOverText = asc(c.why) })
    end
    if B.toBecome then
        local r3 = rb:addRow(true, { bgColor = C.card })
        r3[1]:setColSpan(4):createText(asc("  " .. B.toBecome), { color = C.label, fontsize = K.font(7) })
    end
    local top = y + rb:getFullHeight() + Helper.scaleY(10)
    local bh = h - (top - y)
    local lw, rw = math.floor(w * 0.22), math.floor(w * 0.28)
    local cw = w - lw - rw - 2 * gap
    local cx, rx = x + lw + gap, x + lw + gap + cw + gap

    -- ================================================================ LEFT: ORDERS OF THE DAY / STANDING / THE LOG
    local lt = tbl(2, { x = x, y = top, width = lw, maxVisibleHeight = bh })
    lt:setColWidthPercent(1, 50)
    realmPicker(lt, 2)   -- CLAUDE GB2 436: the other realms, when the setting admits any
    -- live 455: "ORDERS OF THE DAY (0) - Nothing waits on you" beside the HUD's "13 decisions in the Orders of the Day": the
    -- government's own list is empty until it has offices (Government v2), so it is named for what it is and points to the
    -- fleet's waiting decisions (the tab badge's own count and words, aic_hubframe HubBadgesRead)
    head(lt, 2, "GOVERNMENT DECISIONS (0)")
    local okW, badges = pcall(function() return A.HubBadgesRead and A.HubBadgesRead() end)
    local fleetWait = okW and type(badges) == "table" and type(badges.CORPS) == "table" and badges.CORPS.why or nil
    line(lt, 2, "  No decision of government waits on you." .. (fleetWait and ("  " .. fleetWait .. " - on CORPS.") or ""), C.label)
    head(lt, 2, "STANDING")
    if #B.standing == 0 then
        line(lt, 2, B.govOn and "  Every place you hold has a governor." or "  Who governs your places is not available yet.", C.label)
    end
    for _, s in ipairs(B.standing) do
        line(lt, 2, "  " .. s.text, C.amber)
        local br = lt:addRow(true, { bgColor = C.clear })
        button(br[1], "OPEN", true, function() ui.lens, ui.sel = "SECTORS", s.units[1].key end)
        button(br[2], "LEAVE UNDER DIRECT RULE", true, function()
            for _, u in ipairs(s.units) do ui.silenced[u.key] = u.key .. "|" .. u.nst end
            log("AIC GOVB standing silenced " .. #s.units .. " place(s) until something changes there")
        end)
    end
    head(lt, 2, "THE LOG")
    if not B.logOn then line(lt, 2, "  The government's log is not available yet.", C.label)
    elseif #B.log == 0 then line(lt, 2, "  No entries.", C.label) end
    for _, e in ipairs(B.log) do
        local when = (tonumber(e.t) and A.TimeAgo) and A.TimeAgo(math.max(0, (tnow - tonumber(e.t)) / 3600)) or ""
        line(lt, 2, "  " .. when .. "  " .. tostring(e.text), C.soft)
    end
    -- CLAUDE 860 GOV-COMMISSION-1: SHIP ORDERS - what your governors asked the yards for, one hull per order, newest first
    -- (Gemini's A.GovShipOrders: the quote, the yard, the build task, what was paid, why a yard refused)
    if type(A.GovShipOrders) == "function" then
        local okS, orders = pcall(A.GovShipOrders, "player")
        orders = (okS and type(orders) == "table") and orders or {}
        local mode = A.GovShipMode and A.GovShipMode() or 1
        local function crText(n)
            local s = tostring(math.floor(tonumber(n) or 0)):reverse():gsub("(%d%d%d)", "%1,"):reverse()
            return (s:sub(1, 1) == "," and s:sub(2) or s) .. " Cr"
        end
        local STATE = { proposed = "WAITS FOR YOUR WORD", approved = "APPROVED", declined = "DECLINED", ordered = "ORDERED",
            building = "BUILDING", delivered = "DELIVERED", refused = "REFUSED", failed = "FAILED" }
        local COL = { proposed = C.cyan, delivered = C.green, refused = C.amber, failed = C.amber, declined = C.label }
        head(lt, 2, "SHIP ORDERS")
        if #orders == 0 then
            line(lt, 2, mode == 0 and "  Governors do not order ships (SETTINGS > ECONOMIC > GOVERNORS)." or "  No governor has ordered a ship.", C.label)
        end
        for _, o in ipairs(orders) do
            line(lt, 2, "  " .. tostring(o.ship) .. " at " .. tostring(o.yard), C.value)
            local bits = { STATE[o.state] or string.upper(tostring(o.state)), crText(o.price), "Governor " .. tostring(o.gov) }
            if o.task and o.task ~= "" and o.task ~= "0" then bits[#bits + 1] = "build " .. tostring(o.task) end
            if (tonumber(o.paid) or 0) > 0 then bits[#bits + 1] = "paid " .. crText(o.paid) end
            line(lt, 2, "    " .. table.concat(bits, " - "), COL[o.state] or C.soft)
            if o.state == "proposed" then line(lt, 2, "    Tell the governor yes or no when you next speak.", C.label) end
            if tostring(o.why or "") ~= "" and (o.state == "refused" or o.state == "failed" or o.state == "declined") then
                line(lt, 2, "    " .. tostring(o.why), C.label)
            end
        end
    end
    -- CLAUDE 914 TRAFFIC-CONTROL-1 S2: THE LAW - what you declared banned or wanted in your space (A.LawsView, Gemini)
    head(lt, 2, "THE LAW")
    do
        local okL, lv = pcall(function() return A.LawsView and A.LawsView("player") end)
        local TONE = { value = C.value, soft = C.soft, label = C.label }
        for _, ln in ipairs(A.GovLawLines(okL and lv or nil, tnow and (tnow / 3600) or nil)) do line(lt, 2, ln.text, TONE[ln.tone] or C.soft) end
    end
    if hub.keepScroll then hub.keepScroll("gov_left", lt) end

    -- ================================================================ CENTRE: lenses, the realm, SYSTEMS AND SECTORS
    local full = ui.lens == "SECTORS"
    local ncol = full and 5 or 4
    local ct = tbl(ncol, { x = cx, y = top, width = cw, maxVisibleHeight = bh })
    if full then
        ct:setColWidthPercent(1, 28); ct:setColWidthPercent(2, 24); ct:setColWidthPercent(3, 24); ct:setColWidthPercent(4, 8)
    else
        ct:setColWidthPercent(1, 32); ct:setColWidthPercent(2, 28); ct:setColWidthPercent(3, 30)
    end
    local lr = ct:addRow(true, { bgColor = C.clear })
    local lenses = { "CHAIN", "SECTORS" }
    if type(A.OfficeWarrant) == "function" and A.OfficesRefDraw then lenses[3] = "OFFICES" end   -- CLAUDE GB3 the OFFICES lens
    for i, l in ipairs(lenses) do
        local on = ui.lens == l
        lr[i]:createButton({ active = true, bgColor = on and C.sel or C.panel, highlightColor = C.track })
            :setText(l, { halign = "center", color = on and C.value or C.label, fontsize = K.font(7) })
        lr[i].handlers.onClick = act(function() ui.lens = l end)
    end
    if ui.lens == "OFFICES" and A.OfficesRefDraw then   -- CLAUDE GB3: OFFICES OF STATE in place of the realm and its sectors
        A.OfficesRefDraw(ct, ncol, K, C, asc, act)
    else
    if not full then
        head(ct, ncol, "REALM")
        local hr = ct:addRow(true, { bgColor = C.card })
        hr[1]:setColSpan(ncol):createText(asc("  " .. B.realmName .. ((B.ruler ~= "") and ("  -  " .. B.ruler) or "")), { color = C.gold, fontsize = K.font(9) })
        line(ct, ncol, "  Your government has no constitution yet.", C.label)
    end
    head(ct, ncol, "SYSTEMS AND SECTORS")
    local cols = full and { "  SECTOR", "KIND", "GOVERNED BY", "STN", "LAST REVIEW" } or { "  SECTOR", "KIND", "GOVERNED BY", "STN" }
    local chr = ct:addRow(false, { bgColor = C.clear })
    for i, t in ipairs(cols) do chr[i]:createText(t, { color = C.label, fontsize = K.font(7) }) end
    if not B.unitsOn then
        line(ct, ncol, "  Your sectors and holdings are not available yet.", C.label)
    elseif #B.units == 0 then
        line(ct, ncol, "  You own no sector and keep no station: there is nothing to govern yet.", C.label)
    elseif #B.rows == 0 then
        line(ct, ncol, "  Nowhere needs you: every place you hold has a governor (SETTINGS shows only where you are needed).", C.label)
    end
    for _, row in ipairs(B.rows) do
        if row.group then
            local gr = ct:addRow(true, { bgColor = C.track })
            gr[1]:setColSpan(ncol):createButton({ active = true, bgColor = C.track, highlightColor = C.track })
                :setText(asc((row.open and "[-] " or "[+] ") .. row.text), { halign = "left", color = C.cyan, fontsize = K.font(7) })
            gr[1].handlers.onClick = act(function() if ui.folded[row.system] == false then ui.folded[row.system] = nil else ui.folded[row.system] = false end end)
        else
            local u = row.unit
            local on = ui.sel == u.key
            local rr = ct:addRow(true, { bgColor = on and C.track or C.clear })
            rr[1]:createButton({ active = true, bgColor = on and C.sel or C.panel, highlightColor = C.track })
                :setText(asc((row.indent and "    " or "  ") .. u.name), { halign = "left", color = C.value, fontsize = K.font(7) })
            rr[1].handlers.onClick = act(function() ui.sel = u.key end)
            rr[2]:createText(asc(A.GovKindText(u)), { color = C.label, fontsize = K.font(7) })
            rr[3]:createText(asc(A.GovByText(u, B.govOn)), { color = u.direct and C.amber or (u.gov and C.value or C.label), fontsize = K.font(7) })
            rr[4]:createText(tostring(u.nst), { color = C.value, fontsize = K.font(7) })
            if full then rr[5]:createText(asc(A.GovReviewText(u, tnow)), { color = C.label, fontsize = K.font(7) }) end
        end
    end
    end   -- CLAUDE GB3 (the OFFICES lens)
    if hub.keepScroll then hub.keepScroll("gov_centre|" .. ui.lens, ct) end

    -- ================================================================ RIGHT: THE PICKED PLACE
    local rt = tbl(2, { x = rx, y = top, width = rw, maxVisibleHeight = bh })
    rt:setColWidthPercent(1, 50)
    local F = A.GovFile(B, ui.sel, tnow)
    if not F then
        head(rt, 2, "A PLACE YOU HOLD")
        line(rt, 2, "  Pick a sector or holding to see who governs it and your stations there.", C.label)
    else
        head(rt, 2, F.head)
        line(rt, 2, "  " .. F.sub, C.label)
        local ar = rt:addRow(true, { bgColor = C.clear })
        -- GOV-HAIL-1 (live 691: "That officer is not aboard any of your ships"): a governor who manages a station is hailed at
        -- his station; an officer aboard a ship by the CORPS hail, as before
        local byStation = F.hail and F.hail.station and A.StationHail ~= nil
        button(ar[1], F.hail and ("HAIL " .. string.upper(tostring(F.hail.name))) or "HAIL",
            F.hail ~= nil and (byStation or A.CorpsHail ~= nil) and not hub.overComm,
            function() if byStation then A.StationHail(F.hail.station, F.hail.name) else A.CorpsHail(F.hail.seed, F.hail.name) end end)
        ar[2]:createText("", {})
        line(rt, 2, "  " .. F.state, (F.state == "DIRECT RULE") and C.amber or ((F.state == "GOVERNED") and C.green or C.label), K.font(8))
        line(rt, 2, "  " .. F.stateText, C.soft)
        for _, f in ipairs(F.facts) do
            local fr = rt:addRow(true, { bgColor = C.clear })
            fr[1]:createText(asc("  " .. f.k), { color = C.label, fontsize = K.font(7) })
            fr[2]:createText(asc(f.v), { color = C.value, fontsize = K.font(7), wordwrap = true })
        end
        if F.needsHead then   -- CLAUDE 662 GOV-STEWARD-1: the station rounds
            line(rt, 2, "  " .. F.needsHead, F.needsBad and C.amber or C.green, K.font(8))
            for _, f in ipairs(F.needs or {}) do
                local nr = rt:addRow(true, { bgColor = C.clear })
                nr[1]:createText(asc("  " .. f.k), { color = f.bad and C.value or C.label, fontsize = K.font(7), wordwrap = true })
                nr[2]:createText(asc(f.v), { color = f.bad and C.amber or C.label, fontsize = K.font(7), wordwrap = true })
            end
        end
        -- CLAUDE 929 WORKFORCE-MIGRATION-1: WORKERS - appeal, policy, the month's moves (A.WorkforceSector; nothing when OFF)
        local okW, wv = pcall(function() return A.WorkforceSector and F.unit and A.WorkforceSector(F.unit.name) end)
        local WF = A.GovWorkforceLines and A.GovWorkforceLines(okW and wv or nil) or nil
        if WF then
            local WT = { good = C.green, label = C.label, warn = C.amber, bad = C.amber }   -- this board has no red
            line(rt, 2, "  " .. WF.head, WT[WF.tone] or C.label, K.font(8))
            for _, l in ipairs(WF.lines) do line(rt, 2, l.text, WT[l.tone] or C.label, K.font(7)) end
        end
        if F.state == "GOVERNED" and A.OfficeDutiesOn and A.OfficeDutiesOn() and A.OfficeRead then   -- CLAUDE GB3 p_officeDuties
            local dl = A.OfficeDutiesLine and A.OfficeDutiesLine(A.OfficeRead("governor"), 180)
            if dl then line(rt, 2, "  Duties: " .. dl, C.label) end
        end
        if F.state == "DIRECT RULE" then
            line(rt, 2, "  To name a governor, hail a manager of yours who works here and appoint them in person.", C.label)
            -- 754 GOV-HAIL-2: the way to do it, here - one HAIL per station manager, and the words that appoint
            for _, m in ipairs(F.managers or {}) do
                local mr = rt:addRow(true, { bgColor = C.clear })
                -- live 754: "HAIL THE MANAGER OF BASIC TRADING STATION EYY-6..." - the code was cut off; the button names the code,
                -- the station's name sits beside it
                button(mr[1], "HAIL THE MANAGER - " .. m.station, A.StationHail ~= nil and not hub.overComm,
                    function() A.StationHail(m.station, "the manager of " .. m.name) end)
                mr[2]:createText(asc("  " .. m.name), { color = C.label, fontsize = K.font(7) })
            end
            if F.managers and #F.managers > 0 then
                line(rt, 2, "  Then say: \"I appoint you governor of " .. tostring(F.sectorName) .. ".\"", C.label)
            end
        end
    end
    if hub.keepScroll then hub.keepScroll("gov_right", rt) end
end

AI_Influence.GovBoardDraw = draw
if AIC_Hub_Menu then
    AIC_Hub_Menu.extraTabs = AIC_Hub_Menu.extraTabs or {}
    AIC_Hub_Menu.extraTabs.GOVERNMENT = draw
    log("GOVERNMENT tab registered (listed only while A.GovernmentLine exists)")
else
    log("GOVERNMENT tab NOT registered - the hub is not loaded")
end
log("aic_government_boardui.lua loaded")
