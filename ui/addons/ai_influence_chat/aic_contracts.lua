-- aic_contracts.lua - SPEC-912 PHASE 5 (P5a) THE CAPTAIN'S MANUAL BY NEED (contract 11 Phase 5, ContractRAG; gate P5: "greeting
-- avoids full captain manual"; 12.2: at least 25% fewer input tokens on simple turns). Reconcile: Notion "SPEC-912 Phase 5 -
-- RECONCILE: the captain's manual by need".
--
-- Phase 1 measured it: the manual every one of the player's own captains is given (contract.captain, aic_uix.lua) is 21,039
-- characters - half of a 42 KB greeting, 35% of every byte the census sends. It is 28 parts, one per order family. BY NEED keeps
-- what every turn needs - the order list (the vocabulary of every action that exists), "saying is not doing" and the closing
-- list of the only actions there are - and adds a family's part, VERBATIM, only when the turn needs it: the player's words touch
-- it, the line is an order (the parts every order uses), or the facts call for it (officers under him). The router decides which
-- rules are SHOWN, never what the captain does (contract 4.6); the explicit-command floor still issues a clear order from the
-- player's own words whatever the model does.
-- The manual is split AS BUILT, at its own headings: with every family wanted the result is the full manual byte for byte (the
-- gate proves it), and a heading not found leaves the full manual (logged) - never a manual with a hole in it.
-- SETTINGS: MILITARY > ORDERS "Captain's orders manual": FULL (as before, byte for byte) / BY NEED. Its own file: aic_uix.lua is
-- past the editor limit.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][CONTRACTS] " .. tostring(m)) end end

A.MANUAL = A.MANUAL or {}
if A.MANUAL.need == nil then A.MANUAL.need = true end

-- the manual's parts, in the order it is built: the exact words each begins with, and the family it serves. Text before the
-- first heading (the order list and its JSON) is the core.
A.MANUAL_PARTS = {
    { head = "A VAGUE QUANTITY IS NEVER ONE.", fam = "groups" },
    { head = "WINGS GIVE A FLEET STRUCTURE.", fam = "wings" },
    { head = "HOLDING GROUND IS NOT PATROLLING.", fam = "hold" },
    { head = "CHANGING THE DISTANCE IS NOT A NEW ORDER.", fam = "distance" },
    { head = "A MESSAGE YOU CARRY.", fam = "courier" },
    { head = "A SEARCH.", fam = "search" },
    { head = "A FLEET THAT CANNOT REARM CANNOT FIGHT TWICE.", fam = "resupply" },
    { head = '"rearm", "top up their missiles"', fam = "resupply" },
    { head = '"supply_fleet" orders REPLACEMENT SHIPS', fam = "resupply" },
    { head = "FORMATIONS ARE REAL.", fam = "formation" },
    { head = "NAMES ARE YOURS TO GIVE.", fam = "rename" },
    { head = "SALVAGE AND ESCORT EXIST.", fam = "salvage" },
    { head = '"plan" object beside "orders"', fam = "plan" },
    { head = "YOU CANNOT HOLD A CONDITION, SO NEVER EXECUTE ONE.", fam = "conditions" },
    { head = "BUT WITHHOLDING THE CONDITION IS NOT WITHHOLDING EVERYTHING.", fam = "conditions" },
    { head = "DISBANDING IS A REAL ORDER.", fam = "disband" },
    { head = "A WING CAN BE MIXED, AND USUALLY SHOULD BE.", fam = "wings" },
    { head = "ONE WING STEP PER GROUP - NEVER ONE PER SHIP.", fam = "wings" },
    { head = "SAYING IS NOT DOING.", fam = "core" },
    { head = "ORGANISING A FLEET IS SEVERAL WING STEPS", fam = "wings" },
    { head = '"combat" also works for "who" when ordering.', fam = "groups" },
    { head = "AN END STATE IS STILL YOUR JOB TO PLAN.", fam = "plan" },
    { head = "DELEGATION IS A DIFFERENT ACT FROM DOING.", fam = "delegation" },
    { head = '"who" accepts a GROUP', fam = "groups" },
    { head = "CHAIN OF COMMAND:", fam = "chain" },
    { head = "OFFICERS UNDER YOU:", fam = "officers" },
    { head = "CRITICAL:", fam = "core" },
}

