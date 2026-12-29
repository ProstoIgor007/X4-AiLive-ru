-- aic_govfit.lua - GOV 6 slice 1 (GOV-POWERS-1, Ken 2026-11-22; Claude, Gemini offline 2026-11-26): HAVE THE GOVERNOR FIT
-- CARGO DRONES. The station rounds (aic_steward.lua) tell a governor which of your stations have no cargo drones; until now he could
-- only report it ("arranged for 22 cargo drones" was a claim, not a power - HONEST-POWERS-1 stopped it). Now:
--   1. In conversation with HIS governor, the commander asks for cargo drones for one of the governor's stations ("get cargo
--      drones for the mining outpost", "order 10 cargo drones"). The station is the one he names, else the first the rounds flag
--      "no cargo drones aboard"; the number is the one he names, else enough to fill its unit room - never above the room.
--   2. The order goes on the table (the payment law: two presses) - nothing is minted and no credit moves now: the station's own
--      manager buys the drones later, from the station's account, through the normal economy.
--   3. The second press raises the station's real supply order for that transport-drone type (vanilla menu_station_overview:
--      UpdateSupplyOverrides, every other override kept; amount = the total in auto supply, total minus stored in manual supply)
--      and reads it back. Only a read-back that matches is reported as ordered, in the conversation and in the governor's log.
-- SETTINGS > ECONOMIC > GOVERNORS "Governors fit station drones" ASK FIRST* / OFF. No model call of its own. Gate: govfitgate.
-- ASCII only in every literal.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][GOVFIT] " .. tostring(m)) end end

A.GOVFIT = A.GOVFIT or {}
if A.GOVFIT.mode == nil then A.GOVFIT.mode = 1 end   -- "Governors fit station drones" 1 ASK FIRST* / 2 ON (slice 2) / 0 OFF
A.GOVFIT_K = { maxOrder = 200, autoMax = 10 }   -- autoMax: ON orders at most this many per station per review (your money, his initiative)

local okffi, ffi = pcall(require, "ffi")
local C = okffi and ffi.C or nil
local function cdef(d) if okffi then pcall(ffi.cdef, d) end end   -- one already declared in the shared namespace is simply there
cdef("typedef uint64_t UniverseID;")
cdef("typedef struct { const char* macro; int amount; } SupplyOverride;")                                    -- menu_station_overview 48-51
cdef("uint32_t GetNumSupplyOrders(UniverseID containerid, bool defaultorders);")
cdef("uint32_t GetSupplyOrders(SupplyOverride* result, uint32_t resultlen, UniverseID containerid, bool defaultorders);")
cdef("bool IsSupplyManual(UniverseID containerid, const char* type);")
cdef("void UpdateSupplyOverrides(UniverseID containerid, SupplyOverride* overrides, uint32_t numoverrides);")

local function s(x) return tostring(x == nil and "" or x) end
local function num(x) return tonumber(x) or 0 end
local function now() return (GetCurTime and tonumber(GetCurTime())) or 0 end
local function has(low, list) for _, w in ipairs(list) do if low:find(w, 1, true) then return true end end return false end

-- ---------------------------------------------------------------- 1. the ask
local ASK = { "order", "buy", "get ", "get us", "fit", "send", "supply", "stock", "equip", "need", "want", "arrange", "provide", "purchase" }
local NOT_ASK = { "don't", "do not", "dont ", "no more drones", "cancel", "stop ordering", "never order" }
local OTHER = { "defence drone", "defense drone", "combat drone", "repair drone", "build drone", "building drone", "mining drone" }
-- pure: does the line ask for cargo drones? -> { n = number or nil } or nil
function A.GovFitAsk(text)
    local low = " " .. s(text):lower():gsub("%s+", " ") .. " "
    if not low:find("drone", 1, true) then return nil end
    if has(low, OTHER) and not low:find("cargo", 1, true) and not low:find("transport", 1, true) then return nil end
    if not has(low, ASK) or has(low, NOT_ASK) then return nil end
    local n = tonumber(low:match("(%d+)%s+cargo drones?") or low:match("(%d+)%s+transport drones?") or low:match("(%d+)%s+drones?"))
    return { n = n }
end

