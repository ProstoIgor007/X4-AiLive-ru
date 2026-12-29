-- aic_corps_ui.lua - #673 phase 2: OFFICER CORPS > CHAIN OF COMMAND, a tab of the AiLive hub (Ken's concept image; GH #43).
--
-- Three panels, as the concept draws them: COMMAND ESTABLISHMENT (tier, billet counts, the real scope behind them,
-- recent postings), the CHAIN OF COMMAND tree (a focus billet and two levels below it, breadcrumb to climb, "show
-- subtree" to drill), and BILLET DETAILS (who holds it, who it answers to, and only the officers ELIGIBLE for it).
-- Assigning is click + explicit CONFIRM (spec: no drag/drop, no silent promotion). Every value comes from aic_corps.lua
-- (the canonical store) or MD's census - the chart, the officers' prompts and the gates read the same record.
-- Widgets: only what aic_hub.lua already proves in game (addTable/addRow/createText/createButton). ASCII only.

AI_Influence = AI_Influence or {}

local function log(m) if DebugError then DebugError("[AICHAT][CORPSUI] " .. tostring(m)) end end

local ui = AI_Influence._corpsUI or { focus = nil, sel = nil, pend = nil, asked = -1000, msg = nil }
AI_Influence._corpsUI = ui

local REV = { "admiral", "rear_admiral", "commodore", "captain", "commander", "lieutenant_commander", "lieutenant" }

local function now()
    local ok, t = pcall(function() return GetCurTime and GetCurTime() end)
    return (ok and tonumber(t)) or 0
end

-- Shared existing personnel-card cache. Single flight, guarded callbacks and real-time expiry also work while paused.
local function cardClock()
    local ok, t = pcall(function() return GetCurRealTime and GetCurRealTime() end)
    return (ok and tonumber(t)) or now()
end
function AI_Influence.CorpsCardSignature(c)
    if type(c) ~= "table" then return tostring(c) end
    local d = type(c.dnd) == "table" and c.dnd or {}
    local v = AI_Influence.ClearanceRecordView and AI_Influence.ClearanceRecordView(c)
    return table.concat({ tostring(d.nerve), tostring(d.duty), tostring(d.suspicion), tostring(d.greed),
        tostring(type(c.boardLine) == "table" and c.boardLine.t or ""),
        v and v.level or "", v and v.status or "", v and v.pending or "" }, "|")
end
function AI_Influence.CorpsReadCard(tok, age, refresh, refreshSame)
    if not tok then return nil, false end
    local A, at, started = AI_Influence, cardClock(), false
    ui.cards, ui.cardT, ui.cardAt = ui.cards or {}, ui.cardT or {}, ui.cardAt or {}
    local p = ui.cardRead
    if p and (ui.cardLoading ~= p.tok or at - p.at > 30) then
        if ui.cardLoading == p.tok then ui.cardLoading = nil end
        ui.cardRead = nil
    end
    if (ui.cards[tok] == nil or at - (ui.cardAt[tok] or -1000) > (tonumber(age) or 30)) and not ui.cardLoading and A.LoadCard then
        local req, was = { tok = tok, at = at }, ui.cards[tok]
        local sig = A.CorpsCardSignature(was)
        ui.cardRead, ui.cardLoading, started = req, tok, true
        local function done(cd)
            if ui.cardRead ~= req or ui.cardLoading ~= tok then return end
            ui.cardRead, ui.cardLoading = nil, nil
            if cardClock() - req.at > 30 then
                if refresh then pcall(refresh) end   -- discard a late response and let the shown view retry
                return
            end
            ui.cards[tok], ui.cardT[tok], ui.cardAt[tok] = type(cd) == "table" and cd or false, now(), cardClock()
            if refresh and (refreshSame or was == nil or sig ~= A.CorpsCardSignature(ui.cards[tok])) then pcall(refresh) end
        end
        local ok = pcall(A.LoadCard, tok, done)
        if not ok then done(false) end
    end
    return ui.cards[tok], started
end

-- pure: the highest authorised billet of this tier (the root of the chart), or nil at E0
function AI_Influence.CorpsRoot(st)
    local A, L = AI_Influence, AI_Influence.CorpsLayout()
    for _, k in ipairs(REV) do
        local b = L.byRank[k][1]
        if b and A.CorpsAuthorised(b.id, st and st.tier) then return b.id end
    end
    return nil
end
-- pure: the breadcrumb from the root down to a billet
function AI_Influence.CorpsCrumbs(st, id)
    local L, root = AI_Influence.CorpsLayout(), AI_Influence.CorpsRoot(st)
    local path, cur = {}, id
    while cur do
        table.insert(path, 1, cur)
        if cur == root then break end
        cur = L.byId[cur] and L.byId[cur].parent
    end
    return path
end
-- pure: which billets a chart level shows - authorised or occupied ones, plus at most one LOCKED box per parent so the
-- player sees what growth would open (spec: "clearly locked future billets")
function AI_Influence.CorpsVisibleChildren(st, id)
    local A, L = AI_Influence, AI_Influence.CorpsLayout()
    local out, lockedShown = {}, false
    for _, cid in ipairs((L.byId[id] and L.byId[id].children) or {}) do
        local s = A.CorpsState(st, cid)
        if s ~= "locked" then out[#out + 1] = cid
        elseif not lockedShown then out[#out + 1] = cid; lockedShown = true end
    end
    return out
end

local STATE_TXT = { filled = "FILLED", acting = "ACTING", vacant = "VACANT", locked = "LOCKED", over = "OVER EST." }

-- X4 DRAWS AT MOST 21 TABLES IN ONE FRAME (live, first render: "Widget system error. Already displaying 21 tables. Cannot
-- display more" - the details panel and the third chart level were silently skipped). So: ONE table per panel, ONE per
-- chart level (each billet box is a column), section headers are coloured ROWS - about eight tables in all.
AI_Influence.CORPS_UI_MAX_TABLES = 10
local function draw(frame, x, y, w, h)
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local TOK, Helper = K.TOK, rawget(_G, "Helper")
    local A = AI_Influence
    local SCOL = { filled = TOK.good, acting = TOK.npc, vacant = TOK.accent, locked = TOK.dim, over = TOK.bad }
    local tables = 0
    local function tbl(cols, props)
        tables = tables + 1
        props.tabOrder = K.nextTab()
        props.highlightMode = props.highlightMode or "off"
        props.backgroundID, props.backgroundColor = "solid", props.backgroundColor or TOK.panel   -- readable over a bright scene
        return frame:addTable(cols, props)
    end
    local function head(t, text, span)
        local r = t:addRow(false, { bgColor = TOK.header })
        r[1]:setColSpan(span or 1):createText("  " .. string.upper(K.ascii(text)), { color = TOK.heading, fontsize = K.font(11) })
    end
    local function kv(t, label, value, vcolor)
        local r = t:addRow(false, {})
        r[1]:createText(K.ascii(label), { color = TOK.label })
        r[2]:createText(K.ascii(value), { color = vcolor or TOK.value, halign = "right" })
    end
    local function line(t, text, color, span)
        local r = t:addRow(false, {})
        r[1]:setColSpan(span or 2):createText(K.ascii(text), { color = color or TOK.label, wordwrap = true })
    end

    -- fresh scope and roster from MD, at most every 10 s while the tab is open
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
    local L = A.CorpsLayout()
    local gap = Helper.scaleX(16)
    local lw, rw = math.floor(w * 0.22), math.floor(w * 0.30)
    local cw = w - lw - rw - gap * 2
    local cx, rx = x + lw + gap, x + lw + gap + cw + gap

    -- ---------------------------------------------------------------- COMMAND ESTABLISHMENT (one table)
    local c = A.CorpsCounts(st)
    local sc = st.scope or {}
    local lt = tbl(2, { x = x, y = y, width = lw, maxVisibleHeight = h })
    lt:setColWidthPercent(1, 62)
    head(lt, "Command establishment", 2)
    kv(lt, "Establishment", (A.CORPS_TIER_NAME[tonumber(st.tier) or 0] or "E0") .. (A.DEBUG_FULL_CHAIN == true and " (TEST)" or ""))
    kv(lt, "Authorised billets", tostring(c.authorised))
    kv(lt, "Occupied", tostring(c.occupied))
    kv(lt, "Vacancies", tostring(c.vacant))
    if c.over > 0 then kv(lt, "Over establishment", tostring(c.over), TOK.bad) end
    head(lt, "Command scope", 2)
    kv(lt, "Warships S / M", tostring(sc.s or 0) .. " / " .. tostring(sc.m or 0))
    kv(lt, "Warships L / XL", tostring(sc.l or 0) .. " / " .. tostring(sc.xl or 0))
    kv(lt, "Sectors held", tostring(sc.sector or 0))
    kv(lt, "Shipyards and wharfs", tostring(sc.yard or 0))
    kv(lt, "Command weight", tostring(math.floor(tonumber(st.score) or 0)))
    local nt = (tonumber(st.tier) or 0) + 1
    if A.CORPS_SCOPE.need[nt] then kv(lt, "Next: " .. (A.CORPS_TIER_NAME[nt] or ""), "at " .. A.CORPS_SCOPE.need[nt], TOK.dim) end
    if c.over > 0 then
        line(lt, "Over establishment: those officers keep their rank, but nobody new is appointed to those billets until the command grows again.", TOK.bad)
    end
    head(lt, "Recent postings", 2)
    if #(st.log or {}) == 0 then line(lt, "No postings on record.", TOK.dim)
    else
        for i = 1, math.min(6, #st.log) do
            local e = st.log[i]
            line(lt, (e.who and (tostring(e.who) .. ": ") or "") .. tostring(e.what), TOK.label)
        end
    end

    -- ---------------------------------------------------------------- the view switch (#675 H4: the concept's OFFICER ROSTER)
    local ht = tbl(2, { x = cx, y = y, width = cw })
    ht:setColWidthPercent(1, 50)
    local hr = ht:addRow(true, {})
    for i, v in ipairs({ { "chart", "CHAIN OF COMMAND" }, { "roster", "OFFICER ROSTER" } }) do
        hr[i]:createButton({ active = true, bgColor = ((ui.view or "chart") == v[1]) and TOK.sel or TOK.btn }):setText(v[2], { halign = "center", color = TOK.value })
        hr[i].handlers.onClick = function() ui.view, ui.msg, ui.pend = v[1], nil, nil; hub.refresh() end
    end
    if ui.view == "roster" then
        return AI_Influence.CorpsRosterDraw(frame, tbl, head, kv, line, cx, y + K.rowH(1) + Helper.scaleY(10), cw, h - K.rowH(1), rx, rw, y, K, TOK, hub)
    end
    -- ---------------------------------------------------------------- CHAIN OF COMMAND (breadcrumb + one table per level)
    local root = A.CorpsRoot(st)
    local ty = y + K.rowH(1) + Helper.scaleY(10)
    if not root then
        line(ht, "No formal command billets yet. Your captains command their own ships; the Officer Corps opens at "
            .. A.CORPS_TIER_NAME[1] .. " when your command reaches a weight of " .. A.CORPS_SCOPE.need[1] .. ".", TOK.label, 2)
    else
        if not ui.focus or not L.byId[ui.focus] or A.CorpsState(st, ui.focus) == "locked" then ui.focus = root end
        ui.sel = (ui.sel and L.byId[ui.sel]) and ui.sel or ui.focus
        local crumbs = A.CorpsCrumbs(st, ui.focus)
        local bt = tbl(#crumbs, { x = cx, y = ty, width = cw })
        local br = bt:addRow(true, {})
        for i, bid in ipairs(crumbs) do
            br[i]:createButton({ active = bid ~= ui.focus, bgColor = (bid == ui.focus) and TOK.sel or TOK.btn })
                :setText(K.ascii(L.byId[bid].scope), { halign = "center", color = TOK.value })
            br[i].handlers.onClick = function() ui.focus, ui.sel, ui.pend, ui.msg = bid, bid, nil, nil; hub.refresh() end
        end
        ty = ty + K.rowH(1) + Helper.scaleY(14)
        local levels = { { ui.focus }, A.CorpsVisibleChildren(st, ui.focus), {} }
        for _, cid in ipairs(levels[2]) do
            if A.CorpsState(st, cid) ~= "locked" then
                for _, g in ipairs(A.CorpsVisibleChildren(st, cid)) do if #levels[3] < 8 then levels[3][#levels[3] + 1] = g end end
            end
        end
        -- COMPACT BOXES (Ken: "these trees are gonna get huge ... at like 100 hours when you got like 70 officers"): three
        -- short lines a box - rank and state, the officer, the command and its reports - and a box is a quarter of the chart
        -- wide at most, an eighth when a level is full. The tree scales by drilling (Show subtree), not by shrinking text.
        for lv, ids in ipairs(levels) do
            local n = #ids
            if n > 0 then
                local bw = math.floor(cw / math.max(4, n))
                local tw = bw * n
                local t = tbl(n, { x = cx + math.floor((cw - tw) / 2), y = ty, width = tw })
                for i = 1, n - 1 do t:setColWidthPercent(i, math.floor(100 / n)) end
                local hasSub = false
                for _, bid in ipairs(ids) do
                    local b, s = L.byId[bid], A.CorpsState(st, bid)
                    if lv > 1 and s ~= "locked" and #(b.children or {}) > 0 then hasSub = true end
                end
                local r1, r2, r3 = t:addRow(true, {}), t:addRow(false, {}), t:addRow(false, {})
                local r4 = hasSub and t:addRow(true, {}) or nil
                local fs = K.font(8)
                for i, bid in ipairs(ids) do
                    local b, s, occ = L.byId[bid], A.CorpsState(st, bid), st.seat[bid]
                    local abbr = ({ admiral = "ADM", rear_admiral = "RADM", commodore = "CDRE", captain = "CAPT", commander = "CDR",
                                    lieutenant_commander = "LCDR", lieutenant = "LT" })[b.rank]
                    r1[i]:createButton({ active = true, bgColor = (ui.sel == bid) and TOK.sel or TOK.btn })
                        :setText(abbr .. "  " .. STATE_TXT[s], { halign = "left", color = SCOL[s], fontsize = fs })
                    r1[i].handlers.onClick = function() ui.sel, ui.pend, ui.msg = bid, nil, nil; hub.refresh() end
                    r2[i]:createText(occ and K.clip(K.ascii(occ.n or "?"), 22) or (s == "locked" and "locked" or "vacant"),
                                     { color = occ and TOK.value or SCOL[s], fontsize = K.font(9) })
                    local nrep = #A.CorpsReportsTo(st, bid)
                    r3[i]:createText(K.clip(K.ascii(b.scope), 18) .. ((nrep > 0) and ("  " .. nrep .. "r") or ""), { color = TOK.dim, fontsize = fs })
                    if r4 then
                        if lv > 1 and s ~= "locked" and #(b.children or {}) > 0 then
                            r4[i]:createButton({ active = true }):setText("open", { halign = "center", fontsize = fs })
                            r4[i].handlers.onClick = function() ui.focus, ui.sel, ui.pend, ui.msg = bid, bid, nil, nil; hub.refresh() end
                        else
                            r4[i]:createText("")
                        end
                    end
                end
                -- live #673c: the small-font rows still measure a full row each, plus the button row's padding
                ty = ty + K.rowH(hasSub and 4 or 3) + Helper.scaleY(hasSub and 34 or 26)
            end
        end
    end

    -- ---------------------------------------------------------------- BILLET DETAILS (details, actions, candidates)
    local dt = tbl(2, { x = rx, y = y, width = rw })
    dt:setColWidthPercent(1, 42)
    head(dt, "Billet details", 2)
    local id = ui.sel
    if not id or not L.byId[id] then line(dt, "Select a billet on the chart.", TOK.dim) return end
    local b, s, occ = L.byId[id], A.CorpsState(st, id), st.seat[id]
    kv(dt, "Billet", A.CorpsTitle(b.rank) .. " - " .. b.scope)
    kv(dt, "Command", b.role)
    kv(dt, "Required rank", A.CorpsTitle(b.rank))
    kv(dt, "Status", STATE_TXT[s], SCOL[s])
    kv(dt, "Current officer", occ and (tostring(occ.n) .. (occ.a and " (acting)" or "")) or "none")
    -- #825 Ken: "I can't determine if she is alive or not but the position is filled" - where the engine found him
    local _wt = occ and A.WhereText and A.WhereText(occ.wb)
    if _wt then kv(dt, "Whereabouts", _wt, (occ.wb.st == "missing") and TOK.bad or TOK.npc) end
    local sup = A.CorpsSuperiorOf(st, id)
    kv(dt, "Reports to", sup and tostring(sup.n) or "the player")
    kv(dt, "Direct reports", tostring(#A.CorpsReportsTo(st, id)))
    if ui.msg then line(dt, ui.msg, ui.msgBad and TOK.bad or TOK.good) end
    if s == "locked" then line(dt, "This billet opens with a larger establishment - grow the command it would lead.", TOK.dim) end
    if s == "over" then line(dt, "Over establishment: the officer keeps the post and the rank, but no new appointment is authorised here.", TOK.bad) end
    local dy = y + K.rowH(9 + (ui.msg and 1 or 0) + ((s == "locked" or s == "over") and 2 or 0) + (_wt and 1 or 0)) + Helper.scaleY(16)
    if occ then
        local at = tbl(2, { x = rx, y = dy, width = rw })
        at:setColWidthPercent(1, 50)
        local r = at:addRow(true, {})
        if ui.pend and ui.pend.kind == "relieve" and ui.pend.id == id then
            r[1]:createButton({ active = true, bgColor = TOK.bad }):setText("CONFIRM RELIEF", { halign = "center" })
            r[1].handlers.onClick = function()
                -- #886/#887 S1 (Personnel Core v2 4.9): the one relief entry - succession, announcement, his record
                if A.PersonnelRelieve then
                    local okR, whyR = A.PersonnelRelieve(id, { why = "", by = "order of the Commander-in-Chief", kind = "relief" })
                    ui.pend, ui.msg, ui.msgBad = nil, okR and (tostring(occ.n) .. " relieved of " .. b.scope .. ".") or ("Not done: " .. tostring(whyR)), not okR
                else
                    A.CorpsUnpost(id, "relieved by the player")
                    ui.pend, ui.msg, ui.msgBad = nil, tostring(occ.n) .. " relieved of " .. b.scope .. ".", false
                end
                hub.refresh()
            end
            r[2]:createButton({ active = true }):setText("CANCEL", { halign = "center" })
            r[2].handlers.onClick = function() ui.pend = nil; hub.refresh() end
        else
            r[1]:createButton({ active = true }):setText("Relieve officer", { halign = "center" })
            r[1].handlers.onClick = function() ui.pend, ui.msg = { kind = "relieve", id = id }, nil; hub.refresh() end
            -- #680 the concept's "View Officer": his profile (service record, doctrine) in the roster view
            r[2]:createButton({ active = true }):setText("View officer", { halign = "center" })
            r[2].handlers.onClick = function() ui.view, ui.selOfficer, ui.pend = "roster", occ.t, nil; hub.refresh() end
        end
        -- #703 an ACTING command falls through to the shared table slot below for its appointment review
        if not (occ.a and A.AppointList) then return end
        dy = dy + K.rowH(1) + Helper.scaleY(10)
    end
    if not occ and (s == "locked" or s == "over") then return end
    local ct = tbl(2, { x = rx, y = dy, width = rw, maxVisibleHeight = math.max(K.rowH(4), (y + h) - dy - Helper.scaleY(8)) })
    ct:setColWidthPercent(1, 70)
    if occ then   -- #703 the appointment review: confirm him, appoint another from the list, or leave it
        head(ct, "Appointment review", 2)
        local rv = st.review and st.review[id]
        if rv and rv.pick then
            line(ct, K.ascii(tostring(rv.by)) .. (rv.pick == "wait" and " advises waiting: " or (" recommends " .. K.ascii(rv.pick) .. ": ")) .. K.ascii(tostring(rv.reason)), TOK.label)
        elseif rv and rv.none then
            line(ct, "No officer above this command - the decision is yours alone.", TOK.dim)
        else
            line(ct, "Awaiting the review of the officer above this command.", TOK.dim)
        end
        local officers = A._corpsOfficers
        if not officers then line(ct, "Reading your captains...", TOK.dim) return end
        if A._rankRegistry == nil and A.RankRegistryEnsure then   -- #703b the granted ranks, or every rank reads wrong
            if not ui.regWait then A.RankRegistryEnsure(function() hub.refresh() end) end
            ui.regWait = true
            line(ct, "Reading the rank register...", TOK.dim)
            return
        end
        for _, c in ipairs(A.AppointList(st, id, officers, A._rankRegistry)) do
            local o = c.o
            local r = ct:addRow(true, {})
            r[1]:createButton({ active = true }):setText(K.clip(K.ascii(o.name), 26) .. (c.incumbent and "  (acting)" or ""),
                { halign = "left", color = c.incumbent and TOK.npc or TOK.value, fontsize = K.font(9) })
            r[1].handlers.onClick = function() ui.view, ui.selOfficer, ui.pend = "roster", o.token, nil; hub.refresh() end
            if ui.pend and ui.pend.kind == "appoint" and ui.pend.id == id and ui.pend.token == o.token then
                r[2]:createButton({ active = true, bgColor = TOK.good }):setText("CONFIRM", { halign = "center" })
                r[2].handlers.onClick = function()
                    local ok, why
                    if c.incumbent then ok, why = A.AppointConfirmLive(id, c.rank) else ok, why = A.AppointReplaceLive(id, o, c.rank, c.acting) end
                    ui.pend = nil
                    ui.msg, ui.msgBad = ok and (tostring(o.name) .. (c.incumbent and " confirmed in " or " appointed to ") .. b.scope .. ".")
                        or ("Not done: " .. tostring(why)), not ok
                    hub.refresh()
                end
            else
                r[2]:createButton({ active = true }):setText(c.incumbent and "Confirm" or "Appoint", { halign = "center" })
                r[2].handlers.onClick = function() ui.pend, ui.msg = { kind = "appoint", id = id, token = o.token }, nil; hub.refresh() end
            end
            local r2 = ct:addRow(false, {})
            r2[1]:setColSpan(2):createText("   " .. K.ascii(A.AppointEvidence(o, c.rank)), { color = TOK.dim, fontsize = K.font(8) })
        end
        return
    end
    head(ct, "Eligible officers", 2)
    local officers = A._corpsOfficers
    if not officers then line(ct, "Reading your captains...", TOK.dim) return end
    local cands, civHid = (A.CorpsCandidatesShown or A.CorpsCandidates)(st, id, officers, A._rankRegistry)   -- CLAUDE CORPS-RP-1
    if (tonumber(civHid) or 0) > 0 then   -- CLAUDE CORPS-RP-1 (review 834): hidden civilians are counted here too, never silently gone
        line(ct, civHid .. ((civHid == 1) and " civilian pilot is" or " civilian pilots are") .. " not listed (SETTINGS > MILITARY > PROMOTIONS).", TOK.dim)
    end
    if #cands == 0 then
        line(ct, "No officer of the right rank is available for this billet. A " .. A.CorpsTitle(b.rank)
            .. " must be promoted first - promotion is a separate decision.", TOK.label)
        return
    end
    for _, cnd in ipairs(cands) do
        local o = cnd.o
        local r = ct:addRow(true, {})
        -- #680 the name opens his profile; his ship and current post go on the line beneath
        r[1]:createButton({ active = true }):setText(K.clip(K.ascii(o.name), 26) .. "  -  " .. cnd.title .. ((cnd.how == "by command") and " *" or ""),
            { halign = "left", color = cnd.acting and TOK.npc or TOK.value, fontsize = K.font(9) })
        r[1].handlers.onClick = function() ui.view, ui.selOfficer, ui.pend = "roster", o.token, nil; hub.refresh() end
        local pend = ui.pend and ui.pend.kind == "assign" and ui.pend.id == id and ui.pend.token == o.token
        if pend then
            r[2]:createButton({ active = true, bgColor = TOK.good }):setText("CONFIRM", { halign = "center" })
            r[2].handlers.onClick = function()
                local ok, why = A.CorpsPost(id, o, cnd.rank, cnd.acting)
                ui.pend = nil
                ui.msg, ui.msgBad = ok and (tostring(o.name) .. (cnd.acting and " posted as ACTING " or " posted to ") .. b.scope .. ".")
                    or ("Not posted: " .. tostring(why)), not ok
                hub.refresh()
            end
        else
            r[2]:createButton({ active = true }):setText(cnd.acting and "Acting" or "Assign", { halign = "center" })
            r[2].handlers.onClick = function() ui.pend, ui.msg = { kind = "assign", id = id, token = o.token }, nil; hub.refresh() end
        end
        local r2 = ct:addRow(false, {})
        r2[1]:setColSpan(2):createText("   " .. K.clip(K.ascii(o.ship), 24) .. " (" .. tostring(o.cls) .. ", " .. tostring(o.subs) .. " under)"
            .. (cnd.current and ("  now " .. K.ascii(L.byId[cnd.current].scope)) or ""), { color = TOK.dim, fontsize = K.font(8) })
    end
    AI_Influence._corpsUITables = tables
end

-- ---------------------------------------------------------------- #675 H4 OFFICER ROSTER and the SERVICE RECORD
local NEXT = { lieutenant = "lieutenant_commander", lieutenant_commander = "commander", commander = "captain",
               captain = "commodore", commodore = "rear_admiral", rear_admiral = "admiral" }
-- #846 a ribbon on a dossier row: the 256x64 texture at 4:1 (the honours guide draws it 84x21), centred in a 25-high
-- button, the name after it. Button icon y is measured down from the top (vanilla menu_diplomacy: y = (h - ih) / 2).
local RIB = { bh = 25, w = 84, h = 21, x = 4, y = 2, tx = 96 }
-- pure: the ribbon rack, in precedence order, with devices (repeat = stars, V, grades, numerals, bars) -> { {text, kind} }
function AI_Influence.HonoursRack(rec)
    local out = {}
    for _, h in ipairs(AI_Influence.HONOURS or {}) do
        local a = rec and rec.awards and rec.awards[h.code]
        if a then
            local n, dev = a.n or 1, ""
            if h.code == "sortie" then dev = "  numeral " .. n
            elseif h.code == "fleet_service" then dev = (n > 1) and ("  " .. (n - 1) .. " bar" .. (n > 2 and "s" or "")) or ""
            elseif h.code == "campaign" then dev = ((a.stars or 0) > 0) and ("  " .. a.stars .. " battle star" .. (a.stars > 1 and "s" or "")) or ""
            elseif n > 1 and h.kind == "personal" then
                local silver, gold = math.floor((n - 1) / 5), (n - 1) % 5
                dev = "  " .. ((silver > 0) and (silver .. " silver " .. (silver > 1 and "stars" or "star") .. ((gold > 0) and ", " or "")) or "")
                    .. ((gold > 0) and (gold .. " gold " .. (gold > 1 and "stars" or "star")) or "")
            end
            if a.v then dev = dev .. "  with V" end
            if h.grades and a.grade then dev = "  (" .. tostring(h.grades[a.grade] or "") .. ")" .. dev end
            out[#out + 1] = { text = h.name .. dev, kind = h.kind, code = h.code, cite = a.cites and a.cites[1] }
        end
    end
    return out
end

function AI_Influence.CorpsRosterDraw(frame, tbl, head, kv, line, cx, y, cw, h, rx, rw, y0, K, TOK, hub)
    -- #687b X4 SCROLLS A TABLE ONLY THROUGH ITS SELECTABLE ROWS. The service record grew into the dossier (33 rows of text,
    -- addRow(false)); with nothing selectable its minimum height became its whole content and the engine dropped it:
    -- "Vertical space left (1173) doesn't suffice to display the requested table (calculated required min height: 1366).
    -- Table will not be displayed." Its rows are selectable (highlight off), so it scrolls inside the panel.
    local function dhead(t, text, span)
        local r = t:addRow(true, { bgColor = TOK.header })
        r[1]:setColSpan(span or 1):createText("  " .. string.upper(K.ascii(text)), { color = TOK.heading, fontsize = K.font(11) })
    end
    local function dkv(t, label, value, vcolor)
        local r = t:addRow(true, {})
        r[1]:createText(K.ascii(label), { color = TOK.label })
        r[2]:createText(K.ascii(value), { color = vcolor or TOK.value, halign = "right" })
    end
    local function dline(t, text, color, span)
        local r = t:addRow(true, {})
        r[1]:setColSpan(span or 2):createText(K.ascii(text), { color = color or TOK.label, wordwrap = true })
    end
    local A = AI_Influence
    local st, L = A._corps, A.CorpsLayout()
    local officers = A._corpsOfficers
    -- #886/#887 S1 an officer the Admiral's order took off his helm is no longer on the census: listed NOT IN COMMAND (aic_personnel)
    if officers and A.PersonnelRosterExtra then officers = A.PersonnelRosterExtra(officers) end
    -- #686 the registry holds the ranks the player GRANTED; after a UI reload nothing else asks for it until a chat does,
    -- so the roster showed every officer at the rank his command implies ("Lieutenant *" for a Commodore)
    if A._rankRegistry == nil and A.RankRegistryEnsure then
        if not ui.regWait then A.RankRegistryEnsure(function() hub.refresh() end) end   -- #687d redraw when the ranks arrive
        ui.regWait = true
    elseif ui.regWait and A._rankRegistry ~= nil then
        ui.regWait = nil
    end
    -- ---- the roster (one table)
    local showClear = A.ClearanceRecordsOn and A.ClearanceRecordsOn()
    local rosterCols, rosterRead = showClear and 5 or 4, false
    local lt = tbl(rosterCols, { x = cx, y = y, width = cw, maxVisibleHeight = math.max(K.rowH(4), h - Helper.scaleY(10)) })
    lt:setColWidthPercent(1, showClear and 27 or 34)
    lt:setColWidthPercent(2, showClear and 22 or 26)
    lt:setColWidthPercent(3, showClear and 22 or 28)
    if showClear then lt:setColWidthPercent(4, 13) end
    if not officers then
        line(lt, "Reading your officers...", TOK.dim, rosterCols)
    else
        local rows = {}
        -- CLAUDE NCM-1 UI (Ken 2026-11-07 DEC-141): the pilots of small craft serve in the non-commissioned ranks - listed
        -- under the rank their record earned (Codex's A.NcmProjection, in the names SETTINGS chose), never as officers.
        -- PERSONNEL OFF (m_ncmCrew) makes CorpsNcmMember false, and every pilot is listed as an officer again.
        local nrows, ncmBy = {}, {}
        local civN = 0
        if A.NcmProjection and A.CorpsNcmMember then
            local okP, proj = pcall(A.NcmProjection)
            if okP and type(proj) == "table" then for _, p in ipairs(proj) do ncmBy[p.token] = p end end
        end
        for _, o in ipairs(officers) do
          if A.CorpsNcmMember and A.CorpsNcmMember(st, o) then
            local p = ncmBy[o.token] or {}
            local rec = type(A._honours) == "table" and A._honours[o.token] or nil
            local nd = 0
            for code, _ in pairs(rec and rec.awards or {}) do if A.HONOURS_BY[code] and A.HONOURS_BY[code].kind == "personal" then nd = nd + 1 end end
            nrows[#nrows + 1] = { o = o, g = tonumber(p.grade) or 0, ncmTitle = p.rankTitle or "Rank pending",
                ncmRec = p.gradeSource == "recorded", nd = nd }
          elseif A.CorpsServeAs and A.CorpsServeAs(o, st, A._rankRegistry) == "civilian" then
            civN = civN + 1   -- CLAUDE (Gemini offline) CIVIL-CREW-2 (Ken 2026-11-26; live 879: a civilian's nil rank broke the roster): not navy - not listed
          else
            local rk, how, act = A.CorpsRankOf(o, A._rankRegistry)
            local bid = st and st.by and st.by[o.token]
            local rec = type(A._honours) == "table" and A._honours[o.token] or nil
            local nd = 0
            for code, _ in pairs(rec and rec.awards or {}) do if A.HONOURS_BY[code] and A.HONOURS_BY[code].kind == "personal" then nd = nd + 1 end end
            rows[#rows + 1] = { o = o, rk = rk, how = how, act = act, bid = bid, nd = nd, n = (bid and 100 or 0) + (how == "granted" and 50 or 0) + (#(A.CORPS_RANKS) - 0) }
          end
        end
        local RI = {}
        for i, k in ipairs(A.CORPS_RANKS) do RI[k] = i end
        table.sort(rows, function(a, b)
            local ka = (a.bid and 2 or 0) + ((a.how == "granted") and 1 or 0)
            local kb = (b.bid and 2 or 0) + ((b.how == "granted") and 1 or 0)
            if ka ~= kb then return ka > kb end
            if RI[a.rk] ~= RI[b.rk] then return RI[a.rk] > RI[b.rk] end
            return tostring(a.o.name) < tostring(b.o.name)
        end)
        if civN > 0 then line(lt, civN .. " civilian pilot" .. (civN == 1 and "" or "s") .. " (miners, traders, builders) fly for you outside the navy - not listed here.", TOK.dim, rosterCols) end
        local hrw = lt:addRow(false, { bgColor = TOK.header })
        local headers = { "OFFICER", "RANK", "POST", "HONOURS" }
        if showClear then headers[5] = "CLEARANCE" end
        for i, t in ipairs(headers) do hrw[i]:createText(t, { color = TOK.heading, fontsize = K.font(9) }) end
        -- #687 grouped by rank, senior first, each rank a drop-down (Ken: "drop-down tabs to categorize them by the rank");
        -- a group is open by default when it is small or senior, and always when it holds the selected officer
        local groups, order = {}, {}
        for _, r in ipairs(rows) do
            if not groups[r.rk] then groups[r.rk] = {}; order[#order + 1] = r.rk end
            table.insert(groups[r.rk], r)
        end
        table.sort(order, function(a, b) return (RI[a] or 0) > (RI[b] or 0) end)
        ui.rankOpen = ui.rankOpen or {}
        local function drawRow(r)
            local row = lt:addRow(true, {})
            row[1]:createButton({ active = true, bgColor = (ui.selOfficer == r.o.token) and TOK.sel or TOK.btn })
                :setText(K.clip(K.ascii(r.o.name), 26), { halign = "left", color = TOK.value, fontsize = K.font(9) })
            row[1].handlers.onClick = function() ui.selOfficer = r.o.token; hub.refresh() end
            -- DEC-97: the roster wears the same list badge as the chain (the canvas's roster view), in the look SETTINGS chose,
            -- beside the rank's words; an icon and text in one cell is a button (methods: an-icon-and-text-side-by-side)
            local rtext, rcol, rins
            if r.ncmTitle then   -- CLAUDE NCM-1 UI
                rtext, rcol = r.ncmTitle, r.ncmRec and TOK.value or TOK.dim
            else
            rtext = (r.act and "Acting " or "") .. A.CorpsTitle(r.rk) .. ((r.how == "by command") and " *" or "")
            rcol = r.act and TOK.npc or ((r.how == "granted") and TOK.value or TOK.dim)
            rins = A.CorpsInsignia and A.CorpsInsignia(r.rk, r.act and "acting" or "conf", "small")
            end
            if rins then
                row[2]:createButton({ active = true, bgColor = TOK.panel, height = 22 })
                    :setIcon(rins, { width = 27, height = 18, x = 2, y = 2 })
                    :setText(rtext, { halign = "left", x = 34, color = rcol, fontsize = K.font(9) })
            else
                row[2]:createText(rtext, { color = rcol, fontsize = K.font(9) })
            end
            row[3]:createText(r.bid and K.clip(K.ascii(L.byId[r.bid].scope), 22) or (r.o.crew and "NOT IN COMMAND") or ("- " .. K.clip(K.ascii(r.o.ship), 18)), { color = r.bid and TOK.accent or (r.o.crew and TOK.bad or TOK.dim), fontsize = K.font(9) })
            row[4]:createText((r.nd > 0) and (r.nd .. " decoration" .. (r.nd > 1 and "s" or "")) or "-", { color = (r.nd > 0) and TOK.good or TOK.dim, fontsize = K.font(9) })
            if showClear then
                local cd = ui.cards and ui.cards[r.o.token]
                if not rosterRead then
                    local started
                    cd, started = A.CorpsReadCard(r.o.token, 30, hub.refresh)
                    rosterRead = started   -- at most one additional read per draw, including synchronous cache hits
                end
                local v = A.ClearanceRecordView(cd)
                row[5]:createText(v.short, { color = v.tone == "warn" and TOK.npc or (v.tone == "dim" and TOK.dim or TOK.value), fontsize = K.font(8), wordwrap = true })
            end
        end
        for _, rk in ipairs(order) do
            local g = groups[rk]
            local hasSel = false
            for _, r in ipairs(g) do if r.o.token == ui.selOfficer then hasSel = true end end
            if ui.rankOpen[rk] == nil then ui.rankOpen[rk] = (#g <= 6) or ((RI[rk] or 0) >= (RI.commander or 99)) or hasSel end
            local gr = lt:addRow(true, { bgColor = TOK.header })
            gr[1]:setColSpan(rosterCols):createButton({ active = true, bgColor = TOK.header })
                :setText((ui.rankOpen[rk] and "[-] " or "[+] ") .. string.upper(A.CorpsTitle(rk) or rk) .. "  (" .. #g .. ")", { halign = "left", color = TOK.heading, fontsize = K.font(9) })
            gr[1].handlers.onClick = function() ui.rankOpen[rk] = not ui.rankOpen[rk]; hub.refresh() end
            if ui.rankOpen[rk] then for _, r in ipairs(g) do drawRow(r) end end
        end
        if #nrows > 0 then   -- CLAUDE NCM-1 UI
            local ng, norder = {}, {}
            for _, r in ipairs(nrows) do
                if not ng[r.g] then ng[r.g] = { title = r.ncmTitle }; norder[#norder + 1] = r.g end
                table.insert(ng[r.g], r)
            end
            table.sort(norder, function(a, b) return a > b end)
            line(lt, "NON-COMMISSIONED MEMBERS - the pilots of your small craft (" .. #nrows .. ")", TOK.heading, rosterCols)
            for _, gd in ipairs(norder) do
                local g, key = ng[gd], "ncm" .. tostring(gd)
                table.sort(g, function(a, b) return tostring(a.o.name) < tostring(b.o.name) end)
                local hasSel = false
                for _, r in ipairs(g) do if r.o.token == ui.selOfficer then hasSel = true end end
                if ui.rankOpen[key] == nil then ui.rankOpen[key] = (#g <= 6) or hasSel end
                local gr = lt:addRow(true, { bgColor = TOK.header })
                gr[1]:setColSpan(rosterCols):createButton({ active = true, bgColor = TOK.header })
                    :setText((ui.rankOpen[key] and "[-] " or "[+] ") .. string.upper(K.ascii(g.title)) .. "  (" .. #g .. ")", { halign = "left", color = TOK.heading, fontsize = K.font(9) })
                gr[1].handlers.onClick = function() ui.rankOpen[key] = not ui.rankOpen[key]; hub.refresh() end
                if ui.rankOpen[key] then for _, r in ipairs(g) do drawRow(r) end end
            end
        end
        line(lt, "* rank by command - not yet granted by you.", TOK.dim, 4)
    end
    if hub.keepScroll then hub.keepScroll("roster", lt) end   -- #848 opening a rank group keeps the roster where it was
    -- ---- the service record (one table)
    -- #687c over a live comm the NPC portrait covers the bottom of this column: end above it (the dossier scrolls)
    local dth = math.max(K.rowH(6), (y0 + h + K.rowH(1)) - y0 - Helper.scaleY(8))
    if hub.overComm then dth = math.max(K.rowH(6), math.min(dth, math.floor((Helper.viewHeight or 1080) * 0.62) - y0)) end
    local dt = tbl(2, { x = rx, y = y0, width = rw, maxVisibleHeight = dth })
    dt:setColWidthPercent(1, 40)
    dhead(dt, "Service record", 2)
    local o
    for _, x in ipairs(officers or {}) do if x.token == ui.selOfficer then o = x end end
    if not o then dline(dt, "Select an officer on the roster.", TOK.dim) log("ROSTER no officer selected (sel=" .. tostring(ui.selOfficer) .. ")") return end
    local rec = type(A._honours) == "table" and A._honours[o.token] or nil
    local rk, how, act = A.CorpsRankOf(o, A._rankRegistry)
    local bid = st and st.by and st.by[o.token]
    local day = (A.GameDay and A.GameDay()) or 0
    -- CLAUDE NCM-1 UI: a non-commissioned pilot's file shows the NCM rank; the officer rank he held stays on record
    local ncmP
    if A.CorpsNcmMember and A.CorpsNcmMember(st, o) then
        ncmP = { rankTitle = "Rank pending" }
        local okP, proj = pcall(A.NcmProjection or function() return {} end)
        for _, p in ipairs(okP and type(proj) == "table" and proj or {}) do if p.token == o.token then ncmP = p end end
    end
    if ncmP then
        dkv(dt, "Pilot", o.name)
        dkv(dt, "Rank", K.ascii(ncmP.rankTitle or "Rank pending") .. ((ncmP.gradeSource == "recorded") and "" or " (not yet recorded)"))
        if ncmP.why and ncmP.why ~= "" then dline(dt, "Earned by: " .. K.ascii(ncmP.why), TOK.label) end
        if rk and A.CorpsTitle(rk) then dkv(dt, "Served as", A.CorpsTitle(rk) .. " (officer)", TOK.dim) end
        dkv(dt, "Post", "Pilot - " .. tostring(o.ship))
    else
    dkv(dt, "Officer", o.name)
    -- live 1193: a captain with no rank on record (a mining captain) made this line fail and the whole tab with it
    dkv(dt, "Rank", (act and "Acting " or "") .. tostring(A.CorpsTitle(rk) or "No rank on record") .. ((how == "by command") and " (by command)" or ""), act and TOK.npc or nil)
    if act then dline(dt, "Acting, lacking qualification: " .. K.ascii(tostring(act)), TOK.npc) end   -- #688
    dkv(dt, "Post", bid and (A.CorpsTitle(L.byId[bid].rank) .. " - " .. L.byId[bid].scope .. ((st.seat[bid] and st.seat[bid].a) and " (acting)" or ""))
        or (o.crew and (o.where == "unknown") and "NOT IN COMMAND - whereabouts unknown")   -- S1 review (engine-save 9): gone, missing or adrift
        or (o.crew and ("NOT IN COMMAND - " .. ((o.where == "post") and "at a post, " or "aboard the ") .. tostring(o.ship) .. ((o.role and o.role ~= "") and (" as " .. tostring(o.role)) or "")))
        or "none - supernumerary", o.crew and not bid and TOK.bad or nil)   -- #886/#887 S1 relieved by order: where the engine last found him
    end   -- CLAUDE NCM-1 UI
    -- CLAUDE NCM-1 UI: HAIL from the roster's file, officers and non-commissioned pilots alike. The CHAIN file hails a seat
    -- holder; an NCM holds no seat, so this is the one place to call them (the same channel: A.CorpsHail -> md Corps_hail)
    if A.CorpsHail and o.seed and o.seed ~= "" then
        local hr = dt:addRow(true, {})
        hr[1]:setColSpan(2):createButton({ active = not hub.overComm, bgColor = TOK.btn })
            :setText("HAIL " .. string.upper(K.ascii(o.name)), { halign = "center", color = TOK.value, fontsize = K.font(9) })
        hr[1].handlers.onClick = function() A.CorpsHail(tostring(o.seed), o.name) end
    end
    -- #886/#887 S1 THE ADMIRAL'S ORDER: the DISCIPLINE panel of his file (aic_personnel.lua) - his bar, an order under way, the controls
    if A.PersonnelDisciplineDraw then
        local okD, eD = pcall(A.PersonnelDisciplineDraw, dt, o, { dhead = dhead, dkv = dkv, dline = dline, K = K, TOK = TOK, hub = hub, rank = rk, how = how, bid = bid })
        if not okD then log("DISCIPLINE panel failed: " .. tostring(eD)) end
    end
    -- SPEC-CAREER-02 CM2 the CAREER MANAGER row: APPOINT / RELIEVE the Fleet Career Manager (aic_career.lua)
    if A.CareerOfficeDraw and not ncmP then   -- CLAUDE NCM-1 UI: the office is an officer's post
        local okC, eC = pcall(A.CareerOfficeDraw, dt, o, { dline = dline, K = K, TOK = TOK, hub = hub })
        if not okC then log("CAREER MANAGER row failed: " .. tostring(eC)) end
    end
    -- #782 (GH #55) confidence is a career stat and morale the moment: the dossier shows both, and the record behind them
    -- (the same facts the officer is told about himself - they shape how he decides)
    if A.ConfGet and A.ConfBand and A.MoraleNow and A.MoraleWord then
        local e = A.ConfGet(o.token) or (A.ConfNew and A.ConfNew(o.token, day))
        if e then
            local c = math.floor((tonumber(e.c) or 0) + 0.5)
            local m = math.floor((tonumber(A.MoraleNow(e, day)) or 0) + 0.5)
            local band = A.ConfBand(c)
            dkv(dt, "Confidence", c .. " - " .. band .. ((band == "unsure") and " (offers choices, asks you to decide)" or ((band == "bold") and " (acts on own judgement, tells you)" or " (recommends one, asks your leave)")))
            dkv(dt, "Morale", m .. " - " .. A.MoraleWord(m))
            -- the same deed is ONE line with a count; neutral wording (officers are men and women - live: "his" for Commodore Jackson)
            local hs = type(e.h) == "table" and e.h or {}
            local seen, order = {}, {}
            for _, x in ipairs(hs) do
                local k = tostring(x)
                if not seen[k] then seen[k] = 0; order[#order + 1] = k end
                seen[k] = seen[k] + 1
            end
            if #order == 0 then dline(dt, "Temperament only so far - little on record yet.", TOK.dim)
            else
                for i = 1, math.min(4, #order) do
                    local k = order[i]
                    dline(dt, "On record: " .. K.ascii(k) .. ((seen[k] > 1) and (", " .. seen[k] .. " times") or ""), TOK.label)
                end
            end
        end
    end
    if not o.crew then   -- #886/#887 S1 an officer NOT IN COMMAND has no ship of his own (his Post line says where he serves)
        dkv(dt, "Ship", tostring(o.ship) .. " " .. tostring(o.id or "") .. " (" .. tostring(o.cls) .. ", " .. tostring(o.subs) .. " under)")   -- #687f the id: one of many Theseus Sports
    end
    local vet = A.VetParse and A.VetParse(o.vet) or nil
    if vet then dkv(dt, "Ship's record", vet.battles .. " battles, " .. vet.kills .. " kills") end
    if rec then
        -- #759 Ken: "there should be a time in service ... as well as how long have you been in your position ... time in
        -- service in total, as well as in rank". Three clocks, in game time (X4's clock runs with real time; SETA speeds it).
        local inSvc, inRank, inPost = A.ServiceClocks(rec, bid and st.seat and st.seat[bid] or nil, A.GameSeconds and A.GameSeconds() or 0)
        dkv(dt, "Time in service", A.ServiceSpan(inSvc))
        dkv(dt, "Time in rank", A.ServiceSpan(inRank))
        dkv(dt, "Time in post", inPost and A.ServiceSpan(inPost) or "no post")
    end
    -- The selected dossier and roster share the existing read-only personnel cache.
    A.CorpsReadCard(o.token, 10, hub.refresh, true)
    if ui.cards[o.token] == nil then
        dline(dt, "Reading the record...", TOK.dim)
    elseif A.DossierSections then
        local COL = { good = TOK.good, bad = TOK.bad, warn = TOK.npc, dim = TOK.dim, label = TOK.label, value = TOK.value }
        local secs = A.DossierSections(ui.cards[o.token], o.skills)
        if ui.loggedFor ~= o.token then
            ui.loggedFor = o.token
            log("DOSSIER " .. tostring(o.name) .. ": " .. #secs .. " row(s), card=" .. tostring(ui.cards[o.token] and "yes" or "none")
                .. ", skills=" .. tostring(o.skills and o.skills.combined or "none") .. ", dt at x=" .. tostring(rx) .. " w=" .. tostring(rw))
        end
        for _, s in ipairs(secs) do
            if s.head then dhead(dt, s.head, 2)
            elseif s.k then dkv(dt, s.k, K.ascii(s.v), COL[s.tone])
            else dline(dt, K.ascii(s.t), COL[s.tone] or TOK.value) end
        end
    end
    -- CLAUDE COMPANION-1 SPEC-COMPANION-SHAPE-1 (#265): what this person is to you, their nature, a note (aic_companion.lua)
    if A.CompanionDossierRows then A.CompanionDossierRows(dt, o.token, o.name, { TOK = TOK, K = K, refresh = hub.refresh, dhead = dhead, race = o.race }) end
    dhead(dt, "Decorations", 2)
    local rack = A.HonoursRack(rec)
    local any = false
    -- #687 every decoration is a drop-down: the ribbon, then its citations as they would be read at a parade
    ui.decOpen = ui.decOpen or {}
    for _, r in ipairs(rack) do
        if r.kind ~= "insignia" then
            any = true
            local key = o.token .. "|" .. tostring(r.code)
            local open = ui.decOpen[key]
            local rr = dt:addRow(true, {})
            -- #846 Ken: the dossier shows the ribbon itself, not only its name (the textures the honours guide already draws)
            rr[1]:setColSpan(2):createButton({ active = true, bgColor = open and TOK.sel or TOK.btn, height = RIB.bh })
                :setIcon("aic_ribbon_" .. tostring(r.code), { width = RIB.w, height = RIB.h, x = RIB.x, y = RIB.y })
                :setText((open and "[-] " or "[+] ") .. K.ascii(r.text), { halign = "left", x = RIB.tx, color = (r.kind == "personal") and TOK.value or TOK.label })
            rr[1].handlers.onClick = function() ui.decOpen[key] = not ui.decOpen[key]; hub.refresh() end
            if open then
                local a = rec and rec.awards and rec.awards[r.code]
                for _, c in ipairs((a and a.cites) or {}) do
                    dline(dt, "   " .. K.ascii(A.HonoursCitation and A.HonoursCitation(r.code, c, A.CorpsTitle(rk) .. " " .. tostring(o.name), o.female) or tostring(c.t)), TOK.label)
                end
            end
        end
    end
    if not any then dline(dt, "None yet.", TOK.dim) end
    dhead(dt, "Insignia and qualifications", 2)
    any = false
    for _, r in ipairs(rack) do
        if r.kind == "insignia" then
            any = true
            local ir = dt:addRow(true, {})
            ir[1]:setColSpan(2):createButton({ active = true, bgColor = TOK.panel, height = RIB.bh })
                :setIcon("aic_ribbon_" .. tostring(r.code), { width = RIB.w, height = RIB.h, x = RIB.x, y = RIB.y })
                :setText(K.ascii(r.text), { halign = "left", x = RIB.tx, color = TOK.accent })
        end
    end
    if not any then dline(dt, "None yet.", TOK.dim) end
    -- #679 his doctrine as recorded on his card (not as he might describe it)
    dhead(dt, "Doctrine on record", 2)
    local oc = A.CorpsReadCard(o.token, 10, hub.refresh, true)
    if oc == nil then
        dline(dt, "Reading the record...", TOK.dim)
    else
        local dl = A.DocOfficerLines and A.DocOfficerLines(oc or {}) or {}
        if #dl == 0 then dline(dt, "None yet - they have not spoken with you or fought under this doctrine.", TOK.dim) end
        for _, s in ipairs(dl) do dline(dt, K.ascii(s), TOK.label) end
    end
    if rec and rec.promos and #rec.promos > 0 then
        dhead(dt, "Promotions", 2)
        for i = 1, math.min(5, #rec.promos) do
            local pr = rec.promos[i]
            dline(dt, ((A.HonoursDate and A.HonoursDate(pr.d)) or ("Day " .. tostring(pr.d))) .. ": " .. tostring(A.CorpsTitle(pr.from) or pr.from) .. " -> " .. tostring(A.CorpsTitle(pr.to) or pr.to)
                .. ((pr.how == "acting") and " (acting, lacking qualification)" or ((pr.how == "field promotion") and " (field promotion)" or "")), TOK.label)
        end
    end
    if rec and rec.lost then dline(dt, "LOST with the " .. tostring(rec.lost.ship) .. " in " .. tostring(rec.lost.sector) .. " on day " .. tostring(rec.lost.d) .. ".", TOK.bad) end
    local nx = NEXT[rk]
    if nx and A.HonoursCheck then
        dhead(dt, "Next rank: " .. A.CorpsTitle(nx), 2)
        local ok, miss = A.HonoursCheck(rec, nx, day)
        -- #767 the establishment has its say too
        local okV, whyV = true, nil
        if A.CorpsVacancyGate then okV, whyV = A.CorpsVacancyGate(nx) end
        if ok and okV then dline(dt, "Eligible - the regulations are met and a billet is open.", TOK.good)
        else
            for _, m in ipairs(miss) do dline(dt, "Needs " .. m, TOK.npc) end
            if not okV then dline(dt, "Needs " .. tostring(whyV), TOK.npc) end
        end
    end
    -- #848 (GH #66) opening a citation, or the 10 s re-read of his card, redraws the hub: the dossier stays where it was
    if hub.keepScroll then hub.keepScroll("dossier|" .. tostring(o.token), dt) end
end

if AIC_Hub_Menu then
    AIC_Hub_Menu.extraTabs = AIC_Hub_Menu.extraTabs or {}
    AIC_Hub_Menu.extraTabs.CORPS = draw
    log("CORPS tab registered")
else
    log("CORPS tab NOT registered - the hub is not loaded")
end
log("aic_corps_ui.lua loaded")
