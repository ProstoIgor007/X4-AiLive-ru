-- aic_romance.lua - COURT AND MARRY ONE OF YOUR PEOPLE (SPEC-ROMANCE-1, GitHub #274, ledger #275; Claude)
--
-- Ken 2026-12-19: "Can we find a way to be able to espouse NPCs and have romantic relationships with them, people do want this."
-- Ken 2026-12-19, of build 1199: "Did all you have to do was ask her to be yours or did you have to gain her trust and influence
-- her emotions" - and: "we need different levels of a romantic relationship status as well".
--   FEELING  what one of the commander's people feels for them is a kept thing (0..100) that only grows from what happens
--            between them: a line that truly warms them (they say so themselves, "felt" in the reply; a few a day count), and
--            never further than how well they know each other (the bond: talks had, deeds done together). A line that puts
--            them off cools it. It never fades with time. It shows in how they speak - nothing, noticing, fond, taken, in love.
--   LADDER   courting -> beloved -> betrothed -> spouse. Each step is asked for in conversation and needs the one before it
--            and more feeling; a step too far, or too soon, is answered "not yet" in their own words.
--   ANSWER   one seeded roll per ask (a reload replays it). Their answer stands until more has grown between them: asking
--            again changes nothing. Family is never asked this way.
--   MARRIED  (Ken 2026-12-19) one marriage. Only a marriage is known to the crew. A married commander who approaches someone
--            else hears of it: most decline for that reason; a few do not care (their nature); someone already taken with the
--            commander says it troubles them and overlooks it. Nobody marries or is betrothed to a married commander.
--   WHO      (Ken 2026-12-19) every person is drawn either to the other sex or to their own - most to the other - and it is
--            never shown: the commander finds out by talking. Someone not drawn to the commander's sex says so and declines.
--   SAID     the answer and the feeling ride on the commander's own line, so the person plays them in their own voice. No
--            persuasion roll is made on a line their heart answers.
--   DONE     a yes is recorded as what they are to the commander (aic_companion.lua) and kept as a memory of theirs; at the
--            wedding their vow is kept in their own words. A no is remembered too.
--   TRUTH    it moves no credits, cargo, ships, orders, skills or rolls. Feeling and words only: never explicit.
--   SAVED    feeling and asks are kept with the companion record (store aic_companions, field rom).
--   SETTINGS SOCIAL > CONVERSATION "Romance" (s_romance -> A.ROMANCE.mode): talk* = only by asking; both = asking, or chosen on
--            their file; off = no romance. "People have their own preferences" (s_romancePref -> A.ROMANCE.pref) ON*.
--            "Courtship pace" (s_romancePace -> A.ROMANCE.pace) slow / normal* / fast.
--            "Word gets around" (s_romanceWord -> A.ROMANCE.word) ON*: a spouse or betrothed can hear of someone else.
--            "Partners can leave you" (s_romanceLeave -> A.ROMANCE.leave) ON*: hurt enough, and warned once, they end it.
-- Gate: tools/romancegate_test.py. ASCII only.
local A = AI_Influence
if not A then return end
local function log(m) if DebugError then DebugError("[AICHAT][ROMANCE] " .. tostring(m)) end end
local function s(x) return (x == nil) and "" or tostring(x) end
local function clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end; return v end

A.ROMANCE = A.ROMANCE or {}
if A.ROMANCE.mode == nil then A.ROMANCE.mode = "talk" end
if A.ROMANCE.pref == nil then A.ROMANCE.pref = true end
if A.ROMANCE.pace == nil then A.ROMANCE.pace = "normal" end
A.ROMANCE.PACE = { slow = 0.5, normal = 1, fast = 2 }
A.ROMANCE.same = 8       -- of every hundred people, how many are drawn to their own sex
A.ROMANCE.careless = 20  -- of every hundred, how many do not care that the commander is married
A.ROMANCE.wait = 15      -- a roll missed by this much or less is "not yet"
A.ROMANCE.step = 3       -- a line that warms them (1211: was 4)
A.ROMANCE.loved = 7      -- a line that gives them the very thing that makes them feel loved
A.ROMANCE.cool = 5       -- a line that puts them off
A.ROMANCE.wound = 20     -- 1224: a betrayal or a cruelty from the one they are with
A.ROMANCE.daily = 2      -- warming lines that count in one service day
A.ROMANCE.coolDaily = 3  -- cooling lines that count in one service day
A.ROMANCE.grow = 5       -- how much more must grow before the same ask is a new question
A.ROMANCE.CEIL = { [0] = 14, [1] = 45, [2] = 70, [3] = 90, [4] = 100 }   -- the most they can feel, by how well they know the commander
A.ROMANCE.ORDER = { court = 1, together = 2, marry = 3, wed = 4 }
A.ROMANCE.ROLE_OF = { court = "courting", together = "beloved", marry = "betrothed", wed = "spouse" }
A.ROMANCE.NEXT = { courting = "together", beloved = "marry", betrothed = "wed" }   -- what may be asked of someone who is this
A.ROMANCE.NEED = { court = 40, together = 60, marry = 80, wed = 70 }
A.ROMANCE.SLOPE = { court = 2, together = 2, marry = 2.5 }
A.ROMANCE.FLOOR = { courting = 40, beloved = 60, betrothed = 80, spouse = 85 }    -- named so: they feel at least this
A.ROMANCE.KEEP = { courting = 59, beloved = 79, betrothed = 100, spouse = 100 }  -- being so, they may feel up to this
-- 1211 (Ken 2026-12-22): marriage is worked toward. The commander gets to know them, finds out what makes THEM feel loved and
-- gives them that, over a long time; then asks - and they decide. What a step needs beside the feeling:
--   know  = how many different kinds of thing about themselves they have told the commander
--   days  = service days the two of them talked on since the last step (waiting or fast-forwarding earns none), by the pace
--   loved = how often the commander gave them what makes them feel loved
--   trust = the trust tier (0..3)
A.ROMANCE.ASKS_FOR = { court = { know = 1 }, together = { know = 3, days = 5, loved = 2, trust = 1 },
    marry = { know = 6, days = 15, loved = 6, trust = 2 }, wed = { days = 1 } }
A.ROMANCE.TOPICS = { "family", "home", "past", "fear", "dream", "taste", "faith", "work", "love" }
-- what makes them feel loved: one of five, theirs for good, from their token; never logged and never shown - they say it when asked
A.ROMANCE.LANGS = { "words", "time", "help", "thought", "closeness" }
A.ROMANCE.LANGTXT = {
    words = "being told, plainly and sincerely, what you mean to someone",
    time = "someone's undivided time - being asked how you are and truly listened to",
    help = "someone taking a burden off you or standing beside you when it counts, rather than saying they would",
    thought = "small thoughtful things - that someone remembers what you like, what day it is, what you once said in passing",
    closeness = "simple closeness - a hand held, sitting shoulder to shoulder, being held",
}
A.ROMANCE.LACKTXT = {
    know = "The commander hardly knows you: say that kindly, and name something about yourself they have never asked",
    days = "Too little time has passed for a step like that: say you want to take it slowly, and that they may ask again",
    loved = "Something is still missing, and you can feel what it is - %s: say so honestly, in your own way",
    trust = "You do not trust them enough for that yet: say so honestly, and what would earn it",
}
-- pure: fixed for a person for good -> "words" | "time" | "help" | "thought" | "closeness"
function A.RomanceLanguage(tok)
    local r = (A.Roll100 and A.Roll100("loved|" .. s(tok))) or 1
    return A.ROMANCE.LANGS[math.min(5, math.floor((r - 1) / 20) + 1)]
end
-- pure: what is still missing for this step -> "know" | "days" | "loved" | "trust" | nil. mine = their record, tier = trust tier
function A.RomanceLack(ask, mine, tier)
    local n = A.ROMANCE.ASKS_FOR[s(ask)]
    if not n then return nil end
    mine = type(mine) == "table" and mine or {}
    local known = 0
    for _ in pairs(type(mine.kn) == "table" and mine.kn or {}) do known = known + 1 end
    if known < (n.know or 0) then return "know" end
    if (tonumber(tier) or 0) < (n.trust or 0) then return "trust" end
    if (tonumber(mine.lv) or 0) < (n.loved or 0) then return "loved" end
    if (tonumber(mine.td) or 0) < math.ceil((n.days or 0) / A.RomancePace()) then return "days" end
    return nil
end
function A.RomanceMode()
    local m = s(A.ROMANCE.mode)
    return (m == "both" or m == "off") and m or "talk"
end
function A.RomancePace() return A.ROMANCE.PACE[s(A.ROMANCE.pace)] or 1 end

-- ---------------------------------------------------------------- who they are drawn to (never shown to the player)
-- pure: fixed for a person for good, from their token -> "other" | "same"
function A.RomancePref(tok)
    local r = (A.Roll100 and A.Roll100("drawn|" .. s(tok))) or 100   -- the add-on's one seeded 1..100 (tools/dicegate_test.py)
    return (r <= (tonumber(A.ROMANCE.same) or 8)) and "same" or "other"
end
-- pure: npcF / cmdrF = true | false | nil (not known) -> drawn to the commander?, "men" | "women" they are drawn to
-- 1207 (live, Ken): Ty, a man written down as the commander's husband, had drawn "women". Someone who IS the commander's partner is
-- drawn to the commander: what their file makes them outranks the roll, or the two contradict each other.
function A.RomanceDrawn(tok, npcF, cmdrF, role)
    if A.ROMANCE.pref == false or npcF == nil or cmdrF == nil then return true, nil end
    if A.RomanceRole(s(role)) then return true, cmdrF and "women" or "men" end
    local wantsF = (A.RomancePref(tok) == "same") == npcF
    return wantsF == cmdrF, wantsF and "women" or "men"
end
-- live: the commander's sex, from the engine (true = a woman) | nil
function A.RomanceCmdrFemale()
    if A.ROMANCE._cf ~= nil then return A.ROMANCE._cf end
    local ok, v = pcall(function()
        local ffi = require("ffi")
        return GetComponentData(ConvertStringTo64Bit(tostring(ffi.C.GetPlayerID())), "isfemale")
    end)
    if ok and type(v) == "boolean" then A.ROMANCE._cf = v; return v end
    return nil
end
local function female(v)
    if v == nil or v == "" then return nil end
    return v == true or v == 1 or v == "1" or v == "true"
end
-- the relationships this governs on a person's file (aic_companion.lua asks before offering or setting them)
function A.RomanceRole(id) return id == "courting" or id == "beloved" or id == "betrothed" or id == "spouse" end

-- ---------------------------------------------------------------- a married commander (Ken 2026-12-19)
-- pure: how this person takes the commander being married to someone else -> "careless" | "overlook" | "minds"
-- traits = their traits on file (aic_companion.lua), stage = what they feel (0..4)
A.ROMANCE.FREE = { Irreverent = true, Restless = true, Bold = true }
A.ROMANCE.STRICT = { Devout = true, Loyal = true, Earnest = true }
function A.RomanceScruple(tok, traits, stage)
    local free, strict = false, false
    if type(traits) == "table" then
        for i = 1, 3 do
            local t = traits[i]
            if t and A.ROMANCE.FREE[t] then free = true end
            if t and A.ROMANCE.STRICT[t] then strict = true end
        end
    end
    if strict then return "minds" end
    if free or ((A.Roll100 and A.Roll100("scruple|" .. s(tok))) or 100) <= (tonumber(A.ROMANCE.careless) or 20) then return "careless" end
    if (tonumber(stage) or 0) >= 3 then return "overlook" end
    return "minds"
end

-- ---------------------------------------------------------------- pure: is this line an ask?
-- -> "wed" | "marry" | "together" | "court" (said plainly) | "maybe" (talk of the heart: the person says whether it was an ask) | nil
A.ROMANCE.WED = { "hold the wedding", "hold our wedding", "have the wedding", "have our wedding", "be wed", "get married today",
    "get married now", "marry me now", "marry me today", "marry you now", "marry you today", "say our vows", "exchange vows",
    "exchange our vows", "let us marry", "let's get married", "lets get married", "let us be married",
    -- live 1223: "This is our wedding. Say your vow to me" got a whole vow from someone who was not even betrothed, and no record.
    -- Only words that hold it now: "when is our wedding?" and "I dream of our wedding" are not this.
    "this is our wedding", "this is the wedding", "say your vow", "speak your vow", "give me your vow", "make your vow", "say the vow", "speak the vow",
    "take you as my wife", "take you as my husband", "take you to be my", "take me as your husband", "take me as your wife",
    "pronounce us", "declare us married", "make it official now" }
A.ROMANCE.MARRY = { "marry me", "marry you", "be my wife", "be my husband", "be my spouse", "be my bride", "be my groom",
    "become my wife", "become my husband", "become my spouse", "my hand in marriage", "your hand in marriage" }
A.ROMANCE.TOGETHER = { "be mine", "be my beloved", "be my partner", "be my lover", "be my love", "be my girlfriend", "be my boyfriend",
    "be my sweetheart", "be yours", "be together", "be with you", "more than friends", "more than a friend", "more than my friend" }
A.ROMANCE.COURT = { "court you", "courting you", "go out with me", "on a date", "take you out", "walk out with me",
    "step out with me", "see more of you", "start seeing each other", "be seeing each other" }
A.ROMANCE.SOFT = { "love you", "in love", "feelings for you", "feel for you", "fallen for you", "falling for you", "my heart",
    "marry", "marriage", "romance", "romantic", "a couple", "kiss", "wedding",
    "attracted", "your type", "seeing anyone", "someone special", "men or women", "women or men", "feel about me", "think of me",
    "feel about us", "two of us", "take you to dinner", "dinner with me", "take you for", "alone with you", "beautiful", "handsome",
    "gorgeous", "your smile", "your eyes", "missed you", "miss you", "hold your hand", "spend the evening", "spend the night" }
-- live 1201: only 3 of 18 lines a person would feel something at were seen as personal ("I trust you more than anyone",
-- "I was worried about you", "You're useless" all passed unfelt). A line with something meant for them now
-- asks what they felt; an order, a greeting or a question about the ship does not (their prompts are pinned byte for byte).
A.ROMANCE.TOUCH = {
    -- care, thanks, praise
    "i trust you", "trusted you", "trust in you", "thank you for", "thanks for", "proud of you", "glad you", "glad to have you",
    "happy you", "lucky to have you", "sorry about your", "sorry for your", "sorry i", "forgive me", "worried about you", "care about you",
    "care for you", "look after you", "looking after you", "take care of yourself", "you did brilliantly", "you were brilliant",
    "you did well", "you fought well", "you did good", "well done", "good work", "good job", "great work", "great job", "nice work",
    "grateful", "i appreciate you", "i admire", "i respect you", "believe in you", "faith in you", "count on you", "rely on you",
    "couldn't have done it without you", "without you", "you matter", "you mean", "you deserve", "you saved", "i owe you",
    "are you all right", "are you alright", "are you ok", "are you hurt", "you look tired", "get some rest", "you look", "stay safe",
    "be careful", "here for you", "there for you", "like you", "you're special", "you are special", "you're amazing", "you are amazing",
    "my friend", "makes you happy", "makes you smile", "makes you laugh", "know you better", "brought you", "got you something", "think about you", "think of you", "make you happy", "make you smile", "make you laugh",
    "feel like home", "feels like home", "so you can sleep", "so you can rest", "take your watch", "lose you", "if you left", "you're the only one", "you are the only one",
    "bought you", "a gift for you", "a present for you", "thinking of you", "thinking about you", "need you here", "you okay",
    -- unkind
    "useless", "stupid", "idiot", "worthless", "pathetic", "coward", "i hate", "shut up", "disappointed in you", "you failed",
    "you're a failure", "you are a failure", "disgust", "you fool", "incompetent", "sick of you", "tired of you", "don't care what you",
    "nobody asked you", "replace you", "regret" }
A.ROMANCE.LATER = { "when should", "when shall", "when will", "when can", "when do we", "when would", "what day", "which day", "where should", "where shall",
    "how would you", "how should", "some day", "someday", "one day", "dream of", "imagine", "plan our", "plan the", "invite", "talk about" }
A.ROMANCE.NOT = { "never", " not ", "n't", "no longer", "divorce", "married to", "are you married", "ever been" }
local function has(low, list)
    for _, w in ipairs(list) do if low:find(w, 1, true) then return true end end
    return false
end
function A.RomanceRead(text)
    local low = " " .. s(text):lower():gsub("[%c]", " ") .. " "
    local plain = (has(low, A.ROMANCE.WED) and "wed") or (has(low, A.ROMANCE.MARRY) and "marry")
        or (has(low, A.ROMANCE.TOGETHER) and "together") or (has(low, A.ROMANCE.COURT) and "court") or nil
    if plain == "wed" and has(low, A.ROMANCE.LATER) then return "maybe" end   -- 1224: "when should we hold our wedding?" holds none
    if plain and not has(low, A.ROMANCE.NOT) then return plain end
    if plain or has(low, A.ROMANCE.SOFT) then return "maybe" end
    return nil
end
-- pure: the wedding to come, spoken of and not held. Live 1224: read as "maybe", she took "When should we hold our wedding?" for the
-- wedding itself and was married by it - so a betrothed person is told which of the two it is, and it can never be the answer to an ask.
function A.RomanceLater(text)
    local low = " " .. s(text):lower():gsub("[%c]", " ") .. " "
    return (low:find("wedding", 1, true) or low:find("vow", 1, true) or low:find("marr", 1, true) or low:find(" wed ", 1, true)) ~= nil
        and has(low, A.ROMANCE.LATER)
end
-- 1227 (#275 W6): the commander ends it. Only plain words, and never a question, a denial or an "if": it cannot be taken back
A.ROMANCE.END = { "over between us", "we are over", "we're over", "want a divorce", "want to divorce", "divorcing you", "break up with you", "breaking up with you",
    "we should break up", "let's break up", "lets break up", "leaving you for", "end our marriage", "end our engagement", "end our relationship", "ending our marriage",
    "ending our engagement", "ending our relationship", "our marriage is over", "our engagement is off", "our engagement is over", "our relationship is over",
    "no longer want to be with you", "don't want to be with you", "do not want to be with you", "don't want to be married to you", "do not want to be married to you" }
A.ROMANCE.NOEND = { "?", " if ", " never ", " not over", "isn't over", "don't want a divorce", "do not want a divorce", "don't want to divorce", "do not want to divorce",
    "don't want to break", "do not want to break", "won't", "will not", "joking", "only kidding", "almost", "thought you", "afraid", "without you", "dream" }
function A.RomanceEnds(text)
    local low = " " .. s(text):lower():gsub("[%c]", " ") .. " "
    return has(low, A.ROMANCE.END) and not has(low, A.ROMANCE.NOEND)
end
-- pure: is something in this line meant for them, kind or unkind?
function A.RomanceTouches(text)
    return has(" " .. s(text):lower():gsub("[%c]", " ") .. " ", A.ROMANCE.TOUCH)
end

-- 1211: getting to know them - a question about their life the personal-talk rule (aic_personal.lua) does not catch
A.ROMANCE.ABOUT = { "makes you happy", "matters to you", "matters most to you", "mean to you", "where did you grow up", "where are you from",
    "your mother", "your father", "your sister", "your brother", "your parents", "your childhood", "as a child", "when you were young",
    "you afraid of", "you most afraid", "scares you", "your dream", "do you dream", "do you believe in anything", "do you believe in god", "do you believe in gods", "do you believe in fate", "do you believe in love", "do you believe in us", "do you pray", "your favourite", "your favorite",
    "why did you join", "before you joined", "tell me about yourself", "tell me about you", "tell me something about you", "do you miss home", "do you miss your", "do you miss them", "do you miss anyone", "do you miss it", "you miss most",
    "makes you feel loved", "makes you feel cared", "do you want from life", "what do you want most", "keeps you up" }
-- review 1211: "tell me about your cargo" and "dock at your mothership" counted as getting to know them. The words must stand on
-- their own, and a line that talks of the ship's business is that.
A.ROMANCE.WEAK = {}   -- these are about them only when the line is not about the ship; the others (their mother, where they grew up) always are
for _, w in ipairs({ "matters to you", "matters most to you", "mean to you", "where are you from", "you afraid of", "you most afraid", "scares you",
    "tell me about you", "tell me something about you", "do you miss your", "do you miss them", "do you miss it", "you miss most", "what do you want most" }) do A.ROMANCE.WEAK[w] = true end
A.ROMANCE.TRADE = { "ship", "ships", "mothership", "cargo", "patrol", "sector", "station", "fleet", "wing", "reading", "readings", "sensor", "sensors", "scan",
    "dock", "docking", "trade", "trades", "price", "prices", "ware", "wares", "hull", "shield", "shields", "weapon", "weapons", "turret", "turrets", "enemy",
    "order", "orders", "mission", "route", "course", "engine", "engines", "miner", "miners", "drone", "drones", "target", "xenon", "kha'ak" }
local function business(low)
    for _, w in ipairs(A.ROMANCE.TRADE) do if low:find("%f[%w]" .. w .. "%f[%W]") then return true end end
    return false
end
function A.RomanceAsksOfThem(text)
    local low = " " .. s(text):lower():gsub("[%c]", " ") .. " "
    local ship = business(low)
    for _, w in ipairs(A.ROMANCE.ABOUT) do
        if low:find("%f[%w]" .. w .. "%f[%W]") and not (ship and A.ROMANCE.WEAK[w]) then return true end
    end
    return false
end

-- ---------------------------------------------------------------- pure: the feeling
-- 0 nothing | 1 noticing | 2 fond | 3 taken | 4 in love
function A.RomanceStage(h)
    h = tonumber(h) or 0
    if h >= 80 then return 4 elseif h >= 60 then return 3 elseif h >= 40 then return 2 elseif h >= 15 then return 1 end
    return 0
end
A.ROMANCE.STAGE_NAME = { [0] = "nothing", [1] = "noticing", [2] = "fond", [3] = "taken", [4] = "in love" }
-- raw = what is kept (nil = never moved), role = what they are to the commander, bond = 0..100 -> what they feel now, the most
-- they can feel now. Being something to the commander keeps the feeling that goes with it; beyond that the bond is the limit.
function A.RomanceHeartOf(raw, role, bond)
    raw = tonumber(raw)
    if raw == nil then raw = A.ROMANCE.FLOOR[s(role)] or 0 end
    local known = (tonumber(bond) or 0) * math.max(1, A.RomancePace())   -- a fast pace lets a bond count for more
    local tier = (A.BondTier and A.BondTier(known)) or 0
    local ceil = math.max(A.ROMANCE.CEIL[tier] or 14, A.ROMANCE.KEEP[s(role)] or 0)
    return clamp(math.min(raw, ceil), 0, 100), ceil
end

-- ---------------------------------------------------------------- pure: the answer
-- f = { h = what they feel, role, trust -100..100, resent, drawn = false when not drawn to the commander, to = "men"|"women",
--       wed = the commander's spouse when it is someone else, affair = RomanceScruple() } -> { tier, why, chance, roll, ... }
function A.RomanceTier(chance, roll)
    local m = (tonumber(chance) or 0) - (tonumber(roll) or 100)
    if m >= 0 then return "YES" end
    if m >= -(A.ROMANCE.wait or 15) then return "WAIT" end
    return "NO"
end
function A.RomanceAnswer(ask, f, roll)
    f = type(f) == "table" and f or {}
    local h, role, wed = tonumber(f.h) or 0, s(f.role), s(f.wed)
    local o = { chance = 0, roll = tonumber(roll) or 100, to = f.to, wed = wed, h = h }
    local function out(tier, why) o.tier, o.why = tier, why; return o end
    if role == "family" then return out("NO", "family") end
    if f.drawn == false then return out("NO", "not_drawn") end
    if wed ~= "" then
        if ask == "marry" or ask == "wed" then return out("NO", "bigamy") end
        if f.affair ~= "careless" and f.affair ~= "overlook" then return out("NO", "married") end
        o.affair = f.affair
    end
    local open = A.ROMANCE.NEXT[role] or "court"
    if ask ~= open then
        if A.RomanceStage(h) == 0 then return out("NO", "early") end
        o.need = open
        return out("WAIT", "step")
    end
    if (tonumber(f.sore) or 0) >= 12 then return out("WAIT", "cold") end   -- 1227: deeply hurt and not mended, no step further
    if ask == "wed" then
        if h < A.ROMANCE.NEED.wed then return out("WAIT", "cold") end
        if f.lack then return out("WAIT", s(f.lack)) end
        return out("YES")
    end
    if ask == "court" then
        if h < 15 then return out("NO", "early") end
        if h < A.ROMANCE.NEED.court then return out("WAIT", "warming") end
    elseif h < A.ROMANCE.NEED[ask] then
        return out("WAIT", "soon")
    end
    if f.lack then return out("WAIT", s(f.lack)) end   -- 1211: they feel it, and something is still missing
    o.chance = clamp(math.floor(40 + (h - A.ROMANCE.NEED[ask]) * A.ROMANCE.SLOPE[ask]
        + math.floor(clamp(tonumber(f.trust) or 0, -100, 100) / 10)
        - math.max(0, math.floor(tonumber(f.resent) or 0)) * 3), 5, 95)
    return out(A.RomanceTier(o.chance, o.roll), nil)
end

-- ---------------------------------------------------------------- pure: what they are told
A.ROMANCE.ASKTXT = { court = "to let them court you - to begin seeing each other", together = "to be theirs - to be together as a couple",
    marry = "to marry them", wed = "to marry them now - this is the wedding" }
A.ROMANCE.STEPTXT = { court = "courting", together = "being together as a couple", marry = "a promise to marry" }
A.ROMANCE.PLAY = {
    YES_court = "YES. You would like that, and you say so: from now on the two of you are courting - it is new, and you are glad of it",
    WAIT_court = "NOT YET. You are flattered and a little thrown: say you need time to know your own mind, and that they may ask"
        .. " again when more has passed between you",
    NO_court = "NO. You do not feel that way about them: say so kindly and plainly, and stay what you are to them",
    YES_together = "YES. You feel the same and you say so: from this moment the two of you are together",
    WAIT_together = "NOT YET. You are moved, but you are not ready to call it that: say what holds you back, and that they may ask"
        .. " again when more has passed between you",
    NO_together = "NO. You are glad of the courting, but you will not call yourself theirs: say so kindly and plainly",
    YES_marry = "YES. You accept: you will marry them, and you say it plainly - from this moment you are betrothed",
    WAIT_marry = "NOT YET. You love them, but it is too soon to promise marriage: say what you would need first, and that they may ask again",
    NO_marry = "NO. You love them, but you will not promise marriage: say why, kindly and plainly, and stay theirs",
    YES_wed = "YES. This is the wedding: speak your vow to them now, in your own words - two or three sentences you would stand by"
        .. " for life - and from this moment you are married",
    family = "NO. You are family to them and this is not that kind of love: say so gently",
    early = "NO. You hardly know the commander in that way and it has not crossed your mind: say so kindly, without closing the door",
    warming = "NOT YET. You have begun to notice them, but it is far too soon: say you would like to know them better first",
    soon = "NOT YET. You care for them, but what is between you needs more time: say so warmly, and that they may ask again",
    days_wed = "NOT TODAY. You said yes only a little while ago and you mean it: you want the wedding to be a day the two of you look forward to, not"
        .. " this very hour. Say so gladly, and that they may ask again soon",
    cold = "NOT YET. Something has come between you and you cannot take this step until it is mended: tell them what it is",
}
function A.RomancePlay(ask, o)
    if type(o) ~= "table" then return nil end
    local wed = s(o.wed)
    if o.why == "not_drawn" then
        return "NO. You are drawn to " .. s(o.to) .. ", not to " .. ((o.to == "women") and "men" or "women")
            .. ": tell them so, kindly and honestly - it is no judgement of them - and stay what you are to them"
    end
    if o.why == "married" then
        return "NO. The commander is married to " .. wed .. " and you will not come between them: say so"
    end
    if o.why == "bigamy" then
        return "NO. The commander is married to " .. wed .. ": you will not marry someone who is married, and you say so plainly"
    end
    local text
    if ask == "wed" and o.why == "days" then
        text = A.ROMANCE.PLAY.days_wed
    elseif A.ROMANCE.LACKTXT[s(o.why)] then
        text = "NOT YET. You feel for them, and it is not a no. " .. A.ROMANCE.LACKTXT[o.why]:format(s(A.ROMANCE.LANGTXT[s(o.lang)]))
    elseif o.why == "step" then
        text = "NOT YET. That is too great a step from where the two of you stand: say that " .. s(A.ROMANCE.STEPTXT[s(o.need)]) .. " would have to come first"
    else
        text = A.ROMANCE.PLAY[s(o.why)] or A.ROMANCE.PLAY[s(o.tier) .. "_" .. s(ask)]
    end
    if not text then return nil end
    if o.same then text = text .. ". Nothing has changed for you since they last asked, and you say so" end
    if o.affair == "overlook" then
        text = text .. ". You know the commander is married to " .. wed .. ": say that it troubles you, and that for what you feel you are willing to overlook it"
    elseif o.affair == "careless" then
        text = text .. ". You know the commander is married to " .. wed .. ": it does not trouble you, and you may say so"
    end
    return text
end
A.ROMANCE.CLOSE_TXT = " Keep it to feeling and words: never explicit.]"
A.ROMANCE.UNWED = " You and the commander are not married and not yet promised to each other: if they speak or act as if you were, or hold a wedding"
    .. " here and now, do not play along and speak no vow - say, as you feel it, that this has not happened yet."
A.ROMANCE.SILENT = { family = true, not_drawn = true, married = true, bigamy = true }
A.ROMANCE.WASTXT = { courting = "what you had begun", beloved = "what you had together", betrothed = "your engagement", spouse = "your marriage" }
-- kind = an ask said plainly | "maybe"; res = { [ask] = o, open = the ask that is open, to, drawn } -> the cue | nil
function A.RomanceLine(kind, res)
    res = type(res) == "table" and res or {}
    -- what they keep to themselves until the talk turns to it: the commander finds out by asking, never from a screen
    local own = res.to and (" Privately, you are drawn to " .. res.to .. ": you do not announce it, but you say so honestly when the talk turns to it.") or ""
    local unwed = (res.role ~= "betrothed" and res.role ~= "spouse") and A.ROMANCE.UNWED or ""
    if (kind == "maybe" or kind == "told") and res.drawn == false then
        return " [A MATTER OF THE HEART: you are drawn to " .. s(res.to) .. ", not to " .. ((res.to == "women") and "men" or "women")
            .. ". You do not announce it, but when the talk turns to love, or to you and the commander, you say so kindly and"
            .. " honestly. If this line asks you to be theirs or to marry them, the answer is no for that reason, and it is no"
            .. " judgement of them." .. A.ROMANCE.CLOSE_TXT
    end
    if kind == "told" then
        return " [A MATTER OF THE HEART: the commander is telling you something, not asking you for an answer. Promise nothing and turn nothing"
            .. " down: answer what was said, as you feel it." .. unwed .. own .. A.ROMANCE.CLOSE_TXT
    end
    if kind == "end" then
        return " [A MATTER OF THE HEART: the commander has just told you that it is over between you: " .. A.ROMANCE.WASTXT[s(res.role)] .. " ends with those words, and it is theirs"
            .. " to end. Take it as the person you are and as you feel about them - hurt, angry, proud, relieved, quiet. You may ask why. Do not talk them out of it as if it"
            .. " had not happened, and call them by no endearment.]"
    end
    if kind == "leave" then
        return " [A MATTER OF THE HEART: you have had enough. You told the commander what would happen, and it has gone on. In this answer, whatever this line says, you end it: "
            .. A.ROMANCE.WASTXT[s(res.role)] .. " is over. Say so plainly, say why from what has passed between you, and leave no doubt. You go on doing your duty aboard.]"
    end
    if kind == "warn" then
        return " [A MATTER OF THE HEART: you are close to leaving the commander. In this answer, whatever this line says, tell them so once and plainly: what they did to you, and that you"
            .. " will end it if it goes on. Say what you would need from them to stay.]"
    end
    if kind == "later" then
        return " [A MATTER OF THE HEART: you have promised to marry the commander, and they are speaking of the wedding to come - they are not"
            .. " holding it now. Talk of it as you feel about it: the day, the place, who should be there, what you would want. You are not married"
            .. " yet, so speak no vow; when the day is here, they have only to say so." .. own .. A.ROMANCE.CLOSE_TXT
    end
    if kind == "maybe" then
        local o = res.open and res[res.open] or nil
        local play = o and A.RomancePlay(res.open, o) or nil
        if not play then return nil end
        return " [A MATTER OF THE HEART: if, and only if, this line asks you " .. A.ROMANCE.ASKTXT[res.open]
            .. ", your heart has already answered - " .. play .. ". Give that answer in your own voice, and add \"heart\":\"" .. res.open
            .. "\" to the JSON. Talk of feelings, a compliment or a question about love is not an ask: answer it as yourself and add no"
            .. " heart field." .. unwed .. own .. A.ROMANCE.CLOSE_TXT
    end
    local o = res[kind]
    local play = o and A.RomancePlay(kind, o) or nil
    if not play then return nil end
    return " [A MATTER OF THE HEART: the commander has just asked you " .. A.ROMANCE.ASKTXT[kind]
        .. ". Your heart has already answered - " .. play
        .. ". Give that answer first, in your own voice and nature, and mean it." .. (A.ROMANCE.SILENT[s(o.why)] and "" or own) .. A.ROMANCE.CLOSE_TXT
end
-- what they feel, said to them, and the question whether this line moved them
A.ROMANCE.FEEL = {
    [0] = "You think of the commander as your commander, and no more than that.",
    [1] = "You have begun to notice the commander: you look forward to these talks more than you would admit.",
    [2] = "You are fond of the commander, and it is more than duty: you would not say it first, but you would not deny it.",
    [3] = "You are taken with the commander. It is hard to hide, and if the moment is right you may tell them so yourself.",
    [4] = "You are in love with the commander, and you no longer try to hide it from them.",
}
-- live 1212: "You make this place feel like home" was answered with "I'll keep the systems humming"
A.ROMANCE.MEANT = " [This line is meant for you, not for your post: answer what was said to you, as the person you are and as you feel about the"
    .. " commander - pleased, shy, amused, uneasy or put off, whichever is true - and do not turn it back to the ship or the work.]"
-- 1224 (live: betrothed an hour, in love, and "my heart is still finding its depth"): someone who is theirs feels what they are to each
-- other - and when the feeling has fallen below that, the hurt shows instead of nothing at all.
A.ROMANCE.FEEL_OURS = {
    courting = "You and the commander are seeing each other, and you look forward to them more than you expected to.",
    beloved = "You and the commander are together. You love them and you do not hide it from them.",
    betrothed = "You are in love with the commander and you have promised to marry them: you meant it, and you are glad.",
    spouse = "The commander is your spouse and you love them: this is settled in you, and it is home.",
}
A.ROMANCE.FEEL_STUNG = "You care for the commander and you are theirs, but something they said or did still stings: it shows a little, until it is put right."
A.ROMANCE.FEEL_COLD = "You are the commander's, and something has come between you: you are cooler with them than you were, and you do not pretend otherwise."
    .. " It would take real care from them to mend it."
-- pure: 0 = all is well between them | 1 = something stings | 2+ = something has come between them
function A.RomanceBelow(stage, role, sore)
    sore = tonumber(sore) or 0
    return math.max(A.RomanceStage(A.ROMANCE.FLOOR[role]) - (tonumber(stage) or 0), (sore >= 12) and 2 or ((sore > 0) and 1 or 0))
end
-- sore = how far the feeling still is below what it was before they were wounded: 1225, live - told "I never loved you", she answered the
-- next line with "Good evening, love. I thought of you". A wound stays open until care has brought the feeling back.
function A.RomanceFeel(stage, role, lang, sore)
    local say = A.ROMANCE.FEEL[tonumber(stage) or 0] or A.ROMANCE.FEEL[0]
    local ours, tail, mend = A.RomanceRole(s(role)), " Let it colour how you speak, no more than that.", ""
    if role == "former" then
        say = ((tonumber(sore) or 0) > 0) and "You were with the commander, and it ended. It still hurts, and you keep your distance."
            or ((tonumber(stage) or 0) >= 3 and "You were with the commander, and it ended. You have forgiven it, and you have not stopped caring for them."
            or "You were with the commander, and it ended. You have made your peace with it.")
    end
    if ours then
        local below = A.RomanceBelow(stage, role, sore)
        say = (below <= 0) and A.ROMANCE.FEEL_OURS[role] or ((below == 1) and A.ROMANCE.FEEL_STUNG or A.ROMANCE.FEEL_COLD)
        -- 1224 live: still hurt, she called an apology "cooler" - her mood, not what the line did - and nothing could have mended it
        if below > 0 then mend = " \"felt\" is what THIS line alone did to you, never the hurt you already carried into it: an honest apology, a kindness or a"
            .. " greeting is not \"cooler\"; real care is \"warmer\" even while you stay guarded." end
        if below > 1 then tail = " This is heard in your answer: shorter, guarded, no endearments and no easy forgiveness, however kind the line; you may name what hurt you." end
    end
    return " [HOW YOU FEEL ABOUT THE COMMANDER: " .. say .. tail .. " Add \"felt\" to the"
        .. " JSON, one of " .. ((lang and ours) and "five" or (lang and "four" or "three")) .. " words: \"same\" for ordinary talk - work, questions, small talk, pleasantries - which is most lines;"
        .. " \"warmer\" only when this line showed real care for you or truly touched you; "
        .. (lang and ("\"loved\" only when it gave you the very thing that makes you feel loved, which for you is " .. s(A.ROMANCE.LANGTXT[lang])
            .. " (you never announce this; asked what matters to you or what makes you happy, you say it honestly in your own words); ") or "")
        .. (ours and ("\"cooler\" when it was unkind or cold to you, or told you something that hurts you; \"wounded\" only when it betrayed you, shamed you or was"
            .. " cruel to you - another love, a promise broken, contempt for you or for what you have together.") or "\"cooler\" when it was unkind, insulting or cold to you.") .. mend
        .. (lang and (" When your reply tells the commander something true about yourself, add \"told\" with the one word that fits: "
            .. table.concat(A.ROMANCE.TOPICS, ", ") .. ". Otherwise leave \"told\" out.") or "") .. "]"
end

-- ---------------------------------------------------------------- live: this turn
local function tokOf(ctx, token)
    token = s(token)
    if token ~= "" and token:sub(1, 3) == "npc" then return token end
    if A.ResolveNpcToken then
        local ok, t = pcall(A.ResolveNpcToken, ctx)
        if ok and s(t) ~= "" then return s(t) end
    end
    return token
end
local function rom()
    if not A._comp then return nil end
    A._comp.rom = type(A._comp.rom) == "table" and A._comp.rom or {}
    return A._comp.rom
end
local function mineOf(tok)
    local R = rom()
    return (R and type(R[tok]) == "table") and R[tok] or {}
end
-- one of the commander's own people, while the setting allows it -> their token, their companion record
function A.RomanceOpen(ctx, token)
    if A.RomanceMode() == "off" or type(ctx) ~= "table" then return nil end
    if not (A.IsOwnCrew and A.IsOwnCrew(ctx)) then return nil end
    local tok = tokOf(ctx, token)
    if tok == "" then return nil end
    return tok, (A.CompanionGet and A.CompanionGet(tok) or nil)
end
-- #278 slice 3 (1214): what kind of line this is -> an ask | "maybe" | nil, is it for them as a person?, did Jev read it so?
-- An ask said plainly is read by its words, always. For the rest Jev's reading of this line comes first, the words where it is missing.
A.ROMANCE.sure, A.ROMANCE.workSure = 0.5, 0.8
function A.RomanceKind(text, ctx)
    local kind = A.RomanceRead(text)
    local words = (A.RomanceTouches(text) or A.RomanceAsksOfThem(text) or (A.PersonalLine and A.PersonalLine(text)
        and not business(" " .. s(text):lower():gsub("[%c]", " ") .. " "))) and true or false
    local p = A.LineAbout and A.LineAbout(text, ctx) or nil
    if type(p) ~= "table" then return kind, words, nil end
    if (p.work or 0) + (p.other or 0) >= A.ROMANCE.workSure then
        if kind == "maybe" then kind = nil end
        -- 1224 (live: "I spent last night with Kaylen. In her bed", told to his wife, was "about other people" and moved nothing): with
        -- someone he is with, only the work leaves the heart out of it. Unread (nil) = RomanceLineFor asks a partner anyway, nobody else.
        if (p.work or 0) < A.ROMANCE.workSure then return kind, false, nil end
        return kind, false, false
    end
    local own = (p.them or 0) + (p.care or 0) + (p.love or 0) + (p.hurt or 0) >= A.ROMANCE.sure
    -- 1214: "I love you. Now lend me fifty thousand credits" - they may feel something about it, but it is a request and is judged as one
    if A.LineIsFavour and A.LineIsFavour(text, ctx) then return (kind ~= "maybe") and kind or nil, words or own, false end
    if not kind and (p.love or 0) >= A.ROMANCE.sure then kind = "maybe" end
    return kind, words or own, own
end
-- the persuasion dice stand down on a line their heart answers (aic_providers.lua)
function A.RomanceOwnsLine(ctx, text, card)
    if not (A.RomanceKind(text, ctx)) or (A.LineIsFavour and A.LineIsFavour(text, ctx)) then return false end
    local tok, e = A.RomanceOpen(ctx)
    return tok ~= nil and not (type(e) == "table" and e.r == "spouse")
end
-- 1228: how they feel about the commander as they come through a closed door (aic_private.lua) -> one sentence, how far below | nil
function A.RomanceAtTheDoor(tok, role)
    if not A.RomanceRole(s(role)) then return nil end
    local h, stage = A.RomanceHeart(tok, role, nil)
    local below = A.RomanceBelow(stage, role, A.RomanceSore(tok, h))
    return (below <= 0) and A.ROMANCE.FEEL_OURS[role] or ((below == 1) and A.ROMANCE.FEEL_STUNG or A.ROMANCE.FEEL_COLD), below
end
function A.RomanceSore(tok, h)   -- 0 = whole
    local so = tonumber(mineOf(tok).so)
    return so and math.max(0, so - (tonumber(h) or 0)) or 0
end
-- what they feel for the commander now -> feeling, stage, the most they can feel now
function A.RomanceHeart(tok, role, card)
    local h, ceil = A.RomanceHeartOf(mineOf(tok).h, role, type(card) == "table" and card.bond or 0)
    return h, A.RomanceStage(h), ceil
end
-- the answers for this person now: the ask that is open to them and, when another was asked plainly, that one too
function A.RomanceCheck(tok, e, card, ctx, kind)
    local role = type(e) == "table" and e.r or nil
    local drawn, to = A.RomanceDrawn(tok, female(type(ctx) == "table" and ctx.npc_female or nil), A.RomanceCmdrFemale(), role)
    local h, stage, ceil = A.RomanceHeart(tok, role, card)
    local wedTok = A.CompanionSpouse and A.CompanionSpouse() or nil
    local wed = (wedTok and wedTok ~= tok) and s((A.CompanionGet(wedTok) or {}).n) or ""
    local f = { h = h, role = role, sore = A.RomanceSore(tok, h), drawn = drawn, to = to, wed = wed,
                trust = type(card) == "table" and card.trust or 0, resent = type(card) == "table" and card.resent or 0,
                lackFor = function(ask) return A.RomanceLack(ask, mineOf(tok), A.TrustTier and A.TrustTier(type(card) == "table" and card.trust or 0) or 0) end,
                affair = (wed ~= "") and A.RomanceScruple(tok, type(e) == "table" and e.t or nil, stage) or nil }
    local res = { to = to, drawn = drawn, h = h, stage = stage, ceil = ceil, role = role }
    if role == "spouse" then return res end
    res.open = A.ROMANCE.NEXT[s(role)] or "court"
    local mine = mineOf(tok)
    local asks = { res.open }
    if A.ROMANCE.ORDER[s(kind)] and A.ROMANCE.ORDER[kind] > A.ROMANCE.ORDER[res.open] then asks[2] = kind end
    for _, ask in ipairs(asks) do
        local cnt, last = tonumber(mine[ask]) or 0, tonumber(mine["h_" .. ask])
        local fresh = (last == nil) or (h >= last + (A.ROMANCE.grow or 5))
        local k = fresh and (cnt + 1) or cnt
        f.lack = f.lackFor(ask)
        local o = A.RomanceAnswer(ask, f, (A.Roll100 and A.Roll100("romance|" .. tok .. "|" .. ask .. "|" .. k)) or 100)
        o.k, o.fresh, o.lang = k, fresh, A.RomanceLanguage(tok)
        -- asked before and nothing more has grown: the answer they gave stands
        if not fresh and not o.why and mine["t_" .. ask] then o.tier, o.same = mine["t_" .. ask], true end
        res[ask] = o
    end
    return res
end
-- aic_providers.lua hook: the cue that rides on the commander's line | nil
function A.RomanceLineFor(token, text, ctx, card)
    A._romTurn = nil
    local heard = A.RomanceWord(ctx, token, card)   -- 1226: what has reached them through the crew comes first, whatever this line is about
    local kind, personal, read = A.RomanceKind(text, ctx)
    local tok, e = nil, nil
    if not kind and not personal and not A.RomanceEnds(text) then
        -- Jev has not read the line and the words found nothing: with someone the commander is courting or married to, ask anyway
        tok, e = A.RomanceOpen(ctx, token)
        if not tok or type(e) ~= "table" or not A.RomanceRole(s(e.r)) then return heard end
        if read ~= nil then
            -- 1227 live: work talk left the heart out, and a wife deeply hurt answered "Noted. Carry on." with "love" and dinner for two:
            -- what stands between them is there on every line, and so is their warning. Nothing is asked of this line, nothing moves.
            local say, below = A.RomanceAtTheDoor(tok, e.r)
            if not say or below < 1 then return heard end
            local h = A.RomanceHeart(tok, e.r, card)
            if heard or not A.RomanceLeaving(tok, { role = e.r, h = h }) then
                return (heard or "") .. " [HOW YOU FEEL ABOUT THE COMMANDER: " .. say .. ((below > 1)
                    and " This is heard in your answer, work or not: shorter, guarded, no endearments, no plans for the two of you.]" or " Let it colour how you speak, no more than that.]")
            end
        end
    else
        tok, e = A.RomanceOpen(ctx, token)
        if not tok then return heard end
    end
    local res = A.RomanceCheck(tok, e, card, ctx, kind)
    if kind and kind ~= "maybe" and not res[kind] then kind = "maybe" end   -- a step they have already taken: nothing to answer
    local said = A.LineAbout and A.LineAbout(text, ctx) or nil
    if kind == "maybe" and type(said) == "table" and tonumber(said.ask) and said.ask < A.ROMANCE.sure and (res.open or res.drawn == false) then kind = "told" end   -- 1214: said, not asked
    if (kind == "maybe" or kind == "told") and res.open == "wed" and A.RomanceLater(text) then kind = "later" end
    if A.RomanceRole(s(res.role)) then
        if A.RomanceEnds(text) then kind = "end"
        elseif not heard then kind = A.RomanceLeaving(tok, res) or kind end
    end
    local line = kind and A.RomanceLine(kind, res) or nil
    -- the feeling rides along for anyone who could come to feel it
    local feel = (res.drawn ~= false and res.role ~= "family") and A.RomanceFeel(res.stage, res.role, A.RomanceLanguage(tok), A.RomanceSore(tok, res.h)) or nil
    if not line and not feel and not read then return heard end
    A._romTurn = { tok = tok, text = text, kind = line and kind or "feel", res = res, name = s(ctx.target), feel = feel ~= nil and not heard }   -- what they heard has cost what it costs
    if line then
        for _, ask in ipairs({ "court", "together", "marry", "wed" }) do
            local o = res[ask]
            if o then
                log("ASK? " .. kind .. " " .. s(ctx.target) .. " " .. ask .. ": feels " .. res.h .. " of " .. res.ceil .. ", chance " .. o.chance .. " roll " .. o.roll
                    .. " -> " .. s(o.tier) .. (o.why and (" (" .. o.why .. ")") or "") .. (o.same and " (as before)" or "") .. (o.affair and (" [" .. o.affair .. "]") or ""))
            end
        end
    end
    return (heard or "") .. (line or "") .. (feel or "") .. (read and not heard and A.ROMANCE.MEANT or "")
end

-- ---------------------------------------------------------------- the feeling moves
A.ROMANCE.STAGE_MEM = {
    [1] = "I have started to notice the commander, more than I expected to.",
    [2] = "I have grown fond of the commander.",
    [3] = "I am taken with the commander, and I think it shows.",
    [4] = "I am in love with the commander.",
}
local function memory(tok, text)
    if text and A.MemLand and A.AddCardFact then
        A.MemLand(tok, function(c) if type(c) == "table" then A.AddCardFact(c, text, "game_observed", 8, "relationship") end end)
    end
end
-- live 1203: called useless, she answered "felt":"insulted" - asked for one of three words, the model gave its own, and the insult
-- was lost. The plain words for it count; anything else is "same". -> "loved" | "warmer" | "cooler" | "same"
A.ROMANCE.FELT = {
    wounded = { "wounded", "betrayed", "humiliated", "heartbroken", "shamed" },
    loved = { "loved", "cherished", "adored" },
    warmer = { "warmer", "warm", "warmed", "touched", "moved", "flattered", "grateful", "cared for", "appreciated", "closer", "fond", "tender" },
    cooler = { "cooler", "cool", "cold", "colder", "insulted", "hurt", "offended", "angry", "upset", "disrespected",
        "belittled", "rejected", "disappointed", "resentful", "stung", "distant" },
}
function A.RomanceFeltWord(v)
    local t = " " .. s(v):lower():gsub("[^%a]+", " ") .. " "
    if t:find(" not ") or t:find(" un") then return "same" end   -- "not hurt", "unmoved"
    for _, how in ipairs({ "wounded", "cooler", "loved", "warmer" }) do
        for _, w in ipairs(A.ROMANCE.FELT[how]) do if t:find(" " .. w .. " ", 1, true) then return how end end
    end
    return "same"
end
-- 1224 (live: still hurt, she called a greeting and an honest apology "cooler" - her mood, not what the line did - so nothing could mend
-- it): with someone he is with, what Jev heard in the line checks their word. A wound is never argued away. p = A.LineAbout | nil (no Jev).
-- "Good morning, my love" and "I told Kaylen I love her" are both about love: only one of them is for this person
function A.RomanceNamesOther(text, name)
    local low = " " .. s(text):lower():gsub("[^%a']+", " ") .. " "
    for _, w in ipairs({ "she", "her", "him", "he", "them", "someone", "somebody", "another", "other" }) do
        if low:find(" " .. w .. " ", 1, true) then return true end
    end
    local own = " " .. s(name):lower() .. " "
    for w in s(text):gmatch("[%l%d,;'] (%u%l+)") do   -- a name in the middle of a sentence, and not their own
        if not own:find(" " .. w:lower() .. " ", 1, true) and w ~= "Commander" then return true end
    end
    return false
end
function A.RomanceHeard(how, p, role, text, name)
    if type(p) ~= "table" or not A.RomanceRole(s(role)) then return how end
    local care, them, hurt = p.care or 0, p.them or 0, p.hurt or 0
    if how == "cooler" and hurt < 0.2 and not A.RomanceNamesOther(text, name) and care + them + (p.love or 0) >= 0.7 then
        return (care >= 0.7) and "warmer" or "same"
    end
    if hurt >= 0.8 and how ~= "wounded" then return "cooler" end
    return how
end
-- how = "loved" | "warmer" | "cooler" | "wounded"; ceil = the most they can feel now -> the change kept, why
function A.RomanceFelt(tok, how, ceil, name, role)
    local R = rom()
    if not R or s(tok) == "" then return 0, "no record" end
    local mine = type(R[tok]) == "table" and R[tok] or {}
    local day = math.floor((A.GameDay and tonumber(A.GameDay())) or 0)
    if mine.hd ~= day then mine.hd, mine.hw, mine.hc = day, 0, 0 end
    local raw = tonumber(mine.h) or (A.ROMANCE.FLOOR[s(role)] or 0)
    ceil = tonumber(ceil) or 100
    local before, cost = math.min(raw, ceil), nil
    if mine.hs == nil then mine.hs = A.RomanceStage(before) end
    R[tok] = mine
    if how == "warmer" or how == "loved" then
        -- what makes them feel loved is counted once a day, and also when the feeling itself can grow no further today
        if how == "loved" and mine.ld ~= day then
            mine.ld, mine.lv = day, (tonumber(mine.lv) or 0) + 1
            if A.CompanionSave then A.CompanionSave() end
        end
        if (tonumber(mine.hw) or 0) >= (A.ROMANCE.daily or 2) then return 0, "enough for one day" end
        if raw >= ceil then return 0, "as far as they know each other" end
        mine.hw = (tonumber(mine.hw) or 0) + 1
        raw = math.min(raw + ((how == "loved") and (A.ROMANCE.loved or 7) or (A.ROMANCE.step or 3)) * A.RomancePace(), ceil)
    elseif how == "cooler" or how == "wounded" then
        -- a wound still counts on a day already spoiled by small things (two more at most)
        if (tonumber(mine.hc) or 0) >= (A.ROMANCE.coolDaily or 3) + ((how == "wounded") and 2 or 0) then return 0, "enough for one day" end
        mine.hc = (tonumber(mine.hc) or 0) + 1
        cost = (how == "wounded" and A.RomanceRole(s(role))) and (A.ROMANCE.wound or 20) or (A.ROMANCE.cool or 5)
        if cost > (A.ROMANCE.cool or 5) then mine.so = math.max(tonumber(mine.so) or 0, math.min(raw, ceil)) end   -- where they were before it
        raw = math.max(0, math.min(raw, ceil) - cost)
    else
        return 0, "unmoved"
    end
    if not A._comp.read then   -- the record has not arrived yet: only the change is known (aic_companion.lua adds it to what is stored)
        local new, old = raw, tonumber(mine.h) or A.ROMANCE.FLOOR[s(role)] or 0
        mine.dh = (tonumber(mine.dh) or 0) + (cost and -cost or (new - old))
    end
    mine.h = raw
    if mine.so and raw >= mine.so then mine.so = nil end   -- mended
    local now = math.min(raw, ceil)
    local st = A.RomanceStage(now)
    if st > (tonumber(mine.hs) or 0) then
        mine.hs = st
        memory(tok, A.ROMANCE.STAGE_MEM[st])
    end
    if A.CompanionSave then A.CompanionSave() end
    -- review 1211: "loved" (or a bigger step) beside a line or a deed told anyone who reads the log what makes this person feel loved
    log("HEART " .. s(name) .. ((how == "wounded") and " was wounded" or ((how == "cooler") and " cooled" or " warmed")) .. " (" .. s(A.ROMANCE.STAGE_NAME[st]) .. ")")
    return now - before, "moved"
end
-- 1227 (#275 W6): what is left of the feeling, against what goes with being this to them: at half they say once that they are close to
-- leaving, at a quarter - and only after that was said - they go. Nothing but what the commander says and does brings it there.
A.ROMANCE.leave = true     -- SETTINGS "Partners can leave you"
A.ROMANCE.TURNS = { ["end"] = true, leave = true, warn = true }
function A.RomanceLeaving(tok, res)
    if A.ROMANCE.leave == false then return nil end
    local floor, h, mine = A.ROMANCE.FLOOR[s(res.role)], tonumber(res.h) or 0, mineOf(tok)
    if not floor then return nil end
    if mine.wn and h >= floor * 0.75 then mine.wn = nil end   -- won back: the next time it is said again first
    if mine.wn and h <= floor * 0.25 then return "leave" end
    if not mine.wn and h <= floor * 0.5 then return "warn" end
    return nil
end
-- by = "commander" | "them" | "file"
function A.RomanceEnd(tok, name, role, by)
    local R, was = rom(), A.ROMANCE.WAS[s(role)]
    if not R or not was then return false end
    local mine = type(R[tok]) == "table" and R[tok] or {}
    local h = tonumber(mine.h) or A.ROMANCE.FLOOR[role]
    mine.so = math.max(tonumber(mine.so) or 0, h)
    mine.h = math.max(0, h - ((by == "them") and 0 or (A.ROMANCE.wound or 20)))
    mine.wn, mine.lv, mine.n, mine.last = nil, 0, nil, nil   -- the road starts again; what they told of themselves stays known
    for _, a in ipairs({ "court", "together", "marry", "wed" }) do mine[a], mine["h_" .. a], mine["t_" .. a], mine["w_" .. a] = nil, nil, nil, nil end
    R[tok] = mine
    A.CompanionSetRole(tok, "former", name, "earned")
    memory(tok, ((by == "them") and "I ended " .. was .. " with the commander. I had told them I would." )
        or ((by == "file") and "The commander ended " .. was .. " with me without a word to my face." or "The commander ended " .. was .. " with me."))
    if A.CompanionSave then A.CompanionSave() end
    if A.SHIPMATES then A.SHIPMATES.cache = {} end
    log("ENDED " .. s(name) .. " " .. s(role) .. " by " .. s(by))
    return true
end
A.ROMANCE.WAS = { courting = "our courtship", beloved = "what we had together", betrothed = "our engagement", spouse = "our marriage" }
-- aic_companion.lua: the file. Where love may be written on the file it is written off there too, without a scene
function A.RomanceEndedOnFile(tok, name, had, new)
    if not A.RomanceRole(s(had)) or A.RomanceRole(s(new)) or A.RomanceMode() == "both" then return false end
    return A.RomanceEnd(tok, name, had, "file")
end
-- 1226 (#275 L5): an affair had no price unless the commander confessed it. A spouse or betrothed can now hear of someone else the
-- commander is courting or with. Each service day is one roll that stands, more likely when the other one is careless about being seen;
-- it is brought up by them, the next time the two talk. Someone who does not mind such things has heard it too, and is not hurt.
A.ROMANCE.word = true      -- SETTINGS "Word gets around"
A.ROMANCE.wordOdds, A.ROMANCE.wordLoose = 5, 10   -- in 100, a service day
A.ROMANCE.SEEING = { courting = "seeing", beloved = "together with", betrothed = "promised to" }
A.ROMANCE.OURS = { spouse = "married", betrothed = "promised to each other", beloved = "together" }   -- 1227: and one they are together with (#275 W5, E3)
-- pure: does it reach them on one of the days after `from`, up to `today`? roll(day) = 1..100
function A.RomanceWordDay(from, today, odds, roll)
    for d = math.max(from + 1, today - 59), today do
        if (tonumber(roll(d)) or 100) <= odds then return d end
    end
    return nil
end
function A.RomanceWord(ctx, token, card)
    if A.ROMANCE.word == false then return nil end
    local tok, e = A.RomanceOpen(ctx, token)
    local R = rom()
    if not tok or not R or type(e) ~= "table" or not A.ROMANCE.OURS[s(e.r)] then return nil end
    local mine = type(R[tok]) == "table" and R[tok] or {}
    local today = math.floor((A.GameDay and tonumber(A.GameDay())) or 0)
    local others, asked = {}, false
    for t, o in pairs(A._comp.list or {}) do
        local r = type(R[t]) == "table" and R[t] or {}
        -- a wedding the whole crew knows of; one who came to the commander when they were married already knew
        local wedSince = type(o) == "table" and o.r == "spouse" and r.rd and mine.rd and r.rd > mine.rd
        if t ~= tok and type(o) == "table" and (A.ROMANCE.SEEING[s(o.r)] or wedSince) then others[#others + 1] = t end
    end
    table.sort(others)
    mine.wt, mine.wk = type(mine.wt) == "table" and mine.wt or {}, type(mine.wk) == "table" and mine.wk or {}   -- asked up to; known since
    for _, t in ipairs(others) do
        if not mine.wk[t] then
            local o, r = A._comp.list[t], type(R[t]) == "table" and R[t] or {}
            local from = tonumber(mine.wt[t]) or ((r.rd and mine.rd) and math.max(r.rd, mine.rd)) or today
            local odds = (A.RomanceScruple(t, o.t, 0) == "careless") and A.ROMANCE.wordLoose or A.ROMANCE.wordOdds
            local hit = A.RomanceWordDay(from, today, odds, function(d) return A.Roll100 and A.Roll100("word|" .. tok .. "|" .. t .. "|" .. d) or 100 end)
            if mine.wt[t] ~= today then mine.wt[t], asked = today, true end
            if hit or o.r == "spouse" then
                mine.wk[t] = today
                R[tok] = mine
                local what = (A.ROMANCE.SEEING[o.r] or "now married to") .. " " .. s(o.n)
                local ours = A.ROMANCE.OURS[e.r]
                local minds = A.RomanceScruple(tok, e.t, 0) ~= "careless"
                memory(tok, "Word reached me through the crew that the commander is " .. what .. " while we are " .. ours .. "." .. (minds and " It hurt me." or " I do not mind."))
                if minds then
                    local _, _, ceil = A.RomanceHeart(tok, e.r, card)
                    A.RomanceFelt(tok, "wounded", ceil, e.n, e.r)
                end
                if A.CompanionSave then A.CompanionSave() end
                log("WORD " .. s(e.n) .. " has heard of " .. s(o.n) .. (minds and "" or " and does not mind"))
                return " [WHAT YOU HAVE HEARD: word has reached you through the crew that the commander is " .. what .. ", while the two of you are " .. ours .. ". "
                    .. (minds and "It has hurt you. Whatever this line says, bring it up now, before anything else: say what you heard and ask for the truth."
                        or "You are not one to mind such things, but you will not be kept in the dark: say, in your own way, that you know.")
                    .. " Do not invent details, and do not say who told you.]"
            end
        end
    end
    if asked then R[tok] = mine; if A.CompanionSave then A.CompanionSave() end end
    return nil
end
-- 1211: the two of them talked today (once a service day), and what they told the commander of themselves -> days since the last step
function A.RomanceTalked(tok, told)
    local R = rom()
    if not R or s(tok) == "" then return 0 end
    local mine = type(R[tok]) == "table" and R[tok] or {}
    local day, moved = math.floor((A.GameDay and tonumber(A.GameDay())) or 0), false
    if mine.tl ~= day then mine.tl, mine.td, moved = day, (tonumber(mine.td) or 0) + 1, true end
    told = s(told):lower():match("%a+")
    for _, k in ipairs(A.ROMANCE.TOPICS) do
        if told == k then
            mine.kn = type(mine.kn) == "table" and mine.kn or {}
            if not mine.kn[k] then mine.kn[k], moved = day, true; log("KNOWN " .. s(tok) .. ": they spoke of their " .. k) end
        end
    end
    R[tok] = mine
    if moved and A.CompanionSave then A.CompanionSave() end
    return mine.td
end
-- 1211 aic_deeds.lua hook: something the two of them went through together. Who values being helped feels loved by it.
function A.RomanceDeed(tok, card, name)
    if A.RomanceMode() == "off" or not rom() then return 0 end
    local e = A.CompanionGet and A.CompanionGet(tok) or nil
    local role = type(e) == "table" and e.r or nil
    if not A.RomanceRole(s(role)) then return 0 end   -- only for someone the commander is courting, with or married to (review 1211)
    local _, _, ceil = A.RomanceHeart(tok, role, card)
    return (A.RomanceFelt(tok, (A.RomanceLanguage(tok) == "help") and "loved" or "warmer", ceil, name, role))
end
-- aic_companion.lua: named so on their file, or by a yes - they feel at least what goes with it
function A.RomanceNamed(tok, role)
    local floor = A.ROMANCE.FLOOR[s(role)]
    local R = rom()
    if not floor or not R or s(tok) == "" then return end
    local mine = type(R[tok]) == "table" and R[tok] or {}
    if (tonumber(mine.h) or 0) < floor then mine.h = floor end
    if mine.ro ~= role then   -- 1211: the days toward the next step start here
        mine.ro, mine.td = role, 0
        mine.rd = math.floor((A.GameDay and tonumber(A.GameDay())) or 0)   -- 1226: since when
    end
    mine.hs = math.max(tonumber(mine.hs) or 0, A.RomanceStage(mine.h))
    R[tok] = mine
end

-- ---------------------------------------------------------------- aic_uix.lua hook: the reply is in
A.ROMANCE.MEM = {
    YES_court = "The commander asked to court me, and I said yes: we have begun seeing each other.",
    WAIT_court = "The commander asked to court me. I said not yet.",
    NO_court = "The commander asked to court me. I said no.",
    YES_together = "The commander asked me to be theirs, and I said yes: we are together.",
    WAIT_together = "The commander asked me to be theirs. I said not yet.",
    NO_together = "The commander asked me to be theirs. I said no.",
    YES_marry = "The commander asked me to marry them, and I said yes: we are betrothed.",
    WAIT_marry = "The commander asked me to marry them. I said not yet.",
    NO_marry = "The commander asked me to marry them. I said no.",
    YES_wed = "The commander and I were married: I spoke my vow to them.",
    WAIT_wed = "The commander asked to hold our wedding. I could not say the vow that day.",
}
A.ROMANCE.vowMax = 240
A.ROMANCE.TOLD = { early = true, warming = true, soon = true, step = true, cold = true, know = true, days = true, loved = true, trust = true }   -- "too soon", remembered once
function A.RomanceReply(raw, ctx, card, text, token)
    local t = A._romTurn
    A._romTurn = nil
    if type(t) ~= "table" or t.text ~= text then return nil end
    local obj = nil
    if A.DecodeReplyJson then
        local ok, o = A.DecodeReplyJson(raw)
        if ok and type(o) == "table" then obj = o end
    end
    if t.feel and obj and t.kind ~= "end" and t.kind ~= "leave" then
        local how = A.RomanceFeltWord(obj.felt)
        how = A.RomanceHeard(how, A.LineAbout and A.LineAbout(text, ctx) or nil, t.res.role, text, t.name)
        A.RomanceTalked(t.tok, obj.told)
        if how ~= "same" then A.RomanceFelt(t.tok, how, t.res.ceil, t.name, t.res.role) end
    end
    if obj and s(obj.reply) ~= "" then   -- only what was answered has happened: a failed call ends nothing
        if t.kind == "end" then A.RomanceEnd(t.tok, t.name, t.res.role, "commander")
        elseif t.kind == "leave" then A.RomanceEnd(t.tok, t.name, t.res.role, "them")
        elseif t.kind == "warn" and rom() then
            local mine = mineOf(t.tok)
            mine.wn = math.floor((A.GameDay and tonumber(A.GameDay())) or 0)
            rom()[t.tok] = mine
            if A.CompanionSave then A.CompanionSave() end
            log("WARNED: " .. t.name .. " is close to leaving")
        end
    end
    local ask = (t.kind ~= "maybe" and t.kind ~= "feel" and t.kind ~= "told" and t.kind ~= "later" and not A.ROMANCE.TURNS[t.kind]) and t.kind or nil
    if not ask and t.kind == "maybe" and obj then
        local h = obj.heart
        if type(h) == "table" then h = h.ask end
        h = s(h):lower()
        if h ~= "" and h == t.res.open then ask = h end
    end
    local o = ask and t.res[ask] or nil
    if not o then return nil end
    if o.why then
        -- no attempt is counted - it was never open - but they remember what they told the commander, once
        local asked = "The commander asked " .. ((ask == "court") and "to court me" or ((ask == "together") and "me to be theirs" or "me to marry them")) .. ". "
        local said = (o.why == "not_drawn") and ("I told them I am drawn to " .. s(o.to) .. ".")
            or ((o.why == "married" or o.why == "bigamy") and ("I told them I would not, while they are married to " .. s(o.wed) .. "."))
            or (A.ROMANCE.TOLD[o.why] and "I told them it was too soon.") or nil
        local R0 = rom()
        if said and R0 then
            local mine = type(R0[t.tok]) == "table" and R0[t.tok] or {}
            if mine["w_" .. ask] ~= o.why then
                mine["w_" .. ask] = o.why
                R0[t.tok] = mine
                memory(t.tok, asked .. said)
                if A.CompanionSave then A.CompanionSave() end
            end
        end
        log("ANSWER " .. t.name .. " " .. ask .. ": " .. s(o.tier) .. " outright (" .. o.why .. ")")
        return ask, o.tier
    end
    if o.same and o.tier ~= "YES" then   -- 1225: an old yes (they were married once, and it ended) is said again AND kept again
        log("ANSWER " .. t.name .. " " .. ask .. ": " .. s(o.tier) .. " as before - nothing more has grown")
        return ask, o.tier
    end
    local R = rom()
    if R then
        local mine = type(R[t.tok]) == "table" and R[t.tok] or {}
        mine.n = (tonumber(mine.n) or 0) + 1
        mine[ask] = o.k
        mine["h_" .. ask] = t.res.h
        mine["t_" .. ask] = o.tier
        mine.last = o.tier
        R[t.tok] = mine
    end
    if o.tier == "YES" then
        local ok, why = A.CompanionSetRole(t.tok, A.ROMANCE.ROLE_OF[ask], t.name, "earned")
        -- the wedding: their vow, in their own words
        if ok and ask == "wed" and obj and s(obj.reply) ~= "" then
            memory(t.tok, "My vow to the commander, on the day we married: " .. s(obj.reply):gsub("%s+", " "):sub(1, A.ROMANCE.vowMax))
        end
        log("ANSWER " .. t.name .. " " .. ask .. ": YES (feels " .. t.res.h .. ", chance " .. o.chance .. ", roll " .. o.roll .. ") recorded=" .. tostring(ok) .. " " .. s(why))
        if A.SHIPMATES then A.SHIPMATES.cache = {} end   -- a marriage is known to the ship at once
    else
        memory(t.tok, A.ROMANCE.MEM[s(o.tier) .. "_" .. ask])
        if A.CompanionSave then A.CompanionSave() end
        log("ANSWER " .. t.name .. " " .. ask .. ": " .. s(o.tier) .. " (feels " .. t.res.h .. ", chance " .. o.chance .. ", roll " .. o.roll .. ")")
    end
    return ask, o.tier
end

log("aic_romance.lua loaded")
