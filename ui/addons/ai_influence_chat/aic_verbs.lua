-- SPEC-EMERGENCE-1 Slice E3 (#175): Shared Verb Registry.
-- Single shared action vocabulary across orders, payments, diplomacy,
-- appointments, sabotage and rumours:
--   verb -> who may use it (position) -> what it costs -> engine execution -> E2 BusEmit + AIC LEDGER.
-- Only actor tiers (agents with command or office) act; flavor NPCs talk/remember but never act.
-- Passive holding requires an explicit reason and never counts as an executed action.

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(m)
    if DebugError then DebugError("[AICHAT][VERBS] " .. tostring(m)) end
end

local function trim(s)
    return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function low(s)
    return trim(s):lower()
end

local function cleanName(v)
    return trim(v):gsub("[%c|]", " ")
end

local function gameNow()
    if GetCurTime then
        local ok, v = pcall(GetCurTime)
        if ok and tonumber(v) then return math.floor(tonumber(v)) end
    end
    return 0
end

local function copyShallow(t)
    if type(t) ~= "table" then return t end
    local out = {}
    for k, v in pairs(t) do
        if type(v) == "table" then
            local sub = {}
            for sk, sv in pairs(v) do sub[sk] = sv end
            out[k] = sub
        else
            out[k] = v
        end
    end
    return out
end

-- Canonical actor positions (7) vs flavor-only roles (Ken 2026-11-29 command ruling).
A.VERB_POSITIONS = {
    captain = true,
    officer = true,
    manager = true,
    governor = true,
    leader = true,
    envoy = true,
    spy = true,
}

A.VERB_DOMAINS = {
    orders = true,
    payments = true,
    diplomacy = true,
    appointments = true,
    sabotage = true,
    rumours = true,
    council = true,   -- CLAUDE (Gemini offline) build 988: a realm council calling itself into session (council_session)
}

A.VERB_FLAVOR_ROLES = {
    service_crew = true,
    crew = true,
    marine = true,
    civilian = true,
    passenger = true,
    unknown_post = true,
}

A.VERB_BUS_TYPES = {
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

A.VERB_BUS_VIS = {
    public = true,
    faction = true,
    secret = true,
    ["local"] = true,
}

A.VERB_LEDGER_CAP = 200

local function newState()
    return {
        byId = {},
        order = {},
        ledger = {},
        seq = 0,
        stats = {
            registered = 0,
            executed = 0,
            pending = 0,
            held = 0,
            refused = 0,
            by_verb = {},
            by_domain = {},
        },
    }
end

A._verbs = A._verbs or newState()
if not A._verbs.stats then A._verbs.stats = newState().stats end
if not A._verbs.byId then A._verbs.byId = {} end
if not A._verbs.order then A._verbs.order = {} end
if not A._verbs.ledger then A._verbs.ledger = {} end

local function sortedKeys(setTbl)
    local out = {}
    for k, v in pairs(setTbl or {}) do
        if v then out[#out + 1] = k end
    end
    table.sort(out)
    return out
end

-- Determine whether an agent is an actor (commands a ship/station or holds an office/spying mandate)
-- or a flavor NPC (no command -> talks/remembers only, never executes verbs).
function A.VerbActorTier(agent)
    if type(agent) ~= "table" then
        return "flavor", {}, "missing agent"
    end
    if agent.isFlavor == true or agent.isPassenger == true then
        return "flavor", {}, "flavor NPC (no command)"
    end

    local pos = {}
    local rawRole = low(agent.role)
    local fac = trim(agent.fac or agent.faction or "")
    local roleKey = ""
    if type(rawget(A, "RoleAuthority")) == "function" and rawRole ~= "" then
        local ok, _, k = pcall(A.RoleAuthority, agent.role, fac ~= "" and fac or nil)
        if ok and type(k) == "string" then roleKey = k end
    end

    local cp = low(agent.controlpost)
    local hasShip = trim(agent.shipId or agent.cmdid or agent.ship or "") ~= ""
    local explicitlyCommandless = (agent.hasCommand == false)
    local hasCmd = (not explicitlyCommandless) and (agent.hasCommand == true or cp == "aipilot")

    if agent.positions and type(agent.positions) == "table" then
        for _, p in ipairs(agent.positions) do
            if A.VERB_POSITIONS[low(p)] then pos[low(p)] = true end
        end
        for k, v in pairs(agent.positions) do
            if type(k) == "string" and v == true and A.VERB_POSITIONS[low(k)] then pos[low(k)] = true end
        end
    end

    if roleKey == "head_of_state" or roleKey == "high_command" or rawRole == "council" or rawRole == "leader" or agent.isCouncil == true or agent.isLeader == true then
        pos.leader = true
    end
    if roleKey == "faction_representative" or rawRole == "envoy" or agent.isEnvoy == true then
        pos.envoy = true
    end
    if rawRole == "governor" or agent.isGovernor == true then
        pos.governor = true
    end
    if roleKey == "manager" or cp == "manager" or agent.isManager == true or rawRole == "manager" then
        pos.manager = true
    end
    if rawRole == "spy" or rawRole == "agent" or agent.isSpy == true then
        pos.spy = true
    end
    if rawRole == "officer" or agent.isOfficer == true then
        pos.officer = true
        if hasShip or agent.hasCommand == true or cp == "aipilot" then
            pos.captain = true
        end
    end
    if roleKey == "captain" or rawRole == "captain" or rawRole == "pilot" or hasCmd then
        pos.captain = true
    end
    -- Ken 2026-11-29 command ruling: civilian/trader/police pilots in command of a ship are actors.
    if hasShip and not explicitlyCommandless
        and roleKey ~= "service_crew" and roleKey ~= "marine" and roleKey ~= "unknown_post"
        and rawRole ~= "service crew" and rawRole ~= "marine" and rawRole ~= "passenger" then
        pos.captain = true
    end

    local list = sortedKeys(pos)
    if #list > 0 then
        return "actor", pos, table.concat(list, ",")
    end
    if A.VERB_FLAVOR_ROLES[roleKey] or A.VERB_FLAVOR_ROLES[rawRole] or rawRole == "" then
        return "flavor", {}, "flavor NPC (no command)"
    end
    return "flavor", {}, "no actor position"
end

local function normalizePositions(raw)
    if type(raw) ~= "table" then return nil, "positions must be a table" end
    local set = {}
    local list = {}
    for k, v in pairs(raw) do
        local name
        if type(k) == "number" and type(v) == "string" then
            name = low(v)
        elseif type(k) == "string" and v == true then
            name = low(k)
        end
        if name then
            if not A.VERB_POSITIONS[name] then
                return nil, "unknown position: " .. tostring(name)
            end
            if not set[name] then
                set[name] = true
                list[#list + 1] = name
            end
        end
    end
    if #list == 0 then return nil, "at least one position required" end
    table.sort(list)
    return { set = set, list = list }, nil
end

local function normalizeCostSpec(cost)
    if cost == nil then
        return { credits = 0, cooldown_s = 0, gov_cat = "", dice = false, summary = "free" }
    end
    if type(cost) == "function" then return cost end
    if type(cost) ~= "table" then return nil, "cost must be a table or function" end
    return {
        credits = math.max(0, math.floor(tonumber(cost.credits) or 0)),
        cooldown_s = math.max(0, math.floor(tonumber(cost.cooldown_s) or 0)),
        gov_cat = cleanName(cost.gov_cat),
        dice = (cost.dice == true),
        summary = trim(cost.summary or ""),
    }
end

local function evalCost(costSpec, agent, target, params, ctx)
    local c = costSpec
    if type(costSpec) == "function" then
        local ok, res = pcall(costSpec, agent, target, params, ctx)
        if not ok or type(res) ~= "table" then
            return { credits = 0, cooldown_s = 0, gov_cat = "", dice = false, summary = "varies" }
        end
        c = res
    end
    local credits = math.max(0, math.floor(tonumber(c.credits) or 0))
    local cooldown = math.max(0, math.floor(tonumber(c.cooldown_s) or 0))
    local gov_cat = trim(c.gov_cat or "")
    local dice = (c.dice == true)
    local summary = trim(c.summary or "")
    if summary == "" then
        local parts = {}
        if credits > 0 then parts[#parts + 1] = tostring(credits) .. " Cr" end
        if cooldown > 0 then parts[#parts + 1] = tostring(cooldown) .. "s cooldown" end
        if dice then parts[#parts + 1] = "dice roll" end
        if gov_cat ~= "" then parts[#parts + 1] = "governor " .. gov_cat end
        summary = (#parts > 0) and table.concat(parts, ", ") or "none"
    end
    return { credits = credits, cooldown_s = cooldown, gov_cat = gov_cat, dice = dice, summary = summary }
end

-- Register a shared verb: id, domain, label, positions, cost, effect, emits, execute, [requires], [passive], [source].
function A.VerbRegister(def)
    if type(def) ~= "table" then return false, "invalid verb definition" end
    local id = low(def.id)
    if id == "" or not id:match("^[a-z][a-z0-9_]*$") then
        return false, "invalid verb id"
    end
    local domain = low(def.domain)
    if not A.VERB_DOMAINS[domain] then
        return false, "invalid domain"
    end
    local label = trim(def.label)
    if label == "" then return false, "missing label" end

    local posInfo, posErr = normalizePositions(def.positions)
    if not posInfo then return false, posErr end

    local costSpec, costErr = normalizeCostSpec(def.cost)
    if not costSpec then return false, costErr end

    local effect = trim(def.effect)
    if effect == "" then return false, "missing effect" end

    if type(def.emits) ~= "table" then return false, "missing emits spec" end
    local etype = low(def.emits.type)
    local evis = low(def.emits.vis or "public")
    if not A.VERB_BUS_TYPES[etype] then return false, "invalid emits.type" end
    if not A.VERB_BUS_VIS[evis] then return false, "invalid emits.vis" end

    if type(def.execute) ~= "function" then return false, "missing execute function" end
    if def.requires ~= nil and type(def.requires) ~= "function" then
        return false, "requires must be a function"
    end

    local V = A._verbs
    local existed = (V.byId[id] ~= nil)
    if existed and def.replace ~= true then
        return false, "duplicate verb: " .. id
    end

    local entry = {
        id = id,
        domain = domain,
        label = label,
        desc = trim(def.desc or label),
        positions = posInfo.set,
        positionsList = posInfo.list,
        cost = costSpec,
        effect = effect,
        emits = {
            type = etype,
            subtype = low(def.emits.subtype ~= nil and def.emits.subtype or id),
            vis = evis,
        },
        passive = (def.passive == true),
        source = trim(def.source or "aic_verbs"),
        requires = def.requires,
        execute = def.execute,
    }
    V.byId[id] = entry
    if not existed then
        V.order[#V.order + 1] = id
        V.stats.registered = V.stats.registered + 1
    end
    return true
end

function A.VerbUnregister(id)
    id = low(id)
    local V = A._verbs
    if not V.byId[id] then return false end
    V.byId[id] = nil
    for i = #V.order, 1, -1 do
        if V.order[i] == id then table.remove(V.order, i) end
    end
    V.stats.registered = math.max(0, V.stats.registered - 1)
    return true
end

local function snapshotVerb(entry, costResolved)
    if not entry then return nil end
    local posList = {}
    for _, p in ipairs(entry.positionsList) do posList[#posList + 1] = p end
    return {
        id = entry.id,
        domain = entry.domain,
        label = entry.label,
        desc = entry.desc,
        positions = posList,
        effect = entry.effect,
        emits = copyShallow(entry.emits),
        passive = entry.passive,
        source = entry.source,
        cost = costResolved or (type(entry.cost) == "table" and copyShallow(entry.cost) or { credits = 0, cooldown_s = 0, gov_cat = "", dice = false, summary = "dynamic" }),
    }
end

function A.VerbGet(id)
    return snapshotVerb(A._verbs.byId[low(id)])
end

function A.VerbList(filter)
    filter = type(filter) == "table" and filter or {}
    local wantDom = filter.domain and low(filter.domain) or nil
    local wantPos = filter.position and low(filter.position) or nil
    local incPassive = (filter.includePassive ~= false)
    local V = A._verbs
    local out = {}
    for _, id in ipairs(V.order) do
        local v = V.byId[id]
        if v then
            local okDom = (not wantDom or v.domain == wantDom)
            local okPos = (not wantPos or v.positions[wantPos] == true)
            local okPas = (incPassive or not v.passive)
            if okDom and okPos and okPas then
                out[#out + 1] = snapshotVerb(v)
            end
        end
    end
    return out
end

-- CLAUDE (Gemini offline) build 981 (live 980: the Terran council denounced "Terran Protectorate" - its own realm, by display
-- name): a realm named by id or by its display name -> its faction id (A._strat pictures carry both); unknown -> lower-case text
function A.VerbRealmId(t)
    local x = low(trim(t or ""))
    if x == "" then return "" end
    local st = type(rawget(A, "_strat")) == "table" and A._strat or {}
    if st[x] then return x end
    for fid, pic in pairs(st) do
        if type(pic) == "table" and low(trim(pic.name or "")) == x then return low(fid) end
    end
    if x == "the xenon" then return "xenon" end
    if x == "the kha'ak" or x == "kha'ak" then return "khaak" end
    return x
end

A.VERB_CONTACT_ORDERS = { order_engage = true, order_defend = true, order_withdraw = true }
function A.VerbCanUse(id, agent, target, params, ctx)
    local V = A._verbs
    local v = V.byId[low(id)]
    if not v then return false, "unknown verb" end

    local tier, posSet, tierWhy = A.VerbActorTier(agent)
    if tier ~= "actor" then
        return false, tierWhy or "flavor NPC (no command)"
    end

    local hasPos = false
    for p, enabled in pairs(posSet) do
        if enabled and v.positions[p] then hasPos = true; break end
    end
    if not hasPos then
        return false, "position not authorized"
    end

    local p = type(params) == "table" and params or {}
    local c = type(ctx) == "table" and ctx or {}
    -- CLAUDE (Gemini offline) build 977 (live 976: the Teladi council chose to denounce the Xenon; the realm move was ignored
    -- because relations with the Xenon are locked): a diplomacy verb never targets a realm whose relations cannot move -
    -- Xenon, Kha'ak, or a realm the strategy picture marks locked - so the menu never offers a move that cannot land
    if v.domain == "diplomacy" and type(p.petition) ~= "table" then
        if c.friendly == true and low(id) == "petition_or_denounce" then   -- build 985: nothing to denounce in a friendly act
            return false, "nothing to denounce in a friendly act"
        end
        local tgt = A.VerbRealmId(target or p.target or p.fac or "")
        local st = type(rawget(A, "_strat")) == "table" and A._strat[tgt] or nil
        if tgt == "xenon" or tgt == "khaak" or (type(st) == "table" and st.locked == true) then
            return false, "relations with " .. tgt .. " cannot be moved"
        end
        local own = low(type(agent) == "table" and (agent.fac or "") or "")
        if own ~= "" and tgt ~= "" and own == tgt then   -- build 981: a realm does not petition or denounce itself
            return false, "a realm cannot aim this at itself"
        end
        -- build 981: the player's relations never move unasked - an officer of the player's acting on his own makes no
        -- diplomatic move in the player's name (asked by the player, he may)
        if c.autonomous == true and type(agent) == "table" and (agent.isPlayerFaction == true or own == "player") then
            return false, "only the Commander speaks for the realm"
        end
    end
    -- CLAUDE (Gemini offline) build 984 (live 983: councils kept weighing "confirm an acting officer"): the appointments verbs
    -- act on the PLAYER's Officer Corps and government (AppointConfirmLive writes "confirmed ... by the player's order") - an
    -- actor acting on his own never makes them
    -- build 989: the player-lane order verbs (sa_orders, player_orders) never act on an AI realm's ship - its captain has
    -- ai_defend_post, which MD validates against that ship's own realm
    if v.domain == "orders" and not v.passive and type(agent) == "table" and agent.aiShip == true and not A.VERB_AI_SHIP_ORDERS[low(id)] then
        return false, "an AI realm's ship takes orders only from its own realm"
    end
    -- #277: an officer of the player's fleet decides a fight on its own contact turn (aic_sa.lua) - never a second time from an event
    if c.autonomous == true and A.VERB_CONTACT_ORDERS[low(id)] then
        return false, "his contact turn decides that"
    end
    -- build 988: an autonomous council does not commit war, peace or sanctions itself - it calls its council into session
    -- (council_session), whose convening, dice and constitution decide the move
    if low(id) == "diplo_move" and c.autonomous == true then
        return false, "the council decides that in session"
    end
    if v.domain == "appointments" and c.autonomous == true then
        return false, "appointments in your service are the Commander's to make"
    end
    local cost = evalCost(v.cost, agent, target, p, c)

    if (cost.credits or 0) > 0 and agent.credits ~= nil then
        local avail = tonumber(agent.credits) or 0
        if avail < cost.credits then
            return false, "insufficient credits", cost
        end
    end

    if v.requires then
        local callOk, reqOk, reqWhy = pcall(v.requires, agent, target, p, c)
        if not callOk then
            return false, "precondition error: " .. tostring(reqOk), cost
        end
        if not reqOk then
            return false, trim(reqWhy ~= "" and reqWhy or "precondition not met"), cost
        end
    end

    return true, nil, cost
end

-- Build act-first menu for an agent: acting verbs first, passive holds strictly last.
function A.VerbMenuFor(agent, ctx)
    ctx = type(ctx) == "table" and ctx or {}
    local target = ctx.target
    local paramsByVerb = type(ctx.paramsByVerb) == "table" and ctx.paramsByVerb or {}
    local sharedParams = type(ctx.params) == "table" and ctx.params or {}
    local onlyDomain = ctx.domain and low(ctx.domain) or nil

    local acting, passive, denied = {}, {}, {}
    local V = A._verbs
    for _, id in ipairs(V.order) do
        local v = V.byId[id]
        if v and (not onlyDomain or v.domain == onlyDomain) then
            local vp = paramsByVerb[id] or sharedParams
            local ok, why, cost = A.VerbCanUse(id, agent, target, vp, ctx)
            if ok then
                local snap = snapshotVerb(v, cost)
                if v.passive then
                    passive[#passive + 1] = snap
                else
                    acting[#acting + 1] = snap
                end
            else
                denied[id] = why
            end
        end
    end

    local out = {}
    for _, item in ipairs(acting) do out[#out + 1] = item end
    for _, item in ipairs(passive) do out[#out + 1] = item end
    return out, denied
end

function A.VerbPromptMenu(agent, ctx)
    local avail = A.VerbMenuFor(agent, ctx)
    if #avail == 0 then return "" end
    local lines = { "ACTIONS (choose one concrete act first):" }
    local passiveStarted = false
    for i, v in ipairs(avail) do
        if v.passive and not passiveStarted then
            passiveStarted = true
            lines[#lines + 1] = "ONLY IF YOU MUST HOLD (state a clear factual reason):"
        end
        local costText = (v.cost and v.cost.summary and v.cost.summary ~= "none") and (" [" .. v.cost.summary .. "]") or ""
        lines[#lines + 1] = string.format("%d. %s (%s): %s%s", i, v.id, v.domain, v.desc, costText)
    end
    return table.concat(lines, "\n")
end

local function _emitRouter(ctrl, payload)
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

local function emitUi(control, payload)
    if not AddUITriggeredEvent then return false, "ui bridge unavailable" end
    local ok, res, err = pcall(_emitRouter, tostring(control), payload or {})
    if not ok then return false, tostring(res) end
    if res == false then return false, err or ("bridge rejected " .. tostring(control)) end
    return true
end

local function safeWhoName(agent)
    if type(agent) ~= "table" then return "Agent" end
    local n = trim(agent.name or agent.by or agent.id or agent.fac or "Agent")
    return (n ~= "") and n or "Agent"
end

local function safeWhoId(agent)
    if type(agent) ~= "table" then return "" end
    return trim(agent.token or agent.id or agent.seed or agent.shipId or agent.fac or safeWhoName(agent))
end

local function safeShipOrTarget(agent, target, params)
    local t = trim(target)
    if t ~= "" then return t end
    if type(params) == "table" and trim(params.shipId or params.billetId or params.fac or "") ~= "" then
        return trim(params.shipId or params.billetId or params.fac)
    end
    if type(agent) == "table" and trim(agent.shipId or agent.fac or "") ~= "" then
        return trim(agent.shipId or agent.fac)
    end
    return "-"
end

local recordAct   -- defined after A.VerbExecute
function A.VerbExecute(id, agent, target, params, ctx)
    local V = A._verbs
    id = low(id)
    local p = type(params) == "table" and params or {}
    local c = type(ctx) == "table" and ctx or {}

    local ok, why, cost = A.VerbCanUse(id, agent, target, p, c)
    local agentName = safeWhoName(agent)
    if not ok then
        V.stats.refused = V.stats.refused + 1
        log("AIC VERB REFUSED " .. id .. " agent=" .. agentName .. " why=" .. tostring(why))
        return false, why
    end

    local v = V.byId[id]
    local callOk, execOk, receiptOrErr, meta = pcall(v.execute, agent, target, p, c)
    if not callOk then
        V.stats.refused = V.stats.refused + 1
        log("AIC VERB REFUSED " .. id .. " agent=" .. agentName .. " why=error:" .. tostring(execOk))
        return false, tostring(execOk)
    end
    if not execOk then
        V.stats.refused = V.stats.refused + 1
        local errMsg = trim(receiptOrErr ~= "" and receiptOrErr or "execution refused")
        log("AIC VERB REFUSED " .. id .. " agent=" .. agentName .. " why=" .. errMsg)
        return false, errMsg
    end

    local receipt = trim(receiptOrErr ~= nil and receiptOrErr or "dispatched")
    local info = type(meta) == "table" and copyShallow(meta) or {}
    info.cost = cost
    info.domain = v.domain
    info.emits = copyShallow(v.emits)

    if v.passive then
        V.stats.held = V.stats.held + 1
        log("AIC VERB HOLD " .. id .. " agent=" .. agentName .. " reason=" .. receipt)
        return true, receipt, info
    end

    -- #175 E3 P2: pending/recommended orders (e.g. unodir=-1 queued for player approval) MUST NOT count as executed or emit act=true.
    -- CLAUDE (Gemini offline) #175 review P2 (build 972): a TIMED recommendation (unodir > 0, carried out in N s unless
    -- countermanded) is pending too - MD holds it until the time runs out. Its act is recorded only when MD's receipt says the
    -- ships took the order (A.VerbConfirmPending from aic_sa), and dropped if it was belayed or lapsed (A.VerbDropPending).
    local isPending = (info.pending == true) or (info.recommended == true)
        or (tonumber(p.unodir) and tonumber(p.unodir) ~= 0) or (p.rec == true)
    if isPending then
        info.pending = true
        V.stats.pending = (V.stats.pending or 0) + 1
        local pkey = trim(tostring(info.turn or p.turn or ""))
        if pkey ~= "" then
            V.pend = V.pend or {}
            V.pend[pkey] = { id = id, agent = agent, target = target, p = p, c = c, receipt = receipt, info = info, agentName = agentName, at = gameNow() }
            V.owned = V.owned or {}
            V.owned[pkey] = gameNow()
        end
        local shipRefPend = cleanName(safeShipOrTarget(agent, target, p))
        local trigPend = cleanName(p.why or c.cause_id or c.why or "decision")
        log("AIC VERB PENDING " .. id .. " agent=" .. agentName .. " ship=" .. shipRefPend
            .. " why=" .. trigPend .. " receipt=" .. receipt)
        return true, receipt, info
    end

    return recordAct(id, v, agent, target, p, c, receipt, info, agentName)
end

-- the executed act: one ledger line, one public world event (act=true)
recordAct = function(id, v, agent, target, p, c, receipt, info, agentName)
    local V = A._verbs
    local tNow = tonumber(c.now) or gameNow()
    local where = cleanName(c.where or p.sector or (type(agent) == "table" and agent.sector) or "")
    local trigger = cleanName(p.why or c.cause_id or c.why or "decision")
    local shipRef = cleanName(safeShipOrTarget(agent, target, p))

    V.seq = V.seq + 1
    V.stats.executed = V.stats.executed + 1
    V.stats.by_verb[id] = (V.stats.by_verb[id] or 0) + 1
    V.stats.by_domain[v.domain] = (V.stats.by_domain[v.domain] or 0) + 1

    local rec = {
        seq = V.seq,
        id = id,
        domain = v.domain,
        agent = cleanName(agentName),
        agentId = cleanName(safeWhoId(agent)),
        target = shipRef,
        where = where,
        why = trigger,
        receipt = cleanName(receipt),
        when = tNow,
    }
    V.ledger[#V.ledger + 1] = rec
    while #V.ledger > A.VERB_LEDGER_CAP do table.remove(V.ledger, 1) end

    log("AIC LEDGER act=" .. id .. " agent=" .. rec.agent .. " ship=" .. rec.target
        .. " why=" .. rec.why .. " receipt=" .. rec.receipt)

    local emitFn = rawget(A, "BusEmit")
    if type(emitFn) == "function" then
        local bOk, ev = pcall(emitFn, {
            source = v.source,
            type = v.emits.type,
            subtype = v.emits.subtype,
            who = rec.agentId,
            whoName = rec.agent,
            target = rec.target,
            where = rec.where,
            -- CLAUDE #214 slice B (1142): a denunciation is public whatever the verb's default (a petition stays with its realm)
            vis = (id == "petition_or_denounce" and tostring(rec.receipt or ""):match("^denounces ")) and "public" or v.emits.vis,
            act = true,
            cause_id = trim(c.cause_id or p.cause_id or ""),
            what = trim(info.what or (v.label .. " -> " .. rec.target)),
            when = tNow,
            facts = { verb = id, domain = v.domain, receipt = rec.receipt },
            -- CLAUDE #214 (1136): the bus keeps only meta (strings to 96 chars) - the act, the engine's receipt, the actor's own
            -- reason and his realm ride there, for aic_emergence_voice.lua
            meta = { verb = id, domain = v.domain, receipt = rec.receipt, reason = trim(p.reason or ""),
                fac = trim(type(agent) == "table" and agent.fac or ""), role = trim(type(agent) == "table" and agent.role or ""),
                tok = trim(type(agent) == "table" and (agent.token or agent.id) or "") },
        })
        if bOk and type(ev) == "table" and ev.id then
            info.eventId = ev.id
            info.event = ev
        end
    end

    return true, receipt, info
end

-- CLAUDE (Gemini offline) #175 review P2: MD carried out a pending (timed or approved) order - record the act now
function A.VerbConfirmPending(turn, receipt)
    local V = A._verbs
    local key = trim(tostring(turn or ""))
    local pd = V.pend and V.pend[key]
    if not pd then return false end
    V.pend[key] = nil
    local v = V.byId[pd.id]
    if not v then return false end
    V.stats.pending = math.max(0, (V.stats.pending or 1) - 1)
    pd.info.pending = nil
    pd.info.confirmed = true
    recordAct(pd.id, v, pd.agent, pd.target, pd.p, pd.c, trim(receipt ~= nil and tostring(receipt) or pd.receipt), pd.info, pd.agentName)
    if A.EmergenceSettle then pcall(A.EmergenceSettle, key, true, receipt) end
    return true
end
-- #277: did a verb send this turn's order? (its confirmed act is the one world event; the receipt adds no second one)
function A.VerbOwnsTurn(turn)
    local o = A._verbs.owned
    return o ~= nil and o[trim(tostring(turn or ""))] ~= nil
end
-- #277: an order nobody ever answered for is dropped as unconfirmed, never counted. One that waits for the Commander's word has
-- no clock: MD answers for it when he speaks or the contact ends.
A.VERB_PENDING_MAX = 900
function A.VerbExpirePending(t)
    local V = A._verbs
    t = tonumber(t) or gameNow()
    local old = {}
    for k, pd in pairs(V.pend or {}) do
        if not (pd.info and pd.info.recommended) and tonumber(pd.p and pd.p.unodir) ~= -1 and t - (pd.at or t) > A.VERB_PENDING_MAX then old[#old + 1] = k end
    end
    for _, k in ipairs(old) do A.VerbDropPending(k, "unconfirmed - no receipt came") end
    for k, at in pairs(V.owned or {}) do
        if not (V.pend and V.pend[k]) and (t < at or t - at > 2 * A.VERB_PENDING_MAX) then V.owned[k] = nil end
    end
    return #old
end
-- a pending order that was belayed or lapsed is never recorded as an act
function A.VerbDropPending(turn, why)
    local V = A._verbs
    local key = trim(tostring(turn or ""))
    local pd = V.pend and V.pend[key]
    if not pd then return false end
    V.pend[key] = nil
    V.stats.pending = math.max(0, (V.stats.pending or 1) - 1)
    log("AIC VERB DROPPED " .. tostring(pd.id) .. " agent=" .. tostring(pd.agentName) .. " why=" .. tostring(why or "belayed or lapsed"))
    if A.EmergenceSettle then pcall(A.EmergenceSettle, key, false, why or "belayed or lapsed") end
    return true
end

function A.VerbLedger(limit)
    local src = A._verbs.ledger or {}
    local n = tonumber(limit) or #src
    if n < 0 then n = 0 end
    if n > #src then n = #src end
    local out = {}
    for i = #src - n + 1, #src do
        out[#out + 1] = copyShallow(src[i])
    end
    return out
end

function A.VerbStats()
    return copyShallow(A._verbs.stats)
end

function A.VerbResetLedger()
    local V = A._verbs
    V.ledger = {}
    V.pend, V.owned = {}, {}
    V.seq = 0
    V.stats.executed = 0
    V.stats.pending = 0
    V.stats.held = 0
    V.stats.refused = 0
    V.stats.by_verb = {}
    V.stats.by_domain = {}
    return true
end

if RegisterEvent then
    RegisterEvent("AIChat.mod_reset", function()
        pcall(A.VerbResetLedger)
    end)
end

-- =========================================================================
-- Built-in verbs across all 6 E3 domains (reusing real engine lanes)
-- =========================================================================

local function saEnabled()
    return A.SA_CFG == nil or A.SA_CFG.on ~= false
end

local function standingRoeFor(agent, params)
    if type(params) == "table" and trim(params.roe) ~= "" then return low(params.roe) end
    local fn = rawget(A, "StandingIntent")
    if type(fn) == "function" and type(agent) == "table" then
        local key = trim(agent.seed or agent.token or agent.shipId or "")
        if key ~= "" then
            local ok, res = pcall(fn, key)
            if ok and type(res) == "table" and trim(res.roe) ~= "" then return low(res.roe) end
        end
    end
    return "engage"
end

-- #277: the three fleet-combat verbs act only inside a REAL contact turn (aic_sa.lua): the turn MD opened with its facts, the officer
-- it was opened for, and a course that turn offers him. No key, turn or receipt is ever made up here. The order goes out through
-- the one path that sends orders (A.SaDecide) and stays pending until MD's receipt says a ship took it.
local function makeSaVerb(def)
    local function turnOf(agent, params)
        local find = rawget(A, "SaOpenTurn")
        if type(find) ~= "function" then return nil, "no contact turn on record" end
        return find(params.turn, agent, def.coas)
    end
    A.VerbRegister({
        id = def.id,
        domain = "orders",
        label = def.label,
        desc = def.desc,
        positions = { "officer", "captain" },
        cost = { credits = 0, cooldown_s = 60, summary = "standing orders" },
        effect = def.effect,
        emits = { type = "combat", subtype = def.id, vis = "public" },
        requires = function(agent, target, params)
            if not saEnabled() then return false, "standing officer action is turned off" end
            if def.checkRoe and standingRoeFor(agent, params) == "defensive" and params.underFire ~= true then
                return false, "standing rules of engagement forbid offensive engage"
            end
            local T, why = turnOf(agent, params)
            if not T then return false, why end
            return true
        end,
        execute = function(agent, target, params, ctx)
            local T, opt = turnOf(agent, params)
            if not T then return false, opt end
            local reason = trim(params.reason or "")
            if reason == "" then reason = trim(params.why or ctx.cause_id or "standing orders") end
            A.SaDecide(T, { opt = opt, reason = reason })
            if not T.decided then return false, "the contact has moved on" end
            return true, "ordered " .. opt.id, { pending = true, turn = tostring(T.f.turn), recommended = opt.rec == true or nil }
        end,
    })
end

makeSaVerb({ id = "order_engage", label = "Engage hostile", desc = "Attack threat in reach under standing orders", coas = { "E1" }, checkRoe = true, effect = "Orders commanded ships to engage the target." })
makeSaVerb({ id = "order_defend", label = "Defend sector", desc = "Hold and defend assigned sector or station", coas = { "D1", "D2", "D3" }, checkRoe = false, effect = "Orders commanded ships to defend the local area." })
makeSaVerb({ id = "order_withdraw", label = "Withdraw to safety", desc = "Disengage and pull endangered ships back", coas = { "W1", "W2", "W3" }, checkRoe = false, effect = "Orders commanded ships to withdraw." })

-- CLAUDE 1206 (live 1204: Meli Noore's reroute was logged as done while the game had refused it - she was named as her own
-- subordinate and the "sector" was the cost text). A trader or miner takes the work to a quiet sector nearby: the area of the
-- standing job changes (md/aic_reroute.xml), and the act counts only when the game says it took.
A.REROUTE = A.REROUTE or { quiet_s = 1800, max = 6, seq = 0 }

-- pure over the gate map and the events: quiet sectors one or two jumps from `from`, nearest first
function A.RerouteSectors(from)
    local adj = rawget(A, "_secAdj")
    if type(adj) ~= "table" or type(adj[from]) ~= "table" then return nil, "the gate map is not in yet" end
    local bad = { [from] = true }
    if type(rawget(A, "BusQuery")) == "function" then
        local ok, evs = pcall(A.BusQuery, { types = { "combat", "loss", "war" }, limit = 60 })
        for _, e in ipairs(ok and type(evs) == "table" and evs or {}) do
            if e.where and gameNow() - (tonumber(e.when) or 0) <= A.REROUTE.quiet_s then bad[tostring(e.where)] = true end
        end
    end
    local out, seen = {}, { [from] = true }
    local function add(list)
        for _, n in ipairs(list or {}) do
            if not seen[n] then
                seen[n] = true
                if not bad[n] and #out < A.REROUTE.max then out[#out + 1] = n end
            end
        end
    end
    add(adj[from])
    for _, n in ipairs(adj[from]) do add(adj[n]) end
    return out
end

local function rerouteOfficer(shipId)
    for _, o in ipairs(type(rawget(A, "_corpsOfficersAll")) == "table" and A._corpsOfficersAll or {}) do
        if type(o) == "table" and trim(o.id) == shipId then return o end
    end
    return nil
end

local function rerouteRemember(shipId, text)
    local o = rerouteOfficer(shipId)
    if not o or not o.token or type(rawget(A, "AddCardFact")) ~= "function" then return end
    local fn = function(c) A.AddCardFact(c, text, "game_observed", 6, "report") end
    if A.MemLand then pcall(A.MemLand, o.token, fn) elseif A.WithCard then pcall(A.WithCard, o.token, fn) end
end

-- the game's answer: ok=1 the job moved, ok=0 refused, ok=2 back at the usual area
function A.RerouteOnDone(param)
    local q = {}
    for pair in tostring(param or ""):gmatch("([^|]+)") do
        local k, v = pair:match("^([^=]+)=(.*)$")
        if k then q[k] = v end
    end
    if q.ok == "2" then
        rerouteRemember(q.ship, "It is quiet in " .. tostring(q.to) .. " again, so I took our work back there from " .. tostring(q.from) .. ".")
        return true
    end
    local key = trim(q.key or "")
    local pd = A._verbs.pend and A._verbs.pend[key]
    if not pd then return false end
    if q.ok ~= "1" then return A.VerbDropPending(key, trim(q.why or "") ~= "" and q.why or "refused") end
    pd.target = q.ship
    pd.info.what = safeWhoName(pd.agent) .. " took the ship's work from " .. tostring(q.from) .. " to " .. tostring(q.to)
    rerouteRemember(q.ship, "There was trouble in " .. tostring(q.from) .. ", so I took our work to " .. tostring(q.to)
        .. ". I go back when it is quiet.")
    return A.VerbConfirmPending(key, "works in " .. tostring(q.to) .. " instead of " .. tostring(q.from))
end
if RegisterEvent then RegisterEvent("AIChat.reroute_done", function(_, p) pcall(A.RerouteOnDone, p) end) end

-- CLAUDE 1208: who of the player's at rest is near enough to a place to be called - nearest first, at most n tokens. want(o) picks the
-- kind of ship. News takes hours to spread; a call between the player's own ships does not.
function A.OwnShipsNear(where, jumps, want, n)
    local list = {}
    where = trim(where or "")
    if where == "" then return list end
    if type(rawget(A, "SectorLinksAsk")) == "function" then A.SectorLinksAsk() end
    for _, o in ipairs(type(rawget(A, "_corpsOfficersAll")) == "table" and A._corpsOfficersAll or {}) do
        if type(o) == "table" and o.idle == true and trim(o.token or "") ~= "" and want(o) then
            local h = trim(o.sector or "") == where and 0 or (type(rawget(A, "SectorHops")) == "function" and A.SectorHops(trim(o.sector or ""), where)) or nil
            if h and h <= jumps then list[#list + 1] = { t = trim(o.token), h = h } end
        end
    end
    table.sort(list, function(a, b) if a.h ~= b.h then return a.h < b.h end return a.t < b.t end)
    local out = {}
    for i = 1, math.min(n or 2, #list) do out[i] = list[i].t end
    return out
end
function A.SalvageCall(where) return A.OwnShipsNear(where, A.SALVAGE_RUN.jumps, function(o) return trim(o.purpose or "") == "salvage" end, 1) end
function A.EscortCall(where) return A.OwnShipsNear(where, A.ESCORT_RUN.jumps, function(o) return trim(o.purpose or "") == "fight" end, 1) end

-- CLAUDE 1207: after a fight nearby, a tug or scrapper at rest goes for the wrecks (md/aic_salvage_run.xml finds a real one). It
-- counts when the ship has taken the order; what it brings in is the engine's business, so the memory says only that they went.
A.SALVAGE_RUN = A.SALVAGE_RUN or { jumps = 2, seq = 0 }
function A.SalvageRunOnDone(param)
    local q = {}
    for pair in tostring(param or ""):gmatch("([^|]+)") do
        local k, v = pair:match("^([^=]+)=(.*)$")
        if k then q[k] = v end
    end
    local key = trim(q.key or "")
    local pd = A._verbs.pend and A._verbs.pend[key]
    if not pd then return false end
    if q.ok ~= "1" then return A.VerbDropPending(key, trim(q.why or "") ~= "" and q.why or "refused") end
    pd.target = q.ship
    pd.info.what = safeWhoName(pd.agent) .. " set out to salvage a wreck in " .. tostring(q.to)
    rerouteRemember(q.ship, "After the fighting in " .. tostring(q.to) .. " I took the ship there on my own to salvage a wreck.")
    return A.VerbConfirmPending(key, "set out to salvage a wreck in " .. tostring(q.to))
end
if RegisterEvent then RegisterEvent("AIChat.salvage_run_done", function(_, p) pcall(A.SalvageRunOnDone, p) end) end

-- CLAUDE 1208: a warship at rest answers the call of an own freighter or miner under attack (md/aic_escort_run.xml): half an hour of
-- escort, then back to where it stood. It counts when the ship has taken the order.
A.ESCORT_RUN = A.ESCORT_RUN or { jumps = 3, seq = 0 }
function A.EscortRunOnDone(param)
    local q = {}
    for pair in tostring(param or ""):gmatch("([^|]+)") do
        local k, v = pair:match("^([^=]+)=(.*)$")
        if k then q[k] = v end
    end
    local key = trim(q.key or "")
    local pd = A._verbs.pend and A._verbs.pend[key]
    if not pd then return false end
    if q.ok ~= "1" then return A.VerbDropPending(key, trim(q.why or "") ~= "" and q.why or "refused") end
    local ward = trim(q.wname or "") ~= "" and q.wname or q.ward
    pd.target = q.ward
    pd.info.what = safeWhoName(pd.agent) .. " went to escort " .. tostring(ward) .. " in " .. tostring(q.to)
    rerouteRemember(q.ship, "Our " .. tostring(ward) .. " was attacked in " .. tostring(q.to) .. ", so I went on my own to escort it.")
    return A.VerbConfirmPending(key, "went to escort " .. tostring(ward) .. " in " .. tostring(q.to))
end
if RegisterEvent then RegisterEvent("AIChat.escort_run_done", function(_, p) pcall(A.EscortRunOnDone, p) end) end
A.VerbRegister({
    id = "order_escort_run",
    domain = "orders",
    label = "Escort them",
    desc = "Take your warship to our ship that was attacked and guard it for half an hour",
    positions = { "captain" },
    cost = { credits = 0, cooldown_s = 120, summary = "half an hour of your ship's time" },
    effect = "Gives the ship an escort order for 30 minutes, then it returns to where it stood.",
    emits = { type = "combat", subtype = "order_escort_run", vis = "faction" },
    requires = function(agent, _, params)
        if low(params.evsub or "") ~= "own_attacked" then return false, "no ship of ours has called for help" end
        local shipId, ward = trim(type(agent) == "table" and agent.shipId or ""), trim(params.evship or "")
        local o = shipId ~= "" and rerouteOfficer(shipId) or nil
        if not o or trim(o.purpose or "") ~= "fight" then return false, "only a warship can escort" end
        if ward == "" or ward == shipId then return false, "no other ship of ours to escort" end
        if o.idle ~= true then return false, "the ship is under orders" end
        local place = trim(params.where or "")
        if type(rawget(A, "SectorLinksAsk")) == "function" then A.SectorLinksAsk() end
        local h = place == trim(agent.sector or "") and 0 or (type(rawget(A, "SectorHops")) == "function" and A.SectorHops(trim(agent.sector or ""), place)) or nil
        if not h or h > A.ESCORT_RUN.jumps then return false, "too far away" end
        return true
    end,
    execute = function(agent, _, params, ctx)
        A.ESCORT_RUN.seq = A.ESCORT_RUN.seq + 1
        local shipId, ward = trim(agent.shipId), trim(params.evship)
        local key = "er" .. tostring(math.floor(gameNow())) .. "_" .. tostring(A.ESCORT_RUN.seq) .. "_" .. shipId
        local pl = { key = key, ship = shipId, ward = ward }
        local ok, err
        if type(ctx.dispatch) == "function" then ok, err = ctx.dispatch(pl) else ok, err = emitUi("aic_escort_run", pl) end
        if ok == false then return false, err or "escort refused" end
        return true, "asked the game to escort " .. ward, { pending = true, turn = key }
    end,
})

local FIGHTS = { combat = true, loss = true, war = true }
A.VerbRegister({
    id = "order_salvage_run",
    domain = "orders",
    label = "Go for the wrecks",
    desc = "Take your ship to the place of the fighting and salvage a wreck there",
    positions = { "captain" },
    cost = { credits = 0, cooldown_s = 120, summary = "your ship's time" },
    effect = "Gives the ship a salvage order at a real wreck in that sector.",
    emits = { type = "trade", subtype = "salvage", vis = "public" },
    requires = function(agent, _, params)
        local shipId = trim(type(agent) == "table" and agent.shipId or "")
        local o = shipId ~= "" and rerouteOfficer(shipId) or nil
        if not o or trim(o.purpose or "") ~= "salvage" then return false, "only a salvage ship can take wrecks" end
        if o.idle ~= true then return false, "the ship is under orders" end
        local place = trim(params.where or "")
        if place == "" or not FIGHTS[low(params.evtype or "")] then return false, "no fight has left wrecks" end
        if type(rawget(A, "SectorLinksAsk")) == "function" then A.SectorLinksAsk() end
        local h = place == trim(agent.sector or "") and 0 or (type(rawget(A, "SectorHops")) == "function" and A.SectorHops(trim(agent.sector or ""), place)) or nil
        if not h or h > A.SALVAGE_RUN.jumps then return false, "too far away" end
        return true
    end,
    execute = function(agent, _, params, ctx)
        A.SALVAGE_RUN.seq = A.SALVAGE_RUN.seq + 1
        local shipId, place = trim(agent.shipId), trim(params.where)
        local key = "sr" .. tostring(math.floor(gameNow())) .. "_" .. tostring(A.SALVAGE_RUN.seq) .. "_" .. shipId
        local pl = { key = key, ship = shipId, place = place }
        local ok, err
        if type(ctx.dispatch) == "function" then ok, err = ctx.dispatch(pl) else ok, err = emitUi("aic_salvage_run", pl) end
        if ok == false then return false, err or "salvage refused" end
        return true, "asked the game for a wreck in " .. place, { pending = true, turn = key }
    end,
})

A.VerbRegister({
    id = "order_trade_reroute",
    domain = "orders",
    label = "Reroute ship or station trade",
    desc = "Take your ship's trading or mining to a quieter sector nearby until this one is safe, or adjust station trade oversight",
    positions = { "captain", "manager" },
    cost = { credits = 0, cooldown_s = 120, summary = "local route" },
    effect = "Moves the area of the ship's standing job or updates station trade oversight.",
    emits = { type = "trade", subtype = "reroute", vis = "public" },
    requires = function(agent, target, params)
        local shipId = trim((type(agent) == "table" and (agent.shipId or agent.cmdid)) or params.shipId or "")
        local stationId = trim((type(agent) == "table" and agent.stationId) or params.stationId or "")
        if shipId == "" and stationId == "" then
            return false, "no commanded ship or managed station"
        end
        -- CLAUDE (Gemini offline) build 979: the station branch reaches MD's gov_station_config, which acts only on a station
        -- of the player's - an AI realm's station manager would be "done" in Lua and silently dropped in MD (say != do)
        if shipId == "" and stationId ~= "" and type(agent) == "table" and agent.isPlayerFaction == false then
            return false, "only the player's own stations take a station configuration"
        end
        if shipId ~= "" then
            local o = rerouteOfficer(shipId)
            local work = trim(o and o.purpose or "")
            if work ~= "trade" and work ~= "mine" then return false, "only a trading or mining ship has work to take elsewhere" end
            local here, place = trim(agent.sector or ""), trim(params.where or params.sector or "")
            if here == "" or place ~= here then return false, "the trouble is not where the ship works" end
            if type(rawget(A, "SectorLinksAsk")) == "function" then A.SectorLinksAsk() end
            local list, why = A.RerouteSectors(here)
            if not list then return false, why end
            if #list == 0 then return false, "no quiet sector nearby" end
        end
        return true
    end,
    execute = function(agent, target, params, ctx)
        local shipId = trim((type(agent) == "table" and (agent.shipId or agent.cmdid)) or params.shipId or "")
        if shipId ~= "" then
            local here = trim(agent.sector or "")
            local list = A.RerouteSectors(here) or {}
            if #list == 0 then return false, "no quiet sector nearby" end
            A.REROUTE.seq = A.REROUTE.seq + 1
            local key = "rr" .. tostring(math.floor(gameNow())) .. "_" .. tostring(A.REROUTE.seq) .. "_" .. shipId
            local pl = { key = key, ship = shipId, avoid = here, n = #list }
            for i, n in ipairs(list) do pl["c" .. i] = n end
            local ok, err
            if type(ctx.dispatch) == "function" then ok, err = ctx.dispatch(pl) else ok, err = emitUi("aic_reroute", pl) end
            if ok == false then return false, err or "reroute refused" end
            return true, "asked the game to move the work of " .. shipId .. " out of " .. here, { pending = true, turn = key }
        end
        local stCfg = {
            watch = (params.watch ~= false) and 1 or 0,
            reports = trim(params.reports or "on"),
            parent = trim(agent.stationId or params.stationId or target or ""),
        }
        if type(ctx.dispatch) == "function" then
            local ok, rec = ctx.dispatch(stCfg)
            if ok == false then return false, rec or "station config refused" end
            return true, tostring(rec or ("station:" .. stCfg.parent))
        end
        local ok, err = emitUi("gov_station_config", stCfg)
        if not ok then return false, err end
        return true, "station:" .. stCfg.parent
    end,
})

A.VerbRegister({
    id = "hold_position_reasoned",
    domain = "orders",
    label = "Hold with factual reason",
    desc = "Stand fast only when action lacks means, naming the specific reason",
    positions = { "captain", "officer", "manager", "governor", "leader", "envoy", "spy" },
    cost = { credits = 0, cooldown_s = 0, summary = "none" },
    effect = "Records a reasoned hold without taking an action.",
    emits = { type = "player_act", subtype = "hold", vis = "local" },
    passive = true,
    requires = function(_, _, params)
        local r = trim(params.reason)
        if #r < 4 then return false, "a factual reason (4+ chars) is required to hold" end
        return true
    end,
    execute = function(_, _, params)
        return true, trim(params.reason), { passive = true }
    end,
})

-- Payments domain (3)
A.VerbRegister({
    id = "pay_credit",
    domain = "payments",
    label = "Pay realm or settlement",
    desc = "Transfer real faction or player credits under treasury conservation",
    positions = { "leader", "governor", "manager" },
    cost = function(_, _, params)
        local rawAmt = tonumber(params and (params.amt or params.amount)) or 0
        local amt = (rawAmt > 0) and math.floor(rawAmt) or 0
        if type(rawget(A, "PayAmount")) == "function" then amt = A.PayAmount(rawAmt) or amt end
        return { credits = amt, cooldown_s = 0, summary = (amt > 0) and (tostring(amt) .. " Cr") or "amount required" }
    end,
    effect = "Credits the payee via the idempotent treasury settlement queue.",
    emits = { type = "trade", subtype = "payment", vis = "faction" },
    requires = function(agent, target, params)
        if type(agent) == "table" and agent.isOwnCrew == true then
            return false, "own crew cannot bill or spend independently"
        end
        local fac = trim(target or params.fac or "")
        local pid = trim(params.pid or "")
        local amt = tonumber(params.amt or params.amount) or 0
        if type(rawget(A, "PayAmount")) == "function" then amt = A.PayAmount(params.amt or params.amount) or 0 end
        if fac == "" or pid == "" or amt <= 0 then
            return false, "payee faction, payment id, and positive amount required"
        end
        if type(rawget(A, "PayCredit")) ~= "function" then
            return false, "treasury settlement system unavailable"
        end
        return true
    end,
    execute = function(_, target, params)
        local fac = trim(target or params.fac or "")
        local pid = trim(params.pid or "")
        local amt = A.PayAmount and A.PayAmount(params.amt or params.amount) or math.floor(tonumber(params.amt or params.amount) or 0)
        local res = A.PayCredit(pid, fac, amt, trim(params.why or "verb_pay"), params.acct or "1", params.cen or "1", params.refundable or "0")
        if res == false then return false, "treasury refused payment " .. pid end
        if res == nil then return true, "queued:" .. pid, { queued = true } end
        return true, "paid:" .. pid
    end,
})

A.VerbRegister({
    id = "peace_payment",
    domain = "payments",
    label = "Settle peace tribute",
    desc = "Confirm an agreed wartime peace payment or indemnity",
    positions = { "leader", "envoy" },
    cost = function(_, _, params)
        local amt = tonumber(params and (params.amt or (params.pending and params.pending.credits))) or 0
        return { credits = math.max(0, math.floor(amt)), summary = (amt > 0) and (tostring(math.floor(amt)) .. " Cr tribute") or "terms required" }
    end,
    effect = "Executes a verified peace payment through MD/PeacePayConfirm.",
    emits = { type = "promise", subtype = "peace_pay", vis = "public" },
    requires = function(agent, target, params)
        if type(agent) == "table" and agent.isOwnCrew == true then
            return false, "own crew cannot pay tribute"
        end
        if type(params.pending) == "table" then
            if type(rawget(A, "PeacePayConfirm")) ~= "function" then
                return false, "peace settlement system unavailable"
            end
            return true
        end
        local fac = trim(target or params.fac or "")
        local pid = trim(params.pid or "")
        local amt = math.floor(tonumber(params.amt) or 0)
        if fac == "" or pid == "" or amt < 1 then
            return false, "peace pending record or explicit fac, pid and positive amt required"
        end
        return true
    end,
    execute = function(_, target, params)
        local pid = trim(params.pid or "")
        if type(params.pending) == "table" then
            local ok = A.PeacePayConfirm(params.pending, pid)
            if not ok then return false, "peace terms did not validate" end
            return true, "peace_pay:" .. pid
        end
        local pl = { amt = math.floor(tonumber(params.amt) or 0), fac = trim(target or params.fac or ""), pid = pid, tx = trim(params.tx or pid) }
        local ok, err = emitUi("aic_peace_pay", pl)
        if not ok then return false, err end
        return true, "peace_pay:" .. pid
    end,
})

local VALID_LOAN_OPS = {
    loan_check = true,
    loan_collect = true,
    loan_mark = true,
    loan_seize = true,
    loan_pay = true,
}

A.VerbRegister({
    id = "loan_action",
    domain = "payments",
    label = "Execute loan action",
    desc = "Issue, collect, mark default, seize collateral or check a war loan",
    positions = { "leader", "manager", "governor" },
    cost = function(_, _, params)
        local amt = tonumber(params and params.payload and (params.payload.amt or params.payload.amount)) or 0
        return { credits = math.max(0, math.floor(amt)), summary = "loan ledger" }
    end,
    effect = "Dispatches the loan operation to MD.",
    emits = { type = "trade", subtype = "loan", vis = "faction" },
    requires = function(_, _, params)
        if A.LOAN and A.LOAN.ON == false then return false, "war loans are turned off" end
        local op = low(params.op)
        if not VALID_LOAN_OPS[op] then return false, "invalid loan operation" end
        if type(params.payload) ~= "table" then return false, "loan payload required" end
        return true
    end,
    execute = function(_, _, params, ctx)
        local op = low(params.op)
        if type(ctx.dispatch) == "function" then
            local ok, rec = ctx.dispatch(op, params.payload)
            if ok == false then return false, rec or ("refused " .. op) end
            return true, tostring(rec or op)
        end
        local ok, err = emitUi(op, params.payload)
        if not ok then return false, err end
        return true, op .. ":" .. trim(params.payload.ref or params.payload.fac or "ok")
    end,
})

-- Diplomacy domain (4)
local VALID_DIPLO_KINDS = {
    warn = true, denounce = true, sanction = true, lift_sanction = true,
    aid = true, ceasefire = true, peace = true, war = true,
    ultimatum = true, ally = true,
}

local function canBindDiplomacy(agent, fac)
    if agent.isCouncil == true or low(agent.role) == "council" then return true end
    if type(rawget(A, "RoleAuthority")) == "function" then
        local ok, auth = pcall(A.RoleAuthority, agent.role, fac ~= "" and fac or nil)
        if ok and type(auth) == "table" and auth.binds == "now" then return true end
        if ok and type(auth) == "table" and auth.binds and auth.binds ~= "now" then
            return false, "constitutional ratification required before binding realm"
        end
    end
    return agent.isLeader == true or low(agent.role) == "head_of_state"
end

A.VerbRegister({
    id = "diplo_move",
    domain = "diplomacy",
    label = "Statecraft council move",
    desc = "Commit a formal diplomatic move (sanction, aid, ultimatum, war or peace)",
    positions = { "leader" },
    cost = { credits = 0, cooldown_s = 300, dice = true, summary = "council act" },
    effect = "Dispatches the validated diplomatic move through strat_apply.",
    emits = { type = "war", subtype = "diplomacy", vis = "public" },
    requires = function(agent, target, params)
        local fac = trim(params.fac or agent.fac or "")
        local tgt = trim(target or params.target or "")
        local kind = low(params.kind)
        if fac == "" or tgt == "" or fac == tgt then
            return false, "distinct actor faction and target faction required"
        end
        if not VALID_DIPLO_KINDS[kind] then return false, "unsupported diplomatic move" end
        local canBind, bindWhy = canBindDiplomacy(agent, fac)
        if not canBind then return false, bindWhy or "council authority required" end
        if type(rawget(A, "StratTalksWarLocked")) == "function" then
            local ok, locked = pcall(A.StratTalksWarLocked, fac, tgt, gameNow())
            if ok and locked and (kind == "peace" or kind == "ceasefire") then
                return false, "recent war lock bars peace move"
            end
        end
        return true
    end,
    execute = function(agent, target, params, ctx)
        local fac = trim(params.fac or agent.fac or "")
        local tgt = trim(target or params.target or "")
        local kind = low(params.kind)
        local terms = type(params.terms) == "table" and copyShallow(params.terms) or {
            fac = fac, target = tgt, kind = kind, statement = trim(params.statement or ""),
        }
        if type(ctx.dispatch) == "function" then
            local ok, rec = ctx.dispatch(terms)
            if ok == false then return false, rec or "diplomatic move refused" end
            return true, tostring(rec or (kind .. ":" .. fac .. "->" .. tgt))
        end
        local ok, err = emitUi("strat_apply", terms)
        if not ok then return false, err end
        return true, kind .. ":" .. fac .. "->" .. tgt
    end,
})

A.VerbRegister({
    id = "send_envoy",
    domain = "diplomacy",
    label = "Dispatch diplomatic envoy",
    desc = "Send an envoy with a formal diplomatic note or terms",
    positions = { "leader", "envoy" },
    cost = { credits = 0, cooldown_s = 180, summary = "envoy transit" },
    effect = "Queues and dispatches an envoy via A.EnvoySend.",
    emits = { type = "promise", subtype = "envoy", vis = "public" },
    requires = function(agent, target, params)
        if type(rawget(A, "EnvoySend")) ~= "function" then return false, "envoy lane unavailable" end
        local fac = trim(params.fac or agent.fac or "")
        local tgt = trim(target or params.target or "")
        if fac == "" or tgt == "" or fac == tgt or trim(params.kind) == "" then
            return false, "faction, distinct target, and move kind required"
        end
        if type(params.state or A._strat) ~= "table" then return false, "strategy state not ready" end
        return true
    end,
    execute = function(agent, target, params)
        local st = params.state or A._strat
        local fac = trim(params.fac or agent.fac or "")
        local tgt = trim(target or params.target or "")
        local d = { target = tgt, kind = low(params.kind), statement = trim(params.statement or "") }
        local ok = A.EnvoySend(st, fac, d, tonumber(params.eng) or 0)
        if not ok then return false, "envoy send failed" end
        return true, "envoy:" .. fac .. "->" .. tgt .. ":" .. d.kind
    end,
})

A.VerbRegister({
    id = "treaty_move",
    domain = "diplomacy",
    label = "Accord charter move",
    desc = "Propose, apply council action or serve notice on a realm Accord",
    positions = { "leader", "envoy" },
    cost = { credits = 0, cooldown_s = 300, summary = "treaty charter" },
    effect = "Executes Accord lifecycle actions via aic_treaty.",
    emits = { type = "promise", subtype = "treaty", vis = "public" },
    requires = function(_, _, params)
        if type(rawget(A, "TreatyAvailable")) == "function" then
            local ok, why = A.TreatyAvailable()
            if not ok then return false, why or "accords unavailable" end
        end
        local op = low(params.op or "notice")
        if op ~= "notice" and op ~= "apply" and op ~= "found" then
            return false, "invalid treaty op"
        end
        return true
    end,
    execute = function(agent, target, params)
        local op = low(params.op or "notice")
        if op == "notice" then
            if type(rawget(A, "TreatyGiveNotice")) ~= "function" then return false, "TreatyGiveNotice missing" end
            local ok, msg = A.TreatyGiveNotice(trim(agent.fac or params.fac or ""), trim(target or params.cid or ""))
            if not ok then return false, msg end
            return true, msg or "treaty_notice"
        elseif op == "apply" then
            if type(rawget(A, "TreatyCouncilApply")) ~= "function" then return false, "TreatyCouncilApply missing" end
            local ok, msg = A.TreatyCouncilApply(trim(agent.fac or params.fac or ""), params.decision, params.legal, params.state or A._stratSt)
            if not ok then return false, msg end
            return true, msg or "treaty_apply"
        end
        if type(rawget(A, "TreatyStageFound")) ~= "function" then return false, "TreatyStageFound missing" end
        local ok, msg = A.TreatyStageFound(params.offer)
        if not ok then return false, msg end
        return true, msg or "treaty_found"
    end,
})

-- CLAUDE (Gemini offline) build 989, #175 E4: an AI realm's captain holds a post and fights for it. MD (md/aic_actor_census.xml
-- Ai_defend) orders the ship only if its own realm owns it, with AiLive's own protect order on a time limit; the act is PENDING
-- until MD's receipt (AIChat.ai_order_receipt -> A.VerbConfirmPending / A.VerbDropPending), so nothing is claimed that did not happen.
-- CLAUDE #214 slice B (1143): the verbs an AI realm's captain gives his own ship (MD checks the ship is his realm's)
A.VERB_AI_SHIP_ORDERS = { ai_defend_post = true, ai_intercept = true, ai_withdraw = true }
-- the 2-arg envelope to md/aic_actor_census.xml: the opening screen names the act (aic_ao_key = defend, aic_ao_kx = intercept)
local function aiShipOrder(agent, open, prefix)
    A._aiOrderSeq = (tonumber(A._aiOrderSeq) or 0) + 1
    local key = prefix .. tostring(A._aiOrderSeq) .. "_" .. tostring(math.floor(gameNow()))
    if not AddUITriggeredEvent then return nil, "ui bridge unavailable" end
    local ok, res = pcall(AddUITriggeredEvent, open, tostring(key or ""))
    if ok and res ~= false then ok, res = pcall(AddUITriggeredEvent, "aic_ao_ship", trim(agent.shipId)) end
    if ok and res ~= false then ok, res = pcall(AddUITriggeredEvent, "aic_ao_fac", low(agent.fac)) end
    if ok and res ~= false then ok, res = pcall(AddUITriggeredEvent, "aic_ao_sec", trim(agent.sector)) end
    if not ok or res == false then return nil, (not ok and tostring(res)) or "bridge rejected aic_ao_sec" end
    return key
end
local function aiCaptainOnly(agent)
    if type(agent) ~= "table" or agent.aiShip ~= true then return false, "only an AI realm's captain takes this order" end
    if trim(agent.shipId or "") == "" or trim(agent.sector or "") == "" then return false, "no ship or sector known" end
    if low(agent.fac or "") == "" or low(agent.fac or "") == "player" then return false, "not an AI realm's ship" end
    return true
end

A.VerbRegister({
    id = "ai_defend_post",
    domain = "orders",
    label = "Hold this sector and fight for it",
    desc = "Take up a post where the ship is and engage hostiles within twenty kilometres for a time",
    positions = { "captain" },
    cost = { credits = 0, cooldown_s = 900, summary = "the ship's time" },
    effect = "Orders the captain's own ship to hold its sector and fight; the ship's normal duty resumes after.",
    emits = { type = "combat", subtype = "ai_defend_post", vis = "public" },
    requires = function(agent) return aiCaptainOnly(agent) end,
    execute = function(agent, target, params)
        -- GEMINI REA70-ENVELOPE-1 (#208): pure 2-arg FIFO envelope (no UI-thread ScriptString/ScriptTable allocations).
        local key, err = aiShipOrder(agent, "aic_ao_key", "AD")
        if not key then return false, err end
        return true, "defend:" .. trim(agent.shipId), { pending = true, turn = key }
    end,
})

-- CLAUDE #214 slice B (1143): an AI realm's captain sends his own ship against the hostiles in his sector (vanilla's Attack
-- order through MD Ai_defend_apply act 'intercept': nearest hostile first, the rest after, never the player's ships). PENDING
-- until MD's receipt names the target it really took, or the reason it could not ("nothing hostile in the sector").
A.VerbRegister({
    id = "ai_intercept",
    domain = "orders",
    label = "Attack the hostiles here",
    desc = "Send the ship against the nearest hostile ship in this sector, then the others with it",
    positions = { "captain" },
    cost = { credits = 0, cooldown_s = 900, summary = "the ship's time" },
    effect = "Orders the captain's own ship to attack the hostile ships in its sector; its normal duty resumes when they are gone.",
    emits = { type = "combat", subtype = "ai_intercept", vis = "public" },
    requires = function(agent)
        local ok, why = aiCaptainOnly(agent)
        if ok and A.EmergenceOnlyCommanders and A.EmergenceOnlyCommanders(agent) then return false, "the only hostiles here are the Commander's ships" end   -- #278
        return ok, why
    end,
    execute = function(agent, target, params)
        local key, err = aiShipOrder(agent, "aic_ao_kx", "AX")
        if not key then return false, err end
        return true, "intercept:" .. trim(agent.shipId), { pending = true, turn = key }
    end,
})

-- CLAUDE #214 slice B (1144): an AI realm's captain pulls his own ship out of a sector it cannot hold (MD act 'withdraw':
-- through a gate to a sector his realm holds, else one whose owner will not attack it; vanilla MoveWait with a time limit,
-- then the ship's normal duty resumes). PENDING until MD names where it went, or why it could not ("no safe way out").
A.VerbRegister({
    id = "ai_withdraw",
    domain = "orders",
    label = "Pull the ship back",
    desc = "Take the ship out of this sector through a gate to safer space, and wait there for a time",
    positions = { "captain" },
    cost = { credits = 0, cooldown_s = 900, summary = "the ship's time" },
    effect = "Orders the captain's own ship out to a neighbouring sector its realm holds; its normal duty resumes after.",
    emits = { type = "combat", subtype = "ai_withdraw", vis = "public" },
    requires = function(agent) return aiCaptainOnly(agent) end,
    execute = function(agent, target, params)
        local key, err = aiShipOrder(agent, "aic_ao_kw", "AW")
        if not key then return false, err end
        return true, "withdraw:" .. trim(agent.shipId), { pending = true, turn = key }
    end,
})

-- CLAUDE #214 slice C (1147; measured on 1146: the census found AI station managers in ~15 sectors and not one ever acted - for a
-- war event every verb on a manager's menu was gated off, so emergence skipped him): a station manager whose own sector is
-- attacked by a realm his realm is at war with (or the Xenon/Kha'ak) calls on his realm for warships. The call is a public war
-- event naming his realm as defender: the realm's existing operations planner (OpordOnHostileEvent, its own limits, dice and
-- force checks) decides whether a defensive operation answers it. No ship is invented or moved here.
local function realmAtWar(f, g)
    f, g = low(trim(f or "")), low(trim(g or ""))
    if f == "" or g == "" or f == g then return false end
    if g == "xenon" or g == "khaak" then return true end
    local pic = type(rawget(A, "_strat")) == "table" and A._strat[f] or nil
    for _, w in ipairs(type(pic) == "table" and type(pic.wars) == "table" and pic.wars or {}) do
        if type(w) == "table" and low(trim(w.enemy or "")) == g then return true end
    end
    return false
end
local function protectionAttacker(agent, target, params)
    local p = type(params) == "table" and params or {}
    for _, c in ipairs({ p.attacker or "", p.fac or "", target or "" }) do   -- "" keeps ipairs going past a missing one
        local r = A.VerbRealmId(c)
        if r ~= "" and r ~= "player" and realmAtWar(agent.fac, r) then return r end
    end
end
A.VerbRegister({
    id = "call_for_protection",
    domain = "council",
    label = "Call for protection",
    desc = "Call on your realm for warships to protect your station from the attackers in your sector",
    positions = { "manager" },
    cost = { credits = 0, cooldown_s = 1800, summary = "your standing with your realm" },
    effect = "A public call to the manager's realm; its operations planner decides whether warships answer.",
    emits = { type = "rumour", subtype = "call_for_protection", vis = "public" },
    requires = function(agent, target, params)
        if type(agent) ~= "table" or agent.isManager ~= true or trim(agent.stationId or "") == "" then
            return false, "only a station's manager calls for its protection"
        end
        if type(rawget(A, "OpordMode")) ~= "function" or A.OpordMode() == 0 then return false, "no operations planner to answer" end
        local p = type(params) == "table" and params or {}
        local sec = low(trim(p.sector or p.where or ""))
        if sec == "" or sec ~= low(trim(agent.sector or "")) then return false, "the attack is not in his own sector" end
        if not protectionAttacker(agent, target, params) then return false, "no attacker his realm is at war with" end
        -- 1148 (live 1147: four Pioneers managers in Frontier Edge called within 2 s, each call's war event prompting the next):
        -- once his realm has been called on for this sector, another call adds nothing for half an hour
        local k = low(agent.fac or "") .. "|" .. sec
        local t0 = type(A._protCalled) == "table" and tonumber(A._protCalled[k]) or nil
        if t0 and (gameNow() - t0) < 1800 then return false, "his realm has already been called on for this sector" end
        -- CLAUDE #214 (1159): A._protCalled lives only until a load or UI reload; the call itself is a saved world event
        -- (distress_call, target = his realm, where = the sector), so the saved event bus answers after a load
        local S = rawget(A, "_eventBus")
        local evs = type(S) == "table" and type(S.events) == "table" and S.events or nil
        if evs then
            local okN, busNow = pcall(function() return (A.GameSeconds and A.GameSeconds()) or (GetCurTime and GetCurTime()) end)
            busNow = okN and tonumber(busNow) or nil
            local fac = low(agent.fac or "")
            for i = #evs, math.max(1, #evs - 200), -1 do
                local ev = evs[i]
                if busNow and type(ev) == "table" and ev.subtype == "distress_call" and low(ev.target or "") == fac
                    and low(trim(ev.where or "")) == sec and tonumber(ev.when) and (busNow - tonumber(ev.when)) < 1800 then
                    return false, "his realm has already been called on for this sector"
                end
            end
        end
        return true
    end,
    execute = function(agent, target, params, ctx)
        local att = protectionAttacker(agent, target, params)
        if not att then return false, "no attacker his realm is at war with" end
        local apic = type(rawget(A, "_strat")) == "table" and A._strat[att] or nil
        local attName = (type(apic) == "table" and trim(apic.name or "") ~= "") and trim(apic.name) or att
        if attName == att and A.FacDisplay then
            local okn, nm = pcall(A.FacDisplay, nil, att, "")
            if okn and type(nm) == "string" and trim(nm) ~= "" then attName = trim(nm) end
        end
        local sec, st = trim(agent.sector), trim(agent.station ~= "" and agent.station or "the station")
        local emitFn = rawget(A, "BusEmit")
        if type(emitFn) ~= "function" then return false, "no event bus" end
        local ok = pcall(emitFn, {
            type = "war", subtype = "distress_call", who = att, faction = att, defender = low(agent.fac), target = low(agent.fac),
            where = sec, vis = "public", act = false,
            cause_id = trim((type(ctx) == "table" and ctx.cause_id) or (type(params) == "table" and params.cause_id) or ""),
            what = st .. " in " .. sec .. " calls on its realm for protection against " .. attName,
        })
        if not ok then return false, "the call did not go out" end
        A._protCalled = type(A._protCalled) == "table" and A._protCalled or {}
        A._protCalled[low(agent.fac or "") .. "|" .. low(sec)] = gameNow()
        return true, "calls for protection of " .. st .. " in " .. sec .. " against " .. attName
    end,
})

-- CLAUDE (Gemini offline) build 988, #175 E4: a realm's council answers an event by sitting in session over it. The session is the
-- real strategy council (aic_strategy: its convening rules, dice, constitution and ratification decide any war, peace, sanction or
-- aid); this verb only puts the matter before it (StratEngage on the council's own realm), so authority stays in one place.
-- build 1019 (#175): the pressure a session adds - enough to reach the sitting threshold, never less than 20, never past 100
local function sessionPressure(fac)
    local st, cfg = rawget(A, "_stratSt"), rawget(A, "STRAT_CFG")
    local p = type(st) == "table" and type(st.pressure) == "table" and tonumber(st.pressure[fac]) or 0
    local thresh = type(cfg) == "table" and tonumber(cfg.thresh) or 50
    return math.max(20, math.min(100, math.ceil(thresh - p)))
end
-- true / false, why from the real scheduler (StratMayConvene) with the session's pressure added; nil when it is not loaded
local function councilWouldSit(fac)
    local may = rawget(A, "StratMayConvene")
    local st = rawget(A, "_stratSt")
    if type(may) ~= "function" or type(st) ~= "table" then return nil end
    local p = type(st.pressure) == "table" and tonumber(st.pressure[fac]) or 0
    local sim = setmetatable({ pressure = { [fac] = math.min(100, p + sessionPressure(fac)) } }, { __index = st })
    local ok, a, b = pcall(may, sim, fac, gameNow())
    if not ok then return nil end
    return a == true, b
end

A.VerbRegister({
    id = "council_session",
    domain = "council",
    label = "Call the council into session",
    desc = "Summon the realm's council to deliberate on this event and decide the realm's answer",
    positions = { "leader" },
    cost = { credits = 0, cooldown_s = 600, summary = "the council's time" },
    effect = "Puts the event before the realm's council so it convenes on it; the council itself decides any move.",
    emits = { type = "promise", subtype = "council_session", vis = "faction" },
    requires = function(agent, target, params)
        local cfg = rawget(A, "STRAT_CFG")
        if type(cfg) == "table" and cfg.enabled == false then return false, "faction councils are off" end
        if rawget(A, "_stratCfgPending") == true then return false, "council settings loading" end
        if type(rawget(A, "StratEngage")) ~= "function" then return false, "council system unavailable" end
        if not (type(agent) == "table" and agent.isCouncil == true) then return false, "only a realm's council sits in session" end
        local fac = low(agent.fac or "")
        if fac == "" or fac == "player" then return false, "no realm council here" end
        if trim(params.body or params.reason or "") == "" then return false, "the matter before the council is required" end
        -- build 990 (live 989: the Terran council 'called into session' was 'spaced (last council 56 min ago)' and never sat): offered
        -- only when the council could really sit now, so the receipt never claims a session that will not happen
        -- (only the spacing since its last sitting - a session exists to RAISE the pressure, so the pressure threshold is not asked)
        local st = rawget(A, "_stratSt")
        local last = type(st) == "table" and type(st.last) == "table" and tonumber(st.last[fac]) or nil
        local spacing = type(cfg) == "table" and tonumber(cfg.spacing) or nil
        if last and spacing and (gameNow() - last) < spacing then
            return false, "the council sat " .. math.floor((gameNow() - last) / 60) .. " min ago"
        end
        -- build 1019 (#175 finding 988-990 P2: 'session:argon' at pressure 0 while the scheduler refused at 20/50): ask the real
        -- scheduler whether the council would sit with the session's pressure added
        local may, why = councilWouldSit(fac)
        if may == false then return false, "the council cannot sit now (" .. tostring(why) .. ")" end
        return true
    end,
    execute = function(agent, target, params)
        local cfg = rawget(A, "STRAT_CFG")
        if type(cfg) == "table" and cfg.enabled == false then return false, "faction councils are off" end
        if rawget(A, "_stratCfgPending") == true then return false, "council settings loading" end
        local fac = low(agent.fac or "")
        local matter = trim(params.body or params.reason or "")
        -- build 1019: calling the council into session raises its pressure to the sitting threshold (at least +20), and the
        -- receipt is given only when the scheduler has really queued the council
        local ok = A.StratEngage(fac, sessionPressure(fac), "the council was called into session: " .. matter)
        if not ok then return false, "the council could not be called into session now" end
        local st = rawget(A, "_stratSt")
        if not (type(st) == "table" and type(st.queue) == "table" and st.queue[fac]) then
            return false, "the matter is before the council, but it cannot sit yet"
        end
        return true, "session:" .. fac
    end,
})

A.VerbRegister({
    id = "petition_or_denounce",
    domain = "diplomacy",
    label = "Petition or denounce",
    desc = "Raise a formal political petition or apply diplomatic pressure on an actor",
    positions = { "leader", "envoy", "governor", "manager", "officer", "captain" },
    cost = { credits = 0, cooldown_s = 180, summary = "political weight" },
    effect = "Files an accord petition or adjusts council engagement toward the target realm.",
    emits = { type = "insult", subtype = "petition_or_denounce", vis = "faction" },
    requires = function(_, target, params)
        if type(params.petition) == "table" then
            return type(rawget(A, "TreatyPetitionFiled")) == "function" and type(params.retain) == "function",
                "petition handler or retain callback missing"
        end
        local tgt = trim(target or params.fac or "")
        local body = trim(params.body or params.reason or "")
        if tgt == "" or body == "" then return false, "target faction and factual ground required" end
        return true
    end,
    execute = function(agent, target, params, ctx)
        if type(params.petition) == "table" then
            local ok, why = A.TreatyPetitionFiled(params.petition, params.retain)
            if not ok then return false, why end
            return true, "petition:" .. tostring(params.petition.id or "filed")
        end
        local tgt = trim(target or params.fac or "")
        local reason = trim(params.body or params.reason or "")
        if type(ctx.dispatch) == "function" then
            local ok, rec = ctx.dispatch({ target = tgt, delta = tonumber(params.delta) or -5, reason = reason })
            if ok == false then return false, rec or "denounce refused" end
            return true, tostring(rec or ("denounce:" .. tgt))
        end
        if type(rawget(A, "StratEngage")) == "function" then
            -- CLAUDE (Gemini offline) build 978 (live 976/977: every denunciation was "ignored" - it passed -5, and StratEngage
            -- takes only a positive pressure): a denunciation presses the DENOUNCED realm's council to convene and answer it
            -- (5-25, default 10), and is the council grievance the coalition wave counts (#173: grievance only from council acts)
            local tf = A.VerbRealmId(tgt)
            local actorFac = low(type(agent) == "table" and (agent.fac or "") or "")
            local amt = math.max(5, math.min(25, math.floor(math.abs(tonumber(params.delta) or 10))))
            -- build 983 (live 982: "ministry denounced you"): the realm's own name from its strategy picture
            local pic = type(rawget(A, "_strat")) == "table" and A._strat[actorFac] or nil
            local who = (actorFac ~= "" and ((type(pic) == "table" and trim(pic.name or "") ~= "" and trim(pic.name)) or actorFac)) or "a realm"
            local ok = A.StratEngage(tf, amt, who .. " denounced you: " .. reason)
            if not ok then return false, "council engagement ignored (" .. tgt .. ")" end
            -- review #175 P2 (build 982): only a realm COUNCIL's denunciation is a coalition grievance (#173 3.3), never a manager's
            if actorFac ~= "" and type(agent) == "table" and agent.isCouncil == true
                and type(rawget(A, "CoalitionWaveRecordGrievance")) == "function" then
                pcall(A.CoalitionWaveRecordGrievance, actorFac, tf, "denounce")
            end
            -- CLAUDE #214 slice B (1142): a denunciation is said in public - the receipt names the denounced realm in words, and
            -- recordAct emits it public (live 1136: four council denunciations went out "faction" and were never heard)
            local tpic = type(rawget(A, "_strat")) == "table" and A._strat[tf] or nil
            local tname = (type(tpic) == "table" and trim(tpic.name or "") ~= "") and trim(tpic.name) or nil
            if not tname and A.FacDisplay then
                local okn, nm = pcall(A.FacDisplay, nil, tf, "")
                if okn and type(nm) == "string" and trim(nm) ~= "" then tname = trim(nm) end
            end
            return true, "denounces " .. (tname or tf)
        end
        return false, "no diplomatic pressure sink available"
    end,
})

-- Appointments domain (4)
A.VerbRegister({
    id = "appoint_confirm",
    domain = "appointments",
    label = "Confirm acting billet holder",
    desc = "Confirm an acting officer in their command billet",
    positions = { "leader", "governor" },
    cost = { credits = 0, cooldown_s = 0, summary = "command billet" },
    effect = "Confirms occupant via A.AppointConfirmLive.",
    emits = { type = "appointment", subtype = "confirm", vis = "faction" },
    requires = function(_, target, params)
        local bid = trim(target or params.billetId or "")
        if bid == "" then return false, "billet id required" end
        if type(rawget(A, "AppointConfirmLive")) ~= "function" then return false, "appointment system unavailable" end
        return true
    end,
    execute = function(_, target, params)
        local bid = trim(target or params.billetId or "")
        local ok, why = A.AppointConfirmLive(bid, params.rank)
        if not ok then return false, why end
        return true, "confirm:" .. bid
    end,
})

A.VerbRegister({
    id = "appoint_replace",
    domain = "appointments",
    label = "Replace billet holder",
    desc = "Post a new officer into a billet, relieving the acting holder",
    positions = { "leader", "governor" },
    cost = { credits = 0, cooldown_s = 0, summary = "command relief" },
    effect = "Posts replacement officer via A.AppointReplaceLive.",
    emits = { type = "appointment", subtype = "replace", vis = "faction" },
    requires = function(_, target, params)
        local bid = trim(target or params.billetId or "")
        if bid == "" or type(params.officer) ~= "table" then
            return false, "billet id and replacement officer table required"
        end
        if type(rawget(A, "AppointReplaceLive")) ~= "function" then return false, "appointment system unavailable" end
        return true
    end,
    execute = function(_, target, params)
        local bid = trim(target or params.billetId or "")
        local ok, why = A.AppointReplaceLive(bid, params.officer, params.rank, params.acting)
        if not ok then return false, why end
        return true, "replace:" .. bid .. ":" .. tostring(params.officer.name or "officer")
    end,
})

A.VerbRegister({
    id = "gov_seat_captain",
    domain = "appointments",
    label = "Seat captain on civil vessel",
    desc = "Governor appoints best qualified crew pilot to command a civilian hull",
    positions = { "governor" },
    cost = { credits = 0, cooldown_s = 60, summary = "governor warrant" },
    effect = "Dispatches crew promotion through A.GovSeatConfirm.",
    emits = { type = "appointment", subtype = "seat_captain", vis = "faction" },
    requires = function(_, _, params)
        if A.GOVSEAT and tonumber(A.GOVSEAT.mode) == 0 then
            return false, "governor seating is turned off"
        end
        if type(params.pending) ~= "table" then return false, "pending seat table required" end
        if type(rawget(A, "GovSeatConfirm")) ~= "function" then return false, "gov seat system unavailable" end
        return true
    end,
    execute = function(_, _, params)
        local ok, msg = A.GovSeatConfirm(params.pending, params.pid)
        if not ok then return false, msg end
        return true, "seat:" .. tostring(params.pending.idc or params.pending.tx or "ok")
    end,
})

A.VerbRegister({
    id = "gov_office_action",
    domain = "appointments",
    label = "Appoint or dismiss state office",
    desc = "Assign or dismiss a realm governor or state official",
    positions = { "leader" },
    cost = { credits = 0, cooldown_s = 300, summary = "state office" },
    effect = "Dispatches gov_appoint or gov_dismiss to MD.",
    emits = { type = "appointment", subtype = "office", vis = "public" },
    requires = function(_, _, params)
        local op = low(params.op)
        if op ~= "gov_appoint" and op ~= "gov_dismiss" then
            return false, "op must be gov_appoint or gov_dismiss"
        end
        if type(params.payload) ~= "table" then return false, "office payload required" end
        return true
    end,
    execute = function(_, _, params, ctx)
        local op = low(params.op)
        if type(ctx.dispatch) == "function" then
            local ok, rec = ctx.dispatch(op, params.payload)
            if ok == false then return false, rec or ("refused " .. op) end
            return true, tostring(rec or op)
        end
        local ok, err = emitUi(op, params.payload)
        if not ok then return false, err end
        return true, op .. ":" .. trim(params.payload.fac or params.payload.id or "ok")
    end,
})

-- Sabotage & espionage domain (3)
A.VerbRegister({
    id = "steal_blueprint",
    domain = "sabotage",
    label = "Steal blueprint design",
    desc = "Task an agent to recover an eligible design from a target power",
    positions = { "spy", "leader" },
    cost = function(_, _, params)
        local amt = tonumber(params and params.spec and params.spec.cost) or 0
        return { credits = math.max(0, math.floor(amt)), cooldown_s = 600, gov_cat = "espionage", dice = true, summary = "covert task" }
    end,
    effect = "Starts a tracked industrial espionage task via A.BlueprintStartTask.",
    emits = { type = "rumour", subtype = "blueprint_theft", vis = "secret" },
    requires = function(_, _, params)
        if type(rawget(A, "BlueprintEnabled")) ~= "function" or not A.BlueprintEnabled() then
            return false, "industrial espionage is switched off"
        end
        if type(rawget(A, "BlueprintStartTask")) ~= "function" then
            return false, "blueprint system unavailable"
        end
        if type(params.spec) ~= "table" then return false, "blueprint task spec required" end
        return true
    end,
    execute = function(_, _, params)
        local res = A.BlueprintStartTask(params.spec, params.opts)
        if type(res) ~= "table" or not res.ok then
            return false, (type(res) == "table" and (res.why or res.reason)) or "blueprint task refused"
        end
        return true, "blueprint:" .. tostring(res.id or (params.spec and params.spec.ware) or "started")
    end,
})

A.VerbRegister({
    id = "spy_collect",
    domain = "sabotage",
    label = "Task spy intelligence order",
    desc = "Order an espionage asset to collect intelligence or trace an officer file",
    positions = { "spy", "leader" },
    cost = { credits = 0, cooldown_s = 300, gov_cat = "espionage", dice = true, summary = "spy order" },
    effect = "Validates spy order via A.SpyOrderOf and dispatches covert assignment.",
    emits = { type = "rumour", subtype = "spy_collect", vis = "secret" },
    requires = function(_, target, params, ctx)
        local tgt = trim(target or params.target or "")
        if tgt == "" then return false, "target faction required" end
        if type(rawget(A, "SpyOrderOf")) ~= "function" then return false, "spy order parser unavailable" end
        local ord = A.SpyOrderOf(params.order)
        if not ord then return false, "invalid spy order token" end
        if type(params.dispatch) ~= "function" and type(ctx.dispatch) ~= "function" and type(rawget(A, "SpyAssign")) ~= "function" then
            return false, "spy dispatcher unavailable"
        end
        return true
    end,
    execute = function(_, target, params, ctx)
        local ord = A.SpyOrderOf(params.order)
        local fn = params.dispatch or ctx.dispatch or A.SpyAssign
        local ok, rec = fn(ord, trim(target or params.target or ""), params)
        if ok == false then return false, rec or "spy assignment refused" end
        return true, tostring(rec or ("spy:" .. ord.k .. (ord.dom and (":" .. ord.dom) or "")))
    end,
})

A.VerbRegister({
    id = "sabotage_panel",
    domain = "sabotage",
    label = "Sabotage station panel",
    desc = "Trigger a live covert station panel disruption once sabotage slice is armed",
    positions = { "spy" },
    cost = { credits = 0, cooldown_s = 600, gov_cat = "espionage", dice = true, summary = "covert risk" },
    effect = "Validates panel type via A.SabotageNormalizeType and invokes live covert dispatcher.",
    emits = { type = "insult", subtype = "sabotage", vis = "secret" },
    requires = function(_, target, params, ctx)
        local tgt = trim(target or params.stationId or "")
        if tgt == "" then return false, "target station required" end
        if type(rawget(A, "SabotageNormalizeType")) ~= "function" or not A.SabotageNormalizeType(params.panelType) then
            return false, "invalid sabotage panel type"
        end
        if params.authorized ~= true then return false, "covert authorization required" end
        -- Never trigger dev-only /hackpanel probes from autonomous agents; require real live dispatcher.
        if type(params.dispatch) ~= "function" and type(ctx.dispatch) ~= "function" then
            return false, "sabotage execution slice not armed"
        end
        return true
    end,
    execute = function(_, target, params, ctx)
        local ptype = A.SabotageNormalizeType(params.panelType)
        local fn = params.dispatch or ctx.dispatch
        local ok, rec = fn(trim(target or params.stationId or ""), ptype, params)
        if ok == false then return false, rec or "sabotage refused" end
        return true, tostring(rec or ("sabotage:" .. ptype))
    end,
})

-- Rumours & gossip domain (2)
A.VerbRegister({
    id = "spread_rumour",
    domain = "rumours",
    label = "Spread political rumour",
    desc = "Plant a story among neighbouring factions to shift reputation",
    positions = { "spy", "envoy", "leader", "governor", "manager", "officer", "captain" },
    cost = { credits = 0, cooldown_s = 300, summary = "whisper network" },
    effect = "Queues and spreads a whisper story via A.RumourNote / A.RumourAgreed.",
    emits = { type = "rumour", subtype = "whisper", vis = "public" },
    requires = function(_, _, params)
        if not (A.RUMOURS and A.RUMOURS.on == true) then
            return false, "whisper campaigns are switched off"
        end
        if type(rawget(A, "RumourNote")) ~= "function" then return false, "rumour system unavailable" end
        if trim(params.token) == "" or trim(params.text) == "" then
            return false, "conversation token and story text required"
        end
        return true
    end,
    execute = function(agent, _, params)
        local tok = trim(params.token)
        local o = A.RumourNote(tok, safeWhoName(agent), trim(params.text))
        if not o then return false, "story did not parse as a clear spreadable rumour" end
        if params.agreed == true and type(rawget(A, "RumourAgreed")) == "function" then
            local r = A.RumourAgreed(tok, params.card, trim(params.why or "verb"))
            if r and r.id then return true, "rumour:" .. tostring(r.id) end
        end
        return true, "rumour_queued:" .. tostring(o.about or "realm")
    end,
})

A.VerbRegister({
    id = "share_gossip",
    domain = "rumours",
    label = "Log crew or sector gossip",
    desc = "Pass on an observed incident or crew tale along real travel links",
    positions = { "captain", "officer", "manager", "governor", "envoy", "spy", "leader" },
    cost = { credits = 0, cooldown_s = 60, summary = "talk" },
    effect = "Records gossip and notifies E2 event bus via A.GossipNote.",
    emits = { type = "rumour", subtype = "gossip", vis = "local" },
    requires = function(_, _, params)
        if type(rawget(A, "GossipNote")) ~= "function" then return false, "gossip system unavailable" end
        if trim(params.token) == "" or type(params.ctx) ~= "table" or trim(params.text) == "" then
            return false, "token, speaker context, and text required"
        end
        return true
    end,
    execute = function(_, _, params)
        A.GossipNote(trim(params.token), params.ctx, params.card, params.felt, params.told, trim(params.text), params.opsec)
        return true, "gossip:" .. trim(params.token)
    end,
})

log("aic_verbs.lua loaded")
