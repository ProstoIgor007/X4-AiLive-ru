-- aic_survey.lua - SPEC-SURVEY-BROKER-1 (#193):
-- Negotiable resource-probe / sector-yield survey packets (survey_packet) and radar-observed
-- ownerless derelict hull leads (derelict_lead). Versioned GuardStore persistence (SURVEY_V = 1
-- via card.sv, max 20 open leads, 6 h TTL), deterministic hull-class and engine-yield pricing,
-- p_surveyBroker (2=PROBES+DERELICTS, 1=PROBES ONLY, 0=OFF) mode gate, two-press chat confirmation
-- with pre-sale live ownership check, Pay_credit/Pay_reverse conservation, and read-only getters.
-- Pure ASCII in all literals and comments. Zero create_ship, zero invented yields, zero 3-arg AddUITriggeredEvent.

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(m)
    if DebugError then DebugError("[AICHAT][SURVEY] " .. tostring(m)) end
end

local function ledgerLog(m)
    if DebugError then DebugError("AIC LEDGER " .. tostring(m)) end
end

local TOKEN = "aic_survey"
A.SURVEY_V = 1
A.SURVEY = A.SURVEY or { mode = 2 }   -- 2 = PROBES + DERELICTS, 1 = PROBES ONLY, 0 = OFF

A.SURVEY_EXCLUDED = {
    player = true,
    xenon = true,
    khaak = true,
    criminal = true,
    smuggler = true,
    civilian = true,
    visitor = true,
    ownerless = true,
}

A.SURVEY_LIMITS = {
    maxLeads = 20,
    leadTtlS = 21600,
    earlyLossWindowS = 300,
    historyCap = 40,
    minRelation = -0.10,
    minDerelictFee = 20000,
    maxDerelictFee = 1500000,
    minPacketFee = 15000,
    maxPacketFee = 250000,
    minMult = 0.80,
    maxMult = 1.25,
    allyDiscount = 0.85,
    neutralMarkup = 1.15,
    probeBonus = 12000,
}

local HULL_CLASS_BASE = {
    S = 45000,
    M = 120000,
    L = 320000,
    XL = 650000,
}

local WARE_WEIGHTS = {
    nividium = 9000,
    silicon = 3500,
    methane = 3200,
    helium = 3200,
    hydrogen = 2800,
    rawscrap = 2600,
    ore = 2200,
    ice = 2000,
}

local VALID_KINDS = {
    derelict_lead = true,
    survey_packet = true,
}

local SURVEY_SPEAKER_ROLES = {
    envoy = true,
    representative = true,
    faction_representative = true,
    factionrepresentative = true,
    leader = true,
    head_of_state = true,
    governor = true,
    manager = true,
    captain = true,
    trader = true,
}

local STANDING_REL = {
    enemy = -0.35,
    hostile = -0.15,
    neutral = 0.0,
    cordial = 0.12,
    friendly = 0.25,
    allied = 0.45,
}

local WHY_TEXT = {
    mode_off = "survey broker offers are currently disabled in Settings",
    probes_only = "only resource survey packets are enabled in Settings (derelict leads disabled)",
    invalid_kind = "unknown survey lead type",
    excluded_faction = "this faction does not broker survey leads",
    ineligible_role = "this contact does not handle survey brokerage",
    own_crew = "your own personnel report fleet sightings without a broker fee",
    courier = "cannot settle a broker fee via courier relay",
    relation_too_low = "diplomatic standing is too hostile to trade survey intelligence",
    not_observed = "this derelict sighting is no longer tracked by our scouts",
    not_operational = "the derelict hull is no longer operational",
    already_claimed = "that hull has already been claimed by another party",
    no_sector = "unable to verify the vessel's current sector position",
    stale_survey = "this sector resource survey has gone stale",
    no_resources = "this sector holds no verified mineable resource yield",
    insufficient_credits = "insufficient credits for this survey lead",
    duplicate_payment_id = "that payment reference was already settled",
    lead_not_found = "that survey lead is no longer on offer",
    lead_expired = "that survey lead has expired and needs re-verification",
    wrong_faction = "only the observing faction can sell that survey lead",
    derelict_lost_early = "the derelict hull was destroyed before you reached its sector",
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

local function whyText(code, fallback)
    local c = low(code)
    if WHY_TEXT[c] then return WHY_TEXT[c] end
    local fb = trim(fallback)
    return (fb ~= "") and fb or "the survey lead request could not be completed"
end

local function clampHullClass(cls)
    local u = trim(cls):upper()
    if HULL_CLASS_BASE[u] then return u end
    return "M"
end

local function parseWaresSummary(raw)
    local list = {}
    local s = trim(raw)
    if s == "" then return list end
    for entry in s:gmatch("[^,;]+") do
        local w, r = entry:match("^%s*([%w_]+)%s*:%s*(%d+)%s*$")
        if w then
            local rn = math.max(0, math.min(15, int(r, 0)))
            if rn > 0 then
                list[#list + 1] = { ware = low(w), rating = rn }
            end
        end
    end
    table.sort(list, function(a, b)
        if a.rating ~= b.rating then return a.rating > b.rating end
        return a.ware < b.ware
    end)
    return list
end

local function waresSummaryText(list, topWare, topRating)
    if type(list) == "table" and #list > 0 then
        local parts = {}
        for i = 1, math.min(4, #list) do
            parts[#parts + 1] = string.format("%s %d/15", list[i].ware, list[i].rating)
        end
        return table.concat(parts, ", ")
    end
    if trim(topWare) ~= "" and int(topRating, 0) > 0 then
        return string.format("%s %d/15", trim(topWare), int(topRating, 0))
    end
    return "surveyed sector yields"
end

local function newState()
    return {
        sv = A.SURVEY_V,
        seq = 0,
        leads = {},
        sold = {},
        stats = {
            discovered = 0,
            sold = 0,
            refused = 0,
            expired = 0,
            invalidated = 0,
            refunded = 0,
        },
    }
end

A._survey = A._survey or newState()
if A._surveyLoaded == nil then A._surveyLoaded = (A.LoadCard == nil) end

local function ensureState()
    if type(A._survey) ~= "table" then A._survey = newState() end
    local S = A._survey
    S.sv = A.SURVEY_V
    S.seq = math.max(0, int(S.seq, 0))
    S.leads = type(S.leads) == "table" and S.leads or {}
    S.sold = type(S.sold) == "table" and S.sold or {}
    S.stats = type(S.stats) == "table" and S.stats or {}
    local def = newState().stats
    for k, dv in pairs(def) do
        if S.stats[k] == nil then S.stats[k] = dv end
    end
    return S
end
ensureState()

local function cloneLead(l)
    if type(l) ~= "table" then return nil end
    return {
        id = trim(l.id),
        kind = low(l.kind),
        sellerFac = low(l.sellerFac),
        shipCode = trim(l.shipCode),
        shipName = trim(l.shipName),
        hullClass = trim(l.hullClass),
        sector = trim(l.sector),
        sectorMacro = trim(l.sectorMacro),
        observer = trim(l.observer),
        topWare = low(l.topWare),
        topRating = math.max(0, int(l.topRating, 0)),
        wares = trim(l.wares),
        probes = math.max(0, int(l.probes, 0)),
        fee = math.max(0, int(l.fee, 0)),
        minFee = math.max(0, int(l.minFee, 0)),
        maxFee = math.max(0, int(l.maxFee, 0)),
        discoveredAt = math.max(0, int(l.discoveredAt, 0)),
        expiresAt = math.max(0, int(l.expiresAt, 0)),
        soldAt = math.max(0, int(l.soldAt, 0)),
        paidFee = math.max(0, int(l.paidFee, 0)),
        pid = trim(l.pid),
        refunded = (l.refunded == true),
        refundFee = math.max(0, int(l.refundFee, 0)),
        summary = trim(l.summary),
    }
end

-- REA70-ENVELOPE-1 (#208): pure 2-arg UI->MD transport via shared router.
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

local function trimSold(S)
    local cap = math.max(1, int(A.SURVEY_LIMITS.historyCap, 40))
    while #S.sold > cap do
        table.remove(S.sold, 1)
    end
end

local function trimOpenLeads(S)
    local cap = math.max(1, int(A.SURVEY_LIMITS.maxLeads, 20))
    while #S.leads > cap do
        table.remove(S.leads, 1)
    end
end

local function save()
    local S = ensureState()
    if S.holdFutureSv then return false end
    if not A.StoreCard then return false end
    local card = (A.NewCard and A.NewCard()) or {}
    card.sv = A.SURVEY_V
    card.mode = A.SurveyMode()
    card.seq = S.seq
    card.stats = {}
    for k, v in pairs(S.stats) do card.stats[k] = int(v, 0) end
    card.leads = {}
    for i = 1, #S.leads do
        local cl = cloneLead(S.leads[i])
        if cl and cl.id ~= "" then card.leads[#card.leads + 1] = cl end
    end
    card.sold = {}
    for i = 1, #S.sold do
        local cs = cloneLead(S.sold[i])
        if cs and cs.id ~= "" then card.sold[#card.sold + 1] = cs end
    end
    return A.StoreCard(TOKEN, card)
end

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

function A.SurveyMode()
    if A.TuneDef and A.TuneDef("p_surveyBroker") and A.TuneGet then
        local ok, tv = pcall(A.TuneGet, "p_surveyBroker")
        if ok and tv ~= nil then
            return clampMode(tv, 2)
        end
    end
    return clampMode(A.SURVEY and A.SURVEY.mode, 2)
end

function A.SurveyAllowsKind(kind)
    local k = low(kind)
    if not VALID_KINDS[k] then return false end
    local m = A.SurveyMode()
    if m == 0 then return false end
    if m == 1 then return (k == "survey_packet") end
    return true
end

function A.SurveySyncMd()
    pcall(emitUi, "survey_cfg", { mode = A.SurveyMode() })
end

function A.SurveyPrune(nowOverride)
    local S = ensureState()
    local ts = nowSec(nowOverride)
    local m = A.SurveyMode()
    local kept, dropped = {}, 0
    for i = 1, #S.leads do
        local l = S.leads[i]
        local alive = type(l) == "table" and l.id ~= ""
        if alive and l.expiresAt > 0 and ts >= l.expiresAt then
            alive = false
            S.stats.expired = int(S.stats.expired, 0) + 1
        end
        if alive and not A.SurveyAllowsKind(l.kind) then
            alive = false
        end
        if alive then
            kept[#kept + 1] = l
        else
            dropped = dropped + 1
        end
    end
    S.leads = kept
    if m <= 0 then
        local tm = rawget(_G, "X4_Terminal_Menu")
        if tm and tm._pendingAction and tm._pendingAction.control == "aic_survey" then
            tm._pendingAction = nil
            tm._payArmed = nil
        end
    elseif m == 1 then
        local tm = rawget(_G, "X4_Terminal_Menu")
        if tm and tm._pendingAction and tm._pendingAction.control == "aic_survey"
           and tm._pendingAction.leadKind == "derelict_lead" then
            tm._pendingAction = nil
            tm._payArmed = nil
        end
    end
    if dropped > 0 then save() end
    return dropped
end

function A.SurveySetMode(v)
    local n = clampMode(v, 2)
    A.SURVEY = A.SURVEY or {}
    A.SURVEY.mode = n
    A.SurveyPrune()
    A.SurveySyncMd()
    save()
    return true   -- aic_tune.lua rejects setters returning false
end

function A.SurveyResetForTest(ready)
    A._survey = newState()
    A.SURVEY = { mode = 2 }
    A._surveyChatAwait = {}
    A._surveyRefundAwait = {}
    A._surveyConvLive = {}
    A._surveyConvGen = 0
    if ready ~= nil then
        A._surveyLoaded = (ready == true)
    else
        A._surveyLoaded = (A.LoadCard == nil)
    end
    A._surveyHydrated = (A._surveyLoaded == true) and true or nil
    return A._survey
end

local function mergeLoadedCard(card)
    local S = ensureState()
    if type(card) ~= "table" then return end
    local sv = tonumber(card.sv)
    if sv and sv > A.SURVEY_V then
        S.holdFutureSv = true
        log(string.format("future card sv=%d > supported v%d; holding writes", math.floor(sv), A.SURVEY_V))
        return
    end
    S.holdFutureSv = nil
    if card.mode ~= nil then
        A.SURVEY.mode = clampMode(card.mode, 2)
    end
    S.seq = math.max(S.seq, int(card.seq, 0))
    if type(card.stats) == "table" then
        for k, _ in pairs(S.stats) do
            if card.stats[k] ~= nil then
                S.stats[k] = math.max(int(S.stats[k], 0), int(card.stats[k], 0))
            end
        end
    end
    if type(card.leads) == "table" then
        local seen = {}
        local merged = {}
        for i = 1, #S.leads do
            local cl = cloneLead(S.leads[i])
            if cl and cl.id ~= "" then
                seen[cl.id] = true
                merged[#merged + 1] = cl
            end
        end
        for i = 1, #card.leads do
            local cl = cloneLead(card.leads[i])
            if cl and cl.id ~= "" and not seen[cl.id] then
                seen[cl.id] = true
                merged[#merged + 1] = cl
            end
        end
        S.leads = merged
        trimOpenLeads(S)
    end
    if type(card.sold) == "table" then
        local seenS = {}
        local mergedS = {}
        for i = 1, #card.sold do
            local cs = cloneLead(card.sold[i])
            if cs and cs.id ~= "" and not seenS[cs.id] then
                seenS[cs.id] = true
                mergedS[#mergedS + 1] = cs
            end
        end
        for i = 1, #S.sold do
            local cs = cloneLead(S.sold[i])
            if cs and cs.id ~= "" and not seenS[cs.id] then
                seenS[cs.id] = true
                mergedS[#mergedS + 1] = cs
            end
        end
        S.sold = mergedS
        trimSold(S)
    end
end

function A.SurveyHydrate()
    if A._surveyHydrated then return end
    if not A.LoadCard then
        A._surveyLoaded = true
        return
    end
    A._surveyHydrated = true
    A.LoadCard(TOKEN, function(card)
        A._surveyLoaded = true
        if type(card) == "table" then
            mergeLoadedCard(card)
        end
        A.SurveyPrune()
        A.SurveySyncMd()
    end)
end

-- ---------------------------------------------------------------- deterministic pricing

function A.SurveyQuote(spec)
    if type(spec) ~= "table" then return nil, "invalid_spec" end
    local kind = low(spec.kind)
    if not VALID_KINDS[kind] then return nil, "invalid_kind" end
    local L = A.SURVEY_LIMITS
    local rel = tonumber(spec.relation) or 0.0
    local relMult = 1.0
    if rel >= 0.10 then
        relMult = L.allyDiscount
    elseif rel < 0.0 then
        relMult = L.neutralMarkup
    end

    local rawFee, minBand, maxBand
    if kind == "derelict_lead" then
        local hc = clampHullClass(spec.hullClass or spec.cls)
        local base = HULL_CLASS_BASE[hc] or HULL_CLASS_BASE.M
        rawFee = math.floor(base * relMult + 0.5)
        rawFee = math.max(L.minDerelictFee, math.min(L.maxDerelictFee, rawFee))
        minBand = math.max(L.minDerelictFee, math.floor(rawFee * L.minMult + 0.5))
        maxBand = math.min(L.maxDerelictFee, math.floor(rawFee * L.maxMult + 0.5))
    else
        local wares = type(spec.waresList) == "table" and spec.waresList or parseWaresSummary(spec.wares)
        local score = 0
        for i = 1, #wares do
            local wt = WARE_WEIGHTS[wares[i].ware] or 1800
            score = score + wares[i].rating * wt
        end
        if score <= 0 and int(spec.topRating, 0) > 0 then
            local wt = WARE_WEIGHTS[low(spec.topWare)] or 1800
            score = int(spec.topRating, 0) * wt
        end
        local probes = math.max(0, int(spec.probes, 0))
        if probes > 0 then
            score = score + L.probeBonus
        end
        if score <= 0 then return nil, "no_resources" end
        rawFee = math.floor(score * relMult + 0.5)
        rawFee = math.max(L.minPacketFee, math.min(L.maxPacketFee, rawFee))
        minBand = math.max(L.minPacketFee, math.floor(rawFee * L.minMult + 0.5))
        maxBand = math.min(L.maxPacketFee, math.floor(rawFee * L.maxMult + 0.5))
    end
    return {
        kind = kind,
        fee = rawFee,
        minFee = minBand,
        maxFee = math.max(minBand, maxBand),
    }
end

-- ---------------------------------------------------------------- ingestion & queries

function A.SurveyIngestDerelict(rec, nowOverride)
    if type(rec) ~= "table" then return nil, "invalid_rec" end
    if not A.SurveyAllowsKind("derelict_lead") then return nil, A.SurveyMode() == 0 and "mode_off" or "probes_only" end
    local fac = low(rec.sellerFac or rec.fac)
    if fac == "" or A.SURVEY_EXCLUDED[fac] then return nil, "excluded_faction" end
    local idcode = trim(rec.idcode or rec.shipCode or rec.ship):upper()
    if idcode == "" then return nil, "missing_ship_id" end
    local sec = trim(rec.sector or rec.sec)
    local secm = trim(rec.sectorMacro or rec.secm)
    if sec == "" or secm == "" then return nil, "no_sector" end
    local obs = trim(rec.observer or rec.obs)
    if obs == "" then return nil, "missing_observer" end
    local cls = clampHullClass(rec.hullClass or rec.cls)
    local quote = A.SurveyQuote({ kind = "derelict_lead", hullClass = cls, relation = rec.relation })
    if not quote then return nil, "quote_failed" end

    local S = ensureState()
    local ts = nowSec(rec.now or nowOverride)
    A.SurveyPrune(ts)

    for i = 1, #S.leads do
        local ex = S.leads[i]
        if ex.kind == "derelict_lead" and ex.sellerFac == fac and ex.shipCode == idcode then
            ex.shipName = trim(rec.shipName or rec.name) ~= "" and trim(rec.shipName or rec.name) or ex.shipName
            ex.hullClass = cls
            ex.sector = sec
            ex.sectorMacro = secm
            ex.observer = obs
            ex.fee = quote.fee
            ex.minFee = quote.minFee
            ex.maxFee = quote.maxFee
            ex.discoveredAt = ts
            ex.expiresAt = ts + A.SURVEY_LIMITS.leadTtlS
            ex.summary = string.format("%s-class derelict vessel in %s", cls, sec)
            save()
            return cloneLead(ex), nil
        end
    end

    S.seq = S.seq + 1
    local lead = {
        id = string.format("sv-d-%04d", S.seq),
        kind = "derelict_lead",
        sellerFac = fac,
        shipCode = idcode,
        shipName = trim(rec.shipName or rec.name),
        hullClass = cls,
        sector = sec,
        sectorMacro = secm,
        observer = obs,
        topWare = "",
        topRating = 0,
        wares = "",
        probes = 0,
        fee = quote.fee,
        minFee = quote.minFee,
        maxFee = quote.maxFee,
        discoveredAt = ts,
        expiresAt = ts + A.SURVEY_LIMITS.leadTtlS,
        soldAt = 0,
        paidFee = 0,
        pid = "",
        refunded = false,
        refundFee = 0,
        summary = string.format("%s-class derelict vessel in %s", cls, sec),
    }
    S.leads[#S.leads + 1] = lead
    S.stats.discovered = int(S.stats.discovered, 0) + 1
    trimOpenLeads(S)
    save()
    return cloneLead(lead), nil
end

function A.SurveyIngestPacket(rec, nowOverride)
    if type(rec) ~= "table" then return nil, "invalid_rec" end
    if not A.SurveyAllowsKind("survey_packet") then return nil, "mode_off" end
    local fac = low(rec.sellerFac or rec.fac)
    if fac == "" or A.SURVEY_EXCLUDED[fac] then return nil, "excluded_faction" end
    local sec = trim(rec.sector or rec.sec)
    local secm = trim(rec.sectorMacro or rec.secm)
    if sec == "" or secm == "" then return nil, "no_sector" end
    local waresStr = trim(rec.wares)
    local waresList = parseWaresSummary(waresStr)
    local topWare = low(rec.topWare or rec.topw)
    local topRating = math.max(0, int(rec.topRating or rec.topr, 0))
    if #waresList > 0 then
        if topWare == "" then topWare = waresList[1].ware end
        if topRating <= 0 then topRating = waresList[1].rating end
    end
    if topWare == "" or topRating <= 0 then return nil, "no_resources" end
    local probes = math.max(0, int(rec.probes, 0))

    local quote, qErr = A.SurveyQuote({
        kind = "survey_packet",
        waresList = waresList,
        wares = waresStr,
        topWare = topWare,
        topRating = topRating,
        probes = probes,
        relation = rec.relation,
    })
    if not quote then return nil, qErr end

    local S = ensureState()
    local ts = nowSec(rec.now or nowOverride)
    A.SurveyPrune(ts)
    local sumText = waresSummaryText(waresList, topWare, topRating)

    for i = 1, #S.leads do
        local ex = S.leads[i]
        if ex.kind == "survey_packet" and ex.sellerFac == fac and ex.sectorMacro == secm then
            ex.sector = sec
            ex.topWare = topWare
            ex.topRating = topRating
            ex.wares = waresStr
            ex.probes = probes
            ex.fee = quote.fee
            ex.minFee = quote.minFee
            ex.maxFee = quote.maxFee
            ex.discoveredAt = ts
            ex.expiresAt = ts + A.SURVEY_LIMITS.leadTtlS
            ex.summary = string.format("%s (%s)", sec, sumText)
            save()
            return cloneLead(ex), nil
        end
    end

    S.seq = S.seq + 1
    local lead = {
        id = string.format("sv-p-%04d", S.seq),
        kind = "survey_packet",
        sellerFac = fac,
        shipCode = "",
        shipName = "",
        hullClass = "",
        sector = sec,
        sectorMacro = secm,
        observer = "",
        topWare = topWare,
        topRating = topRating,
        wares = waresStr,
        probes = probes,
        fee = quote.fee,
        minFee = quote.minFee,
        maxFee = quote.maxFee,
        discoveredAt = ts,
        expiresAt = ts + A.SURVEY_LIMITS.leadTtlS,
        soldAt = 0,
        paidFee = 0,
        pid = "",
        refunded = false,
        refundFee = 0,
        summary = string.format("%s (%s)", sec, sumText),
    }
    S.leads[#S.leads + 1] = lead
    S.stats.discovered = int(S.stats.discovered, 0) + 1
    trimOpenLeads(S)
    save()
    return cloneLead(lead), nil
end

function A.SurveyInvalidateDerelict(idcode, why, nowOverride)
    local code = trim(idcode):upper()
    if code == "" then return 0 end
    local S = ensureState()
    local ts = nowSec(nowOverride)
    local kept, removed = {}, 0
    for i = 1, #S.leads do
        local l = S.leads[i]
        if l.kind == "derelict_lead" and l.shipCode == code then
            removed = removed + 1
            S.stats.invalidated = int(S.stats.invalidated, 0) + 1
        else
            kept[#kept + 1] = l
        end
    end
    S.leads = kept
    if removed > 0 then
        local tm = rawget(_G, "X4_Terminal_Menu")
        if tm and tm._pendingAction and tm._pendingAction.control == "aic_survey"
           and trim(tm._pendingAction.shipCode):upper() == code then
            tm._pendingAction = nil
            tm._payArmed = nil
        end
        save()
        log(string.format("invalidated derelict lead code=%s count=%d why=%s ts=%d", code, removed, trim(why), ts))
    end
    return removed
end

function A.SurveyGetLead(id, nowOverride)
    local lid = trim(id)
    if lid == "" then return nil end
    A.SurveyPrune(nowOverride)
    local S = ensureState()
    for i = 1, #S.leads do
        if S.leads[i].id == lid then
            return cloneLead(S.leads[i])
        end
    end
    return nil
end

function A.SurveyLeadsForFaction(fac, nowOverride)
    local f = low(fac)
    A.SurveyPrune(nowOverride)
    local S = ensureState()
    local out = {}
    for i = 1, #S.leads do
        local l = S.leads[i]
        if (f == "" or l.sellerFac == f) and A.SurveyAllowsKind(l.kind) then
            out[#out + 1] = cloneLead(l)
        end
    end
    table.sort(out, function(a, b)
        if a.kind ~= b.kind then return a.kind < b.kind end
        return a.discoveredAt > b.discoveredAt
    end)
    return out
end

function A.SurveyView(opts)
    local ts = type(opts) == "table" and tonumber(opts.now) or nil
    local facFilter = type(opts) == "table" and low(opts.faction) or ""
    A.SurveyPrune(ts)
    local S = ensureState()
    local leads, sold = {}, {}
    for i = 1, #S.leads do
        local l = S.leads[i]
        if facFilter == "" or l.sellerFac == facFilter then
            leads[#leads + 1] = cloneLead(l)
        end
    end
    for i = 1, #S.sold do
        local s = S.sold[i]
        if facFilter == "" or s.sellerFac == facFilter then
            sold[#sold + 1] = cloneLead(s)
        end
    end
    local stats = {}
    for k, v in pairs(S.stats) do stats[k] = int(v, 0) end
    return {
        v = A.SURVEY_V,
        mode = A.SurveyMode(),
        leads = leads,
        sold = sold,
        stats = stats,
    }
end

function A.SurveyRecordBadLead(fac, leadId, why, nowOverride)
    local f = low(fac)
    if f == "" or A.SURVEY_EXCLUDED[f] then return false end
    if A.HarmRecord then
        pcall(A.HarmRecord, {
            kind = "survey_bad_lead",
            perpetratorFac = f,
            victimFac = "player",
            severity = "moderate",
            note = trim(why ~= "" and why or ("stale or fabricated survey lead " .. trim(leadId))),
            now = nowOverride,
        })
        return true
    end
    return false
end

-- ---------------------------------------------------------------- conversation & confirmation

local function standingToRel(ctx)
    local r = tonumber(ctx and ctx.relation)
    if r ~= nil then return r end
    local st = low(ctx and (ctx.standing or ctx.situation_standing))
    return STANDING_REL[st] or 0.0
end

local function convKey(ctx, token)
    local tok = trim(token)
    if tok ~= "" then return tok end
    local fac = low(ctx and (ctx.real_facid ~= nil and ctx.real_facid ~= "" and ctx.real_facid or ctx.faction_id))
    local tgt = low(ctx and ctx.target)
    if fac == "" and tgt == "" then return "" end
    return fac .. ":" .. tgt
end

local function isSurveyTopic(text)
    local s = " " .. low(text) .. " "
    if s == "  " then return false end
    local kws = {
        "derelict", "abandoned ship", "unclaimed ship", "salvage lead", "wreck",
        "resource probe", "resource survey", "survey packet", "survey lead",
        "mining yield", "mineral density", "mining prospect", "prospecting",
        "nividium", "silicon", "helium", "methane", "hydrogen", "rawscrap",
        "coordinates", "survey data",
    }
    for i = 1, #kws do
        if s:find(kws[i], 1, true) then return true end
    end
    return false
end

local function markSurveyConvLive(ctx, token)
    local ck = convKey(ctx, token)
    if ck == "" then return end
    A._surveyConvLive = A._surveyConvLive or {}
    A._surveyConvLive[ck] = { ttl = 6 }
end

local function isSurveyConvLive(ctx, token, text)
    if isSurveyTopic(text) then
        markSurveyConvLive(ctx, token)
        return true
    end
    local tm = rawget(_G, "X4_Terminal_Menu")
    local who = trim(ctx and ctx.target)
    if tm and tm._pendingAction and tm._pendingAction.control == "aic_survey"
       and (who == "" or tostring(tm.currentContext and tm.currentContext.target or "") == who) then
        return true
    end
    local ck = convKey(ctx, token)
    local st = ck ~= "" and A._surveyConvLive and A._surveyConvLive[ck]
    if type(st) == "table" and (tonumber(st.ttl) or 0) > 0 then
        st.ttl = st.ttl - 1
        if st.ttl <= 0 then A._surveyConvLive[ck] = nil end
        return true
    end
    return false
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

local function clearStaleSuggestions(targetName)
    local tm = rawget(_G, "X4_Terminal_Menu")
    if tm and tm.currentContext and tostring(tm.currentContext.target or "") == tostring(targetName or "") then
        tm.suggestions = {}
        if tm.active and tm.display then pcall(tm.display) end
        local cm = rawget(_G, "AIC_Comm_Menu")
        if cm and cm.active and cm.refresh then pcall(cm.refresh) end
    end
end

function A.SurveyConversationEligible(ctx, text)
    if A.SurveyMode() <= 0 then return false, "mode_off" end
    if type(ctx) ~= "table" then return false, "invalid_ctx" end
    if ctx.courier then return false, "courier" end
    if A.IsOwnCrew and A.IsOwnCrew(ctx) then return false, "own_crew" end
    if tostring(ctx.npc_owned or "") == "1" then return false, "own_crew" end
    if A.InspectOwnsReply and A.InspectOwnsReply(ctx) then return false, "inspect_turn" end
    if A.SurrenderOwnsTurn and A.SurrenderOwnsTurn(ctx) then return false, "surrender_turn" end
    local fac = low(ctx.real_facid ~= nil and ctx.real_facid ~= "" and ctx.real_facid or ctx.faction_id)
    if fac == "" or A.SURVEY_EXCLUDED[fac] then return false, "excluded_faction" end
    local role = low(ctx.role)
    if role ~= "" and not SURVEY_SPEAKER_ROLES[role] then return false, "ineligible_role" end
    local rel = standingToRel(ctx)
    if rel < A.SURVEY_LIMITS.minRelation then return false, "relation_too_low" end
    local leads = A.SurveyLeadsForFaction(fac)
    return true, {
        fac = fac,
        facName = displayFaction(ctx.faction, fac),
        role = role,
        rel = rel,
        leads = leads,
    }
end

function A.SurveyPromptBlock(ctx, card, text, token)
    local ok, info = A.SurveyConversationEligible(ctx, text)
    if not ok or type(info.leads) ~= "table" or #info.leads == 0 then return "" end
    if not isSurveyConvLive(ctx, token, text) then return "" end
    local items = {}
    local ts = nowSec()
    for i = 1, math.min(4, #info.leads) do
        local l = info.leads[i]
        local q = A.SurveyQuote({
            kind = l.kind,
            hullClass = l.hullClass,
            wares = l.wares,
            topWare = l.topWare,
            topRating = l.topRating,
            probes = l.probes,
            relation = info.rel,
        })
        local fee = (q and q.fee) or l.fee
        local minF = (q and q.minFee) or l.minFee
        local maxF = (q and q.maxFee) or l.maxFee
        local remH = math.max(1, math.ceil(math.max(1, l.expiresAt - ts) / 3600))
        if l.kind == "derelict_lead" then
            -- Never expose exact coordinates or ship ID prior to paid purchase.
            items[#items + 1] = string.format(
                'lead_id="%s" type=derelict_lead hull=%s sector="%s" (~%s, range %d..%d Cr, ~%dh fresh)',
                l.id, l.hullClass, l.sector, fmtCr(fee), minF, maxF, remH)
        else
            items[#items + 1] = string.format(
                'lead_id="%s" type=survey_packet sector="%s" top=%s (%d/15) (~%s, range %d..%d Cr)',
                l.id, l.sector, l.topWare, l.topRating, fmtCr(fee), minF, maxF)
        end
    end
    return "\n\nSURVEY BROKER LEADS available from " .. info.facName .. " scouts/probes: "
        .. table.concat(items, " ; ") .. "."
        .. " Do NOT invent derelict coordinates or resource yields; coordinates are verified and delivered only after purchase."
        .. ' When the buyer agrees to acquire a specific lead, include "survey_offer":{"lead_id":"<id>","fee":<credits>} in the JSON'
        .. ' (the player confirms before credits move; engine ownership is checked live at sale). Do NOT also include "transfer".'
end

local function findMatchingLead(leads, leadId, kindHint, text)
    local wantId = trim(leadId)
    local wantKind = low(kindHint)
    if wantId ~= "" then
        for i = 1, #leads do
            if leads[i].id == wantId then return leads[i] end
        end
    end
    local lt = low(text)
    for i = 1, #leads do
        local l = leads[i]
        if (wantKind == "" or l.kind == wantKind) and l.sector ~= "" and lt:find(low(l.sector), 1, true) then
            return l
        end
    end
    if wantKind ~= "" then
        local match = nil
        for i = 1, #leads do
            if leads[i].kind == wantKind then
                if match then return nil end
                match = leads[i]
            end
        end
        if match then return match end
    end
    if #leads == 1 then return leads[1] end
    return nil
end

function A.SurveyOnReply(obj, ctx, card, text, token, dndBlocked)
    if type(obj) ~= "table" or type(obj.survey_offer) ~= "table" then return false end
    local so = obj.survey_offer
    if ctx and ctx.courier then
        log("CHAT survey_offer ignored in courier mode")
        return false
    end
    if dndBlocked == true then
        log("CHAT survey_offer blocked by failed skill check")
        return false
    end
    if (A.InspectOwnsReply and A.InspectOwnsReply(ctx)) or (A.SurrenderOwnsTurn and A.SurrenderOwnsTurn(ctx)) then
        log("CHAT survey_offer ignored during inspection/surrender turn")
        return false
    end
    local ok, info = A.SurveyConversationEligible(ctx, text)
    if not ok then
        pushChatNote(ctx and ctx.target, "[Survey offer declined: " .. whyText(info) .. ". Nothing was charged.]")
        return false
    end
    local lead = findMatchingLead(info.leads, so.lead_id or so.id, so.kind, text)
    if not lead then
        markSurveyConvLive(ctx, token)
        pushChatNote(ctx and ctx.target, "[Survey offer declined: " .. whyText("lead_not_found") .. ". Nothing was charged.]")
        return false
    end
    if not A.SurveyAllowsKind(lead.kind) then
        pushChatNote(ctx and ctx.target, "[Survey offer declined: " .. whyText(A.SurveyMode() == 0 and "mode_off" or "probes_only") .. ". Nothing was charged.]")
        return false
    end
    local quote = A.SurveyQuote({
        kind = lead.kind,
        hullClass = lead.hullClass,
        wares = lead.wares,
        topWare = lead.topWare,
        topRating = lead.topRating,
        probes = lead.probes,
        relation = info.rel,
    })
    if not quote then return false end
    local fee = (tonumber(so.fee) ~= nil) and math.floor(tonumber(so.fee) + 0.5) or quote.fee
    if fee < quote.minFee then fee = quote.minFee end
    if fee > quote.maxFee then fee = quote.maxFee end

    local money = tonumber(ctx.pmoney)
    if money ~= nil and money < fee then
        markSurveyConvLive(ctx, token)
        pushChatNote(ctx and ctx.target, string.format("[Survey lead declined: %s costs %s, and you hold %s.]",
            lead.summary, fmtCr(fee), fmtCr(money)))
        return false
    end

    local tm = rawget(_G, "X4_Terminal_Menu")
    local who = trim(ctx.target or "broker")
    if not (tm and tostring(tm.currentContext and tm.currentContext.target or "") == who) then
        log("CHAT survey_offer not staged - conversation closed")
        return false
    end
    if tm._pendingAction and tm._pendingAction.control ~= "aic_survey" then
        log("CHAT survey_offer held back - another proposal is pending")
        return false
    end

    local seed = trim(ctx.seed or ctx.npc_seed or (tm.currentContext and tm.currentContext.npc_seed) or "")
    local kindLabel = (lead.kind == "derelict_lead")
        and string.format("Derelict Coordinates (%s-class in %s)", lead.hullClass, lead.sector)
        or string.format("Resource Survey (%s)", lead.summary)
    local tx = "sv-" .. lead.id:gsub("^sv%-", "")

    tm._pendingAction = {
        control = "aic_survey",
        surveyOffer = true,
        credits = fee,
        fee = fee,
        leadId = lead.id,
        leadKind = lead.kind,
        shipCode = lead.shipCode,
        hullClass = lead.hullClass,
        sector = lead.sector,
        sectorMacro = lead.sectorMacro,
        topWare = lead.topWare,
        topRating = lead.topRating,
        summary = lead.summary,
        token = trim(token),
        tx = tx,
        payee = info.fac,
        payname = info.facName,
        vfaction = info.facName,
        by = who,
        seed = seed,
        gated = false,
        why = kindLabel,
        deliverable = kindLabel,
        assets = (lead.kind == "derelict_lead") and (lead.hullClass .. "-class hull") or (lead.sector .. " telemetry"),
    }
    tm._payArmed = nil
    markSurveyConvLive(ctx, token)
    pushChatNote(who, string.format("[%s offers %s for %s. Live check runs on confirmation.]",
        info.facName, kindLabel, fmtCr(fee)))
    log(string.format("CHAT OFFER %s -> %s lead=%s kind=%s sec=%s fee=%d",
        info.fac, who, lead.id, lead.kind, lead.sector, fee))
    return true
end

function A.SurveyChoices(pending, armed)
    if type(pending) ~= "table" or pending.control ~= "aic_survey" then return nil end
    return {
        {
            label = (armed and "Press again to buy survey lead - " or "Confirm - buy survey lead ") .. fmtCr(pending.credits),
            line = "__pay_full",
        },
        {
            label = "Decline the survey lead",
            line = "__pay_refuse",
        },
    }
end

function A.SurveyHubPending(p)
    if type(p) ~= "table" or not p.surveyOffer then return nil end
    local who = trim(p.payname ~= "" and p.payname or "the faction")
    local kindTitle = (p.leadKind == "derelict_lead") and "DERELICT COORDINATE LEAD" or "RESOURCE SURVEY PACKET"
    local scopeVal = (p.leadKind == "derelict_lead")
        and string.format("%s-class derelict in %s (coords withheld until paid)", trim(p.hullClass), trim(p.sector))
        or trim(p.summary)
    return {
        kind = kindTitle,
        tx = p.tx,
        rows = {
            { label = "Broker", value = who },
            { label = "Intelligence", value = scopeVal },
            { label = "You pay", value = fmtCr(p.credits), tone = "cost" },
            { label = "Ships spawned", value = "none (real world observation)" },
            { label = "Live check", value = "verified unclaimed before credits move" },
        },
    }
end

function A.SurveyAgreementSheet(p)
    if type(p) ~= "table" or not p.surveyOffer then return nil end
    local who = trim(p.payname ~= "" and p.payname or "the faction")
    local isDerelict = (p.leadKind == "derelict_lead")
    return {
        tx = p.tx,
        who = who,
        by = p.by,
        role = "Survey Broker",
        clauses = {
            {
                n = "01",
                text = isDerelict
                    and string.format("%s provides verified coordinates for an ownerless %s-class vessel in %s.",
                        who, trim(p.hullClass), trim(p.sector))
                    or string.format("%s delivers engine-verified resource density telemetry for %s.",
                        who, trim(p.summary)),
                note = isDerelict
                    and "Ownership and operational status are verified live before charging credits."
                    or "Derived from live sector yields and deployed resource probes.",
            },
            {
                n = "02",
                text = string.format("You pay %s upon live verification; delivered to your Logbook.", fmtCr(p.credits)),
                note = isDerelict
                    and "If claimed or lost before sale, 0 Cr moves. Destroyed within 5 min pre-entry refunds cleanly."
                    or "Zero vessels or artificial mineral fields are spawned.",
            },
        },
        diff = {
            { label = "Credits", value = "- " .. fmtCr(p.credits), tone = "bad" },
            { label = "Ships spawned", value = "none", tone = "dim" },
            { label = "Delivery", value = isDerelict and "verified sector & coords" or "sector yield table", tone = "good" },
        },
    }
end

function A.SurveyConfirm(pending, pid)
    if type(pending) ~= "table" or pending.control ~= "aic_survey" then return false, "invalid_pending" end
    local payId = trim(pid)
    if payId == "" then return false, "missing_pid" end
    if not A.SurveyAllowsKind(pending.leadKind) then
        return false, (A.SurveyMode() == 0) and "mode_off" or "probes_only"
    end
    local tm = rawget(_G, "X4_Terminal_Menu")
    local cc = (tm and tm.currentContext) or {}
    local cs = trim(cc.npc_seed or cc.seed)
    if cs ~= "" and trim(pending.seed) ~= "" and cs ~= trim(pending.seed) then
        return false, "context_changed"
    end
    local lead = A.SurveyGetLead(pending.leadId)
    if not lead then
        clearStaleSuggestions(pending.by)
        pushChatNote(pending.by, "[Survey offer could not confirm: " .. whyText("lead_not_found") .. ". Nothing was charged.]")
        return false, "lead_not_found"
    end
    A._surveyChatAwait = A._surveyChatAwait or {}
    A._surveyChatAwait[payId] = {
        token = pending.token,
        by = pending.by,
        facName = pending.payname,
        fac = low(pending.payee),
        leadId = lead.id,
        kind = lead.kind,
        shipCode = lead.shipCode,
        hullClass = lead.hullClass,
        sector = lead.sector,
        sectorMacro = lead.sectorMacro,
        fee = pending.fee,
        summary = lead.summary,
    }
    pcall(emitUi, "survey_buy", {
        id = payId,
        lid = lead.id,
        kind = lead.kind,
        fac = low(pending.payee),
        ship = lead.shipCode or "",
        secm = lead.sectorMacro or "",
        fee = pending.fee,
    })
    clearStaleSuggestions(pending.by)
    return true, payId
end

function A.SurveyConvEnded()
    A._surveyConvLive = {}
    A._surveyConvGen = (tonumber(A._surveyConvGen) or 0) + 1
end

-- ---------------------------------------------------------------- MD event handlers

local function consumeLeadAsSold(leadId, feePaid, payPid, ts)
    local S = ensureState()
    local idx, lead = nil, nil
    for i = 1, #S.leads do
        if S.leads[i].id == leadId then
            idx = i
            lead = S.leads[i]
            break
        end
    end
    if not lead then return nil end
    table.remove(S.leads, idx)
    lead.soldAt = ts
    lead.paidFee = feePaid
    lead.pid = payPid
    S.sold[#S.sold + 1] = lead
    S.stats.sold = int(S.stats.sold, 0) + 1
    trimSold(S)
    save()
    return cloneLead(lead)
end

if RegisterEvent then
    RegisterEvent("AIChat.mod_reset", function()
        A._survey = newState()
        A._surveyChatAwait = {}
        A._surveyRefundAwait = {}
        A._surveyConvLive = {}
        A._surveyConvGen = 0
        A.SurveySyncMd()
    end)

    RegisterEvent("AIChat.survey_md_ready", function(_, param)
        local kv = parsePipeKV(param)
        A.SurveyHydrate()
        if A._surveyLoaded then
            A.SurveyPrune(tonumber(kv.now))
            A.SurveySyncMd()
        end
    end)

    RegisterEvent("AIChat.survey_derelict", function(_, param)
        local kv = parsePipeKV(param)
        A.SurveyIngestDerelict({
            sellerFac = kv.fac,
            idcode = kv.idcode,
            shipName = kv.name,
            hullClass = kv.cls,
            sector = kv.sec,
            sectorMacro = kv.secm,
            observer = kv.obs,
            now = tonumber(kv.now),
        })
    end)

    RegisterEvent("AIChat.survey_packet", function(_, param)
        local kv = parsePipeKV(param)
        A.SurveyIngestPacket({
            sellerFac = kv.fac,
            sector = kv.sec,
            sectorMacro = kv.secm,
            probes = tonumber(kv.probes),
            topWare = kv.topw,
            topRating = tonumber(kv.topr),
            wares = kv.wares,
            now = tonumber(kv.now),
        })
    end)

    RegisterEvent("AIChat.survey_invalidated", function(_, param)
        local kv = parsePipeKV(param)
        A.SurveyInvalidateDerelict(kv.idcode, kv.why, tonumber(kv.now))
    end)

    RegisterEvent("AIChat.survey_paid", function(_, param)
        local kv = parsePipeKV(param)
        local id = trim(kv.id)
        if id == "" then return end
        local aw = A._surveyChatAwait and A._surveyChatAwait[id]
        if aw then A._surveyChatAwait[id] = nil end
        local payPid = trim(kv.pid)
        local feePaid = math.max(0, math.floor(tonumber(kv.fee) or (aw and tonumber(aw.fee)) or 0))
        local ts = nowSec(tonumber(kv.now))
        local S = ensureState()

        if tostring(kv.ok) == "1" then
            if aw then
                local sold = consumeLeadAsSold(aw.leadId, feePaid, payPid, ts)
                ledgerLog(string.format("SURVEY PAID %s fac=%s kind=%s cr=%d lid=%s",
                    id, aw.fac, aw.kind, feePaid, aw.leadId))
                if aw.kind == "derelict_lead" then
                    A._surveyRefundAwait = A._surveyRefundAwait or {}
                    A._surveyRefundAwait[id] = {
                        pid = payPid,
                        token = aw.token,
                        by = aw.by,
                        facName = aw.facName,
                        fac = aw.fac,
                        leadId = aw.leadId,
                        shipCode = aw.shipCode,
                        sector = aw.sector,
                        fee = feePaid,
                    }
                    local posTxt = trim(kv.coords)
                    local shipLabel = trim(kv.shipname) ~= "" and (trim(kv.shipname) .. " (" .. trim(aw.shipCode) .. ")") or trim(aw.shipCode)
                    local note = string.format("[Verified Derelict Coordinates from %s (%s paid): %s in %s at %s - logged to your Logbook.]",
                        aw.facName, fmtCr(feePaid), shipLabel, aw.sector, posTxt ~= "" and posTxt or "verified position")
                    local fact = string.format("bought verified derelict coordinates for %s in %s (%d credits)",
                        shipLabel, aw.sector, feePaid)
                    clearStaleSuggestions(aw.by)
                    pushChatNote(aw.by, note)
                    recordCardNote(aw.token, note, fact, 16)
                    -- Pay_credit remains open during MD's 5-min early-loss watch; MD closes pay_close cleanly after 5 min.
                    pcall(emitUi, "survey_settle", { id = id, ok = 1, pid = payPid, fac = aw.fac, why = "delivered" })
                else
                    local yields = trim(kv.summary) ~= "" and trim(kv.summary) or aw.summary
                    local note = string.format("[Resource Survey Delivered by %s (%s paid): %s - logged to your Logbook.]",
                        aw.facName, fmtCr(feePaid), yields)
                    local fact = string.format("bought resource survey packet for %s (%d credits)", aw.sector, feePaid)
                    clearStaleSuggestions(aw.by)
                    pushChatNote(aw.by, note)
                    recordCardNote(aw.token, note, fact, 15)
                    pcall(emitUi, "survey_settle", { id = id, ok = 1, pid = payPid, fac = aw.fac, why = "delivered" })
                end
            else
                pcall(emitUi, "survey_settle", { id = id, ok = 0, pid = payPid, fac = low(kv.fac), why = "no_pending_offer" })
            end
        else
            S.stats.refused = int(S.stats.refused, 0) + 1
            save()
            local why = trim(kv.why)
            if why == "already_claimed" or why == "not_operational" or why == "not_observed" then
                A.SurveyInvalidateDerelict(kv.ship or (aw and aw.shipCode), why, ts)
            end
            if aw then
                local note = string.format("[Survey purchase with %s cancelled: %s. Nothing was charged.]",
                    aw.facName, whyText(why))
                local fact = string.format("survey purchase cancelled (%s); 0 credits charged", whyText(why))
                clearStaleSuggestions(aw.by)
                pushChatNote(aw.by, note)
                recordCardNote(aw.token, note, fact, 14)
            end
        end
    end)

    RegisterEvent("AIChat.survey_refunded", function(_, param)
        local kv = parsePipeKV(param)
        local id = trim(kv.id)
        if id == "" then return end
        local raw = A._surveyRefundAwait and A._surveyRefundAwait[id]
        local gotRef = math.max(0, int(kv.refund, 0))
        local dueRef = math.max(0, int(kv.due, raw and int(raw.fee, 0) or 0))
        local leftRef = (kv.left ~= nil) and math.max(0, int(kv.left, 0)) or math.max(0, dueRef - gotRef)
        local isFinal = (tostring(kv.final or "") == "1") or (leftRef <= 0)
        local S = ensureState()
        if gotRef > 0 then
            S.stats.refunded = int(S.stats.refunded, 0) + 1
            for i = 1, #S.sold do
                if raw and S.sold[i].id == raw.leadId then
                    S.sold[i].refunded = true
                    S.sold[i].refundFee = S.sold[i].refundFee + gotRef
                    break
                end
            end
            save()
        end
        if raw then
            if isFinal then A._surveyRefundAwait[id] = nil else raw.fee = leftRef end
            local note, fact
            if gotRef > 0 then
                note = string.format("[Survey refund settled from %s: %s returned (%s).]",
                    raw.facName, fmtCr(gotRef), whyText(kv.why))
                fact = string.format("received %d credits survey refund from %s", gotRef, raw.facName)
            else
                note = string.format("[Survey refund unavailable from %s (0 of %s returned; %s).]",
                    raw.facName, fmtCr(dueRef), whyText(kv.why))
                fact = string.format("survey refund unavailable from %s (%s)", raw.facName, whyText(kv.why))
            end
            pushChatNote(raw.by, note)
            recordCardNote(raw.token, note, fact, 15)
        end
        log(string.format("REFUNDED %s refund=%d due=%d left=%d final=%s why=%s acct=%s",
            id, gotRef, dueRef, leftRef, isFinal and "1" or "0", trim(kv.why), trim(kv.acct)))
    end)

    RegisterEvent("AIChat.pay_close", function(_, param)
        local kv = parsePipeKV(param)
        local closePid = trim(kv.pid)
        if closePid ~= "" and type(A._surveyRefundAwait) == "table" then
            for id, rec in pairs(A._surveyRefundAwait) do
                if type(rec) == "table" and rec.pid == closePid then
                    A._surveyRefundAwait[id] = nil
                end
            end
        end
    end)
end

if A.GuardStore then A.GuardStore(TOKEN, save, A.SurveyHydrate) end
log("aic_survey.lua loaded")
