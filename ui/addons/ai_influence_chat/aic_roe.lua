-- aic_roe.lua - #699 GROUNDED ROE INCIDENTS (Research Gate "Grounded ROE incident reviews from real friendly-fire
-- events", category 2 of the ROI breakdown). md/aic_roe.xml hands over one incident per ship and target: a player-owned
-- ship hit something its own rules did not clear it to engage (not mayattack), how many times, and what that faction's
-- standing toward the player was before and after. Here it becomes the captain's record, a report up his chain, and a
-- line in his next after-action review. AN ATTACK PROVES AN ATTACK, NEVER INTENT: no line here calls it deliberate, a
-- breach of doctrine (the doctrine is free text - no clause can be matched), or punishes anyone. A stray hit stays on his
-- record without a report; a report goes out only when the record itself shows it mattered.
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][ROE] " .. tostring(m)) end end

A.ROE = { HITS = 3, KEEP = 24, SEEN = 64 }
A._roe = A._roe or { list = {}, seen = {} }
local TOKEN = "aic_roe"

-- pure: the MD wire -> an incident (nil without both ships)
function A.RoeParse(param)
    local p = {}
    for pair in tostring(param or ""):gmatch("([^|]+)") do
        local k, v = pair:match("^([^=]+)=(.*)$")
        if k then p[k] = v end
    end
    if (p.sid or "") == "" or (p.vid or "") == "" then return nil end
    return { ship = p.ship or "", sid = p.sid, cap = p.cap or "", seed = p.seed or "", cmdr = p.cmdr or "",
             vic = p.vic or "", vid = p.vid, vfac = p.vfac or "", vcls = p.vcls or "ship", sec = p.sec or "",
             n = tonumber(p.n) or 1, secs = tonumber(p.secs) or 0, r0 = (tonumber(p.r0) or 0) / 1000, r1 = (tonumber(p.r1) or 0) / 1000,
             gone = p.gone == "1", hour = tonumber(p.hour) or 0 }
end
function A.RoeId(inc) return tostring(inc.sid) .. ">" .. tostring(inc.vid) .. "@" .. tostring(inc.hour) end

