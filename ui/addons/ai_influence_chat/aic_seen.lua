-- aic_seen.lua - INTEL-WHAT-YOU-SAW slice 1 (Ken approved 2026-11-05, decision ledger INTEL-WHAT-YOU-SAW: "all information should be
-- a commodity"): what your ships see becomes intelligence you hold.
--
-- Every tracker snapshot (md Tracker_req -> AIChat.tracker) carries the hostiles an officer's ship has in sight: H records with who
-- saw them, the count by size, the nearest, its owner's name, the distance and the sector (aic_tracker.lua TrackerParse). Each one
-- is filed in YOUR intel ledger through the existing RecordIntel (aic_uix.lua, unchanged) as an OBSERVATION: certainty 100 when
-- seen and fading 6 an hour (IntelAssess), about its owner's realm, seen by the ship that saw it. From there the existing path does
-- the rest: a realm's prompt hears that you carry material about another realm (BrokerPromptBlock), and an agreed handover is
-- re-checked and priced by who already knows it (BrokerIntel / IntelMarketValue) - the same answer, the same dice, sold once to each
-- buyer. A repeat from the same ship only refreshes the date (RecordIntel's same-source rule); a changed count replaces it (an
-- observation's newer truth). Filing is throttled per contact and ship.
-- Slice 2 (batch 264): YOUR COUNCIL BUSINESS - a realm council's private answer to you (below).
-- Not yet (the ruling's conditions and order): your own fleet (held until a realm can act on what it knows of your fleet - the
-- fronts exclude the player today), relevance to a buyer in the price (condition b), and a realm that caught you leaking its
-- council business refusing your next terms (condition c, part 2; today a traced sale costs relations - BrokerIntel blowback).
-- Who reads it: INTEL > WHAT YOU KNOW (kinds SEEN and COUNCIL), conversations with realms (the broker block). One owner: Claude.
-- SETTINGS > POLITICAL > ESPIONAGE "What you know includes": 1 EVERYTHING YOU SAW (default) / 2 ONLY WHAT YOU GATHERED (nothing filed).
AI_Influence = AI_Influence or {}
local A = AI_Influence
A.SEEN = A.SEEN or { mode = 1 }
A.SEEN.EVERY = A.SEEN.EVERY or 600   -- game seconds between two filings of one contact by one ship
local function log(m) if DebugError then DebugError("[AICHAT][SEEN] " .. tostring(m)) end end
local function s(x) return tostring(x == nil and "" or x) end

-- pure: a realm's display name -> its id, through the faction-name registry (id -> name); nil when unknown
function A.SeenFacId(name, names)
    name = s(name)
    if name == "" or name == "?" then return nil end
    for id, nm in pairs(type(names) == "table" and names or {}) do if s(nm) == name then return s(id) end end
    return nil
end

-- pure: one contact in sight -> a ledger entry; nil when its realm is unknown or it is yours
function A.SeenEntry(h, day, names)
    if type(h) ~= "table" then return nil end
    local fid = A.SeenFacId(h.fac, names)
    if not fid or fid == "player" then return nil end
    local sector, who = s(h.sector), s(h.cmdr)
    local sizes = {}
    if (tonumber(h.l) or 0) > 0 then sizes[#sizes + 1] = math.floor(tonumber(h.l)) .. " large" end
    if (tonumber(h.m) or 0) > 0 then sizes[#sizes + 1] = math.floor(tonumber(h.m)) .. " medium" end
    if (tonumber(h.s) or 0) > 0 then sizes[#sizes + 1] = math.floor(tonumber(h.s)) .. " small" end
    local n = math.floor(tonumber(h.n) or 0)
    if n <= 0 then return nil end
    local tt = n .. " " .. s(h.fac) .. " ship" .. ((n == 1) and "" or "s") .. ((#sizes > 0) and (" (" .. table.concat(sizes, ", ") .. ")") or "")
        .. ((sector ~= "") and (" in " .. sector) or "")
        .. ((s(h.nearest) ~= "" and s(h.nearest) ~= "?") and (", the nearest a " .. s(h.nearest)) or "")
    local key = "seen|" .. fid .. "|" .. sector
    return { sid = key .. "|" .. s(day), skey = key, tt = tt, body = tt, d = tonumber(day) or 0, src = fid, cred = 100, lie = false,
             n = 1, k = "seen", how = "seen", srcNpc = "seen:" .. who, by = who, sec = sector }
end

-- live: file what is in sight now (throttled per contact and ship); -> how many were filed
local last = {}
function A.SeenHarvest(hostiles, now, day, names)
    if tonumber(A.SEEN.mode) ~= 1 or not A.RecordIntel then return 0 end
    now = tonumber(now) or 0
    day = tonumber(day) or ((A.GameDay and A.GameDay()) or math.floor(now / 3600))
    names = names or A._facNames or {}
    local filed = 0
    for _, h in ipairs(hostiles or {}) do
        local e = A.SeenEntry(h, day, names)
        if e then
            local k = e.skey .. "|" .. e.srcNpc
            local lt = last[k]
            if not lt or lt > now or now - lt >= (tonumber(A.SEEN.EVERY) or 600) then
                last[k] = now
                local ok, err = pcall(A.RecordIntel, e)
                if ok then
                    filed = filed + 1
                    log("SEEN filed: " .. e.tt .. " (seen by " .. e.by .. ")")
                else
                    log("SEEN not filed (" .. tostring(err) .. "): " .. e.tt)
                end
            end
        end
    end
    return filed
end
function A.SeenReset() last = {} end

-- ---------------------------------------------------------------- slice 2: YOUR COUNCIL BUSINESS
-- What a realm's council decided about you and told only you: the councils' book (aic_influence.lua A._infBook.book), sittings
-- whose target is the player. Reconcile 2026-11-05: a peace answer (logbook, NEWS, a notification), an accepted protection ("A New
-- Tributary" news) and a renounced oath ("An Oath Renounced" news) are public, so they are not intelligence - selling them would
-- mislead the buyer. Only these three reach you alone. Filed once per sitting (its ref), certain, about that realm, "told to you".
-- Read from the book on each tracker beat when the book has grown (no hook inside another lane's file).
local TOLD = { refuse_protection = "refused to come under your protection",
               accept_terms_from = "accepted the terms you agreed at the table",
               refuse_terms_from = "refused the terms you agreed at the table" }
A.SEEN.TOLD = TOLD
-- day: the sitting's own hour (its time / 3600, the ledger's clock), never later than today - so a sitting filed again after a reload
-- keeps its true age (RecordIntel's same-source rule copies the date)
function A.SeenCouncilEntry(e, today, nameOf)
    if type(e) ~= "table" or e.held or e.refused or s(e.target) ~= "player" then return nil end
    local what, fid = TOLD[s(e.kind)], s(e.fac)
    if not what or fid == "" or fid == "player" or s(e.ref) == "" then return nil end
    if s(e.out):find("^set aside") then return nil end   -- galactic politics off: nothing was decided
    local name = s((nameOf and nameOf(fid)) or fid)
    local tt = name .. "'s council " .. what .. ((s(e.said) ~= "") and (': "' .. s(e.said):sub(1, 160) .. '"') or "")
    local key = "council|" .. fid .. "|" .. s(e.ref)
    local day = math.floor((tonumber(e.t) or 0) / 3600)
    if tonumber(today) and day > tonumber(today) then day = tonumber(today) end
    return { sid = key, skey = key, tt = tt, body = tt, d = day, src = fid, cred = 100, lie = false, n = 1,
             k = "council", how = "told", srcNpc = "council:" .. s(e.ref), by = name .. "'s council", ref = s(e.ref) }
end

-- live: file the book's sittings addressed to you that are not filed yet -> how many were filed
local filedRef = {}
function A.SeenCouncilHarvest(book, today, nameOf)
    if tonumber(A.SEEN.mode) ~= 1 or not A.RecordIntel then return 0 end
    today = tonumber(today) or (A.GameDay and A.GameDay()) or nil
    nameOf = nameOf or (A.FactionName and function(id) return A.FactionName(id) end) or nil
    local n = 0
    for _, e in ipairs(type(book) == "table" and book or {}) do
        local x = A.SeenCouncilEntry(e, today, nameOf)
        if x and not filedRef[x.sid] then
            filedRef[x.sid] = true
            local ok, err = pcall(A.RecordIntel, x)
            if ok then n = n + 1; log("COUNCIL filed: " .. x.tt) else log("COUNCIL not filed (" .. tostring(err) .. "): " .. x.tt) end
        end
    end
    return n
end
function A.SeenCouncilReset() filedRef = {} end

if RegisterEvent then
    local bookSeq = nil   -- the councils' book is read again only when it has grown (or was restored after a reload)
    RegisterEvent("AIChat.tracker", function(_, raw)
        if tonumber(A.SEEN.mode) ~= 1 then return end
        if A.TrackerParse then
            local ok, snap = pcall(A.TrackerParse, raw)
            if ok and type(snap) == "table" then
                local t = 0
                pcall(function() t = tonumber(GetCurTime()) or 0 end)
                A.SeenHarvest(snap.hostiles, t)
            end
        end
        local b = A._infBook
        if type(b) == "table" and type(b.book) == "table" and b.bookSeq ~= bookSeq then
            bookSeq = b.bookSeq
            pcall(A.SeenCouncilHarvest, b.book)
        end
    end)
end
log("aic_seen.lua loaded")
