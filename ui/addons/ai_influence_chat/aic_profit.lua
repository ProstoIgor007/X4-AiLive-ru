-- aic_profit.lua - GEMINI SPEC-TRADE-PROFIT-1 S1: rolling 24h/7d operational earnings per
-- player ship and station, station production completions/cancellations/input starvation,
-- isolated buildstorage construction delivery telemetry, #781 GuardStore persistence,
-- trader/manager/governor prompt facts, and S2 read-only getters (A.ProfitView / A.ProfitSummary).

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(m)
    if DebugError then DebugError("[AICHAT][PROFIT] " .. tostring(m)) end
end

local function resolveEnabled()
    return type(A.PROFIT) ~= "table" or A.PROFIT.on ~= false
end

A.PROFIT = A.PROFIT or {
    on = true,
    daySec = 86400,
    weekSec = 604800,
    bucketSec = 3600,
    maxObjects = 240,
}

local TOKEN = "aic_profit"
local BUCKET_SEC = 3600
local DAY_HOURS = 24
local WEEK_HOURS = 168
local MAX_OBJECTS = 240
local MAX_WARES_PER_OBJ = 10
local CARD_SOFT_CAP = 10200

A._profit = A._profit or {
    ready = false,
    hydrated = false,
    loading = false,
    objs = {},
    pending = {},
    dirty = false,
    pollHooked = false,
    lastSaveAt = 0,
}

local WARE_NAMES = {
    advancedcomposites = "Advanced Composites",
    advancedelectronics = "Advanced Electronics",
    antimattercells = "Antimatter Cells",
    antimatterconverters = "Antimatter Converters",
    bofu = "BoFu",
    boGas = "BoGas",
    bogas = "BoGas",
    cheltmeat = "Chelt Meat",
    claytronics = "Claytronics",
    computronicsubstrate = "Computronic Substrate",
    dronecomponents = "Drone Components",
    energycells = "Energy Cells",
    engineparts = "Engine Parts",
    fieldcoils = "Field Coils",
    foodrations = "Food Rations",
    graphene = "Graphene",
    helium = "Helium",
    hullparts = "Hull Parts",
    hydrogen = "Hydrogen",
    ice = "Ice",
    majadust = "Maja Dust",
    majasnails = "Maja Snails",
    meat = "Meat",
    medicalsupplies = "Medical Supplies",
    metallicmicrolattice = "Metallic Microlattice",
    methane = "Methane",
    microchips = "Microchips",
    missilecomponents = "Missile Components",
    nividium = "Nividium",
    nostropoil = "Nostrop Oil",
    ore = "Ore",
    plankton = "Plankton",
    plasmaconductors = "Plasma Conductors",
    proteinpaste = "Protein Paste",
    quantumtubes = "Quantum Tubes",
    refinedmetals = "Refined Metals",
    scanningarrays = "Scanning Arrays",
    scruffinfruits = "Scruffin Fruits",
    shieldcomponents = "Shield Components",
    silicon = "Silicon",
    siliconcarbide = "Silicon Carbide",
    siliconwafers = "Silicon Wafers",
    smartchips = "Smart Chips",
    sojabeans = "Sojabeans",
    sojahusk = "Soja Husk",
    spacefuel = "Spacefuel",
    spaceweed = "Spaceweed",
    spices = "Spices",
    stimulants = "Stimulants",
    sunriseflowers = "Sunrise Flowers",
    superfluidcoolant = "Superfluid Coolant",
    swampplant = "Swamp Plant",
    teladianium = "Teladianium",
    terranmre = "Terran MRE",
    turretcomponents = "Turret Components",
    water = "Water",
    weaponcomponents = "Weapon Components",
    wheat = "Wheat",
}

local function trimStr(s)
    return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function roundCr(v)
    local n = tonumber(v) or 0
    if math.abs(n) < 0.005 then return 0 end
    local r = (n < 0 and -1 or 1) * math.floor(math.abs(n) * 100 + 0.5) / 100
    if math.abs(r - math.floor(r + 0.5)) < 1e-6 then
        return math.floor(r + 0.5)
    end
    return r
end

local function fmtNum(n)
    local r = roundCr(n)
    local sign = r < 0 and "-" or ""
    local absV = math.abs(r)
    local whole = math.floor(absV)
    local frac = absV - whole
    local s = tostring(whole)
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    if frac >= 0.005 then
        local cents = math.floor(frac * 100 + 0.5)
        if cents >= 100 then
            whole = whole + 1
            out = tostring(whole):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
        else
            return sign .. out .. string.format(".%02d", cents)
        end
    end
    return sign .. out
end

local function fmtSigned(n)
    local r = roundCr(n)
    if r > 0 then return "+" .. fmtNum(r) .. " Cr" end
    if r < 0 then return fmtNum(r) .. " Cr" end
    return "0 Cr"
