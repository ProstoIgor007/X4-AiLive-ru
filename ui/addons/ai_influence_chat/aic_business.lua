-- aic_business.lua - #891 N1 STATION MANAGERS (Notion 4064618ed15b81dfaa48f80f6e59edc3, the final design of 2026-10-27).
-- S1 diagnostics, S2 the books in conversation, S3 reports, S4a ordered account allocations and surplus returns.
-- S4a offers bounded terms only on a direct order; MD saves them and executes only after the player's confirmation.
-- No autonomous funding proposals or price changes. S4r requisition filing and S5 trade-limit orders remain separate work;
-- the old autonomous-sheet and pricing designs were withdrawn. S1 diagnostic commands remain explicit test lanes.
--
-- Your own station managers read their REAL books - the engine's transaction log (money in cents), the account against
-- vanilla's own figures (productionmoney, and the estimate productionmoney + supply budget + trade-ware budget, menu_map.lua
-- infoSubmenuSetManagerAccountToEstimate), stock, production and consumption including the workforce (helper.lua), and the
-- production modules' own states (waiting for resources / for storage, menu_station_overview.lua) - and
--   S2  answer "how's business?" from them in their own voice: the full books only when the commander's words are about the
--       business, otherwise one status line. Skill decides what he has seen (design 3d). Prices are the commander's.
--   S3  write to the commander when something is wrong (account short, an input running out or already out, a store full):
--       once per situation (novelty keys with a margin before a situation counts as cleared, and at least COOL_H game hours
--       between two reports of the same situation - MD-owned), an optional digest, an hourly cap on LOOKS (each is a model
--       call) for all stations, only in comms range (out of range: no model call - the review runs on fresh numbers once it is).
-- Code gives facts, validates and delivers; the manager decides whether it deserves the commander's time and what to say
-- (floor model GPT-OSS-120B: short closed JSON, one targeted re-ask). No dice: nothing here is an attempt on anyone.
-- ALL N1 STATE LIVES IN MD (md/aic_business.xml Store: novelty keys, report stamps, digest clock, the hourly bucket, held tries,
-- outcomes) - this file is stateless apart from a display cache of the station at hand and the one review in flight.
-- Own crew never bill the player: a shortfall is a fact (aic_uix.lua AI_Influence.IsOwnCrew keeps the payment lane shut for
-- the player's own station managers too). Governor stations: their governor review carries one books line; they get no second
-- N1 review - unless governor reports are OFF (then nobody else would tell him).
-- Its own file: aic_uix.lua is past the editor limit (one-line hooks only). Gate: tools/stngate_test.py.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][STN] " .. tostring(m)) end end

-- SETTINGS (aic_tune.lua, ECONOMIC > YOUR STATIONS): each is read where it is used.
--   BOOKS managers know the books (OFF: no books in conversation and no reports from them) | REPORTS 0 OFF, 1 WHEN SOMETHING IS
--   WRONG, 2 ALSO A DIGEST | DIGEST_H digest every (game h) | PER_HOUR looks at the books per hour, all stations together
--   FUNDS direct account transfers | CAP per-move ceiling | COOL_DECLINE_H proposal wait | FRESH_OVERRIDE fresh-order policy
-- Fixed: COOL_H the least game hours between two reports of the same situation; STATIONS read per tick (MD rotates the rest);
-- BUSY_S how long (real s) one review may stay out before the next tick may start another.
A.STN = A.STN or { BOOKS = true, REPORTS = 1, DIGEST_H = 12, PER_HOUR = 2,
                   WINDOW = 21600, MIN = 10000, MAX_TOKENS = 600, WARES = 8, PARTNERS = 3, STATIONS = 20, BODY = 600,
                   COOL_H = 6, BUSY_S = 1800 }
-- Direct account transfers are independent of full books/report settings.
if A.STN.FUNDS == nil then A.STN.FUNDS = 1 end
if A.STN.CAP == nil then A.STN.CAP = 1000000 end
if A.STN.COOL_DECLINE_H == nil then A.STN.COOL_DECLINE_H = 8 end
-- DEC71 (Ken, 2026-11-04): fresh explicit orders override the wait by default.
-- Earlier intent still waits; the strict alternative remains selectable.
if A.STN.FRESH_OVERRIDE == nil then A.STN.FRESH_OVERRIDE = 1 end
if A.STN.LIMITS == nil then A.STN.LIMITS = 1 end
local WARN_H = { 1, 2, 4 }   -- design 3d: a low / middle / high skill manager warns this many hours ahead

-- ---------------------------------------------------------------- engine reads (each declaration as vanilla makes it, each in
-- its own pcall: a type vanilla already declared in the shared ffi namespace cannot be declared twice - it is simply there)
local okffi, ffi = pcall(require, "ffi")
local C = okffi and ffi.C or nil
local function cdef(s) if okffi then pcall(ffi.cdef, s) end end
cdef("typedef uint64_t UniverseID;")
cdef([[typedef struct {
	double time;
	int64_t money;
	int64_t entryid;
	const char* eventtype;
	const char* eventtypename;
	UniverseID partnerid;
	const char* partnername;
	const char* partneridcode;
	int64_t tradeentryid;
	const char* tradeeventtype;
	const char* tradeeventtypename;
	UniverseID buyerid;
	UniverseID sellerid;
	const char* ware;
	uint32_t amount;
	int64_t price;
	bool complete;
} TransactionLogEntry;]])                                                         -- helper.lua 107-125
cdef("typedef struct { double time; int64_t money; int64_t entryid; } MoneyLogEntry;")   -- helper.lua 86-90
cdef([[typedef struct {
	uint32_t current;
	uint32_t capacity;
	uint32_t optimal;
	uint32_t available;
	uint32_t maxavailable;
	double timeuntilnextupdate;
} WorkForceInfo;]])                                                               -- helper.lua 275-282
cdef("uint32_t GetNumTransactionLog(UniverseID componentid, double starttime, double endtime);")
cdef("uint32_t GetTransactionLog(TransactionLogEntry* result, uint32_t resultlen, UniverseID componentid, double starttime, double endtime);")
cdef("uint32_t GetMoneyLog(MoneyLogEntry* result, size_t resultlen, UniverseID componentid, double starttime, double endtime);")
cdef("double GetCurrentGameTime(void);")
cdef("int64_t GetSupplyBudget(UniverseID containerid);")                          -- menu_playerinfo.lua 245
cdef("int64_t GetTradeWareBudget(UniverseID containerid);")                       -- menu_playerinfo.lua 251
cdef("uint32_t GetNumAllFactionStations(const char* factionid);")                 -- menu_playerinfo.lua 206
cdef("uint32_t GetAllFactionStations(UniverseID* result, uint32_t resultlen, const char* factionid);")
cdef("const char* GetObjectIDCode(UniverseID objectid);")
cdef("double GetContainerWareProduction(UniverseID containerid, const char* wareid, bool ignorestate);")
cdef("double GetContainerWareConsumption(UniverseID containerid, const char* wareid, bool ignorestate);")
cdef("int32_t GetContainerBuyLimit(UniverseID containerid, const char* wareid);")
cdef("int32_t GetContainerSellLimit(UniverseID containerid, const char* wareid);")
cdef("bool HasContainerBuyLimitOverride(UniverseID containerid, const char* wareid);")
cdef("bool HasContainerSellLimitOverride(UniverseID containerid, const char* wareid);")
cdef("bool GetContainerWareIsBuyable(UniverseID containerid, const char* wareid);")
cdef("bool GetContainerWareIsSellable(UniverseID containerid, const char* wareid);")
cdef("int32_t GetEntityCombinedSkill(UniverseID entityid, const char* role, const char* postid);")
cdef("bool IsComponentOperational(UniverseID componentid);")
cdef("WorkForceInfo GetWorkForceInfo(UniverseID containerid, const char* raceid);")   -- helper.lua 394
-- S1 P3 + S5 commanded trade-limit overrides as vanilla's LSO slider sets and clears them (helper.lua 298-299, 318-319, 445-446)
cdef("void SetContainerBuyLimitOverride(UniverseID containerid, const char* wareid, int32_t amount);")
cdef("void ClearContainerBuyLimitOverride(UniverseID containerid, const char* wareid);")
cdef("void SetContainerSellLimitOverride(UniverseID containerid, const char* wareid, int32_t amount);")
cdef("void ClearContainerSellLimitOverride(UniverseID containerid, const char* wareid);")

local function num(v) return tonumber(v) or 0 end
local function credits(n)
    n = math.floor(num(n) + 0.5)
    local s = tostring(math.abs(n)):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return ((n < 0) and "-" or "") .. s .. " Cr"
