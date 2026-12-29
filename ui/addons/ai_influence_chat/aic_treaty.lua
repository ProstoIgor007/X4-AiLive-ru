-- CODEX SPEC-908 A1: DEF founding/withdrawal. Native execution and caller adapters live below this foundation.
-- No model text writes relations. The registry is unread until every shard AND the native revision agree.
AI_Influence = AI_Influence or {}
local A = AI_Influence
A.TREATY = A.TREATY or { on=true, aiFound=true, playerParty=true, maxMembers=8,
    noticeH=6, rejoinH=12, threatH=72, ceremony=true }
local VERSION, TOKEN = 1, "aic_trty"
local WORLD_NEWS_TOKEN, NEWS_RETAIN = "aic_world_events", 12
local NEWS_WEIGHT = {found=8, notice=5, leave=7}
local S = { read={}, cards={}, minutes={}, registry=nil, native=nil, error=nil, dirty={}, generation=0 }
local epoch=("treaty_"..tostring({})):gsub("[^%w_]","_")
local function finite(n) return type(n)=="number" and n==n and n>=0 and n<math.huge end
local function id(s) return type(s)=="string" and s:match("^T%d+$") and #s<=16 end
local function fac(s) return type(s)=="string" and #s<=64 and s:match("^[%w_%-]+$") and s~="xenon" and s~="khaak" end
local function copy(x)
    if type(x)~="table" then return x end
    local y={} for k,v in pairs(x) do y[k]=copy(v) end return y
end
local function clock()
    local t=A.GameSeconds and A.GameSeconds()
    return finite(t) and t or nil