end

local function nowSec()
    local gs = A.GameSeconds and tonumber(A.GameSeconds()) or nil
    if gs and gs > 0 then return math.floor(gs) end
    if GetCurTime then
        local ok, t = pcall(GetCurTime)
        if ok and tonumber(t) and tonumber(t) > 0 then
            return math.floor(tonumber(t))
        end
    end
    return 0
end

local function deepCopy(v, seen)
    if type(v) ~= "table" then return v end
    seen = seen or {}
    if seen[v] then return seen[v] end
    local out = {}
    seen[v] = out
    for k, val in pairs(v) do
        out[deepCopy(k, seen)] = deepCopy(val, seen)
    end
    return out
end

function A.ProfitWareLabel(wid)
    local id = trimStr(wid)
    if id == "" then return "goods" end
    if GetWareData then
        local ok, nm = pcall(GetWareData, id, "name")
        if ok and type(nm) == "string" then
            local c = trimStr(nm)
            if c ~= "" and c:lower() ~= id:lower() then return c end
        end
    end
    if type(A.LawsWareCatalog) == "function" then
        local ok, cat = pcall(A.LawsWareCatalog)
        if ok and type(cat) == "table" then
            for _, row in ipairs(cat) do
                if type(row) == "table" and tostring(row.id or ""):lower() == id:lower() then
                    local c = trimStr(row.name or row.label or "")
                    if c ~= "" and c:lower() ~= id:lower() then return c end
                end
            end
        end
    end
    local known = WARE_NAMES[id] or WARE_NAMES[id:lower()]
    if known then return known end
    local words = id:gsub("_", " "):gsub("(%a)(%w*)", function(a, b) return a:upper() .. b end)
    return trimStr(words) ~= "" and words or "goods"
end

function A.ProfitSyncCfg()
    if AddUITriggeredEvent then
        pcall(AddUITriggeredEvent, "ai_influence", resolveEnabled() and "profit_cfg_1" or "profit_cfg_0")
    end
    return true
end

function A.ProfitEnabled()
    return resolveEnabled()
end

function A.ProfitSetEnabled(v)
    local on = (v ~= false and v ~= 0 and v ~= "0" and v ~= "false")
    A.PROFIT = type(A.PROFIT) == "table" and A.PROFIT or {}
    A.PROFIT.on = on
    if AddUITriggeredEvent then
        pcall(AddUITriggeredEvent, "ai_influence", on and "profit_cfg_1" or "profit_cfg_0")
    end
    return true
end

