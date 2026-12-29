-- CODEX F7: officer-report transport. Native MD owns admitted original texts; this is its UI mirror.
-- No model, appointment, order or asset writer. See aic_officer_calls.xml for custody and ring timers.
local A = AI_Influence
if not A then return end
local function note(s) if DebugError then DebugError('[AICHAT][CALL] AIC CALL '..s) end end
local function clock() return (GetCurTime and tonumber(GetCurTime())) or 0 end
local epoch = ('ui_'..tostring(clock())..'_'..tostring({})):gsub('[^%w_]','_')
local S = {epoch=epoch,seq=0,synced=false,submit={},calls={},delivered={},settled={},opened={},revision=-1}
A._officerCalls = S
A.CALL_CFG = A.CALL_CFG or {wait=240}
if A.CALL_CFG.gap == nil then A.CALL_CFG.gap = 120 end -- CODEX DEC122: game seconds between actual calls.
A._callLine = {ringing=nil,waiting={}}
-- Literal routes stay visible to Forge cross-file event validation; no arbitrary control is admitted.
local routes={
    call_sync=function(p) AddUITriggeredEvent("ai_influence","call_sync",p) end,
    call_poll=function(p) AddUITriggeredEvent("ai_influence","call_poll",p) end,
    officer_call=function(p) AddUITriggeredEvent("ai_influence","officer_call",p) end,
    call_answer=function(p) AddUITriggeredEvent("ai_influence","call_answer",p) end,
    call_decline=function(p) AddUITriggeredEvent("ai_influence","call_decline",p) end,
    call_received=function(p) AddUITriggeredEvent("ai_influence","call_received",p) end,
}
local function send(control,p)
    if not AddUITriggeredEvent or not routes[control] then return false end
    return pcall(routes[control],p)
end
local function waitSeconds()
    local n=tonumber(A.CALL_CFG.wait)
    return (n==120 or n==240 or n==480) and n or 240
end
function A.OfficerCallGap()
    local n=tonumber(A.CALL_CFG.gap)
    return (n==0 or n==60 or n==120 or n==240) and n or 120
end
local function identity(p)
    return type(p)=='table' and type(p.id)=='string' and p.id~='' and type(p.seed)=='string' and p.seed~=''
