-- aic_track.lua - #729 WHO THE MOD TRACKS (Ken 2026-10-24: "a configuration setting ... how many things the mod will
-- track for NPCs. It should track as many player NPCs as the player wants ... if the mod tracked every single NPC ship,
-- that would just be too much ... turn it on or off for the player, on or off for NPC factions, and adjust how many NPCs
-- the NPC factions get to use"). One persisted card, read by the three places NPCs come in:
--   your officers   - the Officer Corps roster (careers, honours, postings): ON/OFF and how many (0 = all of them)
--   AI factions     - officers whose careers AI factions keep (aces up for promotion by their councils), and the enemy
--                     officers the mod remembers as your rivals: ON/OFF, how many per faction, how many rivals
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][TRACK] " .. tostring(m)) end end
local TOKEN = "aic_track_cfg"
A.TRACK_CFG = A.TRACK_CFG or { player = true, playerMax = 0, ai = true, aiMax = 3, rivals = 12, minRank = 1 }
A.TRACK_CFG.minRank = A.TRACK_CFG.minRank or 1   -- #761 1 = Lieutenant (everyone) ... 7 = Admiral
-- playerMax tops out at 120: the roster's own cap (Corps_officers)
A.TRACK_RANGE = { playerMax = { min = 0, max = 120, step = 10 }, aiMax = { min = 1, max = 20, step = 1 }, rivals = { min = 0, max = 50, step = 2 },
                  minRank = { min = 1, max = 7, step = 1 } }   -- #761

-- the live caps the trackers read (kept in step with the card)
local function apply()
    local c = A.TRACK_CFG
    A.PROMOTE_KEEP = c.aiMax
    if A.RIVALS then A.RIVALS.KEEP = c.rivals end
end
function A.TrackClamp(key, v)
    if key == "player" or key == "ai" then return v == true end
    local r = A.TRACK_RANGE[key]
    v = tonumber(v)
    if not (r and v) then return nil end
    return math.max(r.min, math.min(r.max, math.floor(v)))
end
A.TRACK_SCHEMA_V = 1
local function save()
    if A._trackFutureV then return end
    if not (A.StoreCard and A.NewCard) then return end
    local card = A.NewCard()
    card.sv = A.TRACK_SCHEMA_V
    for k, v in pairs(A.TRACK_CFG) do card[k] = v end
    A.StoreCard(TOKEN, card)
end
function A.TrackSet(key, v)
    local c = A.TrackClamp(key, v)
    if c == nil then return false end
    A.TRACK_CFG[key] = c
    apply()
    save()
    log("TRACK " .. key .. " = " .. tostring(c))
    return true
end
function A.TrackStep(key, dir)
    if key == "player" or key == "ai" then return A.TrackSet(key, not A.TRACK_CFG[key]) end
    local r = A.TRACK_RANGE[key]
    if not r then return false end
    return A.TrackSet(key, (A.TRACK_CFG[key] or r.min) + (dir or 1) * r.step)
end
function A.TrackHydrate()
    if A._trackHydrated or not A.LoadCard then apply(); return end
    A._trackHydrated = true
    A.LoadCard(TOKEN, function(card)
        A._trackFutureV = nil
        if type(card) == "table" then
            local hasCfg = false
            for k in pairs(A.TRACK_CFG) do
                if card[k] ~= nil then hasCfg = true; break end
            end
            local sv = tonumber(card.sv)
            if sv and sv > A.TRACK_SCHEMA_V then
                A._trackFutureV = sv
                log("track cfg schema v" .. sv .. " > supported v" .. A.TRACK_SCHEMA_V .. " - holding writes")
            elseif sv == nil and hasCfg then
                log("track cfg migrated schema v0 -> v" .. A.TRACK_SCHEMA_V)
            end
            for k in pairs(A.TRACK_CFG) do
                if card[k] ~= nil then local c = A.TrackClamp(k, card[k]); if c ~= nil then A.TRACK_CFG[k] = c end end
            end
        end
        apply()
        log("tracking: your officers " .. (A.TRACK_CFG.player and "ON" or "OFF") .. " (" .. ((A.TRACK_CFG.playerMax > 0) and A.TRACK_CFG.playerMax or "all")
            .. "), AI factions " .. (A.TRACK_CFG.ai and "ON" or "OFF") .. " (" .. A.TRACK_CFG.aiMax .. " per faction, " .. A.TRACK_CFG.rivals .. " rivals)")
    end)
end

-- pure: your officers the mod keeps careers for. OFF = none; a cap keeps the ones commanding the most ships first
-- (fleet commanders before lone pilots), then by name - so the officers who matter most are never the ones dropped.
function A.TrackPlayerOfficers(list, cfg)
    cfg = cfg or A.TRACK_CFG
    if type(list) ~= "table" then return list end
    if cfg.player == false then return {} end
    -- #761 below the lowest tracked rank, an officer is not tracked (no career, honours, confidence or reviews kept for him)
    local minR = tonumber(cfg.minRank) or 1
    if minR > 1 and A.CorpsRankOf and A.RankN then
        local keep = {}
        for _, o in ipairs(list) do
            local rk = A.CorpsRankOf(o, A._rankRegistry)
            if (A.RankN(rk) or 1) >= minR then keep[#keep + 1] = o end
        end
        list = keep
    end
    local max = tonumber(cfg.playerMax) or 0
    if max <= 0 or #list <= max then return list end
    local s = {}
    for i, o in ipairs(list) do s[i] = o end
    table.sort(s, function(a, b)
        if (a.subs or 0) ~= (b.subs or 0) then return (a.subs or 0) > (b.subs or 0) end
        return tostring(a.name) < tostring(b.name)
    end)
    local out = {}
    for i = 1, max do out[i] = s[i] end
    return out
end
-- pure: the rival ledger kept to its cap - the officers you met longest ago go first, declared rivals last
function A.TrackPruneRivals(ledger, keep)
    if type(ledger) ~= "table" or type(ledger.list) ~= "table" then return 0 end
    keep = tonumber(keep) or 12
    local all = {}
    for seed, r in pairs(ledger.list) do all[#all + 1] = { seed = seed, rival = r.rival and 1 or 0, last = tonumber(r.last) or 0 } end
    if #all <= keep then return 0 end
    table.sort(all, function(a, b) if a.rival ~= b.rival then return a.rival < b.rival end; return a.last < b.last end)
    local n = 0
    for i = 1, #all - keep do ledger.list[all[i].seed] = nil; n = n + 1 end
    return n
end

A.TrackHydrate()
log("aic_track.lua loaded")
