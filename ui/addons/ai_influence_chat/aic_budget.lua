-- aic_budget.lua - #906 S1 THE METER AND THE DOOR (SPEC-906 "the thinking budget", Notion 4064618ed15b81509a81e3738dddec52).
--
-- Ken, 2026-10-27: "the mod should not burn through people's tokens in a few hours. The idea is the mod should be sustainable
-- for 20-50h campaigns". Slice S1 refuses NOTHING for the budget (every rate is AS NEEDED); it builds what the governor (S2)
-- stands on:
--  * THE DOOR. Every completion passes AI_Influence.SendDirect (aic_uix.lua) and names its category (opts.cat). LlmAllow here
--    admits it and names its ledger and its lane: the category, not the caller, picks the lane, so the ten background systems
--    that ran on the conversation lane now wait their turn behind it. A call with no category, or one the meter does not know,
--    still runs (fail open) but is logged loudly ("AIC LLM UNTAGGED") and counted; llmbudgetgate fails the build on any such site.
--  * OWED WORK (spec 2.3, the narrow list): what the player is waiting on - O1 a review his own order set off (at most 6 in 600
--    real s until S2 brings the per-turn count), O3 a mandatory report addressed to him. It goes to the front of the background
--    queue, has a slot of its own and is never refused by the queue's cap. O2 (his terms at a council) lands with S2.
--  * THE SERVICE SAYS NO. HTTP 402 (out of credit): ONE in-world relay comm naming the real service (ruling R8), the galaxy's
--    own thinking held (logged, rate-limited - never a silent loop), conversation still tries, owed work parked and sent when
--    the account clears (any answer, or one call let through as a probe every 10 real minutes). HTTP 429: the galaxy's own
--    thinking waits for Retry-After (else 30 s, doubling to 600 s on repeats).
--  * THE METER. Every request, retry, bounce, failure and embedding is counted per category: calls and tokens (the service's
--    usage block, or chars/4 marked estimated), per real hour (60 one-minute slots), per session, per campaign (the guarded card
--    aic_llm_meter, so a reload keeps counting). Every real hour: "AIC LLM hour: ..." and "AIC LLM session: ...".
--  * A refusal reaches its caller on the next AIChat.poll (LlmDefer), never inside the caller's own stack.
-- Loaded after aic_uix.lua (whose admit-all stubs this replaces) and before aic_tune.lua. A NEW FILE: X4 runs it only after a
-- full game restart.

AI_Influence = AI_Influence or {}
local A = AI_Influence
A.BUDGET_PERSIST_COALESCE_S = A.BUDGET_PERSIST_COALESCE_S or 10
A._budgetPersistPaced = (A._budgetPersistPaced == true)
function A.SetBudgetPersistPaced(on)
    A._budgetPersistPaced = (on == true)
    return A._budgetPersistPaced
end
local function log(m) if DebugError then DebugError("[AICHAT][BUDGET] " .. tostring(m)) end end
local function rnow() local ok, t = pcall(function() return GetCurRealTime and GetCurRealTime() end); return (ok and tonumber(t)) or 0 end
local function gnow() local ok, t = pcall(function() return GetCurTime and GetCurTime() end); return (ok and tonumber(t)) or 0 end
local function num(x) return tonumber(x) or 0 end

-- ---------------------------------------------------------------- the categories (spec 2.2; rates and floors are S2)
-- lane: front (one decision under fire), bg (the background lane), embed (embeddings), fg (conversation: as the site asks).
-- pri: the shedding order S2 uses (1 is held last). ptok: the expected prompt, until S1's own lines measure it.
-- ttl: game seconds a queued call may wait before it is sent (spec 2.6: its prompt carries game-time facts); past it the call
-- lapses at dispatch - its caller's held path runs ("held: lapsed ..."), nothing stale is sent. Owed work never lapses.
A.LLM_CAT = {
    fire      = { lane = "front", pri = 1,  ptok = 1500 },
    reports   = { lane = "bg",    pri = 2,  ptok = 2200, ttl = 600 },
    plans     = { lane = "bg",    pri = 3,  ptok = 3300, ttl = 300 },
    councils  = { lane = "bg",    pri = 4,  ptok = 2300, ttl = 900 },
    news      = { lane = "bg",    pri = 5,  ptok = 1800 },
    voices    = { lane = "bg",    pri = 6,  ptok = 300 },
    diplomacy = { lane = "bg",    pri = 7,  ptok = 400 },
    governors = { lane = "bg",    pri = 8,  ptok = 1500, ttl = 600 },
    economy   = { lane = "bg",    pri = 9,  ptok = 700 },
    careers   = { lane = "bg",    pri = 10, ptok = 500 },
    espionage = { lane = "bg",    pri = 11, ptok = 1100 },
    memory    = { lane = "embed", pri = 12, ptok = 2000 },
    autonomy  = { lane = "bg",    pri = 13, ptok = 900,  ttl = 120 },
    colour    = { lane = "bg",    pri = 14, ptok = 350 },
    -- #278: Jev's picks (a decision in a third of a second, no words). calls = counted by the hour only: no tokens held or charged,
    -- no place in line, nothing in the saved record (an earlier build must still read it)
    jev       = { lane = "jev",   pri = 15, ptok = 700,  calls = true },
    conv      = { lane = "fg",    pri = 0,  exempt = true },   -- the player's conversation and its upkeep: never refused
    dev       = { lane = "fg",    pri = 0,  exempt = true },   -- /raw, the load probe
}
A.LLM_CAT_ORDER = { "fire", "reports", "plans", "councils", "news", "voices", "diplomacy", "governors", "economy", "careers",
                    "espionage", "memory", "autonomy", "colour", "jev", "conv", "dev" }
-- owed origins (spec 2.3). cap/window: at most cap owed calls in window real seconds (0 = one per call by nature)
A.LLM_OWED = { O1 = { cap = 6, window = 600 }, O2 = { cap = 0 }, O3 = { cap = 0 } }
A.LLM_SVC = { probeAfter = 600, pauseFirst = 30, pauseMax = 600, parkMax = 12, hour = 3600, saveEvery = 300 }

-- ---------------------------------------------------------------- state
-- a stat: n calls (first requests), r retries (every later request, bounces included), b bounces, f failed requests,
-- h held, e embeddings, pt / ct prompt / completion tokens, es tokens that are estimates (no usage reported)
local function blank() return { n = 0, r = 0, b = 0, f = 0, h = 0, e = 0, pt = 0, ct = 0, es = 0 } end
A._llm = A._llm or {
    sess = {}, camp = {}, sessLed = { talk = blank(), world = blank() }, campLed = { talk = blank(), world = blank() },
    slots = {}, fault = {}, campFault = {}, untag = { n = 0, sites = {} }, campUntag = 0,
    defer = {}, later = {}, heldLog = {}, owedT = {}, laneSaid = {},
    t0 = nil, hourAt = nil, since = nil, dirty = false, savedAt = 0, hydrated = false,
}
A._llmSvc = A._llmSvc or { exhausted = nil, pauseUntil = 0, back = nil, parked = {}, probeAt = 0 }
local M, S = A._llm, A._llmSvc
-- SPEC906 S2: existing door's accounting owner. A ticket is a Lua capability,
-- never model output. A held caller has made no decision. The outer LlmAllow
-- still owns service refusals and their one asynchronous callback contract.
A.LLM_BUDGET = A.LLM_BUDGET or {
    PROFILE = 2, HOUR = 100000, AWAY = 2, WINDOW = 1,
    RATE = { fire=18, reports=12, plans=12, councils=8, news=4, voices=6,
             diplomacy=4, governors=12, economy=6, careers=4, espionage=4,
             memory=6, autonomy=6, colour=4, jev=60 },
}
A.LLM_PROFILES = {
    { name="FRUGAL", hour=30000, fire=8,reports=6,plans=4,councils=5,news=1,voices=3,
      diplomacy=2,governors=2,economy=2,careers=1,espionage=1,memory=3,autonomy=1,colour=1,jev=20 },
    { name="STANDARD", hour=100000, fire=18,reports=12,plans=12,councils=8,news=4,voices=6,
      diplomacy=4,governors=12,economy=6,careers=4,espionage=4,memory=6,autonomy=6,colour=4,jev=60 },
    { name="GENEROUS", hour=250000, fire=36,reports=24,plans=30,councils=12,news=6,voices=12,
      diplomacy=8,governors=24,economy=10,careers=6,espionage=8,memory=12,autonomy=12,colour=8,jev=120 },
    { name="NO LIMIT", hour=0, fire=99,reports=99,plans=99,councils=99,news=99,voices=99,
      diplomacy=99,governors=99,economy=99,careers=99,espionage=99,memory=99,autonomy=99,colour=99,jev=99 },
}
local LIMIT = {
    fire={floor=0,gap=0,cont=1}, reports={floor=.05,gap=0,cont=1},
    plans={floor=.10,gap=20,cont=1}, councils={floor=.10,gap=60,cont=1,min=true},
    news={floor=.15,gap=120,cont=0,min=true}, voices={floor=.20,gap=15,cont=0},
    diplomacy={floor=.20,gap=30,cont=1}, governors={floor=.25,gap=20,cont=1},
    economy={floor=.25,gap=30,cont=4}, careers={floor=.30,gap=60,cont=2},
    espionage={floor=.30,gap=60,cont=1}, memory={floor=.35,gap=10,cont=0},
    autonomy={floor=.40,gap=0,cont=0}, colour={floor=.45,gap=15,cont=1},
    jev={floor=0,gap=0,cont=0},
}
A.LLM_LIMIT = LIMIT
A._llmGov = A._llmGov or { play=0, reserve=25000, debt=0, buckets={}, slots={},
    tickets={}, roots={}, nextId=0, waits={}, served={}, turns={},
    ready=false, dirty=false, atR=rnow(), atG=gnow(), activity=rnow(), away=false,
    cap=50000, saveSeq=0, denied={}, lastLog=0 }
local G = A._llmGov
local function finite(v) return type(v)=="number" and v==v and v<math.huge and v>-math.huge end
local function hourCap()
    return math.max(0,num(A.LLM_BUDGET.HOUR))
