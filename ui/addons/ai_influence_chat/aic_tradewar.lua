-- aic_tradewar.lua - #895 SPEC-895 TRADE WAR BY FORCE (N7). Built: slice S0 (the file, its MD twin md/aic_tradewar.xml, the
-- engine probes P1/P3/P3b/P4/P4b/P5/P6 behind a dev rig) and slice S1 (SUPPLY LANES AS COUNCIL FACTS). Not built: S2+ (no raid,
-- no blockade, no order to any ship outside the probe rig; no move is offered to a council yet - a move with no execution
-- behind it would be a promise nobody keeps).
--
-- S1. A realm at war is told, as FACTS, where its enemy's shipping is: md TW_scan finds, for one ordered pair at war (a raids b),
-- the b-owned sectors within reach of a's own space that carry at least MIN_ECON b freighters and miners (class M/L/XL, not
-- mass traffic, not docked), KEPT by gate distance and then by sector name - traffic is only a threshold, never a sort key, so
-- no hidden ranking - plus up to STATIONS b shipyards / wharfs / equipment docks / trading stations in them, how many qualifying
-- sectors were left out, and how many of a's warships are FREE within reach (and within comms when range rules are on). This
-- file keeps those reports (one per pair, on the card "aic_tradewar"), decides WHICH pairs to rescan each 30-min MD tick (oldest
-- report first, at most PAIRS_PER_TICK, one scan every GAP_S seconds so no frame pays for eight scans), and puts the fresh
-- reports in front of the realm's council (TradeWarCouncilBlock, aic_strategy.lua StratCouncilPrompt). Code gives facts; the
-- council decides - in S1 it has nothing to decide about them yet, and the block says so in-world (no raid can be ordered at
-- this sitting; promise none), so a council never answers with a move that is not on its menu or threatens a raid nobody sails.
-- SETTINGS (ECONOMIC > TRADE WAR): "Raids on supply lines" (TW.ON, OFF by default until S2 is proven live - R8; OFF: no scan,
-- no facts, and every op stands down at once through tw_stopall) and "Raiding reach" (TW.REACH, 1/2/3 jumps). The other seven
-- rows of the design ship with their own slices.
-- Its own file: aic_uix.lua is past the editor limit. NEW FILE: a full X4 restart after the first deploy (logsweep BOOT).

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][TW] " .. tostring(m)) end end

-- the knobs and constants (aic_tune.lua writes ON and REACH; this file reads every one where it uses it)
A.TW = {
    ON = false,          -- SETTINGS "Raids on supply lines" - OFF until S2 is proven live (R8)
    REACH = 2,           -- SETTINGS "Raiding reach" - jumps beyond the realm's own space (1 / 2 / 3)
    LANES = 3,           -- lanes kept per pair
    STATIONS = 2,        -- stations kept per pair
    MIN_ECON = 3,        -- freighters and miners a sector needs to be a lane (a threshold, never a sort key)
    PAIRS_PER_TICK = 8,  -- pairs rescanned per 30-min MD tick
    GAP_S = 2,           -- seconds between two scans sent to MD
    MIN_AGE_S = 600,     -- a report younger than this is not rescanned by a tick (the boot tick and the 30-min tick may meet)
    BOOT_TICK_S = 300,   -- Lua's own tick this long after every load (MD's 30-min tick keeps its saved schedule across loads)
    FACT_LINES = 6,      -- lane lines one council reads (the rest are counted, not dropped silently; targets rotate per sitting)
    FREE_CAP = 20,       -- MD counts free warships up to this many and stops: at the cap the council reads "20 or more"
    BAND = "war",        -- "kill" if probe P1 shows the forced Attack does not fire in the killmilitary band (S2 reads it)
}
A.TW_V = 1
-- the S0/S1 live-proof rig (house pattern, OFF): "probe:split:argon" asks md TW_probe for P1-P6 ~30 s after a UI load;
-- "scan:split:argon" asks for one lane scan of that pair (even with the setting OFF - an explicit test). nil = off.
A.TW_PROBE = nil

