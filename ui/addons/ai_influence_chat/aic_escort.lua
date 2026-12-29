-- aic_escort.lua - SPEC-ESCORT-CHARTER-1 Slices S0+S1 (#191):
-- Versioned charter ledger (ESCORT_V = 1, StoreCard via GuardStore), deterministic charter pricing
-- and refund math, Neg_escort owner dispatch rule, proportional rear-garrison + contested-sector guard, full ship.orders
-- queue inspection (#185 P2), override-suspension guard (#188), Harms/TreasuryAtomicMove/EventBus hooks,
-- p_escortCharter (2=ON, 1=PLAYER ONLY, 0=OFF) & e_convoyEscort gating, MD dispatch/probe/release triggers
-- + lifecycle callbacks, and read-only UI getters. Pure ASCII; zero LLM calls here.

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(m)
    if DebugError then DebugError("[AICHAT][ESCORT] " .. tostring(m)) end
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

local TOKEN = "aic_escort"
A.ESCORT_V = 1
A.ESCORT = A.ESCORT or { mode = 2 }

A.ESCORT_LIMITS = {
    maxEscorts = 3,
    minDurationS = 1800,
    defaultDurationS = 3600,
    maxDurationS = 10800,
    minCustomDurationS = 600,
    maxJumps = 2,
    minRelation = -0.05,
    hostileRelDrop = -0.10,
    rearSmFloor = 1,
    rearCapFloor = 1,
    rearReleaseFrac = 0.5,
    activeCap = 24,
    historyCap = 40,
    rateS = 45000,
    rateM = 120000,
    rateL = 350000,
    rateXL = 750000,
    dangerMult = 1.35,
    jumpStep = 0.10,
    allyDiscount = 0.85,
    neutralMarkup = 1.15,
    minMult = 0.80,
    maxMult = 1.25,
    minFee = 15000,
    maxFee = 15000000,
    retainerFrac = 0.20,
}

A.ESCORT_BUSY_ORDERS = {
    AICTrafficIntercept = true,
    ProtectPosition = true,
    AICOpordProtect = true,
    Escort = true,
    ProtectShip = true,
    AICBlockadePicket = true,
}

local BUSY_LOW = {}
for k, v in pairs(A.ESCORT_BUSY_ORDERS) do
    if v then BUSY_LOW[tostring(k):lower()] = k end
end

local VALID_KINDS = {
    player_hires = true,
    player_escorts = true,
    realm_hires = true,
}

local TERMINAL_STATES = {
    completed = true,
    cancelled = true,
    breached = true,
    failed = true,
}

local CLASS_WEIGHT = { l = 1, m = 2, xl = 3, s = 4 }
local CLASS_RATE_KEY = { s = "rateS", m = "rateM", l = "rateL", xl = "rateXL" }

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

local function extractCharterId(idOrCharter)
    if type(idOrCharter) == "table" then return trim(idOrCharter.id) end
    if type(idOrCharter) == "string" then return trim(idOrCharter) end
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

local function copyList(arr)
    local out = {}
    if type(arr) ~= "table" then return out end
    for i = 1, #arr do
        local s = trim(arr[i])
        if s ~= "" then out[#out + 1] = s end
    end
    return out
end

local function newState()
    return {
        v = A.ESCORT_V,
        seq = 0,
        active = {},
        history = {},
        pendingReleases = {},
        stats = {
            offered = 0,
            active = 0,
            completed = 0,
            cancelled = 0,
            breached = 0,
            failed = 0,
        },
    }
end

A._escort = A._escort or newState()
if A._escortLoaded == nil then A._escortLoaded = (A.LoadCard == nil) end

local function ensureState()
    if type(A._escort) ~= "table" then A._escort = newState() end
    local S = A._escort
    S.v = A.ESCORT_V
    S.seq = math.max(0, int(S.seq, 0))
    S.active = type(S.active) == "table" and S.active or {}
    S.history = type(S.history) == "table" and S.history or {}
    S.pendingReleases = type(S.pendingReleases) == "table" and S.pendingReleases or {}
    S.stats = type(S.stats) == "table" and S.stats or {}
    local defStats = newState().stats
    for k, dv in pairs(defStats) do
        if S.stats[k] == nil then S.stats[k] = dv end
    end
    return S
end
ensureState()

local function cloneCharter(c)
    if type(c) ~= "table" then return nil end
    return {
        id = trim(c.id),
        kind = low(c.kind),
        state = low(c.state),
        clientFac = low(c.clientFac),
        providerFac = low(c.providerFac),
        targetId = trim(c.targetId),
        shipClass = low(c.shipClass ~= nil and c.shipClass or ""),
        escortIds = copyList(c.escortIds),
        orderType = trim(c.orderType),
        targetSectorMacro = trim(c.targetSectorMacro),
        sector = trim(c.sector),
        startedAt = int(c.startedAt, 0),
        expiresAt = int(c.expiresAt, 0),
        durationS = int(c.durationS, 0),
        fee = math.max(0, int(c.fee, 0)),
        minFee = math.max(0, int(c.minFee, 0)),
        maxFee = math.max(0, int(c.maxFee, 0)),
        pid = trim(c.pid),
        paid = (c.paid == true),
        refundable = (c.refundable == true),
        settled = (c.settled == true),
        settlementError = trim(c.settlementError),
        reason = trim(c.reason),
        fault = trim(c.fault),
        refundAmt = math.max(0, int(c.refundAmt, 0)),
        keptAmt = math.max(0, int(c.keptAmt, 0)),
        refundDue = math.max(0, int(c.refundDue, 0)),
        mdRefunded = math.max(0, int(c.mdRefunded, 0)),
        mdRefundSettled = (c.mdRefundSettled == true),
        mdRefundAcct = tostring(c.mdRefundAcct or ""),
        createdAt = int(c.createdAt, 0),
        updatedAt = int(c.updatedAt, 0),
        completedAt = int(c.completedAt, 0),
        inDanger = (c.inDanger == true),
        jumps = math.max(0, int(c.jumps, 0)),
    }
end

local function trimHistory(S)
    local cap = math.max(1, int(A.ESCORT_LIMITS.historyCap, 40))
    while #S.history > cap do
        table.remove(S.history, 1)
    end
end

local function save()
    local S = ensureState()
    if S.holdFutureSv then return false end
    if not A.StoreCard then return false end
    local card = (A.NewCard and A.NewCard()) or {}
    card.sv = A.ESCORT_V
    card.mode = A.EscortMode()
    card.seq = S.seq
    card.stats = {
        offered = int(S.stats.offered, 0),
        active = int(S.stats.active, 0),
        completed = int(S.stats.completed, 0),
        cancelled = int(S.stats.cancelled, 0),
        breached = int(S.stats.breached, 0),
        failed = int(S.stats.failed, 0),
    }
    card.active = {}
    for id, c in pairs(S.active) do
        local cc = cloneCharter(c)
        if cc and cc.id ~= "" then card.active[id] = cc end
    end
    card.history = {}
    for i = 1, #S.history do
        local hc = cloneCharter(S.history[i])
        if hc then card.history[#card.history + 1] = hc end
    end
    card.pendingReleases = {}
    for i = 1, #S.pendingReleases do
        local pr = S.pendingReleases[i]
        if type(pr) == "table" then
            card.pendingReleases[#card.pendingReleases + 1] = {
                charter_id = trim(pr.charter_id),
                reason = trim(pr.reason),
                at = int(pr.at, 0),
                refund = math.max(0, int(pr.refund, 0)),
                provider = low(pr.provider),
                client = low(pr.client),
                pid = trim(pr.pid),
                kind = low(pr.kind),
            }
        end
    end
    return A.StoreCard(TOKEN, card)
end

function A.EscortResetForTest(ready)
    A._escort = newState()
    A._escortChatAwait = {}
    A._escortProbeCache = {}
    A._escortProbeSent = {}
    A._escortProbeWait = {}
    A._escortOpened = {}
    A._escortOfferSeq = 0
    A.ESCORT = { mode = 2 }
    if ready ~= nil then
        A._escortLoaded = (ready == true)
    else
        A._escortLoaded = (A.LoadCard == nil)
    end
    A._escortHydrated = (A._escortLoaded == true) and true or nil
    return A._escort
end

local function seqFromCharterId(id)
    local n = tostring(id or ""):match("^EC(%d+)$")
    return n and (tonumber(n) or 0) or 0
end

local function mergeLoadedCard(card)
    local S = ensureState()
    if type(card) ~= "table" then return end
    local sv = tonumber(card.sv)
    if sv and sv > A.ESCORT_V then
        S.holdFutureSv = true
        log(string.format("future card sv=%d > supported v%d; holding writes", math.floor(sv), A.ESCORT_V))
        return
    end
    S.holdFutureSv = nil
    if card.mode ~= nil then
        local m = int(card.mode, 2)
        if m == 0 or m == 1 or m == 2 then
            A.ESCORT.mode = m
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
    if type(card.active) == "table" then
        for id, rec in pairs(card.active) do
            if type(rec) == "table" then
                S.seq = math.max(S.seq, seqFromCharterId(rec.id or id))
                if not S.active[id] then
                    local cc = cloneCharter(rec)
                    if cc and cc.id ~= "" and not TERMINAL_STATES[cc.state] then
                        S.active[id] = cc
                    end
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
            local hc = cloneCharter(card.history[i])
            if hc and hc.id ~= "" then
                S.seq = math.max(S.seq, seqFromCharterId(hc.id))
                if not seen[hc.id] then
                    seen[hc.id] = true
                    merged[#merged + 1] = hc
                end
            end
        end
        for i = 1, #S.history do
            merged[#merged + 1] = S.history[i]
        end
        S.history = merged
        trimHistory(S)
    end
    if type(card.pendingReleases) == "table" then
        for i = 1, #card.pendingReleases do
            local pr = card.pendingReleases[i]
            if type(pr) == "table" and trim(pr.charter_id) ~= "" then
                S.pendingReleases[#S.pendingReleases + 1] = {
                    charter_id = trim(pr.charter_id),
                    reason = trim(pr.reason),
                    at = int(pr.at, 0),
                    refund = math.max(0, int(pr.refund, 0)),
                    provider = low(pr.provider),
                    client = low(pr.client),
                    pid = trim(pr.pid),
                    kind = low(pr.kind),
                }
            end
        end
        while #S.pendingReleases > 64 do
            table.remove(S.pendingReleases, 1)
        end
    end
end

function A.EscortHydrate()
    if A._escortHydrated then return end
    if not A.LoadCard then
        A._escortLoaded = true
        return
    end
    A._escortHydrated = true
    A.LoadCard(TOKEN, function(card)
        A._escortLoaded = true
        if type(card) == "table" then
            mergeLoadedCard(card)
        end
        A.EscortSyncModeMd()
        A.EscortFlushPendingReleases()
    end)
end

-- ---------------------------------------------------------------- mode & convoy settings gates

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

function A.EscortMode()
    if A.TuneDef and A.TuneDef("p_escortCharter") and A.TuneGet then
        local ok, tv = pcall(A.TuneGet, "p_escortCharter")
        if ok and tv ~= nil then
            return clampMode(tv, 2)
        end
    end
    return clampMode(A.ESCORT and A.ESCORT.mode, 2)
end

function A.EscortConvoyMode()
    if A.TuneDef and A.TuneDef("e_convoyEscort") and A.TuneGet then
        local ok, tv = pcall(A.TuneGet, "e_convoyEscort")
        if ok and tv ~= nil then
            return clampMode(tv, 1)
        end
    end
    return clampMode(A.ESCORT and A.ESCORT.convoy, 1)
end

function A.EscortConvoyAllowed(inDanger)
    if A.EscortMode() == 0 then return false end
    local cm = A.EscortConvoyMode()
    if cm == 0 then return false end
    if cm == 1 then return inDanger == true end
    return true
end

function A.EscortAllowsKind(kind)
    local k = low(kind)
    if not VALID_KINDS[k] then return false end
    local m = A.EscortMode()
    if m == 0 then return false end
    if m == 1 then
        return (k == "player_hires" or k == "player_escorts")
    end
    return true
end

function A.EscortSyncModeMd()
    if AddUITriggeredEvent then
        local m = A.EscortMode()
        if m == 0 then
            pcall(AddUITriggeredEvent, "ai_influence", "escort_mode_0")
        elseif m == 1 then
            pcall(AddUITriggeredEvent, "ai_influence", "escort_mode_1")
        else
            pcall(AddUITriggeredEvent, "ai_influence", "escort_mode_2")
        end
    end
end

-- Queue pending MD escort releases AND emit escort_release trigger when event channel is active.
local function emitReleaseEvent(charterId, reason, extra)
    local S = ensureState()
    local cid = trim(charterId ~= nil and charterId or "*")
    if cid == "" then cid = "*" end
    local rsn = trim(reason or "")
    local ex = type(extra) == "table" and extra or {}
    local item = {
        charter_id = cid,
        reason = rsn,
        at = nowSec(),
        refund = math.max(0, int(ex.refund, 0)),
        provider = low(ex.provider),
        client = low(ex.client),
        pid = trim(ex.pid),
        kind = low(ex.kind),
    }
    S.pendingReleases[#S.pendingReleases + 1] = item
    while #S.pendingReleases > 64 do
        table.remove(S.pendingReleases, 1)
    end
    if AddUITriggeredEvent then
        pcall(emitUi,  "escort_release", {
            id = cid,
            reason = rsn,
            refund = item.refund,
            provider = item.provider,
            client = item.client,
            pid = item.pid,
            kind = item.kind,
        })
    end
end

function A.EscortPendingReleases()
    local S = ensureState()
    local out = {}
    for i = 1, #S.pendingReleases do
        local pr = S.pendingReleases[i]
        if type(pr) == "table" then
            out[#out + 1] = {
                charter_id = trim(pr.charter_id),
                reason = trim(pr.reason),
                at = int(pr.at, 0),
                refund = math.max(0, int(pr.refund, 0)),
                provider = low(pr.provider),
                client = low(pr.client),
                pid = trim(pr.pid),
                kind = low(pr.kind),
            }
        end
    end
    return out
end

function A.EscortDrainReleases()
    local S = ensureState()
    local out = A.EscortPendingReleases()
    if #S.pendingReleases > 0 then
        S.pendingReleases = {}
        save()
    end
    return out
end

function A.EscortFlushPendingReleases()
    local drained = A.EscortDrainReleases()
    if AddUITriggeredEvent then
        for i = 1, #drained do
            local pr = drained[i]
            pcall(emitUi,  "escort_release", {
                id = pr.charter_id,
                reason = pr.reason,
                refund = math.max(0, int(pr.refund, 0)),
                provider = low(pr.provider),
                client = low(pr.client),
                pid = trim(pr.pid),
                kind = low(pr.kind),
            })
        end
    end
    return #drained
end

local function emitCharterBus(c, actor, peer, what, ts)
    if not (A.BusEmit and type(c) == "table") then return end
    local vis = (c.state == "breached") and "public" or "faction"
    pcall(A.BusEmit, {
        type = "promise",
        subtype = "escort_charter_" .. tostring(c.state or "update"),
        source = "escort",
        who = actor,
        target = peer,
        where = c.sector ~= "" and c.sector or c.targetSectorMacro,
        when = nowSec(ts),
        what = what,
        vis = vis,
        act = (c.state ~= "offered"),
        meta = {
            charter_id = c.id,
            kind = c.kind,
            state = c.state,
            target_id = c.targetId,
            fee = c.fee,
        },
    })
end

function A.EscortSetMode(v)
    local m = clampMode(v, 2)
    A.ESCORT = A.ESCORT or {}
    A.ESCORT.mode = m
    if m == 0 then
        A.EscortCancelAll("mode_off")
        emitReleaseEvent("*", "mode_off")
    elseif m == 1 then
        local S = ensureState()
        local ids = {}
        for id, c in pairs(S.active) do
            if c and c.kind == "realm_hires" and not TERMINAL_STATES[c.state] then
                ids[#ids + 1] = id
            end
        end
        table.sort(ids)
        for i = 1, #ids do
            A.EscortCancel(ids[i], "player_only", { reason = "player_only" })
        end
    end
    save()
    A.EscortSyncModeMd()
    return true
end

-- ---------------------------------------------------------------- pure engine rules

-- Neg_escort contract (md/ai_influence_diplomacy.xml:1532-1546):
-- Same trueowner uses vanilla Escort; cross-owner must use ProtectShip.
function A.EscortOrderForOwners(escortOwner, targetOwner)
    local eo, to = low(escortOwner), low(targetOwner)
    if eo == "" or to == "" then return nil, "missing_owner" end
    if eo == to then return "Escort" end
    return "ProtectShip"
end

-- #185 P2 queue inspection rule: walk the entire ship.orders list without stopping
-- behind transient interrupts such as Flee, Resupply, DockAndWait, or Wait.
function A.EscortHasBusyOrder(orders)
    if type(orders) ~= "table" then return false, nil end
    for i = 1, #orders do
        local entry = orders[i]
        local raw = ""
        if type(entry) == "string" then
            raw = trim(entry)
        elseif type(entry) == "table" then
            raw = trim(entry.id or entry.order or entry.name)
        end
        if raw ~= "" then
            if A.ESCORT_BUSY_ORDERS[raw] then
                return true, raw
            end
            local canon = BUSY_LOW[raw:lower()]
            if canon then
                return true, canon
            end
        end
    end
    return false, nil
end

-- #188 override-suspension contract:
-- Ignore order-cancelled notifications caused by a transient pilot override (isoverride == true).
function A.EscortOverrideShouldIgnoreCancel(ev)
    if type(ev) ~= "table" then return false end
    return (ev.paramExists == true and ev.activeOrderIsOverride == true)
end

-- Filter and select existing operational warships while protecting rear-sector garrisons (max half, keep >= 1) and contested sectors.
function A.EscortFilterCandidates(candidates, sectorCounts, maxCount, providerFac)
    local L = A.ESCORT_LIMITS
    local prov = low(providerFac)
    local lim = (maxCount == nil) and L.maxEscorts or math.max(0, math.min(int(maxCount, 0), L.maxEscorts))
    local selectedIds, selectedShips, rejected = {}, {}, {}

    local localSec = {}
    if type(sectorCounts) == "table" then
        for secKey, sc in pairs(sectorCounts) do
            if type(sc) == "table" then
                local sk = low(secKey)
                local initSm = math.max(0, int(sc.sm, 0))
                local initCap = math.max(0, int(sc.cap, 0))
                localSec[sk] = {
                    sm = initSm,
                    cap = initCap,
                    initSm = initSm,
                    initCap = initCap,
                    relSm = 0,
                    relCap = 0,
                    rear = (sc.rear ~= false),
                    contested = (sc.contested == true),
                }
            end
        end
    end

    local pool = {}
    for _, c in ipairs(type(candidates) == "table" and candidates or {}) do
        if type(c) == "table" then
            local cid = trim(c.id)
            local owner = low(c.trueOwner ~= nil and c.trueOwner or c.owner)
            local cls = low(c.class ~= nil and c.class or c.shipClass)
            local defOrd = low(c.defaultOrder or c.defaultorder)
            local isJobPatrol = (c.isJobShip == true or c.isjobship == true) and defOrd == "patrol"
            local jumps = int(c.jumps, 0)
            local rejectWhy = nil
            if cid == "" then
                rejectWhy = "missing_id"
            elseif c.operational == false then
                rejectWhy = "not_operational"
            elseif c.docked == true then
                rejectWhy = "docked"
            elseif c.isUnit == true then
                rejectWhy = "is_unit"
            elseif owner == "player" then
                rejectWhy = "player_owned"
            elseif prov ~= "" and owner ~= prov then
                rejectWhy = "wrong_owner"
            elseif c.commandeered == true then
                rejectWhy = "already_commandeered"
            elseif defOrd == "police" or defOrd == "deploy_static_defense_strategy" or defOrd == "deploystaticdefensestrategy" then
                rejectWhy = "police_or_static"
            elseif c.commandeerable == false and not isJobPatrol then
                rejectWhy = "not_commandeerable"
            elseif jumps < 0 or jumps > L.maxJumps then
                rejectWhy = "out_of_range"
            elseif not CLASS_WEIGHT[cls] then
                rejectWhy = "invalid_class"
            else
                local busy, busyOrd = A.EscortHasBusyOrder(c.orders)
                if busy then
                    rejectWhy = "busy_order:" .. tostring(busyOrd)
                end
            end

            if rejectWhy then
                rejected[#rejected + 1] = { id = cid, reason = rejectWhy }
            else
                local subCnt = int(c.subordinates, 0)
                local hasSubs = (subCnt > 0) or (c.hasSubordinates == true)
                pool[#pool + 1] = {
                    raw = c,
                    id = cid,
                    cls = cls,
                    jumps = jumps,
                    hasSubs = hasSubs,
                    secKey = low(c.sectorMacro ~= nil and c.sectorMacro or c.sector),
                }
            end
        end
    end

    table.sort(pool, function(a, b)
        if a.hasSubs ~= b.hasSubs then return not a.hasSubs end
        if a.jumps ~= b.jumps then return a.jumps < b.jumps end
        local wa, wb = CLASS_WEIGHT[a.cls] or 9, CLASS_WEIGHT[b.cls] or 9
        if wa ~= wb then return wa < wb end
        return a.id < b.id
    end)

    for i = 1, #pool do
        local item = pool[i]
        if #selectedIds >= lim then
            rejected[#rejected + 1] = { id = item.id, reason = "max_cap" }
        else
            local sc = localSec[item.secKey]
            local isCap = (item.cls == "l" or item.cls == "xl")
            local isContested = ((sc and sc.contested) or (item.raw.contested == true)) == true
            if isContested then
                rejected[#rejected + 1] = { id = item.id, reason = "contested_sector" }
            else
                local floorOk = true
                if sc and sc.rear then
                    if isCap then
                        if ((sc.relCap + 1) * 2 > sc.initCap) or (sc.cap - 1 < L.rearCapFloor) then floorOk = false end
                    else
                        if ((sc.relSm + 1) * 2 > sc.initSm) or (sc.sm - 1 < L.rearSmFloor) then floorOk = false end
                    end
                elseif not sc and item.raw.rear == true then
                    floorOk = false
                end

                if not floorOk then
                    rejected[#rejected + 1] = { id = item.id, reason = "rear_garrison_floor" }
                else
                    if sc then
                        if isCap then
                            sc.cap = sc.cap - 1
                            sc.relCap = sc.relCap + 1
                        else
                            sc.sm = sc.sm - 1
                            sc.relSm = sc.relSm + 1
                        end
                    end
                    selectedIds[#selectedIds + 1] = item.id
                    selectedShips[#selectedShips + 1] = item.raw
                end
            end
        end
    end

    return selectedIds, selectedShips, rejected
end

-- ---------------------------------------------------------------- pricing & refund math

function A.EscortQuote(opts)
    if type(opts) ~= "table" then return nil, "invalid_opts" end
    local L = A.ESCORT_LIMITS
    local rel = tonumber(opts.relation)
    if rel == nil then rel = 0.0 end
    if rel < L.minRelation then
        return nil, "hostile_relation"
    end

    local classes = type(opts.classes) == "table" and opts.classes or nil
    local count = opts.count ~= nil and int(opts.count, 0) or ((classes and #classes > 0) and #classes or 1)
    if count < 1 or count > L.maxEscorts then
        return nil, "invalid_count"
    end

    local targetSector = trim(opts.targetSectorMacro)
    local jumps = int(opts.jumps, 0)
    if jumps < 0 or jumps > L.maxJumps then
        return nil, "out_of_range"
    end

    local dur
    if opts.durationS ~= nil then
        dur = int(opts.durationS, 0)
    elseif targetSector ~= "" then
        local estJumps = math.max(0, int(opts.estimatedJumps, jumps))
        dur = math.min(L.maxDurationS, math.max(L.minDurationS, (estJumps + 1) * 900))
    else
        dur = L.defaultDurationS
    end
    if dur < L.minCustomDurationS or dur > L.maxDurationS then
        return nil, "invalid_duration"
    end

    local hourly = 0
    for i = 1, count do
        local cls = classes and classes[i] and low(classes[i]) or low(opts.class or "m")
        local rKey = CLASS_RATE_KEY[cls] or "rateM"
        hourly = hourly + (L[rKey] or L.rateM)
    end

    local dangerFactor = (opts.inDanger == true) and L.dangerMult or 1.0
    local jumpFactor = 1.0 + (L.jumpStep * jumps)
    local relFactor = 1.0
    if rel >= 0.20 then
        relFactor = L.allyDiscount
    elseif rel < 0.02 then
        relFactor = L.neutralMarkup
    end

    local rawFee = hourly * (dur / 3600) * dangerFactor * jumpFactor * relFactor
    local fee = math.max(L.minFee, math.min(L.maxFee, math.floor(rawFee + 0.5)))
    local minFee = math.max(L.minFee, math.min(L.maxFee, math.floor(fee * L.minMult)))
    local maxFee = math.max(minFee, math.min(L.maxFee, math.floor(fee * L.maxMult)))

    local payerFac = low(opts.payerFac)
    if payerFac ~= "" and payerFac ~= "player" and A.TREASURY_ENABLED and A.TreasuryPic and A.TreasuryPower then
        local pic = A.TreasuryPic(payerFac)
        if pic then
            local ent = A.TreasuryEntry and A.TreasuryEntry(payerFac) or nil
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

    if opts.playerCredits ~= nil and tonumber(opts.playerCredits) < fee then
        return nil, "insufficient_credits"
    end

    return {
        fee = fee,
        minFee = minFee,
        maxFee = maxFee,
        durationS = dur,
        count = count,
    }
end

function A.EscortRefundMath(charter, abortAt, fault)
    if type(charter) ~= "table" then return { refund = 0, kept = 0, servedS = 0, totalS = 0 } end
    local L = A.ESCORT_LIMITS
    local fee = math.max(0, int(charter.fee, 0))
    local startedAt = int(charter.startedAt, 0)
    local expiresAt = int(charter.expiresAt, 0)
    local totalS = expiresAt - startedAt
    if totalS <= 0 then
        totalS = math.max(1, int(charter.durationS, L.defaultDurationS))
    end
    local f = low(fault)
    local st = low(charter.state)

    if f == "completed" or f == "combat_loss" or f == "client_breach" then
        return { refund = 0, kept = fee, servedS = totalS, totalS = totalS }
    end
    if f == "provider_pre_dispatch" or st == "offered" or startedAt <= 0 then
        local ref = (charter.paid == true) and fee or 0
        return { refund = ref, kept = 0, servedS = 0, totalS = totalS }
    end

    local servedS = 0
    if abortAt ~= nil then
        servedS = math.max(0, math.min(totalS, int(abortAt, startedAt) - startedAt))
    end

    if f == "provider_recall" or f == "hostile_relation_drop" or f == "mode_off" or f == "player_only" or f == "provider_breach" then
        local refund = math.floor(fee * (totalS - servedS) / totalS)
        local kept = math.max(0, fee - refund)
        return { refund = refund, kept = kept, servedS = servedS, totalS = totalS }
    end

    if f == "client_cancel" then
        local retainer = math.floor(fee * L.retainerFrac)
        local proKept = math.floor(fee * servedS / totalS)
        local kept = math.min(fee, math.max(retainer, proKept))
        local refund = math.max(0, fee - kept)
        return { refund = refund, kept = kept, servedS = servedS, totalS = totalS }
    end

    local refund = math.floor(fee * (totalS - servedS) / totalS)
    return { refund = refund, kept = math.max(0, fee - refund), servedS = servedS, totalS = totalS }
end

-- ---------------------------------------------------------------- charter lifecycle

local function countActive(S)
    local n = 0
    for _, c in pairs(S.active) do
        if type(c) == "table" and not TERMINAL_STATES[c.state] then n = n + 1 end
    end
    return n
end

local function moveToHistory(S, c)
    S.active[c.id] = nil
    S.history[#S.history + 1] = cloneCharter(c)
    trimHistory(S)
end

local function buildCharterLabel(c)
    if type(c) ~= "table" then return "" end
    local nEsc = type(c.escortIds) == "table" and #c.escortIds or 0
    local scope = (c.targetSectorMacro ~= "" and c.targetSectorMacro) or (tostring(math.floor((tonumber(c.durationS) or 0) / 60)) .. "m")
    return string.format("%s: %s guards %s (%d escort%s, %s, %d Cr, %s)",
        tostring(c.id), tostring(c.providerFac), tostring(c.targetId), nEsc, (nEsc == 1 and "" or "s"), scope, int(c.fee, 0), tostring(c.state))
end

function A.EscortOffer(spec)
    if type(spec) ~= "table" then return nil, "invalid_spec" end
    local S = ensureState()
    local kind = low(spec.kind ~= nil and spec.kind or "player_hires")
    if not VALID_KINDS[kind] then return nil, "invalid_kind" end
    if not A.EscortAllowsKind(kind) then
        return nil, (A.EscortMode() == 0) and "mode_off" or "player_only"
    end
    if countActive(S) >= A.ESCORT_LIMITS.activeCap then
        return nil, "active_cap"
    end

    local clientFac = low(spec.clientFac ~= nil and spec.clientFac or (kind == "player_hires" and "player" or ""))
    local providerFac = low(spec.providerFac ~= nil and spec.providerFac or (kind == "player_escorts" and "player" or ""))
    local targetId = trim(spec.targetId)
    if clientFac == "" or providerFac == "" or targetId == "" then
        return nil, "missing_party"
    end

    local escortIds = {}
    local seenEsc = {}
    for _, eid in ipairs(copyList(spec.escortIds)) do
        if eid == targetId then return nil, "self_escort" end
        if not seenEsc[eid] then
            seenEsc[eid] = true
            escortIds[#escortIds + 1] = eid
        end
    end
    if #escortIds > A.ESCORT_LIMITS.maxEscorts then
        return nil, "escort_cap"
    end
    if kind ~= "player_escorts" and spec.requireEscorts ~= false and type(spec.escortIds) == "table" and #escortIds == 0 then
        return nil, "no_escorts"
    end

    local count = (spec.count ~= nil) and int(spec.count, 0) or ((#escortIds > 0) and #escortIds or 1)
    if #escortIds > 0 and count ~= #escortIds then count = #escortIds end

    local qOpts = {
        relation = spec.relation,
        count = count,
        classes = spec.classes,
        class = spec.class,
        durationS = spec.durationS,
        targetSectorMacro = spec.targetSectorMacro,
        estimatedJumps = spec.estimatedJumps,
        jumps = spec.jumps,
        inDanger = spec.inDanger,
        payerFac = clientFac,
        playerCredits = (clientFac == "player") and spec.playerCredits or nil,
    }
    local quote, qErr = A.EscortQuote(qOpts)
    if not quote then return nil, qErr end

    local fee = (spec.fee ~= nil) and int(spec.fee, quote.fee) or quote.fee
    if fee < quote.minFee or fee > quote.maxFee then
        return nil, "fee_out_of_bounds"
    end
    if clientFac == "player" and spec.playerCredits ~= nil and tonumber(spec.playerCredits) < fee then
        return nil, "insufficient_credits"
    end

    local orderType = trim(spec.orderType)
    if orderType == "" then
        if kind == "player_escorts" then
            orderType = "PlayerManual"
        else
            local ord, oErr = A.EscortOrderForOwners(providerFac, clientFac)
            if not ord then return nil, oErr end
            orderType = ord
        end
    end

    local ts = nowSec(spec.now)
    local function idUsed(id)
        if S.active[id] then return true end
        for i = 1, #S.history do
            if S.history[i] and S.history[i].id == id then return true end
        end
        return false
    end
    repeat
        S.seq = S.seq + 1
    until not idUsed("EC" .. tostring(S.seq))
    local cid = "EC" .. tostring(S.seq)
    local charter = {
        id = cid,
        kind = kind,
        state = "offered",
        clientFac = clientFac,
        providerFac = providerFac,
        targetId = targetId,
        shipClass = low(spec.class ~= nil and spec.class or "m"),
        escortIds = escortIds,
        orderType = orderType,
        targetSectorMacro = trim(spec.targetSectorMacro),
        sector = trim(spec.sector),
        startedAt = 0,
        expiresAt = 0,
        durationS = quote.durationS,
        fee = fee,
        minFee = quote.minFee,
        maxFee = quote.maxFee,
        pid = trim(spec.pid),
        paid = (spec.paid == true),
        refundable = (spec.refundable ~= false),
        settled = false,
        reason = "",
        fault = "",
        refundAmt = 0,
        keptAmt = 0,
        refundDue = 0,
        mdRefunded = 0,
        mdRefundSettled = false,
        mdRefundAcct = "",
        createdAt = ts,
        updatedAt = ts,
        completedAt = 0,
        inDanger = (spec.inDanger == true),
        jumps = math.max(0, int(spec.jumps, 0)),
    }
    S.active[cid] = charter
    S.stats.offered = S.stats.offered + 1
    log(string.format("OFFER %s kind=%s client=%s provider=%s target=%s order=%s fee=%d dur=%d",
        cid, kind, clientFac, providerFac, targetId, orderType, fee, quote.durationS))
    emitCharterBus(charter, providerFac, clientFac,
        string.format("Escort charter %s offered for %s (%d Cr)", cid, targetId, fee), ts)
    save()
    return cloneCharter(charter)
end

function A.EscortDispatchMd(idOrCharter, opts)
    local cid = extractCharterId(idOrCharter)
    if cid == "" then return nil, "invalid_id" end
    local S = ensureState()
    local c = S.active[cid]
    if not c then return nil, "not_found" end
    if c.state ~= "offered" then return nil, "invalid_state" end
    if not A.EscortAllowsKind(c.kind) then
        return nil, (A.EscortMode() == 0) and "mode_off" or "player_only"
    end
    opts = type(opts) == "table" and opts or {}
    local maxe = (#c.escortIds > 0) and #c.escortIds or int(opts.count, 1)
    maxe = math.max(1, math.min(A.ESCORT_LIMITS.maxEscorts, maxe))
    local pay = {
        id = c.id,
        kind = c.kind,
        client = c.clientFac,
        provider = c.providerFac,
        target = c.targetId,
        cls = low(opts.class or c.shipClass or ""),
        spk = trim(opts.spk or ""),
        dur = math.max(A.ESCORT_LIMITS.minCustomDurationS, int(c.durationS, A.ESCORT_LIMITS.defaultDurationS)),
        maxe = maxe,
        sec = c.targetSectorMacro,
        fee = math.max(0, int(c.fee, 0)),
        paid = (c.paid == true) and 1 or 0,
        ne = #c.escortIds,
        e1 = c.escortIds[1] or "",
        e2 = c.escortIds[2] or "",
        e3 = c.escortIds[3] or "",
    }
    if AddUITriggeredEvent then
        pcall(emitUi,  "escort_dispatch", pay)
    end
    return true, pay
end

function A.EscortActivate(idOrCharter, opts)
    local cid = extractCharterId(idOrCharter)
    if cid == "" then return nil, "invalid_id" end
    local S = ensureState()
    local c = S.active[cid]
    if not c then return nil, "not_found" end
    if c.state ~= "offered" then return nil, "invalid_state" end
    if not A.EscortAllowsKind(c.kind) then
        return nil, (A.EscortMode() == 0) and "mode_off" or "player_only"
    end
    opts = type(opts) == "table" and opts or {}
    if type(opts.escortIds) == "table" then
        local eids = copyList(opts.escortIds)
        if #eids > A.ESCORT_LIMITS.maxEscorts then return nil, "escort_cap" end
        c.escortIds = eids
    end
    if c.kind ~= "player_escorts" and #c.escortIds == 0 then
        return nil, "no_escorts"
    end
    local ts = nowSec(opts.now)
    c.state = "active"
    c.startedAt = ts
    c.expiresAt = ts + math.max(A.ESCORT_LIMITS.minCustomDurationS, int(c.durationS, A.ESCORT_LIMITS.defaultDurationS))
    c.updatedAt = ts
    if opts.paid ~= nil then c.paid = (opts.paid == true) end
    if trim(opts.pid) ~= "" then c.pid = trim(opts.pid) end
    if trim(opts.sector) ~= "" then c.sector = trim(opts.sector) end
    S.stats.active = S.stats.active + 1
    log(string.format("ACTIVE %s escorts=%d order=%s expires=%d", c.id, #c.escortIds, c.orderType, c.expiresAt))
    ledgerLog(string.format("ESCORT %s ACTIVE %s -> %s escorts=%d fee=%d", c.id, c.providerFac, c.clientFac, #c.escortIds, c.fee))
    emitCharterBus(c, c.providerFac, c.clientFac,
        string.format("Escort charter %s active protecting %s", c.id, c.targetId), ts)
    save()
    return cloneCharter(c)
end

local function trySettleMove(payer, payee, amount, reason)
    if type(A.TreasuryAtomicMove) == "function" then
        return A.TreasuryAtomicMove(payer, payee, amount, reason, true)
    end
    if type(A.TreasuryMove) ~= "function" then
        return false, "treasury_unavailable"
    end
    local ok, res = pcall(A.TreasuryMove, payer, payee, amount, reason, true)
    if not ok or res == false then
        return false, ok and "treasury_rejected" or tostring(res or "treasury_error")
    end
    return true, nil
end

function A.EscortComplete(idOrCharter, opts)
    local cid = extractCharterId(idOrCharter)
    if cid == "" then return nil, "invalid_id" end
    local S = ensureState()
    local c = S.active[cid]
    if not c then return nil, "not_found" end
    if c.state ~= "active" then return nil, "invalid_state" end
    opts = type(opts) == "table" and opts or {}
    local ts = nowSec(opts.now)
    if c.kind == "realm_hires" and c.fee > 0 and not c.settled then
        local settledOk, settleErr = trySettleMove(c.clientFac, c.providerFac, c.fee, "escort charter " .. c.id)
        if not settledOk then
            c.settlementError = trim(settleErr or "settlement_failed")
            if c.settlementError == "" then c.settlementError = "settlement_failed" end
            c.updatedAt = ts
            log(string.format("COMPLETE_DEFER %s reason=settlement_failed err=%s", c.id, c.settlementError))
            save()
            return nil, "settlement_failed"
        end
        c.settled = true
        c.settlementError = ""
    elseif opts.settled ~= nil then
        c.settled = (opts.settled == true)
        if c.settled then c.settlementError = "" end
    end
    c.state = "completed"
    c.reason = trim(opts.reason ~= nil and opts.reason or "completed")
    c.fault = "completed"
    c.refundAmt = 0
    c.keptAmt = c.fee
    c.completedAt = ts
    c.updatedAt = ts
    S.stats.completed = S.stats.completed + 1
    log(string.format("COMPLETE %s reason=%s kept=%d", c.id, c.reason, c.keptAmt))
    ledgerLog(string.format("ESCORT %s COMPLETED %s -> %s kept=%d", c.id, c.providerFac, c.clientFac, c.keptAmt))
    emitCharterBus(c, c.providerFac, c.clientFac,
        string.format("Escort charter %s completed for %s", c.id, c.targetId), ts)
    emitReleaseEvent(c.id, "completed")
    moveToHistory(S, c)
    save()
    return cloneCharter(c)
end

function A.EscortReconcileSettlement(idOrCharter, opts)
    local cid = extractCharterId(idOrCharter)
    if cid == "" then return nil, "invalid_id" end
    local S = ensureState()
    local c = S.active[cid]
    if not c then
        for i = #S.history, 1, -1 do
            if S.history[i] and S.history[i].id == cid then
                c = S.history[i]
                break
            end
        end
    end
    if not c then return nil, "not_found" end
    if c.kind ~= "realm_hires" or c.fee <= 0 or c.settled then
        return cloneCharter(c)
    end
    if c.state == "offered" then
        return nil, "invalid_state"
    end
    if c.state == "active" and trim(c.settlementError) == "" then
        return nil, "invalid_state"
    end
    local settleAmt = 0
    if c.state == "completed" then
        settleAmt = math.max(0, int(int(c.keptAmt, 0) > 0 and c.keptAmt or c.fee, 0))
    elseif c.state == "active" then
        settleAmt = math.max(0, int(c.fee, 0))
    elseif TERMINAL_STATES[c.state] then
        if int(c.startedAt, 0) > 0 and low(c.fault) ~= "provider_pre_dispatch" then
            settleAmt = math.max(0, int(c.keptAmt, 0))
        end
    else
        return nil, "invalid_state"
    end
    if settleAmt <= 0 then
        return nil, "nothing_to_settle"
    end
    opts = type(opts) == "table" and opts or {}
    local ts = nowSec(opts.now)
    local settledOk, settleErr = trySettleMove(c.clientFac, c.providerFac, settleAmt, "escort charter " .. c.id)
    if not settledOk then
        c.settlementError = trim(settleErr or "settlement_failed")
        if c.settlementError == "" then c.settlementError = "settlement_failed" end
        c.updatedAt = ts
        save()
        return nil, "settlement_failed"
    end
    c.settled = true
    c.settlementError = ""
    c.updatedAt = ts
    save()
    return cloneCharter(c)
end

local function findCharter(S, cid)
    if cid == "" or type(S) ~= "table" then return nil end
    if type(S.active) == "table" and S.active[cid] then
        return S.active[cid]
    end
    if type(S.history) == "table" then
        for i = #S.history, 1, -1 do
            if S.history[i] and S.history[i].id == cid then
                return S.history[i]
            end
        end
    end
    return nil
end

local function resolveCharterRefund(c, m, opts)
    local mdSettled = (opts.mdSettled == true) or (c.mdRefundSettled == true)
    if mdSettled then
        local actualRef = (opts.mdRefund ~= nil) and math.max(0, int(opts.mdRefund, 0)) or math.max(0, int(c.mdRefunded, 0))
        actualRef = math.min(math.max(0, int(c.fee, 0)), actualRef)
        c.refundDue = (opts.mdDue ~= nil) and math.max(0, int(opts.mdDue, 0)) or m.refund
        c.refundAmt = actualRef
        c.keptAmt = math.max(0, int(c.fee, 0) - actualRef)
        c.mdRefunded = actualRef
        c.mdRefundSettled = true
        if opts.mdRefundAcct ~= nil then c.mdRefundAcct = tostring(opts.mdRefundAcct) end
        return nil
    end
    c.refundDue = m.refund
    c.refundAmt = m.refund
    c.keptAmt = m.kept
    if c.kind == "player_hires" and c.paid and c.refundAmt > 0 and trim(c.pid) ~= "" then
        return { refund = c.refundAmt, provider = c.providerFac, client = c.clientFac, pid = c.pid, kind = c.kind }
    end
    return nil
end

function A.EscortCancel(idOrCharter, fault, opts)
    local cid = extractCharterId(idOrCharter)
    if cid == "" then return nil, "invalid_id" end
    local S = ensureState()
    local c = S.active[cid]
    if not c then return nil, "not_found" end
    if TERMINAL_STATES[c.state] then return nil, "invalid_state" end
    opts = type(opts) == "table" and opts or {}
    local ts = nowSec(opts.now)
    local f = low(fault ~= nil and fault or (c.state == "offered" and "provider_pre_dispatch" or "client_cancel"))
    local m = A.EscortRefundMath(c, ts, f)
    c.state = "cancelled"
    c.fault = f
    c.reason = trim(opts.reason ~= nil and opts.reason or f)
    local relExtra = resolveCharterRefund(c, m, opts)
    c.completedAt = ts
    c.updatedAt = ts
    S.stats.cancelled = S.stats.cancelled + 1
    log(string.format("CANCEL %s fault=%s refund=%d kept=%d", c.id, f, c.refundAmt, c.keptAmt))
    ledgerLog(string.format("ESCORT %s CANCELLED fault=%s refund=%d kept=%d", c.id, f, c.refundAmt, c.keptAmt))
    emitCharterBus(c, c.clientFac, c.providerFac,
        string.format("Escort charter %s cancelled (%s)", c.id, c.reason), ts)
    emitReleaseEvent(c.id, c.reason, relExtra)
    moveToHistory(S, c)
    save()
    return cloneCharter(c)
end

function A.EscortBreach(idOrCharter, culpritFac, reason, opts)
    local cid = extractCharterId(idOrCharter)
    if cid == "" then return nil, "invalid_id" end
    local S = ensureState()
    local c = S.active[cid]
    if not c then return nil, "not_found" end
    if TERMINAL_STATES[c.state] then return nil, "invalid_state" end
    opts = type(opts) == "table" and opts or {}
    local ts = nowSec(opts.now)
    local culprit = low(culpritFac)
    if culprit == "" then culprit = c.providerFac end
    local victim = (culprit == c.clientFac) and c.providerFac or c.clientFac
    local fault = (culprit == c.clientFac) and "client_breach" or "provider_breach"
    local m = A.EscortRefundMath(c, ts, fault)

    c.state = "breached"
    c.fault = fault
    c.reason = trim(reason ~= nil and reason or "breach")
    local relExtra = resolveCharterRefund(c, m, opts)
    c.completedAt = ts
    c.updatedAt = ts
    S.stats.breached = S.stats.breached + 1

    if A.HarmRecord and culprit ~= "" and victim ~= "" and culprit ~= victim then
        pcall(A.HarmRecord, {
            k = "demand_broken",
            by = culprit,
            on = victim,
            w = c.sector ~= "" and c.sector or nil,
            src = "lua:escort",
            vs = 1,
            dk = "escort:" .. tostring(c.id),
        })
    end

    log(string.format("BREACH %s culprit=%s victim=%s reason=%s refund=%d", c.id, culprit, victim, c.reason, c.refundAmt))
    ledgerLog(string.format("ESCORT %s BREACHED by=%s on=%s reason=%s", c.id, culprit, victim, c.reason))
    emitCharterBus(c, culprit, victim,
        string.format("Escort charter %s breached by %s (%s)", c.id, culprit, c.reason), ts)
    emitReleaseEvent(c.id, "breached", relExtra)
    moveToHistory(S, c)
    save()
    return cloneCharter(c)
end

function A.EscortFail(idOrCharter, reason, opts)
    local cid = extractCharterId(idOrCharter)
    if cid == "" then return nil, "invalid_id" end
    local S = ensureState()
    local c = S.active[cid]
    if not c then return nil, "not_found" end
    if TERMINAL_STATES[c.state] then return nil, "invalid_state" end
    opts = type(opts) == "table" and opts or {}
    local ts = nowSec(opts.now)
    local fault = low(opts.fault ~= nil and opts.fault or "combat_loss")
    local m = A.EscortRefundMath(c, ts, fault)
    c.state = "failed"
    c.fault = fault
    c.reason = trim(reason ~= nil and reason or "combat_loss")
    c.refundAmt = m.refund
    c.keptAmt = m.kept
    c.completedAt = ts
    c.updatedAt = ts
    S.stats.failed = S.stats.failed + 1
    log(string.format("FAIL %s reason=%s fault=%s kept=%d", c.id, c.reason, fault, m.kept))
    ledgerLog(string.format("ESCORT %s FAILED reason=%s", c.id, c.reason))
    emitCharterBus(c, c.providerFac, c.clientFac,
        string.format("Escort charter %s failed (%s)", c.id, c.reason), ts)
    emitReleaseEvent(c.id, c.reason)
    moveToHistory(S, c)
    save()
    return cloneCharter(c)
end

function A.EscortCancelAll(reason, opts)
    local S = ensureState()
    local ids = {}
    for id, c in pairs(S.active) do
        if type(c) == "table" and not TERMINAL_STATES[c.state] then
            ids[#ids + 1] = id
        end
    end
    table.sort(ids)
    local r = trim(reason ~= nil and reason or "mode_off")
    local f = low(r == "mode_off" and "mode_off" or "provider_recall")
    local n = 0
    for i = 1, #ids do
        local res = A.EscortCancel(ids[i], f, opts or { reason = r })
        if res then n = n + 1 end
    end
    return n
end

function A.EscortOnRelationCheck(facA, facB, rel, now)
    local r = tonumber(rel)
    if not r or r > A.ESCORT_LIMITS.hostileRelDrop then return 0 end
    local a, b = low(facA), low(facB)
    if a == "" or b == "" then return 0 end
    local S = ensureState()
    local ids = {}
    for id, c in pairs(S.active) do
        if type(c) == "table" and not TERMINAL_STATES[c.state] then
            if (c.clientFac == a and c.providerFac == b) or (c.clientFac == b and c.providerFac == a) then
                ids[#ids + 1] = id
            end
        end
    end
    table.sort(ids)
    local count = 0
    for i = 1, #ids do
        if A.EscortCancel(ids[i], "hostile_relation_drop", { now = now, reason = "hostile_relation_drop" }) then
            count = count + 1
        end
    end
    return count
end

function A.EscortTick(now, targetStates)
    local ts = nowSec(now)
    local S = ensureState()
    local ids = {}
    for id, c in pairs(S.active) do
        if type(c) == "table" and c.state == "active" and c.expiresAt > 0 and ts >= c.expiresAt then
            ids[#ids + 1] = id
        end
    end
    table.sort(ids)
    local done = 0
    for i = 1, #ids do
        local c = S.active[ids[i]]
        if c then
            local tInfo = type(targetStates) == "table" and targetStates[c.targetId] or nil
            local tOp = (type(tInfo) ~= "table" or tInfo.operational ~= false)
            if c.targetSectorMacro == "" and tOp then
                if A.EscortComplete(c.id, { now = ts, reason = "term_expired" }) then done = done + 1 end
            elseif c.targetSectorMacro ~= "" and type(tInfo) == "table" and low(tInfo.sectorMacro) == low(c.targetSectorMacro) and tOp then
                if A.EscortComplete(c.id, { now = ts, reason = "sector_arrived" }) then done = done + 1 end
            else
                if A.EscortFail(c.id, "term_expired_short", { now = ts, fault = "provider_recall" }) then done = done + 1 end
            end
        end
    end
    return done
end

-- ---------------------------------------------------------------- read-only UI getters

function A.EscortList(filter)
    local S = ensureState()
    local f = type(filter) == "table" and filter or {}
    local fFac = low(f.faction)
    local fState = low(f.state)
    local fKind = low(f.kind)
    local includeHistory = (f.includeHistory == true)
    local out = {}

    local function maybePush(c)
        if type(c) ~= "table" then return end
        if fState ~= "" and c.state ~= fState then return end
        if fKind ~= "" and c.kind ~= fKind then return end
        if fFac ~= "" and c.clientFac ~= fFac and c.providerFac ~= fFac then return end
        local copy = cloneCharter(c)
        copy.label = buildCharterLabel(copy)
        out[#out + 1] = copy
    end

    for _, c in pairs(S.active) do maybePush(c) end
    if includeHistory then
        for i = 1, #S.history do maybePush(S.history[i]) end
    end
    table.sort(out, function(a, b)
        if a.createdAt ~= b.createdAt then return a.createdAt > b.createdAt end
        return a.id < b.id
    end)
    return out
end

function A.EscortSummary(idOrCharter)
    local cid = extractCharterId(idOrCharter)
    if cid == "" then return nil end
    local S = ensureState()
    local c = S.active[cid]
    if not c then
        for i = #S.history, 1, -1 do
            if S.history[i] and S.history[i].id == cid then
                c = S.history[i]
                break
            end
        end
    end
    if not c then return nil end
    local copy = cloneCharter(c)
    copy.label = buildCharterLabel(copy)
    return copy
end

function A.EscortAutonomyDuty(f, opts)
    if A.EscortMode() == 0 or type(f) ~= "table" then return "" end
    local S = ensureState()
    if type(S.active) ~= "table" or next(S.active) == nil then return "" end
    local fleetIds = {}
    local cmd = trim(f.cmdid):upper()
    if cmd ~= "" then fleetIds[cmd] = true end
    for entry in tostring(f.roster or ""):gmatch("[^;]+") do
        local sid = trim(entry):match("^([%w]+%-[%w]+)")
        if sid and sid ~= "" then fleetIds[sid:upper()] = true end
    end
    if next(fleetIds) == nil then return "" end

    local function formatCr(v)
        local n = math.floor(tonumber(v) or 0)
        if A.FormatCredits then
            local ok, res = pcall(A.FormatCredits, n)
            if ok and type(res) == "string" and res ~= "" then return res end
        end
        local s = tostring(n)
        while true do
            local nx, k = s:gsub("^(-?%d+)(%d%d%d)", "%1,%2")
            s = nx
            if k == 0 then break end
        end
        return s .. " Cr"
    end

    local function clientLabel(fac)
        local lf = low(fac)
        if lf == "player" then return "the player" end
        if A.FactionName and trim(fac) ~= "" then
            local ok, res = pcall(A.FactionName, fac)
            if ok and type(res) == "string" and trim(res) ~= "" then return trim(res) end
        end
        local raw = trim(fac)
        return (raw ~= "") and raw or "the client"
    end

    local hits = {}
    for _, c in pairs(S.active) do
        if type(c) == "table" and c.state == "active" and A.EscortAllowsKind(c.kind)
           and type(c.escortIds) == "table" and #c.escortIds > 0 then
            local matched, seen = {}, {}
            for i = 1, #c.escortIds do
                local u = trim(c.escortIds[i]):upper()
                if u ~= "" and fleetIds[u] and not seen[u] then
                    seen[u] = true
                    matched[#matched + 1] = u
                end
            end
            if #matched > 0 then
                hits[#hits + 1] = { c = c, matched = matched }
            end
        end
    end
    if #hits == 0 then return "" end

    table.sort(hits, function(a, b) return tostring(a.c.id or "") < tostring(b.c.id or "") end)
    local ts = nowSec(type(opts) == "table" and opts.now or nil)
    local parts = {}
    for i = 1, #hits do
        local c = hits[i].c
        local matched = hits[i].matched
        local shipsTxt = table.concat(matched, ", ")
        local verb = (#matched == 1) and "is" or "are"
        local tgt = trim(c.targetId)
        if tgt == "" then tgt = "the guarded vessel" end
        local cli = clientLabel(c.clientFac)
        local remMin = math.max(0, math.ceil((int(c.expiresAt, 0) - ts) / 60))
        local fee = int(c.fee, 0)
        local feePart = (fee > 0) and (formatCr(fee) .. " fee") or "active duty"
        local kindTxt = (fee > 0) and "a paid escort charter" or "an active escort charter"
        parts[#parts + 1] = string.format(
            "%s %s under %s (%s) for %s, guarding %s (%d min left, %s). Engaging threats near %s fits the charter; pulling %s away from %s breaks the charter%s.",
            shipsTxt, verb, kindTxt, tostring(c.id or ""), cli, tgt, remMin, feePart,
            tgt, shipsTxt, tgt, (fee > 0) and " and forfeits the remaining fee" or "")
    end
    return "\n\nACTIVE ESCORT CHARTER: " .. table.concat(parts, "; ")
        .. " You may still break off if your faction's survival demands it, but do so knowingly."
end

-- ---------------------------------------------------------------- S2 conversation entry points (SPEC-ESCORT-CHARTER-1)

A.ESCORT_PROBE_WAIT_S = A.ESCORT_PROBE_WAIT_S or 5
A._escortChatAwait = A._escortChatAwait or {}
A._escortConvLive = A._escortConvLive or {}
A._escortProbeCache = A._escortProbeCache or {}
A._escortProbeSent = A._escortProbeSent or {}
A._escortProbeWait = A._escortProbeWait or {}
A._escortOpened = A._escortOpened or {}
local notifyDispatchOutcome
local releaseProbeWaiters

do
    local ESCORT_SPEAKER_ROLES = {
        representative = true,
        factionrepresentative = true,
        envoy = true,
        governor = true,
        manager = true,
        captain = true,
        commander = true,
        admiral = true,
        official = true,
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
    local WHY_TEXT = {
        mode_off = "escort charters are switched off",
        player_only = "that charter type is restricted by settings",
        no_ship_available = "no free warship is available within 2 jumps (patrol wings, sector garrisons, or active duties hold nearby ships)",
        insufficient_credits = "insufficient credits",
        target_not_found = "that target vessel could not be located",
        duplicate_payment_id = "that charter payment reference was already consumed",
        payment_failed = "the credit transfer could not be completed",
        invalid_provider = "no eligible provider faction",
        active_cap = "too many active escort charters are already open",
        dispatch_failed = "the warships could not accept the escort order",
    }
    local TOP_REJ_TEXT = {
        cmdr = "all nearby warships are already assigned under squadron or fleet commanders",
        comd = "all nearby warships are already committed to active fleet operations",
        ncmdrl = "nearby vessels are bound to fixed garrison or non-patrol duties",
        pol = "only sector police and static defense ships are nearby",
        contested = "nearby sectors are actively contested and cannot spare warships",
        garrison = "remaining warships are needed for sector garrison defense",
        range = "all free warships are stationed more than 2 jumps away",
        busy = "nearby warships are currently tied up on active patrol or intercept orders",
        dock = "nearby warships are docked or undergoing refit",
        unit = "only drones or defence platforms are stationed nearby",
        jobexp = "nearby patrol ships are finishing their tour of duty",
        owner = "no warships of that faction are stationed nearby",
        class = "no suitable combat warship hull is stationed nearby",
        op = "no operational warships are available nearby",
        target = "that vessel could not be located on long-range sensors",
    }

    local function whyText(code, fallback)
        local c = low(code)
        if WHY_TEXT[c] then return WHY_TEXT[c] end
        local fb = trim(fallback)
        return (fb ~= "") and fb or "the charter could not be dispatched"
    end

    local function topRejText(code, fallback)
        local c = low(code)
        if TOP_REJ_TEXT[c] then return TOP_REJ_TEXT[c] end
        local fb = trim(fallback)
        return (fb ~= "") and fb or "patrol wings and active fleet duties hold all nearby warships"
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
        local th = A._escortTestOccupiedShip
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
        local set, list, names = {}, {}, {}
        local function addName(code, nm)
            local c = trim(code):upper()
            local n = trim(nm)
            if c ~= "" and n ~= "" and n:upper() ~= c and not names[c] then
                names[c] = n
            end
        end
        local function addCode(v)
            for _, tok in ipairs(extractShipCodes(v)) do
                if not set[tok] then
                    set[tok] = true
                    list[#list + 1] = tok
                end
            end
        end
        local thNames = A._escortTestShipNames
        if thNames ~= nil then
            local rawNames = (type(thNames) == "function") and select(2, pcall(thNames, ctx)) or thNames
            if type(rawNames) == "table" then
                for k, v in pairs(rawNames) do
                    addName(k, v)
                end
            end
        end
        if type(A._tracker) == "table" and type(A._tracker.officers) == "table" then
            for _, o in ipairs(A._tracker.officers) do
                if type(o) == "table" and o.id then
                    addName(o.id, o.name)
                end
            end
        end
        local th = A._escortTestPlayerShips
        if th ~= nil then
            local raw = (type(th) == "function") and select(2, pcall(th, ctx)) or th
            if type(raw) == "table" then
                for _, v in ipairs(raw) do addCode(v) end
                for k, v in pairs(raw) do
                    if type(k) == "string" and v == true then addCode(k) end
                end
            end
            return set, list, true, names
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
                            local code, nm = GetComponentData(sid, "idcode", "name")
                            addCode(code)
                            local ctok = extractShipCodes(code)[1]
                            if ctok then addName(ctok, nm) end
                        end
                    end
                end
            end)
            if okF then return set, list, true, names end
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
        return set, list, hasHint, names
    end

    local function formatPlayerShipLabel(targetId, ctx, namesMap)
        local cid = trim(targetId):upper()
        if cid == "" then return "your vessel" end
        local nm = type(namesMap) == "table" and trim(namesMap[cid]) or ""
        if nm == "" and type(A._tracker) == "table" and type(A._tracker.officers) == "table" then
            for _, o in ipairs(A._tracker.officers) do
                if type(o) == "table" and trim(o.id):upper() == cid and trim(o.name) ~= "" then
                    nm = trim(o.name)
                    break
                end
            end
        end
        if nm == "" and trim(ctx and ctx.pshipid):upper() == cid and trim(ctx and ctx.pship_name) ~= "" then
            nm = trim(ctx.pship_name)
        end
        if nm ~= "" and nm:upper() ~= cid then
            return cid .. " (" .. nm .. ")"
        end
        return cid
    end

    local SPEAKER_SHIP_ROLES = {
        captain = true,
        commander = true,
        admiral = true,
    }

    local PROBE_FRESH_S = 300

    local function speakerShipId(ctx)
        if type(ctx) ~= "table" or not SPEAKER_SHIP_ROLES[low(ctx.role or ctx.npc_role)] then return "" end
        return extractShipCodes(ctx.npc_shipid)[1] or ""
    end

    local function getFreshProbe(fac, targetId, maxAgeS, spkId)
        local cache = A._escortProbeCache
        if type(cache) ~= "table" then return nil end
        local base = low(fac) .. "|" .. trim(targetId):upper()
        local spk = trim(spkId):upper()
        local key = (spk ~= "") and (base .. "|" .. spk) or base
        local rec = cache[key]
        if type(rec) ~= "table" then return nil end
        local now = nowSec()
        local at = tonumber(rec.at)
        if at and maxAgeS and maxAgeS > 0 and now > 0 and at > 0 and (now - at) > maxAgeS then
            return nil
        end
        return rec
    end

    function A.EscortRequestProbe(provFac, targetId, cls, spkId)
        if A.EscortMode() <= 0 or not A.EscortAllowsKind("player_hires") then return false end
        local fac = low(provFac)
        local tgt = extractShipCodes(targetId)[1] or trim(targetId):upper()
        if fac == "" or fac == "player" or tgt == "" then return false end
        local spk = extractShipCodes(spkId)[1] or trim(spkId):upper()
        A._escortProbeSent = A._escortProbeSent or {}
        local k = fac .. "|" .. tgt .. (spk ~= "" and ("|" .. spk) or "")
        local now = nowSec()
        local last = tonumber(A._escortProbeSent[k])
        if last and (now > 0 or last > 0) and (now - last) < 10 then
            return false
        end
        A._escortProbeSent[k] = now
        if AddUITriggeredEvent then
            pcall(emitUi, "escort_probe", { provider = fac, target = tgt, cls = low(cls or ""), spk = spk })
        end
        return true
    end

    local function convKey(ctx, token)
        local tok = trim(token)
        if tok ~= "" then return tok end
        local fac = low(ctx and (ctx.real_facid ~= nil and ctx.real_facid ~= "" and ctx.real_facid or ctx.faction_id))
        local tgt = low(ctx and ctx.target)
        if fac == "" and tgt == "" then return "" end
        return fac .. ":" .. tgt
    end

    function A.EscortOnOpen(param)
        local kv = {}
        if type(param) == "table" then
            kv = param
        elseif type(param) == "string" then
            local _, sepEnd = param:find("||", 1, true)
            local s = sepEnd and param:sub(sepEnd + 1) or param
            for pair in s:gmatch("([^|]+)") do
                local eq = pair:find("=", 1, true)
                if eq then kv[pair:sub(1, eq - 1)] = pair:sub(eq + 1) end
            end
        else
            return false
        end
        local octx = {
            real_facid = kv.real_facid or kv["$real_facid"],
            faction_id = kv.faction_id,
            faction = kv.faction or kv.faction_id,
            role = kv.role or kv.npc_role,
            npc_role = kv.npc_role or kv.role,
            npc_owned = kv.npc_owned,
            standing = kv.standing,
            relation = tonumber(kv.relation),
            npc_shipid = kv.npc_shipid,
            pshipid = kv.pshipid,
            fleet = kv.fleet,
            fleet_roster = kv.fleet_roster,
            player_ships = kv.player_ships,
            target = kv.target or kv.target_name or kv["$target_name"],
            courier = (kv.courier == true or tostring(kv.courier or "") == "1"),
        }
        local ok, info = A.EscortConversationEligible(octx, "")
        if not ok then return false end
        local openKey = convKey(octx, "")
        if openKey ~= "" then
            A._escortOpened = A._escortOpened or {}
            A._escortOpened[openKey] = true
        end
        local tgt = playerOccupiedShipCode(octx)
        if tgt == "" then
            local _, ownedList = getPlayerShipRoster(octx)
            tgt = ownedList[1] or ""
        end
        if tgt == "" then return false end
        local spkId = speakerShipId(octx)
        if getFreshProbe(info.fac, tgt, PROBE_FRESH_S, spkId) then return false end
        return A.EscortRequestProbe(info.fac, tgt, nil, spkId)
    end

    local function isEscortTopic(text)
        local s = " " .. low(text) .. " "
        if s == "  " then return false end
        local kws = {
            "escort", "charter", "convoy", "guard my", "guard this", "guard ship",
            "guard vessel", "guard freighter", "guard trader", "guard miner", "to guard",
            "guarding", "protect my", "protect our", "protect the", "bodyguard",
            "wingman", "warship", "frigate", "corvette", "destroyer", "safe conduct",
            "cancel escort", "release escort", "dismiss escort", "end charter",
        }
        for i = 1, #kws do
            if s:find(kws[i], 1, true) then return true end
        end
        return false
    end

    local function isEscortTurnEvidence(text)
        if isEscortTopic(text) then return true end
        local s = low(text)
        if s == "" then return false end
        local exact = {
            "escort charter", "warship escort", "declined before dispatch",
            "escort dispatch failed", "join your formation", "escrow", "escort_charter",
        }
        for i = 1, #exact do
            if s:find(exact[i], 1, true) then return true end
        end
        local hasShipWord = s:find("fighter", 1, true) or s:find("corvette", 1, true)
            or s:find("frigate", 1, true) or s:find("destroyer", 1, true)
            or s:find("warship", 1, true) or s:find("guard", 1, true)
        local hasTermsWord = s:find("credit", 1, true) or s:find(" cr", 1, true)
            or s:find("min", 1, true) or s:find("confirm", 1, true)
        return (hasShipWord ~= nil and hasTermsWord ~= nil)
    end

    local function isEscortBoundary(txt)
        local s = low(txt)
        if s == "" then return false end
        if s:sub(1, 9) == "[episode]" then return true end
        if s:find("%[escort charter .* dispatched:") then return true end
        if s:find("%[escort charter .* cancelled:") then return true end
        if s:find("%[escort charter .* completed") then return true end
        return false
    end

    local function isEscortQuoteTermsText(txt)
        local s = low(txt)
        if s == "" then return false end
        return (s:find("credit", 1, true) ~= nil or s:find(" cr", 1, true) ~= nil
            or s:find("min", 1, true) ~= nil or s:find("hour", 1, true) ~= nil
            or s:find("fee", 1, true) ~= nil or s:find("cost", 1, true) ~= nil
            or s:find("confirm", 1, true) ~= nil or s:find("offer", 1, true) ~= nil
            or s:find("quote", 1, true) ~= nil or s:find("escrow", 1, true) ~= nil
            or s:find("terms", 1, true) ~= nil)
    end

    local function isEscortAssistQuoteText(txt)
        local s = low(txt)
        if s == "" or isEscortBoundary(s) then return false end
        if s:sub(1, 1) == "[" then
            return s:find("offers ", 1, true) ~= nil and s:find("escort", 1, true) ~= nil
        end
        local hasAct = (s:find("escort", 1, true) ~= nil or s:find("charter", 1, true) ~= nil
            or s:find("guard", 1, true) ~= nil or s:find("protect", 1, true) ~= nil
            or s:find("wingman", 1, true) ~= nil or s:find("join your formation", 1, true) ~= nil)
        return hasAct and isEscortQuoteTermsText(s)
    end

    local function isEscortPureTermsBridge(role, txt)
        if role ~= "assistant" then return false end
        local s = trim(txt)
        if s == "" or s:sub(1, 1) == "[" or isEscortBoundary(s) then return false end
        return isEscortQuoteTermsText(s) and (#extractShipCodes(s) == 0)
    end

    local function isEscortNegotiationTurn(lst, i, skipBracket)
        local t = type(lst) == "table" and lst[i]
        if type(t) ~= "table" then return false, false end
        local r = low(t.role)
        local s = trim(t.text)
        if s == "" or isEscortBoundary(s) then return false, false end
        if r == "assistant" then
            if isEscortAssistQuoteText(s) then return true, false end
            if isEscortPureTermsBridge(r, s) then return true, true end
            return false, false
        elseif r == "user" then
            if skipBracket and s:sub(1, 1) == "[" then return false, false end
            if isEscortTopic(s) then return true, false end
            local nxt = lst[i + 1]
            local prv = lst[i - 1]
            if (type(nxt) == "table" and low(nxt.role) == "assistant" and isEscortAssistQuoteText(nxt.text))
               or (type(prv) == "table" and low(prv.role) == "assistant" and isEscortAssistQuoteText(prv.text)) then
                return true, false
            end
            if type(nxt) == "table" and isEscortPureTermsBridge(low(nxt.role), nxt.text)
               and type(prv) == "table" and isEscortTopic(prv.text) then
                return true, false
            end
            return false, false
        end
        return false, false
    end

    local function markEscortConvLive(ctx, token, shipId, card, textHint)
        local ck = convKey(ctx, token)
        if ck == "" then return end
        A._escortConvLive = A._escortConvLive or {}
        local prev = A._escortConvLive[ck]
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
            local tailNeg = (cardLen > 0) and select(1, isEscortNegotiationTurn(card.turns, cardLen, false)) or false
            if (tonumber(A._escortConvGen) or 0) > 0 or not tailNeg then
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
            local tailHNeg = (checkIdx > 0) and select(1, isEscortNegotiationTurn(tm.history, checkIdx, false)) or false
            if (tonumber(A._escortConvGen) or 0) > 0 or not tailHNeg then
                baseHist = checkIdx
            else
                baseHist = 0
            end
        end
        A._escortConvLive[ck] = { ttl = 3, at = nowSec(), shipId = sid, baseTurns = baseTurns, baseHist = baseHist }
    end

    local function clearEscortConvLive(ctx, token)
        local ck = convKey(ctx, token)
        if ck ~= "" and A._escortConvLive then
            A._escortConvLive[ck] = nil
        end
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
        local st = ck ~= "" and A._escortConvLive and A._escortConvLive[ck]
        local minCardIdx = (type(st) == "table" and tonumber(st.baseTurns) and st.baseTurns > 0) and (st.baseTurns + 1) or 1
        local minHistIdx = (type(st) == "table" and tonumber(st.baseHist) and st.baseHist > 0) and (st.baseHist + 1) or 1
        local function collectScoped(lst, wantRole, skipBracket, minIdx)
            if type(lst) ~= "table" then return end
            if minIdx <= 0 then minIdx = 1 end
            if minIdx > #lst then return end
            local startIdx = math.max(minIdx, #lst - 5)
            for i = #lst, startIdx, -1 do
                local okNeg, isBridge = isEscortNegotiationTurn(lst, i, skipBracket)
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

    local function resolvePlayerEscortTarget(rawTarget, text, card, ctx, token)
        local ownedSet, _, ownedKnown, ownedNames = getPlayerShipRoster(ctx)
        local typedIds = extractShipCodes(text)
        local modelId = extractShipCodes(rawTarget)[1] or ""
        local negIds = recentNegotiatedShipCodes(card, ctx, token)
        local occId = playerOccupiedShipCode(ctx)

        if #typedIds > 0 then
            if ownedKnown then
                for _, id in ipairs(typedIds) do
                    if ownedSet[id] then return id, nil, nil, ownedNames end
                end
                return "", "not_player_ship", typedIds[1], ownedNames
            end
            return typedIds[1], nil, nil, ownedNames
        end

        -- Preserve the already-negotiated ship on follow-ups (e.g. "same ship") before consulting model JSON
        for _, id in ipairs(negIds) do
            if not ownedKnown or ownedSet[id] then
                if modelId ~= "" and modelId ~= id then
                    log("CHAT escort_charter kept negotiated ship " .. id .. " (ignoring model target " .. modelId .. ")")
                end
                return id, nil, nil, ownedNames
            end
        end

        if ownedKnown then
            if modelId ~= "" and ownedSet[modelId] then return modelId, nil, nil, ownedNames end
            if modelId == "" and occId ~= "" and ownedSet[occId] then return occId, nil, nil, ownedNames end
            if modelId ~= "" then return "", "not_player_ship", modelId, ownedNames end
            return "", "missing_ship", "", ownedNames
        end

        if occId ~= "" then return occId, nil, nil, ownedNames end
        if modelId ~= "" then return "", "not_player_ship", modelId, ownedNames end
        return "", "missing_ship", "", ownedNames
    end

    local function activeChartersForFaction(fac)
        local S = ensureState()
        local f = low(fac)
        local list = {}
        for _, c in pairs(S.active) do
            if type(c) == "table" and c.kind == "player_hires" and low(c.providerFac) == f and not TERMINAL_STATES[c.state] then
                list[#list + 1] = c
            end
        end
        table.sort(list, function(a, b) return a.id < b.id end)
        return list
    end

    local function hasEscortContext(ctx, card, text, token)
        if isEscortTopic(text) then
            return true, false
        end
        local tm = rawget(_G, "X4_Terminal_Menu")
        local who = trim(ctx and ctx.target)
        if tm and tm._pendingAction and tm._pendingAction.control == "aic_escort_charter"
           and (who == "" or tostring(tm.currentContext and tm.currentContext.target or "") == who) then
            return true, false
        end
        local ck = convKey(ctx, token)
        local st = ck ~= "" and A._escortConvLive and A._escortConvLive[ck]
        local minCardIdx = (type(st) == "table" and tonumber(st.baseTurns) and st.baseTurns > 0) and (st.baseTurns + 1) or 1
        local minHistIdx = (type(st) == "table" and tonumber(st.baseHist) and st.baseHist > 0) and (st.baseHist + 1) or 1
        if type(card) == "table" and type(card.turns) == "table" and minCardIdx <= #card.turns then
            local startIdx = math.max(minCardIdx, #card.turns - 5)
            for i = #card.turns, startIdx, -1 do
                local txt = card.turns[i] and card.turns[i].text
                if isEscortBoundary(txt) then break end
                if isEscortTurnEvidence(txt) then
                    return true, false
                end
            end
        end
        if tm and type(tm.history) == "table" and who ~= ""
           and tostring(tm.currentContext and tm.currentContext.target or "") == who and minHistIdx <= #tm.history then
            local startH = math.max(minHistIdx, #tm.history - 5)
            for i = #tm.history, startH, -1 do
                local txt = tm.history[i] and tm.history[i].text
                if isEscortBoundary(txt) then break end
                if isEscortTurnEvidence(txt) then
                    return true, false
                end
            end
        end
        if type(st) == "table" and (tonumber(st.ttl) or 0) > 0 then
            return true, true, ck, st
        end
        return false, false
    end

    local function isEscortNegotiationLive(ctx, card, text, token)
        if isEscortTopic(text) then
            markEscortConvLive(ctx, token, nil, card, text)
            return true
        end
        local hit, viaTtl, ck, st = hasEscortContext(ctx, card, text, token)
        if hit and viaTtl and st then
            st.ttl = st.ttl - 1
            if st.ttl <= 0 then A._escortConvLive[ck] = nil end
        end
        return hit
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

    notifyDispatchOutcome = function(aw, cid, kv)
        if type(aw) ~= "table" then return end
        local ok = (tostring(kv.ok) == "1")
        local note, fact
        if ok then
            local escTxt = trim(kv.escorts)
            if escTxt == "" then escTxt = "assigned warship" end
            local feeTxt = fmtCr(aw.fee)
            local facTxt = tostring(aw.facName or "the faction")
            local tgtShow = tostring(aw.targetLabel or aw.targetId or "your vessel")
            note = string.format("[Escort charter %s dispatched: %s (%s) guarding %s for %d min. %s paid to %s - refunded if the escort is recalled.]",
                cid, escTxt, facTxt, tgtShow,
                math.max(10, int(aw.durMin, 60)), feeTxt, facTxt)
            fact = string.format("dispatched escort charter %s (%s) to guard %s for %d credits",
                cid, escTxt, tgtShow, int(aw.fee, 0))
        else
            local reasonTxt
            if low(kv.why) == "no_ship_available" and trim(kv.toprej) ~= "" then
                reasonTxt = topRejText(kv.toprej, whyText(kv.why))
            else
                reasonTxt = whyText(kv.why, "no warship could take the order")
            end
            note = string.format("[Escort charter %s declined before dispatch: %s. Nothing was charged.]", cid, reasonTxt)
            fact = string.format("could not dispatch escort charter %s (%s); no credits changed hands", cid, reasonTxt)
            markEscortConvLive({ real_facid = aw.fac, target = aw.by }, aw.token)
        end
        clearStaleSuggestions(aw.by)
        pushChatNote(aw.by, note)
        recordCardNote(aw.token, note, fact, 15)
    end

    local function eligibleSpeaker(ctx)
        if type(ctx) ~= "table" then return false, "invalid_ctx" end
        if ctx.courier then return false, "courier" end
        if A.IsOwnCrew and A.IsOwnCrew(ctx) then return false, "own_crew" end
        if tostring(ctx.npc_owned or "") == "1" then return false, "own_crew" end
        if A.InspectOwnsReply and A.InspectOwnsReply(ctx) then return false, "inspect_turn" end
        if A.SurrenderOwnsTurn and A.SurrenderOwnsTurn(ctx) then return false, "surrender_turn" end
        local fac = low(ctx.real_facid ~= nil and ctx.real_facid ~= "" and ctx.real_facid or ctx.faction_id)
        if EXCLUDED_CONV_FAC[fac] then return false, "excluded_faction" end
        local role = low(ctx.role or ctx.npc_role)
        if not ESCORT_SPEAKER_ROLES[role] then return false, "ineligible_role" end
        local rel = standingToRel(ctx)
        if rel < A.ESCORT_LIMITS.minRelation then return false, "relation_too_low" end
        return true, {
            fac = fac,
            facName = displayFaction(ctx.faction, fac),
            role = role,
            rel = rel,
        }
    end

    function A.EscortConversationEligible(ctx, text)
        if A.EscortMode() <= 0 or not A.EscortAllowsKind("player_hires") then
            return false, "mode_off"
        end
        return eligibleSpeaker(ctx)
    end

    function A.EscortOwnsTurn(ctx, playerText, reply)
        local ok = A.EscortConversationEligible(ctx, playerText)
        if not ok then return false end
        if isEscortTopic(playerText) then return true end
        if type(reply) == "string" and isEscortAssistQuoteText(reply) then return true end
        return false
    end

    local function holdClock()
        local okR, rt = pcall(function() return GetCurRealTime and GetCurRealTime() end)
        if okR and tonumber(rt) then return tonumber(rt) end
        local gs = nowSec()
        if gs > 0 then return gs end
        return os.clock()
    end

    local function isEscortCancelPhrase(text)
        local s = low(text)
        if s == "" then return false end
        local kws = {
            "cancel escort", "release escort", "dismiss escort",
            "end charter", "cancel charter", "cancel the escort", "cancel my escort",
        }
        for i = 1, #kws do
            if s:find(kws[i], 1, true) then return true end
        end
        return false
    end

    local function resolveHoldProbeTarget(ctx, text, token, spkId)
        local ownedSet, ownedList, ownedKnown = getPlayerShipRoster(ctx)
        for _, id in ipairs(extractShipCodes(text)) do
            if (ownedKnown and ownedSet[id]) or (not ownedKnown and id ~= spkId) then
                return id
            end
        end
        for _, id in ipairs(recentNegotiatedShipCodes(nil, ctx, token)) do
            if not ownedKnown or ownedSet[id] then
                return id
            end
        end
        local occ = playerOccupiedShipCode(ctx)
        if occ ~= "" then return occ end
        return ownedList[1] or ""
    end

    releaseProbeWaiters = function(key, why)
        local waitMap = A._escortProbeWait
        if type(waitMap) ~= "table" then return end
        local job = waitMap[key]
        if type(job) ~= "table" then return end
        waitMap[key] = nil
        local waiters = job.waiters
        if type(waiters) ~= "table" then return end
        local curGen = tonumber(A._escortConvGen) or 0
        local tm = rawget(_G, "X4_Terminal_Menu")
        local curWho = (tm and type(tm.currentContext) == "table") and trim(tm.currentContext.target) or ""
        for i = 1, #waiters do
            local w = waiters[i]
            if type(w) == "table" and type(w.resume) == "function" then
                if w.convGen == curGen and (curWho == "" or w.who == "" or curWho == w.who) then
                    if type(w.ctx) == "table" then w.ctx._escortProbeResumed = key end
                    local okR, errR = pcall(w.resume)
                    if not okR then log("escort probe resume error: " .. tostring(errR)) end
                else
                    log("dropped held escort turn for " .. tostring(key) .. " (" .. tostring(why) .. "): channel moved on")
                end
            end
        end
    end

    function A.EscortProbeHold(ctx, text, resume)
        if type(resume) ~= "function" or type(ctx) ~= "table" then return false end
        if A.EscortMode() <= 0 or not A.EscortAllowsKind("player_hires") then return false end
        if not AddUITriggeredEvent then return false end
        local ok, info = eligibleSpeaker(ctx)
        if not ok then return false end
        local openKey = convKey(ctx, "")
        if openKey == "" or not (A._escortOpened and A._escortOpened[openKey]) then return false end
        if isEscortCancelPhrase(text) then return false end
        local tok = ""
        if A.ResolveNpcToken then
            local okT, t = pcall(A.ResolveNpcToken, ctx)
            if okT and t then tok = trim(t) end
        end
        if not isEscortTopic(text) and not hasEscortContext(ctx, nil, text, tok) then return false end
        local spkId = speakerShipId(ctx)
        local probeTgt = resolveHoldProbeTarget(ctx, text, tok, spkId)
        if probeTgt == "" then return false end
        local key = info.fac .. "|" .. probeTgt .. (spkId ~= "" and ("|" .. spkId) or "")
        if ctx._escortProbeResumed == key then
            ctx._escortProbeResumed = nil
            return false
        end
        if getFreshProbe(info.fac, probeTgt, PROBE_FRESH_S, spkId) then return false end
        local sent = A.EscortRequestProbe(info.fac, probeTgt, nil, spkId)
        if not sent and not (A._escortProbeSent and A._escortProbeSent[key]) then return false end
        A._escortProbeWait = A._escortProbeWait or {}
        local job = A._escortProbeWait[key]
        if not job then
            job = { t0 = holdClock(), waiters = {} }
            A._escortProbeWait[key] = job
        end
        job.waiters[#job.waiters + 1] = {
            ctx = ctx,
            who = trim(ctx.target),
            convGen = tonumber(A._escortConvGen) or 0,
            resume = resume,
        }
        log("holding turn for escort probe " .. key)
        return true
    end

    function A.EscortProbeTick()
        local waitMap = A._escortProbeWait
        if type(waitMap) ~= "table" then return end
        local nowT = holdClock()
        local waitS = math.max(1, tonumber(A.ESCORT_PROBE_WAIT_S) or 5)
        local expired = {}
        for key, job in pairs(waitMap) do
            if type(job) == "table" and (nowT - (tonumber(job.t0) or nowT)) >= waitS then
                expired[#expired + 1] = key
            end
        end
        for i = 1, #expired do
            local key = expired[i]
            if A._escortProbeSent then A._escortProbeSent[key] = nil end
            log("escort probe hold timed out for " .. tostring(key) .. " after " .. tostring(waitS) .. "s; releasing turn")
            releaseProbeWaiters(key, "timeout")
        end
    end

    function A.EscortPromptBlock(ctx, card, text, token)
        if A.EscortMode() <= 0 or not A.EscortAllowsKind("player_hires") then
            local spkOk, spkInfo = eligibleSpeaker(ctx)
            if not spkOk then return "" end
            if not hasEscortContext(ctx, card, text, token) then return "" end
            return "\n\nESCORT CHARTERS ARE NOT AVAILABLE from " .. spkInfo.facName
                .. " right now (fleet escort charters are suspended). Politely decline any request to escort a ship,"
                .. ' never agree to dispatch warships or send an escort, and never ask for or accept payment ("transfer" or "escort_charter") for an escort.'
        end
        local ok, info = eligibleSpeaker(ctx)
        if not ok then return "" end
        local active = activeChartersForFaction(info.fac)
        if #active == 0 and not isEscortNegotiationLive(ctx, card, text, token) then return "" end

        local qS = A.EscortQuote({ relation = info.rel, count = 1, class = "s", durationS = 3600, payerFac = "player" })
        local qM = A.EscortQuote({ relation = info.rel, count = 1, class = "m", durationS = 3600, payerFac = "player" })
        local qL = A.EscortQuote({ relation = info.rel, count = 1, class = "l", durationS = 3600, payerFac = "player" })
        local qMin = A.EscortQuote({ relation = info.rel, count = 1, class = "s", durationS = 1800, payerFac = "player" })
        local sFee = qS and fmtCr(qS.fee) or "45,000 Cr"
        local sFloor = qS and fmtCr(qS.minFee) or "36,000 Cr"
        local mFee = qM and fmtCr(qM.fee) or "120,000 Cr"
        local lFee = qL and fmtCr(qL.fee) or "350,000 Cr"
        local minF = qMin and qMin.minFee or A.ESCORT_LIMITS.minFee
        local maxF = (A.EscortQuote({ relation = info.rel, count = 3, class = "l", durationS = 10800, inDanger = true, jumps = 2, payerFac = "player" }) or {}).maxFee or A.ESCORT_LIMITS.maxFee

        local shipHint = playerOccupiedShipCode(ctx)
        local ownedSet, ownedList, ownedKnown, ownedNames = getPlayerShipRoster(ctx)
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
                markEscortConvLive(ctx, token, id, card, text)
            end
        end
        for _, id in ipairs(recentNegotiatedShipCodes(card, ctx, token)) do
            if not ownedKnown or ownedSet[id] then addShown(id) end
        end
        addShown(shipHint)
        for _, id in ipairs(ownedList) do addShown(id) end

        local actParts = {}
        for i = 1, #active do
            local c = active[i]
            actParts[#actParts + 1] = string.format("%s (%d ship%s guarding %s, %s)",
                c.id, #c.escortIds, (#c.escortIds == 1 and "" or "s"), c.targetId, c.state)
        end
        local actLine = (#actParts > 0) and (" Active charters from your faction: " .. table.concat(actParts, "; ") .. ".") or ""
        local shipLine = ""
        if shipHint ~= "" then
            shipLine = shipLine .. " Player's current vessel ID: " .. shipHint .. "."
        end
        if #shown > 0 then
            shipLine = shipLine .. " Player ships eligible to guard: " .. table.concat(shown, ", ") .. "."
        end

        local probeTgt = shown[1] or shipHint
        local spkId = speakerShipId(ctx)
        local avail = (probeTgt ~= "") and getFreshProbe(info.fac, probeTgt, PROBE_FRESH_S, spkId) or nil
        local availLine
        if avail then
            local totA = math.max(0, int(avail.total, 0))
            local tgtShow = formatPlayerShipLabel(probeTgt, ctx, ownedNames)
            local ageTag = ""
            local atT = tonumber(avail.at)
            local nowT = nowSec()
            if atT and atT > 0 and nowT > atT and (nowT - atT) >= 60 then
                ageTag = string.format(" (checked %d min ago)", math.floor((nowT - atT) / 60))
            end
            if totA <= 0 then
                local cause = topRejText(avail.topRej)
                availLine = " LIVE AVAILABILITY CHECK FOR " .. tgtShow .. ageTag .. ": 0 free warships within 2 jumps (" .. cause .. ")."
                    .. " Tell the Commander honestly that no free warship is available to spare right now because " .. cause .. ', and do NOT promise dispatch or include "escort_charter" in the JSON.'
            else
                local spkNote = ""
                if avail.spk and spkId ~= "" and avail.speakerId == spkId and avail.spkCls ~= "" then
                    local wingTxt = (int(avail.spkSubs, 0) > 0) and (" with " .. int(avail.spkSubs, 0) .. " wingman/wingmen") or ""
                    spkNote = string.format(' YOUR OWN SHIP (%s, class %s%s) IS FREE AND IN RANGE: you may take this charter personally (use class "%s", count 1; your wing accompanies your ship automatically).',
                        spkId, avail.spkCls:upper(), wingTxt, avail.spkCls)
                end
                availLine = string.format(" LIVE AVAILABILITY CHECK FOR %s%s: up to %d free warship(s) within 2 jumps (classes spotted: S:%d, M:%d, L/XL:%d).%s",
                    tgtShow, ageTag, totA, int(avail.s, 0), int(avail.m, 0), int(avail.l, 0) + int(avail.xl, 0), spkNote)
                    .. ' Only propose a class with >0 spotted (and count up to that class\'s spotted ships and the ' .. tostring(totA)
                    .. '-ship cap); if the requested class shows 0, say honestly none of that class are free right now and offer an available class instead or decline without "escort_charter". Frame any offer as a request to fleet command pending final dispatch clearance.'
            end
        else
            if probeTgt ~= "" then
                A.EscortRequestProbe(info.fac, probeTgt, nil, spkId)
            end
            availLine = " LIVE AVAILABILITY CHECK: availability unknown (patrol check still pending) - do NOT refuse for lack of ships or claim ships are tied up; offer to request it from fleet command and phrase any escort offer as a request to command subject to ship availability (never claim a warship is already free or guaranteed to depart)."
        end

        return "\n\nYOU ARE AUTHORIZED TO NEGOTIATE ESCORT CHARTERS for " .. info.facName
            .. " (1 to 3 idle patrol warships within 2 jumps, duration 30 to 180 min)."
            .. actLine .. shipLine .. availLine
            .. string.format(" Typical rates at current standing (per ship, per hour): fighter ~%s/h (floor ~%s/h); corvette ~%s/h; destroyer ~%s/h"
                .. " - scale linearly by duration (30..180 min) and ship count (0.8x floor to 1.25x ceiling for the chosen terms; overall %d..%d Cr)."
                .. ' State the exact total fee for the chosen duration and ship count in your reply, match "escort_charter"."fee" to that figure, and never quote below the scaled floor.',
                sFee, sFloor, mFee, lFee, minF, maxF)
            .. ' Only when terms for an escort are clearly agreed, include "escort_charter":{"target":"<player ship ID>",'
            .. '"count":1,"duration_min":60,"class":"s|m|l","fee":<credits>,"danger":false} in the JSON'
            .. " (use the exact player-owned ship ID named by the player or their current vessel ID above; never invent a ship ID)."
            .. ' Including "escort_charter" ONLY stages a draft offer that waits on the Commander\'s confirmation; nothing has moved yet'
            .. " (no credits are charged, and no warship is ordered until a real warship takes the order and dispatch succeeds)."
            .. " While staging an offer, you may quote terms and recommend confirming, and MUST NOT say the escort is confirmed, escrowed, paid, transferring, or dispatched."
            .. ' To release an active charter upon request, include "escort_charter":{"action":"cancel","id":"<EC id>"}.'
            .. ' Do NOT also include a "transfer" field for an escort charter.'
    end

    local function isEscortOffTransferPromise(tr, reply, playerText)
        local function hasAnyPat(s, list)
            if s == "" then return false end
            for i = 1, #list do
                if s:find(list[i], 1, true) then return true end
            end
            return false
        end
        local ESCORT_OFF_WORDS = {
            "escort", "charter", "convoy", "bodyguard", "wingman",
            "guard my", "guard your", "guard this", "guard the", "guarding",
            "protect my", "protect your", "protect the", "to guard", "to protect",
            "safe conduct",
        }
        local SHIP_NOUNS = {
            "destroyer", "behemoth", "corvette", "frigate", "fighter",
            "warship", "carrier", "gunboat", "patrol ship", "patrol wing",
            "wing", "ship", "vessel", "fleet",
        }
        local function hasShipWord(s, rawS)
            if hasAnyPat(s, SHIP_NOUNS) then return true end
            return #extractShipCodes(rawS) > 0
        end
        local function hasDispatchJoin(s, rawS)
            if hasAnyPat(s, { "dispatch", "join you", "join your", "en route to you", "on its way to", "file the escort" }) then
                return true
            end
            for _, verb in ipairs({ "send", "deploy", "assign" }) do
                for i = 1, #SHIP_NOUNS do
                    local noun = SHIP_NOUNS[i]
                    if s:find("%f[%a]" .. verb .. "%s+" .. noun .. "%f[%A]")
                       or s:find("%f[%a]" .. verb .. "%s+[%a%-]+%s+" .. noun .. "%f[%A]")
                       or s:find("%f[%a]" .. verb .. "%s+[%a%-]+%s+[%a%-]+%s+" .. noun .. "%f[%A]") then
                        return true
                    end
                end
            end
            if trim(rawS) ~= "" and (#extractShipCodes(rawS) > 0)
               and (s:find("%f[%a]send%f[%A]") or s:find("%f[%a]deploy%f[%A]") or s:find("%f[%a]assign%f[%A]")) then
                return true
            end
            return false
        end
        local why = low(type(tr) == "table" and tr["for"] or "")
        local rawRep = tostring(reply or "")
        local rep = low(rawRep)
        if hasAnyPat(why, ESCORT_OFF_WORDS) or hasDispatchJoin(why, type(tr) == "table" and tr["for"] or "") then
            return true
        end
        if hasAnyPat(rep, ESCORT_OFF_WORDS) then
            return true
        end
        if hasDispatchJoin(rep, rawRep) and (hasShipWord(rep, rawRep) or isEscortTopic(playerText)) then
            return true
        end
        return false
    end

    function A.EscortGuardOffTransfer(tr, reply, ctx, card, token, playerText)
        if A.EscortMode() > 0 and A.EscortAllowsKind("player_hires") then
            return tr, reply, false
        end
        if type(ctx) == "table" and (ctx.courier or (A.IsOwnCrew and A.IsOwnCrew(ctx)) or tostring(ctx.npc_owned or "") == "1") then
            return tr, reply, false
        end
        local tok = trim(token ~= nil and token or (A.ResolveNpcToken and A.ResolveNpcToken(ctx) or ""))
        if type(tr) ~= "table" then
            if tok ~= "" and type(A._askedPrice) == "table" and A._askedPrice[tok] ~= nil
               and (isEscortOffTransferPromise(nil, reply, playerText) or isEscortTopic(playerText)) then
                A._askedPrice[tok] = nil
            end
            return tr, reply, false
        end
        if tostring(tr.direction or "to_npc") ~= "to_npc" then
            return tr, reply, false
        end
        local amt = math.floor(tonumber(tr.credits) or 0)
        if amt < 1 then
            return tr, reply, false
        end
        if not isEscortOffTransferPromise(tr, reply, playerText) then
            return tr, reply, false
        end
        if tok ~= "" and type(A._askedPrice) == "table" then
            A._askedPrice[tok] = nil
        end
        log("transfer proposal REFUSED - escort charters are OFF (SETTINGS) amt=" .. tostring(amt) .. " why=" .. tostring(tr["for"] or ""))
        if A.AddCardFact and type(card) == "table" then
            A.AddCardFact(card,
                "[corrected] I agreed to send an escort for " .. fmtCr(amt)
                .. ", but fleet escort charters are not available right now - no payment was opened and no warship was dispatched.",
                "game_observed", 9, "receipt")
        end
        local note = "[No payment opened: fleet escort charters are not available right now. No warship will dispatch and nothing was charged.]"
        local repStr = tostring(reply or "")
        if not repStr:find(note, 1, true) then
            reply = (repStr ~= "") and (repStr .. "\n\n" .. note) or note
        end
        return nil, reply, true
    end

    function A.EscortOnReply(obj, ctx, card, text, token, dndBlocked)
        if type(obj) ~= "table" or type(obj.escort_charter) ~= "table" then return false end
        local ec = obj.escort_charter
        if ctx and ctx.courier then
            log("CHAT escort_charter ignored in courier mode")
            return false
        end
        if dndBlocked == true then
            log("CHAT escort_charter blocked by failed skill check")
            return false
        end
        if A.EscortMode() <= 0 or not A.EscortAllowsKind("player_hires") then
            pushChatNote(ctx and ctx.target, "[Escort charters are switched off right now. Nothing was charged.]")
            return false
        end
        if (A.InspectOwnsReply and A.InspectOwnsReply(ctx)) or (A.SurrenderOwnsTurn and A.SurrenderOwnsTurn(ctx)) then
            log("CHAT escort_charter ignored during inspection/surrender turn")
            return false
        end

        local ok, info = A.EscortConversationEligible(ctx, text)
        if not ok then
            log("CHAT escort_charter refused: " .. tostring(info))
            return false
        end

        if low(ec.action) == "cancel" then
            local wantId = trim(ec.id):upper()
            local actList = activeChartersForFaction(info.fac)
            local picked = nil
            for i = 1, #actList do
                if wantId == "" or actList[i].id:upper() == wantId then
                    picked = actList[i]
                    break
                end
            end
            if not picked then
                pushChatNote(ctx.target, "[No active escort charter with " .. info.facName .. " matches that request.]")
                return false
            end
            local cres, cerr = A.EscortCancel(picked.id, "client_cancel", { reason = "cancelled_in_conversation" })
            if not cres then
                pushChatNote(ctx.target, "[Could not cancel charter " .. picked.id .. ": " .. whyText(cerr) .. ".]")
                return false
            end
            local note = string.format("[Escort charter %s cancelled: warships released (%s returned to you, %s kept).]",
                picked.id, fmtCr(cres.refundAmt), fmtCr(cres.keptAmt))
            pushChatNote(ctx.target, note)
            recordCardNote(token, note, string.format("cancelled escort charter %s (%d refunded)", picked.id, int(cres.refundAmt, 0)), 14)
            return true
        end

        local targetId, tgtErr, badId, ownedNames = resolvePlayerEscortTarget(ec.target or ec.targetId or ec.ship, text, card, ctx, token)
        if targetId == "" then
            markEscortConvLive(ctx, token, nil, card, text)
            local occHint = playerOccupiedShipCode(ctx)
            local exTxt = (occHint ~= "") and (" (e.g. " .. occHint .. ")") or ""
            if tgtErr == "not_player_ship" and badId ~= "" then
                pushChatNote(ctx.target, string.format("[Escort charter not staged: %s is not one of your ships. Name one of your ships by ID code%s.]", badId, exTxt))
            else
                pushChatNote(ctx.target, "[Escort charter needs one of your ship ID codes to guard" .. exTxt .. ". Nothing was proposed.]")
            end
            return false
        end

        local targetLabel = formatPlayerShipLabel(targetId, ctx, ownedNames)
        local count = math.max(1, math.min(A.ESCORT_LIMITS.maxEscorts, int(ec.count, 1)))
        local durMin = tonumber(ec.duration_min) or tonumber(ec.minutes)
        local durS = durMin and math.floor(durMin * 60 + 0.5) or int(ec.durationS, A.ESCORT_LIMITS.defaultDurationS)
        durS = math.max(A.ESCORT_LIMITS.minDurationS, math.min(A.ESCORT_LIMITS.maxDurationS, durS))
        local cls = low(ec.class ~= nil and ec.class or "m")
        if cls ~= "s" and cls ~= "m" and cls ~= "l" then cls = "m" end
        local inDanger = (ec.danger == true)
        local jumps = math.max(0, math.min(A.ESCORT_LIMITS.maxJumps, int(ec.jumps, 0)))

        local who = trim(ctx.target or "envoy")
        local spkId = speakerShipId(ctx)
        local avail = getFreshProbe(info.fac, targetId, PROBE_FRESH_S, spkId)
        local reducedFrom = nil
        if avail then
            local availTotal = math.max(0, int(avail.total, 0))
            if availTotal <= 0 then
                local cause = topRejText(avail.topRej)
                markEscortConvLive(ctx, token, targetId, card, text)
                pushChatNote(ctx.target, string.format("[Escort charter unavailable: %s has no free warship within 2 jumps of %s (%s). Nothing was charged.]",
                    info.facName, targetLabel, cause))
                log(string.format("CHAT OFFER UNAVAILABLE %s -> %s target=%s toprej=%s", info.fac, who, targetId, tostring(avail.topRej or "")))
                return false
            else
                local availS = math.max(0, int(avail.s, 0))
                local availM = math.max(0, int(avail.m, 0))
                local availL = math.max(0, int(avail.l, 0)) + math.max(0, int(avail.xl, 0))
                local classSum = availS + availM + availL
                if classSum > 0 then
                    local classAvail = (cls == "s" and availS) or (cls == "m" and availM) or availL
                    if classAvail <= 0 then
                        local availParts = {}
                        if availS > 0 then availParts[#availParts + 1] = tostring(availS) .. " S" end
                        if availM > 0 then availParts[#availParts + 1] = tostring(availM) .. " M" end
                        if availL > 0 then availParts[#availParts + 1] = tostring(availL) .. " L/XL" end
                        local availTxt = (#availParts > 0) and table.concat(availParts, ", ") or "other classes"
                        markEscortConvLive(ctx, token, targetId, card, text)
                        pushChatNote(ctx.target, string.format("[Escort charter not staged: %s has no free %s warship within 2 jumps of %s (available now: %s). Ask for an available class instead; nothing was charged.]",
                            info.facName, cls:upper(), targetLabel, availTxt))
                        if A.AddCardFact and type(card) == "table" then
                            A.AddCardFact(card, string.format("[corrected] I proposed a %s-class escort for %s, but %s has no free %s warship within 2 jumps (available now: %s); nothing was staged or charged.",
                                cls:upper(), targetLabel, info.facName, cls:upper(), availTxt), "game_observed", 14, "receipt")
                        end
                        log(string.format("CHAT OFFER UNAVAILABLE_CLASS %s -> %s target=%s want_class=%s s=%d m=%d l=%d",
                            info.fac, who, targetId, cls, availS, availM, availL))
                        return false
                    else
                        local classCap = math.min(availTotal, classAvail)
                        if count > classCap then
                            reducedFrom = count
                            count = classCap
                        end
                    end
                elseif count > availTotal then
                    reducedFrom = count
                    count = availTotal
                end
            end
        end

        local quote, qErr = A.EscortQuote({
            relation = info.rel,
            count = count,
            class = cls,
            durationS = durS,
            inDanger = inDanger,
            jumps = jumps,
            payerFac = "player",
        })
        if not quote then
            pushChatNote(ctx.target, "[Escort charter quote rejected: " .. whyText(qErr) .. ".]")
            return false
        end

        local rawFee = tonumber(ec.fee)
        local rawRounded = (rawFee ~= nil) and math.floor(rawFee + 0.5) or quote.fee
        if reducedFrom and rawFee ~= nil and reducedFrom > count then
            rawRounded = math.max(1, math.floor(rawRounded * count / reducedFrom + 0.5))
        end
        local fee = rawRounded
        local clampKind = nil
        if fee < quote.minFee then
            fee = quote.minFee
            clampKind = "floor"
        elseif fee > quote.maxFee then
            fee = quote.maxFee
            clampKind = "cap"
        end

        local money = tonumber(ctx.pmoney)
        if money ~= nil and money < fee then
            markEscortConvLive(ctx, token, targetId, card, text)
            pushChatNote(ctx.target, string.format("[Escort charter declined: %s costs %s, and you hold %s.]",
                targetLabel, fmtCr(fee), fmtCr(money)))
            return false
        end

        local tm = rawget(_G, "X4_Terminal_Menu")
        if not (tm and tostring(tm.currentContext and tm.currentContext.target or "") == who) then
            log("CHAT escort_charter not staged - conversation closed")
            return false
        end
        if tm._pendingAction and tm._pendingAction.control ~= "aic_escort_charter" then
            log("CHAT escort_charter held back - another proposal is pending")
            return false
        end

        local seed = trim(ctx.seed or ctx.npc_seed or (tm.currentContext and tm.currentContext.npc_seed) or "")
        A._escortOfferSeq = (tonumber(A._escortOfferSeq) or 0) + 1
        local rawKey = string.format("%s|%s|%s|%d|%s|%d|%d|%s|%d|%d",
            who, info.fac, targetId, count, cls, durS, fee, tostring(token or ""), int(ensureState().seq, 0), A._escortOfferSeq)
        local h = 5381
        for i = 1, #rawKey do
            h = (h * 33 + rawKey:byte(i)) % 4294967296
        end
        local tx = "ec-" .. string.format("%06x", h % 16777216)
        local minutes = math.max(30, math.floor(durS / 60 + 0.5))
        local why = string.format("%d %s warship escort%s for %s (%d min)", count, cls:upper(), count == 1 and "" or "s", targetLabel, minutes)

        tm._pendingAction = {
            control = "aic_escort_charter",
            escortCharter = true,
            credits = fee,
            fee = fee,
            quotedFee = rawRounded,
            clampKind = clampKind,
            count = count,
            shipClass = cls,
            durationS = durS,
            inDanger = inDanger,
            jumps = jumps,
            targetId = targetId,
            targetLabel = targetLabel,
            speakerShip = spkId,
            rel = info.rel,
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
            assets = string.format("%d idle %s warship%s within 2 jumps", count, cls:upper(), count == 1 and "" or "s"),
        }
        tm._payArmed = nil
        markEscortConvLive(ctx, token, targetId, card, text)
        local msg
        if clampKind == "floor" then
            msg = string.format("[%s offers %s - quoted %s was below %s's floor for these terms, so the charter price is %s (charged only after dispatch; if you cancel: 20%% retainer kept). Confirm or decline below.]",
                info.facName, why, fmtCr(rawRounded), info.facName, fmtCr(fee))
        elseif clampKind == "cap" then
            msg = string.format("[%s offers %s - quoted %s was above %s's cap for these terms, so the charter price is %s (charged only after dispatch; if you cancel: 20%% retainer kept). Confirm or decline below.]",
                info.facName, why, fmtCr(rawRounded), info.facName, fmtCr(fee))
        elseif reducedFrom then
            msg = string.format("[%s can spare only %d warship%s within 2 jumps (instead of %d), offering %s for %s (charged only after dispatch; if you cancel: 20%% retainer kept). Confirm or decline below.]",
                info.facName, count, count == 1 and "" or "s", reducedFrom, why, fmtCr(fee))
        else
            msg = string.format("[%s offers %s for %s (charged only after dispatch; if you cancel: 20%% retainer kept). Confirm or decline below.]",
                info.facName, why, fmtCr(fee))
        end
        pushChatNote(who, msg)
        log(string.format("CHAT OFFER %s -> %s target=%s count=%d class=%s dur=%d fee=%d tx=%s%s",
            info.fac, who, targetId, count, cls, durS, fee, tx,
            clampKind and (" clamp=" .. clampKind .. " raw=" .. tostring(rawRounded)) or ""))
        return true
    end

    function A.EscortChoices(pending, armed)
        if type(pending) ~= "table" or pending.control ~= "aic_escort_charter" then return nil end
        return {
            {
                label = (armed and "Press again to charter escort - " or "Confirm - charter escort for ") .. fmtCr(pending.credits),
                line = "__pay_full",
            },
            {
                label = "Decline the charter",
                line = "__pay_refuse",
            },
        }
    end

    function A.EscortHubPending(p)
        if type(p) ~= "table" or not p.escortCharter then return nil end
        local durMin = math.max(30, math.floor((tonumber(p.durationS) or 3600) / 60 + 0.5))
        return {
            kind = "ESCORT CHARTER",
            tx = p.tx,
            rows = {
                { label = "Provider", value = trim(p.payname ~= "" and p.payname or "the faction") },
                { label = "Protect vessel", value = trim((p.targetLabel and p.targetLabel ~= "") and p.targetLabel or p.targetId) },
                { label = "Escort force", value = string.format("%d %s warship%s (%d min)", int(p.count, 1), trim(p.shipClass):upper(), int(p.count, 1) == 1 and "" or "s", durMin) },
                { label = "You pay", value = fmtCr(p.credits) .. ", on dispatch only", tone = "cost" },
                { label = "Cancellation", value = "Pro-rata refund on early provider recall. If you cancel: 20% retainer kept." },
            },
        }
    end

    function A.EscortAgreementSheet(p)
        if type(p) ~= "table" or not p.escortCharter then return nil end
        local who = trim(p.payname ~= "" and p.payname or "the faction")
        local durMin = math.max(30, math.floor((tonumber(p.durationS) or 3600) / 60 + 0.5))
        local tgtShow = trim((p.targetLabel and p.targetLabel ~= "") and p.targetLabel or p.targetId)
        return {
            tx = p.tx,
            who = who,
            by = p.by,
            role = p.shipClass and "Escort Commander" or nil,
            clauses = {
                {
                    n = "01",
                    text = string.format("%s dispatches %d %s warship%s within 2 jumps to protect %s for %d min.",
                        who, int(p.count, 1), trim(p.shipClass):upper(), int(p.count, 1) == 1 and "" or "s", tgtShow, durMin),
                    note = "Drawn from free patrol ships; rear sector garrisons stay protected.",
                },
                {
                    n = "02",
                    text = string.format("You pay %s to %s once a warship takes the order (refunded pro-rata if recalled early).",
                        fmtCr(p.credits), who),
                    note = "No payment leaves your account if no free warship is available.",
                },
                {
                    n = "03",
                    text = "An early recall by the provider refunds the unserved share automatically. If you cancel: 20% retainer kept.",
                    note = "Firing on your own escort voids protection without refund.",
                },
            },
            diff = {
                { label = "Credits", value = "- " .. fmtCr(p.credits) .. " (on dispatch)", tone = "bad" },
                { label = "Escorts", value = string.format("%d %s warship%s", int(p.count, 1), trim(p.shipClass):upper(), int(p.count, 1) == 1 and "" or "s"), tone = "good" },
                { label = "Territory", value = "nothing changes hands", tone = "dim" },
            },
        }
    end

    function A.EscortConfirm(pending, pid)
        if type(pending) ~= "table" or pending.control ~= "aic_escort_charter" then return false, "invalid_charter" end
        if trim(pid) == "" then return false, "missing_pid" end
        if A.EscortMode() <= 0 or not A.EscortAllowsKind("player_hires") then
            return false, "mode_off"
        end
        local tm = rawget(_G, "X4_Terminal_Menu")
        local cc = (tm and tm.currentContext) or {}
        local cs = trim(cc.npc_seed or cc.seed)
        if trim(cc.target) ~= trim(pending.by) or (trim(pending.seed) ~= "" and cs ~= "" and cs ~= trim(pending.seed)) then
            log("CHAT CONFIRM REFUSED - speaker changed since offer")
            return false, "speaker_changed"
        end

        local charter, offErr = A.EscortOffer({
            kind = "player_hires",
            clientFac = "player",
            providerFac = pending.payee,
            targetId = pending.targetId,
            count = pending.count,
            class = pending.shipClass,
            durationS = pending.durationS,
            fee = pending.fee,
            relation = pending.rel,
            inDanger = pending.inDanger,
            jumps = pending.jumps,
            paid = false,
            pid = "ec_pend_" .. trim(pid),
        })
        if not charter then
            local msg = whyText(offErr)
            pushChatNote(pending.by, "[Escort charter could not open: " .. msg .. ". Nothing was charged.]")
            return false, offErr
        end

        A._escortChatAwait[charter.id] = {
            token = pending.token,
            by = pending.by,
            fac = pending.payee,
            facName = pending.payname,
            targetId = pending.targetId,
            targetLabel = pending.targetLabel,
            fee = charter.fee,
            durMin = math.max(30, math.floor((charter.durationS or 3600) / 60 + 0.5)),
        }
        local dOk, dErr = A.EscortDispatchMd(charter.id, { count = pending.count, class = pending.shipClass, spk = pending.speakerShip })
        if not dOk then
            A._escortChatAwait[charter.id] = nil
            A.EscortCancel(charter.id, "provider_pre_dispatch", { reason = trim(dErr) })
            local msg = whyText(dErr)
            pushChatNote(pending.by, "[Escort dispatch failed: " .. msg .. ". Nothing was charged.]")
            return false, dErr
        end
        clearStaleSuggestions(pending.by)
        return true, charter
    end

    function A.EscortCanProposeAi(inDanger, useLlm)
        if A.EscortMode() ~= 2 then return false, "mode_not_full" end
        if not A.EscortConvoyAllowed(inDanger == true) then return false, "convoy_mode_blocked" end
        if useLlm == true then
            if type(A.BudgetAdmit) ~= "function" or not A.BudgetAdmit("diplomacy") then
                return false, "budget_denied"
            end
        end
        return true, nil
    end
end

function A.EscortConvEnded()
    A._escortConvLive = {}
    A._escortProbeWait = {}
    A._escortOpened = {}
    A._escortConvGen = (tonumber(A._escortConvGen) or 0) + 1
end

if RegisterEvent then
    RegisterEvent("AIChat.mod_reset", function()
        A._escort = newState()
        A._escortChatAwait = {}
        A._escortConvLive = {}
        A._escortProbeCache = {}
        A._escortProbeSent = {}
        A._escortProbeWait = {}
        A._escortOpened = {}
        A._escortConvGen = 0
        A._escortOfferSeq = 0
        A._escortHydrated = nil
        A._escortLoaded = (A.LoadCard == nil)
        A.EscortSyncModeMd()
    end)
    RegisterEvent("AIChat.escort_md_ready", function()
        A.EscortHydrate()
        A.EscortSyncModeMd()
        A.EscortFlushPendingReleases()
    end)
    RegisterEvent("AIChat.escort_probe_result", function(_, param)
        local kv = parsePipeKV(param)
        local fac = low(kv.provider)
        local tgt = trim(kv.target):upper()
        if fac == "" or tgt == "" then return end
        local spkId = trim(kv.spkid):upper()
        local rec = {
            provider = fac,
            target = tgt,
            speakerId = spkId,
            total = math.max(0, int(kv.total, 0)),
            s = math.max(0, int(kv.s, 0)),
            m = math.max(0, int(kv.m, 0)),
            l = math.max(0, int(kv.l, 0)),
            xl = math.max(0, int(kv.xl, 0)),
            solo = math.max(0, int(kv.solo, 0)),
            cmdr = math.max(0, int(kv.cmdr, 0)),
            busy = math.max(0, int(kv.busy, 0)),
            topRej = low(kv.toprej),
            spk = (int(kv.spk, 0) == 1),
            spkCls = low(kv.spkcls),
            spkSubs = math.max(0, int(kv.spksubs, 0)),
            err = trim(kv.err),
            at = nowSec(tonumber(kv.now)),
        }
        A._escortProbeCache = A._escortProbeCache or {}
        local cacheKey = (spkId ~= "") and (fac .. "|" .. tgt .. "|" .. spkId) or (fac .. "|" .. tgt)
        A._escortProbeCache[cacheKey] = rec
        if releaseProbeWaiters then releaseProbeWaiters(cacheKey, "arrived") end
    end)
    RegisterEvent("AIChat.escort_dispatched", function(_, param)
        local kv = parsePipeKV(param)
        local cid = trim(kv.id)
        if cid == "" then return end
        local ts = tonumber(kv.now)
        if tostring(kv.ok) == "1" then
            local eids = {}
            for tok in tostring(kv.escorts or ""):gmatch("[^,]+") do
                local s = trim(tok)
                if s ~= "" then eids[#eids + 1] = s end
            end
            A.EscortActivate(cid, {
                escortIds = eids,
                paid = (tostring(kv.paid) == "1"),
                pid = trim(kv.pid),
                sector = trim(kv.sector),
                now = ts,
            })
        else
            local why = trim(kv.why)
            A.EscortCancel(cid, "provider_pre_dispatch", {
                reason = why ~= "" and why or "dispatch_failed",
                now = ts,
            })
        end
        local aw = A._escortChatAwait and A._escortChatAwait[cid]
        if aw then
            A._escortChatAwait[cid] = nil
            notifyDispatchOutcome(aw, cid, kv)
        end
    end)
    RegisterEvent("AIChat.escort_complete", function(_, param)
        local kv = parsePipeKV(param)
        local cid = trim(kv.id)
        if cid == "" then return end
        A.EscortComplete(cid, {
            reason = trim(kv.reason) ~= "" and trim(kv.reason) or "completed",
            now = tonumber(kv.now),
        })
    end)
    RegisterEvent("AIChat.escort_lost", function(_, param)
        local kv = parsePipeKV(param)
        local cid = trim(kv.id)
        if cid == "" then return end
        local rsn = trim(kv.reason)
        local flt = trim(kv.fault)
        A.EscortFail(cid, rsn ~= "" and rsn or "combat_loss", {
            fault = flt ~= "" and flt or "combat_loss",
            now = tonumber(kv.now),
        })
    end)
    RegisterEvent("AIChat.escort_cancelled", function(_, param)
        local kv = parsePipeKV(param)
        local cid = trim(kv.id)
        if cid == "" then return end
        local rsn = trim(kv.reason)
        A.EscortCancel(cid, "provider_recall", {
            reason = rsn ~= "" and rsn or "provider_order_cancelled",
            now = tonumber(kv.now),
            mdSettled = (tostring(kv.mdsettled or "") == "1"),
            mdRefund = tonumber(kv.refund),
            mdDue = tonumber(kv.due),
            mdRefundAcct = kv.acct,
        })
    end)
    RegisterEvent("AIChat.escort_breach", function(_, param)
        local kv = parsePipeKV(param)
        local cid = trim(kv.id)
        if cid == "" then return end
        local rsn = trim(kv.reason)
        A.EscortBreach(cid, trim(kv.culprit), rsn ~= "" and rsn or "hostile_fire", {
            now = tonumber(kv.now),
            mdSettled = (tostring(kv.mdsettled or "") == "1"),
            mdRefund = tonumber(kv.refund),
            mdDue = tonumber(kv.due),
            mdRefundAcct = kv.acct,
        })
    end)
    RegisterEvent("AIChat.escort_rel", function(_, param)
        local kv = parsePipeKV(param)
        local rel = tonumber(kv.rel)
        if rel ~= nil then
            A.EscortOnRelationCheck(kv.a, kv.b, rel, tonumber(kv.now))
        end
    end)
    RegisterEvent("AIChat.escort_refund_done", function(_, param)
        local kv = parsePipeKV(param)
        local cid = trim(kv.id)
        if cid == "" then return end
        local c = findCharter(ensureState(), cid)
        if c then
            local paidBack = math.max(0, math.floor(tonumber(kv.refund) or 0))
            c.mdRefunded = paidBack
            c.mdRefundAcct = tostring(kv.acct or "")
            c.mdRefundSettled = true
            if tonumber(kv.due) ~= nil then
                c.refundDue = math.max(0, math.floor(tonumber(kv.due)))
            end
            if TERMINAL_STATES[c.state] then
                local fee = math.max(0, int(c.fee, 0))
                c.refundAmt = math.min(fee, paidBack)
                c.keptAmt = math.max(0, fee - c.refundAmt)
                log(string.format("REFUND_SETTLED %s refund=%d kept=%d due=%d acct=%s",
                    c.id, c.refundAmt, c.keptAmt, int(c.refundDue, 0), c.mdRefundAcct))
                ledgerLog(string.format("ESCORT %s REFUND_SETTLED refund=%d kept=%d acct=%s",
                    c.id, c.refundAmt, c.keptAmt, c.mdRefundAcct))
            end
            save()
        end
    end)
    RegisterEvent("AIChat.open", function(_, param)
        pcall(A.EscortOnOpen, param)
    end)
end

if A.GuardStore then A.GuardStore(TOKEN, save, A.EscortHydrate) end
log("aic_escort.lua loaded")
