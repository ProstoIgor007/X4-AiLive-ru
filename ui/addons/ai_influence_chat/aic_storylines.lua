-- aic_storylines.lua - STORY-1 S1 (Ken 2026-11-06 "go with storylines"; ledger GALAXY-DRAMA; spec STORY-1): the galaxy's councils
-- read as STORIES. Two realms whose councils name each other twice within a day open a storyline; each council move between them is
-- a beat with that council's own public words; the storyline moves through its chapters - TENSION, ULTIMATUM, WAR, TURNING POINT,
-- PEACE OR RUIN - and closes a day after peace or ruin. Its name comes from the place in the record or from the two realms.
-- Every beat is a real record: the feed is the world-events ledger (A.AddWorldEvent, which MD's AIChat.world_event fills from every
-- council move), read through a runtime wrapper - nothing in aic_uix.lua changes. No model call of its own.
-- Shown on INFLUENCE > STORYLINES (aic_storylines_boardui.lua). Later slices (spec): what it means for you, the featured call that
-- brings a beat, what you can do.
-- SETTINGS > SOCIAL > THE PRESS "Storylines" BOARD ONLY* / OFF. Gate: tools/storylinegate_test.py. ASCII only.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][STORY] " .. tostring(m)) end end
local function s(x) return tostring(x == nil and "" or x) end

