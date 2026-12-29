-- aic_hubframe.lua - UI-16 THE HUB FRAME'S STATUS BAR (the approved "AiLive UI - Every Screen" canvas, Shell board).
-- Who reads it: hub.display (aic_hub.lua) draws its title row from A.HubBarRead(); the player reads it above every tab.
-- Every cell comes from a real owner, never an invented figure:
--   * who and where: the player's name (C.GetPlayerName), credits (GetPlayerMoney - the engine's own account), the sector the
--     player is in (GetContextByClass(player, "sector")) and the game date (Helper.convertGameTimeToXTimeString, as vanilla's
--     menus write it);
--   * THINKING: the galaxy's tokens charged or reserved in the credited real hour (A.BudgetWindowUsed - the request governor's
--     own meter, aic_budget.lua) against the allowance chosen in SETTINGS (A.LLM_BUDGET.HOUR; 0 = no shared limit), and AWAY
--     while the governor holds the away profile. Your own talk is not in it (the governor counts it apart);
--   * the service: the conversation service's last health answer (A._player2Heartbeat.status, written by the heartbeat in
--     aic_uix.lua), its out-of-credit hold (A._llmSvc.exhausted, HTTP 402) and its busy wait (A._llmSvc.pauseUntil, HTTP 429).
--     A backend with no health check is named, never called ready.
-- SETTINGS > OTHER > INTERFACE "Hub status bar": FULL (default) / AILIVE ONLY (thinking and the service - X4 already shows your
-- credits and place) / OFF (the old title row: AiLive and CLOSE).
AI_Influence = AI_Influence or {}
local A = AI_Influence
A.HUBBAR = A.HUBBAR or { mode = 1 }
A.HUBBAR.STALE = 300   -- real seconds: a health answer older than this is not news of the service now

local function num(x) return tonumber(x) or 0 end

-- 12 / 950 / 12k / 250k / 1.5M - the allowance rows speak in thousands, so the bar does too
function A.HubBarTokens(n)
    n = math.max(0, math.floor(num(n)))
    if n < 1000 then return tostring(n) end
    if n < 1000000 then return tostring(math.floor(n / 1000 + 0.5)) .. "k" end
    return string.format("%.1fM", n / 1000000)
end

-- THINKING: { text, frac (nil = no limit), col = ok / warn / bad / muted }
function A.HubThink(used, cap, away)
    used, cap = math.max(0, num(used)), math.max(0, num(cap))
    local tail = away and " - AWAY" or ""
    if cap <= 0 then
        return { text = A.HubBarTokens(used) .. " this hour - no shared limit" .. tail, col = "muted" }
    end
    local frac = used / cap
    local col = (frac >= 1 and "bad") or (frac >= 0.75 and "warn") or "ok"
    local text = A.HubBarTokens(used) .. " / " .. A.HubBarTokens(cap) .. " this hour"
    if frac >= 1 then text = text .. " - the galaxy waits" end
    return { text = text .. tail, frac = math.min(1, frac), col = col }
end

-- the service: { text, col }. be = ActiveBackend(); hb = the heartbeat's record; svc = the governor's service state; now = real s
function A.HubService(be, hb, svc, now, name)
    be, hb, svc, now = be or {}, hb or {}, svc or {}, num(now)
    name = string.upper(tostring(name or be.provider or "SERVICE"))
    if svc.exhausted then return { text = name .. " ACCOUNT SPENT", col = "bad" } end
    if num(svc.pauseUntil) > now then return { text = name .. " BUSY - WAITING", col = "warn" } end
    if be.provider ~= "player2" or be.auth ~= "player2" then return { text = name, col = "muted" } end
    local st = tonumber(hb.status)
    if not st or now - num(hb.at) > A.HUBBAR.STALE then return { text = name .. " - CHECKING", col = "muted" } end
    if st == 200 then return { text = name .. " READY", col = "ok" } end
    return { text = name .. " NOT ANSWERING", col = "bad" }
end

