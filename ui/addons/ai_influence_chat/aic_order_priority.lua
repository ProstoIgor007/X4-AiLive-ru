-- CODEX: command chronology facts. These labels do not grant engine authority.
AI_Influence = AI_Influence or {}
local A = AI_Influence
local function ordinal(v)
    local n = tonumber(v)
    if not n or n ~= n or n < 0 or n > 9007199254740991 or n ~= math.floor(n) then return nil end
    return n
end
local function bit(v) local n = ordinal(v); return (n == 0 or n == 1) and n or nil end
function A.OrderPriorityMode()
    local v = A.MD_TUNE and A.MD_TUNE.orderpriority
    if v == nil then
        -- A saved OFF has not reached Lua during native startup.
        return (RegisterEvent and not A._tuneLoaded) and 0 or 1
    end
    return tonumber(v) == 1 and 1 or 0
end
-- CODEX order priority: a proof belongs to a backend-selected step, never a
-- field the model can put in its reply. The engine still rechecks its ordinal.
local repeatProof = setmetatable({}, { __mode = "k" })
function A.OrderPriorityReplacement(step, ctx, id)
    if type(step) ~= "table" then return nil end
    repeatProof[step] = nil
    if A.OrderPriorityMode() ~= 1 or not ctx or not ctx._reviewPriority then return nil end
    local auth = ordinal(ctx._reviewPriority.auth)
    if not auth or auth == 0 then return nil end
    local function prove(p)
        p = type(p) == "table" and A.OrderPriorityFacts(p.max, p.standing, p.unknown, p.lock) or nil
        if p and p.max > 0 and auth > p.max and p.standing == 0 and p.unknown == 0 and p.lock == 0 then
            repeatProof[step] = p.max
            return p.max
        end
    end
    if tostring(id) == ctx._reviewShip then return prove(ctx._reviewPriority.own) end
    for _, o in ipairs(A.AuthChainUnder and A.AuthChainUnder(ctx) or {}) do
        if tostring(o.id) == tostring(id) then return prove(o.census and o.census.priority) end
    end
    -- Native formation reports use the same immutable MD ordinal. No corps
    -- billet is required merely to command the ship's actual native formation.
    for entry in tostring(ctx.fleet or ""):gmatch("([^;]+)") do
        local ship = entry:match("^%s*(%S+)")
        -- The wire uses square brackets, distinct from ordinary prose tags.
        local direct = entry:match("order=%S+.- EARLIER DIRECT TASK: this mission takes precedence %[direct=(%d+)%]")
        local n = ordinal(direct)
        if ship == tostring(id) and n and n > 0 and auth > n then repeatProof[step] = n; return n end
    end
end
function A.OrderPriorityExpected(step)
    local n = repeatProof[step]; repeatProof[step] = nil
    return n
end
function A.OrderPriorityFacts(maximum, standing, unknown, locked)
    local m, s, u, l = ordinal(maximum), bit(standing), bit(unknown), bit(locked)
    if m == nil or s == nil or u == nil or l == nil then return nil end
    return { max = m, standing = s, unknown = u, lock = l }
end
function A.OrderPriorityReview(f)
    if type(f) ~= "table" then return nil end
    local auth = ordinal(f.pauthority)
    local own = A.OrderPriorityFacts(f.pmax, f.pstanding, f.punknown, f.plock)
    if auth == nil or not own then return nil end
    local direct = tostring(f.pdirect or "")
    local age = tonumber(f.pdirectage)
    if own.max == 0 or not direct:match("^[%a][%w_]*$") then direct = nil end
    if not age or age < 0 or age == math.huge or age ~= age then age = nil end
    local heldUnknown = {}
    for id in tostring(f.pheld or ""):gmatch("[^,]+") do
        if id:match("^%u%u%u%-%d%d%d$") then heldUnknown[id] = true end
    end
    return { auth = auth, own = own, direct = direct, age = age, heldUnknown = heldUnknown }
