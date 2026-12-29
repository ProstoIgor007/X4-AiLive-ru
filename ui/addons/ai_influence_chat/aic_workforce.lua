-- aic_workforce.lua - SPEC-WORKFORCE-MIGRATION-1 S1: conserved same-race workforce migration,
-- sector appeal tracking, governor civil policy choices, fog-of-war getters, Estate & News hooks.
--
-- MD (md/aic_workforce_migration.xml) evaluates each eligible sector 1/sec, tracks real food/medical
-- supply, patrols vs hostiles/war, active outbreaks, housing headroom and governor policy, and
-- executes strict same-race conserved transfers with readback rollback and <= 2%/h + >50 floor.
-- Read-only getters apply fog of war INSIDE the getter and return defensive copies only.
-- Its own file: aic_governor.lua / aic_uix.lua are near/past size limits. Strictly ASCII.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][WORKFORCE] " .. tostring(m)) end end

A.WORKFORCE = A.WORKFORCE or {}
if A.WORKFORCE.mode == nil then A.WORKFORCE.mode = 1 end   -- 1 = PLAYER SECTORS ONLY (default), 2 = ALL SECTORS, 0 = OFF

A.WORKFORCE_NEWS_THRESH = 10
A.WORKFORCE_NEWS_COOL_S = 21600      -- 6 game hours per corridor
A.WORKFORCE_WINDOW_30D_S = 2592000   -- 30 game days for monthly totals
A.WORKFORCE_MOVES_CAP = 200

local TOKEN = "aic_workforce"

local function emitUi(ctrl, payload, customEmit)
    if type(customEmit) == "function" then
        local ok, res = pcall(customEmit, "ai_influence", ctrl, payload)
        return ok and res ~= false
    end
    if type(A.EmitUi) == "function" then
        return A.EmitUi(ctrl, payload) == true
    end
    local add = rawget(_G, "AddUITriggeredEvent")
    if type(add) ~= "function" then return false end
    local c = tostring(ctrl or "")
    if c == "" then return false end
    local tp = type(payload)
    if tp == "table" then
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
        return add("aic_rgo", c) ~= false
    elseif tp == "string" then
        add("aic_rk", ""); add("aic_rs", payload); return add("aic_rgo", c) ~= false
    elseif tp == "number" then
        add("aic_rn", "", payload); return add("aic_rgo", c) ~= false
    elseif tp == "boolean" then
        add("aic_rb", "", payload); return add("aic_rgo", c) ~= false
    end
    return add("aic_rgo", c) ~= false
end

A.WORKFORCE_POLICIES = {
    generous  = { id = "generous",  bonus = 12,  label = "Generous rations and open docks" },
    welcoming = { id = "welcoming", bonus = 8,   label = "Welcoming quarters and steady rations" },
    balanced  = { id = "balanced",  bonus = 0,   label = "Balanced rations and dues" },
    strict    = { id = "strict",    bonus = -8,  label = "Strict levies and tight rations" },
    squeeze   = { id = "squeeze",   bonus = -16, label = "Harsh dues and ration cuts" },
}

local POLICY_WORDS = {
    { "squeeze",   "harsh dues" },
    { "squeeze",   "ration cuts" },
    { "squeeze",   "cut rations" },
    { "squeeze",   "heavy levies" },
    { "squeeze",   "squeeze the stations" },
    { "squeeze",   "squeeze workers" },
    { "strict",    "strict levies" },
    { "strict",    "tight rations" },
    { "strict",    "strict rations" },
    { "strict",    "trim rations" },
    { "generous",  "generous rations" },
    { "generous",  "open docks" },
    { "generous",  "attract workers" },
    { "generous",  "draw workers" },
    { "welcoming", "better rations" },
    { "welcoming", "lower dues" },
    { "welcoming", "welcoming quarters" },
    { "welcoming", "steady rations" },
    { "welcoming", "improve housing" },
    { "balanced",  "balanced rations" },
    { "balanced",  "balanced dues" },
    { "balanced",  "standard rations" },
    { "balanced",  "fair rations" },
}

local function trim(s)
    return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function normSec(s)
    s = trim(s):lower():gsub("[%.!;,]+$", "")
    s = s:gsub("^the ", ""):gsub("%s+sector$", "")
    return s
end

local function normFac(f)
    return trim(f):lower()
end

local function int(v)
    local n = tonumber(v) or 0
    if n >= 0 then return math.floor(n) end
    return math.ceil(n)
end

local function clamp(n, lo, hi)
    if n < lo then return lo end
    if n > hi then return hi end
    return n
end

local function trunc(n)
    if n >= 0 then return math.floor(n) end
    return math.ceil(n)
end

local function gameNow()
    local ok, t = pcall(function() return A.GameSeconds and A.GameSeconds() end)
    if ok and tonumber(t) then return math.max(0, math.floor(tonumber(t))) end
    local okC, gt = pcall(function() return GetCurTime and GetCurTime() end)
    if okC and tonumber(gt) then return math.max(0, math.floor(tonumber(gt))) end
    return 0
