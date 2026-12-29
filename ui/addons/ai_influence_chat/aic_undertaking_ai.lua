-- CODEX SPEC754 first slice: observe the actual council goal and native reinforcement readbacks.
-- No new model calls, ship orders or public world events. Missing goal/real holder stays missing.
local A=AI_Influence or {}; AI_Influence=A
local pending,seen,branch={}, {},nil
local function log(s) if DebugError then DebugError("[AICHAT][UNDERTAKING AI] "..tostring(s)) end end
local function parse(s)
    if type(s)=="table" then return s end
    local t={};for k,v in tostring(s or ""):gmatch("([^|=]+)=([^|]*)") do t[k]=v end; return t
end
local function word(s,n) return type(s)=="string" and #s>0 and #s<=(n or 120) and not s:find("[%c|]") end
local function realToken(seed)
    seed=tostring(seed or "")
    if seed=="0" or not seed:match("^%-?%d+$") then return end
    return "npc"..seed:gsub("%-","m")
end
local function name(f)
    local ok,n=pcall(function() return A.FactionName and A.FactionName(f) end)
    return ok and word(n,80) and n or "the realm"
end
local function clock()
    local ok,n=pcall(function() return A.GameSeconds and A.GameSeconds() end)
    return ok and type(n)=="number" and n==n and n>=0 and n<math.huge and n or nil
end
local function sync()
    local ok,j=pcall(function() return A.JournalStatus and A.JournalStatus() end)
    if not ok or type(j)~="table" or not tostring(j.playId or ""):match("^%d+$") or tostring(j.playId)=="0"
        or not tostring(j.branch or ""):match("^%d+$") then return end
    local k=tostring(j.playId)..":"..tostring(j.branch)
    if branch~=k then pending,seen,branch={},{},k end
    return k
end
local function goal(f,t)
    local st=A._stratSt
    if not A._stratLoaded or type(st)~="table" then return end
    local g=st.goals and st.goals[f] and st.goals[f][t]
    if type(g)~="table" or not word(f,40) or not word(t,40) or f=="player" or f==t
        or not word(g.sector) or type(g.t)~="number" or g.t~=g.t or g.t<0 or g.t==math.huge then return end
    return g,"goal:"..f..":"..t..":"..tostring(g.t)..":"..g.sector
end
local function admit(f,t,g,source,knower,cb)
    return A.UndertakingObserve({kind="military",level="campaign",source=source,
        owner=f,target=t,sector=g.sector,lifecycle="AUTHORIZED",knowers={knower},
        observedAt=g.observedAt,timeUnknown=g.observedAt==nil,
        text=name(f).." war goal against "..name(t)..": "..g.sector.."."},function(x,why)
            if not x then log("goal record held: "..tostring(why)) end
            if cb then cb(x,why) end
        end)
end
-- Called after the actual council changes its goal, and from the bounded loaded-goal scan.
function A.UndertakingGoalObserve(f,t)
    if not (A.UndertakingOn and A.UndertakingOn() and sync()) then return end
    local g,source=goal(f,t); local key=g and (branch..":"..source)
    if not g or seen[source] or pending[key] then return end
    if not AddUITriggeredEvent then return end
    local n=0;for _ in pairs(pending) do n=n+1 end; if n>=24 then return end
    pending[key]={fac=f,target=t,source=source,branch=branch,at=clock()}
    AddUITriggeredEvent("ai_influence","undertaking_knower",{fac=f,key=key})
end
function A.UndertakingKnowerReply(payload)
    if not (A.UndertakingOn and A.UndertakingOn() and sync()) then return end
    local p=parse(payload); local q=pending[p.key]
    if not q or q.branch~=branch or p.fac~=q.fac then return end
    pending[p.key]=nil
    local g,source=goal(q.fac,q.target); local tk=realToken(p.seed)
    if not g or source~=q.source or not tk then log("goal held: no current goal/real holder");return end
    admit(q.fac,q.target,g,source,tk,function(x)
        if x then seen[source]=true end
    end)
end
-- Optional metadata for the EXISTING native reinforce_front adapter. Never dispatch from here.
function A.UndertakingReinforceContext(f,t)
    if not (A.UndertakingOn and A.UndertakingOn() and sync()) then return "" end
    local g,source=goal(f,t)
    return g and source or ""
end
function A.UndertakingReinforced(payload)
    if not (A.UndertakingOn and A.UndertakingOn() and sync()) then return end
    local p=parse(payload);local g,source=goal(p.fac,p.target)
    local rep=realToken(p.seed);local at=tonumber(p.at)
    if not g or source~=p.root or not rep or not word(p.sector) or not tostring(p.wave or ""):match("^%d+$")
        or not at or at<0 or at~=at or at==math.huge then return end
    -- Capture only confirmed assignments from the native adapter. No order/movement inference.
    local ships={};local ids={}
    for s in tostring(p.ships or ""):gmatch("([^%^]+)") do
        local id,seed,effect=s:match("^([%w%-]+)~(%-?%d+)~(%a+)$")
        if id and (effect=="rebase" or effect=="patrol") and not ids[id] then
            ids[id]=true;ships[#ships+1]={id=id,token=realToken(seed),effect=effect}
        end
    end
    if #ships<1 or #ships>12 then return end
    local epoch=branch;local opSource="wave:"..p.fac..":"..p.target..":"..p.wave
    admit(p.fac,p.target,g,source,rep,function(root)
        if not root or branch~=epoch or not A.UndertakingOn() then return end
        A.UndertakingObserve({kind="military",level="operation",source=opSource,parent=source,
            owner=p.fac,target=p.target,sector=p.sector,lifecycle="ACTIVE",receipt="ACCEPTED",observedAt=at,knowers={rep},
            text=name(p.fac).." assigned reserves toward "..p.sector.." against "..name(p.target).."."},function(op)
            if not op or branch~=epoch or not A.UndertakingOn() then return end
            for _,ship in ipairs(ships) do
                if ship.token then
                    local knowers={ship.token};if rep~=ship.token then knowers[#knowers+1]=rep end
                    A.UndertakingObserve({kind="military",level="mission",source=opSource..":"..ship.id,parent=opSource,
                        owner=p.fac,target=p.target,sector=p.sector,lifecycle="ACTIVE",receipt="ACCEPTED",observedAt=at,knowers=knowers,
                        text=ship.id..(ship.effect=="rebase" and " home assignment changed to " or " accepted a patrol toward ")..p.sector.."."})
                end
            end
        end)
    end)
end
local lastPoll=nil
function A.UndertakingAiPoll()
    if not (A.UndertakingOn and A.UndertakingOn() and sync()) then return end
    local now=clock();if not now or (lastPoll and now>=lastPoll and now-lastPoll<30) then return end
    lastPoll=now
    -- A lost reply times out without minting a holder; the next existing poll may try again.
    for source,p in pairs(pending) do if not p.at or now<p.at or now-p.at>60 then pending[source]=nil end end
    local goals=(A._stratSt or {}).goals
    for f,gg in pairs(type(goals)=="table" and goals or {}) do
        if type(gg)=="table" then for t in pairs(gg) do A.UndertakingGoalObserve(f,t) end end
    end
end
if RegisterEvent then
    RegisterEvent("AIChat.undertaking_knower",function(_,p) A.UndertakingKnowerReply(p) end)
    RegisterEvent("AIChat.undertaking_reinforced",function(_,p) A.UndertakingReinforced(p) end)
    RegisterEvent("AIChat.poll",function() A.UndertakingAiPoll() end)
end
log("aic_undertaking_ai.lua loaded")
