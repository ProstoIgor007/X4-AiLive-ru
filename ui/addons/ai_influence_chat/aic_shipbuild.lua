-- aic_shipbuild.lua - GOV-COMMISSION-1: governors commission ships through real shipyard orders.
--
-- Conservation law (Claude/Gemini contract 2026-11-25):
--   * Never batch-prepay multiple hulls upfront (vanilla menu_ship_configuration.lua:1810 prepays the
--     entire batch and strands prepaid money at the yard when any hull returns BuildTaskID == 0).
--   * One hull = one build task: MD (Govship_charge in md/aic_upkeep.xml) transfers ONLY that single
--     hull's quote (crew included) immediately before its C.AddBuildTask6 call; if C.AddBuildTask6
--     returns 0, MD (Govship_refund) immediately refunds that debit and reads back player.money.
--   * Launch is recorded as "delivered" ONLY when event_build_finished resolves to a player-owned ship
--     (build.shiptrader.xml:83-94); queue disappearance alone is never treated as delivery.
--   * Launched warships belong to the Commander's fleet / Officer Corps (#670), never the governor.
--
-- Settings (paired by Claude in ECONOMIC > GOVERNORS):
--   * A.GOV_COMMISSION.mode   : 0 = OFF, 1 = ASK FIRST* (default), 2 = ON
--   * A.GOV_COMMISSION.dayCap : 5000000 / 20000000* (default) / 50000000 / 0 (NO LIMIT)

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(msg)
    if DebugError then DebugError("[AICHAT][SHIPBUILD] " .. tostring(msg)) end
end

A.GOV_COMMISSION = A.GOV_COMMISSION or {}
if A.GOV_COMMISSION.mode == nil then A.GOV_COMMISSION.mode = 1 end
if A.GOV_COMMISSION.dayCap == nil then A.GOV_COMMISSION.dayCap = 20000000 end

local TOKEN = "aic_gov_shipbuild"
local MAX_VIEW = 8
local MAX_STORED = 32
local MAX_PER_PROPOSAL = 4

local okffi, ffi = pcall(require, "ffi")
local C = okffi and ffi.C or nil
local function decl(s)
    if okffi then pcall(ffi.cdef, s) end
end

decl("typedef uint64_t UniverseID;")
decl("typedef uint64_t BuildTaskID;")
decl("typedef uint64_t NPCSeed;")
decl("typedef int32_t BlacklistID;")
decl("typedef int32_t FightRuleID;")
decl([[
typedef struct {
    BuildTaskID id;
    UniverseID buildingcontainer;
    UniverseID component;
    const char* macro;
    const char* factionid;
    UniverseID buildercomponent;
    int64_t price;
    bool ismissingresources;
    uint32_t queueposition;
} BuildTaskInfo;
]])
decl([[
typedef struct {
    const char* newroleid;
    NPCSeed seed;
    uint32_t amount;
    int64_t price;
} CrewTransferContainer2;
]])
decl([[
typedef struct {
    CrewTransferContainer2* removed;
    uint32_t numremoved;
    CrewTransferContainer2* added;
    uint32_t numadded;
    CrewTransferContainer2* transferred;
    uint32_t numtransferred;
} CrewTransferInfo2;
]])
decl([[
typedef struct {
    BlacklistID id;
    const char* type;
} BlacklistTypeID;
]])
decl([[
typedef struct {
    FightRuleID id;
    const char* type;
} FightRuleTypeID;
]])
decl([[
typedef struct {
    BlacklistTypeID* blacklists;
    uint32_t numblacklists;
    FightRuleTypeID* fightrules;
    uint32_t numfightrules;
    const char* paintmodwareid;
} AddBuildTask6Container;
]])
decl([[
typedef struct {
    const char* id;
    const char* name;
    const char* desc;
    uint32_t amount;
    uint32_t numtiers;
    bool canhire;
} PeopleInfo;
]])
decl([[
typedef struct {
    const char* max;
    const char* current;
} SoftwareSlot;
]])
decl([[
typedef struct {
    int32_t current;
    int32_t capacity;
    int32_t optimal;
    int32_t available;
    int32_t maxavailable;
    double timeuntilnext;
} WorkForceInfo;
]])
decl("uint32_t GetNumContainerBuilderMacros(UniverseID containerid);")
decl("uint32_t GetContainerBuilderMacros(const char** result, uint32_t resultlen, UniverseID containerid);")
decl("const char* GetMacroClass(const char* macroname);")
decl("bool CanGenerateValidLoadout(UniverseID containerid, const char* macroname);")
decl("bool HasSuitableBuildModule(UniverseID containerid, UniverseID defensibleid, const char* macroname);")
decl("int64_t GetBuildWarePrice(UniverseID containerid, const char* warename);")
decl("float GetContainerBuildPriceFactor(UniverseID containerid);")
decl("uint32_t GetNumAllRoles(void);")
decl("uint32_t GetAllRoles(PeopleInfo* result, uint32_t resultlen);")
decl("uint32_t GetPeopleCapacity(UniverseID controllableid, const char* macroname, bool includepilot);")
decl("WorkForceInfo GetWorkForceInfo(UniverseID containerid, const char* raceid);")
decl("uint32_t GetNumSoftwareSlots(UniverseID controllableid, const char* macroname);")
decl("uint32_t GetSoftwareSlots(SoftwareSlot* result, uint32_t resultlen, UniverseID controllableid, const char* macroname);")
decl("bool HasResearched(const char* wareid);")
decl("void SetBuildTaskTransferredMoney(BuildTaskID id, int64_t value);")
decl("BuildTaskInfo GetBuildTaskInfo(BuildTaskID id);")
decl("double GetBuildTaskDuration(UniverseID containerid, BuildTaskID id);")

local S = A._govShipBuild or {
    ready = false,
    seq = 0,
    batchSeq = 0,
    orders = {},
    yardsByGov = {},
    queue = {},
    inFlight = nil,
    testApi = nil,
}
A._govShipBuild = S

local VALID_STATES = {
    proposed = true, approved = true, declined = true, ordered = true,
    building = true, delivered = true, refused = true, failed = true,
}

local function gs()
    local ok, t = pcall(function()
        return (A.GameSeconds and A.GameSeconds()) or (GetCurTime and GetCurTime()) or 0
    end)
    return (ok and tonumber(t)) or 0
end

local function curDay(sec)
    sec = tonumber(sec) or gs()
    return math.floor(math.max(0, sec) / 86400)
end

local function clean(v, n)
    local s = tostring(v or ""):gsub("[^\032-\126]", " "):gsub("[|~^]", "/"):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    return s:sub(1, n or 160)
end

local function norm(s)
    return tostring(s or ""):lower():gsub("[^%w]+", " "):gsub("^%s+", ""):gsub("%s+$", "")
end

local function fmtCr(n)
    if A.FormatCredits then
        local ok, s = pcall(A.FormatCredits, n)
        if ok and type(s) == "string" and s ~= "" then return s end
    end
    local v = tostring(math.floor(tonumber(n) or 0))
    local k
    repeat v, k = v:gsub("^(-?%d+)(%d%d%d)", "%1,%2") until k == 0
    return v .. " Cr"
end

local function fmtEta(sec)
    local t = math.floor(tonumber(sec) or 0)
    if t <= 0 then return nil end
    if t < 60 then return "est. " .. t .. " s" end
    return "est. " .. math.max(1, math.floor((t + 30) / 60)) .. " min"
end

