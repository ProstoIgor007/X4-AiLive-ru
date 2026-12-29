-- aic_blueprint.lua - SPEC-BLUEPRINT-THEFT-1 S1 (Gemini, 2026-11-28)
--
-- Industrial espionage & blueprint theft backend:
--   - Closed task lifecycle: gather_design (target faction + ship class / module / ware)
--   - Authority & doctrine gate: CIVIL-CREW-2 exclusion, TOP SECRET / Director / player gate
--     (Code s.75.2), "recon" doctrine ally/forbid guard (overrideDoctrine bypass), and
--     honourable officer protest/refusal via A.Roll100.
--   - Deterministic progress scaling by ship class (ship_s/ship_m/module/ship_l/ship_xl),
--     scan level (0..3), and active non-burned agent tier bonus.
--   - Seeded exposure contest via A.Roll100 weighted by CounterIntelHeat: burns player agent
--     in aic_agents, raises host heat, fires espionage_exposed, files spy_caught harm + News
--     + RecordIntel + voiced INBOX report (RECORDS).
--   - Two-way espionage: reverse AI tasks advance on AI recon scans / AoD espionage tick, stay
--     hidden under fog of war until caught/exposed, then fire spy_caught + News + INBOX.
--   - #781 GuardStore persistence ("aic_blueprint_theft" card, Schema bv = 1).
--   - Read-only getters for S2 UI: A.BlueprintTasksView, A.BlueprintAgentTask, A.BlueprintPromptBlock.
-- Strictly ASCII.

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(m)
    if DebugError then DebugError("[AICHAT][BLUEPRINT] " .. tostring(m)) end
end

A.BLUEPRINT = A.BLUEPRINT or { on = true }
A.BLUEPRINT_V = 1
A.BLUEPRINT_MAX_TASKS = 24
A.BLUEPRINT_MAX_LOG = 40

local TOKEN = "aic_blueprint_theft"

A.VOICE_FAMILY = A.VOICE_FAMILY or {}
A.VOICE_FAMILY.blueprint_theft = A.VOICE_FAMILY.blueprint_theft or { tier = "report", cat = "espionage" }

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

local CLASS_REQ = {
    ship_s = 60,
    ship_m = 100,
    module = 120,
    ship_l = 160,
    ship_xl = 240,
}

local SCAN_GAIN = {
    [0] = 15,
    [1] = 25,
    [2] = 40,
    [3] = 55,
}

local AGENT_BONUS = {
    low = 0,
    med = 10,
    high = 20,
}

local BAD_TAGS = {
    noplayerblueprint = true,
    noblueprint = true,
    noplayerbuild = true,
    inventory = true,
    tradeonly = true,
    crafting = true,
    mission = true,
    missiononly = true,
}

local BAD_FACS = {
    [""] = true,
    xenon = true,
    khaak = true,
    ownerless = true,
}

A.BLUEPRINT_CLASS_REQ = CLASS_REQ

local function trim(s)
    return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function clamp(v, lo, hi)
    local n = tonumber(v) or lo
    if n < lo then return lo end
    if n > hi then return hi end
    return n
end

local function djb2(s)
    local h = 5381
    s = tostring(s or "")
    for i = 1, #s do
        h = (h * 33 + string.byte(s, i)) % 2147483647
    end
    return h
end

local function roll100(seed)
    return (type(A.Roll100) == "function" and A.Roll100(seed)) or ((djb2(seed) % 100) + 1)
end

local function gameNow(opts)
    if type(opts) == "table" and tonumber(opts.now) then return tonumber(opts.now) end
    local ok, t = pcall(function() return A.GameSeconds and A.GameSeconds() end)
    if ok and tonumber(t) then return tonumber(t) end
    return 0
end

local function gameDay(opts)
    if type(opts) == "table" and tonumber(opts.day) then return tonumber(opts.day) end
    local ok, d = pcall(function() return A.GameDay and A.GameDay() end)
    if ok and tonumber(d) then return tonumber(d) end
    -- #268 SPEC-CLOCK-UNITS-1: fallback matches A.GameDay() hour clock (3600s, not 86400s)
    return math.floor(gameNow(opts) / 3600)
end

-- Strictly resolve faction display name without raw-id fallback (playertextgate R1e).
local function facLabel(fid)
    local id = trim(fid)
    if id == "" then return "" end
    if id == "player" then return "your organization" end
    if type(A.FacDisplay) == "function" then
        local ok, nm = pcall(A.FacDisplay, nil, id, "")
        if ok and type(nm) == "string" and trim(nm) ~= "" and trim(nm):lower() ~= id:lower() then
            return trim(nm)
        end
    end
    if type(A.FactionName) == "function" then
        local ok, nm = pcall(A.FactionName, id)
        if ok and type(nm) == "string" and trim(nm) ~= "" and trim(nm):lower() ~= id:lower() then
            return trim(nm)
        end
    end
    return ""
end

local function facNoun(fid, dflt)
    local nm = facLabel(fid)
    if nm ~= "" then return nm end
    return dflt or "a foreign realm"
end

-- ---------------------------------------------------------------- state & #781 GuardStore
local function ensureState()
    if type(A._blueprint) ~= "table" then
        A._blueprint = { ready = false, hydrating = false, seq = 0, tasks = {}, log = {} }
    end
    local S = A._blueprint
    S.seq = tonumber(S.seq) or 0
    if type(S.tasks) ~= "table" then S.tasks = {} end
    if type(S.log) ~= "table" then S.log = {} end
    return S
end
ensureState()

