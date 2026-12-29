-- aic_newstravel.lua - SPEC-912 P3b NEWS TRAVELS (Ken 2026-10-28: news travels "by distance + channel" - its own sector and the
-- realms it is about know first, the neighbouring sectors after a few hours, the galaxy within a day; officers and intelligence
-- people faster; comms range shapes it). Contract 11 Phase 3: "introduce learned-at". Design: Notion SPEC-912 Phase 3 page.
--
-- Before this, everyone the news gate admitted knew an event the moment it was recorded (Phase 0 F5). Now each event reaches a
-- person at learned_at = when it was recorded + a delay:
--   the realms it is about, and anyone in its own sector    at once
--   elsewhere                                               the jumps from its sector to his x the pace
--   an event with no place (a declaration, a scandal)       6 x the pace (the galaxy in 90 minutes at NORMAL)
--   officers and intelligence people (and a council)        half the delay; comms range OFF (the galaxy talks freely) halves it again
-- The jumps come from the GATE MAP MD sends once a session (ai_influence_chat.xml Sector_links: the engine's own jump - a gate,
-- an accelerator or a superhighway entry). Until it arrives, an event with a place travels like one without.
-- Fail-open, by design: an event with no stamp, or stamped AHEAD of this clock, is heard as before; so is anything with no
-- listener (the galactic newscast is the channel news travels on, not a listener).
-- SETTINGS: SOCIAL > WORLD "News travels" (NEWS_TRAVEL.pace, hours a jump): INSTANT 0 (as before, byte for byte) / FAST 0.1 /
-- NORMAL 0.25 / SLOW 1. Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][NEWSTRAVEL] " .. tostring(m)) end end

A.NEWS_TRAVEL = A.NEWS_TRAVEL or {}
-- hours a jump. Calibrated LIVE 2026-10-28: the world records ~10 events a game hour and keeps the last 30 (~3 h), so "the galaxy
-- within a day" (1 h a jump) starved everyone far from an event - it scrolled out before it reached them (a captain heard no
-- news at all). NORMAL is a quarter hour a jump: the galaxy in 90 minutes, an officer in 45.
if A.NEWS_TRAVEL.pace == nil then A.NEWS_TRAVEL.pace = 0.25 end
if A.NEWS_TRAVEL.galaxy == nil then A.NEWS_TRAVEL.galaxy = 6 end  -- the jumps an event with no place counts as

A._secAdj = A._secAdj or nil   -- sector name -> { neighbour names } (nil until MD sends the map)
local hops = {}                -- "from\0to" -> jumps (false = unreachable), cleared when a map arrives
local askedAt = nil

-- pure: the wire "n=<count>|map=^A~B~C^B~A" -> { A = { "B", "C" }, B = { "A" } }, count
function A.SectorLinksParse(p)
    local s = tostring(p or "")
    local map = s:match("map=(.*)$") or ""
    local adj, n = {}, 0
    for row in map:gmatch("[^%^]+") do
        local name, rest = row:match("^([^~]+)(.*)$")
        if name and name ~= "" then
            local t = {}
            for nb in rest:gmatch("~([^~]+)") do t[#t + 1] = nb end
            adj[name] = t
            n = n + 1
        end
    end
    return adj, n
end

function A.SectorLinksSet(adj)
    A._secAdj = adj
    for k in pairs(hops) do hops[k] = nil end
end

-- the jumps between two sectors (breadth-first over the map; cached); nil when the map has not arrived or either is unknown
function A.SectorHops(from, to)
    from, to = tostring(from or ""), tostring(to or "")
    if from == "" or to == "" then return nil end
    if from == to then return 0 end
    local adj = A._secAdj
    if type(adj) ~= "table" or not adj[from] or not adj[to] then return nil end
    local key = from .. "\0" .. to
    if hops[key] ~= nil then return hops[key] or nil end
    local seen, q, qi = { [from] = 0 }, { from }, 1
    while qi <= #q do
        local cur = q[qi]; qi = qi + 1
        for _, nb in ipairs(adj[cur] or {}) do
            if seen[nb] == nil then
                seen[nb] = seen[cur] + 1
                if nb == to then hops[key] = seen[nb]; return seen[nb] end
                q[#q + 1] = nb
            end
        end
    end
    hops[key] = false
    return nil
end

local function askMap()
    if A._secAdj or not AddUITriggeredEvent then return end
    local t = GetCurTime and tonumber(GetCurTime()) or 0
    if askedAt and t - askedAt < 30 then return end   -- 1207: an ask the game did not answer is made again
    askedAt = t
    pcall(function() AddUITriggeredEvent("ai_influence", "sector_links") end)
    log("asked MD for the gate map")
end

A.SectorLinksAsk = askMap   -- 1206: a reroute needs the map too

local function onAir() return (tonumber(A.NEWS_TRAVEL.pace) or 0) > 0 end

-- the hours after it was recorded that this event reaches this listener (0 = at once)
function A.NewsDelay(e, viewer)
    local pace = tonumber(A.NEWS_TRAVEL.pace) or 0
    if pace <= 0 or type(e) ~= "table" or type(viewer) ~= "table" then return 0 end
    -- the realms it is about hear at once (an event "for all" has no such party)
    if e.a ~= "all" and A.NewsInvolved and A.NewsInvolved(e, viewer) then return 0 end
    local here = tostring(viewer.psector or "")
    local origin = tostring(e.loc or ((e.k == "crisis") and e.b) or "")
    if origin ~= "" and here == origin then return 0 end
    local dom, tier = "," .. tostring(viewer.domain or "") .. ",", tostring(viewer.tier or "")
    -- officers and intelligence people - and a council (a realm's government listens from no one sector) - hear faster
    local fast = (here == "" or tier == "high" or dom:find(",military,", 1, true) or dom:find(",political,", 1, true)) and 0.5 or 1
    local comms = ((tonumber(A.RANGE_MODE) or 0) == 0) and 0.5 or 1   -- comms range OFF: the galaxy talks freely
    local jumps
    if origin ~= "" and here ~= "" then
        jumps = A.SectorHops(origin, here)
        if jumps == nil then askMap() end
    end
    return (jumps or tonumber(A.NEWS_TRAVEL.galaxy) or 6) * pace * fast * comms
end

-- has this event reached this listener yet? -> true | false, hours still to go
function A.NewsReached(e, viewer, now)
    if not onAir() or type(e) ~= "table" or type(viewer) ~= "table" then return true end
    local d = tonumber(e.d)
    now = tonumber(now) or (A.GameDay and A.GameDay()) or 0
    if not d or d > now then return true end   -- unstamped, or stamped ahead of this clock: heard, as before
    local left = d + A.NewsDelay(e, viewer) - now
    if left <= 0 then return true end
    return false, left
end

if RegisterEvent then
    -- 1207 (live 1206): the first raid after a load found no map, so a miner was offered no quiet sector and held. The map is asked
    -- for when the officer list arrives: the game's side is up by then.
    RegisterEvent("AIChat.corps_officers", function() askMap() end)
    RegisterEvent("AIChat.sector_links", function(_, p)
        local adj, n = A.SectorLinksParse(p)
        if n > 0 then
            A.SectorLinksSet(adj)
            log("gate map: " .. n .. " sector(s)")
        else
            log("gate map came back EMPTY - news with a place travels as news without one")
        end
    end)
end

log("aic_newstravel.lua loaded")
