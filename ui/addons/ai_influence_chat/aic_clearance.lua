-- aic_clearance.lua - SECURITY CLEARANCES, slice CL1 (Ken 2026-10-28: "We need to categorize military information using CAF
-- security clearances ... officers have different security clearances and that gives them access to different protected
-- information"). Research, reconcile and slice plan: Notion "Security clearances and classified information (CAF model)".
--
-- The Government of Canada's model: information is marked by the injury its compromise would cause (CONFIDENTIAL / SECRET /
-- TOP SECRET); a person is screened to a level (reliability status - here BASIC - / SECRET / TOP SECRET); and access needs the clearance AND a need
-- to know - "rank and clearance alone do not entitle anyone". CL1: every person HOLDS a clearance, recorded on his card and
-- granted with his post (the billet requirement - FSO 4's bound-to-secrecy posts are the TOP SECRET ones); what he may know is
-- read from what he holds; every secret carries its marking; and someone who sees a fleet in his own sector knows what he saw,
-- not the plan behind it (Ken 2026-10-28, "only what he can see"). Granted by the post, the levels equal the access tiers the
-- mod inferred before, so who knows what does not change: what changes is that it is HELD, NAMED and on the record - the
-- record CL2 (screening by a security officer), CL3 (review for cause, suspension, revocation) and CL4 (AI realms, sleepers)
-- build on.
-- SETTINGS: MILITARY > OFFICERS "Security clearances" (CLEAR.on) OFF = the inferred tiers and unmarked secrets, byte for byte;
-- POLITICAL > ESPIONAGE "Bystanders see only the fleet" (CLEAR.sight) OFF = presence tells the whole secret (#311 as shipped).
--
-- IN THE GAME'S OWN TERMS (Ken 2026-10-28: rename the security things "to fit in the context of our game and mod, extrapolate
-- this to the entire security clearance context") - as the National Defence Act became the Fleet Defence Act and its Code:
--   reliability status -> BASIC clearance; the national interest -> the Fleet (a realm, for a realm's people); the Unit Security
--   Supervisor and the screening authority -> Fleet Security; the Standard on Security Screening -> the Fleet's own Standing
--   Orders FSO 6 (security clearances) and FSO 7 (screening) in tools/law/csd.json; the disclosure offence -> s.75 of the
--   officer's OWN realm's Code, cited as that Code cites ("CSD s.75", "Federal Code s.75", "Protectorate Service Code art. 75").
--   SECRET, TOP SECRET, CONFIDENTIAL and SPECIAL ACCESS stay: every service in the galaxy uses them. No player-facing text or
--   briefing names a real country, department or statute.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][CLEARANCE] " .. tostring(m)) end end

A.CLEAR = A.CLEAR or {}
if A.CLEAR.on == nil then A.CLEAR.on = true end
if A.CLEAR.sight == nil then A.CLEAR.sight = true end
if A.CLEAR.rep == nil then A.CLEAR.rep = 1 end   -- DEC-117: political SECRET or logistics BASIC post ceiling.
if A.CLEAR.foreign == nil then A.CLEAR.foreign = 1 end -- CL4: 0 legacy, 1 official insiders, 2 every agent rise

-- the clearance levels (FSO 6); 0 = none (a civilian is not screened)
A.CLEAR_LEVELS = { "BASIC", "SECRET", "TOP SECRET" }
local FROM_TIER = { low = 1, med = 2, high = 3 }
local TO_TIER = { "low", "med", "high" }

function A.ClearanceOn() return A.CLEAR.on ~= false end
function A.RepresentativeClearanceCap(role)
    if role == "faction representative" and A.ClearanceOn() then
        return A.CLEAR.rep == 1 and 2 or 1
    end
end
function A.ClearanceName(l) return A.CLEAR_LEVELS[tonumber(l) or 0] or "NONE" end

-- the marking of a world secret: what its compromise would cost (FSO 3) - treaty terms SECRET, deployments and plans TOP SECRET
function A.MarkingOf(e)
    if type(e) ~= "table" then return nil end
    if e.vis == "secret-strategic" then return "TOP SECRET" end
    if e.vis == "secret-terms" then return "SECRET" end
    return nil
end
-- the marking of a need-to-know item by its value (aic_knowledge.lua): an order to one ship CONFIDENTIAL, a fleet's plans
-- TOP SECRET, sources and covert work TOP SECRET // SPECIAL ACCESS
local VALUE_MARK = { routine = "UNCLASSIFIED", operational = "CONFIDENTIAL", strategic = "TOP SECRET", crown = "TOP SECRET // SPECIAL ACCESS" }
function A.MarkingOfValue(v) return VALUE_MARK[tostring(v or "")] end

local function gameDay()
    local t = 0
    pcall(function() t = A.GameSeconds() end)
    return math.floor((tonumber(t) or 0) / 3600)
end

-- the clearance his post requires (the billet requirement): the access tier his post gives (AccessProfile), as a level
function A.ClearanceRequired(tier) return FROM_TIER[tostring(tier or "low")] or 1 end

-- what he HOLDS: { l = level, st = "granted" | "suspended" | "revoked", by = "billet" | ..., d = game hour }. CL1 grants by the
-- post: a person met for the first time is granted his post's requirement, and a post that requires more raises it (CL2 puts
-- a screening there). Nil when clearances are OFF or there is no card.
function A.ClearanceScreened(fid)
    fid = tostring(fid or "")
    return fid == "player" or (type(A._facNames) == "table" and A._facNames[fid] ~= nil)
end
local function isPlayerCivilian(fid, who)
    if tostring(fid or "") ~= "player" then return false end
    local tk = (type(who) == "table" and who.tok) or (type(who) == "string" and who) or nil
    return tk ~= nil and A.CorpsOutsideNavy ~= nil and A.CorpsOutsideNavy(tostring(tk)) == true
end
function A.ClearanceHeld(card, tier, fid, who)
    if not A.ClearanceOn() or type(card) ~= "table" then return nil end
    -- only a state screens its people (the player's, and the 24 powers of the faction registry): a captain of the civilian
    -- traders, a smuggler, a visitor holds no clearance (live 2026-10-28: a civilian captain was "granted TOP SECRET")
    if fid ~= nil and not A.ClearanceScreened(fid) then return nil end
    if isPlayerCivilian(fid, who) then return nil end
    local need = A.ClearanceRequired(tier)
    local c = card.clr
    if type(c) == "table" and c.st == "granted" and type(c.pend) == "table" and c.pend.foreign and c.pend.foreign == fid
        and (tonumber(c.pend.want) or 0) <= (tonumber(c.l) or 0) then c.pend = nil end
    if type(c) == "table" and type(c.pend) == "table" and c.pend.foreign and c.pend.foreign == fid and A.ClearanceForeignPolicy() > 0 then
        A.ClearanceResolve(card, type(who) == "table" and who.tok or c.pend.tok, gameDay())
    end
    if type(c) ~= "table" or not tonumber(c.l) then
        -- first met: he holds what his post requires - an officer already serving was screened before we met him
        c = { l = need, st = "granted", by = "billet", d = gameDay() }
        card.clr = c
        log("granted " .. A.ClearanceName(need) .. " with the post (billet)")
    elseif c.st == "granted" and tonumber(c.l) < need then
        -- CL2 his post now needs more. The player's own officers go by the grant mode (SETTINGS): screened by a security officer,
        -- or held until the player grants it; until then he keeps what he holds ("access above the current clearance is
        -- prohibited until the new clearance is granted", DND). Anyone else, and BY THE POST: raised with the post.
        if tostring(fid or "") ~= "player" and A.ClearanceForeignPolicy() > 0 and A.ClearanceScreened(fid) then
            A.ClearanceForeignSeek(card, who, need, fid)
        elseif tostring(fid or "") == "player" and (tonumber(A.CLEAR.mode) or 2) ~= 1 then
            -- never raised here, whoever asks: only a screening (or the commander's word) raises him
            -- A completed refusal is not a fresh request. Otherwise every briefing reopens it with a new seed;
            -- even a caught contact can pass the next roll while his breach is still known. Like the foreign
            -- path, retain the same/lower refusal on automatic reads. The commander's explicit words still
            -- call ClearanceSeek themselves, and YOU GRANT / BY THE POST retain their policy alternatives.
            local denied = type(c.denied) == "table" and (not c.denied.fac or c.denied.fac == "player")
                and (tonumber(c.denied.want) or 0) >= need and (tonumber(A.CLEAR.mode) or 2) == 2
            if not denied and type(who) == "table" and who.tok then A.ClearanceSeek(c, who, need) end
        else
            log("raised " .. A.ClearanceName(c.l) .. " -> " .. A.ClearanceName(need) .. " with the post (billet)")
            c.l, c.by, c.d = need, "billet", gameDay()
            if type(c.pend) == "table" and c.pend.foreign and c.pend.foreign == fid and (tonumber(c.pend.want) or 0) <= need then c.pend = nil end
        end
    end
    return c
end

-- ---------------------------------------------------------------- CL2 SCREENING (Ken 2026-10-28: "a mix of position requirements as
-- well as a screening process where a security officer assesses an officer for eligibility ... all 3 of these should be config
-- options"). SETTINGS MILITARY > OFFICERS "Who grants clearances": 1 BY THE POST, 2 A SECURITY OFFICER SCREENS (default), 3 YOU
-- GRANT; "A screening takes": game hours.
if A.CLEAR.mode == nil then A.CLEAR.mode = 2 end
if A.CLEAR.screenH == nil then A.CLEAR.screenH = 6 end
local TOKEN = "aic_clearance"   -- the screenings in progress: { pend = { [officer token] = { due = hour, nm = name } } }

local function notify(title, body)
    -- CLAUDE VOICE-ALL V7 (AGENT-WAYS)
    if A.VoicePersonnel and A.VoicePersonnel(title, body, "normal", "", "You are telling the commander about an officer's security clearance.", nil, "Fleet Security") then return end
    if AddUITriggeredEvent then
        pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = title, sender = "Fleet Security",
            priority = "normal", cmdid = "", body = body }) end)
    end
end

-- who screens: the corps' sharpest investigator (aic_ci.lua CiQuality - skill, suspicious nature, duty, rank), never the man
-- himself and never one known to have given secrets away. One the other side has turned (a breach nobody knows of) screens like
-- anyone else on paper - and never finds anything.
function A.ClearanceSecurityOfficer(exceptTok)
    local best
    for _, o in ipairs(A._corpsOfficers or {}) do
        local br = type(A._ciBreach) == "table" and A._ciBreach[o.token] or nil
        if o.token and o.token ~= exceptTok and not (type(br) == "table" and br.known)
            and not (A.CorpsOutsideNavy and A.CorpsOutsideNavy(o)) then
            local tr = type(A._ciTraits) == "table" and A._ciTraits[o.token] or {}
            local rk = A.CorpsRankOf and A.CorpsRankOf(o, A._rankRegistry)
            local ri = 1
            for i, k in ipairs(A.CORPS_RANKS or {}) do if k == rk then ri = i end end
            local q = A.CiQuality and A.CiQuality(o, tr.su, tr.du, ri) or 0.3
            if not best or q > best.q then
                local t = rk and A.CorpsTitle and A.CorpsTitle(rk)
                best = { token = o.token, title = (t and (t .. " ") or "") .. tostring(o.name), q = q, sab = type(br) == "table" or nil }
            end
        end
    end
    return best
end

-- his post needs `want`: open a screening (mode 2) or wait for the commander (mode 3). Idempotent: one open request at a time.
function A.ClearanceSeek(c, who, want, regrant)
    -- CODEX CL3: a new request is not a way to replace/reroll a suspended officer's held screening.
    if c.st == "suspended" or (c.st == "revoked" and type(regrant) ~= "table") then return end
    if type(c.pend) == "table" and (tonumber(c.pend.want) or 0) >= want then
        if c.st ~= "revoked" or (c.pend.regrant == true and c.pend.review == regrant.id and c.pend.reviewSeq == regrant.rev) then return end
    end
    local now, nm = gameDay(), tostring(who.nm or who.tok)
    if (tonumber(A.CLEAR.mode) or 2) == 3 then
        c.pend = { want = want, by = "you", s = now, nm = nm }
        log("SCREEN " .. nm .. ": the post needs " .. A.ClearanceName(want) .. " - waiting for the commander's grant")
        notify("CLEARANCE - " .. nm, nm .. "'s post now calls for " .. A.ClearanceName(want) .. " clearance. He holds "
            .. A.ClearanceName(c.l) .. " until you grant it.")
        return
    end
    local sec = A.ClearanceSecurityOfficer(who.tok)
    local h = math.max(1, tonumber(A.CLEAR.screenH) or 6)
    -- DEC80: preserve the selected officer's identity; a title can name several people.
    c.pend = { want = want, by = "screening", s = now, due = now + h, nm = nm, secNm = sec and sec.title or "Fleet Security",
               secTk = sec and sec.token or nil, q = sec and sec.q or 0.3, sab = sec and sec.sab or nil }
    if c.st == "revoked" then c.pend.regrant, c.pend.review, c.pend.reviewSeq = true, regrant.id, regrant.rev end -- CODEX CL3: explicit fresh request only.
    if A.WithCard then
        A.WithCard(TOKEN, function(m)
            m.pend = type(m.pend) == "table" and m.pend or {}
            m.pend[tostring(who.tok)] = { due = now + h, nm = nm }
        end)
    end
    log("SCREEN " .. nm .. " opened for " .. A.ClearanceName(want) .. " by " .. c.pend.secNm .. " (quality " .. string.format("%.2f", c.pend.q)
        .. (c.pend.sab and ", TURNED - he will find nothing" or "") .. "), due in " .. h .. " h")
    notify("SCREENING - " .. nm, c.pend.secNm .. " has opened the screening of " .. nm .. " for " .. A.ClearanceName(want)
        .. (c.st == "revoked" and ". Their access remains revoked until a new clearance is earned."
            or (". Until it is granted he holds " .. A.ClearanceName(c.l) .. ".")))
end

-- pure on the card: settle a screening that is due. Adverse facts from his own record lower his chance (greed, past lies); the
-- dice decide (seeded - a reload rolls the same). A turned officer (a breach nobody knows of) is CAUGHT with a chance set by the
-- security officer's quality - never by a turned one - or he passes, and only the debug log knows. -> outcome, or nil.
function A.ClearanceResolve(card, tok, now)
    local c = type(card) == "table" and card.clr
    local p = type(c) == "table" and c.pend
    -- CODEX CL3: screening a higher post cannot adjudicate a cause-based suspension.
    -- Retain the same pending request/seed until the actual review reinstates him.
    if type(c) == "table" and c.st == "suspended" then return nil end
    if type(p) ~= "table" or p.by ~= "screening" or (tonumber(now) or 0) < (tonumber(p.due) or 0) then return nil end
    if c.st == "revoked" then -- a former promotion request cannot resurrect a completed revocation.
        if p.regrant ~= true then return nil end
        local ref = A.ClearanceReviewSnapshot and A.ClearanceReviewSnapshot(card, tostring(tok))
        if card.clearReview ~= nil and (not ref or ref.state ~= "revoked" or ref.id ~= p.review or ref.seq ~= p.reviewSeq) then return nil end
    end
    if p.foreign and A.ClearanceForeignPolicy() == 0 then return nil end
    local out = { tok = tostring(tok), nm = p.nm, want = p.want, had = c.l, sec = p.secNm,
                  secTk = (not p.foreign) and p.secTk or nil, foreign = p.foreign, wasRevoked = c.st == "revoked" }
    local br = card.breach
    if (type(br) == "table" and not br.known) or (p.foreign and card.informant ~= nil) then
        out.catch = p.sab and 0 or math.floor(15 + 60 * math.max(0, math.min(1, tonumber(p.q) or 0.3)))
        out.roll = A.Roll100 and A.Roll100("screencatch|" .. tostring(tok) .. "|" .. tostring(p.s)) or 100
        if out.roll <= out.catch then
            if type(br) == "table" then br.known, br.bysec = true, p.secNm end
            if p.foreign and card.informant ~= nil then card.informantCaught = { fac = p.foreign, d = now, by = p.secNm } end
            out.result, out.why = "caught", "contact with a foreign service" .. ((type(br) == "table" and br.oname) and (" (" .. tostring(br.oname) .. ")") or "")
        else
            out.result, out.missed = "granted", true
        end
    end
    if not out.result then
        local d = type(card.dnd) == "table" and card.dnd or {}
        local greed, dec, adverse, why = tonumber(d.greed) or 5, tonumber(card.deceits) or 0, 0, {}
        if greed >= 7 then adverse = adverse + 10 + 5 * (greed - 7); why[#why + 1] = "a man who can be bought" end
        if dec > 0 then adverse = adverse + math.min(20, 5 * dec); why[#why + 1] = "a record of lies" end
        out.chance = math.max(5, 95 - adverse)
        out.roll = A.Roll100 and A.Roll100("screen|" .. tostring(tok) .. "|" .. tostring(p.s)) or 1
        out.result, out.why = (out.roll <= out.chance) and "granted" or "denied", table.concat(why, " and ")
    end
    if out.result == "granted" then
        c.l, c.by, c.d = p.want, "screening", now
        if p.regrant == true then
            c.st = "granted"
            if A.ClearanceReviewSupersede then A.ClearanceReviewSupersede(card, tostring(tok)) end
        end
    else c.denied = { want = p.want, d = now, why = out.why, fac = p.foreign } end
    c.pend = nil
    log("SCREEN " .. tostring(out.nm) .. " -> " .. out.result:upper() .. " " .. A.ClearanceName(out.want) .. " by " .. tostring(out.sec)
        .. (out.catch and (" | turned: catch " .. out.catch .. " rolled " .. out.roll .. (out.missed and " -> MISSED" or " -> CAUGHT"))
            or (" | chance " .. tostring(out.chance) .. " rolled " .. tostring(out.roll) .. ((out.why ~= "") and (" (" .. out.why .. ")") or ""))))
    return out
end

function A.ClearanceAnnounce(o)
    if not o or o.foreign then return end -- a foreign service does not brief the player on an unknown person
    local nm, lv, had = tostring(o.nm), A.ClearanceName(o.want), A.ClearanceName(o.had)
    if o.result == "granted" then
        notify("CLEARED - " .. nm, tostring(o.sec) .. " has completed the screening of " .. nm .. ". He holds " .. lv .. " clearance from today.")
    elseif o.result == "caught" then
        notify("SCREENING - CONTACT FOUND", tostring(o.sec) .. "'s screening of " .. nm .. " found " .. tostring(o.why) .. ". The clearance is"
            .. (o.wasRevoked and " refused; their access remains revoked." or (" refused; he holds " .. had .. " for now.")))
    else
        notify("CLEARANCE REFUSED - " .. nm, tostring(o.sec) .. " did not clear " .. nm .. " for " .. lv .. ((o.why ~= "") and (": " .. o.why) or "")
            .. (o.wasRevoked and ". Their access remains revoked." or (". He keeps " .. had .. ".")))
    end
end

-- the roster pass (aic_corps.lua): settle every screening that is due
function A.ClearanceTick()
    if not A.ClearanceOn() or not A.WithCard or (A.TuneHydrate and not A._tuneLoaded) then return end
    if A.ClearanceReviewTick then A.ClearanceReviewTick() end -- CODEX CL3: bounded recorded-case recovery, no second roster/model poll.
    local now = gameDay()
    A.WithCard(TOKEN, function(m)
        m.pend = type(m.pend) == "table" and m.pend or {}
        for tok, e in pairs(m.pend) do
            local due = tonumber(type(e) == "table" and e.due) or 0
            if due <= now and (type(e) ~= "table" or not e.fac or A.ClearanceForeignPolicy() > 0)
                and not A.ClearanceChatBusy(tok) then
                local target, expectedDue = tostring(tok), due
                A.WithCard(target, function(card)
                    if A.ClearanceChatBusy(target) then return A._cardSkipWrite end
                    local c = type(card.clr) == "table" and card.clr or nil
                    -- CODEX CL3: keep the service's due index as well as the personal request.
                    if c and c.st == "suspended" then return A._cardSkipWrite end
                    if c and type(c.pend) == "table" and c.pend.foreign and A.ClearanceForeignPolicy() == 0 then return A._cardSkipWrite end
                    local out = A.ClearanceResolve(card, target, now)
                    local expected = c and { l = c.l, st = c.st, by = c.by, d = c.d }
                    local denied = out and out.result ~= "granted" and type(c.denied) == "table" and {
                        want = c.denied.want, d = c.denied.d, why = c.denied.why, fac = c.denied.fac }
                    A.WithCard(target, function(saved) -- CODEX CL3: announce only the actual stored screening outcome.
                        local actual = type(saved.clr) == "table" and saved.clr or nil
                        if actual and type(actual.pend) == "table" then return A._cardSkipWrite end -- refused write or a retained/new request.
                        if out and actual and expected and actual.l == expected.l and actual.st == expected.st
                            and actual.by == expected.by and actual.d == expected.d
                            and (not denied or (type(actual.denied) == "table" and actual.denied.want == denied.want
                                and actual.denied.d == denied.d and actual.denied.why == denied.why and actual.denied.fac == denied.fac)) then A.ClearanceAnnounce(out) end
                        A.WithCard(TOKEN, function(current)
                            local entry = type(current.pend) == "table" and current.pend[target] or nil
                            if entry and (tonumber(type(entry) == "table" and entry.due) or 0) == expectedDue then current.pend[target] = nil end
                        end)
                        return A._cardSkipWrite
                    end)
                    if not out then return A._cardSkipWrite end
                end)
            end
        end
    end)
end

-- CL4: official permission and illicit reach have different owners. Named contacts use their
-- personal card. Abstract outside agents retain their old reach except under the explicit ALL mode.
-- The conversation owns its current personal card. Check before the read and again when
-- an async read returns; WithCard's explicit sentinel avoids a stale no-op store too.
function A.ClearanceChatBusy(tok)
    local term = rawget(_G, "X4_Terminal_Menu")
    if not (term and term.active and type(term.currentContext) == "table") then return false end
    if not A.ResolveNpcToken then return true end
    local ok, active = pcall(A.ResolveNpcToken, term.currentContext)
    return not ok or active == nil or tostring(active) == "" or tostring(active) == tostring(tok)
end
function A.ClearanceForeignPolicy()
    if not A.ClearanceOn() then return 0 end
    return math.max(0, math.min(2, tonumber(A.CLEAR.foreign) or 1))
end
local function hostQuality(fid)
    local w = A.SpyWatcher and A.SpyWatcher({ heat = A._ciHeat }, { target = fid }) or {}
    return math.max(0, math.min(1, (tonumber(w.keenness) or 5) / 10))
end
function A.ClearanceForeignSeek(card, who, want, fid)
    local c = type(card) == "table" and card.clr
    if A.ClearanceForeignPolicy() == 0 or tostring(fid or "") == "player" or not A.ClearanceScreened(fid)
        or type(c) ~= "table" or c.st ~= "granted" or (tonumber(c.l) or 0) >= want then return end
    if type(c.denied) == "table" and c.denied.fac == fid and (tonumber(c.denied.want) or 0) >= want then return end
    if type(c.pend) == "table" and (tonumber(c.pend.want) or 0) >= want then return end
    if type(who) ~= "table" or not who.tok then return end -- later identity-bearing provider may seek; never infer a person
    local now, h = gameDay(), math.max(1, tonumber(A.CLEAR.screenH) or 6)
    local sec = tostring(A.FactionName and A.FactionName(fid) or fid) .. " Security"
    c.pend = { want = want, by = "screening", foreign = fid, tok = tostring(who.tok), s = now, due = now + h,
        nm = tostring(who.nm or who.tok), secNm = sec, q = hostQuality(fid) }
    if A.WithCard then A.WithCard(TOKEN, function(m)
        m.pend = type(m.pend) == "table" and m.pend or {}
        m.pend[tostring(who.tok)] = { due = now + h, nm = c.pend.nm, fac = fid }
    end) end
    log("HOST SCREEN " .. c.pend.nm .. " by " .. sec .. " for " .. A.ClearanceName(want) .. ", due " .. tostring(now + h))
end
function A.ClearanceAgentSeek(agent, want)
    if A.ClearanceForeignPolicy() == 0 or not A.WithCard then return end
    local id, fac, nm = tostring(agent.id or ""), tostring(agent.fac or ""), tostring(agent.nm or agent.id or "")
    if id == "" or fac == "player" or not A.ClearanceScreened(fac) then return end
    if A.ClearanceChatBusy(id) then return end
    A.WithCard(id, function(person)
        if A.ClearanceChatBusy(id) then return A._cardSkipWrite end
        A.ClearanceForeignSeek(person, { tok = id, nm = nm }, want, fac)
    end)
end
-- The callback receives a snapshot of the actual personal record, never a second clearance.
function A.ClearanceAgentRead(agent, cb)
    local id, fac = tostring(agent.id or ""), tostring(agent.fac or "")
    if A.ClearanceForeignPolicy() == 0 or not A.ClearanceScreened(fac) or fac == "player" then cb(nil); return end
    if not A.WithCard then cb({ tier = "low", held = 0 }); return end
    if A.ClearanceChatBusy(id) then cb({ defer = true }); return end
    A.WithCard(id, function(person)
        if A.ClearanceChatBusy(id) then cb({ defer = true }); return A._cardSkipWrite end
        local c = person.clr
        if type(c) ~= "table" or not tonumber(c.l) then cb({ tier = "low", held = 0 }); return end
        local want = tonumber(agent.clearWant)
        if want then A.ClearanceForeignSeek(person, { tok = id, nm = agent.nm }, want, fac) end
        if type(c.pend) == "table" and c.pend.foreign == fac then A.ClearanceResolve(person, id, gameDay()) end
        local held = c.st == "granted" and math.max(1, math.min(3, tonumber(c.l) or 1)) or 1
        local caught = type(person.informantCaught) == "table" and person.informantCaught.fac == fac
        cb({ tier = TO_TIER[math.min(held, A.ClearanceRequired(agent.tier))], held = held, caught = caught,
            denied = type(c.denied) == "table" and c.denied.fac == fac and tonumber(c.denied.want) or nil })
    end)
end
-- Alternative policy only: screen an outside agent's rise in collection reach. It is not
-- permission granted to a real officer and must never write a named person's clearance.
function A.ClearanceExternalTier(agent, day)
    local old = A.AiAgentTier and A.AiAgentTier(agent.placed, day) or "med"
    if A.ClearanceForeignPolicy() ~= 2 or old ~= "high" then return old end
    local r = agent.riseReview
    if type(r) ~= "table" then
        r = { s = day, due = day + math.max(1, tonumber(A.CLEAR.screenH) or 6), q = hostQuality(agent.target) }
        agent.riseReview = r
        log("HOST REACH SCREEN " .. tostring(agent.name or agent.id) .. " inside " .. tostring(agent.target) .. ", due " .. tostring(r.due))
    end
    if not r.result and day >= (tonumber(r.due) or math.huge) then
        r.chance = math.floor(15 + 60 * (tonumber(r.q) or 0.5))
        r.roll = A.Roll100 and A.Roll100("screenreach|" .. tostring(agent.id) .. "|" .. tostring(r.s)) or 100
        r.result = r.roll <= r.chance and "caught" or "passed"
        if r.result == "caught" then agent.clearCaught = true; agent.exp = A.SPY_EXPOSED_AT or 8 end
        log("HOST REACH SCREEN " .. tostring(agent.name or agent.id) .. " -> " .. r.result .. " (" .. r.chance .. " vs " .. r.roll .. ")")
    end
    return r.result == "passed" and "high" or "med"
end

-- the commander's own words to his officer: "you are cleared for top secret" / "I grant you a secret clearance". BY THE POST and
-- YOU GRANT: granted on his word; A SECURITY OFFICER SCREENS: his word opens the screening. -> the level, or nil.
-- A quoted, hypothetical, historical or negated grant is conversation, not authority.
-- Keep this in the existing clearance owner; ship orders and model replies use their own contracts.
local function clearanceGrantLevel(text)
    local low = " " .. tostring(text or ""):lower():gsub("%s+", " ") .. " "
    low = low:gsub('"[^"]*"', ' '):gsub("(%W)'[^']*'", "%1 ")
    local wanted
    local actions = { "i grant you ", "i hereby grant you ", "i clear you for ",
                      "you are cleared for ", "you are hereby cleared for " }
    local function word(s, w) return s:find("%f[%a]" .. w .. "%f[%A]") ~= nil end
    for clause, stop in (low .. "."):gmatch("([^%.!?;]+)([%.!?;])") do
        if stop ~= "?" then
            for _, action in ipairs(actions) do
                local first, last = clause:find(action, 1, true)
                if first and (first == 1 or not clause:sub(first - 1, first - 1):match("[%w_]")) then
                    local prefix = clause:sub(1, first - 1):gsub("^%s+", ""):gsub("%s+$", "")
                    local direct = prefix == "" or (#prefix <= 100 and prefix:match("[,:]$"))
                    for _, w in ipairs({ "if", "unless", "whether", "when", "until", "not", "never", "said", "say", "told",
                                         "quote", "explain", "would", "could", "might", "should", "will", "did", "had",
                                         "was", "were", "yesterday", "tomorrow", "previously", "example" }) do
                        if word(prefix, w) then direct = false end
                    end
                    local body = clause:sub(last + 1):gsub("^%s+", ""):gsub("%s+$", "")
                    body = body:gsub("^a%s+", "")
                    local level = body:match("^(top secret)%f[%W]") or body:match("^(secret)%f[%W]")
                    if direct and level then
                        local tail = body:sub(#level + 1):gsub("^%s+", "")
                        local terms = tail == "" or tail:match("^clearance%f[%W]") or tail:match("^access%f[%W]")
                        if action:find("cleared", 1, true) or action == "i clear you for " then
                            terms = terms or tail:match("^information%f[%W]") or tail:match("^material%f[%W]")
                                          or tail:match("^briefings%f[%W]") or tail:match("^operations%f[%W]")
                        end
                        for _, w in ipairs({ "if", "unless", "when", "until", "after", "once", "provided", "subject", "tomorrow", "later" }) do
                            if word(tail, w) then terms = false end
                        end
                        if terms then wanted = math.max(wanted or 0, level == "top secret" and 3 or 2) end
                    end
                end
            end
        end
    end
    return wanted
end

function A.ClearanceFromWords(card, text, fid, who, tier)
    if not A.ClearanceOn() or (A.TuneHydrate and not A._tuneLoaded) or tostring(fid or "") ~= "player" or type(card) ~= "table" then return nil end
    if isPlayerCivilian(fid, who) then return nil end
    local lv = clearanceGrantLevel(text)
    if not lv then return nil end
    local c = A.ClearanceHeld(card, tier, fid, who)   -- his post's own tier: a first-met officer holds what his post gives
    if not c or (c.st == "granted" and tonumber(c.l) >= lv) then return nil end
    if (tonumber(A.CLEAR.mode) or 2) == 2 then
        if type(who) == "table" and who.tok then
            local regrant
            if c.st == "revoked" then
                local ref = A.ClearanceReviewSnapshot and A.ClearanceReviewSnapshot(card, who.tok)
                if card.clearReview ~= nil and (not ref or ref.state ~= "revoked") then return nil end
                regrant = { id = ref and ref.id or "", rev = ref and ref.seq or 0 }
            end
            A.ClearanceSeek(c, who, lv, regrant)
        end
        return nil
    end
    c.l, c.st, c.by, c.d, c.pend = lv, "granted", "the commander", gameDay(), nil
    if A.ClearanceReviewSupersede and type(who) == "table" then A.ClearanceReviewSupersede(card, who.tok) end -- CODEX CL3
    log("SCREEN " .. tostring(type(who) == "table" and who.nm or "?") .. ": GRANTED " .. A.ClearanceName(lv) .. " by the commander's word")
    return lv
end

-- CL5 personnel views read only the record; drawing must never grant, screen or resolve access.
if A.CLEAR.showRecords == nil then A.CLEAR.showRecords = true end
function A.ClearanceRecordsOn() return A.ClearanceOn() and A.CLEAR.showRecords ~= false end
local function clearanceViewCivilian(card, tok)
    if not tok and type(card) == "table" and type(A._corpsUI) == "table" and type(A._corpsUI.cards) == "table" then
        for k, v in pairs(A._corpsUI.cards) do if v == card then tok = k; break end end
    end
    if not tok and card ~= nil and card == A._lastCard and type(A._lastCtx) == "table" then
        if A.RankCivilianForContext and A.RankCivilianForContext(A._lastCtx) then return true end
        if A.ResolveNpcToken then
            local ok, t = pcall(A.ResolveNpcToken, A._lastCtx)
            if ok and t then tok = t end
        end
    end
    return tok ~= nil and A.CorpsOutsideNavy ~= nil and A.CorpsOutsideNavy(tok) == true
end
function A.ClearanceRecordView(card, tok)
    if not A.ClearanceRecordsOn() then return nil end
    if clearanceViewCivilian(card, tok) then return nil end
    if card == nil then return { level = "READING RECORD...", status = "UNKNOWN", short = "READING RECORD...", tone = "dim" } end
    if type(card) ~= "table" then return { level = "RECORD UNAVAILABLE", status = "UNKNOWN", short = "RECORD UNAVAILABLE", tone = "dim" } end
    local c = type(card.clr) == "table" and card.clr or nil
    local level = c and tonumber(c.l)
    if not level or level < 1 or level > 3 or level ~= math.floor(level) then
        return { level = "NOT RECORDED", status = "UNKNOWN", short = "NOT RECORDED", tone = "dim" }
    end
    local status = ({ granted = "GRANTED", suspended = "SUSPENDED", revoked = "REVOKED" })[c.st] or "UNKNOWN"
    local v = { level = A.ClearanceName(level), status = status, tone = status == "GRANTED" and "value" or "warn" }
    v.short = v.level .. (status == "GRANTED" and "" or (" / " .. status))
    local p = type(c.pend) == "table" and c.pend or nil
    local want = p and tonumber(p.want)
    if want and want >= 1 and want <= 3 and want == math.floor(want) then
        v.pending = A.ClearanceName(want) .. ((p.by == "screening") and " screening pending" or ((p.by == "you") and " awaiting your grant" or " request pending"))
        if status == "GRANTED" then v.short = v.level .. " / PENDING" end
    end
    return v
end

-- CL6 fresh distribution from a shared intelligence ledger is not personal memory. The existing post profile
-- already names military/economic/political/logistics duties; a held clearance alone does not supply that need to know.
-- Unknown report scope stays with leadership until it is classified. This never erases what a person already heard.
if A.CLEAR.duties == nil then A.CLEAR.duties = true end
function A.ClearanceDutiesOn() return A.ClearanceOn() and A.CLEAR.duties ~= false end
function A.ClearanceReportFits(report, domain)
    if not A.ClearanceDutiesOn() then return true end
    if type(report) ~= "table" or type(report.dom) ~= "string" or type(domain) ~= "string" then return false end
    local valid = { military = true, economic = true, political = true, logistics = true }
    local duties = {}
    for part in (domain .. ","):gmatch("(.-),") do
        part = part:match("^%s*(.-)%s*$")
        if valid[part] then duties[part] = true end
    end
    for part in (report.dom .. ","):gmatch("(.-),") do
        part = part:match("^%s*(.-)%s*$")
        if duties[part] then return true end
    end
    return false
end

-- the access tier he may use: his held clearance when it stands (a suspended or revoked one leaves BASIC only - no
-- classified access, CAF); OFF = the inferred tier as before
function A.ClearanceTier(card, tier, fid, who, role)
    if isPlayerCivilian(fid, who) then return "low" end
    local postCap = A.RepresentativeClearanceCap(role)
    local c = A.ClearanceHeld(card, tier, fid, who)
    if not c then return postCap and "low" or tier end
    local l = (c.st == "granted") and (tonumber(c.l) or 1) or 1
    return TO_TIER[math.max(1, math.min(postCap or 3, l))]
end

-- the briefing line: his clearance, for whoever holds a classified one (BASIC holders, civilians: no line, as before)
-- a section of the Code HE serves under, as that Code cites it: the Fleet's "CSD s.75", an Argon officer's "Federal Code s.75",
-- a Terran's "Protectorate Service Code art. 75" (aic_law.lua; every realm's Code keeps the Fleet's numbering)
function A.ClearanceCite(fid, sec)
    if A.LawFaction and A.LawCitePrefix then
        local okv, v = pcall(A.LawFaction, fid)
        local okp, pre, sep = pcall(A.LawCitePrefix, okv and v or nil)
        if okp and pre and pre ~= "" then return pre .. " " .. tostring(sep or "s.") .. sec end
    end
    return "s." .. sec
end

function A.ClearanceLine(card, tier, fid, who, role)
    if isPlayerCivilian(fid, who) then return "" end
    local c = A.ClearanceHeld(card, tier, fid, who)
    if not c then return "" end
    local p = type(c.pend) == "table" and c.pend or nil
    if p and p.foreign and A.ClearanceForeignPolicy() == 0 then p = nil end
    local denied = type(c.denied) == "table" and (tonumber(c.denied.want) or 0) > (tonumber(c.l) or 0) and c.denied or nil
    if tonumber(c.l) < 2 and not p and not denied then return "" end
    local fleet = tostring(fid or "") == "player"
    if c.st ~= "granted" then
        return " YOUR SECURITY CLEARANCE: " .. A.ClearanceName(c.l) .. ", " .. tostring(c.st):upper() .. " by "
            .. (fleet and "Fleet Security" or "your service's security") .. " - you have no access to anything marked until it is restored."
    end
    local postCap = A.RepresentativeClearanceCap(role)
    local basis = "held with your post" .. (fleet and ", FSO 6" or "")
    if postCap then
        local duties = postCap == 2 and "political" or "logistics"
        basis = "recorded grade, with " .. duties .. " duties and a post briefing limit of " .. A.ClearanceName(postCap)
    end
    local line = " YOUR SECURITY CLEARANCE: " .. A.ClearanceName(c.l) .. " (" .. basis .. "). What you hold"
        .. " is marked with its classification; you share it only with someone who needs it for his duty" .. (fleet and " (FSO 2)" or "")
        .. " - disclosing it without authority is an offence (" .. A.ClearanceCite(fid, "75") .. ")."
    if p then
        if p.by == "screening" then
            line = line .. " " .. (fleet and "Fleet Security is" or "Your service is") .. " screening you for " .. A.ClearanceName(p.want)
                .. ". Until it is granted you still hold only " .. A.ClearanceName(c.l) .. "."
        elseif p.by == "you" then
            line = line .. " Your higher " .. A.ClearanceName(p.want) .. " clearance is awaiting the commander's grant; it has not been granted."
        end
    elseif denied then
        line = line .. " Your request for " .. A.ClearanceName(denied.want) .. " was refused"
            .. ((tostring(denied.why or "") ~= "") and (": " .. tostring(denied.why)) or "") .. ". You keep " .. A.ClearanceName(c.l) .. "."
    end
    if type(card.informantCaught) == "table" and card.informantCaught.fac == fid then
        line = line .. " Your service discovered your covert contact. Your old covert reporting channel is no longer safe."
    end
    return line
end

-- what a bystander SEES of a located fleet secret: how many, whose, where - never where it is going or why
function A.SightOf(e)
    local tt = tostring(e.tt or "")
    local n = tt:match("(%d+) warships") or tt:match("with (%d+) ships?")
    local who = tostring(e.af or e.org or e.a or "")
    who = (who == "player") and "the commander's" or ((A.FactionName and A.FactionName(who)) or who)
    local kind = tt:find("warship", 1, true) and "warships" or "ships"
    return "you saw this yourself: " .. (n and (n .. " ") or "") .. who .. " " .. kind .. " in " .. tostring(e.loc or "this sector")
end
function A.SightOn() return A.CLEAR.sight ~= false end

log("aic_clearance.lua loaded")
