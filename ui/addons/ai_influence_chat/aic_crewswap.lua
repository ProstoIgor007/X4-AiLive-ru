-- aic_crewswap.lua - CREW-MOVE slice 1 (ledger CREW-MOVE approved by Ken 2026-11-07, BY SHUTTLE; Ken 2026-11-27: "our mod will
-- need some way to swap captains anyway ... build the swap captains function then test it"): TWO CAPTAINS CHANGE SHIPS FOR REAL.
--
-- The engine's own crew transfer (vanilla menu_map.lua PerformCrewExchange2, the "Exchange captains" button) moves both captains
-- by shuttle, with a distance delay; the NPC seeds are unchanged, so every AiLive record (npc<seed>: rank, NCM grade, honours,
-- memory) follows the person. Nothing is hired, spawned or teleported.
--   1. A.CrewSwapCheck(a, b)  - the engine's dry run (checkonly): "" = it would go, else the engine's reason in plain words.
--   2. A.CrewSwapStart(a, b)  - the real exchange; returns the two seeds in flight.
--   3. Each 1 s poll (MD AIChat.poll) reads IsPersonTransferScheduled / HasPersonArrived for both: only when BOTH are aboard
--      their new ship is the swap reported done ("AIC CREWSWAP aboard"). Ordered, in transit and aboard stay distinct.
-- Entry points (slice 1): the chat-box dev command "/swapcaptains <idcode> <idcode>" ("/swapcaptains" alone reports what is in
-- flight). Consumers to come (see Notion CREW-MOVE): a relieved or charged captain taken off his ship, a promotion to a larger
-- hull, a commissioned graduate taking an M ship, a rescued officer back to a helm, the player's "take command of the X".
-- ASCII only in every literal.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][CREWSWAP] " .. tostring(m)) end end

local okffi, ffi = pcall(require, "ffi")
local C = okffi and ffi.C or nil
local function cdef(d) if okffi then pcall(ffi.cdef, d) end end
cdef("typedef uint64_t UniverseID;")
cdef("typedef uint64_t NPCSeed;")
cdef("typedef struct { const char* reason; NPCSeed person; NPCSeed partnerperson; } UICrewExchangeResult;")
cdef("UICrewExchangeResult PerformCrewExchange2(UniverseID controllableid, UniverseID partnercontrollableid, NPCSeed* npcs, uint32_t numnpcs, NPCSeed* partnernpcs, uint32_t numpartnernpcs, NPCSeed captainfromcontainer, NPCSeed captainfrompartner, bool exchangecaptains, bool checkonly);")
cdef("bool HasPersonArrived(UniverseID controllableid, NPCSeed person);")
cdef("bool IsPersonTransferScheduled(UniverseID controllableid, NPCSeed person);")
cdef("uint32_t GetNumAllFactionShips(const char* factionid);")
cdef("uint32_t GetAllFactionShips(UniverseID* result, uint32_t resultlen, const char* factionid);")
cdef("UniverseID GetPlayerOccupiedShipID(void);")
cdef("bool IsComponentClass(UniverseID componentid, const char* classname);")
-- 904 (live 903: GetComponentData "class" read nil): the hull class the engine answers for
local function hullClass(sid)
    for _, c in ipairs({ "ship_xl", "ship_l", "ship_m", "ship_s", "ship_xs" }) do
        local ok, yes = pcall(function() return C.IsComponentClass(sid, c) end)
        if ok and yes then return c:sub(6):upper() end
    end
    return "?"
end

local function s(x) return tostring(x == nil and "" or x) end

-- pure: the engine's reason (menu_map.lua 13128) -> the player's words
local REASON = {
    invalid = "one of the ships cannot exchange crew",
    sameposition = "both are the same ship",
    intransit = "someone is already on a shuttle between them",
    nofreespace = "there is no free berth",
    pilotbusy = "a captain cannot leave the helm right now",
    previouspilotbusy = "the other captain cannot leave the helm right now",
    shiptraderbusy = "a captain is busy with a trade right now",
    postoccupied = "the post is taken",
}
function A.CrewSwapReason(code)
    code = s(code)
    if code == "" then return "" end
    return REASON[code] or ("the engine refused it (" .. code .. ")")
end

