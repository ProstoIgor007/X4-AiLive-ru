-- aic_memwords.lua - A MEMORY READS LIKE SOMETHING A PERSON REMEMBERS (MEMORY-QUALITY-1, GitHub #272)
--
-- Ken 2026-12-19: "If you ask someone to write down a memory, that's not what our character memories look like ... oh, I
-- remember talking to you. Like, what did we say?" The save_011 audit: 230 of 872 memories were the mod's engine text (ship
-- codes, "hull 99.9843%", "(ECO-986 is not in ARG Fighter Squadron Eclipse Vanguard roster of 2)", SITREP headers); 5 of 45
-- conversation memories never got their summary and read "11 exchanges; attempts: persuade fail". MemProse (#839) catches the
-- shapes it was written for; every new system since has added its own.
--   1. MemAttemptWords: a roll the Commander made reads as what happened between you ("the commander tried to talk me round
--      and I was not moved"). A deception that worked is not in the memory of the one deceived - they never knew. A conversation
--      the model could not summarise (twice) keeps the commander's first words, never "N exchanges" (MemEpisodeFallback).
--   2. MemTidy (read through MemProse, nothing stored changes): a ship's registration in brackets, a decimal percentage, "hit(s)",
--      the "(lost 0, destroyed 1)" of an after-action record.
--   3. MemWords: when a person's card loads for a conversation (MemTend), up to eight of their records still in engine text are
--      retold in ONE background call (upkeep lane, the request governor) as that person would remember them. Code keeps the
--      opening other systems file by ("After the fight (...):", "[tag]"), and checks each retelling before it is kept: no name
--      or number that is not in the record, a "not" stays a "not", no engine text left. The record itself goes to their archive
--      word for word (Long memory still finds it). A retelling that fails a check is not kept; the record stays as it was.
--      Never retold: records other systems read (MemProtected: inquiries, incidents, careers, promises, secrets, deeds...),
--      receipts, summaries and conversation memories.
-- Setting: SOCIAL > CONVERSATION "Memories in their own words" (s_memWords, ON). OFF: records stay as filed.
local A = AI_Influence
if not A then return end
local function log(m) if DebugError then DebugError("[AICHAT][MEMWORDS] " .. tostring(m)) end end

A.MEMWORDS = A.MEMWORDS or { on = true, max = 8, maxLen = 240, tries = 3 }

-- ---------------------------------------------------------------------------------------------------------------------------
-- 1. what the Commander tried, as the other person remembers it
-- the Commander in the third person: a memory is read to the model as the person's own, where "you" is that person
local ATTEMPT = {
    persuade = { "the commander tried to talk me round", { fail = "and I was not moved", partial = "and half convinced me",
        success = "and won me over", exceptional = "and won me over completely" } },
    bribe = { "the commander offered me a bribe", { fail = "and I turned it down", partial = "and I was tempted",
        success = "and I took it", exceptional = "and I took it gladly" } },
    threaten = { "the commander threatened me", { fail = "and it did not frighten me", partial = "and it shook me",
        success = "and it worked", exceptional = "and it frightened me badly" } },
    deceive = { "the commander tried to deceive me", { fail = "and I saw through it", partial = "and I was not sure what to believe" } },
    poach = { "the commander tried to hire me away", { fail = "and I said no", partial = "and I thought about it",
        success = "and I agreed", exceptional = "and I agreed at once" } },
}
local GENERIC = { fail = "and it did not work", partial = "and it half worked", success = "and it worked", exceptional = "and it worked well" }
-- pure: "persuade fail, bribe partial" -> "the commander tried to talk me round and I was not moved; the commander offered me
-- a bribe and I was tempted"
function A.MemAttemptWords(list)
    local out = {}
    for item in (tostring(list or "") .. ","):gmatch("%s*([^,]-)%s*,") do
        local ci, tier = item:match("^(%a+)%s+(%a+)$")
        if ci then
            ci, tier = ci:lower(), tier:lower()
            local a = ATTEMPT[ci]
            if a then
                local how = a[2][tier]
                if how then out[#out + 1] = a[1] .. " " .. how end   -- a deception that worked leaves no memory of a deception
            elseif GENERIC[tier] then
                out[#out + 1] = "the commander tried to " .. ci .. " me " .. GENERIC[tier]
            end
        end
    end
    return table.concat(out, "; ")
end

-- CLOCK-UNITS #268: a conversation's stamp is an HOUR count filed under the word "Day" ("[episode] Day 372" was written 372
-- game hours in), so a memory an hour old read as "Day 372". Read, never stored: how long ago, as a person says it
function A.MemWhen(stamp, now)
    stamp, now = tonumber(stamp), tonumber(now)
    if not stamp or not now or now < stamp then return nil end
    local h = math.floor(now - stamp)
    if h < 1 then return "Just now" end
    if h == 1 then return "An hour ago" end
    if h < 24 then return h .. " hours ago" end
    if h < 48 then return "A day ago" end
    return math.floor(h / 24) .. " days ago"
end
-- pure but for the clock: "[episode] Day 372 at Argon Prime: I told ..." -> "An hour ago at Argon Prime: I told ...". nil when
-- it is not a stamped conversation, or no clock answers (then the old reading stands)
function A.MemEpisodeWhen(t)
    t = tostring(t or "")
    local stamp, where, body = t:match("^%[episode%] Day (%d+) at ([^:]+): (.*)$")
    if not stamp then stamp, body = t:match("^%[episode%] Day (%d+): (.*)$") end
    if not stamp or A.MEMWORDS.on == false then return nil end
    local ok, now = pcall(function() return A.GameDay and A.GameDay() end)
    local when = A.MemWhen(stamp, ok and now or nil)
    if not when then return nil end
    return when .. (where and (" at " .. where) or "") .. ": " .. body
end

-- pure: an episode the model never summarised ("[episode] Day 147 at Argon Prime: 2 exchanges; the player paid 500 credits;
-- attempts: persuade fail") as the person remembers it. nil when it is not one.
function A.MemEpisodeWords(t)
    t = tostring(t or "")
    local where, rest = t:match("^%[episode%] Day %d+ at ([^:]+): %d+ exchanges(.*)$")
    if not where then rest = t:match("^%[episode%] Day %d+: %d+ exchanges(.*)$") end
    if not rest then return nil end
    local parts = { "We talked" .. (where and (" at " .. where) or "") }
    local paid = rest:match("the player paid ([%d,]+) credits")
    if paid then parts[#parts + 1] = "the commander paid " .. paid .. " credits" end
    local att = rest:match("attempts: (.*)$")
    local aw = att and A.MemAttemptWords(att) or ""
    if aw ~= "" then parts[#parts + 1] = aw end
    return table.concat(parts, "; ") .. "."
end

-- pure: when the model cannot summarise a conversation (twice), the memory is still what was said - the commander's own first
-- words, and what they tried - never "N exchanges"
function A.MemEpisodeFallback(stub, turns)
    stub = tostring(stub or "")
    local head = stub:match("^(%[episode%] Day %d+[^:]*:)")
    if not head then return nil end
    local said
    for _, t in ipairs(type(turns) == "table" and turns or {}) do
        if t.role == "user" and tostring(t.text or ""):find("%a") then
            said = tostring(t.text):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
            if #said > 110 then said = said:sub(1, 110):gsub("%s+%S*$", "") .. "..." end
            break
        end
    end
    local parts = { "We talked" }
    if said then parts[#parts + 1] = "the commander began with \"" .. said:gsub("\"", "'") .. "\"" end
    local paid = stub:match("the player paid ([%d,]+) credits")
    if paid then parts[#parts + 1] = "the commander paid " .. paid .. " credits" end
    local att = stub:match("attempts: (.*)$")
    local aw = att and A.MemAttemptWords(att) or ""
    if aw ~= "" then parts[#parts + 1] = aw end
    return head .. " " .. table.concat(parts, "; ") .. "."
end

-- ---------------------------------------------------------------------------------------------------------------------------
-- 2. pure tidying of the engine's marks, read through MemProse (the stored record is untouched)
local NUMW = { [0] = "none", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten" }
local function numw(n) n = tonumber(n) or 0; return NUMW[n] or tostring(n) end
function A.MemTidy(t)
    t = tostring(t or "")
    t = t:gsub("^After the fight %(lost (%d+), destroyed (%d+)%):%s*", function(l, k)
        l, k = tonumber(l) or 0, tonumber(k) or 0
        if l == 0 and k == 0 then return "After a fight in which no ship was lost on either side: " end
        return "After a fight in which we lost " .. numw(l) .. " and destroyed " .. numw(k) .. ": "
    end)
    t = t:gsub("%s*%(%u%u%u%-%d%d%d%)", "")                                     -- "the Mercury Sentinel (KCZ-187)"
    t = t:gsub("(%d+)%.%d+%%", function(i) return i .. "%" end)                 -- "hull 99.9843%" -> "hull 99%"
    t = t:gsub("(%d+) hit%(s%)", function(n) return n .. ((n == "1") and " hit" or " hits") end)
    t = t:gsub("(%d+) ship%(s%)", function(n) return n .. ((n == "1") and " ship" or " ships") end)
    return t
end

-- ---------------------------------------------------------------------------------------------------------------------------
-- 3. retelling records still in engine text
local WIRE = { "%u%u%u%-%d%d%d", "%d+%.%d%d+", "SITREP", "//", " | ", "hit%(s%)", "ship%(s%)", "%f[%w]step %d", "REFUSED",
    "ACCEPTED", "AGREED", "goto_", "MoveWait", "[{}<>=]", "%d%d%d%-%d%d%-%d%d", "roster of %d", "CONSOLIDATED", "%d+:%d%d FROM" }
-- pure: does this text still carry the engine's marks? (codes = false: a ship's registration is how the game itself names a ship
-- that has no name, so a retelling may keep one - never its brackets, decimals or list marks)
function A.MemWire(t, codes)
    t = tostring(t or "")
    for i, p in ipairs(WIRE) do
        if (i > 1 or codes ~= false) and t:find(p) then return true end
    end
    return false
end

-- openings code finds a record by (aic_board.lua reads "^After the fight"; a [tag] is filed by): kept word for word, only what
-- follows is retold. Any other opening ("Orders of mine that could not be carried out:") goes to the model WITH the record - the
-- replay of 1185 showed the floor model turning "the attack on X (no enemies)" into "I attacked X" once it lost its opening.
local LEADS = { "^(After the fight %b():%s*)", "^(%[[%w%s]+%]%s*)" }
function A.MemLead(t)
    t = tostring(t or "")
    for _, p in ipairs(LEADS) do
        local l = t:match(p)
        if l then return l, t:sub(#l + 1) end
    end
    return "", t
end

-- pure: may this memory be retold?
function A.MemWordsFor(f)
    if type(f) ~= "table" then return false end
    local c = tostring(f.c or "")
    if c == "receipt" or c == "summary" or c == "secret" or c == "identity" then return false end
    local nar = tonumber(f.nar) or 0
    if nar == 1 or nar <= -(tonumber(A.MEMWORDS.tries) or 2) then return false end
    if A.MemProtected and A.MemProtected(f) then return false end
    local t = tostring(f.t or "")
    if t:find("^%[episode%]") then return false end
    -- a relayed situation report is the duty log, not a memory to retell one by one (a run of them came back as one line,
    -- eight times, in the 1185 replay); slice 3 keeps them apart
    if t:find("SITREP") then return false end
    local _, body = A.MemLead(t)
    return #body >= 12 and A.MemWire(body)
end

-- pure: the newest records still in engine text, at most n
function A.MemWordsPick(card, n)
    local out = {}
    if type(card) ~= "table" or type(card.facts) ~= "table" then return out end
    n = tonumber(n) or A.MEMWORDS.max
    for i = #card.facts, 1, -1 do
        local f = card.facts[i]
        if A.MemWordsFor(f) then
            out[#out + 1] = f
            if #out >= n then break end
        end
    end
    return out
end

-- pure: the request - the floor model retells records reliably when it is given the records and nothing to invent
function A.MemWordsPrompt(name, batch)
    local nm = (name and name ~= "") and name or "the officer"
    local lines = {}
    for i, f in ipairs(batch or {}) do
        local _, body = A.MemLead(tostring(f.t or ""))
        lines[#lines + 1] = i .. ". " .. body:gsub("%s+", " "):sub(1, 420)
    end
    return "Below are records from the service of " .. nm .. ", written by the fleet's systems. In them \"I\", \"my\" and \"mine\""
        .. " are " .. nm .. "; \"the player\" is the commander " .. nm .. " serves, and appears only where a record names the player."
        .. " Retell each one the way " .. nm .. " would remember it: one plain sentence, past tense, first person (\"I could not"
        .. " ...\", \"I reported ...\"). Keep who and what"
        .. " mattered - the people, ships and places by name - and how it ended; an order that could not be carried out was not"
        .. " carried out. Leave out registration codes like ABC-123 (a ship known only by its code is \"a ship\"), percentages to"
        .. " the decimal and list marks. Add nothing that is not in the record. Call the player \"the commander\".\n\nRECORDS:\n"
        .. table.concat(lines, "\n") .. "\n\nReply with one line per record, numbered the same: \"1. ...\". Nothing else."
end

-- pure: the typography models like (a non-breaking hyphen in "QZP\226\128\145776", no-break spaces, curly quotes) in the plain
-- characters the game's fonts and the checks below read
function A.MemPlain(s)
    s = tostring(s or "")
    s = s:gsub("\226\128[\144\145\146\147]", "-"):gsub("\226\128\148", " - "):gsub("\194\160", " "):gsub("\226\128\175", " ")
        :gsub("\226\128\137", " "):gsub("\226\128[\152\153]", "'"):gsub("\226\128[\156\157]", '"'):gsub("\226\128\166", "...")
    return s
end

local FREE = { i = 1, we = 1, the = 1, a = 1, an = 1, my = 1, our = 1, his = 1, her = 1, their = 1, they = 1, it = 1, he = 1,
    she = 1, you = 1, your = 1, commander = 1, ["commander's"] = 1,
    -- a rank written out ("LT" -> "Lieutenant") is not a new name
    lieutenant = 1, captain = 1, admiral = 1, ensign = 1, sergeant = 1, corporal = 1, major = 1, colonel = 1, general = 1,
    governor = 1, officer = 1, pilot = 1, marshal = 1, chief = 1, petty = 1, private = 1, vice = 1, rear = 1 }
local NEG = { "not", "no ", "never", "n't", "fail", "refus", "unable", "none", "nothing", "denied", "declin", "lost", "without",
    "neither", "nor " }
-- pure: keep a retelling only if it holds nothing the record does not. names: what may be named besides the record itself (the
-- rest of the batch - the same person's records: the 1185 replay named "Vanguard" from the record before, the same ship)
function A.MemWordsValid(orig, new, maxLen, names)
    local s = A.MemValid and A.MemValid(A.MemPlain(new))
    if not s then return nil, "unreadable" end
    s = s:gsub("^%d+[%.%)]%s*", "")
    if #s > (tonumber(maxLen) or A.MEMWORDS.maxLen) then return nil, "too long" end
    if A.MemWire(s, false) then return nil, "engine text left" end
    local lo, sl = tostring(orig):lower(), s:lower()
    local known = lo .. " " .. tostring(names or ""):lower()
    for pos, w in s:gmatch("()(%u[%w']*)") do
        local before = s:sub(1, pos - 1)
        local first = before:find("^%s*$") or before:find("[%.!?:;]%s*$")
        local wl = w:lower()
        if not first and not FREE[wl] and not known:find((wl:gsub("'s$", "")), 1, true) then return nil, "a name not in the record: " .. w end
    end
    for d in s:gmatch("%d+") do
        if not tostring(orig):find(d, 1, true) then return nil, "a number not in the record: " .. d end
    end
    -- live 1185 (Meli Noore): "Orders of mine that could not be carried out: prospect (...)" came back as "the commander could not
    -- carry it out" - the commander is in a retelling only when the record has the player or the commander in it
    if sl:find("commander", 1, true) and not (lo:find("player", 1, true) or lo:find("commander", 1, true)) then
        return nil, "the commander is not in the record"
    end
    local negO, negN = false, false
    for _, w in ipairs(NEG) do
        if lo:find(w, 1, true) then negO = true end
        if sl:find(w, 1, true) then negN = true end
    end
    if negO and not negN then return nil, "the record's 'not' was lost" end
    return s
end

-- the reply lands: each valid retelling replaces its record, the record goes to the archive word for word
function A.MemWordsApply(card, batch, reply)
    local got = {}
    for ln in (tostring(reply or "") .. "\n"):gmatch("([^\n]*)\n") do
        local i, rest = ln:match("^%s*(%d+)[%.%)]%s*(.+)$")
        if i then got[tonumber(i)] = rest end
    end
    local done, kept, said, all = 0, {}, {}, {}
    for _, f in ipairs(batch or {}) do all[#all + 1] = tostring(f.t or "") end
    all = table.concat(all, " ")
    for i, f in ipairs(batch or {}) do
        local t = tostring(f.t or "")
        local lead, body = A.MemLead(t)
        local s, why = nil, "no line"
        if got[i] then s, why = A.MemWordsValid(body, got[i], nil, all) end
        -- one retelling for two different records is the model repeating itself, not a memory of either
        if s and said[s] and said[s] ~= t then s, why = nil, "the same line as another record" end
        if s then said[s] = t end
        -- the card may have changed while the model answered: only a record still word for word as sent is retold
        local live = nil
        for _, g in ipairs(card.facts or {}) do if g.t == t then live = g; break end end
        if live and s then
            kept[#kept + 1] = { t = t, c = live.c, w = live.w, d = live.d, p = live.p }
            live.t, live.nar = lead .. s, 1
            done = done + 1
            log("retold: " .. t:sub(1, 90) .. " -> " .. live.t:sub(1, 120))
        elseif live then
            live.nar = (tonumber(live.nar) or 0) - 1
            log("kept as filed (" .. tostring(why) .. "): " .. t:sub(1, 90))
        end
    end
    if #kept > 0 and A.MemKeepLetGo then A.MemKeepLetGo(card, kept, "retold") end
    return done
end

-- at a card load (MemTend): one background call a day per person, only when they hold engine text
function A.MemWordsTend(card, token, name, day)
    if A.MEMWORDS.on == false or type(card) ~= "table" or not A.SendDirect or not A.MemLand then return end
    if day and card.memw == day then return end
    local batch = A.MemWordsPick(card, A.MEMWORDS.max)
    if #batch == 0 then return end
    card.memw = day
    local sent = {}
    for i, f in ipairs(batch) do sent[i] = { t = f.t } end
    log(tostring(name) .. ": retelling " .. #batch .. " records")
    A.SendDirect({ { role = "system", content = A.MemWordsPrompt(name, batch) } }, { bg = true, max_tokens = 900, role = "upkeep", cat = "conv" }, function(ok, reply)
        if not ok then log("retelling unavailable - the records stay as filed") return end
        A.MemLand(token, function(c)
            -- MemLand hands over the card as it is now: the batch is matched back by its text
            local fresh = {}
            for i, x in ipairs(sent) do fresh[i] = { t = x.t } end
            local n = A.MemWordsApply(c, fresh, reply)
            log(tostring(name) .. ": " .. n .. " of " .. #sent .. " records retold")
        end)
    end)
end

log("aic_memwords.lua loaded")
