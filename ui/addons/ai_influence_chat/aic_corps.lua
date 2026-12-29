-- aic_corps.lua - #673 THE OFFICER CORPS: the canonical permanent chain of command (GH #43, Notion research gate
-- "Officer establishment - faction-size rank caps and interactive chain-of-command org chart" + its amendment; Ken
-- 2026-10-23: "that would be the single source of truth for ... what dictates the chain of command").
--
-- Four things, kept apart (spec): RANK (what an officer may do - aic_rank.lua RANKS, untouched here), BILLET (the job
-- he holds), ESTABLISHMENT (how many billets the faction is authorised) and COMMAND SCOPE (the real force and territory
-- that authorise them). Faction size unlocks JOBS, never ranks: nobody is promoted by this file.
--
-- The billet layout is the largest establishment (E6) built once with stable ids; the current tier only decides which
-- billets are AUTHORISED. So a squadron keeps its id through growth, shrink, death and succession. Shrink never demotes:
-- an occupied billet that is no longer authorised is OVER ESTABLISHMENT (kept, blocks new appointments to it).
--
-- Only occupancy persists (card "aic_corps", saved through MD like every card); the layout is regenerated. Officers
-- with a rank but no billet are the Unassigned / Supernumerary pool - never given an invented reporting line.
-- Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}

local function log(m) if DebugError then DebugError("[AICHAT][CORPS] " .. tostring(m)) end end

-- ---------------------------------------------------------------- the establishment (provisional - spec: telemetry first)
local ORDER = { "lieutenant", "lieutenant_commander", "commander", "captain", "commodore", "rear_admiral", "admiral" }
local RN = {}
for i, k in ipairs(ORDER) do RN[k] = i end
AI_Influence.CORPS_RANKS = ORDER
-- User-directed testbed: waive establishment/explicit promotion qualifications, never invent force or appointments.
if AI_Influence.DEBUG_FULL_CHAIN == nil then AI_Influence.DEBUG_FULL_CHAIN = false end
local TITLE = { lieutenant = "Lieutenant", lieutenant_commander = "Lieutenant Commander", commander = "Commander",
                captain = "Captain", commodore = "Commodore", rear_admiral = "Rear Admiral", admiral = "Admiral" }
