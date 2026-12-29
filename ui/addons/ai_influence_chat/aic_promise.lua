-- aic_promise.lua - PROMISE-1 (CLAUDE, GH #202, Ken 2026-12-05 "the mod is built around the 120b model; Jev is a layer on top").
-- An own officer who answers "Aye, setting course now" when NO ship order went out this turn. The reply path's own test
-- (aic_uix.lua SAYDO-HONEST: no orders out, nothing legacy-issued, nothing withheld) decides that no order went out; this file
-- only reads the words. The #577 word checks (UnbackedClaims, UnissuedShipClaim) know the exact phrasings of past live cases;
-- these patterns cover the common ways an officer says a ship action is under way or starts now, for every player. With
-- SETTINGS > JEV on, Jev reads any wording the patterns miss (aic_jev.lua S2). Either way the player gets the same three
-- things the word checks give: a notice, the record under the reply, and the correction the officer remembers.
-- Headless (#202, held-out officer replies with no order behind them): the #577 checks caught 1 of 10 promises, these words 10 of 10,
-- with no false notice on the 14 that promised nothing. tools/promisegate_test.py.
local A = AI_Influence
if not A then return end
local function s(v) return v == nil and "" or tostring(v) end
local function log(m) if DebugError then DebugError("[AICHAT][PROMISE] " .. tostring(m)) end end

-- a ship action under way, or starting now, in the speaker's own words (lower case, whole words; Lua patterns)
A.PROMISE_NOW = {
    "setting course", "plotting a course for", "plotting a course to", "laying in a course",
    "heading for", "heading to", "heading out", "heading home", "heading back", "en route", "under way", "underway",
    "on my way", "on our way", "on its way", "moving to", "moving into", "moving out", "moving in on", "moving up",
    "docking at", "docking with", "docking now", "undocking", "engaging", "intercepting", "opening fire",
    "withdrawing", "retreating", "pulling back", "falling back", "returning to base", "returning to port", "returning home",
    "forming up", "beginning patrol", "beginning the patrol", "beginning a patrol", "starting patrol", "starting the patrol",
    "jumping to", "jumping for", "jumps for", "launching fighters", "launching the fighters", "launching our fighters",
    "launching drones", "launching the drones", "launching interceptors", "deploying the satellite", "deploying a satellite",
    "selling the", "selling our", "buying %d", "scouting",
}
-- "I'll / we will ..." with a ship verb, now
A.PROMISE_WILL = { "take us", "fly", "head", "move", "dock", "engage", "attack", "intercept", "sell", "buy", "patrol",
    "scout", "deploy", "return", "withdraw", "jump", "launch", "escort", "follow", "set course", "plot a course" }
-- a sentence with any of these is a condition, a refusal, a possibility, a question or a report - never a claim
A.PROMISE_GUARD = { "if", "once", "when", "until", "unless", "after", "before", "whether", "as soon as", "would", "could",
    "should", "might", "may", "can", "cannot", "not", "never", "no", "as ordered", "as you ordered", "you ordered", "still",
    "shall", "want me", "do you", "ready to", "standing by", "awaiting", "wait for", "waiting for", "confirm", "whenever", "anytime",
    "any time", "the moment" }
-- an -ing action at the head of its clause followed by one of these is the subject of the sentence, not a deed:
-- "docking at the wharf costs 500 credits", "heading for the gate was the right call"
A.PROMISE_GERUND_VERB = { "is", "was", "were", "are", "takes", "took", "costs", "cost", "means", "meant", "seems", "seemed",
    "would", "will be", "has been", "had been", "requires", "needs", "makes", "made", "sounds", "beats" }

local function norm(t)
    return " " .. s(t):lower():gsub("\226\128\153", "'"):gsub("%f[%a]i'll%f[%A]", "i will"):gsub("%f[%a]we'll%f[%A]", "we will")
        :gsub("%f[%a]she'll%f[%A]", "she will"):gsub("%f[%a]he'll%f[%A]", "he will"):gsub("%f[%a]it'll%f[%A]", "it will")
        :gsub("n't%f[%A]", " not"):gsub("%s+", " ") .. " "
end
local function guarded(sent)
    for _, g in ipairs(A.PROMISE_GUARD) do
        if sent:find("%f[%a]" .. g .. "%f[%A]") then return true end
    end
    return false
end
-- the words before the action, within its clause: nothing (or a greeting), or the speaker himself, his ship or his fleet -
-- never a third party ("pirates are moving into the sector", "the station is selling the hull parts")
A.PROMISE_FILLER = { "aye", "aye aye", "yes", "understood", "right", "copy", "acknowledged", "very well", "of course", "sir",
    "commander", "captain", "admiral", "now", "and", "then", "so", "ok", "okay", "roger" }
A.PROMISE_SUBJECT = { "i am", "i'm", "we are", "we're", "we", "i", "my ship is", "our ship is", "the ship is", "the fleet is",
    "my squadron is", "the squadron is", "she is", "she's", "my fighter is", "my wing is", "the wing is", "my ship", "the fleet" }
local function ownSubject(prefix)
    local clause = prefix:match("([^,%-:]*)$") or prefix
    clause = " " .. clause:gsub("^%s+", ""):gsub("%s+$", "") .. " "
    local changed = true
    while changed do
        changed = false
        for _, f in ipairs(A.PROMISE_FILLER) do
            local c2 = clause:gsub("^ " .. f .. "%f[%A]", "")
            if c2 ~= clause then clause, changed = " " .. c2:gsub("^%s+", ""), true end
        end
    end
    clause = clause:gsub("^%s+", ""):gsub("%s+$", "")
    for _ = 1, 3 do   -- "my ship is already", "we are now"
        clause = clause:gsub("%s+already$", ""):gsub("%s+now$", ""):gsub("%s+currently$", ""):gsub("%s+just$", ""):gsub("%s+all$", "")
    end
    if clause == "" then return true end
    for _, sub in ipairs(A.PROMISE_SUBJECT) do
        if clause == sub or clause:sub(-(#sub + 1)) == " " .. sub then
            local before = clause:sub(1, #clause - #sub):gsub("%s+$", "")
            if before == "" or before:match("%f[%a]and$") then return true end
        end
    end
    return false
end
local function gerundSubject(sent, at, e)
    local head = sent:sub(1, at - 1):match("([^,%-:]*)$") or ""
    if head:find("%a") and not head:find("^%s*aye") and not head:find("^%s*yes") then
        -- with a subject before it ("we're heading ...") the -ing word is the verb, not the subject
        local f = head:gsub("^%s+", ""):gsub("%s+$", "")
        for _, w in ipairs(A.PROMISE_FILLER) do if f == w then f = "" break end end
        if f ~= "" then return false end
    end
    if not sent:sub(at, e):match("^%a+ing") then return false end
    local rest = sent:sub(e + 1):match("^[^,%-:]*") or ""
    for _, v in ipairs(A.PROMISE_GERUND_VERB) do
        if rest:find("%f[%a]" .. v .. "%f[%A]") then return true end
    end
    return false
end
-- (reply) -> the sentence that claims a ship action now | nil. Pure.
function A.PromiseWords(reply)
    local text = norm(reply)
    for sent, stop in text:gmatch("([^%.!?;]+)([%.!?;]?)") do
        if stop ~= "?" and sent:find("%a") and not guarded(sent) then
            for _, p in ipairs(A.PROMISE_NOW) do
                local at, e = sent:find("%f[%a]" .. p .. "%f[%A]")
                if not at and p:sub(-2) == "%d" then at, e = sent:find("%f[%a]" .. p) end
                if at and ownSubject(sent:sub(1, at - 1)) and not gerundSubject(sent, at, e) then
                    return (sent:gsub("^%s+", ""):gsub("%s+$", ""))
                end
            end
            for _, v in ipairs(A.PROMISE_WILL) do
                if sent:find("%f[%a]i will " .. v .. "%f[%A]") or sent:find("%f[%a]we will " .. v .. "%f[%A]") then
                    return (sent:gsub("^%s+", ""):gsub("%s+$", ""))
                end
            end
        end
    end
    return nil
end

-- ---------------------------------------------------------------- the record (shared with Jev's check, aic_jev.lua S2)
local function plainLow(t) return (s(t):lower():gsub("[^%w]+", " "):gsub("^%s+", ""):gsub("%s+$", "")) end
-- is this reply the one on screen? true / false (another reply is the latest: rewritten, or not drawn yet) / nil (chat closed)
function A.PromiseShown(name, reply)
    local tmg = rawget(_G, "X4_Terminal_Menu")
    if not (tmg and tmg.currentContext and s(tmg.currentContext.target) == s(name)) then return nil end
    local want = plainLow(reply):sub(1, 40)
    local h = tmg.history or {}
    for i = #h, math.max(1, #h - 4), -1 do
        local e = h[i]
        if type(e) == "table" and e.role == "assistant" and not e.err then
            return want ~= "" and plainLow(e.text):find(want, 1, true) ~= nil
        end
    end
    return false
end
function A.PromiseRow(text)
    local tmg = rawget(_G, "X4_Terminal_Menu")
    if not tmg then return end
    tmg.history = tmg.history or {}
    table.insert(tmg.history, { role = "assistant", err = true, text = text })
    if tmg.active and tmg.display then pcall(tmg.display) end
    local cm = rawget(_G, "AIC_Comm_Menu")
    if cm and cm.active and cm.refresh then pcall(cm.refresh) end
end
-- the same three things the #577 word checks do: a notice, the record under his reply (row), and the correction he remembers.
-- by = "words" | "jev" (the log says which check saw it)
function A.PromiseNote(ctx, card, reply, row, by)
    local name = s(ctx and (ctx.target_name or ctx.name or ctx.target))
    if name == "" then name = "the officer" end
    local said = s(reply):gsub("%s+", " ")
    if #said > 110 then said = said:sub(1, 107):gsub("%s+%S*$", "") .. "..." end
    local nd = "Not done: " .. name .. ' said "' .. said .. '" - no such order was issued.'
    log("SAYDO UNBACKED (" .. s(by) .. ") " .. name .. ": " .. said:sub(1, 60) .. " - no order backs it; the player is told, the officer remembers")
    pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification", message = nd }) end)
    if row then A.PromiseRow("[" .. nd .. "]") end
    if card and A.AddCardFact then
        pcall(A.AddCardFact, card, '[corrected] I said "' .. said .. '" but I issued no order for it - it did NOT happen. I must not claim it again; I correct it.',
            "game_observed", 9, "receipt")
    end
    return nd
end
-- (ctx, card, the Commander's line, the officer's reply) -> true when the words claim a ship action. Called by the reply path only
-- when no ship order went out (aic_uix.lua SAYDO-HONEST), before his reply is drawn: the record waits for the next poll and is
-- written only if the reply on screen is the one read here (a later rewrite took the claim back); with his chat closed the notice
-- and the correction still land.
function A.PromiseCheck(ctx, card, text, reply)
    if s(reply) == "" or not (A.ShipOrderSpeaker and A.ShipOrderSpeaker(ctx)) then return false end
    if type(card) == "table" and card._confirmedNow then return false end   -- a held order he confirmed this turn went out
    local said = A.PromiseWords(reply)
    if not said then return false end
    local name = s(ctx.target)
    local function settle()
        local shown = A.PromiseShown(name, reply)
        if shown == true then A.PromiseNote(ctx, card, reply, true, "words")
        elseif shown == nil then A.PromiseNote(ctx, card, reply, false, "words") end
        return false
    end
    if A.ChannelRecordLater then A.ChannelRecordLater("", settle) else settle() end
    return true
end

log("aic_promise.lua loaded")