-- the words that call a family (lowercased player's line; plain finds). Generous on purpose: a part shown that was not needed
-- costs bytes, a part missing can cost an order.
A.MANUAL_WORDS = {
    groups = { "group", "squadron", "some ", "several", "all the", "fighters", "corvettes", "frigates", "destroyers", "carriers",
               "bombers", "the fleet", "everyone", "all of", "few ", "couple", "take two", "take three", "every " },
    wings = { "wing", "screen", "strike group", "alpha", "beta", "gamma", "delta", "organise", "organize", "sort the fleet", "fleet groups" },
    hold = { "hold", "weapons free", "cover ", "guard", "defend", "stay ", "keep station", "position", "shoot anything" },
    distance = { "km", "widen", "tighten", "distance", "radius", "police", "smuggl", "pirat", "patrol", "closer", "further" },
    -- CLAUDE (Codex paused) 620 (live 2026-11-13: "Refer this to the Admiral ... contact me back once you have his answer" got no
    -- message rules, and the Commodore promised to forward it with no way to): sending a matter to someone is a message too
    courier = { "message", "tell ", "deliver", "letter", "word to", "inform", "carry this",
                "refer ", "relay", "forward this", "forward it", "forward my", "pass this", "pass it", "pass the word", "pass my",
                "consult", "check with", "talk to", "speak to", "speak with", "ask the ", "ask admiral", "ask your", "ask him", "ask her",
                "take it to", "take this to", "raise it with", "raise this with", "report to", "contact me", "contact the",
                "contact your", "contact admiral", "get back to me", "the admiral", "superior", "up the chain" },
    search = { "find", "search", "look for", "locate", "survivor", "missing", "what happened", "track down" },
    resupply = { "rearm", "restock", "resupply", "missile", "ammo", "supplies", "supply", "repair", "refit" },
    formation = { "formation", "line abreast", "wedge", "circle", "column", "tighten up", "echelon", "form a ", "form up" },
    rename = { "rename", "name your", "name the", "name her", "name it", "call her", "call it", "callsign" },
    salvage = { "salvage", "wreck", "debris", "scrap", "escort", "accompany", "protect" },
    plan = { "then ", "after that", "operation", "plan", "attack", "strike", "assault", "raid", "clear ", "secure", "take the",
             "capture", "invade", "campaign", "keep this", "shut " },
    conditions = { "if ", "when ", "once ", "until", "unless", "as soon as", "in case", "should " },
    disband = { "disband", "release", "dismiss", "let them go", "stand down" },
    delegation = { "order your", "have your", "tell your", "your fighters", "your ships", "your wing", "send your", "send the", "your fleet" },
    chain = { "your fleet", "subordinate", "under you", "under your", "who " },
    officers = { "officer", "commander", "captain of", "under him", "his ships" },
}
-- a line that gives an order of any kind: it gets the parts every order uses (who, groups, the chain, delegation)
A.MANUAL_ORDER_WORDS = { "move", "go ", "go to", "fly", "head ", "patrol", "attack", "engage", "hold", "form", "take", "send", "dock",
    "escort", "protect", "trade", "mine", "explore", "follow", "retreat", "withdraw", "disband", "rename", "find", "search", "deliver",
    "rearm", "resupply", "salvage", "police", "guard", "defend", "stop", "wait", "stand", "deploy", "scout", "recon", "clear", "secure",
    "launch", "buy", "sell", "collect", "rescue", "board", "return", "recall", "relieve", "promote", "delegate", "wing", "jump", "pull back" }
local ORDER_FAMS = { "groups", "chain", "delegation" }

-- pure: the manual's parts as built -> { { fam, text } ... } in order (the first is the core before any heading), or nil when a
-- heading is missing or out of order (the caller then keeps the whole manual)
function A.ManualSplit(m)
    m = tostring(m or "")
    local cuts = {}
    local from = 1
    for _, p in ipairs(A.MANUAL_PARTS) do
        local i = m:find(" " .. p.head, from, true)
        if not i then return nil, p.head end
        cuts[#cuts + 1] = { at = i, fam = p.fam }
        from = i + 1
    end
    local out = { { fam = "core", text = m:sub(1, cuts[1].at - 1) } }
    for k, c in ipairs(cuts) do
        local stop = (k < #cuts) and (cuts[k + 1].at - 1) or #m
        out[#out + 1] = { fam = c.fam, text = m:sub(c.at, stop) }
    end
    return out
end

-- pure: the families this turn needs -> set, and the reasons (for the record)
function A.ManualFamilies(text, ctx)
    local low = " " .. tostring(text or ""):lower() .. " "
    local want, why = { core = true }, {}
    for fam, words in pairs(A.MANUAL_WORDS) do
        for _, w in ipairs(words) do
            if low:find(w, 1, true) then want[fam] = true; why[fam] = "said: " .. w; break end
        end
    end
    for _, w in ipairs(A.MANUAL_ORDER_WORDS) do
        if low:find(w, 1, true) then
            for _, f in ipairs(ORDER_FAMS) do if not want[f] then want[f] = true; why[f] = "an order (" .. w .. ")" end end
            break
        end
    end
    -- the facts: officers under him (his fleet list marks them) need the officers' part whatever he is asked
    local fleet = tostring(type(ctx) == "table" and ctx.fleet or "")
    if fleet:find("OFFICER commanding", 1, true) and not want.officers then want.officers = true; why.officers = "officers under him" end
    return want, why
end

-- #912 P5a fix (2026-10-28): the router above was measured only on lines that carry its own words - a circular test. On novel
-- phrasings ("Top off the Lance's torpedoes", "Strip those hulks", "Relay to Moss", "Cut the fighters loose") BY NEED lost to
-- the full manual on the floor model (15/20 vs 19/20; gpt-oss-120b never used a way to ask for the missing rules). So the manual
-- is shortened only on a turn that is plainly NOT an order - a greeting, or a plain question - and a line that may be an order,
-- in any words, gets the whole manual: the prompt the captain always had, byte for byte.
-- INTERIM, not the design: SPEC-416 v2 law 7 forbids a full-prompt fallback. This stands only until the compiler (Phase 2,
-- byte parity), the canonical transition registry (SPEC-416 Phase 4) and ContractRAG (Tier 1 by meaning + goals/plans/state,
-- Tier 2 needs_contract detected when a decision uses an unloaded family) replace the heading split altogether.
local GREET = { "good morning", "good afternoon", "good evening", "good day", "hello", "hi ", "hey", "greetings", "thank", "thanks",
    "well done", "at ease", "how are you", "how's it going", "goodbye", "good night", "nice work", "good work", "welcome" }
local ASKING = { "what", "who", "whom", "whose", "why", "how", "where", "when", "which", "do you", "did you", "does", "are you", "were you",
    "is ", "is it", "was ", "were ", "have you", "has ", "had ", "am i", "should i", "would i", "can i", "could i", "are we", "do we",
    "have we", "is there", "are there", "tell me about",
    "tell me what", "tell me who", "tell me why", "tell me how", "any news", "anything new", "report on" }
local REQUEST = { "can you", "could you", "would you", "will you", "won't you", "please", "i want you", "i need you", "i'd like you",
    "i would like you", "let's", "lets ", "make sure", "see to it", "go ahead", "i order", "that's an order", "on my order" }
local function hasWord(low, w)
    w = w:gsub("%s+$", "")
    local pat = "%f[%a]" .. w:gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1")
    if #w <= 3 or w == "hold" then pat = pat .. "%f[%A]" end   -- "go" is not "going", "hold" is not "holding"
    return low:find(pat) ~= nil
end
-- pure: is this line plainly not an order? -> true + why, or false + why
function A.ManualConversational(text)
    local low = " " .. tostring(text or ""):lower():gsub("%s+", " ") .. " "
    for _, w in ipairs(REQUEST) do if low:find(w, 1, true) then return false, "a request (" .. w .. ")" end end
    for _, w in ipairs(A.MANUAL_ORDER_WORDS) do if hasWord(low, w) then return false, "an order word (" .. w:gsub("%s+$", "") .. ")" end end
    for _, w in ipairs(GREET) do if hasWord(low, w) then return true, "a greeting (" .. w:gsub("%s+$", "") .. ")" end end
    -- the last sentence decides: "My pilot refused an order. What does the Code say?" is a question
    local s = tostring(text or ""):lower():gsub("%s+$", "")
    if s:sub(-1) ~= "?" then return false, "may be an order" end
    local last = (s:sub(1, -2):match("[^%.!%?]*$") or ""):gsub("^%s+", "") .. " "
    for _, w in ipairs(ASKING) do
        if last:find(w, 1, true) == 1 then return true, "a question (" .. w:gsub("%s+$", "") .. ")" end
    end
    return false, "may be an order"
end

-- #912 R3 (SPEC-416 v2 Phase 5, Tier 1 ContractRAG, 2026-10-28): A LINE THAT MAY BE AN ORDER IS READ BY ITS MEANING. In place
-- of the whole manual (the interim above), the captain gets the core, the parts every order uses, the families his words name and
-- the MANUAL_MEANING_K families nearest what he means: the turn's query vector (embedded for his recall, aic_uix.lua RecallFor -
-- no extra request) against one summary per family, GENERATED from the registry (aic_transitions.lua; law 9: one declaration).
-- Measured before building: on 16 novel phrasings the right family was in the top 3 for 15 (the words alone: 3).
-- The family vectors are read once (one embeddings request, category memory) and kept for that embedding model; a failure waits
-- 5 minutes. No meaning this turn (a captain with under 3 memories, Long memory OFF/KEYWORD, the embedder resting, the families
-- not read yet, the embedding model changed) -> the whole manual, logged with why. Reconcile: Notion "SPEC-912 / SPEC-416
-- Phase 4 - RECONCILE: the canonical transition registry" (R3). SETTINGS: MILITARY > ORDERS "Captains read an order by its
-- meaning" (MANUAL.meaning); OFF = batch 31 byte for byte. ON by default: on the floor model (gpt-oss-120b, 36 trials: 16 novel
-- order lines, 8 of them held out from all tuning, x2, + 2 controls) BY MEANING 26/36 vs the whole manual 25/36 (held-out 10/16 vs
-- 8/16), the briefing 42,252 -> 32,531 chars; the meant family was given on all 16 lines - every miss had its rules.
if A.MANUAL.meaning == nil then A.MANUAL.meaning = true end
A.MANUAL_MEANING_K = A.MANUAL_MEANING_K or 3
local ON_EVERY_ORDER = { core = true }
for _, f in ipairs(ORDER_FAMS) do ON_EVERY_ORDER[f] = true end

-- pure: family -> its one-line summary, generated from the registry; only the families an order line does not always get
function A.ContractSummaries()
    local fam = {}
    for v, d in pairs(A.TRANSITIONS or {}) do
        local f = tostring(d.family or "core")
        if not d.internal and not ON_EVERY_ORDER[f] then
            fam[f] = fam[f] or {}
            fam[f][#fam[f] + 1] = (tostring(v):gsub("_", " ")) .. ": " .. tostring(d.semantics or "")
        end
    end
    local out = {}
    for f, list in pairs(fam) do
        table.sort(list)
        out[f] = "Orders to a ship captain about " .. f .. ". " .. table.concat(list, "; ")
    end
    return out
end

local warm = { busy = false, failAt = nil }
local function now() return (GetCurRealTime and tonumber(GetCurRealTime())) or 0 end
function A.ContractWarmReset() warm.busy = false; warm.failAt = nil end
-- the family vectors: read once, kept while the embedding model is the same; one request, a failure waits 5 minutes
function A.ContractVecsWarm()
    if A.MANUAL.meaning ~= true or warm.busy or not A.Embed then return end
    if A._contractVecs then return end
    if warm.failAt and now() - warm.failAt < 300 then return end
    local S, fams, texts = A.ContractSummaries(), {}, {}
    for f in pairs(S) do fams[#fams + 1] = f end
    table.sort(fams)
    for i, f in ipairs(fams) do texts[i] = S[f] end
    if #texts == 0 then return end
    local ticket=A.LlmAllow and A.LlmAllow("memory",{what="order families",kind="embed"}) or {}
    if ticket.held then
        if A.HealthNote then A.HealthNote("military","orderfamilies","budget held") end
        return
    end
    warm.busy = true
    A.Embed(texts, function(ok, vecs, emodel)
        warm.busy = false
        -- #906 held while the account is spent: not a failure - read again on the next captain turn, an order gets the whole manual
        if not ok and A.LlmHeld and A.LlmHeld(vecs) then log("order families held (" .. tostring(vecs) .. ") - an order gets the whole manual") return end
        if not ok or type(vecs) ~= "table" or #vecs < #fams then
            warm.failAt = now()
            log("order families NOT read by meaning (" .. tostring(vecs) .. ") - an order gets the whole manual; again in 5 min")
            return
        end
        local v = {}
        for i, f in ipairs(fams) do v[f] = vecs[i] end
        A._contractVecs = { emodel = tostring(emodel or "unknown"), v = v }
        warm.failAt = nil
        log("order families read by meaning: " .. #fams .. " (" .. tostring(emodel) .. ")")
    end, { cat = "memory",ticket=ticket,what="order families" })
end

-- the K families nearest the line's meaning -> { { f, s } ... } best first, or nil + why
function A.ManualByMeaning(qv, k)
    if type(qv) ~= "table" or #qv == 0 then return nil, "no meaning this turn" end
    local cv = A._contractVecs
    if not cv then return nil, "the order families are not read yet" end
    if A._embedModel and cv.emodel ~= tostring(A._embedModel) then
        A._contractVecs = nil
        return nil, "the embedding model changed - the order families are read again"
    end
    local sc = {}
    for f, v in pairs(cv.v) do sc[#sc + 1] = { f = f, s = A.Cosine(qv, v) } end
    table.sort(sc, function(a, b) if a.s ~= b.s then return a.s > b.s end return a.f < b.f end)
    local out = {}
    for i = 1, math.min(tonumber(k) or 0, #sc) do out[i] = sc[i] end
    return out
end

-- #912 R3c A CAPTAIN NEW TO YOU READS AN ORDER BY ITS MEANING TOO (live 2026-10-29: 4 of 22 manual decisions were "no meaning this
-- turn", each a captain with under 3 memories - his recall had nothing to read, so nothing was embedded - and each the whole
-- 21,040-char manual with the briefing past its 48,000 budget; 10 of 39 own-crew conversations over it). The line alone is
-- embedded for the manual (one embeddings request, the turn's category; aic_uix.lua RecallFor), only for one of your own captains
-- aboard his ship, on a line that may be an order, with Long memory FULL. His history recall is untouched (words only, as before).
-- SETTINGS: MILITARY > ORDERS "Captains new to you read an order by its meaning" (MANUAL.meaningNew); OFF = as before.
if A.MANUAL.meaningNew == nil then A.MANUAL.meaningNew = true end
function A.ManualWantsLineMeaning(ctx, text)
    if A.MANUAL.meaning ~= true or A.MANUAL.meaningNew == false or A.MANUAL.need == false then return false end
    ctx = type(ctx) == "table" and ctx or {}
    if not (tostring(ctx.role or "") == "captain" and tostring(ctx.npc_owned or "") == "1" and ctx.npc_ship and tostring(ctx.npc_ship) ~= "") then
        return false
    end
    return not A.ManualConversational(text)
end

-- the hook (aic_uix.lua, right after the captain's block): the manual since its mark, kept by need. sys unchanged when FULL,
-- when no manual was built this turn, when the line may be an order (unless it is read by its meaning), or when the split misses.
function A.ManualByNeed(sys, ctx, text)
    if A.MANUAL.need == false or not A.PromptMarkAt then return sys end
    local talk, whyTalk = A.ManualConversational(text)
    local jevNo, jevRec = false, nil
    if A.JevOrderGateSaysNo then jevNo, jevRec = A.JevOrderGateSaysNo(text, ctx) end
    local jevFams
    if not jevNo and A.JevOrderGateFamilies then jevFams = A.JevOrderGateFamilies(text, ctx) end
    if jevNo then
        talk = true
        whyTalk = string.format("jev no order (%.2f)", tonumber(jevRec and jevRec.p) or 0)
    elseif jevFams then
        talk = false
        whyTalk = "jev order (" .. tostring((jevRec and jevRec.family) or "basic") .. ")"
    end
    local near, whyNot
    if not talk and A.MANUAL.meaning == true then
        near, whyNot = A.ManualByMeaning(type(ctx) == "table" and ctx._qv or nil, A.MANUAL_MEANING_K)
    end
    if A.MANUAL.meaning == true and A.PromptMarkAt("contract.captain") then A.ContractVecsWarm() end
    if not talk and not near and not jevFams then
        if A.PromptMarkAt("contract.captain") then log("MANUAL whole: " .. tostring(whyTalk) .. (whyNot and ("; " .. whyNot) or "")) end
        return sys
    end
    local at = A.PromptMarkAt("contract.captain")
    if not at then return sys end
    local head, manual = sys:sub(1, at), sys:sub(at + 1)
    local parts, miss = A.ManualSplit(manual)
    if not parts then
        log("MANUAL split MISSED at '" .. tostring(miss) .. "' - the whole manual is kept")
        return sys
    end
    local want, why
    if jevNo then
        -- Jev confirmed this line gives no ship order: keep core (and officers when commanded) without word-scanning RP prose.
        want, why = { core = true }, {}
        local fleet = tostring(type(ctx) == "table" and ctx.fleet or "")
        if fleet:find("OFFICER commanding", 1, true) then want.officers = true; why.officers = "officers under him" end
    else
        want, why = A.ManualFamilies(text, ctx)
    end
    if near or jevFams then   -- #912 R3 + SPEC-JEV-3: the parts every order uses, and the families from meaning / Jev
        for _, f in ipairs(ORDER_FAMS) do if not want[f] then want[f] = true; why[f] = "an order (" .. tostring(whyTalk) .. ")" end end
        for _, m in ipairs(near or {}) do if not want[m.f] then want[m.f] = true; why[m.f] = string.format("meant (%.2f)", m.s) end end
        for _, m in ipairs(jevFams or {}) do if not want[m.f] then want[m.f] = true; why[m.f] = string.format("jev (%.2f)", m.s) end end
    end
    local keep, gave, left, seen = {}, {}, {}, {}
    for _, p in ipairs(parts) do
        if want[p.fam] then keep[#keep + 1] = p.text
        elseif not seen[p.fam] then left[#left + 1] = p.fam end
        if want[p.fam] and not seen[p.fam] and p.fam ~= "core" then gave[#gave + 1] = p.fam end
        seen[p.fam] = true
    end
    if #left == 0 then return sys end   -- every family wanted: the manual exactly as built
    local out = table.concat(keep) .. " The rules for " .. table.concat(left, ", ") .. " orders come with an order that needs them."
    local ev = A.PromptWhy and A.PromptWhy("contract.captain")   -- the record: which families were given, and why the rest were not
    if ev then
        for _, f in ipairs(gave) do ev.inc[#ev.inc + 1] = f .. "(" .. tostring(why[f]) .. ")" end
        for _, f in ipairs(left) do ev.skip[#ev.skip + 1] = f .. " not needed this turn" end
    end
    local nearest = ""
    if near then
        local t = {}
        for _, m in ipairs(near) do t[#t + 1] = string.format("%s %.2f", m.f, m.s) end
        nearest = "; nearest " .. table.concat(t, ", ")
    end
    local tag = jevNo and "MANUAL by jev (no order): "
        or ((jevFams and near) and "MANUAL by jev+meaning: "
        or (jevFams and "MANUAL by jev: "
        or (near and "MANUAL by meaning: " or "MANUAL by need: ")))
    log(tag .. #manual .. " -> " .. #out .. " chars; given "
        .. ((#gave > 0) and table.concat(gave, ",") or "the core only") .. nearest .. "; left " .. table.concat(left, ","))
    return head .. out
end

log("aic_contracts.lua loaded")
