-- aic_mode_news.lua - #912 M4 (SPEC-912 / ALL MODES): THE NEWS, COMPILED. The GNN evening newscast and the vassalage political
-- event were built inline in their handlers (aic_uix.lua "AIChat.newscast" / "AIChat.pol_event"); news is 9.9% of every prompt
-- token live (2026-10-28). Their build is moved here VERBATIM - one provider per piece - and the compiler (aic_compiler.lua
-- CompileDecisionEnvironment) runs the plans; the handlers keep their facts, their checks and their publishing and ask for the
-- compiled text. Gate: tools/newsgate_test.py, every census fixture (tools/newscensus.py) byte for byte against the
-- pre-migration baseline (tools/news_baseline.json). Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][NEWS] " .. tostring(m)) end end

local R = {}
-- ---------------------------------------------------------------- the GNN newscast: T = { warline, devs, snap }
R["news.identity"] = function(T)
    return "You are the anchor of the Galactic News Network (GNN), the evening news of the X4"
        .. " universe (factions: Argon, Antigone, Teladi, Ministry of Finance, Paranid, Holy Order,"
        .. " Zyarth/Split, Free Families, Boron, Terran, Pioneers, Hatikvah, Scale Plate, Buccaneers,"
        .. " plus the hostile Xenon and Kha'ak).\n"
end
-- #912 S1 (F16): the whole feed was labelled verified, engine-measured truth though its developments are reports, invented
-- colour among them; WAR FRONTS and the SNAPSHOT are the engine's (aic_truthclass.lua)
R["news.truth"] = function(T)
    return ((AI_Influence.TruthNewsHeader and AI_Influence.TruthNewsHeader())
        or "THIS CYCLE'S VERIFIED GROUND TRUTH (engine-measured - build on it, never contradict it):\n")
end
R["news.war"] = function(T)
    return (T.warline ~= "" and ("WAR FRONTS: " .. T.warline .. "\n") or "WAR FRONTS: the fronts are relatively quiet this cycle.\n")
