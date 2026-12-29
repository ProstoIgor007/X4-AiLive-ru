-- aic_press_ui.lua - #901 THE NEWS TAB AS A NEWSPAPER (Ken 2026-10-27, on the concept canvas: "I fucking love that design and
-- it looks real good. So let's go with this."). The approved front page and opened story, in X4's own widgets:
--
--   the masthead          GNN, the galaxy's date, how many reports came in since you last looked
--   the sections          FRONT PAGE / WAR / DIPLOMACY / ECONOMY / SOCIETY / ARCHIVE (the archive is every dispatch, the old list)
--   the ticker            BREAKING: the weightiest stories of the last hours
--   the lead story        its section, DEVELOPING - n UPDATES, the headline, the deck, the council's own words, who to whom, the tags
--   the second stories    four cards, each opens its story
--   the desks             THE FRONT LINES, OUTBREAK WATCH (an epidemic is one story), SUPPLY AND MARKETS, THE WIRE
--   an opened story       HOW IT DEVELOPED (every report, oldest first), WHO IS INVOLVED (your standing with each)
-- Every fact comes from aic_press_data.lua (pure, gated) over the world-event ledger. Nothing here is invented: a desk with
-- nothing to report says so in the paper's own voice. Built the CORPS way (the template Ken asked to keep): pure data + gate,
-- this draw file + a strict widget mock (tools/pressuigate_test.py), then in game. ASCII only in every literal.

AI_Influence = AI_Influence or {}

local function log(m) if DebugError then DebugError("[AICHAT][NEWS] " .. tostring(m)) end end

local ui = AI_Influence._pressUI or { view = "FRONT", open = nil, seen = nil, seenShown = nil }
AI_Influence._pressUI = ui

-- the concept's palette (Main.dc.html / Story.dc.html)
local C = {
    page = { r = 7, g = 13, b = 22, a = 100 }, card = { r = 13, g = 26, b = 40, a = 100 }, cardSel = { r = 17, g = 52, b = 79, a = 100 },
    wire = { r = 10, g = 21, b = 32, a = 100 }, strip = { r = 15, g = 29, b = 44, a = 100 }, rule = { r = 44, g = 93, b = 134, a = 100 },
    gnn = { r = 30, g = 143, b = 214, a = 100 }, white = { r = 255, g = 255, b = 255, a = 100 }, ink = { r = 7, g = 13, b = 22, a = 100 },
    paper = { r = 230, g = 238, b = 245, a = 100 }, meta = { r = 138, g = 163, b = 186, a = 100 }, deck = { r = 185, g = 202, b = 217, a = 100 },
    body = { r = 219, g = 230, b = 240, a = 100 }, soft = { r = 207, g = 227, b = 243, a = 100 }, head = { r = 159, g = 182, b = 204, a = 100 },
    war = { r = 255, g = 138, b = 112, a = 100 }, warEdge = { r = 255, g = 107, b = 74, a = 100 }, warBg = { r = 42, g = 15, b = 18, a = 100 },
    dip = { r = 111, g = 208, b = 255, a = 100 }, dipEdge = { r = 76, g = 195, b = 255, a = 100 }, dipBg = { r = 17, g = 52, b = 79, a = 100 },
    eco = { r = 242, g = 194, b = 90, a = 100 }, ecoEdge = { r = 242, g = 177, b = 52, a = 100 }, ecoBg = { r = 43, g = 36, b = 16, a = 100 },
    soc = { r = 199, g = 168, b = 255, a = 100 }, socEdge = { r = 160, g = 130, b = 230, a = 100 }, socBg = { r = 32, g = 24, b = 52, a = 100 },
    newBg = { r = 42, g = 15, b = 18, a = 100 }, newInk = { r = 255, g = 179, b = 163, a = 100 }, quote = { r = 17, g = 34, b = 52, a = 100 },
    clear = { r = 0, g = 0, b = 0, a = 0 },
}
AI_Influence.PRESS_COLOURS = C
-- section -> { ink, edge, chip background }
local SEC = { MILITARY = { C.war, C.warEdge, C.warBg }, POLITICAL = { C.dip, C.dipEdge, C.dipBg },
              ECONOMIC = { C.eco, C.ecoEdge, C.ecoBg }, SOCIAL = { C.soc, C.socEdge, C.socBg } }
local VIEWS = { { "FRONT", "FRONT PAGE" }, { "MILITARY", "WAR" }, { "POLITICAL", "DIPLOMACY" }, { "ECONOMIC", "ECONOMY" },
                { "SOCIAL", "SOCIETY" }, { "WEEK", "THE WEEK" }, { "PROC", "PROCLAMATIONS" }, { "ARCHIVE", "ARCHIVE" } }   -- PASSIVE-GALAXY (4): THE GALAXY THIS WEEK; NEWSPOP S1
