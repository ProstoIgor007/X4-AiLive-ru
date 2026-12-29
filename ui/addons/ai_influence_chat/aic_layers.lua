-- aic_layers.lua - LAYERS-1 (Ken 2026-11-18): a model per layer of the game, with OPENROUTER as the conversation service.
-- "the faction heads could have their own model ... the officers could have their own model ... the execution layer could have its
-- own model ... if you want like everyday talk to just not cost a lot of money, you could use a very cheap model ... the grandiose
-- lore ... could be a different model." Spec: Notion "LAYERS-1 (was ROLES-1)".
--
-- One router at the one send chokepoint: aic_uix.lua sendNow asks ActiveBackend(opts), and ActiveBackend hands the backend to
-- A.LayerRoute(be, opts) (two marked AGENT-WAYS lines). A layer is picked from the call itself - its governor category, a role tag,
-- the speaker - and, with OPENROUTER only, the layer's own model replaces the default. Empty = SAME AS DEFAULT (the CONNECTION
-- model), so nothing changes for a player who picks nothing; Player2 and local servers keep one model (P6 mixes providers).
-- Its own file (new subsystem). Loaded after aic_local.lua.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][LAYERS] " .. tostring(m)) end end

-- the layers, in the order SETTINGS shows them. cats = governor categories routed here; json = its calls ask AiLive's JSON reply;
-- room = tokens its prompt and reply need (conversation briefings measured ~17k, background from A.LLM_CAT.ptok); fast = speed first
A.LAYERS = {
    { key = "talk", label = "TALK", json = true, room = 19000, cats = {},
      help = "Everyday conversation - station managers, traders, other factions' captains, police and civilians." },
    { key = "officers", label = "OFFICERS", json = true, room = 19000, cats = {},
      help = "Your own officers when you talk with them, and the orders they take in those talks." },
    { key = "leaders", label = "LEADERS", json = true, room = 19000, cats = {},
      help = "Faction representatives and heads when you talk with them - diplomacy, leverage and lies with a motive." },
    { key = "orders", label = "ORDERS", json = true, room = 6000, cats = {},
      help = "The orders step: which ship does what, where - the execution layer." },
    { key = "combat", label = "COMBAT", json = true, room = 4000, fast = true, cats = { "fire" },
      help = "Decisions under fire - speed matters most here." },
    { key = "command", label = "COMMAND", json = true, room = 6000, cats = { "plans", "autonomy", "reports" },
      help = "Commanders' plan reviews, officers acting on their own, SITREPs and reports up the chain." },
    { key = "strategy", label = "STRATEGY", json = true, room = 6000, cats = { "councils", "diplomacy" },
      help = "Faction councils, their strategic heads and diplomacy between the factions - the decisions that shape wars." },
    { key = "government", label = "GOVERNMENT", json = true, room = 5000, cats = { "governors" },
      help = "Sector governors, their upkeep and their military requests." },
    { key = "economy", label = "ECONOMY", json = true, room = 4000, cats = { "economy" },
      help = "Business, loans, supply deals and what a war needs." },
    { key = "intelligence", label = "INTELLIGENCE", json = true, room = 4000, cats = { "espionage" },
      help = "Espionage - who spies on whom, and what they do with what they learn." },
    { key = "careers", label = "CAREERS", json = true, room = 3000, cats = { "careers" },
      help = "Promotion boards, exams, schools, appointments and veterans." },
    { key = "story", label = "STORY", json = false, room = 4000, cats = { "news", "voices", "colour" },
      help = "The lore: news editions, rumours and voices, battle colour and the galaxy's dynamic events." },
    { key = "upkeep", label = "UPKEEP", json = true, room = 6000, cats = {},
      help = "Bookkeeping inside a conversation - reading what you meant, memory notes, receipts and phrasing. Short, precise calls." },
}
A.LAYER_BY_KEY, A.LAYER_OF_CAT = {}, {}
for _, L in ipairs(A.LAYERS) do
    A.LAYER_BY_KEY[L.key] = L
    for _, c in ipairs(L.cats) do A.LAYER_OF_CAT[c] = L.key end
end
A.LAYER_MODEL = A.LAYER_MODEL or {}   -- layer key -> OpenRouter model id; "" or nil = SAME AS DEFAULT (persisted by the tune rows)
for _, L in ipairs(A.LAYERS) do if A.LAYER_MODEL[L.key] == nil then A.LAYER_MODEL[L.key] = "" end end
-- P1b: how hard a reasoning model thinks on each layer - "auto" (short calls think briefly, the rest as the model likes) or
-- "low" / "medium" / "high", sent as OpenRouter's reasoning.effort by aic_local.lua WireFormat (persisted by the tune rows)
A.LAYER_EFFORT = A.LAYER_EFFORT or {}
for _, L in ipairs(A.LAYERS) do if A.LAYER_EFFORT[L.key] == nil then A.LAYER_EFFORT[L.key] = "auto" end end
-- P3 (spec G1): the orders step records its backend when it is built and checks it at send; until both read the ORDERS layer the
-- step stays on the default model (a different model would be refused as "orders step no longer available")
A.LAYERS_ORDERS_LIVE = false