end
local function log(s) if DebugError then DebugError("[AICHAT][TREATY] "..s) end end
local function sortedKeys(t)
    local r={} for k in pairs(t or {}) do r[#r+1]=k end table.sort(r) return r
end
local function idsText(t) local x=copy(t or {}) table.sort(x) return table.concat(x,",") end
local function scope()
    local q=A.JournalStatus and A.JournalStatus()
    if type(q)~="table" or type(q.playId)~="string" or not q.playId:match("^%d+$") or q.playId=="0"
        or type(q.branch)~="string" or not q.branch:match("^%d+$") or q.branch=="0" then return nil end
    return q.playId..":"..q.branch,q
end
local function resetScope()
    S.generation=S.generation+1
    S.read,S.cards,S.minutes,S.dirty={},{},{},{}
    S.registry,S.native,S.error,S.started,S.lastQuery=nil,nil,nil,nil,nil
    S.finish,S.finishError,S.lastRecover,S.staging=nil,nil,nil,nil
    S.life,S.lastExpire,S.lastCfg=nil,nil,nil
    S.newsFlight,S.newsConfirmed,S.newsAt=nil,nil,nil
    S.ceremonies=nil
    S.repRevision=0
    S.census,S.player,S.contacts,S.profileRows,S.profileAt,S.censusRequested=nil,nil,nil,nil,nil,nil
    S.guardReads,S.guardWait={},nil
end


-- Plain game hours, as agreed: council cadence and THINKING never scale an Accord deadline.
function A.TreatySecondsPure(hours)
    if not finite(hours) then return nil,"unavailable duration" end
    return hours*3600
end

-- Both directions are real readings. The player pair is registry-only: not even an unchanged write is allowed.
function A.TreatyBandPlanPure(a,b,ab,ba,lockedA,lockedB,activeA,activeB)
    if not fac(a) or not fac(b) or a==b then return nil,"invalid parties" end
    if a=="player" or b=="player" then return nil,"player pairs are never written" end
    if activeA~=true or activeB~=true then return nil,"inactive or unread party" end
    if lockedA~=false or lockedB~=false then return nil,"locked or unread party" end
    if type(ab)~="number" or type(ba)~="number" or ab~=ab or ba~=ba or ab< -1 or ba< -1 or ab>1 or ba>1 then
        return nil,"unread directional relations"
    end
    if ab< -0.01 or ba< -0.01 then return nil,"hostile pair" end
    local p={}
    for _,x in ipairs({{a,b,ab},{b,a,ba}}) do
        local v=math.max(x[3],0.6)
        p[#p+1]={ a=x[1],b=x[2],pre=x[3],value=v,lifted=(v>x[3]) and v or nil }
    end
    return p
end

local function ownedPair(p)
    return type(p)=="table" and fac(p.a) and fac(p.b) and p.a~=p.b and p.a~="player" and p.b~="player"
        and type(p.pre)=="number" and p.pre==p.pre and p.pre>= -0.01 and p.pre<0.6
        and p.lifted==0.6 and p.value==p.lifted
end
-- Founding failure cleanup is ownership guarded. Exit is different: min(current,pre) can never improve relations.
function A.TreatyRollbackPure(p,current)
    if not ownedPair(p) or type(current)~="number" or current~=current or current< -1 or current>1 then return nil,"no owned write" end
    if math.abs(current-p.lifted)>0.000001 then return nil,"foreign drift left untouched" end
    return p.pre
end
function A.TreatyExitPure(p,current,laterBond)
    if not ownedPair(p) then return nil,"no lifted AI pair" end
    if laterBond==true then return nil,"another live bond" end
    if laterBond~=false then return nil,"bond history unread" end
    if type(current)~="number" or current~=current or current< -1 or current>1 then return nil,"relation unread" end
    return math.min(current,p.pre)
end

local function war(p,g) return type(p.wars)=="table" and p.wars[g]==true end
local function seen(h,victim,t,window,minTier)
    return type(h)=="table" and h.on==victim and fac(h.by)
        and (h.c==nil or h.c=="O") and h.f~=1 and h.f~="1"
        and finite(h.t) and finite(h.knownAt) and h.knownAt>=h.t and h.knownAt<=t
        and h.t<=t and t-h.t<=window and finite(h.tier) and h.tier%1==0 and h.tier<=4 and h.tier>=minTier
end
local function byThreat(list,victim,t,window,tier)
    local r={}
    for _,h in ipairs(list or {}) do
        -- Xenon/Kha'ak losses have a separate dated crisis rule.
        if seen(h,victim,t,window,tier) and h.by~=victim then r[h.by]=true end
    end
    return r
end
local function crisis(list,victim,t,window)
    for _,h in ipairs(list or {}) do
        if type(h)=="table" and h.on==victim and (h.by=="xenon" or h.by=="khaak")
            and (h.k=="station_lost" or h.k=="sector_lost") and (h.c==nil or h.c=="O")
            and h.f~=1 and h.f~="1" and finite(h.t) and finite(h.knownAt)
            and h.knownAt>=h.t and h.knownAt<=t and h.t<=t and t-h.t<=window then return h.by end
    end
end

-- Closed founding facts. All inputs are explicit snapshots; unread is never a negative finding.
-- Profiles: fac, active, locked, rels (both independently observed), wars keyed by enemy.
-- Context: now/window seconds, harm snapshots with explicit tier/knownAt, public dated bloc snapshots.
function A.TreatyFactPure(a,b,c)
    if type(a)~="table" or type(b)~="table" or type(c)~="table" or not finite(c.now) or not finite(c.window) then
        return nil,"founding evidence unread"
    end
    if not fac(a.fac) or not fac(b.fac) or a.fac==b.fac then return nil,"invalid parties" end
    if a.active~=true or b.active~=true or a.locked~=false or b.locked~=false then return nil,"party unavailable or locked" end
    local ab,ba=type(a.rels)=="table" and a.rels[b.fac],type(b.rels)=="table" and b.rels[a.fac]
    if type(ab)~="number" or type(ba)~="number" or ab~=ab or ba~=ba or ab< -1 or ba< -1 or ab>1 or ba>1 then return nil,"relations unread" end
    if ab< -0.01 or ba< -0.01 then return nil,"peace is required first" end
    if c.guardsRead~=true then return nil,"diplomatic commitments unread" end
    if c.ultimatum or c.sanction then return nil,"an ultimatum or sanction stands" end
    if c.memberA or c.memberB then return nil,"already in an Accord" end
    if c.cooldownUntil and (not finite(c.cooldownUntil) or c.now<c.cooldownUntil) then return nil,"founding is cooling down" end
    if type(a.wars)~="table" or type(b.wars)~="table" then return nil,"war picture unread" end
    for _,g in ipairs(sortedKeys(a.wars)) do
        if g~="xenon" and g~="khaak" and g~=a.fac and g~=b.fac and war(a,g) and war(b,g) then
            return {kind="COMMON_WAR",threat=g,cover={g},a=a.fac,b=b.fac}
        end
    end
    if c.harmsRead~=true or type(c.harmsA)~="table" or type(c.harmsB)~="table" then
        -- Existing ally standing itself is evidence, even if the harm ledger is still loading.
        if ab>=0.5 and ba>=0.5 then return {kind="CODIFY",cover={},a=a.fac,b=b.fac} end
        return nil,"harm evidence unread"
    end
    local seriousA=byThreat(c.harmsA,a.fac,c.now,c.window,3)
    local seriousB=byThreat(c.harmsB,b.fac,c.now,c.window,3)
    local threats={} for g in pairs(seriousA) do threats[g]=true end for g in pairs(seriousB) do threats[g]=true end
    for _,g in ipairs(sortedKeys(threats)) do
        if g~=a.fac and g~=b.fac and ((seriousA[g] and war(b,g)) or (seriousB[g] and war(a,g))) then
            return {kind="COMMON_WAR",threat=g,cover={g},a=a.fac,b=b.fac}
        end
        if g~=a.fac and g~=b.fac and seriousA[g] and seriousB[g] then
            return {kind="COMMON_ATTACKER",threat=g,cover={g},a=a.fac,b=b.fac}
        end
    end
    local ca,cb=crisis(c.harmsA,a.fac,c.now,c.window),crisis(c.harmsB,b.fac,c.now,c.window)
    if ca and cb then
        local cover={ca} if ca~=cb then cover[#cover+1]=cb end
        return {kind="DATED_CRISIS",cover=cover,a=a.fac,b=b.fac}
    end
    local moderateA=byThreat(c.harmsA,a.fac,c.now,c.window,2)
    local moderateB=byThreat(c.harmsB,b.fac,c.now,c.window,2)
    threats={} for g in pairs(moderateA) do threats[g]=true end for g in pairs(moderateB) do threats[g]=true end
    for _,g in ipairs(sortedKeys(threats)) do
        if g~=a.fac and g~=b.fac and ((moderateA[g] and war(b,g)) or (moderateB[g] and war(a,g))) then
            return {kind="HARMER_AT_WAR",threat=g,cover={g},a=a.fac,b=b.fac}
        end
    end
    if c.blocsRead~=true or type(c.blocs)~="table" then
        if ab>=0.5 and ba>=0.5 then return {kind="CODIFY",cover={},a=a.fac,b=b.fac} end
        return nil,"public bloc history unread"
    end
    local blocs=copy(c.blocs) table.sort(blocs,function(x,y) return tostring(x.id)<tostring(y.id) end)
    for _,bloc in ipairs(blocs) do
        if bloc.public==true and finite(bloc.grew) and finite(bloc.knownAt) and bloc.knownAt>=bloc.grew
            and bloc.knownAt<=c.now and bloc.grew<=c.now and c.now-bloc.grew<=c.window and type(bloc.members)=="table" then
            local n,m,used=0,0,{}
            for _,g in ipairs(bloc.members) do
                if fac(g) and not used[g] then
                    used[g]=true;n=n+1
                    if war(a,g) or war(b,g) then m=m+1 end
                end
            end
            if n>=2 and m>0 then return {kind="OPPOSING_BLOC",bloc=bloc.id,n=n,m=m,cover={},a=a.fac,b=b.fac} end
        end
    end
    if ab>=0.5 and ba>=0.5 then return {kind="CODIFY",cover={},a=a.fac,b=b.fac} end
    return nil,"no common founding fact"
end

local function validLife(r)
    return type(r)=="table" and id(r.id) and fac(r.fac) and fac(r.other) and r.fac~=r.other
        and finite(r.revision) and r.revision%1==0 and finite(r.at) and finite(r.ends) and finite(r.cool)
        and ((r.op=="NOTICE" and r.ends>r.at and r.cool==0) or (r.op=="EXIT" and r.at>=r.ends and r.cool>r.at))
end
local function sameLife(a,b)
    return validLife(a) and validLife(b) and a.id==b.id and a.fac==b.fac and a.other==b.other
        and a.op==b.op and a.revision==b.revision and a.at==b.at and a.ends==b.ends and a.cool==b.cool
end
local function validBulletins(news, revision)
    if news==nil then return true end
    if type(news)~="table" or #news>NEWS_RETAIN then return false end
    local last=0
    for _,row in ipairs(news) do
        if type(row)~="table" or not id(row.id) or not NEWS_WEIGHT[row.u] or not fac(row.a) or not fac(row.b)
            or row.a==row.b or not finite(row.t) or not finite(row.rev) or row.rev%1~=0 or row.rev<=last
            or row.rev>revision then return false end
        last=row.rev
    end
    return true
end
local function sameBulletins(a,b)
    a,b=a or {},b or {}
    if #a~=#b then return false end
    for i,row in ipairs(b) do
        local got=a[i]
        if got.id~=row.id or got.u~=row.u or got.a~=row.a or got.b~=row.b
            or got.rev~=row.rev or got.t~=row.t then return false end
    end
    return true
end
local function queueBulletin(reg,charter,u,a,b,at)
    local pending=reg.news or {};reg.news=pending
    pending[#pending+1]={id=charter.id,u=u,a=a,b=b,t=at,rev=reg.revision}
    -- As with the world ledger, old public reports age out. Pending news never holds up a new treaty action.
    while #pending>NEWS_RETAIN do table.remove(pending,1) end
end
local function validRegistry(c)
    if type(c)~="table" or c.tv~=VERSION or not finite(c.revision) or c.revision%1~=0
        or type(c.ids)~="table" or #c.ids>64
        or (c.seq~=nil and (not finite(c.seq) or c.seq%1~=0 or c.seq>1000000000)) then return false end
    if c.pending~=nil then
        local p=c.pending
        if type(p)~="table" or p.v~=VERSION or type(p.key)~="string" or #p.key>128 or not p.key:match("^[%w_%-]+$")
            or not fac(p.a) or not fac(p.b) or p.a==p.b or type(p.body)~="string" or #p.body>9000
            or not finite(p.revision) or p.revision%1~=0 or p.revision~=c.revision
            or (p.offerKey~=nil and (type(p.offerKey)~="string" or #p.offerKey>128 or not p.offerKey:match("^[%w_%-]+$"))) then return false end
    end
    if c.lastResult~=nil then
        local r=c.lastResult
        if type(r)~="table" or r.v~=VERSION or type(r.key)~="string" or #r.key>128 or not r.key:match("^[%w_%-]+$")
            or type(r.offerKey)~="string" or #r.offerKey>128 or not r.offerKey:match("^[%w_%-]+$")
            or not fac(r.a) or not fac(r.b) or r.a==r.b or not finite(r.at)
            or (r.state~="COMMITTED" and r.state~="FAILED") or (r.state=="COMMITTED" and not id(r.id))
            or (r.why~=nil and (type(r.why)~="string" or #r.why>200)) then return false end
    end
    if c.lastLife~=nil and (not validLife(c.lastLife) or c.lastLife.revision>c.revision) then return false end
    if not validBulletins(c.news,c.revision) then return false end
    if c.cool~=nil then
        if type(c.cool)~="table" then return false end
        local n=0
        for pair,t in pairs(c.cool) do
            local a,b
            if type(pair)=="string" then a,b=pair:match("^([^>]+)>([^>]+)$") end
            n=n+1
            if not fac(a) or not fac(b) or a==b or not finite(t) or n>4096 then return false end
        end
    end
    local seenIds={}
    for _,k in ipairs(c.ids) do if not id(k) or seenIds[k] then return false end seenIds[k]=true end
    return true
end
local function validCharter(c,k)
    if type(c)~="table" or c.tv~=VERSION or c.id~=k or c.type~="DEF" or not finite(c.founded)
        or type(c.name)~="string" or c.name=="" or #c.name>160 or type(c.mem)~="table" or type(c.seat)~="table" then return false end
    local n=0
    for f,m in pairs(c.mem) do
        n=n+1
        if not fac(f) or type(m)~="table" or not finite(m.since) or m.since<c.founded
            or (m.seat~="FULL" and m.seat~="NOTICE") or (m.seat=="NOTICE" and (not finite(m.noticeEnds) or m.noticeEnds<m.since)) then return false end
    end
    return n>=2 and n<=12
end
local function validMinutes(c)
    if type(c)~="table" or c.tv~=VERSION or type(c.entries)~="table" or #c.entries>32 then return false end
    for _,m in ipairs(c.entries) do
        if type(m)~="table" or not finite(m.t) or type(m.txt)~="string" or #m.txt>120 or type(m.public)~="boolean" then return false end
    end
    return true
end
local function store(token, value)
    if not S.read[token] or S.error or not A.StoreCard or not A.NewCard then return false end
    local data=value or (token==TOKEN and S.registry or (token:match("^aic_trty_m%.") and S.minutes[token:sub(12)] or S.cards[token:sub(10)]))
    if type(data)~="table" then return false end
    local c=A.NewCard() for k,v in pairs(data) do c[k]=copy(v) end
    local ok=A.StoreCard(token,c)
    if ok==true then S.dirty[token]=nil end
    return ok==true
end
local function register(token,validator,accept,empty)
    local started=false
    local generation=S.generation
    local function hydrate()
        if started or not A.LoadCard then return end
        started=true
        A.LoadCard(token,function(card,raw,reason)
            if generation~=S.generation or S.scope~=scope() then return end
            if reason=="empty" and card==nil and empty then card=empty()
            elseif reason~="ok" and reason~="journal" then S.error="Accord record unavailable: "..tostring(reason or "unacknowledged read");return end
            if not validator(card) then S.error="The charter record could not be read";return end
            accept(copy(card)) S.read[token]=true
        end)
    end
    if A.GuardStore then A.GuardStore(token,function() store(token) end,hydrate) else hydrate() end
end
function A.TreatyHydrate()
    local current=scope()
    if not current then return end
    if S.scope~=current then resetScope();S.scope=current end
    if S.registry or S.started then return end
    S.started=true
    register(TOKEN,validRegistry,function(c)
        S.registry=c
        for _,k in ipairs(c.ids) do
            register("aic_trty."..k,function(x) return validCharter(x,k) end,function(x) S.cards[k]=x end)
            register("aic_trty_m."..k,validMinutes,function(x) S.minutes[k]=x end)
        end
    end,function() return {tv=VERSION,revision=0,ids={}} end)
end
-- A Native status is an acknowledgement, not a source of fabricated cards. Revision mismatch is fail-closed.
local registryReason
local censusRealms
local function settingsReady()
    return not A.TuneGet or A._tuneLoaded==true
end
local function nativeConfig()
    local notice,rejoin=tonumber(A.TREATY.noticeH),tonumber(A.TREATY.rejoinH)
    if notice~=3 and notice~=6 and notice~=12 and notice~=24 then notice=6 end
    if rejoin~=6 and rejoin~=12 and rejoin~=24 and rejoin~=48 then rejoin=12 end
    local cfg={
        noticeH=notice, rejoinH=rejoin,
        ceremony=A.TREATY.ceremony~=false and settingsReady() and 1 or 0,
        enabled=A.TREATY.on~=false and not (A.STRAT_CFG and A.STRAT_CFG.enabled==false) and 1 or 0,
        aiFound=A.TREATY.aiFound~=false and 1 or 0,
        playerParty=A.TREATY.playerParty~=false and 1 or 0,
    }
    local key=table.concat({cfg.noticeH,cfg.rejoinH,cfg.ceremony,cfg.enabled,cfg.aiFound,cfg.playerParty},":")
    return cfg,key
end
function A.TreatyNativeQuery()
    A.TreatyHydrate()
    local current,q=scope()
    -- Preserve Native's existing policy until the settings owner finishes restoring the saved choices.
    if not current or current~=S.scope or not settingsReady() or not AddUITriggeredEvent then return false end
    local t=clock() if not t then return false end
    local query,config=nativeConfig()
    if S.lastCfg==config and S.lastQuery and t>=S.lastQuery and t-S.lastQuery<5 then return false end
    S.lastQuery=t
    local loaded=registryReason and registryReason()
    local ack=loaded and S.native and S.native.revision==S.registry.revision
        and S.native.ids==idsText(S.registry.ids)
    query.epoch,query.play,query.branch=epoch,q.playId,q.branch
    query.ack=ack and 1 or 0
    query.revision=S.registry and S.registry.revision or -1
    query.ids=S.native and S.native.wireIds or ""
    query.savedKey=S.registry and S.registry.lastTx and S.registry.lastTx.key or ""
    query.savedRevision=S.registry and S.registry.lastTx and S.registry.lastTx.revision or -1
    local life=S.registry and S.registry.lastLife
    if life then
        query.lifeRevision,query.lifeId,query.lifeOp,query.lifeFac=life.revision,life.id,life.op,life.fac
    end
    local realms,census
    if censusRealms then realms,census=censusRealms() end
    if realms then
        query.realmCount,query.census=#realms,census
        for i=1,#realms do query["realm"..i]=realms[i] end
    end
    local ok=pcall(function() AddUITriggeredEvent("ai_influence","treaty_sync",query) end)
    if ok then S.lastCfg=config end
    if not S.census and not S.censusRequested and A._stratLoaded==true then
        S.censusRequested=true
        pcall(AddUITriggeredEvent, "ai_influence", "strat_test")
    end
    return ok
end
function A.TreatyNativeStatus(q)
    local current,held=scope()
    if type(q)~="table" or not current or current~=S.scope or q.epoch~=epoch
        or q.play~=held.playId or q.branch~=held.branch then return false end
    local at,rev=tonumber(q.at),tonumber(q.revision)
    if tonumber(q.v)~=VERSION or not finite(rev) or rev%1~=0 or type(q.ids)~="string"
        or (q.pending~="0" and q.pending~="1") or (q.ready~="0" and q.ready~="1") or not finite(at) or not clock() or at>clock()+1 then S.native=nil;return false end
    if S.native and at<S.native.at then return false end
    local ids,used={},{}
    if q.ids~="" then
        for k in q.ids:gmatch("[^,]+") do
            if not id(k) or used[k] then S.native=nil;return false end
            ids[#ids+1]=k;used[k]=true
        end
        if table.concat(ids,",")~=q.ids then S.native=nil;return false end
    end
    S.native={v=VERSION,revision=rev,ids=idsText(ids),wireIds=q.ids,at=at,pending=q.pending=="1",ready=q.ready=="1"}
    return true
end
registryReason=function()
    if not scope() or S.scope~=scope() then return false,"The current Accord record is not confirmed" end
    if S.error then return false,S.error end
    if not S.registry or not S.read[TOKEN] then return false,"The Accord record is not to hand yet" end
    local members={}
    for _,k in ipairs(S.registry.ids) do
        if not S.read["aic_trty."..k] or not S.read["aic_trty_m."..k] then return false,"The charter records are not to hand yet" end
        for f in pairs(S.cards[k].mem) do
            if members[f] then return false,"Conflicting Accord memberships require review" end
            members[f]=k
        end
    end
    return true
end
function A.TreatyAvailable()
    if not settingsReady() then return false,"Accord settings are still loading" end
    if A.TREATY.on==false then return false,"Accords are off" end
    if A.STRAT_CFG and A.STRAT_CFG.enabled==false then return false,"Accords are dormant: councils are off" end
    local ok,why=registryReason() if not ok then return false,why end
    if S.finishError then return false,S.finishError end
    if S.life then return false,"The change to the charter awaits confirmation" end
    if S.registry.pending or S.finish then return false,"The signing awaits confirmation" end
    if not S.native then return false,"The charter has not been confirmed" end
    if not S.native.ready then return false,"The signatories have not confirmed the charter" end
    if S.native.pending then return false,"The signing has not been concluded" end
    for _,k in ipairs(S.registry.ids) do
        if S.cards[k].founded>S.native.at then return false,"The dated charter record needs review" end
        for _,m in pairs(S.cards[k].mem) do if m.since>S.native.at then return false,"The dated membership record needs review" end end
        for _,m in ipairs(S.minutes[k].entries) do if m.t>S.native.at then return false,"The dated minutes need review" end end
    end
    if S.native.revision~=S.registry.revision or S.native.ids~=idsText(S.registry.ids) then return false,"The charter records disagree and need review" end
    return true
end
local function publicContact(f,member)
    local profile=S.contacts and S.profileRows and S.profileRows[f]
    local observed=profile and profile.repKnown
    local actual=observed and S.contacts[f]
    if actual then return copy(actual) end
    local saved=member and member.ambassador
    if type(saved)=="table" and saved.kind=="abstract" and type(saved.name)=="string"
        and saved.name~="" and #saved.name<=160 then
        return {kind="abstract",name=saved.name,available=false}
    end
    if not observed or not A.SpyName or not A.SPY_RACE or not A.SPY_RACE[f] then return nil end
    local _,identity=scope()
    local name=A.SpyName(f,"accord|ambassador|"..identity.playId.."|"..f,false)
    if name then return {kind="abstract",name=name,available=false,observedAt=S.profileAt} end
end
local function projection(c)
    local mem={}
    for _,f in ipairs(sortedKeys(c.mem)) do
        local m=c.mem[f]
        mem[#mem+1]={fac=f,name=m.name,ambassador=publicContact(f,m),
            seat=m.seat,noticeEnds=m.noticeEnds}
    end
    return {id=c.id,name=c.name,purpose="DEF",seat={sector=c.seat.sec,station=c.seat.st,host=c.seat.host},founded=c.founded,members=mem,
        mine=c.mem.player~=nil,revision=S.registry.revision,observedAt=S.native.at}
end
function A.TreatyList()
    local ok,why=A.TreatyAvailable() if not ok then return nil,why end
    local out={} for _,k in ipairs(S.registry.ids) do out[#out+1]=projection(S.cards[k]) end return out
end
function A.TreatyMine()
    local list,why=A.TreatyList() if not list then return nil,why end
    for _,c in ipairs(list) do if c.mine then return c end end
    return nil,nil
end
function A.TreatyMinutes(k,n)
    local ok,why=A.TreatyAvailable() if not ok then return nil,why end
    if not id(k) or not S.cards[k] then return nil,"no such Accord" end
    n=tonumber(n) or 10 if n~=n then n=10 end n=math.max(0,math.min(32,math.floor(n)))
    local out,own={},S.cards[k].mem.player~=nil
    local entries=S.minutes[k].entries
    for i=#entries,1,-1 do
        if #out>=n then break end
        local m=entries[i]
        if own or m.public then out[#out+1]={t=m.t,txt=m.txt,public=m.public} end
    end
    return out
end

-- Native result custody: replay a saved result; never repeat an engine signing after a load.
local function unwire(s) return (tostring(s or ""):gsub("%%(%x%x)",function(x) return string.char(tonumber(x,16)) end)) end
local function readOK(why) return why=="ok" or why=="journal" end
local function scoped(g,k) return S.generation==g and S.scope==k and k==scope() end
local function recipe(body)
    if not A.DecodeCard then return nil end
    local ok,c,why=pcall(A.DecodeCard,unwire(body))
    if not ok or not readOK(why) or type(c)~="table" or c.tv~=VERSION or not fac(c.a) or not fac(c.b)
        or c.a==c.b or type(c.members)~="table" or type(c.cover)~="table" then return nil end
    local allowed={ [4]=true,[6]=true,[8]=true,[12]=true }
    if not allowed[c.maxMembers] then return nil end
    for _,f in ipairs({c.a,c.b}) do
        local m=c.members[f]
        if type(m)~="table" or type(m.name)~="string" or m.name=="" or #m.name>160 or type(m.wars)~="table" then return nil end
    end
    return c
end
local function charterFromResult(q,p)
    local c=recipe(p.body)
    if not c or c.a~=q.a or c.b~=q.b then return nil,"the retained charter is unread" end
    local at,rev=tonumber(q.at),tonumber(q.revision)
    if not finite(at) or not clock() or at>clock()+1 or not finite(rev) or rev%1~=0 or rev~=p.revision+1
        or not id(q.id) or not fac(q.host) or (q.host~=q.a and q.host~=q.b)
        or type(q.seat)~="string" or not q.seat:match("^[%w_%-]+$") or type(q.sector)~="string"
        or not q.sector:match("^[%w_%-]+$") then return nil,"the signed charter has not been confirmed" end
    local name=unwire(q.seatName).." Accord"
    if name==" Accord" or #name>160 then return nil,"the seat name needs review" end
    local out={tv=VERSION,id=q.id,name=name,type="DEF",founded=at,receipt=p.key,dep=c.a,
        offerKey=p.offerKey,seat={st=q.seat,sec=q.sector,host=q.host},mem={},cover=copy(c.cover),fact=copy(c.fact),rule={maxN=c.maxMembers}}
    for _,x in ipairs({{c.a,c.b,"preAB","liftAB"},{c.b,c.a,"preBA","liftBA"}}) do
        local pre,lift=tonumber(q[x[3]]),tonumber(q[x[4]])
        if not pre or pre~=pre or pre< -0.01 or pre>1 or (lift and (lift~=0.6 or pre>=0.6))
            or ((x[1]=="player" or x[2]=="player") and lift) then return nil,"the relation receipt needs review" end
        local m=copy(c.members[x[1]])
        m.since,m.seat,m.noticeEnds=at,"FULL",nil
        m.pre={[x[2]]={r=pre,lifted=lift}}
        out.mem[x[1]]=m
    end
    return out
end
local function verifyStored(token,validate,done)
    local generation,k=S.generation,S.scope
    A.LoadCard(token,function(card,raw,why)
        if not scoped(generation,k) then return end
        if not readOK(why) or not validate(card) then S.finishError="the saved charter has not been confirmed";return end
        done(card)
    end)
end
local function publishRegistry(f)
    if f.publishing then return end
    f.publishing=true
    local next=copy(S.registry)
    if not next.pending or next.pending.key~=f.key then f.publishing=false;return end
    if f.charter then
        local found=false for _,k in ipairs(next.ids) do if k==f.charter.id then found=true end end
        if not found then next.ids[#next.ids+1]=f.charter.id end
        next.revision=f.revision;next.lastTx={key=f.key,revision=f.revision}
        queueBulletin(next,f.charter,"found",next.pending.a,next.pending.b,f.charter.founded)
    end
    local pending = next.pending
    if pending.offerKey then
        next.lastResult = {v=VERSION,key=f.key,offerKey=pending.offerKey,a=pending.a,b=pending.b,
            state=f.failed and "FAILED" or "COMMITTED",id=f.charter and f.charter.id or nil,at=clock(),why=f.why}
    end
    next.pending=nil
    local old=S.registry;S.registry=next
    if not store(TOKEN) then S.registry=old;f.publishing=false;return end
    verifyStored(TOKEN,function(c)
        return validRegistry(c) and not c.pending and c.revision==next.revision and idsText(c.ids)==idsText(next.ids)
            and sameBulletins(c.news,next.news)
            and (not f.charter or (type(c.lastTx)=="table" and c.lastTx.key==f.key))
            and (not pending.offerKey or (c.lastResult and c.lastResult.key==f.key
                and c.lastResult.offerKey==pending.offerKey and c.lastResult.a==pending.a and c.lastResult.b==pending.b
                and c.lastResult.state==next.lastResult.state and c.lastResult.id==next.lastResult.id
                and c.lastResult.at==next.lastResult.at and c.lastResult.why==next.lastResult.why))
    end,function()
        if A.TreatyRecordOutcome then A.TreatyRecordOutcome(f,old.pending) end
        S.finish,S.finishError,S.lastQuery,S.lastRecover=nil,nil,nil,nil
        A.TreatyNativeQuery()
    end)
end
function A.TreatyOutcomeTick()
    local f=S.finish if not f or S.finishError or not registryReason() then return end
    if f.failed then publishRegistry(f);return end
    local ct,mt="aic_trty."..f.charter.id,"aic_trty_m."..f.charter.id
    if not S.read[ct] or not S.read[mt] then return end
    if not f.wrote then
        if not f.charterSubmitted then f.charterSubmitted=store(ct) end
        if not f.minutesSubmitted then f.minutesSubmitted=store(mt) end
        if not f.charterSubmitted or not f.minutesSubmitted then return end
        f.wrote=true
        verifyStored(ct,function(c) return validCharter(c,f.charter.id) and c.receipt==f.key end,function() f.charterRead=true end)
        verifyStored(mt,function(c) return validMinutes(c) and c.receipt==f.key end,function() f.minutesRead=true end)
    end
    if f.charterRead and f.minutesRead then publishRegistry(f) end
end
function A.TreatyNativeResult(q)
    local k,sc=scope()
    if type(q)~="table" or not sc or k~=S.scope or q.epoch~=epoch or q.play~=sc.playId or q.branch~=sc.branch then return false end
    local p=S.registry and S.registry.pending
    if type(p)~="table" or q.key~=p.key or q.body~=p.body or q.a~=p.a or q.b~=p.b then return false end
    if S.finish then return S.finish.key==q.key end
    if q.state=="FAILED" then
        if q.unresolved~="0" then S.finishError="the signing still has an unresolved effect";return false end
        S.finishError=nil;S.finish={key=p.key,failed=true,why=q.why and q.why~="" and unwire(q.why):sub(1,200) or nil}
        log("AIC TREATY REFUSED "..p.key..": "..unwire(q.why))
        return true
    end
    if q.state~="COMMITTED" then return false end
    local charter,why=charterFromResult(q,p)
    if not charter then S.finishError=why;return false end
    S.finishError=nil
    S.finish={key=p.key,charter=charter,revision=tonumber(q.revision)}
    local minutes={tv=VERSION,receipt=p.key,entries={{t=charter.founded,txt="The founding charter was signed.",public=true}}}
    register("aic_trty."..charter.id,function(c) return validCharter(c,charter.id) and c.receipt==p.key end,
        function(c) S.cards[charter.id]=c end,function() return charter end)
    register("aic_trty_m."..charter.id,function(c) return validMinutes(c) and c.receipt==p.key end,
        function(c) S.minutes[charter.id]=c end,function() return minutes end)
    return true
end
function A.TreatyRecoverPending()
    if not S.registry or not S.registry.pending or not S.native or S.finish or S.staging then return false end
    local t=clock() if not t then return false end
    if S.lastRecover and t>=S.lastRecover and t-S.lastRecover<5 then return false end
    S.lastRecover=t
    local p=S.registry.pending
    local k,q=scope() if not k or k~=S.scope or not AddUITriggeredEvent then return false end
    return pcall(function() AddUITriggeredEvent("ai_influence","treaty_recover",
        {epoch=epoch,play=q.playId,branch=q.branch,key=p.key,body=p.body,a=p.a,b=p.b}) end)
end


-- Completed, scoped census and genuine Native directional/contact reads. No guessed reciprocal player standing.
local function currentRealms()
    local out={}
    for f,p in pairs(A._strat or {}) do if fac(f) and f~="player" and type(p)=="table" then out[#out+1]=f end end
    table.sort(out);return out
end
censusRealms=function()
    if not S.census or S.census.scope~=scope() then return nil end
    local ids=currentRealms()
    if #ids~=S.census.count then return nil end
    return ids,S.census.at
end
function A.TreatyCensus(q)
    local k,sc=scope()
    local at,n=tonumber(q and q.at),tonumber(q and q.count)
    if not sc or q.play~=sc.playId or q.branch~=sc.branch or not finite(at) or not clock() or at>clock()+1
        or not finite(n) or n%1~=0 or n>64 then return false end
    if S.census and at<S.census.at then return false end
    S.census={scope=k,at=at,count=n};S.player,S.contacts,S.profileRows=nil,nil,nil;S.lastQuery=nil
    A.TreatyNativeQuery()
    return true
end
function A.TreatyRepresentativeChanged(q)
    local key,identity=scope()
    local revision=type(q)=="table" and tonumber(q.rep) or nil
    if not identity or key~=S.scope or not finite(revision) or revision%1~=0 or revision<=(S.repRevision or 0)
        or q.epoch~=epoch or q.play~=identity.playId or q.branch~=identity.branch then return false end
    -- Until a snapshot at this revision arrives, no signing-era or older profile may supply a HAIL handle.
    S.repRevision,S.contacts,S.lastQuery=revision,nil,nil
    A.TreatyNativeQuery()
    return true
end
function A.TreatyProfile(q)
    local k,sc=scope()
    if not sc or k~=S.scope or q.epoch~=epoch or q.play~=sc.playId or q.branch~=sc.branch or not S.census
        or tonumber(q.census)~=S.census.at then return false end
    local at,revision=tonumber(q.at),tonumber(q.rep or "0")
    if not finite(at) or not clock() or at>clock()+1 or at<S.census.at or (S.profileAt and at<S.profileAt)
        or not finite(revision) or revision%1~=0 or revision<(S.repRevision or 0) then return false end
    S.repRevision=revision
    local ids=censusRealms()
    S.player,S.profileRows,S.contacts=nil,nil,nil
    if q.available~="1" or not ids or tonumber(q.count)~=#ids
        or (q.active~="0" and q.active~="1") or (q.locked~="0" and q.locked~="1") then return false end
    local want={} for _,f in ipairs(ids) do want[f]=true end
    local player={fac="player",name="the Commander's realm",active=q.active=="1",locked=q.locked=="1",rels={},wars={}}
    local rows,contacts,n={},{},0
    for text in tostring(q.rows or ""):gmatch("[^%^]+") do
        local f,rp,ra,lk,seed,name=text:match("^([^~]+)~([^~]+)~([^~]+)~([01])~([^~]*)~(.*)$")
        rp,ra=tonumber(rp),tonumber(ra)
        if not f or not want[f] or rows[f] or not rp or not ra or rp~=rp or ra~=ra or rp< -1 or ra< -1 or rp>1 or ra>1 then return false end
        rows[f]={rplayer=rp,rrealm=ra,locked=lk=="1"};player.rels[f]=rp;n=n+1
        if rp<=((A.REL and A.REL.WAR) or -0.1) then player.wars[f]=true end
        name=unwire(name)
        local validActor=seed~="" and seed~="0" and seed:match("^%-?%d+$") and #seed<=32 and name~="" and #name<=160
        rows[f].repKnown=(seed=="" and name=="") or validActor==true
        if validActor then contacts[f]={kind="entity",seed=seed,name=name,available=true,observedAt=at} end
    end
    if n~=#ids then return false end
    S.player,S.profileRows,S.contacts=player,rows,contacts
    S.profileAt=at
    return true
end
local function guardRead(token, validShape)
    if not A.LoadCard then return "reader unavailable" end
    local reads=S.guardReads
    local prior=reads[token]
    if prior and prior.status=="ready" then return prior.status end
    local now=GetCurRealTime and GetCurRealTime() or clock()
    if not finite(now) then return "clock unavailable" end
    if prior and now>=prior.at and now<prior.retryAt then return prior.status end

    -- Accept only the latest scoped reply. Retry missing or unreadable replies, no more than once a minute after the first retry.
    local g,k=S.generation,S.scope
    local request={at=now,retryAt=now+(prior and 60 or 15),status=prior and prior.status or "awaiting reply"}
    reads[token]=request
    A.LoadCard(token,function(c,raw,why)
        if not scoped(g,k) or S.guardReads[token]~=request then return end
        if why=="empty" and c==nil then request.status="ready";return end
        if not readOK(why) then request.status=tostring(why or "unacknowledged reply");return end
        -- EncodeCard owns .v and overwrites owners' legacy version hints. Validate the actual generic codec version.
        local fresh=A.NewCard and A.NewCard()
        if type(c)~="table" or not finite(c.v) or c.v%1~=0 or c.v<1
            or type(fresh)~="table" or not finite(fresh.v) or c.v>fresh.v then
            request.status="unsupported card version";return
        end
        request.status=validShape(c) and "ready" or "invalid card fields"
    end)
    return request.status
end
local function econGuardShape(c)
    return type(c.sanc)=="table" and type(c.warn)=="table"
end
local function stratGuardShape(c)
    return (c.ult==nil or type(c.ult)=="table") and (c.accord==nil or type(c.accord)=="table")
        and (c.accordSeq==nil or (finite(c.accordSeq) and c.accordSeq%1==0))
end
local function membership(f)
    for _,k in ipairs(S.registry.ids) do if S.cards[k].mem[f] then return k end end
end
local function factionProfile(f)
    if f=="player" then return S.player and copy(S.player) end
    local p=A._strat and A._strat[f]
    if type(p)~="table" or not S.profileRows or not S.profileRows[f] then return nil end
    local out={fac=f,name=p.name,active=true,locked=p.locked==true or S.profileRows[f].locked,rels=copy(p.rels or {}),wars={}}
    out.rels.player=S.profileRows[f].rrealm
    for _,w in ipairs(p.wars or {}) do if fac(w.enemy) or w.enemy=="xenon" or w.enemy=="khaak" then out.wars[w.enemy]=true end end
    return out
end
local function display(f)
    if f=="player" then return "the Commander's realm" end
    local p=A._strat and A._strat[f]
    if type(p)=="table" and type(p.name)=="string" and p.name~="" and p.name~=f then return p.name end
    return (A.FactionName and A.FactionName(f)) or "another realm"
end
local function visibleHarms(victim,observer,hours,now)
    if not A.HarmsReady or not A.HarmsReady() or not A.HarmsFor or not A.HarmsCfg or not A.HarmsTier then return nil end
    local raw=A.HarmsFor(victim,nil,nil,hours) if type(raw)~="table" then return nil end
    local cfg=A.HarmsCfg();local out={}
    for _,h in ipairs(raw) do
        -- A third realm's private harm book is not automatically the proposer's knowledge.
        if victim==observer or h.kn=="p" then
            local r=copy(h)
            r.knownAt=tonumber(h.tk) or (A.HarmsKnownAt and A.HarmsKnownAt(victim,h,cfg))
            r.tier=A.HarmsTier(h,raw,now,cfg)
            out[#out+1]=r
        end
    end
    return out
end
function A.TreatyThreatSeconds()
    local h=tonumber(A.TREATY.threatH) or 72
    if h~=24 and h~=72 and h~=168 then h=72 end
    return A.TreatySecondsPure(h)
end
local function activeUlt(s,a,b,now)
    local x=s.ult and s.ult[a] and s.ult[a][b]
    if x==nil then return false end
    local t=type(x)=="table" and tonumber(x.t) or tonumber(x)
    return not finite(t) or not finite(now) or now<t or now-t<=(tonumber(A.STRAT_OFFER_TTL) or 86400)
end
local function foundingFactCurrent(a,b,observer)
    if not censusRealms() or not S.profileRows then return nil,"The realms' current position is not to hand yet" end
    local econRead=guardRead("aic_econ",econGuardShape)
    local stratRead=guardRead("aic_strat",stratGuardShape)
    local st=A._stratSt
    local wait={}
    if A._stratLoaded~=true then wait[#wait+1]="strategy owner unread" end
    if A._econLoaded~=true then wait[#wait+1]="economy owner unread" end
    if econRead~="ready" then wait[#wait+1]="aic_econ "..econRead end
    if stratRead~="ready" then wait[#wait+1]="aic_strat "..stratRead end
    if type(st)~="table" then wait[#wait+1]="strategy state unavailable" end
    if type(A._econ)~="table" or type(A._econ.sanc)~="table" then wait[#wait+1]="sanctions state unavailable" end
    local pending=table.concat(wait,", ")
    if S.guardWait~=pending then
        S.guardWait=pending
        log("AIC TREATY founding commitments "..(pending=="" and "ready" or "held: "..pending))
    end
    if pending~="" then return nil,"Diplomatic commitments are not to hand yet" end
    local pa,pb=factionProfile(a),factionProfile(b)
    if not pa or not pb then return nil,"The realm is not available" end
    observer=observer or a
    local t=clock();local h=A.TreatyThreatSeconds()/3600
    local ha,hb=visibleHarms(a,observer,h,t),visibleHarms(b,observer,h,t)
    local blocs={}
    for _,id in ipairs(S.registry.ids) do
        local c=S.cards[id];local members={}
        for f in pairs(c.mem) do members[#members+1]=f end
        blocs[#blocs+1]={id=id,public=true,grew=c.grew or c.founded,knownAt=c.founded,members=members}
    end
    local sanc=A._econ.sanc
    local key=a..">"..b
    local c={now=t,window=A.TreatyThreatSeconds(),harmsRead=ha~=nil and hb~=nil,harmsA=ha,harmsB=hb,
        blocsRead=true,blocs=blocs,guardsRead=true,ultimatum=activeUlt(st,a,b,GetCurTime and GetCurTime()) or activeUlt(st,b,a,GetCurTime and GetCurTime()),
        sanction=sanc[a..">"..b]~=nil or sanc[b..">"..a]~=nil,memberA=membership(a),memberB=membership(b),
        cooldownUntil=S.registry.cool and S.registry.cool[key]}
    local fact,reason=A.TreatyFactPure(pa,pb,c)
    return fact,reason,pa,pb
end
function A.TreatyFoundingFact(a,b,observer)
    local ok,why=A.TreatyAvailable() if not ok then return nil,why end
    return foundingFactCurrent(a,b,observer)
end
local function factWords(f)
    local threat=f.threat and display(f.threat) or nil
    if f.kind=="COMMON_WAR" then return "a common threat from "..tostring(threat) end
    if f.kind=="COMMON_ATTACKER" then return tostring(threat).." has been seen attacking both realms" end
    if f.kind=="DATED_CRISIS" then return "both realms suffered a recent Xenon or Kha'ak station or sector loss" end
    if f.kind=="HARMER_AT_WAR" then return tostring(threat).." harmed one realm and is at war with the other" end
    if f.kind=="OPPOSING_BLOC" then return "a recent Accord has "..tostring(f.m).." members at war with one of these realms" end
    return "both realms already stand allied"
end
function A.TreatyCouldFound()
    local ok,why=A.TreatyAvailable() if not ok then return nil,why end
    if A.TREATY.playerParty==false then return {} end
    local ids=censusRealms()
    if not ids or not S.player or not S.profileRows then return nil,"The realms' current position is not to hand yet" end
    local out={}
    for _,f in ipairs(ids) do
        local fact,reason=A.TreatyFoundingFact("player",f,"player")
        if fact then out[#out+1]={fac=f,name=display(f),fact=factWords(fact),representative=publicContact(f),
            observedAt=S.profileAt,revision=S.registry.revision}
        elseif reason and (reason:find("unread",1,true) or reason:find("not to hand",1,true)) then return nil,reason end
    end
    return out
end


-- CODEX ACCORDS A1: standing offers and one independent answer slot in the existing council sitting.
local function enabledFor(a,b)
    if A.TREATY.on==false or (A.STRAT_CFG and A.STRAT_CFG.enabled==false) then return false end
    if a=="player" or b=="player" then return A.TREATY.playerParty~=false end
    return A.TREATY.aiFound~=false
end
local function offerBook(st,a,b)
    return type(st)=="table" and type(st.accord)=="table" and type(st.accord[a])=="table" and st.accord[a][b] or nil
end
local function validOffer(o,a,b)
    return type(o)=="table" and o.v==VERSION and type(o.key)=="string" and #o.key<=128 and o.key:match("^[%w_%-]+$")
        and o.a==a and o.b==b and a~=b and fac(a) and fac(b) and finite(o.at) and finite(o.t)
end
local function offerLive(o,a,b)
    local t=GetCurTime and GetCurTime()
    return validOffer(o,a,b) and finite(t) and t>=o.t and t-o.t<=(tonumber(A.STRAT_OFFER_TTL) or 86400)
end
local function proposalBlocked(st,a,b)
    local o=offerBook(st,a,b)
    if o==nil then return nil end
    if not validOffer(o,a,b) then return "The earlier proposal needs review" end
    local t=clock()
    if o.refusedAt then
        if not finite(o.refusedAt) or not t or t<o.refusedAt or t-o.refusedAt<12*3600 then return "The earlier refusal still stands" end
    elseif offerLive(o,a,b) then return "That proposal already stands or is still on its way" end
end
local function memberPair(a,b)
    if a==b or not registryReason() then return nil end
    local cid=membership(a)
    if cid and S.cards[cid].mem[b] then return S.cards[cid],cid end
end
local function inNotice(charter)
    for _,row in pairs(charter.mem) do if row.seat=="NOTICE" then return true end end
    return false
end
local HOSTILE={declare_war=true,ultimatum=true,denounce=true,warn_sanction=true,impose_sanction=true,tighten_sanction=true}
function A.TreatyHostileReason(a,kind,b)
    if A.TREATY.on==false or (A.STRAT_CFG and A.STRAT_CFG.enabled==false) then return nil end
    if kind~="break_alliance" and not HOSTILE[kind] then return nil end
    local charter,cid=memberPair(a,b)
    if not charter then return nil end
    if kind=="break_alliance" then return "Give formal notice to leave this Accord" end
    local receipt=S.life and S.life.receipt
    if inNotice(charter) or (receipt and receipt.id==cid and receipt.op=="NOTICE") then
        return "The Accord forbids hostile action against a member during notice"
    end
end
local function noticeReason(a,b,cid,identity,st)
    local ok,why=A.TreatyAvailable() if not ok then return why end
    local charter,current=memberPair(a,b)
    if not charter or current~=cid or identity~=S.scope then return "That membership is no longer current" end
    if inNotice(charter) then return "Formal notice already stands" end
    for _,e in pairs((st and st.envoys) or {}) do
        local terms=e.terms
        if e.fac==a and e.kind=="give_notice" and type(terms)=="table" and terms.treaty==VERSION
            and terms.noticeId==cid and terms.noticeScope==identity then return "Your formal notice is already on its way" end
    end
end
function A.TreatyNoticeRecipient(f,seed)
    local ok,why=A.TreatyAvailable() if not ok then return nil,why end
    local charter,cid=memberPair("player",f)
    if not charter then return nil,"Neither of you sits together in a current Accord" end
    local contact=S.contacts and S.contacts[f]
    if not contact or contact.seed~=seed then return nil,"This is not the realm's current representative" end
    why=noticeReason("player",f,cid,S.scope,A._stratSt)
    if why then return nil,why end
    return cid,nil,S.scope
end
function A.TreatyIsMove(kind)
    return kind=="propose_accord" or kind=="sign_accord" or kind=="refuse_accord" or kind=="give_notice"
end
function A.TreatyCheck(a,d,st)
    if not A.TreatyIsMove(d and d.kind) then return nil end
    local b=d.target
    if d.kind=="give_notice" then return noticeReason(a,b,d.accordId,d.accordScope,st) end
    if not enabledFor(a,b) then return "Accords between these realms are off" end
    local ok,why=A.TreatyAvailable() if not ok then return why end
    st=st or A._stratSt
    if d.kind=="propose_accord" then
        local seq=st and (st.accordSeq or 0)
        if not finite(seq) or seq%1~=0 or seq>=1000000000 or not clock() or not (GetCurTime and finite(GetCurTime())) then
            return "The proposal record or time needs review"
        end
        local blocked=proposalBlocked(st,a,b) or proposalBlocked(st,b,a)
        if blocked then return blocked end
        local f,reason=A.TreatyFoundingFact(a,b,a)
        return not f and (reason or "No common founding fact is confirmed") or nil
    end
    local o=offerBook(st,b,a)
    if not offerLive(o,b,a) or o.key~=d.offerKey or o.arrived~=true or o.answer or o.refusedAt then
        return "That proposal is no longer awaiting this answer"
    end
    -- Refusal is a choice, including when a new conflict has made signing impossible.
    if d.kind=="sign_accord" then
        local f,reason=A.TreatyFoundingFact(b,a,a)
        if not f then return reason or "The founding terms have changed" end
    end
end
function A.TreatyCouncilSlot(a,st)
    if not A.TreatyAvailable() then return nil end
    local choices={}
    for b,book in pairs((st and st.accord) or {}) do
        local o=type(book)=="table" and book[a]
        if enabledFor(a,b) and offerLive(o,b,a) and o.arrived==true and not o.answer and not o.refusedAt then choices[#choices+1]=o end
    end
    table.sort(choices,function(x,y) if x.at==y.at then return x.key<y.key end return x.at<y.at end)
    local o=choices[1] if not o then return nil end
    local options={{kind="refuse_accord",target=o.a,offerKey=o.key,id="refuse_accord:"..o.a}}
    local sign={kind="sign_accord",target=o.a,offerKey=o.key}
    if not A.TreatyCheck(a,sign,st) then sign.id="sign_accord:"..o.a;table.insert(options,1,sign) end
    return {fac=a,key=o.key,proposer=o.a,at=o.at,options=options}
end
local function warsWords(p)
    local names={} for _,f in ipairs(sortedKeys(p and p.wars)) do names[#names+1]=display(f) end
    return #names>0 and table.concat(names,", ") or "no declared wars"
end
function A.TreatyLegal(out,a,pic,st)
    for i=#out,1,-1 do
        if A.TreatyHostileReason(a,out[i].kind,out[i].target) then table.remove(out,i) end
    end
    if not A.TreatyAvailable() then return end
    out.treaty=A.TreatyCouncilSlot(a,st)
    local cid=membership(a)
    if cid then
        for _,b in ipairs(sortedKeys(S.cards[cid].mem)) do
            if b~=a and not noticeReason(a,b,cid,S.scope,st) then
                out[#out+1]={kind="give_notice",target=b,accordId=cid,accordScope=S.scope,
                    text="give "..display(b).." formal notice of withdrawal from the Accord",
                    note="Withdrawal is your right. Notice starts when delivered; your duties continue until you leave."}
            end
        end
    end
    if A.TREATY.aiFound==false or pic.locked then return end
    for _,b in ipairs(censusRealms() or {}) do
        if a~=b and not proposalBlocked(st,a,b) and not proposalBlocked(st,b,a) then
            local f,_,pa,pb=A.TreatyFoundingFact(a,b,a)
            if f then
                out[#out+1]={kind="propose_accord",target=b,text="propose a common-defence Accord to "..display(b),
                    note=factWords(f)..". Membership opens allied access and common-defence consultations; each realm chooses its own response. "
                        ..display(b).." is at war with: "..warsWords(pb)..". Existing wars are recorded at signing."}
            end
        end
    end
end
function A.TreatyCouncilPrompt(slot)
    if not slot then return "" end
    local lines={"THE ACCORD — FOUNDING OFFER: "..display(slot.proposer).." asks you to sign a common-defence charter.",
        'Answer this proposal separately from your main action. Copy one complete id into "answer", and your words into "answer_statement":'}
    for _,o in ipairs(slot.options) do
        lines[#lines+1]=o.id..(o.kind=="sign_accord" and " — sign; no Accord exists until your answer arrives and the signing is confirmed." or " — refuse the proposal.")
    end
    return table.concat(lines,"\n")
end
function A.TreatyCouncilAnswer(d,reply,legal)
    if d.kind=="give_notice" then
        for _,move in ipairs(legal or {}) do
            if move.kind==d.kind and move.target==d.target then
                d.accordId,d.accordScope=move.accordId,move.accordScope
                break
            end
        end
        if not d.accordId or not d.accordScope then return nil end
    end
    local slot=legal and legal.treaty
    if not slot then return d end
    local rawStr=tostring(reply or "")
    local obj=(A.DecodeJsonLoose and A.DecodeJsonLoose(rawStr)) or (A.DecodeJsonObject and A.DecodeJsonObject(rawStr))
    if type(obj)~="table" or type(obj.answer)~="string" or type(obj.answer_statement)~="string" or #obj.answer_statement>200 then return nil end
    local ansId=obj.answer:match("^%s*(.-)%s*$"):gsub("[%.!;]+$",""):lower()
    for _,o in ipairs(slot.options) do
        if ansId==tostring(o.id):lower() then d.accord=copy(o);d.accord.statement=obj.answer_statement;return d end
    end
    return nil
end
local function savedStrategy()
    if A.StratSaveSt then A.StratSaveSt() elseif A._stratSave then A._stratSave() end
end
local function matchingEnvelope(st,e)
    local t=type(e)=="table" and e.terms
    if type(t)~="table" or t.treaty~=VERSION or not A.TreatyIsMove(e.kind) then return nil end
    if e.kind=="give_notice" then
        if noticeReason(e.fac,e.target,t.noticeId,t.noticeScope,st) then return nil end
        return t
    end
    local a,b=e.fac,e.target
    if e.kind~="propose_accord" then a,b=b,a end
    local o=offerBook(st,a,b)
    if not offerLive(o,a,b) or o.key~=t.offerKey then return nil end
    if e.kind=="propose_accord" then
        if o.arrived or o.answer or o.refusedAt then return nil end
    elseif o.answer~=e.kind or o.answerArrived or o.refusedAt then return nil end
    return o
end
function A.TreatyEnvoyOwns(st,e)
    local t=type(e)=="table" and e.terms
    if type(t)~="table" or t.treaty~=VERSION then return false end
    local a,b=e.fac,e.target
    if e.kind~="propose_accord" then a,b=b,a end
    local o=offerBook(st,a,b)
    return validOffer(o,a,b) and o.key==t.offerKey
end
function A.TreatyEnvoyCurrent(st,e) return matchingEnvelope(st,e)~=nil end
function A.TreatyEnvoyLost(st,e)
    local o=matchingEnvelope(st,e)
    if not o or e.kind=="propose_accord" or e.kind=="give_notice" then return false end
    o.answer,o.answerAt,o.answerSaid=nil,nil,nil
    o.answerLostAt=clock()
    savedStrategy()
    log("AIC TREATY ANSWER NEVER ARRIVED "..o.key)
    return true
end
function A.TreatyDeliver(st,e)
    local o=matchingEnvelope(st,e)
    if e.kind=="give_notice" then
        if not o then return false,"The carried notice is no longer current" end
        return A.TreatyGiveNotice(e.fac,o.noticeId)
    end
    if not o or not enabledFor(o.a,o.b) then return false,"The carried proposal or answer is no longer current" end
    local t=clock() if not t then return false,"The arrival time is not available" end
    if e.kind=="propose_accord" then
        o.arrived,o.deliveredAt=true,t
        savedStrategy()
        log("AIC TREATY OFFER ARRIVED "..o.key)
        return true
    end
    o.answerArrived=true;o.answerArrivedAt=t
    if e.kind=="refuse_accord" then
        o.refusedAt=t;savedStrategy()
        log("AIC TREATY OFFER REFUSED "..o.key)
        return true
    end
    -- The retained council choice is consent, not proof that the native signing succeeded.
    savedStrategy()
    local staged,why=A.TreatyStageFound(o)
    if not staged then
        o.signingRefused=why or "The signing could not be confirmed";savedStrategy()
        log("AIC TREATY SIGNING REFUSED "..o.key..": "..o.signingRefused)
    end
    return true,staged and "The signature is awaiting confirmation" or o.signingRefused
end
function A.TreatyApply(a,d,legal,st,byEnvoy,retainPlayerOffer)
    if not A.TreatyIsMove(d and d.kind) then return false,"Not an Accord move" end
    local why=A.TreatyCheck(a,d,st) if why then return false,why end
    if d.kind=="give_notice" then
        if byEnvoy then
            if A.EnvoyHold and A.EnvoyHold(st,a,d,{treaty=VERSION,noticeId=d.accordId,noticeScope=d.accordScope}) then
                savedStrategy()
                return true,"The notice is on its way"
            end
            return false,"The notice could not be entrusted to its envoy"
        end
        if A.EnvoyNeeded and A.EnvoyNeeded(a,d) then return false,"The notice has not reached the other realm" end
        return A.TreatyGiveNotice(a,d.accordId)
    end
    local b,t=d.target,clock()
    local ownerTime=GetCurTime and GetCurTime()
    if not finite(t) or not finite(ownerTime) then return false,"The proposal time is not available" end
    local o
    if d.kind=="propose_accord" then
        local seq=tonumber(st.accordSeq) or 0
        if not finite(seq) or seq%1~=0 or seq>=1000000000 then return false,"The proposal sequence needs review" end
        local _,sc=scope()
        if not sc then return false,"The current realm record is not available" end
        o={v=VERSION,key="offer_"..sc.playId.."_"..sc.branch.."_"..(seq+1),a=a,b=b,at=t,t=ownerTime,said=tostring(d.statement or ""):sub(1,200)}
        if a=="player" and (not retainPlayerOffer or not retainPlayerOffer(o)) then
            return false,"The petition could not be recorded"
        end
        st.accordSeq=seq+1;st.accord=st.accord or {};st.accord[a]=st.accord[a] or {}
        st.accord[a][b]=o
    else
        o=offerBook(st,b,a);o.answer=d.kind;o.answerAt=t;o.answerSaid=tostring(d.statement or ""):sub(1,200)
    end
    local terms={treaty=VERSION,offerKey=o.key}
    savedStrategy()
    if byEnvoy then
        if A.EnvoyHold and A.EnvoyHold(st,a,d,terms) then savedStrategy();return true,"The word is on its way" end
        -- A failed terms attachment is never an immediate substitute for physical delivery.
        return false,"The word could not be entrusted to its envoy"
    end
    return A.TreatyDeliver(st,{fac=a,target=b,kind=d.kind,terms=terms})
end
function A.TreatyCouncilApply(a,d,legal,st)
    local v=d and d.accord
    if not v then return true end
    local why=A.TreatyCheck(a,v,st) if why then log("AIC TREATY ANSWER HELD "..tostring(v.offerKey)..": "..why);return false,why end
    local byEnvoy=A.EnvoyNeeded and A.EnvoyNeeded(a,v) and A.EnvoySend(st,a,v,0)
    local ok,reason=A.TreatyApply(a,v,nil,st,byEnvoy)
    if not ok then log("AIC TREATY ANSWER HELD "..tostring(v.offerKey)..": "..tostring(reason)) end
    return ok,reason
end


-- CODEX ACCORDS A1: the existing representative/carry owner is the player's delivery witness.
function A.TreatyPetitionOpen(f)
    local why=A.TreatyCheck("player",{kind="propose_accord",target=f},A._stratSt)
    return why==nil,why
end
function A.TreatyPetitionFiled(p, retain)
    if type(p)~="table" or p.move~="propose_accord" or p.about~="player" or type(p.id)~="string"
        or type(retain)~="function" then return false,"No clear founding proposal" end
    return A.TreatyApply("player",{kind="propose_accord",target=p.fac,statement=p.said},nil,A._stratSt,false,function(offer)
        p.accordOfferKey=offer.key
        if not retain() then return false end
        offer.petition=p.id
        return true
    end)
end
function A.TreatyRecordOutcome(f,p)
    if not p or not p.offerKey then return end
    local o=offerBook(A._stratSt,p.a,p.b)
    if not validOffer(o,p.a,p.b) or o.key~=p.offerKey or o.requestKey~=p.key then return end
    o.result={key=p.key,offerKey=p.offerKey,a=p.a,b=p.b,state=f.failed and "FAILED" or "COMMITTED",
        id=f.charter and f.charter.id or nil,at=clock(),why=f.why}
    savedStrategy()
end
function A.TreatyPetitionOutcome(p)
    if type(p)~="table" or p.move~="propose_accord" or p.about~="player" or type(p.accordOfferKey)~="string"
        or S.finish or S.finishError or not registryReason() then return nil end
    -- A saved, acknowledged charter is the durable witness even after a newer offer replaced an older book row.
    if A.TreatyAvailable() then
        for _,k in ipairs(S.registry.ids) do
            local c=S.cards[k]
            if c.offerKey==p.accordOfferKey and c.mem.player and c.mem[p.fac] then
                return "granted","GRANTED — the "..c.name.." was founded with your realm. Your relations were not changed by signing."
            end
        end
    end
    local o=offerBook(A._stratSt,"player",p.fac)
    if not validOffer(o,"player",p.fac) or o.key~=p.accordOfferKey then o=nil end
    local words=(o and o.answerSaid and o.answerSaid~="") and (' In their words: "'..o.answerSaid..'"') or ""
    if o and o.refusedAt and o.answer=="refuse_accord" and o.answerArrived==true then
        return "declined","DECLINED — their council refused your founding proposal."..words
    end
    local receipt=S.registry.lastResult
    if not receipt or receipt.offerKey ~= p.accordOfferKey then receipt = o and o.result end
    if receipt and receipt.offerKey==p.accordOfferKey and receipt.a=="player" and receipt.b==p.fac and receipt.state=="FAILED" then
        return "failed","They agreed to sign, but the Accord was not founded: "..tostring(receipt.why or "the signing was not confirmed").."."..words
    end
    if o and o.signingRefused then return "failed","They agreed to sign, but the Accord was not founded: "..o.signingRefused.."."..words end
    return nil
end
function A.TreatyPetitionPending(p)
    local o=type(p)=="table" and offerBook(A._stratSt,"player",p.fac)
    return o and o.key==p.accordOfferKey and o.answer=="sign_accord" and o.answerArrived==true and not o.signingRefused
        and not (o.result and o.result.state=="FAILED") and true or false
end


-- Save exact typed terms, independently read them back, then dispatch once. A reload only recovers retained outcome.
local function wire(s) return (s:gsub("%%","%%25"):gsub("|","%%7C"):gsub("=","%%3D")) end
function A.TreatyStageFound(o)
    local ok,why=A.TreatyAvailable() if not ok then return false,why end
    if not validOffer(o,o and o.a,o and o.b) or offerBook(A._stratSt,o.a,o.b)~=o or o.answer~="sign_accord"
        or o.answerArrived~=true or o.requestKey then return false,"There is no newly delivered signature" end
    if not enabledFor(o.a,o.b) then return false,"Accords between these realms are off" end
    local f,reason,pa,pb=A.TreatyFoundingFact(o.a,o.b,o.a)
    if not f then return false,reason end
    if not A.EncodeCard or not A.NewCard or not A.LoadCard or not AddUITriggeredEvent then return false,"The charter cannot be recorded yet" end
    local members={}
    for _,p in ipairs({pa,pb}) do
        members[p.fac]={name=p.name or display(p.fac),wars=sortedKeys(p.wars),ambassador=copy(S.contacts and S.contacts[p.fac])}
    end
    local c=A.NewCard()
    c.tv,c.a,c.b,c.members,c.cover,c.fact=VERSION,o.a,o.b,members,copy(f.cover or {}),copy(f)
    local maxN=tonumber(A.TREATY.maxMembers) or 8
    if maxN~=4 and maxN~=6 and maxN~=8 and maxN~=12 then maxN=8 end
    c.maxMembers=maxN
    local raw=A.EncodeCard(c)
    if type(raw)~="string" then return false,"The charter cannot be encoded" end
    local body=wire(raw)
    local seq=tonumber(S.registry.seq) or 0
    if not finite(seq) or seq%1~=0 or seq>=1000000000 or #body>9000 or not recipe(body) then return false,"The charter needs review" end
    local k,sc=scope();local generation=S.generation
    local old=copy(S.registry)
    local p={v=VERSION,key="found_"..sc.playId.."_"..sc.branch.."_"..(seq+1),a=o.a,b=o.b,body=body,revision=S.registry.revision,offerKey=o.key}
    S.registry.seq,S.registry.pending=seq+1,p
    S.staging={key=p.key};S.finishError=nil
    if not store(TOKEN) then S.registry=old;S.staging=nil;return false,"The charter could not be retained" end
    o.requestKey=p.key;savedStrategy()
    A.LoadCard(TOKEN,function(saved,unused,status)
        if not scoped(generation,k) or not S.staging or S.staging.key~=p.key then return end
        S.staging=nil
        if not readOK(status) or not validRegistry(saved) or type(saved.pending)~="table"
            or saved.seq~=seq+1 or saved.pending.key~=p.key or saved.pending.body~=body or saved.pending.offerKey~=o.key
            or saved.pending.a~=p.a or saved.pending.b~=p.b or saved.pending.revision~=p.revision then
            S.finishError="The proposed charter has not been confirmed in the record";return
        end
        -- A setting or legal fact can change while the read is outstanding. Recovery records a refusal, never sends late consent.
        if not enabledFor(o.a,o.b) or offerBook(A._stratSt,o.a,o.b)~=o or o.answer~="sign_accord" or not o.answerArrived
            or not foundingFactCurrent(o.a,o.b,o.a) then return end
        S.lastRecover=clock()
        local sent,err=pcall(function()
            AddUITriggeredEvent("ai_influence","treaty_found",
                {epoch=epoch,play=sc.playId,branch=sc.branch,key=p.key,body=body,a=o.a,b=o.b,revision=p.revision})
        end)
        if not sent then log("AIC TREATY DISPATCH HELD "..p.key..": "..tostring(err)) end
    end)
    return true,"The signature is awaiting confirmation"
end


-- Native holds each change until both shards and the index confirm it.
function A.TreatyNativeLife(q)
    local key, identity = scope()
    if type(q) ~= "table" or not identity or S.scope ~= key or q.epoch ~= epoch
        or q.play ~= identity.playId or q.branch ~= identity.branch or not registryReason() then return false end
    local receipt = {id=q.id, fac=q.fac, other=q.other, op=q.op, at=tonumber(q.at),
        ends=tonumber(q.ends), cool=tonumber(q.cool), revision=tonumber(q.revision)}
    if not validLife(receipt) or not clock() or receipt.at > clock() + 1 then return false end
    if sameLife(S.registry.lastLife,receipt) then
        -- A reload after the Lua write but before Native observed it needs only the acknowledgement.
        return true
    end
    if S.life then return sameLife(S.life.receipt,receipt) end
    if S.registry.pending or S.finish or receipt.revision ~= S.registry.revision + 1 then return false end
    local charter, minutes = S.cards[receipt.id], S.minutes[receipt.id]
    if not charter or not minutes or not charter.mem[receipt.fac] or not charter.mem[receipt.other]
        or #sortedKeys(charter.mem) ~= 2 or receipt.at < charter.founded then return false end
    charter, minutes = copy(charter), copy(minutes)
    local member = charter.mem[receipt.fac]
    if receipt.op == "NOTICE" then
        if member.seat ~= "FULL" and (member.seat ~= "NOTICE" or member.noticeEnds ~= receipt.ends) then return false end
        member.seat, member.noticeEnds = "NOTICE", receipt.ends
    elseif member.seat ~= "NOTICE" or member.noticeEnds ~= receipt.ends then
        return false
    else
        charter.closed, charter.departed = receipt.at, receipt.fac
    end
    charter.lifeRev = receipt.revision
    if minutes.lifeRev ~= receipt.revision then
        minutes.entries[#minutes.entries + 1] = {t=receipt.at,
            txt=receipt.op == "NOTICE" and "A member delivered formal notice of withdrawal." or "The Accord dissolved when notice expired.",
            public=true}
        while #minutes.entries > 32 do table.remove(minutes.entries,1) end
        minutes.lifeRev = receipt.revision
    end
    local registry = copy(S.registry)
    registry.revision, registry.lastLife = receipt.revision, receipt
    queueBulletin(registry,charter,receipt.op=="NOTICE" and "notice" or "leave",receipt.fac,receipt.other,receipt.at)
    if receipt.op == "EXIT" then
        for i,k in ipairs(registry.ids) do if k==receipt.id then table.remove(registry.ids,i);break end end
        registry.cool = registry.cool or {}
        for k,t in pairs(registry.cool) do if t <= receipt.at then registry.cool[k]=nil end end
        registry.cool[receipt.fac .. ">" .. receipt.other] = receipt.cool
        registry.cool[receipt.other .. ">" .. receipt.fac] = receipt.cool
    end
    S.life = {receipt=receipt, char=charter, mins=minutes, registry=registry, confirmed={}, sent={}}
    return true
end

local function writeLife(life, name, token, expected, matches)
    if life.sent[name] then return end
    if not store(token,expected) then return end
    life.sent[name] = true
    local gen,key = S.generation,S.scope
    A.LoadCard(token,function(c,raw,reason)
        if not scoped(gen,key) or S.life ~= life then return end
        if readOK(reason) and matches(c) then
            life.confirmed[name] = true
        else
            -- Retry the same bounded write and readback, never the native action.
            life.sent[name] = nil
        end
    end)
end

local function lifeScope(control, cid, member)
    local key, scopeData = scope()
    if not key or S.scope ~= key or not AddUITriggeredEvent then return false end
    return pcall(AddUITriggeredEvent,"ai_influence",control,
        {id=cid, fac=member, revision=S.registry.revision, epoch=epoch, play=scopeData.playId, branch=scopeData.branch})
end

function A.TreatyGiveNotice(member, cid)
    local ok,why = A.TreatyAvailable()
    if not ok then return false,why end
    local charter = id(cid) and S.cards[cid]
    if not charter or not charter.mem[member] then return false,"This realm does not sit in that Accord" end
    local _,config=nativeConfig()
    if config~=S.lastCfg then A.TreatyNativeQuery() end
    if inNotice(charter) then return false,"Formal notice already stands" end
    if not lifeScope("treaty_notice", cid, member) then return false,"The notice could not be delivered" end
    return true,"The notice awaits confirmation"
end

function A.TreatyLifecycleTick()
    local life = S.life
    if life then
        local r = life.receipt
        local function charterMatches(c)
            return validCharter(c,r.id) and c.lifeRev==r.revision and c.mem[r.fac] and c.mem[r.other]
                and c.mem[r.fac].seat=="NOTICE" and c.mem[r.fac].noticeEnds==r.ends
                and (r.op~="EXIT" or (c.closed==r.at and c.departed==r.fac))
        end
        writeLife(life,"charter","aic_trty."..r.id,life.char,charterMatches)
        writeLife(life,"minutes","aic_trty_m."..r.id,life.mins,function(c)
            local last=validMinutes(c) and c.entries[#c.entries]
            local expected=life.mins.entries[#life.mins.entries]
            return last and c.lifeRev==r.revision and last.t==expected.t and last.txt==expected.txt and last.public==true
        end)
        if not life.confirmed.charter or not life.confirmed.minutes then return end
        writeLife(life,"registry",TOKEN,life.registry,function(c)
            return validRegistry(c) and c.revision==r.revision and sameLife(c.lastLife,r)
                and idsText(c.ids)==idsText(life.registry.ids) and sameBulletins(c.news,life.registry.news)
                and (r.op~="EXIT" or (c.cool and c.cool[r.fac..">"..r.other]==r.cool and c.cool[r.other..">"..r.fac]==r.cool))
        end)
        if not life.confirmed.registry then return end
        S.registry,S.cards[r.id],S.minutes[r.id]=life.registry,life.char,life.mins
        S.life,S.lastQuery=nil,nil
        A.TreatyNativeQuery()
        return
    end
    if not A.TreatyAvailable() then return end
    local now=clock()
    if not now or (S.lastExpire and now>=S.lastExpire and now-S.lastExpire<5) then return end
    for _,cid in ipairs(S.registry.ids) do
        for f,m in pairs(S.cards[cid].mem) do
            if m.seat=="NOTICE" and now>=m.noticeEnds then
                S.lastExpire=now
                lifeScope("treaty_expire",cid,f)
                return
            end
        end
    end
end

-- Project confirmed native facts into the existing world/news owner. Read-back precedes removal of a pending fact.
if A.NEWS_CAT then A.NEWS_CAT.accord="POLITICAL" end
local function hasBulletin(events,key)
    for _,event in ipairs(type(events)=="table" and events or {}) do
        if type(event)=="table" and event.skey==key then return true end
    end
    return false
end
local function bulletinText(row,charter)
    local function name(f)
        if f=="player" then return "Your realm" end
        local stored=charter.mem[f].name
        if type(stored)=="string" and stored~="" then return stored end
        return (A.FactionName and A.FactionName(f)) or f
    end
    if row.u=="found" then return name(row.a).." and "..name(row.b).." signed the charter of the "..charter.name end
    if row.u=="notice" then return name(row.a).." gave formal notice of withdrawal from the "..charter.name end
    return name(row.a).." left the "..charter.name..", which has dissolved"
end
function A.TreatyNewsTick()
    if not A.TreatyAvailable() or S.staging then return end
    local row=S.registry.news and S.registry.news[1]
    if not row then return end
    local identity,q=scope()
    local key="accord:"..q.playId..":"..row.id..":"..row.rev..":"..row.u
    if S.newsConfirmed==key then
        local next=copy(S.registry)
        table.remove(next.news,1)
        if #next.news==0 then next.news=nil end
        if store(TOKEN,next) then S.registry,S.newsConfirmed,S.newsAt=next,nil,nil end
        return
    end
    if not A._wevReady or not (A.AddWorldEvent and A.PersistWorldEvents and A.LoadCard) or S.newsFlight then return end
    local now=clock()
    if not now or row.t>now+1 or (S.newsAt and now>=S.newsAt and now-S.newsAt<5) then return end
    local generation=S.generation
    S.newsAt,S.newsFlight=now,true
    local function publish(charter)
        if not scoped(generation,identity) then return end
        if not A.TreatyAvailable() or not validCharter(charter,row.id) or not charter.mem[row.a] or not charter.mem[row.b]
            or row.t<charter.founded or (row.u=="found" and row.t~=charter.founded)
            or (row.u=="leave" and charter.closed~=row.t) then S.newsFlight=nil;return end
        if not hasBulletin(A._worldEvents,key) then
            local sec=row.u=="found" and charter.name:gsub(" Accord$","") or nil
            local line=bulletinText(row,charter):gsub("[%c]"," ")
            A._worldEvents=A.AddWorldEvent(A._worldEvents,"accord",row.a,row.b,line,math.floor(row.t/3600),{
                af=row.a,bf=row.b,org=row.a,vis="public",src="engine",u=row.u,i=NEWS_WEIGHT[row.u],skey=key,sec=sec,loc=sec,
            })
        end
        A.PersistWorldEvents()
        A.LoadCard(WORLD_NEWS_TOKEN,function(card,_,why)
            if not scoped(generation,identity) then return end
            S.newsFlight=nil
            if readOK(why) and type(card)=="table" and hasBulletin(card.evts,key) then S.newsConfirmed=key end
        end)
    end
    local charter=S.cards[row.id]
    if charter then publish(charter)
    else
        A.LoadCard("aic_trty."..row.id,function(saved,_,why)
            if not scoped(generation,identity) then return end
            if readOK(why) then publish(saved) else S.newsFlight=nil end
        end)
    end
end

local function ceremonyOpened(raw)
    local p={}
    for k,v in tostring(raw or ""):gmatch("([%w_]+)=([^|]*)") do p[k]=v end
    local identity,q=scope()
    if not q or S.scope~=identity or p.play~=q.playId or p.branch~=q.branch or not fac(p.fac) or p.fac=="player"
        or not p.key or #p.key>96 or not p.key:match("^accord_%d+_T%d+_[a-z]+$")
        or not p.seed or #p.seed>32 or not p.seed:match("^%-?%d+$") or p.seed=="0"
        or not finite(tonumber(p.expires)) or not p.line or p.line=="" or #p.line>180 then return end
    S.ceremonies=S.ceremonies or {}
    if not S.ceremonies[p.key] then
        p.expires=tonumber(p.expires)
        S.ceremonies[p.key]=p
    end
end
local function ceremonyPoll()
    local identity,q=scope()
    local now=clock()
    if not q or not now or S.scope~=identity then return end
    local tm=rawget(_G,"X4_Terminal_Menu")
    local ctx=tm and tm.active and tm.currentContext
    local enabled=nativeConfig().ceremony==1
    for key,p in pairs(S.ceremonies or {}) do
        if now>=p.expires or not enabled or A.TREATY.on==false or (A.STRAT_CFG and A.STRAT_CFG.enabled==false) then
            S.ceremonies[key]=nil
        elseif ctx and tostring(ctx.npc_seed or ctx.seed or "")==p.seed and ctx.real_facid==p.fac
            and (tostring(ctx.role or ctx.npc_role or ""):lower()=="faction representative" or tostring(ctx.role or ctx.npc_role or ""):lower()=="head of state") then
            if not p.shown then
                tm.history=tm.history or {}
                table.insert(tm.history,{role="assistant",text=p.line})
                p.shown=true
                if tm.display then pcall(tm.display) end
                local cm=rawget(_G,"AIC_Comm_Menu")
                if cm and cm.active and cm.refresh then pcall(cm.refresh) end
            end
            if not p.done and AddUITriggeredEvent and (not p.retry or now>=p.retry) then
                p.retry=now+1
                pcall(AddUITriggeredEvent,"ai_influence","treaty_ceremony_ack",{
                    epoch=epoch,play=q.playId,branch=q.branch,key=key,seed=p.seed,
                })
            end
        end
    end
end

-- Journal retention covers both the charter dot and underscore shard families.
if A.JOURNAL_PREFIX_H then A.JOURNAL_PREFIX_H["^aic_trty[._]"]=12;A.JOURNAL_PREFIX_H["^aic_trty$"]=12 end
if RegisterEvent then
    RegisterEvent("AIChat.play_id",function() A.TreatyHydrate();A.TreatyNativeQuery() end)
    RegisterEvent("AIChat.poll",function()
        local cfg,config=nativeConfig()
        if not S.native or S.native.ready~=(cfg.enabled==1) or S.lastCfg~=config then A.TreatyNativeQuery() end
        A.TreatyOutcomeTick()
        A.TreatyLifecycleTick()
        A.TreatyNewsTick()
        ceremonyPoll()
        if A.PetitionTreatyResolve then A.PetitionTreatyResolve() end -- CODEX ACCORDS A1, actual result only
        A.TreatyRecoverPending()
    end)
    RegisterEvent("AIChat.treaty_ceremony",function(_,s) ceremonyOpened(s);ceremonyPoll() end)
    RegisterEvent("AIChat.treaty_ceremony_done",function(_,key)
        if S.ceremonies and S.ceremonies[key] then S.ceremonies[key].done=true end
    end)
    RegisterEvent("AIChat.treaty_census",function(_,s)
        local q={} for k,v in tostring(s or ""):gmatch("([%w_]+)=([^|]*)") do q[k]=v end
        A.TreatyCensus(q)
    end)
    RegisterEvent("AIChat.treaty_contact_changed",function(_,s)
        local q={} for k,v in tostring(s or ""):gmatch("([%w_]+)=([^|]*)") do q[k]=v end
        A.TreatyRepresentativeChanged(q)
    end)
    RegisterEvent("AIChat.treaty_profile",function(_,s)
        local q={} for k,v in tostring(s or ""):gmatch("([%w_]+)=([^|]*)") do q[k]=v end
        A.TreatyProfile(q)
    end)
    RegisterEvent("AIChat.treaty_result",function(_,s)
        local q={} for k,v in tostring(s or ""):gmatch("([%w_]+)=([^|]*)") do q[k]=v end
        A.TreatyNativeResult(q)
    end)
    RegisterEvent("AIChat.treaty_life",function(_,s)
        local q={} for k,v in tostring(s or ""):gmatch("([%w_]+)=([^|]*)") do q[k]=v end
        A.TreatyNativeLife(q)
    end)
    RegisterEvent("AIChat.treaty_status",function(_,s)
        local q={} for k,v in tostring(s or ""):gmatch("([%w_]+)=([^|]*)") do q[k]=v end
        A.TreatyNativeStatus(q)
    end)
end
A.TreatyHydrate()
log("aic_treaty.lua loaded")