end

local function gameHour()
    local ok, d = pcall(function() return A.GameDay and A.GameDay() end)
    if ok and tonumber(d) then return tonumber(d) end
    return math.floor(gameNow() / 3600)
end

local function dispFac(fid)
    fid = normFac(fid)
    if fid == "" or fid == "ownerless" then return "independent stations" end
    if fid == "player" then return "your realm" end
    if A.FacDisplay then
        local ok, nm = pcall(A.FacDisplay, nil, fid, "a neighbouring realm")
        if ok and type(nm) == "string" and nm ~= "" then return nm end
    end
    if A.FactionName then
        local ok, nm = pcall(A.FactionName, fid)
        if ok and type(nm) == "string" and nm ~= "" and nm ~= fid then return nm end
    end
    if A.FactionReadable then
        local ok, nm = pcall(A.FactionReadable, fid)
        if ok and type(nm) == "string" and nm ~= "" then return nm end
    end
    return "a neighbouring realm"
end

local function ensureState()
    if type(A._wfState) ~= "table" then
        A._wfState = {
            v = 1,
            hydrated = (A.LoadCard == nil),
            hydrating = false,
            sectors = {},
            policies = {},
            moves = {},
            newsCool = {},
            at = 0,
        }
    end
    local S = A._wfState
    if type(S.sectors) ~= "table" then S.sectors = {} end
    if type(S.policies) ~= "table" then S.policies = {} end
    if type(S.moves) ~= "table" then S.moves = {} end
    if type(S.newsCool) ~= "table" then S.newsCool = {} end
    return S
end
ensureState()

local function parseKVs(raw)
    if type(raw) == "table" then return raw end
    local out = {}
    for pair in tostring(raw or ""):gmatch("([^|]+)") do
        local k, v = pair:match("^([^=]+)=(.*)$")
        if k then out[trim(k)] = v end
    end
    return out
end

function A.WorkforceMode()
    local m = tonumber(A.WORKFORCE and A.WORKFORCE.mode)
    if m == nil then return 1 end
    m = math.floor(m)
    if m ~= 0 and m ~= 1 and m ~= 2 then return 1 end
    return m
end

function A.SetWorkforceMode(v)
    local m = tonumber(v)
    if not m then return false end
    m = math.floor(m)
    if m ~= 0 and m ~= 1 and m ~= 2 then return false end
    A.WORKFORCE = A.WORKFORCE or {}
    A.WORKFORCE.mode = m
    emitUi("workforce_cfg", { mode = m })
    return true
end

function A.WorkforcePolicyInfo(tok)
    local id = normFac(tok)
    return A.WORKFORCE_POLICIES[id]
end

function A.WorkforceAppeal(facts)
    facts = type(facts) == "table" and facts or {}
    local sup = clamp(int(facts.sup or facts.supply or 50), 0, 100)
    local pat = math.max(0, int(facts.pat or facts.patrols or 0))
    local host = math.max(0, int(facts.host or facts.hostiles or 0))
    local inWar = (facts.war == 1 or facts.war == true or tostring(facts.war) == "1") and 1 or 0
    local plague = (facts.plague == 1 or facts.plague == true or tostring(facts.plague) == "1") and 1 or 0
    local free = math.max(0, int(facts.free or facts.freeCap or 0))
    local cap = math.max(0, int(facts.cap or facts.totalCap or 0))
    local pRec = A.WorkforcePolicyInfo(facts.pol or facts.policy)
    local pol = clamp(int(facts.polBonus or (pRec and pRec.bonus) or 0), -16, 12)

    local supAdj = trunc(((sup - 50) * 40) / 100)
    local patAdj = math.min(12, pat * 3)
    local hostPen = math.min(25, host * 5 + (inWar == 1 and 6 or 0))
    local safeAdj = patAdj - hostPen
    local freePct = cap > 0 and trunc((free * 100) / cap) or 0
    local housAdj = clamp(trunc(freePct / 10), 0, 10)
    local plagPen = (plague == 1) and 15 or 0
    local score = clamp(50 + supAdj + safeAdj + pol + housAdj - plagPen, 0, 100)
    return score, {
        supply = supAdj,
        safety = safeAdj,
        policy = pol,
        housing = housAdj,
        plague = -plagPen,
    }
end

function A.WorkforceBand(score)
    local s = tonumber(score) or 50
    if s >= 70 then return "thriving" end
    if s >= 45 then return "steady" end
    if s >= 25 then return "strained" end
    return "bleeding"
end

