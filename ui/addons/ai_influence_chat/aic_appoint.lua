-- aic_appoint.lua - #703 CONTESTED PERMANENT APPOINTMENTS (Research Gate "Acting succession and contested permanent command
-- appointments", category 2). #676 keeps the emergency path: when a billet's officer is lost, the senior survivor takes it
-- as ACTING at once (no model call, no waiting). This is the decision that comes after. The officer above the billet reviews a
-- BOUNDED list - the acting officer and the eligible candidates, each with his record (rank, decorations, mentor, post) - and
-- recommends one of them, or that the decision wait. The player decides: confirm the acting officer (only if his rank already
-- meets the billet - rank is a separate decision), appoint another (the acting officer is relieved and remembers being passed
-- over), or leave it. Nobody appoints himself; a name outside the list is refused; one review per acting tenure.
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][APPOINT] " .. tostring(m)) end end
local function day() return (A.GameDay and A.GameDay()) or 0 end
local function date(h) return (A.HonoursDate and A.HonoursDate(h)) or "" end
-- SETTINGS (aic_tune.lua): OFF = no officer reviews an acting appointment; you confirm or replace him yourself
A.APPOINT_REVIEWS = true

-- pure: one candidate's record, as the review and the player see it
function A.AppointEvidence(o, rank)
    local parts = { (A.CorpsTitle and A.CorpsTitle(rank)) or tostring(rank or "?") }
    local rec = type(A._honours) == "table" and A._honours[o.token] or nil
    local nd = 0
    for _ in pairs(rec and rec.awards or {}) do nd = nd + 1 end
    if nd > 0 then parts[#parts + 1] = nd .. " decoration(s)" end
    local m = A._mentor and A._mentor.by and A._mentor.by[tostring(o.seed or "")]
    if m and m.state == "active" then parts[#parts + 1] = "protege of " .. tostring(m.mn) end
    if (tonumber(o.subs) or 0) > 0 then parts[#parts + 1] = tostring(o.subs) .. " ship(s) under him" end
    -- #703c a candidate who already holds a command would leave it (live: one commander recommended for two posts at once)
    local st = A._corps
    local cur = type(st) == "table" and st.by and st.by[o.token]
    if cur and A.CorpsLayout and A.CorpsLayout().byId[cur] then
        parts[#parts + 1] = "now holds " .. A.CorpsLayout().byId[cur].scope .. ((st.seat[cur] and st.seat[cur].a) and " (acting)" or "")
    end
    return table.concat(parts, ", ")
end

-- pure: the bounded list (the acting officer first, then up to 4 eligible candidates)
-- 756 (live 755: "review Task Group 1A by Komanckolanks: Komanckolanks - Only Komanckolanks is already a Commander"): the
-- reviewing superior (reviewer = his token) is never on his own list - "Nobody appoints himself"
function A.AppointList(st, id, officers, registry, reviewer)
    local occ = st and st.seat and st.seat[id]
    if not (occ and occ.a) then return {} end
    if A.CorpsOutsideNavy and A.CorpsOutsideNavy(occ.t) then return {} end
    local out = {}
    for _, o in ipairs(officers or {}) do
        if o.token == occ.t then
            local rk = (A.CorpsRankOf and A.CorpsRankOf(o, registry)) or occ.r
            out[1] = { o = o, rank = rk, incumbent = true }
        end
    end
    if not out[1] then out[1] = { o = { token = occ.t, name = occ.n, ship = occ.s, id = occ.sid }, rank = occ.r, incumbent = true } end
    -- eligibility as if the billet were open (it is held only ACTING - otherwise every candidate reads "already filled")
    st.seat[id] = nil
    local okC, cands = pcall(function() return (A.CorpsCandidates and A.CorpsCandidates(st, id, officers, registry)) or {} end)
    st.seat[id] = occ
    for _, c in ipairs(okC and cands or {}) do
        if #out >= 5 then break end
        if c.o.token ~= occ.t and (reviewer == nil or c.o.token ~= reviewer) then out[#out + 1] = { o = c.o, rank = c.rank, acting = c.acting } end
    end
    return out
end

-- pure: where a rank stands against the billet's requirement (the floor model misread "Commander" as above "Captain" live)
local function rankFit(rank, need)
    local R = {}
    for i, k in ipairs(A.CORPS_RANKS or {}) do R[k] = i end
    local have, req = R[tostring(rank or "")], R[tostring(need or "")]
    if not (have and req) then return "" end
    if have >= req then return " [meets the required rank]" end
    if have == req - 1 then return " [one rank below the requirement - could hold it only as ACTING]" end
    return " [below the required rank]"
end
function A.AppointReviewPrompt(b, list, supName)
    local L = {}
    for i, c in ipairs(list) do
        L[#L + 1] = i .. ". " .. tostring(c.o.name) .. (c.incumbent and " (currently ACTING in this command)" or "") .. " - " .. A.AppointEvidence(c.o, c.rank)
            .. rankFit(c.rank, b.rank)
    end
    local ladder = {}
    for _, k in ipairs(A.CORPS_RANKS or {}) do ladder[#ladder + 1] = (A.CorpsTitle and A.CorpsTitle(k)) or k end
    return "You are " .. tostring(supName) .. ", an officer of the player's fleet. The command " .. tostring(b.scope) .. " (" .. tostring(b.role)
        .. ") is held by an acting commander. It requires a " .. tostring((A.CorpsTitle and A.CorpsTitle(b.rank)) or b.rank)
        .. ". Ranks from LOWEST to HIGHEST: " .. table.concat(ladder, " < ") .. "."
        .. " Recommend to the player who should hold it permanently, from THIS list only:\n"
        .. table.concat(L, "\n") .. "\nJudge from these records. You appoint no one - the player decides; rank is a separate decision."
        .. '\nAnswer ONLY with JSON: {"recommend":"<one name from the list, or wait>","reason":"<1-2 sentences from their records>"}'
end
local APPOINT_WAIT = { wait = true }
local APPOINT_WAIT_SYN = { hold = "wait", defer = "wait", delay = "wait" }
-- pure: the recommendation, validated against the list (nil = unusable; "wait" is allowed)
function A.AppointReviewAnswer(raw, list)
    local t = tostring(raw or "")
    local dec = A.DecodeJsonLoose and A.DecodeJsonLoose(t) or nil
    local pickRaw, reasonRaw
    if type(dec) == "table" then
        pickRaw = type(dec.recommend) == "string" and dec.recommend or ""
        reasonRaw = type(dec.reason) == "string" and dec.reason or ""
    else
        pickRaw = t:match('"recommend"%s*:%s*"([^"]*)"') or ""
        reasonRaw = t:match('"reason"%s*:%s*"([^"]*)"') or ""
    end
    local pick = tostring(pickRaw):gsub("[%c\r\n]+", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    local reason = tostring(reasonRaw):gsub("[%c\r\n]+", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if #reason < 12 then return nil end
    if pick == "" or pick:find("[|/]") or pick:find("<", 1, true) then return nil end
    local cleanPick = pick:gsub("[%.!,;:]+$", ""):gsub("^%s+", ""):gsub("%s+$", "")
    local lowPick = pick:lower()
    local isNeg = (lowPick:find("%f[%a]not%f[%A]") or lowPick:find("%f[%a]never%f[%A]")
        or lowPick:find("%f[%a]dont%f[%A]") or lowPick:find("%f[%a]don't%f[%A]")
        or lowPick:find("%f[%a]wont%f[%A]") or lowPick:find("%f[%a]won't%f[%A]")) ~= nil
    local exactCand, namedCand = nil, false
    for _, c in ipairs(list or {}) do
        local cname = tostring(c.o and c.o.name or ""):lower()
        if cname ~= "" then
            if cname == cleanPick:lower() then exactCand = c end
            if lowPick:find(cname, 1, true) then namedCand = true end
        end
    end
    local waitChoice = A.NormalizeChoice and A.NormalizeChoice(pick, APPOINT_WAIT, APPOINT_WAIT_SYN)
        or (cleanPick:lower() == "wait" and "wait" or nil)
    if exactCand and not waitChoice and not isNeg then
        return { pick = exactCand.o.name, token = exactCand.o.token, reason = reason:sub(1, 300) }
    end
    if waitChoice == "wait" and not namedCand then
        return { pick = "wait", reason = reason:sub(1, 300) }
    end
    return nil
end

-- pure (621, live 2026-11-13: "Nil Gerra recommends Yannet Keppel" for a Lieutenant's seat she now outranks; "Sala Wi recommends
-- Brina Gerra", a non-commissioned pilot): is the officer a review recommended no longer able to take the post? The acting
-- officer himself, and "wait", are never stale. r = the stored review { pick, token }.
function A.AppointPickStale(st, id, r, officers, registry)
    if type(st) ~= "table" or type(r) ~= "table" or not r.pick or r.pick == "wait" then return false end
    local occ = st.seat and st.seat[id]
    if not occ then return true end
    if r.token == occ.t then return false end
    local o
    for _, x in ipairs(officers or {}) do if x.token == r.token then o = x break end end
    if not o then return true end
    if A.CorpsOutsideNavy and A.CorpsOutsideNavy(o) then return true end
    -- 757: a pick who now holds a seat above this one would move down to take it - stale (756's rule for the candidates)
    local cur = st.by and st.by[r.token]
    if cur and A.CorpsSeatDepth then
        local have, want = A.CorpsSeatDepth(cur), A.CorpsSeatDepth(id)
        if have and want and have < want then return true end
    end
    local rk = (A.CorpsRankOf and A.CorpsRankOf(o, registry)) or nil
    st.seat[id] = nil
    local okP, ok = pcall(function()
        if A.CorpsEligibleO then
            return (A.CorpsEligibleO(st, id, o, rk, false, { read = true })) or (A.CorpsEligibleO(st, id, o, rk, true, { read = true })) or false
        end
        return (A.CorpsEligible(st, id, rk, false)) or (A.CorpsEligible(st, id, rk, true)) or false
    end)
    st.seat[id] = occ
    return not (okP and ok)
end

-- pure: confirm the acting officer using the current posting rules.
function A.AppointConfirm(st, id, rank, d)
    local occ = st and st.seat and st.seat[id]
    if not (occ and occ.a) then return false, "no acting officer here" end
    st.seat[id] = nil
    local eligible = A.CorpsEligibleO
    local ok, why
    if eligible then
        ok, why = eligible(st, id, occ.t, rank, false)   -- #886/#887 S1 a bar refuses
    else
        ok, why = A.CorpsEligible(st, id, rank, false)
    end
    st.seat[id] = occ
    if not ok and (tostring(why):find("barred", 1, true) or tostring(why):find("not read", 1, true)) then return false, why end
    -- 618: "promote him first" was said to an officer who already OUTRANKS the seat (live 2026-11-13)
    if not ok and tostring(why):find("rank exceeds", 1, true) then
        return false, why .. " - an officer who outranks a command is posted to one of their own rank, not confirmed below it"
    end
    -- 620: "promote him first" was said of a pilot in the non-commissioned ranks (live 2026-11-13) - there is no such promotion
    if not ok and tostring(why):find("non-commissioned", 1, true) then
        return false, why .. " - a pilot of a small craft holds no officer's command"
    end
    if not ok then return false, why .. " - promote him first (a separate decision; a field promotion makes him acting in the rank)" end
    occ.a, occ.r, occ.cr = nil, rank, rank   -- #878d cr: the rank this confirmation was lawful under (the repair reads it)
    occ.careerWaived = nil
    local b = A.CorpsLayout().byId[id]
    table.insert(st.log, 1, { d = d, what = "CONFIRMED - " .. b.scope, who = occ.n })
    while #st.log > 40 do table.remove(st.log) end
    return true, "confirmed"
end

local function fact(token, text, w, cat)
    if A.WithCard and A.AddCardFact then A.WithCard(token, function(c) A.AddCardFact(c, text:sub(1, 300), "game_observed", w, cat) end) end
end
local function reviewFacts(st, id, chosen)
    local r = st.review and st.review[id]
    if not (r and r.by_t and r.pick and r.pick ~= "wait") then return end
    local followed = (r.token == chosen)
    fact(r.by_t, "[appointment] For " .. A.CorpsLayout().byId[id].scope .. " I recommended " .. r.pick .. "; the player "
        .. (followed and "followed my recommendation." or "chose otherwise."), 9, "career")
    if not followed and r.token then
        fact(r.token, "[passed over] " .. tostring(r.by) .. " recommended me for " .. A.CorpsLayout().byId[id].scope .. "; the player chose another officer.", 10, "relationship")
    end
end

-- live: the player confirms the acting officer
function A.AppointConfirmLive(id, rank)
    local st = A._corps
    if type(st) ~= "table" then return false, "the Officer Corps is not loaded yet" end
    local occ = st.seat[id]
    local ok, why = A.AppointConfirm(st, id, rank, day())
    log("CONFIRM " .. tostring(occ and occ.n) .. " in " .. tostring(id) .. ": " .. tostring(ok and "yes" or why))
    if not ok then return false, why end
    fact(occ.t, "Confirmed in command of " .. A.CorpsLayout().byId[id].scope .. " by the player's order, after holding it as acting.", 11, "career")
    reviewFacts(st, id, occ.t)
    if st.review then st.review[id] = nil end
    A.CorpsSave()
    return true
end
-- live: the player appoints another officer; the acting officer is relieved and remembers it
function A.AppointReplaceLive(id, o, rank, acting)
    local st = A._corps
    if type(st) ~= "table" then return false, "the Officer Corps is not loaded yet" end
    local occ = st.seat[id]
    if not (occ and occ.a) then return false, "no acting officer here" end
    if o.token == occ.t then return false, "he already holds it" end
    local scope = A.CorpsLayout().byId[id].scope
    A.CorpsUnpost(id, "passed over - " .. tostring(o.name) .. " appointed")
    local ok, why = A.CorpsPost(id, o, rank, acting)
    if not ok then
        -- never leave the command empty because the appointment failed: the acting officer goes back
        st.seat[id], st.by[occ.t] = occ, id
        A.CorpsSave()
        return false, why
    end
    fact(occ.t, "[passed over] I held " .. scope .. " as acting; the player appointed " .. tostring(o.name) .. " instead.", 11, "relationship")
    reviewFacts(st, id, o.token)
    if st.review then st.review[id] = nil end
    A.CorpsSave()
    log("APPOINTED " .. tostring(o.name) .. " to " .. tostring(id) .. " over acting " .. tostring(occ.n))
    return true
end

-- the corps sweep: one review per acting tenure, asked of the officer above the billet
function A.AppointTick()
    local st = A._corps
    if type(st) ~= "table" or A._appointBusy or not A._corpsOfficers then return end
    if A.APPOINT_REVIEWS == false then return end
    -- #703b the ranks the player GRANTED live in the rank register, which a UI reload leaves unloaded: without it every
    -- officer reads at the rank his command implies (live: an Acting Captain reviewed as "Lieutenant"). Wait for it.
    if A._rankRegistry == nil then
        if A.RankRegistryEnsure then A.RankRegistryEnsure() end
        return
    end
    st.review = st.review or {}
    local changedReviewer = false
    for id, r in pairs(st.review) do
        if r.pending then
            -- A pending marker can be saved by another Corps change. The request does not survive reload.
            st.review[id] = nil
        elseif r.pick and r.v ~= 2 then
            st.review[id] = nil
            log("APPOINTMENT review for " .. tostring(id) .. " discarded - read without the rank register; asked again")
        elseif r.pick and r.requirementsWaived == true then
            st.review[id] = nil
            changedReviewer = true
            log("APPOINTMENT review for " .. tostring(id) .. " discarded - appointment used the former rank waiver")
        elseif r.pick or r.none then
            local sup = A.CorpsSuperiorOf(st, id)
            if (r.none and sup) or (r.pick and (not sup or r.by_t ~= sup.t)) then
                st.review[id] = nil
                changedReviewer = true
                log("APPOINTMENT review for " .. tostring(id) .. " discarded - the superior changed")
            elseif r.pick and r.token and r.token == r.by_t then
                -- 757 (live 756: "Komanckolanks recommends Komanckolanks" stayed in the Orders of the Day - saved before 756
                -- took the reviewer off his own list): a saved self-recommendation is discarded and asked again
                st.review[id] = nil
                changedReviewer = true
                log("APPOINTMENT review for " .. tostring(id) .. " discarded - " .. tostring(r.pick) .. " recommended himself; asked again")
            elseif A.AppointPickStale(st, id, r, A._corpsOfficers, A._rankRegistry) then   -- 621
                st.review[id] = nil
                changedReviewer = true
                log("APPOINTMENT review for " .. tostring(id) .. " discarded - " .. tostring(r.pick) .. " can no longer take the post; asked again")
            end
        end
    end
    if changedReviewer then A.CorpsSave() end
    for id, occ in pairs(st.seat or {}) do
        if occ.a and st.review[id] == nil then
            local sup = A.CorpsSuperiorOf(st, id)
            if not sup then
                st.review[id] = { none = true, d = day() }
                A.CorpsSave()
                log("APPOINTMENT review for " .. tostring(id) .. ": no officer above it - the decision is the player's alone")
                return
            end
            local list = A.AppointList(st, id, A._corpsOfficers, A._rankRegistry, sup.t)   -- 756: never himself
            local b = A.CorpsLayout().byId[id]
            if not (A.SendDirect and b and #list > 0) then return end
            local ticket=A.LlmAllow and A.LlmAllow("careers",{what=tostring(id),max_tokens=220}) or {}
            if ticket.held then
                if A.HealthNote then A.HealthNote("military","appointments","budget held") end
                return
            end
            local pending = { pending = true, d = day() }
            A._appointBusy = pending
            st.review[id] = pending
            A.SendDirect({ { role = "system", content = A.AppointReviewPrompt(b, list, sup.n) } }, { bg = true, max_tokens = 220, response_format = { type = "json_object" }, cat = "careers",ticket=ticket }, function(ok, raw, _, err)
                if A._appointBusy ~= pending then return end
                A._appointBusy = nil
                if A._corps ~= st or not st.review or st.review[id] ~= pending then return end
                if A.APPOINT_REVIEWS == false or A._rankRegistry == nil or st.seat[id] ~= occ
                    or not occ.a or A.CorpsSuperiorOf(st, id) ~= sup then
                    st.review[id] = nil
                    A.CorpsSave()
                    log("APPOINTMENT review for " .. tostring(b.scope) .. " discarded - the review no longer has its original command")
                    return
                end
                if A.LlmHeld and A.LlmHeld(err) then   -- #906 S1 refused: nobody thought - nothing recorded, asked again on a later sweep
                    st.review[id] = nil
                    log("APPOINTMENT review for " .. tostring(b.scope) .. " held (" .. tostring(err) .. ") - asked again on a later sweep")
                    return
                end
                local r = A.AppointReviewAnswer(ok and raw or nil, list)
                if not r then
                    st.review[id] = nil   -- asked again on a later sweep
                    log("APPOINTMENT review for " .. tostring(b.scope) .. " held - no usable answer: " .. tostring(raw):gsub("%s+", " "):sub(1, 160))
                    return
                end
                -- A candidate can change billet or rank while this reply is in flight.
                if A.AppointPickStale(st, id, r, A._corpsOfficers, A._rankRegistry) then
                    st.review[id] = nil
                    A.CorpsSave()
                    log("APPOINTMENT review for " .. tostring(b.scope) .. " discarded - " .. tostring(r.pick) .. " can no longer take the post; asked again")
                    return
                end
                r.by, r.by_t, r.d, r.v = sup.n, sup.t, day(), 2
                st.review[id] = r
                -- A deferral needs no decision. The same save keeps its reason on the billet and in the Corps Log.
                local deferred = r.pick == "wait"
                if deferred and A.CareerLog then A.CareerLog(st, r.d, sup.n, "advises waiting on " .. b.scope .. ": " .. r.reason) end
                A.CorpsSave()
                local mode = A.SaRoutineMode and A.SaRoutineMode()
                local filed = deferred and mode == nil and A.CareerLog
                if deferred and mode == 1 and A.SaQueueRoutine then
                    local key = "appointment:" .. id .. ":" .. occ.t .. ":" .. tostring(r.d)
                    filed = A.SaQueueRoutine(sup.t, key, "Appointment review for " .. b.scope .. " deferred. " .. r.reason)
                end
                if not filed then
                    local body = tostring(sup.n) .. (r.pick == "wait" and " advises the decision wait: " or (" recommends " .. r.pick .. " for " .. b.scope .. ": "))
                        .. r.reason .. "\nConfirm or appoint in the Officer Corps - the decision is yours."
                    pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = "APPOINTMENT - " .. b.scope,
                        sender = tostring(sup.n), priority = "normal", cmdid = "", body = body }) end)
                end
                log("AIC APPOINTMENT review " .. b.scope .. " by " .. tostring(sup.n) .. ": " .. r.pick .. " - " .. r.reason:sub(1, 160))
            end)
            return
        end
    end
end

-- CLAUDE OVER-RANK-1 (Ken 2026-11-14, DEC-191: "an officer with no vacancy stays acting and is not listed as waiting on you; the
-- Admiral posts them when a command opens and reports it"). On the corps sweep, with SETTINGS MILITARY > OFFICERS "An officer who
-- outranks their post" = THE ADMIRAL POSTS THEM (the default), every acting officer who outranks their seat is posted to the vacant
-- command of their own rank the board would offer (aic_corps_board.lua CorpsOverRankMoves) - through the same posting path as the
-- player's POST - and the commander's second-in-command reports it in their own words (VOICE-ALL; the plain line otherwise).
-- YOU POST THEM: nothing moves by itself; the POSTING order waits in the Orders of the Day. -> number posted
function A.CorpsOverRankTick()
    if tonumber((A.CORPS_OVERRANK or {}).mode) == 0 then return 0 end
    local st, officers = A._corps, A._corpsOfficers
    if type(st) ~= "table" or not officers or not (A.CorpsOverRankMoves and A.CorpsPost) then return 0 end
    -- #703b: granted ranks live in the rank register; without it an officer reads at the rank his seat implies (never "over")
    if A._rankRegistry == nil then return 0 end
    local L = A.CorpsLayout()
    local byTok = {}
    for _, o in ipairs(officers) do if o.token then byTok[o.token] = o end end
    local sp = A.VoiceSeniorOfficer and A.VoiceSeniorOfficer()
    local n = 0
    for _, m in ipairs(A.CorpsOverRankMoves(st, officers, A._rankRegistry, day())) do
        local o, old, tb = byTok[m.token], L.byId[m.seat], L.byId[m.target]
        local ok, why = false, "not on the roster"
        if o and old and tb then ok, why = A.CorpsPost(m.target, o, m.own, false, sp and sp.name or "the Admiral") end
        log("OVER-RANK " .. tostring(m.name) .. ": " .. tostring(old and old.scope) .. " (acting) -> " .. tostring(tb and tb.scope) .. ": " .. tostring(ok and "posted" or ("not posted - " .. tostring(why))))
        if ok then
            n = n + 1
            local own = (A.CorpsTitle and A.CorpsTitle(m.own)) or tostring(m.own)
            local seatT = (A.CorpsTitle and A.CorpsTitle(old.rank)) or tostring(old.rank)
            local title = "POSTING - " .. tostring(tb.scope)
            local body = tostring(m.name) .. ", a " .. own .. ", held " .. tostring(old.scope) .. " as acting " .. seatT .. ". " .. tostring(tb.scope)
                .. " had no " .. own .. ", so " .. ((sp and sp.name) or "the Admiral") .. " has posted them there, to a command of their own rank. "
                .. tostring(old.scope) .. " is now without its " .. seatT .. "."
            local brief = "You have just posted an officer of the commander's fleet to a command of their own rank, as the commander's standing order allows, and are reporting it."
            if not (A.VoicePersonnel and A.VoicePersonnel(title, body, "normal", "", brief, "overrank|" .. tostring(m.token) .. "|" .. tostring(m.target))) then
                pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = title, sender = (sp and sp.name) or "Fleet Personnel",
                    priority = "normal", cmdid = "", body = body }) end)
            end
        end
    end
    return n
end

log("aic_appoint.lua loaded")
