-- aic_steward.lua - THE STATION ROUNDS (GOV-STEWARD-1 batch 1, DEC-170; Ken 2026-11-10, with a screenshot of a mining outpost
-- with no cargo drones, nobody aboard and empty holds: "lets see if the governor of my sector has any knowledge of the tasks
-- required to manage a sector, this is one of the several examples of things missing").
--
-- What was missing: a governor was told about hostiles, idle ships and ONE line of his own station's books - nothing about the
-- other stations in his sectors. The game itself knows what each station lacks (its upkeep missions, md/upkeep_management.xml);
-- nobody in the mod read it.
--
-- This file reads it: for each of your stations, what the game's own upkeep rules would raise - no manager seated, no cargo
-- drones, a build with no builder, no storage for a ware it uses, no trader or miner assigned, the account short of what
-- production needs, an input running out, a store filling up (the last three are the station's own books, aic_business.lua).
-- A fact that is not a fault on its own (nobody living aboard, empty holds) is a NOTE, never an issue: zero housing or empty
-- storage alone does not stop a station (Codex's reading of the 9.00 upkeep rules, SPEC-GOV-STEWARD-01). A read that failed is
-- unknown and is left out - it is never turned into zero.
--
-- The split (Agent Board, 2026-11-14): this file is the reader and the picture. Codex wires it into the governor's review, his
-- conversation and his change-triggered report (aic_governor.lua, md/ai_influence_chat.xml, aic_providers.lua).
-- Interface: A.StewardOn(), A.GovStationPicture(gid, scope), A.StewardLines(pic), A.StewardPrint(pic).
-- Consumers today: a sector's file on the GOVERNMENT board ("WHAT YOUR STATIONS NEED"); "sim steward" (the native readback).
-- Nothing is stored and nothing is changed in the world. No model call. SETTINGS > ECONOMIC > GOVERNORS "Governors watch your
-- stations" (e_govStations): OFF = no station is read and every consumer gets "not available". ASCII only.
local A = AI_Influence
if not A then return end
local function log(m) if DebugError then DebugError("[AICHAT][STEWARD] " .. tostring(m)) end end
local function s(x) return tostring(x == nil and "" or x) end
local function num(x) return tonumber(x) or 0 end

A.GOV_STEWARD = A.GOV_STEWARD or {}
if A.GOV_STEWARD.watch == nil then A.GOV_STEWARD.watch = true end
-- 664: the governor's station reports (Codex's half reads it; its SETTINGS row arrives with that half): 1 when something
-- changes / 2 every eligible review / 0 off
if A.GOV_STEWARD.reports == nil then A.GOV_STEWARD.reports = 1 end
A.STEWARD_K = A.STEWARD_K or { named = 8, perStation = 4, cacheS = 20 }
local K = A.STEWARD_K

function A.StewardOn() return A.GOV_STEWARD.watch ~= false and A.GOV_STEWARD.watch ~= 0 end

-- ---------------------------------------------------------------- pure (stewardgate)
local CLASSES = { "container", "solid", "liquid" }
local function list(names, max)
    local out = {}
    for i, n in ipairs(names) do if i <= max then out[#out + 1] = n end end
    if #names > max then out[#out + 1] = (#names - max) .. " more" end
    if #out <= 1 then return out[1] or "" end
    return table.concat(out, ", ", 1, #out - 1) .. " and " .. out[#out]
end

-- raw (A.StewardRead's table, or a fixture) -> issues { { code, text } }, notes { text }. Every rule is the game's own upkeep
-- rule (md/upkeep_management.xml, 9.00) or the station's own books; a field that is nil was not read and raises nothing.
function A.StewardIssues(raw)
    local issues, notes = {}, {}
    if type(raw) ~= "table" then return issues, notes end
    local function issue(code, text) issues[#issues + 1] = { code = code, text = text } end
    local build = type(raw.build) == "table" and raw.build or nil
    local builderless = build and build.need == true and tonumber(build.vessels) == 0
    if raw.operational == false then
        -- upkeep 379-384: a build that needs a construction vessel and has none (a station still going up included)
        if builderless then issue("builder", "still under construction and no builder is assigned to it")
        else notes[#notes + 1] = "still under construction" end
        return issues, notes
    end
    if raw.operational ~= true then return issues, notes end   -- not read: nothing is claimed
    if raw.mgr == false then issue("manager", "no manager is seated") end                       -- upkeep 476-479
    local cap = type(raw.cap) == "table" and raw.cap or nil
    local anyCap = cap and (num(cap.container) > 0 or num(cap.solid) > 0 or num(cap.liquid) > 0)
    -- upkeep 513-516: no stored cargo drone, some cargo capacity, room for units. Zero drones alone is not a fault.
    if tonumber(raw.drones) == 0 and anyCap and num(raw.unitCap) > 0 then
        issue("drones", "no cargo drones aboard (room for " .. math.floor(num(raw.unitCap)) .. " drones)")
    end
    if builderless then issue("builder", "a build is waiting and no builder is assigned to it") end
    -- upkeep 482-506: a ware it uses, and no storage of that ware's class at all
    local needs = type(raw.needs) == "table" and raw.needs or {}
    if cap then
        for _, c in ipairs(CLASSES) do
            local wares = type(needs[c]) == "table" and needs[c] or {}
            if #wares > 0 and tonumber(cap[c]) == 0 then
                issue("storage", "no " .. c .. " storage for the " .. list(wares, 3) .. " it uses")
            end
        end
    end
    -- upkeep 405-457 (simplified to what is observed): a seated manager, wares to move, and no ship of that kind assigned
    local subs = type(raw.subs) == "table" and raw.subs or nil
    if raw.mgr == true and subs then
        local trade = type(needs.container) == "table" and needs.container or {}
        if (#trade > 0 or raw.sells == true) and tonumber(subs.trade) == 0 then issue("trader", "no trading ship is assigned to it") end
        local mined = {}
        for _, c in ipairs({ "solid", "liquid" }) do for _, w in ipairs(type(needs[c]) == "table" and needs[c] or {}) do mined[#mined + 1] = w end end
        if #mined > 0 and tonumber(subs.mining) == 0 then issue("miner", "it uses " .. list(mined, 3) .. " and no mining ship is assigned to it") end
    end
    -- the station's own books (aic_business.lua StnProblems: the account against production, a stopped module, an input
    -- running out, a store filling up) - already ranked, the two most pressing
    local n = 0
    for _, p in ipairs(type(raw.books) == "table" and raw.books or {}) do
        if type(p) == "table" and p.kind and p.text and n < 2 then
            n = n + 1
            issue(s(p.kind), s(p.text))
        end
    end
    -- observed, not faults on their own
    local wf = type(raw.wf) == "table" and raw.wf or nil
    if wf and tonumber(wf.cap) == 0 then notes[#notes + 1] = "nobody lives aboard (it has no housing)"
    elseif wf and tonumber(wf.cap) and tonumber(wf.cur) == 0 then notes[#notes + 1] = "its housing stands empty" end
    if anyCap and tonumber(raw.used) == 0 then notes[#notes + 1] = "its holds are empty" end
    return issues, notes
end

-- which readings a station's rules needed and did not get -> { "wf", "subs", ... } (pure). 663, Codex's review of 662: an
-- unread reading is never a zero - a station with one cannot be called clear, and a picture holding one is not available.
local NEEDED = { "mgr", "drones", "unitCap", "cap", "used", "wf", "subs", "build", "books", "needs" }
local function buildRead(b)
    return type(b) == "table" and b.need ~= nil and (b.need ~= true or tonumber(b.vessels) ~= nil)
end
function A.StewardCoverage(raw)
    if type(raw) ~= "table" then return { "station" } end
    if raw.operational == nil then return { "state" } end
    local miss = {}
    if raw.operational == false then
        if not buildRead(raw.build) then miss[#miss + 1] = "build" end
        return miss
    end
    for _, k in ipairs(NEEDED) do
        local v = raw[k]
        local ok = v ~= nil
        if ok and k == "build" then ok = buildRead(v)
        elseif ok and k == "wf" then ok = type(v) == "table" and tonumber(v.cur) ~= nil and tonumber(v.cap) ~= nil
        elseif ok and k == "subs" then ok = type(v) == "table" and tonumber(v.trade) ~= nil and tonumber(v.mining) ~= nil
        elseif ok and k == "cap" then ok = type(v) == "table" and tonumber(v.container) ~= nil and tonumber(v.solid) ~= nil and tonumber(v.liquid) ~= nil
        elseif ok and (k == "drones" or k == "unitCap" or k == "used") then ok = tonumber(v) ~= nil end
        if not ok then miss[#miss + 1] = k end
    end
    return miss
end

-- rows { { idc, name, sector, issues, notes } } -> the picture both lanes agreed (board row 2026-11-14): at most `max` named,
-- stations with something wrong first, then those with a note, each group in station-id order; the rest are counted.
function A.StewardPicture(rows, max, governor)
    max = tonumber(max) or K.named
    local all = {}
    for _, r in ipairs(type(rows) == "table" and rows or {}) do
        if type(r) == "table" and s(r.idc) ~= "" then
            local issues = type(r.issues) == "table" and r.issues or {}
            local notes = type(r.notes) == "table" and r.notes or {}
            all[#all + 1] = { id = s(r.idc), name = s(r.name ~= "" and r.name or "a station"), sector = s(r.sector), issues = issues, notes = notes,
                              healthy = (#issues == 0), rank = (#issues > 0) and 0 or ((#notes > 0) and 1 or 2) }
        end
    end
    table.sort(all, function(a, b) if a.rank ~= b.rank then return a.rank < b.rank end return a.id < b.id end)
    local pic = { available = true, governor = governor, total = #all, troubled = 0, omitted = 0, quiet = 0, rows = {} }
    for _, r in ipairs(all) do
        if r.rank == 0 then pic.troubled = pic.troubled + 1 end
        if r.rank < 2 and #pic.rows < max then pic.rows[#pic.rows + 1] = r
        elseif r.rank < 2 then pic.omitted = pic.omitted + 1
        else pic.quiet = pic.quiet + 1 end
    end
    pic.print = A.StewardPrint({ available = true, all = all })
    local sig = { pic.print }
    for _, r in ipairs(all) do sig[#sig + 1] = r.id .. "#" .. #r.notes end
    pic.revision = table.concat(sig, ";")
    pic.all = all
    return pic
end

-- the report fingerprint: which station has which KIND of problem (never an amount, never a note) - sorted, so the same
-- state always prints the same and a credit moving does not make news
function A.StewardPrint(pic)
    if type(pic) ~= "table" or pic.available ~= true then return "" end
    if type(pic.print) == "string" and pic.all == nil then return pic.print end
    local parts = {}
    for _, r in ipairs(type(pic.all) == "table" and pic.all or (type(pic.rows) == "table" and pic.rows or {})) do
        local seen, codes = {}, {}
        for _, i in ipairs(r.issues or {}) do
            local c = s(i.code)
            if c ~= "" and not seen[c] then seen[c] = true; codes[#codes + 1] = c end
        end
        table.sort(codes)
        if #codes > 0 then parts[#parts + 1] = s(r.id) .. ":" .. table.concat(codes, ",") end
    end
    table.sort(parts)
    return table.concat(parts, "|")
end

-- one station's line: "Argon Mining Outpost ABC-123 (Argon Prime): no cargo drones aboard (room for 40 drones); ..."
function A.StewardRowText(r, withSector)
    local facts = {}
    for i, x in ipairs(r.issues or {}) do if i <= K.perStation then facts[#facts + 1] = s(x.text) end end
    for _, n in ipairs(r.notes or {}) do facts[#facts + 1] = s(n) end
    return s(r.name) .. " " .. s(r.id) .. ((withSector and s(r.sector) ~= "") and (" (" .. s(r.sector) .. ")") or "") .. ": "
        .. ((#facts > 0) and table.concat(facts, "; ") or "nothing raised")
end

-- 695 GOV-NEEDS-1 (live 695, raw-dump replay on the 4B): "no cargo drones aboard (room for 22 drones)" was read back as "no
-- missing drones"; the same turn with each issue stated as a NEED and the notes marked as no fault named the drones twice in
-- two. The briefing says what a station NEEDS; the board and the governor's letters keep the plain reading (StewardRowText).
local function needOf(x)
    local code, text = s(x.code), s(x.text)
    if code == "drones" then
        local room = text:match("room for (%d+)")
        return "cargo drones - it has none" .. (room and (" (room for " .. room .. ")") or "")
    elseif code == "manager" then return "a manager - none is seated"
    elseif code == "builder" then return "a builder - none is assigned to its construction"
    elseif code == "trader" then return "a trading ship - none is assigned to it"
    elseif code == "storage" then
        local cls, wares = text:match("^no (%a+) storage for the (.+) it uses$")
        if cls then return cls .. " storage for the " .. wares .. " it uses - it has none" end
    elseif code == "miner" then
        local wares = text:match("^it uses (.+) and no mining ship is assigned to it$")
        if wares then return "a mining ship for the " .. wares .. " it uses - none is assigned" end
    end
    return "attention: " .. text
end
function A.StewardBriefRow(r)
    local needs, notes = {}, {}
    for i, x in ipairs(r.issues or {}) do if i <= K.perStation then needs[#needs + 1] = "NEEDS " .. needOf(x) end end
    for _, n in ipairs(r.notes or {}) do notes[#notes + 1] = s(n) end
    local t = s(r.name) .. " " .. s(r.id) .. ((s(r.sector) ~= "") and (" (" .. s(r.sector) .. ")") or "") .. ": "
    if #needs > 0 then t = t .. table.concat(needs, "; ") .. "." end
    if #notes > 0 then t = t .. ((#needs > 0) and " " or "") .. "Notes, not faults: " .. table.concat(notes, "; ") .. "." end
    if #needs == 0 and #notes == 0 then t = t .. "nothing raised." end
    return t
end

-- the paragraph for a governor's briefing ("" when there is nothing to tell: watch off, not read, or no station of yours there)
function A.StewardLines(pic)
    if type(pic) ~= "table" or pic.available ~= true or num(pic.total) == 0 then return "" end
    local t = "\nTHE COMMANDER'S STATIONS IN YOUR SECTORS (the game's own readings, taken now): " .. pic.total
        .. ((pic.total == 1) and " station" or " stations") .. "."
    if #pic.rows == 0 then
        -- 663 (Codex's review): "nothing raised" is not "has drones and money" - a station with no room for drones raises
        -- nothing and has none. Only what the rules did NOT raise is said.
        return t .. " The readings raise nothing at any of them: none of the game's own upkeep needs, no account short of what"
            .. " its production needs, no input running out. That is all you know of them - claim nothing more."
    end
    t = t .. " Each station lists what it NEEDS, then notes that are not faults."
    for _, r in ipairs(pic.rows) do t = t .. " " .. A.StewardBriefRow(r) end
    if num(pic.omitted) > 0 then t = t .. " " .. pic.omitted .. " more need attention and are not listed here." end
    if num(pic.quiet) > 0 then
        t = t .. " At the other " .. pic.quiet .. " the readings raise nothing."
    end
    return t .. " These readings are all you know of these stations: state nothing about a station that is not written here, and"
        .. " name no cost you were not given."
end

-- the sector file on the GOVERNMENT board: { { k = "Argon Mining Outpost ABC-123", v = "no cargo drones aboard; ..." } }
function A.StewardFileRows(pic)
    local out = {}
    if type(pic) ~= "table" or pic.available ~= true then return out end
    for _, r in ipairs(pic.rows or {}) do
        local facts = {}
        for i, x in ipairs(r.issues or {}) do if i <= K.perStation then facts[#facts + 1] = s(x.text) end end
        for _, n in ipairs(r.notes or {}) do facts[#facts + 1] = s(n) end
        out[#out + 1] = { k = s(r.name) .. " " .. s(r.id), v = table.concat(facts, "; "), bad = not r.healthy }
    end
    if num(pic.omitted) > 0 then out[#out + 1] = { k = "AND", v = pic.omitted .. " more need attention", bad = true } end
    if num(pic.quiet) > 0 and #out > 0 then out[#out + 1] = { k = "THE REST", v = pic.quiet .. " with nothing raised", bad = false } end
    return out
end

-- does this station sit in one of the named sectors? scope: "Argon Prime, Second Contact II" or { "Argon Prime", ... }
local function norm(x) return (s(x):lower():gsub("%s+sector$", ""):gsub("^%s+", ""):gsub("%s+$", "")) end
function A.StewardInScope(sector, scope)
    local want = norm(sector)
    if want == "" then return false end
    if type(scope) == "string" then
        for name in scope:gmatch("[^,;]+") do if norm(name) == want then return true end end
        return false
    end
    for _, name in ipairs(type(scope) == "table" and scope or {}) do if norm(name) == want then return true end end
    return false
end

-- ---------------------------------------------------------------- impure: the engine reads (each in its own pcall; each
-- declaration as vanilla makes it - one already declared in the shared ffi namespace is simply there)
local okffi, ffi = pcall(require, "ffi")
local C = okffi and ffi.C or nil
local function cdef(d) if okffi then pcall(ffi.cdef, d) end end
cdef("typedef uint64_t UniverseID;")
cdef("typedef struct { const char* name; const char* transport; uint32_t spaceused; uint32_t capacity; } StorageInfo;")   -- helper.lua 91-96
cdef([[typedef struct {
	uint32_t current;
	uint32_t capacity;
	uint32_t optimal;
	uint32_t available;
	uint32_t maxavailable;
	double timeuntilnextupdate;
} WorkForceInfo;]])                                                                                            -- helper.lua 275-282
cdef("const char* GetObjectIDCode(UniverseID objectid);")
cdef("bool IsComponentOperational(UniverseID componentid);")
cdef("uint32_t GetNumAllFactionStations(const char* factionid);")
cdef("uint32_t GetAllFactionStations(UniverseID* result, uint32_t resultlen, const char* factionid);")
cdef("uint32_t GetNumCargoTransportTypes(UniverseID containerid, bool merge);")                                 -- helper.lua 354
cdef("uint32_t GetCargoTransportTypes(StorageInfo* result, uint32_t resultlen, UniverseID containerid, bool merge, bool aftertradeorders);")
cdef("WorkForceInfo GetWorkForceInfo(UniverseID containerid, const char* raceid);")                             -- helper.lua 394
cdef("bool DoesConstructionSequenceRequireBuilder(UniverseID containerid);")                                    -- menu_station_configuration.lua 182
cdef("uint32_t GetNumAssignedConstructionVessels(UniverseID containerid);")                                     -- menu_station_configuration.lua 215

-- one station's raw upkeep facts. A field stays nil when its read failed (unknown is never zero).
function A.StewardRead(id)
    if not (C and id) then return nil, "no engine" end
    local r = { id = id }
    local ok, err = pcall(function()
        r.idc = ffi.string(C.GetObjectIDCode(id))
        r.name, r.sector = GetComponentData(id, "name", "sector")
        r.operational = C.IsComponentOperational(id) and true or false
    end)
    if not ok or s(r.idc) == "" then return nil, s(err) end
    if s(r.sector) == "" then return nil, "sector not read" end   -- a station that cannot be placed cannot be scoped
    pcall(function()                                   -- the manager (map menu: GetComponentData "tradenpc")
        local m = GetComponentData(id, "tradenpc")
        r.mgr = (m ~= nil and m ~= false and m ~= 0) and true or false
    end)
    pcall(function()                                   -- cargo drones stored, and the room for units of any kind (station overview)
        local total = GetUnitStorageData(id)
        if type(total) == "table" then r.unitStored, r.unitCap = tonumber(total.stored), tonumber(total.capacity) end
        local tr = GetUnitStorageData(id, "transport")
        if type(tr) == "table" then
            local n = 0
            for _, u in ipairs(tr) do n = n + num(u.amount) end
            r.drones = n
        end
    end)
    pcall(function()                                   -- cargo capacity by class, and what is in the holds
        local n = C.GetNumCargoTransportTypes(id, false)
        local cap, used = { container = 0, solid = 0, liquid = 0 }, 0
        if n > 0 then
            local buf = ffi.new("StorageInfo[?]", n)
            n = C.GetCargoTransportTypes(buf, n, id, false, false)
            for i = 0, n - 1 do
                used = used + num(buf[i].spaceused)
                for tag in ffi.string(buf[i].transport):gmatch("%a+") do
                    if cap[tag] ~= nil then cap[tag] = cap[tag] + num(buf[i].capacity) end
                end
            end
        end
        r.cap, r.used = cap, used
    end)
    pcall(function()                                   -- the people aboard
        local wf = C.GetWorkForceInfo(id, "")
        r.wf = { cur = tonumber(wf.current), cap = tonumber(wf.capacity), opt = tonumber(wf.optimal) }
    end)
    pcall(function()                                   -- the ships assigned to it, by what they are assigned to do
        local subs = { trade = 0, mining = 0, other = 0, n = 0 }
        for _, sub in ipairs(GetSubordinates(id) or {}) do
            local a = s(GetComponentData(sub, "assignment"))
            subs.n = subs.n + 1
            if a == "trade" then subs.trade = subs.trade + 1 elseif a == "mining" then subs.mining = subs.mining + 1 else subs.other = subs.other + 1 end
        end
        r.subs = subs
    end)
    pcall(function()                                   -- a build that needs a builder (station configuration menu)
        local need = C.DoesConstructionSequenceRequireBuilder(id) and true or false
        local bs = GetComponentData(id, "buildstorage")
        local vessels
        if bs then vessels = tonumber(C.GetNumAssignedConstructionVessels(ConvertIDTo64Bit(bs))) end
        r.build = { need = need, vessels = vessels }
    end)
    pcall(function()                                   -- its own books, and the wares it uses by storage class
        if not (A.StnRead and A.StnCompute and A.StnProblems) then return end
        local raw = A.StnRead(id, { tx = false })
        if not raw then return end
        local b = A.StnCompute(raw, 2)
        r.money, r.prod = b.money, b.prod
        r.books = A.StnProblems(b)
        local needs = { container = {}, solid = {}, liquid = {} }
        local sells = false
        local names = {}
        for w, x in pairs(raw.wares or {}) do names[#names + 1] = w; if x.isprod or x.istrade then sells = true end end
        table.sort(names)
        for _, w in ipairs(names) do
            local x = raw.wares[w]
            if x.isres then
                local okt, tr = pcall(GetWareData, w, "transport")
                if okt and needs[s(tr)] then needs[s(tr)][#needs[s(tr)] + 1] = s(x.name or w) end
            end
        end
        r.needs, r.sells = needs, sells
    end)
    return r
end

local function clock()
    local ok, t = pcall(function() return GetCurRealTime and GetCurRealTime() end)
    return (ok and tonumber(t)) or 0
end

-- impure: the ids of every station of yours (nil, why when the list itself could not be read)
function A.StewardIds()
    if not C then return nil, "no engine" end
    local ids = {}
    local ok, err = pcall(function()
        local n = C.GetNumAllFactionStations("player")
        if n == 0 then return end
        local buf = ffi.new("UniverseID[?]", n)
        n = C.GetAllFactionStations(buf, n, "player")
        for i = 0, n - 1 do ids[#ids + 1] = ConvertStringTo64Bit(tostring(buf[i])) end
    end)
    if not ok then return nil, s(err) end
    return ids
end

-- every station of yours, read at most once every K.cacheS seconds (a board redraw must not re-read the galaxy).
-- -> rows, nil, failed. 663 (Codex's review of 662): a station on the list that could not be read is COUNTED (failed), never
-- dropped - one dropped station made "one unread" look the same as "none owned".
A._steward = A._steward or {}
function A.StewardAll(force)
    local now = clock()
    local c = A._steward
    if not force and c.rows and now >= num(c.t) and now - num(c.t) < K.cacheS then return c.rows, nil, num(c.failed) end
    local ids, why = A.StewardIds()
    if not ids then return nil, s(why) end
    local rows, failed = {}, 0
    for _, id in ipairs(ids) do
        local okr, raw = pcall(A.StewardRead, id)
        if okr and type(raw) == "table" then
            raw.issues, raw.notes = A.StewardIssues(raw)
            raw.unread = A.StewardCoverage(raw)
            rows[#rows + 1] = raw
        else
            failed = failed + 1
        end
    end
    A._steward = { rows = rows, failed = failed, t = now }
    return rows, nil, failed
end

-- THE GETTER. gid = the governor's station (carried through, never read from a name); scope = his sectors by name (the
-- review's own `sectors` field) or a list. { available = false, reason } when the watch is off, no sector is named or the
-- stations could not be read - a consumer then says nothing at all.
function A.GovStationPicture(gid, scope)
    if not A.StewardOn() then return { available = false, reason = "the watch is off" } end
    if scope == nil or scope == "" or (type(scope) == "table" and #scope == 0) then return { available = false, reason = "no sector named" } end
    local rows, why, failed = A.StewardAll()
    if not rows then return { available = false, reason = "stations not read: " .. s(why) } end
    -- 663 (Codex's review): an incomplete read is "not available", never a smaller or cleaner picture - a consumer that keeps a
    -- fingerprint must not see a problem vanish because its station, or one of its readings, could not be read
    if num(failed) > 0 then return { available = false, incomplete = true, reason = failed .. " station(s) could not be read" } end
    local mine, part = {}, {}
    for _, r in ipairs(rows) do
        if A.StewardInScope(r.sector, scope) then
            mine[#mine + 1] = r
            if type(r.unread) == "table" and #r.unread > 0 then part[#part + 1] = s(r.idc) .. " (" .. table.concat(r.unread, ", ") .. ")" end
        end
    end
    if #part > 0 then return { available = false, incomplete = true, reason = "readings missing at " .. table.concat(part, "; ") } end
    return A.StewardPicture(mine, K.named, (gid ~= nil and s(gid) ~= "") and { station_id = s(gid) } or nil)
end

-- "sim steward [sector name]": the native readback - every raw reading in the debuglog, to hold against the game's own screens
function A.StewardSim(arg)
    local want = s(arg):gsub("^%s*steward%s*", "")
    local rows, why, failed = A.StewardAll(true)
    if not rows then return "[sim steward: stations not read - " .. s(why) .. "]" end
    if num(failed) > 0 then log("AIC STEWARD " .. failed .. " station(s) on the list could not be read at all") end
    local n, bad = 0, 0
    for _, r in ipairs(rows) do
        if want == "" or A.StewardInScope(r.sector, want) then
            n = n + 1
            if #r.issues > 0 then bad = bad + 1 end
            local function v(x) if x == nil then return "?" end return s(x) end
            local cap, wf, subs, b = r.cap or {}, r.wf or {}, r.subs or {}, r.build or {}
            local codes = {}
            for _, i in ipairs(r.issues) do codes[#codes + 1] = i.code end
            log("AIC STEWARD " .. s(r.idc) .. " " .. s(r.name) .. " | " .. s(r.sector) .. " | operational=" .. v(r.operational) .. " manager=" .. v(r.mgr)
                .. " cargodrones=" .. v(r.drones) .. " units=" .. v(r.unitStored) .. "/" .. v(r.unitCap)
                .. " cap c/s/l=" .. v(cap.container) .. "/" .. v(cap.solid) .. "/" .. v(cap.liquid) .. " used=" .. v(r.used)
                .. " workforce=" .. v(wf.cur) .. "/" .. v(wf.cap) .. " ships trade/mining/other=" .. v(subs.trade) .. "/" .. v(subs.mining) .. "/" .. v(subs.other)
                .. " build need/vessels=" .. v(b.need) .. "/" .. v(b.vessels) .. " account=" .. v(r.money and math.floor(r.money)) .. " needs=" .. v(r.prod and math.floor(r.prod))
                .. " | issues: " .. ((#codes > 0) and table.concat(codes, ",") or "none")
                .. " | unread: " .. ((type(r.unread) == "table" and #r.unread > 0) and table.concat(r.unread, ",") or "none")
                .. " | " .. A.StewardRowText({ name = r.name, id = r.idc, issues = r.issues, notes = r.notes }, false))
        end
    end
    return "[sim steward: " .. n .. " station(s) read" .. ((num(failed) > 0) and (", " .. failed .. " unreadable") or "") .. ((want ~= "") and (" in " .. want) or "") .. ", " .. bad .. " with something wrong - debuglog AIC STEWARD]"
end

log("aic_steward.lua loaded (the station rounds; watch " .. (A.StewardOn() and "on" or "off") .. ")")
