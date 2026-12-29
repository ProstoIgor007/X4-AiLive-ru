-- AIC-HTTP (#224): the mod's OWN async HTTP transport — no external HTTP-mod dependency.
-- Written for this mod, over the bundled MIT LuaSocket (see lua3p/THIRD_PARTY_LICENSES.md).
-- Non-blocking state machine pumped by the aic_http_pump MD cue (50ms while a request is in flight, 1 s otherwise, #852)
-- via "aic.http.update".
-- API shape (a small fluent request API):
--   local R = require("aic_http"); local req = R.new("POST")
--   req:setUrl(u):addHeader(k,v):setBody(s):send(function(resp, err) ... end)
--   resp:getStatus() -> number, resp:getBody() -> string, resp:getJson() -> table|nil, err

local M = {}

local BASEDIR = "extensions/x4_ai_influence/lua3p/"   -- resolved to the REAL one by initLibs
local initialized = false
local socket = nil
local jsonlib = nil
local aicnet = nil   -- OPENROUTER-1 HTTPS module (core.dll luaopen_aicnet), nil on an older core.dll

local function log(msg)
    if DebugError then DebugError("[AICHTTP] " .. tostring(msg)) end
end

-- #291 SELF-CONTAINED (Ken's law): the built-in transport must NEVER assume the mod folder NAME. A GitHub
-- "Download ZIP" extracts as x4_ai_influence-main/-master, which broke the old single hardcoded path
-- (core.dll not found -> a misleading "request module missing" error on a clean install). Locate lua3p
-- folder-name-AGNOSTICALLY: derive from package.path (the game registered our ui path), then common names.
local function candidateBaseDirs()
    local dirs, seen = {}, {}
    local function add(d) if d and not seen[d] then seen[d] = true; dirs[#dirs + 1] = d end end
    for entry in tostring(package.path or ""):gmatch("[^;]+") do
        local base = entry:match("(.-extensions/[^/]*x4_ai_influence[^/]*/)")
        if base then add(base .. "lua3p/") end
    end
    add("extensions/x4_ai_influence/lua3p/")
    add("extensions/x4_ai_influence-main/lua3p/")
    add("extensions/x4_ai_influence-master/lua3p/")
    return dirs
end

local function initLibs()
    if initialized then return socket ~= nil end
    initialized = true
    if not package.loaded["socket.core"] then
        local f, lasterr
        for _, dir in ipairs(candidateBaseDirs()) do
            local ff, err = package.loadlib(dir .. "luasocket/core.dll", "luaopen_socket_core")
            if ff then BASEDIR = dir; f = ff; break end
            lasterr = err
            log("core.dll not loadable at " .. dir .. " (" .. tostring(err) .. ")")
        end
        if not f then
            log("FATAL: bundled LuaSocket core.dll failed at EVERY candidate path - last err: "
                .. tostring(lasterr) .. ". Cause is usually a renamed mod folder (must contain x4_ai_influence)"
                .. " or a non-Windows OS.")
            return false
        end
        local core = f()
        package.loaded["socket.core"] = core
    end
    package.path = package.path .. ";" .. BASEDIR .. "?.lua;" .. BASEDIR .. "luasocket/?.lua"
    local ok, s = pcall(require, "socket")
    if not ok then log("socket.lua load FAILED from " .. BASEDIR .. ": " .. tostring(s)) return false end
    socket = s
    local okj, j = pcall(require, "json")
    if okj then jsonlib = j end
    -- OPENROUTER-1: the first-party HTTPS module in the same core.dll (WinHTTP; API keys under Windows DPAPI, never in
    -- Lua or the save). An older core.dll lacks it: https then answers "needs the new core.dll".
    local dirs = { BASEDIR }
    for _, d in ipairs(candidateBaseDirs()) do dirs[#dirs + 1] = d end
    for _, dir in ipairs(dirs) do
        local okn, fn = pcall(package.loadlib, dir .. "luasocket/core.dll", "luaopen_aicnet")
        if okn and fn then
            local ok2, lib = pcall(fn)
            if ok2 and type(lib) == "table" then aicnet = lib break end
        end
    end
    log("AIC-HTTP libs loaded from " .. BASEDIR .. " (LuaSocket " .. tostring(socket._VERSION or "?") .. ", HTTPS "
        .. (aicnet and tostring(aicnet.version) or "unavailable") .. ")")
    return true
end
M.initLibs = initLibs
function M.json() initLibs(); return jsonlib end
function M.aicnet() initLibs(); return aicnet end   -- the HTTPS module (keyset/keyinfo/keyclear for the CONNECTION page)
M.lua3pDirs = candidateBaseDirs   -- SPEC-854: the card codec and the hotkeys load their DLLs over the same folder-agnostic dirs

-- ---- URL parse (http only; https lanes can load LuaSec later) --------------------------------
function M.parseUrl(u)
    u = tostring(u or "")
    local scheme, rest = u:match("^(https?)://(.+)$")
    if not scheme then return nil end
    local hostport, path = rest:match("^([^/]+)(/.*)$")
    if not hostport then hostport, path = rest, "/" end
    local host, port = hostport:match("^([^:]+):(%d+)$")
    if not host then host, port = hostport, (scheme == "https") and "443" or "80" end
    return { scheme = scheme, host = host, port = tonumber(port), path = path }
end

-- ---- request bytes (HTTP/1.1, explicit length, no keep-alive) --------------------------------
function M.buildRequest(method, url, headers, body)
    local u = M.parseUrl(url)
    if not u then return nil end
    body = body or ""
    local lines = { tostring(method or "GET") .. " " .. u.path .. " HTTP/1.1",
                    "Host: " .. u.host .. ":" .. tostring(u.port),
                    "Connection: close",
                    "Content-Length: " .. tostring(#body) }
    for k, v in pairs(headers or {}) do
        lines[#lines + 1] = tostring(k) .. ": " .. tostring(v)
    end
    return table.concat(lines, "\r\n") .. "\r\n\r\n" .. body
end

-- ---- chunked transfer decoding (RFC 7230; algorithm authored for this mod, python-validated) --
function M.decodeChunked(raw)
    local out, pos = {}, 1
    while true do
        local lineEnd = raw:find("\r\n", pos, true)
        if not lineEnd then return nil end                    -- incomplete
        local sizeLine = raw:sub(pos, lineEnd - 1)
        local size = tonumber(sizeLine:match("^(%x+)") or "", 16)
        if not size then return nil end
        if size == 0 then return table.concat(out) end        -- terminal chunk
        local dataStart = lineEnd + 2
        local dataEnd = dataStart + size - 1
        if #raw < dataEnd + 2 then return nil end             -- incomplete
        out[#out + 1] = raw:sub(dataStart, dataEnd)
        pos = dataEnd + 3                                     -- past the data CRLF to the next size line
    end
end

-- ---- response object --------------------------------------------------------------------------
local Response = {}
Response.__index = Response
function Response.new(status, headers, body, kind)
    return setmetatable({ _status = status, _headers = headers, _body = body, _kind = kind or "http" }, Response)
end
function Response:getStatus() return self._status end
function Response:getBody() return self._body end
function Response:getHeader(k) return self._headers[string.lower(tostring(k))] end
function Response:getKind() return self._kind or "http" end

-- GEMINI #59 PERF-8: zero-cost /perf phase helper (0 clock calls when A.PERF.on is false)
local function perfOnApi()
    local a = rawget(_G, "AI_Influence")
    if a and a.PERF and a.PERF.on and a.PerfTickBegin and a.PerfTickEnd then
        return a
    end
    return nil
end

local function budgetClock()
    local a = rawget(_G, "AI_Influence")
    if a and type(a._frameBudgetClock) == "function" then
        return tonumber(a._frameBudgetClock()) or 0
    end
    local sc = package and package.loaded and package.loaded["socket.core"]
    if type(sc) == "table" and type(sc.gettime) == "function" then
        return tonumber(sc.gettime()) or 0
    end
    if os and type(os.clock) == "function" then
        return tonumber(os.clock()) or 0
    end
    if GetCurRealTime then
        return tonumber(GetCurRealTime()) or 0
    end
    return 0
end

local function inferKind(url)
    local s = string.lower(tostring(url or ""))
    if s:find("/chat/completions", 1, true) then return "llm" end
    if s:find("/embeddings", 1, true) then return "embed" end
    if (s:find("^http://127%.0%.0%.1:") or s:find("^http://localhost:"))
        and (s:find("/next", 1, true) or s:find("/result", 1, true)) then
        return "harness"
    end
    return "http"
end

function Response:getJson()
    if not jsonlib then return nil, "json lib unavailable" end
    local a = perfOnApi()
    if not a then
        local ok, obj = pcall(jsonlib.decode, self._body)
        if ok then return obj, nil end
        return nil, tostring(obj)
    end
    local t0, isRoot = a.PerfTickBegin()
    local ok, obj = pcall(jsonlib.decode, self._body)
    local ms = a.PerfTickEnd("http:phase:json", t0, isRoot)
    if a.PerfTickRecord then
        a.PerfTickRecord("http:kind:" .. tostring(self._kind or "http") .. ":json", ms, false)
    end
    if ok then return obj, nil end
    return nil, tostring(obj)
end

-- ---- header/status parse ----------------------------------------------------------------------
-- #802 GH #54 slice 6: INCREMENTAL chunked decoding - the state keeps the scan position and the chunks already
-- decoded, so each new byte is read once (it re-decoded the whole buffer on every pump). -> body when complete, else nil
function M.decodeChunkedStep(raw, st)
    st.pos, st.out = st.pos or 1, st.out or {}
    while true do
        local lineEnd = raw:find("\r\n", st.pos, true)
        if not lineEnd then return nil end
        local size = tonumber(raw:sub(st.pos, lineEnd - 1):match("^(%x+)") or "", 16)
        if not size then st.bad = true return nil end
        if size == 0 then return table.concat(st.out) end
        local dataStart = lineEnd + 2
        local dataEnd = dataStart + size - 1
        if #raw < dataEnd + 2 then return nil end
        st.out[#st.out + 1] = raw:sub(dataStart, dataEnd)
        st.pos = dataEnd + 3
    end
end

function M.parseResponse(buf)
    local headerEnd = buf:find("\r\n\r\n", 1, true)
    if not headerEnd then return nil end
    local head = buf:sub(1, headerEnd - 1)
    local status = tonumber(head:match("^HTTP/%d%.%d (%d%d%d)"))
    if not status then return nil, "bad status line" end
    local headers = {}
    for k, v in head:gmatch("\r\n([^:\r\n]+):%s*([^\r\n]*)") do
        headers[string.lower(k)] = v
    end
    local body = buf:sub(headerEnd + 4)
    return { status = status, headers = headers, partialBody = body }
end

-- ---- the async request state machine ----------------------------------------------------------
local pending = {}
local TIMEOUT_S = 30

-- #852 THE PUMP RUNS ONLY WHILE SOMETHING IS IN FLIGHT. The MD cue raised "aic.http.update" 20 times a second for the whole
-- game, requests or not - an MD-to-Lua event dispatch every 50 ms with nothing to do. Lua now tells MD when it is busy: on at
-- the first queued request, off when the queue empties (transitions only). MD keeps a 1 s backstop pump while idle, so a lost
-- signal delays a request by at most a second and never strands it; after a (re)load the first update states the truth.
-- GEMINI REA70-ENVELOPE-1 (#208) + #59 PERF-2: signal MD via numeric SignalObject(player, 85201|85202|85200) ->
-- 50 ms active / 200 ms slow wait after SLOW_AFTER_POLLS empty polls / 1 s idle, zero ScriptStrings, zero debug_text spam.
local HTTP_BUSY_ON_SIG = 85201
local HTTP_BUSY_SLOW_SIG = 85202
local HTTP_BUSY_OFF_SIG = 85200
M.SLOW_AFTER_POLLS = 8
local okFfi, httpFfi = pcall(require, "ffi")
if okFfi and httpFfi then
    if not pcall(function() return httpFfi.C.GetPlayerID end) then
        pcall(function() httpFfi.cdef[[ UniverseID GetPlayerID(void); ]] end)
    end
end
local function getPlayerObject()
    local pid = nil
    if type(GetPlayerID) == "function" then
        local okG, v = pcall(GetPlayerID)
        if okG and v then pid = v end
    elseif okFfi and httpFfi and httpFfi.C then
        local okG, v = pcall(function() return httpFfi.C.GetPlayerID() end)
        if okG and v then pid = v end
    end
    if pid == nil or pid == 0 or tostring(pid) == "0" or tostring(pid) == "0ULL" then return nil end
    local conv = ConvertStringTo64Bit or ConvertStringToLuaID
    if not conv then return nil end
    local okC, obj = pcall(conv, tostring(pid))
    if not okC or not obj or obj == 0 then return nil end
    return obj
end

local busyMode = nil
local emptyPolls = 0
local function setBusy(mode)
    local target = (mode == 2) and 2 or ((mode == true or mode == 1) and 1 or 0)
    if busyMode == target then return end
    if not SignalObject then return end
    local player = getPlayerObject()
    if not player then return end
    local sig = (target == 1) and HTTP_BUSY_ON_SIG or ((target == 2) and HTTP_BUSY_SLOW_SIG or HTTP_BUSY_OFF_SIG)
    local ok = pcall(SignalObject, player, sig)
    if ok then busyMode = target end
end
M.setBusy = setBusy
function M.pumpMode() return busyMode or 0 end

local Request = {}
Request.__index = Request
function M.new(method)
    return setmetatable({ method = method or "GET", headers = {}, body = "", url = nil, timeout = TIMEOUT_S }, Request)
end
function Request:setTimeout(s) self.timeout = tonumber(s) or TIMEOUT_S return self end
function Request:setUrl(u) self.url = u return self end
function Request:addHeader(k, v) self.headers[k] = v return self end
-- OPENROUTER-1: the DLL attaches the saved key itself (https only, only to the host the key was saved for); Lua never holds it
function Request:useKey(name) self.keyname = name return self end
function Request:setKind(kind)
    self.kind = (type(kind) == "string" and kind ~= "") and kind or nil
    return self
end
function Request:setBody(b)
    if type(b) == "table" and jsonlib then b = jsonlib.encode(b) end
    self.body = tostring(b or "")
    return self
end
function Request:send(cb)
    if not initLibs() then if cb then cb(nil, "aic_http libs unavailable") end return end
    local u = M.parseUrl(self.url)
    if not u then if cb then cb(nil, "bad url") end return end
    local rkind = self.kind or inferKind(self.url)
    if u.scheme == "https" then
        -- OPENROUTER-1: https goes through the DLL's worker thread; pumpOne polls it like any other pending request
        if not aicnet then if cb then cb(nil, "https needs the new core.dll - restart X4 after updating AiLive") end return end
        local ok, id, err = pcall(aicnet.request, self.method, self.url, self.headers, (self.body ~= "") and self.body or nil,
            (self.timeout or TIMEOUT_S) * 1000, self.keyname)
        if not ok or not id then if cb then cb(nil, tostring(ok and err or id)) end return end
        pending[#pending + 1] = { https = id, cb = cb, kind = rkind, state = "https", started = os and os.clock and os.clock() or 0,
            orCost = tostring(self.url):find("^https://openrouter%.ai/") ~= nil,   -- OPENROUTER-1 the spend line reads usage.cost
            orLayer = (function() local a = rawget(_G, "AI_Influence"); local l = a and a._wireLayer; if a then a._wireLayer = nil end; return l end)(),   -- LAYERS-1
            deadline = (GetCurRealTime and GetCurRealTime() or 0) + (self.timeout or TIMEOUT_S) + 5 }
        local a = rawget(_G, "AI_Influence")
        if a and a.RawCaptureSubmit then
            local okc, token = pcall(a.RawCaptureSubmit, self.method, self.body, jsonlib)
            if okc then pending[#pending].rawCapture = token end
        end
        emptyPolls = 0
        setBusy(1)
        return
    end
    local sock = socket.tcp()
    sock:settimeout(0)
    sock:connect(u.host, u.port)   -- returns timeout immediately in non-blocking mode; select confirms
    pending[#pending + 1] = {
        sock = sock, cb = cb, kind = rkind, state = "connecting",
        payload = M.buildRequest(self.method, self.url, self.headers, self.body),
        sent = 0, hBuf = "", bChunks = {}, bLen = 0, chunkBuf = "", totalBytes = 0,
        started = os and os.clock and os.clock() or 0,
        deadline = (GetCurRealTime and GetCurRealTime() or 0) + (self.timeout or TIMEOUT_S),
    }
    -- CODEX RAW: optional, passive diagnostics only after the real payload entered this queue.
    local a=rawget(_G,"AI_Influence")
    if a and a.RawCaptureSubmit then
        local ok,token=pcall(a.RawCaptureSubmit,self.method,self.body,jsonlib)
        if ok then pending[#pending].rawCapture=token end
    end
    emptyPolls = 0
    setBusy(1)   -- #852 the fast pump starts
end

-- #802 a finished request's callback runs AFTER the pump loop (M.update), never inline while other requests are visited
-- GEMINI #59 PERF-8: O(1) FIFO off-pump callback queue + shared 4 ms budgeted frame work queue
local done = {}
local cbQueue, cbHead, cbTail = {}, 1, 0
local cbPaced = false
M.CB_BUDGET_MS = 4.0

local function finish(p, resp, err)
    if p.sock then pcall(function() p.sock:close() end) end
    if p.https and p.state ~= "done" and err and aicnet then pcall(aicnet.cancel, p.https) end
    p.state = "done"
    -- No headers, response contents or error text leave the transport observer.
    local a=rawget(_G,"AI_Influence")
    if p.rawCapture and a and a.RawCaptureComplete then
        pcall(a.RawCaptureComplete,p.rawCapture,resp and resp._status or nil,err~=nil)
    end
    if p.cb then
        done[#done + 1] = { cb = p.cb, resp = resp, err = err, kind = p.kind or (resp and resp._kind) or "http" }
    end
end

local function timePhase(pf, name, fn, a1, a2, a3, a4)
    if not pf then return fn(a1, a2, a3, a4) end
    local t0, isRoot = pf.PerfTickBegin()
    local ok, r1, r2, r3 = pcall(fn, a1, a2, a3, a4)
    pf.PerfTickEnd(name, t0, isRoot)
    if not ok then error(r1, 0) end
    return r1, r2, r3
end

local function httpsPollIo(p) return aicnet.poll(p.https) end
local function tcpSelectIo(p) return socket.select(nil, { p.sock }, 0) end
local function tcpSendIo(p) return p.sock:send(p.payload, p.sent + 1) end
local function tcpRecvIo(p) return p.sock:receive(65536) end

local function finishHttpsBody(p, st, body, err)
    if st == 0 then
        finish(p, nil, tostring(err or "https request failed"))
        return
    end
    if p.orCost and st == 200 and type(body) == "string" then   -- OPENROUTER-1: what OpenRouter says this reply cost
        local tail = (#body > 1024) and body:sub(-1024) or body
        local c = tail:match('"cost"%s*:%s*([%d%.eE%-]+)')
        if not c and #body > 1024 then
            c = body:match('"cost"%s*:%s*([%d%.eE%-]+)')
        end
        local a = rawget(_G, "AI_Influence")
        if c and a and a.OpenRouterSpendAdd then pcall(a.OpenRouterSpendAdd, tonumber(c), nil, p.orLayer) end
    end
    finish(p, Response.new(st, {}, body or "", p.kind))
end

local function processReceived(p, got, fresh, closed)
    if fresh then p.totalBytes = (p.totalBytes or 0) + #got end
    -- #802b a runaway response is ended with an explicit error, not buffered without bound (a chat reply is ~1-20 KB)
    if (p.totalBytes or 0) > (M.MAX_RESPONSE or 4194304) then finish(p, nil, "response too large") return true end
    -- #802 GH #54 slice 6: nothing new and not closed -> nothing to parse (it re-parsed the whole buffer every pump)
    M.parses = (M.parses or 0) + 1
    if not p.head then
        if fresh then p.hBuf = (p.hBuf or "") .. got end
        local parsed, perr = M.parseResponse(p.hBuf or "")
        if parsed then
            p.head = { status = parsed.status, headers = parsed.headers }
            p.te = tostring(parsed.headers["transfer-encoding"] or ""):lower()
            p.isChunked = p.te:find("chunked", 1, true) ~= nil
            p.cl = tonumber(parsed.headers["content-length"])
            p.chunk = {}
            p.hBuf = nil
            if #parsed.partialBody > 0 then
                if p.isChunked then
                    p.chunkBuf = parsed.partialBody
                else
                    p.bChunks = { parsed.partialBody }
                    p.bLen = #parsed.partialBody
                end
            else
                p.chunkBuf = ""
                p.bChunks = {}
                p.bLen = 0
            end
        elseif perr then
            finish(p, nil, perr) return true
        end
    elseif fresh then
        if p.isChunked then
            p.chunkBuf = (p.chunkBuf or "") .. got
        else
            p.bChunks[#p.bChunks + 1] = got
            p.bLen = (p.bLen or 0) + #got
        end
    end
    if p.head then
        if p.isChunked then
            local bodyDone = M.decodeChunkedStep(p.chunkBuf or "", p.chunk)
            if bodyDone then finish(p, Response.new(p.head.status, p.head.headers, bodyDone, p.kind)) return true end
            if p.chunk.bad then finish(p, nil, "bad chunk") return true end
            if (p.chunk.pos or 1) > 1 then
                p.chunkBuf = (p.chunkBuf or ""):sub(p.chunk.pos)
                p.chunk.pos = 1
            end
            if closed then
                local rem = M.decodeChunked(p.chunkBuf or "") or (p.chunkBuf or "")
                local pre = (p.chunk.out and #p.chunk.out > 0) and table.concat(p.chunk.out) or ""
                finish(p, Response.new(p.head.status, p.head.headers, pre .. rem, p.kind)) return true
            end
        else
            if p.cl and (p.bLen or 0) >= p.cl then
                local full = table.concat(p.bChunks or {})
                finish(p, Response.new(p.head.status, p.head.headers, full:sub(1, p.cl), p.kind)) return true
            end
            if closed then
                local full = table.concat(p.bChunks or {})
                finish(p, Response.new(p.head.status, p.head.headers, full, p.kind)) return true
            end
        end
    elseif closed then
        finish(p, nil, "connection closed before headers") return true
    end
    return false
end

local function pumpOne(p)
    local pf = perfOnApi()
    if p.state == "https" then   -- OPENROUTER-1: the DLL's worker thread does the I/O; poll its result
        local st, body, err = timePhase(pf, "http:phase:io", httpsPollIo, p)
        if st ~= nil then
            timePhase(pf, "http:phase:body", finishHttpsBody, p, st, body, err)
            return true
        end
        if GetCurRealTime and GetCurRealTime() > p.deadline then finish(p, nil, "timeout") return true end
        return false
    end
    local prog = false
    if p.state == "connecting" then
        local _, writable = timePhase(pf, "http:phase:io", tcpSelectIo, p)
        if writable and #writable > 0 then p.state = "sending"; prog = true end
    end
    if p.state == "sending" then
        local prevSent = p.sent or 0
        local i, err, last = timePhase(pf, "http:phase:io", tcpSendIo, p)
        if i then p.sent = i elseif last then p.sent = last end
        if (p.sent or 0) > prevSent then prog = true end
        if err and err ~= "timeout" then finish(p, nil, "send: " .. tostring(err)) return true end
        if p.sent >= #p.payload then p.state = "receiving"; prog = true end
    end
    if p.state == "receiving" then
        local data, err, partial = timePhase(pf, "http:phase:io", tcpRecvIo, p)
        local got = data or partial
        local fresh = (got ~= nil and #got > 0)
        if fresh then prog = true end
        local closed = (err == "closed")
        if closed then prog = true end
        if fresh or closed then
            local finished = timePhase(pf, "http:phase:body", processReceived, p, got, fresh, closed)
            if finished then return true end
        end
    end
    if GetCurRealTime and GetCurRealTime() > p.deadline then
        finish(p, nil, "timeout") return true
    end
    return prog
end

local function runOneCallback(d)
    local pf = perfOnApi()
    if not pf then
        pcall(d.cb, d.resp, d.err)
        return
    end
    local t0, isRoot = pf.PerfTickBegin()
    pcall(d.cb, d.resp, d.err)
    local ms = pf.PerfTickEnd("http:phase:cb", t0, isRoot)
    if pf.PerfTickRecord then
        pf.PerfTickRecord("http:kind:" .. tostring(d.kind or "http") .. ":cb", ms, false)
    end
end

function M.SetCallbackPaced(on) cbPaced = (on == true); return cbPaced end
function M.isCallbackPaced() return cbPaced end
function M.callbackQueueCount() return (cbTail >= cbHead) and (cbTail - cbHead + 1) or 0 end
function M.clearCallbackQueue() cbQueue, cbHead, cbTail = {}, 1, 0 end

function M.drainCallbacks(budgetMs)
    if cbHead > cbTail then return 0 end
    local budget = tonumber(budgetMs) or tonumber(M.CB_BUDGET_MS) or 4.0
    local multi = (cbTail > cbHead)
    local tStart = multi and budgetClock() or 0
    local ran = 0
    while cbHead <= cbTail do
        local d = cbQueue[cbHead]
        cbQueue[cbHead] = nil
        cbHead = cbHead + 1
        if cbHead > cbTail then cbQueue, cbHead, cbTail = {}, 1, 0 end
        runOneCallback(d)
        ran = ran + 1
        if cbHead > cbTail then break end
        if not multi then
            multi = true
            tStart = budgetClock()
        elseif budget >= 0 and ((budgetClock() - tStart) * 1000) >= budget then
            break
        end
    end
    return ran
end

function M.update()
    local anyProgress = false
    for i = #pending, 1, -1 do
        local p = pending[i]
        if p.state == "done" then
            anyProgress = true
            table.remove(pending, i)
        else
            local ok, res = pcall(pumpOne, p)
            if not ok then
                anyProgress = true
                finish(p, nil, "pump error: " .. tostring(res))
            elseif res == true then
                anyProgress = true
            end
            if p.state == "done" then
                anyProgress = true
                table.remove(pending, i)
            end   -- #802 out of the queue before its callback runs
        end
    end
    -- #802 callbacks after the loop: a slow handler no longer delays the other requests in the same pump
    local q = done
    done = {}
    if #q > 0 then anyProgress = true end
    if cbPaced then
        for _, d in ipairs(q) do
            cbTail = cbTail + 1
            cbQueue[cbTail] = d
        end
    else
        for _, d in ipairs(q) do runOneCallback(d) end
    end
    if #pending == 0 then
        emptyPolls = 0
        setBusy(0)   -- #852 idle only when nothing is left
    elseif anyProgress then
        emptyPolls = 0
        setBusy(1)
    else
        emptyPolls = emptyPolls + 1
        setBusy((emptyPolls >= (M.SLOW_AFTER_POLLS or 8)) and 2 or 1)
    end
end
function M.pendingCount() return #pending end

-- GEMINI #59 PERF-8: shared O(1) FIFO budgeted frame work queue on AI_Influence
do
    local A = rawget(_G, "AI_Influence")
    if type(A) ~= "table" then A = {}; _G.AI_Influence = A end
    local fwQueue, fwHead, fwTail = {}, 1, 0
    local fwGen = tonumber(A._frameWorkGen) or 0
    A.FRAME_WORK_BUDGET_MS = A.FRAME_WORK_BUDGET_MS or 4.0
    A._frameWorkPaced = (A._frameWorkPaced == true)
    A._frameWorkGen = fwGen

    function A.SetFrameWorkPaced(on)
        A._frameWorkPaced = (on == true)
        return A._frameWorkPaced
    end
    function A.FrameWorkPending()
        return (fwTail >= fwHead) and (fwTail - fwHead + 1) or 0
    end
    function A.FrameWorkClear()
        fwQueue, fwHead, fwTail = {}, 1, 0
        fwGen = fwGen + 1
        A._frameWorkGen = fwGen
        return true
    end
    function A.FrameWorkEnqueue(tag, fn)
        if type(fn) ~= "function" then return false end
        if A._frameWorkPaced ~= true then
            local ok, err = pcall(fn)
            if not ok then log("FrameWork sync error (" .. tostring(tag) .. "): " .. tostring(err)) end
            return ok
        end
        fwTail = fwTail + 1
        fwQueue[fwTail] = { tag = tostring(tag or "work"), fn = fn }
        return true
    end
    function A.FrameWorkTick(budgetMs)
        if fwHead > fwTail then return 0 end
        local budget = tonumber(budgetMs) or tonumber(A.FRAME_WORK_BUDGET_MS) or 4.0
        local tStart = budgetClock()
        local ran = 0
        while fwHead <= fwTail do
            local item = fwQueue[fwHead]
            fwQueue[fwHead] = nil
            fwHead = fwHead + 1
            if fwHead > fwTail then fwQueue, fwHead, fwTail = {}, 1, 0 end
            local pf = perfOnApi()
            local ok, err
            if pf then
                local t0, isRoot = pf.PerfTickBegin()
                ok, err = pcall(item.fn)
                local wMs = pf.PerfTickEnd("work:" .. item.tag, t0, isRoot) or 0
                local thr = tonumber(pf.PERF_SLOW_MS) or 8.0
                if wMs > thr and DebugError then
                    DebugError(string.format("[AICHAT][PERF] AIC PERF SLOW work:%s ms=%.2f", item.tag, wMs))
                end
            else
                ok, err = pcall(item.fn)
            end
            if not ok then log("FrameWork error (" .. item.tag .. "): " .. tostring(err)) end
            ran = ran + 1
            if fwHead > fwTail then break end
            if budget >= 0 and ((budgetClock() - tStart) * 1000) >= budget then
                break
            end
        end
        return ran
    end
    function A.HttpCallbackTick(budgetMs)
        return M.drainCallbacks(budgetMs)
    end
end

-- pump wiring: the MD cue raises this every 50ms; throttle by real time (sinza-proof)
local lastUpdate = 0
local function onUpdate()
    local now = GetCurRealTime and GetCurRealTime() or 0
    if (now - lastUpdate) < 0.05 then return end
    lastUpdate = now
    M.update()
end
if RegisterEvent then
    RegisterEvent("aic.http.update", onUpdate)
    RegisterEvent("AIChat.mod_reset", function()
        M.clearCallbackQueue()
        local a = rawget(_G, "AI_Influence")
        if a and a.FrameWorkClear then a.FrameWorkClear() end
    end)
end

AIC_HTTP = M   -- global export: addon files are loaded directly (no require path), callers use this handle
log("aic_http.lua loaded")   -- #876 the health check counts this file as started
return M
