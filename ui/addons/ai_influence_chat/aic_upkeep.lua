-- #899: native repair quote primitives and the player hull-request controller.
-- Requests and paid yard service share the existing explicit approval owner.
-- Developer inspection is gated by SETTINGS > OTHER > INTERFACE > Test commands.
-- Its read-only probe never moves a ship, money or equipment.
AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][UPK] " .. tostring(m)) end end
local function realnow() return (GetCurRealTime and tonumber(GetCurRealTime())) or 0 end
local function number(v)
    v = tonumber(v)
    if v and v == v and v ~= math.huge and v ~= -math.huge then return v end
end
local function code(v) return tostring(v or ""):match("^%u%u%u%-%d%d%d$") end
local okffi, ffi = pcall(require, "ffi")
local C = okffi and ffi.C or nil
local function decl(s) if okffi then pcall(ffi.cdef, s) end end
decl("typedef uint64_t UniverseID;")
decl("uint32_t GetNumAllFactionShips(const char* factionid);")
decl("uint32_t GetAllFactionShips(UniverseID* result, uint32_t resultlen, const char* factionid);")
decl("uint32_t GetNumAllFactionStations(const char* factionid);")
decl("uint32_t GetAllFactionStations(UniverseID* result, uint32_t resultlen, const char* factionid);")
decl("const char* GetObjectIDCode(UniverseID objectid);")
decl("uint32_t GetNumSubComponents(UniverseID objectid);")
decl("uint32_t GetDamagedSubComponents(UniverseID* result, uint32_t resultlen, UniverseID objectid);")
decl("int64_t GetRepairPrice(UniverseID componenttorepairid, UniverseID containerid);")

-- Current-session resolver for an EXACT code MD has already observed. Enumerating
-- IDs does not grant knowledge of other stations, return candidates or cache them.
function A.UpkeepIdOf(idc, faction, kind)
    if not (C and code(idc)) or not tostring(faction or ""):match("^[%l_]+$") then return nil end
    if kind ~= "station" and (kind ~= "ship" or faction ~= "player") then return nil end
    local ok, result = pcall(function()
        local stations = kind == "station"
        local n = tonumber(stations and C.GetNumAllFactionStations(faction) or C.GetNumAllFactionShips(faction))
        if not n or n < 1 or n > 10000 then return nil end
        local buf = ffi.new("UniverseID[?]", n)
        local got = tonumber(stations and C.GetAllFactionStations(buf, n, faction) or C.GetAllFactionShips(buf, n, faction))
        if not got or got > n or got < 0 then return nil end
        for i = 0, got - 1 do
            if ffi.string(C.GetObjectIDCode(buf[i])) == idc then return ConvertStringTo64Bit(tostring(buf[i])) end
        end
    end)
    return ok and result or nil
end