-- billets of each rank authorised at each tier (the spec's provisional pyramid)
local TIERS = {
    [0] = {},
    [1] = { lieutenant_commander = 1, lieutenant = 2 },
    [2] = { commander = 1, lieutenant_commander = 2, lieutenant = 4 },
    [3] = { captain = 1, commander = 2, lieutenant_commander = 4, lieutenant = 8 },
    [4] = { commodore = 1, captain = 2, commander = 4, lieutenant_commander = 8, lieutenant = 16 },
    [5] = { rear_admiral = 1, commodore = 2, captain = 4, commander = 8, lieutenant_commander = 16, lieutenant = 32 },
    [6] = { admiral = 1, rear_admiral = 2, commodore = 4, captain = 8, commander = 12, lieutenant_commander = 24, lieutenant = 48 },
}
local TIER_NAME = { [0] = "E0 Ship Command", "E1 Element", "E2 Task Group", "E3 Squadron", "E4 Flotilla", "E5 Battle Group", "E6 Fleet" }
AI_Influence.CORPS_TIERS, AI_Influence.CORPS_TIER_NAME = TIERS, TIER_NAME

-- COMMAND SCOPE -> tier. Weighted force responsibility (bigger hulls count more) + bounded strategic scope; credits never.
-- Anti-gaming: the senior tiers also need capital ships and territory, so fighter or station spam alone cannot buy an
-- Admiral. All numbers are provisional and live in this table (spec: do not freeze before real-save telemetry).
AI_Influence.CORPS_SCOPE = {
    w = { s = 1, m = 3, l = 10, xl = 25, sector = 8, yard = 15 },
    sectorCap = 10, yardCap = 4,                                    -- strategic scope is bounded
    need = { [1] = 6, [2] = 20, [3] = 60, [4] = 150, [5] = 350, [6] = 700 },
    req = { [4] = { lxl = 1 }, [5] = { lxl = 3, sector = 1 }, [6] = { xl = 2, sector = 2 } },
    down = 0.75,                                                    -- hysteresis: drop a tier only below 75% of its need
}
-- pure: the force/territory score of a scope { s, m, l, xl, sector, yard }
function AI_Influence.CorpsScore(sc)
    local C, n = AI_Influence.CORPS_SCOPE, function(v) return tonumber(v) or 0 end
    sc = sc or {}
    return n(sc.s) * C.w.s + n(sc.m) * C.w.m + n(sc.l) * C.w.l + n(sc.xl) * C.w.xl
        + math.min(n(sc.sector), C.sectorCap) * C.w.sector + math.min(n(sc.yard), C.yardCap) * C.w.yard
end
local function meetsReq(sc, t)
    local r = AI_Influence.CORPS_SCOPE.req[t]
    if not r then return true end
    local n = function(v) return tonumber(v) or 0 end
    if r.lxl and n(sc.l) + n(sc.xl) < r.lxl then return false end
    if r.xl and n(sc.xl) < r.xl then return false end
    if r.sector and n(sc.sector) < r.sector then return false end
    return true
end
-- pure: the tier this scope authorises, given the current one (up at once; down only past the hysteresis line)
function AI_Influence.CorpsTierFor(sc, cur)
    local C = AI_Influence.CORPS_SCOPE
    local score = AI_Influence.CorpsScore(sc)
    if AI_Influence.DEBUG_FULL_CHAIN == true then return 6, score end
    local up = 0
    for t = 1, 6 do
        if score >= C.need[t] and meetsReq(sc, t) then up = t end
    end
    cur = tonumber(cur) or 0
    if up >= cur then return up, score end
    -- falling: hold the current tier unless clearly below it (no flapping on one lost destroyer)
    local t = cur
    while t > up and (score < C.need[t] * C.down or not meetsReq(sc, t)) do t = t - 1 end
    return t, score
end

-- ---------------------------------------------------------------- the billet layout (E6, stable ids)
-- fan-out from the pyramid: 1 ADM > 2 RADM > 2 CDRE each > 2 CAPT each > CDR (2 for the first four squadrons, 1 for the
-- rest = 12) > 2 LCDR each > 2 LT each. Listing each rank's billets in breadth-first order makes "the first k" of a rank
-- always the children of the first authorised parents, so every tier is a connected tree.
local LAYOUT
function AI_Influence.CorpsLayout()
    if LAYOUT then return LAYOUT end
    local L = { byId = {}, byRank = {} }
    for _, k in ipairs(ORDER) do L.byRank[k] = {} end
    local cnt = { sq = 0, tg = 0, el = 0, lt = 0 }
    local function add(id, parent, rank, role, scope)
        local b = { id = id, parent = parent, rank = rank, role = role, scope = scope, children = {} }
        L.byId[id] = b
        if parent then table.insert(L.byId[parent].children, id) end
        b.idx = #L.byRank[rank] + 1
        L.byRank[rank][b.idx] = b
        return b
    end
    add("adm", nil, "admiral", "Fleet Command", "the Fleet")
    -- build level by level in breadth-first order
    local fl, sqn = 0, 0
    local cur = {}
    for i = 1, 2 do cur[#cur + 1] = add("bg" .. i, "adm", "rear_admiral", "Battle Group Command", "Battle Group " .. i).id end
    local nxt = {}
    for _, p in ipairs(cur) do for i = 1, 2 do fl = fl + 1; nxt[#nxt + 1] = add(p .. ".fl" .. i, p, "commodore", "Flotilla Command", "Flotilla " .. fl).id end end
    cur, nxt = nxt, {}
    for _, p in ipairs(cur) do for i = 1, 2 do sqn = sqn + 1; nxt[#nxt + 1] = add(p .. ".sq" .. i, p, "captain", "Squadron Command", "Squadron " .. sqn).id end end
    cur, nxt = nxt, {}
    for k, p in ipairs(cur) do
        local sqno = L.byId[p].scope:match("%d+")
        for i = 1, ((k <= 4) and 2 or 1) do nxt[#nxt + 1] = add(p .. ".tg" .. i, p, "commander", "Task Group Command", "Task Group " .. sqno .. string.char(64 + i)).id end
    end
    cur, nxt = nxt, {}
    for _, p in ipairs(cur) do
        for i = 1, 2 do nxt[#nxt + 1] = add(p .. ".el" .. i, p, "lieutenant_commander", "Element Lead", L.byId[p].scope .. " Element " .. i).id end
    end
    cur, nxt = nxt, {}
    for _, p in ipairs(cur) do
        for i = 1, 2 do nxt[#nxt + 1] = add(p .. ".lt" .. i, p, "lieutenant", "Ship Command", L.byId[p].scope .. " Ship " .. i).id end
    end
    LAYOUT = L
    return L
end
-- The existing native settings snapshot owns this policy for Lua and MD.
function AI_Influence.CareerGatesOn()
    local values = AI_Influence.MD_TUNE
    return not AI_Influence._tuneMdSeen or not values or values.careergates ~= 0
end

local function tierAuthorises(b, tier)
    local n = (TIERS[tonumber(tier) or 0] or {})[b.rank] or 0
    return b.idx <= n
end

-- pure: can this actual billet be used under the current Fleet policy?
function AI_Influence.CorpsAuthorised(id, tier)
    local b = AI_Influence.CorpsLayout().byId[id]
    return b ~= nil and tierAuthorises(b, tier)
end

-- ---------------------------------------------------------------- the store (occupancy only)
-- st = { v = 1, tier, score, seat = { [billetId] = { t = token, a = acting(bool), n = name, s = ship } }, by = { [token] = billetId }, log = {} }
function AI_Influence.CorpsNew() return { v = 1, tier = 0, score = 0, seat = {}, by = {}, log = {} } end

local ncmCensus, ncmPending
AI_Influence.CORPS_CIV = AI_Influence.CORPS_CIV or {}
if AI_Influence.CORPS_CIV.serve == nil then AI_Influence.CORPS_CIV.serve = 3 end   -- CLAUDE (Gemini offline) CIVIL-CREW-2 (Ken 2026-11-26): civilian crew by default
if AI_Influence.CORPS_CIV.hide == nil then AI_Influence.CORPS_CIV.hide = 1 end
function AI_Influence.CorpsCivServeMode()
    local A = AI_Influence
    local m = tonumber(A.CORPS_CIV and A.CORPS_CIV.serve)
    return (m == 2 or m == 3) and m or 1
end
local function corpsRowByToken(tok)
    if type(tok) ~= "string" or tok == "" then return nil end
    local idx = AI_Influence._corpsByToken
    if type(idx) == "table" and idx[tok] then return idx[tok] end
    for _, r in ipairs(AI_Influence._corpsOfficersAll or AI_Influence._corpsOfficers or {}) do
        if type(r) == "table" and r.token == tok then return r end
    end
    return nil
end
AI_Influence.CorpsRowByToken = corpsRowByToken
-- CIVIL-CREW-2: a commission recorded in the corps itself (never inferred from a rank) -> true
function AI_Influence.CorpsChoseCommission(tok, st)
    st = st or AI_Influence._corps
    if type(tok) ~= "string" or tok == "" or tok == "nil" or type(st) ~= "table" then return false end
    if type(st.commissioned) == "table" and st.commissioned[tok] == true then return true end
    if type(st.ncm) == "table" and type(st.ncm[tok]) == "table" and st.ncm[tok].commissioned == true then return true end
    if type(st.civNcm) == "table" and type(st.civNcm[tok]) == "table" and st.civNcm[tok].commissioned == true then return true end
    return false
end
-- CIVIL-CREW-2 (Ken 2026-11-26): ONE test every military system asks - civilian crew are outside the navy (no medals, school,
-- memorial or navy career). tokOrRow = a corps row or a token.
function AI_Influence.CorpsOutsideNavy(tokOrRow)
    return AI_Influence.CorpsServeAs ~= nil and AI_Influence.CorpsServeAs(tokOrRow) == "civilian"
end
function AI_Influence.CorpsNavyOnly(list)
    local out = {}
    for _, o in ipairs(list or {}) do if not AI_Influence.CorpsOutsideNavy(o) then out[#out + 1] = o end end
    return out
end
function AI_Influence.CorpsHasCommission(o, st, ranks)
    st = st or AI_Influence._corps
    ranks = ranks or AI_Influence._rankRegistry
    local tok = type(o) == "table" and o.token or o
    if type(tok) ~= "string" or tok == "" or tok == "nil" then return false end
    if type(st) == "table" and type(st.commissioned) == "table" and st.commissioned[tok] == true then return true end
    if type(st) == "table" and type(st.ncm) == "table" and type(st.ncm[tok]) == "table" and st.ncm[tok].commissioned == true then return true end
    if type(st) == "table" and type(st.civNcm) == "table" and type(st.civNcm[tok]) == "table" and st.civNcm[tok].commissioned == true then return true end
    local e = type(ranks) == "table" and ranks[tok] or nil
    if type(e) == "table" and RN[tostring(e.r)] ~= nil and e.e ~= "entry" and e.commission == nil then return true end
    return false
end
function AI_Influence.CorpsServeAs(row, st, ranks)
    st = st or AI_Influence._corps
    ranks = ranks or AI_Influence._rankRegistry
    local r = type(row) == "table" and row or corpsRowByToken(row)
    local tok = (type(r) == "table" and r.token) or (type(row) == "string" and row) or nil
    local known = (type(row) == "table" and tok ~= nil) and corpsRowByToken(tok) or nil
    local nativeCls = (type(r) == "table" and r.nativeClass) or (type(known) == "table" and known.nativeClass) or nil
    local isCiv = (type(r) == "table" and AI_Influence.CorpsIsCivilian and AI_Influence.CorpsIsCivilian(r))
        or (r == nil and tok ~= nil and type(st) == "table" and type(st.civKnown) == "table" and st.civKnown[tok] == true)
    if isCiv then
        -- 897 CIVIL-SEAT-1 (Ken 2026-11-27, live: Admiral Jackson's flagship reads as a trade hull, so the Admiral was civilian crew
        -- and could not delegate to his fleet): a confirmed COMMAND seat in the chain - a billet above Lieutenant (it commands others),
        -- over establishment or not - is service by itself. A Lieutenant's seat from the old OFFICERS default is not
        -- (careergate: a miner left in an element billet stays civilian crew); plain miners and traders stay civilian.
        local seatBid = (tok ~= nil and type(st) == "table" and type(st.by) == "table") and st.by[tostring(tok)] or nil
        local seatOcc = (seatBid ~= nil and type(st.seat) == "table") and st.seat[seatBid] or nil
        -- confirmed seats only: an ACTING or an EXERCISE seat is the system's stand-in (civnavygate: an acting civilian in an element
        -- billet, a civilian's exercise seat vacated to an officer), not a post the player gave
        if type(seatOcc) == "table" and tostring(seatOcc.t or "") == tostring(tok) and not seatOcc.a and not seatOcc.x then
            local okL, L = pcall(function() return AI_Influence.CorpsLayout and AI_Influence.CorpsLayout() end)
            local seatB = okL and type(L) == "table" and type(L.byId) == "table" and L.byId[seatBid] or nil
            local seatRank = tostring((type(seatB) == "table" and seatB.rank) or seatOcc.r or "")
            if seatRank ~= "" and seatRank ~= "lieutenant" then return "officer" end
        end
        -- CLAUDE (Gemini offline) CIVIL-CREW-2 (Ken 2026-11-26: 'their entire lives excluded from the military stuff unless they want to be
        -- commissioned'): as civilian crew only a commission the pilot CHOSE makes an officer - one recorded in the corps (the commission
        -- school, a granted commission). A rank handed out by the old OFFICERS default is kept on file but is no commission.
        local serve0 = AI_Influence.CorpsCivServeMode()
        if serve0 == 3 then
            if AI_Influence.CorpsChoseCommission(tok, st) then return "officer" end
            return "civilian"
        end
        if AI_Influence.CorpsHasCommission(tok or r, st, ranks) then return "officer" end
        local serve = AI_Influence.CorpsCivServeMode()
        if serve == 2 then return "ncm" end
        if serve == 3 then return "civilian" end
        return "officer"
    end
    if st and st.ncmMode == true and tok ~= nil then
        local ncmEntry = type(st.ncm) == "table" and st.ncm[tok] or nil
        if type(ncmEntry) == "table" and ncmEntry.commissioned == true then return "officer" end
        if type(st.commissioned) == "table" and st.commissioned[tok] == true then return "officer" end
        if ncmEntry ~= nil or (ncmCensus and ncmCensus.tokens[tok] ~= nil) or nativeCls == "S" then
            return "ncm"
        end
    end
    return "officer"
end
function AI_Influence.CorpsServiceClass(st, o)
    return AI_Influence.CorpsServeAs(o, st, AI_Influence._rankRegistry)
end
function AI_Influence.CorpsNcmMember(st, o)
    return AI_Influence.CorpsServeAs(o, st, AI_Influence._rankRegistry) == "ncm"
end

-- pure: the billet's state for display/gates: filled | acting | vacant | locked | over
function AI_Influence.CorpsState(st, id)
    local occ = st and st.seat and st.seat[id]
    local auth = AI_Influence.CorpsAuthorised(id, st and st.tier)
    if occ and not auth then return "over" end
    if occ then return occ.a and "acting" or "filled" end
    return auth and "vacant" or "locked"
end

-- pure: may this officer (rank key) take this billet? -> ok, reason, acting
function AI_Influence.CorpsEligible(st, id, rank, wantActing)
    local b = AI_Influence.CorpsLayout().byId[id]
    if not b then return false, "no such billet" end
    local need, have = RN[b.rank], RN[tostring(rank or "")]
    if not have then return false, "holds no commissioned rank" end
    if not tierAuthorises(b, st and st.tier) then
        return false, "the " .. TITLE[b.rank] .. " billet " .. b.scope .. " is not authorised by the current establishment"
    end
    if st and st.seat and st.seat[id] then return false, b.scope .. " is already filled" end
    if have > need then return false, "rank exceeds this " .. TITLE[b.rank] .. " billet" end
    if have == need then return true, "eligible", false end
    if have == need - 1 then
        if wantActing then return true, "acting appointment - one grade below", true end
        return false, "one rank below - acting appointment only"
    end
    return false, "rank too low for a " .. TITLE[b.rank] .. " billet"
end
-- #886/#887 S1 (Personnel Core v2 4.8): THE POSTING BAR'S CHOKE POINT - the same rule with the officer in it. A bar the Admiral
-- set (aic_personnel.lua) keeps him out of every seat until it runs out. o = roster row or token; opts.read = a display or a
-- succession caller (records not read yet = not barred, logged); a write caller (a posting) fails closed until they are read.
function AI_Influence.CorpsEligibleO(st, id, o, rank, wantActing, opts)
    local serve = AI_Influence.CorpsServeAs(o, st, AI_Influence._rankRegistry)
    if serve == "civilian" then return false, "serves as civilian crew" end
    if serve == "ncm" then return false, "serves in the non-commissioned ranks" end
    local tok = (type(o) == "table") and o.token or o
    if tok and AI_Influence.PersonnelBarred then
        local barred, untilDay, why = AI_Influence.PersonnelBarred(tostring(tok), "post", opts)
        if barred then
            if untilDay then return false, "barred from posting until service day " .. tostring(untilDay) .. ((why and why ~= "") and (" - " .. tostring(why)) or "") end
            return false, "the Fleet's records are not read yet"
        end
    end
    return AI_Influence.CorpsEligible(st, id, rank, wantActing)
end

-- THE POSTING TRANSACTION (spec): revalidate, close his previous billet, seat him, index, one career event.
-- o = { token, rank, name, ship }. Returns ok, reason. Pure on the store.
function AI_Influence.CorpsAssign(st, id, o, acting, day)
    if type(st) ~= "table" or type(o) ~= "table" or tostring(o.token or "") == "" then return false, "no officer" end
    local prev = st.by[o.token]
    -- the billet he already holds is not "filled" against himself
    if prev == id then return false, "already holds this billet" end
    local ok, why, isActing = AI_Influence.CorpsEligibleO(st, id, o, o.rank, acting)   -- #886/#887 S1 a posting bar refuses here
    if not ok then return false, why end
    if prev then st.seat[prev] = nil end
    st.seat[id] = { t = o.token, a = isActing or nil, n = o.name, s = o.ship, sid = o.id, r = o.rank, d = day,   -- d: #675 tour day; sid/r: #676
                    ts = AI_Influence.GameSeconds and AI_Influence.GameSeconds() or nil }   -- #759 the exact start of the tour
    st.by[o.token] = id
    local b = AI_Influence.CorpsLayout().byId[id]
    table.insert(st.log, 1, { d = day, what = (isActing and "ACTING " or "") .. TITLE[b.rank] .. " - " .. b.scope, who = o.name, from = prev })
    while #st.log > 40 do table.remove(st.log) end
    return true, isActing and "acting" or "posted"
end
function AI_Influence.CorpsRelieve(st, id, why, day)
    local occ = st and st.seat and st.seat[id]
    if not occ then return false, "billet is vacant" end
    st.seat[id], st.by[occ.t] = nil, nil
    local b = AI_Influence.CorpsLayout().byId[id]
    table.insert(st.log, 1, { d = day, what = "relieved - " .. b.scope .. (why and (" (" .. why .. ")") or ""), who = occ.n })
    while #st.log > 40 do table.remove(st.log) end
    return true
end

-- ---------------------------------------------------------------- the resolver (source-of-truth priority 1-2)
-- #133 (Ken 2026-10-29: "Commodore Jackson is missing from my game save and cannot make any action anyway") A MISSING OFFICER
-- DOES NOT COMMAND. Live: Xiaowen Jackson, missing since day 45 (aic_whereabouts.lua: at no post, aboard no ship or station of
-- yours), still topped the chain - the governor's request climbed to him and a model decided for him. His seat is held, but the
-- nearest PRESENT officer above supervises his branch, as if it were vacant. Only "missing": an officer found aboard a ship or a
-- station of yours (a shore post) still commands. SETTING MILITARY > OFFICERS "A missing officer's command passes up" (ON).
AI_Influence.CORPS_ABSENT_PASS = (AI_Influence.CORPS_ABSENT_PASS ~= false)
-- pure: is this occupant missing (his command passes up)?
function AI_Influence.CorpsAbsent(occ)
    return AI_Influence.CORPS_ABSENT_PASS ~= false and type(occ) == "table" and type(occ.wb) == "table" and occ.wb.st == "missing"
end
-- pure: the officer this billet answers to - the nearest OCCUPIED ancestor (a vacant billet's branch is supervised by its
-- parent's occupant; #133 a missing occupant's too). nil = the player.
function AI_Influence.CorpsSuperiorOf(st, id, outgoing)
    local L = AI_Influence.CorpsLayout()
    local b = L.byId[id]
    local p = b and b.parent
    while p do
        local occ = st.seat[p]
        if occ and (p == outgoing or AI_Influence.CorpsServeAs(occ.t, st, AI_Influence._rankRegistry) == "officer")
            and not (AI_Influence.CorpsAbsent and AI_Influence.CorpsAbsent(occ)) then return occ, p end
        p = L.byId[p].parent
    end
    return nil
end
-- pure: officer token -> { billet, superior occupant (or nil = the player), chain of occupants up to the top }
function AI_Influence.CorpsChainOf(st, token)
    local id = st and st.by and st.by[tostring(token or "")]
    if not id or AI_Influence.CorpsServeAs(tostring(token or ""), st, AI_Influence._rankRegistry) ~= "officer" then return nil end
    local chain, cur = {}, id
    while true do
        local occ, at = AI_Influence.CorpsSuperiorOf(st, cur)
        if not occ then break end
        chain[#chain + 1] = { occ = occ, billet = at }
        cur = at
        if #chain > 10 then break end
    end
    return { billet = id, superior = chain[1] and chain[1].occ or nil, superiorBillet = chain[1] and chain[1].billet or nil, chain = chain }
end
-- pure: the occupants who report to this billet (nearest-occupied-ancestor rule)
function AI_Influence.CorpsReportsTo(st, id, outgoing)
    local out = {}
    for bid, occ in pairs(st.seat or {}) do
        if bid ~= id and AI_Influence.CorpsServeAs(occ.t, st, AI_Influence._rankRegistry) == "officer" then
            local _, at = AI_Influence.CorpsSuperiorOf(st, bid, outgoing)
            if at == id then out[#out + 1] = { billet = bid, occ = occ } end
        end
    end
    table.sort(out, function(a, b) return a.billet < b.billet end)
    return out
end
-- pure: the top of an officer's permanent chain (himself if nobody above) -> occupant, billet
function AI_Influence.CorpsTopOf(st, token)
    local c = AI_Influence.CorpsChainOf(st, token)
    if not c then return nil end
    if #c.chain == 0 then return st.seat[c.billet], c.billet end
    local top = c.chain[#c.chain]
    return top.occ, top.billet
end
-- #767 GH #43 PHASE 4 - THE ESTABLISHMENT GATES PROMOTION (spec acceptance: "Promotion into a rank with no authorized vacancy
-- is refused with a human-readable reason"). Faction size unlocks JOBS: a rank is granted only into an OPEN billet of that
-- rank - authorised by the current tier and not held permanently (vacant, or held ACTING, which a permanent appointment
-- replaces). The player's field promotion ("promote him anyway") still works: he is ACTING, lacking that billet, and the
-- honours sweep confirms him only once a billet opens. Never demotes anyone; an establishment not yet read never blocks.
-- pure: -> open, authorised, filled (permanently) billets of this rank at the store's tier
function AI_Influence.CorpsOpenBillets(st, rank)
    local L = AI_Influence.CorpsLayout()
    local open, auth, filled = 0, 0, 0
    for id, b in pairs(L.byId) do
        if b.rank == rank and AI_Influence.CorpsAuthorised(id, st and st.tier) then
            auth = auth + 1
            local occ = st and st.seat and st.seat[id]
            if occ and not occ.a then filled = filled + 1 else open = open + 1 end
        end
    end
    return open, auth, filled
end
-- pure: may a rank be granted now? -> ok, why (in-world; nil when ok)
function AI_Influence.CorpsPromoVacancy(st, rank, token, officers, registry, required)
    if not AI_Influence.CareerGatesOn() then return true end
    if required and (type(st) ~= "table" or st.scope == nil or type(officers) ~= "table" or type(registry) ~= "table") then
        return false, "the Fleet's establishment and rank records are still being read"
    end
    if type(st) ~= "table" or st.scope == nil or (st.estabGate == false and not required) then return true end
    rank = tostring(rank or "")
    if not RN[rank] or rank == "lieutenant" then return true end
    local open, auth = AI_Influence.CorpsOpenBillets(st, rank)
    if open > 0 then
        -- CAREERS-1: a rank grant uses a place even before its holder has a permanent posting.
        -- A confirmation keeps its own existing place. Count a permanent billet and its holder once.
        if type(registry) ~= "table" then return true end
        local byId, counted, reserved = AI_Influence.CorpsLayout().byId, {}, 0
        for _, officer in ipairs(officers or {}) do
            local tok = officer.token
            local entry = tok and registry[tok]
            if type(entry) == "table" and entry.r == rank and tok ~= token and not counted[tok]
                and not (AI_Influence.CorpsOutsideNavy and AI_Influence.CorpsOutsideNavy(officer))
                and (not AI_Influence.RankEntryUsable or AI_Influence.RankEntryUsable(entry)) then
                counted[tok] = true
                local bid = st.by and st.by[tok]
                local billet, occ = bid and byId[bid], bid and st.seat and st.seat[bid]
                if not (billet and billet.rank == rank and occ and occ.t == tok and not occ.a
                        and AI_Influence.CorpsAuthorised(bid, st.tier)) then
                    reserved = reserved + 1
                    if reserved >= open then
                        return false, "a place in the Fleet's " .. TITLE[rank] .. " grade - all " .. auth .. " authorised places are accounted for"
                    end
                end
            end
        end
        return true
    end
    local tn = TIER_NAME[tonumber(st.tier) or 0] or TIER_NAME[0]
    if auth == 0 then
        return false, "an open " .. TITLE[rank] .. " billet - the Fleet's establishment (" .. tn .. ") has none; it grows with the fleet"
    end
    return false, "an open " .. TITLE[rank] .. " billet - the Fleet's establishment (" .. tn .. ") has " .. auth
        .. ((auth == 1) and ", and it is filled" or ", and all are filled")
end
-- #886 pure-ish: does this officer already hold a billet of that rank, permanently? (confirming him in rank takes no new billet;
-- without this an acting Captain seated in the only Captain billet blocked his own confirmation)
function AI_Influence.CorpsHoldsBillet(token, rank)
    local st = AI_Influence._corps
    local bid = type(st) == "table" and type(st.by) == "table" and st.by[tostring(token or "")] or nil
    local b = bid and AI_Influence.CorpsLayout().byId[bid] or nil
    local occ = bid and type(st.seat) == "table" and st.seat[bid] or nil
    return (b ~= nil and b.rank == tostring(rank or "") and occ ~= nil and not occ.a) and true or false
end
function AI_Influence.CorpsVacancyGate(rank, token)
    return AI_Influence.CorpsPromoVacancy(AI_Influence._corps, rank, token,
        AI_Influence._corpsOfficersAll or AI_Influence._corpsOfficers, AI_Influence._rankRegistry)
end
function AI_Influence.CorpsSetEstabGate(on)
    AI_Influence.CorpsEnsure(function(st)
        if on == false then
            st.estabGate = false
        else
            st.estabGate = nil   -- ON is the existing default for saved cards.
        end
        log("promotions need an open billet: " .. ((st.estabGate == false) and "OFF" or "ON"))
        AI_Influence.CorpsSave()
    end)
end
-- pure: the counts the establishment panel shows
function AI_Influence.CorpsCounts(st)
    local L = AI_Influence.CorpsLayout()
    local auth, occ, vac, over = 0, 0, 0, 0
    for id in pairs(L.byId) do
        local s = AI_Influence.CorpsState(st, id)
        if s == "filled" or s == "acting" then auth, occ = auth + 1, occ + 1
        elseif s == "vacant" then auth, vac = auth + 1, vac + 1
        elseif s == "over" then occ, over = occ + 1, over + 1 end
    end
    return { authorised = auth, occupied = occ, vacant = vac, over = over }
end

-- ---------------------------------------------------------------- persistence + live hooks
local TOKEN = "aic_corps"
local ncmModeChange
function AI_Influence.CorpsEnsure(cb)
    if type(AI_Influence._corps) == "table" then if cb then cb(AI_Influence._corps) end return end
    if not AI_Influence.LoadCard then return end
    AI_Influence._corpsWait = AI_Influence._corpsWait or {}
    if cb then table.insert(AI_Influence._corpsWait, cb) end
    if AI_Influence._corpsLoading then return end
    AI_Influence._corpsLoading = true
    AI_Influence.LoadCard(TOKEN, function(card)
        local st = (type(card) == "table" and type(card.corps) == "table") and card.corps or AI_Influence.CorpsNew()
        st.seat, st.by, st.log = st.seat or {}, st.by or {}, st.log or {}
        AI_Influence._corps, AI_Influence._corpsLoading = st, nil
        if tonumber(st.ncmTx) then AI_Influence._corpsNcmSavedRev = tonumber(st.ncmTx) end
        -- #762b tours stamped while the clock was dead start counting now
        local _now, _mig = AI_Influence.GameSeconds and AI_Influence.GameSeconds() or 0, 0
        for _, s in pairs(st.seat) do if AI_Influence.ClockMigrate and AI_Influence.ClockMigrate(s, _now) then _mig = _mig + 1 end end
        if _mig > 0 and AI_Influence.CorpsSave then pcall(AI_Influence.CorpsSave); log("corps: " .. _mig .. " tour(s) stamped by the stopped clock now start counting") end
        local n = 0
        for _ in pairs(st.seat) do n = n + 1 end
        log("corps hydrated: tier E" .. tostring(st.tier) .. ", " .. n .. " billet(s) filled")
        local w = AI_Influence._corpsWait or {}
        AI_Influence._corpsWait = nil
        for _, f in ipairs(w) do pcall(f, st) end
    end)
end
function AI_Influence.CorpsSave()
    if type(AI_Influence._corps) ~= "table" or not (AI_Influence.StoreCard and AI_Influence.NewCard) then return end
    if ncmModeChange then
        ncmModeChange.dirty, ncmModeChange.queued = true, true
        return
    end
    local c = AI_Influence.NewCard()
    c.corps = AI_Influence._corps
    AI_Influence.StoreCard(TOKEN, c)
end


-- DEC-141: one pending native Personnel read or commit, separate from the
-- ordinary card callbacks. A lost reply may repeat exactly the same request.
local ncmRequest
local ncmRequestId = 0
local function ncmNow()
    return GetCurRealTime and GetCurRealTime() or 0
end
local function ncmFinish(ok, value)
    local request = ncmRequest
    ncmRequest = nil
    if request and request.done then request.done(ok, value, request.confirmed) end
end
local function ncmSend(request)
    request.sent = ncmNow()
    request.attempt = (request.attempt or 0) + 1
    request.reading = false
    local ok
    if request.tx then
        local packet = request.payload
        ok = AI_Influence.SendCardParts(request.confirmed.raw, packet.req, function(frame)
            if frame.part == frame.count then
                for key, value in pairs(packet) do frame[key] = value end
            end
            AddUITriggeredEvent("ai_influence", request.control, frame)
        end)
    else
        ok = pcall(AddUITriggeredEvent, "ai_influence", request.control, request.payload)
    end
    if not ok and ncmRequest == request then ncmFinish(false, request.tx and "unknown" or "unavailable") end
    return ok
end
local function ncmStart(control, payload, done, confirmed)
    ncmRequestId = ncmRequestId + 1
    payload.req = string.format("%d-%d", math.floor(ncmNow() * 1000), ncmRequestId)
    ncmRequest = { control = control, payload = payload, done = done, tx = payload.tx, confirmed = confirmed }
    ncmSend(ncmRequest)
    return true
end
local function ncmCanStart()
    if ncmRequest then return false, "pending" end
    if not AddUITriggeredEvent then return false, "unavailable" end
    if AI_Influence.CardRoute and AI_Influence.CardRoute(TOKEN) ~= TOKEN then return false, "locked" end
    return true
end

function AI_Influence.CorpsNcmRead(done)
    local ok, why = ncmCanStart()
    if not ok then return false, why end
    if not AI_Influence.LoadCard then return false, "unavailable" end
    return ncmStart("corps_ncm_read", {}, done)
end

function AI_Influence.CorpsNcmCommit(saved, state, done)
    local ok, why = ncmCanStart()
    if not ok then return false, why end
    if not AI_Influence.SendCardParts then return false, "unavailable" end
    if type(saved) ~= "table" or type(saved.raw) ~= "string" or type(saved.req) ~= "string" or type(saved.tx) ~= "number"
        or saved.tx < 0 or saved.tx % 1 ~= 0 or type(state) ~= "table" or type(state.ncmMode) ~= "boolean"
        or type(state.ncm) ~= "table" or not (AI_Influence.NewCard and AI_Influence.EncodeCard) then return false, "invalid" end
    -- This packet belongs to the Personnel commit event, separate from order steps.
    local packet = { tx = saved.tx + 1, enabled = state.ncmMode and 1 or 0, prior = saved.req, n = 0 }
    local seeds = {}
    local seenSeeds = {}
    local commissions = {}
    for token, entry in pairs(state.ncm) do
        local seed = tostring(token):match("^npc(m?%d+)$")
        if not seed or #seed > 20 then return false, "invalid pilot" end
        seed = seed:gsub("^m", "-")
        seeds[#seeds + 1] = seed
        seenSeeds[seed] = true
        if (type(entry) == "table" and entry.commissioned == true)
            or (type(state.commissioned) == "table" and state.commissioned[token] == true) then
            commissions[seed] = true
        end
    end
    if type(state.civNcm) == "table" then
        for token, entry in pairs(state.civNcm) do
            if (type(entry) == "table" and entry.commissioned == true)
                or (type(state.commissioned) == "table" and state.commissioned[token] == true) then
                local seed = tostring(token):match("^npc(m?%d+)$")
                if not seed or #seed > 20 then return false, "invalid pilot" end
                seed = seed:gsub("^m", "-")
                if not seenSeeds[seed] then seeds[#seeds + 1] = seed; seenSeeds[seed] = true end
                commissions[seed] = true
            end
        end
    end
    if type(state.commissioned) == "table" then
        for token, isComm in pairs(state.commissioned) do
            if isComm == true then
                local seed = tostring(token):match("^npc(m?%d+)$")
                if not seed or #seed > 20 then return false, "invalid pilot" end
                seed = seed:gsub("^m", "-")
                if not seenSeeds[seed] then seeds[#seeds + 1] = seed; seenSeeds[seed] = true end
                commissions[seed] = true
            end
        end
    end
    table.sort(seeds)
    packet.n = #seeds
    for i, seed in ipairs(seeds) do
        packet["pilot" .. i] = seed
        if commissions[seed] then packet["role" .. i] = "officer" end
    end
    local card = AI_Influence.NewCard()
    card.corps = {}
    for key, value in pairs(state) do card.corps[key] = value end
    card.corps.ncmTx = packet.tx
    local encoded, json = pcall(AI_Influence.EncodeCard, card)
    if not encoded or type(json) ~= "string" or json == "" then return false, "encode" end
    local clean = AI_Influence.Utf8Clean
    if clean and (clean(saved.raw) ~= saved.raw or clean(json) ~= json) then return false, "encode" end
    return ncmStart("corps_ncm_commit", packet, done, { tx = packet.tx, enabled = packet.enabled == 1, raw = json })
end

local function ncmReadReply(_, wire)
    local request = ncmRequest
    if not request or request.tx or request.reading then return end
    local req, tx, enabled = tostring(wire or ""):match("^req=([%d-]+)|tx=(%d+)|enabled=([01])$")
    if req ~= request.payload.req or not tx then return end
    tx = tonumber(tx)
    request.reading = true
    local attempt = request.attempt
    AI_Influence.LoadCard(TOKEN, function(card, raw, status)
        if ncmRequest ~= request or request.attempt ~= attempt then return end
        local rev = card and type(card.corps) == "table" and tonumber(card.corps.ncmTx) or 0
        if status ~= "ok" and status ~= "empty" then
            ncmFinish(false, "unreadable")
            return
        end
        if type(raw) ~= "string" or rev ~= tx then
            ncmFinish(false, "unavailable")
            return
        end
        AI_Influence._corpsNcmSavedRev = tx
        ncmFinish(true, { req = req, tx = tx, enabled = enabled == "1", raw = raw })
    end)
end
local function ncmCommitReply(_, wire)
    local request = ncmRequest
    if not request or not request.tx then return end
    local req, tx, result = tostring(wire or ""):match("^req=([%d-]+)|tx=(%d+)|result=(%a+)$")
    if req ~= request.payload.req or tonumber(tx) ~= request.tx then return end
    if result == "stored" or result == "replayed" then
        AI_Influence._corpsNcmSavedRev = request.tx
        if AI_Influence.JournalAppend then pcall(AI_Influence.JournalAppend, TOKEN, request.confirmed.raw) end
        ncmFinish(true, request.confirmed)
    elseif result == "stale" or result == "invalid" then
        ncmFinish(false, result)
    end
end
local function ncmRequestPoll()
    local request = ncmRequest
    if not request or ncmNow() - request.sent < 4 then return end
    if request.retried then
        ncmFinish(false, request.tx and "unknown" or "unavailable")
    else
        request.retried = true
        ncmSend(request)
    end
end
if RegisterEvent then
    RegisterEvent("AIChat.ncm_corps_saved", ncmReadReply)
    RegisterEvent("AIChat.ncm_corps_committed", ncmCommitReply)
end

-- Saved through Tune. CorpsEnsure preserves read-before-write and applies an early setting after hydration.
function AI_Influence.DebugCommandSet(v)
    AI_Influence.DEBUG_FULL_CHAIN = v == true
    AI_Influence.CorpsEnsure(function(st)
        local t, score = AI_Influence.CorpsTierFor(st.scope or {}, st.tier)
        st.tier, st.score = t, score
        log("COMMAND TESTBED " .. (AI_Influence.DEBUG_FULL_CHAIN and "ON" or "OFF") .. " establishment E" .. t .. " actual score " .. score)
        AI_Influence.CorpsSave()
    end)
    return true
end

-- MD's census of the player's command scope (Corps_scope cue): s|m|l|xl|sector|yard -> the tier, with hysteresis
function AI_Influence.CorpsScopeIn(param)
    local p = {}
    for k, v in tostring(param or ""):gmatch("(%a+)=(%d+)") do p[k] = tonumber(v) end
    AI_Influence.CorpsEnsure(function(st)
        local was = tonumber(st.tier) or 0
        local t, score = AI_Influence.CorpsTierFor(p, was)
        st.tier, st.score, st.scope = t, score, p
        if t ~= was then
            local day = (AI_Influence.GameDay and AI_Influence.GameDay()) or 0
            table.insert(st.log, 1, { d = day, what = "establishment " .. (t > was and "raised" or "reduced") .. " to " .. TIER_NAME[t] })
            log("ESTABLISHMENT E" .. was .. " -> E" .. t .. " (score " .. score .. ")")
            if t > was and AddUITriggeredEvent then
                local et = "ESTABLISHMENT - " .. TIER_NAME[t]
                local eb = AI_Influence.DEBUG_FULL_CHAIN == true and "The command testbed has opened the full establishment. Fleet size and territory requirements are waived; the actual force is unchanged."
                    or ("Our command has grown. High Command authorises the " .. TIER_NAME[t] .. " establishment: new billets are open in the Officer Corps.")
                -- CLAUDE VOICE-ALL V6 (AGENT-WAYS): the second-in-command tells it; the plain line when nobody is seated
                if not (AI_Influence.VoicePersonnel and AI_Influence.VoicePersonnel(et, eb, "normal", "")) then
                    pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = et, body = eb, sender = "Fleet Personnel", priority = "normal", cmdid = "" }) end)
                end
            elseif t < was and AddUITriggeredEvent then
                -- CLAUDE (#111, 2026-12-01): a reduction is announced too (every loss the mod causes is announced) - seated officers
                -- above the new establishment keep their posts as OVER ESTABLISHMENT (never demoted); no new billet opens above it
                local et = "ESTABLISHMENT - " .. TIER_NAME[t]
                local eb = "Our command has shrunk. High Command reduces our establishment to the " .. TIER_NAME[t] .. ". Officers already"
                    .. " serving above it keep their posts, over establishment; no new appointment opens above it until the command grows again."
                if not (AI_Influence.VoicePersonnel and AI_Influence.VoicePersonnel(et, eb, "normal", "")) then
                    pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = et, body = eb, sender = "Fleet Personnel", priority = "normal", cmdid = "" }) end)
                end
            end
        end
        AI_Influence.CorpsSave()
    end)
end
if RegisterEvent then RegisterEvent("AIChat.corps_scope", function(_, p) pcall(AI_Influence.CorpsScopeIn, p) end) end

-- pure: the CHAIN block an officer's prompt carries when he holds a billet (permanent chain from the tree; the X4 fleet
-- commander is OPERATIONAL and named separately when it differs - spec: never collapse the two)
local function belowBillet(id, parent)
    return id:sub(1, #parent + 1) == parent .. "."
end

local function corpsSupervisesVacancy(st, id, commandId)
    if AI_Influence.CorpsState(st, id) ~= "vacant" then return false end
    local _, superior = AI_Influence.CorpsSuperiorOf(st, id)
    return superior == commandId
end

-- A compound instruction stays in ordinary conversation. Only a scoped personnel question uses the advice contract.
local function vacancyAdviceKind(said)
    local text = tostring(said or ""):lower():gsub("%s+$", ""):gsub("%?$", "")
    local question = text:match("[^%.!?]+$") or ""
    local lead = text:sub(1, #text - #question)
    if lead ~= "" and not (lead:match("^[^%.!?]+ is vacant%.$")
        or lead:match("^[^%.!?]+ is unstaffed%.$")) then return nil end
    question = question:match("^%s*(.-)%s*$")
    if question:find(" and ", 1, true) then return nil end
    if question:match("^which .+%f[%a]eligible%f[%A]") or question:match("^who is eligible%f[%A]")
        or question:match("^list .+%f[%a]eligible%f[%A]") then return "list" end
    local prefix = question:match("^(.-)who would you recommend%f[%A]")
        or question:match("^(.-)who do you recommend%f[%A]")
        or question:match("^(.-)who would you appoint%f[%A]")
        or question:match("^(.-)who could take it%f[%A]")
        or question:match("^(.-)who should fill%f[%A]")
    if prefix and not question:sub(#prefix + 1):find(",", 1, true)
        and (prefix == "" or prefix:match(" is vacant,%s*$") or prefix:match(" is unstaffed,%s*$")) then return "recommend" end
end

local function vacancyRosterReady(A)
    return type(A._corpsOfficers) == "table" and type(A._rankRegistry) == "table"
        and (not A.PersonnelBarred or type(A._personnel) == "table")
end

local function corpsVacancyBlock(st, layout, command, said, reports, speaker, turn)
    local A = AI_Influence
    local direct, lines = {}, {}
    local function describe(billet)
        return " VACANT under you: " .. TITLE[billet.rank] .. " - " .. billet.scope .. "."
    end
    for _, id in ipairs(command.children) do
        if corpsSupervisesVacancy(st, id, command.id) then
            direct[#direct + 1] = layout.byId[id]
            lines[#lines + 1] = describe(layout.byId[id])
        end
    end

    -- Candidate details are relevant to an appointment question, not routine orders.
    local question = " " .. tostring(said or ""):lower():gsub("[%p%s]+", " ") .. " "
    if not (question:find("appoint") or question:find("recommend") or question:find("eligible")
        or question:find("vacan") or question:find("unstaffed") or question:find(" fill")
        or question:find("who ")) then return table.concat(lines) end
    question = question:gsub("%f[%w]tg%s*(%d+)%s*([a-z])%f[%W]", "task group %1%2")
    local named
    for _, billet in pairs(layout.byId) do
        if question:find(" " .. billet.scope:lower() .. " ", 1, true)
            and (not named or #billet.scope > #named.scope) then named = billet end
    end
    local asksForList = question:find("eligible officer", 1, true) or question:find("who could take it", 1, true)
    local vacancy = named or (asksForList and #direct == 1 and direct[1] or nil)
    if not vacancy or not corpsSupervisesVacancy(st, vacancy.id, command.id) then return table.concat(lines) end
    if vacancy.parent ~= command.id then lines[#lines + 1] = describe(vacancy) end
    lines[#lines + 1] = " " .. vacancy.scope .. " is a " .. TITLE[vacancy.rank] .. " billet."
    local kind = turn and vacancyAdviceKind(said)
    local advice
    if kind then
        advice = { billet = vacancy.id, speaker = speaker, kind = kind, choices = {} }
        turn.vacancyAdvice = advice
    end
    if not vacancyRosterReady(A) then
        lines[#lines + 1] = " The eligible list for " .. vacancy.scope .. " is still being read. Wait for it before recommending anyone."
        return table.concat(lines), vacancy.id
    end
    local candidates = A.CorpsCandidates(st, vacancy.id, A._corpsOfficers, A._rankRegistry)
    local entries, eligible = {}, {}
    for _, row in ipairs(candidates) do
        local officer = row.o
        eligible[officer.token] = true
        local post = row.current and layout.byId[row.current]
        local current = post and st.seat[row.current]
        local posting = current and ("currently " .. (current.a and "acting" or "permanent") .. " in " .. post.scope)
            or "no Corps posting"
        entries[#entries + 1] = officer.name .. " (" .. posting .. "; substantive rank " .. row.title
            .. (officer.ship and ("; aboard " .. officer.ship) or "; ship unconfirmed")
            .. (row.acting and "; eligible for this vacancy only in an acting capacity" or "") .. ")"
    end
    lines[#lines + 1] = " Eligible for " .. vacancy.scope .. ": "
        .. (#entries > 0 and table.concat(entries, "; ") or "none on the current roster") .. "."
    if advice and kind == "recommend" and #candidates > 0 then
        local options = {}
        for i, row in ipairs(candidates) do
            local code = "V" .. i
            advice.choices[code] = row.o.token
            options[i] = code .. " = " .. row.o.name
        end
        lines[#lines + 1] = " Choices for this vacancy: " .. table.concat(options, "; ") .. "."
    end
    local roster, exclusions = {}, {}
    for _, officer in ipairs(A._corpsOfficers) do roster[officer.token] = officer end
    for _, report in ipairs(reports) do
        if #exclusions >= 4 then break end
        local officer = roster[report.occ.t]
        if officer and not eligible[officer.token] and belowBillet(report.billet, vacancy.id) then
            local rank = A.CorpsRankOf(officer, A._rankRegistry)
            local meetsRank, reason = A.CorpsEligible(st, vacancy.id, rank, true)
            exclusions[#exclusions + 1] = officer.name .. " (" .. TITLE[rank] .. ", currently "
                .. (report.occ.a and "acting" or "permanent") .. " in " .. layout.byId[report.billet].scope .. "): "
                .. (meetsRank and "not on the current eligible roster" or reason)
        end
    end
    if #exclusions > 0 then lines[#lines + 1] = " Ineligible for " .. vacancy.scope .. ": " .. table.concat(exclusions, "; ") .. "." end
    lines[#lines + 1] = " Correct any earlier recommendation that conflicts with the current list."
        .. " Recommend only from this list of eligible officers. If nobody is listed, say nobody qualifies."
        .. " Acting eligibility applies to this vacancy. Current postings are separate. The player appoints. Only describe what the record establishes."
    return table.concat(lines), vacancy.id
end

function AI_Influence.CorpsVacancySchema(advice)
    if advice and next(advice.choices) then
        return ' "vacancy_choice":"<one current V code listed for this vacancy, or hold if you withhold advice>",'
    end
    return ""
end

local function vacancyWords(text)
    return tostring(text or ""):lower():gsub("\226\128\153", "'"):gsub("[^%w']+", " "):match("^%s*(.-)%s*$")
end

local function vacancyProsePick(text, roster, candidates)
    local words = " " .. vacancyWords(text) .. " "
    if words:find(" or ", 1, true) or words:find(" alternatively ", 1, true)
        or words:find(" but ", 1, true) or words:find(" not ", 1, true) then return nil end
    local target = words:match(" i recommend (.+)") or words:match(" i'd recommend (.+)")
        or words:match(" i would recommend (.+)") or words:match(" my recommendation is (.+)")
        or words:match(" i'd put forward (.+)") or words:match(" i would put forward (.+)")
    if not target or target:find(" and ", 1, true) or target:find(" recommend ", 1, true) then return nil end

    local named
    for _, officer in ipairs(roster) do
        local name = vacancyWords(officer.name)
        if name ~= "" and words:find(" " .. name .. " ", 1, true) then
            if named and named ~= officer.token then return nil end
            named = officer.token
        end
    end
    if not named then return nil end
    target = target:gsub("^assigning ", ""):gsub("^appointing ", "")
    for _, row in ipairs(candidates) do
        if row.o.token == named then
            local name = vacancyWords(row.o.name)
            local ranked = vacancyWords(row.title) .. " " .. name
            if target:sub(1, #name + 1) == name .. " " or target:sub(1, #ranked + 1) == ranked .. " "
                or target:match("^him to fill ") or target:match("^her to fill ") or target:match("^them to fill ") then
                return named
            end
        end
    end
end

function AI_Influence.CorpsVacancyAnswer(advice, choice, prose)
    local A = AI_Influence
    local st, layout = A._corps, A.CorpsLayout()
    local command = st and A.CorpsChainOf(st, advice.speaker)
    local billet = layout.byId[advice.billet]
    local answer = { stance = "You are deferring your advice until the personnel picture is clear." }
    if not command or not corpsSupervisesVacancy(st, billet.id, command.billet) then
        answer.reply = "Commander, the posting or its command has changed. Please review the Corps roster."
        return answer
    end
    if not vacancyRosterReady(A) then
        answer.reply = "Commander, I need the current personnel roster before I can advise on " .. billet.scope .. "."
        return answer
    end
    local candidates = A.CorpsCandidates(st, billet.id, A._corpsOfficers, A._rankRegistry)
    local heading = "Commander, " .. billet.scope .. " is a " .. TITLE[billet.rank] .. " billet."
    if #candidates == 0 then
        answer.reply = heading .. " Nobody on the current roster qualifies."
        return answer
    end

    local function describe(row)
        local post = row.current and layout.byId[row.current]
        local seat = post and st.seat[row.current]
        local posting = seat and (" Holds " .. (seat.a and "an acting" or "a permanent") .. " posting in " .. post.scope .. ".")
            or " Has no current Corps posting."
        return row.title .. " " .. row.o.name .. (row.o.ship and (" aboard " .. row.o.ship) or "") .. "." .. posting
            .. (row.acting and " Eligible for this billet in an acting capacity." or " Eligible for a permanent appointment.")
    end

    if advice.kind == "list" then
        local entries = {}
        for i, row in ipairs(candidates) do entries[i] = describe(row) end
        answer.reply = heading .. " The eligible officers are:\n\n" .. table.concat(entries, "\n")
        answer.stance = "You are giving the commander the personnel list they asked for."
        answer.suggestion_topics = { "Who would you recommend for " .. billet.scope .. "?" }
    else
        answer.reply = heading .. " I cannot recommend an officer yet. We can review the eligible officers."
        answer.suggestion_topics = { "Which officers are eligible for " .. billet.scope .. "?" }
        local selected = type(choice) == "string" and advice.choices[choice]
        if choice == nil then
            local named = vacancyProsePick(prose, A._corpsOfficers, candidates)
            -- Keep the request's authority boundary as well as the current eligible list.
            for _, token in pairs(advice.choices) do
                if token == named then selected = token; break end
            end
        end
        for _, row in ipairs(candidates) do
            if row.o.token == selected then
                answer.reply = heading .. " I recommend " .. describe(row)
                answer.stance = "You are giving the commander a recommendation you stand by."
                break
            end
        end
    end
    return answer
end

local vacancyVoiceSequence = 0
function AI_Influence.CorpsVacancySpeak(advice, completion, ctx, token, card, deliver)
    local A = AI_Influence
    local choice, prose = completion.vacancy_choice, completion.reply
    local answer = A.CorpsVacancyAnswer(advice, choice, prose)
    if not A.Voice then deliver(answer); return end
    vacancyVoiceSequence = vacancyVoiceSequence + 1
    local delivered
    local function finish(_, body, voiced)
        if delivered then return end
        delivered = true
        local current = A.CorpsVacancyAnswer(advice, choice, prose)
        if voiced and current.reply == answer.reply then
            -- Only a personal preface from Voice rides on the immutable advice and record.
            local lead = tostring(body or ""):match("^([^%.!?]+[%.!?])")
            local words = vacancyWords(lead)
            local personal = words:match("^i prefer ") or words:match("^i tend to ")
                or words:match("^i would rather ") or words:match("^i'd rather ") or words:match("^i value ")
            if personal and #lead <= 120 and not lead:find("%d") then
                current.reply = lead .. "\n\n" .. current.reply
            end
        end
        deliver(current)
    end
    local msg = {
        family = "personnel", key = "vacancy:" .. tostring(token) .. ":" .. vacancyVoiceSequence,
        -- This turn already holds the officer's file. Use its manner without opening a second card writer.
        speaker = { name = ctx.target, role = "Fleet officer", faction = ctx.faction, officer = true },
        facts = { answer.stance },
        brief = "Give a personal opening to the answer. Start with I prefer, I tend to, I would rather, or I value. "
            .. "Express your own principle for giving advice. The factual answer follows separately. "
            .. "Leave all names, ranks, events, selections and postings to that answer."
            .. (type(card.persona) == "string" and (" Your manner: " .. card.persona .. ".") or ""),
        plain = { title = "Personnel advice", body = answer.reply },
        forbid = { "recommend", "appoint", "promot", "lieutenant", "captain", "admiral", "billet", "posting",
            "ineligible", "assigned", "yesterday", "today", "last patrol" },
        deliver = finish,
    }
    for _, officer in ipairs(A._corpsOfficers or {}) do
        if type(officer.name) == "string" and officer.name ~= "" then
            msg.forbid[#msg.forbid + 1] = officer.name:lower()
        end
    end
    local ok, started = pcall(A.Voice, msg)
    if not ok or not started then finish() end
end

local function corpsPromptOccupant(st, occupant, billet, officer)
    local A = AI_Influence
    local rank = occupant.r
    if type(A._rankRegistry) == "table" then
        local current, source = A.CorpsRankOf(officer or { token = occupant.t }, A._rankRegistry)
        if officer or source == "granted" then rank = current end
    end
    local posting = billet.scope
    local postTitle   -- CLAUDE 580 RANK-STYLE-1: set only when he is acting above his own rank
    if occupant.a then
        local effective, acting
        if A.RankPostKey then effective, acting = A.RankPostKey(occupant.t, rank, st) end
        posting = acting and ("acting in the " .. TITLE[effective] .. " billet for " .. posting)
            or ("acting posting in " .. posting)
        if acting then postTitle = TITLE[effective] end
    end
    local name = officer and officer.name
    if not name or name == "" then name = occupant.n or "?" end
    local title = TITLE[rank] or "Officer"
    if A.RankStyle then title, posting = A.RankStyle(title, postTitle, billet.scope, posting) end
    return title, name, posting
end

function AI_Influence.CorpsPromptBlock(st, token, operational, said, turn)
    local c = st and AI_Influence.CorpsChainOf(st, token)
    if not c then return nil end
    local L = AI_Influence.CorpsLayout()
    local b = L.byId[c.billet]
    local occ = st.seat[c.billet]
    local s = " CHAIN OF COMMAND (the Officer Corps - your permanent posting): you hold the " .. TITLE[b.rank] .. " billet, "
        .. b.role .. " - " .. b.scope .. (occ and occ.a and " (ACTING - your own rank is unchanged)" or "") .. "."
    local byToken = {}
    for _, officer in ipairs(AI_Influence._corpsOfficersAll or AI_Influence._corpsOfficers or {}) do
        byToken[officer.token] = officer
    end
    if c.superior then
        local rank, name, posting = corpsPromptOccupant(st, c.superior, L.byId[c.superiorBillet], byToken[c.superior.t])
        s = s .. " You report to " .. rank .. " " .. name .. " (" .. posting .. ")"
            .. ", who answers up the chain to the player."
    else
        s = s .. " You report directly to the player - nobody in the Officer Corps stands above you."
    end
    local rep = AI_Influence.CorpsReportsTo(st, c.billet)
    local vacancies, focused = corpsVacancyBlock(st, L, b, said, rep, token, turn)
    if focused then s = s .. vacancies end
    local names = {}
    for _, r in ipairs(rep) do
        if not focused or not belowBillet(r.billet, focused) then
            local rank, name, posting = corpsPromptOccupant(st, r.occ, L.byId[r.billet], byToken[r.occ.t])
            names[#names + 1] = rank .. " " .. name .. " (" .. posting .. ")"
        end
    end
    local question = " " .. tostring(said or ""):lower():gsub("[^%w]+", " ") .. " "
    if question:match(" ranks? ") or question:match(" billets? ")
        or question:match(" reports? to ") or question:match(" serves? under ") then
        s = s .. " When asked about an officer's rank or posting, use this current Corps record."
            .. " Correct any earlier answer that conflicts with it. Give the personal rank first and the acting post separately."
            .. " Earlier answers and report headings are historical."
    end
    if #names > 0 then s = s .. " Reporting to you: " .. table.concat(names, "; ") .. "." end
    -- CLAUDE (Codex paused) 587 RANK-STYLE-1 part 2: his own chain record, only once it holds something (aic_bypass.lua)
    local chainRec = AI_Influence.BypassRecordLine and AI_Influence.BypassRecordLine(st, token, true) or nil
    if chainRec then s = s .. " " .. chainRec end
    if operational and operational ~= "" then
        s = s .. " OPERATIONALLY your ship is grouped under " .. operational .. " right now; that is a temporary grouping, not your permanent chain."
    end
    if focused then return s end
    return s .. vacancies .. (AI_Influence.CorpsPeersBlock and AI_Influence.CorpsPeersBlock(st, token) or "")
end

-- #692 pure: what an officer can know of his fellow officers - their PUBLIC record and nothing else. Seed run, step 4:
-- asked about Lieutenant Mumi Lu, Ga t'Plt answered "a solid record on patrols" (she has one battle). The prompt held
-- nothing true about peers, so the model made it up. -> " FELLOW OFFICERS ..." | ""
function AI_Influence.CorpsPeersBlock(st, token, officers, honours, max)
    officers = officers or AI_Influence._corpsOfficers or {}
    honours = honours or AI_Influence._honours or {}
    max = max or 8
    if type(st) ~= "table" or type(st.seat) ~= "table" then return "" end
    local L = AI_Influence.CorpsLayout()
    local byTok = {}
    for _, o in ipairs(officers) do byTok[o.token] = o end
    local ids = {}
    for bid, occ in pairs(st.seat) do if occ and occ.t and occ.t ~= tostring(token) then ids[#ids + 1] = bid end end
    table.sort(ids)
    local out = {}
    for _, bid in ipairs(ids) do
        if #out >= max then break end
        local occ, b = st.seat[bid], L.byId[bid]
        local o = byTok[occ.t]
        local rec = honours[occ.t]
        local dec = {}
        for code, a in pairs(rec and rec.awards or {}) do
            local h = AI_Influence.HONOURS_BY and AI_Influence.HONOURS_BY[code]
            if h and h.kind == "personal" then dec[#dec + 1] = h.short or h.name end
        end
        local vet = (o and AI_Influence.VetParse) and AI_Influence.VetParse(o.vet) or nil
        local rank, name, posting = corpsPromptOccupant(st, occ, b, o)
        out[#out + 1] = name .. " - " .. rank .. ", " .. posting
            .. (o and (", " .. tostring(o.ship) .. " " .. tostring(o.id or "")) or "")
            .. (vet and (", ship's record " .. tostring(vet.battles) .. " battle(s), " .. tostring(vet.kills) .. " kill(s)") or "")
            .. ", " .. ((#dec > 0) and ("decorated: " .. table.concat(dec, ", ")) or "no decorations")
    end
    if #out == 0 then return "" end
    return " FELLOW OFFICERS - what is on the record, and nothing more: " .. table.concat(out, "; ") .. "."
        .. " Beyond this you know only what you have seen or heard yourself (your memories marked [heard]). Asked about"
        .. " one of them, give what you know and say plainly what you do not - never invent their records."
end

-- ---------------------------------------------------------------- #676 SUCCESSION (Ken 2026-10-23: "how this works when an
-- officer dies, how does their position get succeeded, if there are no eligible officers to take command, what happens
-- to their fleet"). Spec: the billet survives its occupant; the senior surviving officer of that command takes it as
-- ACTING (rank equal or one below) until the player confirms or replaces him; with nobody eligible it stays VACANT and
-- its branch answers to the next occupied billet up (CorpsSuperiorOf), or to the player. The SHIPS are #332's: the X4
-- succession hands the fleet to the best surviving pilot - personnel and formation are never the same variable.
-- pure: -> { dead = occupant, acting = new occupant or nil, from = the acting officer's old billet or nil, billet = id }
-- #886/#887 S1 (Personnel Core v2 4.9): why = the cause the posting log keeps (default "lost in action" - a relief by order passes
-- its own words, never that one: the memorial reads it); the successor loop skips an officer barred from posting (never fails
-- closed: before the records are read nobody is barred, and that is logged)
function AI_Influence.CorpsSucceed(st, id, day, why)
    local L = AI_Influence.CorpsLayout()
    local b = L.byId[id]
    local dead = st and st.seat and st.seat[id]
    if not (b and dead) then return nil end
    local need = RN[b.rank]
    -- who reported to him (computed BEFORE the seat empties: the nearest-occupied-ancestor rule)
    local best
    for _, r in ipairs(AI_Influence.CorpsReportsTo(st, id, id)) do
        local rk = RN[tostring(r.occ.r or L.byId[r.billet].rank)] or 0
        local barred = AI_Influence.PersonnelBarred and AI_Influence.PersonnelBarred(tostring(r.occ.t), "post", { read = true }) or false
        if barred then log("SUCCESSION " .. tostring(r.occ.n) .. " passed over for " .. b.scope .. " - barred from posting") end
        if not barred and AI_Influence.CorpsServeAs(r.occ.t, st, AI_Influence._rankRegistry) == "officer"
            and (rk == need or rk == need - 1) then
            if not best or rk > best.rk or (rk == best.rk and (tonumber(r.occ.d) or 0) < (tonumber(best.occ.d) or 0)) then
                best = { occ = r.occ, billet = r.billet, rk = rk }
            end
        end
    end
    AI_Influence.CorpsRelieve(st, id, why or "lost in action", day)
    local out = { dead = dead, billet = id }
    if best then
        local occ = best.occ
        st.seat[best.billet], st.by[occ.t] = nil, nil
        st.seat[id] = { t = occ.t, a = true, n = occ.n, s = occ.s, sid = occ.sid, r = occ.r, d = day,
                        ts = AI_Influence.GameSeconds and AI_Influence.GameSeconds() or nil }   -- #759
        st.by[occ.t] = id
        table.insert(st.log, 1, { d = day, what = "ACTING " .. TITLE[b.rank] .. " - " .. b.scope .. " (succession)", who = occ.n, from = best.billet })
        while #st.log > 40 do table.remove(st.log) end
        out.acting, out.from = st.seat[id], best.billet
    end
    return out
end
-- pure: the officer who holds a billet by his ship's id or his card token
function AI_Influence.CorpsFindSeat(st, token, shipId)
    for bid, occ in pairs(st and st.seat or {}) do
        if (token and occ.t == token) or (shipId and shipId ~= "" and occ.sid == shipId) then return bid, occ end
    end
end
-- pure: the inbox line, in the console's voice. #886/#887 S1 (4.9): kind "loss" (default) is today's text; "relief" says who
-- relieved him and why (never "lost with" - relief is not death, G1-12); "promotion" says he left the seat on promotion to R
function AI_Influence.CorpsSuccessionText(st, res, ship, sector, why, kind, by)
    local L = AI_Influence.CorpsLayout()
    local b = L.byId[res.billet]
    local s
    if kind == "relief" then
        s = tostring(res.dead.n or "?") .. " is relieved of command of " .. b.scope .. " by "
            .. tostring(by or "order of the Commander-in-Chief") .. ((why and why ~= "") and (": " .. tostring(why)) or "") .. "."
    elseif kind == "conversion" then
        s = tostring(res.dead.n or "?") .. " leaves " .. b.scope .. " on transfer to the non-commissioned ranks."
    elseif kind == "civilian" then
        s = tostring(res.dead.n or "?") .. " leaves " .. b.scope .. " to serve as civilian crew."
    elseif kind == "promotion" then
        s = tostring(res.dead.n or "?") .. " leaves " .. b.scope .. " on promotion to " .. tostring(why or "a higher rank") .. "."
    else
        s = TITLE[b.rank] .. " " .. tostring(res.dead.n or "?") .. " (" .. b.scope .. ") was lost with the " .. tostring(ship or res.dead.s or "flagship")
            .. ((sector and sector ~= "") and (" in " .. sector) or "") .. "."
    end
    if res.acting then
        s = s .. " " .. tostring(res.acting.n) .. " has taken ACTING command of " .. b.scope .. " - confirm or replace them in the Officer Corps."
    else
        local sup = AI_Influence.CorpsSuperiorOf(st, res.billet)
        s = s .. " No officer is eligible to take " .. b.scope .. "; it answers to " .. (sup and (tostring(sup.n)) or "you")
            .. " until you appoint one."
    end
    return s
end

-- ---------------------------------------------------------------- phase 2: who can be posted
-- #877 pure: "s:m:l:xl" -> { s, m, l, xl, total } | nil
function AI_Influence.CorpsForceParse(s)
    local a, b, c, d = tostring(s or ""):match("^(%d+):(%d+):(%d+):(%d+)$")
    if not a then return nil end
    a, b, c, d = tonumber(a), tonumber(b), tonumber(c), tonumber(d)
    return { s = a, m = b, l = c, xl = d, total = a + b + c + d }
end
-- pure: MD's roster (Corps_officers) -> { token, seed, name, ship, id, cls, subs, sector }
function AI_Influence.CorpsOfficersParse(param)
    local rows = tostring(param or ""):match("rows=(.*)$") or ""
    local out = {}
    for rec in rows:gmatch("([^%^]+)") do
        local seed, name, ship, id, cls, subs, rest = rec:match("^([^~]*)~([^~]*)~([^~]*)~([^~]*)~([^~]*)~(%d+)~(.*)$")
        if seed and seed ~= "" then
            -- #675 H2 an 8th field: the ship's record "kills:wingkills:battles:minutes" (empty when veterancy is off)
            -- #686 then six skills: combined, piloting, management, morale, engineering, boarding
            local f = {}
            for x in (rest .. "~"):gmatch("([^~]*)~") do f[#f + 1] = x end
            local sk = nil
            if #f >= 8 then
                sk = { combined = tonumber(f[3]), piloting = tonumber(f[4]), management = tonumber(f[5]), morale = tonumber(f[6]),
                       engineering = tonumber(f[7]), boarding = tonumber(f[8]) }
            end
            -- DEC-141 field 26 is positive engine class evidence. The legacy class
            -- projection used S as its fallback, so it cannot authorize conversion.
            -- GEMINI ADRIFT-STORY: field 29 is positive engine spacesuit evidence (1 = spacesuit).
            -- GEMINI CORPS-RP-1 R1 (DEC-244): field 30 is positive engine civilian-hull evidence (miner, trader, builder = 1; absent/0 = false).
            local nativeClass = f[26]
            if nativeClass ~= cls or not (cls == "S" or cls == "M" or cls == "L" or cls == "XL") then nativeClass = nil end
            local isSpacesuit = (f[29] == "1")
            local isCivilian = (f[30] == "1")
            local smallLeads
            if nativeClass == "S" and f[27] and f[27]:match("^%d+$") then smallLeads = tonumber(f[27]) end
            local idle19 = nil   -- #878d field 19: 1 at rest / 0 not / absent on an older census (nil: the order name decides)
            if f[19] == "1" then idle19 = true elseif f[19] == "0" then idle19 = false end
            out[#out + 1] = { token = "npc" .. seed:gsub("%-", "m"), seed = seed, name = name, ship = ship, id = id,
                              cls = cls, nativeClass = nativeClass, spacesuit = isSpacesuit or nil, civilian = isCivilian, smallLeads = smallLeads, subs = tonumber(subs) or 0,
                              ncmcmd = nativeClass and nativeClass ~= "S" and f[28] or nil,
                              sector = f[1] or rest, vet = f[2], skills = sk,
                              female = (f[9] == "1"),   -- #727 the engine's isfemale, for citations
                              home = (f[10] == "1"), secOwner = f[11],   -- #730 home space / whose space he is in
                              factory = (f[12] == "1"),   -- #740 the ship still has its factory (macro) name
                              -- #877 the CORPS board: his people, what the ship is doing, its hull, the force under him (S:M:L:XL)
                              race = (f[13] and f[13] ~= "") and f[13] or nil, state = f[14], order = f[15],
                              hull = tonumber(f[16]), force = AI_Influence.CorpsForceParse and AI_Influence.CorpsForceParse(f[17]) or nil,
                              pt = (f[18] == "1"),   -- #878 the player tasked this ship himself (MD's #516 tag): a superior leaves it alone
                              -- #878d at rest by the house rule (no order, or Wait as its default order); nil on an older census
                              idle = idle19,
                              -- SPEC-CAREER-02 CM3c field 20: the ship's purpose (mine / trade / fight); nil on an older census
                              purpose = (f[20] and f[20] ~= "") and f[20] or nil,
                              -- D12-b2 field 21: the idcode of the ship's vanilla commander; nil = none, or an older census
                              vcmd = (f[21] and f[21] ~= "") and f[21] or nil,
                               -- CODEX optional native chronology fields; incomplete/legacy rows stay unknown.
                               priority = AI_Influence.OrderPriorityFacts and AI_Influence.OrderPriorityFacts(f[22], f[23], f[24], f[25]) or nil }
        end
    end
    return out
end
function AI_Influence.CorpsIsCivilian(row)
    return type(row) == "table" and row.civilian == true
end
function AI_Influence.NcmHullCategory(officer)
    local cls = officer and officer.nativeClass
    if cls == "S" then return "ncm" end
    if cls == "M" or cls == "L" or cls == "XL" then return "officer" end
end
local function ncmServiceDays(record, now)
    if type(record) ~= "table" or type(now) ~= "number" or not AI_Influence.ServiceClocks then return nil end
    if type(record.t0) ~= "number" and type(record.since) ~= "number" then return nil end
    local served = AI_Influence.ServiceClocks(record, nil, now)
    if served and served >= 0 then return served / 3600 end
end

-- DEC-149: the old record saves a whole game hour, not the conversion instant.
-- Use its earliest possible time and no current combat or wing evidence.
local function ncmClockGrade(entry, record, now)
    if type(entry) ~= "table" or entry.clockReviewed or type(entry.grade) ~= "number"
        or entry.grade % 1 ~= 0 or entry.grade < 1 or entry.grade > 9 then return nil end
    local day = entry.day
    if type(day) ~= "number" or day % 1 ~= 0 or day < 0 or type(now) ~= "number" or day * 3600 > now then return nil end
    if type(record) ~= "table" then return nil end
    local start = record.t0
    if start == nil and type(record.since) == "number" then start = record.since * 3600 end
    if type(start) ~= "number" or start < 0 then return nil end
    local serviceDays = ncmServiceDays(record, day * 3600)
    if serviceDays then return AI_Influence.NcmConversionGrade(nil, nil, serviceDays) end
end

-- Project the pilot's record for migration, without granting rank or changing a
-- seat. The raw record on the ship can include work by a different pilot.
function AI_Influence.NcmConversionEvidence(officer, rec, now, allowCivilian)
    if AI_Influence.NcmHullCategory(officer) ~= "ncm"
        and not (allowCivilian == true and AI_Influence.CorpsIsCivilian(officer)) then
        return nil
    end
    local record = type(rec) == "table" and rec or {}
    local base = type(record.base) == "table" and record.base[officer.id] or nil
    local vet = AI_Influence.VetParse and AI_Influence.VetParse(officer.vet)
    local kills, engagements
    if type(base) == "table" and vet then
        if type(base.k) == "number" and base.k >= 0 and vet.kills >= base.k then kills = vet.kills - base.k end
        if type(base.b) == "number" and base.b >= 0 and vet.battles >= base.b then engagements = vet.battles - base.b end
    end
    local serviceDays = ncmServiceDays(record, now)
    local grade, recordGrade, leadershipGrade = AI_Influence.NcmConversionGrade(kills, engagements, serviceDays, officer.smallLeads)
    return { grade = grade, recordGrade = recordGrade, leadershipGrade = leadershipGrade,
        kills = kills, engagements = engagements, serviceDays = serviceDays, leads = officer.smallLeads }
end

function AI_Influence.CorpsNcmRankOf(o, st)
    local A = AI_Influence
    st = st or A._corps
    if A.CorpsServeAs(o, st, A._rankRegistry) ~= "ncm" or not A.NcmRankAt then return nil end
    local r = type(o) == "table" and o or corpsRowByToken(o)
    local tok = (type(r) == "table" and r.token) or (type(o) == "string" and o) or nil
    if not tok then return nil end
    local saved = (type(st) == "table" and st.ncmMode == true and type(st.ncm) == "table" and st.ncm[tok])
        or (type(st) == "table" and type(st.civNcm) == "table" and st.civNcm[tok]) or nil
    if type(saved) == "table" and type(saved.grade) == "number" then
        local rk = A.NcmRankAt(saved.grade, saved.track, A.NCM_RANK_NAMES)
        if rk then return rk, "recorded" end
    end
    if type(r) == "table" then
        local now = A.GameSeconds and A.GameSeconds() or nil
        local rec = type(A._honours) == "table" and A._honours[tok] or nil
        local ev = A.NcmConversionEvidence(r, rec, now, true)
        if ev and type(ev.grade) == "number" then
            local rk = A.NcmRankAt(ev.grade, nil, A.NCM_RANK_NAMES)
            if rk then return rk, "preview" end
        end
    end
    return A.NcmRankAt(1, nil, A.NCM_RANK_NAMES), "preview"
end
-- DEC-141: publish only a finished census. The engine sends bounded parts
-- for transport, without limiting the number of assigned small-craft pilots.
local function ncmName(s)
    return (s:gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end))
end

local function ncmReadPart(scan, wire)
    local pos, count = 1, 0
    while pos <= #wire do
        local last = wire:find("^", pos, true)
        if not last then return false end
        local seed, id, leads, vet, who, craft = wire:sub(pos, last - 1):match("^(-?%d+)~([^~]+)~(%d+)~([^~]*)~([^~]*)~([^~]*)$")
        if not seed then return false end
        local token = "npc" .. seed:gsub("%-", "m")
        if scan.tokens[token] or scan.ships[id] then return false end
        local row = { token = token, seed = seed, id = id, nativeClass = "S", smallLeads = tonumber(leads),
            vet = vet, name = ncmName(who), ship = ncmName(craft) }
        scan.tokens[token], scan.ships[id] = row, true
        scan.rows[#scan.rows + 1] = row
        pos, count = last + 1, count + 1
    end
    return count > 0 and count <= 24
end

local function ncmReceive(param)
    local wire = tostring(param or "")
    if wire == "begin=1" then
        ncmCensus, ncmPending = nil, { nextPart = 1, rows = {}, tokens = {}, ships = {} }
        return
    end
    local scan = ncmPending
    if not scan then return end
    local part, rows = wire:match("^part=(%d+)|rows=(.*)$")
    if tonumber(part) == scan.nextPart and ncmReadPart(scan, rows) then
        scan.nextPart = scan.nextPart + 1
        return
    end
    ncmPending = nil
    local count, missing, parts = wire:match("^end=(%d+)|missing=(%d+)|parts=(%d+)$")
    if tonumber(count) == #scan.rows and tonumber(parts) == scan.nextPart - 1 then
        ncmCensus = { rows = scan.rows, tokens = scan.tokens, missing = tonumber(missing) }
        log("NCM census pilots=" .. count .. " missing=" .. missing .. " parts=" .. parts)
        -- CLAUDE (Codex paused) 620 (live 2026-11-13): an exercise seat a non-commissioned pilot holds passes to an officer
        -- (aic_exercise.lua ExerciseNcmSweepLive: nothing while Fleet Personnel is mid-change or before the roster is to hand)
        if AI_Influence.ExerciseNcmSweepLive then
            local okS, errS = pcall(AI_Influence.ExerciseNcmSweepLive)
            if not okS then log("exercise NCM sweep failed: " .. tostring(errS)) end
        end
    end
end
if RegisterEvent then RegisterEvent("AIChat.ncm_census", function(_, p) ncmReceive(p) end) end

function AI_Influence.NcmProjection()
    local A = AI_Influence
    local records, st = A._honours, A._corps
    local civNcm = A.CorpsCivServeMode() == 2
    local active = st ~= nil and (st.ncmMode == true or civNcm)
    local civRoster = civNcm and (A._corpsOfficersAll or A._corpsOfficers) or nil
    if ncmPending ~= nil or type(records) ~= "table" or (not ncmCensus and not civRoster) then
        return { available = false, complete = false, active = active, counts = {}, pending = 0 }
    end
    local projection = { available = true, complete = (not ncmCensus or ncmCensus.missing == 0), active = active,
        counts = { 0, 0, 0, 0, 0, 0, 0, 0, 0 }, pending = 0 }
    local now = A.GameSeconds and A.GameSeconds() or nil
    local seen = {}
    local function addRow(o, allowCiv, isActive, savedTbl)
        if not o or not o.token or seen[o.token] then return end
        local evidence = AI_Influence.NcmConversionEvidence(o, records[o.token], now, allowCiv)
        if not evidence then return end
        seen[o.token] = true
        local basis = {}
        if evidence.engagements then
            basis[#basis + 1] = evidence.engagements .. (evidence.engagements == 1 and " engagement" or " engagements")
        end
        if evidence.kills then basis[#basis + 1] = evidence.kills .. (evidence.kills == 1 and " kill" or " kills") end
        if evidence.serviceDays then basis[#basis + 1] = string.format("%.1f service days", evidence.serviceDays) end
        if #basis == 0 then basis[1] = "Service record unavailable" end
        if (tonumber(evidence.leads) or 0) > 0 then basis[#basis + 1] = "leads " .. evidence.leads .. " small craft" end
        local saved = isActive and type(savedTbl) == "table" and savedTbl[o.token] or nil
        local rank, source
        if isActive then
            rank = saved and A.NcmRankAt(saved.grade, saved.track, A.NCM_RANK_NAMES)
            source = rank and "recorded" or "pending"
        else
            rank = A.NcmRankAt(evidence.grade, nil, A.NCM_RANK_NAMES)
            source = "preview"
        end
        local grade = rank and rank.grade or nil
        projection[#projection + 1] = { token = o.token, name = o.name, craft = o.ship,
            grade = grade, gradeSource = source, rankTitle = rank and rank.title or nil,
            track = rank and rank.track or nil, why = table.concat(basis, ", "), evidence = evidence,
            civilian = allowCiv and true or nil }
        if grade then
            projection.counts[grade] = projection.counts[grade] + 1
        else
            projection.pending = projection.pending + 1
        end
    end
    for _, o in ipairs(ncmCensus and ncmCensus.rows or {}) do
        if not (st and st.ncmMode == true and A.CorpsServeAs(o, st, A._rankRegistry) == "officer") then
            addRow(o, false, st ~= nil and st.ncmMode == true, st and st.ncm)
        end
    end
    if civRoster then
        for _, o in ipairs(civRoster) do
            if A.CorpsIsCivilian(o) and A.CorpsServeAs(o, st, A._rankRegistry) == "ncm" then
                local hasSaved = st and type(st.civNcm) == "table" and st.civNcm[o.token] ~= nil
                addRow(o, true, hasSaved, st and st.civNcm)
            end
        end
    end
    return projection
end

-- Prepare one saveable transition. Until the settings and notice delivery
-- are paired, the live store continues using the original officer rules.
function AI_Influence.CorpsNcmMigration(st, day, census)
    census = census or ncmCensus
    if type(st) ~= "table" or type(st.seat) ~= "table" or type(st.by) ~= "table" or type(st.log) ~= "table" then
        return nil, "the Officer Corps records are still being read"
    end
    local records = AI_Influence._honours
    if not census or census.missing ~= 0 or type(records) ~= "table" then
        return nil, "Fleet Personnel is waiting for the complete pilot census and service records"
    end
    local function copy(source)
        local out = {}
        for key, value in pairs(source) do out[key] = value end
        return out
    end
    local nextState = copy(st)
    nextState.seat, nextState.by, nextState.log = copy(st.seat), copy(st.by), copy(st.log)
    nextState.ncm = copy(type(st.ncm) == "table" and st.ncm or {})
    nextState.ncmMode = true

    -- Index every conversion before choosing even the first acting successor.
    local converted, regraded, clockReviewed = {}, {}, false
    local now = AI_Influence.GameSeconds and AI_Influence.GameSeconds() or nil
    for _, o in ipairs(census.rows) do
        local entry = nextState.ncm[o.token]
        if not entry then
            local evidence = AI_Influence.NcmConversionEvidence(o, records[o.token], now)
            nextState.ncm[o.token] = { grade = evidence.grade, day = day, clockReviewed = true }
            converted[#converted + 1] = { token = o.token, name = o.name, grade = evidence.grade }
        else
            local grade = ncmClockGrade(entry, records[o.token], now)
            if grade then
                local reviewed = copy(entry)
                reviewed.clockReviewed = true
                if grade > entry.grade then
                    reviewed.grade, reviewed.clockPreviousGrade = grade, entry.grade
                    regraded[#regraded + 1] = { pilot = o, before = entry.grade, grade = grade }
                end
                nextState.ncm[o.token], clockReviewed = reviewed, true
            end
        end
    end

    local vacancies, successions = {}, {}
    local layout = AI_Influence.CorpsLayout().byId
    for id, occ in pairs(nextState.seat) do
        if nextState.ncm[occ.t] then
            if not layout[id] then return nil, "Fleet Personnel cannot identify one of the affected billets" end
            vacancies[#vacancies + 1] = id
        end
    end
    -- A parent billet is a prefix of its descendants. Resolve it first so a
    -- successor is never announced at an intermediate billet on the way up.
    table.sort(vacancies)
    for _, id in ipairs(vacancies) do
        local result = AI_Influence.CorpsSucceed(nextState, id, day, "transferred to the non-commissioned ranks")
        successions[#successions + 1] = result
    end
    for _, result in ipairs(successions) do
        result.notice = AI_Influence.CorpsSuccessionText(nextState, result, nil, nil, nil, "conversion")
    end
    return { state = nextState, converted = converted, successions = successions, regraded = regraded,
        clockReviewed = clockReviewed }
end


-- The existing Corps table remains the owner while a mode write is pending.
-- If a posting or ordinary edit lands during the native write, prepare from
-- the newer live table and commit again before adopting the conversion.
local writeNcmMode, readNcmMode

local function finishNcmMode(change, ok, result)
    ncmModeChange = nil
    if not ok and change.queued and AI_Influence._corps == change.state then AI_Influence.CorpsSave() end
    if change.done then change.done(ok, result) end
end

local function confirmedNcmMode(change, saved)
    if AI_Influence._corps ~= change.state then finishNcmMode(change, false, "stale"); return end
    change.saved, change.unknown = saved, nil
    if change.dirty then
        readNcmMode(change)
        return
    end
    local card, status = AI_Influence.DecodeCard(saved.raw)
    local confirmed = type(card) == "table" and card.corps or nil
    if status ~= "ok" or type(confirmed) ~= "table" or confirmed.ncmTx ~= saved.tx or confirmed.ncmMode ~= saved.enabled then
        change.unknown, change.retryAt = saved, ncmNow() + 15
        log("NCM mode is saved; waiting to verify the confirmed Corps record")
        return
    end
    for key, value in pairs(confirmed) do change.state[key] = value end
    finishNcmMode(change, true, saved.enabled)
end

local function commissionEntryOf(st, tok)
    if type(st) ~= "table" or not tok then return nil end
    if type(st.ncm) == "table" and type(st.ncm[tok]) == "table" then return st.ncm[tok], "ncm" end
    if type(st.civNcm) == "table" and type(st.civNcm[tok]) == "table" then return st.civNcm[tok], "civNcm" end
    return nil
end

local function commissionPilotRow(tok)
    if not tok then return nil end
    if ncmCensus and type(ncmCensus.tokens) == "table" and ncmCensus.tokens[tok] then return ncmCensus.tokens[tok] end
    if AI_Influence.CorpsCivServeMode() == 2 then
        local r = corpsRowByToken(tok)
        if r and AI_Influence.CorpsIsCivilian(r) then return r end
    end
    return nil
end

local function commissionPlan(change)
    local A, st, id, tok = AI_Influence, change.state, change.commission, change.tok
    local app = st.commissionApps and st.commissionApps[id]
    local entry, bucket = commissionEntryOf(st, tok)
    local rank = A._rankRegistry and A._rankRegistry[tok]
    -- After a successful commit, an unrelated Corps edit can still need
    -- merging. Finish that confirmed transaction even if preferences changed.
    if not (type(app) == "table" and type(entry) == "table") or (not change.saved and
        (not A.CorpsCommissionGraduate(id, tok) or not rank or rank.commission ~= id or rank.r ~= "lieutenant"
        or rank.v ~= change.rankVersion or rank.a)) then return nil, "commission records changed" end
    local function copy(source)
        local result = {}
        for k, v in pairs(source or {}) do result[k] = v end
        return result
    end
    local draft, graduate, service = copy(st), copy(app), copy(entry)
    graduate.status, service.commissioned, service.commissionApp = "commissioned", true, id
    draft.commissionApps, draft.ncm, draft.ncmNotices = copy(st.commissionApps), copy(st.ncm), copy(st.ncmNotices)
    draft.commissioned = copy(st.commissioned)
    draft.commissioned[tok] = true
    draft.commissionApps[id] = graduate
    if bucket == "civNcm" then
        draft.civNcm = copy(st.civNcm)
        draft.civNcm[tok] = service
    else
        draft.ncm[tok] = service
    end
    draft.ncmNotices["commission:" .. id] = { title = "FLEET PERSONNEL - Commissioned from the ranks",
        body = change.name .. " graduated from the fleet school and is commissioned as a Lieutenant." }
    return { state = draft, converted = {}, successions = {}, regraded = {} }
end

local function meritCommissionPlan(change)
    local st = change.state
    if type(st) ~= "table" or st.ncmMode ~= true or (type(st.ncm) ~= "table" and type(st.civNcm) ~= "table") then
        return nil, "NCM mode is not active"
    end
    local function copy(source)
        local result = {}
        for k, v in pairs(source or {}) do result[k] = v end
        return result
    end
    local draft = copy(st)
    draft.ncm = copy(st.ncm)
    draft.commissioned = copy(st.commissioned)
    if type(st.civNcm) == "table" then draft.civNcm = copy(st.civNcm) end
    for tok, entry in pairs(draft.ncm) do
        if type(entry) == "table" then
            local e2 = copy(entry)
            if draft.commissioned[tok] == true then e2.commissioned = true end
            draft.ncm[tok] = e2
        end
    end
    if type(draft.civNcm) == "table" then
        for tok, entry in pairs(draft.civNcm) do
            if type(entry) == "table" then
                local e2 = copy(entry)
                if draft.commissioned[tok] == true then e2.commissioned = true end
                draft.civNcm[tok] = e2
            end
        end
    end
    draft.ncmMeritSync = nil
    return { state = draft, converted = {}, successions = {}, regraded = {} }
end

writeNcmMode = function(change, saved)
    local plan, why
    if change.commission then
        plan, why = commissionPlan(change)
    elseif change.meritCommission then
        plan, why = meritCommissionPlan(change)
    elseif change.enabled then
        plan, why = AI_Influence.CorpsNcmMigration(change.state, change.day, change.census)
    else
        local draft = {}
        for key, value in pairs(change.state) do draft[key] = value end
        draft.ncmMode, draft.ncm = false, draft.ncm or {}
        plan = { state = draft, converted = {}, successions = {}, regraded = {} }
    end
    if not plan then
        if change.saved then
            log("NCM mode is saved; waiting to commit newer Corps changes")
            change.retryAt = ncmNow() + 15
        else
            finishNcmMode(change, false, why)
        end
        return
    end
    if not change.commission and not change.meritCommission and saved.enabled == change.enabled and not change.saved and not change.queued
        and #plan.converted == 0 and #plan.successions == 0 and not plan.clockReviewed then
        finishNcmMode(change, true, change.enabled)
        return
    end
    if #plan.successions > 0 or #plan.regraded > 0 then
        local notices = {}
        for key, notice in pairs(plan.state.ncmNotices or {}) do notices[key] = notice end
        for _, result in ipairs(plan.successions) do
            local key = "ncm:" .. tostring(saved.tx + 1) .. ":" .. result.billet
            notices[key] = { title = "FLEET PERSONNEL - " .. AI_Influence.CorpsLayout().byId[result.billet].scope,
                body = result.notice }
        end
        for _, result in ipairs(plan.regraded) do
            local pilot = result.pilot
            local name = pilot.name and pilot.name ~= "" and pilot.name or ("The pilot of " .. pilot.id)
            local names = AI_Influence.NCM_RANK_NAMES
            local before = AI_Influence.NcmRankAt(result.before, nil, names).title
            local grade = AI_Influence.NcmRankAt(result.grade, nil, names).title
            local key = "ncm:" .. tostring(saved.tx + 1) .. ":clock:" .. pilot.token
            notices[key] = { title = "FLEET PERSONNEL - Service record corrected",
                body = name .. " is now " .. grade .. " (previously " .. before .. "). Fleet Personnel corrected the service time credited at transfer.",
                serviceClock = true }
        end
        plan.state.ncmNotices = notices
    end
    change.dirty = false
    local started, reason = AI_Influence.CorpsNcmCommit(saved, plan.state, function(ok, result, expected)
        if ok then
            confirmedNcmMode(change, result)
        elseif result == "unknown" then
            change.unknown, change.retryAt = expected, ncmNow() + 4
        elseif change.saved or (result == "stale" and not change.retried) then
            change.retried, change.retryAt = true, ncmNow() + 4
        else
            finishNcmMode(change, false, result)
        end
    end)
    if not started then
        if change.saved then change.retryAt = ncmNow() + 4
        else finishNcmMode(change, false, reason) end
    end
end

readNcmMode = function(change)
    if AI_Influence._corps ~= change.state then finishNcmMode(change, false, "stale"); return end
    change.retryAt = nil
    local started, reason = AI_Influence.CorpsNcmRead(function(ok, saved)
        if not ok then
            if change.saved or change.unknown then change.retryAt = ncmNow() + 15
            else finishNcmMode(change, false, saved) end
            return
        end
        local expected = change.unknown
        if expected and saved.tx == expected.tx and saved.raw == expected.raw and saved.enabled == expected.enabled then
            if AI_Influence.JournalAppend then pcall(AI_Influence.JournalAppend, TOKEN, saved.raw) end
            confirmedNcmMode(change, saved)
            return
        end
        local revision = change.saved and change.saved.tx or (tonumber(change.state.ncmTx) or 0)
        if saved.tx ~= revision or (change.saved and saved.raw ~= change.saved.raw) then
            if change.saved or expected then
                log("NCM mode readback does not match the pending revision")
                change.retryAt = ncmNow() + 15
            else
                finishNcmMode(change, false, "stale")
            end
            return
        end
        if not change.saved then
            if saved.enabled ~= (change.state.ncmMode == true) then
                finishNcmMode(change, false, "stale")
                return
            end
            if saved.raw ~= "" then
                local card, status = AI_Influence.DecodeCard(saved.raw)
                local stored = type(card) == "table" and card.corps or nil
                if status ~= "ok" or type(stored) ~= "table" or (tonumber(stored.ncmTx) or 0) ~= saved.tx
                    or (stored.ncmMode == true) ~= saved.enabled then
                    finishNcmMode(change, false, "unreadable")
                    return
                end
            end
        end
        change.unknown = nil
        writeNcmMode(change, saved)
    end)
    if not started then
        if change.saved or change.unknown or change.meritCommission then change.retryAt = ncmNow() + 4
        else finishNcmMode(change, false, reason) end
    end
end

-- Entry point for the paired Personnel setting. Startup and the read-only
-- projection do not call it. The caller can display the effective value
-- separately from a requested change that is still saving.
function AI_Influence.CorpsNcmSetMode(enabled, done)
    if type(enabled) ~= "boolean" then return false, "invalid" end
    if ncmModeChange then return false, "pending" end
    local state = AI_Influence._corps
    if type(state) ~= "table" or not AI_Influence.DecodeCard then return false, "unavailable" end
    if enabled and (not ncmCensus or ncmCensus.missing ~= 0 or type(AI_Influence._honours) ~= "table") then
        return false, "census pending"
    end
    local change = { state = state, enabled = enabled, done = done, census = ncmCensus,
        day = AI_Influence.GameDay and AI_Influence.GameDay() or 0 }
    ncmModeChange = change
    readNcmMode(change)
    return true
end

function AI_Influence.CorpsNcmModeStatus()
    local st = AI_Influence._corps
    return st and st.ncmMode == true or false, ncmModeChange ~= nil
end

-- The school owns course results. Its event is a wake-up, and the saved
-- result is also available if the course ended while Personnel was loading.
local schoolStatus = { graduated = "qualified", failed = "failed", withdrawn = "withdrawn" }
local function commissionCourseMatches(app, id, record)
    local seed = tostring(app.seed or "")
    return app.echelon == "lieutenant" and seed:match("^%-?%d+$") and app.tok == "npc" .. seed:gsub("%-", "m")
        and type(record) == "table" and record.app == id and record.tok == app.tok
        and tostring(record.seed) == seed and record.echelon == app.echelon
end

function AI_Influence.CorpsCommissionOnSchool(notice)
    local A = AI_Influence
    local id = type(notice) == "table" and notice.app
    local apps = A._corps and A._corps.commissionApps
    local application = type(id) == "string" and apps and apps[id]
    if type(application) ~= "table" or not A.SchoolOutcome or application.echelon ~= "lieutenant" then return false end
    local granted = application.status == "granted"
    if not granted and application.status ~= "training" then return false end
    -- A course can already be active or finished when Personnel reloads the grant.
    -- Only the school record can establish which transition took place.
    local result = A.SchoolOutcome(id)
    local record = result
    if result == nil and granted and A.SchoolCourseOf then record = A.SchoolCourseOf(application.tok) end
    if not commissionCourseMatches(application, id, record) then return false end
    if result == nil then
        application.status = "training"
    else
        local status, day = schoolStatus[result.outcome], tonumber(result.day)
        if not status or not day or day < 0 or day % 1 ~= 0 then return false end
        application.status, application.schoolDay = status, day
    end
    A.CorpsSave()
    return true
end

-- Dated applications are filed by the pilot and carry their CO's verdict.
-- Older saved grants use the grant identity and school readback below.
local function commissionEndorsed(app)
    if type(app.recommendedBy) ~= "string" or app.recommendedBy == "" or app.recommendedBy == app.tok then return false end
    if app.appliedAt == nil then return true end
    local v = app.review
    return type(v) == "table" and v.by == app.recommendedBy and v.supported == true
        and type(v.ship) == "string" and v.ship ~= "" and type(app.appliedAt) == "number"
        and type(v.at) == "number" and v.at >= app.appliedAt
        and type(v.chance) == "number" and v.chance % 1 == 0 and v.chance >= 25 and v.chance <= 75
        and type(v.roll) == "number" and v.roll % 1 == 0 and v.roll >= 1 and v.roll <= v.chance
end

-- The rank writer uses the original grant and the school's durable result.
-- An enlisted person's archived officer rank is never proof of a commission.
function AI_Influence.CorpsCommissionGraduate(id, tok)
    local A, st = AI_Influence, AI_Influence._corps
    if not A._tuneLoaded or A.CFR_ENABLED ~= true or type(id) ~= "string" or id == "" then return nil end
    local app = st and st.commissionApps and st.commissionApps[id]
    if type(app) ~= "table" or app.tok ~= tok or app.status ~= "qualified"
        or (app.grantedBy ~= "player" and app.grantedBy ~= "career_manager")
        or not commissionEndorsed(app) then return nil end
    local pilot = commissionPilotRow(tok)
    local entry = commissionEntryOf(st, tok)
    if not pilot or type(entry) ~= "table" or (tonumber(entry.grade) or 0) < 4
        or A.CorpsServiceClass(st, pilot) ~= "ncm" then return nil end
    local result = A.SchoolOutcome and A.SchoolOutcome(id)
    if not commissionCourseMatches(app, id, result) or result.outcome ~= "graduated"
        or tonumber(result.day) ~= app.schoolDay or type(app.schoolDay) ~= "number"
        or app.schoolDay < 0 or app.schoolDay % 1 ~= 0 then return nil end
    return pilot
end

-- The pilot decides whether to apply. This records their request only; a
-- superior's recommendation, the grant and a completed course come later.
local commissionInquiry
local function pendingApplication(app)
    return type(app) == "table" and type(app.tok) == "string" and app.status ~= "failed"
        and app.status ~= "withdrawn" and app.status ~= "declined" and app.status ~= "commissioned"
end

local function commissionCandidate(st, pilot, minGrade)
    local A = AI_Influence
    local row = commissionPilotRow(pilot.token)
    local e = commissionEntryOf(st, pilot.token)
    if not row or row.id ~= pilot.id or tostring(pilot.seed or "") == ""
        or pilot.token ~= "npc" .. tostring(pilot.seed):gsub("%-", "m") or type(e) ~= "table" or type(e.grade) ~= "number" or e.grade % 1 ~= 0
        or e.grade < minGrade or e.grade > 9 or A.CorpsServiceClass(st, row) ~= "ncm" then return end
    return e, row
end

local CORPS_COMM_CHOICES = { apply = true, stay = true }
local CORPS_COMM_SYN = { enlist = "apply", volunteer = "apply", remain = "stay", decline = "stay" }
function AI_Influence.CorpsCommissionParse(raw)
    local answer = (AI_Influence.DecodeJsonLoose and AI_Influence.DecodeJsonLoose(raw))
        or (AI_Influence.DecodeJsonObject and AI_Influence.DecodeJsonObject(raw)) or nil
    if type(answer) ~= "table" then return nil end
    local choice = AI_Influence.NormalizeChoice and AI_Influence.NormalizeChoice(answer.choice, CORPS_COMM_CHOICES, CORPS_COMM_SYN)
        or ((answer.choice == "apply" or answer.choice == "stay") and answer.choice or nil)
    if choice ~= "apply" and choice ~= "stay" then return nil end
    if type(answer.reason) ~= "string" or not answer.reason:find("%S") then return nil end
    local reason = answer.reason:gsub("[%c]+", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", ""):sub(1, 300)
    if reason == "" then return nil end
    return { choice = choice, reason = reason }
end

local function considerCommission()
    local A, st = AI_Influence, AI_Influence._corps
    local minGrade = A.CFR_GRADE
    if A.CFR_ENABLED ~= true or A._tuneLoaded ~= true or (minGrade ~= 4 and minGrade ~= 5 and minGrade ~= 6)
        or not st or ncmModeChange or (not ncmCensus and A.CorpsCivServeMode() ~= 2) or not A.CareerCfg or A.CareerCfg(st) == "off"
        or not (A.LoadCard and A.DndTraits and A.StratRoll and A.LlmAllow and A.LlmRelease and A.SendDirect and A.DecodeJsonObject)
        or not A.CAREER_CFG then return end
    local now = A.GameSeconds and A.GameSeconds()
    if not now or now < (st.commissionNext or 0) or (commissionInquiry and ncmNow() < commissionInquiry.expires) then return end
    local active = {}
    for _, app in pairs(st.commissionApps or {}) do
        if pendingApplication(app) then active[app.tok] = true end
    end
    local who, oldest
    for _, pilot in ipairs(A._corpsOfficers or {}) do
        local entry = commissionCandidate(st, pilot, minGrade)
        local last = entry and tonumber(entry.commissionConsidered)
        if entry and not active[pilot.token] and (not last or now >= last + A.CAREER_CFG.supCool)
            and (not who or (last or -1) < oldest or ((last or -1) == oldest and pilot.token < who.token)) then
            who, oldest = pilot, last or -1
        end
    end
    if not who then return end
    local inquiry = { expires = ncmNow() + 300 }
    commissionInquiry = inquiry
    local function current()
        if commissionInquiry ~= inquiry or ncmNow() >= inquiry.expires or A._corps ~= st or A._tuneLoaded ~= true or A.CFR_ENABLED ~= true
            or A.CFR_GRADE ~= minGrade or ncmModeChange or A.CareerCfg(st) == "off" then return end
        for _, tracked in ipairs(A._corpsOfficers or {}) do
            if tracked.token == who.token and tracked.id == who.id then return commissionCandidate(st, tracked, minGrade) end
        end
    end
    A.LoadCard(who.token, function(card, _, status)
        local entry, pilot = current()
        if not entry or (status ~= "ok" and status ~= "empty") then
            if commissionInquiry == inquiry then commissionInquiry = nil end
            return
        end
        local traits = A.DndTraits(type(card) == "table" and card or {}, who.token, "player")
        local ambition = tonumber(traits and traits.greed)
        if not ambition or ambition < 0 or ambition > 10 then commissionInquiry = nil; return end
        -- Use the careers cadence for the fleet and the existing review rest for each pilot.
        -- A held service request never counts as the pilot declining to apply.
        st.commissionNext = now + A.CAREER_CFG.gap
        local ticket = A.LlmAllow("careers", { what = who.token, max_tokens = 160 })
        if not ticket or ticket.held then commissionInquiry = nil; return end
        local grade = entry.grade
        local pressure = math.min(95, 5 * (grade + ambition))
        if not A.StratRoll(pressure, math.random(1, 100)) then
            A.LlmRelease(ticket)
            entry.commissionConsidered = now
            commissionInquiry = nil
            A.CorpsSave()
            return
        end
        local proof = A.NcmConversionEvidence(pilot, A._honours and A._honours[who.token], now, A.CorpsCivServeMode() == 2) or {}
        local rank = A.NcmRankAt and A.NcmRankAt(grade, entry.track, A.NCM_RANK_NAMES)
        local disposition = ambition >= 7 and "ambitious" or (ambition <= 3 and "modest" or "measured about advancement")
        local facts = { "You are " .. who.name .. ", serving aboard " .. who.ship .. ".",
            "You hold the enlisted grade of " .. (rank and rank.title or tostring(grade)) .. ". You are " .. disposition .. "." }
        if proof.engagements then facts[#facts+1] = "Recorded engagements: " .. proof.engagements .. "." end
        if proof.serviceDays then facts[#facts+1] = "Recorded service days: " .. math.floor(proof.serviceDays) .. "." end
        facts[#facts+1] = "Do you personally want to apply to become a commissioned officer, or stay in the ranks? Consider your record and present duty. Applying asks for a review. Use apply or stay for choice. Return a JSON object with choice and reason, one sentence in your own voice."
        local sent = pcall(A.SendDirect, {{ role = "system", content = table.concat(facts, " ") }},
            { bg = true, cat = "careers", ticket = ticket, max_tokens = 160, response_format = {type = "json_object"} },
            function(ok, raw, _, err)
                local held = A.LlmHeld and A.LlmHeld(err)
                local live = current()
                if commissionInquiry == inquiry then commissionInquiry = nil end
                if held or not ok or not live or live.grade ~= grade then return end
                local answer = A.CorpsCommissionParse(raw)
                if not answer then return end
                if answer.choice == "apply" then
                    st.commissionApps = st.commissionApps or {}
                    for _, app in pairs(st.commissionApps) do
                        if pendingApplication(app) and app.tok == who.token then return end
                    end
                    local id = who.token .. ":" .. tostring(math.floor(now))
                    if st.commissionApps[id] then return end
                    st.commissionApps[id] = { tok = who.token, seed = who.seed, echelon = "lieutenant", status = "applied",
                        grade = live.grade, appliedAt = now, reason = answer.reason:sub(1, 300) }
                end
                live.commissionConsidered = now
                A.CorpsSave()
            end)
        if not sent and commissionInquiry == inquiry then
            commissionInquiry = nil
            if A.LlmRelease then A.LlmRelease(ticket) end
        end
    end)
end

-- Enlisted pilots hold no officer billet. Follow the engine's commander
-- ship IDs to the first commissioned captain, including through an NCO's wing.
local function commissionReviewRoster()
    local A = AI_Influence
    local pilots, ships, tracked = {}, {}, {}
    for _, o in ipairs(A._corpsOfficers or {}) do tracked[o.token] = true end
    for _, o in ipairs(A._corpsOfficersAll or {}) do
        if o.id and o.id ~= "" and o.token then
            if ships[o.id] ~= nil then ships[o.id] = false else ships[o.id] = o end
            if pilots[o.token] ~= nil then pilots[o.token] = false else pilots[o.token] = o end
        end
    end
    return pilots, ships, tracked
end

local function commissionCommand(st, app, minimum, pilots, ships, tracked)
    local A, pilot = AI_Influence, pilots[app.tok]
    if not pilot or not tracked[app.tok] or ships[pilot.id] ~= pilot or app.echelon ~= "lieutenant" or app.seed ~= pilot.seed
        or not commissionCandidate(st, pilot, minimum) then return end
    local seen, ship = { [pilot.id] = true }, pilot.vcmd
    while ship and not seen[ship] do
        seen[ship] = true
        local co = ships[ship]
        if not co or not co.nativeClass or pilots[co.token] ~= co then return end
        local service = A.CorpsServiceClass(st, co)
        if service == "officer" then
            if not tracked[co.token] or A.PersonnelBarred(pilot.token, "promote") or A.PersonnelBarred(co.token, "post") then return end
            return co, pilot
        end
        if service ~= "ncm" then return end
        ship = co.vcmd
    end
end

-- A signed recommendation is historical. The applicant's identity, service,
-- grade and the grantor's authority are checked again when the decision is made.
function AI_Influence.CorpsCommissionRequests(manager, onlyId)
    local A, st = AI_Influence, AI_Influence._corps
    local minimum = A.CFR_GRADE
    local rows = {}
    if A._tuneLoaded ~= true or A.CFR_ENABLED ~= true or ncmModeChange or (not ncmCensus and A.CorpsCivServeMode() ~= 2)
        or not st or type(st.commissionApps) ~= "table" or not A.PersonnelBarred or not A.CareerCfg
        or A.CareerCfg(st) == "off" or (minimum ~= 4 and minimum ~= 5 and minimum ~= 6) then return rows end
    if manager ~= nil then
        if A.CFR_GRANT ~= "career_manager" or not A.CareerOfficeHolder or A.CareerOfficeHolder() ~= manager then return rows end
    elseif A.CFR_GRANT ~= "player" then return rows end
    local pilots, ships, tracked = commissionReviewRoster()
    local function add(id, app)
        if type(id) ~= "string" or type(app) ~= "table" or app.status ~= "recommended"
            or app.echelon ~= "lieutenant" or type(app.appliedAt) ~= "number" or not commissionEndorsed(app) then return end
        local p = pilots[app.tok]
        if not p or not tracked[app.tok] or p.token == manager or p.seed ~= app.seed or ships[p.id] ~= p
            or not commissionCandidate(st, p, minimum) or A.PersonnelBarred(p.token, "promote", { read = true }) then return end
        rows[#rows+1] = { id = id, tok = p.token, name = p.name, reviewer = app.review.name or app.review.by,
            appliedAt = app.appliedAt, reason = type(app.reason) == "string" and app.reason or nil, serviceDays = app.review.serviceDays }
    end
    if onlyId then add(onlyId, st.commissionApps[onlyId])
    else
        for id, app in pairs(st.commissionApps) do add(id, app) end
        table.sort(rows, function(a, b) return a.appliedAt < b.appliedAt or (a.appliedAt == b.appliedAt and a.id < b.id) end)
    end
    return rows
end

function AI_Influence.CorpsCommissionDecide(id, approve, manager, reason)
    local A, st = AI_Influence, AI_Influence._corps
    if type(id) ~= "string" or type(approve) ~= "boolean" then return false end
    local row = A.CorpsCommissionRequests(manager, id)[1]
    local now = row and A.GameSeconds and A.GameSeconds()
    if type(now) ~= "number" then return false end
    local app = st.commissionApps[id]
    if now < app.review.at then return false end
    app.decidedBy, app.decidedAt = manager or "player", now
    app.decisionReason = type(reason) == "string" and reason:sub(1, 300) or nil
    if approve then
        app.status, app.grantedBy = "granted", manager and "career_manager" or "player"
    else
        app.status = "declined"
        local entry = commissionEntryOf(st, row.tok)
        if entry then entry.commissionConsidered = now end
    end
    A.CorpsSave()
    return true
end

local commissionReview
-- A delayed or unreadable officer card must not monopolize later reviews.
local commissionAttempts = setmetatable({}, { __mode = "k" })
local function reviewCommission()
    local A, st = AI_Influence, AI_Influence._corps
    local minimum = A.CFR_GRADE
    if A.CFR_ENABLED ~= true or A._tuneLoaded ~= true or (minimum ~= 4 and minimum ~= 5 and minimum ~= 6)
        or ncmModeChange or not st or not st.commissionApps or (not ncmCensus and A.CorpsCivServeMode() ~= 2) or not A.LoadCard
        or not A.CareerCfg or A.CareerCfg(st) == "off" or not A.CareerReviewChance or not A.PersonnelBarred
        or not A.DndTraits or not A.StratRoll or type(A._honours) ~= "table" then return end
    if commissionReview and ncmNow() < commissionReview.expires then return end
    local now = A.GameSeconds and A.GameSeconds()
    if not now then return end
    local byToken, byShip, tracked, selected, appId, reviewer, pilot, oldestAttempt
    for id, app in pairs(st.commissionApps) do
        if type(id) == "string" and type(app) == "table" and app.status == "applied" and type(app.appliedAt) == "number"
            and ncmServiceDays(A._honours[app.tok], now) ~= nil then
            local attempted = commissionAttempts[app] or -1
            if not byToken then byToken, byShip, tracked = commissionReviewRoster() end
            local co, candidate = commissionCommand(st, app, minimum, byToken, byShip, tracked)
            if co and (not selected or attempted < oldestAttempt or (attempted == oldestAttempt and
                (app.appliedAt < selected.appliedAt or (app.appliedAt == selected.appliedAt and id < appId)))) then
                selected, appId, reviewer, pilot, oldestAttempt = app, id, co, candidate, attempted
            end
        end
    end
    if not selected then return end
    local query = { expires = ncmNow() + 30 }
    commissionReview, commissionAttempts[selected] = query, now
    A.LoadCard(reviewer.token, function(card, _, status)
        if commissionReview ~= query then return end
        commissionReview = nil
        if ncmNow() >= query.expires or (status ~= "ok" and status ~= "empty") or A._corps ~= st or ncmModeChange
            or A._tuneLoaded ~= true or A.CFR_ENABLED ~= true or A.CFR_GRADE ~= minimum or A.CareerCfg(st) == "off"
            or type(A._honours) ~= "table" or not st.commissionApps or st.commissionApps[appId] ~= selected
            or selected.status ~= "applied" then return end
        local tokens, ships, currentTracked = commissionReviewRoster()
        local co, candidate = commissionCommand(st, selected, minimum, tokens, ships, currentTracked)
        if not co or co.token ~= reviewer.token or co.id ~= reviewer.id or candidate.token ~= pilot.token
            or candidate.id ~= pilot.id then return end
        card = type(card) == "table" and card or {}
        A.DndTraits(card, co.token, "player")
        local served = ncmServiceDays(A._honours[candidate.token], now)
        if not served then return end
        local chance = A.CareerReviewChance(served, card)
        local roll = math.random(1, 100)
        local supported = A.StratRoll(chance, roll)
        selected.review = { by = co.token, name = co.name, ship = co.id, at = now, chance = chance, roll = roll,
            serviceDays = served, supported = supported }
        selected.status = supported and "recommended" or "declined"
        if supported then selected.recommendedBy = co.token
        else
            local entry = commissionEntryOf(st, candidate.token)
            if entry then entry.commissionConsidered = now end
        end
        A.CorpsSave()
    end)
end

local nextSchoolRead = 0
local function pollCommissionCourses()
    local A = AI_Influence
    local apps = A._corps and A._corps.commissionApps
    if not apps or not A.SchoolOutcome then return end
    local now = ncmNow()
    if now < nextSchoolRead then return end
    nextSchoolRead = now + 15
    for id, application in pairs(apps) do
        if type(application) == "table" and (application.status == "training" or application.status == "granted") then
            A.CorpsCommissionOnSchool({ app = id })
        elseif type(application) == "table" and application.status == "qualified" and A.RankSet then
            local pilot = A.CorpsCommissionGraduate(id, application.tok)
            if pilot then
                local entry = A._rankRegistry and A._rankRegistry[pilot.token]
                if not entry or entry.commission ~= id then
                    A.RankSet({ tok = pilot.token, name = pilot.name, to = "lieutenant", kind = "commission",
                        application = id, decision = "commission:" .. id, v0 = entry and entry.v or 0 })
                elseif A.RankReadCommission and not ncmModeChange then
                    local st, tok, name, appId = A._corps, pilot.token, pilot.name, id
                    A.RankReadCommission(tok, appId, function(version)
                        if A._corps ~= st or ncmModeChange or not A.CorpsCommissionGraduate(appId, tok) then return end
                        local change = { state = st, enabled = st.ncmMode == true,
                            commission = appId, tok = tok, name = name ~= "" and name or "The pilot", rankVersion = version }
                        ncmModeChange = change
                        readNcmMode(change)
                    end)
                end
            end
        end
    end
end



local ncmSettingsRows, ncmSettingsPresent
local ncmPolicyCensus, ncmPolicyState
local ncmPolicyAt = 0
local function pollNcmPolicy()
    local A = AI_Influence
    if not A._tuneLoaded or ncmModeChange or ncmRequest or A.NCM_CREW_MODE == nil then return end
    -- The existing hub exports its resolved native rows. The default may
    -- act only when the player can see and change both Personnel choices.
    local hub = rawget(_G, "AIC_Hub_Menu")
    local rows = hub and hub.TUNE_ROWS
    if type(rows) ~= "table" then return end
    if rows ~= ncmSettingsRows then
        local crew, names
        for _, row in ipairs(rows) do
            if row[2] == "MILITARY" and row[3] == "PERSONNEL" then
                if row[1] == "m_ncmCrew" then crew = true end
                if row[1] == "m_ncmNames" then names = true end
            end
        end
        ncmSettingsRows, ncmSettingsPresent = rows, crew and names
    end
    if not ncmSettingsPresent then return end
    local st = A._corps
    if not st then return end
    local enabled = A.NCM_CREW_MODE == 1
    if enabled and (not ncmCensus or ncmCensus.missing ~= 0 or type(A._honours) ~= "table") then return end
    local needed = enabled ~= (st.ncmMode == true)
    if enabled and not needed then
        if st == ncmPolicyState and ncmCensus == ncmPolicyCensus then return end
        local now = A.GameSeconds and A.GameSeconds() or nil
        for _, row in ipairs(ncmCensus.rows) do
            local entry = st.ncm and st.ncm[row.token]
            if not entry or ncmClockGrade(entry, A._honours[row.token], now) then
                needed = true
                break
            end
        end
        if not needed then ncmPolicyState, ncmPolicyCensus = st, ncmCensus end
    end
    local now = ncmNow()
    if needed and now >= ncmPolicyAt then
        ncmPolicyAt = now + 5
        local census = ncmCensus
        A.CorpsNcmSetMode(enabled, function(ok)
            if ok and enabled then ncmPolicyState, ncmPolicyCensus = st, census end
        end)
    end
end

local ncmNoticeWork
local NCM_NOTICE_SENDER = "Fleet Personnel"
local function currentNcmNotice(work)
    local st = AI_Influence._corps
    return st and st.ncmNotices and st.ncmNotices[work.key] == work.notice
end

local function finishNcmNoticeVoice(work, title, body, voiced)
    if not currentNcmNotice(work) or work.notice.finalBody then return end
    local notice = work.notice
    -- The exact official outcome is required. Voice can add the sender's
    -- reaction, but it must carry the decision the Corps actually saved.
    local usable = voiced and work.speaker and type(title) == "string" and title ~= ""
        and type(body) == "string" and body:sub(1, #notice.body) == notice.body
    local clean = AI_Influence.Utf8Clean
    notice.finalTitle = usable and not notice.serviceClock and title or notice.title
    notice.finalBody = usable and body or notice.body
    notice.finalSender = usable and work.speaker.name or NCM_NOTICE_SENDER
    if clean then
        notice.finalTitle, notice.finalBody, notice.finalSender =
            clean(notice.finalTitle), clean(notice.finalBody), clean(notice.finalSender)
    end
    AI_Influence.CorpsSave()
end

local function pollNcmNotice()
    local A = AI_Influence
    if not A._tuneLoaded or ncmModeChange or ncmRequest or not (AddUITriggeredEvent and A.DecodeCard) then return end
    local st = A._corps
    local notices = st and st.ncmNotices
    if not notices then return end
    if ncmNoticeWork and not currentNcmNotice(ncmNoticeWork) then ncmNoticeWork = nil end
    if not ncmNoticeWork then
        local key, notice, revision
        for candidate, entry in pairs(notices) do
            local tx = type(candidate) == "string" and (tonumber(candidate:match("^ncm:(%d+):")) or (candidate:find("^commission:", 1) and math.huge))
            if tx and (not revision or tx < revision or (tx == revision and candidate < key)) then
                key, notice, revision = candidate, entry, tx
            end
        end
        if not key then return end
        ncmNoticeWork = { key = key, notice = notice, nextAttempt = 0 }
    end
    local work = ncmNoticeWork
    local now = ncmNow()
    if not work.notice.finalBody then
        if work.voiceDeadline then
            if now >= work.voiceDeadline then finishNcmNoticeVoice(work) end
            return
        end
        work.voiceDeadline = now + ((A.VOICE_K and tonumber(A.VOICE_K.wait)) or 90) + 5
        work.speaker = A.VoiceSeniorOfficer and A.VoiceSeniorOfficer()
        if A.Voice and work.speaker then
            local function completeVoice(title, body, voiced)
                finishNcmNoticeVoice(work, title, body, voiced)
            end
            local ok, started = pcall(A.Voice, {
                family = "personnel", sink = "comms", key = work.key,
                speaker = work.speaker, sender = work.speaker.name, priority = "normal",
                facts = { work.notice.body }, record = work.notice.body,
                brief = work.notice.serviceClock and "Start with the exact service record correction."
                    or "Start with the exact posting notice. Then say what this handover means for you.",
                plain = { title = work.notice.title, body = work.notice.body },
                deliver = completeVoice,
            })
            if ok and started then return end
        end
        finishNcmNoticeVoice(work)
        return
    end
    if now < work.nextAttempt then return end
    work.nextAttempt = now + 5
    if work.verified then
        work.sent = true
        pcall(AddUITriggeredEvent, "ai_influence", "comms_incoming", {
            title = work.notice.finalTitle, body = work.notice.finalBody,
            sender = work.notice.finalSender or NCM_NOTICE_SENDER,
            priority = "normal", cmdid = "", ckey = work.key, once = 1,
        })
        return
    end
    -- Only send an immutable payload after its actual save has been read
    -- back. The native inbox can then repeat the receipt after a reload.
    A.CorpsNcmRead(function(ok, saved)
        if not ok or ncmModeChange or not currentNcmNotice(work) or saved.tx ~= st.ncmTx then return end
        local card, status = A.DecodeCard(saved.raw)
        if status ~= "ok" or type(card) ~= "table" or type(card.corps) ~= "table" then return end
        local stored = card.corps.ncmNotices and card.corps.ncmNotices[work.key]
        if stored and stored.finalTitle == work.notice.finalTitle and stored.finalBody == work.notice.finalBody
            and stored.finalSender == work.notice.finalSender then
            work.verified = true
            work.nextAttempt = 0
        else
            A.CorpsSave()
        end
    end)
end

local function ncmNoticeDelivered(_, wire)
    local work = ncmNoticeWork
    if not work or not work.sent or wire ~= "key=" .. work.key or not currentNcmNotice(work) then return end
    AI_Influence._corps.ncmNotices[work.key] = nil
    ncmNoticeWork = nil
    AI_Influence.CorpsSave()
end
if RegisterEvent then RegisterEvent("AIChat.comms_delivered", ncmNoticeDelivered) end

-- pure: an officer's rank for postings - the rank the player GRANTED (the registry), else the rank his command already
-- implies (RankOf's own rule: the smallest rank whose ships cover the fleet he leads), marked as such
local SHIPS = { lieutenant = 0, lieutenant_commander = 2, commander = 5, captain = 12, commodore = 24, rear_admiral = 40, admiral = 64 }
function AI_Influence.CorpsRankOf(o, registry)
    if o and AI_Influence.CorpsServeAs then
        local serve = AI_Influence.CorpsServeAs(o, AI_Influence._corps, registry or AI_Influence._rankRegistry)
        if serve == "civilian" then return nil, "civilian" end
        if serve == "ncm" and AI_Influence.CorpsIsCivilian and AI_Influence.CorpsIsCivilian(o) then return nil, "ncm" end
    end
    local e = registry and o and registry[o.token]
    if e and AI_Influence.RankEntryUsable and not AI_Influence.RankEntryUsable(e) then e = nil end   -- SPEC-AUTH-01 s16 m_rankOnce OFF
    if e and RN[tostring(e.r)] then return tostring(e.r), "granted", e.a and (e.q or "the regulations") or nil end   -- #688 acting
    -- #886/#887 S1 (Personnel Core v2 4.3, RF1): ONE count with the chat - the whole tree under his ship (the census's force, from
    -- allsubordinates), so an officer leading a nested fleet holds the same rank by command here as in his own conversation
    local subs = tonumber(o and o.subs) or 0
    if o and type(o.force) == "table" then
        subs = (tonumber(o.force.s) or 0) + (tonumber(o.force.m) or 0) + (tonumber(o.force.l) or 0) + (tonumber(o.force.xl) or 0)
    end
    if o and AI_Influence.RankCommandScope then
        local commissioned, _, scoped = AI_Influence.RankCommandScope(nil, o)
        if scoped then subs = commissioned or 0 end
    end
    if subs > 0 then
        for _, k in ipairs(ORDER) do if SHIPS[k] >= subs then return k, "by command" end end
        return "admiral", "by command"
    end
    return "lieutenant", "by command"
end
-- pure: the candidates for one billet - eligible (permanent), then acting-only. Over-ranked and two-below never appear
-- (spec: "over-ranked officers never appear for junior permanent billets").
-- CLAUDE 756 CORPS-DOWN-1 (live 755: the acting Flotilla commodore was listed - and recommended - for an Element seat two levels
-- below, "Would move up from Flotilla 1"): an officer whose seat is ABOVE this one is no candidate for it; row.move says "up"
-- (from a deeper seat) or "across" (from a seat at the same depth)
local function corpsDepth(L, bid)
    local d, b = 0, L.byId[bid]
    while b and b.parent and d < 16 do d = d + 1; b = L.byId[b.parent] end
    return b and d or nil
end
function AI_Influence.CorpsSeatDepth(bid)   -- 757: the same depth for the review sweep (aic_appoint.lua AppointPickStale)
    local L = AI_Influence.CorpsLayout and AI_Influence.CorpsLayout()
    return L and corpsDepth(L, bid) or nil
end
function AI_Influence.CorpsCandidates(st, id, officers, registry)
    local perm, acting = {}, {}
    local L = AI_Influence.CorpsLayout and AI_Influence.CorpsLayout()
    local want = L and corpsDepth(L, id)
    for _, o in ipairs(officers or {}) do
      if AI_Influence.CorpsServeAs(o, st, registry or AI_Influence._rankRegistry) == "officer" then
        local rk, how = AI_Influence.CorpsRankOf(o, registry)
        local ok, why = AI_Influence.CorpsEligibleO(st, id, o, rk, false, { read = true })   -- #886/#887 S1 a barred officer is no candidate
        local cur = st.by and st.by[o.token]
        local row = { o = o, rank = rk, how = how, title = TITLE[rk], current = cur }
        local have = (cur and want) and corpsDepth(L, cur) or nil
        if have then row.move = (have > want) and "up" or ((have == want) and "across" or "down") end
        if row.move == "down" then
            -- 756: never offered a seat below his own
        elseif cur == id then
            -- the incumbent is not a candidate for his own billet
        elseif ok then
            perm[#perm + 1] = row
        else
            local okA = AI_Influence.CorpsEligibleO(st, id, o, rk, true, { read = true })
            if okA and why:find("acting", 1, true) then row.acting = true; acting[#acting + 1] = row end
        end
      end
    end
    local function byService(a, b) return (a.o.subs or 0) > (b.o.subs or 0) end
    table.sort(perm, byService); table.sort(acting, byService)
    for _, r in ipairs(acting) do perm[#perm + 1] = r end
    return perm
end
function AI_Influence.CorpsTitle(rank) return TITLE[tostring(rank or "")] end

-- ---------------------------------------------------------------- #740 THE OFFICER NAMES HIS SHIP (Ken 2026-10-24: "when an
-- officer is promoted and assigned to a post ... they should be prompted what they want to name their ship, and their
-- subordinates get call signs ... right now I see a ship that's just called H ... a bunch of ships with the same name ...
-- that officer is forever known as the captain of that ship"). On a posting or a promotion the officer is asked, in his
-- own voice, to name his ship - and, if he commands others, his call sign; his subordinates take it, numbered. Only a ship
-- whose name is the factory default, shared with another of the player's ships, or one or two characters (an unfinished
-- name, like "H") is offered - a name the player gave, that is his alone, is never touched. Once per officer per ship.
-- pure: does this ship's name invite a proper one? -> true, reason
function AI_Influence.ShipNameWanted(o, roster)
    if type(o) ~= "table" then return false end
    local nm = tostring(o.ship or "")
    if o.factory then return true, "it still carries its factory name" end
    if #nm <= 2 then return true, "it has no proper name yet" end
    for _, x in ipairs(roster or {}) do
        if x ~= o and x.id ~= o.id and tostring(x.ship or "") == nm then return true, "another ship of the fleet has the same name" end
    end
    return false
end
-- #775 (Ken, live: "three different ships being named the Elysium") a name already carried in the fleet - or chosen this
-- session and not yet on the roster - is TAKEN. The officer is told them; a taken answer is refused (asked once more,
-- then left). pure: the taken names, lower-cased -> set, list (for the prompt)
function AI_Influence.ShipNamesTaken(roster, snap, extra, exceptId)
    local set, list = {}, {}
    local function add(nm)
        nm = tostring(nm or ""):gsub("^%s+", ""):gsub("%s+$", "")
        local k = nm:lower()
        if #nm > 2 and not set[k] then set[k] = true; list[#list + 1] = nm end
    end
    for _, x in ipairs(roster or {}) do if x.id ~= exceptId then add(x.ship) end end
    for _, x in ipairs((snap and snap.officers) or {}) do if x.id ~= exceptId then add(x.name) end end
    for _, x in ipairs((snap and snap.ships) or {}) do if x.id ~= exceptId then add(x.name) end end
    for _, nm in ipairs(extra or {}) do add(nm) end
    return set, list
end
-- pure: of the officers whose ships share one name, the one who keeps it - the senior (rank, then roster order)
function AI_Influence.ShipNameKeeper(roster, nm, rankN)
    local best, bestR
    for _, x in ipairs(roster or {}) do
        if tostring(x.ship or "") == nm then
            local r = (rankN and rankN(x)) or 0
            if not best or r > bestR then best, bestR = x, r end
        end
    end
    return best
end
-- pure: the question, in his voice
function AI_Influence.ShipNamingPrompt(o, why, title, persona, reason, taken)
    local commands = (tonumber(o.subs) or 0) > 0
    return "You are " .. tostring(title or "an officer") .. " " .. tostring(o.name) .. " of the Commander's fleet, just " .. tostring(why or "given a command")
        .. ". You captain a " .. tostring(o.cls or "") .. "-class ship called \"" .. tostring(o.ship) .. "\" (" .. tostring(o.id) .. "), and "
        .. tostring(reason or "it has no proper name") .. "."
        .. ((persona and persona ~= "") and (" Who you are: " .. tostring(persona):sub(1, 300) .. ".") or "")
        .. " Choose the name your ship will carry for as long as you command it - a real ship's name, in your own taste, 2 to 30 characters,"
        .. " not a description and not your own name. It must belong to THIS galaxy (the X4 universe: Argon, Teladi, Paranid, Split,"
        .. " Boron, Terran...) - no Earth navy prefixes (USS, HMS) and no names from films, books or other games."
        .. ((type(taken) == "table" and #taken > 0) and (" These names are already carried in the fleet and may NOT be used: "
            .. table.concat(taken, ", ", 1, math.min(#taken, 40)) .. ".") or "")
        .. (commands and (" You command " .. o.subs .. " other ship(s): also choose a call sign for your command (one or two words); your"
            .. " ships will carry it, numbered.") or "")
        .. " Answer ONLY with JSON: {\"ship_name\":\"...\"" .. (commands and ",\"callsign\":\"...\"" or "") .. ",\"why\":\"one short sentence, in your voice\"}"
end
-- pure: his answer -> name, callsign, why (nil name = no usable answer)
function AI_Influence.ShipNamingParse(reply)
    local t = tostring(reply or "")
    local dec = (AI_Influence.DecodeJsonLoose and AI_Influence.DecodeJsonLoose(t))
        or (AI_Influence.DecodeJsonObject and AI_Influence.DecodeJsonObject(t)) or nil
    if type(dec) ~= "table" then dec = nil end
    local rawNm = (dec and type(dec.ship_name) == "string") and dec.ship_name or t:match('"ship_name"%s*:%s*"([^"]*)"')
    local rawCs = (dec and type(dec.callsign) == "string") and dec.callsign or t:match('"callsign"%s*:%s*"([^"]*)"')
    local rawWhy = (dec and type(dec.why) == "string") and dec.why or (t:match('"why"%s*:%s*"([^"]*)"') or "")
    local nm = AI_Influence.CleanShipName and AI_Influence.CleanShipName(rawNm) or nil
    local cs = AI_Influence.CleanShipName and AI_Influence.CleanShipName(rawCs) or nil
    -- #740b live: the first officer asked chose "USS Enterprise". Earth navy prefixes are stripped (the floor); the prompt asks
    -- for this galaxy's names. A name that is nothing but a prefix is no name.
    local function unprefix(x)
        if not x then return nil end
        x = x:gsub("^[UuHhIiRr][SsMm][SsCcAaVv]%s+", ""):gsub("^[Uu]%.?[Ss]%.?[Ss]%.?%s+", "")
        return AI_Influence.CleanShipName and AI_Influence.CleanShipName(x) or x
    end
    nm, cs = unprefix(nm), unprefix(cs)
    if nm and #nm > 30 then nm = nil end
    if cs and #cs > 24 then cs = nil end
    return nm, cs, tostring(rawWhy):sub(1, 160)
end
AI_Influence._shipNaming = AI_Influence._shipNaming or {}
-- live: posting (CorpsPost) or promotion (aic_rank) -> ask him, rename through the order pipeline (receipt, readback)
function AI_Influence.ShipNamingAsk(token, why)
    if not token or AI_Influence._shipNaming[token] or not AI_Influence.SendDirect then return end
    if AI_Influence.TRACK_CFG and AI_Influence.TRACK_CFG.player == false then return end
    local o
    for _, x in ipairs(AI_Influence._corpsOfficers or {}) do if x.token == token then o = x end end
    if not o or tostring(o.id or "") == "" then return end
    if AI_Influence.CorpsOutsideNavy and AI_Influence.CorpsOutsideNavy(o) then return end
    local want, reason = AI_Influence.ShipNameWanted(o, AI_Influence._corpsOfficers)
    if not want then return end
    -- #775 the whole fleet's names (subordinates too) come from the tracker snapshot: without one, ask for it and name later
    if type(AI_Influence._tracker) ~= "table" then
        if AI_Influence.TrackerRequest then pcall(AI_Influence.TrackerRequest) end
        log("SHIP NAMING " .. tostring(o.name) .. ": waiting for the fleet's names (snapshot requested)")
        return
    end
    local ticket=AI_Influence.LlmAllow and AI_Influence.LlmAllow("colour",{what=token,max_tokens=120}) or {}
    if ticket.held then
        if AI_Influence.HealthNote then AI_Influence.HealthNote("military","shipnaming","budget held") end
        return
    end
    AI_Influence._shipNaming[token] = true
    AI_Influence.LoadCard(token, function(card)
        card = (type(card) == "table") and card or {}
        if card.namedShip == o.id then
            -- #775 he named it - unless he chose a name another officer's ship carries and he is not the senior of them:
            -- then he is asked once to choose again (the three "Elysium" ships, live)
            local keeper = AI_Influence.ShipNameKeeper(AI_Influence._corpsOfficers, tostring(o.ship), function(x)
                return (AI_Influence.RankN and AI_Influence.CorpsRankOf and AI_Influence.RankN(AI_Influence.CorpsRankOf(x, AI_Influence._rankRegistry))) or 0 end)
            if card.renamedDup or not keeper or keeper.token == token or reason ~= "another ship of the fleet has the same name" then if AI_Influence.LlmRelease then AI_Influence.LlmRelease(ticket) end;return end
            reason = "another ship of the fleet, " .. tostring(keeper.name) .. "'s, already carries that name"
            card.renamedDup = true
            AI_Influence.WithCard(token, function(c) c.renamedDup = true end)
        end
        local title = AI_Influence.CorpsTitle and AI_Influence.CorpsTitle(card.rank) or nil
        local takenSet, takenList = AI_Influence.ShipNamesTaken(AI_Influence._corpsOfficers, AI_Influence._tracker, AI_Influence._shipNamesChosen, o.id)
        local prompt = AI_Influence.ShipNamingPrompt(o, why, title or "Lieutenant", card.persona, reason, takenList)
        local tries = 0
        local function ask(extra)
            tries = tries + 1
            AI_Influence.SendDirect({ { role = "system", content = prompt .. (extra or "") } }, { bg = true, max_tokens = 120, response_format = { type = "json_object" }, cat = "colour",ticket=ticket }, function(ok, reply, _, err)
            -- #906 S1 refused: his ship keeps its name; he is asked at his next posting or promotion
            if AI_Influence.LlmHeld and AI_Influence.LlmHeld(err) then
                AI_Influence._shipNaming[token] = nil
                log("SHIP NAMING " .. tostring(o.name) .. ": held (" .. tostring(err) .. ") - his ship keeps its name for now")
                return
            end
            local nm, cs, said = AI_Influence.ShipNamingParse(ok and reply or nil)
            if not nm then log("SHIP NAMING " .. tostring(o.name) .. ": no usable name - " .. tostring(reply):sub(1, 120)); AI_Influence._shipNaming[token] = nil; return end
            if takenSet[nm:lower()] then
                if tries < 2 then
                    log("SHIP NAMING " .. tostring(o.name) .. ": \"" .. nm .. "\" is taken in the fleet - asked again")
                    return ask(" \"" .. nm .. "\" is already taken in the fleet - choose a different name.")
                end
                log("SHIP NAMING " .. tostring(o.name) .. ": chose a taken name twice (" .. nm .. ") - his ship keeps its name for now")
                return
            end
            AI_Influence._shipNamesChosen = AI_Influence._shipNamesChosen or {}
            table.insert(AI_Influence._shipNamesChosen, nm)
            -- the shared order builder (the same wire every order uses): rename his ship; his call sign numbers his fleet
            local steps = { { verb = "rename", name = nm } }
            if cs and (tonumber(o.subs) or 0) > 0 then steps[2] = { verb = "callsign", name = cs, number_fleet = true } end
            local p = AI_Influence.BuildOrderPayload(steps, o.id)
            pcall(function() AddUITriggeredEvent("ai_influence", "player_orders", p) end)
            AI_Influence.WithCard(token, function(c)
                c.namedShip = o.id
                if AI_Influence.AddCardFact then
                    AI_Influence.AddCardFact(c, "[named] I named my ship the " .. nm .. (cs and (" and my command " .. cs) or "") .. ((said ~= "") and (": " .. said) or "."), "game_observed", 16, "career")
                end
            end)
            log("SHIP NAMING " .. tostring(o.name) .. " (" .. tostring(o.id) .. "): " .. tostring(o.ship) .. " -> " .. nm .. (cs and (", call sign " .. cs) or "") .. " - " .. said)
            end)
        end
        ask()
    end)
end

-- CIVIL-CREW-1 (DEC-232): re-evaluate civilian pilot NCM grades and uncommissioned seats on each census without erasing records.
function AI_Influence.CorpsCivSyncCensus(officers, st, day)
    local A = AI_Influence
    local byTok = {}
    for _, o in ipairs(officers or {}) do
        if type(o) == "table" and o.token then byTok[o.token] = o end
    end
    A._corpsByToken = byTok
    if type(st) ~= "table" then return false end
    local dirty = false
    st.civKnown = type(st.civKnown) == "table" and st.civKnown or {}
    for _, o in ipairs(officers or {}) do
        if type(o) == "table" and o.token then
            local want = A.CorpsIsCivilian(o) and true or nil
            if st.civKnown[o.token] ~= want then st.civKnown[o.token] = want; dirty = true end
        end
    end
    local serve = A.CorpsCivServeMode()
    if serve == 2 and type(A._honours) == "table" then
        st.civNcm = type(st.civNcm) == "table" and st.civNcm or {}
        local now = A.GameSeconds and A.GameSeconds() or nil
        for _, o in ipairs(officers or {}) do
            if A.CorpsIsCivilian(o) and A.CorpsServeAs(o, st, A._rankRegistry) == "ncm" then
                local cur = st.civNcm[o.token]
                local ev = A.NcmConversionEvidence(o, A._honours[o.token], now, true)
                local wantGrade = (ev and tonumber(ev.grade)) or 1
                if not cur then
                    st.civNcm[o.token] = { grade = wantGrade, day = tonumber(day) or 0, clockReviewed = true }
                    dirty = true
                elseif not cur.clockReviewed then
                    local cg = ncmClockGrade(cur, A._honours[o.token], now)
                    cur.clockReviewed = true
                    if cg and cg > (tonumber(cur.grade) or 1) then cur.grade = cg end
                    dirty = true
                end
            end
        end
    end
    if serve ~= 1 and type(st.seat) == "table" and type(st.by) == "table" then
        local vac = {}
        for bid, occ in pairs(st.seat) do
            if type(occ) == "table" and occ.t and A.CorpsServeAs(occ.t, st, A._rankRegistry) ~= "officer" then
                vac[#vac + 1] = bid
            end
        end
        table.sort(vac)
        for _, bid in ipairs(vac) do
            local occ = st.seat[bid]
            if occ then
                local sMode = A.CorpsServeAs(occ.t, st, A._rankRegistry)
                local why = (sMode == "civilian") and "serving as civilian crew" or "transferred to the non-commissioned ranks"
                if occ.x == "exercise" then
                    A.CorpsRelieve(st, bid, why, tonumber(day) or 0)
                else
                    local res = A.CorpsSucceed(st, bid, tonumber(day) or 0, why)
                    if res then
                        local scope = A.CorpsLayout().byId[bid] and A.CorpsLayout().byId[bid].scope or tostring(bid)
                        local stt = "FLEET PERSONNEL - " .. scope
                        local text = A.CorpsSuccessionText(st, res, nil, nil, nil, (sMode == "civilian") and "civilian" or "conversion")
                        log("SUCCESSION " .. text)
                        if AddUITriggeredEvent then
                            if not (A.VoicePersonnel and A.VoicePersonnel(stt, text, "high", "")) then
                                pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = stt, body = text, sender = "Fleet Personnel", priority = "high", cmdid = "" }) end)
                            end
                        end
                    end
                end
                dirty = true
            end
        end
    end
    if dirty and A.CorpsSave then A.CorpsSave() end
    return dirty
end

-- Sync MD $ncmAuthority ($pilots[seed] = 'officer') when an NCM pilot is commissioned on merit under ncmMode == true.
function AI_Influence.CorpsSyncNcmCommission(st, tok, done)
    local A = AI_Influence
    st = st or A._corps
    if type(st) ~= "table" or st.ncmMode ~= true or (type(st.ncm) ~= "table" and type(st.civNcm) ~= "table") then return false end
    st.ncmMeritSync = true
    if st ~= A._corps or not (AddUITriggeredEvent and A.DecodeCard and A.SendCardParts and A.LoadCard) then
        return false
    end
    if ncmModeChange then
        if ncmModeChange.state == st then ncmModeChange.dirty, ncmModeChange.queued = true, true end
        return true
    end
    if ncmRequest then return false end
    local change = {
        state = st,
        enabled = true,
        meritCommission = true,
        tok = tok,
        done = function(ok, res)
            if ok and A._corps == st then st.ncmMeritSync = nil end
            if done then done(ok, res) end
        end,
    }
    ncmModeChange = change
    readNcmMode(change)
    return ncmModeChange == change or st.ncmMeritSync == nil
end

-- CIVIL-CREW-1 (DEC-232): any NCM pilot (small-craft or civilian NCM) can earn a commission on merit through the boards.
function AI_Influence.CorpsCommissionOnMerit(o, by, reason, st)
    local A = AI_Influence
    st = st or A._corps
    if type(st) ~= "table" or not A.RankSet then return false, "the Officer Corps is not loaded yet" end
    local r = type(o) == "table" and o or corpsRowByToken(o)
    local tok = (type(r) == "table" and r.token) or (type(o) == "string" and o) or nil
    local nm = (type(r) == "table" and r.name) or ""
    if not tok or tok == "" then return false, "no pilot named" end
    if A.CorpsServeAs(r or tok, st, A._rankRegistry) ~= "ncm" then
        return false, "only a non-commissioned pilot is commissioned by this path"
    end
    local reg = A._rankRegistry
    local v0 = (type(reg) == "table" and type(reg[tok]) == "table" and tonumber(reg[tok].v)) or 0
    local day = (A.GameDay and A.GameDay()) or 0
    local gs = (A.GameSeconds and A.GameSeconds()) or day
    local dec = "commission:" .. tostring(tok) .. ":" .. tostring(v0) .. ":" .. tostring(gs)
    local ok, why, state = A.RankSet({
        kind = "commission", tok = tok, name = nm, to = "lieutenant",
        by = tostring(by or "Fleet Personnel"), how = "merit commission",
        reason = reason, decision = dec, v0 = v0, st = st,
    })
    if ok and AddUITriggeredEvent then
        local stt = "FLEET PERSONNEL - Commissioned on merit"
        local who = (nm ~= "") and nm or "A pilot"
        local body = who .. " is commissioned on merit as a Lieutenant."
        if not (A.VoicePersonnel and A.VoicePersonnel(stt, body, "normal", "")) then
            pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = stt, body = body, sender = "Fleet Personnel", priority = "normal", cmdid = "" }) end)
        end
    end
    return ok, why, state
end

-- live: the roster arrives from MD
if RegisterEvent then
    RegisterEvent("AIChat.corps_officers", function(_, p)
        AI_Influence._corpsOfficers = AI_Influence.CorpsOfficersParse(p)
        AI_Influence._corpsOfficersAll = AI_Influence._corpsOfficers   -- #831b unfiltered: who was on which ship, for a loss
        pcall(AI_Influence.CorpsCivSyncCensus, AI_Influence._corpsOfficersAll, AI_Influence._corps, (AI_Influence.GameDay and AI_Influence.GameDay()) or 0)
        -- #729 the player decides how many of his officers the mod keeps careers for (SETTINGS > tracking)
        if AI_Influence.TrackPlayerOfficers then AI_Influence._corpsOfficers = AI_Influence.TrackPlayerOfficers(AI_Influence._corpsOfficers) end
        -- CLAUDE 934 ROSTER-DIFF (live 932: the roster fell 20 -> 18 -> 15 in ten minutes, one loss explained): name who left the
        -- engine's roster since the last update, and how many the tracking setting keeps, so a shrinking CORPS is evidence, not a guess
        pcall(function()
            local A = AI_Influence
            local labels = {}
            for _, o in ipairs(A._corpsOfficersAll or {}) do
                if o.token then labels[o.token] = tostring(o.name) .. " (" .. tostring(o.ship) .. " " .. tostring(o.id) .. ", " .. tostring(o.sector) .. ")" end
            end
            if A._rosterPrev then
                local gone = {}
                for t, l in pairs(A._rosterPrev) do if not labels[t] then gone[#gone + 1] = l end end
                table.sort(gone)
                if #gone > 0 then log("ROSTER LEFT the engine roster: " .. table.concat(gone, "; ")) end
            end
            A._rosterPrev = labels
            log("ROSTER engine " .. #(A._corpsOfficersAll or {}) .. ", tracked " .. #(A._corpsOfficers or {}))
        end)
        -- #740 the officers ALREADY in a post: one per roster update is asked to name his ship (if it still needs one)
        local cst = AI_Influence._corps
        if AI_Influence.ShipNamingAsk and type(cst) == "table" and type(cst.by) == "table" then
            for _, o in ipairs(AI_Influence._corpsOfficers or {}) do
                if cst.by[o.token] and not AI_Influence._shipNaming[o.token] and AI_Influence.ShipNameWanted(o, AI_Influence._corpsOfficers) then
                    local b = AI_Influence.CorpsLayout().byId[cst.by[o.token]]
                    pcall(AI_Influence.ShipNamingAsk, o.token, "in command as " .. tostring(b and TITLE[b.rank] or "an officer") .. (b and (", " .. tostring(b.scope)) or ""))
                    break
                end
            end
        end
        -- SPEC-AUTH-01 s16 every officer the roster shows has his rank recorded once (aic_rank.lua RankRecordAtEntry)
        if AI_Influence.RankRecordAtEntry then
            pcall(AI_Influence.RankRecordAtEntry, AI_Influence._corpsOfficersAll, AI_Influence._corps, (AI_Influence.GameDay and AI_Influence.GameDay()) or 0)
        end
        log("officers on the roster: " .. #AI_Influence._corpsOfficers)
        do   -- #686 evidence for the dossier's skills: the engine's numbers for the first officers on the roster
            local smp = {}
            for i = 1, math.min(4, #(AI_Influence._corpsOfficers or {})) do
                local o = AI_Influence._corpsOfficers[i]
                smp[#smp + 1] = tostring(o.name) .. "=" .. (o.skills and (tostring(o.skills.combined) .. "/" .. tostring(o.skills.piloting)) or "none")
            end
            log("roster skills (combined/piloting): " .. table.concat(smp, ", "))
        end
        if AI_Influence.HonoursSweep then pcall(AI_Influence.HonoursSweep, AI_Influence._corpsOfficers) end   -- #675 H2
        if AI_Influence.MilreqTick then pcall(AI_Influence.MilreqTick) end   -- #672 deferred requests return
        if AI_Influence.GossipTick then pcall(AI_Influence.GossipTick) end   -- #682 what was said in the mess reaches its hearers
        if AI_Influence.MentorTick then pcall(AI_Influence.MentorTick) end   -- #701 service together grows; candidates re-checked
        if AI_Influence.AppointTick then pcall(AI_Influence.AppointTick) end   -- #703 an acting command gets its appointment review
        if AI_Influence.CorpsOverRankTick then pcall(AI_Influence.CorpsOverRankTick) end   -- OVER-RANK-1 an over-ranked acting officer is posted up
        pcall(reviewCommission)
        pcall(considerCommission)
        if AI_Influence.CareerTick then pcall(AI_Influence.CareerTick) end   -- #878 superiors look after their officers' careers
        if AI_Influence.ClearanceTick then pcall(AI_Influence.ClearanceTick) end   -- CL2 screenings that are due are settled
        if AIC_Hub_Menu and AIC_Hub_Menu.active and AIC_Hub_Menu.tab == "CORPS" and AIC_Hub_Menu.refresh then AIC_Hub_Menu.refresh() end
    end)
end

-- the posting as the UI performs it: the transaction, the save, one career fact on the officer's own card
function AI_Influence.CorpsPost(id, o, rank, acting, by)   -- by: OVER-RANK-1 who ordered it, when not the player (their name)
    local st = AI_Influence._corps
    if type(st) ~= "table" then return false, "the Officer Corps is not loaded yet" end
    local day = (AI_Influence.GameDay and AI_Influence.GameDay()) or 0
    local ok, why = AI_Influence.CorpsAssign(st, id, { token = o.token, rank = rank, name = o.name, ship = o.ship, id = o.id,
        nativeClass = o.nativeClass, civilian = o.civilian }, acting, day)
    log("POSTING " .. tostring(o.name) .. " -> " .. tostring(id) .. ": " .. tostring(ok and why or ("REFUSED - " .. tostring(why))))
    if not ok then return false, why end
    AI_Influence.CorpsSave()
    if AI_Influence.ShipNamingAsk then pcall(AI_Influence.ShipNamingAsk, o.token, "posted as " .. tostring(TITLE[AI_Influence.CorpsLayout().byId[id].rank]) .. ", " .. tostring(AI_Influence.CorpsLayout().byId[id].scope)) end   -- #740
    local b = AI_Influence.CorpsLayout().byId[id]
    if AI_Influence.LoadCard and AI_Influence.AddCardFact then
        AI_Influence.LoadCard(o.token, function(card)
            card = (type(card) == "table") and card or AI_Influence.NewCard()
            AI_Influence.AddCardFact(card, ("I was posted " .. (acting and "as ACTING " or "to the ") .. TITLE[b.rank] .. " billet, "
                .. b.role .. " - " .. b.scope .. ", by " .. ((by and tostring(by) ~= "") and (tostring(by) .. "'s order") or "the player's order") .. "."):sub(1, 300), "game_observed", 9, "career")
            AI_Influence.StoreCard(o.token, card)
        end)
    end
    return true, why
end
function AI_Influence.CorpsUnpost(id, why)
    local st = AI_Influence._corps
    if type(st) ~= "table" then return false end
    local occ = st.seat[id]
    local ok = AI_Influence.CorpsRelieve(st, id, why, (AI_Influence.GameDay and AI_Influence.GameDay()) or 0)
    if ok then
        AI_Influence.CorpsSave()
        if occ and occ.t and AI_Influence.CareerOnRelieved then pcall(AI_Influence.CareerOnRelieved, occ.t, why or "relieved of his post") end
        log("RELIEVED " .. tostring(occ and occ.n) .. " from " .. tostring(id))
    end
    return ok
end
-- #886/#887 S1 (Personnel Core v2 4.9): a relief by the Admiral's order (or a relief for promotion), as the corps records it -
-- the seat succeeds like a loss (his senior subordinate takes it ACTING), but the log and the text say relieved, never "lost
-- in action". The personnel module announces it and tells the people concerned. -> res, text | nil, why
function AI_Influence.CorpsRelieveSucceed(id, why, by, kind)
    local st = AI_Influence._corps
    if type(st) ~= "table" then return nil, "the Officer Corps is not loaded yet" end
    local occ = st.seat and st.seat[id]
    if not occ then return nil, "that post is vacant" end
    local day = (AI_Influence.GameDay and AI_Influence.GameDay()) or 0
    kind = kind or "relief"
    local logWhy = (kind == "promotion") and ("promoted to " .. tostring(why or "a higher rank"))
        or ("by " .. tostring(by or "order of the Commander-in-Chief") .. ((why and why ~= "") and (": " .. tostring(why)) or ""))
    local res = AI_Influence.CorpsSucceed(st, id, day, logWhy)
    if not res then return nil, "that post is vacant" end
    AI_Influence.CorpsSave()
    local text = AI_Influence.CorpsSuccessionText(st, res, nil, nil, why, kind, by)
    log("RELIEVED " .. tostring(occ.n) .. " from " .. tostring(id) .. " (" .. logWhy .. ")")
    log("SUCCESSION " .. text)
    return res, text
end

-- live #676: MD saw one of the player's ships destroyed with its officer aboard
function AI_Influence.CorpsOnLost(param)
    local p = {}
    for pair in tostring(param or ""):gmatch("([^|]+)") do
        local k, v = pair:match("^([^=]+)=(.*)$")
        if k then p[k] = v end
    end
    -- #831b the pilot is already ejected when MD hears of the loss: the officer is the one the last census had on that ship
    if (not p.seed or p.seed == "") and p.id and p.id ~= "" then
        for _, o in ipairs(AI_Influence._corpsOfficersAll or AI_Influence._corpsOfficers or {}) do if o.id == p.id then p.seed = o.seed end end
    end
    local tok = (p.seed and p.seed ~= "") and ("npc" .. p.seed:gsub("%-", "m")) or nil
    -- #886/#887 S1 (EC5): the successor loop reads the posting bars - wait for the personnel records too (they read at load;
    -- the loop never fails closed - see PersonnelBarred's read=true)
    local function ensured(cb)
        AI_Influence.CorpsEnsure(function(st)
            if AI_Influence.PersonnelEnsure then AI_Influence.PersonnelEnsure(function() cb(st) end) else cb(st) end
        end)
    end
    ensured(function(st)
        local bid = AI_Influence.CorpsFindSeat(st, tok, p.id)
        if not bid then return end
        local day = (AI_Influence.GameDay and AI_Influence.GameDay()) or 0
        local res = AI_Influence.CorpsSucceed(st, bid, day)
        if not res then return end
        AI_Influence.CorpsSave()
        local text = AI_Influence.CorpsSuccessionText(st, res, p.ship, p.sector)
        log("SUCCESSION " .. text)
        if AddUITriggeredEvent then
            local stt = "SUCCESSION - " .. AI_Influence.CorpsLayout().byId[bid].scope
            -- CLAUDE VOICE-ALL V6 (AGENT-WAYS): the second-in-command tells who holds it now; the plain line when nobody is seated
            if not (AI_Influence.VoicePersonnel and AI_Influence.VoicePersonnel(stt, text, "high", "")) then
                pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = stt, body = text, sender = "Fleet Personnel", priority = "high", cmdid = "" }) end)
            end
        end
        -- the acting officer knows he holds it (his card), and why
        if res.acting and AI_Influence.LoadCard and AI_Influence.AddCardFact then
            AI_Influence.LoadCard(res.acting.t, function(card)
                card = (type(card) == "table") and card or AI_Influence.NewCard()
                AI_Influence.AddCardFact(card, ("I took ACTING command of " .. AI_Influence.CorpsLayout().byId[bid].scope .. " when "
                    .. tostring(res.dead.n) .. " was lost with the " .. tostring(p.ship or "flagship") .. "."):sub(1, 300), "game_observed", 11, "career")
                AI_Influence.StoreCard(res.acting.t, card)
            end)
        end
        if AI_Influence.HonoursRecord and type(AI_Influence._honours) == "table" then
            local rec = AI_Influence.HonoursRecord(res.dead.t)
            if rec then rec.lost = { d = day, ship = p.ship, sector = p.sector }; AI_Influence.HonoursSave() end
        end
    end)
end
if RegisterEvent then RegisterEvent("AIChat.corps_lost", function(_, p) pcall(AI_Influence.CorpsOnLost, p) end) end

-- #874c THE ROSTER AT SESSION START. It came only with the CORPS tab or the 10-minute tick, so after every load or /reloadui
-- each reader of it - counter-intelligence, whereabouts, ship naming, honours - was blind for up to 10 minutes (live 2026-10-26:
-- "Nobody in the corps is free to take it", and approaches filed as "one of your officers"). Ask at the first game ping of the
-- session, and every 15 s until it arrives.
if RegisterEvent then
    RegisterEvent("AIChat.poll", function()
        ncmRequestPoll()
        local change = ncmModeChange
        if change and change.retryAt and ncmNow() >= change.retryAt then readNcmMode(change) end
        pollNcmPolicy()
        pollCommissionCourses()
        if AI_Influence._corps and AI_Influence._corps.ncmMode == true and AI_Influence._corps.ncmMeritSync == true
            and not ncmModeChange and not ncmRequest then
            pcall(AI_Influence.CorpsSyncNcmCommission, AI_Influence._corps)
        end
        pollNcmNotice()
        if AI_Influence._corpsOfficers ~= nil or not AddUITriggeredEvent then return end
        local now = (GetCurRealTime and GetCurRealTime()) or 0
        if AI_Influence._corpsAskedAt and now - AI_Influence._corpsAskedAt < 15 then return end
        AI_Influence._corpsAskedAt = now
        log("roster not read this session - asking the game for it")
        pcall(function() AddUITriggeredEvent("ai_influence", "corps_scope") end)   -- GEMINI UI-EVENT-2ARG-1 (#200)
    end)
end

AI_Influence.CorpsEnsure()
log("aic_corps.lua loaded")