-- words that name no particular station: races, and what every station is
local COMMON = { argon = true, teladi = true, paranid = true, split = true, boron = true, terran = true, antigone = true, xenon = true,
    station = true, unit = true, basic = true, your = true, their = true, with = true, from = true, ["for"] = true, the = true }
-- pure: which of his stations, and how many -> { row, n } or nil, why. rows = station rounds rows (aic_steward StewardAll) already
-- scoped to his sectors; ask = GovFitAsk's answer.
function A.GovFitPick(rows, ask, text)
    if type(rows) ~= "table" or #rows == 0 then return nil, "none of your stations is in his sectors" end
    local low = " " .. s(text):lower():gsub("%s+", " ") .. " "
    local pick
    -- the station he names: its id code outright, else the one whose distinctive name words he used most (live 872: "Argon" in
    -- "the Argon Mining Outpost" picked the Argon Administration Unit - a race word names no station). A tie names none.
    for _, r in ipairs(rows) do if s(r.idc) ~= "" and low:find(s(r.idc):lower(), 1, true) then pick = r; break end end
    if not pick then
        local best, bestN, tie = nil, 0, false
        for _, r in ipairs(rows) do
            local n = 0
            for w in s(r.name):lower():gmatch("%a+") do
                if #w >= 4 and not COMMON[w] and low:find(w, 1, true) then n = n + 1 end
            end
            if n > bestN then best, bestN, tie = r, n, false elseif n > 0 and n == bestN then tie = true end
        end
        if best and tie then return nil, "name the station by its id code - more than one of his stations fits" end
        pick = best
    end
    if not pick then
        for _, r in ipairs(rows) do if num(r.drones) == 0 and num(r.unitCap) > 0 then pick = r; break end end
    end
    if not pick then return nil, "name the station - none of his stations is short of cargo drones" end
    local room = num(pick.unitCap) - num(pick.unitStored)
    if num(pick.unitCap) <= 0 then return nil, s(pick.name) .. " has no room for drones" end
    if room <= 0 then return nil, s(pick.name) .. " has no free room for more drones" end
    local n = math.floor(num(ask and ask.n))
    if n <= 0 then n = room end
    n = math.min(n, room, A.GOVFIT_K.maxOrder)
    return { row = pick, n = n }
end

-- pure: the new override for one transport-drone macro, every other override kept.
-- existing = { [macro] = amount }; stored = drones of that macro aboard; auto = the station's own (automatic) supply.
-- auto: the override is the total to hold -> at least stored + n (an existing larger target stands); manual: the amount still to
-- order -> what was already pending + n. -> overrides (macro -> amount), the new amount, changed?
function A.GovFitOverrides(existing, macro, stored, n, auto)
    local out = {}
    for m, a in pairs(type(existing) == "table" and existing or {}) do out[m] = a end
    local before = num(out[macro])
    local new
    if auto then new = math.max(before, num(stored) + num(n)) else new = before + num(n) end
    out[macro] = new
    return out, new, new ~= before
end

-- ---------------------------------------------------------------- the governor and his stations (live; nil off the engine)
local function holderFor(token)
    if type(A.OfficeWarrant) ~= "function" or s(token) == "" then return nil end
    local ok, w = pcall(A.OfficeWarrant, "governor", "player")
    if not ok or type(w) ~= "table" then return nil end
    for _, h in ipairs(w.holders or {}) do if h.token == token then return h end end
    return nil
