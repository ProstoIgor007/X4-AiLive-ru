-- aic_spycraft.lua - #882 SPEC-882 slice A: WHO the spies are and what they are made of (Notion #882, page "Espionage agents").
--
-- Ken 2026-10-26: "There needs to be stats on targets of espionage and agents that determine how likely they are to get caught or
-- be converted/catch someone. Such as keen, curious, inquisitive, sneaky, manipulative etc ... Like a rock paper scissors kind of
-- thing, we already have dice rolls so lets use it." And: "If the agents are abstract, they must have names and character sheets,
-- so there is a paper trail to hold them accountable, and be named verbatim in discourse."
--
--   TRAITS     five hidden espionage traits (0-10) beside the D&D ones (greed, duty, nerve, suspicion): guile (sneaky - keeps
--              cover), manipulation (turns people), keenness (keen - notices what is off), curiosity (inquisitive - draws people
--              out), discretion (keeps secrets). Minted ONCE per person from his identity (AI_Influence.HashMix - not the old
--              staircase hash), tinted by culture, nudged by the engine's own skills where X4 has them.
--   CONTESTS   the D&D check's shape (aic_uix.lua DndChance / DND_TIERS): 50 + 6*attack - 5*defence - base, clamped 5..95, ONE
--              seeded roll (a reload replays it), five tiers. Rock-paper-scissors: manipulation beats a weak duty, keenness beats
--              a careless guile, discretion beats curiosity.
--   NAMES      an abstract agent (no NPC spawned - conservation) gets a culture-correct name from the game's own name pools (text
--              pages 20301-20306 - the same pools the engine names its people from).
--   SHEETS     name, owner, cover, traits in words, handler, record: the paper trail an accusation is made from.
-- Pure functions; the live wiring is in aic_aiespionage.lua / aic_knowledge.lua / aic_ci.lua / aic_uix.lua.

local A = rawget(_G, "AI_Influence") or {}
AI_Influence = A

local function log(m) if DebugError then DebugError("[AICHAT][SPYCRAFT] " .. tostring(m)) end end
local function mix(key)
    if A.HashMix then return A.HashMix(key) end
    local h = 5381
    key = tostring(key)
    for i = 1, #key do h = (h * 33 + key:byte(i)) % 4294967296 end
    return h
end
local function roll100(key) return (A.Roll100 and A.Roll100(key)) or ((mix(key) % 100) + 1) end
local function clamp(v) return math.max(0, math.min(10, math.floor((tonumber(v) or 5) + 0.5))) end

-- ==================================================================== TRAITS
A.SPY_TRAITS = { "guile", "manipulation", "keenness", "curiosity", "discretion" }
-- culture: what each people tends toward (small nudges - the person matters more than the passport)
local CULTURE = {
    argon = { discretion = 1, curiosity = 1 }, antigone = { curiosity = 2 }, hatikvah = { guile = 1, curiosity = 1 },
    paranid = { keenness = 2, curiosity = -1 }, holyorder = { discretion = 2, keenness = 1 }, alliance = { keenness = 1, guile = 1 },
    trinity = { keenness = 1, discretion = 1 },
    teladi = { guile = 2, discretion = 1 }, ministry = { guile = 2, keenness = 1 }, scaleplate = { guile = 2, manipulation = 1 },
    split = { manipulation = 2, guile = -1 }, freesplit = { manipulation = 2 }, fallensplit = { manipulation = 2, discretion = -1 },
    zyarth = { manipulation = 1, keenness = 1 },
    terran = { keenness = 2, discretion = 1 }, pioneers = { curiosity = 2 }, yaki = { guile = 2, keenness = 1 },
    boron = { curiosity = 2, manipulation = -1 },
    buccaneers = { guile = 2, manipulation = 1 }, court = { manipulation = 2, guile = 1 }, loanshark = { manipulation = 1, guile = 1 },
}
-- pure: one person's espionage traits -> { guile, manipulation, keenness, curiosity, discretion }. Minted once: when a card is
-- given it keeps them (card.spy); skills = the census skills table (combined, management, morale ...), 0-15 each in X4.
function A.SpyTraits(card, token, faction, skills)
    if type(card) == "table" and type(card.spy) == "table" then return card.spy end
    local t, tint = {}, CULTURE[tostring(faction or "")] or {}
    for _, k in ipairs(A.SPY_TRAITS) do
        t[k] = (mix("spytrait|" .. tostring(token) .. "|" .. k) % 7) + 2 + (tint[k] or 0)   -- 2..8 before the nudges
    end
    if type(skills) == "table" then   -- the engine's facts where it has them
        t.keenness = t.keenness + math.floor((tonumber(skills.management) or 0) / 6)
        t.discretion = t.discretion + math.floor((tonumber(skills.morale) or 0) / 6)
    end
    for _, k in ipairs(A.SPY_TRAITS) do t[k] = clamp(t[k]) end
    if type(card) == "table" then card.spy = t end
    return t