end
function A.OrderPriorityTag(c, ctx)
    local p = type(c) == "table" and c.priority
    if type(p) ~= "table" then return c and c.pt and " PLAYER-TASKED" or "" end
    if p.lock == 1 then return " ORDER-CONFLICT: immediate safety or paid work takes precedence" end
    if p.standing == 1 then return " ORDER-CONFLICT: the player's standing instruction remains in force" end
    if p.unknown == 1 then return " ORDER-CONFLICT: current orders cannot be confirmed; seek clarification before replacing them" end
    if p.max > 0 then
        local auth = ctx and ctx._reviewPriority and ctx._reviewPriority.auth
        if A.OrderPriorityMode() == 1 and ordinal(auth) and auth > p.max then
            return " EARLIER DIRECT TASK: this mission takes precedence"
        end
        return " ORDER-CONFLICT: direct orders take precedence; seek clarification"
    end
    return ""
end
function A.OrderPriorityBlock(ctx)
    if not (ctx and ctx._reviewPriority) then return "" end
    local p = ctx._reviewPriority
    local own = A.OrderPriorityTag({ priority = p.own }, ctx)
    if p.direct and (p.own.lock == 1 or p.own.standing == 1 or p.own.unknown == 1
        or A.OrderPriorityMode() ~= 1 or p.auth <= p.own.max) then
        local words = A.ORDER_WORDS and A.ORDER_WORDS[p.direct]
        local subject = words and ("the " .. words .. " order") or "the active order"
        local when = p.age and (" " .. math.floor(p.age) .. " seconds ago") or ""
        own = own .. ". The Commander gave " .. subject .. when .. ". It remains in force until it ends or the Commander changes it."
    end
    return "\nORDER PRIORITY: " .. (A.OrderPriorityMode() == 1
        and "A newer authorized mission may replace a proven earlier ordinary direct task."
        or "Direct player tasks take precedence over missions through the chain.")
        .. " Later direct orders, standing instructions, immediate safety and paid work remain protected."
        .. " An ORDER-CONFLICT is not a refusal of your mission or a completed task: keep that ship's orders,"
        .. " report the conflict to your superior and continue useful work with other available ships."
        .. " Remembered words do not establish which orders are in force. YOUR OWN SHIP:"
        .. own
end
function A.PriorityDoctrineText(d)
    local text = tostring(d and d.text or "")
    if d and d.id == "chain" and A.OrderPriorityMode() == 1 then
        local old = "A direct order from the player overrides any other officer's order - obey it and tell the officer it affects."
        local new = "For the player's forces, a newer authorized mission through the chain may replace a proven earlier ordinary direct task."
            .. " Preserve later direct orders and standing instructions; if priority is uncertain, keep the orders in force and report the conflict up the chain."
        local start, stop = text:find(old, 1, true)
        if start then text = text:sub(1, start - 1) .. new .. text:sub(stop + 1) end
    end
    return text
end
-- GEMINI BES-511: every priority-guarded step (all verbs except rename/callsign/formation) targeting an
-- unchanged conflict in pheld is held before dispatch, and an unchanged conflict-stalled review is held
-- before spending another cat=plans model call until a dependency (mandate, plan, phase, pheld, or ship availability) changes.
local PRIORITY_EXEMPT = { rename = true, callsign = true, formation = true }
function A.OrderPriorityHoldStep(verb, id, ctx)
    local v = tostring(verb or ""):lower()
    if v == "" or PRIORITY_EXEMPT[v] then return false end
    local held = ctx and ctx._reviewPriority and ctx._reviewPriority.heldUnknown
    return type(held) == "table" and held[tostring(id or "")] == true