end
local function mirror()
    local line={ringing=nil,waiting={}}
    local gs=A.GameSeconds and tonumber(A.GameSeconds())
    for _,p in pairs(S.calls) do
        local q={id=p.id,seed=p.seed,who=p.who,post=p.post,title=p.title,kind='officer',urgent=p.urgent==true,
            wait=p.wait,since=nil,sequence=p.sequence}
        if p.status=='ringing' then
            -- Project native elapsed game time into the UI clock; never mix the clocks as absolute timestamps.
            if gs and p.started then q.since=clock()-math.max(0,gs-p.started) end
            line.ringing=q
        elseif p.status=='queued' or p.status=='offered' then line.waiting[#line.waiting+1]=q end
    end
    table.sort(line.waiting,function(a,b)
        if a.urgent~=b.urgent then return a.urgent end
        return a.sequence<b.sequence
    end)
    A._callLine=line
end
-- UI consumers can refresh the projection on each redraw, including while native MD polling is paused.
function A.OfficerCallLine() mirror();return A._callLine end
local function packet(raw)
    if type(raw)~='string' then return nil end
    local prefix,wire=raw:match('^(.-)|wire=(.*)$')
    prefix=prefix or raw
    local p={}
    for k,v in prefix:gmatch('([^|=]+)=([^|]*)') do p[k]=v end
    if wire then
        if not A.CardDecode then return nil end
        local ok,v=pcall(A.CardDecode,wire)
        if not ok or type(v)~='table' then return nil end
        p.report=v
    end
    return p
end
local function reportOf(p)
    local q=p.report
    if not identity(q) or q.id~=p.id or q.seed~=p.seed or type(q.text)~='string' or q.text=='' then return nil end
    local status=p.status
    if status~='queued' and status~='offered' and status~='ringing' and status~='opening' and status~='draining' then return nil end
    q.status=status;q.sequence=tonumber(p.sequence);q.wait=tonumber(p.wait)
    q.started=tonumber(p.started)
    if not q.sequence or not q.wait then return nil end
    return q
end
function A.OfficerCallOffer(p)
    if type(p)~='table' or type(p.seed)~='string' or not p.seed:match('^%-?%d+$')
        or type(p.cmdid)~='string' or p.cmdid=='' or type(p.text)~='string' or p.text=='' then return nil end
    local consult=p.consult
    if consult~=nil then
        if type(consult)~='string' or not consult:match('^C%d+_%d+_%d+$') or S.settled[consult] then return nil end
        local existing=S.calls[consult] or (S.submit[consult] and S.submit[consult].report)
        if existing then
            return existing.seed==p.seed and existing.cmdid==p.cmdid and existing.text==p.text and consult or nil
        end
    end
    S.seq=S.seq+1
    local q={id=consult or (epoch..'_'..S.seq),consult=consult,seed=p.seed,cmdid=p.cmdid,text=p.text,who=tostring(p.who or ''),
        post=tostring(p.post or ''),title=tostring(p.title or 'Officer report'),urgent=p.urgent==true,
        prioritykey=p.prioritykey,wait=waitSeconds(),sequence=S.seq}
    -- CODEX RELIEF-3: optional consent identity in the existing opaque report.
    if A.RescueCallData then q.rescue = A.RescueCallData(p.rescue) end
    if type(p.fallbackText) == "string" and p.fallbackText ~= "" then
        q.fallbackText = p.fallbackText
        if p.rescue and not q.rescue then q.text = q.fallbackText end
    end
    if not A.CardEncode then return nil end
    local ok,wire=pcall(A.CardEncode,q)
    if not ok or type(wire)~='string' then return nil end
    S.submit[q.id]={report=q,wire=wire}
    A.OfficerCallPoll()
    return q.id
end
function A.OfficerCallKnown(seed,key)
    for _,p in pairs(S.calls) do if p.seed==seed and p.prioritykey==key then return true end end
    for _,x in pairs(S.submit) do if x.report.seed==seed and x.report.prioritykey==key then return true end end
    return false
end
function A.OfficerCallAnswer(p)
    if not identity(p) then return false end
    local q=S.calls[p.id]
    if not q or q.seed~=p.seed or q.status~='ringing' then return false end
    return send('call_answer',{id=q.id,seed=q.seed})
end
function A.OfficerCallDecline(p)
    if not identity(p) then return false end
    local q=S.calls[p.id]
    if not q or q.seed~=p.seed or q.status~='ringing' then return false end
    return send('call_decline',{id=q.id,seed=q.seed})
end
local function landOpened()
    local tm=rawget(_G,'X4_Terminal_Menu')
    local ctx=tm and tm.currentContext
    if not (tm and tm.active and ctx) then return end
    local seed=tostring(ctx.npc_seed or ctx.seed or '')
    for id,p in pairs(S.opened) do
        if p.seed==seed then
            if not S.delivered[id] then
                tm.history=tm.history or {}
                -- CODEX RELIEF-3: show the approval question only if the opened chat still binds its offer.
                local bound = A.RescueBindCall and A.RescueBindCall(ctx, p.rescue)
                local text = p.rescue and not bound and p.fallbackText or p.text
                table.insert(tm.history,{role='assistant',text=text})
                S.delivered[id]=true
                -- CLAUDE (Codex paused) 556 ADDON-API-1: a report opened into the chat is announced to a listening add-on
                if A.AddonEmit then pcall(A.AddonEmit,'officer_report',{id=id,seed=p.seed,text=text}) end
                if tm.display then pcall(tm.display) end
                local cm=rawget(_G,'AIC_Comm_Menu')
                if cm and cm.active and cm.refresh then pcall(cm.refresh) end
            end
            -- Retransmit the exact receipt until native custody acknowledges it; never append again.
            send('call_received',{id=id,seed=p.seed})
        end
    end
end
function A.OfficerCallStatus(_,raw)
    local p=packet(raw)
    if not p or p.epoch~=epoch then return false end
    if p.op=='sync' then S.synced=true;return true end
    if p.op=='begin' then
        local rev=tonumber(p.revision)
        if not rev or rev<=S.revision then return false end
        S.snapshot={revision=rev,calls={}};return true
    elseif p.op=='item' then
        if not S.snapshot or tonumber(p.revision)~=S.snapshot.revision then return false end
        local q=reportOf(p);if not q then S.snapshot.bad=true;return false end
        S.snapshot.calls[q.id]=q;return true
    elseif p.op=='end' then
        local snap=S.snapshot
        if not snap or tonumber(p.revision)~=snap.revision or snap.bad then return false end
        S.calls=snap.calls;S.revision=snap.revision;S.snapshot=nil
        for id in pairs(S.calls) do S.submit[id]=nil end
        for id in pairs(S.opened) do if not S.calls[id] then S.opened[id]=nil end end
        mirror();return true
    elseif p.op=='admitted' or p.op=='opened' then
        if S.settled[p.id] then return false end
        local q=reportOf(p);if not q then return false end
        S.calls[q.id]=q;S.submit[q.id]=nil
        if p.op=='opened' then S.opened[q.id]=q;landOpened() end
        mirror();return true
    elseif p.op=='rejected' then
        local candidate=S.submit[p.id]
        if not candidate or not candidate.report.consult or candidate.report.seed~=p.seed then return false end
        S.submit[p.id]=nil
        return true
    elseif p.op=='done' then
        local q=S.calls[p.id] or (S.submit[p.id] and S.submit[p.id].report)
        if not q or q.seed~=p.seed then return false end
        S.calls[p.id]=nil;S.submit[p.id]=nil;S.opened[p.id]=nil;S.settled[p.id]=true
        mirror();return true
    end
    return false
end
function A.OfficerCallPoll()
    if not S.synced then send('call_sync',{epoch=epoch});return end
    local ready=not A.TuneGet or A._tuneLoaded==true
    -- Enable/drain native custody before offering any new entry, including across a setting transition.
    send('call_poll',{epoch=epoch,ready=ready,enabled=A.REPORT_BY_CALL==true,wait=waitSeconds(),gap=A.OfficerCallGap()})
    for _,x in pairs(S.submit) do
        local p=x.report
        send('officer_call',{epoch=epoch,id=p.id,seed=p.seed,cmdid=p.cmdid,body=p.fallbackText or p.text,sender=p.who,
            title=p.title,urgent=p.urgent,wait=p.wait,wire=x.wire,prioritykey=p.prioritykey or '',consult=p.consult})
    end
    if ready then landOpened() end
    mirror()
end
if RegisterEvent then
    RegisterEvent("AIChat.officer_call_state",A.OfficerCallStatus)
    RegisterEvent("AIChat.poll",function() A.OfficerCallPoll() end)
end
note('aic_officer_calls.lua loaded')
