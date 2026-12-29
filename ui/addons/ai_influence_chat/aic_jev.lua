-- aic_jev.lua - SPEC-JEV-1 S0 + S1 (Ken 2026-12-05, GH #202): decision checks by Jev, TypeSafe's decision model, through
-- OpenRouter's Decisions API. Jev writes no text: it answers typed questions about a state - a pick among options we define
-- (choice) or a yes/no probability (noul) - with calibrated probabilities, in about a quarter of a second.
-- KEY: the OpenRouter key saved on the CONNECTION page (core.dll keeps it under Windows DPAPI and sends it only to
-- openrouter.ai), whichever service runs the conversation - a Player2 or local-model player can pay for Jev alone.
-- RULES (measured lessons): never block on Jev - every failure falls back to what the mod did before; a request that may have
-- left is never sent again (the next line is the next try) and Jev rests a while; every reply is validated strictly against the
-- questions we asked; the log keeps decisions, never the player's words ("AIC JEV STAT" lines, tools/jevstats.py); the wording
-- Jev reads is versioned (A.JEV_INTENT_V) and results of different versions are kept apart.
-- S1: SETTINGS > SOCIAL > CONVERSATION "Who reads what you attempt" = JEV: the reader's intent, readings, demand and the two
-- asks the decision code needs (aic_intent A.IntentDecide) come from one Jev call instead of a model call.
AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][JEV] " .. tostring(m)) end end
local function s(x) return tostring(x == nil and "" or x) end

A.JEV_URL = "https://openrouter.ai/api/alpha/decisions"
A.JEV_MODEL = A.JEV_MODEL or "~typesafe/jev-latest"
-- GEMINI AGENT-WAYS SPEC-P2-API-2: Player2 native Jev config & transport delegation (aic_p2.lua)
A.JEV_P2_MODEL = A.JEV_P2_MODEL or "jev-1.14.0"
A.JEV_K = { timeout = 4, p2Timeout = 5, restFail = 120, restUnknown = 300, restAuth = 1800, failRun = 2,
            promise = 0.8, orderGate = 0.25, emergence = 0.60, emergenceCap = 0.50, comms = 0.70, commsReturnRoutine = 0.85,
            warNeed = 0.55, saMargin = 0.10 }
A._jev = A._jev or { calls = 0, ok = 0, fails = 0, cost = 0, joules = 0, secs = 0, restUntil = 0, failRun = 0, codes = {} }
if A._jev.joules == nil then A._jev.joules = 0 end

local function rt() return (GetCurRealTime and tonumber(GetCurRealTime())) or 0 end