end
R["news.developments"] = function(T) return "RECENT DEVELOPMENTS:\n" .. T.devs .. "\n" end
R["news.snapshot"] = function(T)
    if T.snap == "" then return nil end
    -- #912 C5b (SETTINGS o_sitSelect BY NAMES): the war fronts the cycle's news names, and one line for the rest - the snapshot was
    -- the whole galaxy hostility matrix, 3,390 of a newscast's 5,132 characters live (158 pairs, 47 naming a faction in the news)
    if (tonumber(A.SITUATION_SELECT) or 0) >= 1 and A.SnapshotHotSelect and type(T.situation) == "table" and (T.hot or "") ~= "" then
        local line, kept, left = A.SnapshotHotSelect(T.hot, T.situation)
        if line then
            local bits = { "active war fronts: " .. line }
            if (T.econ or "") ~= "" then bits[#bits + 1] = "stations in supply crisis: " .. T.econ end
            if (T.trib or "") ~= "" then bits[#bits + 1] = "tributary tensions: " .. T.trib end
            local ev = A.PromptWhy and A.PromptWhy("news.snapshot")   -- the record: how many kept, and every pair left out
            if ev then
                ev.inc[#ev.inc + 1] = "kept " .. kept .. " named"
                for _, p in ipairs(left) do ev.skip[#ev.skip + 1] = p .. " (named by no news this cycle)" end
            end
            return "GALAXY SNAPSHOT: " .. table.concat(bits, "; ") .. "\n"
        end
    end
    return "GALAXY SNAPSHOT: " .. T.snap .. "\n"
end
R["news.task"] = function(T)
    return "Deliver ONE cohesive news broadcast of 6-10 sentences that flows across the beats with"
        .. " material this cycle - the war fronts, diplomacy and politics, and the economy. Warm and"
        .. " vivid, like a real evening roundup: momentum, cost, what it means for ordinary spacers."
        .. " THEN close with 1-2 SHORT human-interest items purely for colour (a notable death, a"
        .. " wedding, a rare-mineral strike, a strange new invention, a festival, an odd crime) -"
        .. " invent culturally-fitting names. Those colour items are cosmetic ONLY and must NOT imply"
        .. " any change to ships, money, territory or fleets. Some items matter, some are just texture.\n"
end
R["news.output"] = function(T)
    return 'Return STRICT JSON: {"headline":"<12-64 chars, no faction ids>","broadcast":"<the full multi-paragraph newscast>"}'
end
-- ---------------------------------------------------------------- the vassalage political event: T = { vn, sn, hap, mm }
R["pol.identity"] = function(T) return "You are the political correspondent of a galactic news service in the X4 universe. " end
R["pol.situation"] = function(T)
    local s = T.vn .. " is a TRIBUTARY (vassal) of " .. T.sn .. ". Their current loyalty is " .. T.hap .. "/100"
        .. (T.mm and " and they are a DIFFERENT species than their suzerain, so cultural friction runs high" or "")
    if (T.chg or "") ~= "" then s = s .. ". NEW STATE CHANGE SINCE THE LAST REPORT: " .. tostring(T.chg) end
    if (T.last or "") ~= "" then s = s .. ". Previous headline: \"" .. (tostring(T.last):gsub("^Vassalage%s*%-%s*", "")) .. "\"" end
    return s
end
R["pol.task"] = function(T)
    local s = ". Invent ONE political development in this vassalage this cycle - cultural exchange, trade"
        .. " boom, scandal, tribute dispute, an act of loyalty, simmering unrest, or wartime strain -"
        .. " fitting the loyalty level (low loyalty leans to tension/unrest, high leans to harmony)."
        .. " Write it as a vivid 2-3 sentence news item, then give its effect on loyalty."
    if (T.chg or "") ~= "" or (T.last or "") ~= "" then
        s = s .. " Report specifically on what changed"
            .. ((T.chg or "") ~= "" and (" (" .. tostring(T.chg) .. ")") or "")
            .. ((T.last or "") ~= "" and (" and do NOT repeat the headline \"" .. (tostring(T.last):gsub("^Vassalage%s*%-%s*", "")) .. "\".") or ".")
    end
    return s
end
R["pol.output"] = function(T)
    return ' Return STRICT JSON: {"title":"<8-40 chars, no faction ids>","event":"<2-3 sentences>",'
        .. '"happiness_delta":<integer -8 to 8, negative for unrest/scandal, positive for harmony>}'
end

-- CLAUDE (Codex paused) 540 DEAD-WORLD (F): the anchor sees its own last headlines. Nothing is rendered until one is on record.
-- SETTINGS SOCIAL > THE PRESS "Headlines" VARIED* / AS BEFORE (aic_tune.lua s_newsVaried -> A.NEWS.varied 1/0).
A.NEWS = A.NEWS or {}
if A.NEWS.varied == nil then A.NEWS.varied = 1 end
A.NEWS.KEEP = 6
A._newsHeads = A._newsHeads or {}
function A.NewsHeadKeep(head)
    local h = tostring(head or "")
    if h == "" then return end
    local L = A._newsHeads
    L[#L + 1] = h
    while #L > A.NEWS.KEEP do table.remove(L, 1) end
end
R["news.headlines"] = function(T)
    if tonumber(A.NEWS.varied) == 0 then return nil end
    local L = type(A._newsHeads) == "table" and A._newsHeads or {}
    if #L == 0 then return nil end
    local q = {}
    for i = #L, 1, -1 do q[#q + 1] = '"' .. tostring(L[i]) .. '"' end
    return "YOUR LAST HEADLINES, newest first: " .. table.concat(q, "; ") .. ". Tonight's headline must not open with the same words as"
        .. " any of them or follow their shape. Lead it with the single most important NAMED development of this cycle - who did what"
        .. " to whom, or what fell or was signed - taken from the facts above.\n"
end
-- CLAUDE SETUP-1 EVENTS (300, AGENT-WAYS): the commander's house rules for galaxy events - nil with no rule on, so the text is unchanged
R["news.rules"] = function(T) return (A.WorldEventsFor and A.WorldEventsFor("news")) or nil end
R["pol.rules"] = function(T) return (A.WorldEventsFor and A.WorldEventsFor("polevent")) or nil end
-- id, section (contract 4.5), authority (contract 4.3), per mode, in the order each prompt has always been built
local PIECES = {
    news = { { "news.identity", "B", "rules" }, { "news.truth", "A", "rules" }, { "news.war", "C", "engine" },
             { "news.developments", "F", "mixed" }, { "news.snapshot", "C", "engine" }, { "news.task", "H", "rules" },
             { "news.rules", "I", "rules" }, { "news.headlines", "I", "rules" }, { "news.output", "I", "rules" } },   -- news.rules: CLAUDE SETUP-1 (300)
    polevent = { { "pol.identity", "B", "rules" }, { "pol.situation", "C", "engine" }, { "pol.task", "H", "rules" },
                 { "pol.rules", "I", "rules" }, { "pol.output", "I", "rules" } },   -- pol.rules: CLAUDE SETUP-1 (300)
}
A.PLANS = A.PLANS or {}
for _, mode in ipairs({ "news", "polevent" }) do
    A.PLANS[mode] = {}
    for _, d in ipairs(PIECES[mode]) do
        if A.RegisterProvider then
            local ok, err = A.RegisterProvider({ id = d[1], mode = mode, section = d[2], authority = d[3], owner = "aic_mode_news",
                sig = false, why = "a piece of the " .. mode .. " prompt, verbatim", render = R[d[1]] })
            if not ok then log("REGISTRY " .. tostring(err)) end
        end
        A.PLANS[mode][#A.PLANS[mode] + 1] = { r = d[1] }
    end
    A.PLANS[mode][#A.PLANS[mode] + 1] = { m = "the request", fn = function(T, sys) return { { role = "system", content = sys } } end }
end

-- the same pieces in the same order, for a runtime without aic_compiler.lua: the news is never stopped by the compiler
function A.NewsPromptDirect(mode, T)
    local sys = ""
    for _, d in ipairs(PIECES[mode] or {}) do
        local x = R[d[1]](T)
        if x then sys = sys .. x end
    end
    return sys
end
local function compiled(mode, T)
    if not (A.CompileDecisionEnvironment and A.PROVIDERS and A.PROVIDERS[PIECES[mode][1][1]]) then
        log(string.upper(mode) .. " built without the compiler (aic_compiler.lua not loaded) - the same words, no briefing record")
        return A.NewsPromptDirect(mode, T)
    end
    local env = A.CompileDecisionEnvironment({ mode = mode, T = T })
    return (env and env.system) or ""
end
function A.NewscastPrompt(T)
    T.token, T.ctx = T.token or "gnn", T.ctx or { role = "news", real_facid = "gnn" }
    return compiled("news", T)
end
function A.PolEventPrompt(T)
    T.token, T.ctx = T.token or "polevent", T.ctx or { role = "news", real_facid = "gnn" }
    return compiled("polevent", T)
end

-- #906 S2: unread public news, independent of the world ledger's trim.
-- Four short records per existing guarded card. No memory embeddings, model
-- calls, invented voice or game-time expiry. Consumed pages are retired.
local N_TOKEN="aic_news_due"
local PAGE_N=4
local LINE_BYTES=1000   -- four worst-case JSON-escaped lines + metadata stay below12000 bytes
local WINDOW_OLD=128
local WIRE_ROWS=WINDOW_OLD+16
local WIRE_BODY_BYTES=7200
local PAGE_STEPS=32
local CACHE_PAGES=64
if A.NEWS_WIRE_ON==nil then A.NEWS_WIRE_ON=true end
local Q={ready=false,loading=false,first=1,last=0,high=0,pages={},adds={},pol={},polTouched={},polLoaded={},wireAt=0,epoch=0,generation="0"}
A._newsDue=Q
A._polPending=A._polPending or {}
local function newsRt()return (GetCurRealTime and tonumber(GetCurRealTime())) or 0 end
local function newsWall()
    local ok,w=pcall(function()return A.WallNow and A.WallNow()end)
    return ok and tonumber(w) or nil
end
local function newsClock()return newsWall() or newsRt()end
local function newsClip(s,n)
    s=tostring(s or ""):sub(1,n)
    return A.Utf8Clean and A.Utf8Clean(s) or s
end
local function party(v)return type(v)=="string" and #v<=48 and v:match("^[a-z][a-z0-9_%-]*$")~=nil end
local function pageToken(n)return N_TOKEN.."_"..Q.generation.."_"..n end
local function polToken(v)return N_TOKEN.."_pol_"..Q.generation.."_"..v end
local function trimPages()
    local count=0;for _ in pairs(Q.pages)do count=count+1 end
    if count<=CACHE_PAGES then return end
    local drop={}
    for n in pairs(Q.pages)do
        if n~=Q.last and not (Q.keep and Q.keep[n]) and not (Q.pageReads and Q.pageReads[n])then drop[#drop+1]=n end
    end
    table.sort(drop)
    for _,n in ipairs(drop)do
        if count<=CACHE_PAGES then break end
        for _,r in ipairs(Q.pages[n])do if Q.locations and Q.locations[r.e.n]==n then Q.locations[r.e.n]=nil end end
        Q.pages[n]=nil;count=count-1
    end
end
local function savePage(n)
    if not A.StoreCard or type(Q.pages[n])~="table" then return end
    local c=A.NewCard();c.np=Q.pages[n];return A.StoreCard(pageToken(n),c)
end
function A.NewsQueueSave()
    if not Q.ready or not (A.NewCard and A.StoreCard) then return end
    if Q.waiting then Q.indexDirty=true;return end
    local refs={};for v in pairs(Q.pol)do refs[#refs+1]=v end;table.sort(refs)
    local c=A.NewCard()
    c.nq={v=1,generation=Q.generation,first=Q.first,last=Q.last,high=Q.high,wireAt=Q.wireAt,
        wall=newsWall()~=nil,fingerprint=Q.fingerprint,pol=refs}
    return A.StoreCard(N_TOKEN,c)
end
local function validRecord(r)
    return type(r)=="table" and type(r.e)=="table" and type(r.e.n)=="number"
        and r.e.n>0 and r.e.n<9007199254740992 and r.e.n==math.floor(r.e.n)
        and type(r.e.wline)=="string" and #r.e.wline<=LINE_BYTES
        and (r.e.vis==nil or r.e.vis=="public")
end
local function readPage(n,cb)
    if type(Q.pages[n])=="table" then cb();return end
    Q.pageReads=Q.pageReads or {}
    if Q.pageReads[n]then Q.pageReads[n][#Q.pageReads[n]+1]=cb;return end
    Q.pageReads[n]={cb}
    local epoch=Q.epoch
    A.LoadCard(pageToken(n),function(c)
        if epoch~=Q.epoch then return end
        if c==nil and A.CardLocked and A.CardLocked(pageToken(n)) then
            Q.failed="unread page "..n;log("NEWS queue held - "..Q.failed);return
        end
        if c~=nil and (type(c)~="table" or type(c.np)~="table")then
            Q.failed="invalid page "..n;log("NEWS queue held - "..Q.failed);return
        end
        local out={};local oldHigh=Q.high
        for _,r in ipairs(type(c)=="table" and type(c.np)=="table" and c.np or {})do
            if validRecord(r) and #out<PAGE_N then
                if not r.wall then r.at=newsClock()end
                out[#out+1]=r;Q.high=math.max(Q.high,r.e.n)
            else Q.failed="invalid public record on page "..n;log("NEWS queue held - "..Q.failed);return end
        end
        Q.pages[n]=out
        Q.locations=Q.locations or {}
        for _,r in ipairs(out)do Q.locations[r.e.n]=n end
        local callbacks=Q.pageReads[n];Q.pageReads[n]=nil
        if Q.ready and Q.high>oldHigh then A.NewsQueueSave()end
        for _,fn in ipairs(callbacks or {})do fn()end
    end)
end
local pumpNews
pumpNews=function()
    if not Q.ready or Q.pumping or Q.failed or Q.waiting then return end
    Q.pumping=true
    while #Q.adds>0 do
        if Q.last<Q.first then Q.last=Q.first end
        local n=Q.last
        if not Q.pages[n] then
            Q.waiting=true
            readPage(n,function()Q.waiting=false;pumpNews()end)
            if Q.waiting then break end
        end
        local pg=Q.pages[n]
        if not pg then break end
        if #pg>=PAGE_N then Q.last=Q.last+1
        else
            local r=table.remove(Q.adds,1)
            if r.e.n>Q.high then
                pg[#pg+1]=r;Q.high=r.e.n
                Q.locations=Q.locations or {};Q.locations[r.e.n]=n
                savePage(n);A.NewsQueueSave()
            end
        end
    end
    Q.pumping=false
    trimPages()
    if Q.indexDirty and not Q.waiting then Q.indexDirty=nil;A.NewsQueueSave()end
end
function A.NewsQueueAdd(e)
    if type(e)~="table" then return end
    local sequence=e.newsSeq or e.n
    if type(sequence)~="number" or sequence~=sequence or sequence>=9007199254740992
        or sequence~=math.floor(sequence) or sequence<=(tonumber(A._newsSeen) or 0) then return end
    local line=A.NewsWireLine and A.NewsWireLine(e,true)
    if not line then return end
    local r={e={n=sequence,k=newsClip(e.k,24),a=newsClip(e.a,64),b=newsClip(e.b,64),
        af=e.af and newsClip(e.af,64),bf=e.bf and newsClip(e.bf,64),
        src=(A.WorldEventIsModel and A.WorldEventIsModel(e)) and "model" or "engine",
        vis="public",wline=newsClip(line,LINE_BYTES)},at=newsClock(),wall=newsWall()~=nil}
    Q.adds[#Q.adds+1]=r;pumpNews()
end
function A.NewsQueueImport(evts)
    for _,e in ipairs(evts or {})do A.NewsQueueAdd(e)end
end
function A.NewsQueueRead(cb)
    if not Q.ready or Q.failed then return false end
    pumpNews()
    if Q.waiting or #Q.adds>0 then return false end
    if Q.reading then return false end
    Q.reading=true;Q.readers={cb};Q.keep={}
    local first,last,epoch=Q.first,Q.last,Q.epoch
    local nextN,tail,phase,headN,tailN=first,last,'head',0,0
    local chosen={}
    local function done()
        local records={}
        for _,v in pairs(chosen)do local r=v.ref
            if not r.done then records[#records+1]={e=r.e,at=r.at,wall=r.wall,done=false,page=v.page}end
        end
        table.sort(records,function(a,b)return a.e.n<b.e.n end)
        Q.reading=false;Q.readerStep=nil;local readers=Q.readers;Q.readers={}
        trimPages()
        for _,fn in ipairs(readers)do fn(records)end
    end
    local function step()
        if epoch~=Q.epoch or Q.stepping or Q.scanWait or Q.failed then return end
        Q.stepping=true
        for _=1,PAGE_STEPS do
            if phase=='head' and (nextN>last or headN>=WINDOW_OLD)then phase='tail'end
            if phase=='tail' and (tail<first or tailN>=16)then Q.stepping=false;done();return end
            local n=phase=='head' and nextN or tail
            if not Q.pages[n] then
                local sync=true;local returned=false
                Q.scanWait=n
                readPage(n,function()Q.scanWait=nil;returned=true;if not sync then step()end end)
                sync=false;if not returned then Q.stepping=false;return end
            end
            local page=Q.pages[n]or {}
            local from,to,inc=1,#page,1
            if phase=='tail'then from,to,inc=#page,1,-1 end
            for i=from,to,inc do local r=page[i]
                if not r.done then
                    chosen[r.e.n]={ref=r,page=n};Q.keep[n]=true
                    if phase=='head'then headN=headN+1 else tailN=tailN+1 end
                    if (phase=='head' and headN>=WINDOW_OLD)or (phase=='tail' and tailN>=16)then break end
                end
            end
            if phase=='head'then nextN=nextN+1 else tail=tail-1 end
            trimPages()
        end
        Q.stepping=false
    end
    Q.readerStep=step;step();return true
end
local sweepHead
sweepHead=function()
    if Q.edition or Q.sweeping or Q.sweepWait or not Q.ready or Q.failed then return end
    Q.sweeping=true
    for _=1,PAGE_STEPS do
        if Q.first>Q.last then Q.sweepDue=nil;break end
        local n=Q.first
        if not Q.pages[n]then
            local sync,returned=true,false
            Q.sweepWait=n
            readPage(n,function()Q.sweepWait=nil;returned=true;if not sync then sweepHead()end end)
            sync=false;if not returned then Q.sweeping=false;return end
        end
        local all=true;for _,r in ipairs(Q.pages[n]or {})do if not r.done then all=false;break end end
        if not all then Q.sweepDue=nil;break end
        for _,r in ipairs(Q.pages[n])do if Q.locations and Q.locations[r.e.n]==n then Q.locations[r.e.n]=nil end end
        if Q.keep then Q.keep[n]=nil end
        Q.pages[n]={};savePage(n);Q.pages[n]=nil;Q.first=n+1;A.NewsQueueSave()
    end
    Q.sweeping=false;trimPages()
end
local pollEdition
function A.NewsQueuePoll()
    if Q.readerStep then Q.readerStep()end
    if Q.sweepDue then sweepHead()end
    pollEdition()
end
function A.NewsQueueAck(ids)
    local pages={}
    for id,value in pairs(ids)do
        local n=type(value)=='number' and value or (Q.locations and Q.locations[id])
        if n and n>=Q.first and n<=Q.last then pages[n]=true end
    end
    for n in pairs(pages)do
        readPage(n,function()
            local dirty=false
            for _,r in ipairs(Q.pages[n]or {})do if ids[r.e.n] and not r.done then r.done=true;dirty=true end end
            if dirty then savePage(n)end
            Q.sweepDue=true;sweepHead()
        end)
    end
end
-- One native Logbook receipt stays in the save until the exact unread records are stored as done.
local function sendEdition(control, payload)
    if AddUITriggeredEvent then pcall(AddUITriggeredEvent, "ai_influence", control, payload) end
end

local function syncWirePolicy()
    local pending = Q.wirePolicyPending
    if not pending or newsRt() < (pending.retry or 0) then return end
    pending.retry = newsRt() + 30
    sendEdition("news_wire_policy", { nwion = pending.value, nwreq = pending.key })
end

function A.NewsWireSetting()
    if Q.wirePolicyPending then return Q.wirePolicyPending.before end
    return A.NEWS_WIRE_ON
end

-- Stop new work on the user's request, and show the new setting after MD confirms it.
function A.NewsWirePolicy(enabled)
    local before = A.NewsWireSetting()
    A.NEWS_WIRE_ON = enabled
    Q.wirePolicySerial = (Q.wirePolicySerial or 0) + 1
    Q.wirePolicyPending = {
        before = before, value = enabled and 1 or 0,
        key = string.format("%.0f_%.0f_%.0f", (newsWall() or 0) * 1000, newsRt() * 1000, Q.wirePolicySerial),
    }
    syncWirePolicy()
    if not enabled and Q.edition and Q.edition.wire and not Q.edition.pages then
        Q.edition = nil
    end
    return true
end

local function editionPages(items, wire)
    local pages, order, seen, count = {}, {}, {}, 0
    if items == "" then return pages, order, count end
    local limit = wire and WIRE_ROWS or 16
    for wire in items:gmatch("[^;]+") do
        local idText, pageText = wire:match("^(%d+),(%d+)$")
        local id, page = tonumber(idText), tonumber(pageText)
        if not id or id < 1 or id >= 9007199254740992 or not page or page < 1 or page >= 9007199254740992
            or seen[id] or count >= limit then return end
        seen[id], count = true, count + 1
        if not pages[page] then
            pages[page] = {}
            order[#order + 1] = page
        end
        pages[page][id] = true
    end
    table.sort(order)
    return pages, order, count
end

local function editionPageMatches(records, expected, requireDone)
    if type(records) ~= "table" then return false end
    local seen = {}
    for _, record in ipairs(records) do
        if not validRecord(record) then return false end
        local id = record.e.n
        if expected[id] and (not requireDone or record.done == true) then seen[id] = true end
    end
    for id in pairs(expected) do if not seen[id] then return false end end
    return true
end

local function editionReceiptStored(edition)
    if edition.wire then
        edition.wireAt = edition.wireAt or newsClock()
        Q.wireAt = edition.wireAt
    else
        Q.fingerprint = edition.fingerprint
    end
    if not A.NewsQueueSave() then return end
    local attempt = edition.attempt
    A.LoadCard(N_TOKEN, function(card)
        if Q.edition ~= edition or edition.attempt ~= attempt or Q.failed then return end
        local index = type(card) == "table" and card.nq
        if not (type(index) == "table" and index.generation == Q.generation
            and index.first == Q.first
            and index.last == Q.last and index.high == Q.high) then return end
        if edition.wire and index.wireAt ~= edition.wireAt then return end
        if not edition.wire and index.fingerprint ~= edition.fingerprint then return end
        edition.consumed = true
        if not edition.wire and A.NewsEditionApplied then A.NewsEditionApplied(edition.head, edition.top, edition.seq) end
        sendEdition("news_edition_release", edition.identity)
    end)
end

local function verifyEditionPages(edition)
    edition.attempt = (edition.attempt or 0) + 1
    local attempt, nextIndex = edition.attempt, 1
    local function current() return Q.edition == edition and edition.attempt == attempt and not Q.failed end
    local function nextPage()
        if not current() then return end
        while edition.order[nextIndex] and edition.order[nextIndex] < Q.first do nextIndex = nextIndex + 1 end
        local page = edition.order[nextIndex]
        if not page then editionReceiptStored(edition); return end
        if page > Q.last then return end
        local expected = edition.pages[page]
        readPage(page, function()
            if not current() or not editionPageMatches(Q.pages[page], expected, false) then return end
            for _, record in ipairs(Q.pages[page]) do
                if expected[record.e.n] then record.done = true end
            end
            if not savePage(page) then return end
            A.LoadCard(pageToken(page), function(saved)
                if not current() or not editionPageMatches(type(saved) == "table" and saved.np, expected, true) then return end
                nextIndex = nextIndex + 1
                nextPage()
            end)
        end)
    end
    nextPage()
end

pollEdition = function()
    syncWirePolicy()
    local edition = Q.edition
    if not (edition and Q.ready) or Q.failed or newsRt() < (edition.retry or 0) then return end
    if edition.wire and not edition.pages and A.NEWS_WIRE_ON == false then
        Q.edition = nil
        return
    end
    edition.retry = newsRt() + 30
    if edition.consumed then sendEdition("news_edition_release", edition.identity)
    elseif edition.pages then verifyEditionPages(edition)
    else sendEdition("news_edition_write", edition.payload) end
end

function A.NewsEditionPending() return Q.edition ~= nil end

local function submitEdition(previous, fingerprint, top, ids, head, body, losses, parts)
    if Q.edition or not Q.ready or Q.failed then return end
    local items = {}
    for id, page in pairs(ids) do
        if type(page) ~= "number" then return end
        items[#items + 1] = string.format("%.0f,%.0f", id, page)
    end
    table.sort(items)
    local packed = table.concat(items, ";")
    if not editionPages(packed, parts ~= nil) then return end
    local seq = previous + 1
    local payload = { ngen = Q.generation, nseq = seq, nfp = fingerprint, ntop = top,
        nids = packed, nhead = head, nbody = body }
    for faction, count in pairs(losses or {}) do
        payload["nloss_" .. faction] = count
    end
    if parts then
        payload.nwire = #parts
        for i, part in ipairs(parts) do payload["wire_part_" .. i] = part end
    end
    Q.edition = { seq = seq, payload = payload, wire = parts ~= nil }
    pollEdition()
    return true
end

function A.NewsEditionSubmit(previous, fingerprint, top, ids, head, body, losses)
    return submitEdition(previous, fingerprint, top, ids, head, body, losses)
end

function A.NewsEditionReceipt(param, wire)
    local gen, seqText, topText, fingerprint, items, head = tostring(param or ""):match(
        "^([%w_]+)|(%d+)|(%d+)|([%d:]+)|([^|]*)|(.+)$")
    local seq, top = tonumber(seqText), tonumber(topText)
    if not seq or gen ~= Q.generation or not Q.ready or seq <= (Q.editionDone or 0)
        or (Q.edition and Q.edition.pages) then return end
    local pages, order, count = editionPages(items, wire)
    if not pages or (wire and count == 0) then return end
    Q.nativeSeq = seq
    Q.edition = { seq = seq, top = top, fingerprint = fingerprint, head = head, pages = pages, wire = wire, count = count,
        order = order, identity = { ngen = gen, nseq = seq } }
    pollEdition()
end

function A.NewsEditionStatus(param)
    local status, gen, seqText, tail = tostring(param or ""):match("^(%a+)|([%w_]+)|(%d+)|?([^|]*)$")
    if status == "wirepolicy" then
        local pending = Q.wirePolicyPending
        if pending and gen == pending.key and tonumber(seqText) == pending.value then
            Q.wirePolicyPending = nil
        end
        return
    end
    local edition = Q.edition
    if not edition or gen ~= Q.generation or tonumber(seqText) ~= edition.seq then return end
    if status == "admit" or status == "held" then
        if not edition.wire or edition.pages or tail ~= edition.payload.nfp then return end
        if status == "held" or A.NEWS_WIRE_ON == false or Q.wirePolicyPending then
            Q.edition = nil
            return
        end
        -- Recheck after MD has seen the proposal. A saved, started batch already has
        -- its own receipt and never needs permission to finish its remaining parts.
        sendEdition("news_wire_policy", { nwion = 1 })
        local permit = {}
        for key, value in pairs(edition.payload) do permit[key] = value end
        permit.npermit = 1
        sendEdition("news_edition_write", permit)
    elseif status == "released" and edition.consumed then
        Q.editionDone, Q.edition = edition.seq, nil
        Q.sweepDue = true
        if edition.wire then log("NEWS wire published " .. edition.count .. " public item(s)") end
    elseif status == "stale" and not edition.pages then
        Q.nativeSeq = tonumber(tail) or Q.nativeSeq
        Q.edition = nil
    end
end

function A.NewsQueueWire(records)
    if A.TuneDef and not A._tuneLoaded then return 0 end
    if A.NEWS_WIRE_ON==false or Q.wirePolicyPending then return 0 end
    if A._newsBusy or Q.edition then return 0 end
    local now=newsClock()
    if Q.wireAt>0 and now-Q.wireAt<3600 then return 0 end
    local parts, batch, ids = {}, {}, {}
    local size, count = 0, 0
    for i, record in ipairs(records) do
        if count == WIRE_ROWS then break end
        local event = record.e
        if not record.done and type(record.page) == "number"
            and (i <= #records - 16 or event.n <= (tonumber(A._newsSeen) or 0) or now - (tonumber(record.at) or now) >= 7200) then
            local line = (A.NewsWireLine and A.NewsWireLine(event)) or event.wline
            line = newsClip(line, WIRE_BODY_BYTES)
            if line ~= "" then
                if #batch > 0 and size + #line + 1 > WIRE_BODY_BYTES then
                    parts[#parts + 1] = table.concat(batch, "\n")
                    batch, size = {}, 0
                end
                batch[#batch + 1] = line
                size, count = size + #line + 1, count + 1
                ids[event.n] = record.page
            end
        end
    end
    if count == 0 then return 0 end
    parts[#parts + 1] = table.concat(batch, "\n")
    local fingerprint = A.NewsFactsKey(table.concat(parts, "\n"))
    local submitted = submitEdition(Q.nativeSeq or 0, fingerprint, 0, ids, count .. " items", nil, nil, parts)
    return submitted and count or 0
end
local function savePol(v)
    if not Q.polLoaded[v] or not (A.NewCard and A.StoreCard) then return end
    local c=A.NewCard();local p=A._polPending[v]
    c.npol=p and {param=p.param,result=p.result,applied=p.applied,newsSeq=p.newsSeq} or nil;A.StoreCard(polToken(v),c)
end
local function readPol(v)
    if Q.polLoaded[v] or Q.polLoading and Q.polLoading[v] then return end
    Q.polLoading=Q.polLoading or {};Q.polLoading[v]=true
    local epoch=Q.epoch
    A.LoadCard(polToken(v),function(c)
        if epoch~=Q.epoch then return end
        Q.polLoading[v]=nil
        if c==nil and A.CardLocked and A.CardLocked(polToken(v)) then
            log("NEWS political record held - unread "..v);return
        end
        if not Q.polTouched[v] and type(c)=="table" and type(c.npol)=="table"
            and type(c.npol.param)=="string" and #c.npol.param<=2048 then
            A._polPending[v]={param=c.npol.param,result=type(c.npol.result)=="table" and c.npol.result or nil,
                applied=c.npol.applied==true,newsSeq=tonumber(c.npol.newsSeq)}
        elseif not Q.polTouched[v] then
            Q.pol[v]=nil
        end
        Q.polLoaded[v]=true
        if Q.polTouched[v] then savePol(v)end
        A.NewsQueueSave()
    end)
end
function A.NewsPolSet(v,param)
    if not party(v) or type(param)~="string" or #param>2048 then return nil end
    local p={param=param};A._polPending[v]=p;Q.pol[v]=true;Q.polTouched[v]=true
    if Q.ready then readPol(v);savePol(v)end
    A.NewsQueueSave();return p
end
function A.NewsPolPrepare(v,entry,result)
    if A._polPending[v]~=entry or not Q.polLoaded[v] then return false end
    entry.result=result
    savePol(v)
    return true
end
function A.NewsPolDrop(v,entry)
    if entry and A._polPending[v]~=entry then return false end
    A._polPending[v]=nil;Q.pol[v]=nil;Q.polTouched[v]=true
    if Q.ready and party(v) then readPol(v);savePol(v)end
    A.NewsQueueSave();return true
end
function A.NewsQueueHydrate()
    if Q.loading or Q.ready or not A.LoadCard then return end
    Q.loading=true
    local epoch=Q.epoch
    A.LoadCard(N_TOKEN,function(c)
        if epoch~=Q.epoch then return end
        if c==nil and A.CardLocked and A.CardLocked(N_TOKEN) then Q.failed="unread index";return end
        if c~=nil and (type(c)~="table" or type(c.nq)~="table")then Q.failed="invalid index";return end
        local x=type(c)=="table" and type(c.nq)=="table" and c.nq or {}
        Q.generation=type(x.generation)=="string" and #x.generation<=48 and x.generation:match("^[%w_]+$") and x.generation or "0"
        local first,last=tonumber(x.first) or 1,tonumber(x.last) or 0
        if first<1 or last<0 or first~=math.floor(first) or last~=math.floor(last)
            or first>=9007199254740992 or last>=9007199254740992 or last<first-1 then
            Q.failed="invalid page range";log("NEWS queue held - "..Q.failed);return
        end
        Q.first,Q.last,Q.high=first,last,math.max(Q.high,tonumber(x.high) or 0)
        Q.fingerprint=type(x.fingerprint)=="string" and x.fingerprint or nil
        if x.wall and newsWall() then Q.wireAt=tonumber(x.wireAt) or 0 end
        -- Without an epoch clock, old real-time stamps cannot date a new app
        -- run. Pending facts survive; their age starts conservatively here.
        for _,v in ipairs(type(x.pol)=="table" and x.pol or {})do
            if party(v) and not Q.polTouched[v] then Q.pol[v]=true end
        end
        Q.ready=true;Q.loading=false
        for v in pairs(Q.pol)do readPol(v)end
        pumpNews();A.NewsQueueSave()
    end)
end
function A.NewsQueueReset()
    Q.epoch=Q.epoch+1;Q.ready=true;Q.loading=false;Q.first=Q.last+1
    Q.generation=string.format('%.0f_%.0f_%.0f',(newsWall()or 0)*1000,newsRt()*1000,Q.epoch)
    Q.first=1;Q.last=0;Q.polLoaded={};Q.polLoading={}
    Q.pages={};Q.adds={};Q.high=0;Q.fingerprint=nil;Q.wireAt=0;Q.failed=nil
    Q.edition=nil;Q.editionDone=nil;Q.nativeSeq=nil
    Q.reading=false;Q.readers={};Q.pumping=false;Q.waiting=false
    Q.readerStep=nil;Q.stepping=false;Q.sweeping=false;Q.sweepDue=nil;Q.scanWait=nil;Q.sweepWait=nil
    Q.keep={};Q.locations={};Q.pageReads={};Q.indexDirty=nil
    for v in pairs(Q.pol)do A.NewsPolDrop(v)end
    A._polPending={};A._polBusy={};A._newsBusy=nil;Q.pol={};A.NewsQueueSave()
    A._newsEarly=nil;A._wevMerging=nil
end
if A.GuardStore then A.GuardStore(N_TOKEN,A.NewsQueueSave,A.NewsQueueHydrate) else A.NewsQueueHydrate()end

-- FIX 809 live (NEWSCAST rejected 0/0 on len=1912 and 0/1880): accept fenced/wrapped JSON, alternate keys,
-- segmented arrays, and headline derivation when a full broadcast (>=120 chars) omits its headline; always
-- return a compact secret-free shape summary on rejection so future failures diagnose without /raw.
local NEWS_HEAD_KEYS = { "headline", "title", "header", "heading", "subject", "lead_headline", "slug" }
local NEWS_BODY_KEYS = { "broadcast", "body", "text", "content", "script", "newscast", "report", "story", "copy", "article", "summary", "edition" }
local NEWS_WRAP_KEYS = { "newscast", "edition", "broadcast", "news", "article", "report", "data", "result", "response", "output", "gnn" }
local NEWS_LIST_KEYS = { "broadcast", "segments", "stories", "items", "articles", "paragraphs", "sections", "body" }

local function newsTrim(v)
    if type(v) ~= "string" then return "" end
    return v:match("^%s*(.-)%s*$") or ""
end

local function newsTableCount(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

local function newsShape(raw, okj, obj)
    local rlen = type(raw) == "string" and #raw or 0
    if not okj or type(obj) ~= "table" then
        local first = type(raw) == "string" and (raw:match("^%s*([%p%a%d])") or "empty") or type(raw)
        return "len=" .. tostring(rlen) .. " decoded=" .. (okj and type(obj) or "err") .. " starts=" .. tostring(first)
    end
    local keys = {}
    for k in pairs(obj) do keys[#keys + 1] = tostring(k) end
    table.sort(keys)
    local parts = {}
    local lim = math.min(#keys, 10)
    for i = 1, lim do
        local k = keys[i]
        local v = obj[k]
        if v == nil then v = obj[tonumber(k)] end
        local tv = type(v)
        if tv == "string" then parts[#parts + 1] = k .. ":str(" .. #v .. ")"
        elseif tv == "table" then parts[#parts + 1] = k .. ":tbl(" .. newsTableCount(v) .. ")"
        else parts[#parts + 1] = k .. ":" .. tv end
    end
    if #keys > lim then parts[#parts + 1] = "+" .. tostring(#keys - lim) .. "more" end
    return "len=" .. tostring(rlen) .. " keys=" .. (#parts > 0 and table.concat(parts, ",") or "none")
end

local function newsPickStr(t, keys)
    for _, k in ipairs(keys) do
        local s = newsTrim(t[k])
        if s ~= "" then return s end
    end
    return ""
end

local function newsJoinList(arr)
    if type(arr) ~= "table" or #arr == 0 then return "", "" end
    local parts, firstHead = {}, ""
    for i = 1, #arr do
        local item = arr[i]
        if type(item) == "string" then
            local s = newsTrim(item)
            if s ~= "" then parts[#parts + 1] = s end
        elseif type(item) == "table" then
            local ih = newsPickStr(item, NEWS_HEAD_KEYS)
            local ib = newsPickStr(item, NEWS_BODY_KEYS)
            if firstHead == "" and ih ~= "" then firstHead = ih end
            if ib ~= "" then
                parts[#parts + 1] = ib
            elseif ih ~= "" then
                parts[#parts + 1] = ih
            end
        end
    end
    return table.concat(parts, "\n\n"), firstHead
end

local function newsExtract(obj, depth)
    if type(obj) ~= "table" or depth > 2 then return "", "" end
    local head = newsPickStr(obj, NEWS_HEAD_KEYS)
    local body = newsPickStr(obj, NEWS_BODY_KEYS)
    if body == "" then
        for _, k in ipairs(NEWS_LIST_KEYS) do
            if type(obj[k]) == "table" then
                local jb, jh = newsJoinList(obj[k])
                if jb ~= "" then
                    body = jb
                    if head == "" and jh ~= "" then head = jh end
                    break
                end
            end
        end
    end
    if body == "" and #obj > 0 then
        local jb, jh = newsJoinList(obj)
        if jb ~= "" then
            body = jb
            if head == "" and jh ~= "" then head = jh end
        end
    end
    if body == "" then
        for _, k in ipairs(NEWS_WRAP_KEYS) do
            if type(obj[k]) == "table" then
                local nh, nb = newsExtract(obj[k], depth + 1)
                if nb ~= "" then
                    if head == "" then head = nh end
                    body = nb
                    break
                end
            end
        end
    end
    return head, body
end

local function newsDeriveHead(body)
    local line = (body:match("^([^\r\n]+)") or body):gsub("^[#%*%-%s\"']+", "")
    local sent = line:match("^([^%.!?]+)[%.!?]") or line
    sent = newsTrim(sent:gsub("[\"'`*]+", ""))
    local trimmed = sent:gsub("^[Gg]ood%s+evening[,!:%s%-]*", ""):gsub("^[Tt]his%s+is%s+GNN[,!:%s%-]*", "")
    if #newsTrim(trimmed) >= 10 then sent = newsTrim(trimmed) end
    if #sent > 64 then
        local cut = sent:sub(1, 64)
        local sp = cut:match("^(.*)%s+%S+$")
        sent = (sp and #sp >= 20) and sp or cut
    end
    return newsTrim(sent)
end

local function newsDecode(raw)
    if type(raw) ~= "string" then return false, nil end
    local dec = rawget(_G, "json") and json.decode
    if dec then
        local okj, obj = pcall(dec, raw)
        if okj and type(obj) == "table" then return true, obj end
    end
    if A.DecodeJsonLoose then
        local okL, objL, repaired = pcall(A.DecodeJsonLoose, raw)
        if okL and type(objL) == "table" and not repaired then return true, objL end
    end
    local cleaned = raw:gsub("^%s*```%w*%s*", ""):gsub("%s*```%s*$", "")
    if dec and cleaned ~= raw then
        local okj, obj = pcall(dec, cleaned)
        if okj and type(obj) == "table" then return true, obj end
    end
    local firstObj = cleaned:match("(%b{})")
    if dec and firstObj then
        local okj, obj = pcall(dec, firstObj)
        if okj and type(obj) == "table" then return true, obj end
    end
    if A.DecodeJsonObject then
        local okj, obj = pcall(A.DecodeJsonObject, cleaned)
        if okj and type(obj) == "table" then return true, obj end
    end
    return false, nil
end

function A.NewscastParseReply(raw)
    local okj, obj = newsDecode(raw)
    local shape = newsShape(raw, okj, obj)
    if not (okj and type(obj) == "table") then
        return nil, nil, "unparseable", shape
    end
    local head, body = newsExtract(obj, 0)
    if #head < 6 and #body >= 120 then
        head = newsDeriveHead(body)
    end
    head = head:sub(1, 70)
    body = body:sub(1, 2200)
    if #head < 6 or #body < 120 then
        return nil, nil, "too short (" .. #head .. "/" .. #body .. ")", shape
    end
    return head, body, nil, shape
end

-- FIX-855 (vassal political news cooldown): when a follow-up event fires inside a game day because loyalty
-- crossed a band or tribute paid/unpaid state changed, ensure the published item names that change and never
-- repeats the identical prior headline even if the floor model echoes its earlier output.
function A.PolEventApplyChange(title, body, chg, lastTitle)
    local c = newsTrim(chg)
    local last = newsTrim(lastTitle):gsub("^Vassalage%s*%-%s*", "")
    if c == "" then return title, body end
    local t, b = newsTrim(title), newsTrim(body)
    local cl, bl, tl = c:lower(), b:lower(), t:lower()
    if cl:find("tribute unpaid", 1, true) then
        if not (bl:find("unpaid", 1, true) or bl:find("withheld", 1, true) or bl:find("shortfall", 1, true)) then
            b = b .. " Scheduled tribute went unpaid this cycle."
        end
    elseif cl:find("tribute paid", 1, true) then
        if not (bl:find("paid", 1, true) or bl:find("delivered", 1, true) or bl:find("remitted", 1, true)) then
            b = b .. " Scheduled tribute was paid in full this cycle."
        end
    end
    local band = cl:match("loyalty %a+ to (%a+)")
    if band and not bl:find(band, 1, true) then
        b = b .. " Public mood has shifted into " .. band .. " territory."
    end
    if last ~= "" and tl == last:lower() then
        if cl:find("tribute unpaid", 1, true) then t = "Tribute Shortfall Reported"
        elseif cl:find("tribute paid", 1, true) then t = "Tribute Payments Resume"
        elseif band == "unrest" then t = "Vassal Unrest Deepens"
        elseif band == "strained" then t = "Vassal Relations Strained"
        elseif band == "steady" then t = "Vassal Mood Steadies"
        elseif band == "loyal" then t = "Vassal Loyalty Strengthens"
        else t = ("Shift: " .. t):sub(1, 50) end
    end
    return t:sub(1, 50), b:sub(1, 400)
end

log("aic_mode_news.lua loaded (" .. #PIECES.news .. " newscast and " .. #PIECES.polevent .. " political event providers)")
