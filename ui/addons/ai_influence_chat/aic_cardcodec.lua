-- aic_cardcodec.lua - SPEC-854 Part A: cjson.dll as a PRIVATE card codec (built and statically verified by Codex,
-- docs/BUILD-854-HANDOFF.md: 355/355 card checks, median 2.78x full encode / 1.85x full decode on real cards).
--
-- The contract (SPEC-854 A5, hard): cjson NEVER replaces the global JSON library - about 25 call sites rely on JSON null
-- decoding to nil, and HTTP/model replies stay on rxi json.lua. It is loaded by explicit path over aic_http's folder-agnostic
-- candidate dirs (never require/package.loaded), configured once on a private instance for byte parity with rxi, and every
-- call that cannot be native (size bound, DEL, mixed or numeric keys, raw control bytes, any error) falls back to rxi for that
-- call. Cards are capped ahead of the encoder (an oversized input never reaches the DLL, whose overflow aborts the process).
--
-- Beyond the handoff, because this sits on the save path while GH #70 is open: the first SHADOW_N encodes and decodes of each
-- session ALSO run on rxi and are compared (bytes for encode, deep equality for decode). Any difference turns the native codec
-- off for the session, says so in the log and on the health page, and the rxi result is the one used. Parity is proven live on
-- the player's own cards, not only on the handoff corpus.

local A = rawget(_G, "AI_Influence") or {}
AI_Influence = A

local function log(m) if DebugError then DebugError("[AICHAT][CODEC] " .. tostring(m)) end end

A.CARD_CODEC_ON = (A.CARD_CODEC_ON ~= false)   -- the switch (SETTINGS > OTHER); off = rxi only, as before
local SHADOW_N = 60
local MAX_BYTES = 131072                       -- native cjson safety cap (128 KB): covers 18 KB autobio, ~14-48 KB registry/compaction cards; eviction stays CARD_MAX_BYTES=12000 in aic_uix.lua
A.CODEC_MAX_BYTES = MAX_BYTES

local S = A._codec or { stats = { encode_native = 0, encode_fallback = 0, decode_native = 0, decode_fallback = 0,
                                  shadow_ok = 0, shadow_bad = 0 }, why = "not loaded yet" }
A._codec = S

-- ---- the private instance (SPEC-854 A5.3) ------------------------------------------------------------------------------------
local function loadNative()
    if S.tried then return S.native end
    S.tried = true
    local dirs = (rawget(_G, "AIC_HTTP") and AIC_HTTP.lua3pDirs and AIC_HTTP.lua3pDirs()) or { "extensions/x4_ai_influence/lua3p/" }
    if A._codecLoadOverride then dirs = {} end   -- the gate's hook
    local f, lasterr
    for _, dir in ipairs(dirs) do
        local ok, ff, err = pcall(package.loadlib, dir .. "cjson/cjson.dll", "luaopen_cjson")
        if ok and type(ff) == "function" then f = ff; S.dir = dir; break end
        lasterr = ok and err or ff
    end
    local mod
    if A._codecLoadOverride then mod = A._codecLoadOverride() elseif f then
        local ok, m = pcall(f)
        if ok then mod = m else lasterr = m end
    end
    if type(mod) ~= "table" or type(mod.new) ~= "function" then
        S.why = "not loaded: " .. tostring(lasterr or "no module")
        log("cjson unavailable - cards stay on rxi (" .. S.why .. ")")
        return nil
    end
    local ok, cj = pcall(function()
        local p = mod.new()
        p.encode_empty_table_as_object(false)
        p.encode_escape_forward_slash(false)
        p.encode_sparse_array(false, 1, 0)
        p.encode_number_precision(14)
        p.encode_invalid_numbers(false)
        p.decode_invalid_numbers(false)
        p.decode_array_with_array_mt(false)
        p.encode_skip_unsupported_value_types(false)
        p.encode_keep_buffer(true)
        p.encode_max_depth(1000)
        p.decode_max_depth(1000)
        p.decode_allow_comment(false)
        return p
    end)
    if not ok then S.why = "configure failed: " .. tostring(cj); log("cjson " .. S.why); return nil end
    S.native, S.why = cj, "on"
    log("cjson loaded" .. (S.dir and (" from " .. S.dir) or "") .. " - private card codec on (shadow-checked for the first " .. SHADOW_N .. " cards)")
    return cj
end

