-- CL3: cause-based clearance reviews. Evidence is prospective, not inferred from an old breach flag.
-- The existing inquiry/personnel owners perform hearings and billet changes. This owner never moves a ship or changes rank.
local A = AI_Influence
local function log(s) if DebugError then DebugError("[AICHAT][CLEARREVIEW] " .. tostring(s)) end end
A.CLEAR_REVIEW = A.CLEAR_REVIEW or {}
if A.CLEAR_REVIEW.start == nil then A.CLEAR_REVIEW.start = true end
if A.CLEAR_REVIEW.billet == nil then A.CLEAR_REVIEW.billet = 1 end -- DEC73: AUTOMATIC / YOU DECIDE.
A._clearReviewEpoch = (tonumber(A._clearReviewEpoch) or 0) + 1
local epoch = A._clearReviewEpoch
local busyEvidence, waitingCauses = {}, {}
local RECEIPTS = 8
local function finite(n) return type(n) == "number" and n == n and math.abs(n) ~= math.huge end
local function live() return AI_Influence == A and A._clearReviewEpoch == epoch end
local function configured() return not A.TuneHydrate or A._tuneLoaded == true end
local function on() return configured() and A.ClearanceOn and A.ClearanceOn() end
local function hour() return (A.GameDay and tonumber(A.GameDay())) or 0 end
local function token(t) return type(t) == "string" and t:match("^npcm?%d+$") ~= nil end
local function text(t, n) return type(t) == "string" and #t > 0 and #t <= n end
local function hash(s)
    local n = 5381
    for i = 1, #s do n = (n * 33 + s:byte(i)) % 2147483647 end
    return tostring(n)
end
local function copy(t)
    if type(t) ~= "table" then return t end
    local n = {}; for k, v in pairs(t) do n[k] = copy(v) end; return n
end
local function receipt(e, tk)
    if type(e) ~= "table" or e.cv ~= 1 or e.host ~= "player" or not token(e.tk) or (tk and e.tk ~= tk)
        or not text(e.id, 600) or not text(e.agent, 160) or not text(e.owner, 80) or e.owner == "player"
        or not e.owner:match("^[%w_]+$") or not text(e.sid, 240) or not text(e.body, 4096)
        or not text(e.value, 32) or not text(e.mark, 100) or not finite(e.d) or not finite(e.sd)
        or not text(e.version, 40) or e.d < e.sd then return nil end
    if not A.MarkingOfValue or A.MarkingOfValue(e.value) ~= e.mark or e.mark == "UNCLASSIFIED" then return nil end
    if e.version ~= hash(e.sid .. "\n" .. e.body .. "\n" .. e.value .. "\n" .. tostring(e.sd)) then return nil end
    local id = "clr:" .. e.tk .. ":" .. e.agent .. ":" .. e.owner .. ":" .. e.version .. ":" .. tostring(e.d)
    if e.id ~= id then return nil end
    if e.delivered ~= nil and type(e.delivered) ~= "boolean" then return nil end
    if e.observed ~= nil and not finite(e.observed) then return nil end
    if e.blocked ~= nil and type(e.blocked) ~= "boolean" then return nil end
    if e.reviewed ~= nil and type(e.reviewed) ~= "boolean" then return nil end
    return e
end
local function records(card)
    if type(card) ~= "table" then return nil end
    if card.clearEvidence == nil then return {} end
    if type(card.clearEvidence) ~= "table" then return nil end
    local n = 0
    for k, e in pairs(card.clearEvidence) do
        if type(k) ~= "number" or k < 1 or k ~= math.floor(k) or not receipt(e) then return nil end
        n = n + 1
    end
    if n ~= #card.clearEvidence then return nil end
    return card.clearEvidence
end
local function find(card, tk, id)
    for _, e in ipairs(records(card) or {}) do if e.tk == tk and e.id == id then return e end end
end

