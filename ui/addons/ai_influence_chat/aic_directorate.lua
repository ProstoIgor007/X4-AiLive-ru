-- CODEX DEC80: saved office owner. aic_directorate_view.lua exposes its real controls and recorded desks.
AI_Influence = AI_Influence or {}
local A = AI_Influence

-- The standalone fallback refuses legacy requests if the separate controller did
-- not load. It never invents appointments or causes a second native mutation.
A.DIRECTOR_CFG = A.DIRECTOR_CFG or { mode = 1, shore = 0 }
local TOKEN, CAP = "aic_directorate", 8
local nonce = ("dir_" .. tostring({})):gsub("[^%w_]", "_")
local R
local function copy(x)
    if type(x) ~= "table" then return x end
    local t = {}; for k, v in pairs(x) do t[k] = copy(v) end; return t
end
local function finite(x) return type(x) == "number" and x == x and x >= 0 and x < math.huge end
local function token(x) return type(x) == "string" and #x <= 64 and x:match("^npcm?%d+$") ~= nil end
local function words(x, n)
    return type(x) == "string" and #x > 0 and #x <= (n or 120) and not x:find("[%c|]")
end
local function current()
    local ok, j = pcall(function() return A.JournalStatus and A.JournalStatus() end)
    if not ok or type(j) ~= "table" then return end
    local p, b = tostring(j.playId or ""), tostring(j.branch or "")
    if not p:match("^%d+$") or p == "0" or not b:match("^%d+$") then return end
    local key = p .. ":" .. b
    if not R or R.key ~= key then
        R = { key = key, play = p, branch = b, epoch = nonce .. "_" .. key, wait = {} }
    end
    return R
end
local function revision(r) return r.epoch .. ":" .. tostring(r.data.seq) end
local function route()
    if not A.CardRoute then return true end
    local ok, t = pcall(A.CardRoute, TOKEN)
    return ok and t == TOKEN
end
local function valid(d, r)
    if type(d) ~= "table" or d.v ~= 1 or d.play ~= r.play or not finite(d.seq)
        or d.seq % 1 ~= 0 or d.seq > 1000000000 or type(d.history) ~= "table" or #d.history > CAP then return false end
    if d.office ~= nil and (type(d.office) ~= "table" or not token(d.office.t) or not words(d.office.n)
        or not finite(d.office.at) or not words(d.office.by) or not words(d.office.id, 200)) then return false end
    if d.pending ~= nil then
        local p = d.pending
        if type(p) ~= "table" or not token(p.t) or not words(p.n) or not finite(p.at)
            or not words(p.id, 200) or (p.bid ~= nil and not words(p.bid))
            or (p.stamp ~= nil and not words(p.stamp, 200)) or type(p.shore) ~= "boolean" then return false end
    end
    for _, h in ipairs(d.history) do
        if type(h) ~= "table" or not words(h.id, 200) or not words(h.what) or not finite(h.at) then return false end
    end
    return (d.autoHold == nil or type(d.autoHold) == "boolean")
        and (d.policy == nil or d.policy == 0 or d.policy == 1 or d.policy == 2)
end
local function mode()
    if A._tuneLoaded ~= true then return end
    local v = A.DIRECTOR_CFG.mode
    if v == 0 or v == 1 or v == 2 then return v end
end
local function now()
    local ok, n = pcall(function() return A.GameSeconds and A.GameSeconds() end)
    return ok and finite(n) and n or nil
end
local function log(s) if DebugError then DebugError("[AICHAT][DIRECTORATE] " .. s) end end
local function notice(verb, body)
    log(verb .. " " .. body)
    if AddUITriggeredEvent then pcall(AddUITriggeredEvent, "ai_influence", "comms_incoming", {
        title = verb .. " - Director of Intelligence", body = body, sender = "Fleet Headquarters",
        priority = "normal", verb = verb,
    }) end
