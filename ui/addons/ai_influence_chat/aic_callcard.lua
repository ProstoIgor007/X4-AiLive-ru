-- aic_callcard.lua - UI-29 INCOMING, slice 1: an officer's call on the flight notices (the approved "AiLive UI - Every Screen"
-- canvas, Incoming board, THE CALL - Ken 2026-11-03, UI-CANVAS-5). Pure: it reads the backend's read-only call line and returns
-- notice rows for the stack (aic_hudnotices.lua, drawn by aic_hudstrip.lua) - the ringing call on top, then who waits to call.
--   AI_Influence._callLine (Codex, aic_officer_calls.lua) = { ringing = call | nil, waiting = { call, ... } }
--   call = { id, seed, who, post, title, kind = "officer", urgent, since = GetCurTime() when it began to ring, wait = seconds }
-- It rings, it does not barge in: the game shows the caller's face on the monitor and nothing opens until the player answers.
-- Keys (aic_keys.lua): the hail key answers a ringing call; "Send a caller away" lets them leave word. Both carry { id, seed }.
-- Who reads it: the flight notice stack. Settings: MILITARY > ORDERS "Officers report by" (INCOMING CALL rings), OTHER > COMMS
-- "A caller waits" (c_callWait, the backend's), OTHER > INTERFACE "Flight notices" (the card is part of the stack), KEYS.
-- ASCII only in every literal (#422).
AI_Influence = AI_Influence or {}
local A = AI_Influence

local function s(x) return tostring(x == nil and "" or x) end

-- pure: seconds -> "m:ss" (never negative: a call past its wait is leaving word now)
function A.CallLeft(sec)
    sec = math.max(0, math.floor(tonumber(sec) or 0))
    return string.format("%d:%02d", math.floor(sec / 60), sec % 60)
end

-- pure: who is calling, in one line - "Lieutenant Commander Danielle Sato - Task Group 1A Element 1"
local function caller(c)
    local who = s(c.who) ~= "" and s(c.who) or "An officer"
    return who .. ((s(c.post) ~= "") and (" - " .. s(c.post)) or "")
end

-- pure: a call the card can show - it names someone and has an id the keys can answer
local function shown(c) return type(c) == "table" and s(c.id) ~= "" and s(c.seed) ~= "" end

-- pure: the call line + now (GetCurTime) + the key texts { answer, away } -> notice rows { verb, col, t, title, text, call }
function A.CallCardNotices(line, now, keys)
    if type(line) ~= "table" then return {} end
    keys = type(keys) == "table" and keys or {}
    now = tonumber(now) or 0
    local out = {}
    local r = line.ringing
    if shown(r) then
        local left = (tonumber(r.since) or now) + (tonumber(r.wait) or 0) - now
        local how = {}
        if s(keys.answer) ~= "" then how[#how + 1] = s(keys.answer) .. " answer" end
        if s(keys.away) ~= "" then how[#how + 1] = s(keys.away) .. " not now" end
        out[#out + 1] = { verb = (r.urgent == true) and "INCOMING CALL - URGENT" or "INCOMING CALL", col = "warn", t = math.huge, call = true,
            title = caller(r),
            text = ((s(r.title) ~= "") and (s(r.title) .. ". ") or "") .. A.CallLeft(left) .. " before they leave word"
                .. ((#how > 0) and (" - " .. table.concat(how, ", ")) or "") .. "." }
    end
    local w = {}
    for _, c in ipairs(type(line.waiting) == "table" and line.waiting or {}) do if shown(c) then w[#w + 1] = c end end
    if #w > 0 then
        local c = w[1]
        out[#out + 1] = { verb = "WAITING TO CALL", col = "label", t = math.huge - 1, call = true,
            title = caller(c) .. ((#w > 1) and (" - and " .. (#w - 1) .. " more") or ""),
            text = ((s(c.title) ~= "") and (s(c.title) .. ". ") or "") .. (shown(r) and "They call when this one ends." or "They call when the line is free.") }
    end
    return out
end

-- pure: the call the keys act on - the ringing one, or nil. -> { id, seed } (what call_answer / call_decline carry)
function A.CallRinging(line)
    local r = type(line) == "table" and line.ringing or nil
    if not shown(r) then return nil end
    return { id = s(r.id), seed = s(r.seed) }
end

-- pure: the notice stack with the call rows on top, capped at `max` (the call is never the row that falls off)
function A.CallOnTop(calls, stack, max)
    local out = {}
    for _, c in ipairs(calls or {}) do out[#out + 1] = c end
    for _, n in ipairs(stack or {}) do out[#out + 1] = n end
    max = tonumber(max) or #out
    while #out > max and #out > #(calls or {}) do table.remove(out) end
    return out
end

if DebugError then DebugError("[AICHAT][CALL] aic_callcard.lua loaded") end
