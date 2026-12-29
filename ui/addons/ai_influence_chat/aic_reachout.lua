-- aic_reachout.lua - "PEOPLE REACH YOU WITH A REASON" (BL-PORT-1 slice 1; THE QUEUE row 1, Ken approved 2026-11-12)
--
-- The plan is on the BL-PORT-1 decision page, checked against the Bannerlord 6.0.2 source (NPCInitiativeSystem: dislike is a
-- reason to contact you as well as friendship; nearness decides how you are reached; one hostile contact, then quiet).
-- What exists and stays: aic_uix.lua NPC INITIATIVE - a neglected friend, an informant, someone you owe. This file adds
-- reasons for people who are NOT your friends, each from a record the game holds. One rule: no recorded reason, no contact.
--
-- 594, the first reason - A STRANGER WITH A NEED: the manager of a station in your sector with a real open buy order (MD reads
-- the order with find_buy_offer and raises AIChat.reach_need) asks whether you would supply it. What you do next is the
-- existing game: hail the manager and propose a supply contract (aic_supply.lua, #787).
-- Consumers: the player (one message), and through it the supply-contract conversation.
--
-- 606, the second reason - THANKS: the request is kept on the station's record. When one of your ships really sells that ware to
-- that station (md Supply_trade: the engine's own completed trade) the manager thanks you, once, from the engine's numbers.
-- Consumers: the player (one message); the manager's side of a later conversation (aic_supply.lua puts the record in their
-- briefing); the dice (each answered request adds merit to a later supply pitch at that station - the roll stays).
-- SETTINGS: the pace is the existing "People reach out to you" (AI_Influence.INIT_MODE); who may write is
-- SOCIAL > CONVERSATION "Who reaches out to you" (A.REACH.who).
local A = AI_Influence
if not A then return end
local function log(m) if DebugError then DebugError("[AICHAT][REACH] " .. tostring(m)) end end
local function s(x) return tostring(x == nil and "" or x) end

A.REACH = A.REACH or {}
if A.REACH.who == nil then A.REACH.who = 1 end   -- 1 = anyone with a reason; 0 = friends and creditors only (as before 594)
-- 612 REACH-2 (Ken 2026-11-12): "Station managers ask you for supply" 1 WHEN YOU COULD SUPPLY IT* / 2 ANY LARGE ORDER (the rule
-- before 612) / 0 NEVER. Thanks for a real delivery are not governed by it.
if A.REACH.ask == nil then A.REACH.ask = 1 end
-- minValue = credits an open order must be worth before its manager writes; gapS = game seconds between any two such
-- messages (at most 3 an hour); stationH = game hours before the same station writes again. RARE doubles both waits.
-- 606: askH = game hours a request stays open for thanks; thanksWaitS = game seconds after the first delivery before the manager
-- thanks you (several drops are thanked once; an order met in full is thanked at the next pass); recordH = game hours the manager
-- still speaks of the request; keptMerit / keptMax = what each answered request adds to a later supply pitch there, and its ceiling
A.REACH_K = { minValue = 50000, gapS = 1200, stationH = 6, askH = 12, thanksWaitS = 300, recordH = 24, keptMerit = 5, keptMax = 10 }
local K = A.REACH_K
local TOKEN = "aic_reach"
A._reach = A._reach or { st = {}, last = 0 }
-- 606: asks = { [station] = the request its manager sent and what has been delivered against it }; kept = { [station] = requests
-- of that station your ships answered }. Both are made on first use: a state built elsewhere has neither.
local function asksOf(state) state.asks = type(state.asks) == "table" and state.asks or {} return state.asks end
local function keptOf(state) state.kept = type(state.kept) == "table" and state.kept or {} return state.kept end

local save
A.ReachSave = function() return save() end   -- 649: aic_errand.lua keeps its record inside this one
save = function()
    if not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    local nowS = (A.GameSeconds and A.GameSeconds()) or 0
    local asks = asksOf(A._reach)
    for stn, a in pairs(asks) do   -- a request nobody speaks of any more is dropped (its count in kept stays)
        if type(a) ~= "table" or nowS - (tonumber(a.t) or 0) > K.recordH * 3600 then asks[stn] = nil end
    end
    c.v, c.st, c.last, c.asks, c.kept = 1, A._reach.st, A._reach.last, asks, keptOf(A._reach)
    c.tops, c.missed = A._reach.tops, A._reach.missed   -- 656: errand top-ups owed and paid (aic_errand.lua); stations let down
    A.StoreCard(TOKEN, c)
end
function A.ReachHydrate()
    if A._reachHydrated or not A.LoadCard then return end
    A._reachHydrated = true
    A.LoadCard(TOKEN, function(card)
        A._reachLoaded = true   -- 606: the read has landed (a card or none); deliveries that waited for it are counted below
        if type(card) ~= "table" then
            if A.ReachReplay then A.ReachReplay() end
            if A.ErrandReady then pcall(A.ErrandReady) end
            return
        end
        -- merge, never replace: a time learned before the read landed is kept (the #781 rule)
        for stn, h in pairs(type(card.st) == "table" and card.st or {}) do
            if (tonumber(A._reach.st[stn]) or -1) < (tonumber(h) or 0) then A._reach.st[stn] = tonumber(h) end
        end
        if (tonumber(card.last) or 0) > (tonumber(A._reach.last) or 0) then A._reach.last = tonumber(card.last) end
        -- 606: a station's newer request wins; a count of answered requests never goes down
        local asks, kept = asksOf(A._reach), keptOf(A._reach)
        for stn, a in pairs(type(card.asks) == "table" and card.asks or {}) do
            if type(a) == "table" and (type(asks[stn]) ~= "table" or (tonumber(asks[stn].t) or -1) < (tonumber(a.t) or 0)) then asks[stn] = a end
        end
        for stn, n in pairs(type(card.kept) == "table" and card.kept or {}) do
            if (tonumber(kept[stn]) or 0) < (tonumber(n) or 0) then kept[stn] = tonumber(n) end
        end
        -- 656: a top-up's record is never lost to a reload - the fuller one wins, so a payment already booked stays booked
        if type(card.tops) == "table" then
            A._reach.tops = type(A._reach.tops) == "table" and A._reach.tops or {}
            for ref, t in pairs(card.tops) do
                local cur = A._reach.tops[ref]
                if type(t) == "table" and (type(cur) ~= "table" or (tonumber(cur.got) or 0) < (tonumber(t.got) or 0)) then A._reach.tops[ref] = t end
            end
        end
        if type(card.missed) == "table" then
            A._reach.missed = type(A._reach.missed) == "table" and A._reach.missed or {}
            for stn, n in pairs(card.missed) do
                if (tonumber(A._reach.missed[stn]) or 0) < (tonumber(n) or 0) then A._reach.missed[stn] = tonumber(n) end
            end
        end
        log("reach record restored")
        if A.ReachReplay then A.ReachReplay() end
        if A.ErrandReady then pcall(A.ErrandReady) end   -- 656: receipts that waited for this read are asked for again
    end)
end

-- pure: MD's row "stn=..|sname=..|..." -> table
function A.ReachParse(param)
    local p = {}
    for pair in s(param):gmatch("([^|]+)") do
        local eq = pair:find("=", 1, true)
        if eq then p[pair:sub(1, eq - 1)] = pair:sub(eq + 1) end
    end
    return p
end
-- pure (596): MD's event -> the stations with an open order, the largest order first. Each row is a station's own largest
-- order: stn~name~faction~manager~seed~ware id~ware~amount~price~value. The 594 single-station form is still read.
function A.ReachRows(param)
    local out = {}
    local rows = s(param):match("|rows=(.*)$")
    if rows then
        local sector = s(param):match("^sector=([^|]*)") or ""
        for rec in rows:gmatch("([^%^]+)") do
            -- 612: an eleventh field says MD saw the commander able to supply this ware (1) or not (0); rows from before 612 have ten
            local f = {}
            for part in (rec .. "~"):gmatch("([^~]*)~") do f[#f + 1] = part end
            local stn, sname, fac, mgr, mseed, wid, ware, amt, price, val = f[1], f[2], f[3], f[4], f[5], f[6], f[7], f[8], f[9], f[10]
            if (#f == 10 or #f == 11) and stn and stn ~= "" then
                out[#out + 1] = { stn = stn, sname = sname, fac = fac, mgr = mgr, mseed = mseed, wid = wid, ware = ware, amt = amt,
                                  price = price, val = val, sector = sector, can = (f[11] == "1") }
            end
        end
    else
        local p = A.ReachParse(param)
        p.can = (p.can == "1")
        if s(p.stn) ~= "" then out[1] = p end
    end
    table.sort(out, function(a, b)
        local va, vb = tonumber(a.val) or 0, tonumber(b.val) or 0
        if va ~= vb then return va > vb end
        return s(a.stn) < s(b.stn)
    end)
    return out
end
-- pure (596): the station with the largest order whose manager may write now -> row | nil, why (the largest one's reason).
-- A reason about one station (it wrote lately, you already supply it) lets the next one be tried; any other ends the search.
function A.ReachPick(rows, state, nowH, nowS, mode, who, active, ask)
    local firstWhy
    for _, p in ipairs(type(rows) == "table" and rows or {}) do
        local ok, why = A.ReachNeedOk(p, state, nowH, nowS, mode, who, active, ask)
        if ok then return p end
        firstWhy = firstWhy or why
        if why ~= "that station wrote lately" and why ~= "you already supply that there" and why ~= "you could not supply that"
            and why ~= "an errand of yours is running there" then break end
    end
    return nil, firstWhy or "no station with a manager and an open order"
end
-- pure (612 REACH-2): could the commander plausibly answer this request? MD saw one of his ships in the sector carrying the ware,
-- or one of his stations producing it (p.can); or the station's own record shows his ships delivered that ware there, or met a
-- request of its manager's before.
function A.ReachCould(p, state)
    if type(p) ~= "table" then return false end
    if p.can == true then return true end
    state = type(state) == "table" and state or {}
    local a = type(state.asks) == "table" and state.asks[s(p.stn)] or nil
    local function same(w) return s(w) ~= "" and (s(w) == s(p.wid) or s(w):lower() == s(p.ware):lower()) end
    if type(a) == "table" then
        if (tonumber(a.got) or 0) > 0 and (same(a.wid) or same(a.ware)) then return true end
        if (tonumber(a.pgot) or 0) > 0 and same(a.pware) then return true end
    end
    return (tonumber(type(state.kept) == "table" and state.kept[s(p.stn)] or 0) or 0) > 0
end
-- pure: may this manager write now? state = { st = { [station] = hour }, last = seconds }; mode = the pace setting (0 off,
-- 1 rare, 2 normal); who = 1 anyone with a reason; active = supply contracts in force { stn, ware } -> true | false, why
function A.ReachNeedOk(p, state, nowH, nowS, mode, who, active, ask)
    if tonumber(who) ~= 1 then return false, "the setting keeps it to friends and creditors" end
    mode = tonumber(mode) or 2
    if mode <= 0 then return false, "nobody writes first (the setting)" end
    ask = tonumber(ask) or 2   -- 612 REACH-2: no value = any large order, the rule before 612
    if ask <= 0 then return false, "station managers do not ask (the setting)" end
    if type(p) ~= "table" or s(p.stn) == "" or s(p.mgr) == "" or s(p.ware) == "" then return false, "no station with a manager and an open order" end
    if (tonumber(p.val) or 0) < K.minValue then return false, "the order is too small to write about" end
    for _, c in ipairs(type(active) == "table" and active or {}) do
        if type(c) == "table" and s(c.stn) == s(p.stn) and (s(c.ware) == s(p.wid) or s(c.ware):lower() == s(p.ware):lower()) then
            return false, "you already supply that there"
        end
    end
    state = type(state) == "table" and state or {}
    -- 651: a station whose errand the commander has taken does not write again until it is settled - a new request would
    -- replace the record of the errand in hand (RUN NOW could always do it; the schedule could when the errand was taken late)
    local held = type(state.asks) == "table" and state.asks[s(p.stn)] or nil
    if type(held) == "table" and type(held.err) == "table" and held.err.st == "taken" then return false, "an errand of yours is running there" end
    if ask == 1 and not A.ReachCould(p, state) then return false, "you could not supply that" end   -- 612 REACH-2
    local slow = (mode == 1) and 2 or 1
    if (tonumber(nowS) or 0) - (tonumber(state.last) or 0) < K.gapS * slow then return false, "a request like this came lately" end
    local lastH = type(state.st) == "table" and tonumber(state.st[s(p.stn)]) or nil
    if lastH and (tonumber(nowH) or 0) - lastH < K.stationH * slow then return false, "that station wrote lately" end
    return true
end
-- pure: 18471 -> "18,471" (595: the way a person reads it; the plain record is read by the player too)
local function grouped(v)
    local n = tonumber(v)
    if not n then return s(v) end
    local t = tostring(math.floor(n))
    local out = t:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (out:gsub("^,", ""))
end
A.ReachGrouped = grouped
-- pure: what the manager speaks from -> title, body (every clause is the engine's)
function A.ReachNeedFacts(p, facName)
    facName = s(facName)
    -- 596 (live 594: the plain form said the sender twice): the record starts with the station; the sender says who speaks
    return "A request from " .. s(p.sname),
        "The station " .. s(p.sname) .. ((facName ~= "") and (" (" .. facName .. ")") or "") .. " in " .. s(p.sector)
        .. " has an open order for " .. grouped(p.amt) .. " " .. s(p.ware) .. " at about " .. grouped(p.price)
        .. " Cr each. The Commander is in the sector."
end
A.REACH_BRIEF = "You manage this station. It has the open buy order stated in the facts, and the commander is in your sector right now."
    .. " In one or two sentences, as your people speak, ask whether the commander would supply it. State nothing beyond the facts:"
    .. " no reward beyond the price, no deadline, no threat."
-- SPEC-CRISIS-SUPPLY-2 (GH #31 slice 2): when Offer_contract posts a real shortage contract (supply_<station> or yard_<station>),
-- its reachable station manager asks the commander to take the contract, from the engine's exact quantity and reward only.
function A.ReachCrisisFacts(p, facName)
    facName = s(facName)
    local rew = tonumber(p.reward) or tonumber(p.val) or 0
    return "Urgent supply request from " .. s(p.sname),
        "The station " .. s(p.sname) .. ((facName ~= "") and (" (" .. facName .. ")") or "") .. " in " .. s(p.sector)
        .. " is critically short of " .. s(p.ware) .. " and has posted a delivery contract for " .. grouped(p.amt) .. " " .. s(p.ware)
        .. " on the mission board for a " .. grouped(rew) .. " Cr reward."
end
A.REACH_CRISIS_BRIEF = "You manage this station. Your station is critically short of the ware stated in the facts and has posted"
    .. " the delivery contract on the mission board for the stated reward. In one or two sentences, as your people speak, ask whether"
    .. " the commander will take the contract and bring the supply. State nothing beyond the facts: do not claim the contract is"
    .. " already accepted, and add no extra reward, deadline or threat."
-- ---------------------------------------------------------------- 606 THANKS, and the manager's own record of the request
-- pure: "12 min ago" / "3 h ago" (events in real time, never "day N")
local function agoWords(t, nowS)
    local d = (tonumber(nowS) or 0) - (tonumber(t) or 0)
    if d < 0 then return "" end
    if d < 60 then return "just now" end
    if d < 3600 then return math.floor(d / 60) .. " min ago" end
    return math.floor(d / 3600) .. " h ago"
end
-- pure: who delivered, as a record says it
local function carrier(a)
    if a.ships then return "the Commander's ships have" end
    if s(a.ship) ~= "" then return "the Commander's ship " .. s(a.ship) .. " has" end
    return "a ship of the Commander's has"
end
-- pure: a request went out -> it is on the station's record (a newer request replaces the older one)
function A.ReachAskNote(state, p, nowS)
    if type(state) ~= "table" or type(p) ~= "table" or s(p.stn) == "" then return nil end
    local a = { wid = s(p.wid), ware = s(p.ware), amt = math.floor(tonumber(p.amt) or 0), price = math.floor(tonumber(p.price) or 0),
                mgr = s(p.mgr), sname = s(p.sname), fac = s(p.fac), sector = s(p.sector), t = tonumber(nowS) or 0, got = 0, paid = 0 }
    -- 608 (live 607: asked what had arrived she said "none" - true of the request just sent, but a ship had delivered 80 against the
    -- one before it and she had thanked for it): the request this one replaces leaves what was delivered against it
    local old = asksOf(state)[s(p.stn)]
    if type(old) == "table" then
        if (tonumber(old.got) or 0) > 0 then
            a.pgot, a.pware, a.pthanked = tonumber(old.got), s(old.ware), (old.thanked and not old.silent) and 1 or nil
        elseif (tonumber(old.pgot) or 0) > 0 then
            a.pgot, a.pware, a.pthanked = tonumber(old.pgot), s(old.pware), old.pthanked
        end
    end
    asksOf(state)[s(p.stn)] = a
    return a
end
-- pure: one of the player's ships really sold a ware to a station (the engine's completed trade) -> the request it answers, with the
-- delivery counted | nil. Only the ware asked for, only while the request is open, never after the thanks.
function A.ReachDelivery(state, q, nowS)
    if type(state) ~= "table" or type(q) ~= "table" then return nil end
    local a = asksOf(state)[s(q.stn)]
    local amt = math.floor(tonumber(q.amt) or 0)
    nowS = tonumber(nowS) or 0
    if type(a) ~= "table" or a.thanked or amt <= 0 or s(a.wid) == "" or s(q.ware) ~= s(a.wid) then return nil end
    -- 649: an errand the commander took runs to its own deadline (aic_errand.lua); a plain request to the 12 hours of 606
    local taken = type(a.err) == "table" and a.err.st == "taken"
    if taken then
        if nowS > (tonumber(a.err.due) or 0) then return nil end
    elseif nowS - (tonumber(a.t) or 0) > K.askH * 3600 then return nil end
    a.got = (tonumber(a.got) or 0) + amt
    a.paid = (tonumber(a.paid) or 0) + math.floor((tonumber(q.total) or (amt * (tonumber(q.unit) or 0))) + 0.5)
    a.first = tonumber(a.first) or nowS
    local ship = s(q.ship)
    if ship ~= "" then
        if s(a.ship) == "" then a.ship = ship elseif a.ship ~= ship then a.ships = 1 end
    end
    return a
end
-- pure: whose thanks are due now -> station, request | nil. An order met in full is thanked at the next pass; a part delivery
-- after thanksWaitS, so several drops are thanked once. The largest payment first. force = DEBUG RUN NOW (no wait, nothing else).
function A.ReachThanksDue(state, nowS, force)
    local best, bestStn
    nowS = tonumber(nowS) or 0
    for stn, a in pairs(type(state) == "table" and type(state.asks) == "table" and state.asks or {}) do
        if type(a) == "table" and not a.thanked and (tonumber(a.got) or 0) > 0
            and not (type(a.err) == "table" and a.err.st == "taken") then   -- 649: an errand in progress is judged, not thanked
            local full = (tonumber(a.amt) or 0) > 0 and (tonumber(a.got) or 0) >= (tonumber(a.amt) or 0)
            if force or full or nowS - (tonumber(a.first) or nowS) >= K.thanksWaitS then
                local pa, pb = tonumber(a.paid) or 0, best and (tonumber(best.paid) or 0) or -1
                if pa > pb or (pa == pb and s(stn) < s(bestStn)) then best, bestStn = a, stn end
            end
        end
    end
    return bestStn, best
end
-- pure: what the manager thanks you from -> title, body (every clause is the engine's)
function A.ReachThanksFacts(a, facName, nowS)
    facName = s(facName)
    local ago = agoWords(a.t, nowS)
    local got, amt = tonumber(a.got) or 0, tonumber(a.amt) or 0
    return "Thanks from " .. s(a.sname),
        "The station " .. s(a.sname) .. ((facName ~= "") and (" (" .. facName .. ")") or "") .. " in " .. s(a.sector) .. " asked the Commander"
        .. ((ago ~= "") and (" " .. ago) or "") .. " to supply its open order for " .. grouped(amt) .. " " .. s(a.ware) .. ". Since then "
        .. carrier(a) .. " delivered " .. grouped(got) .. " " .. s(a.ware) .. " there, paid at the market price: " .. grouped(a.paid)
        .. " Cr in all. " .. ((got >= amt) and "That fills the order." or ("That is " .. grouped(got) .. " of the " .. grouped(amt) .. " asked for."))
end
A.REACH_THANKS_BRIEF = "You manage this station. You wrote to the commander asking whether they would supply the open order stated in the"
    .. " facts, and what the facts state has now been delivered by the commander's own ship and paid for at the market price. In one or"
    .. " two sentences, as your people speak, thank the commander. If only a part of the order has come, say so plainly and without"
    .. " complaint. State nothing beyond the facts: no reward, no promise, no new request."
-- pure: what the manager has on record about their own request, for their side of a conversation -> " YOUR OWN REQUEST ..." | ""
local function recordBase(state, stn, nowS)
    local a = type(state) == "table" and type(state.asks) == "table" and state.asks[s(stn)] or nil
    nowS = tonumber(nowS) or 0
    if type(a) ~= "table" or nowS - (tonumber(a.t) or 0) > K.recordH * 3600 then return "" end
    local ago = agoWords(a.t, nowS)
    local line
    if (tonumber(a.reward) or 0) > 0 then
        line = " YOUR OWN REQUEST TO THE COMMANDER (your station's record): you wrote to the commander" .. ((ago ~= "") and (" " .. ago) or "")
            .. " asking whether they would take your station's urgent delivery contract for " .. grouped(a.amt) .. " " .. s(a.ware)
            .. " (" .. grouped(a.reward) .. " Cr reward on the mission board)."
    else
        line = " YOUR OWN REQUEST TO THE COMMANDER (your station's record): you wrote to the commander" .. ((ago ~= "") and (" " .. ago) or "")
            .. " asking whether they would supply your open order for " .. grouped(a.amt) .. " " .. s(a.ware) .. " at about " .. grouped(a.price)
            .. " Cr each."
    end
    local before = ""   -- 608: what came against the request before this one
    if (tonumber(a.pgot) or 0) > 0 then
        before = " Before this request, the commander's ships delivered " .. grouped(a.pgot) .. " " .. s(a.pware) .. " against your earlier one"
            .. (a.pthanked and ", and you thanked the commander for it." or ".")
    end
    if (tonumber(a.got) or 0) > 0 then
        return line .. " Since then " .. carrier(a) .. " delivered " .. grouped(a.got) .. " " .. s(a.ware)
            .. " to your station, paid at the market price (" .. grouped(a.paid) .. " Cr in all)."
            .. ((a.thanked and not a.silent) and " You have thanked the commander for it." or "") .. before
    end
    return line .. " No ship of the commander's has delivered any of it since." .. before
end
-- 649: the request's record, then the errand's own line when the request was one (aic_errand.lua ErrandRecordLine)
function A.ReachRecordLine(state, stn, nowS)
    local base = recordBase(state, stn, nowS)
    if base == "" or not A.ErrandRecordLine then return base end
    local a = type(state) == "table" and type(state.asks) == "table" and state.asks[s(stn)] or nil
    -- 650: an errand on offer or taken leads and replaces the whole-order line (aic_errand.lua ErrandRecordBlock says why)
    if A.ErrandRecordBlock and type(a) == "table" then
        local before = ""
        if (tonumber(a.pgot) or 0) > 0 then
            before = " Before this request, the commander's ships delivered " .. grouped(a.pgot) .. " " .. s(a.pware) .. " against your earlier one"
                .. (a.pthanked and ", and you thanked the commander for it." or ".")
        end
        local blk = A.ErrandRecordBlock(a, tonumber(nowS) or 0, agoWords(a.t, tonumber(nowS) or 0), before)
        if type(blk) == "string" and blk ~= "" then return blk end
    end
    return base .. A.ErrandRecordLine(a, tonumber(nowS) or 0)
end
function A.ReachRecordFor(stn)
    return A.ReachRecordLine(A._reach, stn, (A.GameSeconds and A.GameSeconds()) or 0)
end
-- how many requests of this station the player's ships have answered (aic_supply.lua SupplyMerit: a pitch there stands better)
function A.ReachKeptAt(stn)
    return math.floor(tonumber(keptOf(A._reach)[s(stn)]) or 0)
end
-- live: the manager whose request was answered thanks the commander, once. force = DEBUG RUN NOW (the wait is skipped, nothing else)
function A.ReachThanks(force)
    A.ReachHydrate()
    local nowS = (A.GameSeconds and A.GameSeconds()) or 0
    if not force and nowS - (tonumber(A._reach.last) or -1e9) < 60 then return false, "someone wrote this minute" end
    -- 649: an errand's verdict comes before any thanks, and one message a pass is enough
    if not force and A.ErrandVerdict then
        local okE, sent = pcall(A.ErrandVerdict)
        if okE and sent == true then return true end
    end
    local stn, a = A.ReachThanksDue(A._reach, nowS, force)
    if not a then return false, "no delivery is waiting to be thanked" end
    local kept = keptOf(A._reach)
    kept[stn] = (tonumber(kept[stn]) or 0) + 1   -- the deed counts, whoever may write
    local why = (tonumber(A.REACH.who) ~= 1) and "the setting keeps it to friends and creditors"
        or (((tonumber(A.INIT_MODE) or 2) <= 0) and "nobody writes first (the setting)" or nil)
    if why then
        a.thanked, a.silent = nowS, 1
        save()
        log("THANKS not sent - " .. why .. " (" .. s(a.sname) .. " " .. s(stn) .. ": " .. s(a.got) .. " " .. s(a.ware)
            .. " delivered; it stays on the station's record)")
        return false, why
    end
    local facName = (A.FactionName and s(A.FactionName(a.fac))) or ""
    local title, body = A.ReachThanksFacts(a, facName, nowS)
    local sender = s(a.mgr) .. ", " .. s(a.sname)
    local voiced = false
    if A.VoiceFrom then
        local okV, r = pcall(A.VoiceFrom, { name = s(a.mgr), role = "the manager of the station " .. s(a.sname)
            .. ((facName ~= "") and (", which belongs to " .. facName) or "") }, title, body, "normal", s(stn), A.REACH_THANKS_BRIEF, sender, "personnel")
        voiced = okV and r == true
    end
    if not voiced and AddUITriggeredEvent then
        pcall(AddUITriggeredEvent, "ai_influence", "comms_incoming", { title = title, body = body, sender = sender, priority = "normal", cmdid = s(stn) })
    end
    a.thanked, A._reach.last = nowS, nowS
    save()
    log("THANKS " .. sender .. " thanks for " .. s(a.got) .. " " .. s(a.ware) .. " (" .. s(a.paid) .. " Cr) of the " .. s(a.amt) .. " asked for"
        .. (voiced and " - in their own words" or " - plain") .. (force and " [run now]" or ""))
    return true
end
-- DEBUG RUN NOW (behind Test commands): the wait after a delivery is skipped; with nothing delivered there is nothing to send
function A.ReachThanksNow()
    if A.DEV_COMMANDS == false then return false, "test commands are off (SETTINGS > OTHER)" end
    local ok, why = A.ReachThanks(true)
    return ok, ok and "the manager's thanks are on their way" or s(why)
end
-- live: a real sale by one of the player's ships (md Supply_trade). Before the saved record has been read it waits - the request it
-- answers may be in that record (the #796b lesson: a sale right after a reload must find what it belongs to).
A._reachWait = A._reachWait or {}
local function countTrade(param)
    local q = {}
    for k, v in s(param):gmatch("([%w_]+)=([^|]*)") do q[k] = v end
    local a = A.ReachDelivery(A._reach, q, (A.GameSeconds and A.GameSeconds()) or 0)
    if not a then return false end
    save()
    log("DELIVERY counted toward the request of " .. s(a.sname) .. " " .. s(q.stn) .. ": " .. s(q.amt) .. " " .. s(a.ware) .. " ("
        .. s(a.got) .. " of " .. s(a.amt) .. " so far, " .. s(a.paid) .. " Cr)")
    return true
end
function A.ReachOnTrade(param)
    A.ReachHydrate()
    if A.LoadCard and not A._reachLoaded then
        if #A._reachWait < 40 then A._reachWait[#A._reachWait + 1] = s(param) end
        return false
    end
    return countTrade(param)
end
function A.ReachReplay()
    local w = A._reachWait
    A._reachWait = {}
    for _, param in ipairs(w) do pcall(countTrade, param) end
end

-- live: MD read a station with an open order in the player's sector. force = DEBUG RUN NOW (the waits are skipped, nothing else)
function A.ReachNeed(param, force)
    A._reachLastScan = param
    local rows = A.ReachRows(param)
    A.ReachHydrate()
    -- 606: thanks come before a new request, and one contact a pass is enough
    if not force and A.ReachThanks() then return false, "a manager's thanks went out this pass" end
    local nowH, nowS = (A.GameDay and A.GameDay()) or 0, (A.GameSeconds and A.GameSeconds()) or 0
    local active = {}
    pcall(function() active = (A.SupplyActive and A.SupplyActive()) or {} end)
    local who = tonumber(A.REACH.who)
    -- 612 REACH-2: RUN NOW skips the waits only - what the station's record says you delivered still counts
    local p, why = A.ReachPick(rows, force and { st = {}, last = -1e9, asks = A._reach.asks, kept = A._reach.kept } or A._reach, nowH, nowS,
        A.INIT_MODE, who, active, tonumber(A.REACH.ask))
    if not p then
        local top = rows[1] or {}
        log("NEED not sent - " .. s(why) .. " (" .. #rows .. " station(s) with an open order; the largest: " .. s(top.sname) .. " " .. s(top.stn)
            .. ", " .. s(top.amt) .. " " .. s(top.ware) .. ", " .. s(top.val) .. " Cr)")
        return false, why
    end
    local facName = (A.FactionName and s(A.FactionName(p.fac))) or ""
    local title, body = A.ReachNeedFacts(p, facName)
    local sender = s(p.mgr) .. ", " .. s(p.sname)
    local voiced = false
    -- 649 BL-PORT-1 slice 2a: the request as an errand - an amount and a time (aic_errand.lua); nil = a plain request, as before
    local shape, whyNot
    if A.ErrandShape then
        -- no errand until the player's settings are read: they may have turned errands off (the request itself still goes out)
        shape, whyNot = A.ErrandShape(p, A._reach, A.ERRAND and A.ERRAND.on and A._tuneLoaded == true, A.ERRAND and A.ERRAND.max, A.ERRAND and A.ERRAND.size)
    end
    if shape then
        A._reach.st[s(p.stn)], A._reach.last = nowH, nowS
        local a = A.ReachAskNote(A._reach, p, nowS)
        A.ErrandNote(a, shape, nowS)
        save()
        A.ErrandOffer(p, a, facName, sender)
        log("NEED " .. sender .. " offers an errand: " .. s(shape.amt) .. " " .. s(p.ware) .. " of the " .. s(p.amt) .. " on order in " .. s(p.sector)
            .. (force and " [run now]" or ""))
        return true
    end
    if A.ErrandShape then log("no errand with this request - " .. s(whyNot)) end
    if A.VoiceFrom then
        local okV, r = pcall(A.VoiceFrom, { name = s(p.mgr), role = "the manager of the station " .. s(p.sname)
            .. ((facName ~= "") and (", which belongs to " .. facName) or "") }, title, body, "normal", s(p.stn), A.REACH_BRIEF, sender, "personnel")
        voiced = okV and r == true
    end
    if not voiced and AddUITriggeredEvent then
        pcall(AddUITriggeredEvent, "ai_influence", "comms_incoming", { title = title, body = body, sender = sender, priority = "normal", cmdid = s(p.stn) })
    end
    A._reach.st[s(p.stn)], A._reach.last = nowH, nowS
    A.ReachAskNote(A._reach, p, nowS)   -- 606: the request is on the station's record (thanks, and what its manager knows)
    save()
    log("NEED " .. sender .. " asks about " .. s(p.amt) .. " " .. s(p.ware) .. " (" .. s(p.val) .. " Cr) in " .. s(p.sector)
        .. (voiced and " - in their own words" or " - plain") .. (force and " [run now]" or ""))
    return true
end
-- DEBUG RUN NOW (behind Test commands): the last station MD read, the real checks, no waiting
function A.ReachNeedNow()
    if A.DEV_COMMANDS == false then return false, "test commands are off (SETTINGS > OTHER)" end
    if not A._reachLastScan then return false, "no station with an open order has been read in your sector yet (it is read every 10 minutes)" end
    local ok, why = A.ReachNeed(A._reachLastScan, true)
    return ok, ok and "the station's request is on its way" or s(why)
end

if RegisterEvent then RegisterEvent("AIChat.reach_need", function(_, param) pcall(A.ReachNeed, param) end) end
-- SPEC-CRISIS-SUPPLY-2 (GH #31 slice 2): personal station-manager outreach when a standing crisis/shortage contract is offered
function A.ReachCrisis(param)
    local p = A.ReachParse(param)
    p.can = (p.can == "1")
    if tonumber(p.val) == nil and tonumber(p.reward) ~= nil then p.val = p.reward end
    A.ReachHydrate()
    local nowH, nowS = (A.GameDay and A.GameDay()) or 0, (A.GameSeconds and A.GameSeconds()) or 0
    local active = {}
    pcall(function() active = (A.SupplyActive and A.SupplyActive()) or {} end)
    local ok, why = A.ReachNeedOk(p, A._reach, nowH, nowS, A.INIT_MODE, tonumber(A.REACH.who), active, tonumber(A.REACH.ask))
    if not ok then
        log("CRISIS NEED not sent - " .. s(why) .. " (" .. s(p.sname) .. " " .. s(p.stn) .. " job=" .. s(p.job) .. ")")
        return false, why
    end
    local facName = (A.FactionName and s(A.FactionName(p.fac))) or ""
    local title, body = A.ReachCrisisFacts(p, facName)
    local sender = s(p.mgr) .. ", " .. s(p.sname)
    local voiced = false
    if A.VoiceFrom then
        local okV, r = pcall(A.VoiceFrom, { name = s(p.mgr), role = "the manager of the station " .. s(p.sname)
            .. ((facName ~= "") and (", which belongs to " .. facName) or "") }, title, body, "normal", s(p.stn), A.REACH_CRISIS_BRIEF, sender, "supply")
        voiced = okV and r == true
    end
    if not voiced and AddUITriggeredEvent then
        pcall(AddUITriggeredEvent, "ai_influence", "comms_incoming", { title = title, body = body, sender = sender, priority = "normal", cmdid = s(p.stn) })
    end
    A._reach.st[s(p.stn)], A._reach.last = nowH, nowS
    local a = A.ReachAskNote(A._reach, p, nowS)
    if type(a) == "table" then
        a.reward = math.floor(tonumber(p.reward or p.val) or 0)
        a.job = s(p.job)
    end
    save()
    log("CRISIS NEED " .. sender .. " writes about " .. s(p.job) .. " (" .. s(p.amt) .. " " .. s(p.ware) .. ", " .. s(p.reward or p.val)
        .. " Cr) in " .. s(p.sector) .. (voiced and " - in their own words" or " - plain"))
    return true
end
if RegisterEvent then RegisterEvent("AIChat.reach_crisis", function(_, param) pcall(A.ReachCrisis, param) end) end
if RegisterEvent then   -- 606: every real sale by a ship of yours; and the pass in a sector with no open order to read
    RegisterEvent("AIChat.supply_trade", function(_, param) pcall(A.ReachOnTrade, param) end)
    RegisterEvent("AIChat.initiative_tick", function() pcall(A.ReachThanks) end)
end
if A.GuardStore then A.GuardStore(TOKEN, save, A.ReachHydrate) end
pcall(A.ReachHydrate)   -- 606 read at load, as aic_supply.lua does: a sale or a hail soon after a reload must find the request
-- pure (613 REACH-2 part 2): the requests on record, newest first, as POWER > TRADE shows them. Only what the station's own
-- record holds: who asked, for what, what your ships delivered against it, whether the manager thanked you.
function A.ReachRequests(state, nowS)
    local out = {}
    state = type(state) == "table" and state or {}
    for stn, a in pairs(type(state.asks) == "table" and state.asks or {}) do
        if type(a) == "table" and s(a.ware) ~= "" and (tonumber(nowS) or 0) - (tonumber(a.t) or 0) <= K.recordH * 3600 then
            local amt, got = tonumber(a.amt) or 0, tonumber(a.got) or 0
            local chip = (got <= 0) and "OPEN" or ((amt > 0 and got >= amt) and "MET" or "PART MET")
            local echip, etext                                        -- 649: the errand's own state, when the request was one
            if A.ErrandRequestText then echip, etext = A.ErrandRequestText(a, nowS) end
            if echip then chip = echip end
            local when = agoWords(a.t, nowS)
            out[#out + 1] = { stn = s(stn), t = tonumber(a.t) or 0, chip = chip,
                title = s(a.ware) .. " - " .. s(a.sname),
                asked = ((s(a.mgr) ~= "") and s(a.mgr) or "The manager") .. " asked" .. ((when ~= "") and (" " .. when) or "") .. ": "
                    .. grouped(a.amt) .. (((tonumber(a.reward) or 0) > 0) and (" (" .. grouped(a.reward) .. " Cr contract)") or (" at " .. grouped(a.price) .. " Cr")),
                got = (echip and etext ~= "") and etext or ((got <= 0) and "Nothing delivered yet" or ("Your ships delivered " .. grouped(got)
                    .. ((a.thanked and not a.silent) and " - thanked" or ""))) }
        end
    end
    table.sort(out, function(x, y) if x.t ~= y.t then return x.t > y.t end return x.stn < y.stn end)
    return out
end
-- live: HAIL the manager who asked (md ai_influence_hotkey Station_hail: the station the scan kept under this code, the same
-- channel and comms-range rule as the CORPS hail). The hub closes first, as for an officer (the channel must not open behind it).
function A.StationHail(stn, name)
    local hub = rawget(_G, "AIC_Hub_Menu")
    if s(stn) == "" then return false, "no station" end
    if hub and hub.overComm then return false, "End the current channel first." end
    log("HAIL station " .. s(stn) .. " (" .. s(name) .. ") - closing the hub, then the channel")
    if hub and hub.close then pcall(hub.close) end
    pcall(function() AddUITriggeredEvent("ai_influence", "station_hail", { stn = s(stn) }) end)
    return true
end

log("aic_reachout.lua loaded (who " .. s(tonumber(A.REACH.who)) .. ")")
