-- aic_govseat.lua - GOV 7 slice 1 (GOV-POWERS-1, Ken 2026-11-22; Claude, Gemini offline 2026-11-26): A GOVERNOR SEATS A
-- CAPTAIN FROM HER OWN CREW. A civilian ship of yours (miner, trader, builder) in his sectors that has no captain cannot be
-- tasked (GOV 1 can only reach ships with a pilot). Until now he could only say so. Now:
--   1. In conversation with HIS governor, the commander asks for a captain for one of those ships ("put a captain on the Ceres",
--      "find a pilot for ERX-569"). The ship is the one he names, else the first of his with no captain.
--   2. The seating goes on the table (two presses, as every order with consequences) - personnel, not money: nobody is hired and
--      no credit moves. The best pilot among her own service and marine crew takes the helm.
--   3. The second press asks MD (md/ai_influence_chat.xml Gov_seat / Gov_seat_watch): the justice hand-over's proven path - when
--      no conversation is open, the best crew pilot, a dry run, assign_hired_actor to her pilot post, the helm read back by seed.
--      Only that read-back is reported as done (AIChat.gov_seat ok=1): in a notice, the governor's log and his memory.
-- SETTINGS > ECONOMIC > GOVERNORS "Governors seat captains" ASK FIRST* / OFF. No model call of its own. Gate: govseatgate.
-- ASCII only in every literal.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][GOVSEAT] " .. tostring(m)) end end

A.GOVSEAT = A.GOVSEAT or {}
if A.GOVSEAT.mode == nil then A.GOVSEAT.mode = 1 end   -- "Governors seat captains" 1 ASK FIRST* / 0 OFF

local okffi, ffi = pcall(require, "ffi")
local C = okffi and ffi.C or nil
local function cdef(d) if okffi then pcall(ffi.cdef, d) end end
cdef("typedef uint64_t UniverseID;")
cdef("uint32_t GetNumAllFactionShips(const char* factionid);")
cdef("uint32_t GetAllFactionShips(UniverseID* result, uint32_t resultlen, const char* factionid);")
cdef("UniverseID GetPlayerOccupiedShipID(void);")

local function s(x) return tostring(x == nil and "" or x) end
local function now() return (GetCurTime and tonumber(GetCurTime())) or 0 end
local function has(low, list) for _, w in ipairs(list) do if low:find(w, 1, true) then return true end end return false end

-- ---------------------------------------------------------------- 1. the ask
local WHO = { "captain", "pilot", "helm", "skipper" }
local ASK = { "seat", "put ", "assign", "appoint", "find", "get ", "give", "need", "crew", "fill", "install", "arrange", "place", "promote", "who will fly", "someone to fly" }
local NOT_ASK = { "don't", "do not", "dont ", "remove", "relieve", "dismiss", "fire ", "sack", "replace the captain", "no captain needed" }
-- pure: does the line ask for a captain for a ship? -> {} or nil
function A.GovSeatAsk(text)
    local low = " " .. s(text):lower():gsub("%s+", " ") .. " "
    if not has(low, WHO) then return nil end
    if not has(low, ASK) or has(low, NOT_ASK) then return nil end
    return {}
end

-- words that name no particular ship
local COMMON = { ship = true, ships = true, your = true, their = true, with = true, from = true, ["for"] = true, the = true,
    captain = true, pilot = true, miner = true, trader = true, freighter = true, vessel = true, helm = true }
-- pure: which ship -> row or nil, why. rows = { id, idc, name, sector, civil, piloted, pilot } already scoped to his sectors.
function A.GovSeatPick(rows, text)
    if type(rows) ~= "table" or #rows == 0 then return nil, "none of your ships is in his sectors" end
    local low = " " .. s(text):lower():gsub("%s+", " ") .. " "
    local pick
    for _, r in ipairs(rows) do if s(r.idc) ~= "" and low:find(s(r.idc):lower(), 1, true) then pick = r; break end end
    if not pick then
        local best, bestN, tie = nil, 0, false
        for _, r in ipairs(rows) do
            local n = 0
            for w in s(r.name):lower():gmatch("%a+") do
                if #w >= 3 and not COMMON[w] and low:find("%f[%a]" .. w .. "%f[%A]") then n = n + 1 end
            end
            if n > bestN then best, bestN, tie = r, n, false elseif n > 0 and n == bestN then tie = true end
        end
        if best and tie then return nil, "name the ship by its id code - more than one of yours fits" end
        pick = best
    end
    if pick then
        if not pick.civil then return nil, "the " .. s(pick.name) .. " is not a civilian ship - she answers to military command" end
        if pick.piloted then return nil, "the " .. s(pick.name) .. " already has a captain" .. ((s(pick.pilot) ~= "") and (": " .. s(pick.pilot)) or "") end
        return pick
    end
    for _, r in ipairs(rows) do if r.civil and not r.piloted then return r end end
    return nil, "every civilian ship of yours in his sectors has a captain"
end