-- ---------------------------------------------------------------- #781 guarded persistence
local function copySectorRec(r)
    if type(r) ~= "table" then return nil end
    return {
        key = tostring(r.key or ""),
        sector = tostring(r.sector or ""),
        macro = tostring(r.macro or ""),
        owner = normFac(r.owner),
        known = (r.known == true or r.known == 1 or tostring(r.known) == "1"),
        appeal = clamp(int(r.appeal or 50), 0, 100),
        supply = clamp(int(r.supply or 50), 0, 100),
        safety = int(r.safety or 0),
        patrols = math.max(0, int(r.patrols or 0)),
        hostiles = math.max(0, int(r.hostiles or 0)),
        war = (r.war == true or r.war == 1 or tostring(r.war) == "1"),
        plague = (r.plague == true or r.plague == 1 or tostring(r.plague) == "1"),
        freeCap = math.max(0, int(r.freeCap or 0)),
        totalWf = math.max(0, int(r.totalWf or 0)),
        totalCap = math.max(0, int(r.totalCap or 0)),
        policy = A.WorkforcePolicyInfo(r.policy) and normFac(r.policy) or "balanced",
        at = math.max(0, int(r.at or 0)),
    }
end

local function copyPolicyRec(p)
    if type(p) ~= "table" then return nil end
    local pol = A.WorkforcePolicyInfo(p.id)
    if not pol then return nil end
    return {
        key = tostring(p.key or ""),
        sector = tostring(p.sector or ""),
        macro = tostring(p.macro or ""),
        id = pol.id,
        bonus = pol.bonus,
        label = pol.label,
        by = tostring(p.by or ""),
        src = tostring(p.src or "governor"),
        at = math.max(0, int(p.at or 0)),
    }
end

local function copyMoveRec(m)
    if type(m) ~= "table" then return nil end
    local n = math.max(0, int(m.n or 0))
    if n <= 0 then return nil end
    return {
        src = tostring(m.src or ""),
        dst = tostring(m.dst or ""),
        sowner = normFac(m.sowner),
        downer = normFac(m.downer),
        sknown = (m.sknown == true or m.sknown == 1 or tostring(m.sknown) == "1"),
        dknown = (m.dknown == true or m.dknown == 1 or tostring(m.dknown) == "1"),
        race = tostring(m.race or ""),
        n = n,
        sapp = int(m.sapp or 0),
        dapp = int(m.dapp or 0),
        cause = tostring(m.cause or "opportunity"),
        at = math.max(0, int(m.at or 0)),
    }
end

local function pruneMoves(list, nowSec)
    nowSec = tonumber(nowSec) or gameNow()
    local cutoff = (nowSec > A.WORKFORCE_WINDOW_30D_S) and (nowSec - A.WORKFORCE_WINDOW_30D_S) or 0
    local i = 1
    while i <= #list do
        if int(list[i].at) < cutoff then
            table.remove(list, i)
        else
            i = i + 1
        end
    end
    while #list > A.WORKFORCE_MOVES_CAP do
        table.remove(list, 1)
    end
end

