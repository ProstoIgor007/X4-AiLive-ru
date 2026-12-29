-- aic_simple_ui.lua - SIMPLE-UI-1 (Ken 2026-11-25): the Simplified interface beside Classic. A VIEW only - it reads the stores the
-- Classic boards read and its buttons call the functions they call; nothing in the mod is cut or changed (Ken: "we're just changing the
-- UI... not reducing the scope of the mod"). SETTINGS > OTHER > INTERFACE "Interface" CLASSIC* / SIMPLIFIED.
-- P1: the Simplified tab row (aic_hub.lua) and TODAY - what needs you (at most three), what changed, your situation, who to talk to.
-- P3: REALMS - the biggest story, then every realm you know grouped On your side / Against you / Everyone else (one stance word, the
-- game's own bands); a realm picked says what that stance means, what they think of you, what their council did, who speaks for them,
-- with TALK / MAKE AN OFFER / FULL RECORD (the DOSSIER board's own DossierHail / DossierNegotiate, and the board itself).
-- P4: PEOPLE - your officers grouped In command / Captains / the rest folded, each with one sentence on what their ship is doing (the
-- CORPS board's own CorpsStatusOf); one picked shows rank and ship, right now, their record, with TALK (CorpsHail) and SERVICE RECORD
-- (the CORPS roster's own file on them).
-- Spec: Notion SIMPLE-UI-1 (4234618ed15b8142a72ed7b25d32a711). Gate: tools/simpleuigate_test.py. ASCII only in every literal.

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(m) if DebugError then DebugError("[AICHAT][SIMPLE] " .. tostring(m)) end end

A.SIMPLE_UI = A.SIMPLE_UI or { mode = 0 }   -- 0 CLASSIC (the default), 1 SIMPLIFIED
function A.SimpleUIOn() return tonumber(A.SIMPLE_UI.mode) == 1 end
A.SIMPLE_TABS = { "TODAY", "PEOPLE", "REALMS", "FLEET", "SETTINGS" }   -- REALMS: Classic has its own WORLD tab (house rules)
A.SIMPLE_ROUTE = {}   -- every Simplified tab has its own screen now (P3 REALMS, P4 PEOPLE); FLEET and SETTINGS are the Classic ones
A.SIMPLE_ALSO = { DOSSIER = "REALMS", CORPS = "PEOPLE" }   -- a Classic board a Simplified screen opens (FULL RECORD, SERVICE RECORD, OPEN), lit as its tab
A.SIMPLE_BADGE = { PEOPLE = "CORPS", REALMS = "DOSSIER" }   -- 864 (live 862: PEOPLE lost its count): the Classic tab whose badge a Simplified tab shows
A.SIMPLE_ICON = { TODAY = "aic_tab_inbox", PEOPLE = "aic_tab_corps", REALMS = "aic_tab_dossier" }

local KIND_TITLE = {
    CONFIRM = "Confirm an appointment", ACTING = "An officer is acting above their rank", VACANCY = "A post stands empty",
    POSTING = "A posting waits for you", PROMOTION = "A promotion waits for you", MISSING = "One of your officers is missing",
    SECURITY = "A security matter", CAREER = "A career decision waits for you",
}
local function firstSentence(t)
    t = tostring(t or ""):gsub("%s+", " ")
    return t:match("^(.-[%.!%?])%s") or t
end
-- 859 (live 858: a SITREP has no early sentence break, so the whole report showed): a report's own plain line - its REMARKS when it
-- has them - in one sentence, never longer than `max` characters
local function plainLine(t, max)
    t = tostring(t or ""):gsub("%s+", " ")
    local r = t:match("REMARKS:%s*(.+)$")
    local s = firstSentence(r or t)
    max = tonumber(max) or 160
    if #s > max then s = s:sub(1, max - 3):gsub("%s+%S*$", "") .. "..." end
    return s
end
A.SimplePlainLine = plainLine

-- pure: the Orders of the Day as at most `max` cards (most urgent first, as CorpsOrders sorts them) -> cards, how many more wait
function A.SimpleNeeds(orders, max)
    max = tonumber(max) or 3
    local cards, n = {}, 0
    for _, o in ipairs(type(orders) == "table" and orders or {}) do
        if type(o) == "table" and o.kind then
            n = n + 1
            if #cards < max then
                local seat
                for _, a in ipairs(type(o.act) == "table" and o.act or {}) do if a.act == "select" then seat = a.arg end end
                cards[#cards + 1] = { title = KIND_TITLE[o.kind] or "A decision waits for you", line = firstSentence(o.text),
                                      seat = seat or o.billet, kind = o.kind, urgent = (o.color == "bad") or nil }
            end
        end
    end
    return cards, n - #cards
end

-- pure (860 GOV-COMMISSION-1): a governor's ship order waiting for your word (Gemini's A.GovShipOrders rows, state "proposed")
-- -> cards first in NEEDS YOU, at most `max`; you answer in conversation, so the card says so and has no button
function A.SimpleGovAsks(rows, max)
    max = tonumber(max) or 2
    local cards = {}
    for _, o in ipairs(type(rows) == "table" and rows or {}) do
        if type(o) == "table" and o.state == "proposed" and #cards < max then
            local cr = tostring(math.floor(tonumber(o.price) or 0)):reverse():gsub("(%d%d%d)", "%1,"):reverse()
            cr = (cr:sub(1, 1) == ",") and cr:sub(2) or cr
            cards[#cards + 1] = { title = "A governor asks to order a warship", kind = "govship", noOpen = true,
                line = "Governor " .. tostring(o.gov) .. " proposes a " .. tostring(o.ship) .. " from " .. tostring(o.yard) .. " for "
                    .. cr .. " Cr. Tell them yes or no when you next speak." }
        end
    end
    return cards
end

-- pure: the newest reports (not the ones that need a decision - those are cards) -> { { ago, text } }, newest first, at most `max`
function A.SimpleSince(items, nowS, timeAgo, max)
    max = tonumber(max) or 3
    local l = {}
    for _, it in pairs(type(items) == "table" and items or {}) do
        if type(it) == "table" and it.k ~= "NEEDS YOU" and tonumber(it.t) then l[#l + 1] = it end
    end
    table.sort(l, function(a, b) return (tonumber(a.i) or 0) > (tonumber(b.i) or 0) end)
    local out = {}
    for i = 1, math.min(max, #l) do
        local it = l[i]
        local body = plainLine(it.b, 160)
        local who = tostring(it.se or "")
        local text = (body ~= "") and ((who ~= "" and (who .. ": ") or "") .. body) or tostring(it.ti or "")
        local h = math.max(0, ((tonumber(nowS) or 0) - tonumber(it.t)) / 3600)
        out[#out + 1] = { ago = (timeAgo and timeAgo(h)) or (math.floor(h) .. " h ago"), text = text }
    end
    return out
end

-- pure: where you stand, in words, from the Dossier's own list (the game's bands since 857) -> "2 allies - 4 against you"
function A.SimpleStanding(facs)
    -- 859 (live 858 '6 against you - 4 hostile' counted the hostile twice): three groups that do not overlap
    local allies, cold, hostile = 0, 0, 0
    for _, f in ipairs(type(facs) == "table" and facs or {}) do
        if type(f) == "table" then
            if f.word == "ALLIED" then allies = allies + 1
            elseif f.word == "UNFRIENDLY" then cold = cold + 1
            elseif f.word == "HOSTILE" then hostile = hostile + 1 end
        end
    end
    local parts = { allies .. ((allies == 1) and " ally" or " allies") }
    if cold > 0 then parts[#parts + 1] = cold .. " unfriendly" end
    if hostile > 0 then parts[#parts + 1] = hostile .. " hostile" end
    return table.concat(parts, " - ")
end

-- pure: up to `max` of your own officers you spoke with most recently (the contact index, newest last) -> { { name, seed, post } }
function A.SimpleTalkTo(index, officers, max)
    max = tonumber(max) or 3
    local byTok = {}
    for _, o in ipairs(type(officers) == "table" and officers or {}) do
        if type(o) == "table" and o.token then byTok[tostring(o.token)] = o end
    end
    local out, seen = {}, {}
    local idx = type(index) == "table" and index or {}
    for i = #idx, 1, -1 do
        local e = idx[i]
        local o = type(e) == "table" and byTok[tostring(e.tk or "")]
        if o and not seen[o.token] and o.seed then
            seen[o.token] = true
            out[#out + 1] = { name = tostring(o.name or e.tg or "?"), seed = tostring(o.seed), post = tostring(o.ship or o.shipName or "") }
            if #out >= max then break end
        end
    end
    return out
end

-- pure (887): the enemies near your people (the tracker's hostiles, the same rows as the FLEET board's ENEMY SITUATION) -> words,
-- and whether they are in your own sector. Two officers seeing the same group count it once (the largest sighting per sector).
function A.SimpleThreats(hostiles, here)
    local per = {}
    for _, h in ipairs(type(hostiles) == "table" and hostiles or {}) do
        local n = type(h) == "table" and tonumber(h.n) or nil
        if n and n > 0 then
            local sec = tostring(h.sector or "")
            per[sec] = math.max(per[sec] or 0, math.floor(n))
        end
    end
    local nHere = (here and here ~= "") and per[here] or nil
    if nHere then return nHere .. ((nHere == 1) and " enemy ship" or " enemy ships") .. " here in " .. here, true end
    local secs = 0
    for _ in pairs(per) do secs = secs + 1 end
    if secs > 0 then return "Enemies seen near your people in " .. secs .. ((secs == 1) and " sector" or " sectors"), false end
    return "None seen near your people", false
end

-- the hub's TODAY badge: what waits on you (the Orders of the Day) - the same count as the HUD's line
function A.SimpleTodayBadge()
    local ok, b = pcall(function() return A.HubBadgesRead and A.HubBadgesRead() end)
    local c = ok and type(b) == "table" and b.CORPS
    return c
end

local C = {
    amber = { r = 245, g = 165, b = 36, a = 100 }, cyan = { r = 79, g = 195, b = 255, a = 100 }, red = { r = 240, g = 106, b = 106, a = 100 },
    panel = { r = 7, g = 17, b = 29, a = 100 }, card = { r = 12, g = 27, b = 43, a = 100 }, track = { r = 15, g = 45, b = 74, a = 100 },
    value = { r = 232, g = 238, b = 246, a = 100 }, label = { r = 154, g = 169, b = 188, a = 100 }, dim = { r = 111, g = 129, b = 153, a = 100 },
    clear = { r = 0, g = 0, b = 0, a = 0 },
}

-- CLAUDE 932 TRADE-PROFIT-1 (SIMPLE-UI-1): the week's earnings in one line, from A.ProfitSummary - nil when off, not ready or
-- nothing traded (never a zeroed line). sum -> "+12,400 Cr this week - most from Mercury Vanguard"
function A.SimpleEarnings(sum, on)
    if on == false or type(sum) ~= "table" or sum.available ~= true then return nil end
    local total, best, any = 0, nil, false
    for _, v in ipairs(sum.objects or {}) do
        local wk = type(v) == "table" and v.week or nil
        if type(wk) == "table" and ((tonumber(wk.income) or 0) ~= 0 or (tonumber(wk.spend) or 0) ~= 0) then
            any = true
            local p = tonumber(wk.profit) or 0
            total = total + p
            if p > 0 and (not best or p > best.p) then best = { p = p, name = tostring((v.name ~= nil and v.name ~= "") and v.name or v.id or "") } end
        end
    end
    if not any then return nil end
    total = math.floor(total)
    local t = tostring(math.abs(total)):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    local line = ((total > 0) and "+" or ((total < 0) and "-" or "")) .. t .. " Cr this week"
    if best and best.name ~= "" then line = line .. " - most from " .. best.name end
    return line
end

-- CLAUDE 942 WORKFORCE-MIGRATION-1 (SIMPLE-UI-1): how the sector you are in is doing for workers, in words (GOVERNMENT has the
-- figures). view = A.WorkforceSector(here); nil when off, not available or no sector - the line hides.
local SIMPLE_BAND = { thriving = "Thriving", steady = "Steady", strained = "Strained", bleeding = "Emptying" }
function A.SimpleWorkers(view, here)
    if type(view) ~= "table" or view.available ~= true or not here or here == "" then return nil end
    local band = SIMPLE_BAND[tostring(view.band or "")] or "Steady"
    local why = {}
    if view.war then why[#why + 1] = "war" end
    if view.plague then why[#why + 1] = "plague" end
    if (tonumber(view.hostiles) or 0) > 0 then why[#why + 1] = "hostile ships" end
    local line = band .. " in " .. tostring(here)
    if #why > 0 then
        local list = (#why == 1) and why[1] or (table.concat(why, ", ", 1, #why - 1) .. " and " .. why[#why])
        line = line .. ": " .. list .. ((#why == 1) and " drives" or " drive") .. " people away"
    end
    return line .. "."
end

local function draw(frame, x, y, w, h)
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local Helper = rawget(_G, "Helper")
    local SX = Helper.scaleX
    local asc = K.ascii or function(t) return tostring(t) end
    local function act(fn) return function() local ok, e = pcall(fn); if not ok then log("action failed: " .. tostring(e)) end; hub.refresh() end end
    local function tbl(cols, props)
        props.tabOrder = K.nextTab()
        props.highlightMode = "off"
        props.backgroundID, props.backgroundColor = "solid", C.panel
        return frame:addTable(cols, props)
    end
    local function text(t, s, col, fs, extra)
        local r = t:addRow(true, { bgColor = (extra and extra.bg) or C.clear })
        local p = { color = col or C.value, fontsize = fs or K.font(9), wordwrap = true }
        r[1]:setColSpan(t.cols or 1):createText(asc(s), p)
        return r
    end
    local function button(cell, label, primary, fn)
        cell:createButton({ active = true, bgColor = primary and C.track or C.panel, highlightColor = C.track })
            :setText(asc(label), { halign = "center", color = primary and C.cyan or C.label, fontsize = K.font(8) })
        cell.handlers.onClick = act(fn)
    end

    local gap = SX(32)
    local lw = math.floor((w - gap) * 0.64)
    local rw = w - gap - lw

    -- ================================================================ LEFT: TODAY - what needs you, what changed
    local lt = tbl(2, { x = x, y = y, width = lw, maxVisibleHeight = h })
    lt.cols = 2
    lt:setColWidthPercent(1, 78)
    local bar = A.HubBarRead and select(2, pcall(A.HubBarRead)) or nil
    local where = type(bar) == "table" and type(bar.who) == "table" and bar.who[3] and bar.who[3].text or nil
    text(lt, "TODAY", C.value, K.font(16))
    if where then text(lt, tostring(where), C.label, K.font(9)) end
    text(lt, " ", C.clear, K.font(4))

    local orders = {}
    pcall(function()
        if type(A._corps) == "table" and A.CorpsOrders then
            orders = A.CorpsOrders(A._corps, A._corpsOfficers or {}, { day = (A.GameDay and A.GameDay()) or 0, registry = A._rankRegistry,
                honours = A._honours, mia = A._mia, poi = A._ciPoi, reviews = A._corps.review, career = A._career }) or {}
        end
    end)
    local govRows = nil
    if A.GovShipOrders then local okG, rows = pcall(A.GovShipOrders, "player"); govRows = okG and rows or nil end
    local govCards = A.SimpleGovAsks(govRows, 2)
    local cards, more = A.SimpleNeeds(orders, 3 - #govCards)
    for i = #govCards, 1, -1 do table.insert(cards, 1, govCards[i]) end
    text(lt, "NEEDS YOU", (#cards > 0) and C.amber or C.label, K.font(8))
    if #cards == 0 then
        text(lt, "Nothing needs you right now.", C.label, K.font(10))
    end
    for _, cd in ipairs(cards) do
        local r1 = lt:addRow(true, { bgColor = C.card })
        r1[1]:createText(asc(cd.title), { color = cd.urgent and C.red or C.value, fontsize = K.font(11), wordwrap = true })
        if not cd.noOpen then button(r1[2], "OPEN", true, function()
            local cu = A._corpsUI
            if type(cu) == "table" and cd.seat then cu.sel, cu.pend, cu.msg = cd.seat, nil, nil end
            hub.tab = "CORPS"
            log("TODAY card " .. tostring(cd.kind) .. " -> PEOPLE (seat " .. tostring(cd.seat) .. ")")
        end) end
        local r2 = lt:addRow(true, { bgColor = C.card })
        r2[1]:setColSpan(2):createText(asc(cd.line), { color = C.label, fontsize = K.font(9), wordwrap = true })
        text(lt, " ", C.clear, K.font(3))
    end
    if more > 0 then
        local r = lt:addRow(true, { bgColor = C.clear })
        button(r[1], more .. ((more == 1) and " more can wait - see PEOPLE" or " more can wait - see PEOPLE"), false, function() hub.tab = "CORPS" end)
    end

    text(lt, " ", C.clear, K.font(4))
    text(lt, "SINCE YOU LAST LOOKED", C.label, K.font(8))
    local since = {}
    pcall(function()
        local st = A._inbox
        local nowS = (A.GameSeconds and A.GameSeconds()) or 0
        if type(st) == "table" and st.ready then since = A.SimpleSince(st.items, nowS, A.TimeAgo, 3) end
    end)
    if #since == 0 then text(lt, "Nothing new.", C.label, K.font(9)) end
    for _, s in ipairs(since) do
        local r = lt:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(2):createText(asc(s.ago .. "   " .. s.text), { color = C.value, fontsize = K.font(9), wordwrap = true })
    end

    -- ================================================================ RIGHT: your situation, who to talk to
    local rt = tbl(2, { x = x + lw + gap, y = y, width = rw, maxVisibleHeight = h })
    rt.cols = 2
    rt:setColWidthPercent(1, 34)
    text(rt, "YOUR SITUATION", C.label, K.font(8))
    local function kv(k, v, col)
        local r = rt:addRow(true, { bgColor = C.card })
        r[1]:createText(asc(k), { color = C.dim, fontsize = K.font(8) })
        r[2]:createText(asc(v), { color = col or C.value, fontsize = K.font(9), wordwrap = true })
    end
    local here = where and (tostring(where):match(".*%s%-%s(.+)$") or tostring(where)) or nil   -- the date has dashes too: the last " - "
    local you = A.PowerReadYou and select(2, pcall(A.PowerReadYou)) or nil
    if type(you) == "table" and tonumber(you.war) then kv("Fleet", math.floor(you.war) .. ((you.war == 1) and " warship" or " warships")) end
    -- 887 (Ken, comparing the screens with the design): what the fleet is doing, and the enemies near your people
    local doing = A.SimpleFleetSummary(A._corpsOfficers)
    if doing then kv("Doing", doing) end
    local thr, near = A.SimpleThreats(type(A._tracker) == "table" and A._tracker.hostiles or nil, here)
    kv("Threats", thr, near and C.amber or nil)
    local okF, facs = pcall(function() return A.HubFactions and A.HubFactions() end)
    if okF and type(facs) == "table" and #facs > 0 then kv("Standing", A.SimpleStanding(facs)) end
    -- CLAUDE 932 TRADE-PROFIT-1: what your ships and stations earned (TRADE board has the detail)
    local okE, earn = pcall(function()
        local on = true
        if A.ProfitEnabled then on = (A.ProfitEnabled() ~= false) end
        return A.SimpleEarnings(A.ProfitSummary and A.ProfitSummary() or nil, on)
    end)
    if okE and earn then kv("Earnings", earn, (earn:sub(1, 1) == "-") and C.amber or nil) end
    if here then kv("Where", here) end
    -- CLAUDE 946 LAWS-1: what you have banned (GOVERNMENT > THE LAW has the detail)
    if A.LawsView then
        local okL, lv = pcall(A.LawsView, "player")
        local ll = okL and A.SimpleLawsLine(lv, 3) or nil
        if ll then kv("Your laws", ll) end
    end
    -- CLAUDE 942 WORKFORCE-MIGRATION-1: whether people settle here (GOVERNMENT > A PLACE YOU HOLD has the detail)
    if here and A.WorkforceSector then
        local okW, wv = pcall(A.WorkforceSector, here)
        local wl = okW and A.SimpleWorkers(wv, here) or nil
        if wl then kv("Workers", wl, (wl:find("^Strained") or wl:find("^Emptying")) and C.amber or nil) end
    end

    text(rt, " ", C.clear, K.font(4))
    text(rt, "TALK TO", C.label, K.font(8))
    local talk = A.SimpleTalkTo(A._initIndex, A._corpsOfficers, 3)
    if #talk == 0 then text(rt, "Your officers are on PEOPLE.", C.label, K.font(9)) end
    for _, p in ipairs(talk) do
        local r = rt:addRow(true, { bgColor = C.clear })
        button(r[1], p.name, false, function()
            local ok, why = A.CorpsHail and A.CorpsHail(p.seed, p.name)
            if not ok then log("TALK TO " .. tostring(p.name) .. " not hailed: " .. tostring(why)) end
        end)
        r[2]:createText(asc(p.post), { color = C.dim, fontsize = K.font(8) })
    end
end

-- ================================================================ P3 REALMS
-- the stance word -> what it means for you, in the game's own terms (no numbers on this screen)
A.SIMPLE_STANCE = {
    ALLIED = "They stand with you.",
    FRIENDLY = "They welcome your ships and your trade.",
    NEUTRAL = "They deal with you, but owe you nothing.",
    UNFRIENDLY = "They want nothing to do with you - it could come to shooting.",
    HOSTILE = "Their warships will fire on yours.",
}
-- pure: the realms you know (DosRealms' met list: id, name, word) -> on your side, against you, everyone else (each in the given order)
function A.SimpleRealmGroups(met)
    local side, against, rest = {}, {}, {}
    for _, r in ipairs(type(met) == "table" and met or {}) do
        if type(r) == "table" and r.id then
            local wd = tostring(r.word or "")
            if wd == "ALLIED" or wd == "FRIENDLY" then side[#side + 1] = r
            elseif wd == "UNFRIENDLY" or wd == "HOSTILE" then against[#against + 1] = r
            else rest[#rest + 1] = r end
        end
    end
    return side, against, rest
end

-- pure (887, SPEC-ALLY-DEFENCE-1's Simplified presence): the newest call to arms between you and this realm, from the allied
-- defence history (Gemini's A.AllyDefHistory, newest first) -> one sentence | nil. Their help to you, or yours to them.
local AID_THEIRS = {
    dispatched = function(e) return "They sent " .. e.sent .. ((e.sent == 1) and " warship" or " warships") .. " to your defence in " .. e.sec .. "." end,
    unable = function(e) return "They were called to your defence in " .. e.sec .. " but could send no ship." end,
    council_referred = function(e) return "They were asked to defend you in " .. e.sec .. ", but they are not at war with the attacker." end,
}
local AID_YOURS = {
    honoured = function(e) return "You came to their defence in " .. e.sec .. "." end,
    declined = function(e) return "You refused their call for help in " .. e.sec .. "." end,
    unanswered = function(e) return "Their call for help in " .. e.sec .. " went unanswered." end,
    lost_unprotected = function(e) return "They called for your help in " .. e.sec .. " and lost what was attacked." end,
    withdrawn = function(e) return "They called for your help in " .. e.sec .. ", then the danger passed." end,
}
-- CLAUDE 939 WAR-LEDGER-1 (SIMPLE-UI-1): how a realm's wars are going, in words (this screen shows no numbers) - from the same
-- A.WarLedgers rows INFLUENCE > THE LEDGER reads. A war with no recorded loss yet says nothing; nil hides the fact.
function A.SimpleWarCost(list, id, nameOf, max)
    if type(list) ~= "table" or not id or id == "" then return nil end
    local function score(side) return tonumber(type(side) == "table" and side.score) or 0 end
    local nameFn = nameOf or function(f) return (A.FactionName and A.FactionName(f)) or tostring(f) end
    local lines, extra = {}, 0
    for _, w in ipairs(list) do
        if type(w) == "table" and (w.facA == id or w.facB == id) then
            local mine, theirs, foe
            if w.facA == id then mine, theirs, foe = score(w.a), score(w.b), w.facB else mine, theirs, foe = score(w.b), score(w.a), w.facA end
            if mine + theirs > 0 then
                if #lines >= (tonumber(max) or 2) then extra = extra + 1
                else
                    local who = (foe == "player") and "you" or tostring(nameFn(foe))
                    if mine >= theirs * 1.5 then lines[#lines + 1] = "They are bleeding in their war with " .. who .. "."
                    elseif theirs >= mine * 1.5 then lines[#lines + 1] = "They are winning their war with " .. who .. "."
                    else lines[#lines + 1] = "Their war with " .. who .. " is evenly fought." end
                end
            end
        end
    end
    if #lines == 0 then return nil end
    if extra > 0 then lines[#lines + 1] = (extra == 1) and "They are fighting on one more front." or ("They are fighting on " .. extra .. " more fronts.") end
    return table.concat(lines, " ")
end

function A.SimpleAidLine(hist, id)
    if not id then return nil end
    for _, h in ipairs(type(hist) == "table" and hist or {}) do
        if type(h) == "table" then
            local e = { sent = math.floor(tonumber(h.sent) or 0), sec = (tostring(h.sector or "") ~= "") and tostring(h.sector) or "their space" }
            local f
            if h.role == "ai_partner" and h.victimFac == "player" and h.allyFac == id then f = AID_THEIRS[tostring(h.kind)]
            elseif h.role == "player_protector" and h.victimFac == id then f = AID_YOURS[tostring(h.kind)] end
            if f then return f(e) end
        end
    end
    return nil
end

local sui = A._simpleUI or {}
A._simpleUI = sui

local function drawRealms(frame, x, y, w, h)
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local Helper = rawget(_G, "Helper")
    local SX = Helper.scaleX
    local asc = K.ascii or function(t) return tostring(t) end
    local function act(fn) return function() local ok, e = pcall(fn); if not ok then log("action failed: " .. tostring(e)) end; hub.refresh() end end
    local function tbl(cols, props)
        props.tabOrder = K.nextTab()
        props.highlightMode = "off"
        props.backgroundID, props.backgroundColor = "solid", C.panel
        return frame:addTable(cols, props)
    end
    local function text(t, s, col, fs)
        local r = t:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(t.cols or 1):createText(asc(s), { color = col or C.value, fontsize = fs or K.font(9), wordwrap = true })
        return r
    end
    local function button(cell, label, primary, fn)
        cell:createButton({ active = true, bgColor = primary and C.track or C.panel, highlightColor = C.track })
            :setText(asc(label), { halign = "center", color = primary and C.cyan or C.label, fontsize = K.font(8) })
        cell.handlers.onClick = act(fn)
    end
    local WORDCOL = { ALLIED = C.cyan, FRIENDLY = C.cyan, NEUTRAL = C.label, UNFRIENDLY = C.amber, HOSTILE = C.red }

    local facs
    pcall(function() facs = A.HubFactions and A.HubFactions() end)
    local known = (type(IsFactionKnown) == "function") and function(id) local ok, k = pcall(IsFactionKnown, id); return ok and k == true end or nil
    local met = {}
    if A.DosRealms then local ok, m = pcall(A.DosRealms, facs, known); if ok and type(m) == "table" then met = m end end
    local side, against, rest = A.SimpleRealmGroups(met)
    local cur
    for _, r in ipairs(met) do if r.id == sui.realm then cur = r end end
    if not cur then cur = side[1] or against[1] or rest[1]; sui.realm = cur and cur.id or nil end

    local gap = SX(32)
    local lw = math.floor((w - gap) * 0.42)
    local rw = w - gap - lw

    -- ================================================================ LEFT: the biggest story, then the realms in three groups
    local lt = tbl(2, { x = x, y = y, width = lw, maxVisibleHeight = h })
    lt.cols = 2
    lt:setColWidthPercent(1, 64)
    text(lt, "REALMS", C.value, K.font(16))
    local stories = {}
    if A.StoryList then local ok, l = pcall(A.StoryList); if ok and type(l) == "table" then stories = l end end
    local top = nil
    for _, s in ipairs(stories) do if not s.ended then top = s; break end end
    if top then
        text(lt, "THE BIG STORY", C.label, K.font(8))
        local r = lt:addRow(true, { bgColor = C.card })
        r[1]:setColSpan(2):createText(asc(tostring(top.name) .. " - " .. tostring(top.realms)), { color = C.value, fontsize = K.font(10), wordwrap = true })
        local r2 = lt:addRow(true, { bgColor = C.card })
        r2[1]:setColSpan(2):createText(asc(string.upper(tostring(top.chap)) .. (top.touches and " - it touches you" or "")),
            { color = top.touches and C.amber or C.dim, fontsize = K.font(8) })
        text(lt, " ", C.clear, K.font(4))
    end
    if #met == 0 then text(lt, "You know of no other realm yet.", C.label, K.font(10)) end
    local function group(title, list)
        if #list == 0 then return end
        text(lt, title, C.label, K.font(8))
        for _, r in ipairs(list) do
            local on = cur and r.id == cur.id
            local row = lt:addRow(true, { bgColor = on and C.card or C.clear })
            row[1]:createButton({ active = true, bgColor = on and C.track or C.panel, highlightColor = C.track })
                :setText(asc(r.name), { halign = "left", color = C.value, fontsize = K.font(9) })
            row[1].handlers.onClick = act(function() sui.realm = r.id end)
            row[2]:createText(asc(tostring(r.word or "")), { color = WORDCOL[r.word] or C.label, fontsize = K.font(8), halign = "right" })
        end
        text(lt, " ", C.clear, K.font(3))
    end
    group("ON YOUR SIDE", side)
    group("AGAINST YOU", against)
    group("EVERYONE ELSE", rest)
    if hub.keepScroll then hub.keepScroll("simple_realms", lt) end

    -- ================================================================ RIGHT: the realm picked
    local rt = tbl(3, { x = x + lw + gap, y = y, width = rw, maxVisibleHeight = h })
    rt.cols = 3
    if not cur then
        text(rt, "Pick a realm on the left.", C.label, K.font(10))
        return
    end
    local hr = rt:addRow(true, { bgColor = C.card })
    hr[1]:setColSpan(2):createText(asc(cur.name), { color = C.value, fontsize = K.font(13), wordwrap = true })
    hr[3]:createText(asc(tostring(cur.word or "")), { color = WORDCOL[cur.word] or C.label, fontsize = K.font(10), halign = "right" })
    local mean = A.SIMPLE_STANCE[tostring(cur.word or "")]
    if mean then text(rt, mean, WORDCOL[cur.word] or C.value, K.font(10)) end
    text(rt, " ", C.clear, K.font(4))
    local function fact(title, s)
        if not s or s == "" then return end   -- rule 3: a missing fact hides its line
        text(rt, title, C.label, K.font(8))
        text(rt, s, C.value, K.font(9))
        text(rt, " ", C.clear, K.font(3))
    end
    -- what they think of you: their people's mood (DOSSIER's own line)
    if A.DosPeopleMood and A.CommanderStanding then
        local okM, mood = pcall(function() return A.DosPeopleMood(cur.id, A.CommanderStanding(cur.id), A.CrownOutshone and A.CrownOutshone(cur.id) ~= nil) end)
        if okM then fact("WHAT THEY THINK OF YOU", mood) end
    end
    if A.DemandDossierLine then local okD, dl = pcall(A.DemandDossierLine, cur.id); if okD then fact("WHAT THEY WANT FROM YOU", dl) end end
    if A.AllyDefHistory then local okA, hl = pcall(A.AllyDefHistory); if okA then fact("THE LAST CALL TO ARMS", A.SimpleAidLine(hl, cur.id)) end end
    -- CLAUDE 939 WAR-LEDGER-1: how their wars are going (INFLUENCE > THE LEDGER has the figures)
    if A.WarLedgers then local okW, wl = pcall(A.WarLedgers); if okW then fact("HOW THEIR WARS ARE GOING", A.SimpleWarCost(wl, cur.id)) end end
    -- what they are doing: their council's last sitting on record (DOSSIER's own line)
    do
        local book = (A._infBook and A._infBook.book) or {}
        local t0 = 0; pcall(function() t0 = (GetCurTime and tonumber(GetCurTime())) or 0 end)
        local last
        if A.InfBoardRecord then
            local okR, recs = pcall(A.InfBoardRecord, book, cur.id, t0, tonumber(A.STRAT_OFFER_TTL) or 86400, nil, 12)
            if okR and type(recs) == "table" then for _, e in ipairs(recs) do if e.fac == cur.id then last = e; break end end end
        end
        if A.DosCouncilLine then
            local own = A.DosOwnSittings and A.DosOwnSittings(book, cur.id) or nil
            local okC, cl = pcall(A.DosCouncilLine, last, own, t0, A.InfluenceAgo)
            if okC then fact("WHAT THEIR COUNCIL DID", cl) end
        end
    end
    -- CLAUDE SECTOR-ROLES-1 (918, SIMPLE-UI-1): where they are hard pressed - critical and contested sectors you know of;
    -- the line hides (rule 3) when the census has none or knows nothing
    if A.SectorRoles then
        local okS, sv = pcall(A.SectorRoles, cur.id)
        if okS and type(sv) == "table" and sv.available == true then
            local parts = {}
            if #(sv.critical or {}) > 0 then parts[#parts + 1] = "Critical: " .. table.concat(sv.critical, ", ", 1, math.min(3, #sv.critical)) .. "." end
            if #(sv.contested or {}) > 0 then parts[#parts + 1] = "Contested: " .. table.concat(sv.contested, ", ", 1, math.min(3, #sv.contested)) .. "." end
            fact("WHERE THEY ARE HARD PRESSED", table.concat(parts, " "))
        end
    end
    local rep = cur.rep or (A.RealmRepName and A.RealmRepName(cur.id)) or nil
    fact("WHO SPEAKS FOR THEM", rep and (cur.rep and (rep .. " - you have spoken before.") or (rep .. " - you have not spoken yet.")) or "Nobody there speaks for them.")
    local br = rt:addRow(true, { bgColor = C.clear })
    if rep and A.DossierHail then
        button(br[1], "TALK", true, function() A.DossierHail(cur.id, rep) end)
    end
    if rep and A.DossierNegotiate and rawget(_G, "AIC_NegOpen") then
        button(br[2], "MAKE AN OFFER", false, function() A.DossierNegotiate(cur.id, rep) end)
    end
    button(br[3], "FULL RECORD", false, function()
        if type(A._dosUI) == "table" then A._dosUI.sel = cur.id end
        hub.tab = "DOSSIER"
        log("REALMS full record -> DOSSIER (" .. tostring(cur.id) .. ")")
    end)
end

-- ================================================================ P4 PEOPLE
-- pure: the officer roster -> in command (a force under them), captains (an M/L/XL hull), the rest (small craft, crew); the adrift
-- (spacesuit) stay in the list where they served, their sentence says so
function A.SimplePeopleGroups(officers)
    local cmd, capt, rest = {}, {}, {}
    for _, o in ipairs(type(officers) == "table" and officers or {}) do
        if type(o) == "table" and o.token and tostring(o.name or "") ~= "" then
            local f = type(o.force) == "table" and o.force or nil
            local under = f and ((tonumber(f.s) or 0) + (tonumber(f.m) or 0) + (tonumber(f.l) or 0) + (tonumber(f.xl) or 0)) or (tonumber(o.subs) or 0)
            local cls = tostring(o.nativeClass or o.cls or "")
            if under > 0 then cmd[#cmd + 1] = o
            elseif cls == "M" or cls == "L" or cls == "XL" then capt[#capt + 1] = o
            else rest[#rest + 1] = o end
        end
    end
    local byName = function(a, b) return tostring(a.name) < tostring(b.name) end
    table.sort(cmd, byName); table.sort(capt, byName); table.sort(rest, byName)
    return cmd, capt, rest
end
-- pure: one sentence on what an officer is doing right now
function A.SimpleDoing(o)
    if type(o) ~= "table" then return "" end
    if o.spacesuit then return "Adrift in a spacesuit" .. ((tostring(o.sector or "") ~= "") and (" - " .. tostring(o.sector)) or "") end
    local st = A.CorpsStatusOf and A.CorpsStatusOf(o)
    return (type(st) == "table" and st.text) or ""
end
-- pure: "kills:wingkills:battles:minutes" -> a plain line, or nil when there is nothing to say
function A.SimpleRecordLine(vet)
    local k, wk, b = tostring(vet or ""):match("^(%d+):(%d+):(%d+)")
    k, wk, b = tonumber(k), tonumber(wk), tonumber(b)
    if not k or (k == 0 and (b or 0) == 0) then return nil end
    return k .. ((k == 1) and " kill" or " kills") .. ((wk and wk > 0) and (", " .. wk .. " by the ships under them") or "")
        .. " in " .. (b or 0) .. (((b or 0) == 1) and " battle" or " battles") .. "."
end

-- 887: loyalty (LoyaltyOf's word) in a plain sentence
A.SIMPLE_LOYAL = { LOYAL = "Loyal to you.", STEADY = "Steady - they do the job.", DISAFFECTED = "Disaffected - they resent you.",
    HOSTILE = "Turned against you." }
A.SIMPLE_ORDER_START = "New orders: "
-- pure (887): their character - the roster's trait words, then the manner on their file -> one line | nil when nothing is known
function A.SimpleWayLine(traits, persona)
    local w = {}
    for _, t in ipairs(type(traits) == "table" and traits or {}) do
        if type(t) == "table" and not t.unknown and tostring(t.v or "") ~= "" then w[#w + 1] = tostring(t.v):lower() end
    end
    local line = ""
    if #w > 0 then
        local last = table.remove(w)
        line = ((#w > 0) and (table.concat(w, ", ") .. " and " .. last) or last)
        line = line:gsub("^%l", string.upper) .. "."
    end
    local p = (type(persona) == "string") and persona:gsub("^%s+", ""):gsub("%s+$", "") or ""
    if p ~= "" then
        p = p:gsub("^%l", string.upper)
        if not p:find("[%.!%?]$") then p = p .. "." end
        line = (line ~= "") and (line .. " " .. p) or p
    end
    return (line ~= "") and line or nil
end

local function drawPeople(frame, x, y, w, h)
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local Helper = rawget(_G, "Helper")
    local SX = Helper.scaleX
    local asc = K.ascii or function(t) return tostring(t) end
    local function act(fn) return function() local ok, e = pcall(fn); if not ok then log("action failed: " .. tostring(e)) end; hub.refresh() end end
    local function tbl(cols, props)
        props.tabOrder = K.nextTab()
        props.highlightMode = "off"
        props.backgroundID, props.backgroundColor = "solid", C.panel
        return frame:addTable(cols, props)
    end
    local function text(t, s, col, fs)
        local r = t:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(t.cols or 1):createText(asc(s), { color = col or C.value, fontsize = fs or K.font(9), wordwrap = true })
        return r
    end
    local function button(cell, label, primary, fn)
        cell:createButton({ active = true, bgColor = primary and C.track or C.panel, highlightColor = C.track })
            :setText(asc(label), { halign = "center", color = primary and C.cyan or C.label, fontsize = K.font(8) })
        cell.handlers.onClick = act(fn)
    end
    local officers = A._corpsOfficers or {}
    local cmd, capt, rest = A.SimplePeopleGroups(officers)
    local cur
    for _, o in ipairs(officers) do if type(o) == "table" and o.token == sui.officer then cur = o end end
    if not cur then cur = cmd[1] or capt[1] or rest[1]; sui.officer = cur and cur.token or nil end

    local gap = SX(32)
    local lw = math.floor((w - gap) * 0.52)
    local rw = w - gap - lw

    -- ================================================================ LEFT: your officers, grouped, one sentence each
    local lt = tbl(2, { x = x, y = y, width = lw, maxVisibleHeight = h })
    lt.cols = 2
    lt:setColWidthPercent(1, 36)
    text(lt, "PEOPLE", C.value, K.font(16))
    if #officers == 0 then text(lt, "Your officers are still being counted.", C.label, K.font(10)) end
    local function row(o)
        local on = cur and o.token == cur.token
        local r = lt:addRow(true, { bgColor = on and C.card or C.clear })
        r[1]:createButton({ active = true, bgColor = on and C.track or C.panel, highlightColor = C.track })
            :setText(asc(o.name), { halign = "left", color = C.value, fontsize = K.font(9) })
        r[1].handlers.onClick = act(function() sui.officer = o.token end)
        r[2]:createText(asc(A.SimpleDoing(o)), { color = o.spacesuit and C.red or C.label, fontsize = K.font(8), wordwrap = true })
    end
    local function group(title, list)
        if #list == 0 then return end
        text(lt, title, C.label, K.font(8))
        for _, o in ipairs(list) do row(o) end
        text(lt, " ", C.clear, K.font(3))
    end
    group("IN COMMAND", cmd)
    group("CAPTAINS", capt)
    if #rest > 0 then
        local r = lt:addRow(true, { bgColor = C.clear })
        button(r[1], (sui.peopleOpen and "- " or "+ ") .. #rest .. ((#rest == 1) and " more pilot" or " more pilots"), false,
            function() sui.peopleOpen = not sui.peopleOpen end)
        if sui.peopleOpen then for _, o in ipairs(rest) do row(o) end end
    end
    if hub.keepScroll then hub.keepScroll("simple_people", lt) end

    -- ================================================================ RIGHT: the officer picked
    local rt = tbl(3, { x = x + lw + gap, y = y, width = rw, maxVisibleHeight = h })
    rt.cols = 3
    if not cur then text(rt, "Pick an officer on the left.", C.label, K.font(10)); return end
    text(rt, cur.name, C.value, K.font(13))
    local rk, src
    if A.CorpsRankOf then rk, src = A.CorpsRankOf(cur, A._rankRegistry) end
    local title = rk and A.RankN and A.RANK_TITLES and A.RANK_TITLES[A.RankN(rk)] or nil
    local post = title or ((src == "civilian") and "Civilian pilot") or nil   -- the serve mode decides, not the hull alone (CIVIL-CREW-1)
    local ship = tostring(cur.ship or "")
    local small = (src == "ncm" or src == "civilian" or tostring(cur.nativeClass or cur.cls or "") == "S")
    local lead = small and "flying the " or "commanding the "
    if not post then lead = lead:gsub("^%l", string.upper) end
    if post or (ship ~= "" and ship ~= "nil") then
        text(rt, (post or "") .. ((ship ~= "" and ship ~= "nil") and ((post and ", " or "") .. lead .. ship) or ""), C.label, K.font(10))
    end
    text(rt, " ", C.clear, K.font(4))
    local function fact(t, s)
        if not s or s == "" then return end
        text(rt, t, C.label, K.font(8))
        text(rt, s, C.value, K.font(9))
        text(rt, " ", C.clear, K.font(3))
    end
    local doing = A.SimpleDoing(cur)
    if cur.hull and tonumber(cur.hull) and tonumber(cur.hull) < 90 and not doing:find("hull") then doing = doing .. ((doing ~= "") and ", " or "") .. "hull " .. math.floor(cur.hull) .. "%" end
    fact("RIGHT NOW", doing)
    -- 887 (Ken, comparing with the design): toward you and their way, from their own file - the CORPS board's card read
    -- (CorpsReadCard, read only) and its rules (LoyaltyOf, the dossier's; CorpsTraitWords, the roster's)
    local cd = A.CorpsReadCard and select(1, A.CorpsReadCard(cur.token, 60, hub.refresh)) or nil
    if type(cd) == "table" then
        if A.LoyaltyOf then fact("TOWARD YOU", A.SIMPLE_LOYAL[(A.LoyaltyOf(cd))]) end
        fact("THEIR WAY", A.SimpleWayLine(A.CorpsTraitWords and A.CorpsTraitWords(cd.dnd) or nil, cd.persona))
    end
    fact("THEIR RECORD", A.SimpleRecordLine(cur.vet))
    local br = rt:addRow(true, { bgColor = C.clear })
    if not cur.spacesuit and A.CorpsHail then
        button(br[1], "TALK", true, function()
            local ok, why = A.CorpsHail(tostring(cur.seed), cur.name)
            if not ok then log("PEOPLE TALK " .. tostring(cur.name) .. " not hailed: " .. tostring(why)) end
        end)
        -- 887: orders are given in conversation - this opens the same channel with the order started in the box (aic_menu.lua)
        button(br[2], "GIVE AN ORDER", false, function()
            local okT, t0 = pcall(GetCurRealTime)
            A._simpleOrderDraft = { seed = tostring(cur.seed), text = A.SIMPLE_ORDER_START, at = okT and tonumber(t0) or 0 }
            local ok, why = A.CorpsHail(tostring(cur.seed), cur.name)
            if not ok then A._simpleOrderDraft = nil; log("PEOPLE GIVE AN ORDER " .. tostring(cur.name) .. " not hailed: " .. tostring(why)) end
        end)
    end
    button(br[3], "SERVICE RECORD", false, function()
        local cu = A._corpsUI
        if type(cu) == "table" then cu.selOfficer, cu.bview = cur.token, "roster" end
        hub.tab = "CORPS"
        log("PEOPLE service record -> CORPS roster (" .. tostring(cur.name) .. ")")
    end)
end

-- ================================================================ P4b FLEET
-- pure: the officers' ships -> alerts first (in combat, hull under half), then the idle (waiting for orders), then the rest by ship
-- name; each { o, why, col } - why = the alert in words or nil. The adrift (spacesuit) have no ship here.
-- 887 (Ken, comparing the screens: eleven idle ships buried the two in combat): the idle are their own list, folded behind one line.
function A.SimpleFleetRows(officers)
    local alert, rest, idle = {}, {}, {}
    for _, o in ipairs(type(officers) == "table" and officers or {}) do
        if type(o) == "table" and o.token and not o.spacesuit and tostring(o.ship or "") ~= "" then
            local st = A.CorpsStatusOf and A.CorpsStatusOf(o) or {}
            local hull = tonumber(o.hull)
            local why, rank, col
            if st.word == "combat" then why, rank, col = "In combat", 1, "red"
            elseif hull and hull < 50 then why, rank, col = "Hull " .. math.floor(hull) .. "%", 2, "amber"
            elseif o.idle == true then why, rank, col = "Waiting for orders", 3, "amber" end
            local e = { o = o, why = why, col = col, rank = rank or 9 }
            if rank == 3 then idle[#idle + 1] = e elseif why then alert[#alert + 1] = e else rest[#rest + 1] = e end
        end
    end
    local byShip = function(a, b) return tostring(a.o.ship) < tostring(b.o.ship) end
    table.sort(alert, function(a, b) if a.rank ~= b.rank then return a.rank < b.rank end return tostring(a.o.ship) < tostring(b.o.ship) end)
    table.sort(rest, byShip); table.sort(idle, byShip)
    return alert, rest, idle
end
-- pure (887): what the fleet is doing, for TODAY -> "2 in combat - 11 waiting for orders - 10 at work" | nil (no ships counted yet)
function A.SimpleFleetSummary(officers)
    local alert, rest, idle = A.SimpleFleetRows(officers)
    local combat, hurt = 0, 0
    for _, e in ipairs(alert) do if e.rank == 1 then combat = combat + 1 else hurt = hurt + 1 end end
    if combat + hurt + #idle + #rest == 0 then return nil end
    local parts = {}
    if combat > 0 then parts[#parts + 1] = combat .. " in combat" end
    if hurt > 0 then parts[#parts + 1] = hurt .. " badly damaged" end
    if #idle > 0 then parts[#parts + 1] = #idle .. " waiting for orders" end
    if #rest > 0 then parts[#parts + 1] = #rest .. " at work" end
    return table.concat(parts, " - ")
end
A.SIMPLE_ROUTE.FLEET = "SIMPLEFLEET"   -- the strip's FLEET opens the Simplified fleet; FULL FLEET BOARD opens Classic's, lit as FLEET
A.SIMPLE_ALSO.FLEET = "FLEET"

-- CLAUDE 946 SURRENDER-1 (SIMPLE-UI-1): the latest ship that struck its colours to you, in one line (FLEET > ENCOUNTERS > PRIZES
-- TAKEN has the list). view = A.PrizeLogView(n); nil when not ready or no prize yet - the line hides.
-- CLAUDE 946 LAWS-1 (SIMPLE-UI-1): what is banned in your space, in one line (GOVERNMENT > THE LAW has each law and who declared it).
-- view = A.LawsView("player"); nil when not available or nothing is banned - the line hides.
function A.SimpleLawsLine(view, max)
    if type(view) ~= "table" or view.available == false or type(view.laws) ~= "table" then return nil end
    local items = {}
    for _, l in ipairs(view.laws) do
        if type(l) == "table" and l.active ~= false then
            local what = tostring(l.what or "")
            if what == "" then what = (l.kind == "person" and type(l.person) == "table" and tostring(l.person.name or "")) or "" end
            if what == "" then what = (l.kind == "person") and "a wanted person" or "contraband" end
            items[#items + 1] = (l.kind == "person") and (what .. " (wanted)") or what
        end
    end
    if #items == 0 then return nil end
    max = tonumber(max) or 3
    local shown = {}
    for i = 1, math.min(max, #items) do shown[i] = items[i] end
    local line = "Banned: " .. table.concat(shown, ", ")
    if #items > max then line = line .. " and " .. (#items - max) .. " more" end
    return line .. "."
end

function A.SimplePrizeLine(view, nowHours, timeAgo)
    if type(view) ~= "table" or view.available ~= true or type(view.list) ~= "table" then return nil end
    local best
    for _, p in ipairs(view.list) do
        if type(p) == "table" and tostring(p.ship or "") ~= "" and (not best or (tonumber(p.at) or 0) > (tonumber(best.at) or 0)) then best = p end
    end
    if not best then return nil end
    local line = "The " .. tostring(best.ship) .. " struck its colours to you"
    if tostring(best.from or "") ~= "" then line = line .. " - taken from " .. tostring(best.from) end
    local at = tonumber(best.at)
    if at and nowHours and timeAgo then
        local ago = timeAgo(math.max(0, nowHours - at / 3600))
        if ago and ago ~= "" then line = line .. ", " .. ago end
    end
    line = line .. "."
    if #view.list > 1 then line = line .. " " .. #view.list .. " prizes in all." end
    return line
end

local function drawFleet(frame, x, y, w, h)
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local Helper = rawget(_G, "Helper")
    local SX = Helper.scaleX
    local asc = K.ascii or function(t) return tostring(t) end
    local function act(fn) return function() local ok, e = pcall(fn); if not ok then log("action failed: " .. tostring(e)) end; hub.refresh() end end
    local function tbl(cols, props)
        props.tabOrder = K.nextTab()
        props.highlightMode = "off"
        props.backgroundID, props.backgroundColor = "solid", C.panel
        return frame:addTable(cols, props)
    end
    local function text(t, s, col, fs)
        local r = t:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(t.cols or 1):createText(asc(s), { color = col or C.value, fontsize = fs or K.font(9), wordwrap = true })
        return r
    end
    local function button(cell, label, primary, fn)
        cell:createButton({ active = true, bgColor = primary and C.track or C.panel, highlightColor = C.track })
            :setText(asc(label), { halign = "center", color = primary and C.cyan or C.label, fontsize = K.font(8) })
        cell.handlers.onClick = act(fn)
    end
    local COL = { red = C.red, amber = C.amber }
    local alert, rest, idle = A.SimpleFleetRows(A._corpsOfficers or {})
    local cur
    for _, l in ipairs({ alert, idle, rest }) do for _, e in ipairs(l) do if e.o.token == sui.ship then cur = e end end end
    if not cur then cur = alert[1] or rest[1] or idle[1]; sui.ship = cur and cur.o.token or nil end   -- the folded idle are picked last

    local gap = SX(32)
    local lw = math.floor((w - gap) * 0.55)
    local rw = w - gap - lw
    local lt = tbl(2, { x = x, y = y, width = lw, maxVisibleHeight = h })
    lt.cols = 2
    lt:setColWidthPercent(1, 34)
    text(lt, "FLEET", C.value, K.font(16))
    if #alert + #rest + #idle == 0 then text(lt, "Your ships are still being counted.", C.label, K.font(10)) end
    -- CLAUDE 946 SURRENDER-1: the latest prize (hidden until a ship has struck its colours)
    if A.PrizeLogView then
        local okP, pv = pcall(A.PrizeLogView, 20)
        local pl = okP and A.SimplePrizeLine(pv, (A.GameSeconds and A.GameSeconds() or 0) / 3600, A.TimeAgo) or nil
        if pl then text(lt, "PRIZES", C.label, K.font(8)); text(lt, pl, C.value, K.font(9)); text(lt, " ", C.clear, K.font(3)) end
    end
    local function row(e)
        local on = cur and e.o.token == cur.o.token
        local r = lt:addRow(true, { bgColor = on and C.card or C.clear })
        r[1]:createButton({ active = true, bgColor = on and C.track or C.panel, highlightColor = C.track })
            :setText(asc(e.o.ship), { halign = "left", color = C.value, fontsize = K.font(9) })
        r[1].handlers.onClick = act(function() sui.ship = e.o.token end)
        local st = A.CorpsStatusOf and A.CorpsStatusOf(e.o) or {}
        local stx = tostring(st.text or "")
        r[2]:createText(asc((e.why and not stx:find(e.why, 1, true)) and (e.why .. " - " .. stx) or stx),   -- "In combat" is already in the status
            { color = COL[e.col] or C.label, fontsize = K.font(8), wordwrap = true })
    end
    if #alert > 0 then
        text(lt, "NEEDS A LOOK", C.amber, K.font(8))
        for _, e in ipairs(alert) do row(e) end
        text(lt, " ", C.clear, K.font(3))
    end
    if #idle > 0 then   -- 887: one line for the idle; open it to see them (a picked idle ship keeps the list open)
        local open = sui.idleOpen or (cur ~= nil and cur.rank == 3)
        local r = lt:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(2):createButton({ active = true, bgColor = C.panel, highlightColor = C.track })
            :setText(asc((open and "- " or "+ ") .. #idle .. ((#idle == 1) and " ship waiting for orders" or " ships waiting for orders")),
                { halign = "left", color = C.amber, fontsize = K.font(9) })
        r[1].handlers.onClick = act(function()
            sui.idleOpen = not open
            if open and cur and cur.rank == 3 then sui.ship = nil end   -- folding away the picked ship picks the first alert again
        end)
        if open then for _, e in ipairs(idle) do row(e) end end
        text(lt, " ", C.clear, K.font(3))
    end
    if #rest > 0 then
        text(lt, (#alert + #idle > 0) and "THE REST" or "ALL SHIPS", C.label, K.font(8))
        for _, e in ipairs(rest) do row(e) end
    end
    if hub.keepScroll then hub.keepScroll("simple_fleet", lt) end

    local rt = tbl(2, { x = x + lw + gap, y = y, width = rw, maxVisibleHeight = h })
    rt.cols = 2
    if not cur then text(rt, "Pick a ship on the left.", C.label, K.font(10)); return end
    local o = cur.o
    text(rt, o.ship, C.value, K.font(13))
    text(rt, "Captain " .. tostring(o.name), C.label, K.font(10))
    text(rt, " ", C.clear, K.font(4))
    local st = A.CorpsStatusOf and A.CorpsStatusOf(o) or {}
    text(rt, "RIGHT NOW", C.label, K.font(8))
    text(rt, tostring(st.text or ""), C.value, K.font(9))
    if tonumber(o.hull) then text(rt, "Hull " .. math.floor(tonumber(o.hull)) .. "%", (tonumber(o.hull) < 50) and C.amber or C.label, K.font(9)) end
    if cur.why and cur.rank ~= 2 then text(rt, cur.why .. ".", COL[cur.col] or C.amber, K.font(9)) end   -- live 864: the hull alert is the hull line
    text(rt, " ", C.clear, K.font(3))
    local br = rt:addRow(true, { bgColor = C.clear })
    if A.CorpsHail then
        button(br[1], "TALK TO THE CAPTAIN", true, function()
            local ok, why = A.CorpsHail(tostring(o.seed), o.name)
            if not ok then log("FLEET TALK " .. tostring(o.name) .. " not hailed: " .. tostring(why)) end
        end)
    end
    button(br[2], "FULL FLEET BOARD", false, function() hub.tab = "FLEET"; log("SIMPLE FLEET -> the Classic fleet board") end)
end

-- ================================================================ P5 SETTINGS - the essentials
-- the rows a new player most needs, each set through aic_tune's own setter (the value and its wording come from SETTINGS' own row);
-- the conversation service is shown and changed in Classic (a key or an address goes with it)
A.SIMPLE_ESSENTIALS = { "o_uiMode", "p_restless", "s_diceDiff", "m_reportBy" }
A.SIMPLE_ROUTE.SETTINGS = "SIMPLESET"   -- the strip's SETTINGS opens the essentials; ALL SETTINGS opens Classic's, still lit as SETTINGS
A.SIMPLE_ALSO.SETTINGS = "SETTINGS"
-- pure: SETTINGS' rows -> the row for a key ({ key, label, desc, opts }) and how many settings there are in all
function A.SimpleSettingRow(rows, key)
    for _, r in ipairs(type(rows) == "table" and rows or {}) do
        if type(r) == "table" and r[1] == key then return { key = r[1], label = r[5], desc = r[6], opts = r.opts } end
    end
end
function A.SimpleSettingCount(rows)
    local n = 0
    for _, r in ipairs(type(rows) == "table" and rows or {}) do if type(r) == "table" and type(r[1]) == "string" then n = n + 1 end end
    return n
end

local function drawSettings(frame, x, y, w, h)
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local Helper = rawget(_G, "Helper")
    local SX = Helper.scaleX
    local asc = K.ascii or function(t) return tostring(t) end
    local function act(fn) return function() local ok, e = pcall(fn); if not ok then log("action failed: " .. tostring(e)) end; hub.refresh() end end
    local rows = hub.TUNE_ROWS or {}
    local pw = math.min(w, SX(1100))
    local t = frame:addTable(4, { tabOrder = K.nextTab(), x = x + math.floor((w - pw) / 2), y = y, width = pw, maxVisibleHeight = h,
                                  highlightMode = "off", backgroundID = "solid", backgroundColor = C.panel })
    t.cols = 4
    local function text(s, col, fs)
        local r = t:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(4):createText(asc(s), { color = col or C.value, fontsize = fs or K.font(9), wordwrap = true })
        return r
    end
    local function opt(cell, label, on, fn)
        cell:createButton({ active = true, bgColor = on and C.track or C.panel, highlightColor = C.track })
            :setText(asc(label), { halign = "center", color = on and C.cyan or C.label, fontsize = K.font(8) })
        cell.handlers.onClick = act(fn)
    end
    text("SETTINGS", C.value, K.font(16))
    text("The few that change how the game feels. Everything else is one press away.", C.label, K.font(9))
    text(" ", C.clear, K.font(4))
    -- how deep it goes: SETTINGS' own STARTER PRESETS, two presses as there
    if A.SetBoardPresetPlan and A.TuneSet and type(A.SETB) == "table" and type(A.SETB.PRESETS) == "table" then
        text("HOW DEEP IT GOES", C.label, K.font(8))
        local r = t:addRow(true, { bgColor = C.card })
        for i, p in ipairs(A.SETB.PRESETS) do
            if i > 4 then break end
            local armed = sui.preset == p.id
            opt(r[i], armed and "PRESS AGAIN" or p.label, armed, function()
                if not armed then sui.preset = p.id; sui.presetNote = "Press again to set: " .. tostring(p.note); return end
                sui.preset = nil
                local plan, n = A.SetBoardPresetPlan(p.id, A.TuneBase) or {}, 0
                for _, e in ipairs(plan) do local ok, took = pcall(A.TuneSet, e.key, e.value); if ok and took then n = n + 1 end end
                sui.presetNote = tostring(p.label) .. ": " .. n .. " of " .. #plan .. " settings set."
                log("SIMPLE PRESET " .. tostring(p.id) .. " " .. sui.presetNote)
            end)
        end
        if sui.presetNote then text(sui.presetNote, sui.preset and C.amber or C.label, K.font(8)) end
        text(" ", C.clear, K.font(3))
    end
    for _, key in ipairs(A.SIMPLE_ESSENTIALS) do
        local row = A.SimpleSettingRow(rows, key)
        if row and type(row.opts) == "table" and A.TuneGet then
            local okV, cur = pcall(A.TuneGet, key)
            text(string.upper(tostring(row.label)), C.label, K.font(8))
            local r = t:addRow(true, { bgColor = C.card })
            for i, o in ipairs(row.opts) do
                if i > 4 then break end
                local v = o[1]
                opt(r[i], o[2], okV and tostring(cur) == tostring(v), function()
                    local ok, took, why = pcall(A.TuneSet, key, v)
                    if not (ok and took) then log("SIMPLE SETTING " .. key .. " not set: " .. tostring(ok and why or took)) end
                end)
            end
            text(" ", C.clear, K.font(3))
        end
    end
    local svc = A.SimpleSettingRow(rows, "o_backend")
    if svc and type(svc.opts) == "table" and A.TuneGet then
        local okV, cur = pcall(A.TuneGet, "o_backend")
        local name
        for _, o in ipairs(svc.opts) do if okV and tostring(o[1]) == tostring(cur) then name = o[2] end end
        if name then
            text("CONVERSATION SERVICE", C.label, K.font(8))
            text(tostring(name) .. " - change it, its key or its address under ALL SETTINGS > OTHER > CONNECTION.", C.value, K.font(9))
            text(" ", C.clear, K.font(3))
        end
    end
    -- CLAUDE WHATSNEW-1: the release you fly, and its notes (the SETTINGS board's WHAT'S NEW page)
    if A.AILIVE_VERSION and A.PatchShow and A.WhatsNewDraw then
        local d = A.PatchDate and A.PatchDate(A.AILIVE_RELEASED)
        text("AILIVE " .. A.PatchShow(A.AILIVE_VERSION) .. (d and (" - released " .. d) or ""), C.label, K.font(8))
        local rw = t:addRow(true, { bgColor = C.clear })
        rw[1]:setColSpan(4):createButton({ active = true, bgColor = C.track, highlightColor = C.track })
            :setText("WHAT'S NEW", { halign = "center", color = C.amber, fontsize = K.font(9) })
        rw[1].handlers.onClick = act(function() hub.setCat = "WHATSNEW"; hub.tab = "SETTINGS"; log("SIMPLE SETTINGS -> WHAT'S NEW") end)
    end
    local r = t:addRow(true, { bgColor = C.clear })
    r[1]:setColSpan(4):createButton({ active = true, bgColor = C.track, highlightColor = C.track })
        :setText("ALL SETTINGS", { halign = "center", color = C.cyan, fontsize = K.font(9) })   -- live 861: the count differed from the page's own (laws)
    r[1].handlers.onClick = act(function()
        if hub.setCat == "WHATSNEW" then hub.setCat = nil end   -- WHATSNEW-1: ALL SETTINGS opens the settings, not the notes
        hub.tab = "SETTINGS"; log("SIMPLE SETTINGS -> all settings (Classic)")
    end)
end

if AIC_Hub_Menu then
    AIC_Hub_Menu.extraTabs = AIC_Hub_Menu.extraTabs or {}
    AIC_Hub_Menu.extraTabs.TODAY = draw
    AIC_Hub_Menu.extraTabs.REALMS = drawRealms
    AIC_Hub_Menu.extraTabs.PEOPLE = drawPeople
    AIC_Hub_Menu.extraTabs.SIMPLESET = drawSettings
    AIC_Hub_Menu.extraTabs.SIMPLEFLEET = drawFleet
end
A.SimpleFleetDraw = drawFleet
A.SimpleSettingsDraw = drawSettings
A.SimpleTodayDraw = draw
A.SimpleRealmsDraw = drawRealms
A.SimplePeopleDraw = drawPeople
log("aic_simple_ui.lua loaded (" .. (A.SimpleUIOn() and "SIMPLIFIED" or "CLASSIC") .. ")")