end
-- pure: the traits a contest reads for a person - his espionage traits with his D&D ones (duty, greed, nerve, suspicion)
function A.SpyProfile(spy, dnd)
    local p = {}
    for k, v in pairs(type(dnd) == "table" and dnd or {}) do p[k] = v end
    for k, v in pairs(type(spy) == "table" and spy or {}) do p[k] = v end
    return p
end
-- pure: the traits said as words (a character sheet shows only the telling ones)
local WORDS = {
    guile = { hi = "sneaky", lo = "careless" }, manipulation = { hi = "manipulative", lo = "straightforward" },
    keenness = { hi = "keen-eyed", lo = "unobservant" }, curiosity = { hi = "inquisitive", lo = "incurious" },
    discretion = { hi = "tight-lipped", lo = "loose-lipped" },
}
function A.SpyTraitWords(t)
    local out = {}
    for _, k in ipairs(A.SPY_TRAITS) do
        local v = tonumber(type(t) == "table" and t[k]) or 5
        if v >= 7 then out[#out + 1] = WORDS[k].hi elseif v <= 3 then out[#out + 1] = WORDS[k].lo end
    end
    return out
end

-- ==================================================================== CONTESTS (rock-paper-scissors on the existing dice)
--   a / d   the attacker's and the defender's trait; d2 a second defending trait averaged in; help: a defender trait that HELPS
--   the attacker (greed takes a bribe); base: how hard the act is with average people on both sides (5/5 -> 55 - base)
A.SPY_CONTESTS = {
    -- an average officer: 50%. LOYALTY is the hard counter (#882 review: averaged with discretion, a master manipulator turned a
    -- loyal officer 40% of the time - the old roll gave 6%): master vs loyal 14%, vs weak and greedy 95%, before trust and value
    turn  = { a = "manipulation", d = "duty", dw = 8, d2 = "discretion", d2w = 3, help = "greed", hw = 4, base = 5 },
    draw  = { a = "curiosity", d = "discretion", base = 15 },                                   -- draw a secret out, no turn
    cover = { a = "guile", d = "keenness", base = -15 },                                        -- keep cover this tick: 70%
    catch = { a = "keenness", d = "guile", base = 25 },                                         -- a case officer's tick: 30%
    smell = { a = "keenness", d = "guile", base = 30 },                                         -- smell a canary: 25%
}
local TIERS = { { 35, "EXCEPTIONAL" }, { 0, "SUCCESS" }, { -10, "PARTIAL" }, { -35, "FAIL" }, { -999, "CATASTROPHIC" } }
-- pure: the chance (5..95) for this attacker against this defender
function A.SpyChance(kind, att, def, mod)
    local c = A.SPY_CONTESTS[kind]
    if not c then return 50 end
    att, def = type(att) == "table" and att or {}, type(def) == "table" and def or {}
    local a = tonumber(att[c.a]) or 5
    local d = tonumber(def[c.d]) or 5
    -- 50 + 6a - 5d - base (DndChance's shape), with per-contest weights where one trait must count for more
    local x = 50 + (c.aw or 6) * (a - 5) - (c.dw or 5) * (d - 5) + 5 - c.base + (tonumber(mod) or 0)
    if c.d2 then x = x - (c.d2w or 0) * ((tonumber(def[c.d2]) or 5) - 5) end
    if c.help then x = x + (c.hw or 3) * ((tonumber(def[c.help]) or 5) - 5) end   -- greed is the hook
    return math.max(5, math.min(95, math.floor(x + 0.5)))
end
-- pure: one contest, one seeded roll -> { kind, chance, roll, margin, tier, ok }
function A.SpyContest(kind, att, def, seedkey, mod)
    local chance = A.SpyChance(kind, att, def, mod)
    local roll = roll100("spy|" .. tostring(kind) .. "|" .. tostring(seedkey))
    local margin = chance - roll
    local tier = "CATASTROPHIC"
    for _, t in ipairs(TIERS) do if margin >= t[1] then tier = t[2] break end end
    return { kind = kind, chance = chance, roll = roll, margin = margin, tier = tier, ok = margin >= 0 }
end

-- ==================================================================== NAMES (the game's own pools, no NPC spawned)
-- faction -> the race whose names its people carry (libraries/factions.xml primaryrace; DLC factions by their people)
A.SPY_RACE = {
    argon = "argon", antigone = "argon", hatikvah = "argon", yaki = "argon", player = "argon",
    paranid = "paranid", holyorder = "paranid", holyorderfanatic = "paranid", alliance = "paranid", buccaneers = "paranid", trinity = "paranid",
    teladi = "teladi", ministry = "teladi", scaleplate = "teladi", court = "teladi",
    split = "split", freesplit = "split", fallensplit = "split", zyarth = "split", loanshark = "split",
    terran = "terran", pioneers = "terran",
    boron = "boron",
}
local PAGE = { argon = 20301, split = 20302, teladi = 20303, terran = 20304, boron = 20305, paranid = 20306 }
local function rt(page, id)
    if not ReadText then return nil end
    local ok, s = pcall(ReadText, page, id)
    if ok and type(s) == "string" and s ~= "" and not s:find("^ReadText") then return s end
    return nil
end
local function groupCount(page, gid)   -- "100(Male first names)" -> 100
    local s = rt(page, gid)
    return tonumber(s and s:match("^(%d+)")) or 0
end
local function pickFrom(page, idxId, key)
    local g = tonumber((rt(page, idxId) or ""):match("^(%d+)"))
    if not g then return nil end
    local n = groupCount(page, g)
    if n <= 0 then return nil end
    return rt(page, g * 100 + (mix(key) % n))
end
-- live (reads the game's text): a culture-correct name for an agent of this faction, the same every time for this key
function A.SpyName(faction, key, allowPlaceholder)
    local race = A.SPY_RACE[tostring(faction or "")] or "argon"
    local page = PAGE[race] or PAGE.argon
    local fmt = (rt(page, 1) or "$P $F"):gsub("%(.*%)$", "")
    local female = (rt(page, 3) ~= nil) and (mix("spyname|sex|" .. tostring(key)) % 2 == 1)
    local nP = 0
    local name = fmt:gsub("%$(%u)", function(tok)
        if tok == "P" then
            nP = nP + 1
            return pickFrom(page, female and 3 or 2, "spyname|P" .. nP .. "|" .. tostring(key)) or pickFrom(page, 2, "spyname|P" .. nP .. "|" .. tostring(key)) or ""
        elseif tok == "M" then return pickFrom(page, 4, "spyname|M|" .. tostring(key)) or ""
        elseif tok == "F" then return pickFrom(page, 5, "spyname|F|" .. tostring(key)) or ""
        elseif tok == "N" then return pickFrom(page, 6, "spyname|N|" .. tostring(key)) or ""
        end
        return ""
    end)
    name = name:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if name == "" then
        if allowPlaceholder==false then return nil end
        name = "Agent " .. string.format("%04d", mix("spyname|fallback|" .. tostring(key)) % 10000)
    end
    return name, female
end

-- ==================================================================== CHARACTER SHEETS (the paper trail)
-- live-pure: make sure an agent record has its identity -> the agent (name, sex, traits, cover); idempotent
function A.SpyIdentity(agent)
    if type(agent) ~= "table" or not agent.id then return agent end
    if not agent.name or agent.name == "" then
        agent.name, agent.female = A.SpyName(agent.owner, agent.id)
        log("agent " .. tostring(agent.id) .. " is " .. tostring(agent.name))
    end
    if type(agent.tr) ~= "table" then agent.tr = A.SpyTraits(nil, agent.id, agent.owner, nil) end
    if not agent.cover then
        local covers = { "a freight broker", "a dock supervisor", "a trade attache", "a station engineer", "a courier pilot", "a ship chandler" }
        agent.cover = covers[(mix("spycover|" .. tostring(agent.id)) % #covers) + 1]
    end
    return agent
end
-- pure: the sheet, as lines (what a counter-intelligence file says about this person). knowsEmployer: has it been established?
function A.SpySheet(agent, knowsEmployer, nameOf)
    if type(agent) ~= "table" then return {} end
    local words = A.SpyTraitWords(agent.tr)
    local who = tostring(agent.name or "unnamed")
    local fac = (nameOf and nameOf(agent.owner)) or tostring(agent.owner)
    local lines = {
        who .. (agent.female and " (she)" or " (he)") .. ", known as " .. tostring(agent.cover or "unknown cover"),
        "Works for: " .. (knowsEmployer and fac or "not yet established"),
    }
    if #words > 0 then lines[#lines + 1] = "Character: " .. table.concat(words, ", ") end
    if agent.turnedAll and #agent.turnedAll > 0 then lines[#lines + 1] = "Turned: " .. #agent.turnedAll .. " of your officers" end
    if agent.placed then lines[#lines + 1] = "First active: hour " .. tostring(agent.placed) end
    return lines
end

-- ==================================================================== WHO WATCHES (the host's side of the cover contest)
-- pure: the keenest eye an agent's host turns on him this tick -> a traits table. An AI host: its people's tint and its alertness
-- (counter-intelligence heat). The player's house: the corps' general alertness (heat); a case officer who PURSUES the agent is a
-- separate contest (A.SpyCatch) - not this one.
function A.SpyWatcher(card, agent)
    local host = tostring(type(agent) == "table" and agent.target or "")
    local heat = tonumber(type(card) == "table" and type(card.heat) == "table" and card.heat[host]) or 0
    local tint = (CULTURE[host] or {}).keenness or 0
    return { keenness = clamp(5 + tint + math.floor(heat / 5)) }   -- one burn (15) = +3; heat cools 2 a pass, so it lasts the hour
end
-- pure: what one tick of cover costs an agent -> exposure change. Activity is what gets you caught: a quiet tick is +15.
local EXPOSE = { EXCEPTIONAL = -1, SUCCESS = 0, PARTIAL = 1, FAIL = 2, CATASTROPHIC = 4 }
A.SPY_EXPOSED_AT = 8
-- CODEX DEC93: call only after delivering a real held report, never when merely listing secrets.
-- The whole existing agent record persists this bounded fact until the next actual cover contest.
function A.SpyReportRisk(agent, secret)
    if type(agent)~="table" or type(secret)~="table" or tostring(secret.sid or "")==""
        or secret.vis~="secret-strategic" or secret.seen==true then return false end
    agent.reportHigh=true
    return true
end
function A.SpyCoverTick(agent, watcher, seedkey, active, high, extraMod)
    local sensitive = high or agent.reportHigh==true
    local mod = (sensitive and -5 or 0) + (active and 0 or 15) + (tonumber(extraMod) or 0)   -- extraMod: a term that is up (-5)
    local r = A.SpyContest("cover", agent.tr, watcher, seedkey, mod)
    local exposure = EXPOSE[r.tier]
    if exposure~=nil then agent.reportHigh=nil end -- only an actual judged contest consumes it; no extra roll
    return exposure or 0, r
end
-- pure: a case officer's tick against the agent he pursues -> exposure added, contest. His quality (0..1, #874d) is his eye.
function A.SpyCatch(caseQ, agent, seedkey)
    local keen = clamp(3 + 7 * math.max(0, math.min(1, tonumber(caseQ) or 0)))
    local r = A.SpyContest("catch", { keenness = keen }, agent.tr, seedkey, 0)
    local add = (r.tier == "EXCEPTIONAL" and 3) or (r.ok and 2) or 0
    return add, r
end

log("aic_spycraft.lua loaded")
