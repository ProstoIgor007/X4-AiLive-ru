-- aic_estates.lua - #813 THE THREE ESTATES OF A SWORN REALM (SPEC-4X-POWER-01, GH #61).
--
-- Ken, 2026-10-25: "A vassal faction should still be able to think for itself, once a vassal always a vassal should be
-- false. The player should have heavy influence on their politics, economy, and military but not their social, and their
-- individual NPCs should not automatically approve of the player/vassal leader, reform should be possible through
-- revolution/revolt if the faction heads, society, military all decide that they disapprove, or if tensions rise above
-- an acceptable level."
--
-- Three estates, each from engine facts (census pictures: wars, lifetime losses; the registry: tribute rate, the
-- suzerain's warships really in its home). Nobody can ORDER an estate's mood - least of all the suzerain:
--   SOCIETY   the people's loyalty (stored by MD as $hap; Lua decides its movement and MD applies it). It falls under a
--             heavy tribute rate and an unprotected war, recovers in peace and under real protection. Before this it only
--             ever fell (tribute drain), whatever happened - at rate 5 it reached 0 within hours, every time.
--   MILITARY  the realm's captains' grievance: ships lost at war while their protector's warships were not there.
--   LEADERS   the realm's council - it alone may RENOUNCE the oath in peace (aic_assoc). When society and military both
--             disapprove, its council is pressed to sit with that as its reason.
-- TENSION = half the people's disloyalty + half the military's grievance. Past REVOLT for two ticks running the realm
-- REVOLTS - the oath broken by force whatever its council would choose (the existing 'rebellion' release).
-- Symmetric: an AI suzerain's vassals are judged by the same rules (when Pol_eval reports guardKnown=1, real AI garrison warships in its home count too).
-- Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(msg)
    if DebugError then DebugError("[AICHAT][ESTATES] " .. tostring(msg)) end
end

A.ESTATES = {
    BURDEN = 0.25,                -- loyalty lost per tick per tribute point above 3
    WAR_UNPROTECTED = -0.75,      -- at war, and the protector's warships are not in its home
    WAR_PROTECTED = 0.5,          -- at war, and they are
    PEACE = 0.5, REST = 60,       -- in peace loyalty settles toward REST
    LOSS_UNPROTECTED = 4, LOSS_PROTECTED = 1, MIL_DECAY = 2,
    SOC_DISAPPROVES = 25, MIL_DISAPPROVES = 50,
    REVOLT = 75, REVOLT_TICKS = 2, PRESS = 50,
}
local NOISE = { xenon = true, khaak = true }

-- pure: the realm's real wars (not the Xenon/Kha'ak, who are at war with everyone)
function A.EstateWars(pic)
    local n = 0
    for _, w in ipairs(type(pic) == "table" and pic.wars or {}) do
        if not NOISE[tostring(w.enemy or "")] then n = n + 1 end
    end
    return n
end

