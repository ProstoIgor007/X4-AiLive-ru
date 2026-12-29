-- aic_autobio.lua - AUTOBIO-1/2: a character's life story, written the first time the player engages them.
-- AUTOBIO-1 (Ken 2026-11-21, live 788: asked about her childhood, an acting captain said "there is not much I can tell you of a
-- childhood ... ask me about my first patrol"): "We should be generating a short autobiography for an officer when we talk to
-- them ... at the moment of conversation, not pre-emptively, this way the system doesn't get flooded with prompts".
-- AUTOBIO-2 (Ken 2026-11-21, spec "NPC Character Profiles - Generate on First Interaction", Notion 4204618ed15b81e9adb2d0336eb83689):
-- "when the player interacts with a character that does not have their background profile generated, it should generate one on
-- the spot, at the spec defined in this document".
--
-- WHO: every character the conversation system can address - your own officers, foreign captains and managers, civilians. Not a
--   courier, not a dev probe. Nobody the player never engages is written up (no census, roster or save load ever asks).
-- WHEN: the channel opens (or the first line is sent) and the character's card holds no complete sheet. One request (category
--   conv: the player's own conversation, never refused), at most one repair of an incomplete answer, at most two tries a session.
-- THE FIRST REPLY WAITS for it (aic_uix.lua SendDirectChat asks A.AutobioHold; the line runs again once the sheet is saved and
--   read back, or the try failed or took longer than A.AUTOBIO.WAIT). A complete sheet is reused; a six-field AUTOBIO-1 story is
--   kept word for word and only the missing parts are written around it.
-- WHAT (first person, the character's own voice; v2 = the six AUTOBIO-1 fields + twelve):
--   origin road shaped now heart summary | kindness ordinary values motives ways self tension worry life voice private change
-- TRUTH: only the private past is invented. The request hands over what the game knows (name, post, ship, place, people, sex,
--   employer, persona, habits, history already told, the duty/greed/nerve/suspicion scores) and forbids inventing ships, money,
--   medals, battles, ranks, appointments, current events, or naming anyone. A home is chosen from real places of their people.
--   A foreign character is never written as serving the Commander.
-- USE: the summary is the "Your history" line; a short core (values, motives, ways, tension, voice, and the private part labelled
--   private) rides every prompt (aic_providers.lua char.backstory); the full story rides a personal question (aic_personal.lua).
-- SAVED: card.autobio through aic_uix.lua WithCard (load-or-create, one writer at a time, read back before it counts). A card with
--   no room for it is never trimmed to fit (no memory is evicted for a past): the try fails and says why.
-- SETTING: SOCIAL > CONVERSATION "Characters' life stories": WRITTEN WHEN YOU FIRST TALK (1) / NOT WRITTEN (0). OFF writes nothing
--   new and deletes nothing. Gate: tools/autobiogate_test.py. ASCII only.
AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][AUTOBIO] " .. tostring(m)) end end

A.AUTOBIO = A.AUTOBIO or {}
if A.AUTOBIO.on == nil then A.AUTOBIO.on = 1 end
A.AUTOBIO.V = 2
A.AUTOBIO.cache = A.AUTOBIO.cache or {}      -- token -> story table (this session; the card keeps it across saves)
A.AUTOBIO.jobs = A.AUTOBIO.jobs or {}        -- token -> { waiters = {}, t0 } while its try is out
A.AUTOBIO.state = A.AUTOBIO.state or {}      -- token -> "ready" | "failed" (this session)
A.AUTOBIO.tries = A.AUTOBIO.tries or {}      -- token -> tries this session
A.AUTOBIO.asking = A.AUTOBIO.asking or {}    -- (AUTOBIO-1 name, kept for readers) token -> true while a try is out
A.AUTOBIO.opened = A.AUTOBIO.opened or {}    -- token -> true once the player opened a channel to them this session
A.AUTOBIO.WAIT = 60                          -- real seconds a first reply waits for the sheet
A.AUTOBIO.TRIES = 2                          -- tries per character per session
A.AUTOBIO.ROOM = 12000                       -- the card's byte limit (aic_uix.lua CARD_MAX_BYTES); A.CardRoom when it exists
A.AUTOBIO.MAXTOK = 2600                      -- the request's output allowance (gpt-oss reasons inside it)
A.AUTOBIO.FIELDS = { "origin", "road", "shaped", "now", "heart", "summary" }
A.AUTOBIO.FIELDS2 = { "kindness", "ordinary", "values", "motives", "ways", "self", "tension", "worry", "life", "voice", "private",
                      "change" }
A.AUTOBIO.ALL = {}
for _, k in ipairs(A.AUTOBIO.FIELDS) do A.AUTOBIO.ALL[#A.AUTOBIO.ALL + 1] = k end
for _, k in ipairs(A.AUTOBIO.FIELDS2) do A.AUTOBIO.ALL[#A.AUTOBIO.ALL + 1] = k end

-- what each field asks for (road is asked two ways: own crew / anyone else)
A.AUTOBIO.ASK = {
    origin   = "1-2 sentences: where you grew up, your family or household and how it lived, one ordinary childhood memory",
    road     = "1-2 sentences: what you did before you served, and how you came to serve the Commander",
    roadOther = "1-2 sentences: the work or learning that led you to the life you have now",
    shaped   = "1 sentence: an event or lesson that made you who you are - what happened, what it meant to you, how it shows today",
    now      = "1-2 sentences: something you believe, something you fear or regret, something you enjoy",
    heart    = "1 sentence: someone you think about (by relation, never by name), and a private hope",
    summary  = "one sentence under 30 words, in the third person, summing up your life so far",
    kindness = "1 sentence: a time someone helped you or believed in you - what happened, what it meant, how it shows today",
    ordinary = "1 sentence: a small ordinary moment (no disaster) that taught you something - what happened, what it meant, how it shows today",
    values   = "1-2 sentences: your two or three priorities in order, a belief that guides your judgment, and what you do when they conflict",
    motives  = "1-2 sentences: a personal aim right now (not a mission or a contract), a longer hope for your life, and what you need from people",
    ways     = "1-2 sentences: how you behave when things are uncertain, when someone disagrees with you, and under pressure",
    self     = "1-2 sentences: how you come across at work, how you see yourself in private, and how you are with someone you trust",
    tension  = "1 sentence: two things you want that pull against each other, and when it shows",
    worry    = "1 sentence: a worry or regret, how you cope with it, and what makes it better or worse",
    life     = "1 sentence: two small pleasures, routines or tastes of your ordinary life",
    voice    = "1-2 sentences: how you talk (formal or plain, direct or careful, humour or none), what you tend to notice, and two short example lines in your own words",
    private  = "1 sentence: what you keep to yourself and tell only someone you trust ('nothing much' is a fine answer)",
    change   = "1 sentence: one thing that would strengthen your outlook and one thing that would shake it",
}

-- real places of each people, so a home is never invented (macro token -> people, places)
A.AUTOBIO.PEOPLES = {
    argon    = { "Argon", { "Argon Prime", "Black Hole Sun", "The Reach" } },
    teladi   = { "Teladi", { "Grand Exchange", "Profit Center Alpha" } },
    paranid  = { "Paranid", { "Trinity Sanctum", "Holy Vision" } },
    split    = { "Split", { "Family Zhin", "Family Nhuut" } },
    boron    = { "Boron", { "Kingdom End" } },
    terran   = { "Terran", { "Mars", "Getsu Fune" } },
    pioneers = { "Terran-descended Segaris Pioneer", { "Segaris", "Gaian Prophecy" } },
}

-- THE TEMPLATE (Ken 2026-11-21: "we need an example autobiography so we can follow a cookie cutter build"): the shape of the
-- first six fields, short plain sentences, first person, a private past only, family by relation, a real home. It is another
-- person's: the model takes its shape, never its facts.
A.AUTOBIO.EXAMPLE = ' EXAMPLE of the shape (another person - never copy its facts):'
    .. ' {"origin":"I grew up in Black Hole Sun, where my father hauled ore and my mother patched suits for the miners; I'
    .. ' remember counting freighters from the station window until I fell asleep.",'
    .. '"road":"I flew a battered courier for a trading house until the Commander offered steadier work and a ship that was'
    .. ' not falling apart.",'
    .. '"shaped":"A drive failure that left me drifting for two days taught me to check everything twice and to trust my crew.",'
    .. '"now":"I believe a debt paid late is still a debt; I fear dying slowly in the dark; off duty I mend old instruments.",'
    .. '"heart":"I think of my younger sister, who still writes every season, and I hope to buy her passage off that station.",'
    .. '"summary":"An ore hauler\'s son from Black Hole Sun who flew couriers before he joined the Commander and checks'
    .. ' everything twice."}'

local function now()
    local ok, t = pcall(function() return GetCurRealTime() end)
    if ok and tonumber(t) then return tonumber(t) end
    return os.clock()
end

-- pure: "character_pioneers_female_cau_pilot_01_macro" -> "pioneers", "female"
function A.AutobioPeople(macro)
    macro = type(macro) == "string" and macro:lower() or ""
    local who = macro:match("^character_([a-z]+)_")
    local sex = macro:match("_female_") and "female" or (macro:match("_male_") and "male" or nil)
    if who and not A.AUTOBIO.PEOPLES[who] then who = nil end
    return who, sex
end

local function clean(s, n)
    s = tostring(s or ""):gsub("[%c]", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if #s > n then s = s:sub(1, n) end
    return s
end

-- pure: a 0-10 score in words ("strong", "moderate", "little"), or nil
local function level(n)
    n = tonumber(n)
    if not n then return nil end
    if n >= 7 then return "strong" elseif n >= 4 then return "moderate" end
    return "little"
end
-- pure: card.dnd -> " Your nature (keep to it): a strong sense of duty, little appetite for gain, ..." or ""
function A.AutobioNature(dnd)
    if type(dnd) ~= "table" then return "" end
    local t = {}
    local function add(k, what) local l = level(dnd[k]); if l then t[#t + 1] = l .. " " .. what end end
    add("duty", "sense of duty"); add("greed", "appetite for gain"); add("nerve", "nerve under pressure")
    add("suspicion", "suspicion of others")
    if #t == 0 then return "" end
    return " Your nature (keep to it): " .. table.concat(t, ", ") .. "."
end

-- pure: the fields a story still lacks (a field counts when it holds a real sentence)
function A.AutobioMissing(st)
    local miss = {}
    for _, k in ipairs(A.AUTOBIO.ALL) do
        local v = type(st) == "table" and st[k] or nil
        if type(v) ~= "string" or #clean(v, 2000) < 8 then miss[#miss + 1] = k end
    end
    return miss
end
-- pure: a whole v2 sheet
function A.AutobioComplete(st)
    return type(st) == "table" and tonumber(st.v) == A.AUTOBIO.V and #A.AutobioMissing(st) == 0
end

-- pure: the request for one character -> system text, user text. f.have = the story already told (kept, never rewritten)
function A.AutobioPrompt(f)
    f = type(f) == "table" and f or {}
    local name = clean(f.name, 60); if name == "" then name = f.own and "an officer" or "someone" end
    local who = f.people and A.AUTOBIO.PEOPLES[f.people]
    local parts = { "You are " .. name }
    if clean(f.rank, 60) ~= "" then parts[#parts + 1] = ", " .. clean(f.rank, 60) end
    if f.own then
        parts[#parts + 1] = " in the Commander's own private fleet (never call it a navy, an empire or any faction's forces)."
    else
        if clean(f.faction, 60) ~= "" then parts[#parts + 1] = ", working for " .. clean(f.faction, 60) end
        parts[#parts + 1] = ". You are not in the Commander's service: never say you joined or serve the Commander."
    end
    if who then
        parts[#parts + 1] = " You are " .. ((f.sex == "female" and "a woman") or (f.sex == "male" and "a man") or "one") .. " of the "
            .. who[1] .. " people."
    elseif f.sex == "female" or f.sex == "male" then
        parts[#parts + 1] = " You are a " .. ((f.sex == "female") and "woman" or "man") .. "."
    end
    if clean(f.ship, 60) ~= "" then parts[#parts + 1] = (f.own and " You serve aboard the " or " You are aboard the ") .. clean(f.ship, 60) .. "." end
    if clean(f.sector, 60) ~= "" then parts[#parts + 1] = " You are in " .. clean(f.sector, 60) .. "." end
    if clean(f.persona, 80) ~= "" then parts[#parts + 1] = " Your manner: " .. clean(f.persona, 80) .. "." end
    if clean(f.quirks, 120) ~= "" then parts[#parts + 1] = " Your habits: " .. clean(f.quirks, 120) .. "." end
    parts[#parts + 1] = A.AutobioNature(f.dnd)
    -- CLAUDE COMPANION-SHAPE-1 slice 2a (#265): a companion's story, written by the commander, is the past the life is built on
    if clean(f.story, 900) ~= "" then
        parts[#parts + 1] = " Your past as the commander knows it, told to you as 'you' (it is true: build your life around it,"
            .. " keep its places and names, and contradict none of it): " .. clean(f.story, 900)
    elseif clean(f.backstory, 300) ~= "" then
        parts[#parts + 1] = " What you have already told of your past (keep to it): " .. clean(f.backstory, 300)
    end
    local have, ask = type(f.have) == "table" and f.have or {}, {}
    local told = {}
    for _, k in ipairs(A.AUTOBIO.ALL) do
        local v = have[k]
        if type(v) == "string" and #clean(v, 2000) >= 8 then told[#told + 1] = k .. ": " .. clean(v, 600)
        else ask[#ask + 1] = k end
    end
    if #told > 0 then
        parts[#parts + 1] = " Your life as you have already told it (it stands exactly as it is - do not repeat, change or"
            .. " contradict it): " .. table.concat(told, " | ")
    end
    parts[#parts + 1] = " Write about your own life, in the first person and in your own voice, as you would tell it to someone"
        .. " you trust over a quiet drink. Invent only your private past. Do not invent ships, money, medals, battles, ranks,"
        .. " appointments or current events, and name no one: speak of family and friends by relation (my mother, my old instructor)."
        .. " Not every life holds a tragedy: ordinary work, affection, small wins and embarrassments are enough."
    if who then parts[#parts + 1] = " If you say where you grew up, it is one of: " .. table.concat(who[2], ", ") .. "." end
    parts[#parts + 1] = A.AUTOBIO.EXAMPLE
    -- live 789: the drive failure and the old instruments came back word for word
    parts[#parts + 1] = " Your story shares NOTHING with that example: none of its places, family, events, pastimes or wording."
    local js = {}
    for _, k in ipairs(ask) do
        local q = A.AUTOBIO.ASK[k]
        if k == "road" and not f.own then q = A.AUTOBIO.ASK.roadOther end
        js[#js + 1] = '"' .. k .. '":"<' .. q .. '>"'
    end
    parts[#parts + 1] = " Answer with ONLY this JSON, every field filled: {" .. table.concat(js, ",") .. "}"
    local user = f.own and "Tell me about yourself - where you come from, and how you came to serve."
        or "Tell me about yourself - where you come from, and how you came to this life."
    return table.concat(parts), user, ask
end

-- pure: a field kept to n characters, cut at the last full sentence (or word) inside them - never mid-word
-- (live 789: a 320-character cut left "a post I could hold for a long tim")
function A.AutobioClip(s, n)
    s = clean(s, 100000)
    if #s <= n then return s end
    local cut = s:sub(1, n)
    local p = cut:match("^.*()[%.!%?]")
    if p and p > n / 2 then return cut:sub(1, p) end
    return (cut:match("^(.*)%s") or cut)
end

-- pure: the model's answer -> { field = text } for the fields asked (each sentence-sized), and the fields it left out
function A.AutobioParse(reply, ask)
    if type(reply) ~= "string" then return nil, "no reply" end
    local body = reply:match("%b{}")
    if not body then return nil, "no JSON object" end
    ask = type(ask) == "table" and ask or A.AUTOBIO.FIELDS
    local dec = rawget(_G, "json")
    local obj
    if type(dec) == "table" and type(dec.decode) == "function" then
        local ok, t = pcall(dec.decode, body)
        if ok and type(t) == "table" then obj = t end
    end
    -- a sheet nested one level down ({"life_story": {...}}) is read where it is, when the top level holds none of the parts
    if obj then
        local top = false
        for _, k in ipairs(ask) do if obj[k] ~= nil then top = true break end end
        if not top then
            for _, v in pairs(obj) do
                if type(v) == "table" then
                    for _, k in ipairs(ask) do if type(v[k]) == "string" then obj = v top = true break end end
                    if top then break end
                end
            end
        end
    end
    local out, miss = {}, {}
    for _, k in ipairs(ask) do
        local v = obj and obj[k]
        if type(v) ~= "string" then
            v = body:match('"' .. k .. '"%s*:%s*"(.-)"%s*[,}]')
            v = v and (v:gsub('\\"', '"'):gsub("\\n", " ")) or nil
        end
        v = v and A.AutobioClip(v, 600) or ""
        if #v < 8 then miss[#miss + 1] = k else out[k] = v end
    end
    if next(out) == nil then return nil, "missing " .. table.concat(miss, ", ") end
    return out, nil, miss
end

-- pure: one sheet from the story already told (it wins, field by field) and what was just written; v and the provenance are
-- set here, by code
function A.AutobioMerge(have, got, prov)
    local st = {}
    have, got = type(have) == "table" and have or {}, type(got) == "table" and got or {}
    for _, k in ipairs(A.AUTOBIO.ALL) do
        local h = have[k]
        if type(h) == "string" and #clean(h, 2000) >= 8 then st[k] = h else st[k] = got[k] end
    end
    st.v = A.AUTOBIO.V
    st.prov = type(prov) == "table" and prov or (type(have.prov) == "table" and have.prov) or nil
    return st
end

-- pure: the story as the ABOUT YOU note carries it (a personal question)
function A.AutobioText(st)
    if type(st) ~= "table" then return nil end
    local t = {}
    for _, k in ipairs({ "origin", "road", "shaped", "kindness", "ordinary", "now", "heart", "life", "worry" }) do
        if type(st[k]) == "string" and st[k] ~= "" then t[#t + 1] = st[k] end
    end
    if #t == 0 then return nil end
    return table.concat(t, " ")
end

-- pure: the short core that rides every prompt of a character with a whole sheet (nil without one). trust = card.trust
function A.AutobioCore(st, trust)
    if not A.AutobioComplete(st) then return nil end
    trust = tonumber(trust) or 0
    local how = (trust >= 70 and "deeply") or (trust >= 40 and "fairly well") or (trust >= 0 and "a little") or "not at all"
    return " Inside you (it shapes what you notice and choose; never recite it): what you value - " .. st.values
        .. " What you want - " .. st.motives .. " How you act - " .. st.ways .. " What pulls at you - " .. st.tension
        .. " How you talk (examples of your manner, never repeat them word for word) - " .. st.voice
        .. " PRIVATE (say it only to someone you trust; you trust this listener " .. how .. ") - " .. st.private
end

-- the story for a conversation context (the character being talked to), or nil
function A.AutobioFor(ctx)
    if type(ctx) ~= "table" or not A.ResolveNpcToken then return nil end
    local ok, tok = pcall(A.ResolveNpcToken, ctx)
    if not ok or not tok then return nil end
    return A.AUTOBIO.cache[tostring(tok)]
end

local function facts(ctx, card)
    local fac = tostring(ctx.real_facid or "")
    local f = {
        -- live 789 ("writing the life story of nil"): the channel-open context names the speaker target_name and the post
        -- npc_role; a chat turn's context says target
        name = ctx.target or ctx.target_name or ctx.name, rank = ctx.title or ctx.npc_role or ctx.role,
        ship = ctx.npc_ship or ctx.ship, sector = ctx.psector or ctx.sector,
        persona = card.persona, quirks = card.quirks, backstory = card.backstory, have = card.autobio,
        own = (A.IsOwnCrew and A.IsOwnCrew(ctx)) and true or false,
    }
    if not f.own and fac ~= "" and fac ~= "player" and A.FacDisplay then
        local ok, n = pcall(A.FacDisplay, nil, fac); if ok then f.faction = n end
    end
    -- the scores the chat turn reads (aic_uix.lua DndTurnCheck mints them from "name|ship" and the faction): the same seed, so
    -- the sheet explains the scores the dice will use; kept on the card when it is saved, never rerolled
    local tmp = { dnd = card.dnd }
    if A.DndTraits then
        pcall(A.DndTraits, tmp, tostring(ctx.target or ctx.target_name or "") .. "|" .. tostring(ctx.npc_ship or ""), ctx.faction)
    end
    f.dnd = tmp.dnd
    local id = A._pendingNpcId
    if id and GetComponentData and ConvertStringToLuaID then
        pcall(function()
            local m = GetComponentData(ConvertStringToLuaID(tostring(id)), "macro")
            f.people, f.sex = A.AutobioPeople(tostring(m or ""))
        end)
    end
    -- OWNCREW-RACE-1 (#206, live 1081): with no NPC id pending (a CORPS hail) the macro read finds nothing - Ra t'Knt, a Split, had
    -- his story written with no people ("the low-rise terraces of Ageh"). The open event's engine race (md npc_race) names them.
    local race = tostring(ctx.npc_race or ""):lower()
    if not f.people and A.AUTOBIO.PEOPLES[race] then f.people = race end
    if not f.sex and ctx.npc_female ~= nil then   -- the open event says it outright when the macro does not
        f.sex = (ctx.npc_female == "1" or ctx.npc_female == "true" or ctx.npc_female == true) and "female" or "male"
    end
    return f
end

-- a chat turn loads the card afresh: the sheet written this session goes on it, so the turn's own StoreCard keeps it
-- (called from the char.backstory provider in aic_providers.lua)
function A.AutobioCardFill(token, card)
    local st = A.AUTOBIO.cache[tostring(token or "")]
    if A.AutobioComplete(st) and type(card) == "table" and not A.AutobioComplete(card.autobio) then return A.AutobioApply(card, st) end
    return false
end

local function current(tok)
    local ok, cur = pcall(A.ResolveNpcToken, A._lastCtx)
    return ok and tostring(cur) == tok
end

-- the try ends: every held first line runs again (the sheet is there, or the line goes on without it)
local function finish(tok, state, why)
    A.AUTOBIO.state[tok] = state
    local job = A.AUTOBIO.jobs[tok]
    A.AUTOBIO.jobs[tok], A.AUTOBIO.asking[tok] = nil, nil
    log("life story of " .. tok .. ": " .. state .. " (" .. tostring(why) .. ")")
    for _, w in ipairs(job and job.waiters or {}) do
        local ok, err = pcall(w)
        if not ok then log("a held line failed to resume: " .. tostring(err)) end
    end
end

-- the card's encoded size, the way the store measures it. CARD-ROOM-1 (agreed with Codex): the sheet is held to
-- A.AUTOBIO.SHEET_MAX encoded bytes, and A.CardRoom (aic_uix.lua, when it lands) counts it outside the fact budget
A.AUTOBIO.SHEET_MAX = 6000
local function encSize(t)
    local enc = A.CardEncode or (rawget(_G, "json") and json.encode)
    if not enc then return nil end
    local ok, s = pcall(enc, t)
    return (ok and type(s) == "string") and #s or nil
end
function A.AutobioSheetFits(st)
    local n = encSize(st)
    return n == nil or n <= A.AUTOBIO.SHEET_MAX, n
end
local function roomFor(card)
    if A.CardRoom then local ok, fits = pcall(A.CardRoom, card, 0); if ok then return fits and true or false end end
    local n = encSize(card)
    return not (n and n > A.AUTOBIO.ROOM)
end

-- write the story onto a card (the next store of the card keeps it) and its summary as the history line when none was told
function A.AutobioApply(card, st)
    if type(card) ~= "table" or type(st) ~= "table" then return false end
    local prev, prevBack = card.autobio, card.backstory
    if not A.AutobioComplete(card.autobio) then card.autobio = A.AutobioMerge(card.autobio, st, st.prov) end
    if not (type(card.backstory) == "string" and card.backstory ~= "") then card.backstory = card.autobio.summary end
    -- CARD-ROOM-1: the turn's own store must never evict a lived fact for it - the copied summary goes first, then the sheet
    if not roomFor(card) then card.backstory = prevBack end
    if not roomFor(card) then card.autobio, card.backstory = prev, prevBack return false end
    return true
end

-- save the sheet through the card owner: merged into the newest card, then read back; the first whole sheet saved stands
local function commit(tok, st, dnd)
    if not A.WithCard then finish(tok, "failed", "no card store") return end
    A.WithCard(tok, function(c)
        if A.AutobioComplete(c.autobio) then
            A.AUTOBIO.cache[tok] = c.autobio
            return { skip = true, readback = function() finish(tok, "ready", "kept the one already saved") end }
        end
        local prev, prevBack, prevDnd = c.autobio, c.backstory, c.dnd
        c.autobio = A.AutobioMerge(c.autobio, st, st.prov)   -- the newest card's own told past wins
        if not (type(c.backstory) == "string" and c.backstory ~= "") then c.backstory = c.autobio.summary end
        if c.dnd == nil and type(dnd) == "table" then c.dnd = dnd end
        local fitsSheet, sheetBytes = A.AutobioSheetFits(c.autobio)
        if not fitsSheet then
            c.autobio, c.backstory, c.dnd = prev, prevBack, prevDnd
            return { skip = true, readback = function() finish(tok, "failed", "the sheet is " .. tostring(sheetBytes)
                .. " bytes, over its " .. A.AUTOBIO.SHEET_MAX) end }
        end
        -- CARD-ROOM-1 (Codex replay): when room is tight, the summary is not copied into backstory - the
        -- char.backstory provider reads it from the sheet; a backstory already told is never removed
        if not roomFor(c) and c.backstory ~= prevBack then c.backstory = prevBack end
        if not roomFor(c) then
            c.autobio, c.backstory, c.dnd = prev, prevBack, prevDnd
            return { skip = true, readback = function() finish(tok, "failed", "the card has no room for it; no memory was dropped") end }
        end
        return { readback = function(saved)
            if type(saved) == "table" and A.AutobioComplete(saved.autobio) then
                A.AUTOBIO.cache[tok] = saved.autobio
                finish(tok, "ready", "saved and read back: " .. tostring(saved.autobio.summary):sub(1, 80))
            else
                finish(tok, "failed", "the save did not read back")
            end
        end }
    end)
end

-- one request (and at most one repair of an answer that left fields out)
local function ask(tok, ctx, card, job)
    local f = facts(ctx, card)
    f.story = A.PastTextFor and A.PastTextFor(tok) or nil   -- CLAUDE COMPANION-SHAPE-1 slice 2a (#265)
    local sys, user, fields = A.AutobioPrompt(f)
    local ticket = A.LlmAllow and A.LlmAllow("conv", { what = "autobio " .. tok, max_tokens = A.AUTOBIO.MAXTOK }) or nil
    if type(ticket) == "table" and ticket.held then finish(tok, "failed", "held") return end
    A.AUTOBIO.tries[tok] = (A.AUTOBIO.tries[tok] or 0) + 1
    A.AUTOBIO.asking[tok] = true
    log("writing the life story of " .. tostring(f.name) .. " (" .. tostring(f.people or "?") .. (f.own and ", own crew" or ", "
        .. tostring(f.faction or "no employer known")) .. "): " .. #fields .. " parts")
    local msgs = { { role = "system", content = sys }, { role = "user", content = user } }
    local got, repaired = {}, false
    local function send()
        A.SendDirect(msgs, { max_tokens = A.AUTOBIO.MAXTOK, cat = "conv", ticket = ticket, response_format = { type = "json_object" } },
            function(ok, reply, _, err)
                local part, why, miss = nil, err, nil
                if ok then part, why, miss = A.AutobioParse(reply, fields) end
                if ok and not part then   -- the shape of an answer nothing could be read from, for the next fix (live 1023208)
                    log("the life story of " .. tok .. ": nothing readable (" .. tostring(why):sub(1, 60) .. ") - "
                        .. tostring(reply):gsub("%s+", " "):sub(1, 240))
                end
                for k, v in pairs(part or {}) do got[k] = v end
                local still = {}
                for _, k in ipairs(fields) do if not got[k] then still[#still + 1] = k end end
                if #still > 0 and ok and not repaired and type(reply) == "string" then
                    repaired = true
                    log("the life story of " .. tok .. " left out " .. table.concat(still, ", ") .. " - asked once more")
                    msgs[#msgs + 1] = { role = "assistant", content = reply }
                    msgs[#msgs + 1] = { role = "user", content = "You left out: " .. table.concat(still, ", ")
                        .. ". Answer again with ONLY the whole JSON, every field filled." }
                    send()
                    return
                end
                -- the parts still missing across both answers (a repair that read nothing must not claim all were missing)
                if #still > 0 then finish(tok, "failed", ok and ("missing " .. table.concat(still, ", ")) or (why or "no reply")) return end
                local og, ws = pcall(function() return GetCurTime() end)
                local st = A.AutobioMerge(f.have, got, { by = "written at first contact", at = og and tonumber(ws) or 0,
                    kept = type(f.have) == "table" and (#A.AUTOBIO.ALL - #fields) or 0 })
                commit(tok, st, f.dnd)
            end)
    end
    send()
end

-- CLAUDE COMPANION-SHAPE-1 slice 2a (#265): the commander wrote or changed a companion's story. The parts of the sheet that
-- tell a life (never the nature: values, motives, ways, voice stay their own) are cleared, so the next talk writes them again
-- around the story. Nothing is asked here: the writer still runs only when the player opens a channel to them.
A.AUTOBIO.BIO = { "origin", "road", "shaped", "heart", "life", "summary", "private" }
function A.AutobioReseed(tok, why, also)
    tok = tostring(tok or "")
    if tok == "" or not A.WithCard then return false end
    A.WithCard(tok, function(c)
        if type(c.autobio) == "table" then
            for _, k in ipairs(A.AUTOBIO.BIO) do c.autobio[k] = nil end
            for _, k in ipairs(type(also) == "table" and also or {}) do c.autobio[k] = nil end   -- e.g. "motives" when the commander wrote what they want
        end
        c.backstory = nil
        return { readback = function()
            A.AUTOBIO.cache[tok], A.AUTOBIO.state[tok], A.AUTOBIO.tries[tok] = nil, nil, 0
            log("life story of " .. tok .. ": to be written again at the next talk (" .. tostring(why) .. ")")
        end }
    end)
    return true
end

-- a card is in hand: keep the sheet it carries, or write what it lacks
local function ensure(tok, ctx, card, job)
    if A.AUTOBIO.jobs[tok] ~= job then return end
    card = type(card) == "table" and card or {}
    if A.AutobioComplete(card.autobio) then
        A.AUTOBIO.cache[tok] = card.autobio
        finish(tok, "ready", "has one")
        return
    end
    if (A.AUTOBIO.tries[tok] or 0) >= A.AUTOBIO.TRIES then finish(tok, "failed", "two tries this session") return end
    if not A.SendDirect then finish(tok, "failed", "no transport") return end
    ask(tok, ctx, card, job)
end

-- the try for one character: from the card in hand (channel open), or read first (a line sent before the card came)
local function start(tok, ctx, card)
    local job = { waiters = {}, t0 = now() }
    A.AUTOBIO.jobs[tok] = job
    if card ~= nil then ensure(tok, ctx, card, job)
    elseif A.LoadCard then A.LoadCard(tok, function(c) ensure(tok, ctx, c, job) end)
    else finish(tok, "failed", "no card store") end
    return A.AUTOBIO.jobs[tok]
end

-- eligible: any character the conversation addresses, while the setting is on (not a courier or a dev probe)
local function eligible(ctx)
    if tonumber(A.AUTOBIO.on) == 0 then return false, "setting off" end
    if type(ctx) ~= "table" or ctx.courier or ctx._dev then return false, "not a conversation" end
    return true
end

-- the channel's card has loaded (nil = a first contact with no card yet): keep the sheet it carries, or start writing one
function A.AutobioOnCardLoaded(tok, card)
    tok = tostring(tok or "")
    if tok == "" then return false, "no token" end
    if current(tok) then A.AUTOBIO.opened[tok] = true end   -- the player opened a channel to them: the engagement that counts
    if type(card) == "table" and A.AutobioComplete(card.autobio) then
        A.AUTOBIO.cache[tok], A.AUTOBIO.state[tok] = card.autobio, "ready"
        return false, "has one"
    end
    local ctx = A._lastCtx
    local okE, whyE = eligible(ctx)
    if not okE then
        if type(card) == "table" and type(card.autobio) == "table" then A.AUTOBIO.cache[tok] = card.autobio end
        return false, whyE
    end
    if not current(tok) then return false, "another correspondent" end
    if A.AUTOBIO.jobs[tok] then return false, "asking" end
    if A.AUTOBIO.state[tok] == "ready" then return false, "ready" end
    if (A.AUTOBIO.tries[tok] or 0) >= A.AUTOBIO.TRIES then return false, "two tries this session" end
    start(tok, ctx, type(card) == "table" and card or {})
    return true
end

-- aic_uix.lua SendDirectChat asks before a line goes out: true = held (resume() runs it again once the try ends). Only a
-- character the player opened a channel to this session (A.AUTOBIO.opened, set at the channel's card load) is ever held or
-- written up here: a self-test, a report or any other caller of the chat turn never starts a life story
function A.AutobioHold(ctx, resume)
    if type(resume) ~= "function" or not eligible(ctx) then return false end
    local ok, tok = pcall(A.ResolveNpcToken, ctx)
    if not ok or not tok then return false end
    tok = tostring(tok)
    if not A.AUTOBIO.opened[tok] then return false end
    if A.AutobioComplete(A.AUTOBIO.cache[tok]) then A.AUTOBIO.state[tok] = "ready" return false end
    local job = A.AUTOBIO.jobs[tok]
    if not job then
        if A.AUTOBIO.state[tok] then return false end   -- ready, or this session's tries are spent: the line goes on
        job = start(tok, ctx, nil)
        if not job then return false end                -- settled at once
    end
    job.waiters[#job.waiters + 1] = function()
        if current(tok) then resume() else log("a held line to " .. tok .. " was dropped: the channel moved on") end
    end
    log("the first reply of " .. tok .. " waits for their life story")
    return true
end

-- what the try is doing, for a reader (the comm screen's waiting line)
function A.AutobioState(tok)
    tok = tostring(tok or "")
    if A.AUTOBIO.jobs[tok] then return "generating" end
    if A.AutobioComplete(A.AUTOBIO.cache[tok]) then return "ready" end
    if A.AUTOBIO.state[tok] == "failed" then return "failed" end
    if type(A.AUTOBIO.cache[tok]) == "table" then return "incomplete" end
    return "missing"
end

-- the poll tick (aic_uix.lua onPollTick): a try that outlives A.AUTOBIO.WAIT lets its held lines go on without it
function A.AutobioTick()
    local t = now()
    for tok, job in pairs(A.AUTOBIO.jobs) do
        if t - (tonumber(job.t0) or t) > A.AUTOBIO.WAIT then finish(tok, "failed", "took longer than " .. A.AUTOBIO.WAIT .. " s") end
    end
end

-- hook: the comm card loads at channel open (aic_uix.lua onOpenCommLink -> OnCommCardLoaded); wrapped once, looked up at call time
do
    local raw = A.OnCommCardLoaded
    if type(raw) == "function" and not A._autobioWrapped then
        A._autobioWrapped = true
        A.OnCommCardLoaded = function(tok, card, ...)
            local r = { raw(tok, card, ...) }
            pcall(A.AutobioOnCardLoaded, tok, card)
            return (table.unpack or unpack)(r)
        end
    end
end

log("aic_autobio.lua loaded (life stories " .. ((tonumber(A.AUTOBIO.on) == 0) and "OFF" or "ON") .. ", sheet v" .. A.AUTOBIO.V .. ")")
