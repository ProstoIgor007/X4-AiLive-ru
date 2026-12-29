-- aic_fronts.lua - #766e / #84 WAR FRONTS.
--
-- Live 2026-10-27 (Ken turned on "Leaders reinforce the front"): a council is offered reinforce_front only where the two sides
-- have a FRONT, and a front was only ever a NAMED battle (aic_battles.lua) - which needs 2+ capitals or 6+ watched ships lost in
-- one sector. #766e then took fronts from vanilla's distress calls (interrupt.attacked 'ship_in_distress', fight.attack.object
-- .station 'station_under_attack'); live after that deploy vanilla raised 0 calls in 8 windows of 5 min while 9+ council realms
-- were at war, every council read "0 fronts" and the move still could not fire (GH KennyG1990/x4_AiLive#84).
--
-- #84 A FRONT RESTS ON LOSSES. md/aic_fronts.xml Front_losses counts, per sector and pair of council realms AT WAR, the ships
-- (and of them capitals) and the stations each side lost to the other by a weapon, and every 5 min hands them here in ONE
-- event (AIChat.front, records joined by '^'); Front_flush still hands the distress calls the same way. This file adds them up
-- per SECTOR AND PAIR across the open window (STRAT_REINFORCE.frontH): a record becomes a FRONT only when its losses reach
-- FRONT_MIN (1 capital, 1 station or 2 ships lost - either side); below that it is a SKIRMISH - kept, never offered. A
-- distress record alone is never a front: it waits beside the losses of its sector and pair and the council reads its calls
-- with them (a bonus source, never the ground). Fronts and skirmishes are kept apart (each with its own cap: calls can never
-- crowd a front out), in the save (one save per event), and the council asks ONE pure question: the front between two sides
-- (aic_strategy.lua StratFront offers the newer of it and the newest named battle; its note names the losses). Code gives the
-- facts; the leader decides. SETTINGS "War fronts" (MILITARY > AI FORCES; Toggles.$fronts, applied by aic_uix.lua as
-- AI_Influence.FRONTS_ON; nil = ON) and "Fronts count fighter losses" (Toggles.$frontS, MD only; ON by default since the #84
-- review: most of a war's losses are fighters). Each side's ships lost carry how many were WARSHIPS (wa/wb, primary purpose fight
-- at death): the note says "2 warships" or "2 non-combat ships", so a leader can tell a battle from a raid on its traders.

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(msg)
    if DebugError then DebugError("[AICHAT][FRONTS] " .. tostring(msg)) end
end

-- v2: losses; fronts and skirmishes kept apart, each with its own cap
A.FRONTS_V, A.FRONTS_KEEP, A.SKIRM_KEEP = 2, 80, 80
-- a front's minimum, over the open window, either side: 2 ships, or 1 capital (L/XL), or 1 station
A.FRONT_MIN = A.FRONT_MIN or { ships = 2, caps = 1, stations = 1 }
A._fronts = A._fronts or { list = {}, skirm = {} }
if type(A._fronts.skirm) ~= "table" then A._fronts.skirm = {} end
-- sides that sit at no council (Strat_census's exclusions): never kept, even if a wire names them (MD already drops them)
A.FRONTS_NOCOUNCIL = { player = true, xenon = true, khaak = true, civilian = true, criminal = true, smuggler = true, visitor = true,
                       ownerless = true, outlaw = true, holyorderfanatic = true }

local function clean(s, n)   -- one line, no wire separators, bounded
    s = tostring(s or ""):gsub("[\r\n|=~%^]", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    return s:sub(1, n or 80)
end
local function int(v) return math.floor(tonumber(v) or 0) end
local function now() return (GetCurTime and GetCurTime()) or 0 end
-- the open window, read at each use (SETTINGS "A front stays open" writes STRAT_REINFORCE.frontH). Before the saved settings
-- land, a trim keeps up to the setting's most (aic_tune.lua TuneTrimCap): this file's stored record is read BEFORE the
-- settings card (ui.xml order), and a restore trimmed at the built 24 h threw away a player's 48 h fronts at every load.
local function windowH()
    local r = A.STRAT_REINFORCE
    local h = tonumber(type(r) == "table" and r.frontH) or 24
    if A.TuneTrimCap then h = tonumber(A.TuneTrimCap("m_frontH", h)) or h end
    return h
end
A.FrontsWindowH = windowH

local LOSSES = { "la", "lb", "ca", "cb", "xa", "xb", "wa", "wb" }
-- pure: a record's losses (ships, of them capitals, stations - both sides)
function A.FrontLosses(e)
    if type(e) ~= "table" then return 0 end
    return int(e.la) + int(e.lb) + int(e.xa) + int(e.xb)
end
-- pure: do its losses make it a front? (FRONT_MIN, either side)
function A.FrontQualifies(e)
    if type(e) ~= "table" then return false end
    local m = type(A.FRONT_MIN) == "table" and A.FRONT_MIN or {}
    local ships, caps, sts = int(e.la) + int(e.lb), int(e.ca) + int(e.cb), int(e.xa) + int(e.xb)
    return (ships > 0 and ships >= (tonumber(m.ships) or 2)) or (caps > 0 and caps >= (tonumber(m.caps) or 1))
        or (sts > 0 and sts >= (tonumber(m.stations) or 1))
end
-- pure: one side's losses in words ("3 ships (1 capital) and 1 station"; "none"). w = of the ships, the WARSHIPS (#84 review): given,
-- the words say which ("2 warships (1 capital)", "2 non-combat ships", "3 ships (2 warships, 1 non-combat; 1 capital)")
function A.FrontLossWords(s, c, x, w)
    s, c, x = int(s), int(c), int(x)
    local parts = {}
    local capw = (c > 0) and (c .. (c == 1 and " capital" or " capitals")) or nil
    if s > 0 and w == nil then
        parts[#parts + 1] = s .. (s == 1 and " ship" or " ships") .. (capw and (" (" .. capw .. ")") or "")
    elseif s > 0 then
        w = math.max(0, math.min(int(w), s))
        if w == s then
            parts[#parts + 1] = s .. (s == 1 and " warship" or " warships") .. (capw and (" (" .. capw .. ")") or "")
        elseif w == 0 then
            parts[#parts + 1] = s .. (s == 1 and " non-combat ship" or " non-combat ships") .. (capw and (" (" .. capw .. ")") or "")
        else
            parts[#parts + 1] = s .. " ships (" .. w .. (w == 1 and " warship, " or " warships, ") .. (s - w) .. " non-combat"
                .. (capw and ("; " .. capw) or "") .. ")"
        end
    end
    if x > 0 then parts[#parts + 1] = x .. (x == 1 and " station" or " stations") end
    return (#parts > 0) and table.concat(parts, " and ") or "none"
end

-- pure: ONE MD record -> a record (nil when it names no sector, no two different council sides, or nothing happened)
-- sec=<sector>|lm=<sector macro>|a=<owner id>|b=<owner id>|n=<distress calls>|st=<station calls>|la=|lb=<ships each side lost>
-- |wa=|wb=<of them warships>|ca=|cb=<of them capitals>|xa=|xb=<stations each side lost>|t0=<first age>|t1=<last age>|at=<age at flush>
function A.FrontParse(param)
    local p = {}
    for pair in tostring(param or ""):gmatch("([^|]+)") do
        local k, v = pair:match("^([^=]+)=(.*)$")
        if k then p[k] = v end
    end
    local f = { sec = clean(p.sec, 80), sm = clean(p.lm, 60), a = clean(p.a, 40), b = clean(p.b, 40), n = int(p.n), st = int(p.st),
                t0 = tonumber(p.t0), t1 = tonumber(p.t1), at = tonumber(p.at) }
    for _, k in ipairs(LOSSES) do f[k] = int(p[k]) end
    if f.sec == "" or f.a == "" or f.b == "" or f.a == f.b then return nil end
    if A.FRONTS_NOCOUNCIL[f.a] or A.FRONTS_NOCOUNCIL[f.b] then return nil end
    if f.n < 0 or f.st < 0 then return nil end
    for _, k in ipairs(LOSSES) do if f[k] < 0 then return nil end end
    f.ca, f.cb = math.min(f.ca, f.la), math.min(f.cb, f.lb)   -- capitals are ships
    f.wa, f.wb = math.min(f.wa, f.la), math.min(f.wb, f.lb)   -- so are warships
    if (f.n + f.st + A.FrontLosses(f)) <= 0 then return nil end
    return f
end

-- pure: the MD event -> its records (one flush sends them all, joined by '^'; a single record is one too)
function A.FrontRecords(param)
    local out = {}
    for rec in tostring(param or ""):gmatch("[^%^]+") do
        if rec:find("%S") then out[#out + 1] = rec end
    end
    return out
end

-- pure: the key of a pair - its two sides, in either order (the council is offered one front per enemy)
function A.FrontKey(a, b)
    a, b = tostring(a or ""), tostring(b or "")
    if b < a then a, b = b, a end
    return a .. "|" .. b
end
-- pure: the key of a record - its sector (by macro when known) and its pair
function A.FrontRecKey(e)
    local s = tostring(e.sm or "")
    if s == "" then s = tostring(e.sec or "") end
    return s .. "|" .. A.FrontKey(e.a, e.b)
end

-- pure: a record in its stored shape - numbers, side a before side b (each side's losses swapped with it)
local function shape(f)
    local r = { sec = tostring(f.sec or ""), sm = tostring(f.sm or ""), a = tostring(f.a or ""), b = tostring(f.b or ""),
                n = int(f.n), st = int(f.st), t = tonumber(f.t), f = tonumber(f.f), lt = tonumber(f.lt), lf = tonumber(f.lf) }
    for _, k in ipairs(LOSSES) do r[k] = int(f[k]) end
    if r.b < r.a then
        r.a, r.b = r.b, r.a
        r.la, r.lb, r.ca, r.cb, r.xa, r.xb, r.wa, r.wb = r.lb, r.la, r.cb, r.ca, r.xb, r.xa, r.wb, r.wa
    end
    if A.FrontLosses(r) <= 0 then r.lt, r.lf = nil, nil end
    r.t = r.t or r.lt or 0
    r.f = math.min(r.f or r.t, r.t)
    if r.lt then r.lf = math.min(r.lf or r.lt, r.lt) end
    return r
end
local function minN(x, y) if x == nil then return y end if y == nil then return x end return math.min(x, y) end
local function maxN(x, y) if x == nil then return y end if y == nil then return x end return math.max(x, y) end

-- pure: drop what is past the window (by `field`: a front by its last LOSS, a skirmish by its last incident) and what is over
-- the cap (oldest first); keeps newest last
function A.FrontTrim(list, at, maxH, cap, field)
    list = type(list) == "table" and list or {}
    field = field or "t"
    local lim = (tonumber(maxH) or 24) * 3600
    local nowT = tonumber(at) or 0
    local function when(e) return tonumber(e[field]) or tonumber(e.t) or 0 end
    for i = #list, 1, -1 do
        local e = list[i]
        if type(e) ~= "table" or nowT - when(e) > lim then table.remove(list, i) end
    end
    table.sort(list, function(x, y) return when(x) < when(y) end)
    while #list > (tonumber(cap) or A.FRONTS_KEEP) do table.remove(list, 1) end
    return list
end

-- pure: a record into the store at game time `at` (the GetCurTime clock). The store holds two lists: list = FRONTS (losses at
-- their minimum, the last loss inside the window), skirm = SKIRMISHES (losses below the minimum, or distress calls alone).
-- The same sector and pair is ONE record (either order): its counts add, its last incident the newest, its first the oldest
-- (losses and calls each). A skirmish's losses older than the window are let go before new ones join them (a front rests on
-- losses INSIDE the window). The record then stands where its losses put it. Returns the store and what it became:
-- "opened" (a new front), "front" (an open front grew), "skirmish", or "expired" (past the window on arrival).
function A.FrontMerge(store, f, at, maxH)
    store = type(store) == "table" and store or {}
    store.list = type(store.list) == "table" and store.list or {}
    store.skirm = type(store.skirm) == "table" and store.skirm or {}
    local nowT, lim = tonumber(at) or 0, (tonumber(maxH) or 24) * 3600
    A.FrontTrim(store.list, nowT, maxH, A.FRONTS_KEEP, "lt")
    A.FrontTrim(store.skirm, nowT, maxH, A.SKIRM_KEEP, "t")
    if type(f) ~= "table" then return store, nil end
    local r = shape(f)
    if r.a == "" or r.b == "" or r.a == r.b then return store, nil end
    local key, hit, wasFront = A.FrontRecKey(r), nil, false
    for i = #store.list, 1, -1 do
        if type(store.list[i]) == "table" and A.FrontRecKey(store.list[i]) == key then hit = table.remove(store.list, i); wasFront = true; break end
    end
    if not hit then
        for i = #store.skirm, 1, -1 do
            if type(store.skirm[i]) == "table" and A.FrontRecKey(store.skirm[i]) == key then hit = table.remove(store.skirm, i); break end
        end
    end
    if hit then
        if not wasFront and tonumber(hit.lt) and nowT - tonumber(hit.lt) > lim then
            for _, k in ipairs(LOSSES) do hit[k] = 0 end
            hit.lt, hit.lf = nil, nil
        end
        if (tonumber(r.t) or 0) >= (tonumber(hit.t) or 0) then hit.sec = r.sec end
        if r.sm ~= "" then hit.sm = r.sm end
        hit.n, hit.st = int(hit.n) + r.n, int(hit.st) + r.st
        for _, k in ipairs(LOSSES) do hit[k] = int(hit[k]) + r[k] end
        hit.t, hit.f = maxN(tonumber(hit.t), r.t), minN(tonumber(hit.f), r.f)
        if r.lt then hit.lt, hit.lf = maxN(tonumber(hit.lt), r.lt), minN(tonumber(hit.lf), r.lf) end
        r = hit
    end
    if A.FrontQualifies(r) and r.lt then store.list[#store.list + 1] = r else store.skirm[#store.skirm + 1] = r end
    A.FrontTrim(store.list, nowT, maxH, A.FRONTS_KEEP, "lt")
    A.FrontTrim(store.skirm, nowT, maxH, A.SKIRM_KEEP, "t")
    for _, e in ipairs(store.list) do if e == r then return store, wasFront and "front" or "opened" end end
    for _, e in ipairs(store.skirm) do if e == r then return store, "skirmish" end end
    return store, "expired"
end

-- pure: the front between two sides (either order): the newest LAST LOSS inside maxH hours among the fronts, or nil. Only a
-- record whose losses reach FRONT_MIN is ever an answer. Its losses are read from fac's side:
-- { sec, sm, h = whole hours since the last loss, since = since the first loss, n, st (the calls with it),
--   lost = { ships, caps, stations, war (of the ships, warships) } fac lost to g, killed = what g lost to fac, t = the last loss's time }
function A.FrontPick(list, fac, g, at, maxH)
    fac, g = tostring(fac or ""), tostring(g or "")
    if fac == "" or g == "" or fac == g then return nil end
    local key = A.FrontKey(fac, g)
    local best
    for i = #(list or {}), 1, -1 do
        local e = list[i]
        if type(e) == "table" and tostring(e.sec or "") ~= "" and A.FrontKey(e.a, e.b) == key and tonumber(e.lt)
           and A.FrontQualifies(e) then
            local h = ((tonumber(at) or 0) - tonumber(e.lt)) / 3600
            if h >= 0 and h <= (tonumber(maxH) or 24) and (not best or tonumber(e.lt) > tonumber(best.lt)) then best = e end
        end
    end
    if not best then return nil end
    local h = ((tonumber(at) or 0) - tonumber(best.lt)) / 3600
    local s = ((tonumber(at) or 0) - (tonumber(best.lf) or tonumber(best.lt))) / 3600
    local mineA = (best.a == fac)
    return { sec = best.sec, sm = best.sm, h = math.floor(h), since = math.floor(math.max(s, h)), n = int(best.n), st = int(best.st),
             lost = { ships = int(mineA and best.la or best.lb), caps = int(mineA and best.ca or best.cb), stations = int(mineA and best.xa or best.xb),
                      war = int(mineA and best.wa or best.wb) },
             killed = { ships = int(mineA and best.lb or best.la), caps = int(mineA and best.cb or best.ca), stations = int(mineA and best.xb or best.xa),
                        war = int(mineA and best.wb or best.wa) },
             t = tonumber(best.lt) }
end

-- the council's question (aic_strategy.lua StratFront): the front between fac and g (FrontPick's answer), or nil.
-- now is the council's clock (GetCurTime). With "War fronts" OFF there is no front from losses or calls.
function A.FrontFor(fac, g, nowT, maxH)
    if A.FRONTS_ON == false then return nil end
    if A.FrontsHydrate then pcall(A.FrontsHydrate) end
    return A.FrontPick(A._fronts.list, fac, g, nowT, maxH)
end
-- how many fronts are open (the council's log line counts A._fronts.list: fronts only, never skirmishes)
function A.FrontsOpen() return #(A._fronts.list or {}), #(A._fronts.skirm or {}) end

-- ---------------------------------------------------------------- the save (the aic_battles.lua TOKEN card pattern)
local TOKEN = "aic_fronts"
-- #779 NEVER WRITE BEFORE THE READ: a save asked for before the stored record is loaded and merged is HELD and done right after
local function save()
    if not (A.StoreCard and A.NewCard) then return end
    if not A._frontsLoaded then
        A._frontsSavePending = true
        if A.FrontsHydrate then A.FrontsHydrate() end
        return
    end
    local c = A.NewCard()
    c.v = A.FRONTS_V   -- born versioned (GH #4)
    c.list = A._fronts.list
    c.skirm = A._fronts.skirm
    A.StoreCard(TOKEN, c)
end
A.FrontsSave = function() return save() end
function A.FrontsHydrate()
    if A._frontsHydrated or not A.LoadCard then return end
    A._frontsHydrated = true
    A.LoadCard(TOKEN, function(card)
        A._frontsLoaded = true   -- the read is done (a missing card is an empty record, not a failure)
        if type(card) == "table" and (type(card.list) == "table" or type(card.skirm) == "table") then
            -- the stored record (a v1 card's distress fronts come back as skirmishes: no losses); what arrived before the read
            -- landed is newer: merged into it, never written over it; then trimmed to the window (the setting's most until the
            -- saved settings land) and the caps
            local merged = { list = {}, skirm = {} }
            for _, src in ipairs({ card.list or {}, card.skirm or {}, A._fronts.list, A._fronts.skirm }) do
                for _, e in ipairs(src) do
                    if type(e) == "table" and tostring(e.sec or "") ~= "" then merged = A.FrontMerge(merged, e, now(), 1e9) end
                end
            end
            A.FrontTrim(merged.list, now(), windowH(), A.FRONTS_KEEP, "lt")
            A.FrontTrim(merged.skirm, now(), windowH(), A.SKIRM_KEEP, "t")
            A._fronts.list, A._fronts.skirm = merged.list, merged.skirm
            log("fronts restored: " .. #A._fronts.list .. " front(s), " .. #A._fronts.skirm .. " skirmish(es)")
        end
        if A._frontsSavePending then A._frontsSavePending = nil; save() end
    end)
end

-- ---------------------------------------------------------------- live
local function words(e)
    local out = e.a .. " lost " .. A.FrontLossWords(e.la, e.ca, e.xa, e.wa) .. ", " .. e.b .. " lost " .. A.FrontLossWords(e.lb, e.cb, e.xb, e.wb)
    if int(e.n) + int(e.st) > 0 then
        out = out .. "; " .. int(e.n) .. " distress call(s), " .. int(e.st) .. " call(s) from stations under attack"
    end
    return out
end
local STATE = { opened = "a new front", front = "a front", skirmish = "a skirmish (below a front's minimum)", expired = "past the window" }
local function onFront(_, param)
    if A.FRONTS_ON == false then
        -- #84 review: MD already logged what it sent; the drop is said, never silent
        log("AIC FRONTS War fronts OFF: " .. #A.FrontRecords(param) .. " record(s) dropped")
        return
    end
    A.FrontsHydrate()
    local nowT, added = now(), 0
    for _, rec in ipairs(A.FrontRecords(param)) do
        local f = A.FrontParse(rec)
        if not f then
            log("front record ignored: " .. tostring(rec):sub(1, 160))
        else
            -- the incidents' times on this clock: MD says how long before its flush they happened (no clock is assumed shared).
            -- A record with losses is a record of losses: its times are its losses'.
            f.t = nowT - ((f.at and f.t1) and math.max(0, f.at - f.t1) or 0)
            f.f = nowT - ((f.at and f.t0) and math.max(0, f.at - f.t0) or 0)
            if A.FrontLosses(f) > 0 then f.lt, f.lf = f.t, f.f end
            local state
            A._fronts, state = A.FrontMerge(A._fronts, f, nowT, windowH())
            added = added + 1
            local r = shape(f)
            log("AIC FRONT recorded " .. f.sec .. ": " .. r.a .. " vs " .. r.b .. " - " .. words(r) .. " - " .. (STATE[state] or "kept"))
            if state == "opened" then
                for _, e in ipairs(A._fronts.list) do
                    if A.FrontRecKey(e) == A.FrontRecKey(r) then
                        log("AIC FRONT opened " .. e.sec .. ": " .. e.a .. " vs " .. e.b .. " - " .. words(e))
                        break
                    end
                end
            end
        end
    end
    if added > 0 then
        save()   -- ONE save per event, whatever the number of records in it
        log("AIC FRONTS flush: " .. added .. " record(s) recorded; " .. #A._fronts.list .. " front(s) open, " .. #A._fronts.skirm
            .. " skirmish(es) kept")
    end
end

if RegisterEvent then
    RegisterEvent("AIChat.front", onFront)
end
if A.GuardStore then A.GuardStore(TOKEN, save, A.FrontsHydrate) else pcall(A.FrontsHydrate) end   -- #781 never write before the read

log("aic_fronts.lua loaded")
