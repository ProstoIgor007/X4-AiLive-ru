-- aic_telemetry.lua - SPEC-TELEMETRY-1 slice 1 (#184, approved by Ken 2026-11-29): opt-in error reports.
-- A player who says yes (SETTINGS > OTHER > CONNECTION "Send error reports to the author") sends AiLive's OWN errors - the
-- script errors our handlers caught, files that did not start, the language model link's failures - to the author's receiver,
-- which files one GitHub issue per new error. OFF by default: nothing leaves the PC without a yes.
--  * No secret ships here: the receiver URL is public and needs no key; the receiver alone holds the GitHub token.
--  * Anonymous and minimal: a random install id (a new one each time the player turns reports back on), no player name, no
--    Windows user, no paths, no Steam folder ids (scrubbed below), no chat text, never the model key or the server address.
--  * X4's Lua cannot read the engine's debug log, so engine (MD) errors are not seen here; slice 2 adds in-game liveness.
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][TELEMETRY] " .. tostring(m)) end end

-- mode: 0 = OFF (default), 1 = ERRORS, 2 = ERRORS + SESSION SUMMARY. url: the receiver (empty = no receiver yet: nothing sends)
A.TELEMETRY = A.TELEMETRY or { mode = 0, url = "", gapS = 3600, maxErrors = 50 }
A._telemetry = A._telemetry or { id = nil, sent = {}, lastSend = nil, summarySent = false, hydrated = false, told = false }
local TOKEN = "aic_telemetry"
-- engine reads (the game options menu reads the language the same way): the language id, and the player's own name to scrub
local okffi, ffi = pcall(require, "ffi")
if okffi then
    pcall(ffi.cdef, "int32_t GetCurrentLanguage(void);")
    pcall(ffi.cdef, "const char* GetPlayerName(void);")
end
function A.PlayerNameForScrub()
    if not okffi then return nil end
    local ok, n = pcall(function() return ffi.string(ffi.C.GetPlayerName()) end)
    return ok and n or nil
end
local function langId()
    if not okffi then return nil end
    local ok, v = pcall(function() return tonumber(ffi.C.GetCurrentLanguage()) end)
    return ok and v or nil
end

