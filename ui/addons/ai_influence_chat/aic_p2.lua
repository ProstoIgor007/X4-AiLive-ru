-- aic_p2.lua - SPEC-P2-API-2: Player2 Desktop App API (v0.10.97) helpers & transport extensions.
-- Pure ASCII. Loaded after aic_local.lua and before aic_telemetry.lua / aic_tune_codex.lua (ui.xml).
-- Exposes dynamic port discovery, client_version/joules tracking, per-feature resource headers,
-- AI profile prefix routing, strict json_schema intent helper, base64 LE float32 embedding decoder,
-- native Player2 Jev (/v1/decisions) client, opt-in Player2 scrubbed log upload, read-only global
-- advisory fetch, and hardened STT backend (keyterms + start/stop/cleanup). No UI layout, no TTS.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][P2] " .. tostring(m)) end end
local function rt()
    local g = rawget(_G, "GetCurRealTime")
    local ok, v = pcall(function() return g and tonumber(g()) end)
    return (ok and v) or 0
end

local DEFAULT_PORT = 4315
local DEFAULT_GAME_KEY = "019bc2c3-f234-74bd-a4e3-ebdb6092f5ec"

-- Persisted settings defaults (bound in aic_tune_codex.lua / aic_rows_codex.lua BEFORE aic_tune.lua loads)
A.P2 = A.P2 or {}
if A.P2.profile == nil then A.P2.profile = "" end           -- o_p2Profile: "" = use player2-resource routing
if A.P2.strictSchema == nil then A.P2.strictSchema = false end -- o_p2Schema: OFF until live multi-provider proof
if A.P2.b64Embed == nil then A.P2.b64Embed = false end      -- o_p2B64Embed: OFF until live-verified
if A.P2.logUpload == nil then A.P2.logUpload = false end    -- o_p2LogUpload: OFF (opt-in error upload via Player2)
if A.P2.advisory == nil then A.P2.advisory = false end      -- o_p2Advisory: OFF (read-only global advisory on Health)
if A.P2.stt == nil then A.P2.stt = false end                -- internal STT gate (no UI toggle until menu mic exists)

-- Optional developer-curated per-resource chat model suggestion map (never applied on embeddings)
A.P2_SUGGESTED_MODEL = A.P2_SUGGESTED_MODEL or {}

A._p2 = A._p2 or {
    port = DEFAULT_PORT,
    portSource = "default",
    portCheckedAt = -100,
    clientVersion = nil,
    joules = nil,
    patronTier = nil,
    joulesAt = 0,
    joules402At = -100,
    joulesInflight = false,
    profiles = nil,
    profilesAt = 0,
    catalog = {},
    advisory = nil,
    advisoryChecked = false,
    advisoryAvailable = false,
    logUploadBlocked = false,
    stt = { state = "idle", lang = nil, languages = nil, startedAt = 0, active = false, gen = 0 },
}

-- ---- RFC 3986 encoding & sanitization helpers ----------------------------------------------------
function A.P2UrlEncode(s)
    return (tostring(s or ""):gsub("([^%w%-_%.~])", function(c)
        return string.format("%%%02X", string.byte(c))
    end))
end