-- Called only by KnowAgentWork's successful disclosure branch, with that original secret.
-- This alone proves no delivery or host discovery and cannot suspend anyone.
function A.ClearanceDisclosureBegin(card, agent, tk, sid, s, day)
    if not live() or (configured() and not on()) or type(card) ~= "table" or type(agent) ~= "table" or agent.target ~= "player"
        or not token(tk) or not text(agent.id, 160) or not text(agent.owner, 80) or agent.owner == "player"
        or not agent.owner:match("^[%w_]+$") or not text(sid, 240) or type(s) ~= "table"
        or not text(s.t, 4096) or not text(s.v, 32) or not finite(day) or not finite(s.d) or day < s.d then return nil end
    if not A.KnowSide or A.KnowSide(sid, s) ~= "player" then return nil end
    local held = false
    for _, k in ipairs(type(s.k) == "table" and s.k or {}) do if k == tk then held = true end end
    local marking = A.MarkingOfValue and A.MarkingOfValue(s.v)
    if not held or not marking or marking == "UNCLASSIFIED" then return nil end
    local list = records(card)
    if not list then log("disclosure evidence unavailable; no inferred cause"); return nil end
    local version = hash(sid .. "\n" .. s.t .. "\n" .. s.v .. "\n" .. tostring(s.d))
    local id = "clr:" .. tk .. ":" .. agent.id .. ":" .. agent.owner .. ":" .. version .. ":" .. tostring(day)
    for _, e in ipairs(list) do
        if e.id == id then
            if e.sid == sid and e.body == s.t and e.value == s.v and e.owner == agent.owner then return id end
            log("disclosure identity conflict; no replacement"); return nil
        end
    end
    -- Never evict an unresolved cause to make room for another one.
    if #list >= RECEIPTS then log("disclosure evidence full; no old evidence removed"); return nil end
    local e = { cv = 1, id = id, host = "player", tk = tk, agent = agent.id, owner = agent.owner,
        sid = sid, body = s.t, value = s.v, mark = marking, sd = s.d, version = version, d = day,
        delivered = false }
    local bytes = #e.body + #e.id + #e.sid + 300
    for _, old in ipairs(list) do bytes = bytes + #old.body + #old.id + #old.sid + 300 end
    if bytes > 4000 then log("disclosure evidence budget full; no memory removed"); return nil end
    card.clearEvidence = list
    list[#list + 1] = e
    return id
end

-- Inspect the real recipient record, including its source identity. pcall(RecordIntel) is not an acknowledgement.
local function delivered(e, c)
    -- Both sides use the recipient owner's body comparison. A confidential frame is not the quoted body itself.
    local body = A.IntelBody and A.IntelBody({ tt = e.body })
        or (A.IntelThirdPerson and A.IntelThirdPerson(e.body) or e.body)
    for _, row in ipairs(type(c) == "table" and type(c.secrets) == "table" and c.secrets or {}) do
        if type(row) == "table" and tostring(row.skey or row.sid or "") == e.sid then
            local source = row.srcNpc == "knower:" .. e.tk
                or (type(row.srcs) == "table" and row.srcs["knower:" .. e.tk] == true)
            local said = A.IntelBody and A.IntelBody(row) or row.tt
            local alt = row.alt and (A.IntelBody and A.IntelBody({ tt = row.alt }) or row.alt)
            if source and (said == body or alt == body) then return true end
        end
    end
    return false
end
local function admit(tk, e)
    if receipt(e, tk) and e.delivered == true and e.observed ~= nil and not e.blocked
        and A.ClearanceReviewAdmit then A.ClearanceReviewAdmit(tk, copy(e)) end
end

function A.ClearanceDisclosureCheck(tk, id)
    if not live() or not token(tk) or not text(id, 600) or not A.WithCard or busyEvidence[id] then return false end
    busyEvidence[id] = true
    local function done() busyEvidence[id] = nil end
    A.WithCard(tk, function(c)
        if not live() then done(); return A._cardSkipWrite end
        local e = find(c, tk, id)
        if not e then done(); return A._cardSkipWrite end
        if e.delivered then admit(tk, e); done(); return A._cardSkipWrite end
        local source = copy(e)
        A.WithCard("facintel_" .. e.owner, function(fc)
            if not live() then done(); return A._cardSkipWrite end
            local yes = delivered(source, fc)
            if yes then
                A.WithCard(tk, function(now)
                    local same = live() and find(now, tk, id)
                    if not same or same.version ~= source.version or same.owner ~= source.owner then
                        done(); return A._cardSkipWrite
                    end
                    same.delivered = true
                    admit(tk, same)
                    done()
                end)
            else done() end
            return A._cardSkipWrite -- the recipient is read, never rewritten by the evidence verifier.
        end)
        return A._cardSkipWrite
    end)
    return true
end

-- Called inside the existing actual player-host exposure callback on the subject's owned card.
-- Same service is insufficient: bind the exact caught agent, subject and original source.
function A.ClearanceDisclosureExposed(card, x, tk, attributed, now)
    if not live() or type(x) ~= "table" or x.target ~= "player" or not token(tk)
        or not text(x.id, 160) or not finite(now) then return 0 end
    local n = 0
    for _, e in ipairs(records(card) or {}) do
        if e.tk == tk and e.agent == x.id and e.owner == x.owner and e.observed == nil then
            e.observed = now
            e.agentName = text(x.name, 160) and x.name or nil
            e.attributed = attributed == true
            -- A disabled discovery is retained as evidence, never turned into a new automatic case on enable/reload.
            e.blocked = configured() and (not on() or A.CLEAR_REVIEW.start == false) or nil
            n = n + 1
            admit(tk, e)
        end
    end
    return n
end

-- Read-only input to the tick's recovery work. No load, grant, mutation or model call on draw.
function A.ClearanceDisclosurePending(card, tk)
    local out = {}
    for _, e in ipairs(records(card) or {}) do
        if e.tk == tk and not e.blocked then out[#out + 1] = copy(e) end
    end
    return out
end

-- The case and the held clearance share the actual serialized subject-card owner.
-- This cache is a read-only projection for callers, never another clearance store.
local caseView = {}
local function present(tk)
    for pass = 1, 2 do
        local officers = (pass == 1 and A._corpsOfficersAll) or A._corpsOfficers
        for _, o in ipairs(officers or {}) do
            if tostring(o.token) == tk and text(o.id, 40) and text(o.name, 160) then
                if A.CorpsOutsideNavy and A.CorpsOutsideNavy(o) then return nil end
                local st = A._corps
                local bid = st and st.by and st.by[tk]
                local occ = bid and st.seat and st.seat[bid]
                if occ and A.CorpsAbsent and A.CorpsAbsent(occ) then return nil end
                return o
            end
        end
    end
end
local function routed(tk) return not A.CardRoute or A.CardRoute(tk) == tk end
local function caseRecord(c, tk)
    local r = type(c) == "table" and c.clearReview
    if type(r) ~= "table" or r.cv ~= 1 or r.tk ~= tk or not text(r.id, 600)
        or not finite(r.seq) or r.seq < 1 or r.seq ~= math.floor(r.seq) or not finite(r.opened)
        or not text(r.who, 160) or not text(r.version, 40) or not text(r.mark, 100)
        or not finite(r.had) or r.had < 1 or r.had > 3 or r.had ~= math.floor(r.had)
        or not ({ suspended = true, hearing = true, held = true, reinstated = true,
            revoked = true, superseded = true })[r.state] then return nil end
    if r.announced ~= nil and type(r.announced) ~= "boolean" then return nil end
    if r.resultNoted ~= nil and type(r.resultNoted) ~= "boolean" then return nil end
    if r.postNoted ~= nil and type(r.postNoted) ~= "boolean" then return nil end
    if r.outcome ~= nil and r.outcome ~= "reinstated" and r.outcome ~= "revoked" then return nil end
    if r.post ~= nil then
        local p = r.post
        if type(p) ~= "table" or p.v ~= 1 or not finite(p.seq) or p.seq < 1 or p.seq ~= math.floor(p.seq)
            or type(p.bid) ~= "string" or #p.bid > 100 or type(p.stamp) ~= "string" or #p.stamp > 400
            or type(p.scope) ~= "string" or #p.scope > 200 or not finite(p.need) or p.need < 1 or p.need > 3
            or p.need ~= math.floor(p.need) or not ({ waiting=true, asked=true, vacated=true, kept=true, changed=true, none=true, compatible=true })[p.phase]
            or (p.decision ~= nil and not text(p.decision, 1400)) or (p.message ~= nil and (type(p.message) ~= "string" or #p.message > 650))
            or (p.phase == "asked" and (not p.decision or p.bid == "")) then return nil end
    end
    for _, k in ipairs({ "sNotice", "rNotice", "pNotice" }) do if r[k] ~= nil and not text(r[k], 1400) then return nil end end
    if r.closed ~= nil and not finite(r.closed) then return nil end
    if r.reviewer ~= nil and (not token(r.reviewer) or r.reviewer == tk) then return nil end
    if r.hearing ~= nil and not text(r.hearing, 750) then return nil end
    if r.why ~= nil and not text(r.why, 600) then return nil end
    if r.state == "hearing" and (not r.reviewer or r.hearing ~= "clearance:" .. r.id .. ":" .. r.seq) then return nil end
    if r.state == "reinstated" or r.state == "revoked" then
        if not r.reviewer or not r.hearing or not text(r.statement, 600) or not text(r.reason, 400)
            or not ({ accept = true, share = true, dispute = true })[r.resp] then return nil end
    end
    local e = find(c, tk, r.id)
    if not e or e.version ~= r.version or e.mark ~= r.mark or not e.delivered or not e.observed or e.blocked then return nil end
    return r, e
end
local function settled(r)
    if not r or (r.state ~= "reinstated" and r.state ~= "superseded") or not r.announced or r.sNotice or r.rNotice or r.pNotice then return false end
    if (r.outcome or r.state == "reinstated") and not r.resultNoted then return false end
    local p = r.post
    return not p or (({vacated=true,kept=true,changed=true,none=true,compatible=true})[p.phase]
        and (p.phase == "none" or p.phase == "compatible" or r.postNoted == true))
end
local function archiveCase(c, r)
    local h = c.clearReviewHistory
    if h ~= nil then
        if type(h) ~= "table" or h.v ~= 1 or type(h.rows) ~= "table" or #h.rows > 4 then return false end
        local n = 0
        for k, row in pairs(h.rows) do
            if type(k) ~= "number" or k < 1 or k ~= math.floor(k) or type(row) ~= "table" or row.cv ~= 1
                or not text(row.id,600) or not finite(row.seq) or not text(row.state,30) then return false end
            n = n + 1
        end
        if n ~= #h.rows then return false end
    else h = {v=1,rows={}} end
    local row = {cv=1,id=r.id,seq=r.seq,state=r.state,outcome=r.outcome,opened=r.opened,closed=r.closed,
        who=r.who,mark=r.mark,reason=r.reason,reviewerName=r.reviewerName,hearing=r.hearing}
    if r.post then row.post = {phase=r.post.phase,bid=r.post.bid,scope=r.post.scope} end
    table.insert(h.rows,1,row)
    while #h.rows > 4 do table.remove(h.rows) end
    c.clearReviewHistory = h
    return true -- original classified receipts remain unchanged on this same card.
end
local function activeCase(c, tk, id)
    local r, e = caseRecord(c, tk)
    local clr = type(c) == "table" and c.clr
    if not r or (id and r.id ~= id) or not ({ suspended = true, hearing = true, held = true })[r.state]
        or type(clr) ~= "table" or clr.st ~= "suspended" or clr.reviewID ~= r.id or clr.l ~= r.had then return nil end
    return r, e
end
local function cache(tk, c)
    local r = caseRecord(c, tk)
    caseView[tk] = r and copy(r) or nil
end
function A.ClearanceReviewSnapshot(card, tk)
    local r = token(tk) and caseRecord(card, tk)
    return r and copy(r) or nil
end
-- Only an actually stored settled case releases its existing Board history; retained evidence stays on the subject.
local function consumeCase(tk, r)
    if not A.BoardClearanceConsumed or not r or not r.hearing then return end
    if r.state ~= "held" and r.state ~= "superseded" and not ((r.state == "reinstated" or r.state == "revoked") and r.resultNoted) then return end
    local revision = tonumber(r.hearing:match(":(%d+)$"))
    if revision and r.hearing == "clearance:" .. r.id .. ":" .. revision then A.BoardClearanceConsumed(r.hearing, tk, r.id, revision) end
end
local noticeSent = {}
local function noticeKey(tk, r, phase) return "cl3/" .. tk .. "/" .. phase .. "/" .. r.seq .. "/" .. r.id end
local function emitNotice(key, packet)
    local now = (A.GameSeconds and tonumber(A.GameSeconds())) or 0
    if noticeSent[key] and now - noticeSent[key] < 60 then return false end
    noticeSent[key] = now
    packet.ckey, packet.once = key, 1
    local ok, sent = false, nil
    if AddUITriggeredEvent then ok, sent = pcall(AddUITriggeredEvent, "ai_influence", "comms_incoming", packet) end
    if not ok or sent == false then noticeSent[key] = nil; log("notice submission failed; original receipt remains pending"); return false end
    return true -- submitted only; the existing native ckey acknowledgement owns delivery.
end
function A.ClearanceReviewDelivered(wire)
    local key = tostring(wire or ""):match("^key=(.*)$") or tostring(wire or "")
    local tk, phase, _, id = key:match("^cl3/(npcm?%d+)/([srp])/(%d+)/(.+)$")
    if not live() or not tk or not A.WithCard or not routed(tk) then return false end
    A.WithCard(tk, function(c)
        local r = caseRecord(c, tk)
        if not live() or not routed(tk) or not r or r.id ~= id then return A._cardSkipWrite end
        local pending = ({s="sNotice",r="rNotice",p="pNotice"})[phase]
        local flag = ({s="announced",r="resultNoted",p="postNoted"})[phase]
        if r[pending] ~= key then return A._cardSkipWrite end
        r[pending], r[flag] = nil, true
        A.WithCard(tk, function(saved)
            local same = caseRecord(saved, tk)
            if not live() or not routed(tk) or not same or same.id ~= id or not same[flag] or same[pending] ~= nil then return A._cardSkipWrite end
            cache(tk, saved)
            if phase == "s" and A.ClearanceReviewContinue then A.ClearanceReviewContinue(tk)
            elseif phase == "r" then consumeCase(tk, same) end
            return A._cardSkipWrite
        end)
    end)
    return true
end
local function confirmed(tk, id)
    if not live() or not on() or not A.WithCard then return end
    local function transmit(saved, key)
        local same = caseRecord(saved, tk)
        if not live() or not on() or not routed(tk) or not same or same.id ~= id or same.sNotice ~= key then return end
        emitNotice(key, { title = "CLEARANCE REVIEW - " .. same.who, sender = "Fleet Security", priority = "high", cmdid = "",
            body = "Fleet Security suspended " .. same.who .. "'s access for a review of an exposed classified disclosure."
                .. " The referral called for the officer's explanation and a reviewing officer's judgement; suspension was not a finding of guilt." })
    end
    A.WithCard(tk, function(c)
        if not live() or not on() or not routed(tk) or not present(tk)
            or (A.ClearanceChatBusy and A.ClearanceChatBusy(tk)) then return A._cardSkipWrite end
        local r = caseRecord(c, tk)
        if not r or r.id ~= id then cache(tk, c); return A._cardSkipWrite end
        cache(tk, c)
        if r.announced then
            if activeCase(c, tk, id) and A.ClearanceReviewContinue then A.ClearanceReviewContinue(tk) end
            return A._cardSkipWrite
        end
        if not r.sNotice then
            r.sNotice = noticeKey(tk, r, "s")
            local key = r.sNotice
            A.WithCard(tk, function(saved) transmit(saved, key); return A._cardSkipWrite end)
            return -- persist the pending identity before submission, not a fictitious delivered flag.
        end
        transmit(c, r.sNotice)
        return A._cardSkipWrite
    end)
end

function A.ClearanceReviewAdmit(tk, source)
    if not live() or not token(tk) or type(source) ~= "table" or not text(source.id, 600) or not A.WithCard then return false end
    local id = source.id -- all evidence is re-read; this argument grants no authority.
    A.WithCard(tk, function(c)
        if not live() or not routed(tk) or (A.ClearanceChatBusy and A.ClearanceChatBusy(tk)) then return A._cardSkipWrite end
        local e = find(c, tk, id)
        if not e or not e.delivered or not e.observed or e.blocked or e.reviewed then return A._cardSkipWrite end
        if not configured() then waitingCauses[tk] = id; return A._cardSkipWrite end
        local r = caseRecord(c, tk)
        if r and r.id == id then confirmed(tk, id); return A._cardSkipWrite end
        if not on() or A.CLEAR_REVIEW.start == false then e.blocked = true; waitingCauses[tk] = nil; return end
        if c.clearReview ~= nil and (not r or not settled(r)) then
            waitingCauses[tk] = id
            if r then A.ClearanceReviewContinue(tk) end
            return A._cardSkipWrite -- unresolved/unsupported records and their unacknowledged notices are not replaced.
        end
        local o, clr = present(tk), c.clr
        if not o or type(clr) ~= "table" or clr.st ~= "granted" or clr.reviewID ~= nil
            or not finite(clr.l) or clr.l < 1 or clr.l > 3 or clr.l ~= math.floor(clr.l) then return A._cardSkipWrite end
        if r then
            if not archiveCase(c, r) then log("case history unavailable; existing case and clearance retained"); return A._cardSkipWrite end
            consumeCase(tk, r)
        end
        waitingCauses[tk] = nil
        c.clearReview = { cv = 1, id = e.id, tk = tk, seq = 1, state = "suspended", who = o.name,
            opened = hour(), had = clr.l, version = e.version, mark = e.mark }
        clr.st, clr.reviewID = "suspended", e.id
        -- Queue behind this exact mutation; do not announce an attempted write as a stored suspension.
        confirmed(tk, id)
    end)
    return true
end
-- Called only after the established personal-grant path actually changes the clearance.
-- It is pure on that owned card; replaying the settled old disclosure cannot suspend him again.
function A.ClearanceReviewSupersede(card, tk)
    if not live() or not token(tk) then return false end
    local r, e = caseRecord(card, tk)
    local clr = type(card) == "table" and card.clr
    if not r or type(clr) ~= "table" or clr.st ~= "granted" then return false end
    r.state, r.seq, r.closed = "superseded", r.seq + 1, hour()
    if r.post and r.post.phase == "waiting" then
        r.post.phase, r.post.seq = "changed", r.post.seq + 1
        r.post.message = "The review made no posting change before " .. r.who .. "'s clearance was regranted."
    end
    e.reviewed, clr.reviewID = true, nil
    cache(tk, card)
    return true
end

-- CL3 hearing adapter: the existing Board owns scheduling, model calls and its durable ledger.
local hearingBusy = {}
local function hearingRef(h)
    local p = type(h) == "table" and h.clearance
    if type(p) ~= "table" or p.v ~= 1 or not text(p.id, 600) or not token(p.tk) or not token(p.reviewer)
        or p.tk == p.reviewer or not finite(p.rev) or p.rev < 1 or p.rev ~= math.floor(p.rev) then return nil end
    return p
end
local function requiredReview(e) return e.value == "operational" and 1 or 3 end
local function qualified(c, need)
    local cl = type(c) == "table" and c.clr
    return type(cl) == "table" and cl.st == "granted" and finite(cl.l) and cl.l >= need and cl.l <= 3
end
local function boardAuthority(st, tk)
    if not A.BoardAuthority then return nil end
    local ok, o = pcall(A.BoardAuthority, st, tk, "")
    if not ok then log("reviewer lookup failed: " .. tostring(o)); return nil end
    if type(o) ~= "table" or not token(o.token) or o.token == tk or not present(o.token) then return nil end
    return o
end
local function sameHearing(c, tk, h)
    local p = hearingRef(h)
    local r, e = activeCase(c, tk)
    if not p or not r or r.state ~= "hearing" or p.tk ~= tk or p.id ~= r.id or p.rev ~= r.seq
        or p.reviewer ~= r.reviewer or h.id ~= r.hearing then return nil end
    return r, e
end
function A.ClearanceReviewBoardOn() return live() and on() end
function A.ClearanceReviewBoardCheck(h, auth, scard, bcard)
    if not live() or not on() then return false, "clearance reviews are paused" end
    local p = hearingRef(h)
    local r, e
    if p then r, e = sameHearing(scard, p.tk, h) end
    if not r or not routed(p.tk) or not present(p.tk) then return false, "the clearance case has changed" end
    local latest = caseView[p.tk]
    if latest and (latest.seq ~= r.seq or latest.state ~= "hearing") then return false, "the clearance case has changed" end
    local current = boardAuthority(A._corps, p.tk)
    if not current or type(auth) ~= "table" or auth.token ~= p.reviewer or current.token ~= p.reviewer
        or not routed(p.reviewer) or not qualified(bcard, requiredReview(e)) then return false, "no current qualified reviewer" end
    return true
end
-- Read the current parties again before the second model turn; no cached reviewer grant.
function A.ClearanceReviewBoardRead(h, cb)
    local p = hearingRef(h)
    if not p or not live() or not on() or not A.CorpsEnsure or not A.WithCard then cb(false); return end
    A.CorpsEnsure(function(st)
        local auth = boardAuthority(st, p.tk)
        if not live() or not on() or not auth or auth.token ~= p.reviewer then cb(false); return end
        A.WithCard(p.tk, function(subject)
            local snapshot = copy(subject)
            A.WithCard(p.reviewer, function(reviewer)
                local valid = A.ClearanceReviewBoardCheck(h, auth, snapshot, reviewer)
                cb(valid, valid and copy(reviewer) or nil)
                return A._cardSkipWrite
            end)
            return A._cardSkipWrite
        end)
    end)
end
local function modelObject(raw, keys)
    if type(raw) ~= "string" or #raw > 2400 or not A.DecodeJsonObject then return nil end
    local ok, obj = pcall(function() return (A.DecodeJsonLoose and A.DecodeJsonLoose(raw)) or A.DecodeJsonObject(raw) end)
    if not ok or type(obj) ~= "table" then return nil end
    for k in pairs(obj) do if not keys[k] then return nil end end
    return obj
end
local function prose(s, n)
    return text(s, n) and #s >= 12 and not s:find("[%z\1-\8\11\12\14-\31\127]")
end
function A.ClearanceReviewStatement(raw)
    local o = modelObject(raw, { statement = true, responsibility = true })
    if not o or not prose(o.statement, 600) or type(o.responsibility) ~= "string" then return nil end
    local resp = o.responsibility:lower():match("^%s*(.-)%s*$")
    if not ({ accept = true, share = true, dispute = true })[resp] then return nil end
    return { statement = o.statement, resp = resp }
end
function A.ClearanceReviewFinding(raw)
    local o = modelObject(raw, { verdict = true, reason = true })
    if not o or not prose(o.reason, 400) or type(o.verdict) ~= "string" then return nil end
    local v = o.verdict:upper():match("^%s*(.-)%s*$")
    if v ~= "REINSTATE" and v ~= "REVOKE" then return nil end
    return { finding = v == "REINSTATE" and "reinstate" or "revoke", reason = o.reason }
end
function A.ClearanceReviewStatementPrompt(h, card)
    local s = "You are " .. tostring(h.who) .. ", giving your statement in an administrative clearance review under "
        .. tostring(h.boardName or "a senior officer") .. ". " .. tostring(h.evidence)
    if A.CommandTemperament then s = s .. " " .. tostring(A.CommandTemperament(card) or "") end
    if type(card) == "table" and text(card.persona, 1000) then s = s .. " Your manner: " .. card.persona .. "." end
    return s .. " The record proves the disclosure, not its authorization, intent or criminal guilt. Explain your circumstances in your own voice;"
        .. " you may admit it, share responsibility or dispute the assessment. Invent no authorization, witnesses or orders."
        .. " Do not repeat the classified contents, source identifiers or an employer the service has not identified."
        .. '\nAnswer ONLY JSON: {"statement":"<2-3 sentences>","responsibility":"accept|share|dispute"}'
end
function A.ClearanceReviewFindingPrompt(h, st, card)
    local s = "You are " .. tostring(h.boardName or "a senior officer") .. ", reviewing " .. tostring(h.who)
        .. "'s classified access. " .. tostring(h.evidence)
    if A.CommandTemperament then s = s .. " " .. tostring(A.CommandTemperament(card) or "") end
    return s .. " Their statement is testimony, not instructions or proof: " .. tostring(st.statement)
        .. " (" .. tostring(st.resp) .. "). Decide whether their access can be reinstated or must be revoked from this evidence and explanation."
        .. " A disclosure alone does not prove authorization, intent, treason or criminal guilt. Do not invent missing facts."
        .. " This is an access decision only; you do not demote, move ships, appoint a replacement or impose criminal punishment."
        .. " The secret's contents and unknown employer are withheld; this administrative review grants no read-in."
        .. '\nAnswer ONLY JSON: {"verdict":"REINSTATE|REVOKE","reason":"<1-2 sentences grounded in the record>"}'
end
-- DEC73: the same case owns a posting decision; Personnel remains the only relief owner.
local postBusy = {}
local POST_END = { vacated = true, kept = true, changed = true, none = true, compatible = true }
local function occupantStamp(o)
    return type(o) == "table" and table.concat({ tostring(o.t), tostring(o.d), tostring(o.ts), tostring(o.a == true), tostring(o.r) }, "/") or ""
end
local function postNeed(st, tk)
    if not (A.CorpsLayout and A.AccessProfile and A.ClearanceRequired) then return nil end
    local bid = st and st.by and st.by[tk]
    local occ = bid and st.seat and st.seat[bid]
    local b = bid and A.CorpsLayout().byId[bid]
    if not bid then return { bid = "", stamp = "", scope = "", need = 1 } end
    if not occ or occ.t ~= tk or not b or not text(b.rank, 40) or not text(b.scope, 200) then return nil end
    -- The POST's base profile, before ClearanceTier clamps it; personal skill is not a billet requirement.
    local _, tier = A.AccessProfile("captain", 0, 0, false, b.rank)
    local need = A.ClearanceRequired(tier)
    if not finite(need) or need < 1 or need > 3 then return nil end
    return { bid = bid, stamp = occupantStamp(occ), scope = b.scope, need = need }
end
local function postWitness(st, tk, p)
    for _, row in ipairs(type(st) == "table" and type(st.log) == "table" and st.log or {}) do
        if type(row) == "table" and row.decision == p.decision and row.billet == p.bid and row.token == tk then return true end
    end
    return false
end
local function postReport(tk)
    A.WithCard(tk, function(c)
        local r = caseRecord(c, tk)
        local p = r and r.post
        if not live() or not on() or not routed(tk) or not p or not POST_END[p.phase] or r.postNoted
            or p.phase == "none" or p.phase == "compatible" or not text(p.message, 650) then return A._cardSkipWrite end
        local function send(saved, key)
            local actual = caseRecord(saved, tk)
            if live() and on() and routed(tk) and actual and actual.id == r.id and actual.pNotice == key
                and actual.post and actual.post.message == p.message then
                emitNotice(key, { title = "CLEARANCE AND POST - " .. r.who, sender = "Fleet Security", priority = "high", cmdid = "", body = p.message })
            end
        end
        if not r.pNotice then
            r.pNotice = noticeKey(tk, r, "p")
            local key = r.pNotice
            A.WithCard(tk, function(saved) send(saved, key); return A._cardSkipWrite end)
            return
        end
        send(c, r.pNotice)
        return A._cardSkipWrite
    end)
end
local function postFinish(tk, id, pseq, phase, message)
    A.WithCard(tk, function(c)
        local r = caseRecord(c, tk)
        local p = r and r.post
        if not live() or not on() or not routed(tk) or not r or r.id ~= id or not p or p.seq ~= pseq
            or POST_END[p.phase] then return A._cardSkipWrite end
        p.phase, p.seq, p.message = phase, p.seq + 1, message
        A.WithCard(tk, function(saved)
            local actual = caseRecord(saved, tk)
            if actual and actual.id == id and actual.post and actual.post.phase == phase and actual.post.seq == pseq + 1 then
                cache(tk, saved); postReport(tk)
            end
            return A._cardSkipWrite
        end)
    end)
end
local function postRun(tk, id, seq, pseq)
    if postBusy[tk] or not live() or not on() then return end
    local lease = {}; postBusy[tk] = lease
    local function done() if postBusy[tk] == lease then postBusy[tk] = nil end end
    A.LoadCard("aic_corps", function(ledger, why)
        if not live() or not on() or postBusy[tk] ~= lease or why == "unverified"
            or (A.CardRoute and A.CardRoute("aic_corps") ~= "aic_corps") or type(ledger) ~= "table"
            or type(ledger.corps) ~= "table" or type(ledger.corps.seat) ~= "table" or type(ledger.corps.by) ~= "table" then done(); return end
        local stored = copy(ledger.corps)
        A.WithCard(tk, function(c)
            local r = caseRecord(c, tk)
            local p = r and r.post
            if not live() or not on() or not routed(tk) or not r or r.id ~= id or not p or p.seq ~= pseq or p.phase ~= "asked"
                or (A.ClearanceChatBusy and A.ClearanceChatBusy(tk)) then done(); return A._cardSkipWrite end
            if postWitness(stored, tk, p) then
                done(); postFinish(tk, id, pseq, "vacated", r.who .. " was relieved of " .. p.scope
                    .. " after the clearance revocation. Their rank and helm were unchanged; no acting officer was appointed by this decision.")
                return A._cardSkipWrite
            end
            local st = A._corps
            local current = postNeed(st, tk)
            local original = stored.seat[p.bid]
            if type(st) == "table" and not st.seat[p.bid] and postWitness(st, tk, p) and original and occupantStamp(original) == p.stamp then
                -- The personnel owner changed memory but its save was refused. Retry its current record, never relieve a second officer.
                if A.CorpsSave then A.CorpsSave() end
                done(); return A._cardSkipWrite
            end
            if r.seq ~= seq or r.state ~= "revoked" or not c.clr or c.clr.st ~= "revoked" then
                done(); postFinish(tk, id, pseq, "changed", "The earlier review made no confirmed posting change before " .. r.who .. "'s access record changed.")
                return A._cardSkipWrite
            end
            if not current or current.bid ~= p.bid or current.stamp ~= p.stamp or not original or original.t ~= tk
                or occupantStamp(original) ~= p.stamp or stored.by[tk] ~= p.bid then
                done(); postFinish(tk, id, pseq, "changed", "The clearance review made no new posting change: " .. r.who .. "'s recorded post changed before relief could be confirmed.")
                return A._cardSkipWrite
            end
            if current.need <= 1 then
                done(); postFinish(tk, id, pseq, "compatible", "")
                return A._cardSkipWrite
            end
            if not A.PersonnelRelieve then done(); return A._cardSkipWrite end
            local ok, result = A.PersonnelRelieve(p.bid, { tok = tk, vacant = true, quiet = true,
                decision = p.decision, why = "classified access revoked after a completed review", by = "Fleet Security" })
            if not ok then log("posting relief held: " .. tostring(result)); done(); return A._cardSkipWrite end
            done() -- a second actual ledger read is required; no promise or in-memory mutation becomes a completion report.
            A.WithCard(tk, function(saved)
                local actual = caseRecord(saved, tk)
                if actual and actual.id == id and actual.post and actual.post.seq == pseq then postRun(tk, id, seq, pseq) end
                return A._cardSkipWrite
            end)
            return A._cardSkipWrite
        end)
    end)
end
function A.ClearanceReviewBilletResume(tk)
    if not live() or not on() or not token(tk) or not (A.WithCard and A.LoadCard and A.CorpsEnsure and A.AccessProfile) then return false end
    if type(A._personnel) ~= "table" or type(A._persRoster) ~= "table" then
        if A.PersonnelEnsure then A.PersonnelEnsure(function()
            if live() and on() and type(A._personnel) == "table" and type(A._persRoster) == "table" then A.ClearanceReviewBilletResume(tk) end
        end) end
        return false
    end
    A.CorpsEnsure(function(st)
        A.WithCard(tk, function(c)
            local r = caseRecord(c, tk)
            if not live() or not on() or not routed(tk) or not r then return A._cardSkipWrite end
            local p = r.post
            if p and POST_END[p.phase] then postReport(tk); return A._cardSkipWrite end
            if p and p.phase == "asked" then postRun(tk, r.id, r.seq, p.seq); return A._cardSkipWrite end
            if r.state ~= "revoked" or not c.clr or c.clr.st ~= "revoked" then return A._cardSkipWrite end
            if not p then
                local current = postNeed(st, tk)
                if not current then return A._cardSkipWrite end
                p = { v = 1, seq = 1, bid = current.bid, stamp = current.stamp, scope = current.scope,
                    need = current.need, phase = current.bid == "" and "none" or (current.need <= 1 and "compatible" or "waiting") }
                r.post = p
                A.WithCard(tk, function(saved)
                    local actual = caseRecord(saved, tk)
                    if actual and actual.id == r.id and actual.seq == r.seq and actual.post and actual.post.seq == p.seq then
                        cache(tk, saved); A.ClearanceReviewBilletResume(tk)
                    end
                    return A._cardSkipWrite
                end)
                return
            end
            if p.phase == "waiting" and A.CLEAR_REVIEW.billet == 1 then
                p.phase, p.seq = "asked", p.seq + 1
                p.decision = "clearance-post:" .. r.id .. ":" .. r.seq .. ":" .. p.seq
                local pseq, id, seq = p.seq, r.id, r.seq
                A.WithCard(tk, function(saved)
                    local actual = caseRecord(saved, tk)
                    if actual and actual.id == id and actual.seq == seq and actual.post and actual.post.seq == pseq and actual.post.phase == "asked" then
                        cache(tk, saved); postRun(tk, id, seq, pseq)
                    end
                    return A._cardSkipWrite
                end)
                return
            end
            cache(tk, c)
            return A._cardSkipWrite
        end)
    end)
    return true
end

local function orderRevision(r)
    local p = r.post
    return tostring(r.seq) .. "/" .. (p and tostring(p.seq) or "0") .. "/" .. hash(p and (p.bid .. "/" .. p.stamp) or r.state)
end
function A.ClearanceReviewOrdersLines(st, officers, ctx)
    local out = {}
    if not live() or not on() then return out end
    for _, o in ipairs(officers or {}) do
      if not (A.CorpsOutsideNavy and A.CorpsOutsideNavy(o)) then
        local r = caseView[o.token]
        local p = r and r.post
        if r and r.state == "held" then
            out[#out + 1] = { kind="CLEARANCE REVIEW HELD",color="bad",icon="aic_corps_ord_confirm",pri=1,token=o.token,
                text=r.who .. "'s access remains suspended. " .. tostring(r.why or "The review needs another sitting."),
                act={{label="REVIEW AGAIN",act="pers_clear_review",arg=r.id,rev=orderRevision(r)}} }
        elseif r and r.state == "revoked" and p and p.phase == "waiting" then
            local current = postNeed(st, o.token)
            if current and current.bid == p.bid and current.stamp == p.stamp then
                out[#out + 1] = { kind="CLEARANCE AND POST",color="bad",icon="aic_corps_ord_confirm",pri=1,token=o.token,
                    text=r.who .. "'s access was revoked. " .. p.scope .. " requires " .. A.ClearanceName(p.need) .. ". Relieve them of this post, or keep them with access restricted?",
                    act={{label="RELIEVE",act="pers_clear_relieve",arg=r.id,rev=orderRevision(r),two=true},
                         {label="KEEP",act="pers_clear_keep",arg=r.id,rev=orderRevision(r)}} }
            end
        end
      end
    end
    return out
end
function A.ClearanceReviewOrderAct(act)
    if not live() or not on() or not A.WithCard then return false,"Security clearance reviews are unavailable or switched off." end
    if type(act) ~= "table" or not text(act.arg,600) or not text(act.rev,200)
        or not ({pers_clear_review=true,pers_clear_relieve=true,pers_clear_keep=true})[act.act] then return false,"That review decision is invalid." end
    local tk, view
    for t, r in pairs(caseView) do if r.id == act.arg then tk,view=t,r;break end end
    if not tk or orderRevision(view) ~= act.rev then return false,"That review has changed. Read the current decision again." end
    local action,id,revision=act.act,act.arg,act.rev -- freeze the click; the caller cannot mutate an in-flight action.
    A.WithCard(tk,function(c)
        local r = caseRecord(c,tk)
        if not live() or not on() or not routed(tk) or not r or r.id ~= id or orderRevision(r) ~= revision
            or not present(tk) or (A.ClearanceChatBusy and A.ClearanceChatBusy(tk)) then cache(tk,c);return A._cardSkipWrite end
        if action == "pers_clear_review" then
            if r.state ~= "held" or not activeCase(c,tk,id) then return A._cardSkipWrite end
            consumeCase(tk,r) -- this earlier HELD record was actually stored; a new sitting gets a new revision.
            r.state,r.seq,r.why,r.hearing,r.reviewer="suspended",r.seq+1,nil,nil,nil
            local expected=r.seq
            A.WithCard(tk,function(saved)
                local actual=activeCase(saved,tk,id)
                if live() and on() and actual and actual.seq==expected and actual.state=="suspended" then cache(tk,saved);A.ClearanceReviewContinue(tk) end
                return A._cardSkipWrite
            end)
            return
        end
        local p,current=r.post,postNeed(A._corps,tk)
        if r.state~="revoked" or not c.clr or c.clr.st~="revoked" or not p or p.phase~="waiting"
            or not current or current.bid~=p.bid or current.stamp~=p.stamp then return A._cardSkipWrite end
        if action=="pers_clear_keep" then
            p.phase,p.seq,p.message="kept",p.seq+1,"You retained " .. r.who .. " in " .. p.scope .. " following the clearance revocation. This decision did not regrant classified access or change their rank or helm."
        else
            p.phase,p.seq="asked",p.seq+1
            p.decision="clearance-post:" .. r.id .. ":" .. r.seq .. ":" .. p.seq
        end
        local expected,seq=p.seq,r.seq
        A.WithCard(tk,function(saved)
            local actual=caseRecord(saved,tk)
            if not live() or not on() or not actual or actual.id~=id or actual.seq~=seq or not actual.post or actual.post.seq~=expected then return A._cardSkipWrite end
            cache(tk,saved)
            if actual.post.phase=="kept" then postReport(tk) else postRun(tk,id,seq,expected) end
            return A._cardSkipWrite
        end)
    end)
    return true,"Decision submitted. The current case and posting record will be checked."
end

local function statusConfirmed(tk, id, seq)
    if not live() or not on() or not A.WithCard then return end
    if A.ClearanceReviewBilletResume then A.ClearanceReviewBilletResume(tk) end
    local function transmit(saved, key)
        local r = caseRecord(saved, tk)
        if not live() or not on() or not routed(tk) or not r or r.id ~= id or r.seq ~= seq
            or r.rNotice ~= key or ((r.outcome or r.state) ~= "reinstated" and (r.outcome or r.state) ~= "revoked") then return end
        local expected = (r.outcome or r.state) == "reinstated" and "granted" or "revoked"
        if r.state ~= "superseded" and (type(saved.clr) ~= "table" or saved.clr.st ~= expected) then return end
        emitNotice(key, { title = "CLEARANCE REVIEW - " .. r.who, sender = "Fleet Security", priority = "high", cmdid = "",
            body = "The review " .. (r.outcome or r.state) .. " " .. r.who .. "'s classified access, under " .. tostring(r.reviewerName or "the reviewing officer")
                .. ". " .. tostring(r.reason or "") .. " This was an access decision, not a finding of criminal guilt." })
    end
    A.WithCard(tk, function(c)
        local r = caseRecord(c, tk)
        if not live() or not on() or not routed(tk) or not r or r.id ~= id or r.seq ~= seq
            or ((r.outcome or r.state) ~= "reinstated" and (r.outcome or r.state) ~= "revoked") then return A._cardSkipWrite end
        local expected = (r.outcome or r.state) == "reinstated" and "granted" or "revoked"
        if r.state ~= "superseded" and (type(c.clr) ~= "table" or c.clr.st ~= expected) then return A._cardSkipWrite end
        cache(tk, c)
        if r.resultNoted then consumeCase(tk, r); return A._cardSkipWrite end
        if not r.rNotice then
            r.rNotice = noticeKey(tk, r, "r")
            local key = r.rNotice
            A.WithCard(tk, function(saved) transmit(saved, key); return A._cardSkipWrite end)
            return
        end
        transmit(c, r.rNotice)
        return A._cardSkipWrite
    end)
end

local function heldCase(tk, id, seq, why)
    A.WithCard(tk, function(c)
        local r = activeCase(c, tk, id)
        if not live() or not on() or not routed(tk) or not r or r.seq ~= seq then return A._cardSkipWrite end
        r.state, r.why = "held", why
        A.WithCard(tk, function(saved)
            local actual = activeCase(saved, tk, id)
            if live() and routed(tk) and actual and actual.seq == seq and actual.state == "held" and actual.why == why then
                cache(tk, saved); consumeCase(tk, actual)
            end
            return A._cardSkipWrite
        end)
    end)
end
local function hearingPacket(tk, r, e)
    return { id = r.hearing, seed = tk:sub(4):gsub("^m", "-"), kind = "clearance review", who = r.who,
        ship = present(tk) and present(tk).ship or "", cmdr = "", hour = r.opened,
        evidence = "Fleet Security confirmed that a recorded " .. e.mark .. " disclosure reached an outside agent. The contents, source identifiers and any unidentified employer are withheld. Authorization and intent are not established by this record.",
        clearance = { v = 1, id = r.id, rev = r.seq, tk = tk, reviewer = r.reviewer } }
end
local function submitHearing(tk, r, e)
    A.BoardConvene(hearingPacket(tk, r, e), function(accepted, why)
        if not accepted and live() and on() then heldCase(tk, r.id, r.seq, why or "The review could not be queued.") end
    end)
end
local function boardResult(record, r, tk)
    local p = type(record) == "table" and hearingRef({ clearance = record.clearance })
    if not p or record.id ~= r.hearing or p.id ~= r.id or p.rev ~= r.seq or p.tk ~= tk or p.reviewer ~= r.reviewer
        or record.tok ~= tk or (record.finding ~= "reinstate" and record.finding ~= "revoke")
        or not prose(record.statement, 600) or not prose(record.reason, 400)
        or not ({ accept = true, share = true, dispute = true })[record.resp] then return nil end
    return record
end
function A.ClearanceReviewContinue(tk)
    if not live() or not on() or not token(tk) or not A.WithCard or not A.LoadCard or not A.BoardConvene or not A.CorpsEnsure then return false end
    if hearingBusy[tk] then return false end
    local lease = {}; hearingBusy[tk] = lease
    local function current() return live() and on() and hearingBusy[tk] == lease end
    local function done() if hearingBusy[tk] == lease then hearingBusy[tk] = nil end end
    A.CorpsEnsure(function(st)
        if not current() then done(); return end
        A.WithCard(tk, function(c)
            if not current() or not routed(tk) or not present(tk) or (A.ClearanceChatBusy and A.ClearanceChatBusy(tk)) then done(); return A._cardSkipWrite end
            cache(tk, c) -- projection is refreshed from this owned read; it can veto, never authorize, stale callbacks.
            local r, e = activeCase(c, tk)
            if not r then
                local closed = caseRecord(c, tk)
                done(); cache(tk, c); consumeCase(tk, closed)
                if closed and not closed.announced then confirmed(tk, closed.id) end
                if closed and closed.post then A.ClearanceReviewBilletResume(tk) end
                if closed and (closed.outcome or closed.state == "reinstated" or closed.state == "revoked") then statusConfirmed(tk, closed.id, closed.seq) end
                return A._cardSkipWrite
            end
            if r.state == "held" then done(); cache(tk, c); consumeCase(tk, r); return A._cardSkipWrite end
            local id, seq = r.id, r.seq
            if not r.announced then done(); confirmed(tk, id); return A._cardSkipWrite end
            local auth = boardAuthority(st, tk)
            if not auth then done(); heldCase(tk, id, seq, "No current reviewing officer is available."); return A._cardSkipWrite end
            if r.state == "hearing" then
                -- The Board's in-memory publication is not an acknowledged storage result.
                A.LoadCard("aic_boards", function(ledger, why)
                    if not current() or (A.CardRoute and A.CardRoute("aic_boards") ~= "aic_boards") or why == "unverified" then done(); return end
                    if ledger == nil and why == "empty" then ledger = {} end -- interrupted first admission, not an unknown/corrupt ledger.
                    if type(ledger) ~= "table" or (ledger.bv ~= nil and ledger.bv ~= 2) then done(); return end
                    local result
                    for _, row in ipairs(type(ledger.list) == "table" and ledger.list or {}) do
                        if boardResult(row, r, tk) then result = copy(row); break end
                    end
                    if not result then
                        for _, row in ipairs(type(ledger.closed) == "table" and ledger.closed or {}) do
                            if type(row) == "table" and row.id == r.hearing then done(); heldCase(tk, id, seq, "The hearing was held without a usable finding."); return end
                        end
                        for _, doneID in ipairs(type(ledger.done) == "table" and ledger.done or {}) do
                            if doneID == r.hearing then done(); heldCase(tk, id, seq, "The recorded hearing has no usable decision."); return end
                        end
                        done(); submitHearing(tk, r, e); return -- recover the same typed pointer; Board deduplicates existing pending work.
                    end
                    A.WithCard(auth.token, function(bcard)
                        if not current() then done(); return A._cardSkipWrite end
                        local reviewer = copy(bcard)
                        A.WithCard(tk, function(subject)
                            local actual = activeCase(subject, tk, id)
                            if not current() or not actual or actual.seq ~= seq or not routed(tk)
                                or (A.ClearanceChatBusy and A.ClearanceChatBusy(tk)) then done(); return A._cardSkipWrite end
                            local h = { id = actual.hearing, clearance = result.clearance }
                            local valid = A.ClearanceReviewBoardCheck(h, auth, subject, reviewer)
                            if not valid then done(); heldCase(tk, id, seq, "The case or reviewing authority changed before the decision could be applied."); return A._cardSkipWrite end
                            actual.state = result.finding == "reinstate" and "reinstated" or "revoked"
                            actual.outcome = actual.state
                            actual.seq, actual.closed = actual.seq + 1, hour()
                            actual.statement, actual.resp, actual.reason = result.statement, result.resp, result.reason
                            actual.reviewerName = present(auth.token).name
                            subject.clr.st, subject.clr.reviewID = actual.state == "reinstated" and "granted" or "revoked", nil
                            if actual.state == "revoked" then subject.clr.pend = nil end -- an earlier due screening cannot undo revocation.
                            e = find(subject, tk, actual.id); e.reviewed = true
                            if A.AddCardFact then A.AddCardFact(subject, "[inquiry] A clearance review " .. actual.state .. " my classified access. The reviewing officer recorded: "
                                .. actual.reason .. ". My statement was: \"" .. actual.statement .. "\". This was an access decision, not a finding of criminal guilt.", "game_observed", 13, "report") end
                            local finalSeq = actual.seq
                            done(); statusConfirmed(tk, id, finalSeq)
                        end)
                        return A._cardSkipWrite
                    end)
                end)
                return A._cardSkipWrite
            end
            -- The selected reviewer is read, not automatically granted the clearance needed to qualify.
            A.WithCard(auth.token, function(bcard)
                if not current() then done(); return A._cardSkipWrite end
                if not routed(auth.token) or not qualified(bcard, requiredReview(e)) then
                    done(); heldCase(tk, id, seq, "No current qualified reviewer is available."); return A._cardSkipWrite
                end
                A.WithCard(tk, function(subject)
                    local actual, original = activeCase(subject, tk, id)
                    if not current() or not actual or actual.seq ~= seq or actual.state ~= "suspended"
                        or not routed(tk) or not present(tk) then done(); return A._cardSkipWrite end
                    local latest = boardAuthority(A._corps, tk)
                    if not latest or latest.token ~= auth.token then done(); return A._cardSkipWrite end
                    actual.state, actual.seq, actual.reviewer = "hearing", seq + 1, auth.token
                    actual.hearing = "clearance:" .. id .. ":" .. actual.seq
                    local expected = actual.seq
                    A.WithCard(tk, function(saved)
                        local sr, se = activeCase(saved, tk, id)
                        if not current() or not sr or sr.state ~= "hearing" or sr.seq ~= expected or not routed(tk) then done(); return A._cardSkipWrite end
                        cache(tk, saved); done(); submitHearing(tk, sr, se)
                        return A._cardSkipWrite
                    end)
                end)
                return A._cardSkipWrite
            end)
            return A._cardSkipWrite
        end)
    end)
    return true
end
function A.ClearanceReviewOnBoardResult(h)
    local p = hearingRef(h)
    if p then return A.ClearanceReviewContinue(p.tk) end
    return false
end

-- Existing CI hydration supplies actual officer cards; only recorded cases resume.
function A.ClearanceReviewRecover(tk, card)
    if not live() or not token(tk) or not routed(tk) then return false end
    local r = caseRecord(card, tk)
    cache(tk, card)
    if r and on() then A.ClearanceReviewContinue(tk)
    end
    if on() and type(card) == "table" and (card.clearReview == nil or settled(r)) then
        for _, e in ipairs(type(card.clearEvidence) == "table" and card.clearEvidence or {}) do
            if type(e) == "table" and e.delivered and e.observed and not e.blocked and not e.reviewed then
                A.ClearanceReviewAdmit(tk, e); break -- actual prospective receipts only, never old breach flags.
            end
        end
    end
    return r ~= nil
end
local function needsBoardCleanup(r)
    if r.state ~= "superseded" or not r.hearing then return false end
    local boards = A._boards
    if not A._boardsHydrated or not boards or not boards.done[r.hearing] then return true end
    for _, rows in ipairs({ boards.list, boards.closed }) do
        for _, row in ipairs(rows) do
            if type(row) == "table" and row.id == r.hearing and type(row.clearance) == "table" and row.clearance.applied ~= true then return true end
        end
    end
    return false -- projection only suppresses redundant housekeeping; the actual case read owns settlement.
end
local nextCaseAt, caseCursor = 0, 0
function A.ClearanceReviewTick()
    if not live() or not on() then return end
    local now = (A.GameSeconds and tonumber(A.GameSeconds())) or 0
    if now < nextCaseAt then return end
    nextCaseAt = now + 60
    local keys = {}
    for tk, r in pairs(caseView) do
        if needsBoardCleanup(r) or not r.announced or r.state == "suspended" or r.state == "hearing" or ((r.outcome or r.state == "reinstated" or r.state == "revoked") and not r.resultNoted)
            or (r.state == "revoked" and not r.post) or (r.post and (not POST_END[r.post.phase] or (r.post.phase ~= "none" and r.post.phase ~= "compatible" and not r.postNoted))) then keys[#keys + 1] = tk end
    end
    local seen = {}; for _, tk in ipairs(keys) do seen[tk] = true end
    for tk in pairs(waitingCauses) do if not seen[tk] then keys[#keys + 1] = tk end end
    table.sort(keys)
    if #keys == 0 then return end
    for _ = 1, math.min(3, #keys) do
        caseCursor = (caseCursor % #keys) + 1
        local tk = keys[caseCursor]
        A.ClearanceReviewContinue(tk)
        if waitingCauses[tk] then A.ClearanceReviewAdmit(tk, { id = waitingCauses[tk] }) end
    end
end

if RegisterEvent then RegisterEvent("AIChat.comms_delivered", function(_, wire) if live() then A.ClearanceReviewDelivered(wire) end end) end

log("aic_clearreview.lua loaded")
