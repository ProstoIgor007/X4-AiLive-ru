-- aic_influence_boardui.lua - UI-19 THE INFLUENCE BOARD, drawn (the approved "AiLive UI - Every Screen" canvas, Influence board:
-- the councils). Three columns in X4's own widgets, the CORPS method (aic_corps_boardui.lua, aic_fleet_boardui.lua):
--   left    THE REALMS (pressure against the convening line, the state chip; a realm picked filters the record) / NEXT COUNCIL
--   middle  COUNCIL RECORD (newest first, each sitting folds open on why they sat and what they said) / HELD x N
--   right   OPEN BUSINESS / WORD AND DEED / WAR-WEARINESS
-- Every fact comes from aic_influence_board.lua (pure, infboardgate) over the councils' own stores. Five tables: with the hub's
-- two that is seven, well under the engine's 21. Every row is selectable so each table scrolls by itself. ASCII only in every
-- literal. SETTINGS > POLITICAL > COUNCILS "Influence screen": BOARD (this) / CLASSIC (aic_influence.lua InfluenceDraw).

AI_Influence = AI_Influence or {}

local function log(m) if DebugError then DebugError("[AICHAT][INFB] " .. tostring(m)) end end

local ui = AI_Influence._infUI or { sel = "", open = {} }
AI_Influence._infUI = ui

-- the concept's palette (Influence.dc.html), the FLEET board's own where they meet
local C = {
    cyan = { r = 79, g = 195, b = 255, a = 100 }, amber = { r = 245, g = 165, b = 36, a = 100 }, red = { r = 226, g = 96, b = 76, a = 100 },
    green = { r = 61, g = 220, b = 132, a = 100 }, grey = { r = 143, g = 182, b = 216, a = 100 }, panel = { r = 7, g = 17, b = 29, a = 100 },
    card = { r = 10, g = 26, b = 43, a = 100 }, head = { r = 13, g = 63, b = 104, a = 100 }, track = { r = 14, g = 34, b = 54, a = 100 },
    sel = { r = 26, g = 122, b = 194, a = 100 }, ink = { r = 4, g = 8, b = 15, a = 100 }, value = { r = 226, g = 240, b = 253, a = 100 },
    label = { r = 143, g = 182, b = 216, a = 100 }, soft = { r = 207, g = 230, b = 251, a = 100 }, quote = { r = 255, g = 176, b = 84, a = 100 },
    clear = { r = 0, g = 0, b = 0, a = 0 },
}
local TONE = { good = C.green, accent = C.cyan, bad = C.red, dim = C.grey, warn = C.amber, label = C.label, value = C.value }

local function now() local ok, t = pcall(function() return GetCurTime and GetCurTime() end); return (ok and tonumber(t)) or 0 end

-- ================================================================ CLAUDE NONMIL-1: INFLUENCE > THE COURT (UI-CANVAS-12)
-- Your people at each realm's court - the managers, representatives and captains you really dealt with (aic_people.lua):
-- their view of you (the trust their conversations already move), what they would tell their council, and the sittings
-- where they were heard (the court log, paired with the COUNCIL RECORD by realm and time). Facts only: a council hears facts,
-- so nothing here is a quote, a vote or a price. SETTINGS POLITICAL > VASSALS: Voices at court, Voices are heard on.
local function courtView(t)
    t = tonumber(t)
    if not t then return "UNKNOWN", C.label end
    if t >= 30 then return "TRUSTS YOU", C.green elseif t >= 10 then return "WELL DISPOSED", C.green elseif t > -10 then return "UNDECIDED", C.label
    elseif t > -30 then return "WARY", C.amber end
    return "DISTRUSTS YOU", C.red
end
local ROLEW = { manager = "manager", ["faction representative"] = "their representative to you", captain = "captain" }