local function trim(s)
    return (tostring(s == nil and "" or s):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function gameKeyNow()
    local o = A.backendOverride
    if A.backendProvider == "player2" and type(o) == "table" and type(o.key) == "string" and o.key ~= "" then
        return o.key
    end
    return DEFAULT_GAME_KEY
end

local function p2JsonLib()
    local h = rawget(_G, "AIC_HTTP")
    if type(h) == "table" then
        if type(h.initLibs) == "function" then pcall(h.initLibs) end
        if type(h.json) == "function" then
            local ok, j = pcall(h.json)
            if ok and type(j) == "table" and j.encode and j.decode then return j end
        end
    end
    local j = rawget(_G, "json")
    if type(j) == "table" and j.encode and j.decode then return j end
    if type(A._codecRxi) == "table" and A._codecRxi.encode and A._codecRxi.decode then return A._codecRxi end
    return nil
end

local function p2HttpNew(method)
    local h = rawget(_G, "AIC_HTTP")
    if not (type(h) == "table" and type(h.new) == "function") then return nil end
    if type(h.initLibs) == "function" then pcall(h.initLibs) end
    local ok, req = pcall(h.new, method or "GET")
    return (ok and type(req) == "table") and req or nil
end

-- ---- Safe env / port path discovery (file read delegates to aic_journal A.JournalReadText) -----
local function p2AppDataDir()
    if type(A._p2AppDataOverride) == "string" and A._p2AppDataOverride ~= "" then
        return A._p2AppDataOverride
    end
    local osTbl = rawget(_G, "os")
    if type(osTbl) == "table" and type(osTbl.getenv) == "function" then
        local ok, v = pcall(osTbl.getenv, "APPDATA")
        if ok and type(v) == "string" and v ~= "" then return v end
    end
    local okf, ffi = pcall(require, "ffi")
    if okf and type(ffi) == "table" and ffi.C then
        pcall(ffi.cdef, "const char* getenv(const char* name);")
        local okG, ptr = pcall(function() return ffi.C.getenv("APPDATA") end)
        if okG and ptr ~= nil then
            local okS, str = pcall(ffi.string, ptr)
            if okS and type(str) == "string" and str ~= "" then return str end
        end
        pcall(ffi.cdef, "const char* GetSaveFolderPath(void);")
        local okSv, svPtr = pcall(function() return ffi.C.GetSaveFolderPath() end)
        if okSv and svPtr ~= nil then
            local okS, sv = pcall(ffi.string, svPtr)
            if okS and type(sv) == "string" then
                local userRoot = sv:match("^([A-Za-z]:[/\\][Uu]sers[/\\][^/\\]+)[/\\]")
                if userRoot then return userRoot .. "\\AppData\\Roaming" end
            end
        end
    end
    return nil
end

function A.P2PortFilePath()
    if type(A._p2PortPathOverride) == "string" and A._p2PortPathOverride ~= "" then
        return A._p2PortPathOverride
    end
    local appdata = p2AppDataDir()
    if not appdata or appdata == "" then return nil end
    return (appdata:gsub("[/\\]+$", "")) .. "\\game.player2.client\\api.port"
end

function A.P2ParsePort(raw)
    if type(raw) ~= "string" then return nil end
    local digits = trim(raw):match("^(%d+)$")
    if not digits then return nil end
    local p = tonumber(digits)
    if not p or p ~= math.floor(p) or p < 1024 or p > 65535 then return nil end
    return p
end

-- Discover Player2 dynamic API port from %APPDATA%\game.player2.client\api.port (fallback 4315).
-- force = false: uses cached port unless not checked yet; true: 5s cooldown; "now": unthrottled (tests/recovery).
function A.P2DiscoverPort(force)
    local P = A._p2
    local now = rt()
    if force ~= "now" then
        if not force and P.portCheckedAt >= 0 then return P.port end
        if force and P.portCheckedAt >= 0 and now >= P.portCheckedAt and (now - P.portCheckedAt) < 5 then
            return P.port
        end
    end
    P.portCheckedAt = now
    local path = A.P2PortFilePath()
    local reader = A._p2ReadFileOverride or A.JournalReadText
    if path and type(reader) == "function" then
        local okR, raw = pcall(reader, path, 64)
        if okR and type(raw) == "string" then
            local parsed = A.P2ParsePort(raw)
            if parsed then
                if parsed ~= P.port or P.portSource ~= "api.port" then
                    log("discovered Player2 port " .. tostring(parsed) .. " from api.port")
                end
                P.port, P.portSource = parsed, "api.port"
                return P.port
            end
        end
    end
    P.port, P.portSource = DEFAULT_PORT, "default"
    return P.port
end

function A.P2Port()
    if A._p2.portCheckedAt < 0 then return A.P2DiscoverPort(false) end
    return A._p2.port or DEFAULT_PORT
end

function A.P2RootBase(overrideBase)
    if type(overrideBase) == "string" then
        local b = trim(overrideBase):gsub("/+$", "")
        -- Ignore legacy persisted default so dynamic port discovery takes effect automatically.
        if b ~= "" and b ~= ("http://127.0.0.1:" .. tostring(DEFAULT_PORT)) then
            return b
        end
    end
    return "http://127.0.0.1:" .. tostring(A.P2DiscoverPort(false))
end

function A.P2ProfileClean(v)
    if type(v) ~= "string" then return nil end
    local s = trim(v)
    if s == "" then return "" end
    if #s > 64 or s:find("%s") or s:find("[/\\%?#\"%%]") or s:find("..", 1, true) then return nil end
    if not s:find("^[A-Za-z0-9][A-Za-z0-9%._:%-]*$") then return nil end
    return s
end

function A.P2SetProfile(v)
    local c = A.P2ProfileClean(v)
    if c == nil then return false end
    local prev = tostring(A.P2.profile or "")
    A.P2.profile = c
    if prev ~= c and A.LlmServiceReset then
        pcall(A.LlmServiceReset, "Player2 AI profile changed")
    end
    return true
end

function A.P2ChatBase(overrideBase)
    local root = A.P2RootBase(overrideBase)
    local prof = A.P2ProfileClean(A.P2 and A.P2.profile or "")
    if prof and prof ~= "" then
        return root .. "/" .. A.P2UrlEncode(prof)
    end
    return root
end

function A.P2Live()
    local hb = rawget(A, "_player2Heartbeat")
    return type(hb) == "table" and tonumber(hb.status) == 200
end

-- ---- Per-feature resource & suggested-model headers ----------------------------------------------
function A.P2ResourceClean(v)
    if type(v) ~= "string" then return nil end
    local s = trim(v):lower()
    if s == "" or #s > 64 or not s:find("^[a-z0-9][a-z0-9%-]*$") then return nil end
    return s
end

function A.P2ResourceFor(opts, kind)
    if kind == "embed" then return "embeddings" end
    if kind == "jev" then return "jev" end
    if kind == "logs" then return "debug-logs" end
    if type(opts) == "table" and (opts._dev == true or opts.cat == "dev") then return "dev" end
    local layer = A.LayerFor and A.LayerFor(opts) or nil
    local clean = layer and A.P2ResourceClean(layer) or nil
    return clean or "chat"
end

function A.P2SuggestedModelFor(res, kind)
    -- Embeddings never send player2-suggested-model (Player2 400/402s with no fallback).
    if kind == "embed" or kind == "jev" or kind == "logs" then return nil end
    local prof = A.P2ProfileClean(A.P2 and A.P2.profile or "")
    if prof and prof ~= "" then return nil end
    local m = type(A.P2_SUGGESTED_MODEL) == "table" and A.P2_SUGGESTED_MODEL[res] or nil
    if type(m) ~= "string" then return nil end
    m = trim(m)
    if m == "" or #m > 120 or m:find("[%c%s]") then return nil end
    return m
end

-- ---- Strict json_schema for narrow fixed-shape callers (aic_intent.lua fallback) -----------------
function A.P2IntentSchema()
    return {
        type = "json_schema",
        json_schema = {
            name = "ailive_intent_read",
            strict = true,
            schema = {
                type = "object",
                additionalProperties = false,
                required = { "intent", "readings", "offers", "wants", "demand" },
                properties = {
                    intent = {
                        type = "string",
                        enum = { "none", "gift", "bribe", "deal", "persuade", "threaten", "claim", "poach", "unclear" },
                    },
                    readings = { type = "string" },
                    offers = { type = "string" },
                    wants = { type = "string" },
                    demand = { type = "string", enum = { "clear", "vague" } },
                },
            },
        },
    }
end

-- Returns responseFormatTable_or_nil, isSchemaBoolean, fallbackFormat_or_nil.
function A.P2ResolveResponseFormat(be, opts, stepRf)
    local noSchema = type(A._noJsonSchema) == "table" and A._noJsonSchema[be and be.url]
    if stepRf ~= nil then
        if type(stepRf) == "table" and stepRf.type == "json_schema" then
            if noSchema or (opts and opts._schemaFallback) then
                return { type = "json_object" }, false, nil
            end
            return stepRf, true, { type = "json_object" }
        end
        return stepRf, false, nil
    end
    local reqRf = opts and opts.response_format or nil
    if type(reqRf) == "table" and reqRf.type == "json_schema" then
        if noSchema or (opts and opts._schemaFallback) then
            return { type = "json_object" }, false, nil
        end
        return reqRf, true, { type = "json_object" }
    end
    if type(be) == "table" and be.provider == "player2" and A.P2 and A.P2.strictSchema == true
        and type(opts) == "table" and opts.p2Schema == "intent"
        and not opts._schemaFallback and not noSchema then
        return A.P2IntentSchema(), true, nil
    end
    return reqRf, false, nil
end

-- ---- Health, Joules, Profiles, Catalog & Global Advisory -----------------------------------------
function A.P2OnBackendConfig()
    if A._p2.portCheckedAt < 0 then A.P2DiscoverPort(false) end
    local be = A.ActiveBackend and A.ActiveBackend() or nil
    if be and be.provider == "player2" and A._player2HeartbeatReady and A.Player2HeartbeatTick then
        local st = A._player2Heartbeat
        if not (type(st) == "table" and tonumber(st.at)) then
            pcall(A.Player2HeartbeatTick)
        end
    end
end

function A.P2OnHealth(status, obj, err)
    local P = A._p2
    status = tonumber(status) or 0
    if status == 200 then
        if type(obj) == "table" and type(obj.client_version) == "string" and obj.client_version ~= "" then
            P.clientVersion = obj.client_version
        end
        if (P.joulesAt or 0) == 0 then pcall(A.P2FetchJoules) end
        if A.P2 and A.P2.advisory == true and not P.advisoryChecked then pcall(A.P2FetchAdvisory) end
    elseif status == 0 or err then
        A.P2DiscoverPort(true)
    end
end

function A.P2FetchJoules(cb, force)
    if type(cb) ~= "function" then
        if type(force) == "function" then cb, force = force, cb
        else
            if force == nil and cb ~= nil then force = cb end
            cb = nil
        end
    end
    local P = A._p2
    local be = A.ActiveBackend and A.ActiveBackend() or nil
    if be and be.provider ~= "player2" and not force then
        if cb then cb(false, "not on Player2") end
        return false
    end
    if P.joulesInflight then
        if cb then cb(false, "joules request already in flight") end
        return false
    end
    local now = rt()
    local gap = (force == "402") and 15 or 300
    if force ~= "now" and (P.joulesAt or 0) > 0 and now >= P.joulesAt and (now - P.joulesAt) < gap then
        if cb then cb(true, P.joules, P.patronTier) end
        return false
    end
    local req = p2HttpNew("GET")
    if not req then
        if cb then cb(false, "HTTP transport unavailable") end
        return false
    end
    local url = A.P2RootBase(A.backendOverride and A.backendOverride.base) .. "/v1/joules"
    P.joulesInflight = true
    local sentOk, sendErr = pcall(function()
        req:setUrl(url)
        req:addHeader("player2-game-key", gameKeyNow())
        if req.setTimeout then req:setTimeout(10) end
        req:send(function(resp, rerr)
            P.joulesInflight = false
            P.joulesAt = rt()
            if rerr or not resp then
                if cb then cb(false, tostring(rerr or "joules fetch failed")) end
                return
            end
            local st = (resp.getStatus and resp:getStatus()) or 0
            if st ~= 200 then
                if cb then cb(false, "HTTP " .. tostring(st)) end
                return
            end
            local obj = resp.getJson and resp:getJson() or nil
            if type(obj) ~= "table" or tonumber(obj.joules) == nil then
                if cb then cb(false, "bad joules json") end
                return
            end
            -- Privacy: extract ONLY balance and patron_tier; never retain or log user_id.
            P.joules = tonumber(obj.joules)
            P.patronTier = (type(obj.patron_tier) == "string") and obj.patron_tier or ""
            if cb then cb(true, P.joules, P.patronTier) end
        end)
    end)
    if not sentOk then
        P.joulesInflight = false
        if cb then cb(false, tostring(sendErr)) end
        return false
    end
    return true
end

function A.P2On402()
    local P = A._p2
    local now = rt()
    if P.joulesInflight or (P.joules402At and now >= P.joules402At and (now - P.joules402At) < 15) then
        return false
    end
    P.joules402At = now
    return A.P2FetchJoules(nil, "402")
end

function A.P2FetchProfiles(cb)
    local req = p2HttpNew("GET")
    if not req then if cb then cb(false, "HTTP transport unavailable") end return false end
    local url = A.P2RootBase(A.backendOverride and A.backendOverride.base) .. "/v1/ai_profiles"
    local ok, err = pcall(function()
        req:setUrl(url)
        req:addHeader("player2-game-key", gameKeyNow())
        if req.setTimeout then req:setTimeout(10) end
        req:send(function(resp, rerr)
            if rerr or not resp or (resp.getStatus and resp:getStatus() ~= 200) then
                if cb then cb(false, rerr or ("HTTP " .. tostring(resp and resp.getStatus and resp:getStatus() or 0))) end
                return
            end
            local obj = resp.getJson and resp:getJson() or nil
            if type(obj) ~= "table" then if cb then cb(false, "bad profiles json") end return end
            local out = {}
            for _, it in ipairs(obj) do
                if type(it) == "table" and type(it.name) == "string" and it.name ~= "" then
                    out[#out + 1] = {
                        id = tostring(it.id or ""),
                        name = it.name,
                        base_url = tostring(it.base_url or ""),
                    }
                end
            end
            A._p2.profiles, A._p2.profilesAt = out, rt()
            if cb then cb(true, out) end
        end)
    end)
    if not ok and cb then cb(false, tostring(err)) end
    return ok
end

local VALID_CATALOG_KINDS = { llm = true, image_gen = true, image_edit = true, tts = true, embedding = true, video = true }
function A.P2FetchCatalog(kind, cb)
    if type(kind) == "function" then cb, kind = kind, nil end
    local req = p2HttpNew("GET")
    if not req then if cb then cb(false, "HTTP transport unavailable") end return false end
    local q = (type(kind) == "string" and VALID_CATALOG_KINDS[kind]) and ("?kind=" .. kind) or ""
    local url = A.P2RootBase(A.backendOverride and A.backendOverride.base) .. "/v1/catalog/models" .. q
    local ok, err = pcall(function()
        req:setUrl(url)
        req:addHeader("player2-game-key", gameKeyNow())
        if req.setTimeout then req:setTimeout(15) end
        req:send(function(resp, rerr)
            if rerr or not resp or (resp.getStatus and resp:getStatus() ~= 200) then
                if cb then cb(false, rerr or ("HTTP " .. tostring(resp and resp.getStatus and resp:getStatus() or 0))) end
                return
            end
            local obj = resp.getJson and resp:getJson() or nil
            if type(obj) ~= "table" or type(obj.data) ~= "table" then
                if cb then cb(false, "bad catalog json") end
                return
            end
            local out = {}
            for _, m in ipairs(obj.data) do
                if type(m) == "table" and type(m.id) == "string" and m.id ~= "" then
                    out[#out + 1] = {
                        id = m.id,
                        name = tostring(m.name or m.id),
                        kind = tostring(m.kind or ""),
                        description = tostring(m.description or ""),
                        patron_only = m.patron_only == true,
                        thinking = m.thinking == true,
                        price = type(m.price) == "table" and { joules = tonumber(m.price.joules), per = tostring(m.price.per or "") } or nil,
                    }
                end
            end
            A._p2.catalog[kind or "all"] = out
            if cb then cb(true, out) end
        end)
    end)
    if not ok and cb then cb(false, tostring(err)) end
    return ok
end

local function sanitizeAdvisory(val)
    local s = tostring(val or "")
    if A.StripTextCodes then s = A.StripTextCodes(s) end
    if A.Utf8Clean then s = A.Utf8Clean(s) end
    s = s:gsub("[%c]", " "):gsub("%s+", " ")
    s = trim(s)
    if #s > 240 then s = s:sub(1, 237) .. "..." end
    return s
end

-- Read-only advisory from /v1/games/{game_id}/data/global?key=advisory (NEVER written to prompts or saved).
function A.P2FetchAdvisory(cb, force)
    local P = A._p2
    if not (A.P2 and A.P2.advisory == true) then
        if cb then cb(false, nil, "advisory is off") end
        return false
    end
    if P.advisoryChecked and not force then
        if cb then cb(P.advisoryAvailable, P.advisory) end
        return false
    end
    local req = p2HttpNew("GET")
    if not req then if cb then cb(false, nil, "HTTP transport unavailable") end return false end
    local url = A.P2RootBase(A.backendOverride and A.backendOverride.base)
        .. "/v1/games/" .. A.P2UrlEncode(gameKeyNow()) .. "/data/global?key=advisory"
    local ok, err = pcall(function()
        req:setUrl(url)
        req:addHeader("player2-game-key", gameKeyNow())
        if req.setTimeout then req:setTimeout(10) end
        req:send(function(resp, rerr)
            P.advisoryChecked = true
            if rerr or not resp then
                P.advisoryAvailable, P.advisory = false, nil
                if cb then cb(false, nil, tostring(rerr or "advisory fetch failed")) end
                return
            end
            local st = (resp.getStatus and resp:getStatus()) or 0
            if st == 404 then
                P.advisoryAvailable, P.advisory = false, nil
                if cb then cb(false, nil) end
                return
            end
            if st ~= 200 then
                P.advisoryAvailable, P.advisory = false, nil
                if cb then cb(false, nil, "HTTP " .. tostring(st)) end
                return
            end
            local raw = (resp.getBody and resp:getBody()) or ""
            if type(raw) == "string" and #raw > 4096 then
                P.advisoryAvailable, P.advisory = false, nil
                log("ignored oversized global advisory (" .. tostring(#raw) .. " bytes)")
                if cb then cb(false, nil, "advisory too large") end
                return
            end
            local obj = resp.getJson and resp:getJson() or nil
            local txt = (type(obj) == "table" and type(obj.value) == "string") and sanitizeAdvisory(obj.value) or ""
            if txt == "" then
                P.advisoryAvailable, P.advisory = false, nil
                if cb then cb(false, nil) end
                return
            end
            P.advisoryAvailable, P.advisory = true, txt
            if cb then cb(true, txt) end
        end)
    end)
    if not ok then
        P.advisoryChecked = true
        if cb then cb(false, nil, tostring(err)) end
    end
    return ok
end

function A.P2ClientVersion() return A._p2.clientVersion end
function A.P2Advisory() return (A.P2 and A.P2.advisory == true and A._p2.advisoryAvailable) and A._p2.advisory or nil end
function A.P2JoulesLine()
    local P = A._p2
    if P.joules == nil then return "Joules: not fetched yet" end
    local tier = (type(P.patronTier) == "string" and P.patronTier ~= "") and (" (" .. P.patronTier .. ")") or ""
    return string.format("%d J%s", math.floor(P.joules), tier)
end
function A.P2BackendSummary(st)
    if type(st) ~= "table" or st.provider ~= "player2" then return nil end
    local P, parts = A._p2, { "player2  /  :" .. tostring(A.P2Port()) }
    if type(P.clientVersion) == "string" and P.clientVersion ~= "" then
        parts[#parts + 1] = "App " .. P.clientVersion
    end
    if P.joules ~= nil then parts[#parts + 1] = A.P2JoulesLine() end
    local prof = A.P2ProfileClean and A.P2ProfileClean(A.P2 and A.P2.profile or "") or ""
    if prof ~= "" then parts[#parts + 1] = "profile=" .. prof end
    return table.concat(parts, "  |  ")
end
function A.P2Status()
    local P = A._p2
    return {
        live = A.P2Live(),
        port = A.P2Port(),
        portSource = P.portSource,
        clientVersion = P.clientVersion,
        joules = P.joules,
        patronTier = P.patronTier,
        profile = tostring((A.P2 and A.P2.profile) or ""),
        advisory = A.P2Advisory(),
        stt = P.stt and P.stt.state or "idle",
    }
end
function A.P2HealthDetail()
    if A.backendProvider ~= "player2" then return nil end
    local P, parts = A._p2, {}
    if type(P.clientVersion) == "string" and P.clientVersion ~= "" then
        parts[#parts + 1] = "App " .. P.clientVersion
    end
    parts[#parts + 1] = ":" .. tostring(A.P2Port())
    if P.joules ~= nil then
        local tier = (type(P.patronTier) == "string" and P.patronTier ~= "") and (" " .. P.patronTier) or ""
        parts[#parts + 1] = string.format("%d J%s", math.floor(P.joules), tier)
    end
    if A.P2 and A.P2.profile ~= "" then parts[#parts + 1] = "profile=" .. tostring(A.P2.profile) end
    local adv = A.P2Advisory()
    if adv then parts[#parts + 1] = "notice: " .. adv end
    return table.concat(parts, " | ")
end

-- ---- Strict Base64 LE IEEE-754 float32 decoder (never uses lenient AI_Influence.B64Decode) ----
local B64_ALPHA = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local B64_MAP = {}
for i = 1, 64 do B64_MAP[B64_ALPHA:sub(i, i)] = i - 1 end

local function decodeBase64Strict(b64)
    if type(b64) ~= "string" then return nil, "bad base64 type" end
    local s = b64:gsub("%s+", "")
    local n = #s
    if n == 0 or (n % 4) ~= 0 then return nil, "bad base64 length" end
    if s:sub(1, -3):find("=", 1, true) then return nil, "bad base64 padding" end
    local out = {}
    for i = 1, n, 4 do
        local ch1, ch2, ch3, ch4 = s:sub(i, i), s:sub(i + 1, i + 1), s:sub(i + 2, i + 2), s:sub(i + 3, i + 3)
        local c1, c2 = B64_MAP[ch1], B64_MAP[ch2]
        if not c1 or not c2 then return nil, "bad base64 char" end
        local p3 = (ch3 == "=")
        local p4 = (ch4 == "=")
        if p3 and not p4 then return nil, "bad base64 padding" end
        if (p3 or p4) and (i + 3) ~= n then return nil, "bad base64 padding" end
        local c3 = (not p3) and B64_MAP[ch3] or 0
        local c4 = (not p4) and B64_MAP[ch4] or 0
        if (not p3 and not c3) or (not p4 and not c4) then return nil, "bad base64 char" end
        local val = c1 * 262144 + c2 * 4096 + c3 * 64 + c4
        out[#out + 1] = string.char(math.floor(val / 65536) % 256)
        if not p3 then out[#out + 1] = string.char(math.floor(val / 256) % 256) end
        if not p4 then out[#out + 1] = string.char(val % 256) end
    end
    return table.concat(out), nil
end

local function ldexpCompat(m, e)
    if math.ldexp then return math.ldexp(m, e) end
    return m * (2 ^ e)
end

local function isFinite(x)
    return type(x) == "number" and x == x and x > -math.huge and x < math.huge
end

function A.P2DecodeF32Base64(b64, maxDims, forcePureLua)
    local bytes, err = decodeBase64Strict(b64)
    if not bytes then return nil, err end
    local blen = #bytes
    if blen == 0 or (blen % 4) ~= 0 then return nil, "bad float32 byte length" end
    local total = blen / 4
    local count = total
    local cap = tonumber(maxDims)
    if cap and cap >= 1 then count = math.min(count, math.floor(cap)) end
    if count <= 0 then return nil, "empty float32 vector" end

    local okFfi, ffi = pcall(require, "ffi")
    if not forcePureLua and okFfi and type(ffi) == "table" and ffi.abi and ffi.abi("le") then
        local out = {}
        local fp = ffi.new("float[?]", count)
        ffi.copy(fp, bytes, count * 4)
        for i = 0, count - 1 do
            local v = tonumber(fp[i])
            if not isFinite(v) then return nil, "non-finite float32" end
            out[i + 1] = (v == 0) and 0 or v
        end
        return out, nil
    end

    local out = {}
    for i = 1, count do
        local off = (i - 1) * 4 + 1
        local b0, b1, b2, b3 = bytes:byte(off, off + 3)
        local sign = (b3 >= 128) and -1 or 1
        local exp = (b3 % 128) * 2 + math.floor(b2 / 128)
        local mant = (b2 % 128) * 65536 + b1 * 256 + b0
        if exp == 255 then return nil, "non-finite float32" end
        local v
        if exp == 0 then
            v = (mant == 0) and 0 or (sign * ldexpCompat(mant / 8388608, -126))
        else
            v = sign * ldexpCompat(1 + mant / 8388608, exp - 127)
        end
        if not isFinite(v) then return nil, "non-finite float32" end
        out[i] = v
    end
    return out, nil
end

-- ---- Player2 Native Jev Backend (POST /v1/decisions) ---------------------------------------------
function A.P2JevTransport()
    local mode = tostring((A.JEV and A.JEV.transport) or "auto")
    if mode == "openrouter" then return (A.JevKeyReady and A.JevKeyReady()) and "openrouter" or nil end
    if mode == "player2" then return "player2" end
    if A.backendProvider == "player2" and A.P2Live and A.P2Live() then return "player2" end
    if A.JevKeyReady and A.JevKeyReady() then return "openrouter" end
    return nil
end

function A.P2JevValidateScore(a, q)
    if type(q) ~= "table" or type(q.criteria) ~= "table" or #q.criteria < 1 or #q.criteria > 10 then
        return false, "JEV_SCORE_CRITERIA"
    end
    local n = #q.criteria
    local s = tonumber(a and a.score)
    if not isFinite(s) then return false, "JEV_SCORE" end
    local lo, hi = 1, n
    if a.legend ~= nil then
        if type(a.legend) ~= "table" then return false, "JEV_SCORE_LEGEND" end
        local seenK, lCount, minK, maxK = {}, 0, nil, nil
        for k, _ in pairs(a.legend) do
            local ks = tostring(k)
            local nk = tonumber(k)
            if not (ks:match("^-?%d+$") and isFinite(nk) and nk == math.floor(nk) and tostring(nk) == ks) then
                return false, "JEV_SCORE_LEGEND"
            end
            if seenK[nk] then return false, "JEV_SCORE_LEGEND" end
            seenK[nk] = true
            lCount = lCount + 1
            minK = minK and math.min(minK, nk) or nk
            maxK = maxK and math.max(maxK, nk) or nk
        end
        if lCount ~= n or not (minK == 1 or minK == 0) or (maxK - minK) ~= (n - 1) then
            return false, "JEV_SCORE_LEGEND"
        end
        lo, hi = minK, maxK
    end
    if s < lo - 1e-6 or s > hi + 1e-6 then return false, "JEV_SCORE" end
    local conf = tonumber(a.confidence)
    if not (isFinite(conf) and conf >= 0 and conf <= 1) then return false, "JEV_SCORE_CONF" end
    if type(a.probabilities) ~= "table" then return false, "JEV_PROBABILITIES" end
    local allowed = {}
    for i = lo, hi do allowed[tostring(i)] = true end
    local seenP, pCount, sum, whole = {}, 0, 0, true
    for k, pRaw in pairs(a.probabilities) do
        local ks = tostring(k)
        if not allowed[ks] or seenP[ks] then return false, "JEV_PROBABILITIES" end
        seenP[ks] = true
        pCount = pCount + 1
        local p = tonumber(pRaw)
        if not (isFinite(p) and p >= 0 and p <= 1) then return false, "JEV_PROBABILITIES" end
        sum = sum + p
        if math.abs(p * 100 - math.floor(p * 100 + 0.5)) > 1e-6 then whole = false end
    end
    if pCount < 1 or not (math.abs(sum - 1) < 1e-5 or (whole and math.abs(sum - 1) <= 0.0101)) then
        return false, "JEV_PROBABILITIES"
    end
    return true, nil
end

local function clampRetryAfter(ra, defaultSecs)
    local n = tonumber(ra)
    if not n or n <= 0 or n ~= n then return defaultSecs end
    if n < 1 then return 1 end
    if n > 600 then return 600 end
    return n
end

function A.P2JevDecide(state, questions, cb, opts)
    opts = type(opts) == "table" and opts or {}
    if A.JevResting and A.JevResting() then return false end
    if type(A._llmSvc) == "table" and type(A._llmSvc.exhausted) == "table" and A._llmSvc.exhausted.provider == "player2" then
        return false
    end
    local j = p2JsonLib()
    local req = p2HttpNew("POST")
    if not (j and req) then return false end
    local payload = { model = A.JEV_P2_MODEL or "jev-1.14.0", state = state, questions = questions }
    local okE, wire = pcall(j.encode, payload)
    if not okE or type(wire) ~= "string" or wire:sub(1, 1) ~= "{" then
        log("Player2 Jev request not encoded - nothing sent")
        return false
    end
    if #wire > 1048576 then
        log("Player2 Jev request over 1 MiB limit (" .. tostring(#wire) .. " bytes) - nothing sent")
        return false
    end
    local url = A.P2RootBase(A.backendOverride and A.backendOverride.base) .. "/v1/decisions"
    req:setUrl(url)
    req:addHeader("Content-Type", "application/json")
    req:addHeader("player2-game-key", gameKeyNow())
    req:addHeader("player2-resource", "jev")
    req:setTimeout((A.JEV_K and A.JEV_K.p2Timeout) or 5)
    req:setBody(wire)
    if opts.ticket and opts.ticket.id and A.BudgetStart then
        local okSt, started = pcall(A.BudgetStart, opts.ticket)
        if not okSt or started ~= true then return false end
    end
    A._jev.calls = (A._jev.calls or 0) + 1
    local t0 = rt()
    req:send(function(resp, err)
        local meta = { secs = rt() - t0, use = tostring(opts.use or ""), transport = "player2" }
        local status = resp and resp.getStatus and resp:getStatus() or nil
        local answers, code
        if not resp then
            code = "UNKNOWN"
        elseif status ~= 200 then
            code = "HTTP_" .. tostring(status)
        else
            local obj = resp.getJson and resp:getJson() or nil
            if type(obj) == "table" then
                meta.model = obj.model
                local u = obj.usage
                if type(u) == "table" then
                    meta.tokens = tonumber(u.input_tokens or u.prompt_tokens)
                    if meta.tokens and meta.tokens > 0 then meta.joules = meta.tokens * 0.0001 end
                end
            end
            answers, code = A.JevValidate(obj, questions)
        end
        A._jev.secs = (A._jev.secs or 0) + meta.secs
        if meta.joules then A._jev.joules = (A._jev.joules or 0) + meta.joules end
        if A.LlmMeter and (opts.ticket or (meta.tokens and meta.tokens > 0)) then
            pcall(A.LlmMeter, {
                cat = opts.cat or "conv",
                led = (opts.ticket and opts.ticket.led) or (opts.bg and "world" or "talk"),
                ticket = opts.ticket,
                kind = answers and "call" or "fail",
                try = 0,
                why = (not answers) and (code == "UNKNOWN" and "timeout" or tostring(code or "jev")) or nil,
                pchars = type(state) == "string" and #state or 0,
                usage = (meta.tokens and meta.tokens > 0) and { prompt_tokens = meta.tokens, completion_tokens = 0, total_tokens = meta.tokens } or nil,
            })
        end
        if opts.ticket and opts.ticket.id and A.BudgetFinish and not opts.deferFinish then pcall(A.BudgetFinish, opts.ticket) end
        if answers then
            A._jev.ok = (A._jev.ok or 0) + 1
            A._jev.failRun = 0
            meta.ok = true
            if cb then cb(true, answers, meta) end
            return
        end
        A._jev.fails = (A._jev.fails or 0) + 1
        A._jev.failRun = (A._jev.failRun or 0) + 1
        A._jev.codes = A._jev.codes or {}
        A._jev.codes[code] = (A._jev.codes[code] or 0) + 1
        meta.ok, meta.code = false, code
        local raHeader = (resp and resp.getHeader) and resp:getHeader("retry-after") or nil
        local restFn = A.JevRest
        if code == "UNKNOWN" then
            if restFn then restFn(code, (A.JEV_K and A.JEV_K.restUnknown) or 300) end
        elseif code == "HTTP_402" then
            -- Hold global Player2 queue only when conversations are using Player2 (never stall Ollama/OpenRouter).
            if A.backendProvider == "player2" and A.LlmOn402 then pcall(A.LlmOn402, "player2") end
            pcall(A.P2On402)
            if restFn then restFn(code, (A.JEV_K and A.JEV_K.restAuth) or 1800) end
        elseif code == "HTTP_401" or code == "HTTP_403" then
            if restFn then restFn(code, (A.JEV_K and A.JEV_K.restAuth) or 1800) end
        elseif code == "HTTP_429" or code == "HTTP_503" then
            local waitS = clampRetryAfter(raHeader, (A.JEV_K and A.JEV_K.restFail) or 120)
            if restFn then restFn(code, waitS) end
        elseif A._jev.failRun >= ((A.JEV_K and A.JEV_K.failRun) or 2) then
            if restFn then restFn(code, (A.JEV_K and A.JEV_K.restFail) or 120) end
        end
        log("Player2 Jev reply refused: " .. tostring(code) .. (err and (" (" .. tostring(err):sub(1, 60) .. ")") or ""))
        if cb then cb(false, code, meta) end
    end)
    return true
end

-- ---- Opt-in Player2 Scrubbed Log Upload (POST /v1/logs/upload) ----------------------------------
function A.P2TelemetryReady()
    return A.P2 ~= nil and A.P2.logUpload == true and A.backendProvider == "player2"
        and A.P2Live() and not A._p2.logUploadBlocked
end

function A.P2TelemetryBuildUpload(pk, kind, included)
    if type(pk) ~= "table" then return nil, "bad packet" end
    local j = p2JsonLib()
    if not j then return nil, "json unavailable" end
    local copy = {}
    for k, v in pairs(pk) do copy[k] = v end
    local origE = type(pk.errors) == "table" and #pk.errors or 0
    local origF = type(pk.faults) == "table" and #pk.faults or 0
    if type(pk.errors) == "table" then
        copy.errors = {}
        for i, e in ipairs(pk.errors) do copy.errors[i] = e end
    end
    if type(pk.faults) == "table" then
        copy.faults = {}
        for i, f in ipairs(pk.faults) do copy.faults[i] = f end
    end
    local ok, encoded = pcall(j.encode, copy)
    if not ok or type(encoded) ~= "string" then return nil, "encode failed" end
    -- Whole-item pruning preserves valid JSON under the 16 KB cap (protecting Player2's 50 MB game-owner quota).
    while #encoded > 16384 and type(copy.errors) == "table" and #copy.errors > 0 do
        copy.errors[#copy.errors] = nil
        ok, encoded = pcall(j.encode, copy)
        if not ok or type(encoded) ~= "string" then return nil, "encode failed" end
    end
    while #encoded > 16384 and type(copy.faults) == "table" and #copy.faults > 0 do
        copy.faults[#copy.faults] = nil
        ok, encoded = pcall(j.encode, copy)
        if not ok or type(encoded) ~= "string" then return nil, "encode failed" end
    end
    if #encoded > 16384 then
        copy.settings = nil
        ok, encoded = pcall(j.encode, copy)
        if not ok or type(encoded) ~= "string" then return nil, "encode failed" end
    end
    if #encoded > 16384 then return nil, "packet over 16KB cap" end
    local keptE = type(copy.errors) == "table" and #copy.errors or 0
    local keptF = type(copy.faults) == "table" and #copy.faults or 0
    local keptSummary = (pk.settings ~= nil and copy.settings ~= nil)
    if kind == "summary" and not keptSummary and keptE == 0 and keptF == 0 then
        return nil, "summary over 16KB cap"
    end
    local keptIncluded = {}
    if type(included) == "table" then
        if #included == origE + origF then
            for i = 1, keptE do keptIncluded[#keptIncluded + 1] = included[i] end
            for i = 1, keptF do keptIncluded[#keptIncluded + 1] = included[origE + i] end
        else
            local keepN = math.min(#included, keptE + keptF)
            for i = 1, keepN do keptIncluded[i] = included[i] end
        end
    end
    local effectiveKind = (kind == "summary" and not keptSummary) and "errors" or kind
    local buildStr = tostring(rawget(A, "BUILD") or "0"):gsub("[^%w%-_]", "")
    local tags = "ailive," .. tostring(effectiveKind or "errors"):gsub("[^%w%-_]", "") .. ",b" .. buildStr
    local url = A.P2RootBase(A.backendOverride and A.backendOverride.base)
        .. "/v1/logs/upload?name=" .. A.P2UrlEncode("ailive-telemetry.txt")
        .. "&game_id=" .. A.P2UrlEncode(gameKeyNow())
        .. "&tags=" .. A.P2UrlEncode(tags)
        .. "&description=" .. A.P2UrlEncode("AiLive scrubbed error report")
    return { url = url, body = encoded, included = keptIncluded, kind = effectiveKind, errCount = keptE }, nil
end

function A.P2TelemetrySend(T, kind, pk, included, now, saveFn, logFn)
    if not A.P2TelemetryReady() then return false end
    local built, berr = A.P2TelemetryBuildUpload(pk, kind, included)
    if not built then
        T.lastTry = now
        if logFn then logFn("Player2 log upload skipped: " .. tostring(berr)) end
        return false
    end
    local req = p2HttpNew("POST")
    if not req then
        T.lastTry = now
        return false
    end
    T.inflight = true
    local ok = pcall(function()
        req:setUrl(built.url)
        req:addHeader("Content-Type", "text/plain")
        req:addHeader("player2-game-key", gameKeyNow())
        req:addHeader("player2-resource", "debug-logs")
        if req.setTimeout then req:setTimeout(20) end
        req:setBody(built.body)
        req:send(function(resp, err)
            local status = (not err and resp and resp.getStatus) and resp:getStatus() or nil
            if tonumber(status) == 403 or tonumber(status) == 413 then
                A._p2.logUploadBlocked = true
            end
            local sentOk, why = A.TelemetrySendResult(T, built.kind, built.included, status, err, now)
            if not sentOk then
                if logFn then logFn("Player2 error report not sent: " .. tostring(why)) end
                return
            end
            if saveFn then saveFn() end
            if logFn then logFn("Player2 error report uploaded (" .. tostring(built.kind) .. ", " .. tostring(built.errCount) .. " error(s))") end
        end)
    end)
    if not ok then
        T.inflight = false
        T.lastTry = now
    end
    return ok
end

-- ---- Hardened STT Backend (no UI toggle / no TTS; auto-stops on menu close / mod_reset) ----------
local STT_STATIC_TERMS = {
    "Argon", "Teladi", "Paranid", "Split", "Boron", "Terran", "Xenon", "Khaak",
    "Antigone", "Segaris", "Pioneers", "Ministry", "Vigor", "Riptide", "Zyarth", "Free Families",
    "Godrealm", "Holy Order", "Duke", "Bucar", "Yaki", "Scale Plate",
    "patrol", "escort", "dock", "hold", "withdraw", "attack", "explore", "autotrade",
    "carrier", "destroyer", "frigate", "corvette", "fighter", "freighter", "miner", "station",
    "shipyard", "wharf", "headquarters", "sector", "jumpgate", "highway", "credits",
}

local function sttLanguageSkipsKeyterms(lang)
    local low = trim(lang):lower()
    return low:sub(1, 2) == "zh" or low:sub(1, 2) == "th"
end

-- Returns strictly non-personal canonical X4 terms (<= 50 terms, <= 64 bytes each, <= 1200 bytes total).
-- Never reads player name, player faction name, player-owned asset names, or conversation history.
function A.P2SttKeyterms(ctx, lang)
    if sttLanguageSkipsKeyterms(lang or (A._p2.stt and A._p2.stt.lang) or "") then return {} end
    local out, seen, total = {}, {}, 0
    local playerName = (A.PlayerNameForScrub and A.PlayerNameForScrub()) or nil
    local pLow = (type(playerName) == "string" and #playerName >= 2) and playerName:lower() or nil
    local function consider(raw)
        if #out >= 50 then return end
        local t = tostring(raw or "")
        if A.StripTextCodes then t = A.StripTextCodes(t) end
        if A.Utf8Clean then t = A.Utf8Clean(t) end
        t = trim(t:gsub("[%c]", " "):gsub("%s+", " "))
        if t == "" or #t > 64 then return end
        local low = t:lower()
        if pLow then
            if #pLow >= 3 then
                if low:find(pLow, 1, true) then return end
            else
                local esc = pLow:gsub("%p", "%%%0")
                if low:find("%f[%w]" .. esc .. "%f[%W]") then return end
            end
        end
        if seen[low] then return end
        if (total + #t) > 1200 then return end
        seen[low] = true
        total = total + #t
        out[#out + 1] = t
    end
    for _, w in ipairs(STT_STATIC_TERMS) do consider(w) end
    if type(ctx) == "table" then
        if type(ctx.sector) == "string" and ctx.sector ~= "" then consider(ctx.sector) end
        if type(ctx.player_sector) == "string" and ctx.player_sector ~= "" then consider(ctx.player_sector) end
        if type(ctx.real_facid) == "string" and ctx.real_facid ~= "" and ctx.real_facid ~= "player" then
            consider(A.FactionName and A.FactionName(ctx.real_facid) or ctx.real_facid)
        end
        -- Only non-player-owned NPC names (player-owned ships/stations are frequently named after players).
        if tostring(ctx.npc_owned or "") ~= "1" and tostring(ctx.real_facid or "") ~= "player" then
            if type(ctx.target) == "string" and ctx.target ~= "" then consider(ctx.target) end
        end
    end
    return out
end

function A.P2SttState()
    local S = A._p2.stt
    return { state = S.state or "idle", lang = S.lang, startedAt = S.startedAt or 0 }
end

function A.P2SttStart(opts, cb)
    if type(opts) == "function" then cb, opts = opts, nil end
    opts = type(opts) == "table" and opts or {}
    if not (A.P2 and A.P2.stt == true) then
        if cb then cb(false, "speech-to-text is disabled") end
        return false
    end
    if A.backendProvider ~= "player2" then
        if cb then cb(false, "speech-to-text requires Player2") end
        return false
    end
    if type(A._llmSvc) == "table" and type(A._llmSvc.exhausted) == "table" and A._llmSvc.exhausted.provider == "player2" then
        if cb then cb(false, "Player2 account is out of credits") end
        return false
    end
    local S = A._p2.stt
    if S.state == "starting" or S.state == "listening" or S.state == "stopping" then
        if cb then cb(false, "speech-to-text already active") end
        return false
    end
    local j = p2JsonLib()
    local req = p2HttpNew("POST")
    if not (j and req) then if cb then cb(false, "HTTP transport unavailable") end return false end
    local timeoutS = tonumber(opts.timeout) or 15
    if timeoutS < 3 then timeoutS = 3 elseif timeoutS > 60 then timeoutS = 60 end
    local kt = A.P2SttKeyterms(opts.ctx, opts.lang)
    local payload = { timeout = timeoutS }
    if #kt > 0 then payload.keyterms = kt end
    local okE, wire = pcall(j.encode, payload)
    if not okE or type(wire) ~= "string" then if cb then cb(false, "encode failed") end return false end
    S.gen = (S.gen or 0) + 1
    local myGen = S.gen
    S.state, S.startedAt, S.active = "starting", rt(), true
    req:setUrl(A.P2RootBase(A.backendOverride and A.backendOverride.base) .. "/v1/stt/start")
    req:addHeader("Content-Type", "application/json")
    req:addHeader("player2-game-key", gameKeyNow())
    req:addHeader("player2-resource", "stt")
    if req.setTimeout then req:setTimeout(10) end
    req:setBody(wire)
    local ok = pcall(function()
        req:send(function(resp, err)
            if S.gen ~= myGen then
                if cb then cb(false, "speech-to-text cancelled") end
                return
            end
            if err or not resp then
                S.state, S.active = "idle", false
                if cb then cb(false, tostring(err or "stt start failed")) end
                return
            end
            local st = (resp.getStatus and resp:getStatus()) or 0
            if st == 200 then
                S.state, S.active = "listening", true
                if cb then cb(true, nil) end
                return
            end
            S.state, S.active = "idle", false
            if st == 402 then
                if A.LlmOn402 then pcall(A.LlmOn402, "player2") end
                pcall(A.P2On402)
            end
            if cb then cb(false, "HTTP " .. tostring(st)) end
        end)
    end)
    if not ok and S.gen == myGen then
        S.state, S.active = "idle", false
        if cb then cb(false, "send failed") end
    end
    return ok
end

function A.P2SttStop(cb)
    local S = A._p2.stt
    if not ((A.P2 and A.P2.stt == true) or (S and (S.active or S.state == "starting" or S.state == "listening"))) then
        if cb then cb(false, "speech-to-text is disabled") end
        return false
    end
    local req = p2HttpNew("POST")
    S.gen = (S.gen or 0) + 1
    local myGen = S.gen
    if not req then S.state, S.active = "idle", false; if cb then cb(false, "HTTP transport unavailable") end return false end
    S.state = "stopping"
    req:setUrl(A.P2RootBase(A.backendOverride and A.backendOverride.base) .. "/v1/stt/stop")
    req:addHeader("player2-game-key", gameKeyNow())
    req:addHeader("player2-resource", "stt")
    if req.setTimeout then req:setTimeout(15) end
    -- Empty string body (NEVER encode {} through rxi/json.lua, which turns empty Lua tables into "[]").
    req:setBody("")
    local ok = pcall(function()
        req:send(function(resp, err)
            if S.gen ~= myGen then
                if cb then cb(false, "speech-to-text cancelled") end
                return
            end
            S.state, S.active = "idle", false
            if err or not resp then
                if cb then cb(false, tostring(err or "stt stop failed")) end
                return
            end
            local st = (resp.getStatus and resp:getStatus()) or 0
            if st == 404 then
                if cb then cb(true, "") end
                return
            end
            if st == 402 then
                if A.LlmOn402 then pcall(A.LlmOn402, "player2") end
                pcall(A.P2On402)
                if cb then cb(false, "HTTP 402") end
                return
            end
            if st ~= 200 then
                if cb then cb(false, "HTTP " .. tostring(st)) end
                return
            end
            local obj = resp.getJson and resp:getJson() or nil
            local text = (type(obj) == "table" and type(obj.text) == "string") and obj.text or ""
            if A.Utf8Clean then text = A.Utf8Clean(text) end
            if cb then cb(true, text) end
        end)
    end)
    if not ok and S.gen == myGen then
        S.state, S.active = "idle", false
        if cb then cb(false, "send failed") end
    end
    return ok
end

function A.P2SttCancel()
    local S = A._p2.stt
    if not (S and (S.active or S.state == "starting" or S.state == "listening" or S.state == "stopping")) then return false end
    S.gen = (S.gen or 0) + 1
    S.state, S.active = "idle", false
    local req = p2HttpNew("POST")
    if not req then return false end
    req:setUrl(A.P2RootBase(A.backendOverride and A.backendOverride.base) .. "/v1/stt/stop")
    req:addHeader("player2-game-key", gameKeyNow())
    req:addHeader("player2-resource", "stt")
    if req.setTimeout then req:setTimeout(5) end
    req:setBody("")
    pcall(req.send, req, function() end)
    return true
end

function A.P2SttGetLanguage(cb)
    if not (A.P2 and A.P2.stt == true) then if cb then cb(false, "speech-to-text is disabled") end return false end
    local req = p2HttpNew("GET")
    if not req then if cb then cb(false, "HTTP transport unavailable") end return false end
    req:setUrl(A.P2RootBase(A.backendOverride and A.backendOverride.base) .. "/v1/stt/language")
    req:addHeader("player2-game-key", gameKeyNow())
    if req.setTimeout then req:setTimeout(10) end
    local ok = pcall(function()
        req:send(function(resp, err)
            if err or not resp or (resp.getStatus and resp:getStatus() ~= 200) then
                if cb then cb(false, err or ("HTTP " .. tostring(resp and resp.getStatus and resp:getStatus() or 0))) end
                return
            end
            local obj = resp.getJson and resp:getJson() or nil
            if type(obj) ~= "table" or type(obj.code) ~= "string" then if cb then cb(false, "bad stt language json") end return end
            A._p2.stt.lang = obj.code
            if cb then cb(true, { code = obj.code, name = tostring(obj.name or obj.code) }) end
        end)
    end)
    return ok
end

function A.P2SttSetLanguage(code, cb)
    if not (A.P2 and A.P2.stt == true) then if cb then cb(false, "speech-to-text is disabled") end return false end
    local c = trim(code)
    if c == "" or #c > 32 or not c:find("^[A-Za-z0-9%-_]+$") then
        if cb then cb(false, "bad language code") end
        return false
    end
    local j = p2JsonLib()
    local req = p2HttpNew("POST")
    if not (j and req) then if cb then cb(false, "HTTP transport unavailable") end return false end
    req:setUrl(A.P2RootBase(A.backendOverride and A.backendOverride.base) .. "/v1/stt/language")
    req:addHeader("Content-Type", "application/json")
    req:addHeader("player2-game-key", gameKeyNow())
    if req.setTimeout then req:setTimeout(10) end
    req:setBody(j.encode({ code = c }))
    local ok = pcall(function()
        req:send(function(resp, err)
            if err or not resp or (resp.getStatus and resp:getStatus() ~= 200) then
                if cb then cb(false, err or ("HTTP " .. tostring(resp and resp.getStatus and resp:getStatus() or 0))) end
                return
            end
            A._p2.stt.lang = c
            if cb then cb(true, c) end
        end)
    end)
    return ok
end

function A.P2SttLanguages(cb)
    if not (A.P2 and A.P2.stt == true) then if cb then cb(false, "speech-to-text is disabled") end return false end
    local req = p2HttpNew("GET")
    if not req then if cb then cb(false, "HTTP transport unavailable") end return false end
    req:setUrl(A.P2RootBase(A.backendOverride and A.backendOverride.base) .. "/v1/stt/languages")
    req:addHeader("player2-game-key", gameKeyNow())
    if req.setTimeout then req:setTimeout(10) end
    local ok = pcall(function()
        req:send(function(resp, err)
            if err or not resp or (resp.getStatus and resp:getStatus() ~= 200) then
                if cb then cb(false, err or ("HTTP " .. tostring(resp and resp.getStatus and resp:getStatus() or 0))) end
                return
            end
            local obj = resp.getJson and resp:getJson() or nil
            if type(obj) ~= "table" or type(obj.languages) ~= "table" then
                if cb then cb(false, "bad stt languages json") end
                return
            end
            A._p2.stt.languages = obj.languages
            if cb then cb(true, obj.languages) end
        end)
    end)
    return ok
end

-- Lifecycle cleanup invoked from aic_uix.lua's existing AIChat.close / AIChat.mod_reset listeners.
function A.P2OnModReset()
    A.P2SttCancel()
    A._p2.advisoryChecked = false
    A._p2.logUploadBlocked = false
end

log("aic_p2.lua loaded")
