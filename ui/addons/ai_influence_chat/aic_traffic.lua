-- aic_traffic.lua - TRAFFIC-CONTROL-1 S1b (Ken 2026-11-28):
-- Directed intercept / stop-and-harass orders, authority + doctrine + Code checks (s.77.2, s.114.1),
-- S1a law matching against real ship cargo/inventory/crew, target captain in-character choice (LLM + deterministic
-- fallback, zero credits on #33 bribe freeze), pursuit on flee, and diplomatic/harm/News/INBOX consequences.
-- Its own file: aic_uix.lua is far past the editor limit. ASCII only.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][TRAFFIC] " .. tostring(m)) end end

A.TRAFFIC_V = 1
A.TRAFFIC_MAX = 40
A.TRAFFIC_OFF = 0
A.TRAFFIC_ORDERED = 1
A.TRAFFIC_GOV = 2

-- Settings defaults (rows in aic_hub.lua / aic_tune.lua owned by Claude S2; keys: p_trafficInsp, m_trafficTalk, o_trafficListen).
-- Nothing inspects until the player turns inspections ON or orders WHEN ORDERED / GOVERNORS DECIDE.
A.TRAFFIC = A.TRAFFIC or { mode = 0, talk = true, listen = true }

local TOKEN = "aic_traffic"

A.VOICE_FAMILY = A.VOICE_FAMILY or {}
A.VOICE_FAMILY.traffic = A.VOICE_FAMILY.traffic or { tier = "report", cat = "autonomy" }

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

local TRAFFIC_DND_TIERS = {
    { min = 35, id = "EXCEPTIONAL" },
    { min = 0, id = "SUCCESS" },
    { min = -10, id = "PARTIAL" },
    { min = -35, id = "FAIL" },
    { min = -999, id = "CATASTROPHIC" },
}

local function trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
local function squeeze(s) return trim(tostring(s or ""):gsub("[%c%s]+", " ")) end
local function lower(s) return string.lower(tostring(s or "")) end
local function normWords(s) return trim(tostring(s or ""):lower():gsub("[^%w%s%-']", " "):gsub("%s+", " ")) end
local function djb2(s)
    local h = 5381
    s = tostring(s or "")
    for i = 1, #s do h = (h * 33 + string.byte(s, i)) % 4294967296 end
    return h
end

local function ensureState()
    if type(A._traffic) ~= "table" then
        A._traffic = { seq = 0, cseq = 0, list = {}, ready = false, hydrating = false, stops = {}, reqs = {}, pendingByTag = {}, ended = {} }
    end
    A._traffic.seq = tonumber(A._traffic.seq) or 0
    A._traffic.cseq = tonumber(A._traffic.cseq) or 0
    if type(A._traffic.list) ~= "table" then A._traffic.list = {} end
    if type(A._traffic.stops) ~= "table" then A._traffic.stops = {} end
    if type(A._traffic.reqs) ~= "table" then A._traffic.reqs = {} end
    if type(A._traffic.pendingByTag) ~= "table" then A._traffic.pendingByTag = {} end
    if type(A._traffic.ended) ~= "table" then A._traffic.ended = {} end
    return A._traffic
end
ensureState()

local function gameNow(opts)
    if type(opts) == "table" and tonumber(opts.now) then return tonumber(opts.now) end
    local ok, t = pcall(function() return A.GameSeconds and A.GameSeconds() end)
    if ok and tonumber(t) then return tonumber(t) end
    local okc, tc = pcall(function() return GetCurTime and GetCurTime() end)
    if okc and tonumber(tc) then return math.floor(tonumber(tc)) end
    return 0
end

local function gameDay(opts)
    return math.floor(gameNow(opts) / 3600)
end

local function copyTableShallow(t)
    if type(t) ~= "table" then return nil end
    local out = {}
    for k, v in pairs(t) do out[k] = v end
    return out
end

local function trimList(list)
    while #list > A.TRAFFIC_MAX do table.remove(list, 1) end
end