AI_Influence.PRESS_VIEWS = VIEWS
AI_Influence.PRESS_MAX_TABLES = 6   -- masthead, sections, ticker, two columns (+ the hub's own) - X4 stops at 21

-- pure: an age in game hours, as a paper prints it
function AI_Influence.PressAgo(h)
    h = tonumber(h) or 0
    if h < 1 then return "this hour" end
    if h < 48 then return math.floor(h) .. " h ago" end
    return math.floor(h / 24) .. " d ago"
end
-- pure: the masthead's name (SETTINGS > SOCIAL > THE PRESS)
function AI_Influence.PressMasthead()
    if tonumber((AI_Influence.PRESS or {}).masthead) == 2 then return "TGD", "THE GALACTIC DISPATCH" end
    return "GNN", "GALACTIC NEWS NETWORK"
end
-- pure: the tags a story carries, as the concept words them ("AWAITING ANSWER - offer stands 24 h", "STILL AT WAR")
function AI_Influence.PressTagWords(th, nowh, ttlH)
    local out = {}
    for _, t in ipairs(type(th) == "table" and th.tags or {}) do
        if t == "AWAITING ANSWER" then
            local left = (tonumber(ttlH) or 24) - math.max(0, (tonumber(nowh) or 0) - (tonumber(th.asked) or 0))
            out[#out + 1] = { (left >= 1) and ("AWAITING ANSWER - lapses in " .. math.floor(left) .. " h") or "OFFER LAPSED", "eco" }
        elseif t == "AT WAR" then out[#out + 1] = { (th.n or 1) > 1 and "STILL AT WAR" or "AT WAR", "war" }
        elseif t == "PEACE" then out[#out + 1] = { "PEACE MADE", "dip" }
        elseif t == "ALL CLEAR" then out[#out + 1] = { t, "dip" }
        else out[#out + 1] = { t, (th.fam == "plague") and "soc" or "dip" } end
    end
    return out
end
-- pure: the kicker's second half ("DEVELOPING - 3 UPDATES" or the closing word)
function AI_Influence.PressKicker(th)
    if type(th) ~= "table" then return "" end
    if th.developing then return "DEVELOPING - " .. th.n .. " UPDATES" end
    if th.closed and (th.n or 0) > 1 then return th.n .. " REPORTS - CLOSED" end
    return ""
end
-- pure: a desk line for a front ("Segaris Pioneers vs Scale Plate Pact")
function AI_Influence.PressVs(th)
    if type(th) ~= "table" then return "" end
    local a, b = tostring(th.pa or ""), tostring(th.pb or "")
    -- live #1108b470: "Scale Plate Pact vs Fallen Families" over a warship GIVEN between them - partners are "and", fights "vs"
    if a ~= "" and b ~= "" then return a .. ((th.fam == "arms" or th.fam == "trade") and " and " or " vs ") .. b end
    if a ~= "" and tostring(th.place or "") ~= "" then return a .. " in " .. tostring(th.place) end   -- live 242: where it fought
    return (a ~= "" and a) or b
end
-- live 258: "Argon Federation, Vigor Syndicate, Scale Pl..." - a front with several sides was clipped mid-name at 46 characters;
-- the first side, how many more, and the enemy say it whole
function AI_Influence.PressVsShort(t, max)
    t, max = tostring(t or ""), tonumber(max) or 46
    if #t <= max then return t end
    local left, sep, right = t:match("^(.-) (vs) (.+)$")
    if not left then left, sep, right = t:match("^(.-) (in) (.+)$") end   -- live 260: a battle with no single enemy, "A, B, C in <place>"
    if not left then return t end
    local n = 0
    for _ in (left .. ", "):gmatch("(.-), ") do n = n + 1 end
    if n > 1 then return (left:match("^(.-), ") or left) .. " +" .. (n - 1) .. " " .. sep .. " " .. right end
    return t
end

-- pure (live 268: "Holy Order of the Pontifex vs Godrealm of t..." - two long realm names cut mid-word on the one-line desk button):
-- a front-line story's button title and the line under it. When the sides fit, the button names them and the line is the
-- headline; when they do not, the button is the headline and the sides go whole on the wrapping line beneath.
function AI_Influence.PressDeskTitle(th, max)
    max = tonumber(max) or 46
    local vs = AI_Influence.PressVsShort(AI_Influence.PressVs(th), max)
    local head = tostring(type(th) == "table" and th.head or "")
    if vs == "" then return head, "" end
    if #vs <= max or head == "" then return vs, head end
    return head, vs
end

local function draw(frame, x, y, w, h)
    if ui.view == nil then ui.view = "FRONT" end   -- live 1108b446: a state without a view (shared key) opens the front page
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local Helper = rawget(_G, "Helper")
    local A = AI_Influence
    local SX, SY = Helper.scaleX, Helper.scaleY
    local bottom = y + h
    local tables = 0
    local function tbl(cols, props)
        tables = tables + 1
        props.tabOrder = K.nextTab()
        props.highlightMode = props.highlightMode or "off"
        props.backgroundID, props.backgroundColor = "solid", props.backgroundColor or C.page
        return frame:addTable(cols, props)
    end
    local function act(fn) return function() local ok, e = pcall(fn); if not ok then log("action failed: " .. tostring(e)) end; hub.refresh() end end
    local function txt(cell, s, col, fs, extra)
        local p = { color = col or C.body, fontsize = K.font(fs or 9), wordwrap = true }
        for k, v in pairs(extra or {}) do p[k] = v end
        return cell:createText(K.ascii(s), p)
    end

    -- ------------------------------------------------------------------ the reading (pure modules; nothing waits)
    local nowh = (A.GameDay and A.GameDay()) or 0
    local evts = A._worldEvents or {}
    -- FEUDS (Ken 2026-11-08): the feuds between other realms' captains ride the paper with the galaxy's own events, in time order
    local okF, feudEv = pcall(function() return A.FeudPressEvents and A.FeudPressEvents() end)
    if okF and type(feudEv) == "table" and #feudEv > 0 then
        local merged = {}
        for _, e in ipairs(evts) do merged[#merged + 1] = e end
        for _, e in ipairs(feudEv) do merged[#merged + 1] = e end
        table.sort(merged, function(p, q) return (tonumber(p.d) or 0) < (tonumber(q.d) or 0) end)
        evts = merged
    end
    local threads = (A.PressThreads and A.PressThreads(evts, nowh)) or {}
    local front = (A.PressFront and A.PressFront(threads)) or {}
    local top = 0
    for _, e in ipairs(evts) do if tonumber(e.n) and e.n > top then top = e.n end end
    if ui.seen == nil then ui.seen = top end   -- the first look after a load: nothing is "new" yet
    local fresh = 0
    for _, e in ipairs(evts) do
        if tonumber(e.n) and e.n > ui.seen and A.PressPublic and A.PressPublic(e) then fresh = fresh + 1 end
    end
    ui.seenShown = top   -- what this page has shown; the count clears when the tab is left (hub.cleanup)
    local ttlH = (tonumber(A.STRAT_OFFER_TTL) or 86400) / 3600
    local byKey = {}
    for _, th in ipairs(threads) do byKey[th.key] = th end
    if ui.open and not byKey[ui.open] then ui.open = nil end   -- a story that left the ledger closes
    -- one line when what the page shows changes (a redraw of the same page is not news): the in-game proof reads it
    local st = A._pressStat or {}
    local sig = tostring(ui.view) .. "|" .. tostring(ui.open) .. "|" .. #threads .. "|" .. tostring(front.lead and front.lead.key) .. "|" .. fresh
    if sig ~= ui.lastSig then
        ui.lastSig = sig
        log("AIC NEWS draw view=" .. tostring(ui.view) .. (ui.open and (" story=" .. ui.open) or "") .. " threads=" .. #threads
            .. " typed=" .. tostring(st.typed) .. " wireonly=" .. tostring(st.wire) .. " lead=" .. tostring(front.lead and front.lead.key or "none")
            .. " new=" .. fresh)
    end

    -- ------------------------------------------------------------------ THE MASTHEAD
    local mark, title = A.PressMasthead()
    local date = (A.HonoursDate and A.HonoursDate(nowh)) or ""
    local mt = tbl(4, { x = x, y = y, width = w })
    mt:setColWidth(1, SX(84), false)
    mt:setColWidthPercent(2, 52)
    mt:setColWidthPercent(3, 4)
    local m1 = mt:addRow(true, { bgColor = C.page })
    local m2 = mt:addRow(false, { bgColor = C.page })
    txt(m1[1], mark, C.white, 16, { halign = "center", cellBGColor = C.gnn, wordwrap = false })
    m2[1]:createText(" ", { cellBGColor = C.gnn, fontsize = K.font(6) })
    if ui.open then
        m1[2]:createButton({ active = true, bgColor = C.strip, highlightColor = C.cardSel, borderColor = C.rule })
            :setText("BACK TO THE FRONT PAGE", { halign = "center", color = C.soft, fontsize = K.font(9) })
        m1[2].handlers.onClick = act(function() ui.open = nil end)
    else
        txt(m1[2], title, C.white, 13, { wordwrap = false })
    end
    txt(m2[2], date, C.meta, 8, { wordwrap = false })
    if fresh > 0 and not ui.open then
        txt(m1[4], "  " .. fresh .. " NEW SINCE YOU LAST LOOKED", C.newInk, 9, { cellBGColor = C.newBg, wordwrap = false })
    end
    y = y + mt:getFullHeight() + SY(6)

    -- ------------------------------------------------------------------ THE SECTIONS
    if not ui.open then
        local counts = {}
        for _, th in ipairs(threads) do counts[th.sec] = (counts[th.sec] or 0) + 1 end
        local st = tbl(#VIEWS, { x = x, y = y, width = w })
        for i = 1, #VIEWS - 1 do st:setColWidthPercent(i, math.floor(100 / #VIEWS)) end
        local sr = st:addRow(true, { bgColor = C.page })
        for i, v in ipairs(VIEWS) do
            local on = (ui.view == v[1])
            local ink = (SEC[v[1]] or { C.head })[1]
            local label = v[2] .. ((SEC[v[1]] and counts[v[1]]) and ("  " .. counts[v[1]]) or "")
            sr[i]:createButton({ active = true, bgColor = on and C.paper or C.strip, highlightColor = on and C.paper or C.cardSel, borderColor = on and C.paper or C.strip })
                :setText(label, { halign = "center", color = on and C.ink or ink, fontsize = K.font(9) })
            sr[i].handlers.onClick = act(function() ui.view, ui.open = v[1], nil end)
        end
        y = y + st:getFullHeight() + SY(6)
    end

    -- ------------------------------------------------------------------ THE TICKER
    if not ui.open and ui.view == "FRONT" and (A.PRESS or {}).ticker ~= false and #(front.ticker or {}) > 0 then
        local heads = {}
        for _, th in ipairs(front.ticker) do heads[#heads + 1] = K.ascii(th.head or "") end
        -- no hairline column for the concept's red edge: X4 takes its padding off a cell's width, and a 4 px column went
        -- negative ("Invalid size.width-value") and aborted the whole frame (live 2026-10-27). BREAKING carries the red instead.
        local tt = tbl(2, { x = x, y = y, width = w, backgroundColor = C.strip })
        tt:setColWidth(1, SX(100), false)
        local tr = tt:addRow(false, { bgColor = C.strip })
        txt(tr[1], " BREAKING", C.war, 9, { wordwrap = false, cellBGColor = C.warBg })
        txt(tr[2], K.clip(table.concat(heads, "    -    "), 220), C.body, 9, { wordwrap = false })
        y = y + tt:getFullHeight() + SY(8)
    end

    -- ------------------------------------------------------------------ PROCLAMATIONS (NEWSPOP S1, Ken 2026-11-08 'lets fix these issues')
    -- every public move that landed, in its ruler's own words (aic_proclaim.lua), newest first, with the recorded outcome and the story so far
    if not ui.open and ui.view == "PROC" then
        local list = (A.ProclaimList and A.ProclaimList()) or {}
        local okT, nowT = pcall(function() return GetCurTime() end)
        nowT = okT and tonumber(nowT) or 0
        local pt = tbl(1, { x = x, y = y, width = w, maxVisibleHeight = math.max(SY(80), bottom - y) })
        local hr = pt:addRow(false, { bgColor = C.page })
        txt(hr[1], "PROCLAMATIONS", C.ink, 12, { cellBGColor = C.paper })
        if #list == 0 then
            local er = pt:addRow(false, { bgColor = C.page })
            txt(er[1], "  No realm has proclaimed anything yet.", C.meta, 9)
        end
        local INK = { WAR = C.war, PEACE = C.dip, POLITICAL = C.dip, TRADE = C.eco }
        local okF, facs = pcall(function() return A.HubFactions and A.HubFactions() or {} end)   -- 477: who speaks for each realm
        facs = (okF and type(facs) == "table") and facs or {}
        for _, p in ipairs(list) do
            local post = (tostring(p.post or ""):gsub("[%.%s]+$", ""))   -- 486 live: no 'arbiter. - Holy Order'
            local _pl = AI_Influence and AI_Influence.ProclaimPostLine   -- 499: a post that already names the realm reads once
            local who = (tostring(p.leader or "") ~= "") and ("PROCLAMATION OF " .. tostring(p.leader):upper()
                .. ((post ~= "") and (", " .. (_pl and _pl(post, p.realm) or (post .. " - " .. tostring(p.realm)))) or (" - " .. tostring(p.realm))))
                or ("PROCLAMATION OF THE COUNCIL OF " .. tostring(p.realm):upper())
            local r1 = pt:addRow(false, { bgColor = C.page })
            txt(r1[1], "  " .. who, INK[p.chip] or C.head, 10)
            local r2 = pt:addRow(false, { bgColor = C.page })
            txt(r2[1], "    " .. tostring(p.chip or "POLITICAL") .. "   " .. A.PressAgo((nowT - (tonumber(p.t) or nowT)) / 3600) .. "   " .. tostring(p.realm) .. " - " .. tostring(p.out or ""), C.meta, 8)
            local heardLine = A.ProclaimHeardLine and A.ProclaimHeardLine(p) or ""   -- NEWSPOP S3: when and where its word reached you
            if heardLine ~= "" then local rh = pt:addRow(false, { bgColor = C.page }); txt(rh[1], "    " .. heardLine, C.meta, 8) end
            local r3 = pt:addRow(false, { bgColor = C.page })
            txt(r3[1], "    " .. tostring(p.subject or ""):upper(), C.white, 10)   -- 477 live: C.ink (the paper's dark ink) was invisible here
            local r4 = pt:addRow(false, { bgColor = C.page })
            txt(r4[1], "    " .. tostring(p.words or ""), C.body, 9)
            -- 477 HAIL THEIR ENVOY (the approved card): the DOSSIER's own hail of that realm's representative; none known, no button
            for _, f in ipairs(facs) do
                if type(f) == "table" and tostring(f.id) == tostring(p.fac) and tostring(f.rep or "") ~= "" and A.DossierHail then
                    local hb = pt:addRow(true, { bgColor = C.page })
                    hb[1]:createButton({ active = true, bgColor = C.strip, highlightColor = C.cardSel, borderColor = C.rule,
                            mouseOverText = K.ascii("Hail " .. tostring(f.rep) .. " of " .. tostring(f.name)) })
                        :setText(K.ascii("    HAIL " .. tostring(f.rep) .. " (" .. tostring(f.name) .. ")"), { halign = "left", color = C.soft, fontsize = K.font(8) })
                    hb[1].handlers.onClick = function() A.DossierHail(f.id, f.rep) end
                end
            end
            if type(p.thread) == "table" and #p.thread > 0 then
                local r5 = pt:addRow(false, { bgColor = C.page })
                txt(r5[1], "    THE STORY SO FAR", C.head, 8)
                for _, l in ipairs(p.thread) do
                    local rl = pt:addRow(false, { bgColor = C.page })
                    txt(rl[1], "      " .. tostring(l), C.meta, 8)
                end
            end
            local sp = pt:addRow(false, { bgColor = C.page })
            txt(sp[1], " ", C.body, 6)
        end
        if hub.keepScroll then hub.keepScroll("news_proc", pt) end
        AI_Influence._pressUITables = tables
        return
    end

    -- ------------------------------------------------------------------ THE GALAXY THIS WEEK (PASSIVE-GALAXY (4), Ken 2026-11-08)
    if not ui.open and ui.view == "WEEK" and A.PressWeek and A.PressWeekLines then
        local okT, nowT = pcall(function() return GetCurTime() end)
        local okB, book = pcall(function() return A._infBook and A._infBook.book end)
        local okE, fev = pcall(function() return A.FeudPressEvents and A.FeudPressEvents() end)
        local W = A.PressWeek(okB and book or {}, threads, okE and fev or {}, okT and nowT or 0, nowh)
        local nameOf = function(id) local ok, nm = pcall(function() return A.FactionName and A.FactionName(id) end); return (ok and nm and nm ~= "") and nm or tostring(id) end
        local moveOf = A.InfluenceMove and function(k, t) local ok, s = pcall(A.InfluenceMove, k, t, nil); return ok and s or nil end or nil
        local secs, span = A.PressWeekLines(W, nameOf, moveOf)
        local wt = tbl(1, { x = x, y = y, width = w, maxVisibleHeight = math.max(SY(80), bottom - y) })
        local hr = wt:addRow(false, { bgColor = C.page })
        txt(hr[1], "THE GALAXY THIS WEEK", C.ink, 12, { cellBGColor = C.paper })
        local nr = wt:addRow(false, { bgColor = C.page })
        txt(nr[1], (tostring(span):gsub("^%l", string.upper)), C.meta, 8)   -- SHOW-DONT-TELL-1 (504): the period shown, not explained
        -- 507 (live #1109b506: a busy week needed 1521 px of 1068 and X4 dropped the table): selectable rows, so it scrolls
        for _, sct in ipairs(secs) do
            local sh = wt:addRow(true, { bgColor = C.page })
            txt(sh[1], "  " .. sct[1], C.head, 10)
            for _, l in ipairs(sct[2]) do
                local lr = wt:addRow(true, { bgColor = C.page })
                txt(lr[1], "    " .. l, C.body, 9)
            end
        end
        if hub.keepScroll then hub.keepScroll("news_week", wt) end
        AI_Influence._pressUITables = tables
        return
    end

    -- ------------------------------------------------------------------ THE ARCHIVE: every dispatch (the old list, kept whole)
    if not ui.open and ui.view == "ARCHIVE" then
        if hub.newsWire then hub.newsWire(frame, x, y, w, bottom - y) end
        AI_Influence._pressUITables = tables
        return
    end

    local gap = SX(14)
    local lw = math.floor((w - gap) * 2.15 / 3.15)
    local rw = w - lw - gap
    local rx = x + lw + gap
    local bodyH = math.max(SY(80), bottom - y)

    -- the kicker bar of a story: a button (X4 has no clickable text) carrying the section and the place/age; it opens the story
    local function kickerBar(row, col, span, th, fs)
        local s = SEC[th.sec] or { C.head, C.rule, C.strip }
        local secName = (A.PRESS_SECTIONS or {})[th.sec] or th.sec
        local dev = A.PressKicker(th)
        local place = (th.items and th.items[#th.items] and th.items[#th.items].sec ~= "" and th.items[#th.items].sec ~= "?")
            and (string.upper(th.items[#th.items].sec) .. "  -  ") or ""
        local cell = (span and span > 1) and row[col]:setColSpan(span) or row[col]
        cell:createButton({ active = true, bgColor = C.card, highlightColor = C.cardSel, borderColor = s[2] })
            :setText("  " .. secName .. ((dev ~= "") and ("    " .. dev) or ""), { halign = "left", color = s[1], fontsize = K.font(fs or 8) })
            :setText2(K.ascii(place .. A.PressAgo(th.age)) .. "  ", { halign = "right", color = C.meta, fontsize = K.font(fs or 8) })
        row[col].handlers.onClick = act(function() ui.open = th.key; log("open story " .. th.key) end)
    end

    -- ------------------------------------------------------------------ AN OPENED STORY
    if ui.open then
        local th = byKey[ui.open]
        local lt = tbl(4, { x = x, y = y, width = lw, maxVisibleHeight = bodyH, backgroundColor = C.page })
        lt:setColWidthPercent(1, 4)
        lt:setColWidthPercent(2, 30)
        lt:setColWidthPercent(3, 33)
        local r = lt:addRow(true, { bgColor = C.page })
        kickerBar(r, 1, 4, th, 9)
        txt(lt:addRow(true, { bgColor = C.page })[1]:setColSpan(4), th.head or "", C.white, 18)
        if (th.deck or "") ~= "" then txt(lt:addRow(true, { bgColor = C.page })[1]:setColSpan(4), th.deck, C.deck, 11) end
        if th.quote then
            local q = lt:addRow(true, { bgColor = C.page })
            q[1]:createText(" ", { cellBGColor = C.dipEdge, fontsize = K.font(6) })
            txt(q[2]:setColSpan(3), '"' .. th.quote .. '"', C.white, 11, { cellBGColor = C.quote })
            local qa = lt:addRow(true, { bgColor = C.page })
            txt(qa[2]:setColSpan(3), "- the council of " .. AI_Influence.PressQuoteBy(th), C.meta, 8)
        end
        txt(lt:addRow(true, { bgColor = C.page })[1]:setColSpan(4), "HOW IT DEVELOPED", C.head, 10, { wordwrap = false })
        for _, it in ipairs(th.items or {}) do
            local tr = lt:addRow(true, { bgColor = C.page })
            txt(tr[1], "o", C.dip, 9, { halign = "center", wordwrap = false })
            txt(tr[2], A.PressAgo(nowh - (tonumber(it.d) or 0)), C.meta, 9, { wordwrap = false })
            txt(tr[3]:setColSpan(2), it.head or "(a report the paper could not word)", C.body, 9)
        end
        for _, tg in ipairs(A.PressTagWords(th, nowh, ttlH)) do
            if tg[2] == "eco" then
                local tr = lt:addRow(true, { bgColor = C.page })
                txt(tr[1], "o", C.eco, 9, { halign = "center", wordwrap = false })
                txt(tr[2]:setColSpan(3), tg[1], C.eco, 9)
            end
        end
        if hub.keepScroll then hub.keepScroll("news_story|" .. th.key, lt) end

        -- WHO IS INVOLVED: each party's name and your standing with it (the Dossier's own bands)
        local rt = tbl(1, { x = rx, y = y, width = rw, maxVisibleHeight = bodyH, backgroundColor = C.page })
        txt(rt:addRow(true, { bgColor = C.page })[1], "WHO IS INVOLVED", C.head, 10, { wordwrap = false })
        local stand = {}
        pcall(function() for _, f in ipairs(A.HubFactions and A.HubFactions() or {}) do stand[f.id] = f.word end end)
        local any = false
        for _, p in ipairs({ { th.ca, th.pa }, { th.cb, th.pb } }) do
            if p[2] and p[2] ~= "" then
                any = true
                local pr = rt:addRow(true, { bgColor = C.page })
                txt(pr[1], p[2], C.white, 11, { cellBGColor = C.card })
                local word = (p[1] == "player") and "YOU" or stand[p[1]]
                if word then txt(rt:addRow(true, { bgColor = C.page })[1], "Your standing: " .. word, C.meta, 8, { cellBGColor = C.card }) end
            end
        end
        if not any then txt(rt:addRow(true, { bgColor = C.page })[1], "No realm is named in these reports.", C.meta, 9) end
        AI_Influence._pressUITables = tables
        return
    end

    -- ------------------------------------------------------------------ A SECTION PAGE (WAR / DIPLOMACY / ECONOMY / SOCIETY)
    if ui.view ~= "FRONT" then
        local list = A.PressSection(threads, ui.view)
        local lt = tbl(4, { x = x, y = y, width = w, maxVisibleHeight = bodyH, backgroundColor = C.page })
        lt:setColWidthPercent(1, 25)
        lt:setColWidthPercent(2, 25)
        lt:setColWidthPercent(3, 25)
        if #list == 0 then
            txt(lt:addRow(true, { bgColor = C.page })[1]:setColSpan(4), "No dispatches for this section yet.", C.meta, 10)
        end
        for _, th in ipairs(list) do
            local r = lt:addRow(true, { bgColor = C.page })
            kickerBar(r, 1, 4, th, 8)
            txt(lt:addRow(true, { bgColor = C.page })[1]:setColSpan(4), th.head or "", C.white, 13)
            if (th.deck or "") ~= "" then txt(lt:addRow(true, { bgColor = C.page })[1]:setColSpan(4), th.deck, C.deck, 9) end
            lt:addRow(true, { bgColor = C.page })[1]:setColSpan(4):createText(" ", { fontsize = K.font(4) })
        end
        if hub.keepScroll then hub.keepScroll("news_sec|" .. ui.view, lt) end
        AI_Influence._pressUITables = tables
        return
    end

    -- ------------------------------------------------------------------ THE FRONT PAGE: the lead and the second stories
    local lt = tbl(4, { x = x, y = y, width = lw, maxVisibleHeight = bodyH, backgroundColor = C.page })
    lt:setColWidthPercent(1, 25)
    lt:setColWidthPercent(2, 25)
    lt:setColWidthPercent(3, 25)
    local L = front.lead
    if not L then
        txt(lt:addRow(true, { bgColor = C.page })[1]:setColSpan(4), "The presses are quiet. Wars, treaties, crises and outbreaks are reported here as they happen.", C.meta, 11)
    else
        kickerBar(lt:addRow(true, { bgColor = C.card }), 1, 4, L, 9)
        txt(lt:addRow(true, { bgColor = C.card })[1]:setColSpan(4), L.head or "", C.white, 18, { cellBGColor = C.card })
        if (L.deck or "") ~= "" then txt(lt:addRow(true, { bgColor = C.card })[1]:setColSpan(4), L.deck, C.deck, 10, { cellBGColor = C.card }) end
        if L.quote then
            txt(lt:addRow(true, { bgColor = C.card })[1]:setColSpan(4), '"' .. L.quote .. '"', C.paper, 11, { cellBGColor = C.quote })
            txt(lt:addRow(true, { bgColor = C.card })[1]:setColSpan(4), "- the council of " .. AI_Influence.PressQuoteBy(L), C.meta, 8, { cellBGColor = C.card })
        end
        local tr = lt:addRow(true, { bgColor = C.card })
        txt(tr[1]:setColSpan(2), (L.pa ~= "" and L.pb ~= "") and (L.pa .. "  to  " .. L.pb) or "", C.soft, 8, { cellBGColor = C.card })
        local tags = A.PressTagWords(L, nowh, ttlH)
        for i = 1, 2 do
            local tg = tags[i]
            local s = tg and ({ eco = SEC.ECONOMIC, war = SEC.MILITARY, dip = SEC.POLITICAL, soc = SEC.SOCIAL })[tg[2]]
            if tg then txt(tr[2 + i], tg[1], s[1], 8, { cellBGColor = s[3], halign = "center" })
            else tr[2 + i]:createText(" ", { cellBGColor = C.card }) end
        end
    end
    lt:addRow(true, { bgColor = C.page })[1]:setColSpan(4):createText(" ", { fontsize = K.font(5) })
    local sec2 = front.second or {}
    for i = 1, #sec2, 2 do
        local a, b = sec2[i], sec2[i + 1]
        local kr = lt:addRow(true, { bgColor = C.page })
        kickerBar(kr, 1, 2, a, 8)
        if b then kickerBar(kr, 3, 2, b, 8) end
        local hr = lt:addRow(true, { bgColor = C.page })
        txt(hr[1]:setColSpan(2), a.head or "", C.white, 12, { cellBGColor = C.card })
        if b then txt(hr[3]:setColSpan(2), b.head or "", C.white, 12, { cellBGColor = C.card }) end
        local dr = lt:addRow(true, { bgColor = C.page })
        txt(dr[1]:setColSpan(2), a.deck or "", C.deck, 9, { cellBGColor = C.card })
        if b then txt(dr[3]:setColSpan(2), b.deck or "", C.deck, 9, { cellBGColor = C.card }) end
        lt:addRow(true, { bgColor = C.page })[1]:setColSpan(4):createText(" ", { fontsize = K.font(4) })
    end
    if hub.keepScroll then hub.keepScroll("news_front", lt) end

    -- ------------------------------------------------------------------ THE DESKS
    local dt = tbl(2, { x = rx, y = y, width = rw, maxVisibleHeight = bodyH, backgroundColor = C.page })
    dt:setColWidth(1, SX(84), false)   -- the wire's age column: at 64 "this hour" wrapped onto two lines (live 2026-10-27)
    local function deskHead(label, col)
        txt(dt:addRow(true, { bgColor = C.page })[1]:setColSpan(2), label, col, 11, { wordwrap = false, cellBGColor = C.card })
    end
    local function deskStory(th, sub)
        local title, line
        if sub then title, line = A.PressDeskTitle(th, 46) else title, line = (th.head or ""), (th.deck or "") end
        local r = dt:addRow(true, { bgColor = C.card })
        r[1]:setColSpan(2):createButton({ active = true, bgColor = C.card, highlightColor = C.cardSel, borderColor = C.card })
            :setText(K.clip(K.ascii(title), 46), { halign = "left", color = C.white, fontsize = K.font(9) })
        r[1].handlers.onClick = act(function() ui.open = th.key; log("open story " .. th.key) end)
        if line ~= "" then txt(dt:addRow(true, { bgColor = C.card })[1]:setColSpan(2), line, C.deck, 8, { cellBGColor = C.card }) end
    end
    local function deskQuiet(s) txt(dt:addRow(true, { bgColor = C.card })[1]:setColSpan(2), s, C.meta, 8, { cellBGColor = C.card }) end
    deskHead("THE FRONT LINES", C.war)
    for _, th in ipairs(front.front or {}) do deskStory(th, true) end
    if #(front.front or {}) == 0 then deskQuiet("No fighting to report beyond the front page.") end
    dt:addRow(true, { bgColor = C.page })[1]:setColSpan(2):createText(" ", { fontsize = K.font(4) })
    deskHead("OUTBREAK WATCH", C.soc)
    for _, th in ipairs(front.outbreak or {}) do
        deskStory(th, false)
        txt(dt:addRow(true, { bgColor = C.card })[1]:setColSpan(2), "one story - " .. th.n .. ((th.n == 1) and " report" or " reports folded in"), C.meta, 7, { cellBGColor = C.card })
    end
    -- the lead can itself be an epidemic (no other story weighs 6+): then this desk has only the OTHERS to report - "No outbreak
    -- is reported" under an outbreak headline contradicted the page (live 2026-10-27, lead=plague:42)
    local leadFam = front.lead and front.lead.fam or ""
    if #(front.outbreak or {}) == 0 then deskQuiet((leadFam == "plague") and "No other outbreak is reported." or "No outbreak is reported.") end
    dt:addRow(true, { bgColor = C.page })[1]:setColSpan(2):createText(" ", { fontsize = K.font(4) })
    deskHead("SUPPLY AND MARKETS", C.eco)
    for _, th in ipairs(front.supply or {}) do deskStory(th, false) end
    if #(front.supply or {}) == 0 then
        deskQuiet((front.lead and front.lead.sec == "ECONOMIC") and "No other shortage is reported." or "The lanes are supplied. No shortage is reported.")
    end
    dt:addRow(true, { bgColor = C.page })[1]:setColSpan(2):createText(" ", { fontsize = K.font(4) })
    deskHead("THE WIRE", C.head)
    local wire = (A.HubNews and A.HubNews(6)) or {}
    for _, it in ipairs(wire) do
        local r = dt:addRow(true, { bgColor = C.wire })
        txt(r[1], tostring(it.age or ""), C.meta, 8, { cellBGColor = C.wire })
        txt(r[2], A.PressYou and A.PressYou(it.head) or it.head, C.body, 8, { cellBGColor = C.wire })
    end
    if #wire == 0 then deskQuiet("Nothing on the wire yet.") end
    if hub.keepScroll then hub.keepScroll("news_desks", dt) end
    AI_Influence._pressUITables = tables
end

AI_Influence.PressDraw = draw
if AIC_Hub_Menu then
    AIC_Hub_Menu.extraTabs = AIC_Hub_Menu.extraTabs or {}
    AIC_Hub_Menu.extraTabs.PRESS = draw
    log("NEWS tab registered (the newspaper)")
else
    log("NEWS newspaper NOT registered - the hub is not loaded")
end
log("aic_press_ui.lua loaded")