local function copyTask(t)
    if type(t) ~= "table" then return nil end
    return {
        id = tostring(t.id or ""),
        kind = tostring(t.kind or "gather_design"),
        dir = tostring(t.dir or "player"),
        owner = tostring(t.owner or "player"),
        target = tostring(t.target or ""),
        ware = tostring(t.ware or ""),
        wareName = tostring(t.wareName or ""),
        macro = tostring(t.macro or ""),
        class = tostring(t.class or "ship_m"),
        agentId = t.agentId and tostring(t.agentId) or nil,
        agentName = t.agentName and tostring(t.agentName) or nil,
        scout = t.scout and tostring(t.scout) or nil,
        progress = tonumber(t.progress) or 0,
        required = tonumber(t.required) or (CLASS_REQ[t.class] or 100),
        scans = tonumber(t.scans) or 0,
        status = tostring(t.status or "active"),
        startedAt = tonumber(t.startedAt) or 0,
        updatedAt = tonumber(t.updatedAt) or 0,
        knownToPlayer = t.knownToPlayer == true,
        ciHeat = tonumber(t.ciHeat) or 0,
        note = tostring(t.note or ""),
        _preHydrate = t._preHydrate == true or nil,
    }
end

local function copyLog(e)
    if type(e) ~= "table" then return nil end
    return {
        id = tostring(e.id or ""),
        dir = tostring(e.dir or "player"),
        owner = tostring(e.owner or "player"),
        target = tostring(e.target or ""),
        ware = tostring(e.ware or ""),
        wareName = tostring(e.wareName or ""),
        status = tostring(e.status or ""),
        at = tonumber(e.at) or 0,
        note = tostring(e.note or ""),
        knownToPlayer = e.knownToPlayer == true,
        _preHydrate = e._preHydrate == true or nil,
    }
end

local function publicTaskView(t)
    if type(t) ~= "table" then return nil end
    local req = math.max(1, tonumber(t.required) or 100)
    local prog = clamp(t.progress or 0, 0, req)
    local pct = math.floor((prog * 100) / req + 0.5)
    local labelName = trim(t.wareName)
    if labelName == "" then labelName = "unidentified design" end
    return {
        id = t.id,
        kind = t.kind,
        dir = t.dir,
        owner = t.owner,
        target = t.target,
        targetName = facLabel(t.target),
        ownerName = facLabel(t.owner),
        ware = t.ware,
        wareName = labelName,
        macro = t.macro,
        class = t.class,
        agentId = t.agentId,
        agentName = t.agentName,
        scout = t.scout,
        progress = prog,
        required = req,
        pct = pct,
        scans = tonumber(t.scans) or 0,
        status = t.status,
        startedAt = t.startedAt,
        updatedAt = t.updatedAt,
        note = t.note,
    }
end

local function trimStores(S)
    while #S.tasks > A.BLUEPRINT_MAX_TASKS do
        local dropped = false
        for i = 1, #S.tasks do
            local st = S.tasks[i] and S.tasks[i].status
            if st ~= "active" and st ~= "granting" then
                table.remove(S.tasks, i)
                dropped = true
                break
            end
        end
        if not dropped then table.remove(S.tasks, 1) end
    end
    while #S.log > A.BLUEPRINT_MAX_LOG do
        table.remove(S.log, 1)
    end
end

