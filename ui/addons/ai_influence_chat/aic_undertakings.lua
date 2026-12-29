-- CODEX SPEC-754 / POWER-AMD-1: one kind-bearing undertaking owner.
-- This first adapter observes existing decisions. It neither issues orders nor asks a model.
-- Private records and their versions are distinct from the player's acquired intel snapshots.
local A = AI_Influence or {}; AI_Influence = A
A.UNDERTAKING_CFG = A.UNDERTAKING_CFG or { mode = 1 }
if A.UNDERTAKING_CFG.access==nil then A.UNDERTAKING_CFG.access=1 end
local INDEX = "aic_undertakings"
local LIMIT, VERSIONS, BYTES = 64, 12, 9000
local KINDS = { military=true, economic=true, diplomatic=true, social=true }
local LEVELS = { campaign=0, undertaking=0, operation=1, mission=2, task=3 }
local STATES = { PROPOSED=true, AUTHORIZED=true, ACTIVE=true, PAUSED=true, CLOSED=true }
local R = { epoch=0, cache={}, wait={}, loading=false }
local function log(s) if DebugError then DebugError("[AICHAT][UNDERTAKING] " .. tostring(s)) end end
local function copy(x)
    if type(x) ~= "table" then return x end
    local t = {}; for k,v in pairs(x) do t[k]=copy(v) end; return t
end
local function finite(n) return type(n)=="number" and n==n and n>=0 and n<math.huge end
local function clean(s, n)
    return type(s)=="string" and #s>0 and #s<=(n or 120) and not s:find("[%c|]")
end
local function token(s) return type(s)=="string" and s:match("^npcm?%d+$")~=nil end
local function opaqueId(r,source,serial)
    -- Do not expose the private global record ordinal through a learned record's public ID.
    local s=r.play..":"..r.branch..":"..source..":"..serial
    local h,j=5381,2166136261
    for i=1,#s do h=(h*33+s:byte(i))%4294967296;j=(j*65599+s:byte(i))%4294967296 end
    return "ut"..string.format("%08x%08x",h,j)
end
local function seconds()
    local ok,n=pcall(function() return A.GameSeconds and A.GameSeconds() end)
    return ok and finite(n) and n or nil
end
local function lineage()
    local ok,j=pcall(function() return A.JournalStatus and A.JournalStatus() end)
    if not ok or type(j)~="table" then return end
    local p,b=tostring(j.playId or ""),tostring(j.branch or "")
    if not p:match("^%d+$") or p=="0" or not b:match("^%d+$") then return end
    return p,b,p..":"..b
end
local function current()
    local p,b,key=lineage()
    if not key then return end
    if R.key~=key then
        R={key=key,play=p,branch=b,epoch=R.epoch+1,cache={},wait={},loading=false}
    end
    return R
end
function A.UndertakingAccessMode()
    -- A saved restrictive choice must load before personal knowledge can be disclosed.
    if (A.TuneGet or rawget(_G,"RegisterEvent")) and A._tuneLoaded~=true then return nil end
    return A.UNDERTAKING_CFG.access==1 and 1 or 0
end
function A.UndertakingOn()
    -- A stored OFF must hydrate before any boot poll can observe a default-ON event.
    if A.TuneGet and A._tuneLoaded~=true then return false end
    return A.UNDERTAKING_CFG.mode==1
end
-- A malformed/nonempty or future record is held, never replaced with an empty registry.
local function blank(card,raw) return card==nil and (raw==nil or raw=="") end
local function fits(card)
    if not A.CodecPreflight then return false end
    return pcall(A.CodecPreflight,card,BYTES)
end
local function cardFor(value,field)
    local c=A.NewCard and A.NewCard() or {}; c[field]=value; return c
end
local function save(value,field,tok)
    local c=cardFor(value,field)
    if not fits(c) or not A.StoreCard then return false end
    local ok,result=pcall(A.StoreCard,tok,c)
    return ok and result==true  -- queued, NOT native durability proof