A.STORY = A.STORY or {}
if A.STORY.on == nil then A.STORY.on = 2 end   -- "Storylines" 2 FEATURED WORD* / 1 BOARD ONLY / 0 OFF
if A.STORY.every == nil then A.STORY.every = 3600 end
-- STORY-OPEN (Ken 2026-11-06, ledger: "consider it decided"): a war, an ultimatum, a surrender or a broken alliance opens a story
-- at once; lesser moves still need the second naming within a day. "A storyline opens" 1 ON A DRAMATIC MOVE* / 2 ON THE SECOND
-- MOVE / 3 ON ANY MOVE; "A storyline ends" 86400 A DAY AFTER PEACE* / 259200 THREE DAYS AFTER PEACE.
if A.STORY.opens == nil then A.STORY.opens = 1 end
if A.STORY.ends == nil then A.STORY.ends = 86400 end
if A.STORY.warnFrom == nil then A.STORY.warnFrom = 1 end   -- S4c-2 "Captains are warned from" 1 AN ULTIMATUM* / 2 WAR ONLY
if A.STORY.warnSay == nil then A.STORY.warnSay = 1 end     -- S4c-2 "Warned captains answer" 1 ONE PER SECTOR* / 2 EACH SHIP
if A.STORY.asks == nil then A.STORY.asks = 1 end         -- S4c-2 C "Captains ask for orders" 1 ON* / 0 OFF
if A.STORY.warn == nil then A.STORY.warn = 1 end       -- S4c "Warn your captains" 1 ORDER THEM OUT* / 2 WARN ONLY / 0 HIDDEN
if A.STORY.levers == nil then A.STORY.levers = 1 end   -- S4 "Your move on a storyline" 1 OFFERED* / 0 HIDDEN
-- 526 (live 525): a UI load empties the realms' pictures until MD's next 10-minute census, so YOUR MOVE (and every reader of
-- A._strat) stood empty for up to ten minutes after each load. One census is asked for - MD's own listener, the same census.
-- 527 (live 526): asked at module load it fired at time 0 on a save load, before MD ran, and was lost. It is asked when the
-- stored stories come back (StoryHydrate's callback): that answer comes from MD, so MD is running on both paths.
function A.StoryAskCensus()
    if not AddUITriggeredEvent then return false end
    local okC = pcall(AddUITriggeredEvent, "ai_influence", "strat_test")
    if DebugError then DebugError("[AICHAT][STORY] asked MD for a census after the load (" .. tostring(okC) .. ")") end
    return okC
end
A.STORY_DRAMATIC = { declare_war = true, ultimatum = true, surrender = true, break_alliance = true }   -- "A featured beat at most every" 1800 / 3600* / 7200 game seconds
A.STORY_K = { openWithin = 86400, closeAfter = 86400, keep = 12, beats = 14, pend = 30 }
A.STORY_CHAPTERS = { "TENSION", "ULTIMATUM", "WAR", "TURNING POINT", "PEACE OR RUIN" }

local function now() local ok, t = pcall(function() return GetCurTime and GetCurTime() end); return (ok and tonumber(t)) or 0 end   -- the council record's own clock

-- ---------------------------------------------------------------- pure: a council move -> its beat (words, chapter, outcome)
-- chapter index into STORY_CHAPTERS; out = the chip the canvas draws
local MOVE = {
    denounce = { "%s denounces %s", 1, "TENSION" },
    break_alliance = { "%s breaks its alliance with %s", 1, "TENSION" },
    ultimatum = { "%s gives %s an ultimatum", 2, "ULTIMATUM" },
    declare_war = { "%s declares war on %s", 3, "AT WAR" },
    refuse_peace = { "%s refuses peace with %s", 3, "AT WAR" },
    seek_peace = { "%s sues for peace with %s", 4, "TALKS" },
    demand_reparations = { "%s demands reparations from %s", 4, "TALKS" },
    offer_alliance = { "%s offers %s an alliance", 4, "TALKS" },
    accept_peace = { "%s makes peace with %s", 5, "PEACE" },
    surrender = { "%s surrenders to %s", 5, "RUIN" },
    accept_alliance = { "%s and %s become allies", 5, "ALLIES" },
}
local NOREALM = { none = true, player = true, ["?"] = true, nobody = true }
-- live #1106b360: the engine's relation events reach the ledger as kind war/peace/shift with a relation word, not a council move -
-- "Antigone Republic: worsen - Holy Order of the Pontifex" read like a code dump, and a 'worsen' (kind shift -> the TENSION fallback)
-- set a story AT WAR back to TENSION. Pure: such a beat in words, from its realms, its move word and its chapter.
local function relWord(v) return (s(v):gsub("_", " ")) end
-- the engine's relation words (a council move this file has no words for keeps its own name, live 346 "warn sanction")
local REL = { worsen = true, improve = true, war = true, peace = true, hostile = true, enemy = true, friendly = true, neutral = true,
    allied = true, ally = true, member = true }
A.STORY_REL_WORDS = REL
function A.StoryBeatWords(b)
    local mv, a, bb = s(b and b.move), s(b and b.a), s(b and b.b)
    if MOVE[mv] or not REL[mv] or a == "" or bb == "" then return s(b and b.what) end
    if mv == "worsen" then return "Relations between " .. a .. " and " .. bb .. " worsen" end
    if mv == "improve" then return "Relations between " .. a .. " and " .. bb .. " improve" end
    local c = tonumber(b.ch) or 1
    if c == 3 then return a .. " and " .. bb .. " are at war" end
    if c == 5 then return "The war between " .. a .. " and " .. bb .. " is over - relations stand " .. relWord(mv) end
    return "Relations between " .. a .. " and " .. bb .. " are now " .. relWord(mv)
end
-- pure: a relation tick (worsen / improve) tells, it does not move the story's chapter
local function isInfo(b) local mv = s(b and b.move); return (b and b.info) or mv == "worsen" or mv == "improve" end
A.StoryBeatIsInfo = isInfo
-- pure: the story's chapter from its beats, oldest first: a war or talks go on until peace, ruin or another war move - a lesser council
-- move or a relation tick does not set them back to TENSION; after peace or ruin a new crisis starts a new cycle
function A.StoryChapterOf(beats)
    local ch, out
    for _, b in ipairs(type(beats) == "table" and beats or {}) do
        local c = tonumber(b.ch) or 1
        if isInfo(b) then
            if not ch then ch, out = 1, "TENSION" end
        elseif ch and (ch == 3 or ch == 4) and c < 3 then
            -- the war goes on
        else
            ch, out = c, s(b.out)
        end
    end
    return ch or 1, out or "TENSION"
end
local KIND_FALLBACK = { war = "declare_war", peace = "accept_peace", pact = "offer_alliance", shift = "denounce" }
function A.StoryBeatOf(kind, a, b, to, st)
    kind, a, b, to = s(kind), s(a), s(b), s(to)
    if a == "" or b == "" or a == b then return nil end
    if NOREALM[a:lower()] or NOREALM[b:lower()] or to == "hold" then return nil end   -- live 347: a council that held names nobody
    if kind ~= "war" and kind ~= "peace" and kind ~= "pact" and kind ~= "shift" then return nil end
    local key = MOVE[to] and to or KIND_FALLBACK[kind]
    local m = MOVE[key]
    local what = string.format(m[1], a, b)
    local info, out = false, m[3]
    if not MOVE[to] and to ~= "" then
        key = to
        if REL[to] then   -- the engine's relation word, said as the game would
            if kind == "shift" then
                info = true
                out = (to == "worsen") and "WORSE" or ((to == "improve") and "BETTER" or to:upper())
            end
            what = A.StoryBeatWords({ move = key, a = a, b = b, ch = m[2], what = what })
        else   -- a council move this file has no words for: the move's own name, never a borrowed verb
            what = a .. ": " .. relWord(to) .. " - " .. b
        end
    end
    local said = s(st)
    if said ~= "" and A.NewsStatement then local ok, r = pcall(A.NewsStatement, said); if ok and r then said = s(r) end end
    if #said > 220 then said = said:sub(1, 217) .. "..." end
    -- 484 (Codex, receipt 5978f5cc): every beat built now passed the public admission (474: the wrapper admits only public events; the
    -- councils' book holds a covert act as a hold with no words, which the backfill skips). A saved beat without the mark predates
    -- that: its words are unverified and the public readers (the thread) leave them out.
    return { a = a, b = b, move = key, what = what, ch = m[2], out = out, said = said, info = info or nil, pub = true }
end
local function pairKey(a, b) if a < b then return a .. "|" .. b end return b .. "|" .. a end
local STOP = { the = true, of = true, holy = true, order = true, free = true, alliance = true, court = true, ministry = true,
    realm = true, godrealm = true, scale = true, plate = true, fallen = true, riptide = true, ["duke's"] = true }
function A.StoryShort(name)
    local first
    for w in s(name):gmatch("[%w']+") do
        first = first or w
        if not STOP[w:lower()] then return w:upper() end
    end
    return s(first):upper()
end
local NAMEWORD = { [1] = "QUESTION", [2] = "CRISIS", [3] = "WAR", [4] = "TALKS", [5] = "PEACE" }
function A.StoryName(a, b, ch, sec)
    local w = NAMEWORD[tonumber(ch) or 1] or "QUESTION"
    if s(sec) ~= "" then return "THE " .. s(sec):upper() .. " " .. w end
    return "THE " .. A.StoryShort(a) .. "-" .. A.StoryShort(b) .. " " .. w
end

-- ---------------------------------------------------------------- the store (its own guarded card)
local TOKEN = "aic_storylines"
A._story = A._story or { arcs = {}, pend = {}, seq = 0 }
local function save()
    if not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    c.v, c.arcs, c.pend, c.seq, c.filled, c.featuredAt = 1, A._story.arcs, A._story.pend, A._story.seq, A._story.filled, A._story.featuredAt
    A.StoreCard(TOKEN, c)
end
A.StorySave = save
-- 474 FIX2 (Codex, source 348): a beat that arrives before the stored stories are read WAITS for them (the store guard held the
-- write, but the beat had already taken id S1 in memory and the id-only merge then dropped the saved S1). The read merges without
-- dropping anything: a story made before it that shares a saved id with another pair is renumbered; then the waiting beats run.
A._storyQ = A._storyQ or {}
function A.StoryDrainQueue()
    local q = A._storyQ or {}
    A._storyQ, A._storyQSince = {}, nil
    local moved = false
    for _, e in ipairs(q) do
        local ok, r = pcall(A.StoryBeat, e[1], e[2], e[3], e[4], e[5], e[6], e[7])
        if not ok then log("waiting beat failed: " .. tostring(r)) elseif type(r) == "table" then moved = true end
    end
    if #q > 0 then log("storylines: " .. #q .. " beat(s) that waited for the stored stories were read") end
    if moved and A.StoryFeatureTick then pcall(A.StoryFeatureTick) end
    if A.StoryAskTick then pcall(A.StoryAskTick) end   -- 555: a captain abroad may ask for orders
    return #q
end
function A.StoryHydrate()
    if A._storyHydrated then return end
    if not A.LoadCard then A._storyLoaded = true; return end
    A._storyHydrated = true
    A.LoadCard(TOKEN, function(card)
        if type(card) == "table" and type(card.arcs) == "table" then
            local merged, savedKey = {}, {}
            local seq = math.max(tonumber(card.seq) or 0, tonumber(A._story.seq) or 0)
            for _, x in ipairs(card.arcs) do
                if type(x) == "table" then
                    merged[#merged + 1] = x
                    savedKey[s(x.id)] = s(x.key)
                    local n = tonumber(s(x.id):match("^S(%d+)$"))
                    if n and n > seq then seq = n end
                end
            end
            for _, x in ipairs(A._story.arcs) do
                local sk = savedKey[s(x.id)]
                if sk == nil then
                    merged[#merged + 1] = x
                elseif sk ~= s(x.key) then
                    seq = seq + 1
                    log("STORY " .. s(x.id) .. " (" .. s(x.key) .. ") made before the read is S" .. seq .. " - the saved " .. s(x.id) .. " is kept")
                    x.id = "S" .. seq
                    merged[#merged + 1] = x
                end   -- the same id and pair: the saved story stands
            end
            A._story.arcs = merged
            if type(card.pend) == "table" then for k, v in pairs(card.pend) do if A._story.pend[k] == nil then A._story.pend[k] = v end end end
            A._story.seq = seq
            A._story.filled = A._story.filled or card.filled
            A._story.featuredAt = A._story.featuredAt or card.featuredAt
        end
        A._storyLoaded = true
        log("storylines restored: " .. #A._story.arcs)
        A.StoryDrainQueue()
        A.StoryAskCensus()   -- 527
    end)
end

-- ---------------------------------------------------------------- the feed: one beat in -> an arc opened or moved on
local function arcFor(key)
    for _, x in ipairs(A._story.arcs) do if x.key == key and not x.ended then return x end end
    return nil
end
local function trim(list, n) while #list > n do table.remove(list, 1) end end
function A.StoryBeat(kind, a, b, to, st, sec, t)
    if tonumber(A.STORY.on) == 0 then return nil end
    local bt = A.StoryBeatOf(kind, a, b, to, st)
    if not bt then return nil end
    t = tonumber(t) or now()
    bt.t, bt.sec = t, (s(sec) ~= "" and s(sec) ~= "?") and s(sec) or nil
    local key = pairKey(bt.a, bt.b)
    local arc = arcFor(key)
    local opens = tonumber(A.STORY.opens) or 1
    local atOnce = (opens == 3) or (opens == 1 and A.STORY_DRAMATIC[bt.move] == true)
    if not arc and atOnce then
        -- STORY-OPEN: this move is a story by itself (with any earlier naming of the pair as its first beat)
        local p = A._story.pend[key]
        A._story.pend[key] = nil
        A._story.seq = (tonumber(A._story.seq) or 0) + 1
        arc = { id = "S" .. A._story.seq, key = key, a = bt.a, b = bt.b, t0 = t, beats = {} }
        if type(p) == "table" and type(p.beat) == "table" and t - (tonumber(p.t) or 0) <= A.STORY_K.openWithin then
            arc.a, arc.b, arc.t0 = p.beat.a, p.beat.b, tonumber(p.t) or t
            table.insert(arc.beats, p.beat)
        end
        arc.name = A.StoryName(arc.a, arc.b, bt.ch, (arc.beats[1] and arc.beats[1].sec) or bt.sec)
        table.insert(A._story.arcs, arc)
        log("STORY opened " .. arc.id .. " " .. arc.name .. " at once (" .. s(bt.move) .. ")")
    end
    if not arc then
        -- a storyline opens when the two councils name each other twice within a day (the canvas's rule)
        local p = A._story.pend[key]
        if type(p) ~= "table" or t - (tonumber(p.t) or 0) > A.STORY_K.openWithin then
            A._story.pend[key] = { t = t, beat = bt }
            local n, oldest, oldK = 0, math.huge, nil
            for k, v in pairs(A._story.pend) do n = n + 1; if (tonumber(v.t) or 0) < oldest then oldest, oldK = tonumber(v.t) or 0, k end end
            if n > A.STORY_K.pend and oldK then A._story.pend[oldK] = nil end
            save()
            return "pending"
        end
        A._story.pend[key] = nil
        A._story.seq = (tonumber(A._story.seq) or 0) + 1
        local first = p.beat
        arc = { id = "S" .. A._story.seq, key = key, a = first.a, b = first.b, t0 = tonumber(first.t) or t, beats = { first } }
        arc.name = A.StoryName(arc.a, arc.b, math.max(tonumber(first.ch) or 1, bt.ch), first.sec or bt.sec)
        table.insert(A._story.arcs, arc)
        log("STORY opened " .. arc.id .. " " .. arc.name .. " (" .. arc.a .. " / " .. arc.b .. ")")
    end
    table.insert(arc.beats, bt)
    trim(arc.beats, A.STORY_K.beats)
    arc.last = t
    arc.ch, arc.out = A.StoryChapterOf(arc.beats)
    arc.reached = arc.reached or {}
    for _, x in ipairs(arc.beats) do
        local c = tostring(x.ch)
        if not isInfo(x) and not arc.reached[c] then arc.reached[c] = tonumber(x.t) or t end
    end
    trim(A._story.arcs, A.STORY_K.keep)
    save()
    log("STORY beat " .. arc.id .. ": " .. bt.what .. " -> " .. bt.out)
    return arc
end
-- a day after peace or ruin, the storyline ends (kept on the board as ENDED until newer ones push it out)
-- CLAUDE (Codex paused) 545 THE CONTRACT'S END: something of the commander's own that belongs in a realm's open story (a supply
-- contract with it kept or broken). One beat on each open storyline that realm is in; it tells, it never moves the chapter, it is
-- never featured, and it is marked the commander's own - the board shows it, the public thread (councils, the newscast) leaves it out. -> how many stories took it
function A.StoryNoteFor(realm, what, out, t)
    if tonumber(A.STORY.on) == 0 or type(A._story) ~= "table" then return 0 end
    realm, what = s(realm), s(what)
    if realm == "" or what == "" then return 0 end
    t = tonumber(t) or now()
    local n = 0
    for _, arc in ipairs(type(A._story.arcs) == "table" and A._story.arcs or {}) do
        if not arc.ended and (arc.a == realm or arc.b == realm) then
            table.insert(arc.beats, { a = arc.a, b = arc.b, move = "contract", what = what, ch = 1, out = s(out), said = "", info = true, own = true, t = t })
            trim(arc.beats, A.STORY_K.beats)
            n = n + 1
            log("STORY beat " .. s(arc.id) .. ": " .. what .. " -> " .. s(out))
        end
    end
    if n > 0 then save() end
    return n
end
function A.StoryTick(t)
    t = tonumber(t) or now()
    local changed = false
    for _, x in ipairs(A._story.arcs) do
        if not x.ended and tonumber(x.ch) == 5 and t - (tonumber(x.last) or t) >= (tonumber(A.STORY.ends) or A.STORY_K.closeAfter) then x.ended = t; changed = true end
    end
    if changed then save() end
end

-- ---------------------------------------------------------------- an existing save: the stories already in the council record
-- Once per save, the councils' own record (INFLUENCE > THE COUNCILS: A._infBook) is read in order through the same rule, so a game
-- already under way opens on the stories it has - every beat is still a real record (live 346: the board stood empty beside a
-- record of peace and sanctions between Segaris and the Terrans).
local WK = { declare_war = "war", accept_peace = "peace", surrender = "peace", accept_alliance = "pact", break_alliance = "pact",
    demand_reparations = "pact", offer_alliance = "pact", seek_peace = "peace" }
local function fname(id)
    local pic = A._strat and A._strat[id]
    if type(pic) == "table" and pic.name and pic.name ~= "" then return tostring(pic.name) end
    local ok, n = pcall(function() return A.FactionName and A.FactionName(id) end)
    return (ok and n and n ~= "") and tostring(n) or tostring(id or "?")
end
-- 855 (live 854: "terran - hatikvah", "THE LOANSHARK-ALLIANCE TALKS", "terran: not known to you"): a world event may name a realm by
-- its id; a storyline names it as the game does, and a story already stored under ids is renamed once (its pair key with it)
local function realmName(x) x = s(x); if x == "" or NOREALM[x:lower()] then return x end return fname(x) end
A.StoryRealmName = realmName
function A.StoryFixNames()
    local fixed = 0
    for _, x in ipairs(A._story.arcs) do
        local oa, ob = s(x.a), s(x.b)
        local na, nb = realmName(oa), realmName(ob)
        if na ~= oa or nb ~= ob then
            local map = { [oa] = na, [ob] = nb }
            for _, bt in ipairs(type(x.beats) == "table" and x.beats or {}) do
                local ba, bb = s(bt.a), s(bt.b)
                bt.a, bt.b = map[ba] or ba, map[bb] or bb
                local w = s(bt.what)
                if map[ba] and (w:sub(1, #ba + 1) == ba .. ":" or w:sub(1, #ba + 1) == ba .. " ") then w = bt.a .. w:sub(#ba + 1) end
                if map[bb] and w:sub(-(#bb + 3)) == " - " .. bb then w = w:sub(1, #w - #bb) .. bt.b end
                bt.what = w
            end
            local head = "THE " .. A.StoryShort(oa) .. "-" .. A.StoryShort(ob) .. " "
            if s(x.name):sub(1, #head) == head then x.name = "THE " .. A.StoryShort(na) .. "-" .. A.StoryShort(nb) .. " " .. s(x.name):sub(#head + 1) end
            x.a, x.b, x.key = na, nb, pairKey(na, nb)
            fixed = fixed + 1
        end
    end
    if fixed > 0 then save(); log("storylines: " .. fixed .. " story(ies) renamed from realm ids to the game's names") end
    return fixed
end
A.STORY_K.fillVer = 4   -- STORY-OPEN: read again under the opening rule in force. Version 3   -- live 348: read again with each record logged (4 moves read, 0 stories). live 347: version 1 read held sittings ("THE PARANID-NONE QUESTION"); a save read by it is read again
function A.StoryBackfill()
    if A._story.filled == A.STORY_K.fillVer or tonumber(A.STORY.on) == 0 then return 0 end
    if not A._storyLoaded then return 0 end   -- 474 FIX2: never rebuild over stories not yet read
    if A._story.filled then A._story.arcs, A._story.pend = {}, {} end   -- the council record holds every move, so the rebuild loses none
    local book = A._infBook and A._infBook.book
    if type(book) ~= "table" or #book == 0 then return 0 end
    local rows = {}
    for _, e in ipairs(book) do
        if type(e) == "table" and not e.held and s(e.fac) ~= "" and s(e.target) ~= "" and not NOREALM[s(e.target)] and s(e.kind) ~= ""
            and s(e.kind) ~= "hold" and tonumber(e.t) then rows[#rows + 1] = e end
    end
    table.sort(rows, function(p, q) return tonumber(p.t) < tonumber(q.t) end)
    local n = 0
    for _, e in ipairs(rows) do
        local na, nb = fname(e.fac), fname(e.target)
        local ok, r = pcall(A.StoryBeat, WK[s(e.kind)] or "shift", na, nb, s(e.kind), e.said, nil, tonumber(e.t))
        if ok and r then n = n + 1 end
        log("record " .. s(e.ref) .. ": " .. na .. " > " .. nb .. " " .. s(e.kind) .. " t=" .. s(e.t) .. " -> " .. (ok and (type(r) == "table" and ("story " .. s(r.id)) or s(r)) or ("error " .. s(r))))
    end
    A._story.filled = A.STORY_K.fillVer
    save()
    log("storylines read from the council record: " .. n .. " beat(s), " .. #A._story.arcs .. " storyline(s)")
    return n
end

-- ---------------------------------------------------------------- pure-ish: the board's rows (aic_storylines_boardui.lua)
local CHIPCOL = { [1] = "accent", [2] = "warn", [3] = "bad", [4] = "good", [5] = "good" }
local function ago(t, tn) local h = math.max(0, (tn - (tonumber(t) or tn)) / 3600); return (A.TimeAgo and A.TimeAgo(h)) or (math.floor(h) .. " h ago") end
function A.StoryList(tn)
    tn = tonumber(tn) or now()
    pcall(A.StoryBackfill)
    if not A._storyNamesFixed and A._storyLoaded then A._storyNamesFixed = true; pcall(A.StoryFixNames) end   -- 855: once per session
    A.StoryTick(tn)
    local out = {}
    for _, x in ipairs(A._story.arcs) do
        local ch = A.StoryChapterOf(x.beats)   -- live #1106b360: recomputed from the beats, so a story set back by a relation tick reads right
        local chapters = {}
        for i, nm in ipairs(A.STORY_CHAPTERS) do
            local at = x.reached and x.reached[tostring(i)]
            chapters[i] = { k = nm, v = at and ((i == ch and not x.ended) and (ago(at, tn) .. " - now") or ago(at, tn)) or "not yet",
                            now = (i == ch) and not x.ended, past = at ~= nil and i ~= ch }
        end
        local beats = {}
        for i = #(x.beats or {}), 1, -1 do
            local b = x.beats[i]
            local info = isInfo(b)
            beats[#beats + 1] = { when = ago(b.t, tn), what = A.StoryBeatWords(b), said = s(b.said), own = b.own == true or nil,   -- 547: the commander's own beat
                out = info and ((s(b.move) == "worsen") and "WORSE" or ((s(b.move) == "improve") and "BETTER" or s(b.out))) or s(b.out),
                col = info and "dim" or (CHIPCOL[tonumber(b.ch) or 1] or "accent") }
        end
        local okS, stakes, touches = pcall(A.StoryStakesNow, x)
        if not okS then stakes, touches = {}, false end
        out[#out + 1] = { id = x.id, name = s(x.name), realms = s(x.a) .. " - " .. s(x.b), chap = x.ended and "ENDED" or (A.STORY_CHAPTERS[ch] or "TENSION"),
                          stakes = stakes or {}, touches = touches and true or false, you = touches and "TOUCHES YOU" or "not your business yet",
                          a = s(x.a), b = s(x.b),
                          col = x.ended and "dim" or (CHIPCOL[ch] or "accent"), last = ago(x.last or x.t0, tn), lastT = tonumber(x.last or x.t0) or 0,
                          ended = x.ended and true or false, chapters = chapters, beats = beats }
    end
    table.sort(out, function(p, q) if p.ended ~= q.ended then return not p.ended end return p.lastT > q.lastT end)
    return out
end

-- GEMINI ADRIFT-STORY: a pilot adrift in a spacesuit (or fallen) is never an orderable craft or story speaker,
-- while the shared census row stays in A._corpsOfficersAll for MIA/loss/rescue tracking.
local function storyMiaUnavailable(seed, tok, id, miaList)
    local list = type(miaList) == "table" and miaList or (type(A._mia) == "table" and type(A._mia.list) == "table" and A._mia.list or nil)
    if not list then return false end
    local sSeed, sTok, sId = s(seed), s(tok), s(id)
    for _, m in ipairs(list) do
        if type(m) == "table" and (m.state == "adrift" or m.state == "fallen") then
            local ms = s(m.seed)
            local mtok = (ms ~= "") and ("npc" .. ms:gsub("%-", "m")) or ""
            if (sSeed ~= "" and ms == sSeed) or (sTok ~= "" and mtok ~= "" and mtok == sTok)
                or (sId ~= "" and s(m.suit) ~= "" and s(m.suit) == sId) then
                return true
            end
        end
    end
    return false
end

function A.StoryOfficerEligible(o, miaList)
    if type(o) ~= "table" then return false end
    if o.spacesuit == true or s(o.cls):upper() == "SUIT" or s(o.nativeClass):upper() == "SUIT" then return false end
    if storyMiaUnavailable(o.seed, o.token, o.id, miaList) then return false end
    return true
end

-- ---------------------------------------------------------------- S2: WHAT IT MEANS FOR YOU (read from the game)
-- facs = HubFactions() (your standing with every realm you know, the DOSSIER's own source); open = InfBoardOpen rows (offers and
-- demands still standing); giftsTo(id, since) = your gifts; mood(id) = what their people think of you (POPULARITY). Ships and
-- stations in their space join when a sector's owner can be read (spec STORY-1 S2). -> rows { k, v, hot }, touches (bool)
function A.StoryStakes(arc, facs, open, giftsTo, mood, tn, ships)
    local rows, touches = {}, false
    if type(arc) ~= "table" then return rows, false end
    local byName = {}
    for _, f in ipairs(type(facs) == "table" and facs or {}) do if type(f) == "table" then byName[s(f.name)] = f end end
    local fa, fb = byName[s(arc.a)], byName[s(arc.b)]
    local function stand(f, nm)
        if not f then return nm .. ": not known to you" end
        local v = tonumber(f.shown) or 0
        return nm .. " " .. s(f.word) .. " (" .. ((v > 0) and ("+" .. v) or tostring(v)) .. ")"
    end
    rows[#rows + 1] = { k = "YOUR STANDING", v = stand(fa, s(arc.a)) .. " - " .. stand(fb, s(arc.b)) }
    for _, f in ipairs({ fa, fb }) do
        local w = s(f and f.word)
        if w == "ALLIED" or w == "HOSTILE" or w == "ENEMY" then touches = true end
    end
    tn = tonumber(tn) or now()
    for _, f in ipairs({ fa, fb }) do
        if f then
            local line = mood and mood(f.id)
            if line and line ~= "" then rows[#rows + 1] = { k = "THEIR PEOPLE", v = s(f.name) .. ": " .. s(line) }; touches = true end
            local tot, n = 0, 0
            if giftsTo then tot, n = giftsTo(f.id, tn - 7 * 86400) end
            if (tonumber(n) or 0) > 0 then
                rows[#rows + 1] = { k = "YOUR GIFTS", v = "You gave the people of " .. s(f.name) .. " " .. ((A.FormatCredits and A.FormatCredits(tot)) or (tot .. " Cr"))
                    .. " this week (" .. n .. ((n == 1) and " gift)" or " gifts)") }
                touches = true
            end
        end
    end
    -- S2b: your ships in their space (the corps roster's own reading of whose space each officered ship is in, #730)
    for _, f in ipairs({ fa, fb }) do
        if f then
            local names, n = {}, 0
            for _, o in ipairs(type(ships) == "table" and ships or {}) do
                if type(o) == "table" and s(o.secOwner) == s(f.id) and s(o.ship) ~= "" and A.StoryOfficerEligible(o) then
                    n = n + 1
                    if #names < 3 then names[#names + 1] = s(o.ship) .. ((s(o.sector) ~= "") and (" (" .. s(o.sector) .. ")") or "") end
                end
            end
            if n > 0 then
                rows[#rows + 1] = { k = "YOUR SHIPS IN THEIR SPACE", v = s(f.name) .. ": " .. table.concat(names, ", ") .. ((n > #names) and (" and " .. (n - #names) .. " more") or ""),
                                    hot = tonumber(arc.ch) == 3 }
                touches = true
            end
        end
    end
    for _, o in ipairs(type(open) == "table" and open or {}) do
        if o.mine and ((fa and o.fac == fa.id) or (fb and o.fac == fb.id)) then
            rows[#rows + 1] = { k = "WAITING ON YOU", v = s(o.kind):gsub(" %- FOR YOU", "") .. " from " .. ((fa and o.fac == fa.id) and s(arc.a) or s(arc.b))
                .. ((s(o.left) ~= "") and (" - " .. s(o.left)) or ""), hot = true }
            touches = true
        end
    end
    return rows, touches
end
function A.StoryStakesNow(arc)
    local facs = (A.HubFactions and A.HubFactions()) or {}
    local open = {}
    if A.InfBoardOpen and A._infBook then
        local ok, r = pcall(A.InfBoardOpen, A._infBook.book or {}, now(), tonumber(A.STRAT_OFFER_TTL) or 86400)
        if ok and type(r) == "table" then open = r end
    end
    local mood = function(id)
        if not (A.CommanderStanding and A.DosPeopleMood) then return nil end
        local ok, line = pcall(function() return A.DosPeopleMood(id, A.CommanderStanding(id), A.CrownOutshone and A.CrownOutshone(id) ~= nil) end)
        return ok and line or nil
    end
    return A.StoryStakes(arc, facs, open, A.GiftsTo, mood, now(), A._corpsOfficersAll)
end

-- ---------------------------------------------------------------- S4 YOUR MOVE (DEC-115 "a lever every time", Ken 2026-11-06)
-- The steps the commander can ask either side's council to take now, each through that realm's representative (the petition he
-- may or may not carry - DEC-133's roll and consent; the council weighs it at its next sitting). Only a step PetitionStepOpen allows on
-- the realm's live census picture: no picture yet, no lever. arc = a StoryList row; facs = HubFactions(); pics = A._strat.
-- -> { { fac, rep, realm, move, about, label, line } | { note } }, at most three levers
A.STORY_LEVER_MOVES = { WAR = { "seek_peace" }, ["TURNING POINT"] = { "seek_peace" }, other = { "offer_alliance", "denounce" } }
A.STORY_LEVER_LABEL = { seek_peace = "URGE PEACE", accept_peace = "URGE THEM TO ACCEPT", offer_alliance = "URGE AN ALLIANCE", denounce = "TAKE A SIDE" }
-- S4b (live #1109b523): the peace offers standing in the council record ("fac|target" -> true), read as OPEN BUSINESS reads them
function A.StoryPeaceStanding(book, tn, ttl)
    local out = {}
    if not A.InfBoardOutcome then return out end
    for _, e in ipairs(type(book) == "table" and book or {}) do
        if type(e) == "table" and s(e.kind) == "seek_peace" then
            local ok, oc = pcall(A.InfBoardOutcome, e, tn, ttl)
            if ok and type(oc) == "table" and (oc.chip == "STANDING" or oc.chip == "WAITING ON YOU") then out[s(e.fac) .. "|" .. s(e.target)] = true end
        end
    end
    return out
end
function A.StoryLevers(arc, facs, pics, peace)
    if tonumber(A.STORY.levers) == 0 then return {} end
    if type(arc) ~= "table" or arc.ended or not (A.PetitionStepOpen and A.PetitionGist and A.PetitionCanAsk) then return {} end
    pics = pics or A._strat or {}
    if type(peace) ~= "table" then
        peace = (A._infBook and A.StoryPeaceStanding(A._infBook.book, now(), tonumber(A.STRAT_OFFER_TTL) or 86400)) or {}
    end
    local byName = {}
    for _, x in ipairs(facs or {}) do if type(x) == "table" and x.name then byName[s(x.name)] = x end end
    local fa, fb = byName[s(arc.a)], byName[s(arc.b)]
    if not (fa and fb) then return {} end
    local moves = A.STORY_LEVER_MOVES[s(arc.chap)] or A.STORY_LEVER_MOVES.other
    local out, n = {}, 0
    for _, pair in ipairs({ { fa, fb }, { fb, fa } }) do
        local x, y = pair[1], pair[2]
        if s(x.rep) ~= "" and type(pics[s(x.id)]) == "table" then
            local ok, why = A.PetitionCanAsk(x.id)
            if not ok then
                if why then out[#out + 1] = { note = why } end
            else
                for _, m0 in ipairs(moves) do
                    -- S4b: a peace offer of theirs already stands - nothing to urge; one from the other side stands - urge them to accept it
                    local m = m0
                    if m0 == "seek_peace" and peace[s(x.id) .. "|" .. s(y.id)] then
                        out[#out + 1] = { note = s(x.name) .. (s(x.name):sub(-1) == "s" and "'" or "'s") .. " peace offer to " .. s(y.name) .. " stands." }
                        break
                    elseif m0 == "seek_peace" and peace[s(y.id) .. "|" .. s(x.id)] then
                        m = "accept_peace"
                    end
                    local req = { move = m, about = s(y.id) }
                    if n < 3 and A.PetitionStepOpen(x.id, req, pics) then
                        n = n + 1
                        out[#out + 1] = { fac = s(x.id), rep = s(x.rep), realm = s(x.name), move = m, about = s(y.id),
                            label = (A.STORY_LEVER_LABEL[m] or "ASK") .. " - " .. s(x.rep) .. " (" .. s(x.name) .. ")",
                            line = "Please carry a petition to your council asking that your realm " .. A.PetitionGist(req) .. "." }
                        break
                    end
                end
            end
        end
    end
    return out
end

-- ---------------------------------------------------------------- S4c WARN YOUR CAPTAINS (ledger DEC-165, Ken 2026-11-10)
-- A war is no place to leave a ship by accident. In a WAR or TURNING POINT story, the officered ships of yours that sit in either
-- side's space can be warned with one press. ORDER THEM OUT also sends each one that is not under an order you gave yourself to the
-- rally sector: the sector outside both realms' space where most of your officered ships already are (nothing is guessed about
-- distance or safety - it is where your own fleet stands). The order is the ship's own, through the existing adapter.
A.STORY_K.warnEvery = 1800
-- pure: who would be warned, and where they would go. arc = a StoryList row or a stored arc; facs = HubFactions(); ships = the corps
-- roster. -> nil (nothing to offer) or { id, name, a, b, mode, dest, ships = { { id, ship, name, token, sector, realm, tasked } } }
function A.StoryWarnPlan(arc, facs, ships, mode)
    mode = tonumber(mode) or 1
    if mode == 0 or type(arc) ~= "table" or arc.ended == true then return nil end
    local chap = s(arc.chap)
    if chap == "" and arc.beats then chap = A.STORY_CHAPTERS[select(1, A.StoryChapterOf(arc.beats))] or "" end
    local from = tonumber(A.STORY.warnFrom) or 1
    if chap ~= "WAR" and chap ~= "TURNING POINT" and not (from == 1 and chap == "ULTIMATUM") then return nil end
    local fa, fb
    for _, x in ipairs(type(facs) == "table" and facs or {}) do
        if type(x) == "table" and s(x.name) == s(arc.a) then fa = x elseif type(x) == "table" and s(x.name) == s(arc.b) then fb = x end
    end
    if not (fa and fb) then return nil end
    local inSpace, tally = {}, {}
    for _, o in ipairs(type(ships) == "table" and ships or {}) do
        if type(o) == "table" and s(o.ship) ~= "" and s(o.id) ~= "" and A.StoryOfficerEligible(o) then
            local own = s(o.secOwner)
            if own == s(fa.id) or own == s(fb.id) then
                inSpace[#inSpace + 1] = { id = s(o.id), ship = s(o.ship), name = s(o.name), token = s(o.token), sector = s(o.sector),
                    realm = (own == s(fa.id)) and s(fa.name) or s(fb.name), tasked = o.pt == true,
                    home = o.home == true,   -- 548: a ship in the commander's home space is warned, never sent away
                    subs = tonumber(o.subs) or 0 }
            elseif s(o.sector) ~= "" then
                tally[s(o.sector)] = (tally[s(o.sector)] or 0) + 1
            end
        end
    end
    if #inSpace == 0 then return nil end
    local dest, best
    for sec, n in pairs(tally) do
        if not best or n > best or (n == best and sec < dest) then dest, best = sec, n end
    end
    return { id = s(arc.id), name = s(arc.name), a = s(arc.a), b = s(arc.b), mode = mode, dest = dest, ships = inSpace,
             brink = chap == "ULTIMATUM" }
end
-- pure (S4c-2): the ships of one plan by sector, the senior captain first in each (most subordinates, then the roster's order).
-- -> { { sector, lead = ship, with = { ships... } } } in the roster's order of sectors
function A.StoryWarnGroups(ships)
    local order, by = {}, {}
    for _, o in ipairs(type(ships) == "table" and ships or {}) do
        local k = (s(o.sector) ~= "") and s(o.sector) or "?"
        if not by[k] then by[k] = { sector = k, all = {} } ; order[#order + 1] = by[k] end
        table.insert(by[k].all, o)
    end
    for _, g in ipairs(order) do
        local lead = 1
        for i, o in ipairs(g.all) do if (tonumber(o.subs) or 0) > (tonumber(g.all[lead].subs) or 0) then lead = i end end
        g.lead, g.with = g.all[lead], {}
        for i, o in ipairs(g.all) do if i ~= lead then g.with[#g.with + 1] = o end end
        g.all = nil
    end
    return order
end
local function storedArc(id)
    for _, x in ipairs(type(A._story) == "table" and type(A._story.arcs) == "table" and A._story.arcs or {}) do
        if s(x.id) == s(id) then return x end
    end
end
-- the lever YOUR MOVE draws -> nil | { note } | { warn = true, label, line, plan }
function A.StoryWarnLever(arc, facs)
    local mode = tonumber(A.STORY.warn) or 1
    local plan = A.StoryWarnPlan(arc, facs, A._corpsOfficersAll, mode)
    if not plan then return nil end
    local st = storedArc(plan.id)
    local since = st and st.warned and (now() - (tonumber(st.warned) or 0)) or nil
    if since and since < A.STORY_K.warnEvery then
        return { note = "Your captains there were warned " .. ago(st.warned, now()) .. "." }
    end
    local n = #plan.ships
    local what
    local of = plan.brink and "the ultimatum" or "the war"
    if mode == 2 then what = "Each of them is warned of " .. of .. ". No ship is ordered anywhere."
    elseif not plan.dest then what = "Each of them is warned of " .. of .. ". None of your officered ships stands outside their space, so there is nowhere to send them."
    else
        local go = 0
        for _, o in ipairs(plan.ships) do if not o.tasked and not o.home then go = go + 1 end end
        what = (go == 0) and ("Each of them is warned of " .. of .. ". All of them are in your home space or under your own orders, so none is sent away.")
            or ("Each of them is warned of " .. of .. ". " .. go .. ((go == 1) and " ship" or " ships") .. " abroad and not under an order you gave yourself "
                .. ((go == 1) and "is" or "are") .. " sent to " .. plan.dest .. "; ships in your home space stay.")
    end
    return { warn = true, plan = plan, label = "WARN YOUR CAPTAINS (" .. n .. ((n == 1) and " ship)" or " ships)"), line = what }
end
-- pure: one officer's side of it -> the voice message (aic_voice.lua A.Voice). ordered = he was sent to plan.dest
function A.StoryWarnMessage(plan, o, ordered, t)
    local facts = { "You command " .. o.ship .. ", now in " .. ((o.sector ~= "") and o.sector or "their space") .. " - space of " .. o.realm .. ".",
        plan.brink and (plan.a .. " and " .. plan.b .. " stand under an ultimatum and may be at war within the day (" .. plan.name .. ").")
            or (plan.a .. " and " .. plan.b .. " are at war there (" .. plan.name .. ")."),
        "The commander has just warned you of it personally." }
    local plain
    if ordered then
        facts[#facts + 1] = "The commander has ordered you to stand off to " .. plan.dest .. ", and you are leaving now."
        plain = o.ship .. ": warned of the war between " .. plan.a .. " and " .. plan.b .. ". Standing off to " .. plan.dest .. "."
    elseif o.home and plan.mode ~= 2 then
        facts[#facts + 1] = "This is the commander's home space, so you are staying at your post and keeping watch."
        plain = o.ship .. ": warned of the war between " .. plan.a .. " and " .. plan.b .. ". Staying in home space."
    elseif o.tasked and plan.mode ~= 2 then
        facts[#facts + 1] = "You are under an order the commander gave you directly, so you are staying to carry it out."
        plain = o.ship .. ": warned of the war between " .. plan.a .. " and " .. plan.b .. ". Staying on the order you gave."
    else
        facts[#facts + 1] = "No order to move came with the warning, so you remain where you are and keep watch."
        plain = o.ship .. ": warned of the war between " .. plan.a .. " and " .. plan.b .. ". Remaining on station."
    end
    -- 562: by his REAL rank (A.StoryRankTitle, the registry) - "captain" is a rank here, not whoever flies a ship
    local rk = (A.StoryRankTitle and A.StoryRankTitle(o.token)) or ""
    local who = (o.name ~= "") and (((rk ~= "") and (rk .. " ") or "") .. o.name) or ("The officer commanding " .. o.ship)
    facts[#facts + 1] = "You are " .. who .. ". Nobody is called captain unless Captain is the rank written here."
    return { family = "story", speaker = { token = (o.token ~= "") and o.token or nil, name = (o.name ~= "") and o.name or who,
            role = (rk ~= "") and rk or ("the officer commanding " .. o.ship), officer = true },
        facts = facts, brief = "The commander has just warned you that your ship sits in the middle of someone else's war, and you are answering.",
        plain = { title = "WARNING RECEIVED - " .. o.ship, body = plain, sender = who }, record = plain, sender = who, priority = "normal",
        key = "storywarn|" .. plan.id .. "|" .. o.id .. "|" .. tostring(math.floor(tonumber(t) or 0)) }
end
-- pure (S4c-2): the senior officer in a sector answers for the ships with him. sent = { [ship id] = true } for the ships ordered out
function A.StoryWarnGroupMessage(plan, g, sent, t)
    local o = g.lead
    local msg = A.StoryWarnMessage(plan, o, sent[o.id] == true, t)
    if #g.with == 0 then return msg end
    local go, stay = {}, {}
    for _, x in ipairs(g.with) do
        if sent[x.id] then go[#go + 1] = x.ship else stay[#stay + 1] = x.ship end
    end
    msg.facts[#msg.facts + 1] = "You are the senior officer of the commander's in " .. g.sector .. " and answer for the " .. #g.with
        .. ((#g.with == 1) and " other ship" or " other ships") .. " of the commander's there."
    if #go > 0 then msg.facts[#msg.facts + 1] = "Leaving with the same order: " .. table.concat(go, ", ") .. "." end
    if #stay > 0 then msg.facts[#msg.facts + 1] = "Staying where they are: " .. table.concat(stay, ", ") .. "." end
    local tail = ((#go > 0) and (" Leaving: " .. table.concat(go, ", ") .. ".") or "") .. ((#stay > 0) and (" Staying: " .. table.concat(stay, ", ") .. ".") or "")
    msg.plain.title = "WARNING RECEIVED - " .. g.sector
    msg.plain.body = msg.plain.body .. tail
    msg.record = msg.plain.body
    msg.key = "storywarn|" .. plan.id .. "|" .. g.sector .. "|" .. tostring(math.floor(tonumber(t) or 0))
    return msg
end
-- the press. -> ok, words ; warned, ordered, kept
function A.StoryWarnPress(arc)
    local facs = (A.HubFactions and A.HubFactions()) or {}
    local lv = A.StoryWarnLever(arc, facs)
    if not lv or not lv.warn then return false, (lv and lv.note) or "nothing to warn of" end
    local plan, t = lv.plan, now()
    local ordered, kept = 0, 0
    local sent, perSector = {}, (tonumber(A.STORY.warnSay) or 1) ~= 2
    local function tell(msg)
        if A.Voice then pcall(A.Voice, msg)
        elseif AddUITriggeredEvent then pcall(AddUITriggeredEvent, "ai_influence", "comms_incoming",
            { title = msg.plain.title, body = msg.plain.body, sender = msg.plain.sender, priority = "normal", cmdid = "" }) end
    end
    for _, o in ipairs(plan.ships) do
        local send = plan.mode == 1 and plan.dest ~= nil and not o.tasked and not o.home
        if o.tasked and plan.mode == 1 then kept = kept + 1 end
        if send and A.BuildOrderPayload and AddUITriggeredEvent then
            local p = A.BuildOrderPayload({ { verb = "goto_sector", sector = plan.dest, who = o.id } }, o.id)
            p.h1 = ""   -- the ship speaks for itself, as a governor's dispatch does (aic_governor.lua GovPayloads)
            local okE = pcall(AddUITriggeredEvent, "ai_influence", "player_orders", p)
            if okE then ordered = ordered + 1 else send = false end
        else
            send = false
        end
        sent[o.id] = send or nil
        if not perSector then tell(A.StoryWarnMessage(plan, o, send, t)) end
    end
    if perSector then
        for _, g in ipairs(A.StoryWarnGroups(plan.ships)) do tell(A.StoryWarnGroupMessage(plan, g, sent, t)) end
    end
    local st = storedArc(plan.id)
    if st then st.warned = t; save() end
    local words = #plan.ships .. " warned" .. ((ordered > 0) and (", " .. ordered .. " sent to " .. s(plan.dest)) or "")
        .. ((kept > 0) and (", " .. kept .. " kept on your own order") or "")
    log("STORY WARN " .. plan.id .. " " .. plan.name .. ": " .. words)
    return true, words, #plan.ships, ordered, kept
end

-- ---------------------------------------------------------------- THE THREAD (Ken 2026-11-08: the world read as single-line summaries)
-- Every writer that speaks of a realm gets the story so far: its open storylines, newest first, each with the other realm, its
-- chapter and its beats in order with the councils' own public words. Read-only, no call. Consumers: council statements and the
-- newscast (Codex), the proclamation card, battle names. who = a realm's name ("" = every open story); with = only the story
-- between who and that realm.
function A.StoryThreadLines(arcs, who, tn, maxArcs, maxBeats, with, who2, with2)
    who, with, tn = s(who), s(with), tonumber(tn) or 0
    maxArcs, maxBeats = tonumber(maxArcs) or 3, tonumber(maxBeats) or 6
    local function is(n, a, b) return n ~= "" and (n == a or n == b) end
    local mine = {}
    for _, x in ipairs(type(arcs) == "table" and arcs or {}) do
        if type(x) == "table" and not x.ended and type(x.beats) == "table" and #x.beats > 0 then
            local xa, xb = s(x.a), s(x.b)
            local hasWho = (who == "") or xa == who or xb == who or is(s(who2), xa, xb)
            local hasWith = (with == "") or xa == with or xb == with or is(s(with2), xa, xb)
            if hasWho and hasWith then mine[#mine + 1] = x end
        end
    end
    table.sort(mine, function(p, q) return (tonumber(p.last or p.t0) or 0) > (tonumber(q.last or q.t0) or 0) end)
    local out = {}
    for i = 1, math.min(#mine, maxArcs) do
        local x = mine[i]
        local ch = A.StoryChapterOf(x.beats)
        local xa, xb = s(x.a), s(x.b)
        local other = (who == "") and (xa .. " and " .. xb) or (((xa == who) or (s(who2) ~= "" and xa == s(who2))) and xb or xa)
        out[#out + 1] = s(x.name) .. " - with " .. other .. ", now " .. (A.STORY_CHAPTERS[ch] or "TENSION") .. " (it began " .. ago(x.t0, tn) .. "):"
        local bs = {}
        for _, b in ipairs(x.beats) do if not b.own then bs[#bs + 1] = b end end   -- 545: the commander's own notes are not public record
        for j = math.max(1, #bs - maxBeats + 1), #bs do
            local b = bs[j]
            local said = b.pub and s(b.said) or ""   -- 484: a legacy beat keeps its move and loses its unverified words
            out[#out + 1] = "  - " .. ago(b.t, tn) .. ": " .. A.StoryBeatWords(b) .. ((said ~= "") and (' - "' .. said .. '"') or "")
        end
    end
    return out
end
-- live: a realm by id or name (the arcs keep names); with = the other realm, by id or name
function A.StoryThreadFor(who, maxArcs, maxBeats, with)
    if tonumber(A.STORY.on) == 0 or type(A._story) ~= "table" then return {} end
    local w, wn = s(who), (s(who) ~= "") and fname(s(who)) or ""
    local o, on = s(with), (s(with) ~= "") and fname(s(with)) or ""
    return A.StoryThreadLines(A._story.arcs, (wn ~= "" and wn) or w, now(), maxArcs, maxBeats, (on ~= "" and on) or o, w, o)
end

-- ---------------------------------------------------------------- S3: THE NEXT BEAT CALLS YOU (as word left, until a realm can ring)
-- A new dramatic beat (ultimatum, war, peace or ruin) in a story that touches you is brought by a person: that realm's
-- representative leaves word through the comms (the existing range/courier/inbox owner, galaxynews Comms_admit), quoting the
-- council's own statement and what it means for you. At most one featured beat per interval, the most dramatic; each beat once.
-- A ringing call waits for a realm call kind in the call backend (spec STORY-1 S3). The board's HAIL buttons answer it.
local DRAMA = { [1] = 0, [2] = 2, [3] = 3, [4] = 1, [5] = 2 }
-- pure: the beat to feature now -> arc, beat, score (or nil). stakesOf(arc) -> rows, touches
function A.StoryFeaturePick(arcs, stakesOf, tn, lastAt, every)
    tn, lastAt, every = tonumber(tn) or 0, tonumber(lastAt) or -1e18, tonumber(every) or 3600
    if tn - lastAt < every then return nil end
    local best, bestBeat, bestScore, bestRows
    for _, x in ipairs(type(arcs) == "table" and arcs or {}) do
        local b = type(x.beats) == "table" and x.beats[#x.beats] or nil
        if b and not x.ended and (tonumber(b.t) or 0) > (tonumber(x.featured) or -1e18) and (DRAMA[tonumber(b.ch) or 1] or 0) >= 2 then
            local rows, touches = {}, false
            if stakesOf then local ok, r, t = pcall(stakesOf, x); if ok then rows, touches = r or {}, t end end
            if touches then
                local sc = (DRAMA[tonumber(b.ch) or 1] or 0) * 100000 + (tonumber(b.t) or 0) / 100000
                if not bestScore or sc > bestScore then best, bestBeat, bestScore, bestRows = x, b, sc, rows end
            end
        end
    end
    if not best then return nil end
    return best, bestBeat, bestScore, bestRows
end
-- pure: the word they leave -> { title, body, sender }
function A.StoryFeatureWord(arc, beat, rows, repName)
    local who = s(repName) ~= "" and s(repName) or ("A representative of " .. s(beat.a))
    local stake = ""
    for _, r in ipairs(rows or {}) do if r.hot then stake = " " .. s(r.v) .. "." end end
    if stake == "" and rows and rows[1] then stake = " " .. s(rows[1].v) .. "." end
    local said = (s(beat.said) ~= "") and ("\"" .. s(beat.said) .. "\" ") or ""
    return { title = s(arc.name), sender = who .. " (" .. s(beat.a) .. ")",
             body = said .. s(beat.what) .. ". We need to know where you stand." .. stake }
end
function A.StoryFeatureTick(tn)
    if tonumber(A.STORY.on) ~= 2 then return nil end
    tn = tonumber(tn) or now()
    local arc, beat, _, rows = A.StoryFeaturePick(A._story.arcs, A.StoryStakesNow, tn, A._story.featuredAt, tonumber(A.STORY.every) or 3600)
    if not arc then return nil end
    local rep
    for _, f in ipairs((A.HubFactions and A.HubFactions()) or {}) do if s(f.name) == s(beat.a) then rep = f.rep end end
    local w = A.StoryFeatureWord(arc, beat, rows, rep)
    local ckey = "story_" .. s(arc.id) .. "_" .. tostring(math.floor(tonumber(beat.t) or 0))
    if A.Voice then   -- CLAUDE VOICE-ALL V4: the realm's representative leaves word in their own words - what happened and what is at stake
        local sp = { name = (s(rep) ~= "") and s(rep) or ("The council of " .. s(beat.a)), role = "who speaks for " .. s(beat.a) .. " to the commander", faction = s(beat.a) }
        A.Voice({ family = "story", speaker = sp, facts = A.VoiceFacts(w.body), brief = "Your realm is caught up in " .. s(arc.name) .. ", and you want to know where the commander stands.",
            plain = { title = w.title, body = w.body, sender = w.sender }, record = w.body, sender = w.sender, priority = "low",
            key = ckey, event = { once = 1, ckey = ckey } })
    elseif AddUITriggeredEvent then
        pcall(AddUITriggeredEvent, "ai_influence", "comms_incoming", { title = w.title, body = w.body, sender = w.sender, priority = "low",
            once = 1, ckey = ckey })
    end
    arc.featured, A._story.featuredAt = tonumber(beat.t) or tn, tn
    save()
    log("STORY featured " .. s(arc.id) .. " " .. s(arc.name) .. ": word left by " .. w.sender)
    return w
end

-- ---------------------------------------------------------------- S4c-2 C: THE CAPTAIN ASKS (Ken 2026-11-10)
-- The moment reaches the commander through a person, not a board: the officer who answers to him for his ships ABROAD in either
-- side's space asks for orders when the story reaches an ultimatum or a war (561: the top of their chain; with "Reports follow
-- the corps chain" OFF, the officer on the spot). It orders nothing. Once per story per chapter; one an hour at most.
A.STORY_K.askEvery = 3600
-- pure: who would write, about which story -> nil or { arc = <stored arc>, ch, plan, abroad }
-- 561: the story that moved LAST asks first (555 took the first in the list: a 13-hour-old ultimatum over one a minute old).
function A.StoryAskPick(arcs, facs, ships, tn, lastAt, every)
    if tn - (tonumber(lastAt) or -1e18) < (tonumber(every) or 3600) then return nil end
    local best
    for _, x in ipairs(type(arcs) == "table" and arcs or {}) do
        if type(x) == "table" and not x.ended and type(x.beats) == "table" then
            local ch = A.StoryChapterOf(x.beats)
            if (ch == 2 or ch == 3) and tonumber(x.askedCh) ~= ch then
                local plan = A.StoryWarnPlan({ id = x.id, name = x.name, a = x.a, b = x.b, chap = A.STORY_CHAPTERS[ch] }, facs, ships, 2)
                if plan then
                    local abroad = {}
                    for _, o in ipairs(plan.ships) do if not o.home then abroad[#abroad + 1] = o end end
                    if #abroad > 0 and (not best or (tonumber(x.last) or 0) > (tonumber(best.arc.last) or 0)) then
                        best = { arc = x, ch = ch, plan = plan, abroad = abroad, group = A.StoryWarnGroups(abroad)[1] }
                    end
                end
            end
        end
    end
    return best
end
-- 561 an officer's REAL rank title from the registry ("" when he holds none) - never the base game's "captain" of a ship
function A.StoryRankTitle(tok)
    if s(tok) == "" or not (A.RankEffective and A.RankN and type(A.RANK_TITLES) == "table") then return "" end
    local ok, key, src = pcall(A.RankEffective, tok, nil)
    if not ok or not key or src == "none" then return "" end
    local okN, n = pcall(A.RankN, key)
    return (okN and n and A.RANK_TITLES[n]) and s(A.RANK_TITLES[n]) or ""
end
local function styled(tok, name)
    local r = A.StoryRankTitle(tok)
    return ((r ~= "") and (r .. " ") or "") .. s(name)
end
-- is the officer `sub` seated anywhere under `lead` in the corps chain?
local function seatedUnder(sub, lead)
    if s(sub) == "" or s(lead) == "" or not (A.CorpsChainOf and type(A._corps) == "table") then return false end
    local ok, c = pcall(A.CorpsChainOf, A._corps, sub)
    if not (ok and type(c) == "table") then return false end
    for _, x in ipairs(c.chain or {}) do if type(x.occ) == "table" and s(x.occ.t) == s(lead) then return true end end
    return false
end
-- 561 who writes. byChain (the "Reports follow the corps chain" setting, ON by default): the officer at the TOP of the chain
-- that holds most of the ships abroad, for all of his that are there. Otherwise - or for ships with no seat - the officer on
-- the spot in the first sector: highest rank, then most ships under him.
-- -> { top = bool, token, name, ship, id, units = { ships he speaks for }, mine = {...}, others = {...}, sector, realm }
function A.StoryAskSender(pick)
    local st = A._corps
    local function topEligible(tok)
        if s(tok) == "" then return false end
        local row
        for _, o in ipairs(type(A._corpsOfficersAll) == "table" and A._corpsOfficersAll or {}) do
            if s(o.token) == s(tok) then row = o break end
        end
        if row then return A.StoryOfficerEligible(row) end
        return A.StoryOfficerEligible({ token = s(tok) })
    end
    if A.REPORTS_BY_CHAIN ~= false and type(st) == "table" and A.CorpsTopOf then
        local by, order = {}, {}
        for _, o in ipairs(pick.abroad) do
            if A.StoryOfficerEligible(o) then
                local ok, occ = pcall(A.CorpsTopOf, st, o.token)
                if ok and type(occ) == "table" and s(occ.t) ~= "" and topEligible(occ.t) then
                    local k = s(occ.t)
                    if not by[k] then by[k] = { occ = occ, units = {} } ; order[#order + 1] = by[k] end
                    table.insert(by[k].units, o)
                end
            end
        end
        local best
        for _, t in ipairs(order) do if not best or #t.units > #best.units then best = t end end
        if best then
            local tok, ship, id = s(best.occ.t), "", ""
            for _, o in ipairs(type(A._corpsOfficersAll) == "table" and A._corpsOfficersAll or {}) do
                if s(o.token) == tok then ship, id = s(o.ship), s(o.id) break end
            end
            return { top = true, token = tok, name = s(best.occ.n), ship = ship, id = id, units = best.units }
        end
    end
    local g = pick.group
    local rawAll = { g.lead }
    for _, o in ipairs(g.with) do rawAll[#rawAll + 1] = o end
    local all = {}
    for _, o in ipairs(rawAll) do
        if A.StoryOfficerEligible(o) then all[#all + 1] = o end
    end
    if #all == 0 then return nil end
    local lead, leadN = all[1], -1
    for _, o in ipairs(all) do
        local n = 0
        if A.RankEffective and A.RankN then
            local ok, key, src = pcall(A.RankEffective, o.token, nil)
            if ok and key and src ~= "none" then local okN, k = pcall(A.RankN, key) ; n = (okN and tonumber(k)) or 0 end
        end
        n = n * 1000 + (tonumber(o.subs) or 0)
        if n > leadN then lead, leadN = o, n end
    end
    local mine, others = {}, {}
    for _, o in ipairs(all) do
        if o ~= lead then
            if seatedUnder(o.token, lead.token) then mine[#mine + 1] = o else others[#others + 1] = o end
        end
    end
    return { top = false, token = s(lead.token), name = s(lead.name), ship = s(lead.ship), id = s(lead.id), units = { lead },
             mine = mine, others = others, sector = g.sector, realm = s(lead.realm) }
end
local function unitLine(o) return o.ship .. " (" .. styled(o.token, (o.name ~= "") and o.name or "her captain") .. ")" end
local function unitList(list)
    local out = {}
    for _, o in ipairs(list) do out[#out + 1] = unitLine(o) end
    return table.concat(out, ", ")
end
-- pure: the message (aic_voice.lua A.Voice)
function A.StoryAskMessage(pick, t)
    local plan = pick.plan
    local sd = A.StoryAskSender(pick)
    if not sd then return nil end
    local who = styled(sd.token, (sd.name ~= "") and sd.name or ("The officer commanding " .. sd.ship))
    local state = (pick.ch == 2) and " stand under an ultimatum" or " are at war"
    local conflict = (pick.ch == 2) and (plan.a .. " and " .. plan.b .. " stand under an ultimatum and may be at war within the day (" .. plan.name .. ").")
        or (plan.a .. " and " .. plan.b .. " are now at war (" .. plan.name .. ").")
    local facts, body
    if sd.top then
        local by, order = {}, {}
        for _, o in ipairs(sd.units) do
            local k = o.sector .. "|" .. o.realm
            if not by[k] then by[k] = { sector = o.sector, realm = o.realm, list = {} } ; order[#order + 1] = by[k] end
            table.insert(by[k].list, o)
        end
        local where = {}
        for _, g in ipairs(order) do where[#where + 1] = unitList(g.list) .. " in " .. g.sector .. ", space of " .. g.realm end
        facts = { "You are " .. who .. ". Every ship named here is in your chain of command, and you answer to the Commander for them.",
            conflict,
            "Ships of your chain now in their space: " .. table.concat(where, "; ") .. ".",
            "No order of the Commander's covers this. You are asking him for his intent for those ships: stay, stand off, or come home."
                .. " Whatever he decides you will pass down your chain; you are not asking leave to command your own officers.",
            "Give each officer the rank written here. Nobody is called captain unless Captain is the rank written here." }
        body = who .. ": " .. plan.a .. " and " .. plan.b .. state .. ". Ours in their space: " .. table.concat(where, "; ")
            .. ". Requesting your intent - stay, stand off, or come home."
    else
        facts = { "You are " .. who .. ", commanding " .. sd.ship .. ", now in " .. s(sd.sector) .. " - space of " .. s(sd.realm) .. ".",
            conflict }
        body = who .. ", " .. sd.ship .. " in " .. s(sd.sector) .. ": " .. plan.a .. " and " .. plan.b .. state .. "."
        if #sd.mine > 0 then
            facts[#facts + 1] = "Under your own command there: " .. unitList(sd.mine) .. ". They are yours to move; you need nobody's leave for that."
            body = body .. " Under my command here: " .. unitList(sd.mine) .. "."
        end
        if #sd.others > 0 then
            facts[#facts + 1] = "Also there, NOT under your command: " .. unitList(sd.others) .. ". You do not speak for them and ask nothing on their behalf."
            body = body .. " Also here: " .. unitList(sd.others) .. "."
        end
        facts[#facts + 1] = "No order covers this. You are asking the Commander what he wants of you and your own: stay, stand off, or come home."
        facts[#facts + 1] = "Give each officer the rank written here. Nobody is called captain unless Captain is the rank written here."
        body = body .. " Requesting orders - stay, stand off, or come home."
    end
    local rank = A.StoryRankTitle(sd.token)
    return { family = "story", speaker = { token = (sd.token ~= "") and sd.token or nil, name = (sd.name ~= "") and sd.name or who,
            role = (rank ~= "") and rank or "an officer of the commander's", officer = true },
        facts = facts, brief = sd.top and "Ships of your chain sit where two realms are about to fight, and you are asking the Commander for his intent."
            or "Your ship sits where two realms are about to fight, and you are asking the Commander for orders.",
        plain = { title = "ORDERS REQUESTED - " .. who, body = body, sender = who }, record = body, sender = who, priority = "high",
        key = "storyask|" .. s(plan.id) .. "|" .. tostring(pick.ch), _sender = sd }
end
function A.StoryAskTick(tn)
    if tonumber(A.STORY.on) == 0 or tonumber(A.STORY.asks) == 0 or type(A._story) ~= "table" then return nil end
    tn = tonumber(tn) or now()
    local pick = A.StoryAskPick(A._story.arcs, (A.HubFactions and A.HubFactions()) or {}, A._corpsOfficersAll, tn, A._story.askedAt, A.STORY_K.askEvery)
    if not pick then return nil end
    local msg = A.StoryAskMessage(pick, tn)
    if not msg then return nil end
    if A.Voice then pcall(A.Voice, msg)
    elseif AddUITriggeredEvent then pcall(AddUITriggeredEvent, "ai_influence", "comms_incoming",
        { title = msg.plain.title, body = msg.plain.body, sender = msg.plain.sender, priority = "high", cmdid = "" }) end
    pick.arc.askedCh, A._story.askedAt = pick.ch, tn
    save()
    log("STORY ASK " .. s(pick.arc.id) .. " " .. s(pick.arc.name) .. ": " .. msg.plain.sender .. " asks for orders ("
        .. (msg._sender.top and ("top of the chain, for " .. #msg._sender.units .. " ship(s)") or "the officer on the spot") .. ")")
    return msg
end

-- ---------------------------------------------------------------- the wrapper: every world event also reaches the storylines
if A.AddWorldEvent and not A._storyWrapped then
    A._storyWrapped = true
    local orig = A.AddWorldEvent
    A.AddWorldEvent = function(evts, kind, a, b, to, day, extra)
        local r = orig(evts, kind, a, b, to, day, extra)
        if tonumber(A.STORY.on) ~= 0 then
            a, b = realmName(a), realmName(b)   -- 855: the story names realms as the game does, never by id
            local ex = type(extra) == "table" and extra or {}
            local vis = s(ex.vis)
            -- 474 FIX (Codex, source 346): only a public event is a storyline beat - the ledger's own rule (vis nil or public)
            if vis ~= "" and vis ~= "public" then
                log("beat skipped - not public (" .. vis .. ")")
            elseif not A._storyLoaded then
                -- 474 FIX2: the stored stories are not read yet - the beat waits for them (never longer than 120 s)
                local tn = now()
                A._storyQSince = A._storyQSince or tn
                if tn - A._storyQSince > 120 then
                    A._storyLoaded = true
                    log("storylines: the stored stories never arrived in 120 s - going on without them")
                    A.StoryDrainQueue()
                    pcall(A.StoryBeat, kind, a, b, to, ex.st, ex.sec)
                else
                    A._storyQ = A._storyQ or {}
                    if #A._storyQ < 40 then A._storyQ[#A._storyQ + 1] = { kind, a, b, to, ex.st, ex.sec, tn } end
                end
            else
                local ok, e = pcall(A.StoryBeat, kind, a, b, to, ex.st, ex.sec)
                if not ok then log("beat failed: " .. tostring(e)) end
                if ok and type(e) == "table" then pcall(A.StoryFeatureTick) end   -- S3: a new beat may be the one that calls you
                if ok and type(e) == "table" and A.StoryAskTick then pcall(A.StoryAskTick) end   -- 555
            end
        end
        return r
    end
end
if A.GuardStore then A.GuardStore(TOKEN, save, A.StoryHydrate) end
log("aic_storylines.lua loaded (" .. ((tonumber(A.STORY.on) == 0) and "off" or ((tonumber(A.STORY.on) == 2) and "featured word" or "board")) .. ")")