-- pure: one tick. e = registry mirror entry {s, hap, trib, guard, mil, lt, hot}; pic = census picture or nil.
-- -> socDelta, mil, tension, verdict ("revolt" | "press" | nil), why
function A.EstatesStep(e, pic)
    local C = A.ESTATES
    local hap = tonumber(e.hap) or 50
    local trib = tonumber(e.trib) or 5
    local wars = A.EstateWars(pic)
    local protected = (e.s == "player" or e.guardKnown == true) and (tonumber(e.guard) or 0) > 0
    local why = {}
    -- society
    local d = 0
    if trib > 3 then d = d - (trib - 3) * C.BURDEN; why[#why + 1] = "the tribute burden" end
    if wars > 0 then
        if protected then d = d + C.WAR_PROTECTED; why[#why + 1] = "their protector's warships stand in their home"
        else d = d + C.WAR_UNPROTECTED; why[#why + 1] = "at war with no protector's warship in their home" end
    else
        if hap < C.REST then d = d + C.PEACE elseif hap > C.REST then d = d - C.PEACE / 2 end
    end
    local wfDelta = tonumber(e.wfDelta)
    if wfDelta and wfDelta ~= 0 then
        if wfDelta > 1 then wfDelta = 1 elseif wfDelta < -1 then wfDelta = -1 end
        d = d + wfDelta
        why[#why + 1] = (wfDelta > 0) and "workers arriving in its sectors" or "workers leaving its sectors"
    end
    -- military: ships lost since the last tick
    local mil = tonumber(e.mil) or 0
    local lt = pic and tonumber(pic.ltot) or nil
    local lost = (lt and e.lt) and math.max(0, lt - e.lt) or 0
    if lost > 0 and wars > 0 then
        mil = mil + lost * (protected and C.LOSS_PROTECTED or C.LOSS_UNPROTECTED)
        why[#why + 1] = lost .. " of their ships lost" .. (protected and "" or " with no protector present")
    else
        mil = mil - C.MIL_DECAY
    end
    mil = math.max(0, math.min(100, mil))
    local newHap = math.max(0, math.min(100, hap + d))
    local tension = math.floor(0.5 * (100 - newHap) + 0.5 * mil + 0.5)
    local verdict
    if C.REVOLT > 0 and tension >= C.REVOLT then   -- SETTINGS (aic_tune.lua): REVOLT 0 = the estates never rise by force
        if (tonumber(e.hot) or 0) + 1 >= C.REVOLT_TICKS then verdict = "revolt" end
    elseif newHap < C.SOC_DISAPPROVES and mil >= C.MIL_DISAPPROVES then
        verdict = "press"
    end
    return d, mil, tension, verdict, table.concat(why, "; "), lt
end

-- the estates in words for the realm's own council (facts, never a verdict)
function A.EstatesLine(e)
    if type(e) ~= "table" then return "" end
    return "YOUR ESTATES: your people's loyalty to the oath " .. tostring(math.floor(tonumber(e.hap) or 0)) .. "/100; your captains' grievance "
        .. tostring(math.floor(tonumber(e.mil) or 0)) .. "/100; tension " .. tostring(e.tension or "?") .. "/100"
        .. ((A.ESTATES.REVOLT > 0) and (" (at " .. A.ESTATES.REVOLT .. " the realm rises against the oath, whatever this council says).")
            or " (the realm does not rise against the oath by force; only this council can renounce it).")
end

-- live: called by aic_assoc on each politics tick of a sworn realm
function A.EstatesTick(v, e)
    if type(e) ~= "table" or not v then return end
    local pic = A._strat and A._strat[v]
    -- #813b live: right after a reload the census picture is missing, and the realm's war read as peace. No picture = no
    -- judgement this tick (nothing moves, the revolt counter holds); the next census brings it back.
    if not pic then log("ESTATES " .. tostring(v) .. ": no census picture yet - judged at the next census") return end
    local hadWfDelta = e.wfDelta
    if hadWfDelta == nil and A.WorkforceRealmSocietyDelta then
        local okW, wfd = pcall(A.WorkforceRealmSocietyDelta, v)
        if okW and tonumber(wfd) and tonumber(wfd) ~= 0 then e.wfDelta = tonumber(wfd) end
    end
    local d, mil, tension, verdict, why, lt = A.EstatesStep(e, pic)
    if hadWfDelta == nil then e.wfDelta = nil end
    -- CLAUDE SWORN-TO-YOU (UI-CANVAS-16, batch 424): the last ticks for POWER > SWORN TO YOU's WHAT MOVED IT (this session, 6 a realm)
    A._estHist = A._estHist or {}
    local hh = A._estHist[tostring(v)] or {}
    table.insert(hh, 1, { t = (GetCurTime and GetCurTime()) or 0, d = d, dm = mil - (tonumber(e.mil) or mil), tension = tension, why = why, verdict = verdict })
    while #hh > 6 do table.remove(hh) end
    A._estHist[tostring(v)] = hh
    e.mil, e.tension = mil, tension
    if lt then e.lt = lt end
    e.hot = (A.ESTATES.REVOLT > 0 and tension >= A.ESTATES.REVOLT) and ((tonumber(e.hot) or 0) + 1) or 0
    local hp = { v = tostring(v), d = d, mil = mil, hot = e.hot }   -- numbers: MD reads them as numbers (pol_vassalize's trib)
    if lt then hp.lt = lt end
    pcall(function() AddUITriggeredEvent("ai_influence", "pol_hap", hp) end)
    log("ESTATES " .. tostring(v) .. ": loyalty " .. tostring(e.hap) .. (d >= 0 and " +" or " ") .. tostring(d) .. ", military " .. mil
        .. ", tension " .. tension .. (why ~= "" and (" (" .. why .. ")") or "") .. (verdict and (" -> " .. verdict:upper()) or ""))
    if verdict == "revolt" then
        pcall(function() AddUITriggeredEvent("ai_influence", "pol_release", { v = tostring(v), mode = "rebellion" }) end)
        log("ESTATES " .. tostring(v) .. " REVOLTS: tension " .. tension .. " for " .. e.hot .. " ticks - the oath is broken by force")
    elseif verdict == "press" and A.StratEngage then
        pcall(A.StratEngage, v, A.ESTATES.PRESS, "our people and our captains both want out of the oath (loyalty "
            .. math.floor(tonumber(e.hap) or 0) .. ", grievance " .. mil .. ")")
    end
end

log("aic_estates.lua loaded")
