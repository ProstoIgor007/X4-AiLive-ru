-- aic_dicepolicy.lua - CODEX DEC105: consequences of the existing conversation dice.
-- Intent remains the model's; seeded rolls, real authority and crime owners stay where they are.
AI_Influence = AI_Influence or {}
local A = AI_Influence
A.DICE_POLICY = A.DICE_POLICY or { mode = 1 }

function A.DndPolicyMode()
    local m = tonumber(A.DICE_POLICY.mode)
    return (m == 0 or m == 2) and m or 1
end
function A.DndPolicyMemory(intent)
    return intent == "deceive" and A.DndPolicyMode() == 2
end
function A.DndPolicyTier(chance, roll, tiers)
    local old, fail, catastrophe
    for _, t in ipairs(tiers) do
        if not old and chance - roll >= t.min then old = t end
        if t.id == "FAIL" then fail = t end
        if t.id == "CATASTROPHIC" then catastrophe = t end
    end
    if A.DndPolicyMode() ~= 1 or roll <= chance then return old end
    if roll >= 96 then return catastrophe end
    return (old == catastrophe) and fail or old
end
function A.DndPolicyAttempts(intent, card)
    local n
    if A.DndPolicyMemory(intent) then n = card.dnd_lies_ok
    else n = type(card.dnd_att) == "table" and card.dnd_att[intent] end
    return math.max(0, math.floor(tonumber(n) or 0))
end
function A.DndPolicyConsume(card, n)
    n = tonumber(n)
    if not n or n ~= n or n == math.huge or n <= (tonumber(card.dnd_judged_n) or 0) then return false end
    card.dnd_judged_n = n
    return true
end
function A.DndPolicyRecord(card, intent, tier, n)
    if intent ~= "deceive" or (tier ~= "SUCCESS" and tier ~= "EXCEPTIONAL") then return false end
    n = tonumber(n)
    if not n or n ~= n or n == math.huge or n <= (tonumber(card.dnd_lies_n) or 0) then return false end
    card.dnd_lies_ok = math.max(0, math.floor(tonumber(card.dnd_lies_ok) or 0)) + 1
    card.dnd_lies_n = n
    return true
end
function A.DndLieMerit(ctx, card)
    -- Reuse the bounded authority/standing/duty assessment. Unknown claims do
    -- not earn a free plausibility bonus. A denial against witnessed wrongs is
    -- additionally harder, using the same evidence owner as TemperUserNote.
    local base = A.BluffMeritBonus and A.BluffMeritBonus(ctx, card) or 0
    if A.DndPolicyMode() == 0 then return base end
    local read = A.ToneRead and A.ToneRead(ctx and ctx._said)
    if read and read.denial and A.TemperWrongs and #A.TemperWrongs(card, 1) > 0 then base = base - 5 end
    return math.max(-25, math.min(15, base))
end
function A.DndRefusalLabel(check)
    if type(check) == "table" and check.held then
        return string.upper(tostring(check.intent or "approach")) .. " - REFUSED FOR NOW"
    end
end
if DebugError then DebugError("[AICHAT][DICEPOLICY] aic_dicepolicy.lua loaded") end