local function nativeApi()
    if not C then return nil end
    return {
        hull = function(s) return GetComponentData(s, "hullpercent") end,
        components = function(s)
            local n = tonumber(C.GetNumSubComponents(s))
            if not n or n < 0 or n > 2048 then error("component list unavailable") end
            if n == 0 then return {} end
            local buf = ffi.new("UniverseID[?]", n)
            local got = tonumber(C.GetDamagedSubComponents(buf, n, s))
            if not got or got < 0 or got > n then error("damaged-component list unavailable") end
            local out = {}
            for i = 0, got - 1 do out[#out + 1] = ConvertStringTo64Bit(tostring(buf[i])) end
            return out
        end,
        price = function(component, yard) return tonumber(C.GetRepairPrice(component, yard)) end,
        discounts = function(yard) return GetComponentData(yard, "repairdiscounts") end,
    }
end

-- Same components and discount formula as vanilla menu_ship_configuration.
-- Native GetRepairPrice returns CREDITS (Raven/PMU745 menu: 89503 == 89,503Cr).
-- Preserve raw credits/factor and fractional result; no payment or
-- approval rounding policy is silently chosen by this read-only prerequisite.
function A.UpkeepQuote(ship, yard, api)
    api = api or nativeApi()
    if not (ship and yard and api) then return nil, "quote API unavailable" end
    local ok, result = pcall(function()
        local hull = number(api.hull(ship))
        if not hull or hull < 0 or hull > 100 then error("hull unavailable") end
        local comps = api.components(ship)
        local discounts = api.discounts(yard)
        if type(comps) ~= "table" or type(discounts) ~= "table" then error("repair details unavailable") end
        local factor = 1
        for _, d in ipairs(discounts) do
            local amount = type(d) == "table" and number(d.amount)
            if not amount or amount < 0 or amount > 100 then error("discount unavailable") end
            factor = factor - amount / 100
        end
        if factor < 0 or factor > 1 then error("invalid discount total") end
        local seen, rows, raw = {}, {}, 0
        local function add(id)
            local key = tostring(id)
            if seen[key] then return end
            local p = number(api.price(id, yard))
            if not p or p < 0 or p > 9007199254740991 then error("component price unavailable") end
            seen[key] = true
            rows[#rows + 1] = { component = key, rawCr = p }
            raw = raw + p
            if raw > 9007199254740991 then error("quote exceeds exact range") end
        end
        for _, id in ipairs(comps) do add(id) end
        if hull < 100 then add(ship) end
        return { hull = hull, components = rows, rawCr = raw, factor = factor,
                 priceCr = raw * factor, healthy = #rows == 0 }
    end)
    if not ok then return nil, tostring(result) end
    return result
end

local function parse(param)
    local q = {}
    for k, v in tostring(param or ""):gmatch("([%w_]+)=([^|]*)") do q[k] = v end
    return q
end
function A.UpkeepProbeCmd(arg)
    if A.DEV_COMMANDS == false then return "[Test commands are off - SETTINGS > OTHER > Test commands.]" end
    local id = tostring(arg or ""):upper():match("^UPKEEP INSPECT (%u%u%u%-%d%d%d)$")
    if not id then return "[sim upkeep inspect SHIP-ID: read its damage and known capable yards; no orders or payments.]" end
    local p = A._upkeepProbe
    if p and realnow() - p.t <= 90 then return "[A repair inspection is already pending.]" end
    if not AddUITriggeredEvent then return "[Repair inspection unavailable.]" end
    A._upkeepProbeSeq = (A._upkeepProbeSeq or 0) + 1
    local req = "upq_" .. string.format("%.0f", realnow() * 1000) .. "_" .. A._upkeepProbeSeq
    A._upkeepProbe = { req = req, id = id, t = realnow(), rows = {} }
    AddUITriggeredEvent("ai_influence", "upkeep_probe", { id = id, req = req })
    return "[Reading repair quotes for " .. id .. "; no orders or payments. See AIC UPK PROBE in the debuglog.]"
end
function A.UpkeepProbeReply(param)
    local q, p = parse(param), A._upkeepProbe
    if A.DEV_COMMANDS == false or not p or q.r ~= p.req or q.sid ~= p.id or realnow() - p.t > 90 then return false end
    if not code(q.yid) or not tostring(q.fac or ""):match("^[%l_]+$") then return false end
    if #p.rows >= 5 then return false end
    for _, r in ipairs(p.rows) do if r.yid == q.yid then return false end end
    local ship, yard = A.UpkeepIdOf(q.sid, "player", "ship"), A.UpkeepIdOf(q.yid, q.fac, "station")
    local quote, why = A.UpkeepQuote(ship, yard)
    if not quote then log("AIC UPK PROBE unavailable sid=" .. q.sid .. " yid=" .. q.yid .. " cause=" .. tostring(why)) return false end
    quote.sid, quote.yid, quote.owner = q.sid, q.yid, q.fac
    quote.mdCr, quote.yardAccount, quote.factionAccount = number(q.md), number(q.ya), number(q.fa)
    p.rows[#p.rows + 1] = quote
    log("AIC UPK PROBE QUOTE sid=" .. q.sid .. " yid=" .. q.yid .. " owner=" .. q.fac
        .. " hull=" .. quote.hull .. " raw_cr=" .. quote.rawCr .. " discount_factor=" .. quote.factor
        .. " price_cr=" .. string.format("%.6f", quote.priceCr) .. " md_cr=" .. tostring(quote.mdCr)
        .. " components=" .. #quote.components .. " yard_account=" .. tostring(quote.yardAccount) .. " faction_account=" .. tostring(quote.factionAccount))
    return true
end
if RegisterEvent then
    RegisterEvent("AIChat.upkeep_quote", function(_, param) A.UpkeepProbeReply(param) end)
    RegisterEvent("AIChat.upkeep_probe_done", function(_, param)
        local q, p = parse(param), A._upkeepProbe
        if p and q.r == p.req then
            A._upkeepLast = p
            A._upkeepProbe = nil
            log("AIC UPK PROBE DONE sid=" .. p.id .. " status=" .. tostring(q.status) .. " quotes=" .. #p.rows .. " (read only)")
        end
    end)
end
log("aic_upkeep.lua quote primitives loaded")

-- #899 player hull requests. MD owns observations, component refs and execution;
-- this owner admits a bounded docket, preserves player decisions and requests words.
A.UPKEEP_CFG = { requests=true, who=2, scan=2, hull=60, cool=2, stand=24,
    reach=3, write=true, perHour=4, notify=2, digest=1, tol=15, ammo=25 }
A._upkeep = A._upkeep or { records={}, cool={}, history={}, hours={}, blocked={}, ready=false }
local S = A._upkeep
local TOKEN = 'aic_upkeep'
local WORDS_TOKEN = 'aic_upkeep_words'
local LIVE = { OPEN=true, APPROVED=true, HELD=true, YOURS=true, UNDER_WAY=true, AT_YARD=true, PAID=true }
local CLOSED = { DONE=true, FAILED=true, CANCELLED=true, REFUNDED=true, LAPSED=true, VOID=true,
    WITHDRAWN=true, REFUSED=true, EXPIRED=true, LOST=true }
local function gs() return (GetCurTime and number(GetCurTime())) or 0 end
local function clean(s,n) return (tostring(s or ''):gsub('[^\032-\126]',' '):gsub('[|~^]','/'):gsub('%s+',' '):gsub('^%s+',''):gsub('%s+$','')):sub(1,n or 200) end
local function send(k,q)
    if not AddUITriggeredEvent then return false end
    return pcall(AddUITriggeredEvent,'ai_influence',k,q)
end
local function refresh()
    local hub=rawget(_G,'AIC_Hub_Menu')
    if hub and hub.active and hub.tab=='POWER' and A.AcctState and A.AcctState().view=='REQUESTS' and hub.refresh then pcall(hub.refresh) end
end
function A.UpkeepState() return S end
local function roster(sid)
    for _,o in ipairs(A._corpsOfficers or {}) do if o.id==sid then return o end end
end
function A.UpkeepOfficerHeld(o)
    if type(o)~='table' then return true end
    if A.PersonnelStatus and A.PersonnelStatus(o.token)=='missing' then return true end
    local acts=A._personnel and A._personnel.acts
    for _,x in pairs(type(acts)=='table' and acts or {}) do
        if type(x)=='table' and x.tok==o.token and (x.state=='hearing' or x.state=='heard') then return true end
    end
    return o.state=='relieved' or o.state=='missing'
end
function A.UpkeepEligible(o,who)
    if type(o)~='table' or not code(o.id) or not o.token or o.purpose~='fight' or A.UpkeepOfficerHeld(o) then return false end
    local cls=tostring(o.cls or ''):upper()
    local capital=cls=='SHIP_L' or cls=='SHIP_XL' or cls=='L' or cls=='XL'
    local commanded=number(o.subs) and number(o.subs)>0
    if not capital and o.vcmd and o.vcmd~='' then return false end
    return capital or (who~=1 and commanded) or who==3
end
function A.UpkeepForShip(sid)
    for _,r in pairs(S.records) do if r.sid==sid and LIVE[r.st] then return r end end
end
local function detail(r)
    local o=roster(r.sid)
    if o then
        r.sn=clean(o.ship,70); r.sec=clean(o.sector,70);r.cls=clean(o.cls,30)
        local rank=A.CorpsRankOf and A.CorpsRankOf(o,A._rankRegistry)
        r.off={tok=o.token,seed=o.seed,n=clean(o.name,60),r=A.CorpsTitle and A.CorpsTitle(rank) or 'Officer'}
        r.cmd=tonumber(o.subs) or 0
    end
    return o
end
-- Arrays keep the self-owned card below its byte limit. Names/persona are rebuilt
-- from the live corps roster, not persisted as a second personnel database.
local FIELDS={'id','v','sid','st','hull','eng','band','claim','kindW','sc','dl',
    'need','asked','yardP','yardFac','f','x','ck','ceil','floor','br','dip','pid','nApproved',
    'paidAmt','done','wrote','alone','notified','wordDone','mdRev','atReview','refundAmt','lines','stockDone'}
local function packLines(lines)
    if type(lines)~='table' then return '' end
    local out={}
    for i=1,4 do
        local line=lines[i] or {}
        out[i]={line.need and 1 or 0,line.ask and 1 or 0,number(line.qty) or 0,number(line.count) or -1,number(line.cap) or -1}
    end
    return out
end
local function unpackLines(rows)
    if type(rows)~='table' then return nil end
    local lines={}
    for i=1,4 do
        local row=rows[i]
        if type(row)~='table' or (row[1]~=0 and row[1]~=1) or (row[2]~=0 and row[2]~=1)
            or not number(row[3]) or row[3]<0 or row[3]>10000 or row[3]~=math.floor(row[3]) then return nil end
        local qty=row[3]
        lines[i]={k=({'hull','m','c','d'})[i],need=row[1]==1,ask=row[1]==1 and row[2]==1,
            qty=qty,count=number(row[4]),cap=number(row[5]),label=i==1 and 'Hull repair to100% at a capable yard'
                or ('Refill '..qty..' '..({'','missiles','countermeasures','deployables'})[i]..' from the known loadout')}
    end
    return lines
end
function A.UpkeepSave()
    if not (S.ready and A.NewCard and A.StoreCard) then return false end
    local c=A.NewCard();c.v=1;c.u={};c.hr=S.hours;c.cd={};c.dg=S.digestAt or 0
    local words=A.NewCard();words.v=1;words.h=S.history;words.w={}
    local ids={};for id,r in pairs(S.records) do if LIVE[r.st] then ids[#ids+1]=id end end
    table.sort(ids)
    for i,id in ipairs(ids) do
        if i>20 then log('ERROR docket exceeds20; refusing to truncate active approvals') return false end
        local row={};for n,k in ipairs(FIELDS) do local v=S.records[id][k];if k=='lines' then v=packLines(v) end;row[n]=v==nil and '' or v end
        c.u[#c.u+1]=row
        local r=S.records[id]
        words.w[#words.w+1]={id,r.v,clean(r.why,200),clean(r.serviceWhy,160)}
    end
    local cds={};for sid,v in pairs(S.cool) do if type(v)=='table' and number(v.t) and v.t>gs() then cds[#cds+1]={sid,v.t,v.refused==true} end end
    table.sort(cds,function(a,b)return a[2]>b[2] end)
    for i=1,math.min(#cds,64) do c.cd[i]=cds[i] end
    A.StoreCard(WORDS_TOKEN,words);A.StoreCard(TOKEN,c);return true
end
function A.UpkeepHydrate()
    if S.loading or S.ready or not A.LoadCard then return end
    S.loading=true
    local got=0;local words={}
    local function arrived()
        got=got+1;if got<2 then return end
        for _,w in ipairs(type(words.w)=='table' and words.w or {}) do
            if type(w)=='table' then
                local r=S.records[tostring(w[1] or '')]
                if r and r.v==w[2] then r.why=clean(w[3],200);r.serviceWhy=clean(w[4],160) end
            end
        end
        for _,r in pairs(S.records) do
            if r.kindW=='REQUEST' and (not r.why or r.why=='') then r.kindW='STATUS';r.sc='unread';r.wordDone=true;r.wrote=false end
        end
        S.history={}
        for _,h in ipairs(type(words.h)=='table' and words.h or {}) do
            if type(h)=='table' and number(h.t) then S.history[#S.history+1]={t=h.t,id=clean(h.id,16),s=clean(h.s,180)} end
            if #S.history>=10 then break end
        end
        S.ready=true;S.loading=nil
        log('docket restored; awaiting MD resync');refresh()
    end
    A.LoadCard(TOKEN,function(c)
        c=type(c)=='table' and c or {};local seen={}
        for _,row in ipairs(type(c.u)=='table' and c.u or {}) do
            if #seen>=20 then break end
            if type(row)=='table' then
                local r={};for n,k in ipairs(FIELDS) do if row[n]~='' then r[k]=row[n] end end
                if r.lines then r.lines=unpackLines(r.lines) end
                if tostring(r.id or ''):match('^R%d+$') and code(r.sid) and LIVE[r.st]
                    and number(r.v) and r.v>=1 and r.v==math.floor(r.v) and not seen[r.sid]
                    and number(r.hull) and r.hull>=0 and r.hull<=100 and number(r.f) and number(r.x) then
                    S.records[r.id]=r;seen[r.sid]=true;seen[#seen+1]=r.id
                else log('ERROR unreadable saved request; MD resync required, no inferred approval') end
            end
        end
        S.hours={};for _,t in ipairs(type(c.hr)=='table' and c.hr or {}) do if number(t) and #S.hours<12 then S.hours[#S.hours+1]=t end end
        S.cool={};for _,cd in ipairs(type(c.cd)=='table' and c.cd or {}) do
            if type(cd)=='table' and code(cd[1]) and number(cd[2]) then S.cool[cd[1]]={t=cd[2],refused=cd[3]==true} end
        end
        S.digestAt=number(c.dg) or gs();arrived()
    end)
    A.LoadCard(WORDS_TOKEN,function(c) words=type(c)=='table' and c or {};arrived() end)
end
local function history(r,text)
    table.insert(S.history,1,{t=gs(),id=r.id,s=clean(text,180)})
    while #S.history>10 do table.remove(S.history) end
end
local function note(r,text,urgent)
    send('comms_incoming',{title='FLEET SERVICE - '..tostring(r.sn or r.sid),body=clean(text,500),sender='Fleet Service',priority=urgent and 'high' or 'normal',cmdid='',quiet=false})
end
function A.UpkeepClose(r,state,why,announce)
    if not r or not CLOSED[state] then return false end
    local o=detail(r);r.st=state;r.serviceWhy=clean(why,160)
    if A._upkHold and r.sid then A._upkHold[r.sid]=nil end
    history(r,(r.sn or r.sid)..': '..state..' - '..r.serviceWhy)
    S.cool[r.sid]={t=gs()+A.UPKEEP_CFG.cool*3600*(state=='REFUSED' and 2 or 1),refused=state=='REFUSED'}
    if announce then note(r,r.serviceWhy,state=='LOST' or state=='VOID') end
    send('upkeep_drop',{rid=r.id,cause=state,done=1})
    S.records[r.id]=nil;S.dirtyDigest=true;A.UpkeepSave();refresh()
    -- The ship's actual outcome is grounded in the conversation block below.
    -- A compact final record also survives removal from the live docket.
    S.last=S.last or {};S.last[r.sid]={id=r.id,st=state,why=r.serviceWhy,hull=r.done or r.hull,t=gs()}
    if o and A.WithCard and A.AddCardFact then
        A.WithCard(o.token,function(card)
            local result=clean(r.serviceWhy,140):gsub('Paid [^;]+; returned [^.]+%. ','')
            A.AddCardFact(card,'Fleet service '..r.id..' for '..clean(o.ship,50)..': '..state..'. '..result,'game_observed',2,'fleet_service')
        end)
    end
    return true
end
function A.UpkeepReject(r,why)
    if not r or not S.ready or r.st~='OPEN' or r.dl~=true then return false end
    return A.UpkeepClose(r,'REFUSED',why or 'The Commander refused the yard repair.',false)
end
-- Reproducible hull/trend gate; the observations and times come from MD.
function A.UpkeepHullNeed(q,threshold)
    local h,t,prior,pt=number(q.hull),number(q.t),number(q.prior),number(q.pt)
    threshold=number(threshold)
    if not h or h<0 or h>100 or not t or t<0 or (threshold~=40 and threshold~=60 and threshold~=80) then return false,'unread' end
    if h>=threshold then return false,'above' end
    if h<30 or (h<50 and (q.front=='1' or q.fight=='1')) then return true,'critical' end
    if not prior or prior<0 or prior>100 or not pt or pt<0 or prior>=threshold or t-pt<600 then return false,'trend' end
    local eng=number(q.eng)
    if eng and eng>=threshold and h>prior then return false,'engineer' end
    return true,'needed'
end
function A.UpkeepAtFront(sm,at)
    if A.FRONTS_ON==false or not A.FrontQualifies or type(sm)~='string' or sm=='' then return false end
    local window=A.FrontsWindowH and A.FrontsWindowH() or 24
    for _,f in ipairs((A._fronts and A._fronts.list) or {}) do
        if type(f)=='table' and f.sm==sm and number(f.lt) and at>=f.lt and at-f.lt<=window*3600 and A.FrontQualifies(f) then return true end
    end
    return false
end
-- Four stable menu numbers; old saved hull records retain number1 only.
-- MD owns counts, capacities, remembered types and the actual target loadout.
function A.UpkeepLines(q,old)
    local needed,band=A.UpkeepHullNeed(q,A.UPKEEP_CFG.hull)
    local lines={{k='hull',label='Hull repair to100% at a capable yard',need=needed,ask=needed,qty=0}}
    local threshold=number(A.UPKEEP_CFG.ammo) or 25
    for i,p in ipairs({'m','c','d'}) do
        local count,cap=number(q[p..'n']),number(q[p..'c'])
        local known=q[p..'k']=='1';local prior=p~='d' or q.dp=='1'
        local limit=p=='d' and 25 or threshold
        local haveOld=old and old[i+1] and old[i+1].need
        local low=threshold>0 and known and prior and count and cap and cap>0 and count>=0 and count<=cap
            and count*100<cap*(limit+(haveOld and 15 or 0)) or false
        local qty=low and math.floor(cap-count) or 0
        local label=({'missiles','countermeasures','deployables'})[i]
        lines[i+1]={k=p,label='Refill '..qty..' '..label..' from the known loadout',need=low,ask=low,qty=qty,count=count,cap=cap}
    end
    if old and old[1] and old[1].need and number(q.hull) and tonumber(q.hull)<A.UPKEEP_CFG.hull+10 then
        lines[1].need=true;lines[1].ask=true
    end
    local any=false;for _,line in ipairs(lines) do if line.need then any=true end end
    return lines,any,(needed and band or 'needed')
end
function A.UpkeepFileWire(r)
    local q={rid=r.id,v=r.v}
    for i,k in ipairs({'h','m','c','d'}) do
        local line=r.lines and r.lines[i]
        q[k]=(line and line.need and line.ask) and 1 or (not r.lines and i==1 and 1 or 0)
    end
    return q
end
function A.UpkeepLineText(r)
    if not r.lines then return 'Hull repair to100%' end
    local out={};for _,line in ipairs(r.lines) do if line.need and line.ask then out[#out+1]=line.label end end
    return table.concat(out,'; ')
end
function A.UpkeepNeed(param)
    local q=parse(param)
    if not S.ready or A._tuneLoaded~=true then return false end
    local id=tostring(q.rid or '')
    if not id:match('^R%d+$') or not code(q.sid) then return false end
    if A.UPKEEP_CFG.requests==false then send('upkeep_drop',{rid=id,cause='requests-off'});return false end
    local o=roster(q.sid)
    if not o then return false end -- an unhydrated roster cannot reject a persisted MD request
    if q.seed and q.seed~='' and tostring(o.seed)~=q.seed then return false end
    if not A.UpkeepEligible(o,A.UPKEEP_CFG.who) then send('upkeep_drop',{rid=id,cause='not-eligible'});return false end
    local old=A.UpkeepForShip(q.sid)
    if old and old.id~=id then send('upkeep_drop',{rid=id,cause='already-'..old.id});return false end
    if A.UpkeepAtFront(q.sm,number(q.t) or gs()) then q.front='1' end
    local lines,needed,band=A.UpkeepLines(q,old and (old.lines or {{need=true,ask=true}}))
    if old then
        if old.st~='OPEN' then send('upkeep_file',A.UpkeepFileWire(old));return true end
        if not needed then return A.UpkeepClose(old,'WITHDRAWN','Her hull and known stores are above your withdrawal lines.',false) end
        local changed=false
        for i,line in ipairs(lines) do
            local prior=old.lines and old.lines[i]
            if not prior or prior.need~=line.need or prior.qty~=line.qty then changed=true end
            if prior and old.wordDone then line.ask=prior.ask and line.need or false end
        end
        local h,e=number(q.hull),number(q.eng)
        if changed or (h and (h~=old.hull or e~=old.eng)) then
            old.v=old.v+1;old.hull=h or old.hull;old.eng=e or old.eng;old.lines=lines;old.band=band
            -- A changed need cannot inherit a price/armed confirmation for other goods.
            old.yardP=nil;old.need=0;old.asked=0
            send('upkeep_file',A.UpkeepFileWire(old));A.UpkeepSave();refresh()
        end
        detail(old);return true
    end
    if not needed then send('upkeep_drop',{rid=id,cause=band});return false end
    local cd=S.cool[q.sid]
    if cd and cd.t>gs() then send('upkeep_drop',{rid=id,cause='cooldown'});return false end
    local n,evict=0,nil
    for _,r in pairs(S.records) do
        if LIVE[r.st] then
            n=n+1
            if r.st=='OPEN' and (r.band=='routine' or (band=='critical' and r.band=='needed'))
                and (not evict or r.f<evict.f) then evict=r end
        end
    end
    if n>=20 then
        if evict then A.UpkeepClose(evict,'EXPIRED','An older request gave way to an urgent need.',false)
        else S.blocked[q.sid]=true;send('upkeep_drop',{rid=id,cause='docket-full'});refresh();return false end
    end
    S.blocked[q.sid]=nil
    local r={id=id,v=1,sid=q.sid,st='OPEN',hull=number(q.hull),eng=number(q.eng),band=band,lines=lines,
        kindW='STATUS',sc=A.UPKEEP_CFG.write==false and 'off' or 'pending',wrote=false,dl=false,
        need=0,asked=0,f=number(q.t),x=number(q.t)+A.UPKEEP_CFG.stand*3600,ck='UPK:'..id..':'..q.t,nApproved=0}
    detail(r);S.records[id]=r
    A.UpkeepSave();send('upkeep_file',A.UpkeepFileWire(r))
    send('comms_incoming',{title='STATUS - '..(r.sn or r.sid),body='Fleet service requested for '..(r.sn or r.sid)..' ('..id..'). POWER, REQUESTS.',
        sender=r.off and r.off.n or 'Fleet Service',priority=band=='critical' and 'high' or 'normal',cmdid=r.sid,ckey=r.ck,quiet=true,noReturn=true})
    log('AIC UPK req '..id..' pkg=NEED need=0 asked=0 band='..band..' wrote=0 (yard price pending)')
    refresh();return true
end
function A.FundsPlea(s)
    s=tostring(s or ''):lower()
    if not (s:find('%d[%d,%s%.]*cr%f[%A]') or s:find('credits',1,true)) then return false end
    for _,w in ipairs({'approve','fund','authoriz','sign off','release','allocate','the money'}) do if s:find(w,1,true) then return true end end
    return false
end
function A.UpkeepAskPrompt(r)
    local p='You are '..clean(r.off and r.off.n or 'the captain',60)..', commanding '..clean(r.sn or r.sid,65)..'.'
        ..' You serve the Commander. You never ask him to pay you. Nothing is paid to you; the Fleet pays a yard.'
        ..' You are putting in a request for repairs or supplies. YOUR SHIP: hull '..string.format('%.1f',r.hull)..'%.'
        ..(r.eng and (' Engineer may restore her towards '..math.floor(r.eng)..'% in time; this is a ceiling, not a promise.') or '')
        ..' Facts say: '..r.band..'. Under you: '..(tonumber(r.cmd) or 0)..' ships.'
    local conf=A.ConfBlockFor and A.ConfBlockFor(r.off and r.off.tok,r.hull,nil,r.cmd)
    if conf and conf~='' then p=p..' WHO YOU ARE: '..clean(conf,180) end
    p=p..'\nWHAT YOU MAY ASK FOR (only the Commander decides):'
    for i,line in ipairs(r.lines or {{need=true,label='Hull repair to100% at a capable yard'}}) do
        if line.need then p=p..'\n'..i..'. '..line.label end
    end
    return p..'\nAnswer ONLY JSON: {"ask":[one or more available numbers],"urgency":"critical|needed|routine","why":"1-2 sentences in your own voice"}.'
        ..' If you can manage, use {"ask":[],"urgency":"routine","why":"one sentence"}. Never write a quantity or price.'
end
local UPK_URG = { critical = true, needed = true, routine = true }
local UPK_URG_SYN = { urgent = "critical", emergency = "critical", high = "needed", necessary = "needed", normal = "routine", low = "routine" }
function A.UpkeepAskRead(reply,r)
    local obj=type(reply)=='table' and reply or (A.DecodeJsonLoose and A.DecodeJsonLoose(reply)) or (A.DecodeJsonObject and A.DecodeJsonObject(reply))
    if type(obj)~='table' or type(obj.ask)~='table' then return nil,'Give ask as an array containing1, or an empty array.' end
    local ask,unknown=false,false;local selected={}
    for k,v in pairs(obj.ask) do
        if type(k)~='number' or k<1 or k~=math.floor(k) then return nil,'Give ask as an array.' end
        local i=tonumber(v);local line=i and r.lines and r.lines[i]
        if (line and line.need) or (not r.lines and i==1) then ask=true;selected[i]=true else unknown=true end
    end
    if unknown then return nil,'Use only the available numbered needs. Answer the same JSON again.' end
    local why=type(obj.why)=='string' and clean(obj.why,200) or ''
    if A.MoneyClaim and A.MoneyClaim(why) then why=A.StripMoneyClaims and clean(A.StripMoneyClaims(why),200) or '' end
    if A.FundsPlea(why) then return nil,'Do not speak of payment or anything owed; say why the ship needs it.' end
    if why=='' then return nil,'Give your reason in why.' end
    local claim = A.NormalizeChoice and A.NormalizeChoice(obj.urgency, UPK_URG, UPK_URG_SYN) or tostring(obj.urgency or ''):lower()
    if claim~='critical' and claim~='needed' and claim~='routine' then claim=nil end
    return {ask=ask,selected=selected,why=why,claim=claim}
end
local function applyWords(r,d,version)
    if r.st~='OPEN' or r.v~=version or A.UPKEEP_CFG.requests==false or A.UPKEEP_CFG.write==false then return false end
    if not d.ask and r.band~='critical' then return A.UpkeepClose(r,'WITHDRAWN','Her captain says she can manage: '..d.why,false) end
    if r.lines then
        for i,line in ipairs(r.lines) do line.ask=line.need and ((d.selected and d.selected[i]) or (r.band=='critical' and i==1)) or false end
    end
    r.yardP=nil;r.need=0;r.asked=0
    r.v=r.v+1;r.why=d.why;r.claim=d.claim;r.kindW='REQUEST';r.wrote=true;r.wordDone=true;r.sc=nil
    A.UpkeepSave();send('upkeep_file',A.UpkeepFileWire(r));refresh();return true
end
function A.UpkeepWords()
    if A.UPKEEP_CFG.requests==false or A.UPKEEP_CFG.write==false or S.busy or not S.ready or not A.SendDirect or not A.LlmAllow then return false end
    local g=A._llmGov
    if not (g and g.ready and number(g.play)) then return false end
    local kept={};for _,t in ipairs(S.hours) do if g.play-t<3600 then kept[#kept+1]=t end end;S.hours=kept
    local retry=S.retry
    if retry and retry.parent then
        local parent=retry.parent
        local expired=realnow()-(tonumber(retry.at) or tonumber(parent.at) or realnow())>600
        if expired or (g.roots and g.roots[parent.id or '']~=parent) then retry.parent=nil end
    end
    if (not retry or not retry.parent) and #S.hours>=A.UPKEEP_CFG.perHour then return false end
    local r
    for _,x in pairs(S.records) do
        if x.st=='OPEN' and x.dl and not x.wordDone and x.sc~='unread' and detail(x) and not A.UpkeepOfficerHeld(roster(x.sid)) then
            if not r or (x.band=='critical' and r.band~='critical') or (x.band==r.band and x.f<r.f) then r=x end
        end
    end
    if retry then
        r=S.records[retry.id]
        if not r or r.st~='OPEN' or r.v~=retry.v then S.retry=nil;return false end
    end
    if not r then return false end
    local ticket=A.LlmAllow('governors',{what=r.sid,kind='change',site='req_write',max_tokens=400,ticket=retry and retry.parent})
    if not ticket or ticket.held then return false end
    local version=r.v;local sys=A.UpkeepAskPrompt(r);local voiceTok=r.off and r.off.tok
    S.busy={id=r.id,v=version,t=realnow()}
    local fresh=not (retry and retry.parent)
    if fresh then S.hours[#S.hours+1]=g.play end
    A.UpkeepSave()
    local function ask(t,n,msgs)
        A.SendDirect(msgs,{bg=true,max_tokens=400,cat="governors",ticket=t,response_format={type='json_object'}},function(ok,raw,_,err)
            if not S.busy or S.busy.id~=r.id or S.busy.v~=version then return end
            if A.LlmHeld and A.LlmHeld(err) then
                if fresh then table.remove(S.hours,#S.hours);fresh=false end
                S.busy=nil;A.UpkeepSave();return
            end
            if S.records[r.id]~=r or r.v~=version or r.st~='OPEN' or A.UPKEEP_CFG.write==false or A.UPKEEP_CFG.requests==false or not roster(r.sid) or roster(r.sid).token~=voiceTok then S.busy=nil;S.retry=nil;return end
            local d,why=A.UpkeepAskRead(ok and raw or nil,r)
            if not d and n==1 then
                local child=A.LlmAllow('governors',{what=r.sid,kind='change',site='req_write',max_tokens=400,ticket=t})
                if child and not child.held then
                    S.retry={id=r.id,v=version,parent=t,at=realnow(),raw=clean(raw,500),why=why}
                    return ask(child,2,{{role='system',content=sys},{role='assistant',content=clean(raw,500)},{role='user',content=why..' Answer the same JSON again.'}})
                end
                S.retry={id=r.id,v=version,parent=t,at=realnow(),raw=clean(raw,500),why=why};S.busy=nil;return
            end
            S.busy=nil;S.retry=nil
            if d then
                -- An upgrade must cross actual comms range; it does not send a
                -- second courier or move the ship merely to deliver her words.
                S.pendingWords=S.pendingWords or {};S.pendingWords[r.id]={d=d,v=version}
                send('upkeep_words_ready',{rid=r.id,v=version})
            else r.sc='unread';r.wordDone=true;log('AIC UPK UNREADABLE '..r.id..' '..tostring(why));A.UpkeepSave();refresh() end
        end)
    end
    if retry then ask(ticket,2,{{role='system',content=sys},{role='assistant',content=retry.raw},{role='user',content=retry.why..' Answer the same JSON again.'}})
    else ask(ticket,1,{{role='system',content=sys}}) end
    return true
end
-- Quote replies contain only MD-observed stable codes and an expiring nonce;
-- never accept a caller-supplied component ref or price as native evidence.
function A.UpkeepYard(param)
    local q=parse(param);local r=S.records[tostring(q.rid or '')]
    if not r or not S.ready or q.sid~=r.sid or not q.nonce or q.nonce=='' or not code(q.yid) or not tonumber(q.idx) then return false end
    local index=tonumber(q.idx);if index<1 or index>5 or index~=math.floor(index) then return false end
    local fac=tostring(q.fac or '');if not fac:match('^[%l_]+$') then return false end
    local ship,yard=A.UpkeepIdOf(r.sid,'player','ship'),A.UpkeepIdOf(q.yid,fac,'station')
    local h=r.lines and r.lines[1] and r.lines[1].ask or not r.lines
    local stock=number(q.stock) or 0
    if stock<0 or stock>90071992547409 then return false end
    local quote,why
    if h then quote,why=A.UpkeepQuote(ship,yard) else quote={priceCr=0,hull=r.hull} end
    if not quote then log('AIC UPK quote unavailable '..r.id..' '..tostring(why));return false end
    local seq=tonumber(q.nonce:match('_(%d+)$'))
    local prior=r._quoteNonce and tonumber(r._quoteNonce:match('_(%d+)$'))
    if seq and prior and seq<prior then return false end
    r._quotes=r._quotes or {};if r._quoteNonce~=q.nonce then r._quotes={};r._quoteNonce=q.nonce end
    local price=fac=='player' and 0 or math.floor((quote.priceCr+stock)*100+0.5)/100
    r._quotes[index]={idx=index,id=q.yid,fac=fac,price=price,hull=quote.hull,at=realnow()}
    send('upkeep_quote_return',{rid=r.id,nonce=q.nonce,idx=index,price=price,stage=q.stage})
    return true
end
function A.UpkeepQuoteDone(param)
    local q=parse(param);local r=S.records[tostring(q.rid or '')]
    if not r or r.sid~=q.sid or q.nonce~=r._quoteNonce then return false end
    if q.stage=='pick' or q.stage=='final' then return A.UpkeepExecutionQuoteDone and A.UpkeepExecutionQuoteDone(q,r) or false end
    if r.st~='OPEN' then return false end
    local best
    for _,x in pairs(r._quotes or {}) do
        if realnow()-x.at<=60 and (not best or (x.fac=='player' and best.fac~='player') or (x.fac==best.fac and x.price<best.price) or (best.fac~='player' and x.price<best.price)) then best=x end
    end
    if not best then return false end
    if r.asked~=best.price or r.yardP~=best.id then r.v=r.v+1 end
    r.need,r.asked,r.yardP,r.yardFac=best.price,best.price,best.id,best.fac
    A.UpkeepSave();send('upkeep_file',A.UpkeepFileWire(r));refresh();return true
end
function A.UpkeepPromptBlock(sid)
    local r=A.UpkeepForShip(sid)
    if not r then return '' end
    local states={OPEN='is with the Commander; he has not decided',APPROVED='is approved; nothing has been paid yet',
        HELD='is approved but waiting for word or a usable captain',YOURS='is waiting because the Commander is flying the ship',
        UNDER_WAY='is taking the ship to a yard; service is not done',AT_YARD='has reached a yard; service is not confirmed',PAID='has been paid; service completion is not confirmed'}
    return '\nYOUR REQUEST '..r.id..' for '..A.UpkeepLineText(r)..' '..(states[r.st] or 'is recorded')..'. Keep your current orders. Do not raise this unless asked. Explain your reasons if asked; never press for approval, name a sum or ask anyone to pay you.'
end
function A.UpkeepConfig()
    local c=A.UPKEEP_CFG
    local fp=table.concat({tostring(c.requests),c.who,c.scan,c.hull,c.ammo,c.cool,c.stand,c.reach,tostring(c.write),c.perHour,c.notify,c.digest,c.tol,A.PURSE and A.PURSE.floor or 1000000},'|')
    if S.cfg~=fp or not S.cfgAt or gs()-S.cfgAt>=60 then
        local ok=send('upkeep_cfg',{on=c.requests~=false and 1 or 0,who=c.who,scan=c.scan,hull=c.hull,ammo=c.ammo,reach=c.reach,stand=c.stand,floor=A.PURSE and A.PURSE.floor or 1000000})
        if ok then S.cfg=fp;S.cfgAt=gs() end
    end
end
function A.UpkeepTick()
    if not S.ready then A.UpkeepHydrate();return end
    if A._tuneLoaded~=true then return end
    A.UpkeepConfig()
    local at=gs()
    if not S.syncAt or at-S.syncAt>=30 then
        send('upkeep_sync',{});S.syncAt=at
        for _,r in pairs(S.records) do if A.UpkeepApprovalSend then A.UpkeepApprovalSend(r) end end
        if A.UPKEEP_CFG.requests~=false and A.UPKEEP_CFG.write~=false then
            for id,w in pairs(S.pendingWords or {}) do
                local r=S.records[id]
                if r and r.st=='OPEN' and r.v==w.v then send('upkeep_words_ready',{rid=id,v=w.v})
                else S.pendingWords[id]=nil end
            end
        end
    end
    if A.UPKEEP_CFG.requests==false then return end
    local intervals={1200,600,300};local caps={6,12,24};local mode=A.UPKEEP_CFG.scan
    if not S.scanAt or at-S.scanAt>=intervals[mode] then
        local list=A._corpsOfficers
        if type(list)=='table' and #list>0 then
            local present={};for _,o in ipairs(list) do present[o.id]=o end
            for sid in pairs(S.blocked) do
                local o=present[sid]
                if not o or not A.UpkeepEligible(o,A.UPKEEP_CFG.who) or (A.UPKEEP_CFG.ammo==0 and number(o.hull) and o.hull>=A.UPKEEP_CFG.hull) then S.blocked[sid]=nil end
            end
            local n=math.min(#list,caps[mode]);S.cursor=(S.cursor or 0)%#list
            for _=1,n do
                S.cursor=S.cursor%#list+1;local o=list[S.cursor]
                if A.UpkeepEligible(o,A.UPKEEP_CFG.who) then send('upkeep_inspect',{sid=o.id,tok=o.token}) end
            end
            S.scanAt=at
        end
    end
    local expired={}
    for _,r in pairs(S.records) do if r.st=='OPEN' and at>=r.x then expired[#expired+1]=r end end
    for _,r in ipairs(expired) do A.UpkeepClose(r,'EXPIRED','Her request expired without an approval.',true) end
    if S.busy and realnow()-S.busy.t>600 then S.busy=nil end
    A.UpkeepWords()
    if S.dirtyDigest and at-(S.digestAt or at)>=A.UPKEEP_CFG.digest*3600 then
        local n=0;for _,r in pairs(S.records) do if r.dl and r.st=='OPEN' then n=n+1 end end
        if n>0 then note({},n..' requests for repairs and supplies wait for you - POWER, REQUESTS.',false)
        else note({},'Your fleet service docket has changed; no undecided requests remain. See POWER, REQUESTS for the outcomes.',false) end
        S.dirtyDigest=nil;S.digestAt=at;A.UpkeepSave()
    end
end
if RegisterEvent then
    RegisterEvent('AIChat.upkeep_need',function(_,p) A.UpkeepNeed(p) end)
    RegisterEvent('AIChat.upkeep_yard',function(_,p) A.UpkeepYard(p) end)
    RegisterEvent('AIChat.upkeep_yards_done',function(_,p) A.UpkeepQuoteDone(p) end)
    RegisterEvent('AIChat.upkeep_words_reached',function(_,p)
        local q=parse(p);local r=S.records[tostring(q.rid or '')];local w=S.pendingWords and S.pendingWords[q.rid]
        if r and w and tonumber(q.v)==w.v then S.pendingWords[q.rid]=nil;applyWords(r,w.d,w.v) end
    end)
    RegisterEvent('AIChat.comms_delivered',function(_,p)
        local q=parse(p)
        for _,r in pairs(S.records) do
            if q.key==r.ck and not r.dl then
                r.dl=true;S.dirtyDigest=true;detail(r)
                if A.UPKEEP_CFG.notify==3 then note(r,'Fleet service request '..r.id..' reached you - POWER, REQUESTS.',r.band=='critical')
                elseif A.UPKEEP_CFG.notify==2 and r.band=='critical' and (not S.urgentAt or gs()-S.urgentAt>=1800) then
                    note(r,'Urgent fleet service request '..r.id..' reached you - POWER, REQUESTS.',true);S.urgentAt=gs()
                end
                A.UpkeepSave();refresh()
            end
        end
    end)
    RegisterEvent('AIChat.comms_lost',function(_,p)
        local q=parse(p);for _,r in pairs(S.records) do if q.key==r.ck then A.UpkeepClose(r,'LOST','The request was lost before it reached you.',true);break end end
    end)
    RegisterEvent('AIChat.poll',function() A.UpkeepTick() end)
end
if A.GuardStore then
    local function hydrate() if S.registered then A.UpkeepHydrate() end end
    A.GuardStore(TOKEN,A.UpkeepSave,hydrate)
    A.GuardStore(WORDS_TOKEN,A.UpkeepSave,hydrate)
    S.registered=true
end
A.UpkeepHydrate()

-- Execution replies are MD-owned facts. Free prose is last on the wire and is
-- never reparsed as identities or amounts (a renamed ship cannot inject fields).
A._upkHold=A._upkHold or {}
function A.UpkeepHeld(sid)
    if A._upkHold[tostring(sid or '')]==true then return true end
    local r=A.UpkeepForShip(sid)
    return r and (r.atReview or r.st=='UNDER_WAY' or r.st=='AT_YARD' or r.st=='PAID') and true or false
end
function A.UpkeepApprovalSend(r)
    if not (r and r.pid and (r.st=='APPROVED' or r.st=='HELD' or r.st=='YOURS')) then return false end
    send('upkeep_file',A.UpkeepFileWire(r))
    return send('upkeep_decide',{rid=r.id,v=r.v,ceiling=r.ceil,floor=r.floor,
        belowReserve=r.br and 1 or 0,dip=r.dip or 0,pid=r.pid,alone=0})
end
function A.UpkeepExecutionQuoteDone(q,r)
    if not r or not r.pid or q.nonce~=r._quoteNonce then return false end
    if q.stage=='pick' then
        if r.st~='APPROVED' and r.st~='HELD' then return false end
        local best
        for _,x in pairs(r._quotes or {}) do
            if realnow()-x.at<=60 and x.price<=r.ceil and (not best or
                (x.fac=='player' and best.fac~='player') or (best.fac~='player' and x.price<best.price)) then best=x end
        end
        return send('upkeep_go',{rid=r.id,v=r.v,nonce=q.nonce,idx=best and best.idx or 0,pid=r.pid})
    elseif q.stage=='final' then
        if r.st~='AT_YARD' then return false end
        local x=r._quotes and r._quotes[1]
        if not x or realnow()-x.at>60 then return false end
        A.UpkeepConfig() -- a newly raised reserve is queued BEFORE final pricing
        return send('upkeep_priced',{rid=r.id,nonce=q.nonce,pid=r.pid,price=x.price})
    end
    return false
end
function A.UpkeepStateReply(param)
    if not S.ready then return false end
    local prefix,why=tostring(param or ''):match('^(.-)|why=(.*)$')
    if not prefix then return false end
    local q=parse(prefix)
    local r=S.records[tostring(q.rid or '')]
    local v,rev=number(q.v),number(q.rev)
    if not r or q.sid~=r.sid or not (LIVE[q.st] or CLOSED[q.st]) or not v or v<r.v or not rev or rev<(r.mdRev or 0) then return false end
    local n,ceil,floor,dip,paid,hull=number(q.n),number(q.ceil),number(q.floor),number(q.dip),number(q.paid),number(q.hull)
    if not n or n<0 or n~=math.floor(n) or not ceil or ceil<0 or ceil>90071992547409 or not floor or floor<0
        or not dip or dip<0 or not paid or paid<0 or paid>90071992547409 or not hull or hull<0 or hull>100 then return false end
    if q.pid~='' and q.pid~=('upk_'..r.id..'_'..n) then return false end
    r.v,r.mdRev,r.nApproved=v,rev,n
    r.pid=q.pid~='' and q.pid or nil;r.ceil,r.floor,r.dip=ceil,floor,dip;r.br=q.br=='1'
    r.paidAmt=paid;r.refundAmt=number(q.refund) or 0;r.hull=hull;r.stockDone=number(q.stockdone) or r.stockDone;r.atReview=q.review=='1'
    if code(q.yard) then r.yardP=q.yard end
    if tostring(q.fac or ''):match('^[%l_]+$') then r.yardFac=q.fac end
    local estimate=number(q.estimate)
    if estimate and estimate>=0 then r.asked,r.need=estimate,estimate end
    r.serviceWhy=clean(why,160)
    if CLOSED[q.st] then r.serviceWhy='Paid '..paid..' Cr; returned '..r.refundAmt..' Cr. '..r.serviceWhy end
    A._upkHold[r.sid]=(r.atReview or q.st=='UNDER_WAY' or q.st=='AT_YARD' or q.st=='PAID') and true or nil
    if CLOSED[q.st] then
        if q.st=='DONE' then r.done=hull end
        local id,mdrev=r.id,rev
        A.UpkeepClose(r,q.st,r.serviceWhy,false)
        send('upkeep_closed_ack',{rid=id,rev=mdrev})
    else
        r.st=q.st
        A.UpkeepSave();refresh()
    end
    return true
end
if RegisterEvent then RegisterEvent('AIChat.upkeep_state',function(_,p) A.UpkeepStateReply(p) end) end

log('aic_upkeep.lua loaded (quotes and request controller)')