-- the bar from what was read: nil when the setting is OFF (the caller draws the old title row)
-- CLAUDE QOL-COST-1 (Ken 2026-11-21 approved; Nexus players: "Player2 burns credits fast"): what the last real hour cost, in the
-- service's own money, in the meter's column (empty when there is no shared limit). OpenRouter reports each reply's cost
-- (aic_http -> A.OR_SPEND); a service that reports no money shows nothing rather than a guess. Live 791: appended to THINKING it
-- was cut to "809k this hour - no sha..."; live 792: beside the service it was cut to "OPENROUTER <$0.0...", and right after a
-- UI load (the record starts empty) it said under a cent for an hour that had used 530k tokens. Now: nothing until a reply is
-- seen; "$0.12" while the record is younger than an hour (the tip says since when); "$0.42/h" once it covers the whole hour.
-- pure: be = ActiveBackend(); spend = { { t, c } }; now = real seconds; from = when the record began -> text, tip | nil
function A.HubBarCost(be, spend, now, from)
    if type(be) ~= "table" or be.provider ~= "openrouter" then return nil end
    now = num(now)
    local sum, n = 0, 0
    for _, e in ipairs(type(spend) == "table" and spend or {}) do
        if type(e) == "table" and num(e.t) >= now - 3600 then sum, n = sum + math.max(0, num(e.c)), n + 1 end
    end
    if n == 0 then return nil end
    local money = (sum < 0.005) and "<$0.01" or string.format("$%.2f", sum)
    local reply = n .. ((n == 1) and " reply" or " replies")
    if from ~= nil and now - num(from) < 3600 then
        local mins = math.max(1, math.floor((now - num(from)) / 60 + 0.5))
        return money, "What " .. reply .. " cost on your OpenRouter account since the interface loaded " .. mins
            .. " min ago, as OpenRouter reports each reply's cost."
    end
    return money .. "/h", "What " .. reply .. " in the last real hour cost on your OpenRouter account, as OpenRouter reports each reply's cost."
end

