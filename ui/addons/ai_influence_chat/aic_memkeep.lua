-- aic_memkeep.lua - #880 SPEC-880 MEMORY THAT KEEPS (Ken 2026-10-26: "I just don't want a system that bogs down due to memories,
-- and also a system that loses fidelity due to time either"). Spec: docs/SPEC-880-memory-that-keeps.md.
--
-- Two promises, both enforced at the one place every memory file is written (AI_Influence.StoreCard):
--   1. A FILE THAT COULD NOT BE READ IS NEVER WRITTEN OVER. Live (game time 179616): Xiaowen Jackson's card failed its
--      checksum, had no journal copy, and a background lane stored a fresh 246-byte card over it in the same tick - his
--      whole memory, gone. Now: a card that parses but fails its checksum is KEPT, flagged (Ken's decision); one that does
--      not parse is LOCKED for the session (every write refused) and its raw text is kept in a side card for repair.
--   2. NOTHING AN NPC REMEMBERS IS DELETED SILENTLY. Every path that takes a memory off the card - the 12 KB size cap (the
--      real limit: busy officers held 15-25 facts and lost the rest unseen), the fact count cap, the important-memory cap,
--      fading, condensing - hands the verbatim original to the person's archive (aic_history.lua), where retrieval finds it.
--      One log line per store says how many moved and why.
-- The removers do not know whose card they hold (AddCardFact, MemAge are pure); they leave what they removed with the card in a
-- weak-keyed side table, and StoreCard - which knows the token - drains it into the archive. Nothing is added to the card itself
-- (no schema change, the checksum projection is untouched: save-compatible both ways).

local A = rawget(_G, "AI_Influence") or {}
AI_Influence = A

local function log(m) if DebugError then DebugError("[AICHAT][MEMKEEP] " .. tostring(m)) end end

-- ---------------------------------------------------------------- 2. what leaves a card goes to the archive
local GONE = setmetatable({}, { __mode = "k" })   -- card table -> { { f = fact, why = reason } }  (weak: a dropped card frees it)
A.MEMKEEP = { lineMax = 400 }   -- 1210: no most per store any more (past 200 at once the rest were lost without a word)

-- pure-ish: a remover leaves what it took (a list of facts, or important-memory entries) with the card
function A.MemKeepLetGo(card, list, why)
    if type(card) ~= "table" or type(list) ~= "table" then return end
    local q = GONE[card] or {}
    for _, f in ipairs(list) do
        if type(f) == "table" and f.t ~= nil and tostring(f.t):find("%S") then q[#q + 1] = { f = f, why = tostring(why or "removed") } end
    end
    if #q > 0 then GONE[card] = q end
end
-- an evicted fact's important-memory copy leaves with it (as fading does): otherwise the important cap would archive it a second time
function A.MemKeepDropCopies(card, facts)
    if type(card) ~= "table" or type(card.imp) ~= "table" or type(facts) ~= "table" or #facts == 0 then return end
    local gone = {}
    for _, f in ipairs(facts) do if type(f) == "table" then gone[tostring(f.t)] = true end end
    local keep = {}
    for _, m in ipairs(card.imp) do if not gone[tostring(m.t)] then keep[#keep + 1] = m end end
    card.imp = keep
end
-- what is waiting to be archived for this card (and forget it)
function A.MemKeepDrain(card)
    local q = (type(card) == "table") and GONE[card] or nil
    if q then GONE[card] = nil end
    return q or {}
end
-- pure: is this the file of a person (an NPC whose memories these are)? System cards (aic_*) are never archived as memories.
function A.MemKeepIsPerson(token)
    token = tostring(token or "")
    return token ~= "" and not token:find("^aic_")
end
-- RAG-GATE-1 (review agent 2026-11-17, #884): an archived memory kept no trust gate and no provenance, so a secret withheld from a
-- low-trust turn came back word for word through the keyword history once it had been evicted. The line now carries both:
--   gate: the important-memory copy's own g, else its category by the card's rule (aic_uix.lua gateForCategory: secret 2,
--         promise / relationship 1, anything else 0) - aic_history.lua drops a line above the turn's trust tier;
--   who:  a player's claim is marked as one, so a later excerpt is never read as "current truth" when the player only said it.
-- A plain memory (gate 0, no player claim) keeps the old form byte for byte: "Memory (hour 12): ...".
local MEMGATE = { secret = 2, promise = 1, relationship = 1 }
function A.MemKeepGate(f)
    if type(f) ~= "table" then return 0 end
    local g = tonumber(f.g)
    if g then return math.max(0, math.floor(g)) end
    return MEMGATE[tostring(f.c or "")] or 0
end
-- pure: one archive line for a memory that left the card - dated (game hours), said as it was, never cut to the dialogue width
function A.MemKeepLine(f)
    if type(f) ~= "table" then return nil end
    local t = tostring(f.t or ""):gsub("%s+", " ")   -- word for word (#880 review: MemProse rewrote it; it now runs at recall)
    if not t:find("%S") then return nil end
    local d = tonumber(f.d) or tonumber(f.day) or 0
    local g = A.MemKeepGate(f)
    local head = "hour " .. math.floor(d) .. ((g > 0) and ("; g" .. g) or "") .. ((f.p == "player_claim") and "; the player told you" or "")
    return ("Memory (" .. head .. "): " .. t):sub(1, A.MEMKEEP.lineMax)
end
-- 1210: a long memory is archived whole, in as many lines as it needs - each carries the head, so each keeps the trust gate
function A.MemKeepLines(f)
    local one = A.MemKeepLine(f)
    if not one then return {} end
    local head = one:match("^(Memory %b(): )")
    if not (head and A.HistSplit) then return { one } end
    return A.HistSplit(head, f.t, A.MEMKEEP.lineMax)
end
-- live (StoreCard): hand everything that left this card to the person's archive -> number archived
function A.MemKeepOnStore(token, card, evicted)
    local q = A.MemKeepDrain(card)
    for _, f in ipairs(evicted or {}) do q[#q + 1] = { f = f, why = "size" } end
    if #q == 0 then return 0 end
    if not A.MemKeepIsPerson(token) then return 0 end
    -- an important-memory copy whose fact is still on the card is not a loss (the fact is kept): only orphans go
    local onCard = {}
    for _, f in ipairs(type(card) == "table" and card.facts or {}) do onCard[tostring(f.t)] = true end
    local lines, why, seen, n = {}, {}, {}, 0
    for _, e in ipairs(q) do
        local key = tostring(e.f.t)
        if not onCard[key] and not seen[key] then
            seen[key] = true
            local got = A.MemKeepLines(e.f)
            for _, ln in ipairs(got) do lines[#lines + 1] = ln end
            if #got > 0 then n = n + 1; why[e.why] = (why[e.why] or 0) + 1 end
        end
    end
    if #lines == 0 then return 0 end
    local parts = {}
    for k, n in pairs(why) do parts[#parts + 1] = k .. " " .. n end
    table.sort(parts)
    if A.ArchiveLines then
        A.ArchiveLines(token, lines)
        log(tostring(token) .. ": " .. n .. " memor" .. ((n == 1) and "y" or "ies") .. " moved to the archive (" .. table.concat(parts, ", ") .. ")")
    else
        log(tostring(token) .. ": " .. n .. " memories left the card and NO ARCHIVE is loaded (" .. table.concat(parts, ", ") .. ")")
    end
    return n
end

-- ---------------------------------------------------------------- 1. a file that could not be read is never written over
-- #880 review: a lock alone left the person unable to remember anything - every turn reloaded nothing and every store was
-- refused, session after session (the unreadable text stays in the save and locks again). So a locked file gets a SHADOW: every
-- load and store of that token goes to aic_shadow_<token> instead. The original is never touched (repairable from aic_quar_),
-- the person keeps remembering in the shadow, and next session the original fails again and the shadow is what loads.
A._cardLock = A._cardLock or {}       -- token -> reason (this session)
A._cardLockNull = A._cardLockNull or {} -- token -> true only when unreadable original text was literally "null"
A._cardUnverified = A._cardUnverified or {}
local NOLOCK = { "^aic_vec_", "^aic_quar_", "^aic_shadow_" }   -- recomputable (rebuilds itself) / our own side files
function A.CardLockable(token)
    for _, p in ipairs(NOLOCK) do if tostring(token):find(p) then return false end end
    return true
end
-- the token a load or store of this file really goes to
function A.CardRoute(token)
    token = tostring(token or "")
    if A._cardLock[token] then return "aic_shadow_" .. token end
    return token
end
-- live: lock a person's file for the session and keep what was read, for repair
function A.CardLock(token, reason, raw)
    token = tostring(token or "")
    if token == "" or A._cardLock[token] or not A.CardLockable(token) then return end
    A._cardLock[token] = tostring(reason or "unreadable")
    A._cardLockNull[token] = (raw == "null")
    log("LOCKED " .. token .. " (" .. tostring(reason) .. "): never written over; its loads and stores go to aic_shadow_" .. token)
    if type(raw) == "string" and raw ~= "" and A.StoreCard and A.NewCard then
        local c = A.NewCard()
        c.quar = { token = token, reason = tostring(reason), raw = raw }
        pcall(A.StoreCard, "aic_quar_" .. token, c)
        log("kept the unreadable text of " .. token .. " (" .. #raw .. " bytes) as aic_quar_" .. token)
    end
end
function A.CardUnlockNull(token)
    token = tostring(token or "")
    if not A._cardLock[token] or not A._cardLockNull[token] then return false end
    A._cardLock[token] = nil
    A._cardLockNull[token] = nil
    return true
end
function A.CardLocked(token) return A._cardLock[tostring(token or "")] end
-- a file that failed its checksum but reads cleanly is kept, as read (Ken's decision) - and said so
function A.CardMarkUnverified(token, card)
    token = tostring(token or "")
    A._cardUnverified[token] = true
    log("UNVERIFIED " .. token .. ": its checksum does not match, but it reads cleanly - kept as read ("
        .. #(type(card) == "table" and card.facts or {}) .. " memories); the next store re-seals it")
end

-- pure: a person's name for a token, from what the mod knows (the officer roster), else nil
function A.TokenName(token)
    for _, o in ipairs(A._corpsOfficers or {}) do if o.token == token then return o.name end end
    return nil
end

log("aic_memkeep.lua loaded")
