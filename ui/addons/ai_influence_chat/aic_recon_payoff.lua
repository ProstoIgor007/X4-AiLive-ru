-- aic_recon_payoff.lua - GEMINI SPEC-RECON-PAYOFF-1 S1: station recon telemetry, anomaly destination intel,
-- diplomatic trade subscriptions & timed station discounts (24h per-station cooldown), underworld shadyguy leads
-- (vanilla bring-items mission offers, never free unlock), #781 GuardStore persistence, and S2 read-only getters.

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(m)
    if DebugError then DebugError("[AICHAT][RECONPAY] " .. tostring(m)) end
end

A.RECONPAYOFF = A.RECONPAYOFF or { on = true }
A.RECONPAYOFF_V = 1
A.VOICE_FAMILY = A.VOICE_FAMILY or {}
A.VOICE_FAMILY.recon_payoff = A.VOICE_FAMILY.recon_payoff or { tier = "report", cat = "reports" }

local TOKEN = "aic_recon_payoff"
local MAX_RECORDS = 60
local DISCOUNT_COOL_SEC = 86400

A._reconPayoff = A._reconPayoff or {
    ready = false,
    hydrated = false,
    mdReady = false,
    mdOn = nil,
    reports = {},
    stations = {},
    anomalies = {},
    discounts = {},
    subs = {},
    shadyLeads = {},
    discountCooldowns = {},
}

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

local function nowSec()
    local gs = A.GameSeconds and tonumber(A.GameSeconds()) or nil
    if gs then return math.floor(gs) end
    if GetCurTime then
        local ok, t = pcall(GetCurTime)
        if ok and tonumber(t) then return math.floor(tonumber(t)) end
    end
    return 0
end

local function trimStr(s)
    return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function parsePipe(param)
    local out = {}
    for part in tostring(param or ""):gmatch("[^|]+") do
        local k, v = part:match("^([^=]+)=(.*)$")
        if k then out[k] = v end
    end
    return out
end

local function resolveFacName(rawName, facId)
    local rn = trimStr(rawName)
    local id = trimStr(facId)
    if A.FacDisplay then
        local disp = trimStr(A.FacDisplay(rn, id, ""))
        if disp ~= "" and (id == "" or disp:lower() ~= id:lower()) then return disp end
    end
    if A.FactionName and id ~= "" then
        local fn = trimStr(A.FactionName(id))
        if fn ~= "" and fn:lower() ~= id:lower() then return fn end
    end
    if rn ~= "" and (id == "" or rn:lower() ~= id:lower()) then return rn end
    return ""
end

