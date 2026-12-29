-- aic_war_ledger.lua - SPEC-WAR-LEDGER-1 S1: per-war loss ledger, getters, council/SITREP facts, weekly News.
--
-- MD (md/aic_war_ledger.xml) tracks open wars (player + 22 council realms, relation <= -0.1 open / > -0.1 close),
-- watches assets of warring factions via Pattern-1 1-faction/s spread + shipyard build_finished, and flushes
-- class-weighted losses (XL 4, L 3, M 2, S 1, station 6; military vs civilian split).
-- Reuses POLITICAL > COUNCILS master switch (A.STRAT_CFG.enabled / strat_mode): no extra toggle.
-- Read-only getters: A.WarLedger(facA, facB) and A.WarLedgers(), with fog of war enforced inside the getters.
-- Its own file: aic_uix.lua / aic_strategy.lua are near/past size limits. ASCII only.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][WARLEDGER] " .. tostring(m)) end end

A.WAR_LEDGER_V = 1
A.WAR_LEDGER_HISTORY = 30
A.WAR_LEDGER_NEWS_H = 168   -- one game week in hours (weekly war correspondence)
local TOKEN = "aic_war_ledger"

local function ensureState()
    if type(A._warLedger) ~= "table" then
        A._warLedger = { open = {}, history = {}, ready = false, hydrating = false }
    end
    if type(A._warLedger.open) ~= "table" then A._warLedger.open = {} end
    if type(A._warLedger.history) ~= "table" then A._warLedger.history = {} end
    return A._warLedger
end
ensureState()

local function trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
local function int(v) return math.max(0, math.floor(tonumber(v) or 0)) end

local function gameNow()
    local ok, t = pcall(function() return A.GameSeconds and A.GameSeconds() end)
    if ok and tonumber(t) then return math.floor(tonumber(t)) end
    local okC, gt = pcall(function() return GetCurTime and GetCurTime() end)
    if okC and tonumber(gt) then return math.floor(tonumber(gt)) end
    return 0
end

local function gameDay()
    local ok, d = pcall(function() return A.GameDay and A.GameDay() end)
    if ok and tonumber(d) then return tonumber(d) end
    return math.floor(gameNow() / 3600)
end

local function facName(id)
    id = tostring(id or "")
    if id == "player" then return "your realm" end
    if A.FactionName then
        local ok, n = pcall(A.FactionName, id)
        if ok and type(n) == "string" and n ~= "" then return n end
    end
    return id
end

local function pairKey(a, b)
    a, b = trim(a):lower(), trim(b):lower()
    if a == "" or b == "" or a == b then return nil end
    if a < b then return a .. "|" .. b, a, b, false end
    return b .. "|" .. a, b, a, true
end

local function emptySide()
    return { score = 0, mil = 0, civ = 0, stations = 0, xl = 0, l = 0, m = 0, s = 0 }
end

local function copySide(s)
    s = type(s) == "table" and s or {}
    return {
        score = int(s.score),
        mil = int(s.mil),
        civ = int(s.civ),
        stations = int(s.stations),
        xl = int(s.xl),
        l = int(s.l),
        m = int(s.m),
        s = int(s.s),
    }
end

local function copyEntry(e)
    if type(e) ~= "table" then return nil end
    return {
        key = e.key,
        aFac = tostring(e.aFac or ""),
        bFac = tostring(e.bFac or ""),
        since = int(e.since),
        closed = (e.closed and e.closed ~= false) and int(e.closed) or false,
        at = int(e.at),
        newsWeek = int(e.newsWeek),
        newsClosed = e.newsClosed == true,
        a = copySide(e.a),
        b = copySide(e.b),
    }
end

local function totalLosses(e)
    if type(e) ~= "table" then return 0 end
    local a, b = e.a or {}, e.b or {}
    return int(a.mil) + int(a.civ) + int(a.stations) + int(b.mil) + int(b.civ) + int(b.stations)
end

local function councilsOn()
    return not (type(A.STRAT_CFG) == "table" and A.STRAT_CFG.enabled == false)
end

function A.WarLedgerResetForTest(ready)
    A._warLedger = { open = {}, history = {}, ready = ready == true, hydrating = false }
end