end
local function byCalls(cat) return (A.LLM_CAT[cat] or {}).calls==true end
local function burst(cat,r) return (cat=="fire" or byCalls(cat)) and r or math.max(1,math.ceil(r/3)) end
local function pending(t) return t and G.tickets[t.id]==t and not t.finished end
local function worldPending()
    local n=0
    for _,t in pairs(G.tickets) do if t.led=="world" then n=n+math.max(num(t.reserved),num(t.spent)) end end
    return n
end
function A.LlmRate(cat)
    local r=num((A.LLM_BUDGET.RATE or {})[cat])
    if G.away and r>0 then
        local awayRate
        if num(A.LLM_BUDGET.AWAY)==1 then awayRate=num(A.LLM_PROFILES[1][cat])
        elseif cat=="councils" or cat=="news" then awayRate=1
        elseif cat=="fire" then awayRate=8
        elseif byCalls(cat) then awayRate=num(A.LLM_PROFILES[1][cat]) else awayRate=0 end
        -- Away must never re-enable a held row or raise a lower chosen rate.
        r=math.min(r,awayRate)
    end
    return r
end
-- 1214: a row the player left on is not "held in SETTINGS" when it only waits for them to come back
function A.LlmHeldWhy(cat)
    if G.away and num((A.LLM_BUDGET.RATE or {})[cat])>0 then return "it waits while the commander is away" end
    return "this category is held in SETTINGS"
end
function A.BudgetActivity(source)
    G.activity=rnow()
    G.activityTouched=true
    if G.away then
        G.away=false;G.dirty=true
        log("AIC LLM ACTIVE - "..tostring(source or "player activity").."; chosen profile resumes")
    end
end
function A.BudgetSummary()
    local p=A.LLM_PROFILES[num(A.LLM_BUDGET.PROFILE)] or A.LLM_PROFILES[2]
    local h=A.LlmHour and A.LlmHour() or {}
    local talk=h['@talk'] or {}
    local used=A.BudgetWindowUsed and A.BudgetWindowUsed() or 0
    local state=S.denied and (' '..S.denied.reason..'.') or S.exhausted and ' SERVICE ACCOUNT SPENT.'
        or (G.ioFailed and ' Usage record unavailable; finite world thinking waits.'
        or (not G.ready and ' Usage record loading; finite world thinking waits.' or ''))
    return p.name..(G.away and ' - AWAY' or '')..': world '..math.floor(used)
        ..' tokens charged or reserved in the credited real hour; allowance '
        ..(hourCap()>0 and tostring(hourCap()) or 'NO LIMIT')
        ..'; your talk '..math.floor(num(talk.pt)+num(talk.ct))
        ..' tokens this real hour. Estimates are marked ~ in DEBUG.'..state
end
function A.BudgetWindowUsed()
    local oldest=math.floor((G.play-3600)/60)
    local n=worldPending()
    for m,v in pairs(G.slots) do if num(m)>=oldest then n=n+num(v) end end
    return n
end
function A.BudgetClockTick()
    local rt,gt=rnow(),gnow()
    local dr,dg=rt-num(G.atR),gt-num(G.atG)
    local dt=math.max(0,math.min(60,dr,dg))
    G.atR,G.atG=rt,gt
    G.play=G.play+dt
    G.seta=(dr>0 and dg>=0) and dg/dr or G.seta
    local away=num(A.LLM_BUDGET.AWAY)
    local after=away==3 and 600 or 1200
    if away>0 and rt-num(G.activity)>=after and not G.away then
        G.away=true;G.dirty=true
        log("AIC LLM AWAY - "..(away==1 and "FRUGAL" or "QUIET").." after "..after.." real s without recorded activity")
    elseif away==0 and G.away then G.away=false;G.dirty=true end
    local cap=hourCap()/2
    if cap~=num(G.cap) then
        G.reserve=cap>0 and math.min(cap,math.max(0,num(G.reserve))) or 0
        G.cap=cap;G.dirty=true
    end
    if cap>0 and dt>0 then
        local refill=hourCap()*dt/3600
        local pay=math.min(num(G.debt),refill)
        G.debt=math.max(0,num(G.debt)-pay)
        G.reserve=math.min(cap,num(G.reserve)+refill-pay)
    end
    for cat in pairs(LIMIT) do
        local r=A.LlmRate(cat)
        local b=G.buckets[cat]
        if not b then b={tok=r>0 and r~=99 and burst(cat,r)/2 or 0,last=-1e9};G.buckets[cat]=b end
        local capB=r>0 and r~=99 and burst(cat,r) or 0
        b.tok=math.min(capB,math.max(0,num(b.tok))+(r>0 and r~=99 and r*dt/3600 or 0))
        b.rate=r;b.burst=capB
        if r<=0 and G.watch and G.watch[cat] then G.watch[cat].since=nil end
    end
    local oldest=math.floor((G.play-3600)/60)
    for m in pairs(G.slots) do if num(m)<oldest then G.slots[m]=nil end end
    for id,t in pairs(G.tickets) do
        if t.led=="world" and not t.started and not t.submitted and rt-num(t.at)>60 then
            if A.LlmRelease then A.LlmRelease(t,"unused ticket expired") end
        end
    end
    local liveRoots={}
    for _,t in pairs(G.tickets) do
        liveRoots[t.id]=true
        if t.root then liveRoots[t.root.id]=true end
    end
    for id,t in pairs(G.roots) do
        if not liveRoots[id] then
            local ref=t.root and t.root.lastAt or t.lastAt or t.at
            if rt-num(ref)>600 then G.roots[id]=nil end
        end
    end
    for id,t in pairs(G.turns) do if rt-num(t.at)>600 then G.turns[id]=nil end end
    if dt>0 then G.dirty=true;G.dirtyAt=G.dirtyAt or rt end
    return dt
end
local function persist()
    G.dirty=true;G.dirtyAt=G.dirtyAt or rnow()
    if A._budgetPersistPaced==true then return not G.ioFailed end
    if type(A.BudgetPersist)~="function" then return false end
    local ok,yes=pcall(A.BudgetPersist)
    if not ok or yes~=true then G.ioFailed=true;return false end
    G.ioFailed=nil;return true
end
local guest=false   -- 1220: this request is another realm's captain asking on the fire line (set by BudgetAdmit on every call)
local function denied(cat,what,why)
    what=tostring(what or cat)
    if guest then   -- turned away without a place in the line: it never stands before one of the player's officers
        G.denied[cat]=num(G.denied[cat])+1
        return {cat=cat,held=why,what=what}
    end
    local w=G.waits[cat] or {};G.waits[cat]=w
    local rt=rnow();local prev=w[what]
    w[what]={since=prev and prev.since or rt,seen=rt}
    G.denied[cat]=num(G.denied[cat])+1
    if A.BudgetDemandSeen then A.BudgetDemandSeen(cat)end
    return {cat=cat,held=why,what=what}
end
local function fair(cat,what)
    local rt,first=rnow(),nil
    -- 1218 (live 1217): a fight is decided in seconds. One caller held once and never back kept its place for 120 s and every
    -- other officer under fire was refused behind it; a place in the fire line is kept only by asking again within 15 s
    local keep=(cat=="fire") and 15 or 120
    for k,v in pairs(G.waits[cat] or {}) do
        if rt-num(v.seen)>keep then G.waits[cat][k]=nil
        elseif not first or num(v.since)<num(first.since) or (v.since==first.since and k<first.what) then
            first={what=k,since=v.since}
        end
    end
    return not first or first.what==what
end
function A.BudgetWaitCancel(cat,what)
    if G.waits[cat] then G.waits[cat][tostring(what)]=nil end
end
local function sentCompletion(o)
    if type(o)~="table" then return 0 end
    if type(o._ordersStep)=="table" and type(o._ordersStep.body)=="table" then
        return math.max(0,num(o._ordersStep.body.max_tokens))
    end
    local m=math.max(0,num(o.max_tokens))
    if m<=0 then return 0 end
    if A.LlmRoom then
        local room=A.LlmRoom(m,A.LLM_ROOM)
        if room~=nil then return math.max(0,num(room)) end
        return math.min(16000,math.floor(m*4))
    end
    local mode=A.LLM_ROOM==nil and 4 or num(A.LLM_ROOM)
    if mode==1 then return math.floor(m) end
    return math.min(16000,math.floor(m*(mode>0 and mode or 4)))
end
local function estimate(cat,o)
    local c=A.LLM_CAT[cat] or {}
    return math.max(1,num(o and o.estimate)>0 and num(o.estimate) or (num(c.ptok)+sentCompletion(o)))
end
local function enough(cat,e,isMin)
    local h=hourCap()
    if h<=0 then return true end
    if num(G.debt)>0 then return false,"earlier replies used the allowance" end
    if num(G.reserve)<e then return false,"the galaxy's allowance is spent" end
    if num(A.LLM_BUDGET.WINDOW)==1 and A.BudgetWindowUsed()+e>h then return false,"the rolling hour's allowance is spent" end
    if not isMin and num(G.reserve)-e<num(G.cap)*num((LIMIT[cat] or {}).floor) then return false,"keeping the reserve for higher priority work" end
    return true
end
function A.BudgetNewTicket(cat,o,led,owed)
    o=type(o)=="table" and o or {}
    G.nextId=G.nextId+1
    local id=tostring(G.nextId)
    local t={id=id,cat=cat,led=led or "world",owed=owed,at=rnow(),minute=math.floor(G.play/60),
             what=tostring(o.what or cat),offer=o.offer,reserved=0,spent=0,started=false,cont=0}
    t.root=t
    G.tickets[id]=t;G.roots[id]=t
    return t
