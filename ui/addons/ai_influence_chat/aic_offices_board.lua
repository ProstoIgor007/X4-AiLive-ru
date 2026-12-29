-- aic_offices_board.lua - UI-25 CORPS > OFFICES, the facts (pure; officesboardgate). The approved "AiLive UI - Every Screen"
-- canvas, Offices artboard (UI-CANVAS-3 Q1, Ken 2026-11-03): every post outside the chain of command and who holds it, by
-- family, and one officer's every post.
--   THE FLEET'S STAFF   the Fleet Career Manager (aic_career.lua: CareerOfficeHolder, CareerOfficeShore)
--   THE DIRECTORATE     the Director of Intelligence (not yet established: you direct it yourself - Codex's office, asked), the
--                       case officers on the counter-intelligence files (aic_ci.lua poi[].case, pursued), security screening
--                       (chosen for each screening, aic_clearance.lua - not a post anyone holds)
--   CIVIL POSTS         your station managers (the engine's own manager of each station)
--   OFFICES OF STATE    not yet established
-- A seat in the chain comes from the corps registry (aic_corps.lua st.by / CorpsLayout); DUAL-HATTED means an office AND a
-- seat. Only what is built and recorded is drawn: a turned officer looks like anyone else until caught.
-- ASCII only in every literal (#422).

AI_Influence = AI_Influence or {}
local A = AI_Influence

A.OFFB = A.OFFB or {}
A.OFFB.FILTERS = { "ALL", "HELD", "DUAL-HATTED", "VACANT" }

local function s(x) return tostring(x == nil and "" or x) end

-- pure: an officer's name with their rank title, from the roster (title(rank) is the corps' own)
local function person(ctx, tok, fallback)
    local o = ctx.byTok and ctx.byTok[s(tok)]
    local name = (o and o.name) or fallback or "?"
    local rank = o and ctx.rankOf and ctx.rankOf(o) or nil
    local t = rank and ctx.title and ctx.title(rank) or nil
    return (t and t ~= "") and (t .. " " .. name) or name
end
-- pure: the seat an officer holds in the chain -> words, billet id (nil = no seat)
local function seatOf(ctx, tok)
    local bid = ctx.st and ctx.st.by and ctx.st.by[s(tok)]
    local b = bid and ctx.layout and ctx.layout.byId[bid]
    if not b then return "No seat - in the corps pool", nil end
    local t = ctx.title and ctx.title(b.rank) or ""
    return ((t ~= "") and (t .. ", ") or "") .. s(b.scope), bid
end

-- pure: the offices by family, and what stands vacant.
-- ctx = { st (A._corps), layout (CorpsLayout()), byTok { token -> officer }, rankOf(o), title(rank), careerHolder (token|nil),
--         careerShore (bool), poi (A._ciPoi), stations ({ name, code, sector, mgr }), nameOf(fac), admiral (occupant|nil) }
-- -> groups { { name, where, rows = { { office, who, tok, dual, seat, doing, vacant } } } }, vacant { { office, why, go } }
-- DEC-111: service days as words, never "day N" (the same rule as aic_corps_board CorpsDaysWord; this board stands alone)
local function forDays(d, now)
    d, now = tonumber(d), tonumber(now) or (A.GameDay and tonumber(A.GameDay()))
    if not d or not now then return "" end
    local n = math.max(0, math.floor(now - d))
    return (n == 1) and " for 1 day" or (" for " .. n .. " days")
end
function A.OfficesBoard(ctx)
    ctx = ctx or {}
    local groups, vacant = {}, {}
    local adm = ctx.admiral and person(ctx, ctx.admiral.t, ctx.admiral.n) or nil

    -- THE FLEET'S STAFF
    -- the Admiral holding the office himself answers to you, not to himself (live 2026-11-03)
    local selfAdm = ctx.admiral and ctx.careerHolder and s(ctx.admiral.t) == s(ctx.careerHolder)
    local staff = { name = "THE FLEET'S STAFF", where = (adm and not selfAdm) and ("answers to " .. adm) or "answers to you", rows = {} }
    if ctx.careerHolder then
        local seat, bid = seatOf(ctx, ctx.careerHolder)
        staff.rows[#staff.rows + 1] = { office = "Fleet Career Manager", who = person(ctx, ctx.careerHolder), tok = s(ctx.careerHolder),
            dual = (bid ~= nil) and not ctx.careerShore, seat = seat,
            doing = "Proposes every posting in the Fleet, and looks after the careers of officers with no reporting senior." }
    else
        staff.rows[#staff.rows + 1] = { office = "Fleet Career Manager", who = "vacant", vacant = true, seat = "-",
            doing = "Each officer's reporting senior proposes the postings of their own command." }
        vacant[#vacant + 1] = { office = "Fleet Career Manager", why = "Appoint from an officer's file (ROSTER). Any officer on the roster may hold it.", go = "roster" }
    end
    groups[#groups + 1] = staff

    -- THE DIRECTORATE
    local dir = { name = "THE DIRECTORATE", where = "answers to you", rows = {} }
    -- 316 (DEC80 pairing, live #1105b315: THE DIRECTORATE showed Jianyu Antonov appointed while OFFICES still said "none
    -- appointed"): the Director the office record holds (ctx.director, THE DIRECTORATE's own reader); a record still being read
    -- says so and is never drawn as vacant
    local dI = ctx.director
    if type(dI) == "table" and s(dI.token) ~= "" then
        local seat, bid = seatOf(ctx, dI.token)
        dir.rows[#dir.rows + 1] = { office = "Director of Intelligence", who = person(ctx, dI.token, dI.name), tok = s(dI.token),
            dual = (bid ~= nil) and (dI.dual ~= false), seat = seat,
            doing = "Runs the Directorate: counter-intelligence, security screening and your agents abroad answer to them." }
    elseif ctx.directorReading then
        dir.rows[#dir.rows + 1] = { office = "Director of Intelligence", who = "the office's record is still being read", seat = "-",
            doing = "Who holds it shows once the record is read." }
    else
        dir.rows[#dir.rows + 1] = { office = "Director of Intelligence", who = "none appointed - you direct it yourself", vacant = true, seat = "-",
            doing = "You assign each counter-intelligence case yourself." }
        vacant[#vacant + 1] = { office = "Director of Intelligence", why = "No Director is appointed yet; you direct the Directorate yourself." }
    end
    local cases = {}
    for _, p in pairs(type(ctx.poi) == "table" and ctx.poi or {}) do
        if type(p) == "table" and p.st == "pursued" and type(p.case) == "table" and s(p.case.tk) ~= "" then cases[#cases + 1] = p end
    end
    table.sort(cases, function(a, b) return (tonumber(a.case.d) or 0) < (tonumber(b.case.d) or 0) end)
    for _, p in ipairs(cases) do
        local seat, bid = seatOf(ctx, p.case.tk)
        -- a realm by its name, never its raw id (#85 playertextgate R1)
        local realm = (ctx.nameOf and ctx.nameOf(p.o, p.on)) or ((s(p.on) ~= "") and s(p.on)) or "an unknown realm"
        dir.rows[#dir.rows + 1] = { office = "Case officer - the " .. realm .. " file", who = person(ctx, p.case.tk, p.case.nm), tok = s(p.case.tk),
            dual = bid ~= nil, seat = seat, doing = "Pursuing " .. s(p.nm) .. forDays(p.case.d, ctx.day) .. "." }
    end
    dir.rows[#dir.rows + 1] = { office = "Security screening", who = "the sharpest investigator, chosen for each screening", seat = "-",
        doing = "Screens officers asking for a higher clearance." }   -- SHOW-DONT-TELL-1 (519)
    groups[#groups + 1] = dir

    -- CIVIL POSTS
    local civ = { name = "CIVIL POSTS", where = "answer to you", rows = {} }
    for _, e in ipairs(type(ctx.stations) == "table" and ctx.stations or {}) do
        if type(e) == "table" then
            local st = s(e.name) .. ((s(e.code) ~= "") and (" (" .. s(e.code) .. ")") or "")
            if e.mgr and s(e.mgr) ~= "" then
                civ.rows[#civ.rows + 1] = { office = "Station manager - " .. st, who = s(e.mgr), seat = "Manager of the station",
                    doing = "Runs the station's trade and production on its own account." }
            else
                civ.rows[#civ.rows + 1] = { office = "Station manager - " .. st, who = "vacant", vacant = true, seat = "-",
                    doing = "Without a manager the station does not trade on its own." }
                vacant[#vacant + 1] = { office = "Station manager - " .. st, why = "Assign a manager at the station itself." }
            end
        end
    end
    if #civ.rows == 0 then civ.rows[#civ.rows + 1] = { office = "Station manager", who = "you own no stations", vacant = true, seat = "-", doing = "" } end
    groups[#groups + 1] = civ

    -- OFFICES OF STATE - CLAUDE GB3: the Governor from Codex's read-only warrant (A.OfficeWarrant via A.OfficeRead); the rest not yet
    local gw = A.OfficeRead and A.OfficeRead("governor")
    local ost = { name = "OFFICES OF STATE", where = gw and "answer to you" or "not yet established", rows = {} }
    if gw then
        local job = A.OfficeDutiesLine and A.OfficeDutiesLine(gw, 120) or s(gw.job)
        if type(gw.available) == "table" and gw.available.holders == true then
            for _, hd in ipairs(type(gw.holders) == "table" and gw.holders or {}) do
                local secs = {}
                for _, sc in ipairs(type(hd.sectors) == "table" and hd.sectors or {}) do secs[#secs + 1] = s(sc.name) end
                ost.rows[#ost.rows + 1] = { office = "Governor - " .. table.concat(secs, ", "), who = person(ctx, hd.token, hd.name), tok = s(hd.token),
                    seat = "-", doing = job }
            end
            if #ost.rows == 0 then ost.rows[#ost.rows + 1] = { office = "Governor", who = "none appointed", seat = "-", doing = job } end
        else
            ost.rows[#ost.rows + 1] = { office = "Governor", who = "not available yet", seat = "-", doing = job }
        end
    end
    ost.rows[#ost.rows + 1] = { office = "Treasurer, Works Director, Magistrate ...", who = "not yet established", vacant = true, seat = "-", doing = "" }
    groups[#groups + 1] = ost
    return groups, vacant
end

-- pure: does a row pass the filter
function A.OfficesKeep(row, filter)
    filter = s(filter)
    if filter == "HELD" then return not row.vacant end
    if filter == "DUAL-HATTED" then return row.dual == true end
    if filter == "VACANT" then return row.vacant == true end
    return true
end

-- pure: one officer's every post -> { who, hats = { { kind, what, answers } }, note }, nil when the token holds nothing here
function A.OfficesHats(ctx, groups, tok)
    tok = s(tok)
    if tok == "" then return nil end
    local hats = {}
    local seat, bid = seatOf(ctx, tok)
    if bid then
        local sup = ctx.superiorOf and ctx.superiorOf(bid) or nil
        hats[#hats + 1] = { kind = "THE CHAIN", what = seat, answers = sup and ("answers to " .. person(ctx, sup.t, sup.n)) or "answers to you" }
    end
    for _, g in ipairs(groups or {}) do
        for _, r in ipairs(g.rows or {}) do
            if r.tok == tok then hats[#hats + 1] = { kind = g.name, what = r.office, answers = g.where } end
        end
    end
    if #hats == 0 then return nil end
    local note
    local offices = #hats - (bid and 1 or 0)
    if bid and offices > 0 then
        note = "Two posts at once: the seat in the chain keeps its orders while the office is held. Relieved of one, the officer keeps the other."
    elseif offices > 1 then
        note = "Several offices at once."
    end
    return { who = person(ctx, tok), hats = hats, note = note }
end

if DebugError then DebugError("[AICHAT][OFFB] aic_offices_board.lua loaded") end
