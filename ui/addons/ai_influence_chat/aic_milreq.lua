-- aic_milreq.lua - #672 GOVERNORS REQUEST, THE CHAIN OF COMMAND DECIDES (GH #43 phase 3).
--
-- Ken 2026-10-23: "The governors should make LLM requests to officers in their sector for security, their request should
-- go into a queue so the officers can delegate over it, comparing current military tasks with civilian requests, weighing
-- the consequences ... until they come to a conclusion ... if the governors request a high ranking officer that has other
-- officers under their command, the officer should delegate authority and issue op orders after they come up with a plan
-- ... This should not supersede the players orders, and this should not automatically succeed ... A governor should not be
-- able to spam requests. And a low ranking officer that is contacted by the governor should be forwarding their request to
-- their superior officer until it reaches the top of their chain of command, and that officer will make the decision."
--
-- Route: the governor's request reaches the senior Officer Corps officer in his sectors, then climbs that officer's
-- PERMANENT chain (aic_corps.lua) to its top. There it joins a queue. The top officer's model decides each item - accept,
-- decline or defer - against his current orders and forces, and may delegate it to an officer under him. An accepted task
-- reaches the executing officer's plan review as a SECONDARY task (MD Milreq_accept): his standing orders come first and
-- PLAYER-TASKED ships are never pulled. With no officer in the governor's sectors the request comes to the player, as before.
-- Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}

local function log(m) if DebugError then DebugError("[AICHAT][MILREQ] " .. tostring(m)) end end

AI_Influence.MILREQ = { QCAP = 4, DEFER_AGAIN = 1800 }

local function rankN(rank)
    for i, k in ipairs(AI_Influence.CORPS_RANKS or {}) do if k == rank then return i end end
    return 0
end
local function norm(s) return (tostring(s or ""):lower():gsub("%s+sector$", ""):gsub("^%s+", ""):gsub("%s+$", "")) end
local function inSectors(sec, sectors)
    local n = norm(sec)
    if n == "" then return false end
    for _, s in ipairs(sectors or {}) do if norm(s) == n then return true end end
    return false
end