-- ---------------------------------------------------------------- guarded store (#781)
local function save()
    local S = ensureState()
    if S.ready ~= true then return false end
    if not (A.StoreCard and A.NewCard) then return false end
    local c = A.NewCard()
    -- EncodeCard overwrites card.v with CARD_SCHEMA_V, so use distinct key c.tcV.
    c.tcV = A.TRAFFIC_V
    c.seq = S.seq
    c.list = {}
    for _, r in ipairs(S.list) do
        if type(r) == "table" then
            local cp = copyTableShallow(r)
            cp._preHydrate = nil
            c.list[#c.list + 1] = cp
        end
    end
    return A.StoreCard(TOKEN, c)
end

function A.TrafficResetForTest(ready)
    A._traffic = { seq = 0, cseq = 0, list = {}, ready = (ready ~= false), hydrating = false, stops = {}, reqs = {}, pendingByTag = {}, ended = {} }
    return A._traffic
end

function A.TrafficMerge(S, card)
    S = S or ensureState()
    local pre = {}
    for _, r in ipairs(S.list or {}) do
        if type(r) == "table" and r._preHydrate then
            r._preHydrate = nil
            pre[#pre + 1] = r
        end
    end
    local loaded = {}
    local maxSeq = tonumber(S.seq) or 0
    if type(card) == "table" and type(card.list) == "table" then
        maxSeq = math.max(maxSeq, tonumber(card.seq) or 0)
        for _, r in ipairs(card.list) do
            if type(r) == "table" then
                loaded[#loaded + 1] = copyTableShallow(r)
                local rid = tonumber(r.id)
                if rid and rid > maxSeq then maxSeq = rid end
            end
        end
    end
    local seenSid = {}
    for _, r in ipairs(loaded) do
        if r.sid then seenSid[tostring(r.sid)] = true end
    end
    for _, r in ipairs(pre) do
        if not r.sid or not seenSid[tostring(r.sid)] then
            maxSeq = maxSeq + 1
            r.id = r.id or maxSeq
            loaded[#loaded + 1] = r
        end
    end
    trimList(loaded)
    S.seq = maxSeq
    S.list = loaded
    S.ready = true
    return S
end

function A.TrafficHydrate()
    local S = ensureState()
    if S.ready or S.hydrating or not A.LoadCard then return end
    S.hydrating = true
    A.LoadCard(TOKEN, function(card)
        S.hydrating = false
        A.TrafficMerge(S, card)
        if #S.list > 0 then save() end
        log("AIC TRAFFIC stops restored: " .. tostring(#S.list))
    end)
end

function A.TrafficSyncCfg(opts)
    local ce = type(opts) == "table" and opts.emit or nil
    local mode = tonumber(A.TRAFFIC.mode) or 0
    if mode < 0 or mode > 2 then mode = 0 end
    local talk = (A.TRAFFIC.talk == false) and 0 or 1
    local listen = (A.TRAFFIC.listen == false) and 0 or 1
    return emitUi("traffic_cfg", { mode = mode, talk = talk, listen = listen }, ce)
end

function A.TrafficSetMode(mode)
    local m = tonumber(mode)
    if m == nil or m < 0 or m > 2 then return false end
    A.TRAFFIC.mode = math.floor(m)
    A.TrafficSyncCfg()
    return true
end

-- ---------------------------------------------------------------- real faction resolution (no invention)
local STOP_FAC_WORDS = {
    ["the"] = true, ["of"] = true, ["and"] = true, ["for"] = true, ["in"] = true,
    ["company"] = true, ["federation"] = true, ["republic"] = true, ["protectorate"] = true,
    ["patriarchy"] = true, ["empire"] = true, ["alliance"] = true, ["league"] = true,
    ["guild"] = true, ["pact"] = true, ["syndicate"] = true, ["order"] = true,
    ["queendom"] = true, ["kingdom"] = true, ["ministry"] = true, ["finance"] = true,
    ["realm"] = true, ["godrealm"] = true, ["pontifex"] = true, ["families"] = true,
    ["free"] = true, ["fallen"] = true, ["pioneers"] = true, ["rakers"] = true,
}

local function knownFactions(override)
    if type(override) == "table" then return override end
    local out, seen = {}, {}
    local function add(id, name)
        id = trim(id)
        if id == "" or id == "player" or id == "ownerless" then return end
        local nm = trim(name or "")
        if nm == "" and A.FactionName then
            local okN, fn = pcall(A.FactionName, id)
            if okN and type(fn) == "string" then nm = trim(fn) end
        end
        if nm == "" then nm = id end
        if not seen[id] then
            seen[id] = true
            out[#out + 1] = { id = id, name = nm }
        end
    end
    if A.GovernmentRealms then
        local okR, list = pcall(A.GovernmentRealms)
        if okR and type(list) == "table" then
            for _, f in ipairs(list) do if type(f) == "table" then add(f.id, f.name) end end
        end
    end
    if A.HubFactions then
        local okH, list = pcall(A.HubFactions)
        if okH and type(list) == "table" then
            for _, f in ipairs(list) do if type(f) == "table" then add(f.id, f.name) end end
        end
    end
    for _, fid in ipairs(A.HARMS_REALMS or {}) do add(fid, nil) end
    return out
end

local function matchFactionPhrase(phrase, facs)
    local q = normWords(phrase)
    if q == "" then return nil end
    local best, bestLen = nil, 0
    for _, f in ipairs(facs or {}) do
        local idLow = normWords(f.id)
        local nmLow = normWords(f.name or "")
        local cands = {}
        if idLow ~= "" and idLow ~= "player" then cands[#cands + 1] = idLow end
        if nmLow ~= "" then cands[#cands + 1] = nmLow end
        local words = {}
        for w in nmLow:gmatch("%w+") do words[#words + 1] = w end
        for i = 1, #words do
            local w = words[i]
            if #w >= 4 and not STOP_FAC_WORDS[w] then cands[#cands + 1] = w end
            if i < #words then cands[#cands + 1] = words[i] .. " " .. words[i + 1] end
        end
        for _, cand in ipairs(cands) do
            local esc = cand:gsub("([^%w])", "%%%1")
            if q == cand or q:find("%f[%w]" .. esc .. "%f[%W]") then
                if #cand > bestLen then best, bestLen = f, #cand end
            end
        end
    end
    return best
end

local function factionLabel(stopOrName, rawId)
    local rawName, id
    if type(stopOrName) == "table" then
        rawName = stopOrName.facname or stopOrName.fname
        id = trim(stopOrName.truefac or "")
        if id == "" then id = trim(stopOrName.fac or "") end
    else
        rawName = stopOrName
        id = trim(rawId or "")
    end
    if A.FacDisplay then return A.FacDisplay(rawName, id, "") end
    if id == "" then return "" end
    if A.FactionName then
        local ok, n = pcall(A.FactionName, id)
        if ok and type(n) == "string" and trim(n) ~= "" and lower(trim(n)) ~= lower(id) then
            return trim(n)
        end
    end
    return ""
end

-- ---------------------------------------------------------------- intent parser & question guard
local function isQuestionText(text)
    local s = squeeze(text)
    if s == "" then return true end
    local low = lower(s)
    local hasOverride = low:find("that is an order", 1, true)
        or low:find("i confirm", 1, true)
        or low:find("do it anyway", 1, true)
        or low:find("override", 1, true)
    if hasOverride then return false end
    if s:sub(-1) == "?" then return true end
    local first = low:match("^([%a']+)")
    local qLead = {
        can = true, could = true, should = true, would = true, will = true, shall = true,
        may = true, might = true, ["do"] = true, does = true, did = true,
        is = true, are = true, was = true, were = true, have = true, has = true, had = true,
        why = true, how = true, what = true, when = true, where = true, who = true,
    }
    if first and qLead[first] then return true end
    return false
end

local function hasOverridePhrase(text)
    local low = " " .. lower(text):gsub("\226\128\153", "'") .. " "
    for _, k in ipairs({
        "override doctrine", "regardless of doctrine", "ignore doctrine", "doctrine aside",
        "that is an order", "that's an order", "i order you", "i confirm",
        "do it anyway", "execute anyway", "carry out the order", "no argument",
    }) do
        if low:find(k, 1, true) then return true end
    end
    if A.DocOverride and A.DocOverride(text) then return true end
    return false
end

local function stripTailModifiers(body)
    local sec, dur = "", 30
    local s = trim(body)
    local DEICTIC_SPACE = {
        ["here"] = true, ["there"] = true,
        ["this sector"] = true, ["that sector"] = true, ["the sector"] = true,
        ["my space"] = true, ["our space"] = true, ["this space"] = true,
    }
    for _ = 1, 5 do
        local before = s
        s = trim(s
            :gsub("%s+[Tt]hat%s+[Ii]s%s+[Aa]n%s+[Oo]rder.*$", "")
            :gsub("%s+[Rr]egardless%s+[Oo]f%s+.*$", "")
            :gsub("%s+[Oo]verride%s+.*$", "")
            :gsub("%s+[Dd]o%s+[Ii]t%s+[Aa]nyway.*$", "")
            :gsub("[,%.!;]+$", ""))
        local nMin = lower(s):match("%s+for%s+(%d+)%s+minutes?%s*[%.!;]*$")
        if nMin then
            dur = math.max(5, math.min(240, tonumber(nMin) or 30))
            s = trim(s:gsub("%s+[Ff]or%s+%d+%s+[Mm]inutes?%s*[%.!;]*$", ""))
        else
            local nHr = lower(s):match("%s+for%s+(%d+)%s+hours?%s*[%.!;]*$")
            if nHr then
                dur = math.max(5, math.min(240, (tonumber(nHr) or 1) * 60))
                s = trim(s:gsub("%s+[Ff]or%s+%d+%s+[Hh]ours?%s*[%.!;]*$", ""))
            end
        end
        s = trim(s
            :gsub("%s+[Ff]or%s+[Cc]ontraband.*$", "")
            :gsub("%s+[Ff]or%s+[Ss]muggl[%a]*.*$", "")
            :gsub("%s+[Ff]or%s+[Ii]llegal.*$", "")
            :gsub("%s+[Ff]or%s+[Bb]anned.*$", "")
            :gsub("%s+[Ff]or%s+[Pp]rohibited.*$", "")
            :gsub("%s+[Ff]or%s+[Ii]nspect[%a]*.*$", "")
            :gsub("%s+[Ff]or%s+[Dd]rugs.*$", "")
            :gsub("%s+[Ff]or%s+[Ww]eapons.*$", "")
            :gsub("%s+[Ff]or%s+[Ss]pace%s*[Ff]uel.*$", "")
            :gsub("%s+[Ff]or%s+[Ss]pace%s*[Ww]eed.*$", "")
            :gsub("%s+[Tt]o%s+[Cc]heck.*$", "")
            :gsub("%s+[Tt]o%s+[Ss]earch.*$", "")
            :gsub("%s+[Tt]o%s+[Ll]ook%s+[Ff]or.*$", "")
            :gsub("%s+[Tt]o%s+[Ii]nspect[%a]*.*$", "")
            :gsub("%s+[Tt]o%s+[Ss]can[%a]*.*$", "")
            :gsub("%s+[Tt]o%s+[Bb]oard[%a]*.*$", "")
            :gsub("%s+[Aa]nd%s+[Ii]nspect[%a]*.*$", "")
            :gsub("%s+[Aa]nd%s+[Ss]earch[%a]*.*$", "")
            :gsub("%s+[Aa]nd%s+[Ss]can[%a]*.*$", "")
            :gsub("%s+[Aa]nd%s+[Cc]heck[%a]*.*$", "")
            :gsub("%s+[Aa]nd%s+[Bb]oard[%a]*.*$", "")
            :gsub("%s+[Aa]nd%s+[Ss]eize[%a]*.*$", "")
            :gsub("%s+[Aa]nd%s+[Cc]onfiscat[%a]*.*$", "")
            :gsub("%s+[Aa]nd%s+[Qq]uestion[%a]*.*$", "")
            :gsub("%s+[Aa]nd%s+[Dd]etain[%a]*.*$", "")
            :gsub("%s+[Aa]nd%s+[Hh]arass[%a]*.*$", "")
            :gsub("%s+[Ii][Nn]%s+[Tt]his%s+[Ss]ector%s*$", "")
            :gsub("%s+[Ii][Nn]%s+[Tt]hat%s+[Ss]ector%s*$", "")
            :gsub("%s+[Ii][Nn]%s+[Tt]he%s+[Ss]ector%s*$", "")
            :gsub("%s+[Ii][Nn]%s+[Mm]y%s+[Ss]pace%s*$", "")
            :gsub("%s+[Ii][Nn]%s+[Oo]ur%s+[Ss]pace%s*$", "")
            :gsub("%s+[Ii][Nn]%s+[Tt]his%s+[Ss]pace%s*$", "")
            :gsub("%s+[Oo]ver%s+[Tt]here%s*$", "")
            :gsub("%s+[Rr]ight%s+[Tt]here%s*$", "")
            :gsub("%s+[Rr]ight%s+[Hh]ere%s*$", "")
            :gsub("%s+[Rr]ight%s+[Nn]ow%s*$", "")
            :gsub("%s+[Rr]ight%s+[Aa]way%s*$", "")
            :gsub("%s+[Aa]t%s+[Oo]nce%s*$", "")
            :gsub("[,%s]+[Pp]lease%s*$", "")
            :gsub("[,%s]+[Ii]nstead%s*$", "")
            :gsub("%s+[Tt]here%s*$", "")
            :gsub("%s+[Hh]ere%s*$", "")
            :gsub("%s+[Nn]ow%s*$", "")
            :gsub("%s+[Ii]mmediately%s*$", "")
            :gsub("[,%.!;]+$", ""))
        if sec == "" then
            local secMatch = s:match("^.+%s+[Ii][Nn]%s+([^,;!%.]+)$")
            if secMatch then
                local mLow = lower(trim(secMatch))
                s = trim(s:sub(1, #s - #secMatch):gsub("%s+[Ii][Nn]%s*$", ""))
                if not DEICTIC_SPACE[mLow] then
                    sec = trim(secMatch)
                end
            end
        end
        if s == before then break end
    end
    return s, sec, dur
end

local function knownSectorNames(opts)
    local out, seen = {}, {}
    local function add(nm)
        nm = trim(nm)
        if nm == "" then return end
        local k = lower(nm)
        if not seen[k] then
            seen[k] = true
            out[#out + 1] = nm
        end
    end
    if type(opts) == "table" and type(opts.sectors) == "table" then
        for _, v in ipairs(opts.sectors) do
            add(type(v) == "table" and v.name or v)
        end
    end
    local ctx = (type(opts) == "table") and opts.ctx or nil
    if type(ctx) == "table" then
        if type(A.KnownSectors) == "function" then
            local okK, ks = pcall(A.KnownSectors, ctx)
            if okK and type(ks) == "table" then
                for _, v in ipairs(ks) do add(v) end
            end
        end
        if type(A.LivePlayerSector) == "function" then
            local okP, ps = pcall(A.LivePlayerSector, ctx)
            if okP and type(ps) == "string" then add(ps) end
        end
        if type(A.LiveShipSector) == "function" then
            local okS, ss = pcall(A.LiveShipSector, ctx)
            if okS and type(ss) == "string" then add(ss) end
        end
        add(ctx.psector)
        add(ctx.nsector)
        add(ctx.sector)
    end
    if type(A.GovernmentLine) == "function" then
        local okG, gv = pcall(A.GovernmentLine, "player")
        if okG and type(gv) == "table" and type(gv.sectors) == "table" then
            for _, entry in ipairs(gv.sectors) do
                if type(entry) == "table" and entry.name then add(entry.name) end
            end
        end
    end
    return out
end

local function resolveSectorFromPrefix(raw, rest, opts)
    local idx = rest and raw:find(rest, 1, true) or nil
    if not idx or idx <= 1 then return "" end
    local prefix = trim(raw:sub(1, idx - 1))
    if prefix == "" then return "" end
    local secs = knownSectorNames(opts)
    if #secs == 0 then return "" end
    local secByLow = {}
    for _, nm in ipairs(secs) do secByLow[lower(nm)] = nm end
    local lastFound = ""
    for cand in prefix:gmatch("[Tt]o%s+([^,;!%.]+)") do
        cand = trim(cand:gsub("%s+[Aa]nd%s+.*$", ""):gsub("%s+[Tt]hen%s+.*$", ""):gsub("%s+[Ss]ector%s*$", ""))
        if cand ~= "" then
            local hit = secByLow[lower(cand)]
            if hit then
                lastFound = hit
            elseif type(A.ResolvePlace) == "function" then
                local can = A.ResolvePlace(cand, secs)
                if type(can) == "string" and can ~= "" then lastFound = can end
            end
        end
    end
    return lastFound
end

local NON_TARGET_WORDS = {
    firing = true, shooting = true, moving = true, flying = true, following = true,
    attacking = true, docking = true, mining = true, trading = true, waiting = true,
    everything = true, nothing = true, that = true, this = true, it = true, them = true,
    me = true, us = true, here = true, now = true, please = true, instead = true,
}

local QUALIFIER_WORDS = {
    the = true, that = true, this = true, a = true, an = true, any = true, all = true, every = true,
    nearest = true, closest = true, next = true, first = true, passing = true, nearby = true, ["local"] = true,
}

local CLASS_WORDS = {
    ship = true, ships = true, vessel = true, vessels = true, traffic = true,
    freighter = true, freighters = true, trader = true, traders = true, hauler = true, haulers = true,
    transport = true, transports = true, merchant = true, merchants = true, convoy = true, convoys = true,
    miner = true, miners = true, mining = true,
    warship = true, warships = true, fighter = true, fighters = true, corvette = true, corvettes = true,
    frigate = true, frigates = true, destroyer = true, destroyers = true, military = true,
}

local function detectTargetQualifiers(body)
    local bl = normWords(body)
    local isPlural = (bl:find("%f[%w]ships%f[%W]") ~= nil)
        or (bl:find("%f[%w]vessels%f[%W]") ~= nil)
        or (bl:find("%f[%w]traders%f[%W]") ~= nil)
        or (bl:find("%f[%w]freighters%f[%W]") ~= nil)
        or (bl:find("%f[%w]haulers%f[%W]") ~= nil)
        or (bl:find("%f[%w]transports%f[%W]") ~= nil)
        or (bl:find("%f[%w]miners%f[%W]") ~= nil)
        or (bl:find("%f[%w]warships%f[%W]") ~= nil)
        or (bl:find("%f[%w]convoys%f[%W]") ~= nil)
        or (bl:find("%f[%w]traffic%f[%W]") ~= nil)
    local hasNearest = (bl:find("%f[%w]nearest%f[%W]") ~= nil)
        or (bl:find("%f[%w]closest%f[%W]") ~= nil)
        or (bl:find("%f[%w]next%f[%W]") ~= nil)
        or (bl:find("%f[%w]first%f[%W]") ~= nil)
        or (bl:find("%f[%w]passing%f[%W]") ~= nil)
        or (bl:find("%f[%w]nearby%f[%W]") ~= nil)
    local purpose = ""
    if bl:find("%f[%w]freighters?%f[%W]") or bl:find("%f[%w]traders?%f[%W]") or bl:find("%f[%w]haulers?%f[%W]")
        or bl:find("%f[%w]transports?%f[%W]") or bl:find("%f[%w]merchants?%f[%W]") or bl:find("%f[%w]convoys?%f[%W]") then
        purpose = "trade"
    elseif bl:find("%f[%w]miners?%f[%W]") or bl:find("%f[%w]mining%f[%W]") then
        purpose = "mine"
    elseif bl:find("%f[%w]warships?%f[%W]") or bl:find("%f[%w]fighters?%f[%W]") or bl:find("%f[%w]corvettes?%f[%W]")
        or bl:find("%f[%w]frigates?%f[%W]") or bl:find("%f[%w]destroyers?%f[%W]") or bl:find("%f[%w]military%f[%W]") then
        purpose = "fight"
    end
    local hasClassWord = (purpose ~= "") or (bl:find("%f[%w]ships?%f[%W]") ~= nil) or (bl:find("%f[%w]vessels?%f[%W]") ~= nil) or isPlural
    return bl, isPlural, hasNearest, purpose, hasClassWord
end

local function residualAfterFacAndClass(bodyLow, fac)
    local facWords = {}
    if fac then
        for w in normWords(fac.id or ""):gmatch("%w+") do facWords[w] = true end
        for w in normWords(fac.name or ""):gmatch("%w+") do facWords[w] = true end
    end
    local rem = {}
    for w in tostring(bodyLow or ""):gmatch("%w+") do
        if not QUALIFIER_WORDS[w] and not CLASS_WORDS[w] and not facWords[w] then
            rem[#rem + 1] = w
        end
    end
    return table.concat(rem, " ")
end

function A.TrafficParseIntent(text, opts)
    local raw = squeeze(text)
    if raw == "" or isQuestionText(raw) then return nil end
    local low = lower(raw)

    local harass = false
    local rest = nil

    rest = raw:match("[Ss]top%s+[Aa]nd%s+[Hh]arass%s+(.+)$")
    if rest then
        harass = true
    else
        rest = raw:match("[Hh]arass%s+(.+)$")
        if rest then harass = true end
    end
    if not rest then
        rest = raw:match("[Ss]top%s+[Aa]nd%s+[Ii]nspect%s+(.+)$")
            or raw:match("[Ss]top%s+[Aa]nd%s+[Ss]earch%s+(.+)$")
            or raw:match("[Bb]oard%s+[Aa]nd%s+[Ss]earch%s+(.+)$")
            or raw:match("[Pp]ull%s+[Oo]ver%s+(.+)$")
            or raw:match("[Ii]ntercept%s+(.+)$")
            or raw:match("[Hh]alt%s+(.+)$")
    end
    if not rest then
        local maybe = raw:match("[Ss]top%s+(.+)$")
        if maybe then
            local mLow = lower(maybe)
            local looksTraffic = (maybe:match("%a%a%a%-%d%d%d") ~= nil)
                or (mLow:find("ship", 1, true) ~= nil)
                or (mLow:find("freighter", 1, true) ~= nil)
                or (mLow:find("trader", 1, true) ~= nil)
                or (mLow:find("vessel", 1, true) ~= nil)
                or (mLow:find("traffic", 1, true) ~= nil)
                or (mLow:find("smuggler", 1, true) ~= nil)
            if looksTraffic then rest = maybe end
        end
    end
    if not rest then return nil end
    if low:find("%f[%a]harass", 1, false) then harass = true end

    local hadThere = (lower(rest):find("%f[%a]there%f[%A]") ~= nil)
    local body, sector, dur = stripTailModifiers(rest)
    body = trim(body:gsub("^[Tt]hat%s+", ""):gsub("^[Tt]he%s+", ""):gsub("^[Aa]ny%s+", ""):gsub("^[Aa]ll%s+", ""))
    if body == "" then return nil end

    local secLow = lower(sector)
    if secLow == "here" or secLow == "there" or secLow == "this sector" or secLow == "that sector" or secLow == "the sector" then
        sector = ""
    end
    if sector == "" and hadThere then
        sector = resolveSectorFromPrefix(raw, rest, opts)
    end

    local facs = knownFactions(opts and opts.factions)
    local override = hasOverridePhrase(raw)

    local idcode = body:match("(%a%a%a%-%d%d%d)")
    if idcode then
        return {
            action = "intercept",
            targetKind = "ship",
            target = string.upper(idcode),
            fac = nil,
            purpose = "",
            single = true,
            sector = sector,
            dur = dur,
            harass = harass,
            override = override,
            raw = raw,
        }
    end

    local bodyLow, isPlural, hasNearest, purpose, hasClassWord = detectTargetQualifiers(body)
    local fac = matchFactionPhrase(body, facs)
    local residual = residualAfterFacAndClass(bodyLow, fac)

    if fac and residual == "" then
        return {
            action = "intercept",
            targetKind = "faction",
            target = "",
            fac = fac.id,
            facName = fac.name,
            purpose = purpose,
            single = (not isPlural),
            sector = sector,
            dur = dur,
            harass = harass,
            override = override,
            raw = raw,
        }
    end

    if (not fac) and residual == "" and (hasNearest or hasClassWord) then
        return {
            action = "intercept",
            targetKind = "nearest",
            target = "",
            fac = "",
            purpose = purpose,
            single = (not isPlural),
            sector = sector,
            dur = dur,
            harass = harass,
            override = override,
            raw = raw,
        }
    end

    local cleanShip = trim(body
        :gsub("^[Tt]he%s+", ""):gsub("^[Nn]earest%s+", ""):gsub("^[Cc]losest%s+", "")
        :gsub("[Ss]hip%s+", ""):gsub("[Vv]essel%s+", ""):gsub("[Ff]reighter%s+", ""))
    local firstW = lower(cleanShip):match("^([%w']+)") or ""
    if cleanShip == "" or NON_TARGET_WORDS[firstW] then return nil end
    return {
        action = "intercept",
        targetKind = "ship",
        target = cleanShip,
        fac = fac and fac.id or nil,
        facName = fac and fac.name or nil,
        purpose = purpose,
        single = true,
        sector = sector,
        dur = dur,
        harass = harass,
        override = override,
        raw = raw,
    }
end

-- ---------------------------------------------------------------- authority, doctrine & Code checks
local RANK_ORDER = {
    lieutenant = 1, lt = 1,
    ["lieutenant commander"] = 2, lt_commander = 2,
    commander = 3,
    captain = 4,
    commodore = 5,
    ["rear admiral"] = 6, rear_admiral = 6,
    ["vice admiral"] = 6, vice_admiral = 6,
    admiral = 7,
}

local function resolveRankN(ctx, card, opts)
    if type(opts) == "table" and tonumber(opts.rankN) then return tonumber(opts.rankN) end
    local r = nil
    if A.RankOf and card then
        local okR, val = pcall(A.RankOf, card, ctx)
        if okR and type(val) == "table" then r = val.key or val.title end
    end
    if not r and type(ctx) == "table" then
        r = ctx.rank or ctx.npc_rank or ctx.rankTitle
    end
    local rl = lower(trim(r or ""))
    if RANK_ORDER[rl] then return RANK_ORDER[rl] end
    if type(ctx) == "table" and lower(ctx.role) == "admiral" then return 7 end
    return 1
end

local function readDefensiveTenets(opts)
    local docs
    if type(opts) == "table" and type(opts.doctrine) == "table" then
        docs = (not (A.DOC_CFG and A.DOC_CFG.enabled == false)) and opts.doctrine or {}
    elseif type(A.DocTenets) == "function" then
        docs = A.DocTenets("defensive")
    elseif (not A.DOC_CFG or A.DOC_CFG.enabled ~= false) and A._docs and type(A._docs.player) == "table" then
        docs = A._docs.player
    else
        docs = {}
    end
    local out = { noPursue = false, waveAllies = false, noBoard = false, lines = {} }
    for _, d in ipairs(docs) do
        if type(d) == "table" and type(d.t) == "string" then
            local hears = (type(A.DocTenets) == "function" and not (type(opts) == "table" and type(opts.doctrine) == "table"))
                or (not A.DocHears) or A.DocHears(d.scope, "defensive")
            if hears then
                local low = lower(d.t)
                out.lines[#out.lines + 1] = d.t
                if low:find("never pursue", 1, true) or low:find("do not pursue", 1, true) or low:find("no pursuit", 1, true) then
                    out.noPursue = true
                end
                if low:find("wave through allied", 1, true) or low:find("wave allied", 1, true) or low:find("exempt allied", 1, true) then
                    out.waveAllies = true
                end
                if low:find("never board", 1, true) then
                    out.noBoard = true
                end
            end
        end
    end
    return out
end

local function relationToFaction(facId, opts)
    if type(opts) == "table" and tonumber(opts.rel) then return tonumber(opts.rel) end
    facId = trim(facId)
    if facId == "" or facId == "player" then return nil end
    local pic = A._strat and A._strat[facId]
    if type(pic) == "table" and tonumber(pic.relp) then return tonumber(pic.relp) end
    return nil
end

local function pickPatrolFromCtx(ctx)
    local ownCode = trim((type(ctx) == "table" and (ctx.npc_shipid or ctx.ship_idcode)) or "")
    local ownName = trim((type(ctx) == "table" and ctx.npc_ship) or "")
    if ownCode == "" and ownName:match("^%a%w%w%-%d%d%d$") then
        ownCode = ownName
    end
    local combatSubs = {}
    local fleetStr = tostring((type(ctx) == "table" and ctx.fleet) or "")
    for item in (fleetStr .. ";"):gmatch("([^;]*);") do
        local entry = trim(item)
        if entry ~= "" then
            local code, rest = entry:match("^(%w[%w%-]*%-%w+)%s+(.+)$")
            if code then
                local kind = lower(rest:match("<([^>]+)>") or "")
                local sname = trim(rest:match("^([^<{]+)") or code)
                if kind ~= "trader" and kind ~= "miner" then
                    local isIdle = (lower(rest):find("idle", 1, true) ~= nil)
                    local prio = (kind == "fighter" or kind == "corvette") and 3
                        or ((kind == "destroyer" or kind == "capital") and 2 or 1)
                    if isIdle then prio = prio + 5 end
                    combatSubs[#combatSubs + 1] = { code = code, name = sname, kind = kind, prio = prio }
                end
            end
        end
    end
    table.sort(combatSubs, function(a, b) return a.prio > b.prio end)
    local bestSub = combatSubs[1]
    return {
        code = ownCode,
        name = ownName,
        subCode = bestSub and bestSub.code or "",
        subName = bestSub and bestSub.name or "",
        subCount = #combatSubs,
        ownPurpose = lower(trim((type(ctx) == "table" and ctx.npc_purpose) or "")),
        hasOwnShip = (ownCode ~= "" or ownName ~= ""),
    }
end

local function formatTargetLabel(intent)
    if type(intent) ~= "table" then return "target vessel" end
    local noun = (intent.purpose == "trade" and "freighter")
        or (intent.purpose == "mine" and "mining vessel")
        or (intent.purpose == "fight" and "warship")
        or "vessel"
    if intent.targetKind == "faction" then
        local fn = tostring(intent.facName or intent.fac or "foreign")
        if intent.single then
            return "the nearest " .. fn .. " " .. noun
        end
        return fn .. ((intent.purpose ~= "") and (" " .. noun .. "s") or " shipping")
    elseif intent.targetKind == "nearest" then
        return "the nearest " .. noun
    end
    return tostring(intent.target)
end

function A.TrafficAuthority(ctx, card, token, intent, opts)
    if (tonumber(A.TRAFFIC.mode) or 0) == 0 then
        return { ok = false, code = "off", why = "We have no standing orders to stop and inspect passing ships." }
    end
    if type(ctx) ~= "table" then
        return { ok = false, code = "no_ctx", why = "No officer is on the line." }
    end
    local owned = (type(opts) == "table" and opts.owned == true)
        or (tostring(ctx.npc_owned or "") == "1")
        or (tostring(ctx.faction_id or "") == "player")
        or (tostring(ctx.real_facid or "") == "player")
    if not owned then
        return { ok = false, code = "foreign", why = "This officer does not serve in your fleet." }
    end
    local isCiv = (type(opts) == "table" and opts.civilian == true)
        or (A.RankCivilianForContext and A.RankCivilianForContext(ctx))
        or (tostring(ctx.role or "") == "manager")
        or (tostring(ctx.npc_role or "") == "manager")
    if isCiv then
        return { ok = false, code = "civilian", why = "Civilian pilots and station managers hold no naval intercept authority (CIVIL-CREW-2)." }
    end

    local role = lower(ctx.role or ctx.npc_role or "")
    if role == "governor" then
        return { ok = false, code = "governor_no_ship", why = "A sector governor sets border law, while fleet patrols or admirals execute ship intercepts." }
    end

    local pInfo = pickPatrolFromCtx(ctx)
    local fleetCmdCount = tonumber(ctx.fleetcmd) or 0
    if not pInfo.hasOwnShip and pInfo.subCount == 0 and fleetCmdCount == 0 then
        return { ok = false, code = "no_patrol", why = "No vessel under this officer's command is available to make the stop." }
    end
    if (pInfo.ownPurpose == "trade" or pInfo.ownPurpose == "mine") and pInfo.subCount == 0 and fleetCmdCount == 0 then
        return { ok = false, code = "no_patrol", why = "This vessel is a civilian hull with no naval escort under command to make the stop." }
    end

    local sectorName = (intent.sector and intent.sector ~= "") and intent.sector or trim(ctx.psector or ctx.sector or "")
    if sectorName ~= "" and A.ApplyDoctrineGate then
        local clauses = (type(opts) == "table" and type(opts.clauses) == "table") and opts.clauses
            or (A.PlayerDoctrineClauses and A.PlayerDoctrineClauses(ctx))
            or {}
        if #clauses > 0 then
            local _, whyFence = A.ApplyDoctrineGate({ { sector = sectorName } }, intent.override and "override doctrine" or "", clauses)
            if whyFence then
                return { ok = false, code = "geofence", why = whyFence }
            end
        end
    end

    local rankN = resolveRankN(ctx, card, opts)
    local isSweep = (intent.targetKind == "faction" and not intent.single)
    if isSweep and rankN < 2 and role ~= "admiral" then
        return {
            ok = false,
            code = "rank",
            why = "Standing traffic intercepts against a realm require Lieutenant Commander rank or above (DOCTRINE-FIT-1).",
        }
    end

    local tenets = readDefensiveTenets(opts)
    local rel = intent.fac and relationToFaction(intent.fac, opts) or nil
    local isAllied = (rel ~= nil and rel >= 0.5)
    local isPeace = (rel ~= nil and rel > -0.1)
    local diploRisk = isAllied and "allied" or (isPeace and "peace" or nil)

    local needsConfirm = false
    local confirmWhy = nil
    if isAllied and rankN < 5 and not intent.override then
        needsConfirm = true
        confirmWhy = "Code s.77.2 / s.114.1: stopping or seizing an allied vessel without Commodore+ authority requires explicit confirmation."
    elseif intent.harass and isPeace and not intent.override then
        needsConfirm = true
        confirmWhy = "Code s.77.2: harassing shipping of a realm at peace (" .. tostring(intent.facName or intent.fac) .. ") risks diplomatic breach without confirmation."
    end

    return {
        ok = true,
        rankN = rankN,
        sector = sectorName,
        patrol = pInfo.code,
        patrolName = pInfo.name,
        subpatrol = pInfo.subCode,
        subpatrolName = pInfo.subName,
        tenets = tenets,
        rel = rel,
        diplomaticRisk = diploRisk,
        needsConfirm = needsConfirm,
        confirmWhy = confirmWhy,
    }
end

function A.TrafficTurnInspect(ctx, card, text, token, opts)
    local parseOpts = (type(opts) == "table" and opts.ctx == ctx) and opts
        or { factions = type(opts) == "table" and opts.factions or nil, sectors = type(opts) == "table" and opts.sectors or nil, ctx = ctx }
    local intent = A.TrafficParseIntent(text, parseOpts)
    if not intent then return nil end
    local auth = A.TrafficAuthority(ctx, card, token, intent, opts)
    return {
        action = "intercept",
        intent = intent,
        auth = auth,
        ok = auth.ok == true,
        why = auth.why,
        needsConfirm = auth.needsConfirm == true,
        confirmWhy = auth.confirmWhy,
    }
end

function A.TrafficOwnsStop(ctx, text, opts)
    if (tonumber(A.TRAFFIC.mode) or 0) == 0 then return false end
    local low = lower(text or "")
    if low:find("%f[%a]police%s+patrol%f[%A]")
        or low:find("%f[%a]police%s+duty%f[%A]")
        or low:find("%f[%a]police%s+sweep%f[%A]")
        or low:find("standing%s+police") then
        return false
    end
    if type(ctx) == "table" and type(ctx._trafficPlan) == "table" then return true end
    return A.TrafficParseIntent(text, { ctx = ctx, sectors = type(opts) == "table" and opts.sectors or nil }) ~= nil
end

-- Must begin with "\n\nTHE " when non-empty to satisfy gov.block prompt contract.
function A.TrafficPromptBlock(ctx, card, text, token, opts)
    local plan = A.TrafficTurnInspect(ctx, card, text, token, opts)
    if type(ctx) == "table" then ctx._trafficPlan = plan end
    if not plan then return "" end

    local intent = plan.intent
    local targetLabel = formatTargetLabel(intent)
    local secShow = (plan.auth and type(plan.auth.sector) == "string" and plan.auth.sector ~= "")
        and plan.auth.sector or trim(intent.sector or "")
    local wherePhrase = (secShow ~= "") and (" in " .. secShow) or ""

    if not plan.ok then
        if plan.auth and plan.auth.code == "off" then
            return "\n\nTHE PLAYER ASKED TO STOP SHIPPING (" .. targetLabel .. wherePhrase
                .. "), BUT " .. tostring(plan.why or "we have no standing orders to stop passing ships.")
                .. " Decline in character without mentioning menus or settings, and do NOT claim any patrol was tasked or any ship was halted."
        end
        return "\n\nTHE PLAYER ASKED FOR A TRAFFIC INTERCEPT (" .. targetLabel .. wherePhrase
            .. "), BUT IT CANNOT RUN (" .. tostring(plan.why or "not authorised")
            .. "). Do NOT claim any patrol was tasked or any ship was halted."
    end

    if plan.needsConfirm then
        return "\n\nTHE PLAYER ORDERED A TRAFFIC INTERCEPT (" .. targetLabel .. wherePhrase .. "). "
            .. tostring(plan.confirmWhy or "Diplomatic risk applies under Code s.77.2 / s.114.1.")
            .. " Protest or question this order in character unless they explicitly confirm overruling standing law and diplomatic caution."
    end

    local auth = plan.auth or {}
    local unitHint = ""
    if trim(auth.subpatrolName) ~= "" then
        unitHint = " Task subordinate patrol " .. trim(auth.subpatrolName)
            .. ((trim(auth.subpatrol) ~= "") and (" (" .. trim(auth.subpatrol) .. ")") or "")
            .. " rather than your own hull."
    elseif trim(auth.patrolName) ~= "" then
        unitHint = " Dispatch " .. trim(auth.patrolName) .. " (or an eligible subordinate if commanding a flagship)."
    end

    return "\n\nTHE PLAYER ORDERED A TRAFFIC INTERCEPT right now: "
        .. (intent.harass and "stop and harass " or "intercept and inspect ")
        .. targetLabel .. wherePhrase
        .. "." .. unitHint
        .. " Do NOT emit a generic 'police' order step for this intercept (the traffic intercept handles it)."
        .. " If the player also gave another ship order in the same message (such as cancelling flee or moving to another sector), still emit that ship order in orders."
        .. " Acknowledge the intercept order plainly without claiming the target has already halted; patrol execution and sensor scans decide the outcome."
end

local PROTEST_WORDS = {
    "cannot ", "can't ", "will not ", "won't ", "refuse", "unlawful", "against the code",
    "code of service", "s.77.2", "s.114.1", "are you sure", "confirm ", "written order",
    "risks a war", "strain our alliance", "ally",
}

local function replyProtested(reply)
    local low = " " .. lower(reply or "") .. " "
    for _, w in ipairs(PROTEST_WORDS) do
        if low:find(w, 1, true) then return true end
    end
    return false
end

function A.TrafficCommitTurn(ctx, card, text, token, reply, opts)
    local S = ensureState()
    local plan = (type(ctx) == "table" and ctx._trafficPlan) or A.TrafficTurnInspect(ctx, card, text, token, opts)
    if type(ctx) == "table" then ctx._trafficPlan = nil end
    if type(plan) ~= "table" or not plan.ok then return nil end

    if plan.needsConfirm and not plan.intent.override then
        if reply == nil or replyProtested(reply) or trim(reply) == "" then
            log("AIC TRAFFIC held intercept awaiting player confirmation (" .. tostring(plan.confirmWhy) .. ")")
            return { dispatched = false, held = true, reason = plan.confirmWhy }
        end
    end

    if type(opts) == "table" and opts.hasMove == true then
        local moveSec = trim(opts.moveSector or "")
        local whyHold = "movement order dispatched first; traffic intercept held until arrival"
            .. (moveSec ~= "" and (" in " .. moveSec) or "")
        log("AIC TRAFFIC held intercept behind compound move (" .. whyHold .. ")")
        return { dispatched = false, held = true, deferredForMove = true, reason = whyHold }
    end

    local intent = plan.intent
    local auth = plan.auth or {}
    local patrol = trim((type(opts) == "table" and opts.patrol) or auth.patrol or "")
    local patrolName = trim((type(opts) == "table" and opts.patrolname) or auth.patrolName or "")
    local subpatrol = trim((type(opts) == "table" and opts.subpatrol) or auth.subpatrol or "")
    local pursue = (auth.tenets and auth.tenets.noPursue) and 0 or 1
    local ce = type(opts) == "table" and opts.emit or nil

    S.cseq = (tonumber(S.cseq) or 0) + 1
    local reqtag = "C" .. tostring(S.cseq)
    local offName = trim((type(ctx) == "table" and (ctx.target or ctx.npc_name)) or patrolName or "Patrol Watch")
    local offSeed = trim((type(ctx) == "table" and ctx.npc_seed) or "")
    S.pendingByTag[reqtag] = {
        reqtag = reqtag,
        officer = offName,
        offseed = offSeed,
        patrol = patrol,
        patrolname = patrolName,
        subpatrol = subpatrol,
        targetLabel = formatTargetLabel(intent),
        sec = auth.sector or "",
        awaitReceipt = (type(opts) == "table" and opts.awaitReceipt == true),
        at = gameNow(opts),
    }

    local payload = {
        reqtag = reqtag,
        patrol = patrol,
        patrolname = patrolName,
        subpatrol = subpatrol,
        officer = offName,
        offseed = offSeed,
        target = (intent.targetKind == "ship") and intent.target or "",
        fac = (intent.targetKind == "faction") and tostring(intent.fac or "") or "",
        purpose = tostring(intent.purpose or ""),
        single = intent.single and 1 or 0,
        sec = auth.sector or "",
        harass = intent.harass and 1 or 0,
        pursue = pursue,
        dur = tonumber(intent.dur) or 30,
    }
    emitUi("traffic_intercept", payload, ce)
    S.reqs[#S.reqs + 1] = { at = gameNow(opts), reqtag = reqtag, payload = payload }
    log("AIC TRAFFIC order -> reqtag=" .. reqtag .. " patrol=" .. patrol .. " sub=" .. subpatrol .. " target=" .. payload.target .. " fac=" .. payload.fac .. " purpose=" .. payload.purpose .. " single=" .. tostring(payload.single) .. " harass=" .. tostring(payload.harass))
    return { dispatched = true, reqtag = reqtag, payload = payload }
end

-- ---------------------------------------------------------------- S1a law matching on halted ship scan
local function parseWirePairs(str)
    local out = {}
    for entry in (tostring(str or "") .. ","):gmatch("([^,]*),") do
        local wid, qty = trim(entry):match("^([^:]+):(%d+)$")
        if wid and qty and tonumber(qty) > 0 then
            out[#out + 1] = { id = lower(wid), count = tonumber(qty) }
        end
    end
    return out
end

local function splitCrewNames(str)
    local out = {}
    for nm in (tostring(str or "") .. ";"):gmatch("([^;]*);") do
        nm = trim(nm)
        if nm ~= "" then out[#out + 1] = nm end
    end
    return out
end

local function personMatchInList(lawPerson, candidates)
    if type(lawPerson) ~= "table" then return nil end
    local cat = tostring(lawPerson.category or "")
    local wantName = normWords(lawPerson.name or "")
    local wantTok = tostring(lawPerson.token or "")
    if cat == "named" and wantName ~= "" then
        for _, c in ipairs(candidates) do
            if (wantTok ~= "" and tostring(c.token or "") == wantTok) or normWords(c.name) == wantName then
                return c.name
            end
        end
    elseif cat == "deserter" then
        for _, c in ipairs(candidates) do
            if c.deserter or normWords(c.name):find("deserter", 1, true) then
                return c.name
            end
        end
    elseif cat == "faction_agents" and lawPerson.faction and lawPerson.faction ~= "" then
        local wFac = lower(lawPerson.faction)
        for _, c in ipairs(candidates) do
            if (c.agentFaction and lower(c.agentFaction) == wFac) then
                return c.name
            end
        end
    end
    return nil
end

function A.TrafficMatchLaws(stop, lawsOverride, opts)
    local laws = (type(lawsOverride) == "table") and lawsOverride
        or (A.LawsActiveForSector and A.LawsActiveForSector(stop and stop.sector))
        or {}

    local cargo = parseWirePairs(stop and stop.cargo)
    local inv = parseWirePairs(stop and stop.inv)
    local crewNames = splitCrewNames(stop and stop.crew)
    local candidates = {}
    local seenCand = {}
    local function addCand(name, token, agentFac, deserter)
        name = trim(name or "")
        if name == "" then return end
        local key = normWords(name)
        if not seenCand[key] then
            seenCand[key] = true
            candidates[#candidates + 1] = { name = name, token = token, agentFaction = agentFac, deserter = deserter }
        elseif agentFac or deserter then
            for _, c in ipairs(candidates) do
                if normWords(c.name) == key then
                    if agentFac then c.agentFaction = agentFac end
                    if deserter then c.deserter = true end
                end
            end
        end
    end
    addCand(stop and stop.pname, nil, nil, false)
    for _, nm in ipairs(crewNames) do addCand(nm, nil, nil, false) end
    if type(opts) == "table" and type(opts.agents) == "table" then
        for _, ag in ipairs(opts.agents) do
            if type(ag) == "table" then addCand(ag.name, ag.token, ag.faction, ag.deserter) end
        end
    end
    -- Cover-flagged operatives flying under another banner while carrying faction agent orders
    if stop and trim(stop.fac) ~= "" and trim(stop.truefac) ~= "" and lower(stop.fac) ~= lower(stop.truefac) then
        if trim(stop.pname) ~= "" then
            addCand(stop.pname, nil, lower(stop.truefac), false)
        end
    end

    local bannedWares, bannedSeen, bannedIds = {}, {}, {}
    local wantedPersons, wantedSeen = {}, {}
    local matchedLaws = {}

    for _, l in ipairs(laws) do
        if type(l) == "table" and l.active ~= false then
            if l.kind == "ware" and type(l.wares) == "table" then
                local wantSet = {}
                for _, wid in ipairs(l.wares) do wantSet[lower(wid)] = true end
                local lawHit = false
                for _, srcTag in ipairs({ { list = cargo, tag = "cargo" }, { list = inv, tag = "inv" } }) do
                    for _, item in ipairs(srcTag.list) do
                        if wantSet[item.id] then
                            lawHit = true
                            local k = item.id .. "|" .. srcTag.tag
                            if not bannedSeen[k] then
                                bannedSeen[k] = true
                                bannedWares[#bannedWares + 1] = { id = item.id, count = item.count, source = srcTag.tag, lawId = l.id }
                                if srcTag.tag == "cargo" then bannedIds[#bannedIds + 1] = item.id end
                            end
                        end
                    end
                end
                if lawHit then matchedLaws[#matchedLaws + 1] = l end
            elseif l.kind == "person" and type(l.person) == "table" then
                local hitNm = personMatchInList(l.person, candidates)
                if hitNm and not wantedSeen[normWords(hitNm)] then
                    wantedSeen[normWords(hitNm)] = true
                    wantedPersons[#wantedPersons + 1] = { name = hitNm, reason = l.what or l.person.name, lawId = l.id }
                    matchedLaws[#matchedLaws + 1] = l
                end
            end
        end
    end

    return {
        laws = laws,
        matchedLaws = matchedLaws,
        bannedWares = bannedWares,
        bannedIds = bannedIds,
        wantedPersons = wantedPersons,
        hasViolation = (#bannedWares > 0 or #wantedPersons > 0),
    }
end

-- ---------------------------------------------------------------- target captain's in-character choice
local TARGET_CHOICES = { comply = true, talk = true, bribe = true, flee = true, fight = true }
-- CLAUDE LLM-READ-1 (review NOTE on the board): the shared reader's set for a hailed captain
A.TRAFFIC_READ = { tag = "TRAFFIC", choices = TARGET_CHOICES, sayMax = 160, synonyms = { surrender = "comply", obey = "comply",
    run = "flee", escape = "flee", attack = "fight", engage = "fight", negotiate = "talk", argue = "talk", pay = "bribe" } }

function A.TrafficTargetPrompt(stop, match)
    local bannedTxt = "none"
    if match and #(match.bannedWares or {}) > 0 then
        local b = {}
        for _, w in ipairs(match.bannedWares) do b[#b + 1] = tostring(w.id) .. " x" .. tostring(w.count) end
        bannedTxt = table.concat(b, ", ")
    end
    local wantTxt = "none"
    if match and #(match.wantedPersons or {}) > 0 then
        local w = {}
        for _, p in ipairs(match.wantedPersons) do w[#w + 1] = tostring(p.name) end
        wantTxt = table.concat(w, ", ")
    end
    local facNm = factionLabel(stop)
    local shipTag = tostring(stop.tname or stop.target or "this ship") .. ((facNm ~= "") and (" (" .. facNm .. ")") or "")
    local sys = "You are " .. tostring(stop.pname or "the captain") .. ", captain of " .. shipTag
        .. ". You have just been hailed and ordered to heave to by a player patrol ("
        .. tostring(stop.patrolname or stop.patrol or "patrol") .. ") in " .. tostring(stop.sector or "this sector") .. ".\n"
        .. "Choose how you respond in character. Return ONLY a JSON object: "
        .. "{\"choice\":\"comply\"|\"talk\"|\"bribe\"|\"flee\"|\"fight\",\"say\":\"<1 short in-character sentence>\"}.\n"
        .. "comply = obey and let them board/inspect; talk = argue or talk your way out; bribe = offer credits to pass; "
        .. "flee = boost away now; fight = open fire."
    local user = "FACTS: hull " .. tostring(stop.hull or 100) .. "%, ship role " .. tostring(stop.purpose or "trade")
        .. ", morale " .. tostring(stop.morale or 5) .. "/15, relation with player " .. tostring(stop.rel or 0)
        .. ", harassing stop=" .. (tonumber(stop.harass) == 1 and "yes" or "no")
        .. ", contraband aboard under local law=" .. bannedTxt
        .. ", wanted person aboard=" .. wantTxt .. "."
    return { { role = "system", content = sys }, { role = "user", content = user } }
end

function A.TrafficTargetParse(raw)
    if type(raw) == "table" then
        local c = lower(trim(raw.choice or raw.answer or ""))
        if TARGET_CHOICES[c] then
            return { choice = c, say = squeeze(raw.say or "") }
        end
        return nil, "choice not on the list: " .. tostring(raw.choice or raw.answer or ""):sub(1, 40)
    end
    local txt = tostring(raw or "")
    local obj = A.DecodeJsonObject and A.DecodeJsonObject(txt) or nil
    if not obj then
        local c = txt:match('"choice"%s*:%s*"([%a_]+)"') or txt:match('"answer"%s*:%s*"([%a_]+)"')
        if c then
            obj = { choice = c, say = txt:match('"say"%s*:%s*"([^"]*)"') or "" }
        end
    end
    if type(obj) ~= "table" then return nil, "no readable object" end
    local c = lower(trim(obj.choice or obj.answer or ""))
    if not TARGET_CHOICES[c] then return nil, "choice not on the list" end
    return { choice = c, say = squeeze(obj.say or "") }
end

function A.TrafficTargetFallback(stop, match)
    local tord = tostring(stop and stop.tord or "")
    if tord == "Attack" then return { choice = "fight", say = "Weapons free - we will not yield!" } end
    if tord == "Flee" then return { choice = "flee", say = "All ahead full - break contact!" } end

    local purpose = lower(stop and stop.purpose or "trade")
    local morale = tonumber(stop and stop.morale) or 5
    local hull = tonumber(stop and stop.hull) or 100
    local rel = tonumber(stop and stop.rel) or 0
    local harass = (tonumber(stop and stop.harass) == 1)
    local hasViol = (match and match.hasViolation == true)

    if purpose == "fight" and (rel <= -0.1 or (harass and morale >= 10)) and hull >= 35 then
        return { choice = "fight", say = "You have no right to hail us - battlestations!" }
    end
    if hasViol then
        if A.TRAFFIC.talk ~= false and morale >= 7 and hull >= 45 and not (match.wantedPersons and #match.wantedPersons > 0) then
            return { choice = "bribe", say = "Surely this inspection can stay off the record, captain?" }
        elseif hull >= 50 and morale >= 5 then
            return { choice = "flee", say = "Cut comms and run for the gate!" }
        end
        return { choice = "talk", say = "Hold on - check those manifests again, there must be a mistake." }
    end
    if harass then
        if purpose == "fight" and morale >= 8 then
            return { choice = "fight", say = "Stand clear or we open fire!" }
        elseif morale <= 6 and hull < 70 then
            return { choice = "comply", say = "Keep your guns down - we are heaving to." }
        elseif rel >= 0 then
            return { choice = "talk", say = "We are lawful traders at peace with you - let us pass!" }
        end
        return { choice = "flee", say = "We are not sitting here to be shaken down!" }
    end
    return { choice = "comply", say = "Heaving to for inspection." }
end

local function titleWords(wid)
    local words = {}
    for w in tostring(wid or ""):gsub("_", " "):gmatch("%S+") do
        words[#words + 1] = w:sub(1, 1):upper() .. w:sub(2)
    end
    return (#words > 0) and table.concat(words, " ") or tostring(wid or "")
end

local function wareDisplayName(wid, matchedLaws, opts)
    wid = lower(trim(wid))
    if wid == "" then return "" end
    local gwd = rawget(_G, "GetWareData")
    if type(gwd) == "function" then
        local okW, wn = pcall(gwd, wid, "name")
        if okW and type(wn) == "string" and trim(wn) ~= "" then return trim(wn) end
    end
    if A.LawsWareCatalog then
        local okC, cat = pcall(A.LawsWareCatalog, opts and opts.wares)
        if okC and type(cat) == "table" and type(cat.byId) == "table" and type(cat.byId[wid]) == "table" and trim(cat.byId[wid].name) ~= "" then
            return trim(cat.byId[wid].name)
        end
    end
    for _, l in ipairs(matchedLaws or {}) do
        if type(l) == "table" and type(l.wares) == "table" and #l.wares == 1 and lower(l.wares[1]) == wid and trim(l.what) ~= "" then
            return trim(l.what)
        end
    end
    return titleWords(wid)
end

local function wareDisplayList(match, opts)
    local seen, names = {}, {}
    for _, wid in ipairs((match and match.bannedIds) or {}) do
        local nm = wareDisplayName(wid, match and match.matchedLaws, opts)
        if nm ~= "" and not seen[nm] then
            seen[nm] = true
            names[#names + 1] = nm
        end
    end
    return table.concat(names, ", ")
end
-- ---------------------------------------------------------------- outcome resolution & diplomacy
local function deliverTrafficNotice(title, body, sender, seed, prio, key, brief, opts)
    if type(A.Voice) == "function" and not (type(opts) == "table" and type(opts.emit) == "function") then
        local offTok = (trim(seed) ~= "" and ("npc" .. trim(seed):gsub("^%-", "m"))) or nil
        A.Voice({
            family = "traffic",
            speaker = { token = offTok, name = sender, role = "Patrol Commander", faction = "Player" },
            facts = { body },
            brief = brief,
            plain = { title = title, body = body, sender = sender },
            record = body,
            sender = sender,
            priority = prio,
            key = key,
            event = { seed = seed },
        })
        return
    end
    local ce = type(opts) == "table" and opts.emit or nil
    emitUi("comms_incoming", {
        title = title,
        body = body,
        sender = sender,
        seed = seed,
        priority = prio,
    }, ce)
end

local function emitInboxReport(stop, act, outcomeLine, isAlert, opts)
    local patrolName = trim(stop.patrolname or stop.patrol or "Patrol")
    local shipName = trim(stop.tname or stop.target or "Unknown vessel")
    local facNm = factionLabel(stop)
    local whoShip = (facNm ~= "") and (shipName .. " (" .. facNm .. ")") or shipName
    local sec = trim(stop.sector or "space")
    -- Keep routine traffic stops in RECORDS (do not put "GOVERNOR" in title).
    local title = "Traffic stop in " .. sec
    local body = patrolName .. " stopped " .. whoShip .. ": " .. outcomeLine
    local sender = trim(stop.offname or patrolName)
    local seed = trim(stop.offseed or "")
    local prio = isAlert and "urgent" or "normal"
    deliverTrafficNotice(
        title, body, sender, seed, prio,
        "traffic|" .. tostring(stop.sid or "") .. "|" .. tostring(act),
        "Report this traffic inspection outcome briefly in character to your commander, using only the facts. Do not put the word Governor in the subject.",
        opts
    )
end

function A.TrafficApplyOutcome(stop, act, outcomeLine, match, choice, opts)
    local S = ensureState()
    stop = type(stop) == "table" and stop or {}
    match = match or A.TrafficMatchLaws(stop, opts and opts.laws, opts)
    act = tostring(act or "wave")
    outcomeLine = tostring(outcomeLine or "cleared")
    choice = tostring(choice or act)

    local pursue = (tonumber(stop.pursue) == 0) and 0 or 1
    local tenets = readDefensiveTenets(opts)
    if tenets.noPursue then pursue = 0 end

    local waresCsv = table.concat(match.bannedIds or {}, ",")
    local personNm = (match.wantedPersons and match.wantedPersons[1] and match.wantedPersons[1].name) or ""
    local harass = (tonumber(stop.harass) == 1)

    local relfac = trim(stop.truefac or stop.fac or "")
    local rel = tonumber(stop.rel)
    local isHostileFac = (relfac == "" or relfac == "player" or relfac == "xenon" or relfac == "khaak")
    local atWar = (rel ~= nil and rel <= -0.1)
    local isAlly = (rel ~= nil and rel >= 0.5)

    local relDelta = 0.0
    local relReason = "illegalplot"
    if not isHostileFac and not atWar then
        if act == "fight" then
            relDelta = isAlly and -0.10 or -0.06
            relReason = "attackedobject"
        elseif act == "flee" and (harass or pursue == 1 or not match.hasViolation) then
            relDelta = isAlly and -0.06 or -0.03
        elseif act == "confiscate" or act == "arrest" then
            if isAlly then
                relDelta = -0.05
            elseif harass then
                relDelta = -0.03
            end
        elseif harass then
            relDelta = isAlly and -0.03 or -0.02
        end
    end

    -- Grievance ledger integration (exact HarmRecord call form for groundsgate c16)
    if A.HarmRecord and not isHostileFac then
        local tNow = gameNow(opts)
        local sidTag = tostring(stop.sid or (S.seq + 1))
        if relDelta < 0 then
            pcall(A.HarmRecord, { k = "traffic_harass", by = "player", on = relfac, t = tNow,
                w = trim(stop.sector or ""), x = trim(stop.tname or stop.target or ""),
                src = "lua:traffic", vs = 1, dk = "th:" .. sidTag })
        end
        if #(match.bannedIds or {}) > 0 and act == "confiscate" then
            pcall(A.HarmRecord, { k = "smuggling", by = relfac, on = "player", t = tNow,
                w = trim(stop.sector or ""), x = trim(stop.tname or stop.target or ""),
                src = "lua:traffic", vs = 1, dk = "sm:" .. sidTag })
        end
    end

    -- Public News & persistence when diplomatic incident, seizure, or combat occurred
    if (relDelta < 0 or act == "fight" or act == "confiscate" or act == "arrest") and A.AddWorldEvent then
        local evKind = (act == "fight") and "combat" or "diplomacy"
        local evFacNm = factionLabel(nil, relfac)
        local evShip = tostring(stop.tname or "vessel") .. ((evFacNm ~= "") and (" (" .. evFacNm .. ")") or "")
        local headline = tostring(stop.patrolname or "Player patrol") .. " stopped "
            .. evShip .. " in "
            .. tostring(stop.sector or "space") .. ": " .. outcomeLine
        A._worldEvents = A.AddWorldEvent(A._worldEvents or {}, evKind, "player", relfac, headline, gameDay(opts), {
            sec = trim(stop.sector or ""),
            af = "player",
            bf = (relfac ~= "" and relfac or nil),
            src = "md",
        })
        if A.PersistWorldEvents then pcall(A.PersistWorldEvents) end
    end

    emitInboxReport(stop, act, outcomeLine, (act == "fight" or isAlly), opts)

    local ce = type(opts) == "table" and opts.emit or nil
    do
        local payload = {
            sid = tostring(stop.sid or ""),
            act = act,
            wares = waresCsv,
            wn = 0,
            person = personNm,
            pursue = pursue,
            reldelta = relDelta,
            relfac = relfac,
            reason = relReason,
        }
        local dropList = (type(match) == "table" and type(match.bannedIds) == "table") and match.bannedIds or {}
        local wn = 0
        for i = 1, #dropList do
            local wid = trim(dropList[i])
            if wid ~= "" then
                wn = wn + 1
                payload["w" .. tostring(wn)] = wid
            end
        end
        payload.wn = wn
        emitUi("traffic_verdict", payload, ce)
    end

    S.seq = S.seq + 1
    local rec = {
        id = S.seq,
        sid = tostring(stop.sid or ""),
        at = gameNow(opts),
        sector = trim(stop.sector or ""),
        patrol = trim(stop.patrol or ""),
        target = trim(stop.target or ""),
        fac = relfac,
        choice = choice,
        act = act,
        pursue = pursue,
        reldelta = relDelta,
        record = outcomeLine,
        _preHydrate = (S.ready ~= true) or nil,
    }
    S.list[#S.list + 1] = rec
    trimList(S.list)
    if S.ready then save() end
    log("AIC TRAFFIC resolved " .. tostring(rec.sid) .. " choice=" .. choice .. " -> " .. act .. " rel=" .. tostring(relDelta))
    return rec
end

function A.TrafficTalkRoll(stop, opts)
    stop = type(stop) == "table" and stop or {}
    opts = type(opts) == "table" and opts or {}
    local morale = math.max(0, math.min(15, tonumber(stop.morale) or 5))
    local chance = math.max(5, math.min(85, 30 + morale * 2))
    local seedStr = "traffic_talk|" .. tostring(stop.sid or stop.target or "S") .. "|" .. tostring(stop.target or "") .. "|" .. tostring(gameNow(opts))
    local roll = tonumber(opts.roll)
    if roll then
        roll = math.max(1, math.min(100, math.floor(roll)))
    else
        roll = (type(A.Roll100) == "function") and A.Roll100(seedStr) or ((djb2(seedStr) % 100) + 1)
    end
    local tier = opts.rollTier
    if not tier then
        if A.DndPolicyTier then
            local ok, tObj = pcall(A.DndPolicyTier, chance, roll, TRAFFIC_DND_TIERS)
            if ok and type(tObj) == "table" and tObj.id then tier = tObj.id
            elseif ok and type(tObj) == "string" and tObj ~= "" then tier = tObj end
        end
        if not tier then
            local margin = chance - roll
            for _, t in ipairs(TRAFFIC_DND_TIERS) do
                if margin >= t.min then tier = t.id; break end
            end
        end
    end
    return { chance = chance, roll = roll, tier = tostring(tier or "FAIL"), seed = seedStr }
end

function A.TrafficResolveStop(stop, decision, match, opts)
    stop = type(stop) == "table" and stop or {}
    match = match or A.TrafficMatchLaws(stop, opts and opts.laws, opts)
    local parsed = A.TrafficTargetParse(decision) or decision or A.TrafficTargetFallback(stop, match)
    local choice = tostring(parsed.choice or "comply")
    if not TARGET_CHOICES[choice] then choice = "comply" end

    -- Hand off interactive talk / bribe to S1c when installed and TALK setting ON.
    if (choice == "talk" or choice == "bribe") and A.TRAFFIC.talk ~= false and type(A.TrafficEncounterStart) == "function" then
        return A.TrafficEncounterStart(stop, choice, match, opts, parsed)
    end

    local act = "wave"
    local outcomeLine = "waved through (clean)"
    local pursue = (tonumber(stop.pursue) == 0) and 0 or 1
    local tenets = readDefensiveTenets(opts)
    if tenets.noPursue then pursue = 0 end

    local waresStr = wareDisplayList(match, opts)
    local personNm = (match.wantedPersons and match.wantedPersons[1] and match.wantedPersons[1].name) or ""
    local harass = (tonumber(stop.harass) == 1)

    if choice == "fight" then
        act = "fight"
        outcomeLine = "target opened fire - patrol engaging"
    elseif choice == "flee" then
        act = "flee"
        outcomeLine = (pursue == 1) and "target fled - patrol pursuing" or "target fled (pursuit withheld)"
    elseif choice == "bribe" then
        -- #33 money freeze: NO credits move; bribe refused under Code s.114.1.
        if #(match.bannedIds or {}) > 0 then
            act = "confiscate"
            outcomeLine = "bribe refused; contraband seized (" .. waresStr .. ")"
        elseif personNm ~= "" then
            act = "arrest"
            outcomeLine = "bribe refused; detained " .. personNm
        else
            act = "wave"
            outcomeLine = "bribe refused; waved through"
        end
    elseif choice == "talk" then
        local talkRoll = A.TrafficTalkRoll(stop, opts)
        local rollTier = talkRoll.tier
        local talkedOut = (rollTier == "SUCCESS" or rollTier == "EXCEPTIONAL") and not harass and personNm == ""
        if talkedOut then
            act = "wave"
            outcomeLine = "talked through; waved clear"
        elseif #(match.bannedIds or {}) > 0 then
            act = "confiscate"
            outcomeLine = "plea failed; contraband seized (" .. waresStr .. ")"
        elseif personNm ~= "" then
            act = "arrest"
            outcomeLine = "detained " .. personNm
        else
            act = "wave"
            outcomeLine = "checked and released"
        end
    else
        -- comply
        if #(match.bannedIds or {}) > 0 then
            act = "confiscate"
            outcomeLine = "complied; contraband seized (" .. waresStr .. ")"
        elseif personNm ~= "" then
            act = "arrest"
            outcomeLine = "complied; detained " .. personNm
        else
            act = "wave"
            outcomeLine = "complied; cleared to proceed"
        end
    end

    return A.TrafficApplyOutcome(stop, act, outcomeLine, match, choice, opts)
end

function A.TrafficDecideStop(stop, opts)
    if (tonumber(A.TRAFFIC.mode) or 0) == 0 then return nil end
    stop = type(stop) == "table" and stop or {}
    local match = A.TrafficMatchLaws(stop, opts and opts.laws, opts)

    local tord = tostring(stop.tord or "")
    if tord == "Attack" then
        return A.TrafficResolveStop(stop, { choice = "fight", say = "Engaging!" }, match, opts)
    elseif tord == "Flee" then
        return A.TrafficResolveStop(stop, { choice = "flee", say = "Running!" }, match, opts)
    end

    if not match.hasViolation and tonumber(stop.harass) ~= 1 then
        return A.TrafficResolveStop(stop, { choice = "comply", say = "All clear." }, match, opts)
    end

    local useModel = (A.TRAFFIC.talk ~= false)
        and (type(opts) ~= "table" or opts.sync ~= true)
        and type(A.LlmAllow) == "function"
        and type(A.SendDirect) == "function"

    if useModel then
        local function resolveNoAnswer(why)
            log("AIC TRAFFIC " .. tostring(stop.sid or "") .. " no answer (" .. tostring(why or "unreadable") .. ") -> comply")
            return A.TrafficResolveStop(stop, { choice = "comply", say = "" }, match, opts)
        end

        local function askCaptain(attempt, prevWhy)
            local whatTag = tostring(stop.sid or stop.target or "stop") .. ((attempt > 1) and " r1" or "")
            local ticket = A.LlmAllow("autonomy", { what = whatTag, max_tokens = 90 })
            if not ticket or ticket.held then
                if attempt > 1 then
                    resolveNoAnswer("retry held: " .. tostring(prevWhy or "unreadable"))
                    return true
                end
                return false
            end

            local msgs = A.TrafficTargetPrompt(stop, match)
            if attempt > 1 then
                msgs[2].content = tostring(msgs[2].content or "")
                    .. "\nYour previous reply could not be read (" .. tostring(prevWhy or "unreadable reply")
                    .. '). Reply ONLY with JSON: {"choice":"comply"|"talk"|"bribe"|"flee"|"fight","say":"<1 short sentence>"}.'
            end

            local sentOk, res = pcall(A.SendDirect, msgs, {
                bg = true,
                cat = "autonomy",
                ticket = ticket,
                max_tokens = 90,
                response_format = { type = "json_object" },
            }, function(ok, raw, _, err)
                if (A.LlmHeld and A.LlmHeld(err)) or not ok then
                    if attempt > 1 then
                        resolveNoAnswer("retry failed: " .. tostring(prevWhy or "unreadable"))
                    else
                        A.TrafficResolveStop(stop, A.TrafficTargetFallback(stop, match), match, opts)
                    end
                    return
                end
                -- CLAUDE LLM-READ-1: the floor model's near-misses (case, a synonym, a cut-off reply) still choose;
                -- an unreadable reply re-asks once naming the parse error, then resolves as 'no answer' (comply).
                local parsed, why = nil, nil
                if A.ReadChoice then
                    parsed, why = A.ReadChoice(raw, A.TRAFFIC_READ)
                else
                    parsed, why = A.TrafficTargetParse(raw)
                end
                if parsed then
                    if parsed.say == "" then
                        local fb = A.TrafficTargetFallback(stop, match)
                        if fb.choice == parsed.choice then parsed.say = fb.say end
                    end
                    A.TrafficResolveStop(stop, parsed, match, opts)
                    return
                end
                if attempt == 1 then
                    log("AIC TRAFFIC " .. tostring(stop.sid or "") .. " unreadable reply (" .. tostring(why or "unreadable") .. "); re-asking once")
                    askCaptain(2, why)
                    return
                end
                resolveNoAnswer(why or prevWhy)
            end)
            if sentOk and res ~= false then
                return true
            end
            if A.LlmRelease then pcall(A.LlmRelease, ticket) end
            if attempt > 1 then
                resolveNoAnswer("retry send failed: " .. tostring(prevWhy or "unreadable"))
                return true
            end
            return false
        end

        if askCaptain(1, nil) then
            return { pending = true, sid = stop.sid }
        end
    end

    return A.TrafficResolveStop(stop, A.TrafficTargetFallback(stop, match), match, opts)
end

-- ---------------------------------------------------------------- MD event listeners
local function parseKv(param)
    local t = {}
    for pair in (tostring(param or "") .. "|"):gmatch("([^|]*)|") do
        local k, v = pair:match("^([^=]+)=(.*)$")
        if k and t[k] == nil then t[k] = v end
    end
    return t
end

function A.TrafficOnStatus(param, opts)
    local st = parseKv(param)
    local S = ensureState()
    local reqid = trim(st.reqid)
    local reqtag = trim(st.reqtag)
    local rec = {
        ok = (st.ok == "1"),
        why = st.why or "",
        reqid = reqid,
        reqtag = reqtag,
        patrol = st.patrol or "",
        target = st.target or "",
        fac = st.fac or "",
        sec = st.sec or "",
        at = gameNow(opts),
    }
    if reqid ~= "" then S.reqs[reqid] = rec end
    if reqtag ~= "" then S.reqs[reqtag] = rec end

    local pend = (reqtag ~= "") and S.pendingByTag[reqtag] or nil
    if reqtag ~= "" then S.pendingByTag[reqtag] = nil end

    local whyCode = trim(st.why)
    local sec = trim(st.sec ~= "" and st.sec or (pend and pend.sec) or "")
    local reason = nil
    if not rec.ok then
        if whyCode == "no_patrol" then
            reason = "no eligible patrol vessel under command is free to make the intercept"
        elseif whyCode == "no_target" then
            reason = "no matching ship is currently operational on scopes" .. (sec ~= "" and (" in " .. sec) or "")
        elseif whyCode == "inspections_off" then
            reason = "standing patrol orders prohibit stopping passing traffic"
        elseif whyCode == "detach_failed" then
            reason = "the assigned escort could not detach from its wing for the intercept"
        elseif whyCode == "order_failed" then
            reason = "the patrol vessel could not take the intercept order"
        else
            reason = (whyCode ~= "" and whyCode or "the intercept could not be launched")
        end
        rec.reason = reason
    end

    local handledByReceipt = (type(A.ReceiptOnTrafficStatus) == "function") and A.ReceiptOnTrafficStatus(rec) or false

    if not rec.ok and not handledByReceipt and not (pend and pend.awaitReceipt == true) then
        local sender = trim((pend and pend.officer) or "Patrol Watch")
        local seed = trim((pend and pend.offseed) or "")
        local title = "Intercept aborted" .. (sec ~= "" and (" in " .. sec) or "")
        local body = "Belay that - " .. reason .. ((pend and trim(pend.targetLabel) ~= "") and (" (" .. trim(pend.targetLabel) .. ")") or "") .. "."
        deliverTrafficNotice(
            title, body, sender, seed, "normal",
            "traffic_abort|" .. (reqtag ~= "" and reqtag or tostring(gameNow(opts))),
            "Report briefly in character that you had to belay the intercept order just acknowledged because no eligible ship or target could carry it out. Do not put the word Governor in the subject.",
            opts
        )
    end
    log("AIC TRAFFIC status ok=" .. tostring(st.ok) .. " why=" .. tostring(st.why or "") .. " req=" .. tostring(st.reqid or "") .. " tag=" .. tostring(st.reqtag or ""))
    return rec
end

function A.TrafficOnEnd(param, opts)
    local st = parseKv(param)
    local S = ensureState()
    local reqid = trim(st.reqid)
    local reqtag = trim(st.reqtag)
    local ev = lower(trim(st.ev))
    if ev == "" then ev = "cancelled" end
    local dedupeKey = (reqid ~= "" and reqid) or reqtag
    if dedupeKey ~= "" and S.ended[dedupeKey] then return nil end
    if dedupeKey ~= "" then S.ended[dedupeKey] = true end
    if ev == "finished" then return nil end

    local prior = (reqid ~= "" and S.reqs[reqid]) or (reqtag ~= "" and S.reqs[reqtag]) or nil
    local patrol = trim(st.patrol ~= "" and st.patrol or (prior and prior.patrol) or "")
    local patrolName = trim(st.patrolname ~= "" and st.patrolname or "")
    local target = trim(st.target ~= "" and st.target or (prior and prior.target) or "")
    local sec = trim(st.sec ~= "" and st.sec or (prior and prior.sec) or "")
    local sender = trim(st.officer ~= "" and st.officer or "Patrol Watch")
    local seed = trim(st.offseed)
    local restored = (trim(st.restored) == "1")

    local patrolLabel = (patrolName ~= "" and patrol ~= "") and (patrolName .. " " .. patrol)
        or (patrolName ~= "" and patrolName or (patrol ~= "" and patrol or "The patrol vessel"))
    local targetPart = (target ~= "") and (" on " .. target) or ""
    local isWaveThrough = (ev == "safepass_skip")
    local whyTxt
    if isWaveThrough then
        whyTxt = "the vessel holds an active safe-passage pact and was waved through"
    elseif ev == "lost" then
        whyTxt = "the target vessel disappeared or docked before hail"
    elseif ev == "bad_params" then
        whyTxt = "the intercept parameters were incomplete"
    elseif ev == "no_halt" then
        whyTxt = "the patrol ended the intercept without halting any vessel"
    else
        whyTxt = "the intercept order was cancelled before contact"
    end
    local restoredTxt = restored and " Previous escort assignment has been restored." or ""
    local body = patrolLabel
        .. (isWaveThrough and " waved through" or " failed to complete the intercept")
        .. targetPart .. (sec ~= "" and (" in " .. sec) or "") .. ": " .. whyTxt .. "." .. restoredTxt
    local title = (isWaveThrough and "Traffic intercept waved through" or "Traffic intercept failed")
        .. (sec ~= "" and (" in " .. sec) or "")

    S.seq = S.seq + 1
    local rec = {
        id = S.seq,
        sid = dedupeKey,
        at = gameNow(opts),
        sector = sec,
        patrol = patrol,
        target = target,
        fac = (prior and prior.fac) or "",
        choice = ev,
        act = isWaveThrough and "safepass_skip" or "failed",
        pursue = 0,
        reldelta = 0.0,
        record = body,
        _preHydrate = (S.ready ~= true) or nil,
    }
    S.list[#S.list + 1] = rec
    trimList(S.list)
    if S.ready then save() end

    deliverTrafficNotice(
        title, body, sender, seed, "normal",
        "traffic_end|" .. (dedupeKey ~= "" and dedupeKey or tostring(gameNow(opts))),
        isWaveThrough
            and "Report briefly in character to your commander that the dispatched traffic intercept waved the vessel through under an active safe-passage pact, using only the facts. Do not put the word Governor in the subject."
            or "Report briefly in character to your commander that the dispatched traffic intercept failed or was cancelled, using only the facts. Do not put the word Governor in the subject.",
        opts
    )
    log("AIC TRAFFIC end req=" .. reqid .. " ev=" .. ev .. " patrol=" .. patrol .. " restored=" .. tostring(restored))
    return rec
end

if RegisterEvent then
    RegisterEvent("AIChat.traffic_stop", function(_, param)
        local stop = parseKv(param)
        pcall(A.TrafficDecideStop, stop)
    end)
    RegisterEvent("AIChat.traffic_gov_cand", function(_, param)
        if tonumber(A.TRAFFIC.mode) ~= 2 then return end
        local q = parseKv(param)
        if trim(q.patrol) == "" or trim(q.target) == "" or trim(q.sector) == "" then return end
        local laws = A.LawsActiveForSector and A.LawsActiveForSector(q.sector) or {}
        if #laws == 0 then return end
        local tenets = readDefensiveTenets()
        if tenets.noBoard then return end
        emitUi("traffic_intercept", {
            patrol = q.patrol,
            target = q.target,
            fac = "",
            sec = q.sector,
            harass = 0,
            pursue = tenets.noPursue and 0 or 1,
            dur = 15,
        })
    end)
    RegisterEvent("AIChat.traffic_status", function(_, param)
        A.TrafficOnStatus(param)
    end)
    RegisterEvent("AIChat.traffic_end", function(_, param)
        A.TrafficOnEnd(param)
    end)
    RegisterEvent("AIChat.open", function()
        A.TrafficSyncCfg()
    end)
    RegisterEvent("AIChat.backend_config", function()
        A.TrafficSyncCfg()
    end)
    RegisterEvent("AIChat.toggles_config", function()
        A.TrafficSyncCfg()
    end)
end

if A.GuardStore then
    A.GuardStore(TOKEN, save, A.TrafficHydrate)
else
    pcall(A.TrafficHydrate)
end

if DebugError then DebugError("[AICHAT][TRAFFIC] aic_traffic.lua loaded") end
