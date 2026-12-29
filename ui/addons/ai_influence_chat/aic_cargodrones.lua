-- aic_cargodrones.lua - THE DOCKS' OWN COUNT OF CARGO DRONES RIDES ON A TRADE ORDER (597)
--
-- Live #1110b596: the Nereid (XL, no cargo drones) was rightly refused a sale at a defence platform that has none either (536).
-- Asked next to sell at the Argon Wharf, her captain refused again - "no cargo drones available for transfer at Argon Wharf" -
-- a reason nobody had checked. The raw dump showed why: the only trade fact on the Commander's line was the OLD refusal, about
-- the other station, matched to the new order by its words ("sell", "Smart Chips").
-- A capital ship with no cargo drones can still trade wherever the STATION has its own (vanilla order.trade.single.xml:190,
-- menu_map.lua's "missing drones" warning). So when the Commander's own captain of such a ship is given a trade order, the
-- engine's count for the station named in THIS order - and the stations on the captain's list that have their own drones -
-- goes FIRST on the Commander's line (the #569d method: a fact that must beat history rides on the question).
-- MD reads the counts at chat open (ai_influence_chat.xml Open_chat: scap, sdr, ndr). Nothing here orders or refuses anything:
-- the dock still judges the order when it is given (aic_opord_execution.xml, AIC SELL REJECTED).
AI_Influence = AI_Influence or {}
local A = AI_Influence
local function s(v) if v == nil then return "" end return tostring(v) end
local function log(m) if DebugError then DebugError("[AICHAT][DRONES] " .. tostring(m)) end end

A.DRONES_K = { named = 3, listed = 6 }   -- stations answered for by name; stations offered as somewhere that can
local TRADE_WORDS = { "sell", "buy", "purchase", "deliver", "supply", "unload", "offload", "trade" }

-- pure: is the line a trade order or a question about one?
function A.DroneAsksTrade(text)
    local low = " " .. s(text):lower() .. " "
    for _, w in ipairs(TRADE_WORDS) do
        if low:find("%f[%a]" .. w) then return true end
    end
    return false
end

-- pure: does `core` stand in `low` as whole words?
local function whole(low, core)
    local from = 1
    while true do
        local a, b = low:find(core, from, true)
        if not a then return false end
        local before, after = low:sub(a - 1, a - 1), low:sub(b + 1, b + 1)
        if not before:find("%a") and not after:find("%a") then return true end
        from = a + 1
    end
end

-- pure: the stations of the captain's list ({ id, name, sec }) that the line names. A station code in the line decides alone
-- (two stations can share a name); else the name without its owner's tag ("ARG Argon Wharf" -> "argon wharf"); else the name
-- without its number ("Microchip Factory" names I and III both, and each is answered for).
function A.DroneStationsNamed(stations, text)
    local line = s(text)
    local low = " " .. line:lower() .. " "
    local byCode, byName, byKind = {}, {}, {}
    for _, st in ipairs(stations or {}) do
        local id, nm = s(st.id), s(st.name)
        if id ~= "" and line:find(id, 1, true) then
            byCode[#byCode + 1] = st
        elseif nm ~= "" then
            local core = nm:gsub("^%u%u%u%s+", ""):lower()
            local kind = core:gsub("%s+[ivx]+$", "")
            if #core >= 6 and whole(low, core) then byName[#byName + 1] = st
            elseif #kind >= 6 and kind ~= core and whole(low, kind) then byKind[#byKind + 1] = st end
        end
    end
    if #byCode > 0 then return byCode end
    if #byName > 0 then return byName end
    return byKind
end

local function label(st)
    local id, nm = s(st.id), s(st.name)
    return (id ~= "") and (nm .. " " .. id) or nm
end

-- pure: the line for the Commander's message, or nil. ctx carries the engine's counts read at chat open: scap ("1" = the
-- speaker's ship is L or XL), sdr (cargo drones aboard it), ndr (codes of the listed stations that have their own, ";"-joined).
-- stations = the stations MD counted (ctx.nsta - never a longer list: a station nobody counted must not be called drone-less).
-- Nil unless: a capital ship, none aboard, the counts are on the wire, a trade line.
function A.DroneFactsFor(ctx, text, stations)
    if type(ctx) ~= "table" or ctx.ndr == nil or s(ctx.scap) ~= "1" then return nil end
    if (tonumber(ctx.sdr) or 0) > 0 then return nil end
    if not A.DroneAsksTrade(text) then return nil end
    local has = {}
    for code in s(ctx.ndr):gmatch("[^;]+") do has[code] = true end
    local ship = s(ctx.npc_ship) ~= "" and s(ctx.npc_ship) or "your ship"
    local named = A.DroneStationsNamed(stations, text)
    local parts, anyNo = {}, false
    for i, st in ipairs(named) do
        if i > A.DRONES_K.named then break end
        if has[s(st.id)] then
            parts[#parts + 1] = label(st) .. " HAS cargo drones of its own - a ship of your size CAN move cargo there, and lack of"
                .. " drones is no reason to refuse this order"
        else
            anyNo = true
            parts[#parts + 1] = label(st) .. " has NO cargo drones either - your ship cannot move cargo there"
        end
    end
    local out = "CARGO DRONES - THE DOCKS' OWN COUNT RIGHT NOW"
        .. ((#parts > 0) and ", for the station named in THIS order (a refusal recorded at another station was about that station only"
                             .. " and does not carry over): "
            or " (a refusal recorded at one station is about that station only and does not carry over to another): ")
        .. ship .. " carries no cargo drones, so it can move cargo only at a station that has its own. "
    if #parts > 0 then out = out .. table.concat(parts, ". ") .. ". " end
    if #parts == 0 or anyNo then
        local can = {}
        for _, st in ipairs(stations or {}) do
            if has[s(st.id)] and #can < A.DRONES_K.listed then can[#can + 1] = label(st) end
        end
        if #can > 0 then
            out = out .. (anyNo and "Tell the Commander so, and in the same reply name these stations" or "Name these stations")
                .. " on your list, which DO have their own cargo drones, as where your ship could trade: "
                .. table.concat(can, "; ") .. ". "
        else
            out = out .. (anyNo and "Tell the Commander so. " or "") .. "No station on your list has cargo drones of its own. "
        end
    end
    if #parts == 0 then
        out = out .. "A station that is not on your list has not been counted: for that one the dock answers when the order is given. "
    end
    return out .. "Whether a station is buying or selling the ware is the dock's answer when the order is given - you cannot know it"
        .. " beforehand"
end

log("aic_cargodrones.lua loaded")