end
local function ensure(cb)
    local r=current()
    if not r or not A.LoadCard then if cb then cb(nil,"no lineage/store") end; return end
    if r.index then if cb then cb(r) end; return end
    if r.bad then if cb then cb(nil,r.bad) end; return end
    if cb then r.wait[#r.wait+1]=cb end
    if r.loading then return end
    r.loading=true
    A.LoadCard(INDEX,function(c,raw)
        if current()~=r then return end
        local x=type(c)=="table" and c.undertakings or nil
        if blank(c,raw) then x={schema=1,play=r.play,serial=0,entries={}} end
        if type(x)~="table" or x.schema~=1 or x.play~=r.play or type(x.entries)~="table"
            or not finite(x.serial) or x.serial%1~=0 or x.serial>9007199254740000 or #x.entries>LIMIT then
            r.bad="unreadable registry/lineage"; log(r.bad)
        else
            local seen,ids={},{}
            for _,e in ipairs(x.entries) do
                if type(e)~="table" or not clean(e.id,100) or not clean(e.source,256)
                    or #e.id~=18 or not e.id:match("^ut%x+$") or seen[e.source] or ids[e.id] then
                    r.bad="invalid registry entry"; break
                end
                seen[e.source],ids[e.id]=true,true
            end
            if not r.bad then r.index=x end
        end
        r.loading=false; local w=r.wait; r.wait={}
        for _,f in ipairs(w) do
            if r.bad then f(nil,r.bad) else f(r) end
        end
    end)
end
local function entry(r,source)
    for _,e in ipairs(r.index.entries) do if e.source==source then return e end end
end
local function loadRecord(r,e,cb)
    if r.cache[e.id] then if cb then cb(r.cache[e.id]) end; return end
    r.reads,r.readErrors=r.reads or {},r.readErrors or {}
    if r.readErrors[e.id] then if cb then cb(nil,r.readErrors[e.id]) end; return end
    if r.reads[e.id] then
        if cb then table.insert(r.reads[e.id],cb) end
        return
    end
    local wait=cb and {cb} or {};r.reads[e.id]=wait
    local function finish(x,why)
        if current()~=r then return end
        if x then r.cache[e.id]=r.cache[e.id] or x
        else r.readErrors[e.id]=why;log("record held "..e.id..": "..tostring(why)) end
        r.reads[e.id]=nil
        for _,f in ipairs(wait) do
            -- An earlier queued mutation may have committed a newer version. Never replay the old read over it.
            local ok=pcall(f,r.cache[e.id],why)
            if not ok then log("read callback failed for "..e.id) end
        end
    end
    A.LoadCard(e.id,function(c)
        if current()~=r then return end
        if r.cache[e.id] then finish(r.cache[e.id]); return end
        local x=type(c)=="table" and c.undertaking or nil
        if type(x)~="table" or x.schema~=1 or x.id~=e.id or x.source~=e.source
            or x.play~=r.play or not KINDS[x.kind] or LEVELS[x.level]==nil or not clean(x.name,40)
            or not clean(x.owner,40) or not clean(x.target,40)
            or type(x.versions)~="table" or #x.versions<1 or #x.versions>VERSIONS
            or type(x.knowers)~="table" or #x.knowers<1 or #x.knowers>8 then
            finish(nil,"missing/unreadable undertaking"); return
        end
        for _,tk in ipairs(x.knowers) do if not token(tk) then finish(nil,"invalid knower"); return end end
        for i,v in ipairs(x.versions) do
            if type(v)~="table" or v.id~=x.id or v.sid~=x.id.."r"..i or v.revision~=i
                or not STATES[v.lifecycle] or not clean(v.text,200)
                or v.objective~="UNKNOWN" or v.kind~=x.kind or v.level~=x.level
                or v.owner~=x.owner or v.target~=x.target
                or (v.receipt~="ACCEPTED" and v.receipt~="NO ORDER GIVEN")
                or (v.observedAt~=nil and not finite(v.observedAt)) then
                finish(nil,"invalid version"); return
            end
        end
        finish(x)
    end)
end
local function mint(x)
    if not A.UndertakingOn() or not A.KnowMint then return end
    local v=x.versions[#x.versions]
    local _,_,key=lineage()
    if v then A.KnowMint(v.sid,v.text,"strategic",copy(x.knowers),x.owner,nil,x.owner,function()
        local _,_,nowKey=lineage()
        return nowKey==key and A.UndertakingOn()
    end) end
end
local function specOK(s)
    if type(s)~="table" or not KINDS[s.kind] or LEVELS[s.level]==nil
        or not clean(s.source,256) or not clean(s.owner,40) or s.owner=="player"
        or not clean(s.target,40) or s.target==s.owner or not clean(s.sector,120)
        or not clean(s.text,200) or (not finite(s.observedAt) and not (s.observedAt==nil and s.timeUnknown==true)) or not STATES[s.lifecycle]
        or type(s.knowers)~="table" or #s.knowers<1 or #s.knowers>8 then return false end
    local seen={}; for _,t in ipairs(s.knowers) do if not token(t) or seen[t] then return false end; seen[t]=true end
    return true
end
local function snapshot(x,s,revision)
    local play,branch=lineage() -- observation lineage may differ from the record's creation branch
    return { id=x.id,sid=x.id.."r"..revision,revision=revision,kind=x.kind,level=x.level,
        owner=x.owner,target=x.target,sector=x.sector,parent=x.parent,name=x.name,
        lifecycle=s.lifecycle,receipt=s.receipt or "NO ORDER GIVEN",objective="UNKNOWN",text=s.text,observedAt=s.observedAt,
        source=x.source,play=play,branch=branch }
end
-- Callback result is ACCEPTED/NO ORDER GIVEN/REFUSED and means only record admission.
-- Parent existence and exact owner/kind are checked before a child can be admitted.
function A.UndertakingObserve(s,cb)
    local function answer(x,why) if cb then cb(x and copy(x) or nil,why) end end
    if not A.UndertakingOn() or not specOK(s)
        or (s.receipt~=nil and s.receipt~="ACCEPTED" and s.receipt~="NO ORDER GIVEN") then answer(nil,"REFUSED"); return end
    s=copy(s)
    ensure(function(r,why)
        if not r or not A.UndertakingOn() then answer(nil,why or "REFUSED"); return end
        local old=entry(r,s.source)
        if old then loadRecord(r,old,function(x,e)
            if x then mint(x) end -- reconcile a mint held by OFF/load; KnowMint deduplicates its SID
            answer(x,e or "NO ORDER GIVEN")
        end); return end
        local function insert(parent)
            if current()~=r or not A.UndertakingOn() then answer(nil,"REFUSED"); return end
            if LEVELS[s.level]>0 and (not parent or parent.kind~=s.kind or parent.owner~=s.owner
                or parent.target~=s.target or LEVELS[parent.level]+1~=LEVELS[s.level]
                or parent.versions[#parent.versions].lifecycle=="CLOSED") then answer(nil,"REFUSED parent"); return end
            if #r.index.entries>=LIMIT then answer(nil,"REFUSED capacity"); return end
            local ix=copy(r.index); ix.serial=ix.serial+1
            local id=opaqueId(r,s.source,ix.serial)
            for _,e in ipairs(ix.entries) do if e.id==id then answer(nil,"REFUSED identity collision"); return end end
            local taken={}; for _,e in ipairs(ix.entries) do if e.name then taken[e.name]=true end end
            if not A.OpNameCompose then answer(nil,"REFUSED naming unavailable"); return end
            local x={schema=1,id=id,play=r.play,branch=r.branch,source=s.source,
                owner=s.owner,target=s.target,sector=s.sector,kind=s.kind,level=s.level,
                parent=parent and parent.id or nil,name=A.OpNameCompose(s.owner,id,taken),
                knowers=copy(s.knowers),versions={}}
            s.text=s.level:upper().." "..x.name..": "..s.text
            if not clean(s.text,200) then answer(nil,"REFUSED secret length"); return end
            x.versions[1]=snapshot(x,s,1)
            ix.entries[#ix.entries+1]={id=id,source=s.source,name=x.name}
            if not fits(cardFor(ix,"undertakings")) or not fits(cardFor(x,"undertaking")) then
                answer(nil,"REFUSED capacity"); return
            end
            -- Reserve the identity first: a partially landed write never reuses an ID/source.
            if not save(ix,"undertakings",INDEX) then answer(nil,"REFUSED store"); return end
            r.index=ix
            if not save(x,"undertaking",id) then answer(nil,"REFUSED store"); return end
            r.cache[id]=x; mint(x); log("admitted "..x.id.." "..x.level)
            answer(x,"ACCEPTED")
        end
        if LEVELS[s.level]==0 then
            if s.parent then answer(nil,"REFUSED parent") else insert(nil) end
        else
            local pe=entry(r,s.parent or "")
            if not pe then answer(nil,"REFUSED parent"); return end
            loadRecord(r,pe,insert)
        end
    end)
end
-- Explicit revision with the same source identity; never infer completion from a missing key.
function A.UndertakingClose(source,at,text,cb)
    if not A.UndertakingOn() or not finite(at) or not clean(text,200) then if cb then cb(false) end; return end
    ensure(function(r)
        if not r or not A.UndertakingOn() then if cb then cb(false) end; return end
        local e=entry(r,source); if not e then if cb then cb(false) end; return end
        loadRecord(r,e,function(x)
            if not x or not A.UndertakingOn() then if cb then cb(false) end; return end
            local last=x.versions[#x.versions]
            if last.lifecycle=="CLOSED" then if cb then cb(true) end; return end
            if (last.observedAt and at<last.observedAt) or #x.versions>=VERSIONS then if cb then cb(false) end; return end
            local n=copy(x); n.versions[#n.versions+1]=snapshot(n,{lifecycle="CLOSED",receipt=last.receipt,text=text,observedAt=at},#n.versions+1)
            if not save(n,"undertaking",n.id) then if cb then cb(false) end; return end
            r.cache[n.id]=n; mint(n); if cb then cb(true) end
        end)
    end)
end
-- DEC93: genuine personal holdings survive a lower profile; the restrictive alternative keeps the old access floor.
-- Historical knowledge stays obtainable with observation OFF; OFF stops new records/mints only.
function A.UndertakingSecrets(viewer,k)
    viewer=type(viewer)=="table" and viewer or {}
    local out,limit={},math.max(0,math.min(12,tonumber(k) or 6))
    local access=A.UndertakingAccessMode()
    if access==nil or not token(viewer.token) then return out end
    local dom=","..tostring(viewer.domain or "")..","
    if access==0 and (viewer.tier~="high" or not dom:find(",military,",1,true)) then return out end
    local r=current(); if not r then return out end
    if not r.index then ensure(); return out end
    for _,e in ipairs(r.index.entries) do
        local x=r.cache[e.id]
        if not x then loadRecord(r,e)
        elseif x.owner==viewer.faction_id and x.kind=="military" then
            local held=false; for _,tk in ipairs(x.knowers) do if tk==viewer.token then held=true end end
            if held then
                local v=x.versions[#x.versions]
                out[#out+1]={sid=v.sid,skey=v.sid,tt=v.text,src=x.owner,other=x.target,
                    vis="secret-strategic",ap="military",org=x.owner,cred=100,
                    _level=LEVELS[x.level],_at=v.observedAt or -1}
            end
        end
    end
    -- Preserve access to the campaign itself when a wave has many subordinate ship missions.
    table.sort(out,function(a,b)
        if a._level~=b._level then return a._level<b._level end
        if a._at~=b._at then return a._at>b._at end
        return a.sid<b.sid
    end)
    while #out>limit do table.remove(out) end
    for _,s in ipairs(out) do s._level=nil;s._at=nil end
    return out
end
-- Never grant latest state from an old SID. Exact learned text/version is the access capability.
function A.UndertakingView()
    local learned,ids={},{}
    for _,e in ipairs(type(A._intelMirror)=="table" and A._intelMirror or {}) do
        if e.owner=="player" and not e.lie and not e.dispute and not e.disputed and type(e.tt)=="string" then
            local key=tostring(e.skey or e.sid or "")
            local id=key:match("^(ut%x+)r%d+$")
            if id and #id==18 and e.sid==key then learned[key]=e;ids[id]=true end
        end
    end
    if next(ids)==nil then return {rows={},viewRevision="",actions={}} end
    local r=current(); local rows={}
    if r and not r.index then ensure() end
    if r and r.index then
        for _,e in ipairs(r.index.entries) do
          if ids[e.id] then
            local x=r.cache[e.id]
            if not x then loadRecord(r,e)
            else
                for i=#x.versions,1,-1 do
                    local v=x.versions[i]; local known=learned[v.sid]
                    if known and known.sid==v.sid and known.tt==v.text then
                        local t=copy(v); t.source=nil; t.branch=nil; t.play=nil; t.sid=nil
                        local now=seconds()
                        local sameClock=v.play==r.play and v.branch==r.branch
                        if type(A.JournalTimeFits)=="function" then
                            local ok,fits=pcall(A.JournalTimeFits,v.play,v.branch,v.observedAt)
                            sameClock=ok and fits==true
                        end
                        t.age=sameClock and now and t.observedAt and now>=t.observedAt and now-t.observedAt or nil
                        t.clockUnknown=t.age==nil; t.actions={}; rows[#rows+1]=t; break
                    end
                end
            end
          end
        end
    end
    table.sort(rows,function(a,b) return a.id<b.id end)
    local visible={}; for _,t in ipairs(rows) do visible[t.id]=true end
    local revision={}
    for _,t in ipairs(rows) do
        if not visible[t.parent] then t.parent=nil end
        revision[#revision+1]=t.id..":"..t.revision..(t.clockUnknown and ":U" or ":K")
    end
    return { rows=rows,viewRevision=table.concat(revision,";"),actions={} }
end
log("aic_undertakings.lua loaded")
