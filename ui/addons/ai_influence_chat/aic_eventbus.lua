-- aic_eventbus.lua - SPEC-EMERGENCE-1 E2 (#175): unified typed World-Event Bus with perception, stake & chains.
--
-- Unifies existing silo records (world events, SA receipts, corps losses, money ledger, harms, strategic transitions,
-- war ledger transitions, supply trades/payments, and mess gossip) into typed bus events. Perception reuses existing
-- engines (aic_newstravel.lua A.NewsReached / A.SectorHops, aic_uix.lua A.NewsInvolved, aic_sa.lua A.SaInComms,
-- secret witness/holder fog-of-war) and #781 guarded persistence (aic_storeguard.lua A.GuardStore).
-- ASCII only in all literals and comments.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][EVENTBUS] " .. tostring(m)) end end

A.EVENT_BUS_V = 1
A.EVENT_BUS_CAP = 200
A.EVENT_BUS_PERSIST_CAP = 40
A.EVENT_BUS_DAILY_DAYS = 14
A.BUS_SAVE_INTERVAL_S = A.BUS_SAVE_INTERVAL_S or 5.0
local TOKEN = "aic_eventbus"

A.BUS_TYPES = {
    combat = true,
    loss = true,
    trade = true,
    insult = true,
    promise = true,
    appointment = true,
    war = true,
    rumour = true,
    player_act = true,
}

A.BUS_VIS = {
    public = true,
    faction = true,
    secret = true,
    ["local"] = true,
}

local function newState(ready)
    return {
        seq = 0,
        events = {},
        byId = {},
        subs = {},
        subOrder = {},
        daily = {},
        acts = 0,
        chains = 0,
        maxDepth = 0,
        dedup = {},
        ready = ready == true,
        hydrating = false,
        saveDirty = false,
        lastSavedAt = 0,
    }
end

local function ensureState()
    local S = A._eventBus
    if type(S) ~= "table" then
        S = newState(false)
        A._eventBus = S
    end
    if type(S.events) ~= "table" then S.events = {} end
    if type(S.byId) ~= "table" then S.byId = {} end
    if type(S.subs) ~= "table" then S.subs = {} end
    if type(S.subOrder) ~= "table" then S.subOrder = {} end
    if type(S.daily) ~= "table" then S.daily = {} end
    if type(S.dedup) ~= "table" then S.dedup = {} end
    S.seq = math.floor(tonumber(S.seq) or 0)
    S.acts = math.floor(tonumber(S.acts) or 0)
    S.chains = math.floor(tonumber(S.chains) or 0)
    S.maxDepth = math.floor(tonumber(S.maxDepth) or 0)
    S.saveDirty = (S.saveDirty == true)
    S.lastSavedAt = tonumber(S.lastSavedAt) or 0
    return S
end
ensureState()

local function cleanStr(v, maxLen)
    local s = tostring(v == nil and "" or v)
    s = s:gsub("[\r\n\t]", " "):gsub("[^\32-\126]", ""):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if maxLen and #s > maxLen then s = s:sub(1, maxLen) end
    return s
end

local function low(v) return cleanStr(v):lower() end

local function gameSeconds()
    local ok, t = pcall(function() return A.GameSeconds and A.GameSeconds() end)
    if ok and tonumber(t) then return math.floor(tonumber(t)) end
    local okC, gt = pcall(function() return GetCurTime and GetCurTime() end)
    if okC and tonumber(gt) then return math.floor(tonumber(gt)) end
    return 0
end

local function gameDay()
    local ok, d = pcall(function() return A.GameDay and A.GameDay() end)
    if ok and tonumber(d) then return tonumber(d) end
    return math.floor(gameSeconds() / 3600)
end

local function busClock()
    if A._frameBudgetClock then
        local ok, t = pcall(A._frameBudgetClock)
        if ok and tonumber(t) then return tonumber(t) end
    end
    local okR, rt = pcall(function() return GetCurRealTime and GetCurRealTime() end)
    if okR and tonumber(rt) then return tonumber(rt) end
    return (os and os.clock and tonumber(os.clock())) or 0
end

local function copyTable(t)
    if type(t) ~= "table" then return {} end
    local out = {}
    for k, v in pairs(t) do
        if type(v) == "table" then
            out[k] = copyTable(v)
        else
            out[k] = v
        end
    end
    return out
end

local function copyEvent(ev)
    if type(ev) ~= "table" then return nil end
    local c = {
        id = ev.id,
        seq = ev.seq,
        type = ev.type,
        subtype = ev.subtype,
        source = ev.source,
        who = ev.who,
        whoName = ev.whoName,
        target = ev.target,
        targetName = ev.targetName,
        where = ev.where,
        when = ev.when,
        day = ev.day,
        what = ev.what,
        vis = ev.vis,
        act = ev.act == true,
        cause_id = ev.cause_id,
        chain_depth = tonumber(ev.chain_depth) or 0,
        witnesses = {},
        meta = copyTable(ev.meta),
    }
    for i, w in ipairs(type(ev.witnesses) == "table" and ev.witnesses or {}) do
        c.witnesses[i] = w
    end
    return c
end

local function parseKv(param)
    local q = {}
    for pair in tostring(param or ""):gmatch("([^|]+)") do
        local k, v = pair:match("^([^=]+)=(.*)$")
        if k and k ~= "" and q[k] == nil then q[k] = v end
    end
    return q
end

local function normalizeVis(v)
    local lv = low(v)
    if lv == "secret" or lv == "secret-strategic" or lv == "secret-terms" then return "secret" end
    if A.BUS_VIS[lv] then return lv end
    return "public"
end

local function dayBucketKey(dayNum)
    return tostring(math.max(0, math.floor((tonumber(dayNum) or 0) / 24)))
end

