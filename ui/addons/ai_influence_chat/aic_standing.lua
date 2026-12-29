-- aic_standing.lua - SPEC-EMERGENCE-1 E1 (#175, Ken 2026-11-29): the player's STANDING ORDERS for each officer's command.
--
-- "The world lives": an officer acts with the ships under his own command, within the player's standing intent, without asking.
-- Every act is announced and can be countermanded. This file holds that intent - mission, rules of engagement, leash - per
-- officer (keyed by his seed or his ship's id code) and answers one getter that every acting system reads:
--
--   AI_Influence.StandingIntent(key) -> { mission = ..., roe = ..., leash = ..., set = true|false }
--
-- Until the player sets one, every officer has the default Ken chose: defend the current sector, engage hostiles on sight,
-- stay in the sector. Kept in the save (card aic_standing); changed from the officer's file (CORPS) or SetStandingIntent.
-- (Not to be confused with aic_intent.lua, INTENT-1: what the commander is attempting with a line in conversation.)
-- ASCII only in every literal.

AI_Influence = AI_Influence or {}
local A = AI_Influence

A.STANDING_MISSIONS = { "defend", "patrol", "hunt", "escort", "trade", "explore" }
A.STANDING_ROES = { "defensive", "engage", "aggressive" }
A.STANDING_LEASHES = { "sector", "jump", "free" }
A.STANDING_DEFAULT = { mission = "defend", roe = "engage", leash = "sector" }

A.STANDING_WORDS = {
    mission = { defend = "DEFEND", patrol = "PATROL", hunt = "HUNT", escort = "ESCORT", trade = "TRADE", explore = "EXPLORE" },
    roe = { defensive = "FIRE ONLY IF FIRED ON", engage = "ENGAGE ON SIGHT", aggressive = "SEEK OUT THE ENEMY" },
    leash = { sector = "STAY IN SECTOR", jump = "UP TO ONE JUMP", free = "GO WHERE NEEDED" },
}

-- short words for a board button (the full words go in the line under it)
A.STANDING_SHORT = {
    mission = A.STANDING_WORDS.mission,
    roe = { defensive = "DEFENSIVE", engage = "ENGAGE", aggressive = "AGGRESSIVE" },
    leash = { sector = "THIS SECTOR", jump = "ONE JUMP", free = "ANYWHERE" },
}

A._standing = A._standing or { loaded = false, by = {} }

local TOKEN = "aic_standing"

local function log(msg) if DebugError then DebugError("[AICHAT][STANDING] AIC STANDING " .. tostring(msg)) end end

local function member(list, v)
    for _, x in ipairs(list) do if x == v then return true end end
    return false
end

local FIELDS = { mission = A.STANDING_MISSIONS, roe = A.STANDING_ROES, leash = A.STANDING_LEASHES }

-- pure: is this a valid value for the field?
function A.StandingValid(field, value)
    local list = FIELDS[field]
    return list ~= nil and member(list, value)
end

-- the getter every acting system reads. key = officer seed or ship id code; nil/unknown -> the default.
function A.StandingIntent(key)
    local e = key and A._standing.by[tostring(key)]
    local d = A.STANDING_DEFAULT
    if type(e) ~= "table" then return { mission = d.mission, roe = d.roe, leash = d.leash, set = false } end
    return {
        mission = A.StandingValid("mission", e.mission) and e.mission or d.mission,
        roe = A.StandingValid("roe", e.roe) and e.roe or d.roe,
        leash = A.StandingValid("leash", e.leash) and e.leash or d.leash,
        set = true,
    }
end

-- one line for a board or a report: "DEFEND - ENGAGE ON SIGHT - STAY IN SECTOR"
function A.StandingLine(key)
    local i = A.StandingIntent(key)
    local W = A.STANDING_WORDS
    return W.mission[i.mission] .. " - " .. W.roe[i.roe] .. " - " .. W.leash[i.leash]
end

local function save()
    if not A.StoreCard then return false end
    local out = {}
    for k, e in pairs(A._standing.by) do out[k] = { mission = e.mission, roe = e.roe, leash = e.leash } end
    return A.StoreCard(TOKEN, { v = 1, by = out })
end

-- set one field of one officer's standing orders. -> ok, line-or-reason
function A.SetStandingIntent(key, field, value)
    key = key and tostring(key) or ""
    if key == "" then return false, "no officer" end
    if not A.StandingValid(field, value) then return false, "not a valid " .. tostring(field) end
    local cur = A.StandingIntent(key)
    cur.set = nil
    cur[field] = value
    A._standing.by[key] = cur
    save()
    log("set " .. key .. " " .. field .. "=" .. value .. " -> " .. A.StandingLine(key))
    return true, A.StandingLine(key)
end

-- the next value of a field in its cycle (for a board button)
function A.StandingNext(field, value)
    local list = FIELDS[field]
    if not list then return nil end
    for i, x in ipairs(list) do
        if x == value then return list[(i % #list) + 1] end
    end
    return list[1]
end

function A.StandingCycle(key, field)
    local i = A.StandingIntent(key)
    return A.SetStandingIntent(key, field, A.StandingNext(field, i[field]))
end

-- back to the default (the officer's entry is removed)
function A.ClearStandingIntent(key)
    key = key and tostring(key) or ""
    if A._standing.by[key] == nil then return false end
    A._standing.by[key] = nil
    save()
    log("cleared " .. key .. " -> default")
    return true
end

-- the saved standing orders come back with the save
function A.StandingLoad()
    if not A.LoadCard then return end
    A.LoadCard(TOKEN, function(card)
        local n = 0
        if type(card) == "table" and type(card.by) == "table" then
            for k, e in pairs(card.by) do
                if type(e) == "table" then A._standing.by[tostring(k)] = e; n = n + 1 end
            end
        end
        A._standing.loaded = true
        log("loaded " .. n .. " standing order set(s)")
    end)
end

if RegisterEvent then
    RegisterEvent("AIChat.backend_config", function() if not A._standing.loaded then A.StandingLoad() end end)
end
log("aic_standing.lua loaded")