-- env: mode, name, money (number), sector, date, used, cap, away, be, hb, svc, now, svcName, fmtMoney (function), cost (text)
function A.HubBar(env)
    env = env or {}
    local mode = num(env.mode) > 0 and num(env.mode) or 1
    if mode == 3 then return nil end
    local think = A.HubThink(env.used, env.cap, env.away)
    local bar = { think = think, service = A.HubService(env.be, env.hb, env.svc, env.now, env.svcName), who = {} }
    if type(env.cost) == "string" and env.cost ~= "" then bar.cost = { text = env.cost, tip = env.costTip, col = "muted" } end   -- QOL-COST-1
    if mode == 1 then
        if env.name and env.name ~= "" then bar.who[#bar.who + 1] = { text = env.name, col = "value" } end
        if env.money then
            local ok, m = pcall(env.fmtMoney or tostring, env.money)
            bar.who[#bar.who + 1] = { text = (ok and m or tostring(env.money)) .. " Cr", col = "value" }
        end
        local place = (env.date and env.date ~= "") and env.date or nil
        if env.sector and env.sector ~= "" then place = place and (place .. " - " .. env.sector) or env.sector end
        if place then bar.who[#bar.who + 1] = { text = place, col = "muted" } end
        -- 888 the command plate (Ken chose A): each part by name, so a missing one leaves its own plate out
        bar.name = (env.name and env.name ~= "") and env.name or nil
        bar.money = bar.who[(bar.name and 2) or 1] and env.money and bar.who[(bar.name and 2) or 1].text or nil
        bar.date = (env.date and env.date ~= "") and env.date or nil
        bar.sector = (env.sector and env.sector ~= "") and env.sector or nil
    end
    return bar
end

-- the engine reads, each on its own guard: a read that fails leaves its cell out, it never takes the bar down
local okF, ffi = pcall(require, "ffi")
local C = okF and ffi and ffi.C or {}
if okF and ffi then
    pcall(function() ffi.cdef[[ const char* GetPlayerName(void); ]] end)
    pcall(function() ffi.cdef[[ UniverseID GetPlayerID(void); ]] end)
    pcall(function() ffi.cdef[[ UniverseID GetContextByClass(UniverseID componentid, const char* classname, bool includeself); ]] end)
    pcall(function() ffi.cdef[[ const char* GetComponentName(UniverseID componentid); ]] end)
    pcall(function() ffi.cdef[[ double GetCurrentGameTime(void); ]] end)
end

function A.HubBarRead()
    local env = { mode = A.HUBBAR.mode }
    if num(env.mode) == 3 then return nil end
    local ok, v = pcall(function() return ffi.string(C.GetPlayerName()) end); if ok then env.name = v end
    ok, v = pcall(function() return GetPlayerMoney() end); if ok and tonumber(v) then env.money = tonumber(v) end
    env.fmtMoney = function(m) return ConvertMoneyString(m, false, true, 0, true, false) end
    ok, v = pcall(function()
        local sec = C.GetContextByClass(C.GetPlayerID(), "sector", false)
        if not sec or sec == 0 then return nil end
        return ffi.string(C.GetComponentName(sec))
    end); if ok then env.sector = v end
    ok, v = pcall(function() return Helper.convertGameTimeToXTimeString(C.GetCurrentGameTime()) end); if ok then env.date = v end
    ok, v = pcall(function() return A.BudgetWindowUsed() end); if ok then env.used = v end
    env.cap = A.LLM_BUDGET and A.LLM_BUDGET.HOUR
    env.away = A._llmGov and A._llmGov.away
    ok, v = pcall(function() return A.ActiveBackend() end); if ok then env.be = v end
    env.hb, env.svc = A._player2Heartbeat, A._llmSvc
    ok, v = pcall(function() return GetCurRealTime() end); env.now = ok and v or 0
    ok, v = pcall(function() return A.LlmServiceName() end); if ok then env.svcName = v end
    local okC, ct, ctip = pcall(A.HubBarCost, env.be, A.OR_SPEND, env.now, A.OR_SPEND_FROM)   -- QOL-COST-1
    if okC then env.cost, env.costTip = ct, ctip end
    return A.HubBar(env)
end

-- ---------------------------------------------------------------- UI-16 slice 2: TAB BADGES (the approved Shell board)
-- A tab's badge is a real count of what waits there, or nothing:
--   CORPS      decisions in the Orders of the Day (CorpsOrders -> FleetWaiting) - they are made on CORPS
--   FLEET      officers whose last orders failed - refused, or failed in flight (FleetOps FAILED; live 223: "did not happen" was
--              wrong for orders that went out and then failed)
--   INFLUENCE  offers made to you that still stand (InfBoardOpen's "for you")
-- INTEL and NEWS carry none: nothing records what you have not read yet, and a badge must not guess.
-- SETTINGS > OTHER > INTERFACE "Tab badges" ON / OFF.
if A.HUBBAR.badges == nil then A.HUBBAR.badges = true end
local function plural(n, one, many) return (n == 1) and one or many end
-- pure: counts -> { TAB = { n = "2", why = "..." } } for the tabs that have something waiting
function A.HubBadgeCounts(t)
    t = type(t) == "table" and t or {}
    local out = {}
    local function put(tab, n, why)
        n = math.floor(num(n))
        if n > 0 then out[tab] = { n = (n > 9) and "9+" or tostring(n), why = why(n) } end
    end
    put("CORPS", t.decisions, function(n) return n .. plural(n, " decision waits", " decisions wait") .. " on you in the Orders of the Day" end)
    put("FLEET", t.failed, function(n) return n .. plural(n, " officer's", " officers'") .. " last orders failed" end)
    put("INFLUENCE", t.offers, function(n) return n .. plural(n, " offer", " offers") .. " made to you still " .. plural(n, "stands", "stand") end)
    put("INBOX", t.inbox, function(n) return n .. plural(n, " report", " reports") .. " not read yet" end)   -- CLAUDE INBOX-1
    return out
end
local badgeAt, badgeVal = nil, nil
local function seedTok(seed) return "npc" .. (tostring(seed or ""):gsub("%-", "m")) end
-- the counts from the stores the boards themselves read (asked for, never waited on); at most once in 5 real seconds
function A.HubBadgesRead()
    if A.HUBBAR.badges == false then return {} end
    local okR, rt = pcall(function() return GetCurRealTime() end)
    rt = okR and tonumber(rt) or 0
    if badgeVal and badgeAt and rt - badgeAt < 5 and rt >= badgeAt then return badgeVal end
    local t, waitToks = {}, {}
    pcall(function()
        if type(A._corps) == "table" and A.CorpsOrders and A.FleetWaiting then
            local o = A.CorpsOrders(A._corps, A._corpsOfficers or {}, { day = (A.GameDay and A.GameDay()) or 0, registry = A._rankRegistry,
                honours = A._honours, mia = A._mia, poi = A._ciPoi, reviews = A._corps.review, career = A._career })
            local w, toks = A.FleetWaiting(type(o) == "table" and o or {})
            t.decisions, waitToks = #(w or {}), toks or {}
        end
    end)
    pcall(function()
        if A._tracker and A.TrackerRows and A.FleetOps then
            local ops = A.FleetOps(A.TrackerRows(A._tracker), waitToks, A.OpNameIn, seedTok,
                A.FleetFlowFailed and A.FleetFlowFailed(A._flow) or nil)
            t.failed = ops and ops.counts and ops.counts.FAILED
        end
    end)
    pcall(function()
        if A.InfBoardOpen and type(A._infBook) == "table" then
            local okT, gt = pcall(function() return GetCurTime() end)
            local _, mine = A.InfBoardOpen(A._infBook.book or {}, okT and gt or 0, tonumber(A.STRAT_OFFER_TTL) or 86400)
            t.offers = mine
        end
    end)
    pcall(function() if A.InboxUnread then t.inbox = A.InboxUnread() end end)   -- CLAUDE INBOX-1
    badgeAt, badgeVal = rt, A.HubBadgeCounts(t)
    return badgeVal
end

if DebugError then DebugError("[AICHAT][HUBBAR] aic_hubframe.lua loaded") end
