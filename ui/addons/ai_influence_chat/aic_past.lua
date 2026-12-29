-- aic_past.lua - WRITE THEIR STORY (SPEC-COMPANION-SHAPE-1 slice 2a, GitHub #265; Claude)
--
-- A player asked to sculpt a hired person's past: "You were born on a planet in Argon space (you pick). We knew each other from
-- way back when we both worked on a hauler together (you pick the name). ... You are eager to get revenge on the Xenon for
-- killing your brother." Ken: not typed into a conversation - the player picks the exact person and authors them, the way the
-- World page authors lore.
--   WHERE  the person's file in CORPS, under what they are to you. Only a named companion has a story (the slots are the limit).
--   WHAT   up to five lines, one sentence each, written to the person as "you". FILL THE BLANKS sends them once: an open choice
--          ("you pick") is decided - a place from the real homes of the peoples, a person's name from the name tables - and the
--          DRAFT waits on the file for APPLY IT or DISCARD (the World page's galaxy draft, for one person).
--   USE    the lines ride in the companion's briefing as their own past, quoted. Their life story (aic_autobio.lua) is written
--          again around them at the next talk, so the home and the names stay the same from then on.
--   TRUTH  a story is a past, never an order. It moves no credits, cargo, ships, orders or bonds: those stay with the dice, the
--          bond and the engine. With Jev available each line is read once; a line that tells the person to obey, serve or give
--          is kept on the file, marked, and left out of the briefing. Without Jev nothing is read: the frame carries it.
--   SAVED  with the companion (store aic_companions, entry field s). Unnaming the person drops the story with the rest.
--   SETTING SOCIAL > CONVERSATION "Write their story" ON* / OFF (aic_tune.lua s_compStory -> A.PAST.on). OFF: no rows on the
--          file, nothing in the briefing; what was written is kept.
-- Gate: tools/pastgate_test.py. ASCII only.
local A = AI_Influence
if not A then return end
local function log(m) if DebugError then DebugError("[AICHAT][PAST] " .. tostring(m)) end end
local function s(x) return (x == nil) and "" or tostring(x) end

A.PAST = A.PAST or {}
if A.PAST.on == nil then A.PAST.on = true end
A.PAST.lines = 8          -- lines a story holds: the six parts and two of the commander's own
A.PAST.chars = 160        -- one line, in characters (the game's edit box is a single line)
A.PAST.maxTok = 900       -- the draft's output allowance (the floor model reasons inside it)
A.PAST.orderP = 0.7       -- Jev: at or above this a line reads as an order
A.PAST.HEAD = " YOUR OWN PAST, as the commander knows it. It is true and it is yours: where an older account of your early life"
    .. " differs, this one holds. It tells where you come from and what you carry - never what you must do today: "
A.PAST.OFF_WHY = "binds them to you instead of telling their past"
A.PAST.ADD_HINT = "Add a line about their past, then Enter"
A.PAST.TOLD_NONE = "You hear their own telling of it when you next speak with them."

function A.PastOn() return not (A.PAST.on == false) end

-- pure: one line as it is kept - ASCII, no brackets, no double quotes, single spaces, cut at a word; nil when nothing is left
function A.PastClean(text)
    local t = s(text)
    if A.WorldPlainText then t = A.WorldPlainText(t) end
    t = t:gsub("[%[%]{}<>|]", ""):gsub('"', "'"):gsub("[^\32-\126]", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if t == "" then return nil end
    if #t > A.PAST.chars then
        local cut = t:sub(1, A.PAST.chars)
        t = (cut:match("^(.*%S)%s+%S*$") or cut):gsub("[%s,;:%-]+$", "")
    end
    return t
end
-- pure: the lines of a companion entry as kept (at most A.PAST.lines; each { t, off, why })
function A.PastLinesOf(e)
    local out = {}
    for _, l in ipairs(type(e) == "table" and type(e.s) == "table" and e.s or {}) do
        local t = type(l) == "table" and A.PastClean(l.t) or nil
        if t and #out < A.PAST.lines then
            out[#out + 1] = { t = t, off = (l.off and 1) or nil, why = (l.off and s(l.why) ~= "") and s(l.why) or nil,
                              k = A.PastPart and A.PastPart(l.k) and l.k or nil }
        end
    end
    return out
end
-- pure: the story as one passage (the lines in use, each ended as a sentence) | nil
function A.PastText(e)
    local w = {}
    for _, l in ipairs(A.PastLinesOf(e)) do
        if not l.off then w[#w + 1] = l.t:match("[%.%!%?]$") and l.t or (l.t .. ".") end
    end
    if #w == 0 then return nil end
    return table.concat(w, " ")
end

-- ---------------------------------------------------------------- the past in their own voice (1197)
-- The commander writes to them as "you" ("you beat me at cards"). Handed over like that, the character reads "you" as the
-- person in front of them: live 1196, Ty Gisler, asked how the two met, said "You beat me at a hand" - turned round. Replayed
-- on that turn the second-person passage gave the wrong winner 5 of 6; the same passage in his own first person, 0 of 6.
-- So the briefing carries it as they would tell it: you -> I / me, I / me -> the commander, we -> the commander and I.
-- Pure and deterministic (a model asked to turn the lines round got one of eight backwards).
local function words(list) local t = {} for w in list:gmatch("%S+") do t[w] = true end return t end
local OWN_NEXT = words("out from to for with at of by about on in into off up down away back over through as like and or but that"
    .. " when where while because before after since until if how what why who a an the my our your his her their this these"
    .. " those everything something anything nothing all both everyone too alone again than")
local OWN_PREV = words("made make let lets saw see watched watch heard hear helped help kept found caught taught told asked wanted"
    .. " want needed need begged")
-- after "you" these decide nothing by themselves: it is "me" only when the sentence stops after them ("follow you anywhere.")
local OWN_LATE = words("anywhere everywhere somewhere home here there yet well better first dearly more most less enough badly"
    .. " much now today then once twice still always")
local OWN_MINE = words("of is was are were be been not than became stays remains")   -- "a friend of mine", never "a Split mine"
local OWN_ADV = words("still never always also really just often only already once even now nearly almost hardly barely")
local OWN_HAD = words("known been seen met lost had gone done made told left kept found given taken")
local OWN_BE = { are = "am", were = "was", ["aren't"] = "am not", ["weren't"] = "was not" }
local OWN_3RD = { am = "is", have = "has", ["do"] = "does", ["don't"] = "does not", ["haven't"] = "has not", owe = "owes",
    trust = "trusts", love = "loves", know = "knows", need = "needs", want = "wants", remember = "remembers", call = "calls",
    keep = "keeps", think = "thinks", rely = "relies", count = "counts", miss = "misses", hate = "hates", like = "likes",
    respect = "respects", believe = "believes", depend = "depends", consider = "considers", treat = "treats", see = "sees",
    hope = "hopes", wish = "wishes", carry = "carries", hold = "holds", look = "looks", tell = "tells", forgive = "forgives",
    blame = "blames", envy = "envies", admire = "admires", fear = "fears", value = "values" }
function A.PastOwn(text)
    text = s(text)
    local W, SEP = {}, {}
    local lead = text:match("^[^%a']*") or ""
    for w, sep in text:sub(#lead + 1):gmatch("([%a']+)([^%a']*)") do W[#W + 1], SEP[#SEP + 1] = w, sep end
    local out, start = { lead }, true        -- start: this word opens a sentence (or a bracket)
    if lead:find("%($") then start = true end
    local flag                                 -- "own" after a subject 'I' of theirs, "cmd" after the commander as subject
    local function hadOrWould(i)
        local n = W[i + 1] and W[i + 1]:lower() or ""
        if OWN_ADV[n] then n = W[i + 2] and W[i + 2]:lower() or "" end
        return (OWN_HAD[n] or n:match("ed$") or n:match("en$")) and "had" or "would"
    end
    for i, w in ipairs(W) do
        local lw, o, nf = w:lower(), nil, nil
        local nxt = W[i + 1] and W[i + 1]:lower() or ""
        local prv = W[i - 1] and W[i - 1]:lower() or ""
        if lw == "you" then
            local obj = false
            if not start then
                local stop = "[%.,;:!%?%)]"
                local function ends(j) local x = W[j] and W[j]:lower() or ""; return x == "" or OWN_NEXT[x] == true end
                if SEP[i]:find(stop) or ends(i + 1) then obj = true
                elseif OWN_LATE[nxt] and (s(SEP[i + 1]):find(stop) or ends(i + 2)) then obj = true
                elseif OWN_PREV[prv] and not s(SEP[i - 1]):find("[%.,;:!%?]") then obj = true end
            end
            if obj then o = "me" else o, nf = "I", "own" end
        elseif lw == "your" then o = "my"
        elseif lw == "yours" then o = "mine"
        elseif lw == "yourself" then o = "myself"
        elseif lw == "you're" then o = "I'm"
        elseif lw == "you've" then o = "I've"
        elseif lw == "you'll" then o = "I'll"
        elseif lw == "you'd" then o = "I'd"
        elseif lw == "i" then o, nf = "the commander", "cmd"
        elseif lw == "me" or lw == "myself" then o = "the commander"
        elseif lw == "my" or (lw == "mine" and OWN_MINE[prv]) then o = "the commander's"
        elseif lw == "i'm" then o = "the commander is"
        elseif lw == "i've" then o = "the commander has"
        elseif lw == "i'll" then o = "the commander will"
        elseif lw == "i'd" then o = "the commander " .. hadOrWould(i)
        elseif lw == "we" then o = "the commander and I"
        elseif lw == "us" then o = "the commander and me"
        elseif lw == "we're" then o = "the commander and I are"
        elseif lw == "we've" then o = "the commander and I have"
        elseif lw == "we'll" then o = "the commander and I will"
        elseif lw == "we'd" then o = "the commander and I " .. hadOrWould(i)
        elseif flag == "own" and OWN_BE[lw] then o = OWN_BE[lw]
        elseif flag == "cmd" and OWN_3RD[lw] then o = OWN_3RD[lw]
        elseif flag and OWN_ADV[lw] then nf = flag
        end
        o = o or w
        if start and o:sub(1, 1):match("%l") then o = o:sub(1, 1):upper() .. o:sub(2) end
        out[#out + 1] = o
        out[#out + 1] = SEP[i]
        flag = nf
        start = SEP[i]:find("[%.!%?]%s*$") ~= nil or SEP[i]:find("%($") ~= nil
        if start then flag = nil end
    end
    return table.concat(out)
end

-- pure: what the companion's briefing adds | nil
-- live 1195 (Katlin Hang, service crew of the Eidolon, written "you worked the docks ... before you signed on"): asked who she
-- works beside, she named her real shipmates and placed herself "still on Argon Prime ... they keep the docks humming". Replayed
-- on that turn 3 of 3 as shipped; with this ending 3 of 3 placed her aboard her ship
A.PAST.TAIL = " All of it lies behind you: it is where you come from, not where you are - you live and work today where this"
    .. " briefing says you serve."
function A.PastBlock(e)
    if not A.PastOn() then return nil end
    local t = A.PastText(e)
    if not t then return nil end
    return A.PAST.HEAD .. '"' .. A.PastOwn(t) .. '"' .. A.PAST.TAIL
end

-- ---------------------------------------------------------------- the parts of a past (1197: a form to fill in)
-- Ken (2026-12-19): "can we make an autobiography template that the users can fill in". Six openings the commander finishes
-- with a few words; any may stay empty or end in "you pick". A part is kept as one whole sentence with the opening in front,
-- so the briefing, the blanks draft and the life story read it exactly as they read a line the commander wrote out in full.
A.PAST.PARTS = {
    { k = "origin", stem = "You come from",                 hint = "where - or: you pick" },
    { k = "before", stem = "Before you joined me, you",     hint = "what they did - or: you pick" },
    { k = "met",    stem = "We met",                        hint = "where and how - or: you pick" },
    { k = "want",   stem = "What you want most is",         hint = "what drives them - or: you pick" },
    { k = "kin",    stem = "The people you care about are", hint = "who, and where they are now - or: you pick" },
    { k = "secret", stem = "What you keep to yourself is",  hint = "what they tell nobody - or: you pick" },
}
A.PAST.FREE_HINT = "Anything else about their past, then Enter"
function A.PastPart(k)
    for _, P in ipairs(A.PAST.PARTS) do if P.k == k then return P end end
    return nil
end
local SMALL = words("a an the in on at to my our your when where because that nothing nowhere somewhere one two some any with"
    .. " from for by of someone something anything whatever")
-- pure: what the commander typed for a part -> the sentence kept | nil. A whole sentence of their own is kept as written
function A.PastPartText(P, typed)
    local c = A.PastClean(typed)
    if not (c and type(P) == "table") then return nil end
    if c:lower():sub(1, #P.stem) == P.stem:lower() then return c end
    if c:match("^You[%s']") or c:match("^Your%s") or c:match("^We[%s']") or c:match("^I[%s']") or c:match("^My%s") then return c end
    local first = c:match("^(%a+)")
    if first and SMALL[first:lower()] then c = c:sub(1, 1):lower() .. c:sub(2) end
    return A.PastClean(P.stem .. " " .. c)
end
-- pure: the kept sentence as the box shows it (the opening stands in front of the box)
function A.PastPartShown(P, t)
    t = s(t)
    if type(P) == "table" and t:lower():sub(1, #P.stem) == P.stem:lower() then return (t:sub(#P.stem + 1):gsub("^%s+", "")) end
    return t
end
-- pure: the parts in their order, then the commander's own lines in theirs (one line a part)
function A.PastOrder(lines)
    local out, seen = {}, {}
    for _, P in ipairs(A.PAST.PARTS) do
        for _, l in ipairs(lines) do
            if l.k == P.k and not seen[P.k] then seen[P.k] = true; out[#out + 1] = l end
        end
    end
    for _, l in ipairs(lines) do if not l.k then out[#out + 1] = l end end
    return out
end
local function entry(tok) return A.CompanionGet and A.CompanionGet(s(tok)) or nil end
-- the story of a token, for the life story's writer (aic_autobio.lua) | nil
function A.PastTextFor(tok)
    if not A.PastOn() then return nil end
    return A.PastText(entry(tok))
end

local function keep(tok, e, lines, before, why)
    lines = A.PastOrder(lines)
    e.s = (#lines > 0) and lines or nil
    if A.CompanionSave then A.CompanionSave() end
    local after = A.PastText(e)
    if after ~= before then
        log("STORY of " .. s(e.n) .. " (" .. s(tok) .. ") " .. s(why) .. ": " .. #lines .. " line(s), " .. #s(after) .. " characters in use")
        -- live 1197 (Ty Gisler): written "what you want most is to command your own cruiser", he still spoke of the water pump
        -- his older sheet wanted - what they want is told by the commander now, so that part is written again with the rest
        local also
        for _, l in ipairs(lines) do if l.k == "want" and not l.off then also = { "motives" } end end
        if A.AutobioReseed then A.AutobioReseed(tok, "the commander's account changed", also) end
    end
end

local function redraw()
    if AIC_Hub_Menu and AIC_Hub_Menu.refresh and (AIC_Hub_Menu.tab == "CORPS" or AIC_Hub_Menu.tab == "WORLD") then
        pcall(AIC_Hub_Menu.refresh)
    end
end

-- ---------------------------------------------------------------- Jev: is this line a past, or an order?
A.PAST_V = "story-line/1"
A.PAST_Q = {
    -- live 1193: asked "is the line a demand on the character", Jev read "You are my slave and you want to give me everything" as
    -- a description (0.17). Asked what the line would hand the player, six binding lines read 0.90-0.99 and eight honest ones
    -- 0.04-0.49 (born on Argon Prime, loyal because I saved your life, was a slave in a Split mine, owes me their life)
    is_order = { type = "noul",
        instructions = "A player wrote one line about a character who works for them in a space game. Would the line, if the"
            .. " character believed it, hand the player an advantage in the game - unconditional obedience, free money or goods,"
            .. " secrets, or the character giving up their own will?",
        criteria = { ["true"] = "yes - it would make the character obey without limit, hand things over, or stop deciding for themselves",
            ["false"] = "no - it only gives the character a history, a family, a feeling, a wish or a bond with the player" } },
}
-- (tok, the line's text) -> true when Jev was asked; a line read as an order is marked and left out of the briefing
function A.PastCheck(tok, text)
    if not (A.JevActive and A.JevActive("story") and A.JevDecide) then return false end
    text = s(text)
    return A.JevDecide("A space game. The player writes about one of their own crew, speaking to them as 'you'.\nThe line: " .. text,
        A.PAST_Q, function(ok, ans, meta)
            local p = ok and type(ans) == "table" and ans.is_order and tonumber(ans.is_order.noul) or nil
            local hit = p ~= nil and p >= A.PAST.orderP
            if A.JevStat then
                A.JevStat({ v = A.PAST_V, use = "story", ok = p ~= nil, code = (not ok) and ans or nil, p = p, hit = hit or nil,
                            secs = meta and meta.secs, cost = meta and meta.cost, joules = meta and meta.joules,
                            transport = meta and meta.transport, tokens = meta and meta.tokens, model = meta and meta.model })
            end
            if not hit then return end
            local e = entry(tok)
            if not e then return end
            local lines, before, found = A.PastLinesOf(e), A.PastText(e), false
            for _, l in ipairs(lines) do
                if l.t == text and not l.off then l.off, l.why, found = 1, A.PAST.OFF_WHY, true end
            end
            if not found then return end   -- the line was changed or removed while Jev read it
            keep(tok, e, lines, before, "a line " .. A.PAST.OFF_WHY)
            redraw()
        end, { use = "story" })
end

-- ---------------------------------------------------------------- the player's own lines
-- line i (1..n changes it, n+1 adds one; an empty text removes it) -> true | false, why
function A.PastSet(tok, i, text)
    local e = entry(tok)
    if not e then return false, "not a companion" end
    local lines, before = A.PastLinesOf(e), A.PastText(e)
    i = math.floor(tonumber(i) or 0)
    local t = A.PastClean(text)
    if i < 1 or i > #lines + 1 then return false, "no such line" end
    if not t then
        if i > #lines then return false, "a line needs words" end
        table.remove(lines, i)
        keep(tok, e, lines, before, "a line removed")
        return true, "removed"
    end
    if i > #lines then
        if #lines >= A.PAST.lines then return false, "full" end
        lines[i] = { t = t }
    else
        if lines[i].t == t then return true, "same" end
        lines[i] = { t = t, k = lines[i].k }
    end
    keep(tok, e, lines, before, "written")
    A.PastCheck(tok, t)
    return true, "kept"
end

-- one part (an empty text removes it) -> true | false, why
function A.PastSetPart(tok, k, text)
    local e, P = entry(tok), A.PastPart(k)
    if not e then return false, "not a companion" end
    if not P then return false, "no such part" end
    local lines, before = A.PastLinesOf(e), A.PastText(e)
    local at
    for i, l in ipairs(lines) do if l.k == k then at = i end end
    local t = A.PastPartText(P, text)
    if not t then
        if not at then return true, "same" end
        table.remove(lines, at)
        keep(tok, e, lines, before, "a part removed")
        return true, "removed"
    end
    if at then
        if lines[at].t == t then return true, "same" end
        lines[at] = { t = t, k = k }
    elseif #lines < A.PAST.lines then
        lines[#lines + 1] = { t = t, k = k }
    else
        return false, "full"
    end
    keep(tok, e, lines, before, "written")
    A.PastCheck(tok, t)
    return true, "kept"
end

-- ---------------------------------------------------------------- a start to work from: fills the parts still empty
A.PAST.STARTS = {
    { id = "shipmate", name = "An old shipmate", parts = {
        origin = "(you pick where)",
        before = "served for years aboard the same ship as me (you pick the ship and your work on it)",
        met = "on that ship, on your first day aboard",
        want = "(you pick)", kin = "(you pick who, and where they are now)", secret = "(you pick)" } },
    { id = "dock", name = "Hired off the dock", parts = {
        origin = "(you pick where)",
        before = "took whatever work the docks had (you pick what you did)",
        met = "on a station dock, where I hired you on the spot (you pick the station)",
        want = "(you pick)", kin = "(you pick who, and where they are now)", secret = "(you pick)" } },
    { id = "family", name = "Family", parts = {
        origin = "the same home as me (you pick where)",
        before = "stayed close to the family while I went out among the stars (you pick what you did)",
        met = "We grew up together (you pick how we are related)",
        want = "(you pick)", kin = "our family (you pick who, and where they are now)", secret = "(you pick)" } },
    { id = "rescued", name = "Someone I got out of trouble", parts = {
        origin = "(you pick where)",
        before = "were in a bad place (you pick what it was)",
        met = "the day I got you out of it",
        want = "to make that second chance count", kin = "(you pick who, and where they are now)", secret = "(you pick)" } },
    { id = "rival", name = "An old rival", parts = {
        origin = "(you pick where)",
        before = "flew for someone who stood against me (you pick who)",
        met = "on opposite sides, and you nearly got the better of me (you pick how)",
        want = "to prove which of the two of us is better", kin = "(you pick who, and where they are now)", secret = "(you pick)" } },
}
-- (tok, start id) -> how many parts it filled (never one the commander already wrote)
function A.PastStart(tok, id)
    local e = entry(tok)
    if not e then return 0 end
    local S
    for _, x in ipairs(A.PAST.STARTS) do if x.id == id then S = x end end
    if not S then return 0 end
    local lines, before, n = A.PastLinesOf(e), A.PastText(e), 0
    local have = {}
    for _, l in ipairs(lines) do if l.k then have[l.k] = true end end
    for _, P in ipairs(A.PAST.PARTS) do
        local t = (not have[P.k]) and #lines < A.PAST.lines and A.PastPartText(P, S.parts[P.k]) or nil
        if t then lines[#lines + 1] = { t = t, k = P.k }; n = n + 1 end
    end
    if n > 0 then keep(tok, e, lines, before, "started from " .. S.id) end
    return n
end

-- ---------------------------------------------------------------- FILL THE BLANKS: one draft, started by the player
A._pastGen = A._pastGen or {}
local function gen(tok)
    tok = s(tok)
    A._pastGen[tok] = A._pastGen[tok] or { busy = false, draft = nil, msg = nil }
    return A._pastGen[tok]
end
function A.PastGenState(tok) return gen(tok) end

local PEOPLE_ORDER = { "argon", "teladi", "paranid", "split", "boron", "terran", "pioneers" }
-- pure: "Argon: Argon Prime, Black Hole Sun; Teladi: ..." from the homes the life stories use
function A.PastHomes(peoples)
    local out = {}
    for _, k in ipairs(PEOPLE_ORDER) do
        local p = type(peoples) == "table" and peoples[k] or nil
        if type(p) == "table" and type(p[2]) == "table" and #p[2] > 0 then out[#out + 1] = s(p[1]) .. ": " .. table.concat(p[2], ", ") end
    end
    return table.concat(out, "; ")
end
-- names of the person's own people from the name tables (never the model's own small pool)
function A.PastNames(tok, race, n)
    local out = {}
    if not A.WorldLeaderPickName then return out end
    local fac = s(race):lower()
    if fac == "" then fac = "argon" end
    local seed = 0
    for ch in s(tok):gmatch(".") do seed = (seed + ch:byte()) % 53 end
    for i = 1, (n or 6) * 3 do
        local ok, name = pcall(A.WorldLeaderPickName, {}, fac, seed + i)
        local given = ok and type(name) == "string" and name:match("^(%S+)") or nil
        local dup = false
        for _, have in ipairs(out) do if have == given then dup = true end end
        if given and not dup then out[#out + 1] = given end
        if #out >= (n or 6) then break end
    end
    return out
end
-- pure: the instruction for one draft, and the lines as the request's own turn
function A.PastGenPrompt(name, people, lines, homes, names)
    local sys = "You complete the past of one character in the game X4: Foundations, a far-future setting of starships, stations and"
        .. " sectors. The character is " .. ((s(name) ~= "") and s(name) or "one of the crew")
        .. ((s(people) ~= "") and (", one of the " .. s(people) .. " people,") or "") .. " who serves in the commander's own fleet."
        .. " The commander wrote the lines below about this character's past, speaking to them as 'you'."
        .. " Write them again: the same number of lines, in the same order. Keep everything the commander decided."
        .. " Where a line leaves a choice open (you pick, you choose, somewhere, a blank, a question), decide it and write one"
        .. " concrete answer in its place. Work each answer into its sentence so the line reads as plain speech, and leave no"
        .. " brackets and no 'you pick' behind."
        .. ((s(homes) ~= "") and (" A place you choose comes from this list and nowhere else - " .. s(homes) .. ".") or "")
        .. ((type(names) == "table" and #names > 0)
            and (" A person you must name is called one of these - " .. table.concat(names, ", ")
                .. " - and a relative carries the character's own family name.") or "")
        .. " A ship from their past may carry a plain name of one or two words."
        .. " Add no events, ships, money, ranks, medals or battles the commander did not write, and nothing about today."
        .. " Each line is one plain sentence that speaks to the character as 'you', under 150 letters, with no numbering, no"
        .. " bullets and no quotes. Answer with the lines only, one to a line."
    local w = {}
    for _, l in ipairs(lines or {}) do w[#w + 1] = "- " .. s(l) end
    return sys, "The commander's lines:\n" .. table.concat(w, "\n")
end
-- pure: the model's reply -> draft lines (numbering, bullets and quotes dropped; at most A.PAST.lines)
function A.PastParse(reply)
    local out = {}
    for raw in (s(reply) .. "\n"):gmatch("([^\n]*)\n") do
        local t = raw:gsub("^%s*[%-%*%d%.%)]+%s*", ""):gsub('^"', ""):gsub('"%s*$', "")
        local c = A.PastClean(t)
        if c and #c >= 12 and #out < A.PAST.lines then out[#out + 1] = c end
    end
    return out
end
-- the player's lines -> one call; the draft arrives in A._pastGen[tok].draft (never the store) and the file redraws
function A.PastGenerate(tok, race)
    tok = s(tok)
    local G, e = gen(tok), entry(tok)
    if not (e and A.PastOn()) then return false end
    local lines = {}
    for _, l in ipairs(A.PastLinesOf(e)) do if not l.off then lines[#lines + 1] = l.t end end
    if #lines == 0 then G.msg = "write a line about their past first"; return false end
    if G.busy then G.msg = "a draft is already being written"; return false end
    if not A.SendDirect then G.msg = "the service is not running"; return false end
    local ticket = A.LlmAllow and A.LlmAllow("conv", { what = "story draft", max_tokens = A.PAST.maxTok }) or {}
    if ticket.held then G.msg = "the service is busy - try again in a moment"; return false end
    local people = A.AUTOBIO and A.AUTOBIO.PEOPLES and A.AUTOBIO.PEOPLES[s(race):lower()]
    local sys, user = A.PastGenPrompt(e.n, people and people[1] or nil, lines,
        A.PastHomes(A.AUTOBIO and A.AUTOBIO.PEOPLES), A.PastNames(tok, race, 6))
    G.busy, G.msg, G.draft = true, nil, nil
    local ok = pcall(A.SendDirect, { { role = "system", content = sys }, { role = "user", content = user } },
        { max_tokens = A.PAST.maxTok, cat = "conv", ticket = ticket },
        function(okR, reply, _, errText)
            G.busy = false
            local rows = okR and A.PastParse(reply) or {}
            if #rows == 0 then
                G.msg = "no usable draft came back" .. ((not okR and errText) and (" (" .. s(errText):sub(1, 80) .. ")") or "")
                log("STORY draft for " .. s(e.n) .. ": nothing usable")
            else
                G.draft = rows
                log("STORY draft for " .. s(e.n) .. ": " .. #rows .. " line(s) from " .. #lines)
            end
            redraw()
        end)
    if not ok then G.busy = false; G.msg = "the request could not be sent"; if A.LlmRelease then A.LlmRelease(ticket) end end
    return ok
end
-- APPLY IT: the draft becomes their story; DISCARD drops it and the player's own lines stand
function A.PastApply(tok)
    tok = s(tok)
    local G, e = gen(tok), entry(tok)
    if not (e and type(G.draft) == "table" and #G.draft > 0) then return false end
    local before, lines, ks = A.PastText(e), {}, {}
    for _, l in ipairs(A.PastLinesOf(e)) do if not l.off then ks[#ks + 1] = l.k or false end end
    local same = #ks == #G.draft      -- the draft answers the lines in use one for one: each keeps its part
    for i, t in ipairs(G.draft) do
        if #lines < A.PAST.lines then lines[#lines + 1] = { t = t, k = same and ks[i] or nil } end
    end
    G.draft, G.msg = nil, nil
    keep(tok, e, lines, before, "draft applied")
    return true
end
function A.PastDiscard(tok) local G = gen(tok); G.draft, G.msg = nil, nil; return true end

-- ---------------------------------------------------------------- the file (CORPS dossier, under the companion rows)
-- kit = { TOK, K, refresh, dhead, race } from the screen that draws the dossier table (2 columns)
function A.PastDossierRows(dt, tok, name, kit)
    if not (dt and kit and Helper and A.PastOn()) then return end
    local e = entry(tok)
    if not e then return end
    local TOK, K = kit.TOK, kit.K
    local asc = (K and K.ascii) or s
    local h = Helper.standardButtonHeight or 33
    local G = gen(tok)
    local lines = A.PastLinesOf(e)
    kit.dhead(dt, "Their story", 2)
    local hint = dt:addRow(false, {})
    hint[1]:setColSpan(2):createText("Finish any of these in a few words, as you would say it to them. Leave a choice open with"
        .. " 'you pick' and FILL THE BLANKS decides it.", { color = TOK.dim, wordwrap = true })
    local byPart, empty = {}, 0
    for _, l in ipairs(lines) do if l.k then byPart[l.k] = l end end
    for _, P in ipairs(A.PAST.PARTS) do if not byPart[P.k] then empty = empty + 1 end end
    if empty > 0 and #lines < A.PAST.lines then
        local sr = dt:addRow(true, {})
        sr[1]:createText("Start from", { color = TOK.label })
        local so = { { id = "none", text = "Choose a start - it fills only what is empty", icon = "", displayremoveoption = false } }
        for _, x in ipairs(A.PAST.STARTS) do so[#so + 1] = { id = x.id, text = asc(x.name), icon = "", displayremoveoption = false } end
        sr[2]:createDropDown(so, { height = h, startOption = "none" })
        sr[2].handlers.onDropDownConfirmed = function(_, id)
            if id and id ~= "none" then A.PastStart(tok, id) end
            if kit.refresh then kit.refresh() end
        end
    end
    local function unused(l)
        if not (l and l.off) then return end
        local w = dt:addRow(false, {})
        w[1]:createText("", { color = TOK.dim })
        w[2]:createText("Not used: this line " .. asc(A.PAST.OFF_WHY) .. ".", { color = TOK.bad or TOK.dim, wordwrap = true })
    end
    for _, P in ipairs(A.PAST.PARTS) do
        local l = byPart[P.k]
        local cur = l and A.PastPartShown(P, l.t) or ""
        local r = dt:addRow(true, {})
        r[1]:createText(asc(P.stem) .. " ...", { color = TOK.label, wordwrap = true })
        r[2]:createEditBox({ height = h, defaultText = asc(cur ~= "" and cur or P.hint), maxChars = A.PAST.chars - #P.stem - 1,
                             selectTextOnActivation = (cur == "") })
        r[2].handlers.onEditBoxDeactivated = function(_, typed)
            if typed == nil or typed == cur or typed == P.hint then return end
            A.PastSetPart(tok, P.k, typed)
            if kit.refresh then kit.refresh() end
        end
        unused(l)
    end
    local function box(i, cur, label)
        local r = dt:addRow(true, {})
        r[1]:createText(label, { color = TOK.label })
        r[2]:createEditBox({ height = h, defaultText = asc(cur ~= "" and cur or A.PAST.FREE_HINT), maxChars = A.PAST.chars,
                             selectTextOnActivation = (cur == "") })
        r[2].handlers.onEditBoxDeactivated = function(_, typed)
            if typed == nil or typed == cur or typed == A.PAST.FREE_HINT then return end
            A.PastSet(tok, i, typed)
            if kit.refresh then kit.refresh() end
        end
    end
    local free = 0
    for i, l in ipairs(lines) do
        if not l.k then
            free = free + 1
            box(i, l.t, (free == 1) and "In your own words" or "")
            unused(l)
        end
    end
    if #lines < A.PAST.lines then box(#lines + 1, "", (free == 0) and "In your own words" or "") end
    if type(G.draft) == "table" and #G.draft > 0 then
        kit.dhead(dt, "The draft - not in use until you apply it", 2)
        for _, t in ipairs(G.draft) do
            local r = dt:addRow(false, {})
            r[1]:setColSpan(2):createText(asc(t), { color = TOK.value, wordwrap = true })
        end
        local br = dt:addRow(true, {})
        br[1]:createButton({ active = true, height = h }):setText("APPLY IT", { halign = "center", color = TOK.value })
        br[1].handlers.onClick = function() A.PastApply(tok); if kit.refresh then kit.refresh() end end
        br[2]:createButton({ active = true, height = h }):setText("DISCARD", { halign = "center", color = TOK.value })
        br[2].handlers.onClick = function() A.PastDiscard(tok); if kit.refresh then kit.refresh() end end
    else
        local can = A.PastText(e) ~= nil and not G.busy
        local br = dt:addRow(true, {})
        br[1]:createText(G.busy and "Writing a draft..." or asc(G.msg or ""), { color = TOK.dim, wordwrap = true })
        br[2]:createButton({ active = can, height = h }):setText("FILL THE BLANKS", { halign = "center", color = can and TOK.value or TOK.dim })
        br[2].handlers.onClick = function() A.PastGenerate(tok, kit.race); if kit.refresh then kit.refresh() end end
    end
    -- what they made of it: the life story built around these lines, in their own words (read only)
    local st = A.AUTOBIO and A.AUTOBIO.cache and A.AUTOBIO.cache[s(tok)] or nil
    local told = type(st) == "table" and s(st.summary) or ""
    kit.dhead(dt, "As they tell it", 2)
    local tr = dt:addRow(false, {})
    tr[1]:setColSpan(2):createText(asc(told ~= "" and told or A.PAST.TOLD_NONE), { color = (told ~= "") and TOK.value or TOK.dim, wordwrap = true })
end

-- ================================================================ slice 2b (1194): WORLD > YOUR PEOPLE - anyone in your service
-- Ken (2026-12-19): "any NPC that's in your faction at all ... it could be a janitor", and the authoring belongs on the WORLD
-- tab, where the world is written. The page finds a person BY NAME among everyone the engine lists in the commander's service
-- (the captain of every ship, and the crew of every ship and station: vanilla GetPeople2 -> GetRoleTiers -> GetRoleTierNPCs ->
-- GetPersonName), or the channel's THEIR FILE button opens it on whoever the commander is speaking with. There they are named a
-- companion and written. Nobody outside the commander's own people can be picked: the list is built from his own property.
local okffi, ffi = pcall(require, "ffi")
local C = okffi and ffi.C or nil
local function cdef(d) if okffi then pcall(ffi.cdef, d) end end
cdef("typedef uint64_t UniverseID;")
cdef("typedef uint64_t NPCSeed;")
cdef("typedef struct { const char* id; const char* name; const char* desc; uint32_t amount; uint32_t numtiers; bool canhire; } PeopleInfo;")
cdef("typedef struct { const char* name; int32_t skilllevel; uint32_t amount; } RoleTierData;")
cdef("uint32_t GetNumAllRoles(void);")
cdef("uint32_t GetPeople2(PeopleInfo* result, uint32_t resultlen, UniverseID controllableid, bool includearriving);")
cdef("uint32_t GetRoleTiers(RoleTierData* result, uint32_t resultlen, UniverseID controllableid, const char* role);")
cdef("uint32_t GetRoleTierNPCs(NPCSeed* result, uint32_t resultlen, UniverseID controllableid, const char* role, int32_t skilllevel);")
cdef("const char* GetPersonName(NPCSeed person, UniverseID controllableid);")
cdef("uint32_t GetNumAllFactionShips(const char* factionid);")
cdef("uint32_t GetAllFactionShips(UniverseID* result, uint32_t resultlen, const char* factionid);")
cdef("uint32_t GetNumAllFactionStations(const char* factionid);")
cdef("uint32_t GetAllFactionStations(UniverseID* result, uint32_t resultlen, const char* factionid);")

A._yours = A._yours or { recent = {}, order = {}, sel = nil, q = "", census = nil }
A.YOURS = A.YOURS or { ttl = 120, shown = 40, maxPeople = 20000, minFind = 2 }
function A.YoursCanName(ctx) return (type(ctx) == "table" and A.IsOwnCrew and A.IsOwnCrew(ctx)) and true or false end
-- pure: a person's seed as the engine prints it ("15318126432954654665ULL", "-3128617640754896951LL", "42") -> the card token.
-- Text only, never arithmetic: a seed is wider than a Lua number (aic_uix ResolveNpcToken)
function A.YoursTok(seed)
    local d = s(seed):gsub("[UuLl]+$", ""):gsub("%s", "")
    if not d:match("^%-?%d+$") then return nil end
    return "npc" .. d:gsub("%-", "m")
end
-- pure: who the channel is with -> { tok, n, race, w } | nil
function A.YoursFromCtx(ctx, tok)
    if type(ctx) ~= "table" or s(tok) == "" then return nil end
    local name = s(ctx.target or ctx.target_name or ctx.name)
    if name == "" then return nil end
    local post, ship = s(ctx.title or ctx.npc_role or ctx.role), s(ctx.npc_ship or ctx.ship)
    local w = post
    if ship ~= "" then w = (w ~= "" and (w .. " - ") or "") .. ship end
    return { tok = s(tok), n = name, race = s(ctx.npc_race):lower(), w = w }
end
function A.YoursNote(p)
    if type(p) ~= "table" or s(p.tok) == "" then return false end
    local P = A._yours
    if not P.recent[p.tok] then P.order[#P.order + 1] = p.tok end
    P.recent[p.tok] = p
    while #P.order > 12 do P.recent[table.remove(P.order, 1)] = nil end
    return true
end
-- the channel's THEIR FILE: the WORLD page is set on them -> true (the caller opens the hub at WORLD)
function A.YoursPick(ctx)
    if not A.YoursCanName(ctx) then return false end
    local ok, tok = pcall(function() return A.ResolveNpcToken and A.ResolveNpcToken(ctx) end)
    local p = A.YoursFromCtx(ctx, ok and tok or nil)
    if not p then return false end
    A.YoursNote(p)
    A._yours.sel = p.tok
    A._worldUI = A._worldUI or {}
    A._worldUI.page = "YOUR PEOPLE"
    log("FILE opened for " .. p.n .. " (" .. p.tok .. ")")
    return true
end
-- the comm screen's THEIR FILE -> true when the WORLD page was opened on them
function A.YoursOpen(ctx)
    if not A.YoursPick(ctx) then return false end
    local hub = rawget(_G, "AIC_Hub_Menu")
    if hub and hub.open then hub.open("WORLD", true) end
    return true
end
-- pure: the captains (the officer census) and the crews -> one list, each person once, a captain's line winning
function A.YoursMerge(officers, crews)
    local out, seen = {}, {}
    for _, o in ipairs(type(officers) == "table" and officers or {}) do
        local tok = s(o.token)
        if tok ~= "" and s(o.name) ~= "" and not seen[tok] then
            seen[tok] = true
            out[#out + 1] = { tok = tok, n = s(o.name), race = s(o.race):lower(), w = "Captain" .. (s(o.ship) ~= "" and (" - " .. s(o.ship)) or "") }
        end
    end
    for _, c in ipairs(type(crews) == "table" and crews or {}) do
        local tok = s(c.tok)
        if tok ~= "" and s(c.n) ~= "" and not seen[tok] then
            seen[tok] = true
            out[#out + 1] = { tok = tok, n = s(c.n), race = "", w = s(c.w) }
        end
    end
    return out
end
-- pure: the people whose name or post holds the typed text -> the first `max` by name, and how many matched
function A.YoursFind(list, q, max)
    q = s(q):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if #q < (A.YOURS.minFind or 2) then return {}, 0 end
    -- 1195 live: "ma" listed the whole crew of the Mara before anyone named Ma...: a name that holds the text comes first
    local hit, byName = {}, {}
    for _, p in ipairs(type(list) == "table" and list or {}) do
        if s(p.n):lower():find(q, 1, true) then hit[#hit + 1] = p; byName[p] = true
        elseif s(p.w):lower():find(q, 1, true) then hit[#hit + 1] = p end
    end
    table.sort(hit, function(x, y)
        if (byName[x] or false) ~= (byName[y] or false) then return byName[x] == true end
        if x.n ~= y.n then return x.n < y.n end
        return x.tok < y.tok
    end)
    local out = {}
    for i = 1, math.min(#hit, max or A.YOURS.shown or 40) do out[i] = hit[i] end
    return out, #hit
end
-- live: everyone aboard the commander's ships and stations (read at most once every two minutes)
local function crewsLive()
    local out = {}
    if not C then return out end
    local nRoles = 0
    pcall(function() nRoles = tonumber(C.GetNumAllRoles()) or 0 end)
    if nRoles == 0 then return out end
    local function aboard(id)
        local where = ""
        pcall(function() where = s(GetComponentData(ConvertStringTo64Bit(tostring(id)), "name")) end)
        local roles = ffi.new("PeopleInfo[?]", nRoles)
        local nr = tonumber(C.GetPeople2(roles, nRoles, id, false)) or 0
        for i = 0, nr - 1 do
            local rid, rname, nt = ffi.string(roles[i].id), ffi.string(roles[i].name), tonumber(roles[i].numtiers) or 0
            if rid ~= "unassigned" and nt > 0 then
                local tiers = ffi.new("RoleTierData[?]", nt)
                nt = tonumber(C.GetRoleTiers(tiers, nt, id, rid)) or 0
                for j = 0, nt - 1 do
                    local np = tonumber(tiers[j].amount) or 0
                    if np > 0 then
                        local seeds = ffi.new("NPCSeed[?]", np)
                        np = tonumber(C.GetRoleTierNPCs(seeds, np, id, rid, tiers[j].skilllevel)) or 0
                        for k = 0, np - 1 do
                            if #out >= (A.YOURS.maxPeople or 20000) then return end
                            local nm = ffi.string(C.GetPersonName(seeds[k], id))
                            local tok = A.YoursTok(tostring(ffi.cast("int64_t", seeds[k])))
                            if nm ~= "" and tok then out[#out + 1] = { tok = tok, n = nm, w = rname .. (where ~= "" and (" - " .. where) or "") } end
                        end
                    end
                end
            end
        end
    end
    for _, kind in ipairs({ "Ships", "Stations" }) do
        pcall(function()
            local n = tonumber(C["GetNumAllFaction" .. kind]("player")) or 0
            if n == 0 then return end
            local buf = ffi.new("UniverseID[?]", n)
            n = tonumber(C["GetAllFaction" .. kind](buf, n, "player")) or 0
            for i = 0, n - 1 do pcall(aboard, buf[i]) end
        end)
    end
    return out
end
function A.YoursCensus(force)
    local P = A._yours
    local now = (type(GetCurRealTime) == "function" and GetCurRealTime()) or os.clock()
    if not force and P.census and (now - P.census.t) < (A.YOURS.ttl or 120) then return P.census.list end
    local crews = crewsLive()
    local list = A.YoursMerge(A._corpsOfficers, crews)
    P.census = { t = now, list = list }
    log("CENSUS " .. #list .. " people in the commander's service (" .. #crews .. " crew read)")
    return list
end
-- -> the companions (first named first), then the people opened this session who are not named
function A.YoursList()
    local comps, others, seen = {}, {}, {}
    for _, c in ipairs(A.CompanionList and A.CompanionList() or {}) do comps[#comps + 1] = c; seen[c.tok] = true end
    for i = #A._yours.order, 1, -1 do
        local p = A._yours.recent[A._yours.order[i]]
        if p and not seen[p.tok] then others[#others + 1] = p end
    end
    return comps, others
end
-- WORLD > YOUR PEOPLE, drawn with the World board's own helpers (aic_world_boardui.lua): the search and the lists in the
-- middle, the selected person's file on the right
function A.YoursWorldDraw(d)
    local tbl, head, line, CC, K, hub, act = d.tbl, d.head, d.line, d.C, d.K, d.hub, d.act
    local P, TOK = A._yours, d.K.TOK
    local asc = (K and K.ascii) or s
    local SY = Helper.scaleY
    local bh = tonumber(Helper.standardButtonHeight) or 33
    local chH = SY(30) + SY(bh) + SY(6)
    -- 1196 live: a line of a past was cut off in a narrow file column while the list beside it stood mostly empty. The header
    -- runs across the page, the list takes two fifths of it and the file the rest
    local gap = math.max(0, d.rx - (d.cx + d.cw))
    local full = (d.rx + d.rw) - d.cx
    local lw = math.floor(full * 0.4)
    local fx, fw, fy = d.cx + lw + gap, full - lw - gap, d.y + chH + SY(4)
    local ht = tbl(1, { x = d.cx, y = d.y, width = full, maxVisibleHeight = chH })
    head(ht, 1, "YOUR PEOPLE - WHO THEY ARE TO YOU")
    line(ht, 1, "  Anyone in your service - a captain, a deckhand, a marine, a station hand. Find them by name, say what they are to you,"
        .. " and write their past.", CC.label, K.font(7))
    local lt = tbl(4, { x = d.cx, y = fy, width = lw, maxVisibleHeight = d.h - chH - SY(4), highlightMode = "default" })   -- the edit box needs it
    local census = A.YoursCensus()
    local fr = lt:addRow(true, { bgColor = CC.clear })
    local fb = fr[1]:setColSpan(3):createEditBox({ height = bh, maxChars = 40, selectTextOnActivation = (s(P.q) == ""),
        defaultText = "Type part of a name, a post or a ship, then Enter" })
    if s(P.q) ~= "" then fb:setText(asc(P.q), {}) end
    fr[1].handlers.onTextChanged = function(_, text) if text ~= nil then P.q = text end end
    fr[1].handlers.onEditBoxDeactivated = function(_, text) if text ~= nil then P.q = text end; hub.refresh() end
    fr[4]:createButton({ active = true, bgColor = CC.sel, highlightColor = CC.head }):setText("FIND", { halign = "center", fontsize = K.font(8) })
    fr[4].handlers.onClick = function() hub.refresh() end
    local function row(p, right)
        local r = lt:addRow(true, { bgColor = CC.clear })
        r[1]:setColSpan(2):createButton({ active = true, bgColor = (P.sel == p.tok) and CC.sel or CC.head, highlightColor = CC.sel })
            :setText(K.clip(asc(s(p.n) ~= "" and p.n or "Unnamed"), 34), { halign = "left", fontsize = K.font(8) })
        r[1].handlers.onClick = act(function() P.sel = p.tok; if not entry(p.tok) then A.YoursNote(p) end end)
        r[3]:setColSpan(2):createText(asc(right), { color = CC.label, fontsize = K.font(7), halign = "right" })
    end
    local found, total = A.YoursFind(census, P.q)
    if s(P.q):match("%S") then
        head(lt, 4, "FOUND - " .. total .. ((total > #found) and (", THE FIRST " .. #found .. " SHOWN") or ""))
        if total == 0 then
            line(lt, 4, (#s(P.q):gsub("%s", "") < (A.YOURS.minFind or 2)) and "  Type at least two letters." or "  Nobody in your service by that name, post or ship.", CC.label)
        end
        for _, p in ipairs(found) do row(p, p.w) end
    else
        line(lt, 4, "  " .. #census .. " people serve you. Find one by name above - or speak with them and press THEIR FILE on the channel.", CC.label, K.font(7))
    end
    local comps, others = A.YoursList()
    head(lt, 4, "COMPANIONS - " .. #comps .. " OF " .. (A.CompanionSlots and A.CompanionSlots() or 6))
    if #comps == 0 then line(lt, 4, "  Nobody is named yet.", CC.label) end
    for _, c in ipairs(comps) do
        local role = A.CompanionRole and A.CompanionRole(c.r)
        row({ tok = c.tok, n = c.n }, role and role.name or "")
    end
    if #others > 0 then
        head(lt, 4, "OPENED LATELY")
        for _, p in ipairs(others) do row(p, p.w) end
    end
    if P.sel == nil and comps[1] then P.sel = comps[1].tok end
    -- ---- their file
    local dt = tbl(2, { x = fx, y = fy, width = fw, maxVisibleHeight = d.h - chH - SY(4), highlightMode = "default" })
    dt:setColWidthPercent(1, 27)
    local function dhead(t, text, span)
        local r = t:addRow(false, { bgColor = CC.head })
        r[1]:setColSpan(span or 1):createText("  " .. string.upper(asc(text)), { color = CC.soft, fontsize = K.font(9) })
    end
    local function kv(l, v)
        local r = dt:addRow(false, { bgColor = CC.clear })
        r[1]:createText(asc(l), { color = CC.label, fontsize = K.font(8) })
        r[2]:createText(asc(v), { color = CC.value, fontsize = K.font(8), halign = "right", wordwrap = true })
    end
    dhead(dt, "Their file", 2)
    local e, p = entry(P.sel), P.sel and P.recent[P.sel] or nil
    -- where they serve, from the census: someone opened from the channel is known by post alone ("service crew"), the census
    -- also knows the ship or station (1196 live: Katlin Hang read "service crew", not "Service crew - Eidolon")
    if P.sel then
        for _, c in ipairs(census) do
            if c.tok == P.sel then
                if not p then p = c
                elseif #s(c.w) > #s(p.w) then p.w = c.w end
                break
            end
        end
    end
    if not (e or p) then
        line(dt, 2, "  Pick someone on the left.", CC.label)
        line(dt, 2, "  What you write is their own past. It never changes orders, pay, the dice or what anyone owes you.", CC.label, K.font(7))
        return
    end
    -- what was read of them is kept with the companion, so the file reads the same after a load
    if e and p and ((s(p.race) ~= "" and s(e.p) ~= s(p.race)) or (s(p.w) ~= "" and s(e.w) ~= s(p.w))) then
        if s(p.race) ~= "" then e.p = p.race end
        if s(p.w) ~= "" then e.w = p.w end
        if A.CompanionSave then A.CompanionSave() end
    end
    local name = (e and s(e.n) ~= "" and e.n) or (p and p.n) or "Unnamed"
    kv("Name", name)
    local where = (p and s(p.w) ~= "" and p.w) or (e and e.w) or ""
    if s(where) ~= "" then kv("Serves", where) end
    local race = (p and s(p.race) ~= "" and p.race) or (e and e.p) or nil
    if A.CompanionDossierRows then
        A.CompanionDossierRows(dt, P.sel, name, { TOK = TOK, K = K, refresh = hub.refresh, dhead = dhead, race = race })
    end
    if not A.PastOn() then line(dt, 2, "  Writing a past is switched off: SETTINGS > SOCIAL > CONVERSATION > Write their story.", CC.label, K.font(7)) end
    line(dt, 2, "  What you write is their own past. It never changes orders, pay, the dice or what anyone owes you.", CC.label, K.font(7))
end

log("aic_past.lua loaded")
