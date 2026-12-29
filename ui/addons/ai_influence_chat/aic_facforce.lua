-- aic_facforce.lua - #327-C1b THE FACTION TIER + C7b FACTION AGENCY: "words become fleets" (#555, GH #7).
--
-- C1b: a FACTION, not an envoy, may commit its own warships. The roster that supplies them is MD
-- (ai_influence_diplomacy.xml Faction_roster): leaders of the faction's OWN fight ships, in or one gate from the
-- other side's space, hard-capped, never the player's, never another faction's - and it refuses loudly when empty.
-- C7b: the #221 diplomacy lane is where a faction already decides at faction level (SPEC-327: "faction-scale force
-- belongs on the diplomatic-outcome lane"). Its statement now carries an optional `force`; the LLM decides WHAT
-- (none / show / strike), the dice decide WHETHER (a threat that never materialises is a bluff, and that is
-- gameplay), and the engine executes with ships that already exist (conservation - nothing is spawned).
-- Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}

local function log(msg)
    if DebugError then DebugError("[AICHAT][FACFORCE] " .. tostring(msg)) end
end

-- the tunables (CONFIG-LEDGER): ships per dispatch, the odds a stated intent becomes real, and the engine relation
-- at or below which a strike is allowed (the contract lane's WAR_ELIGIBLE - below it the engine treats them as foes)
AI_Influence.FACFORCE = { CAP = 3, SCOPE_GATES = 1, SHOW_ODDS = 60, STRIKE_ODDS = 40, WAR_REL = -0.10,
                          MODE = 2 }   -- SETTINGS (aic_tune.lua): 0 OFF, 1 SHOWS ONLY (a strike becomes a show), 2 SHOWS AND STRIKES

-- the prompt contract, appended to the statement's JSON spec. One line, floor-model sized.
AI_Influence.FACFORCE_PROMPT = ' Optionally back a WORSENING statement with your own warships: "force":"show" sends a few'
    .. ' toward their space as a warning, "force":"strike" attacks one of their stations (only if you are at war).'
    .. ' Most statements use "force":"none".'

-- pure: what the model asked for, from its raw JSON reply ("none" when absent or unrecognised)
function AI_Influence.ParseForce(raw)
    local f = tostring(raw or ""):match('"force"%s*:%s*"(%a+)"')
    f = f and f:lower() or "none"
    if f ~= "show" and f ~= "strike" then f = "none" end
    return f
end

-- pure: the verdict. force = what the LLM decided, action = the statement's direction, newRel = the relation after this
-- statement, roll = 1..100. Returns the force that actually happens ("none" | "show" | "strike") and why.
function AI_Influence.DiploForce(force, action, newRel, roll)
    local C = AI_Influence.FACFORCE
    force = tostring(force or "none")
    if force ~= "show" and force ~= "strike" then return "none", "no force committed" end
    if action ~= "worsen" then return "none", "force only backs a worsening statement (this one was " .. tostring(action) .. ")" end
    local mode = tonumber(C.MODE) or 2
    if mode <= 0 then return "none", "threats are not backed by warships (SETTINGS)" end
    local why = ""
    if force == "strike" and mode == 1 then force, why = "show", "strike downgraded to a show of force (SETTINGS: shows only); " end
    if force == "strike" and (tonumber(newRel) or 0) > C.WAR_REL then
        force, why = "show", "strike downgraded to a show of force - not at war in the engine (relation "
            .. string.format("%.2f", tonumber(newRel) or 0) .. "); "
    end
    local odds = (force == "strike") and C.STRIKE_ODDS or C.SHOW_ODDS
    roll = tonumber(roll) or 100
    if roll > odds then return "none", why .. "a bluff - the dice said no (roll " .. roll .. " > " .. odds .. ")" end
    return force, why .. "the dice said yes (roll " .. roll .. " <= " .. odds .. ")"
end

-- the validator carries the model's force through (the base validator knows only action/delta/statement)
if not AI_Influence._facForceWrapped and AI_Influence.ValidateDiploDecision then
    AI_Influence._facForceWrapped = true
    local orig = AI_Influence.ValidateDiploDecision
    AI_Influence.ValidateDiploDecision = function(raw)
        local v = orig(raw)
        if v then v.force = AI_Influence.ParseForce(raw) end
        return v
    end
end

-- #555 live-proof rig, the house pattern (aic_uix *_PROBE flags): fires the REAL Diplo_force dispatch once, ~10 s after a
-- UI load, with a fixed pair. Off by default; arm, deploy, /reloadui, read the AIC FACROSTER / FACFORCE lines, disarm.
local FACFORCE_PROBE = false
local probeTicks = 0
function AI_Influence.FacForceProbeTick()
    if not FACFORCE_PROBE or AI_Influence._facForceProbed then return end
    probeTicks = probeTicks + 1
    if probeTicks < 10 or not AddUITriggeredEvent then return end
    AI_Influence._facForceProbed = true
    AddUITriggeredEvent("ai_influence", "diplo_force_test", { a = "argon", b = "teladi", force = "show" })
    log("FACFORCE_PROBE fired: argon show of force against teladi")
end

log("aic_facforce.lua loaded")