end
local function same(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return a == b end
    for k, v in pairs(a) do if not same(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end
-- The public card seal covers persona/memories, not custom subsystem fields.
-- Bind the office's effect-bearing fields into that seal without altering its owner.
local function officeSeal(d)
    local parts = {}
    local function add(v)
        local k = type(v)
        local text = k == "number" and string.format("%.17g", v) or tostring(v)
        parts[#parts + 1] = k .. ":" .. #text .. ":" .. text
    end
    add(d.v); add(d.play); add(d.seq); add(d.autoHold); add(d.policy)
    add(d.office ~= nil)
    if d.office then
        local o = d.office; add(o.t); add(o.n); add(o.at); add(o.by); add(o.id)
    end
    add(d.pending ~= nil)
    if d.pending then
        local p = d.pending; add(p.t); add(p.n); add(p.at); add(p.id); add(p.bid); add(p.stamp); add(p.shore)
    end
    add(#d.history)
    for _, h in ipairs(d.history) do add(h.id); add(h.what); add(h.at) end
    local text, h = table.concat(parts, ";"), 5381
    for i = 1, #text do h = (h * 33 + text:byte(i)) % 4294967296 end
    return "aic_directorate_v1:" .. string.format("%.0f", h)
end
local function readRecord(c, raw, r)
    if type(raw) ~= "string" or raw == "" or not A.DecodeCard then return nil end
    local ok, sealed, status = pcall(A.DecodeCard, raw)
    if not ok or status ~= "ok" or type(sealed) ~= "table" or not valid(sealed.directorate, r)
        or type(c) ~= "table" or not same(c.directorate, sealed.directorate)
        or sealed.persona ~= officeSeal(sealed.directorate)
        or not pcall(A.CodecPreflight, sealed, 9000) then return nil end
    return copy(sealed.directorate)
end
local function verifyWrite(r, w)
    if current() ~= r or r.write ~= w or w.reading or w.blocked then return end
    w.reading = true
    local ok = pcall(A.LoadCard, TOKEN, function(c, raw)
        if current() ~= r or r.write ~= w then return end
        w.reading = false
        local d = route() and readRecord(c, raw, r) or nil
        if d and same(d, w.data) then
            r.data, r.write = copy(d), nil
            if w.after then
                local good, err = pcall(w.after)
                if not good then log("confirmed office action held: " .. tostring(err)) end
            end
        elseif route() and ((d and same(d, r.data)) or (c == nil and raw == ""
            and r.data.seq == 0 and not r.data.office and not r.data.pending)) then
            -- Only the exact old record permits a bounded resend of the SAME write.
            -- Never replace another version or repeat the personnel side effect.
            w.retry, w.retryAt = true, (now() or 0) + 30
            log("office write awaiting matching read-back; no completion claimed")
        else
            w.blocked = true
            log("office write read-back differs or is unverified; preserved, no completion claimed")
        end
    end)
    if not ok then w.reading, w.blocked = false, true; log("office read-back unavailable; action held") end
end
local function sendWrite(r, w)
    if current() ~= r or r.write ~= w or not route() then return false end
    w.tries = w.tries + 1
    local ok, stored, why = pcall(A.StoreCard, TOKEN, w.card)
    -- A wire failure still needs a sealed read-back before any resend. Other
    -- refusals (route or preflight) are definitive and keep the old abort path.
    if not ok or (stored ~= true and (stored ~= false or why ~= "transport")) then return false end
    w.retry = false
    verifyWrite(r, w)
    return true
end
local function save(r, d, after)
    if current() ~= r or r.write or not route() or not valid(d, r)
        or not (A.NewCard and A.StoreCard and A.LoadCard and A.CodecPreflight and A.DecodeCard) then return false end
    local c = A.NewCard(); c.directorate = copy(d); c.persona = officeSeal(d)
    if not pcall(A.CodecPreflight, c, 9000) then return false end
    local w = { data = copy(d), card = c, after = after, tries = 0 }
    r.write = w
    if not sendWrite(r, w) then if r.write == w then r.write = nil end; return false end
    return true -- admitted dispatch; r.data and effects await a matching sealed read-back
end
local function history(d, id, what, at)
    table.insert(d.history, 1, { id = id, what = what:sub(1, 120), at = at })
    while #d.history > CAP do table.remove(d.history) end
end
local function currentSeat(tok)
    local st = A._corps
    if type(st) ~= "table" or type(st.seat) ~= "table" or type(st.by) ~= "table" then return nil, "records" end
    local found
    for bid, occ in pairs(st.seat) do
        if type(occ) == "table" and occ.t == tok then
            if found then return nil, "inconsistent" end
            found = bid
        end
    end
    if st.by[tok] ~= found then return nil, "inconsistent" end
    return found
end
local function seatStamp(bid)
    local occ = bid and A._corps and A._corps.seat and A._corps.seat[bid]
    if type(occ) ~= "table" or not (finite(occ.ts) or finite(occ.d)) then return nil end
    return table.concat({ tostring(occ.ts or ""), tostring(occ.d or ""), tostring(occ.r or ""),
        tostring(occ.a == true), tostring(occ.x or ""), tostring(occ.sid or "") }, ":")
end
local function roster(tok, held)
    local rows = held and (A._corpsOfficersAll or A._corpsOfficers) or A._corpsOfficers
    if type(rows) ~= "table" or type(A._corps) ~= "table" or A._corpsLoading then return nil, "records" end
    for _, o in ipairs(rows) do if o.token == tok then return o end end
    return nil, "absent"
end
local function eligible(tok, held)
    if not token(tok) then return nil, "invalid" end
    local o, why = roster(tok, held)
    if not o then return nil, why end
    if A.CorpsOutsideNavy and A.CorpsOutsideNavy(o) then return nil, "civilian" end
    if type(A._persRoster) ~= "table" or not A.PersonnelBarred then return nil, "records" end
    local ok, barred, _, _, state = pcall(A.PersonnelBarred, tok, "post")
    if not ok or state == "pending" then return nil, "records" end
    if barred then return nil, "barred" end
    if A.PersonnelStatus then
        local good, status = pcall(A.PersonnelStatus, tok)
        if not good then return nil, "records" end
        if status == "missing" then return nil, "missing" end
    end
    if not words(o.name) then return nil, "records" end
    return o
end

function A.DirectorateCoreEnsure(after)
    local r = current()
    if not r or not route() or not A.LoadCard then if after then after(false) end; return end
    if r.data or r.bad then if after then after(r.data ~= nil) end; return end
    if after then r.wait[#r.wait + 1] = after end
    if r.loading then return end
    r.loading = true
    A.LoadCard(TOKEN, function(c, raw)
        if current() ~= r then return end
        local d = readRecord(c, raw, r)
        if c == nil and raw == "" then d = { v = 1, play = r.play, seq = 0, history = {} } end
        if not route() or not valid(d, r) then r.bad = true; log("office record unavailable; preserved")
        else r.data = copy(d) end
        r.loading = false
        local w = r.wait; r.wait = {}
        for _, f in ipairs(w) do
            local good, err = pcall(f, r.data ~= nil)
            if not good then log("office record callback failed: " .. tostring(err)) end
        end
    end)
end
function A.DirectorateCoreSnapshot()
    local r = current()
    if not r or not r.data then return nil end
    return copy(r.data), revision(r)
end
function A.DirectorateCoreStatus()
    local r = current()
    return { ready = r ~= nil and r.data ~= nil and not r.bad,
        changing = r ~= nil and (r.write ~= nil or (r.data ~= nil and r.data.pending ~= nil)) }
end
function A.DirectorateCoreCandidates()
    if not current() or mode() == nil then return {} end
    local rows = {}
    for _, o in ipairs(A._corpsOfficers or {}) do
        if eligible(o.token) then
            local tr = type(A._ciTraits) == "table" and A._ciTraits[o.token] or {}
            local rk = A.CorpsRankOf and A.CorpsRankOf(o, A._rankRegistry)
            local ri = 1
            for i, k in ipairs(A.CORPS_RANKS or {}) do if k == rk then ri = i end end
            local q = A.CiQuality and A.CiQuality(o, tr.su, tr.du, ri) or 0
            rows[#rows + 1] = { token = o.token, name = o.name, rank = rk, q = q,
                seat = A._corps.by and A._corps.by[o.token] }
        end
    end
    table.sort(rows, function(x, y) if x.q ~= y.q then return x.q > y.q end; return x.token < y.token end)
    return rows
end
local function resume(r)
    local p = r.data.pending
    if not p then return true end
    if mode() == nil or mode() == 0 then return false, "The office is not taking appointments." end
    local o, why = eligible(p.t)
    if not o then return false, why == "records" and "Personnel records are still being read." or "The named officer is no longer available." end
    local bid, seatError = currentSeat(p.t)
    if seatError or (bid and p.stamp ~= seatStamp(bid)) then return false, "The officer's current post needs confirmation." end
    if p.shore and bid then
        if bid ~= p.bid or not A.PersonnelRelieve then return false, "The officer's current post needs confirmation." end
        local ok, done = pcall(A.PersonnelRelieve, bid, { tok = p.t,
            why = "appointed Director of Intelligence, a shore post", by = "order of the Commander-in-Chief",
            kind = "relief", decision = p.id .. ":shore", quiet = true, conf = false })
        local stillHeld, uncertain = currentSeat(p.t)
        if not ok or not done or stillHeld ~= nil or uncertain then
            return false, "The officer has not left the previous post."
        end
        -- The personnel owner has effected the seat change; do not invent a physical helm handover.
    elseif not p.shore and bid ~= p.bid then
        return false, "The officer's current post needs confirmation."
    end
    if current() ~= r or mode() == nil or mode() == 0 then return false, "The appointment is awaiting confirmation." end
    local d = copy(r.data)
    d.seq, d.pending, d.autoHold, d.policy = d.seq + 1, nil, nil, mode()
    d.office = { t = p.t, n = o.name, at = p.at, by = "the Commander-in-Chief", id = p.id }
    history(d, p.id, "appointed " .. o.name, p.at)
    if not save(r, d, function()
        if mode() == nil or mode() == 0 then return end
        local held, uncertain = currentSeat(p.t)
        notice("DONE", o.name .. " is appointed Director of Intelligence."
            .. (p.shore and not held and not uncertain and " This is a shore appointment; no command post is held." or ""))
    end) then return false, "The appointment is awaiting confirmation." end
    if r.write then return false, "The appointment is awaiting confirmation." end
    return true, o.name .. " is appointed Director of Intelligence."
end
function A.DirectorateCoreAppoint(tok, expected, automatic)
    local r = current()
    if not r or not r.data or not route() then return false, "Directorate records are not ready." end
    if r.write then return false, "The previous change is awaiting confirmation." end
    local m = mode()
    if m == nil then return false, "Settings are still being read." end
    if m == 0 or (automatic and m ~= 2) then return false, "You direct intelligence without a Director." end
    if expected ~= revision(r) then return false, "The records changed; review the appointment again." end
    if r.data.pending then return false, "An appointment is already awaiting confirmation." end
    if r.data.office and r.data.office.t == tok then return false, "This officer already holds the office." end
    local o = eligible(tok)
    local at = now()
    if not o or not at then return false, "This officer cannot take the office at present." end
    local bid, seatError = currentSeat(tok)
    local stamp = bid and seatStamp(bid)
    if seatError or (bid and A.DIRECTOR_CFG.shore == 1 and not stamp) then return false, "The officer's current post needs confirmation." end
    local d = copy(r.data)
    d.seq, d.policy = d.seq + 1, m
    d.pending = { t = tok, n = o.name, at = at, id = r.epoch .. ":" .. d.seq,
        bid = bid, stamp = stamp, shore = A.DIRECTOR_CFG.shore == 1 }
    local completed, message
    if not save(r, d, function() completed, message = resume(r) end) then
        return false, "The appointment could not be recorded."
    end
    if completed then return true, message end
    return true, (r.data.pending and "Appointment recorded; " or "Appointment requested; ")
        .. (message or "the record is awaiting confirmation.")
end
function A.DirectorateCoreRelease(tok, expected)
    local r = current()
    if not r or not r.data or not route() then return false, "Directorate records are not ready." end
    if r.write then return false, "The previous change is awaiting confirmation." end
    if mode() == nil then return false, "Settings are still being read." end
    if expected ~= revision(r) then return false, "The records changed; review the release again." end
    local of = r.data.office
    if r.data.pending or not of or of.t ~= tok then return false, "That officer no longer holds this office." end
    local at = now(); if not at then return false, "The service clock is not ready." end
    local d = copy(r.data); d.seq, d.office, d.autoHold, d.policy = d.seq + 1, nil, true, mode()
    history(d, of.id .. ":released", "released " .. of.n, at)
    if not save(r, d, function()
        notice("DONE", of.n .. " is released as Director of Intelligence. You direct intelligence until the office is filled again.")
    end) then return false, "The release could not be recorded." end
    return true, r.write and "Release requested; the record is awaiting confirmation." or "The Director is released."
end
function A.DirectorateCoreTick()
    local r, m = current(), mode()
    if not r or not r.data or m == nil or not route() then return end
    if r.write then
        local w, at = r.write, now()
        if w.retry and not w.reading and not w.blocked and w.tries < 3 and at and at >= w.retryAt then
            if not sendWrite(r, w) then w.retry, w.retryAt = true, at + 30 end
        end
        return
    end
    if m == 0 then
        if r.data.pending or r.data.office or r.data.autoHold then
            local d, p, of, at = copy(r.data), r.data.pending, r.data.office, now()
            if not at then return end
            d.seq, d.pending, d.office, d.autoHold, d.policy = d.seq + 1, nil, nil, nil, 0
            history(d, (p and p.id or of and of.id or r.epoch) .. ":none", "you direct intelligence", at)
            save(r, d, function()
                if p or of then
                    notice(p and "CANCELLED" or "DONE", "You direct intelligence without a Director."
                        .. (p and " The unfinished appointment is cancelled. Existing commands are unchanged by this cancellation." or " The Director's office is vacant."))
                end
            end)
        end
        return
    end
    if r.data.autoHold and r.data.policy ~= m then
        local d = copy(r.data); d.seq, d.policy = d.seq + 1, m
        if m == 2 then d.autoHold = nil end
        if not save(r, d) then return end
    end
    if r.data.pending then return resume(r) end
    if r.data.office then
        local o, why = eligible(r.data.office.t, true)
        if why == "records" then return end
        if not o then
            local of, d, at = r.data.office, copy(r.data), now()
            if not at then return end
            d.seq, d.office = d.seq + 1, nil
            history(d, of.id .. ":vacant", "office vacant", at)
            save(r, d, function() notice("DONE", "The Director's office is vacant. You direct intelligence.") end)
            return
        end
    elseif m == 2 and not r.data.autoHold then
        local c = A.DirectorateCoreCandidates()[1]
        if c then return A.DirectorateCoreAppoint(c.token, revision(r), true) end
    end
end

-- Fresh tables: drawing or changing a view cannot appoint anyone or change another view.
function A.DirectorateLine()
    return { director = nil, candidates = {}, desks = { ci = {}, screening = {}, foreign = {} },
             readin = {}, witnesses = {} }
end

local titles = {
    appoint = "REFUSED: Director appointment",
    release = "REFUSED: Director release",
    caseofficer = "REFUSED: Case officer release",
}

local function unavailable(_, operation)
    local title = titles[operation]
    if not title then return end
    if AddUITriggeredEvent then
        AddUITriggeredEvent("ai_influence", "comms_incoming", {
            title = title, body = "These Directorate appointments are not available yet. No post has changed.",
            sender = "Fleet Headquarters", priority = "low", verb = "REFUSED",
        })
    end
end

if RegisterEvent then RegisterEvent("AIChat.directorate_unavailable", unavailable) end
if DebugError then DebugError("[AICHAT][DIRECTORATE] aic_directorate.lua loaded") end