-- pure: who the request goes to. -> { first = officer he contacted, top = occupant at the top, topBillet, via = {names} } or nil
function AI_Influence.MilreqRoute(st, officers, sectors)
    if type(st) ~= "table" or not AI_Influence.CorpsLayout then return nil end
    local L = AI_Influence.CorpsLayout()
    local first, best = nil, -1
    for _, o in ipairs(officers or {}) do
        local bid = st.by and st.by[o.token]
        if bid and L.byId[bid] and inSectors(o.sector, sectors) then
            local rk = rankN(L.byId[bid].rank)
            if rk > best then first, best = o, rk end
        end
    end
    if not first then return nil end
    local chain = AI_Influence.CorpsChainOf(st, first.token)
    local via = { first.name }
    for _, c in ipairs((chain and chain.chain) or {}) do via[#via + 1] = c.occ.n end
    local top, topBillet = AI_Influence.CorpsTopOf(st, first.token)
    return { first = first, top = top, topBillet = topBillet, via = via }
end

local MILREQ_STOP = {
    the=true, ["and"]=true, ["for"]=true, with=true, that=true, this=true, from=true, your=true, our=true,
    will=true, have=true, been=true, being=true, into=true, onto=true, about=true, over=true, here=true,
    formal=true, request=true, military=true, command=true, fleet=true, chain=true, governor=true, please=true,
    submit=true, submitted=true, forward=true, forwarded=true, send=true, sent=true, file=true, filed=true,
    pass=true, passed=true, report=true, back=true, once=true, they=true, respond=true, sector=true, sectors=true,
    reinforce=true, help=true, security=true, protection=true, need=true, needs=true, ask=true, asking=true,
}
local function milreqKeywords(s)
    local out, n = {}, 0
    for w in tostring(s or ""):lower():gmatch("[a-z]+") do
        if #w >= 3 and not MILREQ_STOP[w] then
            if not out[w] then out[w] = true; n = n + 1 end
        end
    end
    return out, n
end
-- pure: distinguish a repeat of the same pending request from a different new request while one is open
function AI_Influence.MilreqTopicsMatch(a, b)
    local na = tostring(a or ""):lower():gsub("[^%a%d ]", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    local nb = tostring(b or ""):lower():gsub("[^%a%d ]", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if na == nb then return true end
    local ka, ca = milreqKeywords(na)
    local kb, cb = milreqKeywords(nb)
    if ca == 0 or cb == 0 then return true end
    local shared = 0
    for w in pairs(ka) do if kb[w] then shared = shared + 1 end end
    local denom = math.min(ca, cb)
    return shared >= 2 or (denom <= 2 and shared >= 1) or (denom > 0 and (shared / denom) >= 0.4)
end

local function sameGovernor(r, req)
    if type(r) ~= "table" or type(req) ~= "table" then return false end
    if tostring(r.gid or "") ~= "" and tostring(req.gid or "") ~= "" and r.gid == req.gid then return true end
    if tostring(r.govseed or "") ~= "" and tostring(req.govseed or "") ~= "" and tostring(r.govseed) == tostring(req.govseed) then return true end
    return false
end

-- pure: the queue at one top officer. One pending request per governor; at most QCAP pending. -> true | false, reason, existing
function AI_Influence.MilreqEnqueue(st, topTok, req, now)
    st.req = st.req or {}
    local q = st.req[topTok] or {}
    st.req[topTok] = q
    local pending = 0
    for _, r in ipairs(q) do
        if r.state == "pending" or r.state == "deferred" then
            pending = pending + 1
            if sameGovernor(r, req) then return false, "this governor already has a request before him", r end
        end
    end
    if pending >= AI_Influence.MILREQ.QCAP then return false, "his queue is full" end
    st.reqN = (st.reqN or 0) + 1
    req.id, req.state, req.t = st.reqN, "pending", now
    q[#q + 1] = req
    -- The oldest entry may still be waiting for this officer's decision.
    local i = 1
    while #q > 12 and i <= #q do
        local state = q[i].state
        if state == "accepted" or state == "declined" then
            table.remove(q, i)
        else
            i = i + 1
        end
    end
    return true
end

-- pure: plain in-world governor receipt wording for every GOV 3+ filing outcome (filed / already_pending / unrelated_pending / queue_full / fallback)
function AI_Influence.MilreqReceiptLine(rec)
    if type(rec) ~= "table" then return "" end
    local who = tostring(rec.top or "military command")
    local id = rec.id and ("#" .. tostring(rec.id)) or ""
    if rec.outcome == "filed" then
        return "I have filed request " .. id .. " with " .. who .. " for review."
    elseif rec.outcome == "already_pending" then
        return "Request " .. id .. " is already pending with " .. who .. "."
    elseif rec.outcome == "unrelated_pending" then
        return "I cannot file a new request while request " .. id .. " is still pending with " .. who .. "."
    elseif rec.outcome == "queue_full" then
        return "I could not file the request - " .. who .. " already has " .. tostring(rec.cap or AI_Influence.MILREQ.QCAP or 4) .. " requests waiting."
    elseif rec.outcome == "fallback" then
        if rec.reason == "off" then
            return "I have sent the request directly to you, as my dispatches go straight to your desk."
        elseif rec.reason == "no_officer" then
            return "No naval commander is stationed in my sectors, so I have sent the request directly to you."
        end
        return "Military command is out of reach, so I have sent the request directly to you."
    end
    return ""
end

-- pure: the top officer's decision prompt
function AI_Influence.MilreqPrompt(f)
    local L = {}
    for i, r in ipairs(f.queue or {}) do
        L[#L + 1] = i .. ". From Governor " .. tostring(r.gov) .. " of " .. tostring(r.sector) .. " (passed up the chain by "
            .. table.concat(r.via or {}, " -> ") .. "): \"" .. tostring(r.text) .. "\"" .. ((r.state == "deferred") and " [you deferred this once]" or "")
    end
    local reps = {}
    for _, r in ipairs(f.reports or {}) do reps[#reps + 1] = r.title .. " " .. r.name .. " (" .. r.scope .. ", aboard the " .. tostring(r.ship or "?") .. ")" end
    return "You are " .. tostring(f.title) .. " " .. tostring(f.who) .. ", " .. tostring(f.role) .. " - " .. tostring(f.scope)
        .. ", at the top of your chain of command; you answer to the player alone. Civil governors have sent security requests,"
        .. " and they have come up the chain to you. A REQUEST IS NOT AN ORDER. Weigh each against your current orders and the"
        .. " forces you actually have, and decide as the commander you are: accept it, decline it, or defer it. The player's"
        .. " standing orders always come first - you never pull a ship the player has tasked. Accept only what you can really do;"
        .. " give a reason the governor can read."
        .. "\n\nYOUR CURRENT ORDERS: " .. ((f.plan and f.plan ~= "") and tostring(f.plan):sub(1, 500) or "none - you are free to take this on")
        .. "\nYOUR OWN SHIP: " .. tostring(f.ship or "?") .. ((tonumber(f.fleet) or 0) > 0 and (" with " .. f.fleet .. " ship(s) under you") or " - no ships under your direct command")
        .. "\nOFFICERS UNDER YOU (you may hand a task to one of them - name them exactly): " .. ((#reps > 0) and table.concat(reps, "; ") or "none")
        -- #778 (Ken: "is confidence and morale part of their decision making") - here too: how sure he is and how his crews
        -- are bear on what he takes on (a shaken officer defers, a bold one takes more on); facts, never the verdict
        .. ((f.conf and f.conf ~= "") and ("\n\nWHO YOU ARE:" .. f.conf .. " Let this shape what you take on now.") or "")
        .. "\n\nREQUESTS BEFORE YOU, oldest first:\n" .. table.concat(L, "\n")
        .. "\n\nReply ONLY with JSON: {\"decisions\":[{\"req\":<number>,\"answer\":\"accept|decline|defer\",\"why\":\"<one line>\","
        .. "\"assign_to\":\"self|<the exact name of an officer under you>\",\"task\":\"<accept only: the task in one or two sentences,"
        .. " for the officer who carries it out>\"}]}"
end

local MILREQ_ANSWERS = { accept = true, decline = true, defer = true }
local MILREQ_SYNONYMS = {
    approve = "accept", approved = "accept", accepted = "accept",
    refuse = "decline", refused = "decline", reject = "decline", rejected = "decline", deny = "decline", declined = "decline",
    postpone = "defer", postponed = "defer", delay = "defer", hold = "defer", wait = "defer", deferred = "defer",
}
local function mrClean(v, maxLen)
    local s = tostring(v or "")
    if s == "" then return "" end
    if AI_Influence.CleanSayLine then return AI_Influence.CleanSayLine(s, maxLen) end
    return s:gsub("\\n", " "):gsub('\\"', '"'):gsub("^%s+", ""):gsub("%s+$", ""):sub(1, maxLen)
end

-- pure: read the decisions against the queue and his officers. Unreadable or illegal = deferred (never decided for him).
function AI_Influence.MilreqRead(obj, queue, reports)
    local out = {}
    local names = {}
    for _, r in ipairs(reports or {}) do names[tostring(r.name):lower()] = r end
    for _, d in ipairs((type(obj) == "table" and type(obj.decisions) == "table") and obj.decisions or {}) do
        local i = tonumber(d.req)
        local r = i and queue[i]
        if r then
            local a = AI_Influence.NormalizeChoice
                and AI_Influence.NormalizeChoice(d.answer, MILREQ_ANSWERS, MILREQ_SYNONYMS)
                or tostring(d.answer or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
            local why = mrClean(d.why, 200)
            local task = mrClean(d.task, 400)
            if not (a and MILREQ_ANSWERS[a]) then a = "defer"; why = "no clear answer" end
            local dec = { req = r, answer = a, why = why, task = task }
            if dec.answer == "accept" and dec.task:gsub("%s", "") == "" then dec.answer = "defer"; dec.why = "accepted without a task" end
            local who = tostring(d.assign_to or "self"):lower():gsub("^%s+", ""):gsub("%s+$", "")
            dec.assign = names[who]   -- nil = himself
            out[#out + 1] = dec
        end
    end
    return out
end

-- ---------------------------------------------------------------- live
local function now()
    local ok, t = pcall(function() return GetCurTime and GetCurTime() end)
    return (ok and tonumber(t)) or 0
end
local function inbox(title, body)
    -- CLAUDE VOICE-ALL V8 (AGENT-WAYS)
    if AI_Influence.VoicePersonnel and AI_Influence.VoicePersonnel(title, body, "normal", "", "A governor has asked for military help, and you are telling the commander what the chain decided.", nil, "Fleet Command") then return end
    if AddUITriggeredEvent then
        pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = title, body = body, sender = "Fleet Command", priority = "normal", cmdid = "" }) end)
    end
end
AI_Influence._milreqBusy = AI_Influence._milreqBusy or {}

-- Fallback delivery to the player when routing is OFF or no Corps officer covers the governor's sectors.
-- Always speaks FROM the civil governor (never VoicePersonnel's senior corps officer).
function AI_Influence.MilreqNotifyPlayer(g)
    if type(g) ~= "table" then return false end
    local gov = tostring(g.gov or "Governor")
    local secStr = (type(g.sectors) == "table" and #g.sectors > 0) and table.concat(g.sectors, ", ") or tostring(g.sector or "")
    local seed = tostring(g.govseed or "")
    local tok = (seed ~= "") and ("npc" .. seed:gsub("%-", "m")) or nil
    local title = "REQUEST - Governor " .. gov
    local text = tostring(g.text or ""):sub(1, 400)
    local role = (secStr ~= "") and ("civil governor of " .. secStr) or "civil governor"
    local speaker = { token = tok, name = gov, role = role, officer = false }
    if AI_Influence.VoiceFrom and AI_Influence.VoiceFrom(speaker, title, text, "high", "",
            "You are Governor " .. gov .. ", writing directly to your commander to request military protection for your sector.",
            gov, "personnel") then
        if AI_Influence.GovLogRecord then
            AI_Influence.GovLogRecord("Governor " .. gov .. " filed a security request with military command" .. (secStr ~= "" and (" for " .. secStr) or "") .. ".",
                "milreq_direct:" .. tostring(g.gid or seed) .. ":" .. tostring(math.floor(now())))
        end
        return true
    end
    if AddUITriggeredEvent then
        local okSend, resSend = pcall(function() return AddUITriggeredEvent("ai_influence", "comms_incoming", {
            title = title, body = text, sender = gov, priority = "high", cmdid = "",
        }) end)
        if okSend and resSend ~= false then
            if AI_Influence.GovLogRecord then
                AI_Influence.GovLogRecord("Governor " .. gov .. " filed a security request with military command" .. (secStr ~= "" and (" for " .. secStr) or "") .. ".",
                    "milreq_direct:" .. tostring(g.gid or seed) .. ":" .. tostring(math.floor(now())))
            end
            return true
        end
    end
    return false
end

-- the governor files: -> routed (true = chain handled it; false = fallback to player), receipt table
function AI_Influence.MilreqFile(g)
    g = type(g) == "table" and g or {}
    local secStr = table.concat(g.sectors or {}, " + ")
    local txt = tostring(g.text or ""):sub(1, 400)
    local rec = { gid = g.gid, govseed = g.govseed, gov = tostring(g.gov or ""), sector = secStr, text = txt }
    local st = AI_Influence._corps
    local officers = AI_Influence._corpsOfficers
    if type(st) ~= "table" or type(officers) ~= "table" then
        rec.outcome, rec.reason = "fallback", "unavailable"
        return false, rec
    end
    local cap = tonumber(AI_Influence.MILREQ.QCAP) or 4
    if cap <= 0 then
        rec.outcome, rec.reason = "fallback", "off"
        return false, rec
    end   -- SETTINGS: OFF = the request comes to the player, as before #672
    local route = AI_Influence.MilreqRoute(st, officers, g.sectors)
    if not (route and route.top) then
        rec.outcome, rec.reason = "fallback", "no_officer"
        return false, rec
    end
    rec.top, rec.topTok, rec.via = route.top.n, route.top.t, route.via
    local req = { gid = g.gid, govseed = g.govseed, gov = g.gov, sector = secStr, text = txt, via = route.via }
    local ok, why, existing = AI_Influence.MilreqEnqueue(st, route.top.t, req, now())
    if ok then
        rec.outcome, rec.id, rec.state = "filed", req.id, req.state
        log("REQUEST #" .. tostring(req.id) .. " from Governor " .. tostring(g.gov) .. " -> " .. table.concat(route.via, " -> ") .. ": queued")
        if AI_Influence.GovLogRecord then
            local gname = (type(g.gov) == "string" and g.gov ~= "") and g.gov or "Governor"
            AI_Influence.GovLogRecord("Governor " .. gname .. " filed security request #" .. tostring(req.id)
                .. (secStr ~= "" and (" for " .. secStr) or "") .. " with " .. tostring(route.top.n or "military command") .. ".",
                "milreq:" .. tostring(req.id))
        end
        if AI_Influence.CorpsSave then AI_Influence.CorpsSave() end
        AI_Influence.MilreqReview(route.top.t)
        return true, rec
    end
    if existing then
        local same = AI_Influence.MilreqTopicsMatch(existing.text, txt)
        rec.outcome = same and "already_pending" or "unrelated_pending"
        rec.id, rec.state, rec.existing, rec.reason = existing.id, existing.state, existing, why
        log("REQUEST from Governor " .. tostring(g.gov) .. " -> " .. table.concat(route.via, " -> ") .. ": not queued - " .. tostring(why) .. " (#" .. tostring(existing.id) .. ", " .. rec.outcome .. ")")
        return true, rec
    end
    rec.outcome, rec.cap, rec.reason = "queue_full", cap, why
    log("REQUEST from Governor " .. tostring(g.gov) .. " -> " .. table.concat(route.via, " -> ") .. ": not queued - " .. tostring(why))
    return true, rec
end

-- the top officer reviews his queue (one call at a time per officer)
function AI_Influence.MilreqReview(topTok)
    local st = AI_Influence._corps
    if type(st) ~= "table" or AI_Influence._milreqBusy[topTok] then return end
    local q = {}
    for _, r in ipairs((st.req and st.req[topTok]) or {}) do
        if r.state == "pending" or (r.state == "deferred" and now() - (tonumber(r.dt) or 0) >= AI_Influence.MILREQ.DEFER_AGAIN) then q[#q + 1] = r end
    end
    if #q == 0 then return end
    local L = AI_Influence.CorpsLayout()
    local bid = st.by[topTok]
    local occ = bid and st.seat[bid]
    if not occ then return end
    local ticket=AI_Influence.LlmAllow and AI_Influence.LlmAllow("governors",{what=topTok,max_tokens=600}) or {}
    if ticket.held then
        if AI_Influence.HealthNote then AI_Influence.HealthNote("military","requests","budget held") end
        log("REVIEW "..tostring(occ.n).." held - requests wait for the next corps review");return
    end
    local b = L.byId[bid]
    local reports = {}
    for _, r in ipairs(AI_Influence.CorpsReportsTo(st, bid)) do
        reports[#reports + 1] = { name = r.occ.n, token = r.occ.t, title = AI_Influence.CorpsTitle(L.byId[r.billet].rank), scope = L.byId[r.billet].scope, ship = r.occ.s }
    end
    local me
    for _, o in ipairs(AI_Influence._corpsOfficers or {}) do if o.token == topTok then me = o end end
    local f = { who = occ.n, title = AI_Influence.CorpsTitle(b.rank), role = b.role, scope = b.scope, ship = occ.s,
                fleet = me and me.subs or 0, plan = me and AI_Influence._planOf and AI_Influence._planOf[me.id] or nil,
                reports = reports, queue = q,
                conf = AI_Influence.ConfBlockFor and AI_Influence.ConfBlockFor(topTok, nil, nil, me and me.subs or 0) or nil }   -- #778
    AI_Influence._milreqBusy[topTok] = true
    log("REVIEW " .. tostring(occ.n) .. " weighs " .. #q .. " request(s)")
    AI_Influence.SendDirect({ { role = "system", content = AI_Influence.MilreqPrompt(f) } }, { bg = true, max_tokens = 600, response_format = { type = "json_object" }, cat = "governors",ticket=ticket },
        function(ok, reply, _, err)
            AI_Influence._milreqBusy[topTok] = nil
            -- #906 S1 refused (he never weighed them): the requests wait as they are, asked again at the next review
            if AI_Influence.LlmHeld and AI_Influence.LlmHeld(err) then log("REVIEW " .. tostring(occ.n) .. " held (" .. tostring(err) .. ") - the requests wait") return end
            local obj = ok and ((AI_Influence.DecodeJsonLoose and AI_Influence.DecodeJsonLoose(reply)) or (AI_Influence.DecodeJsonObject and AI_Influence.DecodeJsonObject(reply))) or nil
            local decs = AI_Influence.MilreqRead(obj, q, reports)
            if #decs == 0 then log("REVIEW " .. tostring(occ.n) .. " gave no usable decision - the requests wait") return end
            local lines = {}
            for _, d in ipairs(decs) do
                local r = d.req
                if d.answer == "accept" then
                    local exec = d.assign or { name = occ.n, token = topTok, title = f.title }
                    local ship
                    for _, o in ipairs(AI_Influence._corpsOfficers or {}) do if o.token == exec.token then ship = o end end
                    if ship and ship.id and not (AI_Influence.UpkeepHeld and AI_Influence.UpkeepHeld(ship.id)) and (tonumber(ship.subs) or 0) > 0 then
                        r.state, r.by, r.exec, r.why = "accepted", occ.n, exec.name, d.why
                        pcall(function() AddUITriggeredEvent("ai_influence", "milreq_accept", { oid = ship.id,
                            text = d.task:gsub("|", "/"), gov = tostring(r.gov), by = tostring(occ.n) }) end)
                        lines[#lines + 1] = f.title .. " " .. occ.n .. " ACCEPTED Governor " .. r.gov .. "'s request" .. ((exec.token ~= topTok) and (" - " .. exec.name .. " will carry it out") or "") .. ": " .. d.why
                    else
                        -- accepted on paper, but the officer named commands no ships: an honest deferral, not a phantom order
                        r.state, r.dt, r.why = "deferred", now(), (exec.name or "the officer") .. ((ship and AI_Influence.UpkeepHeld and AI_Influence.UpkeepHeld(ship.id)) and " is away for approved yard service" or " commands no ships to carry it out")
                        lines[#lines + 1] = f.title .. " " .. occ.n .. " could not act on Governor " .. r.gov .. "'s request: " .. r.why
                    end
                elseif d.answer == "decline" then
                    r.state, r.by, r.why = "declined", occ.n, d.why
                    lines[#lines + 1] = f.title .. " " .. occ.n .. " DECLINED Governor " .. r.gov .. "'s request: " .. d.why
                else
                    r.state, r.dt, r.why = "deferred", now(), d.why
                    lines[#lines + 1] = f.title .. " " .. occ.n .. " DEFERRED Governor " .. r.gov .. "'s request: " .. d.why
                end
                log("DECISION " .. lines[#lines])
                -- the governor hears the answer (his log, read back in his next review)
                pcall(function() AddUITriggeredEvent("ai_influence", "gov_log", { gid = r.gid, line = ("Request answered by " .. occ.n .. ": " .. r.state .. " - " .. tostring(r.why)):sub(1, 180):gsub("|", "/") }) end)
            end
            if AI_Influence.CorpsSave then AI_Influence.CorpsSave() end
            if #lines > 0 then inbox("CHAIN OF COMMAND - security request", table.concat(lines, "\n")) end
        end)
end

-- deferred requests come back after DEFER_AGAIN, on the Officer Corps tick (no spam: one review per officer at a time)
function AI_Influence.MilreqTick()
    local st = AI_Influence._corps
    for tok in pairs((type(st) == "table" and st.req) or {}) do AI_Influence.MilreqReview(tok) end
end

log("aic_milreq.lua loaded")