-- pure: which layer a call belongs to. opts = the send's options (cat / _cat, role, speaker, _ordersStep)
function A.LayerFor(opts)
    if type(opts) ~= "table" then return nil end
    if opts._ordersStep then return "orders" end
    if type(opts.role) == "string" and A.LAYER_BY_KEY[opts.role] then return opts.role end
    -- LAYERS-1 P2 (contract ACKed 2026-11-18): SendDirectChat passes the speaker's real role and owned flag in the internal
    -- opts.layerSpeaker; opts.speaker stays the add-on header contract (seed, name, serves, rank) and is not read here
    local sp = opts.layerSpeaker
    if type(sp) == "table" then
        local rl = tostring(sp.role or ""):lower()
        if rl == "faction representative" or rl == "head of state" then return "leaders" end
        if sp.owned then return "officers" end
        return "talk"
    end
    local cat = tostring(opts._cat or opts.cat or "")
    if cat == "conv" then return "talk" end
    return A.LAYER_OF_CAT[cat]
end

-- the router: with OPENROUTER, the layer's own model (when chosen) replaces the default; be.layer names the layer either way
function A.LayerRoute(be, opts)
    if type(be) ~= "table" or be.provider ~= "openrouter" then return be end
    local layer = A.LayerFor(opts)
    if not layer then return be end
    if type(opts) == "table" and type(opts.layerSpeaker) == "table" then A._layerSpeakerSeen = true end   -- P2
    be.layer = layer
    if layer == "orders" and not A.LAYERS_ORDERS_LIVE then return be end
    local m = A.LAYER_MODEL[layer]
    if type(m) == "string" and m ~= "" then be.model = m end
    local e = A.LAYER_EFFORT[layer]   -- P1b
    if e == "low" or e == "medium" or e == "high" then be.effort = e end
    return be
end

-- QOL-MODEL-FALLBACK: warnings refer to the configured model and two distinct
-- player turns this session. The next turn still tries the player's selection.
local layerFailures = {}
function A.LayerFallbackModel(be)
    local own = be.layer and A.LAYER_MODEL[be.layer]
    local default = A.CLOUD and A.CLOUD.model
    if be.provider == "openrouter" and type(own) == "string" and own ~= "" and own == be.model
        and type(default) == "string" and default ~= "" and default ~= own then return default end
end

function A.LayerNoteFallback(key, model, turn)
    local entry = layerFailures[key]
    if not entry or entry.model ~= model then
        layerFailures[key] = { model=model, firstTurn=turn }
    elseif entry.firstTurn ~= turn then
        entry.repeated = true
    end
end

function A.LayerFailing(key)
    local entry = layerFailures[key]
    if entry and entry.repeated and A.backendProvider == "openrouter" and entry.model == A.LAYER_MODEL[key]
        and A.CLOUD and entry.model ~= A.CLOUD.model then
        return true, "Two player conversations needed the default after this model returned empty answers."
    end
    return false
end

-- pure: a layer's model as typed - "" (SAME AS DEFAULT) or an OpenRouter model id
function A.LayerModelClean(v)
    if type(v) ~= "string" then return nil end
    v = v:gsub("^%s+", ""):gsub("%s+$", "")
    if v == "" then return "" end
    return A.OpenRouterModelClean and A.OpenRouterModelClean(v) or nil
end
function A.LayerSetModel(key, v)
    if not A.LAYER_BY_KEY[key] then return false end
    local c = A.LayerModelClean(v)
    if c == nil then return false end
    if A.TuneSet then return A.TuneSet("o_layer_" .. key, c) end   -- the tune row persists it
    A.LAYER_MODEL[key] = c
    return true
end
function A.LayersClearAll()
    for _, L in ipairs(A.LAYERS) do A.LayerSetModel(L.key, "") end
    return true
