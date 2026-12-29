-- aic_safepass.lua - SPEC-SAFE-PASSAGE-PACTS-1 Slices S0+S1 (#192):
-- Versioned safe-passage pact ledger (SAFEPASS_V = 1, StoreCard via GuardStore), covering
-- customs_pass, pirate_truce, and blockade_pass contracts. Provides deterministic pricing
-- and duration scaling, breach 6h lockout + future fee surcharge, expiry pruning,
-- p_safePassage (2=REALMS+CORSAIRS, 1=REALMS ONLY, 0=OFF) mode gate, compact O(1)
-- global.$aicSafePass lookup builder + safepass_sync MD projection, HarmRecord / TreasuryMove /
-- EventBus hooks, MD breach/relation/prune listeners, and read-only SafePassList/SafePassSummary getters.
-- Pure ASCII in all literals and comments. Zero LLM calls here; never touches vanilla flags.

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(m)
    if DebugError then DebugError("[AICHAT][SAFEPASS] " .. tostring(m)) end
end

local function ledgerLog(m)
    if DebugError then DebugError("AIC LEDGER " .. tostring(m)) end
end

local okffi, ffi = pcall(require, "ffi")
local C = okffi and ffi.C or nil
local function cdef(d) if okffi then pcall(ffi.cdef, d) end end
cdef("typedef uint64_t UniverseID;")
cdef("uint32_t GetNumAllFactionShips(const char* factionid);")
cdef("uint32_t GetAllFactionShips(UniverseID* result, uint32_t resultlen, const char* factionid);")
cdef("UniverseID GetPlayerOccupiedShipID(void);")

local TOKEN = "aic_safepass"
A.SAFEPASS_V = 1
A.SAFEPASS = A.SAFEPASS or { mode = 2 }   -- 2 = REALMS + CORSAIRS, 1 = REALMS ONLY, 0 = OFF

A.SAFEPASS_CORSAIRS = {
    scaleplate = true,
    hatikvah = true,
    buccaneers = true,
    yaki = true,
    fallensplit = true,
    scavenger = true,
    loanshark = true,
}

-- Non-claimspace syndicates whose Pay_credit receipts go into aic_treasury._treasL.recv (cen = 0)
A.SAFEPASS_SYNDICATE_NOCLAIM = {
    scaleplate = true,
    buccaneers = true,
    yaki = true,
    scavenger = true,
    loanshark = true,
}

A.SAFEPASS_EXCLUDED = {
    xenon = true,
    khaak = true,
    criminal = true,
    smuggler = true,
    civilian = true,
    visitor = true,
    ownerless = true,
}

A.SAFEPASS_LIMITS = {
    minDurationS = 3600,
    defaultDurationS = 14400,
    longDurationS = 43200,
    maxDurationS = 43200,
    minRealmRelation = -0.05,
    minPirateRelation = -0.25,
    hostileRealmDrop = -0.10,
    hostilePirateDrop = -0.25,
    breachCooldownS = 21600,
    breachSurchargeStep = 0.25,
    maxBreachSurcharge = 1.00,
    baseCustomsShip = 35000,
    baseCustomsFleet = 120000,
    basePirateShip = 50000,
    basePirateFleet = 160000,
    baseBlockadeShip = 60000,
    baseBlockadeFleet = 200000,
    twelveHourMult = 2.50,
    extraShipStep = 8000,
    includedFleetShips = 3,
    maxFleetSurchargeShips = 15,
    allyDiscount = 0.85,
    neutralMarkup = 1.15,
    minMult = 0.80,
    maxMult = 1.25,
    minFee = 10000,
    maxFee = 10000000,
    activeCap = 32,
    historyCap = 40,
}

local VALID_KINDS = {
    customs_pass = true,
    pirate_truce = true,
    blockade_pass = true,
}

local TERMINAL_STATES = {
    expired = true,
    breached = true,
    revoked = true,
    cancelled = true,
}

local function trim(v)
    local s = tostring(v == nil and "" or v)
    s = s:gsub("[\r\n\t]", " "):gsub("[^\32-\126]", ""):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    return s
end

local function low(v)
    return trim(v):lower()
end

local function int(v, def)
    local n = tonumber(v)
    if not n then return def or 0 end
    return math.floor(n)
end

local function extractPactId(idOrPact)
    if type(idOrPact) == "table" then return trim(idOrPact.id) end
    if type(idOrPact) == "string" then return trim(idOrPact) end
    return ""
end

local function parsePipeKV(str)
    local out = {}
    local s = tostring(str or "")
    for part in s:gmatch("[^|]+") do
        local k, v = part:match("^([^=]+)=(.*)$")
        if k then out[trim(k)] = v end
    end
    return out
end

local function nowSec(override)
    if tonumber(override) then return math.max(0, math.floor(tonumber(override))) end
    local ok, t = pcall(function() return A.GameSeconds and A.GameSeconds() end)
    if ok and tonumber(t) then return math.max(0, math.floor(tonumber(t))) end
    local okC, gt = pcall(function() return GetCurTime and GetCurTime() end)
    if okC and tonumber(gt) then return math.max(0, math.floor(tonumber(gt))) end
    return 0
end

local function breachKey(auth, holder)
    return low(auth) .. "|" .. low(holder)
end

local function newState()
    return {
        v = A.SAFEPASS_V,
        seq = 0,
        active = {},
        history = {},
        breachLocks = {},
        stats = {
            granted = 0,
            expired = 0,
            breached = 0,
            revoked = 0,
            cancelled = 0,
        },
    }
end

A._safepass = A._safepass or newState()
if A._safepassLoaded == nil then A._safepassLoaded = (A.LoadCard == nil) end

local function ensureState()
    if type(A._safepass) ~= "table" then A._safepass = newState() end
    local S = A._safepass
    S.v = A.SAFEPASS_V
    S.seq = math.max(0, int(S.seq, 0))
    S.active = type(S.active) == "table" and S.active or {}
    S.history = type(S.history) == "table" and S.history or {}
    S.breachLocks = type(S.breachLocks) == "table" and S.breachLocks or {}
    S.stats = type(S.stats) == "table" and S.stats or {}
    local defStats = newState().stats
    for k, dv in pairs(defStats) do
        if S.stats[k] == nil then S.stats[k] = dv end
    end
    return S
end
ensureState()

local function clonePact(p)
    if type(p) ~= "table" then return nil end
    return {
        id = trim(p.id),
        kind = low(p.kind),
        state = low(p.state),
        authorityFac = low(p.authorityFac),
        holderFac = low(p.holderFac),
        scope = low(p.scope),
        shipId = trim(p.shipId),
        sectorMacro = trim(p.sectorMacro),
        sector = trim(p.sector),
        startedAt = int(p.startedAt, 0),
        expiresAt = int(p.expiresAt, 0),
        durationS = int(p.durationS, 0),
        fee = math.max(0, int(p.fee, 0)),
        minFee = math.max(0, int(p.minFee, 0)),
        maxFee = math.max(0, int(p.maxFee, 0)),
        cen = int(p.cen, 1),
        pid = trim(p.pid),
        paid = (p.paid == true),
        settled = (p.settled == true),
        settlementError = trim(p.settlementError),
        reason = trim(p.reason),
        endedAt = int(p.endedAt, 0),
    }
end

local function trimHistory(S)
    local cap = math.max(1, int(A.SAFEPASS_LIMITS.historyCap, 40))
    while #S.history > cap do
        table.remove(S.history, 1)
    end
end

local function save()
    local S = ensureState()
    if S.holdFutureSv then return false end
    if not A.StoreCard then return false end
    local card = (A.NewCard and A.NewCard()) or {}
    card.sv = A.SAFEPASS_V
    card.mode = A.SafePassMode()
    card.seq = S.seq
    card.stats = {
        granted = int(S.stats.granted, 0),
        expired = int(S.stats.expired, 0),
        breached = int(S.stats.breached, 0),
        revoked = int(S.stats.revoked, 0),
        cancelled = int(S.stats.cancelled, 0),
    }
    card.active = {}
    for id, p in pairs(S.active) do
        local cp = clonePact(p)
        if cp and cp.id ~= "" then card.active[id] = cp end
    end
    card.history = {}
    for i = 1, #S.history do
        local hp = clonePact(S.history[i])
        if hp then card.history[#card.history + 1] = hp end
    end
    card.breachLocks = {}
    for k, b in pairs(S.breachLocks) do
        if type(b) == "table" then
            card.breachLocks[tostring(k)] = {
                authorityFac = low(b.authorityFac),
                holderFac = low(b.holderFac),
                untilAt = int(b.untilAt, 0),
                count = math.max(0, int(b.count, 0)),
                lastReason = trim(b.lastReason),
            }
        end
    end
    return A.StoreCard(TOKEN, card)
end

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

function A.SafePassResetForTest(ready)
    A._safepass = newState()
    A.SAFEPASS = { mode = 2 }
    if ready ~= nil then
        A._safepassLoaded = (ready == true)
    else
        A._safepassLoaded = (A.LoadCard == nil)
    end
    A._safepassHydrated = (A._safepassLoaded == true) and true or nil
    return A._safepass
end

local function mergeLoadedCard(card)
    local S = ensureState()
    if type(card) ~= "table" then return end
    local sv = tonumber(card.sv)
    if sv and sv > A.SAFEPASS_V then
        S.holdFutureSv = true
        log(string.format("future card sv=%d > supported v%d; holding writes", math.floor(sv), A.SAFEPASS_V))
        return
    end
    S.holdFutureSv = nil
    if card.mode ~= nil then
        local m = int(card.mode, 2)
        if m == 0 or m == 1 or m == 2 then
            A.SAFEPASS.mode = m
        end
    end
    S.seq = math.max(S.seq, int(card.seq, 0))
    if type(card.stats) == "table" then
        for k, v in pairs(card.stats) do
            if S.stats[k] ~= nil then
                S.stats[k] = math.max(int(S.stats[k], 0), int(v, 0))
            end
        end
    end
    if type(card.breachLocks) == "table" then
        for k, b in pairs(card.breachLocks) do
            if type(b) == "table" then
                local ex = S.breachLocks[k]
                if not ex then
                    S.breachLocks[k] = {
                        authorityFac = low(b.authorityFac),
                        holderFac = low(b.holderFac),
                        untilAt = int(b.untilAt, 0),
                        count = math.max(0, int(b.count, 0)),
                        lastReason = trim(b.lastReason),
                    }
                else
                    ex.untilAt = math.max(int(ex.untilAt, 0), int(b.untilAt, 0))
                    ex.count = math.max(int(ex.count, 0), int(b.count, 0))
                    if trim(b.lastReason) ~= "" and ex.lastReason == "" then
                        ex.lastReason = trim(b.lastReason)
                    end
                end
            end
        end
    end
    if type(card.active) == "table" then
        for id, rec in pairs(card.active) do
            if type(rec) == "table" and not S.active[id] then
                local cp = clonePact(rec)
                if cp and cp.id ~= "" and not TERMINAL_STATES[cp.state] then
                    S.active[id] = cp
                end
            end
        end
    end
    if type(card.history) == "table" then
        local seen = {}
        for i = 1, #S.history do
            if S.history[i] and S.history[i].id ~= "" then seen[S.history[i].id] = true end
        end
        local merged = {}
        for i = 1, #card.history do
            local hp = clonePact(card.history[i])
            if hp and hp.id ~= "" and not seen[hp.id] then
                seen[hp.id] = true
                merged[#merged + 1] = hp
            end
        end
        for i = 1, #S.history do
            merged[#merged + 1] = S.history[i]
        end
        S.history = merged
        trimHistory(S)
    end
end

function A.SafePassHydrate()
    if A._safepassHydrated then return end
    if not A.LoadCard then
        A._safepassLoaded = true
        return
    end
    A._safepassHydrated = true
    A.LoadCard(TOKEN, function(card)
        A._safepassLoaded = true
        if type(card) == "table" then
            mergeLoadedCard(card)
        end
        A.SafePassPrune()
        A.SafePassSyncMd()
    end)
end

-- ---------------------------------------------------------------- mode & kind gating

local function clampMode(v, def)
    if v == false then return 0 end
    if v == true then return 2 end
    local n = tonumber(v)
    if not n then return def end
    n = math.floor(n)
    if n <= 0 then return 0 end
    if n == 1 then return 1 end
    return 2
end

function A.SafePassMode()
    if A.TuneDef and A.TuneDef("p_safePassage") and A.TuneGet then
        local ok, tv = pcall(A.TuneGet, "p_safePassage")
        if ok and tv ~= nil then
            return clampMode(tv, 2)
        end
    end
    return clampMode(A.SAFEPASS and A.SAFEPASS.mode, 2)
end

function A.SafePassAllowsKind(kind)
    local k = low(kind)
    if not VALID_KINDS[k] then return false end
    local m = A.SafePassMode()
    if m == 0 then return false end
    if m == 1 then
        return (k == "customs_pass" or k == "blockade_pass")
    end
    return true
end

-- ---------------------------------------------------------------- compact global.$aicSafePass projection

local KIND_PREFIX = {
    customs_pass = "c",
    pirate_truce = "p",
    blockade_pass = "b",
}

local function pactCoverageReady(p)
    if type(p) ~= "table" then return false end
    return (low(p.holderFac) == "player" or int(p.fee, 0) <= 0 or p.settled == true)
end

function A.SafePassBuildLookup(now)
    local m = A.SafePassMode()
    if m == 0 then return {} end
    local ts = nowSec(now)
    local S = ensureState()
    local out = {}

    local function ensureAuth(auth)
        local k = "$" .. low(auth)
        if type(out[k]) ~= "table" then out[k] = {} end
        return out[k]
    end

    for _, p in pairs(S.active) do
        if type(p) == "table" and p.state == "active" and p.expiresAt > ts
           and A.SafePassAllowsKind(p.kind) and pactCoverageReady(p) then
            local authTab = ensureAuth(p.authorityFac)
            local kp = KIND_PREFIX[low(p.kind)]
            local secM = low(p.sectorMacro)
            local secSuf = (secM == "") and "" or ("__" .. secM)
            if p.scope == "fleet" and p.holderFac ~= "" then
                local fk = "$f_" .. p.holderFac
                authTab[fk] = math.max(int(authTab[fk], 0), p.expiresAt)
                if kp then
                    local kfk = "$" .. kp .. "f_" .. p.holderFac .. secSuf
                    authTab[kfk] = math.max(int(authTab[kfk], 0), p.expiresAt)
                end
            elseif p.scope == "ship" and p.shipId ~= "" and p.holderFac ~= "" then
                local shipKey = p.holderFac .. "__" .. p.shipId
                local sk = "$s_" .. shipKey
                authTab[sk] = math.max(int(authTab[sk], 0), p.expiresAt)
                if kp then
                    local ksk = "$" .. kp .. "s_" .. shipKey .. secSuf
                    authTab[ksk] = math.max(int(authTab[ksk], 0), p.expiresAt)
                end
            end
        end
    end

    for _, b in pairs(S.breachLocks) do
        if type(b) == "table" and b.authorityFac ~= "" and int(b.untilAt, 0) > ts then
            local authTab = ensureAuth(b.authorityFac)
            if b.holderFac ~= "" then
                local bhk = "$b_" .. b.holderFac
                authTab[bhk] = math.max(int(authTab[bhk], 0), int(b.untilAt, 0))
            end
            local bak = "$b_" .. b.authorityFac
            authTab[bak] = math.max(int(authTab[bak], 0), int(b.untilAt, 0))
        end
    end

    return out
end

function A.SafePassSerializeMd(now)
    local lookup = A.SafePassBuildLookup(now)
    local authKeys = {}
    for ak, sub in pairs(lookup) do
        if type(sub) == "table" and next(sub) ~= nil then
            authKeys[#authKeys + 1] = ak
        end
    end
    table.sort(authKeys)
    if #authKeys == 0 then return "" end

    local authParts = {}
    for i = 1, #authKeys do
        local ak = authKeys[i]
        local sub = lookup[ak]
        local skeys = {}
        for sk in pairs(sub) do skeys[#skeys + 1] = sk end
        table.sort(skeys)
        local kv = {}
        for j = 1, #skeys do
            kv[#kv + 1] = skeys[j] .. "=" .. tostring(sub[skeys[j]])
        end
        authParts[#authParts + 1] = ak:sub(2) .. ":" .. table.concat(kv, ",")
    end
    return table.concat(authParts, ";")
end

-- Build flat scalar table payload (mode, clear, n, a1..an, k1..kn, e1..en) for md/aic_safepass.xml
function A.SafePassBuildSyncPayload(now)
    local m = A.SafePassMode()
    local pay = { mode = m, clear = (m == 0 and 1 or 0), n = 0 }
    if m <= 0 then
        return pay
    end
    local ts = nowSec(now)
    local lookup = A.SafePassBuildLookup(ts)
    local authKeys = {}
    for ak, sub in pairs(lookup) do
        if type(sub) == "table" and next(sub) ~= nil then
            authKeys[#authKeys + 1] = ak
        end
    end
    table.sort(authKeys)
    local idx = 0
    for i = 1, #authKeys do
        local ak = authKeys[i]
        local auth = ak:sub(2)
        local sub = lookup[ak]
        local skeys = {}
        for sk in pairs(sub) do skeys[#skeys + 1] = sk end
        table.sort(skeys)
        for j = 1, #skeys do
            local sk = skeys[j]
            idx = idx + 1
            pay["a" .. idx] = auth
            pay["k" .. idx] = sk
            pay["e" .. idx] = int(sub[sk], 0)
        end
    end
    local S = ensureState()
    local playerAuth = {}
    for _, p in pairs(S.active) do
        if type(p) == "table" and p.state == "active" and p.expiresAt > ts
           and p.holderFac == "player" and A.SafePassAllowsKind(p.kind) and pactCoverageReady(p) then
            playerAuth[p.authorityFac] = math.max(int(playerAuth[p.authorityFac], 0), int(p.expiresAt, 0))
        end
    end
    local pAuthList = {}
    for auth in pairs(playerAuth) do pAuthList[#pAuthList + 1] = auth end
    table.sort(pAuthList)
    for i = 1, #pAuthList do
        local auth = pAuthList[i]
        idx = idx + 1
        pay["a" .. idx] = auth
        pay["k" .. idx] = "$p_player"
        pay["e" .. idx] = int(playerAuth[auth], 0)
    end
    pay.n = idx
    return pay
end

-- Project active safe-passage state to MD global.$aicSafePass and cache S.lastSync.
function A.SafePassSyncMd(now)
    local S = ensureState()
    local pay = A.SafePassBuildSyncPayload(now)
    local blob = A.SafePassSerializeMd(now)
    S.lastSync = {
        mode = pay.mode,
        clear = pay.clear,
        blob = blob,
        n = pay.n,
        at = nowSec(now),
    }
    if AddUITriggeredEvent then
        pcall(emitUi,  "safepass_sync", pay)
    end
    return blob, pay
end

function A.SafePassLastSync()
    local S = ensureState()
    if type(S.lastSync) ~= "table" then return nil end
    return {
        mode = int(S.lastSync.mode, 0),
        clear = int(S.lastSync.clear, 0),
        blob = tostring(S.lastSync.blob or ""),
        n = int(S.lastSync.n, 0),
        at = int(S.lastSync.at, 0),
    }
end

function A.SafePassSetMode(v, now)
    local m = clampMode(v, 2)
    A.SAFEPASS = A.SAFEPASS or {}
    A.SAFEPASS.mode = m
    if m == 0 then
        A.SafePassClearAll("mode_off", { now = now, skipSync = true })
    elseif m == 1 then
        local S = ensureState()
        local ids = {}
        for id, p in pairs(S.active) do
            if type(p) == "table" and p.kind == "pirate_truce" and not TERMINAL_STATES[p.state] then
                ids[#ids + 1] = id
            end
        end
        table.sort(ids)
        for i = 1, #ids do
            A.SafePassRevoke(ids[i], "realms_only", { now = now, skipSync = true })
        end
    end
    A.SafePassSyncMd(now)
    save()
    return true
end

-- ---------------------------------------------------------------- breach lockout & deterministic pricing

function A.SafePassBreachInfo(authorityFac, holderFac, now)
    local S = ensureState()
    local auth, holder = low(authorityFac), low(holderFac)
    local b = S.breachLocks[breachKey(auth, holder)]
    local ts = nowSec(now)
    if type(b) ~= "table" then
        return { locked = false, untilAt = 0, count = 0, lastReason = "" }
    end
    local untilAt = int(b.untilAt, 0)
    return {
        locked = (untilAt > ts),
        untilAt = untilAt,
        count = math.max(0, int(b.count, 0)),
        lastReason = trim(b.lastReason),
    }
end

function A.SafePassIsBreachLocked(authorityFac, holderFac, now)
    local info = A.SafePassBreachInfo(authorityFac, holderFac, now)
    return info.locked == true
end

function A.SafePassQuote(opts)
    if type(opts) ~= "table" then return nil, "invalid_opts" end
    local L = A.SAFEPASS_LIMITS
    local kind = low(opts.kind ~= nil and opts.kind or "customs_pass")
    if not VALID_KINDS[kind] then return nil, "invalid_kind" end
    if not A.SafePassAllowsKind(kind) then
        return nil, (A.SafePassMode() == 0) and "mode_off" or "realms_only"
    end

    local auth = low(opts.authorityFac)
    local holder = low(opts.holderFac ~= nil and opts.holderFac or "player")
    if auth == "" or auth == "player" or A.SAFEPASS_EXCLUDED[auth] then
        return nil, "invalid_authority"
    end
    if holder == "" or holder == auth or holder == "xenon" or holder == "khaak" or holder == "ownerless" then
        return nil, "invalid_holder"
    end
    if kind == "pirate_truce" and not A.SAFEPASS_CORSAIRS[auth] then
        return nil, "not_corsair"
    end

    local scope = low(opts.scope ~= nil and opts.scope or ((trim(opts.shipId) ~= "") and "ship" or "fleet"))
    if scope ~= "ship" and scope ~= "fleet" then
        return nil, "invalid_scope"
    end

    local dur = (opts.durationS ~= nil) and int(opts.durationS, 0) or L.defaultDurationS
    if dur < L.minDurationS or dur > L.maxDurationS then
        return nil, "invalid_duration"
    end

    local rel = tonumber(opts.relation)
    if rel == nil then rel = 0.0 end
    local minRel = (kind == "pirate_truce") and L.minPirateRelation or L.minRealmRelation
    if rel < minRel then
        return nil, "hostile_relation"
    end

    local ts = nowSec(opts.now)
    local bInfo = A.SafePassBreachInfo(auth, holder, ts)
    if bInfo.locked then
        return nil, "breach_cooldown"
    end

    local base
    if kind == "customs_pass" then
        base = (scope == "fleet") and L.baseCustomsFleet or L.baseCustomsShip
    elseif kind == "pirate_truce" then
        base = (scope == "fleet") and L.basePirateFleet or L.basePirateShip
    else
        base = (scope == "fleet") and L.baseBlockadeFleet or L.baseBlockadeShip
    end

    if scope == "fleet" then
        local fleetCount = math.max(1, int(opts.fleetCount, L.includedFleetShips))
        local extraShips = math.max(0, math.min(fleetCount, L.includedFleetShips + L.maxFleetSurchargeShips) - L.includedFleetShips)
        base = base + extraShips * L.extraShipStep
    end

    local durMult = (dur == L.longDurationS) and L.twelveHourMult or (dur / L.defaultDurationS)
    local relMult = 1.0
    if rel >= 0.20 then
        relMult = L.allyDiscount
    elseif rel < 0.02 then
        relMult = L.neutralMarkup
    end
    local breachMult = 1.0 + math.min(L.maxBreachSurcharge, (bInfo.count or 0) * L.breachSurchargeStep)

    local rawFee = base * durMult * relMult * breachMult
    local fee = math.max(L.minFee, math.min(L.maxFee, math.floor(rawFee + 0.5)))
    local minFee = math.max(L.minFee, math.min(L.maxFee, math.floor(fee * L.minMult)))
    local maxFee = math.max(minFee, math.min(L.maxFee, math.floor(fee * L.maxMult)))

    if holder ~= "player" and A.TREASURY_ENABLED and A.TreasuryPic and A.TreasuryPower then
        local pic = A.TreasuryPic(holder)
        if pic then
            local ent = A.TreasuryEntry and A.TreasuryEntry(holder) or nil
            local power = A.TreasuryPower(pic, nil, ent)
            if tonumber(power) then
                power = math.max(0, math.floor(tonumber(power)))
                if power < minFee then
                    return nil, "insufficient_treasury"
                end
                maxFee = math.min(maxFee, power)
                fee = math.min(fee, maxFee)
                fee = math.max(minFee, fee)
            end
        end
    end

    if holder == "player" and opts.playerCredits ~= nil and tonumber(opts.playerCredits) < fee then
        return nil, "insufficient_credits"
    end

    local cen = A.SAFEPASS_SYNDICATE_NOCLAIM[auth] and 0 or 1
    return {
        fee = fee,
        minFee = minFee,
        maxFee = maxFee,
        durationS = dur,
        scope = scope,
        cen = cen,
        surcharge = breachMult,
    }
end

-- ---------------------------------------------------------------- coverage, lifecycle & consumers

local function emitBus(p, actor, peer, what, ts)
    if not (A.BusEmit and type(p) == "table") then return end
    local vis = (p.state == "breached") and "public" or "faction"
    pcall(A.BusEmit, {
        type = "promise",
        subtype = "safepass_" .. tostring(p.state or "update"),
        source = "safepass",
        who = actor,
        target = peer,
        where = p.sector ~= "" and p.sector or p.sectorMacro,
        when = nowSec(ts),
        what = what,
        vis = vis,
        act = true,
        meta = {
            pact_id = p.id,
            kind = p.kind,
            scope = p.scope,
            fee = p.fee,
        },
    })
end

local function moveToHistory(S, p)
    S.active[p.id] = nil
    S.history[#S.history + 1] = clonePact(p)
    trimHistory(S)
end

local function countActive(S)
    local n = 0
    for _, p in pairs(S.active) do
        if type(p) == "table" and not TERMINAL_STATES[p.state] then n = n + 1 end
    end
    return n
end

local function purposeAllowedForFleet(kind, purpose)
    if kind == "pirate_truce" then return true end
    local pu = low(purpose)
    if pu == "" then return true end
    return (pu == "trade" or pu == "mine")
end

function A.SafePassIsCovered(authorityFac, holderFac, shipId, purpose, sectorMacro, now)
    if A.SafePassMode() == 0 then return false, "mode_off" end
    local auth, holder = low(authorityFac), low(holderFac)
    local sid = trim(shipId)
    local secM = low(sectorMacro)
    local ts = nowSec(now)
    if A.SafePassIsBreachLocked(auth, holder, ts) then
        return false, "breach_locked"
    end

    local S = ensureState()
    local sawWrongPurpose = false
    local sawUnsettled = false
    for _, p in pairs(S.active) do
        if type(p) == "table" and p.state == "active" and p.expiresAt > ts
           and p.authorityFac == auth and p.holderFac == holder and A.SafePassAllowsKind(p.kind) then
            local secOk = (p.sectorMacro == "" or secM == "" or low(p.sectorMacro) == secM)
            if secOk then
                if p.scope == "ship" and sid ~= "" and p.shipId == sid then
                    if pactCoverageReady(p) then
                        return true, clonePact(p)
                    else
                        sawUnsettled = true
                    end
                elseif p.scope == "fleet" then
                    if purposeAllowedForFleet(p.kind, purpose) then
                        if pactCoverageReady(p) then
                            return true, clonePact(p)
                        else
                            sawUnsettled = true
                        end
                    else
                        sawWrongPurpose = true
                    end
                end
            end
        end
    end
    if sawUnsettled then return false, "unsettled" end
    if sawWrongPurpose then return false, "wrong_purpose" end
    return false, "not_covered"
end

local function snapFacTreas(fac)
    local s = { hasEntR = false, entRef = nil, rawNum = nil, rawHasR = false, rawR = nil, hasPend = false, hadPendKey = false, pendVal = nil }
    if type(A.TreasuryEntry) == "function" then
        local ok, e = pcall(A.TreasuryEntry, fac)
        if ok and type(e) == "table" and e.r ~= nil then
            s.hasEntR = true
            s.entRef = e
            s.entR = e.r
        end
    end
    if type(A._treas) == "table" then
        if type(A._treas[fac]) == "number" then
            s.rawNum = A._treas[fac]
        elseif type(A._treas[fac]) == "table" and A._treas[fac].r ~= nil then
            s.rawHasR = true
            s.rawR = A._treas[fac].r
        end
    end
    if type(A._treasL) == "table" and type(A._treasL.pend) == "table" then
        s.hasPend = true
        s.hadPendKey = (A._treasL.pend[fac] ~= nil)
        s.pendVal = A._treasL.pend[fac]
    end
    return s
end

local function restoreFacTreas(fac, s)
    if type(s) ~= "table" then return end
    if s.hasEntR and type(s.entRef) == "table" then
        s.entRef.r = s.entR
    end
    if type(A._treas) == "table" then
        if s.rawNum ~= nil then
            A._treas[fac] = s.rawNum
        elseif s.rawHasR and type(A._treas[fac]) == "table" then
            A._treas[fac].r = s.rawR
        end
    end
    if s.hasPend and type(A._treasL) == "table" and type(A._treasL.pend) == "table" then
        if s.hadPendKey then
            A._treasL.pend[fac] = s.pendVal
        else
            A._treasL.pend[fac] = nil
        end
    end
end

local function trySettleMove(payer, payee, amount, reason)
    if type(A.TreasuryAtomicMove) == "function" then
        return A.TreasuryAtomicMove(payer, payee, amount, reason, true)
    end
    if type(A.TreasuryMove) ~= "function" then
        return false, "treasury_unavailable"
    end
    local snapPay = snapFacTreas(payer)
    local snapRec = snapFacTreas(payee)
    local ok, res = pcall(A.TreasuryMove, payer, payee, amount, reason, true)
    if not ok or res == false then
        restoreFacTreas(payer, snapPay)
        restoreFacTreas(payee, snapRec)
        return false, ok and "treasury_rejected" or tostring(res or "treasury_error")
    end
    return true, nil
end

function A.SafePassCanGrant(spec)
    if type(spec) ~= "table" then return false, "invalid_spec" end
    local q, qErr = A.SafePassQuote(spec)
    if not q then return false, qErr end

    local kind = low(spec.kind ~= nil and spec.kind or "customs_pass")
    local auth = low(spec.authorityFac)
    local holder = low(spec.holderFac ~= nil and spec.holderFac or "player")
    local sid = trim(spec.shipId)
    if q.scope == "ship" and sid == "" then
        return false, "missing_ship_id"
    end

    local fee = (spec.fee ~= nil) and int(spec.fee, q.fee) or q.fee
    if fee < q.minFee or fee > q.maxFee then
        return false, "fee_out_of_bounds"
    end
    if holder == "player" and spec.playerCredits ~= nil and tonumber(spec.playerCredits) < fee then
        return false, "insufficient_credits"
    end

    local S = ensureState()
    local secM = trim(spec.sectorMacro)
    local dupIds = {}
    for id, ex in pairs(S.active) do
        if type(ex) == "table" and ex.kind == kind and ex.authorityFac == auth and ex.holderFac == holder
           and ex.scope == q.scope and ex.shipId == sid and low(ex.sectorMacro) == low(secM) then
            dupIds[#dupIds + 1] = id
        end
    end
    if #dupIds == 0 and countActive(S) >= A.SAFEPASS_LIMITS.activeCap then
        return false, "active_cap"
    end

    return true, {
        quote = q,
        kind = kind,
        auth = auth,
        holder = holder,
        sid = sid,
        secM = secM,
        fee = fee,
        dupIds = dupIds,
    }
end

function A.SafePassGrant(spec)
    local okCan, canRes = A.SafePassCanGrant(spec)
    if not okCan then return nil, canRes end

    local q = canRes.quote
    local kind = canRes.kind
    local auth = canRes.auth
    local holder = canRes.holder
    local sid = canRes.sid
    local secM = canRes.secM
    local fee = canRes.fee
    local dupIds = canRes.dupIds

    local S = ensureState()
    local ts = nowSec(spec.now)

    local nextSeq = S.seq + 1
    local pid = "SP" .. tostring(nextSeq)
    local preSettled = false
    if holder ~= "player" and fee > 0 and spec.settleNow ~= false then
        local settledOk, settleErr = trySettleMove(holder, auth, fee, "safe-passage pact " .. pid)
        if not settledOk then
            log(string.format("GRANT_ABORT %s auth=%s holder=%s reason=settlement_failed err=%s",
                pid, auth, holder, trim(settleErr)))
            return nil, "settlement_failed"
        end
        preSettled = true
    end

    for i = 1, #dupIds do
        local old = S.active[dupIds[i]]
        if old then
            old.state = "cancelled"
            old.reason = "renewed"
            old.endedAt = ts
            moveToHistory(S, old)
        end
    end

    S.seq = nextSeq
    local pact = {
        id = pid,
        kind = kind,
        state = "active",
        authorityFac = auth,
        holderFac = holder,
        scope = q.scope,
        shipId = sid,
        sectorMacro = secM,
        sector = trim(spec.sector),
        startedAt = ts,
        expiresAt = ts + q.durationS,
        durationS = q.durationS,
        fee = fee,
        minFee = q.minFee,
        maxFee = q.maxFee,
        cen = q.cen,
        pid = trim(spec.pid),
        paid = (spec.paid ~= false),
        settled = preSettled,
        settlementError = "",
        reason = "",
        endedAt = 0,
    }

    S.active[pid] = pact
    S.stats.granted = S.stats.granted + 1
    log(string.format("GRANT %s kind=%s auth=%s holder=%s scope=%s dur=%d fee=%d cen=%d",
        pid, kind, auth, holder, q.scope, q.durationS, fee, q.cen))
    ledgerLog(string.format("SAFEPASS %s GRANTED %s -> %s kind=%s fee=%d", pid, auth, holder, kind, fee))
    emitBus(pact, holder, auth,
        string.format("Safe-passage %s (%s) granted by %s for %s", pid, kind, auth, holder), ts)
    if not spec.skipSync then A.SafePassSyncMd(ts) end
    save()
    return clonePact(pact)
end

function A.SafePassSettle(idOrPact, opts)
    local pid = extractPactId(idOrPact)
    if pid == "" then return nil, "invalid_id" end
    local S = ensureState()
    local p = S.active[pid]
    if not p then return nil, "not_found" end
    opts = type(opts) == "table" and opts or {}
    local ts = nowSec(opts.now)
    if TERMINAL_STATES[p.state] or p.state ~= "active" or (int(p.expiresAt, 0) > 0 and ts >= int(p.expiresAt, 0)) then
        return nil, "invalid_state"
    end
    if low(p.holderFac) == "player" or int(p.fee, 0) <= 0 or p.settled == true then
        return clonePact(p)
    end
    local settledOk, settleErr = trySettleMove(p.holderFac, p.authorityFac, p.fee, "safe-passage pact " .. p.id)
    if not settledOk then
        p.settlementError = trim(settleErr or "settlement_failed")
        if p.settlementError == "" then p.settlementError = "settlement_failed" end
        save()
        return nil, "settlement_failed"
    end
    p.settled = true
    p.settlementError = ""
    if not opts.skipSync then A.SafePassSyncMd(ts) end
    save()
    return clonePact(p)
end

function A.SafePassPrune(now)
    local ts = nowSec(now)
    local S = ensureState()
    local ids = {}
    for id, p in pairs(S.active) do
        if type(p) == "table" and not TERMINAL_STATES[p.state] and ts >= int(p.expiresAt, 0) then
            ids[#ids + 1] = id
        end
    end
    table.sort(ids)
    local n = 0
    for i = 1, #ids do
        local p = S.active[ids[i]]
        if p then
            p.state = "expired"
            p.reason = "expired"
            p.endedAt = ts
            S.stats.expired = S.stats.expired + 1
            log(string.format("EXPIRED %s (%s) auth=%s holder=%s", p.id, p.kind, p.authorityFac, p.holderFac))
            emitBus(p, p.authorityFac, p.holderFac,
                string.format("Safe-passage pact %s with %s expired", p.id, p.authorityFac), ts)
            moveToHistory(S, p)
            n = n + 1
        end
    end
    if n > 0 then
        A.SafePassSyncMd(ts)
        save()
    end
    return n
end

function A.SafePassBreach(idOrFilter, reason, opts)
    local S = ensureState()
    opts = type(opts) == "table" and opts or {}
    local ts = nowSec(opts.now)
    local rsn = trim(reason ~= nil and reason or "breach")
    local targets = {}

    if type(idOrFilter) == "string" then
        local p = S.active[trim(idOrFilter)]
        if p and not TERMINAL_STATES[p.state] then targets[1] = p end
    elseif type(idOrFilter) == "table" then
        local auth = low(idOrFilter.authorityFac)
        local holder = low(idOrFilter.holderFac)
        local ids = {}
        for id, p in pairs(S.active) do
            if type(p) == "table" and not TERMINAL_STATES[p.state] then
                if (auth == "" or p.authorityFac == auth) and (holder == "" or p.holderFac == holder) then
                    ids[#ids + 1] = id
                end
            end
        end
        table.sort(ids)
        for i = 1, #ids do targets[#targets + 1] = S.active[ids[i]] end
    end

    local auth = type(idOrFilter) == "table" and low(idOrFilter.authorityFac) or ""
    local holder = type(idOrFilter) == "table" and low(idOrFilter.holderFac) or ""
    if #targets > 0 then
        auth = targets[1].authorityFac
        holder = targets[1].holderFac
    end
    if auth == "" or holder == "" then return 0 end

    local count = 0
    for i = 1, #targets do
        local p = targets[i]
        p.state = "breached"
        p.reason = rsn
        p.endedAt = ts
        S.stats.breached = S.stats.breached + 1
        log(string.format("BREACH %s auth=%s holder=%s reason=%s", p.id, p.authorityFac, p.holderFac, rsn))
        ledgerLog(string.format("SAFEPASS %s BREACHED %s -> %s reason=%s", p.id, p.holderFac, p.authorityFac, rsn))
        emitBus(p, p.holderFac, p.authorityFac,
            string.format("Safe-passage pact %s breached (%s)", p.id, rsn), ts)
        moveToHistory(S, p)
        count = count + 1
    end

    local bKey = breachKey(auth, holder)
    local ex = S.breachLocks[bKey] or { authorityFac = auth, holderFac = holder, untilAt = 0, count = 0, lastReason = "" }
    ex.untilAt = math.max(int(ex.untilAt, 0), ts + A.SAFEPASS_LIMITS.breachCooldownS)
    ex.count = int(ex.count, 0) + 1
    ex.lastReason = rsn
    S.breachLocks[bKey] = ex

    local harmKind = (low(rsn):find("contraband", 1, true) or low(rsn):find("smuggl", 1, true)) and "smuggling" or "demand_broken"
    local sectorName = (#targets > 0 and targets[1].sector ~= "") and targets[1].sector or trim(opts.sector)
    if A.HarmRecord and holder ~= "" and auth ~= "" and holder ~= auth then
        pcall(A.HarmRecord, {
            k = harmKind,
            by = holder,
            on = auth,
            w = sectorName ~= "" and sectorName or nil,
            src = "lua:safepass",
            vs = 1,
            dk = "safepass:" .. auth .. ":" .. holder .. ":" .. tostring(ex.count),
        })
    end

    if not opts.skipSync then A.SafePassSyncMd(ts) end
    save()
    return count
end

function A.SafePassRevoke(idOrPact, reason, opts)
    local pid = extractPactId(idOrPact)
    if pid == "" then return nil, "invalid_id" end
    local S = ensureState()
    local p = S.active[pid]
    if not p or TERMINAL_STATES[p.state] then return nil, "not_found" end
    opts = type(opts) == "table" and opts or {}
    local ts = nowSec(opts.now)
    p.state = (opts.asCancel == true) and "cancelled" or "revoked"
    p.reason = trim(reason ~= nil and reason or "revoked")
    p.endedAt = ts
    if p.state == "cancelled" then
        S.stats.cancelled = S.stats.cancelled + 1
    else
        S.stats.revoked = S.stats.revoked + 1
    end
    log(string.format("%s %s reason=%s", p.state:upper(), p.id, p.reason))
    emitBus(p, p.authorityFac, p.holderFac,
        string.format("Safe-passage pact %s %s (%s)", p.id, p.state, p.reason), ts)
    moveToHistory(S, p)
    if not opts.skipSync then A.SafePassSyncMd(ts) end
    save()
    return clonePact(p)
end

function A.SafePassClearAll(reason, opts)
    local S = ensureState()
    local ids = {}
    for id, p in pairs(S.active) do
        if type(p) == "table" and not TERMINAL_STATES[p.state] then ids[#ids + 1] = id end
    end
    table.sort(ids)
    opts = type(opts) == "table" and opts or {}
    local r = trim(reason ~= nil and reason or "mode_off")
    local n = 0
    for i = 1, #ids do
        local res = A.SafePassRevoke(ids[i], r, { now = opts.now, asCancel = true, skipSync = true })
        if res then n = n + 1 end
    end
    if not opts.skipSync then A.SafePassSyncMd(opts.now) end
    save()
    return n
end

function A.SafePassOnRelationCheck(facA, facB, rel, now)
    local r = tonumber(rel)
    if not r then return 0 end
    local a, b = low(facA), low(facB)
    if a == "" or b == "" then return 0 end
    local S = ensureState()
    local ids = {}
    for id, p in pairs(S.active) do
        if type(p) == "table" and not TERMINAL_STATES[p.state] then
            local pairMatch = (p.authorityFac == a and p.holderFac == b) or (p.authorityFac == b and p.holderFac == a)
            if pairMatch then
                local floorRel = (p.kind == "pirate_truce") and A.SAFEPASS_LIMITS.hostilePirateDrop or A.SAFEPASS_LIMITS.hostileRealmDrop
                if r <= floorRel then
                    ids[#ids + 1] = id
                end
            end
        end
    end
    table.sort(ids)
    local count = 0
    for i = 1, #ids do
        if A.SafePassRevoke(ids[i], "hostile_relation_drop", { now = now, skipSync = true }) then
            count = count + 1
        end
    end
    if count > 0 then A.SafePassSyncMd(now) end
    return count
end

-- ---------------------------------------------------------------- read-only UI getters

local function buildPactLabel(p, nowTs)
    if type(p) ~= "table" then return "" end
    local who = (p.scope == "ship" and p.shipId ~= "") and p.shipId or (p.holderFac .. " fleet")
    local rem = math.max(0, int(p.expiresAt, 0) - nowTs)
    local mins = math.floor(rem / 60)
    return string.format("%s: %s -> %s (%s, %dm left, %s)",
        tostring(p.id), tostring(p.authorityFac), tostring(who), tostring(p.kind), mins, tostring(p.state))
end

function A.SafePassList(filter)
    local S = ensureState()
    local f = type(filter) == "table" and filter or {}
    local ts = nowSec(f.now)
    local fAuth = low(f.authorityFac)
    local fHolder = low(f.holderFac)
    local fKind = low(f.kind)
    local fState = low(f.state)
    local includeHistory = (f.includeHistory == true)
    local out = {}

    local function maybePush(p)
        if type(p) ~= "table" then return end
        if fAuth ~= "" and p.authorityFac ~= fAuth then return end
        if fHolder ~= "" and p.holderFac ~= fHolder then return end
        if fKind ~= "" and p.kind ~= fKind then return end
        if fState ~= "" and p.state ~= fState then return end
        local copy = clonePact(p)
        copy.remainingS = math.max(0, int(copy.expiresAt, 0) - ts)
        copy.label = buildPactLabel(copy, ts)
        out[#out + 1] = copy
    end

    for _, p in pairs(S.active) do maybePush(p) end
    if includeHistory then
        for i = 1, #S.history do maybePush(S.history[i]) end
    end
    table.sort(out, function(a, b)
        if a.startedAt ~= b.startedAt then return a.startedAt > b.startedAt end
        return a.id < b.id
    end)
    return out
end

function A.SafePassSummary(idOrPact, now)
    local pid = extractPactId(idOrPact)
    if pid == "" then return nil end
    local S = ensureState()
    local p = S.active[pid]
    if not p then
        for i = #S.history, 1, -1 do
            if S.history[i] and S.history[i].id == pid then
                p = S.history[i]
                break
            end
        end
    end
    if not p then return nil end
    local ts = nowSec(now)
    local copy = clonePact(p)
    copy.remainingS = math.max(0, int(copy.expiresAt, 0) - ts)
    copy.label = buildPactLabel(copy, ts)
    return copy
end

-- ---------------------------------------------------------------- S2 conversation entry points (SPEC-SAFE-PASSAGE-PACTS-1)

A._safepassChatAwait = A._safepassChatAwait or {}
A._safepassConvLive = A._safepassConvLive or {}
A._safepassRefundAwait = A._safepassRefundAwait or {}
local notifyPurchaseOutcome, notifyGrantRefusedAfterPay, notifyRefundOutcome

do
    local SAFEPASS_SPEAKER_ROLES = {
        representative = true,
        factionrepresentative = true,
        envoy = true,
        diplomat = true,
        ambassador = true,
        councillor = true,
        governor = true,
        manager = true,
        leader = true,
        police = true,
        patrol = true,
        captain = true,
        commander = true,
        admiral = true,
        officer = true,
        official = true,
        pirate = true,
        corsair = true,
        buccaneer = true,
        syndicate = true,
        boss = true,
        trader = true,
        merchant = true,
    }
    local STANDING_REL = {
        allied = 0.50,
        friendly = 0.20,
        neutral = 0.00,
        unfriendly = -0.20,
        hostile = -0.60,
    }
    local EXCLUDED_CONV_FAC = {
        [""] = true,
        player = true,
        xenon = true,
        khaak = true,
        civilian = true,
        criminal = true,
        smuggler = true,
        visitor = true,
        ownerless = true,
    }
    local KIND_TITLE = {
        customs_pass = "Customs Pre-Clearance",
        pirate_truce = "Safe-Passage Tribute",
        blockade_pass = "Blockade Safe-Conduct",
    }
    local KIND_PROSE = {
        customs_pass = "customs pre-clearance permit",
        pirate_truce = "safe-passage tribute",
        blockade_pass = "blockade safe-conduct pass",
    }
    local WHY_TEXT = {
        mode_off = "safe-passage agreements are switched off",
        realms_only = "corsair pacts are disabled under current settings",
        invalid_authority = "that faction cannot issue a safe-passage agreement",
        invalid_kind = "unrecognized safe-passage type",
        not_corsair = "only corsair syndicates issue tribute pacts",
        hostile_relation = "relations are too hostile to grant passage",
        breach_cooldown = "a recent treaty breach bars new passage agreements",
        insufficient_credits = "insufficient credits",
        missing_ship_id = "that single-ship permit needs a valid vessel ID code",
        duplicate_payment_id = "that payment reference was already consumed",
        payment_failed = "the credit transfer could not be completed",
        fee_out_of_bounds = "that fee lies outside the approved tariff range",
        grant_refused = "the safe-passage permit could not be registered",
        no_pending_offer = "that agreement was no longer pending confirmation",
        active_cap = "too many safe-passage agreements are already active",
    }

    local function whyText(code, fallback)
        local c = low(code)
        if WHY_TEXT[c] then return WHY_TEXT[c] end
        local fb = trim(fallback)
        return (fb ~= "") and fb or "the safe-passage request could not be completed"
    end

    local function fmtCr(v)
        local n = math.floor(tonumber(v) or 0)
        if A.FormatCredits then
            local ok, res = pcall(A.FormatCredits, n)
            if ok and type(res) == "string" and res ~= "" then return res end
        end
        return tostring(n) .. " Cr"
    end

    local function displayFaction(name, fac)
        if A.FacDisplay then
            local ok, res = pcall(A.FacDisplay, name, fac, "the faction")
            if ok and type(res) == "string" and res ~= "" then return res end
        end
        local nm = trim(name)
        if nm ~= "" and nm:lower() ~= low(fac) then return nm end
        return "the faction"
    end

    local function standingToRel(ctx)
        local r = tonumber(ctx and ctx.relation)
        if r ~= nil then return r end
        local st = low(ctx and (ctx.standing or ctx.situation_standing))
        return STANDING_REL[st] or 0.0
    end

    local function extractShipCodes(src)
        local out, seen = {}, {}
        local u = trim(src):upper()
        if u == "" then return out end
        for tok in u:gmatch("([%a%d]+%-[%a%d%-]*%d)") do
            if #tok >= 5 and tok:find("%a") and tok:find("%d")
               and not tok:match("^EC%-%x+$") and not tok:match("^SP%-%x+$")
               and not seen[tok] then
                seen[tok] = true
                out[#out + 1] = tok
            end
        end
        return out
    end

    local function playerOccupiedShipCode(ctx)
        local fromCtx = extractShipCodes(ctx and ctx.pshipid)
        if fromCtx[1] then return fromCtx[1] end
        local th = A._safepassTestOccupiedShip
        if type(th) == "function" then
            local okT, rT = pcall(th, ctx)
            local tc = okT and extractShipCodes(rT)[1]
            if tc then return tc end
        elseif type(th) == "string" and trim(th) ~= "" then
            local tc = extractShipCodes(th)[1]
            if tc then return tc end
        end
        if C and GetComponentData and ConvertStringTo64Bit then
            local okF, hit = pcall(function()
                local raw = C.GetPlayerOccupiedShipID()
                local rstr = tostring(raw or ""):gsub("[uUlL]+$", "")
                if rstr == "" or rstr == "0" then return nil end
                local sid = ConvertStringTo64Bit(rstr)
                local idc, isPl = GetComponentData(sid, "idcode", "isplayerowned")
                if isPl == false then return nil end
                return extractShipCodes(idc)[1]
            end)
            if okF and hit and hit ~= "" then return hit end
        end
        return ""
    end

    local function getPlayerShipRoster(ctx)
        local set, list = {}, {}
        local function addCode(v)
            for _, tok in ipairs(extractShipCodes(v)) do
                if not set[tok] then
                    set[tok] = true
                    list[#list + 1] = tok
                end
            end
        end
        local th = A._safepassTestPlayerShips
        if th ~= nil then
            local raw = (type(th) == "function") and select(2, pcall(th, ctx)) or th
            if type(raw) == "table" then
                for _, v in ipairs(raw) do addCode(v) end
                for k, v in pairs(raw) do
                    if type(k) == "string" and v == true then addCode(k) end
                end
            end
            return set, list, true
        end
        if C and GetComponentData and ConvertStringTo64Bit then
            local okF = pcall(function()
                local n = tonumber(C.GetNumAllFactionShips("player")) or 0
                if n > 0 then
                    local buf = ffi.new("UniverseID[?]", n)
                    local got = tonumber(C.GetAllFactionShips(buf, n, "player")) or 0
                    for i = 0, got - 1 do
                        local rstr = tostring(buf[i] or ""):gsub("[uUlL]+$", "")
                        if rstr ~= "" and rstr ~= "0" then
                            local sid = ConvertStringTo64Bit(rstr)
                            local code = GetComponentData(sid, "idcode")
                            addCode(code)
                        end
                    end
                end
            end)
            if okF then return set, list, true end
        end
        local hasHint = false
        if type(ctx) == "table" then
            if type(ctx.player_ships) == "table" then
                hasHint = true
                for _, v in ipairs(ctx.player_ships) do addCode(v) end
            end
            if trim(ctx.pshipid) ~= "" then hasHint = true; addCode(ctx.pshipid) end
            if trim(ctx.fleet) ~= "" then hasHint = true; addCode(ctx.fleet) end
            if trim(ctx.fleet_roster) ~= "" then hasHint = true; addCode(ctx.fleet_roster) end
        end
        return set, list, hasHint
    end

    local function convKey(ctx, token)
        local tok = trim(token)
        if tok ~= "" then return tok end
        local fac = low(ctx and (ctx.real_facid ~= nil and ctx.real_facid ~= "" and ctx.real_facid or ctx.faction_id))
        local tgt = low(ctx and ctx.target)
        if fac == "" and tgt == "" then return "" end
        return fac .. ":" .. tgt
    end

    local function isSafePassTopic(text)
        local s = " " .. low(text) .. " "
        if s == "  " then return false end
        local kws = {
            "customs", "clearance", "pre-clearance", "preclearance", "safe passage",
            "safe-passage", "safe conduct", "safepass", "transit pass", "transit permit",
            "customs pass", "blockade pass", "corridor pass", "permit", "truce",
            "tribute", "protection", "extortion", "blockade", "corridor",
            "inspection", "contraband", "wave through",
        }
        for i = 1, #kws do
            if s:find(kws[i], 1, true) then return true end
        end
        return false
    end

    local function isSafePassTurnEvidence(text)
        local s = low(text)
        if s == "" then return false end
        -- Deliberately omit bare "clearance" / "protection" so FSO security-clearance turns never trigger safe-passage.
        local exact = {
            "customs", "pre-clearance", "preclearance", "safe passage", "safe-passage",
            "safe conduct", "safepass", "transit pass", "transit permit", "blockade pass",
            "corridor pass", "pirate truce", "pirate safe-passage", "blockade safe-conduct",
            "confirm the passage", "safe_passage", "tribute", "wave through",
            "customs clearance",
        }
        for i = 1, #exact do
            if s:find(exact[i], 1, true) then return true end
        end
        return false
    end

    local function isSafePassBoundary(txt)
        local s = low(txt)
        if s == "" then return false end
        if s:sub(1, 9) == "[episode]" then return true end
        if s:find(" granted by ", 1, true) ~= nil and s:sub(1, 1) == "[" then return true end
        if s:find("^%[safe%-passage refund settled:") then return true end
        return false
    end

    local function isSafePassQuoteTermsText(txt)
        local s = low(txt)
        if s == "" then return false end
        return (s:find("credit", 1, true) ~= nil or s:find(" cr", 1, true) ~= nil
            or s:find("hour", 1, true) ~= nil or s:find(" h ", 1, true) ~= nil
            or s:find(" h)", 1, true) ~= nil or s:find("fee", 1, true) ~= nil
            or s:find("cost", 1, true) ~= nil or s:find("confirm", 1, true) ~= nil
            or s:find("offer", 1, true) ~= nil or s:find("quote", 1, true) ~= nil
            or s:find("escrow", 1, true) ~= nil or s:find("terms", 1, true) ~= nil)
    end

    local function isSafePassAssistQuoteText(txt)
        local s = low(txt)
        if s == "" or isSafePassBoundary(s) then return false end
        if s:sub(1, 1) == "[" then
            return s:find("offers ", 1, true) ~= nil and isSafePassTurnEvidence(s)
        end
        return isSafePassTurnEvidence(s) and isSafePassQuoteTermsText(s)
    end

    local function isSafePassPureTermsBridge(role, txt)
        if role ~= "assistant" then return false end
        local s = trim(txt)
        if s == "" or s:sub(1, 1) == "[" or isSafePassBoundary(s) then return false end
        return isSafePassQuoteTermsText(s) and (#extractShipCodes(s) == 0)
    end

    local function isSafePassUserTurn(s)
        if isSafePassTurnEvidence(s) then return true end
        if isSafePassTopic(s) and not low(s):find("security clearance", 1, true) then return true end
        return false
    end

    local function isSafePassNegotiationTurn(lst, i, skipBracket)
        local t = type(lst) == "table" and lst[i]
        if type(t) ~= "table" then return false, false end
        local r = low(t.role)
        local s = trim(t.text)
        if s == "" or isSafePassBoundary(s) then return false, false end
        if r == "assistant" then
            if isSafePassAssistQuoteText(s) then return true, false end
            if isSafePassPureTermsBridge(r, s) then return true, true end
            return false, false
        elseif r == "user" then
            if skipBracket and s:sub(1, 1) == "[" then return false, false end
            if isSafePassUserTurn(s) then return true, false end
            local nxt = lst[i + 1]
            local prv = lst[i - 1]
            if (type(nxt) == "table" and low(nxt.role) == "assistant" and isSafePassAssistQuoteText(nxt.text))
               or (type(prv) == "table" and low(prv.role) == "assistant" and isSafePassAssistQuoteText(prv.text)) then
                return true, false
            end
            if type(nxt) == "table" and isSafePassPureTermsBridge(low(nxt.role), nxt.text)
               and type(prv) == "table" and isSafePassUserTurn(prv.text) then
                return true, false
            end
            return false, false
        end
        return false, false
    end

    local function markSafePassConvLive(ctx, token, shipId, card, textHint)
        local ck = convKey(ctx, token)
        if ck == "" then return end
        A._safepassConvLive = A._safepassConvLive or {}
        local prev = A._safepassConvLive[ck]
        local sid = extractShipCodes(shipId)[1] or (type(prev) == "table" and prev.shipId or "")
        local cardLen = (type(card) == "table" and type(card.turns) == "table") and #card.turns or 0
        local tm = rawget(_G, "X4_Terminal_Menu")
        local who = trim(ctx and ctx.target)
        local hasHist = (tm and type(tm.history) == "table" and who ~= ""
            and tostring(tm.currentContext and tm.currentContext.target or "") == who)
        local histLen = hasHist and #tm.history or 0
        local baseTurns = (type(prev) == "table") and prev.baseTurns or nil
        local baseHist = (type(prev) == "table") and prev.baseHist or nil
        if type(prev) == "table" and baseTurns and cardLen < baseTurns then
            baseTurns = 0
        end
        if type(prev) == "table" and baseHist and histLen < baseHist then
            baseHist = 0
        end
        if baseTurns == nil then
            local tailNeg = (cardLen > 0) and select(1, isSafePassNegotiationTurn(card.turns, cardLen, false)) or false
            if (tonumber(A._safepassConvGen) or 0) > 0 or not tailNeg then
                baseTurns = cardLen
            else
                baseTurns = 0
            end
        end
        if baseHist == nil then
            local checkIdx = histLen
            if checkIdx > 0 and trim(textHint) ~= "" and type(tm.history[checkIdx]) == "table"
               and low(tm.history[checkIdx].role) == "user" and trim(tm.history[checkIdx].text) == trim(textHint) then
                checkIdx = checkIdx - 1
            end
            local tailHNeg = (checkIdx > 0) and select(1, isSafePassNegotiationTurn(tm.history, checkIdx, false)) or false
            if (tonumber(A._safepassConvGen) or 0) > 0 or not tailHNeg then
                baseHist = checkIdx
            else
                baseHist = 0
            end
        end
        A._safepassConvLive[ck] = { ttl = 3, at = nowSec(), shipId = sid, baseTurns = baseTurns, baseHist = baseHist }
    end

    local function recentNegotiatedShipCodes(card, ctx, token)
        local out, seen = {}, {}
        local function addText(txt)
            local s = trim(txt)
            if s == "" then return end
            for _, tok in ipairs(extractShipCodes(s)) do
                if not seen[tok] then
                    seen[tok] = true
                    out[#out + 1] = tok
                end
            end
        end
        local ck = convKey(ctx, token)
        local st = ck ~= "" and A._safepassConvLive and A._safepassConvLive[ck]
        local minCardIdx = (type(st) == "table" and tonumber(st.baseTurns) and st.baseTurns > 0) and (st.baseTurns + 1) or 1
        local minHistIdx = (type(st) == "table" and tonumber(st.baseHist) and st.baseHist > 0) and (st.baseHist + 1) or 1
        local function collectScoped(lst, wantRole, skipBracket, minIdx)
            if type(lst) ~= "table" then return end
            if minIdx <= 0 then minIdx = 1 end
            if minIdx > #lst then return end
            local startIdx = math.max(minIdx, #lst - 5)
            for i = #lst, startIdx, -1 do
                local okNeg, isBridge = isSafePassNegotiationTurn(lst, i, skipBracket)
                if not okNeg then
                    break
                end
                if not isBridge then
                    local t = lst[i]
                    if low(t.role) == wantRole then
                        local s = trim(t.text)
                        if s ~= "" and (not skipBracket or s:sub(1, 1) ~= "[") then
                            addText(s)
                        end
                    end
                end
            end
        end
        local tm = rawget(_G, "X4_Terminal_Menu")
        local who = trim(ctx and ctx.target)
        local hasHist = (tm and type(tm.history) == "table" and who ~= ""
            and tostring(tm.currentContext and tm.currentContext.target or "") == who)
        -- 1. Explicit player-typed ship IDs in current negotiation window take top precedence
        if type(card) == "table" then collectScoped(card.turns, "user", true, minCardIdx) end
        if hasHist then collectScoped(tm.history, "user", true, minHistIdx) end
        -- 2. Sticky ship ID remembered for this live conversation
        if type(st) == "table" and trim(st.shipId) ~= "" then
            addText(st.shipId)
        end
        -- 3. Quoted / offered ship IDs in current-negotiation assistant turns
        if type(card) == "table" then collectScoped(card.turns, "assistant", false, minCardIdx) end
        if hasHist then collectScoped(tm.history, "assistant", false, minHistIdx) end
        return out
    end

    local function resolvePlayerSafePassShip(rawShip, text, card, ctx, token)
        local ownedSet, _, ownedKnown = getPlayerShipRoster(ctx)
        local typedIds = extractShipCodes(text)
        local modelId = extractShipCodes(rawShip)[1] or ""
        local negIds = recentNegotiatedShipCodes(card, ctx, token)
        local occId = playerOccupiedShipCode(ctx)

        if #typedIds > 0 then
            if ownedKnown then
                for _, id in ipairs(typedIds) do
                    if ownedSet[id] then return id, nil, nil end
                end
                return "", "not_player_ship", typedIds[1]
            end
            return typedIds[1], nil, nil
        end

        for _, id in ipairs(negIds) do
            if not ownedKnown or ownedSet[id] then
                if modelId ~= "" and modelId ~= id then
                    log("CHAT safe_passage kept negotiated ship " .. id .. " (ignoring model target " .. modelId .. ")")
                end
                return id, nil, nil
            end
        end

        if ownedKnown then
            if modelId ~= "" and ownedSet[modelId] then return modelId, nil, nil end
            if modelId == "" and occId ~= "" and ownedSet[occId] then return occId, nil, nil end
            if modelId ~= "" then return "", "not_player_ship", modelId end
            return "", "missing_ship", ""
        end

        if occId ~= "" then return occId, nil, nil end
        if modelId ~= "" then return "", "not_player_ship", modelId end
        return "", "missing_ship", ""
    end

    local function activePactsForAuth(auth)
        local S = ensureState()
        local f = low(auth)
        local ts = nowSec()
        local list = {}
        for _, p in pairs(S.active) do
            if type(p) == "table" and p.state == "active" and p.expiresAt > ts
               and low(p.authorityFac) == f and low(p.holderFac) == "player" then
                list[#list + 1] = p
            end
        end
        table.sort(list, function(a, b) return a.id < b.id end)
        return list
    end

    local function isSafePassNegotiationLive(ctx, card, text, token)
        if isSafePassTopic(text) then
            markSafePassConvLive(ctx, token, nil, card, text)
            return true
        end
        local tm = rawget(_G, "X4_Terminal_Menu")
        local who = trim(ctx and ctx.target)
        if tm and tm._pendingAction and tm._pendingAction.control == "aic_safepass"
           and (who == "" or tostring(tm.currentContext and tm.currentContext.target or "") == who) then
            return true
        end
        local ck = convKey(ctx, token)
        local st = ck ~= "" and A._safepassConvLive and A._safepassConvLive[ck]
        local minCardIdx = (type(st) == "table" and tonumber(st.baseTurns) and st.baseTurns > 0) and (st.baseTurns + 1) or 1
        local minHistIdx = (type(st) == "table" and tonumber(st.baseHist) and st.baseHist > 0) and (st.baseHist + 1) or 1
        if type(card) == "table" and type(card.turns) == "table" and minCardIdx <= #card.turns then
            local startIdx = math.max(minCardIdx, #card.turns - 5)
            for i = #card.turns, startIdx, -1 do
                local txt = card.turns[i] and card.turns[i].text
                if isSafePassBoundary(txt) then break end
                if isSafePassTurnEvidence(txt) then
                    return true
                end
            end
        end
        if tm and type(tm.history) == "table" and who ~= ""
           and tostring(tm.currentContext and tm.currentContext.target or "") == who and minHistIdx <= #tm.history then
            local startH = math.max(minHistIdx, #tm.history - 5)
            for i = #tm.history, startH, -1 do
                local txt = tm.history[i] and tm.history[i].text
                if isSafePassBoundary(txt) then break end
                if isSafePassTurnEvidence(txt) then
                    return true
                end
            end
        end
        if type(st) == "table" and (tonumber(st.ttl) or 0) > 0 then
            st.ttl = st.ttl - 1
            if st.ttl <= 0 then A._safepassConvLive[ck] = nil end
            return true
        end
        return false
    end

    local function clearStaleSuggestions(targetName)
        local tm = rawget(_G, "X4_Terminal_Menu")
        if tm and tm.currentContext and tostring(tm.currentContext.target or "") == tostring(targetName or "") then
            tm.suggestions = {}
            if tm.active and tm.display then pcall(tm.display) end
            local cm = rawget(_G, "AIC_Comm_Menu")
            if cm and cm.active and cm.refresh then pcall(cm.refresh) end
        end
    end

    local function pushChatNote(targetName, note)
        local tm = rawget(_G, "X4_Terminal_Menu")
        if tm and tm.currentContext and tostring(tm.currentContext.target or "") == tostring(targetName or "") then
            tm.history = tm.history or {}
            table.insert(tm.history, { role = "assistant", err = true, text = note })
            if tm.active and tm.display then pcall(tm.display) end
        end
    end

    local function recordCardNote(token, turnsNote, factNote, w)
        if not (token and token ~= "" and A.WithCard) then return end
        pcall(A.WithCard, token, function(card)
            if turnsNote and turnsNote ~= "" then
                local inner = tostring(turnsNote):gsub("^%[", ""):gsub("%]$", "")
                card.turns = card.turns or {}
                card.turns[#card.turns + 1] = { role = "user", text = "[" .. inner .. "]" }
                if A.TrimTurns then pcall(A.TrimTurns, card, token, 24) end
            end
            if factNote and factNote ~= "" and A.AddCardFact then
                pcall(A.AddCardFact, card, factNote, "game_observed", w or 14, "promise")
            end
        end)
    end

    notifyPurchaseOutcome = function(aw, id, kv)
        if type(aw) ~= "table" then return end
        local ok = (tostring(kv.ok) == "1")
        local kindLabel = KIND_PROSE[low(aw.kind)] or "safe-passage agreement"
        local scopeLabel = (aw.scope == "ship" and aw.shipId ~= "") and ("vessel " .. aw.shipId) or "your trade fleet"
        local durH = math.max(1, math.floor((tonumber(aw.durationS) or 14400) / 3600 + 0.5))
        local note, fact
        if ok then
            local feePaid = math.floor(tonumber(kv.fee) or tonumber(aw.fee) or 0)
            note = string.format("[%s granted by %s covering %s for %d h (%s paid).]",
                KIND_TITLE[low(aw.kind)] or "Safe-Passage", tostring(aw.facName or "the faction"),
                scopeLabel, durH, fmtCr(feePaid))
            fact = string.format("granted %s with %s for %s (%d h, %d credits)",
                kindLabel, tostring(aw.facName or "the faction"), scopeLabel, durH, feePaid)
        else
            local reasonTxt = whyText(kv.why)
            note = string.format("[%s with %s declined: %s. Nothing was charged.]",
                KIND_TITLE[low(aw.kind)] or "Safe-Passage", tostring(aw.facName or "the faction"), reasonTxt)
            fact = string.format("declined %s with %s (%s); no credits changed hands",
                kindLabel, tostring(aw.facName or "the faction"), reasonTxt)
            markSafePassConvLive({ real_facid = aw.auth, target = aw.by }, aw.token)
        end
        clearStaleSuggestions(aw.by)
        pushChatNote(aw.by, note)
        recordCardNote(aw.token, note, fact, 15)
    end

    notifyGrantRefusedAfterPay = function(aw, id, errCode, feePaid)
        if type(aw) ~= "table" then return end
        clearStaleSuggestions(aw.by)
        markSafePassConvLive({ real_facid = aw.auth, target = aw.by }, aw.token)
        local reqNote = string.format("[%s with %s could not be granted (%s) - requesting refund of %s.]",
            KIND_TITLE[low(aw.kind)] or "Safe-Passage", tostring(aw.facName or "the faction"), whyText(errCode), fmtCr(feePaid))
        local reqFact = string.format("%s with %s could not be registered (%s); refund requested",
            KIND_PROSE[low(aw.kind)] or "safe-passage agreement", tostring(aw.facName or "the faction"), whyText(errCode))
        pushChatNote(aw.by, reqNote)
        recordCardNote(aw.token, reqNote, reqFact, 15)
    end

    notifyRefundOutcome = function(raw, id, kv)
        if type(raw) ~= "table" then return end
        local gotRef = math.max(0, int(kv.refund, 0))
        local dueRef = math.max(0, int(kv.due, int(raw.fee, 0)))
        local leftRef = (kv.left ~= nil) and math.max(0, int(kv.left, 0)) or math.max(0, dueRef - gotRef)
        local origRef = math.max(dueRef, int(kv.orig, int(raw.origFee or raw.fee, dueRef)))
        local isFinal = (tostring(kv.final or "") == "1") or (leftRef <= 0)
        clearStaleSuggestions(raw.by)
        local facName = tostring(raw.facName or "the faction")
        local reasonTxt = whyText(raw.why)
        local note, fact
        if leftRef <= 0 and gotRef > 0 then
            note = string.format("[Safe-passage refund settled: %s returned from %s (%s). No permit was granted.]",
                fmtCr(origRef), facName, reasonTxt)
            fact = string.format("refunded %d credits total from %s after safe-passage grant refusal (%s)", origRef, facName, reasonTxt)
        elseif not isFinal and gotRef > 0 then
            note = string.format("[Safe-passage partial refund: %s returned from %s (%s); %s remaining owed and will retry automatically. No permit was granted.]",
                fmtCr(gotRef), facName, reasonTxt, fmtCr(leftRef))
            fact = string.format("partial refund %d credits from %s after safe-passage grant refusal (%d remaining)", gotRef, facName, leftRef)
        elseif not isFinal then
            note = string.format("[Safe-passage refund pending from %s: %s still owed (%s); will retry automatically. No permit was granted.]",
                facName, fmtCr(leftRef), reasonTxt)
            fact = string.format("safe-passage refund of %d credits from %s pending retry (%s)", leftRef, facName, reasonTxt)
        elseif gotRef > 0 then
            note = string.format("[Safe-passage partial refund: %s of %s returned from %s (%s). No permit was granted.]",
                fmtCr(gotRef), fmtCr(origRef), facName, reasonTxt)
            fact = string.format("refunded %d credits from %s after safe-passage grant refusal (%s)", gotRef, facName, reasonTxt)
        else
            note = string.format("[Safe-passage refund unavailable from %s (0 of %s returned). No permit was granted.]",
                facName, fmtCr(origRef))
            fact = string.format("refunded 0 credits from %s after safe-passage grant refusal (%s)", facName, reasonTxt)
        end
        pushChatNote(raw.by, note)
        recordCardNote(raw.token, note, fact, 15)
    end

    function A.SafePassConversationEligible(ctx, text)
        if A.SafePassMode() <= 0 then return false, "mode_off" end
        if type(ctx) ~= "table" then return false, "invalid_ctx" end
        if ctx.courier then return false, "courier" end
        if A.IsOwnCrew and A.IsOwnCrew(ctx) then return false, "own_crew" end
        if tostring(ctx.npc_owned or "") == "1" then return false, "own_crew" end
        if A.InspectOwnsReply and A.InspectOwnsReply(ctx) then return false, "inspect_turn" end
        if A.SurrenderOwnsTurn and A.SurrenderOwnsTurn(ctx) then return false, "surrender_turn" end
        local fac = low(ctx.real_facid ~= nil and ctx.real_facid ~= "" and ctx.real_facid or ctx.faction_id)
        if EXCLUDED_CONV_FAC[fac] then return false, "excluded_faction" end
        local role = low(ctx.role)
        if not SAFEPASS_SPEAKER_ROLES[role] then return false, "ineligible_role" end
        local isCorsair = (A.SAFEPASS_CORSAIRS[fac] == true)
        if isCorsair and not A.SafePassAllowsKind("pirate_truce") then
            return false, "realms_only"
        end
        local rel = standingToRel(ctx)
        local minRel = isCorsair and A.SAFEPASS_LIMITS.minPirateRelation or A.SAFEPASS_LIMITS.minRealmRelation
        if rel < minRel then return false, "relation_too_low" end
        local blk = (type(A._blockActive) == "table") and A._blockActive[fac] or nil
        return true, {
            fac = fac,
            facName = displayFaction(ctx.faction, fac),
            role = role,
            rel = rel,
            isCorsair = isCorsair,
            blockade = (type(blk) == "table" and trim(blk.sec) ~= "") and blk or nil,
        }
    end

    function A.SafePassPromptBlock(ctx, card, text, token)
        local ok, info = A.SafePassConversationEligible(ctx, text)
        if not ok then return "" end
        local active = activePactsForAuth(info.fac)
        local bInfo = A.SafePassBreachInfo(info.fac, "player")
        if #active == 0 and not bInfo.locked and not isSafePassNegotiationLive(ctx, card, text, token) then
            return ""
        end

        local shipHint = playerOccupiedShipCode(ctx)
        local ownedSet, ownedList, ownedKnown = getPlayerShipRoster(ctx)
        local shown, seenShown = {}, {}
        local function addShown(id)
            if id and id ~= "" and not seenShown[id] and #shown < 6 then
                seenShown[id] = true
                shown[#shown + 1] = id
            end
        end
        for _, id in ipairs(extractShipCodes(text)) do
            if not ownedKnown or ownedSet[id] then
                addShown(id)
                markSafePassConvLive(ctx, token, id, card, text)
            end
        end
        for _, id in ipairs(recentNegotiatedShipCodes(card, ctx, token)) do
            if not ownedKnown or ownedSet[id] then addShown(id) end
        end
        addShown(shipHint)
        for _, id in ipairs(ownedList) do addShown(id) end

        local actParts = {}
        local ts = nowSec()
        for i = 1, #active do
            local p = active[i]
            local remH = math.max(1, math.ceil((p.expiresAt - ts) / 3600))
            local tgtTxt = (p.scope == "ship" and p.shipId ~= "") and p.shipId or "trade fleet"
            actParts[#actParts + 1] = string.format("%s (%s, ~%d h left)", KIND_TITLE[p.kind] or "Safe-Passage", tgtTxt, remH)
        end
        local actLine = (#actParts > 0) and (" Active passes for " .. info.facName .. ": " .. table.concat(actParts, "; ") .. ".") or ""
        local shipLine = ""
        if shipHint ~= "" then
            shipLine = shipLine .. " Player's current vessel ID: " .. shipHint .. "."
        end
        if #shown > 0 then
            shipLine = shipLine .. " Player vessels: " .. table.concat(shown, ", ") .. "."
        end

        if bInfo.locked then
            local lockH = math.max(1, math.ceil((bInfo.untilAt - ts) / 3600))
            return "\n\nYOU SPEAK FOR " .. info.facName .. " ON SAFE-PASSAGE MATTERS." .. actLine
                .. string.format(" Because of a prior treaty breach (%s), new safe-passage permits are barred for ~%d h. Refuse any new permit request and do NOT include \"safe_passage\" or \"transfer\".",
                    bInfo.lastReason ~= "" and bInfo.lastReason or "hostile act or smuggling", lockH)
        end

        local fleetCnt = int(ctx.fleet_count or ctx.fleetCount, A.SAFEPASS_LIMITS.includedFleetShips)
        local priKind = info.isCorsair and "pirate_truce" or (info.blockade and "blockade_pass" or "customs_pass")
        local q4S = A.SafePassQuote({ kind = priKind, authorityFac = info.fac, holderFac = "player", scope = "ship", shipId = (shipHint ~= "" and shipHint or "SHP-100"), durationS = 14400, relation = info.rel })
        local q4F = A.SafePassQuote({ kind = priKind, authorityFac = info.fac, holderFac = "player", scope = "fleet", fleetCount = fleetCnt, durationS = 14400, relation = info.rel })
        local q12F = A.SafePassQuote({ kind = priKind, authorityFac = info.fac, holderFac = "player", scope = "fleet", fleetCount = fleetCnt, durationS = 43200, relation = info.rel })
        local minF = q4S and q4S.minFee or A.SAFEPASS_LIMITS.minFee
        local maxF = q12F and q12F.maxFee or A.SAFEPASS_LIMITS.maxFee

        local blkLine = ""
        if info.blockade then
            local qBlk = A.SafePassQuote({ kind = "blockade_pass", authorityFac = info.fac, holderFac = "player", scope = "fleet", fleetCount = fleetCnt, durationS = 14400, relation = info.rel })
            blkLine = string.format(" %s holds an active blockade at %s; a blockade safe-conduct pass (4 h ~%s) grants transit.",
                info.facName, trim(info.blockade.sec), fmtCr(qBlk and qBlk.fee or A.SAFEPASS_LIMITS.baseBlockadeFleet))
        end

        local kindChoice = info.isCorsair and '"pirate_truce"'
            or (info.blockade and '"customs_pass|blockade_pass"' or '"customs_pass"')
        local ruleNote = info.isCorsair
            and "Corsair safe-passage tribute buys routine transit freedom for 4 h or 12 h; firing on syndicate ships breaks it immediately."
            or "Customs pre-clearance skips routine patrol inspections for 4 h or 12 h (caught smuggling or hostile fire revokes it and adds a breach surcharge)."

        return "\n\nYOU CAN GRANT SAFE-PASSAGE AGREEMENTS for " .. info.facName .. ". " .. ruleNote
            .. actLine .. blkLine .. shipLine
            .. string.format(" Typical quotes at current standing: single vessel 4 h ~%s; fleet 4 h ~%s; fleet 12 h ~%s (valid range %d..%d Cr).",
                fmtCr(q4S and q4S.fee or 35000), fmtCr(q4F and q4F.fee or 120000), fmtCr(q12F and q12F.fee or 300000), minF, maxF)
            .. ' Only when terms are agreed, include "safe_passage":{"kind":' .. kindChoice
            .. ',"scope":"fleet|ship","ship":"<vessel ID if ship>","duration_hours":4,"fee":<credits>} in the JSON'
            .. ' (the player confirms before credits leave their account). Do NOT also include a "transfer" field for safe passage.'
    end

    function A.SafePassOnReply(obj, ctx, card, text, token, dndBlocked)
        if type(obj) ~= "table" or type(obj.safe_passage) ~= "table" then return false end
        local sp = obj.safe_passage
        if ctx and ctx.courier then
            log("CHAT safe_passage ignored in courier mode")
            return false
        end
        if dndBlocked == true then
            log("CHAT safe_passage blocked by failed skill check")
            return false
        end
        if (A.InspectOwnsReply and A.InspectOwnsReply(ctx)) or (A.SurrenderOwnsTurn and A.SurrenderOwnsTurn(ctx)) then
            log("CHAT safe_passage ignored during inspection/surrender turn")
            return false
        end
        local ok, info = A.SafePassConversationEligible(ctx, text)
        if not ok then
            pushChatNote(ctx and ctx.target, "[Safe-passage offer declined: " .. whyText(info) .. ". Nothing was charged.]")
            return false
        end

        local kind = low(sp.kind)
        if kind == "" then
            kind = info.isCorsair and "pirate_truce" or (info.blockade and "blockade_pass" or "customs_pass")
        end
        if not VALID_KINDS[kind] then
            pushChatNote(ctx.target, "[Safe-passage offer declined: " .. whyText("invalid_kind") .. ".]")
            return false
        end
        if not A.SafePassAllowsKind(kind) then
            pushChatNote(ctx.target, "[Safe-passage offer declined: " .. whyText(A.SafePassMode() == 0 and "mode_off" or "realms_only") .. ".]")
            return false
        end
        if kind == "pirate_truce" and not info.isCorsair then
            pushChatNote(ctx.target, "[Safe-passage offer declined: " .. whyText("not_corsair") .. ".]")
            return false
        end

        local secMacro = trim(sp.sectorMacro or sp.sec_macro or "")
        local secName = trim(sp.sector or sp.sec or "")
        if kind == "blockade_pass" then
            local blk = info.blockade
            if not blk and secName == "" and secMacro == "" then
                pushChatNote(ctx.target, "[" .. info.facName .. " does not currently maintain an active blockade. Nothing was proposed.]")
                return false
            end
            if blk then
                if secName == "" then secName = trim(blk.sec) end
                if secMacro == "" then secMacro = trim(blk.secMacro) end
            end
        end

        local rawScope = low(sp.scope)
        local rawShip = trim(sp.ship or sp.shipId or sp.target)
        local shipId, shipErr, badShip = "", nil, ""
        if rawScope == "ship" or (rawScope == "" and rawShip ~= "") then
            shipId, shipErr, badShip = resolvePlayerSafePassShip(rawShip, text, card, ctx, token)
            if shipId == "" then
                markSafePassConvLive(ctx, token, nil, card, text)
                if shipErr == "not_player_ship" and badShip ~= "" then
                    pushChatNote(ctx.target, string.format("[Safe-passage ship permit declined: %s is not one of your ships. Name one of your vessels by ID code.]", badShip))
                else
                    pushChatNote(ctx.target, "[Safe-passage ship permit requires one of your vessel ID codes (e.g. ABC-123). Nothing was proposed.]")
                end
                return false
            end
        end
        local scope = (rawScope == "ship" or (rawScope == "" and shipId ~= "")) and "ship" or "fleet"
        if scope == "fleet" then shipId = "" end

        local L = A.SAFEPASS_LIMITS
        local durH = tonumber(sp.duration_hours or sp.hours)
        local durS = durH and math.floor(durH * 3600 + 0.5) or int(sp.durationS, L.defaultDurationS)
        durS = math.max(L.minDurationS, math.min(L.maxDurationS, durS))

        local fleetCnt = int(ctx.fleet_count or ctx.fleetCount, L.includedFleetShips)
        local quote, qErr = A.SafePassQuote({
            kind = kind,
            authorityFac = info.fac,
            holderFac = "player",
            scope = scope,
            shipId = shipId,
            sectorMacro = secMacro,
            durationS = durS,
            relation = info.rel,
            fleetCount = fleetCnt,
        })
        if not quote then
            markSafePassConvLive(ctx, token, shipId, card, text)
            pushChatNote(ctx.target, "[Safe-passage request declined: " .. whyText(qErr) .. ". Nothing was proposed.]")
            return false
        end

        local fee = (tonumber(sp.fee) ~= nil) and math.floor(tonumber(sp.fee) + 0.5) or quote.fee
        if fee < quote.minFee then fee = quote.minFee end
        if fee > quote.maxFee then fee = quote.maxFee end

        local canOk, canErr = A.SafePassCanGrant({
            kind = kind,
            authorityFac = info.fac,
            holderFac = "player",
            scope = scope,
            shipId = shipId,
            sectorMacro = secMacro,
            durationS = quote.durationS,
            fee = fee,
            relation = info.rel,
            fleetCount = fleetCnt,
        })
        if not canOk then
            markSafePassConvLive(ctx, token, shipId, card, text)
            pushChatNote(ctx.target, "[Safe-passage request declined: " .. whyText(canErr) .. ". Nothing was proposed.]")
            return false
        end

        local money = tonumber(ctx.pmoney)
        if money ~= nil and money < fee then
            markSafePassConvLive(ctx, token, shipId, card, text)
            pushChatNote(ctx.target, string.format("[Safe-passage declined: %s costs %s, and you hold %s.]",
                KIND_TITLE[kind] or "Permit", fmtCr(fee), fmtCr(money)))
            return false
        end

        local tm = rawget(_G, "X4_Terminal_Menu")
        local who = trim(ctx.target or "envoy")
        if not (tm and tostring(tm.currentContext and tm.currentContext.target or "") == who) then
            log("CHAT safe_passage not staged - conversation closed")
            return false
        end
        if tm._pendingAction and tm._pendingAction.control ~= "aic_safepass" then
            log("CHAT safe_passage held back - another proposal is pending")
            return false
        end

        local seed = trim(ctx.seed or ctx.npc_seed or (tm.currentContext and tm.currentContext.npc_seed) or "")
        local rawKey = string.format("%s|%s|%s|%s|%s|%d|%d|%s",
            who, info.fac, kind, scope, shipId, quote.durationS, fee, tostring(token or ""))
        local h = 5381
        for i = 1, #rawKey do
            h = (h * 33 + rawKey:byte(i)) % 4294967296
        end
        local tx = "sp-" .. string.format("%06x", h % 16777216)
        local hoursOut = math.max(1, math.floor(quote.durationS / 3600 + 0.5))
        local covTxt = (scope == "ship" and shipId ~= "") and ("vessel " .. shipId) or "all your trade and mining ships"
        local why = string.format("%s (%s, %d h)", KIND_TITLE[kind] or "Safe-Passage", covTxt, hoursOut)

        tm._pendingAction = {
            control = "aic_safepass",
            safePassage = true,
            credits = fee,
            fee = fee,
            spKind = kind,
            scope = scope,
            shipId = shipId,
            sectorMacro = secMacro,
            sector = secName,
            durationS = quote.durationS,
            cen = quote.cen,
            rel = info.rel,
            fleetCount = fleetCnt,
            token = trim(token),
            tx = tx,
            payee = info.fac,
            payname = info.facName,
            vfaction = info.facName,
            by = who,
            seed = seed,
            gated = false,
            why = why,
            deliverable = why,
            assets = covTxt,
        }
        tm._payArmed = nil
        markSafePassConvLive(ctx, token, shipId, card, text)
        pushChatNote(who, string.format("[%s offers %s for %s. Confirm or decline below.]",
            info.facName, why, fmtCr(fee)))
        log(string.format("CHAT OFFER %s -> %s kind=%s scope=%s ship=%s dur=%d fee=%d tx=%s",
            info.fac, who, kind, scope, shipId, quote.durationS, fee, tx))
        return true
    end

    function A.SafePassChoices(pending, armed)
        if type(pending) ~= "table" or pending.control ~= "aic_safepass" then return nil end
        return {
            {
                label = (armed and "Press again to pay safe-passage fee - " or "Confirm - pay safe-passage fee ") .. fmtCr(pending.credits),
                line = "__pay_full",
            },
            {
                label = "Decline the agreement",
                line = "__pay_refuse",
            },
        }
    end

    function A.SafePassHubPending(p)
        if type(p) ~= "table" or not p.safePassage then return nil end
        local hours = math.max(1, math.floor((tonumber(p.durationS) or 14400) / 3600 + 0.5))
        local covTxt = (p.scope == "ship" and trim(p.shipId) ~= "") and ("Vessel " .. trim(p.shipId)) or "Trade and mining fleet"
        return {
            kind = (KIND_TITLE[low(p.spKind)] or "SAFE-PASSAGE PACT"):upper(),
            tx = p.tx,
            rows = {
                { label = "Authority", value = trim(p.payname ~= "" and p.payname or "the faction") },
                { label = "Coverage", value = covTxt .. string.format(" (%d h)", hours) },
                { label = "You pay", value = fmtCr(p.credits), tone = "cost" },
                { label = "Breach rule", value = "Hostile fire or caught smuggling voids the permit" },
            },
        }
    end

    function A.SafePassAgreementSheet(p)
        if type(p) ~= "table" or not p.safePassage then return nil end
        local who = trim(p.payname ~= "" and p.payname or "the faction")
        local hours = math.max(1, math.floor((tonumber(p.durationS) or 14400) / 3600 + 0.5))
        local kindName = KIND_PROSE[low(p.spKind)] or "safe-passage agreement"
        local covTxt = (p.scope == "ship" and trim(p.shipId) ~= "") and ("vessel " .. trim(p.shipId)) or "your trade and mining fleet"
        local secNote = (trim(p.sector) ~= "") and (" across " .. trim(p.sector)) or " across their space"
        return {
            tx = p.tx,
            who = who,
            by = p.by,
            role = (low(p.spKind) == "pirate_truce") and "Corsair Contact" or "Customs Authority",
            clauses = {
                {
                    n = "01",
                    text = string.format("%s grants a %d h %s covering %s%s.", who, hours, kindName, covTxt, secNote),
                    note = "Routine patrols and pickets wave covered vessels through without halting them.",
                },
                {
                    n = "02",
                    text = string.format("You pay %s to %s once verified by the engine ledger.", fmtCr(p.credits), who),
                    note = (int(p.cen, 1) == 0)
                        and "Syndicate tribute is booked under non-claimspace receipts."
                        or "Booked directly into the realm treasury.",
                },
                {
                    n = "03",
                    text = "Attacking their assets or being caught red-handed with contraband revokes passage immediately.",
                    note = "A breach starts a 6 h lockout and raises future charter rates.",
                },
            },
            diff = {
                { label = "Credits", value = "- " .. fmtCr(p.credits), tone = "bad" },
                { label = "Passage", value = string.format("%d h (%s)", hours, (p.scope == "ship") and trim(p.shipId) or "fleet"), tone = "good" },
                { label = "Territory", value = "nothing changes hands", tone = "dim" },
            },
        }
    end

    function A.SafePassConfirm(pending, pid)
        if type(pending) ~= "table" or pending.control ~= "aic_safepass" then return false, "invalid_pending" end
        local payId = trim(pid)
        if payId == "" then return false, "missing_pid" end
        if not A.SafePassAllowsKind(pending.spKind) then
            return false, (A.SafePassMode() == 0) and "mode_off" or "realms_only"
        end
        local tm = rawget(_G, "X4_Terminal_Menu")
        local cc = (tm and tm.currentContext) or {}
        local cs = trim(cc.npc_seed or cc.seed)
        if trim(cc.target) ~= trim(pending.by) or (trim(pending.seed) ~= "" and cs ~= "" and cs ~= trim(pending.seed)) then
            log("CHAT CONFIRM REFUSED - speaker changed since offer")
            return false, "speaker_changed"
        end

        local canOk, canErr = A.SafePassCanGrant({
            kind = pending.spKind,
            authorityFac = pending.payee,
            holderFac = "player",
            scope = pending.scope,
            shipId = pending.shipId,
            sectorMacro = pending.sectorMacro,
            durationS = pending.durationS,
            fee = pending.fee,
            relation = pending.rel,
            fleetCount = pending.fleetCount,
        })
        if not canOk then
            clearStaleSuggestions(pending.by)
            pushChatNote(pending.by, "[Safe-passage could not confirm: " .. whyText(canErr) .. ". Nothing was charged.]")
            return false, canErr
        end

        A._safepassChatAwait[payId] = {
            token = pending.token,
            by = pending.by,
            facName = pending.payname,
            kind = low(pending.spKind),
            auth = low(pending.payee),
            scope = pending.scope,
            shipId = pending.shipId or "",
            sectorMacro = pending.sectorMacro or "",
            sector = pending.sector or "",
            durationS = pending.durationS,
            fee = pending.fee,
            rel = pending.rel,
        }
        if AddUITriggeredEvent then
            pcall(emitUi,  "safepass_buy", {
                id = payId,
                kind = low(pending.spKind),
                auth = low(pending.payee),
                scope = pending.scope,
                ship = pending.shipId or "",
                sec = pending.sectorMacro or "",
                dur = pending.durationS,
                fee = pending.fee,
            })
        end
        clearStaleSuggestions(pending.by)
        return true, payId
    end

    function A.SafePassCanProposeAi(authFac, holderFac, kind, useLlm)
        if A.SafePassMode() <= 0 then return false, "mode_off" end
        local k = low(kind ~= nil and kind or "customs_pass")
        if not VALID_KINDS[k] then return false, "invalid_kind" end
        if not A.SafePassAllowsKind(k) then return false, "realms_only" end
        local auth, holder = low(authFac), low(holderFac)
        if auth == "" or auth == "player" or A.SAFEPASS_EXCLUDED[auth] or holder == "" or holder == "player" or auth == holder then
            return false, "invalid_party"
        end
        if k == "pirate_truce" and not A.SAFEPASS_CORSAIRS[auth] then
            return false, "not_corsair"
        end
        if A.SafePassIsBreachLocked(auth, holder) then
            return false, "breach_cooldown"
        end
        if useLlm == true then
            if type(A.BudgetAdmit) ~= "function" or not A.BudgetAdmit("diplomacy") then
                return false, "budget_denied"
            end
        end
        return true, nil
    end
end

function A.SafePassConvEnded()
    A._safepassConvLive = {}
    A._safepassConvGen = (tonumber(A._safepassConvGen) or 0) + 1
end

if RegisterEvent then
    RegisterEvent("AIChat.mod_reset", function()
        A._safepass = newState()
        A._safepassChatAwait = {}
        A._safepassConvLive = {}
        A._safepassConvGen = 0
        A._safepassRefundAwait = {}
        A.SafePassSyncMd()
    end)
    RegisterEvent("AIChat.safepass_md_ready", function(_, param)
        local kv = parsePipeKV(param)
        local ts = tonumber(kv.now)
        A.SafePassHydrate()
        if A._safepassLoaded then
            A.SafePassPrune(ts)
            A.SafePassSyncMd(ts)
        end
    end)
    RegisterEvent("AIChat.safepass_prune", function(_, param)
        local kv = parsePipeKV(param)
        A.SafePassPrune(tonumber(kv.now))
    end)
    RegisterEvent("AIChat.safepass_breach", function(_, param)
        local kv = parsePipeKV(param)
        local auth = low(kv.auth)
        local holder = low(kv.holder)
        if auth ~= "" and holder ~= "" then
            local reason = trim(kv.reason)
            A.SafePassBreach({ authorityFac = auth, holderFac = holder },
                reason ~= "" and reason or "breach",
                { sector = trim(kv.sector), now = tonumber(kv.now) })
        end
    end)
    RegisterEvent("AIChat.safepass_rel", function(_, param)
        local kv = parsePipeKV(param)
        local rel = tonumber(kv.rel)
        if rel ~= nil then
            A.SafePassOnRelationCheck(kv.a, kv.b, rel, tonumber(kv.now))
        end
    end)
    RegisterEvent("AIChat.safepass_paid", function(_, param)
        local kv = parsePipeKV(param)
        local id = trim(kv.id)
        if id == "" then return end
        local aw = A._safepassChatAwait and A._safepassChatAwait[id]
        if aw then A._safepassChatAwait[id] = nil end
        local payPid = trim(kv.pid)
        local feePaid = math.max(0, math.floor(tonumber(kv.fee) or (aw and tonumber(aw.fee)) or 0))
        if tostring(kv.ok) == "1" then
            if aw then
                local pact, gErr = A.SafePassGrant({
                    kind = aw.kind,
                    authorityFac = aw.auth,
                    holderFac = "player",
                    scope = aw.scope,
                    shipId = aw.shipId,
                    sectorMacro = aw.sectorMacro,
                    sector = aw.sector,
                    durationS = aw.durationS,
                    fee = feePaid,
                    relation = aw.rel,
                    paid = true,
                    settleNow = false,
                    pid = payPid,
                    now = tonumber(kv.now),
                })
                if pact then
                    if AddUITriggeredEvent then
                        pcall(emitUi,  "safepass_settle", {
                            id = id,
                            ok = 1,
                            pid = payPid,
                            auth = aw.auth,
                            fee = feePaid,
                            why = "granted",
                        })
                    end
                    notifyPurchaseOutcome(aw, id, kv)
                else
                    local errCode = trim(gErr ~= "" and gErr or "grant_refused")
                    A._safepassRefundAwait = A._safepassRefundAwait or {}
                    A._safepassRefundAwait[id] = {
                        token = aw.token,
                        by = aw.by,
                        facName = aw.facName,
                        kind = aw.kind,
                        auth = aw.auth,
                        fee = feePaid,
                        why = errCode,
                    }
                    log(string.format("GRANT_REFUSED_AFTER_PAY %s auth=%s fee=%d why=%s", id, aw.auth, feePaid, errCode))
                    notifyGrantRefusedAfterPay(aw, id, errCode, feePaid)
                    if AddUITriggeredEvent then
                        pcall(emitUi,  "safepass_settle", {
                            id = id,
                            ok = 0,
                            pid = payPid,
                            auth = aw.auth,
                            fee = feePaid,
                            why = errCode,
                        })
                    end
                end
            else
                if AddUITriggeredEvent then
                    pcall(emitUi,  "safepass_settle", {
                        id = id,
                        ok = 0,
                        pid = payPid,
                        auth = low(kv.auth),
                        fee = feePaid,
                        why = "no_pending_offer",
                    })
                end
            end
        elseif aw then
            notifyPurchaseOutcome(aw, id, kv)
        end
    end)
    RegisterEvent("AIChat.safepass_refunded", function(_, param)
        local kv = parsePipeKV(param)
        local id = trim(kv.id)
        if id == "" then return end
        local raw = A._safepassRefundAwait and A._safepassRefundAwait[id]
        local gotRef = math.max(0, int(kv.refund, 0))
        local dueRef = math.max(0, int(kv.due, raw and int(raw.fee, 0) or 0))
        local leftRef = (kv.left ~= nil) and math.max(0, int(kv.left, 0)) or math.max(0, dueRef - gotRef)
        local isFinal = (tostring(kv.final or "") == "1") or (leftRef <= 0)
        if raw then
            if isFinal then
                A._safepassRefundAwait[id] = nil
            else
                raw.origFee = raw.origFee or raw.fee or dueRef
                raw.fee = leftRef
            end
        end
        log(string.format("REFUNDED %s refund=%d due=%d left=%d final=%s auth=%s why=%s acct=%s",
            id, gotRef, dueRef, leftRef, isFinal and "1" or "0", trim(kv.auth), trim(kv.why), trim(kv.acct)))
        if raw then
            notifyRefundOutcome(raw, id, kv)
        end
    end)
end

if A.GuardStore then A.GuardStore(TOKEN, save, A.SafePassHydrate) end
log("aic_safepass.lua loaded")