-- pure: "/swapcaptains AAA-111 BBB-222" -> "AAA-111", "BBB-222" | nil (status) | false, why
function A.CrewSwapParse(text)
    local low = s(text):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if low == "/swapcaptains" then return nil end
    local a, b = low:match("^/swapcaptains%s+(%a%a%a%-%d%d%d)%s+(%a%a%a%-%d%d%d)$")
    if not a then return false, "use /swapcaptains <id code> <id code>, e.g. /swapcaptains BLX-374 KRN-123" end
    if a == b then return false, "name two different ships" end
    return a:upper(), b:upper()
end

-- the player's ships by id code (live; nil off the engine)
local function shipByCode(idc)
    if not (C and GetComponentData) then return nil end
    local ok, hit = pcall(function()
        local n = C.GetNumAllFactionShips("player")
        if n == 0 then return nil end
        local buf = ffi.new("UniverseID[?]", n)
        n = C.GetAllFactionShips(buf, n, "player")
        for i = 0, n - 1 do
            local sid = ConvertStringTo64Bit(tostring(buf[i]))
            local code, name = GetComponentData(sid, "idcode", "name")
            if s(code) == idc then return { id = sid, idc = idc, name = s(name), cls = hullClass(sid) } end
        end
        return nil
    end)
    return ok and hit or nil
end
local function captainName(sid)
    local nm = ""
    pcall(function()
        local p = GetComponentData(sid, "assignedaipilot")
        if p and p ~= 0 then nm = s(GetComponentData(ConvertStringTo64Bit(tostring(p)), "name")) end
    end)
    return nm
end

local function exchange(a, b, checkOnly)
    local ok, r = pcall(function()
        local none = ffi.new("NPCSeed[1]")
        return C.PerformCrewExchange2(a.id, b.id, none, 0, none, 0, 0, 0, true, checkOnly)
    end)
    if not ok then return nil, "the engine call failed: " .. s(r) end
    local reason = (r.reason ~= nil) and ffi.string(r.reason) or ""
    return { reason = reason, person = r.person, partner = r.partnerperson }
end

-- the dry run -> "" (it would go) or the reason; a, b are id codes
function A.CrewSwapCheck(ida, idb)
    if not C then return "the engine is not reachable from here" end
    local a, b = shipByCode(ida), shipByCode(idb)
    if not a then return "no ship of yours is " .. s(ida) end
    if not b then return "no ship of yours is " .. s(idb) end
    local occ = tostring(C.GetPlayerOccupiedShipID())
    if tostring(a.id) == occ or tostring(b.id) == occ then return "you are at the controls of one of them" end
    if captainName(a.id) == "" or captainName(b.id) == "" then return "both ships need a captain to exchange" end
    local r, err = exchange(a, b, true)
    if not r then return err end
    return A.CrewSwapReason(r.reason), a, b
end

A._crewSwap = A._crewSwap or { flights = {} }
local S = A._crewSwap

