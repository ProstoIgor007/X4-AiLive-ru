-- aic_orders.lua - ENGINE FACTS ABOUT ORDERS THAT MD CANNOT READ (#473, ORDER-COVERAGE batch 1).
--
-- Its own file (aic_uix.lua is past the Forge editor's 500 KB display limit). Loaded after aic_uix.lua;
-- aic_uix calls in through AI_Influence.* at runtime.
--
-- WHY THIS EXISTS. The standing trade and mining jobs come in skill tiers (Basic, Advanced, Expert).
-- The map refuses a tier whose required skill is above the pilot's (menu_map.lua compares
-- orderdef.requiredSkill against GetEntityCombinedSkill(pilot, nil, "aipilot"), both 0-100). That
-- requirement lives in the engine's order definition and is readable only from Lua - MD has no way to
-- ask for it. So the requirement is read HERE, from the engine, and sent with the order; MD compares it
-- with the pilot's combinedskill (the same 0-100 number for the pilot's post). Nothing is written down
-- twice: if a patch changes a tier's requirement, the mod follows.

AI_Influence = AI_Influence or {}
-- Batch103: SETTINGS > MILITARY > ORDERS; OFF keeps the old ended-order note.
AI_Influence.ORDER_NOW_EACH = AI_Influence.ORDER_NOW_EACH ~= false

local ffi = require("ffi")
local C = ffi.C

local function log(msg)
    if DebugError then DebugError("[AICHAT][ORDERS] " .. tostring(msg)) end
end

-- Vanilla declares this struct in menu_map.lua and menu_interactmenu.lua; declaring it again is
-- harmless, and pcall keeps a load-order difference from ever costing the file.
pcall(function() ffi.cdef[[
    typedef struct {
        const char* id;
        const char* name;
        const char* icon;
        const char* description;
        const char* category;
        const char* categoryname;
        bool infinite;
        uint32_t requiredSkill;
    } OrderDefinition;
]] end)
pcall(function() ffi.cdef[[ bool GetOrderDefinition(OrderDefinition* result, const char* orderdef); ]] end)