-- ---------------------------------------------------------------- the governor and your ships in his sectors (live; nil off the engine)
local function holderFor(token)
    if type(A.OfficeWarrant) ~= "function" or s(token) == "" then return nil end
    local ok, w = pcall(A.OfficeWarrant, "governor", "player")
    if not ok or type(w) ~= "table" then return nil end
    for _, h in ipairs(w.holders or {}) do if h.token == token then return h end end
    return nil
end
local CIVIL = { trade = true, mine = true, build = true }
local function shipsIn(holder)
    local names = {}
    for _, sec in ipairs(holder.sectors or {}) do if type(sec) == "table" and s(sec.name) ~= "" then names[#names + 1] = sec.name end end
    if #names == 0 or not (C and A.StewardInScope and GetComponentData) then return nil end
    local ok, rows = pcall(function()
        local out = {}
        local cnt = C.GetNumAllFactionShips("player")
        if cnt == 0 then return out end
        local buf = ffi.new("UniverseID[?]", cnt)
        cnt = C.GetAllFactionShips(buf, cnt, "player")
        local occupied = tostring(C.GetPlayerOccupiedShipID())
        for i = 0, cnt - 1 do
            local raw = tostring(buf[i])
            local sid = ConvertStringTo64Bit(raw)
            local nm, code, sec, purpose = GetComponentData(sid, "name", "idcode", "sector", "primarypurpose")
            if code and A.StewardInScope(sec, names) and raw ~= occupied then
                local p = GetComponentData(sid, "assignedaipilot")
                local pilotName = ""
                local piloted = p ~= nil and p ~= 0 and p ~= false
                if piloted then pcall(function() pilotName = s(GetComponentData(ConvertStringTo64Bit(tostring(p)), "name")) end) end
                out[#out + 1] = { id = sid, idc = s(code), name = s(nm), sector = s(sec), civil = CIVIL[s(purpose)] == true, piloted = piloted, pilot = pilotName }
            end
        end
        return out
    end)
    return ok and rows or nil
end
A.GovSeatShipsIn = shipsIn   -- GEMINI GOV 7 slice 2 (AGENT-WAYS): shared ship scan for GovSeatAuto

-- after a reply (aic_uix.lua): his own governor asked for a captain -> the seating on the table, false (asked, but nothing can be
-- done - he is told why), or nil (not this)
function A.GovSeatNote(token, ctx, text)
    if tonumber(A.GOVSEAT.mode) == 0 or type(ctx) ~= "table" then return nil end
    if not A.GovSeatAsk(text) then return nil end
    local holder = holderFor(token)
    if not holder then return nil end
    local tmg = rawget(_G, "X4_Terminal_Menu")
    if not (tmg and tmg.currentContext and s(tmg.currentContext.target) == s(ctx.target)) then log("GOVSEAT asked, but not in the open channel"); return nil end
    if tmg._pendingAction then log("GOVSEAT not put on the table - another proposal is waiting for an answer"); return false end
    local r, why = A.GovSeatPick(shipsIn(holder), text)
    if not r then
        if A.ChanRecordAfterReply then A.ChanRecordAfterReply(ctx.target, "[No captain seated: " .. s(why) .. ".]") end
        log("GOVSEAT asked, nothing to do: " .. s(why))
        return false
    end
    local tx = "gs" .. s(r.idc) .. math.floor(now())
    tmg._pendingAction = { control = "aic_gov_seat", govseat = true, credits = 0, shipName = s(r.name), idc = s(r.idc), sector = s(r.sector),
        payname = s(r.name), by = s(ctx.target), seed = s(ctx.seed or ctx.npc_seed or ""), tx = tx, token = s(token) }
    tmg._payArmed = nil
    if A.ChanRecordAfterReply then
        A.ChanRecordAfterReply(ctx.target, "[Captain: the best pilot among the " .. s(r.name) .. "'s own crew takes her helm (" .. s(r.sector) .. ")."
            .. " Nobody is hired and nothing is paid. Confirm below; nothing changes until you do.]")
    end
    log("GOVSEAT offered tx=" .. tx .. ": a captain from her crew for " .. s(r.idc) .. " " .. s(r.name))
    return tmg._pendingAction
end
-- the governor's turn note (aic_providers.lua, the serving-governor block): he knows on that turn what goes on the table
function A.GovSeatPromptNote(token, text)
    if tonumber(A.GOVSEAT.mode) == 0 or not A.GovSeatAsk(text) then return "" end
    local holder = holderFor(token)
    if not holder then return "" end
    local r, why = A.GovSeatPick(shipsIn(holder), text)
    if not r then
        return "\n\nTHE PLAYER IS ASKING YOU TO SEAT A CAPTAIN, but nothing can be done: " .. s(why) .. ". Say so plainly; you have seated no one."
    end
    return "\n\nTHE PLAYER IS ASKING YOU TO SEAT A CAPTAIN. You can: it now goes before him to confirm - the best pilot among the "
        .. s(r.name) .. "'s own crew takes her helm (" .. s(r.sector) .. "). Nobody is hired and nothing is paid. Nothing changes until he"
        .. " confirms, and you do not yet know who it will be. Say what you are putting forward and that it waits for his word."
end
-- pure-ish (aic_phrase.lua AttemptRead): an ask of his own governor for a captain is an order within his power, never a roll
function A.GovSeatTrueLine(ctx, text)
    if tonumber(A.GOVSEAT.mode) == 0 or type(ctx) ~= "table" then return false end
    -- live 877: the first line after a hail is read before the context refresh fills ctx.gov - so his own office counts too
    if s(ctx.gov) == "" then
        local sd = s(ctx.seed or ctx.npc_seed or "")
        if sd == "" or not holderFor("npc" .. sd:gsub("%-", "m")) then return false end
    end
    return A.GovSeatAsk(text) ~= nil
end
-- the inline gate (aic_uix.lua HubPending)
function A.GovSeatHubPending(p)
    if type(p) ~= "table" or not p.govseat then return nil end
    return { kind = "CAPTAIN", tx = p.tx, rows = {
        { label = "Ship", value = s(p.shipName) .. " " .. s(p.idc) .. " (" .. s(p.sector) .. ")" },
        { label = "Who", value = "the best pilot among her own crew" },
        { label = "Cost", value = "none - nobody is hired", tone = "cost" } } }
end

-- the second press (aic_menu.lua): MD is asked; the result comes back on AIChat.gov_seat -> ok, the line shown now
A._govseatPending = A._govseatPending or {}
function A.GovSeatConfirm(pending, pid)
    if type(pending) ~= "table" or pending.control ~= "aic_gov_seat" then return false, "not a captain's seat" end
    if tonumber(A.GOVSEAT.mode) == 0 then return false, "governors no longer seat captains" end
    if not AddUITriggeredEvent then return false, "the order could not be passed on" end
    local gov = s(pending.by)
    local ok = pcall(AddUITriggeredEvent, "ai_influence", "gov_seat", { idc = s(pending.idc), tx = s(pending.tx), gov = gov })
    if not ok then return false, "the order could not be passed on" end
    A._govseatPending[s(pending.tx)] = { token = s(pending.token), gov = gov, ship = s(pending.shipName), sector = s(pending.sector), idc = s(pending.idc), t = now() }   -- GEMINI GOV 7 slice 2 (AGENT-WAYS): track idc
    log("GOVSEAT tx=" .. s(pending.tx) .. " pid=" .. s(pid) .. ": asked MD for a captain aboard " .. s(pending.idc))
    return true, "Ordered: the best pilot among the " .. s(pending.shipName) .. "'s crew takes her helm once this channel is closed. You will be told who."
end

-- pure: the MD answer -> fields
function A.GovSeatParse(wire)
    local f = {}
    for k, v in s(wire):gmatch("([%w_]+)=([^|]*)") do f[k] = v end
    return f
end
-- the answer: only a helm read back by seed is a seated captain
function A.GovSeatResult(wire)
    local f = A.GovSeatParse(wire)
    local p = A._govseatPending[s(f.tx)] or {}
    A._govseatPending[s(f.tx)] = nil
    local who = (s(p.gov) ~= "") and s(p.gov) or "Your governor"
    local line
    if f.ok == "1" then
        -- GEMINI GOV 7 slice 2 (AGENT-WAYS): review-initiated seating (p.auto) logs and notifies 'on his own, as you allowed'
        line = p.auto and (who .. " seated " .. s(f.new) .. " at the helm of the " .. s(f.ship) .. " from her own crew on his own, as you allowed.")
            or (s(f.new) .. " took the helm of the " .. s(f.ship) .. " from her own crew, at " .. who .. "'s word.")
        if A.GovLogRecord then pcall(A.GovLogRecord, line, (p.auto and "govseatauto|" or "govseat|") .. s(f.tx), now()) end
        if s(p.token) ~= "" and A.WithCard and A.AddCardFact then
            local fact = p.auto and ("On my own, as the Commander allowed, I had " .. s(f.new) .. " seated as captain of the " .. s(f.ship) .. ", from her own crew.")
                or ("At the Commander's word I had " .. s(f.new) .. " seated as captain of the " .. s(f.ship) .. ", from her own crew.")
            pcall(A.WithCard, p.token, function(card) A.AddCardFact(card, fact, "game_observed", 6, "governor") end)
        end
        log("GOVSEAT tx=" .. s(f.tx) .. " seated " .. s(f.new) .. " (" .. s(f.nseed) .. ", skill " .. s(f.skill) .. ") aboard " .. s(f.id))
    else
        line = "No captain seated" .. ((s(f.id) ~= "") and (" aboard " .. s(f.id)) or "") .. ": " .. s(f.text)
        log("GOVSEAT tx=" .. s(f.tx) .. " not seated: why=" .. s(f.why) .. " - " .. s(f.text))
        if p.auto then return false, line end   -- GEMINI GOV 7 slice 2 (AGENT-WAYS): quiet review skip when a ship has no crew
    end
    pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification", message = "[Governor] " .. line }) end)
    return f.ok == "1", line
end
if RegisterEvent then pcall(RegisterEvent, "AIChat.gov_seat", function(_, wire) pcall(A.GovSeatResult, wire) end) end

log("aic_govseat.lua loaded")