-- pure: the realms where you have people -> rows { fac, name, n, pro, mid, con, last } most people first
function AI_Influence.CourtBoardRealms(list, court, nameOf, nowS)
    local by, rows = {}, {}
    for _, q in ipairs(list or {}) do
        if type(q) == "table" and q.fac then
            local r = by[q.fac]
            if not r then r = { fac = q.fac, name = (nameOf and nameOf(q.fac)) or q.fac, n = 0, pro = 0, mid = 0, con = 0 }; by[q.fac] = r; rows[#rows + 1] = r end
            r.n = r.n + 1
            local t = tonumber(q.trust) or 0
            if t >= 10 then r.pro = r.pro + 1 elseif t <= -10 then r.con = r.con + 1 else r.mid = r.mid + 1 end
        end
    end
    for i = #(court or {}), 1, -1 do
        local e = court[i]
        local r = type(e) == "table" and by[e.fac]
        if r and not r.last then r.last = tonumber(e.at) end
    end
    table.sort(rows, function(a, b) if a.n ~= b.n then return a.n > b.n end return tostring(a.name) < tostring(b.name) end)
    return rows
end
-- pure: one court entry -> the sitting it reached in the council record (same realm, within 15 min on the record's clock)
function AI_Influence.CourtBoardSitting(e, book)
    if type(e) ~= "table" or not tonumber(e.t) then return nil end
    local best, gap
    for _, b in ipairs(book or {}) do
        if type(b) == "table" and b.fac == e.fac and tonumber(b.t) then
            local g = math.abs(tonumber(b.t) - tonumber(e.t))
            if g <= 900 and (not gap or g < gap) then best, gap = b, g end
        end
    end
    return best
end

function AI_Influence.CourtBoardDraw(frame, x, y, w, h)
    local A = AI_Influence
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local Helper = rawget(_G, "Helper")
    local SX, SY = Helper.scaleX, Helper.scaleY
    local asc = K.ascii or function(s) return tostring(s) end
    local function act(fn) return function() local ok, e = pcall(fn); if not ok then log("action failed: " .. tostring(e)) end; hub.refresh() end end
    local function tbl(cols, props)
        props.tabOrder = K.nextTab()
        props.highlightMode = props.highlightMode or "off"
        props.backgroundID, props.backgroundColor = "solid", C.panel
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
        return r
    end
    local nowS = (A.GameSeconds and A.GameSeconds()) or 0
    local function ago(at) if not tonumber(at) then return "not heard yet" end local hrs = math.max(0, (nowS - tonumber(at)) / 3600); return (A.TimeAgo and A.TimeAgo(hrs)) or (math.floor(hrs) .. " h ago") end
    local function realmName(fac)
        local s = A._strat and A._strat[fac]
        return (type(s) == "table" and s.name) or ((A.FactionName and A.FactionName(fac)) or tostring(fac))
    end
    if A.PeopleHydrate then pcall(A.PeopleHydrate) end
    local list = (A._people and A._people.list) or {}
    local log_ = (A._people and A._people.court) or {}
    local realms = A.CourtBoardRealms(list, log_, realmName, nowS)
    ui.court = ui.court or {}
    if not ui.court.fac or not (function() for _, r in ipairs(realms) do if r.fac == ui.court.fac then return true end end end)() then
        ui.court.fac, ui.court.who = realms[1] and realms[1].fac or nil, nil
    end
    local gap = SX(12)
    local lw, rw = math.floor(w * 0.22), math.floor(w * 0.25)
    local cw = w - lw - rw - gap * 2
    local cx, rx = x + lw + gap, x + w - rw

    -- ---- LEFT: YOUR PEOPLE AT EACH COURT
    local lt = tbl(2, { x = x, y = y, width = lw, maxVisibleHeight = h })
    lt:setColWidthPercent(2, 26)
    head(lt, 2, "YOUR PEOPLE AT EACH COURT")
    if #realms == 0 then line(lt, 2, "  You have not dealt with anyone at a realm's court yet.", C.label, K.font(8)) end
    for _, r in ipairs(realms) do
        local on = r.fac == ui.court.fac
        local a = lt:addRow(true, { bgColor = on and C.card or C.clear })
        a[1]:createButton({ active = true, bgColor = on and C.sel or C.clear, highlightColor = C.head })
            :setText(asc(r.name), { halign = "left", color = C.value, fontsize = K.font(8) })
        a[1].handlers.onClick = act(function() ui.court.fac, ui.court.who = r.fac, nil end)
        a[2]:createText(r.n .. ((r.n == 1) and " person" or " people"), { color = C.label, fontsize = K.font(7), halign = "right" })
        local parts = {}
        if r.pro > 0 then parts[#parts + 1] = r.pro .. " for you" end
        if r.mid > 0 then parts[#parts + 1] = r.mid .. " undecided" end
        if r.con > 0 then parts[#parts + 1] = r.con .. " against you" end
        line(lt, 2, "    " .. table.concat(parts, " - ") .. "  |  " .. (r.last and ("heard " .. ago(r.last)) or "not heard yet"), C.label, K.font(7))
    end
    if hub.keepScroll then hub.keepScroll("court_realms", lt) end

    -- ---- CENTRE: that court
    local ct = tbl(4, { x = cx, y = y, width = cw, maxVisibleHeight = h })
    ct:setColWidthPercent(1, 24); ct:setColWidthPercent(2, 18); ct:setColWidthPercent(4, 14)
    local data = ui.court.fac and A.PeopleCourt(ui.court.fac) or { people = {}, heard = {} }
    head(ct, 4, ui.court.fac and ("YOUR PEOPLE AT THE " .. string.upper(realmName(ui.court.fac)) .. " COURT") or "THE COURT")
    local hr = ct:addRow(true, { bgColor = C.clear })
    for i, t in ipairs({ "WHO", "THEIR VIEW OF YOU", "WHAT THEY WOULD TELL THEIR COUNCIL", "LAST HEARD" }) do hr[i]:createText(t, { color = C.label, fontsize = K.font(7) }) end
    local lastBy = {}
    for _, e in ipairs(data.heard or {}) do
        for _, v in ipairs(e.v or {}) do if v.name and not lastBy[v.name] then lastBy[v.name] = e end end
    end
    local cur
    for _, p in ipairs(data.people or {}) do
        if not ui.court.who then ui.court.who = p.name end
        local on = p.name == ui.court.who
        if on then cur = p end
        local vw, vc = courtView(p.trust)
        local a = ct:addRow(true, { bgColor = on and C.card or C.clear })
        a[1]:createButton({ active = true, bgColor = on and C.sel or C.clear, highlightColor = C.head })
            :setText(asc(p.name), { halign = "left", color = C.value, fontsize = K.font(8) })
        a[1].handlers.onClick = act(function() ui.court.who = p.name end)
        a[2]:createText(vw .. (tonumber(p.trust) and string.format("  (%+d)", math.floor(p.trust)) or ""), { color = vc, fontsize = K.font(7) })
        a[3]:createText(asc((#(p.deeds or {}) > 0) and table.concat(p.deeds, "; ") or "nothing done together yet beyond talk"), { color = C.soft, fontsize = K.font(7), wordwrap = true })
        a[4]:createText(lastBy[p.name] and ago(lastBy[p.name].at) or "not heard yet", { color = C.label, fontsize = K.font(7), halign = "right" })
        line(ct, 4, "    " .. (ROLEW[p.role] or tostring(p.role)) .. (p.post and (" - " .. p.post) or ""), C.label, K.font(7))
    end
    head(ct, 4, "WHEN THEY WERE HEARD")   -- SHOW-DONT-TELL-1 (508)
    if #(data.heard or {}) == 0 then line(ct, 4, "  Not heard by this council yet.", C.label, K.font(8)) end
    local book = (A._infBook and A._infBook.book) or {}
    for i, e in ipairs(data.heard or {}) do
        if i > 6 then break end
        local moves = {}
        for _, k in ipairs(e.kinds or {}) do moves[#moves + 1] = (A.InfBoardAboutYou and A.InfBoardAboutYou(k)) or k end
        local who = {}
        for _, v in ipairs(e.v or {}) do who[#who + 1] = tostring(v.name) .. " (" .. string.lower(select(1, courtView(v.trust))) .. ")" end
        local b = A.CourtBoardSitting(e, book)
        local became = "no sitting on record"
        if b then
            if b.held or b.kind == "hold" then became = (b.ref and (b.ref .. ": ") or "") .. "held - no move"
            else
                local mv = (A.InfBoardMove and select(1, A.InfBoardMove(b.kind))) or tostring(b.kind)
                local oc = A.InfBoardOutcome and A.InfBoardOutcome(b, now(), tonumber(A.STRAT_OFFER_TTL) or 86400)
                became = (b.ref and (b.ref .. ": ") or "") .. mv .. ((oc and oc.chip) and (" - " .. oc.chip) or "")
            end
        end
        local a = ct:addRow(true, { bgColor = C.clear })
        a[1]:createText(ago(e.at), { color = C.label, fontsize = K.font(7) })
        -- batch 417 (live 415): these were the moves ON THE TABLE about you; what the council chose is the right-hand column
        a[2]:setColSpan(2):createText(asc("On the table: " .. table.concat(moves, ", ") .. ". Heard: " .. table.concat(who, ", ") .. "."), { color = C.soft, fontsize = K.font(7), wordwrap = true })
        a[4]:createText(asc(became), { color = C.value, fontsize = K.font(7), halign = "right", wordwrap = true })
    end
    if hub.keepScroll then hub.keepScroll("court_mid", ct) end

    -- ---- RIGHT: one person, and how a voice is won
    local rt = tbl(2, { x = rx, y = y, width = rw, maxVisibleHeight = h })
    rt:setColWidthPercent(1, 38)
    head(rt, 2, cur and string.upper(cur.name) or "NOBODY PICKED")
    local function kv(k, v, col)
        local r = rt:addRow(true, { bgColor = C.clear })
        r[1]:createText("  " .. k, { color = C.label, fontsize = K.font(7) })
        r[2]:createText(asc(v), { color = col or C.value, fontsize = K.font(8), wordwrap = true })
    end
    if cur then
        local vw, vc = courtView(cur.trust)
        kv("THEIR VIEW OF YOU", vw .. (tonumber(cur.trust) and string.format(" (trust %+d)", math.floor(cur.trust)) or ""), vc)
        kv("WHO THEY ARE", (ROLEW[cur.role] or tostring(cur.role)) .. (cur.post and (" - " .. cur.post) or ""))
        if tonumber(cur.d) then   -- 855/856 (live 854 'day 138'): cur.d is A.GameDay(), the game HOUR - say how long ago, as the board does
            local okd, gd = pcall(function() return A.GameDay and tonumber(A.GameDay()) end)
            local hh = okd and gd and math.max(0, gd - tonumber(cur.d))
            kv("LAST DEALT WITH", hh and ((A.TimeAgo and A.TimeAgo(hh)) or (math.floor(hh) .. " h ago")) or "some time ago")
        end
        kv("WHAT THEY WOULD CITE", (#(cur.deeds or {}) > 0) and table.concat(cur.deeds, "; ") or "nothing done together yet beyond talk", C.soft)
        local le = lastBy[cur.name]
        if le then
            for _, v in ipairs(le.v or {}) do
                if v.name == cur.name then
                    kv("WHAT THEIR COUNCIL LAST HEARD", string.lower(select(1, courtView(v.trust))) .. ((#(v.deeds or {}) > 0) and ("; cited " .. table.concat(v.deeds, "; ")) or "") .. " (" .. ago(le.at) .. ")", C.quote)
                end
            end
        end
        kv("WHAT THEY CANNOT DO", "Decide for their council, or be bought. Their word is weighed with everything else the council knows.", C.label)
        if cur.role == "faction representative" and A.DossierHail then
            local br = rt:addRow(true, { bgColor = C.clear })
            br[1]:setColSpan(2):createButton({ active = not hub.overComm, bgColor = C.head, highlightColor = C.sel })
                :setText("HAIL " .. string.upper(asc(cur.name)), { halign = "center", color = C.value, fontsize = K.font(8) })
            br[1].handlers.onClick = function() A.DossierHail(ui.court.fac, cur.name) end
        else
            line(rt, 2, "  Reach them through their station or ship (the map's Comm-link).", C.label, K.font(7))
        end
    end
    head(rt, 2, "HOW A VOICE IS WON")
    for _, t in ipairs({
        "Keep your word where they can see it: a supply contract met at their station, a promise kept in their hearing.",
        "Carry your business through them: a proposal they take to their council, win or lose, ties them to it.",
        "Treat them well when you talk: their trust is the same number their conversations already move.",
        "What turns them: a broken contract, an unpaid debt, a lie they catch. They will say so at court." }) do
        line(rt, 2, "  - " .. t, C.soft, K.font(7))
    end
    head(rt, 2, "SETTINGS")
    line(rt, 2, "  POLITICAL > VASSALS - Voices at court: " .. tostring((A.PEOPLE and A.PEOPLE.VOICES) or 3)
        .. ". Voices are heard on: " .. (((A.PEOPLE and A.PEOPLE.MOVES) == "protect") and "PROTECTION AND PEACE ONLY" or "EVERY MOVE ABOUT YOU") .. ".", C.label, K.font(7))
    if hub.keepScroll then hub.keepScroll("court_right", rt) end
end

local function draw(frame, x, y, w, h)
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local Helper = rawget(_G, "Helper")
    local A = AI_Influence
    local SX, SY = Helper.scaleX, Helper.scaleY
    local asc = K.ascii or function(s) return tostring(s) end
    local function act(fn) return function() local ok, e = pcall(fn); if not ok then log("action failed: " .. tostring(e)) end; hub.refresh() end end
    local function tbl(cols, props)
        props.tabOrder = K.nextTab()
        props.highlightMode = props.highlightMode or "off"
        props.backgroundID, props.backgroundColor = "solid", props.backgroundColor or C.panel
        return frame:addTable(cols, props)
    end
    local function head(t, cols, title, right, rightCol)
        local r = t:addRow(true, { bgColor = C.head })
        r[1]:setColSpan(right and (cols - 1) or cols):createText("  " .. title, { color = C.soft, fontsize = K.font(9) })
        if right then r[cols]:createText(asc(right), { color = rightCol or C.label, fontsize = K.font(8), halign = "right" }) end
    end
    local function line(t, cols, text, col, fs)
        local r = t:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(cols):createText(asc(text), { color = col or C.label, fontsize = fs or K.font(8), wordwrap = true })
        return r
    end
    -- the hover fill must not be the label's own colour (live 166)
    -- live 174: an inactive button is drawn greyed out by the engine - every state and outcome chip read grey. A chip that does
    -- nothing is coloured text; only a filter is a button.
    local function chip(cell, label, col, fn, on)
        if not fn then cell:createText(asc(label), { halign = "center", color = col, fontsize = K.font(7) }); return end
        cell:createButton({ active = true, bgColor = on and col or C.card, highlightColor = on and col or C.head, borderColor = col })
            :setText(asc(label), { halign = "center", color = on and C.ink or col, fontsize = K.font(7) })
        cell.handlers.onClick = act(fn)
    end
    local function bar(cell, pct, col, width)
        local _Cm = rawget(_G, "Color")
        cell:createStatusBar({ current = pct, start = pct, max = 100, valueColor = col, markerColor = _Cm and _Cm["statusbar_marker_hidden"],
                               cellBGColor = C.track, width = math.max(1, math.floor(width)), height = SY(6), scaling = false })
    end

    -- STORY-1 S1 (Ken 2026-11-06 "go with storylines"): THE COUNCILS | STORYLINES, the approved canvas's page switch; with
    -- Storylines OFF the board is the councils alone, as before
    -- CLAUDE NONMIL-1 (UI-CANVAS-12): THE COURT, a third page - your people at each realm's court
    local story = A.StorylinesBoardDraw and tonumber(A.STORY and A.STORY.on) ~= 0
    local court = A.CourtBoardDraw and A.PeopleCourt and true or false
    -- CLAUDE (Codex paused) 615 UI-CANVAS-17 (Ken 2026-11-12): THE PEOPLE, a fourth page - how each realm's people see you and their crown
    local people = A.PeopleBoardDraw and A.CommanderStanding and true or false
    if story or court or people then
        local sh, sg = SY(26), SY(6)
        local pt = tbl(4, { x = x, y = y, width = math.floor(w * 0.56), maxVisibleHeight = sh })
        local pr = pt:addRow(true, { bgColor = C.clear })
        chip(pr[1], "THE COUNCILS", C.cyan, function() ui.page = nil end, ui.page ~= "STORY" and ui.page ~= "COURT" and ui.page ~= "PEOPLE")
        if story then chip(pr[2], "STORYLINES", C.cyan, function() ui.page = "STORY" end, ui.page == "STORY") else pr[2]:createText(" ") end
        if court then chip(pr[3], "THE COURT", C.cyan, function() ui.page = "COURT" end, ui.page == "COURT") else pr[3]:createText(" ") end
        y, h = y + sh + sg, h - sh - sg
        if ui.page == "STORY" and story then return A.StorylinesBoardDraw(frame, x, y, w, h) end
        if people then chip(pr[4], "THE PEOPLE", C.cyan, function() ui.page = "PEOPLE" end, ui.page == "PEOPLE") else pr[4]:createText(" ") end
        if ui.page == "COURT" and court then return A.CourtBoardDraw(frame, x, y, w, h) end
        if ui.page == "PEOPLE" and people then return A.PeopleBoardDraw(frame, x, y, w, h) end
    end

    -- ---------------------------------------------------------------- the stores (read, never waited on)
    local st, strat = A._stratSt or {}, A._strat
    local cfg = A.STRAT_CFG or {}
    local thresh = tonumber(cfg.thresh) or 50
    local ttl = tonumber(A.STRAT_OFFER_TTL) or 86400
    local t0 = now()
    local book = (A._infBook and A._infBook.book) or {}
    local realms = A.InfBoardRealms(st, strat, thresh, t0)
    local nxt = A.InfBoardNext(st, t0, cfg.enabled ~= false, thresh)
    local rec, held = A.InfBoardRecord(book, ui.sel, t0, ttl)
    local open, mine = A.InfBoardOpen(book, t0, ttl)
    local cred = A.InfBoardCredibility(st)
    -- the conditions' own words only (its store and its knob are its own): with war-weariness OFF a row simply reads "at war"
    local weary = A.InfBoardWeary(strat, A.ConditionsTabWord, A.ConditionsTabLine)
    local selName
    for _, r in ipairs(realms) do if r.fac == ui.sel then selName = r.name end end
    if ui.sel ~= "" and not selName then ui.sel = "" end

    local gap = SX(12)
    local lw, rw = math.floor(w * 0.215), math.floor(w * 0.226)
    local cw = w - lw - rw - gap * 2
    local cx, rx = x + lw + gap, x + w - rw

    -- ================================================================ LEFT: THE REALMS
    local lt = tbl(3, { x = x, y = y, width = lw, maxVisibleHeight = h })
    lt:setColWidthPercent(1, 30); lt:setColWidthPercent(3, 22)
    local hr = lt:addRow(true, { bgColor = C.head })
    hr[1]:setColSpan(2):createText("  THE REALMS", { color = C.soft, fontsize = K.font(9) })
    chip(hr[3], "ALL", C.cyan, function() ui.sel = "" end, ui.sel == "")
    local nr = lt:addRow(true, { bgColor = C.clear })
    nr[1]:createText("  NEXT COUNCIL", { color = C.label, fontsize = K.font(7) })
    nr[2]:setColSpan(2):createText(asc(nxt.text .. (nxt.left and (" - next sitting " .. nxt.left) or "")),
        { color = ((nxt.called > 0) or ((nxt.over or 0) > 0)) and C.amber or C.label, fontsize = K.font(8), halign = "right" })
    if #realms == 0 then line(lt, 3, "  The realms have not taken stock of themselves yet.", C.label) end
    for _, r in ipairs(realms) do
        local on = ui.sel == r.fac
        local a = lt:addRow(true, { bgColor = on and C.card or C.clear })
        chip(a[1], r.state, TONE[r.col] or C.label, nil, r.state == "CALLED" or r.state == "AT WAR")
        a[2]:createButton({ active = r.state ~= "NO COUNCIL", bgColor = on and C.sel or C.clear, highlightColor = C.head })
            :setText(asc(r.name), { halign = "left", color = C.value, fontsize = K.font(8) })
        if r.state ~= "NO COUNCIL" then a[2].handlers.onClick = act(function() ui.sel = on and "" or r.fac end) end
        a[3]:createText((r.state == "NO COUNCIL") and "" or (r.p .. " / " .. r.line), { color = r.over and C.amber or C.label, fontsize = K.font(7), halign = "right" })
        -- 307 (live 306: with the note under the bar it read as the NEXT realm's line - "has not sat on record" seemed to be
        -- the Terran's): name, its note, then its bar, so the bar closes each realm's block
        line(lt, 3, "    " .. r.note, C.label, K.font(7))
        if r.state ~= "NO COUNCIL" then
            local b = lt:addRow(true, { bgColor = on and C.card or C.clear })
            bar(b[1]:setColSpan(3), r.p, r.over and C.amber or C.cyan, lw - SX(12))
        end
    end
    line(lt, 3, "  A council convenes when its pressure reaches " .. thresh .. " (SETTINGS: what it takes to convene).", C.label, K.font(7))
    if hub.keepScroll then hub.keepScroll("infb_realms", lt) end

    -- ================================================================ MIDDLE: COUNCIL RECORD
    local ct = tbl(4, { x = cx, y = y, width = cw, maxVisibleHeight = h })
    ct:setColWidthPercent(1, 15); ct:setColWidthPercent(2, 17); ct:setColWidthPercent(4, 17)
    head(ct, 4, "COUNCIL RECORD", selName and ("only sittings that involve " .. selName) or "all realms - newest first")
    if #rec == 0 then
        line(ct, 4, (#book == 0) and "  No council has sat since this record began." or "  No move on record for this realm - its councils have only held.", C.label)
    end
    -- CLAUDE NONMIL-1 (UI-CANVAS-12): the voices each sitting heard - the court log paired with the record by realm and clock
    local heardAt = {}
    for _, ce in ipairs((A._people and A._people.court) or {}) do
        local sb = A.CourtBoardSitting and A.CourtBoardSitting(ce, book)
        if sb and sb.ref then heardAt[sb.ref] = ce end
    end
    for _, e in ipairs(rec) do
        local isOpen = ui.open[e.ref] == true
        local a = ct:addRow(true, { bgColor = isOpen and C.card or C.clear })
        a[1]:createButton({ active = true, bgColor = isOpen and C.sel or C.card, highlightColor = C.head })
            :setText(asc((isOpen and "[-] " or "[+] ") .. e.ref), { halign = "left", color = C.value, fontsize = K.font(7) })
        a[1].handlers.onClick = act(function() ui.open[e.ref] = (not isOpen) or nil end)
        chip(a[2], e.chip, TONE[e.col] or C.label, nil, true)
        a[3]:createText(asc(e.what), { color = C.value, fontsize = K.font(8), wordwrap = true })
        a[4]:createText(asc(e.when), { color = C.label, fontsize = K.font(7), halign = "right" })
        local b = ct:addRow(true, { bgColor = isOpen and C.card or C.clear })
        chip(b[2], e.out, TONE[e.outCol] or C.label, nil, false)
        b[3]:setColSpan(2):createText(asc(e.outText .. (e.left and (" - " .. e.left .. " left to answer") or "")), { color = C.soft, fontsize = K.font(7), wordwrap = true })
        if isOpen then
            local ce = heardAt[e.ref]
            if #e.fold == 0 and not ce then line(ct, 4, "      Nothing more is on record for this sitting.", C.label, K.font(7)) end
            for _, f in ipairs(e.fold) do
                local fr = ct:addRow(true, { bgColor = C.card })
                fr[2]:createText(asc(f.k), { color = C.label, fontsize = K.font(6) })
                fr[3]:setColSpan(2):createText(asc(f.v), { color = f.quote and C.quote or C.value, fontsize = K.font(7), wordwrap = true })
            end
            if ce then   -- CLAUDE NONMIL-1: who was heard, their view of you and the first thing they would cite
                local who = {}
                for _, v in ipairs(ce.v or {}) do
                    who[#who + 1] = tostring(v.name) .. " (" .. string.lower(select(1, courtView(v.trust))) .. ")"
                        .. ((v.deeds and v.deeds[1]) and (": " .. tostring(v.deeds[1])) or "")
                end
                local fr = ct:addRow(true, { bgColor = C.card })
                fr[2]:createText("VOICES BEFORE THE COUNCIL", { color = C.label, fontsize = K.font(6) })
                fr[3]:setColSpan(2):createText(asc(table.concat(who, "; ") .. ". Voices, never votes - the council decided."), { color = C.value, fontsize = K.font(7), wordwrap = true })
            end
        end
    end
    if held > 0 then
        local r = ct:addRow(true, { bgColor = C.clear })
        chip(r[2], "HELD x " .. held, C.grey, nil, false)
        r[3]:setColSpan(2):createText(asc(held .. ((held == 1) and " sitting" or " sittings") .. " in this record broke up without a move."), { color = C.soft, fontsize = K.font(7), wordwrap = true })
    end
    if hub.keepScroll then hub.keepScroll("infb_record|" .. tostring(ui.sel), ct) end

    -- ================================================================ RIGHT: OPEN BUSINESS / WORD AND DEED / WAR-WEARINESS
    local h1 = math.floor(h * 0.42)
    local h2 = math.floor(h * 0.27)
    local ot = tbl(2, { x = rx, y = y, width = rw, maxVisibleHeight = h1 })
    ot:setColWidthPercent(2, 34)
    head(ot, 2, "OPEN BUSINESS", (mine > 0) and (mine .. " FOR YOU") or nil, C.amber)
    if #open == 0 then line(ot, 2, "  No offer or demand stands unanswered.", C.label) end
    for _, o in ipairs(open) do
        local a = ot:addRow(true, { bgColor = o.mine and C.card or C.clear })
        a[1]:createText(asc("  " .. o.kind), { color = o.mine and C.amber or C.cyan, fontsize = K.font(7) })
        a[2]:createText(asc(o.left), { color = C.label, fontsize = K.font(7), halign = "right" })
        line(ot, 2, "  " .. o.what, C.value, K.font(8))
        if o.terms ~= "" then line(ot, 2, "  " .. o.terms, o.mine and C.amber or C.label, K.font(7)) end
        -- slice 2 (the approved artboard): an offer made to you is answered from here - ANSWER hails their representative (you
        -- answer in conversation, as the terms say), OPEN THE TABLE is the DOSSIER NEGOTIATE path; nobody to speak for them, no button
        local rep = o.mine and o.fac ~= "" and ((A.DosRepName and A.DosRepName(o.fac)) or (A.RealmRepName and A.RealmRepName(o.fac))) or nil
        if rep and A.DossierHail then
            local br = ot:addRow(true, { bgColor = C.card })
            br[1]:createButton({ active = true, bgColor = C.amber, highlightColor = C.sel, borderColor = C.amber,
                    mouseOverText = "Hail " .. asc(rep) .. " and give your answer" })
                :setText("ANSWER", { halign = "center", color = C.ink, fontsize = K.font(7) })
            br[1].handlers.onClick = function() A.DossierHail(o.fac, rep) end
            local canTable = A.DossierNegotiate and rawget(_G, "AIC_NegOpen")
            br[2]:createButton({ active = canTable and true or false, bgColor = C.head, highlightColor = C.sel, borderColor = C.head,
                    mouseOverText = "Hail " .. asc(rep) .. " and open the table - they can sign for their realm" })
                :setText("OPEN THE TABLE", { halign = "center", color = C.value, fontsize = K.font(7) })
            if canTable then br[2].handlers.onClick = function() A.DossierNegotiate(o.fac, rep) end end
        end
    end
    -- REP-PETITION: your petitions waiting on a council, and the answers of the last day (aic_petitions.lua PetitionRows)
    for _, o in ipairs((A.PetitionRows and A.PetitionRows(t0)) or {}) do
        local a = ot:addRow(true, { bgColor = o.open and C.card or C.clear })
        a[1]:createText(asc("  " .. o.kind), { color = o.open and C.amber or C.cyan, fontsize = K.font(7) })
        a[2]:createText(asc(o.left), { color = C.label, fontsize = K.font(7), halign = "right" })
        line(ot, 2, "  " .. o.what, C.value, K.font(8))
        if o.terms ~= "" then line(ot, 2, "  " .. o.terms, o.open and C.amber or C.label, K.font(7)) end
    end
    if hub.keepScroll then hub.keepScroll("infb_open", ot) end

    local wt = tbl(2, { x = rx, y = y + h1 + gap, width = rw, maxVisibleHeight = h2 - gap })
    wt:setColWidthPercent(2, 34)
    head(wt, 2, "WORD AND DEED")
    line(wt, 2, "  Whose public threats have proved hollow.", C.soft, K.font(7))
    if #cred == 0 then line(wt, 2, "  No realm's threat has been exposed as a bluff yet.", C.label) end
    for _, c in ipairs(cred) do
        local a = wt:addRow(true, { bgColor = C.clear })
        a[1]:createText(asc("  " .. c.who), { color = C.value, fontsize = K.font(8) })
        a[2]:createText(c.val, { color = TONE[c.col] or C.label, fontsize = K.font(7), halign = "right" })
        local b = wt:addRow(true, { bgColor = C.clear })
        bar(b[1]:setColSpan(2), c.pct, TONE[c.col] or C.cyan, rw - SX(12))
        line(wt, 2, "  " .. c.why, C.label, K.font(7))
    end

    local yt = tbl(2, { x = rx, y = y + h1 + h2 + gap, width = rw, maxVisibleHeight = h - h1 - h2 - gap })
    yt:setColWidthPercent(2, 34)
    head(yt, 2, "WAR-WEARINESS")
    -- live 174: right after a load the census had not come in and the board said "No realm is at war" over a war in its own record
    if not A.InfBoardCensused(strat) then line(yt, 2, "  The realms have not taken stock since the game loaded - their wars show after the next census.", C.label)
    elseif #weary == 0 then line(yt, 2, "  No realm is at war with another realm.", C.label) end
    for _, r in ipairs(weary) do
        local a = yt:addRow(true, { bgColor = C.clear })
        a[1]:createText(asc("  " .. r.who), { color = C.value, fontsize = K.font(8) })
        a[2]:createText(asc(r.word), { color = TONE[r.col] or C.soft, fontsize = K.font(7), halign = "right" })
        line(yt, 2, "  " .. r.why, C.label, K.font(7))
    end
    -- CLAUDE WAR-LEDGER-1 UI (924): THE LEDGER - losses on each side of the wars you know of (A.WarLedgers; hidden when empty or not kept)
    local ledger = A.InfWarLedgerLines and A.InfWarLedgerLines(A.WarLedgers and A.WarLedgers() or nil) or nil
    if ledger then
        head(yt, 2, "THE LEDGER")
        for _, l in ipairs(ledger) do line(yt, 2, l.text, TONE[l.tone] or C.label, K.font(7)) end
    end
end

AI_Influence.InfluenceBoardDraw = draw
if AIC_Hub_Menu then
    AIC_Hub_Menu.extraTabs = AIC_Hub_Menu.extraTabs or {}
    AIC_Hub_Menu.extraTabs.INFLUENCEBOARD = draw
    log("INFLUENCE board registered")
else
    log("INFLUENCE board NOT registered - the hub is not loaded")
end
log("aic_influence_boardui.lua loaded")
