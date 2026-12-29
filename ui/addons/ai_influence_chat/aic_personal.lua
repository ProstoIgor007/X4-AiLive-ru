-- aic_personal.lua - PERSONAL-1 (Ken 2026-11-17: "you should be able to have personal conversations with your officers").
-- Live 699 on the 4B: asked to dinner, an acting commodore answered "I am an officer of the Imperial Navy, not a passenger on a
-- meal run" - an invented service and a refusal. A/B on the live 700 dump (scratch/claude/personal701_ab*.py): with no note the
-- captain stonewalled or threatened his own Commander; with this note on the player's line he answered as a person.
-- The note rides on the PLAYER'S LINE, only when the line is personal and only for the player's own crew, so every pinned
-- prompt stays byte-identical (prompt-text-is-pinned-byte-for-byte). Low bond still gates what an officer OFFERS (aic_uix.lua
-- BOND_GATE); it no longer reads as "refuse your own Commander a word about yourself".
AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][PERSONAL] " .. tostring(m)) end end

A.PERSONAL = A.PERSONAL or {}
-- a phrase anywhere makes the line personal
A.PERSONAL.phrases = { "yourself", "your life", "your past", "your family", "your home", "your childhood", "where are you from",
    "where did you grow up", "grew up", "how are you", "how do you feel", "how are you holding", "how have you been",
    "off duty", "off-duty", "unwind", "free time", "spare time", "your favourite", "your favorite", "are you married",
    "do you have any family", "do you have family", "do you have kids", "do you have children", "do you have a pet",
    "do you have pets", "join me for", "join me in", "have a drink", "grab a drink", "for dinner", "for lunch",
    "for a meal", "for a drink", "before you joined", "before you served", "what do you do for fun", "tell me about you" }
-- a topic word counts when the line also speaks to the officer ("you"/"your") and asks something
-- (no ware or order words: "food", "drink", "miss", "retire" read as trade or combat in "can you buy food?", "did you miss?")
A.PERSONAL.topics = { "family", "wife", "husband", "kids", "children", "son", "daughter", "parents", "mother", "father",
    "mum", "mom", "dad", "brother", "sister", "siblings", "married", "partner", "homeworld", "hometown", "childhood",
    "hobby", "hobbies", "vacation", "holiday", "pet", "pets", "music", "books", "dinner", "lunch", "coffee",
    "afraid", "scared", "dream", "dreams", "friends", "faith", "religion", "birthday" }
-- a line that carries an order is never "only talk": the note says "not giving an order" and must not swallow one
A.PERSONAL.orders = { "attack", "patrol", "dock", "escort", "withdraw", "retreat", "flee", "move", "go", "fly", "follow",
    "mine", "trade", "sell", "buy", "protect", "guard", "hold", "recon", "scout", "explore", "deploy", "form", "intercept",
    "engage", "destroy", "board", "capture", "return", "jump", "transfer", "promote", "appoint", "relieve" }
