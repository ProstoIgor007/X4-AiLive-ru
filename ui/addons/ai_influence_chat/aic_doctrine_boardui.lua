-- aic_doctrine_boardui.lua - UI-27 the DOCTRINE board, drawn (the approved "AiLive UI - Every Screen" canvas, Doctrine board).
-- Slice 1, DOCTRINE > HONOURS AND AWARDS, laid out as the canvas draws it (Ken 2026-11-04: "make sure ... it looks like the design
-- that you made in Canvas", with the classic page's own ribbons). Three tables of its own under the hub's page buttons:
--   left         THE HONOURS OF YOUR SERVICE - each family; each honour with its ribbon, its name and how many hold it (pick one)
--   right, top   the honour: its ribbon large, its name, what it is for, then WHO MAY AWARD IT / WHAT IT TAKES / HOW IT IS GIVEN
--                side by side
--   right, below HOLDERS - WITH THE DEED: each holder's medallion (the CORPS board's, by race, amber when acting), name and day,
--                the deed on their citation, and aboard what and in which battle
-- The ribbons are aic_ribbon_<code> (libraries/icons.xml, the classic page's own). Every fact comes from aic_doctrine_board.lua
-- (pure, doctrineboardgate). ASCII only in every literal (#422). SETTINGS > OTHER > INTERFACE "Doctrine screen": BOARD / CLASSIC.
-- Slice 2, DOCTRINE > OPERATION ORDER (UI-CANVAS-6, Ken approved 2026-11-03), is drawn at the end of this file.

AI_Influence = AI_Influence or {}

local function log(m) if DebugError then DebugError("[AICHAT][DOCB] " .. tostring(m)) end end

local ui = AI_Influence._docbUI or { sel = nil }
AI_Influence._docbUI = ui

-- the canvas's palette (Doctrine.dc.html), the CORPS board's where they meet
local C = {
    panel = { r = 7, g = 17, b = 29, a = 100 }, head = { r = 13, g = 63, b = 104, a = 100 }, card = { r = 11, g = 26, b = 43, a = 100 },
    sel = { r = 15, g = 45, b = 74, a = 100 }, cyan = { r = 79, g = 195, b = 255, a = 100 }, value = { r = 226, g = 240, b = 253, a = 100 },
    soft = { r = 207, g = 230, b = 251, a = 100 }, label = { r = 143, g = 182, b = 216, a = 100 }, dim = { r = 95, g = 143, b = 191, a = 100 },
    amber = { r = 245, g = 165, b = 36, a = 100 }, green = { r = 61, g = 220, b = 132, a = 100 }, white = { r = 255, g = 255, b = 255, a = 100 },
    clear = { r = 0, g = 0, b = 0, a = 0 },
}

-- an officer on the roster: rank and name as the CORPS board writes them, and their medallion
local function officer(tok)
    local A = AI_Influence
    for _, o in ipairs(A._corpsOfficers or {}) do
        if o.token == tok then
            local rank = A.CorpsRankOf and A.CorpsRankOf(o, A._rankRegistry) or nil
            local t = rank and A.CorpsTitle and A.CorpsTitle(rank) or nil
            local e = type(A._rankRegistry) == "table" and A._rankRegistry[tok] or nil
            return ((t and t ~= "") and (t .. " ") or "") .. tostring(o.name or ""), o.race, (type(e) == "table" and e.a) and "acting" or "conf"
        end
    end
    return nil
end
local function nameOf(tok) return (officer(tok)) end
local function s0(x) return tostring(x == nil and "" or x) end

function AI_Influence.DoctrineHonoursBoardDraw(frame, x, y, w, h)
    local A = AI_Influence
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local asc = K.ascii or function(t) return tostring(t) end
    local Helper = rawget(_G, "Helper")
    local SX, SY = Helper.scaleX, Helper.scaleY
    if type(A._honours) ~= "table" and A.HonoursEnsure then pcall(A.HonoursEnsure, function() hub.refresh() end) end
    local guide = (A.HonoursGuide and A.HonoursGuide()) or {}
    local groups = A.DocBoardHonours(guide, A._honours)
    -- the first honour anyone holds is shown first; the choice is kept while the tab is open
    if not ui.sel then
        for _, g in ipairs(groups) do for _, it in ipairs(g.items) do if not ui.sel and it.count > 0 then ui.sel = it.code end end end
        ui.sel = ui.sel or (groups[1] and groups[1].items[1] and groups[1].items[1].code)
    end
    local day = (A.GameDay and A.GameDay()) or 0
    local cur = ui.sel and A.DocBoardHonour(ui.sel, guide, A._honours, nameOf, day) or nil

    local gap = SX(12)
    local lw = math.floor(w * 0.30)
    local rx, rw = x + lw + gap, w - lw - gap
    local function tbl(cols, props)
        props.tabOrder = K.nextTab()
        props.backgroundID, props.backgroundColor = "solid", C.panel
        return frame:addTable(cols, props)
    end

    -- ================================================================ LEFT: the honours, with their ribbons
    local lt = tbl(3, { x = x, y = y, width = lw, maxVisibleHeight = h })
    lt:setColWidthPercent(1, 20); lt:setColWidthPercent(2, 58)
    local hr = lt:addRow(false, { bgColor = C.head })
    hr[1]:setColSpan(2):createText("  THE HONOURS OF YOUR SERVICE", { color = C.value, fontsize = K.font(9) })
    hr[3]:createText("holders in your corps", { color = C.soft, fontsize = K.font(7), halign = "right" })
    if type(A._honours) ~= "table" then
        local r = lt:addRow(false, {})
        r[1]:setColSpan(3):createText("  Fleet Personnel is still reading the service records.", { color = C.dim, wordwrap = true })
    end
    for _, g in ipairs(groups) do
        local gr = lt:addRow(false, {})
        gr[1]:setColSpan(3):createText("  " .. asc(g.name), { color = C.label, fontsize = K.font(7) })
        for _, it in ipairs(g.items) do
            local on = (it.code == ui.sel)
            local r = lt:addRow(true, { bgColor = on and C.sel or C.clear })
            r[1]:createIcon("aic_ribbon_" .. it.code, { scaling = false, width = SX(64), height = SY(16), x = SX(8) })
            r[2]:createButton({ active = true, bgColor = on and C.sel or C.panel, highlightColor = C.sel, borderColor = on and C.sel or C.panel })
                :setText(asc(it.name), { halign = "left", color = it.live and C.value or C.dim, fontsize = K.font(9) })
            r[2].handlers.onClick = function() ui.sel = it.code; hub.refresh() end
            r[3]:createText(asc(it.words), { color = (it.count > 0) and C.value or C.dim, halign = "right", fontsize = K.font(8) })
        end
    end
    if hub.keepScroll then hub.keepScroll("docb_list", lt) end

    -- ================================================================ RIGHT, TOP: the honour
    local topH = math.floor(h * 0.30)
    local ct = tbl(4, { x = rx, y = y, width = rw, maxVisibleHeight = topH })
    ct:setColWidthPercent(1, 16); ct:setColWidthPercent(2, 28); ct:setColWidthPercent(3, 28)
    if not cur then
        local r = ct:addRow(false, {})
        r[1]:setColSpan(4):createText("  Select an honour on the left.",
            { color = C.label, wordwrap = true })
        return
    end
    local r1 = ct:addRow(false, { bgColor = C.panel })
    r1[1]:createIcon("aic_ribbon_" .. cur.code, { scaling = false, width = SX(120), height = SY(30), x = SX(10), y = SY(8) })
    r1[2]:setColSpan(3):createText(asc(cur.name), { color = C.value, fontsize = K.font(18) })
    local r2 = ct:addRow(false, {})
    r2[1]:createText((not cur.live) and "  NOT AWARDED YET" or "", { color = C.amber, fontsize = K.font(7) })
    r2[2]:setColSpan(3):createText(asc(cur.f), { color = C.soft, fontsize = K.font(10), wordwrap = true })
    local r3 = ct:addRow(false, {})
    r3[1]:createText("", {})
    r3[2]:createText("WHO MAY AWARD IT", { color = C.label, fontsize = K.font(7) })
    r3[3]:createText("WHAT IT TAKES", { color = C.label, fontsize = K.font(7) })
    r3[4]:createText("HOW IT IS GIVEN", { color = C.label, fontsize = K.font(7) })
    local r4 = ct:addRow(false, {})
    r4[1]:createText("", {})
    r4[2]:createText(asc((cur.by == "automatic") and "No one - the record awards it" or ((cur.by ~= "") and cur.by or "-")), { color = C.value, fontsize = K.font(9), wordwrap = true })
    r4[3]:createText(asc((cur.req ~= "") and cur.req or "-") .. (cur.grades and ("  Grades: " .. asc(cur.grades)) or ""), { color = C.value, fontsize = K.font(9), wordwrap = true })
    r4[4]:createText(asc(cur.how), { color = cur.live and C.value or C.dim, fontsize = K.font(9), wordwrap = true })

    -- ================================================================ RIGHT, BELOW: the holders, with their deeds
    local used = topH
    if ct.getFullHeight then local okH, fh = pcall(ct.getFullHeight, ct); if okH and tonumber(fh) then used = math.min(topH, math.ceil(fh)) end end
    local ht = tbl(3, { x = rx, y = y + used + gap, width = rw, maxVisibleHeight = h - used - gap })
    ht:setColWidthPercent(1, 8); ht:setColWidthPercent(2, 66)
    -- live 199: X4 scrolls only a table with selectable rows - with none, it asked for 1441 px of 785 and drew nothing
    local hh = ht:addRow(false, { bgColor = C.head })
    hh[1]:setColSpan(2):createText("  HOLDERS - WITH THE DEED", { color = C.value, fontsize = K.font(9) })
    local nh = #cur.holders + cur.more
    hh[3]:createText(nh .. ((nh == 1) and " officer" or " officers"), { color = C.soft, fontsize = K.font(7), halign = "right" })
    if #cur.holders == 0 then
        local r = ht:addRow(true, {})
        r[1]:setColSpan(3):createText(cur.live and "  No officer of yours holds it yet." or "  Nobody can hold it until the Fleet tracks its deed.",
            { color = C.dim, wordwrap = true })
    end
    for _, p in ipairs(cur.holders) do
        local _, race, ring = officer(p.tok)
        local a = ht:addRow(true, {})
        a[1]:createIcon(A.CorpsMedallion and A.CorpsMedallion(race, race and ring or "lost") or "aic_corps_med_unknown_conf",
            { scaling = false, width = SX(28), height = SX(32), x = SX(8), color = C.white })
        a[2]:createText(asc(p.who), { color = C.value, fontsize = K.font(10) })
        a[3]:createText(asc(p.when) .. ((p.times > 1) and ("  (x" .. p.times .. ")") or ""), { color = C.label, fontsize = K.font(8), halign = "right" })
        local b = ht:addRow(true, {})
        b[1]:createText("", {})
        b[2]:setColSpan(2):createText(asc(p.deed) .. ((p.where ~= "") and ("\n" .. asc(p.where)) or ""), { color = C.soft, fontsize = K.font(9), wordwrap = true })
    end
    if cur.more > 0 then
        local r = ht:addRow(true, {})
        r[1]:setColSpan(3):createText("  and " .. cur.more .. " more - each officer's file in CORPS holds the full record.", { color = C.dim })
    end
    if hub.keepScroll then hub.keepScroll("docb_detail|" .. tostring(ui.sel), ht) end
end

-- ================================================================================= slice 2: OPERATION ORDER
-- UI-CANVAS-6 (Ken approved 2026-11-03): the canvas's OPERATION ORDER board. Four tables of its own under the page buttons:
--   top          the page's title and intro, how many lines are filled, EXPAND ALL / COLLAPSE ALL
--   left         the sheet: each SMESC heading (its letter, how many lines filled, SHOW / HIDE GUIDANCE, "how it works") and each
--                line with its box, its hint, its example, its guidance and USE IT
--   right, top   YOUR ORDER as it will be pasted, a heading per row; COPY TO CLIPBOARD and CLEAR
--   right, below HOW TO ISSUE IT, A FULL EXAMPLE ORDER (PUT THIS ORDER ON THE SHEET) and WORDS YOU WILL HEAR, each folding
-- The draft is the classic page's own (hub.opDraft), so switching the look keeps it. Every fact: aic_doctrine_board.lua.
ui.open = ui.open or { [1] = true, [2] = true, [3] = true, [4] = true, [5] = true, issue = true, example = false, terms = false }

local function copyText(text)
    return pcall(function()
        local ffi = require("ffi")
        pcall(function() ffi.cdef[[ bool CopyToClipboard(const char*const text); ]] end)
        ffi.C.CopyToClipboard(text)
    end)
end

function AI_Influence.DoctrineOrderBoardDraw(frame, x, y, w, h)
    local A = AI_Influence
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local asc = K.ascii or function(t) return tostring(t) end
    local Helper = rawget(_G, "Helper")
    local SX, SY = Helper.scaleX, Helper.scaleY
    local fm = A.FIELD_MANUAL or {}
    hub.opDraft = hub.opDraft or {}
    local sheet = A.DocBoardOrder(hub.opDraft, A.SMESC_FIELDS, fm.opord)
    local composed = A.SmescCompose and A.SmescCompose(hub.opDraft) or ""
    local gap = SX(12)
    local function tbl(cols, props)
        props.tabOrder = K.nextTab()
        props.backgroundID, props.backgroundColor = "solid", C.panel
        return frame:addTable(cols, props)
    end
    local function heightOf(t, cap)
        local okH, fh = pcall(function() return t:getFullHeight() end)
        return (okH and tonumber(fh)) and math.min(cap, math.ceil(fh)) or cap
    end
    local function setAll(v)
        for i = 1, #A.DOCB.ORDER_HEADS do ui.open[i] = v end
        ui.open.issue, ui.open.example, ui.open.terms = v, v, v
        hub.refresh()
    end

    -- ================================================================ TOP: the title, the intro, EXPAND ALL / COLLAPSE ALL
    local tt = tbl(4, { x = x, y = y, width = w, maxVisibleHeight = math.floor(h * 0.16) })
    tt:setColWidthPercent(1, 64); tt:setColWidthPercent(2, 12); tt:setColWidthPercent(3, 12)
    local r1 = tt:addRow(true, {})
    r1[1]:createText("OPERATION ORDER (SMESC)", { color = C.cyan, fontsize = K.font(14) })
    r1[2]:createText(sheet.filled .. " of " .. sheet.total .. " lines filled", { color = C.label, halign = "right", fontsize = K.font(8) })
    r1[3]:createButton({ active = true, bgColor = C.card, highlightColor = C.sel }):setText("EXPAND ALL", { halign = "center", fontsize = K.font(8) })
    r1[3].handlers.onClick = function() setAll(true) end
    r1[4]:createButton({ active = true, bgColor = C.card, highlightColor = C.sel }):setText("COLLAPSE ALL", { halign = "center", fontsize = K.font(8) })
    r1[4].handlers.onClick = function() setAll(false) end
    local r2 = tt:addRow(true, {})
    r2[1]:setColSpan(4):createText(asc(fm.opord_intro or ""), { color = C.soft, wordwrap = true, fontsize = K.font(9) })
    local topUsed = heightOf(tt, math.floor(h * 0.16))
    local by = y + topUsed + gap
    local bh = h - topUsed - gap

    local rw = math.floor(w * 0.34)
    local lw = w - rw - gap
    local rx = x + lw + gap

    -- ================================================================ LEFT: the sheet
    local st = tbl(4, { x = x, y = by, width = lw, maxVisibleHeight = bh })
    st:setColWidthPercent(1, 24); st:setColWidthPercent(2, 52); st:setColWidthPercent(3, 12)
    for _, sec in ipairs(sheet.sections) do
        local open = ui.open[sec.n] == true
        local hr = st:addRow(true, { bgColor = C.head })
        hr[1]:setColSpan(2):createText(asc(sec.letter .. "    " .. sec.title .. "  -  " .. sec.sub), { color = C.value, fontsize = K.font(10) })
        hr[3]:createText(sec.filled .. " of " .. sec.total, { color = (sec.filled > 0) and C.green or C.label, halign = "center", fontsize = K.font(8) })
        hr[4]:createButton({ active = true, bgColor = C.card, highlightColor = C.sel })
            :setText(open and "HIDE GUIDANCE" or "SHOW GUIDANCE", { halign = "center", fontsize = K.font(7) })
        hr[4].handlers.onClick = function() ui.open[sec.n] = not open; hub.refresh() end
        if open and sec.how ~= "" then
            local wr = st:addRow(true, {})
            wr[1]:setColSpan(4):createText(asc(sec.how), { color = C.label, wordwrap = true, fontsize = K.font(9) })
        end
        for _, f in ipairs(sec.fields) do
            local a = st:addRow(true, {})
            a[1]:createText(asc(f.label), { color = C.value, fontsize = K.font(10) })
            a[2]:createEditBox({ height = Helper.standardButtonHeight, defaultText = asc(f.value), maxChars = 240, selectTextOnActivation = false })
            a[2].handlers.onTextChanged = function(_, text) if text ~= nil then hub.opDraft[f.id] = text end end
            a[2].handlers.onEditBoxDeactivated = function(_, text) if text ~= nil then hub.opDraft[f.id] = text end; hub.refresh() end
            if open and f.ex ~= "" then
                a[3]:setColSpan(2):createButton({ active = true, bgColor = C.panel, highlightColor = C.sel })
                    :setText("USE IT", { halign = "center", color = C.label, fontsize = K.font(7) })
                a[3].handlers.onClick = function() hub.opDraft[f.id] = f.ex; hub.opMsg = nil; hub.refresh() end
            end
            if f.hint ~= "" or open then
                local b = st:addRow(true, {})
                b[1]:createText(asc(f.hint), { color = C.dim, wordwrap = true, fontsize = K.font(8) })
                b[2]:setColSpan(3):createText(open and (asc("e.g. \"" .. f.ex .. "\"") .. "\n" .. asc(f.why)) or "", { color = C.soft, wordwrap = true, fontsize = K.font(8) })
            end
        end
    end
    if hub.keepScroll then hub.keepScroll("docb_order", st) end

    -- ================================================================ RIGHT, TOP: YOUR ORDER, as it will be pasted
    local capO = math.floor(bh * 0.46)
    local ot = tbl(4, { x = rx, y = by, width = rw, maxVisibleHeight = capO })
    ot:setColWidthPercent(1, 22); ot:setColWidthPercent(2, 28); ot:setColWidthPercent(3, 25)
    local oh = ot:addRow(true, { bgColor = C.head })
    oh[1]:setColSpan(2):createText("  YOUR ORDER", { color = C.value, fontsize = K.font(9) })
    -- 824 (#104 UI-12): the length against the chat box's 2000 characters - amber, and SEND held, when it would be cut.
    -- 825 (live 824): the count comes FIRST - the cell clips its tail, and the tail was the count.
    local cLen, cMax, cFits = 0, 2000, true
    if A.DocOrderFits then cLen, cMax, cFits = A.DocOrderFits(asc(composed)) end
    oh[3]:setColSpan(2):createText(cLen .. " / " .. cMax .. " characters, as pasted",
        { color = cFits and C.soft or C.amber, halign = "right", fontsize = K.font(7) })
    if #sheet.composed == 0 then
        local r = ot:addRow(true, {})
        r[1]:setColSpan(4):createText("  (fill in the lines on the left - only what you need)", { color = C.dim, wordwrap = true })
    end
    for _, c in ipairs(sheet.composed) do
        local r = ot:addRow(true, {})
        r[1]:createText("  " .. c.head, { color = C.cyan, fontsize = K.font(8) })
        r[2]:setColSpan(3):createText(asc(c.text), { color = C.value, wordwrap = true, fontsize = K.font(9) })
    end
    local br2 = ot:addRow(true, {})
    br2[1]:setColSpan(2):createButton({ active = composed ~= "", bgColor = (composed ~= "") and C.head or C.card, highlightColor = C.sel })
        :setText("COPY TO CLIPBOARD", { halign = "center", fontsize = K.font(8) })
    br2[1].handlers.onClick = function()
        local ok = copyText(asc(composed))
        hub.opMsg = ok and "Copied - open the officer's comm and paste it (Ctrl+V)." or "Copy failed - select the order text instead."
        hub.refresh()
    end
    br2[3]:setColSpan(2):createButton({ active = true, bgColor = C.card, highlightColor = C.sel }):setText("CLEAR", { halign = "center", fontsize = K.font(8) })
    br2[3].handlers.onClick = function() hub.opDraft, hub.opMsg = {}, nil; hub.refresh() end
    -- #71 (approved, the written-order workflow's gap): SEND TO an officer - his channel opens through the CORPS hail (aboard one of
    -- your ships and in comms range, or the game says where he is) with this order in the box: the ordinary command path, so his
    -- answer and the receipts are the same as typing it. SETTINGS "Operation order SEND": INTO THE CHAT (you press SEND) / SENDS AT ONCE.
    local offs, byTok = {}, {}
    for _, o in ipairs(A._corpsOfficers or {}) do
        if type(o) == "table" and o.token and o.seed and tostring(o.seed) ~= "" then
            byTok[o.token] = o
            offs[#offs + 1] = { id = o.token, text = asc(tostring(o.name or "?")), icon = "", displayremoveoption = false }
        end
    end
    if ui.sendTok and not byTok[ui.sendTok] then ui.sendTok = nil end
    local sr = ot:addRow(true, {})
    if #offs == 0 then
        sr[1]:setColSpan(4):createText("  No officer to send it to yet.", { color = C.dim, fontsize = K.font(8) })
    else
        sr[1]:setColSpan(2):createDropDown(offs, { height = Helper.standardButtonHeight, startOption = ui.sendTok or "",
                                                   textOverride = (not ui.sendTok) and "Choose an officer" or nil })
            :setTextProperties({ fontsize = K.font(8) })
        sr[1].handlers.onDropDownConfirmed = function(_, id) ui.sendTok = id; hub.refresh() end
        local to = ui.sendTok and byTok[ui.sendTok]
        local now2 = (tonumber(A.DOCB.send) == 2)
        sr[3]:setColSpan(2):createButton({ active = composed ~= "" and cFits and to ~= nil and A.CorpsHail ~= nil and not hub.overComm,
                                           bgColor = (composed ~= "" and cFits and to) and C.head or C.card, highlightColor = C.sel })
            :setText(to and ((now2 and "SEND TO " or "OPEN COMM: ") .. asc(string.upper(tostring(to.name)))) or "SEND", { halign = "center", fontsize = K.font(8) })
        sr[3].handlers.onClick = function()
            if not (to and composed ~= "") then return end
            local okN, rt0 = pcall(GetCurRealTime)
            A._orderFill = { seed = tostring(to.seed), line = asc(composed), at = okN and tonumber(rt0) or 0, send = now2 }
            local ok, why = A.CorpsHail(to.seed, to.name)
            if not ok then A._orderFill = nil; hub.opMsg = tostring(why or "The channel could not be opened."); hub.refresh() end
        end
    end
    if not cFits then   -- 824: say why SEND is held and what to do
        local r = ot:addRow(true, {})
        r[1]:setColSpan(4):createText("  Too long for one message by " .. (cLen - cMax) .. " characters - shorten a line, or send the rest"
            .. " afterwards as a second order.", { color = C.amber, wordwrap = true, fontsize = K.font(8) })
    end
    if hub.opMsg then
        local r = ot:addRow(true, {})
        r[1]:setColSpan(4):createText("  " .. asc(hub.opMsg), { color = C.green, wordwrap = true, fontsize = K.font(8) })
    end
    local oUsed = heightOf(ot, capO)

    -- ================================================================ RIGHT, BELOW: the three references, each folding
    local ft = tbl(2, { x = rx, y = by + oUsed + gap, width = rw, maxVisibleHeight = bh - oUsed - gap })
    ft:setColWidthPercent(1, 30)
    local issue = s0(fm.issue):gsub("^HOW TO ISSUE IT:%s*", "")
    local refs = {
        { k = "issue", title = "HOW TO ISSUE IT", text = issue:sub(1, 1):upper() .. issue:sub(2) },
        { k = "example", title = "A FULL EXAMPLE ORDER", text = s0(fm.example), fill = true },
        { k = "terms", title = "WORDS YOU WILL HEAR", terms = A.DocBoardTerms(fm.terms), text = s0(fm.terms) },
    }
    for _, rf in ipairs(refs) do
        local open = ui.open[rf.k] == true
        local hr = ft:addRow(true, { bgColor = C.head })
        hr[1]:setColSpan(2):createButton({ active = true, bgColor = C.head, highlightColor = C.sel })
            :setText((open and "[-]  " or "[+]  ") .. rf.title, { halign = "left", fontsize = K.font(9) })
        hr[1].handlers.onClick = function() ui.open[rf.k] = not open; hub.refresh() end
        if open then
            if rf.terms and #rf.terms >= 2 then
                for _, tm in ipairs(rf.terms) do
                    local r = ft:addRow(true, {})
                    r[1]:createText("  " .. asc(tm.k), { color = C.cyan, wordwrap = true, fontsize = K.font(8) })
                    r[2]:createText(asc(tm.v), { color = C.soft, wordwrap = true, fontsize = K.font(8) })
                end
            else
                local r = ft:addRow(true, {})
                r[1]:setColSpan(2):createText(asc(rf.text), { color = C.soft, wordwrap = true, fontsize = K.font(9) })
            end
            if rf.fill then
                local r = ft:addRow(true, {})
                r[1]:setColSpan(2):createButton({ active = true, bgColor = C.card, highlightColor = C.sel })
                    :setText("PUT THIS ORDER ON THE SHEET", { halign = "center", fontsize = K.font(8) })
                r[1].handlers.onClick = function()
                    local d = {}
                    for k, v in pairs(A.DOCB.EXAMPLE_ORDER) do d[k] = v end
                    hub.opDraft, hub.opMsg = d, nil
                    hub.refresh()
                end
            end
        end
    end
    if hub.keepScroll then hub.keepScroll("docb_orefs", ft) end
end

-- ================================================================================= slice 3: OUR DOCTRINE
-- Left: OUR DOCTRINE - WHAT BINDS YOUR OFFICERS (each tenet D-n, its record, BINDING / GUIDANCE / OFF, REMOVE; then ADD).
-- Right: BEFORE THE BOARD (boards of inquiry and their findings); YOUR OFFICERS RECOMMEND (ACCEPT / REJECT); the last
-- officer's own lessons. Everything the classic page did is here: ADD (Enter or the button), the count, the refusal reason,
-- REMOVE, ACCEPT, REJECT, the lessons and the OFF warning.
local TONE = { good = C.green, bad = { r = 226, g = 96, b = 76, a = 100 }, amber = C.amber, dim = C.dim }

function AI_Influence.DoctrineOursBoardDraw(frame, x, y, w, h)
    local A = AI_Influence
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local asc = K.ascii or function(t) return tostring(t) end
    local Helper = rawget(_G, "Helper")
    local SX = Helper.scaleX
    if A.DocHydrate then pcall(A.DocHydrate) end
    local cfg = A.DOC_CFG or {}
    local docs = (A._docs and A._docs.player) or {}
    -- a fence binds only on a sector the player knows by name (aic_doctrine.lua). The known sectors ride in a conversation's
    -- context; with none since the reload, ask the game for the known clusters' sectors (live 206: every fence read GUIDANCE)
    local function knownSectors()
        local ks = A.KnownSectors and A.KnownSectors(A._lastCtx) or {}
        if #ks > 0 then return ks end
        local out = {}
        pcall(function()
            for _, cl in ipairs(GetClusters(true) or {}) do
                for _, sec in ipairs(GetSectors(cl) or {}) do
                    local nm = GetComponentData(sec, "name")
                    if nm and nm ~= "" then out[#out + 1] = nm end
                end
            end
        end)
        return out
    end
    local okK, ks = pcall(knownSectors)
    ks = okK and ks or {}
    local okC, clauses = pcall(function()
        if cfg.enabled == false or not A.DocClauses then return {} end
        return A.DocClauses(docs, ks)
    end)
    local ours = A.DocBoardOurs(docs, cfg.enabled, okC and clauses or {}, A.GameDay and A.GameDay())
    local gap = SX(12)
    local lw = math.floor(w * 0.56)
    local rx, rw = x + lw + gap, w - lw - gap
    local function tbl(cols, props)
        props.tabOrder = K.nextTab()
        props.backgroundID, props.backgroundColor = "solid", C.panel
        return frame:addTable(cols, props)
    end
    local function heightOf(t, cap)
        local okH, fh = pcall(function() return t:getFullHeight() end)
        return (okH and tonumber(fh)) and math.min(cap, math.ceil(fh)) or cap
    end
    local function add()
        if A.PlayerDoctrineAdd then
            local typed = hub.docDraft
            local ok, why = A.PlayerDoctrineAdd(typed)
            hub.docMsg = ok and nil or why
            -- #104 part 2: added, but a fence on a place no sector resolves to blocks nothing - say so at once
            hub.docWarn = ok and A.DocBoardFenceWarn and A.DocBoardFenceWarn(typed, ks) or nil
            if ok then hub.docDraft = nil end
        end
        hub.refresh()
    end

    -- ================================================================ LEFT: your doctrine, then ADD
    local lt = tbl(4, { x = x, y = y, width = lw, maxVisibleHeight = h })
    lt:setColWidthPercent(1, 9); lt:setColWidthPercent(2, 63); lt:setColWidthPercent(3, 14)
    local hr = lt:addRow(true, { bgColor = C.head })
    hr[1]:setColSpan(2):createText("  OUR DOCTRINE - WHAT BINDS YOUR OFFICERS", { color = C.value, fontsize = K.font(9) })
    hr[3]:setColSpan(2):createText("read by every officer before they act", { color = C.soft, halign = "right", fontsize = K.font(7) })
    if cfg.enabled == false then
        local r = lt:addRow(true, {})
        r[1]:setColSpan(4):createText("  DOCTRINE DOCUMENTS ARE OFF in SETTINGS - officers are not reading this.", { color = TONE.bad, wordwrap = true })
    end
    if #ours == 0 then
        local r = lt:addRow(true, {})
        r[1]:setColSpan(4):createText("  No doctrine written yet. Your officers fight by their training and their own lessons.", { color = C.dim, wordwrap = true })
    end
    for _, d in ipairs(ours) do
        local a = lt:addRow(true, {})
        a[1]:createText("  " .. d.n, { color = C.cyan, fontsize = K.font(10) })
        a[2]:createText(asc(d.text), { color = C.value, fontsize = K.font(10), wordwrap = true })
        a[3]:createText(d.state, { color = (d.state == "BINDING") and C.amber or ((d.state == "OFF") and C.dim or C.green), halign = "center", fontsize = K.font(8) })
        a[4]:createButton({ active = true, bgColor = C.card, highlightColor = C.sel }):setText("REMOVE", { halign = "center", fontsize = K.font(7) })
        a[4].handlers.onClick = function() if A.PlayerDoctrineRemove then A.PlayerDoctrineRemove(d.i) end; hub.docWarn = nil; hub.refresh() end
        local b = lt:addRow(true, {})
        b[1]:createText("  " .. ((A.DocBoardScopeWord and A.DocBoardScopeWord(d.scope)) or d.scope:sub(1, 4)), { color = C.dim, fontsize = K.font(7) })
        b[2]:setColSpan(3):createText(asc(d.live) .. "\n" .. asc(d.why), { color = C.label, fontsize = K.font(8), wordwrap = true })
        local fw = (cfg.enabled ~= false) and A.DocBoardFenceWarn and A.DocBoardFenceWarn(d.text, ks) or nil   -- #104 part 2
        if fw then
            local wr = lt:addRow(true, {})
            wr[2]:setColSpan(3):createText(asc(fw), { color = C.amber, fontsize = K.font(8), wordwrap = true })
        end
    end
    local er = lt:addRow(true, {})
    er[1]:setColSpan(2):createEditBox({ height = Helper.standardButtonHeight, defaultText = asc(hub.docDraft or "Type a tenet, e.g. engagement: never chase raiders out of our sectors"),
                                        maxChars = 200, selectTextOnActivation = true })
    er[1].handlers.onTextChanged = function(_, text, tc) if text ~= nil then hub.docDraft = text end end   -- 898: X4 passes no third argument
    er[1].handlers.onEditBoxDeactivated = function(_, text, tc, conf)
        if tc and text ~= nil then hub.docDraft = text end
        if conf then add() end
    end
    er[3]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel }):setText("ADD", { halign = "center", fontsize = K.font(8) })
    er[3].handlers.onClick = add
    er[4]:createText(#docs .. " / " .. tostring(A.DOC_MAX or 12), { color = C.dim, halign = "center", fontsize = K.font(8) })
    local hint = lt:addRow(true, {})
    hint[1]:setColSpan(4):createText(asc(hub.docMsg and ("  Not added: " .. tostring(hub.docMsg))
        or (hub.docWarn and ("  Added - but " .. tostring(hub.docWarn)))
        or "  One sentence per tenet. Start one with combat:, offensive:, defensive:, supply:, extraction:, construction: or recon: for that branch; the rest is command doctrine."),
        { color = hub.docMsg and TONE.bad or (hub.docWarn and C.amber) or C.dim, wordwrap = true, fontsize = K.font(8) })
    -- DOCTRINE-2 phase 2 (CLAUDE, Gemini offline): the break-off lines the combat scripts obey, and who set them
    local stand, standNote = {}, nil
    if A._tuneMdSeen and A.DocBoardStanding then stand, standNote = A.DocBoardStanding(A.MD_TUNE) end
    if #stand > 0 then
        local sh = lt:addRow(true, { bgColor = C.head })
        sh[1]:setColSpan(2):createText("  STANDING ORDERS - WHERE YOUR CAPTAINS BREAK OFF", { color = C.value, fontsize = K.font(9) })
        sh[3]:setColSpan(2):createText("SETTINGS > MILITARY > ORDERS", { color = C.soft, halign = "right", fontsize = K.font(7) })
        for _, so in ipairs(stand) do
            local a = lt:addRow(true, {})
            a[1]:setColSpan(2):createText(asc("  " .. so.label .. ": " .. so.value), { color = C.value, fontsize = K.font(9) })
            a[3]:setColSpan(2):createText(so.state, { color = (so.state == "YOUR ORDER") and C.amber or ((so.state == "OFF") and C.dim or C.green), halign = "center", fontsize = K.font(8) })
            local b = lt:addRow(true, {})
            b[2]:setColSpan(3):createText(asc(so.why), { color = C.label, fontsize = K.font(8), wordwrap = true })
        end
        if standNote then
            local nr = lt:addRow(true, {})
            nr[1]:setColSpan(4):createText(asc("  " .. standNote), { color = C.amber, fontsize = K.font(8), wordwrap = true })
        end
    end
    if hub.keepScroll then hub.keepScroll("docb_ours", lt) end

    -- ================================================================ RIGHT: the boards, the recommendations, the last officer's lessons
    local cases = A.DocBoardCases(A._boards and A._boards.list, 5)
    local recs = A.DocBoardRecs(A._docs and A._docs.recs)
    local off = A.DocBoardOfficer(A._lastCard, cfg.officerOwn)
    local capA = math.floor(h * 0.50)
    local ct = tbl(3, { x = rx, y = y, width = rw, maxVisibleHeight = capA })
    ct:setColWidthPercent(1, 58); ct:setColWidthPercent(2, 24)
    local ch = ct:addRow(true, { bgColor = C.head })
    ch[1]:setColSpan(3):createText("  BEFORE THE BOARD - INQUIRIES AND THEIR FINDINGS", { color = C.value, fontsize = K.font(9) })
    if #cases == 0 then
        local r = ct:addRow(true, {})
        r[1]:setColSpan(3):createText("  No board has sat. A board sits on a real record: friendly fire that mattered, a commander who lost three ships or more, or a ship lost on an officer's order.",
            { color = C.dim, wordwrap = true, fontsize = K.font(8) })
    end
    for _, c in ipairs(cases) do
        local a = ct:addRow(true, {})
        a[1]:createText("  " .. asc(c.who), { color = C.value, fontsize = K.font(10) })
        a[2]:setColSpan(2):createText(c.finding, { color = TONE[c.tone] or C.dim, halign = "right", fontsize = K.font(8) })
        -- CLAUDE (Codex paused) 585 (live 584: one dense paragraph - the text fold drops the line breaks): the evidence, the officer's
        -- statement, the finding and the board are each a row of their own, in the order they happened
        local function part(text, color)
            local b = ct:addRow(true, { borderBelow = false })
            b[1]:setColSpan(3):createText(asc("  " .. text), { color = color or C.label, wordwrap = true, fontsize = K.font(8) })
        end
        part((tostring(c.what):gsub("^%l", string.upper)))   -- 586: the evidence is a sentence
        if c.said ~= "" then part(c.who .. ": \"" .. c.said .. "\"" .. (c.disputes and " - disputes it" or "")) end
        if c.reason ~= "" then part("Finding: " .. c.reason, C.value) end
        if c.board ~= "" then part(c.board .. ((c.d ~= "") and (", " .. c.d) or ""), C.dim) end
    end
    local used = heightOf(ct, capA)
    local capR = math.floor((h - used - gap) * 0.5)   -- #104 part 3: the rest is shared with THEIR DOCTRINE below
    local rt = tbl(4, { x = rx, y = y + used + gap, width = rw, maxVisibleHeight = capR })
    rt:setColWidthPercent(1, 12); rt:setColWidthPercent(2, 56); rt:setColWidthPercent(3, 15)
    local rh = rt:addRow(true, { bgColor = C.head })
    rh[1]:setColSpan(4):createText("  YOUR OFFICERS RECOMMEND", { color = C.value, fontsize = K.font(9) })
    if #recs == 0 then
        local r = rt:addRow(true, {})
        r[1]:setColSpan(4):createText("  No officer has recommended a change. After a battle, an officer may ask you to add, drop or revise a tenet.",
            { color = C.dim, wordwrap = true, fontsize = K.font(8) })
    end
    for _, r0 in ipairs(recs) do
        local a = rt:addRow(true, {})
        a[1]:setColSpan(2):createText(asc("  " .. r0.by .. " recommends: " .. r0.what .. " - because " .. r0.because), { color = C.soft, wordwrap = true, fontsize = K.font(8) })
        a[3]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel }):setText("ACCEPT", { halign = "center", fontsize = K.font(7) })
        a[3].handlers.onClick = function() if A.DocRecAccept then A.DocRecAccept(r0.i) end; hub.refresh() end
        a[4]:createButton({ active = true, bgColor = C.card, highlightColor = C.sel }):setText("REJECT", { halign = "center", fontsize = K.font(7) })
        a[4].handlers.onClick = function() if A.DocRecReject then A.DocRecReject(r0.i) end; hub.refresh() end
    end
    if off then
        local oh = rt:addRow(true, { bgColor = C.head })
        oh[1]:setColSpan(4):createText(asc("  THE DOCTRINE OF " .. string.upper(off.name ~= "" and off.name or "your last officer")
            .. (off.own and "" or " - set aside (officers' own doctrine is OFF)")), { color = C.value, fontsize = K.font(9) })
        for _, l in ipairs(off.lessons) do
            local a = rt:addRow(true, {})
            a[1]:createText("  " .. asc(l.short or l.scope), { color = C.dim, fontsize = K.font(7) })
            a[2]:setColSpan(3):createText(asc(l.text) .. "\n" .. asc(l.record), { color = C.label, wordwrap = true, fontsize = K.font(8) })
        end
    end
    if hub.keepScroll then hub.keepScroll("docb_oursr", rt) end

    -- ================================================================ RIGHT, BOTTOM: THEIR DOCTRINE - WHAT YOU KNOW (#104 part 3)
    -- The canvas's third panel. SETTINGS > POLITICAL > COUNCILS "Rival doctrine visible": WITH INTEL (an agent in place, or their
    -- council's minutes) / ALWAYS. Your agents come from their card (read here too when the INTEL board has not read it yet).
    if A._intbAgents == nil and A.LoadCard and not hub.docAgentsAsked then
        hub.docAgentsAsked = true
        A.LoadCard("aic_agents", function(card)
            A._intbAgents = (type(card) == "table" and type(card.agents) == "table") and card.agents or {}
            if hub.active and hub.refresh then hub.refresh() end
        end)
    end
    local mode = tonumber((A.DOCB or {}).rival) or 1
    local intel = A.DocBoardIntelFacs and A.DocBoardIntelFacs(A._intbAgents, A._intelMirror) or {}
    local okV, views = pcall(function() return A.FactionDoctrinesView and A.FactionDoctrinesView() or {} end)
    local theirs, hidden = {}, 0
    if A.DocBoardTheirs then theirs, hidden = A.DocBoardTheirs(okV and views or {}, mode, intel, nil, A.GameDay and A.GameDay()) end
    local usedR = heightOf(rt, capR)
    local ty = y + used + gap + usedR + gap
    local tt = tbl(2, { x = rx, y = ty, width = rw, maxVisibleHeight = math.max(Helper.scaleY(40), h - (ty - y)) })
    tt:setColWidthPercent(1, 9)
    local th = tt:addRow(true, { bgColor = C.head })
    th[1]:setColSpan(2):createText("  THEIR DOCTRINE - WHAT YOU KNOW", { color = C.value, fontsize = K.font(9) })
    local function tline(text, color, size)
        local r = tt:addRow(true, {})
        r[1]:setColSpan(2):createText(asc(text), { color = color or C.label, wordwrap = true, fontsize = K.font(size or 8) })
    end
    if cfg.enabled == false then
        tline("  Doctrine documents are OFF in SETTINGS - no realm keeps one.", C.dim)
    elseif #theirs == 0 then
        tline((mode == 2) and "  No realm's doctrine is on record yet."
            or "  You know no realm's doctrine. Place an agent in a realm, or come by its council's minutes, and its rules show here.", C.dim)
    end
    for _, r0 in ipairs(theirs) do
        local hr2 = tt:addRow(true, {})
        hr2[1]:setColSpan(2):createText(asc("  " .. string.upper(r0.name) .. "  -  " .. r0.src), { color = C.value, fontsize = K.font(9) })
        for _, t in ipairs(r0.tenets) do
            local a = tt:addRow(true, {})
            a[1]:createText("  " .. t.n .. ".", { color = C.cyan, fontsize = K.font(8) })
            a[2]:createText(asc(t.text .. ((t.origin ~= "" and t.origin ~= "standing lore") and (" (" .. t.origin .. ")") or "")),
                { color = C.soft, wordwrap = true, fontsize = K.font(8) })
        end
        for _, c in ipairs(r0.changes) do tline("     " .. c, C.label, 7) end
    end
    if hidden > 0 and mode ~= 2 and cfg.enabled ~= false then
        tline("  " .. hidden .. ((hidden == 1) and " realm keeps rules" or " realms keep rules") .. " you have no source for (SETTINGS > POLITICAL > COUNCILS).", C.dim, 7)
    end
    if hub.keepScroll then hub.keepScroll("docb_theirs", tt) end
end

log("aic_doctrine_boardui.lua loaded")