function A.GovShipMode()
    local m = math.floor(tonumber((A.GOV_COMMISSION or {}).mode) or 1)
    if m ~= 0 and m ~= 1 and m ~= 2 then return 1 end
    return m
end

function A.GovShipDayCap()
    local c = math.floor(tonumber((A.GOV_COMMISSION or {}).dayCap) or 20000000)
    if c < 0 then return 20000000 end
    return c
end

function A.GovShipSetTestApi(api)
    S.testApi = type(api) == "table" and api or nil
end

local function saveRaw()
    if not (S.ready and A.NewCard and A.StoreCard) then return false end
    local c = A.NewCard()
    c.v = 1
    c.seq = S.seq
    c.bseq = S.batchSeq
    c.o = {}
    local start = math.max(1, #S.orders - MAX_STORED + 1)
    for i = start, #S.orders do
        local r = S.orders[i]
        if type(r) == "table" and VALID_STATES[r.state] then
            c.o[#c.o + 1] = {
                id = r.id, batch = r.batch, gid = r.gid, gov = r.gov, seed = r.seed, sectors = r.sectors,
                yid = r.yid, yard = r.yard, fac = r.fac, own = r.own and 1 or 0,
                macro = r.macro, ship = r.ship, cls = r.cls, purpose = r.purpose,
                hp = r.hullPrice or 0, cp = r.crewPrice or 0, price = r.price or 0,
                state = r.state, task = r.task, paid = r.paid or 0, pday = r.paidDay,
                why = r.why or "", d = r.d or 0, seqn = r.seqn or i,
                eta = r.eta, sid = r.shipId,
            }
        end
    end
    return A.StoreCard(TOKEN, c)
end

local save = saveRaw

function A.GovShipHydrate()
    local function load(card)
        S.orders = {}
        S.queue = {}
        S.inFlight = nil
        if type(card) == "table" then
            S.seq = math.max(0, math.floor(tonumber(card.seq) or 0))
            S.batchSeq = math.max(0, math.floor(tonumber(card.bseq) or 0))
            for i, row in ipairs(type(card.o) == "table" and card.o or {}) do
                if type(row) == "table" and type(row.id) == "string" and VALID_STATES[row.state] then
                    S.orders[#S.orders + 1] = {
                        id = row.id, batch = row.batch, gid = tostring(row.gid or ""), gov = tostring(row.gov or "Governor"),
                        seed = tostring(row.seed or ""), sectors = tostring(row.sectors or ""),
                        yid = tostring(row.yid or ""), yard = tostring(row.yard or ""), fac = tostring(row.fac or ""),
                        own = tonumber(row.own) == 1, macro = tostring(row.macro or ""), ship = tostring(row.ship or ""),
                        cls = tostring(row.cls or ""), purpose = tostring(row.purpose or ""),
                        hullPrice = math.floor(tonumber(row.hp) or 0), crewPrice = math.floor(tonumber(row.cp) or 0),
                        price = math.floor(tonumber(row.price) or 0), state = row.state,
                        task = row.task ~= nil and row.task ~= "" and tostring(row.task) or nil,
                        paid = math.floor(tonumber(row.paid) or 0),
                        paidDay = row.pday ~= nil and math.floor(tonumber(row.pday) or 0) or nil,
                        why = tostring(row.why or ""), d = tonumber(row.d) or 0,
                        seqn = tonumber(row.seqn) or i, eta = tonumber(row.eta),
                        shipId = row.sid ~= nil and row.sid ~= "" and tostring(row.sid) or nil,
                    }
                end
            end
        end
        S.ready = true
    end
    if A.LoadCard then
        A.LoadCard(TOKEN, load)
    else
        load(nil)
    end
end

if A.GuardStore then
    A.GuardStore(TOKEN, saveRaw, A.GovShipHydrate)
end

-- Spent credits on the given game day across recorded non-refunded orders.
function A.GovShipSpentToday(nowSec)
    local day = curDay(nowSec)
    local total = 0
    for _, r in ipairs(S.orders) do
        local paid = math.floor(tonumber(r.paid) or 0)
        if paid > 0 then
            local pday = r.paidDay ~= nil and r.paidDay or curDay(r.d)
            if pday == day then total = total + paid end
        end
    end
    return total
end

local function copyRow(r)
    return {
        id = tostring(r.id or ""),
        gov = tostring(r.gov or ""),
        yard = tostring(r.yard or ""),
        ship = tostring(r.ship or ""),
        price = math.floor(tonumber(r.price) or 0),
        state = tostring(r.state or "proposed"),
        task = r.task ~= nil and tostring(r.task) or nil,
        paid = math.floor(tonumber(r.paid) or 0),
        why = tostring(r.why or ""),
        d = tonumber(r.d) or 0,
        gid = tostring(r.gid or ""),
        yard_id = tostring(r.yid or ""),
        ship_id = r.shipId ~= nil and tostring(r.shipId) or nil,
        eta = r.eta ~= nil and tonumber(r.eta) or nil,
    }
end

-- Clause (2): A.GovShipOrders(fac) -> newest 8 { id, gov, yard, ship, price, state, task, paid, why, d }
function A.GovShipOrders(fac)
    if fac ~= nil and fac ~= "" and fac ~= "player" then return {} end
    local sorted = {}
    for _, r in ipairs(S.orders) do
        if type(r) == "table" and VALID_STATES[r.state] then sorted[#sorted + 1] = r end
    end
    table.sort(sorted, function(a, b)
        local da, db = tonumber(a.d) or 0, tonumber(b.d) or 0
        if da ~= db then return da > db end
        return (tonumber(a.seqn) or 0) > (tonumber(b.seqn) or 0)
    end)
    local out = {}
    for i = 1, math.min(MAX_VIEW, #sorted) do
        out[i] = copyRow(sorted[i])
    end
    return out
end

function A.GovShipOrdersForGov(gid)
    gid = tostring(gid or "")
    if gid == "" then return {} end
    local out = {}
    for i = #S.orders, 1, -1 do
        local r = S.orders[i]
        if r and r.gid == gid then
            out[#out + 1] = copyRow(r)
            if #out >= MAX_VIEW then break end
        end
    end
    return out
end

-- ---------------------------------------------------------------- Native X4 9.00 Shipyard Adapter

local SHIP_CLASSES = { ship_s = true, ship_m = true, ship_l = true, ship_xl = true }

local function nativeYardContainer(yardInfo)
    if not (C and A.UpkeepIdOf and type(yardInfo) == "table") then return nil end
    return A.UpkeepIdOf(yardInfo.yid, yardInfo.fac, "station")
end

local function nativeMacrosForYard(yardInfo)
    if type(yardInfo.macros) == "table" then return yardInfo.macros end
    local container = nativeYardContainer(yardInfo)
    if not container then return {} end
    local ok, list = pcall(function()
        local n = tonumber(C.GetNumContainerBuilderMacros(container)) or 0
        if n <= 0 or n > 2048 then return {} end
        local buf = ffi.new("const char*[?]", n)
        n = tonumber(C.GetContainerBuilderMacros(buf, n, container)) or 0
        local out = {}
        for i = 0, n - 1 do
            local m = ffi.string(buf[i])
            local cls = m ~= "" and ffi.string(C.GetMacroClass(m)) or ""
            if SHIP_CLASSES[cls] and C.CanGenerateValidLoadout(container, m) and C.HasSuitableBuildModule(container, 0, m) then
                out[#out + 1] = m
            end
        end
        table.sort(out)
        return out
    end)
    if ok and type(list) == "table" then
        yardInfo.macros = list
        return list
    end
    return {}
end

local function nativeCheckWareLicence(ware, yardOwner, isPlayerOwned)
    if isPlayerOwned or not ware or ware == "" or type(GetWareData) ~= "function" then return true, nil end
    local lic, bpOnly, research = GetWareData(ware, "tradelicence", "isblueprintsaleonly", "productionresearchprecursors")
    if bpOnly then return false, "blueprint sale only" end
    if type(research) == "table" and C then
        for _, r in ipairs(research) do
            if not C.HasResearched(r) then return false, "missing required research" end
        end
    end
    if type(lic) == "string" and lic ~= "" and type(HasLicence) == "function" then
        if not HasLicence("player", lic, yardOwner) then
            return false, "missing required licence (" .. lic .. ")"
        end
    end
    return true, nil
end

local function nativePrepareSoftware(macro)
    local Helper = rawget(_G, "Helper")
    if not (C and Helper and type(Helper.upgradetypes) == "table") then return {} end
    local sw = {}
    for _, ut in ipairs(Helper.upgradetypes) do
        if ut.supertype == "software" then
            sw[ut.type] = {}
            local n = tonumber(C.GetNumSoftwareSlots(0, macro)) or 0
            if n > 0 then
                local buf = ffi.new("SoftwareSlot[?]", n)
                n = tonumber(C.GetSoftwareSlots(buf, n, 0, macro)) or 0
                for j = 0, n - 1 do
                    sw[ut.type][#sw[ut.type] + 1] = {
                        maxsoftware = ffi.string(buf[j].max),
                        currentsoftware = ffi.string(buf[j].current),
                    }
                end
            end
        end
    end
    return sw
end

local function nativeQuote(yardInfo, macro)
    local Helper = rawget(_G, "Helper")
    local container = nativeYardContainer(yardInfo)
    if not (C and Helper and container and type(GetMacroData) == "function" and type(GetWareData) == "function") then
        return { ok = false, why = "shipyard configuration interface unavailable" }
    end
    local ok, res = pcall(function()
        if not C.CanGenerateValidLoadout(container, macro) or not C.HasSuitableBuildModule(container, 0, macro) then
            return { ok = false, why = "yard cannot build " .. tostring(macro) }
        end
        local shipName, hullWare, purpose = GetMacroData(macro, "name", "ware", "primarypurpose")
        local cls = ffi.string(C.GetMacroClass(macro))
        local isOwn = yardInfo.isPlayerOwned == true or yardInfo.fac == "player"
        local licOk, licWhy = nativeCheckWareLicence(hullWare, yardInfo.fac, isOwn)
        if not licOk then return { ok = false, why = licWhy } end

        local software = nativePrepareSoftware(macro)
        local preset = 0.5
        local rawLoadout = Helper.getLoadoutHelper2(C.GenerateShipLoadout2, C.GenerateShipLoadoutCounts2, "UILoadout2", container, 0, macro, preset)
        local upgradeplan = Helper.convertLoadout(0, macro, rawLoadout, software, "UILoadout2")

        -- Crew plan (50% capacity across hireable roles, matching menu_ship_configuration.lua:2160-2178)
        local nRoles = tonumber(C.GetNumAllRoles()) or 0
        local roles = {}
        if nRoles > 0 then
            local rbuf = ffi.new("PeopleInfo[?]", nRoles)
            nRoles = tonumber(C.GetAllRoles(rbuf, nRoles)) or 0
            for i = 0, nRoles - 1 do
                if rbuf[i].canhire then roles[#roles + 1] = ffi.string(rbuf[i].id) end
            end
        end
        local cap = tonumber(C.GetPeopleCapacity(0, macro, false)) or 0
        local perRole = (#roles > 0) and math.floor((preset * cap) / #roles) or 0
        local hiringFactor, discFactor = 1, 1
        if type(GetComponentData) == "function" then
            local hd, dc = GetComponentData(container, "hiringdiscounts", "discounts")
            for _, d in ipairs(type(hd) == "table" and hd or {}) do hiringFactor = hiringFactor - (tonumber(d.amount) or 0) / 100 end
            for _, d in ipairs(type(dc) == "table" and dc or {}) do
                if d.applytoshipsales then discFactor = discFactor - (tonumber(d.amount) or 0) / 100 end
            end
        end
        local wf = C.GetWorkForceInfo(container, "")
        local wfRatio = (tonumber(wf.maxavailable) or 0) > 0 and ((tonumber(wf.available) or 0) / tonumber(wf.maxavailable)) or 0
        local minCrewP, maxCrewP = GetWareData("crew", "minprice", "maxprice")
        minCrewP, maxCrewP = tonumber(minCrewP) or 0, tonumber(maxCrewP) or 0
        local unitCrewPrice = isOwn and 0 or math.floor(hiringFactor * C.GetContainerBuildPriceFactor(container) * (maxCrewP - wfRatio * (maxCrewP - minCrewP)) + 0.5)
        local crewPlan = { roles = {}, unassigned = {}, hired = 0, hireddetails = {}, fired = {}, transferdetails = {} }
        for i, rid in ipairs(roles) do
            crewPlan.roles[i] = { wanted = perRole, tiers = { [1] = { wanted = perRole } } }
            crewPlan.hired = crewPlan.hired + perRole
            if perRole > 0 then
                crewPlan.hireddetails[#crewPlan.hireddetails + 1] = { newrole = rid, amount = perRole, price = unitCrewPrice }
            end
        end

        local hullTotal = 0
        if not isOwn then
            hullTotal = hullTotal + (tonumber(C.GetBuildWarePrice(container, hullWare or "")) or 0)
            for _, slotType in ipairs({ "engine", "thruster", "shield", "weapon", "turret" }) do
                for _, sdata in pairs(upgradeplan[slotType] or {}) do
                    local sm = type(sdata) == "table" and sdata.macro or sdata
                    if type(sm) == "string" and sm ~= "" then
                        local w = GetMacroData(sm, "ware")
                        local lok, lwhy = nativeCheckWareLicence(w, yardInfo.fac, isOwn)
                        if not lok then return { ok = false, why = lwhy } end
                        if w and w ~= "" and not GetWareData(w, "volatile") then
                            hullTotal = hullTotal + (tonumber(C.GetBuildWarePrice(container, w)) or 0)
                        end
                    end
                end
            end
            for _, grpType in ipairs({ "turretgroup", "shieldgroup" }) do
                for _, gdata in pairs(upgradeplan[grpType] or {}) do
                    if type(gdata) == "table" and type(gdata.macro) == "string" and gdata.macro ~= "" and (tonumber(gdata.count) or 0) > 0 then
                        local w = GetMacroData(gdata.macro, "ware")
                        local lok, lwhy = nativeCheckWareLicence(w, yardInfo.fac, isOwn)
                        if not lok then return { ok = false, why = lwhy } end
                        if w and w ~= "" and not GetWareData(w, "volatile") then
                            hullTotal = hullTotal + (tonumber(gdata.count) or 0) * (tonumber(C.GetBuildWarePrice(container, w)) or 0)
                        end
                    end
                end
            end
            for _, ammoType in ipairs({ "missile", "drone", "deployable", "countermeasure" }) do
                for amacro, amt in pairs(upgradeplan[ammoType] or {}) do
                    if (tonumber(amt) or 0) > 0 then
                        local w = GetMacroData(amacro, "ware")
                        if w and w ~= "" and not GetWareData(w, "volatile") then
                            hullTotal = hullTotal + (tonumber(amt) or 0) * (tonumber(C.GetBuildWarePrice(container, w)) or 0)
                        end
                    end
                end
            end
            for _, sware in pairs(upgradeplan.software or {}) do
                if type(sware) == "string" and sware ~= "" then
                    local lok, lwhy = nativeCheckWareLicence(sware, yardInfo.fac, isOwn)
                    if not lok then return { ok = false, why = lwhy } end
                    if type(GetContainerWarePrice) == "function" and type(ConvertStringToLuaID) == "function" then
                        hullTotal = hullTotal + discFactor * C.GetContainerBuildPriceFactor(container)
                            * (tonumber(GetContainerWarePrice(ConvertStringToLuaID(tostring(container)), sware, false)) or 0)
                    end
                end
            end
        end
        local roundPrice = type(RoundTotalTradePrice) == "function" and RoundTotalTradePrice or function(x) return math.floor(tonumber(x) or 0) end
        local hp = isOwn and 0 or math.max(0, math.floor(roundPrice(hullTotal)))
        local cp = isOwn and 0 or math.max(0, math.floor(roundPrice(crewPlan.hired * unitCrewPrice)))
        return {
            ok = true, macro = macro, ship = tostring(shipName or macro), class = cls, purpose = tostring(purpose or ""),
            hullPrice = hp, crewPrice = cp, price = hp + cp, isPlayerOwned = isOwn,
            upgradeplan = upgradeplan, crew = crewPlan,
        }
    end)
    if not ok or type(res) ~= "table" then
        return { ok = false, why = "quote failed: " .. clean(res, 100) }
    end
    return res
end

local function nativeAddTask(yardInfo, quote)
    local Helper = rawget(_G, "Helper")
    local container = nativeYardContainer(yardInfo)
    if not (C and Helper and container and type(quote) == "table" and quote.upgradeplan) then return 0 end
    local ok, tid = pcall(function()
        local addInfo = ffi.new("AddBuildTask6Container", {
            blacklists = nil, numblacklists = 0, fightrules = nil, numfightrules = 0, paintmodwareid = "",
        })
        return Helper.callLoadoutFunction(quote.upgradeplan, quote.crew, function(loadout, crewtransfer)
            return C.AddBuildTask6(container, 0, quote.macro, loadout, quote.isPlayerOwned and 0 or quote.hullPrice, crewtransfer, false, "", addInfo)
        end, nil, "UILoadout2")
    end)
    if not ok or not tid then return 0 end
    local s = tostring(tid):gsub("ULL$", ""):gsub("LL$", "")
    return tonumber(s) or 0
end

local function nativeSetMoney(taskId, paid)
    if not (C and paid and paid > 0) then return end
    pcall(function() C.SetBuildTaskTransferredMoney(ffi.new("BuildTaskID", taskId), paid) end)
end

local function getApi()
    if S.testApi then return S.testApi end
    return {
        yardsForGov = function(gid)
            return S.yardsByGov[tostring(gid or "")] or {}
        end,
        quote = nativeQuote,
        addTask = nativeAddTask,
        setTransferredMoney = nativeSetMoney,
    }
end

-- ---------------------------------------------------------------- Reachable Yards & Matching

function A.GovShipProbeYards(gid)
    gid = tostring(gid or "")
    if gid == "" or not AddUITriggeredEvent then return false end
    return (pcall(AddUITriggeredEvent, "ai_influence", "gov_ship_yards", { gid = gid }))
end

function A.GovShipYardsFor(gid)
    local api = getApi()
    local yards = api.yardsForGov and api.yardsForGov(tostring(gid or "")) or {}
    local out = {}
    for _, y in ipairs(type(yards) == "table" and yards or {}) do
        if type(y) == "table" and tostring(y.yid or "") ~= "" then
            local copy = {}
            for k, v in pairs(y) do copy[k] = v end
            copy.macros = nativeMacrosForYard(copy)
            out[#out + 1] = copy
        end
    end
    table.sort(out, function(a, b)
        if (a.isPlayerOwned == true) ~= (b.isPlayerOwned == true) then return a.isPlayerOwned == true end
        local ja, jb = tonumber(a.jumps) or 99, tonumber(b.jumps) or 99
        if ja ~= jb then return ja < jb end
        return tostring(a.yid) < tostring(b.yid)
    end)
    return out
end

function A.GovShipOrderEnabled(ctx)
    if A.GovShipMode() <= 0 then return false end
    if type(ctx) ~= "table" or ctx.role ~= "manager" or tostring(ctx.real_facid or "") ~= "player" or tostring(ctx.gov or "") == "" then
        return false
    end
    local scope = ctx._govStationScope
    local gid = type(scope) == "table" and tostring(scope.station or "") or ""
    if gid == "" and tostring(ctx.seed or ctx.npc_seed or "") ~= "" and type(A._govBySeed) == "table" then
        local g = A._govBySeed[tostring(ctx.seed or ctx.npc_seed)]
        gid = type(g) == "table" and tostring(g.gid or "") or ""
    end
    return #A.GovShipYardsFor(gid) > 0
end

local function matchYard(yards, wanted)
    local w = norm(wanted)
    if w == "" then return yards[1] end
    for _, y in ipairs(yards) do
        if norm(y.yid) == w or norm(y.name) == w then return y end
    end
    for _, y in ipairs(yards) do
        local ny = norm(y.name)
        if ny ~= "" and (ny:find(w, 1, true) or w:find(ny, 1, true)) then return y end
    end
    return nil
end

local function matchShipOnYard(yardInfo, wanted, api)
    local w = norm(wanted)
    if w == "" then return nil, "no ship class or model named" end
    local macros = yardInfo.macros or nativeMacrosForYard(yardInfo)
    local lastErr = nil
    local candidates = {}
    for _, m in ipairs(macros) do
        local q = api.quote(yardInfo, m)
        if type(q) == "table" then
            if q.ok then
                candidates[#candidates + 1] = q
                if norm(m) == w or norm(q.ship) == w then return q, nil end
            elseif norm(m) == w or (q.ship and norm(q.ship) == w) then
                return nil, tostring(q.why or "yard cannot build that ship")
            else
                lastErr = q.why
            end
        end
    end
    -- Substring match on ship display name before generic class words
    for _, q in ipairs(candidates) do
        local ns = norm(q.ship)
        if ns ~= "" and (ns:find(w, 1, true) or w:find(ns, 1, true)) then return q, nil end
    end
    -- Class/role fallback when model named "fighter", "destroyer", "freighter", etc.
    local wantFight = w:find("fighter") or w:find("warship") or w:find("corvette") or w:find("frigate") or w:find("destroyer")
    local wantTrade = w:find("freighter") or w:find("trader") or w:find("transport")
    for _, q in ipairs(candidates) do
        if wantFight and q.purpose == "fight" then return q, nil end
        if wantTrade and q.purpose == "trade" then return q, nil end
    end
    local yLabel = (type(yardInfo.name) == "string" and yardInfo.name ~= "") and yardInfo.name or "that shipyard"
    return nil, lastErr or ("yard " .. yLabel .. " does not offer '" .. tostring(wanted) .. "' to you")
end

-- ---------------------------------------------------------------- Governor Record & Inbox Notice

A.VOICE_FAMILY = A.VOICE_FAMILY or {}
A.VOICE_FAMILY.governor = A.VOICE_FAMILY.governor or { tier = "report", cat = "governors" }

local function notifyGovShip(govInfo, line, recordFact)
    local gid = tostring(govInfo.gid or "")
    local govName = tostring(govInfo.gov or "Governor")
    local sectors = tostring(govInfo.sectors or "")
    local seed = tostring(govInfo.seed or govInfo.govseed or "")
    local tok = (seed ~= "" and seed ~= "nil") and ("npc" .. seed:gsub("%-", "m")) or nil
    if gid ~= "" then
        local q = A._govOutc and A._govOutc[gid] or {}
        q[#q + 1] = line
        while #q > 8 do table.remove(q, 1) end
        if A._govOutc then A._govOutc[gid] = q end
    end
    if tok and A.WithCard and A.AddCardFact then
        pcall(A.WithCard, tok, function(card)
            A.AddCardFact(card, recordFact or ("As governor I recorded a shipyard order update: " .. line), "game_observed", 7, "report")
        end)
    end
    local repMode = tonumber((A.GOV_REPORT or {}).MODE) or 2
    if repMode > 0 then
        local title = "GOVERNOR - " .. govName .. (sectors ~= "" and (" (" .. sectors .. ")") or "")
        local sp = { token = tok, name = govName, role = "Governor" .. (sectors ~= "" and (" of " .. sectors) or ""), officer = true }
        if not (A.VoiceFrom and A.VoiceFrom(sp, title, line, "normal", "",
            "You are the commander's appointed Governor reporting a shipyard order outcome for your province.", govName, "governor")) then
            if AddUITriggeredEvent then
                pcall(AddUITriggeredEvent, "ai_influence", "comms_incoming", {
                    title = title,
                    body = line,
                    sender = govName,
                    priority = "normal",
                    cmdid = "",
                })
            end
        end
    end
end

-- ---------------------------------------------------------------- One-Hull-Per-Task Execution Pump

local pumpNextHull

pumpNextHull = function()
    if S.inFlight ~= nil then return end
    while #S.queue > 0 do
        local oid = table.remove(S.queue, 1)
        local h = nil
        for _, r in ipairs(S.orders) do
            if r.id == oid then h = r; break end
        end
        if h and h.state == "approved" then
            local api = getApi()
            local yards = A.GovShipYardsFor(h.gid)
            local yinfo = matchYard(yards, h.yid)
            local quote = yinfo and api.quote(yinfo, h.macro) or nil
            if not (yinfo and type(quote) == "table" and quote.ok) then
                h.state = "refused"
                h.paid = 0
                h.why = (type(quote) == "table" and quote.why) or "yard or ship configuration no longer available"
                save()
                if A.GovLogRecord then
                    A.GovLogRecord("Governor " .. h.gov .. " shipyard order for " .. h.ship .. " at " .. h.yard .. " was refused.", "govship_ref:" .. h.id)
                end
            else
                local unitPrice = math.max(0, math.floor(tonumber(quote.price) or 0))
                local cap = A.GovShipDayCap()
                local spent = A.GovShipSpentToday()
                local money = (GetPlayerMoney and tonumber(GetPlayerMoney())) or 0
                if cap > 0 and (spent + unitPrice) > cap then
                    h.state = "refused"
                    h.paid = 0
                    h.why = "daily spending cap reached (" .. fmtCr(spent) .. " / " .. fmtCr(cap) .. ")"
                    save()
                    if A.GovLogRecord then
                        A.GovLogRecord("Governor " .. h.gov .. " shipyard order for " .. h.ship .. " at " .. h.yard .. " was refused.", "govship_ref:" .. h.id)
                    end
                elseif (not quote.isPlayerOwned) and money < unitPrice then
                    h.state = "refused"
                    h.paid = 0
                    h.why = "insufficient funds (" .. fmtCr(money) .. " available, " .. fmtCr(unitPrice) .. " needed)"
                    save()
                    if A.GovLogRecord then
                        A.GovLogRecord("Governor " .. h.gov .. " shipyard order for " .. h.ship .. " at " .. h.yard .. " was refused.", "govship_ref:" .. h.id)
                    end
                elseif not AddUITriggeredEvent then
                    h.state = "failed"
                    h.paid = 0
                    h.why = "shipyard bridge unavailable"
                    save()
                else
                    h.hullPrice = quote.hullPrice
                    h.crewPrice = quote.crewPrice
                    h.price = unitPrice
                    h.own = quote.isPlayerOwned == true
                    h.eta = quote.eta
                    h.pid = "gspay_" .. h.id
                    S.inFlight = { order = h, yardInfo = yinfo, quote = quote }
                    local okSend = pcall(AddUITriggeredEvent, "ai_influence", "gov_ship_charge", {
                        oid = h.id,
                        pid = h.pid,
                        gid = h.gid,
                        yid = h.yid,
                        fac = h.fac,
                        ship = h.ship,
                        price = unitPrice,
                        own = h.own and 1 or 0,
                    })
                    if not okSend then
                        S.inFlight = nil
                        h.state = "failed"
                        h.paid = 0
                        h.why = "failed to submit yard payment"
                        save()
                    else
                        return
                    end
                end
            end
        end
    end
end

local function parseWire(param)
    local q = {}
    for k, v in tostring(param or ""):gmatch("([%w_]+)=([^|]*)") do q[k] = v end
    return q
end

local function findOrder(oid)
    for _, r in ipairs(S.orders) do
        if r.id == oid then return r end
    end
    return nil
end

local function onCharged(_, param)
    local q = parseWire(param)
    local cur = S.inFlight
    if not cur or q.oid ~= cur.order.id then return end
    local h = cur.order
    if tostring(q.ok) ~= "1" then
        S.inFlight = nil
        h.state = "refused"
        h.paid = 0
        h.why = clean(q.why ~= "" and q.why or "yard payment refused", 160)
        save()
        if A.GovLogRecord then
            A.GovLogRecord("Governor " .. h.gov .. " shipyard order for " .. h.ship .. " at " .. h.yard .. " was refused.", "govship_ref:" .. h.id)
        end
        pumpNextHull()
        return
    end
    local paid = math.max(0, math.floor(tonumber(q.paid) or 0))
    local api = getApi()
    local tid = tonumber(api.addTask(cur.yardInfo, cur.quote)) or 0
    if tid ~= 0 then
        if paid > 0 and api.setTransferredMoney then
            api.setTransferredMoney(tid, paid)
        end
        S.inFlight = nil
        h.state = "ordered"
        h.task = tostring(tid)
        h.paid = paid
        h.paidDay = curDay()
        h.d = gs()
        local etaTxt = fmtEta(h.eta)
        h.why = "Queued at " .. h.yard .. " (task #" .. h.task .. (etaTxt and (", " .. etaTxt) or "") .. ", paid " .. fmtCr(paid) .. ")"
        save()
        if A.GovLogRecord then
            A.GovLogRecord("Governor " .. h.gov .. " placed shipyard order #" .. h.task .. " for " .. h.ship .. " at " .. h.yard .. ".",
                "govship_ok:" .. h.id .. ":" .. h.task, h.d)
        end
        pcall(AddUITriggeredEvent, "ai_influence", "gov_ship_tasked", {
            oid = h.id, ok = 1, task = h.task, yid = h.yid,
        })
        log("ORDERED " .. h.id .. " ship=" .. h.ship .. " yard=" .. h.yid .. " task=" .. h.task .. " paid=" .. paid)
        pumpNextHull()
    else
        -- Engine refused the build task: trigger immediate once-only MD refund and wait for readback before next hull!
        log("TASK REFUSED " .. h.id .. " ship=" .. h.ship .. " yard=" .. h.yid .. " paid=" .. paid .. " -> requesting exact refund")
        h.paid = paid
        local okRef = pcall(AddUITriggeredEvent, "ai_influence", "gov_ship_tasked", {
            oid = h.id, ok = 0, task = "0", why = "The shipyard refused the build task.",
        })
        if not okRef then
            S.inFlight = nil
            h.state = "failed"
            h.why = "The shipyard refused the build task; refund signal failed."
            save()
            if A.GovLogRecord then
                A.GovLogRecord("Governor " .. h.gov .. " shipyard order for " .. h.ship .. " at " .. h.yard .. " was refused.", "govship_ref:" .. h.id)
            end
            pumpNextHull()
        end
    end
end

local function onRefunded(_, param)
    local q = parseWire(param)
    local h = findOrder(q.oid)
    if S.inFlight and S.inFlight.order == h then S.inFlight = nil end
    if not h then
        pumpNextHull()
        return
    end
    local paid = math.max(0, math.floor(tonumber(q.paid) or h.paid or 0))
    local refunded = math.max(0, math.floor(tonumber(q.refunded) or 0))
    local net = math.max(0, paid - refunded)
    h.state = net == 0 and "refused" or "failed"
    h.task = nil
    h.paid = net
    h.paidDay = net > 0 and curDay() or nil
    h.d = gs()
    h.why = net == 0
        and ("Yard refused build task; " .. fmtCr(refunded) .. " returned to your account.")
        or ("Yard refused build task; returned " .. fmtCr(refunded) .. " of " .. fmtCr(paid) .. " Cr.")
    save()
    if A.GovLogRecord then
        A.GovLogRecord("Governor " .. h.gov .. " shipyard order for " .. h.ship .. " at " .. h.yard .. " was refused.", "govship_ref:" .. h.id, h.d)
    end
    notifyGovShip(h, h.ship .. " at " .. h.yard .. ": " .. h.why)
    pumpNextHull()
end

local function onBuildState(_, param)
    local q = parseWire(param)
    local h = findOrder(q.oid)
    if not h then return end
    local st = tostring(q.state or "")
    if st == "building" and (h.state == "ordered" or h.state == "approved") then
        h.state = "building"
        h.d = gs()
        local etaTxt = fmtEta(h.eta)
        h.why = "Under construction at " .. h.yard .. " (task #" .. tostring(h.task or "?") .. (etaTxt and (", " .. etaTxt) or "") .. ")"
        save()
    elseif st == "delivered" then
        local sid = clean(q.sid, 24)
        local sname = clean(q.sname ~= "" and q.sname or h.ship, 60)
        h.state = "delivered"
        h.shipId = sid ~= "" and sid or nil
        if sname ~= "" then h.ship = sname end
        h.d = gs()
        local chainNote = h.purpose == "fight"
            and "joined your fleet for military assignment"
            or "ready for station or trade assignment"
        h.why = "Launched at " .. h.yard .. (sid ~= "" and (" as " .. sid) or "") .. " (" .. chainNote .. ")."
        save()
        notifyGovShip(h, sname .. (sid ~= "" and (" (" .. sid .. ")") or "") .. " has launched from " .. h.yard .. " - " .. chainNote .. ".")
    elseif st == "failed" then
        h.state = "failed"
        h.d = gs()
        h.why = clean(q.why ~= "" and q.why or "Build order ended without a delivered player ship.", 180)
        save()
        notifyGovShip(h, h.ship .. " order at " .. h.yard .. " failed: " .. h.why)
    end
end

local function onYards(_, param)
    local raw = tostring(param or "")
    local gid, rest = raw:match("^gid=([^|]*)|?(.*)$")
    if not gid or gid == "" then return end
    local list = {}
    for entry in rest:gmatch("([^;]+)") do
        local q = {}
        for k, v in entry:gmatch("([%w_]+)=([^~]*)") do q[k] = v end
        if q.yid and q.yid ~= "" then
            local fn = tostring(q.fn or "")
            if fn == "" and A.FactionName and q.fac and q.fac ~= "" then fn = tostring(A.FactionName(q.fac) or "") end
            if fn == "" then fn = "Local Shipyard" end
            list[#list + 1] = {
                yid = q.yid,
                name = q.name ~= "" and q.name or "Shipyard",
                fac = q.fac or "",
                facName = fn,
                jumps = tonumber(q.j) or 0,
                isPlayerOwned = q.own == "1",
                sector = q.sec or "",
            }
        end
    end
    S.yardsByGov[gid] = list
end

-- ---------------------------------------------------------------- Proposal, Approval & Decline API

function A.GovShipHasPendingProposal(gid)
    gid = tostring(gid or "")
    for i = #S.orders, 1, -1 do
        local r = S.orders[i]
        if r and r.gid == gid and r.state == "proposed" then return true, r.batch end
    end
    return false, nil
end

function A.GovShipDecline(gid, reason)
    gid = tostring(gid or "")
    local changed, count, shipName, yardName = false, 0, "", ""
    for _, r in ipairs(S.orders) do
        if r.gid == gid and r.state == "proposed" then
            r.state = "declined"
            r.paid = 0
            r.task = nil
            r.d = gs()
            r.why = clean(reason or "Declined by the Commander.", 140)
            shipName, yardName = r.ship, r.yard
            count = count + 1
            changed = true
        end
    end
    if changed then save() end
    return changed, { kind = "declined", count = count, ship = shipName, yard = yardName }
end

function A.GovShipApprove(gid)
    gid = tostring(gid or "")
    local ids, shipName, yardName, unitPrice = {}, "", "", 0
    for _, r in ipairs(S.orders) do
        if r.gid == gid and r.state == "proposed" then
            r.state = "approved"
            r.d = gs()
            r.why = "Approved by the Commander; submitting to shipyard."
            ids[#ids + 1] = r.id
            shipName, yardName, unitPrice = r.ship, r.yard, r.price
            S.queue[#S.queue + 1] = r.id
        end
    end
    if #ids == 0 then return false, nil end
    save()
    pumpNextHull()
    return true, { kind = "approved", count = #ids, ship = shipName, yard = yardName, unitPrice = unitPrice, total = #ids * unitPrice }
end

function A.GovShipPropose(govInfo, rawProp)
    local mode = A.GovShipMode()
    if mode <= 0 then return false, "governor ship ordering is off" end
    if type(govInfo) ~= "table" or type(rawProp) ~= "table" then return false, "invalid proposal format" end
    local gid = tostring(govInfo.gid or "")
    if gid == "" then return false, "governor station scope unavailable" end

    local count = math.floor(tonumber(rawProp.count) or 0)
    if count < 1 or count > MAX_PER_PROPOSAL then
        return false, "count must be between 1 and " .. MAX_PER_PROPOSAL .. " hulls"
    end

    local api = getApi()
    local yards = A.GovShipYardsFor(gid)
    if #yards == 0 then return false, "no known friendly shipyard or wharf is within reach" end
    local yinfo = matchYard(yards, rawProp.yard)
    if not yinfo then
        return false, "yard '" .. clean(rawProp.yard, 48) .. "' is not a known friendly yard within reach"
    end
    local quote, qwhy = matchShipOnYard(yinfo, rawProp.ship or rawProp.macro or rawProp.class, api)
    if not quote then return false, qwhy or "ship cannot be built at that yard" end

    local unitPrice = math.max(0, math.floor(tonumber(quote.price) or 0))
    local totalPrice = count * unitPrice
    local cap = A.GovShipDayCap()
    local spent = A.GovShipSpentToday()
    if cap > 0 and (spent + totalPrice) > cap then
        return false, "exceeds daily governor ship spending cap (" .. fmtCr(totalPrice) .. " requested; "
            .. fmtCr(math.max(0, cap - spent)) .. " remaining today of " .. fmtCr(cap) .. ")"
    end
    local money = (GetPlayerMoney and tonumber(GetPlayerMoney())) or 0
    if (not quote.isPlayerOwned) and money < totalPrice then
        return false, "insufficient Commander funds (" .. fmtCr(money) .. " available; " .. fmtCr(totalPrice) .. " required)"
    end

    -- Supersede any older unanswered proposal for this governor before recording the new one
    for _, r in ipairs(S.orders) do
        if r.gid == gid and r.state == "proposed" then
            r.state = "declined"
            r.why = "Superseded by a newer proposal."
        end
    end

    S.batchSeq = S.batchSeq + 1
    local batchId = "gsp_" .. S.batchSeq
    local nowT = gs()
    local created = {}
    for _ = 1, count do
        S.seq = S.seq + 1
        local row = {
            id = "gso_" .. S.seq,
            seqn = S.seq,
            batch = batchId,
            gid = gid,
            gov = clean(govInfo.gov or "Governor", 60),
            seed = tostring(govInfo.govseed or govInfo.seed or ""),
            sectors = clean(govInfo.sectors or "", 100),
            yid = yinfo.yid,
            yard = clean((type(yinfo.name) == "string" and yinfo.name ~= "") and yinfo.name or "Shipyard", 70),
            fac = tostring(yinfo.fac or ""),
            own = quote.isPlayerOwned == true,
            macro = quote.macro,
            ship = clean(quote.ship, 60),
            cls = tostring(quote.class or ""),
            purpose = tostring(quote.purpose or ""),
            hullPrice = quote.hullPrice,
            crewPrice = quote.crewPrice,
            price = unitPrice,
            state = "proposed",
            task = nil,
            paid = 0,
            paidDay = nil,
            eta = quote.eta,
            why = clean(rawProp.purpose or "Proposed by governor", 120),
            d = nowT,
        }
        S.orders[#S.orders + 1] = row
        created[#created + 1] = row
    end
    save()

    if mode == 2 then
        local okApp, summary = A.GovShipApprove(gid)
        return okApp, summary
    end
    return true, {
        kind = "proposed",
        batch = batchId,
        count = count,
        ship = quote.ship,
        yard = (type(yinfo.name) == "string" and yinfo.name ~= "") and yinfo.name or "Shipyard",
        unitPrice = unitPrice,
        total = totalPrice,
        eta = quote.eta,
    }
end

-- ---------------------------------------------------------------- Conversation & Courier Helpers

function A.GovShipAsked(text)
    local n = " " .. tostring(text or ""):lower():gsub("[^%w%s]", " ") .. " "
    local hasShip = n:find("%f[%a]ships?%f[%A]") or n:find("%f[%a]warships?%f[%A]") or n:find("%f[%a]fighters?%f[%A]")
        or n:find("%f[%a]corvettes?%f[%A]") or n:find("%f[%a]frigates?%f[%A]") or n:find("%f[%a]destroyers?%f[%A]")
        or n:find("%f[%a]carriers?%f[%A]") or n:find("%f[%a]freighters?%f[%A]") or n:find("%f[%a]miners?%f[%A]")
        or n:find("%f[%a]hulls?%f[%A]")
    local hasBuild = n:find("%f[%a]commission%w*%f[%A]") or n:find("%f[%a]shipyards?%f[%A]") or n:find("%f[%a]wharfs?%f[%A]")
        or n:find("%f[%a]wharves%f[%A]") or n:find("%f[%a]construct%w*%f[%A]") or n:find("%f[%a]procure%w*%f[%A]")
        or (hasShip and (n:find("%f[%a]build%w*%f[%A]") or n:find("%f[%a]buy%w*%f[%A]") or n:find("%f[%a]purchase%w*%f[%A]")
            or (n:find("%f[%a]order%w*%f[%A]") and not n:find("order%w*%s+%S+%s+to%s+"))))
    return hasBuild ~= nil and hasBuild ~= false
end

function A.GovShipConversationDecision(gid, text)
    local hasPending = A.GovShipHasPendingProposal(gid)
    if not hasPending then return nil end
    local low = " " .. tostring(text or ""):lower():gsub("[^%w%s]", " ") .. " "
    -- If the player is asking for a different count/ship, let the model emit a fresh ship_order instead.
    if low:find("%f[%a]instead%f[%A]") or low:find("%f[%a]change%f[%A]") or low:find("%f[%a]make it %d") then
        return nil
    end
    local isNo = low:find("%f[%a]no%f[%A]") or low:find("%f[%a]decline%w*%f[%A]") or low:find("%f[%a]cancel%w*%f[%A]")
        or low:find("hold off", 1, true) or low:find("do not", 1, true) or low:find("don t", 1, true)
        or low:find("too expensive", 1, true) or low:find("%f[%a]wait%f[%A]")
    local isYes = (not isNo) and (low:find("%f[%a]yes%f[%A]") or low:find("%f[%a]approve%w*%f[%A]")
        or low:find("go ahead", 1, true) or low:find("do it", 1, true) or low:find("place that", 1, true)
        or low:find("place the", 1, true) or low:find("%f[%a]proceed%f[%A]") or low:find("%f[%a]agreed%f[%A]")
        or low:find("%f[%a]confirm%w*%f[%A]"))
    if isYes then
        local ok, res = A.GovShipApprove(gid)
        return ok and res or nil
    elseif isNo then
        local ok, res = A.GovShipDecline(gid, "Declined by the Commander in conversation.")
        return ok and res or nil
    end
    return nil
end

function A.GovShipCatalogLines(gid)
    local api = getApi()
    local yards = A.GovShipYardsFor(gid)
    if #yards == 0 then return "REACHABLE SHIPYARDS/WHARVES: none known and friendly within 3 jumps." end
    local lines = {}
    for yi = 1, math.min(4, #yards) do
        local y = yards[yi]
        local ships = {}
        for _, m in ipairs(y.macros or {}) do
            local q = api.quote(y, m)
            if type(q) == "table" and q.ok then
                ships[#ships + 1] = q.ship .. " (" .. (q.isPlayerOwned and "own yard, 0 Cr" or fmtCr(q.price)) .. ")"
                if #ships >= 6 then break end
            end
        end
        local yardLabel = (type(y.name) == "string" and y.name ~= "") and y.name or "Shipyard"
        local facLabel = (type(y.facName) == "string" and y.facName ~= "") and y.facName or "Local Authority"
        lines[#lines + 1] = "- " .. yardLabel .. " [" .. tostring(y.yid) .. ", " .. facLabel
            .. ", " .. tostring(y.jumps or 0) .. " jump(s)]: " .. (#ships > 0 and table.concat(ships, "; ") or "no licensed ships available")
    end
    return "REACHABLE SHIPYARDS/WHARVES (real engine prices, crew included):\n" .. table.concat(lines, "\n")
end

function A.GovShipReaskPrompt(gid, badWhy)
    local cap = A.GovShipDayCap()
    local spent = A.GovShipSpentToday()
    local money = (GetPlayerMoney and tonumber(GetPlayerMoney())) or 0
    return "Your ship_order proposal could not be validated (" .. tostring(badWhy or "invalid terms") .. ").\n"
        .. A.GovShipCatalogLines(gid) .. "\n"
        .. "Commander balance: " .. fmtCr(money) .. ". Daily cap: "
        .. (cap > 0 and (fmtCr(cap) .. " (" .. fmtCr(math.max(0, cap - spent)) .. " remaining today)") or "NO LIMIT") .. ".\n"
        .. "Either return a valid \"ship_order\" naming one of those exact yards and ships within budget, or omit \"ship_order\" and explain the limitation plainly in \"reply\"."
end

local function govInfoFromCtx(ctx)
    if type(ctx) ~= "table" or ctx.role ~= "manager" or tostring(ctx.real_facid or "") ~= "player"
        or tostring(ctx.gov or "") == "" or ctx._gcNow or ctx._ggNow then
        return nil
    end
    local seed = tostring(ctx.seed or ctx.npc_seed or "")
    local scope = type(ctx._govStationScope) == "table" and ctx._govStationScope or nil
    local cached = seed ~= "" and type(A._govBySeed) == "table" and A._govBySeed[seed] or nil
    local gid = (scope and tostring(scope.station or "")) or (cached and tostring(cached.gid or "")) or ""
    local sectors = tostring(ctx.gov):gsub(" :: .*$", "")
    return { gid = gid, gov = tostring(ctx.target or "Governor"), govseed = seed, sectors = sectors }
end

function A.GovShipConversationBlock(token, ctx, text)
    local info = govInfoFromCtx(ctx)
    if not info then return "" end
    local msg = tostring(ctx.cmsg or text or "")
    local asked = A.GovShipAsked(msg)
    local pending = info.gid ~= "" and A.GovShipHasPendingProposal(info.gid) or false
    local recent = info.gid ~= "" and A.GovShipOrdersForGov(info.gid) or {}
    if not asked and not pending and #recent == 0 then return "" end

    local mode = A.GovShipMode()
    if mode <= 0 then
        return "\n\nSHIP COMMISSIONING: OFF in the Commander's settings. You have NO authority to order or commission ships at a shipyard."
            .. " State that plainly and never offer or claim to place a build order."
    end
    if info.gid ~= "" and #(S.yardsByGov[info.gid] or {}) == 0 and not S.testApi then
        A.GovShipProbeYards(info.gid)
    end
    local cap = A.GovShipDayCap()
    local spent = A.GovShipSpentToday()
    local money = (GetPlayerMoney and tonumber(GetPlayerMoney())) or 0
    local parts = {
        "\n\nGOVERNOR SHIP COMMISSIONING (" .. (mode == 1 and "ASK FIRST: propose costed terms and wait for the Commander's yes in conversation before any order is placed"
            or "ON: a valid proposal within the daily cap is submitted immediately, one hull per build task") .. "):",
        "Commander balance: " .. fmtCr(money) .. "; daily cap: " .. (cap > 0 and (fmtCr(cap) .. " (spent today: " .. fmtCr(spent) .. ")") or "NO LIMIT") .. ".",
        "Note (#670): any warship built joins the Commander's military fleet / Officer Corps upon launch, never your civilian roster.",
    }
    if info.gid ~= "" then parts[#parts + 1] = A.GovShipCatalogLines(info.gid) end
    if #recent > 0 then
        local rlines = {}
        for i = 1, math.min(4, #recent) do
            local r = recent[i]
            rlines[#rlines + 1] = r.ship .. " at " .. r.yard .. " [" .. r.state .. ", " .. fmtCr(r.price)
                .. (r.task and (", task #" .. r.task) or "") .. "]"
        end
        parts[#parts + 1] = "RECENT SHIP ORDERS: " .. table.concat(rlines, "; ") .. "."
    end
    return table.concat(parts, "\n")
end

function A.GovShipSchemaFor(T)
    local ctx = type(T) == "table" and T.ctx or nil
    local info = govInfoFromCtx(ctx)
    if not info or A.GovShipMode() <= 0 then return "" end
    local msg = tostring((ctx and ctx.cmsg) or (T and T.text) or "")
    if not A.GovShipAsked(msg) and not (info.gid ~= "" and A.GovShipHasPendingProposal(info.gid)) then return "" end
    return ' "ship_order":{"yard":"<exact yard idcode or name>","ship":"<exact ship name or macro>","count":<integer 1-4>,"purpose":"<short reason>"}'
        .. ' - include ONLY when proposing or placing a real shipyard build order from the reachable yards listed above; omit otherwise.'
end

function A.GovShipReceiptText(res)
    if type(res) ~= "table" then return "" end
    local etaTxt = fmtEta(res.eta)
    if res.kind == "proposed" then
        return "[Shipyard proposal - awaiting your word: " .. tostring(res.count) .. "x " .. tostring(res.ship)
            .. " at " .. tostring(res.yard) .. ", " .. fmtCr(res.unitPrice) .. " each (" .. fmtCr(res.total)
            .. " total, crew included" .. (etaTxt and (", " .. etaTxt) or "") .. "). Answer yes or no in conversation.]"
    elseif res.kind == "approved" then
        return "[Shipyard order submitted: " .. tostring(res.count) .. "x " .. tostring(res.ship) .. " at "
            .. tostring(res.yard) .. " (" .. fmtCr(res.unitPrice) .. " per hull, one build task per hull).]"
    elseif res.kind == "declined" then
        return "[Shipyard proposal declined - nothing ordered and nothing charged.]"
    end
    return ""
end

function A.GovShipHandleTurn(ctx, text, rawReply, raw)
    local info = govInfoFromCtx(ctx)
    if not info or info.gid == "" then return nil end
    local msg = tostring(ctx.cmsg or text or "")

    -- 1. Direct yes/no on an open ASK FIRST proposal
    local dec = A.GovShipConversationDecision(info.gid, msg)
    if dec then
        ctx._govShipActed = true
        ctx._govShipOrdered = (dec.kind == "approved")
        return (tostring(rawReply or "") .. " " .. A.GovShipReceiptText(dec)):gsub("^%s+", ""), dec, nil
    end

    -- 2. Structured ship_order in the model's JSON reply
    if A.GovShipMode() <= 0 then return nil end
    local obj = type(raw) == "table" and raw or nil
    if not obj and type(raw) == "string" and raw:find("ship_order", 1, true) and (A.DecodeJsonLoose or A.DecodeJsonObject) then
        local ok, parsed = pcall(function() return (A.DecodeJsonLoose and A.DecodeJsonLoose(raw)) or (A.DecodeJsonObject and A.DecodeJsonObject(raw)) end)
        if ok and type(parsed) == "table" then obj = parsed end
    end
    if type(obj) ~= "table" or type(obj.ship_order) ~= "table" then return nil end
    local okP, resOrWhy = A.GovShipPropose(info, obj.ship_order)
    if okP and type(resOrWhy) == "table" then
        ctx._govShipActed = true
        ctx._govShipProposed = (resOrWhy.kind == "proposed")
        ctx._govShipOrdered = (resOrWhy.kind == "approved")
        return (tostring(rawReply or "") .. " " .. A.GovShipReceiptText(resOrWhy)):gsub("^%s+", ""), resOrWhy, nil
    end
    return nil, nil, tostring(resOrWhy or "invalid shipyard proposal"), info.gid
end

if RegisterEvent then
    RegisterEvent("AIChat.gov_ship_charged", onCharged)
    RegisterEvent("AIChat.gov_ship_refunded", onRefunded)
    RegisterEvent("AIChat.gov_ship_state", onBuildState)
    RegisterEvent("AIChat.gov_ship_yards", onYards)
    RegisterEvent("AIChat.mod_reset", function()
        S.seq, S.batchSeq = 0, 0
        S.orders, S.yardsByGov, S.queue, S.inFlight = {}, {}, {}, nil
    end)
end

A.GovShipHydrate()
log("aic_shipbuild.lua loaded")
