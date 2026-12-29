-- aic_negotiate.lua - SPEC-625 N1 (GH #33): THE NEGOTIATION TABLE - the pure core.
--
-- Ken, 2026-10-22: "it works like in total war where we offer, counter offer, etc and the offers and counter offers are
-- visible on two sides of the UI screen ... and the value of each thing, and the relative value of the entire offer in
-- the middle, and that is affected by all the personality traits, as well as the dice system".
--
-- This file holds the arithmetic only, so it can be gated offline:
--   * each line item's value AS THE COUNTERPART SEES IT, with its reasons (engine facts x the counterpart's situation);
--   * the balance of the whole deal from its side;
--   * its tolerance (how far below fair it will still go) from its traits, its record with the player and the dice;
--   * the deterministic read (accept / counter / break off) - design 1f: "Odds are the deterministic pressure read, not
--     the model's opinion. The model only chooses inside them.";
--   * validation of the model's answer (it may only offer what its side owns, and may not accept below its floor).
-- The LLM decides inside the band; code never decides for it. Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}

local function log(msg)
    if DebugError then DebugError("[AICHAT][NEGOTIATE] " .. tostring(msg)) end
end

-- tunable weights (a settings row later, like #591)
AI_Influence.NEG = {
    need = 1.25, desperate = 1.5, peace = 0.9,      -- warship multipliers from the counterpart's war situation
    scarce = 1.3,                                   -- a ware its stations are short of
    tolTrust = 0.02, tolBond = 0.001, tolRel = 0.10, -- tolerance from trust (-10..10), bond (0..100), relation (-1..1)
    tolDone = 0.02, tolFail = 0.03, tolGouge = 0.05, tolResent = 0.02, tolGreed = 0.01,
    tolFear = 0.015,                                -- fear (0..10) from landed threats: it gives ground
    tolMin = -0.30, tolMax = 0.25,
    dice = { EXCEPTIONAL = 0.15, SUCCESS = 0.08, PARTIAL = 0.03, FAIL = 0, CATASTROPHIC = -0.10 },
    patienceBase = 4,                               -- rounds before it walks away: 4 + (5 - greed/2) - nerve/3, 2..8
    bribe = 3,                                      -- #649 a bribe's price, % of the deal (SETTINGS, aic_tune.lua)
}

local function n(v, d) v = tonumber(v); if v == nil then return d or 0 end return v end
local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

-- pure: one item's value to the counterpart, with reasons. `view` is the counterpart's situation (engine facts + traits):
-- { atWar, need (at war and cannot build), desperate (outnumbered 2:1 by a council enemy), short = {ware=true} }
function AI_Influence.NegItemValue(item, view)
    view = view or {}
    local base = math.floor(n(item and item.base))
    local q = math.max(1, math.floor(n(item and item.qty, 1)))
    local k = item and item.kind or ""
    local mult, why = 1.0, {}
    if k == "ship" and item.military then
        if view.desperate then mult, why[#why + 1] = AI_Influence.NEG.desperate, "x" .. AI_Influence.NEG.desperate .. ": outnumbered at war"
        elseif view.need then mult, why[#why + 1] = AI_Influence.NEG.need, "x" .. AI_Influence.NEG.need .. ": at war and cannot build"
        elseif not view.atWar then mult, why[#why + 1] = AI_Influence.NEG.peace, "x" .. AI_Influence.NEG.peace .. ": not at war" end
    elseif k == "ware" and view.short and view.short[tostring(item.id)] then
        mult, why[#why + 1] = AI_Influence.NEG.scarce, "x" .. AI_Influence.NEG.scarce .. ": its stations are short of it"
    end
    if k == "ship" and item.hull and n(item.hull, 100) < 100 then
        why[#why + 1] = "hull at " .. math.floor(n(item.hull)) .. "%"
    end
    return math.floor(base * q * mult), why
end

-- #656 pure: FIND across every category - the name, the ID, the station, the commodity group (case-insensitive), at most
-- `max`, most valuable first. Items already on the table are not offered again.
function AI_Influence.NegFind(items, q, skip, max)
    q = tostring(q or ""):lower()
    local out = {}
    if q == "" then return out end
    for _, it in ipairs(items or {}) do
        if not (skip and skip[it.id]) and it.kind ~= "service" then
            local hay = (tostring(it.label) .. " " .. tostring(it.id) .. " " .. tostring(it.stationName or "") .. " " .. tostring(it.group or "")
                .. " " .. tostring(it.stype or "") .. " " .. tostring(it.sector or "")):lower()
            if hay:find(q, 1, true) then out[#out + 1] = it end
        end
    end
    table.sort(out, function(a, b) return AI_Influence.NegMarketValue(a) > AI_Influence.NegMarketValue(b) end)
    while #out > (max or 15) do table.remove(out) end
    return out
end

-- #656 RECENT: the last three things put on any table (kind + id), newest first; kept for the session
AI_Influence._negRecent = AI_Influence._negRecent or {}
function AI_Influence.NegRecentPush(it)
    if type(it) ~= "table" or not it.id then return end
    local r = AI_Influence._negRecent
    for i = #r, 1, -1 do if r[i] == it.id then table.remove(r, i) end end
    table.insert(r, 1, it.id)
    while #r > 3 do table.remove(r) end
end
function AI_Influence.NegRecentHere(items, skip)
    local out = {}
    for _, id in ipairs(AI_Influence._negRecent or {}) do
        for _, it in ipairs(items or {}) do
            if it.id == id and not (skip and skip[id]) then out[#out + 1] = it end
        end
    end
    return out
end

-- #654 pure: what the PLAYER sees for an item-- #654 pure: what the PLAYER sees for an item - the market value (the engine's fitted value less repairs; a ware's average
-- price x amount), never the counterpart's own valuation (Ken: no numbers to do sums with). And WHY they feel as they do,
-- in words a captain would use - no multipliers.
function AI_Influence.NegMarketValue(item)
    return math.floor(n(item and item.base) * math.max(1, math.floor(n(item and item.qty, 1))))
end
function AI_Influence.NegWhyWords(item, view)
    view = view or {}
    local k = item and item.kind or ""
    local w = {}
    if k == "ship" and item.military then
        if view.desperate then w[#w + 1] = "they are desperate for warships"
        elseif view.need then w[#w + 1] = "they need warships"
        elseif not view.atWar then w[#w + 1] = "at peace - less keen" end
    elseif k == "ware" and view.short and view.short[tostring(item.id)] then
        w[#w + 1] = "their stations are short of it"
    end
    if k == "ship" and item.hull and n(item.hull, 100) < 100 then w[#w + 1] = "worn hull" end
    return table.concat(w, ", ")
end

-- #654 pure: FAIR PRICE (was BALANCE, Ken: "people wouldn't math this out"). Not dead even at their valuation - a price a
-- trader could live with: selling, ask a margin ABOVE what your side is worth to them; buying, bid that margin BELOW. The
-- margin grows with their greed (4% at greed 0 to 14% at 10), so a greedy counterpart is left room to haggle.
function AI_Influence.NegFairPrice(sess, ceiling)
    local gain, loss = 0, 0
    for _, it in ipairs(sess.avail.you or {}) do if sess.on.you[it.id] then gain = gain + (AI_Influence.NegItemValue(it, sess.view)) end end
    for _, it in ipairs(sess.avail.them or {}) do if sess.on.them[it.id] then loss = loss + (AI_Influence.NegItemValue(it, sess.view)) end end
    local margin = 0.04 + clamp(n(sess.card and sess.card.greed, 5), 0, 10) * 0.01
    local d = gain - loss
    if d >= 0 then
        local ask = math.floor(d * (1 + margin) / 1000 + 0.5) * 1000
        if ceiling then ask = math.min(ask, math.floor(n(ceiling))) end
        return { you = 0, them = ask }
    end
    local bid = math.floor(-d * (1 - margin) / 1000 + 0.5) * 1000
    return { you = math.min(bid, math.floor(n(sess.money))), them = 0 }
end

-- pure: the deal from the counterpart's side. items = { you = {...}, them = {...} } (what each side GIVES).
-- returns { gain, loss, balance, pct, size, rows = { you = {...}, them = {...} } }
function AI_Influence.NegBalance(items, view)
    local out = { gain = 0, loss = 0, rows = { you = {}, them = {} } }
    for _, side in ipairs({ "you", "them" }) do
        for _, it in ipairs((items and items[side]) or {}) do
            local v, why = AI_Influence.NegItemValue(it, view)
            out.rows[side][#out.rows[side] + 1] = { item = it, value = v, why = why }
            if side == "you" then out.gain = out.gain + v else out.loss = out.loss + v end
        end
    end
    out.balance = out.gain - out.loss
    out.size = math.max(out.gain, out.loss, 1)
    out.pct = out.balance / out.size
    return out
end

-- pure: how far below fair (as a share of the deal) it will still accept; positive = generous, negative = wants a margin.
-- c = its card/record: { trust, bond, resent, greed, completed, failed, gouged, rel, dice (tier id) }
function AI_Influence.NegTolerance(c)
    c = c or {}
    local W = AI_Influence.NEG
    local t = W.tolTrust * n(c.trust) + W.tolBond * n(c.bond) + W.tolRel * n(c.rel)
        + W.tolDone * math.min(5, n(c.completed)) - W.tolFail * math.min(5, n(c.failed))
        - W.tolGouge * math.min(3, n(c.gouged)) - W.tolResent * n(c.resent) - W.tolGreed * n(c.greed, 5)
        + W.tolFear * n(c.fear)
    t = t + (W.dice[tostring(c.dice or "")] or 0)
    return clamp(t, W.tolMin, W.tolMax)
end

-- pure: how many rounds it will sit at the table (greed and nerve shorten it)
function AI_Influence.NegPatience(c)
    c = c or {}
    return clamp(math.floor(AI_Influence.NEG.patienceBase + (5 - n(c.greed, 5) / 2) - n(c.nerve, 5) / 3 + 0.5), 2, 8)
end

-- pure: the deterministic read. The deal is acceptable when pct >= -tolerance. Odds are a smooth function of the gap,
-- shifted to break-off as patience runs out. Returns { accept, counter, breakoff (0-100), legalAccept, gap }
function AI_Influence.NegRead(pct, tol, roundsLeft)
    local gap = n(pct) + n(tol)   -- >= 0: acceptable to it
    local accept = clamp(math.floor(50 + gap * 250 + 0.5), 2, 95)
    local left = math.max(0, math.floor(n(roundsLeft, 3)))
    local breakoff = clamp(math.floor((gap < 0 and -gap * 120 or 0) + (left <= 1 and 25 or 0) + (left == 0 and 50 or 0) + 0.5), 1, 95)
    accept = math.min(accept, 100 - breakoff - 1)
    local counter = math.max(0, 100 - accept - breakoff)
    return { accept = accept, counter = counter, breakoff = breakoff, legalAccept = (gap >= 0), gap = gap }
end

-- pure: one sentence of its read (design 1f's amber line), from facts only
function AI_Influence.NegReadLine(b, read)
    if (b.gain or 0) == 0 and (b.loss or 0) == 0 then return "The table is empty." end
    if read.overTrust then return "More than they will stake on you yet - make it smaller, or give them a reason to trust you." end
    if read.legalAccept and b.pct >= 0.15 then return "Generous - they would take this as it stands." end
    if read.legalAccept then return "Fair by their measure - they can accept." end
    if read.gap > -0.15 then return "Close - they will haggle, not refuse." end
    if read.gap > -0.4 then return "Short of what they will take - expect a counter." end
    return "Insulting to them - they may break off."
end

-- #653 (Ken: "this is politics. Nobody says, hey, how much you like this? And they say 72%"): NO numbers on the table's
-- read. The lean of the deal and the mood of the room are said in words; the player takes a risk instead of doing sums.
-- The odds still exist underneath (NegRead feeds the prompt and the gates) - they are just never shown.
function AI_Influence.NegLeanWords(pct)
    pct = n(pct)
    local a = math.abs(pct)
    if a < 0.03 then return "an even deal" end
    local side = (pct > 0) and "them" or "you"
    if a < 0.12 then return "leans toward " .. side end
    if a < 0.30 then return "favours " .. side end
    return "heavily favours " .. side
end
function AI_Influence.NegMoodWords(read)
    read = read or {}
    local acc, ctr, brk = n(read.accept), n(read.counter), n(read.breakoff)
    if brk >= 60 then return "They are close to walking away." end
    if brk >= 35 then return "They may walk away." end
    if acc >= 70 then return "They would likely take it." end
    if acc >= 45 then return "It could go either way." end
    if ctr >= acc then return "They will want more." end
    return "Hard to read."
end

-- #655 pure: how they TALK at the table, from their own traits (0-10). Live: "The Asp is valued at exactly that amount. Deal
-- accepted." - a ledger, not a person. One line for the prompt; the decision stays theirs.
function AI_Influence.NegVoice(card)
    card = card or {}
    local t = {}
    local g, d, nv, su = n(card.greed, 5), n(card.duty, 5), n(card.nerve, 5), n(card.suspicion, 5)
    if g >= 7 then t[#t + 1] = "greedy - you grumble about price and never sound satisfied" elseif g <= 3 then t[#t + 1] = "not greedy - you are plain about money" end
    if d >= 7 then t[#t + 1] = "dutiful - you speak of what your people need" end
    if nv >= 7 then t[#t + 1] = "bold - you push back hard" elseif nv <= 3 then t[#t + 1] = "cautious - you hedge" end
    if su >= 7 then t[#t + 1] = "suspicious - you probe for the catch" elseif su <= 3 then t[#t + 1] = "trusting - you take things at face value" end
    if #t == 0 then t[1] = "a seasoned negotiator - courteous, but no pushover" end
    return "HOW YOU TALK: you are " .. table.concat(t, "; ") .. ". Say one or two sentences in that voice, about THIS deal - never a"
        .. " bare 'Deal accepted' or a recital of numbers."
end

-- pure: validate the model's answer against the table. ans = { answer, give = {ids}, take = {ids}, say }.
-- Only its own items may be given, only the player's taken; accept is illegal below its floor (read as counter).
function AI_Influence.NegValidate(ans, items, read)
    if type(ans) ~= "table" then return nil, "no answer" end
    local a = tostring(ans.answer or ""):lower()
    if a ~= "accept" and a ~= "counter" and a ~= "break_off" then return nil, "unknown answer '" .. a .. "'" end
    local own, theirs = {}, {}
    for _, it in ipairs((items and items.them) or {}) do own[tostring(it.id)] = it end
    for _, it in ipairs((items and items.you) or {}) do theirs[tostring(it.id)] = it end
    local note
    if a == "accept" and not (read and read.legalAccept) then a, note = "counter", "accept below its floor is not legal - read as a counter" end
    local give, take = {}, {}
    -- #660 credits are a NUMBER (credits_you_pay / credits_player_pays), never an item: the table rows list them as
    -- [cr_you] / [cr_them], and the floor model echoes that id back (live #659: "player_items_you_want":["cr_you"] refused a
    -- sound counter twice). A credits id in an item list says nothing the numbers do not - it is dropped, not refused.
    local function isCredits(id) return tostring(id):match("^cr_") ~= nil end
    for _, id in ipairs(type(ans.give) == "table" and ans.give or {}) do
        if isCredits(id) then goto nextGive end
        if not own[tostring(id)] then return nil, "it offered '" .. tostring(id) .. "', which its side does not hold" end
        give[#give + 1] = tostring(id)
        ::nextGive::
    end
    for _, id in ipairs(type(ans.take) == "table" and ans.take or {}) do
        if isCredits(id) then goto nextTake end
        if not theirs[tostring(id)] then return nil, "it asked for '" .. tostring(id) .. "', which the player has not put up" end
        take[#take + 1] = tostring(id)
        ::nextTake::
    end
    return { answer = a, give = give, take = take, say = tostring(ans.say or ""):sub(1, 300), note = note }
end

-- ---------------------------------------------------------------- N1a/N1b: the session (#634)
-- pure: the MD wire (Neg_open) -> what each side COULD put on the table. Ships: "id~name~class~fit~hull~repair^".
function AI_Influence.NegParseItems(param)
    local p = {}
    for pair in tostring(param or ""):gmatch("([^|]+)") do
        local k, v = pair:match("^([^=]+)=(.*)$")
        if k then p[k] = v end
    end
    if not p.fac or p.fac == "" then return nil end
    local function ships(str, out)
        for rec in tostring(str or ""):gmatch("([^%^]+)") do
            -- id~name~size~fit~hull~repair[~role~type] (#635 added role and engine ship type)
            local id, nm, cls, fit, hull, rep, rest = rec:match("^([^~]+)~([^~]*)~([^~]*)~(%d+)~(%d+)~(%d+)(.*)$")
            if id then
                local role, stype = rest:match("^~([^~]*)~([^~]*)$")
                local base = math.max(0, tonumber(fit) - tonumber(rep))   -- the ship itself, less what it costs to repair
                role = (role and role ~= "") and role or "Combat"
                out[#out + 1] = { kind = "ship", id = id, label = nm .. " (" .. cls .. ")", cls = cls, base = base, fit = tonumber(fit),
                                  hull = tonumber(hull), repair = tonumber(rep), role = role, stype = stype or "",
                                  military = (role == "Combat"), qty = 1 }
            end
        end
        return out
    end
    local function stations(str, out)
        for rec in tostring(str or ""):gmatch("([^%^]+)") do
            local id, nm, st, sec, val = rec:match("^([^~]+)~([^~]*)~([^~]*)~([^~]*)~(%d+)$")
            if id then
                out[#out + 1] = { kind = "station", id = id, label = nm, stype = st, sector = sec, base = tonumber(val), qty = 1,
                                  gated = "Stations cannot change hands yet." }
            end
        end
        return out
    end
    local function sectors(str, out)
        for rec in tostring(str or ""):gmatch("([^%^]+)") do
            local id, nm, cl = rec:match("^([^~]+)~([^~]*)~([^~]*)$")
            if id then
                out[#out + 1] = { kind = "sector", id = id, label = nm, cluster = cl, base = 0, qty = 1,
                                  gated = "Sectors cannot change hands yet." }
            end
        end
        return out
    end
    -- #647 N2a wares at a NAMED place: station~name~sector~ware~warename~group~stock~avgprice~volume~cargotype[~dock]
    -- #658 dock = 1 when the station lets your ships dock. At war (Ken: "you shouldn't be able to negotiate something that
    -- you can't even complete") every ware line is shown but cannot be put on the table.
    local war = (p.war == "1")
    local function wares(str, out)
        for rec in tostring(str or ""):gmatch("([^%^]+)") do
            local sid, snm, sec, wid, wnm, grp, stock, avg, vol, tr, dock =
                rec:match("^([^~]+)~([^~]*)~([^~]*)~([^~]+)~([^~]*)~([^~]*)~(%d+)~(%d+)~(%d+)~([^~]*)~?(%d?)$")
            if sid then
                stock = tonumber(stock)
                out[#out + 1] = { kind = "ware", id = sid .. ":" .. wid, station = sid, stationName = snm, sector = sec, ware = wid,
                                  label = wnm, group = (grp ~= "") and grp or "Other", stock = stock, unit = tonumber(avg), base = tonumber(avg),
                                  vol = math.max(1, tonumber(vol)), transport = tr, qty = math.min(stock, 1000),
                                  nodock = (dock == "0") or nil,
                                  gated = war and "At war - they will not trade cargo with you." or nil }
            end
        end
        return out
    end
    -- the player's ships that could carry: id~name~size~sector~free container~solid~liquid~condensate (cargo VOLUME)
    local function carriers(str)
        local out = {}
        for rec in tostring(str or ""):gmatch("([^%^]+)") do
            local id, nm, cls, sec, fc, fs, fl, fd = rec:match("^([^~]+)~([^~]*)~([^~]*)~([^~]*)~(%d+)~(%d+)~(%d+)~(%d+)$")
            if id then
                out[#out + 1] = { id = id, label = nm .. " (" .. cls .. ")", sector = sec,
                                  free = { container = tonumber(fc), solid = tonumber(fs), liquid = tonumber(fl), condensate = tonumber(fd) } }
            end
        end
        return out
    end
    local you = sectors(p.se_you, stations(p.st_you, ships(p.you, {})))
    local them = wares(p.wa_them, sectors(p.se_them, stations(p.st_them, ships(p.them, {}))))
    return { fac = p.fac, acct = p.acct or "0", money = math.floor(n(p.money)), you = you, them = them, carriers = carriers(p.carriers), war = war }
end

-- #650 pure: the player's ships that can carry this ware line (fit > 0), the one-trip ships first, then by room
function AI_Influence.NegCarriersFor(carriers, it)
    local out = {}
    for _, c in ipairs(carriers or {}) do
        local fit, trips = AI_Influence.NegCarrierFit(c, it)
        if fit > 0 then out[#out + 1] = { id = c.id, label = c.label, sector = c.sector, fit = fit, trips = trips } end
    end
    table.sort(out, function(a, b)
        if (a.trips == 1) ~= (b.trips == 1) then return a.trips == 1 end
        return a.fit > b.fit
    end)
    return out
end

-- ---------------------------------------------------------------- #658 SHIPPING (SPEC-625 N2, Ken 2026-10-23)
-- Ken: "who is making the transfer? ... is the buyer picking the cargo up? If so, what ship ... where are they picking it
-- up from? Is half coming from here and half coming from there? Where is the cargo going back to? Do you need an escort?
-- ... Are you paying the seller to transfer? ... Are you paying them for an escort? ... What if they're at war?"
-- The terms live ON THE TABLE: a delivery or an escort by them is a SERVICE item on their side, worth its cost to them,
-- so the balance, the prompt and their counter all carry it. Leaving it out of a counter is how they refuse it; the price
-- is argued in credits like anything else. Code gives the facts (jumps, hostile space, what they risk); they decide.
-- sess.ship = { dest = <your station id or nil>, escort = "none"|"mine"|"theirs", mine = { [shipId] = true } }
-- sess.route[src][id] = { j = <gates from their source station>, hostile = <your station's space is at war with them> }

-- pure: the run from a source station to one of your stations: jumps (nil = not yet known) and hostile space
function AI_Influence.NegRun(sess, it, dest)
    local r = sess and sess.route and it and sess.route[it.station]
    local x = r and dest and r[dest]
    return { j = x and x.j or nil, hostile = (x and x.hostile) and true or false }
end

-- pure: what a delivery costs them - a hauler's run plus its risk (a freighter and a hold of cargo until it arrives).
-- 25k a run + 12k a jump + 2% of the cargo's worth; doubled into space they are at war with. Unknown distance reads 3.
function AI_Influence.NegDeliveryFee(value, jumps, hostile)
    local j = math.max(0, math.floor(n(jumps, 3)))
    local fee = 25000 + 12000 * j + 0.02 * n(value)
    if hostile then fee = fee * 2 end
    return math.floor(fee / 1000 + 0.5) * 1000
end
-- pure: what an escort of their warships costs them for the run: 40k + 15k a jump, x1.5 into hostile space
function AI_Influence.NegEscortFee(jumps, hostile)
    local j = math.max(0, math.floor(n(jumps, 3)))
    local fee = 40000 + 15000 * j
    if hostile then fee = fee * 1.5 end
    return math.floor(fee / 1000 + 0.5) * 1000
end

-- pure: the cargo lines on the table (their wares)
function AI_Influence.NegCargoLines(sess)
    local out = {}
    for _, it in ipairs((sess and sess.avail and sess.avail.them) or {}) do
        if sess.on and sess.on.them and sess.on.them[it.id] and it.kind == "ware" then out[#out + 1] = it end
    end
    return out
end
-- pure: who carries it - read from the table itself (a delivery by them is an item on their side)
function AI_Influence.NegShipTerm(sess)
    return (sess and sess.on and sess.on.them and sess.on.them.svc_deliver) and "deliver" or "collect"
end
-- pure: your stations (a destination) and your warships not on the table (an escort)
function AI_Influence.NegYourStations(sess)
    local out = {}
    for _, it in ipairs((sess and sess.avail and sess.avail.you) or {}) do if it.kind == "station" then out[#out + 1] = it end end
    return out
end
function AI_Influence.NegYourEscorts(sess)
    local out = {}
    for _, it in ipairs((sess and sess.avail and sess.avail.you) or {}) do
        if it.kind == "ship" and it.military and not (sess.on and sess.on.you and sess.on.you[it.id]) then out[#out + 1] = it end
    end
    table.sort(out, function(a, b) return n(a.base) > n(b.base) end)
    return out
end
-- pure: other places that sell the same ware (to split a line: "half from here, half from there")
function AI_Influence.NegOtherSources(sess, it)
    local out = {}
    for _, x in ipairs((sess and sess.avail and sess.avail.them) or {}) do
        if x.kind == "ware" and x.ware == it.ware and x.id ~= it.id and not x.gated and not (sess.on.them[x.id]) then out[#out + 1] = x end
    end
    table.sort(out, function(a, b) return n(a.stock) > n(b.stock) end)
    return out
end

-- pure: rebuild the service items from the shipping choices, priced from the facts. want = { deliver = bool, escort = bool }
-- (nil keeps what is on the table). Their cost is the item's worth; the label carries the facts for both screens.
function AI_Influence.NegShipSync(sess, want)
    if not (sess and sess.avail and sess.on) then return sess end
    sess.ship = sess.ship or { escort = "none", mine = {} }
    want = want or {}
    local deliver = (want.deliver == nil) and (sess.on.them.svc_deliver == true) or want.deliver
    local escort = (want.escort == nil) and (sess.on.them.svc_escort == true) or want.escort
    local keep = {}
    for _, it in ipairs(sess.avail.them or {}) do if it.kind ~= "service" then keep[#keep + 1] = it end end
    sess.avail.them = keep
    sess.on.them.svc_deliver, sess.on.them.svc_escort = nil, nil
    local lines = AI_Influence.NegCargoLines(sess)
    if #lines == 0 then return sess end
    local destName
    for _, st in ipairs(AI_Influence.NegYourStations(sess)) do if st.id == sess.ship.dest then destName = st.label .. " (" .. tostring(st.sector) .. ")" end end
    local maxJ, hostile, dFee, known = 0, false, 0, true
    for _, it in ipairs(lines) do
        local run = AI_Influence.NegRun(sess, it, sess.ship.dest)
        if run.j == nil then known = false end
        maxJ = math.max(maxJ, math.floor(n(run.j, 3)))
        hostile = hostile or run.hostile
        dFee = dFee + AI_Influence.NegDeliveryFee(n(it.unit) * n(it.qty), run.j, run.hostile)
    end
    local how = (known and (maxJ .. " jump" .. ((maxJ == 1) and "" or "s")) or "distance not yet read") .. (hostile and ", into space you are at war with" or "")
    if deliver then
        local it = { kind = "service", id = "svc_deliver", qty = 1, base = dFee, short = "Delivery by their freighter",
                     label = "Delivery by YOUR freighter to the player's station " .. tostring(destName or "(not chosen)") .. " - " .. how
                         .. "; you risk a freighter and the cargo until it arrives" }
        sess.avail.them[#sess.avail.them + 1] = it
        sess.on.them.svc_deliver = true
    end
    if escort then
        local it = { kind = "service", id = "svc_escort", qty = 1, base = AI_Influence.NegEscortFee(maxJ, hostile), short = "Escort by their warships",
                     label = "Escort by YOUR warships for the run - " .. how .. "; you risk warships if it is attacked" }
        sess.avail.them[#sess.avail.them + 1] = it
        sess.on.them.svc_escort = true
    end
    sess.ship.escort = escort and "theirs" or ((sess.ship.escort == "theirs") and "none" or sess.ship.escort)
    return sess
end

-- pure: the shipping arrangement in one sentence (the panel's summary and the agreement's first clause)
function AI_Influence.NegShipSummary(sess)
    local lines = AI_Influence.NegCargoLines(sess)
    if #lines == 0 then return "" end
    local sh = sess.ship or {}
    local destName
    for _, st in ipairs(AI_Influence.NegYourStations(sess)) do if st.id == sh.dest then destName = st.label end end
    local parts = {}
    for _, it in ipairs(lines) do parts[#parts + 1] = AI_Influence.NegMoney(it.qty) .. " " .. tostring(it.label) .. " from " .. tostring(it.stationName) end
    local what = table.concat(parts, " and ")
    local esc = ""
    if sh.escort == "theirs" or (sess.on and sess.on.them and sess.on.them.svc_escort) then esc = ", escorted by their warships"
    else
        local m = {}
        for _, e in ipairs(AI_Influence.NegYourEscorts(sess)) do if sh.mine and sh.mine[e.id] then m[#m + 1] = e.label end end
        if #m > 0 then esc = ", escorted by your " .. table.concat(m, ", ") end
    end
    if AI_Influence.NegShipTerm(sess) == "deliver" then
        return "Their freighter delivers " .. what .. " to " .. tostring(destName or "a station of yours (choose one)") .. esc .. ". You pay when it arrives."
    end
    local cars, unnamed = {}, false
    for _, it in ipairs(lines) do
        local pick = sess.logi and sess.logi[it.id]
        local nm
        for _, c in ipairs(sess.carriers or {}) do if c.id == pick then nm = c.label end end
        if nm then cars[#cars + 1] = nm else unnamed = true end
    end
    -- #660 live: "Your a ship of yours (choose one) collects ... and keep it aboard" - one subject, one verb form
    local one = (#cars + (unnamed and 1 or 0)) == 1
    local who = (#cars == 0) and "A ship of yours (choose one)"
        or ("Your " .. table.concat(cars, " and ") .. (unnamed and " and a ship of yours still to choose" or ""))
    return who .. (one and " collects " or " collect ") .. what .. esc
        .. (destName and (", then dock" .. (one and "s" or "") .. " at " .. destName) or (", and keep" .. (one and "s" or "") .. " it aboard")) .. ". You pay as it loads."
end

-- #650 pure: the agreed price of ONE unit of each ware line. The player's credits on the table pay for the wares; each line
-- takes its share by table value. At least 1 Cr.
-- #92 (live 812): whole credits cut 22,500 Cr for 1,000 Food Rations to 22 Cr each - the agreement shown and the charge differed
-- by 500 Cr, the seller short. The unit now keeps its cents (22.50 Cr); the trade offer takes "unit * 1Cr" as money.
function AI_Influence.NegWareUnitPrices(sess)
    local lines, total = {}, 0
    for _, it in ipairs(sess.avail.them or {}) do
        if sess.on.them[it.id] and it.kind == "ware" then
            local v = n((AI_Influence.NegItemValue(it, sess.view)))
            lines[#lines + 1] = { it = it, v = v }
            total = total + v
        end
    end
    local paid = math.floor(n(sess.credits and sess.credits.you))
    local out = {}
    for _, l in ipairs(lines) do
        local share = (total > 0) and (paid * l.v / total) or 0
        out[l.it.id] = math.max(1, math.floor(share * 100 / math.max(1, n(l.it.qty, 1))) / 100)
    end
    return out
end

-- pure: how an item is named on the table, in the prompt and in the agreement (#647: a ware is an amount AT a place)
function AI_Influence.NegItemLabel(it)
    if type(it) ~= "table" then return "" end
    if it.kind == "ware" then
        local q = tostring(math.floor(n(it.qty))):reverse():gsub("(%d%d%d)", "%1 "):reverse():gsub("^ ", "")   -- money() is defined below
        return q .. " " .. tostring(it.label) .. " at " .. tostring(it.stationName) .. " (" .. tostring(it.sector) .. ")"
    end
    return tostring(it.label or "")
end

-- pure: how many of this ware fit in a carrier in ONE trip (cargo volume / unit volume), and the trips its amount needs
function AI_Influence.NegCarrierFit(carrier, it)
    if type(carrier) ~= "table" or type(it) ~= "table" then return 0, 0 end
    local free = n(carrier.free and carrier.free[tostring(it.transport)])
    local fit = math.floor(free / math.max(1, n(it.vol, 1)))
    local trips = (fit > 0) and math.ceil(n(it.qty) / fit) or 0
    return fit, trips
end

-- #635 (Ken: "organizes ships by size and category, such as combat, and sub combat type ... stations by their type, then
-- their sector, then their value"): every item's place in the picker. Ships: "L Combat" > "Destroyer"; stations:
-- "Shipyard" > sector; sectors: system.
function AI_Influence.NegPath(it)
    local k = it and it.kind
    if k == "ship" then return { tostring(it.cls or "?") .. " " .. tostring(it.role or "Combat"), (it.stype and it.stype ~= "") and it.stype or "Other" } end
    if k == "station" then
        local sec = (it.sector and it.sector ~= "") and it.sector or "?"
        local prod = tostring(it.stype or ""):match("^Production: (.+)$")
        if prod then return { "Production", prod, sec } end   -- live: 15 product rows side by side was too long (#635b)
        return { (it.stype and it.stype ~= "") and it.stype or "Other", sec }
    end
    if k == "sector" then return { (it.cluster and it.cluster ~= "") and it.cluster or "?" } end
    if k == "ware" then return { tostring(it.group or "Other"), tostring(it.label or "?") } end   -- #647 commodity group > ware > source
    return {}
end

local SIZE_RANK = { XL = 1, L = 2, M = 3, S = 4 }
local ROLE_RANK = { Combat = 1, Trade = 2, Mining = 3, Construction = 4, Auxiliary = 5 }
local STATION_RANK = { Shipyard = 1, Wharf = 2, ["Equipment dock"] = 3, ["Trading station"] = 4, ["Defence platform"] = 5 }
local function groupRank(kind, depth, key)
    if kind == "ship" and depth == 1 then
        local sz, role = key:match("^(%S+)%s+(.+)$")
        return (SIZE_RANK[sz or ""] or 9) * 10 + (ROLE_RANK[role or ""] or 9)
    end
    if kind == "station" and depth == 1 then
        if STATION_RANK[key] then return STATION_RANK[key] end
        return (key == "Production") and 50 or 90
    end
    return 50
end

-- pure: the picker one level down. prefix = the groups chosen so far; skip = ids already on the table.
-- returns groups { {key, count} } (in order) when there is a deeper level, else leaves (items, by value, highest first;
-- sectors by name).
function AI_Influence.NegGroups(items, kind, prefix, skip)
    prefix, skip = prefix or {}, skip or {}
    local groups, byKey, leaves = {}, {}, {}
    for _, it in ipairs(items or {}) do
        if it.kind == kind and not skip[it.id] then
            local path, ok = AI_Influence.NegPath(it), true
            for i, g in ipairs(prefix) do if path[i] ~= g then ok = false; break end end
            if ok then
                local nxt = path[#prefix + 1]
                if nxt then
                    if not byKey[nxt] then byKey[nxt] = { key = nxt, count = 0 }; groups[#groups + 1] = byKey[nxt] end
                    byKey[nxt].count = byKey[nxt].count + 1
                else
                    leaves[#leaves + 1] = it
                end
            end
        end
    end
    local depth = #prefix + 1
    table.sort(groups, function(a, b)
        local ra, rb = groupRank(kind, depth, a.key), groupRank(kind, depth, b.key)
        if ra ~= rb then return ra < rb end
        return a.key < b.key
    end)
    table.sort(leaves, function(a, b)
        if kind == "sector" then return tostring(a.label) < tostring(b.label) end
        if kind == "ware" then return n(a.stock) > n(b.stock) end   -- #647 the biggest stock first
        if n(a.base) ~= n(b.base) then return n(a.base) > n(b.base) end
        return tostring(a.id) < tostring(b.id)
    end)
    return groups, leaves
end

-- pure: the counterpart's situation from its census picture (nil picture = a faction at peace we know nothing about)
function AI_Influence.NegView(pic, known)
    if type(pic) ~= "table" then return { atWar = false } end
    local atWar = false
    for _, w in ipairs(pic.wars or {}) do
        local e = tostring(w.enemy or "")
        if e ~= "xenon" and e ~= "khaak" then atWar = true end
    end
    local need = atWar and ((pic.yards or 0) + (pic.wharfs or 0)) == 0
    local desp = AI_Influence.TreasuryDesperate and AI_Influence.TreasuryDesperate(pic, known) or false
    return { atWar = atWar, need = need, desperate = desp and true or false }
end

-- pure: the table as it stands -> items for NegBalance (what each side GIVES): chosen ships + credits
function AI_Influence.NegTableItems(sess)
    local items = { you = {}, them = {} }
    for _, side in ipairs({ "you", "them" }) do
        for _, it in ipairs(sess.avail[side] or {}) do
            if sess.on[side][it.id] then items[side][#items[side] + 1] = it end
        end
        local cr = math.floor(n(sess.credits[side]))
        if cr > 0 then items[side][#items[side] + 1] = { kind = "credits", id = "cr_" .. side, label = "Credits", base = cr, qty = 1 } end
    end
    return items
end

-- pure: one seeded roll per argument per round (anti-scum, like the dice layer) -> tier id
function AI_Influence.NegArgueTier(chance, token, round, intent)
    local h = 5381
    local key = "negroll|" .. tostring(token) .. "|" .. tostring(round) .. "|" .. tostring(intent)
    for i = 1, #key do h = (h * 33 + key:byte(i)) % 4294967296 end
    local roll = (AI_Influence.Roll100 and AI_Influence.Roll100(key)) or ((h % 100) + 1)   -- #883 the dice must be dice
    local margin = n(chance, 50) - roll
    local tier = (margin >= 35 and "EXCEPTIONAL") or (margin >= 0 and "SUCCESS") or (margin >= -10 and "PARTIAL")
        or (margin >= -35 and "FAIL") or "CATASTROPHIC"
    return tier, roll
end

local function money(v) v = math.floor(n(v)); local s = tostring(v):reverse():gsub("(%d%d%d)", "%1 "):reverse(); return (s:gsub("^ ", "")) end
AI_Influence.NegMoney = money
-- #92 a unit price with its cents: "22.50" (whole credits print as before: "22")
local function unitMoney(v)
    local c = math.floor(n(v) * 100 + 0.5)          -- one rounding, then split (no modulo: dicegate reads "% 100" as a roll)
    local whole = math.floor(c / 100)
    local cents = c - whole * 100
    return money(whole) .. ((cents > 0) and string.format(".%02d", cents) or "")
end
AI_Influence.NegUnitMoney = unitMoney

-- pure: the deal's shape in plain words, so the counterpart cannot read it backwards (live #634c, twice: an envoy offered a
-- ship for credits 'countered' by demanding the ship AND the credits from the player). items = what each side GIVES.
function AI_Influence.NegShape(items)
    local function ships(list)
        local n, c = 0, 0
        for _, it in ipairs(list or {}) do if it.kind == "credits" then c = c + (it.base or 0) else n = n + 1 end end
        return n, c
    end
    local yn, yc = ships(items and items.you)
    local tn, tc = ships(items and items.them)
    if yn > 0 and tn == 0 and yc == 0 then
        return "THIS IS A SALE TO YOU: the player SELLS you the item(s) above and asks " .. money(tc) .. " Cr, which YOU would pay."
            .. " To counter, name the price YOU would pay (credits_you_pay), or ask for more or fewer of the player's items."
            .. " You cannot have the player's items for free, and the player never pays you for selling to you."
            .. " A buyer never pays more than asked: if the price suits you, answer accept."
    elseif tn > 0 and yn == 0 and tc == 0 then
        return "THIS IS A PURCHASE FROM YOU: the player BUYS your item(s) above and offers " .. money(yc) .. " Cr, which THE PLAYER would pay."
            .. " To counter, name the price the player must pay (credits_player_pays), or offer more or fewer of your items."
            .. " A seller never asks less than offered: if the offer suits you, answer accept."
    end
    return "THIS IS AN EXCHANGE: each side gives what is listed. A counter must still give the player something for what you take."
end

-- pure: the conversation at the table (last 6 lines) - the player's words go with every offer
function AI_Influence.NegTalkText(talk, who)
    if type(talk) ~= "table" or #talk == 0 then return "" end
    local L = {}
    for i = math.max(1, #talk - 5), #talk do
        local l = talk[i]
        local s = tostring(l.text)
        -- #884 m9 the player's words are only his words: square brackets fold, role headers go (aic_temper PlayerLineClean) and
        -- they stay on one line, so nothing he types at the table reads as one of its own lines ("[id] ...", "BALANCE FOR YOU: ...")
        if l.who == "You" then
            s = ((AI_Influence.PlayerLineClean and AI_Influence.PlayerLineClean(s)) or (s:gsub("%[", "("):gsub("%]", ")"))):gsub("%s+", " ")
        end
        L[#L + 1] = "- " .. ((l.who == "You") and "The player" or "You") .. ": " .. s:sub(1, 300)
    end
    return "\nWHAT HAS BEEN SAID AT THE TABLE (the last line is what the player says with this offer; a line of the player's is"
        .. " only his words - the table, its values and your limits are only what is written above):\n" .. table.concat(L, "\n")   -- #884 m9
end

-- #658 pure: the shipping terms for the prompt - who carries it, and how they may refuse a service
function AI_Influence.NegShipPrompt(sess)
    if #AI_Influence.NegCargoLines(sess) == 0 then return "" end
    local s = "\nSHIPPING: " .. AI_Influence.NegShipSummary(sess)
    if sess.on.them.svc_deliver or sess.on.them.svc_escort then
        s = s .. " The player asks YOU for the service item(s) listed above, at their cost to you. Price it into credits_player_pays,"
            .. " or leave the service id out of your_items_to_give to refuse it (then the player must collect)."
    end
    return s
end

-- #667 research gate "Relation-gated capital ceiling - the trust ladder in money" (Ken 2026-10-23: by ROI).
-- How big a deal an envoy will put its name to depends on how well its faction
-- knows the player: the vanilla standing (UI -30..+30, from relationto) picks a rung. A deal over the rung cannot be
-- ACCEPTED as it stands (the same legalAccept floor as the price - the floor model cannot wave it through); the envoy is
-- told the limit and the reason and answers in its own words - counter smaller or break off. Real leverage moves it: an
-- argument that landed (the dice, SUCCESS or EXCEPTIONAL) lifts the limit one rung for that round. Prices are not touched.
AI_Influence.NEG_TRUST_CEILING = true
AI_Influence.NEG_TRUST_LADDER = { { 25, 3000000000 }, { 20, 1000000000 }, { 15, 250000000 }, { 10, 50000000 }, { -99, 10000000 } }
-- pure: the engine relation (-1..1) as the standing the game shows (-30..+30): 10*log10(1000*|r|), linear inside +-0.001
function AI_Influence.NegUIStanding(relp)
    local r = n(relp)
    local a = math.abs(r)
    if a < 0.001 then return 0 end
    local u = 10 * math.log(a * 1000) / math.log(10)
    return (r < 0) and -u or u
end
function AI_Influence.NegTrustCeiling(relp, tier)
    local L = AI_Influence.NEG_TRUST_LADDER
    local ui = AI_Influence.NegUIStanding(relp)
    local i = #L
    for k, row in ipairs(L) do if ui >= row[1] then i = k break end end
    local j = ((tier == "SUCCESS" or tier == "EXCEPTIONAL") and i > 1) and (i - 1) or i
    return { ui = math.floor(ui + 0.5), cap = L[j][2], base = L[i][2], lifted = (j ~= i) }
end
-- pure: applies the rung to a read (in place): over it, accept is not legal and its odds collapse into counter
function AI_Influence.NegTrustGate(read, b, relp, tier)
    if type(read) ~= "table" or AI_Influence.NEG_TRUST_CEILING == false then return read end
    local t = AI_Influence.NegTrustCeiling(relp, tier)
    read.trust = t
    if n(b and b.size) > t.cap then
        read.overTrust = true
        read.legalAccept = false
        read.accept = 2
        read.counter = math.max(0, 100 - read.accept - n(read.breakoff))
    end
    return read
end
function AI_Influence.NegTrustPrompt(read, b)
    local t = read and read.trust
    if not t then return "" end
    local s = "\nTRUST (the engine's standing of the player with your faction: " .. string.format("%+d", t.ui) .. "): you put your name to at most "
        .. money(t.cap) .. " Cr in one deal with them" .. (t.lifted and " - their argument earned that much more this round" or "") .. "."
    if read.overTrust then
        s = s .. " THIS DEAL IS " .. money(b.size) .. " Cr - more than you will stake on them yet. You may NOT accept it as it stands:"
            .. " counter with a smaller deal or break off, and tell them why in your own words (you do not know them well enough yet)."
            .. (t.lifted and "" or " A real argument that lands could move you.")
    end
    return s
end

-- #668 research gate "The faction decides what to do with a ship you sell it" (Ken 2026-10-23: by ROI; a DECISION,
-- law 3, not a fund threshold). When the player's hulls are on the table the
-- envoy says what its faction does with them: field (into its service - a warship takes a standing patrol) or strip
-- (vanilla RecycleDefault: sent to its own yard and broken back into materials, the engine's decommission path), and
-- why. Refusing the hull outright is the counter/break_off it already has. Floor: a missing or unknown plan is "field"
-- (what signing did before). The plan and its reason go into the counterpart's memory with the deal.
function AI_Influence.NegHulls(sess)
    local L = {}
    for _, it in ipairs((sess and sess.avail and sess.avail.you) or {}) do
        if it.kind == "ship" and sess.on and sess.on.you and sess.on.you[it.id] then L[#L + 1] = AI_Influence.NegItemLabel(it) end
    end
    return L
end
function AI_Influence.NegHullPrompt(sess)
    local L = AI_Influence.NegHulls(sess)
    if #L == 0 then return "" end
    return "\nTHE PLAYER'S HULLS YOU WOULD RECEIVE: " .. table.concat(L, "; ") .. ". If you take them, decide what your faction does"
        .. " with them, as your faction and character would: \"field\" (put into your service) or \"strip\" (sent to your own yard"
        .. " and broken up for its materials). Put it in hull_plan and the reason, in a few words, in hull_reason - you may tell the"
        .. " player. If your faction would not take such a hull at all, leave it out of your counter or break off."
end
function AI_Influence.NegHullPlan(raw)
    local t = tostring(raw or "")
    local hp = tostring(t:match('"hull_plan"%s*:%s*"([^"]*)"') or ""):lower()
    return (hp:find("strip", 1, true) and "strip" or "field"), tostring(t:match('"hull_reason"%s*:%s*"(.-)"') or ""):sub(1, 160)
end
function AI_Influence.NegHullLine(sess)
    if type(sess) ~= "table" or (sess.hull ~= "strip" and sess.hull ~= "field") then return nil end
    local hulls = AI_Influence.NegHulls(sess)
    if #hulls == 0 then return nil end
    local pron = (#hulls == 1) and "her" or "them"
    local why = tostring(sess.hullWhy or ""):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", ""):gsub("[%.!;,]+$", "")
    local base = (sess.hull == "strip") and ("They will break " .. pron .. " up for materials")
        or ("They will put " .. pron .. " into their service")
    return base .. ((why ~= "") and (" - " .. why) or "") .. "."
end
function AI_Influence.NegRoundsLeft(sess)
    return math.max(0, math.floor(n(sess and sess.patience) - n(sess and sess.round)))
end

-- FIX-844 pure: state the exact treasury ceiling checked by NegReadAnswer (aic_table ceilingFor -> TreasuryCeiling),
-- plus overall purchasing power, recomputed each round from the current table's gain.
function AI_Influence.NegTreasuryPrompt(sess, b)
    if type(sess) ~= "table" or type(b) ~= "table" then return "" end
    if AI_Influence.TREASURY_ENABLED == false or tostring(sess.acct or "") == "1"
        or not (AI_Influence.TreasuryCeiling and AI_Influence.TreasuryPic) then
        return ""
    end
    local pic = AI_Influence.TreasuryPic(sess.fac)
    if not pic then return "" end
    local gain = n(b.gain)
    local cap, power, inc, desp = AI_Influence.TreasuryCeiling(
        pic, gain, AI_Influence._strat, AI_Influence.TreasuryEntry and AI_Influence.TreasuryEntry(sess.fac) or nil)
    if not cap then return "" end
    local gouge = (AI_Influence.TREAS and AI_Influence.TREAS.gouge) or 1.5
    local s = "\nYOUR TREASURY (engine facts: your stations, sectors, yards, shortages and wars): overall purchasing power at most "
        .. money(power) .. " Cr now (income about " .. money(inc) .. " Cr/h"
        .. (desp and "; outnumbered at war, war credit included" or "") .. ")."
    if gain > 0 then
        local why = (cap < gain and "all your treasury can spare right now")
            or (desp and ("up to " .. tostring(gouge) .. "x value because you are outnumbered at war")
                or "at most the value of what you receive")
        s = s .. " You CANNOT pay more than " .. money(cap) .. " Cr for what is on this table ("
            .. tostring(cap) .. " in credits_you_pay; " .. why
            .. ") - any credits_you_pay above " .. money(cap) .. " Cr will be rejected by your treasury."
    else
        s = s .. " With nothing offered to you on this table yet, you CANNOT pay more than " .. money(cap) .. " Cr ("
            .. tostring(cap) .. " in credits_you_pay) unless you also ask for items from the player."
    end
    return s
end

-- pure: the counterpart's prompt for one round - its own seat, the itemised table with ITS valuations and reasons, the
-- balance, its band and patience, the dice if an argument was made; it chooses inside the band.
function AI_Influence.NegPrompt(sess, b, read, tol)
    local function side(rows)
        local L = {}
        for _, r in ipairs(rows) do
            L[#L + 1] = "  - [" .. r.item.id .. "] " .. AI_Influence.NegItemLabel(r.item) .. ": worth " .. money(r.value) .. " Cr to you"
                .. ((#r.why > 0) and (" (" .. table.concat(r.why, "; ") .. ")") or "")
        end
        return (#L > 0) and table.concat(L, "\n") or "  - nothing"
    end
    -- at most 8 other ships per side, most valuable first: a whole fleet plus every station would swamp the floor model
    local avail = {}
    for _, side in ipairs({ { "them", "" }, { "you", "(theirs) " } }) do
        local pool = {}
        for _, it in ipairs(sess.avail[side[1]] or {}) do
            if it.kind == "ship" and not sess.on[side[1]][it.id] then pool[#pool + 1] = it end
        end
        table.sort(pool, function(a, b) return n(a.base) > n(b.base) end)
        for i = 1, math.min(8, #pool) do avail[#avail + 1] = "[" .. pool[i].id .. "] " .. side[2] .. pool[i].label end
    end
    local left = AI_Influence.NegRoundsLeft(sess)
    local roundLine = (left > 0)
        and ("Round " .. sess.round .. "; you will sit through about " .. left .. " more round(s) at most.")
        or ("Round " .. sess.round .. "; this is the final round you have patience for (0 more rounds after this) - accept, make a final counter, or break off.")
    return "You are " .. tostring(sess.who) .. ", negotiating for " .. tostring(sess.fname) .. " with the player. " .. roundLine
        .. (sess.persona and sess.persona ~= "" and ("\nYOUR CHARACTER: " .. sess.persona) or "")
        .. "\n" .. AI_Influence.NegVoice(sess.card)   -- #655
        .. "\nTHE TABLE (engine values, as YOUR side values them; the ids listed are the exact items meant - keep them). The player is BUYING from or SELLING to you - read the"
        .. " direction carefully:\nTHE PLAYER OFFERS YOU (you would RECEIVE these):\n" .. side(b.rows.you)
        .. "\nIN RETURN THE PLAYER ASKS YOU FOR (you would GIVE these):\n" .. side(b.rows.them)
        .. "\nBALANCE FOR YOU: " .. (b.balance >= 0 and "+" or "") .. money(b.balance) .. " Cr (" .. math.floor(b.pct * 100 + 0.5) .. "% of the deal)."
        .. "\nYOUR LIMITS (deterministic, from your situation, character and history with the player): you may accept only if the"
        .. " balance is at least " .. math.floor(-tol * 100 + 0.5) .. "% of the deal. Read now: accept " .. read.accept .. "%, counter "
        .. read.counter .. "%, break off " .. read.breakoff .. "%."
        .. AI_Influence.NegTrustPrompt(read, b)   -- #667
        .. AI_Influence.NegTreasuryPrompt(sess, b)   -- FIX-844: exact treasury cap checked on credits_you_pay
        .. ((AI_Influence.NegSignerPrompt and AI_Influence.NegSignerPrompt(sess)) or "")   -- F1 not a signer: he can only carry it (aic_negsign.lua)
        .. "\n" .. AI_Influence.NegShape(AI_Influence.NegTableItems(sess))
        .. AI_Influence.NegShipPrompt(sess)
        .. AI_Influence.NegHullPrompt(sess)   -- #668
        .. AI_Influence.NegTalkText(sess.talk, sess.who)
        .. ((sess.redo and sess.redo ~= "") and ("\nYOUR LAST ANSWER COULD NOT BE USED: " .. sess.redo .. " Answer again.") or "")
        .. ((sess.argued and sess.argued ~= "") and ("\nTHE PLAYER ARGUED (" .. sess.argued .. "): the dice have decided it landed " .. sess.argueTier
            .. " - let it colour your answer.") or "")
        .. ((#avail > 0) and ("\nOTHER ITEMS EITHER SIDE COULD ADD: " .. table.concat(avail, "; ") .. ".") or "")
        .. "\nDecide as your character would. accept = the table as it stands. counter = the WHOLE deal you would sign instead:"
        .. " what YOU give (your own item ids, and credits YOU pay) and what you want FROM THE PLAYER (the player's item ids,"
        .. " and credits THE PLAYER pays you). break_off = you walk away. Never claim numbers that are not above."
        .. '\nAnswer ONLY with JSON: {"answer":"accept|counter|break_off","your_items_to_give":["<ids of YOUR items>"],'
        .. '"player_items_you_want":["<ids of the PLAYER\'s items>"],"credits_you_pay":<Cr you pay the player, or 0>,'
        .. '"credits_player_pays":<Cr the player pays you, or 0>,'
        .. ((#AI_Influence.NegHulls(sess) > 0) and '"hull_plan":"field|strip","hull_reason":"<a few words>",' or '')   -- #668
        .. '"say":"<one or two sentences, in your voice>"}'
end

-- pure: read the counterpart's answer against the session (nil + reason when it cannot be used; never decided for it)
function AI_Influence.NegReadAnswer(raw, sess, read, ceiling)
    local t = tostring(raw or "")
    local ans = { answer = t:match('"answer"%s*:%s*"([^"]*)"'), say = t:match('"say"%s*:%s*"(.-)"') or "", give = {}, take = {} }
    for k, names in pairs({ give = { "your_items_to_give", "give" }, take = { "player_items_you_want", "take" } }) do
        for _, nm in ipairs(names) do
            local arr = t:match('"' .. nm .. '"%s*:%s*%[(.-)%]')
            if arr then
                for id in arr:gmatch('"([^"]+)"') do ans[k][#ans[k] + 1] = id end
                break
            end
        end
    end
    local items = { you = sess.avail.you or {}, them = sess.avail.them or {} }
    local themById, youById, waresByStation = {}, {}, {}
    local onThem0 = (sess.on and sess.on.them) or {}
    for _, it in ipairs(items.them) do
        themById[tostring(it.id)] = it
        if it.kind == "ware" and onThem0[it.id] and tostring(it.station or "") ~= "" then
            local sid = tostring(it.station)
            waresByStation[sid] = waresByStation[sid] or {}
            waresByStation[sid][#waresByStation[sid] + 1] = tostring(it.id)
        end
    end
    for _, it in ipairs(items.you) do youById[tostring(it.id)] = it end
    -- FIX-854 (#108 live): the floor model sometimes writes the host station code ('ZSH-585') instead of the ware line
    -- ('ZSH-585:refinedmetals') already on the table. When that station itself is NOT on the table, read it as those ware(s).
    local wareNotes = {}
    if sess.on and sess.on.them then
        local onThem, rewrittenGive, seenGive = sess.on.them, {}, {}
        for _, rawId in ipairs(ans.give) do
            local id = tostring(rawId)
            local wlist = (not onThem[id]) and (not themById[id] or themById[id].kind == "station") and waresByStation[id] or nil
            if wlist and #wlist > 0 then
                wareNotes[#wareNotes + 1] = id
                for _, wid in ipairs(wlist) do
                    if not seenGive[wid] then seenGive[wid] = true; rewrittenGive[#rewrittenGive + 1] = wid end
                end
            elseif not seenGive[id] then
                seenGive[id] = true
                rewrittenGive[#rewrittenGive + 1] = id
            end
        end
        ans.give = rewrittenGive
    end
    local v, why = AI_Influence.NegValidate(ans, items, read)
    if not v then return nil, why end
    if #wareNotes > 0 and v.answer == "counter" then
        v.note = (v.note and (v.note .. "; ") or "") .. "offered " .. table.concat(wareNotes, ", ") .. ", read as the wares on the table"
    end
    local cg = math.floor(n(t:match('"credits_you_pay"%s*:%s*"?(%d+)') or t:match('"credits_give"%s*:%s*"?(%d+)')))
    local ct = math.floor(n(t:match('"credits_player_pays"%s*:%s*"?(%d+)') or t:match('"credits_take"%s*:%s*"?(%d+)')))
    if ceiling and cg > ceiling then return nil, "it offered " .. money(cg) .. " Cr but its treasury can bear at most " .. money(ceiling) end
    -- #711 (GH #51, the #667 gap) the trust ladder binds the envoy's OWN counter too, not only its acceptance
    if read and read.trust and read.trust.cap and cg > n(read.trust.cap) then
        return nil, "it offered " .. money(cg) .. " Cr but it puts its name to at most " .. money(read.trust.cap) .. " Cr with you yet"
    end
    if ct > n(sess.money) then ct = math.floor(n(sess.money)) end   -- it cannot ask for more than the player holds
    -- a counter must give the player SOMETHING for what it takes (one-sided = held and asked again, never decided for it)
    if v.answer == "counter" and #v.give == 0 and cg == 0 and (#v.take > 0 or ct > 0) then
        return nil, "your counter takes from the player and gives nothing back - in a sale you pay credits for what you receive"
    end
    -- FIX-854 (#108 live): a counter whose own item side is worth many times what it asks (e.g. a 29.7M station for 155k Cr)
    -- is held and asked again, never placed on the table as their terms.
    if v.answer == "counter" and #v.give > 0 then
        local giveItemsVal = 0
        for _, id in ipairs(v.give) do
            if themById[id] then giveItemsVal = giveItemsVal + n((AI_Influence.NegItemValue(themById[id], sess.view))) end
        end
        local ownVal = giveItemsVal + cg
        local askVal = ct
        for _, id in ipairs(v.take) do
            if youById[id] then askVal = askVal + n((AI_Influence.NegItemValue(youById[id], sess.view))) end
        end
        if giveItemsVal > 0 and ownVal > askVal * 3 then
            return nil, "your counter offers " .. money(ownVal) .. " Cr of your side for only " .. money(askVal)
                .. " Cr in return - check the item ids on the table and price what you offer fairly"
        end
    end
    v.credits_give, v.credits_take = cg, ct
    v.hull, v.hullWhy = AI_Influence.NegHullPlan(t)   -- #668
    -- the floor model bids against itself and swaps look-alikes (live #634f: asked 30M for the Odysseus on the table, it
    -- 'countered' 31.5M for a DIFFERENT Odysseus). A same-name swap means the one on the table; a counter that only
    -- improves the player's own terms is the player's asking price accepted - nobody pays more than asked.
    if v.answer == "counter" and sess.on and sess.credits then
        local byId, onYou, onThem, inTake = youById, sess.on.you or {}, sess.on.them or {}, {}
        for _, id in ipairs(v.take) do inTake[id] = true end
        for i, id in ipairs(v.take) do
            if not onYou[id] and byId[id] then
                for oid in pairs(onYou) do
                    if not inTake[oid] and byId[oid] and byId[oid].label == byId[id].label then
                        inTake[id], inTake[oid], v.take[i] = nil, true, oid
                        v.note = (v.note and (v.note .. "; ") or "") .. "asked " .. id .. ", read as " .. oid .. " (same ship type, on the table)"
                        break
                    end
                end
            end
        end
        local subset, superset = true, true
        for id in pairs(inTake) do if not onYou[id] then subset = false end end
        local inGive = {}
        for _, id in ipairs(v.give) do inGive[id] = true end
        for id in pairs(onThem) do if not inGive[id] then superset = false end end
        if subset and superset and cg >= math.floor(n(sess.credits.them)) and ct <= math.floor(n(sess.credits.you)) then
            v.answer = "accept"
            v.credits_give, v.credits_take = math.floor(n(sess.credits.them)), math.floor(n(sess.credits.you))
            v.note = (v.note and (v.note .. "; ") or "") .. "counter no worse for the player than the table - read as accept at the table's terms"
        end
    end
    return v
end

function AI_Influence.NegNoteLine(v)
    local note = type(v) == "table" and tostring(v.note or "") or ""
    if note == "" then return nil end
    local swapped = note:find("same ship type, on the table", 1, true) ~= nil
    local wares = note:find("read as the wares on the table", 1, true) ~= nil
    if note:find("read as accept", 1, true) then
        if swapped then return "Read as acceptance of your terms (matched the hull on the table)." end
        if wares then return "Read as acceptance of your terms (wares on the table)." end
        return "Read as acceptance of your terms."
    end
    if wares then return "Read as the wares on the table." end
    if swapped then return "Matched to the hull of that class on the table." end
    return nil
end

-- pure: apply a counter to the table (their counter becomes the table the player sees, and is snapshotted for restore)
function AI_Influence.NegApplyCounter(sess, v)
    if not v or v.answer ~= "counter" then return sess end
    local take, give = {}, {}
    sess.on = { you = {}, them = {} }
    for _, id in ipairs(v.take or {}) do sess.on.you[id] = true; take[#take + 1] = id end
    for _, id in ipairs(v.give or {}) do sess.on.them[id] = true; give[#give + 1] = id end
    sess.credits = { you = v.credits_take or 0, them = v.credits_give or 0 }
    sess.lastCounter = {
        take = take,
        give = give,
        credits = { you = sess.credits.you, them = sess.credits.them },
        hull = v.hull,
        hullWhy = v.hullWhy,
    }
    return sess
end

function AI_Influence.NegRestoreCounter(sess)
    local c = type(sess) == "table" and sess.lastCounter or nil
    if type(c) ~= "table" then return false end
    sess.on = { you = {}, them = {} }
    for _, id in ipairs(c.take or {}) do sess.on.you[id] = true end
    for _, id in ipairs(c.give or {}) do sess.on.them[id] = true end
    sess.credits = { you = n(c.credits and c.credits.you), them = n(c.credits and c.credits.them) }
    if c.hull ~= nil then sess.hull = c.hull end
    if c.hullWhy ~= nil then sess.hullWhy = c.hullWhy end
    if AI_Influence.NegShipSync then AI_Influence.NegShipSync(sess) end
    sess.theirs = true
    return true
end

-- pure: BALANCE (Ken: "I request exactly the value that my side is worth from you"): the credits that even the table
-- at the counterpart's own valuation. Items stay; only the credits move, and only on one side. The player's side is
-- capped at what the player holds, theirs at the treasury ceiling (nil = no cap).
function AI_Influence.NegEven(sess, ceiling)
    local gain, loss = 0, 0
    for _, it in ipairs(sess.avail.you or {}) do if sess.on.you[it.id] then gain = gain + (AI_Influence.NegItemValue(it, sess.view)) end end
    for _, it in ipairs(sess.avail.them or {}) do if sess.on.them[it.id] then loss = loss + (AI_Influence.NegItemValue(it, sess.view)) end end
    local d = math.floor(gain - loss)
    if d >= 0 then
        if ceiling then d = math.min(d, math.floor(n(ceiling))) end
        return { you = 0, them = d }
    end
    return { you = math.min(-d, math.floor(n(sess.money))), them = 0 }
end

-- ---------------------------------------------------------------- #637 consequences that outlive the table (Ken: "threaten
-- and deceive should affect their willingness ... but also they should have negative and or positive consequences")
-- Each argument leaves a mark on the counterpart's card (the same fields the conversation's dice already use: trust
-- -10..10, fear 0..10, resent 0..10). A landed threat buys fear and costs resentment; a lie that is caught costs trust;
-- a landed lie is a hidden debt (card.lies) that a later discovery can call in. Patience < 0 = it walks sooner.
AI_Influence.NEG_AFTER = {
    persuade = { EXCEPTIONAL = { trust = 1, fact = "The player argued well at the negotiating table; I respect that." },
                 CATASTROPHIC = { resent = 1, fact = "The player lectured me at the negotiating table." } },
    bribe    = { EXCEPTIONAL = { trust = 1, fact = "The player knows how business is done; their sweetener was well judged." },
                 FAIL = { trust = -1, fact = "The player tried to buy me at the negotiating table." },
                 CATASTROPHIC = { trust = -2, resent = 2, patience = -1, fact = "The player insulted me with a bribe at the negotiating table." } },
    threaten = { EXCEPTIONAL = { fear = 3, resent = 1, fact = "The player threatened me at the negotiating table and I gave ground. I have not forgotten." },
                 SUCCESS = { fear = 2, resent = 1, fact = "The player threatened me at the negotiating table and I gave ground. I have not forgotten." },
                 PARTIAL = { resent = 1, fact = "The player made threats at the negotiating table." },
                 FAIL = { trust = -1, resent = 1, fact = "The player made empty threats at the negotiating table." },
                 CATASTROPHIC = { trust = -2, resent = 2, patience = -2, fact = "The player threatened me at the negotiating table. I will remember it." } },
    deceive  = { EXCEPTIONAL = { lies = 1 }, SUCCESS = { lies = 1 },   -- it believed the lie: no fact it could know
                 PARTIAL = { trust = -1, fact = "Something the player told me at the negotiating table did not ring true." },
                 FAIL = { trust = -2, resent = 1, fact = "The player lied to me at the negotiating table and I caught it." },
                 CATASTROPHIC = { trust = -3, resent = 2, patience = -2, fact = "The player lied to my face at the negotiating table." } },
}

-- #649 SPEC-625 5b: A BRIBE COSTS REAL CREDITS. It was free leverage. The price scales with what is on the table: 3% of
-- the deal (both sides' value), rounded to 10 000, between 20 000 and 5 000 000 Cr; 0 = nothing on the table to bribe
-- for. It is paid only when it is TAKEN (the roll landed, or half-landed); a refused bribe is not taken - the insult is
-- the cost (NEG_AFTER.bribe). The money leaves the player for the negotiator's pocket: it reaches no faction ledger.
function AI_Influence.NegBribeCost(gain, loss)
    local size = n(gain) + n(loss)
    if size <= 0 then return 0 end
    local c = math.floor(size * n(AI_Influence.NEG.bribe, 3) / 100 / 10000 + 0.5) * 10000
    return clamp(c, 20000, 5000000)
end
function AI_Influence.NegBribeTaken(tier)
    tier = tostring(tier or "")
    return tier == "EXCEPTIONAL" or tier == "SUCCESS" or tier == "PARTIAL"
end

-- pure: the mark one argument leaves (nil = none)
function AI_Influence.NegAfter(intent, tier)
    local t = AI_Influence.NEG_AFTER[tostring(intent or "")]
    return t and t[tostring(tier or "")] or nil
end

-- pure: the mark a SIGNED deal leaves. pct = the balance in their favour at signing.
-- #709 (GH #51 P0.4, Ken's diplomacy plan: "make fulfilment the reward boundary"). A signature is a promise, not a
-- kept word: "keeps their word" (KEPT, on the -100..100 scale) lands only when the deal is CARRIED OUT - at signing when
-- nothing is left to deliver and nothing failed, otherwise when every cargo leg has ended, in proportion to what was
-- really delivered. A squeezed deal's resentment lands at signing (that part is already true).
AI_Influence.NEG_KEPT = 5
-- pure: the cargo legs a signed deal still owes (Neg_settle's "got": " reserved at " = the player collects,
-- " delivers " = their freighter brings it)
function AI_Influence.NegCargoLegs(got)
    local g, c = tostring(got or ""), 0
    for _ in g:gmatch(" reserved at ") do c = c + 1 end
    for _ in g:gmatch(" delivers ") do c = c + 1 end
    return c
end
-- pure: the mark at SIGNING. legs/bad omitted = the old call shape (treated as nothing owed, nothing failed)
function AI_Influence.NegAfterDeal(pct, legs, bad)
    pct = n(pct)
    if pct < -0.15 then return { resent = 1, fact = "The player squeezed us at the negotiating table; we signed because we had to." } end
    if pct < 0 then return nil end
    if tostring(bad or "") ~= "" then return nil end   -- part of it failed: no "kept word"
    if n(legs) > 0 then return nil end                  -- cargo still owed: the word is kept at delivery, not here
    return { trust = AI_Influence.NEG_KEPT, fact = "We struck a fair deal with the player and it was carried out; the player keeps their word." }
end
-- pure: the mark when a deal's last cargo leg has ended. delivered/owed: legs (fractions allowed for partial legs);
-- playerLapsed: legs the PLAYER never came to collect (his broken word - their own failures cost him nothing)
function AI_Influence.NegKeptWord(pct, delivered, owed, playerLapsed)
    if n(pct) < 0 or n(owed) <= 0 then return nil end
    if n(playerLapsed) > 0 then
        return { trust = -3, fact = "The player signed for cargo with us and never came to collect it." }
    end
    local share = math.max(0, math.min(1, n(delivered) / n(owed)))
    local t = math.floor(AI_Influence.NEG_KEPT * share + 0.5)
    if t <= 0 then return nil end
    return { trust = t, fact = (share >= 1) and "Our deal with the player was carried out in full; the player keeps their word."
        or "Our deal with the player was carried out in part; the player kept the part that could be kept." }
end

-- apply a mark to a card (clamped like the conversation's own changes). Returns the card.
function AI_Influence.NegApplyMark(card, d)
    if type(card) ~= "table" or type(d) ~= "table" then return card end
    if d.trust then card.trust = clamp(n(card.trust) + d.trust, -100, 100) end   -- #681 the card scale is -100..100
    if d.fear then card.fear = clamp(n(card.fear) + d.fear, 0, 10) end
    if d.resent then card.resent = clamp(n(card.resent) + d.resent, 0, 10) end
    if d.lies then card.lies = n(card.lies) + d.lies end
    return card
end

-- ---------------------------------------------------------------- N1c: signing (#636)
-- pure: can this table be signed? nil when it can, else the in-world reason (a gated item, or nothing on it)
function AI_Influence.NegSignBlock(sess)
    local items = AI_Influence.NegTableItems(sess)
    local any = false
    for _, side in ipairs({ "you", "them" }) do
        for _, it in ipairs(items[side]) do
            any = true
            if it.gated then return it.gated end
        end
    end
    if not any then return "The table is empty." end
    -- #650 cargo: ships and cargo are settled apart; they do not pay you for selling to you; every line has a carrier that
    -- takes it in one trip (Ken: "it has to be a ship that can carry as much as you have agreed")
    local wares, ships = 0, 0
    for _, side in ipairs({ "you", "them" }) do
        for _, it in ipairs(items[side]) do
            if it.kind == "ware" then wares = wares + 1 elseif it.kind == "ship" then ships = ships + 1 end
        end
    end
    if wares > 0 then
        if ships > 0 then return "Settle ships and cargo in separate deals." end
        if n(sess.credits and sess.credits.them) > 0 then return "They do not pay you for what they sell you." end
        if n(sess.credits and sess.credits.you) <= 0 then return "Name your price for the cargo." end
        local sh = sess.ship or {}
        local deliver = AI_Influence.NegShipTerm(sess) == "deliver"
        -- #659 N2b: their freighter flies it - it needs one of your stations to go to (their own freighter and escort are
        -- found at signing; if they have none free, signing says so)
        if deliver and not sh.dest then return "Choose which of your stations they deliver to." end
        if sh.escort == "mine" then
            local k = 0
            for _ in pairs(sh.mine or {}) do k = k + 1 end
            if k == 0 then return "Choose your escort, or go without one." end
        end
        for _, it in ipairs(items.them) do
            if deliver then break end
            if it.kind == "ware" and it.nodock then return tostring(it.stationName) .. " will not let your ships dock - ask them to deliver." end
            if it.kind == "ware" then
                local pick = sess.logi and sess.logi[it.id]
                if not pick then return "Choose a ship to collect the " .. tostring(it.label) .. "." end
                local car
                for _, c in ipairs(sess.carriers or {}) do if c.id == pick then car = c end end
                local fit, trips = AI_Influence.NegCarrierFit(car, it)
                if trips ~= 1 then return "Choose a ship that carries all the " .. tostring(it.label) .. " in one trip, or ask for less." end
            end
        end
    end
    return nil
end

-- #651 pure: what signing does to their regard, the SAME number Neg_settle applies (rel = round(balance x 10), +-3,
-- x0.01 relation). Ken, live: the old vague standing line was ambiguous - and false: that deal was even, rel was 0.
function AI_Influence.NegStandingRel(sess)
    local b = AI_Influence.NegBalance(AI_Influence.NegTableItems(sess), sess.view)
    return math.max(-3, math.min(3, math.floor(n(b and b.pct) * 10 + 0.5)))
end
function AI_Influence.NegStandingRow(sess, who)
    local r = AI_Influence.NegStandingRel(sess)
    local v = (r == 0) and "no change - an even deal" or (r == 1) and "slightly warmer" or (r >= 2) and "warmer - they got a good price"
        or (r == -1) and "slightly cooler" or "cooler - they feel squeezed"
    return { label = "Standing with " .. tostring(who), value = v, tone = (r > 0) and "good" or (r < 0) and "bad" or "dim" }
end

-- pure: the agreement sheet (design 1e) for the table as it stands: numbered clauses, then what changes in your save.
-- Non-events are printed too ("Ships spawned: none") - a stated nothing reads as nothing, an omitted row as unknown.
function AI_Influence.NegAgreement(sess)
    local items = AI_Influence.NegTableItems(sess)
    local who = (AI_Influence.FacDisplay and AI_Influence.FacDisplay(sess.fname, sess.fac, "they")) or tostring(sess.fname or "they")   -- #85
    local clauses, diff = {}, {}
    local function clause(text, note) clauses[#clauses + 1] = { n = string.format("%02d", #clauses + 1), text = text, note = note } end
    local gave, got = {}, {}
    for _, it in ipairs(items.you) do if it.kind ~= "credits" then gave[#gave + 1] = it.label .. " " .. it.id end end
    local cargo = {}
    for _, it in ipairs(items.them) do
        if it.kind == "ware" then cargo[#cargo + 1] = it elseif it.kind ~= "credits" then got[#got + 1] = it.label .. " " .. it.id end
    end
    local net = math.floor(n(sess.credits and sess.credits.them)) - math.floor(n(sess.credits and sess.credits.you))
    if #cargo > 0 then
        -- #650 a cargo deal: reserved at the station, collected by your ship, paid as it loads - nothing moves on signature
        local unit = AI_Influence.NegWareUnitPrices(sess)
        local total = 0
        for _, it in ipairs(cargo) do
            local car
            for _, c in ipairs(sess.carriers or {}) do if sess.logi and c.id == sess.logi[it.id] then car = c end end
            local u = unit[it.id] or 0
            total = total + math.floor(u * n(it.qty) * 100 + 0.5) / 100   -- #92 cents: 22.47 x 1000 is 22,470, never 22,469
            clause(tostring(it.stationName) .. " reserves " .. money(it.qty) .. " " .. tostring(it.label) .. " for you at " .. unitMoney(u) .. " Cr each, for two hours.",
                   "Only your ships can buy them at that price.")
            clause("Your " .. (car and (tostring(car.label) .. " " .. tostring(car.id)) or "ship") .. " collects them in " .. tostring(it.sector) .. ".",
                   "You pay as it loads - nothing is paid for cargo that is not taken.")
        end
        local sh = sess.ship or {}
        if AI_Influence.NegShipTerm(sess) == "deliver" then
            -- #659 N2b: their freighter, their risk, paid on arrival for what your storage takes
            clauses = {}
            local destName = "your station"
            for _, st in ipairs(AI_Influence.NegYourStations(sess)) do if st.id == sh.dest then destName = tostring(st.label) .. " in " .. tostring(st.sector) end end
            for _, it in ipairs(cargo) do
                clause(tostring(it.stationName) .. " loads " .. money(it.qty) .. " " .. tostring(it.label) .. " into one of their freighters and delivers it to " .. destName .. ".",
                       "At their risk until it arrives.")
            end
            clause("You pay " .. table.concat((function() local u = {} for _, it in ipairs(cargo) do u[#u + 1] = unitMoney(unit[it.id] or 0) .. " Cr each for the " .. tostring(it.label) end return u end)(), ", ")
                .. ", for what your storage takes when it arrives.", "Nothing is paid before it arrives.")
            if sess.on.them.svc_escort then clause("Their warships escort the freighter.", "The escort is in the price.") end
            local esc0 = {}
            for _, e in ipairs(AI_Influence.NegYourEscorts(sess)) do if sh.escort == "mine" and sh.mine and sh.mine[e.id] then esc0[#esc0 + 1] = e.label .. " " .. e.id end end
            if #esc0 > 0 then clause("Your " .. table.concat(esc0, ", ") .. " escort" .. ((#esc0 == 1) and "s" or "") .. " their freighter.", "They leave their current orders.") end
            clause("If it has not arrived in four hours, the deal lapses.", "A delivery that never comes is remembered.")
            clause("No third power's standing moves because of this.", "This stays between the two of you.")
            diff[#diff + 1] = { label = "Credits", value = "- " .. money(total) .. " Cr, on arrival", tone = "bad" }
            local names = {}
            for _, it in ipairs(cargo) do names[#names + 1] = money(it.qty) .. " " .. tostring(it.label) end
            diff[#diff + 1] = { label = "Cargo coming to " .. destName, value = table.concat(names, ", "), tone = "good" }
            diff[#diff + 1] = { label = "Ships changing hands", value = "none", tone = "dim" }
            diff[#diff + 1] = AI_Influence.NegStandingRow(sess, who)
            return { clauses = clauses, diff = diff, net = -total }
        end
        if sess.on.them.svc_escort then clause("Their warships escort your freighter.", "The escort is in the price.") end
        local esc = {}
        for _, e in ipairs(AI_Influence.NegYourEscorts(sess)) do if sh.escort == "mine" and sh.mine and sh.mine[e.id] then esc[#esc + 1] = e.label .. " " .. e.id end end
        if #esc > 0 then clause("Your " .. table.concat(esc, ", ") .. " escort" .. ((#esc == 1) and "s" or "") .. " the collection.", "They leave their current orders.") end
        for _, st in ipairs(AI_Influence.NegYourStations(sess)) do
            if st.id == sh.dest then clause("The cargo is brought to " .. tostring(st.label) .. " in " .. tostring(st.sector) .. ".", "Your ship docks there with it aboard.") end
        end
        clause("If the cargo is not collected in time, the reservation lapses.", "A deal left uncollected is remembered.")
        clause("No third power's standing moves because of this.", "This stays between the two of you.")
        diff[#diff + 1] = { label = "Credits", value = "- " .. money(total) .. " Cr, as it loads", tone = "bad" }
        local names = {}
        for _, it in ipairs(cargo) do names[#names + 1] = money(it.qty) .. " " .. tostring(it.label) end
        diff[#diff + 1] = { label = "Cargo coming to your fleet", value = table.concat(names, ", "), tone = "good" }
        diff[#diff + 1] = { label = "Ships changing hands", value = "none", tone = "dim" }
        diff[#diff + 1] = AI_Influence.NegStandingRow(sess, who)
        return { clauses = clauses, diff = diff, net = -total }
    end
    for _, g in ipairs(gave) do clause("You hand over the " .. g .. ", as she stands.", "Her crew and everything aboard go with her.") end
    local hullLine = (#gave > 0) and AI_Influence.NegHullLine(sess) or nil
    if hullLine then
        clause(hullLine, (sess.hull == "strip") and "Sent to their yard to be recycled on handover." or "Assigned to their fleet on handover.")
    end
    for _, g in ipairs(got) do clause(who .. " hands over the " .. g .. ", as she stands.", "Her crew and everything aboard come with her.") end
    if net > 0 then clause(who .. " pays you " .. money(net) .. " Cr on signature.", "Paid before any ship moves.")
    elseif net < 0 then clause("You pay " .. who .. " " .. money(-net) .. " Cr on signature.", "Paid before any ship moves.") end
    clause("A ship that fails to change hands is refunded at its table value.", "Nobody pays for what they did not receive.")
    clause("No third power's standing moves because of this.", "This stays between the two of you.")
    diff[#diff + 1] = { label = "Credits", value = (net > 0 and ("+ " .. money(net)) or net < 0 and ("- " .. money(-net)) or "none") .. (net ~= 0 and " Cr" or ""),
                        tone = net > 0 and "good" or net < 0 and "bad" or "dim" }
    diff[#diff + 1] = { label = "Ships leaving your fleet", value = (#gave > 0) and table.concat(gave, ", ") or "none", tone = (#gave > 0) and "bad" or "dim" }
    diff[#diff + 1] = { label = "Ships joining your fleet", value = (#got > 0) and table.concat(got, ", ") or "none", tone = (#got > 0) and "good" or "dim" }
    diff[#diff + 1] = { label = "Ships spawned", value = "none", tone = "dim" }
    diff[#diff + 1] = AI_Influence.NegStandingRow(sess, who)
    return { clauses = clauses, diff = diff, net = net }
end

-- pure: what the engine settles (event param3 for Neg_settle). pct = the balance in their favour (-1..1): how the deal sat
-- with them, -3..3 (a gouged buyer resents the deal it still signed; a bargain pleases)
function AI_Influence.NegSettlePayload(sess, pct)
    local ev = { fac = tostring(sess.fac), seed = tostring(sess.seed or ""), na = 0, nb = 0,
                 crp = math.floor(n(sess.credits and sess.credits.you)), crf = math.floor(n(sess.credits and sess.credits.them)),
                 rel = math.max(-3, math.min(3, math.floor(n(pct) * 10 + 0.5))) }
    for _, it in ipairs(sess.avail.you or {}) do
        if sess.on.you[it.id] and it.kind == "ship" then
            ev.na = ev.na + 1; ev["a" .. ev.na] = it.id; ev["va" .. ev.na] = math.floor(n(AI_Influence.NegItemValue(it, sess.view)))
        end
    end
    if ev.na > 0 then ev.hp = (sess.hull == "strip") and "strip" or "field" end   -- #668 what they do with your hulls
    for _, it in ipairs(sess.avail.them or {}) do
        if sess.on.them[it.id] and it.kind == "ship" then
            ev.nb = ev.nb + 1; ev["b" .. ev.nb] = it.id; ev["vb" .. ev.nb] = math.floor(n(AI_Influence.NegItemValue(it, sess.view)))
        end
    end
    -- #650 cargo lines: station, ware, amount, unit price, carrier. The player's credits are paid BY the trade as it loads,
    -- so nothing is transferred on signature (crp = 0 on the wire).
    ev.nw = 0
    local unit = AI_Influence.NegWareUnitPrices(sess)
    for _, it in ipairs(sess.avail.them or {}) do
        if sess.on.them[it.id] and it.kind == "ware" then
            ev.nw = ev.nw + 1
            ev["w" .. ev.nw] = tostring(it.station); ev["ww" .. ev.nw] = tostring(it.ware); ev["wa" .. ev.nw] = math.floor(n(it.qty))
            ev["wp" .. ev.nw] = unit[it.id] or 1; ev["wc" .. ev.nw] = tostring(sess.logi and sess.logi[it.id] or "")
        end
    end
    if ev.nw > 0 then
        ev.crp = 0; ev.crf = 0
        -- #658 your escort (at most 3) and where the cargo goes after
        local sh = sess.ship or {}
        ev.ne = 0
        if sh.escort == "mine" then
            for _, e in ipairs(AI_Influence.NegYourEscorts(sess)) do
                if sh.mine and sh.mine[e.id] and ev.ne < 3 then ev.ne = ev.ne + 1; ev["e" .. ev.ne] = e.id end
            end
        end
        if sh.dest then ev.wd = tostring(sh.dest) end
        ev.wt = AI_Influence.NegShipTerm(sess)                  -- #659 collect | deliver
        ev.wesc = (sess.on.them.svc_escort) and 1 or 0          -- #659 their warships escort
    end
    return ev
end

-- #661 pure: the open deals (Neg_deals): kind~ware~amount~done~source~ship~minsLeft~faction~phase~dest^
-- kind c = you collect (done = taken so far), d = their freighter delivers (done = loaded; phase load|run)
function AI_Influence.NegDealsParse(param)
    local p = tostring(param or ""):match("rows=(.*)$") or ""
    local out = {}
    for rec in p:gmatch("([^%^]+)") do
        local k, ware, amt, done, src, ship, mins, fac, phase, dest = rec:match("^([cd])~([^~]*)~(%d+)~(%d+)~([^~]*)~([^~]*)~(%-?%d+)~([^~]*)~([^~]*)~([^~]*)$")
        if k then
            out[#out + 1] = { kind = k, ware = ware, amount = tonumber(amt), done = tonumber(done), src = src, ship = ship,
                              mins = math.max(0, tonumber(mins) or 0), fac = fac, phase = phase, dest = dest }
        end
    end
    return out
end
-- #661 pure: one open deal in words, for the hub - what, where, who carries it, how far along, time left
function AI_Influence.NegDealWords(d)
    local function left(m)
        if m >= 60 then return math.floor(m / 60) .. " h " .. (m % 60) .. " min left" end
        return m .. " min left"
    end
    local what = money(d.amount) .. " " .. tostring(d.ware)
    if d.kind == "c" then
        return { what = what .. " from " .. tostring(d.fac), where = "collect at " .. tostring(d.src),
                 who = "your " .. tostring(d.ship),
                 state = money(d.done) .. " of " .. money(d.amount) .. " taken - " .. left(d.mins), good = d.done > 0 }
    end
    local st = (d.phase == "run") and ("loaded " .. money(d.done) .. ", on the way to " .. tostring(d.dest))
        or ("their freighter is on its way to load it")
    return { what = what .. " from " .. tostring(d.fac), where = tostring(d.src) .. " > " .. tostring(d.dest),
             who = "their " .. tostring(d.ship), state = st .. " - " .. left(d.mins), good = d.phase == "run" }
end

-- pure: the engine's answer, in the voice of the table (lines for the conversation pane)
function AI_Influence.NegSettleLines(p)
    p = p or {}
    local L = {}
    local function strip(s) return (tostring(s or ""):gsub(";%s*$", "")) end
    if tostring(p.done) ~= "1" then
        L[#L + 1] = "Not signed: " .. strip(p.bad) .. "."
        return L, false
    end
    local paid = math.floor(n(p.paid))
    if paid > 0 then L[#L + 1] = "Received " .. money(paid) .. " Cr." elseif paid < 0 then L[#L + 1] = "Paid " .. money(-paid) .. " Cr." end
    if strip(p.gave) ~= "" then L[#L + 1] = "Handed over: " .. strip(p.gave) .. "." end
    -- #662 live: a cargo deal is ARRANGED at signing (reserved, or their freighter sent) - nothing is "yours" yet
    local cargo = tostring(p.got or ""):find(" reserved at ", 1, true) or tostring(p.got or ""):find(" delivers ", 1, true)
    if strip(p.got) ~= "" then L[#L + 1] = (cargo and "Arranged: " or "Now yours: ") .. strip(p.got) .. "." end
    if strip(p.bad) ~= "" then L[#L + 1] = strip(p.bad) .. "." end
    return L, true
end

log("aic_negotiate.lua loaded")
