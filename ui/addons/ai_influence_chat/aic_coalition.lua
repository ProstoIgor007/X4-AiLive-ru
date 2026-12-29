-- aic_coalition.lua - SPEC-COALITION-1 S0 (#173): deterministic galaxy power index,
-- per-observer perceived threat (fog-of-war gated, border/front proximity, history,
-- #161 constitution + temperament lens), S0 settings, and read-only debug readout.
--
-- Strict S0 scope: zero relation changes, zero news, zero comms, zero councils, zero LLM calls.
-- Non-members: xenon and khaak count as uniting threats (unitingOnly = true) and never join
-- coalitions or act as observers. Pure ASCII.

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(m)
    if DebugError then DebugError("[AICHAT][COALITION] " .. tostring(m)) end
end

local TOKEN = "aic_coalition"
local STORE_V = 1

A.COALITION = A.COALITION or {}
if A.COALITION.mode == nil then A.COALITION.mode = 2 end   -- 2 = EVERYONE (default), 1 = AI REALMS ONLY, 0 = OFF
if A.COALITION.alarm == nil then A.COALITION.alarm = 1 end -- 0 = RELAXED, 1 = NORMAL (default), 2 = PARANOID

A.COALITION_ALARM_PRESETS = {
    [0] = { id = "relaxed",  label = "RELAXED",  alarmMilShare = 0.45, alarmPowerShare = 0.45, perceptionMult = 0.80 },
    [1] = { id = "normal",   label = "NORMAL",   alarmMilShare = 0.35, alarmPowerShare = 0.35, perceptionMult = 1.00 },
    [2] = { id = "paranoid", label = "PARANOID", alarmMilShare = 0.25, alarmPowerShare = 0.25, perceptionMult = 1.25 },
}

A.COALITION_MODE_LABELS = {
    [0] = "OFF",
    [1] = "AI REALMS ONLY",
    [2] = "EVERYONE",
}

A.COALITION_NON_MEMBER = {
    xenon = true,
    khaak = true,
}

A.COALITION_WEIGHTS = {
    xl = 12,
    l = 4,
    m = 1,
    sec = 3,
    stn = 0.5,
    conquest14d = 4,
    warWon = 6,
}

A.COALITION_CONQUEST_WINDOW_S = 14 * 86400
local CONQUEST_CAP = 80

A._coalition = A._coalition or {
    v = STORE_V,
    gen = 0,
    t = 0,
    mdReady = false,
    mdMode = nil,
    census = {},
    conquests = {},
    borders = {},
    activeGen = nil,
    activeTotal = nil,
    activeSeen = 0,
    activeKeys = nil,
    pass = {},
}

local function trim(s)
    return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function normFac(fac)
    local s = trim(fac):lower()
    if s == "" or s == "ownerless" or s == "neutral" or s == "none" then return "" end
    return s
end

local function round2(v)
    return math.floor((tonumber(v) or 0) * 100 + 0.5) / 100
end

local function int(v)
    return math.max(0, math.floor(tonumber(v) or 0))
end

local function gameSeconds()
    if type(A.GameSeconds) == "function" then
        local ok, v = pcall(A.GameSeconds)
        if ok and tonumber(v) and tonumber(v) > 0 then
            return math.floor(tonumber(v))
        end
    end
    return tonumber((A._coalition or {}).t) or 0
end

local function parseKVs(raw)
    local out = {}
    if type(raw) == "table" then
        for k, v in pairs(raw) do out[tostring(k)] = v end
        return out
    end
    local s = tostring(raw or "")
    for seg in s:gmatch("[^|]+") do
        local k, v = seg:match("^([^=]+)=(.*)$")
        if k then out[trim(k)] = v end
    end
    return out
end

local function copyCensusRow(r)
    if type(r) ~= "table" then return nil end
    local fid = normFac(r.fac)
    if fid == "" then return nil end
    return {
        fac = fid,
        xl = int(r.xl),
        l = int(r.l),
        m = int(r.m),
        sec = int(r.sec),
        stn = int(r.stn),
        known = (r.known == true or tonumber(r.known) == 1 or fid == "player"),
        uniting = (A.COALITION_NON_MEMBER[fid] == true) or (r.uniting == true or tonumber(r.uniting) == 1),
        t = int(r.t),
    }
end

local function copyConquest(c)
    if type(c) ~= "table" then return nil end
    local byFac = normFac(c.byFac or c.by)
    if byFac == "" then return nil end
    return {
        kind = tostring(c.kind or "sector"),
        sec = tostring(c.sec or ""),
        byFac = byFac,
        fromFac = normFac(c.fromFac or c.from),
        weight = tonumber(c.weight) or (tostring(c.kind or "sector") == "station" and 0.5 or 1.0),
        t = int(c.t),
    }
end

-- ---------------------------------------------------------------- settings & MD gating
-- REA70-ENVELOPE-1 (#208): route UI->MD events via shared 5-cue router.
local function emitUi(ctrl, payload)
    if A and A.EmitUi then return A.EmitUi(ctrl, payload) end
    local add = AddUITriggeredEvent
    if type(add) ~= "function" then return false, "ui bridge unavailable" end
    local c = tostring(ctrl or "")
    if c == "" then return false, "missing control" end
    local t = type(payload)
    if t == "table" then
        local keys = {}
        for rk, v in pairs(payload) do
            if v ~= nil and (type(rk) == "string" or type(rk) == "number") then
                local k = tostring(rk):gsub("^%$", "")
                if k ~= "" then keys[#keys + 1] = { rk = rk, k = k } end
            end
        end
        table.sort(keys, function(a, b) return a.k < b.k end)
        for i = 1, #keys do
            local k = keys[i].k
            local v = payload[keys[i].rk]
            local vt = type(v)
            if vt == "number" then add("aic_rn", k, v)
            elseif vt == "boolean" then add("aic_rb", k, v)
            else add("aic_rk", k); add("aic_rs", vt == "string" and v or tostring(v)) end
        end
    elseif t == "string" then add("aic_rk", ""); add("aic_rs", payload)
    elseif t == "number" then add("aic_rn", "", payload)
    elseif t == "boolean" then add("aic_rb", "", payload)
    end
    local res = add("aic_rgo", c)
    if res == false then return false, "bridge rejected " .. c end
    return true
end

function A.CoalitionMode()
    local m = tonumber(A.COALITION and A.COALITION.mode)
    if m == nil then return 2 end
    m = math.floor(m)
    if m < 0 then m = 0 elseif m > 2 then m = 2 end
    return m
end

function A.CoalitionAlarmLevel()
    local lv = tonumber(A.COALITION and A.COALITION.alarm)
    if lv == nil then return 1 end
    lv = math.floor(lv)
    if lv < 0 then lv = 0 elseif lv > 2 then lv = 2 end
    return lv
end

function A.CoalitionAlarmPreset(lv)
    local k = tonumber(lv)
    if k == nil then k = A.CoalitionAlarmLevel() end
    k = math.floor(k)
    return A.COALITION_ALARM_PRESETS[k] or A.COALITION_ALARM_PRESETS[1]
end

function A.CoalitionEnabled(targetFac)
    local m = tonumber(A.COALITION and A.COALITION.mode)
    if m == nil then m = 2 end
    if m <= 0 then return false end
    local tf = normFac(targetFac)
    if m == 1 and tf == "player" then return false end
    return true
end

function A.CoalitionSetMode(v)
    local n = tonumber(v)
    if n == nil then return false end
    n = math.floor(n)
    if n < 0 then n = 0 elseif n > 2 then n = 2 end
    A.COALITION = A.COALITION or {}
    A.COALITION.mode = n
    if AddUITriggeredEvent then
        pcall(emitUi,  "coalition_cfg", { mode = n })
    end
    return true
end

function A.CoalitionSetAlarm(v)
    local n = tonumber(v)
    if n == nil then return false end
    n = math.floor(n)
    if n < 0 then n = 0 elseif n > 2 then n = 2 end
    A.COALITION = A.COALITION or {}
    A.COALITION.alarm = n
    return true
end

-- ---------------------------------------------------------------- GuardStore persistence
local function ensureState()
    if type(A._coalition) ~= "table" then
        A._coalition = {
            v = STORE_V, gen = 0, t = 0, mdReady = false, mdMode = nil,
            census = {}, conquests = {}, borders = {},
            activeGen = nil, activeTotal = nil, activeSeen = 0, activeKeys = nil, pass = {},
        }
    end
    local st = A._coalition
    st.census = st.census or {}
    st.conquests = st.conquests or {}
    st.borders = st.borders or {}
    st.pass = st.pass or {}
    return st
end

local function trimConquests(list, now)
    local out, seen = {}, {}
    local refT = int(now)
    for _, raw in ipairs(list or {}) do
        local c = copyConquest(raw)
        if c and c.t > refT then refT = c.t end
    end
    for _, raw in ipairs(list or {}) do
        local c = copyConquest(raw)
        if c then
            local within = (refT == 0) or ((refT - c.t) <= (A.COALITION_CONQUEST_WINDOW_S * 2))
            if within then
                local dk = c.kind .. "|" .. c.sec:lower() .. "|" .. c.byFac .. "|" .. tostring(math.floor(c.t / 300))
                if not seen[dk] then
                    seen[dk] = true
                    out[#out + 1] = c
                end
            end
        end
    end
    while #out > CONQUEST_CAP do table.remove(out, 1) end
    return out
end

local function saveSt()
    local st = ensureState()
    if not (A.StoreCard and A.NewCard) then
        A._coalitionSavePending = true
        return false
    end
    if not A._coalitionLoaded and A.LoadCard then
        A._coalitionSavePending = true
    end
    local card = A.NewCard()
    card.coV = STORE_V
    card.gen = int(st.gen)
    card.t = int(st.t)
    card.census = {}
    for k, r in pairs(st.census) do
        local cr = copyCensusRow(r)
        if cr then card.census[k] = cr end
    end
    card.conquests = {}
    for _, c in ipairs(trimConquests(st.conquests, math.max(int(st.t), gameSeconds()))) do
        card.conquests[#card.conquests + 1] = c
    end
    A._coalitionSavePending = nil
    return A.StoreCard(TOKEN, card)
end

local function hydrateSt()
    if A._coalitionHydrated or not A.LoadCard then return end
    A._coalitionHydrated = true
    A.LoadCard(TOKEN, function(card)
        A._coalitionLoaded = true
        local st = ensureState()
        if type(card) == "table" then
            if type(card.census) == "table" then
                for k, r in pairs(card.census) do
                    local cr = copyCensusRow(r)
                    if cr and not st.census[cr.fac] then
                        st.census[cr.fac] = cr
                    elseif cr and st.census[cr.fac] and (tonumber(cr.t) or 0) > (tonumber(st.census[cr.fac].t) or 0) then
                        st.census[cr.fac] = cr
                    end
                end
            end
            if type(card.conquests) == "table" then
                local merged = {}
                for _, c in ipairs(card.conquests) do merged[#merged + 1] = c end
                for _, c in ipairs(st.conquests) do merged[#merged + 1] = c end
                st.conquests = trimConquests(merged, math.max(int(st.t), int(card.t), gameSeconds()))
            end
            if int(st.gen) == 0 then st.gen = int(card.gen) end
            if int(st.t) == 0 then st.t = int(card.t) end
        end
        if A._coalitionSavePending then saveSt() end
    end)
end

function A.CoalitionHydrate()
    hydrateSt()
end

function A.CoalitionSave()
    return saveSt()
end

function A.CoalitionResetForTest()
    A._coalition = {
        v = STORE_V, gen = 0, t = 0, mdReady = false, mdMode = nil,
        census = {}, conquests = {}, borders = {},
        activeGen = nil, activeTotal = nil, activeSeen = 0, activeKeys = nil, pass = {},
    }
    A._coalitionHydrated = false
    A._coalitionLoaded = (A.LoadCard == nil)
    A._coalitionSavePending = nil
end

-- ---------------------------------------------------------------- MD event ingestion
function A.CoalitionOnMdReady(params)
    local q = parseKVs(params)
    local st = ensureState()
    st.mdReady = true
    st.mdMode = tonumber(q.mode) or A.CoalitionMode()
    local ts = int(q.t)
    if ts > int(st.t) then st.t = ts end
    if AddUITriggeredEvent and st.mdMode ~= A.CoalitionMode() then
        pcall(emitUi,  "coalition_cfg", { mode = A.CoalitionMode() })
    end
    return true
end

function A.CoalitionOnPowerBegin(params)
    if not A._coalitionHydrated then pcall(hydrateSt) end
    local q = parseKVs(params)
    local st = ensureState()
    local gen = int(q.gen)
    if gen <= 0 then gen = int(st.gen) + 1 end
    st.activeGen = gen
    st.activeTotal = int(q.total)
    st.activeSeen = 0
    st.activeKeys = {}
    st.pass = {}
    local ts = int(q.t)
    if ts > int(st.t) then st.t = ts end
    return true
end

function A.CoalitionOnPowerRow(params)
    local q = parseKVs(params)
    local row = copyCensusRow(q)
    if not row then return false end
    local st = ensureState()
    local gen = int(q.gen)
    if row.t > int(st.t) then st.t = row.t end
    if gen > 0 and st.activeGen == gen then
        st.pass[row.fac] = row
        if not (st.activeKeys and st.activeKeys[row.fac]) then
            st.activeKeys = st.activeKeys or {}
            st.activeKeys[row.fac] = true
            st.activeSeen = int(st.activeSeen) + 1
        end
    else
        st.census[row.fac] = row
    end
    return true
end

function A.CoalitionOnPowerDone(params)
    local q = parseKVs(params)
    local st = ensureState()
    local gen = int(q.gen)
    local ts = int(q.t)
    if ts > int(st.t) then st.t = ts end
    if gen > 0 and st.activeGen == gen then
        local doneCount = int(q.count)
        local expected = math.max(int(st.activeTotal), doneCount)
        local seen = int(st.activeSeen)
        -- #173 P2: only replace st.census when every expected faction row arrived;
        -- partial passes merge into st.census so one dropped row cannot erase a power and skew shares.
        if expected > 0 and seen >= expected then
            st.census = st.pass or {}
        elseif type(st.pass) == "table" then
            st.census = st.census or {}
            for k, r in pairs(st.pass) do st.census[k] = r end
        end
        st.gen = gen
    end
    st.activeGen = nil
    st.activeTotal = nil
    st.activeSeen = 0
    st.activeKeys = nil
    st.pass = {}
    saveSt()
    return true
end

function A.CoalitionOnSector(params)
    local q = parseKVs(params)
    local name = trim(q.sec)
    local macro = trim(q.macro):lower()
    local key = (name ~= "" and name:lower()) or macro
    if key == "" then return false end
    local st = ensureState()
    local owner = normFac(q.owner)
    local nbrs = {}
    local rawN = tostring(q.nbrs or "")
    for tok in rawN:gmatch("[^,]+") do
        local nf = normFac(tok)
        if nf ~= "" then nbrs[nf] = true end
    end
    st.borders[key] = {
        name = name ~= "" and name or key,
        macro = macro,
        owner = owner,
        known = (tostring(q.known or "0") == "1" or q.known == true),
        nbrs = nbrs,
        t = int(q.t),
    }
    return true
end

local function recordConquest(kind, sec, byFac, fromFac, t, weight)
    local bf = normFac(byFac)
    local ff = normFac(fromFac)
    if bf == "" or bf == ff then return false end
    local st = ensureState()
    local ts = int(t)
    if ts <= 0 then ts = gameSeconds() end
    st.conquests[#st.conquests + 1] = {
        kind = tostring(kind or "sector"),
        sec = tostring(sec or ""),
        byFac = bf,
        fromFac = ff,
        weight = tonumber(weight) or (tostring(kind or "sector") == "station" and 0.5 or 1.0),
        t = ts,
    }
    st.conquests = trimConquests(st.conquests, math.max(ts, int(st.t), gameSeconds()))
    saveSt()
    return true
end

function A.CoalitionOnSectorFlip(params)
    local q = parseKVs(params)
    return recordConquest("sector", q.sec, q.new, q.old, q.t, 1.0)
end

function A.CoalitionOnWorldEvent(params)
    local q = parseKVs(params)
    if tostring(q.kind or "") ~= "combat" then return false end
    local u = tostring(q.u or "")
    if u ~= "flip" and u ~= "station_captured" then return false end
    local byFac = normFac(q.af or q.a)
    local fromFac = normFac(q.bf or q.b)
    if byFac == "" then return false end
    local kind = (u == "station_captured") and "station" or "sector"
    local w = (u == "station_captured") and 0.5 or 1.0
    return recordConquest(kind, q.sec, byFac, fromFac, q.t, w)
end

-- ---------------------------------------------------------------- helpers: war ledger, borders, grievances, constitution
local function warSideLoss(s)
    if type(s) ~= "table" then return 0 end
    return int(s.mil) + int(s.stations) * 3
end

local function warWinner(e)
    if type(e) ~= "table" or not e.closed or e.closed == false then return nil end
    if type(e.winner) == "string" and normFac(e.winner) ~= "" then
        return normFac(e.winner)
    end
    local af, bf = normFac(e.aFac), normFac(e.bFac)
    if af == "" or bf == "" then return nil end
    local la, lb = warSideLoss(e.a), warSideLoss(e.b)
    local tot = la + lb
    if tot < 2 then return nil end
    if lb >= math.max(2, la * 1.25) and lb > la then return af end
    if la >= math.max(2, lb * 1.25) and la > lb then return bf end
    return nil
end

local function collectWars(ledgerArg)
    local wl = type(ledgerArg) == "table" and ledgerArg or nil
    if not wl and type(A._warLedger) == "table" then
        wl = A._warLedger
    end
    if not wl and type(A.WarLedgers) == "function" then
        local ok, res = pcall(A.WarLedgers)
        if ok and type(res) == "table" then wl = res end
    end
    local openMap, openList, histList = {}, {}, {}
    if type(wl) == "table" then
        for _, e in pairs(wl.open or {}) do
            if type(e) == "table" then
                local af = normFac(e.aFac or e.facA)
                local bf = normFac(e.bFac or e.facB)
                if af ~= "" and bf ~= "" then
                    local k = (af < bf) and (af .. ":" .. bf) or (bf .. ":" .. af)
                    local normE = {
                        aFac = af, bFac = bf, since = e.since, at = e.at,
                        closed = e.closed, winner = e.winner, a = e.a, b = e.b,
                    }
                    openMap[k] = normE
                    openList[#openList + 1] = normE
                end
            end
        end
        for _, e in ipairs(wl.history or {}) do
            if type(e) == "table" then
                local af = normFac(e.aFac or e.facA)
                local bf = normFac(e.bFac or e.facB)
                if af ~= "" and bf ~= "" then
                    histList[#histList + 1] = {
                        aFac = af, bFac = bf, since = e.since, at = e.at,
                        closed = e.closed, winner = e.winner, a = e.a, b = e.b,
                    }
                end
            end
        end
        if wl.open == nil and wl.history == nil then
            for _, e in ipairs(wl) do
                if type(e) == "table" then
                    local af = normFac(e.aFac or e.facA)
                    local bf = normFac(e.bFac or e.facB)
                    if af ~= "" and bf ~= "" then
                        local normE = {
                            aFac = af, bFac = bf, since = e.since, at = e.at,
                            closed = e.closed, winner = e.winner, a = e.a, b = e.b,
                        }
                        if e.closed and e.closed ~= false then
                            histList[#histList + 1] = normE
                        else
                            local k = (af < bf) and (af .. ":" .. bf) or (bf .. ":" .. af)
                            openMap[k] = normE
                            openList[#openList + 1] = normE
                        end
                    end
                end
            end
        end
    end
    return openMap, openList, histList
end

local function pairKey(a, b)
    local na, nb = normFac(a), normFac(b)
    if na == "" or nb == "" then return "" end
    return (na < nb) and (na .. ":" .. nb) or (nb .. ":" .. na)
end

local function sharesBorder(obs, tgt, bordersArg)
    local bmap = type(bordersArg) == "table" and bordersArg or ((A._coalition or {}).borders or {})
    for _, sec in pairs(bmap) do
        if type(sec) == "table" then
            local o = normFac(sec.owner)
            local nbrs = type(sec.nbrs) == "table" and sec.nbrs or {}
            if (o == obs and nbrs[tgt]) or (o == tgt and nbrs[obs]) then
                return true
            end
        end
    end
    return false
end

local function knownToPlayerFromRoles(fac)
    local sr = A._sectorRoles
    if type(sr) ~= "table" or type(sr.bySec) ~= "table" then return false end
    for _, rec in pairs(sr.bySec) do
        if type(rec) == "table" and rec.known == true and normFac(rec.owner) == fac then
            return true
        end
    end
    return false
end

local function observerHasRecentConquest(conquests, fac, now)
    for _, c in ipairs(conquests or {}) do
        if c.byFac == fac and (now == 0 or (now >= c.t and (now - c.t) <= A.COALITION_CONQUEST_WINDOW_S)) then
            return true
        end
    end
    return false
end

local function grievancesCount(obs, tgt, harmsArg, harmsCache)
    local cnt = 0
    if type(harmsArg) == "table" then
        for _, h in ipairs(harmsArg) do
            if type(h) == "table" and normFac(h.by) == tgt and normFac(h.on) == obs then
                cnt = cnt + 1
            end
        end
        return cnt
    end
    local hv = type(A._harms) == "table" and A._harms or nil
    if obs ~= "player" then
        local recs
        if type(harmsCache) == "table" then
            recs = harmsCache[obs]
            if recs == nil then
                if hv and type(A.HarmsVictimRecords) == "function" then
                    local ok, r = pcall(A.HarmsVictimRecords, hv, obs)
                    recs = (ok and type(r) == "table") and r or false
                else
                    recs = false
                end
                harmsCache[obs] = recs
            end
        elseif hv and type(A.HarmsVictimRecords) == "function" then
            local ok, r = pcall(A.HarmsVictimRecords, hv, obs)
            if ok and type(r) == "table" then recs = r end
        end
        if type(recs) == "table" then
            for _, h in ipairs(recs) do
                if type(h) == "table" and normFac(h.by) == tgt then
                    cnt = cnt + 1
                end
            end
        end
    end
    return cnt
end

local function getRelation(obs, tgt, stratArg)
    local strat = type(stratArg) == "table" and stratArg or (type(A._strat) == "table" and A._strat or nil)
    if not strat then return nil end
    if tgt == "player" and type(strat[obs]) == "table" and strat[obs].relp ~= nil then
        return tonumber(strat[obs].relp)
    end
    if obs == "player" and type(strat[tgt]) == "table" and strat[tgt].relp ~= nil then
        return tonumber(strat[tgt].relp)
    end
    if type(strat[obs]) == "table" and type(strat[obs].rels) == "table" and strat[obs].rels[tgt] ~= nil then
        return tonumber(strat[obs].rels[tgt])
    end
    return nil
end

local function observerHasIntel(obs, tgt, opts)
    if type(opts) == "table" and opts.spy == true then return true end
    if obs == "player" and type(A.HasIntelOn) == "function" then
        local ok, yes = pcall(A.HasIntelOn, tgt)
        if ok and yes then return true end
    end
    return false
end

-- ---------------------------------------------------------------- pure power index calculation
function A.CoalitionPowerCompute(stateOverride, nowOverride)
    local mode = A.CoalitionMode()
    local alarmLv = A.CoalitionAlarmLevel()
    local preset = A.CoalitionAlarmPreset(alarmLv)
    if type(stateOverride) == "table" then
        if stateOverride.mode ~= nil then mode = math.max(0, math.min(2, math.floor(tonumber(stateOverride.mode) or mode))) end
        if stateOverride.alarm ~= nil then
            alarmLv = math.max(0, math.min(2, math.floor(tonumber(stateOverride.alarm) or alarmLv)))
            preset = A.CoalitionAlarmPreset(alarmLv)
        end
    end

    if mode == 0 then
        return {
            available = false,
            reason = "coalitions_off",
            mode = 0,
            alarm = alarmLv,
            preset = preset,
            gen = int((stateOverride or A._coalition or {}).gen),
            t = int((stateOverride or A._coalition or {}).t),
            list = {},
            byFac = {},
            alarming = {},
            totals = { mil = 0, power = 0, sec = 0, stn = 0 },
        }
    end

    local st = type(stateOverride) == "table" and stateOverride or ensureState()
    local now = int(nowOverride)
    if now <= 0 then
        now = math.max(gameSeconds(), int(st.t))
    end

    local _, _, histWars = collectWars(st.warLedgers)
    local winsByFac = {}
    for _, we in ipairs(histWars) do
        local w = warWinner(we)
        if w then winsByFac[w] = int(winsByFac[w]) + 1 end
    end

    local conquestsByFac = {}
    for _, rawC in ipairs(st.conquests or {}) do
        local c = copyConquest(rawC)
        if c then
            local inWin = (now == 0) or (now >= c.t and (now - c.t) <= A.COALITION_CONQUEST_WINDOW_S)
            if inWin then
                conquestsByFac[c.byFac] = (tonumber(conquestsByFac[c.byFac]) or 0) + (tonumber(c.weight) or 1.0)
            end
        end
    end

    local W = A.COALITION_WEIGHTS
    local rawRows = {}
    local totMil, totPower, totSec, totStn = 0, 0, 0, 0
    for _, raw in pairs(st.census or {}) do
        local r = copyCensusRow(raw)
        if r then
            local mil = r.xl * W.xl + r.l * W.l + r.m * W.m
            local c14 = round2(conquestsByFac[r.fac] or 0)
            local ww = int(winsByFac[r.fac])
            local assetPts = r.sec * W.sec + r.stn * W.stn
            local momPts = c14 * W.conquest14d + ww * W.warWon
            local pwr = mil + assetPts + momPts
            local row = {
                fac = r.fac,
                xl = r.xl,
                l = r.l,
                m = r.m,
                sec = r.sec,
                stn = r.stn,
                known = r.known,
                unitingOnly = (A.COALITION_NON_MEMBER[r.fac] == true) or r.uniting,
                eligibleMember = (A.COALITION_NON_MEMBER[r.fac] ~= true) and not (mode == 1 and r.fac == "player"),
                eligibleTarget = not (mode == 1 and r.fac == "player"),
                conquests14d = c14,
                warsWon = ww,
                mil = round2(mil),
                assetPts = round2(assetPts),
                momentumPts = round2(momPts),
                power = round2(pwr),
                t = r.t,
            }
            totMil = totMil + mil
            totPower = totPower + pwr
            totSec = totSec + r.sec
            totStn = totStn + r.stn
            rawRows[#rawRows + 1] = row
        end
    end

    local byFac = {}
    local list = {}
    local alarming = {}
    for _, row in ipairs(rawRows) do
        row.milShare = totMil > 0 and round2(row.mil / totMil) or 0
        row.powerShare = totPower > 0 and round2(row.power / totPower) or 0
        row.alarming = row.eligibleTarget and (row.milShare >= preset.alarmMilShare or row.powerShare >= preset.alarmPowerShare)
        byFac[row.fac] = row
        list[#list + 1] = row
        if row.alarming then alarming[#alarming + 1] = row end
    end

    table.sort(list, function(a, b)
        if a.milShare ~= b.milShare then return a.milShare > b.milShare end
        if a.power ~= b.power then return a.power > b.power end
        return a.fac < b.fac
    end)
    table.sort(alarming, function(a, b)
        if a.milShare ~= b.milShare then return a.milShare > b.milShare end
        return a.fac < b.fac
    end)

    return {
        available = (#list > 0),
        reason = (#list > 0) and "ok" or "no_census",
        mode = mode,
        alarm = alarmLv,
        preset = preset,
        gen = int(st.gen),
        t = int(st.t),
        now = now,
        list = list,
        byFac = byFac,
        alarming = alarming,
        totals = {
            mil = round2(totMil),
            power = round2(totPower),
            sec = totSec,
            stn = totStn,
        },
    }
end

function A.CoalitionPowerIndex()
    return A.CoalitionPowerCompute()
end

-- ---------------------------------------------------------------- constitution + temperament perception lens
local TELADI_STYLE = { teladi = true, ministry = true, hatikvah = true }
local SPLIT_STYLE  = { split = true, freesplit = true, fallensplit = true }
local BORON_STYLE  = { boron = true, kaori = true, alliance = true, antigone = true }
local SYNOD_STYLE  = { paranid = true, holyorder = true, holyorderfanatic = true, trinity = true }

local function constitutionLens(obs, obsRow, tgtRow)
    local cons = (type(A.FactionConstitution) == "function") and A.FactionConstitution(obs) or nil
    local check = cons and tostring(cons.check or "") or ""
    local binds = cons and tostring(cons.binds or "") or ""
    local obsMil = math.max(tonumber((obsRow or {}).mil) or 0, 1)
    local tgtMil = tonumber((tgtRow or {}).mil) or 0
    local milRatio = tgtMil / obsMil
    local lens = 1.0
    local tag = "balanced"

    if TELADI_STYLE[obs] or check == "board" then
        -- Teladi / corporate boards weigh economic and station trade threat heavily
        local stnFactor = ((tgtRow.stn or 0) >= 8) and 0.15 or (((tgtRow.stn or 0) >= 4) and 0.08 or -0.05)
        local assetWeight = math.min(0.35, (tonumber(tgtRow.powerShare) or 0) * 0.50)
        lens = 0.90 + stnFactor + assetWeight
        tag = "trade_threat"
    elseif SPLIT_STYLE[obs] or check == "clans" then
        -- Split & warbands weigh military weakness vs overwhelming strength
        if milRatio < 0.80 then
            lens = 0.72
        elseif milRatio < 1.20 then
            lens = 1.00
        elseif milRatio < 2.00 then
            lens = 1.20
        else
            lens = 1.35
        end
        if binds == "now" and milRatio >= 1.0 then lens = lens + 0.08 end
        tag = "military_strength"
    elseif BORON_STYLE[obs] then
        -- Boron & protective republics weigh aggression / danger to the weak
        local agg = math.min(0.40, (tonumber(tgtRow.conquests14d) or 0) * 0.15 + (tonumber(tgtRow.warsWon) or 0) * 0.08)
        local weakDanger = (tgtRow.unitingOnly or (tgtRow.milShare or 0) >= 0.30) and 0.15 or 0
        lens = 0.95 + agg + weakDanger
        tag = "protect_weak"
    elseif SYNOD_STYLE[obs] or check == "synod" then
        lens = 1.05 + ((binds == "now") and 0.10 or 0)
        tag = "doctrinal_pride"
    elseif obs == "terran" then
        lens = (tgtRow.unitingOnly or (tgtRow.conquests14d or 0) >= 2) and 1.25 or 1.02
        tag = "strategic_order"
    end

    return round2(math.max(0.55, math.min(1.65, lens))), tag, cons
end

-- ---------------------------------------------------------------- pure perceived threat calculation
function A.CoalitionPerceivedThreatCompute(observerFac, targetFac, opts, nowOverride)
    local obs = normFac(observerFac)
    local tgt = normFac(targetFac)
    local stateOverride = type(opts) == "table" and opts.state or nil
    local pIdx = (type(opts) == "table" and type(opts.powerIndex) == "table")
        and opts.powerIndex
        or A.CoalitionPowerCompute(stateOverride, nowOverride)

    if not pIdx.available then
        return {
            available = false,
            eligible = false,
            reason = pIdx.reason,
            observer = obs,
            target = tgt,
            threat = 0,
            alarming = false,
        }
    end

    if obs == "" or tgt == "" or obs == tgt then
        return { available = true, eligible = false, reason = "same_or_empty", observer = obs, target = tgt, threat = 0, alarming = false }
    end
    if A.COALITION_NON_MEMBER[obs] then
        return { available = true, eligible = false, reason = "observer_non_member", observer = obs, target = tgt, threat = 0, alarming = false }
    end
    if pIdx.mode == 1 and (obs == "player" or tgt == "player") then
        return { available = true, eligible = false, reason = "ai_realms_only", observer = obs, target = tgt, threat = 0, alarming = false }
    end

    local tgtRow = pIdx.byFac[tgt]
    if not tgtRow or tgtRow.power <= 0 then
        return { available = true, eligible = false, reason = "no_target_power", observer = obs, target = tgt, threat = 0, alarming = false }
    end
    local obsRow = pIdx.byFac[obs]

    local st = type(stateOverride) == "table" and stateOverride or ensureState()
    local now = int(nowOverride)
    if now <= 0 then now = int(pIdx.now) end

    local bordersArg = type(opts) == "table" and opts.borders or st.borders
    local stratArg = type(opts) == "table" and opts.strat or nil
    local harmsArg = type(opts) == "table" and opts.harms or nil
    local warsCache = (type(opts) == "table" and type(opts._wars) == "table") and opts._wars or nil
    local openMap, openList, histWars
    if warsCache then
        openMap, openList, histWars = warsCache.openMap, warsCache.openList, warsCache.histWars
    else
        openMap, openList, histWars = collectWars(st.warLedgers)
    end

    local pk = pairKey(obs, tgt)
    local hasBorder
    if type(opts) == "table" and opts.sharesBorder ~= nil then
        hasBorder = (opts.sharesBorder == true)
    elseif type(opts) == "table" and type(opts._borderPairs) == "table" then
        hasBorder = (pk ~= "" and opts._borderPairs[pk] == true)
    else
        hasBorder = sharesBorder(obs, tgt, bordersArg)
    end
    local atWarNow = (openMap[pk] ~= nil)
    local pastWar = false
    local lostWarToTgt = false
    for _, we in ipairs(histWars) do
        local k = pairKey(we.aFac, we.bFac)
        if k == pk then
            pastWar = true
            if warWinner(we) == tgt then lostWarToTgt = true end
        end
    end

    -- Shared war against a common third party also raises mutual awareness
    local sharedWar = false
    local obsEnemies, tgtEnemies = {}, {}
    for _, we in ipairs(openList) do
        local af, bf = normFac(we.aFac), normFac(we.bFac)
        if af == obs then obsEnemies[bf] = true elseif bf == obs then obsEnemies[af] = true end
        if af == tgt then tgtEnemies[bf] = true elseif bf == tgt then tgtEnemies[af] = true end
    end
    for enemy in pairs(obsEnemies) do
        if tgtEnemies[enemy] then sharedWar = true; break end
    end

    local rel = (type(opts) == "table" and opts.rel ~= nil)
        and tonumber(opts.rel)
        or getRelation(obs, tgt, stratArg)
    local hasSpy = observerHasIntel(obs, tgt, opts)
    local recentPublicConq = observerHasRecentConquest(st.conquests, tgt, now)
    local knownToObs = false
    if type(opts) == "table" and opts.knowledge ~= nil then
        -- Explicit numeric knowledge override allowed in pure unit computation
        knownToObs = (tonumber(opts.knowledge) or 0) > 0
    elseif obs == "player" then
        knownToObs = tgtRow.known or knownToPlayerFromRoles(tgt) or hasBorder or atWarNow or pastWar or hasSpy or (rel ~= nil and math.abs(rel) >= 0.10) or (type(opts) == "table" and opts.contact == true)
    else
        knownToObs = hasBorder or atWarNow or pastWar or sharedWar or hasSpy or recentPublicConq or (rel ~= nil and math.abs(rel) >= 0.10) or (type(opts) == "table" and opts.contact == true)
    end

    local knowledge = 0.0
    if type(opts) == "table" and opts.knowledge ~= nil then
        knowledge = math.max(0.0, math.min(1.0, tonumber(opts.knowledge) or 0))
    elseif knownToObs then
        if hasSpy or atWarNow then
            knowledge = 1.00
        elseif hasBorder then
            knowledge = 0.85
        elseif sharedWar or pastWar then
            knowledge = 0.70
        elseif recentPublicConq then
            knowledge = 0.60
        elseif rel ~= nil and math.abs(rel) >= 0.10 then
            knowledge = 0.50
        elseif tgtRow.known or (type(opts) == "table" and opts.contact == true) then
            knowledge = 0.45
        end
    end

    local basePower = round2(math.max(tgtRow.milShare, tgtRow.powerShare) * 100 + tgtRow.conquests14d * 2.5 + tgtRow.warsWon * 3.0)

    if knowledge <= 0 then
        return {
            available = true,
            eligible = true,
            observer = obs,
            target = tgt,
            threat = 0,
            alarming = false,
            alarmThreshold = round2(pIdx.preset.alarmMilShare * 100),
            components = {
                basePower = basePower,
                knowledge = 0,
                proximity = 1.0,
                history = 1.0,
                lens = 1.0,
                lensTag = "fog_of_war",
                alarmMult = pIdx.preset.perceptionMult,
                hasBorder = hasBorder,
                atWarNow = atWarNow,
                grievances = 0,
            },
        }
    end

    local proximity = 1.0
    if hasBorder then proximity = proximity + 0.35 end
    if atWarNow then proximity = proximity + 0.30 end
    if tgtRow.unitingOnly and hasBorder then proximity = proximity + 0.15 end
    proximity = round2(proximity)

    local grievances = grievancesCount(obs, tgt, harmsArg, type(opts) == "table" and opts._harmsByObs or nil)
    local history = 1.0 + math.min(0.45, grievances * 0.12)
    if lostWarToTgt then history = history + 0.25 elseif pastWar then history = history + 0.10 end
    if rel ~= nil then
        if rel <= -0.5 then
            history = history + 0.25
        elseif rel <= -0.1 then
            history = history + 0.15
        elseif rel >= 0.25 and grievances == 0 and not atWarNow and not lostWarToTgt then
            history = math.max(0.75, history - 0.20)
        end
    end
    history = round2(history)

    local lens, lensTag, cons = constitutionLens(obs, obsRow, tgtRow)
    local alarmMult = pIdx.preset.perceptionMult
    local threat = round2(basePower * knowledge * proximity * history * lens * alarmMult)
    local threshold = round2(pIdx.preset.alarmMilShare * 100)

    return {
        available = true,
        eligible = true,
        observer = obs,
        target = tgt,
        threat = threat,
        alarming = (threat >= threshold),
        alarmThreshold = threshold,
        unitingOnlyTarget = tgtRow.unitingOnly == true,
        constitutionCheck = cons and cons.check or nil,
        constitutionBinds = cons and cons.binds or nil,
        components = {
            basePower = basePower,
            knowledge = round2(knowledge),
            proximity = proximity,
            history = history,
            lens = lens,
            lensTag = lensTag,
            alarmMult = alarmMult,
            hasBorder = hasBorder,
            atWarNow = atWarNow,
            pastWar = pastWar,
            sharedWar = sharedWar,
            grievances = grievances,
            hasSpy = hasSpy,
        },
    }
end

function A.CoalitionPerceivedThreat(observerFac, targetFac)
    return A.CoalitionPerceivedThreatCompute(observerFac, targetFac)
end

function A.CoalitionThreatMatrix(opts)
    local pIdx = (type(opts) == "table" and type(opts.powerIndex) == "table")
        and opts.powerIndex
        or A.CoalitionPowerCompute(type(opts) == "table" and opts.state or nil)
    if not pIdx.available then
        return {
            available = false,
            reason = pIdx.reason,
            mode = pIdx.mode,
            alarm = pIdx.alarm,
            preset = pIdx.preset,
            targets = {},
            matrix = {},
        }
    end

    local targets = {}
    local matrix = {}
    local observers = {}
    for _, row in ipairs(pIdx.list) do
        if row.eligibleMember then observers[#observers + 1] = row.fac end
    end

    local filterTgt = (type(opts) == "table" and opts.target ~= nil) and normFac(opts.target) or ""
    local stateArg = type(opts) == "table" and opts.state or nil
    local st = type(stateArg) == "table" and stateArg or ensureState()
    local bordersArg = type(opts) == "table" and opts.borders or st.borders
    local openMap, openList, histWars = collectWars(st.warLedgers)
    local warsCache = { openMap = openMap, openList = openList, histWars = histWars }
    local borderPairs = {}
    local bmap = type(bordersArg) == "table" and bordersArg or ((A._coalition or {}).borders or {})
    for _, sec in pairs(bmap) do
        if type(sec) == "table" then
            local o = normFac(sec.owner)
            if o ~= "" and type(sec.nbrs) == "table" then
                for nbr, flag in pairs(sec.nbrs) do
                    if flag and type(nbr) == "string" and nbr ~= "" and nbr == normFac(nbr) then
                        local k = (o < nbr) and (o .. ":" .. nbr) or (nbr .. ":" .. o)
                        borderPairs[k] = true
                    end
                end
            end
        end
    end
    local harmsByObs = {}

    for _, tRow in ipairs(pIdx.list) do
        if tRow.eligibleTarget and (filterTgt == "" or tRow.fac == filterTgt) then
            local tFac = tRow.fac
            local perObs = {}
            local alarmed = {}
            for _, obsFac in ipairs(observers) do
                if obsFac ~= tFac then
                    local res = A.CoalitionPerceivedThreatCompute(obsFac, tFac, {
                        powerIndex = pIdx,
                        state = stateArg,
                        borders = bordersArg,
                        strat = type(opts) == "table" and opts.strat or nil,
                        harms = type(opts) == "table" and opts.harms or nil,
                        _wars = warsCache,
                        _borderPairs = borderPairs,
                        _harmsByObs = harmsByObs,
                    })
                    perObs[obsFac] = res
                    if res.alarming then
                        alarmed[#alarmed + 1] = res
                    end
                end
            end
            table.sort(alarmed, function(a, b)
                if a.threat ~= b.threat then return a.threat > b.threat end
                return a.observer < b.observer
            end)
            matrix[tFac] = perObs
            targets[#targets + 1] = {
                fac = tFac,
                power = tRow,
                alarmedObservers = alarmed,
                alarmCount = #alarmed,
                wouldTriggerMurmurs = (#alarmed >= 2),
            }
            if filterTgt ~= "" then break end
        end
    end

    return {
        available = true,
        reason = "ok",
        mode = pIdx.mode,
        alarm = pIdx.alarm,
        preset = pIdx.preset,
        gen = pIdx.gen,
        t = pIdx.t,
        power = pIdx,
        targets = targets,
        matrix = matrix,
    }
end

function A.CoalitionDebugReadout(maxTargets, opts)
    local mat = A.CoalitionThreatMatrix(opts)
    local modeLbl = A.COALITION_MODE_LABELS[mat.mode or 2] or tostring(mat.mode)
    local preset = mat.preset or A.CoalitionAlarmPreset()
    if not mat.available then
        local msg = string.format(
            "COALITION POWER & PERCEPTION (S0 read-only) | mode=%s | alarm=%s | unavailable (%s)",
            modeLbl, tostring(preset.label or "NORMAL"), tostring(mat.reason or "no_data")
        )
        return msg, mat
    end

    local pIdx = mat.power
    local limit = int(maxTargets)
    if limit <= 0 then limit = 5 end
    local lines = {}
    lines[#lines + 1] = string.format(
        "COALITION POWER & PERCEPTION (S0 read-only) | mode=%s | alarm=%s (thresh=%.0f%%) | gen=%d t=%d | totals: mil=%.0f pwr=%.1f",
        modeLbl, tostring(preset.label), (preset.alarmMilShare or 0.35) * 100, int(pIdx.gen), int(pIdx.t),
        tonumber(pIdx.totals.mil) or 0, tonumber(pIdx.totals.power) or 0
    )

    lines[#lines + 1] = "POWER INDEX:"
    for _, row in ipairs(pIdx.list) do
        local flags = ""
        if row.alarming then flags = flags .. " [ALARM]" end
        if row.unitingOnly then flags = flags .. " [UNITING-ONLY]" end
        if not row.eligibleTarget then flags = flags .. " [EXCLUDED]" end
        lines[#lines + 1] = string.format(
            "  %-12s xl=%d l=%d m=%d sec=%d stn=%d c14=%.1f wins=%d | mil=%.0f (%.1f%%) pwr=%.1f (%.1f%%)%s",
            row.fac, row.xl, row.l, row.m, row.sec, row.stn, row.conquests14d, row.warsWon,
            row.mil, row.milShare * 100, row.power, row.powerShare * 100, flags
        )
    end

    lines[#lines + 1] = "PERCEIVED THREATS:"
    local shown = 0
    for _, tEntry in ipairs(mat.targets) do
        if shown >= limit then break end
        shown = shown + 1
        local row = tEntry.power
        local perList = {}
        for _, obsRow in pairs(mat.matrix[tEntry.fac] or {}) do
            perList[#perList + 1] = obsRow
        end
        table.sort(perList, function(a, b)
            if a.threat ~= b.threat then return a.threat > b.threat end
            return a.observer < b.observer
        end)
        lines[#lines + 1] = string.format(
            "  target=%s (mil=%.1f%%, alarmed_observers=%d%s):",
            tEntry.fac, row.milShare * 100, tEntry.alarmCount,
            tEntry.wouldTriggerMurmurs and ", >=2 S1-threshold" or ""
        )
        local nObs = 0
        for _, r in ipairs(perList) do
            if r.threat > 0 or nObs < 2 then
                nObs = nObs + 1
                local c = r.components or {}
                lines[#lines + 1] = string.format(
                    "    <- %-12s threat=%.2f (k=%.2f prox=%.2f hist=%.2f lens=%.2f %s)%s",
                    r.observer, r.threat, tonumber(c.knowledge) or 0, tonumber(c.proximity) or 1,
                    tonumber(c.history) or 1, tonumber(c.lens) or 1, tostring(c.lensTag or "?"),
                    r.alarming and " [ALARM]" or ""
                )
            end
        end
    end

    return table.concat(lines, "\n"), mat
end

-- ---------------------------------------------------------------- event & store wiring
A.GuardStore(TOKEN, saveSt, hydrateSt)

if RegisterEvent then
    RegisterEvent("AIChat.coalition_md_ready", function(_, p) A.CoalitionOnMdReady(p) end)
    RegisterEvent("AIChat.coalition_power_begin", function(_, p) A.CoalitionOnPowerBegin(p) end)
    RegisterEvent("AIChat.coalition_power_row", function(_, p) A.CoalitionOnPowerRow(p) end)
    RegisterEvent("AIChat.coalition_power_done", function(_, p) A.CoalitionOnPowerDone(p) end)
    RegisterEvent("AIChat.sector_roles_sec", function(_, p) A.CoalitionOnSector(p) end)
    RegisterEvent("AIChat.sector_roles_flip", function(_, p) A.CoalitionOnSectorFlip(p) end)
    RegisterEvent("AIChat.world_event", function(_, p) A.CoalitionOnWorldEvent(p) end)
end

log("aic_coalition.lua loaded")
