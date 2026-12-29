-- aic_offices_boardui.lua - UI-25 CORPS > OFFICES, drawn (the approved Offices artboard, UI-CANVAS-3 Q1). The CORPS board's fourth
-- view (beside ROSTER, HONOURS and MEMORIAL), in its centre and right columns, the CORPS method:
--   centre  OFFICES - by family, with ALL / HELD / DUAL-HATTED / VACANT; a held row picks its officer
--   right   EVERY POST HELD (the officer picked: their seat in the chain and their offices, OPEN THE FILE / SHOW ON THE CHART /
--           HAIL - the CORPS board's own actions) / VACANT
-- Facts from aic_offices_board.lua (pure, officesboardgate). Two tables. No setting: a view has nothing to switch (UI-CANVAS-3).
-- ASCII only in every literal.

AI_Influence = AI_Influence or {}

local function log(m) if DebugError then DebugError("[AICHAT][OFFB] " .. tostring(m)) end end

-- the corps board calls this with its own frame, table maker, action wrapper, colours and columns
function AI_Influence.OfficesBoardDraw(frame, tbl, act, cx, y, cw, h, rx, rw, ui, K, C, hub)
    local A = AI_Influence
    local Helper = rawget(_G, "Helper")
    local SY = Helper.scaleY
    local asc = K.ascii or function(t) return tostring(t) end
    local SEL = C.sel or (K.TOK and K.TOK.sel) or C.cyan   -- the corps colours carry no selection colour: the hub's
    local st = A._corps
    local byTok = {}
    for _, o in ipairs(A._corpsOfficers or {}) do if type(o) == "table" and o.token then byTok[o.token] = o end end
    local stations = A._pwrbUI and A._pwrbUI.stations
    if stations == nil and A.PowerBoardReadStations then local ok, l = pcall(A.PowerBoardReadStations); stations = ok and l or nil end
    -- 316: the Director as THE DIRECTORATE reads the office record (one reader for both boards)
    local dirB
    if A.DirectorateBoard and A.DirectorateRead then local okD, bD = pcall(function() return A.DirectorateBoard(A.DirectorateRead()) end); dirB = okD and bD or nil end
    local ctx = {
        director = dirB and dirB.director or nil, directorReading = dirB and dirB.officeReading or false,
        st = st, layout = A.CorpsLayout and A.CorpsLayout() or { byId = {} }, byTok = byTok,
        rankOf = function(o) local ok, r = pcall(A.CorpsRankOf, o, A._rankRegistry); return ok and r or nil end,
        title = A.CorpsTitle, careerHolder = A.CareerOfficeHolder and A.CareerOfficeHolder() or nil,
        careerShore = A.CareerOfficeShore and A.CareerOfficeShore(st) or false, poi = A._ciPoi, stations = stations,
        nameOf = function(id, nm) if A.FacDisplay then local ok, n = pcall(A.FacDisplay, nm, id, "an unknown realm"); if ok and n then return n end end; return nm or id end,
        admiral = type(st) == "table" and type(st.seat) == "table" and st.seat["adm"] or nil,
        superiorOf = function(bid) if not (A.CorpsSuperiorOf and type(st) == "table") then return nil end; return (A.CorpsSuperiorOf(st, bid)) end,
    }
    local groups, vacant = A.OfficesBoard(ctx)
    ui.offFilter = ui.offFilter or "ALL"

    -- ================================================================ CENTRE: OFFICES
    local ot = tbl(4, { x = cx, y = y, width = cw, maxVisibleHeight = h })
    ot:setColWidthPercent(1, 26); ot:setColWidthPercent(2, 24); ot:setColWidthPercent(3, 22)
    local hr = ot:addRow(true, { bgColor = C.head })
    hr[1]:createText("  OFFICES", { color = C.value, fontsize = K.font(10) })
    hr[2]:setColSpan(3):createText("", {})   -- SHOW-DONT-TELL-1 (519)
    local fr = ot:addRow(true, { bgColor = C.clear })
    for i, f in ipairs(A.OFFB.FILTERS) do
        local on = ui.offFilter == f
        fr[i]:createButton({ active = true, bgColor = on and SEL or C.panel, highlightColor = C.track })
            :setText(f, { halign = "center", color = on and C.value or C.label, fontsize = K.font(7) })
        fr[i].handlers.onClick = act(function() ui.offFilter = f end)
    end
    local cr = ot:addRow(false, { bgColor = C.clear })
    for i, t in ipairs({ "  OFFICE", "HELD BY", "SEAT IN THE CHAIN", "DOING NOW" }) do cr[i]:createText(t, { color = C.label, fontsize = K.font(7) }) end
    for _, g in ipairs(groups) do
        local rows = {}
        for _, r in ipairs(g.rows) do if A.OfficesKeep(r, ui.offFilter) then rows[#rows + 1] = r end end
        if #rows > 0 then
            local gr = ot:addRow(true, { bgColor = C.track })
            gr[1]:setColSpan(2):createText(asc("  " .. g.name), { color = C.cyan, fontsize = K.font(8) })
            gr[3]:setColSpan(2):createText(asc(g.where), { color = C.label, fontsize = K.font(7), halign = "right" })
            for _, r in ipairs(rows) do
                local on = r.tok and ui.offSel == r.tok
                local rr = ot:addRow(true, { bgColor = on and C.track or C.clear })
                if r.tok then
                    -- an opaque button: a clear one draws as the engine's own blue (live 178)
                    rr[1]:createButton({ active = true, bgColor = on and SEL or C.panel, highlightColor = C.track })
                        :setText(asc("  " .. r.office), { halign = "left", color = C.value, fontsize = K.font(7) })
                    rr[1].handlers.onClick = act(function() ui.offSel = r.tok end)
                else
                    rr[1]:createText(asc("  " .. r.office), { color = r.vacant and C.label or C.value, fontsize = K.font(7), wordwrap = true })
                end
                -- live 331: the holder's name (cyan when dual-hatted) read as a link and did nothing - it picks the holder, like the office
                if r.tok then
                    rr[2]:createButton({ active = true, bgColor = on and SEL or C.panel, highlightColor = C.track })
                        :setText(asc(r.who .. (r.dual and "  DUAL-HATTED" or "")), { halign = "left", color = r.dual and C.cyan or C.value, fontsize = K.font(7) })
                    rr[2].handlers.onClick = act(function() ui.offSel = r.tok end)
                else
                    rr[2]:createText(asc(r.who .. (r.dual and "  DUAL-HATTED" or "")), { color = r.vacant and C.label or (r.dual and C.cyan or C.value), fontsize = K.font(7), wordwrap = true })
                end
                rr[3]:createText(asc(r.seat or "-"), { color = C.label, fontsize = K.font(7), wordwrap = true })
                rr[4]:createText(asc(r.doing or ""), { color = C.label, fontsize = K.font(7), wordwrap = true })
            end
        end
    end
    if hub.keepScroll then hub.keepScroll("offices|" .. tostring(ui.offFilter), ot) end

    -- ================================================================ RIGHT: EVERY POST HELD / VACANT
    local pt = tbl(3, { x = rx, y = y, width = rw, maxVisibleHeight = h })
    pt:setColWidthPercent(1, 34); pt:setColWidthPercent(2, 33)
    local ph = pt:addRow(true, { bgColor = C.head })
    ph[1]:setColSpan(3):createText("  EVERY POST HELD", { color = C.value, fontsize = K.font(10) })
    local hats = A.OfficesHats(ctx, groups, ui.offSel)
    if not hats then
        local r = pt:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(3):createText("  Pick an office held by an officer to see every post they hold.", { color = C.label, fontsize = K.font(7), wordwrap = true })
    else
        local r = pt:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(3):createText(asc("  " .. hats.who), { color = C.value, fontsize = K.font(9) })
        for _, hat in ipairs(hats.hats) do
            local a = pt:addRow(true, { bgColor = C.panel })
            a[1]:createText(asc("  " .. hat.kind), { color = (hat.kind == "THE CHAIN") and C.green or C.cyan, fontsize = K.font(7) })
            a[2]:setColSpan(2):createText(asc(hat.what), { color = C.value, fontsize = K.font(7), wordwrap = true })
            local b = pt:addRow(true, { bgColor = C.clear })
            b[1]:createText("", {})
            b[2]:setColSpan(2):createText(asc(hat.answers), { color = C.label, fontsize = K.font(7), wordwrap = true })
        end
        if hats.note then
            local n = pt:addRow(true, { bgColor = C.clear })
            n[1]:setColSpan(3):createText(asc("  " .. hats.note), { color = C.label, fontsize = K.font(7), wordwrap = true })
        end
        local o = byTok[ui.offSel]
        local bid = type(st) == "table" and st.by and st.by[ui.offSel] or nil
        local br = pt:addRow(true, { bgColor = C.clear })
        br[1]:createButton({ active = true, bgColor = C.panel, highlightColor = C.track }):setText("OPEN THE FILE", { halign = "center", color = C.cyan, fontsize = K.font(7) })
        br[1].handlers.onClick = act(function() ui.selOfficer, ui.bview = ui.offSel, "roster" end)
        br[2]:createButton({ active = bid ~= nil, bgColor = C.panel, highlightColor = C.track }):setText("SHOW ON THE CHART", { halign = "center", color = C.cyan, fontsize = K.font(7) })
        br[2].handlers.onClick = act(function()
            local b = ctx.layout.byId[bid]
            ui.bview, ui.lens, ui.focus, ui.sel = "board", "chain", (b and b.parent) or bid, bid
        end)
        br[3]:createButton({ active = (o ~= nil) and A.CorpsHail ~= nil, bgColor = C.panel, highlightColor = C.track }):setText("HAIL", { halign = "center", color = C.cyan, fontsize = K.font(7) })
        br[3].handlers.onClick = act(function() A.CorpsHail(o.seed, o.name) end)
    end
    local vh = pt:addRow(true, { bgColor = C.head })
    vh[1]:setColSpan(3):createText("  VACANT", { color = C.value, fontsize = K.font(10) })
    if #vacant == 0 then
        local r = pt:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(3):createText("  Every office is held.", { color = C.label, fontsize = K.font(7) })
    end
    for _, v in ipairs(vacant) do
        local r = pt:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(v.go and 2 or 3):createText(asc("  " .. v.office), { color = C.value, fontsize = K.font(7), wordwrap = true })
        if v.go == "roster" then
            r[3]:createButton({ active = true, bgColor = C.panel, highlightColor = C.track }):setText("THE ROSTER", { halign = "center", color = C.cyan, fontsize = K.font(7) })
            r[3].handlers.onClick = act(function() ui.bview = "roster" end)
        end
        local w = pt:addRow(true, { bgColor = C.clear })
        w[1]:setColSpan(3):createText(asc("    " .. v.why), { color = C.label, fontsize = K.font(7), wordwrap = true })
    end
    if hub.keepScroll then hub.keepScroll("offices_right", pt) end
end

log("aic_offices_boardui.lua loaded")