end
local function signed(n) n = math.floor(num(n) + 0.5); return ((n > 0) and "+" or "") .. credits(n) end
local function units(n)
    n = math.floor(num(n) + 0.5)
    return (tostring(math.abs(n)):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end
local function hoursText(h)
    h = num(h)
    if h <= 0 then return "now" end
    if h < 1 then return "about " .. math.max(5, math.floor(h * 60 / 5 + 0.5) * 5) .. " min" end
    return "about " .. string.format("%.1f", h):gsub("%.0$", "") .. " h"
end
local function clean(s) return (tostring(s or ""):gsub("[|%^~]", " ")) end

-- pure: the manager's skill (0-100, MD combinedskill / FFI GetEntityCombinedSkill) -> 1 low, 2 middle, 3 high (thirds; P1)
function A.StnBand(skill)
    local s = tonumber(skill)
    if not s then return 2 end
    if s < 34 then return 1 elseif s < 67 then return 2 end
    return 3
end

-- ---------------------------------------------------------------- the station list: idcode -> 64-bit id (design 3c)
A._stnIds = A._stnIds or {}
function A.StnIdOf(idcode)
    idcode = tostring(idcode or "")
    if idcode == "" or not C then return nil end
    local cached = A._stnIds[idcode]
    if cached then
        local okc, code = pcall(function() return ffi.string(C.GetObjectIDCode(cached)) end)
        if okc and code == idcode then return cached end
        A._stnIds[idcode] = nil
    end
    local ok, id = pcall(function()
        local n = C.GetNumAllFactionStations("player")
        if n == 0 then return nil end
        local buf = ffi.new("UniverseID[?]", n)
        n = C.GetAllFactionStations(buf, n, "player")
        local hit
        for i = 0, n - 1 do
            local sid = ConvertStringTo64Bit(tostring(buf[i]))
            local code = ffi.string(C.GetObjectIDCode(sid))
            A._stnIds[code] = sid
            if code == idcode then hit = sid end
        end
        return hit
    end)
    if not ok then log("station list unreadable: " .. tostring(id)) return nil end
    return id
end

-- impure: the workforce's needs per ware, read ONCE per station. Helper.getWorkforceConsumption (helper.lua 12335) reads the race
-- resources and every race's workforce again for EACH ware; this is its formula, accumulated in one pass.
local function workforceNeeds(id)
    local out = {}
    pcall(function()
        for _, ri in ipairs(GetWorkForceRaceResources(id) or {}) do
            local okw, wf = pcall(function() return C.GetWorkForceInfo(id, ri.race) end)
            local cur = (okw and wf) and num(wf.current) or 0
            for _, res in ipairs(ri.resources or {}) do
                if res.ware and num(res.cycleduration) > 0 and num(ri.productamount) > 0 then
                    out[res.ware] = (out[res.ware] or 0) + math.floor(num(res.cycle) * 3600 / num(res.cycleduration) * cur / num(ri.productamount) + 0.5)
                end
            end
        end
    end)
    return out
end

-- impure: one station's raw books from the engine (never a computed verdict - StnCompute reads these)
--   opts.tx = false: skip the transaction log (the tick's problem scan needs only the account, the wares and the modules)
function A.StnRead(id, opts)
    opts = opts or {}
    if not (C and id) then return nil, "no engine" end
    local r = { id = id, wares = {}, tx = {}, waiting = 0, storewait = 0, stallN = 0, txRead = (opts.tx ~= false) }
    local ok, err = pcall(function()
        r.name, r.money, r.prod, r.owned = GetComponentData(id, "name", "money", "productionmoney", "isplayerowned")
        pcall(function()   -- his name from the engine, not the wire: a name never breaks a wire
            local m = GetComponentData(id, "tradenpc")
            if m then r.mgrName = GetComponentData(m, "name") end
        end)
        r.supplyC = tonumber(C.GetSupplyBudget(id)) or 0
        r.tradeC = tonumber(C.GetTradeWareBudget(id)) or 0
        r.now = C.GetCurrentGameTime()
        if opts.tx ~= false then
            local t0 = math.max(0, r.now - 2 * num(A.STN.WINDOW))
            local n = C.GetNumTransactionLog(id, t0, r.now)
            if n > 0 then
                local buf = ffi.new("TransactionLogEntry[?]", n)
                n = C.GetTransactionLog(buf, n, id, t0, r.now)
                for i = 0, n - 1 do
                    local e = buf[i]
                    -- which side of the trade the station is on (vanilla's own rule, helper.lua: seller / buyer == the container)
                    local side = ""
                    if e.sellerid ~= 0 and e.sellerid == id then side = "s" elseif e.buyerid ~= 0 and e.buyerid == id then side = "b" end
                    r.tx[#r.tx + 1] = { t = e.time, c = tonumber(e.money), ty = ffi.string(e.eventtype), who = ffi.string(e.partnername),
                                        ware = ffi.string(e.ware), amt = tonumber(e.amount), pc = tonumber(e.price), side = side,
                                        tty = ffi.string(e.tradeeventtype) }
                end
            end
        end
        local allres, products, tradewares, cargo = GetComponentData(id, "allresources", "products", "tradewares", "cargo")
        cargo = (type(cargo) == "table") and cargo or {}
        local function mark(w, k)
            if type(w) ~= "string" or w == "" then return end
            r.wares[w] = r.wares[w] or { ware = w }
            r.wares[w][k] = true
        end
        for _, w in ipairs(allres or {}) do mark(w, "isres") end
        for _, w in ipairs(products or {}) do mark(w, "isprod") end
        for _, w in ipairs(tradewares or {}) do mark(w, "istrade") end
        for w in pairs(cargo) do mark(w, "held") end
        local wf = workforceNeeds(id)                  -- the workforce's own needs are inputs too
        for w in pairs(wf) do mark(w, "isres") end
        for w, x in pairs(r.wares) do
            local okn, nm = pcall(function() return GetWareData(w, "name") end)
            x.name = (okn and type(nm) == "string" and nm ~= "") and nm or w
            x.stock = num(cargo[w])
            x.rp = num(C.GetContainerWareProduction(id, w, false))
            x.rc = num(C.GetContainerWareConsumption(id, w, false))
            x.rw = num(wf[w])
            local okl, lim = pcall(function() return GetWareProductionLimit(id, w) end)
            x.plimit = okl and num(lim) or 0
        end
        -- the production modules' own states, as vanilla's station overview reads them (menu_station_overview.lua 2480-2483):
        -- a module waiting for resources has STOPPED - at ignorestate=false it consumes nothing, so the rates alone never call
        -- that input short. Its product's recipe (GetWareData "resources", menu_encyclopedia.lua 2299) names the input: one held
        -- below a cycle's amount is stalled. A module waiting for storage: its product has no room.
        pcall(function()
            for _, m in ipairs(GetProductionModules(id) or {}) do
                local okm, d = pcall(GetProductionModuleData, m)
                if okm and type(d) == "table" then
                    if d.state == "waitingforresources" then
                        r.waiting = r.waiting + 1
                        local hit = false
                        for _, p in ipairs(d.products or {}) do
                            local okr, res = pcall(GetWareData, p.ware, "resources")
                            for _, q in ipairs((okr and type(res) == "table") and res or {}) do
                                local x = q.ware and r.wares[q.ware]
                                if x and x.isres and num(x.stock) < num(q.amount) then x.stalled = true; hit = true end
                            end
                        end
                        if not hit then r.stallN = r.stallN + 1 end   -- stopped, the input not named (another race's recipe)
                    elseif d.state == "waitingforstorage" then
                        r.storewait = r.storewait + 1
                        for _, p in ipairs(d.products or {}) do
                            local x = p.ware and r.wares[p.ware]
                            if x then x.storefull = true end
                        end
                    end
                end
            end
        end)
    end)
    if not ok then return nil, tostring(err) end
    return r
end

-- pure: the books from the raw reads (gate 1, 2). Money in the log is in cents. Sales and purchases (vanilla's descriptions,
-- helper.lua 10689-10723): `trade` (the seller / buyer id, else the sign), `sellship` (a wharf earns through it), and the station's
-- OWN TRADERS' orders that carry a ware - `orderqueue_remove` "funds received as a result of selling wares", `orderqueue_add` "funds
-- transferred for the purpose of purchasing wares" (a trader-run station sells through these only). An order with no ware is money
-- moved to or from our traders: a line of its own, in the net. `transfer` and `script_*` are not business and are left out.
function A.StnCompute(raw, band)
    band = tonumber(band) or 2
    local warnH = WARN_H[band] or 2
    local b = { name = tostring(raw.name or "the station"), money = num(raw.money), prod = num(raw.prod), band = band, warnH = warnH,
                waiting = num(raw.waiting), stallN = num(raw.stallN), mgr = tostring(raw.mgrName or ""), txRead = raw.txRead ~= false }
    b.supply, b.tradeware = num(raw.supplyC) / 100, num(raw.tradeC) / 100
    b.E = math.max(0, b.prod + b.supply + b.tradeware)
    local W = num(A.STN.WINDOW)
    local now = num(raw.now)
    local function win() return { sales = 0, purchases = 0, escrow = 0, other = 0, n = 0 } end
    b.cur, b.prev = win(), win()
    local byWare, byPartner, buyers = {}, {}, {}
    for _, e in ipairs(raw.tx or {}) do
        local age = now - num(e.t)
        local w = (age >= 0 and age <= W) and b.cur or ((age > W and age <= 2 * W) and b.prev or nil)
        if w then
            local cr = num(e.c) / 100
            local ware = tostring(e.ware or "")
            local oq = (e.ty == "orderqueue_add" or e.ty == "orderqueue_remove")
            if e.ty == "trade" or e.ty == "sellship" or (oq and ware ~= "") then
                local sale
                if e.side == "s" then sale = true elseif e.side == "b" then sale = false else sale = (cr >= 0) end
                w.n = w.n + 1
                if sale then w.sales = w.sales + cr else w.purchases = w.purchases - cr end   -- a purchase refund (+) lowers purchases
                if w == b.cur then
                    if sale and cr > 0 then local k = (ware ~= "") and ware or e.ty; byWare[k] = (byWare[k] or 0) + cr end
                    local who = tostring(e.who or "")
                    if who ~= "" and not oq then   -- an order's partner is our own trader (helper.lua: the real party is its secondary)
                        byPartner[who] = (byPartner[who] or 0) + math.abs(cr)
                        if sale and cr > 0 then buyers[who] = (buyers[who] or 0) + cr end
                    end
                end
            elseif oq then
                w.escrow = w.escrow + cr
            else
                w.other = w.other + cr
            end
        end
    end
    b.cur.net = b.cur.sales - b.cur.purchases + b.cur.escrow
    b.prev.net = b.prev.sales - b.prev.purchases + b.prev.escrow
    local function top(t, n)
        local l = {}
        for k, v in pairs(t) do l[#l + 1] = { k = k, v = v } end
        table.sort(l, function(x, y) if x.v ~= y.v then return x.v > y.v end return x.k < y.k end)
        while #l > n do table.remove(l) end
        return l
    end
    local function wname(w) local x = (raw.wares or {})[w]; return (x and x.name) or ((w == "sellship") and "ships" or w) end
    local bw = top(byWare, 1)[1]
    b.best = bw and { name = wname(bw.k), v = bw.v } or nil
    local mb = top(buyers, 1)[1]
    b.buyer = mb and { name = mb.k, v = mb.v } or nil
    b.partners = {}
    for _, p in ipairs(top(byPartner, num(A.STN.PARTNERS))) do b.partners[#b.partners + 1] = { name = p.k, v = p.v } end
    -- the wares: stock, rates (units an hour), hours left on an input, a store filling up. Each situation has a RAISE test and a
    -- wider HOLD test (it counts as cleared only past the margin): SHORT under warnH, held under 2 x warnH; FULL at 90% of the
    -- production limit, held over 75%. A stalled input (its module waits for it) is SHORT now. FULL is for final products only -
    -- an intermediate (made and used here, e.g. Energy Cells in a complex) sits at its limit by design - or a module waiting for
    -- storage on any product.
    b.wares = {}
    for w, x in pairs(raw.wares or {}) do
        local need = num(x.rc) + num(x.rw)                 -- consumption includes the workforce (helper.lua line 11893)
        local net = num(x.rp) - need
        local stock = num(x.stock)
        local hours
        if need > 0 then
            if stock <= 0 then hours = 0
            elseif net < 0 then hours = stock / (-net) end
        end
        local stalled = (x.isres and x.stalled) and true or false
        if stalled then hours = 0 end
        local short = (x.isres and (stalled or (need > 0 and hours ~= nil and hours < warnH))) and true or false
        local shortHold = (x.isres and (stalled or (need > 0 and hours ~= nil and hours < 2 * warnH))) and true or false
        local lim = num(x.plimit)
        local fin = (x.isprod and not x.isres and lim > 0) and true or false
        local full = ((fin and stock >= 0.9 * lim) or x.storefull) and true or false   -- against the production limit (helper.lua)
        local fullHold = ((fin and stock >= 0.75 * lim) or x.storefull) and true or false
        b.wares[#b.wares + 1] = { ware = w, name = tostring(x.name or w), stock = stock, rp = num(x.rp), need = need, hours = hours,
                                  short = short, shortHold = shortHold, stalled = stalled, full = full, fullHold = fullHold,
                                  storefull = x.storefull and true or false, isres = x.isres and true or false,
                                  isprod = x.isprod and true or false, istrade = x.istrade and true or false, plimit = lim, sold = byWare[w] or 0 }
    end
    table.sort(b.wares, function(x, y)
        local px = (x.short or x.full) and 0 or 1
        local py = (y.short or y.full) and 0 or 1
        if px ~= py then return px < py end
        if x.sold ~= y.sold then return x.sold > y.sold end
        return x.name < y.name
    end)
    return b
end

-- pure: what is wrong (raised), and which situations still HOLD (not yet cleared past the margin). key = the novelty key.
-- Ranked: urgent first (the account under a quarter of what production needs, an input out within the hour, a stopped
-- module), then the account, then the fewest hours left, then a store filling up.
local function scan(b)
    local out, hold = {}, {}
    if type(b) ~= "table" then return out, hold end
    -- the account: vanilla's own trigger (upkeep_management.xml 389-397: money at or below 90% of productionmoney raises the
    -- "Transfer Resource Money" upkeep notice), so his word and his upkeep notice agree; cleared only back at productionmoney
    if b.prod > 0 and b.money * 10 <= b.prod * 9 and (b.prod - b.money) >= num(A.STN.MIN) then
        out[#out + 1] = { kind = "acct", key = "acct", rank = 0, hours = nil, hi = (b.money < 0.25 * b.prod),
                          text = "the account holds " .. credits(b.money) .. ", short of the " .. credits(b.prod) .. " production needs" }
    end
    if b.prod > 0 and b.money < b.prod then hold[#hold + 1] = "acct" end
    if num(b.stallN) > 0 then
        out[#out + 1] = { kind = "stalled", key = "stalled", rank = 1, hours = 0, hi = true,
                          text = units(b.stallN) .. " production module(s) stopped, waiting for resources" }
        hold[#hold + 1] = "stalled"
    end
    for _, w in ipairs(b.wares or {}) do
        if w.short then
            out[#out + 1] = { kind = "short", key = "short:" .. w.ware, rank = 1, hours = w.hours, hi = (num(w.hours) < 1),
                              text = w.stalled and (w.name .. " has run out - production is waiting for it (" .. units(w.stock) .. " in store)")
                                  or (w.name .. " runs out in " .. hoursText(w.hours) .. " (" .. units(w.stock) .. " in store, " .. units(w.need) .. " used an hour"
                                      .. ((w.rp > 0) and (", " .. units(w.rp) .. " made") or "") .. ")") }
        end
        if w.shortHold then hold[#hold + 1] = "short:" .. w.ware end
        if w.full then
            out[#out + 1] = { kind = "full", key = "full:" .. w.ware, rank = 2, hours = nil, hi = false,
                              text = w.name .. ((w.storefull and not (w.plimit > 0 and w.stock >= 0.9 * w.plimit))
                                  and (" store is full - production is waiting for room (" .. units(w.stock) .. " in store)")
                                  or (" store is nearly full (" .. units(w.stock) .. " of " .. units(w.plimit) .. ")")) }
        end
        if w.fullHold then hold[#hold + 1] = "full:" .. w.ware end
    end
    for _, p in ipairs(out) do p.pri = (p.hi and 0 or 10) + p.rank end
    table.sort(out, function(x, y)
        if x.pri ~= y.pri then return x.pri < y.pri end
        local hx, hy = x.hours or 1e9, y.hours or 1e9
        if hx ~= hy then return hx < hy end
        return x.key < y.key
    end)
    table.sort(hold)
    return out, hold
end
function A.StnProblems(b) local out = scan(b); return out end
function A.StnHoldKeys(b) local _, hold = scan(b); return hold end

-- pure: the facts a manager of this skill has seen (design 3d) - the full books. Wares at most WARES lines, partners at most
-- PARTNERS; 700 tokens or fewer. Skill decides what he has seen (and he says so if asked); he still decides what to say.
function A.StnFacts(b, band)
    band = tonumber(band) or b.band or 2
    local probs = A.StnProblems(b)
    local L = {}
    if b.prod > 0 then
        L[#L + 1] = "Account: " .. credits(b.money) .. ". Production needs at least " .. credits(b.prod) .. " in it to keep buying"
            .. ((b.E > b.prod) and ("; with the supply and trade budgets, about " .. credits(b.E)) or "") .. "."
    else
        L[#L + 1] = "Account: " .. credits(b.money) .. ((b.E > 0) and ("; the supply and trade budgets come to about " .. credits(b.E)) or "") .. "."
    end
    if band >= 2 then
        L[#L + 1] = "Last 6 h: sales " .. credits(b.cur.sales) .. ", purchases " .. credits(b.cur.purchases) .. ", net " .. signed(b.cur.net) .. "."
        if b.best then L[#L + 1] = "Best seller: " .. b.best.name .. " (" .. credits(b.best.v) .. ")." end
        if b.buyer then L[#L + 1] = "Main buyer: " .. b.buyer.name .. " (" .. credits(b.buyer.v) .. ")." end
    end
    if band >= 3 then
        L[#L + 1] = "The 6 h before: sales " .. credits(b.prev.sales) .. ", purchases " .. credits(b.prev.purchases) .. ", net " .. signed(b.prev.net) .. "."
        if b.cur.escrow ~= 0 then L[#L + 1] = "Money moved to and from our own traders with no trade on it, last 6 h: " .. signed(b.cur.escrow) .. " (in the net)." end
        if #b.partners > 0 then
            local p = {}
            for _, x in ipairs(b.partners) do p[#p + 1] = x.name .. " (" .. credits(x.v) .. ")" end
            L[#L + 1] = "Top trading partners, last 6 h: " .. table.concat(p, ", ") .. "."
        end
    elseif band == 2 then
        L[#L + 1] = "You have not kept the figures for the 6 h before, nor a list of trading partners: if he asks for them, say so."
    else
        L[#L + 1] = "You have not kept the sales figures or a list of trading partners: if he asks for them, say so."
    end
    if band >= 2 then
        local n = 0
        for _, w in ipairs(b.wares) do
            if n >= num(A.STN.WARES) then break end
            n = n + 1
            L[#L + 1] = w.name .. ": " .. units(w.stock) .. " in store" .. ((w.rp > 0) and (", making " .. units(w.rp) .. " an hour") or "")
                .. ((w.need > 0) and (", using " .. units(w.need) .. " an hour") or "")
                .. (w.stalled and " - out, production waits for it" or (w.short and (" - runs out in " .. hoursText(w.hours)) or ""))
                .. (w.full and " - store nearly full" or "") .. "."
        end
        if #probs > 0 then
            local t = {}
            for _, p in ipairs(probs) do t[#t + 1] = p.text end
            L[#L + 1] = "What is wrong: " .. table.concat(t, "; ") .. "."
        else
            L[#L + 1] = "Nothing is short or filling up."
        end
    else
        L[#L + 1] = (#probs > 0) and ("The worst of it: " .. probs[1].text .. ".") or "Nothing is short or filling up."
    end
    return L, probs
end

-- pure: the wares this station handles (any skill knows what his own station trades)
function A.StnHandles(b)
    local n = {}
    for _, w in ipairs(b.wares or {}) do if w.isres or w.isprod or w.istrade then n[#n + 1] = w.name end end
    table.sort(n)
    return n
end

-- pure: is the commander talking about the business? (design 3c: full block only then). WHOLE words: "aware", "software",
-- "learn", "restore", "unlimited", "accountable" are not business.
local BUSINESS = { "business", "books", "account", "accounts", "profit", "profits", "profitable", "sales", "sale", "sell", "sells",
                   "selling", "sold", "buy", "buys", "buying", "bought", "stock", "stocks", "trade", "trades", "trading", "budget",
                   "budgets", "surplus", "top up", "limit", "limits", "income", "earn", "earns", "earning", "earnings", "revenue",
                   "money", "credits", "ware", "wares", "production", "producing", "produce", "supply", "supplies", "shortage",
                   "shortages", "running out", "run out", "storage", "store", "stores", "handle", "handles" }
function A.StnAsked(said)
    local t = tostring(said or ""):lower()
    for _, w in ipairs(BUSINESS) do if t:find("%f[%a]" .. w .. "%f[%A]") then return true end end
    return false
end

-- pure: the prompt block for this turn, from the books (S2). nil books = no station at hand.
function A.StnBlockFor(ctx, said, b, mgrSkill)
    if type(ctx) ~= "table" or tostring(ctx.role or "") ~= "manager" or tostring(ctx.real_facid or "") ~= "player" then return "" end
    if ctx.courier then return "" end
    if A.STN.BOOKS == false then return "" end   -- SETTINGS: managers know only what they can see
    if type(b) ~= "table" then return "" end
    local band = A.StnBand(mgrSkill)
    if A.StnAsked(said) then
        local L = A.StnFacts(b, band)
        local h = A.StnHandles(b)
        return " YOUR STATION'S BOOKS (" .. clean(b.name) .. ", from its own records - you are its manager; answer from THESE figures, in"
            .. " your own words, and invent nothing):\n- " .. table.concat(L, "\n- ")
            .. "\nWARES THIS STATION HANDLES: " .. ((#h > 0) and table.concat(h, ", ") or "none yet") .. ". Asked about any other ware, say"
            .. " the station does not handle it."
            .. " Prices are the commander's to set: you may speak of them, you do not change them. These are the commander's own"
            .. " books: you report them as facts; you never ask him for money. These books do not authorise a transfer."
            .. " Only CURRENT VERIFIED ACCOUNT TERMS can offer one on his direct order, awaiting his confirmation."
            .. " Never say funds were moved without a confirmed account receipt."
    end
    local probs = A.StnProblems(b)
    local worst = probs[1]
    return " YOUR STATION (" .. clean(b.name) .. "): account " .. credits(b.money)
        .. ((b.prod > 0) and (" (production needs " .. credits(b.prod) .. ")") or "") .. "; "
        .. ((not worst) and "nothing is wrong" or ((worst.kind == "acct") and "the account is short" or worst.text))
        .. ". Facts to report - you never ask him for money."
end

-- the station at hand (display cache only; MD Stn_ctx says which it is when a channel to your own manager opens). The station's
-- name comes LAST ("|name=..." to the end): a name the player typed may hold "|".
A._stnHere = A._stnHere or nil
function A.StnHereParse(param)
    local p = tostring(param or "")
    local i = p:find("|name=", 1, true)
    local head, name = p, ""
    if i then head, name = p:sub(1, i - 1), p:sub(i + 6) end
    local q = {}
    for pair in head:gmatch("([^|]+)") do
        local eq = pair:find("=", 1, true)
        if eq then q[pair:sub(1, eq - 1)] = pair:sub(eq + 1) end
    end
    if tostring(q.s or "") == "" then return nil end
    return { s = q.s, name = name, mgr = q.mgr or "", seed = q.seed or "", sk = tonumber(q.sk), gov = (q.gov == "1"), outc = q.outc or "",
             fundF = tonumber(q.ff), fundR = tonumber(q.fr), fundB = tonumber(q.fb), fundK = tonumber(q.fk), fundC = tonumber(q.fc) }
end

-- pure: MD's outcome lines ("<game s> a problem", newest last, '^'-joined) -> "a problem 35 min ago; a digest 3 h ago"
function A.StnOutcText(outc, now)
    local t = {}
    now = tonumber(now) or 0
    for rec in tostring(outc or ""):gmatch("[^%^]+") do
        local s, what = rec:match("^(%d+) (.+)$")
        if s and now > 0 then
            local m = math.max(0, math.floor((now - tonumber(s)) / 60))
            t[#t + 1] = what .. " " .. ((m >= 120) and (math.floor(m / 60) .. " h ago") or (m .. " min ago"))
        else
            t[#t + 1] = rec
        end
    end
    return table.concat(t, "; ")
end

-- the conversation's hook (aic_uix.lua, beside LedgerPromptBlock): fresh engine reads every turn
function A.StnPromptBlock(ctx, said)
    if type(ctx) ~= "table" or tostring(ctx.role or "") ~= "manager" or tostring(ctx.real_facid or "") ~= "player" then return "" end
    if ctx.courier then log("AIC STN BOOKS none: a letter is answered without the books (no station at hand)") return "" end
    if A.STN.BOOKS == false then log("AIC STN BOOKS none: Managers know the books is OFF") return "" end
    local h = A._stnHere
    if type(h) ~= "table" then log("AIC STN BOOKS none: no station of yours at hand (MD Stn_ctx did not name one)") return "" end
    local id = A.StnIdOf(h.s)
    if not id then log("AIC STN BOOKS none: station " .. tostring(h.s) .. " is not in your station list") return "" end
    local raw, why = A.StnRead(id, { tx = A.StnAsked(said) })   -- the status line needs no transaction log
    if not raw then log("AIC STN BOOKS none: the books of " .. tostring(h.s) .. " could not be read: " .. tostring(why)) return "" end
    local b = A.StnCompute(raw, A.StnBand(h.sk))
    local out = A.StnBlockFor(ctx, said, b, h.sk)
    local hist = (h.outc ~= "") and ("\nWHAT YOU REPORTED TO HIM LATELY: " .. A.StnOutcText(h.outc, A.GameSeconds and A.GameSeconds()) .. ".") or ""
    if out ~= "" and A.StnAsked(said) then out = out .. hist end
    log("AIC STN BOOKS s=" .. tostring(h.s) .. " band=" .. A.StnBand(h.sk) .. " full=" .. (A.StnAsked(said) and 1 or 0) .. " money=" .. math.floor(b.money)
        .. " E=" .. math.floor(b.E) .. " net6h=" .. math.floor(b.cur.net) .. " sales6h=" .. math.floor(b.cur.sales) .. " problems=" .. #A.StnProblems(b)
        .. " chars=" .. #out)
    return out
end

-- ---------------------------------------------------------------- S3 REPORTS
-- MD's tick wire, field by field, in THIS order (md/aic_business.xml Stn_books_tick builds it; the gate compares the two). No
-- names on the wire: a station name the player typed may hold '~' or '^' - Lua reads the names from the engine.
A.STN_TICK_FIELDS = { "s", "seed", "sk", "gov", "rng", "seen", "dage", "rep" }
-- pure: MD's tick wire -> { now, bucket, stations = { {s, seed, sk, gov, rng, seen, dage, rep} } }
function A.StnTickParse(param)
    local p = tostring(param or "")
    local si = p:find("|st=", 1, true)
    local head, st = p, ""
    if si then head, st = p:sub(1, si - 1), p:sub(si + 4) end
    local q = {}
    for pair in head:gmatch("([^|]+)") do
        local eq = pair:find("=", 1, true)
        if eq then q[pair:sub(1, eq - 1)] = pair:sub(eq + 1) end
    end
    local out = { now = num(q.now), bucket = num(q.bucket), stations = {} }
    for rec in st:gmatch("([^%^]+)") do
        local f = {}
        for v in (rec .. "~"):gmatch("([^~]*)~") do f[#f + 1] = v end
        local s = {}
        for i, k in ipairs(A.STN_TICK_FIELDS) do s[k] = f[i] or "" end
        if s.s ~= "" then
            s.sk, s.gov, s.rng, s.dage = tonumber(s.sk), num(s.gov), num(s.rng), num(s.dage)
            out.stations[#out.stations + 1] = s
        end
    end
    return out
end

-- pure: the novelty keys after this look - what was seen and still HOLDS (StnHoldKeys: not cleared past its margin), plus what
-- was just reported. A situation that cleared leaves, so it is news again if it comes back. Sorted, joined by ','.
function A.StnSeenNext(seen, cur, add)
    local now = {}
    for _, k in ipairs(cur or {}) do now[k] = true end
    local keep = {}
    for k in tostring(seen or ""):gmatch("[^,]+") do if now[k] then keep[k] = true end end
    for _, k in ipairs(add or {}) do keep[k] = true end
    local l = {}
    for k in pairs(keep) do l[#l + 1] = k end
    table.sort(l)
    return table.concat(l, ",")
end
local function keysOf(probs) local l = {}; for _, p in ipairs(probs or {}) do l[#l + 1] = p.key end; return l end

-- pure: when each situation was last REPORTED (MD keeps "key@game s,..." per station) -> { key = game s }
function A.StnRepParse(rep)
    local t = {}
    for k, s in tostring(rep or ""):gmatch("([^,@]+)@(%d+)") do t[k] = tonumber(s) end
    return t
end
-- pure: the stamps after reporting `keys` at `now`; a stamp older than the gap holds nothing back any more and is dropped
function A.StnRepNext(rep, keys, now, gapS)
    local t = A.StnRepParse(rep)
    now = num(now)
    for _, k in ipairs(keys or {}) do t[k] = now end
    local l = {}
    for k, s in pairs(t) do if now - s < num(gapS) then l[#l + 1] = k .. "@" .. math.floor(s) end end
    table.sort(l)
    return table.concat(l, ",")
end

-- a governor's station: his governor review carries the books (design 14) - unless governor reports are OFF, when nobody else
-- would ever tell the commander, so his station is reviewed like any other
local function govReviews(st)
    if num(st and st.gov) ~= 1 then return false end
    local g = A.GOV_REPORT
    return (tonumber(type(g) == "table" and g.MODE or nil) or 2) ~= 0
end

-- pure: which ONE station (if any) is reviewed this tick (gate 9). stations carry .probs (StnProblems). cfg = A.STN. now = game s.
-- Out of comms range: no model call - held until in range. A situation reported less than COOL_H game hours ago waits (it cleared
-- and came back: once is enough). A digest goes only in an hour with no other look yet - it never takes a problem's place.
function A.StnDue(stations, bucket, cfg, now)
    cfg = cfg or A.STN
    if (tonumber(cfg.REPORTS) or 1) <= 0 then return nil, "reports off" end
    if num(bucket) >= (tonumber(cfg.PER_HOUR) or 2) then return nil, "hourly cap (" .. num(bucket) .. " in the last hour)" end
    local gap = (tonumber(cfg.COOL_H) or 6) * 3600
    now = num(now)
    local best, held, cooled = nil, 0, 0
    for _, st in ipairs(stations or {}) do
        if not govReviews(st) then
            local seen = {}
            for k in tostring(st.seen or ""):gmatch("[^,]+") do seen[k] = true end
            local rep = A.StnRepParse(st.rep)
            local fresh = {}
            for _, p in ipairs(st.probs or {}) do
                if not seen[p.key] then
                    if rep[p.key] and now - rep[p.key] < gap then cooled = cooled + 1 else fresh[#fresh + 1] = p end
                end
            end
            local digest = (tonumber(cfg.REPORTS) or 1) >= 2 and num(st.dage) >= (tonumber(cfg.DIGEST_H) or 12) * 3600 and num(bucket) == 0
            if #fresh > 0 or digest then
                if num(st.rng) ~= 1 then
                    held = held + 1
                else
                    local f1 = fresh[1]
                    local c = { st = st, fresh = fresh, digest = digest and #fresh == 0,
                                pri = f1 and (f1.pri or ((f1.hi and 0 or 10) + num(f1.rank))) or 99, hours = f1 and (f1.hours or 1e9) or 1e9 }
                    if not best or c.pri < best.pri or (c.pri == best.pri and c.hours < best.hours) then best = c end
                end
            end
        end
    end
    local note = {}
    if held > 0 then note[#note + 1] = held .. " station(s) with news are out of comms range - held" end
    if cooled > 0 then note[#note + 1] = cooled .. " situation(s) reported less than " .. (gap / 3600) .. " h ago wait" end
    if not best then return nil, (#note > 0) and table.concat(note, "; ") or "nothing new" end
    return best, table.concat(note, "; ")
end

-- pure: whole-word vocabulary a report may not use (design 3b: never pay, fee, owe, debt, payment, invoice, wage, bill). Word
-- boundaries: "lower" and "feedstock" are ordinary words. Returns the word found, or nil.
local BANNED = { "pay", "pays", "paying", "fee", "fees", "owe", "owed", "owes", "owing", "debt", "debts", "payment", "payments",
                 "invoice", "invoices", "wage", "wages", "bill", "bills", "billed", "billing" }
function A.StnVocabBad(text)
    local s = tostring(text or ""):lower()
    for _, w in ipairs(BANNED) do
        if s:find("%f[%a]" .. w .. "%f[%A]") then return w end
    end
    return nil
end

-- Money is whole credits, finite and exactly representable. Unreadable native data
-- is never a zero operating requirement in the funding path.
local MONEY_MAX = 9007199254740991
local function fundNumber(v)
    local n = tonumber(v)
    if not n or n ~= n or n < 0 or n > MONEY_MAX then return nil end
    return n
end

-- pure: floor-model amounts, preserving the existing comma/k/M formats.
function A.StnAmount(v)
    local x
    if type(v) == "number" then x = v
    elseif type(v) == "string" then
        local s = v:lower():gsub("%s", ""):gsub("cr$", "")
        local n, suf = s:match("^([%d%.,]+)([km]?)$")
        if not n then return nil end
        if suf == "" then n = n:gsub(",", "") else n = n:gsub(",", ".") end
        x = tonumber(n)
        if not x then return nil end
        if suf == "k" then x = x * 1000 elseif suf == "m" then x = x * 1000000 end
    end
    x = fundNumber(x)
    if not x or x < 1 then return nil end
    x = math.floor(x + 0.5)
    return (x <= MONEY_MAX) and x or nil
end

-- Fresh, minimal native read for each proposal AND approval. S2/S3's more
-- forgiving display reader stays independent. Supply/trade budgets are cents;
-- productionmoney and the account are credits, as in vanilla's estimate action.
function A.StnFundsRead(idcode)
    local id = A.StnIdOf(idcode)
    if not (id and C) then return nil, "station unavailable" end
    local ok, b = pcall(function()
        local name, money, prod, owned, manager = GetComponentData(id, "name", "money", "productionmoney", "isplayerowned", "tradenpc")
        if owned ~= true or not C.IsComponentOperational(id) or not manager or tonumber(manager) == 0 then return nil end
        money, prod = fundNumber(money), fundNumber(prod)
        local supply, trade, now = fundNumber(C.GetSupplyBudget(id)), fundNumber(C.GetTradeWareBudget(id)), fundNumber(C.GetCurrentGameTime())
        if not (money and prod and supply and trade and now) then return nil end
        local e = fundNumber(prod + supply / 100 + trade / 100)
        if not e then return nil end
        return { s = idcode, name = tostring(name or idcode), id = id, mgr = manager,
                 money = math.floor(money), E = math.ceil(e), now = now }
    end)
    if not ok or not b then return nil, "current operating figures unavailable" end
    return b
end

local function fundText(v)
    return tostring(v or ""):lower():gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
end
local function fundWord(s, w) return s:find("%f[%a]" .. w .. "%f[%A]") ~= nil end
local function fundAmounts(s)
    local out = {}
    for raw in s:gmatch("[%d][%d%.,]*%s*[kKmM]?") do
        local a = A.StnAmount(raw:gsub("[%.,]+$", ""))
        if not a then return nil end
        out[#out + 1] = a
    end
    return out
end

-- CODEX native334: a financial subject returned to the commander's account,
-- not an arbitrary report/cargo sent "back". Existing intent guards still apply.
local function fundSendBack(s)
    local subject, destination = s:match("^send%s+(.-)%s+back%s*(.-)$")
    if not subject or not (destination:match("^to%s+my%s+account%f[%A]")
        or destination:match("^to%s+me%f[%A]")) then return false end
    subject = subject:gsub("^that%s+", ""):gsub("^the%s+", "")
    if subject == "credits" or subject == "funds" or subject == "surplus" then return true end
    subject = subject:gsub("%s+credits?$", ""):gsub("%s+cr$", "")
    return A.StnAmount(subject) ~= nil
end

-- This grants a legal menu, never executes an order. Model choice and an exact
-- saved confirmation remain required. An amount-only follow-up can complete
-- the immediately preceding direct order; conversation drift cannot replay it.
function A.StnFundOrder(current, previous, station)
    if tostring(current or ""):find("[\r\n]") then return nil end
    local s = fundText(current)
    if s == "" or #s > 1200 then return nil end
    local clarification = s:gsub("[%.!?]$", ""):gsub("%s*credits?$", ""):gsub("%s*cr$", "")
    if previous and clarification:match("^[%d][%d%.,]*%s*[km]?$") then
        local prior = A.StnFundOrder(previous, nil, station)
        local amount = A.StnAmount(clarification)
        if prior and not prior.amount and amount then
            return { kind = prior.kind, amount = amount, origin = "previous" }
        end
        return nil
    end
    -- Quotes, hypotheticals, explanations and negated instructions are not an
    -- authorization to move credits, even if they mention a financial verb.
    for code in s:upper():gmatch("%f[%w]%u%u%u%-%d%d%d%f[%W]") do
        if code ~= tostring(station or ""):upper() then return nil end
    end
    s = s:gsub("%f[%w]%a%a%a%-%d%d%d%f[%W]", "")
    if s:find('"', 1, true) or s:find("[%d]%-[%d]") or s:find("%-%s*%d") then return nil end
    for _, w in ipairs({ "not", "never", "don't", "dont", "cannot", "can't", "cant", "if", "unless", "when", "after", "before", "until", "suppose", "imagine", "explain", "said", "quoted", "example", "whether", "instead" }) do
        if fundWord(s, w) then return nil end
    end
    -- Strip only direct polite imperatives, not arbitrary narrative prefixes.
    for _, p in ipairs({ "please ", "can you ", "could you ", "will you ", "would you ", "i want you to ", "i need you to " }) do
        if s:sub(1, #p) == p then s = s:sub(#p + 1); break end
    end
    if s:sub(1, 7) == "please " then s = s:sub(8) end
    local f = s:match("^top%s+up%f[%A]") or s:match("^top%-up%f[%A]") or s:match("^fund%f[%A]")
        or (s:match("^add%f[%A]") and (fundWord(s, "account") or fundWord(s, "funds")))
        or (s:match("^transfer%f[%A]") and (fundWord(s, "into") or fundWord(s, "to")) and fundWord(s, "account"))
    local r = s:match("^return%f[%A]") or s:match("^withdraw%f[%A]")
        or (s:match("^send%f[%A]") and fundWord(s, "surplus") and (fundWord(s, "home") or fundWord(s, "back") or fundWord(s, "me")))
        or fundSendBack(s)
    if not f and not r then return nil end
    -- A sentence containing two instructions needs a fresh single proposal.
    local tail = s:gsub("^top%s+up", ""):gsub("^top%-up", ""):gsub("^%a+", "")
    for _, w in ipairs({ "top up", "fund", "add", "transfer", "return", "withdraw", "send", "then" }) do
        if fundWord(tail, w) then return nil end
    end
    if r and not (fundWord(s, "surplus") or fundWord(s, "account") or fundWord(s, "credits") or fundWord(s, "funds")) then return nil end
    local amounts = fundAmounts(s:gsub("%a%a%a%-%d%d%d", ""))
    if not amounts or #amounts > 1 then return nil end
    return { kind = f and "F" or "R", amount = amounts[1], origin = "current" }
end

-- The caller supplies the saved cooldown decision; unknown state is held.
-- Named amounts obey the same cap and protected purse as ranges.
function A.StnFundsMenu(b, order, free, cfg, blocked)
    local out = {}
    if blocked ~= false or type(cfg) ~= "table" or cfg.FUNDS ~= 1 or type(b) ~= "table" or type(order) ~= "table" then return out end
    local money, e, cap = fundNumber(b.money), fundNumber(b.E), A.StnAmount(cfg.CAP)
    if not (money and e and cap) then return out end
    local lo, hi
    if order.kind == "F" then
        free = fundNumber(free)
        if not free then return out end
        if order.amount ~= nil then lo = math.min(cap, free); hi = lo
        elseif e > money then lo = math.min(e - money, cap, free); hi = math.min(1.5 * e - money, cap, free)
        else return out end
    elseif order.kind == "R" then
        hi = math.min(money - e, cap)
        lo = math.max(10000, math.ceil(hi * 0.25))
    else return out end
    local named
    if order.amount ~= nil then
        named = A.StnAmount(order.amount)
        if not named then return out end
        lo = math.min(named, hi); hi = lo
    end
    lo, hi = math.ceil(lo), math.floor(hi)
    if lo < 10000 or hi < lo then return out end
    out[1] = { kind = order.kind, lo = lo, hi = hi, reduced = named ~= nil and hi < named, requested = named }
    return out
end

-- Closed structured model choice only; prose never authorizes a transaction.
function A.StnFundsChoice(obj, menu)
    if type(obj) ~= "table" or type(menu) ~= "table" then return nil end
    local key = tostring(obj.choice or "")
    if not key:match("^[1-9]%d*$") then return nil end
    local i = tonumber(key)
    local opt = menu[i]
    if not opt then return nil end
    local amount, lo, hi = A.StnAmount(obj.amount), A.StnAmount(opt.lo), A.StnAmount(opt.hi)
    if not (amount and lo and hi) or hi < lo or (opt.kind ~= "F" and opt.kind ~= "R") then return nil end
    return { kind = opt.kind, amount = math.max(lo, math.min(hi, amount)), choice = i }
end

-- S5 (#891): commanded station trade-limit orders (buy limit, reserve floor, clear manual limits).
local UNIT_MAX = 2147483647
function A.StnUnits(v)
    local x
    if type(v) == "number" then x = v
    elseif type(v) == "string" then
        local s = v:lower():gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s*units?$", ""):gsub("%s", "")
        local raw, suf = s:match("^([%d%.,]+)([km]?)$")
        if not raw then return nil end
        if suf == "" then raw = raw:gsub(",", "") else raw = raw:gsub(",", ".") end
        x = tonumber(raw)
        if not x then return nil end
        local scale = (suf == "k" and 1000) or (suf == "m" and 1000000) or 1
        x = x * scale
    end
    local n = fundNumber(x)
    if n == nil or n > UNIT_MAX or n % 1 ~= 0 then return nil end
    return math.floor(n)
end

local function limitAmounts(s)
    local out = {}
    for raw in s:gmatch("[%d][%d%.,]*%s*[kKmM]?") do
        local u = A.StnUnits(raw:gsub("[%.,]+$", ""))
        if u == nil then return nil end
        out[#out + 1] = u
    end
    return out
end

function A.StnLimitWares(idcode)
    local id = A.StnIdOf(idcode)
    if not (id and C) then return nil, "station unavailable" end
    local ok, out = pcall(function()
        local owned, manager = GetComponentData(id, "isplayerowned", "tradenpc")
        if owned ~= true or not C.IsComponentOperational(id) or not manager or tonumber(manager) == 0 then return nil end
        local allres, products, tradewares, cargo = GetComponentData(id, "allresources", "products", "tradewares", "cargo")
        cargo = (type(cargo) == "table") and cargo or {}
        local marks = {}
        local function mark(w, k)
            if type(w) ~= "string" or w == "" then return end
            marks[w] = marks[w] or { ware = w }
            marks[w][k] = true
        end
        for _, w in ipairs(allres or {}) do mark(w, "isres") end
        for _, w in ipairs(products or {}) do mark(w, "isprod") end
        for _, w in ipairs(tradewares or {}) do mark(w, "istrade") end
        for w in pairs(cargo) do mark(w, "held") end
        local wf = workforceNeeds(id)
        for w in pairs(wf) do mark(w, "isres") end
        local res = {}
        for w, m in pairs(marks) do
            local okl, lim = pcall(GetWareProductionLimit, id, w)
            local plimit = okl and fundNumber(lim) or nil
            local buy = fundNumber(C.GetContainerBuyLimit(id, w))
            local sell = fundNumber(C.GetContainerSellLimit(id, w))
            if plimit == nil or buy == nil or sell == nil then return nil end
            local okn, nm = pcall(GetWareData, w, "name")
            if not (okn and type(nm) == "string" and nm ~= "") then return nil end
            res[w] = {
                ware = w, name = nm, stock = math.floor(num(cargo[w])),
                plimit = math.floor(plimit), buy = math.floor(buy), sell = math.floor(sell),
                bo = C.HasContainerBuyLimitOverride(id, w) == true,
                so = C.HasContainerSellLimitOverride(id, w) == true,
                buyable = C.GetContainerWareIsBuyable(id, w) == true,
                sellable = C.GetContainerWareIsSellable(id, w) == true,
                handled = (m.isres or m.isprod or m.istrade) and true or false,
            }
        end
        return res
    end)
    if not ok or type(out) ~= "table" then return nil, "station wares unavailable" end
    return out
end

local function matchStationWare(s, wares)
    if type(wares) ~= "table" then return nil, 0 end
    local hits, seen = {}, {}
    for w, info in pairs(wares) do
        local nm = fundText(info.name or "")
        local wid = fundText(w)
        local matched = (nm ~= "" and fundWord(s, nm)) or (wid ~= "" and fundWord(s, wid))
        if matched and not seen[w] then
            seen[w] = true
            hits[#hits + 1] = info
        end
    end
    table.sort(hits, function(a, b) return #tostring(a.name or "") > #tostring(b.name or "") end)
    -- Prefer a longer multi-word ware name if a shorter ware name is a strict phrase inside it.
    if #hits > 1 then
        local topNm = fundText(hits[1].name or "")
        local distinct = { hits[1] }
        for i = 2, #hits do
            local subNm = fundText(hits[i].name or "")
            if subNm == "" or not topNm:find(subNm, 1, true) then distinct[#distinct + 1] = hits[i] end
        end
        hits = distinct
    end
    return hits[1], #hits
end

function A.StnLimitOrder(current, previous, station, wares)
    if tostring(current or ""):find("[\r\n]") then return nil end
    local s = fundText(current)
    if s == "" or #s > 1200 then return nil end
    local clar = s:gsub("[%.!?]$", ""):gsub("%s*units?$", "")
    if previous and clar:match("^[%d][%d%.,]*%s*[km]?$") then
        local prior = A.StnLimitOrder(previous, nil, station, wares)
        local u = A.StnUnits(clar)
        if prior and prior.ware and prior.amount == nil and (prior.kind == "B" or prior.kind == "K") and u ~= nil then
            return { kind = prior.kind, ware = prior.ware, wname = prior.wname, amount = u, dir = prior.dir, origin = "previous" }
        end
        return nil
    end
    local wantStation = tostring(station or ""):upper()
    for code in s:upper():gmatch("%f[%w]%u%u%u%-%d%d%d%f[%W]") do
        if code ~= wantStation then return nil end
    end
    s = s:gsub("%f[%w]%a%a%a%-%d%d%d%f[%W]", "")
    if s:find('"', 1, true) or s:find("?", 1, true) or s:find(";", 1, true) or s:find("[%d]%-[%d]") or s:find("%-%s*%d") then return nil end
    for _, w in ipairs({ "not", "never", "don't", "dont", "cannot", "can't", "cant", "if", "unless", "when", "after", "before", "until",
                         "suppose", "imagine", "explain", "said", "quoted", "example", "whether", "instead", "why", "how", "what", "who", "where",
                         "price", "prices", "credit", "credits", "cr", "account", "accounts", "surplus", "funds", "then" }) do
        if fundWord(s, w) then return nil end
    end
    for _, p in ipairs({ "please ", "can you ", "could you ", "will you ", "would you ", "i want you to ", "i need you to " }) do
        if s:sub(1, #p) == p then s = s:sub(#p + 1); break end
    end
    if s:sub(1, 7) == "please " then s = s:sub(8) end
    s = s:gsub("^%s+", "")
    local kind, dir
    local startsClear = s:match("^clear%f[%A]") or s:match("^reset%f[%A]") or s:match("^restore%f[%A]") or s:match("^remove%f[%A]")
    local startsUp = s:match("^raise%f[%A]") or s:match("^increase%f[%A]") or s:match("^lift%f[%A]")
    local startsDown = s:match("^lower%f[%A]") or s:match("^reduce%f[%A]") or s:match("^cut%f[%A]")
    local startsSet = s:match("^set%f[%A]") or s:match("^cap%f[%A]") or s:match("^put%f[%A]") or s:match("^change%f[%A]") or startsUp or startsDown
    if startsUp then dir = "up" elseif startsDown then dir = "down" end
    local hasBuyLim = s:find("buy%s+limits?") or s:find("buying%s+limits?") or s:find("purchase%s+limits?")
    local hasSellLim = s:find("sell%s+limits?") or s:find("selling%s+limits?") or fundWord(s, "reserve") or fundWord(s, "reserves")
    if startsClear and (fundWord(s, "limit") or fundWord(s, "limits") or fundWord(s, "reserve") or fundWord(s, "automatic") or fundWord(s, "manual")) then
        if hasBuyLim and hasSellLim then return nil end
        kind = "C"
    elseif (startsSet and hasBuyLim and not hasSellLim) or s:match("^buy%s+up%s+to%f[%A]") or s:match("^only%s+buy%s+up%s+to%f[%A]") then
        kind = "B"
    elseif (startsSet and hasSellLim and not hasBuyLim)
        or (s:match("^keep%f[%A]") and (fundWord(s, "reserve") or s:find("in%s+store") or s:find("at%s+least") or s:find("on%s+hand")))
        or s:match("^reserve%f[%A]") then
        kind = "K"
    else
        return nil
    end
    -- Reject compound sentences naming two separate actions.
    local tail = s:gsub("^only%s+buy%s+up%s+to", ""):gsub("^buy%s+up%s+to", ""):gsub("^%a+", "")
    for _, w in ipairs({ "clear", "reset", "restore", "remove", "raise", "increase", "lower", "reduce", "cap" }) do
        if fundWord(tail, w) then return nil end
    end
    local winfo, nhits = matchStationWare(s, wares)
    if nhits > 1 then return nil end
    local stripped = winfo and s:gsub(fundText(winfo.name):gsub("(%W)", "%%%1"), " "):gsub(fundText(winfo.ware):gsub("(%W)", "%%%1"), " ") or s
    local nums = limitAmounts(stripped)
    if not nums or #nums > 1 then return nil end
    if kind == "C" and #nums > 0 then return nil end
    local outAmt = (kind == "C") and 0 or nums[1]
    if not winfo then
        return { kind = kind, ware = nil, unknownWare = true, amount = outAmt, dir = dir, origin = "current" }
    end
    return { kind = kind, ware = winfo.ware, wname = winfo.name, amount = outAmt, dir = dir, origin = "current" }
end

function A.StnLimitsMenu(wares, order, cfg, blocked)
    local out = {}
    local function deny(reason) out.why = reason; return out end
    if blocked ~= false or type(cfg) ~= "table" or cfg.LIMITS ~= 1 or type(wares) ~= "table" or type(order) ~= "table" or not order.ware then
        return out
    end
    local w = wares[order.ware]
    if type(w) ~= "table" or not w.handled then return deny("not traded on this station") end
    local plim, buy, sell = fundNumber(w.plimit), fundNumber(w.buy), fundNumber(w.sell)
    if plim == nil or buy == nil or sell == nil then return deny("ware limits unavailable") end
    plim, buy, sell = math.floor(plim), math.floor(buy), math.floor(sell)
    if order.kind == "C" then
        if not w.bo and not w.so then return deny("already under automatic manager control") end
        out[1] = { kind = "C", ware = w.ware, wname = w.name, lo = 0, hi = 0, reduced = false, requested = 0, plimit = plim, buy = buy, sell = sell, bo = w.bo, so = w.so }
        return out
    end
    if plim < 1 then return deny("no storage allocation for that ware") end
    local lo, hi, req
    if order.kind == "B" then
        if w.buyable ~= true then return deny("buying is switched off for " .. w.name .. " on the station overview") end
        if order.amount ~= nil then
            req = A.StnUnits(order.amount)
            if not req or req < 1 then return deny("buy limit must be at least 1 unit") end
            lo = math.min(req, plim); hi = lo
        elseif order.dir == "up" then
            if buy >= plim then return deny("buy limit is already at storage capacity") end
            lo = math.max(1, buy + 1); hi = plim
        elseif order.dir == "down" then
            if buy <= 1 then return deny("buy limit is already at 1 unit") end
            lo = 1; hi = math.min(plim, buy - 1)
        else
            lo = 1; hi = plim
        end
    elseif order.kind == "K" then
        if w.sellable ~= true then return deny("selling is switched off for " .. w.name .. " on the station overview") end
        if order.amount ~= nil then
            req = A.StnUnits(order.amount)
            if req == nil then return deny("reserve floor must be zero or a whole unit count") end
            lo = math.min(req, plim); hi = lo
        elseif order.dir == "up" then
            if sell >= plim then return deny("reserve floor is already at storage capacity") end
            lo = math.max(1, sell + 1); hi = plim
        elseif order.dir == "down" then
            if sell <= 0 then return deny("reserve floor is already zero") end
            lo = 0; hi = math.min(plim, sell - 1)
        else
            lo = math.max(1, math.floor(plim * 0.1))
            hi = math.max(lo, math.floor(plim * 0.5))
        end
    else
        return out
    end
    if hi < lo then return out end
    out[1] = { kind = order.kind, ware = w.ware, wname = w.name, lo = lo, hi = hi,
               reduced = req ~= nil and hi < req, requested = req, plimit = plim, buy = buy, sell = sell, bo = w.bo, so = w.so }
    return out
end

function A.StnLimitsChoice(obj, menu)
    if type(obj) ~= "table" or type(menu) ~= "table" then return nil end
    local key = tostring(obj.choice or "")
    if not key:match("^[1-9]%d*$") then return nil end
    local i = tonumber(key)
    local opt = menu[i]
    if not opt or (opt.kind ~= "B" and opt.kind ~= "K" and opt.kind ~= "C") then return nil end
    if opt.kind == "C" then
        if obj.amount ~= nil and A.StnUnits(obj.amount) ~= 0 then return nil end
        return { kind = "C", ware = opt.ware, wname = opt.wname, amount = 0, choice = i }
    end
    local u, lo, hi = A.StnUnits(obj.amount), A.StnUnits(opt.lo), A.StnUnits(opt.hi)
    if u == nil or lo == nil or hi == nil or hi < lo then return nil end
    if opt.kind == "B" and u < 1 then return nil end
    return { kind = opt.kind, ware = opt.ware, wname = opt.wname, amount = math.min(hi, math.max(lo, u)), choice = i }
end

-- a code point as UTF-8 (a lone half of a surrogate pair is dropped)
local function utf8char(cp)
    if cp < 0x80 then return string.char(cp) end
    if cp < 0x800 then return string.char(0xC0 + math.floor(cp / 64), 0x80 + cp % 64) end
    if cp >= 0xD800 and cp <= 0xDFFF then return "" end
    return string.char(0xE0 + math.floor(cp / 4096), 0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
end
-- a JSON string field, escapes honoured (the fallback when the json library cannot read the reply): \uXXXX becomes the character
local function jstr(t, key)
    local _, e = t:find('"' .. key .. '"%s*:%s*"')
    if not e then return nil end
    local out, i = {}, e + 1
    while i <= #t do
        local c = t:sub(i, i)
        if c == "\\" then
            local n = t:sub(i + 1, i + 1)
            local hex = t:sub(i + 2, i + 5)
            if n == "u" and hex:match("^%x%x%x%x$") then
                out[#out + 1] = utf8char(tonumber(hex, 16))
                i = i + 6
            else
                out[#out + 1] = (n == "n" or n == "t" or n == "r") and " " or n
                i = i + 2
            end
        elseif c == '"' then
            return table.concat(out)
        else
            out[#out + 1] = c
            i = i + 1
        end
    end
    return nil
end

-- pure: the manager's answer -> { choice, amount, report, think } or nil + why (gate 7). menu = the legal options (S3: none).
-- Read with the json library first (aic_uix.lua DecodeJsonObject: a fenced or prose-wrapped object too), else field by field.
-- A choice not on the menu drops the proposal (the report still goes); an amount is parsed, clamped to the option's range, and
-- never filled in; the report must pass the vocabulary and must not be empty when a choice is made.
function A.StnParse(raw, menu)
    local t = tostring(raw or "")
    if t:gsub("%s", "") == "" then return nil, "empty reply" end
    local obj = A.DecodeJsonObject and A.DecodeJsonObject(t) or nil
    if type(obj) ~= "table" and A.DecodeJsonLoose then obj = A.DecodeJsonLoose(t) end
    local report, choice, think, amountRaw
    if type(obj) == "table" then
        if obj.report == nil then return nil, "no report field" end
        report = tostring(obj.report)
        choice = tostring((obj.choice == nil) and "none" or obj.choice):lower()
        think = tostring(obj.think or "")
        amountRaw = obj.amount
    else
        if not t:find('"report"', 1, true) then return nil, "no report field" end
        report = jstr(t, "report") or ""
        choice = (t:match('"choice"%s*:%s*"?([%w]+)"?') or "none"):lower()
        think = jstr(t, "think") or ""
        amountRaw = t:match('"amount"%s*:%s*"([^"]*)"') or t:match('"amount"%s*:%s*([%d%.,]+[kKmM]?)')
    end
    report = report:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    local d = { choice = "none", amount = 0, report = report:sub(1, num(A.STN.BODY)), think = think:sub(1, 200), dropped = nil }
    if choice ~= "none" and choice ~= "0" then
        local opt = (menu or {})[tonumber(choice) or -1]
        if not opt then
            d.dropped = "choice " .. choice .. " is not on the menu"
        else
            local a = A.StnAmount(amountRaw)
            if not a then
                d.dropped = "no readable amount"
            else
                d.choice = tostring(tonumber(choice))
                d.amount = math.max(num(opt.lo), math.min(num(opt.hi), a))
            end
        end
    end
    local bad = A.StnVocabBad(d.report)
    if bad then return nil, 'the report uses the word "' .. bad .. '"' end
    if d.choice ~= "none" and d.report == "" then return nil, "a choice with no report" end
    return d
end

-- the review prompt (floor model: short, closed JSON; the words to use, not a list of words to avoid)
function A.StnReviewPrompt(st, b, due)
    local band = A.StnBand(st.sk)
    local L = A.StnFacts(b, band)
    local what
    if due.digest then
        what = "It is time for your regular summary to the commander: the state of the station in a few sentences."
    else
        local t = {}
        for _, p in ipairs(due.fresh) do t[#t + 1] = p.text end
        what = "NEW SINCE YOU LAST WROTE: " .. table.concat(t, "; ") .. "."
    end
    return "You are " .. clean(st.mgr) .. ", manager of " .. clean(st.name) .. ", one of the commander's own stations. You serve him."
        .. " This is your own look at the station's books - you are not talking to anyone.\n\nTHE BOOKS (the station's own records):\n- "
        .. table.concat(L, "\n- ") .. "\n\n" .. what
        .. "\n\nDecide whether this deserves the commander's time. If it does, write to him in 1-3 sentences in your own voice, with the"
        .. " real figures. Write it as a fact about the station: say account, funds, short, buy, sell, suppliers. You never ask him for"
        .. " money. Prices are his to set. There are no options for you to take now: choice is none."
        .. '\n\nReply ONLY with JSON: {"think":"<one sentence: the fact that matters most>","choice":"none","amount":0,'
        .. '"report":"<1-3 sentences to the commander, or empty if nothing deserves his time>"}'
end

A._stnBusy = A._stnBusy or nil
A._stnGen = A._stnGen or 0
local function rnow() local ok, t = pcall(function() return GetCurRealTime and GetCurRealTime() end); return (ok and tonumber(t)) or 0 end
local function send(name, p)
    local ok, err = pcall(function() AddUITriggeredEvent("ai_influence", name, p) end)
    if not ok then log("send " .. tostring(name) .. " failed: " .. tostring(err)) end
    return ok
end

-- S4a conversation adapter. MD owns every durable term and every credit move.
-- This cache renders saved terms; it cannot authorize a different amount.
A._stnFundOffers = A._stnFundOffers or {}
A._stnFundGeneration = A._stnFundGeneration or 0
A._stnFundClosed = A._stnFundClosed or {}
A._stnFundDoneSeen = A._stnFundDoneSeen or { keys = {}, map = {} }
local function fundHere(ctx)
    if type(ctx) ~= "table" then return nil, "no conversation" end
    -- CODEX native327: UIX opens npc_role/npc_seed; SendDirectChat receives role/seed.
    -- Prefer this actual wrapper, never another conversation's global last context.
    local fc = type(ctx.full_context) == "table" and ctx.full_context or ctx
    local role, fac = ctx.role or ctx.npc_role or fc.npc_role or fc.role, ctx.real_facid or fc.real_facid
    if role ~= "manager" or tostring(fac or "") ~= "player" or ctx.courier or fc.courier then return nil, "not an own manager conversation" end
    local h = A._stnHere
    if type(h) ~= "table" or tostring(h.s or "") == "" or tostring(h.seed or "") == "" then return nil, "station context unavailable" end
    local seed = ctx.seed or ctx.npc_seed or fc.npc_seed or fc.seed
    if type(seed) ~= "string" or seed == "" or seed ~= h.seed then return nil, "manager identity changed or unavailable" end
    return h
end
local function fundFree()
    if A._tuneLoaded ~= true or not (A.UpkeepState and A.PurseFree and GetPlayerMoney) then return nil end
    local ok, free = pcall(function()
        local state = A.UpkeepState()
        if not (state and state.ready == true and type(state.records) == "table") then return nil end
        return A.PurseFree(GetPlayerMoney(), state.records)
    end)
    free = ok and tonumber(free) or nil
    if free and free == free and math.abs(free) <= MONEY_MAX then return free end
    return nil
end
local function fundPolicyKnown()
    return A.STN.FRESH_OVERRIDE == 0 or A.STN.FRESH_OVERRIDE == 1
end
local function fundNow()
    local ok, at = pcall(function() return C and C.GetCurrentGameTime() end)
    return ok and fundNumber(at) or nil
end
local function isLimitKind(k)
    return k == "B" or k == "K" or k == "C"
end
local function wareLabel(w)
    local ok, nm = pcall(function() return GetWareData and GetWareData(w, "name") end)
    if ok and type(nm) == "string" and nm ~= "" then return nm end
    return "that ware"
end
-- The legal menu uses MD's saved wait clock too. It must not offer terms that
-- the executor already knows are resting, or treat missing context as zero.
function A.StnFundsWaiting(h, order, now)
    if type(h) ~= "table" or type(order) ~= "table" or not fundNumber(now) then return nil end
    local stamp
    if order.kind == "F" then stamp = h.fundF
    elseif order.kind == "R" then stamp = h.fundR
    elseif order.kind == "B" then stamp = h.fundB
    elseif order.kind == "K" then stamp = h.fundK
    elseif order.kind == "C" then stamp = h.fundC
    else return nil end
    local untilAt = fundNumber(stamp)
    if untilAt == nil then return nil end
    local old = A._stnFundOffers[h.s]
    if old and old.k == order.kind and now >= old.exp then
        untilAt = math.max(untilAt, old.exp + (tonumber(A.STN.COOL_DECLINE_H) or 8) * 3600)
    end
    return now < untilAt and (order.origin ~= "current" or A.STN.FRESH_OVERRIDE == 0)
end
function A.StnFundsConfig(force)
    if A._tuneLoaded ~= true then return false end
    local on, cap, cool = A.STN.FUNDS, A.STN.CAP, A.STN.COOL_DECLINE_H
    local lim = (A.STN.LIMITS == nil) and 1 or A.STN.LIMITS
    if (on ~= 0 and on ~= 1) or (lim ~= 0 and lim ~= 1) or type(cap) ~= "number" or not A.StnAmount(cap) or cap < 100000 or cap > 5000000 or cap % 100000 ~= 0
        or not fundNumber(cool) or cool < 2 or cool > 24 or cool % 2 ~= 0 then return false end
    if A.UpkeepState and A.UpkeepConfig then
        local ok, state = pcall(A.UpkeepState)
        if ok and state and state.ready == true then pcall(A.UpkeepConfig) end
    end
    local fp = table.concat({ tostring(on), tostring(lim), tostring(cap), tostring(cool), tostring(A.STN.FRESH_OVERRIDE) }, "|")
    local okTime, at = pcall(function() return C and C.GetCurrentGameTime() end)
    local now = (okTime and fundNumber(at)) or 0 -- rate bookkeeping only; never an account/approval observation
    if force or A._stnFundCfg ~= fp or not A._stnFundCfgAt or now - A._stnFundCfgAt >= 60 then
        local p = { on = on, lim = lim, cap = cap, cool = cool }
        if fundPolicyKnown() then p.fresh = A.STN.FRESH_OVERRIDE end
        if not send("aic_stn_cfg", p) then return false end
        A._stnFundCfg, A._stnFundCfgAt = fp, now
    end
    return (on == 1 or lim == 1) and fundPolicyKnown()
end
local function fundNotice(text)
    local menu = rawget(_G, "X4_Terminal_Menu")
    if not menu then return end
    menu.history = menu.history or {}
    menu.history[#menu.history + 1] = { role = "assistant", text = "[" .. tostring(text) .. "]", err = true }
    if menu.active and menu.display then pcall(menu.display) end
    local cm = rawget(_G, "AIC_Comm_Menu")
    if cm and cm.active and cm.refresh then pcall(cm.refresh) end
end
-- CODEX S4a: only a current model reply waits for the shared transcript flush.
-- Saved native proposal/results keep fundNotice's separate immediate custody.
local function fundReplyNotice(ctx, text)
    local menu = rawget(_G, "X4_Terminal_Menu")
    local h, current = fundHere(ctx), menu and fundHere(menu.currentContext)
    if not h or not current or h.s ~= current.s or h.seed ~= current.seed then return false end
    local target = type(ctx) == "table" and ctx.target
    if target ~= nil and tostring(menu.currentContext.target or "") ~= tostring(target) then return false end
    if type(target) == "string" and target ~= "" and type(A.ChanRecordAfterReply) == "function" then
        local ok, queued = pcall(A.ChanRecordAfterReply, target, "[" .. tostring(text) .. "]")
        if ok and queued == true then return true end
    end
    fundNotice(text)
    return false
end
local function fundOf(p)
    if type(p) ~= "table" or p.control ~= "aic_stn_act" or p.dc ~= "aic_stn_decline" then return nil end
    local r = A._stnFundOffers[p.s]
    return r and r.n == p.n and r or nil
end
function A.StnFundsTerms(param)
    local wire = tostring(param or "")
    local split = wire:find("|name=", 1, true)
    if not split then return nil end
    local q = {}
    for k, v in wire:sub(1, split - 1):gmatch("([%w_]+)=([^|]*)") do
        if q[k] ~= nil then return nil end
        q[k] = v
    end
    local n, estimate, exp = fundNumber(q.n), fundNumber(q.e), fundNumber(q.exp)
    if not tostring(q.s or ""):match("^%u%u%u%-%d%d%d$") or not n or n < 1 or n % 1 ~= 0
        or not estimate or estimate % 1 ~= 0 or not exp or exp <= 0 or tostring(q.seed or "") == "" then return nil end
    if isLimitKind(q.k) then
        local w = tostring(q.w or "")
        local amount, requested = A.StnUnits(q.a), A.StnUnits(q.req)
        if not w:match("^[%w_]+$") or amount == nil or requested == nil then return nil end
        if (q.k == "B" and (amount < 1 or requested < amount))
            or (q.k == "K" and (amount < 0 or requested < amount))
            or (q.k == "C" and (amount ~= 0 or requested ~= 0)) then return nil end
        return { s = q.s, n = n, k = q.k, w = w, wname = wareLabel(w), amount = amount, E = estimate, exp = exp,
                 requested = requested, seed = q.seed, name = wire:sub(split + 6) }
    end
    local amount, requested = A.StnAmount(q.a), A.StnAmount(q.req)
    if not amount or amount < 10000 or not requested or requested < amount
        or (q.k ~= "F" and q.k ~= "R") then return nil end
    return { s = q.s, n = n, k = q.k, amount = amount, E = estimate, exp = exp, requested = requested,
             seed = q.seed, name = wire:sub(split + 6) }
end
function A.StnFundsPrompt(ctx, said, card)
    if type(ctx) ~= "table" then return "" end
    ctx._stnFundTurn = nil
    local h = fundHere(ctx)
    if not h then return "" end
    local previous
    local turns = type(card) == "table" and type(card.turns) == "table" and card.turns or {}
    for i = #turns, 1, -1 do
        local t = turns[i]
        if type(t) == "table" and t.role == "user" then previous = t.text; break end
    end
    local order = A.StnFundOrder(said, previous, h.s)
    local prior = A._stnFundOffers[h.s]
    local pending = ""
    -- Reuse the saved station outcomes, including after a UI reload with full
    -- books OFF. Keep complete money and trade-limit receipts; no semantic search or AI call.
    local outcomes = {}
    for record in tostring(h.outc or ""):gmatch("[^%^]+") do
        if record:find("Player account change:", 1, true) or record:find("Station trade-limit proposal", 1, true) then
            outcomes[#outcomes + 1] = record
        end
    end
    if #outcomes > 0 then
        local keep = {}
        for i = math.max(1, #outcomes - 1), #outcomes do keep[#keep + 1] = outcomes[i] end
        pending = "\nPREVIOUS STATION ACCOUNT RECEIPTS (earlier proposals; they do not execute a new transfer): " .. A.StnOutcText(table.concat(keep, "^"), fundNow()) .. "."
    end
    if prior and prior.seed == h.seed then
        local awaiting = A._stnFundAwait and A._stnFundAwait.s == prior.s and A._stnFundAwait.n == prior.n
        local at = fundNow()
        local expired = at and at >= prior.exp
        if isLimitKind(prior.k) then
            local desc = prior.k == "C" and ("restore automatic trade limits on " .. prior.wname)
                or ((prior.k == "B" and ("set " .. prior.wname .. " buy limit to ") or ("keep " .. prior.wname .. " reserve floor at ")) .. units(prior.amount) .. " units")
            pending = pending .. "\nSTATION TRADE-LIMIT PROPOSAL " .. tostring(prior.n) .. ": " .. desc
                .. (awaiting and "; confirmation was sent, but its actual result is still awaited. Do not claim success or failure yet."
                    or (expired and "; these terms have expired. A fresh proposal is needed."
                        or "; proposed only, awaiting his confirmation. No limit has changed on these terms."))
        else
            pending = pending .. "\nSTATION ACCOUNT PROPOSAL " .. tostring(prior.n) .. ": " .. credits(prior.amount)
                .. (prior.k == "F" and " to this station account" or " from this station surplus to the commander")
                .. (awaiting and "; confirmation was sent, but its actual result is still awaited. Do not claim success or failure yet."
                    or (expired and "; these terms have expired. A fresh proposal is needed."
                        or "; proposed only, awaiting his confirmation. No transfer has been authorised on these terms."))
        end
    end
    -- CODEX native321: retain the actual unavailable result so a model's promise cannot stand as a confirmation sheet.
    local function unavailable(why, isLimit)
        ctx._stnFundTurn = { s = h.s, seed = h.seed, said = said, generation = A._stnFundGeneration, blocked = why, isLimit = isLimit }
        return pending .. "\n" .. why
    end
    if not order then
        local wares = A.StnLimitWares(h.s)
        local limOrder = A.StnLimitOrder(said, previous, h.s, wares or {})
        if not limOrder then return pending end
        if A.STN.LIMITS ~= 1 then
            return unavailable("Station trade-limit orders are switched OFF. No trade limit can be proposed or changed. Nothing moved.", true)
        end
        if not A.StnFundsConfig(true) then
            return unavailable("Station trade-limit orders are unavailable at present. No trade limit is proposed or changed. Nothing moved.", true)
        end
        local b = A.StnFundsRead(h.s)
        if not b or not wares then
            return unavailable("The current station ware limits could not be read. No trade limit is proposed or changed. Nothing moved.", true)
        end
        if limOrder.unknownWare or not limOrder.ware or not wares[limOrder.ware] then
            return unavailable("This station does not trade that ware. No trade limit can be proposed or changed. Nothing moved.", true)
        end
        local waiting = A.StnFundsWaiting(h, limOrder, b.now)
        if waiting == nil then
            send("aic_stn_ctx", {})
            return unavailable("The current station proposal state is unavailable. No trade limit is proposed or changed. Nothing moved.", true)
        end
        local menu = A.StnLimitsMenu(wares, limOrder, A.STN, waiting)
        local why = menu.why
        ctx._stnFundTurn = { s = h.s, seed = h.seed, mgr = tostring(b.mgr), said = said, order = limOrder, menu = menu,
                             isLimit = true, generation = A._stnFundGeneration }
        local w = wares[limOrder.ware]
        local wfacts = "\nSTATION TRADE LIMITS (" .. clean(b.name) .. " " .. h.s .. ", " .. clean(w.name) .. "): in store " .. units(w.stock)
            .. " of " .. units(w.plimit) .. " storage allocation; buy limit " .. units(w.buy) .. (w.bo and " (manual)" or " (automatic)")
            .. (w.buyable and "" or " [buying switched OFF]")
            .. "; reserve floor " .. units(w.sell) .. (w.so and " (manual)" or " (automatic)")
            .. (w.sellable and "" or " [selling switched OFF]") .. "."
        if waiting then
            return pending .. wfacts .. " The earlier trade-limit proposal is still within the configured waiting period. Use station choice none; no new limit is proposed or changed."
        end
        if #menu == 0 then
            return pending .. wfacts .. " No legal trade-limit change is available from this instruction" .. (why and (" (" .. why .. ")") or "")
                .. ". Never enable a ware whose buying or selling switch is off, and never alter prices. Use station choice none; explain the constraint. Nothing moved."
        end
        local o = menu[1]
        if o.kind == "C" then
            return pending .. wfacts .. "\nCURRENT VERIFIED TRADE-LIMIT TERMS: ON HIS DIRECT ORDER ONLY: you may propose restoring "
                .. clean(o.wname) .. " to automatic manager trade limits, awaiting his confirmation."
                .. ' Choose in your existing JSON reply: "station":{"choice":"1","amount":0}, or "station":{"choice":"none"} if you refuse.'
                .. " Your say must make clear that these are proposed terms awaiting his confirmation; do not claim the limit has already changed. Prices and trade switches stay untouched."
        end
        local actText = o.kind == "B" and ("propose setting the " .. clean(o.wname) .. " buy limit")
            or ("propose keeping a " .. clean(o.wname) .. " reserve floor (selling only stock above it)")
        return pending .. wfacts .. "\nCURRENT VERIFIED TRADE-LIMIT TERMS: ON HIS DIRECT ORDER ONLY: you may " .. actText
            .. ", between " .. units(o.lo) .. " and " .. units(o.hi) .. " units."
            .. (o.reduced and (" He asked for " .. units(o.requested) .. " units; explain that at most " .. units(o.hi) .. " units fit the station's storage allocation.") or "")
            .. ' Choose in your existing JSON reply: "station":{"choice":"1","amount":<whole units within that range>}, or "station":{"choice":"none"} if you refuse.'
            .. " Your say must make clear that these are proposed terms awaiting his confirmation; do not claim the limit has already changed. Prices and trade switches stay untouched."
    end
    if A.STN.FUNDS ~= 1 then return unavailable("Station account transfers are switched OFF. No transfer can be proposed or made. Nothing moved.") end
    if not A.StnFundsConfig(true) then return unavailable("Account transfers are unavailable at present. No transfer is proposed or made. Nothing moved.") end
    local b, free = A.StnFundsRead(h.s), fundFree()
    if not b or free == nil then return unavailable("The current account or protected available funds could not be read. No transfer is proposed or made. Nothing moved.") end
    local waiting = A.StnFundsWaiting(h, order, b.now)
    if waiting == nil then
        send("aic_stn_ctx", {})
        return unavailable("The current account proposal state is unavailable. No transfer is proposed or made. Nothing moved.")
    end
    local menu = A.StnFundsMenu(b, order, free, A.STN, waiting)
    ctx._stnFundTurn = { s = h.s, seed = h.seed, mgr = tostring(b.mgr), said = said, order = order, menu = menu,
                         generation = A._stnFundGeneration }
    local facts = "\nSTATION ACCOUNT (" .. clean(b.name) .. " " .. h.s .. "): balance " .. credits(b.money)
        .. ", current operating requirement " .. credits(b.E) .. ", commander funds available after reserves and commitments " .. credits(free) .. "."
    if waiting then return pending .. facts .. " The earlier proposal is still within the configured waiting period. Use station choice none; no new transfer is proposed or made." end
    if #menu == 0 then return pending .. facts .. " No legal transfer is available from this instruction. Use station choice none; explain the constraint or ask for a specific amount. Nothing moved." end
    local o = menu[1]
    local action = o.kind == "F" and "propose money FROM the commander TO this station account" or "propose surplus FROM this station account TO the commander"
    return pending .. facts .. "\nCURRENT VERIFIED ACCOUNT TERMS: these capabilities supersede earlier claims about what you cannot do."
        .. " ON HIS DIRECT ORDER ONLY: you may " .. action .. ", between " .. credits(o.lo) .. " and " .. credits(o.hi) .. "."
        .. (o.kind == "R" and " You can propose this surplus return yourself. His confirmation authorises the account transfer; you do not need to send him to another officer or a console. If you decline these available terms, explain your reason rather than claiming this option does not exist." or "")
        .. (o.reduced and (" He asked for " .. credits(o.requested) .. "; explain that only " .. credits(o.hi) .. " can be proposed under the current limits.") or "")
        .. ' Choose in your existing JSON reply: "station":{"choice":"1","amount":<whole credits within that range>}, or "station":{"choice":"none"} if you refuse.'
        .. " Your say must make clear that these are proposed terms awaiting his confirmation. Do not claim that the credits have already moved or the account has been funded. No separate fee or invoice."
end
function A.StnFundsReply(ctx, said, obj)
    local h = fundHere(ctx)
    local turn = type(ctx) == "table" and ctx._stnFundTurn or nil
    if type(ctx) == "table" then ctx._stnFundTurn = nil end
    if not h or not turn or turn.generation ~= A._stnFundGeneration or h.s ~= turn.s or h.seed ~= turn.seed or said ~= turn.said then return false end
    if turn.blocked then fundReplyNotice(ctx, turn.blocked); return false end
    if turn.isLimit then
        local picked = A.StnLimitsChoice(obj, turn.menu)
        if not picked then
            local note = "No station trade-limit proposal was submitted for approval. No limits changed; nothing moved."
            if A.STN.LIMITS == 1 and A.StnFundsConfig(true) then
                local b, wares = A.StnFundsRead(h.s), A.StnLimitWares(h.s)
                if b and wares and tostring(b.mgr) == turn.mgr then
                    local current = A.StnLimitsMenu(wares, turn.order, A.STN, A.StnFundsWaiting(h, turn.order, b.now))[1]
                    if current then
                        local capTxt = current.kind == "C" and ("restoring automatic limits on " .. current.wname)
                            or ((current.kind == "B" and ("a " .. current.wname .. " buy limit up to ") or ("a " .. current.wname .. " reserve floor up to ")) .. units(current.hi) .. " units")
                        note = "No station trade-limit proposal was submitted for approval. Available terms allowed " .. capTxt .. ". No limits changed; nothing moved."
                    end
                end
            end
            fundReplyNotice(ctx, note); return false
        end
        if A.STN.LIMITS ~= 1 or not A.StnFundsConfig(true) then
            fundReplyNotice(ctx, "Station trade-limit orders are switched off or unavailable. No trade limit was proposed or changed."); return false
        end
        local b, wares = A.StnFundsRead(h.s), A.StnLimitWares(h.s)
        if not b or not wares or tostring(b.mgr) ~= turn.mgr then
            fundReplyNotice(ctx, "The current station ware limits could not be confirmed. No trade limit was proposed or changed."); return false
        end
        local current = A.StnLimitsMenu(wares, turn.order, A.STN, A.StnFundsWaiting(h, turn.order, b.now))[1]
        if not current or picked.kind ~= current.kind or picked.ware ~= current.ware or picked.amount < current.lo or picked.amount > current.hi then
            fundReplyNotice(ctx, "Station ware limits or storage changed while the proposal was being written. Ask for fresh terms; no limits changed."); return false
        end
        local reqUnits = (turn.order.amount ~= nil) and turn.order.amount or picked.amount
        return send("aic_stn_ask", { s = h.s, k = picked.kind, w = picked.ware, a = picked.amount, e = b.E, t = b.now,
            origin = turn.order.origin == "current" and 1 or 2, req = reqUnits })
    end
    local picked = A.StnFundsChoice(obj, turn.menu)
    if not picked then
        local note = "No station account proposal was submitted for approval. Nothing moved."
        -- The earlier menu is not a present capability receipt. Recheck before
        -- explaining available terms; a refusal still sends no proposal/payment.
        if A.STN.FUNDS == 1 and A.StnFundsConfig(true) then
            local b, free = A.StnFundsRead(h.s), fundFree()
            if b and free ~= nil and tostring(b.mgr) == turn.mgr then
                local current = A.StnFundsMenu(b, turn.order, free, A.STN, A.StnFundsWaiting(h, turn.order, b.now))[1]
                if current then
                    note = "No station account proposal was submitted for approval. Available terms allowed "
                        .. (current.kind == "R" and "a return" or "an allocation") .. " of up to " .. credits(current.hi) .. ". Nothing moved."
                end
            end
        end
        fundReplyNotice(ctx, note); return false
    end
    if A.STN.FUNDS ~= 1 or not A.StnFundsConfig(true) then fundReplyNotice(ctx, "Account transfers are switched off or unavailable. Nothing was proposed or moved."); return false end
    local b, free = A.StnFundsRead(h.s), fundFree()
    if not b or free == nil or tostring(b.mgr) ~= turn.mgr then fundReplyNotice(ctx, "The current account could not be confirmed. Nothing was proposed or moved."); return false end
    local current = A.StnFundsMenu(b, turn.order, free, A.STN, A.StnFundsWaiting(h, turn.order, b.now))[1]
    if not current or picked.kind ~= current.kind or picked.amount < current.lo or picked.amount > current.hi then
        fundReplyNotice(ctx, "Available funds or limits changed while the proposal was being written. Ask for fresh terms; nothing moved."); return false
    end
    return send("aic_stn_ask", { s = h.s, k = picked.kind, a = picked.amount, e = b.E, t = b.now,
        origin = turn.order.origin == "current" and 1 or 2, req = turn.order.amount or picked.amount })
end
function A.StnFundsSheet(p)
    local r = fundOf(p)
    if not r then return nil end
    local name = r.name .. " (" .. r.s .. ")"
    local now = fundNow()
    if isLimitKind(r.k) then
        if now and now >= r.exp then return { tx = r.s .. "/" .. tostring(r.n), who = name,
            clauses = { { n = "01", text = "This trade-limit proposal has expired. Ask for fresh terms before confirming." } }, diff = {} } end
        local wname = r.wname or wareLabel(r.w)
        local text = r.k == "C" and ("On confirmation, restore automatic manager trade limits for " .. wname .. " at " .. name .. ".")
            or (r.k == "B" and ("On confirmation, set the " .. wname .. " buy limit at " .. name .. " to " .. units(r.amount) .. " units.")
                or ("On confirmation, keep a " .. wname .. " reserve floor of " .. units(r.amount) .. " units at " .. name .. " (selling only stock above it)."))
        local clauses = {
            { n = "01", text = text, note = "Proposed only. No station limit changes before your confirmation." },
            { n = "02", text = "The incumbent manager, ware trade switch and storage allocation are checked again before applying.",
              note = "Wares switched off on the station overview are never enabled, and prices stay untouched." },
        }
        if r.requested > r.amount then
            clauses[#clauses + 1] = { n = "03", text = "You requested " .. units(r.requested) .. " units; the proposed limit is capped at " .. units(r.amount) .. " units." }
        end
        local targetVal = r.k == "C" and "Automatic manager control"
            or ((r.k == "B" and "Buy up to " or "Keep reserve ") .. units(r.amount) .. " units")
        return { tx = r.s .. "/" .. tostring(r.n), who = name, clauses = clauses,
            diff = { { label = wname, value = targetVal, tone = "plain" },
                     { label = "Credits moved", value = "0 Cr", tone = "plain" } } }
    end
    if now and now >= r.exp then return { tx = r.s .. "/" .. tostring(r.n), who = name,
        clauses = { { n = "01", text = "This proposal has expired. Ask for fresh terms before confirming an account transfer." } }, diff = {} } end
    local text = r.k == "F" and ("On confirmation, transfer " .. credits(r.amount) .. " from your account to " .. name .. ".")
        or ("On confirmation, return " .. credits(r.amount) .. " of surplus from " .. name .. " to your account.")
    local clauses = { { n = "01", text = text, note = "Proposed only. Nothing moves before your confirmation." },
        { n = "02", text = "The current manager, account, operating requirement and your limits are checked again before transfer.",
          note = "Changed circumstances may prevent this transfer; its amount will not be silently increased." } }
    if r.k == "F" then
        clauses[#clauses + 1] = { n = "03", text = "A set account maximum is raised only if necessary to retain this allocation; an unset maximum and the minimum stay as they are." }
    else clauses[#clauses + 1] = { n = "03", text = "Operating funds stay in the station account. Its budget limits are unchanged." } end
    if r.requested > r.amount then clauses[#clauses + 1] = { n = "04", text = "You requested " .. credits(r.requested) .. "; the proposed amount is reduced to " .. credits(r.amount) .. "." } end
    return { tx = r.s .. "/" .. tostring(r.n), who = name, clauses = clauses,
        diff = { { label = "Your account", value = (r.k == "F" and "- " or "+ ") .. credits(r.amount), tone = r.k == "F" and "bad" or "good" },
                 { label = "Station account", value = (r.k == "F" and "+ " or "- ") .. credits(r.amount), tone = "plain" } } }
end
function A.StnFundsPending(p)
    local r = fundOf(p)
    if not r then return nil end
    if isLimitKind(r.k) then
        local wname = r.wname or wareLabel(r.w)
        local desc = r.k == "C" and ("Restore automatic manager limits for " .. wname)
            or ((r.k == "B" and ("Buy limit " .. units(r.amount) .. " units for ") or ("Reserve floor " .. units(r.amount) .. " units for ")) .. wname)
        local rows = {
            { label = "Station", value = r.name .. " (" .. r.s .. ")" },
            { label = "Trade limit", value = desc },
            { label = "Credits", value = "0 Cr (trade-switches and prices untouched)" },
            { label = "Status", value = "Awaiting your confirmation; no limits changed" },
        }
        local now = fundNow()
        if now and now >= r.exp then rows[4].value = "Expired; ask for fresh terms" end
        if r.requested > r.amount then rows[#rows + 1] = { label = "Reduced from", value = units(r.requested) .. " units" } end
        return { kind = "STATION TRADE LIMIT", tx = r.s .. "/" .. tostring(r.n), rows = rows }
    end
    local rows = { { label = "Station", value = r.name .. " (" .. r.s .. ")" },
        { label = "Transfer", value = credits(r.amount) .. (r.k == "F" and " from your account to the station" or " from station surplus to your account") },
        { label = "Operating requirement", value = credits(r.E) .. " when proposed; checked again on confirmation" },
        { label = "Status", value = "Awaiting your confirmation; nothing moved" } }
    local now = fundNow()
    if now and now >= r.exp then rows[4].value = "Expired; ask for fresh terms" end
    if r.requested > r.amount then rows[#rows + 1] = { label = "Reduced from", value = credits(r.requested) } end
    return { kind = r.k == "F" and "STATION ALLOCATION" or "SURPLUS RETURN", tx = r.s .. "/" .. tostring(r.n), rows = rows }
end
function A.StnApprove(p)
    local r = fundOf(p)
    local menu = rawget(_G, "X4_Terminal_Menu")
    local h = menu and fundHere(menu.currentContext)
    if not r or not h or h.s ~= r.s or h.seed ~= r.seed then return false, "That proposal belongs to another station or manager. Nothing moved." end
    if r.n <= (A._stnFundClosed[r.s] or 0) then return false, "That proposal is already closed. Nothing moved." end
    if A._stnFundAwait and A._stnFundAwait.s == r.s and A._stnFundAwait.n == r.n and A._stnFundAwait.seed == r.seed then
        return false, "Confirmation was already sent; awaiting the account result. No new transfer was requested."
    end
    if isLimitKind(r.k) then
        if A.STN.LIMITS ~= 1 or not A.StnFundsConfig(true) then return false, "Station trade-limit orders are switched off or unavailable. Nothing moved." end
        local b, wares = A.StnFundsRead(r.s), A.StnLimitWares(r.s)
        if not b or not wares or not wares[r.w] then return false, "The current station ware limits could not be read. Nothing moved." end
        if b.now >= r.exp then return false, "That proposal has expired. Nothing moved." end
        local ok = send("aic_stn_act", { s = r.s, n = r.n, e = b.E, t = b.now })
        if ok then A._stnFundAwait = { s = r.s, n = r.n, seed = r.seed } end
        return ok, ok and "Confirmation sent; awaiting the station trade-limit result." or "The confirmation could not be sent. Nothing moved."
    end
    if A.STN.FUNDS ~= 1 or not A.StnFundsConfig(true) then return false, "Account transfers are switched off or unavailable. Nothing moved." end
    local b = A.StnFundsRead(r.s)
    if not b or fundFree() == nil then return false, "The current account or protected funds could not be read. Nothing moved." end
    if b.now >= r.exp then return false, "That proposal has expired. Nothing moved." end
    local ok = send("aic_stn_act", { s = r.s, n = r.n, e = b.E, t = b.now })
    if ok then A._stnFundAwait = { s = r.s, n = r.n, seed = r.seed } end
    return ok, ok and "Confirmation sent; awaiting the account result." or "The confirmation could not be sent. Nothing moved."
end
local function fundArm(r)
    local function refuse(reason, message)
        log("AIC STN ASK " .. r.s .. "/" .. tostring(r.n) .. " not armed: " .. reason)
        return false, message or "The station proposal is unavailable. Nothing moved."
    end
    local now = fundNow()
    if not now then return refuse("game time unavailable") end
    if now >= r.exp then return refuse("proposal expired", "That proposal has expired. Ask for fresh terms. Nothing moved.") end
    if r.n <= (A._stnFundClosed[r.s] or 0) then return refuse("proposal already closed") end
    if A._tuneLoaded ~= true then return refuse("settings not loaded", "Account settings are still being read. Nothing moved.") end
    if isLimitKind(r.k) then
        if A.STN.LIMITS ~= 1 then return refuse("trade limits switched off", "Station trade-limit orders are switched off. Nothing moved.") end
    else
        if A.STN.FUNDS ~= 1 then return refuse("funds switched off", "Account transfers are switched off. Nothing moved.") end
    end
    local menu = rawget(_G, "X4_Terminal_Menu")
    local h, why
    if menu then h, why = fundHere(menu.currentContext) end
    if not h then return refuse(why or "no current menu") end
    if h.s ~= r.s then return refuse("station does not match saved proposal") end
    if h.seed ~= r.seed then return refuse("manager does not match saved proposal") end
    if A._stnFundAwait and A._stnFundAwait.s == r.s and A._stnFundAwait.n == r.n then
        return refuse("confirmation already sent", "Confirmation was already sent; awaiting the account result. No new transfer was requested.")
    end
    if menu._pendingAction and menu._pendingAction.control == "aic_stn_act" and menu._pendingAction.s == r.s and menu._pendingAction.n == r.n then return true end
    if menu._pendingAction and menu._pendingAction.control ~= "aic_stn_act" then
        local message = "The station proposal is recorded. Finish the proposal already on the table before returning to these terms. Nothing moved."
        fundNotice(message)
        return refuse("another proposal owns confirmation", message)
    end
    menu._pendingAction = { control = "aic_stn_act", s = r.s, n = r.n, dc = "aic_stn_decline" }
    menu._payArmed = nil
    if isLimitKind(r.k) then
        local wname = r.wname or wareLabel(r.w)
        local what = r.k == "C" and ("restoring automatic trade limits for " .. wname)
            or ((r.k == "B" and (wname .. " buy limit of ") or (wname .. " reserve floor of ")) .. units(r.amount) .. " units")
        fundNotice("Proposed " .. what .. " at " .. r.name .. ". Review the terms, then confirm or decline. Nothing moved.")
    else
        fundNotice("Proposed " .. credits(r.amount) .. (r.k == "F" and " to " or " from surplus at ") .. r.name .. ". Review the terms, then confirm or decline. Nothing moved.")
    end
    return true
end
function A.StnFundsOnAsked(param)
    local r = A.StnFundsTerms(param)
    if not r then log("AIC STN ASK unreadable saved terms; no confirmation offered"); return false end
    local previous = A._stnFundOffers[r.s]
    if previous and previous.n > r.n then log("AIC STN ASK older proposal ignored; no replacement shown"); return false end
    if previous and previous.n == r.n and (previous.k ~= r.k or previous.w ~= r.w or previous.amount ~= r.amount or previous.E ~= r.E
        or previous.exp ~= r.exp or previous.requested ~= r.requested or previous.seed ~= r.seed) then
        log("AIC STN ASK same identity carried changed terms; no replacement shown"); return false
    end
    A._stnFundOffers[r.s] = r
    local armed = fundArm(r)
    return armed
end
-- CODEX native327: closed explicit acknowledgements reuse the saved second press.
-- Questions/conditions remain character dialogue; the model never executes money.
function A.StnFundsConfirmLine(line, ctx)
    if type(line) ~= "string" or line:find("[\r\n]") then return false end
    local low = line:lower():match("^%s*(.-)%s*$"):gsub("[.!]+$", "")
    local yes = { ["yes"] = true, ["yes, approved"] = true, ["approved"] = true, ["i approve"] = true,
                  ["confirm"] = true, ["confirmed"] = true, ["yes, confirm"] = true }
    if not yes[low] then return false end
    local menu = rawget(_G, "X4_Terminal_Menu")
    local h = fundHere(ctx)
    local current = menu and fundHere(menu.currentContext)
    if not h or not current or h.s ~= current.s or h.seed ~= current.seed then return false end
    local r, p = A._stnFundOffers[h.s], menu._pendingAction
    if not r or r.seed ~= h.seed or (p and p.control ~= "aic_stn_act") then return false end
    local await = A._stnFundAwait
    if await and await.s == r.s and await.n == r.n and await.seed == r.seed then
        return true, "[Confirmation was already sent; awaiting the account result. No new transfer was requested.]"
    end
    if not p then
        local ok, why = fundArm(r)
        return true, "[" .. (ok and "Review the saved station terms, then confirm or decline. Nothing moved." or why) .. "]"
    end
    local ok, why = A.StnApprove(p)
    if menu._pendingAction == p then menu._pendingAction = nil; menu._payArmed = nil end
    return true, "[" .. why .. "]"
end
function A.StnLimitExec(param)
    local wire = tostring(param or "")
    local q = {}
    for k, v in wire:gmatch("([%w_]+)=([^|]*)") do if q[k] == nil then q[k] = v end end
    local s, n, k, w, a = tostring(q.s or ""), fundNumber(q.n), tostring(q.k or ""), tostring(q.w or ""), A.StnUnits(q.a)
    if not s:match("^%u%u%u%-%d%d%d$") or not n or n < 1 or n % 1 ~= 0 or not isLimitKind(k) or not w:match("^[%w_]+$") or a == nil then
        return false
    end
    local function finish(ok, why, buy, sell, bo, so)
        log("AIC STN LIMIT s=" .. s .. " n=" .. tostring(n) .. " k=" .. k .. " w=" .. w .. " a=" .. tostring(a)
            .. " ok=" .. (ok and 1 or 0) .. " buy=" .. tostring(buy) .. " sell=" .. tostring(sell) .. " " .. tostring(why))
        return send("aic_stn_limit_done", {
            s = s, n = n, ok = ok and 1 or 0,
            buy = buy or -1, sell = sell or -1,
            bo = bo and 1 or 0, so = so and 1 or 0,
            why = tostring(why or ""),
        })
    end
    if A._tuneLoaded ~= true or A.STN.LIMITS ~= 1 then
        return finish(false, "Station trade-limit orders are switched off.")
    end
    local id = A.StnIdOf(s)
    local b, wares = A.StnFundsRead(s), A.StnLimitWares(s)
    local info = wares and wares[w] or nil
    if not (id and C and b and info and info.handled) then
        return finish(false, "The station ware limits could not be read.")
    end
    if k == "B" then
        if info.buyable ~= true then return finish(false, "Buying is switched off for that ware on the station overview.", info.buy, info.sell, info.bo, info.so) end
        if info.plimit < 1 or a < 1 or a > info.plimit then return finish(false, "The proposed buy limit exceeds the station's current storage allocation.", info.buy, info.sell, info.bo, info.so) end
        local okCall = pcall(function() C.SetContainerBuyLimitOverride(id, w, a) end)
        if not okCall then return finish(false, "The engine rejected the buy-limit update.", info.buy, info.sell, info.bo, info.so) end
    elseif k == "K" then
        if info.sellable ~= true then return finish(false, "Selling is switched off for that ware on the station overview.", info.buy, info.sell, info.bo, info.so) end
        if info.plimit < 1 or a < 0 or a > info.plimit then return finish(false, "The proposed reserve floor exceeds the station's current storage allocation.", info.buy, info.sell, info.bo, info.so) end
        local okCall = pcall(function() C.SetContainerSellLimitOverride(id, w, a) end)
        if not okCall then return finish(false, "The engine rejected the reserve-floor update.", info.buy, info.sell, info.bo, info.so) end
    elseif k == "C" then
        if not info.bo and not info.so then return finish(false, "That ware is already under automatic manager trade limits.", info.buy, info.sell, info.bo, info.so) end
        local okCall = pcall(function()
            if info.bo then C.ClearContainerBuyLimitOverride(id, w) end
            if info.so then C.ClearContainerSellLimitOverride(id, w) end
        end)
        if not okCall then return finish(false, "The engine rejected clearing the manual trade limits.", info.buy, info.sell, info.bo, info.so) end
    end
    local okRead, buy, sell, bo, so = pcall(function()
        return fundNumber(C.GetContainerBuyLimit(id, w)), fundNumber(C.GetContainerSellLimit(id, w)),
               C.HasContainerBuyLimitOverride(id, w) == true, C.HasContainerSellLimitOverride(id, w) == true
    end)
    if not okRead or buy == nil or sell == nil then
        return finish(false, "The updated station ware limits could not be verified.")
    end
    buy, sell = math.floor(buy), math.floor(sell)
    local applied = (k == "B" and bo and buy == a) or (k == "K" and so and sell == a) or (k == "C" and not bo and not so)
    if not applied then
        return finish(false, "The station limits read back from the engine did not match the approved terms.", buy, sell, bo, so)
    end
    return finish(true, "", buy, sell, bo, so)
end
function A.StnFundsOnDone(param)
    local wire = tostring(param or "")
    local at = wire:find("|t=", 1, true)
    if not at then return end
    local q = {}
    for k, v in wire:sub(1, at - 1):gmatch("([%w_]+)=([^|]*)") do if q[k] == nil then q[k] = v end end
    if q.state ~= "DONE" and q.state ~= "CHANGED" and q.state ~= "REFUSED" and q.state ~= "DECLINED" then return end
    local n = fundNumber(q.n)
    if not n or n % 1 ~= 0 or not tostring(q.s or ""):match("^%u%u%u%-%d%d%d$") then return end
    if n > 0 and q.seed and q.seed ~= "" then
        local seen, key = A._stnFundDoneSeen, tostring(q.s) .. "|" .. tostring(n) .. "|" .. q.state
        if seen.map[key] then return end
        seen.map[key] = true; seen.keys[#seen.keys + 1] = key
        if #seen.keys > 32 then seen.map[table.remove(seen.keys, 1)] = nil end
        A._stnFundClosed[q.s] = math.max(A._stnFundClosed[q.s] or 0, n)
    end
    local text = wire:sub(at + 3)
    local r = A._stnFundOffers[q.s]
    if r and r.n == n then A._stnFundOffers[q.s] = nil end
    local menu = rawget(_G, "X4_Terminal_Menu")
    local h = menu and fundHere(menu.currentContext)
    local await = A._stnFundAwait
    local ours = await and await.s == q.s and await.n == n
    if ours then A._stnFundAwait = nil end
    if menu and menu._pendingAction and menu._pendingAction.control == "aic_stn_act" and menu._pendingAction.s == q.s and menu._pendingAction.n == n then menu._pendingAction = nil end
    if h and h.s == q.s and (h.seed == q.seed or (q.seed == "" and ours)) then
        fundNotice(text)
        if q.seed ~= "" then send("aic_stn_ctx", {}) end -- fresh saved outcomes, not another model decision
    end
    if q.seed and q.seed ~= "" and A.WithCard then
        local tag = text:find("trade%-limit") and "[Station trade-limit receipt] " or "[Station account receipt] "
        A.WithCard("npc" .. q.seed:gsub("%-", "m"), function(card)
            if A.AddCardFact then A.AddCardFact(card, tag .. text, "game_observed", 9, "receipt") end
        end)
    end
end

-- one review. The model decides; one targeted re-ask. Outcomes:
--   report   -> MD delivers it in range (aic_stn_report: the keys, the report stamps, the writer's seed)
--   nothing  -> he judged it not worth the commander's time: the situation counts as seen
--   held     -> two unusable answers: NOTHING is marked seen; MD counts the try and lets the situation rest after 3 (aic_stn_held)
--   down     -> the backend never answered (queue full, transport): nothing at all - the next tick looks again
-- Every look is stamped in MD's hourly bucket when it starts (aic_stn_review): it is a model call (row 4). One review at a time;
-- an answer that arrives after a newer review started is dropped.
function A.StnReview(due, b, now)
    local st = due.st
    if not A.SendDirect then log("AIC STN HELD " .. st.s .. ": no conversation service") return end
    local ticket=A.LlmAllow and A.LlmAllow("economy",{what=st.s,max_tokens=num(A.STN.MAX_TOKENS)}) or {}
    if ticket.held then
        if A.HealthNote then A.HealthNote("economic","station","budget held") end
        log("AIC STN HELD "..st.s.." - nothing is marked seen; next scan will retry");return
    end
    local sys = A.StnReviewPrompt(st, b, due)
    local keys = keysOf(st.probs)
    local hold = st.hold or keys
    local gap = (tonumber(A.STN.COOL_H) or 6) * 3600
    A._stnGen = num(A._stnGen) + 1
    local gen = A._stnGen
    local function settle(kind, text, why)
        if not (A._stnBusy and A._stnBusy.g == gen) then
            log("AIC STN REVIEW " .. st.s .. " a late answer is dropped (" .. tostring(why or kind) .. "): a newer review is out")
            return
        end
        A._stnBusy = nil
        local k = A.StnSeenNext(st.seen, hold, keys)
        local dg = due.digest and 1 or 0
        if kind == "report" then
            local hi = 0
            for _, p in ipairs(due.fresh) do if p.hi then hi = 1 end end
            send("aic_stn_report", { s = st.s, t = text, hi = hi, k = k, dg = dg, w = tostring(st.seed or ""),
                                     r = A.StnRepNext(st.rep, keysOf(due.fresh), now, gap) })
            log("AIC STN REVIEW " .. st.s .. " report sent to MD (" .. #text .. " chars, urgent=" .. hi .. (due.digest and ", digest" or "") .. "): " .. text:sub(1, 200))
        elseif kind == "nothing" then
            send("aic_stn_seen", { s = st.s, k = k, dg = dg, rv = 1 })
            log("AIC STN REVIEW " .. st.s .. " nothing sent: he judged it not worth the commander's time")
        elseif kind == "held" then
            send("aic_stn_held", { s = st.s, k = k, dg = dg })
            log("AIC STN HELD " .. st.s .. ": " .. tostring(why) .. " - nothing is marked seen (MD lets it rest after 3 tries)")
        else
            log("AIC STN REVIEW " .. st.s .. " no answer from the backend (" .. tostring(why) .. ") - nothing marked; the next tick looks again")
        end
    end
    local opts = { bg = true, max_tokens = num(A.STN.MAX_TOKENS), response_format = { type = "json_object" }, cat = "economy",ticket=ticket }
    local function ask(msgs, n)
        A.SendDirect(msgs, opts, function(ok, raw, _, err)
            -- #906 S1 refused (nobody thought) = "down": nothing marked seen or held, the next tick looks again
            if A.LlmHeld and A.LlmHeld(err) then return settle("down", nil, tostring(err)) end
            if not ok then return settle("down", nil, tostring(err or raw or "no answer")) end
            if tostring(raw or ""):gsub("%s", "") == "" then
                log("AIC STN REVIEW " .. st.s .. " empty reply (attempt " .. n .. ")")
                if n < 2 then return ask({ { role = "system", content = sys }, { role = "user", content = "Your answer was empty. Reply now with ONLY the JSON object." } }, n + 1) end
                return settle("held", nil, "no usable answer after the re-ask (empty)")
            end
            local d, why = A.StnParse(raw, {})
            if not d then
                log("AIC STN REVIEW " .. st.s .. " unusable (attempt " .. n .. "): " .. tostring(why) .. " raw=" .. tostring(raw):gsub("%s+", " "):sub(1, 200))
                if n < 2 then
                    return ask({ { role = "system", content = sys }, { role = "assistant", content = tostring(raw):sub(1, 800) },
                                 { role = "user", content = "That cannot be sent: " .. tostring(why) .. ". Write the report again as a plain"
                                     .. " fact about the station - account, funds, short, buy, sell. Reply with ONLY the JSON object." } }, n + 1)
                end
                return settle("held", nil, tostring(why) .. " after the re-ask")
            end
            if d.dropped then log("AIC STN REVIEW " .. st.s .. " proposal dropped: " .. d.dropped) end
            log("AIC STN REVIEW " .. st.s .. " choice=" .. d.choice .. " think=" .. d.think:sub(1, 120))
            if d.report == "" then settle("nothing") else settle("report", d.report) end
        end)
    end
    A._stnBusy = { s = st.s, t = rnow(), g = gen }
    send("aic_stn_review", { s = st.s })   -- MD stamps the hourly bucket: this look is a model call
    log("AIC STN REVIEW -> " .. tostring(st.mgr) .. " (" .. st.s .. ") " .. (due.digest and "digest" or (#due.fresh .. " new: " .. table.concat(keysOf(due.fresh), ",")))
        .. " band=" .. A.StnBand(st.sk) .. " prompt=" .. #sys .. " chars")
    ask({ { role = "system", content = sys } }, 1)
end

-- the tick (MD Stn_books_tick, every 600 s, at most STATIONS stations - MD rotates the rest): read each one's account, wares and
-- modules, update the novelty keys, review ONE
function A.StnOnTick(param)
    local w = A.StnTickParse(param)
    if (tonumber(A.STN.REPORTS) or 1) <= 0 then log("AIC STN TICK " .. #w.stations .. " station(s): reports are OFF") return end
    if A.STN.BOOKS == false then log("AIC STN TICK " .. #w.stations .. " station(s): Managers know the books is OFF - no reports from the books") return end
    if A._stnBusy and rnow() - num(A._stnBusy.t) < (tonumber(A.STN.BUSY_S) or 1800) then log("AIC STN TICK a review is still out (" .. A._stnBusy.s .. ")") return end
    A._stnBusy = nil
    local nprob, books, cand = 0, {}, {}
    for i, st in ipairs(w.stations) do
        if i > num(A.STN.STATIONS) then break end
        st.probs = {}
        if not govReviews(st) then
            local id = A.StnIdOf(st.s)
            local raw = id and A.StnRead(id, { tx = false })
            if raw then
                local b = A.StnCompute(raw, A.StnBand(st.sk))
                st.probs = A.StnProblems(b)
                st.hold = A.StnHoldKeys(b)
                nprob = nprob + #st.probs
                local nk = A.StnSeenNext(st.seen, st.hold, {})
                if nk ~= st.seen then send("aic_stn_seen", { s = st.s, k = nk }); st.seen = nk end   -- cleared (past the margin) leave
                books[st.s] = id
                cand[#cand + 1] = st   -- only a station whose books were read this tick can be reviewed
            end
        end
    end
    local due, why = A.StnDue(cand, w.bucket, A.STN, w.now)
    log("AIC STN TICK " .. #w.stations .. " station(s), " .. nprob .. " problem(s), " .. w.bucket .. " look(s) this hour -> "
        .. (due and ("review " .. due.st.s) or "none") .. ((why and why ~= "") and (" (" .. why .. ")") or ""))
    if not due then return end
    local raw = A.StnRead(books[due.st.s])   -- the full books (with the log) for the one review
    if not raw then log("AIC STN HELD " .. due.st.s .. ": the books could not be read") return end
    local b = A.StnCompute(raw, A.StnBand(due.st.sk))
    due.st.name, due.st.mgr = b.name, (b.mgr ~= "") and b.mgr or "the manager"
    A.StnReview(due, b, w.now)
end

-- the governor's review gains ONE books line (design 14: no second review, no second voice)
function A.StnGovBooksLine(gid)
    if A.STN.BOOKS == false then return "" end
    local ok, line = pcall(function()
        local id = A.StnIdOf(gid)
        local raw = id and A.StnRead(id)
        if not raw then return "" end
        local b = A.StnCompute(raw, 2)
        local p = A.StnProblems(b)
        return "\nYOUR STATION'S BOOKS (its own records): account " .. credits(b.money) .. ((b.prod > 0) and (" (production needs " .. credits(b.prod) .. ")") or "")
            .. "; last 6 h net " .. signed(b.cur.net) .. "; " .. ((#p > 0) and p[1].text or "nothing short or filling up") .. "."
    end)
    return (ok and type(line) == "string") and line or ""
end

-- ---------------------------------------------------------------- S1 PROBES (zero UI; "sim stn p1..p5"; strip after they pass)
local function pick(idc)
    idc = tostring(idc or ""):upper()
    if idc == "" and type(A._stnHere) == "table" then idc = A._stnHere.s end
    if idc == "" and C then
        pcall(function()
            local n = C.GetNumAllFactionStations("player")
            if n > 0 then
                local buf = ffi.new("UniverseID[?]", n)
                n = C.GetAllFactionStations(buf, n, "player")
                if n > 0 then idc = ffi.string(C.GetObjectIDCode(ConvertStringTo64Bit(tostring(buf[0])))) end
            end
        end)
    end
    return idc
end
function A.StnProbeP1(idc)
    local id = A.StnIdOf(idc)
    if not id then log("AIC STN P1 " .. tostring(idc) .. ": not one of your stations") return end
    local raw, why = A.StnRead(id)
    if not raw then log("AIC STN P1 " .. idc .. ": unreadable " .. tostring(why)) return end
    local okc, cons = pcall(function() return IsComponentConstruction and IsComponentConstruction(id) end)
    local okop, oper = pcall(function() return C.IsComponentOperational(id) end)
    log("AIC STN P1 " .. idc .. " id=" .. tostring(id) .. " name=" .. tostring(raw.name) .. " money=" .. tostring(raw.money) .. " productionmoney=" .. tostring(raw.prod)
        .. " supply(ct)=" .. tostring(raw.supplyC) .. " tradeware(ct)=" .. tostring(raw.tradeC) .. " construction=" .. tostring(okc and cons) .. " operational=" .. tostring(okop and oper)
        .. " waitingmodules=" .. raw.waiting .. " (unnamed input " .. raw.stallN .. ") storagewait=" .. raw.storewait .. " manager=" .. tostring(raw.mgrName))
    -- the log over the last hour, by event type - orders split by whether they carry a ware and which side the station is on -
    -- against the balance change the money log shows (settles: delta or balance; double counting; trader-run sales)
    local by, sum = {}, 0
    for _, e in ipairs(raw.tx) do
        if num(raw.now) - num(e.t) <= 3600 then
            local k = e.ty .. ((e.ty:find("orderqueue", 1, true) and e.ware ~= "") and "+ware" or "") .. ((e.side ~= "") and ("/" .. e.side) or "")
                .. ((e.tty ~= "") and ("[" .. e.tty .. "]") or "")
            by[k] = by[k] or { n = 0, c = 0 }
            by[k].n, by[k].c = by[k].n + 1, by[k].c + num(e.c)
            sum = sum + num(e.c)
        end
    end
    local parts = {}
    for ty, x in pairs(by) do parts[#parts + 1] = ty .. " " .. x.n .. "/" .. credits(x.c / 100) end
    table.sort(parts)
    local bal = "n/a"
    pcall(function()
        local buf = ffi.new("MoneyLogEntry[?]", 200)
        local n = C.GetMoneyLog(buf, 200, id, math.max(0, raw.now - 3600), raw.now)
        if n >= 2 then bal = credits((tonumber(buf[n - 1].money) - tonumber(buf[0].money)) / 100) .. " over " .. n .. " points" end
    end)
    log("AIC STN P1 " .. idc .. " last 1 h by type: " .. ((#parts > 0) and table.concat(parts, ", ") or "nothing") .. " | sum of entries " .. credits(sum / 100)
        .. " | balance change (money log) " .. bal)
    local b = A.StnCompute(raw, 3)
    log("AIC STN P1 " .. idc .. " 6 h (StnCompute): sales " .. credits(b.cur.sales) .. " purchases " .. credits(b.cur.purchases) .. " traders-no-ware " .. credits(b.cur.escrow)
        .. " net " .. credits(b.cur.net) .. " other(excluded) " .. credits(b.cur.other) .. " | E " .. credits(b.E) .. " | prev net " .. credits(b.prev.net))
    local n = 0
    for w, x in pairs(raw.wares) do
        n = n + 1
        if n > 16 then break end
        local f = {}
        pcall(function()
            f.cap = GetWareCapacity and GetWareCapacity(id, w)
            f.buy, f.sell = C.GetContainerBuyLimit(id, w), C.GetContainerSellLimit(id, w)
            f.bo, f.so = C.HasContainerBuyLimitOverride(id, w), C.HasContainerSellLimitOverride(id, w)
            f.ib, f.is = C.GetContainerWareIsBuyable(id, w), C.GetContainerWareIsSellable(id, w)
            f.pb, f.ps = GetContainerWarePrice(id, w, true), GetContainerWarePrice(id, w, false)           -- P4: read only
            f.pob, f.pos = HasContainerWarePriceOverride(id, w, true), HasContainerWarePriceOverride(id, w, false)
            f.rcAll, f.rpAll = C.GetContainerWareConsumption(id, w, true), C.GetContainerWareProduction(id, w, true)   -- ignorestate=true (P1)
        end)
        log("AIC STN P1 " .. idc .. " ware=" .. w .. " stock=" .. x.stock .. " prod/h=" .. x.rp .. " cons/h=" .. x.rc .. " workforce/h=" .. x.rw
            .. " [ignorestate prod/h=" .. tostring(f.rpAll) .. " cons/h=" .. tostring(f.rcAll) .. "]" .. (x.stalled and " STALLED" or "") .. (x.storefull and " STOREFULL" or "")
            .. " plimit=" .. x.plimit .. " capacity=" .. tostring(f.cap) .. " buylimit=" .. tostring(f.buy) .. (f.bo and "(override)" or "")
            .. " selllimit=" .. tostring(f.sell) .. (f.so and "(override)" or "") .. " buyable=" .. tostring(f.ib) .. " sellable=" .. tostring(f.is)
            .. " res=" .. tostring(x.isres) .. " prod=" .. tostring(x.isprod) .. " trade=" .. tostring(x.istrade)
            .. " | P4 price buy=" .. tostring(f.pb) .. (f.pob and "(override)" or "") .. " sell=" .. tostring(f.ps) .. (f.pos and "(override)" or ""))
    end
    pcall(function()
        local mgr = GetComponentData(id, "tradenpc")
        local m64 = mgr and ConvertIDTo64Bit(mgr)
        log("AIC STN P1 " .. idc .. " manager skill (FFI GetEntityCombinedSkill manager)=" .. tostring(m64 and C.GetEntityCombinedSkill(m64, nil, "manager")))
    end)
    for _, p in ipairs(A.StnProblems(b)) do log("AIC STN P1 " .. idc .. " problem " .. p.key .. ": " .. p.text) end
    log("AIC STN P1 " .. idc .. " holding (not yet cleared past the margin): " .. table.concat(A.StnHoldKeys(b), ","))
end
function A.StnProbeP3(idc, ware, mode, amount)
    local id = A.StnIdOf(idc)
    if not (id and ware and ware ~= "") then log("AIC STN P3 needs a station of yours and a ware") return end
    local function readback(tag)
        local okr, s = pcall(function()
            return "buy=" .. C.GetContainerBuyLimit(id, ware) .. (C.HasContainerBuyLimitOverride(id, ware) and "(override)" or "") .. " sell=" .. C.GetContainerSellLimit(id, ware)
                .. (C.HasContainerSellLimitOverride(id, ware) and "(override)" or "") .. " buyable=" .. tostring(C.GetContainerWareIsBuyable(id, ware))
                .. " plimit=" .. tostring(GetWareProductionLimit(id, ware)) .. " stock=" .. tostring((GetComponentData(id, "cargo") or {})[ware] or 0)
        end)
        log("AIC STN P3 " .. idc .. " " .. ware .. " " .. tag .. ": " .. tostring(okr and s or ("unreadable " .. tostring(s))))
    end
    readback("before")
    if mode == "set" then
        local okp, plim = pcall(GetWareProductionLimit, id, ware)
        local a = math.floor(num(amount))
        if a <= 0 then a = math.floor(num(okp and plim) / 2) end
        local oks, e = pcall(function() C.SetContainerBuyLimitOverride(id, ware, a) end)
        log("AIC STN P3 " .. idc .. " " .. ware .. " set buy-limit override " .. a .. ": " .. (oks and "ok" or tostring(e)))
    elseif mode == "clear" then
        local oks, e = pcall(function() C.ClearContainerBuyLimitOverride(id, ware) end)
        log("AIC STN P3 " .. idc .. " " .. ware .. " cleared: " .. (oks and "ok" or tostring(e)))
    end
    readback("after")
    send("aic_stn_probe", { p = "p3o", s = idc, w = ware })   -- MD reads the station's buy offer for the ware (find_buy_offer)
end
-- P2's measurement: vanilla's budget sweep is a transfer_money from the station to the player (notifications.xml
-- PlayerOwnedMoneyUpdated), written in the station's transaction log as "transfer". The money OUT of the station by transfer since
-- the probe is the sweep - a purchase in the same 120 s is a trade, never counted (the balance fall could not tell them apart).
-- The saved MD probe owns its start; never reconstruct an interval from a UI cache after reload.
-- pure: { {ty, c (cents)} } -> credits OUT of the station by transfer (the sweep), credits IN by transfer (the probe's own 10,000)
function A.StnSweepSum(entries)
    local out, din = 0, 0
    for _, e in ipairs(entries or {}) do
        if e.ty == "transfer" then
            local c = num(e.c) / 100
            if c < 0 then out = out - c else din = din + c end
        end
    end
    return out, din
end
function A.StnP2Sweep(idc, began)
    local id = A.StnIdOf(idc)
    local sw, din = -1, 0
    local t0 = tonumber(began)
    if id and C and t0 and t0 == t0 and t0 >= 0 and t0 < math.huge then
        pcall(function()
            local now = C.GetCurrentGameTime()
            if t0 > now then return end   -- unknown interval: no query, no attributed sweep
            local n = C.GetNumTransactionLog(id, t0, now)
            local list = {}
            if n > 0 then
                local buf = ffi.new("TransactionLogEntry[?]", n)
                n = C.GetTransactionLog(buf, n, id, t0, now)
                for i = 0, n - 1 do list[#list + 1] = { ty = ffi.string(buf[i].eventtype), c = tonumber(buf[i].money) } end
            end
            sw, din = A.StnSweepSum(list)
        end)
    end
    sw = (sw >= 0) and math.floor(sw + 0.5) or -1
    log("AIC STN P2 sweep " .. tostring(idc) .. ": transfers in " .. credits(din) .. ", out " .. ((sw >= 0) and credits(sw) or "unreadable")
        .. " since the probe (bounced=" .. ((sw > 0) and 1 or 0) .. ")")
    send("aic_stn_probe", { p = "p2s", s = idc, sw = sw })
    return sw
end
-- "sim stn <p1|p2|p3|p4|p5> [IDCODE] ..." -> the line the chat shows
function A.StnProbeCmd(arg)
    local a = {}
    for x in tostring(arg or ""):gmatch("%S+") do a[#a + 1] = x end
    local p = a[2] or ""
    local idc = pick(a[3])
    if idc == "" then return "[sim stn: you own no station]" end
    if p == "p1" or p == "p4" then
        A.StnProbeP1(idc)
        send("aic_stn_probe", { p = "p1", s = idc })
        return "[sim stn: reading the books of " .. idc .. " (P1 reads, P4 prices) - debuglog AIC STN P1]"
    elseif p == "p2" then
        local m = a[4] or "read"
        if m ~= "read" and m ~= "rule" and m ~= "bounce" and m ~= "rule120" and m ~= "bounce120" then return "[sim stn p2 <IDCODE> read|rule|bounce|rule120|bounce120]" end
        send("aic_stn_probe", { p = "p2", s = idc, m = m })
        return "[sim stn: budget probe '" .. m .. "' on " .. idc .. (m ~= "read" and ((m == "rule120" or m == "bounce120") and " - up to 120,000 Cr roundtrip on an empty operational account only; result in 120 s" or " - 10,000 Cr moves to its account and back (ledger rows), result in 120 s") or "") .. " - debuglog AIC STN P2]"
    elseif p == "p3" then
        local ware, m = a[4], a[5] or "read"
        if not ware then return "[sim stn p3 <IDCODE> <ware id> read|set [amount]|clear]" end
        A.StnProbeP3(idc, ware, m, a[6])
        return "[sim stn: buy limit of " .. ware .. " at " .. idc .. " (" .. m .. ") - check the station's logistics overview; debuglog AIC STN P3]"
    elseif p == "p5" then
        local m = a[4] or "check"
        send("aic_stn_probe", { p = "p5", s = idc, m = (m == "arm") and "arm" or "check" })
        return "[sim stn: manager identity " .. ((m == "arm") and "armed" or "checked") .. " at " .. idc .. " - debuglog AIC STN P5]"
    end
    return "[sim stn p1|p2|p3|p4|p5 <IDCODE> ... - the station-manager probes (P4 rides P1)]"
end

-- #83 / SPEC-905 F5: push SETTINGS e_stnBooks ("Managers know the books") mirror to MD Store.$booksOn on transition.
-- Holds initial ON=1 push until _tuneLoaded == true so a saved MD OFF ($booksOn=0) is never overwritten before TuneHydrate lands.
function A.StnPushBooksMode(force)
    if not AddUITriggeredEvent then return false end
    local booksOn = (A.STN.BOOKS ~= false) and 1 or 0
    if not force and A._stnBooksMode == booksOn then return false end
    if not force and A._stnBooksMode == nil and A._tuneLoaded ~= true and booksOn == 1 then return false end
    A._stnBooksMode = booksOn
    local ok, err = pcall(AddUITriggeredEvent, "ai_influence", (booksOn == 0) and "aic_stn_books_0" or "aic_stn_books_1")
    if not ok then log("send aic_stn_books_mode failed: " .. tostring(err)) end
    return ok
end

-- ---------------------------------------------------------------- MD -> Lua
if RegisterEvent then
    -- a channel opened: to one of YOUR managers, MD names his station (Stn_ctx); anyone else clears the station at hand
    RegisterEvent("AIChat.open", function(_, p)
        local s = tostring(p or "")
        local function f(k) return s:match("|" .. k .. "=([^|]*)") or s:match("^" .. k .. "=([^|]*)") or "" end
        A._stnHere = nil
        A._stnFundGeneration = A._stnFundGeneration + 1
        A._stnFundOffers = {}
        A._stnFundClosed, A._stnFundDoneSeen = {}, { keys = {}, map = {} }
        A._stnFundAwait = nil
        local fm = rawget(_G, "X4_Terminal_Menu")
        if fm and fm._pendingAction and fm._pendingAction.control == "aic_stn_act" then fm._pendingAction = nil end
        if f("npc_role") == "manager" and f("real_facid") == "player" and (A.STN.BOOKS ~= false or A.STN.FUNDS == 1) then
            A.StnFundsConfig(true)
            send("aic_stn_ctx", {})
        elseif f("npc_role") == "manager" and f("real_facid") == "player" and A.STN.LIMITS == 1 then
            A.StnFundsConfig(true)
            send("aic_stn_ctx", {})
        end
    end)
    RegisterEvent("AIChat.stnctx", function(_, p)
        A._stnHere = A.StnHereParse(p)
        if A._stnHere then log("AIC STN CTX your station at hand: " .. A._stnHere.s .. " (" .. A._stnHere.name .. "), manager " .. A._stnHere.mgr
            .. " skill " .. tostring(A._stnHere.sk) .. (A._stnHere.gov and ", governor" or "")) end
    end)
    RegisterEvent("AIChat.stn_tick", function(_, p) local ok, e = pcall(A.StnOnTick, p); if not ok then A._stnBusy = nil; log("stn_tick failed: " .. tostring(e)) end end)
    -- MD delivered a report: it goes on his card (governor pattern) - only what really reached the commander. Through WithCard
    -- (#272): a report that lands while his comm-link is open must not race the conversation's own load-store of the same card.
    RegisterEvent("AIChat.stn_reported", function(_, p)
        local s = tostring(p or "")
        local seed = s:match("|seed=([^|]*)") or ""
        local text = s:match("|t=(.*)$") or ""
        if seed == "" or text == "" then return end
        local tok = "npc" .. seed:gsub("%-", "m")
        local fact = ("I reported to the commander: " .. text):sub(1, 300)
        if A.WithCard then
            A.WithCard(tok, function(card) if A.AddCardFact then A.AddCardFact(card, fact, "npc_claim", 7, "report") end end)
        else
            log("AIC STN card: no WithCard - the report is not remembered on " .. tok)
        end
    end)
    RegisterEvent("AIChat.stn_asked", function(_, p) local ok, e = pcall(A.StnFundsOnAsked, p); if not ok then log("saved ask failed: " .. tostring(e)) end end)
    RegisterEvent("AIChat.stn_limit_exec", function(_, p) local ok, e = pcall(A.StnLimitExec, p); if not ok then log("trade-limit exec failed: " .. tostring(e)) end end)
    RegisterEvent("AIChat.stn_done", function(_, p) local ok, e = pcall(A.StnFundsOnDone, p); if not ok then log("account receipt failed: " .. tostring(e)) end end)
    -- P2 (test lane): 120 s after the probe MD asks for the sweep reading
    RegisterEvent("AIChat.stn_p2w", function(_, p) local wire = tostring(p or ""); pcall(A.StnP2Sweep, wire:match("^s=([^|]*)") or "", wire:match("|t=([^|]*)")) end)
    RegisterEvent("AIChat.poll", function() pcall(A.StnPushBooksMode, false) end)
    RegisterEvent("AIChat.mod_reset", function() A._stnBooksMode = nil end)
end
log("aic_business.lua loaded")
