-- aic_local.lua - LOCAL-1 (Ken 2026-11-16 "implement local endpoints in AiLive ... top priority"): a model the player runs on
-- this PC (SETTINGS > OTHER > CONNECTION "Conversation service" OLLAMA or KOBOLDCPP - any OpenAI-shaped server on that port,
-- llama.cpp and Strata included). Measured on Ken's PC 2026-11-16 against llama.cpp b12430 + Gemma4NPC-E4B, 16K context, 1 slot:
--   1. the model's chat template raises "Conversation roles must alternate user/assistant/..." (HTTP 400) on two system messages
--      in a row or two user turns in a row - shapes AiLive sends. WireTurns folds them, on the WIRE copy only.
--   2. that 400, and a prompt over the context ("exceed_context_size_error", HTTP 400), were read as "JSON mode refused" and JSON
--      mode was switched off for the session. LocalRefusal names both, so the JSON-mode fallback leaves them alone.
--   3. the server answers one request at a time; AiLive kept up to 6 in flight, so the player's turn queued behind background
--      calls inside the server. LlmCap holds queued work to "Calls your own server takes at once" (default 1); the player's
--      own words and a decision under fire still go straight out, behind at most that many.
-- Player2 and the cloud services are untouched: every function here answers "as before" for them. Gate: tools/localgate_test.py.
-- ASCII only.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][LOCAL] " .. tostring(m)) end end

