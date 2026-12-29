-- SPEC-EMERGENCE-1 Slice E4 (#175): Event-Triggered Decisions & Drives.
-- Connects E2's typed world-event bus (BusSubscribe / BusStake / BusEmit) with
-- E3's shared verb registry (VerbActorTier / VerbMenuFor / VerbExecute) so
-- governors, station managers, AI officers and civilian/military captains act
-- on their own when events touch their command, station, office, or grudges.
-- Respects fog of war, request governor limits (LlmHeld -> hold cleanly),
-- standing-order defaults on model failures, and player settings.

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(m)
    if DebugError then DebugError("[AICHAT][EMERGENCE] " .. tostring(m)) end
end

local function trim(s)
    return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function low(s)
    return trim(s):lower()
end

local function clamp(v, lo, hi)
    v = tonumber(v) or lo
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

local function gameNow()
    if GetCurTime then
        local ok, v = pcall(GetCurTime)
        if ok and tonumber(v) then return math.floor(tonumber(v)) end
    end
    return 0
end

local function facLabel(fac)
    local f = trim(fac)
    if f == "" then return "no realm" end
    if low(f) == "player" then return "your forces" end
    if type(rawget(A, "FacDisplay")) == "function" then
        local ok, lbl = pcall(A.FacDisplay, f)
        if ok and trim(lbl) ~= "" then return trim(lbl) end
    end
    if type(rawget(A, "FactionName")) == "function" then
        local ok, lbl = pcall(A.FactionName, f)
        if ok and trim(lbl) ~= "" and low(lbl) ~= low(f) then return trim(lbl) end
    end
    return (f:gsub("_", " "):gsub("(%a)([%w']*)", function(a, b) return a:upper() .. b end))
end

local function copyShallow(t)
    if type(t) ~= "table" then return t end
    local out = {}
    for k, v in pairs(t) do
        if type(v) == "table" then
            local sub = {}
            for sk, sv in pairs(v) do sub[sk] = sv end
            out[k] = sub
        else
            out[k] = v
        end
    end
    return out
end

-- Meaningful player-controlled defaults (mode: 2=ACTIVE, 1=CONSERVATIVE, 0=OFF; scope: 2=EVERYONE, 1=OWN ONLY, 0=AI ONLY).
A.EMERGENCE = A.EMERGENCE or {
    mode = 2,
    scope = 2,
    cooldownActive = 600,
    cooldownConservative = 1200,
    minStakeActive = 35,
    minStakeConservative = 60,
    maxPerEventActive = 2,
    maxPerEventConservative = 1,
    maxInFlight = 2,
    maxDepth = 4,
    historyCap = 120,
}

function A.EmergenceSetMode(v)
    local n = math.floor(tonumber(v) or 2)
    if n < 0 then n = 0 elseif n > 2 then n = 2 end
    A.EMERGENCE.mode = n
    return n
end

function A.EmergenceSetScope(v)
    local n = math.floor(tonumber(v) or 2)
    if n < 0 then n = 0 elseif n > 2 then n = 2 end
    A.EMERGENCE.scope = n
    return n
end

function A.EmergenceConfig()
    local mode = math.floor(tonumber(A.EMERGENCE.mode) or 0)
    local scope = math.floor(tonumber(A.EMERGENCE.scope) or 2)
    local conserv = (mode == 1)
    return {
        mode = mode,
        scope = scope,
        cooldown_s = conserv and (tonumber(A.EMERGENCE.cooldownConservative) or 1200) or (tonumber(A.EMERGENCE.cooldownActive) or 600),
        minStake = conserv and (tonumber(A.EMERGENCE.minStakeConservative) or 60) or (tonumber(A.EMERGENCE.minStakeActive) or 35),
        maxPerEvent = conserv and (tonumber(A.EMERGENCE.maxPerEventConservative) or 1) or (tonumber(A.EMERGENCE.maxPerEventActive) or 2),
        maxInFlight = math.max(1, math.floor(tonumber(A.EMERGENCE.maxInFlight) or 2)),
        maxDepth = math.max(1, math.floor(tonumber(A.EMERGENCE.maxDepth) or 4)),
    }
end

local function newRuntime()
    return {
        actors = {},
        cooldowns = {},
        holds = {},
        inFlight = {},
        history = {},
        seq = 0,
        boundBus = false,
        stats = {
            eventsSeen = 0,
            decided = 0,
            acted = 0,
            pending = 0,
            held = 0,
            fallback = 0,
            budgetHeld = 0,
            cancelled = 0,
            refused = 0,
        },
    }
end

A._emergence = A._emergence or newRuntime()
if not A._emergence.actors then A._emergence.actors = {} end
if not A._emergence.cooldowns then A._emergence.cooldowns = {} end
if not A._emergence.holds then A._emergence.holds = {} end
if not A._emergence.inFlight then A._emergence.inFlight = {} end
if not A._emergence.history then A._emergence.history = {} end
if not A._emergence.stats then A._emergence.stats = newRuntime().stats end

local function actorIdOf(agent)
    if type(agent) ~= "table" then return "" end
    local id = trim(agent.id or agent.token or agent.seed or agent.shipId or agent.stationId or agent.name or "")
    return id
end

local function actorNameOf(agent)
    if type(agent) ~= "table" then return "Commander" end
    local n = trim(agent.name or agent.by or "")
    if n ~= "" then return n end
    if trim(agent.role) ~= "" then return trim(agent.role) end
    return "Commander"
end

-- Canonical actor vs flavor check: reuses E3 VerbActorTier when present, else faithful command fallback.
local function checkTier(agent)
    if type(rawget(A, "VerbActorTier")) == "function" then
        return A.VerbActorTier(agent)
    end
    if type(agent) ~= "table" or agent.isFlavor == true or agent.isPassenger == true then
        return "flavor", {}, "flavor NPC (no command)"
    end
    local r = low(agent.role)
    local pos = {}
    if agent.isGovernor == true or r == "governor" then pos.governor = true end
    if agent.isManager == true or r == "manager" or low(agent.controlpost) == "manager" then pos.manager = true end
    if agent.isCouncil == true or r == "head of state" or r == "council" or r == "leader" then pos.leader = true end
    if agent.isEnvoy == true or r == "faction representative" or r == "envoy" then pos.envoy = true end
    if agent.isSpy == true or r == "spy" or r == "agent" then pos.spy = true end
    if agent.isOfficer == true or r == "officer" then pos.officer = true end
    local hasShip = trim(agent.shipId or agent.cmdid or agent.ship or "") ~= ""
    if (agent.hasCommand == true or low(agent.controlpost) == "aipilot" or r == "captain" or (hasShip and agent.hasCommand ~= false and r ~= "marine" and r ~= "service crew" and r ~= "passenger")) then
        pos.captain = true
    end
    if next(pos) ~= nil then return "actor", pos, "actor" end
    return "flavor", {}, "flavor NPC (no command)"
end

function A.EmergenceRegisterActor(actor)
    if type(actor) ~= "table" then return false, "invalid actor" end
    local id = actorIdOf(actor)
    if id == "" then return false, "missing actor id" end
    A._emergence.actors[id] = copyShallow(actor)
    A._emergence.actors[id].id = id
    return true, id
end

function A.EmergenceUnregisterActor(id)
    id = trim(id)
    if id == "" or not A._emergence.actors[id] then return false end
    A._emergence.actors[id] = nil
    return true
end

function A.EmergenceActors()
    local out = {}
    local seen = {}
    for id, act in pairs(A._emergence.actors) do
        local tier = checkTier(act)
        if tier == "actor" then
            out[#out + 1] = copyShallow(act)
            seen[low(id)] = true
        end
    end
    -- Synthesize live officers/governors from corps or gov stores if loaded and not already registered.
    local corps = rawget(A, "_corps")
    if type(corps) == "table" and type(corps.officers) == "table" then
        for tok, o in pairs(corps.officers) do
            local tid = trim(o.token or tok)
            if type(o) == "table" and tid ~= "" and not seen[low(tid)] and o.dead ~= true and o.retired ~= true then
                local shipId = trim(o.shipId or o.idcode or o.ship or "")
                local cand = {
                    id = tid,
                    token = tid,
                    seed = o.seed or tid,
                    name = o.name,
                    role = trim(o.role or "captain"),
                    fac = trim(o.fac or "player"),
                    sector = trim(o.sector or ""),
                    shipId = shipId,
                    isOfficer = true,
                    isPlayerFaction = (low(o.fac or "player") == "player"),
                    hasCommand = (shipId ~= ""),
                    card = o.card,
                }
                if checkTier(cand) == "actor" then
                    out[#out + 1] = cand
                    seen[low(tid)] = true
                end
            end
        end
    end
    -- CLAUDE (Gemini offline) build 976: live 975 had ZERO actors - nothing registers any, and A._corps has no .officers field
    -- (the roster is A._corpsOfficersAll), so no NPC could ever act. The real sources:
    -- (1) the player's officers: each commands a real ship (o.id is its idcode); civilian craft included (Ken 2026-11-29)
    for _, o in ipairs(type(rawget(A, "_corpsOfficersAll")) == "table" and A._corpsOfficersAll or {}) do
        local tid = trim(type(o) == "table" and (o.token or o.seed) or "")
        -- review #175 P2 (build 978): an officer in a spacesuit commands no ship (the roster marks spacesuit=true) - not an actor
        if tid ~= "" and not seen[low(tid)] and o.dead ~= true and o.retired ~= true and o.spacesuit ~= true then
            local shipId = trim(o.id or "")
            local cand = {
                id = tid, token = tid, seed = o.seed or tid, name = o.name, role = "captain", fac = "player",
                sector = trim(o.sector or ""), shipId = shipId, ship = o.ship, isOfficer = true, isPlayerFaction = true,
                hasCommand = (shipId ~= ""), civilian = (o.civilian == true),
            }
            if checkTier(cand) == "actor" then
                out[#out + 1] = cand
                seen[low(tid)] = true
            end
        end
    end
    -- (3) build 979: AI station managers found by the actor census (md/aic_actor_census.xml) where events happened; an hour old
    -- and they leave the pool until a new event there brings them back
    local tNowA = gameNow()
    for sid, m in pairs(type(rawget(A, "_aiActors")) == "table" and A._aiActors or {}) do
        if type(m) == "table" and not seen[low(sid)] and (tNowA - (tonumber(m.seen_t) or 0)) <= 3600 then
            out[#out + 1] = copyShallow(m)
            seen[low(sid)] = true
        end
    end
    -- (2) each realm's council (A._strat holds one picture per realm): its leaders decide for the realm (diplomacy, treaties,
    -- envoys, petitions - the leader verbs). Xenon and Kha'ak have no council.
    for fac, pic in pairs(type(rawget(A, "_strat")) == "table" and A._strat or {}) do
        local f = low(fac)
        local cid = "council:" .. f
        if type(pic) == "table" and f ~= "" and f ~= "player" and f ~= "xenon" and f ~= "khaak" and not seen[cid] and pic.locked ~= true then
            local cand = {
                id = cid, token = cid, seed = cid, name = tostring(pic.name or f) .. " council", role = "council", fac = f,
                sector = "", isCouncil = true, isPlayerFaction = false, hasCommand = false,
            }
            if checkTier(cand) == "actor" then
                out[#out + 1] = cand
                seen[cid] = true
            end
        end
    end
    return out
end

-- Extract agent drives from real card traits, loyalty, remembered wrongs, and consecutive hold pressure.
function A.EmergenceDrives(agent, ev, nowSec)
    agent = type(agent) == "table" and agent or {}
    local id = actorIdOf(agent)
    local card = agent.card
    local fac = trim(agent.fac or "")
    local token = trim(agent.token or agent.seed or id)

    local traits = { nerve = 5, duty = 5, suspicion = 5, greed = 5 }
    if type(rawget(A, "DndTraits")) == "function" then
        -- #278 (seen live on 1211): with no card this failed quietly, and every station manager and captain of every realm had the same
        -- flat character, 5 of 10 throughout. The mint is by name and culture; a captain's is the one he has if you hail him.
        local ok, dt = pcall(A.DndTraits, type(card) == "table" and card or {}, trim(agent.traitToken or "") ~= "" and agent.traitToken or token, fac ~= "" and fac or nil)
        if ok and type(dt) == "table" then
            traits.nerve = clamp(dt.nerve, 0, 10)
            traits.duty = clamp(dt.duty, 0, 10)
            traits.suspicion = clamp(dt.suspicion, 0, 10)
            traits.greed = clamp(dt.greed, 0, 10)
        end
    end
    if type(agent.traits) == "table" then
        for _, k in ipairs({ "nerve", "duty", "suspicion", "greed" }) do
            if agent.traits[k] ~= nil then traits[k] = clamp(agent.traits[k], 0, 10) end
        end
    end

    local loyalty = 50
    if tonumber(agent.loyalty) then
        loyalty = clamp(agent.loyalty, 0, 100)
    elseif type(card) == "table" and type(rawget(A, "LoyaltyOf")) == "function" then
        local ok, lval = pcall(A.LoyaltyOf, card)
        if ok and tonumber(lval) then loyalty = clamp(lval, 0, 100) end
    end

    local grudges = {}
    if type(agent.grudges) == "table" then
        for _, g in ipairs(agent.grudges) do
            if trim(g) ~= "" then grudges[#grudges + 1] = trim(g) end
        end
    end
    if type(card) == "table" and type(rawget(A, "TemperWrongs")) == "function" then
        local ok, wl = pcall(A.TemperWrongs, card, 3)
        if ok and type(wl) == "table" then
            for _, w in ipairs(wl) do
                if trim(w) ~= "" then grudges[#grudges + 1] = trim(w) end
            end
        end
    end

    local holds = math.max(0, math.floor(tonumber(A._emergence.holds[id]) or 0))
    local holdPressure = clamp(holds * 20, 0, 100)

    local evType = low(type(ev) == "table" and ev.type or "")
    local evWho = low(type(ev) == "table" and (ev.who or "") or "")
    local evWhoName = low(type(ev) == "table" and (ev.whoName or "") or "")
    local grudgeMatch = false
    for _, g in ipairs(grudges) do
        local lg = low(g)
        if (evWho ~= "" and lg:find(evWho, 1, true)) or (evWhoName ~= "" and lg:find(evWhoName, 1, true)) then
            grudgeMatch = true
            break
        end
    end

    local dangerBonus = (evType == "combat" or evType == "loss" or evType == "war") and 12 or 0
    local ambition = clamp(traits.greed * 6 + traits.duty * 2 + holds * 12, 0, 100)
    local fear = clamp((10 - traits.nerve) * 8 + dangerBonus, 0, 100)
    local grievance = clamp(traits.suspicion * 5 + (#grudges * 18) + (grudgeMatch and 20 or 0), 0, 100)

    local _, posSet = checkTier(agent)
    local goals = trim(agent.goals or "")
    if goals == "" then
        if posSet.leader then goals = "Protect the realm's power, alliances and war posture."
        elseif posSet.governor then goals = "Keep sector order, trade security and readiness."
        elseif posSet.manager then goals = "Protect station supply, docked freighters and local trade."
        elseif posSet.envoy then goals = "Press the realm's diplomatic terms and watch rivals."
        elseif posSet.spy then goals = "Exploit gaps in rival security and harvest secrets."
        elseif posSet.officer then goals = "Carry out standing orders and protect your command."
        elseif posSet.captain and agent.aiShip == true then goals = "Fight for your realm: keep its space, its stations and its shipping safe, and keep your warship fit to fight."   -- #278: a warship's captain had a trader's goal
        elseif posSet.captain then goals = "Keep your vessel safe and protect profitable routes."
        else goals = "Observe developments." end
    end

    return {
        nerve = traits.nerve,
        duty = traits.duty,
        suspicion = traits.suspicion,
        greed = traits.greed,
        loyalty = loyalty,
        ambition = ambition,
        fear = fear,
        grievance = grievance,
        holds = holds,
        holdPressure = holdPressure,
        grudges = grudges,
        grudgeMatch = grudgeMatch,
        standingGoals = goals,
    }
end

function A.EmergenceDrivesPrompt(drives, actor)
    if type(drives) ~= "table" then return "" end
    local lines = {
        string.format("YOUR DRIVES: duty %d/10, nerve %d/10, suspicion %d/10, greed %d/10, loyalty %d/100.",
            drives.duty, drives.nerve, drives.suspicion, drives.greed, drives.loyalty),
        string.format("PRESSURES: ambition %d/100, fear %d/100, grievance %d/100.",
            drives.ambition, drives.fear, drives.grievance),
        "STANDING GOAL: " .. trim(drives.standingGoals),
    }
    if (drives.holds or 0) >= 2 then
        lines[#lines + 1] = string.format("RESTLESSNESS (%d/100): You have stood by %d times in a row; inaction looks weak and risks your standing.",
            drives.holdPressure, drives.holds)
    end
    if type(drives.grudges) == "table" and #drives.grudges > 0 then
        lines[#lines + 1] = "REMEMBERED GRUDGES: " .. table.concat(drives.grudges, "; ")
    end
    return table.concat(lines, "\n")
end

-- #278: THE ODDS a realm's captain can know, from the census (md/aic_actor_census.xml). They are true for a minute and a half.
A.EMERGENCE_ODDS_S = 90
local BAND_SAY = { SUPERIOR = "your side is the stronger", PARITY = "the strengths are about even",
                   OUTGUNNED = "you are outgunned", OVERMATCHED = "you are overmatched" }
-- pure: "id~foes~capitals~the Commander's~their hull~their fire~ours~our hull~our fire~nearest km~foes in the sector~nearest km"
function A.EmergenceOddsParse(row)
    local f = {}
    for x in (tostring(row or "") .. "~"):gmatch("([^~]*)~") do f[#f + 1] = x end
    if #f < 12 or trim(f[1]) == "" then return nil end
    for i = 2, 12 do f[i] = tonumber(f[i]); if not f[i] then return nil end end
    return trim(f[1]), { seed = (f[13] or ""):match("^%-?%d+$"), tN = f[2], tB = f[3], tP = f[4], tE = f[5], tD = f[6], oN = f[7], oE = f[8], oD = f[9], km = f[10], sN = f[11], sKm = f[12] }
end
function A.EmergenceOddsFresh(actor, nowSec)
    local o = type(actor) == "table" and actor.odds or nil
    if type(o) ~= "table" then return nil end
    local age = (tonumber(nowSec) or gameNow()) - (tonumber(o.t) or -1e9)
    return (age >= 0 and age <= A.EMERGENCE_ODDS_S) and o or nil
end
function A.EmergenceOddsBand(o)
    if type(o) ~= "table" or (o.tN or 0) <= 0 or type(rawget(A, "SaBand")) ~= "function" then return nil end
    return A.SaBand(o.tE / math.max(1, o.oD), o.oE / math.max(1, o.tD), o.tD, o.oD)
end
-- every hostile he knows of is the Commander's: the engine's attack order never names those (md/aic_actor_census.xml), so
-- attacking is no option for him, whoever decides (aic_verbs.lua ai_intercept)
function A.EmergenceOnlyCommanders(actor, nowSec)
    local o = A.EmergenceOddsFresh(actor, nowSec)
    return o ~= nil and o.tN > 0 and o.tP >= o.tN and o.sN <= o.tN
end
-- pure: one plain line, "" when nothing fresh is known
function A.EmergenceOddsLine(actor, nowSec)
    local o = A.EmergenceOddsFresh(actor, nowSec)
    if not o then return "" end
    local function n(v, one, many) return v .. " " .. ((v == 1) and one or many) end
    local L = {}
    if o.tN > 0 then
        L[1] = "ON YOUR SCANNERS: " .. n(o.tN, "hostile warship", "hostile warships") .. ((o.tB > 0) and (" (" .. n(o.tB, "capital ship", "capital ships") .. ")") or "")
            .. ((o.km >= 0) and (", the nearest " .. math.floor(o.km) .. " km off") or "") .. "."
        L[#L + 1] = (o.oN > 0) and (n(o.oN, "other warship", "other warships") .. " of your realm with you.") or "No other warship of your realm with you."
        local b = BAND_SAY[A.EmergenceOddsBand(o) or ""]
        if b then L[#L + 1] = "Measured by hulls and guns, " .. b .. "." end
        if o.tP >= o.tN then L[#L + 1] = "They are all the Commander's ships: an attack order will not name them." end
    else
        L[1] = "ON YOUR SCANNERS: no hostile warship."
        if o.sN == 0 then L[#L + 1] = "Your realm's watch reports none in this sector now." end
    end
    if o.sN > o.tN then
        L[#L + 1] = "Your realm's watch reports " .. n(o.sN, "hostile warship", "hostile warships") .. " in this sector"
            .. ((o.tN == 0 and o.sKm >= 0) and (", the nearest " .. math.floor(o.sKm) .. " km off") or "") .. "."
    end
    return table.concat(L, " ")
end

-- Local fog-of-war + stake fallback when aic_eventbus.lua is absent in isolated tests.
local function fallbackBusStake(ev, agent)
    local vis = low(ev.vis or "public")
    local aId = low(actorIdOf(agent))
    local aFac = low(agent.fac or "")
    local aSec = low(agent.sector or "")
    local aShip = low(agent.shipId or agent.cmdid or "")
    local eWho = low(ev.who or "")
    local eTgt = low(ev.target or "")
    local eWhere = low(ev.where or "")
    local eFac = low(ev.fac or "")

    local isParticipant = (aId ~= "" and (eTgt == aId or eWho == aId)) or (aShip ~= "" and (eTgt == aShip or eWho == aShip))
    local inWitness = false
    if type(ev.witnesses) == "table" then
        for _, w in ipairs(ev.witnesses) do
            if low(w) == aId or (aFac ~= "" and low(w) == aFac) then inWitness = true; break end
        end
    end

    if vis == "secret" then
        local holder = low(ev.secretHolder or "")
        if not (isParticipant or inWitness or (holder ~= "" and holder == aId) or (aFac ~= "" and eFac == aFac)) then
            return 0, "unseen secret", false
        end
    elseif vis == "local" then
        if not (isParticipant or inWitness or (aSec ~= "" and eWhere ~= "" and aSec == eWhere)) then
            return 0, "outside local sector", false
        end
    elseif vis == "faction" then
        if not (isParticipant or inWitness or (aFac ~= "" and (eFac == aFac or eTgt == aFac or eWho == aFac))) then
            return 0, "faction internal", false
        end
    end

    local score = 15
    if isParticipant then score = score + 50 end
    if aSec ~= "" and eWhere ~= "" and aSec == eWhere then score = score + 25 end
    if aFac ~= "" and (eTgt == aFac or eFac == aFac) then score = score + 20 end
    if low(ev.type) == "war" or low(ev.type) == "loss" or low(ev.type) == "combat" then score = score + 15 end
    if score > 100 then score = 100 end
    return score, "perceived", true
end

local function scopePermitsActor(scope, actor)
    local isPl = (actor.isPlayerFaction == true or low(actor.fac) == "player")
    if scope == 1 then return isPl end
    if scope == 0 then return not isPl end
    return true
end

local function inFlightCount()
    local n = 0
    for _ in pairs(A._emergence.inFlight) do n = n + 1 end
    return n
end

local buildEventMenuCtx
function A._EmergenceMenuCtx(actor, ev, ctx) return buildEventMenuCtx(actor, ev, ctx) end   -- build 1021: for the E4 gate
buildEventMenuCtx = function(actor, ev, ctx)
    ctx = type(ctx) == "table" and ctx or {}
    local evObj = type(ev) == "table" and ev or {}
    -- CLAUDE (Gemini offline) build 985 (live 984: Hatikvah denounced the Pioneers for GIVING it a warship): a friendly act
    -- (a gift, a sale, a pact, compliance) offers no denunciation; peaceful supply_trade / contract_paid / ledger acts are friendly too.
    -- build 1019 (#175 finding 985 P2): the strategy council's pacts reach the bus as defensive_pact / trade_pact (aic_eventbus
    -- onStratApplied), not as 'pact', and a paid peace as peace_pay - each drew a denunciation and +10 pressure
    local FRIENDLY = { warship_given = true, warship_sold = true, pact = true, accept_alliance = true, peace = true,
                       make_peace = true, accept_peace = true, comply_sanction = true, aid = true, gift = true,
                       defensive_pact = true, trade_pact = true, peace_pay = true, sale = true,
                       supply_trade = true, contract_paid = true, ledger = true, inkind = true }
    -- build 1021 (live 1020: a Pioneers station manager denounced Boron over the Pioneers' own warship gift): the war-supply world
    -- event reaches the bus as type/subtype 'combat' with its marker u=gift / u=sale in meta, so the marker counts too
    local metaU = type(evObj.meta) == "table" and evObj.meta.u or ""
    local evType = low(evObj.type or "")
    local evSrc = low(evObj.source or "")
    local friendly = FRIENDLY[low(evObj.subtype or "")] == true or FRIENDLY[low(metaU)] == true
        or (evType == "trade" and (evSrc == "supply" or evSrc == "ledger"))
    local sec = trim(evObj.where or (type(actor) == "table" and actor.sector) or "")
    local tgt = trim(ctx.target or evObj.target or evObj.who or (type(actor) == "table" and actor.fac) or "")
    -- build 982 / #218 fix: aim hostile harm & corps_lost events toward the perpetrator ev.who (even on 3rd-party victims), never at a victim or own realm.
    if not ctx.target and trim(evObj.who or "") ~= "" then
        if (type(actor) == "table" and low(tgt) == low(actor.fac or ""))
            or ((evSrc == "harm" or evSrc == "corps_lost") and not friendly and (type(actor) ~= "table" or low(evObj.who) ~= low(actor.fac or ""))) then
            tgt = trim(evObj.who)
        end
    end
    local p = copyShallow(type(ctx.params) == "table" and ctx.params or {})
    if p.where == nil and sec ~= "" then p.where = sec end
    if p.evsub == nil then p.evsub = low(evObj.subtype or "") end   -- 1208: an escort answers one call, from one ship
    if p.evship == nil and type(evObj.meta) == "table" then p.evship = trim(evObj.meta.ship or "") end
    if p.evtype == nil then p.evtype = evType end   -- 1207: a salvage captain goes where there was a fight
    if p.sector == nil and sec ~= "" then p.sector = sec end
    if p.fac == nil and trim(evObj.fac or tgt) ~= "" then p.fac = trim(evObj.fac ~= "" and evObj.fac or tgt) end
    if p.attacker == nil and not friendly and trim(evObj.who or "") ~= ""
        and (evSrc == "harm" or evSrc == "corps_lost" or evType == "war" or evType == "combat" or evType == "loss") then
        p.attacker = trim(evObj.who)
    end
    if p.body == nil and trim(evObj.what) ~= "" then p.body = trim(evObj.what) end
    if p.reason == nil and trim(evObj.what or evObj.type) ~= "" then p.reason = trim(evObj.what or evObj.type) end

    local pbv = copyShallow(type(ctx.paramsByVerb) == "table" and ctx.paramsByVerb or {})
    if not pbv.hold_position_reasoned then
        pbv.hold_position_reasoned = { reason = "holding pending clear opportunity" }
    end
    return { target = tgt, params = p, paramsByVerb = pbv, autonomous = true, friendly = friendly }   -- build 981: E4 acts on its own
end

-- #277: a fight the player's fleet hears of is decided on the contact turn (aic_sa.lua), by the officer it belongs to: his
-- captains are not asked a second time here. Civilian crews are no part of that chain.
local function fightIsHisTurn(act, ev)
    local ty = low(ev.type or "")
    if ty ~= "combat" and ty ~= "war" and ty ~= "loss" then return false end
    if type(rawget(A, "SaFromEvent")) ~= "function" or not (A.SA_CFG and A.SA_CFG.on) then return false end
    if act.isOfficer ~= true or act.isPlayerFaction ~= true then return false end
    -- 1208: a call for help the fleet's own turn did not take (nobody of ours in contact there) may be answered by a ship at rest
    if low(ev.subtype or "") == "own_attacked" and ev.fleetTook ~= true then return false end
    return not (A.CorpsOutsideNavy and A.CorpsOutsideNavy(act))
end

-- 1209 (seen live on 1208): a salvage captain with a commission was never asked about the wreck a fight left
local function salvageShip(act)
    local id = trim(act.shipId or "")
    if id == "" then return false end
    for _, o in ipairs(type(rawget(A, "_corpsOfficersAll")) == "table" and A._corpsOfficersAll or {}) do
        if type(o) == "table" and trim(o.id or "") == id then return trim(o.purpose or "") == "salvage" end
    end
    return false
end
local function navyTurn(act, ev) return fightIsHisTurn(act, ev) and not salvageShip(act) end

-- Pick the top stakeholders with the most at stake for one event; respects OFF, scope, cooldown, fog of war, and depth cap.
function A.EmergenceSelectDeciders(ev, actors, nowSec)
    if A.EMERGENCE.mode == 0 then return {}, "disabled" end
    local cfg = A.EmergenceConfig()
    if type(ev) ~= "table" then return {}, "invalid event" end
    local sc = math.floor(tonumber(A.EMERGENCE.scope) or 2)
    local depth = math.floor(tonumber(ev.chain_depth) or 0)
    if depth >= cfg.maxDepth then
        return {}, "max chain depth reached"
    end

    local tNow = tonumber(nowSec) or tonumber(ev.when) or gameNow()
    local list = type(actors) == "table" and actors or A.EmergenceActors()
    local evWho = low(ev.who or "")
    local scored = {}

    for _, act in ipairs(list) do
        local tier, posSet = checkTier(act)
        local id = actorIdOf(act)
        -- CLAUDE (Gemini offline) build 976: a realm's council does not react to its own realm's act
        if tier == "actor" and id ~= "" and scopePermitsActor(sc, act) and low(id) ~= evWho and not navyTurn(act, ev)
            and not (act.isCouncil == true and low(act.fac or "") == evWho) then
            if not A._emergence.inFlight[id] then
                local lastAt = (A.CadenceGet and A.CadenceGet("em:" .. id))
                    or ((not A._cadenceHydrated) and tonumber(A._emergence.cooldowns[id]) or nil)
                if not lastAt or tNow < lastAt or (tNow - lastAt) >= cfg.cooldown_s then
                    local baseStake, stakeWhy, perceived
                    if type(rawget(A, "BusStake")) == "function" then
                        baseStake, stakeWhy, perceived = A.BusStake(ev, act, tNow)
                    else
                        baseStake, stakeWhy, perceived = fallbackBusStake(ev, act)
                    end
                    if perceived and (tonumber(baseStake) or 0) > 0 then
                        local drives = A.EmergenceDrives(act, ev, tNow)
                        local boost = math.min(15, math.floor((drives.holdPressure or 0) * 0.15))
                        if drives.grudgeMatch then
                            boost = boost + math.min(15, math.floor((drives.grievance or 0) * 0.15))
                        end
                        local total = clamp((tonumber(baseStake) or 0) + boost, 0, 100)
                        local odds = act.aiShip == true and A.EmergenceOddsFresh(act, tNow) or nil   -- #278: the captain who has them on his scanners first
                        if odds and odds.tN > 0 then total = clamp(total + 10, 0, 100) end
                        if total >= cfg.minStake then
                            local hasVerb = true
                            if type(rawget(A, "VerbMenuFor")) == "function" then
                                local avail = A.VerbMenuFor(act, buildEventMenuCtx(act, ev))
                                -- CLAUDE (Gemini offline) build 982 (live 981: three station managers spent a model call each to
                                -- say "holding is the only listed order"): an actor is asked only when he has something to DO
                                hasVerb = false
                                for _, vv in ipairs(avail) do if not vv.passive then hasVerb = true break end end
                            end
                            if hasVerb then
                                scored[#scored + 1] = {
                                    actor = act,
                                    id = id,
                                    positions = posSet,
                                    drives = drives,
                                    stake = total,
                                    reason = stakeWhy,
                                }
                            end
                        end
                    end
                end
            end
        end
    end

    table.sort(scored, function(a, b)
        if a.stake ~= b.stake then return a.stake > b.stake end
        return a.id < b.id
    end)

    local out = {}
    for i = 1, math.min(#scored, cfg.maxPerEvent) do
        out[#out + 1] = scored[i]
    end
    return out
end

-- Map actor/event onto an existing aic_budget.lua A.LLM_CAT category.
function A.EmergenceCategory(actor, ev)
    local _, posSet = checkTier(actor)
    local et = low(type(ev) == "table" and ev.type or "")
    if posSet.governor then return "governors" end
    if posSet.manager then return "economy" end
    if posSet.spy then return "espionage" end
    if posSet.leader or posSet.envoy then return "diplomacy" end
    if (posSet.officer or posSet.captain) and (et == "combat" or et == "loss") then return "fire" end
    return "autonomy"
end

function A.EmergencePrompt(actor, ev, drives, menuText, ctx)
    local name = actorNameOf(actor)
    local role = trim(actor.role or "commander")
    local realm = facLabel(actor.fac)
    local where = trim(ev.where or actor.sector or "deep space")
    local evLine = trim(ev.what or (tostring(ev.type or "event") .. " near " .. where))
    local drBlock = A.EmergenceDrivesPrompt(drives, actor)

    local parts = {
        string.format("You are %s (%s of %s) currently in %s.", name, role, realm, where),
        "EVENT JUST LEARNED: " .. evLine,
    }
    if actor.aiShip == true then
        local shName = trim(actor.ship)
        if shName == "" then shName = trim(actor.shipName) end
        if shName == "" then shName = trim(actor.shipId) end
        if shName == "" then shName = "warship" end
        local clsTxt = trim(actor.shipClass or "") ~= "" and (trim(actor.shipClass) .. "-class ") or ""
        local stats = {}
        if tonumber(actor.hullPct) ~= nil then stats[#stats + 1] = string.format("hull %d%%", math.floor(tonumber(actor.hullPct))) end
        if tonumber(actor.shieldPct) ~= nil then stats[#stats + 1] = string.format("shield %d%%", math.floor(tonumber(actor.shieldPct))) end
        local tail = (#stats > 0) and (" | " .. table.concat(stats, ", ")) or ""
        parts[#parts + 1] = string.format("YOUR WARSHIP: %s%s (%s)%s.", clsTxt, shName, trim(actor.shipId or ""), tail)
        local oddsLine = A.EmergenceOddsLine(actor, type(ctx) == "table" and ctx.now or nil)
        if oddsLine ~= "" then parts[#parts + 1] = oddsLine end
    end
    if drBlock ~= "" then parts[#parts + 1] = drBlock end
    if trim(menuText) ~= "" then parts[#parts + 1] = trim(menuText) end
    -- CLAUDE (Gemini offline) build 980 (live 978/979: four council decisions in a row chose to denounce the Xenon - each refused,
    -- since no diplomacy reaches them): say so when the event involves them
    local evWho, evTgt = low(ev.who or ""), low(ev.target or "")
    if evWho == "xenon" or evWho == "khaak" or evTgt == "xenon" or evTgt == "khaak" then
        parts[#parts + 1] = "LIMIT: the Xenon and the Kha'ak cannot be reached by diplomacy - no petition, denunciation, envoy or treaty can be aimed at them. Aim such an act at a realm, or choose another action."
    end
    parts[#parts + 1] = "Choose ONE action id from ACTIONS above that advances your goals. Only choose hold_position_reasoned if acting is impossible, and give a real factual reason. Reply ONLY with JSON: {\"verb\":\"<id>\",\"target\":\"<target or ship>\",\"reason\":\"<short factual reason>\"}"
    return table.concat(parts, "\n\n")
end

-- Parse structured LLM choice strictly via LLM-READ-1 (DecodeJsonLoose + NormalizeChoice).
function A.EmergenceParseReply(raw, availVerbs)
    if type(availVerbs) ~= "table" or #availVerbs == 0 then return nil, "empty menu" end
    local obj = type(rawget(A, "DecodeJsonLoose")) == "function" and A.DecodeJsonLoose(raw) or nil
    if type(obj) ~= "table" then return nil, "unreadable json" end

    local validIds = {}
    local byId = {}
    for _, v in ipairs(availVerbs) do
        validIds[#validIds + 1] = v.id
        byId[v.id] = v
    end

    local rawChoice = trim(obj.verb or obj.choice or obj.action or obj.id or "")
    local pick
    if type(rawget(A, "NormalizeChoice")) == "function" then
        -- NormalizeChoice (aic_llmread.lua) expects a set keyed by choice id, never an array.
        pick = A.NormalizeChoice(rawChoice, byId)
    elseif byId[low(rawChoice)] then
        pick = low(rawChoice)
    end
    if not pick or not byId[pick] then return nil, "verb not offered" end

    local reason = trim(obj.reason or obj.why or "")
    if type(rawget(A, "CleanSayLine")) == "function" and reason ~= "" then
        reason = A.CleanSayLine(reason, 180)
    end
    if byId[pick].passive and #reason < 4 then
        return nil, "passive hold missing factual reason"
    end

    return {
        verb = pick,
        target = trim(obj.target or obj.who or ""),
        reason = reason,
        passive = (byId[pick].passive == true),
    }
end

-- Deterministic standing-order / doctrine fallback when a model call fails or returns junk. Never invents nothing.
function A.EmergenceFallback(actor, ev, availVerbs)
    if type(availVerbs) ~= "table" or #availVerbs == 0 then return nil, "no available verbs" end
    local byId = {}
    local firstActing, passiveVerb
    for _, v in ipairs(availVerbs) do
        byId[v.id] = v
        if v.passive then
            passiveVerb = passiveVerb or v
        elseif not firstActing then
            firstActing = v
        end
    end

    local roe = "engage"
    if type(rawget(A, "StandingIntent")) == "function" and type(actor) == "table" then
        local key = trim(actor.seed or actor.token or actor.shipId or "")
        if key ~= "" then
            local ok, res = pcall(A.StandingIntent, key)
            if ok and type(res) == "table" and trim(res.roe) ~= "" then roe = low(res.roe) end
        end
    end

    local _, posSet = checkTier(actor)
    local evType = low(type(ev) == "table" and ev.type or "")
    local pref
    if posSet.officer or posSet.captain then
        if not posSet.officer and (evType == "combat" or evType == "loss" or evType == "war") then
            pref = { "order_withdraw", "order_salvage_run", "order_trade_reroute", "order_defend" }
        elseif roe == "defensive" then
            pref = { "order_defend", "order_withdraw", "order_escort_run", "order_salvage_run", "order_trade_reroute" }
        else
            pref = { "order_engage", "order_defend", "order_withdraw", "order_escort_run", "order_salvage_run", "order_trade_reroute" }
        end
    elseif posSet.manager then
        pref = { "order_trade_reroute", "call_for_protection", "petition_or_denounce" }
    elseif posSet.governor then
        pref = { "gov_seat_captain", "petition_or_denounce", "appoint_confirm" }
    elseif posSet.spy then
        pref = { "spy_collect", "steal_blueprint", "spread_rumour" }
    elseif posSet.leader or posSet.envoy then
        pref = { "send_envoy", "diplo_move", "treaty_move", "petition_or_denounce" }
    else
        pref = {}
    end

    for _, pid in ipairs(pref) do
        if byId[pid] then
            return {
                verb = pid,
                target = trim((type(ev) == "table" and (ev.who or ev.target)) or ""),
                reason = "standing doctrine fallback",
                passive = false,
            }
        end
    end
    if firstActing then
        return {
            verb = firstActing.id,
            target = trim((type(ev) == "table" and (ev.who or ev.target)) or ""),
            reason = "standing doctrine fallback",
            passive = false,
        }
    end
    if passiveVerb then
        return {
            verb = passiveVerb.id,
            target = "",
            reason = "no active option within current authority",
            passive = true,
        }
    end
    return nil, "no fallback available"
end

-- #277: the engine answered for a pending act: it becomes a done act, or a refused one, once
function A.EmergenceSettle(turn, done, receipt)
    local E = A._emergence
    turn = trim(tostring(turn or ""))
    if turn == "" then return false end
    for i = #E.history, 1, -1 do
        local h = E.history[i]
        if h.pending and h.turn == turn then
            h.pending, h.receipt = false, trim(tostring(receipt or h.receipt or ""))
            E.stats.pending = math.max(0, (E.stats.pending or 1) - 1)
            if done then E.stats.acted = E.stats.acted + 1; E.holds[h.actorId] = 0
            else h.dropped = true; E.stats.refused = E.stats.refused + 1 end
            return true
        end
    end
    return false
end

function A.EmergenceDecide(actor, ev, ctx)
    if A.EMERGENCE.mode == 0 then return false, "disabled" end
    if type(actor) ~= "table" or type(ev) ~= "table" then return false, "invalid input" end
    ctx = type(ctx) == "table" and ctx or {}
    local cfg = A.EmergenceConfig()
    local id = actorIdOf(actor)
    if id == "" then return false, "missing actor id" end
    if not scopePermitsActor(cfg.scope, actor) then return false, "out of scope" end
    if checkTier(actor) ~= "actor" then return false, "flavor NPC" end
    if A._emergence.inFlight[id] then return false, "already in flight" end
    if inFlightCount() >= cfg.maxInFlight then return false, "max in flight" end
    if type(rawget(A, "VerbMenuFor")) ~= "function" or type(rawget(A, "VerbExecute")) ~= "function" then
        return false, "verb registry unavailable"
    end

    local menuCtx = buildEventMenuCtx(actor, ev, ctx)
    local defaultTarget = menuCtx.target

    local avail = A.VerbMenuFor(actor, menuCtx)
    if #avail == 0 then return false, "no usable verbs" end

    local tNow = tonumber(ctx.now) or gameNow()
    local drives = A.EmergenceDrives(actor, ev, tNow)
    local menuText = A.VerbPromptMenu and A.VerbPromptMenu(actor, menuCtx) or ""
    local prompt = A.EmergencePrompt(actor, ev, drives, menuText, ctx)
    local cat = A.EmergenceCategory(actor, ev)
    local isMgrJev = ctx.noJev ~= true and A.JevEmergenceMode and A.JevEmergenceEligible and A.JevEmergenceEligible(actor, avail)
    local isCapJev = not isMgrJev and ctx.noJev ~= true and A.JevEmergenceMode
        and A.JevEmergenceCaptainEligible and A.JevEmergenceCaptainEligible(actor, avail)
    local jevMode = (isMgrJev or isCapJev) and A.JevEmergenceMode() or 0
    local sendFn = ctx.sendDirect or rawget(A, "SendDirect")
    if type(sendFn) ~= "function" and jevMode ~= 2 then return false, "model bridge unavailable" end

    A._emergence.inFlight[id] = tNow
    local E = A._emergence
    local cbDone = false
    local jevLean   -- #278: Jev's pick when it was not sure: better than no decision, never before the model's

    local function finishParsed(parsed, usedFallback, viaTag)
        if cbDone then return end
        cbDone = true
        E.inFlight[id] = nil

        E.cooldowns[id] = tNow
        if A.CadenceSet then A.CadenceSet("em:" .. id, tNow) end
        E.stats.decided = E.stats.decided + 1

        if not parsed then
            E.stats.refused = E.stats.refused + 1
            if type(ctx.onDone) == "function" then ctx.onDone(false, "no decision") end
            return
        end

        local liveCtx = buildEventMenuCtx(actor, ev, ctx)
        local liveAvail = A.VerbMenuFor(actor, liveCtx)
        local stillLegal = false
        for _, v in ipairs(liveAvail) do
            if v.id == parsed.verb then stillLegal = true; break end
        end
        if not stillLegal then
            E.stats.refused = E.stats.refused + 1
            log("AIC EMERGENCE STALE " .. id .. " verb=" .. tostring(parsed.verb))
            if type(ctx.onDone) == "function" then ctx.onDone(false, "stale_verb_in_flight") end
            return
        end

        local execTarget = trim(parsed.target ~= "" and parsed.target or defaultTarget)
        -- CLAUDE (Gemini offline) build 983 (live 982: a manager denounced "station authorities" - no such realm): a diplomacy
        -- verb's target that names no known realm falls back to the realm the event concerns
        local vdef = type(rawget(A, "VerbGet")) == "function" and A.VerbGet(parsed.verb) or nil
        if type(vdef) == "table" and vdef.domain == "diplomacy" and type(rawget(A, "VerbRealmId")) == "function" then
            local rid = A.VerbRealmId(execTarget)
            local known = type(rawget(A, "_strat")) == "table" and A._strat[rid] ~= nil
            if not known and rid ~= "xenon" and rid ~= "khaak" and trim(menuCtx.target or "") ~= "" then
                execTarget = trim(menuCtx.target)
            end
        end
        local vp = copyShallow((menuCtx.paramsByVerb and menuCtx.paramsByVerb[parsed.verb]) or menuCtx.params or {})
        if parsed.reason ~= "" then vp.reason = parsed.reason end
        vp.why = trim(ev.id or ev.subtype or ev.type or "event")
        local execCtx = {
            cause_id = trim(ev.id or ""),
            where = trim(ev.where or actor.sector or ""),
            now = tNow,
            dispatch = ctx.dispatch,
            autonomous = true,   -- build 981
            friendly = menuCtx.friendly,   -- build 985
        }

        local exOk, receiptOrErr, meta = A.VerbExecute(parsed.verb, actor, execTarget, vp, execCtx)
        if not exOk then
            E.stats.refused = E.stats.refused + 1
            if type(ctx.onDone) == "function" then ctx.onDone(false, receiptOrErr) end
            return
        end

        local isPending = (type(meta) == "table" and meta.pending == true)
        if parsed.passive then
            E.holds[id] = (E.holds[id] or 0) + 1
            E.stats.held = E.stats.held + 1
        elseif isPending then
            E.stats.pending = (E.stats.pending or 0) + 1
        else
            E.holds[id] = 0
            E.stats.acted = E.stats.acted + 1
        end

        E.seq = E.seq + 1
        E.history[#E.history + 1] = {
            seq = E.seq,
            actor = actorNameOf(actor),
            actorId = id,
            eventId = trim(ev.id or ""),
            verb = parsed.verb,
            target = execTarget,
            passive = (parsed.passive == true),
            pending = isPending,
            turn = isPending and trim(tostring(meta.turn or "")) or nil,
            fallback = usedFallback,
            via = viaTag,
            receipt = trim(receiptOrErr),
            when = tNow,
        }
        while #E.history > (tonumber(A.EMERGENCE.historyCap) or 120) do
            table.remove(E.history, 1)
        end

        if type(ctx.onDone) == "function" then
            ctx.onDone(true, receiptOrErr, { verb = parsed.verb, fallback = usedFallback, via = viaTag, meta = meta })
        end
    end

    local function runDoctrineOnce(parseErr)
        if jevLean and not cbDone then
            local p = jevLean
            jevLean = nil
            log("AIC EMERGENCE LEAN " .. id .. " verb=" .. tostring(p.verb) .. " prob=" .. string.format("%.2f", tonumber(p.prob) or 0) .. " why=" .. tostring(parseErr))
            finishParsed({ verb = p.verb, target = defaultTarget, reason = trim(p.reason or ""), passive = (p.verb == "hold_position_reasoned") }, true, "jev-lean")
            return true
        end
        local fb = A.EmergenceFallback(actor, ev, avail)
        if fb then
            E.stats.fallback = E.stats.fallback + 1
            log("AIC EMERGENCE FALLBACK " .. id .. " verb=" .. tostring(fb.verb) .. " why=" .. tostring(parseErr))
            finishParsed(fb, true, "doctrine")
            return true
        end
        if cbDone then return false, "already done" end
        cbDone = true
        E.inFlight[id] = nil
        E.cooldowns[id] = tNow
        if A.CadenceSet then A.CadenceSet("em:" .. id, tNow) end
        E.stats.decided = E.stats.decided + 1
        E.stats.refused = E.stats.refused + 1
        if type(ctx.onDone) == "function" then ctx.onDone(false, parseErr or "no decision") end
        return false, parseErr or "no decision"
    end

    local function runJevChoice(modeTag, onJevMiss)
        local decFn = isCapJev and A.JevEmergenceCaptainDecide or A.JevEmergenceDecide
        return decFn(actor, ev, drives, cat, modeTag, function(jOk, jPick, jErr)
            if cbDone then return end
            local cfgLive = A.EmergenceConfig()
            if cfgLive.mode == 0 or not scopePermitsActor(cfgLive.scope, actor) then
                cbDone = true
                E.inFlight[id] = nil
                E.stats.cancelled = (E.stats.cancelled or 0) + 1
                local dropReason = (cfgLive.mode == 0) and "disabled_in_flight" or "out_of_scope_in_flight"
                log("AIC EMERGENCE DROPPED " .. id .. " reason=" .. dropReason)
                if type(ctx.onDone) == "function" then ctx.onDone(false, dropReason) end
                return
            end
            if type(jErr) == "string" and jErr:find("^held:") then
                cbDone = true
                E.inFlight[id] = nil
                E.stats.budgetHeld = E.stats.budgetHeld + 1
                log("AIC EMERGENCE HELD " .. id .. " reason=" .. tostring(jErr))
                if type(ctx.onDone) == "function" then ctx.onDone(false, "budget_held", jErr) end
                return
            end
            if jOk and type(jPick) == "table" then
                local parsed = { verb = jPick.verb, target = defaultTarget, reason = trim(jPick.reason or ""), passive = (jPick.verb == "hold_position_reasoned") }
                return finishParsed(parsed, false, modeTag == "recovery" and "jev-recovery" or "jev")
            end
            if type(jPick) == "table" and jPick.unsure == true then jevLean = jPick end
            return onJevMiss(jErr)
        end)
    end

    local function runBaseModel(allowJevRecovery)
        if type(sendFn) ~= "function" then return runDoctrineOnce("model bridge unavailable") end
        local baseSeen = false
        local function onReply(ok, reply, usage, err)
            if baseSeen or cbDone then return end
            baseSeen = true

            -- #175 E4 P1: re-check live mode & scope on reply delivery so an OFF or scope change mid-flight never executes or falls back.
            local cfgNow = A.EmergenceConfig()
            if cfgNow.mode == 0 or not scopePermitsActor(cfgNow.scope, actor) then
                cbDone = true
                E.inFlight[id] = nil
                E.stats.cancelled = (E.stats.cancelled or 0) + 1
                local dropReason = (cfgNow.mode == 0) and "disabled_in_flight" or "out_of_scope_in_flight"
                log("AIC EMERGENCE DROPPED " .. id .. " reason=" .. dropReason)
                if type(ctx.onDone) == "function" then ctx.onDone(false, dropReason) end
                return
            end

            -- #906 budget held -> do not fake a decision or run fallback. (#278: Jev's own unsure pick is a decision, already paid for.)
            if (type(rawget(A, "LlmHeld")) == "function" and A.LlmHeld(err)) or (type(err) == "string" and err:find("^held:")) then
                if jevLean then return runDoctrineOnce("held:" .. tostring(err):gsub("^held:%s*", "")) end
                cbDone = true
                E.inFlight[id] = nil
                E.stats.budgetHeld = E.stats.budgetHeld + 1
                log("AIC EMERGENCE HELD " .. id .. " reason=" .. tostring(err))
                if type(ctx.onDone) == "function" then ctx.onDone(false, "budget_held", err) end
                return
            end

            local parsed, parseErr
            if ok and trim(reply) ~= "" then
                parsed, parseErr = A.EmergenceParseReply(reply, avail)
            else
                parseErr = trim(err ~= "" and err or "empty reply")
            end

            if parsed then
                return finishParsed(parsed, false, "llm")
            end
            if allowJevRecovery and A.JevEmergenceMode and A.JevEmergenceMode() >= 1 then
                local jLaunched = runJevChoice("recovery", function(jWhy) return runDoctrineOnce(jWhy or parseErr) end)
                if jLaunched then return end
            end
            return runDoctrineOnce(parseErr)
        end

        local callOk, callErr = pcall(sendFn, { { role = "system", content = prompt } }, {
            bg = true,
            max_tokens = 320,
            response_format = { type = "json_object" },
            cat = cat,
            guest = (cat == "fire" and actor.isPlayerFaction ~= true and low(actor.fac) ~= "player") or nil,   -- 1220: aic_budget
        }, onReply)

        if not callOk then
            if allowJevRecovery and A.JevEmergenceMode and A.JevEmergenceMode() >= 1 then
                local jLaunched = runJevChoice("recovery", function(jWhy) return runDoctrineOnce(jWhy or tostring(callErr)) end)
                if jLaunched then return true end
            end
            E.inFlight[id] = nil
            return false, tostring(callErr)
        end
        return true
    end

    if jevMode == 2 then
        local jLaunched = runJevChoice("primary", function(jErr)
            local okB, errB = runBaseModel(false)
            if not okB and not cbDone then
                cbDone = true
                if type(ctx.onDone) == "function" then ctx.onDone(false, errB or jErr) end
            end
        end)
        if jLaunched then return true end
    end
    return runBaseModel(jevMode == 1)
end

function A.EmergenceOnEvent(ev, ctx)
    if A.EMERGENCE.mode ~= 0 and type(rawget(A, "SaFromEvent")) == "function" then
        local okS, took, whyS = pcall(A.SaFromEvent, ev)
        if okS and took and type(ev) == "table" then ev.fleetTook = true end
        if okS and not took and whyS then log("AIC EMERGENCE FLEET HOLD " .. tostring(ev.id) .. " - " .. tostring(whyS)) end
    end
    if A.EMERGENCE.mode == 0 then return 0, "disabled" end
    if type(ev) ~= "table" then return 0, "invalid event" end
    ctx = type(ctx) == "table" and ctx or {}
    A._emergence.stats.eventsSeen = A._emergence.stats.eventsSeen + 1

    local picked, pickWhy = A.EmergenceSelectDeciders(ev, ctx.actors, ctx.now)
    if #picked == 0 then return 0, pickWhy end
    -- #278: a realm's captain already in the pool waits for the fresh look this event asks for (EmergenceAskCensus, next), so that
    -- he decides with the odds in front of him; the census offers him the event
    if ctx.actors == nil and (A.EmergenceCensusDue(ev) or A.EmergenceCensusOut(ev)) then
        local keep = {}
        for _, it in ipairs(picked) do
            local act = it.actor
            if not (type(act) == "table" and act.aiShip == true and trim(act.sector or "") == trim(ev.where or "")
                and not A.EmergenceOddsFresh(act, ctx.now)) then keep[#keep + 1] = it end
        end
        picked = keep
        if #picked == 0 then return 0, "waiting for a fresh look" end
    end

    local launched = 0
    if A._frameWorkPaced and A.FrameWorkEnqueue and not ctx.sync and #picked > 1 then
        for idx, item in ipairs(picked) do
            local actorCtx = copyShallow(ctx)
            if type(ctx.perActorParams) == "table" and ctx.perActorParams[item.id] then
                actorCtx.paramsByVerb = copyShallow(ctx.perActorParams[item.id])
            end
            if idx == 1 then
                local ok = A.EmergenceDecide(item.actor, ev, actorCtx)
                if ok then launched = launched + 1 end
            else
                local act = item.actor
                A.FrameWorkEnqueue("emergence:decide", function()
                    if A.EMERGENCE.mode == 0 then return end
                    pcall(A.EmergenceDecide, act, ev, actorCtx)
                end)
            end
        end
        return launched
    end
    for _, item in ipairs(picked) do
        local actorCtx = copyShallow(ctx)
        if type(ctx.perActorParams) == "table" and ctx.perActorParams[item.id] then
            actorCtx.paramsByVerb = copyShallow(ctx.perActorParams[item.id])
        end
        local ok = A.EmergenceDecide(item.actor, ev, actorCtx)
        if ok then launched = launched + 1 end
    end
    return launched
end

-- CLAUDE (Gemini offline) build 979 (#175 E4): AI station managers as actors. A public event in a sector asks MD for that
-- sector's AI station managers (at most once per sector per 10 min); the answer adds them to the pool and offers them that event.
A.ACTOR_CENSUS = A.ACTOR_CENSUS or { everyS = 600, fightS = 90, cap = 60 }   -- #278: as long as the odds are true (EMERGENCE_ODDS_S): no gap in which a captain decides blind
A._aiActors = A._aiActors or {}
A._censusAsked = A._censusAsked or {}
A._censusEv = A._censusEv or {}
function A.EmergenceCensusDue(ev)
    if type(ev) ~= "table" or A.EMERGENCE.mode == 0 then return false end
    local sec = trim(ev.where or "")
    if sec == "" or sec == "-" or low(ev.vis or "public") ~= "public" then return false end
    local t = gameNow()
    local last = tonumber(A._censusAsked[sec])
    local ty = low(ev.type or "")
    local every = (ty == "combat" or ty == "loss" or ty == "war") and (tonumber(A.ACTOR_CENSUS.fightS) or 90) or A.ACTOR_CENSUS.everyS
    if every == A.ACTOR_CENSUS.everyS then   -- a captain already known here may be asked about any event: he looks first
        for _, a in pairs(A._aiActors) do
            if type(a) == "table" and a.aiShip == true and a.sector == sec then every = tonumber(A.ACTOR_CENSUS.fightS) or 90; break end
        end
    end
    if last and t - last < every and t >= last then return false end
    return AddUITriggeredEvent ~= nil, sec, t
end
-- asked and not answered yet (ten seconds at most: an answer that never comes holds nobody)
function A.EmergenceCensusOut(ev)
    local sec = type(ev) == "table" and trim(ev.where or "") or ""
    local at = tonumber(A._censusAsked[sec])
    local age = at and (gameNow() - at) or -1
    return sec ~= "" and A._censusEv[sec] ~= nil and age >= 0 and age <= 10
end
function A.EmergenceAskCensus(ev)
    local due, sec, t = A.EmergenceCensusDue(ev)
    if not due then return false end
    A._censusAsked[sec] = t
    A._censusEv[sec] = ev
    -- GEMINI REA70-ENVELOPE-1 (#208): pure 2-arg UI->MD census request.
    local ok = pcall(AddUITriggeredEvent, "aic_actor_census", tostring(sec))
    return ok
end
function A.EmergenceOnCensus(param)
    local p = {}
    for part in tostring(param or ""):gmatch("[^|]+") do
        local k, v = part:match("^([^=]+)=(.*)$")
        if k then p[k] = v end
    end
    local sec = trim(p.sec or "")
    local t = gameNow()
    local fresh = {}
    -- review #175 P2 (build 982): a completed rescan replaces that sector's managers - one no longer found leaves the pool
    if sec ~= "" and p.found == "1" then
        for id, a in pairs(A._aiActors) do
            if type(a) == "table" and a.sector == sec then A._aiActors[id] = nil end
        end
    end
    for row in tostring(p.rows or ""):gmatch("[^;]+") do
        local fac, name, stid, stname = row:match("^([^~]*)~([^~]*)~([^~]*)~(.*)$")
        if fac and stid and trim(stid) ~= "" then
            local id = "mgr:" .. trim(stid)
            local a = { id = id, token = id, seed = id, name = trim(name), role = "manager", isManager = true, fac = low(trim(fac)),
                        sector = sec, stationId = trim(stid), station = trim(stname), isPlayerFaction = false, hasCommand = false, seen_t = t }
            A._aiActors[id] = a
            fresh[#fresh + 1] = copyShallow(a)
        end
    end
    -- build 989 / 1170: the captains of an AI realm's warships there (7-field with class/hull/shield, 4-field legacy fallback)
    for row in tostring(p.caps or ""):gmatch("[^;]+") do
        local fac, name, shid, shname, shcls, shhull, shshld = row:match("^([^~]*)~([^~]*)~([^~]*)~([^~]*)~([^~]*)~([^~]*)~([^~;]*)$")
        if not fac then
            fac, name, shid, shname = row:match("^([^~]*)~([^~]*)~([^~]*)~(.*)$")
        end
        if fac and shid and trim(shid) ~= "" then
            local id = "cap:" .. trim(shid)
            local a = { id = id, token = id, seed = id, name = trim(name), role = "captain", fac = low(trim(fac)), sector = sec,
                        shipId = trim(shid), ship = trim(shname),
                        shipClass = (shcls and trim(shcls) ~= "") and trim(shcls) or nil,
                        hullPct = tonumber(shhull), shieldPct = tonumber(shshld),
                        aiShip = true, isPlayerFaction = false, hasCommand = true, seen_t = t }
            A._aiActors[id] = a
            fresh[#fresh + 1] = copyShallow(a)
        end
    end
    -- #278: the odds of each captain just read
    for row in tostring(p.odds or ""):gmatch("[^;]+") do
        local shid, o = A.EmergenceOddsParse(row)
        if shid then
            o.t = t
            local a = A._aiActors["cap:" .. shid]
            if type(a) == "table" then a.odds = o; a.traitToken = o.seed and ("npc" .. o.seed:gsub("%-", "m")) or nil end   -- the token he has when you hail him (ResolveNpcToken)
            for _, fa in ipairs(fresh) do if fa.id == "cap:" .. shid then fa.odds = copyShallow(o); fa.traitToken = a and a.traitToken or nil end end
        end
    end
    -- keep the pool bounded: drop the oldest beyond the cap
    local all = {}
    for id, a in pairs(A._aiActors) do all[#all + 1] = { id = id, t = tonumber(a.seen_t) or 0 } end
    if #all > A.ACTOR_CENSUS.cap then
        table.sort(all, function(x, y) return x.t < y.t end)
        for i = 1, #all - A.ACTOR_CENSUS.cap do A._aiActors[all[i].id] = nil end
    end
    log("AIC EMERGENCE census " .. sec .. ": " .. #fresh .. " actor(s) (station managers and AI captains)")
    local ev = A._censusEv[sec]
    A._censusEv[sec] = nil
    if ev and #fresh > 0 and A.EMERGENCE.mode ~= 0 then pcall(A.EmergenceOnEvent, ev, { actors = fresh }) end
    return #fresh
end

function A.EmergenceBindBus()
    if A._emergence.boundBus then return true end
    local subFn = rawget(A, "BusSubscribe")
    if type(subFn) ~= "function" then return false end
    local ok = subFn("emergence_e4", {}, function(ev)
        if A.EMERGENCE.mode == 0 then return end
        if A._frameWorkPaced and A.FrameWorkEnqueue then
            A.FrameWorkEnqueue("emergence:bus", function()
                if A.EMERGENCE.mode == 0 then return end
                pcall(A.EmergenceOnEvent, ev)
            end)
            A.FrameWorkEnqueue("emergence:census", function()
                if A.EMERGENCE.mode == 0 then return end
                pcall(A.EmergenceAskCensus, ev)
            end)
            return
        end
        pcall(A.EmergenceOnEvent, ev)
        pcall(A.EmergenceAskCensus, ev)   -- build 979: the AI station managers of the event's sector
    end)
    if ok then A._emergence.boundBus = true end
    return ok == true
end

function A.EmergenceHistory(limit)
    local h = A._emergence.history or {}
    local n = tonumber(limit) or #h
    if n < 0 then n = 0 elseif n > #h then n = #h end
    local out = {}
    for i = #h - n + 1, #h do out[#out + 1] = copyShallow(h[i]) end
    return out
end

function A.EmergenceStats()
    return copyShallow(A._emergence.stats)
end

function A.EmergenceReset()
    local bound = A._emergence.boundBus
    A._emergence = newRuntime()
    A._emergence.boundBus = bound
    return true
end

A.EmergenceBindBus()

if RegisterEvent then
    RegisterEvent("AIChat.poll", function()
        if not A._emergence.boundBus then A.EmergenceBindBus() end
    end)
    RegisterEvent("AIChat.actor_census", function(_, p) pcall(A.EmergenceOnCensus, p) end)   -- build 979
    -- build 989: an AI captain's order is an act only once MD says the ship took it
    RegisterEvent("AIChat.ai_order_receipt", function(_, p)
        local r = {}
        for part in tostring(p or ""):gmatch("[^|]+") do
            local k, v = part:match("^([^=]+)=(.*)$")
            if k then r[k] = v end
        end
        if (r.key or "") == "" then return end
        local function applyReceipt()
            if r.ok == "1" then
                -- CLAUDE #214 slice B (1143): an intercept's receipt names the hostile ship it really went for
                local nm = tostring(r.name or r.ship or "")
                local rec = (r.act == "intercept") and ("attacks " .. tostring(r.foe or "hostiles") .. " in " .. tostring(r.sector or "") .. " - " .. nm)
                    or ((r.act == "withdraw") and ("withdraws from " .. tostring(r.sector or "") .. " to " .. tostring(r.to or "") .. " - " .. nm))   -- 1144
                    or ("holds " .. tostring(r.sector or "") .. " - " .. nm)
                if A.VerbConfirmPending then pcall(A.VerbConfirmPending, r.key, rec) end
            else
                if A.VerbDropPending then pcall(A.VerbDropPending, r.key, tostring(r.why or "refused")) end
                -- CLAUDE #214 (1150; live 1148: USB-295 was asked, and spent a model call, three times in 15 min for "the ship cannot
                -- take the order"): a captain whose ship cannot take orders, or has left the sector, leaves the pool until the next
                -- census finds him able again
                local why = tostring(r.why or "")
                if (why == "the ship cannot take the order" or why == "ship no longer in the sector"
                    or why == "the ship already has war orders from its realm") and (r.ship or "") ~= ""
                    and type(A._aiActors) == "table" then
                    A._aiActors["cap:" .. tostring(r.ship)] = nil
                end
            end
        end
        if A.FrameWorkEnqueue then A.FrameWorkEnqueue("emergence:receipt", applyReceipt) else applyReceipt() end
    end)
    RegisterEvent("AIChat.mod_reset", function()
        pcall(A.EmergenceReset)
    end)
end

log("aic_emergence.lua loaded")