local function pruneDaily(S)
    local keys = {}
    for k in pairs(S.daily) do
        if tonumber(k) then keys[#keys + 1] = tonumber(k) end
    end
    if #keys <= A.EVENT_BUS_DAILY_DAYS then return end
    table.sort(keys)
    local drop = #keys - A.EVENT_BUS_DAILY_DAYS
    for i = 1, drop do S.daily[tostring(keys[i])] = nil end
end

local function recordDaily(S, ev, isChain)
    local dk = dayBucketKey(ev.day)
    local b = S.daily[dk]
    if type(b) ~= "table" then
        b = { day = tonumber(dk) or 0, total = 0, acts = 0, chains = 0, byType = {}, bySource = {} }
        S.daily[dk] = b
    end
    b.total = (tonumber(b.total) or 0) + 1
    if ev.act then b.acts = (tonumber(b.acts) or 0) + 1 end
    if isChain then b.chains = (tonumber(b.chains) or 0) + 1 end
    b.byType = type(b.byType) == "table" and b.byType or {}
    b.bySource = type(b.bySource) == "table" and b.bySource or {}
    b.byType[ev.type] = (tonumber(b.byType[ev.type]) or 0) + 1
    b.bySource[ev.source] = (tonumber(b.bySource[ev.source]) or 0) + 1
    pruneDaily(S)
end

local function rebuildIndex(S)
    S.byId = {}
    for _, ev in ipairs(S.events) do
        if type(ev) == "table" and ev.id then S.byId[ev.id] = ev end
    end
end

local function tailEvents(events, n)
    local total = #events
    local start = math.max(1, total - n + 1)
    local out = {}
    for i = start, total do
        local c = copyEvent(events[i])
        if c then out[#out + 1] = c end
    end
    return out
end

local function save()
    local S = ensureState()
    if not A.StoreCard then return false end
    local card = (A.NewCard and A.NewCard()) or {}
    card.v = A.EVENT_BUS_V
    card.seq = S.seq
    card.acts = S.acts
    card.chains = S.chains
    card.maxDepth = S.maxDepth
    card.daily = copyTable(S.daily)
    card.evts = tailEvents(S.events, A.EVENT_BUS_PERSIST_CAP)
    local res = A.StoreCard(TOKEN, card)
    if res ~= false and not (A._sg and A._sg.held and A._sg.held[TOKEN]) then
        S.saveDirty = false
        S.lastSavedAt = busClock()
    end
    return res
end

local function saveOrDefer()
    local S = ensureState()
    if A._frameWorkPaced == true then
        if not S.saveDirty then
            S.saveDirty = true
            local t = busClock()
            local interval = tonumber(A.BUS_SAVE_INTERVAL_S) or 5.0
            local last = tonumber(S.lastSavedAt) or 0
            if last <= 0 or (t - last) >= interval then
                S.lastSavedAt = t
            end
        end
        return true
    end
    return save()
end

function A.BusFlushTick(nowSec)
    local S = ensureState()
    if not S.saveDirty then return false end
    local t = tonumber(nowSec) or busClock()
    local interval = tonumber(A.BUS_SAVE_INTERVAL_S) or 5.0
    local last = tonumber(S.lastSavedAt) or 0
    if t >= last and (t - last) < interval then return false end
    return save() ~= false
end

function A.BusFlushNow()
    local S = ensureState()
    if not S.saveDirty then return false end
    return save() ~= false
end

function A.BusResetForTest(ready)
    A._eventBus = newState(ready)
    return A._eventBus
end

-- Normalize a candidate event spec without assigning seq or publishing. -> ev | nil, err
function A.BusNormalize(spec)
    if type(spec) ~= "table" then return nil, "invalid spec" end
    local etype = low(spec.type)
    if etype == "" or not A.BUS_TYPES[etype] then
        return nil, "invalid event type"
    end
    local vis = normalizeVis(spec.vis)
    local who = cleanStr(spec.who, 64)
    local whoName = cleanStr(spec.whoName ~= nil and spec.whoName or who, 64)
    local target = cleanStr(spec.target, 64)
    local targetName = cleanStr(spec.targetName ~= nil and spec.targetName or target, 64)
    local where = cleanStr(spec.where, 48)
    local when = tonumber(spec.when)
    if not when then when = gameSeconds() else when = math.floor(when) end
    local day = tonumber(spec.day)
    if not day then
        day = (when > 0) and (when / 3600) or gameDay()
    end

    local witnesses, seenW = {}, {}
    local function pushWitness(w)
        local cw = cleanStr(w, 64)
        local lw = cw:lower()
        if cw ~= "" and not seenW[lw] and #witnesses < 12 then
            seenW[lw] = true
            witnesses[#witnesses + 1] = cw
        end
    end
    if type(spec.witnesses) == "table" then
        for _, w in ipairs(spec.witnesses) do pushWitness(w) end
    end
    if who ~= "" then pushWitness(who) end
    if vis ~= "secret" and target ~= "" then pushWitness(target) end

    local meta = {}
    if type(spec.meta) == "table" then
        for k, v in pairs(spec.meta) do
            if type(v) == "number" or type(v) == "boolean" then
                meta[tostring(k)] = v
            elseif type(v) == "string" then
                meta[tostring(k)] = cleanStr(v, 96)
            end
        end
    end

    return {
        id = spec.id and cleanStr(spec.id, 32) or nil,
        seq = tonumber(spec.seq) and math.floor(tonumber(spec.seq)) or 0,
        type = etype,
        subtype = cleanStr(spec.subtype ~= nil and spec.subtype or etype, 32):lower(),
        source = cleanStr(spec.source ~= nil and spec.source or "lua", 32):lower(),
        who = who,
        whoName = whoName,
        target = target,
        targetName = targetName,
        where = where,
        when = when,
        day = day,
        what = cleanStr(spec.what, 180),
        vis = vis,
        act = spec.act == true,
        cause_id = (spec.cause_id and cleanStr(spec.cause_id, 32) ~= "") and cleanStr(spec.cause_id, 32) or nil,
        chain_depth = tonumber(spec.chain_depth) and math.floor(tonumber(spec.chain_depth)) or 0,
        witnesses = witnesses,
        meta = meta,
    }
end

local function matchesId(val, agent)
    local lv = low(val)
    if lv == "" or type(agent) ~= "table" then return false end
    -- Explicit non-hole checks: Lua ipairs stops at the first nil (e.g. when agent.tok is omitted).
    if low(agent.tok) == lv then return true end
    if low(agent.token) == lv then return true end
    if low(agent.seed) == lv then return true end
    if low(agent.id) == lv then return true end
    if low(agent.shipId) == lv then return true end
    if low(agent.cmdid) == lv then return true end
    return false
end

local function witnessContains(witnesses, agent)
    for _, w in ipairs(type(witnesses) == "table" and witnesses or {}) do
        if matchesId(w, agent) then return true end
    end
    return false
end

local function matchesFaction(val, agent)
    local lv = low(val)
    if lv == "" or type(agent) ~= "table" then return false end
    local fid = low(agent.faction_id ~= nil and agent.faction_id or agent.fac)
    local fn = low(agent.faction)
    if fid ~= "" and lv == fid then return true end
    if fn ~= "" and lv == fn then return true end
    if fid ~= "" and A.FactionName then
        local ok, rname = pcall(A.FactionName, fid)
        if ok and type(rname) == "string" and low(rname) == lv then return true end
    end
    return false
end

-- Determine whether `agent` perceives `ev` right now under existing truth/knowledge/travel rules.
-- -> known (boolean), reason (string), delayHours (number|nil)
function A.BusPerceivedBy(ev, agent, nowSec)
    if type(ev) ~= "table" or type(agent) ~= "table" then
        return false, "invalid", nil
    end
    local vis = tostring(ev.vis or "public")
    -- Rule 1: secret fog-of-war - only explicit witnesses / origin / secretHolders know, regardless of sector.
    if vis == "secret" then
        if agent.secretHolder == true or matchesId(ev.who, agent) or witnessContains(ev.witnesses, agent) then
            return true, "witness", 0
        end
        return false, "secret", nil
    end

    -- Rule 2: direct participant / listed witness.
    if matchesId(ev.who, agent) or matchesId(ev.target, agent) or witnessContains(ev.witnesses, agent) then
        return true, "witness", 0
    end

    -- Rule 3: faction-internal (e.g. own crew mess talk) BEFORE same-sector presence so foreign bystanders in-sector never eavesdrop.
    if vis == "faction" then
        local af = (type(ev.meta) == "table" and ev.meta.af) or ev.who
        if cleanStr(af) == "" then af = "player" end
        if matchesFaction(af, agent) then
            return true, "faction-internal", 0
        end
        return false, "faction-private", nil
    end

    -- Rule 4: physically present in the sector (applies to local and public events).
    local asec = cleanStr(agent.sector, 48)
    local esec = cleanStr(ev.where, 48)
    if esec ~= "" and asec ~= "" and esec:lower() == asec:lower() then
        return true, "present", 0
    end

    -- Rule 5: local-only (sector crisis, local sensor event). Same-sector already passed Rule 4.
    if vis == "local" then
        return false, "local-sector-only", nil
    end

    -- Rule 6: public spread through fleet comms (when mode == 2 and in range) + aic_newstravel.lua distance/channel delay.
    local saCommsMissed = false
    if ev.source == "sa_receipt" and matchesFaction("player", agent) and tonumber(A.RANGE_MODE) == 2
        and type(A.SaInComms) == "function" and esec ~= "" and asec ~= "" and esec:lower() ~= asec:lower() then
        local okC, inC = pcall(A.SaInComms, 2, ev.where, agent.sector, agent.net)
        if okC and inC then
            return true, "fleet-comms", 0
        end
        saCommsMissed = true
    end

    if type(A.NewsReached) == "function" then
        local evHours = (tonumber(ev.when) and tonumber(ev.when) > 0) and (tonumber(ev.when) / 3600) or tonumber(ev.day) or 0
        local nowHours = nowSec and (tonumber(nowSec) / 3600) or gameDay()
        local newsA = saCommsMissed and ev.who or ((type(ev.meta) == "table" and ev.meta.af) or ev.who)
        local newsAf = nil
        if not saCommsMissed and type(ev.meta) == "table" then newsAf = ev.meta.af end
        local newsEv = {
            k = (cleanStr(ev.subtype) ~= "" and ev.subtype) or ev.type,
            a = newsA,
            b = (type(ev.meta) == "table" and ev.meta.bf) or ev.target,
            af = newsAf,
            bf = type(ev.meta) == "table" and ev.meta.bf or nil,
            loc = ev.where,
            d = evHours,
            vis = "public",
        }
        local viewer = {
            faction_id = agent.faction_id or agent.fac,
            faction = agent.faction,
            psector = agent.sector,
            role = agent.role,
            domain = agent.domain,
            tier = agent.tier,
        }
        local heard, left = A.NewsReached(newsEv, viewer, nowHours)
        if not heard then
            return false, "in-transit", left
        end
    end
    return true, "news-spread", 0
end

local DOMAIN_TYPES = {
    military = { combat = true, loss = true, war = true, appointment = true },
    political = { war = true, promise = true, insult = true, appointment = true, rumour = true, combat = true, loss = true },
    economic = { trade = true, player_act = true, war = true, loss = true, combat = true },
    intelligence = { rumour = true, insult = true, promise = true, war = true },
}

-- Deterministic stake score (0..100). Returns 0, reason, false when the agent cannot perceive the event.
function A.BusStake(ev, agent, nowSec)
    local known, reason = A.BusPerceivedBy(ev, agent, nowSec)
    if not known then return 0, reason, false end

    local score = 0
    if reason == "witness" then
        score = score + 50
    elseif reason == "present" then
        score = score + 30
    end

    local wLow = low(ev.who)
    local tLow = low(ev.target)
    local sidLow = low(type(ev.meta) == "table" and ev.meta.ship or "")
    local shipHit = false
    if type(agent.command_ships) == "table" then
        for _, cs in ipairs(agent.command_ships) do
            local cl = low(cs)
            if cl ~= "" and (cl == wLow or cl == tLow or cl == sidLow) then
                shipHit = true
                break
            end
        end
    end
    if not shipHit then
        for _, cs in ipairs({ agent.shipId, agent.cmdid }) do
            local cl = low(cs)
            if cl ~= "" and (cl == wLow or cl == tLow or cl == sidLow) then
                shipHit = true
                break
            end
        end
    end
    if shipHit then score = score + 40 end

    local metaAf = type(ev.meta) == "table" and ev.meta.af or nil
    local metaBf = type(ev.meta) == "table" and ev.meta.bf or nil
    if matchesFaction(metaAf, agent) or matchesFaction(metaBf, agent)
        or matchesFaction(ev.who, agent) or matchesFaction(ev.target, agent) then
        score = score + 25
    end

    if type(agent.grudges) == "table" then
        if (ev.who ~= "" and agent.grudges[ev.who]) or (ev.whoName ~= "" and agent.grudges[ev.whoName])
            or (metaAf and agent.grudges[metaAf]) then
            score = score + 20
        end
    end

    local dom = low(agent.domain)
    if dom == "" then
        if agent.isGovernor == true or agent.isCouncil == true or agent.isLeader == true or agent.isEnvoy == true then
            dom = "political"
        elseif agent.isManager == true then
            dom = "economic"
        elseif agent.isSpy == true then
            dom = "intelligence"
        elseif agent.isOfficer == true or low(agent.shipId) ~= "" or low(agent.cmdid) ~= "" then
            dom = "military"
        end
    end
    if dom ~= "" and DOMAIN_TYPES[dom] and DOMAIN_TYPES[dom][ev.type] then
        score = score + 15
    end

    if score > 100 then score = 100 end
    if score < 0 then score = 0 end
    return score, reason, true
end

local function setOrListMatches(spec, val)
    if spec == nil then return true end
    if type(spec) ~= "table" then return tostring(spec) == tostring(val) end
    if spec[val] == true then return true end
    for _, x in ipairs(spec) do
        if x == val then return true end
    end
    return false
end

local function matchSubFilter(sub, ev)
    local f = sub.filter
    if type(f) ~= "table" then return true end
    if f.actsOnly and not ev.act then return false end
    if f.types ~= nil and not setOrListMatches(f.types, ev.type) then return false end
    if f.sources ~= nil and not setOrListMatches(f.sources, ev.source) then return false end
    if f.minStake and type(f.agent) == "table" then
        local stake, _, perceived = A.BusStake(ev, f.agent)
        if not perceived or stake < (tonumber(f.minStake) or 0) then return false end
    elseif type(f.agent) == "table" then
        local known = A.BusPerceivedBy(ev, f.agent)
        if not known then return false end
    end
    return true
end

function A.BusSubscribe(id, filter, fn)
    id = cleanStr(id, 64)
    if id == "" or type(fn) ~= "function" then return false end
    local S = ensureState()
    if not S.subs[id] then S.subOrder[#S.subOrder + 1] = id end
    S.subs[id] = { id = id, filter = type(filter) == "table" and filter or {}, fn = fn }
    return true
end

function A.BusUnsubscribe(id)
    id = cleanStr(id, 64)
    local S = ensureState()
    if not S.subs[id] then return false end
    S.subs[id] = nil
    for i = #S.subOrder, 1, -1 do
        if S.subOrder[i] == id then table.remove(S.subOrder, i) end
    end
    return true
end

-- Emit a typed event onto the unified bus. -> copy of emitted event | nil, err
function A.BusEmit(spec)
    local S = ensureState()
    local ev, err = A.BusNormalize(spec)
    if not ev then return nil, err end

    if not spec.allowDup then
        local dk = ev.source .. "|" .. ev.type .. "|" .. ev.subtype .. "|" .. ev.who .. "|" .. ev.target .. "|" .. ev.where .. "|" .. ev.what
        local prevT = S.dedup[dk]
        if prevT and math.abs(ev.when - prevT) < 1 then
            return nil, "duplicate"
        end
        S.dedup[dk] = ev.when
        local nDedup = 0
        for _ in pairs(S.dedup) do nDedup = nDedup + 1 end
        if nDedup > 128 then S.dedup = { [dk] = ev.when } end
    end

    local isCrossChain = false
    if ev.cause_id then
        local parent = S.byId[ev.cause_id]
        if parent then
            ev.chain_depth = (tonumber(parent.chain_depth) or 0) + 1
            if ev.act and parent.act and ev.who ~= "" and parent.who ~= "" and low(ev.who) ~= low(parent.who) then
                isCrossChain = true
            end
        elseif ev.chain_depth <= 0 then
            ev.chain_depth = 1
        end
    end

    S.seq = S.seq + 1
    ev.seq = S.seq
    if not ev.id or ev.id == "" then
        ev.id = "ev_" .. tostring(S.seq)
    end

    if ev.act then S.acts = S.acts + 1 end
    if isCrossChain then
        S.chains = S.chains + 1
        if ev.chain_depth > S.maxDepth then S.maxDepth = ev.chain_depth end
    end
    recordDaily(S, ev, isCrossChain)

    S.events[#S.events + 1] = ev
    S.byId[ev.id] = ev
    while #S.events > A.EVENT_BUS_CAP do
        local old = table.remove(S.events, 1)
        if old and old.id then S.byId[old.id] = nil end
    end

    saveOrDefer()
    log("AIC EVENTBUS emit id=" .. tostring(ev.id) .. " type=" .. ev.type .. " sub=" .. ev.subtype
        .. " who=" .. (ev.who ~= "" and ev.who or "-") .. " where=" .. (ev.where ~= "" and ev.where or "-")
        .. " vis=" .. ev.vis .. " act=" .. (ev.act and "1" or "0") .. " cause=" .. tostring(ev.cause_id or "none"))
    if isCrossChain then
        local p = S.byId[ev.cause_id]
        log("AIC EVENTBUS CHAIN id=" .. tostring(ev.id) .. " cause=" .. tostring(ev.cause_id)
            .. " depth=" .. tostring(ev.chain_depth) .. " from=" .. tostring(p and p.who or "?")
            .. " to=" .. tostring(ev.who) .. " type=" .. ev.type .. "/" .. ev.subtype)
    end

    local snap = copyEvent(ev)
    local useQueue = (A._frameWorkPaced == true and type(A.FrameWorkEnqueue) == "function" and spec.sync ~= true)
    for _, sid in ipairs(S.subOrder) do
        local sub = S.subs[sid]
        if sub and type(sub.fn) == "function" and matchSubFilter(sub, snap) then
            local evCopy = copyEvent(snap)
            if useQueue then
                local subSid = tostring(sid)
                local subFn = sub.fn
                A.FrameWorkEnqueue("bus:sub:" .. subSid, function()
                    local ok, serr = pcall(subFn, evCopy)
                    if not ok then
                        log("subscriber " .. subSid .. " error: " .. tostring(serr))
                    end
                end)
            else
                local ok, serr = pcall(sub.fn, evCopy)
                if not ok then
                    log("subscriber " .. tostring(sid) .. " error: " .. tostring(serr))
                end
            end
        end
    end
    return snap
end

function A.BusQuery(opts)
    opts = type(opts) == "table" and opts or {}
    local S = ensureState()
    local sinceSeq = tonumber(opts.sinceSeq) or 0
    local limit = tonumber(opts.limit) or 50
    local out = {}
    local i0, i1, step = #S.events, 1, -1
    if opts.asc then i0, i1, step = 1, #S.events, 1 end
    for i = i0, i1, step do
        local ev = S.events[i]
        if ev.seq > sinceSeq then
            local ok = true
            if opts.actsOnly and not ev.act then ok = false end
            if ok and opts.types ~= nil and not setOrListMatches(opts.types, ev.type) then ok = false end
            if ok and opts.sources ~= nil and not setOrListMatches(opts.sources, ev.source) then ok = false end
            if ok then
                out[#out + 1] = copyEvent(ev)
                if #out >= limit then break end
            end
        end
    end
    return out
end

function A.BusEventsFor(agent, opts)
    opts = type(opts) == "table" and opts or {}
    local S = ensureState()
    local sinceSeq = tonumber(opts.sinceSeq) or 0
    local minStake = tonumber(opts.minStake) or 0
    local limit = tonumber(opts.limit) or 20
    local nowSec = opts.nowSec
    local out = {}
    local i0, i1, step = #S.events, 1, -1
    if opts.asc then i0, i1, step = 1, #S.events, 1 end
    for i = i0, i1, step do
        local ev = S.events[i]
        if ev.seq > sinceSeq and (opts.types == nil or setOrListMatches(opts.types, ev.type))
            and (not opts.actsOnly or ev.act) then
            local stake, reason, perceived = A.BusStake(ev, agent, nowSec)
            if perceived and stake >= minStake then
                local row = copyEvent(ev)
                row.perceivedReason = reason
                row.stake = stake
                out[#out + 1] = row
                if #out >= limit then break end
            end
        end
    end
    return out
end

function A.BusChainStats()
    local S = ensureState()
    local byType = {}
    for _, ev in ipairs(S.events) do
        byType[ev.type] = (byType[ev.type] or 0) + 1
    end
    local rate = (S.acts > 0) and (S.chains / S.acts) or 0
    return {
        total_events = #S.events,
        seq = S.seq,
        total_acts = S.acts,
        chained_acts = S.chains,
        chain_rate = rate,
        max_depth = S.maxDepth,
        by_type = byType,
        by_day = copyTable(S.daily),
    }
end

function A.BusDailyLedger()
    return copyTable(ensureState().daily)
end

-- ---------------------------------------------------------------- #781 guarded persistence
function A.BusHydrate()
    local S = ensureState()
    if S.ready or S.hydrating or not A.LoadCard then return end
    S.hydrating = true
    A.LoadCard(TOKEN, function(card)
        S.hydrating = false
        local early = S.events
        local merged = {}
        local storedSeq, storedActs, storedChains, storedDepth = 0, 0, 0, 0
        if type(card) == "table" then
            storedSeq = math.floor(tonumber(card.seq) or 0)
            storedActs = math.floor(tonumber(card.acts) or 0)
            storedChains = math.floor(tonumber(card.chains) or 0)
            storedDepth = math.floor(tonumber(card.maxDepth) or 0)
            if type(card.daily) == "table" then
                for k, v in pairs(card.daily) do
                    if type(v) == "table" and not S.daily[k] then
                        S.daily[k] = copyTable(v)
                    elseif type(v) == "table" and type(S.daily[k]) == "table" then
                        S.daily[k].total = (tonumber(v.total) or 0) + (tonumber(S.daily[k].total) or 0)
                        S.daily[k].acts = (tonumber(v.acts) or 0) + (tonumber(S.daily[k].acts) or 0)
                        S.daily[k].chains = (tonumber(v.chains) or 0) + (tonumber(S.daily[k].chains) or 0)
                    end
                end
                pruneDaily(S)
            end
            for _, rawEv in ipairs(type(card.evts) == "table" and card.evts or {}) do
                if type(rawEv) == "table" and rawEv.type and A.BUS_TYPES[low(rawEv.type)] then
                    local ne = copyEvent(rawEv)
                    if ne then
                        if ne.seq > storedSeq then storedSeq = ne.seq end
                        merged[#merged + 1] = ne
                    end
                end
            end
        end

        local nextSeq = storedSeq
        local idMap = {}
        for _, earlyEv in ipairs(early) do
            local oldId = earlyEv.id
            nextSeq = nextSeq + 1
            earlyEv.seq = nextSeq
            earlyEv.id = "ev_" .. tostring(nextSeq)
            if type(oldId) == "string" and oldId ~= "" then
                idMap[oldId] = earlyEv.id
            end
            merged[#merged + 1] = earlyEv
        end
        for _, earlyEv in ipairs(early) do
            if type(earlyEv.cause_id) == "string" and earlyEv.cause_id ~= "" and idMap[earlyEv.cause_id] then
                earlyEv.cause_id = idMap[earlyEv.cause_id]
            end
        end
        while #merged > A.EVENT_BUS_CAP do table.remove(merged, 1) end

        S.events = merged
        S.seq = nextSeq
        S.acts = storedActs + S.acts
        S.chains = storedChains + S.chains
        S.maxDepth = math.max(storedDepth, S.maxDepth)
        rebuildIndex(S)
        S.ready = true
        if #early > 0 then save() end
        log("hydrated n=" .. tostring(#S.events) .. " seq=" .. tostring(S.seq) .. " merged_early=" .. tostring(#early))
    end)
end

-- ---------------------------------------------------------------- Silo Bridges
local function mapWorldType(k)
    k = low(k)
    if k == "war" or k == "peace" or k == "shift" then return "war" end
    if k == "combat" then return "combat" end
    if k == "pact" or k == "treaty" then return "promise" end
    if k == "patronage" or k == "appoint" or k == "appointment" then return "appointment" end
    if k == "crisis" then return "player_act" end
    if k == "trade" or k == "supply" or k == "sale" or k == "peacepay" then return "trade" end
    if k == "insult" or k == "threat" then return "insult" end
    if k == "loss" then return "loss" end
    if k:sub(1, 4) == "dyn_" or k == "security" or k == "contagion" or k == "intel"
        or k == "rumour" or k == "rumor" or k == "blueprint" or k == "sabotage" then
        return "rumour"
    end
    return "player_act"
end

function A.BusBridgeWorldEvent(e)
    if type(e) ~= "table" then return nil end
    local k = low(e.k)
    local btype = mapWorldType(k)
    local vis = e.vis
    local where = cleanStr(e.loc ~= nil and e.loc or e.sec, 48)
    if k == "crisis" then
        vis = "local"
        if where == "" then where = cleanStr(e.b, 48) end
    end
    local what = cleanStr(e.tt or e.to or (tostring(e.a or "") .. " " .. k .. " " .. tostring(e.b or "")), 180)
    local who = cleanStr((e.org ~= nil and e.org ~= "" and e.org) or e.af or e.a, 64)
    local target = cleanStr(e.bf or e.b, 64)
    local isAct = (btype == "war" or btype == "promise" or btype == "combat" or btype == "trade")
    return A.BusEmit({
        type = btype,
        subtype = k ~= "" and k or btype,
        source = "world_event",
        who = who,
        whoName = cleanStr(e.a, 64),
        target = target,
        targetName = cleanStr(e.b, 64),
        where = where,
        day = tonumber(e.d) and tonumber(e.d) or nil,
        what = what,
        vis = vis,
        act = isAct,
        meta = {
            af = cleanStr(e.af or e.a, 64),
            bf = cleanStr(e.bf or e.b, 64),
            org = cleanStr(e.org, 64),
            val = tonumber(e.val) or 0,
            worldSeq = tonumber(e.n) or 0,
            u = cleanStr(e.u, 24),   -- build 1021 (#175): the event's own marker (gift, sale, peace...) - 'combat' alone hid a gift
        },
    })
end

function A.BusBridgeGossip(item, ctx)
    if type(item) ~= "table" then return nil end
    local kind = low(item.kind)
    local where = cleanStr(type(ctx) == "table" and ctx.psector or "", 48)
    local vis = item.leak and "public" or "faction"
    return A.BusEmit({
        type = "insult",
        subtype = kind ~= "" and kind or "talk",
        source = "gossip",
        who = cleanStr(item.from, 64),
        whoName = cleanStr(item.fn, 64),
        where = where,
        what = cleanStr(item.said, 180),
        vis = vis,
        act = false,
        meta = { af = "player", leak = item.leak == true },
    })
end

local function onSaReceipt(param)
    local r = parseKv(param)
    if r.pending == "1" or r.approve == "1" or r.belayed == "1" then return end
    local rows = tostring(r.rows or "")
    if rows == "" then return end
    local who = cleanStr((r.byid ~= "" and r.byid) or r.byt or r.by, 64)
    local whoName = cleanStr(r.by, 64)
    local where = cleanStr(r.sec, 48)
    local coa = cleanStr(r.coa, 16)
    for row in rows:gmatch("[^%^]+") do
        local ship, sname, res, det = row:match("^([^~]*)~([^~]*)~([^~]*)~?(.*)$")
        -- #277: only a new order is an act (KEPT was already running); one receipt per ship and turn counts
        local once = cleanStr(r.turn, 48) .. "|" .. tostring(ship)
        A._saActSeen = A._saActSeen or {}
        if res == "TAKEN" and not (cleanStr(r.turn, 48) ~= "" and A._saActSeen[once])
            and not (A.VerbOwnsTurn and A.VerbOwnsTurn(r.turn)) then
            A._saActSeen[#A._saActSeen + 1] = once
            A._saActSeen[once] = true
            if #A._saActSeen > 200 then A._saActSeen[table.remove(A._saActSeen, 1)] = nil end
            A.BusEmit({
                type = "combat",
                subtype = coa ~= "" and coa:lower() or "order",
                source = "sa_receipt",
                who = who ~= "" and who or ship,
                whoName = whoName,
                target = cleanStr(ship, 32),
                targetName = cleanStr(sname, 64),
                where = where,
                what = cleanStr(whoName .. " ordered " .. tostring(sname ~= "" and sname or ship) .. " (" .. tostring(coa) .. ": " .. tostring(res) .. ")", 180),
                vis = "public",
                act = true,
                meta = { af = "player", ship = cleanStr(ship, 32), receipt = res, turn = cleanStr(r.turn, 48) },
            })
        end
    end
end

-- CLAUDE 1208 (#175): a working ship of ours is under attack (md/aic_escort_run.xml). Our own people hear it; the nearest warship at
-- rest is called at once.
local function onOwnAttacked(param)
    local p = parseKv(param)
    local ship, sec = cleanStr(p.ship, 32), cleanStr(p.sec, 48)
    if ship == "" or sec == "" then return end
    local name, by = cleanStr(p.name, 64), cleanStr(p.byn ~= "" and p.byn or p.by, 64)
    local role = cleanStr(p.role, 16)
    local okW, near = pcall(function() return A.EscortCall and A.EscortCall(sec) or nil end)
    A.BusEmit({
        type = "combat",
        subtype = "own_attacked",
        source = "own_attacked",
        who = cleanStr(p.by, 64),
        whoName = by,
        target = ship,
        targetName = name,
        where = sec,
        what = cleanStr(by .. " attacked our " .. (role ~= "" and role or "ship") .. " " .. name .. " (" .. ship .. ") in " .. sec, 180),
        vis = "faction",
        act = false,
        witnesses = okW and near or nil,
        meta = { af = "player", bf = cleanStr(p.by, 64), ship = ship },
    })
end
-- a loss leaves a wreck: the nearest salvage ship of ours at rest hears of it at once
local function salvageNear(sec)
    local ok, w = pcall(function() return A.SalvageCall and A.SalvageCall(sec) or nil end)
    return ok and w or nil
end

local function onCorpsLost(param)
    local p = parseKv(param)
    local ship = cleanStr(p.id, 32)
    local seed = cleanStr(p.seed, 32)
    local tok = (seed ~= "") and ("npc" .. seed:gsub("%-", "m")) or ship
    local name = cleanStr(p.name, 64)
    local sec = cleanStr(p.sec or p.sector, 48)
    local killer = cleanStr(p.killer or p.by or p.foe, 64)
    if ship == "" and name == "" and seed == "" then return end
    A.BusEmit({
        type = "loss",
        subtype = "ship_lost",
        source = "corps_lost",
        who = killer ~= "" and killer or "hostile",
        target = tok,
        targetName = name ~= "" and name or ship,
        where = sec,
        what = cleanStr("lost ship " .. (ship ~= "" and ship or name) .. (killer ~= "" and (" to " .. killer) or ""), 180),
        witnesses = salvageNear(sec),
        vis = "public",
        act = false,
        meta = { af = "player", ship = ship, seed = seed },
    })
end

local function onLedger(param)
    local p = parseKv(param)
    local d = tonumber(p.d)
    local ik = tonumber(p.ik)
    if (not d or d == 0) and (not ik or ik <= 0) then return end
    local who = cleanStr(p.who, 64)
    local why = cleanStr(p.why, 120)
    local sec = cleanStr(p.sec or p.where, 48)
    A.BusEmit({
        type = "trade",
        subtype = (ik and ik > 0) and "inkind" or "ledger",
        source = "ledger",
        who = "player",
        target = who,
        where = sec,
        when = tonumber(p.t),
        day = tonumber(p.day),
        what = cleanStr(why .. ((who ~= "") and (" (" .. who .. ")") or "") .. " [" .. tostring(p.d or p.ik) .. "]", 180),
        vis = "faction",
        act = true,
        meta = { af = "player", val = math.floor(math.abs(d or ik or 0)), tag = cleanStr(p.tag, 48) },
    })
end

-- CLAUDE #214 (1160; live 1147: "xenon capital_lost on pioneers in Frontier Edge" - the managers' reasons read it as "Xenon
-- forces have seized a pioneer capital"): a harm's public line says who did what to whom in words (by = the one who did it,
-- on = the one who suffered it, as in aic_harms); a kind without words here reads "<kind> - <by> against <on>"
local HARM_WORDS = {
    capital_lost = function(by, on) return by .. " destroyed a capital ship of " .. on end,
    station_lost = function(by, on) return by .. " destroyed or captured a station of " .. on end,
    sector_taken = function(by, on) return by .. " took a sector from " .. on end,
    sector_lost = function(by, on) return on .. " lost a sector" .. ((by ~= "" and by ~= "?") and (" to " .. by) or "") end,
    realm_eliminated = function(by, on) return on .. " lost its last territory" .. ((by ~= "" and by ~= "?") and (" to " .. by) or "") end,
    piracy_kill = function(by, on) return by .. " raiders destroyed a ship of " .. on end,
    ship_surrendered = function(by, on) return "a ship of " .. on .. " surrendered to " .. by end,
    -- 1161 (live 1160: "warship given - alliance against ministry"): the harm falls on the realm at war with the receiver
    warship_sold = function(by, on) return by .. " sold a warship to an enemy of " .. on end,
    warship_given = function(by, on) return by .. " gave a warship to an enemy of " .. on end,
    foothold_grew = function(by, on) return by .. " built more stations in " .. on .. " sectors" end,
    sector_contested = function(by, on) return by .. " began contesting a sector held by " .. on end,
}
local function harmWhat(k, by, on)
    local f = HARM_WORDS[k]
    if f then return f(by, on) end
    return tostring(k):gsub("_", " ") .. " - " .. by .. " against " .. on
end

local function onHarm(param)
    local p = parseKv(param)
    if tonumber(p.seq) == 0 or cleanStr(p.k) == "" then return end
    local k = low(p.k)
    local btype
    if k == "sector_taken" or k == "sector_lost" or k == "realm_eliminated" or k == "attack" or k == "sector_contested" then
        btype = "war"
    elseif k == "capital_lost" or k == "station_lost" or k == "piracy_kill" or k == "ship_surrendered" then
        btype = "loss"
    else
        btype = "promise"
    end
    local by = cleanStr(p.by, 64)
    local on = cleanStr(p.on, 64)
    local where = cleanStr(p.wn or p.sec, 48)
    A.BusEmit({
        type = btype,
        subtype = k,
        source = "harm",
        who = by,
        target = on,
        where = where,
        when = tonumber(p.at),
        what = cleanStr(harmWhat(k, by, on) .. (where ~= "" and (" in " .. where) or ""), 180),
        witnesses = btype == "loss" and salvageNear(where) or nil,
        vis = "public",
        act = true,
        meta = { af = by, bf = on, val = tonumber(p.val) or 0 },
    })
end

local function onStratApplied(param)
    local p = parseKv(param)
    if cleanStr(p.bad) ~= "" then return end
    local kind = low(p.kind)
    local fac = cleanStr(p.fac, 64)
    local tgt = cleanStr(p.target, 64)
    if fac == "" or kind == "" then return end
    local btype = (kind == "defensive_pact" or kind == "trade_pact" or kind == "aid") and "promise" or "war"
    A.BusEmit({
        type = btype,
        subtype = kind,
        source = "strat_applied",
        who = fac,
        target = tgt,
        when = tonumber(p.at),
        what = cleanStr(fac .. " " .. kind .. ((tgt ~= "" and tgt ~= "none") and (" -> " .. tgt) or ""), 180),
        vis = "public",
        act = true,
        meta = { af = fac, bf = tgt, old = cleanStr(p.old, 24), ["new"] = cleanStr(p["new"], 24) },
    })
end

local function onWarLedger(param)
    for rec in tostring(param or ""):gmatch("[^%^]+") do
        if rec:find("%S") then
            local p = parseKv(rec)
            local op = low(p.op or "sync")
            if op == "open" or op == "close" then
                local fa, fb = cleanStr(p.a, 64), cleanStr(p.b, 64)
                if fa ~= "" and fb ~= "" then
                    A.BusEmit({
                        type = "war",
                        subtype = "war_" .. op,
                        source = "war_ledger",
                        who = fa,
                        target = fb,
                        what = cleanStr("war ledger " .. op .. ": " .. fa .. " vs " .. fb, 180),
                        vis = "public",
                        act = (op == "open"),
                        meta = { af = fa, bf = fb },
                    })
                end
            end
        end
    end
end

local function onSupplyTrade(param)
    local p = parseKv(param)
    local amt = tonumber(p.amt) or 0
    if amt <= 0 or cleanStr(p.fac) == "" then return end
    A.BusEmit({
        type = "trade",
        subtype = "supply_trade",
        source = "supply",
        who = cleanStr(p.fac, 64),
        target = cleanStr(p.stn, 48),
        where = cleanStr(p.sec, 48),
        what = cleanStr("supply trade " .. tostring(amt) .. " " .. cleanStr(p.ware, 32) .. " at " .. cleanStr(p.stn, 32), 180),
        vis = "public",
        act = true,
        meta = { af = cleanStr(p.fac, 64), ware = cleanStr(p.ware, 32), amt = math.floor(amt) },
    })
end

local function onContractPaid(param)
    local p = parseKv(param)
    local paid = tonumber(p.paid) or 0
    if paid <= 0 or cleanStr(p.fac) == "" then return end
    A.BusEmit({
        type = "trade",
        subtype = cleanStr(p.kind ~= "" and p.kind or "contract_paid", 32):lower(),
        source = "supply",
        who = cleanStr(p.fac, 64),
        target = "player",
        what = cleanStr(cleanStr(p.fac, 32) .. " paid " .. tostring(math.floor(paid)) .. " Cr (" .. cleanStr(p.job, 48) .. ")", 180),
        vis = "public",
        act = true,
        meta = { af = cleanStr(p.fac, 64), bf = "player", val = math.floor(paid), job = cleanStr(p.job, 64) },
    })
end

if RegisterEvent then
    RegisterEvent("AIChat.sa_receipt", function(_, p) pcall(onSaReceipt, p) end)
    RegisterEvent("AIChat.corps_lost", function(_, p) pcall(onCorpsLost, p) end)
    RegisterEvent("AIChat.own_attacked", function(_, p) pcall(onOwnAttacked, p) end)
    RegisterEvent("AIChat.ledger", function(_, p) pcall(onLedger, p) end)
    RegisterEvent("AIChat.harm", function(_, p) pcall(onHarm, p) end)
    RegisterEvent("AIChat.strat_applied", function(_, p) pcall(onStratApplied, p) end)
    RegisterEvent("AIChat.war_ledger", function(_, p) pcall(onWarLedger, p) end)
    RegisterEvent("AIChat.supply_trade", function(_, p) pcall(onSupplyTrade, p) end)
    RegisterEvent("AIChat.contract_paid", function(_, p) pcall(onContractPaid, p) end)
    RegisterEvent("AIChat.backend_config", function() pcall(A.BusHydrate) end)
    RegisterEvent("AIChat.game_saved", function() pcall(A.BusFlushNow) end)
    RegisterEvent("AIChat.mod_reset", function() A._eventBus = newState(false) end)
end

if A.GuardStore then
    A.GuardStore(TOKEN, save, A.BusHydrate)
end

log("aic_eventbus.lua loaded")
