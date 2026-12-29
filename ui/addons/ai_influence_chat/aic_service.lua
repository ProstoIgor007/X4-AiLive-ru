-- aic_service.lua - #616 FACTION MEMORY OF THE PLAYER'S SERVICE (research gate "Faction memory of completed player
-- service", approved by Ken 2026-10-22 as quick win #1).
--
-- The gap: md/aic_contracts.xml reaches the engine's own terminal edge (RML MissionEnded feedback -> missioncompleted
-- relation + reward; or failed / timed out / abandoned) and raised AIChat.contract_completed/aborted - but the Lua side
-- returned at once behind the dead ADR-009 bridge gate, so no faction ever remembered what the player did for it.
-- Now each ending is ONE durable, faction-attributed fact keyed by its job id (idempotent across replays and
-- reloads), and that faction's people and leaders read the record. Facts only: the engine decided the outcome; the
-- model only speaks about it. No relation or money change here - MD already applied the engine's own ones.
-- Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}

local function log(msg)
    if DebugError then DebugError("[AICHAT][SERVICE] " .. tostring(msg)) end
end

AI_Influence.SVC_V, AI_Influence.SVC_KEEP = 1, 12
AI_Influence._service = AI_Influence._service or { jobs = {}, fac = {} }
local SVC_TOKEN = "aic_service"
local OUTCOMES = { completed = true, failed = true, timeout = true, abandoned = true }

-- pure: the MD wire -> a record (title is LAST and may contain anything, so it is read greedily)
function AI_Influence.ServiceParse(param)
    local p = tostring(param or "")
    local function f(k) return p:match("|" .. k .. "=([^|]*)") or p:match("^" .. k .. "=([^|]*)") end
    local r = { job = f("job"), outcome = f("outcome"), fac = f("fac"), type = f("type"), reward = tonumber(f("reward")),
                title = p:match("|title=(.*)$") }
    if not r.job or r.job == "" or not OUTCOMES[tostring(r.outcome)] or not r.fac or r.fac == "" then return nil end
    return r
end

-- pure: write a record into the ledger ONCE per job id; returns true if it was new
function AI_Influence.ServiceApply(ledger, rec, day)
    if type(ledger) ~= "table" or type(rec) ~= "table" then return false end
    ledger.jobs, ledger.fac = ledger.jobs or {}, ledger.fac or {}
    if ledger.jobs[rec.job] then return false end
    ledger.jobs[rec.job] = rec.outcome
    local f = ledger.fac[rec.fac] or { completed = 0, failed = 0, recent = {} }
    if rec.outcome == "completed" then f.completed = (f.completed or 0) + 1 else f.failed = (f.failed or 0) + 1 end
    f.recent = f.recent or {}
    table.insert(f.recent, 1, { job = rec.job, outcome = rec.outcome, type = rec.type, title = rec.title, reward = rec.reward, d = day })
    while #f.recent > AI_Influence.SVC_KEEP do table.remove(f.recent) end
    ledger.fac[rec.fac] = f
    return true
end

-- #664 pure: a standing milestone (vanilla's own relation band crossed) -> written ONCE per milestone id
local BANDS = { enemy = true, unfriendly = true, neutral = true, friendly = true, member = true, ally = true }
function AI_Influence.StandingParse(param)
    local p = tostring(param or "")
    local function f(k) return p:match("|" .. k .. "=([^|]*)") or p:match("^" .. k .. "=([^|]*)") end
    local r = { id = f("id"), fac = f("fac"), from = f("from"), to = f("to"), up = (f("up") == "1"), v = tonumber(f("v")) }
    if not r.id or r.id == "" or not r.fac or r.fac == "" or not BANDS[tostring(r.from)] or not BANDS[tostring(r.to)] or r.from == r.to then return nil end
    return r