-- the real exchange -> true, line | false, why
function A.CrewSwapStart(ida, idb, why)
    local reason, a, b = A.CrewSwapCheck(ida, idb)
    if reason ~= "" then log("AIC CREWSWAP refused " .. s(ida) .. " <-> " .. s(idb) .. ": " .. s(reason)); return false, reason end
    local ca, cb = captainName(a.id), captainName(b.id)
    local r, err = exchange(a, b, false)
    if not r then return false, err end
    if r.reason ~= "" then log("AIC CREWSWAP refused at the exchange: " .. r.reason); return false, A.CrewSwapReason(r.reason) end
    local f = { a = a, b = b, ca = ca, cb = cb, pa = r.person, pb = r.partner, why = s(why), at = (GetCurTime and GetCurTime()) or 0 }
    S.flights[#S.flights + 1] = f
    log("AIC CREWSWAP ordered " .. a.idc .. " (" .. ca .. ", " .. a.cls .. ") <-> " .. b.idc .. " (" .. cb .. ", " .. b.cls .. ")"
        .. " seeds " .. tostring(r.person) .. "/" .. tostring(r.partnerperson) .. ((f.why ~= "") and (" - " .. f.why) or ""))
    return true, ca .. " and " .. cb .. " are exchanging ships by shuttle: " .. ca .. " to the " .. b.name .. ", " .. cb .. " to the " .. a.name .. "."
end

-- one flight's state -> aboard when that ship's assigned captain IS the person sent to it (904, live 903: the exchange result
-- carries no usable seeds - 0/nil - so arrival is read from the helms themselves, as vanilla's crew menu reads "assignedaipilot")
local function landed(ship, name)
    return s(name) ~= "" and captainName(ship) == s(name)
end
function A.CrewSwapPoll()
    if not C or #S.flights == 0 then return end
    local keep = {}
    for _, f in ipairs(S.flights) do
        -- the person who left A arrives on B, and the other way round
        local onB, onA = landed(f.b.id, f.ca), landed(f.a.id, f.cb)
        if onB and onA then
            if not f.settle then
                local line = f.ca .. " now commands the " .. f.b.name .. " and " .. f.cb .. " the " .. f.a.name .. "."
                log("AIC CREWSWAP aboard " .. f.a.idc .. " <-> " .. f.b.idc .. ": " .. line .. " (helms now " .. captainName(f.a.id) .. " / " .. captainName(f.b.id) .. ")")
                S.last = line
                f.settle = 0
            end
            -- CLAUDE builds 1008-1009 (#164, live): the helms read swapped at once, but MD's census (ship.pilot.seed?) misses both
            -- captains for minutes after an exchange ("ROSTER LEFT ...", 15 -> 13, still at +5 s; back by the next 10-minute pass).
            -- So the swap checks its own result: ask the census 5 polls after landing, and until the roster shows each captain on
            -- the new ship ask again every 30 polls, at most 10 times (5 minutes), then say so.
            f.settle = f.settle + 1
            local settle = A.CREWSWAP_SETTLE_POLLS or 5
            local function onRoster()
                local okB, okA = false, false
                for _, o in ipairs(A._corpsOfficersAll or {}) do
                    if s(o.name) == s(f.ca) and s(o.id) == s(f.b.idc) then okB = true end
                    if s(o.name) == s(f.cb) and s(o.id) == s(f.a.idc) then okA = true end
                end
                return okB and okA
            end
            if f.settle <= settle then
                keep[#keep + 1] = f
            elseif f.asked and onRoster() then
                log("AIC CREWSWAP roster confirmed " .. f.a.idc .. " <-> " .. f.b.idc .. " after " .. tostring(f.asks) .. " census ask(s)")
            elseif not f.asked or f.settle - f.asked >= (A.CREWSWAP_REASK_POLLS or 30) then
                if (f.asks or 0) >= (A.CREWSWAP_MAX_ASKS or 10) then
                    log("AIC CREWSWAP roster still lacks " .. s(f.ca) .. " / " .. s(f.cb) .. " after " .. tostring(f.asks) .. " census asks; the 10-minute census will pick them up")
                else
                    f.asked, f.asks = f.settle, (f.asks or 0) + 1
                    if A.CorpsRefresh then pcall(A.CorpsRefresh)
                    elseif AddUITriggeredEvent then pcall(AddUITriggeredEvent, "ai_influence", "corps_scope", {}) end   -- the corps census reads the new helms
                    keep[#keep + 1] = f
                end
            else
                keep[#keep + 1] = f
            end
        else
            keep[#keep + 1] = f
        end
    end
    S.flights = keep
end
if RegisterEvent then RegisterEvent("AIChat.poll", function() pcall(A.CrewSwapPoll) end) end

-- the chat-box dev command (aic_menu.lua) -> the line shown in the channel
function A.CrewSwapCommand(text)
    local a, b = A.CrewSwapParse(text)
    if a == nil then
        if #S.flights == 0 then return "[No captains are on a shuttle." .. (S.last and (" Last exchange: " .. S.last) or "") .. "]" end
        local t = {}
        for _, f in ipairs(S.flights) do t[#t + 1] = f.ca .. " (" .. f.a.idc .. " -> " .. f.b.idc .. ") and " .. f.cb .. " (" .. f.b.idc .. " -> " .. f.a.idc .. ")" end
        return "[In transit: " .. table.concat(t, "; ") .. ".]"
    end
    if a == false then return "[" .. s(b) .. ".]" end
    local ok, line = A.CrewSwapStart(a, b, "dev command")
    if not ok then return "[No exchange: " .. s(line) .. ".]" end
    return "[" .. line .. " The exchange is done when both are aboard - type /swapcaptains to check.]"
end

log("aic_crewswap.lua loaded (engine crew exchange " .. ((C and "reachable") or "NOT reachable") .. ")")