local function splitCsv(csv)
    local out = {}
    for item in tostring(csv or ""):gmatch("[^,]+") do
        local t = trimStr(item)
        if t ~= "" then out[#out + 1] = t end
    end
    return out
end

local function trimList(list, cap)
    while #list > cap do
        table.remove(list)
    end
end

-- REA70-ENVELOPE-1 (#208): route UI->MD events via shared 5-cue router.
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

function A.ReconPayoffEnabled()
    return type(A.RECONPAYOFF) == "table" and A.RECONPAYOFF.on ~= false
end

function A.ReconPayoffSetEnabled(v)
    local on = (v ~= false and v ~= 0 and v ~= "0" and v ~= "false")
    A.RECONPAYOFF = A.RECONPAYOFF or {}
    A.RECONPAYOFF.on = on
    if AddUITriggeredEvent then
        pcall(AddUITriggeredEvent, "ai_influence", on and "recon_payoff_cfg_1" or "recon_payoff_cfg_0")
    end
    return true
end

function A.ReconPayoffSyncCfg()
    if AddUITriggeredEvent then
        pcall(AddUITriggeredEvent, "ai_influence", A.ReconPayoffEnabled() and "recon_payoff_cfg_1" or "recon_payoff_cfg_0")
    end
end

local function copyStationEntry(src)
    if type(src) ~= "table" then return nil end
    local stid = trimStr(src.stid)
    if stid == "" then return nil end
    return {
        stid = stid,
        name = tostring(src.name or stid),
        sector = tostring(src.sector or ""),
        fac = tostring(src.fac or ""),
        known = src.known ~= false,
        scanned = src.scanned == true,
        scannedAt = tonumber(src.scannedAt) or 0,
        scannedBy = tostring(src.scannedBy or ""),
        hasSub = src.hasSub == true,
        lastDiscountAt = tonumber(src.lastDiscountAt) or 0,
        lastDiscountPct = tonumber(src.lastDiscountPct) or 0,
        shadyOffered = src.shadyOffered == true,
        shadyUnlocked = src.shadyUnlocked == true,
    }
end

local function save()
    if not (A.StoreCard and A.NewCard) then return end
    local S = A._reconPayoff
    local c = A.NewCard()
    c.v = A.RECONPAYOFF_V
    c.stations = {}
    for stid, st in pairs(S.stations or {}) do
        local ce = copyStationEntry(st)
        if ce then c.stations[stid] = ce end
    end
    c.anomalies = {}
    for _, an in ipairs(S.anomalies or {}) do
        c.anomalies[#c.anomalies + 1] = {
            at = tonumber(an.at) or 0,
            sector = tostring(an.sector or ""),
            text = tostring(an.text or ""),
            by = tostring(an.by or ""),
        }
    end
    c.reports = {}
    for _, rp in ipairs(S.reports or {}) do
        c.reports[#c.reports + 1] = {
            at = tonumber(rp.at) or 0,
            kind = tostring(rp.kind or ""),
            ok = rp.ok ~= false,
            sector = tostring(rp.sector or ""),
            stid = tostring(rp.stid or ""),
            station = tostring(rp.station or ""),
            summary = tostring(rp.summary or ""),
            by = tostring(rp.by or ""),
        }
    end
    c.discounts = deepCopy(S.discounts or {})
    c.subs = deepCopy(S.subs or {})
    c.shadyLeads = deepCopy(S.shadyLeads or {})
    c.discountCooldowns = {}
    for k, ts in pairs(S.discountCooldowns or {}) do
        if tonumber(ts) then c.discountCooldowns[tostring(k)] = math.floor(tonumber(ts)) end
    end
    A.StoreCard(TOKEN, c)
end

-- #781 pure store merge: preserves live observations made before async storage read resolves
function A.ReconPayoffMerge(S, card)
    S = S or A._reconPayoff
    card = type(card) == "table" and card or {}

    local mergedStations = {}
    local function mergeStationMap(srcMap)
        if type(srcMap) ~= "table" then return end
        for k, raw in pairs(srcMap) do
            local ce = copyStationEntry(raw)
            if ce then
                local stid = ce.stid ~= "" and ce.stid or trimStr(k)
                local prev = mergedStations[stid]
                if not prev then
                    mergedStations[stid] = ce
                else
                    if ce.scanned and not prev.scanned then prev.scanned = true end
                    if ce.known and not prev.known then prev.known = true end
                    if ce.hasSub and not prev.hasSub then prev.hasSub = true end
                    if ce.shadyOffered and not prev.shadyOffered then prev.shadyOffered = true end
                    if ce.shadyUnlocked and not prev.shadyUnlocked then prev.shadyUnlocked = true end
                    if ce.scannedAt > prev.scannedAt then
                        prev.scannedAt = ce.scannedAt
                        if ce.scannedBy ~= "" then prev.scannedBy = ce.scannedBy end
                    end
                    if ce.lastDiscountAt > prev.lastDiscountAt then
                        prev.lastDiscountAt = ce.lastDiscountAt
                        prev.lastDiscountPct = ce.lastDiscountPct
                    end
                    if prev.name == stid and ce.name ~= "" then prev.name = ce.name end
                    if prev.sector == "" and ce.sector ~= "" then prev.sector = ce.sector end
                    if prev.fac == "" and ce.fac ~= "" then prev.fac = ce.fac end
                end
            end
        end
    end
    mergeStationMap(card.stations)
    mergeStationMap(S.stations)
    S.stations = mergedStations

    local mergedCooldowns = {}
    for _, src in ipairs({ card.discountCooldowns, S.discountCooldowns }) do
        if type(src) == "table" then
            for k, ts in pairs(src) do
                local n = tonumber(ts)
                if n and n > (mergedCooldowns[tostring(k)] or 0) then
                    mergedCooldowns[tostring(k)] = math.floor(n)
                end
            end
        end
    end
    S.discountCooldowns = mergedCooldowns

    local function mergeKeyedMap(liveMap, storedMap)
        local out = {}
        if type(storedMap) == "table" then
            for k, v in pairs(storedMap) do
                if type(v) == "table" then out[tostring(k)] = deepCopy(v) end
            end
        end
        if type(liveMap) == "table" then
            for k, v in pairs(liveMap) do
                if type(v) == "table" then
                    local sk = tostring(k)
                    if not out[sk] or (tonumber(v.at) or 0) >= (tonumber(out[sk].at) or 0) then
                        out[sk] = deepCopy(v)
                    end
                end
            end
        end
        return out
    end
    S.discounts = mergeKeyedMap(S.discounts, card.discounts)
    S.subs = mergeKeyedMap(S.subs, card.subs)
    S.shadyLeads = mergeKeyedMap(S.shadyLeads, card.shadyLeads)

    local function mergeTimedList(liveList, storedList, keyFn)
        local out, seen = {}, {}
        local function addAll(src)
            if type(src) ~= "table" then return end
            for _, item in ipairs(src) do
                if type(item) == "table" then
                    local dk = keyFn(item)
                    if dk ~= "" and not seen[dk] then
                        seen[dk] = true
                        out[#out + 1] = deepCopy(item)
                    end
                end
            end
        end
        addAll(liveList)
        addAll(storedList)
        table.sort(out, function(a, b) return (tonumber(a.at) or 0) > (tonumber(b.at) or 0) end)
        trimList(out, MAX_RECORDS)
        return out
    end

    S.anomalies = mergeTimedList(S.anomalies, card.anomalies, function(a)
        return tostring(a.sector or "") .. "|" .. tostring(a.text or "")
    end)
    S.reports = mergeTimedList(S.reports, card.reports, function(r)
        return tostring(r.at or 0) .. "|" .. tostring(r.kind or "") .. "|" .. tostring(r.stid or r.sector or "") .. "|" .. tostring(r.summary or "")
    end)

    S.ready = true
    return S
end

function A.ReconPayoffHydrate()
    local S = A._reconPayoff
    if S.hydrated or not A.LoadCard then return end
    S.hydrated = true
    A.LoadCard(TOKEN, function(card)
        A.ReconPayoffMerge(A._reconPayoff, card)
        log("hydrated reports=" .. tostring(#A._reconPayoff.reports))
    end)
end

if A.GuardStore then
    A.GuardStore(TOKEN, save, A.ReconPayoffHydrate)
else
    pcall(A.ReconPayoffHydrate)
end

local function ensureStation(stid, name, sector, facName)
    local S = A._reconPayoff
    local id = trimStr(stid)
    if id == "" then return nil end
    local e = S.stations[id]
    if not e then
        e = {
            stid = id,
            name = (trimStr(name) ~= "") and trimStr(name) or id,
            sector = trimStr(sector),
            fac = trimStr(facName),
            known = true,
            scanned = false,
            scannedAt = 0,
            scannedBy = "",
            hasSub = false,
            lastDiscountAt = 0,
            lastDiscountPct = 0,
            shadyOffered = false,
            shadyUnlocked = false,
        }
        S.stations[id] = e
    else
        e.known = true
        if trimStr(name) ~= "" then e.name = trimStr(name) end
        if trimStr(sector) ~= "" then e.sector = trimStr(sector) end
        if trimStr(facName) ~= "" then e.fac = trimStr(facName) end
    end
    return e
end

local function pushReport(rec)
    local S = A._reconPayoff
    table.insert(S.reports, 1, rec)
    trimList(S.reports, MAX_RECORDS)
end

local function pushAnomaly(sec, text, officer, atSec)
    local S = A._reconPayoff
    local cleanSec = trimStr(sec)
    local cleanText = trimStr(text)
    if cleanSec == "" or cleanText == "" then return end
    for i = #S.anomalies, 1, -1 do
        if S.anomalies[i].sector == cleanSec and S.anomalies[i].text == cleanText then
            table.remove(S.anomalies, i)
        end
    end
    table.insert(S.anomalies, 1, {
        at = atSec,
        sector = cleanSec,
        text = cleanText,
        by = trimStr(officer),
    })
    trimList(S.anomalies, MAX_RECORDS)
end

-- Ingest optional payoff telemetry fields attached by md.aic_recon_payoff.Recon_sector_payoff to AIChat.recon_report.
function A.ReconPayoffIngestReport(param, parsed)
    if not A.ReconPayoffEnabled() then return false end
    local q = parsePipe(param)
    if q.ok ~= "1" then return false end

    local scanned = trimStr(q.scanned)
    local scids = splitCsv(q.scids)
    local anom = trimStr(q.anom)
    local shady = trimStr(q.shady)
    local shadyst = splitCsv(q.shadyst)
    if scanned == "" and #scids == 0 and anom == "" and shady == "" and #shadyst == 0 then
        return false
    end

    local sec = trimStr(q.sector ~= "" and q.sector or (parsed and parsed.sector) or "?")
    local officer = trimStr(q.officer ~= "" and q.officer or "Reconnaissance")
    local facName = resolveFacName("", q.owner)
    local atSec = nowSec()

    for _, stid in ipairs(scids) do
        local st = ensureStation(stid, stid, sec, facName)
        if st then
            st.scanned = true
            st.scannedAt = atSec
            st.scannedBy = officer
        end
    end

    if scanned ~= "" then
        for entry in scanned:gmatch("[^,]+") do
            local stName, stCode = entry:match("^%s*(.-)%s*%[([%w%-]+)%]%s*$")
            if stCode then
                local st = ensureStation(stCode, stName, sec, facName)
                if st then
                    st.scanned = true
                    st.scannedAt = atSec
                    st.scannedBy = officer
                end
            end
        end
        pushReport({
            at = atSec,
            kind = "scan",
            ok = true,
            sector = sec,
            stid = scids[1] or "",
            station = scanned,
            summary = "Telemetry scanned: " .. scanned,
            by = officer,
        })
    end

    if anom ~= "" then
        pushAnomaly(sec, anom, officer, atSec)
        pushReport({
            at = atSec,
            kind = "anomaly",
            ok = true,
            sector = sec,
            stid = "",
            station = "",
            summary = "Anomaly exits mapped: " .. anom,
            by = officer,
        })
    end

    if shady ~= "" then
        for entry in shady:gmatch("[^,]+") do
            local stName, stCode, npcName = entry:match("^%s*(.-)%s*%[([%w%-]+)%]%s*%((.-)%)%s*$")
            if stCode then
                local st = ensureStation(stCode, stName, sec, facName)
                A._reconPayoff.shadyLeads[stCode] = {
                    stid = stCode,
                    station = trimStr(stName),
                    sector = sec,
                    npc = trimStr(npcName),
                    stage = "located",
                    unlocked = false,
                    at = atSec,
                    by = officer,
                }
                if st then st.known = true end
            end
        end
        for _, stid in ipairs(shadyst) do
            if not A._reconPayoff.shadyLeads[stid] then
                A._reconPayoff.shadyLeads[stid] = {
                    stid = stid,
                    station = stid,
                    sector = sec,
                    npc = "",
                    stage = "located",
                    unlocked = false,
                    at = atSec,
                    by = officer,
                }
            end
        end
        pushReport({
            at = atSec,
            kind = "shady",
            ok = true,
            sector = sec,
            stid = shadyst[1] or "",
            station = shady,
            summary = "Black-market leads identified: " .. shady,
            by = officer,
        })
    end

    save()
    return true
end

function A.ReconRequestStationScan(stid, shipid, officer, reqid)
    if not A.ReconPayoffEnabled() then return false, "recon_payoffs_off" end
    local sid = trimStr(stid)
    local shid = trimStr(shipid)
    if sid == "" or shid == "" then return false, "missing_target" end
    if AddUITriggeredEvent then
        pcall(emitUi,  "recon_station_scan", {
            stid = sid,
            shipid = shid,
            officer = trimStr(officer ~= "" and officer or "Fleet Intelligence"),
            reqid = trimStr(reqid),
        })
    end
    return true
end

function A.ReconRequestSubscription(stid, durMin, officer, reqid, standing)
    if not A.ReconPayoffEnabled() then return false, "recon_payoffs_off" end
    local sid = trimStr(stid)
    if sid == "" then return false, "missing_station" end
    local rel = tonumber(standing)
    if rel and rel < 0 then return false, "hostile_standing" end
    local dur = math.max(30, math.min(360, math.floor(tonumber(durMin) or 240)))
    if AddUITriggeredEvent then
        pcall(emitUi,  "recon_grant_sub", {
            stid = sid,
            dur_min = dur,
            officer = trimStr(officer ~= "" and officer or "Trade Envoy"),
            reqid = trimStr(reqid),
        })
    end
    return true
end

function A.ReconRequestDiscount(stid, pct, durMin, officer, reqid, standing, nowOverride)
    if not A.ReconPayoffEnabled() then return false, "recon_payoffs_off" end
    local sid = trimStr(stid)
    if sid == "" then return false, "missing_station" end
    local rel = tonumber(standing)
    if rel and rel < 0 then return false, "hostile_standing" end
    local now = math.floor(tonumber(nowOverride) or nowSec())
    local lastTs = tonumber(A._reconPayoff.discountCooldowns[sid])
    if lastTs and now >= lastTs and (now - lastTs) < DISCOUNT_COOL_SEC then
        return false, "discount_cooldown_24h"
    end
    local amt = math.max(5, math.min(15, math.floor(tonumber(pct) or 10)))
    local dur = math.max(10, math.min(120, math.floor(tonumber(durMin) or 30)))
    if AddUITriggeredEvent then
        pcall(emitUi,  "recon_grant_discount", {
            stid = sid,
            pct = amt,
            dur_min = dur,
            officer = trimStr(officer ~= "" and officer or "Trade Envoy"),
            reqid = trimStr(reqid),
        })
    end
    return true
end

function A.ReconRequestShadyLead(stid, officer, reqid)
    if not A.ReconPayoffEnabled() then return false, "recon_payoffs_off" end
    local sid = trimStr(stid)
    if sid == "" then return false, "missing_station" end
    if AddUITriggeredEvent then
        pcall(emitUi,  "recon_shady_offer", {
            stid = sid,
            officer = trimStr(officer ~= "" and officer or "Reconnaissance"),
            reqid = trimStr(reqid),
        })
    end
    return true
end

local function deliverVoice(titleStr, bodyStr, senderName, prio, facts, brief, key)
    if A.Voice then
        A.Voice({
            family = "recon_payoff",
            speaker = { name = senderName, role = "officer", faction = "player" },
            facts = facts or {},
            brief = brief,
            plain = { title = titleStr, body = bodyStr, sender = senderName },
            record = titleStr,
            sender = senderName,
            priority = prio or "normal",
            key = key or ("reconpay:" .. tostring(nowSec())),
        })
    elseif AddUITriggeredEvent then
        emitUi( "comms_incoming", {
            title = titleStr,
            body = bodyStr,
            sender = senderName,
            priority = prio or "normal",
        })
    end
end

function A.ReconPayoffOnAck(param)
    local p = parsePipe(param)
    local kind = trimStr(p.kind)
    if kind == "" then return false end

    local ok = (p.ok == "1")
    local stid = trimStr(p.stid)
    local stName = trimStr(p.st ~= "" and p.st or stid)
    local secName = trimStr(p.sector)
    local facName = resolveFacName(p.fname, p.fac)
    local facTag = (facName ~= "") and (" (" .. facName .. ")") or ""
    local officer = trimStr(p.officer ~= "" and p.officer or "Fleet Intelligence")
    local atSec = math.floor(tonumber(p.t) or nowSec())
    local S = A._reconPayoff

    if not ok then
        local why = trimStr(p.why ~= "" and p.why or "request rejected by engine")
        pushReport({
            at = atSec,
            kind = kind,
            ok = false,
            sector = secName,
            stid = stid,
            station = stName,
            summary = why,
            by = officer,
        })
        save()
        log("ack failed kind=" .. kind .. " st=" .. stid .. " why=" .. why)
        return false
    end

    local titleStr, bodyStr, brief, howStr
    local senderName = "Fleet Intelligence"

    if kind == "scan" then
        local st = ensureStation(stid, stName, secName, facName)
        if st then
            st.scanned = true
            st.scannedAt = atSec
            st.scannedBy = officer
        end
        titleStr = "STATION TELEMETRY - " .. stName
        bodyStr = officer .. " completed an OOS-safe radar dwell on " .. stName .. facTag
            .. (secName ~= "" and (" in " .. secName) or "") .. " and updated station snapshot telemetry."
        brief = "Report briefly that station telemetry scanning succeeded and map snapshot data was updated."
        howStr = "station telemetry dwell by " .. officer
    elseif kind == "sub" then
        senderName = "Trade Desk"
        local st = ensureStation(stid, stName, secName, facName)
        if st then st.hasSub = true end
        local durMin = math.floor(tonumber(p.dur) or 240)
        S.subs[stid] = {
            stid = stid,
            station = stName,
            sector = secName,
            fac = facName,
            durMin = durMin,
            permanent = (p.already == "1"),
            at = atSec,
            by = officer,
        }
        titleStr = "TRADE SUBSCRIPTION - " .. stName
        bodyStr = (p.already == "1")
            and (stName .. facTag .. " already carries a permanent trade subscription.")
            or (officer .. " secured live trade offer updates for " .. stName .. facTag .. " (" .. tostring(durMin) .. "m).")
        brief = "Report briefly that trade offer subscription access was confirmed for the station."
        howStr = "trade subscription confirmed via " .. officer
    elseif kind == "discount" then
        senderName = "Trade Desk"
        local st = ensureStation(stid, stName, secName, facName)
        local pct = math.floor(tonumber(p.pct) or 10)
        local durMin = math.floor(tonumber(p.dur) or 30)
        if st then
            st.lastDiscountAt = atSec
            st.lastDiscountPct = pct
        end
        S.discountCooldowns[stid] = atSec
        S.discounts[stid] = {
            stid = stid,
            station = stName,
            sector = secName,
            fac = facName,
            pct = pct,
            durMin = durMin,
            confirmed = true,
            at = atSec,
            by = officer,
        }
        titleStr = "STATION DISCOUNT - " .. stName
        bodyStr = officer .. " confirmed a " .. tostring(pct) .. "% trade concession at " .. stName .. facTag
            .. " for " .. tostring(durMin) .. "m (24h station cooldown started)."
        brief = "Report briefly that the station trade concession discount was verified and is now active."
        howStr = "trade concession verified for " .. tostring(pct) .. "% via " .. officer
    elseif kind == "shady" then
        local st = ensureStation(stid, stName, secName, facName)
        local stage = trimStr(p.stage ~= "" and p.stage or "offered")
        local unlocked = (p.unlocked == "1")
        if st then
            st.shadyOffered = true
            if unlocked then st.shadyUnlocked = true end
        end
        local npcName = trimStr(p.npc ~= "" and p.npc or "black-market contact")
        S.shadyLeads[stid] = {
            stid = stid,
            station = stName,
            sector = secName,
            fac = facName,
            npc = npcName,
            stage = stage,
            ware = trimStr(p.ware),
            amt = math.floor(tonumber(p.amt) or 1),
            unlocked = unlocked,
            at = atSec,
            by = officer,
        }
        if stage == "done" and unlocked then
            titleStr = "BLACK MARKET OPEN - " .. stName
            bodyStr = "Delivery completed for " .. npcName .. " aboard " .. stName .. facTag .. "; black-market trade offers are now open."
            brief = "Report briefly that the black-market contact's delivery task is complete and unsanctioned trade offers are unlocked."
        else
            titleStr = "BLACK-MARKET LEAD - " .. stName
            bodyStr = officer .. " located " .. npcName .. " at " .. stName .. facTag
                .. " offering a delivery contract"
                .. ((trimStr(p.ware) ~= "") and (" (" .. tostring(math.floor(tonumber(p.amt) or 1)) .. "x " .. trimStr(p.ware) .. ")") or "")
                .. " to unlock black-market access."
            brief = "Report briefly that an underworld contact was located and posted a delivery job to open black-market access."
        end
        howStr = "underworld lead reported by " .. officer
    else
        return false
    end

    pushReport({
        at = atSec,
        kind = kind,
        ok = true,
        sector = secName,
        stid = stid,
        station = stName,
        summary = bodyStr,
        by = officer,
    })
    save()

    if A.RecordIntel and secName ~= "" then
        local dayNow = (A.GameDay and A.GameDay()) or 0
        local skey = "reconpay:" .. kind .. ":" .. (stid ~= "" and stid or secName)
        pcall(A.RecordIntel, {
            sid = skey .. ":" .. tostring(dayNow),
            skey = skey,
            tt = titleStr .. ": " .. bodyStr,
            d = dayNow,
            src = "",
            cred = 100,
            org = "player",
            tier = "high",
            how = howStr,
            dom = (kind == "sub" or kind == "discount") and "economic" or "military",
        }, "player")
    end

    deliverVoice(titleStr, bodyStr, senderName, "normal", {
        kind = kind,
        station = stName,
        sector = secName,
        faction = facName,
        pct = tonumber(p.pct),
        dur = tonumber(p.dur),
        npc = trimStr(p.npc),
    }, brief, "reconpay:" .. kind .. ":" .. stid .. ":" .. tostring(atSec))
    return true
end

local function resolveEnabled(enabledOverride)
    if enabledOverride == nil then return A.ReconPayoffEnabled() end
    return enabledOverride ~= false and enabledOverride ~= 0 and enabledOverride ~= "0"
end

-- Read-only S2 getter: fog-of-war filtered snapshot for UI/boards (defensive copy).
function A.ReconPayoffView(enabledOverride)
    local on = resolveEnabled(enabledOverride)
    local S = A._reconPayoff
    if not on then
        return {
            available = false,
            enabled = false,
            ready = S.ready,
            stations = {},
            anomalies = {},
            discounts = {},
            subs = {},
            shadyLeads = {},
            reports = {},
        }
    end
    local knownStations = {}
    for stid, st in pairs(S.stations or {}) do
        if st.known ~= false then
            knownStations[stid] = copyStationEntry(st)
        end
    end
    return {
        available = true,
        enabled = true,
        ready = S.ready,
        stations = knownStations,
        anomalies = deepCopy(S.anomalies or {}),
        discounts = deepCopy(S.discounts or {}),
        subs = deepCopy(S.subs or {}),
        shadyLeads = deepCopy(S.shadyLeads or {}),
        reports = deepCopy(S.reports or {}),
    }
end

-- Read-only S2 getter: fog-of-war station record (nil if never observed or OFF).
function A.ReconStationInfo(stid, enabledOverride)
    if not resolveEnabled(enabledOverride) then return nil end
    local id = trimStr(stid)
    if id == "" then return nil end
    local S = A._reconPayoff
    local st = S.stations[id]
    if not st or st.known == false then return nil end
    local out = copyStationEntry(st)
    if S.discounts[id] then out.discount = deepCopy(S.discounts[id]) end
    if S.subs[id] then out.subscription = deepCopy(S.subs[id]) end
    if S.shadyLeads[id] then out.shadyLead = deepCopy(S.shadyLeads[id]) end
    return out
end

-- Prompt block for officer/envoy briefings (only observed engine telemetry; "" when OFF or empty).
function A.ReconPromptBlock(sectorName, enabledOverride)
    if not resolveEnabled(enabledOverride) then return "" end
    local sec = trimStr(sectorName)
    local S = A._reconPayoff
    local lines = {}

    for _, an in ipairs(S.anomalies or {}) do
        if #lines < 4 and (sec == "" or an.sector == sec) then
            lines[#lines + 1] = "- Anomaly intel in " .. tostring(an.sector) .. ": " .. tostring(an.text)
        end
    end
    for _, st in pairs(S.stations or {}) do
        if #lines < 7 and st.known ~= false and st.scanned and (sec == "" or st.sector == sec) then
            lines[#lines + 1] = "- Telemetry scanned: " .. tostring(st.name)
                .. (st.sector ~= "" and (" (" .. st.sector .. ")") or "")
        end
    end
    for _, ld in pairs(S.shadyLeads or {}) do
        if #lines < 9 and not ld.unlocked and (sec == "" or ld.sector == sec) then
            lines[#lines + 1] = "- Black-market contact spotted: " .. tostring(ld.npc ~= "" and ld.npc or "contact")
                .. " on " .. tostring(ld.station)
        end
    end
    if #lines == 0 then return "" end
    return "\n\nVERIFIED RECON TELEMETRY & LEADS:\n" .. table.concat(lines, "\n")
end

if RegisterEvent then
    RegisterEvent("AIChat.recon_payoff_md_ready", function(_, p)
        A._reconPayoff.mdReady = true
        A._reconPayoff.mdOn = (tostring(p or "1") ~= "0")
    end)
    RegisterEvent("AIChat.recon_payoff_ack", function(_, p) A.ReconPayoffOnAck(p) end)
    RegisterEvent("AIChat.open", function() A.ReconPayoffSyncCfg() end)
    RegisterEvent("AIChat.backend_config", function() A.ReconPayoffSyncCfg() end)
    RegisterEvent("AIChat.toggles_config", function() A.ReconPayoffSyncCfg() end)
end

if DebugError then DebugError("[AICHAT][RECONPAY] aic_recon_payoff.lua loaded") end
