-- aic_erase.lua - BUG ERASE-1 (GH x4_AiLive#69; Ken 2026-11-10: Codex paused, Claude builds the backend).
-- SETTINGS > CANNOT BE UNDONE > ERASE WHAT THEY REMEMBER: "Erase what every correspondent remembers about you, and the reports you
-- have gathered. Your ships, your credits and your standings are untouched." Until batch 538 the button cleared session caches
-- only, so a reload brought every memory back; batch 528 made it inactive until this file exists.
--
-- The contract agreed with Codex (its evidence: a deleted card reads as an empty billet and could RAISE a clearance):
--   * memory-only FIELD mutation of each person's card - never a deleted card, never a keep-list of stores;
--   * every other field stays exactly as it was: who they are (persona, backstory, quirks), rank and office, clearance, debts
--     and pending confirmations, doctrine, an agent's assignment - and anything this file does not know;
--   * the stored keys are listed by MD (md/ai_influence_chat.xml Memory_keys), in bounded chunks;
--   * a write fence: a card object read BEFORE the erase can never be stored over an erased one this session.
-- Who is a person: a token "npc<digits>" or "npcm<digits>" (the npc seed). Every other store (settings, CORPS, THE WORLD,
-- petitions, storylines, contracts, harms, faction ledgers...) is never touched. The reports you gathered: the player's own
-- intelligence ledger (aic_player_intel.secrets) - other realms' ledgers and what the world knows stay.
-- No model call, no engine state. Log: "AIC ERASE people=<n> of <m> had memories, reports=<r>, kept <k> other store(s)".

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(m) if DebugError then DebugError("[AICHAT][ERASE] " .. tostring(m)) end end

A.ERASE = A.ERASE or {}
-- what a person remembers about you, or feels because of what happened between you
A.ERASE.LISTS = { "turns", "facts", "imp", "aliases", "bluffs" }
A.ERASE.NUMBERS = { "trust", "bond", "bond_day", "fear", "fear_day", "grudge", "resent", "heat", "fedlies", "plies", "dnd_n" }
A.ERASE.DROP = { "dnd_cd", "thought", "frame", "rapGot", "redeemed" }
A._erase = A._erase or { stamp = nil, done = {}, busy = false }

-- pure: is this stored key a person's card?
function A.EraseIsPerson(token)
    local t = tostring(token or "")
    return t:match("^npcm?%d+$") ~= nil
end

-- pure: forget in place. -> true when the card held anything to forget. Unknown fields are never touched.
function A.EraseCardMemory(card, stamp)
    if type(card) ~= "table" then return false end
    local had = false
    for _, k in ipairs(A.ERASE.LISTS) do
        if type(card[k]) == "table" and next(card[k]) ~= nil then had = true end
        if card[k] ~= nil then card[k] = {} end
    end
    for _, k in ipairs(A.ERASE.NUMBERS) do
        if tonumber(card[k]) and tonumber(card[k]) ~= 0 then had = true end
        if card[k] ~= nil then card[k] = 0 end
    end
    for _, k in ipairs(A.ERASE.DROP) do
        if card[k] ~= nil then had = true end
        card[k] = nil
    end
    card.er = stamp
    return had
end

-- pure: the write fence. A person's card erased this session may only be stored by an object that carries the erase stamp
-- (i.e. one read after the erase). -> true when the write must be dropped.
function A.EraseFenced(token, card)
    local e = A._erase
    if not (e and e.stamp and e.done[tostring(token)]) then return false end
    return not (type(card) == "table" and card.er == e.stamp)
end

-- 538b (live 538: his card was blank - trust 0, "wealth ?" - yet he recalled our petitions: the prompt's history.recalled read
-- the conversation ARCHIVE, a separate store per person). pure: what a stored key holds of a person's memory of you:
--   "index" aic_hist_<person> (the archive's index)   "page" aic_hist_<person>_<n> (its lines)   "vec" aic_vec_<person>
function A.EraseArchiveKind(token)
    local t = tostring(token or "")
    if t:match("^aic_hist_npcm?%d+$") then return "index" end
    if t:match("^aic_hist_npcm?%d+_%d+$") then return "page" end
    if t:match("^aic_vec_npcm?%d+$") then return "vec" end
    return nil
end
-- pure: empty one archive card in place (the shapes aic_history.lua and the vector recall write)
function A.EraseArchiveCard(card, kind)
    if type(card) ~= "table" then return end
    if kind == "index" then card.hx = { first = 1, last = 0, lines = 0, pend = {} }
    elseif kind == "page" then card.hc = {}
    elseif kind == "vec" then card.vecs = {} end
end

-- pure: split MD's key chunk ("$npc123;$aic_corps;...") into people, the count of other stores, and the people's archives
function A.EraseSplitKeys(chunk)
    local people, others, arch = {}, 0, {}
    for k in tostring(chunk or ""):gmatch("[^;]+") do
        local tok = k:gsub("^%$", "")
        local kind = A.EraseArchiveKind(tok)
        if A.EraseIsPerson(tok) then people[#people + 1] = tok
        elseif kind then arch[#arch + 1] = { tok = tok, kind = kind }
        else others = others + 1 end
    end
    return people, others, arch
end

local function finish()
    local e = A._erase
    e.busy = false
    log("AIC ERASE people=" .. e.forgot .. " of " .. e.people .. " had memories, conversations=" .. (e.talks or 0) .. ", reports=" .. e.reports
        .. ", kept " .. e.others .. " other store(s)")
    A._eraseLast = { people = e.people, forgot = e.forgot, reports = e.reports, others = e.others, talks = e.talks or 0 }
    local hub = rawget(_G, "AIC_Hub_Menu")
    if hub and hub.refresh then pcall(hub.refresh) end
end

-- the button's second press (aic_hub.lua hub.wipePress): ask MD for the stored keys; the work happens as they arrive
function A.MemoryErase()
    if not (AddUITriggeredEvent and A.WithCard) then return false end
    local e = A._erase
    if e.busy then return false end
    local stamp = 0
    pcall(function() stamp = math.floor((GetCurTime and GetCurTime()) or 0) end)
    e.stamp, e.busy, e.people, e.forgot, e.reports, e.others, e.left, e.keysDone, e.talks = stamp + 1, true, 0, 0, 0, 0, 0, false, 0
    -- the conversation archives held in memory this session go too, or the next recall would write them back
    if type(A._hist) == "table" then for k in pairs(A._hist) do A._hist[k] = nil end end
    A._histEpoch = (A._histEpoch or 0) + 1   -- a load that is out now belongs to what is erased
    A._histHold = {}   -- 1210: and the lines waiting for an archive that had not arrived
    if A.PrivateEraseAll then pcall(A.PrivateEraseAll) end   -- SPEC-PRIVATE-1 #274
    log("AIC ERASE asked for the stored keys (stamp " .. e.stamp .. ")")
    return (pcall(AddUITriggeredEvent, "ai_influence", "memory_keys", {}))
end

-- MD's answer: "keys|<chunk>" for each chunk, then "done|<count>"
function A.EraseOnKeys(_, param)
    local e = A._erase
    if not e.busy then return end
    local kind, body = tostring(param or ""):match("^(%a+)|(.*)$")
    if kind == "keys" then
        local people, others, arch = A.EraseSplitKeys(body)
        e.others = e.others + others
        for _, a in ipairs(arch) do
            if a.kind == "index" then e.talks = (e.talks or 0) + 1 end
            e.left = e.left + 1
            A.WithCard(a.tok, function(card)
                A.EraseArchiveCard(card, a.kind)
                e.left = e.left - 1
                if e.left == 0 and e.keysDone then finish() end
            end)
        end
        for _, tok in ipairs(people) do
            e.people, e.left = e.people + 1, e.left + 1
            e.done[tok] = true
            A.WithCard(tok, function(card)
                if A.EraseCardMemory(card, e.stamp) then e.forgot = e.forgot + 1 end
                e.left = e.left - 1
                if e.left == 0 and e.keysDone then finish() end
            end)
        end
    elseif kind == "done" then
        e.keysDone = true
        -- the reports you gathered: your own ledger only
        e.left = e.left + 1
        A.WithCard("aic_player_intel", function(c)
            e.reports = (type(c.secrets) == "table") and #c.secrets or 0
            c.secrets = {}
            for n = 1, tonumber(c.pn) or 0 do
                if A.StoreCard and A.NewCard then local card = A.NewCard(); card.v = card.v or 3; card.past = {}; A.StoreCard("aic_player_intel_past_" .. n, card) end
            end
            c.past, c.pn = nil, nil   -- 1210: and what the full ledger had put by
            A._intelMirror = c.secrets
            e.left = e.left - 1
            if e.left == 0 then finish() end
        end)
    end
end

if RegisterEvent then RegisterEvent("AIChat.memory_keys", A.EraseOnKeys) end
log("aic_erase.lua loaded")
