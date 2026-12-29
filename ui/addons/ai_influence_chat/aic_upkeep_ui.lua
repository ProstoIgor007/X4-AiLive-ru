-- #899: POWER > REQUESTS. Existing hub palette/widgets; read-only rendering.
-- Approval is a separate actual click path through the purse's expiring presses.
AI_Influence=AI_Influence or {}
local A=AI_Influence
local U={page=1,msg=''}
local function now() return (GetCurTime and tonumber(GetCurTime())) or 0 end
local function realnow() return (GetCurRealTime and tonumber(GetCurRealTime())) or 0 end
local function log(s) if DebugError then DebugError('[AICHAT][UPKUI] '..tostring(s)) end end
local function credits(v)
    if v==nil then return 'not read yet' end
    v=tonumber(v)
    if not v or v~=v or v==math.huge or v==-math.huge then return 'not read yet' end
    local c=math.floor(math.abs(v)*100+0.5);local n=math.floor(c/100)
    local s=string.format('%.0f',n):reverse():gsub('(%d%d%d)','%1,'):reverse():gsub('^,','')
    local cents=c-n*100
    local tail=cents>0 and ('.'..string.format('%02d',cents)) or ''
    return (v<0 and '-' or '')..s..tail..' Cr'
end
local function shipname(r)
    for _,o in ipairs(A._corpsOfficers or {}) do if o.id==r.sid then return tostring(o.ship or r.sid),o end end
    return tostring(r.sn or r.sid)