-- ---- guards (Codex's reference, tools/cjson_card_reference.lua: the same rules the parity harness proved) --------------------
-- pure: an upper bound of the encoded size; throws for anything native must not see (DEL, mixed/numeric keys, sparse, cycles,
-- non-finite numbers, unsupported types, over the cap)
function A.CodecPreflight(value, maxBytes)
    maxBytes = maxBytes or MAX_BYTES
    local seen, bytes = {}, 0
    local function add(n) bytes = bytes + n; if bytes > maxBytes then error("over the " .. maxBytes .. "-byte bound") end end
    local function str(s)
        add(#s + 2)
        local extra = 0
        for i = 1, #s do
            local b = s:byte(i)
            if b == 127 then error("DEL needs rxi bytes")
            elseif b < 32 then extra = extra + ((b == 8 or b == 9 or b == 10 or b == 12 or b == 13) and 1 or 5)
            elseif b == 92 or b == 34 then extra = extra + 1 end
        end
        add(extra)
    end
    local function visit(v, depth)
        if depth > 1000 then error("too deep") end
        local k = type(v)
        if k == "nil" then add(4)
        elseif k == "boolean" then add(v and 4 or 5)
        elseif k == "string" then str(v)
        elseif k == "number" then
            if v ~= v or v == math.huge or v == -math.huge then error("non-finite number") end
            local av = (v < 0) and -v or v
            if v % 1 == 0 and av <= 999999999 then
                local neg = (v < 0 or (v == 0 and 1 / v < 0)) and 1 or 0
                local digits = (av < 10) and 1 or (av < 100) and 2 or (av < 1000) and 3 or (av < 10000) and 4
                    or (av < 100000) and 5 or (av < 1000000) and 6 or (av < 10000000) and 7
                    or (av < 100000000) and 8 or 9
                add(digits + neg)
            else
                add(32)
            end
        elseif k == "table" then
            if seen[v] then error("circular reference") end
            seen[v] = true
            add(2)
            if rawget(v, 1) ~= nil or next(v) == nil then
                local n = 0
                for key in pairs(v) do if type(key) ~= "number" then error("mixed or invalid array keys") end; n = n + 1 end
                if n ~= #v then error("sparse array") end
                for i, e in ipairs(v) do if i > 1 then add(1) end; visit(e, depth + 1) end
            else
                local first = true
                for key, e in pairs(v) do
                    if type(key) ~= "string" then error("mixed or numeric object keys") end
                    if not first then add(1) end
                    first = false
                    str(key); add(1); visit(e, depth + 1)
                end
            end
            seen[v] = nil
        else error("unsupported type " .. k) end
    end
    visit(value, 0)
    return bytes
end
-- pure: a raw control byte INSIDE a JSON string (native accepts it, rxi errors: route to rxi)
function A.CodecRawControl(raw)
    local has = false
    for i = 1, #raw do if raw:byte(i) < 32 then has = true; break end end
    if not has then return false end
    local inStr, esc = false, false
    for i = 1, #raw do
        local b = raw:byte(i)
        if inStr then
            if esc then esc = false elseif b == 92 then esc = true elseif b == 34 then inStr = false elseif b < 32 then return true end
        elseif b == 34 then inStr = true end
    end
    return false
end
-- pure: deep equality of two decoded values (the shadow check for decode)
function A.CodecDeepEq(a, b, depth)
    depth = depth or 0
    if depth > 1000 then return false end
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return a == b end
    for k, v in pairs(a) do if not A.CodecDeepEq(v, b[k], depth + 1) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end

local function rxi() return (rawget(_G, "AIC_HTTP") and AIC_HTTP.json and AIC_HTTP.json()) or A._codecRxi end
local function off(why)
    S.native, S.why = nil, why
    log("NATIVE CODEC OFF for this session - " .. tostring(why) .. " (cards stay on rxi; nothing was written from a mismatch)")
end
local function fallback(kind, why)
    S.stats[kind .. "_fallback"] = S.stats[kind .. "_fallback"] + 1
    if not S.warned then S.warned = true; log("a card took the rxi route: " .. tostring(why) .. " (logged once)") end
end

-- ---- the codec ----------------------------------------------------------------------------------------------------------------
function A.CardEncode(value)
    local R = rxi()
    if not A.CARD_CODEC_ON or not loadNative() then return R.encode(value) end
    local okB, why = pcall(A.CodecPreflight, value)
    if not okB then fallback("encode", why); return R.encode(value) end
    local ok, s = pcall(S.native.encode, value)
    if not ok then fallback("encode", s); return R.encode(value) end
    if S.stats.shadow_ok + S.stats.shadow_bad < SHADOW_N * 2 then
        local okR, r = pcall(R.encode, value)
        if okR and r ~= s then
            S.stats.shadow_bad = S.stats.shadow_bad + 1
            off("encode differs from rxi (" .. #s .. " vs " .. #r .. " bytes)")
            return r
        end
        S.stats.shadow_ok = S.stats.shadow_ok + 1
    end
    S.stats.encode_native = S.stats.encode_native + 1
    return s
end

function A.CardDecode(raw)
    local R = rxi()
    if not A.CARD_CODEC_ON or not loadNative() then return R.decode(raw) end
    if type(raw) ~= "string" then fallback("decode", "not a string"); return R.decode(raw) end
    if #raw > MAX_BYTES then fallback("decode", "over the " .. MAX_BYTES .. "-byte bound"); return R.decode(raw) end   -- the proven contract
    if A.CodecRawControl(raw) then fallback("decode", "raw control byte in a string"); return R.decode(raw) end
    local ok, v = pcall(S.native.decode, raw)
    if not ok then fallback("decode", v); return R.decode(raw) end
    if v == S.native.null then v = nil
    elseif type(v) == "table" and raw:find("null", 1, true) then
        local function clear(t) for k, x in pairs(t) do if x == S.native.null then t[k] = nil elseif type(x) == "table" then clear(x) end end end
        clear(v)
    end
    if S.stats.shadow_ok + S.stats.shadow_bad < SHADOW_N * 2 then
        local okR, r = pcall(R.decode, raw)
        if okR and not A.CodecDeepEq(v, r) then
            S.stats.shadow_bad = S.stats.shadow_bad + 1
            off("decode differs from rxi")
            return r
        end
        S.stats.shadow_ok = S.stats.shadow_ok + 1
    end
    S.stats.decode_native = S.stats.decode_native + 1
    return v
end

function A.CodecStatus()
    local st = S.stats
    return { on = A.CARD_CODEC_ON and S.native ~= nil, why = S.why, encN = st.encode_native, encF = st.encode_fallback,
             decN = st.decode_native, decF = st.decode_fallback, shadowOk = st.shadow_ok, shadowBad = st.shadow_bad, shadowN = SHADOW_N * 2 }
end

log("aic_cardcodec.lua loaded")
