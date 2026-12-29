-- aic_reinf.lua - #623 COMMANDER REINFORCEMENT REQUESTS (research gate "Commander reinforcement requests after verified
-- fleet losses"; rides on the battle tracker's loss events).
--
-- MD (ai_influence_combat.xml) keeps the truth in the save: one open request per player commander, opened by a REAL
-- loss under him, made good only by a REAL ship of a lost class assigned under him, voided if he is lost. This file
-- mirrors it (re-pushed on load and on /reloadui) and gives the facts to the commander's own prompts - his reports,
-- his plan reviews and his conversation. He decides whether and how to ask the player; code never asks for him and
-- never claims a replacement is coming. The HUD battle tracker shows the shortfall.
-- Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}

local function log(msg)
    if DebugError then DebugError("[AICHAT][REINF] " .. tostring(msg)) end
end

AI_Influence._reinf = AI_Influence._reinf or {}   -- commander idcode -> the open request

local CLS = { { "xl", "XL capital" }, { "l", "L capital" }, { "m", "M" }, { "s", "S fighter" } }

-- pure: the MD wire -> a record (nil when it carries no commander)
function AI_Influence.ReinfParse(param)
    local p = {}
    for pair in tostring(param or ""):gmatch("([^|]+)") do
        local k, v = pair:match("^([^=]+)=(.*)$")
        if k then p[k] = v end
    end
    if not p.cmdr or p.cmdr == "" or not p.why then return nil end
    local function n(v) return math.max(0, math.floor(tonumber(v) or 0)) end
    return { why = p.why, cmdr = p.cmdr, seed = p.seed or "", who = p.who or "", ship = p.ship or "",
             s = n(p.s), m = n(p.m), l = n(p.l), xl = n(p.xl), have = n(p.have), mins = n(p.mins),
             add = p.add or "", names = p.names or "" }
end

-- pure: apply one record to the mirror; returns "open" | "closed" | "void" | nil
function AI_Influence.ReinfApply(state, rec)
    if type(state) ~= "table" or type(rec) ~= "table" then return nil end
    if rec.why == "void" then state[rec.cmdr] = nil return "void" end
    if rec.why == "done" then state[rec.cmdr] = nil return "closed" end
    if rec.s + rec.m + rec.l + rec.xl <= 0 then state[rec.cmdr] = nil return "closed" end
    state[rec.cmdr] = rec
    return "open"
end

-- pure: how many ships a commander is short (0 = no open request)
function AI_Influence.ReinfNeed(state, cmdr)
    local r = type(state) == "table" and state[tostring(cmdr or "")] or nil
    if not r then return 0 end
    return r.s + r.m + r.l + r.xl
end

-- pure: the short list in words ("2 S fighter, 1 M")
function AI_Influence.ReinfWords(r)
    local parts = {}
    for _, c in ipairs(CLS) do
        local k = r and r[c[1]] or 0
        if k > 0 then parts[#parts + 1] = k .. " " .. c[2] end
    end
    return table.concat(parts, ", ")
end

-- pure: the fact the commander reads (empty when he has no open request)
function AI_Influence.ReinfLine(state, seed)
    seed = tostring(seed or "")
    if seed == "" or type(state) ~= "table" then return "" end
    for _, r in pairs(state) do
        if r.seed == seed and AI_Influence.ReinfNeed(state, r.cmdr) > 0 then
            return " YOUR WING IS SHORT (engine facts): over the last " .. r.mins .. " min you lost "
                .. AI_Influence.ReinfWords(r) .. (r.names ~= "" and (" (" .. r.names:sub(1, 160) .. ")") or "")
                .. "; " .. r.have .. " ship(s) remain under you."
                .. (r.add ~= "" and (" Already made good: " .. r.add .. " joined you.") or "")
                .. " Only a real ship assigned under you makes a loss good. You may ask the player for replacements -"
                .. " what you need and why, in your own words - or carry on without them. Never say reinforcements are"
                .. " coming unless a ship has actually been assigned to you."
        end
    end
    return ""
end

function AI_Influence.ReinfLineFor(seed) return AI_Influence.ReinfLine(AI_Influence._reinf, seed) end
function AI_Influence.ReinfNeedFor(cmdr) return AI_Influence.ReinfNeed(AI_Influence._reinf, cmdr) end

-- the commander remembers how it ended (the engine closed it; he did not imagine it)
local function remember(seed, fact)
    seed = tostring(seed or "")
    if seed == "" or not (AI_Influence.LoadCard and AI_Influence.StoreCard) then return end
    local tok = "npc" .. string.gsub(seed, "%-", "m")
    AI_Influence.LoadCard(tok, function(card)
        card = (type(card) == "table") and card or AI_Influence.NewCard()
        if AI_Influence.AddCardFact then AI_Influence.AddCardFact(card, tostring(fact):sub(1, 300), "game_observed", 7, "relationship") end
        AI_Influence.StoreCard(tok, card)
    end)
end

local function onReinf(_, param)
    local rec = AI_Influence.ReinfParse(param)
    if not rec then log("reinf event ignored: " .. tostring(param):sub(1, 120)) return end
    local prev = AI_Influence._reinf[rec.cmdr]
    local st = AI_Influence.ReinfApply(AI_Influence._reinf, rec)
    log("AIC REINF " .. rec.why .. " " .. rec.cmdr .. " -> " .. tostring(st)
        .. (st == "open" and (" short " .. AI_Influence.ReinfWords(rec)) or ""))
    if rec.why == "done" then
        remember(rec.seed, "My wing's losses (" .. ((prev and prev.names ~= "" and prev.names) or rec.names):sub(1, 140)
            .. ") were made good: " .. rec.add .. " was assigned under my command.")
    elseif rec.why == "added" and rec.add ~= "" then
        remember(rec.seed, rec.add .. " was assigned under my command to replace a loss; still short " .. AI_Influence.ReinfWords(rec) .. ".")
    end
end

if RegisterEvent then
    RegisterEvent("AIChat.reinf", onReinf)
end

log("aic_reinf.lua loaded")