-- #184 review (build 1044): an unquoted path with a space in a UNC share, a forward-slash drive path or the filename itself
-- kept its tail ("\\NAS\Shared Games\..." kept "Games\..."). A path is cut whole: from its start to the LAST separator before
-- a boundary (a delimiter, a quote, or any colon after the drive's own - Windows paths have none, Lua errors put ":<line>"
-- there), then through the filename to its extension. Text after the path ("in sector Argon Prime", an e-mail) is kept for
-- the later rules. Over-cutting a word is acceptable; leaking a folder name is not.
-- build 1057 (review on 1055): an apostrophe is part of a name ("Ken's save.xml"), not a boundary - a path wholly in single
-- quotes was already replaced by the quoted rule above; a leading dot (".config") is not the extension; a compound extension
-- (".xml.gz") is taken whole.
local PATH_STOP = { ["\n"] = true, ["\r"] = true, ["|"] = true, [";"] = true, [","] = true, ['"'] = true }
local function cutPaths(s)
    local out, i = {}, 1
    while true do
        local a = s:find("%a:[\\/]", i)
        local b = s:find("\\\\[^\\%s]", i)
        local st = (a and b) and math.min(a, b) or a or b
        if not st then out[#out + 1] = s:sub(i); break end
        out[#out + 1] = s:sub(i, st - 1)
        local e = #s
        for k = st + 2, #s do
            local c = s:sub(k, k)
            if PATH_STOP[c] or c == ":" then e = k - 1; break end
        end
        local span = s:sub(st, e)
        local lastSep = 0
        for k = 1, #span do
            local c = span:sub(k, k)
            if c == "\\" or c == "/" then lastSep = k end
        end
        local tail = span:sub(lastSep + 1)
        local _, extEnd = tail:find("[^%.%s]%.%w+")
        while extEnd do
            local _, more = tail:find("^%.%w+", extEnd + 1)
            if not more then break end
            extEnd = more
        end
        out[#out + 1] = "<path>"
        i = st + (extEnd and (lastSep + extEnd) or #span)
    end
    return table.concat(out)
end

-- pure: remove anything that could identify the player or their PC from one string
function A.TelemetryScrub(s)
    s = tostring(s or "")
    -- build 1020 (#184 P1): the account folder first, spaces included ("C:\Users\Jane Doe\..." kept "Doe\..." before)
    s = s:gsub("([\\/][Uu]sers[\\/])[^\\/\"'|;,\r\n]+", "%1<user>")
    s = s:gsub("([\\/]home[\\/])[^\\/\"'|;,\r\n]+", "%1<user>")
    -- #184 spaced/quoted paths outside an account folder (drive-letter, UNC, and multi-segment spaced Windows paths)
    s = s:gsub('"%a:[\\/][^"\r\n]*"', '"<path>"')
    s = s:gsub("'%a:[\\/][^'\r\n]*'", "'<path>'")
    s = s:gsub('"\\\\[^"\r\n]+"', '"<path>"')
    s = s:gsub("'\\\\[^'\r\n]+'", "'<path>'")
    s = s:gsub('"/[Uu]sers/[^"\r\n]*"', '"<path>"')
    s = s:gsub('"/home/[^"\r\n]*"', '"<path>"')
    s = cutPaths(s)                                                     -- C:\..., D:/..., \\host\share\... (spaces too)
    s = s:gsub("[\\/][Uu]sers[\\/][^%s\"'|;,]*", "<path>")             -- \Users\name\... or /Users/name/...
    s = s:gsub("[\\/]home[\\/][^%s\"'|;,]*", "<path>")
    s = s:gsub("[%w%._%%%+%-]+@[%w%.%-]+%.%a%a+", "<email>")
    s = s:gsub("%d+%.%d+%.%d+%.%d+", "<ip>")
    s = s:gsub("%d%d%d%d%d%d%d+", "<n>")                               -- Steam folder ids and other long ids
    local pname = rawget(A, "PlayerNameForScrub") and A.PlayerNameForScrub() or nil
    if type(pname) == "string" and #pname >= 2 then
        local esc = pname:gsub("%p", "%%%0")
        if #pname >= 3 then s = s:gsub(esc, "<player>")
        else s = s:gsub("%f[%w]" .. esc .. "%f[%W]", "<player>") end   -- build 1020 (#184 P1): a two-letter name, as a whole word only
    end
    if #s > 300 then s = s:sub(1, 300) end
    return s
end

-- pure: one signature per (system, message without numbers) - the receiver groups by the same rule
function A.TelemetrySig(system, message)
    local m = tostring(message or ""):gsub("%d+", "N"):gsub("%s+", " ")
    return tostring(system or "") .. "|" .. m
end

local function newId()
    local t = {}
    for i = 1, 32 do t[i] = string.format("%x", math.random(0, 15)) end
    local h = table.concat(t)
    return h:sub(1, 8) .. "-" .. h:sub(9, 12) .. "-4" .. h:sub(14, 16) .. "-a" .. h:sub(18, 20) .. "-" .. h:sub(21, 32)
end

local function firstOk(fns)
    for _, f in ipairs(fns) do
        local ok, v = pcall(f)
        if ok and v ~= nil and tostring(v) ~= "" then return tostring(v) end
    end
    return "unknown"
end

-- build 1020 (#184 P2): a fault has a signature too, so a fault-only report becomes due and is sent once
local function faultText(k, f)
    return A.TelemetryScrub(tostring(k) .. ": " .. tostring(type(f) == "table" and (f.last or f.why or f.n) or f))
end
local function faultSig(k, f) return A.TelemetrySig("fault", faultText(k, f)) end
-- entries of a store as a list with signatures, the preferred (new) ones first, then by name - so a capped packet carries the new ones
local function signedList(tbl, sigOf, prefer)
    local list = {}
    for k, v in pairs(type(tbl) == "table" and tbl or {}) do list[#list + 1] = { k = k, v = v, sig = sigOf(k, v) } end
    table.sort(list, function(a, b)
        local pa, pb = (prefer and prefer[a.sig]) and 0 or 1, (prefer and prefer[b.sig]) and 0 or 1
        if pa ~= pb then return pa < pb end
        return tostring(a.k) < tostring(b.k)
    end)
    return list
end

-- pure on H (the health store): the packet a send carries, and (second value) the signatures it really carries.
-- includeSummary adds the settings snapshot; prefer = { [sig] = true } puts those entries first under the caps.
function A.TelemetryPacket(H, id, includeSummary, prefer)
    H = type(H) == "table" and H or {}
    local errors, faults, included = {}, {}, {}
    local maxE = A.TELEMETRY.maxErrors or 50
    for _, it in ipairs(signedList(H.handlerErr, function(name, e) return A.TelemetrySig(name, A.TelemetryScrub(e.last)) end, prefer)) do
        if #errors >= maxE then break end
        errors[#errors + 1] = { system = A.TelemetryScrub(it.k), message = A.TelemetryScrub(it.v.last), count = tonumber(it.v.n) or 1 }
        included[#included + 1] = it.sig
    end
    for _, it in ipairs(signedList(H.faults, faultSig, prefer)) do
        if #faults >= 50 then break end
        faults[#faults + 1] = faultText(it.k, it.v)
        included[#included + 1] = it.sig
    end
    local missing = {}
    for _, m in ipairs(A.HEALTH_MODULES or {}) do
        if type(H.loaded) == "table" and not H.loaded[m[1]] then missing[#missing + 1] = m[1] end
    end
    local llm = type(H.llm) == "table" and H.llm or {}
    local backend = tostring(rawget(A, "backendProvider") or "player2")
    local model = firstOk({ function() local b = A.ActiveBackend and A.ActiveBackend() return b and b.model end })
    local pk = {
        schema = "tel/1", install_id = id,
        mod_build = tostring(rawget(A, "BUILD") or ""), mod_version = tostring(rawget(A, "AILIVE_VERSION") or ""),
        game_version = firstOk({ function() return GetVersionString and GetVersionString() end }),
        lang_id = firstOk({ langId }),
        backend = backend, model = A.TelemetryScrub(model),
        llm = { ok = tonumber(llm.ok) or 0, bounce = tonumber(llm.bounce) or 0, gaveup = tonumber(llm.gaveup) or 0,
                capped = tonumber(rawget(A, "_cappedReplies") or 0) or 0 },
        start_check = { ok = (#missing == 0), missing = missing },
        errors = errors, faults = faults,
    }
    if includeSummary then
        local settings, n = {}, 0
        for k, v in pairs(type(A.TUNE_CFG) == "table" and A.TUNE_CFG or {}) do
            if n < 100 and (type(v) ~= "string") then settings[tostring(k)] = v; n = n + 1 end   -- choices and switches only, never typed text
        end
        pk.settings = settings
    end
    return pk, included
end

-- pure: should a packet go now? -> "errors" | "summary" | nil, plus the new signatures
function A.TelemetryDue(state, H, now, mode)
    mode = tonumber(mode) or 0
    -- GEMINI AGENT-WAYS SPEC-P2-API-2: opt-in Player2 log upload when no external receiver URL is configured
    local p2Ok = A.P2TelemetryReady and A.P2TelemetryReady()
    if mode <= 0 or (tostring(A.TELEMETRY.url or "") == "" and not p2Ok) then return nil end
    local fresh = {}
    for name, e in pairs(type(H) == "table" and type(H.handlerErr) == "table" and H.handlerErr or {}) do
        local sig = A.TelemetrySig(name, A.TelemetryScrub(e.last))
        if not state.sent[sig] then fresh[#fresh + 1] = sig end
    end
    for k, f in pairs(type(H) == "table" and type(H.faults) == "table" and H.faults or {}) do   -- build 1020 (#184 P2)
        local sig = faultSig(k, f)
        if not state.sent[sig] then fresh[#fresh + 1] = sig end
    end
    -- build 1020 (#184 P2): a refused or failed try (lastTry) paces the next one exactly like a delivered send
    local last = math.max(tonumber(state.lastSend) or 0, tonumber(state.lastTry) or 0)
    local gapOk = (last == 0) or (now - last >= (A.TELEMETRY.gapS or 3600))
    if #fresh > 0 and gapOk then return "errors", fresh end
    local curB = tostring(rawget(A, "BUILD") or "")
    local sumDone = state.summarySent or (p2Ok and curB ~= "" and state.summaryBuild == curB)
    if mode >= 2 and not sumDone and gapOk then return "summary", fresh end
    return nil
end

local function save()
    local T = A._telemetry
    if not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    c.v, c.id, c.sent, c.summaryBuild = 1, T.id, T.sent, T.summaryBuild -- GEMINI AGENT-WAYS SPEC-P2-API-2
    A.StoreCard(TOKEN, c)
end

function A.TelemetryHydrate()
    local T = A._telemetry
    if T.hydrated or T.hydrating or not A.LoadCard then return end -- GEMINI AGENT-WAYS SPEC-P2-API-2
    T.hydrating = true
    local ok = pcall(A.LoadCard, TOKEN, function(card)
        if type(card) == "table" and card.v == 1 then
            T.id = (type(card.id) == "string" and card.id ~= "") and card.id or T.id
            T.sent = type(card.sent) == "table" and card.sent or T.sent
            T.summaryBuild = (type(card.summaryBuild) == "string" and card.summaryBuild ~= "") and card.summaryBuild or T.summaryBuild
        end
        T.hydrating = false
        T.hydrated = true
    end)
    if not ok then T.hydrating = false end
end

-- the setting changed: OFF forgets the install id, so turning reports on again starts a new, unlinked one
function A.TelemetrySetMode(v)
    local T = A._telemetry
    A.TELEMETRY.mode = tonumber(v) or 0
    if A.TELEMETRY.mode <= 0 then T.id, T.sent, T.summarySent, T.summaryBuild = nil, {}, false, nil; save() end -- GEMINI AGENT-WAYS SPEC-P2-API-2
    log("error reports: " .. ((A.TELEMETRY.mode == 0) and "OFF" or ((A.TELEMETRY.mode == 1) and "ERRORS" or "ERRORS + SESSION SUMMARY")))
end

-- build 1020 (#184 P2): pure on T - the outcome of one send. Only an HTTP 2xx marks signatures sent, and only those the packet
-- really carried (a 429 was marked sent, and a 200 marked 60 signatures for a packet of 50).
function A.TelemetrySendResult(T, kind, included, status, err, now)
    T.inflight = false
    status = tonumber(status)
    if err or not status or status < 200 or status >= 300 then
        T.lastTry = now
        return false, err and tostring(err) or ("HTTP " .. tostring(status))
    end
    T.lastSend = now
    for _, sg in ipairs(included or {}) do T.sent[sg] = true end
    -- GEMINI AGENT-WAYS SPEC-P2-API-2: preserve per-build summaryBuild & wait for async LoadCard hydrate
    if kind == "summary" then
        T.summarySent = true
        local b = tostring(rawget(A, "BUILD") or "")
        if b ~= "" then T.summaryBuild = b end
    end
    return true
end

function A.TelemetryTick(now)
    local T = A._telemetry
    local mode = tonumber(A.TELEMETRY.mode) or 0
    if mode <= 0 then return end
    A.TelemetryHydrate()
    if A.LoadCard and not T.hydrated then return end
    local hasUrl = tostring(A.TELEMETRY.url or "") ~= ""
    local p2Ready = (not hasUrl) and A.P2TelemetryReady and A.P2TelemetryReady()
    if not hasUrl and not p2Ready then
        if not T.told then T.told = true; log("error reports are on, but no receiver address is set yet - nothing is sent") end
        return
    end
    local H = rawget(A, "_health")
    local kind, fresh = A.TelemetryDue(T, H, now, mode)
    if not kind or T.inflight then return end
    if not T.id then T.id = newId() end
    local prefer = {}
    for _, sg in ipairs(fresh or {}) do prefer[sg] = true end
    local pk, included = A.TelemetryPacket(H, T.id, mode >= 2, prefer)
    if p2Ready and A.P2TelemetrySend then -- GEMINI AGENT-WAYS SPEC-P2-API-2
        A.P2TelemetrySend(T, kind, pk, included, now, save, log)
        return
    end
    local http = rawget(_G, "AIC_HTTP")
    if not (http and http.new) then return end
    T.inflight = true
    local ok = pcall(function()
        http.new("POST"):setUrl(A.TELEMETRY.url):addHeader("Content-Type", "application/json"):setTimeout(20):setBody(pk):send(function(resp, err)
            local status = (not err and resp and resp.getStatus) and resp:getStatus() or nil
            local sentOk, why = A.TelemetrySendResult(T, kind, included, status, err, now)
            if not sentOk then log("error report not sent: " .. tostring(why)); return end
            save()
            log("error report sent (" .. kind .. ", " .. #(pk.errors or {}) .. " error(s))")
        end)
    end)
    if not ok then T.inflight = false end
end

log("aic_telemetry.lua loaded")   -- the health check counts this file as started
