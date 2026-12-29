-- aic_storeguard.lua - #781 NEVER WRITE A RECORD BEFORE READING IT, for every store that registers.
--
-- Live (#779): the battle record held 30 battles; after a UI reload a battle arrived before the lazy load had finished
-- and its save wrote a one-battle list over the stored one. The same shape - a store that keeps a default table from file
-- load, hydrates lazily, and saves on its first event - was found in eight more stores (the player's doctrine, his
-- contract record, faction treasuries, war needs and deals, boards of inquiry, rivals, ROE incidents, mentorships).
-- Each registers here: a write that arrives before its stored record has been read is HELD (and the read is started);
-- once the read has landed and been merged by the store's own load callback, the store's save runs. Nothing else changes.
-- Loaded straight after aic_uix.lua (which defines StoreCard/LoadCard), before every store that registers.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][STOREGUARD] " .. tostring(m)) end end

A._sg = A._sg or { reg = {}, loaded = {}, held = {} }
local SG = A._sg
SG.again = SG.again or {}

-- #59 PERF-4: cold records defer their first LoadCard until first read/use or held write
local LAZY_COLD = {
    aic_ledger_ax = true,
}
local function isLazyToken(tok)
    if LAZY_COLD[tok] then return true end
    return type(tok) == "string" and tok:match("^aic_inbox_p%d%d$") ~= nil
end

-- a store says: this token is mine; here is how I save, and how I load
-- again (review 1210): true = this store's load callback MERGES what is stored into what is already in memory, so a first read that
-- timed out may be tried again later. Any other store keeps its write guard shut for the session: what is on file stays as it is.
function A.GuardStore(token, saveFn, hydrateFn, again)
    if type(token) ~= "string" or type(saveFn) ~= "function" then return false end
    local lazy = isLazyToken(token)
    SG.reg[token] = { save = saveFn, hydrate = hydrateFn, lazy = lazy, again = again == true }
    -- #805 EAGER: the read starts at registration (every store registers at the end of its file, i.e. at UI load). Holding
    -- the WRITE was not enough (#803, live): an event that changed a store's memory before its read landed kept those fresh
    -- values over the stored ones, because the merges fill only what is missing. Every hydrate is flag-guarded (one read).
    -- Cold stores (#59 PERF-4) defer their read until GuardEnsure/StoreCard/first consumer.
    if not lazy and type(hydrateFn) == "function" then pcall(hydrateFn) end
    return true
end

function A.GuardEnsure(token)
    local r = SG.reg[token]
    if r and not SG.loaded[token] and type(r.hydrate) == "function" then
        pcall(r.hydrate)
    end
end

function A.GuardMarkLoaded(token)
    if SG.reg[token] and not SG.held[token] then
        SG.loaded[token] = true
        return true
    end
    return false
end

if not SG.wrapped and type(A.StoreCard) == "function" and type(A.LoadCard) == "function" then
    SG.wrapped = true
    local origStore, origLoad = A.StoreCard, A.LoadCard
    A.StoreCardRaw = origStore
    A.StoreCard = function(token, card, ...)
        local r = SG.reg[token]
        if r and not SG.loaded[token] then
            if not SG.held[token] then log("write to " .. tostring(token) .. " held until its stored record is read") end
            SG.held[token] = true
            if SG.again[token] then   -- review 1210: the first read never arrived and the store thinks it has read: read again with its own callback
                local cb = SG.again[token]
                SG.again[token] = nil
                pcall(A.LoadCard, token, cb)
            elseif type(r.hydrate) == "function" then pcall(r.hydrate) end
            return
        end
        return origStore(token, card, ...)
    end
    A.LoadCard = function(token, cb, retries)
        local r = SG.reg[token]
        if not r then return origLoad(token, cb, retries) end
        -- GEMINI #59 PERF-2: pass retries straight through (cb is already guarded) and never unlock write guard on timeout
        if retries and retries > 0 then return origLoad(token, cb, retries) end
        return origLoad(token, function(card, ...)
            local _, loadReason = ...
            if loadReason == "timeout" then
                log("load of " .. tostring(token) .. " timed out - write guard stays closed")
                if cb then pcall(cb, card, ...) end
                if r.again then SG.again[token] = cb end
                return
            end
            local ok, err = true, nil
            if cb then ok, err = pcall(cb, card, ...) end
            SG.loaded[token] = true
            if not ok then log("load callback of " .. tostring(token) .. " failed: " .. tostring(err)) end
            if SG.held[token] then
                SG.held[token] = nil
                log("held write to " .. tostring(token) .. " done after the read")
                pcall(r.save)
            end
        end, retries)
    end
end
-- CODEX FIX6: the existing contact index uses the same eager read-before-write guard.
if A.RegisterInitiativeStore then A.RegisterInitiativeStore() end
log("aic_storeguard.lua loaded")