end
-- the model a layer uses right now (its own, or the default's)
function A.LayerModelNow(key)
    local m = A.LAYER_MODEL[key]
    if type(m) == "string" and m ~= "" then return m, true end
    return (A.CLOUD and A.CLOUD.model) or "openai/gpt-oss-120b", false
end

-- what a layer cost in the last hour (aic_local's spend entries carry their layer); runtime only
function A.LayerSpend(key, t)
    t = tonumber(t) or ((GetCurRealTime and tonumber(GetCurRealTime())) or 0)
    local sum, n = 0, 0
    for _, e in ipairs(A.OR_SPEND or {}) do
        if e.layer == key and e.t >= t - 3600 then sum = sum + e.c; n = n + 1 end
    end
    return n, sum
end
-- the SETTINGS row's live line
function A.LayerStatus(key, t)
    local L = A.LAYER_BY_KEY[key]
    if not L then return "" end
    if A.backendProvider ~= "openrouter" then return "Layers choose models only with OPENROUTER." end
    local m, own = A.LayerModelNow(key)
    local n, sum = A.LayerSpend(key, t)
    local s = "Uses " .. m .. (own and "" or " (the default)") .. "."
    if n > 0 then s = s .. string.format(" Last hour: %d %s, $%.4f.", n, (n == 1) and "call" or "calls", sum) end
    if key == "orders" and not A.LAYERS_ORDERS_LIVE then s = s .. " For now the orders step keeps the default model." end
    if (key == "officers" or key == "leaders" or key == "upkeep") and not A._layerSpeakerSeen then
        s = s .. " Until the conversation names its speaker, these calls go to TALK."
    end
    return s
end

-- pure: what is wrong with a model for a layer (the picker's warning tags): {"NO JSON", "TOO SMALL", "SLOW", "RATE LIMITED"}
function A.LayerFitWarnings(key, m)
    local L, w = A.LAYER_BY_KEY[key], {}
    if not L or type(m) ~= "table" then return w end
    if L.json and not m.json then w[#w + 1] = "NO JSON" end
    if (tonumber(m.ctx) or 0) > 0 and (tonumber(m.ctx) or 0) < L.room then w[#w + 1] = "TOO SMALL" end
    -- 751 (live 750: our COMBAT pick, measured 0.7 s, was flagged SLOW because it CAN think): a measured result decides -
    -- SLOW when tested slower than 5 s on this layer, else (untested) when the model thinks first
    if L.fast then
        local r = A.LayerTest and A.LayerTest(key, m.id)
        local secs = r and tonumber(r.secs)
        if (secs and secs > 5) or (not secs and m.think) then w[#w + 1] = "SLOW" end
    end
    if m.tier == "free" and L.key ~= "talk" then w[#w + 1] = "RATE LIMITED" end
    return w
end

-- CLAUDE MODEL-PICK-1 (Ken 2026-11-18: "figure out what models are best for each task and explain when the user is searching for
-- models to pick, with the same sorting capabilities"). What each layer needs, shown when PICK FOR names it.
A.LAYER_NEEDS = {
    talk = "Stays in character through a long briefing (about 17,000 tokens) and keeps the reply format. The player waits on every reply, so speed counts.",
    officers = "Turns what you say into the right order for the right ship, and refuses honestly when it cannot. Accuracy first, then speed.",
    leaders = "Diplomacy over a long briefing: character, leverage and lies with a motive. A stronger model shows here.",
    orders = "One exact order in a strict format from a short prompt. A small, fast model that follows instructions.",
    combat = "Short decisions under fire. Speed first - avoid models that think before answering.",
    command = "Plan reviews, officers acting alone and reports up the chain: mid-size prompts in a strict format, often. Reliable and cheap beats clever.",
    strategy = "Faction councils pick one of the moves offered from a long list, in strict format. Few calls with big consequences - worth a smarter model.",
    government = "Governors' decisions in a strict format on a steady clock. Reliable and cheap.",
    economy = "Business and supply decisions: short structured answers with exact numbers.",
    intelligence = "Picks one offered operation and one of its orders, in strict format. It must never invent an option.",
    careers = "Boards, exams and appointments: short structured verdicts. The cheapest reliable model is fine.",
    story = "News, chronicles and voices: the writing matters most, and every name and number must stay exact.",
    upkeep = "Short, precise bookkeeping inside a conversation (what you meant, memory notes). A fast, cheap model that never pads.",
}
-- What our tests found, per layer. A test is a real request captured in game (/raw capture) and sent again through the mod's own
-- network library to each model; it passes when the reply clears the checks the layer's reader applies (the right order for the
-- right ship, a move that was offered, the reply format). per100 = what 100 such calls cost in $, secs = median reply time.
-- Filled only from real runs (scratch/claude/bench); a model with no row here is simply untested, not bad.
A.LAYER_TESTS = {
    intelligence = { date = "2026-11-18", what = "2 captured spy councils (a realm at war deciding whether to place an agent), twice each",
        pick = "google/gemini-2.5-flash-lite", why = "every model chose sensibly; this one is the fastest and cheapest",
        models = {
            ["mistralai/mistral-small-3.2-24b-instruct"] = { ok = 2, n = 2, per100 = 0.011, secs = 0.9, v = "CHEAPER ALT" },
            ["openai/gpt-oss-20b"] = { ok = 2, n = 2, per100 = 0.013, secs = 22.4, v = "OK" },
            ["google/gemini-2.5-flash-lite"] = { ok = 2, n = 2, per100 = 0.014, secs = 0.5, v = "PICK" },
            ["deepseek/deepseek-v4-flash"] = { ok = 2, n = 2, per100 = 0.014, secs = 1.2, v = "GOOD" },
            ["openai/gpt-6-luna"] = { ok = 2, n = 2, per100 = 0.018, secs = 2.5, v = "GOOD" },
            ["minimax/minimax-m3.1-flash"] = { ok = 2, n = 2, per100 = 0.023, secs = 0.8, v = "OK" },
            ["openai/gpt-oss-120b"] = { ok = 2, n = 2, per100 = 0.023, secs = 1.8, v = "OK" },
            ["anthropic/claude-haiku-5.5"] = { ok = 2, n = 2, per100 = 0.047, secs = 2.9, v = "GOOD" },
            ["deepseek/deepseek-chat-v3.1"] = { ok = 2, n = 2, per100 = 0.053, secs = 1.1, v = "OK" },
            ["qwen/qwen3.7-plus"] = { ok = 2, n = 2, per100 = 0.217, secs = 19.2, v = "AVOID" },
            ["qwen/qwen3.5-flash-02-23"] = { ok = 1, n = 2, per100 = 0.010, secs = 0.8, v = "AVOID" },
    } },
    leaders = { date = "2026-11-18", what = "a captured faction-representative talk, twice",
        pick = "openai/gpt-6-luna", why = "in character and within the reply length; Claude Haiku plays the part best but talks past the length the game asks for",
        models = {
            ["openai/gpt-oss-20b"] = { ok = 2, n = 2, per100 = 0.009, secs = 2.1, v = "OK" },
            ["google/gemini-2.5-flash-lite"] = { ok = 2, n = 2, per100 = 0.032, secs = 0.8, v = "OK" },
            ["deepseek/deepseek-v4-flash"] = { ok = 2, n = 2, per100 = 0.039, secs = 1.1, v = "OK" },
            ["openai/gpt-6-luna"] = { ok = 2, n = 2, per100 = 0.041, secs = 2.6, v = "PICK" },
            ["minimax/minimax-m3.1-flash"] = { ok = 2, n = 2, per100 = 0.042, secs = 4.0, v = "GOOD" },
            ["mistralai/mistral-small-3.2-24b-instruct"] = { ok = 2, n = 2, per100 = 0.055, secs = 8.7, v = "OK" },
            ["openai/gpt-oss-120b"] = { ok = 2, n = 2, per100 = 0.081, secs = 8.9, v = "GOOD" },
            ["deepseek/deepseek-chat-v3.1"] = { ok = 2, n = 2, per100 = 0.238, secs = 1.6, v = "OK" },
            ["qwen/qwen3.7-plus"] = { ok = 2, n = 2, per100 = 0.356, secs = 28.1, v = "AVOID" },
            ["qwen/qwen3.5-flash-02-23"] = { ok = 0, n = 2, per100 = 0.015, secs = 2.5, v = "AVOID" },
            ["anthropic/claude-haiku-5.5"] = { ok = 0, n = 2, per100 = 0.084, secs = 2.2, v = "OK" },
    } },
    officers = { date = "2026-11-18", what = "3 captured officer talks (a patrol, a recon, a sweep by a named ship), twice each",
        pick = "minimax/minimax-m3.1-flash", why = "every order right for the right ship, in under 2 seconds; AiLive's own gpt-oss-120b got 3 of 6",
        models = {
            ["minimax/minimax-m3.1-flash"] = { ok = 6, n = 6, per100 = 0.133, secs = 1.4, v = "PICK" },
            ["deepseek/deepseek-chat-v3.1"] = { ok = 6, n = 6, per100 = 0.479, secs = 1.9, v = "GOOD" },
            ["deepseek/deepseek-v4-flash"] = { ok = 5, n = 6, per100 = 0.106, secs = 2.6, v = "CHEAPER ALT" },
            ["anthropic/claude-haiku-5.5"] = { ok = 5, n = 6, per100 = 0.336, secs = 2.5, v = "OK" },
            ["qwen/qwen3.7-plus"] = { ok = 5, n = 6, per100 = 0.545, secs = 19.1, v = "AVOID" },
            ["openai/gpt-6-luna"] = { ok = 4, n = 6, per100 = 0.113, secs = 2.9, v = "OK" },
            ["mistralai/mistral-small-3.2-24b-instruct"] = { ok = 4, n = 6, per100 = 0.162, secs = 8.0, v = "OK" },
            ["openai/gpt-oss-20b"] = { ok = 3, n = 6, per100 = 0.028, secs = 5.7, v = "AVOID" },
            ["google/gemini-2.5-flash-lite"] = { ok = 3, n = 6, per100 = 0.090, secs = 0.9, v = "AVOID" },
            ["openai/gpt-oss-120b"] = { ok = 3, n = 6, per100 = 0.146, secs = 2.9, v = "AVOID" },
            ["qwen/qwen3.5-flash-02-23"] = { ok = 1, n = 6, per100 = 0.116, secs = 3.0, v = "AVOID" },
    } },
    story = { date = "2026-11-18", what = "4 captured story calls (two battle chronicles, a shortage bulletin, a newscast), twice each; numbers in a chronicle must be the engine's",
        pick = "anthropic/claude-haiku-5.5", why = "accurate and the best writing; gpt-6-luna is accurate and cheaper. Mistral Small and DeepSeek Chat V3.1 invented battle outcomes when we read them",
        models = {
            ["openai/gpt-oss-20b"] = { ok = 8, n = 8, per100 = 0.009, secs = 14.1, v = "OK" },
            ["openai/gpt-6-luna"] = { ok = 8, n = 8, per100 = 0.029, secs = 3.6, v = "CHEAPER ALT" },
            ["openai/gpt-oss-120b"] = { ok = 8, n = 8, per100 = 0.033, secs = 2.4, v = "OK" },
            ["anthropic/claude-haiku-5.5"] = { ok = 8, n = 8, per100 = 0.044, secs = 2.9, v = "PICK" },
            ["qwen/qwen3.7-plus"] = { ok = 8, n = 8, per100 = 0.393, secs = 32.5, v = "AVOID" },
            ["mistralai/mistral-small-3.2-24b-instruct"] = { ok = 6, n = 8, per100 = 0.008, secs = 3.1, v = "AVOID" },
            ["google/gemini-2.5-flash-lite"] = { ok = 6, n = 8, per100 = 0.010, secs = 0.7, v = "OK" },
            ["deepseek/deepseek-v4-flash"] = { ok = 6, n = 8, per100 = 0.029, secs = 4.5, v = "OK" },
            ["deepseek/deepseek-chat-v3.1"] = { ok = 6, n = 8, per100 = 0.033, secs = 1.1, v = "AVOID" },
            ["minimax/minimax-m3.1-flash"] = { ok = 6, n = 8, per100 = 0.144, secs = 5.3, v = "AVOID" },
            ["qwen/qwen3.5-flash-02-23"] = { ok = 0, n = 8, per100 = 0.133, secs = 22.4, v = "AVOID" },
    } },
    strategy = { date = "2026-11-18", what = "a captured faction council (18 moves offered), twice",
        pick = "openai/gpt-6-luna", why = "picks a move the facts support (a sanction for an unmet demand); smaller models mostly hold",
        models = {
            ["openai/gpt-oss-20b"] = { ok = 2, n = 2, per100 = 0.024, secs = 21.6, v = "OK" },
            ["openai/gpt-oss-120b"] = { ok = 2, n = 2, per100 = 0.027, secs = 8.1, v = "OK" },
            ["google/gemini-2.5-flash-lite"] = { ok = 2, n = 2, per100 = 0.032, secs = 1.2, v = "OK" },
            ["mistralai/mistral-small-3.2-24b-instruct"] = { ok = 2, n = 2, per100 = 0.034, secs = 2.7, v = "OK" },
            ["openai/gpt-6-luna"] = { ok = 2, n = 2, per100 = 0.064, secs = 7.6, v = "PICK" },
            ["minimax/minimax-m3.1-flash"] = { ok = 2, n = 2, per100 = 0.075, secs = 6.5, v = "GOOD" },
            ["anthropic/claude-haiku-5.5"] = { ok = 2, n = 2, per100 = 0.096, secs = 3.8, v = "OK" },
            ["deepseek/deepseek-v4-flash"] = { ok = 2, n = 2, per100 = 0.109, secs = 12.7, v = "OK" },
            ["deepseek/deepseek-chat-v3.1"] = { ok = 2, n = 2, per100 = 0.174, secs = 2.9, v = "OK" },
            ["qwen/qwen3.7-plus"] = { ok = 2, n = 2, per100 = 0.444, secs = 38.2, v = "AVOID" },
            ["qwen/qwen3.5-flash-02-23"] = { ok = 0, n = 2, per100 = 0.013, secs = 2.1, v = "AVOID" },
    } },
    talk = { date = "2026-11-18", what = "2 captured station-manager negotiations, twice each",
        pick = "minimax/minimax-m3.1-flash", why = "fast, cheap and in character; Claude Haiku remembers your history best but costs twice as much",
        models = {
            ["openai/gpt-oss-120b"] = { ok = 4, n = 4, per100 = 0.029, secs = 5.6, v = "CHEAPER ALT" },
            ["openai/gpt-oss-20b"] = { ok = 4, n = 4, per100 = 0.054, secs = 1.8, v = "OK" },
            ["minimax/minimax-m3.1-flash"] = { ok = 4, n = 4, per100 = 0.056, secs = 1.3, v = "PICK" },
            ["mistralai/mistral-small-3.2-24b-instruct"] = { ok = 4, n = 4, per100 = 0.060, secs = 6.3, v = "OK" },
            ["openai/gpt-6-luna"] = { ok = 4, n = 4, per100 = 0.093, secs = 10.9, v = "OK" },
            ["anthropic/claude-haiku-5.5"] = { ok = 4, n = 4, per100 = 0.122, secs = 4.8, v = "GOOD" },
            ["deepseek/deepseek-chat-v3.1"] = { ok = 4, n = 4, per100 = 0.190, secs = 1.6, v = "OK" },
            ["qwen/qwen3.7-plus"] = { ok = 4, n = 4, per100 = 0.405, secs = 28.6, v = "AVOID" },
            ["deepseek/deepseek-v4-flash"] = { ok = 3, n = 4, per100 = 0.108, secs = 8.4, v = "OK" },
            ["google/gemini-2.5-flash-lite"] = { ok = 2, n = 4, per100 = 0.020, secs = 0.9, v = "AVOID" },
            ["qwen/qwen3.5-flash-02-23"] = { ok = 0, n = 4, per100 = 0.024, secs = 1.2, v = "AVOID" },
    } },
    command = { date = "2026-11-18", what = "5 captured command calls (two plan reviews, a report up the chain, two AI warships acting alone), twice each; reports must not invent an all-clear",
        pick = "anthropic/claude-haiku-5.5", why = "every check passed in 3.4 s: honest reports (it would not call a finished hold an all-clear), no orders re-issued when nothing changed, the right ship attacked",
        models = {
            ["openai/gpt-6-luna"] = { ok = 10, n = 10, per100 = 0.093, secs = 8.6, v = "GOOD" },
            ["anthropic/claude-haiku-5.5"] = { ok = 10, n = 10, per100 = 0.106, secs = 3.4, v = "PICK" },
            ["qwen/qwen3.7-plus"] = { ok = 10, n = 10, per100 = 0.385, secs = 29.4, v = "AVOID" },
            ["openai/gpt-oss-120b"] = { ok = 9, n = 10, per100 = 0.040, secs = 4.7, v = "CHEAPER ALT" },
            ["google/gemini-2.5-flash-lite"] = { ok = 8, n = 10, per100 = 0.033, secs = 0.7, v = "AVOID" },
            ["deepseek/deepseek-chat-v3.1"] = { ok = 8, n = 10, per100 = 0.156, secs = 1.8, v = "AVOID" },
            ["openai/gpt-oss-20b"] = { ok = 7, n = 10, per100 = 0.019, secs = 11.7, v = "AVOID" },
            ["mistralai/mistral-small-3.2-24b-instruct"] = { ok = 7, n = 10, per100 = 0.039, secs = 1.9, v = "AVOID" },
            ["minimax/minimax-m3.1-flash"] = { ok = 7, n = 10, per100 = 0.160, secs = 1.5, v = "AVOID" },
            ["deepseek/deepseek-v4-flash"] = { ok = 6, n = 10, per100 = 0.040, secs = 2.6, v = "AVOID" },
            ["qwen/qwen3.5-flash-02-23"] = { ok = 1, n = 10, per100 = 0.040, secs = 1.0, v = "AVOID" },
    } },
    economy = { date = "2026-11-18", what = "5 captured warship-trade calls (asking for ships, answering, buying), twice each",
        pick = "openai/gpt-6-luna", why = "sells at the hull value instead of giving warships away and judges a price fairly; every model is cheap here",
        models = {
            ["openai/gpt-oss-20b"] = { ok = 10, n = 10, per100 = 0.002, secs = 1.9, v = "OK" },
            ["mistralai/mistral-small-3.2-24b-instruct"] = { ok = 10, n = 10, per100 = 0.004, secs = 0.9, v = "OK" },
            ["openai/gpt-oss-120b"] = { ok = 10, n = 10, per100 = 0.005, secs = 0.8, v = "CHEAPER ALT" },
            ["openai/gpt-6-luna"] = { ok = 10, n = 10, per100 = 0.009, secs = 1.7, v = "PICK" },
            ["minimax/minimax-m3.1-flash"] = { ok = 10, n = 10, per100 = 0.010, secs = 0.7, v = "GOOD" },
            ["anthropic/claude-haiku-5.5"] = { ok = 10, n = 10, per100 = 0.011, secs = 0.8, v = "GOOD" },
            ["deepseek/deepseek-chat-v3.1"] = { ok = 10, n = 10, per100 = 0.139, secs = 8.6, v = "AVOID" },
            ["deepseek/deepseek-v4-flash"] = { ok = 9, n = 10, per100 = 0.008, secs = 2.8, v = "OK" },
            ["qwen/qwen3.7-plus"] = { ok = 9, n = 10, per100 = 0.152, secs = 17.9, v = "AVOID" },
            ["google/gemini-2.5-flash-lite"] = { ok = 8, n = 10, per100 = 0.016, secs = 1.3, v = "AVOID" },
            ["qwen/qwen3.5-flash-02-23"] = { ok = 0, n = 10, per100 = 0.003, secs = 0.6, v = "AVOID" },
    } },
    upkeep = { date = "2026-11-18", what = "10 intent-reader lines on the real reader prompt from the game (an order, a story order, gift, bribe, deal, threat, claim, recruiting, persuasion, a price question), twice each",
        pick = "google/gemini-2.5-flash-lite", why = "every line read right in half a second for almost nothing; the reader runs on every turn, so fast and cheap matter here",
        models = {
            ["google/gemini-2.5-flash-lite"] = { ok = 20, n = 20, per100 = 0.007, secs = 0.5, v = "PICK" },
            ["openai/gpt-6-luna"] = { ok = 20, n = 20, per100 = 0.009, secs = 2.1, v = "GOOD" },
            ["anthropic/claude-haiku-5.5"] = { ok = 20, n = 20, per100 = 0.013, secs = 0.8, v = "GOOD" },
            ["deepseek/deepseek-chat-v3.1"] = { ok = 20, n = 20, per100 = 0.018, secs = 0.8, v = "GOOD" },
            ["openai/gpt-oss-20b"] = { ok = 19, n = 20, per100 = 0.004, secs = 3.5, v = "CHEAPER ALT" },
            ["mistralai/mistral-small-3.2-24b-instruct"] = { ok = 18, n = 20, per100 = 0.007, secs = 1.1, v = "OK" },
            ["minimax/minimax-m3.1-flash"] = { ok = 18, n = 20, per100 = 0.009, secs = 0.6, v = "OK" },
            ["openai/gpt-oss-120b"] = { ok = 18, n = 20, per100 = 0.013, secs = 2.0, v = "OK" },
            ["qwen/qwen3.7-plus"] = { ok = 18, n = 20, per100 = 0.182, secs = 17.1, v = "AVOID" },
            ["deepseek/deepseek-v4-flash"] = { ok = 17, n = 20, per100 = 0.004, secs = 1.6, v = "OK" },
            ["qwen/qwen3.5-flash-02-23"] = { ok = 0, n = 20, per100 = 0.004, secs = 0.7, v = "AVOID" },
    } },
    combat = { date = "2026-11-18", what = "2 captured fight decisions (a flotilla in contact, an admiral away from the fight), three runs each",
        pick = "google/gemini-2.5-flash-lite", why = "a legal choice every time in 0.7 s with the same call each run; under fire speed is the point",
        models = {
            ["openai/gpt-oss-20b"] = { ok = 6, n = 6, per100 = 0.010, secs = 7.8, v = "AVOID" },
            ["google/gemini-2.5-flash-lite"] = { ok = 6, n = 6, per100 = 0.021, secs = 0.7, v = "PICK" },
            ["deepseek/deepseek-v4-flash"] = { ok = 6, n = 6, per100 = 0.023, secs = 3.2, v = "OK" },
            ["mistralai/mistral-small-3.2-24b-instruct"] = { ok = 6, n = 6, per100 = 0.024, secs = 2.0, v = "OK" },
            ["openai/gpt-oss-120b"] = { ok = 6, n = 6, per100 = 0.028, secs = 2.1, v = "GOOD" },
            ["openai/gpt-6-luna"] = { ok = 6, n = 6, per100 = 0.029, secs = 3.3, v = "GOOD" },
            ["minimax/minimax-m3.1-flash"] = { ok = 6, n = 6, per100 = 0.058, secs = 2.3, v = "OK" },
            ["anthropic/claude-haiku-5.5"] = { ok = 6, n = 6, per100 = 0.070, secs = 3.2, v = "GOOD" },
            ["deepseek/deepseek-chat-v3.1"] = { ok = 6, n = 6, per100 = 0.087, secs = 1.3, v = "GOOD" },
            ["qwen/qwen3.7-plus"] = { ok = 6, n = 6, per100 = 0.287, secs = 21.8, v = "AVOID" },
            ["qwen/qwen3.5-flash-02-23"] = { ok = 2, n = 6, per100 = 0.016, secs = 1.3, v = "AVOID" },
    } },
    careers = { date = "2026-11-18", what = "1 captured promotion-board choice (post a commander to the front for a decoration, or wait), three runs each - thin evidence",
        pick = "openai/gpt-oss-120b", why = "AiLive default: a sound choice every run in 0.6 s for almost nothing; nothing to change here",
        models = {
            ["openai/gpt-oss-20b"] = { ok = 3, n = 3, per100 = 0.001, secs = 1.4, v = "CHEAPER ALT" },
            ["mistralai/mistral-small-3.2-24b-instruct"] = { ok = 3, n = 3, per100 = 0.004, secs = 0.8, v = "GOOD" },
            ["deepseek/deepseek-v4-flash"] = { ok = 3, n = 3, per100 = 0.005, secs = 3.2, v = "OK" },
            ["openai/gpt-oss-120b"] = { ok = 3, n = 3, per100 = 0.007, secs = 0.6, v = "PICK" },
            ["openai/gpt-6-luna"] = { ok = 3, n = 3, per100 = 0.010, secs = 1.6, v = "GOOD" },
            ["minimax/minimax-m3.1-flash"] = { ok = 3, n = 3, per100 = 0.012, secs = 0.7, v = "GOOD" },
            ["anthropic/claude-haiku-5.5"] = { ok = 3, n = 3, per100 = 0.019, secs = 2.3, v = "GOOD" },
            ["google/gemini-2.5-flash-lite"] = { ok = 3, n = 3, per100 = 0.020, secs = 1.4, v = "OK" },
            ["deepseek/deepseek-chat-v3.1"] = { ok = 3, n = 3, per100 = 0.114, secs = 8.6, v = "AVOID" },
            ["qwen/qwen3.7-plus"] = { ok = 2, n = 3, per100 = 0.211, secs = 23.9, v = "AVOID" },
            ["qwen/qwen3.5-flash-02-23"] = { ok = 0, n = 3, per100 = 0.005, secs = 2.9, v = "AVOID" },
    } },
    government = { date = "2026-11-18", what = "1 captured governor station review (a player-appointed governor, three stations short of cargo drones), three runs each - thin evidence",
        pick = "openai/gpt-oss-120b", why = "AiLive default: reads every station right in 1.9 s for almost nothing; Haiku, MiniMax and Luna are as accurate with more voice",
        models = {
            ["openai/gpt-oss-20b"] = { ok = 3, n = 3, per100 = 0.007, secs = 3.5, v = "OK" },
            ["mistralai/mistral-small-3.2-24b-instruct"] = { ok = 3, n = 3, per100 = 0.012, secs = 1.6, v = "GOOD" },
            ["openai/gpt-oss-120b"] = { ok = 3, n = 3, per100 = 0.013, secs = 1.9, v = "PICK" },
            ["google/gemini-2.5-flash-lite"] = { ok = 3, n = 3, per100 = 0.015, secs = 0.8, v = "OK" },
            ["openai/gpt-6-luna"] = { ok = 3, n = 3, per100 = 0.016, secs = 3.0, v = "GOOD" },
            ["minimax/minimax-m3.1-flash"] = { ok = 3, n = 3, per100 = 0.030, secs = 1.4, v = "GOOD" },
            ["anthropic/claude-haiku-5.5"] = { ok = 3, n = 3, per100 = 0.034, secs = 1.8, v = "GOOD" },
            ["deepseek/deepseek-chat-v3.1"] = { ok = 3, n = 3, per100 = 0.043, secs = 0.9, v = "OK" },
            ["deepseek/deepseek-v4-flash"] = { ok = 2, n = 3, per100 = 0.015, secs = 1.9, v = "AVOID" },
            ["qwen/qwen3.7-plus"] = { ok = 3, n = 3, per100 = 0.220, secs = 23.0, v = "AVOID" },
            ["qwen/qwen3.5-flash-02-23"] = { ok = 0, n = 3, per100 = 0.005, secs = 0.7, v = "AVOID" },
    } },
}
-- pure: one model's result on one layer, or with key "default" its total over every tested layer -> { ok, n, per100, secs } or nil
function A.LayerTest(key, id)
    if type(id) ~= "string" then return nil end
    if key ~= "default" then
        local T = A.LAYER_TESTS[key]
        return T and T.models and T.models[id] or nil
    end
    local ok, n, cost, secs, k, picks = 0, 0, 0, 0, 0, 0
    for _, L in ipairs(A.LAYERS) do
        local r = A.LayerTest(L.key, id)
        if r then
            ok, n, cost, secs, k = ok + r.ok, n + r.n, cost + (r.per100 or 0), secs + (r.secs or 0), k + 1
            if r.v == "PICK" then picks = picks + 1 end
        end
    end
    if n == 0 then return nil end
    return { ok = ok, n = n, per100 = cost / k, secs = secs / k, picks = picks }
end
-- 746 (live 745: DEFAULT ranked qwen3.7-plus first on raw passes - 28 s a reply and the dearest, our AVOID): the ranking puts our
-- verdict from reading the replies first (the Notion model ledger), then the share that passed. DEFAULT = the average over layers.
A.LAYER_VERDICT_W = { PICK = 5, GOOD = 4, ["CHEAPER ALT"] = 3, OK = 2, AVOID = 0 }
function A.LayerTestRank(key, id)
    if key ~= "default" then
        local r = A.LayerTest(key, id)
        if not r or r.n == 0 then return nil end
        local w = r.v and A.LAYER_VERDICT_W[r.v]
        return (w and w * 2 or 0) + r.ok / r.n
    end
    local sum, k = 0, 0
    for _, L in ipairs(A.LAYERS) do
        local x = A.LayerTestRank(L.key, id)
        if x then sum, k = sum + x, k + 1 end
    end
    return (k > 0) and (sum / k) or nil
end
-- pure: the row's short result, e.g. "TESTED 6/6 1.4s $0.13 PICK" - passed/tried, usual reply time, what 100 such calls cost,
-- and our verdict for the layer (DEFAULT: "PICK x2" = picked for two layers); "" when untested
function A.LayerTestText(key, id)
    local r = A.LayerTest(key, id)
    if not r then return "" end
    local c = tonumber(r.per100) or 0
    local s = string.format("TESTED %d/%d %.1fs %s", r.ok, r.n, r.secs or 0, (c < 0.01) and "<$0.01" or string.format("$%.2f", c))
    if key ~= "default" and type(r.v) == "string" then s = s .. " " .. r.v end
    if key == "default" and (r.picks or 0) > 0 then s = s .. " PICK x" .. r.picks end
    return s
end
-- pure: the best tested models for a layer, best rank first (our verdict, then the share passed), then cheapest
-- -> { {id=, ok=, n=, per100=}, ... } (at most max)
function A.LayerBestTested(key, max)
    local out, seen = {}, {}
    local function add(id)
        if seen[id] then return end
        seen[id] = true
        local r = A.LayerTest(key, id)
        if r and r.n > 0 then out[#out + 1] = { id = id, ok = r.ok, n = r.n, per100 = r.per100 or 0, rank = A.LayerTestRank(key, id) or 0 } end
    end
    for k, T in pairs(A.LAYER_TESTS) do
        if (key == "default" or k == key) and type(T.models) == "table" then for id in pairs(T.models) do add(id) end end
    end
    table.sort(out, function(a, b)
        local ra, rb = a.rank, b.rank
        if ra ~= rb then return ra > rb end
        if a.per100 ~= b.per100 then return a.per100 < b.per100 end
        return a.id < b.id
    end)
    while #out > (max or 3) do out[#out] = nil end
    return out
end
-- the picker's line under PICK FOR: what the layer needs, and the best tested models for it
function A.LayerPickNote(key)
    local s = (key ~= "default") and (A.LAYER_NEEDS[key] or "") or ""
    local T = A.LAYER_TESTS[key]
    if T and type(T.pick) == "string" then   -- our judgement after reading the replies, kept apart from the measured score
        s = s .. ((s ~= "") and " " or "") .. "Our pick: " .. T.pick .. ((type(T.why) == "string") and (" - " .. T.why) or "") .. "."
    end
    local best = A.LayerBestTested(key, 3)
    if #best > 0 then
        local parts = {}
        for _, b in ipairs(best) do parts[#parts + 1] = string.format("%s (%d/%d)", b.id, b.ok, b.n) end
        s = s .. ((s ~= "") and " " or "") .. "Best tested" .. ((key == "default") and " overall" or "") .. ": " .. table.concat(parts, ", ") .. "."
    elseif key ~= "default" then
        s = s .. " No model has been tested on this layer yet."
    end
    return s
end
-- a model with any layer test carries the TESTED tag in the picker (A.OR_TESTED, read by OpenRouterParseModels)
for _, T in pairs(A.LAYER_TESTS) do
    if type(T.models) == "table" then for id in pairs(T.models) do if A.OR_TESTED then A.OR_TESTED[id] = true end end end
end
-- END CLAUDE MODEL-PICK-1

log("aic_layers.lua loaded - " .. #A.LAYERS .. " layers")