local function fell(inc) return inc.vfac ~= "player" and inc.r1 < inc.r0 - 0.0005 end
-- pure: what on the record makes it worth a report (nil = a stray hit: his record keeps it, nobody is told)
function A.RoeSignificant(inc)
    local why = {}
    if inc.vfac == "player" then why[#why + 1] = "one of our own" end
    if inc.vcls == "station" then why[#why + 1] = "a station" elseif inc.vcls == "capital" then why[#why + 1] = "a capital ship" end
    if (inc.n or 0) >= A.ROE.HITS then why[#why + 1] = inc.n .. " hits" end
    if fell(inc) then why[#why + 1] = "their standing fell" end
    if inc.gone then why[#why + 1] = "it was lost afterwards" end
    return (#why > 0) and why or nil
end

local function facName(id)
    if id == "player" then return "our own fleet" end
    return (A.FactionName and A.FactionName(id)) or tostring(id)
end
-- pure: the incident as the record has it - what happened, never why
function A.RoeLine(inc, date)
    local s = ((date and date ~= "") and (date .. ", ") or "") .. tostring(inc.sec) .. ": the " .. tostring(inc.ship)
        .. " fired on the " .. tostring(inc.vic) .. " (" .. facName(inc.vfac) .. "), which it was not cleared to engage - "
        .. tostring(inc.n) .. " hit(s)" .. ((inc.secs or 0) > 0 and (" over " .. inc.secs .. " s") or "")
    if fell(inc) then s = s .. "; " .. facName(inc.vfac) .. " standing toward us fell" end
    if inc.gone then s = s .. "; the " .. tostring(inc.vic) .. " was lost afterwards" end
    return s
end

local function save()
    if not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    c.v, c.list = 1, A._roe.list
    local ids = {}
    for id in pairs(A._roe.seen) do ids[#ids + 1] = id end
    c.seen = ids
    A.StoreCard(TOKEN, c)
end
function A.RoeHydrate(after)
    if A._roeHydrated or not A.LoadCard then if after then after() end return end
    A._roeHydrated = true
    A.LoadCard(TOKEN, function(card)
        if type(card) == "table" then
            for _, i in ipairs(type(card.list) == "table" and card.list or {}) do
                if not A._roe.seen[A.RoeId(i)] then table.insert(A._roe.list, i) end
            end
            for _, id in ipairs(type(card.seen) == "table" and card.seen or {}) do A._roe.seen[id] = true end
        end
        if after then after() end
    end)
end

-- live: one closed incident
function A.RoeOnIncident(inc)
    if type(inc) ~= "table" then return false end
    local id = A.RoeId(inc)
    if A._roe.seen[id] then log("incident " .. id .. " already on the record - not counted twice") return false end
    A._roe.seen[id] = true
    local date = (A.HonoursDate and A.HonoursDate(inc.hour)) or ""
    inc.date = date
    table.insert(A._roe.list, 1, inc)
    while #A._roe.list > A.ROE.KEEP do table.remove(A._roe.list) end
    local nseen = 0
    for _ in pairs(A._roe.seen) do nseen = nseen + 1 end
    if nseen > A.ROE.SEEN then A._roe.seen = {}; for _, i in ipairs(A._roe.list) do A._roe.seen[A.RoeId(i)] = true end end
    save()
    local line = A.RoeLine(inc, date)
    local why = A.RoeSignificant(inc)
    -- his record: that it happened (the weight follows what the record shows, not a judgement)
    if inc.seed ~= "" and A.WithCard and A.AddCardFact then
        A.WithCard("npc" .. inc.seed:gsub("%-", "m"), function(card)
            A.AddCardFact(card, "[incident] " .. line .. ". The record shows that it happened, not why.", "game_observed", why and 12 or 6, "report")
        end)
    end
    -- up his chain: the commander above him hears of it as a report (never as a verdict)
    if why and inc.cmdr ~= "" and inc.cmdr ~= inc.seed and A.WithCard and A.AddCardFact then
        A.WithCard("npc" .. inc.cmdr:gsub("%-", "m"), function(card)
            A.AddCardFact(card, "[incident report] " .. tostring(inc.cap) .. " of the " .. tostring(inc.ship) .. ": " .. line .. ".", "game_observed", 8, "report")
        end)
    end
    -- the fight's after-action review discusses it (SPEC-598)
    if inc.seed ~= "" and A.AarNote then pcall(A.AarNote, { seed = inc.seed, kind = "ff", who = inc.cap, ff = line }) end
    if why then
        local it, ib = "INCIDENT - " .. tostring(inc.ship), line .. ".\nCaptain " .. tostring(inc.cap) .. " is in command. Nothing on record says why."
        -- CLAUDE VOICE-ALL V7 (AGENT-WAYS)
        if not (A.VoicePersonnel and A.VoicePersonnel(it, ib, "normal", "", nil, nil, "Fleet Operations")) then
            pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = it, sender = "Fleet Operations", priority = "normal", cmdid = "", body = ib }) end)
        end
        log("AIC ROE incident REPORTED (" .. table.concat(why, ", ") .. "): " .. line)
        -- #700 the gravest go before a board: our own ship hit, a faction's standing fell, or the target was lost
        if (inc.vfac == "player" or fell(inc) or inc.gone) and inc.seed ~= "" and A.BoardConvene
            and not (A.CorpsOutsideNavy and A.CorpsOutsideNavy("npc" .. tostring(inc.seed):gsub("%-", "m"))) then
            A.BoardConvene({ id = "roe:" .. id, kind = "friendly fire", seed = inc.seed, who = inc.cap, ship = inc.ship, cmdr = inc.cmdr,
                             evidence = line, hour = inc.hour })
        end
    else
        log("AIC ROE stray hit kept on " .. tostring(inc.cap) .. "'s record, no report: " .. line)
    end
    return true
end
function A.RoeArrived(param)
    local inc = A.RoeParse(param)
    if not inc then log("incident wire unreadable: " .. tostring(param):sub(1, 160)) return end
    A.RoeHydrate(function() A.RoeOnIncident(inc) end)
end

-- the officer's own prompt: the newest incident on his record, with the one rule that keeps it honest
function A.RoePromptBlock(card)
    if type(card) ~= "table" then return "" end
    local best, bd
    for _, f in ipairs(card.facts or {}) do
        local t = tostring(f.t or "")
        if t:find("^%[incident%] ") and (not bd or (tonumber(f.d) or 0) >= bd) then best, bd = t, tonumber(f.d) or 0 end
    end
    if not best then return "" end
    return " ON YOUR RECORD - " .. best:gsub("^%[incident%] ", "") .. " That it happened is a fact; no one has ruled on why."
        .. " How you account for it is yours to say, but you never deny it happened."
end

if RegisterEvent then
    RegisterEvent("AIChat.roe", function(_, param) pcall(A.RoeArrived, param) end)
end
log("aic_roe.lua loaded")
if AI_Influence.GuardStore then AI_Influence.GuardStore(TOKEN, save, A.RoeHydrate) end   -- #781 never write before the read
