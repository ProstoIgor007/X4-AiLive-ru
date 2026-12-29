-- aic_diplo.lua - #792 GH #36 slice 3 SPIKE (research page "Officer-led reconnaissance & espionage operations": "Runtime
-- spike required for calling StartDiplomacyActionOperation safely from AiLive's extension context even though vanilla
-- UI directly uses the function ... Until that runtime proof exists, do not fake a native Agent Action completion").
--
-- READ-ONLY. `sim diplomacy` reports, from AiLive's own Lua context, what vanilla's menu_diplomacy.lua relies on:
-- whether StartDiplomacyActionOperation and GetDiplomaticActionTargetParameters exist here, the player's real Diplomacy
-- agents (name, ship, espionage experience), the engine's espionage actions (id, chance, experience, price, duration,
-- target parameters) and the operations running. It starts NOTHING - starting an operation is the next slice, built only
-- on what this proves. Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][DIPLO] " .. tostring(m)) end end

local ffi = require("ffi")
local C = ffi.C
-- the same declarations vanilla's menu_diplomacy.lua makes; each in its own pcall, because a type vanilla already
-- declared in the shared ffi namespace cannot be declared twice (then it is simply there to use)
pcall(function() ffi.cdef[[ typedef uint64_t OperationID; ]] end)
pcall(function() ffi.cdef[[
	typedef struct {
		const char* id; const char* category; const char* paramtype; const char* name; const char* desc; const char* shortdesc;
		const char* iconid; const char* imageid; const char* rewardtext; const char* successtext; const char* failuretext;
		const char* agenttype; const char* agentexpname; const char* agentrisk; const char* giftwaretags;
		double duration; double cooldown; int32_t agentexp; int32_t successchance; int64_t price; int32_t influencerequirement;
		uint32_t exclusivefactionparamidx; uint32_t warecostscaleparamidx; uint32_t targetobjectparamidx; uint32_t numwarerequirements;
		bool unique; bool hidden; bool eventtrigger;
	} DiplomacyActionInfo;
]] end)
pcall(function() ffi.cdef[[
	typedef struct {
		OperationID id; const char* actionid; UniverseID agentid; const char* agentname; const char* agentimageid;
		const char* agentresultstate; int32_t agentexp_negotiation; int32_t agentexp_espionage; const char* giftwareid;
		double starttime; double endtime; bool read; bool successful;
	} DiplomacyActionOperation;
]] end)
pcall(function() ffi.cdef[[ uint32_t GetNumDiplomacyAgents(); ]] end)
pcall(function() ffi.cdef[[ uint32_t GetDiplomacyAgents(UniverseID* result, uint32_t resultlen); ]] end)
pcall(function() ffi.cdef[[ uint32_t GetNumDiplomacyActions(); ]] end)
pcall(function() ffi.cdef[[ uint32_t GetDiplomacyActions(DiplomacyActionInfo* result, uint32_t resultlen); ]] end)
pcall(function() ffi.cdef[[ uint32_t GetNumDiplomacyActionOperations(bool active); ]] end)
pcall(function() ffi.cdef[[ uint32_t GetDiplomacyActionOperations(DiplomacyActionOperation* result, uint32_t resultlen, bool active); ]] end)
pcall(function() ffi.cdef[[ UniverseID GetAgentDiplomacyShip(UniverseID npcid); ]] end)
pcall(function() ffi.cdef[[ const char* GetComponentName(UniverseID componentid); ]] end)

local function str(p) if p == nil then return "" end local ok, s = pcall(ffi.string, p) return ok and s or "" end

-- -> report lines (also logged). Nothing is started, changed or bought.
function A.DiploProbe()
    local L = {}
    local function add(s) L[#L + 1] = s; log(s) end
    add("StartDiplomacyActionOperation here: " .. type(rawget(_G, "StartDiplomacyActionOperation"))
        .. "; GetDiplomaticActionTargetParameters: " .. type(rawget(_G, "GetDiplomaticActionTargetParameters")))
    local ok, n = pcall(function() return C.GetNumDiplomacyAgents() end)
    if not ok then add("agents: the engine call failed here - " .. tostring(n)) else
        add("agents: " .. tostring(n))
        if n > 0 then
            local buf = ffi.new("UniverseID[?]", n)
            n = C.GetDiplomacyAgents(buf, n)
            for i = 0, n - 1 do
                local id = buf[i]
                local luaid = ConvertStringToLuaID(tostring(id))
                local nm = str(C.GetComponentName(id))
                local okS, ship = pcall(function() return C.GetAgentDiplomacyShip(id) end)
                add("  agent " .. nm .. " | espionage exp " .. tostring(GetNPCBlackboard(luaid, "$diplomacy_exp_espionage") or 0)
                    .. " | negotiation exp " .. tostring(GetNPCBlackboard(luaid, "$diplomacy_exp_negotiation") or 0)
                    .. " | ship " .. ((okS and ship ~= 0) and str(C.GetComponentName(ship)) or "none"))
            end
        end
    end
    local okA, na = pcall(function() return C.GetNumDiplomacyActions() end)
    if not okA then add("actions: the engine call failed here - " .. tostring(na)) else
        local buf = ffi.new("DiplomacyActionInfo[?]", na)
        na = C.GetDiplomacyActions(buf, na)
        local esp = 0
        for i = 0, na - 1 do
            if str(buf[i].category) == "espionage" then
                esp = esp + 1
                local id = str(buf[i].id)
                local params = {}
                local okP, tp = pcall(function() return GetDiplomaticActionTargetParameters(id) end)
                if okP and type(tp) == "table" then for _, t in ipairs(tp) do params[#params + 1] = tostring(t.name) .. ":" .. tostring(t.type) end end
                add("  action " .. id .. " (" .. str(buf[i].name) .. ") chance " .. tostring(buf[i].successchance) .. "% exp>=" .. tostring(buf[i].agentexp)
                    .. " price " .. tostring(tonumber(buf[i].price)) .. " dur " .. tostring(buf[i].duration) .. "s params [" .. table.concat(params, ", ") .. "]")
            end
        end
        add("actions: " .. tostring(na) .. " in all, " .. esp .. " espionage")
    end
    local okO, no = pcall(function() return C.GetNumDiplomacyActionOperations(true) end)
    add("operations running: " .. (okO and tostring(no) or ("the engine call failed here - " .. tostring(no))))
    return L
end
log("aic_diplo.lua loaded")