local function save()
    local S = ensureState()
    if not (A.StoreCard and A.NewCard) then return false end
    local c = A.NewCard()
    c.bv = A.BLUEPRINT_V
    c.seq = S.seq
    c.tasks = {}
    for _, t in ipairs(S.tasks) do
        local ct = copyTask(t)
        if ct then
            ct._preHydrate = nil
            c.tasks[#c.tasks + 1] = ct
        end
    end
    c.log = {}
    for _, e in ipairs(S.log) do
        local ce = copyLog(e)
        if ce then
            ce._preHydrate = nil
            c.log[#c.log + 1] = ce
        end
    end
    return A.StoreCard(TOKEN, c)
end

function A.BlueprintMerge(S, card)
    S = type(S) == "table" and S or ensureState()
    local memTasks = type(S.tasks) == "table" and S.tasks or {}
    local memLog = type(S.log) == "table" and S.log or {}
    local outTasks, byId, hadPre = {}, {}, false
    local maxSeq = tonumber(S.seq) or 0

    local function noteSeq(id)
        local n = tonumber(tostring(id or ""):match("^BP(%d+)$"))
        if n and n > maxSeq then maxSeq = n end
    end

    local function acceptTask(raw, livePre)
        local ct = copyTask(raw)
        if not ct or ct.id == "" then return end
        noteSeq(ct.id)
        if ct._preHydrate then hadPre = true end
        local idx = byId[ct.id]
        if idx then
            local cur = outTasks[idx]
            if not livePre or (ct.updatedAt or 0) >= (cur.updatedAt or 0) then
                ct._preHydrate = nil
                outTasks[idx] = ct
            end
        else
            ct._preHydrate = nil
            outTasks[#outTasks + 1] = ct
            byId[ct.id] = #outTasks
        end
    end

    if type(card) == "table" then
        if tonumber(card.seq) and tonumber(card.seq) > maxSeq then maxSeq = tonumber(card.seq) end
        if type(card.tasks) == "table" then
            for _, t in ipairs(card.tasks) do acceptTask(t, false) end
        end
    end
    for _, t in ipairs(memTasks) do
        acceptTask(t, type(t) == "table" and t._preHydrate == true)
    end

    local outLog, seenLog = {}, {}
    local function acceptLog(raw)
        local ce = copyLog(raw)
        if not ce or ce.id == "" then return end
        if ce._preHydrate then hadPre = true end
        local lk = ce.id .. "|" .. ce.status .. "|" .. tostring(ce.at or 0)
        if not seenLog[lk] then
            seenLog[lk] = true
            ce._preHydrate = nil
            outLog[#outLog + 1] = ce
        end
    end
    if type(card) == "table" and type(card.log) == "table" then
        for _, e in ipairs(card.log) do acceptLog(e) end
    end
    for _, e in ipairs(memLog) do acceptLog(e) end

    S.seq = maxSeq
    S.tasks = outTasks
    S.log = outLog
    trimStores(S)
    S.ready = true
    if hadPre then save() end
    return S
end

function A.BlueprintHydrate(cb)
    local S = ensureState()
    if S.hydrating or not A.LoadCard then
        if not A.LoadCard then S.ready = true end
        if type(cb) == "function" then pcall(cb, S) end
        return
    end
    S.hydrating = true
    A.LoadCard(TOKEN, function(card)
        S.hydrating = false
        A.BlueprintMerge(S, card)
        log("blueprint store restored: " .. #S.tasks .. " task(s)")
        if type(cb) == "function" then pcall(cb, S) end
    end)
end

function A.BlueprintResetForTest(ready)
    A._blueprint = { ready = ready == true, hydrating = false, seq = 0, tasks = {}, log = {} }
end

-- ---------------------------------------------------------------- settings & sync
function A.BlueprintEnabled()
    if type(A.BLUEPRINT) == "table" and A.BLUEPRINT.on == false then return false end
    if A.ESPIONAGE_ENABLED == false then return false end
    return true
end

function A.BlueprintSyncCfg(opts)
    local ce = type(opts) == "table" and opts.emit or nil
    return emitUi("blueprint_cfg", { on = A.BlueprintEnabled() and 1 or 0 }, ce)
end

function A.BlueprintSetEnabled(v, opts)
    A.BLUEPRINT = type(A.BLUEPRINT) == "table" and A.BLUEPRINT or {}
    A.BLUEPRINT.on = (v ~= false and v ~= 0)
    A.BlueprintSyncCfg(opts)
    return A.BLUEPRINT.on
end

-- ---------------------------------------------------------------- eligibility & kv parser
function A.BlueprintWareEligible(wareId, tags, owned, dir)
    local wid = trim(wareId)
    if wid == "" then return false, "empty_ware" end
    if tostring(dir or "player") == "player" and (owned == true or tonumber(owned) == 1) then
        return false, "already_owned"
    end
    if type(tags) == "string" then
        for tok in tags:lower():gmatch("[%w_%-]+") do
            if BAD_TAGS[tok] then return false, "forbidden_tag:" .. tok end
        end
    elseif type(tags) == "table" then
        for k, v in pairs(tags) do
            local tag = type(k) == "number" and tostring(v) or (v and tostring(k) or "")
            tag = trim(tag):lower()
            if tag ~= "" and BAD_TAGS[tag] then return false, "forbidden_tag:" .. tag end
        end
    end
    return true
end

local function parseKv(param)
    if type(param) == "table" then return param end
    local out = {}
    for seg in tostring(param or ""):gmatch("[^|]+") do
        local k, v = seg:match("^([^=]+)=(.*)$")
        if k then out[trim(k)] = v end
    end
    return out
end

-- ---------------------------------------------------------------- voiced reports (VOICE-ALL, 0 TEMPLATE)
-- Title must NEVER contain "GOVERNOR" so InboxCategory keeps reports in RECORDS.
local function deliverReport(msg, opts)
    local title = trim(msg.title or "Intelligence Desk Report")
    local body = trim(msg.body or "")
    local sender = trim(msg.sender or "Intelligence Directorate")
    local facts = type(msg.facts) == "table" and msg.facts or { body }
    local brief = trim(msg.brief or "Report this intelligence outcome concisely to your commander using only the facts. Do not use the word Governor in the subject.")
    local speaker = type(msg.speaker) == "table" and msg.speaker or { name = sender, role = "Intelligence Directorate", faction = "Player" }
    local ce = type(opts) == "table" and opts.emit or nil

    if type(A.Voice) == "function" and not (type(opts) == "table" and opts.plainOnly == true) then
        A.Voice({
            family = "blueprint_theft",
            speaker = speaker,
            facts = facts,
            brief = brief,
            plain = { title = title, body = body, sender = sender },
            record = body,
            sender = sender,
            priority = msg.priority or "normal",
            key = msg.key or ("bpt|" .. title .. "|" .. body),
        })
        return
    end
    emitUi("comms_incoming", {
        title = title,
        body = body,
        sender = sender,
        priority = msg.priority or "normal",
    }, ce)
end

-- ---------------------------------------------------------------- authority, doctrine & character refusal (DOCTRINE-FIT-1)
local function parseClearanceLevel(v)
    if tonumber(v) then return tonumber(v) end
    local up = trim(v):upper()
    if up == "TOP SECRET" or up == "HIGH" then return 3 end
    if up == "SECRET" or up == "MED" then return 2 end
    if up == "BASIC" or up == "LOW" then return 1 end
    return 0
end

local function cardIsActiveTopSecret(c)
    return type(c) == "table" and (tonumber(c.l) or 0) >= 3 and (c.st == nil or c.st == "granted")
end

local function checkPlayerAuthority(spec, opts)
    if spec.civilian == true then
        return false, "civilian_crew", "Civilian crew stay outside naval intelligence operations (CIVIL-CREW-2)."
    end
    if spec.byPlayer == true or spec.isDirector == true then
        return true
    end
    local cardClr = (type(opts) == "table" and type(opts.card) == "table" and type(opts.card.clr) == "table") and opts.card.clr or nil
    if cardClr and cardClr.st ~= nil and cardClr.st ~= "granted" then
        return false, "authority_top_secret", "Requires active TOP SECRET clearance; current clearance is " .. tostring(cardClr.st) .. " (Code s.75.2)."
    end
    local clr = parseClearanceLevel(spec.clearance)
    if clr >= 3 then return true end
    if type(opts) == "table" and type(opts.card) == "table" then
        if type(A.ClearanceHeld) == "function" then
            local ok, held = pcall(A.ClearanceHeld, opts.card, "high", "player", spec.callerWho)
            if ok then
                if type(held) == "table" and cardIsActiveTopSecret(held) then return true end
                if type(held) ~= "table" and tonumber(held) and tonumber(held) >= 3 then return true end
            end
        elseif cardIsActiveTopSecret(cardClr) then
            return true
        end
    end
    return false, "authority_top_secret", "Requires the Intelligence Directorate with TOP SECRET clearance or your personal order (Code s.75.2)."
end

local function checkReconDoctrine(spec, opts)
    if spec.overrideDoctrine == true then return true end
    local lines
    if type(opts) == "table" and type(opts.tenets) == "table" then
        lines = opts.tenets
    elseif type(A.DocTenetLines) == "function" then
        lines = A.DocTenetLines("recon")
    elseif A.DocLines and (not A.DOC_CFG or A.DOC_CFG.enabled ~= false) and A._docs and type(A._docs.player) == "table" then
        lines = A.DocLines(A._docs.player, "recon")
    else
        lines = {}
    end
    local isAlly = (spec.isAlly == true) or (tonumber(spec.rel or 0) >= 0.25)
    for _, line in ipairs(lines) do
        local raw = (type(line) == "table") and line.t or line
        local low = tostring(raw or ""):lower()
        if isAlly and (low:find("no covert action against all", 1, true)
            or low:find("no espionage against all", 1, true)
            or low:find("never spy on all", 1, true)
            or low:find("do not spy on all", 1, true)) then
            return false, "doctrine_allies", "Recon doctrine bars covert action against allied powers (" .. trim(raw) .. ")."
        end
        if low:find("no industrial espionage", 1, true)
            or low:find("never steal blueprint", 1, true)
            or low:find("never steal design", 1, true)
            or low:find("no blueprint theft", 1, true) then
            return false, "doctrine_forbid", "Recon doctrine forbids blueprint theft (" .. trim(raw) .. ")."
        end
    end
    return true
end

local function checkOfficerConscience(spec, target, opts)
    if spec.overrideProtest == true or (type(opts) == "table" and opts.skipOfficerRefusal == true) then
        return true
    end
    local off = type(spec.officer) == "table" and spec.officer or nil
    if not off then return true end
    local duty = tonumber(off.duty or off.honour or 0) or 0
    local loyalty = tonumber(off.loyalty or 5) or 5
    local isAlly = (spec.isAlly == true) or (tonumber(spec.rel or 0) >= 0.25)
    if (duty >= 8 and loyalty <= 5) or (isAlly and duty >= 7) then
        local thresh = clamp(45 + (duty - 7) * 10 - math.max(0, loyalty - 5) * 5, 20, 85)
        local r = roll100("bpt:refuse:" .. tostring(off.token or off.name or "officer") .. ":" .. tostring(target) .. ":" .. tostring(spec.day or gameDay(opts)))
        if r <= thresh then
            return false, "officer_refused", tostring(off.name or "The officer") .. " declined the covert design theft operation on conscience."
        end
    end
    return true
end

-- ---------------------------------------------------------------- agent roster lookup & burn
local function lookupAgentRecord(aid, owner, opts)
    aid = trim(aid)
    if aid == "" then return nil end
    if type(opts) == "table" and type(opts.agents) == "table" then
        for _, a in ipairs(opts.agents) do
            if type(a) == "table" and tostring(a.id or "") == aid then return a end
        end
    end
    if owner ~= "player" and type(opts) == "table" and type(opts.aiAgents) == "table" then
        for _, a in ipairs(opts.aiAgents) do
            if type(a) == "table" and tostring(a.id or "") == aid then return a end
        end
    end
    if owner == "player" and type(A._blueprintAgents) == "table" then
        for _, a in ipairs(A._blueprintAgents) do
            if type(a) == "table" and tostring(a.id or "") == aid then return a end
        end
    end
    if owner ~= "player" and type(A._aiAgents) == "table" then
        for _, a in ipairs(A._aiAgents) do
            if type(a) == "table" and tostring(a.id or "") == aid then return a end
        end
    end
    return nil
end

local function burnPlayerAgent(agentId, target, agentName, opts)
    if type(opts) == "table" and type(opts.onBurn) == "function" then
        pcall(opts.onBurn, agentId, target, agentName)
    elseif trim(agentId) ~= "" and type(A.WithCard) == "function" then
        pcall(A.WithCard, "aic_agents", function(card)
            if type(card) ~= "table" or type(card.agents) ~= "table" then return end
            for _, a in ipairs(card.agents) do
                if type(a) == "table" and tostring(a.id or "") == tostring(agentId) then
                    a.st = "burned"
                end
            end
        end)
    end
    if type(A.AiEspHeatAdd) == "function" then
        pcall(A.AiEspHeatAdd, target)
    end
end

-- ---------------------------------------------------------------- task lifecycle
function A.BlueprintStartTask(spec, opts)
    if not A.BlueprintEnabled() then
        return { ok = false, reason = "disabled", why = "Industrial espionage is switched off." }
    end
    if type(spec) ~= "table" then
        return { ok = false, reason = "bad_spec", why = "No operation details supplied." }
    end
    local dir = trim(spec.dir or "player")
    if dir ~= "player" and dir ~= "ai" then
        return { ok = false, reason = "bad_dir", why = "Invalid espionage direction." }
    end
    local owner = trim(spec.owner or (dir == "player" and "player" or ""))
    local target = trim(spec.target or "")
    if owner == "" or target == "" or owner == target then
        return { ok = false, reason = "bad_target", why = "Target and operating power must differ." }
    end
    if dir == "player" and BAD_FACS[target] then
        return { ok = false, reason = "bad_target", why = "Target holds no recoverable blueprint network." }
    end

    local cls = trim(spec.class or "ship_m")
    if not CLASS_REQ[cls] then
        return { ok = false, reason = "bad_class", why = "Unsupported hull or module class." }
    end

    local wid = trim(spec.ware or "")
    if wid ~= "" then
        local okW, whyW = A.BlueprintWareEligible(wid, spec.tags, spec.owned, dir)
        if not okW then
            return { ok = false, reason = whyW, why = "Design is not eligible for industrial theft." }
        end
    end

    if dir == "player" then
        local okAuth, whyCode, whyAuth = checkPlayerAuthority(spec, opts)
        if not okAuth then
            return { ok = false, reason = whyCode, why = whyAuth }
        end
        local okDoc, docCode, docWhy = checkReconDoctrine(spec, opts)
        if not okDoc then
            return { ok = false, reason = docCode, why = docWhy }
        end
        local okCon, conCode, conWhy = checkOfficerConscience(spec, target, opts)
        if not okCon then
            return { ok = false, reason = conCode, why = conWhy }
        end
    end

    local S = ensureState()
    for _, ex in ipairs(S.tasks) do
        if ex.status == "active" and ex.dir == dir and ex.owner == owner and ex.target == target
            and ((wid ~= "" and ex.ware == wid) or (wid == "" and ex.class == cls and ex.ware == "")) then
            return { ok = false, reason = "duplicate_task", why = "An active design acquisition is already underway for that target." }
        end
    end

    local now = gameNow(opts)
    S.seq = S.seq + 1
    local t = {
        id = "BP" .. tostring(S.seq),
        kind = "gather_design",
        dir = dir,
        owner = owner,
        target = target,
        ware = wid,
        wareName = trim(spec.wareName or spec.wname or ""),
        macro = trim(spec.macro or ""),
        class = cls,
        agentId = trim(spec.agentId or "") ~= "" and trim(spec.agentId) or nil,
        agentName = trim(spec.agentName or "") ~= "" and trim(spec.agentName) or nil,
        scout = trim(spec.scout or "") ~= "" and trim(spec.scout) or nil,
        progress = 0,
        required = tonumber(spec.required) or CLASS_REQ[cls],
        scans = 0,
        status = "active",
        startedAt = now,
        updatedAt = now,
        knownToPlayer = (dir == "player"),
        ciHeat = 0,
        note = trim(spec.note or ""),
        _preHydrate = (S.ready ~= true) or nil,
    }
    S.tasks[#S.tasks + 1] = t
    trimStores(S)
    if S.ready then save() end
    log("TASK started " .. t.id .. " dir=" .. dir .. " " .. owner .. "->" .. target .. " cls=" .. cls .. (wid ~= "" and (" ware=" .. wid) or ""))
    return { ok = true, task = publicTaskView(t) }
end

function A.BlueprintCancelTask(tid, reason, opts)
    local S = ensureState()
    local key = trim(tid)
    for _, t in ipairs(S.tasks) do
        if t.id == key and (t.status == "active" or t.status == "granting") then
            t.status = "cancelled"
            t.updatedAt = gameNow(opts)
            t.note = trim(reason or "cancelled")
            if S.ready then save() end
            log("TASK cancelled " .. t.id)
            return true
        end
    end
    return false
end

-- ---------------------------------------------------------------- outcome recording & exposure
local function recordOutcomeLog(S, t, now)
    S.log[#S.log + 1] = {
        id = t.id,
        dir = t.dir,
        owner = t.owner,
        target = t.target,
        ware = t.ware,
        wareName = t.wareName,
        status = t.status,
        at = now,
        note = t.note,
        knownToPlayer = t.knownToPlayer == true,
        _preHydrate = (S.ready ~= true) or nil,
    }
    trimStores(S)
end

local function handleExposure(t, secNm, ciHeat, opts)
    local now = gameNow(opts)
    local day = gameDay(opts)
    local S = ensureState()
    t.status = "exposed"
    t.updatedAt = now
    t.knownToPlayer = true
    t.ciHeat = ciHeat

    local ce = type(opts) == "table" and opts.emit or nil
    local agentNm = t.agentName or (t.dir == "player" and "your operative" or "a foreign operative")
    local wherePart = (trim(secNm) ~= "") and (" in " .. trim(secNm)) or ""

    if t.dir == "player" then
        local targetNm = facNoun(t.target, "a foreign realm")
        local designNm = (t.wareName ~= "") and t.wareName or "target schematics"
        t.note = "compromised gathering " .. designNm

        burnPlayerAgent(t.agentId, t.target, t.agentName or "Your agent", opts)
        if type(A.HarmRecord) == "function" then
            pcall(A.HarmRecord, {
                k = "spy_caught",
                by = "player",
                on = t.target,
                t = now,
                w = trim(secNm),
                x = t.agentName or "",
                src = "lua:blueprint",
                vs = 1,
                dk = "bp:" .. t.id,
            })
        end
        emitUi("espionage_exposed", {
            faction = t.target,
            name = t.agentName or "Your agent",
        }, ce)
        if type(A.AddWorldEvent) == "function" then
            A._worldEvents = A.AddWorldEvent(A._worldEvents or {}, "intel", t.target, "player",
                targetNm .. " counter-intelligence exposed an industrial espionage ring targeting " .. designNm, day,
                { sec = trim(secNm), af = t.target, bf = "player", cred = 90, src = "lua:blueprint" })
            if A.PersistWorldEvents then pcall(A.PersistWorldEvents) end
        end
        if type(A.RecordIntel) == "function" then
            pcall(A.RecordIntel, {
                sid = "bpexp:" .. t.id,
                skey = "bpexp:" .. t.id,
                d = day,
                src = "directorate",
                how = "espionage loss",
                cred = 95,
                tt = "Operation " .. t.id .. " (" .. designNm .. ") against " .. targetNm .. " was compromised" .. wherePart .. ".",
            }, "player")
        end
        local body = agentNm .. " was exposed gathering " .. designNm .. " schematics from " .. targetNm .. wherePart .. "."
        deliverReport({
            title = "Espionage team compromised",
            body = body,
            sender = "Intelligence Directorate",
            facts = { body },
            key = "bp|exp|" .. t.id,
        }, opts)
    else
        local ownerNm = facNoun(t.owner, "a foreign power")
        local designNm = (t.wareName ~= "") and t.wareName or "fleet schematics"
        t.note = "foreign spy caught stealing " .. designNm

        if type(A.HarmRecord) == "function" then
            pcall(A.HarmRecord, {
                k = "spy_caught",
                by = t.owner,
                on = "player",
                t = now,
                w = trim(secNm),
                x = t.agentName or "",
                src = "lua:blueprint",
                vs = 1,
                dk = "bp:" .. t.id,
            })
        end
        if type(A.AddWorldEvent) == "function" then
            A._worldEvents = A.AddWorldEvent(A._worldEvents or {}, "intel", "player", t.owner,
                "Security caught an agent of " .. ownerNm .. " stealing " .. designNm .. " schematics", day,
                { sec = trim(secNm), af = "player", bf = t.owner, cred = 95, src = "lua:blueprint" })
            if A.PersistWorldEvents then pcall(A.PersistWorldEvents) end
        end
        if type(A.RecordIntel) == "function" then
            pcall(A.RecordIntel, {
                sid = "bpci:" .. t.id,
                skey = "bpci:" .. t.id,
                d = day,
                src = "counter-intelligence",
                how = "ci arrest",
                cred = 95,
                tt = "Counter-intelligence caught an operative of " .. ownerNm .. " collecting " .. designNm .. " blueprints" .. wherePart .. ".",
            }, "player")
        end
        local body = "Security uncovered an operative of " .. ownerNm .. " stealing " .. designNm .. " schematics" .. wherePart .. "."
        deliverReport({
            title = "Foreign blueprint spy caught",
            body = body,
            sender = "Counter-Intelligence",
            facts = { body },
            key = "bp|ci|" .. t.id,
        }, opts)
    end

    recordOutcomeLog(S, t, now)
    if S.ready then save() end
    log("EXPOSED " .. t.id .. " dir=" .. t.dir .. " heat=" .. tostring(ciHeat))
end

local function computeExposureRisk(t, lvl, opts)
    local S_ci = 0
    if type(opts) == "table" and tonumber(opts.ciHeat) then
        S_ci = tonumber(opts.ciHeat)
    elseif type(A.CounterIntelHeat) == "function" then
        local ok, h = pcall(A.CounterIntelHeat, t.target)
        if ok and tonumber(h) then S_ci = tonumber(h) end
    end
    local guile = 5
    local ag = lookupAgentRecord(t.agentId, t.owner, opts)
    if type(ag) == "table" and type(ag.tr) == "table" and tonumber(ag.tr.guile) then
        guile = tonumber(ag.tr.guile)
    end
    local clsExtra = (t.class == "ship_xl" and 6) or (t.class == "ship_l" and 4) or (t.class == "module" and 3) or 0
    local risk = 10 + clamp(lvl, 0, 3) * 5 + clsExtra + math.floor(S_ci * 0.5) - (guile - 5) * 2
    return clamp(risk, 5, 75), S_ci
end

local function findActiveTaskForScan(S, dir, scan, cls, wid, opts)
    local targetFac = trim(dir == "player" and scan.tfac or scan.sfac)
    local scoutCode = trim(scan.scanner)
    local exactScout, exactWare, clsMatch = nil, nil, nil
    for _, t in ipairs(S.tasks) do
        if t.status == "active" and t.dir == dir then
            local matchFac = (dir == "player" and t.target == targetFac) or (dir == "ai" and t.owner == targetFac and t.target == "player")
            if matchFac then
                local matchWare = (t.ware == wid) or (t.ware == "" and t.class == cls)
                if matchWare then
                    if t.scout and scoutCode ~= "" and t.scout == scoutCode then
                        exactScout = exactScout or t
                    elseif t.ware == wid then
                        exactWare = exactWare or t
                    else
                        clsMatch = clsMatch or t
                    end
                end
            end
        end
    end
    if exactScout or exactWare or clsMatch then
        return exactScout or exactWare or clsMatch
    end

    -- Reverse espionage: only open an AI task if the scanning faction already runs an active AI agent on player.
    if dir == "ai" and not (type(opts) == "table" and opts.autoAiTask == false) then
        local roster = (type(opts) == "table" and type(opts.aiAgents) == "table" and opts.aiAgents) or A._aiAgents or {}
        for _, a in ipairs(roster) do
            if type(a) == "table" and not a.gone and not a.over and a.owner == targetFac and a.target == "player" then
                local r = A.BlueprintStartTask({
                    dir = "ai",
                    owner = targetFac,
                    target = "player",
                    class = cls,
                    ware = wid,
                    wareName = trim(scan.wname or ""),
                    macro = trim(scan.macro or ""),
                    agentId = tostring(a.id or ""),
                    agentName = tostring(a.name or a.nm or ""),
                    scout = scoutCode,
                }, opts)
                if r and r.ok and r.task then
                    for _, nt in ipairs(S.tasks) do
                        if nt.id == r.task.id then return nt end
                    end
                end
                break
            end
        end
    end
    return nil
end

-- ---------------------------------------------------------------- scan & grant handlers
function A.BlueprintOnScan(param, opts)
    if not A.BlueprintEnabled() then return { ok = false, reason = "disabled" } end
    local scan = parseKv(param)
    local dir = trim(scan.dir)
    if dir ~= "player" and dir ~= "ai" then return { ok = false, reason = "bad_dir" } end

    local wid = trim(scan.ware)
    local cls = trim(scan.cls or scan.class or "ship_m")
    if not CLASS_REQ[cls] then cls = "ship_m" end
    local okW, whyW = A.BlueprintWareEligible(wid, scan.tags, scan.owned, dir)
    if not okW then return { ok = false, reason = whyW } end

    local S = ensureState()
    local t = findActiveTaskForScan(S, dir, scan, cls, wid, opts)
    if not t then return { ok = false, reason = "no_matching_task" } end

    if t.ware == "" then t.ware = wid end
    if t.wareName == "" and trim(scan.wname) ~= "" then t.wareName = trim(scan.wname) end
    if t.macro == "" and trim(scan.macro) ~= "" then t.macro = trim(scan.macro) end

    local lvl = clamp(tonumber(scan.lvl) or 1, 0, 3)
    local baseGain = SCAN_GAIN[lvl] or 25
    local ag = lookupAgentRecord(t.agentId, t.owner, opts)
    local agAlive = type(ag) == "table" and ag.st ~= "burned" and not ag.gone and not ag.over
    local bonus = agAlive and (AGENT_BONUS[tostring(ag.tier or "low")] or 0) or 0
    local gain = baseGain + bonus

    t.scans = (tonumber(t.scans) or 0) + 1
    local risk, ciHeat = computeExposureRisk(t, lvl, opts)
    local seed = "bpt:exp:" .. t.id .. ":" .. tostring(t.scans) .. ":" .. tostring(scan.target or scan.macro or wid)
    local r = roll100(seed)
    if r <= risk then
        handleExposure(t, scan.sec, ciHeat, opts)
        return { ok = true, exposed = true, task = t.knownToPlayer and publicTaskView(t) or nil, roll = r, risk = risk }
    end

    local now = gameNow(opts)
    t.progress = clamp((tonumber(t.progress) or 0) + gain, 0, t.required)
    t.updatedAt = now

    if t.progress >= t.required then
        if t.dir == "player" then
            t.status = "granting"
            local ce = type(opts) == "table" and opts.emit or nil
            emitUi("blueprint_grant", { tid = t.id, ware = t.ware }, ce)
        else
            t.status = "completed"
            t.note = "design acquired by foreign intelligence"
            local ownerNm = facNoun(t.owner, "foreign intelligence")
            if type(A.RecordIntel) == "function" then
                pcall(A.RecordIntel, {
                    sid = "bpai:" .. t.id,
                    skey = "bpai:" .. t.id,
                    d = gameDay(opts),
                    src = "agent",
                    how = "espionage",
                    cred = 90,
                    tt = ownerNm .. " operatives acquired the " .. ((t.wareName ~= "") and t.wareName or "target") .. " blueprint.",
                }, t.owner)
            end
            recordOutcomeLog(S, t, now)
        end
    end

    if S.ready then save() end
    log("SCAN " .. t.id .. " dir=" .. t.dir .. " ware=" .. wid .. " lvl=" .. lvl .. " +" .. gain .. " (" .. t.progress .. "/" .. t.required .. ") status=" .. t.status)
    return { ok = true, exposed = false, gain = gain, task = t.knownToPlayer and publicTaskView(t) or nil }
end

function A.BlueprintOnGranted(param, opts)
    local ev = parseKv(param)
    local tid = trim(ev.tid)
    if tid == "" then return false end
    local S = ensureState()
    local now = gameNow(opts)
    local day = gameDay(opts)
    for _, t in ipairs(S.tasks) do
        if t.id == tid then
            if trim(ev.wname) ~= "" then t.wareName = trim(ev.wname) end
            if tonumber(ev.ok) == 1 then
                t.status = "completed"
                t.updatedAt = now
                t.note = "blueprint unlocked"
                local designNm = (t.wareName ~= "") and t.wareName or "target design"
                local targetNm = facNoun(t.target, "a foreign realm")
                if type(A.RecordIntel) == "function" then
                    pcall(A.RecordIntel, {
                        sid = "bp:" .. t.id,
                        skey = "bp:" .. t.id,
                        d = day,
                        src = "directorate",
                        how = "design theft",
                        cred = 100,
                        tt = "Intelligence acquired the " .. designNm .. " blueprint from " .. targetNm .. ".",
                    }, "player")
                end
                local body = "Intelligence delivered the " .. designNm .. " blueprint recovered from " .. targetNm .. "."
                deliverReport({
                    title = "Design acquired: " .. designNm,
                    body = body,
                    sender = "Intelligence Directorate",
                    facts = { body },
                    key = "bp|done|" .. t.id,
                }, opts)
                recordOutcomeLog(S, t, now)
                if S.ready then save() end
                log("GRANTED " .. t.id .. " ware=" .. tostring(t.ware))
                return true
            else
                t.status = "failed"
                t.updatedAt = now
                t.note = trim(ev.why or "grant_refused")
                recordOutcomeLog(S, t, now)
                if S.ready then save() end
                log("GRANT REFUSED " .. t.id .. " why=" .. t.note)
                return false
            end
        end
    end
    return false
end

-- Two-way espionage pass: AI agents inside player space advance active AI gather_design tasks.
function A.BlueprintAiTick(agents, day, opts)
    if not A.BlueprintEnabled() then return 0 end
    local S = ensureState()
    local list = type(agents) == "table" and agents or A._aiAgents or {}
    if #list == 0 then return 0 end
    local advanced = 0
    for _, t in ipairs(S.tasks) do
        if t.status == "active" and t.dir == "ai" then
            for _, a in ipairs(list) do
                if type(a) == "table" and not a.gone and not a.over and a.owner == t.owner and a.target == "player" then
                    t.scans = (tonumber(t.scans) or 0) + 1
                    local risk, ciHeat = computeExposureRisk(t, 1, opts)
                    local r = roll100("bpt:aitick:" .. t.id .. ":" .. tostring(day or gameDay(opts)) .. ":" .. tostring(t.scans))
                    if r <= risk then
                        handleExposure(t, "", ciHeat, opts)
                    else
                        t.progress = clamp((tonumber(t.progress) or 0) + 15, 0, t.required)
                        t.updatedAt = gameNow(opts)
                        if t.progress >= t.required then
                            t.status = "completed"
                            t.note = "design acquired by foreign agent"
                            if type(A.RecordIntel) == "function" then
                                local ownerNm = facNoun(t.owner, "foreign intelligence")
                                pcall(A.RecordIntel, {
                                    sid = "bpai:" .. t.id,
                                    skey = "bpai:" .. t.id,
                                    d = tonumber(day) or gameDay(opts),
                                    src = "agent",
                                    how = "espionage",
                                    cred = 90,
                                    tt = ownerNm .. " operatives acquired the " .. ((t.wareName ~= "") and t.wareName or "target") .. " blueprint.",
                                }, t.owner)
                            end
                            recordOutcomeLog(S, t, gameNow(opts))
                        end
                    end
                    advanced = advanced + 1
                    break
                end
            end
        end
    end
    if advanced > 0 and S.ready then save() end
    return advanced
end

-- ---------------------------------------------------------------- read-only getters (S2 UI & prompt)
-- Fog of war enforced INSIDE the getter: hidden AI tasks (knownToPlayer ~= true) are excluded.
function A.BlueprintTasksView(opts)
    local S = ensureState()
    local maxRecent = (type(opts) == "table" and tonumber(opts.limit)) or 10
    if S.ready ~= true then
        return { available = false, enabled = A.BlueprintEnabled(), tasks = {}, recent = {} }
    end
    local tasks, recent = {}, {}
    for _, t in ipairs(S.tasks) do
        if (t.dir == "player" or t.knownToPlayer == true) and (t.status == "active" or t.status == "granting") then
            tasks[#tasks + 1] = publicTaskView(t)
        end
    end
    for i = #S.log, 1, -1 do
        local e = S.log[i]
        if e and (e.dir == "player" or e.knownToPlayer == true) then
            recent[#recent + 1] = {
                id = e.id,
                dir = e.dir,
                target = e.target,
                targetName = facLabel(e.target),
                ware = e.ware,
                wareName = trim(e.wareName) ~= "" and e.wareName or "design",
                status = e.status,
                at = e.at,
                note = e.note,
            }
            if #recent >= maxRecent then break end
        end
    end
    return {
        available = true,
        enabled = A.BlueprintEnabled(),
        tasks = tasks,
        recent = recent,
    }
end

function A.BlueprintAgentTask(agentId)
    local aid = trim(agentId)
    if aid == "" then return nil end
    local S = ensureState()
    if S.ready ~= true then return nil end
    for _, t in ipairs(S.tasks) do
        if t.dir == "player" and (t.status == "active" or t.status == "granting") and t.agentId == aid then
            return publicTaskView(t)
        end
    end
    return nil
end

function A.BlueprintPromptBlock(ctx, card, token)
    if not A.BlueprintEnabled() then return "" end
    local S = ensureState()
    if S.ready ~= true then return "" end
    if type(ctx) ~= "table" then return "" end
    if ctx.byPlayer ~= true then
        local hasOwnerInfo = (ctx.npc_owned ~= nil or ctx.real_facid ~= nil or ctx.faction_id ~= nil)
        local rfac = trim(ctx.real_facid or ""):lower()
        local ffac = trim(ctx.faction_id or ""):lower()
        if ctx.npc_owned == false or ctx.npc_owned == 0 or ctx.npc_owned == "0"
            or (rfac ~= "" and rfac ~= "player")
            or (ffac ~= "" and ffac ~= "player")
            or (hasOwnerInfo and type(A.NpcIsOwned) == "function" and not A.NpcIsOwned(ctx)) then
            return ""
        end
    end
    local effCard = (type(card) == "table" and card) or (type(ctx.card) == "table" and ctx.card) or nil
    local effTok = trim(token or ctx.token or "")
    local clr = parseClearanceLevel(ctx.clearance)
    local isDir = (ctx.isDirector == true or ctx.office == "director" or ctx.role == "director")
    if not isDir and effTok ~= "" and type(A.DirectorateCoreSnapshot) == "function" then
        local okS, snap = pcall(A.DirectorateCoreSnapshot)
        if okS and type(snap) == "table" and type(snap.office) == "table" and tostring(snap.office.t or "") == effTok then
            isDir = true
        end
    end
    local hasCardClr = false
    local cardRevokedOrSusp = false
    local cardClr = (type(effCard) == "table" and type(effCard.clr) == "table") and effCard.clr or nil
    if cardClr then
        cardRevokedOrSusp = (cardClr.st ~= nil and cardClr.st ~= "granted")
        hasCardClr = cardIsActiveTopSecret(cardClr)
    end
    -- CLAUDE (Gemini offline) #166 review P1: the briefing only READS the clearance this turn already resolved (the card above,
    -- ctx.clearance below). It no longer asks A.ClearanceHeld for "high": that call grants on first meeting and, BY THE POST,
    -- raises the card to the level asked for - a briefing turned an own officer's BASIC card into TOP SECRET just by being built.
    if not (isDir or ctx.byPlayer == true or hasCardClr or ((not cardRevokedOrSusp) and clr >= 3)) then
        return ""
    end
    local lines = {}
    for _, t in ipairs(S.tasks) do
        if t.dir == "player" and (t.status == "active" or t.status == "granting") then
            local pv = publicTaskView(t)
            local tgt = (pv.targetName ~= "") and pv.targetName or "foreign realm"
            lines[#lines + 1] = "- " .. pv.id .. ": " .. pv.wareName .. " (" .. tgt .. ", " .. tostring(pv.pct) .. "% complete, " .. pv.status .. ")"
        end
    end
    if #lines == 0 then return "" end
    return "\n\nACTIVE DESIGN ACQUISITIONS (TOP SECRET):\n" .. table.concat(lines, "\n")
end

-- ---------------------------------------------------------------- event & tick wiring
if RegisterEvent and not A._blueprintRegistered then
    A._blueprintRegistered = true
    RegisterEvent("AIChat.blueprint_md_ready", function(_, _)
        A.BlueprintSyncCfg()
    end)
    RegisterEvent("AIChat.blueprint_scan", function(_, param)
        A.BlueprintOnScan(param)
    end)
    RegisterEvent("AIChat.blueprint_granted", function(_, param)
        A.BlueprintOnGranted(param)
    end)
    if not A._blueprintEspWrapped and type(A.EspionageTick) == "function" then
        A._blueprintEspWrapped = true
        local origTick = A.EspionageTick
        A.EspionageTick = function(...)
            local ok = pcall(origTick, ...)
            if A.BlueprintEnabled() then
                pcall(A.BlueprintAiTick, A._aiAgents, gameDay())
            end
            return ok
        end
    end
end

if A.GuardStore then
    A.GuardStore(TOKEN, save, A.BlueprintHydrate)
else
    pcall(A.BlueprintHydrate)
end

if DebugError then DebugError("[AICHAT][BLUEPRINT] aic_blueprint.lua loaded") end
