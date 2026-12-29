-- aic_conditions.lua - #904 R1 + R3 REALM CONDITIONS, IN SHADOW: WAR-WEARINESS THE BANNERLORD WAY.
--
-- Notion #904 "Realm conditions" (the reconcile of the old Neural Link pressure model against AiLive, 2026-10-27): a realm's
-- CONDITION is standing state - how worn down it is - kept apart from the call to council (response pressure, which should
-- count events). This slice computes ONE condition, war fatigue, at every census; saves it on its own guarded card; logs it;
-- and shows it beside each realm on the INFLUENCE tab (PRESSURES fold).
-- SHADOW ONLY: no council is told it, and the council trigger does not read it (slices R4/R5 wait on Ken). A condition never
-- filters or ranks a move. The census computation below (ConditionsOnPicture -> ConditionsCompute) is its ONLY writer; the
-- card's read only merges what was saved. Its own file: aic_strategy.lua is shared by four lanes.
--
-- Bannerlord AI Influence v6.0.2, translated term by term (WarStatisticsTracker.cs CalculateWarFatigue :534-580,
-- UpdateWarStatistics :399-467, TrackWarStart :193-298, ApplyDailyFatigueRecovery :508-532; WarFatigueSystem.cs
-- CalculatePeaceDesire :57-83, GetWarFatigueDescription :27-55; KingdomStatementGenerator.cs :1894-1916).
-- 1 Bannerlord day = 1 game hour x pace.
--   fatigue = min(100, base + W), W clamped 0..100, the sum of:
--     fight ships lost since the first war began x 0.2   (casualties x 0.002: an X4 realm fields ~50 warships where a
--                                                         Bannerlord kingdom fields ~5,000 troops, so 1 ship ~ 100 troops)
--     capital ships lost x 2.5                          (lords killed: a capital ship and its captain; the battle record,
--                                                         each battle counted once, however far the record has moved on)
--     sectors lost x 10                                 (settlements lost; a sector won back counts back, as there)
--     shipyards and wharfs lost x 5                     (caravans destroyed, weighted up: a realm's strategic stations)
--     war length: min(10, the sum over its wars of min(war hours / 30, 1) x 10), the hours of each war counted at the pace
--                 in force while they passed (a change of pace counts from then on, it never rewrites a war's past)
--   at war the base fades 0.75 an hour x pace; at peace fatigue AND base recover 3 an hour x pace
--   the first war after peace carries today's fatigue into the base and takes the baselines again
--   peace desire = fatigue/100 + 0.3 x the share of sectors lost + 0.15 when losses grew > 10% since the last half-hour mark
--   bands Fresh / Weary 40 / Exhausted 60 / Critical 85 / Extreme 95, each left only 10 below where it is entered
-- Wars that weary: only against a realm that sits a council. Xenon, Kha'ak, pirates, realms with no council and the player
-- never make one (Bannerlord counts kingdoms; the player as an enemy is Ken's call, #904 D3) - the tab says plainly who such a
-- realm is at war with instead of "at peace". NAMED LIMITS until the #898 grounds ledger answers the hook below: the census
-- counts a realm's ship and sector losses on EVERY front (the Xenon's included - the cause line says "on every front"), and
-- counts them since its first war began (Bannerlord drops an ended war's casualties while another war goes on; the census has
-- no losses per enemy). X4 realms are rarely at peace, so a realm at permanent war only ever climbs (Ken's call, #904 D2).
-- X4 deviation: a war ends after it has been gone an hour of game time (and two censuses) - relations flicker about -0.1.

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(msg)
    if DebugError then DebugError("[AICHAT][CONDITIONS] " .. tostring(msg)) end
end

-- the SETTINGS knobs (POLITICAL > COUNCILS: "War-weariness", "War-weariness pace"), read where they are used
A.CONDITIONS = A.CONDITIONS or { ON = true, PACE = 1 }
-- Bannerlord's constants, translated (not knobs); then this file's own: END_S a war gone this long (game s) is over;
-- WAR_REL the relation at which X4's warships fight (MD #608); FRESH_WORD Bannerlord's first description band (<10);
-- PD_LONG the peace desire its ruler statement names (>0.5); WAIT_ASK / WAIT_MAX the stored record asked again / given up on
A.CONDITIONS_K = { SHIP = 0.2, CAP = 2.5, SEC = 10, YARD = 5, LEN_DAYS = 30, LEN_W = 10, LEN_CAP = 10, REC_H = 3, BASE_H = 0.75,
                   SPIKE = 0.10, SPIKE_ADD = 0.15, SPIKE_H = 0.5, TERR = 0.3, ENTER = { 40, 60, 85, 95 }, HYST = 10,
                   END_N = 2, END_S = 3600, GONE_N = 6, CENSUS_GAP = 60, HOURLY = 3600, STICK = 1, WAR_REL = -0.1,
                   FRESH_WORD = 10, PD_LONG = 0.5, WAIT_ASK = 600, WAIT_MAX = 1200, NAMES = 3 }
A.CONDITIONS_BANDS = { "Fresh", "Weary", "Exhausted", "Critical", "Extreme" }
local BI = {}
for i, b in ipairs(A.CONDITIONS_BANDS) do BI[b] = i end
-- never a council: never a record of their own, never a war that wearies
local NO_COUNCIL = { player = true, xenon = true, khaak = true, civilian = true, criminal = true, smuggler = true, visitor = true }

local function r3(x) return math.floor((tonumber(x) or 0) * 1000 + 0.5) / 1000 end
local function r6(x) return math.floor((tonumber(x) or 0) * 1000000 + 0.5) / 1000000 end   -- hours summed census by census
local function fmt1(x) return string.format("%.1f", tonumber(x) or 0) end
local function plural(n, one, many) return n .. " " .. ((n == 1) and one or many) end
-- a finite whole number of 0 or more, or nil: what the #898 hook and the battle record hand in is checked before it is used
-- (an infinity or NaN would make the card's JSON throw at every census, and show on the tab)
local function whole(x)
    x = tonumber(x)
    if not x or x ~= x or x == math.huge or x == -math.huge then return nil end
    return math.max(0, math.floor(x))
end

-- #898 THE GROUNDS LEDGER HOOK - named, never required. aic_harms.lua (#898 S1, it loads later) may DEFINE it; conditionsgate's
-- shadow check allows that file this one name and nothing else of this file. Called at each census for a realm at war:
--   A.ConditionsLedgerTally(fac, enemies, sinceT, since) -> { ships = n, capitals = n, sectors = n, stations = n } or nil
--     enemies = the realms it is at war with that sit a council; sinceT = when the first of its current wars began (game s);
--     since[enemy] = when THAT war began. Bannerlord counts casualties per war (since[enemy]) and lords, settlements and
--     caravans since sinceT. ships = warships of class M, L or XL THEY destroyed (not fighters: the census's own count takes in
--     every fight ship, #904 D11); capitals = capital ships; sectors = sectors they took; stations = shipyards and wharfs.
--   Each key it gives replaces the census count for that term, once made a whole number of 0 or more. Nil (today): the census
--   counts stand.
A.ConditionsLedgerTally = A.ConditionsLedgerTally or function(fac, enemies, sinceT, since) return nil end

-- ---------------------------------------------------------------- pure
-- does a war with this realm weary us? known = the realms that sit a council (a set)
function A.ConditionsCounts(e, known, self)
    return type(e) == "string" and e ~= "" and e ~= self and not NO_COUNCIL[e] and type(known) == "table" and known[e] ~= nil
end

-- the war-length term: min(10, the sum of min(hours x pace / 30, 1) x 10). pace nil = the setting, read now.
function A.ConditionsLengthTerm(wars, pace)
    local K = A.CONDITIONS_K
    pace = tonumber(pace) or tonumber(A.CONDITIONS.PACE) or 1
    local s = 0
    for _, w in ipairs(wars or {}) do s = s + math.min(math.max(0, tonumber(w.hours) or 0) * pace / K.LEN_DAYS, 1) * K.LEN_W end
    return math.min(K.LEN_CAP, s)
end

-- the band after this level, from the band it was in: entered at ENTER, left only HYST below it (no flapping at the edge)
function A.ConditionsBand(prev, lv)
    local K = A.CONDITIONS_K
    local E = K.ENTER
    lv = tonumber(lv) or 0
    local b = BI[tostring(prev)] or 1
    local up = 1
    for i = 1, #E do if lv >= E[i] then up = i + 1 end end
    if up > b then return A.CONDITIONS_BANDS[up] end
    while b > 1 and lv < E[b - 1] - K.HYST do b = b - 1 end
    return A.CONDITIONS_BANDS[b]
end

-- Bannerlord's peace desire (0..1): fatigue/100 + 0.3 x the share of sectors lost + 0.15 on a casualty spike
function A.ConditionsPeaceDesire(lv, sec0, secLost, spike)
    local K = A.CONDITIONS_K
    local pd = (tonumber(lv) or 0) / 100
    sec0, secLost = tonumber(sec0), tonumber(secLost) or 0
    if sec0 and sec0 > 0 and secLost > 0 then pd = pd + (secLost / sec0) * K.TERR end
    if spike then pd = pd + K.SPIKE_ADD end
    return math.max(0, math.min(1, pd))
end

-- who a realm is at war with when none of its wars wearies it: you, the Xenon, the Kha'ak, then the rest by name
local SPECIAL = { player = "you", xenon = "the Xenon", khaak = "the Kha'ak" }
local OTHER_RANK = { player = 1, xenon = 2, khaak = 3 }
local function enemyName(id)
    if SPECIAL[id] then return SPECIAL[id] end
    local ok, n = pcall(function() return A.FactionName and A.FactionName(id) end)
    return (ok and type(n) == "string" and n ~= "") and n or tostring(id)
end
function A.ConditionsNameList(ids)
    local K = A.CONDITIONS_K
    local out = {}
    for i = 1, math.min(#ids, K.NAMES) do out[i] = enemyName(ids[i]) end
    local more = #ids - #out
    if more > 0 then out[#out + 1] = plural(more, "other", "others") end
    if #out <= 1 then return out[1] or "" end
    return table.concat(out, ", ", 1, #out - 1) .. " and " .. out[#out]
end

-- the causes as in-world facts
local CAUSE = {
    len = function(f)
        local h = math.floor(tonumber(f.longest) or 0)
        if (f.nWars or 0) == 1 then return "at war for " .. h .. " h" end
        return "at war with " .. tostring(f.nWars) .. " realms, the longest " .. h .. " h"
    end,
    -- the census counts every front (the Xenon's too); the ledger, when it answers, only the realms it is at war with
    ship = function(f)
        if f.shipsLedger then return plural(f.ships, "warship lost to its enemies", "warships lost to its enemies") end
        return plural(f.ships, "fight ship lost on every front", "fight ships lost on every front")
    end,
    cap = function(f) return plural(f.caps, "capital ship lost", "capital ships lost") end,
    sec = function(f) return plural(f.secs, "sector lost", "sectors lost") end,
    yard = function(f) return (f.yards == 1) and "a shipyard or wharf lost" or (f.yards .. " shipyards and wharfs lost") end,
    base = function() return "still weary from an earlier war" end,
}
local ORDER = { "len", "ship", "cap", "sec", "yard", "base" }
-- the top one or two causes, and a KEY naming which (the text carries hours, so only the key is compared for the log). Causes
-- already named keep their place unless another beats them by STICK.
function A.ConditionsCauses(parts, f, prevKey)
    local K = A.CONDITIONS_K
    local prev = {}
    for k in tostring(prevKey or ""):gmatch("[^+]+") do prev[k] = true end
    local rank = {}
    for i, k in ipairs(ORDER) do
        local v = tonumber(parts[k]) or 0
        if v > 0 then rank[#rank + 1] = { k = k, v = v, s = v + (prev[k] and K.STICK or 0), i = i } end
    end
    table.sort(rank, function(a, b) if a.s ~= b.s then return a.s > b.s end return a.i < b.i end)
    local top = {}
    for i = 1, math.min(2, #rank) do top[i] = rank[i] end
    table.sort(top, function(a, b) if a.v ~= b.v then return a.v > b.v end return a.i < b.i end)
    local txt, keys = {}, {}
    for _, x in ipairs(top) do keys[#keys + 1] = x.k; txt[#txt + 1] = CAUSE[x.k](f) end
    table.sort(keys)
    return table.concat(keys, "+"), table.concat(txt, "; ")
end

-- ONE CENSUS FOR ONE REALM. rec = its record (nil = first sight); pic = its census picture (A.StratParse); known = the realms
-- that sit a council; now = game seconds; pace = the setting; battles = the battle record's list; tally = the #898 hook.
-- Returns the record (changed in place) and what happened (for the log).
function A.ConditionsCompute(rec, pic, known, now, pace, battles, tally)
    local K = A.CONDITIONS_K
    pace = tonumber(pace) or 1
    now = tonumber(now) or 0
    rec = (type(rec) == "table") and rec or {}
    local info = { new = rec.band == nil, was = rec.band, wasKey = rec.ckey, wasText = rec.cause }
    local lv, base = tonumber(rec.lv) or 0, tonumber(rec.base) or 0
    local dtH = rec.t and math.max(0, math.min(1, (now - rec.t) / 3600)) or 0
    -- the wars that weary, and every other war it is in (for the words only): a relation at X4's war line with the player too
    local wars, others, seen = {}, {}, {}
    for _, w in ipairs(pic.wars or {}) do
        if A.ConditionsCounts(w.enemy, known, pic.fac) then wars[#wars + 1] = w
        elseif type(w.enemy) == "string" and w.enemy ~= "" and w.enemy ~= pic.fac and not seen[w.enemy] then
            seen[w.enemy] = true
            others[#others + 1] = w.enemy
        end
    end
    if tonumber(pic.relp) and tonumber(pic.relp) <= K.WAR_REL and not seen.player then others[#others + 1] = "player" end
    local oi = {}
    for i, e in ipairs(others) do oi[e] = i end
    table.sort(others, function(a, b)
        local ra, rb = OTHER_RANK[a] or 4, OTHER_RANK[b] or 4
        if ra ~= rb then return ra < rb end
        return oi[a] < oi[b]
    end)
    if #wars > 0 then
        rec.offN, rec.noWarT = 0, nil
        if rec.atWar ~= true then
            -- TrackWarStart: the first war after peace carries today's weariness into the base and takes the baselines from the
            -- OLDEST war's own census baseline (a war seen for the first time keeps its real start; a new one starts now)
            local old = wars[1]
            for _, w in ipairs(wars) do if (tonumber(w.hours) or 0) > (tonumber(old.hours) or 0) then old = w end end
            base = lv
            rec.warT = now - (tonumber(old.hours) or 0) * 3600
            rec.ltot0 = pic.ltot and (pic.ltot - (tonumber(old.myLoss) or 0)) or nil
            rec.sec0 = tonumber(old.sec0) or pic.sec
            rec.yw0 = (pic.yards and pic.wharfs) and (pic.yards + pic.wharfs) or nil
            rec.capN, rec.capT, rec.wh, rec.snap, rec.spike, rec.peaceT = 0, nil, {}, nil, false, nil
            rec.atWar = true
            info.started = true
        end
    elseif rec.atWar == true then
        rec.offN = (tonumber(rec.offN) or 0) + 1
        rec.noWarT = rec.noWarT or now
        if rec.offN < K.END_N or now - rec.noWarT < K.END_S then
            -- a war gone for less than an hour is not over: relations flicker about the line, and a reload has not seen every realm
            rec.t = now
            info.held = true
            return rec, info
        end
        -- the peace began when the war was first missed: it recovers from then (at most an hour, as every census)
        dtH = math.max(0, math.min(1, (now - rec.noWarT) / 3600))
        rec.atWar, rec.peaceT = false, rec.noWarT
        info.ended = true
    end
    rec.others = others
    local parts = { len = 0, ship = 0, cap = 0, sec = 0, yard = 0, base = 0 }
    local f = { nWars = #wars, longest = 0, ships = 0, caps = 0, secs = 0, yards = 0 }
    if rec.atWar == true then
        if pic.ltot then
            if rec.ltot0 == nil then rec.ltot0 = pic.ltot
            elseif pic.ltot < rec.ltot0 then rec.ltot0 = pic.ltot; info.rebased = true end   -- the count was reset (#620)
            f.ships = pic.ltot - rec.ltot0
        end
        local warT = tonumber(rec.warT) or now
        -- capitals: every battle since the war began, each counted once - a watermark (the newest battle counted), never a sum
        -- of what the record still holds (it keeps the last 30 battles of the whole galaxy, #904 E1)
        local capT, newest, add = tonumber(rec.capT), tonumber(rec.capT), 0
        for _, b in ipairs((type(battles) == "table") and battles or {}) do
            local bt = (type(b) == "table") and tonumber(b.t) or nil
            if bt and type(b.capl) == "table" and bt >= warT and (capT == nil or bt > capT) then
                add = add + (whole(b.capl[pic.fac]) or 0)
                if newest == nil or bt > newest then newest = bt end
            end
        end
        rec.capN, rec.capT = (tonumber(rec.capN) or 0) + add, newest
        f.caps = rec.capN
        if pic.sec then
            if rec.sec0 == nil then rec.sec0 = pic.sec end
            f.secs = math.max(0, rec.sec0 - pic.sec)
        end
        local yw = (pic.yards and pic.wharfs) and (pic.yards + pic.wharfs) or nil
        if yw then
            if rec.yw0 == nil then rec.yw0 = yw end
            f.yards = math.max(0, rec.yw0 - yw)
        end
        -- war length: each war's hours at the pace in force while they passed (e; first sight: its age so far at today's pace),
        -- and its age as this record has seen it (a, never less than the census clock's). A war that leaves the census keeps its
        -- count for END_S: a relation that flickers about the line restarts the census clock, but it is the same war.
        local wh, nwh, eff, here = (type(rec.wh) == "table") and rec.wh or {}, {}, {}, {}
        for _, w in ipairs(wars) do
            local raw = math.max(0, tonumber(w.hours) or 0)
            local o = wh[w.enemy]
            local e, a
            if type(o) == "table" and tonumber(o.e) then e, a = tonumber(o.e) + dtH * pace, math.max(raw, (tonumber(o.a) or 0) + dtH)
            else e, a = raw * pace, raw end
            nwh[w.enemy], here[w.enemy] = { e = r6(e), a = r6(a) }, true
            eff[#eff + 1] = { hours = e }
            f.longest = math.max(f.longest, a)
        end
        for en, o in pairs(wh) do
            if not here[en] and type(o) == "table" then
                local gone = tonumber(o.gone) or now
                if now - gone < K.END_S then nwh[en] = { e = o.e, a = o.a, gone = gone } end
            end
        end
        rec.wh = nwh
        if type(tally) == "function" then
            local en, since = {}, {}
            for _, w in ipairs(wars) do en[#en + 1] = w.enemy; since[w.enemy] = now - math.max(0, tonumber(w.hours) or 0) * 3600 end
            local ok, t = pcall(tally, pic.fac, en, warT, since)
            if ok and type(t) == "table" then
                local s, c, se, st = whole(t.ships), whole(t.capitals), whole(t.sectors), whole(t.stations)
                if s then f.ships, f.shipsLedger = s, true end
                f.caps, f.secs, f.yards = c or f.caps, se or f.secs, st or f.yards
                info.ledger = true
            end
        end
        parts.len = A.ConditionsLengthTerm(eff, 1)
        parts.ship, parts.cap, parts.sec, parts.yard = f.ships * K.SHIP, f.caps * K.CAP, f.secs * K.SEC, f.yards * K.YARD
        local W = math.max(0, math.min(100, parts.len + parts.ship + parts.cap + parts.sec + parts.yard))
        lv = math.min(100, base + W)
        parts.base = math.min(base, lv)
        base = math.max(0, base - K.BASE_H * pace * dtH)   -- UpdateWarStatistics: old weariness fades slowly while at war
        -- the casualty spike: losses now against the last half-hour mark (Bannerlord's 12-hour update), held until the next one
        if rec.snap == nil or now - (tonumber(rec.snap.t) or 0) >= K.SPIKE_H * 3600 / pace then
            local v0 = rec.snap and tonumber(rec.snap.v) or 0
            rec.spike = (v0 > 0 and f.ships > v0 and (f.ships - v0) / v0 > K.SPIKE) or false
            rec.snap = { t = now, v = f.ships }
        end
        rec.pd = r3(A.ConditionsPeaceDesire(lv, rec.sec0, f.secs, rec.spike))
    else
        -- ApplyDailyFatigueRecovery: at peace, weariness and its base both recover
        lv = math.max(0, lv - K.REC_H * pace * dtH)
        base = math.max(0, base - K.REC_H * pace * dtH)
        rec.pd, rec.spike = 0, false
        parts.base = lv
    end
    for k, v in pairs(parts) do parts[k] = math.floor(v * 100 + 0.5) / 100 end
    rec.lv, rec.base, rec.t, rec.parts = r3(lv), r3(base), now, parts
    rec.nWars, rec.longest = f.nWars, f.longest
    rec.band = A.ConditionsBand(rec.band, rec.lv)
    local key, text
    if rec.atWar == true then
        key, text = A.ConditionsCauses(parts, f, rec.ckey)
        if key == "" then key, text = "war", "newly at war" end
    else
        local ph = rec.peaceT and math.floor(math.max(0, now - rec.peaceT) / 3600) or nil
        local tail = (#others > 0) and ("at war only with " .. A.ConditionsNameList(others)) or nil
        if rec.lv >= 1 then
            key = "after"
            text = (ph == nil) and "its last war is over" or ((ph < 1) and "its last war has just ended" or ("its last war ended " .. ph .. " h ago"))
            if tail then text = text .. "; " .. tail end
        else
            key = "peace"
            text = tail or ((ph == nil) and "at peace" or ((ph < 1) and "newly at peace" or ("at peace for " .. ph .. " h")))
        end
    end
    rec.ckey, rec.cause = key, text
    info.changed = info.new or rec.band ~= info.was or key ~= info.wasKey
    return rec, info
end

-- ---------------------------------------------------------------- the card (merge, never replace; nothing deleted silently)
local TOKEN = "aic_conditions"
A.CONDITIONS_V = 1
A._cond = A._cond or { realms = {} }
local function save()
    if not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    -- cv, not v: EncodeCard stamps v with the card schema (aic_uix.lua CARD_SCHEMA_V); n = the realms a census pictures
    c.cv, c.realms, c.hourlyAt, c.n = A.CONDITIONS_V, A._cond.realms, A._cond.hourlyAt, A._cond.nLast
    A.StoreCard(TOKEN, c)
    A._cond.dirty = nil
end
function A.ConditionsHydrate()
    if A._condHydrated or not A.LoadCard then return end
    A._condHydrated = true
    A.LoadCard(TOKEN, function(card)
        local S = A._cond
        if A._condLoaded then return end   -- a second answer (the read was asked again): the first one stands
        local n, rep = 0, 0
        if type(card) == "table" and type(card.realms) == "table" then
            for fac, r in pairs(card.realms) do
                if type(r) == "table" then
                    local mine = S.realms[fac]
                    if mine == nil then S.realms[fac] = r; n = n + 1
                    elseif type(mine) == "table" and mine.prov then S.realms[fac] = r; n = n + 1; rep = rep + 1 end
                end
            end
            if S.hourlyAt == nil then S.hourlyAt = tonumber(card.hourlyAt) end
            if S.nLast == nil then S.nLast = tonumber(card.n) end
        end
        for _, r in pairs(S.realms) do if type(r) == "table" then r.prov = nil end end
        S.prov = nil
        A._condLoaded = true
        log("AIC CONDITIONS restored: " .. n .. " realm(s) from the save"
            .. ((rep > 0) and (" - " .. rep .. " of them replace what was counted while it was late") or ""))
    end)
end

-- the realms that sit a council (#904 trap T1: after a reload the census has not pictured every realm yet; the councils' own
-- record of every realm they saw, and ours, say who sits one)
local function knownSet()
    local k = {}
    for fac in pairs(A._strat or {}) do k[fac] = true end
    local st = A._stratSt
    if type(st) == "table" and type(st.prev) == "table" then for fac in pairs(st.prev) do k[fac] = true end end
    for fac in pairs(A._cond.realms) do k[fac] = true end
    return k
end

local function realmLine(fac, r, info)
    local why = info.new and "new" or ((r.band ~= info.was) and ("was " .. tostring(info.was)) or ("cause was " .. tostring(info.wasKey)))
    local p = r.parts or {}
    return "AIC CONDITIONS " .. fac .. ": " .. tostring(r.band) .. " (" .. why .. ") - " .. tostring(r.cause)
        .. " | lv=" .. fmt1(r.lv) .. " base=" .. fmt1(r.base) .. " peace=" .. math.floor((tonumber(r.pd) or 0) * 100 + 0.5) .. "%"
        .. " wars=" .. tostring(r.nWars or 0) .. " [len " .. fmt1(p.len) .. " ship " .. fmt1(p.ship) .. " cap " .. fmt1(p.cap)
        .. " sec " .. fmt1(p.sec) .. " yard " .. fmt1(p.yard) .. " base " .. fmt1(p.base) .. "]"
        .. (info.started and " | a war began: its weariness carried into the base" or "") .. (info.ended and " | at peace" or "")
        .. (info.ledger and " | harms from the grounds ledger" or "")
end

local function hourly()
    local n, nw, cnt, top = 0, 0, {}, nil
    for _, b in ipairs(A.CONDITIONS_BANDS) do cnt[b] = 0 end
    for fac, r in pairs(A._cond.realms) do
        if type(r) == "table" and r.band and not r.gone then
            n = n + 1
            if r.atWar == true then nw = nw + 1 end
            cnt[r.band] = (cnt[r.band] or 0) + 1
            local lv, tl = tonumber(r.lv) or 0, top and (tonumber(top.r.lv) or 0) or -1
            if not top or lv > tl or (lv == tl and fac < top.fac) then top = { fac = fac, r = r } end
        end
    end
    local bands = {}
    for _, b in ipairs(A.CONDITIONS_BANDS) do bands[#bands + 1] = b .. " " .. cnt[b] end
    log("AIC CONDITIONS hourly: " .. n .. " realms, " .. nw .. " at war - " .. table.concat(bands, ", ")
        .. (top and (" - most weary " .. top.fac .. " " .. fmt1(top.r.lv) .. " (" .. tostring(top.r.cause) .. ")") or "")
        .. ((A.VET_ENABLED == false) and " - capital ships not counted: the battle record is off" or ""))
end

-- one census sends every realm's picture within a second: the first picture after a gap opens a new census and closes the last
local function newCensus(now)
    local S, K = A._cond, A.CONDITIONS_K
    if S.censusT and now - S.censusT <= K.CENSUS_GAP then return end
    if S.censusT then
        for fac, r in pairs(S.realms) do
            if type(r) == "table" then
                if S.seen and S.seen[fac] then r.miss = 0
                else
                    r.miss = (tonumber(r.miss) or 0) + 1
                    if r.miss >= K.GONE_N and not r.gone then
                        r.gone, S.dirty = now, true
                        log("AIC CONDITIONS " .. fac .. ": missing from the last " .. r.miss .. " censuses - kept on the record, marked gone")
                    end
                end
            end
        end
        S.nLast = S.nThis
        if S.hourlyAt == nil or now - S.hourlyAt >= K.HOURLY then
            S.hourlyAt, S.dirty = now, true
            hourly()
        end
        if S.dirty then save() end   -- a census that never reached the last one's count is saved as it closes
    end
    S.censusT, S.nThis, S.seen = now, 0, {}
end

-- THE CENSUS (AIChat.strat_picture, after aic_strategy.lua's own listener): the only writer of a condition
function A.ConditionsOnPicture(params)
    local S, K = A._cond, A.CONDITIONS_K
    if A.CONDITIONS.ON == false then
        if not S.paused then S.paused = true; log("AIC CONDITIONS off - no realm keeps count; what each had is kept") end
        return
    end
    local now = (GetCurTime and GetCurTime()) or 0
    if not A._condLoaded and not S.prov then
        if A.ConditionsHydrate then A.ConditionsHydrate() end
        if not A._condLoaded then
            -- nothing is counted before the stored record is read (#805); a read that never answers is asked again once, then
            -- given up on: the census counts, the store guard still holds every write, and a late answer replaces that count
            S.waitT = S.waitT or now
            if not S.waitLogged then S.waitLogged = true; log("AIC CONDITIONS waiting for the stored record before the first count") end
            if not S.askedAgain and now - S.waitT >= K.WAIT_ASK then
                S.askedAgain = true
                log("AIC CONDITIONS the stored record has not answered in " .. math.floor(now - S.waitT) .. " s - asked again")
                A._condHydrated = nil
                if A.ConditionsHydrate then A.ConditionsHydrate() end
            end
            if not A._condLoaded then
                if now - S.waitT < K.WAIT_MAX then return end
                S.prov = true
                log("AIC CONDITIONS the stored record has not answered in " .. math.floor(now - S.waitT)
                    .. " s - counting from here; if it answers, the save's record replaces this count")
            end
        end
    end
    local pic = A.StratParse and A.StratParse(params)
    if type(pic) ~= "table" or not pic.fac or pic.fac == "" or NO_COUNCIL[pic.fac] then return end
    if S.paused then
        S.paused, S.resumeAt = nil, now
        log("AIC CONDITIONS on again - counting resumes from here, nothing caught up")
    end
    newCensus(now)
    local rec = S.realms[pic.fac]
    if type(rec) == "table" then
        if S.resumeAt and (tonumber(rec.t) or 0) < S.resumeAt then rec.t = now end   -- the time it was OFF is not counted
        if rec.gone then rec.gone = nil; log("AIC CONDITIONS " .. pic.fac .. ": seen again - its record picks up where it was") end
    end
    local tally = (type(A.ConditionsLedgerTally) == "function") and A.ConditionsLedgerTally or nil
    local r, info = A.ConditionsCompute(rec, pic, knownSet(), now, tonumber(A.CONDITIONS.PACE) or 1,
                                        A._battles and A._battles.list, tally)
    if S.prov and not A._condLoaded then r.prov = true end
    S.realms[pic.fac] = r
    S.seen[pic.fac] = true
    S.nThis = (S.nThis or 0) + 1
    S.dirty = true
    if info.changed then log(realmLine(pic.fac, r, info)) end
    if info.rebased then log("AIC CONDITIONS " .. pic.fac .. ": the loss count was re-based (it fell below the war's baseline)") end
    -- one save a census: when it has pictured as many realms as the last one (that count rides the card, so the first census
    -- after a load is saved once too); a census that never gets there is saved when the next one opens
    if S.nLast ~= nil and S.nThis == S.nLast then save() end
end

-- ---------------------------------------------------------------- what the INFLUENCE tab shows (words only)
local TAB_WORD = { Weary = "war-weary", Exhausted = "exhausted by war", Critical = "near breaking", Extreme = "at breaking point" }
-- a short word for the realm's row; nil when the setting is OFF or the realm has no record. Graded inside Fresh the way
-- Bannerlord's descriptions are (<10 fresh): a Fresh realm that carries an old war's weariness, longs for peace or has passed 10
-- is "holding up", never "unwearied".
function A.ConditionsTabWord(fac)
    if A.CONDITIONS.ON == false then return nil end
    local r = A._cond.realms[tostring(fac or "")]
    if type(r) ~= "table" or r.band == nil or r.gone then return nil end
    local K = A.CONDITIONS_K
    local lv = tonumber(r.lv) or 0
    if r.atWar ~= true then
        if lv < 1 then return (type(r.others) == "table" and #r.others > 0) and "unwearied" or "at peace" end
        if r.band == "Fresh" then return "recovering" end
        return TAB_WORD[r.band]
    end
    if r.band == "Fresh" then
        local worn = tostring(r.ckey or ""):find("base", 1, true) or (tonumber(r.pd) or 0) > K.PD_LONG
        return (lv < K.FRESH_WORD and not worn) and "unwearied" or "holding up"
    end
    return TAB_WORD[r.band]
end
-- the line inside the realm's fold: the word and its top causes, as facts
function A.ConditionsTabLine(fac)
    local w = A.ConditionsTabWord(fac)
    if not w then return nil end
    local r = A._cond.realms[tostring(fac)]
    if w == "at peace" then return "No war-weariness - " .. tostring(r.cause or "at peace") .. "." end
    local s = "War-weariness: " .. w
    if r.atWar == true and (tonumber(r.pd) or 0) > A.CONDITIONS_K.PD_LONG then s = s .. ", and longs for peace" end
    if r.cause and r.cause ~= "" then s = s .. " - " .. r.cause end
    return s .. "."
end

if RegisterEvent then
    -- listeners stack: aic_strategy.lua's own (registered first, it loads first) keeps the councils' picture; this one counts
    RegisterEvent("AIChat.strat_picture", function(_, params)
        local ok, err = pcall(A.ConditionsOnPicture, params)
        if not ok then log("AIC CONDITIONS ERROR: " .. tostring(err)) end
    end)
end
if A.GuardStore then A.GuardStore(TOKEN, save, A.ConditionsHydrate) else pcall(A.ConditionsHydrate) end   -- #781/#805

log("aic_conditions.lua loaded")
