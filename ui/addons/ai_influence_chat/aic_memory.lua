-- aic_memory.lua - WHAT A PERSON REMEMBERS READS LIKE A MEMORY (#839) ... AND FADES WITH TIME (#840)
--
-- Ken, 2026-10-26: "Memories need to be summaries of events, not code blocks like I've seen". A scan of save_009 found 82 of
-- 254 stored memories written in the mod's own wire language: "Orders I gave that did NOT happen: step 1 attack to VFK-775:
-- REFUSED - ATTACK REFUSED - no hostiles to ARG Fighter Squadron Nova Vanguard among 221 ship(s) in Argon Prime | step 2 ...",
-- "[approached] ... about: UYA-495 was ordered to goto_sector (Argon Prime) - now on MoveWait", "[episode] Day 0 at Argon
-- Prime: 3 exchanges". The sources now write prose; and every memory shown to the player or given to the model passes through
-- MemProse, so the memories already in a save read as prose too. The stored text keeps its [tag] markers: other modules
-- (boards of inquiry, ROE incidents, temper) read them.
local A = AI_Influence
if not A then return end
local function log(m) if DebugError then DebugError("[AICHAT][MEMORY] " .. tostring(m)) end end

-- the order verbs, as a person would say what was ordered
local function phrase(verb, target, where)
    local v = tostring(verb or ""):lower()
    local t = (target and target ~= "") and target or nil
    local w = (where and where ~= "") and where or nil
    if v == "attack" or v == "engage" or v == "weapons_free" then return t and ("the attack on " .. t) or "the attack" end
    if v == "goto_sector" or v == "move_to" then return "the move to " .. (w or t or "a new position") end
    if v == "dock" or v == "dock_trade" then return "docking" .. (t and (" at " .. t) or "") end
    if v == "hold" then return "holding position" .. (w and (" in " .. w) or "") end
    if v == "patrol" or v == "police" or v == "guard" then return "the patrol" .. (w and (" of " .. w) or (t and (" around " .. t) or "")) end
    if v == "escort" or v == "follow" or v == "cover" then return "escorting " .. (t or "the convoy") end
    if v:match("^deploy_sat") then return "deploying satellites" end
    if v:match("^deploy_beacon") then return "deploying beacons" end
    if v:match("^deploy_probe") then return "deploying probes" end
    if v == "recon" or v == "explore" then return "the reconnaissance" .. (w and (" of " .. w) or "") end
    if v == "search" then return "the search" .. (w and (" of " .. w) or "") end
    if v == "message" then return "carrying a message" end
    if v == "form_up" or v == "wing" then return "forming the wing" end
    if v == "formation" then return "the change of formation" end
    if v:match("trade") or v == "buy" or v == "sell_best" or v == "middleman" then return "the trade run" end
    if v:match("mine") then return "the mining run" end
    if v == "collect" then return "collecting" end
    if v == "withdraw" then return "the withdrawal" end
    if v == "resupply" then return "resupplying" end
    if v == "supply_fleet" or v == "resupply_fleet" then return "ordering replacement ships" end   -- SPEND A: RestockSubordinates
    if v:match("salvage") then return "salvaging" end
    if v == "board" then return "boarding " .. (t or "the target") end
    if v == "delegate" then return "handing the task to " .. (t or "a subordinate") end
    if v == "relieve" then return "relieving " .. (t or "an officer") end
    return v:gsub("_", " ")
end

A.MemPhrase = phrase

-- pure: "deploy_sat, form_up GAP-189" (an order list as the wire writes it) -> "deploying satellites, forming the wing"
function A.MemOrderList(list)
    local out = {}
    for item in (tostring(list or "") .. ","):gmatch("%s*([^,]+),") do
        local v, who = item:match("^([%w_]+)%s*(.-)%s*$")
        if v then out[#out + 1] = phrase(v, (who ~= "" and who:gsub('"', '') or nil)) end
    end
    return table.concat(out, ", ")
end

-- pure: an engine refusal reason, said plainly
function A.MemReason(r)
    r = tostring(r or ""):gsub("^%s+", ""):gsub("%s+$", "")
    for _ = 1, 4 do   -- "AIC ESCORT REJECTED - ", "ATTACK REFUSED - ", "ORDERSET deploy_sat REFUSED - " ...
        -- only an ALL-CAPS status lead ("ATTACK REFUSED - ", "ORDERSET deploy_sat REFUSED - "), never a sentence
        local n = r:gsub("^AIC%s+", ""):gsub("^%u%u%u[%u_]*[%w_ =]-%u%u+ %- ", "")
        if n == r then break end
        r = n
    end
    r = r:gsub("%[([^%]]*)%]", "%1"):gsub("%(s%)", "s")
    r = r:gsub("^no hostiles to .- among %d+ ships? in (.+)$", "no enemies in %1"):gsub("^no hostiles to .*$", "no enemies there")
    r = r:gsub("^station did not resolve: (.-) idcode=.*$", "%1 could not be found"):gsub("^station could not be found: (.-) idcode=.*$", "%1 could not be found")
    r = r:gsub("did not resolve to a player ship", "is not one of our ships"):gsub("did not resolve", "could not be found")
    r = r:gsub(", and no commander to fall back to", ""):gsub(";%s*$", "")
    if not r:find("%l") then return "" end   -- a fragment cut mid-word ("ATTACK REFU") says nothing
    r = r:gsub("^No ", "no "):gsub("^Not ", "not ")
    return r:sub(1, 120)
end

-- pure: one receipt step "step 1 attack to VFK-775: REFUSED - <reason>" -> "the attack on VFK-775 (no enemies in Argon Prime)"
function A.MemStep(step)
    local verb, rest = tostring(step or ""):match("step %d+ ([%w_]+)(.*)$")
    if not verb then return nil end
    local target = rest:match("^ to ([^:]+):") or rest:match("^ ([^:]+):")
    local where = rest:match(" in ([^:]+):")
    local reason = rest:match(": %u+ %- (.*)$") or rest:match(": %u+$") and "" or nil
    if target then target = target:gsub(" in [^:]+$", "") end
    local p = phrase(verb, target, where)
    reason = reason and A.MemReason(reason) or ""
    return p .. ((reason ~= "") and (" (" .. reason .. ")") or "")
end

-- pure: an accepted order as a person knows it ("UYA-495 was ordered to goto_sector (Argon Prime) - now on MoveWait")
function A.MemOrder(cmd, verb, where)
    return "the orders of " .. tostring(cmd) .. ": " .. phrase(verb, nil, where)
end

-- pure: any stored memory -> the sentence a person would say. Markers stay in storage; this is what is read.
function A.MemProse(t)
    t = tostring(t or "")
    -- the receipts of orders that did not happen
    local lead, steps = t:match("^(Orders I gave that did NOT happen): (.*)$")
    if lead then
        local out = {}
        for s in (steps .. " | "):gmatch("(.-) | ") do
            local p = A.MemStep(s)
            if p then out[#out + 1] = p end
        end
        if #out == 0 then return "Some of my orders could not be carried out." end
        return "Orders of mine that could not be carried out: " .. table.concat(out, "; ") .. "."
    end
    -- an order the commander gave in his own words, filed (#579) as an instruction to the model
    local ol = t:match("^The player's order %((.-)%) WAS issued from their own words") or t:match("^The commander's order %((.-)%) WAS issued from their own words")
    if ol then return "The commander gave the order directly: " .. A.MemOrderList(ol) .. ". It is in effect." end
    -- an accepted order, in an agent's approach or a ledger line
    t = t:gsub("(%u%u%u%-%d%d%d) was ordered to ([%w_]+) %(([^)]*)%) %- now on [%w_]+", function(c, v, w) return A.MemOrder(c, v, w) end)
    t = t:gsub("(%u%u%u%-%d%d%d) was ordered to ([%w_]+) %- now on [%w_]+", function(c, v) return A.MemOrder(c, v) end)
    t = t:gsub("about: the orders of", "about the orders of")
    -- an operation plan as the plan text files it: "OPERATION BRIGHT SPARROW (Escort) // PHASE 1 (phase 1) [active] tasks: ..."
    t = t:gsub("OPERATION ([%u%s]+) %(([%w ]+)%)%s*//[^%.]*", function(n, k)
        local nm = n:gsub("%s+$", ""):lower():gsub("(%a)([%w]*)", function(a, b) return a:upper() .. b end)
        return "Operation " .. nm .. " (" .. k:lower() .. ")"
    end)
    t = t:gsub("about: the operation plan", "about the operation plan")
    -- CLAUDE CLOCK-UNITS #268 (aic_memwords.lua): a conversation's "Day N" is an hour count - it reads as how long ago
    local when = A.MemEpisodeWhen and A.MemEpisodeWhen(t)
    if when then t = when end
    -- a leading [marker] is for the code that files it, not for the one who remembers it
    local tag, body = t:match("^%[([%w%s]+)%]%s*(.*)$")
    if tag and body and body ~= "" then t = body:sub(1, 1):upper() .. body:sub(2) end
    -- in a person's memory the player is the commander (#822: player text reads like a game)
    t = t:gsub("the player's", "the commander's"):gsub("the player", "the commander"):gsub("The player", "The commander")
    -- MEMORY-QUALITY-1 #272 the engine's marks every later system added (aic_memwords.lua MemTidy): read, never stored
    if A.MemTidy then t = A.MemTidy(t) end
    return t
end

-- ============================================================================================================================
-- #840 MEMORY FADES WITH TIME (Ken 2026-10-26: "a way to adjust how long NPCs retain their memories for, a setting, with
-- degradation over time condensing their memories"). Bannerlord AI Influence 6.0.2 keeps "Recent Events Lifetime (Days)"
-- (7-90, default 30) and an "Overheard Message Lifespan", checked right before a prompt is sent, and turns every 20 messages
-- into a Memory Book summary. The same here, per card, when the person's card is loaded for a conversation:
--   fresh   (younger than half the span)  kept word for word;
--   fading  (half the span or older)       three or more are CONDENSED by the model into one or two first-person sentences;
--   old     (the span or older)            forgotten - unless heavy (weight 9+): those are condensed, not dropped;
--   a summary fades too: gone after three spans; past six, the two oldest are merged.
-- Never condensed or forgotten: the records other systems file and read (boards of inquiry, ROE incidents, rivals, mentors,
-- appointments, names...) and promises, secrets, identity, career and preferences. The model failing changes nothing.
-- MEM_SPAN = 0 is "forever": no fading at all.
-- MEMORY-KEEP-1 #271 (Ken 2026-12-19: "I shouldn't just stop talking to this person because I'm too busy, or I turn on SETA,
-- and next thing you know, this person doesn't know me anymore"): nothing fades with time by default (0 = FOREVER; was 30).
-- What limits a mind is its size, not the clock: when a card is nearly full its oldest small talk is condensed (MemAge below).
A.MEM = { SPAN_DEFAULT = 0, FULL_ROOM = 3000, MIN_BATCH = 3, MAX_BATCH = 8, MAX_SUMMARIES = 6, HEAVY = 9 }
A.MEM_SPAN = A.MEM_SPAN or A.MEM.SPAN_DEFAULT
local PROTECTED_TAG = { appointment = true, exposed = true, incident = true, ["incident report"] = true, inquiry = true,
    ["inquiry sat"] = true, mentor = true, protege = true, ["passed over"] = true, rival = true, ["rival down"] = true, named = true,
    defected = true, hired = true, doctrine = true, confided = true,
    corrected = true }   -- #884 his own false claim, corrected: a condensation could keep the claim and drop "it did NOT happen"
-- MEMORY-KEEP-1 #271: what you went through together (deed, aic_deeds.lua) never fades either
local PROTECTED_CAT = { promise = true, secret = true, identity = true, career = true, preference = true, deed = true }
-- MEMORY-KEEP-1 #271: what passed between you (relationship: a promotion, help given, a loan, being passed over) is never
-- forgotten, however light - it may still be condensed, so its gist stays in their mind and the card does not fill
local NEVER_FORGOTTEN_CAT = { relationship = true }

-- pure: a memory kept first when a mind is full - a record, a kind that never fades, or what passed between you (#271)
function A.MemKeepFirst(f)
    return A.MemProtected(f) or (type(f) == "table" and NEVER_FORGOTTEN_CAT[tostring(f.c or "")] == true)
end
-- is this card nearly full? (aic_uix.lua CardRoom: the bytes left before its size cap)
function A.MemFull(card)
    if not A.CardRoom then return false end
    local ok, fits, free = pcall(A.CardRoom, card, 0)
    return ok and fits ~= nil and (tonumber(free) or 0) < A.MEM.FULL_ROOM
end
-- pure: is this memory a record something else files by, or a kind that never fades?
function A.MemProtected(f)
    if type(f) ~= "table" then return true end
    if PROTECTED_CAT[tostring(f.c or "")] then return true end
    local tag = tostring(f.t or ""):match("^%[([%w%s]+)%]")
    return tag ~= nil and PROTECTED_TAG[tag] == true
end

-- pure: age a card's memories in place -> { forgot = n, batch = { facts to condense, oldest first }, sums = n }
function A.MemAge(card, today, span)
    local res = { forgot = 0, batch = {}, sums = 0, gone = {} }
    span = tonumber(span) or A.MEM.SPAN_DEFAULT
    if type(card) ~= "table" or type(card.facts) ~= "table" then return res end
    if span <= 0 then
        -- MEMORY-KEEP-1 #271 FOREVER: nothing fades with time. Only a mind that is nearly full condenses - its oldest small talk
        -- (never a record, a shared deed, what passed between you, or anything heavy), and the originals go to the archive
        -- word for word (MemCondenseApply). Summaries past MAX_SUMMARIES still merge, two at a time.
        if A.MemFull(card) then
            local small, sums = {}, {}
            for _, f in ipairs(card.facts) do
                if f.c == "summary" then sums[#sums + 1] = f
                elseif not A.MemKeepFirst(f) and (tonumber(f.w) or 0) < A.MEM.HEAVY then small[#small + 1] = f end
            end
            local byDay = function(a, b) return (tonumber(a.d) or 0) < (tonumber(b.d) or 0) end
            if #small >= A.MEM.MIN_BATCH then
                table.sort(small, byDay)
                for i = 1, math.min(#small, A.MEM.MAX_BATCH) do res.batch[#res.batch + 1] = small[i] end
            elseif #sums > A.MEM.MAX_SUMMARIES then
                table.sort(sums, byDay)
                res.batch = { sums[1], sums[2] }
            end
            res.sums = #sums
        end
        return res
    end
    today = tonumber(today) or 0
    local keep, fading, sums, gone = {}, {}, {}, {}
    for _, f in ipairs(card.facts) do
        local d = tonumber(f.d) or 0
        -- written before the game clock worked (#762, day 0): its age is unknown - it fades, it is never wiped at once
        local age = (d > 0) and (today - d) or math.floor(span / 2)
        if A.MemProtected(f) then
            keep[#keep + 1] = f
        elseif f.c == "summary" then
            if age >= 3 * span then gone[tostring(f.t)] = true; res.forgot = res.forgot + 1; res.gone[#res.gone + 1] = f
            else keep[#keep + 1] = f; sums[#sums + 1] = f end
        elseif age >= span and (tonumber(f.w) or 0) < A.MEM.HEAVY and not NEVER_FORGOTTEN_CAT[tostring(f.c or "")] then
            gone[tostring(f.t)] = true; res.forgot = res.forgot + 1; res.gone[#res.gone + 1] = f
        elseif age >= span / 2 then
            keep[#keep + 1] = f; fading[#fading + 1] = f
        else
            keep[#keep + 1] = f
        end
    end
    card.facts = keep
    -- #880 what fades off the card is not destroyed: it goes to the person's archive (aic_memkeep.lua), word for word
    if #res.gone > 0 and A.MemKeepLetGo then A.MemKeepLetGo(card, res.gone, "faded") end
    if next(gone) and type(card.imp) == "table" then   -- the important-memory copies of what is forgotten go too
        local imp = {}
        for _, m in ipairs(card.imp) do if not gone[tostring(m.t)] then imp[#imp + 1] = m end end
        card.imp = imp
    end
    local byDay = function(a, b) return (tonumber(a.d) or 0) < (tonumber(b.d) or 0) end
    if #fading >= A.MEM.MIN_BATCH then
        table.sort(fading, byDay)
        for i = 1, math.min(#fading, A.MEM.MAX_BATCH) do res.batch[#res.batch + 1] = fading[i] end
    elseif #sums > A.MEM.MAX_SUMMARIES then
        table.sort(sums, byDay)
        res.batch = { sums[1], sums[2] }
    end
    res.sums = #sums
    return res
end

-- pure: the model's condensation, checked -> a clean sentence or two | nil
function A.MemValid(s)
    s = tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub("^[\"']+", ""):gsub("[\"']+$", ""):gsub("%s+", " ")
    if #s < 12 or s:find("[{}|<>]") or s:find("step %d") or s:find("REFUSED") or s:find("ACCEPTED") then return nil end
    -- #840c a reply the model ran out of room for ends mid-word (live: "...tried to draw me out about the J"): only whole
    -- sentences are kept; with none, nothing is - the memories stay as they were
    if #s > 320 then s = s:sub(1, 320) end
    if not s:find("[%.!?][\"')]?$") then
        local cut = s:match("^(.*[%.!?])%s")
        if not cut or #cut < 12 then return nil end
        s = cut
    end
    return A.MemProse(s)
end

-- pure: the condensation request (one short call; the floor model writes it reliably)
function A.MemCondensePrompt(name, batch, card)
    local lines = {}
    for _, f in ipairs(batch or {}) do lines[#lines + 1] = "- " .. A.MemProse(f.t) end
    return "You keep the memory of " .. tostring((name and name ~= "") and name or "a person") .. ". Below are things they remember"
        .. " from some time ago. Rewrite them as ONE short paragraph of at most two sentences: first person, past tense, plain words -"
        .. " who did what, and how it ended. Keep the names of people, ships and places. No lists, no brackets, no codes.\n\nMEMORIES:\n"
        .. table.concat(lines, "\n") .. ((A.PaymentTruthContext and A.PaymentTruthContext(card)) or "")
        .. "\n\nReply with the paragraph only."
end

-- pure: put the condensation in place of what it condenses -> true when applied (the batch must still be there)
function A.MemCondenseApply(card, batch, summary, ctx)
    if type(card) ~= "table" or type(card.facts) ~= "table" then return false end
    local s = A.MemValid(summary)
    if not s then return false end
    if A.PaymentMemoryAllowed and not A.PaymentMemoryAllowed(card, s, ctx) then return false end -- CODEX FIX10: do not condense a false debt into durable memory
    local want, hit, w, d, observed = {}, 0, 0, 0, true
    for _, f in ipairs(batch or {}) do want[tostring(f.t) .. "@" .. tostring(f.d)] = true end
    local keep, originals = {}, {}
    for _, f in ipairs(card.facts) do
        if want[tostring(f.t) .. "@" .. tostring(f.d)] then
            hit = hit + 1
            originals[#originals + 1] = f
            w = math.max(w, tonumber(f.w) or 1); d = math.max(d, tonumber(f.d) or 0)
            if f.p ~= "game_observed" then observed = false end
        else
            keep[#keep + 1] = f
        end
    end
    if hit < 2 then return false end   -- a later conversation already changed them: nothing is merged into nothing
    keep[#keep + 1] = { t = s, p = observed and "game_observed" or "npc_claim", w = w, d = d, c = "summary" }
    card.facts = keep
    -- #880 the summary is what the card keeps; the originals go to the archive word for word (fidelity is not lost to time)
    if A.MemKeepLetGo then A.MemKeepLetGo(card, originals, "condensed") end
    if type(card.imp) == "table" then
        local imp = {}
        for _, m in ipairs(card.imp) do
            local drop = false
            for _, f in ipairs(batch) do if tostring(m.t) == tostring(f.t) then drop = true end end
            if not drop then imp[#imp + 1] = m end
        end
        card.imp = imp
    end
    return true
end

-- a change to a card lands in its own lane - or, while that person is in a conversation, when the conversation closes
-- (the chat lane stores its own copy of the card; a background store between its load and store would be overwritten)
A._memPending = A._memPending or {}
function A.MemLand(token, mutator)
    local ss = A._session
    if ss and ss.token == token then
        local q = A._memPending[token] or {}
        q[#q + 1] = mutator
        A._memPending[token] = q
        return
    end
    if A.WithCard then A.WithCard(token, mutator) end
end
function A.MemFlushPending(token, card)
    local q = A._memPending[token]
    A._memPending[token] = nil
    for _, m in ipairs(q or {}) do pcall(m, card) end
end

local function today() return (A.GameDay and A.GameDay()) or 0 end

-- at a conversation's card load: age the memories now; condense the fading ones in the background, once a day per person
function A.MemTend(card, token, name, ctx)
    if type(card) ~= "table" then return end
    local scope = type(ctx) == "table" and { real_facid = tostring(ctx.real_facid or ctx.faction_id or "") } or nil -- CODEX FIX10: immutable actor scope, not a later conversation
    local span = tonumber(A.MEM_SPAN) or A.MEM.SPAN_DEFAULT
    local before = #(card.facts or {})
    local res = A.MemAge(card, today(), span)
    log(tostring(name) .. ": memory pass day " .. today() .. ", span " .. (span == 0 and "forever" or span) .. " - " .. before .. " memories, "
        .. res.forgot .. " forgotten, " .. #res.batch .. " to condense, " .. res.sums .. " summaries"
        .. ((card.memc == today()) and " (already condensed today)" or ""))
    -- CLAUDE MEMORY-QUALITY-1 #272: records still in engine text are retold as they remember them (aic_memwords.lua), once a
    -- day - never on the load that sends a condensation (one background call per card load)
    if A.MemWordsTend and (#res.batch < 2 or card.memc == today()) then A.MemWordsTend(card, token, name, today()) end
    if #res.batch < 2 or card.memc == today() or not A.SendDirect then return end
    card.memc = today()
    local batch = res.batch
    -- #906 S1 conversation upkeep (cat conv: metered on your talk, never refused)
    A.SendDirect({ { role = "system", content = A.MemCondensePrompt(name, batch, card) } }, { bg = true, max_tokens = 700, role = "upkeep", cat = "conv" }, function(ok, reply)   -- CODEX LAYERS-1 P2
        if not ok then log(tostring(name) .. ": condensation failed - memories kept as they are") return end
        A.MemLand(token, function(c)
            local done = A.MemCondenseApply(c, batch, reply, scope)
            log(tostring(name) .. ": " .. #batch .. " memories " .. (done and ("condensed: " .. tostring(A.MemValid(reply))) or "not condensed (changed meanwhile, or no usable summary)"))
        end)
    end)
end

-- at a conversation's close: the episode says what it was about, not "3 exchanges"
function A.MemEpisode(token, name, stub, turns, gates, card, ctx)
    if not (A.SendDirect and stub and type(turns) == "table" and #turns > 0) then return end
    local scope = type(ctx) == "table" and { real_facid = tostring(ctx.real_facid or ctx.faction_id or "") } or nil -- CODEX FIX10: preserve real lending evidence for this actor
    local nm = (name and name ~= "") and name or "the officer"
    local lines = {}
    for _, t in ipairs(turns) do
        local who = (t.role == "user") and "The commander" or nm
        lines[#lines + 1] = who .. ": " .. tostring(t.text or ""):gsub("%s+", " "):sub(1, 300)
    end
    local prompt = "Below is a conversation between the commander and " .. nm .. ". Write ONE sentence, in " .. nm .. "'s voice (first"
        .. " person, past tense), saying what it was about and how it ended - what was asked, ordered or agreed. Plain words, no"
        .. " lists, no brackets.\n\nCONVERSATION:\n" .. table.concat(lines, "\n")
        -- #886 C6 what the Fleet's records did is not his choice (L79315: "I refused, citing regulations" - the code had withheld it)
        .. ((type(gates) == "table" and #gates > 0) and ("\n\nWHAT THE FLEET'S RECORDS DID (facts, not his choices): " .. table.concat(gates, "; ")
            .. ". Never describe these as his own decision.") or "")
        .. ((A.PaymentTruthContext and A.PaymentTruthContext(card)) or "") -- CODEX FIX10: preserve actual financial outcome
        .. "\n\nReply with the sentence only."
    local head = stub:match("^(%[episode%] Day %d+[^:]*:)") or "[episode]"
    local function land(text, claim, what)
        A.MemLand(token, function(c)
            if A.PaymentMemoryAllowed and not A.PaymentMemoryAllowed(c, claim, scope) then log("episode debt claim refused - the recorded episode stays") return end
            for _, f in ipairs(c.facts or {}) do
                if f.t == stub then f.t = text; log(what .. f.t) return end
            end
        end)
    end
    local function ask(try)
        A.SendDirect({ { role = "system", content = prompt } }, { bg = true, max_tokens = 400, role = "upkeep", cat = "conv" }, function(ok, reply)   -- CODEX LAYERS-1 P2
            local s = ok and A.MemValid(reply)
            if s then land(head .. " " .. s, s, "EPISODE summarised: ") return end
            -- CLAUDE MEMORY-QUALITY-1 #272 (Ken 2026-12-19: "oh, I remember talking to you. Like, what did we say?"): asked once
            -- more; then the memory keeps the commander's own first words and what they tried (aic_memwords.lua), never "N exchanges"
            if try < 2 then log("episode summary unavailable - asking once more") ask(try + 1) return end
            local fb = A.MemEpisodeFallback and A.MemEpisodeFallback(stub, turns)
            if fb then land(fb, fb, "EPISODE kept in the commander's words: ") return end
            log("episode summary unavailable - the episode stays as it is")
            -- END CLAUDE MEMORY-QUALITY-1
        end)
    end
    ask(1)
end

log("aic_memory.lua loaded")