end
function A.PlanReviewConflictDeps(f, ctx)
    f = type(f) == "table" and f or {}
    local p = ctx and ctx._reviewPriority
    local ownTag = p and A.OrderPriorityTag({ priority = p.own }, ctx) or ""
    local selfStr = tostring(f.self or "")
    local selfIdle = selfStr:find("IDLE", 1, true) ~= nil
    local ownBlocked = (ownTag:find("ORDER-CONFLICT", 1, true) ~= nil)
        or (not p and not selfIdle and selfStr ~= "" and selfStr ~= "none")
    local allBlocked = ownBlocked
    local ships, seen = {}, {}
    for entry in tostring(f.roster or ""):gmatch("([^;]+)") do
        local id = entry:match("^%s*(%u%u%u%-%d%d%d)%s")
        if id and not seen[id] then
            seen[id] = true
            local idle = entry:find(" IDLE", 1, true) ~= nil
            local bucket = entry:find("ORDER%-CONFLICT") and "CONFLICT"
                or (entry:find("PLAYER%-TASKED") and "PT")
                or (entry:find("EARLIER DIRECT TASK") and "EARLIER")
                or "FREE"
            if bucket == "FREE" or bucket == "EARLIER" then allBlocked = false end
            ships[#ships + 1] = id .. ":" .. (idle and "1" or "0") .. ":" .. bucket
        end
    end
    for _, o in ipairs(ctx and A.AuthChainUnder and A.AuthChainUnder(ctx) or {}) do
        local id = tostring(o.id or "")
        if id ~= "" and not seen[id] then
            seen[id] = true
            local c = o.census or {}
            local tag = A.OrderPriorityTag(c, ctx)
            local held = p and p.heldUnknown and p.heldUnknown[id] == true
            local bucket = (held or tag:find("ORDER-CONFLICT", 1, true)) and "CONFLICT"
                or (tag:find("PLAYER-TASKED", 1, true) and "PT")
                or (tag:find("EARLIER DIRECT TASK", 1, true) and "EARLIER")
                or "FREE"
            if bucket == "FREE" or bucket == "EARLIER" then allBlocked = false end
            ships[#ships + 1] = id .. ":" .. (c.idle and "1" or "0") .. ":" .. bucket
        end
    end
    table.sort(ships)
    local key = table.concat({
        tostring(f.cmdid or ""), tostring(f.cmdrseed or ""), tostring(f.mid or ""), tostring(f.mt or ""),
        tostring(f.plan or ""), tostring(f.req or ""), tostring(f.opphase or ""), tostring(f.opstate or ""),
        tostring(f.opdrafts or ""), tostring(f.pauthority or ""), tostring(A.OrderPriorityMode()),
        (selfIdle and "1" or "0") .. ":" .. ownTag, table.concat(ships, ","),
    }, "|")
    return key, allBlocked and #ships > 0
end
function A.PlanReviewConflictHeld(cmdid, f, ctx)
    if type(f) ~= "table" or cmdid == "" then return false end
    if tostring(f.fresh or "") == "1" or tostring(f.opdrafts or "") ~= "" or tostring(f.opstate or "") == "1" then
        return false
    end
    local held = ctx and ctx._reviewPriority and ctx._reviewPriority.heldUnknown
    local deps, allBlocked = A.PlanReviewConflictDeps(f, ctx)
    A._conflictLastDeps = A._conflictLastDeps or {}
    if not (type(held) == "table" and next(held) ~= nil) then
        if A._conflictStalled then A._conflictStalled[cmdid] = nil end
        A._conflictLastDeps[cmdid] = deps
        return false
    end
    if allBlocked or (A._conflictStalled and A._conflictStalled[cmdid] == deps) then
        return true, tostring(f.pheld or "")
    end
    A._conflictLastDeps[cmdid] = deps
    return false
end
function A.PlanReviewRecordHold(cmdid, f, ctx)
    if cmdid == "" or type(f) ~= "table" then return end
    A._conflictStalled = A._conflictStalled or {}
    A._conflictStalled[cmdid] = (A.PlanReviewConflictDeps(f, ctx))
end
function A.OrderPriorityOnOutcome(params)
    local s = tostring(params or "")
    local cmdid = s:match("cmdid=([^|]*)") or ""
    local auto = s:match("auto=([^|]*)") or ""
    if cmdid == "" or auto ~= "1" then return end
    local lines = s:match("|lines=(.*)$") or ""
    local accepted, skipped = 0, 0
    for step in lines:gmatch("([^;]+)") do
        local st = step:match("^%s*[^:]+:%s*([%u_]+)%f[%W]")
        if st == "ACCEPTED" then accepted = accepted + 1
        elseif st == "SKIPPED" then skipped = skipped + 1 end
    end
    if accepted > 0 then
        if A._conflictStalled then A._conflictStalled[cmdid] = nil end
    elseif skipped > 0 and A._conflictLastDeps and A._conflictLastDeps[cmdid] then
        A._conflictStalled = A._conflictStalled or {}
        A._conflictStalled[cmdid] = A._conflictLastDeps[cmdid]
    end
end
if RegisterEvent then
    RegisterEvent("AIChat.order_outcome", function(_, params) pcall(A.OrderPriorityOnOutcome, params) end)
end
if DebugError then DebugError("[AICHAT][PRIORITY] aic_order_priority.lua loaded") end