end
function AI_Influence.StandingApply(ledger, rec, day)
    if type(ledger) ~= "table" or type(rec) ~= "table" then return false end
    ledger.stand = ledger.stand or {}
    if ledger.stand[rec.id] then return false end
    ledger.stand[rec.id] = true
    ledger.fac = ledger.fac or {}
    local f = ledger.fac[rec.fac] or { completed = 0, failed = 0, recent = {} }
    f.standing = f.standing or {}
    table.insert(f.standing, 1, { from = rec.from, to = rec.to, up = rec.up, d = day })
    while #f.standing > 4 do table.remove(f.standing) end
    ledger.fac[rec.fac] = f
    return true
end

-- #666 pure: a verified capture (boarding operation, then the true owner became the player) -> once per id
function AI_Influence.CaptureParse(param)
    local p = tostring(param or "")
    local function f(k) return p:match("|" .. k .. "=([^|]*)") or p:match("^" .. k .. "=([^|]*)") end
    local r = { id = f("id"), fac = f("fac"), ship = f("ship"), cls = f("cls"), sector = f("sector") }
    if not r.id or r.id == "" or not r.fac or r.fac == "" or r.fac == "player" then return nil end
    return r
end
function AI_Influence.CaptureApply(ledger, rec, day)
    if type(ledger) ~= "table" or type(rec) ~= "table" then return false end
    ledger.caps = ledger.caps or {}
    if ledger.caps[rec.id] then return false end
    ledger.caps[rec.id] = true
    ledger.fac = ledger.fac or {}
    local f = ledger.fac[rec.fac] or { completed = 0, failed = 0, recent = {} }
    f.captured = (f.captured or 0) + 1
    f.capRecent = f.capRecent or {}
    table.insert(f.capRecent, 1, { ship = rec.ship, cls = rec.cls, sector = rec.sector, d = day })
    while #f.capRecent > 3 do table.remove(f.capRecent) end
    ledger.fac[rec.fac] = f
    return true
end

-- #695b pure: an encounter a faction's own people had with the player (vanilla's moments where THEIR npc addressed the
-- player's ship) -> once per faction, kind and day
local ENC = { g_playership_plundered = "pirate", g_playership_illegalcargo = "illegal", g_playership_illegalinventory = "illegal" }
function AI_Influence.EncounterParse(param)
    local p = tostring(param or "")
    local function f(k) return p:match("|" .. k .. "=([^|]*)") or p:match("^" .. k .. "=([^|]*)") end
    local r = { fac = f("fac"), ev = f("ev"), who = f("who"), ship = f("ship"), sector = f("sector") }
    r.kind = ENC[tostring(r.ev)]
    if not r.kind or not r.fac or r.fac == "" or r.fac == "player" then return nil end
    return r
end
function AI_Influence.EncounterApply(ledger, rec, day)
    if type(ledger) ~= "table" or type(rec) ~= "table" then return false end
    ledger.enc = ledger.enc or {}
    local id = rec.fac .. "|" .. rec.kind .. "|" .. tostring(day)
    if ledger.enc[id] then return false end
    ledger.enc[id] = true
    ledger.fac = ledger.fac or {}
    local f = ledger.fac[rec.fac] or { completed = 0, failed = 0, recent = {} }
    f.encRecent = f.encRecent or {}
    table.insert(f.encRecent, 1, { kind = rec.kind, who = rec.who, ship = rec.ship, sector = rec.sector, d = day })
    while #f.encRecent > 3 do table.remove(f.encRecent) end
    ledger.fac[rec.fac] = f
    return true
end
local ENC_SAID = { illegal = "your patrol stopped the player's ship and found illegal cargo aboard",
                   pirate = "your raiders stopped the player's ship and demanded its cargo" }