A.LOCAL = A.LOCAL or {}
if A.LOCAL.slots == nil then A.LOCAL.slots = 1 end   -- SETTINGS "Calls your own server takes at once" 1* .. 4
-- LOCAL-WAIT-1 (live 2026-11-16, build 673: with X4 on the same 12 GB card, Qwen3.5-9B read a conversation's prompt at ~80 tokens/s
-- and the mod's 90 s wait ran out before it answered). SETTINGS "How long to wait for your own server" 90 / 180 / 300* / 600 s;
-- Player2 and the cloud keep their 90 s (aic_uix.lua sendNow, one marked line).
if A.LOCAL.wait == nil then A.LOCAL.wait = 300 end
function A.LocalTimeout(be)
    if not A.LocalBackend(be) then return nil end
    local w = math.floor(tonumber(A.LOCAL.wait) or 300)
    if w < 30 then w = 30 elseif w > 900 then w = 900 end
    return w
end

-- the services the player runs (aic_uix.lua BACKENDS, auth "none"). "custom" = YOUR OWN SERVER at the address the player typed
-- (LOCAL-ADDR-1, Ken 2026-11-16 "change the connection from a hard coded ollama or koboldcpp to an address endpoint people can type
-- in"); ollama and koboldcpp stay for saves that chose them before.
A.LOCAL_PROVIDERS = { ollama = true, koboldcpp = true, custom = true }
if A.LOCAL.address == nil then A.LOCAL.address = "http://127.0.0.1:5001" end   -- SETTINGS "Your server's address"
if A.LOCAL.model == nil then A.LOCAL.model = "" end                             -- SETTINGS "Model name on your server" ("" = the server's own)
if A.LOCAL.think == nil then A.LOCAL.think = "none" end                         -- SETTINGS "Local Ollama thinking" ("none"|"low"|"medium"|"auto")
A.OLLAMA_COLD_CTX = 8192                                                        -- #203: cold-start Ollama context cap before /api/ps sees a loaded model

local function localBaseUrl(be)
    local u = type(be) == "table" and tostring(be.url or "") or tostring(A.LOCAL.address or "")
    u = u:gsub("/+$", "")
    for _, tail in ipairs({ "/v1/chat/completions", "/chat/completions", "/v1" }) do
        if u:sub(-#tail):lower() == tail then u = u:sub(1, -#tail - 1); break end
    end
    u = u:gsub("/+$", "")
    return (u ~= "") and u or A.LOCAL.address
end

function A.LocalIsOllama(be)
    if be == nil and A.ActiveBackend then
        local ok, b = pcall(A.ActiveBackend)
        be = ok and b or nil
    end
    return type(be) == "table" and (be.provider == "ollama" or (be.provider == "custom" and A.LOCAL.kind == "ollama"))
end

-- pure: what the player typed, as the base address the mod sends to - "127.0.0.1:5001", "http://localhost:11434/",
-- "http://192.168.1.20:1234/v1/chat/completions" all become "http://host:port"; nil when it is not an address the mod can reach
-- (plain http only: the mod's own transport has no https)
function A.LocalAddressClean(v)
    if type(v) ~= "string" then return nil end
    v = v:gsub("^%s+", ""):gsub("%s+$", "")
    if v == "" or #v > 200 or v:find("%s") then return nil end
    if not v:find("^%a[%w+.-]*://") then v = "http://" .. v end
    if not v:lower():find("^http://") then return nil end
    v = "http://" .. v:sub(8)
    v = v:gsub("/+$", "")
    for _, tail in ipairs({ "/v1/chat/completions", "/chat/completions", "/v1" }) do
        if v:sub(-#tail):lower() == tail then v = v:sub(1, -#tail - 1) end
    end
    v = v:gsub("/+$", "")
    local host, port = v:match("^http://([%w%.%-]+):?(%d*)$")
    if not host or host == "" then return nil end
    if port ~= "" and (tonumber(port) < 1 or tonumber(port) > 65535) then return nil end
    return v
end

-- pure: a model name as typed ("" = let the server use the model it has loaded)
function A.LocalModelClean(v)
    if type(v) ~= "string" then return nil end
    v = v:gsub("^%s+", ""):gsub("%s+$", "")
    if #v > 120 or v:find("[%c\"]") then return nil end
    return v
end

-- the SETTINGS rows: "Conversation service" YOUR OWN SERVER / PLAYER2, and the address or model changing while it is in use.
-- The address and model go into the backend the transport reads; PLAYER2 is given back its own address (no override left behind).
function A.LocalUseServer(on)
    if not A.backendSetAndPersist then return false end
    if on then
        A.backendSetAndPersist("custom", { base = A.LOCAL.address, model = A.LOCAL.model or "", key = "" })
        A.LOCAL.kind, A.LOCAL.seen = nil, nil
        A._ollamaPsAt, A._ollamaPsInflight, A._noReasoningEffort = nil, nil, nil
        A._localProbeGen = (tonumber(A._localProbeGen) or 0) + 1
        A._ollamaPsGen = (tonumber(A._ollamaPsGen) or 0) + 1
        if A.LocalProbe then pcall(A.LocalProbe) end
    else
        A._localProbeGen = (tonumber(A._localProbeGen) or 0) + 1
        A._ollamaPsGen = (tonumber(A._ollamaPsGen) or 0) + 1
        A._ollamaPsInflight = false
        A.backendSetAndPersist("player2", { base = "", model = "", key = "" })
    end
    return true
end
function A.LocalSetAddress(v)
    local c = A.LocalAddressClean(v)
    if not c then return false end
    A.LOCAL.address = c
    if A.backendProvider == "custom" then A.LocalUseServer(true) end
    return true
end
function A.LocalSetModel(v)
    local c = A.LocalModelClean(v)
    if not c then return false end
    A.LOCAL.model = c
    if A.backendProvider == "custom" then A.LocalUseServer(true) end
    return true
end

-- OPENROUTER-1 (Ken 2026-11-17, a Nexus player's report): OPENROUTER as a third conversation service. HTTPS and the key live in
-- core.dll (aicnet: WinHTTP + Windows DPAPI). The key is saved from the clipboard by the DLL itself: Lua, the save and the log
-- never hold it. Only the provider and the model name are persisted.
A.CLOUD = A.CLOUD or {}
if A.CLOUD.model == nil then A.CLOUD.model = "openai/gpt-oss-120b" end   -- the floor model the mod is designed for
A.OR_KEY, A.OR_HOST, A.OR_PREFIX = "openrouter", "openrouter.ai", "sk-or-"
local function orNet() local h = rawget(_G, "AIC_HTTP"); return h and h.aicnet and h.aicnet() or nil end
-- pure: a model id as OpenRouter writes it ("openai/gpt-oss-120b", "meta-llama/llama-3.1-8b-instruct:free")
function A.OpenRouterModelClean(v)
    if type(v) ~= "string" then return nil end
    v = v:gsub("^%s+", ""):gsub("%s+$", "")
    if v == "" or #v > 120 or not v:find("^[%w][%w%-%._/:]*$") then return nil end
    return v
end
function A.OpenRouterSetModel(v)
    local c = A.OpenRouterModelClean(v)
    if not c then return false end
    A.CLOUD.model = c
    if A.backendProvider == "openrouter" then A.backendSetAndPersist("openrouter", { base = "", model = c, key = "" }) end
    return true
end
-- the SETTINGS "Conversation service" row: PLAYER2 / YOUR OWN SERVER / OPENROUTER
function A.ConnSet(v)
    if v == "openrouter" then
        if not A.backendSetAndPersist then return false end
        A.backendSetAndPersist("openrouter", { base = "", model = A.CLOUD.model or "openai/gpt-oss-120b", key = "" })
        return true
    end
    return A.LocalUseServer(v == "custom")
end
-- key status for the CONNECTION page: never the key, only the host and its last four characters
function A.OpenRouterKeyStatus()
    local n = orNet()
    if not n then return false, "This needs the updated AiLive core.dll: restart X4 once after updating." end
    local ok, host, hint = pcall(n.keyinfo, A.OR_KEY)
    if ok and host then
        local C = A.OR_KEYCHECK   -- OR-KEYCHECK-1: what OpenRouter said about this key on SAVE
        return true, "Key saved for " .. tostring(host) .. " (" .. tostring(hint) .. "), encrypted for your Windows account."
            .. ((C and C.state ~= "none" and C.text) and (" " .. C.text) or "")
    end
    return false, "No key saved. Copy your OpenRouter key, then press SAVE KEY FROM CLIPBOARD."
end
function A.OpenRouterKeyFromClipboard()
    local n = orNet()
    if not n then return false, "This needs the updated AiLive core.dll: restart X4 once after updating." end
    local ok, hint, err = pcall(n.keyclip, A.OR_KEY, A.OR_HOST, A.OR_PREFIX)
    if ok and hint then
        if A.OpenRouterKeyCheck then A.OpenRouterKeyCheck() end   -- OR-KEYCHECK-1: ask OpenRouter whether it takes the new key
        return true, "Key " .. tostring(hint) .. " saved and the clipboard cleared."
    end
    return false, tostring(ok and err or hint)
end
-- CLAUDE OR-KEYCHECK-1 (Ken 2026-11-21: "when I click save from clipboard it should ping OpenRouter to validate the key is
-- working"). SAVE asks OpenRouter's own key endpoint (GET /api/v1/key; the DLL attaches the saved key, Lua never holds it)
-- whether it accepts the key and how much credit is left. No model is called and nothing is spent. Runtime only.
A.OR_KEYCHECK = A.OR_KEYCHECK or { state = "none" }
-- pure: OpenRouter's answer -> state ("ok" | "refused" | "failed") and the line the OPENROUTER KEY section shows
function A.OpenRouterKeyCheckText(status, body)
    status = tonumber(status) or 0
    if status == 200 then
        body = type(body) == "string" and body or ""
        local function num(k) return tonumber(body:match('"' .. k .. '"%s*:%s*(%-?[%d%.eE%+%-]+)')) end
        local left, limit, used = num("limit_remaining"), num("limit"), num("usage")
        if left and limit then return "ok", string.format("OpenRouter accepts this key: $%.2f of its $%.2f limit left.", left, limit) end
        if used then return "ok", string.format("OpenRouter accepts this key: $%.2f used so far, no spending limit.", used) end
        return "ok", "OpenRouter accepts this key."
    end
    if status == 401 or status == 403 then return "refused", "OpenRouter REFUSED this key: copy the whole key again and press SAVE." end
    if status == 402 then return "refused", "OpenRouter knows this key, but its account has no credit left." end
    if status == 0 then return "failed", "OpenRouter could not be reached to check the key; press SAVE again to retry." end
    return "failed", "OpenRouter could not check the key (it answered " .. status .. "); press SAVE again to retry."
end
function A.OpenRouterKeyCheck()
    local C = A.OR_KEYCHECK
    local function redraw() local hm = rawget(_G, "AIC_Hub_Menu"); if hm and type(hm.refresh) == "function" then pcall(hm.refresh) end end
    local own = rawget(_G, "AIC_HTTP")
    if not (own and own.new and own.initLibs and own.initLibs()) then
        C.state, C.text = "failed", "The key could not be checked: the secure link is not loaded."; return false
    end
    local okR, r = pcall(own.new, "GET")
    if not okR or type(r) ~= "table" or type(r.useKey) ~= "function" then   -- without the key the answer would be a false REFUSED
        C.state, C.text = "failed", "The key could not be checked: this needs the updated AiLive core.dll."; return false
    end
    C.state, C.text = "asking", "Checking the key with OpenRouter..."
    local ok = pcall(function()
        r:setUrl("https://openrouter.ai/api/v1/key"); r:setTimeout(20); r:addHeader("Accept", "application/json"); r:useKey(A.OR_KEY)
        r:send(function(resp, err)
            local st = (not err and resp and resp.getStatus) and resp:getStatus() or 0
            C.state, C.text = A.OpenRouterKeyCheckText(st, (resp and resp.getBody and resp:getBody()) or "")
            log("KEYCHECK " .. tostring(C.state) .. " (" .. tostring(st) .. ")")
            redraw()
        end)
    end)
    if not ok then C.state, C.text = "failed", "The key check could not be sent; press SAVE again to retry." end
    return ok
end
-- 726 (review P2): true only once the saved key is really gone; otherwise false and the reason
function A.OpenRouterKeyForget()
    local n = orNet()
    if not n then return false, "the secure link is not loaded" end
    local ok, r, why = pcall(n.keyclear, A.OR_KEY)
    if ok and r == true then if A.OR_KEYCHECK then A.OR_KEYCHECK.state, A.OR_KEYCHECK.text = "none", nil end return true end
    return false, (ok and why) or "the saved key could not be removed"
end
function A.OpenRouterKeyForgetText()
    local ok, why = A.OpenRouterKeyForget()
    if ok then return "Key forgotten." end
    return "The key was NOT forgotten: " .. tostring(why or "the saved key could not be removed") .. "."
end
-- what OpenRouter says the replies of the last hour cost (aic_http reads each reply's usage.cost); runtime only
A.OR_SPEND = A.OR_SPEND or {}
local function nowReal() return (GetCurRealTime and tonumber(GetCurRealTime())) or 0 end
-- CLAUDE QOL-COST-1 live 792: the record starts empty at every UI load, so an hour younger than this is a partial hour
A.OR_SPEND_FROM = A.OR_SPEND_FROM or nowReal()
function A.OpenRouterSpendAdd(cost, t, layer)
    cost, t = tonumber(cost), tonumber(t) or nowReal()
    if not cost or cost < 0 or cost > 100 then return end
    local S = A.OR_SPEND
    S[#S + 1] = { t = t, c = cost, layer = layer }   -- LAYERS-1: the layer, for the cost per layer
    while #S > 0 and S[1].t < t - 3600 do table.remove(S, 1) end
    while #S > 2000 do table.remove(S, 1) end
end
function A.OpenRouterSpendText(t)
    t = tonumber(t) or nowReal()
    local sum, n = 0, 0
    for _, e in ipairs(A.OR_SPEND) do if e.t >= t - 3600 then sum = sum + e.c; n = n + 1 end end
    if n == 0 then return "No replies in the last hour." end
    return string.format("The last hour cost $%.4f over %d %s, as OpenRouter reports it.", sum, n, (n == 1) and "reply" or "replies")
end

-- OPENROUTER-1 REFRESH MODELS (Ken 2026-11-18: "add some categories that organize the models, as in cost, speciality etc, anything
-- relevant to this mod"). OpenRouter's live list, fetched only when the player presses REFRESH (a GET, no key), runtime only.
-- Categories come from what OpenRouter publishes about each model, judged against what AiLive needs; nothing is guessed:
--   cost   dollars per 100 replies at AiLive's usual size (A.OR_TURN): FREE / BUDGET / MID / PREMIUM
--   fits   takes the JSON reply format the mod asks for AND has room for the full briefing (32k)
--   think  a reasoning model (smarter, slower)      rp   describes itself as made for roleplay or stories
--   open   its provider does not filter content (a war game asks for assassinations and executions)
A.OR_TURN = { inTok = 16000, outTok = 400 }   -- measured 2026-11-17: a full briefing ~16k tokens in, a reply ~400 out
A.OR_TIERS = { budget = 0.25, mid = 2.50 }     -- $ per 100 replies: under 0.25 BUDGET, to 2.50 MID, above PREMIUM
A.OR_TESTED = A.OR_TESTED or {}                -- model id -> what our in-game fidelity tests found (filled only from real tests)
A.OR_MODELS = A.OR_MODELS or { state = "idle" }
local RP_WORDS = { "roleplay", "role-play", "role play", "storytelling", "creative writing", "fiction", "characters" }
-- pure: OpenRouter's /models answer (decoded) -> the picker's list
function A.OpenRouterParseModels(data, turn)
    turn = turn or A.OR_TURN
    local out = {}
    if type(data) ~= "table" or type(data.data) ~= "table" then return out end
    for _, m in ipairs(data.data) do
        local id = type(m) == "table" and m.id
        local p = type(m) == "table" and type(m.pricing) == "table" and m.pricing or {}
        local pin, pout = tonumber(p.prompt), tonumber(p.completion)
        local arch = type(m.architecture) == "table" and m.architecture or {}
        local textOut = true   -- live 722: a music model (outputs audio AND text) was listed - only text-only models talk here
        if type(arch.output_modalities) == "table" then
            textOut = #arch.output_modalities > 0
            for _, mo in ipairs(arch.output_modalities) do if mo ~= "text" then textOut = false end end
        end
        if type(id) == "string" and id ~= "" and pin and pout and pin >= 0 and pout >= 0 and textOut and not id:find("embed", 1, true) then
            local params = {}
            if type(m.supported_parameters) == "table" then for _, s in ipairs(m.supported_parameters) do params[tostring(s)] = true end end
            local tp = type(m.top_provider) == "table" and m.top_provider or {}
            local ctx = tonumber(m.context_length) or tonumber(tp.context_length) or 0
            local desc = (tostring(m.description or "") .. " " .. id):lower()
            local rp = false
            for _, w in ipairs(RP_WORDS) do if desc:find(w, 1, true) then rp = true break end end
            local per100 = 100 * (pin * turn.inTok + pout * turn.outTok)
            local json = params.response_format == true or params.structured_outputs == true
            local label = id   -- a model's display name (not a faction): OpenRouter's own name when it gives one
            if type(m.name) == "string" and m.name ~= "" then label = m.name end
            out[#out + 1] = {
                id = id, name = label, ctx = ctx, pin = pin, pout = pout, per100 = per100,
                tier = (per100 == 0) and "free" or (per100 < A.OR_TIERS.budget) and "budget" or (per100 <= A.OR_TIERS.mid) and "mid" or "premium",
                json = json, strict = params.structured_outputs == true, fits = json and ctx >= 32000,
                think = params.reasoning == true or params.include_reasoning == true, rp = rp,
                maxOut = tonumber(tp.max_completion_tokens),   -- 725: the model's own output limit (thinking room stays under it)
                open = tp.is_moderated ~= true, maker = id:match("^([^/]+)/") or "",
                built = (id == "openai/gpt-oss-120b"), tested = A.OR_TESTED[id],
            }
        end
    end
    return out
end
-- pure: the picker's view - cost tier, kind, search words, sort, page
-- opt = { cost = "any"|"free"|"budget"|"mid"|"premium", kind = "any"|"fits"|"think"|"rp"|"open", q = "", sort = "price"|"name"|"room"|"tested",
--         score = function(m) -> 0..1 or nil (for "tested"), testcost = function(m) -> measured per100 or nil (753 tie-break),
--         page = 1, per = 12 }  ->  { rows, total, page, pages }
function A.OpenRouterModelView(list, opt)
    opt = opt or {}
    local cost, kind = opt.cost or "any", opt.kind or "any"
    local q = tostring(opt.q or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    local hit = {}
    for _, m in ipairs(list or {}) do
        local ok = (cost == "any" or m.tier == cost) and (kind == "any" or m[kind] == true)
        if ok and q ~= "" then ok = (m.id:lower():find(q, 1, true) or m.name:lower():find(q, 1, true)) ~= nil end
        if ok then hit[#hit + 1] = m end
    end
    local sort = opt.sort or "price"
    -- MODEL-PICK-1: "tested" = best test score first (opt.score(m) -> 0..1 or nil), then cheapest; untested models after, cheapest first
    -- 753: equal scores break on the MEASURED cost when both have one (opt.testcost(m) -> per100 from our runs), so the list
    -- agrees with the "Best tested" note under PICK FOR; catalogue price only when a measurement is missing
    local sc, tc = {}, {}
    if sort == "tested" then for _, m in ipairs(hit) do
        sc[m] = type(opt.score) == "function" and tonumber(opt.score(m)) or nil
        tc[m] = sc[m] and type(opt.testcost) == "function" and tonumber(opt.testcost(m)) or nil
    end end
    table.sort(hit, function(a, b)
        if sort == "tested" and sc[a] ~= sc[b] then
            if sc[a] == nil or sc[b] == nil then return sc[a] ~= nil end
            return sc[a] > sc[b]
        end
        if sort == "tested" and tc[a] and tc[b] and tc[a] ~= tc[b] then return tc[a] < tc[b] end
        if sort == "name" then return a.id < b.id end
        if sort == "room" then if a.ctx ~= b.ctx then return a.ctx > b.ctx end return a.id < b.id end
        if a.per100 ~= b.per100 then return a.per100 < b.per100 end
        return a.id < b.id
    end)
    local per = math.max(1, math.floor(tonumber(opt.per) or 12))
    local pages = math.max(1, math.ceil(#hit / per))
    local page = math.min(math.max(1, math.floor(tonumber(opt.page) or 1)), pages)
    local rows = {}
    for i = (page - 1) * per + 1, math.min(#hit, page * per) do rows[#rows + 1] = hit[i] end
    return { rows = rows, total = #hit, page = page, pages = pages }
end
-- pure: the short tags a row shows
function A.OpenRouterTags(m)
    local t = {}
    if m.built then t[#t + 1] = "AILIVE'S OWN" end
    if m.tested then t[#t + 1] = "TESTED" end
    if m.fits then t[#t + 1] = "FITS" end
    if m.think then t[#t + 1] = "THINKS" end
    if m.rp then t[#t + 1] = "RP" end
    if not m.open then t[#t + 1] = "FILTERED" end
    return table.concat(t, " ")
end
function A.OpenRouterPriceText(m)
    if m.per100 == 0 then return "FREE" end
    if m.per100 < 0.01 then return "<$0.01 /100" end
    return string.format("$%.2f /100", m.per100)
end
function A.OpenRouterRefreshModels()
    local M = A.OR_MODELS
    if M.state == "asking" then return false end
    local own = rawget(_G, "AIC_HTTP")
    if not (own and own.new and own.initLibs and own.initLibs()) then M.state, M.err = "failed", "the transport is not loaded"; return false end
    M.state, M.err = "asking", nil
    local ok = pcall(function()
        own.new("GET"):setUrl("https://openrouter.ai/api/v1/models"):setTimeout(40):addHeader("Accept", "application/json")
            :send(function(resp, err)
                local st = (not err and resp and resp.getStatus) and resp:getStatus() or 0
                if st ~= 200 then
                    M.state, M.err = "failed", tostring(err or ("OpenRouter answered " .. st)); log("MODELS refresh failed: " .. M.err)
                    local hm = rawget(_G, "AIC_Hub_Menu"); if hm and type(hm.refresh) == "function" then pcall(hm.refresh) end
                    return
                end
                local body = resp:getBody() or ""
                local cj = A._codec and A._codec.native
                local okD, data = false, nil
                if type(cj) == "table" and cj.decode then okD, data = pcall(cj.decode, body) end
                if not okD then local js = own.json and own.json(); if js then okD, data = pcall(js.decode, body) end end
                if not okD or type(data) ~= "table" then M.state, M.err = "failed", "the model list could not be read"; log("MODELS refresh: unreadable list"); return end
                M.list, M.at, M.state = A.OpenRouterParseModels(data), nowReal(), "ready"
                log("MODELS refresh: " .. #M.list .. " text models from " .. #body .. " bytes")
                local hm = rawget(_G, "AIC_Hub_Menu")   -- live 722: the open page kept saying "Asking..." until a press
                if hm and type(hm.refresh) == "function" then pcall(hm.refresh) end
            end)
    end)
    if not ok then M.state, M.err = "failed", "the request could not be sent" end
    return ok
end
-- live 722: every OpenRouter turn's embedding call failed and rested 300 s. With OPENROUTER and local chat-only servers the
-- embedder simply counts as resting: Long memory uses its word search, and no failing /v1/embeddings call or VRAM swap stalls it.
-- aic_local.lua loads after aic_uix.lua and every caller looks EmbedResting up at call time, so the wrap holds after a UI reload too.
A.NO_EMBED_PROVIDERS = { openrouter = true, ollama = true, koboldcpp = true, custom = true }
do
    local raw = A.EmbedResting
    if type(raw) == "function" and not A._embedRestWrapped then
        A._embedRestWrapped = true
        A.EmbedResting = function(st, t)
            if A.NO_EMBED_PROVIDERS[tostring(A.backendProvider)] then return true end
            return raw(st, t)
        end
    end
end
-- 725: what we know about a model id (from the fetched list), and whether it reasons before it answers
function A.OpenRouterModelInfo(id)
    local M = A.OR_MODELS
    if not (M and M.list) then return nil end
    if M._indexOf ~= M.list then
        M._index, M._indexOf = {}, M.list
        for _, m in ipairs(M.list) do M._index[m.id] = m end
    end
    return M._index[tostring(id)]
end
local THINK_NAMES = { "gpt%-oss", "deepseek%-r1", "qwq", "/o1", "/o3", "/o4", "think", "reason", "magistral" }
function A.OpenRouterThinks(id)
    local m = A.OpenRouterModelInfo(id)
    if m then return m.think == true, m end
    id = tostring(id or ""):lower()
    for _, pat in ipairs(THINK_NAMES) do if id:find(pat) then return true, nil end end
    return false, nil
end
A.OR_THINK_ROOM = { low = 1024, medium = 4096, high = 8192 }   -- tokens of thinking room per reasoning effort (a cap, not a charge)
function A.OpenRouterModelsStatus()
    local M = A.OR_MODELS
    if M.state == "asking" then return "Asking OpenRouter for its models..." end
    if M.state == "failed" then return "Could not fetch the list: " .. tostring(M.err) .. "." end
    if M.state == "ready" and M.list then
        local mins = math.floor((nowReal() - (M.at or nowReal())) / 60)
        return #M.list .. " models, fetched " .. ((mins < 1) and "just now" or (mins .. " min ago")) .. "."
    end
    return "Press REFRESH MODELS to fetch OpenRouter's list."
end

-- what answers at the address: llama.cpp (GET /props), KoboldCpp (GET /api/extra/version), Ollama (GET /api/version) or another
-- OpenAI-shaped server. Decides STRICT (a grammar - llama.cpp and KoboldCpp take one) and gives SETTINGS its connection line.
-- One question at a time; each answer or failure is kept until the address changes. Runtime only.
local PROBES = {
    { path = "/props", kind = "llamacpp", test = function(b) return b:find('"default_generation_settings"', 1, true) end,
      seen = function(b) return (b:match('"model_alias"%s*:%s*"([^"]*)"') or b:match('"model_path"%s*:%s*"([^"]*)"') or ""):gsub(".*[/\\]", ""),
                                b:match('"n_ctx"%s*:%s*(%d+)') end },
    { path = "/api/extra/version", kind = "koboldcpp", test = function(b) return b:find("KoboldCpp", 1, true) end },
    { path = "/api/version", kind = "ollama", test = function(b) return b:find('"version"', 1, true) end },
    { path = "/v1/models", kind = "other", test = function(b) return b:find('"data"', 1, true) end },
}
local function localJsonDecode(raw)
    if type(raw) ~= "string" or raw == "" then return nil end
    local cj = A._codec and A._codec.native
    if type(cj) == "table" and cj.decode then
        local ok, obj = pcall(cj.decode, raw)
        if ok and type(obj) == "table" then return obj end
    end
    local own = rawget(_G, "AIC_HTTP")
    local js = (type(own) == "table" and own.json and own.json()) or rawget(_G, "json")
    if type(js) == "table" and js.decode then
        local ok, obj = pcall(js.decode, raw)
        if ok and type(obj) == "table" then return obj end
    end
    return nil
end

local function normOllamaModel(name)
    return tostring(name or ""):gsub("^%s+", ""):gsub("%s+$", ""):lower():gsub(":latest$", "")
end

-- pure: parse Ollama GET /api/ps JSON -> { model = string, ctx = number|nil, gpuPct = number|nil } or nil
function A.OllamaParsePs(body, wantedModel)
    local data = localJsonDecode(body)
    if type(data) ~= "table" or type(data.models) ~= "table" or #data.models == 0 then return nil end
    local want = normOllamaModel(wantedModel)
    local pick = nil
    if want ~= "" then
        for _, m in ipairs(data.models) do
            if type(m) == "table" and (normOllamaModel(m.name) == want or normOllamaModel(m.model) == want) then
                pick = m; break
            end
        end
    else
        pick = type(data.models[1]) == "table" and data.models[1] or nil
    end
    if not pick then return nil end
    local model = tostring(pick.name or pick.model or "")
    local ctx = tonumber(pick.context_length)
    if ctx and ctx > 0 then ctx = math.floor(ctx) else ctx = nil end
    local size, sizeVram = tonumber(pick.size), tonumber(pick.size_vram)
    local gpuPct = (size and size > 0 and sizeVram and sizeVram >= 0) and math.floor((sizeVram / size) * 100 + 0.5) or nil
    if ctx == nil and model == "" then return nil end
    return { model = model, ctx = ctx, gpuPct = gpuPct }
end

function A.OllamaProbePs(base, wantedModel)
    base = type(base) == "string" and base:gsub("/+$", "") or ""
    if base == "" or not base:lower():find("^http://") then return end
    local own = rawget(_G, "AIC_HTTP")
    if not (own and own.initLibs and own.initLibs() and own.new) or A._ollamaPsInflight then return end
    local myGen = (tonumber(A._ollamaPsGen) or 0) + 1
    A._ollamaPsGen = myGen
    A._ollamaPsInflight = true
    A._ollamaPsAt = nowReal()
    local want = (type(wantedModel) == "string" and wantedModel ~= "") and wantedModel or A.LOCAL.model
    local ok = pcall(function()
        local req = own.new("GET")
        req:setUrl(base .. "/api/ps")
        if req.setTimeout then req:setTimeout(5) end
        req:send(function(resp, err)
            if A._ollamaPsGen == myGen then A._ollamaPsInflight = false end
            if A._ollamaPsGen ~= myGen then return end
            if A.LocalBackend and not A.LocalBackend() then return end
            if A.backendProvider == "custom" and A.LOCAL.address ~= base then return end
            local st = (not err and resp and resp.getStatus) and resp:getStatus() or 0
            local b = (st == 200 and resp.getBody) and tostring(resp:getBody() or "") or ""
            if st == 200 then
                local seen = A.OllamaParsePs(b, want)
                if seen then
                    A.LOCAL.seen = seen
                    log("PROBE " .. base .. " Ollama model=" .. tostring(seen.model) .. " ctx=" .. tostring(seen.ctx or "?")
                        .. (seen.gpuPct and (" gpu=" .. tostring(seen.gpuPct) .. "%") or ""))
                    local hm = rawget(_G, "AIC_Hub_Menu")
                    if hm and type(hm.refresh) == "function" then pcall(hm.refresh) end
                end
            end
        end)
    end)
    if not ok and A._ollamaPsGen == myGen then A._ollamaPsInflight = false end
end

function A.LocalOnResponse(be)
    if not A.LocalIsOllama(be) then return end
    if type(A.LOCAL.seen) == "table" and tonumber(A.LOCAL.seen.ctx) then return end
    if A._ollamaPsInflight or (nowReal() - (A._ollamaPsAt or -999)) < 30 then return end
    local want = (type(A.LOCAL.model) == "string" and A.LOCAL.model ~= "") and A.LOCAL.model or (type(be) == "table" and be.model) or ""
    A.OllamaProbePs(localBaseUrl(be), want)
end

function A.LocalProbe()
    local own = rawget(_G, "AIC_HTTP")
    if not (own and own.initLibs and own.initLibs() and own.new) then A.LOCAL.kind = "none"; return end
    local base, n = A.LOCAL.address, 0
    local probeGen = (tonumber(A._localProbeGen) or 0) + 1
    A._localProbeGen = probeGen
    A._ollamaPsGen = (tonumber(A._ollamaPsGen) or 0) + 1
    A._ollamaPsAt, A._ollamaPsInflight = nil, false
    local function nextProbe()
        n = n + 1
        local p = PROBES[n]
        if not p then A.LOCAL.kind = "none"; log("PROBE " .. base .. " - no server answered"); return end
        local ok = pcall(function()
            local req = own.new("GET")
            req:setUrl(base .. p.path)
            if req.setTimeout then req:setTimeout(5) end
            req:send(function(resp, err)
                if A._localProbeGen ~= probeGen or (A.LocalBackend and not A.LocalBackend()) or (A.backendProvider == "custom" and A.LOCAL.address ~= base) then return end
                local st = (not err and resp and resp.getStatus) and resp:getStatus() or 0
                local b = (st == 200 and resp.getBody) and tostring(resp:getBody() or "") or ""
                if st == 200 and p.test(b) then
                    A.LOCAL.kind = p.kind
                    if p.seen then local m, c = p.seen(b); A.LOCAL.seen = { model = m, ctx = tonumber(c) } end
                    log("PROBE " .. base .. " answers as " .. p.kind)
                    if p.kind == "ollama" then A.OllamaProbePs(base, A.LOCAL.model) end
                else
                    nextProbe()
                end
            end)
        end)
        if not ok then nextProbe() end
    end
    A.LOCAL.kind = "asking"
    nextProbe()
end

local KIND_NAME = { llamacpp = "llama.cpp", koboldcpp = "KoboldCpp", ollama = "Ollama", other = "a compatible server" }
-- the line SETTINGS shows under the connection rows
function A.LocalStatusText()
    if A.backendProvider == "openrouter" then   -- OPENROUTER-1
        local _, s = A.OpenRouterKeyStatus()
        return "OpenRouter, model " .. tostring(A.CLOUD.model) .. ". " .. tostring(s) .. " " .. A.OpenRouterSpendText()
    end
    if A.backendProvider ~= "custom" then return "" end
    local k = A.LOCAL.kind
    if k == nil then return "Not asked yet." end
    if k == "asking" then return "Asking " .. tostring(A.LOCAL.address) .. "..." end
    if k == "none" then return "Nothing answers at " .. tostring(A.LOCAL.address) .. " - is the server running?" end
    if k == "ollama" then
        local seen = A.LOCAL.seen
        local s = "Answering at " .. tostring(A.LOCAL.address) .. ": Ollama"
        if seen and (seen.ctx or (seen.model and seen.model ~= "")) then
            if seen.model and seen.model ~= "" then s = s .. ", model " .. seen.model end
            if seen.ctx then s = s .. ", room for " .. seen.ctx .. " tokens" end
            if seen.gpuPct and seen.gpuPct < 100 then s = s .. ", " .. seen.gpuPct .. "% GPU" end
            if tonumber(seen.ctx) and tonumber(seen.ctx) < A.LOCAL_ROOM_WANTED then
                if tonumber(A.LOCAL.fit) ~= 0 then
                    s = s .. ". Each character is told what fits in that room; a server with " .. A.LOCAL_ROOM_WANTED
                        .. " or more lets them be told everything"
                    if tonumber(seen.ctx) <= 8192 then
                        s = s .. " (raise Ollama Context Length to 16384+ for fuller briefings)"
                    end
                else
                    s = s .. ". That is too little for a long conversation (an officer's can need 17,000 or more) - give the server "
                        .. A.LOCAL_ROOM_WANTED .. " or more (Ollama: raise Context Length in Ollama Settings or set OLLAMA_CONTEXT_LENGTH=16384 or higher)"
                end
            end
            return s .. "."
        end
        return s .. " (no matching model loaded yet; set Ollama Context Length to 16384 or higher before chatting)."
    end
    local s = "Answering at " .. tostring(A.LOCAL.address) .. ": " .. (KIND_NAME[k] or k)
    local seen = A.LOCAL.seen
    if seen and seen.model and seen.model ~= "" then s = s .. ", model " .. seen.model end
    if seen and seen.ctx then s = s .. ", room for " .. seen.ctx .. " tokens" end
    -- LOCAL-WAIT-1 (live 673: an officer's conversation needed 17,121 tokens; the server had 16,384)
    if seen and tonumber(seen.ctx) and tonumber(seen.ctx) < A.LOCAL_ROOM_WANTED then
        if tonumber(A.LOCAL.fit) ~= 0 then   -- LOCAL-FIT-1 (live 681: the old warning still told an 8K player to give 32K)
            s = s .. ". Each character is told what fits in that room; a server with " .. A.LOCAL_ROOM_WANTED
                .. " or more lets them be told everything"
        else
            s = s .. ". That is too little for a long conversation (an officer's can need 17,000 or more) - give the server "
                .. A.LOCAL_ROOM_WANTED .. " or more (llama.cpp: --ctx-size " .. A.LOCAL_ROOM_WANTED .. ")"
        end
    end
    return s .. "."
end
A.LOCAL_ROOM_WANTED = 32768

-- LOCAL-WAIT-1: the COMMS RELAY line for a conversation the player's own server could not answer (aic_budget.lua LlmRelayText) -
-- a prompt bigger than its room, or no answer inside the wait - or nil (the usual line). Never for Player2 or the cloud.
function A.LocalRelayText(err)
    if not A.LocalBackend() then return nil end
    err = tostring(err or "")
    local t = (GetCurRealTime and GetCurRealTime()) or 0
    local big = A._localTooBig
    local isOllama = A.LocalIsOllama and A.LocalIsOllama()
    if err:find("400", 1, true) and type(big) == "table" and t - (tonumber(big.at) or -1e9) <= 30 then
        local function n(v) return v and (tostring(math.floor(v)):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")) or nil end
        local how = isOllama
            and "Ollama: raise Context Length or set OLLAMA_CONTEXT_LENGTH=16384 or higher"
            or ("llama.cpp: --ctx-size " .. A.LOCAL_ROOM_WANTED)
        return "[COMMS RELAY] Your own model server could not take this conversation: it needs room for about "
            .. (n(big.need) or "more") .. " tokens and the server has " .. (n(big.room) or "less") .. ". Start it with more room"
            .. " (" .. how .. "), or choose PLAYER2 under SETTINGS > OTHER > CONNECTION."
    end
    if err:find("timeout", 1, true) then
        if isOllama then
            return "[COMMS RELAY] Your Ollama server took longer than " .. tostring(A.LocalTimeout() or 90) .. " seconds and the line"
                .. " dropped. Keep Local Ollama thinking at OFF (FASTEST), raise Ollama Context Length, use a smaller model, or choose a longer wait under SETTINGS > OTHER > CONNECTION."
        end
        return "[COMMS RELAY] Your own model server took longer than " .. tostring(A.LocalTimeout() or 90) .. " seconds and the line"
            .. " dropped. A smaller model, or a longer wait under SETTINGS > OTHER > CONNECTION, may help."
    end
    return nil
end

-- pure: is this backend (default: the active one) a server on this PC?
function A.LocalBackend(be)
    if be == nil and A.ActiveBackend then
        local ok, b = pcall(A.ActiveBackend)
        be = ok and b or nil
    end
    return type(be) == "table" and A.LOCAL_PROVIDERS[be.provider] == true
end

-- how many calls may be in flight at once: 6 for Player2 and the cloud (as before); on a local server the player's setting
function A.LlmCap()
    if not A.LocalBackend() then return 6 end
    local n = math.floor(tonumber(A.LOCAL.slots) or 1)
    if n < 1 then n = 1 elseif n > 4 then n = 4 end
    return n
end

local function text(c)
    if type(c) == "string" then return c end
    if c == nil then return "" end
    return tostring(c)
end

-- pure: the strict turn order a local chat template demands. All system messages before the talk begins become ONE system
-- message; a system note after the talk began rides on a user turn where it stood; turns of the same role next to each other are
-- joined; the talk opens on a user turn. A new list of new tables - the caller's messages are never touched.
function A.WireTurns(messages)
    if type(messages) ~= "table" then return messages end
    local sys, out, talk = {}, {}, false
    for _, m in ipairs(messages) do
        if type(m) == "table" then
            local role, c = m.role, text(m.content)
            if role == "system" and not talk then
                if c:find("%S") then sys[#sys + 1] = c end
            else
                if role ~= "assistant" then role = "user" end
                talk = true
                local last = out[#out]
                if last and last.role == role then
                    last.content = last.content .. "\n\n" .. c
                else
                    out[#out + 1] = { role = role, content = c }
                end
            end
        end
    end
    if #out == 0 then out[1] = { role = "user", content = "Respond now, as instructed above." } end
    if out[1].role ~= "user" then table.insert(out, 1, { role = "user", content = "Continue." }) end
    local wire = {}
    if #sys > 0 then wire[1] = { role = "system", content = table.concat(sys, "\n\n") } end
    for _, m in ipairs(out) do wire[#wire + 1] = m end
    return wire
end

-- the hook in aic_uix.lua sendNow: the wire list for this backend (a local server: strict order; anything else: as sent)
function A.WireFor(be, messages)
    if not A.LocalBackend(be) then return messages end
    local ok, w = pcall(A.WireTurns, messages)
    if ok and type(w) == "table" then return w end
    log("WireTurns failed - sent as written: " .. tostring(w))
    return messages
end

-- pure: a refusal that is NOT about JSON mode - "context" (the prompt is longer than the server's context) or "turns" (the
-- template refused the turn order); nil for anything else. aic_uix.lua leaves JSON mode on for these.
function A.LocalRefusal(body)
    body = text(body)
    if body == "" then return nil end
    if body:find("exceed_context_size_error", 1, true) or body:find("exceeds the available context size", 1, true)
        or body:find("context length", 1, true) or body:find("context window", 1, true) then
        -- LOCAL-WAIT-1: what the conversation needed and what the server had, for the relay line the player sees (aic_budget.lua)
        local need = tonumber(body:match('"n_prompt_tokens"%s*:%s*(%d+)') or body:match("request %((%d+) tokens%)"))
        local room = tonumber(body:match('"n_ctx"%s*:%s*(%d+)') or body:match("context size %((%d+) tokens%)"))
        A._localTooBig = { need = need, room = room, at = (GetCurRealTime and GetCurRealTime()) or 0 }
        return "context"
    end
    if body:find("roles must alternate", 1, true) or body:find("System message must be at the beginning", 1, true) then return "turns" end
    return nil
end

-- ---------------------------------------------------------------- LOCAL-1 hardening (Ken 2026-11-16 "top priority, hardening the
-- local models"). Side by side on the mod's real prompts (census + council, 2026-11-16) against gpt-oss-120b, the local model:
--   a. was sent JSON mode (response_format) and the server did NOT hold it to JSON: Gemma 4 opens a "thought" channel, llama.cpp
--      waits for that channel to close before it applies the grammar, it never closes, and the whole answer lands in
--      reasoning_content - content "" (an empty completion), or 2,000 tokens of "<|report>" junk (SI_live_cargo_vs_memory).
--      A GBNF "grammar" sent in the request is applied from the first token: always one JSON object, nothing before it.
--   b. dropped or misspelt fields ("suggestions_topics"; no "internal_thoughts"/"felt") - the grammar asks for the prompt's own
--      REQUIRED keys, in the prompt's order, the reply first; a few known misspellings are put right on the conversation reply.
-- SETTINGS > OTHER > CONNECTION "How your own server keeps to the reply format": STRICT* (a grammar, for KOBOLDCPP - llama.cpp and
-- KoboldCpp both take one) / ASK (JSON mode, as Player2 is asked). OLLAMA takes no grammar and is always asked.
if A.LOCAL.strict == nil then A.LOCAL.strict = 1 end   -- 1 STRICT* / 0 ASK
A.LOCAL_GRAMMAR = { koboldcpp = true, llamacpp = true }   -- providers, and (for YOUR OWN SERVER) what the address answered as

-- LOCAL-FIT-3 (live 681, a fleet plan review on the 4B: one field ran on until the reply's room ran out - 6,479 chars, 1,536
-- tokens, unparseable, the review dropped). Every string has an end: 1,200 characters (2,000 for the spoken reply), lists 40 items.
-- Measured on the server: unbounded 1,500 tokens / 58 s / invalid JSON; bounded at 600 chars 3.6 s valid, at 1,200 9 s valid.
local G_BASE = [==[
pair   ::= string ":" ws value
value  ::= object | array | string | number | ( "true" | "false" | "null" ) ws
object ::= "{" ws ( pair ( "," ws pair ){0,40} )? "}" ws
array  ::= "[" ws ( value ( "," ws value ){0,40} )? "]" ws
string ::= "\"" char{0,1200} "\"" ws
text   ::= "\"" char{1,2000} "\"" ws
char   ::= [^"\\\x7F\x00-\x1F] | "\\" ( ["\\/bfnrt] | "u" [0-9a-fA-F]{4} )
number ::= "-"? ( [0-9] | [1-9] [0-9]{0,15} ) ( "." [0-9]+ )? ( [eE] [-+]? [0-9]{1,3} )? ws
ws     ::= | " " | "\n" [ \t]{0,20}
]==]

local REQ_MARK = "REQUIRED - always include all of these:"
-- pure: the keys a prompt marks REQUIRED, in its order - { {key=, enum={...}|nil}, ... } - or nil. Reads the contract sentence
-- '"reply":"<...>", "internal_thoughts":"<...>", "felt":"<a|b|c - ...>",' up to the first thing that is not such a key.
function A.LocalRequiredKeys(sys)
    sys = text(sys)
    local i = sys:find(REQ_MARK, 1, true)
    if not i then return nil end
    local pos, keys = i + #REQ_MARK, {}
    for _ = 1, 12 do
        local s, e, k = sys:find('^%s*"([%w_]+)"%s*:%s*"<', pos)
        if not s then break end
        local ce = sys:find('>"', e + 1, true)
        if not ce then break end
        local ph = sys:sub(e + 1, ce - 1)
        local enum = nil
        local head = ph:match("^([%w_|]+)[%s%-]") or ph:match("^([%w_|]+)$")
        if head and head:find("|", 1, true) then
            enum = {}
            for w in head:gmatch("[%w_]+") do enum[#enum + 1] = w end
        end
        keys[#keys + 1] = { key = k, enum = enum }
        pos = ce + 2
        local _, c2 = sys:find("^%s*,", pos)
        if not c2 then break end
        pos = c2 + 1
    end
    return (#keys > 0) and keys or nil
end

-- LOCAL-FAITH-G (live 685 on Qwen3.5-4B, Keppel): the orders step's draft reached the reply - [{"until":10,"verb":"patrol",
-- "sector":"Argon Prime"}] - and the 4B answered "I will order the Calypso to patrol Argon Prime" with NO orders: "orders" is optional
-- in the reply's grammar, so a small model promised and did nothing. With a draft attached the reply must DECIDE: "orders" exactly as
-- drafted, or "refuse" with its reason. The officer still chooses (accept or refuse, and the dice and the validator still judge);
-- what he can no longer do is promise without ordering. Pure: the draft array text, or nil.
local DRAFT_MARK = "[ORDER PROPOSAL: draft only."
function A.LocalOrderDraft(userText)
    userText = text(userText)
    local i = userText:find(DRAFT_MARK, 1, true)
    if not i then return nil end
    local arr = userText:sub(i):match("%]\n(%[.*%])%s*$")
    if not arr or not arr:find('"verb"', 1, true) or #arr > 1500 then return nil end
    return arr
end
local function gbnfText(s)
    return '"' .. tostring(s):gsub('[\\"%c]', function(c)
        if c == "\\" then return "\\\\" elseif c == '"' then return '\\"' elseif c == "\n" then return "\\n" end
        return ""
    end) .. '"'
end
-- pure: the GBNF for one JSON-mode call - the prompt's REQUIRED keys first (a "reply" may not be empty; a listed choice must be
-- one of its words), then any other fields; with no REQUIRED sentence, any one JSON object. draft (LOCAL-FAITH-G): the orders
-- step's draft - right after the REQUIRED keys the reply must carry "orders" exactly as drafted, or "refuse" with a reason.
function A.LocalGrammar(sys, draft)
    local keys = A.LocalRequiredKeys(sys)
    if not keys then return 'root ::= "{" ws ( pair ( "," ws pair ){0,40} )? "}"\n' .. G_BASE end
    if draft then
        local g = A.LocalGrammar(sys)
        local decide = ' ( "," ws "\\"orders\\"" ws ":" ws ' .. gbnfText(draft) .. ' ws | "," ws "\\"refuse\\"" ws ":" ws text )'
        local a, b = g:find(' ( "," ws pair ){0,40} "}"', 1, true)
        if not a then return g end
        return g:sub(1, a - 1) .. decide .. g:sub(a)
    end
    local parts, extra = {}, {}
    for n, kd in ipairs(keys) do
        local v = "string"   -- every REQUIRED placeholder is a "<...>" string
        if kd.key == "reply" then v = "text"
        elseif kd.enum then
            local alts = {}
            for _, w in ipairs(kd.enum) do alts[#alts + 1] = '"\\"' .. w .. '\\""' end
            v = "enum" .. n
            extra[#extra + 1] = v .. " ::= ( " .. table.concat(alts, " | ") .. " ) ws"
        end
        parts[#parts + 1] = (n > 1 and '"," ws ' or "") .. '"\\"' .. kd.key .. '\\"" ws ":" ws ' .. v
    end
    return 'root ::= "{" ws ' .. table.concat(parts, " ") .. ' ( "," ws pair ){0,40} "}"\n' .. table.concat(extra, "\n")
        .. ((#extra > 0) and "\n" or "") .. G_BASE
end

-- ---------------------------------------------------------------- LOCAL-FIT-1 (Ken 2026-11-16: "switch priority to the local
-- model testing, 8k context window, in game testing. Work on this until it works mostly"). An own officer's briefing is 13,000-
-- 16,400 tokens (token audit, PROMPT-8K S1); an 8,192-token server refuses it outright. On YOUR OWN SERVER the briefing is fitted to
-- the room the server reported (A.LOCAL.seen.ctx), part by part, using the compiler's record of where each part sits
-- (aic_compiler.lua A._lastTrace): first whole parts the player's line does not point to, then the long parts cut back to their
-- head, then older turns of the talk. Never cut: who he is, the honesty rules, the reply format, this turn's dice, the line.
-- Player2 and the cloud services never come here. SETTINGS > OTHER > CONNECTION "How much each character is told".
if A.LOCAL.fit == nil then A.LOCAL.fit = 1 end   -- 1 FIT MY SERVER* / 0 AS WRITTEN
A.LOCAL_FIT = A.LOCAL_FIT or {
    charsPerToken = 3.7,    -- Qwen measured 4.19 on these prompts; 3.7 errs long so the estimate stays under the room
    overhead = 192,         -- the chat template's own tokens
    replySmall = 1536,      -- the reply's room on a server of 16K or less (677 conversations wrote 160-364 tokens)
    keepTurns = 4,          -- talk kept when older turns must go
    -- LOCAL-FIT-2: the closing line of a fitted conversation briefing (counted inside the room: pass 1-4 leave space for it)
    lastWord = "LAST WORD, on the words you speak only (an order the Commander gave still goes in your orders list, as above): talk"
        .. " as yourself, never with the words of these instructions - verb, engine, step, manual, JSON, executing, token.",
    lastWordRoom = 80,      -- its tokens, kept free by the passes
    -- LOCAL-SCOPE-1: words that mean the order is for someone else (the whole order list stays offered)
    chainWords = { "tell", "have", "hand", "pass", "relay", "send word", "instruct", "forward", "delegate", "order your", "orders to",
        "your ships", "your wing", "your squadron", "your fleet", "all ships", "everyone", "message" },
    -- pass 1: whole parts dropped unless the line points to them (then they are cut back instead)
    drop = { "news.galactic", "world.secrets", "intel.trade", "intel.confidential", "econ.broker", "realm.veteran", "world.galaxy",
        "world.traffic", "world.nearby", "role.clearance", "realm.known", "doctrine.taught", "history.recalled", "contract.items",
        "contract.security", "contract.diplomacy", "econ.station_books", "econ.supply", "econ.loans", "plan.current" },
    -- pass 2 / 4: long parts cut back to their head (characters kept). An ORDERED list (offline 681: `pairs` walked a keyed table in a
    -- different order each run, so one run kept 6,600 chars of the roll call and the next 1,800 - prompts 3,700 to 4,900 tokens, and the
    -- 4B's orders 11/15 vs 9/15). Pass 2 cuts every one of them once a briefing needs fitting at all: a small model does better told
    -- less about more that matters.
    cap = { { "rank.chain", 1800 }, { "contract.captain", 5000 }, { "fleet.own", 1800 }, { "char.temper", 700 }, { "memory.player", 1400 },
        { "world.places", 700 }, { "orders.queue", 900 }, { "receipts.outcomes", 700 }, { "history.recalled", 800 }, { "econ.supply", 900 },
        { "news.galactic", 500 }, { "doctrine.taught", 700 }, { "intel.trade", 400 },
        -- a fleet commander's plan review (live 681: 28,034 chars, about 7,800 tokens - 6,604 counted, 8,140 with the reply's room of
        -- 8,192): the commander's own record and the force list are its heavy parts; the verbs, the plan and the verdict stay whole
        { "plans.officer", 3000 }, { "plans.force", 2500 }, { "plans.confidence", 600 } },
    capTight = { { "rank.chain", 900 }, { "fleet.own", 900 }, { "contract.captain", 3000 }, { "memory.player", 700 }, { "char.temper", 400 } },
    -- LOCAL-FIT-4 (live 683, Keppel): a head-cut of the fleet part kept 1,800 chars of weapon catalogue and lost the sentence that says
    -- each subordinate's CURRENT order ("WSL-971 Asp ... doing Patrol") - she then told the Commander "the fleet stays put" while three
    -- ships patrolled another sector. A part with a compactor keeps its facts first: the compact form, and only then the head-cut.
    compact = {
        ["fleet.own"] = function(t)
            local head = t:match("^(.-)\n\nWEAPON READINESS") or t:match("^(.-)\n\n")
            local per = t:match("(Per%-ship detail.-%]%]?)%.%s+Describe") or t:match("(Per%-ship detail[^\n]*)")
            if not head and not per then return nil end
            local out = { head or "" }
            local own = t:match("OWN SHIP: (FITTED %- [^.]-operational)")
            if own then out[#out + 1] = "YOUR OWN SHIP'S WEAPONS: " .. own .. "." end
            if per then out[#out + 1] = (per:gsub("%s*%[ARMAMENT:[^%]]*%]", ""):gsub("%s*LOADOUT%b{}", "")) .. "." end
            return table.concat(out, "\n") .. "\n\n"
        end,
        ["receipts.outcomes"] = function(t)
            local out = {}
            for line in (t .. "\n"):gmatch("([^\n]*)\n") do
                if line:match("^YOUR LAST ORDERS") or line:match("^THE ORDER SET BEFORE") or line:match("^%- ") then out[#out + 1] = line
                elseif line:match("^THESE RECEIPTS OVERRULE") then out[#out + 1] = (line:match("^(.-%.)%s") or line) end
            end
            if #out == 0 then return nil end
            return table.concat(out, "\n") .. "\n\n"
        end,
        -- LOCAL-FIT-5 (live 689, Nil Gerra on the 4B at 8K): the doctrine part (2,474 chars) was head-cut to 500; the Commander's long
        -- heading took the room, the third tenet and the "he is asking about doctrine" instruction at the end were lost, and she said
        -- "there are no tenets to recite" while the record under her answer listed three. Facts first, in short forms: his tenets and
        -- any restriction, the instruction when he asks, then her own doctrine and temperament (a head-cut then loses those last).
        ["doctrine.taught"] = function(t)
            local out, tenets = {}, {}
            for line in (t .. "\n"):gmatch("([^\n]*)\n") do
                if line:match("^%- ") then tenets[#tenets + 1] = line end
            end
            if #tenets > 0 then
                local br = t:match("%(These are the command doctrine and the (%a+) doctrine")
                out[#out + 1] = "FLEET DOCTRINE FROM YOUR COMMANDER (his orders come first; doctrine fills the gaps"
                    .. (br and ("; the command and " .. br .. " parts, for what your ship is doing") or "") .. "):\n" .. table.concat(tenets, "\n")
            end
            local fence = t:match("(STANDING RESTRICTION: you do not take ships into .-) %- not even")
            if fence then out[#out + 1] = fence .. ", not even on an order, unless he orders it regardless of doctrine." end
            if t:find("THE PLAYER IS ASKING ABOUT DOCTRINE", 1, true) then
                out[#out + 1] = "HE IS ASKING ABOUT DOCTRINE: recite his tenets above plainly, in order, then your own with the source in"
                    .. " its brackets. If he has written none, say so. Do not invent tenets."
            end
            local own = t:match("DOCTRINE YOU HAVE BEEN TAUGHT, and hold as your own: (.-)%. Those marked")
            if own then out[#out + 1] = "YOUR OWN DOCTRINE: " .. own .. "." end
            local temper = t:match("YOUR COMMAND TEMPERAMENT[^:]*:%s*([^\n]+)")
            if temper then out[#out + 1] = "YOUR TEMPERAMENT: " .. temper end
            if #out == 0 then return nil end
            return "\n\n" .. table.concat(out, "\n") .. "\n"
        end,
    },
    -- the topics a part answers (a part the line points to is cut back, never dropped)
    topics = { ["news.galactic"] = "news", ["world.secrets"] = "intel", ["intel.trade"] = "intel", ["intel.confidential"] = "intel",
        ["econ.broker"] = "trade", ["econ.supply"] = "trade", ["econ.station_books"] = "trade", ["econ.loans"] = "trade",
        ["contract.items"] = "trade", ["doctrine.taught"] = "doctrine", ["history.recalled"] = "memory", ["world.galaxy"] = "news",
        ["realm.known"] = "news", ["realm.veteran"] = "chain", ["role.clearance"] = "intel" },
}
local function estTokens(messages)
    local n = 0
    for _, m in ipairs(messages or {}) do n = n + #text(m.content) end
    return math.ceil(n / A.LOCAL_FIT.charsPerToken) + A.LOCAL_FIT.overhead
end
-- RETRIEVE-WIRE-1 slice 1 (review agent 2026-11-17: "a successful fit proves the prompt fits, not that the most relevant
-- evidence survived"): a part that is a LIST of separate pieces is cut by WORTH, not by position - each piece graded against the
-- player's line with aic_retrieve.lua RetrieveGrade (words, the part's topic), the best kept up to the cap and shown in their own
-- order, the rest counted. Nothing in the line pointing into the list = the head-cut as before. SPEC PROMPT-8K s3.7 (the
-- whole-briefing RetrieveFit from provider items is the next slice).
A.LOCAL_FIT.graded = A.LOCAL_FIT.graded or {
    -- id -> how the part splits: "excerpts" (a heading line, then pieces between --- lines) or "lines" (a heading line, then one
    -- piece per line); authority = how far the grade trusts it (aic_retrieve.lua R.AUTH)
    -- build 701 (live 700: no list part was ever graded - the real providers write "HEADING: a; b; c." on one line, the gate
    -- had tested one piece per line): "items" reads each paragraph as a heading and its "; " items, any closing sentence kept
    ["history.recalled"] = { split = "excerpts", authority = "history" },
    ["memory.player"] = { split = "items", authority = "history" },
    ["world.places"] = { split = "items", authority = "observed" },
    ["econ.supply"] = { split = "items", authority = "ledger" },
    ["news.galactic"] = { split = "items", authority = "news" },
    ["intel.trade"] = { split = "items", authority = "assessed" },
}
-- pure: one paragraph "HEADING: a; b; c. Closing sentence." -> head, items, tail (nil when it is not a list of two or more)
local function listOf(par)
    local head, rest = par:match("^(.-:%s+)(.+)$")
    if not head or not rest:find("; ", 1, true) then return nil end
    local items = {}
    for it in (rest .. "; "):gmatch("(.-); ") do items[#items + 1] = it end
    if #items < 2 then return nil end
    local tail, last = "", items[#items]
    local a, b = last:match("^(.-)%.(%s+%u.*)$")
    if a then items[#items], tail = a, "." .. b
    else
        local c = last:match("^(.-)%.%s*$")
        if c then items[#items], tail = c, "." end
    end
    return head, items, tail
end
-- pure: the "items" cut - every list item in the part graded together, the best kept within the cap, each list in its own order
local function gradedItems(id, cfg, lead, body, keep, q)
    local segs, lists, fixed = {}, 0, 0
    for par, nl in body:gmatch("([^\n]*)(\n*)") do
        if par ~= "" or nl ~= "" then
            local h, its, tl = listOf(par)
            if h then segs[#segs + 1] = { h = h, its = its, tl = tl, nl = nl }; lists = lists + 1; fixed = fixed + #h + #tl + #nl + 24
            else segs[#segs + 1] = { t = par, nl = nl }; fixed = fixed + #par + #nl end
        end
    end
    if lists == 0 then return nil end
    local topic = A.LOCAL_FIT.topics[id]
    local scored, pointed, total = {}, false, 0
    for si, sg in ipairs(segs) do
        for ii, it in ipairs(sg.its or {}) do
            total = total + 1
            local sc, parts = A.RetrieveGrade({ text = it, provider = id, authority = cfg.authority, topics = topic and { topic } or nil }, q)
            if parts and parts.why ~= "background" then pointed = true end
            scored[#scored + 1] = { si = si, ii = ii, t = it, s = sc or 0, n = total }
        end
    end
    if not pointed then return nil end
    local room = keep - #lead - fixed
    if room <= 0 then return nil end
    table.sort(scored, function(x, y) if x.s ~= y.s then return x.s > y.s end return x.n < y.n end)
    local take, used, kept = {}, 0, 0
    for _, x in ipairs(scored) do
        local cost = #x.t + 2
        if used + cost <= room then take[x.si] = take[x.si] or {}; take[x.si][x.ii] = true; used = used + cost; kept = kept + 1 end
    end
    if kept == 0 then return nil end
    local out = { lead }
    for si, sg in ipairs(segs) do
        if sg.its then
            local k = {}
            for ii, it in ipairs(sg.its) do if take[si] and take[si][ii] then k[#k + 1] = it end end
            local more = #sg.its - #k
            out[#out + 1] = sg.h .. table.concat(k, "; ") .. ((more > 0) and (((#k > 0) and " (" or "(") .. more .. " more on record)") or "") .. sg.tl .. sg.nl
        else out[#out + 1] = sg.t .. sg.nl end
    end
    return table.concat(out), kept, total
end
-- pure: the graded cut of one part -> new text, kept, total (nil when the part is not a list, or nothing in the line points in)
function A.LocalGradedCut(id, s, keep, q)
    local cfg = A.LOCAL_FIT.graded[id]
    if not cfg or type(s) ~= "string" or #s <= keep or type(q) ~= "table" or not A.RetrieveGrade then return nil end
    if cfg.split == "items" then
        local lead0, body0 = s:match("^(%s*)(.*)$")
        local t, k, n = gradedItems(id, cfg, lead0, body0, keep, q)
        if t then return t, k, n end
        if select(2, body0:gsub("\n", "")) < 2 then return nil end   -- no list and no lines to grade: the head-cut
    end
    local lead, body = s:match("^(%s*)(.*)$")
    local head, rest
    if cfg.split == "excerpts" then
        head, rest = body:match("^(.-:\n)(.*)$")
        if not head then return nil end
    else
        head, rest = body:match("^([^\n]*\n)(.*)$")
        if not head then return nil end
    end
    local pieces = {}
    if cfg.split == "excerpts" then
        for p in (rest .. "\n---\n"):gmatch("(.-)\n%-%-%-\n") do if p:find("%S") then pieces[#pieces + 1] = p end end
    else
        for p in (rest .. "\n"):gmatch("([^\n]*)\n") do if p:find("%S") then pieces[#pieces + 1] = p end end
    end
    if #pieces < 2 then return nil end
    local topic = A.LOCAL_FIT.topics[id]
    local scored, pointed = {}, false
    for i, p in ipairs(pieces) do
        local sc, parts = A.RetrieveGrade({ text = p, provider = id, authority = cfg.authority, topics = topic and { topic } or nil }, q)
        if parts and parts.why ~= "background" then pointed = true end
        scored[#scored + 1] = { i = i, t = p, s = sc or 0 }
    end
    if not pointed then return nil end   -- nothing in the line points into the list: the head-cut is as good as any
    table.sort(scored, function(a, b) if a.s ~= b.s then return a.s > b.s end return a.i < b.i end)
    local sep = (cfg.split == "excerpts") and "\n---\n" or "\n"
    local room = keep - #lead - #head - 24
    local take, used = {}, 0
    for _, x in ipairs(scored) do
        local cost = #x.t + #sep
        if used + cost <= room then take[#take + 1] = x; used = used + cost end
    end
    if #take == 0 then return nil end
    table.sort(take, function(a, b) return a.i < b.i end)
    local out = {}
    for _, x in ipairs(take) do out[#out + 1] = x.t end
    local more = #pieces - #take
    return lead .. head .. table.concat(out, sep) .. ((more > 0) and ("\n(" .. more .. " more on record)") or "") .. "\n", #take, #pieces
end
-- 703 ROOM-BY-QUESTION (RETRIEVE-WIRE-1 slice 2; Ken 2026-11-17: "she kept 3,000 characters of orders manual plus the chain of
-- command against 300 characters of who she is as a person"; live 702: asked "what is the state of the fleet?", the Admiral's fleet
-- facts were cut 9,783 -> 900 while 3,000 of manual stayed, and she reported twelve ships lost that no record holds).
-- The fixed caps become the DEFAULT; the topics the player's line points to (aic_retrieve.lua RetrieveQuery, the same words the
-- graded cut reads) move room toward the parts that answer it and away from the ones that do not. Floors, never removal
-- (LOCAL-SCOPE-1): the orders manual keeps its narrowed verbs and never drops below its floor, and a line that gives an order keeps
-- it whole. Words, not embeddings: your own server is chat-only (embeddings are a later step when a server offers them).
A.LOCAL_FIT.room = A.LOCAL_FIT.room or {
    -- focus -> { part = characters }; a value above the default raises the part, below it lowers it
    fleet = { ["fleet.own"] = 4000, ["receipts.outcomes"] = 1100, ["orders.queue"] = 1200, ["contract.captain"] = 3000, ["memory.player"] = 900 },
    chain = { ["rank.chain"] = 3200, ["contract.captain"] = 3000, ["fleet.own"] = 1200 },
    memory = { ["memory.player"] = 2400, ["history.recalled"] = 1600, ["contract.captain"] = 3000, ["rank.chain"] = 1200 },
    temper = { ["char.temper"] = 1400, ["memory.player"] = 1800, ["contract.captain"] = 3000, ["rank.chain"] = 1200 },
    personal = { ["char.temper"] = 1400, ["memory.player"] = 2200, ["history.recalled"] = 1200, ["contract.captain"] = 1500,
        ["rank.chain"] = 900, ["fleet.own"] = 900, ["orders.queue"] = 600, ["receipts.outcomes"] = 500 },
}
A.LOCAL_FIT.roomOrder = A.LOCAL_FIT.roomOrder or { "personal", "fleet", "chain", "memory", "temper" }
A.LOCAL_FIT.manualFloor = A.LOCAL_FIT.manualFloor or 1500
-- the chain's room needs a word ABOUT the chain: "Admiral, ..." is how the player addresses her, not a question about rank
A.LOCAL_FIT.chainRoomWords = A.LOCAL_FIT.chainRoomWords or { "officer", "officers", "chain", "superior", "promotion", "promote",
    "rank", "post", "posting", "seat" }
-- pure: the caps for this line -> { part = chars } (only parts that differ from the defaults), "fleet+memory" or nil, { part = true } raised
function A.LocalRoomFor(q, line)
    local F = A.LOCAL_FIT
    local def = {}
    for _, c in ipairs(F.cap) do def[c[1]] = c[2] end
    local on = {}
    for _, f in ipairs(F.roomOrder) do
        if f == "personal" then
            if A.PersonalLine and A.PersonalLine(line) then on[#on + 1] = f end
        elseif f == "chain" then
            local hit = false
            for _, w in ipairs(F.chainRoomWords) do if type(q) == "table" and type(q.words) == "table" and q.words[w] then hit = true break end end
            if hit then on[#on + 1] = f end
        elseif type(q) == "table" and type(q.topics) == "table" and q.topics[f] then on[#on + 1] = f end
    end
    if #on == 0 then return {}, nil, {} end
    local up, down = {}, {}
    for _, f in ipairs(on) do
        for id, n in pairs(F.room[f] or {}) do
            local d = def[id]
            if d then
                if n > d then up[id] = math.max(up[id] or 0, n)
                elseif n < d then down[id] = math.min(down[id] or d, n) end
            end
        end
    end
    local caps, raised = {}, {}
    for id, n in pairs(up) do caps[id] = n; raised[id] = true end
    local orders = type(q) == "table" and type(q.topics) == "table" and q.topics.orders
    for id, n in pairs(down) do
        if not up[id] then
            if id == "contract.captain" then
                if not orders then caps[id] = math.max(n, F.manualFloor) end   -- an order line keeps the manual whole
            else caps[id] = n end
        end
    end
    return caps, table.concat(on, "+"), raised
end
-- cut a part back to about `keep` characters, at the end of a sentence where one is near
local function headOf(s, keep)
    if #s <= keep then return s end
    local cut = s:sub(1, keep)
    local last = 0
    for i = #cut, math.max(1, keep - 400), -1 do
        local c = cut:sub(i, i)
        if c == "." or c == "\n" then last = i break end
    end
    return (last > 0 and cut:sub(1, last) or cut) .. " (more on record)"
end
-- pure: fit `messages` (the wire list: one system message first) into `room` tokens of input. trace = the compiler's record of
-- this turn's system prompt (spans id/at/n over the same bytes), or nil. line = the player's words (what the line points to).
-- -> messages (a new list when anything changed), report { before, after, dropped = {}, cut = {}, turns, over }
function A.LocalFit(messages, room, trace, line)
    local F = A.LOCAL_FIT
    local rep = { before = estTokens(messages), dropped = {}, cut = {}, turns = 0 }
    rep.after = rep.before
    if type(messages) ~= "table" or rep.before <= room then return messages, rep end
    local out = {}
    for i, m in ipairs(messages) do out[i] = { role = m.role, content = text(m.content) } end
    local sys = (out[1] and out[1].role == "system") and out[1] or nil
    local q = A.RetrieveQuery and A.RetrieveQuery(line or "", "none", nil, nil, nil) or { topics = {} }
    -- the parts of the system prompt, when the record matches these very bytes
    local parts
    if sys and type(trace) == "table" and tonumber(trace.sys) == #sys.content and type(trace.sp) == "table" then
        -- only when the record covers these bytes exactly - from byte 0, end to end, no gap - or no part is cut by name
        parts = {}
        local pos = 0
        for _, s in ipairs(trace.sp) do
            local at, n = tonumber(s.at), tonumber(s.n)
            if not at or not n or at ~= pos or n < 0 then parts = nil break end
            if n > 0 then parts[#parts + 1] = { id = s.id, text = sys.content:sub(at + 1, at + n) } end
            pos = at + n
        end
        if parts and pos ~= #sys.content then parts = nil end
    end
    rep.parts = parts and #parts or 0
    local fullRoom = room
    -- LOCAL-FIT-2 is for a conversation only (live 682: it was added to a fleet plan review, whose JSON has a "verb" field)
    local isConv = false
    for _, p in ipairs(parts or {}) do if p.id == "conv.identity" then isConv = true break end end
    local lastWord = isConv and F.lastWord ~= "" and F.lastWord or nil
    if lastWord then room = room - (F.lastWordRoom or 0) end   -- LOCAL-FIT-2 keeps its own space
    local function rebuild()
        if not parts then return end
        local b = {}
        for _, p in ipairs(parts) do b[#b + 1] = p.text end
        sys.content = table.concat(b)
        rep.after = estTokens(out)
    end
    local function find(id) for _, p in ipairs(parts or {}) do if p.id == id then return p end end end
    local roomRaised = {}   -- 703: the parts this line is about (tightened last)
    local function capPart(id, keep)
        local p = find(id)
        local cf = F.compact and F.compact[id]
        if p and cf and #p.text > keep and not p.compacted then   -- LOCAL-FIT-4: the facts first
            local ok, c = pcall(cf, p.text)
            if ok and type(c) == "string" and c ~= "" and #c < #p.text then
                rep.cut[#rep.cut + 1] = id .. " " .. #p.text .. "->" .. #c .. " (facts kept)"
                p.text, p.compacted = c, true; rebuild()
            end
        end
        if p and #p.text > keep then
            -- RETRIEVE-WIRE-1: a list part keeps its most relevant pieces; the head-cut only when nothing in the line points in
            local ok, g, kept, total = pcall(A.LocalGradedCut, id, p.text, keep, q)
            if ok and type(g) == "string" and #g <= keep then
                rep.cut[#rep.cut + 1] = id .. " " .. #p.text .. "->" .. #g .. " (graded: " .. kept .. " of " .. total .. " kept)"
                p.text = g; rebuild()
            else
                rep.cut[#rep.cut + 1] = id .. " " .. #p.text .. "->" .. keep
                p.text = headOf(p.text, keep); rebuild()
            end
        end
    end
    if parts then
        -- pass 0, LOCAL-SCOPE-1 (Ken 2026-11-16: "We can cut the officer conversations and orders etc in order to meet the technical
        -- restrictions, not cut out entirely but reduce the scope ... as long as the execution is faithful to the orders"): on a fitted
        -- briefing the orders a small model chooses from are the core twelve (aic_ordersstep.lua), narrowed to those the player's words
        -- point to - not the full list of 55. A verb not offered is not given; nothing is invented in its place.
        local man = find("contract.captain")
        -- an order carried down the chain or given to another ship ("tell Keppel...", "have the Asp hold") needs the hand-off and
        -- courier orders and a ship to name: such a line keeps the whole list
        local chain = false
        local ll = " " .. string.lower(line or ""):gsub("[^%a' ]", " ") .. " "
        for _, w in ipairs(F.chainWords or {}) do if ll:find(" " .. w .. " ", 1, true) then chain = true break end end
        if chain then rep.verbs = "all (an order for someone else)" end
        if man and A.OrdersStepVerbs and not chain then
            local s, e, list = man.text:find('"verb":"([%w_|]+)"')
            if s then
                local keep, n = A.OrdersStepVerbs(line or ""), 0
                for _ in list:gmatch("[%w_]+") do n = n + 1 end
                if #keep > 0 and #keep < n then
                    man.text = man.text:sub(1, s - 1) .. '"verb":"' .. table.concat(keep, "|") .. '"' .. man.text:sub(e + 1)
                    rep.verbs = #keep .. " of " .. n .. " (" .. table.concat(keep, ",") .. ")"
                    rebuild()
                end
            end
        end
        -- pass 1: whole parts the line does not point to
        for _, id in ipairs(F.drop) do
            if rep.after <= room then break end
            local p = find(id)
            if p and p.text ~= "" then
                if F.topics[id] and q.topics[F.topics[id]] then
                    local keep = 600
                    for _, c in ipairs(F.cap) do if c[1] == id then keep = c[2] end end
                    capPart(id, keep)
                else
                    rep.dropped[#rep.dropped + 1] = id .. "(" .. #p.text .. ")"
                    p.text = ""; rebuild()
                end
            end
        end
        -- pass 2: the long parts cut back to their head - all of them, in order (the same briefing every time)
        -- 703 ROOM-BY-QUESTION: each cap follows what the line is about (A.LocalRoomFor); unknown topics keep the old caps
        local caps, focus, raised = A.LocalRoomFor(q, line)
        rep.focus, roomRaised = focus, raised
        for _, c in ipairs(F.cap) do capPart(c[1], caps[c[1]] or c[2]) end
    end
    -- pass 3: older turns of the talk (the system prompt and the newest turns stay)
    local first = sys and 2 or 1
    while rep.after > room and (#out - first + 1) > F.keepTurns do
        table.remove(out, first); rep.turns = rep.turns + 1
        rep.after = estTokens(out)
    end
    if out[first] and out[first].role ~= "user" then table.insert(out, first, { role = "user", content = "Continue." }) end
    -- pass 4: tighter still - the parts the line is about are tightened last (703)
    if parts then
        for _, c in ipairs(F.capTight) do if rep.after > room and not roomRaised[c[1]] then capPart(c[1], c[2]) end end
        for _, c in ipairs(F.capTight) do if rep.after > room and roomRaised[c[1]] then capPart(c[1], c[2]) end end
    end
    -- LOCAL-FIT-2 (live 681 on Qwen3.5-4B: "the engine will force us to move", "engage the patrol verb", cargo recited to a trust
    -- question): a small model echoes the instructions' own words. A last word at the very end, where it reads closest.
    if parts and lastWord then
        sys.content = sys.content .. "\n\n" .. lastWord
        rep.after = estTokens(out); rep.lastWord = true
    end
    rep.over = rep.after > fullRoom
    return out, rep
end

-- the hook in aic_uix.lua sendNow, after JSON mode is set: a server that takes a grammar gets one instead of JSON mode
-- pure: the player's own words from the last message - everything before the first bracketed note. 703 live: with no reports
-- the engine snapshot follows on ONE newline ("...off duty?\n[Engine snapshot ... Hold Position ..."); the old "\n\n[" match missed
-- it and the first 300 characters were read instead, so "hold" narrowed the orders and blocked a personal line's room.
function A.LocalLineOf(content)
    local s = text(content)
    return s:match("^(.-)\n+%[") or s:sub(1, 300)
end
function A.WireFormat(be, body)
    if type(be) ~= "table" or type(body) ~= "table" then return end
    if be.provider == "openrouter" then   -- OPENROUTER-1
        A._wireLayer = be.layer   -- LAYERS-1: aic_http stamps this request with its layer (the spend per layer)
        body.usage = { include = true }   -- OpenRouter reports what each reply really cost (the CONNECTION page's spend line)
        -- live 720: gpt-oss reasons inside max_tokens, and the intent reader's short reply came back unreadable; short calls
        -- think briefly and leave their reasoning out of the reply
        -- LAYERS-1 P1b: the layer's own thinking effort when the player set one; AUTO keeps the rule below
        if body.reasoning == nil and (be.effort == "low" or be.effort == "medium" or be.effort == "high") then
            body.reasoning = { effort = be.effort, exclude = true }
        end
        if body.reasoning == nil and tonumber(body.max_tokens) and tonumber(body.max_tokens) <= 1000 then
            body.reasoning = { effort = "low", exclude = true }
        end
        -- 725 (live 724: a council on gpt-oss-20b spent 1707 of 1600 tokens and its JSON was cut off): a reasoning model thinks
        -- inside max_tokens, so it gets thinking room on top of the answer's own budget, under the model's published output limit
        local mt = tonumber(body.max_tokens)
        local thinks, info = A.OpenRouterThinks(body.model or be.model)
        if mt and thinks then
            local effort = (type(body.reasoning) == "table" and body.reasoning.effort) or "medium"
            mt = mt + (A.OR_THINK_ROOM[effort] or A.OR_THINK_ROOM.medium)
        end
        -- 727 (review P2 on 725): never above the model's published output limit, whatever the caller or the layer asked for
        local cap = info and tonumber(info.maxOut)
        if mt and cap and cap > 0 and mt > cap then mt = cap end
        if mt then body.max_tokens = mt end
        -- 728: the line names what was really sent - the layer, the model, its thinking effort and its token room
        log("OPENROUTER " .. tostring(be.layer or "default") .. " -> " .. tostring(body.model or be.model)
            .. " think=" .. tostring(type(body.reasoning) == "table" and body.reasoning.effort or "auto") .. " max=" .. tostring(body.max_tokens))
        return
    end
    -- LOCAL-FIT-1: a local server's briefing is fitted to its room before anything reads the prompt (the grammar below reads it)
    if A.LocalBackend(be) and tonumber(A.LOCAL.fit) ~= 0 then
        local ctx = tonumber(type(A.LOCAL.seen) == "table" and A.LOCAL.seen.ctx)
        if not ctx and A.LocalIsOllama(be) then ctx = A.OLLAMA_COLD_CTX end
        if ctx and ctx > 0 and type(body.messages) == "table" then
            local reply = (ctx <= 16384) and A.LOCAL_FIT.replySmall or math.floor(ctx / 4)
            if ctx < 8192 then reply = math.min(reply, math.max(512, math.floor(ctx / 4))) end
            if not tonumber(body.max_tokens) or tonumber(body.max_tokens) > reply then body.max_tokens = reply end
            local room = ctx - tonumber(body.max_tokens) - A.LOCAL_FIT.overhead
            local last = body.messages[#body.messages]
            local line = A.LocalLineOf(last and last.content)
            local ok, msgs, rep = pcall(A.LocalFit, body.messages, room, A._lastTrace, line)
            if ok and type(rep) == "table" and rep.before > room then
                body.messages = msgs
                log("FIT: about " .. rep.before .. " -> " .. rep.after .. " tokens (room " .. room .. ", reply " .. body.max_tokens
                    .. ", " .. rep.parts .. " parts known)"
                    .. ((#rep.dropped > 0) and ("; left out " .. table.concat(rep.dropped, ", ")) or "")
                    .. ((#rep.cut > 0) and ("; cut " .. table.concat(rep.cut, ", ")) or "")
                    .. ((rep.turns > 0) and ("; " .. rep.turns .. " older turn(s) left out") or "")
                    .. (rep.verbs and ("; orders offered " .. rep.verbs) or "")
                    .. (rep.focus and ("; room for " .. rep.focus) or "")
                    .. (rep.over and " - STILL OVER: the server may refuse it" or ""))
            elseif not ok then
                log("FIT failed - sent as written: " .. tostring(msgs))
            end
        end
    end
    -- GEMINI #203: Ollama /v1/chat/completions enables thinking by default on Qwen3/Qwen3.5/DeepSeek-R1 unless reasoning_effort is set.
    if A.LocalIsOllama(be) and body.reasoning_effort == nil and not (A._noReasoningEffort and A._noReasoningEffort[be.url]) then
        local th = tostring(A.LOCAL.think or "none"):lower()
        if th == "none" or th == "low" or th == "medium" then
            body.reasoning_effort = th
        end
    end
    if be.provider == "custom" then
        -- YOUR OWN SERVER: a grammar only once the address has answered as a server that takes one; until then JSON mode
        if A.LOCAL.kind == nil and A.LocalProbe then pcall(A.LocalProbe) end
        if not A.LOCAL_GRAMMAR[A.LOCAL.kind] then return end
    elseif not A.LOCAL_GRAMMAR[be.provider] then
        return
    end
    if tonumber(A.LOCAL.strict) == 0 then return end
    local rf = body.response_format
    if type(rf) ~= "table" or rf.type ~= "json_object" then return end
    local m1 = type(body.messages) == "table" and body.messages[1] or nil
    local sys = (type(m1) == "table" and m1.role == "system") and text(m1.content) or ""
    -- LOCAL-FAITH-G: the orders step's draft rides on the player's line (Codex A.OrderStepThen); the reply must decide on it
    local last = type(body.messages) == "table" and body.messages[#body.messages] or nil
    local draft = A.LocalOrderDraft(last and text(last.content) or "")
    local ok, g = pcall(A.LocalGrammar, sys, draft)
    if ok and type(g) == "string" and g ~= "" then
        if draft then log("ORDERS STEP draft: the reply must accept it as drafted or refuse (" .. #draft .. " chars)") end
        body.grammar, body.response_format = g, nil
    else
        log("no grammar for this call - sent in JSON mode: " .. tostring(g))
    end
end

-- conversation replies: the misspellings the local model made, put right only when the right key is absent
local CONV_ALIAS = {
    { "suggestions_topics", "suggestion_topics" }, { "suggestion_topic", "suggestion_topics" }, { "suggested_topics", "suggestion_topics" },
    { "suggestions", "suggestion_topics" }, { "memory_update", "memory_updates" }, { "internal_thought", "internal_thoughts" },
    { "feeling", "felt" },
}
local REPLY_ALIAS = { "response", "dialogue", "say", "answer", "message" }
function A.LocalKeyRepair(r)
    r = text(r)
    if not r:find("^%s*{") then return r end
    for _, p in ipairs(CONV_ALIAS) do
        if not r:find('"' .. p[2] .. '"%s*:') then r = r:gsub('"' .. p[1] .. '"(%s*:)', '"' .. p[2] .. '"%1', 1) end
    end
    if not r:find('"reply"%s*:') then
        for _, k in ipairs(REPLY_ALIAS) do
            local n
            r, n = r:gsub('"' .. k .. '"(%s*:%s*")', '"reply"%1', 1)
            if n > 0 then break end
        end
    end
    if not r:find('"orders"%s*:') then r = r:gsub('"order"(%s*:%s*%[)', '"orders"%1', 1) end
    return r
end

-- pure: where the first JSON value in r closes (string-aware), or nil when it never does
local function closesAt(r)
    local depth, ins, esc = 0, false, false
    for i = 1, #r do
        local c = r:sub(i, i)
        if ins then
            if esc then esc = false elseif c == "\\" then esc = true elseif c == '"' then ins = false end
        elseif c == '"' then ins = true
        elseif c == "{" or c == "[" then depth = depth + 1
        elseif c == "}" or c == "]" then
            depth = depth - 1
            if depth == 0 then return i end
        end
    end
    return nil
end

-- pure: a conversation reply cut off before its object closed (the server stopped mid-string - live SF3 2026-11-16 ended
-- '...holds the flag.\"} ' - or ran out of room) keeps what was SAID: {"reply":"<the words up to where they stop>"}. The rest of
-- that object is lost, never guessed. Anything that closes, or has no reply, is returned as it came.
function A.LocalSalvage(r)
    r = text(r)
    if not r:find("^%s*{") or closesAt(r) then return r end
    local s = r:match('"reply"%s*:%s*"(.*)$')
    if not s then return r end
    local out, esc = {}, false
    for i = 1, #s do
        local c = s:sub(i, i)
        if esc then esc = false; out[#out + 1] = c
        elseif c == "\\" then esc = true; out[#out + 1] = c
        elseif c == '"' then break
        else out[#out + 1] = c end
    end
    local said = table.concat(out):gsub('[\\"}%]%s]+$', "")
    if not said:find("%S") then return r end
    log("a reply cut off before it closed kept its words (" .. #said .. " chars); the rest of it is lost")
    return '{"reply":"' .. said .. '"}'
end

-- the hook in aic_uix.lua sendNow, where the reply is read: on a local server a JSON-mode answer filed as "reasoning" is
-- recovered (only a JSON object in it - thinking is never shown as speech), text before the object (a leaked thought channel, a
-- code fence) is cut, and a conversation reply's misspelt keys are put right. Anything else is returned untouched.
-- 737 (live 736, OpenRouter gpt-oss-120b): a reply that is nearly all blank - '{"final{"' then 5,400 characters of spaces and
-- line breaks - is no answer. Any service: it goes back empty, so the existing empty-reply retry in aic_uix sendNow asks once
-- more within the player's retries setting. Before, the turn read "cut short - nothing was ordered".
function A.LocalDegenerate(r)
    if type(r) ~= "string" or #r < 400 then return false end
    local _, n = r:gsub("%S", "")
    return n * 20 < #r, n
end

-- CLAUDE live 795 (Dev Erris, gpt-oss-120b on OpenRouter, "Inquire about station security"): the model wrapped its whole answer
-- in {"final":"<the real JSON, escaped>"} - its answer channel's name leaking into the content. Nothing found "reply", the raw
-- text reached the plate and it read "cut short". Any service: an object whose ONLY key is one such wrapper, holding a string that
-- is itself a JSON object, is that object. Anything else is left exactly as it came.
A.REPLY_WRAPPERS = { final = true, answer = true, response = true, output = true, result = true }
function A.ReplyUnwrap(r)
    if type(r) ~= "string" or not r:find("^%s*{") then return nil end
    local js = rawget(_G, "json")
    if type(js) ~= "table" or type(js.decode) ~= "function" then return nil end
    local ok, obj = pcall(js.decode, r)
    if not ok or type(obj) ~= "table" then return nil end
    local key, n = nil, 0
    for k in pairs(obj) do n = n + 1; key = k end
    if n ~= 1 or not A.REPLY_WRAPPERS[key] or type(obj[key]) ~= "string" then return nil end
    local inner = obj[key]:match("^%s*(.-)%s*$")
    if not inner:find("^{") then return nil end
    local ok2, o2 = pcall(js.decode, inner)
    if not ok2 or type(o2) ~= "table" then return nil end
    return inner, key
end

function A.LocalReply(be, reply, choice, opts)
    local bad, kept = A.LocalDegenerate(reply)
    if bad then
        log("a reply of " .. #reply .. " characters held only " .. tostring(kept) .. " that were not blank - treated as no answer")
        return ""
    end
    local inner, wrapper = A.ReplyUnwrap(reply)
    if inner then
        log("a reply wrapped in \"" .. tostring(wrapper) .. "\" was unwrapped (" .. #inner .. " chars)")
        reply = inner
    end
    if not A.LocalBackend(be) then return reply end
    local isJson = type(opts) == "table" and opts.response_format ~= nil
    local r = type(reply) == "string" and reply or ""
    if not isJson then
        local rl = r:lower()
        if rl:find("^%s*<think>") then
            local _, ce = rl:find("</think>", 1, true)
            if ce then
                local after = r:sub(ce + 1):match("^%s*(.*)$")
                return (after and after:find("%S")) and after or ""
            end
            log("a plain reply ended inside a thinking block - treated as no answer")
            return ""
        end
        return reply
    end
    if not r:find("%S") and type(choice) == "table" and type(choice.message) == "table" then
        local rc = type(choice.message.reasoning_content) == "string" and choice.message.reasoning_content
            or (type(choice.message.reasoning) == "string" and choice.message.reasoning or nil)
        if rc then
            local rcl = rc:lower()
            local _, rce = rcl:find("</think>", 1, true)
            local src = rce and rc:sub(rce + 1) or rc
            local a, b = src:find("{", 1, true), src:match(".*()}")
            if a and b and b > a then
                r = src:sub(a, b)
                log("a reply the server filed as reasoning was recovered (" .. #r .. " chars)")
            end
        end
    end
    local hadThink = false
    local rl = r:lower()
    if rl:find("^%s*<think>") then
        hadThink = true
        local _, ce = rl:find("</think>", 1, true)
        if ce then
            local after = r:sub(ce + 1):match("^%s*(.*)$")
            if after ~= nil and after:find("%S") then
                r = after
            else
                log("a reply ended inside a thinking block - treated as no answer")
                return ""
            end
        else
            log("a reply ended inside a thinking block - treated as no answer")
            return ""
        end
    end
    if r:find("^%s*<|") or r:find("^%s*```") or (hadThink and not r:find("^%s*{")) then
        local a, b = r:find("{", 1, true), r:match(".*()}")
        if a and b and b > a then r = r:sub(a, b) end
    end
    r = A.LocalSalvage(r)
    if tostring(opts._cat or opts.cat) == "conv" then r = A.LocalKeyRepair(r) end
    if r == "" then return reply end
    return r
end

-- ---------------------------------------------------------------- PROMPT-8K S4, Claude half (contract v3, agreed on the board
-- 2026-11-16). Codex's orchestration (aic_uix.lua A.OrderStepThen) parses the player's line itself and asks for the step only when
-- the whole line is supported orders; it checks the step's answer against its own parse and hands a DRAFT to the usual reply, which
-- keeps the officer's acceptance or refusal, the dice, one dispatch and the receipt. These two functions are the transport side.
-- SETTINGS > OTHER > CONNECTION "How orders are written": AUTO* (a separate step on your own server when it takes a grammar) / IN THE
-- SAME REPLY (as before). Player2 always writes them in the same reply.
-- GEMINI SAYDO-ROOT-1 (Ken B1 BOTH, 2026-11-23): AUTO enables the order reader on Player2 and OpenRouter (JSON mode, no grammar)
-- as well as grammar local servers; IN THE SAME REPLY (0) keeps today's single-reply path on every connection.
if A.LOCAL.ordersStep == nil then A.LOCAL.ordersStep = 1 end   -- 1 AUTO* / 0 IN THE SAME REPLY
A.ORDERSSTEP_BODY = A.ORDERSSTEP_BODY or { max_tokens = 200, temperature = 0.2, timeout = 30 }
A.ORDERSSTEP_CLOUD_BODY = A.ORDERSSTEP_CLOUD_BODY or { max_tokens = 900, temperature = 0.2, timeout = 30, p2_timeout = 8 }
function A.OrdersStepOn(be)
    if type(be) ~= "table" or tonumber(A.LOCAL.ordersStep) == 0 then return false end
    if be.auth == "player2" or be.provider == "player2" or be.provider == "openrouter" then return true end
    if not A.LocalBackend(be) then return false end
    if be.provider == "custom" then return A.LOCAL_GRAMMAR[A.LOCAL.kind] == true end
    return A.LOCAL_GRAMMAR[be.provider] == true
end
-- END GEMINI SAYDO-ROOT-1
-- pure: the label each station is offered under - its engine name, or "name (sector)" where two stations share a name. A name that
-- repeats inside one sector is ambiguous and is never offered. -> list { {name = label, sector} } in the stations' order, and
-- map[label] = the station (Codex's check reads map[step.target].id)
function A.OrdersStepLabels(stations)
    local count = {}
    for _, st in ipairs(stations or {}) do
        local n = tostring(st.name or "")
        if n ~= "" then count[n] = (count[n] or 0) + 1 end
    end
    local map, order = {}, {}
    for _, st in ipairs(stations or {}) do
        local n = tostring(st.name or "")
        if n ~= "" then
            local label = (count[n] > 1) and (n .. " (" .. tostring(st.sector or "?") .. ")") or n
            if map[label] == nil then map[label] = st; order[#order + 1] = label
            else map[label] = false end   -- the same name twice in one sector
        end
    end
    local list, out = {}, {}
    for _, label in ipairs(order) do
        local st = map[label]
        if st then
            out[label] = st
            list[#list + 1] = (label == tostring(st.name)) and { name = label, sector = st.sector } or { name = label }
        end
    end
    return list, out
end
-- the step's request: -> body { messages, grammar|response_format, max_tokens, temperature, timeout }, map - or nil (no step: the usual reply)
function A.OrdersStepBody(be, facts, line)
    if not A.OrdersStepOn(be) or not A.OrdersStepVerbs then return nil end
    facts = type(facts) == "table" and facts or {}
    local isLocal = A.LocalBackend(be)
    local hasAdrift = (not isLocal) and type(facts.adrift) == "table" and #facts.adrift > 0
    local hasOfficers = (not isLocal) and type(facts.officers) == "table" and #facts.officers > 0
    local verbs = A.OrdersStepVerbs(line or "", hasAdrift, hasOfficers)
    local list, map = A.OrdersStepLabels(facts.stations)
    -- GEMINI SAYDO-ROOT-1: cloud connections (Player2 / OpenRouter) use JSON mode + Stage A closed snapshot (no GBNF grammar).
    if not isLocal then
        if not A.CloudOrdersPrompt then return nil end
        local stNames = {}
        for _, s in ipairs(list) do stNames[#stNames + 1] = s.name end
        local selfId = tostring(facts.self or facts.shipid or "")
        if selfId == "" then selfId = tostring(facts.ship or "self") end
        local ships = {}
        if type(facts.ships) == "table" then
            for k, v in pairs(facts.ships) do ships[k] = v end
        end
        if ships[selfId] == nil then ships[selfId] = tostring(facts.ship or selfId) end
        local snapshot = {
            self = selfId,
            sector = tostring(facts.sector or ""),
            ships = ships,
            sectors = facts.sectors or {},
            stations = stNames,
            wares = facts.wares or {},
        }
        if facts.player_ship and facts.player_ship ~= "" then snapshot.player_ship = facts.player_ship end
        if facts.player_sector and facts.player_sector ~= "" then snapshot.player_sector = facts.player_sector end
        if type(facts.hostiles) == "table" and next(facts.hostiles) ~= nil then snapshot.hostiles = facts.hostiles end
        if facts.home_base_assigned ~= nil then snapshot.home_base_assigned = facts.home_base_assigned end
        if facts.myorder and facts.myorder ~= "" then snapshot.current_order = facts.myorder end
        if facts.myorderdest and facts.myorderdest ~= "" then snapshot.current_destination = facts.myorderdest end
        if hasAdrift then
            snapshot.adrift = facts.adrift
            local hasRescue = false
            for _, v in ipairs(verbs) do if v == "rescue" then hasRescue = true; break end end
            if not hasRescue then verbs[#verbs + 1] = "rescue" end
        end
        if hasOfficers then
            snapshot.officers = facts.officers
            if type(facts.answered_consults) == "table" and #facts.answered_consults > 0 then
                snapshot.answered_consults = facts.answered_consults
            end
            snapshot.player_line = tostring(line or "")
        end
        local C = A.ORDERSSTEP_CLOUD_BODY
        local isP2 = be.auth == "player2" or be.provider == "player2"
        local tmo = isP2 and (C.p2_timeout or 8) or C.timeout
        log("ORDERS STEP [cloud/" .. tostring(be.provider) .. "]: " .. #verbs .. " verb(s) (" .. table.concat(verbs, ",") .. "), " .. #stNames .. " station(s), timeout=" .. tostring(tmo) .. "s")
        return {
            messages = A.CloudOrdersPrompt(snapshot, line, verbs),
            response_format = { type = "json_object" },
            max_tokens = C.max_tokens,
            temperature = C.temperature,
            timeout = tmo,
            cloud = true,
            snapshot = snapshot,
            verbs = verbs,
        }, map
    end
    -- END GEMINI SAYDO-ROOT-1
    if not A.OrdersStepPrompt or not A.LocalOrdersGrammar then return nil end
    local f = {}
    for k, v in pairs(facts) do f[k] = v end
    f.stations = list
    local grammar = A.LocalOrdersGrammar(verbs, f)
    if type(grammar) ~= "string" or grammar == "" then return nil end
    local B = A.ORDERSSTEP_BODY
    log("ORDERS STEP: " .. #verbs .. " order(s) offered (" .. table.concat(verbs, ",") .. "), " .. #list .. " station(s)")
    return { messages = A.OrdersStepPrompt(f, line, verbs), grammar = grammar, max_tokens = B.max_tokens, temperature = B.temperature,
             timeout = B.timeout }, map
end

log("aic_local.lua loaded")