-- CLAUDE COMPANION-1 (#262 SPEC-PERSONAL-TALK-1, Ken's 12-18 audit): an order word used socially is not an order ("would you
-- like to GO for a drink?", "a friend of MINE", "a BOARD game"), and an invitation to something social is personal talk.
A.PERSONAL.social_uses = { { " go for ", " for " }, { " go out ", " out " }, { " go grab ", " grab " }, { " go get ", " get " },
    { " go have ", " have " }, { " of mine", " of ours" }, { " board game", " table game" }, { " trade stories", " swap stories" } }
A.PERSONAL.invites = { "would you like", "would you care", "care to", "shall we", "let's", "lets ", "want to", "fancy",
    "how about", "join me" }
A.PERSONAL.social = { "drink", "drinks", "beer", "dinner", "lunch", "breakfast", "meal", "coffee", "a bite", "a walk",
    "celebrate", "celebration", "shore leave", "cards" }
A.PERSONAL.note ="\n\n[ABOUT YOU: the Commander is talking with you as a person, not giving an order. Answer as yourself"
    .. " - your life, family, home, tastes, your past - briefly and in your own voice, and accept or decline an invitation the"
    .. " way you would with a commander you serve. You serve in the Commander's own private fleet: never call it a navy, an"
    .. " empire or any faction's forces.]"

local function hasWord(s, w)
    return s:find("%f[%w]" .. w:gsub("(%W)", "%%%1") .. "%f[%W]") ~= nil
end
-- pure: is this line the player talking to the officer as a person?
function A.PersonalLine(text)
    local s = " " .. tostring(text or ""):lower() .. " "
    for _, u in ipairs(A.PERSONAL.social_uses) do s = s:gsub(u[1]:gsub("(%W)", "%%%1"), u[2]) end   -- CLAUDE COMPANION-1 (#262)
    for _, w in ipairs(A.PERSONAL.orders) do if hasWord(s, w) then return false end end
    for _, p in ipairs(A.PERSONAL.phrases) do   -- whole words: "tell me about your ship" is not "tell me about you" (review 1211)
        if s:find(p:gsub("(%W)", "%%%1") .. "%f[%W]") then return true end
    end
    for _, p in ipairs(A.PERSONAL.invites) do                                                       -- CLAUDE COMPANION-1 (#262)
        if s:find(p, 1, true) then
            for _, w in ipairs(A.PERSONAL.social) do if hasWord(s, w) then return true end end
            break
        end
    end
    local you = hasWord(s, "you") or hasWord(s, "your") or hasWord(s, "you're") or hasWord(s, "yours")
    if not (you and s:find("?", 1, true)) then return false end
    for _, w in ipairs(A.PERSONAL.topics) do if hasWord(s, w) then return true end end
    return false
end
-- CLAUDE AUTOBIO-2: a character who does not serve the Commander, asked about themselves (only once they have a life story)
A.PERSONAL.noteOther = "\n\n[ABOUT YOU: the Commander is talking with you as a person, not doing business. Answer as yourself"
    .. " - your life, family, home, tastes, your past - briefly and in your own voice, telling as much as you would tell someone"
    .. " you trust this much. You do not serve the Commander.]"
-- the note for the player's line, or nil: own crew always; anyone else once they have a life story (AUTOBIO-2)
-- CLAUDE #215 (1135): asked about morale, the officer answers from his record, as the comm rail shows it. Live 1134: Cerise
-- Rider (rail: morale 44 strained, confidence 30 unsure, both in her prompt) still said morale was "holding steady" - a fact in
-- a 46 K system prompt loses to the habit of reassuring; on the player's line it is read (facts-that-must-beat-history).
A.PERSONAL.morale = { "morale", "spirits", "holding up", "how are you", "how's the crew", "how is the crew", "how are the crew",
    "crew doing", "crew holding", "the mood", "how do you feel", "how are you feeling" }
function A.MoraleAsked(text)
    local s = " " .. tostring(text or ""):lower() .. " "
    for _, p in ipairs(A.PERSONAL.morale) do if s:find(p, 1, true) then return true end end
    return false
end
-- CLAUDE #215 (1163; live 1162 Brina Gerra, morale shaken: asked only "report. How is the Kirin?" she volunteered "steady
-- morale", then kept to her own word for ten turns although the note rode on the morale question): when morale is poor the
-- state also rides on a report or status line, and an earlier better claim of the officer's own in this talk is named so she
-- corrects it instead of repeating it (her history outweighs any rule - facts-that-must-beat-history)
A.PERSONAL.report = { ", report", "report in", "report.", "status", "sitrep", "how is the ", "how's the ", "how are things",
    "your condition" }
function A.ReportAsked(text)
    local s = " " .. tostring(text or ""):lower() .. " "
    if s:find("^%s*report%f[%A]") then return true end
    for _, p in ipairs(A.PERSONAL.report) do if s:find(p, 1, true) then return true end end
    return false
end
A.PERSONAL.better = { "steady", "solid", "high", "good", "strong", "fine", "excellent", "firm", "unshaken", "intact", "unbroken" }
-- pure: did one of the officer's own earlier lines (msgs = the request's messages; the last is the new player line) call
-- morale one of the better words, not negated?
function A.MoraleOverclaimed(msgs)
    if type(msgs) ~= "table" then return false end
    local n = #msgs
    for i = 1, n - 1 do
        local m = msgs[i]
        if type(m) == "table" and m.role == "assistant" then
            local s = " " .. tostring(m.content or ""):lower()
            local p = s:find("morale", 1, true)
            while p do
                local win = s:sub(math.max(1, p - 40), p + 60)
                for _, w in ipairs(A.PERSONAL.better) do
                    local q = win:find("%f[%a]" .. w .. "%f[%A]")
                    if q and not win:sub(math.max(1, q - 5), q - 1):find("not ", 1, true) then return true end
                end
                p = s:find("morale", p + 6, true)
            end
        end
    end
    return false
end
local function moraleState(ctx, text, msgs)
    if not A.RailConfidence then return nil end
    local asked = A.MoraleAsked(text)
    local report = (not asked) and A.ReportAsked(text)
    local over = (not asked and not report) and A.MoraleOverclaimed(msgs)
    if not (asked or report or over) then return nil end
    local ok, r = pcall(A.RailConfidence, ctx)
    if not (ok and type(r) == "table" and r.word and r.band) then return nil end
    local poor = r.word == "shaken" or r.word == "strained"
    if not asked and not poor then return nil end
    if poor and not over then over = A.MoraleOverclaimed(msgs) end
    return "your morale is " .. tostring(r.word) .. " and your confidence " .. tostring(r.band) .. " (your own record, as your crew sees it)"
        .. ((poor and over) and (". Earlier in this conversation you called morale better than that - it was not; if morale comes up,"
            .. " correct it plainly") or "")
end
A.PERSONAL.moraleRule = " If you speak of your morale or your crew's, say it as it is - never better than this - in your own words, without numbers."

function A.PersonalLineFor(ctx, text, msgs)
    if type(ctx) ~= "table" then return nil end
    local own = A.IsOwnCrew and A.IsOwnCrew(ctx)
    local state = own and moraleState(ctx, text, msgs) or nil
    local personal = A.PersonalLineCore(ctx, text, own)
    if state then
        log("the Commander is asking " .. tostring(ctx.target or "an officer") .. " about morale: " .. state)
        if personal then return personal .. "\n[YOUR STATE: " .. state .. "." .. A.PERSONAL.moraleRule .. "]" end
        return "\n\n[ABOUT YOU - YOUR STATE: " .. state .. "." .. A.PERSONAL.moraleRule .. "]"
    end
    return personal
end
function A.PersonalLineCore(ctx, text, own)
    -- CLAUDE AUTOBIO-1: the character's own life story (aic_autobio.lua) rides with the note, so the answer comes from one life
    local story = A.AutobioFor and A.AutobioText and A.AutobioText(A.AutobioFor(ctx))
    if not own and not story then return nil end
    local about = own and A.LineAbout and A.LineAbout(text, ctx) or nil   -- #278 slice 3: Jev reads any wording; the lists below know only some
    if not A.PersonalLine(text) and not (about and about.them >= 0.6) then return nil end
    log("the Commander is asking " .. tostring(ctx.target or "an officer") .. " about themselves")
    local note = own and A.PERSONAL.note or A.PERSONAL.noteOther
    -- live 793: Dev Erris, asked where he grew up, recited his whole sheet in one breath; tell what was asked, a detail or two
    if story then
        return note .. "\n[YOUR LIFE STORY - answer from it and keep to it. Tell only the part the question asks about, in two or"
            .. " three sentences with one telling detail; never recite the whole story at once: " .. story .. "]"
    end
    return note
end

log("aic_personal.lua loaded")