local SAID = { completed = "completed", failed = "FAILED", timeout = "let lapse (timed out)", abandoned = "ABANDONED" }
-- pure: what a faction's people know of the player's record with it (empty when there is none)
function AI_Influence.ServiceLine(ledger, fac, day)
    local f = type(ledger) == "table" and ledger.fac and ledger.fac[tostring(fac or "")] or nil
    if type(f) ~= "table" then return "" end
    -- #664 the standing milestones the engine recorded (vanilla's own bands), newest first
    local stand = ""
    if f.standing and #f.standing > 0 then
        local s1 = f.standing[1]
        local age = (tonumber(day) and tonumber(s1.d)) and (tonumber(day) - tonumber(s1.d)) or nil
        local when = age and ((age <= 0) and "today" or (age .. " day(s) ago")) or "recently"
        local earlier = {}
        for i = 2, #f.standing do earlier[#earlier + 1] = f.standing[i].from .. " to " .. f.standing[i].to end
        stand = "\nYOUR FACTION'S STANDING WITH THE PLAYER (engine fact): the player is now " .. string.upper(s1.to)
            .. " to your faction - it " .. (s1.up and "rose" or "fell") .. " from " .. s1.from .. " " .. when .. "."
            .. ((#earlier > 0) and (" Before that: " .. table.concat(earlier, ", ") .. ".") or "")
            .. " Treat the player as your faction would at that standing; do not invent why it changed."
    end
    -- #666 ships the player boarded and took from this faction (engine facts)
    if (f.captured or 0) > 0 then
        local items = {}
        for _, c in ipairs(f.capRecent or {}) do
            local age = (tonumber(day) and tonumber(c.d)) and (tonumber(day) - tonumber(c.d)) or nil
            items[#items + 1] = tostring(c.ship) .. " (" .. tostring(c.cls) .. ") in " .. tostring(c.sector)
                .. (age and ((age <= 0) and " today" or (" " .. age .. " day(s) ago")) or "")
        end
        stand = stand .. "\nSHIPS THE PLAYER CAPTURED FROM YOUR FACTION (engine facts - boarded and taken): " .. f.captured
            .. " in all. Most recent: " .. table.concat(items, "; ")
            .. ". A real loss to your faction. Do not invent casualties, motive, a bounty or retaliation that is not on record."
    end
    -- #817 captains who left this faction to serve the player (engine facts)
    if (f.defected or 0) > 0 then
        local items = {}
        for _, c in ipairs(f.defRecent or {}) do
            local age = (tonumber(day) and tonumber(c.d)) and (tonumber(day) - tonumber(c.d)) or nil
            items[#items + 1] = tostring(c.name) .. ", who left the " .. tostring(c.ship)
                .. (age and ((age <= 0) and " today" or (" " .. age .. " day(s) ago")) or "")
        end
        stand = stand .. "\nCAPTAINS WHO LEFT YOUR FACTION TO SERVE THE PLAYER (engine facts): " .. f.defected
            .. " in all. Most recent: " .. table.concat(items, "; ")
            .. ". Your people know it. How you feel about it is yours; do not invent what they took or said."
    end
    -- #695b encounters THEIR people had with the player (engine facts)
    if f.encRecent and #f.encRecent > 0 then
        local items = {}
        for _, e in ipairs(f.encRecent) do
            local age = (tonumber(day) and tonumber(e.d)) and (tonumber(day) - tonumber(e.d)) or nil
            items[#items + 1] = (ENC_SAID[e.kind] or e.kind) .. " in " .. tostring(e.sector)
                .. ((e.who and e.who ~= "") and (" (" .. e.who .. ((e.ship and e.ship ~= "") and (", " .. e.ship) or "") .. ")") or "")
                .. (age and ((age <= 0) and " today" or (" " .. age .. " day(s) ago")) or "")
        end
        stand = stand .. "\nYOUR PEOPLE'S ENCOUNTERS WITH THE PLAYER (engine facts): " .. table.concat(items, "; ")
            .. ". Remember it as your faction would; do not invent what was seized or said."
    end
    if ((f.completed or 0) + (f.failed or 0)) == 0 then return stand end
    local items = {}
    for i = 1, math.min(3, #(f.recent or {})) do
        local r = f.recent[i]
        local age = (tonumber(day) and tonumber(r.d)) and (tonumber(day) - tonumber(r.d)) or nil
        items[#items + 1] = (SAID[r.outcome] or r.outcome) .. " \"" .. tostring(r.title or r.type or "a contract"):sub(1, 60) .. "\""
            .. (age and ((age <= 0) and " (today)" or (" (" .. age .. " day(s) ago)")) or "")
    end
    return "\nTHE PLAYER'S RECORD WITH YOUR FACTION (engine facts - contracts they took from you): " .. (f.completed or 0)
        .. " completed, " .. (f.failed or 0) .. " failed, abandoned or let lapse. Most recent: " .. table.concat(items, "; ")
        .. ". Remember it as your faction would; do not invent service that is not listed." .. stand
end

local function save()
    if not (AI_Influence.StoreCard and AI_Influence.NewCard) then return end
    local c = AI_Influence.NewCard()
    c.v = AI_Influence.SVC_V   -- schema version (GH #4): born versioned
    c.jobs, c.fac, c.stand, c.caps = AI_Influence._service.jobs, AI_Influence._service.fac, AI_Influence._service.stand, AI_Influence._service.caps
    c.enc = AI_Influence._service.enc   -- #695b
    AI_Influence.StoreCard(SVC_TOKEN, c)
end

function AI_Influence.ServiceHydrate()
    if AI_Influence._svcHydrated or not AI_Influence.LoadCard then return end
    AI_Influence._svcHydrated = true
    AI_Influence.LoadCard(SVC_TOKEN, function(card)
        if type(card) ~= "table" then return end
        local L = AI_Influence._service
        -- merge: a record that arrived before the card loaded is kept, the saved ones are added
        for j, o in pairs(card.jobs or {}) do if L.jobs[j] == nil then L.jobs[j] = o end end
        for f, v in pairs(card.fac or {}) do if L.fac[f] == nil and type(v) == "table" then L.fac[f] = v end end
        L.stand = L.stand or {}
        for id, v in pairs(card.stand or {}) do if L.stand[id] == nil then L.stand[id] = v end end
        L.caps = L.caps or {}
        for id, v in pairs(card.caps or {}) do if L.caps[id] == nil then L.caps[id] = v end end
        L.enc = L.enc or {}
        for id, v in pairs(card.enc or {}) do if L.enc[id] == nil then L.enc[id] = v end end   -- #695b
        local n = 0
        for _ in pairs(L.jobs) do n = n + 1 end
        log("service ledger restored: " .. n .. " contract ending(s) on record")
    end)
end

function AI_Influence.ServiceRecord(param)
    AI_Influence.ServiceHydrate()
    local rec = AI_Influence.ServiceParse(param)
    if not rec then log("ending ignored (no job/outcome/faction): " .. tostring(param):sub(1, 120)) return end
    local day = (AI_Influence.GameDay and AI_Influence.GameDay()) or 0
    if AI_Influence.ServiceApply(AI_Influence._service, rec, day) then
        save()
        log("AIC SERVICE " .. rec.outcome .. " " .. rec.job .. " for " .. rec.fac .. " - \"" .. tostring(rec.title):sub(1, 60) .. "\"")
    else
        log("AIC SERVICE duplicate ending ignored " .. rec.job)
    end
end

-- #664 the engine crossed one of vanilla's relation bands for a faction: that faction remembers it
function AI_Influence.StandingRecord(param)
    AI_Influence.ServiceHydrate()
    local rec = AI_Influence.StandingParse(param)
    if not rec then log("standing ignored: " .. tostring(param):sub(1, 120)) return end
    local day = (AI_Influence.GameDay and AI_Influence.GameDay()) or 0
    if AI_Influence.StandingApply(AI_Influence._service, rec, day) then
        save()
        log("AIC STANDING remembered: " .. rec.fac .. " " .. rec.from .. " -> " .. rec.to)
    end
end
if RegisterEvent then RegisterEvent("AIChat.standing", function(_, p) pcall(AI_Influence.StandingRecord, p) end) end

-- #817 GH #40 slice 1 "not yet: the old faction's reaction". A captain of theirs who left them for the commander (#725, the
-- engine read his new owner back) is a loss the faction REMEMBERS - in the same ledger its people and councils read (#616).
-- Facts only: who, from which ship, when. pure: -> rec | nil ; apply -> true once per officer (seed)
function AI_Influence.DefectParse(param)
    local q = {}
    for k, v in tostring(param or ""):gmatch("([^=|]+)=([^|]*)") do q[k] = v end
    if q.ok ~= "1" or not q.fac or q.fac == "" or q.fac == "player" or not q.seed or q.seed == "" then return nil end
    return { fac = q.fac, name = q.name or "a captain", ship = q.ship or "?", seed = q.seed }
end
function AI_Influence.DefectApply(ledger, rec, day)
    if type(ledger) ~= "table" or type(rec) ~= "table" then return false end
    ledger.defs = ledger.defs or {}
    if ledger.defs[rec.seed] then return false end
    ledger.defs[rec.seed] = true
    ledger.fac = ledger.fac or {}
    local f = ledger.fac[rec.fac] or { completed = 0, failed = 0, recent = {} }
    f.defected = (f.defected or 0) + 1
    f.defRecent = f.defRecent or {}
    table.insert(f.defRecent, 1, { name = rec.name, ship = rec.ship, d = day })
    while #f.defRecent > 3 do table.remove(f.defRecent) end
    ledger.fac[rec.fac] = f
    return true
end
function AI_Influence.DefectionRecord(param)
    AI_Influence.ServiceHydrate()
    local rec = AI_Influence.DefectParse(param)
    if not rec then return end
    local day = (AI_Influence.GameDay and AI_Influence.GameDay()) or 0
    if AI_Influence.DefectApply(AI_Influence._service, rec, day) then
        save()
        log("AIC DEFECTION remembered by " .. rec.fac .. ": " .. tostring(rec.name) .. " left the " .. tostring(rec.ship) .. " for the commander")
    end
end
-- (called from the one AIChat.defected listener in aic_uix.lua - one listener per event, as everywhere else here)

-- #666 a verified capture: the former owner remembers the loss
function AI_Influence.CaptureRecord(param)
    AI_Influence.ServiceHydrate()
    local rec = AI_Influence.CaptureParse(param)
    if not rec then log("capture ignored: " .. tostring(param):sub(1, 120)) return end
    local day = (AI_Influence.GameDay and AI_Influence.GameDay()) or 0
    if AI_Influence.CaptureApply(AI_Influence._service, rec, day) then
        save()
        log("AIC CAPTURE remembered by " .. rec.fac .. ": " .. tostring(rec.ship) .. " in " .. tostring(rec.sector))
    end
end
if RegisterEvent then RegisterEvent("AIChat.capture", function(_, p) pcall(AI_Influence.CaptureRecord, p) end) end

-- #695b an encounter their people had with the player's ship: that faction remembers it
function AI_Influence.EncounterRecord(param)
    AI_Influence.ServiceHydrate()
    local rec = AI_Influence.EncounterParse(param)
    if not rec then log("encounter ignored: " .. tostring(param):sub(1, 120)) return end
    local day = (AI_Influence.GameDay and AI_Influence.GameDay()) or 0
    if AI_Influence.EncounterApply(AI_Influence._service, rec, day) then
        save()
        log("AIC ENCOUNTER remembered by " .. rec.fac .. ": " .. rec.kind .. " in " .. tostring(rec.sector))
    end
end
if RegisterEvent then RegisterEvent("AIChat.encounter", function(_, p) pcall(AI_Influence.EncounterRecord, p) end) end

-- the record as a prompt line for one faction (used by the conversation and the councils)
function AI_Influence.ServiceLineFor(fac)
    AI_Influence.ServiceHydrate()
    return AI_Influence.ServiceLine(AI_Influence._service, fac, (AI_Influence.GameDay and AI_Influence.GameDay()) or 0)
        .. ((AI_Influence.SupplyLineFor and AI_Influence.SupplyLineFor(fac)) or "")   -- #787 the supply contracts it remembers
        .. ((AI_Influence.LoanLineFor and AI_Influence.LoanLineFor(fac)) or "")       -- #892 the loans on its books
end

-- wired from aic_uix.lua's existing contract_completed / contract_aborted handlers (one handler per event), ahead of
-- their dead bridge gate

log("aic_service.lua loaded")
if AI_Influence.GuardStore then AI_Influence.GuardStore(SVC_TOKEN, save, AI_Influence.ServiceHydrate) end   -- #781 never write before the read
