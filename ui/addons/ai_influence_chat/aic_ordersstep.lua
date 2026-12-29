-- aic_ordersstep.lua - PROMPT-8K S4 (Claude half): THE ORDERS STEP. Ken 2026-11-16: "emphasis on quality of output and accuracy of
-- order execution". Measured on Qwen3.5-4B (scratch/claude/local3/ordersstep.py): a small dedicated call - the officer's ships and
-- places, ONLY the verbs the player's words point to, three examples, and a grammar with one rule per verb - wrote 45/45 orders and
-- 18/18 "no order" lines (held-out phrasings 26/28 and 12/12), against 8/15 and 5/6 inside today's 10,650-token briefing.
-- This file is pure: the verb router, the step's prompt and its GBNF grammar. The orchestration (call the step on an order turn,
-- validate and issue through the existing path, tell the reply what was ordered) is Codex's, in SendDirectChat (contract PROMPT-8K
-- v3 on the Agent Board). Nothing calls this file until that lands. Spec: Notion PROMPT-8K "S4 experiment". Gate: ordersstepgate.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][ORDERSSTEP] " .. tostring(m)) end end

A.ORDERSSTEP = A.ORDERSSTEP or {}

-- the verbs the step offers: one line of meaning each, the words that point to it, and the fields its grammar rule REQUIRES or ALLOWS
-- (measured: a goto that could carry a station picked one; buy without ware/count repeated itself five times)
A.ORDERSSTEP_VERBS = A.ORDERSSTEP_VERBS or {
    { verb = "patrol", say = 'patrol a sector (optional "until": minutes)', words = { "patrol", "police", "guard", "watch over", "keep watch" },
      allow = { "sector", "until" } },
    { verb = "dock", say = 'dock at a station ("target")', words = { "dock", "land at", "berth", "park" }, need = { "target" } },
    { verb = "hold", say = "hold position where you are", words = { "hold", "stay", "remain", "wait here", "stand by", "stay put" } },
    { verb = "goto_sector", say = 'fly to a sector ("sector")', words = { "go to", "take us", "fly to", "move to", "head to", "jump to",
      "set course", "get us over", "go over" }, need = { "sector" } },
    { verb = "explore", say = 'explore a sector ("sector") and report what is there', words = { "explore", "scout", "survey", "recon" },
      need = { "sector" } },
    { verb = "attack", say = "attack hostiles in a sector or a named target", words = { "attack", "engage", "destroy", "kill", "strike" },
      allow = { "sector" } },
    { verb = "withdraw", say = "withdraw from danger now", words = { "withdraw", "retreat", "get us out", "pull back", "fall back", "bug out" } },
    { verb = "buy", say = 'buy a ware at a station ("target", "ware", "count")', words = { "buy", "purchase", "pick up" },
      need = { "target", "ware", "count" } },
    { verb = "mine", say = 'mine resources in a sector ("sector")', words = { "mine", "mining", "ore", "drill" }, allow = { "sector" } },
    { verb = "autotrade", say = "trade on your own for profit", words = { "trade on your own", "make us some money", "make money", "autotrade",
      "trade for a while" } },
    { verb = "follow", say = "follow the commander", words = { "follow me", "follow", "escort me", "stick with me" } },
    { verb = "return", say = "return to your home base", words = { "return to base", "return to", "go home", "return home", "back to base" } },
}
-- Cloud-only adrift rescue verb: gated by allowRescue in OrdersStepVerbs (never offered in LocalOrdersGrammar).
local RESCUE_VERB = { verb = "rescue", say = 'rescue an adrift pilot or space suit ("target")',
    words = { "rescue", "recover", "retrieve" }, need = { "target" }, allow = { "sector" } }
-- Cloud-only chain message/consult verb: gated by allowMessage in OrdersStepVerbs (never offered in LocalOrdersGrammar).
local MESSAGE_VERB = { verb = "message", say = 'send a comms question or courier message to a known officer in the chain ("to", "text")',
    words = { "ask", "consult", "check with", "refer", "relay", "forward", "message", "tell", "by comms", "over comms", "by radio" },
    need = { "to", "text" } }

local function lower(s) return string.lower(tostring(s or "")) end
local REASK_PHRASES = {
    "that was earlier", "that was before", "since earlier", "since then",
    "once more", "one more time", "another check", "fresh answer", "fresh advice",
    "updated advice", "new advice", "has changed", "have changed", "might have changed",
    "may have changed", "still stands",
}
function A.CloudIsReask(line)
    local l = lower(line):gsub("%s+", " ")
    if l == "" then return false end
    if l:find("%f[%a]again%f[%A]") or l:find("%f[%a]re%-?ask%f[%A]")
        or l:find("%f[%a]re%-?check%f[%A]") or l:find("%f[%a]re%-?confirm%f[%A]") then
        return true
    end
    for _, p in ipairs(REASK_PHRASES) do
        if l:find(p, 1, true) then return true end
    end
    return false
end
-- pure: does the line say this phrase as whole words? ("explore" must not say "ore", "holding" must not say "hold")
local function says(line, phrase)
    local l = " " .. lower(line):gsub("[^%a' ]", " ") .. " "
    local p = lower(phrase):gsub("^%s+", ""):gsub("%s+$", "")
    local i = 1
    while true do
        local a, b = l:find(p, i, true)
        if not a then return false end
        local before, after = l:sub(a - 1, a - 1), l:sub(b + 1, b + 1)
        if not before:match("%a") and not after:match("%a") then return true end
        i = a + 1
    end