end
local function stationsIn(holder)
    local names = {}
    for _, sec in ipairs(holder.sectors or {}) do if type(sec) == "table" and s(sec.name) ~= "" then names[#names + 1] = sec.name end end
    if #names == 0 or not A.StewardAll then return nil end
    local rows = A.StewardAll()
    if type(rows) ~= "table" then return nil end
    local mine = {}
    for _, r in ipairs(rows) do if A.StewardInScope and A.StewardInScope(r.sector, names) then mine[#mine + 1] = r end end
    return mine
end

-- after a reply (aic_uix.lua, the owned-crew hooks): his own governor asked for cargo drones -> the order on the table, false
-- (asked, but nothing can be ordered - he is told why), or nil (not this)
function A.GovFitNote(token, ctx, text)
    if tonumber(A.GOVFIT.mode) == 0 or type(ctx) ~= "table" then return nil end
    local ask = A.GovFitAsk(text)
    if not ask then return nil end
    local holder = holderFor(token)
    if not holder then log("GOVFIT asked of " .. s(ctx.target) .. " - not one of your governors"); return nil end
    local tmg = rawget(_G, "X4_Terminal_Menu")
    if not (tmg and tmg.currentContext and s(tmg.currentContext.target) == s(ctx.target)) then log("GOVFIT asked, but not in the open channel"); return nil end
    if tmg._pendingAction then log("GOVFIT not put on the table - another proposal is waiting for an answer"); return false end
    local rows = stationsIn(holder)
    local pick, why = A.GovFitPick(rows, ask, text)
    if not pick then
        if A.ChanRecordAfterReply then A.ChanRecordAfterReply(ctx.target, "[No drone order: " .. s(why) .. ".]") end
        log("GOVFIT asked, nothing to order: " .. s(why))
        return false
    end
    local r = pick.row
    local tx = "gf" .. s(r.idc) .. math.floor(now()) .. pick.n
    tmg._pendingAction = { control = "aic_gov_fit", govfit = true, credits = 0, station = r.id, stationName = s(r.name), idc = s(r.idc),
        sector = s(r.sector), n = pick.n, payname = s(r.name), by = s(ctx.target), seed = s(ctx.seed or ctx.npc_seed or ""), tx = tx, token = s(token) }
    tmg._payArmed = nil
    if A.ChanRecordAfterReply then
        A.ChanRecordAfterReply(ctx.target, "[Drone order: " .. pick.n .. " cargo drones for " .. s(r.name) .. " (" .. s(r.sector) .. ")."
            .. " Its manager buys them from the station's own account. Confirm below; nothing is ordered until you do.]")
    end
    log("GOVFIT offered tx=" .. tx .. ": " .. pick.n .. " cargo drones for " .. s(r.idc) .. " " .. s(r.name))
    return tmg._pendingAction
end
-- the governor's turn note (aic_providers.lua, the serving-governor block): asked for cargo drones, he knows on that same turn what
-- will go before the Commander - the station and the number, or why nothing can be ordered - so his words agree with the table
-- (live 872: he promised to "relay the price" and "complete the acquisition"; neither is his to do)
function A.GovFitPromptNote(token, text)
    if tonumber(A.GOVFIT.mode) == 0 then return "" end
    local ask = A.GovFitAsk(text)
    if not ask then return "" end
    local holder = holderFor(token)
    if not holder then return "" end
    local pick, why = A.GovFitPick(stationsIn(holder), ask, text)
    if not pick then
        return "\n\nTHE PLAYER IS ASKING YOU TO HAVE CARGO DRONES ORDERED, but nothing can be ordered: " .. s(why) .. ". Say so plainly;"
            .. " you have ordered nothing."
    end
    return "\n\nTHE PLAYER IS ASKING YOU TO HAVE CARGO DRONES ORDERED. You can: the order now goes before him to confirm - "
        .. pick.n .. " cargo drones for " .. s(pick.row.name) .. " (" .. s(pick.row.sector) .. "). Once he confirms, the station's own"
        .. " supply order is raised and its manager buys them from the station's account at market price. Nothing is ordered until he"
        .. " confirms, and there is no price or yard for you to fetch or relay. Say what you are putting forward and that it waits for his word."
end
-- pure-ish (aic_phrase.lua AttemptRead): an ask of his own governor for cargo drones is an instruction within the governor's power,
-- never a persuasion roll (live 872: "please order 5 cargo drones" rolled Persuade 5% and failed)
function A.GovFitTrueLine(ctx, text)
    if tonumber(A.GOVFIT.mode) == 0 or type(ctx) ~= "table" then return false end
    -- live 877: the first line after a hail is read before the context refresh fills ctx.gov - so his own office counts too
    if s(ctx.gov) == "" then
        local sd = s(ctx.seed or ctx.npc_seed or "")
        if sd == "" or not holderFor("npc" .. sd:gsub("%-", "m")) then return false end
    end
    return A.GovFitAsk(text) ~= nil
end
-- the inline gate (aic_uix.lua HubPending)
function A.GovFitHubPending(p)
    if type(p) ~= "table" or not p.govfit then return nil end
    return { kind = "DRONE ORDER", tx = p.tx, rows = {
        { label = "For", value = s(p.stationName) .. " (" .. s(p.sector) .. ")" },
        { label = "What", value = s(p.n) .. " cargo drones" },
        { label = "Paid by", value = "the station's own account, at market price, when its manager buys them", tone = "cost" },
        { label = "Now", value = "no credits move; the station's supply order is raised" } } }
end

-- the station's real supply order for its transport drones, raised by n and read back (shared by the press and ON)
-- -> true, { new, back, auto, macro } | false, why | false, "already", { new }
function A.GovFitRaise(id, n, name)
    if not (C and id) then return false, "the station cannot be reached" end
    local entries = GetUnitStorageData and GetUnitStorageData(id, "transport")
    if type(entries) ~= "table" or #entries == 0 then return false, s(name) .. " takes no cargo drones" end
    local best = entries[1]
    for _, e in ipairs(entries) do if num(e.amount) > num(best.amount) then best = e end end
    local macro = s(best.macro)
    if macro == "" then return false, "no cargo drone type for " .. s(name) end
    local ok, res = pcall(function()
        local auto = not C.IsSupplyManual(id, "units_trade")
        local existing = {}
        local n0 = C.GetNumSupplyOrders(id, false)
        if n0 > 0 then
            local buf = ffi.new("SupplyOverride[?]", n0)
            n0 = C.GetSupplyOrders(buf, n0, id, false)
            for i = 0, n0 - 1 do existing[ffi.string(buf[i].macro)] = buf[i].amount end
        end
        local over, new, changed = A.GovFitOverrides(existing, macro, num(best.amount), num(n), auto)
        if not changed then return { already = true, new = new } end
        local k = 0
        for _ in pairs(over) do k = k + 1 end
        local arr = ffi.new("SupplyOverride[?]", k)
        local i, keep = 0, {}
        for m, amt in pairs(over) do
            keep[#keep + 1] = m   -- the strings live until the call returns
            arr[i].macro = m
            arr[i].amount = amt
            i = i + 1
        end
        C.UpdateSupplyOverrides(id, arr, k)
        local back = 0
        local n1 = C.GetNumSupplyOrders(id, false)
        if n1 > 0 then
            local buf = ffi.new("SupplyOverride[?]", n1)
            n1 = C.GetSupplyOrders(buf, n1, id, false)
            for j = 0, n1 - 1 do if ffi.string(buf[j].macro) == macro then back = buf[j].amount end end
        end
        return { new = new, back = back, auto = auto, macro = macro }
    end)
    if not ok or type(res) ~= "table" then return false, "the station's supply order could not be changed (" .. s(res) .. ")" end
    if res.already then return false, "already", res end
    if num(res.back) ~= num(res.new) then return false, "the station's supply order did not take", res end
    return true, res
end

-- the cargo drones already on order at a station (its supply overrides for its transport-drone types) -> number, or nil off the engine
function A.GovFitOnOrder(id)
    if not (C and id) then return nil end
    local entries = GetUnitStorageData and GetUnitStorageData(id, "transport")
    if type(entries) ~= "table" then return nil end
    local mine = {}
    for _, e in ipairs(entries) do mine[s(e.macro)] = true end
    local ok, total = pcall(function()
        local t = 0
        local n0 = C.GetNumSupplyOrders(id, false)
        if n0 > 0 then
            local buf = ffi.new("SupplyOverride[?]", n0)
            n0 = C.GetSupplyOrders(buf, n0, id, false)
            for i = 0, n0 - 1 do if mine[ffi.string(buf[i].macro)] then t = t + num(buf[i].amount) end end
        end
        return t
    end)
    return ok and total or nil
end

-- the second press (aic_menu.lua): the station's real supply order, read back -> ok, the receipt line
function A.GovFitConfirm(pending, pid)
    if type(pending) ~= "table" or pending.control ~= "aic_gov_fit" then return false, "not a drone order" end
    if tonumber(A.GOVFIT.mode) == 0 then return false, "governors no longer fit station drones" end
    local ok, res, extra = A.GovFitRaise(pending.station, pending.n, pending.stationName)
    if not ok then
        if res == "already" then return false, s(pending.stationName) .. " already has that many cargo drones on order" end
        if extra then log("GOVFIT tx=" .. s(pending.tx) .. " read back " .. s(extra.back) .. " for " .. s(extra.new) .. " - not reported as ordered") end
        log("GOVFIT tx=" .. s(pending.tx) .. " not ordered: " .. s(res))
        return false, res
    end
    local line = "Ordered " .. s(pending.n) .. " cargo drones for " .. s(pending.stationName) .. " (" .. s(pending.sector) .. "): its manager"
        .. " buys them from the station's account."
    if A.GovLogRecord then pcall(A.GovLogRecord, line, "govfit|" .. s(pending.tx), now()) end
    if s(pending.token) ~= "" and A.WithCard and A.AddCardFact then
        pcall(A.WithCard, pending.token, function(card)
            A.AddCardFact(card, "At the Commander's word I had " .. s(pending.n) .. " cargo drones ordered for " .. s(pending.stationName) .. ".",
                "game_observed", 6, "governor")
        end)
    end
    log("GOVFIT tx=" .. s(pending.tx) .. " pid=" .. s(pid) .. ": " .. s(res.macro) .. " -> " .. s(res.new) .. " (" .. (res.auto and "auto" or "manual")
        .. " supply), read back " .. s(res.back))
    return true, line
end

-- slice 2 ON (aic_governor.lua's review handler, beside the ship-yard probe): at his review a governor raises the drone order of
-- each station of his that has no cargo drones and none on order - up to ten, inside its free room - himself; read back, logged,
-- and you are told. f = the review's own fields (gov, sectors). Nothing is ordered twice: an order already standing is left alone.
-- -> how many stations he ordered for
A._govfitAuto = A._govfitAuto or {}
function A.GovFitAuto(gid, f)
    if tonumber(A.GOVFIT.mode) ~= 2 or type(f) ~= "table" or not A.StewardAll then return 0 end
    local names = A.GovSectorList and A.GovSectorList(f.sectors) or {}
    if #names == 0 then return 0 end
    local rows = A.StewardAll()
    if type(rows) ~= "table" then return 0 end
    local done, t = 0, now()
    for _, r in ipairs(rows) do
        if A.StewardInScope and A.StewardInScope(r.sector, names) and num(r.drones) == 0 and num(r.unitCap) > 0
            and t - num(A._govfitAuto[s(r.idc)]) > 3600 then
            local room = math.min(num(r.unitCap) - num(r.unitStored), A.GOVFIT_K.autoMax)
            if room > 0 then
                A._govfitAuto[s(r.idc)] = t   -- one try an hour per station, whatever the answer
                -- live 875: a station with drones already on order (his own 5 from an earlier ASK FIRST) was raised to 10 - none on order means none
                local pending = A.GovFitOnOrder(r.id)
                local ok, res
                if pending == nil or pending > 0 then ok, res = false, (pending == nil) and "its supply orders could not be read" or "already"
                else ok, res = A.GovFitRaise(r.id, room, r.name) end
                if ok then
                    done = done + 1
                    local who = (s(f.gov) ~= "") and s(f.gov) or "Your governor"
                    local line = who .. " ordered " .. room .. " cargo drones for " .. s(r.name) .. " (" .. s(r.sector) .. ") on his own, as"
                        .. " you allowed: its manager buys them from the station's account."
                    if A.GovLogRecord then pcall(A.GovLogRecord, line, "govfitauto|" .. s(r.idc) .. "|" .. math.floor(t), t) end
                    pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification", message = "[Governor] " .. line }) end)
                    log("GOVFIT AUTO " .. s(gid) .. ": " .. s(r.idc) .. " " .. s(res.macro) .. " -> " .. s(res.new) .. ", read back " .. s(res.back))
                else
                    log("GOVFIT AUTO " .. s(gid) .. ": " .. s(r.idc) .. " left alone - " .. ((res == "already") and ("cargo drones already on order (" .. s(pending) .. ")") or s(res)))
                end
            end
        end
    end
    return done
end

log("aic_govfit.lua loaded")
