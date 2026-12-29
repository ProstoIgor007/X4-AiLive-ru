-- aic_search.lua - "GO FIND WHAT HAPPENED TO THEM" (#835, GH #41 / SPEC-824 phases 2-3)
--
-- Ken, 2026-10-25: "this kind of gameplay ties directly into a rescue mission operation, a fleet of ships goes missing, 'Go
-- find what happened to them'". An officer of yours is ordered to search for a ship, a fleet or a person. Where to look is
-- what your records hold: the MIA register (adrift in a suit, #831), the loss log (every ship of yours destroyed, kept here),
-- the corps (who held which post on which ship), the census and your ship list. The searcher really flies there (MD: the
-- recon flight, #735); what he reports is the engine's read of the scene when he is there - the ship sought, our people in
-- space suits by name, the hostiles - and our survivors are picked up by vanilla's own RescueInRange (aiscripts
-- order.rescue.inrange.xml -> RescueShip, which keeps the person: create_npc_template). The MIA census then finds him aboard:
-- RECOVERED. The report travels like any report (#826): out of comms range it waits with the searcher.
local A = AI_Influence
if not A then return end
local function log(m) if DebugError then DebugError("[AICHAT][SEARCH] " .. tostring(m)) end end

A.SEARCH = { LOSSES = 30 }
A._mia = A._mia or { list = {} }

local function norm(s)
    return (tostring(s or ""):lower():gsub("^%s+", ""):gsub("%s+$", ""):gsub("^the%s+", ""))
end
-- a name matches the words: the same, the words inside the name, or the whole name inside the words ("the Erebus in X")
local function hit(name, q)
    local n = norm(name)
    if n == "" or q == "" or #q < 3 then return false end
    return n == q or n:find(q, 1, true) ~= nil or (#n >= 4 and q:find(n, 1, true) ~= nil)
end

-- pure: whom or what to search for, and where they were last known -> { kind, name, seed, id, sector, why } | nil, why
-- src = { mia = {...}, losses = {...}, own = OwnShipList(), officers = census rows, seats = corps seats }
function A.SearchResolve(target, src)
    src = type(src) == "table" and src or {}
    local q = norm(target)
    if #q < 3 then return nil, "whom or what should be searched for?" end
    local idq = tostring(target or ""):match("(%u%u%u%-%d%d%d)")
    -- 1. one of ours adrift in a suit: where the suit was last seen
    for _, m in ipairs(src.mia or {}) do
        if m.state == "adrift" and hit(m.name, q) then
            return { kind = "person", name = m.name, seed = m.seed, sector = m.sector, why = "adrift since the " .. tostring(m.ship) .. " was lost" }
        end
    end
    -- 2. a ship of yours that still exists: where it is
    for _, r in ipairs(src.own or {}) do
        if (idq and r.id == idq) or hit(r.name, q) then return { kind = "ship", name = r.name, id = r.id, sector = r.sector } end
    end
    -- 3. a ship of yours that was lost: where it died (newest first)
    local L = src.losses or {}
    for i = #L, 1, -1 do
        local l = L[i]
        if (idq and l.id == idq) or hit(l.ship, q) then
            return { kind = "lost", name = l.ship, id = l.id, sector = l.sector, seed = l.seed, who = l.name }
        end
    end
    -- 4. an officer the census saw: where his ship is
    for _, o in ipairs(src.officers or {}) do
        if hit(o.name, q) then return { kind = "person", name = o.name, seed = o.seed, id = o.id, sector = o.sector } end
    end
    -- 5. an officer who holds a post but whom the census no longer sees: his last ship, alive or lost
    for _, occ in pairs(src.seats or {}) do
        if type(occ) == "table" and hit(occ.n, q) then
            local seed = A.WhereSeed and A.WhereSeed(occ.t) or nil
            for _, r in ipairs(src.own or {}) do
                if norm(r.name) == norm(occ.s) then return { kind = "person", name = occ.n, seed = seed, id = r.id, sector = r.sector, last = occ.s } end
            end
            for i = #L, 1, -1 do
                if norm(L[i].ship) == norm(occ.s) then return { kind = "person", name = occ.n, seed = seed, id = L[i].id, sector = L[i].sector, last = occ.s } end
            end
            return nil, "there is no word of where " .. tostring(occ.n) .. " was last - name the sector to search"
        end
    end
    return nil, "nothing is known of \"" .. tostring(target) .. "\" - name the sector to search"
end

function A.SearchSources()
    local seats = (type(A._corps) == "table" and A._corps.seat) or {}
    return { mia = A._mia.list, losses = A._mia.losses, own = A.OwnShipList and A.OwnShipList() or {},
             officers = A._corpsOfficersAll or A._corpsOfficers or {}, seats = seats }
end

-- pure: "go find what happened to the Erebus" -> the search the player ordered, when the model wrote none
local PAT = { "find out what happened to%s+(.+)", "find what happened to%s+(.+)", "go and find%s+(.+)", "go find%s+(.+)",
              "search for%s+(.+)" }
function A.SearchFloor(text, olist)
    for _, o in ipairs(olist or {}) do
        if type(o) == "table" and tostring(o.verb):lower() == "search" then return nil end
    end
    local low = " " .. tostring(text or ""):lower() .. " "
    -- "go find X and tell him ..." is a letter (#823), not a search
    if low:find(" tell ", 1, true) or low:find("message", 1, true) or low:find(" letter", 1, true) then return nil end
    for _, p in ipairs(PAT) do
        local t = low:match(p)
        if t then
            t = t:gsub("[%.!?;:].*$", ""):gsub(",.*$", ""):gsub("%s+and%s+.*$", ""):gsub("^%s+", ""):gsub("%s+$", "")
            if #t >= 3 then
                -- the officer decides WHO goes: his recon steps become the search (live: he sent his three Odysseys "to sweep
                -- the sector" as recon, and a search was added for his own ship besides - words and deeds apart)
                local conv = 0
                for _, o in ipairs(olist or {}) do
                    if type(o) == "table" and tostring(o.verb):lower() == "recon" then
                        o.verb, o.target, conv = "search", t, conv + 1   -- the sought; his "sector" stays as written
                    end
                end
                if conv > 0 then return nil, conv, t end
                return { verb = "search", target = t }
            end
        end
    end
    return nil
end

-- pure: the suits row from MD "seed~name~idcode~female^..." -> { {seed, name, id, female}, ... }
function A.SearchSuits(rows)
    local out = {}
    for rec in tostring(rows or ""):gmatch("([^%^]+)") do
        local sd, nm, id, fem = rec:match("^([^~]*)~([^~]*)~([^~]*)~([^~]*)$")
        if sd and sd ~= "" then out[#out + 1] = { seed = sd, name = nm, id = id, female = fem == "1" } end
    end
    return out
end

-- pure: MD's report -> title, body, priority (what the commander reads; in-world, the engine's facts)
function A.SearchReport(p)
    local who = tostring(p.officer or "Your officer") .. ((p.ship or "") ~= "" and (" (" .. p.ship .. ")") or "")
    local sought = tostring(p.sought or "them")
    if p.ok ~= "1" then
        return "SEARCH FAILED - " .. sought, who .. " could not search for " .. sought .. ": " .. tostring(p.why or "no word") .. ".", "high"
    end
    local parts = {}
    local q = tostring(p.q or "none")
    -- a person is sought through the ship they were last on: say which is which
    local person = (p.qseed or "") ~= ""
    local vessel = person and ((p.qship or "") ~= "" and (sought .. "'s last ship, the " .. p.qship .. ",") or (sought .. "'s last ship"))
        or ("the " .. sought)
    if q == "here" then parts[#parts + 1] = vessel .. " is here"
    elseif q == "gone" then parts[#parts + 1] = vessel .. " is gone - destroyed"
    elseif q:match("^elsewhere:") then parts[#parts + 1] = vessel .. " is not here - it is in " .. q:gsub("^elsewhere:", "") .. " now" end
    local suits = A.SearchSuits(p.suits)
    local found, others = nil, {}
    for _, s in ipairs(suits) do
        if (p.qseed or "") ~= "" and s.seed == p.qseed then found = s else others[#others + 1] = s.name end
    end
    if found then parts[#parts + 1] = found.name .. " is alive, adrift in a space suit" end
    if #others > 0 then parts[#parts + 1] = (found and "and " or "") .. #others .. " of ours adrift in suits: " .. table.concat(others, ", ") end
    if #suits == 0 then parts[#parts + 1] = "no survivors of ours in space suits"
    elseif p.rescue == "1" then parts[#parts + 1] = "picking them up now"
    else parts[#parts + 1] = "no room aboard to take them in - send a ship with a dock" end
    if person and not found then parts[#parts + 1] = "no sign of " .. sought .. " in a space suit" end
    parts[#parts + 1] = (p.ev or "no hostile ships")
    local body = who .. " searched " .. tostring(p.sector or "the sector") .. " for " .. sought .. ": " .. table.concat(parts, "; ") .. "."
    return "SEARCH - " .. sought, body, (#suits > 0 or found) and "high" or "normal"
end

local function day() return (A.GameDay and A.GameDay()) or 0 end
local function parse(param)
    local p = {}
    for pair in tostring(param or ""):gmatch("([^|]+)") do
        local eq = pair:find("=", 1, true)
        if eq then p[pair:sub(1, eq - 1)] = pair:sub(eq + 1) end
    end
    return p
end

-- pure (583): the ship our people in that sector were lost with - the newest loss there on the loss log; else plain words
function A.SearchLostShipIn(losses, sector)
    for i = #(type(losses) == "table" and losses or {}), 1, -1 do
        local e = losses[i]
        if type(e) == "table" and tostring(e.sector or "") ~= "" and tostring(e.sector) == tostring(sector) and tostring(e.ship or "") ~= "" then
            return tostring(e.ship), tostring(e.seed or "")   -- 584: and the seed of the officer who commanded it ("" = not on record)
        end
    end
    return "a ship of ours", ""
end
if RegisterEvent then
    -- every ship of yours destroyed: where, and who commanded it (the census by idcode - the pilot is already ejected, #831b)
    RegisterEvent("AIChat.corps_lost", function(_, param)
        local p = parse(param)
        if (p.id or "") == "" then return end
        if A.MiaHydrate then A.MiaHydrate() end
        local seed, name = p.seed, nil
        for _, o in ipairs(A._corpsOfficersAll or A._corpsOfficers or {}) do
            if o.id == p.id then seed, name = (seed and seed ~= "") and seed or o.seed, o.name end
        end
        A._mia.losses = A._mia.losses or {}
        local L = A._mia.losses
        L[#L + 1] = { id = p.id, ship = p.ship, sector = p.sector, seed = seed, name = name, d = day() }
        -- CLAUDE (Codex paused) 573 LOSS-ARC-1: who brought it down, as the engine named them (the loss call and the inquiry say it)
        if (p.by or "") ~= "" then L[#L].by = p.by end
        if (p.byship or "") ~= "" then L[#L].byship = p.byship end
        while #L > A.SEARCH.LOSSES do table.remove(L, 1) end
        if A.MiaSave then A.MiaSave() end
        log("LOSS " .. tostring(p.ship) .. " " .. p.id .. " in " .. tostring(p.sector) .. (name and (" (" .. name .. ")") or ""))
    end)
    RegisterEvent("AIChat.search_report", function(_, param)
        local p = parse(param)
        local title, body, pri = A.SearchReport(p)
        -- CLAUDE VOICE-ALL V7 (AGENT-WAYS): the officer you sent to search reports in their own words
        local sp = { name = tostring(p.officer or ""), role = "the officer the commander sent to search", officer = true }
        if not (A.VoiceFrom and A.VoiceFrom(sp, title, body, pri, tostring(p.id or ""), "The commander sent you to search for missing people, and you are reporting what you found.", tostring(p.officer or "Search"), "personnel")) then
            pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = title, body = body, sender = tostring(p.officer or "Search"),
                priority = pri, cmdid = tostring(p.id or "") }) end)
        end
        -- people of ours found adrift are in the MIA register from now on (quietly: this report already says it)
        if p.ok == "1" and A.MiaAdrift then
            -- CLAUDE (Codex paused) 583 (live 582: "adrift in a space suit after the a lost ship was lost"): the ship they were lost
            -- with is the newest loss of ours in that sector on the loss log; when the log has none the register says so plainly
            local lostWith = A.SearchLostShipIn and A.SearchLostShipIn((A._mia or {}).losses, p.sector) or "a ship of ours"
            -- CLAUDE 584 (live 583: six crew shown as LIEUTENANT on the memorial): the loss log names the officer of that ship;
            -- everyone else found adrift there is crew
            local _, officerSeed = nil, ""
            if A.SearchLostShipIn then _, officerSeed = A.SearchLostShipIn((A._mia or {}).losses, p.sector) end
            for _, s in ipairs(A.SearchSuits(p.suits)) do
                local crew = (tostring(officerSeed or "") ~= "" and tostring(s.seed) ~= tostring(officerSeed)) and "1" or "0"
                A.MiaAdrift("seed=" .. s.seed .. "|name=" .. s.name .. "|ship=" .. lostWith .. "|sector=" .. tostring(p.sector) .. "|suit=" .. s.id
                    .. "|crew=" .. crew .. "|female=" .. (s.female and "1" or "0"), true)
            end
            -- CLAUDE (Codex paused) 586 LOSS-ARC-1: "picking them up now" is a promise - the ship that went answers for it once
            if p.rescue == "1" and A.LossRescueSent then pcall(A.LossRescueSent, p) end
        end
        log("REPORT " .. title .. " :: " .. body:sub(1, 240))
    end)
end
log("aic_search.lua loaded")