local function save()
    local S = ensureState()
    if not S.hydrated then return false end
    if not (A.StoreCard and A.NewCard) then return false end
    local c = A.NewCard()
    c.wfV = 1
    c.at = int(S.at)
    c.sectors = {}
    for k, r in pairs(S.sectors) do
        local cr = copySectorRec(r)
        if cr then c.sectors[k] = cr end
    end
    c.policies = {}
    for k, p in pairs(S.policies) do
        local cp = copyPolicyRec(p)
        if cp then c.policies[k] = cp end
    end
    c.moves = {}
    for _, m in ipairs(S.moves) do
        local cm = copyMoveRec(m)
        if cm then c.moves[#c.moves + 1] = cm end
    end
    c.newsCool = {}
    for k, t in pairs(S.newsCool) do
        if tonumber(t) then c.newsCool[tostring(k)] = int(t) end
    end
    return A.StoreCard(TOKEN, c)
end

function A.WorkforceMerge(S, card)
    S = type(S) == "table" and S or ensureState()
    local earlySec = type(S.sectors) == "table" and S.sectors or {}
    local earlyPol = type(S.policies) == "table" and S.policies or {}
    local earlyMoves = type(S.moves) == "table" and S.moves or {}
    local earlyCool = type(S.newsCool) == "table" and S.newsCool or {}

    local sectors = {}
    if type(card) == "table" and type(card.sectors) == "table" then
        for k, r in pairs(card.sectors) do
            local cr = copySectorRec(r)
            if cr and cr.sector ~= "" then
                local sk = normSec(cr.sector)
                cr.key = sk
                sectors[sk] = cr
            end
        end
    end
    for k, r in pairs(earlySec) do
        local cr = copySectorRec(r)
        if cr and cr.sector ~= "" then
            local sk = normSec(cr.sector)
            cr.key = sk
            if not sectors[sk] or int(cr.at) >= int(sectors[sk].at) then
                sectors[sk] = cr
            end
        end
    end

    local policies = {}
    if type(card) == "table" and type(card.policies) == "table" then
        for k, p in pairs(card.policies) do
            local cp = copyPolicyRec(p)
            if cp and cp.sector ~= "" then
                local pk = normSec(cp.sector)
                cp.key = pk
                policies[pk] = cp
            end
        end
    end
    for k, p in pairs(earlyPol) do
        local cp = copyPolicyRec(p)
        if cp and cp.sector ~= "" then
            local pk = normSec(cp.sector)
            cp.key = pk
            local cur = policies[pk]
            if not cur or int(cp.at) >= int(cur.at) then
                policies[pk] = cp
            end
        end
    end

    local moves, seen = {}, {}
    local function pushMove(raw)
        local cm = copyMoveRec(raw)
        if not cm or cm.src == "" or cm.dst == "" then return end
        local sig = table.concat({ cm.at, cm.src, cm.dst, cm.race, cm.n, cm.cause }, "|")
        if not seen[sig] then
            seen[sig] = true
            moves[#moves + 1] = cm
        end
    end
    if type(card) == "table" and type(card.moves) == "table" then
        for _, m in ipairs(card.moves) do pushMove(m) end
    end
    for _, m in ipairs(earlyMoves) do pushMove(m) end
    table.sort(moves, function(x, y) return int(x.at) < int(y.at) end)
    local maxAt = int((type(card) == "table" and card.at) or 0)
    if int(S.at) > maxAt then maxAt = int(S.at) end
    local nowRef = math.max(maxAt, gameNow())
    pruneMoves(moves, nowRef)

    local cool = {}
    if type(card) == "table" and type(card.newsCool) == "table" then
        for k, t in pairs(card.newsCool) do
            if tonumber(t) then cool[tostring(k)] = int(t) end
        end
    end
    for k, t in pairs(earlyCool) do
        if tonumber(t) then
            cool[tostring(k)] = math.max(int(cool[tostring(k)] or 0), int(t))
        end
    end

    S.sectors = sectors
    S.policies = policies
    S.moves = moves
    S.newsCool = cool
    S.at = maxAt
    S.hydrated = true
    return S
end

function A.WorkforceHydrate()
    local S = ensureState()
    if S.hydrating or not A.LoadCard then return end
    S.hydrating = true
    A.LoadCard(TOKEN, function(card)
        S.hydrating = false
        A.WorkforceMerge(S, card)
        save()
        if A.WorkforceMode() > 0 then
            for _, p in pairs(S.policies) do
                emitUi("workforce_policy", {
                    sec = p.sector, macro = p.macro, policy = p.id, bonus = p.bonus,
                })
            end
        end
        local nSec = 0
        for _ in pairs(S.sectors) do nSec = nSec + 1 end
        log("workforce restored: " .. nSec .. " sectors, " .. #S.moves .. " move entries")
    end)
end

function A.WorkforceResetForTest(ready)
    A._wfState = {
        v = 1,
        hydrated = (ready == true),
        hydrating = false,
        sectors = {},
        policies = {},
        moves = {},
        newsCool = {},
        at = 0,
    }
end

-- ---------------------------------------------------------------- Policy management
function A.WorkforceSetPolicy(sectorName, policyId, byName, src)
    local S = ensureState()
    local pol = A.WorkforcePolicyInfo(policyId)
    local sec = trim(sectorName)
    local key = normSec(sec)
    if not pol or key == "" then return false end

    local existing = S.sectors[key]
    local canonical = (existing and existing.sector ~= "") and existing.sector or sec
    local macro = existing and existing.macro or ""
    local nowSec = gameNow()
    S.policies[key] = {
        key = key,
        sector = canonical,
        macro = macro,
        id = pol.id,
        bonus = pol.bonus,
        label = pol.label,
        by = trim(byName),
        src = trim(src) ~= "" and trim(src) or "governor",
        at = nowSec,
    }
    if existing then
        existing.policy = pol.id
        existing.appeal = A.WorkforceAppeal({
            sup = existing.supply, pat = existing.patrols, host = existing.hostiles,
            war = existing.war, plague = existing.plague, free = existing.freeCap,
            cap = existing.totalCap, pol = pol.id,
        })
    end
    save()

    emitUi("workforce_policy", {
        sec = canonical, macro = macro, policy = pol.id, bonus = pol.bonus,
    })
    if A.GovLogRecord and (not existing or existing.owner == "player" or trim(src) == "player" or trim(src) == "governor") then
        local who = trim(byName) ~= "" and trim(byName) or "Governor"
        local line = who .. " set civil policy in " .. canonical .. " to " .. pol.label .. "."
        pcall(A.GovLogRecord, line, "wfpol:" .. key .. ":" .. pol.id .. ":" .. tostring(nowSec), nowSec)
    end
    return true, pol.id
end

function A.WorkforceParsePolicyWords(text)
    local low = " " .. trim(text):lower() .. " "
    if low == "  " then return nil end
    for _, rule in ipairs(POLICY_WORDS) do
        if low:find(rule[2], 1, true) then
            return rule[1]
        end
    end
    return nil
end

function A.WorkforceApplyGovPolicy(gid, sectors, policyToken, govName)
    if A.WorkforceMode() == 0 then return 0 end
    local pol = A.WorkforcePolicyInfo(policyToken)
    if not pol then return 0 end
    local list = type(sectors) == "table" and sectors or { tostring(sectors or "") }
    local count = 0
    for _, sec in ipairs(list) do
        if trim(sec) ~= "" then
            local ok = A.WorkforceSetPolicy(sec, pol.id, govName or tostring(gid or "Governor"), "governor")
            if ok then count = count + 1 end
        end
    end
    return count
end

local function ctxGovernorSectors(ctx)
    local out, seen = {}, {}
    local function pushSec(s)
        s = trim(s)
        if s ~= "" and not seen[normSec(s)] then
            seen[normSec(s)] = true
            out[#out + 1] = s
        end
    end
    if type(ctx) ~= "table" then return out end
    if type(ctx.gov_sectors) == "table" then
        for _, s in ipairs(ctx.gov_sectors) do pushSec(s) end
    end
    if type(ctx.gov) == "string" and ctx.gov ~= "" then
        local hdr = ctx.gov:match("^(.-)%s*::") or ctx.gov
        if A.GovSectorList then
            for _, s in ipairs(A.GovSectorList(hdr)) do pushSec(s) end
        else
            for part in (hdr .. " + "):gmatch("(.-)%s%+%s") do pushSec(part) end
        end
    end
    local seed = tostring(ctx.seed or ctx.npcid or "")
    local bySeed = type(A._govBySeed) == "table" and A._govBySeed[seed] or nil
    if type(bySeed) == "table" and type(bySeed.sectors) == "table" then
        for _, s in ipairs(bySeed.sectors) do pushSec(s) end
    end
    if #out == 0 and type(A._govBySeed) == "table" and type(ctx.station) == "string" and ctx.station ~= "" then
        for _, rec in pairs(A._govBySeed) do
            if type(rec) == "table" and tostring(rec.gid or "") == ctx.station then
                for _, s in ipairs(rec.sectors or {}) do pushSec(s) end
            end
        end
    end
    if #out == 0 and type(ctx.psector) == "string" and ctx.psector ~= "" then
        pushSec(ctx.psector)
    end
    return out
end

function A.WorkforceGovConversation(text, ctx)
    if A.WorkforceMode() == 0 then return nil end
    local pid = A.WorkforceParsePolicyWords(text)
    if not pid then return nil end
    local pol = A.WorkforcePolicyInfo(pid)
    if not pol then return nil end
    local secs = ctxGovernorSectors(ctx)
    if #secs == 0 then return nil end
    local S = ensureState()
    -- If player named a specific sector in the same message, narrow to that governed sector when present
    local low = trim(text):lower()
    local matched = {}
    for _, sec in ipairs(secs) do
        if low:find(normSec(sec), 1, true) then matched[#matched + 1] = sec end
    end
    local targetSecs = (#matched > 0) and matched or secs
    local byName = (type(ctx) == "table" and trim(ctx.npcname or ctx.target or "") ~= "")
        and trim(ctx.npcname or ctx.target) or "Governor"
    local applied = {}
    for _, sec in ipairs(targetSecs) do
        if A.WorkforceSetPolicy(sec, pol.id, byName, "player") then
            applied[#applied + 1] = sec
        end
    end
    if #applied == 0 then return nil end
    log("player conversation set workforce policy '" .. pol.id .. "' for " .. table.concat(applied, ", "))
    return { policy = pol.id, label = pol.label, sectors = applied, hydrated = S.hydrated }
end

function A.WorkforceSyncDoctrine()
    if A.WorkforceMode() == 0 then return 0 end
    if type(A.DOC_CFG) == "table" and A.DOC_CFG.enabled == false then return 0 end
    local S = ensureState()
    local docs = type(A._docs) == "table" and A._docs.player or nil
    local lines = nil
    if type(A.DocTenetLines) == "function" then
        lines = A.DocTenetLines("economy")
    elseif type(A.DocLines) == "function" and type(docs) == "table" then
        lines = A.DocLines(docs, "economy")
    elseif type(docs) == "table" then
        if type(docs.economy) == "table" and #docs.economy > 0 then
            lines = docs.economy
        elseif type(docs.tenets) == "table" and #docs.tenets > 0 then
            lines = docs.tenets
        elseif #docs > 0 then
            lines = docs
        end
    end
    if type(lines) ~= "table" or #lines == 0 then return 0 end
    local chosen = nil
    for _, item in ipairs(lines) do
        local txt = type(item) == "table" and (item.t or item.text or item.line or item[1]) or item
        local p = A.WorkforceParsePolicyWords(txt)
        if p then chosen = p; break end
    end
    if not chosen then return 0 end
    local applied = 0
    for key, rec in pairs(S.sectors) do
        if rec.owner == "player" then
            local cur = S.policies[key]
            if not cur or (cur.src ~= "player" and cur.src ~= "governor") then
                if A.WorkforceSetPolicy(rec.sector, chosen, "Civil doctrine", "doctrine") then
                    applied = applied + 1
                end
            end
        end
    end
    return applied
end

-- ---------------------------------------------------------------- News & Estate consumers
local function moveVisible(m)
    if type(m) ~= "table" then return false end
    if m.sowner == "player" or m.downer == "player" then return true end
    return (m.sknown == true or m.dknown == true)
end

local function sumRecentWindow(srcKey, dstKey, sinceSec, nowSec)
    local S = ensureState()
    local sumIn, sumOut = 0, 0
    for _, m in ipairs(S.moves) do
        local t = int(m.at)
        if t >= sinceSec and t <= nowSec then
            if srcKey and dstKey then
                if normSec(m.src) == srcKey and normSec(m.dst) == dstKey then
                    sumIn = sumIn + int(m.n)
                end
            elseif srcKey then
                if normSec(m.dst) == srcKey then sumIn = sumIn + int(m.n) end
                if normSec(m.src) == srcKey then sumOut = sumOut + int(m.n) end
            end
        end
    end
    return sumIn, sumOut
end

function A.WorkforceNewsCheck(srcSec, dstSec, sowner, downer, cause, nowSec, srcKnown, dstKnown)
    if A.WorkforceMode() == 0 or not A.AddWorldEvent then return false end
    sowner, downer = normFac(sowner), normFac(downer)
    if sowner ~= "player" and downer ~= "player" and not srcKnown and not dstKnown then
        return false
    end
    local S = ensureState()
    nowSec = tonumber(nowSec) or gameNow()
    local srcKey, dstKey = normSec(srcSec), normSec(dstSec)
    if srcKey == "" or dstKey == "" then return false end
    local corridorKey = srcKey .. "->" .. dstKey
    local lastCool = tonumber(S.newsCool[corridorKey]) or -1
    if lastCool >= 0 and nowSec < lastCool + A.WORKFORCE_NEWS_COOL_S then
        return false
    end
    local since24 = (nowSec > 86400) and (nowSec - 86400) or 0
    local total24 = sumRecentWindow(srcKey, dstKey, since24, nowSec)
    if total24 < A.WORKFORCE_NEWS_THRESH then
        return false
    end

    local srcLabel = dispFac(sowner)
    local dstLabel = dispFac(downer)
    local head = "Workers move from " .. tostring(srcSec) .. " to " .. tostring(dstSec)
    if #head > 70 then head = "Workers relocate to " .. tostring(dstSec) end
    local body
    if cause == "war" then
        body = tostring(total24) .. " workers left " .. tostring(srcSec) .. " (" .. srcLabel .. ") amid fighting for calmer docks in " .. tostring(dstSec) .. " (" .. dstLabel .. ")."
    elseif cause == "plague" then
        body = tostring(total24) .. " workers relocated out of outbreak-hit " .. tostring(srcSec) .. " to stations in " .. tostring(dstSec) .. "."
    elseif cause == "supply" then
        body = "Food and medical shortages in " .. tostring(srcSec) .. " drove " .. tostring(total24) .. " workers toward " .. tostring(dstSec) .. "."
    elseif cause == "policy" then
        body = "Sector policies drew " .. tostring(total24) .. " workers from " .. tostring(srcSec) .. " to " .. tostring(dstSec) .. "."
    else
        body = tostring(total24) .. " workers relocated from " .. tostring(srcSec) .. " to better conditions in " .. tostring(dstSec) .. "."
    end

    local extra = { u = "workforce_migration", sec = tostring(dstSec), vis = "public" }
    if downer ~= "" and downer ~= "ownerless" then extra.af = downer end
    if sowner ~= "" and sowner ~= "ownerless" and sowner ~= downer then extra.bf = sowner end
    A._worldEvents = A.AddWorldEvent(A._worldEvents or {}, "workforce", dstLabel, srcLabel, head .. ": " .. body, gameHour(), extra)
    if A.PersistWorldEvents then pcall(A.PersistWorldEvents) end
    S.newsCool[corridorKey] = nowSec
    save()
    return true
end

function A.WorkforceRealmSocietyDelta(realm)
    if A.WorkforceMode() == 0 then return 0 end
    local S = ensureState()
    if not S.hydrated then return 0 end
    realm = normFac(realm)
    if realm == "" then return 0 end
    local nowSec = math.max(int(S.at), gameNow())
    local since24 = (nowSec > 86400) and (nowSec - 86400) or 0
    local net = 0
    for _, m in ipairs(S.moves) do
        if int(m.at) >= since24 and int(m.at) <= nowSec then
            if m.downer == realm then net = net + int(m.n) end
            if m.sowner == realm then net = net - int(m.n) end
        end
    end
    if math.abs(net) < 10 then return 0 end
    local q = math.floor((math.abs(net) / 20) * 4 + 0.5) / 4
    q = clamp(q, 0.25, 1.0)
    return net > 0 and q or -q
end

-- ---------------------------------------------------------------- Read-only getters (fog of war INSIDE getter)
local function sectorVisible(r)
    return type(r) == "table" and (r.owner == "player" or r.known == true)
end

local function buildSectorView(r, S, nowSec)
    local key = normSec(r.sector)
    local since30 = (nowSec > A.WORKFORCE_WINDOW_30D_S) and (nowSec - A.WORKFORCE_WINDOW_30D_S) or 0
    local mIn, mOut = sumRecentWindow(key, nil, since30, nowSec)
    local polRec = S.policies[key]
    local polId = (polRec and polRec.id) or r.policy or "balanced"
    local pol = A.WorkforcePolicyInfo(polId) or A.WORKFORCE_POLICIES.balanced
    return {
        available = true,
        mode = A.WorkforceMode(),
        sector = r.sector,
        macro = r.macro,
        owner = r.owner,
        appeal = int(r.appeal),
        band = A.WorkforceBand(r.appeal),
        supply = int(r.supply),
        safety = int(r.safety),
        patrols = int(r.patrols),
        hostiles = int(r.hostiles),
        war = r.war == true,
        plague = r.plague == true,
        freeCap = int(r.freeCap),
        totalWf = int(r.totalWf),
        totalCap = int(r.totalCap),
        policy = pol.id,
        policyLabel = pol.label,
        policyBy = polRec and polRec.by or "",
        monthIn = mIn,
        monthOut = mOut,
        monthNet = mIn - mOut,
        at = int(r.at),
    }
end

function A.WorkforceSector(sectorName)
    local S = ensureState()
    if not S.hydrated or A.WorkforceMode() == 0 then return { available = false } end
    local key = normSec(sectorName)
    if key == "" then return { available = false } end
    local r = S.sectors[key]
    if not sectorVisible(r) then return { available = false } end
    local nowSec = math.max(int(S.at), gameNow())
    return buildSectorView(r, S, nowSec)
end

function A.WorkforceRealm(realm)
    local S = ensureState()
    if not S.hydrated or A.WorkforceMode() == 0 then return { available = false } end
    realm = normFac(realm ~= nil and realm ~= "" and realm or "player")
    local nowSec = math.max(int(S.at), gameNow())
    local list, sumIn, sumOut, maxAt = {}, 0, 0, 0
    for _, r in pairs(S.sectors) do
        if r.owner == realm and sectorVisible(r) then
            local v = buildSectorView(r, S, nowSec)
            v.available = nil
            list[#list + 1] = v
            sumIn = sumIn + v.monthIn
            sumOut = sumOut + v.monthOut
            if v.at > maxAt then maxAt = v.at end
        end
    end
    if realm ~= "player" and #list == 0 then return { available = false } end
    table.sort(list, function(x, y) return tostring(x.sector) < tostring(y.sector) end)
    return {
        available = true,
        mode = A.WorkforceMode(),
        realm = realm,
        sectors = list,
        monthIn = sumIn,
        monthOut = sumOut,
        monthNet = sumIn - sumOut,
        at = maxAt,
    }
end

function A.WorkforceRecentMoves(limit, sectorFilter)
    local S = ensureState()
    if not S.hydrated or A.WorkforceMode() == 0 then return { available = false } end
    local maxN = clamp(int(limit or 20), 1, 100)
    local fKey = normSec(sectorFilter)
    if fKey ~= "" then
        local r = S.sectors[fKey]
        if r and not sectorVisible(r) then return { available = false } end
    end
    local out = {}
    for i = #S.moves, 1, -1 do
        local m = S.moves[i]
        if moveVisible(m) then
            local match = (fKey == "" or normSec(m.src) == fKey or normSec(m.dst) == fKey)
            if match then
                out[#out + 1] = copyMoveRec(m)
                if #out >= maxN then break end
            end
        end
    end
    return { available = true, list = out }
end

-- ---------------------------------------------------------------- Governor review prompt block
function A.WorkforceGovernorBlock(sectorsStr)
    if A.WorkforceMode() == 0 then return nil end
    local S = ensureState()
    if not S.hydrated then return nil end
    local names = A.GovSectorList and A.GovSectorList(sectorsStr) or {}
    if #names == 0 then
        for part in (tostring(sectorsStr or "") .. " + "):gmatch("(.-)%s%+%s") do
            part = trim(part)
            if part ~= "" then names[#names + 1] = part end
        end
    end
    if #names == 0 then return nil end

    local lines = {}
    local nowSec = math.max(int(S.at), gameNow())
    for _, sec in ipairs(names) do
        local key = normSec(sec)
        local r = S.sectors[key]
        if r and sectorVisible(r) then
            local v = buildSectorView(r, S, nowSec)
            local notes = {}
            if v.war then notes[#notes + 1] = "active fighting" end
            if v.plague then notes[#notes + 1] = "station outbreak" end
            if v.supply < 45 then notes[#notes + 1] = "food/medical short (" .. v.supply .. "%)" end
            if v.freeCap <= 0 and v.totalCap > 0 then notes[#notes + 1] = "habitats full" end
            local tail = (#notes > 0) and ("; pressures: " .. table.concat(notes, ", ")) or ""
            lines[#lines + 1] = "- " .. v.sector .. ": appeal " .. v.appeal .. "/100 (" .. v.band .. "), workforce "
                .. v.totalWf .. "/" .. v.totalCap .. ", supply " .. v.supply .. "%, safety " .. v.safety
                .. " (patrols " .. v.patrols .. ", hostiles " .. v.hostiles .. "), policy '" .. v.policy
                .. "', 30d +" .. v.monthIn .. "/-" .. v.monthOut .. tail .. "."
        end
    end
    if #lines == 0 then return nil end
    return "\nWORKFORCE AND SECTOR APPEAL (governor civil policy):\n"
        .. table.concat(lines, "\n")
        .. "\nOptional JSON field \"policy\": \"generous\"|\"welcoming\"|\"balanced\"|\"strict\"|\"squeeze\" if you adjust rations/dues (omit or keep current if unchanged)."
end

-- ---------------------------------------------------------------- MD event ingestion
function A.WorkforceOnSector(_, param)
    if A.WorkforceMode() == 0 then return false end
    local p = parseKVs(param)
    local sec = trim(p.sec)
    local key = normSec(sec)
    if key == "" then return false end
    local S = ensureState()
    local prev = S.sectors[key]
    local polRec = S.policies[key]
    local polId = (polRec and polRec.id) or (A.WorkforcePolicyInfo(p.pol) and normFac(p.pol)) or "balanced"
    local nowSec = math.max(int(p.t), gameNow())
    local rec = copySectorRec({
        key = key,
        sector = sec,
        macro = trim(p.macro),
        owner = p.owner,
        known = (p.known == "1" or p.known == true),
        appeal = p.appeal,
        supply = p.sup,
        safety = p.safe,
        patrols = p.pat,
        hostiles = p.host,
        war = (p.war == "1"),
        plague = (p.plague == "1"),
        freeCap = p.free,
        totalWf = p.wf,
        totalCap = p.cap,
        policy = polId,
        at = nowSec,
    })
    if not prev or int(rec.at) >= int(prev.at) then
        S.sectors[key] = rec
        if nowSec > int(S.at) then S.at = nowSec end
        save()
        return true
    end
    return false
end

function A.WorkforceOnEvent(_, param)
    if A.WorkforceMode() == 0 then return false end
    local p = parseKVs(param)
    if trim(p.op):lower() ~= "move" then return false end
    local m = copyMoveRec({
        src = trim(p.src),
        dst = trim(p.dst),
        sowner = p.sowner,
        downer = p.downer,
        sknown = (p.sknown == "1"),
        dknown = (p.dknown == "1"),
        race = trim(p.race),
        n = p.n,
        sapp = p.sapp,
        dapp = p.dapp,
        cause = trim(p.cause) ~= "" and trim(p.cause) or "opportunity",
        at = int(p.t) > 0 and int(p.t) or gameNow(),
    })
    if not m or m.src == "" or m.dst == "" or m.n <= 0 then return false end

    local S = ensureState()
    S.moves[#S.moves + 1] = m
    if m.at > int(S.at) then S.at = m.at end
    pruneMoves(S.moves, m.at)
    save()

    if A.GovLogRecord and (m.sowner == "player" or m.downer == "player") then
        local dir = (m.downer == "player") and ("+" .. m.n .. " arrived in " .. m.dst .. " from " .. m.src)
            or ("-" .. m.n .. " left " .. m.src .. " for " .. m.dst)
        local note = "Workforce shift (" .. m.cause .. "): " .. dir .. "."
        pcall(A.GovLogRecord, note, "wfmove:" .. m.src .. "->" .. m.dst .. ":" .. m.at, m.at)
    end
    A.WorkforceNewsCheck(m.src, m.dst, m.sowner, m.downer, m.cause, m.at, m.sknown, m.dknown)
    return true
end

function A.WorkforceRequestSync(force)
    if A.WorkforceMode() == 0 then return false end
    local S = ensureState()
    if not force and next(S.sectors) ~= nil then return false end
    return emitUi("workforce_sync", {})
end

if RegisterEvent then
    RegisterEvent("AIChat.workforce_sector", A.WorkforceOnSector)
    RegisterEvent("AIChat.workforce_event", A.WorkforceOnEvent)
    RegisterEvent("AIChat.open", function() A.WorkforceRequestSync(false) end)
    RegisterEvent("AIChat.backend_config", function() A.WorkforceRequestSync(false) end)
end

if A.GuardStore then
    A.GuardStore(TOKEN, save, A.WorkforceHydrate)
else
    pcall(A.WorkforceHydrate)
end

if DebugError then DebugError("[AICHAT][WORKFORCE] aic_workforce.lua loaded") end
