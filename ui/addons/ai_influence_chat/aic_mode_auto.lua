-- aic_mode_auto.lua - #912 M5 (SPEC-912 / ALL MODES): AN AI COMMANDER'S DECISION, COMPILED. The prompt of an AI faction's commander
-- deciding what his fleet does (aic_uix.lua onNpcAct, "AIChat.npcact") was built inline; autonomy is 6.1% of every prompt token
-- live (2026-10-28). Its build is moved here VERBATIM - one provider per piece, WHO YOU ARE (his confidence and morale, #745)
-- included - and the compiler (aic_compiler.lua CompileDecisionEnvironment) runs the plan; the handler keeps its facts, its
-- checks and the dispatch and asks for the compiled text. Gate: tools/autogate_test.py pins the census fixtures
-- to the pre-migration baseline (tools/auto_baseline.json) with exact projections for reviewed wording changes. Its own file: aic_uix.lua is
-- past the editor limit.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][AUTONOMY] " .. tostring(m)) end end

-- T = { f = the Npc_autonomy fields, stance = "HOSTILE to the player" | "friendly to the player" | "neutral toward the player" }
local R = {}
local ECO_TAG = { miner = "a miner", trader = "a trader", supply = "a supply ship" }
local function economyRole(entry)
    for role in pairs(ECO_TAG) do
        if entry:find(" (" .. role .. ")", 1, true) then return role end
    end
end
R["auto.identity"] = function(T)
    local f = T.f
    return "You command " .. tostring(f.ship or "a warship") .. " for "
        .. tostring(f.faction or "your faction") .. ". You are NOT talking to anyone - this is your own"
        .. " decision, made because something is happening in your sector."
