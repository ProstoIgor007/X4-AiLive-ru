-- aic_inherit.lua - #809 DOCTRINE INHERITANCE DOWN THE CHAIN OF COMMAND (GH #2 / SPEC-412 enhancement 1).
--
-- A lesson an officer accepted (SPEC-356: argued into it, the dice let it take) is how that officer's command now fights.
-- The officers who report to them in the corps chain (aic_corps: CorpsReportsTo, nearest-occupied-ancestor) receive it as
-- their commander's doctrine - a snapshot with its provenance ("passed down from <name>"), never as something they were
-- argued into themselves. Each officer may still drop it in conversation (UnlearnDoctrine); outcome correlation (#549)
-- tallies it on their own card like any lesson. It goes on down the chain from them (up to CHAIN_DEPTH levels).
-- An officer's own lessons are never pushed out for it: it takes a free slot, or replaces the oldest inherited one.
-- Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(msg)
    if DebugError then DebugError("[AICHAT][INHERIT] " .. tostring(msg)) end
end

A.INHERIT = { CHAIN_DEPTH = 3, MAX = 6 }

-- pure: put an inherited lesson on a card -> true if added
function A.InheritLesson(card, lesson, scope, fromName, day)
    if type(card) ~= "table" then return false end
    lesson = tostring(lesson or "")
    if lesson == "" then return false end
    card.doctrine = (type(card.doctrine) == "table") and card.doctrine or {}
    for _, d in ipairs(card.doctrine) do
        if tostring(d.t):lower() == lesson:lower() then return false end   -- already holds it, own or inherited
    end
    local entry = { t = lesson, s = tostring(scope or "engagement"), d = tonumber(day) or 0, src = "chain", from = tostring(fromName or "your commander") }
    if #card.doctrine < A.INHERIT.MAX then
        card.doctrine[#card.doctrine + 1] = entry
        return true
    end
    for i = #card.doctrine, 1, -1 do   -- full: replace the oldest INHERITED lesson, never one of their own
        if card.doctrine[i].src == "chain" then card.doctrine[i] = entry return true end
    end
    return false
end

-- pure: the officers below a token in the corps chain, nearest first, up to `depth` levels -> { token, ... }
function A.InheritTargets(st, token, depth)
    local out = {}
    if type(st) ~= "table" or type(st.by) ~= "table" or not A.CorpsReportsTo then return out end
    local id = st.by[tostring(token or "")]
    if not id then return out end
    local seen, frontier = { [tostring(token)] = true }, { id }
    for _ = 1, (tonumber(depth) or A.INHERIT.CHAIN_DEPTH) do
        local nxt = {}
        for _, bid in ipairs(frontier) do
            for _, r in ipairs(A.CorpsReportsTo(st, bid)) do
                local t = type(r.occ) == "table" and r.occ.t or nil
                if t and not seen[t] then
                    seen[t] = true
                    out[#out + 1] = t
                    nxt[#nxt + 1] = r.billet
                end
            end
        end
        frontier = nxt
        if #frontier == 0 then break end
    end
    return out
end

-- live: called where a lesson took hold (aic_uix teach path)
function A.DoctrineInherit(token, fromName, lesson, scope)
    if tostring(fromName or "") == "" and type(A._session) == "table" and tostring(A._session.token or "") == tostring(token or "")
        and tostring(A._session.target or "") ~= "" then
        fromName = A._session.target
    end
    if not (A.CorpsEnsure and A.WithCard) then return end
    A.CorpsEnsure(function()
        local targets = A.InheritTargets(A._corps, token, A.INHERIT.CHAIN_DEPTH)
        if #targets == 0 then return end
        local day = (A.GameDay and A.GameDay()) or 0
        for _, t in ipairs(targets) do
            A.WithCard(t, function(c)
                if A.InheritLesson(c, lesson, scope, fromName, day) and A.AddCardFact then
                    A.AddCardFact(c, "[doctrine] My commander " .. tostring(fromName) .. " now holds this, and it binds how we fight: \""
                        .. tostring(lesson):sub(1, 160) .. "\"", "game_observed", 10, "career")
                end
            end)
        end
        log("lesson passed down from " .. tostring(fromName) .. " to " .. #targets .. " officer(s) in the chain: " .. tostring(lesson):sub(1, 100))
    end)
end

-- ---------------------------------------------------------------- #814 THE TEACHING FLOOR (design for the floor model)
-- Live: "make it your standing doctrine: keep the fighters screening the flagship..." -> the officer answered "Sir, I will
-- adopt that as standing doctrine" in PROSE, with no `learned` field - so nothing was rolled, stored or told, and his words
-- promised what the engine never got (1 of 3 real teaching attempts that night). When the commander's line is a doctrine
-- attempt and the reply claims to adopt it, the lesson is the commander's own words and THE SAME persuade roll decides it
-- (#810 tells him if it did not take). A reply that pushes back is never read as acceptance.
local TEACH_ASK = { "doctrine", "make it your", "make that your", "from now on", "as a rule", "standing rule", "standing order to", "i want you to always", "i want you to never" }
local TEACH_YES = { "adopt", "from now on", "standing doctrine", "as doctrine", "our doctrine", "will ensure", "i will always", "i will never",
                    "we will always", "we will never", "make it so", "consider it done", "it will be our", "henceforth" }
-- #199 (build 1047): a refusal is a refusal of the RULE. Live 1046: "I'll note your new doctrine ... though I can't retro-apply it to
-- past actions" was read as a refusal on "i can't" and nothing was decided. Only words that refuse the rule itself count, and a word the
-- commander used himself ("never DECLINE a fight") is his rule echoed back, not a refusal.
local TEACH_NO = { "disagree", "don't agree", "do not agree", "can't agree", "cannot agree", "can't accept", "cannot accept", "won't accept",
                   "will not accept", "won't adopt", "will not adopt", "can't adopt", "cannot adopt", "won't do that", "will not do that",
                   "not convinced", "with respect, no", "decline", "refuse", "not wise", "unwise", "bad idea" }
local RULE_STOP = { a = true, an = true, the = true, mind = true, been = true, so = true, too = true, good = true, nice = true, great = true,
                    glad = true, happy = true, fun = true, easy = true, seen = true, saw = true, had = true, has = true, have = true,
                    was = true, were = true, is = true, are = true, am = true, did = true, got = true, thought = true, knew = true,
                    known = true, heard = true, felt = true, liked = true, loved = true, hated = true, wanted = true, expected = true,
                    imagined = true, wondered = true, supposed = true }
local RANKS = { captain = true, lieutenant = true, commander = true, admiral = true, commodore = true, ensign = true, pilot = true,
                major = true, colonel = true, sergeant = true, officer = true }
local TEACH_INFO_HEAD = { "tell me ", "tell me:", "remind me ", "state your ", "state our ", "state the ", "report ", "explain ",
                          "describe ", "list ", "show me ", "recite ", "review our ", "review your ", "what ", "which ", "how ",
                          "do you ", "have you ", "are you " }
local TEACH_DROP_HEAD = { "drop ", "forget ", "remove ", "delete ", "cancel ", "clear ", "disregard ", "abandon ", "rescind ",
                          "repeal ", "unlearn ", "stop holding ", "stop following " }
local function startsHead(s, list)
    local t = tostring(s or ""):lower():gsub("^%s+", "")
    for _, h in ipairs(list) do if t:sub(1, #h) == h then return true end end
    return false
end
local function hasAny(t, list) for _, w in ipairs(list) do if t:find(w, 1, true) then return true end end return false end
local function refuses(r, p) for _, w in ipairs(TEACH_NO) do if r:find(w, 1, true) and not p:find(w, 1, true) then return true end end return false end
-- #199 live 1046: "Hear me, Lieutenant: always strike the escorts first." names no doctrine word, yet it is the plainest standing rule there
-- is. A clause that opens with "always"/"never" and runs at least three words ("never mind that", "always a pleasure" do not) is an ask.
local function ruleClause(p)
    for _, w in ipairs({ "always", "never" }) do
        local init = 1
        while true do
            local s, e, rest = p:find(w .. "%s+([^%.!?;:]*)", init)
            if not s then break end
            init = e + 1
            local before = p:sub(1, s - 1):gsub("%s+$", "")
            local opens = before == "" or before:sub(-1):match("[%.:;!,%-]") ~= nil
            local first = rest:match("^(%a+)")
            local n = 0
            for _ in rest:gmatch("%a+") do n = n + 1 end
            if opens and first and not RULE_STOP[first] and n >= 3 then return true end
        end
    end
    return false
end
-- pure: -> { accepted = true, lesson, scope, floor = true, backstop = true when the reply only acknowledged it } | nil
function A.TeachFloor(playerText, replyText)
    local p, r = " " .. tostring(playerText or ""):lower() .. " ", " " .. tostring(replyText or ""):lower() .. " "
    if not (hasAny(p, TEACH_ASK) or ruleClause(p)) or refuses(r, p) then return nil end
    -- #199 THE BACKSTOP IS THE DICE. Live 1047: "I've logged your reminder to focus on the escorts first" - an acknowledgement in words no
    -- list held. Chasing the model's phrasing is the patch treadmill; the player made a clear doctrine attempt and was not refused, so the
    -- same persuade roll that judges every teaching decides it. Only a refusal of the rule itself keeps it from the roll.
    if r:match("^%s*$") then return nil end
    local yes = hasAny(r, TEACH_YES)
    local lesson = tostring(playerText or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local headVoc = lesson:match("^(%a+),%s*")
    local bareRaw = (headVoc and RANKS[headVoc:lower()]) and lesson:gsub("^%a+,%s*", "", 1) or lesson
    local colon = lesson:find(":", 1, true)
    if (not colon or colon >= #lesson - 8) and (startsHead(bareRaw, TEACH_INFO_HEAD) or startsHead(bareRaw, TEACH_DROP_HEAD)) then return nil end
    if colon and colon < #lesson - 8 then lesson = lesson:sub(colon + 1) end   -- "make it your doctrine: <the lesson>"
    lesson = lesson:gsub("^%s+", ""):gsub("%s+$", "")
    local voc = lesson:match("^(%a+),%s*")
    if voc and RANKS[voc:lower()] then lesson = lesson:gsub("^%a+,%s*", "", 1) end
    if startsHead(lesson, TEACH_INFO_HEAD) or startsHead(lesson, TEACH_DROP_HEAD) then return nil end
    -- a closing question ("Do you accept that?") is the ask, not the lesson; a pure question has nothing before '?'
    lesson = lesson:gsub("%s*[^%.!?]*%?%s*$", ""):gsub("%s+$", "")
    if #lesson < 8 or lesson:find("?", 1, true) then return nil end
    return { accepted = true, lesson = lesson:sub(1, 240), scope = "engagement", floor = true, backstop = not yes or nil }
end

-- #199 SAY/DO (build 1053): after a lesson fails, the officer's own words still claimed it. Live 1051/1052 (Dal Rana): asked
-- "what doctrine do you hold right now?" he listed five rules; his card held one. The teaching turns and his own "noted" replies
-- sit in the conversation history and outvote the card. A record line on the PLAYER'S line beats history (measured on the
-- captured turn, Player2: 6/6 claimed without it, 6/6 honest with it). It rides only when doctrine is the topic and a lesson
-- did not take - otherwise nothing is added and every other prompt is byte-identical.
local NOT_TAKEN = { '^%[doctrine%] I told the commander I would hold to "(.-)", but', '^%[doctrine%] The commander told me to hold to "(.-)", but' }
local function norm(s) return (tostring(s or ""):lower():gsub("[^%w ]", ""):gsub("%s+", " ")) end   -- digits kept, never cut (review P2 x2)
-- pure: is this line a doctrine attempt (the TeachFloor ask)?
function A.TeachAsked(playerText)
    local p = " " .. tostring(playerText or ""):lower() .. " "
    return hasAny(p, TEACH_ASK) or ruleClause(p)
end
-- pure: the lessons the commander gave that did not take, newest first, minus any later learned for real -> list (at most 3)
function A.DoctrineNotTaken(card)
    if type(card) ~= "table" or type(card.facts) ~= "table" then return {} end
    local held = {}
    for _, d in ipairs(type(card.doctrine) == "table" and card.doctrine or {}) do held[norm(d.t)] = true end
    local out, seen = {}, {}
    for i = #card.facts, 1, -1 do
        local t = type(card.facts[i]) == "table" and tostring(card.facts[i].t or "") or ""
        for _, pat in ipairs(NOT_TAKEN) do
            local l = t:match(pat)
            if l and l ~= "" and not held[norm(l)] and not seen[norm(l)] then
                seen[norm(l)] = true
                out[#out + 1] = l
            end
        end
        if #out >= 3 then break end
    end
    return out
end
-- pure: the record line for the player's line, or ""
function A.DoctrineRecordNote(card, text)
    local said = tostring(text or "")
    local topic = said:lower():find("doctrine", 1, true) or (A.DocAsked and A.DocAsked(said)) or A.TeachAsked(said)
    if not topic then return "" end
    local missed = A.DoctrineNotTaken(card)
    if #missed == 0 then return "" end
    local held = {}
    for _, d in ipairs(type(card.doctrine) == "table" and card.doctrine or {}) do
        if tostring(d.t or "") ~= "" then held[#held + 1] = '"' .. tostring(d.t) .. '"' end
    end
    local q = {}
    for _, l in ipairs(missed) do q[#q + 1] = '"' .. l .. '"' end
    return "\n\n[YOUR DOCTRINE ON RECORD - this outranks anything said earlier in this conversation: of the rules taught to you, you hold "
        .. (#held > 0 and ("only " .. table.concat(held, "; ")) or "none")
        .. ". The commander also told you to hold " .. table.concat(q, ", ")
        .. " - those did not take hold; your old habits won and you do not command by them. If doctrine comes up, say so plainly.]"
end

log("aic_inherit.lua loaded")