end
function A.BudgetAdmit(cat,o)
    o=type(o)=="table" and o or {}
    A.BudgetClockTick()
    guest=cat=="fire" and o.guest==true
    local c=A.LLM_CAT[cat];local what=tostring(o.what or cat)
    if not c or c.exempt then return A.BudgetNewTicket(cat,o,(c and c.exempt) and "talk" or "world") end
    local r=A.LlmRate(cat);local lim=LIMIT[cat] or {};local b=G.buckets[cat]
    local parent=o.ticket
    if parent then
        if type(parent)~="table" or type(parent.root)~="table" or parent.cat~=cat
            or G.roots[parent.id or ""]~=parent or G.roots[parent.root.id or ""]~=parent.root then
            return denied(cat,what,"ticket does not belong to this category or run")
        end
        if pending(parent) and not parent.started then return parent end
        if pending(parent) and parent._jevFallback then
            if r <= 0 or (not G.ready and not (r == 99 and hourCap() == 0)) or (G.ioFailed and hourCap() > 0) then
                A.BudgetFinish(parent)
                return denied(cat, what, (r <= 0 and A.LlmHeldWhy(cat))
                    or (G.ioFailed and "the usage ledger cannot keep the charge") or "the usage ledger is not ready")
            end
            return parent
        end
        if not parent.finished or not parent.started or not parent.answered then
            return denied(cat,what,"the earlier call did not complete a sitting")
        end
        local root=parent.root
        local since=num(root.lastAt or root.at)
        if num(root.cont)>=num(lim.cont) or rnow()-since>600 then return denied(cat,what,"the sitting's continuations are spent") end
    end
    local continuing=parent~=nil
    if continuing and parent.led=="talk" then
        local t=A.BudgetNewTicket(cat,o,"talk",parent.owed)
        t.root=parent.root;t.root.cont=num(t.root.cont)+1;t.lane=parent.lane;t.offer=parent.offer
        return t
    end
    local calls=byCalls(cat)
    if not calls and not G.ready and not (r==99 and hourCap()==0) then return denied(cat,what,"the usage ledger is not ready") end
    if not calls and G.ioFailed and hourCap()>0 then return denied(cat,what,"the usage ledger cannot keep the charge") end
    if r<=0 then return denied(cat,what,A.LlmHeldWhy(cat)) end
    if not continuing then
        if not calls and not fair(cat,what) then return denied(cat,what,"another's turn") end
        if r~=99 and num(b.tok)<1 then return denied(cat,what,"its calls for the hour are spent") end
        -- 1220 (live 1219: OMY-406 under fire waited 34 s): captains of other realms took every call as it came in. The last
        -- third of the fire allowance is for the player's own officers
        if guest and r~=99 and num(b.tok)<1+math.floor(num(b.burst)/3) then return denied(cat,what,"the rest is kept for the player's own officers") end
        if r~=99 and rnow()-num(b.last)<num(lim.gap) then return denied(cat,what,"waiting between calls") end
        if cat=="plans" and o.kind=="quiet" and r~=99 and num(b.tok)<num(b.burst)/2 then
            return denied(cat,what,"keeping reviews for changed plans")
        end
    end
    local q=0
    if A.BgAdmitState then local bg,fg,depth=A.BgAdmitState();q=depth end
    if not continuing and not calls and num(q)>=40 then return denied(cat,what,"the line is busy") end
    local isMin=lim.min and (G.served[cat]==nil or G.play-num(G.served[cat])>=3600)
    for _,t in pairs(G.tickets) do if t.cat==cat and t.minimum then isMin=false;break end end
    local e=(hourCap()>0 and not calls) and estimate(cat,o) or 0
    local yes,why=true,nil
    if not calls then yes,why=enough(cat,e,isMin) end
    if not yes then return denied(cat,what,why) end
    local t=A.BudgetNewTicket(cat,o,"world")
    t.calls=calls or nil
    t.minimum=isMin;t.reserved=e;t.bucketTaken=not continuing and r~=99
    t.priorLast=b.last
    if t.bucketTaken then b.tok=b.tok-1 end
    if not continuing then b.last=rnow() end
    if continuing then t.root=parent.root;t.root.cont=num(t.root.cont)+1 end
    G.reserve=num(G.reserve)-e
    if not calls and (e>0 or t.bucketTaken) and not persist() then
        if t.bucketTaken then b.tok=math.min(b.burst,b.tok+1) end
        b.last=t.priorLast;G.reserve=G.reserve+e;G.tickets[t.id]=nil;G.roots[t.id]=nil
        if continuing then t.root.cont=math.max(0,t.root.cont-1) end
        return denied(cat,what,"the usage ledger could not keep the charge")
    end
    if G.waits[cat] and not o.keepTurn then G.waits[cat][what]=nil end
    t.lane=c.lane
    return t
end
function A.LlmRelease(t,why)
    if not pending(t) or t.started then return false end
    local b=G.buckets[t.cat]
    if t.bucketTaken and b then
        b.tok=math.min(num(b.burst),num(b.tok)+1)
        if b.last==t.at then b.last=t.priorLast end
    end
    if t.led=="world" then G.reserve=math.min(num(G.cap),num(G.reserve)+num(t.reserved)) end
    t.finished=true;G.tickets[t.id]=nil
    if not t.calls then persist() end
    return true
end
function A.BudgetFit(t,messages,o)
    if not pending(t) then return false,"ticket expired before dispatch" end
    if t.led~="world" or not A.LLM_CAT[t.cat] or hourCap()<=0 then return true end
    local chars=0
    for _,m in ipairs(type(messages)=="table" and messages or {}) do chars=chars+#tostring(m.content or "") end
    local comp=sentCompletion(o)
    local need=math.ceil(chars/4)+comp
    local extra=math.max(0,need-num(t.reserved))
    local yes,why=enough(t.cat,extra,t.minimum)
    if not yes then if t.started then A.BudgetFinish(t) else A.LlmRelease(t,"assembled prompt does not fit") end;return false,why end
    if extra>0 then
        G.reserve=G.reserve-extra;t.reserved=t.reserved+extra
        if not persist() then if t.started then A.BudgetFinish(t) else A.LlmRelease(t,"charge not stored") end;return false,"the usage ledger could not keep the charge" end
    end
    t._fitCap=comp>0 and comp or nil
    return true
end
function A.BudgetStart(t)
    if not pending(t) then return false end
    if t.led=="world" then
        A.BudgetClockTick()
        if not pending(t) then return false end
        -- A reservation starts at admission; its rolling-hour charge starts at dispatch.
        t.minute=math.floor(G.play/60)
    end
    local wasStarted=t.started
    t.started=true
    t._jevFallback=nil
    if t.led=="world" and not t.calls and (num(t.reserved)>0 or t.bucketTaken) and not persist() then
        if wasStarted then
            A.BudgetFinish(t)
        else
            t.started=false
            A.LlmRelease(t,"dispatch charge not stored")
        end
        return false
    end
    if t.led=="world" and A.BudgetDemandStarted and not t.demandStarted then
        t.demandStarted=true;A.BudgetDemandStarted(t.cat)
    end
    local now=rnow()
    t.lastAt=now
    if t.root then t.root.lastAt=now end
    return true
end
function A.BudgetCharge(t,n,kind)
    if not pending(t) then return end
    if t.led=="world" and not t.calls then t.spent=num(t.spent)+math.max(0,num(n)) end
    if kind=="call" or kind=="embed" then
        t.answered=true
        if t.owed=="O2" then
            local s=A._stratSt;local o=s and s.owed and s.owed[t.what]
            if o and o.id==t.offer then
                o.sat=true
                if A.StratSaveSt then A.StratSaveSt()end
            end
        end
    end
end
function A.BudgetFinish(t)
    if not pending(t) then return false end
    if not t.started then return A.LlmRelease(t,"not sent") end
    if t.led=="world" then
        if hourCap()>0 then
            local balance=num(G.reserve)+num(t.reserved)-num(t.spent)
            if balance<0 then G.debt=num(G.debt)-balance;balance=0 end
            G.reserve=math.min(num(G.cap),balance)
        end
        local key=tostring(t.minute)
        G.slots[key]=num(G.slots[key])+num(t.spent)
        if t.answered and not t.calls then G.served[t.cat]=G.play end
    end
    if t.answered then
        local now=rnow()
        t.lastAt=now
        if t.root then t.root.lastAt=now end
    end
    t.finished=true;G.tickets[t.id]=nil
    if not t.calls then persist() end
    return true
end
function A.BudgetRecordPlayerTurn(id)
    id=tostring(id or "")
    if id=="" then return false end
    G.turns[id]=G.turns[id] or {at=rnow(),n=0}
    return true
end
function A.BudgetNewPlayerTurn()
    G.turnSeq=num(G.turnSeq)+1
    local id=string.format('%.3f',rnow())..':'..G.turnSeq
    A.BudgetRecordPlayerTurn(id)
    if A.BudgetTurnMeter then A.BudgetTurnMeter()end
    A.BudgetActivity('conversation turn')
    return id
end
function A.BudgetOwedValid(origin,o,cat)
    if origin=="O3" then return cat=="reports" end
    if origin=="O2" then
        local st=A._stratSt;local f=st and st.owed and st.owed[tostring(o.what or "")]
        return cat=="councils" and f and type(f.id)=="string" and f.id~="" and not f.sat and f.id==tostring(o.offer or "")
    end
    if origin~="O1" or cat~="plans" or o.org~="player" then return false end
    local turn=G.turns[tostring(o.turn or "")]
    if not turn or rnow()-num(turn.at)>600 or num(turn.n)>=6 then return false end
    turn.n=num(turn.n)+1
    G.dirty=true;if G.ready then persist()end
    return true
end


local function add(dst, src)
    for k, v in pairs(src or {}) do if type(v) == "number" then dst[k] = num(dst[k]) + v end end
