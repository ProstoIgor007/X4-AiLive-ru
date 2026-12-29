-- aic_moments.lua - #695 MOMENTS (Research Gate: "the vanilla player-event catalogue - nine moments to react to"; acceptance:
-- "at least one of the nine events causes an owned NPC to speak in character, with the right parties named, without the
-- player initiating"). Vanilla raises its interactive player-ship moments through aiscript player.interaction; AiLive's
-- additive patch signals MD (md/aic_moments.xml), which hands the engine facts here. The captain reports it to his
-- commander in his own words (the model writes the line, from those facts only) and remembers it.
-- Owned-crew moments only: the two vanilla moments where a FOREIGN actor addresses the player's own ship (a pirate's
-- "drop your cargo", a patrol scanning illegal cargo) belong to faction memory - a later slice.
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][MOMENTS] " .. tostring(m)) end end
local function now() local ok, t = pcall(function() return GetCurTime and GetCurTime() end); return (ok and tonumber(t)) or 0 end

-- what each moment IS, in a crew's words; speak = whether the captain calls it in (docking to trade is routine: memory only)
A.MOMENTS = {
    g_playerownedship_inspected           = { what = "we were stopped and inspected", speak = true },
    g_playerownedship_foundcontraband     = { what = "our scan caught a ship carrying contraband - it dumped the cargo", speak = true },
    g_playerownedship_foundabandonedship  = { what = "we found an abandoned ship, crewless, that could be claimed", speak = true },
    g_playerownedship_foundlockbox        = { what = "we found a lockbox out here", speak = true },
    g_playerownedship_attacking_outofammo = { what = "we are out of ammunition in the middle of an attack", speak = true, urgent = true },
    g_playerownedship_dockedtotrade       = { what = "we docked to trade as ordered", speak = false },
}
A.MOMENTS_CFG = { REPEAT_S = 900, GAP_S = 60, QCAP = 3,
                  MODE = 2 }   -- SETTINGS (aic_tune.lua): captains speak up - 0 OFF, 1 URGENT ONLY, 2 ALL (they remember either way)

function A.MomentParse(param)
    local p = {}
    for pair in tostring(param or ""):gmatch("([^|]+)") do
        local k, v = pair:match("^([^=]+)=(.*)$")
        if k then p[k] = v end
    end
    if not (p.seed and p.seed ~= "" and p.ev) then return nil end
    p.token = "npc" .. p.seed:gsub("%-", "m")
    return p
end

-- pure: the facts a captain is given, and the one thing he is asked to do
function A.MomentPrompt(p, m)
    return "You are " .. tostring(p.who) .. ", commanding the " .. tostring(p.ship) .. " (" .. tostring(p.sid) .. "), one of your"
        .. " commander's own crew. Just now, in " .. tostring(p.sec) .. ": " .. m.what
        .. ((p.party and p.party ~= "") and (" - " .. p.party .. ".") or ".")
        .. " Call it in to your commander over the comm in ONE or TWO sentences, in your own voice"
        .. (m.urgent and ", urgently, and ask for orders" or "") .. ". Use only these facts; do not invent ships, numbers or"
        .. " names. Plain text only, no quotes."
end
-- pure: the floor - a clean line when there is no model or it returns nothing usable
function A.MomentFallback(p, m)
    local s = tostring(p.ship) .. " here - " .. m.what
    if p.party and p.party ~= "" then s = s .. ", " .. p.party end
    return s .. " in " .. tostring(p.sec) .. "." .. (m.urgent and " Requesting orders." or "")
end
-- pure: what he remembers
function A.MomentFact(p, m)
    return "in " .. tostring(p.sec) .. " aboard the " .. tostring(p.ship) .. ", " .. m.what
        .. ((p.party and p.party ~= "") and (" (" .. p.party .. ")") or "")
