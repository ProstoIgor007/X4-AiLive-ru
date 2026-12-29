-- aic_formation.lua - #806d FORMATIONS, SET THE WAY THE GAME SETS THEM (GH #5). Its own file: aic_orders.lua is the
-- read-only observation of the order queue (#706, orderqueuegate), and this one WRITES (the leader's formation setting
-- and the wingmen's Escort order parameters), exactly as vanilla's Set Formation menu does.

AI_Influence = AI_Influence or {}

local ffi = require("ffi")
local C = ffi.C

local function log(msg)
    if DebugError then DebugError("[AICHAT][FORMATION] " .. tostring(msg)) end
end

-- the order structs (also declared by aic_orders.lua / vanilla; one declaration per pcall)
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
pcall(function() ffi.cdef[[ uint32_t GetNumOrders(UniverseID controllableid); ]] end)
pcall(function() ffi.cdef[[ uint32_t GetOrders(Order* result, uint32_t resultlen, UniverseID controllableid); ]] end)
pcall(function() ffi.cdef[[ bool GetDefaultOrder(Order* result, UniverseID controllableid); ]] end)

-- -- Live (GH #5): MD create_formation formed a V once, then every other shape failed - the wingmen's Escort orders rebuild
-- their formation from the LEADER's formation setting (order.fight.escort: param formation defaults to $target.formationshape),
-- which MD cannot write. Vanilla's own "Set Formation" (menu_interactmenu buttonFormationShape) sets it with
-- SetFormationShape on the leader, then writes shape/radius/roll/maxshipsperline into each wingman's Escort (or SupplyFleet)
-- orders and default order. Mirrored here; the same skill gate as that menu (requiredSkill * 3 against the pilot's combined
-- skill * 15 / 100). MD reads the leader's formationshape back afterwards for the receipt.
pcall(function() ffi.cdef[[
    typedef struct {
        const char* shape;
        const char* name;
        uint32_t requiredSkill;
        float radius;
        bool rollMembers;
        bool rollFormation;
        size_t maxShipsPerLine;
    } UIFormationInfo;
]] end)
pcall(function() ffi.cdef[[ UIFormationInfo SetFormationShape(UniverseID objectid, const char* formationshape); ]] end)
pcall(function() ffi.cdef[[ uint32_t GetNumFormationShapes(void); ]] end)
pcall(function() ffi.cdef[[ uint32_t GetFormationShapes(UIFormationInfo* result, uint32_t resultlen); ]] end)
pcall(function() ffi.cdef[[ int32_t GetEntityCombinedSkill(UniverseID entityid, const char* role, const char* postid); ]] end)

-- pure: may a pilot of this skill (adjusted 0-15) fly this shape (requiredSkill as the engine lists it)?
function AI_Influence.FormationSkillOk(requiredSkill, adjustedSkill)
    return (tonumber(adjustedSkill) or 0) >= (tonumber(requiredSkill) or 0) * 3
end

local function formationApply(leader, shape)
    local need, known = nil, false
    local n = C.GetNumFormationShapes()
    local buf = ffi.new("UIFormationInfo[?]", n)
    n = C.GetFormationShapes(buf, n)
    for i = 0, n - 1 do
        if ffi.string(buf[i].shape) == shape then known, need = true, buf[i].requiredSkill end
    end
    if not known then return "unknown shape " .. shape end
    local pilot = ConvertIDTo64Bit(GetComponentData(leader, "assignedpilot"))
    local skill = (pilot and pilot ~= 0) and math.floor(C.GetEntityCombinedSkill(pilot, nil, "aipilot") * 15 / 100) or 0
    -- #912 I1b the reason a shape was not set, kept for the receipt the officer reads (aic_uix.lua InWorld): live 2026-10-28 the
    -- refusal said only "0 wingmen in pointguard" while the cause was this gate, and the captain improvised remedies that
    -- could not work. Keyed by the leader's ID code; cleared when a shape takes.
    local idc = tostring(GetComponentData(leader, "idcode") or "")
    AI_Influence._fmWhy = AI_Influence._fmWhy or {}
    if not AI_Influence.FormationSkillOk(need, skill) then
        if idc ~= "" then AI_Influence._fmWhy[idc] = { shape = shape, need = tonumber(need) or 0, have = math.floor(skill / 3) } end
        return "skill: the shape needs " .. need * 3 .. ", the captain has " .. skill
    end
    if idc ~= "" then AI_Influence._fmWhy[idc] = nil end
    local info = C.SetFormationShape(leader, shape)
    local got = ffi.string(info.shape)
    if got == "" then return "the engine refused the shape" end
    local fixed = 0
    for _, sub in ipairs(GetSubordinates(leader) or {}) do
        local s = ConvertIDTo64Bit(sub)
        local nOrd = C.GetNumOrders(s)
        local ords = ffi.new("Order[?]", nOrd)
        nOrd = C.GetOrders(ords, nOrd, s)
        local function setParams(slot, def)
            local off = (def == "SupplyFleet") and 1 or 0
            SetOrderParam(s, slot, off + 2, nil, got)
            SetOrderParam(s, slot, off + 3, nil, info.radius)
            SetOrderParam(s, slot, off + 4, nil, info.rollMembers)
            SetOrderParam(s, slot, off + 5, nil, info.rollFormation)
            SetOrderParam(s, slot, off + 6, nil, tonumber(info.maxShipsPerLine))
            fixed = fixed + 1
        end
        for j = 1, nOrd do
            -- (vanilla reads currentorders[0] for every j; each order's own definition is read here)
            local def = ffi.string(ords[j - 1].orderdef)
            if def == "Escort" or def == "SupplyFleet" then setParams(j, def) end
        end
        local d = ffi.new("Order")
        if C.GetDefaultOrder(d, s) then
            local def = ffi.string(d.orderdef)
            if def == "Escort" or def == "SupplyFleet" then setParams("default", def) end
        end
    end
    return nil, got, fixed
end

if RegisterEvent then
    RegisterEvent("AIChat.formation_shape", function(_, param) AI_Influence._fmWant = tostring(param or "") end)
    RegisterEvent("AIChat.formation", function(_, param)
        local shape = AI_Influence._fmWant or ""
        AI_Influence._fmWant = nil
        local ok, why, got, fixed = pcall(function()
            return formationApply(ConvertStringTo64Bit(tostring(param)), shape)
        end)
        if not ok then log("FORMATION error: " .. tostring(why))
        elseif why then log("FORMATION " .. shape .. " not set - " .. why)
        else log("FORMATION set " .. tostring(got) .. " on the leader; " .. tostring(fixed) .. " wingman order(s) re-formed") end
    end)
end

log("aic_formation.lua loaded")