local NEVER = { player = true, xenon = true, khaak = true }   -- R1: the player is never a party; never the Xenon or the Kha'ak
A._tw = A._tw or { lanes = {}, q = {}, lastSend = -1e9 }

local function now() return (GetCurTime and GetCurTime()) or 0 end
local function rel() return A.REL or { ALLY = 0.5, FRIEND = 0.01, ENEMY = -0.01, WAR = -0.1, KILL = -0.32 } end
local function fname(id) return (A.FactionName and A.FactionName(id)) or tostring(id) end
local function pk(a, b) return tostring(a) .. ">" .. tostring(b) end
local function clean(s, n)   -- one line, no wire separators, bounded - and never cut inside a UTF-8 character (E11)
    s = tostring(s or ""):gsub("[\r\n|=~%^]", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    s = s:sub(1, n or 80)
    return (A.Utf8Clean and A.Utf8Clean(s)) or s
end
local function int(v) local x = tonumber(v); if not x then return nil end; return math.floor(x) end
local function jumps(n) n = int(n) or 0; return n .. ((n == 1) and " jump" or " jumps") end
local function ago(s)
    s = math.max(0, tonumber(s) or 0)
    if s < 3600 then return math.max(1, math.floor(s / 60)) .. " min ago" end
    return math.floor(s / 3600) .. " h ago"
end
local function parse(params)
    local p = {}
    for pair in tostring(params or ""):gmatch("([^|]+)") do
        local eq = pair:find("=", 1, true)
        if eq then p[pair:sub(1, eq - 1)] = pair:sub(eq + 1) end
    end
    return p
end
A.TradeWarParse = parse

-- ---------------------------------------------------------------- which pairs (pure)
-- the at-war ORDERED pairs a council realm could raid: a sits at a council (it has a census picture) and its relations are not
-- locked; b is not the player, the Xenon or the Kha'ak; the relation between them is not locked by the game and is at war
-- (killmilitary, REL.WAR) - or at kill relations when probe P1 set BAND = "kill"
function A.TradeWarPairs(strat)
    local out = {}
    local W = (A.TW.BAND == "kill") and rel().KILL or rel().WAR
    for f, pic in pairs(type(strat) == "table" and strat or {}) do
        if type(pic) == "table" and not NEVER[f] and not pic.locked and type(pic.rels) == "table" then
            for g, r in pairs(pic.rels) do
                if g ~= f and not NEVER[g] and tonumber(r) and tonumber(r) <= W and not (type(pic.relLocked) == "table" and pic.relLocked[g]) then
                    out[#out + 1] = { a = f, b = g }
                end
            end
        end
    end
    table.sort(out, function(x, y) return pk(x.a, x.b) < pk(y.a, y.b) end)
    return out
end
-- a report is fresh this long: every pair is rescanned before its report goes stale, however many wars there are (E12)
function A.TradeWarStaleS(npairs)
    local per = math.max(1, tonumber(A.TW.PAIRS_PER_TICK) or 8)
    return math.max(3600, math.ceil((tonumber(npairs) or 0) / per) * 1800 + 1800)
end
-- when a pair was last scanned on THIS clock (a report from a later time - an older save loaded - counts as never)
local function scannedAt(lanes, a, b, t)
    local r = type(lanes) == "table" and lanes[pk(a, b)] or nil
    local at = type(r) == "table" and tonumber(r.t) or nil
    if not at or (t and at > t) then return -1 end
    return at
end
-- pure: the pairs one tick rescans - OLDEST report first (never scanned is oldest), then by pair name; at most PAIRS_PER_TICK;
-- none while the setting is OFF. Returns the list and how many pairs are at war.
function A.TradeWarDue(strat, lanes, on, t)
    if not on then return {}, 0 end
    local all = A.TradeWarPairs(strat)
    table.sort(all, function(x, y)
        local tx, ty = scannedAt(lanes, x.a, x.b, t), scannedAt(lanes, y.a, y.b, t)
        if tx ~= ty then return tx < ty end
        return pk(x.a, x.b) < pk(y.a, y.b)
    end)
    local out = {}
    for i = 1, math.min(#all, math.max(0, tonumber(A.TW.PAIRS_PER_TICK) or 8)) do out[i] = all[i] end
    return out, #all
end
-- the tw_scan payload, the knobs read when it is sent (range: the comms rule, aic_hub "Comms range" - 0 OFF, 1 ON, 2 SATELLITE)
function A.TradeWarScanParams(a, b)
    return { a = tostring(a), b = tostring(b), reach = tonumber(A.TW.REACH) or 2, lanes = tonumber(A.TW.LANES) or 3,
             range = tonumber(A.RANGE_MODE) or 0, minecon = tonumber(A.TW.MIN_ECON) or 3, stations = tonumber(A.TW.STATIONS) or 2 }
end

-- ---------------------------------------------------------------- MD's report (pure)
-- a=|b=|free=|n=|more=|near=|reach=|range=|searches=|L1=<sec>~<gates>~<econ>~<war>~<nsta>~<fname>~<fid>|...|S1=<name>~<idcode>~<sec>~<kind>
-- (free stops at FREE_CAP; searches = the engine searches the scan made - one per realm sector and per kept lane, exact, no cap)
-- or a=|b=|bad=<why> (the pair is no longer a pair at war: its report is dropped). nil = not a report at all.
function A.TradeWarLanesParse(param)
    local w = parse(param)   -- (named w, not p: tools/wiregate.py reads an indexed p as the order-set wire)
    local r = { a = clean(w.a, 40), b = clean(w.b, 40), lanes = {}, sta = {} }
    if r.a == "" or r.b == "" or r.a == r.b or NEVER[r.a] or NEVER[r.b] then return nil end
    if w.bad and w.bad ~= "" then r.bad = clean(w.bad, 80); return r end
    r.free, r.n, r.more, r.near = int(w.free) or 0, int(w.n) or 0, int(w.more) or 0, int(w.near) or 0
    r.reach, r.range, r.searches = int(w.reach) or 0, int(w.range) or 0, int(w.searches) or 0
    for i = 1, 9 do
        local v = w["L" .. i]
        if v then
            local sec, g, econ, war, nsta, fn, fid = v:match("^([^~]*)~([^~]*)~([^~]*)~([^~]*)~([^~]*)~([^~]*)~([^~]*)$")
            sec = clean(sec, 80)
            if sec ~= "" and int(g) and int(g) >= 0 then
                r.lanes[#r.lanes + 1] = { sec = sec, gates = int(g), econ = int(econ) or 0, war = int(war) or 0, nsta = int(nsta) or 0,
                                          fname = clean(fn, 80), fid = clean(fid, 16) }
            end
        end
        local s = w["S" .. i]
        if s then
            local nm, id, sec, kind = s:match("^([^~]*)~([^~]*)~([^~]*)~([^~]*)$")
            nm = clean(nm, 80)
            if nm ~= "" then r.sta[#r.sta + 1] = { name = nm, id = clean(id, 16), sec = clean(sec, 80), kind = clean(kind, 20) } end
        end
    end
    -- SELECTED, never ranked: by gate distance, then by sector name (MD keeps them so; the order is held here too)
    table.sort(r.lanes, function(x, y)
        if x.gates ~= y.gates then return x.gates < y.gates end
        return x.sec < y.sec
    end)
    return r
end

-- ---------------------------------------------------------------- the council's facts
-- The fresh reports of one realm's enemies, as facts. Targets go by name, never by value, ROTATED by the realm's sitting count
-- (sittings mod #targets - the spec's rule), so the line cap does not always favour the same enemies. Up to FACT_LINES lane lines;
-- a target's station, "more" and free-warship facts appear ONLY when at least one of its lanes did (no orphan lines); whatever
-- the cap leaves out is counted, as sectors. The free warships are one line, with the overlap said (the same ship may sit near
-- two enemies' lanes), "20 or more" at MD's cap. It closes on the one thing a council must not do with these facts in S1:
-- threaten or promise a raid, since no raid is among its moves yet.
local function factsImpl(fac, t)
    if A.TW.ON ~= true then return "", 0 end
    fac = tostring(fac or "")
    local pic = type(A._strat) == "table" and A._strat[fac] or nil
    if type(pic) ~= "table" or pic.locked or NEVER[fac] then return "", 0 end
    local all = A.TradeWarPairs(A._strat)
    local stale = A.TradeWarStaleS(#all)
    local targets = {}
    for _, x in ipairs(all) do
        if x.a == fac then
            local r = A._tw.lanes[pk(fac, x.b)]
            local at = scannedAt(A._tw.lanes, fac, x.b, t)
            if type(r) == "table" and not r.bad and at >= 0 and t - at <= stale and #(r.lanes or {}) > 0 then
                targets[#targets + 1] = { g = x.b, r = r, at = at }
            end
        end
    end
    if #targets == 0 then return "", 0 end
    table.sort(targets, function(x, y) return tostring(fname(x.g)) < tostring(fname(y.g)) end)   -- by name, never by value
    A._tw.sit = type(A._tw.sit) == "table" and A._tw.sit or {}
    local sit = int(A._tw.sit[fac]) or 0
    A._tw.sit[fac] = sit + 1
    local off = sit % #targets
    local cap = tonumber(A.TW.FACT_LINES) or 6
    local fcap = tonumber(A.TW.FREE_CAP) or 20
    local L, shown, leftSec, leftRealms, free, reaches = {}, 0, 0, 0, {}, {}
    for i = 1, #targets do
        local x = targets[((i - 1 + off) % #targets) + 1]
        local r, G = x.r, fname(x.g)
        local here, secs = 0, {}
        for _, ln in ipairs(r.lanes) do
            if shown < cap then
                shown, here = shown + 1, here + 1
                secs[ln.sec] = true
                L[#L + 1] = "- " .. G .. " shipping in " .. ln.sec .. ": " .. jumps(ln.gates) .. " from your space; your scouts count "
                    .. ln.econ .. " " .. G .. " freighters and miners there, " .. ln.war .. " " .. G .. " warships, " .. ln.nsta
                    .. " " .. G .. " stations (reported " .. ago(t - x.at) .. ")"
            end
        end
        if here == 0 then
            leftSec, leftRealms = leftSec + #r.lanes + (r.more or 0), leftRealms + 1
        else
            local st = {}
            for _, s in ipairs(r.sta or {}) do if secs[s.sec] then st[#st + 1] = s.name .. " (" .. s.kind .. ", " .. s.sec .. ")" end end
            if #st > 0 then L[#L + 1] = "- " .. G .. " stations in those sectors: " .. table.concat(st, "; ") end
            local more = (r.more or 0) + (#r.lanes - here)
            if more > 0 then
                L[#L + 1] = "- your scouts know " .. more .. " more " .. G .. " sectors within " .. jumps(r.reach) .. " of your space with"
                    .. " traffic; they are not in this report"
            end
            local f = int(r.free) or 0
            free[#free + 1] = { G = G, n = (f >= fcap) and (fcap .. " or more") or tostring(f), reach = int(r.reach) or 0 }
            reaches[int(r.reach) or 0] = true
        end
    end
    if #free == 1 then
        L[#L + 1] = "- your free warships within " .. jumps(free[1].reach) .. " of those " .. free[1].G .. " sectors: " .. free[1].n
    elseif #free > 1 then
        local nreach = 0
        for _ in pairs(reaches) do nreach = nreach + 1 end
        local parts = {}
        for _, f in ipairs(free) do parts[#parts + 1] = f.G .. " " .. f.n .. ((nreach == 1) and "" or (" (within " .. jumps(f.reach) .. ")")) end
        L[#L + 1] = "- your free warships " .. ((nreach == 1) and ("within " .. jumps(free[1].reach) .. " ") or "") .. "of those lanes: "
            .. table.concat(parts, "; ") .. " (the same ships may count for more than one enemy; do not add these numbers up)"
    end
    if leftSec > 0 then
        L[#L + 1] = "- your scouts know " .. leftSec .. " more sectors with enemy shipping, of " .. leftRealms .. " other enem"
            .. ((leftRealms == 1) and "y" or "ies") .. "; they are not in this summary"
    end
    L[#L + 1] = "- raiding their shipping is not among the moves open to you at this sitting; do not threaten or promise a raid"
    return "\nSHIPPING WAR (facts, not advice):\n" .. table.concat(L, "\n"), shown
end
-- aic_strategy.lua StratCouncilPrompt, after the statecraft facts: empty when nothing applies; a failure here never stops a council
function A.TradeWarCouncilBlock(fac, legal)
    local ok, txt, n = pcall(factsImpl, fac, now())
    if not ok then log("TW BLOCK ERROR " .. tostring(fac) .. ": " .. tostring(txt)); return "" end
    if (n or 0) > 0 then log("TW BLOCK " .. tostring(fac) .. ": " .. n .. " lane line(s)") end
    return txt or ""
end

-- ---------------------------------------------------------------- the save (GuardStore: never written before it is read)
-- The card keeps ONLY what a council could still read (E9): reports of pairs at war (a realm with no census picture yet keeps
-- its reports - after a load the pictures come back over time), not from a later time, not older than StaleS. Pruned in memory
-- too, so neither grows with every war and peace. One save per drained queue, not one per report.
local TOKEN = "aic_tradewar"
function A.TradeWarPrune(t)
    t = tonumber(t) or now()
    local strat = type(A._strat) == "table" and A._strat or {}
    local live, nlive = {}, 0
    for _, x in ipairs(A.TradeWarPairs(strat)) do live[pk(x.a, x.b)] = true; nlive = nlive + 1 end
    local n = 0
    for _ in pairs(A._tw.lanes) do n = n + 1 end
    local stale = A.TradeWarStaleS(math.max(nlive, n))
    local keep, dropped = {}, 0
    for k, r in pairs(A._tw.lanes) do
        local at = type(r) == "table" and tonumber(r.t) or nil
        local a = type(r) == "table" and r.a or nil
        local pictured = a ~= nil and type(strat[a]) == "table"
        if at and at <= t and t - at <= stale and (live[k] or not pictured) then keep[k] = r else dropped = dropped + 1 end
    end
    A._tw.lanes = keep
    return dropped
end
local function save()
    if not (A.StoreCard and A.NewCard) then return end
    if not A._twLoaded then   -- #779 a write asked for before the read is HELD and done right after it
        A._twSavePending = true
        A._tw.dirty = nil
        if A.TradeWarHydrate then A.TradeWarHydrate() end
        return
    end
    local dropped = A.TradeWarPrune(now())
    if dropped > 0 then log("TW lane reports pruned: " .. dropped .. " (peace, stale or from a later time)") end
    local c = A.NewCard()
    c.v = A.TW_V   -- born versioned (GH #4)
    c.lanes = A._tw.lanes
    c.sit = A._tw.sit
    A._tw.dirty = nil
    A.StoreCard(TOKEN, c)
end
A.TradeWarSave = function() return save() end
function A.TradeWarHydrate()
    if A._twHydrated or not A.LoadCard then return end
    A._twHydrated = true
    A.LoadCard(TOKEN, function(card)
        A._twLoaded = true   -- the read is done (a missing card is an empty record, not a failure)
        if type(card) == "table" and type(card.lanes) == "table" then
            local n = 0
            -- a report that arrived before the read is newer: it stands; the stored ones fill only what is missing
            for k, r in pairs(card.lanes) do
                if type(r) == "table" and A._tw.lanes[k] == nil then A._tw.lanes[k] = r; n = n + 1 end
            end
            log("TW lane reports restored: " .. n)
        end
        if type(card) == "table" and type(card.sit) == "table" then
            A._tw.sit = type(A._tw.sit) == "table" and A._tw.sit or {}
            for f, v in pairs(card.sit) do A._tw.sit[f] = math.max(int(A._tw.sit[f]) or 0, int(v) or 0) end
        end
        if A._twSavePending then A._twSavePending = nil; save() end
    end)
end

-- ---------------------------------------------------------------- live
local function send(control, p)
    local ok = pcall(function() AddUITriggeredEvent("ai_influence", control, p) end)
    return ok
end
local function queued(a, b)
    for _, x in ipairs(A._tw.q) do if x.a == a and x.b == b then return true end end
    return false
end
-- one scan to MD, at most every GAP_S seconds (the 1 s AIChat.poll drives it); OFF drops what is queued (a rig scan excepted).
-- A drained queue with reports not yet written saves them, once.
function A.TradeWarPump(t)
    local q = A._tw.q
    if #q == 0 then
        if A._tw.dirty then save() end
        return nil
    end
    t = tonumber(t) or now()
    if t - (tonumber(A._tw.lastSend) or -1e9) < (tonumber(A.TW.GAP_S) or 2) then return nil end
    local x = table.remove(q, 1)
    if A.TW.ON ~= true and not x.rig then A._tw.q = {}; return nil end
    A._tw.lastSend = t
    local p = A.TradeWarScanParams(x.a, x.b)
    send("tw_scan", p)
    log("TW SCAN SENT " .. pk(x.a, x.b) .. " reach=" .. p.reach .. " range=" .. p.range .. (x.rig and " (rig)" or "") .. " - " .. #A._tw.q .. " more queued")
    return x
end
-- a tick (MD's 30-min one, or Lua's own - see TradeWarSelfTick): which pairs to rescan (none while the setting is OFF; never a
-- report younger than MIN_AGE_S, so two ticks close together do not scan the same pairs twice)
function A.TradeWarTick(t)
    if A.TW.ON ~= true then return 0 end
    pcall(A.TradeWarHydrate)
    t = tonumber(t) or now()
    local due, n = A.TradeWarDue(A._strat, A._tw.lanes, true, t)
    local added, young = 0, 0
    local floor = tonumber(A.TW.MIN_AGE_S) or 600
    for _, x in ipairs(due) do
        local at = scannedAt(A._tw.lanes, x.a, x.b, t)
        if at >= 0 and t - at < floor then
            young = young + 1
        elseif not queued(x.a, x.b) then
            A._tw.q[#A._tw.q + 1] = { a = x.a, b = x.b }; added = added + 1
        end
    end
    log("TW TICK: " .. n .. " pair(s) at war, " .. added .. " queued for a scan (oldest report first"
        .. ((young > 0) and (", " .. young .. " reported too recently") or "") .. "); a report is fresh for " .. A.TradeWarStaleS(n) .. " s")
    return added
end
-- E12: MD's 30-min tick keeps its SAVED schedule across loads (its checktime holds for its first run only), so after a load the
-- next MD tick may be anywhere up to 30 min away. Lua ticks itself BOOT_TICK_S after this file loads (every load rebuilds the
-- Lua state) and at once when "Raids on supply lines" turns ON (or comes back ON from the settings card at load).
local bootAt = now()
function A.TradeWarSelfTick(t)
    t = tonumber(t) or now()
    local why = nil
    if A.TW.ON == true then
        if not A._tw.wasOn then A._tw.wasOn = true; why = "on" end
    else
        A._tw.wasOn = false
    end
    if not A._tw.booted and t - bootAt >= (tonumber(A.TW.BOOT_TICK_S) or 300) then A._tw.booted = true; why = why or "boot" end
    if why and A.TW.ON == true then
        log("TW SELF TICK (" .. why .. ")")
        A.TradeWarTick(t)
    end
    return why
end
-- MD's report of one pair (saved when the queue has drained - one write per round of scans, not one per report)
function A.TradeWarOnLanes(param)
    pcall(A.TradeWarHydrate)
    local r = A.TradeWarLanesParse(param)
    if not r then log("TW LANES ignored: " .. tostring(param):sub(1, 160)); return nil end
    local k = pk(r.a, r.b)
    if r.bad then
        if A._tw.lanes[k] ~= nil then
            A._tw.lanes[k] = nil
            A._tw.dirty = true
            if #A._tw.q == 0 then save() end
        end
        log("TW LANES " .. k .. " dropped: " .. r.bad)
        return r
    end
    r.t = now()
    A._tw.lanes[k] = r
    A._tw.dirty = true
    if #A._tw.q == 0 then save() end
    local ls, ss = {}, {}
    for _, l in ipairs(r.lanes) do
        ls[#ls + 1] = l.sec .. " (" .. jumps(l.gates) .. ", " .. l.econ .. " freighter(s)/miner(s), " .. l.war .. " warship(s), " .. l.nsta
            .. " station(s)" .. ((l.fid ~= "") and (", convoy " .. l.fname .. " " .. l.fid) or "") .. ")"
    end
    for _, s in ipairs(r.sta) do ss[#ss + 1] = s.name .. " " .. s.id .. " (" .. s.kind .. ", " .. s.sec .. ")" end
    log("TW LANES " .. k .. ": " .. #r.lanes .. " lane(s) [" .. table.concat(ls, "; ") .. "], more=" .. r.more .. ", free=" .. r.free
        .. ", near=" .. r.near .. ", stations=[" .. table.concat(ss, "; ") .. "], searches=" .. r.searches)
    return r
end
-- SETTINGS "Raids on supply lines" OFF (aic_tune.lua's put): no more scans, and every op stands down at once (md TW_stopall)
function A.TradeWarOff(why)
    A._tw.q = {}
    send("tw_stopall", { why = tostring(why or "setting") })
    log("TW STAND DOWN sent (" .. tostring(why or "setting") .. "): no more lane scans")
    return true
end

-- the rig (A.TW_PROBE): ~30 polls after the UI load, ONE request, never again this Lua session. The probe itself refuses a
-- second run of the same pair in the same save (md TW_probe, TradeWar.$Probed): every load rebuilds this Lua state (L6).
local rig = { ticks = 0, done = false }
function A.TradeWarRigTick()
    local r = A.TW_PROBE
    if rig.done or type(r) ~= "string" or r == "" then return nil end
    rig.ticks = rig.ticks + 1
    if rig.ticks < 30 then return nil end
    rig.done = true
    local kind, a, b = r:match("^(%a+):([%w_]+):([%w_]+)$")
    if kind == "probe" then
        send("tw_probe", { p = "all", a = a, b = b })
        log("TW RIG probe " .. pk(a, b) .. " sent (P1, P3, P3b, P4, P4b, P5, P6)")
    elseif kind == "scan" then
        table.insert(A._tw.q, 1, { a = a, b = b, rig = true })
        log("TW RIG scan " .. pk(a, b) .. " queued")
    else
        log("TW RIG not understood: " .. r)
    end
    return kind
end

if RegisterEvent then
    RegisterEvent("AIChat.tw_tick", function(_, param)
        local ok, err = pcall(A.TradeWarTick, now())
        if not ok then log("TW TICK ERROR: " .. tostring(err)) end
    end)
    RegisterEvent("AIChat.tw_lanes", function(_, param)
        local ok, err = pcall(A.TradeWarOnLanes, param)
        if not ok then log("TW LANES ERROR: " .. tostring(err)) end
    end)
    RegisterEvent("AIChat.poll", function()
        pcall(A.TradeWarRigTick)
        local ok0, err0 = pcall(A.TradeWarSelfTick, now())
        if not ok0 then log("TW SELF TICK ERROR: " .. tostring(err0)) end
        local ok, err = pcall(A.TradeWarPump, now())
        if not ok then log("TW PUMP ERROR: " .. tostring(err)) end
    end)
end
if A.GuardStore then A.GuardStore(TOKEN, save, A.TradeWarHydrate) else pcall(A.TradeWarHydrate) end   -- #781 never write before the read

log("aic_tradewar.lua loaded")
