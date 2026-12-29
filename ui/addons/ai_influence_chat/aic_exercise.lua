-- aic_exercise.lua - THE CHAIN-OF-COMMAND EXERCISE (Ken 2026-10-28: "we need to force officers into every seat of the chain of
-- command to validate it all works"). Live: 36 officers, 35 of them Lieutenants, 8 billets vacant - the Commander seats of a
-- task group cannot be filled by the regulations (a billet takes its own rank, or one grade below ACTING), so most of the
-- chain (task group command, delegation two levels down, reports up) has never run.
-- FILL seats every authorised vacant billet, top down, with the best officer not yet posted (highest rank, then combined skill),
-- ACTING and marked as an exercise appointment (seat.x). Only the rank rule is waived: the establishment, a posting bar, one seat
-- per officer still hold. Filling a seat alone does not write a career record. The normal service, career and appointment
-- rules apply once the officer holds it. END removes exactly the exercise seats.
-- The DEBUG tab's CHAIN EXERCISE page (aic_truth_ui.lua) holds the two buttons and the check: every seat, its occupant, and who
-- he reports to by the corps' own resolver. Its own file: aic_corps.lua is the corps; this is a test of it.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][EXERCISE] " .. tostring(m)) end end

local RANK_N = {}
for i, k in ipairs(A.CORPS_RANKS or {}) do RANK_N[k] = i end

-- pure: the layout's billets top down (breadth first: a parent before its children, the layout's own order within a rank)
function A.ExerciseOrder()
    local L = A.CorpsLayout()
    local out = {}
    for i = #(A.CORPS_RANKS or {}), 1, -1 do
        for _, b in ipairs(L.byRank[A.CORPS_RANKS[i]] or {}) do out[#out + 1] = b end
    end
    return out
end

-- pure: fill every authorised vacant billet of st from officers (roster rows) -> the seats made { billet, name, rank, acting }
-- only (620) = a set of billet ids: fill just those seats (the non-commissioned sweep below); nil = every vacant seat
function A.ExerciseFill(st, officers, registry, day, only)
    local made = {}
    if type(st) ~= "table" then return made, "the Officer Corps is not loaded yet" end
    local pool = {}
    for _, o in ipairs(officers or {}) do
        -- CLAUDE (Codex paused) 620 (live 2026-11-13: a Corporal acting Captain of Squadron 2, a Lance Corporal acting Commander
        -- of Task Group 2A): a pilot of a small craft serves in the non-commissioned ranks and holds no officer's seat (NCM-1)
        if o.token and not st.by[o.token] and not (A.CorpsNcmMember and A.CorpsNcmMember(st, o)) then
            local barred = (A.CorpsOutsideNavy and A.CorpsOutsideNavy(o)) or (A.PersonnelBarred and A.PersonnelBarred(tostring(o.token), "post", { read = true }))
            if not barred then
                local rk = (A.CorpsRankOf and A.CorpsRankOf(o, registry)) or "lieutenant"
                pool[#pool + 1] = { o = o, rank = rk, n = RANK_N[rk] or 1,
                                    sk = (o.skills and tonumber(o.skills.combined)) or 0 }
            end
        end
    end
    table.sort(pool, function(a, b)
        if a.n ~= b.n then return a.n > b.n end
        if a.sk ~= b.sk then return a.sk > b.sk end
        return tostring(a.o.name) < tostring(b.o.name)
    end)
    for _, b in ipairs(A.ExerciseOrder()) do
        if #pool == 0 then break end
        if A.CorpsAuthorised(b.id, st.tier) and not st.seat[b.id] and (not only or only[b.id]) then
            local p = table.remove(pool, 1)
            st.seat[b.id] = { t = p.o.token, a = true, x = "exercise", n = p.o.name, s = p.o.ship, sid = p.o.id, r = p.rank, d = day,
                              ts = A.GameSeconds and A.GameSeconds() or nil }
            st.by[p.o.token] = b.id
            table.insert(st.log, 1, { d = day, what = "EXERCISE ACTING " .. tostring(A.CorpsTitle(b.rank)) .. " - " .. b.scope, who = p.o.name })
            made[#made + 1] = { billet = b.id, scope = b.scope, name = p.o.name, rank = p.rank, need = b.rank }
        end
    end
    while #st.log > 40 do table.remove(st.log) end
    return made
end

-- pure: remove exactly the exercise seats -> how many
function A.ExerciseVacate(st, day)
    if type(st) ~= "table" then return 0 end
    local n = 0
    for id, occ in pairs(st.seat) do
        if occ.x == "exercise" then
            st.seat[id] = nil
            if st.by[occ.t] == id then st.by[occ.t] = nil end
            n = n + 1
        end
    end
    if n > 0 then table.insert(st.log, 1, { d = day, what = "the exercise is over: " .. n .. " exercise seat(s) vacated", who = "" }) end
    while #st.log > 40 do table.remove(st.log) end
    return n
end

-- pure (620): an exercise seat held by a pilot of the non-commissioned ranks passes to an officer - the same fill, for those
-- seats only (a seat that was vacant before stays vacant: FILL EVERY SEAT is the player's button). Real appointments are not
-- touched: Fleet Personnel's own transfer (aic_corps.lua CorpsNcmMigration) passes those on, announced.
-- -> { out = { { billet, scope, name } }, made = ExerciseFill's rows }
function A.ExerciseNcmSweep(st, officers, registry, day)
    local res = { out = {}, made = {} }
    if type(st) ~= "table" or type(st.seat) ~= "table" or type(st.by) ~= "table" or not A.CorpsNcmMember then return res end
    local L = A.CorpsLayout()
    local ids, only = {}, {}
    for id, occ in pairs(st.seat) do
        if occ.x == "exercise" and (A.CorpsNcmMember(st, occ.t) or (A.CorpsOutsideNavy and A.CorpsOutsideNavy(occ.t))) then ids[#ids + 1] = id end
    end
    if #ids == 0 then return res end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local occ = st.seat[id]
        st.seat[id] = nil
        if st.by[occ.t] == id then st.by[occ.t] = nil end
        only[id] = true
        res.out[#res.out + 1] = { billet = id, scope = (L.byId[id] and L.byId[id].scope) or id, name = occ.n }
    end
    res.made = A.ExerciseFill(st, officers, registry, day, only)
    st.log = st.log or {}
    table.insert(st.log, 1, { d = day, what = "Exercise: " .. #ids .. ((#ids == 1) and " post" or " posts")
        .. " held by pilots of the non-commissioned ranks " .. ((#res.made == #ids) and "passed to officers."
            or ("vacated; " .. #res.made .. " passed to officers.")) })
    while #st.log > 40 do table.remove(st.log) end
    return res
end

-- pure: the check - every authorised billet: { scope, title, who, state, reports to } by the corps' own resolver
function A.ExerciseRows(st)
    local rows = {}
    if type(st) ~= "table" then return rows end
    for _, b in ipairs(A.ExerciseOrder()) do
        if A.CorpsAuthorised(b.id, st.tier) then
            local occ = st.seat[b.id]
            local sup = A.CorpsSuperiorOf(st, b.id)
            rows[#rows + 1] = { scope = b.scope, title = A.CorpsTitle(b.rank), who = occ and occ.n or "VACANT",
                                state = occ and ((occ.x == "exercise") and "exercise" or (occ.a and "acting" or "filled")) or "vacant",
                                up = sup and sup.n or "you" }
        end
    end
    return rows
end

-- live: the corps as the board holds it
function A.ExerciseFillLive()
    local day = (A.GameDay and A.GameDay()) or 0
    local made, why = A.ExerciseFill(A._corps, A._corpsOfficers, A._rankRegistry, day)
    if why then log("EXERCISE not started: " .. why) return made, why end
    if #made > 0 and A.CorpsSave then A.CorpsSave() end
    for _, m in ipairs(made) do
        log("EXERCISE " .. tostring(m.name) .. " (" .. tostring(m.rank) .. ") -> ACTING " .. tostring(m.need) .. ", " .. tostring(m.scope))
    end
    log("EXERCISE filled " .. #made .. " seat(s)")
    return made
end
function A.ExerciseVacateLive()
    local n = A.ExerciseVacate(A._corps, (A.GameDay and A.GameDay()) or 0)
    if n > 0 and A.CorpsSave then A.CorpsSave() end
    log("EXERCISE ended: " .. n .. " seat(s) vacated")
    return n
end

-- live (620): run when the pilot census arrives. Nothing while Fleet Personnel is mid-change (the corps table is its to write),
-- before the roster is to hand, or with the non-commissioned ranks switched off (PERSONNEL OFF: every pilot is an officer).
function A.ExerciseNcmSweepLive()
    local st = A._corps
    if type(st) ~= "table" or st.ncmMode ~= true or type(A._corpsOfficers) ~= "table" then return nil end
    if A.CorpsNcmModeStatus then
        local _, pending = A.CorpsNcmModeStatus()
        if pending then return nil end
    end
    local res = A.ExerciseNcmSweep(st, A._corpsOfficers, A._rankRegistry, (A.GameDay and A.GameDay()) or 0)
    if #res.out == 0 then return res end
    if A.CorpsSave then A.CorpsSave() end
    for _, r in ipairs(res.out) do log("EXERCISE NCM " .. tostring(r.name) .. " leaves " .. tostring(r.scope) .. " (the non-commissioned ranks hold no officer's seat)") end
    for _, m in ipairs(res.made) do
        log("EXERCISE " .. tostring(m.name) .. " (" .. tostring(m.rank) .. ") -> ACTING " .. tostring(m.need) .. ", " .. tostring(m.scope))
    end
    log("EXERCISE NCM sweep: " .. #res.out .. " seat(s) vacated, " .. #res.made .. " passed to officers")
    return res
end
-- (called by the corps' own census handler, aic_corps.lua ncmReceive: one handler per event, in a fixed order)

log("aic_exercise.lua loaded")