end
-- pure: may this moment be spoken now? (one per ship and kind per REPEAT_S; one line every GAP_S across the fleet)
function A.MomentDue(seen, p, t, lastAny)
    seen = seen or {}
    local k = tostring(p.sid) .. "|" .. tostring(p.ev)
    if seen[k] and (t - seen[k]) < A.MOMENTS_CFG.REPEAT_S then return false, "repeat" end
    if lastAny and (t - lastAny) < A.MOMENTS_CFG.GAP_S then return false, "gap" end
    return true
end

A._momentSeen = A._momentSeen or {}
function A.MomentArrived(param)
    local p = A.MomentParse(param)
    if not p then return end
    local m = A.MOMENTS[p.ev]
    if not m then log("moment " .. tostring(p.ev) .. " - not one AiLive reacts to") return end
    -- he remembers it either way (the engine's fact)
    if A.WithCard and A.AddCardFact then
        A.WithCard(p.token, function(card) A.AddCardFact(card, A.MomentFact(p, m), "game_observed", 11, "report") end)
    end
    if not m.speak then log("moment " .. p.ev .. " on " .. tostring(p.sid) .. " - remembered, not spoken") return end
    local mode = tonumber(A.MOMENTS_CFG.MODE) or 2
    if mode <= 0 or (mode == 1 and not m.urgent) then log("moment " .. p.ev .. " on " .. tostring(p.sid) .. " - remembered, not spoken (SETTINGS)") return end
    local t = now()
    local ok, why = A.MomentDue(A._momentSeen, p, t, A._momentLast)
    if not ok then log("moment " .. p.ev .. " on " .. tostring(p.sid) .. " - held (" .. why .. ")") return end
    local ticket=A.SendDirect and A.LlmAllow and A.LlmAllow("voices",{what=tostring(p.sid)..":"..p.ev,max_tokens=300}) or {}
    if ticket.held then
        if A.HealthNote then A.HealthNote("social","moments","budget held") end
        log("moment "..p.ev.." - remembered, not spoken (thinking held)");return
    end
    A._momentSeen[tostring(p.sid) .. "|" .. p.ev], A._momentLast = t, t
    local function deliver(line, src)
        line = tostring(line or ""):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", ""):gsub('^"(.*)"$', "%1")
        -- #906 S1 fix (review L8, ruling R7 "change all three"): no usable line of his own (a failure, an empty or JSON answer) is
        -- NO line - MomentFallback's template was sent as him, words he never chose. He remembers the moment (the engine's fact).
        if #line < 8 or line:sub(1, 1) == "{" then
            log("moment " .. p.ev .. " on " .. tostring(p.sid) .. " - remembered, not spoken (no line of his own: " .. tostring(src) .. ")")
            return
        end
        if A.PlainText then line = A.PlainText(line) end
        pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", {
            title = (m.urgent and "URGENT - " or "") .. tostring(p.ship) .. " " .. tostring(p.sid),
            body = line, sender = tostring(p.who), priority = m.urgent and "high" or "normal", cmdid = tostring(p.sid) }) end)
        log("MOMENT SPOKEN (" .. src .. ") " .. p.ev .. " by " .. tostring(p.who) .. " on " .. tostring(p.sid) .. ": " .. line)
    end
    if A.SendDirect then
        A.SendDirect({ { role = "system", content = A.MomentPrompt(p, m) } }, { bg = true, max_tokens = 300, cat = "voices",ticket=ticket }, function(okc, reply, _, err)
            -- #906 S1 refused (he was never asked): no line - the template is not sent in his name (SPEC-906 3.3, R7); he remembers it
            if A.LlmHeld and A.LlmHeld(err) then log("moment " .. p.ev .. " on " .. tostring(p.sid) .. " - remembered, not spoken (refused: " .. tostring(err) .. ")") return end
            deliver(okc and reply or nil, okc and "model" or "fallback")
        end)
    else
        deliver(nil, "fallback")
    end
end

if RegisterEvent then
    RegisterEvent("AIChat.moment", function(_, param) pcall(A.MomentArrived, param) end)
end
log("aic_moments.lua loaded (" .. (function() local n = 0; for _ in pairs(A.MOMENTS) do n = n + 1 end; return n end)() .. " moments)")