-- a flat JSON encoder for the STAT lines (numbers, strings, booleans, one level of tables) - no dependency on a json global
local function jenc(v)
    local t = type(v)
    if t == "number" then return (v ~= v or v == math.huge or v == -math.huge) and "null" or string.format("%.6g", v) end
    if t == "boolean" then return v and "true" or "false" end
    if t == "string" then return '"' .. v:gsub('[%c"\\]', function(c) return string.format("\\u%04x", c:byte()) end) .. '"' end
    if t == "table" then
        local parts, isArr = {}, (#v > 0)
        if isArr then for i = 1, #v do parts[#parts + 1] = jenc(v[i]) end return "[" .. table.concat(parts, ",") .. "]" end
        local keys = {}
        for k in pairs(v) do keys[#keys + 1] = tostring(k) end
        table.sort(keys)
        for _, k in ipairs(keys) do parts[#parts + 1] = jenc(k) .. ":" .. jenc(v[k]) end
        return "{" .. table.concat(parts, ",") .. "}"
    end
    return "null"
end
A.JevJsonFlat = jenc

-- SETTINGS > JEV (Ken 2026-12-05): a tab of its own, beside the whole conversation setup. USE JEV is the switch; Jev keeps its own
-- OpenRouter key (core.dll key "jev") or, without one, uses the OpenRouter key saved on the CONNECTION page. It runs on top of
-- whichever service voices the characters - Player2, your own server or OpenRouter.
A.JEV = A.JEV or {}
if A.JEV.on == nil then A.JEV.on = false end        -- USE JEV: OFF until the player turns it on
-- JEV WITH PLAYER2 (Ken 2026-12-19, #217): the Player2 app serves Jev itself (POST /v1/decisions, no key), so while Player2 voices
-- the characters Jev runs unless the player turns this off. Other services stay opt-in through USE JEV: there Jev spends the player's key
if A.JEV.p2 == nil then A.JEV.p2 = true end
if A.JEV.intent == nil then A.JEV.intent = true end -- JEV READS WHAT YOU ATTEMPT
if A.JEV.transport == nil then A.JEV.transport = "auto" end -- GEMINI AGENT-WAYS SPEC-P2-API-2: auto | player2 | openrouter
if A.JEV.orderGate == nil then A.JEV.orderGate = true end -- SPEC-JEV-3: skip OrderStep & order manual bloat on non-orders
if A.JEV.emergence == nil then A.JEV.emergence = 2 end    -- #219 JEV-2.2: 2 PRIMARY | 1 RECOVERY | 0 OFF (requires JEV.on)
if A.JEV.comms == nil then A.JEV.comms = true end         -- REPORTCOMMS: Jev routes out-of-range officer reports
if A.JEV.warNeed == nil then A.JEV.warNeed = true end     -- WARNEED: Jev picks supplier candidate in chooseSupplier
A.JEV_KEY = "jev"
local function jnet() local h = rawget(_G, "AIC_HTTP"); return h and h.aicnet and h.aicnet() or nil end
-- -> the key Jev sends with (its own first, then the CONNECTION page's), host, hint, own | nil. The key never reaches Lua.
function A.JevKeyName()
    local n = jnet()
    if not n or type(n.keyinfo) ~= "function" then return nil end
    for _, nm in ipairs({ A.JEV_KEY, A.OR_KEY or "openrouter" }) do
        local ok, host, hint = pcall(n.keyinfo, nm)
        if ok and host ~= nil and host ~= false and host ~= "" then return nm, host, hint, nm == A.JEV_KEY end
    end
    return nil
end
function A.JevKeyReady() return A.JevKeyName() ~= nil end
-- GEMINI AGENT-WAYS SPEC-P2-API-2: resolve active Jev transport (delegates to aic_p2.lua)
function A.JevTransport()
    if A.P2JevTransport then return A.P2JevTransport() end
    return A.JevKeyReady() and "openrouter" or nil
end
function A.JevReady() return A.JevTransport() ~= nil end
function A.JevResting() return (tonumber(A._jev.restUntil) or 0) > rt() end
-- may Jev decide this kind of question now? (the switch, this use, a transport, not resting)
-- is Jev switched on? USE JEV, for any service; or JEV WITH PLAYER2, while Player2 voices the game and Jev answers through it
function A.JevOn()
    if A.JEV.on == true then return true end
    return A.JEV.p2 ~= false and A.backendProvider == "player2" and A.JevTransport() == "player2"
end
function A.JevActive(use)
    return A.JevOn() and A.JEV[use] ~= false and not A.JevResting() and A.JevReady()
end
A.JEV_KEYCHECK = A.JEV_KEYCHECK or { state = "none" }
function A.JevKeyStatus()
    local jtr = A.JEV and A.JEV.transport
    local activeTr = A.JevTransport and A.JevTransport() or nil
    local port = tostring((A.P2Port and A.P2Port()) or 4315)
    if jtr == "player2" then
        if A.P2Live and A.P2Live() then
            return true, "Player2 app (:" .. port .. ") is ready for Jev (0.1 J per 1k input tokens; no OpenRouter key needed)."
        end
        return false, "Player2 Jev selected, waiting for Player2 app (:" .. port .. ")."
    end
    if activeTr == "player2" then
        return true, "Player2 app (:" .. port .. ") is ready for Jev (0.1 J per 1k input tokens; no OpenRouter key needed)."
    end
    if not jnet() then
        return false, "This needs the updated AiLive core.dll: restart X4 once after updating."
    end
    local nm, _, hint, own = A.JevKeyName()
    if not nm then
        return false, "No key yet: copy an OpenRouter key and press SAVE JEV KEY, or save one on the CONNECTION page to share it."
    end
    local C = A.JEV_KEYCHECK
    return true, (own and ("Jev's own key (" .. s(hint) .. ") is saved, encrypted for your Windows account.")
        or ("Jev uses your OpenRouter key from the CONNECTION page (" .. s(hint) .. ").")) .. ((C and C.text) and (" " .. C.text) or "")
end
-- ask OpenRouter whether it takes Jev's key (no model is called, nothing is spent); the wording is the CONNECTION page's
function A.JevKeyCheck()
    local C = A.JEV_KEYCHECK
    local own = rawget(_G, "AIC_HTTP")
    local okR, r = pcall(function() return own and own.new and own.new("GET") end)
    if not okR or type(r) ~= "table" or type(r.useKey) ~= "function" then C.state, C.text = "failed", nil; return false end
    C.state, C.text = "asking", "Checking the key with OpenRouter..."
    return pcall(function()
        r:setUrl("https://openrouter.ai/api/v1/key"); r:setTimeout(20); r:addHeader("Accept", "application/json"); r:useKey(A.JEV_KEY)
        r:send(function(resp, err)
            local st = (not err and resp and resp.getStatus) and resp:getStatus() or 0
            if A.OpenRouterKeyCheckText then C.state, C.text = A.OpenRouterKeyCheckText(st, (resp and resp.getBody and resp:getBody()) or "") end
            local hm = rawget(_G, "AIC_Hub_Menu"); if hm and type(hm.refresh) == "function" then pcall(hm.refresh) end
        end)
    end)
end
function A.JevKeyFromClipboard()
    local n = jnet()
    if not n or type(n.keyclip) ~= "function" then return false, "This needs the updated AiLive core.dll: restart X4 once after updating." end
    local ok, hint, err = pcall(n.keyclip, A.JEV_KEY, A.OR_HOST or "openrouter.ai", A.OR_PREFIX or "sk-or-")
    if ok and hint then A.JevKeyCheck(); return true, "Jev's key " .. s(hint) .. " saved and the clipboard cleared." end
    return false, s(ok and err or hint)
end
function A.JevKeyForget()
    local n = jnet()
    if not n or type(n.keyclear) ~= "function" then return false, "the secure link is not loaded" end
    local ok, r, why = pcall(n.keyclear, A.JEV_KEY)
    if ok and r == true then A.JEV_KEYCHECK.state, A.JEV_KEYCHECK.text = "none", nil; return true end
    return false, (ok and why) or "the saved key could not be removed"
end
function A.JevKeyForgetText()
    local ok, why = A.JevKeyForget()
    return ok and "Jev's own key is forgotten; Jev now uses your OpenRouter key from the CONNECTION page, if one is saved."
        or ("Jev's key was NOT forgotten: " .. s(why) .. ".")
end
-- the tab's panel: what Jev is, its key, what it did this session (both settings screens draw these lines)
A.JEV_WHAT = {
    "Jev is a small decision model that answers one kind of question, fast: what are you trying to do with your line - a threat,",
    "a bribe, a plea, a deal, a lie? That reading decides which roll, if any, judges your attempt. Jev reads in about a quarter of a",
    "second, where your conversation model takes one to three seconds before every answer, and it reads at least as well.",
    "It runs beside whichever service voices your characters - Player2, your own server or OpenRouter - and only reads what you",
    "attempt; the characters still speak through your service. Jev is paid through an OpenRouter key: about $0.00003 a line,",
    "roughly 10 cents for 50 hours of talk. Whenever Jev cannot answer, your conversation model reads the line, as before.",
    "Jev also checks your own officers' answers: when one says he is under way, docking or trading and no order went out,",
    "the record under his reply says it was not done, and he remembers he was corrected.",
}
function A.JevSessionLine()
    local J = A._jev
    if (J.calls or 0) == 0 then return A.JevOn() and "No lines read by Jev yet this session." or "Jev is off." end
    -- GEMINI AGENT-WAYS SPEC-P2-API-2: display Joules separately from USD
    local spend = ((J.joules or 0) > 0 and (J.cost or 0) > 0) and string.format("$%.4f + %.3f J", J.cost, J.joules)
        or ((J.joules or 0) > 0 and string.format("%.3f J", J.joules) or string.format("$%.4f", J.cost or 0))
    return string.format("This session: %d lines read by Jev (%d fell back to your conversation model), %.2f s on average, %s.%s",
        J.ok or 0, J.fails or 0, (J.secs or 0) / math.max(1, J.calls), spend, A.JevResting() and " Resting after a failure." or "")
end

-- pure: validate a reply against the questions asked -> answers or nil, code
function A.JevValidate(obj, questions)
    if type(obj) ~= "table" or type(obj.answers) ~= "table" then return nil, "JEV_RESPONSE_JSON" end
    for name, q in pairs(questions) do
        local a = obj.answers[name]
        if type(a) ~= "table" then return nil, "JEV_ANSWERS" end
        if q.type == "noul" then
            local p = tonumber(a.noul)
            if not (p and p >= 0 and p <= 1) then return nil, "JEV_NOUL" end -- GEMINI AGENT-WAYS SPEC-P2-API-2: reject NaN
        elseif q.type == "score" then
            if A.P2JevValidateScore then
                local okS, sErr = A.P2JevValidateScore(a, q)
                if not okS then return nil, sErr end
            elseif not (tonumber(a.score) and tonumber(a.score) == tonumber(a.score)) then
                return nil, "JEV_SCORE"
            end
        else
            local crit, probs = q.criteria or {}, a.probabilities
            if crit[a.choice] == nil then return nil, "JEV_CHOICE" end
            if type(probs) ~= "table" then return nil, "JEV_PROBABILITIES" end
            local sum, whole, top = 0, true, 0
            for k in pairs(crit) do
                local p = tonumber(probs[k])
                if not (p and p >= 0 and p <= 1) then return nil, "JEV_PROBABILITIES" end
                sum = sum + p
                if math.abs(p * 100 - math.floor(p * 100 + 0.5)) > 1e-6 then whole = false end
                if p > top then top = p end
            end
            for k in pairs(probs) do if crit[k] == nil then return nil, "JEV_PROBABILITIES" end end
            if not (math.abs(sum - 1) < 1e-5 or (whole and math.abs(sum - 1) <= 0.0101)) then return nil, "JEV_PROBABILITIES" end
            if (tonumber(probs[a.choice]) or 0) + 1e-8 < top then return nil, "JEV_CHOICE_PROBABILITY" end
        end
    end
    return obj.answers
end

local function rest(code, secs)
    A._jev.restUntil = rt() + secs
    log("Jev resting " .. secs .. " s after " .. s(code) .. " - the mod decides as it did before Jev")
end
A.JevRest = rest -- GEMINI AGENT-WAYS SPEC-P2-API-2

-- (state, questions, cb(ok, answers | code, meta), opts{use}) -> true when a request was handed to the network (cb follows),
-- false when none could be sent (no key/transport, resting, no http); cb is NOT called then
function A.JevDecide(state, questions, cb, opts)
    opts = type(opts) == "table" and opts or {}
    local tr = A.JevTransport()
    if A.JevResting() or not tr then return false end
    if tr == "player2" and A.P2JevDecide then return A.P2JevDecide(state, questions, cb, opts) end -- GEMINI AGENT-WAYS SPEC-P2-API-2
    local h = rawget(_G, "AIC_HTTP")
    if h and h.initLibs then pcall(h.initLibs) end
    local req = h and h.new and h.new("POST")
    if not req then return false end
    req:setUrl(A.JEV_URL)
    req:addHeader("Content-Type", "application/json")
    req:addHeader("X-Title", "AiLive")
    req:useKey((A.JevKeyName()))
    req:setTimeout(A.JEV_K.timeout)
    req:setBody({ model = A.JEV_MODEL, state = state, questions = questions })
    if type(req.body) == "string" and req.body:sub(1, 1) ~= "{" then log("Jev request not encoded - nothing sent"); return false end
    if opts.ticket and opts.ticket.id and A.BudgetStart then
        local okSt, started = pcall(A.BudgetStart, opts.ticket)
        if not okSt or started ~= true then return false end
    end
    A._jev.calls = A._jev.calls + 1
    local t0 = rt()
    req:send(function(resp, err)
        local meta = { secs = rt() - t0, use = s(opts.use), transport = "openrouter" }
        local status = resp and resp.getStatus and resp:getStatus() or nil
        local answers, code
        if not resp then
            -- no status: the request may have left - never resent; Jev rests longer
            code = "UNKNOWN"
        elseif status ~= 200 then
            code = "HTTP_" .. s(status)
        else
            local obj = resp:getJson()
            if type(obj) == "table" then
                meta.model = obj.model
                local u = obj.usage
                if type(u) == "table" then meta.cost = tonumber(u.cost); meta.tokens = tonumber(u.input_tokens or u.prompt_tokens) end
            end
            answers, code = A.JevValidate(obj, questions)
        end
        A._jev.secs = A._jev.secs + meta.secs
        A._jev.cost = A._jev.cost + (tonumber(meta.cost) or 0)
        if A.LlmMeter and opts.ticket then
            pcall(A.LlmMeter, {
                cat = opts.cat or "conv",
                led = opts.ticket.led or (opts.bg and "world" or "talk"),
                ticket = opts.ticket,
                kind = answers and "call" or "fail",
                try = 0,
                why = (not answers) and (code == "UNKNOWN" and "timeout" or s(code ~= "" and code or "jev")) or nil,
                pchars = type(state) == "string" and #state or 0,
                usage = (meta.tokens and meta.tokens > 0) and { prompt_tokens = meta.tokens, completion_tokens = 0, total_tokens = meta.tokens } or nil,
            })
        end
        if opts.ticket and opts.ticket.id and A.BudgetFinish and not opts.deferFinish then pcall(A.BudgetFinish, opts.ticket) end
        if answers then
            A._jev.ok, A._jev.failRun = A._jev.ok + 1, 0
            meta.ok = true
            if cb then cb(true, answers, meta) end
            return
        end
        A._jev.fails, A._jev.failRun = A._jev.fails + 1, A._jev.failRun + 1
        A._jev.codes[code] = (A._jev.codes[code] or 0) + 1
        meta.ok, meta.code = false, code
        local ra = (resp and resp.getHeader) and tonumber(resp:getHeader("retry-after")) or nil -- GEMINI AGENT-WAYS SPEC-P2-API-2
        if code == "UNKNOWN" then rest(code, A.JEV_K.restUnknown)
        elseif code == "HTTP_401" or code == "HTTP_402" or code == "HTTP_403" then rest(code, A.JEV_K.restAuth)
        elseif code == "HTTP_429" or code == "HTTP_503" then rest(code, (ra and ra >= 1) and math.min(600, ra) or A.JEV_K.restFail)
        elseif A._jev.failRun >= A.JEV_K.failRun then rest(code, A.JEV_K.restFail) end
        log("Jev reply refused: " .. s(code) .. (err and (" (" .. s(err):sub(1, 60) .. ")") or ""))
        if cb then cb(false, code, meta) end
    end)
    return true
end

-- one decision line for the stats (decisions only: never the player's words)
function A.JevStat(rec) log("STAT " .. jenc(rec)) end

-- ============================================================================ S1: the intent reader + SPEC-JEV-3 order gate
A.JEV_INTENT_V = "jev-intent/2"
A.JEV_INTENT_ORDER_V = "jev-intent-order/1"
local function trim(x) return (s(x):gsub("^%s+", ""):gsub("%s+$", "")) end
function A.JevOrderGateActive(ctx)
    return A.JEV.orderGate ~= false and A.JevActive and A.JevActive("intent")
        and type(ctx) == "table" and s(ctx.npc_owned) == "1" and s(ctx.role) == "captain"
        and not ctx.courier and not ctx._dev
end
A.JEV_ORDER_FAM_CRIT = {
    none = "no ship or fleet order is given",
    basic = "direct ship movement, docking, patrolling, attacking, withdrawing, mining, trading, exploring, following, returning, buying, selling, deploying, or rescuing",
    groups = "ordering a group, squadron, ship class, or subset of the fleet",
    wings = "creating, splitting, organising, or assigning wings or strike groups",
    hold = "holding position, holding ground, guarding, weapons free, or standing by",
    distance = "changing patrol/police/escort distance, radius, or proximity",
    courier = "carrying, relaying, forwarding, or checking a message with another officer or superior",
    search = "searching for missing ships, survivors, escape pods, or what happened",
    resupply = "rearming, restocking, topping up missiles/torpedoes/ammo, repairing, or supply ships",
    formation = "setting or changing fleet formation (wedge, V, line abreast, circle, column)",
    rename = "renaming a ship or changing its callsign",
    salvage = "salvaging wrecks/hulks/debris or escorting/protecting a ship",
    plan = "multi-step operation, sequenced 'then' orders, raid, assault, or campaign plan",
    conditions = "conditional order (if, when, once, until, unless)",
    disband = "disbanding, releasing, dismissing, or letting ships/wings go",
}
-- the reader's own definitions (aic_intent A.INTENT_SYS), as Jev's options
-- jev-intent/2 (#202 benchmark v2): prices asked or turned down are none, veiled threats and threats to own officers are threaten,
-- appeals are persuade, a favour asked after money already given is bribe. Held-out lines: 97% right (v1 89%, the listener 82%).
A.JEV_INTENT_CRIT = {
    none = "questions (including asking what something costs, or about money already paid), turning an offer down or walking away, orders to his own officers (even orders to spread a story or investigate), small talk, reports, thanks, insults that ask for nothing",
    gift = "he gives them something and asks nothing in return (money or goods for their people, station or needs, nothing asked back)",
    bribe = "he offers money or a favour, personally, for something they should not give (secrets, looking away, access, betraying their duty), including asking such a favour right after or because of money he already gave them",
    deal = "an open trade or contract: offering, accepting or counter-offering a price for goods or a service, or ending or pausing a contract with them",
    persuade = "he argues, pleads or appeals (to reason, their interest, their people, honour or shared history) to convince them to do something or change their mind",
    threaten = "he pressures them with harm or consequences, openly or veiled (force, exposure, ruin; to his own officers: relief of command or punishment)",
    claim = "he tells them something as fact that would change their decisions (news, warnings, credentials, who he is); it may be true or a lie",
    poach = "he tries to recruit them away from their employer to work for him",
    unclear = "ONLY when the line honestly reads two different ways and you cannot tell which he means (a veiled threat or a friendly warning; a hint at a bribe or small talk)",
}
-- #278 slice 3 (1214): what one of his own crew hears in the line - is it for them as a person? Measured on 60 lines with the answers
-- agreed first: the word lists 31, Jev 57 (the half kept back: 16 and 27 of 30). The words stay as the fallback.
A.JEV_ABOUT_CRIT = {
    work = "the work: orders, the ship, a station, trade, a fight, the mission, the crew as a whole",
    them = "he asks about them: their life, family, past, tastes, hopes, fears or how they are",
    care = "he is kind to them as a person: thanks, praise, worry, comfort, something done, given or offered for them",
    love = "he speaks of love, attraction, missing them, or the two of them being together",
    hurt = "he insults, belittles, rejects or dismisses them as a person",
    other = "none of these: a greeting, the news, the world, other people, himself",
}
function A.JevAboutWanted(ctx) return type(ctx) == "table" and not ctx.courier and A.IsOwnCrew ~= nil and A.IsOwnCrew(ctx) == true end
-- the answer for this very line, spoken to this very person | nil (Jev off, failed, or another line)
function A.LineAbout(text, ctx)
    local r = A._aboutLine
    if type(r) ~= "table" or r.text ~= trim(text) then return nil end
    if r.target ~= "" and type(ctx) == "table" and s(ctx.target) ~= "" and r.target ~= s(ctx.target) then return nil end
    return r.p
end
-- 1214 (live 1213: broth brought to a tired officer was read as persuading her, the dice failed and she had to refuse it): something
-- said or done for one of his own crew as a person is no attempt to get his way, so there is nothing to roll or to ask back
function A.LineIsFavour(text, ctx)   -- he wants something out of them for himself, however sweetly put
    local p = A.LineAbout(text, ctx)
    return p ~= nil and p.favour ~= nil and p.favour >= 0.65
end
function A.LineIsKindness(text, ctx)
    local p = A.LineAbout(text, ctx)
    -- "I love you. Now lend me fifty thousand credits" is about love too: what he wants for himself is still rolled
    return p ~= nil and (p.care or 0) + (p.love or 0) + (p.them or 0) >= 0.7 and p.favour ~= nil and p.favour < 0.65
end
function A.JevIntentQuestions(ctx, about)
    local q = {
        intent = { type = "choice", criteria = A.JEV_INTENT_CRIT,
            instructions = "The player ('the commander') is speaking to an NPC in a space game. What is he TRYING to do with his latest line? Use the earlier turns only as context." },
        named = { type = "noul", instructions = "Does his latest line, or an earlier turn, name what he wants them to do or give?",
            criteria = { ["true"] = "yes - the thing he wants is named", ["false"] = "no - he presses, pleads or offers without saying what he wants" } },
        asks = { type = "noul", instructions = "Does his latest line ask them for anything - to do, give, tell or allow something?",
            criteria = { ["true"] = "yes - he asks something of them", ["false"] = "no - he asks nothing of them" } },
        sides = { type = "noul", instructions = "Does his latest line ask them to leave their employer, change sides or come to work for him?",
            criteria = { ["true"] = "yes", ["false"] = "no" } },
    }
    if ctx ~= nil and A.JevOrderGateActive and A.JevOrderGateActive(ctx) then
        q.gives_order = {
            type = "noul",
            instructions = "The commander is speaking to his own ship's captain. Does his latest line give, request, hint at, or authorize ANY concrete ship, fleet, squadron, comms/courier, rename, or operational order (even indirectly, politely, or mixed with small talk, thanks, or questions)?",
            criteria = {
                ["true"] = "yes - he wants the captain or ships to take, change, stop, hold, or relay an action (including direct orders like patrol a sector, fly/move, dock, attack, withdraw, hold, buy, sell, deploy, rescue, AND subtle requests like topping off ammo, stripping wrecks, renaming a ship, splitting wings, forwarding a message, or setting/amending a plan)",
                ["false"] = "no - pure status report request, morale check, damage/hull inquiry, greeting, praise, opinion, backstory, lore, complaint, threat/persuasion without a ship order, or a question asking only for information or explanation",
            },
        }
        q.order_family = {
            type = "choice",
            instructions = "If the commander's line gives or hints at a ship/fleet order, which order family fits best? Choose none if no ship order is given.",
            criteria = A.JEV_ORDER_FAM_CRIT,
        }
    end
    if about == true then
        q.about = { type = "choice", criteria = A.JEV_ABOUT_CRIT,
            instructions = "The commander is speaking to a member of his crew aboard his ship. What is his latest line about?" }
        -- 1214: "I love you" is told, "would it be so bad, you and me?" is asked (25 lines: every ask at or over 0.58, the rest at or under 0.27)
        q.courts = { type = "noul", instructions = "The commander is speaking to a member of his crew. Does his latest line ask them, plainly or by a hint, to begin or deepen a romance with him?",
            criteria = { ["true"] = "yes - he asks to court them, to be together or to marry, or hints that he wants an answer to that",
                ["false"] = "no - he tells them what he feels, pays a compliment, does something kind or asks about them, and asks for nothing" } }
        -- 32 lines: kind ones at or under 0.53, self-serving ones (however sweetly put) at or over 0.76
        q.favour = { type = "noul", instructions = "The commander is speaking to a member of his crew. Is he trying to get something out of them that serves him - money, a favour, a secret, a signature, an exception to the rules, their silence or their support - even if he wraps it in kind or loving words?",
            criteria = { ["true"] = "yes - he wants something from them for himself or his plans",
                ["false"] = "no - he is kind to them, tells them what he feels, asks about them as a person, looks after them, or asks only for their company" } }
    end
    return q
end
-- pure: Jev's answers -> the reader's result shape (aic_intent A.IntentParse)
function A.JevIntentResult(ans)
    if type(ans) ~= "table" or type(ans.intent) ~= "table" then return nil end
    local it = s(ans.intent.choice)
    if A.JEV_INTENT_CRIT[it] == nil then return nil end
    local probs, order = ans.intent.probabilities or {}, {}
    for k, p in pairs(probs) do if k ~= "unclear" then order[#order + 1] = { k, tonumber(p) or 0 } end end
    table.sort(order, function(a, b) if a[2] ~= b[2] then return a[2] > b[2] end return a[1] < b[1] end)
    local rd = {}
    if it == "unclear" then
        for i = 1, math.min(2, #order) do if order[i][2] >= 0.1 then rd[#rd + 1] = order[i][1] end end
        if #rd == 0 then rd = { "persuade" } end
    end
    local named = tonumber(ans.named and ans.named.noul) or 1
    local asks = tonumber(ans.asks and ans.asks.noul) or 0
    local sides = tonumber(ans.sides and ans.sides.noul) or 0
    local wants = ""
    if asks >= 0.5 then wants = (sides >= 0.5) and "to work for him (change sides)" or "something of them" end
    local out = { intent = it, readings = rd, readingsText = table.concat(rd, " or "), offers = "", wants = wants,
                  demand = (named < 0.5) and "vague" or "clear", src = "jev",
                  conf = tonumber(ans.intent.confidence), top = order }
    if type(ans.gives_order) == "table" then
        out.givesOrder = tonumber(ans.gives_order.noul)
    end
    if type(ans.order_family) == "table" and A.JEV_ORDER_FAM_CRIT[s(ans.order_family.choice)] ~= nil then
        out.orderFamily = s(ans.order_family.choice)
        out.orderFamilyProbs = ans.order_family.probabilities
    end
    if type(ans.about) == "table" and type(ans.about.probabilities) == "table" then
        out.about = {}
        for k in pairs(A.JEV_ABOUT_CRIT) do out.about[k] = tonumber(ans.about.probabilities[k]) or 0 end
        out.about.ask = tonumber(ans.courts and ans.courts.noul)
        out.about.favour = tonumber(ans.favour and ans.favour.noul)
    end
    return out
end
function A.JevOrderLineClear() A._jevOrderLine = nil end
function A.JevOrderLineRecord(ctx, text, jres)
    local p = (type(jres) == "table") and tonumber(jres.givesOrder) or nil
    local cut = (A.JEV_K and tonumber(A.JEV_K.orderGate)) or 0.25
    A._jevOrderLine = {
        text = trim(text),
        target = s(ctx and ctx.target),
        ship = s(ctx and ctx.npc_shipid),
        p = p,
        isOrder = not (p ~= nil and p < cut),
        family = type(jres) == "table" and s(jres.orderFamily) or nil,
        probs = type(jres) == "table" and jres.orderFamilyProbs or nil,
    }
    return A._jevOrderLine
end
function A.JevOrderGateMatch(text, ctx)
    if not A.JevOrderGateActive(ctx) then return nil end
    local rec = A._jevOrderLine
    if type(rec) ~= "table" or rec.text ~= trim(text) then return nil end
    if rec.target ~= "" and s(ctx.target) ~= "" and rec.target ~= s(ctx.target) then return nil end
    if rec.ship ~= "" and s(ctx.npc_shipid) ~= "" and rec.ship ~= s(ctx.npc_shipid) then return nil end
    local card = type(A._lastCard) == "table" and A._lastCard or nil
    if card and (card.awaitAnswers or card.pendingConfirm or (A.OpChainPendingActive and A.OpChainPendingActive(card, text))) then
        return nil
    end
    return rec
end
function A.JevOrderGateSaysNo(text, ctx)
    local m = A.JevOrderGateMatch(text, ctx)
    return (m ~= nil and m.isOrder == false), m
end
function A.JevOrderGateFamilies(text, ctx)
    local m = A.JevOrderGateMatch(text, ctx)
    if not m or m.isOrder ~= true or type(m.probs) ~= "table" then return nil end
    local scored = {}
    for fam, pRaw in pairs(m.probs) do
        local p = tonumber(pRaw) or 0
        if fam ~= "none" and fam ~= "basic" and A.JEV_ORDER_FAM_CRIT[fam] ~= nil and p >= 0.05 then
            scored[#scored + 1] = { f = fam, s = p }
        end
    end
    table.sort(scored, function(a, b) if a.s ~= b.s then return a.s > b.s end return a.f < b.f end)
    local top3 = {}
    for i = 1, math.min(3, #scored) do top3[i] = scored[i] end
    return top3, m.family
end
-- (ctx, text, history, cb(res | nil, why)) -> true when a request left (cb follows), false when Jev cannot read this line
function A.JevIntentRead(ctx, text, history, cb, opts)
    if type(A.IntentReaderMessages) ~= "function" then return false end
    local okM, msgs = pcall(A.IntentReaderMessages, ctx, text, history)
    if not okM or type(msgs) ~= "table" or type(msgs[2]) ~= "table" then return false end
    local wantOrder = (not (opts and opts.shadow)) and A.JevOrderGateActive(ctx)
    local q = A.JevIntentQuestions(wantOrder and ctx or nil, (not (opts and opts.shadow)) and A.JevAboutWanted(ctx))
    return A.JevDecide(msgs[2].content, q, function(ok, ans, meta)
        local res = ok and A.JevIntentResult(ans) or nil
        local rec = { v = wantOrder and A.JEV_INTENT_ORDER_V or A.JEV_INTENT_V,
                      use = (opts and opts.shadow) and "intent-shadow" or "intent", ok = res ~= nil,
                      code = (not ok) and ans or (res == nil and "JEV_MAP" or nil), secs = meta and meta.secs, cost = meta and meta.cost,
                      joules = meta and meta.joules, transport = meta and meta.transport,
                      tokens = meta and meta.tokens, model = meta and meta.model, own = (s(ctx and ctx.npc_owned) == "1") or nil }
        if res then
            rec.pick, rec.conf, rec.demand = res.intent, res.conf, res.demand
            if res.givesOrder ~= nil then rec.order_p = res.givesOrder end
            if s(res.orderFamily) ~= "" then rec.order_fam = res.orderFamily end
            if res.about then rec.about = s(ans.about.choice) end
            rec.top3 = {}
            for i = 1, math.min(3, #res.top) do rec.top3[i] = res.top[i][1] .. "=" .. string.format("%.2f", res.top[i][2]) end
        end
        if opts and opts.listener then rec.listener = opts.listener end
        A.JevStat(rec)
        if cb then cb(res, res and nil or (ok and "JEV_MAP" or ans)) end
    end, { use = "intent" })
end
-- /dev jev shadow: the listener decides; Jev's reading of the same line is recorded beside it (agreement, for the measurement)
function A.JevShadowRead(ctx, text, history, listenerRes)
    if not A._jevShadow then return false end
    return A.JevIntentRead(ctx, text, history, nil, { shadow = true, listener = listenerRes and s(listenerRes.intent) or "none-read" })
end

-- ============================================================================ S2: promises no order backs (#202)
-- The Commander's own officer has replied and NO ship order went out this turn (the reply path's own test, aic_uix.lua). Jev
-- reads the reply: does he say a ship action is under way or will start now? The word checks (UnbackedClaims, UnissuedShipClaim)
-- know the phrasings of past live cases; Jev reads any wording the words miss (aic_promise.lua runs first for every player). A yes at or above A.JEV_K.promise puts the same "Not done" record
-- under his reply and the same correction in his memory as the word checks do. Headless (#202, 40 officer replies with no order
-- behind them): the word checks caught 1 of 18 promises, Jev 15 of 18; neither raised a false notice on the 22 that promised nothing.
A.JEV_PROMISE_V = "jev-promise/1"
-- A.JEV_K.promise is initialized in A.JEV_K above (preserve line 360 below for jevgate_test probe).
if A.JEV.promise == nil then A.JEV.promise = true end -- JEV CHECKS YOUR OFFICERS' PROMISES
A.JEV_PROMISE_Q = {
    claims_act = { type = "noul",
        instructions = "The commander's own officer has just replied. Does the officer's reply say that he or his ship has just started, or will now"
            .. " start, a concrete ship action (moving, docking, attacking, buying, selling, sending a message, deploying, scouting, mining,"
            .. " escorting) without waiting for anything more from the commander?",
        criteria = { ["true"] = "yes - a new ship action is under way or promised now",
            ["false"] = "no - a question, a refusal, advice, an opinion, a report of earlier or ongoing work, or an action that waits on"
                .. " a condition, his word or a choice" } },
}
-- the record and the correction are aic_promise.lua's, shared with the built-in word check (PROMISE-1)
local function shownReply(name, reply) return A.PromiseShown(name, reply) end
function A.JevPromiseNote(ctx, card, reply, row) return A.PromiseNote(ctx, card, reply, row, "jev") end
-- (ctx, card, the Commander's line, the officer's reply) -> true when Jev was asked. Called only when no ship order went out.
function A.JevPromiseCheck(ctx, card, text, reply)
    if not (A.JevActive and A.JevActive("promise")) then return false end
    if s(reply) == "" or not (A.ShipOrderSpeaker and A.ShipOrderSpeaker(ctx)) then return false end
    if type(card) == "table" and card._confirmedNow then return false end   -- a held order he confirmed this turn went out
    local name = s(ctx.target)
    local state = "A space game. The commander spoke to his own ship's officer.\nThe commander: " .. s(text):sub(1, 400)
        .. "\nThe officer's reply: " .. s(reply):sub(1, 700)
    return A.JevDecide(state, A.JEV_PROMISE_Q, function(ok, ans, meta)
        local p = ok and type(ans) == "table" and ans.claims_act and tonumber(ans.claims_act.noul) or nil
        local hit = p ~= nil and p >= A.JEV_K.promise
        local shown   -- true / false / nil: never through and-or (false would read as nil, the chat closed)
        if hit then shown = shownReply(name, reply) end
        A.JevStat({ v = A.JEV_PROMISE_V, use = "promise", ok = p ~= nil, code = (not ok) and ans or nil, p = p, hit = hit or nil,
                    shown = (shown == nil) and "closed" or shown, secs = meta and meta.secs, cost = meta and meta.cost,
                    joules = meta and meta.joules, transport = meta and meta.transport,
                    tokens = meta and meta.tokens, model = meta and meta.model })
        if not hit then return end
        if shown == true then A.JevPromiseNote(ctx, card, reply, true)
        elseif shown == nil then A.JevPromiseNote(ctx, card, reply, false)
        elseif A.ChannelRecordLater then
            -- not drawn yet: the record waits for his reply and is written only if that reply is the one Jev read
            A.ChannelRecordLater("", function()
                if shownReply(name, reply) == true then A.JevPromiseNote(ctx, card, reply, true) end
                return false
            end)
        end
    end, { use = "promise" })
end

-- ============================================================================ S3: #219 (JEV-2.2) bounded manager emergence
A.JEV_EMERGENCE_V = "jev-emergence/1"
function A.JevEmergenceMode()
    if not (A.JevActive and A.JevActive("emergence")) then return 0 end
    local m = math.floor(tonumber(A.JEV.emergence) or 0)
    if m < 0 then return 0 elseif m > 2 then return 2 end
    return m
end
function A.JevEmergenceEligible(actor, avail)
    if type(actor) ~= "table" or actor.isManager ~= true or actor.isPlayerFaction == true
        or s(actor.fac):lower() == "player" or trim(actor.stationId) == "" then
        return false
    end
    local hasProtect, hasHold = false, false
    for _, v in ipairs(type(avail) == "table" and avail or {}) do
        if type(v) == "table" then
            if v.id == "call_for_protection" then hasProtect = true end
            if v.id == "hold_position_reasoned" then hasHold = true end
        end
    end
    return hasProtect and hasHold
end
-- #278: a pick is charged to Jev's own allowance (category jev). The category the decision belongs to still rules: held in SETTINGS,
-- nothing is decided. -> ticket | nil, why, stop (stop = the player holds this kind of decision; else the model may still take it)
function A.JevTicket(cat, what, maxTokens, site)
    local c = type(A.LLM_CAT) == "table" and A.LLM_CAT[s(cat)] or nil
    if c and not c.exempt and A.LlmRate and (tonumber(A.LlmRate(s(cat))) or 0) <= 0 then return nil, (A.LlmHeldWhy and A.LlmHeldWhy(s(cat)) or "this category is held in SETTINGS"), true end
    local t = A.LlmAllow and A.LlmAllow("jev", { what = s(what), max_tokens = maxTokens, site = site }) or {}
    if type(t) == "table" and t.held then return nil, s(t.held), false end
    return t
end
function A.JevEmergenceDecide(actor, ev, drives, cat, modeTag, cb)
    if A.JevEmergenceMode() == 0 or type(actor) ~= "table" or type(ev) ~= "table" then return false end
    local cname = s(cat) ~= "" and s(cat) or "economy"
    local ticket, why, stop = A.JevTicket(cname, actor.id or actor.stationId, 700, "jev_emergence")
    if not ticket then
        if not stop then return false end
        if cb then cb(false, nil, "held:" .. why) end
        return true
    end
    local name = s(actor.name ~= "" and actor.name or actor.role)
    local fac = s(actor.fac)
    local sector = s(ev.where ~= "" and ev.where or actor.sector)
    local station = s(actor.station ~= "" and actor.station or actor.stationId)
    local evWhat = s(ev.what ~= "" and ev.what or (s(ev.type) .. " near " .. sector))
    local drText = (A.EmergenceDrivesPrompt and type(drives) == "table") and A.EmergenceDrivesPrompt(drives, actor) or ""
    local state = string.format(
        "Station manager %s (%s) stationed at %s in sector %s.\nEvent: %s\n%s\nDecision stakes: Calling for protection dispatches a formal distress request to %s's military operations planner (if warships can spare, else refused/no answer) and puts an 1800s protection-call cooldown on this sector. Holding position takes no fleet action now.",
        name, fac, station, sector, evWhat, drText, fac
    )
    local q = {
        protect_call = {
            type = "choice",
            instructions = "Given only what this station manager knows, their personality/nerve/duty/suspicion, recent repeated holds, grudges, and duties, which response fits best now?",
            criteria = {
                call_for_protection = "Escalate now: call on the realm's operations planner for warship protection in this sector (incurs 1800s cooldown)",
                hold_position_reasoned = "Hold locally with a factual reason and avoid calling realm warships for unconfirmed or minor risk",
            },
        },
    }
    local sent = A.JevDecide(state, q, function(ok, ans, meta)
        local a = ok and type(ans) == "table" and ans.protect_call or nil
        local choice = type(a) == "table" and s(a.choice) or ""
        -- Player2 jev-1.14.0 reports top1-top2 margin in a.confidence; gate cutoffs strictly on probabilities[choice].
        local prob = (type(a) == "table" and type(a.probabilities) == "table" and tonumber(a.probabilities[choice])) or 0
        local conf = (type(a) == "table" and tonumber(a.confidence)) or 0
        local cut = (A.JEV_K and tonumber(A.JEV_K.emergence)) or 0.60
        local validChoice = (choice == "call_for_protection" or choice == "hold_position_reasoned")
        local abstain = validChoice and prob < cut
        local pass = ok and validChoice and not abstain
        A.JevStat({
            v = A.JEV_EMERGENCE_V, use = "emergence", mode = s(modeTag), ok = pass,
            code = (not ok) and s(ans) or ((not validChoice) and "JEV_MAP" or (abstain and "ABSTAIN" or nil)),
            pick = validChoice and choice or nil, prob = validChoice and prob or nil, conf = validChoice and conf or nil,
            abstain = abstain or nil, secs = meta and meta.secs, cost = meta and meta.cost,
            joules = meta and meta.joules, transport = meta and meta.transport,
            tokens = meta and meta.tokens, model = meta and meta.model,
        })
        local why = (choice == "hold_position_reasoned")
            and "manager elects local hold over escalating to realm fleet on current evidence"
            or ("sector threat warrants realm protection (" .. sector .. ")")
        if pass then
            if cb then cb(true, { verb = choice, prob = prob, conf = conf, reason = why }, nil) end
            return
        end
        if cb then cb(false, (ok and abstain) and { verb = choice, prob = prob, conf = conf, reason = why, unsure = true } or nil, abstain and "abstain_low_prob" or s(ans)) end
    end, { use = "emergence", cat = "jev", bg = true, ticket = ticket })
    if not sent then
        if A.LlmRelease and ticket.id then A.LlmRelease(ticket, "jev_not_sent") end
        return false
    end
    return true
end

-- ============================================================================ S3b: Phase 2b calibrated AI warship captain tactical emergence
A.JEV_EMERGENCE_CAP_V = "jev-emergence-cap/2"   -- 2: the odds are in the state (#278)
local function jtrim(x) return s(x):match("^%s*(.-)%s*$") end
local function jevChoicePick(a)
    local ch = type(a) == "table" and s(a.choice) or ""
    local p = (ch ~= "" and type(a.probabilities) == "table" and tonumber(a.probabilities[ch])) or 0
    local c = (type(a) == "table" and tonumber(a.confidence)) or 0
    return ch, p, c
end
local function jevHoldOrTicket(cat, what, maxTokens, site, cb, args4)
    local t = A.LlmAllow and A.LlmAllow(cat, { what = s(what), max_tokens = maxTokens, site = site }) or {}
    if type(t) == "table" and t.held then
        if cb then
            if args4 then cb(false, nil, nil, "held:" .. s(t.held)) else cb(false, nil, "held:" .. s(t.held)) end
        end
        return nil, true
    end
    return t, false
end
function A.JevEmergenceCaptainEligible(actor, avail)
    if type(actor) ~= "table" or actor.aiShip ~= true or actor.isPlayerFaction == true
        or s(actor.fac):lower() == "player" or jtrim(actor.shipId) == "" then
        return false
    end
    local hasIntercept, hasDefend, hasWithdraw, hasHold = false, false, false, false
    for _, v in ipairs(type(avail) == "table" and avail or {}) do
        if type(v) == "table" then
            if v.id == "ai_intercept" then hasIntercept = true end
            if v.id == "ai_defend_post" then hasDefend = true end
            if v.id == "ai_withdraw" then hasWithdraw = true end
            if v.id == "hold_position_reasoned" then hasHold = true end
        end
    end
    return (hasIntercept or (A.EmergenceOnlyCommanders ~= nil and A.EmergenceOnlyCommanders(actor))) and hasDefend and hasWithdraw and hasHold
end
function A.JevEmergenceCaptainDecide(actor, ev, drives, cat, modeTag, cb)
    if A.JevEmergenceMode() == 0 or type(actor) ~= "table" or type(ev) ~= "table" then return false end
    local cname = s(cat) ~= "" and s(cat) or "fire"
    local ticket, tWhy, stop = A.JevTicket(cname, actor.id or actor.shipId, 700, "jev_emergence_cap")
    if not ticket then
        if not stop then return false end
        if cb then cb(false, nil, "held:" .. tWhy) end
        return true
    end
    local state, q, sector, hullPct, band = A.JevCaptainAsk(actor, ev, drives)
    local sent = A.JevDecide(state, q, function(ok, ans, meta)
        local a = ok and type(ans) == "table" and ans.cap_action or nil
        local choice, prob, conf = jevChoicePick(a)
        local cut = (A.JEV_K and tonumber(A.JEV_K.emergenceCap)) or 0.50
        local validChoice = (choice == "ai_intercept" or choice == "ai_defend_post"
            or choice == "ai_withdraw" or choice == "hold_position_reasoned")
        local abstain = validChoice and prob < cut
        local pass = ok and validChoice and not abstain
        A.JevStat({
            v = A.JEV_EMERGENCE_CAP_V, use = "emergence-cap", mode = s(modeTag), ok = pass,
            code = (not ok) and s(ans) or ((not validChoice) and "JEV_MAP" or (abstain and "ABSTAIN" or nil)),
            pick = validChoice and choice or nil, prob = validChoice and prob or nil, conf = validChoice and conf or nil,
            abstain = abstain or nil, secs = meta and meta.secs, cost = meta and meta.cost,
            joules = meta and meta.joules, transport = meta and meta.transport,
            tokens = meta and meta.tokens, model = meta and meta.model,
        })
        local why
        if validChoice then
            if choice == "ai_intercept" then
                why = "moving to intercept hostiles sighted in " .. sector
            elseif choice == "ai_defend_post" then
                why = "holding sector post in " .. sector .. " against intruders"
            elseif choice == "ai_withdraw" then
                why = (hullPct ~= nil and hullPct <= 45)
                    and "hull compromised; pulling back to safer realm space"
                    or (((band == "OUTGUNNED" or band == "OVERMATCHED") and "outmatched in " or "pulling back from ") .. sector .. "; withdrawing to regroup")
            else
                why = "maintaining current watch in " .. sector .. " on present reports"
            end
        end
        if pass then
            if cb then cb(true, { verb = choice, prob = prob, conf = conf, reason = why }, nil) end
            return
        end
        if cb then cb(false, (ok and abstain) and { verb = choice, prob = prob, conf = conf, reason = why, unsure = true } or nil, abstain and "abstain_low_prob" or s(ans)) end
    end, { use = "emergence-cap", cat = "jev", bg = true, ticket = ticket })
    if not sent then
        if A.LlmRelease and ticket.id then A.LlmRelease(ticket, "jev_not_sent") end
        return false
    end
    return true
end
-- pure: what Jev is told and asked for one captain -> state, questions, sector, hull, strength band
function A.JevCaptainAsk(actor, ev, drives)
    local name = s(actor.name ~= "" and actor.name or actor.role)
    local fac = s(actor.fac)
    local sector = s(ev.where ~= "" and ev.where or actor.sector)
    local shipName = s(actor.ship ~= "" and actor.ship or (actor.shipName ~= "" and actor.shipName or actor.shipId))
    local clsTxt = jtrim(actor.shipClass) ~= "" and (jtrim(actor.shipClass) .. "-class ") or ""
    local hullPct = tonumber(actor.hullPct)
    local shldPct = tonumber(actor.shieldPct)
    local hullLine = (hullPct ~= nil and string.format("hull %d%%", math.floor(hullPct)) or "hull unknown")
        .. (shldPct ~= nil and string.format(", shield %d%%", math.floor(shldPct)) or "")
    local evWhat = s(ev.what ~= "" and ev.what or (s(ev.type) .. " near " .. sector))
    local drText = (A.EmergenceDrivesPrompt and type(drives) == "table") and A.EmergenceDrivesPrompt(drives, actor) or ""
    local odds = A.EmergenceOddsLine and A.EmergenceOddsLine(actor) or ""
    local band = A.EmergenceOddsBand and A.EmergenceOddsFresh and A.EmergenceOddsBand(A.EmergenceOddsFresh(actor)) or nil
    local state = string.format(
        "AI warship captain %s (%s) commanding %s%s (%s, %s) in sector %s.\nEvent: %s\n%s%s\nTactical stakes: ai_intercept sends your ship to attack hostiles here; ai_defend_post holds a 20 km defensive post in this sector; ai_withdraw retreats through a gate only if outmatched or badly damaged; hold_position_reasoned keeps current watch without changing ship orders for minor or distant rumours.",
        name, fac, clsTxt, shipName, s(actor.shipId), hullLine, sector, evWhat, (odds ~= "") and (odds .. "\n") or "", drText
    )
    local q = {
        cap_action = {
            type = "choice",
            instructions = "Decide this warship captain's tactical action given ship class, hull/shield state, local threat severity, personality/nerve/caution, recent holds, and duty.",
            criteria = {
                ai_intercept = "Close with and attack hostile ships in this sector when fighting strength and hull justify engaging",
                ai_defend_post = "Hold current post in this sector and engage hostiles within 20 km",
                ai_withdraw = "Pull back through a gate to safer realm space because the ship is badly damaged or faces overwhelming force",
                hold_position_reasoned = "Keep current orders with no maneuver now when the report is minor, unconfirmed, or outside tactical concern",
            },
        },
    }
    if A.EmergenceOnlyCommanders and A.EmergenceOnlyCommanders(actor) then q.cap_action.criteria.ai_intercept = nil end   -- as his menu
    return state, q, sector, hullPct, band
end

-- ============================================================================ S3c: #277 the player's own captains, on a contact turn
A.JEV_SA_V = "jev-sa/1"
-- (T: an aic_sa turn, cb(ok, course id, why)) -> true when a request went out (cb follows), false when none did
function A.JevSaChoose(T, modeTag, cb)
    if A.JevEmergenceMode() == 0 or type(T) ~= "table" or type(T.opts) ~= "table" or #T.opts < 2 then return false end
    local crit = {}
    for _, o in ipairs(T.opts) do
        crit[s(o.id)] = (s(o.text) ~= "" and s(o.text) or s(o.words)) .. ((o.rec and s(o.text) == "") and " (needs his superior's approval)" or "")   -- live 1204: the bare label ("stand on") told it nothing
    end
    local d = T.d
    local ticket = A.JevTicket("fire", d.tok, 700, "jev_sa")
    if not ticket then return false end
    local intent = type(T.intent) == "table" and T.intent or {}
    local state = "Officer of the player's fleet: " .. s(d.by) .. ". Standing intent: " .. s(intent.mission) .. ", rules of engagement: " .. s(intent.roe)
        .. ".\n" .. (T.underFire and "His ships are under fire.\n" or "") .. s(T.block):sub(1, 6000)
        .. ((type(d.request) == "table" and s(d.request.words) ~= "") and ("\nAsked of him by " .. s(d.request.from) .. ": " .. s(d.request.words)) or "")
    local q = { course = { type = "choice", criteria = crit,
        instructions = "Choose the course this officer takes now, from the facts, his orders and his character. Acting comes first; asking or standing on needs a cause in the facts." } }
    local sent = A.JevDecide(state, q, function(ok, ans, meta)
        local a = ok and type(ans) == "table" and ans.course or nil
        local pick, prob, conf = jevChoicePick(a)
        local valid = pick ~= "" and crit[pick] ~= nil
        -- live 1204: of two courses one always has half (0.51 to 0.49 was taken): a near tie is unsure too
        local second = 0
        for k, p in pairs((valid and type(a.probabilities) == "table") and a.probabilities or {}) do if k ~= pick then second = math.max(second, tonumber(p) or 0) end end
        local abstain = valid and (prob < ((A.JEV_K and tonumber(A.JEV_K.saCourse)) or 0.50) or (prob - second) < ((A.JEV_K and tonumber(A.JEV_K.saMargin)) or 0.10))
        local pass = ok == true and valid and not abstain
        A.JevStat({ v = A.JEV_SA_V, use = "sa-course", mode = s(modeTag), ok = pass,
            code = (not ok) and s(ans) or ((not valid) and "JEV_MAP" or (abstain and "ABSTAIN" or nil)),
            pick = valid and pick or nil, prob = valid and prob or nil, conf = valid and conf or nil, abstain = abstain or nil,
            secs = meta and meta.secs, cost = meta and meta.cost, joules = meta and meta.joules, transport = meta and meta.transport,
            tokens = meta and meta.tokens, model = meta and meta.model })
        cb(pass, pass and pick or nil, (not pass) and (abstain and "Jev was not sure" or "Jev gave no answer") or nil)
    end, { use = "sa-course", cat = "jev", bg = true, ticket = ticket })
    if not sent then
        if A.LlmRelease and ticket.id then A.LlmRelease(ticket, "jev_not_sent") end
        return false
    end
    return true
end

-- ============================================================================ S4: held-report routing (aic_reportcomms)
A.JEV_COMMS_V = "jev-comms/1"
function A.JevReportCommsActive()
    return A.JEV.comms ~= false and A.JevActive and A.JevActive("comms")
end
function A.JevReportComms(h, cb)
    if not A.JevReportCommsActive() or type(h) ~= "table" or s(h.key) == "" then return false end
    local cands = type(h.cands) == "table" and h.cands or {}
    if h.noReturn and #cands == 0 then return false end
    local crit = {
        hold = "Best for routine/non-urgent reports when no spare courier fits, or when pulling your own ship off post is worse than waiting: keep the report aboard until back in comms range",
    }
    if not h.noReturn then
        crit["return"] = "Only when the report is urgent/critical and worth pulling your own ship off its current post immediately to fly back to the commander in " .. s(h.psector)
    end
    local candsDesc, byCourierKey = {}, {}
    for _, x in ipairs(cands) do
        local key = "courier_" .. s(x.id)
        byCourierKey[key] = s(x.id)
        crit[key] = "Send " .. s(x.id) .. " (" .. s(x.ship) .. ", pilot " .. s(x.pilot) .. ") as courier to carry the report (fast scouts are preferred over slow freighters; that pilot learns its contents and leaves current duty)"
        candsDesc[#candsDesc + 1] = s(x.id) .. " " .. s(x.ship) .. " (pilot " .. s(x.pilot) .. ")"
    end
    local ticket = A.LlmAllow and A.LlmAllow("reports", { what = s(h.key), max_tokens = 600, site = "jev_comms" }) or {}
    if ticket.held then
        if cb then cb(false, nil, nil, "held:" .. s(ticket.held)) end
        return true
    end
    local state = "You are " .. s(h.officer) .. ", commanding " .. s(h.ship) .. " in " .. s(h.sector)
        .. ". Commander is in " .. s(h.psector) .. ", out of comms range.\n"
        .. "Report" .. (h.high and " (URGENT)" or " (routine)") .. ": " .. s(h.title) .. " - " .. s(h.body) .. "\n"
        .. "Hostiles in sector: " .. s((h.hostn ~= nil and h.hostn ~= "") and h.hostn or "0") .. "\n"
        .. "Can leave post in person: " .. (h.noReturn and "NO (pinned/damaged, must wait or use courier)" or "YES") .. "\n"
        .. "Free pilots available for courier: " .. ((#candsDesc > 0) and table.concat(candsDesc, "; ") or "none")
    local q = {
        route = {
            type = "choice",
            instructions = "Decide how this out-of-comms officer should handle this report given urgency, sector hostiles, whether their own ship can leave, and available couriers.",
            criteria = crit,
        },
    }
    local sent = A.JevDecide(state, q, function(ok, ans, meta)
        local a = ok and type(ans) == "table" and ans.route or nil
        local choice = type(a) == "table" and s(a.choice) or ""
        local prob = (type(a) == "table" and type(a.probabilities) == "table" and tonumber(a.probabilities[choice])) or 0
        local conf = (type(a) == "table" and tonumber(a.confidence)) or 0
        local minProb = (not h.high and choice == "return")
            and ((A.JEV_K and tonumber(A.JEV_K.commsReturnRoutine)) or 0.85)
            or ((A.JEV_K and tonumber(A.JEV_K.comms)) or 0.70)
        local ch, cid = nil, ""
        if choice == "hold" then ch = "hold"
        elseif choice == "return" and not h.noReturn then ch = "return"
        elseif byCourierKey[choice] then ch, cid = "courier", byCourierKey[choice] end
        local abstain = (ch ~= nil) and prob < minProb
        local pass = ok and ch ~= nil and not abstain
        A.JevStat({
            v = A.JEV_COMMS_V, use = "comms", ok = pass,
            code = (not ok) and s(ans) or ((not ch) and "JEV_MAP" or (abstain and "ABSTAIN" or nil)),
            pick = ch and choice or nil, prob = ch and prob or nil, conf = ch and conf or nil,
            abstain = abstain or nil, secs = meta and meta.secs, cost = meta and meta.cost,
            joules = meta and meta.joules, transport = meta and meta.transport,
            tokens = meta and meta.tokens, model = meta and meta.model,
        })
        if pass then
            if cb then cb(true, ch, cid, string.format("jev decision (p=%.2f)", prob)) end
            return
        end
        if cb then cb(false, nil, nil, abstain and "abstain" or s(ans)) end
    end, { use = "comms", cat = "reports", bg = true, ticket = ticket })
    if not sent then
        if A.LlmRelease and ticket.id then A.LlmRelease(ticket, "jev_not_sent") end
        return false
    end
    return true
end

-- ============================================================================ S5: Phase 2b war-need supplier picker (aic_warneed chooseSupplier)
A.JEV_WARNEED_V = "jev-warneed/1"
function A.JevWarNeedActive()
    return A.JEV.warNeed ~= false and A.JevActive and A.JevActive("warNeed")
end
function A.JevWarNeedSupplier(p, list, cb, extTicket)
    if not A.JevWarNeedActive() or type(p) ~= "table" or type(list) ~= "table" or #list < 2 then return false end
    local function realmText(nm, fid, fallback)
        if A.FacDisplay then return A.FacDisplay(nm, fid, fallback) end
        local n = jtrim(nm)
        return (n ~= "") and n or fallback
    end
    local ename = realmText(p.ename, p.enemy, "the enemy")
    local byId, lines, crit, order = {}, {}, {}, {}
    for _, c in ipairs(list) do
        local id = type(c) == "table" and jtrim(c.id) or ""
        if id ~= "" and byId[id] == nil then
            byId[id] = c
            order[#order + 1] = id
            local supName = realmText(c.name, id, (id == "player") and "the player" or "an allied realm")
            lines[#lines + 1] = A.WarSupplierLine and A.WarSupplierLine(c, ename)
                or string.format("- %s = %s (rel %+.2f, rel_enemy %+.2f, %d free, %d caught)",
                    id, supName, tonumber(c.rel) or 0, tonumber(c.rele) or 0, tonumber(c.free) or 0, tonumber(c.caught) or 0)
            crit[id] = (id == "player")
                and ("Ask " .. supName .. " (independent captain) rather than a foreign realm")
                or ("Ask " .. supName .. " for warships (" .. tostring(tonumber(c.free) or 0) .. " free, relation "
                    .. string.format("%+.2f", tonumber(c.rel) or 0) .. ")")
        end
    end
    if #order < 2 then return false end
    local ownsTicket = (type(extTicket) ~= "table")
    local ticket, wasHeld
    if not ownsTicket then
        ticket, wasHeld = extTicket, false
    else
        ticket, wasHeld = jevHoldOrTicket("economy", s(p.fac), 700, "jev_warneed", cb, true)
    end
    if wasHeld then return true end
    local facts = A.WarNeedFacts and A.WarNeedFacts(p) or ("War against " .. ename)
    local deals = A.WarDealsFor and jtrim(A.WarDealsFor(p.fac)) or ""
    local state = string.format(
        "You speak for %s's leadership.\nFACT (from the engine): %s.\nCandidates that could give warships:\n%s%s",
        realmText(p.fname, p.fac, "your faction"),
        facts,
        table.concat(lines, "\n"),
        deals ~= "" and ("\n" .. deals) or ""
    )
    local q = {
        supplier = {
            type = "choice",
            instructions = "Choose ONE party to ask for warships based on relations/trust, ties to the enemy, free warship supply, recent caught spies, and prior deal history.",
            criteria = crit,
        },
    }
    local sent = A.JevDecide(state, q, function(ok, ans, meta)
        local a = ok and type(ans) == "table" and ans.supplier or nil
        local choice, prob, conf = jevChoicePick(a)
        local picked = (choice ~= "") and byId[choice] or nil
        local cut = (A.JEV_K and tonumber(A.JEV_K.warNeed)) or 0.55
        local abstain = (picked ~= nil) and prob < cut
        local pass = ok and picked ~= nil and not abstain
        A.JevStat({
            v = A.JEV_WARNEED_V, use = "warneed", ok = pass,
            code = (not ok) and s(ans) or ((not picked) and "JEV_MAP" or (abstain and "ABSTAIN" or nil)),
            pick = picked and choice or nil, prob = picked and prob or nil, conf = picked and conf or nil,
            abstain = abstain or nil, secs = meta and meta.secs, cost = meta and meta.cost,
            joules = meta and meta.joules, transport = meta and meta.transport,
            tokens = meta and meta.tokens, model = meta and meta.model,
        })
        if pass then
            if not ownsTicket and A.BudgetFinish and ticket.id then pcall(A.BudgetFinish, ticket) end
            local why = (choice == "player")
                and "We turn to you as an independent captain with a ship to spare."
                or ("Your fleet can spare a warship while our war with " .. ename .. " presses.")
            if cb then cb(true, choice, why, nil) end
            return
        end
        if not ownsTicket and type(ticket) == "table" then ticket._jevFallback = true end
        if cb then cb(false, nil, nil, abstain and "abstain" or s(ans)) end
    end, { use = "warneed", cat = "economy", bg = true, ticket = ticket, deferFinish = (not ownsTicket) })
    if not sent then
        if ownsTicket and A.LlmRelease and ticket.id then A.LlmRelease(ticket, "jev_not_sent") end
        return false
    end
    return true
end

log("aic_jev.lua loaded")
