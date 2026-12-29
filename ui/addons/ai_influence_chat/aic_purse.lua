-- #899: the player's approval, ceilings and protected savings. No money moves here.
AI_Influence = AI_Influence or {}
local A = AI_Influence
A.PURSE = { floor = 1000000, goal = 0 }
A.PURSE_DECIDERS = { player = true }
local HELD = { APPROVED=true, HELD=true, YOURS=true, UNDER_WAY=true, AT_YARD=true }
local permit -- one use, created only by a completed approval press sequence
local function finite(v)
    v=tonumber(v)
    if v and v==v and v~=math.huge and v~=-math.huge then return v end
end
local function realnow() return (GetCurRealTime and tonumber(GetCurRealTime())) or 0 end
local function log(m) if DebugError then DebugError('[AICHAT][PURSE] '..tostring(m)) end end
function A.PurseFree(balance, records, exclude)
    balance=finite(balance)
    if not balance or balance<0 then return nil end
    local floor=finite(A.PURSE.floor)
    if not floor or floor<0 then return nil end
    if records~=nil and type(records)~='table' then return nil end
    local committed=0
    for _,r in pairs(records or {}) do
        if type(r)~='table' then return nil end
        if r.id~=exclude and HELD[r.st] then
            local c=finite(r.ceil)
            if not c or c<0 then return nil end
            committed=committed+c
        end
    end
    return balance-floor-committed,committed,floor
end
function A.PurseCeiling(r)
    if type(r)~='table' or r.st~='OPEN' or r.dl~=true then return nil,'The request has not reached you, or is no longer open.' end
    local version=finite(r.v)
    if not tostring(r.id or ''):match('^R%d+$') or not version or version<1 or version~=math.floor(version) then return nil,'The request identity is unavailable.' end
    local estimate,need=finite(r.asked),finite(r.need)
    if not estimate or not need or estimate<0 or estimate>need or need>90071992547409 then return nil,'The requested work does not match the recorded need.' end
    if not r.yardP or r.yardP=='' then return nil,'No yard has supplied a usable price.' end
    local tol=A.UPKEEP_CFG and finite(A.UPKEEP_CFG.tol)
    if tol~=5 and tol~=15 and tol~=30 then return nil,'The price allowance is unavailable.' end
    return math.ceil(estimate*(1+tol/100))
end
local function identity(r,ceiling)
    return tostring(r.id)..'|'..tostring(r.v)..'|hull|'..tostring(ceiling)
end
-- First press arms this exact version/line/ceiling for ten REAL seconds. Second
-- approves within FREE; crossing the reserve names the dip and needs a third.
-- A redraw never approves anything and a changed version never inherits an arm.
function A.PursePress(r,balance,records,rt)
    permit=nil
    balance=finite(balance)
    local ceiling,why=A.PurseCeiling(r)
    if not ceiling then A._purseArm=nil return false,why end
    local free,committed,floor=A.PurseFree(balance,records)
    if free==nil then A._purseArm=nil return false,'Your balance or reserve has not been read yet.' end
    if balance<ceiling then A._purseArm=nil return false,'Your balance cannot cover that ceiling.' end
    rt=finite(rt) or realnow()
    local key=identity(r,ceiling)
    local p=A._purseArm
    if not p or p.key~=key or rt-p.t>10 or rt<p.t then
        A._purseArm={key=key,t=rt,ceiling=ceiling}
        return false,'Confirm approval up to '..ceiling..' Cr.'
    end
    local dip=math.max(0,ceiling-free)
    if dip>0 and (not p.third or p.dip~=dip or p.floor~=floor or p.committed~=committed) then
        p.third,p.dip,p.floor,p.committed=true,dip,floor,committed
        return false,'Below your reserve by '..math.ceil(dip)..' Cr - press again.'
    end
    A._purseArm=nil
    local approval={ceiling=ceiling,floor=floor,belowReserve=dip>0,dip=dip,version=r.v}
    permit={approval=approval,id=r.id,key=key,t=p.t,floor=floor,dip=dip,belowReserve=dip>0}
    return true,approval
end
function A.PurseButton(r,rt)
    local ceiling=A.PurseCeiling(r)
    if not ceiling then return 'APPROVAL UNAVAILABLE',false end
    local p=A._purseArm
    rt=finite(rt) or realnow()
    if p and p.key==identity(r,ceiling) and rt>=p.t and rt-p.t<=10 then
        if p.third then return 'BELOW YOUR RESERVE BY '..math.ceil(p.dip)..' Cr - PRESS AGAIN',true end
        return 'CONFIRM - UP TO '..ceiling..' Cr',true
    end
    return 'APPROVE - UP TO '..ceiling..' Cr',true
end
-- Only an actual approving press calls this. A model or a displayed estimate
-- cannot mint the payment identity. Final wallet/floor/price checks run in MD.
function A.PurseDecide(r,who,approval)
    if who~='player' or A.PURSE_DECIDERS[who]~=true then return false,'Only you may approve this expense.' end
    local ceiling,why=A.PurseCeiling(r)
    if not ceiling then return false,why end
    if type(approval)~='table' or not permit or permit.approval~=approval or permit.id~=r.id or permit.key~=identity(r,ceiling) or approval.version~=r.v or approval.ceiling~=ceiling then return false,'The request changed; approve its current figures.' end
    if approval.floor~=permit.floor or approval.dip~=permit.dip or approval.belowReserve~=permit.belowReserve then permit=nil return false,'The approval changed; press again.' end
    local rt=realnow()
    if rt<permit.t or rt-permit.t>10 then permit=nil return false,'The approval expired; press again.' end
    local count=finite(r.nApproved or 0)
    if not count or count<0 or count~=math.floor(count) or count>=1000000000 then return false,'The approval record is unavailable.' end
    if not AddUITriggeredEvent then return false,'The approval cannot be sent.' end
    permit=nil
    r.nApproved=count+1
    r.ceil,r.floor,r.br,r.dip=ceiling,approval.floor,approval.belowReserve,approval.dip
    r.pid='upk_'..tostring(r.id)..'_'..r.nApproved
    r.st='APPROVED'
    if A.UpkeepSave then A.UpkeepSave() end
    local ok,err=pcall(AddUITriggeredEvent,'ai_influence','upkeep_decide',{
        rid=r.id,v=r.v,ceiling=r.ceil,floor=r.floor,belowReserve=r.br and 1 or 0,dip=r.dip,pid=r.pid,alone=r.alone and 1 or 0})
    log('APPROVAL '..tostring(r.id)..' version='..tostring(r.v)..' ceiling='..ceiling..' pid='..r.pid..(ok and ' sent; no purchase yet' or ' waiting for delivery'))
    if not ok then return false,'Your approval is recorded but has not reached the ship: '..tostring(err) end
    return true,'Your approval was sent; payment and completion are reported separately.'
end
function A.PurseKeep(balance,rt)
    balance=finite(balance)
    if not balance or balance<0 then return false,'Your balance has not been read yet.' end
    rt=finite(rt) or realnow()
    local amount=math.floor(balance/100000)*100000
    local p=A._purseKeep
    if not p or p.amount~=amount or rt<p.t or rt-p.t>10 then
        A._purseKeep={amount=amount,t=rt}
        return false,'Confirm keeping '..amount..' Cr in reserve.'
    end
    A._purseKeep=nil
    if not A.TuneSet then return false,'The reserve setting is unavailable.' end
    local ok,why=A.TuneSet('u_floor',amount)
    if not ok then return false,why end
    return true,'Reserve kept at '..amount..' Cr.'
end
log('aic_purse.lua loaded')