local function splitCsv(csv)
    local out, seen = {}, {}
    for part in tostring(csv or ""):gmatch("[^,]+") do
        local s = trimStr(part)
        if s ~= "" and not seen[s] then
            seen[s] = true
            out[#out + 1] = s
        end
    end
    return out
end

-- Put |name= LAST on MD->Lua wires so player-typed names containing '|' never corrupt fields.
local function parseWire(param)
    local p = tostring(param or "")
    local i = p:find("|name=", 1, true)
    local head, tailName = p, nil
    if i then
        head = p:sub(1, i - 1)
        tailName = p:sub(i + 6)
    end
    local q = {}
    for pair in (head .. "|"):gmatch("([^|]*)|") do
        if pair ~= "" then
            local eq = pair:find("=", 1, true)
            if eq then
                q[pair:sub(1, eq - 1)] = pair:sub(eq + 1)
            end
        end
    end
    if tailName ~= nil then q.name = tailName end
    return q
end

local function cleanFld(v)
    return trimStr(v):gsub("[|;\n\r]", " ")
end

local function cleanName(v)
    return trimStr(v):gsub("[\n\r]", " ")
end

local function ensureObj(store, id, kind, name, sector, t)
    local key = trimStr(id):upper()
    if key == "" then return nil end
    store.objs = type(store.objs) == "table" and store.objs or {}
    local o = store.objs[key]
    if type(o) ~= "table" then
        o = {
            id = key,
            kind = (kind == "station") and "station" or "ship",
            name = cleanName(name),
            sector = cleanFld(sector),
            owned = true,
            lastAt = tonumber(t) or 0,
            buckets = {},
            buildBuckets = {},
            wares = {},
            starved = {},
        }
        if o.name == "" then o.name = key end
        store.objs[key] = o
    else
        if kind == "station" or kind == "ship" then o.kind = kind end
        local cn = cleanName(name)
        if cn ~= "" then o.name = cn end
        local cs = cleanFld(sector)
        if cs ~= "" then o.sector = cs end
        o.owned = true
        if tonumber(t) and tonumber(t) > (tonumber(o.lastAt) or 0) then
            o.lastAt = tonumber(t)
        end
    end
    o.buckets = type(o.buckets) == "table" and o.buckets or {}
    o.buildBuckets = type(o.buildBuckets) == "table" and o.buildBuckets or {}
    o.wares = type(o.wares) == "table" and o.wares or {}
    o.starved = type(o.starved) == "table" and o.starved or {}
    return o
end

local function pruneObjBuckets(o, curH)
    if type(o) ~= "table" then return end
    local minH = curH - (WEEK_HOURS - 1)
    for _, map in ipairs({ o.buckets, o.buildBuckets }) do
        if type(map) == "table" then
            for h in pairs(map) do
                if (tonumber(h) or -1) < minH then
                    map[h] = nil
                end
            end
        end
    end
    if type(o.wares) == "table" then
        local keys = {}
        for wid, wr in pairs(o.wares) do
            keys[#keys + 1] = {
                wid = wid,
                vol = (tonumber(wr.inc) or 0) + (tonumber(wr.sp) or 0),
                last = tonumber(wr.lastAt) or 0,
            }
        end
        if #keys > MAX_WARES_PER_OBJ then
            table.sort(keys, function(a, b)
                if a.vol ~= b.vol then return a.vol > b.vol end
                return a.last > b.last
            end)
            for idx = MAX_WARES_PER_OBJ + 1, #keys do
                o.wares[keys[idx].wid] = nil
            end
        end
    end
end

local function fmtStorageCr(n)
    local r = roundCr(n)
    if math.abs(r - math.floor(r + 0.5)) < 1e-6 then
        return string.format("%.0f", r)
    end
    return string.format("%.2f", r)
end

local function encodeBuckets(map, withProd)
    local hours = {}
    for h in pairs(type(map) == "table" and map or {}) do
        if tonumber(h) then hours[#hours + 1] = tonumber(h) end
    end
    table.sort(hours)
    local out = {}
    for _, h in ipairs(hours) do
        local b = map[h]
        if type(b) == "table" then
            if withProd then
                out[#out + 1] = string.format("%d:%s:%s:%d:%d",
                    h, fmtStorageCr(b.inc or 0), fmtStorageCr(b.sp or 0),
                    math.floor(tonumber(b.fin) or 0), math.floor(tonumber(b.can) or 0))
            else
                out[#out + 1] = string.format("%d:%s:%s:%d",
                    h, fmtStorageCr(b.inc or 0), fmtStorageCr(b.sp or 0),
                    math.floor(tonumber(b.cnt) or 0))
            end
        end
    end
    return table.concat(out, ";")
end

local function decodeBuckets(raw, withProd)
    local out = {}
    if type(raw) == "table" then
        for h, b in pairs(raw) do
            local hn = tonumber(h)
            if hn and type(b) == "table" then
                if withProd then
                    out[hn] = { inc = tonumber(b.inc) or 0, sp = tonumber(b.sp) or 0, fin = tonumber(b.fin) or 0, can = tonumber(b.can) or 0 }
                else
                    out[hn] = { inc = tonumber(b.inc) or 0, sp = tonumber(b.sp) or 0, cnt = tonumber(b.cnt) or 0 }
                end
            end
        end
        return out
    end
    for item in tostring(raw or ""):gmatch("[^;]+") do
        if withProd then
            local h, inc, sp, fin, can = item:match("^(%d+):([%d%.%-]+):([%d%.%-]+):(%d+):(%d+)$")
            if h then
                out[tonumber(h)] = {
                    inc = tonumber(inc) or 0,
                    sp = tonumber(sp) or 0,
                    fin = tonumber(fin) or 0,
                    can = tonumber(can) or 0,
                }
            end
        else
            local h, inc, sp, cnt = item:match("^(%d+):([%d%.%-]+):([%d%.%-]+):(%d+)$")
            if h then
                out[tonumber(h)] = {
                    inc = tonumber(inc) or 0,
                    sp = tonumber(sp) or 0,
                    cnt = tonumber(cnt) or 0,
                }
            end
        end
    end
    return out
end

local function encodeWares(wares)
    local keys = {}
    for wid in pairs(type(wares) == "table" and wares or {}) do
        keys[#keys + 1] = wid
    end
    table.sort(keys)
    local out = {}
    for _, wid in ipairs(keys) do
        local w = wares[wid]
        if type(w) == "table" then
            out[#out + 1] = string.format("%s:%s:%s:%d",
                cleanFld(wid):gsub(":", ""), fmtStorageCr(w.inc or 0), fmtStorageCr(w.sp or 0), math.floor(tonumber(w.amt) or 0))
        end
    end
    return table.concat(out, ";")
end

local function decodeWares(raw)
    local out = {}
    if type(raw) == "table" then
        for wid, w in pairs(raw) do
            if type(w) == "table" then
                out[wid] = { inc = tonumber(w.inc) or 0, sp = tonumber(w.sp) or 0, amt = tonumber(w.amt) or 0, lastAt = tonumber(w.lastAt) or 0 }
            end
        end
        return out
    end
    for item in tostring(raw or ""):gmatch("[^;]+") do
        local wid, inc, sp, amt = item:match("^([^:]+):([%d%.%-]+):([%d%.%-]+):(%d+)$")
        if wid then
            out[wid] = { inc = tonumber(inc) or 0, sp = tonumber(sp) or 0, amt = tonumber(amt) or 0, lastAt = 0 }
        end
    end
    return out
end

local function decodeObj(key, raw)
    if type(raw) ~= "table" then return nil end
    local o = {
        id = trimStr(raw.id or key):upper(),
        kind = (raw.kind == "station") and "station" or "ship",
        name = trimStr(raw.name or key),
        sector = trimStr(raw.sector or ""),
        owned = (raw.owned ~= false),
        lastAt = tonumber(raw.lastAt) or 0,
        buckets = decodeBuckets(raw.bs ~= nil and raw.bs or raw.buckets, true),
        buildBuckets = decodeBuckets(raw.bbs ~= nil and raw.bbs or raw.buildBuckets, false),
        wares = decodeWares(raw.ws ~= nil and raw.ws or raw.wares),
        starved = type(raw.starved) == "table" and deepCopy(raw.starved) or splitCsv(raw.st or ""),
    }
    if o.id == "" or not o.owned then return nil end
    if o.name == "" then o.name = o.id end
    return o
end

local function encodeStore(store)
    local maxObj = (type(A.PROFIT) == "table" and tonumber(A.PROFIT.maxObjects)) or MAX_OBJECTS
    local list = {}
    local maxT = 0
    for k, o in pairs(type(store.objs) == "table" and store.objs or {}) do
        if type(o) == "table" and o.owned ~= false then
            local t = tonumber(o.lastAt) or 0
            if t > maxT then maxT = t end
            list[#list + 1] = { key = k, o = o, t = t }
        end
    end
    table.sort(list, function(a, b)
        if a.t ~= b.t then return a.t > b.t end
        return tostring(a.key) < tostring(b.key)
    end)
    local curH = math.floor(math.max(maxT, nowSec()) / BUCKET_SEC)
    local card = A.NewCard and A.NewCard() or {}
    card.v = 1
    card.objs = {}
    local limit = math.min(#list, maxObj)
    local approxBytes = 64
    for i = 1, limit do
        local entry = list[i]
        local o = entry.o
        pruneObjBuckets(o, curH)
        local rec = {
            id = o.id,
            kind = o.kind,
            name = o.name,
            sector = o.sector,
            lastAt = tonumber(o.lastAt) or 0,
            bs = encodeBuckets(o.buckets, true),
            bbs = encodeBuckets(o.buildBuckets, false),
            ws = encodeWares(o.wares),
            st = table.concat(o.starved or {}, ","),
        }
        local rowEst = 120 + #rec.id + #rec.name + #rec.sector + #rec.bs + #rec.bbs + #rec.ws + #rec.st
        if approxBytes + rowEst > CARD_SOFT_CAP and i > 1 then
            break
        end
        approxBytes = approxBytes + rowEst
        card.objs[entry.key] = rec
    end
    return card
end

local function applyParsedEvent(store, ev)
    if type(store) ~= "table" or type(ev) ~= "table" then return false end
    local op = tostring(ev.op or "")
    local id = trimStr(ev.obj):upper()
    if id == "" then return false end
    local t = tonumber(ev.t) or nowSec()
    if t <= 0 then t = 1 end
    local h = math.floor(t / BUCKET_SEC)

    if op == "prune" then
        if type(store.objs) == "table" then
            store.objs[id] = nil
        end
        store.pruned = type(store.pruned) == "table" and store.pruned or {}
        store.pruned[id] = t
        return true
    end

    local o = ensureObj(store, id, ev.kind, ev.name, ev.sec, t)
    if not o then return false end
    if type(store.pruned) == "table" then store.pruned[id] = nil end

    if op == "trade" then
        local cr = tonumber(ev.cr) or 0
        if cr <= 0 then return false end
        local b = o.buckets[h] or { inc = 0, sp = 0, fin = 0, can = 0 }
        o.buckets[h] = b
        if ev.dir == "income" then
            b.inc = roundCr((tonumber(b.inc) or 0) + cr)
        elseif ev.dir == "spend" then
            b.sp = roundCr((tonumber(b.sp) or 0) + cr)
        else
            return false
        end
        local wid = trimStr(ev.ware)
        local amt = math.max(0, math.floor(tonumber(ev.amt) or 0))
        if wid ~= "" then
            local wr = o.wares[wid] or { inc = 0, sp = 0, amt = 0, lastAt = 0 }
            o.wares[wid] = wr
            if ev.dir == "income" then wr.inc = roundCr((tonumber(wr.inc) or 0) + cr) else wr.sp = roundCr((tonumber(wr.sp) or 0) + cr) end
            wr.amt = (tonumber(wr.amt) or 0) + amt
            if t > (tonumber(wr.lastAt) or 0) then wr.lastAt = t end
        end
        pruneObjBuckets(o, h)
        return true
    elseif op == "build_delivery" then
        local cr = tonumber(ev.cr) or 0
        if cr <= 0 then return false end
        local b = o.buildBuckets[h] or { inc = 0, sp = 0, cnt = 0 }
        o.buildBuckets[h] = b
        if ev.dir == "income" then
            b.inc = roundCr((tonumber(b.inc) or 0) + cr)
        elseif ev.dir == "spend" then
            b.sp = roundCr((tonumber(b.sp) or 0) + cr)
        else
            return false
        end
        b.cnt = (tonumber(b.cnt) or 0) + 1
        pruneObjBuckets(o, h)
        return true
    elseif op == "prod_fin" then
        o.kind = "station"
        local b = o.buckets[h] or { inc = 0, sp = 0, fin = 0, can = 0 }
        o.buckets[h] = b
        b.fin = (tonumber(b.fin) or 0) + 1
        if ev.starved ~= nil then
            o.starved = splitCsv(ev.starved)
        end
        pruneObjBuckets(o, h)
        return true
    elseif op == "prod_can" then
        o.kind = "station"
        local b = o.buckets[h] or { inc = 0, sp = 0, fin = 0, can = 0 }
        o.buckets[h] = b
        local cnt = math.max(1, math.floor(tonumber(ev.cnt) or 1))
        b.can = (tonumber(b.can) or 0) + cnt
        if ev.starved ~= nil then
            o.starved = splitCsv(ev.starved)
        end
        pruneObjBuckets(o, h)
        return true
    elseif op == "prod_starved" then
        o.kind = "station"
        o.starved = splitCsv(ev.starved or "")
        pruneObjBuckets(o, h)
        return true
    end
    return false
end

function A.ProfitMerge(stored, pending)
    local merged = { objs = {}, pruned = {} }
    if type(stored) == "table" and type(stored.objs) == "table" then
        for k, raw in pairs(stored.objs) do
            local dec = decodeObj(k, raw)
            if dec then
                merged.objs[dec.id] = dec
            end
        end
    end
    for _, ev in ipairs(type(pending) == "table" and pending or {}) do
        applyParsedEvent(merged, ev)
    end
    return merged
end

local function persistStore()
    local S = A._profit
    if not (S and S.hydrated and A.StoreCard) then return false end
    local card = encodeStore(S)
    A.StoreCard(TOKEN, card)
    S.dirty = false
    S.lastSaveAt = nowSec()
    return true
end

function A.ProfitHydrate(force)
    local S = A._profit
    if S.loading or (S.hydrated and not force) then return false end
    if not A.LoadCard then
        S.hydrated = true
        S.ready = true
        A.ProfitSyncCfg()
        return true
    end
    S.loading = true
    A.LoadCard(TOKEN, function(card)
        local merged = A.ProfitMerge(card, S.pending)
        S.objs = merged.objs or {}
        local hadPending = #(S.pending or {}) > 0
        S.pending = {}
        S.loading = false
        S.hydrated = true
        S.ready = true
        if hadPending or S.dirty then
            persistStore()
        end
        A.ProfitSyncCfg()
    end)
    return true
end

local function emptyView(id)
    return {
        available = false,
        id = trimStr(id):upper(),
        day = { income = 0, spend = 0, profit = 0 },
        week = { income = 0, spend = 0, profit = 0 },
        production = { finished = 0, cancelled = 0, starved = {} },
        buildstorage = {
            day = { income = 0, spend = 0, deliveries = 0 },
            week = { income = 0, spend = 0, deliveries = 0 },
        },
        topWares = {},
    }
end

local function buildObjectView(o, refNow, strictNow)
    if type(o) ~= "table" or o.owned == false then return nil end
    local n = tonumber(refNow)
    if not n or n <= 0 then
        n = nowSec()
    end
    if not strictNow and (tonumber(o.lastAt) or 0) > n then
        n = tonumber(o.lastAt) or 0
    end
    if n <= 0 then
        n = tonumber(o.lastAt) or 0
    end
    local curH = math.floor(n / BUCKET_SEC)
    local dayMinH = curH - (DAY_HOURS - 1)
    local weekMinH = curH - (WEEK_HOURS - 1)

    local dInc, dSp, wInc, wSp, wFin, wCan = 0, 0, 0, 0, 0, 0
    for h, b in pairs(o.buckets or {}) do
        local hn = tonumber(h)
        if hn and hn <= curH then
            local inc = tonumber(b.inc) or 0
            local sp = tonumber(b.sp) or 0
            local fin = tonumber(b.fin) or 0
            local can = tonumber(b.can) or 0
            if hn >= weekMinH then
                wInc = wInc + inc
                wSp = wSp + sp
                wFin = wFin + fin
                wCan = wCan + can
            end
            if hn >= dayMinH then
                dInc = dInc + inc
                dSp = dSp + sp
            end
        end
    end

    local bdInc, bdSp, bdCnt, bwInc, bwSp, bwCnt = 0, 0, 0, 0, 0, 0
    for h, b in pairs(o.buildBuckets or {}) do
        local hn = tonumber(h)
        if hn and hn <= curH then
            local inc = tonumber(b.inc) or 0
            local sp = tonumber(b.sp) or 0
            local cnt = tonumber(b.cnt) or 0
            if hn >= weekMinH then
                bwInc = bwInc + inc
                bwSp = bwSp + sp
                bwCnt = bwCnt + cnt
            end
            if hn >= dayMinH then
                bdInc = bdInc + inc
                bdSp = bdSp + sp
                bdCnt = bdCnt + cnt
            end
        end
    end

    local starved = {}
    for _, wid in ipairs(o.starved or {}) do
        local s = trimStr(wid)
        if s ~= "" then starved[#starved + 1] = s end
    end

    local topW = {}
    for wid, wr in pairs(o.wares or {}) do
        topW[#topW + 1] = {
            id = wid,
            label = A.ProfitWareLabel(wid),
            income = roundCr(wr.inc or 0),
            spend = roundCr(wr.sp or 0),
            amount = math.floor(tonumber(wr.amt) or 0),
        }
    end
    table.sort(topW, function(a, b)
        local va = a.income + a.spend
        local vb = b.income + b.spend
        if va ~= vb then return va > vb end
        return a.id < b.id
    end)
    while #topW > 4 do table.remove(topW) end

    dInc, dSp = roundCr(dInc), roundCr(dSp)
    wInc, wSp = roundCr(wInc), roundCr(wSp)
    return {
        available = true,
        id = o.id,
        kind = o.kind,
        name = o.name,
        sector = o.sector,
        updatedAt = tonumber(o.lastAt) or 0,
        day = { income = dInc, spend = dSp, profit = roundCr(dInc - dSp) },
        week = { income = wInc, spend = wSp, profit = roundCr(wInc - wSp) },
        production = { finished = math.floor(wFin), cancelled = math.floor(wCan), starved = starved },
        buildstorage = {
            day = { income = roundCr(bdInc), spend = roundCr(bdSp), deliveries = math.floor(bdCnt) },
            week = { income = roundCr(bwInc), spend = roundCr(bwSp), deliveries = math.floor(bwCnt) },
        },
        topWares = topW,
    }
end

local function effectiveNow(S, nowOverride)
    if tonumber(nowOverride) then return tonumber(nowOverride) end
    local t = nowSec()
    if t > 0 then return t end
    local latest = 0
    for _, o in pairs(S.objs or {}) do
        if type(o) == "table" and (tonumber(o.lastAt) or 0) > latest then
            latest = tonumber(o.lastAt) or 0
        end
    end
    return latest
end

-- S2 Read-Only Getter (CONTRACT PROPOSED #6)
function A.ProfitView(objectId, nowOverride)
    local key = trimStr(objectId):upper()
    if not resolveEnabled() or not (A._profit and A._profit.hydrated) or key == "" then
        return emptyView(key)
    end
    local o = A._profit.objs and A._profit.objs[key]
    local view = buildObjectView(o, effectiveNow(A._profit, nowOverride), tonumber(nowOverride) ~= nil)
    return view or emptyView(key)
end

-- S2 Summary Getter (optional UI list for ships/stations; fog-of-war: player-owned only)
function A.ProfitSummary(opts, nowOverride)
    if not resolveEnabled() or not (A._profit and A._profit.hydrated) then
        return { available = false, objects = {} }
    end
    opts = type(opts) == "table" and opts or {}
    local wantKind = trimStr(opts.kind):lower()
    local wantSec = trimStr(opts.sector):lower()
    local refNow = effectiveNow(A._profit, nowOverride)
    local strictNow = tonumber(nowOverride) ~= nil
    local out = {}
    for _, o in pairs(A._profit.objs or {}) do
        if type(o) == "table" and o.owned ~= false then
            local okKind = (wantKind == "" or tostring(o.kind or ""):lower() == wantKind)
            local okSec = (wantSec == "" or tostring(o.sector or ""):lower() == wantSec)
            if okKind and okSec then
                local v = buildObjectView(o, refNow, strictNow)
                if v then out[#out + 1] = v end
            end
        end
    end
    table.sort(out, function(a, b)
        if a.week.profit ~= b.week.profit then return a.week.profit > b.week.profit end
        return a.id < b.id
    end)
    return { available = true, objects = out }
end

function A.ProfitOnEvent(param)
    if not resolveEnabled() then return false end
    local S = A._profit
    local ev = parseWire(param)
    if trimStr(ev.obj) == "" or trimStr(ev.op) == "" then return false end
    if not S.hydrated then
        S.pending[#S.pending + 1] = ev
        if not S.loading then
            A.ProfitHydrate()
        end
        return true
    end
    if applyParsedEvent(S, ev) then
        S.dirty = true
        persistStore()
        return true
    end
    return false
end

local function hasActivity(v, includeProd)
    if not (type(v) == "table" and v.available) then return false end
    if (v.week.income or 0) > 0 or (v.week.spend or 0) > 0 or (v.buildstorage.week.deliveries or 0) > 0 then
        return true
    end
    if includeProd and ((v.production.finished or 0) > 0 or (v.production.cancelled or 0) > 0 or #(v.production.starved or {}) > 0) then
        return true
    end
    return false
end

local function starvedLabels(starvedIds)
    local labels = {}
    for _, wid in ipairs(starvedIds or {}) do
        labels[#labels + 1] = A.ProfitWareLabel(wid)
    end
    return table.concat(labels, ", ")
end

local function wareHighlight(topWares)
    local parts = {}
    for i = 1, math.min(3, #(topWares or {})) do
        local w = topWares[i]
        parts[#parts + 1] = w.label
    end
    return table.concat(parts, ", ")
end

-- Conversation prompt facts for player freighter/trader captains and player station managers.
function A.ProfitPromptBlock(ctx, _said, nowOverride)
    if not resolveEnabled() or not (A._profit and A._profit.hydrated) then return "" end
    if type(ctx) ~= "table" or ctx.courier or tostring(ctx.real_facid or "") ~= "player" then return "" end
    local role = tostring(ctx.role or ""):lower()
    if role == "manager" then
        local stId = (type(A._stnHere) == "table" and trimStr(A._stnHere.s) ~= "" and A._stnHere.s) or ctx.npc_shipid
        local v = A.ProfitView(stId, nowOverride)
        if not hasActivity(v, true) then return "" end
        local parts = {
            string.format(" YOUR STATION'S EARNINGS & PRODUCTION (%s, from the ledger - answer from THESE figures; you report facts and never claim credits or prices moved):",
                v.name),
            string.format("24h %s (sales %s Cr, buys %s Cr); 7d %s (sales %s Cr, buys %s Cr).",
                fmtSigned(v.day.profit), fmtNum(v.day.income), fmtNum(v.day.spend),
                fmtSigned(v.week.profit), fmtNum(v.week.income), fmtNum(v.week.spend)),
        }
        if (v.production.finished or 0) > 0 or (v.production.cancelled or 0) > 0 or #(v.production.starved or {}) > 0 then
            local pText = string.format("Production (7d): %d finished, %d cancelled", v.production.finished, v.production.cancelled)
            if #(v.production.starved or {}) > 0 then
                pText = pText .. "; modules stalled waiting for inputs: " .. starvedLabels(v.production.starved)
            end
            parts[#parts + 1] = pText .. "."
        end
        if (v.buildstorage.week.deliveries or 0) > 0 then
            parts[#parts + 1] = string.format("Construction storage (kept separate from operating profit): 7d %s Cr across %d deliveries.",
                fmtNum(v.buildstorage.week.spend), v.buildstorage.week.deliveries)
        end
        if (v.week.profit or 0) < 0 then
            parts[#parts + 1] = "Margin warning: net loss over the last 7 days; only the commander may adjust buy/sell prices."
        elseif (v.week.income or 0) > 0 and (v.week.profit or 0) <= ((v.week.income or 0) * 0.1) then
            parts[#parts + 1] = "Margin note: thin operating margins; prices stay the commander's decision."
        end
        return table.concat(parts, " ")
    end

    local shipId = trimStr(ctx.npc_shipid)
    if shipId == "" then return "" end
    local v = A.ProfitView(shipId, nowOverride)
    if not hasActivity(v, false) then return "" end
    local parts = {
        string.format(" YOUR VESSEL'S TRADE EARNINGS (%s, from your ship's ledger - report ONLY from THESE figures):", v.name),
        string.format("24h %s (sales %s Cr, purchases %s Cr); 7d %s (sales %s Cr, purchases %s Cr).",
            fmtSigned(v.day.profit), fmtNum(v.day.income), fmtNum(v.day.spend),
            fmtSigned(v.week.profit), fmtNum(v.week.income), fmtNum(v.week.spend)),
    }
    local wl = wareHighlight(v.topWares)
    if wl ~= "" then
        parts[#parts + 1] = "Main traded wares: " .. wl .. "."
    end
    if (v.buildstorage.week.deliveries or 0) > 0 then
        parts[#parts + 1] = string.format("Construction site runs (separate from trading): %d deliveries (%s Cr).",
            v.buildstorage.week.deliveries, fmtNum(v.buildstorage.week.income))
    end
    return table.concat(parts, " ")
end

-- Governor review prompt facts (nil when empty or OFF so gov_baseline.json parity holds byte for byte).
function A.ProfitGovernorBlock(sectorsStr, nowOverride)
    if not resolveEnabled() or not (A._profit and A._profit.hydrated) then return nil end
    local wanted = {}
    for _, sec in ipairs(splitCsv(sectorsStr)) do
        wanted[sec:lower()] = true
    end
    if not next(wanted) then return nil end

    local refNow = effectiveNow(A._profit, nowOverride)
    local rows = {}
    for _, o in pairs(A._profit.objs or {}) do
        if type(o) == "table" and o.owned ~= false and o.kind == "station" and wanted[trimStr(o.sector):lower()] then
            local v = buildObjectView(o, refNow, tonumber(nowOverride) ~= nil)
            if hasActivity(v, true) then
                rows[#rows + 1] = v
            end
        end
    end
    if #rows == 0 then return nil end

    table.sort(rows, function(a, b)
        local al = a.week.profit < 0 and 0 or 1
        local bl = b.week.profit < 0 and 0 or 1
        if al ~= bl then return al < bl end
        local as = #(a.production.starved or {}) > 0 and 0 or 1
        local bs = #(b.production.starved or {}) > 0 and 0 or 1
        if as ~= bs then return as < bs end
        if a.week.profit ~= b.week.profit then return a.week.profit < b.week.profit end
        return a.id < b.id
    end)

    local lines = {
        "\n\nSTATION EARNINGS & PRODUCTION (governed sectors, engine trade/production ledger - flag unprofitable or starved stations in your report; construction deliveries stay separate):",
    }
    for i = 1, math.min(6, #rows) do
        local v = rows[i]
        local tag = (v.week.profit < 0) and " [UNPROFITABLE]" or ""
        local prodNote = ""
        if (v.production.finished or 0) > 0 or (v.production.cancelled or 0) > 0 or #(v.production.starved or {}) > 0 then
            prodNote = string.format("; prod 7d: %d done, %d cancelled", v.production.finished, v.production.cancelled)
            if #(v.production.starved or {}) > 0 then
                prodNote = prodNote .. " (starved: " .. starvedLabels(v.production.starved) .. ")"
            end
        end
        local bsNote = ""
        if (v.buildstorage.week.deliveries or 0) > 0 then
            bsNote = string.format("; construction: %s Cr/%d deliv", fmtNum(v.buildstorage.week.spend), v.buildstorage.week.deliveries)
        end
        lines[#lines + 1] = string.format("- %s (%s, %s)%s: 24h %s, 7d %s (in %s / out %s Cr)%s%s",
            v.name, v.id, v.sector ~= "" and v.sector or "Unknown sector", tag,
            fmtSigned(v.day.profit), fmtSigned(v.week.profit),
            fmtNum(v.week.income), fmtNum(v.week.spend), prodNote, bsNote)
    end
    return table.concat(lines, "\n")
end

if RegisterEvent then
    RegisterEvent("AIChat.trade_profit", function(_, param)
        A.ProfitOnEvent(param)
    end)
    if not A._profit.pollHooked then
        A._profit.pollHooked = true
        RegisterEvent("AIChat.poll", function()
            if not (A._profit.hydrated or A._profit.loading) then
                A.ProfitHydrate()
            end
        end)
    end
    RegisterEvent("AIChat.open", function()
        if not (A._profit.hydrated or A._profit.loading) then
            A.ProfitHydrate()
        end
        A.ProfitSyncCfg()
    end)
    RegisterEvent("AIChat.backend_config", function()
        if not (A._profit.hydrated or A._profit.loading) then
            A.ProfitHydrate()
        end
        A.ProfitSyncCfg()
    end)
    RegisterEvent("AIChat.toggles_config", function()
        if not (A._profit.hydrated or A._profit.loading) then
            A.ProfitHydrate()
        end
        A.ProfitSyncCfg()
    end)
end

if A.GuardStore then A.GuardStore(TOKEN, persistStore, A.ProfitHydrate) end

if DebugError then DebugError("[AICHAT][PROFIT] aic_profit.lua loaded") end