end
-- pure: the verbs the player's words point to; NONE recognised -> every verb (the model decides; held-out 20/28 -> 26/28)
-- allowRescue gates "rescue" (cloud + adrift pilots only); allowMessage gates "message" (cloud + chain officers only).
function A.OrdersStepVerbs(line, allowRescue, allowMessage)
    local out = {}
    for _, v in ipairs(A.ORDERSSTEP_VERBS) do
        for _, w in ipairs(v.words) do if says(line, w) then out[#out + 1] = v.verb; break end end
    end
    if allowRescue then
        for _, w in ipairs(RESCUE_VERB.words) do if says(line, w) then out[#out + 1] = RESCUE_VERB.verb; break end end
    end
    if allowMessage then
        for _, w in ipairs(MESSAGE_VERB.words) do if says(line, w) then out[#out + 1] = MESSAGE_VERB.verb; break end end
    end
    if #out == 0 then
        for _, v in ipairs(A.ORDERSSTEP_VERBS) do out[#out + 1] = v.verb end
        if allowRescue then out[#out + 1] = RESCUE_VERB.verb end
        if allowMessage then out[#out + 1] = MESSAGE_VERB.verb end
    end
    return out
end
local function verbDef(verb)
    if verb == RESCUE_VERB.verb then return RESCUE_VERB end
    if verb == MESSAGE_VERB.verb then return MESSAGE_VERB end
    for _, v in ipairs(A.ORDERSSTEP_VERBS) do if v.verb == verb then return v end end
end

-- pure: the step's messages. f = { name, ship, sector, sectors = {..}, stations = { {name, sector} }, wares = {..} } - engine reads,
-- never the model's. -> { {role="system", content}, {role="user", content=line} }
function A.OrdersStepPrompt(f, line, verbs)
    f = type(f) == "table" and f or {}
    local vl = {}
    for _, verb in ipairs(verbs or {}) do local d = verbDef(verb); if d then vl[#vl + 1] = "- " .. verb .. ": " .. d.say end end
    local st = {}
    for _, s in ipairs(f.stations or {}) do st[#st + 1] = tostring(s.name) .. ((s.sector and s.sector ~= "") and (" (" .. s.sector .. ")") or "") end
    local sys = "You are " .. tostring(f.name or "the captain") .. ", captain of the commander's ship " .. tostring(f.ship or "")
        .. ". You are in " .. tostring(f.sector or "this sector") .. "."
        .. ((f.player_sector and f.player_sector ~= "" and f.player_sector ~= f.sector)
            and (" The commander is in " .. tostring(f.player_sector) .. ".") or "") .. "\n"
        .. "Decide which orders, if any, the commander's words give you. Answer only with JSON: {\"orders\":[...]}.\n"
        .. "RULES: one step for each action the commander asked for, in the order asked. Never add a step nobody asked for. "
        .. "A question, a greeting or a suggestion gives no order: answer {\"orders\":[]}. Leave out \"sector\" when it is the one you are in.\n"
        .. "If the commander tells you to do something, give the step for it - never answer an order with an empty list.\n"
        .. "EXAMPLES: 'Hold here.' -> {\"orders\":[{\"verb\":\"hold\"}]}. 'Go to Black Hole Sun, then patrol it.' -> "
        .. "{\"orders\":[{\"verb\":\"goto_sector\",\"sector\":\"Black Hole Sun\"},{\"verb\":\"patrol\",\"sector\":\"Black Hole Sun\"}]}. "
        .. "'Shall we patrol?' -> {\"orders\":[]}.\n"
        .. "ORDERS YOU MAY USE:\n" .. table.concat(vl, "\n") .. "\n"
        .. "SECTORS: " .. table.concat(f.sectors or {}, ", ") .. ".\n"
        .. "STATIONS: " .. table.concat(st, ", ") .. "."
    return { { role = "system", content = sys }, { role = "user", content = tostring(line or "") } }
end

-- GBNF string literal for a JSON string value: "\"Hatikvah's Choice\"". Two levels (Codex's S4 replay 2026-11-16: under one level
-- 'Central "Refit" Exchange' decoded to invalid JSON and a backslash-n became a newline): the name becomes JSON text first, then that
-- text becomes a GBNF literal. An ordinary name comes out exactly as before.
local JESC = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }
local function jsonText(s)
    local t = tostring(s or ""):gsub('[%c"\\]', function(c) return JESC[c] or string.format("\\u%04x", c:byte()) end)
    return '"' .. t .. '"'
end
local GESC = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }
local function lit(s)
    local t = jsonText(s):gsub('[%c"\\]', function(c) return GESC[c] or "" end)
    return '"' .. t .. '"'
end
local function alt(list, fallback)
    local o = {}
    for _, s in ipairs(list or {}) do if tostring(s) ~= "" then o[#o + 1] = lit(s) end end
    if #o == 0 then return fallback end
    return table.concat(o, " | ")
end
local FIELD = {
    sector = function(f) return 'kv-sector ::= "\\"sector\\"" ws ":" ws ( ' .. alt(f.sectors, '"\\"\\""') .. ' )' end,
    target = function(f)
        local names = {}
        for _, s in ipairs(f.stations or {}) do names[#names + 1] = s.name end
        return 'kv-target ::= "\\"target\\"" ws ":" ws ( ' .. alt(names, '"\\"\\""') .. ' )'
    end,
    ware = function(f) return 'kv-ware ::= "\\"ware\\"" ws ":" ws ( ' .. alt(f.wares, '"\\"\\""') .. ' )' end,
    count = function() return 'kv-count ::= "\\"count\\"" ws ":" ws [1-9] [0-9]? [0-9]? [0-9]?' end,
    ["until"] = function() return 'kv-until ::= "\\"until\\"" ws ":" ws [1-9] [0-9]?' end,
}
-- pure: the step's grammar - one rule per offered verb with the fields it needs (required) or may carry (optional), every place an
-- enum of the engine's own names. GBNF rule names take letters, digits and dashes only (an "_" is refused with HTTP 400).
function A.LocalOrdersGrammar(verbs, f)
    f = type(f) == "table" and f or {}
    local g, used = {}, {}
    g[#g + 1] = 'root ::= "{" ws "\\"orders\\"" ws ":" ws "[" ws ( step ( ws "," ws step )* )? ws "]" ws "}"'
    local names = {}
    for _, verb in ipairs(verbs or {}) do
        local d = (verb ~= RESCUE_VERB.verb) and verbDef(verb) or nil
        if d and verb == MESSAGE_VERB.verb then d = nil end
        if d then
            local rn = "step-" .. verb:gsub("_", "-")
            names[#names + 1] = rn
            local body = '"{" ws "\\"verb\\"" ws ":" ws ' .. lit(verb)
            for _, k in ipairs(d.need or {}) do body = body .. ' ws "," ws kv-' .. k; used[k] = true end
            for _, k in ipairs(d.allow or {}) do body = body .. ' ( ws "," ws kv-' .. k .. ' )?'; used[k] = true end
            g[#g + 1] = rn .. " ::= " .. body .. ' ws "}"'
        end
    end
    if #names == 0 then return nil end
    table.insert(g, 2, "step ::= " .. table.concat(names, " | "))
    for _, k in ipairs({ "sector", "target", "ware", "count", "until" }) do if used[k] then g[#g + 1] = FIELD[k](f) end end
    g[#g + 1] = 'ws ::= [ \\t\\n]*'
    return table.concat(g, "\n")
end

-- GEMINI SAYDO-ROOT-1 (Ken B1 BOTH): Cloud Order Reader (Player2 + OpenRouter, JSON mode, Stage A contract).
-- Pure prompt builder and strict closed-list validator; no transport, no state mutation.
A.CLOUD_ORDERS_READER =
    "Read what the player asks this officer to do in their latest line. The officer decides whether to "
    .. "accept afterward. Give one JSON object with a decision field. Choose ORDER with an ordered 'orders' list; CLARIFY with "
    .. "one short 'question' when a necessary choice is genuinely unresolved; NONE for questions about "
    .. "facts, suggestions, hypotheticals, quotations or talk without an order; FALLBACK for a real "
    .. "directive outside this reader's closed list. Never infer extra actions or execute quoted, negated "
    .. "or merely suggested steps. An indirect imperative can be an order. Resolve pronouns against "
    .. "the supplied snapshot and prior agreed destination, never guess a missing referent. In the snapshot, 'sector' is "
    .. "this ship's current sector ('here') and 'player_sector' (when present) is the commander's current sector ('my sector' / 'where I am'). For moves "
    .. "and scans use 'sector'; for docking, attacks and follow use 'target'; buy needs 'target', 'ware' "
    .. "and the positive integer 'count'. Every step needs 'verb' and 'who', where 'who' is a listed "
    .. "ship id or an array of those ids. Do not output an order with unresolved fields. For closely "
    .. "competing interpretations, put up to two different full answer objects in 'alternatives', "
    .. "after the primary answer. Alternatives are for review only. Use exactly the ids and canonical "
    .. "names in the trusted snapshot. The optional 'until' is minutes when explicitly ordered."

local function cloudJson()
    local h = rawget(_G, "AIC_HTTP")
    if type(h) == "table" and type(h.json) == "function" then
        local ok, j = pcall(h.json)
        if ok and type(j) == "table" and j.encode and j.decode then return j end
    end
    if type(A._codecRxi) == "table" and A._codecRxi.encode and A._codecRxi.decode then return A._codecRxi end
    return nil
end

local function miniJson(v)
    local t = type(v)
    if t == "string" then return jsonText(v)
    elseif t == "number" or t == "boolean" then return tostring(v)
    elseif t ~= "table" then return "null" end
    local n, isArr = 0, true
    for k in pairs(v) do
        if type(k) ~= "number" or k < 1 or k ~= math.floor(k) then isArr = false break end
        if k > n then n = k end
    end
    if isArr and n > 0 then
        local out = {}
        for i = 1, n do out[i] = miniJson(v[i]) end
        return "[" .. table.concat(out, ",") .. "]"
    end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = tostring(k) end
    table.sort(keys)
    local out = {}
    for _, k in ipairs(keys) do out[#out + 1] = jsonText(k) .. ":" .. miniJson(v[k]) end
    return "{" .. table.concat(out, ",") .. "}"
end

function A.CloudOrdersPrompt(snapshot, line, verbs)
    snapshot = type(snapshot) == "table" and snapshot or {}
    local j = cloudJson()
    local ok, snapStr = pcall(function() return j and j.encode(snapshot) or miniJson(snapshot) end)
    if not ok or type(snapStr) ~= "string" then snapStr = miniJson(snapshot) end
    local vl = {}
    for _, v in ipairs(verbs or {}) do vl[#vl + 1] = tostring(v) end
    local sys = A.CLOUD_ORDERS_READER
        .. "\nTrusted snapshot: " .. snapStr
        .. "\nAvailable verbs: " .. table.concat(vl, ", ")
        .. ". Use return for returning to the player area, follow for maintaining formation, "
        .. "and explore for a sensor sweep in the current sector or a named sector."
        .. ((type(snapshot.adrift) == "table" and #snapshot.adrift > 0)
            and " For rescue, set 'target' to a listed adrift pilot name or suit code from 'adrift' (and 'who' to the ship carrying out the rescue)."
            or "")
        .. ((type(snapshot.officers) == "table" and #snapshot.officers > 0)
            and (" For message, set 'to' to a listed officer name from 'officers' (or 'superior' for the listed superior officer) and 'text' to the question or message to send (with 'who' set to this speaking ship)."
                .. ((type(snapshot.answered_consults) == "table" and #snapshot.answered_consults > 0)
                    and (A.CloudIsReask(line)
                        and " The player is explicitly ordering a fresh re-consultation now despite an earlier answer in 'answered_consults': output ORDER with one 'message' step to that officer in 'officers' and the question in 'text'."
                        or " An answer from 'answered_consults' is already on record: if the player is asking for that officer's advice without explicitly ordering a fresh re-ask now, choose NONE so the recorded answer is relayed.")
                    or ""))
            or "")
    return { { role = "system", content = sys }, { role = "user", content = tostring(line or "") } }
end

local CLOUD_DECISIONS = { ORDER = true, CLARIFY = true, NONE = true, FALLBACK = true }
local CLOUD_STEP_KEYS = { verb = true, who = true, sector = true, target = true, ware = true, count = true, ["until"] = true, to = true, text = true }
local CLOUD_TOP_KEYS = { decision = true, status = true, orders = true, question = true, alternatives = true }
local CLOUD_WRAPPERS = { final = true, answer = true, response = true, output = true, result = true }

-- GEMINI FIX-827 (live 1061599.84 OpenRouter gpt-oss-120b): unwrap single-key Harmony wrappers
-- ({"final":"<json>"} or {"final":{...}}, matching A.REPLY_WRAPPERS) before strict closed-list validation.
function A.CloudOrdersUnwrap(val, decode)
    if type(val) ~= "table" then return val, false end
    local key, n = nil, 0
    for k in pairs(val) do n = n + 1; key = k end
    local wrappers = (type(A.REPLY_WRAPPERS) == "table" and A.REPLY_WRAPPERS) or CLOUD_WRAPPERS
    if n ~= 1 or not wrappers[key] then return val, false end
    local inner = val[key]
    if type(inner) == "table" then return inner, true end
    if type(inner) == "string" and type(decode) == "function" then
        local trimmed = inner:match("^%s*(.-)%s*$")
        if trimmed:sub(1, 3) == "```" then
            trimmed = trimmed:gsub("^```[%a]*%s*", ""):gsub("%s*```$", "")
        end
        if trimmed:find("^{") then
            local ok2, o2 = pcall(decode, trimmed)
            if ok2 and type(o2) == "table" then return o2, true end
        end
    end
    return val, false
end

local function normKey(s)
    return tostring(s or ""):lower():gsub("%s+", " "):match("^%s*(.-)%s*$")
end

-- Strict closed-list validator for cloud reader JSON replies.
-- Returns { decision = ..., orders = { ... }, question = ... } or nil, reason.
function A.CloudOrdersValidate(raw, snapshot, verbs, stationMap)
    if type(raw) ~= "string" or raw == "" then return nil, "empty reply" end
    local j = cloudJson()
    if not j or not j.decode then return nil, "no json decoder" end
    local s = raw:match("^%s*(.-)%s*$")
    if s:sub(1, 3) == "```" then
        s = s:gsub("^```[%a]*%s*", ""):gsub("%s*```$", "")
    end
    local ok, val = pcall(j.decode, s)
    if not ok or type(val) ~= "table" then return nil, "invalid json" end
    if A.CloudOrdersUnwrap then
        val = A.CloudOrdersUnwrap(val, j.decode)
    end
    for k in pairs(val) do
        if not CLOUD_TOP_KEYS[k] then return nil, "unexpected top key: " .. tostring(k) end
    end
    local decision = tostring(val.decision or val.status or ""):upper()
    if not CLOUD_DECISIONS[decision] then return nil, "unknown decision: " .. decision end
    local orders = val.orders
    if orders == nil then orders = {} end
    if type(orders) ~= "table" then return nil, "orders not array" end
    local ordCount = 0
    for k, v in pairs(orders) do
        if type(k) ~= "number" or k < 1 or k ~= math.floor(k) or type(v) ~= "table" then
            return nil, "orders must be array of objects"
        end
        if k > ordCount then ordCount = k end
    end
    for i = 1, ordCount do if orders[i] == nil then return nil, "sparse orders array" end end
    if (decision == "ORDER") ~= (ordCount > 0) then return nil, "decision and orders disagree" end
    if decision == "CLARIFY" then
        local q = tostring(val.question or ""):gsub("^%s+", ""):gsub("%s+$", "")
        if q == "" then return nil, "clarify without question" end
        return { decision = "CLARIFY", question = q, orders = {} }, nil
    elseif decision == "NONE" or decision == "FALLBACK" then
        return { decision = decision, orders = {} }, nil
    end
    if ordCount > 12 then return nil, "too many steps" end

    snapshot = type(snapshot) == "table" and snapshot or {}
    local allowedVerbs = {}
    for _, v in ipairs(verbs or {}) do allowedVerbs[tostring(v):lower()] = true end
    local selfId = tostring(snapshot.self or ""):upper()
    local shipsById, shipsByName = {}, {}
    local function addShip(id, name)
        local uid = tostring(id or ""):upper()
        if uid == "" then return end
        shipsById[uid] = uid
        local nn = normKey(name)
        if nn ~= "" then
            if shipsByName[nn] == nil then shipsByName[nn] = uid
            elseif shipsByName[nn] ~= uid then shipsByName[nn] = false end
            local combo = normKey(tostring(name) .. " " .. uid)
            if shipsByName[combo] == nil then shipsByName[combo] = uid end
        end
    end
    if selfId ~= "" then addShip(selfId, snapshot.ships and snapshot.ships[selfId] or snapshot.ship or "") end
    if type(snapshot.ships) == "table" then
        for id, name in pairs(snapshot.ships) do addShip(id, name) end
    end
    local selfNameLow = normKey(snapshot.ships and snapshot.ships[selfId] or snapshot.ship or "")

    local sectorsByLow = {}
    if type(snapshot.sector) == "string" and snapshot.sector ~= "" then
        sectorsByLow[normKey(snapshot.sector)] = snapshot.sector
    end
    if type(snapshot.player_sector) == "string" and snapshot.player_sector ~= "" then
        sectorsByLow[normKey(snapshot.player_sector)] = snapshot.player_sector
    end
    for _, sec in ipairs(snapshot.sectors or {}) do
        if type(sec) == "string" and sec ~= "" then sectorsByLow[normKey(sec)] = sec end
    end
    local function resolveSector(rawSec)
        local k = normKey(rawSec)
        if k == "" then return nil end
        if (k == "here" or k == "this sector" or k == "current sector")
            and type(snapshot.sector) == "string" and snapshot.sector ~= "" then
            return snapshot.sector
        end
        if (k == "my sector" or k == "my area" or k == "our sector" or k == "player sector"
            or k == "player_sector" or k == "commander's sector" or k == "where i am")
            and type(snapshot.player_sector) == "string" and snapshot.player_sector ~= "" then
            return snapshot.player_sector
        end
        return sectorsByLow[k]
    end

    local stationsByLow = {}
    if type(stationMap) == "table" then
        for label, ent in pairs(stationMap) do
            if type(ent) == "table" then
                stationsByLow[normKey(label)] = ent
                if ent.name then stationsByLow[normKey(ent.name)] = stationsByLow[normKey(ent.name)] or ent end
                if ent.id then stationsByLow[normKey(ent.id)] = ent end
            end
        end
    end
    for _, st in ipairs(snapshot.stations or {}) do
        if type(st) == "string" and st ~= "" then
            local k = normKey(st)
            stationsByLow[k] = stationsByLow[k] or { id = st, name = st }
        elseif type(st) == "table" and st.name then
            local k = normKey(st.name)
            stationsByLow[k] = stationsByLow[k] or st
        end
    end

    local waresByLow = {}
    for _, w in ipairs(snapshot.wares or {}) do
        if type(w) == "string" and w ~= "" then waresByLow[normKey(w)] = w end
    end

    local hostilesByLow = {}
    if type(snapshot.hostiles) == "table" then
        for id, name in pairs(snapshot.hostiles) do
            local uid = tostring(id):upper()
            hostilesByLow[normKey(uid)] = uid
            if type(name) == "string" and name ~= "" then
                hostilesByLow[normKey(name)] = uid
                hostilesByLow[normKey(name .. " " .. uid)] = uid
            end
        end
    end

    local adriftEntries = {}
    if type(snapshot.adrift) == "table" then
        for _, ent in ipairs(snapshot.adrift) do
            if type(ent) == "table" then
                local suit = tostring(ent.suit or ""):upper():match("^%s*(.-)%s*$")
                local name = tostring(ent.name or ""):gsub("^%s+", ""):gsub("%s+$", "")
                if suit ~= "" or name ~= "" then
                    adriftEntries[#adriftEntries + 1] = {
                        name = name, suit = suit,
                        sector = tostring(ent.sector or ""):gsub("^%s+", ""):gsub("%s+$", ""),
                    }
                end
            end
        end
    end
    local ADRIFT_STOP = {
        pilot = true, suit = true, spacesuit = true, officer = true, captain = true, commander = true,
        survivor = true, crew = true, person = true, someone = true, anyone = true, everyone = true,
        him = true, her = true, them = true, the = true, our = true, my = true, his = true,
    }
    local function resolveAdrift(rawTarget)
        local q = normKey(rawTarget)
        if q == "" or #adriftEntries == 0 then return nil, "empty" end
        local found, hits = nil, 0
        for _, e in ipairs(adriftEntries) do
            if q == normKey(e.name) or (e.suit ~= "" and q == normKey(e.suit)) then
                found, hits = e, hits + 1
            end
        end
        if hits == 1 then return found, nil end
        if hits > 1 then return nil, "ambiguous" end
        local embed = q:match("%f[%w]([a-z][a-z][a-z]%-%d%d%d)%f[%W]")
        if embed then
            local second = q:match("%f[%w][a-z][a-z][a-z]%-%d%d%d%f[%W].-%f[%w]([a-z][a-z][a-z]%-%d%d%d)%f[%W]")
            if not second then
                found, hits = nil, 0
                for _, e in ipairs(adriftEntries) do
                    if normKey(e.suit) == embed then found, hits = e, hits + 1 end
                end
                if hits == 1 then return found, nil end
                if hits > 1 then return nil, "ambiguous" end
            end
        end
        local qwords = {}
        for w in q:gmatch("[%a'%d]+") do qwords[#qwords + 1] = w end
        if #qwords >= 2 and (qwords[1] == "pilot" or qwords[1] == "officer" or qwords[1] == "captain" or qwords[1] == "commander") then
            table.remove(qwords, 1)
        end
        if #qwords == 0 or (#qwords == 1 and (#qwords[1] < 2 or ADRIFT_STOP[qwords[1]])) then return nil, "unknown" end
        found, hits = nil, 0
        for _, e in ipairs(adriftEntries) do
            local eset = {}
            for w in normKey(e.name):gmatch("[%a'%d]+") do eset[w] = true end
            local okW = true
            for _, qw in ipairs(qwords) do if not eset[qw] then okW = false; break end end
            if okW then found, hits = e, hits + 1 end
        end
        if hits == 1 then return found, nil end
        if hits > 1 then return nil, "ambiguous" end
        return nil, "unknown"
    end

    local playerShipId = tostring(snapshot.player_ship or ""):upper()
    local function resolveShip(v)
        local rawS = tostring(v or "")
        local up = rawS:upper():match("^%s*(.-)%s*$")
        if up == "" or up == "SELF" then return selfId ~= "" and selfId or nil end
        if shipsById[up] then return shipsById[up] end
        local byN = shipsByName[normKey(rawS)]
        if byN then return byN end
        return nil
    end

    local outSteps = {}
    for i = 1, ordCount do
        local st = orders[i]
        for k in pairs(st) do
            if not CLOUD_STEP_KEYS[k] then return nil, "unexpected step key: " .. tostring(k) end
        end
        local verb = tostring(st.verb or ""):lower():match("^%s*(.-)%s*$")
        if verb == "goto" then verb = "goto_sector" end
        if not allowedVerbs[verb] then return nil, "verb not offered: " .. verb end

        local actors = {}
        if st.who == nil or st.who == "" then
            if selfId == "" then return nil, "missing who" end
            actors[1] = selfId
        elseif type(st.who) == "string" then
            for tok in st.who:gmatch("[^,]+") do
                local id = resolveShip(tok)
                if not id then return nil, "unknown ship: " .. tostring(tok) end
                actors[#actors + 1] = id
            end
        elseif type(st.who) == "table" then
            local wn = 0
            for k, tok in pairs(st.who) do
                if type(k) ~= "number" or k < 1 or k ~= math.floor(k) then return nil, "invalid who array" end
                if k > wn then wn = k end
            end
            if wn == 0 then return nil, "empty who array" end
            for wi = 1, wn do
                local id = resolveShip(st.who[wi])
                if not id then return nil, "unknown ship: " .. tostring(st.who[wi]) end
                actors[#actors + 1] = id
            end
        else
            return nil, "invalid who type"
        end

        local untilVal = st["until"]
        if untilVal ~= nil then
            if type(untilVal) ~= "number" or untilVal < 1 or untilVal > 99 or untilVal ~= math.floor(untilVal) then
                return nil, "invalid until"
            end
        end

        local sec, tgt, tgtId, ware, count
        if verb == "goto_sector" then
            local rawSec = st.sector or st.target
            sec = resolveSector(rawSec)
            if not sec then return nil, "unknown goto sector: " .. tostring(rawSec) end
        elseif verb == "patrol" or verb == "explore" or verb == "mine" then
            local rawSec = st.sector or st.target
            if rawSec ~= nil and tostring(rawSec) ~= "" then
                sec = resolveSector(rawSec)
                if not sec then return nil, "unknown sector: " .. tostring(rawSec) end
            elseif verb == "patrol" and type(snapshot.sector) == "string" and snapshot.sector ~= "" then
                sec = snapshot.sector
            end
        elseif verb == "dock" then
            local ent = stationsByLow[normKey(st.target)]
            if not ent then return nil, "unknown dock station: " .. tostring(st.target) end
            tgt = ent.id or ent.name
        elseif verb == "buy" then
            local ent = stationsByLow[normKey(st.target)]
            if not ent then return nil, "unknown buy station: " .. tostring(st.target) end
            tgt = ent.id or ent.name
            local rawW = tostring(st.ware or "")
            ware = waresByLow[normKey(rawW)]
            if not ware and A.WareIdByName and rawW ~= "" and A.WareIdByName(rawW) then ware = rawW end
            if not ware then return nil, "unknown ware: " .. rawW end
            if type(st.count) ~= "number" or st.count < 1 or st.count > 100000 or st.count ~= math.floor(st.count) then
                return nil, "invalid buy count"
            end
            count = st.count
        elseif verb == "attack" then
            if st.sector ~= nil and tostring(st.sector) ~= "" then
                sec = sectorsByLow[normKey(st.sector)]
                if not sec then return nil, "unknown attack sector" end
            end
            if st.target ~= nil and tostring(st.target) ~= "" then
                local tk = normKey(st.target)
                if shipsById[tostring(st.target):upper()] or shipsByName[tk] then
                    return nil, "attack cannot target own ship"
                elseif hostilesByLow[tk] then
                    tgt = hostilesByLow[tk]
                elseif sectorsByLow[tk] and not sec then
                    sec = sectorsByLow[tk]
                else
                    return nil, "unknown attack target: " .. tostring(st.target)
                end
            end
        elseif verb == "follow" then
            if st.target ~= nil and tostring(st.target) ~= "" then
                local tk = normKey(st.target)
                local up = tostring(st.target):upper():match("^%s*(.-)%s*$")
                local resolved
                if playerShipId ~= "" and (up == playerShipId or tk == "player" or tk == "commander") then
                    resolved = playerShipId
                elseif shipsById[up] then
                    resolved = shipsById[up]
                elseif shipsByName[tk] then
                    resolved = shipsByName[tk]
                else
                    return nil, "unknown follow target: " .. tostring(st.target)
                end
                for _, aid in ipairs(actors) do
                    if aid == resolved then return nil, "follow cannot target self" end
                end
                tgt = resolved
            end
        elseif verb == "withdraw" then
            if st.target ~= nil and tostring(st.target) ~= "" then
                local tk = normKey(st.target)
                local up = tostring(st.target):upper():match("^%s*(.-)%s*$")
                if up == selfId or tk == "self" or (selfNameLow ~= "" and tk == selfNameLow) then
                    return nil, "withdraw cannot target speaking ship"
                end
                for _, aid in ipairs(actors) do
                    if up == aid then return nil, "withdraw cannot target acting ship" end
                end
                return nil, "withdraw does not take target: " .. tostring(st.target)
            end
            if st.sector ~= nil and tostring(st.sector) ~= "" then
                sec = sectorsByLow[normKey(st.sector)]
                if not sec then return nil, "unknown withdraw sector" end
            end
        elseif verb == "hold" then
            if st.target ~= nil and tostring(st.target) ~= "" then return nil, "hold does not take target" end
            if st.sector ~= nil and tostring(st.sector) ~= "" then
                sec = sectorsByLow[normKey(st.sector)]
                if not sec then return nil, "unknown hold sector" end
            end
        elseif verb == "autotrade" or verb == "return" then
            if st.target ~= nil and tostring(st.target) ~= "" then
                local tk = normKey(st.target)
                local up = tostring(st.target):upper():match("^%s*(.-)%s*$")
                if verb == "return" and (playerShipId ~= "" and up == playerShipId or tk == "home" or tk == "home base" or tk == "player") then
                    -- allowed symbolic return anchor
                elseif sectorsByLow[tk] and not sec then
                    sec = sectorsByLow[tk]
                else
                    return nil, verb .. " unexpected target: " .. tostring(st.target)
                end
            end
            if st.sector ~= nil and tostring(st.sector) ~= "" then
                sec = sectorsByLow[normKey(st.sector)]
                if not sec then return nil, "unknown sector" end
            end
        elseif verb == "rescue" then
            if #adriftEntries == 0 then return nil, "no adrift target" end
            if st.target == nil or tostring(st.target) == "" then return nil, "rescue missing target" end
            local matched, mwhy = resolveAdrift(st.target)
            if not matched then
                return nil, (mwhy == "ambiguous" and "ambiguous rescue target: " or "unknown rescue target: ") .. tostring(st.target)
            end
            tgt = matched.name ~= "" and matched.name or matched.suit
            tgtId = matched.suit ~= "" and matched.suit or nil
            if st.sector ~= nil and tostring(st.sector) ~= "" then
                sec = sectorsByLow[normKey(st.sector)]
                if not sec then return nil, "unknown rescue sector: " .. tostring(st.sector) end
            elseif matched.sector ~= "" then
                sec = sectorsByLow[normKey(matched.sector)] or matched.sector
            end
        elseif verb == "message" then
            local offList = {}
            for _, ent in ipairs(type(snapshot.officers) == "table" and snapshot.officers or {}) do
                if type(ent) == "table" and tostring(ent.name or "") ~= "" then
                    offList[#offList + 1] = {
                        name = tostring(ent.name):gsub("^%s+", ""):gsub("%s+$", ""),
                        id = tostring(ent.id or ""):upper():match("^%s*(.-)%s*$"),
                        title = tostring(ent.title or ""):gsub("^%s+", ""):gsub("%s+$", ""),
                        superior = ent.superior == true,
                        consulted = ent.consulted == true,
                    }
                end
            end
            if #offList == 0 then return nil, "no chain officers" end
            local rawTo = tostring(st.to or st.target or ""):gsub("^%s+", ""):gsub("%s+$", "")
            if rawTo == "" then return nil, "message missing recipient" end
            local msgText = tostring(st.text or ""):gsub("^%s+", ""):gsub("%s+$", "")
            if msgText == "" then return nil, "message missing text" end
            local RANK_STOP = {
                the = true, your = true, our = true, my = true, acting = true, fleet = true,
                admiral = true, captain = true, commander = true, commodore = true, general = true,
                governor = true, lieutenant = true, ensign = true, chief = true, officer = true,
            }
            local function matchOfficer(qraw)
                local q = normKey(qraw)
                if q == "" then return nil, "unknown" end
                if q == "superior" or q == "your superior" or q == "my superior" or q == "commanding officer"
                    or q == "the admiral" or q == "your admiral" then
                    local f, h = nil, 0
                    for _, e in ipairs(offList) do if e.superior then f, h = e, h + 1 end end
                    if h == 1 then return f, nil end
                    if h > 1 then return nil, "ambiguous" end
                end
                if q == "her" or q == "him" or q == "them" then
                    local ans = type(snapshot.answered_consults) == "table" and snapshot.answered_consults or {}
                    local f, h = nil, 0
                    for _, a in ipairs(ans) do
                        local m = matchOfficer(a)
                        if m and (not f or f.name ~= m.name) then f, h = m, h + 1 end
                    end
                    if h == 0 then
                        for _, e in ipairs(offList) do
                            if e.consulted and (not f or f.name ~= e.name) then f, h = e, h + 1 end
                        end
                    end
                    if h == 1 then return f, nil end
                    if h > 1 then return nil, "ambiguous" end
                    return nil, "unknown"
                end
                local f, h = nil, 0
                for _, e in ipairs(offList) do
                    local en = normKey(e.name)
                    local et = e.title ~= "" and normKey(e.title .. " " .. e.name) or ""
                    if q == en or (et ~= "" and q == et) or (e.id ~= "" and q == normKey(e.id)) then
                        f, h = e, h + 1
                    end
                end
                if h == 1 then return f, nil end
                if h > 1 then return nil, "ambiguous" end
                local qwords = {}
                for w in q:gmatch("[%a'%d]+") do
                    if #w >= 2 and not RANK_STOP[w] then qwords[#qwords + 1] = w end
                end
                if #qwords == 0 then return nil, "unknown" end
                f, h = nil, 0
                for _, e in ipairs(offList) do
                    local eset = {}
                    for w in normKey(e.name):gmatch("[%a'%d]+") do if not RANK_STOP[w] then eset[w] = true end end
                    local okW = true
                    for _, qw in ipairs(qwords) do if not eset[qw] then okW = false; break end end
                    if okW then f, h = e, h + 1 end
                end
                if h == 1 then return f, nil end
                if h > 1 then return nil, "ambiguous" end
                return nil, "unknown"
            end
            local matchedOff, mwhy = matchOfficer(rawTo)
            if not matchedOff then
                return nil, (mwhy == "ambiguous" and "ambiguous message recipient: " or "unknown message recipient: ") .. rawTo
            end
            local answeredOnRecord = false
            for _, a in ipairs(type(snapshot.answered_consults) == "table" and snapshot.answered_consults or {}) do
                local ma = matchOfficer(a)
                if ma and ma.name == matchedOff.name then answeredOnRecord = true; break end
            end
            if answeredOnRecord and type(snapshot.player_line) == "string" and snapshot.player_line ~= ""
                and not A.CloudIsReask(snapshot.player_line) then
                st._suppressDupConsult = true
            else
                tgt = matchedOff.name
                ware = msgText
            end
        end

        if not st._suppressDupConsult then
            for _, aid in ipairs(actors) do
                local built = { verb = verb }
                if aid ~= selfId then built.who = aid end
                if verb == "message" then
                    built.to = tgt
                    built.text = ware
                else
                    if sec then built.sector = sec end
                    if tgt then built.target = tgt end
                    if tgtId then built.targetid = tgtId end
                    if ware then built.ware = ware end
                    if count then built.count = count end
                    if untilVal then built["until"] = untilVal end
                end
                outSteps[#outSteps + 1] = built
            end
        else
            snapshot._hadSuppressedConsult = true
        end
    end
    if #outSteps == 0 and snapshot._hadSuppressedConsult then
        snapshot._hadSuppressedConsult = nil
        return { decision = "NONE", orders = {} }, nil
    end
    snapshot._hadSuppressedConsult = nil
    return { decision = "ORDER", orders = outSteps }, nil
end
-- END GEMINI SAYDO-ROOT-1

if DebugError then DebugError("[AICHAT][ORDERSSTEP] aic_ordersstep.lua loaded") end