-- ---------------------------------------------------------------- #781 guarded persistence
local function save()
    local S = ensureState()
    if not (A.StoreCard and A.NewCard) then return false end
    local c = A.NewCard()
    c.wlV = A.WAR_LEDGER_V
    c.open = {}
    for k, e in pairs(S.open) do
        local ce = copyEntry(e)
        if ce then c.open[k] = ce end
    end
    c.history = {}
    for _, e in ipairs(S.history) do
        local ce = copyEntry(e)
        if ce then c.history[#c.history + 1] = ce end
    end
    return A.StoreCard(TOKEN, c)
end

local function trimHistory(list)
    while #list > A.WAR_LEDGER_HISTORY do table.remove(list, 1) end
end

local function newerOrHeavier(cand, cur)
    if not cur then return true end
    local cw, nw = totalLosses(cur), totalLosses(cand)
    if int(cand.at) ~= int(cur.at) then return int(cand.at) > int(cur.at) end
    return nw >= cw
end

function A.WarLedgerMerge(S, card)
    S = type(S) == "table" and S or ensureState()
    local earlyOpen = type(S.open) == "table" and S.open or {}
    local earlyHist = type(S.history) == "table" and S.history or {}

    local open = {}
    if type(card) == "table" and type(card.open) == "table" then
        for k, e in pairs(card.open) do
            local ce = copyEntry(e)
            if ce and ce.aFac ~= "" and ce.bFac ~= "" then
                local pk = pairKey(ce.aFac, ce.bFac)
                if pk then ce.key = pk; open[pk] = ce end
            end
        end
    end
    for k, e in pairs(earlyOpen) do
        local ce = copyEntry(e)
        if ce and ce.aFac ~= "" and ce.bFac ~= "" then
            local pk = pairKey(ce.aFac, ce.bFac) or k
            ce.key = pk
            if newerOrHeavier(ce, open[pk]) then
                if open[pk] then
                    ce.newsWeek = math.max(int(ce.newsWeek), int(open[pk].newsWeek))
                end
                open[pk] = ce
            end
        end
    end

    local hist, seenH = {}, {}
    local function addHist(e)
        local ce = copyEntry(e)
        if not ce or ce.aFac == "" or ce.bFac == "" then return end
        local pk = pairKey(ce.aFac, ce.bFac)
        if not pk then return end
        ce.key = pk
        local hk = pk .. "@" .. tostring(ce.since) .. ":" .. tostring(ce.closed or 0)
        if not seenH[hk] then
            seenH[hk] = #hist + 1
            hist[#hist + 1] = ce
            if open[pk] and int(open[pk].since) == int(ce.since) and ce.closed then
                open[pk] = nil
            end
        end
    end
    if type(card) == "table" and type(card.history) == "table" then
        for _, e in ipairs(card.history) do addHist(e) end
    end
    for _, e in ipairs(earlyHist) do addHist(e) end
    trimHistory(hist)

    S.open = open
    S.history = hist
    S.ready = true
    return S
end

function A.WarLedgerHydrate()
    local S = ensureState()
    if S.hydrating or not A.LoadCard then return end
    S.hydrating = true
    A.LoadCard(TOKEN, function(card)
        A.WarLedgerMerge(S, card)
        local nOpen = 0
        for _ in pairs(S.open) do nOpen = nOpen + 1 end
        log("war ledgers restored: " .. nOpen .. " open, " .. #S.history .. " historical")
    end)
end

-- ---------------------------------------------------------------- MD wire parsing & updates
function A.WarLedgerParse(param)
    local out = {}
    for rec in tostring(param or ""):gmatch("[^%^]+") do
        if rec:find("%S") then
            local p = {}
            for pair in rec:gmatch("([^|]+)") do
                local k, v = pair:match("^([^=]+)=(.*)$")
                if k then p[k] = v end
            end
            local op = trim(p.op or "sync"):lower()
            local pk, ca, cb, flipped = pairKey(p.a, p.b)
            if pk and (op == "open" or op == "sync" or op == "close") then
                local sa = {
                    score = int(p.sa), mil = int(p.ma), civ = int(p.ca), stations = int(p.xa),
                    xl = int(p.xla), l = int(p.la), m = int(p.m2a), s = int(p.s2a),
                }
                local sb = {
                    score = int(p.sb), mil = int(p.mb), civ = int(p.cb), stations = int(p.xb),
                    xl = int(p.xlb), l = int(p.lb), m = int(p.m2b), s = int(p.s2b),
                }
                if flipped then sa, sb = sb, sa end
                local cl = tonumber(p.closed)
                out[#out + 1] = {
                    op = op,
                    key = pk,
                    aFac = ca,
                    bFac = cb,
                    since = int(p.since),
                    closed = (op == "close" or (cl and cl > 0)) and math.max(0, math.floor(cl or 0)) or false,
                    at = int(p.at),
                    a = sa,
                    b = sb,
                }
            end
        end
    end
    return out
end

-- ---------------------------------------------------------------- readable summaries & weekly News
function A.WarLedgerSideWords(side)
    side = type(side) == "table" and side or {}
    local mil, civ, st = int(side.mil), int(side.civ), int(side.stations)
    local score = int(side.score)
    local clsBits = {}
    if int(side.xl) > 0 then clsBits[#clsBits + 1] = int(side.xl) .. " XL" end
    if int(side.l) > 0 then clsBits[#clsBits + 1] = int(side.l) .. " L" end
    if int(side.m) > 0 then clsBits[#clsBits + 1] = int(side.m) .. " M" end
    if int(side.s) > 0 then clsBits[#clsBits + 1] = int(side.s) .. " S" end
    local parts = {}
    if mil > 0 then
        local w = mil .. (mil == 1 and " warship" or " warships")
        if #clsBits > 0 and civ == 0 then w = w .. " (" .. table.concat(clsBits, ", ") .. ")" end
        parts[#parts + 1] = w
    end
    if civ > 0 then
        local c = civ .. (civ == 1 and " civilian ship" or " civilian ships")
        parts[#parts + 1] = c
    end
    if st > 0 then
        parts[#parts + 1] = st .. (st == 1 and " station" or " stations")
    end
    if #parts == 0 then return "no losses yet [score 0]" end
    local clsTail = (civ > 0 and #clsBits > 0) and (" (" .. table.concat(clsBits, ", ") .. ")") or ""
    return table.concat(parts, ", ") .. clsTail .. " [score " .. score .. "]"
end

function A.WarLedgerNewsCheck(entry, nowSec)
    if type(entry) ~= "table" or not councilsOn() or not A.AddWorldEvent then return false end
    if totalLosses(entry) <= 0 then return false end
    nowSec = tonumber(nowSec) or gameNow()
    local na, nb = facName(entry.aFac), facName(entry.bFac)
    local wa = A.WarLedgerSideWords(entry.a)
    local wb = A.WarLedgerSideWords(entry.b)
    if entry.aFac == "player" then na = "Player Forces" end
    if entry.bFac == "player" then nb = "Player Forces" end

    if entry.closed and entry.closed ~= false then
        if entry.newsClosed then return false end
        entry.newsClosed = true
        local msg = "War ledger closed (" .. na .. " vs " .. nb .. "): " .. na .. " lost " .. wa .. "; " .. nb .. " lost " .. wb .. "."
        A._worldEvents = A.AddWorldEvent(A._worldEvents or {}, "combat", na, nb, msg, gameDay(), {
            af = entry.aFac, bf = entry.bFac, vis = "public",
        })
        if A.PersistWorldEvents then pcall(A.PersistWorldEvents) end
        return true
    end

    local elapsedH = math.max(0, (nowSec - int(entry.since)) / 3600)
    local week = math.floor(elapsedH / A.WAR_LEDGER_NEWS_H)
    if week >= 1 and week > int(entry.newsWeek) then
        entry.newsWeek = week
        local msg = "Week " .. week .. " of the " .. na .. "-" .. nb .. " war: " .. na .. " lost " .. wa .. "; " .. nb .. " lost " .. wb .. "."
        A._worldEvents = A.AddWorldEvent(A._worldEvents or {}, "combat", na, nb, msg, gameDay(), {
            af = entry.aFac, bf = entry.bFac, vis = "public",
        })
        if A.PersistWorldEvents then pcall(A.PersistWorldEvents) end
        return true
    end
    return false
end

function A.WarLedgerApply(records, nowSec)
    local S = ensureState()
    if type(records) ~= "table" or #records == 0 then return 0 end
    nowSec = tonumber(nowSec) or gameNow()
    local applied = 0
    for _, rec in ipairs(records) do
        if type(rec) == "table" and rec.key and rec.aFac ~= "" and rec.bFac ~= "" then
            local prev = S.open[rec.key]
            if rec.op == "close" then
                local closedEntry = copyEntry(rec)
                if prev then
                    closedEntry.newsWeek = math.max(int(closedEntry.newsWeek), int(prev.newsWeek))
                    closedEntry.newsClosed = prev.newsClosed == true
                    if totalLosses(prev) > totalLosses(closedEntry) then
                        closedEntry.a = copySide(prev.a)
                        closedEntry.b = copySide(prev.b)
                    end
                    if closedEntry.since == 0 then closedEntry.since = int(prev.since) end
                end
                if not closedEntry.closed or closedEntry.closed == false or closedEntry.closed == 0 then
                    closedEntry.closed = math.max(1, nowSec)
                end
                S.open[rec.key] = nil
                S.history[#S.history + 1] = closedEntry
                trimHistory(S.history)
                A.WarLedgerNewsCheck(closedEntry, nowSec)
                applied = applied + 1
            else
                local entry = copyEntry(rec)
                entry.closed = false
                if prev then
                    entry.newsWeek = math.max(int(entry.newsWeek), int(prev.newsWeek))
                    if entry.since == 0 then entry.since = int(prev.since) end
                end
                if entry.at == 0 then entry.at = nowSec end
                S.open[rec.key] = entry
                A.WarLedgerNewsCheck(entry, nowSec)
                applied = applied + 1
            end
        end
    end
    if applied > 0 then save() end
    return applied
end

-- ---------------------------------------------------------------- fog of war & read-only getters (CONTRACT PROPOSED)
local function factionKnownSet()
    local known = { player = true }
    if A.GovernmentRealms then
        local okR, realms = pcall(A.GovernmentRealms)
        if okR and type(realms) == "table" then
            for _, r in ipairs(realms) do
                if type(r) == "table" and r.id then known[tostring(r.id)] = true end
            end
        end
    end
    if A.HubFactions then
        local okH, realms = pcall(A.HubFactions)
        if okH and type(realms) == "table" then
            for _, r in ipairs(realms) do
                if type(r) == "table" and r.id then known[tostring(r.id)] = true end
            end
        end
    end
    for _, r in ipairs(type(A._relCache) == "table" and A._relCache or {}) do
        if type(r) == "table" then
            if r.subject then known[tostring(r.subject)] = true end
            if r.object then known[tostring(r.object)] = true end
        end
    end
    return known
end

function A.WarLedgerKnownToPlayer(fa, fb)
    fa, fb = trim(fa):lower(), trim(fb):lower()
    if fa == "" or fb == "" or fa == fb then return false end
    if fa == "player" or fb == "player" then return true end
    local known = factionKnownSet()
    if known[fa] and known[fb] then return true end
    for _, e in ipairs(type(A._worldEvents) == "table" and A._worldEvents or {}) do
        if type(e) == "table" and (e.vis == nil or e.vis == "" or e.vis == "public") then
            local ea, eb = tostring(e.af or e.a or ""):lower(), tostring(e.bf or e.b or ""):lower()
            if (ea == fa and eb == fb) or (ea == fb and eb == fa) then return true end
        end
    end
    return false
end

local function orientedView(entry, facA, facB)
    local swap = (tostring(entry.aFac) ~= tostring(facA))
    local aSide = swap and copySide(entry.b) or copySide(entry.a)
    local bSide = swap and copySide(entry.a) or copySide(entry.b)
    return {
        available = true,
        facA = tostring(facA),
        facB = tostring(facB),
        since = int(entry.since),
        a = aSide,
        b = bSide,
        closed = entry.closed or false,
    }
end

function A.WarLedger(facA, facB)
    local S = ensureState()
    if S.ready ~= true or not councilsOn() then return { available = false } end
    local pk = pairKey(facA, facB)
    if not pk or not A.WarLedgerKnownToPlayer(facA, facB) then
        return { available = false }
    end
    if S.open[pk] then
        return orientedView(S.open[pk], facA, facB)
    end
    for i = #S.history, 1, -1 do
        local h = S.history[i]
        if type(h) == "table" and h.key == pk then
            return orientedView(h, facA, facB)
        end
    end
    return { available = false }
end

function A.WarLedgers()
    local S = ensureState()
    if S.ready ~= true or not councilsOn() then return {} end
    local out = {}
    for _, e in pairs(S.open) do
        if type(e) == "table" and A.WarLedgerKnownToPlayer(e.aFac, e.bFac) then
            out[#out + 1] = {
                facA = e.aFac,
                facB = e.bFac,
                since = int(e.since),
                a = copySide(e.a),
                b = copySide(e.b),
                closed = false,
            }
        end
    end
    table.sort(out, function(x, y)
        if x.since ~= y.since then return x.since > y.since end
        return (x.facA .. "|" .. x.facB) < (y.facA .. "|" .. y.facB)
    end)
    return out
end

-- ---------------------------------------------------------------- prompt & SITREP consumers
function A.WarLedgerCouncilBlock(fac, nowSec)
    local S = ensureState()
    fac = trim(fac):lower()
    if fac == "" or S.ready ~= true or not councilsOn() then return "" end
    nowSec = tonumber(nowSec) or gameNow()
    local rows = {}
    for _, e in pairs(S.open) do
        if type(e) == "table" and (e.aFac == fac or e.bFac == fac) then
            local mine = (e.aFac == fac) and e.a or e.b
            local theirs = (e.aFac == fac) and e.b or e.a
            local enemy = (e.aFac == fac) and e.bFac or e.aFac
            local hrs = math.max(0, math.floor((nowSec - int(e.since)) / 3600))
            local dur = (hrs >= 48) and (math.floor(hrs / 24) .. " d") or (hrs .. " h")
            rows[#rows + 1] = {
                enemy = enemy,
                text = "- vs " .. facName(enemy) .. " (" .. dur .. "): we lost "
                    .. A.WarLedgerSideWords(mine) .. "; they lost " .. A.WarLedgerSideWords(theirs) .. ".",
            }
        end
    end
    if #rows == 0 then return "" end
    table.sort(rows, function(x, y) return x.enemy < y.enemy end)
    local out = { "WAR LEDGER (since each war began - engine loss tally):" }
    for _, r in ipairs(rows) do out[#out + 1] = r.text end
    return table.concat(out, "\n")
end

function A.WarLedgerSitrepLine(enemyFac)
    local S = ensureState()
    if S.ready ~= true or not councilsOn() then return "" end
    if enemyFac and trim(enemyFac) ~= "" then
        local v = A.WarLedger("player", trim(enemyFac):lower())
        if not v or v.available ~= true or v.closed ~= false then return "" end
        return "vs " .. facName(enemyFac) .. " - our losses " .. A.WarLedgerSideWords(v.a)
            .. "; their losses " .. A.WarLedgerSideWords(v.b)
    end
    local parts = {}
    for _, e in pairs(S.open) do
        if type(e) == "table" and (e.aFac == "player" or e.bFac == "player") then
            local mine = (e.aFac == "player") and e.a or e.b
            local theirs = (e.aFac == "player") and e.b or e.a
            local enemy = (e.aFac == "player") and e.bFac or e.aFac
            parts[#parts + 1] = "vs " .. facName(enemy) .. " (ours: " .. A.WarLedgerSideWords(mine)
                .. "; theirs: " .. A.WarLedgerSideWords(theirs) .. ")"
        end
    end
    table.sort(parts)
    return table.concat(parts, "; ")
end

-- ---------------------------------------------------------------- MD event listeners
if RegisterEvent then
    RegisterEvent("AIChat.war_ledger", function(_, param)
        local recs = A.WarLedgerParse(param)
        if #recs > 0 then A.WarLedgerApply(recs, gameNow()) end
    end)
    local function requestSync(_, param)
        if not councilsOn() then return end
        local p = tostring(param or "")
        if p:find("declare_war", 1, true) or p:find("accept_peace", 1, true)
            or p:find("surrender", 1, true) or p:find("kind=war", 1, true) or p:find("kind=peace", 1, true) then
            local emit = rawget(_G, "AddUITriggeredEvent")
            if type(emit) == "function" then pcall(emit, "ai_influence", "war_ledger_sync", {}) end
        end
    end
    RegisterEvent("AIChat.strat_applied", requestSync)
    RegisterEvent("AIChat.world_event", requestSync)
end

if A.GuardStore then
    A.GuardStore(TOKEN, save, A.WarLedgerHydrate)
else
    pcall(A.WarLedgerHydrate)
end

log("aic_war_ledger.lua loaded")