end
R["auto.situation"] = function(T)
    local f = T.f
    local count = tostring(f.fleet or "0") .. " ship(s) under your command."
    local roster, rosterText = f.roster, ""
    if roster ~= nil then
        local eligible, names = {}, {}
        for entry in roster:gmatch("[^;]+") do
            local head = entry:match("^%s*(%u%u%u%-%d%d%d%s+.-)%s+order=")
            if head and (A.ECO_STAYOUT == false or not economyRole(head)) then
                eligible[#eligible + 1] = entry
                names[#names + 1] = head:gsub(" %- [^%]]+%]$", "]")
            end
        end
        roster = table.concat(eligible, "; ")
        count = #names .. " listed subordinate ship(s)."
        if #names > 0 then
            rosterText = "\n\nSUBORDINATES YOU CAN TASK HERE (select by exact ship ID): " .. table.concat(names, "; ") .. "."
        end
    end
    return "\n\nSITUATION: sector " .. tostring(f.sector or "?") .. "; "
        .. tostring(f.hostn or "0") .. " ship(s) hostile to you are here; your hull "
        .. tostring(f.hull or "100") .. "%; " .. count .. " Your faction is " .. T.stance .. "." .. rosterText
        -- build 1034 (#187): an autonomous decision answers in orders - the compact readiness form, not the spoken-report guidance
        .. ((A.ArmamentPromptBlock and ((A.ArmamentCompact and A.ArmamentCompact(A.ArmamentPromptBlock({armament=f.armament,fleet=roster})))
            or A.ArmamentPromptBlock({armament=f.armament,fleet=roster}))) or "")
end
R["auto.duty"] = function(T)
    local base = "\n\nDecide what your fleet does about it, as an officer of your faction and in its interests -"
        .. " not the player's. Defending your own space, protecting your traders, or withdrawing a"
        .. " losing fight are all legitimate. Doing nothing is legitimate ONLY if there is genuinely"
        .. " nothing worth doing."
    -- GEMINI AGENT-WAYS #191: state active paid escort charters held by this commander or subordinates
    local ch = (A.EscortAutonomyDuty and T and T.f) and A.EscortAutonomyDuty(T.f) or ""
    return (ch ~= "") and (base .. ch) or base
end
R["auto.outcomes"] = function(T)
    local s = AI_Influence.OutcomeBlock(T.f.outc, T.f.outage, true)   -- build 1035 (#187): it answers in orders
    if s == "" then return nil end
    return s
end
-- #537 SPEC-503 Phase 3: what YOUR FACTION knows, from its own record - you know nothing beyond it
R["auto.known"] = function(T)
    local f = T.f
    if not (f.known and f.known ~= "") then return nil end
    return "\n\nWHAT YOUR FACTION KNOWS (seen by its own ships; older is less certain - you know"
        .. " nothing beyond this): " .. tostring(f.known):sub(1, 900)
end
R["auto.output"] = function(T)
    -- CLAUDE build 1036 (#187 PROMPT-DIET-1): unused order fields may be left out (every field is read with a default)
    return "\n\nReply ONLY with JSON (leave out any order field you do not use):"
        .. '\n{"say":"<one short line for the log>","act":true|false,"orders":[{"verb":"...",'
        .. '"who":"<listed ship ID or omit for yourself>","sector":"<known sector name>","radius":<km>,"target":"<named object>",'
        .. '"disable":true|false,"standoff":<km>,"shape":"<circle|line|v|guard>"}]}'
end
R["auto.verbs"] = function(T)
    return "\n\nVerbs you may use: attack, patrol, hold, escort, move_to, goto_sector, formation, recall. You may NOT buy,"
        .. " resupply, build, or take ships that are not already yours - you command what you have, and spending"
        .. " is your council's decision, never an officer's."
        .. "\n- attack: Engage hostiles in the current or named sector. Leave target empty."
        .. "\n- patrol: Patrol the current or named sector."
        .. "\n- hold: Stay in place, or defend the surrounding area if you give a radius."
        .. "\n- escort: Have a subordinate protect its own commander. Name the subordinate in who and omit target."
        .. "\n- move_to: Fly to a named object such as a station. Put its name in target."
        .. "\n- goto_sector: Fly to a named sector and wait there. To withdraw to another sector, use goto_sector and set sector to its name."
        .. "\n- formation: Set a ship's own wing formation with shape. Use only on a ship that commands subordinates."
        .. "\n- recall: Call the selected ship's own subordinates back to it. Omit who to recall your own wing. Use only on a ship that commands subordinates."
end
R["auto.nothing"] = function(T) return "\nIf you decide to do nothing, set act to false and orders to an empty list." end
-- #745 an AI faction's commander has a confidence and a morale too; under fire it is lower (engine facts)
R["auto.who"] = function(T)
    local f = T.f
    if not (AI_Influence.ConfBlockFor and AI_Influence.ConfTokenOfSeed and f.cmdrseed and f.cmdrseed ~= "") then return nil end
    return "\n\nWHO YOU ARE:" .. AI_Influence.ConfBlockFor(AI_Influence.ConfTokenOfSeed(f.cmdrseed), f.hull, f.hostn, f.fleet)
end

-- id, section (contract 4.5), authority (contract 4.3), in the order the prompt has always been built
local PIECES = {
    { "auto.identity", "B", "engine" }, { "auto.situation", "C", "engine" }, { "auto.duty", "D", "rules" },
    { "auto.outcomes", "F", "history" }, { "auto.known", "F", "observed" }, { "auto.output", "I", "rules" },
    { "auto.verbs", "G", "rules" }, { "auto.nothing", "I", "rules" }, { "auto.who", "E", "ledger" },
}
A.PLANS = A.PLANS or {}
A.PLANS.autonomy = {}
for _, d in ipairs(PIECES) do
    if A.RegisterProvider then
        local ok, err = A.RegisterProvider({ id = d[1], mode = "autonomy", section = d[2], authority = d[3], owner = "aic_mode_auto",
            sig = false, why = "a piece of an AI commander's decision prompt", render = R[d[1]] })
        if not ok then log("REGISTRY " .. tostring(err)) end
    end
    A.PLANS.autonomy[#A.PLANS.autonomy + 1] = { r = d[1] }
end
A.PLANS.autonomy[#A.PLANS.autonomy + 1] = { m = "the request", fn = function(T, sys) return { { role = "system", content = sys } } end }

-- the same pieces in the same order, for a runtime without aic_compiler.lua: the commander is never stopped by the compiler
function A.AutonomyPromptDirect(T)
    local sys = ""
    for _, d in ipairs(PIECES) do
        local x = R[d[1]](T)
        if x then sys = sys .. x end
    end
    return sys
end
function A.AutonomyPrompt(T)
    T.token = T.token or tostring(T.f.cmdid or "")
    T.ctx = T.ctx or { role = "commander", real_facid = tostring(T.f.faction or "") }
    if not (A.CompileDecisionEnvironment and A.PROVIDERS and A.PROVIDERS["auto.identity"]) then
        log("AUTONOMY built without the compiler (aic_compiler.lua not loaded) - the same words, no briefing record")
        return A.AutonomyPromptDirect(T)
    end
    local env = A.CompileDecisionEnvironment({ mode = "autonomy", T = T })
    return (env and env.system) or ""
end

-- GH #121 (2026-10-29): THE ECONOMY STAYS OUT OF THE FIGHT. Live: the autonomy sent ARG Resupply Ship Nomad Vanguard (EXB-655's
-- step 12) to attack in another sector; this save's outcome records hold 317 attack steps, and 29 attack or patrol steps went to
-- resupply ships and miners (21 accepted) - about 9%. form_up has kept the economy out since #351; the fight verbs did not. A step
-- an officer chose himself (the autonomy, a plan review - never the player's own words) that sends a ship the roster tags (miner),
-- (trader) or (supply) to attack, engage, intercept or patrol is dropped; an attack in a sector other than the commander's own is
-- dropped unless a hostile sighting there is in what he knows. Each drop is logged and rides his next turn's outcome record as a
-- REFUSED line, so he knows why. SETTINGS MILITARY > AI FORCES "Supply ships and miners stay out of the fight" (ON; OFF = before).
if A.ECO_STAYOUT == nil then A.ECO_STAYOUT = true end
local FIGHT_VERBS = { attack = true, engage = true, intercept = true, patrol = true, weapons_free = true }
local function norm(s) return (tostring(s or ""):lower():gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")) end
-- pure: orders, the roster line, the commander's sector, what he knows -> kept orders, { refused lines }
function A.DropEconomyAttack(orders, roster, sector, known)
    if A.ECO_STAYOUT == false or type(orders) ~= "table" then return orders, {} end
    local tag, name = {}, {}
    for entry in tostring(roster or ""):gmatch("([^;]+)") do
        local id = entry:match("^%s*(%S+)")
        if id then
            tag[id] = economyRole(entry)
            name[id] = entry:match("^%s*%S+%s+(.-)%s+order=") or id
        end
    end
    local here, kn = norm(sector), norm(known)
    local out, why = {}, {}
    for _, o in ipairs(orders) do
        local v = (type(o) == "table") and tostring(o.verb or ""):lower() or ""
        local w = (type(o) == "table") and tostring(o.who or "") or ""
        local r
        if FIGHT_VERBS[v] and tag[w] then
            r = v .. " to " .. w .. " (" .. tostring(name[w]) .. "): REFUSED - " .. ECO_TAG[tag[w]] .. " stays out of the fight"
        elseif (v == "attack" or v == "engage") and here ~= "" then
            local s = norm(o.sector)
            if s ~= "" and s ~= here and not kn:find(s, 1, true) then
                r = v .. " to " .. ((w ~= "") and w or "?") .. " in " .. tostring(o.sector) .. ": REFUSED - outside his fight in "
                    .. tostring(sector) .. ", and no hostiles are known there"
            end
        end
        if r then why[#why + 1] = r else out[#out + 1] = o end
    end
    return out, why
end
-- the refusals ride his next turn's outcome record (the current set, before " EARLIER: ")
A._ecoRefused = A._ecoRefused or {}
function A.EcoRefusedNote(cmdid, outc)
    local w = A._ecoRefused[tostring(cmdid)]
    if type(w) ~= "table" or #w == 0 then return outc end
    A._ecoRefused[tostring(cmdid)] = nil
    local add, t = table.concat(w, "; "), tostring(outc or "")
    local ei = t:find(" EARLIER: ", 1, true)
    if ei then return t:sub(1, ei - 1) .. "; " .. add .. t:sub(ei) end
    return (t:find("%S") and (t .. "; ") or "") .. add
end

log("aic_mode_auto.lua loaded (" .. #PIECES .. " AI commander decision providers)")
