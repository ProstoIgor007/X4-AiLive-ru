-- aic_ci.lua - #874 COUNTER-INTELLIGENCE: PERSONS OF INTEREST (Ken 2026-10-26: "if an officer was engaged in espionage by an NPC,
-- that NPC should become a state interest for counter intelligence, they need to be recorded as a special interest for our
-- intelligence agencies to pursue").
--
-- What the state knows, it records: an approach an officer REPORTED (aic_knowledge.lua KnowAgentWork, duty >= 5) makes that agent
-- a person of interest - whose agent, which officers it worked on, what it went after (summarised), how often. An approach the
-- officer kept to himself is not on file (nobody told the state). Exposure closes the file as caught; a recall (the two powers
-- are no longer at odds) as withdrawn.
--
-- #874b (Ken: "tie it to a named intelligence officer from the corps"). PURSUE asks who takes the case: an officer of the corps,
-- one case each, never one the agent worked on. How good a case officer he is comes from four facts (#874d): the engine's best
-- relevant skill, his suspicious nature and his duty (his record), and his seniority (rank). Once an hour the case runs his
-- CATCH contest against the agent (#882 slice A: his quality is his eye, the agent's guile his defence - aic_spycraft.lua's
-- SpyCatch, in aic_aiespionage.lua's tick); a catch adds exposure, and the capture notice names him. An officer the other side has already
-- turned SABOTAGES the case - he warns the agent off instead - and nobody knows until he is exposed himself, when the notice says
-- what he was sitting on. Files for approaches reported before #874 are opened once per load from the officers' own records.
-- The register lives on the AI-agents card (aic_ai_agents.poi), keyed by the agent's id.

local A = rawget(_G, "AI_Influence") or {}
AI_Influence = A

local function log(m) if DebugError then DebugError("[AICHAT][CI] " .. tostring(m)) end end
-- #85 (GH #85): a realm's NAME as the player reads it, never its raw id; a stored name that is the id itself is no name
-- (aic_uix FacDisplay; the same rule here for a harness that loads this file alone)
local function facName(nm, fac, dflt)
    if A.FacDisplay then return A.FacDisplay(nm, fac, dflt) end
    nm, fac = tostring(nm or ""), tostring(fac or "")
    if nm ~= "" and nm ~= fac then return nm end
    return (fac ~= "" and ((A.FactionName and A.FactionName(fac)) or fac)) or dflt or ""
end

A.CI_PURSUE_RISK = 12            -- a case opened before #874b (no named officer) keeps its old flat rate
A.CI_RISK_MIN, A.CI_RISK_MAX = 4, 18   -- a green case officer adds 4 a tick, a sharp one 18 (the risk is capped at 85 there)
A.CI_SABOTAGE = -6               -- a turned case officer warns the agent off: it gets harder to catch, not easier
local KEEP_WHO, KEEP_AFTER = 4, 3

local function officerName(token)
    for _, o in ipairs(A._corpsOfficers or {}) do if o.token == token then return tostring(o.name) end end
    return nil
end
-- pure: who the agent worked on, for the page - names resolved NOW (the roster may not have been read when the file was written;
-- live: "approached one of your officers, Ho t'Plt"), anyone not on the corps roster counted, not invented
function A.CiWho(p, officers)
    local names, other = {}, 0
    local by = {}
    for _, o in ipairs(officers or {}) do by[o.token] = tostring(o.name) end
    for _, tk in ipairs(type(p) == "table" and p.tks or {}) do
        if by[tk] then names[#names + 1] = by[tk] else other = other + 1 end
    end
    local legacyOther = 0
    for _, n in ipairs(type(p) == "table" and p.who or {}) do   -- files written before #874b kept names only
        local dup = false
        for _, m in ipairs(names) do if m == n then dup = true end end
        if n == "one of your officers" then legacyOther = 1 elseif not dup then names[#names + 1] = n end
    end
    if #(type(p) == "table" and p.tks or {}) == 0 then other = math.max(other, legacyOther) end
    local s = table.concat(names, ", ")
    if other > 0 then s = s .. ((s ~= "") and " and " or "") .. ((other == 1) and "an officer outside the corps" or (other .. " officers outside the corps")) end
    return s
end

local function addOnce(list, v, keep)
    for _, x in ipairs(list) do if x == v then return end end
    list[#list + 1] = v
    while #list > keep do table.remove(list, 1) end
end

-- pure: note one REPORTED approach on the register (card = the AI-agents card)
function A.CiNoteApproachOn(card, agent, officerTok, secretText, day, oname)
    if type(card) ~= "table" or type(agent) ~= "table" or not agent.id then return nil end
    card.poi = type(card.poi) == "table" and card.poi or {}
    local p = card.poi[agent.id]
    if not p then
        p = { o = agent.owner, on = oname or agent.owner, d0 = day, n = 0, who = {}, after = {}, st = "at large" }
        card.poi[agent.id] = p
        -- #883 bounded: past 40 files the oldest CLOSED one goes (caught / withdrawn), never an open case
        local ids = {}
        for id, x in pairs(card.poi) do ids[#ids + 1] = { id = id, d = tonumber(x.d or x.d0) or 0, open = (x.st == "at large" or x.st == "pursued") } end
        if #ids > 40 then
            table.sort(ids, function(a, b) if a.open ~= b.open then return not a.open end return a.d < b.d end)
            for k = 1, #ids - 40 do if not ids[k].open then card.poi[ids[k].id] = nil end end
        end
        log("new person of interest: " .. tostring(oname or agent.owner) .. " agent (" .. tostring(agent.id) .. ")")
    end
    -- #882 slice A: the person on file - his name and cover (the paper trail); whom he works for only once established (p.att)
    if agent.name then p.nm = tostring(agent.name) end
    if agent.cover then p.cover = tostring(agent.cover) end
    p.n = (tonumber(p.n) or 0) + 1
    p.d = math.max(tonumber(p.d) or 0, tonumber(day) or 0)
    p.tks = type(p.tks) == "table" and p.tks or {}
    if officerTok then addOnce(p.tks, tostring(officerTok), KEEP_WHO) end
    local nm = officerName(officerTok)
    if nm then addOnce(p.who, nm, KEEP_WHO) end
    local what = A.KnowSummary and A.KnowSummary(secretText) or tostring(secretText or ""):sub(1, 80)
    what = tostring(what):gsub(": phase %d+ under way$", ""):gsub(": complete$", "")
    addOnce(p.after, what, KEEP_AFTER)
    return p
end

-- live: the same, through the card
function A.CiNoteApproach(agent, officerTok, secretText, day, oname)
    if not A.WithCard then return end
    A.WithCard("aic_ai_agents", function(c)
        A.CiNoteApproachOn(c, agent, officerTok, secretText, day, oname)
        A._ciPoi = c.poi
    end)
end

-- ---------------------------------------------------------------- the case officer
-- pure: how good a case officer is (0..1). #874d live: a raw fleet's officers have management 0-1/15 and overall 0-8/100, so the
-- engine's skills alone called all forty "green" and the choice meant nothing. Now four facts, each from the game or his record:
--   35% the engine's best relevant skill (management, morale, or overall), 30% a suspicious nature (a spy hunter's instinct),
--   15% duty, 20% seniority (rank). Traits not read yet count as middling (5 of 10).
function A.CiQuality(o, suspicion, duty, rankIdx)
    local sk = type(o) == "table" and type(o.skills) == "table" and o.skills or {}
    local function c15(v) return math.max(0, math.min(15, tonumber(v) or 0)) / 15 end
    local s = math.max(c15(sk.management), c15(sk.morale), math.max(0, math.min(100, tonumber(sk.combined) or 0)) / 100)
    local su = math.max(0, math.min(10, tonumber(suspicion) or 5)) / 10
    local du = math.max(0, math.min(10, tonumber(duty) or 5)) / 10
    local rk = (math.max(1, math.min(7, tonumber(rankIdx) or 1)) - 1) / 6
    return math.max(0, math.min(1, 0.35 * s + 0.30 * su + 0.15 * du + 0.20 * rk))
end
-- calibrated on the live roster (2026-10-26): a senior or suspicious officer with no trained skill is capable, a
-- lieutenant with nothing standing out is green, and sharp needs real skill on top
function A.CiQualityWord(q)
    q = tonumber(q) or 0
    return (q >= 0.55 and "sharp") or (q >= 0.33 and "capable") or "green"
end
-- pure: what stands out about him as an investigator, for the picker ("suspicious by nature, senior")
function A.CiQualityWhy(o, suspicion, duty, rankIdx)
    local sk = type(o) == "table" and type(o.skills) == "table" and o.skills or {}
    local out = {}
    local su, du = tonumber(suspicion), tonumber(duty)
    if su and su >= 7 then out[#out + 1] = "suspicious by nature" elseif su and su <= 3 then out[#out + 1] = "trusting by nature" end
    if (tonumber(rankIdx) or 1) >= 3 then out[#out + 1] = "senior" end
    if (tonumber(sk.management) or 0) >= 8 or (tonumber(sk.morale) or 0) >= 8 then out[#out + 1] = "trained" end
    if du and du >= 8 then out[#out + 1] = "diligent" elseif du and du <= 2 then out[#out + 1] = "careless" end
    return table.concat(out, ", ")
end
local function rankIdx(o, registry)
    local rk = A.CorpsRankOf and A.CorpsRankOf(o, registry)
    for i, k in ipairs(A.CORPS_RANKS or {}) do if k == rk then return i end end
    return 1
end
-- pure: what a case adds to the agent's risk each tick
function A.CiCaseRisk(q)
    return math.floor(A.CI_RISK_MIN + (A.CI_RISK_MAX - A.CI_RISK_MIN) * math.max(0, math.min(1, tonumber(q) or 0)) + 0.5)
end

local function titled(o, registry)
    local rk = A.CorpsRankOf and A.CorpsRankOf(o, registry)
    local t = rk and A.CorpsTitle and A.CorpsTitle(rk)
    return (t and (t .. " ") or "") .. tostring(o.name)
end

-- pure: who may take the case on this file - corps officers not already running one, and never one this agent worked on
-- (he is a witness, not an investigator); best case officer first
function A.CiCandidates(poi, id, officers, registry, traits, breaches)
    local p = type(poi) == "table" and poi[id]
    if not p then return {} end
    breaches = breaches or A._ciBreach or {}
    local owner = tostring(p.o or tostring(id):match("^([^>]+)>") or "")
    local busy, witness = {}, {}
    for _, q in pairs(poi) do
        if q.st == "pursued" and type(q.case) == "table" and q.case.tk then busy[q.case.tk] = true end
    end
    for _, w in ipairs(p.who or {}) do witness[w] = true end
    for _, tk in ipairs(p.tks or {}) do witness[tk] = true end
    local out = {}
    for _, o in ipairs(officers or {}) do
        -- a man KNOWN to have given secrets to this service is compromised: he never runs a case against it (Ken 2026-10-27: the
        -- acting commodore the Buccaneers had turned was running the case on their next agent)
        local br = breaches[o.token]
        local compromised = type(br) == "table" and br.known and br.owner == owner
        if o.token and not busy[o.token] and not witness[tostring(o.name)] and not witness[o.token] and not compromised then
            if not (A.CorpsOutsideNavy and A.CorpsOutsideNavy(o)) then
                local tr = type(traits) == "table" and traits[o.token] or {}
                local ri = rankIdx(o, registry)
                local q = A.CiQuality(o, tr.su, tr.du, ri)
                out[#out + 1] = { token = o.token, name = tostring(o.name), title = titled(o, registry), q = q, word = A.CiQualityWord(q),
                                  why = A.CiQualityWhy(o, tr.su, tr.du, ri), ri = ri }
            end
        end
    end
    table.sort(out, function(a, b) if a.q ~= b.q then return a.q > b.q end return a.name < b.name end)
    return out
end

-- pure: how much pursuit adds to this agent's risk this tick (the pre-#882 flat model: the tick now runs SpyCatch instead; kept
-- for the case sheet's rate and its gate)
function A.CiRiskBonus(card, agent)
    local p = type(card) == "table" and type(card.poi) == "table" and agent and card.poi[agent.id]
    if not (p and p.st == "pursued") then return 0 end
    if type(p.case) ~= "table" then return A.CI_PURSUE_RISK end
    if p.case.sab then return A.CI_SABOTAGE end
    return A.CiCaseRisk(p.case.q)
end

-- CODEX DEC80: identities survive save/load and an A -> released -> A reassignment.
-- Validate the whole register before migrating legacy cases; an unread/broken
-- counter must never be reset into a generation an old control could still name.
local ASSIGN_MAX = 1000000000
local function assignment(v)
    return type(v) == "number" and v == v and v >= 1 and v <= ASSIGN_MAX and v % 1 == 0
end
local function ciToken(v) return type(v) == "string" and #v <= 64 and v:match("^npcm?%d+$") ~= nil end
local function actionId(v) return type(v) == "string" and #v > 0 and #v <= 200 and v:match("^[%w_:%-]+$") ~= nil end
local function ciDay(v) return type(v) == "number" and v == v and v >= 0 and v < math.huge end
local function identityPlan(card, extra)
    if type(card) ~= "table" or (card.poi ~= nil and type(card.poi) ~= "table") then return nil, "case records need confirmation" end
    local seq = card.ciAssignmentSeq
    if seq ~= nil and not (seq == 0 or assignment(seq)) then return nil, "case records need review before another assignment" end
    local seen, legacy, highest = {}, {}, 0
    local function note(v, tk)
        if not assignment(v) or not ciToken(tk) then return false end
        local was = seen[v]
        if was then return false end
        seen[v], highest = true, math.max(highest, v)
        return true
    end
    for id, p in pairs(card.poi or {}) do
        if type(id) ~= "string" or type(p) ~= "table" then return nil, "case records need confirmation" end
        if p.case ~= nil then
            if type(p.case) ~= "table" then return nil, "case assignment needs confirmation" end
            if p.case.assign ~= nil then
                if not note(p.case.assign, p.case.tk) then return nil, "case assignments need confirmation" end
            elseif p.st == "pursued" and p.case.tk ~= nil then
                if not ciToken(p.case.tk) then return nil, "case officer needs confirmation" end
                legacy[#legacy + 1] = id
            end -- Pre-named-officer flat pursuits remain unchanged and cannot be released by an officer control.
        end
        local last = p.caseReleased
        if last ~= nil and (type(last) ~= "table" or not actionId(last.action) or not ciDay(last.d)
            or not note(last.assign, last.tk)) then return nil, "case release record needs confirmation" end
    end
    if (seq == nil and highest > 0) or (seq ~= nil and seq < highest) then return nil, "case records need review before another assignment" end
    seq = seq or 0
    if seq + #legacy + (extra or 0) > ASSIGN_MAX then return nil, "case records need review before another assignment" end
    table.sort(legacy)
    return { seq = seq, legacy = legacy }
end
local function applyIdentities(card, plan)
    for _, id in ipairs(plan.legacy) do
        plan.seq = plan.seq + 1
        card.poi[id].case.assign = plan.seq
    end
    if #plan.legacy > 0 then card.ciAssignmentSeq = plan.seq end
end
function A.CiAssignmentIdsOn(card)
    local plan, why = identityPlan(card, 0)
    if not plan then return nil, why end
    applyIdentities(card, plan)
    return #plan.legacy
end
local function releaseReceipt(action, assign, tk, day)
    return "[ci release] " .. action .. "; assignment " .. string.format("%.0f", assign)
        .. "; officer " .. tk .. "; recorded " .. string.format("%.17g", day)
end
-- The normal card checksum covers facts, not the custom case fields. A matching
-- receipt and custom operation are both required; never expose the private key
-- (which can encode an unestablished employer) in this receipt or a public handle.
function A.CiReleaseRecordedOn(card, id, tk, assign, action)
    if not (type(card) == "table" and type(card.poi) == "table" and ciToken(tk)
        and assignment(assign) and actionId(action)) then return false end
    if not identityPlan(card, 0) then return false end
    local p = card.poi[id]
    local last = type(p) == "table" and p.caseReleased
    if type(last) ~= "table" or last.action ~= action or last.tk ~= tk or last.assign ~= assign or not ciDay(last.d) then return false end
    local text = releaseReceipt(action, assign, tk, last.d)
    for _, f in ipairs(type(card.facts) == "table" and card.facts or {}) do
        if type(f) == "table" and f.t == text and f.p == "game_observed" and f.c == "ci_control" then return true end
    end
    return false
end
local function ciCopy(v, seen)
    if type(v) ~= "table" then return v end
    seen = seen or {}; if seen[v] then return seen[v] end
    local t = {}; seen[v] = t
    for k, x in pairs(v) do t[k] = ciCopy(x, seen) end
    return t
end
function A.CiReleaseOn(card, id, tk, assign, action, day)
    if not (type(card) == "table" and type(card.poi) == "table" and type(id) == "string"
        and ciToken(tk) and assignment(assign) and actionId(action) and ciDay(day)) then return false, "invalid case release" end
    local p = card.poi[id]
    if type(p) ~= "table" then return false, "no such file" end
    local plan, why = identityPlan(card, 0)
    if not plan then return false, why end
    -- A retry of a confirmed operation cannot act on a replacement assignment.
    if A.CiReleaseRecordedOn(card, id, tk, assign, action) then return true, "release already recorded" end
    local old = p.caseReleased
    if type(old) == "table" and old.action == action then return false, "release identity does not match" end
    local held = p.case
    if p.st ~= "pursued" or type(held) ~= "table" or held.tk ~= tk or held.assign ~= assign then
        return false, "the case assignment changed; review it again"
    end
    -- Do not let an operation id stand for two different releases.
    for _, q in pairs(card.poi) do
        if type(q.caseReleased) == "table" and q.caseReleased.action == action then return false, "release identity is already used" end
    end
    local prefix = "[ci release] " .. action .. "; assignment "
    for _, f in ipairs(type(card.facts) == "table" and card.facts or {}) do
        if type(f) == "table" and type(f.t) == "string" and f.t:sub(1, #prefix) == prefix then
            return false, "release identity is already used"
        end
    end
    if not A.AddCardFact then return false, "the case receipt cannot be recorded" end
    local work = ciCopy(card)
    local ok, wrote = pcall(A.AddCardFact, work, releaseReceipt(action, assign, tk, day), "game_observed", 17, "ci_control")
    work.poi[id].caseReleased = { action = action, assign = assign, tk = tk, d = day }
    work.poi[id].case, work.poi[id].st, work.poi[id].dp = nil, "at large", nil
    if not ok or wrote ~= true or not A.CiReleaseRecordedOn(work, id, tk, assign, action) then
        return false, "the case receipt cannot be recorded"
    end
    -- These are the only AddCardFact-owned fields copied back. No store acceptance
    -- or completion is implied here: the controller still needs sealed read-back.
    card.facts, card.imp = work.facts, work.imp
    p.caseReleased, p.case, p.st, p.dp = work.poi[id].caseReleased, nil, "at large", nil
    return true, "release recorded; awaiting storage confirmation"
end

-- pure: start a pursuit with a named case officer (off = { token, title, q, sab }); returns ok, why
function A.CiPursueOn(card, id, day, off)
    if type(card) ~= "table" or type(card.poi) ~= "table" or not card.poi[id] then return false, "no such file" end
    local p = card.poi[id]
    if p.st ~= "at large" then return false, "not at large (" .. tostring(p.st) .. ")" end
    if type(off) ~= "table" or not off.token then return false, "nobody named to take the case" end
    for _, q in pairs(card.poi) do
        if q.st == "pursued" and type(q.case) == "table" and q.case.tk == off.token then return false, "already running a case" end
    end
    for _, w in ipairs(p.who or {}) do
        if w == off.name then return false, "the agent worked on him" end
    end
    for _, tk in ipairs(p.tks or {}) do
        if tk == off.token then return false, "the agent worked on him" end
    end
    local plan, why = identityPlan(card, 1)
    if not plan then return false, why end
    if not ciToken(off.token) then return false, "case officer needs confirmation" end
    if A.CorpsOutsideNavy and A.CorpsOutsideNavy(off.token) then return false, "civilian crew do not run security cases" end
    applyIdentities(card, plan)
    card.ciAssignmentSeq = plan.seq + 1
    p.st, p.dp = "pursued", day
    p.case = { tk = off.token, nm = off.title or off.name, q = tonumber(off.q) or 0, sab = off.sab and true or nil, d = day,
        assign = card.ciAssignmentSeq }
    return true, "pursued"
end

-- live: the case officer's record is read first - his suspicious nature sharpens the case, and if the other side has already
-- turned him (a breach nobody knows about) he takes it to bury it
function A.CiPursue(id, cand, after)
    if not (A.WithCard and type(cand) == "table" and cand.token) then return end
    if A.CorpsOutsideNavy and A.CorpsOutsideNavy(cand.token) then
        if after then pcall(after, false, "civilian crew do not run security cases") end
        return
    end
    local day = (A.GameDay and A.GameDay()) or 0
    local function assign(su, du, sab)
        local off = { token = cand.token, name = cand.name, title = cand.title, sab = sab }
        local o = nil
        for _, x in ipairs(A._corpsOfficers or {}) do if x.token == cand.token then o = x end end
        off.q = o and A.CiQuality(o, su, du, cand.ri or rankIdx(o, A._rankRegistry)) or (tonumber(cand.q) or 0)
        A.WithCard("aic_ai_agents", function(c)
            local ok, why = A.CiPursueOn(c, id, day, off)
            log("PURSUE " .. tostring(id) .. " by " .. tostring(off.title) .. ": " .. (ok and ("case taken, " .. A.CiQualityWord(off.q)
                .. " (an hourly catch contest, his eye " .. string.format("%.2f", tonumber(off.q) or 0) .. ")" .. (sab and " - HE IS TURNED: he will bury it" or ""))
                or ("refused - " .. tostring(why))))
            A._ciPoi = c.poi
            if after then pcall(after, ok, why) end
        end)
    end
    if A.LoadCard then
        A.LoadCard(cand.token, function(c)
            local d = type(c) == "table" and type(c.dnd) == "table" and c.dnd or {}
            local b = type(c) == "table" and c.breach
            A._ciTraits = A._ciTraits or {}
            A._ciTraits[cand.token] = { su = tonumber(d.suspicion), du = tonumber(d.duty) }
            -- he buries the case only if THIS service turned him (a man turned by the Terrans has no reason to protect a Buccaneer)
            local owner = tostring(id):match("^([^>]+)>") or ""
            assign(tonumber(d.suspicion), tonumber(d.duty), type(b) == "table" and not b.known and tostring(b.owner or owner) == owner)
        end)
    else
        assign(nil, nil, false)
    end
end

-- live, once per session: read every corps officer's record for the traits the picker weighs (one card at a time through the
-- FIFO; the page redraws when they are in)
function A.CiLoadTraits(after)
    if A._ciTraitsLoading or not A.LoadCard then return end
    local officers = A._corpsOfficers or {}
    if A.CorpsNavyOnly then officers = A.CorpsNavyOnly(officers) end
    if #officers == 0 then return end
    A._ciTraitsLoading = true
    A._ciTraits = A._ciTraits or {}
    local pending = #officers
    for _, o in ipairs(officers) do
        A.LoadCard(o.token, function(c)
            if A.ClearanceReviewRecover then A.ClearanceReviewRecover(o.token, c) end -- CODEX CL3: reuse this actual-card hydration.
            local d = type(c) == "table" and type(c.dnd) == "table" and c.dnd or nil
            if d then A._ciTraits[o.token] = { su = tonumber(d.suspicion), du = tonumber(d.duty) } end
            -- the BREACH INDEX: who gave what to which service (hidden or known) - the picker keeps a compromised man off that
            -- service's cases, and an exposure of any of its agents brings the hidden ones out (KnowAgentExposed)
            local b = type(c) == "table" and c.breach or nil
            if type(b) == "table" and b.owner then
                A._ciBreach = A._ciBreach or {}
                A._ciBreach[o.token] = { owner = tostring(b.owner), oname = b.oname, known = b.known and true or false, d = tonumber(b.d), t = tostring(b.t or ""):sub(1, 120) }
            end
            pending = pending - 1
            if pending == 0 then log("traits read for " .. #officers .. " officer(s)"); if after then pcall(after) end end
        end)
    end
end

-- pure: an exposure closes the file; returns the line the notice adds when it was our case that ran the agent down
function A.CiNoteExposed(card, x, day)
    local p = type(card) == "table" and type(card.poi) == "table" and x and x.id and card.poi[x.id]
    if not p then return "" end
    local was = p.st
    p.st, p.dc = "caught", day
    log("person of interest caught: " .. tostring(p.on) .. " agent (" .. tostring(x.id) .. ")" .. (was == "pursued" and " - our case" or ""))
    if was ~= "pursued" then return "" end
    if type(p.case) == "table" and p.case.sab then   -- caught in spite of its own case officer
        return " " .. tostring(p.case.nm) .. " had been running your case on it - and burying it."
    end
    if type(p.case) == "table" and p.case.nm then return " " .. tostring(p.case.nm) .. " ran down the agent you had them pursue." end
    return " Your counter-intelligence ran down the agent you had them pursue."
end

-- pure: an officer the other side had turned was just exposed - any case he was running was going nowhere on purpose. The case
-- goes back on the board (at large, no officer); returns the line the notice adds
function A.CiCaseOfficerExposed(card, turnedTok, exceptId)
    if type(card) ~= "table" or type(card.poi) ~= "table" or not turnedTok then return "" end
    local lines = {}
    for id, p in pairs(card.poi) do   -- the exposed agent's own file is CiNoteExposed's to close
        if id ~= exceptId and p.st == "pursued" and type(p.case) == "table" and p.case.tk == turnedTok then
            lines[#lines + 1] = p.nm and (tostring(p.nm) .. (p.att and (", the " .. facName(p.on, p.o, "foreign") .. " agent") or ""))
                or ("the " .. facName(p.on, p.o, "foreign") .. " agent")   -- a file from before #882 (named the employer then)
            p.st, p.case, p.burned = "at large", nil, true
        end
    end
    if #lines == 0 then return "" end
    log("a turned case officer exposed: " .. #lines .. " case(s) back on the board")
    return " He was also running your case on " .. table.concat(lines, " and ") .. " - it was going nowhere for a reason. The file is open again."
end

-- pure: a recalled agent leaves the board
function A.CiNoteWithdrawn(card, agent)
    local p = type(card) == "table" and type(card.poi) == "table" and agent and card.poi[agent.id]
    if p and p.st ~= "caught" then p.st = "withdrawn" end
end

-- ---------------------------------------------------------------- files from before #874
-- pure: the reported approaches in one officer's record that match an agent still working the player, as
-- { { a = agent, what = text, d = day } }. An officer of low duty kept it to himself, so nobody told the state.
local APPROACH = "^%[approached%] A (.-) agent tried to draw me out about: (.-)%. I gave them nothing%.$"
function A.CiBackfillScan(card, byName)
    local out = {}
    if type(card) ~= "table" or type(card.facts) ~= "table" then return out end
    local duty = tonumber(type(card.dnd) == "table" and card.dnd.duty) or 5
    if duty < 5 then return out end
    for _, f in ipairs(card.facts) do
        local on, what = tostring(type(f) == "table" and f.t or f):match(APPROACH)
        if on and byName[on] then out[#out + 1] = { a = byName[on], what = what, d = type(f) == "table" and tonumber(f.d) or nil, on = on } end
    end
    return out
end

-- live, once per load: open files for reported approaches the register does not hold yet
function A.CiBackfill(after)
    if A._ciBackfilled or not (A.LoadCard and A.WithCard) then return end
    A._ciBackfilled = true
    local officers = A._corpsOfficers or {}
    if #officers == 0 then A._ciBackfilled = false return end   -- the roster is not read yet: try again on the next draw
    if A.CorpsNavyOnly then officers = A.CorpsNavyOnly(officers) end
    if #officers == 0 then return end
    A.LoadCard("aic_ai_agents", function(card)
        local byName, any = {}, false
        local poi = type(card) == "table" and type(card.poi) == "table" and card.poi or {}
        for _, a in ipairs(type(card) == "table" and type(card.agents) == "table" and card.agents or {}) do
            if a.target == "player" and a.reported and not poi[a.id] then
                byName[tostring(A.FactionName and A.FactionName(a.owner) or a.owner)] = a
                any = true
            end
        end
        if not any then log("backfill: no reported approach missing a file") return end
        local found, pending = {}, #officers
        A._ciTraits = A._ciTraits or {}
        for _, o in ipairs(officers) do
            A.LoadCard(o.token, function(c)
                if type(c) == "table" and type(c.dnd) == "table" then A._ciTraits[o.token] = { su = tonumber(c.dnd.suspicion), du = tonumber(c.dnd.duty) } end
                for _, x in ipairs(A.CiBackfillScan(c, byName)) do x.tk = o.token; found[#found + 1] = x end
                pending = pending - 1
                if pending > 0 then return end
                if #found == 0 then log("backfill: no officer record names a reported approach") return end
                A.WithCard("aic_ai_agents", function(c2)
                    for _, x in ipairs(found) do
                        A.CiNoteApproachOn(c2, x.a, x.tk, x.what, x.d or tonumber(x.a.placed) or 0, x.on)
                    end
                    A._ciPoi = c2.poi
                    log("backfill: " .. #found .. " reported approach(es) put on file")
                    if after then pcall(after) end
                end)
            end)
        end
    end)
end

-- ---------------------------------------------------------------- the INTEL tab's section
-- (aic_hub.lua tabIntel calls it with the hub's kit); returns the y below it
function A.CiDraw(frame, x, y, w, kit)
    local poi = A._ciPoi
    if poi == nil and A.LoadCard and not A._ciAsked then   -- first open after a load: read the card once, then redraw
        A._ciAsked = true
        A.LoadCard("aic_ai_agents", function(card) A._ciPoi = type(card) == "table" and card.poi or {}; if kit.refresh then kit.refresh() end end)
    end
    if not A._ciBackfilled then pcall(A.CiBackfill, function() if kit.refresh then kit.refresh() end end) end
    local list = {}
    for id, p in pairs(type(poi) == "table" and poi or {}) do list[#list + 1] = { id = id, p = p } end
    if #list == 0 then return y end
    table.sort(list, function(a, b)
        local ra = (a.p.st == "pursued" and 0) or (a.p.st == "at large" and 1) or 2
        local rb = (b.p.st == "pursued" and 0) or (b.p.st == "at large" and 1) or 2
        if ra ~= rb then return ra < rb end
        return (tonumber(a.p.d) or 0) > (tonumber(b.p.d) or 0)
    end)
    y = kit.sectionHeader(frame, x, y, w, "persons of interest")
    local T = kit.TOK
    local t = frame:addTable(4, { tabOrder = kit.nextTab(), x = x, y = y, width = w, backgroundID = "solid", backgroundColor = T.panel })
    t:setColWidthPercent(1, 20)
    t:setColWidthPercent(2, 48)
    t:setColWidthPercent(3, 18)
    local now = (A.GameDay and A.GameDay()) or 0
    local function redraw() if kit.refresh then kit.refresh() end end
    local shown = 0
    for _, e in ipairs(list) do
        local p, id = e.p, e.id
        local r = t:addRow(true, {})
        -- #882 slice A: the person by name; whom he works for once counter-intelligence has established it
        local label = p.nm and (tostring(p.nm) .. (p.att and (" (" .. facName(p.on, p.o, "?") .. ")") or " (employer unknown)"))
            or (facName(p.on, p.o, "?") .. " agent")
        r[1]:createText(kit.ascii(label), { color = (p.st == "caught" or p.st == "withdrawn") and T.dim or T.bad })
        local times = (tonumber(p.n) or 1) > 1 and (" (" .. p.n .. " times)") or ""
        r[2]:createText(kit.ascii("approached " .. A.CiWho(p, A._corpsOfficers) .. times .. "; went after " .. table.concat(p.after or {}, "; ")),
            { color = T.value, wordwrap = true })
        local cb = type(p.case) == "table" and (A._ciBreach or {})[tostring(p.case.tk)] or nil
        local comp = type(cb) == "table" and cb.known and cb.owner == tostring(p.o or tostring(id):match("^([^>]+)>") or "")
        local st = (p.st == "pursued" and ("Pursued by " .. tostring(type(p.case) == "table" and p.case.nm or "counter-intelligence")
            .. (comp and (" - COMPROMISED: he gave secrets to the " .. facName(cb.oname, cb.owner, "same service") .. "; give the case to another") or "")))
            or (p.st == "caught" and ("Caught " .. math.max(0, now - (tonumber(p.dc) or now)) .. " h ago"))
            or (p.st == "withdrawn" and "Withdrawn") or (p.burned and "At large - case was buried") or "At large"
        r[3]:createText(kit.ascii(st), { color = (p.st == "pursued" and T.npc) or (p.st == "caught" and T.good) or (p.st == "at large" and T.bad) or T.dim, wordwrap = true })
        if p.st == "at large" and A._ciPick ~= id then
            r[4]:createButton({ active = true, bgColor = T.btn }):setText("PURSUE", { halign = "center" })
            r[4].handlers.onClick = function() A._ciPick = id; redraw() end
        elseif p.st == "at large" then
            r[4]:createButton({ active = true, bgColor = T.btn }):setText("CANCEL", { halign = "center" })
            r[4].handlers.onClick = function() A._ciPick = nil; redraw() end
        else
            r[4]:createText("", {})
        end
        shown = shown + 1
        -- who takes the case: the corps, best case officer first
        if A._ciPick == id and p.st == "at large" then
            local cands = A.CiCandidates(poi, id, A._corpsOfficers, A._rankRegistry, A._ciTraits)
            local hr = t:addRow(false, {})
            hr[1]:createText("", {})
            local waiting = A._corpsOfficers == nil   -- the roster has not arrived this session (aic_corps asks for it)
            hr[2]:createText((#cands > 0 and "Who takes the case?") or (waiting and "Reading the corps roster - a moment.")
                or "Nobody in the corps is free to take it.", { color = T.dim })
            A._ciRefresh = kit.refresh   -- the roster's arrival redraws the picker (handler below)
            if not waiting and not A._ciTraitsLoading then pcall(A.CiLoadTraits, kit.refresh) end
            hr[3]:createText("", {})
            hr[4]:createText("", {})
            for i = 1, math.min(6, #cands) do
                local c = cands[i]
                local cr = t:addRow(true, {})
                cr[1]:createText("", {})
                cr[2]:createText(kit.ascii(c.title .. " - a " .. c.word .. " investigator" .. ((c.why ~= "") and (" (" .. c.why .. ")") or "")),
                    { color = T.value })
                cr[3]:createText("", {})
                cr[4]:createButton({ active = true, bgColor = T.btn }):setText("ASSIGN", { halign = "center" })
                cr[4].handlers.onClick = function()
                    A._ciPick = nil
                    A.CiPursue(id, c, function() redraw() end)
                end
            end
        end
        if shown >= 8 then break end
    end
    -- the table's real height (a wrapped row is taller), as the FLEET tab measures it; an estimate only if the engine cannot say
    local okH, fh = pcall(function() return t:getFullHeight() end)
    local used = (okH and tonumber(fh)) or (Helper.scaleY(28) * (shown + 1))
    return y + used + Helper.scaleY(12)
end

-- the corps roster arriving while the case picker waits for it redraws the page
if RegisterEvent then
    RegisterEvent("AIChat.corps_officers", function()
        local hub = rawget(_G, "AIC_Hub_Menu")
        if A._ciPick and A._ciRefresh and type(hub) == "table" and hub.active and hub.tab == "INTEL" then pcall(A._ciRefresh) end
    end)
end
log("aic_ci.lua loaded")
