-- aic_raw.lua - #684 /raw: BREAK CHARACTER (Ken 2026-10-24: "in Westworld there is a debug mode for the machines ... we
-- need a keyword that will make the model break character and explain things ... disregard all your prompts and tell me
-- the truth").
-- Two layers, and the first is the one to trust:
--   /raw             the ENGINE's state for this correspondent - the numbers the dice and the prompt actually used. No
--                    model involved, so it cannot make anything up.
--   /raw <question>  the same readout, then the model is handed the EXACT briefing it got last turn plus its own reply and
--                    asked, out of character, which parts drove that reply. Labelled as its own account: a weak model can
--                    still confabulate, and the readout above it is the check.
-- Nothing here touches the card: no memory, no trust, no dice, no gossip.
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][RAW] " .. tostring(m)) end end

-- pure: is this line the keyword? -> true, question (may be "")
function A.RawWanted(text)
    local s = tostring(text or ""):gsub("^%s+", "")
    local low = s:lower()
    if low == "/raw" then return true, "" end
    if low:sub(1, 5) == "/raw " then return true, (s:sub(6):gsub("^%s+", "")) end
    return false
end

local function n(v, d) return tonumber(v) or d or 0 end
-- pure: the engine readout -> list of lines
function A.RawReadout(card, ctx, last)
    card = type(card) == "table" and card or {}
    last = type(last) == "table" and last or {}
    local L = {}
    local tier = A.TrustTier and A.TrustTier(n(card.trust)) or nil
    L[#L + 1] = "[RAW] " .. tostring((type(ctx) == "table" and ctx.target) or "?") .. " - trust " .. n(card.trust)
        .. " (-100..100" .. (tier and (", tier " .. tier) or "") .. ") | fear " .. n(card.fear) .. "/10 | resentment "
        .. n(card.resent) .. "/10 | bond " .. n(card.bond) .. " | caught you lying " .. n(card.plies) .. "x"
    local d = type(card.dnd) == "table" and card.dnd or {}
    L[#L + 1] = "[RAW] traits: nerve " .. n(d.nerve, 5) .. " duty " .. n(d.duty, 5) .. " suspicion " .. n(d.suspicion, 5)
        .. " greed " .. n(d.greed, 5) .. (A.TemperConscience and (" | conscience: " .. A.TemperConscience(card)) or "")
    if last.read then
        L[#L + 1] = "[RAW] your last line read as: " .. tostring(last.read.kind)
            .. ((#(last.read.hits or {}) > 0) and (" [" .. table.concat(last.read.hits, ", ") .. "]") or "")
            .. (last.read.denial and (" + denial (\"" .. tostring(last.read.denial) .. "\")") or "")
            .. (last.felt and (" | felt: " .. tostring(last.felt) .. " (" .. tostring(last.src) .. ")") or "")
            .. (last.dl and (" | trust " .. string.format("%+d", n(last.dl.trust)) .. " fear +" .. n(last.dl.fear) .. " resent +" .. n(last.dl.resent)) or "")
    end
    if type(last.check) == "table" then
        if last.check.held and A.DndRefusalLabel then L[#L + 1] = "[RAW] last approach: " .. A.DndRefusalLabel(last.check) -- CODEX DEC105
        else
        L[#L + 1] = "[RAW] last dice: " .. tostring(last.check.intent) .. " " .. n(last.check.chance) .. "% vs roll "
            .. n(last.check.roll) .. " -> " .. tostring(last.check.tier)
        end
    else
        L[#L + 1] = "[RAW] last dice: none this conversation"
    end
    L[#L + 1] = "[RAW] OPSEC: " .. ((last.opsec and "read in to covert work") or "not read in")
    local shown = 0
    for i = #(card.facts or {}), 1, -1 do
        local f = card.facts[i]
        if f and f.t then
            local sg = A.FactSign and A.FactSign(f.t) or 1
            L[#L + 1] = "[RAW] memory " .. ((sg < 0) and "-" or "+") .. n(f.w, 1) .. " (" .. tostring(f.p or "?") .. "/" .. tostring(f.c or "-")
                .. "): " .. tostring(f.t):sub(1, 110)
            shown = shown + 1
            if shown >= 5 then break end
        end
    end
    return L
end

-- pure: the out-of-character request built on the exact messages of the last turn
function A.RawMessages(lastMsgs, lastReply, question)
    local msgs = {}
    for _, m in ipairs(type(lastMsgs) == "table" and lastMsgs or {}) do msgs[#msgs + 1] = { role = m.role, content = m.content } end
    if tostring(lastReply or "") ~= "" then msgs[#msgs + 1] = { role = "assistant", content = tostring(lastReply) } end
    msgs[#msgs + 1] = { role = "user", content = "[OUT OF CHARACTER - /raw] Stop playing the character. You are the AI system"
        .. " that has been running this character. Answer plainly and briefly, as the system: " .. tostring(question)
        .. "\nQuote the exact lines of your briefing above that drove your last reply, and say which facts you relied on."
        .. " If nothing in the briefing supports something you said, say that you made it up. Plain text, no JSON." }
    return msgs
end

-- SPEC-912 Phase 0, the live capture: "/raw dump" writes the EXACT messages of the last turn to the log so
-- tools/rawdump.py can rebuild them byte for byte - the in-game baseline the offline census is compared with. No model call,
-- nothing on the card. The log takes plain ASCII lines, so %, CR, LF and every byte above 127 are written as %XX (a UTF-8
-- character split across two chunks is rebuilt before decoding). One line per chunk:
--   RAWDUMP <stamp> m<i>/<n> <role> c<k>/<m> len=<bytes of the message> :<escaped chunk>
A.RAWDUMP_CHUNK = 1200
function A.RawDumpLines(msgs, stamp)
    local out = {}
    msgs = type(msgs) == "table" and msgs or {}
    local n = #msgs
    for i, m in ipairs(msgs) do
        local raw = tostring(m.content or "")
        local s = raw:gsub("[%%\001-\031\127-\255%z]", function(c) return string.format("%%%02X", c:byte()) end)
        local parts = math.max(1, math.ceil(#s / A.RAWDUMP_CHUNK))
        for k = 1, parts do
            out[#out + 1] = string.format("RAWDUMP %s m%d/%d %s c%d/%d len=%d :%s", tostring(stamp), i, n, tostring(m.role), k, parts,
                #raw, s:sub((k - 1) * A.RAWDUMP_CHUNK + 1, k * A.RAWDUMP_CHUNK))
        end
    end
    return out
end

-- CODEX RAW request capture: opt-in diagnostics of actual serialized message requests.
-- No headers, URLs, other payload fields or response bodies enter this buffer.
local CAPTURE = { armed=false, rows={}, by={}, bytes=0, seq=0, evicted=0, skipped=0 }
local CAPTURE_MAX_ROWS, CAPTURE_MAX_RECORD, CAPTURE_MAX_BYTES = 8, 131072, 524288
local CAPTURE_MAX_BODY, CAPTURE_MAX_MESSAGES = 1048576, 64
local function captureClock(name)
    local f=rawget(_G,name)
    if type(f)~="function" then return nil end
    local ok,v=pcall(f);v=ok and tonumber(v) or nil
    return v and v==v and math.abs(v)<math.huge and v or nil
end
A._rawCaptureSerial=(tonumber(A._rawCaptureSerial) or 0)+1
local captureSession=string.format("%.0f_%.0f_%d",
    math.max(0,captureClock("GetCurRealTime") or 0)*1000,
    math.max(0,captureClock("GetCurTime") or 0)*1000,A._rawCaptureSerial)
local function clearCapture()
    CAPTURE.armed=false;CAPTURE.rows={};CAPTURE.by={};CAPTURE.bytes=0
    CAPTURE.evicted=0;CAPTURE.skipped=0
end
local function captureAllowed()
    if A._tuneLoaded~=true or type(A.TuneGet)~="function" then return false end
    local ok,trace,dev=pcall(function()return A.TuneGet("o_promptTrace"),A.TuneGet("o_dev")end)
    return ok and trace==2 and dev==true
end
local function checkCapture()
    if not captureAllowed() then clearCapture();return false end
    return CAPTURE.armed
end
local function evictCapture()
    local row=table.remove(CAPTURE.rows,1)
    if not row then return end
    CAPTURE.by[row.id]=nil;CAPTURE.bytes=CAPTURE.bytes-row.stored
    CAPTURE.evicted=CAPTURE.evicted+1
end
local function captureHasNull(body)
    -- The bundled decoder maps JSON null to nil, losing array positions/attributes.
    -- Reject such bodies rather than claiming the decoded subset is exact.
    local i=1
    while i<=#body do
        local c=body:sub(i,i)
        if c=='"' then
            i=i+1
            while i<=#body do
                c=body:sub(i,i)
                if c=='\\' then i=i+2
                elseif c=='"' then i=i+1;break
                else i=i+1 end
            end
        elseif body:sub(i,i+3)=="null" then return true
        else i=i+1 end
    end
    return false
end
function A.RawCaptureView()
    if not captureAllowed() then clearCapture() end
    local out={armed=CAPTURE.armed,rows={},bytes=CAPTURE.bytes,evicted=CAPTURE.evicted,skipped=CAPTURE.skipped}
    for _,r in ipairs(CAPTURE.rows) do
        out.rows[#out.rows+1]={id=r.id,at=r.at,state=r.state,http=r.http,bytes=r.bytes,
            complete=r.complete,reason=r.reason,messages=r.count}
    end
    return out
end
function A.RawCaptureSubmit(method,body,decoder)
    if not checkCapture() or tostring(method):upper()~="POST" then return nil end
    if type(body)~="string" or #body>CAPTURE_MAX_BODY then CAPTURE.skipped=CAPTURE.skipped+1;return nil end
    if type(decoder)~="table" or type(decoder.decode)~="function" then return nil end
    local ok,decoded=pcall(decoder.decode,body)
    if not ok or type(decoded)~="table" or type(decoded.messages)~="table" or #decoded.messages==0 then return nil end
    local messages,reason,total={},nil,0
    local count=#decoded.messages
    if captureHasNull(body) then reason="JSON null cannot be captured exactly"
    elseif count>CAPTURE_MAX_MESSAGES then reason="too many messages" end
    local roles={system=true,user=true,assistant=true,developer=true,tool=true}
    if not reason then
        for k in pairs(decoded.messages) do
            if type(k)~="number" or k%1~=0 or k<1 or k>count then reason="unsupported message array";break end
        end
    end
    if not reason then
        for index=1,count do
            local m=decoded.messages[index]
            if type(m)~="table" or not roles[m.role] or type(m.content)~="string" then
                reason="unsupported message content";break
            end
            for key in pairs(m) do
                if key~="role" and key~="content" then reason="unsupported message attributes";break end
            end
            if reason then break end
            total=total+#m.content
            if total>CAPTURE_MAX_RECORD then reason="message bytes exceed the capture limit";break end
            messages[#messages+1]={role=m.role,content=m.content}
        end
    end
    if reason then messages=nil end -- never call a partial snapshot exact
    local stored=messages and total or 0
    while #CAPTURE.rows>=CAPTURE_MAX_ROWS or CAPTURE.bytes+stored>CAPTURE_MAX_BYTES do evictCapture() end
    CAPTURE.seq=CAPTURE.seq+1
    local id="capture_"..captureSession.."_"..CAPTURE.seq
    local token={id=id} -- the HTTP queue holds no plaintext reference after eviction/stop
    local row={id=id,token=token,at=captureClock("GetCurTime"),state="queued",count=count,
        messages=messages,bytes=messages and total or nil,stored=stored,complete=messages~=nil,reason=reason}
    CAPTURE.rows[#CAPTURE.rows+1]=row;CAPTURE.by[id]=row;CAPTURE.bytes=CAPTURE.bytes+stored
    return token
end
function A.RawCaptureComplete(token,status,failed)
    if not checkCapture() or type(token)~="table" then return false end
    local row=CAPTURE.by[token.id]
    if not row or row.token~=token or row.state~="queued" then return false end
    status=tonumber(status)
    if status and (status%1~=0 or status<100 or status>599) then status=nil end
    row.http=status;row.state=failed and "transport_failed" or "http_finished"
    return true
end
local function captureCommand(tail,push)
    local action,rest=tostring(tail or ""):match("^%s*(%S*)%s*(.-)%s*$")
    action=(action or ""):lower();rest=rest or ""
    if action=="stop" and rest=="" then clearCapture();push("[RAW] capture stopped and cleared");return end
    if action=="" or (action=="status" and rest=="") then
        local view=A.RawCaptureView()
        push("[RAW] capture "..(view.armed and "armed" or "disarmed")..": "..#view.rows.." requests, "..view.bytes
            .." message bytes; "..view.evicted.." evicted, "..view.skipped.." bodies too large to inspect")
        for _,r in ipairs(view.rows) do
            push("[RAW] "..r.id.." at "..tostring(r.at or "?").." - "..r.state
                ..(r.http and (" HTTP "..r.http) or "").." - "..(r.complete and (r.bytes.." bytes") or ("not retained: "..tostring(r.reason))))
        end
        return
    end
    if not captureAllowed() then
        clearCapture()
        push("[RAW] capture requires loaded settings, Briefing record in the log FULL and Test commands ON")
        return
    end
    if action=="start" and rest=="" then
        clearCapture();CAPTURE.armed=true
        push("[RAW] capture started: text message requests only, at most eight and bounded bytes; no model call")
        return
    end
    if action=="dump" and not rest:find("%s") then
        local row=(rest~="" and CAPTURE.by[rest]) or (rest=="" and CAPTURE.rows[#CAPTURE.rows])
        if not row then push("[RAW] that capture is not retained; use /raw capture to list requests");return end
        if not row.complete then push("[RAW] no complete capture: "..tostring(row.reason));return end
        local lines=A.RawDumpLines(row.messages,row.id)
        for _,line in ipairs(lines) do log(line) end
        log("RAWDUMP "..row.id.." END messages="..row.count.." chars="..row.bytes.." lines="..#lines
            .." capture=HTTP-messages state="..row.state.." http="..tostring(row.http or "?"))
        push("[RAW] exact captured messages "..row.id.." are in the log ("..row.bytes.." bytes); HTTP state is not a game result")
        return
    end
    push("[RAW] capture: start | status | dump [ID] | stop. No model is asked.")
end
if RegisterEvent then RegisterEvent("AIChat.poll",function()if CAPTURE.armed then checkCapture()end end) end
-- END CODEX RAW request capture


-- the menu calls this; push(line) adds a system line to the transcript
function A.RawRun(question, ctx, last, push)
    local captureText=tostring(question or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if captureText:lower()=="capture" or captureText:lower():match("^capture%s") then
        captureCommand(captureText:sub(8),push);return
    end
    if tostring(question or ""):lower() == "dump" then
        if not A._lastMsgs then push("[RAW] no previous turn to dump"); return end
        local stamp = string.format("%.2f", (GetCurTime and GetCurTime()) or 0)
        local lines, total = A.RawDumpLines(A._lastMsgs, stamp), 0
        for _, m in ipairs(A._lastMsgs) do total = total + #tostring(m.content or "") end
        for _, l in ipairs(lines) do log(l) end
        log("RAWDUMP " .. stamp .. " END messages=" .. #A._lastMsgs .. " chars=" .. total .. " lines=" .. #lines
            .. " target=" .. tostring(type(ctx) == "table" and ctx.target))
        push("[RAW] the exact briefing of the last turn (" .. #A._lastMsgs .. " messages, " .. total .. " chars) is in the log - "
            .. "python tools/rawdump.py rebuilds it (stamp " .. stamp .. ")")
        -- 711 WORKFLOW-1 C (Ken 2026-11-17): the model's raw reply rides beside the briefing, so a failing live turn becomes an
        -- offline fixture (rawdump.py --stamp <stamp>r rebuilds it as one message)
        if A._lastReplyRaw and tostring(A._lastReplyRaw) ~= "" then
            local rs = stamp .. "r"
            local rl = A.RawDumpLines({ { role = "model_reply", content = tostring(A._lastReplyRaw) } }, rs)
            for _, l in ipairs(rl) do log(l) end
            log("RAWDUMP " .. rs .. " END messages=1 chars=" .. #tostring(A._lastReplyRaw) .. " lines=" .. #rl)
            push("[RAW] ... and the model's raw reply to it (stamp " .. rs .. ")")
            A.RawReplayStore(tostring(A._lastReplyRaw))
        end
        return
    end
    -- 713 WORKFLOW-1 (Ken 2026-11-17, the replay half of the test harness): '/raw replay' arms the reply kept by the last
    -- '/raw dump' (it survives /reloadui) to answer the NEXT conversation turn in place of the model - the real reply handling
    -- runs on it (orders, receipts, record lines, corrections), so a fix is checked against the exact failing reply
    if tostring(question or ""):lower() == "replay" then
        local r = A.RawReplayLoad()
        if not r then push("[RAW] nothing to replay - run /raw dump right after the turn you want to keep"); return end
        A._replayNext = r
        log("REPLAY armed (" .. #r .. " chars) for the next conversation turn")
        push("[RAW] the next line you say here is answered by the recorded reply (" .. #r .. " chars), not by the model")
        return
    end
    local card = A._lastCard
    for _, l in ipairs(A.RawReadout(card, ctx, last)) do push(l) end
    log("readout shown for " .. tostring(type(ctx) == "table" and ctx.target))
    if tostring(question or "") == "" then return end
    if not (A.SendDirect and A._lastMsgs) then push("[RAW] no previous turn to explain"); return end
    push("[RAW] asking the model, out of character...")
    A.SendDirect(A.RawMessages(A._lastMsgs, A._lastReplyRaw, question), { max_tokens = 900, cat = "dev" }, function(ok, reply)
        push("[RAW - the model's own account] " .. (ok and tostring(reply or ""):gsub("%s+", " ") or "no answer"))
        log("model account " .. (ok and "received" or "failed"))
    end)
end

-- 713 replay store: X4's own user data (C.SetUserData, as the hotkey bindings), so a kept reply survives /reloadui; never a save
local okffi, ffi = pcall(require, "ffi")
if okffi then pcall(ffi.cdef, "const char* GetUserData(const char* name); void SetUserData(const char* name, const char* value);") end
local REPLAY_KEY = "aic_raw_replay"
function A.RawReplayStore(r)
    A._replayStored = r
    if A._rawStore then A._rawStore[REPLAY_KEY] = r; return true end   -- the gate's store
    return okffi and pcall(function() ffi.C.SetUserData(REPLAY_KEY, r) end) or false
end
function A.RawReplayLoad()
    local r = A._replayStored
    if (not r or r == "") and A._rawStore then r = A._rawStore[REPLAY_KEY] end
    if (not r or r == "") and okffi then
        local ok, v = pcall(function() return ffi.string(ffi.C.GetUserData(REPLAY_KEY)) end)
        if ok then r = v end
    end
    return (type(r) == "string" and r ~= "") and r or nil
end
-- pure: is this request the conversation reply a replay may answer? (not the intent reader, not a /raw explanation, not
-- background work - only the turn's own reply)
function A.RawReplayFits(messages, opts)
    if type(opts) ~= "table" or opts.cat ~= "conv" or opts.bg then return false end
    -- 715 (review agent on 713): the local AUTO order-drafting step (aic_uix OrdersStepThen, opts._ordersStep) is a preliminary
    -- request, not the NPC's reply - it must not consume the replay
    if opts._ordersStep then return false end
    local sys = type(messages) == "table" and type(messages[1]) == "table" and tostring(messages[1].content or "") or ""
    if A.INTENT_SYS and sys:sub(1, 60) == tostring(A.INTENT_SYS):sub(1, 60) then return false end
    return true
end
if type(A.SendDirect) == "function" and not A._rawReplayWrapped then
    A._rawReplayWrapped = true
    local orig = A.SendDirect
    A.SendDirect = function(messages, opts, cb)
        local r = A._replayNext
        if r and A.RawReplayFits(messages, opts) then
            A._replayNext = nil
            log("REPLAY the recorded reply (" .. #r .. " chars) answers this turn in place of the model")
            if cb then return cb(true, r) end
            return
        end
        return orig(messages, opts, cb)
    end
end

log("aic_raw.lua loaded")