end
function A.UpkeepView(state,account,page)
    state=state or (A.UpkeepState and A.UpkeepState()) or {records={},history={},blocked={}}
    account=account or (A.AcctState and A.AcctState()) or {}
    local rows={}
    for _,r in pairs(state.records or {}) do if r.dl==true then rows[#rows+1]=r end end
    table.sort(rows,function(a,b)
        if (a.band=='critical')~=(b.band=='critical') then return a.band=='critical' end
        return a.f<b.f or (a.f==b.f and a.id<b.id)
    end)
    local pages=math.max(1,math.ceil(#rows/8));page=math.max(1,math.min(pages,math.floor(tonumber(page) or 1)))
    local visible={};for i=(page-1)*8+1,math.min(#rows,page*8) do visible[#visible+1]=rows[i] end
    local free,held,floor
    if A.PurseFree then free,held,floor=A.PurseFree(account.bal,state.records) end
    local blocked=0;for _ in pairs(state.blocked or {}) do blocked=blocked+1 end
    return {rows=visible,total=#rows,page=page,pages=pages,balance=account.bal,free=free,held=held,
        floor=floor or (A.PURSE and A.PURSE.floor),goal=A.PURSE and A.PURSE.goal or 0,
        history=state.history or {},ready=state.ready==true and A._tuneLoaded==true,blocked=blocked}
end
function A.UpkeepOpen()
    local hub=rawget(_G,'AIC_Hub_Menu')
    if not (hub and A._acct) then return false end
    A._acct.view='REQUESTS';hub.tab='POWER';U.page=1
    if hub.refresh then hub.refresh() end
    return true
end
function A.UpkeepApprove(id)
    if A._tuneLoaded~=true then return false,'Your saved settings have not been read yet.' end
    local s=A.UpkeepState and A.UpkeepState()
    local r=s and s.records[id]
    if not (r and A.PursePress and A.PurseDecide and A.AcctState) then return false,'This request is no longer available.' end
    local bal=A.AcctState().bal
    local ok,result=A.PursePress(r,bal,s.records)
    if not ok then U.msg=tostring(result);return false,U.msg end
    local sent,msg=A.PurseDecide(r,'player',result)
    U.msg=tostring(msg);return sent,U.msg
end
local function requestLabel(r,o)
    local captain=o and o.name or (r.off and r.off.n) or 'Captain'
    local sector=o and o.sector or r.sec or 'position unreported'
    return r.id..' | '..tostring(captain)..' | '..tostring(sector)..' | '..tostring(r.st):gsub('_',' ')
end
function A.UpkeepDraw(frame,x,y,w,h)
    local hub=rawget(_G,'AIC_Hub_Menu');local K=hub and hub.kit
    local Helper=rawget(_G,'Helper')
    if not (K and Helper) then return end
    local C=K.TOK;local V=A.UpkeepView(nil,nil,U.page);U.page=V.page
    -- This read refreshes the purse, never files a request or authorizes a spend.
    if not U.asked or realnow()-U.asked>=10 then
        U.asked=realnow()
        if AddUITriggeredEvent then pcall(AddUITriggeredEvent,'ai_influence','acct_read') end   -- GEMINI UI-EVENT-2ARG-1 (#200)
    end
    local t=frame:addTable(4,{tabOrder=K.nextTab(),x=x,y=y,width=w,maxVisibleHeight=h,
        highlightMode='off',backgroundID='solid',backgroundColor=C.panel})
    t:setColWidthPercent(1,28);t:setColWidthPercent(2,28);t:setColWidthPercent(3,22)
    local function text(s,col)
        local r=t:addRow(false,{})
        r[1]:setColSpan(4):createText(K.ascii(s),{color=col or C.value,wordwrap=true})
        return r
    end
    local function button(cell,label,active,fn)
        cell:createButton({active=active==true,bgColor=C.btn}):setText(K.ascii(label),{halign='center',color=C.value})
        cell.handlers.onClick=function() fn();if hub.refresh then hub.refresh() end end
    end
    text('REQUESTS FOR REPAIRS AND SUPPLIES',C.heading)
    text('Balance '..credits(V.balance)..' | Reserve '..credits(V.floor)..' | Committed '..credits(V.held)..' | FREE '..credits(V.free),C.label)
    text('Saving for '..(V.goal>0 and credits(V.goal) or 'nothing set')..'. Your reserve protects your savings.',C.dim)
    local keep=t:addRow(true,{})
    keep[1]:setColSpan(2)
    button(keep[1],'KEEP WHAT I HAVE',V.balance~=nil,function()
        local _,msg=A.PurseKeep(V.balance);U.msg=tostring(msg)
    end)
    keep[3]:setColSpan(2):createText('SETTINGS > MILITARY > FLEET SERVICE',{color=C.dim,wordwrap=true})
    text('A yard service needs your approval. The named ceiling is held until service, cancellation or lapse. Nothing is bought merely by opening this page.',C.dim)
    if U.msg~='' then text(U.msg,C.accent) end
    if not V.ready then text('Reading fleet service records and saved settings...',C.dim);return end
    if A.UPKEEP_CFG and A.UPKEEP_CFG.requests==false then text('New fleet service requests are OFF in SETTINGS. Existing decisions remain on record.',C.accent) end
    if V.blocked>0 then text(V.blocked..' more ships wait for space on the docket.',C.accent) end
    if V.total==0 then text('No fleet service requests are currently on your docket.',C.dim) end
    for _,r in ipairs(V.rows) do
        local name,o=shipname(r)
        text(name..' ('..r.sid..') - '..requestLabel(r,o),r.band=='critical' and C.bad or C.heading)
        local estimate=r.yardP and (credits(r.asked)..' at '..r.yardP) or 'waiting for a usable yard quote'
        local reason=r.kindW=='REQUEST' and tostring(r.why or '') or
            ((r.sc=='off') and "From the ship's log; captains do not write requests (your setting)." or "From the ship's log; her captain's statement is unavailable.")
        local age=math.max(0,now()-(tonumber(r.f) or now()))
        text('At inspection: hull '..string.format('%.1f',tonumber(r.hull) or 0)..'% | Engineer ceiling '..(r.eng and (math.floor(r.eng)..'% (not guaranteed)') or 'unknown')
            ..' | Facts: '..tostring(r.band)..(r.claim and (' | Captain says: '..r.claim) or '')..' | '..math.floor(age/60)..' min ago',C.label)
        text((A.UpkeepLineText and A.UpkeepLineText(r) or 'Hull repair to 100%')..': '..estimate..'. '..reason..(V.goal>0 and (' Saving for '..credits(V.goal)..'; your reserve protects it.') or ''),C.value)
        if r.serviceWhy and r.serviceWhy~='' then text(r.serviceWhy,C.accent) end
        local b=t:addRow(true,{})
        b[1]:setColSpan(2)
        local label,can=A.PurseButton(r)
        if r.atReview then label='PAY AT DOCK: '..label end
        button(b[1],label,can and V.balance~=nil,function() A.UpkeepApprove(r.id) end)
        b[3]:setColSpan(2)
        button(b[3],'REFUSE',r.st=='OPEN',function()
            local ok=A.UpkeepReject(r)
            U.msg=ok and ('Refused '..r.id..'.') or 'The request changed before your decision.'
        end)
    end
    local nav=t:addRow(true,{})
    button(nav[1],'NEWER',V.page>1,function() U.page=U.page-1 end)
    nav[2]:setColSpan(2):createText('PAGE '..V.page..' / '..V.pages..' - '..V.total..' ON DOCKET',{halign='center',color=C.label})
    button(nav[4],'OLDER',V.page<V.pages,function() U.page=U.page+1 end)
    text('RECENT DECISIONS AND OUTCOMES',C.heading)
    for _,e in ipairs(V.history) do text(tostring(e.id)..' - '..tostring(e.s),C.dim) end
    if #V.history==0 then text('No service outcome has been recorded.',C.dim) end
    if hub.keepScroll then hub.keepScroll('upkeep_'..V.page,t) end
end

function A.UpkeepBoardLine()
    local s=A.UpkeepState and A.UpkeepState();if not (s and s.ready) then return nil end
    local n,urgent=0,0
    for _,r in pairs(s.records) do if r.dl and r.st=='OPEN' then n=n+1;if r.band=='critical' then urgent=urgent+1 end end end
    if n==0 then return nil end
    return {kind='REQUESTS',color='accent',icon='aic_corps_ord_security',pri=2,
        text=n..' requests for repairs and supplies wait for you'..(urgent>0 and (' - '..urgent..' urgent.') or '.'),
        act={{label='OPEN',act='req_open',arg=''}}}
end

-- Only a deliberately named request consumes a spoken confirmation. Bare
-- confirm / confirm <verb> remain with the established command/payment reader.
function A.UpkConfirmLine(line,ctx)
    local id=tostring(line or ''):match('^%s*[Cc][Oo][Nn][Ff][Ii][Rr][Mm]%s+([Rr]%d+)%s*$')
    if not id then return false end
    id=id:upper()
    if not ctx or ctx.courier or not (A.IsOwnCrew and A.IsOwnCrew(ctx)) then return true,'That fleet service approval must be given to your own crew or on POWER, REQUESTS.' end
    local s=A.UpkeepState and A.UpkeepState();local r=s and s.records[id]
    if not (s and s.ready and r and r.st=='OPEN' and r.dl) then return true,'That delivered fleet service request is not open for approval.' end
    local ok,why=A.UpkeepApprove(id)
    return true,'FLEET SERVICE: '..tostring(why)
end

log('aic_upkeep_ui.lua loaded')
