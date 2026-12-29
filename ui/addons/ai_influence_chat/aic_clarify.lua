-- aic_clarify.lua - SPEC-370 RULE 5: AMBIGUITY IS LOGGED EVEN WHEN NOT ASKED ABOUT (#560, GH #9).
--
-- SPEC-370: "Any threshold set before the first grid result is a guess wearing a number." The first voiceharness grid
-- (2026-10-22, gpt-oss-120b, the floor model) scored 90/100: 5 wrong-verb, 4 say/do gaps, 1 bad JSON, with no
-- register failing on wrong-verb in a pattern - so no clarification question is justified by data yet. What the
-- spec DOES require first is measurement: every dispatched order set is checked against the concrete, checkable
-- conditions, and each hit is logged as `AIC AMBIGUOUS <why>` - the rate the thresholds will be tuned against.
-- Nothing here changes what is dispatched. (The destructive row is already a real confirmation: aic_confirm.lua.)
-- Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}

local function log(msg)
    if DebugError then DebugError("[AICHAT][CLARIFY] " .. tostring(msg)) end
end

-- the tunables, provisional until the AMBIGUOUS rate says otherwise (CONFIG-LEDGER)
AI_Influence.CLARIFY = { VAGUE_FLEET = 10, FANOUT = 8 }

-- "several, you decide" words: a count the player did not give (ExtractHints turns them into a number - #341/#352)
local VAGUE = { few = true, couple = true, several = true, some = true, group = true, bunch = true, handful = true,
                pack = true, squadron = true, wing = true, flight = true, screen = true }
local SHIP = { fighter = true, fighters = true, ship = true, ships = true, corvette = true, corvettes = true,
               frigate = true, frigates = true, destroyer = true, destroyers = true, escort = true, escorts = true,
               miner = true, miners = true, trader = true, traders = true, scouts = true, scout = true,
               gunboats = true, interceptors = true, cruisers = true, carriers = true, birds = true }
local COMBAT = { attack = true, escort = true, patrol = true, police = true, guard = true, protect = true }

-- pure: the reasons this order set is ambiguous, from the player's words, what was built, and the fleet he commands.
--   text      the player's line
--   payload   the built order set (n, v<i> = verb)
--   fleet     how many ships the speaker commands
function AI_Influence.AmbiguityReasons(text, payload, fleet)
    local C = AI_Influence.CLARIFY
    local out = {}
    fleet = tonumber(fleet) or 0
    local words = {}
    for w in (" " .. tostring(text or ""):lower() .. " "):gmatch("[%w]+") do words[#words + 1] = w end
    -- 1) a VAGUE QUANTITY near a ship noun, against a fleet big enough that the guess matters
    if fleet >= C.VAGUE_FLEET then
        for k = 1, #words do
            if SHIP[words[k]] then
                for back = 1, 3 do
                    local w = words[k - back]
                    if w and VAGUE[w] then
                        out[#out + 1] = "vague quantity '" .. w .. " " .. words[k] .. "' against a fleet of " .. fleet
                        break
                    end
                end
            end
            if #out > 0 then break end
        end
    end
    -- 2) a COMBAT order fanned out to more ships than the threshold
    local n, combat = tonumber(type(payload) == "table" and payload.n or 0) or 0, 0
    for i = 1, n do
        if COMBAT[tostring(payload["v" .. i] or "")] then combat = combat + 1 end
    end
    if combat >= C.FANOUT then
        out[#out + 1] = "a combat order fanned out to " .. combat .. " ships (threshold " .. C.FANOUT .. ")"
    end
    return out
end

-- the dispatch-site hook (aic_uix, beside ConfirmGate): log, never change anything
function AI_Influence.AmbiguityLog(text, payload, ctx)
    ctx = (type(ctx) == "table") and ctx or {}
    local fleet = tonumber(ctx.fleetcmd) or tonumber(ctx.fleet) or 0
    local why = AI_Influence.AmbiguityReasons(text, payload, fleet)
    for _, w in ipairs(why) do
        log("AIC AMBIGUOUS " .. w .. " - " .. tostring(ctx.target or "?") .. " (dispatched as built; measuring, not asking)")
    end
    return #why
end

log("aic_clarify.lua loaded")
