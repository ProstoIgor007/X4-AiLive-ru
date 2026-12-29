-- aic_opord_ops.lua - SPEC-EMERGENCE-1 E5 (#175 / SPEC-409 #6 Slices 2-3):
-- Feeds real live-store pressures into InfRankFaction (Stage 1, 0 LLM calls), validates proposals via Stage-3
-- default-deny rules, executes 5-paragraph multi-step operations over the real MD opord_assign / AICOpordProtect
-- lane, listens to real MD receipts (opord_issued, opord_force_request, opord_order_event), and provides
-- consumer hooks for E2 event bus, E3 shared verbs, #173 coalitions, and #174 five-factor / doctrine weights.
--
-- Keeps: conservation (no invented ships or faction treasuries, #33 parked), fog of war, say = do,
-- player faction inviolability (player ships never commandeered by opord_assign), vanilla untouched.

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(m)
    if DebugError then DebugError("[AICHAT][OPORD] " .. tostring(m)) end
end

local function ledgerLog(m)
    if DebugError then DebugError("AIC LEDGER " .. tostring(m)) end
end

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

local TOKEN = "aic_opord_ops"
A.OPORD_OPS_V = 2
A.OPORD_SAVE_INTERVAL_S = A.OPORD_SAVE_INTERVAL_S or 5.0
A.OPORD_OPS = A.OPORD_OPS or { mode = 2 }   -- 2 = ACTIVE, 1 = COALITIONS ONLY, 0 = OFF

A.OPORD_EXCLUDED = {
    player = true,
    civilian = true,
    criminal = true,
    smuggler = true,
    visitor = true,
    ownerless = true,
}

A.OPORD_LIMITS = {
    perFaction = 2,
    galaxy = 8,
    taskForceReserve = 2,
    history = 40,
    cooldownS = 600,
    maxDepth = 4,
    minForce = 3,
    maxForce = 6,
    musterTimeoutS = 1200,
    strikeWindowS = 1800,
    maxTourS = 7200,
    -- CLAUDE (Gemini offline) build 975: a phase holds its post this long (game seconds) after its ship arrives before the
    -- next phase is dispatched (live 974: a ship already in its target sector "arrived" at once and AZURE TIDE ran RECON,
    -- STRIKE and CONSOLIDATE in 0.5 s, each order overwriting the last)
    phaseHoldS = 900,
}

function A.OpordMaxForce()
    local lim = math.floor(tonumber(A.OPORD_LIMITS and A.OPORD_LIMITS.maxForce) or 6)
    local frontMax = tonumber(A.STRAT_REINFORCE and A.STRAT_REINFORCE.maxShips)
    if frontMax and frontMax >= 1 then
        lim = math.min(lim, math.floor(frontMax))
    end
    return math.max(1, lim)
end

A.OPORD_ALLOWED_ACTIONS = {
    defensive_stance = {
        domain = "combat", minTier = 1, combat = true, stance = "defensive",
        kind = "Defence", label = "defensive screen and consolidation",
        phases = {
            { name = "SCREEN", stance = "defensive", summary = "deploy defensive picket on contested approaches" },
            { name = "HOLD", stance = "defensive", summary = "hold key stations and lanes against raids" },
            { name = "CONSOLIDATE", stance = "defensive", summary = "regroup surviving warships and sustain supply" },
        },
    },
    launch_offensive = {
        domain = "combat", minTier = 3, combat = true, stance = "aggressive",
        kind = "Offensive", label = "mustered fleet offensive", requiresTarget = true, taskForce = true,
        phases = {
            { name = "MUSTER", stance = "defensive", vis = "secret-strategic", summary = "assemble spare warships at a friendly border staging sector" },
            { name = "STRIKE", stance = "aggressive", vis = "public", summary = "cross into hostile sector and engage defending forces" },
            { name = "CONSOLIDATE", stance = "defensive", vis = "public", summary = "secure gains and release surviving borrowed hulls" },
        },
    },
    escalate_pressure = {
        domain = "combat", minTier = 3, combat = true, stance = "aggressive",
        kind = "Offensive", label = "multi-phase offensive operation", requiresTarget = true,
        phases = {
            { name = "RECON", stance = "defensive", summary = "probe forward approaches and gauge defending strength" },
            { name = "STRIKE", stance = "aggressive", summary = "commit combat element against hostile forces" },
            { name = "CONSOLIDATE", stance = "defensive", summary = "hold contested ground and withdraw damaged hulls" },
        },
    },
    ceasefire_feeler = {
        domain = "diplomatic", minTier = 2, combat = false, stance = "defensive",
        kind = "Diplomatic", label = "ceasefire overture", requiresTarget = true,
        phases = {
            { name = "PREPARE", stance = "defensive", summary = "gather war-weariness and loss ledger terms" },
            { name = "DELIVER", stance = "defensive", summary = "dispatch truce feeler through diplomatic channels" },
        },
    },
    resource_request = {
        domain = "logistics", minTier = 1, combat = false, stance = "defensive",
        kind = "Sustainment", label = "emergency fleet sustainment appeal",
        phases = {
            { name = "ASSESS", stance = "defensive", summary = "audit yard shortages and warship readiness" },
            { name = "REQUEST", stance = "defensive", summary = "issue materiel appeal to allied suppliers" },
        },
    },
    khaak_raid = {
        domain = "combat", minTier = 1, combat = true, stance = "aggressive",
        kind = "Raid", label = "hive swarm raid", family = "hive", requiresTarget = true,
        phases = {
            { name = "PROBE", stance = "aggressive", summary = "send fast raiders into target sector traffic" },
            { name = "RAID", stance = "aggressive", summary = "converge swarm elements on isolated vessels" },
        },
    },
    xenon_incursion = {
        domain = "combat", minTier = 1, combat = true, stance = "aggressive",
        kind = "Offensive", label = "machine incursion sweep", family = "machine", requiresTarget = true,
        phases = {
            { name = "PROBE", stance = "aggressive", summary = "test gate defences with forward combat units" },
            { name = "INCURSION", stance = "aggressive", summary = "push coordinated strike wave into target sector" },
        },
    },
    coalition_offensive = {
        domain = "combat", minTier = 2, combat = true, stance = "aggressive",
        kind = "Offensive", label = "coalition offensive operation", coalitionOnly = true, requiresTarget = true,
        phases = {
            { name = "MUSTERING", stance = "defensive", summary = "assemble allied pickets along staging approaches" },
            { name = "STRIKE", stance = "aggressive", summary = "launch coordinated coalition strike wave" },
            { name = "CONSOLIDATE", stance = "defensive", summary = "secure contested sectors under joint watch" },
        },
    },
    coalition_contain = {
        domain = "combat", minTier = 2, combat = true, stance = "defensive",
        kind = "Defence", label = "coalition containment screen", coalitionOnly = true, requiresTarget = true,
        phases = {
            { name = "SCREEN", stance = "defensive", summary = "establish forward barrier across member borders" },
            { name = "CONTAIN", stance = "defensive", summary = "blunt hostile advances along threatened gates" },
            { name = "CONSOLIDATE", stance = "defensive", summary = "rotate relieved warships back to member bases" },
        },
    },
}

local function clamp(v, lo, hi)
    v = tonumber(v) or 0
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

local function trim(s)
    return tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function low(s)
    return trim(s):lower()
end

local function int(v)
    return math.floor(tonumber(v) or 0)
end

local function nowS(override)
    if tonumber(override) then return tonumber(override) end
    if GetCurTime then
        local ok, t = pcall(GetCurTime)
        if ok and tonumber(t) then return tonumber(t) end
    end
    return 0
end

local function opordClock()
    if A._frameBudgetClock then
        local ok, t = pcall(A._frameBudgetClock)
        if ok and tonumber(t) then return tonumber(t) end
    end
    local okR, rt = pcall(function() return GetCurRealTime and GetCurRealTime() end)
    if okR and tonumber(rt) then return tonumber(rt) end
    return (os and os.clock and tonumber(os.clock())) or 0
end

local function facLabel(fid)
    local f = low(fid)
    if f == "" or f == "none" or f == "self" then return "the realm" end
    if type(A.FacDisplay) == "function" then
        local ok, s = pcall(A.FacDisplay, nil, f, "a neighbouring realm")
        if ok and type(s) == "string" and s ~= "" and s ~= f then return s end
    end
    if type(A.FactionName) == "function" then
        local ok, s = pcall(A.FactionName, f)
        if ok and type(s) == "string" and s ~= "" and s ~= f then return s end
    end
    return "a neighbouring realm"
end

local function behaviorKind(fid)
    if type(A.InfBehaviorKind) == "function" then
        return A.InfBehaviorKind(fid)
    end
    local f = low(fid)
    if f == "khaak" then return "hive" end
    if f == "xenon" then return "machine" end
    return "normal"
end

local function parsePipe(param)
    local out = {}
    if type(param) == "table" then
        for k, v in pairs(param) do out[tostring(k)] = v end
        return out
    end
    for pair in string.gmatch(tostring(param or ""), "([^|]+)") do
        local eq = string.find(pair, "=", 1, true)
        if eq then
            out[string.sub(pair, 1, eq - 1)] = string.sub(pair, eq + 1)
        end
    end
    return out
end

local function copyList(src)
    local out = {}
    for _, v in ipairs(src or {}) do out[#out + 1] = v end
    return out
end

-- ---------------------------------------------------------------- settings

local ensureState

function A.OpordMode()
    local m = tonumber(A.OPORD_OPS and A.OPORD_OPS.mode)
    if m == nil then return 2 end
    if m < 0 then return 0 elseif m > 2 then return 2 end
    return math.floor(m)
end

function A.OpordSetMode(v)
    local m = tonumber(v)
    if m == nil then m = 2 end
    if m < 0 then m = 0 elseif m > 2 then m = 2 end
    A.OPORD_OPS = A.OPORD_OPS or {}
    A.OPORD_OPS.mode = math.floor(m)
    if A.OPORD_OPS.mode == 0 then
        local S = ensureState()
        local ids = {}
        for opId, op in pairs(S.active or {}) do
            if op and op.taskForce == true then
                ids[#ids + 1] = opId
            end
        end
        for _, opId in ipairs(ids) do
            A.OpordCancel(opId, "mode_off")
        end
        if AddUITriggeredEvent then
            pcall(emitUi, "opord_release", { op_id = "*", reason = "mode_off" })
        end
    end
    return true
end

-- ---------------------------------------------------------------- state & GuardStore

local function newState()
    return {
        v = A.OPORD_OPS_V,
        seq = 0,
        taskSeq = 0,
        active = {},
        byTask = {},
        history = {},
        cooldowns = {},
        saveDirty = false,
        lastSavedAt = 0,
        stats = {
            started = 0,
            completed = 0,
            failed = 0,
            cancelled = 0,
            stalled = 0,
            phasesIssued = 0,
            phasesDone = 0,
            coalitionOps = 0,
            llmChoices = 0,
            fallbacks = 0,
        },
    }
end

A._opordOps = A._opordOps or newState()
if A._opordOpsLoaded == nil then A._opordOpsLoaded = (A.LoadCard == nil) end

ensureState = function()
    if type(A._opordOps) ~= "table" then A._opordOps = newState() end
    local S = A._opordOps
    S.v = A.OPORD_OPS_V
    S.seq = int(S.seq)
    S.taskSeq = int(S.taskSeq)
    S.active = type(S.active) == "table" and S.active or {}
    S.byTask = type(S.byTask) == "table" and S.byTask or {}
    S.history = type(S.history) == "table" and S.history or {}
    S.cooldowns = type(S.cooldowns) == "table" and S.cooldowns or {}
    S.saveDirty = (S.saveDirty == true)
    S.lastSavedAt = tonumber(S.lastSavedAt) or 0
    S.stats = type(S.stats) == "table" and S.stats or {}
    local defStats = newState().stats
    for k, v in pairs(defStats) do
        if S.stats[k] == nil then S.stats[k] = v end
    end
    for _, op in pairs(S.active) do
        if type(op) == "table" and int(op.schemaV) < A.OPORD_OPS_V then
            op.schemaV = A.OPORD_OPS_V
            op.taskForce = (op.taskForce == true)
            if type(op.ships) ~= "table" then op.ships = {} end
            if type(op.shipNames) ~= "table" then op.shipNames = {} end
            op.minForce = int(op.minForce)
            op.mustered = int(op.mustered)
            op.lost = int(op.lost)
            op.staging_sector = trim(op.staging_sector)
            op.staging_sm = trim(op.staging_sm)
            op.target_sm = trim(op.target_sm)
            op.objective = trim(op.objective)
            op.vis = trim(op.vis ~= "" and op.vis or (op.taskForce and "secret-strategic" or "public"))
        end
    end
    return S
end

local function clonePhase(p)
    if type(p) ~= "table" then return nil end
    return {
        idx = int(p.idx),
        name = trim(p.name),
        stance = low(p.stance ~= "" and p.stance or "defensive"),
        summary = trim(p.summary),
        exec_faction = low(p.exec_faction),
        task_id = trim(p.task_id),
        status = low(p.status ~= "" and p.status or "pending"),
        ship = trim(p.ship),
        ship_name = trim(p.ship_name),
        sector = trim(p.sector),
        dispatched_t = int(p.dispatched_t),
        activated_t = int(p.activated_t),
        completed_t = int(p.completed_t),
        reason = trim(p.reason),
        -- review #6 P1 (build 978): the hold survives a save/reload - without arrived_t a reloaded 'holding' phase never advanced
        arrived_t = int(p.arrived_t),
        hold_s = (tonumber(p.hold_s) and int(p.hold_s)) or nil,
    }
end

local function cloneOp(op)
    if type(op) ~= "table" then return nil end
    local tf = (op.taskForce == true)
    local out = {
        schemaV = A.OPORD_OPS_V,
        id = trim(op.id),
        name = trim(op.name),
        kind = trim(op.kind),
        faction = low(op.faction),
        target = low(op.target),
        action = low(op.action),
        status = low(op.status ~= "" and op.status or "active"),
        sector = trim(op.sector),
        tier = int(op.tier),
        phaseIdx = int(op.phaseIdx),
        cause_id = trim(op.cause_id),
        created_t = int(op.created_t),
        updated_t = int(op.updated_t),
        force_commitment = int(op.force_commitment),
        taskForce = tf,
        minForce = int(op.minForce),
        mustered = int(op.mustered),
        lost = int(op.lost),
        staging_sector = trim(op.staging_sector),
        staging_sm = trim(op.staging_sm),
        target_sm = trim(op.target_sm),
        objective = trim(op.objective),
        vis = trim(op.vis ~= "" and op.vis or (tf and "secret-strategic" or "public")),
        ships = copyList(op.ships),
        shipNames = copyList(op.shipNames),
        score = tonumber(op.score) or 0,
        source = trim(op.source),
        outcome_reason = trim(op.outcome_reason),
        phases = {},
        paragraphs = {},
    }
    if type(op.coalition) == "table" then
        out.coalition = {
            target = low(op.coalition.target),
            leader = low(op.coalition.leader),
            name = trim(op.coalition.name),
            members = copyList(op.coalition.members),
        }
    end
    if type(op.fiveFactors) == "table" then
        out.fiveFactors = {
            way = tonumber(op.fiveFactors.way) or 0.5,
            heaven = tonumber(op.fiveFactors.heaven) or 0.5,
            earth = tonumber(op.fiveFactors.earth) or 0.5,
            command = tonumber(op.fiveFactors.command) or 0.5,
            method = tonumber(op.fiveFactors.method) or 0.5,
            summary = trim(op.fiveFactors.summary),
            source = trim(op.fiveFactors.source),
        }
    end
    if type(op.paragraphs) == "table" then
        for k, v in pairs(op.paragraphs) do
            if type(v) == "string" then out.paragraphs[k] = v end
        end
    end
    for _, ph in ipairs(op.phases or {}) do
        local cp = clonePhase(ph)
        if cp then out.phases[#out.phases + 1] = cp end
    end
    return out
end

local function isTerminalPhaseStatus(st)
    return st == "done" or st == "failed" or st == "cancelled"
end

local function rebuildByTask(S)
    S.byTask = {}
    for opId, op in pairs(S.active) do
        local idx = math.max(1, int(op.phaseIdx))
        local ph = op.phases and op.phases[idx]
        if ph and ph.task_id ~= "" and not isTerminalPhaseStatus(ph.status) then
            S.byTask[ph.task_id] = { opId = opId, phaseIdx = idx }
        end
    end
end

local function saveStNow()
    local S = ensureState()
    if not (A.StoreCard and A.NewCard) then
        A._opordOpsSavePending = true
        return false
    end
    if not A._opordOpsLoaded and A.LoadCard then
        A._opordOpsSavePending = true
    end
    local card = A.NewCard()
    card.opV = A.OPORD_OPS_V
    card.seq = int(S.seq)
    card.taskSeq = int(S.taskSeq)
    card.active = {}
    for opId, op in pairs(S.active) do
        local cop = cloneOp(op)
        if cop then card.active[opId] = cop end
    end
    card.history = {}
    for _, op in ipairs(S.history) do
        local cop = cloneOp(op)
        if cop then card.history[#card.history + 1] = cop end
    end
    card.cooldowns = {}
    for f, t in pairs(S.cooldowns) do
        card.cooldowns[tostring(f)] = int(t)
    end
    card.stats = {}
    for k, v in pairs(S.stats) do card.stats[k] = int(v) end
    A._opordOpsSavePending = nil
    local res = A.StoreCard(TOKEN, card)
    if res ~= false and not (A._sg and A._sg.held and A._sg.held[TOKEN]) then
        S.saveDirty = false
        S.lastSavedAt = opordClock()
    end
    return res
end

local function saveSt(force)
    local S = ensureState()
    if not force and A._frameWorkPaced == true then
        if not S.saveDirty then
            S.saveDirty = true
            local t = opordClock()
            local interval = tonumber(A.OPORD_SAVE_INTERVAL_S) or 5.0
            local last = tonumber(S.lastSavedAt) or 0
            if last <= 0 or (t - last) >= interval then
                S.lastSavedAt = t
            end
        end
        return true
    end
    return saveStNow()
end

function A.OpordFlushTick(nowSec)
    local S = ensureState()
    if not S.saveDirty then return false end
    local t = tonumber(nowSec) or opordClock()
    local interval = tonumber(A.OPORD_SAVE_INTERVAL_S) or 5.0
    local last = tonumber(S.lastSavedAt) or 0
    if t >= last and (t - last) < interval then return false end
    return saveStNow() ~= false
end

function A.OpordFlushNow()
    local S = ensureState()
    if not S.saveDirty then return false end
    return saveStNow() ~= false
end

local function hydrateSt()
    if A._opordOpsHydrated or not A.LoadCard then return end
    A._opordOpsHydrated = true
    A.LoadCard(TOKEN, function(card)
        A._opordOpsLoaded = true
        local S = ensureState()
        if type(card) == "table" then
            if int(card.seq) > S.seq then S.seq = int(card.seq) end
            if int(card.taskSeq) > S.taskSeq then S.taskSeq = int(card.taskSeq) end
            if type(card.active) == "table" then
                for opId, op in pairs(card.active) do
                    if not S.active[opId] then
                        local cop = cloneOp(op)
                        if cop then S.active[opId] = cop end
                    end
                end
            end
            if type(card.history) == "table" then
                local seen = {}
                for _, op in ipairs(S.history) do seen[op.id] = true end
                local merged = {}
                for _, op in ipairs(card.history) do
                    local cop = cloneOp(op)
                    if cop and not seen[cop.id] then
                        merged[#merged + 1] = cop
                        seen[cop.id] = true
                    end
                end
                for _, op in ipairs(S.history) do merged[#merged + 1] = op end
                while #merged > A.OPORD_LIMITS.history do table.remove(merged, 1) end
                S.history = merged
            end
            if type(card.cooldowns) == "table" then
                for f, t in pairs(card.cooldowns) do
                    local cur = int(S.cooldowns[f])
                    if int(t) > cur then S.cooldowns[f] = int(t) end
                end
            end
            if type(card.stats) == "table" then
                for k, v in pairs(card.stats) do
                    if int(S.stats[k]) == 0 and int(v) > 0 then S.stats[k] = int(v) end
                end
            end
            rebuildByTask(S)
        end
        if A._opordOpsSavePending then saveStNow() end
    end)
end

function A.OpordHydrate()
    hydrateSt()
end

function A.OpordSave()
    return saveSt()
end

function A.OpordResetForTest(ready)
    A._opordOps = newState()
    A._opordOpsHydrated = false
    A._opordOpsLoaded = (ready == true) or (A.LoadCard == nil)
    A._opordOpsSavePending = nil
    A._opordVerbsRegistered = nil
    A._opordBusBound = nil
    return true
end

-- ---------------------------------------------------------------- #174 five factors & #173 coalition consumer

function A.OpordFiveFactors(fid, pic, opts)
    opts = type(opts) == "table" and opts or {}
    if type(opts.fiveFactors) == "table" then
        local ff = opts.fiveFactors
        return {
            way = clamp(ff.way or 0.5, 0, 1),
            heaven = clamp(ff.heaven or 0.5, 0, 1),
            earth = clamp(ff.earth or 0.5, 0, 1),
            command = clamp(ff.command or 0.5, 0, 1),
            method = clamp(ff.method or 0.5, 0, 1),
            summary = trim(ff.summary ~= "" and ff.summary or "Art of War five-factor read"),
            source = trim(ff.source ~= "" and ff.source or "override"),
        }
    end
    local hook = rawget(A, "ArtOfWarFiveFactors")
    if type(hook) == "function" then
        local ok, ff = pcall(hook, fid, pic, opts)
        if ok and type(ff) == "table" then
            local way = clamp(ff.way or 0.5, 0, 1)
            local heaven = clamp(ff.heaven or 0.5, 0, 1)
            local earth = clamp(ff.earth or 0.5, 0, 1)
            local command = clamp(ff.command or 0.5, 0, 1)
            local method = clamp(ff.method or 0.5, 0, 1)
            local summary = trim(ff.summary)
            if summary == "" then
                summary = string.format("Way %.2f, Heaven %.2f, Earth %.2f, Command %.2f, Method %.2f",
                    way, heaven, earth, command, method)
            end
            return {
                way = way, heaven = heaven, earth = earth, command = command, method = method,
                summary = summary, source = "art_of_war",
            }
        end
    end
    pic = type(pic) == "table" and pic or {}
    local maxHours, warLosses = 0, 0
    for _, w in ipairs(pic.wars or {}) do
        maxHours = math.max(maxHours, tonumber(w.hours) or 0)
        warLosses = warLosses + (tonumber(w.myLoss) or 0)
    end
    local stratStrain = 0
    if A._stratSt and type(A._stratSt.pressure) == "table" then
        stratStrain = clamp((tonumber(A._stratSt.pressure[fid]) or 0) / 100.0, 0, 1)
    end
    local cohesionDrain = math.max(stratStrain, clamp((warLosses + (tonumber(pic.ltot) or 0) * 0.25) / 20.0, 0, 1))
    local frontCount = 0
    for _, fr in ipairs((A._fronts and A._fronts.list) or {}) do
        if fr and (fr.a == fid or fr.b == fid) then frontCount = frontCount + 1 end
    end
    local secCount = math.max(1, tonumber(pic.sec) or 1)
    local fc = tonumber(pic.fc) or 0
    local yards = (tonumber(pic.yards) or 0) + (tonumber(pic.wharfs) or 0)
    local stations = math.max(1, tonumber(pic.stations) or 1)
    local shorts = tonumber(pic.short) or 0

    local way = clamp(1.0 - cohesionDrain * 0.70, 0.1, 1.0)
    local heaven = clamp(1.0 - (maxHours / 72.0) * 0.6, 0.2, 1.0)
    local earth = clamp(1.0 - (frontCount / secCount) * 0.5, 0.2, 1.0)
    local command = clamp((fc / 20.0), 0.2, 1.0)
    local method = clamp((yards > 0 and 0.75 or 0.35) - (shorts / stations) * 0.4, 0.1, 1.0)
    local summary = string.format(
        "Way %.2f (cohesion), Heaven %.2f (war duration), Earth %.2f (contested fronts), Command %.2f (readiness), Method %.2f (supply/yards)",
        way, heaven, earth, command, method)
    return {
        way = way, heaven = heaven, earth = earth, command = command, method = method,
        summary = summary, source = "engine_baseline",
    }
end

function A.OpordCoalitionContext(targetFac, opts)
    opts = type(opts) == "table" and opts or {}
    local target = low(targetFac)
    if type(opts.coalitionOverride) == "table" then
        local ov = opts.coalitionOverride
        local members = {}
        for _, m in ipairs(ov.members or {}) do
            local ml = low(m)
            if ml ~= "" and ml ~= target and not A.OPORD_EXCLUDED[ml] and behaviorKind(ml) == "normal" then
                members[#members + 1] = ml
            end
        end
        return {
            active = (#members >= 2 and target ~= ""),
            target = target,
            leader = low(ov.leader ~= "" and ov.leader or (members[1] or "")),
            members = members,
            alarmedCount = #members,
            maxThreat = tonumber(ov.maxThreat) or 0.5,
            name = trim(ov.name ~= "" and ov.name or "Coalition Accord"),
        }
    end
    if target == "" or target == "self" then return nil end
    if type(A.CoalitionEnabled) == "function" and not A.CoalitionEnabled(target) then
        return nil
    end
    local matFn = rawget(A, "CoalitionThreatMatrix")
    if type(matFn) ~= "function" then return nil end
    local matOpts = { target = target }
    if type(opts.coalitionOpts) == "table" then
        for k, v in pairs(opts.coalitionOpts) do matOpts[k] = v end
        if matOpts.target == nil or matOpts.target == "" then matOpts.target = target end
    end
    local ok, mat = pcall(matFn, matOpts)
    if not ok or type(mat) ~= "table" or not mat.available then return nil end
    for _, t in ipairs(mat.targets or {}) do
        if low(t.fac) == target then
            local members = {}
            local maxT = 0
            for _, r in ipairs(t.alarmedObservers or {}) do
                local obs = low(r.observer)
                if obs ~= "" and obs ~= target and not A.OPORD_EXCLUDED[obs] and behaviorKind(obs) == "normal" then
                    members[#members + 1] = obs
                    maxT = math.max(maxT, tonumber(r.threat) or 0)
                end
            end
            if #members >= 2 then
                return {
                    active = true,
                    target = target,
                    leader = members[1],
                    members = members,
                    alarmedCount = #members,
                    maxThreat = maxT,
                    name = "Coalition Accord",
                }
            end
        end
    end
    return nil
end

-- ---------------------------------------------------------------- Slice 2: real live-store pressure adapter

local function ledgerCountsFor(fid, wars)
    local myLosses = 0
    local ledger = rawget(A, "WarLedger")
    if type(ledger) == "function" and type(wars) == "table" then
        for _, w in ipairs(wars) do
            if w and w.enemy then
                local ok, wl = pcall(ledger, fid, w.enemy)
                if ok and type(wl) == "table" and tonumber(wl.myLoss) then
                    myLosses = myLosses + tonumber(wl.myLoss)
                else
                    myLosses = myLosses + (tonumber(w.myLoss) or 0)
                end
            end
        end
    elseif type(wars) == "table" then
        for _, w in ipairs(wars) do
            if w then myLosses = myLosses + (tonumber(w.myLoss) or 0) end
        end
    end
    return myLosses
end

function A.OpordPressureState(fid, opts)
    opts = type(opts) == "table" and opts or {}
    local fid = low(fid)
    local pic = (type(opts.pic) == "table" and opts.pic)
        or (A._strat and A._strat[fid])
        or {}

    local wars = type(pic.wars) == "table" and pic.wars or {}
    local sec = math.max(1, tonumber(pic.sec) or 1)
    local stations = math.max(1, tonumber(pic.stations) or 1)
    local shorts = tonumber(pic.short) or 0
    local yards = tonumber(pic.yards) or 0
    local wharfs = tonumber(pic.wharfs) or 0
    local fc = tonumber(pic.fc)
    local warCount = #wars

    local fronts = 0
    for _, fr in ipairs((A._fronts and A._fronts.list) or {}) do
        if fr and (low(fr.a) == fid or low(fr.b) == fid) then fronts = fronts + 1 end
    end
    local stratP = 0
    if A._stratSt and type(A._stratSt.pressure) == "table" then
        stratP = clamp((tonumber(A._stratSt.pressure[fid]) or 0) / 100.0, 0, 1)
    end
    local myLoss = ledgerCountsFor(fid, wars)
    local ltot = tonumber(pic.ltot) or 0

    local denomShips = math.max(10, (fc or 10) + myLoss)
    local recentLosses = clamp(math.max(myLoss, ltot * 0.25) / math.max(8, denomShips * 0.5), 0, 1)
    if stratP > 0 then recentLosses = clamp(math.max(recentLosses, stratP * 0.7), 0, 1) end

    local milPressure = clamp(math.max(warCount * 0.35 + fronts * 0.25, stratP), 0, 1)
    local econPressure = clamp(shorts / stations, 0, 1)
    local logiStress = clamp(((yards + wharfs == 0) and pic.yards ~= nil and 0.65 or 0) + (shorts / stations) * 0.5, 0, 1)
    local terrPressure = clamp(fronts / sec, 0, 1)

    local playerAlign = 0
    if tonumber(pic.relp) then
        playerAlign = clamp(tonumber(pic.relp), -1.0, 1.0)
    elseif type(pic.rels) == "table" and tonumber(pic.rels.player) then
        playerAlign = clamp(tonumber(pic.rels.player), -1.0, 1.0)
    end

    -- Allow caller state overrides only for fields explicitly supplied (additive metrics for tests / future callers).
    if type(opts.stateOverride) == "table" then
        local ov = opts.stateOverride
        if ov.military_pressure ~= nil then milPressure = clamp(ov.military_pressure, 0, 1) end
        if ov.economic_pressure ~= nil then econPressure = clamp(ov.economic_pressure, 0, 1) end
        if ov.recent_losses ~= nil then recentLosses = clamp(ov.recent_losses, 0, 1) end
        if ov.logistics_stress ~= nil then logiStress = clamp(ov.logistics_stress, 0, 1) end
        if ov.territorial_pressure ~= nil then terrPressure = clamp(ov.territorial_pressure, 0, 1) end
        if ov.player_alignment ~= nil then playerAlign = clamp(ov.player_alignment, -1, 1) end
    end

    local state = {
        military_pressure = milPressure,
        economic_pressure = econPressure,
        recent_losses = recentLosses,
        logistics_stress = logiStress,
        territorial_pressure = terrPressure,
        player_alignment = playerAlign,
    }

    -- Respect fog of war: build relationships ONLY from pic.rels / pic.wars already observed by this realm.
    local relMap = {}
    if type(pic.rels) == "table" then
        for g, r in pairs(pic.rels) do
            local gl = low(g)
            local rv = tonumber(r)
            if gl ~= "" and gl ~= fid and rv ~= nil and not A.OPORD_EXCLUDED[gl] then
                relMap[gl] = {
                    target = gl,
                    trust = rv >= 0 and clamp(rv * 100, 0, 100) or 0,
                    resentment = rv < 0 and clamp((-rv) * 100, 0, 100) or 0,
                    fear = rv <= -0.25 and clamp((-rv) * 40, 0, 100) or 0,
                    debt = 0,
                }
            end
        end
    end
    for _, w in ipairs(wars) do
        local en = low(w.enemy)
        if en ~= "" and en ~= fid and not A.OPORD_EXCLUDED[en] then
            local row = relMap[en] or { target = en, trust = 0, resentment = 30, fear = 10, debt = 0 }
            row.resentment = clamp(math.max(row.resentment, 35 + (tonumber(w.myLoss) or 0) * 5), 0, 100)
            row.fear = clamp(math.max(row.fear, (tonumber(w.theirFc) or 0) > (fc or 0) and 25 or 10), 0, 100)
            relMap[en] = row
        end
    end
    if type(opts.relationshipsOverride) == "table" then
        for _, r in ipairs(opts.relationshipsOverride) do
            if type(r) == "table" and r.target then
                relMap[low(r.target)] = {
                    target = low(r.target),
                    trust = tonumber(r.trust) or 0,
                    resentment = tonumber(r.resentment) or 0,
                    fear = tonumber(r.fear) or 0,
                    debt = tonumber(r.debt) or 0,
                }
            end
        end
    end

    local rels = {}
    for _, r in pairs(relMap) do rels[#rels + 1] = r end
    table.sort(rels, function(a, b) return a.target < b.target end)

    local ff = A.OpordFiveFactors(fid, pic, opts)
    return state, rels, ff
end

-- ---------------------------------------------------------------- Stage 1 ranking (0 LLM calls)

local function buildCooldownMap(fid, now)
    local S = ensureState()
    local cds = {}
    local t = int(now or nowS())
    local last = int(S.cooldowns[low(fid)])
    if last > 0 and (t - last) < A.OPORD_LIMITS.cooldownS then
        -- InfRankFaction keys cooldowns as "<fid>|<target>|<cls>"
        for _, cls in ipairs({ "military", "economic", "peace", "hostility", "dialogue" }) do
            cds[low(fid) .. "|self|" .. cls] = true
        end
    end
    return cds
end

function A.OpordRankForFaction(fid, opts)
    opts = type(opts) == "table" and opts or {}
    if A.OpordMode() == 0 then
        return { ok = false, reason = "operations disabled", ranked = {} }
    end
    fid = low(fid)
    if fid == "" or A.OPORD_EXCLUDED[fid] then
        return { ok = false, reason = (fid == "player" and "player faction excluded" or "excluded faction"), ranked = {} }
    end
    if type(A.InfRankFaction) ~= "function" then
        return { ok = false, reason = "InfRankFaction unavailable", ranked = {} }
    end

    local state, rels, ff = A.OpordPressureState(fid, opts)
    local tier = tonumber(opts.tier) or 3

    -- #174 doctrine weights hook (never mutates A.INF_WEIGHTS)
    local weights = nil
    local customW = opts.weights
    if customW == nil and type(rawget(A, "ArtOfWarDoctrineWeights")) == "function" then
        local ok, dw = pcall(A.ArtOfWarDoctrineWeights, fid, opts.pic)
        if ok and type(dw) == "table" then customW = dw end
    end
    if type(customW) == "table" then
        weights = {}
        for k, v in pairs(A.INF_WEIGHTS or {}) do weights[k] = v end
        for k, v in pairs(customW) do
            if weights[k] ~= nil and tonumber(v) then weights[k] = tonumber(v) end
        end
    end

    local cds = opts.cooldowns or buildCooldownMap(fid, opts.now)
    local ranked = A.InfRankFaction(fid, state, rels, tier, cds, opts.thresholds, weights)
    return {
        ok = true,
        faction = fid,
        state = state,
        relationships = rels,
        fiveFactors = ff,
        ranked = ranked,
        top = ranked[1],
    }
end

-- ---------------------------------------------------------------- Stage 3 default-deny validator

local function countActiveFor(fid)
    local S = ensureState()
    local facCount, total, nonTfCount, tfCount = 0, 0, 0, 0
    for _, op in pairs(S.active) do
        total = total + 1
        if op.faction == fid then facCount = facCount + 1 end
        if op.taskForce == true then
            tfCount = tfCount + 1
        else
            nonTfCount = nonTfCount + 1
        end
    end
    return facCount, total, nonTfCount, tfCount
end

function A.OpordCanStartTaskForce(fid)
    local mode = A.OpordMode()
    if mode <= 0 then return false, "operations disabled" end
    local f = low(fid)
    if f == "" or A.OPORD_EXCLUDED[f] then return false, "excluded faction" end
    local facN, galN = countActiveFor(f)
    local perFac = tonumber(A.OPORD_LIMITS and A.OPORD_LIMITS.perFaction) or 2
    local galCap = tonumber(A.OPORD_LIMITS and A.OPORD_LIMITS.galaxy) or 8
    if facN >= perFac then return false, "faction active operation cap" end
    if galN >= galCap then return false, "galaxy active operation cap" end
    return true, nil
end

function A.OpordValidate(spec)
    if type(spec) ~= "table" then return false, "invalid spec" end
    local mode = A.OpordMode()
    if mode == 0 then return false, "operations disabled" end

    local fid = low(spec.faction)
    if fid == "" then return false, "missing faction" end
    if A.OPORD_EXCLUDED[fid] then
        return false, (fid == "player" and "player faction excluded" or "excluded faction")
    end

    local action = low(spec.action)
    local def = A.OPORD_ALLOWED_ACTIONS[action]
    if not def then return false, "unknown action" end

    -- G3 family rule: hive / machine vs normal realms
    local kind = behaviorKind(fid)
    if kind ~= "normal" then
        if def.family ~= kind then
            return false, "action disallowed for " .. kind
        end
    elseif def.family ~= nil then
        return false, "hive/machine action disallowed for normal realm"
    end

    -- Authority tier gate
    local tier = int(spec.tier ~= nil and spec.tier or 3)
    if type(A.InfActionAllowedForTier) == "function" and action ~= "coalition_offensive" and action ~= "coalition_contain" then
        if not A.InfActionAllowedForTier(action, tier) then
            return false, "insufficient authority tier"
        end
    elseif tier < (def.minTier or 3) then
        return false, "insufficient authority tier"
    end

    -- Coalition check
    local coalition = nil
    if type(spec.coalition) == "table" then
        local target = low(spec.coalition.target ~= "" and spec.coalition.target or spec.target)
        local members, seen = {}, {}
        for _, m in ipairs(spec.coalition.members or {}) do
            local ml = low(m)
            if ml ~= "" and ml ~= target and not A.OPORD_EXCLUDED[ml] and behaviorKind(ml) == "normal" and not seen[ml] then
                seen[ml] = true
                members[#members + 1] = ml
            end
        end
        coalition = {
            target = target,
            leader = low(spec.coalition.leader ~= "" and spec.coalition.leader or fid),
            members = members,
            name = trim(spec.coalition.name ~= "" and spec.coalition.name or "Coalition Accord"),
        }
    end
    local hasCoalition = (coalition ~= nil and #coalition.members >= 2)
    if mode == 1 and not hasCoalition then
        return false, "coalitions only mode"
    end
    if def.coalitionOnly and not hasCoalition then
        return false, "coalition requires 2+ eligible members"
    end

    local target = low(spec.target ~= "" and spec.target or (coalition and coalition.target or "self"))
    if def.requiresTarget then
        if target == "" or target == "self" or target == "none" then
            return false, "target required"
        end
        if target == fid then
            return false, "cannot target self"
        end
    end

    -- Conservation & #33 parked economics guard: no invented ships or credits
    if spec.credits ~= nil or spec.treasury ~= nil or spec.spawn_ships == true then
        return false, "asset conservation violation"
    end

    local isTaskForce = (def.taskForce == true) or (spec.task_force == true)
        or (trim(spec.target_sm) ~= "" or trim(spec.staging_sm) ~= "")
    if isTaskForce and action ~= "launch_offensive" and action ~= "escalate_pressure" and action ~= "coalition_offensive" then
        isTaskForce = false
    end

    -- #190 §5.4 safe default: player-owned sectors are legal only when already at open war (<= -0.10) + active front
    local now = nowS(spec.now)
    if def.combat and target == "player" then
        local pic = (type(spec.pic) == "table" and spec.pic) or (A._strat and A._strat[fid]) or nil
        local relp = tonumber(spec.rel_player)
            or (pic and tonumber(pic.relp))
            or (pic and type(pic.rels) == "table" and tonumber(pic.rels.player))
            or nil
        if (pic and type(pic.relExcluded) == "table" and pic.relExcluded.player)
            or (pic and type(pic.relLocked) == "table" and pic.relLocked.player) then
            return false, "player diplomacy excluded"
        end
        local hasFront = (spec.has_active_front == true)
        if not hasFront and type(A.StratFront) == "function" then
            local okF, fr = pcall(A.StratFront, A._battles and A._battles.list, fid, "player", now, 24)
            if okF and fr ~= nil then hasFront = true end
        end
        if not hasFront and A._fronts and type(A._fronts.list) == "table" then
            for _, fr in ipairs(A._fronts.list) do
                if type(fr) == "table" and ((low(fr.a) == fid and low(fr.b) == "player") or (low(fr.b) == fid and low(fr.a) == "player")) then
                    hasFront = true
                    break
                end
            end
        end
        if not (relp ~= nil and relp <= -0.10 and hasFront) then
            return false, "player target requires open war and active front"
        end
        if mode == 1 then
            if not hasCoalition or (type(A.CoalitionWarsMode) == "function" and A.CoalitionWarsMode() == 0) then
                return false, "coalitions only mode"
            end
        end
    end

    local maxForce = A.OpordMaxForce()
    local minForce = isTaskForce and math.min(math.max(1, int(spec.min_force or A.OPORD_LIMITS.minForce or 3)), maxForce) or 1
    local forceCount = int(spec.force_commitment or (isTaskForce and maxForce or 1))
    if forceCount < minForce then forceCount = minForce end
    if forceCount > maxForce then forceCount = maxForce end

    -- Cooldown & cap guards
    local S = ensureState()
    if not spec.ignoreCooldown then
        local last = int(S.cooldowns[fid])
        if last > 0 and (now - last) < A.OPORD_LIMITS.cooldownS then
            return false, "faction cooldown active"
        end
    end
    local facN, galN, nonTfN = countActiveFor(fid)
    if facN >= A.OPORD_LIMITS.perFaction then
        return false, "faction active operation cap"
    end
    if galN >= A.OPORD_LIMITS.galaxy then
        return false, "galaxy active operation cap"
    end
    local nonTfCap = math.max(1, (tonumber(A.OPORD_LIMITS.galaxy) or 8) - math.max(0, tonumber(A.OPORD_LIMITS.taskForceReserve) or 0))
    if not isTaskForce and nonTfN >= nonTfCap then
        return false, "galaxy non-offensive operation cap (task-force reserve)"
    end

    return true, {
        faction = fid,
        action = action,
        def = def,
        target = target,
        sector = trim(spec.sector),
        staging_sector = trim(spec.staging_sector),
        staging_sm = trim(spec.staging_sm),
        target_sm = trim(spec.target_sm),
        objective = trim(spec.objective),
        tier = tier,
        taskForce = isTaskForce,
        minForce = minForce,
        force_commitment = forceCount,
        coalition = hasCoalition and coalition or nil,
        fiveFactors = spec.fiveFactors,
        score = tonumber(spec.score) or 0,
        cause_id = trim(spec.cause_id),
        source = trim(spec.source ~= "" and spec.source or "opord"),
        now = now,
    }
end

-- ---------------------------------------------------------------- 5-paragraph composer & MD lifecycle

local function activeTakenNames()
    local taken = {}
    local S = ensureState()
    for _, op in pairs(S.active) do
        if op.name and op.name ~= "" then taken[op.name] = true end
    end
    if type(A.OpNamesTaken) == "function" then
        for k, v in pairs(A.OpNamesTaken()) do taken[k] = v end
    end
    return taken
end

function A.OpordPlanCompose(norm, extra)
    extra = type(extra) == "table" and extra or {}
    local S = ensureState()
    S.seq = S.seq + 1
    local opId = "opord_" .. tostring(S.seq)
    local def = norm.def or A.OPORD_ALLOWED_ACTIONS[norm.action]
    local seed = opId .. ":" .. norm.faction .. ":" .. norm.action .. ":" .. tostring(norm.target)
    local codename
    if type(A.OpNameCompose) == "function" then
        codename = A.OpNameCompose(norm.faction, seed, activeTakenNames())
    else
        codename = "IRON WATCH " .. tostring(S.seq)
    end
    local kind = def.kind or (type(A.OpKind) == "function" and A.OpKind(def.label)) or "Operation"

    local ff = norm.fiveFactors or A.OpordFiveFactors(norm.faction, extra.pic)
    local situation = facLabel(norm.faction) .. " evaluates " .. def.label
    if norm.target ~= "" and norm.target ~= "self" then
        situation = situation .. " facing " .. facLabel(norm.target)
    end
    situation = situation .. ". " .. tostring(ff.summary)
    if norm.coalition then
        local mNames = {}
        for _, m in ipairs(norm.coalition.members or {}) do mNames[#mNames + 1] = facLabel(m) end
        situation = situation .. " Coalition Accord (" .. table.concat(mNames, ", ") .. ") against " .. facLabel(norm.coalition.target) .. "."
    end

    local phases = {}
    local members = norm.coalition and norm.coalition.members or nil
    for i, tpl in ipairs(def.phases or {}) do
        S.taskSeq = S.taskSeq + 1
        local execFac = norm.faction
        if members and #members > 0 then
            if i == #(def.phases) then
                execFac = norm.coalition.leader or members[1]
            else
                execFac = members[((i - 1) % #members) + 1]
            end
        end
        phases[#phases + 1] = {
            idx = i,
            name = tpl.name,
            stance = tpl.stance or def.stance or "defensive",
            summary = tpl.summary,
            exec_faction = execFac,
            task_id = opId .. "_p" .. tostring(i),
            status = "pending",
            ship = "",
            ship_name = "",
            sector = norm.sector,
            dispatched_t = 0,
            activated_t = 0,
            completed_t = 0,
            reason = "",
        }
    end

    local paragraphs = {
        situation = situation,
        mission = string.format("Conduct %s (%s) in %d phases against %s.",
            codename, def.label, #phases, facLabel(norm.target)),
        execution = string.format("Ordered phases: %d (%s).", #phases, def.stance or "defensive"),
        support = string.format("Force commitment: %d real operational warship(s) via standing fleet rosters; zero spawned ships.",
            norm.force_commitment or 1),
        command = string.format("Command authority tier %d; leader %s.",
            norm.tier or 3, facLabel(norm.coalition and norm.coalition.leader or norm.faction)),
    }

    return {
        schemaV = A.OPORD_OPS_V,
        id = opId,
        name = codename,
        kind = kind,
        faction = norm.faction,
        target = norm.target,
        action = norm.action,
        status = "active",
        sector = norm.sector,
        staging_sector = norm.staging_sector or "",
        staging_sm = norm.staging_sm or "",
        target_sm = norm.target_sm or "",
        objective = norm.objective or "",
        taskForce = norm.taskForce == true,
        minForce = int(norm.minForce or (norm.taskForce and A.OPORD_LIMITS.minForce or 1)),
        mustered = 0,
        lost = 0,
        vis = norm.taskForce and "secret-strategic" or "public",
        ships = {},
        shipNames = {},
        tier = norm.tier,
        phaseIdx = 1,
        cause_id = norm.cause_id,
        created_t = norm.now,
        updated_t = norm.now,
        force_commitment = norm.force_commitment,
        score = norm.score,
        source = norm.source,
        outcome_reason = "",
        coalition = norm.coalition,
        fiveFactors = ff,
        paragraphs = paragraphs,
        phases = phases,
    }
end

local function busEmit(typ, subtype, who, target, sec, msg, causeId, extra, vis, witnesses)
    local fn = rawget(A, "BusEmit")
    if type(fn) ~= "function" then return nil end
    local payload = {
        type = typ,
        subtype = subtype,
        who = who,
        faction = who,
        target = target,
        where = sec,
        what = msg,
        vis = vis or "public",
        witnesses = witnesses,
        act = true,
        cause_id = causeId ~= "" and causeId or nil,
        extra = extra,
    }
    local ok, ev = pcall(fn, payload)
    if ok then return ev end
    return nil
end

local function worldRecord(kind, fa, fb, msg, sec, extra)
    if type(A.AddWorldEvent) ~= "function" then return end
    local opts = {
        sec = sec,
        u = extra and extra.u or kind,
        vis = (extra and extra.vis) or "public",
    }
    if extra then
        for _, k in ipairs({ "ap", "loc", "org", "af", "bf", "tt" }) do
            if extra[k] ~= nil then opts[k] = extra[k] end
        end
    end
    A._worldEvents = A.AddWorldEvent(A._worldEvents or {}, kind, fa, fb, msg, (A.GameDay and A.GameDay()) or 0, opts)
end

local function emitUiTrigger(ctx, ctrl, payload)
    if type(ctx) == "table" and type(ctx.trigger) == "function" then
        ctx.trigger("ai_influence", ctrl, payload)
        return true
    end
    if AddUITriggeredEvent then
        local ok = emitUi(ctrl, payload)
        return ok ~= false
    end
    return false
end

local function archiveOp(S, op, status, reason, now)
    op.status = status
    op.outcome_reason = trim(reason)
    op.updated_t = int(now or nowS())
    S.active[op.id] = nil
    for _, ph in ipairs(op.phases or {}) do
        if ph.task_id ~= "" then S.byTask[ph.task_id] = nil end
    end
    S.history[#S.history + 1] = op
    while #S.history > A.OPORD_LIMITS.history do
        table.remove(S.history, 1)
    end
end

function A.OpordDispatchPhase(op, idx, ctx)
    ctx = type(ctx) == "table" and ctx or {}
    local S = ensureState()
    local ph = op and op.phases and op.phases[idx]
    if not ph then return false, "missing phase" end

    local def = A.OPORD_ALLOWED_ACTIONS[op.action] or {}
    local now = nowS(ctx.now)
    ph.status = "dispatched"
    ph.dispatched_t = int(now)
    op.phaseIdx = idx
    op.status = "active"
    op.updated_t = int(now)
    S.byTask[ph.task_id] = { opId = op.id, phaseIdx = idx }
    S.stats.phasesIssued = S.stats.phasesIssued + 1

    local execFac = low(ph.exec_faction ~= "" and ph.exec_faction or op.faction)
    if def.combat and execFac ~= "" and not A.OPORD_EXCLUDED[execFac] then
        local payload = {
            operation_id = op.id,
            task_id = ph.task_id,
            faction = execFac,
            stance = ph.stance or def.stance or "defensive",
            sector = ph.sector,
        }
        if op.taskForce == true and idx == 1 then
            payload.task_force = 1
            payload.target = op.target
            payload.target_sm = op.target_sm or ""
            payload.staging_sm = op.staging_sm or ""
            payload.staging_sector = op.staging_sector or ""
            payload.min_force = int(op.minForce or A.OPORD_LIMITS.minForce)
            payload.max_force = int(op.force_commitment or A.OpordMaxForce())
        end
        emitUiTrigger(ctx, "opord_assign", payload)
    end

    ledgerLog(string.format("act=opord_phase_dispatch op=%s phase=%d/%d phase_name=%s name=%s faction=%s target=%s cause=%s",
        op.id, idx, #(op.phases), ph.name, op.name, execFac, op.target, op.cause_id ~= "" and op.cause_id or "none"))
    if not (op.taskForce == true and idx == 1) then
        busEmit("war", "opord_phase_dispatch", execFac, op.target, ph.sector,
            facLabel(execFac) .. " dispatched phase " .. ph.name .. " of Operation " .. op.name, op.cause_id)
    end
    return true, ph
end

function A.OpordStart(spec, ctx)
    ctx = type(ctx) == "table" and ctx or {}
    local ok, norm = A.OpordValidate(spec)
    if not ok then return false, norm end

    local S = ensureState()
    local op = A.OpordPlanCompose(norm, ctx)
    S.active[op.id] = op
    S.cooldowns[norm.faction] = int(norm.now)
    S.stats.started = S.stats.started + 1
    if op.coalition then S.stats.coalitionOps = S.stats.coalitionOps + 1 end

    A.OpordDispatchPhase(op, 1, ctx)

    local def = A.OPORD_ALLOWED_ACTIONS[op.action] or {}
    ledgerLog(string.format("act=opord_launch op=%s name=%s action=%s faction=%s target=%s phases=%d coalition=%s cause=%s",
        op.id, op.name, op.action, op.faction, op.target, #(op.phases), op.coalition and "yes" or "no",
        op.cause_id ~= "" and op.cause_id or "none"))
    if op.taskForce ~= true then
        busEmit("war", "opord_launch", op.faction, op.target, op.sector,
            facLabel(op.faction) .. " opened Operation " .. op.name .. " (" .. tostring(def.label or op.kind or "operation") .. ")", op.cause_id)
        worldRecord("opord_issued", op.faction, op.target,
            facLabel(op.faction) .. " began Operation " .. op.name .. ".", op.sector, { u = "opord_launch" })
    end
    saveSt()
    return true, op
end

function A.OpordAdvance(opId, reason, ctx)
    ctx = type(ctx) == "table" and ctx or {}
    local S = ensureState()
    local op = S.active[trim(opId)]
    if not op then return false, "operation not active" end

    local idx = math.max(1, int(op.phaseIdx))
    local cur = op.phases[idx]
    local now = nowS(ctx.now)

    -- Retry a stalled phase when forces free up, rather than falsely skipping it
    if cur and cur.status == "stalled" then
        A.OpordDispatchPhase(op, idx, ctx)
        saveSt()
        return true, op
    end

    if cur then
        if cur.status ~= "done" then
            cur.status = "done"
            cur.completed_t = int(now)
            cur.reason = trim(reason ~= "" and reason or "completed")
            S.stats.phasesDone = S.stats.phasesDone + 1
        end
        if cur.task_id ~= "" then S.byTask[cur.task_id] = nil end
    end

    local nextIdx = idx + 1
    if op.phases[nextIdx] then
        A.OpordDispatchPhase(op, nextIdx, ctx)
        saveSt()
        return true, op
    end

    archiveOp(S, op, "completed", reason ~= "" and reason or "all phases completed", now)
    S.stats.completed = S.stats.completed + 1
    ledgerLog(string.format("act=opord_completed op=%s name=%s faction=%s target=%s cause=%s",
        op.id, op.name, op.faction, op.target, op.cause_id ~= "" and op.cause_id or "none"))
    busEmit("war", "opord_completed", op.faction, op.target, op.sector,
        facLabel(op.faction) .. " completed Operation " .. op.name .. ".", op.cause_id)
    worldRecord("operation_completed", op.faction, op.target,
        facLabel(op.faction) .. " completed Operation " .. op.name .. ".", op.sector, { u = "opord_completed" })
    saveSt()
    return true, op
end

function A.OpordCancel(opId, reason, ctx)
    ctx = type(ctx) == "table" and ctx or {}
    local S = ensureState()
    local op = S.active[trim(opId)]
    if not op then return false, "operation not active" end
    local now = nowS(ctx.now)
    for _, ph in ipairs(op.phases or {}) do
        if ph.status == "pending" or ph.status == "dispatched" or ph.status == "active" or ph.status == "stalled" then
            ph.status = "cancelled"
            ph.completed_t = int(now)
            ph.reason = trim(reason ~= "" and reason or "cancelled")
        end
    end
    archiveOp(S, op, "cancelled", reason ~= "" and reason or "cancelled", now)
    S.stats.cancelled = S.stats.cancelled + 1
    if op.taskForce == true then
        emitUiTrigger(ctx, "opord_release", {
            op_id = op.id,
            faction = op.faction,
            reason = op.outcome_reason,
        })
    end
    ledgerLog(string.format("act=opord_cancelled op=%s name=%s faction=%s reason=%s",
        op.id, op.name, op.faction, op.outcome_reason))
    busEmit("war", "opord_cancelled", op.faction, op.target, op.sector,
        facLabel(op.faction) .. " cancelled Operation " .. op.name .. ".", op.cause_id,
        nil, (op.vis == "secret-strategic") and "secret-strategic" or "public")
    saveSt()
    return true, op
end

local function locateByTaskOrOp(taskId, opId)
    local S = ensureState()
    local tid = trim(taskId)
    if tid ~= "" then
        local ref = S.byTask[tid]
        if ref then
            local op = S.active[ref.opId]
            if op and op.phases[ref.phaseIdx] then
                return op, ref.phaseIdx, op.phases[ref.phaseIdx]
            end
        end
        local oid = trim(opId)
        local op = oid ~= "" and S.active[oid] or nil
        if op then
            local idx = math.max(1, int(op.phaseIdx))
            local ph = op.phases[idx]
            if ph and ph.task_id == tid then
                return op, idx, ph
            end
        end
        return nil, nil, nil
    end
    local oid = trim(opId)
    local op = S.active[oid]
    if op then
        local idx = math.max(1, int(op.phaseIdx))
        return op, idx, op.phases[idx]
    end
    return nil, nil, nil
end

-- Real MD receipt: a faction warship actually received AICOpordProtect
function A.OpordOnIssued(param, ctx)
    local p = parsePipe(param)
    local op, idx, ph = locateByTaskOrOp(p.task, p.op)
    if not (op and ph) then return false, "unknown operation/task" end
    if idx ~= math.max(1, int(op.phaseIdx)) or isTerminalPhaseStatus(ph.status) then
        return false, "stale phase event"
    end
    local now = nowS(type(ctx) == "table" and ctx.now or nil)
    ph.status = "active"
    ph.ship = trim(p.ship)
    ph.ship_name = trim(p.name)
    if trim(p.sector) ~= "" then ph.sector = trim(p.sector) end
    ph.activated_t = int(now)
    op.status = "active"
    op.updated_t = int(now)
    ledgerLog(string.format("act=opord_issued op=%s phase=%d ship=%s sector=%s",
        op.id, idx, ph.ship, ph.sector))
    busEmit("war", "opord_issued", ph.exec_faction or op.faction, op.target, ph.sector,
        facLabel(ph.exec_faction or op.faction) .. " committed a warship to Operation " .. op.name .. ".", op.cause_id)
    saveSt()
    return true, op
end

-- Real MD receipt: zero operational combat ship existed or target sector missing -> phase MUST stall, never spawn or claim active
function A.OpordOnForceRequest(param, ctx)
    local p = parsePipe(param)
    local op, idx, ph = locateByTaskOrOp(p.task, p.op)
    if not (op and ph) then return false, "unknown operation/task" end
    if idx ~= math.max(1, int(op.phaseIdx)) or isTerminalPhaseStatus(ph.status) then
        return false, "stale phase event"
    end
    local S = ensureState()
    local now = nowS(type(ctx) == "table" and ctx.now or nil)
    local rsn = trim(p.reason ~= "" and p.reason or "no_ship_available")
    local execFac = low(ph.exec_faction ~= "" and ph.exec_faction or op.faction)
    local isCancelledAbort = (rsn == "diplomacy_excluded" or rsn == "not_at_war" or rsn == "invalid_parties")
    local isShortfall = (rsn == "muster_shortfall" or rsn == "no_ship_available")
    local abortStatus = isCancelledAbort and "cancelled" or "stalled"
    if isCancelledAbort then
        ph.status = "cancelled"
        ph.reason = rsn
        op.status = "cancelled"
        op.updated_t = int(now)
        S.stats.cancelled = S.stats.cancelled + 1
    else
        ph.status = "stalled"
        ph.reason = rsn
        op.status = "stalled"
        op.updated_t = int(now)
        S.stats.stalled = S.stats.stalled + 1
    end
    ledgerLog(string.format("act=opord_stalled op=%s phase=%d faction=%s reason=%s",
        op.id, idx, execFac, rsn))
    local stallText
    if rsn == "diplomacy_excluded" then
        stallText = facLabel(execFac) .. " cancelled Operation " .. op.name .. " (diplomacy excluded with " .. facLabel(op.target) .. ")."
    elseif rsn == "not_at_war" or rsn == "invalid_parties" then
        stallText = facLabel(execFac) .. " cancelled Operation " .. op.name .. " (" .. rsn:gsub("_", " ") .. ")."
    elseif rsn == "sector_not_found" or rsn == "staging_not_found" or rsn == "no_staging_sector" then
        stallText = facLabel(execFac) .. " could not resolve staging or target sector " .. tostring(ph.sector) .. " for Operation " .. op.name .. "."
    else
        stallText = facLabel(execFac) .. " lacked spare warships for Operation " .. op.name .. "."
    end
    local vis = (op.taskForce == true and idx == 1) and "secret-strategic" or "public"
    busEmit("war", "opord_stalled", execFac, op.target, ph.sector, stallText, op.cause_id,
        { reason = rsn, have = int(p.have), need = int(p.need) }, vis)
    if op.taskForce == true then
        if isShortfall and type(A.StratOnOffensiveShortfall) == "function" then
            pcall(A.StratOnOffensiveShortfall, execFac, op.target, int(p.have), int(p.need), now, rsn)
        end
        archiveOp(S, op, abortStatus, rsn, now)
    end
    saveSt()
    return true, op
end

local function isTaskForceEventStale(op)
    return not op or (op.status ~= "active" and op.status ~= "stalled")
end

local function gatherMusterWitnesses(execFac, op)
    local seen, list = {}, {}
    local function addFac(f)
        local fl = low(f)
        if fl ~= "" and fl ~= execFac and not seen[fl] then
            seen[fl] = true
            list[#list + 1] = fl
        end
    end
    local pic = A._strat and A._strat[execFac]
    for _, al in ipairs((type(pic) == "table" and type(pic.allies) == "table") and pic.allies or {}) do
        addFac(al)
    end
    for _, cm in ipairs((op and type(op.coalition) == "table" and type(op.coalition.members) == "table") and op.coalition.members or {}) do
        addFac(cm)
    end
    return list
end

local function splitCsv(raw)
    local out = {}
    for item in tostring(raw or ""):gmatch("([^,]+)") do
        local t = trim(item)
        if t ~= "" then out[#out + 1] = t end
    end
    return out
end

-- #190 S1: real MD muster receipt -> task force assembled in friendly staging sector (secret-strategic)
function A.OpordOnMuster(param, ctx)
    local p = parsePipe(param)
    local op, idx, ph = locateByTaskOrOp(p.task, p.op)
    if isTaskForceEventStale(op) or not ph then return false, "unknown/stale offensive" end
    local S = ensureState()
    local now = nowS(type(ctx) == "table" and ctx.now or nil)
    local execFac = low(p.faction ~= "" and p.faction or ph.exec_faction or op.faction)
    local ships = splitCsv(p.ships)
    local names = splitCsv(p.names)
    local count = int(p.count)
    if count <= 0 then count = #ships end

    op.taskForce = true
    op.schemaV = A.OPORD_OPS_V
    op.ships = ships
    op.shipNames = names
    op.mustered = count
    op.minForce = int(p.min) > 0 and int(p.min) or op.minForce
    if trim(p.staging) ~= "" then op.staging_sector = trim(p.staging) end
    if trim(p.staging_sm) ~= "" then op.staging_sm = trim(p.staging_sm) end
    if trim(p.sector) ~= "" then op.sector = trim(p.sector) end
    if trim(p.target_sm) ~= "" then op.target_sm = trim(p.target_sm) end
    op.vis = "secret-strategic"
    op.status = "active"
    op.phaseIdx = 1
    op.updated_t = int(now)

    ph.status = "active"
    ph.ship = table.concat(ships, ",")
    ph.ship_name = table.concat(names, ", ")
    ph.sector = op.staging_sector ~= "" and op.staging_sector or ph.sector
    ph.activated_t = int(now)

    local witnesses = gatherMusterWitnesses(execFac, op)
    local stgName = op.staging_sector ~= "" and op.staging_sector or "forward staging"
    local tgtName = op.sector ~= "" and op.sector or "the border"
    local text = facLabel(execFac) .. " massed " .. tostring(count) .. " warships at " .. stgName
        .. " targeting " .. facLabel(op.target) .. " in " .. tgtName .. "."
    ledgerLog(string.format("act=opord_muster op=%s faction=%s target=%s count=%d staging=%s sector=%s vis=secret-strategic",
        op.id, execFac, op.target, count, stgName, tgtName))
    busEmit("war", "opord_muster", execFac, op.target, stgName, text, op.cause_id,
        { op_id = op.id, count = count, staging = stgName, target_sector = tgtName }, "secret-strategic", witnesses)
    worldRecord("pact", execFac, op.target, "", stgName, {
        u = "opord_muster", vis = "secret-strategic", ap = "military",
        loc = stgName, org = execFac, af = execFac, bf = op.target, tt = text,
    })
    saveSt()
    return true, op
end

-- #190 S1: real MD gate-crossing receipt -> public STRIKE
function A.OpordOnStrike(param, ctx)
    local p = parsePipe(param)
    local op, idx, ph = locateByTaskOrOp(p.task, p.op)
    if isTaskForceEventStale(op) then return false, "unknown/stale offensive" end
    local S = ensureState()
    local now = nowS(type(ctx) == "table" and ctx.now or nil)
    local execFac = low(p.faction ~= "" and p.faction or op.faction)
    local sec = trim(p.sector ~= "" and p.sector or op.sector)
    local count = int(p.count)
    if count <= 0 then count = #(op.ships or {}) end

    if op.phases[1] and op.phases[1].status ~= "done" then
        op.phases[1].status = "done"
        op.phases[1].completed_t = int(now)
        S.stats.phasesDone = S.stats.phasesDone + 1
    end
    local strikePh = op.phases[2] or ph
    if strikePh then
        op.phaseIdx = strikePh.idx or 2
        strikePh.status = "active"
        strikePh.stance = "aggressive"
        strikePh.sector = sec
        strikePh.activated_t = int(now)
        if strikePh.task_id ~= "" then
            S.byTask[strikePh.task_id] = { opId = op.id, phaseIdx = op.phaseIdx }
        end
    end
    op.vis = "public"
    op.status = "active"
    op.sector = sec
    if trim(p.target_sm) ~= "" then op.target_sm = trim(p.target_sm) end
    if int(p.mustered) > 0 then op.mustered = int(p.mustered) end
    op.updated_t = int(now)

    local text = facLabel(execFac) .. " launched an offensive strike with " .. tostring(count)
        .. " warships into " .. sec .. " against " .. facLabel(op.target) .. "."
    ledgerLog(string.format("act=opord_strike op=%s faction=%s target=%s count=%d sector=%s vis=public",
        op.id, execFac, op.target, count, sec))
    busEmit("war", "opord_strike", execFac, op.target, sec, text, op.cause_id,
        { op_id = op.id, count = count, mustered = op.mustered }, "public")
    worldRecord("combat", execFac, op.target, text, sec, {
        u = "opord_strike", vis = "public", org = execFac, af = execFac, bf = op.target,
    })
    if type(A.StratOnOffensiveStrike) == "function" then
        pcall(A.StratOnOffensiveStrike, { fac = execFac, target = op.target, sector = sec, count = count, name = op.name }, now)
    end
    saveSt()
    return true, op
end

function A.OpordOnConsolidate(param, ctx)
    local p = parsePipe(param)
    local op = locateByTaskOrOp(p.task, p.op)
    if isTaskForceEventStale(op) then return false, "unknown/stale offensive" end
    local S = ensureState()
    local now = nowS(type(ctx) == "table" and ctx.now or nil)
    if op.phases[2] and op.phases[2].status ~= "done" then
        op.phases[2].status = "done"
        op.phases[2].completed_t = int(now)
        S.stats.phasesDone = S.stats.phasesDone + 1
    end
    local conPh = op.phases[3]
    if conPh then
        op.phaseIdx = conPh.idx or 3
        conPh.status = "active"
        conPh.activated_t = int(now)
    end
    op.updated_t = int(now)
    ledgerLog(string.format("act=opord_consolidate op=%s faction=%s target=%s count=%d sector=%s",
        op.id, op.faction, op.target, int(p.count), op.sector))
    saveSt()
    return true, op
end

function A.OpordOnReleased(param, ctx)
    local p = parsePipe(param)
    local op, idx, ph = locateByTaskOrOp(p.task, p.op)
    if not op then return false, "unknown operation" end
    local S = ensureState()
    local now = nowS(type(ctx) == "table" and ctx.now or nil)
    local why = trim(p.why ~= "" and p.why or "released")
    local lost = int(p.lost)
    local released = int(p.released)
    local brokeoff = int(p.brokeoff)
    op.lost = math.max(int(op.lost), lost)
    op.brokeoff = math.max(int(op.brokeoff), brokeoff)

    local finalStatus = "completed"
    if why == "peace" or why == "cancelled" or why == "mode_off" or why == "diplomacy_excluded"
        or (why == "order_cancelled_shortfall" and op.lost == 0) then
        finalStatus = "cancelled"
    elseif why == "below_half_strength" or why == "muster_attrition" or why == "order_cancelled_shortfall"
        or why == "strike_order_failed" or why == "strike_shortfall" then
        finalStatus = "failed"
    end
    for _, curPh in ipairs(op.phases or {}) do
        if not isTerminalPhaseStatus(curPh.status) then
            curPh.status = (finalStatus == "completed") and "done" or finalStatus
            curPh.completed_t = int(now)
            curPh.reason = why
            if curPh.status == "done" then S.stats.phasesDone = S.stats.phasesDone + 1 end
        end
    end
    archiveOp(S, op, finalStatus, why, now)
    if finalStatus == "completed" then
        S.stats.completed = S.stats.completed + 1
    elseif finalStatus == "failed" then
        S.stats.failed = S.stats.failed + 1
    else
        S.stats.cancelled = S.stats.cancelled + 1
    end
    ledgerLog(string.format("act=opord_released op=%s faction=%s target=%s status=%s released=%d lost=%d brokeoff=%d why=%s",
        op.id, op.faction, op.target, finalStatus, released, op.lost, op.brokeoff, why))
    local relText
    if why == "order_cancelled_shortfall" and op.lost == 0 then
        local stoodDown = (op.brokeoff > 0) and op.brokeoff or released
        relText = string.format("%s broke off Operation %s (%d ship%s stood down, no losses).",
            facLabel(op.faction), op.name, stoodDown, stoodDown == 1 and "" or "s")
    elseif finalStatus == "cancelled" then
        relText = facLabel(op.faction) .. " stood down Operation " .. op.name .. " (" .. why:gsub("_", " ") .. ")."
    else
        relText = facLabel(op.faction) .. " concluded Operation " .. op.name .. " (" .. why:gsub("_", " ") .. ")."
    end
    busEmit("war", "opord_released", op.faction, op.target, op.sector, relText, op.cause_id,
        { op_id = op.id, why = why, released = released, lost = op.lost, brokeoff = op.brokeoff },
        op.vis == "secret-strategic" and "secret-strategic" or "public")
    if op.vis ~= "secret-strategic" then
        local worldKind = (finalStatus == "failed") and "operation_failed"
            or ((finalStatus == "cancelled") and "operation_cancelled" or "operation_completed")
        worldRecord(worldKind, op.faction, op.target, relText, op.sector, { u = "opord_released" })
    end
    if type(A.StratOnOffensiveReleased) == "function" then
        pcall(A.StratOnOffensiveReleased, { fac = op.faction, target = op.target, why = why, lost = op.lost, released = released, brokeoff = op.brokeoff, mustered = op.mustered }, now)
    end
    saveSt()
    return true, op
end

function A.OpordOnPeace(facA, facB, nowOverride)
    local a, b = low(facA), low(facB)
    if a == "" or b == "" then return 0 end
    local S = ensureState()
    local ids = {}
    for opId, op in pairs(S.active or {}) do
        if (op.faction == a and op.target == b) or (op.faction == b and op.target == a) then
            ids[#ids + 1] = opId
        end
    end
    for _, opId in ipairs(ids) do
        A.OpordCancel(opId, "peace", { now = nowOverride })
    end
    return #ids
end

-- Real MD / aiscript receipt: order.aic.opord.protectposition -> AIChat.opord_order_event
function A.OpordOnOrderEvent(param, ctx)
    local p = parsePipe(param)
    local evKind = low(p.event)
    local op, idx, ph = locateByTaskOrOp(p.lease or p.task, p.op)
    if not (op and ph) then return false, "unknown lease" end
    if idx ~= math.max(1, int(op.phaseIdx)) or isTerminalPhaseStatus(ph.status) then
        return false, "stale phase event"
    end
    if evKind == "arrived" then
        if ph.status == "stalled" then return false, "phase stalled" end
        -- build 975: arriving starts the hold; A.OpordTick advances once the phase has held its post
        if int(ph.arrived_t) > 0 then return false, "already holding" end
        local now = nowS(type(ctx) == "table" and ctx.now or nil)
        ph.arrived_t = int(now)
        ph.status = "holding"
        op.updated_t = int(now)
        ledgerLog(string.format("act=opord_holding op=%s phase=%d ship=%s sector=%s hold=%ds",
            op.id, idx, tostring(ph.ship), tostring(ph.sector), int(ph.hold_s or A.OPORD_LIMITS.phaseHoldS)))
        saveSt()
        return true, op
    elseif evKind == "interrupted" or evKind == "failed" then
        local S = ensureState()
        local now = nowS(type(ctx) == "table" and ctx.now or nil)
        local rsn = trim(p.reason ~= "" and p.reason or evKind)
        ph.status = "failed"
        ph.completed_t = int(now)
        ph.reason = rsn
        archiveOp(S, op, "failed", rsn, now)
        S.stats.failed = S.stats.failed + 1
        ledgerLog(string.format("act=opord_failed op=%s phase=%d faction=%s reason=%s",
            op.id, idx, op.faction, rsn))
        busEmit("war", "opord_failed", op.faction, op.target, ph.sector,
            facLabel(op.faction) .. " aborted Operation " .. op.name .. ".", op.cause_id)
        worldRecord("operation_failed", op.faction, op.target,
            facLabel(op.faction) .. " broke off Operation " .. op.name .. ".", ph.sector, { u = "opord_failed" })
        saveSt()
        return true, op
    end
    return false, "unhandled order event"
end

-- build 975: a phase whose ship arrived advances once it has held its post (A.OPORD_LIMITS.phaseHoldS, or the phase's hold_s)
function A.OpordTick(nowOverride)
    local S = ensureState()
    local now = nowS(nowOverride)
    local due = {}
    for id, op in pairs(S.active or {}) do
        local idx = math.max(1, int(op.phaseIdx))
        local ph = op.phases and op.phases[idx]
        if ph and ph.status == "holding" and int(ph.arrived_t) <= 0 then ph.arrived_t = int(now) end   -- saved by 975-977 without it
        if ph and ph.status == "holding" and int(ph.arrived_t) > 0
            and (now - int(ph.arrived_t)) >= int(ph.hold_s or A.OPORD_LIMITS.phaseHoldS) then
            due[#due + 1] = { id = id, idx = idx }
        end
    end
    for _, d in ipairs(due) do A.OpordAdvance(d.id, "phase_" .. tostring(d.idx) .. "_held", { now = now }) end
    return #due
end

-- ---------------------------------------------------------------- Hostile-event trigger & Stage-2 LLM/fallback

local function pickTopMenu(ranked, maxItems)
    local menu = {}
    for _, cand in ipairs(ranked or {}) do
        if cand.action and A.OPORD_ALLOWED_ACTIONS[cand.action] then
            menu[#menu + 1] = cand
            if #menu >= (maxItems or 3) then break end
        end
    end
    return menu
end

local function buildStage2Prompt(fid, ff, menu, coalition)
    local lines = {
        "OPORD STAGE-2 DECISION for " .. facLabel(fid) .. ".",
        "SITUATION (five factors): " .. tostring(ff and ff.summary or ""),
    }
    if coalition then
        lines[#lines + 1] = "Coalition available against " .. facLabel(coalition.target) .. " (" .. tostring(#coalition.members) .. " members)."
    end
    lines[#lines + 1] = "Choose ONE action ID from the legal list below. Reply with JSON {\"action\":\"<id>\",\"reason\":\"<brief>\"}:"
    for i, c in ipairs(menu) do
        lines[#lines + 1] = string.format("%d. %s target=%s score=%.2f", i, c.action, tostring(c.target or "self"), tonumber(c.score) or 0)
    end
    return table.concat(lines, "\n")
end

local function parseStage2Choice(raw, menu)
    local validSet = {}
    for _, c in ipairs(menu) do validSet[c.action] = true end
    local obj = type(A.DecodeJsonLoose) == "function" and A.DecodeJsonLoose(raw) or nil
    local candidate = type(obj) == "table" and obj.action or raw
    local chosen = nil
    if type(A.NormalizeChoice) == "function" then
        chosen = A.NormalizeChoice(candidate, validSet)
    elseif validSet[low(candidate)] then
        chosen = low(candidate)
    end
    if not chosen then return nil end
    for _, c in ipairs(menu) do
        if c.action == chosen then return c end
    end
    return nil
end

function A.OpordOnHostileEvent(ev, ctx)
    ctx = type(ctx) == "table" and ctx or {}
    if A.OpordMode() == 0 then return false, "operations disabled" end
    if type(ev) ~= "table" then return false, "invalid event" end

    local sub = low(ev.subtype)
    local isStrike = (sub == "opord_strike")
    local isMuster = (sub == "opord_muster")
    if sub:sub(1, 6) == "opord_" and not isStrike and not isMuster then
        return false, "self-event ignored"
    end
    local depth = int(ev.chain_depth)
    if depth >= A.OPORD_LIMITS.maxDepth then return false, "max chain depth reached" end

    local fid = low(ctx.faction or ev.defender or ev.target or ev.faction)
    local aggressor = low(ctx.target or ((fid == low(ev.target)) and (ev.who or ev.faction) or ev.target))
    if fid == "" or A.OPORD_EXCLUDED[fid] then
        return false, (fid == "player" and "player faction excluded" or "excluded faction")
    end
    if (isStrike or isMuster) and fid == low(ev.who or ev.faction) then
        return false, "self-event ignored"
    end
    if isMuster then
        local known = (ctx.secretHolder == true)
        if not known and type(A.BusPerceivedBy) == "function" then
            local okP, resP = pcall(A.BusPerceivedBy, ev, { id = fid, faction = fid, secretHolder = (ctx.secretHolder == true) })
            if okP and resP == true then known = true end
        elseif not known and type(ev.witnesses) == "table" then
            for _, w in ipairs(ev.witnesses) do
                if low(w) == fid then known = true; break end
            end
        end
        if not known then
            return false, "secret event unobserved"
        end
    end

    local function launchPick(pick, usedFallback, rankedRes, coalition)
        if not pick then return false, "no candidate" end
        local S = ensureState()
        if usedFallback then S.stats.fallbacks = S.stats.fallbacks + 1 end
        return A.OpordStart({
            faction = fid,
            action = pick.action,
            target = (pick.target and pick.target ~= "" and pick.target) or aggressor or "self",
            sector = ev.where or ev.sector or ctx.sector or "",
            tier = ctx.tier or 3,
            force_commitment = ctx.force_commitment or 1,
            coalition = pick.coalition or coalition,
            fiveFactors = rankedRes.fiveFactors,
            score = pick.score,
            cause_id = ev.id or ctx.cause_id or "",
            source = usedFallback and "hostile_event_fallback" or "hostile_event",
            now = ctx.now,
            ignoreCooldown = ctx.ignoreCooldown,
        }, ctx)
    end

    local function runRankAndLaunch(coalition)
        local rankedRes = A.OpordRankForFaction(fid, ctx)
        if not rankedRes.ok then return false, rankedRes.reason end

        local menu = pickTopMenu(rankedRes.ranked, 3)
        -- CLAUDE (Gemini offline) #175 review P1 (build 972): a coalition operation needs a real coalition wave (#173 S1+S2), not just
        -- two alarmed realms; an OFFENSIVE needs the coalition war gate (WORDS ONLY, entente formed, ratified) - otherwise contain
        local coalitionOk, offenseOk = false, false
        if coalition and behaviorKind(fid) == "normal" then
            if type(ctx.coalitionOverride) == "table" then
                coalitionOk = true
                offenseOk = not (type(A.CoalitionWarsMode) == "function" and A.CoalitionWarsMode() == 0)
            else
                local wave = type(A.CoalitionActive) == "function" and A.CoalitionActive(coalition.target) or nil
                coalitionOk = type(wave) == "table" and int(wave.phase) >= 1 and int(wave.phase) <= 5
                offenseOk = coalitionOk and type(A.CoalitionWaveCanEscalateToWar) == "function"
                    and (A.CoalitionWaveCanEscalateToWar(coalition.target)) == true
            end
        end
        if coalitionOk then
            local wantOffense = (aggressor ~= "" and rankedRes.state.military_pressure >= 0.4)
            local cAction = (wantOffense and offenseOk) and "coalition_offensive" or "coalition_contain"
            table.insert(menu, 1, {
                action = cAction,
                target = coalition.target,
                score = (menu[1] and menu[1].score or 0.5) + 0.15,
                coalition = coalition,
            })
        end
        if #menu == 0 then return false, "no legal operation candidate" end

        if ctx.useLlm == true and type(A.SendDirect) == "function" then
            local prompt = buildStage2Prompt(fid, rankedRes.fiveFactors, menu, coalition)
            local msgs = {
                { role = "system", content = "You select one legal faction operation from the supplied menu and reply with compact JSON." },
                { role = "user", content = prompt },
            }
            local sent = A.SendDirect(msgs, { cat = "councils", bg = true, max_tokens = 250, _opord = true }, function(ok, reply, _usage, err)
                if A.LlmHeld and A.LlmHeld(err) then
                    log("AIC OPORD HELD faction=" .. fid .. " err=" .. tostring(err))
                    return
                end
                local S = ensureState()
                local picked = (ok and reply) and parseStage2Choice(reply, menu) or nil
                if picked then
                    S.stats.llmChoices = S.stats.llmChoices + 1
                    launchPick(picked, false, rankedRes, coalition)
                else
                    launchPick(menu[1], true, rankedRes, coalition)
                end
            end)
            return true, sent
        end

        if A._frameWorkPaced == true and type(A.FrameWorkEnqueue) == "function" and ctx.sync ~= true then
            local pick = menu[1]
            A.FrameWorkEnqueue("opord:launch", function()
                launchPick(pick, false, rankedRes, coalition)
            end)
            return true, "queued"
        end

        return launchPick(menu[1], false, rankedRes, coalition)
    end

    if A._frameWorkPaced == true and type(A.FrameWorkEnqueue) == "function" and ctx.sync ~= true then
        A.FrameWorkEnqueue("opord:coalition", function()
            local coalition = A.OpordCoalitionContext(aggressor, ctx)
            A.FrameWorkEnqueue("opord:rank", function()
                runRankAndLaunch(coalition)
            end)
        end)
        return true, "queued"
    end

    local coalition = A.OpordCoalitionContext(aggressor, ctx)
    return runRankAndLaunch(coalition)
end

-- ---------------------------------------------------------------- E3 Shared Verbs & E2 Event Bus Hooks

function A.OpordRegisterVerbs()
    local reg = rawget(A, "VerbRegister")
    if type(reg) ~= "function" then return false end
    local ok1 = pcall(reg, {
        id = "opord_launch",
        domain = "orders",
        label = "launch multi-step military operation",
        desc = "Launch a 5-paragraph multi-phase OPORD through the faction command chain.",
        positions = { "faction_leader", "council", "governor" },
        cost = { type = "none" },
        effect = "dispatches Phase 1 OPORD to a real operational faction warship via opord_assign",
        emits = { type = "war", subtype = "opord_launch", vis = "public" },
        source = "aic_opord_ops",
        replace = true,
        requires = function(agent, _target, params)
            if A.OpordMode() == 0 then return false, "operations disabled" end
            local fid = low((params and params.faction) or (agent and agent.faction))
            if fid == "" or A.OPORD_EXCLUDED[fid] then return false, "excluded faction" end
            return true
        end,
        execute = function(agent, target, params, ctx)
            local p = type(params) == "table" and params or {}
            local c = type(ctx) == "table" and ctx or {}
            local fid = low(p.faction or (agent and agent.faction))
            local tgt = low(p.target or target)
            return A.OpordStart({
                faction = fid,
                action = p.action or "defensive_stance",
                target = tgt ~= "" and tgt or "self",
                sector = p.sector or c.sector or (agent and agent.sector) or "",
                tier = (agent and agent.tier) or p.tier or 3,
                force_commitment = p.force_commitment or 1,
                coalition = p.coalition,
                cause_id = p.cause_id or c.cause_id or "",
                source = "verb_opord_launch",
                now = c.now,
                ignoreCooldown = p.ignoreCooldown,
            }, c)
        end,
    })
    local ok2 = pcall(reg, {
        id = "opord_advance",
        domain = "orders",
        label = "advance active operation phase",
        desc = "Advance an active or stalled OPORD to its next phase.",
        positions = { "faction_leader", "council", "governor", "fleet_commander" },
        cost = { type = "none" },
        effect = "advances active operation or retries stalled phase dispatch",
        emits = { type = "war", subtype = "opord_phase_dispatch", vis = "public" },
        source = "aic_opord_ops",
        replace = true,
        requires = function(_agent, target, params)
            if A.OpordMode() == 0 then return false, "operations disabled" end
            local opId = trim((params and params.op_id) or target)
            local S = ensureState()
            if opId == "" or not S.active[opId] then return false, "operation not active" end
            return true
        end,
        execute = function(_agent, target, params, ctx)
            local opId = trim((params and params.op_id) or target)
            return A.OpordAdvance(opId, params and params.reason or "verb_advance", ctx)
        end,
    })
    local ok3 = pcall(reg, {
        id = "opord_cancel",
        domain = "orders",
        label = "cancel active operation",
        desc = "Stand down remaining phases of an active OPORD cleanly.",
        positions = { "faction_leader", "council", "governor" },
        cost = { type = "none" },
        effect = "cancels pending phases and archives the operation",
        emits = { type = "war", subtype = "opord_cancelled", vis = "public" },
        source = "aic_opord_ops",
        replace = true,
        requires = function(_agent, target, params)
            local opId = trim((params and params.op_id) or target)
            local S = ensureState()
            if opId == "" or not S.active[opId] then return false, "operation not active" end
            return true
        end,
        execute = function(_agent, target, params, ctx)
            local opId = trim((params and params.op_id) or target)
            return A.OpordCancel(opId, params and params.reason or "verb_cancel", ctx)
        end,
    })
    if ok1 and ok2 and ok3 then
        A._opordVerbsRegistered = true
        return true
    end
    return false
end

function A.OpordBindBus()
    local sub = rawget(A, "BusSubscribe")
    if type(sub) ~= "function" then return false end
    local ok = pcall(sub, TOKEN, { types = { "combat", "war" } }, function(ev)
        if type(ev) ~= "table" then return end
        local subEv = low(ev.subtype)
        if subEv:sub(1, 6) == "opord_" and subEv ~= "opord_strike" and subEv ~= "opord_muster" then return end
        A.OpordOnHostileEvent(ev)
    end)
    if ok then A._opordBusBound = true end
    return ok
end

-- ---------------------------------------------------------------- Read-only inspection getters

function A.OpordActive(fid)
    local S = ensureState()
    local f = fid and low(fid) or nil
    local out = {}
    for _, op in pairs(S.active) do
        if not f or f == "" or op.faction == f then
            out[#out + 1] = cloneOp(op)
        end
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end

function A.OpordGet(opId)
    local S = ensureState()
    local id = trim(opId)
    if S.active[id] then return cloneOp(S.active[id]) end
    for _, op in ipairs(S.history) do
        if op.id == id then return cloneOp(op) end
    end
    return nil
end

function A.OpordHistory(limit)
    local S = ensureState()
    local n = math.min(#S.history, int(limit or A.OPORD_LIMITS.history))
    local out = {}
    for i = #S.history - n + 1, #S.history do
        if i >= 1 then out[#out + 1] = cloneOp(S.history[i]) end
    end
    return out
end

function A.OpordStats()
    local S = ensureState()
    local activeN = 0
    for _ in pairs(S.active) do activeN = activeN + 1 end
    local copy = { activeCount = activeN, historyCount = #S.history }
    for k, v in pairs(S.stats) do copy[k] = v end
    return copy
end

function A.OpordBriefingBlock(fid)
    local ops = A.OpordActive(fid)
    if #ops == 0 then return "" end
    local lines = { "Active realm operations:" }
    for _, op in ipairs(ops) do
        local ph = op.phases[op.phaseIdx] or {}
        lines[#lines + 1] = string.format("- Operation %s (%s): phase %d/%d %s [%s]",
            op.name, op.action, op.phaseIdx, #(op.phases), tostring(ph.name or "?"), tostring(op.status))
    end
    return table.concat(lines, "\n")
end

-- ---------------------------------------------------------------- Boot & Event Wiring

if A.GuardStore then
    A.GuardStore(TOKEN, saveStNow, hydrateSt)
end

if RegisterEvent then
    RegisterEvent("AIChat.opord_issued", function(_, p) A.OpordOnIssued(p) end)
    RegisterEvent("AIChat.opord_muster", function(_, p) A.OpordOnMuster(p) end)
    RegisterEvent("AIChat.opord_strike", function(_, p) A.OpordOnStrike(p) end)
    RegisterEvent("AIChat.opord_consolidate", function(_, p) A.OpordOnConsolidate(p) end)
    RegisterEvent("AIChat.opord_released", function(_, p) A.OpordOnReleased(p) end)
    RegisterEvent("AIChat.opord_force_request", function(_, p) A.OpordOnForceRequest(p) end)
    RegisterEvent("AIChat.opord_order_event", function(_, p) A.OpordOnOrderEvent(p) end)
    RegisterEvent("AIChat.poll", function()
        if not A._opordVerbsRegistered and rawget(A, "VerbRegister") then
            A.OpordRegisterVerbs()
        end
        if not A._opordBusBound and rawget(A, "BusSubscribe") then
            A.OpordBindBus()
        end
        local t = nowS()
        if t - (A._opordTickT or 0) >= 10 or t < (A._opordTickT or 0) then   -- build 975: phase holds, every 10 s of game time
            A._opordTickT = t
            pcall(A.OpordTick, t)
        end
    end)
    RegisterEvent("AIChat.game_saved", function() pcall(A.OpordFlushNow) end)
    RegisterEvent("AIChat.mod_reset", function()
        A._opordOps = newState()
        A._opordOpsHydrated = false
        A._opordOpsLoaded = (A.LoadCard == nil)
        A._opordOpsSavePending = nil
    end)
end

A.OpordRegisterVerbs()
A.OpordBindBus()

log("aic_opord_ops.lua loaded")