-- #575b THE ENGINE'S OWN RECORD OF A FLEET CALL SIGN. MD has no property to read a fleet name back, and a sub-fleet's
-- name is not shown in the property list, so the receipt is read here from the engine (vanilla menu_map's call).
pcall(function() ffi.cdef[[ const char* GetFleetName(uint64_t controllableid); ]] end)
if RegisterEvent then
    RegisterEvent("AIChat.callsign_check", function(_, param)
        local ok, name = pcall(function()
            local id = ConvertStringTo64Bit(tostring(param))
            return ffi.string(C.GetFleetName(id))
        end)
        log("CALLSIGN READBACK param=" .. tostring(param) .. " (" .. type(param) .. ") engine fleet name="
            .. (ok and ("'" .. tostring(name) .. "'") or ("<unreadable: " .. tostring(name) .. ">")))
    end)
    -- #575d the call sign is the officer's own: it goes into his memory, so he uses it from then on
    RegisterEvent("AIChat.callsign_set", function(_, param)
        local p = {}
        for pair in string.gmatch(tostring(param or ""), "([^|]+)") do
            local eq = string.find(pair, "=")
            if eq then p[string.sub(pair, 1, eq - 1)] = string.sub(pair, eq + 1) end
        end
        local seed = tostring(p.seed or "")
        log("CALLSIGN " .. tostring(p.cmdid) .. " -> '" .. tostring(p.name) .. "' (" .. (p.top == "1" and "engine fleet name" or "sub-fleet, AiLive record") .. ")")
        if seed == "" or seed == "nil" or not (AI_Influence.LoadCard and AI_Influence.StoreCard) then return end
        local tok = "npc" .. string.gsub(seed, "%-", "m")
        AI_Influence.LoadCard(tok, function(card)
            card = (type(card) == "table") and card or AI_Influence.NewCard()
            if AI_Influence.AddCardFact then
                AI_Influence.AddCardFact(card, "My squadron's call sign is " .. tostring(p.name) .. " - I chose it.", "game_observed", 8, "identity")
            end
            AI_Influence.StoreCard(tok, card)
        end)
    end)
end

-- batch139: native weapon readiness. Equipment-library figures are base values, never live hit probabilities.
do
local profiles = {}
local function num(v) local n=tonumber(v); return n and n==n and n>=0 and n<math.huge and n or nil end
local function clean(v) return tostring(v or ""):gsub("[|~^;]", "/"):gsub("%s+", " ") end
function AI_Influence.ArmamentDescribe(raw)
    raw=tostring(raw or "")
    local base=raw:gsub(" LOADOUT{.-}", "")
    local items={}
    for macro,total,op in raw:gmatch("([%w_]+)#(%d+)#(%d+)") do
        local p=profiles[macro]
        if not p then
            p={name=macro}
            local ok,n,lib=pcall(function() return GetMacroData(macro,"name","infolibrary") end)
            if ok and n and n~="" then p.name=clean(n) end
            if ok and lib and lib~="" and GetLibraryEntry then
                local got,d=pcall(GetLibraryEntry,lib,macro)
                if got and type(d)=="table" then
                    local detail={}
                    -- Batch150: the catalogue's damage statistics are not units an officer says aloud.
                    -- Keep the source library intact; briefing facts use range, fire type and observed damage channels.
                    local range=num(d.range)
                    if range and range>0 then detail[#detail+1]="catalogue range "..string.format("%.0f",range).." metres" end
                    local beam=tonumber(d.isbeamweapon)==1 or d.isbeamweapon==true
                    local speed=num(d.bulletspeed)
                    if not beam and speed and speed>0 then detail[#detail+1]="projectile speed "..string.format("%.0f",speed).." metres per second" end
                    if tonumber(d.isbeamweapon)==1 or d.isbeamweapon==true then
                        detail[#detail+1]="beam/direct fire (not flak)"
                    end
                    local area,areaKnown=0,true
                    for _,key in ipairs({"hullshieldareadpshot","shieldonlyareadpshot","hullonlyareadpshot","hullnoshieldareadpshot"}) do
                        local x=num(d[key]);if x then area=area+x else areaKnown=false end
                    end
                    if areaKnown then detail[#detail+1]=(area>0) and "area damage present" or "no area damage" end
                    local h,s=num(d.hullshielddpshot),num(d.shieldonlydpshot)
                    local ho,hn=num(d.hullonlydpshot),num(d.hullnoshielddpshot)
                    if h and h>0 then detail[#detail+1]="direct damage affects hull and shields" end
                    if h and s and ho and hn and areaKnown and h==0 and ho==0 and hn==0 and area==0 and s>0 then
                        detail[#detail+1]="Shield-only weapon: cannot finish hull"
                    end
                    if p.name:lower():find("flak",1,true) then
                        detail[#detail+1]="Flak role: fighter screening; poor primary capital-killing capability, not zero damage"
                    end
                    p.detail=table.concat(detail,", ")
                end
            end
            -- Cache only within this UI lifetime, bound distinct fitted types. Unknown mod equipment stays unknown.
            local n=0;for _ in pairs(profiles) do n=n+1 end
            if n<256 then profiles[macro]=p end
        end
        items[#items+1]=p.name.." x"..total.." ("..op.." operational"..((p.detail and p.detail~="") and "; "..p.detail or "; performance data unavailable")..")"
    end
    return base..((#items>0) and (". Fitted equipment: "..table.concat(items,", ")) or "")
end
-- A missing observation is an explicit coverage state, not a negative inspection result.
function AI_Influence.ArmamentCoverageNote()
    return " READINESS COVERAGE: armament status is limited to the readings above; UNKNOWN readings remain unknown;"
        .." crew complement/fitness: NOT COVERED; other subsystem condition: NOT COVERED;"
        .." ammunition/consumables: NOT COVERED; turret settings/firing arcs: NOT COVERED."
        .." Separate current observations can resolve an uncovered area; otherwise report it as not checked."
        .." NOT COVERED is not a confirmed defect, and full hull/shields do not inspect those areas."
        .." An earlier all-clear is not a new inspection: do not repeat historic crew/overall readiness as a current finding."
        .." When asked for readiness, state confirmed limitations and which checks remain outstanding."
        .." IN-WORLD SPEECH: speak as an officer about weapons, range, fire, shields, armour and mission limitations."
        .." Never say DPS, damage per second, hit points, buffs, nerfs, aggro, stats or game mechanics in any player-facing words."
        .." Even if an earlier reply used those terms, do not repeat or quote them; describe the practical effect in character."
        .." Real weapon counts, distances, ammunition and firing/reload times are fine when observed; unknown values stay unknown."
        .." Do not invent physical units, strength ratings or numerical combat performance to replace omitted catalogue figures."
end
function AI_Influence.ArmamentMissionNote()
    return " MISSION SUITABILITY: summarize ONLY the listed fitted equipment against the assigned mission and known targets."
        .." Weapon-role statements apply only to the weapon they accompany; never transfer a role to another weapon."
        .." A beam is not flak. Do not invent splash damage, shield-only damage or missile dependence when absent from the readings."
        .." Consider the observed range, fire type, damage channels, projectile speed, mixed fits and separately known ammunition."
        .." Slow projectiles can struggle against fast fighters; catalogue/base figures do not guarantee combat damage."
        .." Unknown crew, ammo, turret orders or firing arcs stay unknown: do not turn these into either a confirmed fault or an all-clear."
        .." Do not claim fully crewed, no shortages, no other limitations or overall readiness from hull/shields and weapon counts alone."
        .." Give bounded strengths and limitations; never invent targets or a numerical victory probability."
end
-- CLAUDE build 1034 (#187 PROMPT-DIET-1): the readiness block with its long guidance replaced by one sentence - for decisions that
-- answer in orders (plan reviews, autonomy), not a spoken readiness report. The ships' readings are kept whole.
function AI_Influence.ArmamentCompact(s)
    if type(s) ~= "string" or s == "" then return s end
    local cut = s:find(" READINESS COVERAGE:", 1, true) or s:find("READINESS COVERAGE:", 1, true)
    if not cut then return s end
    return s:sub(1, cut - 1)
        .. " READINESS: use only observed weapons above; unchecked areas stay unknown; speak in-world without game-mechanics terms."
end
function AI_Influence.ArmamentPromptBlock(ctx)
    if type(ctx)~="table" then return "" end
    local rows={}
    if tostring(ctx.armament or "")~="" then rows[#rows+1]="OWN SHIP: "..AI_Influence.ArmamentDescribe(ctx.armament) end
    -- CLAUDE build 1033 (#187 PROMPT-DIET-1): ships with the same equipment share one entry ("RIH-315, RIH-316: ...") - a wing of
    -- identical fighters was described once per ship, word for word
    local order, byDesc = {}, {}
    for line in tostring(ctx.fleet or ""):gmatch("[^;]+") do
        local arm=line:match("%[ARMAMENT: (.-)%]")
        if arm and arm~="" then
            local id=line:match("%u%u%u%-%d+") or "a subordinate"
            local d=AI_Influence.ArmamentDescribe(arm)
            if not byDesc[d] then byDesc[d]={}; order[#order+1]=d end
            table.insert(byDesc[d], id)
        end
    end
    for _,d in ipairs(order) do rows[#rows+1]=table.concat(byDesc[d], ", ")..": "..d end
    if #rows==0 then return "" end
    return "\n\nWEAPON READINESS (current engine observations): "..table.concat(rows,". ")
        ..AI_Influence.ArmamentCoverageNote()
        ..((tostring(ctx.armament or ""):find("LOADOUT{",1,true) or tostring(ctx.fleet or ""):find("LOADOUT{",1,true)) and AI_Influence.ArmamentMissionNote() or "")
end
end
-- end batch139 readiness

local REQ = {}
-- The required skill (0-100) of a vanilla order, or nil when the engine does not know the id.
function AI_Influence.OrderRequiredSkill(id)
    id = tostring(id or "")
    if REQ[id] ~= nil then return REQ[id] or nil end
    local ok, val = pcall(function()
        local buf = ffi.new("OrderDefinition")
        if C.GetOrderDefinition(buf, id) then return tonumber(buf.requiredSkill) end
        return nil
    end)
    REQ[id] = (ok and val) or false
    log("requiredSkill " .. id .. " = " .. tostring(REQ[id]))
    return REQ[id] or nil
end

-- The tiered standing jobs. Keys are what MD reads; a tier whose requirement cannot be read is left
-- out, and MD then treats it as out of reach (falls back to Basic, which needs no skill).
local TIERS = { rqta = "TradeRoutine_Advanced", rqma = "MiningRoutine_Advanced", rqme = "MiningRoutine_Expert" }
-- #515 EVERY STEP CARRIES ITS ORDER'S SKILL FLOOR. Live: `police` was accepted and the engine dropped it 0.04 s
-- later (Police has <skill min="40"/>; the Asp's pilot was below it) - the #473 tier lesson, which had only
-- been applied to trade and mining. The verb's engine order id -> requiredSkill rides as `sk`; MD refuses the
-- step BEFORE it supersedes anything, with the numbers in the reason.
local VERB_ORDER = {
    police = "Police", patrol = "Patrol", escort = "ProtectShip", guard = "ProtectShip", follow = "Escort",
    standoff = "AICCarrierStandoff",
    explore = "Explore", collect = "CollectDropsInRadius", weapons_free = "AttackInRange", engage = "TacticalOrder",
    attack = "Attack", move_to = "MoveToObject", autosalvage = "SalvageRoutine", salvage = "SalvageInRadius",
    resupply = "GetSupplies", supply_fleet = "RestockSubordinates", mine = "MiningRoutine", trade = "TradeRoutine",
    prospect = "Prospect",
}
AI_Influence.VERB_ORDER = VERB_ORDER   -- read by both payload builders in aic_uix.lua

function AI_Influence.OrderTierPayload(payload)
    if type(payload) ~= "table" then return end
    for key, id in pairs(TIERS) do
        local r = AI_Influence.OrderRequiredSkill(id)
        if r then payload[key] = r end
    end
end

-- WARE NAME -> WARE ID. MD can only turn a spoken ware into a ware object by matching names inside a
-- list it already holds, and the list the economy verbs used - the ship's warebasket - is EMPTY on a
-- ship nobody has configured (proven #473: "Energy Cells" refused for a container Mercury). The engine's
-- id is looked up here from every economy ware's display name; MD resolves it with ware.{id} and then
-- checks the hull's own waretransport, so "can this ship carry it" is still the engine's answer.
pcall(function() ffi.cdef[[
    uint32_t GetNumWares(const char* tags, bool research, const char* licenceownerid, const char* exclusiontags);
    uint32_t GetWares(const char** result, uint32_t resultlen, const char* tags, bool research, const char* licenceownerid, const char* exclusiontags);
]] end)
local WARE_BY_NAME = nil
function AI_Influence.WareIdByName(name)
    name = string.lower(tostring(name or "")):gsub("^%s+", ""):gsub("%s+$", "")
    if name == "" then return nil end
    if not WARE_BY_NAME then
        WARE_BY_NAME = {}
        pcall(function()
            local n = C.GetNumWares("economy", false, nil, "")
            local buf = ffi.new("const char*[?]", n)
            n = C.GetWares(buf, n, "economy", false, nil, "")
            for i = 0, n - 1 do
                local id = ffi.string(buf[i])
                local wn = GetWareData(id, "name")
                if wn and wn ~= "" then WARE_BY_NAME[string.lower(wn)] = id end
            end
        end)
        local c = 0
        for _ in pairs(WARE_BY_NAME) do c = c + 1 end
        log("ware names indexed: " .. c)
    end
    return WARE_BY_NAME[name] or WARE_BY_NAME[(name:gsub("s$", ""))] or WARE_BY_NAME[name .. "s"]
end

-- ---------------------------------------------------------------- #706 THE SHIP'S REAL ORDER QUEUE (Research Gate "Truthful
-- live order-state conversations and mandate drift"). "What are you doing?" was answered from receipts (what WE issued)
-- and MD's one current-order id. The engine knows the whole queue: vanilla menu_interactmenu reads it with GetNumOrders /
-- GetOrders and GetOrderParams, and the default (standing) order with GetDefaultOrder. Read-only observation: nothing here
-- changes an order. Drift: if the last order the officer ACCEPTED is not what the ship is doing now, he is told it changed
-- without his hand - not who changed it (the record does not say).
pcall(function() ffi.cdef[[
    typedef struct {
        size_t queueidx;
        const char* state;
        const char* statename;
        const char* orderdef;
        size_t actualparams;
        bool enabled;
        bool isinfinite;
        bool issyncpointreached;
        bool istemporder;
    } Order;
]] end)
-- one declaration per pcall: vanilla may already have declared any of these, and one refusal must not skip the rest
pcall(function() ffi.cdef[[ uint32_t GetNumOrders(UniverseID controllableid); ]] end)
pcall(function() ffi.cdef[[ uint32_t GetOrders(Order* result, uint32_t resultlen, UniverseID controllableid); ]] end)
pcall(function() ffi.cdef[[ bool GetDefaultOrder(Order* result, UniverseID controllableid); ]] end)

local function orderName(def)
    local ok, nm = pcall(function()
        local buf = ffi.new("OrderDefinition")
        if C.GetOrderDefinition(buf, def) then return ffi.string(buf.name) end
    end)
    return (ok and nm and nm ~= "") and nm or def
end
-- CODEX NATIVE ORDER FAILURE EVIDENCE BEGIN
-- Same read-only ABI as vanilla9.00 menu_map.lua. Each declaration survives prior UI declarations.
pcall(function() ffi.cdef[[ typedef uint64_t AIOrderID; ]] end)
pcall(function() ffi.cdef[[
    typedef struct {
        uint32_t id;
        AIOrderID orderid;
        const char* orderdef;
        const char* message;
        double timestamp;
        bool wasdefaultorder;
        bool wasinloop;
    } OrderFailure;
]] end)
pcall(function() ffi.cdef[[ uint32_t GetNumOrderFailures(UniverseID controllableid, bool includelooporders); ]] end)
pcall(function() ffi.cdef[[ uint32_t GetOrderFailures(OrderFailure* result, uint32_t resultlen, UniverseID controllableid, bool includelooporders); ]] end)

local function failureNumber(x)
    local n = tonumber(x)
    return n and n == n and n > -math.huge and n < math.huge and n or nil
end
local function failureClip(s, limit)
    s = tostring(s or ""):gsub("[%z\1-\31\127]", " ")
    if #s <= limit then return s end
    local cut = limit - 3
    while cut > 0 do
        local b = s:byte(cut + 1)
        if not b or b < 128 or b > 191 then break end
        cut = cut - 1
    end
    return s:sub(1, cut) .. "..."
end
local function failureNow()
    local ok, n = pcall(function() return AI_Influence.GameSeconds and AI_Influence.GameSeconds() end)
    return ok and failureNumber(n) or nil
end

-- A failure record is a historical engine fact, NOT proof of which disposed order emitted an end event.
function AI_Influence.OrderFailuresRead(ship)
    local out = { available = false, complete = false, rows = {}, at = failureNow() }
    local ok, result = pcall(function()
        if not ship or ship == 0 or GetComponentData(ship, "owner") ~= "player" then return out end
        out.code = tostring(GetComponentData(ship, "idcode") or "")
        if out.code == "" then return out end
        local n = failureNumber(C.GetNumOrderFailures(ship, true))
        if not n or n < 0 or n ~= math.floor(n) or n > 4096 then return out end
        if n == 0 then out.available, out.complete = true, true; return out end
        local buf = ffi.new("OrderFailure[?]", n)
        local got = failureNumber(C.GetOrderFailures(buf, n, ship, true))
        if not got or got < 0 or got > n or got ~= math.floor(got) then return out end
        out.available, out.complete = true, got == n
        local seen = {}
        for i = 0, got - 1 do
            local read, row = pcall(function()
                local f = buf[i]
                local t, id = failureNumber(f.timestamp), failureNumber(f.id)
                -- ffi.string(NULL) is a process fault, not a catchable Lua error.
                if f.orderdef == nil or f.message == nil then return nil end
                local def, msg = ffi.string(f.orderdef), ffi.string(f.message)
                if not t or t < 0 or not id or id < 0 or id ~= math.floor(id) or def == "" or msg == ""
                    or type(f.wasdefaultorder) ~= "boolean" or type(f.wasinloop) ~= "boolean" then return nil end
                return { id = id, uid = tostring(f.orderid), def = def, message = failureClip(msg, 240), t = t,
                    standing = f.wasdefaultorder, loop = f.wasinloop }
            end)
            if not read or not row then out.complete = false
            else
                local key = tostring(row.id) .. ":" .. tostring(row.t) .. ":" .. row.def
                if not seen[key] then out.rows[#out.rows + 1] = row; seen[key] = true end
            end
        end
        local counted, after = pcall(C.GetNumOrderFailures, ship, true)
        if not counted or failureNumber(after) ~= n then out.complete = false end
        table.sort(out.rows, function(a, b) return a.t == b.t and a.id > b.id or a.t > b.t end)
        return out
    end)
    return ok and result or out
end

-- CLAUDE (Codex paused) 637 (live 2026-11-13: "ended 146 seconds ago" - officers recited seconds): a span of time as a person says it
local function spanWords(sec)
    sec = math.max(0, tonumber(sec) or 0)
    if sec < 45 then return "moments" end
    local m = math.floor(sec / 60 + 0.5)
    if m < 90 then return "about " .. m .. ((m == 1) and " minute" or " minutes") end
    local h = math.floor(sec / 3600 + 0.5)
    return "about " .. h .. ((h == 1) and " hour" or " hours")
end
AI_Influence.OrderSpanWords = spanWords
function AI_Influence.OrderFailureBlock(snapshot)
    if type(snapshot) ~= "table" or not snapshot.available or #(snapshot.rows or {}) == 0 then return "" end
    local lines = {}
    for i = 1, math.min(3, #snapshot.rows) do
        local row = snapshot.rows[i]
        local age = snapshot.at and snapshot.at >= row.t and math.floor(snapshot.at - row.t + 0.5) or nil
        lines[#lines + 1] = orderName(row.def) .. ": " .. row.message
            .. (age and (" (recorded " .. spanWords(age) .. " ago)") or " (age unknown)")
            .. (row.standing and " [standing behaviour]" or "") .. (row.loop and " [repeating queue]" or "")
    end
    return " YOUR SHIP'S RECORDED ORDER FAILURES: " .. table.concat(lines, "; ")
        .. ". These are dated past failures, not proof that the current order failed, and do not identify an unobserved underlying cause."
        .. ((not snapshot.complete or #snapshot.rows > #lines) and " Only part of the failure history is shown." or "")
end

-- F3: the saved watch's most recent observed end, not an invented queued-leg start or success.
local END_WORDS = {
    FINISHED = "It ran to its end; its objective is not confirmed.",
    COMPLETED = "Its recorded term completed; its objective is not confirmed.",
    -- 637 (live: "the go-to-sector order was cancelled by the engine"): an officer's words, the same limits
    CANCELLED = "It was called off before its end; nobody told you why, so give no reason.",
    REPLACED = "A newer order set replaced it before it finished.",
    INVALIDATED = "It could no longer be carried out.",
    UNKNOWN = "How it ended was not observed.",
    [""] = "How it ended was not retained in this older record.",
}
function AI_Influence.OrderEndDecode(wire)
    if type(wire) ~= "string" or #wire > 256 then return nil end
    local code, def, first, last, kind = wire:match("^(%u%u%u%-%d%d%d),([%w_.%-]*),(%d+),(%d+),(%u*)$")
    first, last = failureNumber(first), failureNumber(last)
    if not code or not first or not last or first > last or last > 9007199254740991 or END_WORDS[kind] == nil then return nil end
    return { code = code, def = def, first = first / 1000, last = last / 1000, kind = kind }
end
function AI_Influence.OrderEndBlock(snapshot, recorded)
    if type(snapshot) ~= "table" or type(recorded) ~= "table" or snapshot.code ~= recorded.code then return "" end
    local at = failureNumber(snapshot.at)
    -- The public game clock is floored; a just-observed end may be less than one second ahead of that floor.
    if not at or recorded.last > at + 1 then return "" end
    local age = math.max(0, math.floor(at - recorded.last + 0.5))
    local s = " YOUR SHIP'S LAST RECORDED ORDER END: " .. (recorded.def ~= "" and orderName(recorded.def) or "order type not retained")
        .. " ended " .. spanWords(age) .. " ago. " .. END_WORDS[recorded.kind]
        .. " That is when it ended, not how long the ship was at the task."
    if not snapshot.available then return s .. " What went wrong aboard, if anything, is unavailable to you; give no cause." end
    local lines, inPeriod = {}, 0
    for _, row in ipairs(snapshot.rows or {}) do
        if row.def == recorded.def and not row.standing and not row.loop and row.t <= at + 1 then
            if row.t >= recorded.first and row.t <= recorded.last + 0.001 then inPeriod = inPeriod + 1 end
            if #lines < 2 then
                local delta = math.floor(math.abs(recorded.last - row.t) + 0.5)
                local when = row.t > recorded.last + 0.001 and (spanWords(delta) .. " AFTER it ended; it does not establish why it ended")
                    or (spanWords(delta) .. " before it ended" .. (row.t < recorded.first and "; older than this order" or "; while this order ran"))
                lines[#lines + 1] = row.message .. " (" .. when .. ")"
            end
        end
    end
    if #lines > 0 then s = s .. " Trouble noted aboard on the same kind of order: " .. table.concat(lines, "; ") .. "." end
    if not snapshot.complete then s = s .. " You do not have the whole picture of what went wrong; do not say all was well."
    elseif inPeriod == 0 then s = s .. " Nothing went wrong aboard that you know of while it ran - that is not proof of success." end
    return s .. " Trouble noted while several orders were queued may belong to any of them: it does not identify which one."
        .. " Give it as it is noted; do not pin an early trouble on a later order or invent a timeout or another cause."
        .. " If this comes up, say it as you would to your commander, in a sentence - never as a log. The orders listed above are the ones in force."
end

-- The packet contains native idcode/definition/integer milliseconds only. No fuzzy name or current-chat lookup.
function AI_Influence.OrderFailureReportFacts(p)
    if type(p) ~= "table" or (p.kind ~= "order" and p.kind ~= "sitrep" and p.kind ~= "taskrep") then return "" end
    local packet = tostring(p.failwindows or "")
    local omitted = failureNumber(p.faillimited) or 0
    local malformed = p.faillimited ~= nil and (not failureNumber(p.faillimited) or omitted < 0 or omitted ~= math.floor(omitted))
    if packet == "" and omitted == 0 and not malformed then return "" end -- old watches retain their existing unknown outcome
    if #packet > 8000 then return " The ship's order-failure records could not be matched to this notification; the outcome remains unconfirmed." end
    local windows, wanted = {}, {}
    for item in packet:gmatch("([^;]+)") do
        local code, def, issued, ended = item:match("^(%u%u%u%-%d%d%d),([%w_.%-]+),(%d+),(%d+)$")
        issued, ended = failureNumber(issued), failureNumber(ended)
        if not code or not issued or not ended or issued > ended or ended > 9007199254740991 or #windows >= 40 then
            malformed = true
        else windows[#windows + 1] = { code = code, def = def, first = issued / 1000, last = ended / 1000 }; wanted[code] = true end
    end
    local ships = {}
    local resolve = pcall(function()
        local n = failureNumber(C.GetNumAllFactionShips("player"))
        if not n or n < 0 or n ~= math.floor(n) or n > 100000 then error("unreadable owned ships") end
        if n == 0 then return end
        local buf = ffi.new("UniverseID[?]", n)
        local got = failureNumber(C.GetAllFactionShips(buf, n, "player"))
        if not got or got < 0 or got > n or got ~= math.floor(got) then error("unreadable owned ships") end
        for i = 0, got - 1 do
            local found, id, code = pcall(function()
                local component = ConvertStringTo64Bit(tostring(buf[i]))
                return component, tostring(GetComponentData(component, "idcode") or "")
            end)
            if found and wanted[code] then
                local owned, owner = pcall(GetComponentData, id, "owner")
                if owned and owner == "player" then
                    if ships[code] ~= nil then ships[code] = false else ships[code] = id end
                end
            end
        end
    end)
    local lines, seen, cached, known, unknown, total = {}, {}, {}, 0, 0, 0
    local scopes, scopeSeen = {}, {}
    for _, win in ipairs(windows) do
        local snapshot = cached[win.code]
        if snapshot == nil then
            snapshot = resolve and ships[win.code] and AI_Influence.OrderFailuresRead(ships[win.code]) or false
            cached[win.code] = snapshot
        end
        if not snapshot or not snapshot.available or snapshot.code ~= win.code then unknown = unknown + 1
        else
            known = known + 1
            if not snapshot.complete then unknown = unknown + 1 end
            -- F8: a clean later window says nothing about an older failed patrol. Name what was actually read.
            local bounds = string.format("%.3f", win.first) .. "s; tracked end " .. string.format("%.3f", win.last) .. "s"
            local scopeKey = win.code .. "," .. win.def .. "," .. bounds
            if not scopeSeen[scopeKey] then
                scopeSeen[scopeKey] = true
                scopes[#scopes + 1] = win.code .. " - " .. failureClip(orderName(win.def), 80)
                    .. " [recorded dispatch " .. bounds .. "]"
            end
            for _, row in ipairs(snapshot.rows or {}) do
                -- Millisecond transport quantizes by <1ms. It is a record window, never an invented exact order ID.
                if row.def == win.def and row.t >= win.first and row.t <= win.last + 0.001
                    and not row.standing and not row.loop then
                    local key = win.code .. ":" .. tostring(row.id) .. ":" .. tostring(row.t) .. ":" .. row.def
                    if not seen[key] then
                        seen[key] = true; total = total + 1
                        if #lines < 6 then
                            local age = snapshot.at and snapshot.at >= row.t and math.floor(snapshot.at - row.t + 0.5) or nil
                            lines[#lines + 1] = win.code .. " - " .. orderName(row.def) .. ": " .. row.message
                                .. (age and (" (" .. age .. " seconds old when checked)") or " (age unknown when checked)")
                                .. " [about " .. math.floor(row.t - win.first + 0.5) .. " seconds after recorded dispatch]"
                        end
                    end
                end
            end
        end
    end
    local s = " SHIP ORDER-FAILURE RECORDS, read for the reported dispatch periods: "
    if #scopes > 0 then s = s .. "Inspected periods: " .. table.concat(scopes, "; ") .. ". " end
    if #lines > 0 then s = s .. table.concat(lines, "; ") .. "."
    elseif known > 0 then s = s .. "The currently retained records contain no matching failure in the inspected periods."
    else s = s .. "The ship records could not be inspected." end
    local partial = malformed or unknown > 0 or omitted > 0
    if partial then s = s .. " This is partial coverage; do not claim every ship or failure was checked." end
    if total > #lines then s = s .. (partial and " At least " or " ") .. total .. " matching failure records were read; " .. #lines .. " examples are shown." end
    return s .. " Outside the inspected periods, these findings do not assess earlier orders or erase earlier reported failures."
        .. " A missing retained failure is not proof of success. Recorded dispatch/end times do not identify each queued instruction's start or finish."
        .. " A notice that an order has ended can accompany a recorded failure. Report these actual recorded limitations;"
        .. " do not claim the objective was achieved from an order ending. These entries do not uniquely identify which queued"
        .. " instruction they belong to. Do not invent a cause or blame an unrelated task or officer.", total > 0 -- CODEX DEC122: lookup periods alone are not failures.
end
-- CODEX NATIVE ORDER FAILURE EVIDENCE END


-- one parameter as the player would read it in the order panel, or nil (internal, positions, lists, unreadable)
local function paramText(p)
    if type(p) ~= "table" or p.type == "internal" or p.value == nil then return nil end
    local label = tostring(p.text or p.name or "")
    local v = p.value
    local okV, txt = pcall(function()
        if p.type == "object" or p.type == "sector" or p.type == "ship" or p.type == "station" then
            local n = GetComponentData(v, "name")
            return (n and n ~= "") and n or nil
        elseif p.type == "ware" then return GetWareData(v, "name")
        elseif p.type == "bool" then
            -- Batch111: engine order booleans are numeric, as vanilla menu_map reads them.
            -- Lua treats zero as true. Preserve real booleans; omit unreadable values.
            if type(v) == "boolean" then return v and "yes" or "no" end
            local n = tonumber(v)
            return n and ((n ~= 0) and "yes" or "no") or nil
        elseif p.type == "time" then return tostring(math.floor((tonumber(v) or 0) + 0.5)) .. " s"
        elseif p.type == "length" then
            -- Vanilla's length control converts raw metres to km by /1000 (menu_map.lua).
            local metres = tonumber(v)
            return metres and (tostring(math.floor(metres + 0.5)) .. " m") or nil
        elseif p.type == "number" or p.type == "money" then return tostring(math.floor((tonumber(v) or 0) + 0.5))
        end
        return nil
    end)
    if not okV or not txt or label == "" then return nil end
    return label .. ": " .. tostring(txt)
end

-- live: the queue of a ship (64-bit id) -> { orders = { { def, name, state, temp, params = {text} } }, default = { def, name } } or nil
function AI_Influence.OrderQueueRead(ship)
    if not ship or ship == 0 then return nil end
    local ok, q = pcall(function()
        local out = { orders = {}, idcode = tostring(GetComponentData(ship, "idcode") or "") }
        -- Vanilla menu_map reads these percent properties. Failure is unknown,
        -- never a healthy default, and cannot discard an otherwise readable queue.
        for _, key in ipairs({"hullpercent", "shieldpercent"}) do
            local read, value = pcall(GetComponentData, ship, key)
            value = read and tonumber(value) or nil
            if value and value == value and value >= 0 and value <= 100 then out[key] = value end
        end
        local n = C.GetNumOrders(ship)
        if n > 0 then
            local buf = ffi.new("Order[?]", n)
            n = C.GetOrders(buf, n, ship)
            for i = 0, math.min(n, 5) - 1 do
                local def = ffi.string(buf[i].orderdef)
                local o = { def = def, name = orderName(def), state = ffi.string(buf[i].statename), temp = buf[i].istemporder, params = {} }
                local okP, params = pcall(GetOrderParams, ConvertStringToLuaID(tostring(ship)), i + 1)
                for _, p in ipairs(okP and type(params) == "table" and params or {}) do
                    local t = paramText(p)
                    if t and #o.params < 4 then o.params[#o.params + 1] = t end
                end
                out.orders[#out.orders + 1] = o
            end
        end
        local d = ffi.new("Order")
        if C.GetDefaultOrder(d, ship) then
            local def = ffi.string(d.orderdef)
            if def ~= "" then out.default = { def = def, name = orderName(def) } end
        end
        if AI_Influence.OrderFailuresRead then out.failures = AI_Influence.OrderFailuresRead(ship) end
        -- Only the component/correspondent just supplied by MD, still player-owned in the native failure read.
        local ended = AI_Influence._ctxOrderEnd
        if ended and AI_Influence._ctxShip == ship and ended.ship == ship and ended.record.code == out.idcode
            and out.failures and out.failures.code == out.idcode then out.recordedEnd = ended.record end
        return out
    end)
    if not ok then log("ORDERQUEUE unreadable: " .. tostring(q)) return nil end
    return q
end

-- pure: the queue as the officer may speak of it; and the drift between his last accepted order and the ship
-- pure: the last order of the CURRENT set that has ENDED ("step 1 withdraw to XNV-689: FINISHED - ..."), as verb, kind
function AI_Influence.OrderLastEnded(outc)
    local t = tostring(outc or "")
    local ei = t:find(" EARLIER: ", 1, true)
    if ei then t = t:sub(1, ei - 1) end
    local verb, kind
    for step in t:gmatch("([^;]+)") do
        local v, k = step:match("step %d+ ([%w_]+)[^:]*: (%u+)")
        if v and (k == "FINISHED" or k == "COMPLETED" or k == "CANCELLED" or k == "INVALIDATED" or k == "REPLACED") then verb, kind = v, k end
    end
    return verb, kind
end
-- pure: the same current-turn engine queue beside the player's line; OFF retains #724e's ended-order-only note
-- CLAUDE #215 (1146): is the player's line about the ship's condition?
AI_Influence.CONDITION_ASK = { "hull", "shield", "damage", "repair", "condition", "status", "sitrep", "report", "how is the ship",
    "how's the ship", "state of the ship", "how bad", "are you hurt", "injur", "casualt", "integrity" }
function AI_Influence.ConditionAsked(said)
    local t = string.lower(tostring(said or ""))
    for _, w in ipairs(AI_Influence.CONDITION_ASK) do if t:find(w, 1, true) then return true end end
    return false
end
-- GEMINI #215: pure - does one assistant turn genuinely speak of ship hull condition or repairs
-- (excluding X4 cargo/equipment/facility nouns like "Hull Parts", "repair drones", "repair dock")?
-- Returns matched (bool), reportedPct (number or nil; 100 for intact/undamaged/no hull damage).
function AI_Influence.ConditionTextMentions(txt, word)
    local w = tostring(word or "hull"):lower()
    local s = tostring(txt or ""):lower()
    if w == "hull" then
        s = s:gsub("%f[%a]hull%s+parts?%f[%A]", " ")
        local idx = s:find("%f[%a]hull") or s:find("%f[%a]structural%s+integrity%f[%A]")
        if not idx then return false, nil end
        local tail = s:sub(idx)
        local sentEnd = tail:find("[;!?]")
        local dot = tail:find("%.[%s%p]") or tail:find("%.$")
        if dot and (not sentEnd or dot < sentEnd) then sentEnd = dot end
        local sent = sentEnd and tail:sub(1, sentEnd - 1) or tail
        local sh = sent:find("%f[%a]shield")
        local beforeSh = sh and sent:sub(1, sh - 1) or nil
        local joint = beforeSh and (beforeSh:match("^hull%s+and%s+$") or beforeSh:match("^structural%s+integrity%s+and%s+$")) ~= nil
        local clause = (sh and not joint) and beforeSh or sent
        local pre = s:sub(math.max(1, idx - 24), idx - 1)
        local pct = tonumber(clause:match("(%d+%.?%d*)%s*%%") or clause:match("(%d+%.?%d*)%s+percent")
            or pre:match("(%d+%.?%d*)%s*%%%s*$") or pre:match("(%d+%.?%d*)%s+percent%s+$"))
        if not pct then
            if clause:find("%f[%a]intact%f[%A]") or clause:find("%f[%a]undamaged%f[%A]")
                or clause:find("%f[%a]unscathed%f[%A]") or clause:find("%f[%a]at%s+full%f[%A]")
                or clause:find("%f[%a]no%s+damage%f[%A]") or pre:find("%f[%a]intact%s+$")
                or pre:find("%f[%a]undamaged%s+$") or s:find("%f[%a]no%s+hull%s+damage%f[%A]") then
                pct = 100
            end
        end
        return true, pct
    elseif w == "repair" then
        s = s:gsub("%f[%a]repair%s+drones?%f[%A]", " ")
        s = s:gsub("%f[%a]repair%s+lasers?%f[%A]", " ")
        s = s:gsub("%f[%a]repair%s+docks?%f[%A]", " ")
        s = s:gsub("%f[%a]repair%s+bays?%f[%A]", " ")
        return s:find("%f[%a]repair") ~= nil, nil
    end
    return s:find("%f[%a]" .. w) ~= nil, nil
end
-- GEMINI #215: pure - did an earlier assistant turn in card.turns already speak of word ("hull" / "repair")?
function AI_Influence.ConditionToldInTurns(turns, word, curHull, lastIdx)
    if type(turns) ~= "table" then return false end
    local w = tostring(word or "hull"):lower()
    local ch = tonumber(curHull)
    local top = lastIdx and math.min(lastIdx, #turns) or #turns
    for i = top, 1, -1 do
        local t = turns[i]
        if type(t) == "table" and t.role == "assistant" then
            local ok, pct = AI_Influence.ConditionTextMentions(t.text or t.content, w)
            if ok then
                if w == "hull" and ch and ch == ch and pct and ((ch < 100 and pct >= 100) or (ch < pct - 5)) then
                    return false
                end
                return true
            end
        end
    end
    return false
end
-- CLAUDE #215 (1164): pure - did one of the officer's own earlier lines in this request (msgs; the last is the new player line)
-- already speak of it (word: "hull" = the condition, "repair" = the repair request)?
function AI_Influence.ConditionToldBefore(msgs, word, curHull)
    if type(msgs) ~= "table" or #msgs < 2 then return false end
    return AI_Influence.ConditionToldInTurns(msgs, word, curHull, #msgs - 1)
end
-- GEMINI #215: pure - true when hull damage was already reported in this talk, the player did not
-- ask about ship condition, and the ship is neither locked on nor in close contact (<= 40 km).
function AI_Influence.QuietHullNow(ctx, card, said)
    if not (AI_Influence.ConditionToldInTurns and AI_Influence.ConditionToldInTurns(card and card.turns, "hull", ctx and ctx.hull)) then
        return false
    end
    if AI_Influence.ConditionAsked and AI_Influence.ConditionAsked(said) then return false end
    local lk = tostring((ctx and ctx.lockon) or "0"):lower()
    if lk ~= "" and lk ~= "0" and lk ~= "false" then return false end
    local n = tonumber(ctx and ctx.hostn) or 0
    local d = tonumber(ctx and ctx.hostd) or 0
    return n <= 0 or d > 40
end
AI_Influence.CONDITION_HEAD = " Current condition, read from your ship just now: "
AI_Influence.CONDITION_TAIL = "use this current reading when reporting your condition."
AI_Influence.REPAIR_HEAD = " Your hull is at "
AI_Influence.REPAIR_TAIL = "or say plainly why you must stay."
-- pure: the note without one sentence (head .. tail; default the condition sentence); everything else stays
function AI_Influence.ConditionSentenceDrop(note, head, tail)
    note = tostring(note or "")
    head, tail = head or AI_Influence.CONDITION_HEAD, tail or AI_Influence.CONDITION_TAIL
    local a = note:find(head, 1, true)
    if not a then return note end
    local _, b = note:find(tail, a, true)
    if not b then return note end
    return note:sub(1, a - 1) .. note:sub(b + 1)
end
function AI_Influence.OrderNowNote(q, lastAccepted, endedVerb, endedKind, said, shipstate)
    if type(q) ~= "table" then return nil end
    if AI_Influence.ORDER_NOW_EACH == true and AI_Influence.OrderQueueBlock then
        -- Same engine read and rendering as orders.queue; no second snapshot, target inference or order write.
        local condition = {}
        -- CLAUDE #215 (1146; live raw dump 1301956.96, Cerise Rider): "Current condition ... hull100%, shields100% ... use this
        -- current reading when reporting your condition" rode on EVERY player line, so 2 of 3 replies to "anything on your mind?"
        -- recited "hull and shields at full". With the player's line known (said), an intact ship's reading rides only when he asks
        -- about the ship's condition; a damaged reading always rides (it is news, and it corrects old reports either way).
        local intact = tonumber(q.hullpercent) == 100 and tonumber(q.shieldpercent) == 100
        local quiet = said ~= nil and intact and not AI_Influence.ConditionAsked(said)
        if q.hullpercent ~= nil then condition[#condition + 1] = "hull" .. tostring(q.hullpercent) .. "%" end
        if q.shieldpercent ~= nil then condition[#condition + 1] = "shields" .. tostring(q.shieldpercent) .. "%" end
        if quiet then condition = {} end
        local health = #condition > 0 and (AI_Influence.CONDITION_HEAD .. table.concat(condition, ", ")
            .. ". Earlier condition reports are history; " .. AI_Influence.CONDITION_TAIL) or ""
        -- CLAUDE #215 (1158; #213 T2, Brina Gerra at 6% hull: "docking now would expose us to further risk" - she raised repairs
        -- only when ordered): a captain whose ship is badly hurt raises it himself - he asks leave to dock for repairs, unless he
        -- is already on his way to a dock. Words only: the commander decides; nothing is ordered here.
        local hp = tonumber(q.hullpercent)
        local headDef = string.lower(tostring(q.orders and q.orders[1] and q.orders[1].def or ""))
        local ss = tostring(shipstate or ""):lower()
        local docked = (AI_Influence.ShipStateIsDocked and AI_Influence.ShipStateIsDocked(shipstate))
            or ss:find("^docked") ~= nil or ss:find("^parked in a docking bay") ~= nil
        if hp and hp == hp and hp < 25 and not docked and not headDef:find("dock", 1, true) and not headDef:find("repair", 1, true) then
            health = health .. AI_Influence.REPAIR_HEAD .. tostring(hp) .. "% - the ship is badly damaged. Raise it yourself in this"
                .. " reply, as a direct request and not a suggestion for later: ask the commander's leave to dock at a shipyard or"
                .. " wharf for repairs now, " .. AI_Influence.REPAIR_TAIL -- 1162 (live 1158: "perhaps ... when you deem it prudent")
        end
        return "\n[Engine snapshot BEFORE this new player line; these are observations, not an order from the commander. "
            .. AI_Influence.OrderQueueBlock(q):gsub("^%s+", "") .. health
            .. " Earlier conversation is history, not the current order. A destination in this queue is the assigned"
            .. " destination, not necessarily your present sector. These facts describe the ship before the player's new line"
            .. " is acted on. An empty queue or standing duty does not prevent you accepting a new supported order. For a new"
            .. " command, decide and emit the appropriate typed order, or give your actual refusal; do not ask for the same"
            .. " instruction again merely because it is not in this pre-command queue. Describe new work as proposed or"
            .. " accepted until engine receipts confirm its stage.]"
    end
    if lastAccepted or not endedVerb then return nil end
    local head = q.orders and q.orders[1]
    local now = head and tostring(head.name) or (q.default and ("your standing order, " .. tostring(q.default.name))) or "nothing"
    return "\n[Your ship, read just now: you are on " .. now .. ". Your last order (" .. tostring(endedVerb) .. ") is over"
        .. ((endedKind and endedKind ~= "FINISHED" and endedKind ~= "COMPLETED") and (" - " .. string.lower(tostring(endedKind))) or "") .. ".]"
end
function AI_Influence.OrderQueueBlock(q, lastAccepted, endedVerb, endedKind)
    if type(q) ~= "table" then return "" end
    local L = {}
    for i, o in ipairs(q.orders or {}) do
        L[#L + 1] = i .. ". " .. tostring(o.name) .. ((o.state ~= "" and o.state) and (" [" .. o.state .. "]") or "")
            .. ((#(o.params or {}) > 0) and (" - " .. table.concat(o.params, ", ")) or "") .. (o.temp and " (temporary)" or "")
    end
    -- #724b live: after a withdraw (Flee) ended, this read "no order in the queue; standing order: Protect Position" and the
    -- captain said she was "currently executing a withdraw order" - the block never said she was ON the standing order now
    local s = " YOUR SHIP'S ORDERS, read from the ship just now: "
        .. ((#L > 0) and (table.concat(L, "; ") .. (q.default and ("; standing order: " .. tostring(q.default.name)
                .. " (you go back to it when these are done)") or ""))
            or (q.default and ("nothing queued - you are flying your standing order right now: " .. tostring(q.default.name)
                .. ". Any earlier order you were given has ENDED") or "no order in the queue"))
        .. ". What you say you are doing must match this; anything it does not show, say you cannot see."
    local head = q.orders and q.orders[1]
    local cur = head and head.def or (q.default and q.default.def) or ""
    if lastAccepted and lastAccepted ~= "" and cur ~= "" and cur ~= lastAccepted then
        s = s .. " YOUR ORDERS CHANGED: the last order you accepted put the ship on " .. lastAccepted .. ", but it is now on " .. cur
            .. ". You did not change it, and nothing on record says who did - say so if it comes up."
    end
    -- #724d live (/raw): "I said the ship is executing a withdraw order because the player's most recent instruction was
    -- 'Pull back...'" - the conversation's last order outweighed the queue. When that order has ended, it is named as over.
    if not lastAccepted and endedVerb then
        s = s .. " YOUR LAST ORDER (" .. tostring(endedVerb) .. ") IS OVER - it " .. ((endedKind == "FINISHED" or endedKind == "COMPLETED")
            and "ran to its end" or ("ended: " .. string.lower(tostring(endedKind)))) .. ". The commander's earlier words in this"
            .. " conversation are not your orders now; the ship's orders above are. Do not say you are still doing it."
    end
    if AI_Influence.OrderFailureBlock then s = s .. AI_Influence.OrderFailureBlock(q.failures) end
    if AI_Influence.OrderEndBlock then s = s .. AI_Influence.OrderEndBlock(q.failures, q.recordedEnd) end
    return s
end
-- pure: the engine order the latest accepted receipt put THIS ship on ("... now on Patrol"), or nil. Only the current
-- order set counts (older sets follow " EARLIER: "), only steps naming this ship's id (a set also tasks his
-- subordinates), and nothing once that order has ended (a timed patrol that ran its term is not drift).
function AI_Influence.OrderLastAccepted(outc, idcode)
    local t = tostring(outc or "")
    local ei = t:find(" EARLIER: ", 1, true)
    if ei then t = t:sub(1, ei - 1) end
    local last
    for step in t:gmatch("([^;]+)") do
        if not idcode or idcode == "" or step:find(idcode, 1, true) then
            local o = step:match("now on ([%w_]+)")
            if o then last = o end
            if last and (step:find("COMPLETED", 1, true) or step:find("FINISHED", 1, true) or step:find("CANCELLED", 1, true)
                         or step:find("INVALIDATED", 1, true)) then last = nil end
        end
    end
    return last
end

AI_Influence._ctxOrderEnd = nil   -- rebuilt from the native saved owner after open/refresh/reload
if RegisterEvent then
    RegisterEvent("AIChat.ctxship", function(_, param)
        AI_Influence._ctxOrderEnd = nil
        local sp = tostring(param or "")
        if sp == "" then AI_Influence._ctxShip = nil return end
        local ok, id = pcall(ConvertStringTo64Bit, sp)
        AI_Influence._ctxShip = (ok and id and id ~= 0) and id or nil
    end)
    RegisterEvent("AIChat.ctxend", function(_, param)
        AI_Influence._ctxOrderEnd = nil
        local ship, record = AI_Influence._ctxShip, AI_Influence.OrderEndDecode(param)
        if not ship or not record then return end
        local ok, own, code = pcall(function() return GetComponentData(ship, "owner"), GetComponentData(ship, "idcode") end)
        if ok and own == "player" and code == record.code then AI_Influence._ctxOrderEnd = { ship = ship, record = record } end
    end)
end

-- ---------------------------------------------------------------- #819c ONE OF YOUR SHIPS BY A WORD OF ITS NAME (read-only)
-- Live: "on my signal, the wing escorts the Colossus" - the commander's ship is the "Colossus E" (TKF-293); MD matches names
-- exactly (it has no string search) and refused all three escorts. The engine's own list of the player's ships is read here:
-- an exact name wins; else ONE ship whose name holds the words whole; two or more = no answer (MD refuses; never a guess).
pcall(function() ffi.cdef[[ uint32_t GetNumAllFactionShips(const char* factionid); ]] end)
pcall(function() ffi.cdef[[ uint32_t GetAllFactionShips(UniverseID* result, uint32_t resultlen, const char* factionid); ]] end)
-- pure: names = { {id, name}, ... } -> idcode | nil, number of matches
function AI_Influence.OwnShipPick(names, want)
    local w = " " .. tostring(want or ""):lower():gsub("^%s*the%s+", ""):gsub("^%s+", ""):gsub("%s+$", "") .. " "
    if #w < 5 then return nil, 0 end
    local exact, part = {}, {}
    for _, e in ipairs(names or {}) do
        local nm = " " .. tostring(e.name or ""):lower() .. " "
        if nm == w then exact[#exact + 1] = e.id elseif nm:find(w, 1, true) then part[#part + 1] = e.id end
    end
    if #exact == 1 then return exact[1], 1 end
    if #exact > 1 then return nil, #exact end
    if #part == 1 then return part[1], 1 end
    return nil, #part
end
-- live: the player's ships as the engine lists them -> { {id, name, sector}, ... } (cached a few seconds)
local _osl, _oslT = nil, -100
function AI_Influence.OwnShipList()
    local now = (GetCurRealTime and GetCurRealTime()) or 0
    if _osl and now - _oslT < 5 then return _osl end
    local ok, list = pcall(function()
        local cnt = C.GetNumAllFactionShips("player")
        local out = {}
        if cnt == 0 then return out end
        local buf = ffi.new("UniverseID[?]", cnt)
        cnt = C.GetAllFactionShips(buf, cnt, "player")
        for i = 0, cnt - 1 do
            local sid = ConvertStringTo64Bit(tostring(buf[i]))
            local nm, code, sec = GetComponentData(sid, "name"), GetComponentData(sid, "idcode"), GetComponentData(sid, "sector")
            -- #823 the people a message can be addressed to aboard: exactly whom vanilla's Comm reaches (Helper.getSuitableControlEntities:
            -- pilot, tradenpc, shiptrader). Live: the Aegis had no pilot - its comm partner Xiaowen Jackson is one of the others.
            local crew = {}
            pcall(function()
                local p1, p2, p3, p4 = GetComponentData(sid, "pilot", "tradenpc", "shiptrader", "assignedaipilot")
                for _, e in ipairs({ p1, p4, p2, p3 }) do
                    if e and e ~= 0 and IsComponentClass(e, "npc") then   -- #823d a person, never a computer
                        local en = GetComponentData(ConvertStringTo64Bit(tostring(e)), "name")
                        if en and en ~= "" then crew[#crew + 1] = en end
                    end
                end
            end)
            if nm and code then out[#out + 1] = { id = code, name = nm, sector = sec, pilot = crew[1], crew = crew, component = sid } end
        end
        return out
    end)
    _osl, _oslT = ok and list or {}, now
    return _osl
end
function AI_Influence.OwnShipByName(want)
    return AI_Influence.OwnShipPick(AI_Influence.OwnShipList(), want)
end
-- #819d pure: the commander's ships a plan names that are NOT under this officer -> fact line ("" when none). Live: told
-- "escort the Colossus", the captain saw only his own command, concluded "no Colossus is present" and patrolled instead,
-- though the Colossus E sat at the same station.
-- CLAUDE (Codex paused) 582 (live 580: "send the Dragon Raider YQS-675" - "I have no Dragon Raider designated YQS-675", and his
-- search order went to his own flagship): a ship named by its ID code is named beyond doubt, however many share its name.
-- p = the line, lower-cased, punctuation as spaces, a space at each end
function AI_Influence.SaidShipId(p, id)
    id = tostring(id or ""):lower():gsub("[%p]", " ")
    if #id < 5 then return false end
    return tostring(p or ""):find(" " .. id .. " ", 1, true) ~= nil
end
-- Retain first-word matching for long names. Short mentions must be complete, name-shaped words.
function AI_Influence.SaidShipName(p, spoken, name)
    local exact = tostring(name or "")
    local lower = exact:lower()
    local first = lower:match("^(%S+)")
    if not first then return nil end
    if #first >= 4 then
        return p:find(" " .. first .. " ", 1, true) and first or nil
    end
    if #first ~= 3 or lower ~= first or not first:match("^%a%a%a$") then return nil end
    local common = " the and for but not you are can may was has had her him who his all our its out use one two "
        .. "get put off run see way new old any own how why yes try let ask set now did yet say "
    if common:find(" " .. first .. " ", 1, true) then return nil end
    local title = first:gsub("^%l", string.upper)
    if spoken:find(" " .. title .. " ", 1, true)
        or (exact:match("^%u%u%u$") and spoken:find(" " .. exact .. " ", 1, true)) then
        return first
    end
end

function AI_Influence.PlanShipFacts(plan, list, own, head, wingOnly)
    local spoken = " " .. tostring(plan or ""):gsub("[%p]", " ") .. " "
    local p = spoken:lower()
    local mine = {}
    for _, id in ipairs(own or {}) do mine[id] = true end
    local seen, out = {}, {}
    for _, e in ipairs(list or {}) do
        local first = AI_Influence.SaidShipName(p, spoken, e.name)
        local byId = AI_Influence.SaidShipId(p, e.id)
        if (mine[e.id] == true) == (wingOnly == true) and not seen[e.id] and (byId or first) then
            local id = byId and e.id or AI_Influence.OwnShipPick(list, first)
            if id == e.id then
                seen[e.id] = true
                out[#out + 1] = "the " .. (byId and (tostring(e.name) .. " " .. tostring(e.id)) or first:gsub("^%l", string.upper))
                    .. " = the commander's " .. tostring(e.name) .. " (" .. e.id .. ")"
                    .. (e.sector and e.sector ~= "" and (", now in " .. tostring(e.sector)) or "")
            end
        end
    end
    if #out == 0 then return "" end
    if wingOnly then
        return "\n" .. head .. " (engine facts from your wing): " .. table.concat(out, "; ") .. "."
    end
    return "\n" .. (head or "SHIPS YOUR PLAN NAMES") .. " (engine facts - not under your command, but real and the commander's): " .. table.concat(out, "; ")
        .. ". Use the idcode when you order anything toward them."
end

-- CLAUDE (Codex paused) 565, live 563: the speaker's OWN ship (the census row his token holds). -> a fact line when the commander
-- names it ("" otherwise), and its ID so the caller leaves it out of "not under your command". Pure given the census.
function AI_Influence.OwnShipSelfLine(said, list, ctx, officers)
    officers = officers or AI_Influence._corpsOfficersAll or AI_Influence._corpsOfficers or {}
    local tok = AI_Influence.ResolveNpcToken and (AI_Influence.ResolveNpcToken(ctx or {})) or nil
    if not tok then return "", nil end
    local id
    for _, o in ipairs(officers) do
        if tostring(o.token) == tostring(tok) and tostring(o.id or "") ~= "" then id = tostring(o.id) break end
    end
    if not id then return "", nil end
    local spoken = " " .. tostring(said or ""):gsub("[%p]", " ") .. " "
    local p = spoken:lower()
    for _, e in ipairs(list or {}) do
        if tostring(e.id) == id then
            local first = AI_Influence.SaidShipName(p, spoken, e.name)
            if first and (#first >= 4 or AI_Influence.OwnShipPick(list, first) == e.id) then
                local shown = first:gsub("^%l", string.upper)
                return "\nYOUR OWN SHIP, which the commander just named (engine fact): the " .. shown .. " = " .. tostring(e.name) .. " (" .. id .. ")"
                    .. ((e.sector and e.sector ~= "") and (", now in " .. tostring(e.sector)) or "")
                    .. ". It is yours: you are aboard it and you command it. Where it is, you are.", id
            end
            return "", id
        end
    end
    return "", id
end

-- CLAUDE (Codex paused) 570: where the speaker's own ship is NOW, from the engine's ship list -> its name, its sector (nil, nil when
-- he has no ship on the census or the list does not hold it). One reader for the briefing line, the record line and the receipt.
function AI_Influence.OwnShipWhere(ctx)
    if not (AI_Influence.OwnShipList and AI_Influence.OwnShipSelfLine) then return nil, nil end
    local okL, list = pcall(AI_Influence.OwnShipList)
    if not okL or type(list) ~= "table" then return nil, nil end
    local okS, _, sid = pcall(AI_Influence.OwnShipSelfLine, "", list, ctx)
    if not okS or not sid then return nil, nil end
    for _, e in ipairs(list) do
        if tostring(e.id) == tostring(sid) and tostring(e.sector or "") ~= "" then return tostring(e.name or ""), tostring(e.sector) end
    end
    return nil, nil
end
-- CLAUDE (Codex paused) 636 - pure: does the commander's line ask how the ship or her orders stand?
local STATUS_WORDS = { " report ", " status ", " sitrep ", " what became ", " arrive ", " arrived ", " reached ", " there yet ", " made it ",
    " make it ", " last order ", " last orders ", " your orders " }
function AI_Influence.AsksStatus(text)
    local q = " " .. tostring(text or ""):lower():gsub("[%p]", " ") .. " "
    for _, w in ipairs(STATUS_WORDS) do if q:find(w, 1, true) then return true end end
    return false
end
-- pure: "the move you ordered is done" for the commander's line - only when the CURRENT order set's record says this ship reached a
-- sector and the engine has her in that sector now (an older set, another ship or another sector says nothing)
function AI_Influence.OrderArrivedLine(outc, idcode, shipName, sectorNow)
    local t, id, sec = tostring(outc or ""), tostring(idcode or ""), tostring(sectorNow or "")
    if id == "" or sec == "" or tostring(shipName or "") == "" then return nil end
    local ei = t:find(" EARLIER: ", 1, true)
    if ei then t = t:sub(1, ei - 1) end
    local reached
    for step in t:gmatch("([^;]+)") do
        if step:find(id, 1, true) then
            local s = step:match("the ship reached (.-)%s*$")
            if s and s ~= "" then reached = s end
        end
    end
    if reached ~= sec then return nil end
    return "THE MOVE YOU ORDERED IS DONE: " .. tostring(shipName) .. " reached " .. sec .. " as ordered and is there now - say so plainly"
end
-- pure: does the commander's line ask where he is?
function AI_Influence.AsksWhere(text)
    local q = " " .. tostring(text or ""):lower():gsub("[%p]", " ") .. " "
    return (q:find(" where ", 1, true) or q:find(" sector ", 1, true) or q:find(" position ", 1, true) or q:find(" located ", 1, true)
        or q:find(" location ", 1, true)) ~= nil
end

log("aic_orders.lua loaded")