end
local function stat(t, k) t[k] = t[k] or blank(); return t[k] end
local function minute(now) return math.floor((now or rnow()) / 60) end
local function slot(now)
    local m = minute(now)
    local last = M.slots[#M.slots]
    if last and last.m == m then return last end
    local s = { m = m, c = {} }
    M.slots[#M.slots + 1] = s
    while #M.slots > 0 and M.slots[1].m < m - 60 do table.remove(M.slots, 1) end
    return s
end
local function bump(cat, led, d)
    add(stat(M.sess, cat), d); add(stat(M.camp, cat), d)
    if led == "talk" or led == "world" then add(stat(M.sessLed, led), d); add(stat(M.campLed, led), d) end
    local s = slot()
    add(stat(s.c, cat), d)
    if led == "talk" or led == "world" then add(stat(s.c, "@" .. led), d) end
    M.dirty = true
end

-- ---------------------------------------------------------------- usage: the five backends' shapes -> { pt, ct, ... }
-- Player2 / KoboldCpp: plain prompt/completion; OpenRouter: + cost, prompt_tokens_details.cached_tokens,
-- completion_tokens_details.reasoning_tokens; DeepSeek: prompt_cache_hit_tokens; Ollama: cached_tokens. nil = none reported.
function A.LlmNormUsage(u)
    if type(u) ~= "table" then return nil end
    local pt, ct, tt = tonumber(u.prompt_tokens), tonumber(u.completion_tokens), tonumber(u.total_tokens)
    if not pt and not ct then
        if not tt then return nil end
        pt, ct = tt, 0
    end
    pt = pt or math.max(0, num(tt) - num(ct))
    ct = ct or math.max(0, num(tt) - pt)
    local cached = (type(u.prompt_tokens_details) == "table" and tonumber(u.prompt_tokens_details.cached_tokens))
        or tonumber(u.prompt_cache_hit_tokens) or tonumber(u.cached_tokens)
    local reasoning = type(u.completion_tokens_details) == "table" and tonumber(u.completion_tokens_details.reasoning_tokens) or nil
    return { pt = pt, ct = ct, cached = cached, reasoning = reasoning, cost = tonumber(u.cost) }
end

-- ---------------------------------------------------------------- the meter: one record per request (or embedding, or hold)
-- ev = { cat, led, kind = call|bounce|fail|embed|held, try, jr (a JSON-mode re-send), usage, pchars, rchars, why, est }
-- A request with no usage block is counted at chars/4 (prompt) and chars/4 (reply), marked estimated. A bounce is charged an
-- estimated prompt (spec R10: until a probe proves Player2 does not bill it). A failed request carries its usage if any; a
-- timeout is charged its estimated prompt (it may have been billed); a refusal by the service or a transport error, nothing.
function A.LlmMeter(ev)
    if type(ev) ~= "table" then return end
    local cat = (A.LLM_CAT[ev.cat] and ev.cat) or "untagged"
    local led = (ev.led == "talk") and "talk" or "world"
    local d = blank()
    local kind = tostring(ev.kind or "call")
    if kind == "held" then
        d.h = 1
        bump(cat, led, d)
        if A.BudgetMeter then A.BudgetMeter(cat,led,d,ev) end
        return
    end
    local first = num(ev.try) == 0 and not ev.jr
    if kind == "embed" or ev.emb then d.e = 1
    elseif first then d.n = 1
    else d.r = 1 end
    if kind == "bounce" then d.b = 1 end
    -- #906 S1 fix (reviews E11/L6): the last bounce of a call is a bounce (counted, charged its estimate) AND the call's failure
    if kind == "fail" or ev.final then
        d.f = 1
        local why = tostring(ev.why or "?")
        M.fault[why] = num(M.fault[why]) + 1
        M.campFault[why] = num(M.campFault[why]) + 1
    end
    local u = A.LlmNormUsage(ev.usage)
    if u then
        d.pt, d.ct = u.pt, u.ct
    elseif kind == "call" or kind == "embed" or kind == "bounce" or (kind == "fail" and (ev.why == "timeout" or ev.why == "empty" or ev.why == "badjson")) then
        d.pt = math.ceil(num(ev.pchars) / 4)
        d.ct = (kind == "bounce" or ev.why == "timeout") and 0 or math.ceil(num(ev.rchars) / 4)
        d.es = d.pt + d.ct
    end
    bump(cat, led, d)
    if A.BudgetMeter then A.BudgetMeter(cat,led,d,ev) end
end
local function tok(st) return num(st.pt) + num(st.ct) end
local function short(n)
    n = num(n)
    if n >= 1e6 then return string.format("%.2fM", n / 1e6) end
    if n >= 1e3 then return string.format("%.1fK", n / 1e3) end
    return tostring(math.floor(n))
end
local function cell(st) return tostring(num(st.n) + num(st.e)) .. "/" .. short(tok(st)) .. ((num(st.es) > 0) and "~" or "") end

-- the rolling real hour: the sum of the one-minute slots that overlap the last 60 minutes (per category, and per ledger as
-- "@talk"/"@world"; the oldest slot may begin up to a minute before the hour)
function A.LlmHour(now)
    local m0 = minute(num(now or rnow()) - 3600)
    local out = {}
    for _, s in ipairs(M.slots) do
        -- a slot restored from the card is a quarter-hour bucket (w = 15): it counts while any minute of it is in the hour
        if s.m + num(s.w or 1) - 1 >= m0 then for k, st in pairs(s.c) do add(stat(out, k), st) end end
    end
    return out
end
-- live 2026-11-08 (Ken read THINKING's last real hour as "never fires"): the campaign's own totals per category (the card keeps
-- them across loads) - read only, for DEBUG > THINKING's THIS CAMPAIGN column
function A.LlmCampaign() return M.camp end
-- "AIC LLM hour: councils 6/14.2K news 4/9.1K~ | world 10/23.3K talk 1/12.1K | retries 0 bounces 0 held 0 failed 0 untagged 0"
-- (calls/tokens; ~ = some of it estimated: the service reported no usage)
function A.LlmHourLine(now)
    local h = A.LlmHour(now)
    local parts, tot = {}, blank()
    for _, c in ipairs(A.LLM_CAT_ORDER) do
        local st = h[c]
        if st and (num(st.n) + num(st.e) + num(st.r) + num(st.h)) > 0 then parts[#parts + 1] = c .. " " .. cell(st) end
    end
    if h.untagged then parts[#parts + 1] = "untagged " .. cell(h.untagged) end
    for k, st in pairs(h) do if k:sub(1, 1) ~= "@" then add(tot, st) end end
    return "AIC LLM hour: " .. ((#parts > 0) and table.concat(parts, " ") or "no calls")
        .. " | world " .. cell(h["@world"] or blank()) .. " talk " .. cell(h["@talk"] or blank())
        .. " | retries " .. num(tot.r) .. " bounces " .. num(tot.b) .. " held " .. num(tot.h) .. " failed " .. num(tot.f)
        .. " untagged " .. num((h.untagged or {}).n) + num((h.untagged or {}).r)
end
function A.LlmSessionLine(now)
    local w, t = M.sessLed.world, M.sessLed.talk
    local cw, ct = M.campLed.world, M.campLed.talk
    local hrs = (num(now or rnow()) - num(M.t0)) / 3600
    local faults = {}
    for k, v in pairs(M.fault) do faults[#faults + 1] = k .. " " .. v end
    table.sort(faults)
    -- #906 S1 fix (review L13): the UI reloads on every load, so the session is "since the last load" - said so
    return "AIC LLM session: since the last load " .. string.format("%.1f", math.max(0, hrs)) .. " real h, world " .. cell(w) .. " talk " .. cell(t)
        .. ", retries " .. (num(w.r) + num(t.r)) .. ", held " .. (num(w.h) + num(t.h)) .. ", untagged " .. num(M.untag.n)
        .. (#faults > 0 and (", faults " .. table.concat(faults, " ")) or "")
        .. " | campaign world " .. cell(cw) .. " talk " .. cell(ct) .. " since game " .. math.floor(num(M.since))
end

-- ---------------------------------------------------------------- admission (S1: the budget refuses nothing)
local function siteOf()
    local ok, tb = pcall(function() return debug and debug.traceback and debug.traceback("", 2) end)
    local out = {}
    if ok and type(tb) == "string" then
        for f, l in tb:gmatch("(aic_[%w_]+%.lua)[^:\n]*:(%d+)") do
            if f ~= "aic_budget.lua" and #out < 3 then out[#out + 1] = f .. ":" .. l end
        end
    end
    return (#out > 0) and table.concat(out, "<") or "?"
end
local function untagged(cat)
    M.untag.n = M.untag.n + 1
    M.campUntag = num(M.campUntag) + 1
    local site = siteOf()
    local key = tostring(cat) .. "@" .. site
    if not M.untag.sites[key] then
        M.untag.sites[key] = true
        log("AIC LLM UNTAGGED call - category '" .. tostring(cat) .. "' is not one the meter knows (from " .. site
            .. "). It runs, counted as untagged; every call site must name its category.")
    end
end
-- a refusal: counted, logged (the first per category and reason in 60 real s in full, then a count)
local function held(cat, why)
    A.LlmMeter({ cat = cat, led = "world", kind = "held" })
    local now, k = rnow(), cat .. "|" .. why
    local h = M.heldLog[k]
    if not h or now - h.t >= 60 then
        if h and h.n > 0 then log("AIC LLM HELD " .. cat .. " x" .. h.n .. " more in the last 60 s - " .. why) end
        log("AIC LLM HELD " .. cat .. " - " .. why .. " (nothing is decided for it; it is asked again later)")
        M.heldLog[k] = { t = now, n = 0 }
    else
        h.n = h.n + 1
    end
    return { cat = cat, held = why }
end
local function accountHold()
    return S.denied or S.exhausted
end
local function accountReason(hold)
    return (hold and hold.reason) or "the service account is spent"
end

-- -> a ticket { cat, led = talk|world, lane, owed, park, wait, probe } or { cat, held = why }
function A.LlmAllow(cat,o)
    o=type(o)=="table" and o or {}
    local c=A.LLM_CAT[cat];local tag=cat
    if not c then untagged(cat);tag="untagged" end
    local now=rnow()
    local t
    if o.ticket then
        t=A.BudgetAdmit(cat,o)
        if t.held then return held(tag,t.held) end
    elseif c and c.exempt then
        t=A.BudgetNewTicket(cat,o,"talk")
    elseif c and o.owed and A.BudgetOwedValid(o.owed,o,cat) then
        t=A.BudgetNewTicket(cat,o,"talk",o.owed)
    end
    local hold = accountHold()
    if t and t.led=="talk" then
        t.lane=(c and c.exempt) and c.lane or "bg"
        if not (c and c.exempt) then
            t.park=hold or nil
            t.wait=num(S.pauseUntil)>now and num(S.pauseUntil)-now or nil
        end
        return t
    end
    local function refuse(why)
        if t then if t.started then A.BudgetFinish(t) else A.LlmRelease(t,why) end end
        return held(tag,why)
    end
    if hold and not (t and t.probe) and (not c or o.kind=="embed" or now<num(S.probeAt)) then
        return refuse(accountReason(hold))
    end
    if num(S.pauseUntil)>now then return refuse("the service asked us to wait") end
    if not t then t=A.BudgetAdmit(cat,o) end
    if t.held then return held(tag,t.held) end
    t.cat=tag;t.lane=c and c.lane or nil
    if hold then
        S.probeAt=now+A.LLM_SVC.probeAfter;t.probe=true
        log("AIC LLM SERVICE probe - one "..cat.." call let through to see whether the account has cleared")
    end
    return t
end
-- #906 S1 fix (reviews E2/L1, E6): the service's no and a call's age are checked again when a queued call is SENT. A 402 or a
-- 429 that arrives while calls wait must not let every one of them through into it (8 queued calls were sent into one 429 pause,
-- each answer freeing the slot for the next), and a call that waited past its category's ttl carries stale facts.
-- (o = the call's opts as the door left them, gt = the game second it was queued) -> nil (send it), "park" (owed work while the
-- account is spent: kept, re-queued when it clears), a number (owed work in a 429 pause: re-queued after that many real s) or a
-- held reason (the galaxy's own call: its caller's held path runs; counted and logged as a hold)
function A.LlmAtDispatch(o, gt)
    o = (type(o) == "table") and o or {}
    local cat = tostring(o._cat or o.cat or "untagged")
    local c = A.LLM_CAT[cat]
    local ticket=o._ticket
    if ticket and not pending(ticket) then return held(cat,"unused ticket expired before dispatch").held end
    if c and c.exempt then return nil end   -- conversation can still try and carries its own relay line
    local now = rnow()
    local hold = accountHold()
    if o.owed then
        if hold then return "park" end
        if num(S.pauseUntil) > now then return math.max(1, num(S.pauseUntil) - now) end
        return nil
    end
    if c and ticket and ticket.led=="world" and A.LlmRate(cat)<=0 then
        return held(cat, A.LlmHeldWhy(cat)).held
    end
    if hold and not o._probe then return held(cat, accountReason(hold)).held end
    if num(S.pauseUntil) > now and not o._probe then return held(cat, "the service asked us to wait").held end
    local ttl = c and tonumber(c.ttl)
    if ttl and tonumber(gt) then
        local age = gnow() - tonumber(gt)
        if age > ttl then return held(cat, "lapsed - it waited longer than its " .. ttl .. " game s (its facts went stale)").held end
    end
    return nil
end
-- #906 S1 fix (review E13): how long (real s) before one of the galaxy's own calls could be admitted - 0 = now. While the
-- account is spent it is the time to the next probe; in a 429 pause the time to its end. A scheduler that would only be refused
-- (the councils, boards and after-action reviews) waits instead of releasing, restoring and storing its state every minute.
function A.LlmServiceWait()
    local now = rnow()
    if accountHold() then return math.max(0, num(S.probeAt) - now) end
    if num(S.pauseUntil) > now then return num(S.pauseUntil) - now end
    return 0
end
-- S2 owns LlmRelease above.
-- the door overruled a site's lane (once per category)
function A.LlmLaneNote(cat, lane)
    cat = tostring(cat)
    if M.laneSaid[cat] then return end
    M.laneSaid[cat] = true
    log("AIC LLM LANE " .. cat .. " asked for another lane - it runs on " .. tostring(lane) .. " (the category picks the lane)")
end

-- ---------------------------------------------------------------- the service: 402 / 429 / answering again
local SERVICE = { player2 = "Player2", ollama = "Ollama server", koboldcpp = "KoboldCpp server", custom = "your own server", openrouter = "OpenRouter", deepseek = "DeepSeek" }
function A.LlmServiceName(p)
    if not p then p = (A.ActiveBackend and (A.ActiveBackend() or {}).provider) or A.backendProvider end
    return SERVICE[tostring(p)] or tostring(p or "conversation service")
end
-- the words the player reads when the SERVICE says no (never for a budget hold); nil = not a service refusal
function A.LlmRelayText(err, provider)
    err = tostring(err or "")
    -- LOCAL-WAIT-1: the player's own server says what went wrong in its own terms (too little room, too slow) - aic_local.lua
    if A.LocalRelayText then local okL, lt = pcall(A.LocalRelayText, err); if okL and lt then return lt end end
    if err:find("(OpenRouter key refused)", 1, true) then
        return "[COMMS RELAY] OpenRouter refused the saved key. Check it in SETTINGS > OTHER > CONNECTION and hail again."
    end
    if err:find("(OpenRouter limit refused)", 1, true) then
        return "[COMMS RELAY] OpenRouter is holding calls at an account spending limit. Check the limit or wait for it to reset."
    end
    if err:find("(OpenRouter request refused)", 1, true) then
        return "[COMMS RELAY] OpenRouter refused this request. Check access to the selected model and any request restrictions."
    end
    if err:find("402", 1, true) then
        return "[COMMS RELAY] No answer - the " .. A.LlmServiceName(provider) .. " account is out of credit. Nothing gets through until it is topped up."
    end
    if err:find("429", 1, true) then return "[COMMS RELAY] The line is jammed. Say it again in a moment." end
    -- P2-BOUNCE-1 (contract with Codex 2026-11-16): sendNow tags a conversation call that Player2's own service turned away on
    -- every try (live 677: 59% of calls bounced, one turn lost all 7) - say whose side it is on, not "No answer came through"
    if err:find("(Player2 upstream bounce)", 1, true) then
        return "[COMMS RELAY] The Player2 service kept turning the call away. Say it again in a moment."
    end
    -- CODEX AGENT-WAYS GH137: name the failed upstream service without echoing the provider's response.
    if err:find("(Player2 service error)", 1, true) then
        return "[COMMS RELAY] The Player2 service couldn't answer this call. Check Player2 and hail again."
    end
    return nil
end
local function relay(text)
    if not AddUITriggeredEvent then return end
    pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = "COMMS RELAY", body = text, sender = "Comms relay",
        priority = "high", cmdid = "" }) end)
end
function A.LlmOn402(provider)
    local now = rnow()
    S.probeAt = now + A.LLM_SVC.probeAfter
    local name = A.LlmServiceName(provider)
    if S.exhausted then
        log("AIC LLM SERVICE still out of credit (" .. name .. ") - the galaxy's own thinking stays held; next probe in " .. A.LLM_SVC.probeAfter .. " real s")
        return
    end
    S.exhausted = { provider = tostring(provider or ""), at = now }
    log("AIC LLM SERVICE 402 - the " .. name .. " account is out of credit: the galaxy's own thinking is held, conversation still tries,"
        .. " owed work waits for the account")
    relay((A.LlmRelayText("402", provider) or ""):gsub("^%[COMMS RELAY%] ", ""))
end
-- A typed account limit can hold a connection. A policy refusal applies to the individual request.
function A.LlmOpenRouterRefusal(status, response)
    local ok, body = pcall(function() return response:getJson() end)
    local failure = ok and type(body) == "table" and body.error
    local meta = type(failure) == "table" and type(failure.metadata) == "table" and failure.metadata or {}
    if status == 401 and not (meta.provider_name or meta.provider_code) then return "key" end
    local limit = meta.limit_source
    if status == 403 and (limit == "openrouter_key_limit" or limit == "openrouter_workspace_budget"
            or limit == "openrouter_guardrail_budget") then return "limit" end
    return "request"
end

function A.LlmOpenRouterCall()
    S.routerCalls = num(S.routerCalls) + 1
    return S.routerCalls
end

function A.LlmOnOpenRouterDenied(kind, serial)
    if not serial or serial <= math.max(num(S.routerReset), num(S.routerOk)) then return false end
    local reason = kind == "key" and "OpenRouter refused the saved key" or "OpenRouter reached an account spending limit"
    local fresh = not S.denied
    S.denied = { reason = reason, after = S.routerCalls }
    S.probeAt = rnow() + A.LLM_SVC.probeAfter
    if fresh then
        log("AIC LLM SERVICE " .. (kind == "key" and "401" or "403") .. " - " .. reason
            .. "; galaxy calls held and owed work kept")
        local text = A.LlmRelayText("(OpenRouter " .. kind .. " refused)")
        relay(text:gsub("^%[COMMS RELAY%] ", ""))
    end
    return true
end

function A.LlmOn429(retryAfter)
    local now = rnow()
    local w = tonumber(retryAfter)
    if not w or w <= 0 then
        -- #906 S1 fix (reviews E2/L1): the backoff doubles once per EPISODE. A 429 that lands while the pause it belongs to is still
        -- running (the requests that were already out, a turn re-sent) is the same episode - three at once set 120 s, not 30
        if not (S.back and num(S.pauseUntil) > now) then
            S.back = math.min(A.LLM_SVC.pauseMax, S.back and (S.back * 2) or A.LLM_SVC.pauseFirst)
        end
        w = S.back
    end
    w = math.min(w, A.LLM_SVC.pauseMax)
    S.pauseUntil = math.max(num(S.pauseUntil), now + w)
    log("AIC LLM SERVICE 429 - the service asked us to wait " .. math.floor(w) .. " real s: the galaxy's own thinking waits")
end
-- the parked owed calls go out; a handler's error is seen (#598b; review L4 - it was swallowed)
local function runParked(p)
    for _, j in ipairs(p) do
        local ok, e = pcall(j.run)
        if not ok then log("an owed call kept for the account raised an error when sent: " .. tostring(e)) end
    end
end
function A.LlmOnOk(provider, serial, completed)
    if serial and serial <= num(S.routerReset) then return end
    local wasDenied = S.denied ~= nil
    if provider == "openrouter" and serial and completed then
        S.routerOk = math.max(num(S.routerOk), serial)
        if S.denied and serial > S.denied.after then S.denied = nil end
    end
    S.back = nil
    if S.denied or not (S.exhausted or wasDenied) then return end
    S.exhausted = nil
    local p = S.parked
    S.parked = {}
    log("AIC LLM SERVICE answering again - the galaxy's own thinking resumes; " .. #p .. " owed call(s) sent")
    runParked(p)
end
-- #906 S1 fix (review E12): the player switched the conversation service - the old one's "spent" and "wait" are not the new
-- one's. The galaxy thinks again at once and the owed calls kept for the old account go to the new one.
function A.LlmServiceReset(why)
    local hold = accountHold()
    local was = hold ~= nil or num(S.pauseUntil) > rnow()
    S.routerReset = num(S.routerCalls)
    S.pauseUntil, S.back = 0, nil
    if not hold then
        if was then log("AIC LLM SERVICE reset (" .. tostring(why) .. ") - the pause is lifted") end
        return
    end
    S.denied, S.exhausted = nil, nil
    local p = S.parked
    S.parked = {}
    log("AIC LLM SERVICE reset (" .. tostring(why) .. ") - the galaxy's own thinking resumes; " .. #p .. " owed call(s) sent")
    runParked(p)
end
-- owed work while the account is spent: kept, sent when it clears (at most parkMax; the oldest beyond it is told held)
function A.LlmPark(run, drop)
    S.parked[#S.parked + 1] = { run = run, drop = drop, t = rnow() }
    while #S.parked > A.LLM_SVC.parkMax do
        local j = table.remove(S.parked, 1)
        log("AIC LLM OWED dropped from the waiting list (more than " .. A.LLM_SVC.parkMax .. " wait for the account)")
        if j.drop then
            local ok, e = pcall(j.drop, "held: " .. accountReason(accountHold()))
            if not ok then log("a dropped owed call's handler raised an error: " .. tostring(e)) end
        end
    end
    log("AIC LLM OWED kept until the account clears (" .. #S.parked .. " waiting)")
end
function A.LlmServiceState() return S end

-- ---------------------------------------------------------------- the poll: refusals, retries, the hourly line, the card
function A.LlmDefer(fn) if type(fn) == "function" then M.defer[#M.defer + 1] = fn end end
function A.LlmRetryLater(fn, delay)
    if type(fn) ~= "function" then return end
    M.later[#M.later + 1] = { at = rnow() + math.max(0, num(delay)), fn = fn }
end
local TOKEN = "aic_llm_meter"
-- #906 S1 fix (review L12): the card stays under the 12,000-byte cap every other card respects (a busy hour of 60 minute slots x 16
-- categories x 9 counts was ~34 KB, written every 5 minutes and appended to the journal each time). Zero counts are left out and
-- the minute slots go into the card as quarter-hour buckets; a reload's hour is exact to the quarter hour.
local BUCKET = 15
local function packStat(st)
    local o = {}
    for k, v in pairs(type(st) == "table" and st or {}) do if type(v) == "number" and v ~= 0 then o[k] = v end end
    return o
end
local function packAll(t)
    local o = {}
    for k, st in pairs(type(t) == "table" and t or {}) do
        local p = packStat(st)
        if next(p) then o[k] = p end
    end
    return o
end
local function packSlots(slots)
    local by, list = {}, {}
    for _, s in ipairs(slots or {}) do
        local m = math.floor(num(s.m) / BUCKET) * BUCKET
        local b = by[m]
        if not b then b = { m = m, w = BUCKET, c = {} }; by[m] = b; list[#list + 1] = b end
        for k, st in pairs(s.c or {}) do add(stat(b.c, k), st) end
    end
    for _, b in ipairs(list) do b.c = packAll(b.c) end
    return list
end
A.LlmPackSlots = packSlots
-- #906 S1 fix (review E10): the wall clock (aic_uix.lua WallNow, UTC seconds) tells a reload in THIS app run from a save written in
-- an earlier one - the real clock alone cannot (a save stamped at real 1800 s by the last run reads as "this run" at 2000 s)
local function wnow()
    local f = A.WallNow
    if type(f) ~= "function" then return nil end
    local ok, t = pcall(f)
    t = ok and tonumber(t) or nil
    if not t or t <= 0 then return nil end
    while t > 1e11 do t = t / 1000 end   -- a clock in milliseconds (or finer) -> seconds
    return t
end
local function save()
    if not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    c.lm = { v = 2, camp = packAll(M.camp), led = packAll(M.campLed), fault = M.campFault, untag = M.campUntag, slots = packSlots(M.slots),
             stamp = rnow(), wall = wnow(), hourAt = M.hourAt, since = M.since }
    A.StoreCard(TOKEN, c)
    M.dirty, M.savedAt = false, rnow()
end
A.LlmSave = save
-- Independent usage state. Two fixed alternating files preserve a previous
-- readable checkpoint; JSON is data, never executable Lua. No credentials or
-- provider user ids are written. No offline/pause/load gap earns credit.
local WALLET_MAX=524288
local function walletHash(s)
    local h=5381
    for i=1,#s do h=(h*33+s:byte(i))%4294967296 end
    return h
end
local function walletIO()
    if type(A._budgetIOOverride)=="function" then return A._budgetIOOverride() end
    local j=A._journal;local h=rawget(_G,"AIC_HTTP")
    if not (j and j.on and j.io and type(j.io.open)=="function" and type(j.path)=="string") then return nil end
    if not (h and h.initLibs and h.initLibs() and h.json) then return nil end
    local js=h.json()
    local dir=j.path:match("^(.*)[/\\][^/\\]+$")
    if not dir or not js then return nil end
    return j.io,js,dir.."\\aic_llm_wallet_",tostring(j.playId or "unknown")
end
local function readWallet(io,path)
    local ok,s,status=pcall(function()
        local f,e,code=io.open(path,"rb")
        if not f then return nil,code==2 and "missing" or "error" end
        local v,e=f:read(WALLET_MAX+1);f:close()
        if e then return nil,"error" end
        return v or "","ok"
    end)
    if not ok then return nil,"error" end
    return type(s)=="string" and s or nil,status
end
local function validateBuckets(t)
    if type(t)~="table" then return false end
    local count=0
    for cat,b in pairs(t) do
        count=count+1
        if count>14 or not LIMIT[cat] or type(b)~="table" then return false end
        for _,k in ipairs({"tok","rate","burst"}) do if not finite(b[k]) or b[k]<0 or b[k]>1e6 then return false end end
        if not finite(b.last) or b.last < -1e10 then return false end
    end
    return true
end
local function validateStats(t,depth)
    if type(t)~="table" then return false end
    local n=0
    for k,v in pairs(t) do
        n=n+1
        if n>80 or type(k)~="string" or #k>128 then return false end
        if depth>0 then if not validateStats(v,depth-1) then return false end
        elseif not finite(v) or v<0 or v>1e16 then return false end
    end
    return true
end
local function validateWalletTable(b)
    if type(b)~="table" or b.v~=1 then return false end
    for _,k in ipairs({"play","reserve","debt","rt"}) do if not finite(b[k]) or b[k]<0 then return false end end
    if not validateStats(b.slots,0) or not validateBuckets(b.buckets)
        or not validateStats(b.installCats,1) or not validateStats(b.installLed,1) then return false end
    if not validateStats(b.served,0) or not validateStats(b.turns,1)
        or type(b.realSlots)~="table" or #b.realSlots>90 then return false end
    if b.watch~=nil and not validateStats(b.watch,1) then return false end
    if b.turnRealSlots~=nil and not validateStats(b.turnRealSlots,0) then return false end
    if b.owedRealSlots~=nil and not validateStats(b.owedRealSlots,1) then return false end
    for _,slot in ipairs(b.realSlots) do
        if type(slot)~="table" or not finite(slot.m) or not validateStats(slot.c,1) then return false end
    end
    if type(b.pending)~="table" or #b.pending>128 or type(b.camps)~="table" then return false end
    local camps=0
    for key,c in pairs(b.camps) do
        camps=camps+1
        if camps>32 or type(key)~="string" or #key>64 or type(c)~="table"
            or not validateStats(c.camp,1) or not validateStats(c.led,1)
            or not validateStats(c.fault,0) then return false end
    end
    for _,t in ipairs(b.pending) do
        if type(t)~="table" or not A.LLM_CAT[t.cat] or not finite(t.reserved) or t.reserved<0
            or not finite(t.spent) or t.spent<0 or not finite(t.minute)
            or type(t.started)~="boolean" or type(t.bucketTaken)~="boolean" then return false end
    end
    return true
end
function A.BudgetWalletDecode(s,js)
    if type(s)~="string" or #s>WALLET_MAX then return nil end
    local ok,w=pcall(js.decode,s)
    if not ok or type(w)~="table" or w.v~=1 or not finite(w.seq) or w.seq<1
        or type(w.body)~="string" or walletHash(w.body)~=w.hash then return nil end
    local okb,b=pcall(js.decode,w.body)
    if not okb or not validateWalletTable(b) then return nil end
    return b,w.seq
end
local function walletSlots(slots)
    local out={}
    for _,s in ipairs(type(slots)=="table" and slots or {}) do
        out[#out+1]={m=s.m,w=s.w,c=packAll(s.c)}
    end
    return out
end
function A.BudgetWalletPack(playId)
    local pendingList={}
    for _,t in pairs(G.tickets) do
        if t.led=="world" and not t.calls and (num(t.reserved)>0 or t.bucketTaken) then
            pendingList[#pendingList+1]={cat=t.cat,reserved=num(t.reserved),spent=num(t.spent),minute=num(t.minute),
                at=num(t.at),started=t.started==true,answered=t.answered==true,bucketTaken=t.bucketTaken==true,
                priorLast=num(t.priorLast)}
        end
    end
    G.camps=G.camps or {}
    G.camps[playId]={camp=packAll(M.camp),led=packAll(M.campLed),fault=M.campFault or {},
                     untag=num(M.campUntag),since=M.since,wall=wnow() or 0}
    local count=0
    for _ in pairs(G.camps) do count=count+1 end
    while count>32 do
        local oldest,at
        for key,c in pairs(G.camps) do
            if key~=playId and (not oldest or num(c.wall)<at) then oldest,at=key,num(c.wall) end
        end
        if not oldest then break end
        G.camps[oldest]=nil;count=count-1
    end
    local buckets={}   -- #278: a count by calls is not saved: an earlier build refuses a record that names a category it does not know
    for cat,b in pairs(G.buckets) do if not byCalls(cat) then buckets[cat]=b end end
    return {v=1,play=G.play,reserve=math.max(0,num(G.reserve)),debt=math.max(0,num(G.debt)),
        buckets=buckets,slots=G.slots,pending=pendingList,served=G.served,turns=G.turns,watch=G.watch or {},
        rt=rnow(),wall=wnow(),activity=G.activity,nextId=G.nextId,
        turnRealSlots=G.turnRealSlots or {},owedRealSlots=G.owedRealSlots or {},
        realSlots=walletSlots(M.slots),hourAt=M.hourAt,camps=G.camps,
        installCats=packAll(G.installCats or {}),installLed=packAll(G.installLed or {})}
end
function A.BudgetPersist()
    local io,js,base,playId=walletIO()
    if not io then return false end
    local seq=num(G.saveSeq)+1
    local pack=A.BudgetWalletPack(playId)
    if not validateWalletTable(pack) then return false end
    local okp,body=pcall(js.encode,pack)
    if not okp or type(body)~="string" then return false end
    local okw,wrapped=pcall(js.encode,{v=1,seq=seq,hash=walletHash(body),body=body})
    if not okw or type(wrapped)~="string" or #wrapped>WALLET_MAX then return false end
    local path=base..((seq%2==0) and "b.json" or "a.json")
    local ok,yes=pcall(function()
        local f=io.open(path,"wb+")
        if f and type(f.flush)=="function" and type(f.seek)=="function" and type(f.read)=="function" then
            local sent=f:write(wrapped)
            local fl=sent and f:flush()
            local pos=fl and f:seek("set",0)
            local data=pos and f:read(WALLET_MAX+1) or nil
            local cl=f:close()
            return sent~=nil and fl~=nil and cl==true and data==wrapped
        end
        if f then pcall(function() f:close() end) end
        local fw=io.open(path,"wb");if not fw then return false end
        local sent=fw:write(wrapped);fw:close()
        if not sent then return false end
        local data=readWallet(io,path)
        return data==wrapped
    end)
    if not ok or not yes then return false end
    G.saveSeq=seq;G.savedAt=rnow();G.dirty=false;G.dirtyAt=nil
    return true
end
local function mergeAll(dst,src)
    for k,v in pairs(src or {}) do add(stat(dst,k),v) end
end
local function cloneAll(src)
    local dst={};mergeAll(dst,src);return dst
end
function A.BudgetWalletRestore(b,seq,playId)
    local rt,gt,wall=rnow(),gnow(),wnow()
    local same=wall and tonumber(b.wall) and math.abs((wall-b.wall)-(rt-b.rt))<=120
    G.play=b.play;G.reserve=math.min(hourCap()/2,b.reserve);G.debt=b.debt
    G.slots=b.slots;G.buckets=b.buckets;G.saveSeq=seq
    G.watch=type(b.watch)=="table" and b.watch or {}
    G.turnRealSlots=same and type(b.turnRealSlots)=="table" and b.turnRealSlots or {}
    G.owedRealSlots=same and type(b.owedRealSlots)=="table" and b.owedRealSlots or {}
    G.nextId=math.max(num(G.nextId),num(b.nextId));G.served=type(b.served)=="table" and b.served or {}
    G.camps=b.camps;G.turns={}
    if same then
        for id,t in pairs(type(b.turns)=="table" and b.turns or {}) do
            if type(id)=="string" and #id<=128 and type(t)=="table" and finite(t.at) and finite(t.n)
                and t.n>=0 and t.n<=6 and rt-t.at>=0 and rt-t.at<=600 then G.turns[id]=t end
        end
    end
    for cat,v in pairs(G.buckets) do
        if LIMIT[cat] then
            local r=A.LlmRate(cat);local maximum=r>0 and r~=99 and burst(cat,r) or 0
            v.tok=math.min(math.max(0,num(v.tok)),same and maximum or maximum/2)
            v.rate,v.burst=r,maximum
            if not same then v.last=rt-math.max(0,b.rt-num(v.last)) end
        end
    end
    for _,t in ipairs(b.pending) do
        if t.started then
            local cost=math.max(t.reserved,t.spent)
            local k=tostring(t.minute);G.slots[k]=num(G.slots[k])+cost
            if hourCap()>0 then
                local extra=math.max(0,cost-t.reserved)
                local balance=G.reserve-extra
                if balance<0 then G.debt=G.debt-balance;balance=0 end
                G.reserve=balance
            end
            if t.answered then G.served[t.cat]=G.play end
            G.recoveredEstimate=num(G.recoveredEstimate)+math.max(0,cost-t.spent)
        else
            -- No request was sent. Its old callback cannot survive a UI load.
            G.reserve=math.min(hourCap()/2,G.reserve+t.reserved)
            local v=G.buckets[t.cat]
            if t.bucketTaken and v then
                v.tok=math.min(num(v.burst),num(v.tok)+1)
                if same and math.abs(num(v.last)-num(t.at))<.001 then v.last=t.priorLast end
            end
        end
    end
    if not same then
        G.reserve=math.min(G.reserve,hourCap()/4)
        for cat,v in pairs(G.buckets) do
            local r=A.LlmRate(cat);local maximum=r>0 and r~=99 and burst(cat,r) or 0
            v.tok=math.min(num(v.tok),maximum/2)
        end
    end
    local localCamp=M.sess;local localLed=M.sessLed
    local c=G.camps[playId]
    if c then
        M.camp=cloneAll(c.camp);mergeAll(M.camp,localCamp)
        M.campLed=cloneAll(c.led);mergeAll(M.campLed,localLed)
        M.campFault={};add(M.campFault,c.fault);add(M.campFault,M.fault)
        M.campUntag=num(c.untag)+num(M.untag and M.untag.n)
        M.since=tonumber(c.since) or M.since
    end
    G.installCats=cloneAll(b.installCats);mergeAll(G.installCats,localCamp)
    G.installLed=cloneAll(b.installLed);mergeAll(G.installLed,localLed)
    local by={}
    if same then
        for _,s in ipairs(type(b.realSlots)=="table" and b.realSlots or {}) do
            if type(s)=="table" and finite(s.m) and type(s.c)=="table" then
                by[s.m]={m=s.m,w=s.w,c=cloneAll(s.c)}
            end
        end
    end
    for m,s in pairs(G.localSlots or {}) do
        local dest=by[m] or {m=m,c={}};by[m]=dest;mergeAll(dest.c,s.c)
    end
    M.slots={}
    for _,s in pairs(by) do M.slots[#M.slots+1]=s end
    table.sort(M.slots,function(a,b)return a.m<b.m end)
    if same and tonumber(b.hourAt) then M.hourAt=b.hourAt end
    G.atR,G.atG=rt,gt
    for _,t in pairs(G.tickets) do t.minute=math.floor(G.play/60) end
    if same and tonumber(b.activity) and not G.activityTouched then G.activity=b.activity end
    G.cap=hourCap()/2;G.ready=true;G.dirty=true
    return same==true
end
function A.BudgetLoadWallet()
    if G.ready then return true end
    if A.LoadCard and not M.cardReadDone then return false end
    if A.TuneDef and not A._tuneLoaded then return false end
    local io,js,base,playId=walletIO()
    if not io then return false end
    local chosen,seq,exists=nil,0,false
    for _,suffix in ipairs({"a.json","b.json"}) do
        local raw,status=readWallet(io,base..suffix)
        if status=="error" then
            if not G.readErrorSaid then log("AIC LLM WALLET could not read a checkpoint; refusing to reset its usage");G.readErrorSaid=true end
            return false
        end
        if raw then
            exists=true
            local b,n=A.BudgetWalletDecode(raw,js)
            if b and n>seq then chosen,seq=b,n end
        end
    end
    if exists and not chosen then
        if not G.badSaid then log("AIC LLM WALLET unreadable - both checkpoints failed validation; world admission waits, conversation remains answered");G.badSaid=true end
        return false
    end
    if chosen then
        local same=A.BudgetWalletRestore(chosen,seq,playId)
        log("AIC LLM WALLET restored seq="..seq.."; "..(same and "same app run, no gap credit" or "new or uncertain app run, balances capped at half")
            .."; play="..math.floor(G.play).." reserve="..math.floor(G.reserve).." debt="..math.floor(G.debt))
    else
        -- First governor run: import the existing meter, rather than pretend
        -- the current real hour and this campaign started at zero tokens.
        G.installCats=cloneAll(M.camp);G.installLed=cloneAll(M.campLed)
        for _,s in ipairs(M.slots or {}) do
            local age=rnow()-(num(s.m)+num(s.w or 1)-1)*60
            if age>=-60 and age<=3600 then
                local st=s.c and s.c['@world'];local cost=st and (num(st.pt)+num(st.ct)) or 0
                local k=tostring(math.floor(-math.max(0,age)/60));G.slots[k]=num(G.slots[k])+cost
            end
        end
        G.ready=true
        log("AIC LLM WALLET first governor checkpoint - prior meter retained, no load gap credit")
    end
    if not A.BudgetPersist() then G.ready=false;G.ioFailed=true;return false end
    G.ioFailed=nil
    return true
end
function A.BudgetMeter(cat,led,d,ev)
    G.installCats=G.installCats or {};G.installLed=G.installLed or {}
    add(stat(G.installCats,cat),d);add(stat(G.installLed,led),d)
    G.localSlots=G.localSlots or {}
    local m=minute();local s=G.localSlots[m] or {m=m,c={}};G.localSlots[m]=s
    add(stat(s.c,cat),d);add(stat(s.c,'@'..led),d)
    for k in pairs(G.localSlots) do if k<m-60 then G.localSlots[k]=nil end end
    if ev and ev.ticket and ev.ticket.owed then
        G.owedRealSlots=G.owedRealSlots or {}
        add(stat(G.owedRealSlots,tostring(m)),d)
    end
    for _,slots in ipairs({G.owedRealSlots or {},G.turnRealSlots or {}})do
        for k in pairs(slots)do if num(k)<m-60 then slots[k]=nil end end
    end
    if ev then A.BudgetCharge(ev.ticket,num(d.pt)+num(d.ct),ev.kind) end
    G.dirty=true;G.dirtyAt=G.dirtyAt or rnow()
    if G.ready and ev and ev.kind~="held" and A._budgetPersistPaced~=true and not A.BudgetPersist() then G.ioFailed=true end
end
function A.BudgetFlushNow()
    if not G.ready or not G.dirty then return true end
    if type(A.BudgetPersist)~="function" then return false end
    local ok,yes=pcall(A.BudgetPersist)
    if not ok or yes~=true then G.ioFailed=true;return false end
    G.ioFailed=nil;return true
end
function A.BudgetPersistTick()
    if not G.ready or not G.dirty then return false end
    local every=tonumber(A.BUDGET_PERSIST_COALESCE_S) or 10
    local rt=rnow()
    local ref=(G.savedAt~=nil) and num(G.savedAt) or num(G.dirtyAt)
    if G.savedAt==nil and G.dirtyAt==nil then G.dirtyAt=rt;return false end
    if rt-ref<every then return false end
    return A.BudgetFlushNow()
end
function A.BudgetPoll()
    if not G.ready then
        if rnow()<num(G.loadRetryAt) then return end
        G.loadRetryAt=rnow()+5
        A.BudgetLoadWallet()
        return
    end
    A.BudgetClockTick()
    if A.BudgetDiagnosticTick then A.BudgetDiagnosticTick()end
    local every=A._budgetPersistPaced and (tonumber(A.BUDGET_PERSIST_COALESCE_S) or 10) or 60
    if G.dirty and rnow()-num(G.savedAt)>=every then
        if A.BudgetPersist() then G.ioFailed=nil else G.ioFailed=true end
    end
end

-- Governor diagnostics are separate from gameplay liveness. Admission alone
-- is not a decision landing. This clock is credited play time from the wallet,
-- so load gaps, pauses and SETA cannot fabricate a two-real-hour starvation.
local function watch(cat)
    G.watch=G.watch or {}
    G.watch[cat]=G.watch[cat] or {seen=0,starts=0}
    return G.watch[cat]
end
function A.BudgetDemandSeen(cat)
    if not LIMIT[cat] then return end
    local w=watch(cat)
    w.seen=G.play
    if A.LlmRate(cat)>0 then w.since=w.since or G.play else w.since=nil end
    G.dirty=true
end
function A.BudgetDemandStarted(cat)
    if not LIMIT[cat] then return end
    local w=watch(cat)
    w.last=G.play;w.starts=num(w.starts)+1;w.since=nil;G.dirty=true
end
function A.BudgetDemandState(cat)
    local w=watch(cat);local rate=A.LlmRate(cat)
    if rate<=0 then return 'HELD',0 end
    local wait=w.since and math.max(0,G.play-w.since) or 0
    if not w.since or G.play-num(w.seen)>120 then return 'IDLE',wait end
    return wait>=7200 and 'STARVED' or 'WAITING',wait
end
function A.BudgetStateLines()
    local rows={}
    for _,cat in ipairs(A.LLM_CAT_ORDER)do
        if LIMIT[cat]then
            local state,wait=A.BudgetDemandState(cat)
            local w=watch(cat)
            rows[#rows+1]='BUDGET STATE cat='..cat..' play='..math.floor(G.play)
                ..' rate='..A.LlmRate(cat)..' state='..state..' wait='..math.floor(wait)
                ..' starts='..num(w.starts)
        end
    end
    return rows
end
function A.BudgetHourLine(now)
    local h=A.LlmHour(now);local w,t=h['@world']or {},h['@talk']or {}
    local p=A.LLM_PROFILES[num(A.LLM_BUDGET.PROFILE)]or A.LLM_PROFILES[2]
    local turns,owed=0,blank();local oldest=minute((now or rnow())-3600)
    for m,n in pairs(G.turnRealSlots or {})do if num(m)>=oldest then turns=turns+num(n)end end
    for m,st in pairs(G.owedRealSlots or {})do if num(m)>=oldest then add(owed,st)end end
    local bits={'hour profile='..p.name:gsub(' ','_')..' away='..(G.away and '1'or '0')
        ..' seta=x'..string.format('%.1f',num(G.seta)>0 and G.seta or 1)..' play='..math.floor(G.play)
        ..' world calls='..(num(w.n)+num(w.e))..' tok='..short(tok(w))..(num(w.es)>0 and '~'or '')..' held='..num(w.h),
        'talk calls='..(num(t.n)+num(t.e))..' turns='..turns..' tok='..short(tok(t))..(num(t.es)>0 and '~'or '')
            ..' owed='..(num(owed.n)+num(owed.e))..' owed_tok='..short(tok(owed))..(num(owed.es)>0 and '~'or '')}
    for _,cat in ipairs(A.LLM_CAT_ORDER)do
        if LIMIT[cat]then local st=h[cat]or {};bits[#bits+1]=cat..' '..(num(st.n)+num(st.e))..'/'..A.LlmRate(cat)end
    end
    bits[#bits+1]='faults '..(num(w.f)+num(t.f))
    return table.concat(bits,' | ')
end
function A.BudgetTurnMeter()
    G.turnRealSlots=G.turnRealSlots or {};local m=tostring(minute())
    G.turnRealSlots[m]=num(G.turnRealSlots[m])+1;G.dirty=true
    for old in pairs(G.turnRealSlots)do if num(old)<num(m)-60 then G.turnRealSlots[old]=nil end end
end
function A.BudgetDiagnosticTick()
    local now=rnow()
    if now<num(G.diagnosticAt)then return end
    G.diagnosticAt=now+60
    if not G.diagnosticSaid then
        G.diagnosticSaid=true;log(A.BudgetHourLine(now))
    end
    G.loggedState=G.loggedState or {}
    for _,line in ipairs(A.BudgetStateLines())do
        local cat=line:match('cat=(%w+)');local state=line:match('state=(%w+)')
        local prev=G.loggedState[cat]
        if not prev or prev.state~=state or now-prev.at>=600 then
            log(line);G.loggedState[cat]={state=state,at=now}
        end
    end
end

function A.LlmPoll()
    A.BudgetPoll()
    local now = rnow()
    if not M.t0 then M.t0 = now end
    if not M.hourAt then M.hourAt = now end
    if not M.since then M.since = gnow() end
    if #M.defer > 0 then
        local q = M.defer
        M.defer = {}
        for _, f in ipairs(q) do
            local ok, e = pcall(f)
            if not ok then log("a refusal's handler raised an error: " .. tostring(e)) end
        end
    end
    if #M.later > 0 then
        local due, keep = {}, {}
        for _, j in ipairs(M.later) do if j.at <= now then due[#due + 1] = j else keep[#keep + 1] = j end end
        M.later = keep
        for _, j in ipairs(due) do
            local ok, e = pcall(j.fn)
            if not ok then log("a retry raised an error: " .. tostring(e)) end
        end
    end
    if now - num(M.hourAt) >= A.LLM_SVC.hour then
        M.hourAt = now
        log(A.LlmHourLine(now))
        log(A.BudgetHourLine(now))
        log(A.LlmSessionLine(now))
        save()
    elseif M.dirty and now - num(M.savedAt) >= A.LLM_SVC.saveEvery then
        save()
    end
end
-- the campaign line from the save: stored counts + what was counted before the read landed; the hour continues only within the
-- same app run (a stamp after now = the game was restarted: the minute slots belong to another clock)
function A.LlmHydrate()
    if M.hydrated or not A.LoadCard then return end
    M.hydrated = true
    A.LoadCard(TOKEN, function(card)
        local s = (type(card) == "table" and type(card.lm) == "table") and card.lm or nil
        if not s then M.cardReadDone=true;log("AIC LLM meter: no record in this save - the campaign line starts now") return end
        for cat, st in pairs(type(s.camp) == "table" and s.camp or {}) do add(stat(M.camp, cat), st) end
        for led, st in pairs(type(s.led) == "table" and s.led or {}) do if M.campLed[led] then add(M.campLed[led], st) end end
        for k, v in pairs(type(s.fault) == "table" and s.fault or {}) do M.campFault[k] = num(M.campFault[k]) + num(v) end
        M.campUntag = num(M.campUntag) + num(s.untag)
        if tonumber(s.since) then M.since = tonumber(s.since) end
        local now, wn = rnow(), wnow()
        -- the same app run: by the wall clock when both stamps carry it (the real time passed since the save equals the wall time
        -- passed, within 2 minutes); without it, a stamp at or before now and less than an hour old (#906 S1 fix, review E10)
        local same
        if tonumber(s.wall) and wn then
            same = math.abs((wn - tonumber(s.wall)) - (now - num(s.stamp))) <= 120
        else
            same = num(s.stamp) <= now + 1 and now - num(s.stamp) < A.LLM_SVC.hour
        end
        if same and type(s.slots) == "table" then
            local m0, merged = minute(now - 3600), {}
            for _, x in ipairs(s.slots) do
                if type(x) == "table" and num(x.m) + num(x.w or 1) - 1 >= m0 then
                    merged[num(x.m)] = { m = num(x.m), w = tonumber(x.w), c = type(x.c) == "table" and x.c or {} }
                end
            end
            for _, x in ipairs(M.slots) do
                local y = merged[x.m]
                if y then for k, st in pairs(x.c) do add(stat(y.c, k), st) end else merged[x.m] = x end
            end
            local list = {}
            for _, x in pairs(merged) do list[#list + 1] = x end
            table.sort(list, function(a, b) return a.m < b.m end)
            M.slots = list
            local ha = tonumber(s.hourAt)
            if ha and ha <= now and now - ha < A.LLM_SVC.hour then M.hourAt = math.min(M.hourAt or now, ha) end
        end
        M.cardReadDone=true
        local cw, ct = M.campLed.world, M.campLed.talk
        log("AIC LLM meter restored: campaign world " .. cell(cw) .. " talk " .. cell(ct) .. " since game " .. math.floor(num(M.since))
            .. (same and "; this real hour continues" or "; written in another game run (or over an hour ago) - the real hour starts now")
            .. (wn and "" or " (no wall clock: judged by the real clock)"))
    end)
end

if RegisterEvent then
    RegisterEvent("AIChat.poll", function() local ok, e = pcall(A.LlmPoll); if not ok then log("poll error: " .. tostring(e)) end end)
    RegisterEvent("AIChat.game_saved", function() pcall(A.BudgetFlushNow) end)
    RegisterEvent("AIChat.mod_reset", function() pcall(A.BudgetFlushNow) end)
end
-- #781 never written before it is read (the read starts now, at UI load)
if A.GuardStore then A.GuardStore(TOKEN, save, A.LlmHydrate) else pcall(A.LlmHydrate) end

log("aic_budget.lua loaded (" .. #A.LLM_CAT_ORDER .. " categories; S1: metered, nothing refused by the budget)")
