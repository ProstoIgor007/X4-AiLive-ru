-- CODEX DEC80: the real office and recorded desks. No second espionage service.
-- Poll owns bounded hydration. Rendering only copies its last public projection.
-- Existing owners execute appointments, personnel relief and case changes; an
-- admitted/queued store never becomes DONE without matching sealed read-back.
AI_Influence = AI_Influence or {}
local A = AI_Influence
local R
local nonce = ("dirview_" .. tostring({})):gsub("[^%w_]", "_")
local function copy(v)
    if type(v) ~= "table" then return v end
    local t = {}; for k, x in pairs(v) do t[k] = copy(x) end; return t
end
local function canonical(v)
    if type(v) ~= "table" then local s = tostring(v); return type(v) .. #s .. ":" .. s end
    local keys, out = {}, {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    for _, k in ipairs(keys) do out[#out + 1] = canonical(k) .. canonical(v[k]) end
    return "{" .. table.concat(out) .. "}"
end
local function same(a, b) return canonical(a) == canonical(b) end
local function finite(v) return type(v) == "number" and v == v and v >= 0 and v < math.huge end
local function token(v) return type(v) == "string" and #v <= 64 and v:match("^npcm?%d+$") ~= nil end
local function text(v, n)
    return type(v) == "string" and #v > 0 and #v <= (n or 200) and not v:find("[%c|]") and v or nil
end
local function clock()
    local ok, t = pcall(function() return A.GameSeconds and A.GameSeconds() end)
    return ok and finite(t) and t or nil
end
local function state()
    local ok, j = pcall(function() return A.JournalStatus and A.JournalStatus() end)
    if not ok or type(j) ~= "table" then return nil end
    local p, b = tostring(j.playId or ""), tostring(j.branch or "")
    if not p:match("^%d+$") or p == "0" or not b:match("^%d+$") then return nil end
    local key = p .. ":" .. b
    if not R or R.key ~= key then
        R = { key = key, epoch = nonce .. "_" .. key, seq = 0, action = 0, fileSeq = 0,
            cache = {}, reading = {}, files = {}, poll = 0, next = 0 }
    end
    return R
end
local function route(tok)
    if not A.CardRoute then return true end
    local ok, got = pcall(A.CardRoute, tok); return ok and got == tok
end
local function record(tok, c, raw)
    if not route(tok) then return nil, false end
    if c == nil and raw == "" then return A.NewCard and A.NewCard() or {}, true end
    if type(c) ~= "table" or type(raw) ~= "string" or raw == "" or not A.DecodeCard then return nil, false end
    local wireOK, wire = pcall(function() return A.CardDecode and A.CardDecode(raw) end)
    if not wireOK or type(wire) ~= "table" or not finite(wire.ck) then return nil, false end
    local ok, decoded, why = pcall(A.DecodeCard, raw)
    if not ok or why ~= "ok" or type(decoded) ~= "table" or not same(c, decoded) then return nil, false end
    return copy(decoded), true
end
local function read(r, tok, done)
    if state() ~= r or r.reading[tok] then return false end
    if not A.LoadCard or not route(tok) then done(nil, false); return false end
    r.reading[tok] = true
    local ok = pcall(A.LoadCard, tok, function(c, raw)
        if state() ~= r then return end
        r.reading[tok] = nil
        local d, good = record(tok, c, raw)
        done(d, good)
    end)
    if not ok then r.reading[tok] = nil; done(nil, false) end
    return ok
end
local function notice(verb, operation, body)
    if DebugError then DebugError("[AICHAT][DIRECTORATEVIEW] " .. verb .. " " .. operation .. ": " .. body) end
    if AddUITriggeredEvent then pcall(AddUITriggeredEvent, "ai_influence", "comms_incoming", {
        title = verb .. ": " .. operation, body = body, sender = "Fleet Headquarters", priority = "normal", verb = verb,
    }) end
end
local function empty()
    return { director = nil, candidates = {}, desks = { ci = {}, screening = {}, foreign = {} }, readin = {}, witnesses = {},
        available = { office = false, candidates = false, ci = false, screening = false, foreign = false, readin = false, witnesses = false } }
end
local function officer(tk)
    for _, o in ipairs(A._corpsOfficersAll or A._corpsOfficers or {}) do if o.token == tk then return o end end
end
local function inCorps(tk)
    for _, o in ipairs(A._corpsOfficers or {}) do if o.token == tk then return true end end
    return false
end
local function person(tk, known)
    local o = officer(tk)
    local row = { token = token(tk) and tk or nil, name = o and text(o.name) or text(known), inCorps = inCorps(tk) }
    if o then
        local rk = A.CorpsRankOf and A.CorpsRankOf(o, A._rankRegistry)
        row.rank = rk and A.CorpsTitle and A.CorpsTitle(rk) or nil
        local by = A._corps and A._corps.by and A._corps.by[tk]
        local occ = by and A._corps.seat and A._corps.seat[by]
        if type(occ) == "table" and occ.t == tk then
            local layout = A.CorpsLayout and A.CorpsLayout()
            local billet = layout and layout.byId and layout.byId[by]
            row.seat = billet and text(billet.role .. " - " .. billet.scope) or nil
            row.dual = true
        end
    end
    return row
end
local function file(r, id, assignment)
    local key = id .. ":" .. tostring(assignment or "unassigned")
    local old = r.files[key]
    if old then old.seen = r.poll; return old.label end
    r.fileSeq = r.fileSeq + 1
    local label = "CI-" .. r.fileSeq
    r.files[key] = { label = label, id = id, assign = assignment, seen = r.poll }
    return label
end
local function subject(p)
    local s = text(p.nm) or "Unidentified visitor"
    if p.att == true then
        local known = A.FactionName and A.FactionName(p.o)
        if text(known) and known ~= p.o then s = s .. " - " .. known end
    end
    return s
end
local function build(r)
    local v = empty()
    local data, coreRev
    if A.DirectorateCoreSnapshot then data, coreRev = A.DirectorateCoreSnapshot() end
    local status = A.DirectorateCoreStatus and A.DirectorateCoreStatus() or {}
    local cfg = A.DIRECTOR_CFG or {}
    if status.ready and A._tuneLoaded == true then
        v.available.office = not status.changing
        v.available.candidates = v.available.office and cfg.mode ~= 0 and type(A._corpsOfficers) == "table"
            and type(A._corps) == "table" and not A._corpsLoading and type(A._persRoster) == "table" and type(A._personnel) == "table"
        if data.office then
            v.director = person(data.office.t, data.office.n)
            v.director.since = data.office.at
        end
        if v.available.candidates then
            for _, c in ipairs(A.DirectorateCoreCandidates()) do
                local row = person(c.token, c.name)
                row.why = A.CiQualityWord and A.CiQualityWord(c.q) or nil
                v.candidates[#v.candidates + 1] = row
            end
        end
    end
    local ci = r.cache.ci
    if ci and ci.good and not (r.pending and (r.pending.kind == "migrate" or r.pending.stage == "blocked")) then
        v.available.ci, v.available.witnesses = true, true
        local ids = {}; for id in pairs(ci.data.poi or {}) do ids[#ids + 1] = id end; table.sort(ids)
        for _, id in ipairs(ids) do
            local p = ci.data.poi[id]
            if type(p) == "table" and (p.st == "pursued" or p.st == "at large") then
                local held = p.st == "pursued" and type(p.case) == "table" and p.case or nil
                local label = file(r, id, held and held.assign)
                if held and token(held.tk) then
                    local row = person(held.tk, held.nm)
                    row.file, row.subject, row.progress = label, subject(p), "Assigned to the case"
                    row.since = finite(held.d) and held.d * 3600 or nil; row.sinceApprox = row.since ~= nil
                    if row.name then v.desks.ci[#v.desks.ci + 1] = row end
                end
                local seen = {}
                for _, tk in ipairs(type(p.tks) == "table" and p.tks or {}) do
                    local row = person(tk)
                    if row.name then
                        row.file, row.what = label, "Reported an approach by " .. subject(p)
                        v.witnesses[#v.witnesses + 1] = row; seen[row.name] = true
                    end
                end
                for _, name in ipairs(type(p.who) == "table" and p.who or {}) do
                    if text(name) and name ~= "one of your officers" and not seen[name] then
                        v.witnesses[#v.witnesses + 1] = { name = name, file = label, what = "Reported an approach by " .. subject(p), inCorps = false }
                        seen[name] = true
                    end
                end
            end
        end
    end
    local screening = r.cache.screening
    if screening then
        v.available.screening = screening.good and A.ClearanceOn ~= nil and A.ClearanceOn()
        for _, s in ipairs(v.available.screening and screening.rows or {}) do
            local row = person(s.token, s.name)
            row.subject, row.clearance, row.opened, row.openedApprox, row.asker = s.subject, s.clearance, s.opened, s.openedApprox, s.asker
            v.desks.screening[#v.desks.screening + 1] = row
        end
    end
    local network = r.cache.network
    if network and network.good then
        v.available.foreign = true
        for _, a in ipairs(network.data.agents or {}) do
            if type(a) == "table" and token(a.id) and text(a.nm) and a.st ~= "burned" then
                local row = { token = a.id, name = a.nm, inCorps = inCorps(a.id) }
                local where = A.FactionName and A.FactionName(a.fac)
                row.where = text(where) and where ~= a.fac and where or "A foreign realm"
                row.cover = A.IntelBoardCover and A.IntelBoardCover(a) or nil
                v.desks.foreign[#v.desks.foreign + 1] = row
            end
        end
    end
    -- Only visible, player-known fields affect the view revision. Hidden motive,
    -- employer, sabotage, exposure and private case keys never enter this value.
    local signature = canonical(v) .. canonical(coreRev) .. canonical(cfg.mode) .. canonical(cfg.shore)
    if signature ~= r.signature then r.seq, r.signature = r.seq + 1, signature end
    v.revision = r.epoch .. ":" .. r.seq
    r.view, r.coreRevision = v, coreRev
    return v
end
function A.DirectorateLine()
    local r = state()
    -- Ephemeral view interest only: the draw never starts IO or an office action.
    -- Closed screens do not cause repeated scans of every screening/agent record.
    local at = clock()
    if r and at then r.wantUntil = at + 60 end
    return r and copy(r.view or empty()) or empty()
end
-- The actor's existing conversation preparation consumes the same confirmed
-- office owner. No role claim may be inferred from a UI selection or intention.
function A.DirectoratePrepareTurn(ctx, after)
    if A.IsOwnCrew and A.IsOwnCrew(ctx) and A._tuneLoaded == true and A.DirectorateCoreEnsure then
        A.DirectorateCoreEnsure(function() after() end)
    else after() end
end
function A.DirectorateOfficeBlock(tk, ctx)
    if not (A.IsOwnCrew and A.IsOwnCrew(ctx)) or not token(tk) or A._tuneLoaded ~= true then return "" end
    local data = A.DirectorateCoreSnapshot and A.DirectorateCoreSnapshot()
    if not data then return "" end
    if data.office and data.office.t == tk then
        if A.DIRECTOR_CFG.mode == 0 then
            return " Your recorded Director of Intelligence appointment is being stood down. Its closure is not yet confirmed; do not claim it is complete."
        end
        return " YOUR ADDITIONAL OFFICE: you are the recorded Director of Intelligence, answering to the Commander-in-Chief."
            .. " This appointment does not itself change your rank, clearance or ship's orders. The Commander still assigns individual cases."
            .. " Speak from the evidence you actually hold; an office is not proof that a case was delegated, an agent caught or an operation completed."
    end
    if data.seq > 0 then
        return " YOUR OFFICE RECORD: you are not currently appointed Director of Intelligence. An earlier appointment or conversation is not current authority."
    end
    return ""
end
local function assignmentStamp(c)
    local rows = { seq = c.ciAssignmentSeq, assignments = {} }
    for id, p in pairs(c.poi or {}) do
        if type(p) == "table" and type(p.case) == "table" and p.case.assign then
            rows.assignments[id] = { tk = p.case.tk, assign = p.case.assign }
        end
    end
    local s, h = canonical(rows), 5381
    for i = 1, #s do h = (h * 33 + s:byte(i)) % 4294967296 end
    return string.format("%.0f", h)
end
local function hasFact(c, needle)
    for _, f in ipairs(c.facts or {}) do if type(f) == "table" and f.t == needle and f.p == "game_observed" and f.c == "ci_control" then return true end end
    return false
end
local function dispatch(r, p)
    if state() ~= r or r.pending ~= p then return false end
    if not A.WithCard or not A._cardSkipWrite or not route("aic_ai_agents") then
        p.stage = "blocked"
        if p.kind == "release" then notice("NOT CONFIRMED", "Case officer release", "The case record cannot be changed safely right now. No completion is claimed.") end
        return false
    end
    p.stage, p.tries = "queued", p.tries + 1
    local ok = pcall(A.WithCard, "aic_ai_agents", function(c)
        if state() ~= r or r.pending ~= p or not route("aic_ai_agents") then return A._cardSkipWrite end
        if not same(c, p.original) then
            p.refused = true
            r.pending, r.next = nil, 0
            if p.kind == "release" then notice("REFUSED", "Case officer release", "The case records changed. Review the current assignment again. No post has changed.") end
            return A._cardSkipWrite
        end
        local good, why
        local work = copy(c)
        if p.kind == "release" then good, why = A.CiReleaseOn(work, p.id, p.token, p.assign, p.action, p.day)
        else
            local n = A.CiAssignmentIdsOn(work)
            good = n ~= nil and n > 0 and assignmentStamp(work) == p.stamp
            if good then
                local wrote = A.AddCardFact(work, p.receipt, "game_observed", 17, "ci_control")
                good = wrote == true and hasFact(work, p.receipt)
            end
        end
        -- Leave room for EncodeCard's version/checksum/write stamp under its
        -- existing 12000-byte cap. A control must not evict unrelated evidence.
        if good and (not A.CodecPreflight or not pcall(A.CodecPreflight, work, 11700)) then
            good, why = false, "The case record needs review before this change. No post has changed."
        end
        if not good then
            p.refused = true
            r.pending, r.next = nil, 0
            if p.kind == "migrate" then r.cache.ci = { good = false } end
            if p.kind == "release" then notice("REFUSED", "Case officer release", text(why) or "The release could not be recorded. No post has changed.") end
            return A._cardSkipWrite
        end
        c.poi, c.ciAssignmentSeq, c.facts, c.imp = work.poi, work.ciAssignmentSeq, work.facts, work.imp
        p.stage, p.verifyPoll = "dispatched", r.poll + 1
        -- WithCard stores after this callback returns. Verification starts only
        -- on a later poll, never from inside this mutator.
    end)
    if not ok then
        p.stage = "blocked"
        if p.kind == "release" then notice("NOT CONFIRMED", "Case officer release", "The case record could not be changed. No completion is claimed.") end
        return false
    end
    return not p.refused and state() == r
end
local function pending(r, at)
    local p = r.pending
    if not p or p.stage == "queued" or p.stage == "reading" or p.stage == "blocked" then return end
    if p.stage == "retry" then
        if at < p.retryAt then return end
        if p.tries >= 3 then
            p.stage = "blocked"
            if p.kind == "release" then notice("NOT CONFIRMED", "Case officer release", "The changed case record has not been confirmed. No completion is claimed.") end
        else dispatch(r, p) end
        return
    end
    if r.poll < p.verifyPoll then return end
    p.stage = "reading"
    read(r, "aic_ai_agents", function(c, good)
        if r.pending ~= p then return end
        local confirmed = good and (p.kind == "release" and A.CiReleaseRecordedOn(c, p.id, p.token, p.assign, p.action)
            or p.kind == "migrate" and hasFact(c, p.receipt) and assignmentStamp(c) == p.stamp)
        if confirmed then
            r.pending, r.next = nil, 0; r.cache.ci = { good = true, data = c }
            if p.kind == "release" then notice("DONE", "Case officer release", p.name .. "'s release from that case assignment is confirmed. Review the file for its current status.") end
        elseif good and same(c, p.original) then p.stage, p.retryAt = "retry", at + 30
        else
            p.stage = "blocked"; r.cache.ci = { good = false }
            if p.kind == "release" then notice("NOT CONFIRMED", "Case officer release", "The case record differs or cannot be verified. No completion is claimed.") end
        end
        build(r)
    end)
end
local function scanCI(r)
    read(r, "aic_ai_agents", function(c, good)
        if not good or (c.poi ~= nil and type(c.poi) ~= "table") then r.cache.ci = { good = false }; build(r); return end
        local migrated = copy(c)
        local n = A.CiAssignmentIdsOn and A.CiAssignmentIdsOn(migrated)
        if n == nil then r.cache.ci = { good = false }; build(r); return end
        r.cache.ci = { good = true, data = c }
        if n > 0 then
            r.action = r.action + 1
            local p = { kind = "migrate", original = c, stamp = assignmentStamp(migrated), tries = 0,
                action = r.epoch .. ":" .. r.action }
            p.receipt = "[ci register] " .. p.action .. "; assignments " .. p.stamp
            r.pending = p; dispatch(r, p)
        end
        build(r)
    end)
end
local function scanScreening(r)
    if r.screening then return end
    r.screening = true
    read(r, "aic_clearance", function(c, good)
        if not good or (c.pend ~= nil and type(c.pend) ~= "table") then
            r.screening = nil; r.cache.screening = { good = false }; build(r); return
        end
        local keys = {}
        for tk, e in pairs(c.pend or {}) do
            if type(e) ~= "table" or (not e.fac and not token(tk)) then
                r.screening = nil; r.cache.screening = { good = false }; build(r); return
            end
            if not e.fac then keys[#keys + 1] = tk end
        end
        table.sort(keys)
        if #keys > 256 then r.screening = nil; r.cache.screening = { good = false }; build(r); return end
        local rows, all = {}, true
        local function nextCard(i)
            if state() ~= r then return end
            local tk = keys[i]
            if not tk then
                r.cache.screening, r.screening = { good = all, rows = rows }, nil; build(r); return
            end
            read(r, tk, function(card, verified)
                if not verified then all = false
                else
                    local p = type(card.clr) == "table" and card.clr.pend
                    if type(p) == "table" and p.by == "screening" and not p.foreign then
                        local row = person(p.secTk, p.secNm or "Fleet Security")
                        row.subject = text(p.nm) or (officer(tk) and text(officer(tk).name)) or "An officer"
                        row.clearance = A.ClearanceName and A.ClearanceName(p.want) or nil
                        row.opened = finite(p.s) and p.s * 3600 or nil; row.openedApprox = row.opened ~= nil
                        row.asker = "Required by the post"
                        rows[#rows + 1] = row
                    end
                end
                nextCard(i + 1)
            end)
        end
        nextCard(1)
    end)
end
function A.DirectoratePoll()
    local r, at = state(), clock()
    if not r or not at or A._tuneLoaded ~= true then return end
    r.poll = r.poll + 1
    if not r.ownersAsked then
        r.ownersAsked = true
        if type(A._corps) ~= "table" and A.CorpsEnsure then pcall(A.CorpsEnsure) end
        if (type(A._persRoster) ~= "table" or type(A._personnel) ~= "table") and A.PersonnelEnsure then pcall(A.PersonnelEnsure) end
        if A._rankRegistry == nil and A.RankRegistryEnsure then pcall(A.RankRegistryEnsure) end
    end
    if A.DirectorateCoreEnsure then A.DirectorateCoreEnsure() end
    if A.DirectorateCoreTick then A.DirectorateCoreTick() end
    if r.pending then pending(r, at); build(r); return end
    if r.wantUntil and at <= r.wantUntil and at >= r.next then
        r.next = at + 30
        scanCI(r)
        read(r, "aic_agents", function(c, good)
            if good and c.agents ~= nil and type(c.agents) ~= "table" then good = false end
            if good then
                for k, a in pairs(c.agents or {}) do
                    if type(k) ~= "number" or k % 1 ~= 0 or k < 1 or k > #(c.agents or {})
                        or type(a) ~= "table" or not token(a.id) or not text(a.nm) then good = false; break end
                end
            end
            r.cache.network = { good = good, data = c }; build(r)
        end)
        scanScreening(r)
    end
    build(r)
    if r.view.available.ci then
        for key, f in pairs(r.files) do if f.seen < r.poll then r.files[key] = nil end end
    end
end
local function parse(payload, wantFile)
    if type(payload) ~= "string" or #payload > 500 then return nil end
    local out, n = {}, 0
    for entry in (payload .. "|"):gmatch("([^|]*)|") do
        local k, v = entry:match("^([a-z]+)=(.+)$")
        if not k or out[k] or (k ~= "token" and k ~= "revision" and not (wantFile and k == "file")) then return nil end
        out[k], n = v, n + 1
    end
    if n ~= (wantFile and 3 or 2) or not token(out.token) or not text(out.revision, 200)
        or (wantFile and (not text(out.file, 30) or not out.file:match("^CI%-%d+$"))) then return nil end
    return out
end
function A.DirectorateRequest(operation, payload)
    local title = ({ appoint = "Director appointment", release = "Director release", caseofficer = "Case officer release" })[operation]
    if not title then return false end
    local r, request = state(), parse(payload, operation == "caseofficer")
    if not r or not request then notice("REFUSED", title, "The request needs a current officer and record. No post has changed."); return false end
    local v = build(r)
    if not v.revision or v.revision ~= request.revision then
        notice("REFUSED", title, "The records changed. Review the current assignment again. No post has changed."); return false
    end
    if r.pending and operation == "caseofficer" then
        notice("REFUSED", title, "The previous case change is awaiting confirmation. No further post has changed."); return false
    end
    if operation ~= "caseofficer" then
        if not v.available.office then notice("REFUSED", title, "Directorate records are not ready. No post has changed."); return false end
        local fn = operation == "appoint" and A.DirectorateCoreAppoint or A.DirectorateCoreRelease
        local ok, msg = fn(request.token, r.coreRevision)
        if not ok then notice("REFUSED", title, msg)
        elseif A.DirectorateCoreStatus().changing then notice("ACCEPTED", title, "The request is awaiting confirmation.") end
        build(r); return ok
    end
    local found
    for _, row in ipairs(v.desks.ci) do if row.file == request.file and row.token == request.token then found = row end end
    local handle
    for _, f in pairs(r.files) do if f.label == request.file then handle = f end end
    if not v.available.ci or not found or not handle or not handle.assign then
        notice("REFUSED", title, "That case assignment is not available. No post has changed."); return false
    end
    local at = clock(); if not at then notice("REFUSED", title, "The service clock is not ready. No post has changed."); return false end
    r.action = r.action + 1
    local p = { kind = "release", original = copy(r.cache.ci.data), id = handle.id, token = request.token,
        assign = handle.assign, name = found.name, action = r.epoch .. ":" .. r.action, day = math.floor(at / 3600), tries = 0 }
    r.pending = p
    local admitted = dispatch(r, p)
    if admitted and r.pending == p then notice("ACCEPTED", title, "The release is awaiting confirmation.") end
    build(r); return admitted
end
if RegisterEvent then
    RegisterEvent("AIChat.directorate_appoint", function(_, p) A.DirectorateRequest("appoint", p) end)
    RegisterEvent("AIChat.directorate_release", function(_, p) A.DirectorateRequest("release", p) end)
    RegisterEvent("AIChat.directorate_caseofficer", function(_, p) A.DirectorateRequest("caseofficer", p) end)
    RegisterEvent("AIChat.poll", function() A.DirectoratePoll() end)
end
if DebugError then DebugError("[AICHAT][DIRECTORATEVIEW] aic_directorate_view.lua loaded") end
