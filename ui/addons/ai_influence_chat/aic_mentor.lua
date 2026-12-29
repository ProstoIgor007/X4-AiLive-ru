-- aic_mentor.lua - #701 MENTOR AND PROTEGE (Research Gate "Mentor-protege officer networks and doctrine lineage",
-- category 2). No friendship generator: a mentorship forms only from the record - a superior COMMENDED this officer
-- (SPEC-626 V4, aic_vet: the commander's own commendation) AND they served together, either 48+ game hours with him
-- in the officer's corps chain (the billet tree's tour dates) or, without a corps, a second commendation from the same
-- commander on another day. One mentor per officer, three proteges per mentor. It changes what people know and say:
-- both remember it, the protege carries what the mentor taught (a snapshot of his lessons - doctrine lineage), the
-- mentor speaks for his proteges. It grants no rank, no skill, no authority. A mentor lost in a recorded battle
-- (#698e: the captains lost with their ships) closes it as a personal loss for the protege.
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][MENTOR] " .. tostring(m)) end end

A.MENTOR = { TOGETHER = 48, MAXP = 3 }
A._mentor = A._mentor or { by = {}, cand = {} }   -- by[proteSeed] = record; cand[proteSeed..">"..mentorSeed] = { ev, m, mn, pn }
local TOKEN = "aic_mentor"
local function tok(seed) return "npc" .. tostring(seed or ""):gsub("%-", "m") end
local function day() return (A.GameDay and A.GameDay()) or 0 end
local function date(h) return (A.HonoursDate and A.HonoursDate(h)) or "" end

-- pure: hours the two have served together in the corps chain (nil = not in one chain)
function A.MentorTogether(st, mSeed, pSeed, now)
    if type(st) ~= "table" or type(st.by) ~= "table" or not A.CorpsChainOf then return nil end
    local mt, pt = tok(mSeed), tok(pSeed)
    local c = A.CorpsChainOf(st, pt)
    if not c then return nil end
    local inChain = false
    for _, e in ipairs(c.chain or {}) do if e.occ and e.occ.t == mt then inChain = true end end
    if not inChain and not (c.superior and c.superior.t == mt) then return nil end
    local ms, ps = st.seat[st.by[mt] or ""], st.seat[st.by[pt] or ""]
    if not (ms and ps) then return nil end
    return (tonumber(now) or 0) - math.max(tonumber(ms.d) or 0, tonumber(ps.d) or 0)
end

-- pure: does this candidate pair qualify? -> true, how (or false, why not)
function A.MentorEligible(cand, together, ledger)
    if type(cand) ~= "table" or #(cand.ev or {}) == 0 then return false, "no commendation from him" end
    ledger = ledger or A._mentor
    local cur = ledger.by[cand.p]
    if cur and cur.state == "active" then return false, "already has a mentor" end
    local n = 0
    for _, r in pairs(ledger.by) do if r.m == cand.m and r.state == "active" then n = n + 1 end end
    if n >= A.MENTOR.MAXP then return false, "his mentor already has " .. n .. " proteges" end
    if together and together >= A.MENTOR.TOGETHER then return true, "served together " .. math.floor(together) .. " h and commended" end
    local days = {}
    for _, e in ipairs(cand.ev) do days[math.floor((tonumber(e.h) or 0) / 24)] = true end
    local nd = 0
    for _ in pairs(days) do nd = nd + 1 end
    if nd >= 2 then return true, "commended on " .. nd .. " separate days" end
    return false, "not yet enough service together"
end

local function save()
    if not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    c.v, c.by, c.cand = 1, A._mentor.by, A._mentor.cand
    A.StoreCard(TOKEN, c)
end
function A.MentorHydrate(after)
    if A._mentorHydrated or not A.LoadCard then if after then after() end return end
    A._mentorHydrated = true
    A.LoadCard(TOKEN, function(card)
        if type(card) == "table" then
            for k, r in pairs(type(card.by) == "table" and card.by or {}) do if A._mentor.by[k] == nil then A._mentor.by[k] = r end end
            for k, r in pairs(type(card.cand) == "table" and card.cand or {}) do if A._mentor.cand[k] == nil then A._mentor.cand[k] = r end end
        end
        if after then after() end
    end)
end

local function form(cand, how)
    local now = day()
    local rec = { m = cand.m, p = cand.p, mn = cand.mn, pn = cand.pn, formed = now, state = "active", how = how,
                  ev = cand.ev[1] and cand.ev[1].t or "", taught = {} }
    A._mentor.by[cand.p] = rec
    A._mentor.cand[cand.p .. ">" .. cand.m] = nil
    -- doctrine lineage: what the mentor holds now is what he taught (a snapshot; the protege may keep or drop it)
    local function finish()
        save()
        if A.WithCard and A.AddCardFact then
            A.WithCard(tok(rec.m), function(c) A.AddCardFact(c, "[mentor] You took " .. tostring(rec.pn) .. " under your wing (" .. how .. "): " .. rec.ev:sub(1, 160), "game_observed", 11, "relationship") end)
            A.WithCard(tok(rec.p), function(c) A.AddCardFact(c, "[protege] " .. tostring(rec.mn) .. " is your mentor (" .. how .. "): " .. rec.ev:sub(1, 160), "game_observed", 12, "relationship") end)
        end
        local mt, mb = "SERVICE NOTE - " .. tostring(rec.mn), tostring(rec.mn) .. " has taken " .. tostring(rec.pn) .. " under their wing - " .. how .. "."
        -- CLAUDE VOICE-ALL V5 (AGENT-WAYS): your second-in-command notes it; the plain line when nobody is seated
        if not (A.VoicePersonnel and A.VoicePersonnel(mt, mb, "low", "", A.VoicePersonnelBrief(mt))) then
            pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = mt, sender = "Fleet Personnel", priority = "low", cmdid = "", body = mb }) end)
        end
        log("AIC MENTOR formed: " .. tostring(rec.mn) .. " -> " .. tostring(rec.pn) .. " (" .. how .. "); taught " .. #rec.taught .. " lesson(s)")
    end
    if A.LoadCard then
        A.LoadCard(tok(rec.m), function(mc)
            for i, d in ipairs((type(mc) == "table" and type(mc.doctrine) == "table") and mc.doctrine or {}) do
                if i <= 2 and d.t then rec.taught[#rec.taught + 1] = tostring(d.t):sub(1, 160) end
            end
            finish()
        end)
    else finish() end
end

-- live: a superior's commendation (aic_vet) is the evidence a mentorship needs
function A.MentorEvidence(mSeed, mName, pSeed, pName, text)
    mSeed, pSeed = tostring(mSeed or ""), tostring(pSeed or "")
    if mSeed == "" or pSeed == "" or mSeed == pSeed then return end
    if A.CorpsOutsideNavy and (A.CorpsOutsideNavy(tok(mSeed)) or A.CorpsOutsideNavy(tok(pSeed))) then return end
    A.MentorHydrate(function()
        local k = pSeed .. ">" .. mSeed
        local c = A._mentor.cand[k] or { m = mSeed, p = pSeed, mn = mName, pn = pName, ev = {} }
        c.mn, c.pn = mName or c.mn, pName or c.pn
        table.insert(c.ev, 1, { h = day(), t = tostring(text or "commended"):sub(1, 200) })
        while #c.ev > 4 do table.remove(c.ev) end
        A._mentor.cand[k] = c
        save()
        A.MentorCheck(k)
    end)
end
function A.MentorCheck(k)
    local c = A._mentor.cand[k]
    if not c then return end
    if A.CorpsOutsideNavy and (A.CorpsOutsideNavy(tok(c.m)) or A.CorpsOutsideNavy(tok(c.p))) then return end
    local function go(st)
        local ok, how = A.MentorEligible(c, A.MentorTogether(st, c.m, c.p, day()))
        if ok then form(c, how) else log("mentorship " .. tostring(c.mn) .. " -> " .. tostring(c.pn) .. " not yet: " .. tostring(how)) end
    end
    if A.CorpsEnsure then A.CorpsEnsure(go) else go(nil) end
end
-- the corps sweep re-checks candidates (time together grows)
function A.MentorTick()
    if not A._mentorHydrated then A.MentorHydrate() return end
    for k in pairs(A._mentor.cand) do A.MentorCheck(k) end
end

-- live: a recorded battle took a mentor down with his ship -> the protege's personal loss; the record becomes history
function A.MentorOnBattle(b)
    if type(b) ~= "table" or type(b.dead) ~= "table" or #b.dead == 0 then return end
    A.MentorHydrate(function()
        local dead = {}
        for _, d in ipairs(b.dead) do dead[tostring(d.seed)] = d.ship or "" end
        for p, r in pairs(A._mentor.by) do
            if r.state == "active" and dead[r.m] ~= nil then
                r.state, r.closed, r.why = "historical", day(), "lost with the " .. (dead[r.m] ~= "" and dead[r.m] or "ship") .. " in "
                    .. ((b.names and b.names.player) or ("the battle in " .. tostring(b.sec)))
                if A.WithCard and A.AddCardFact then
                    A.WithCard(tok(p), function(c) A.AddCardFact(c, "[protege] Your mentor " .. tostring(r.mn) .. " was " .. r.why .. ".", "game_observed", 14, "relationship") end)
                end
                log("AIC MENTOR " .. tostring(r.mn) .. " " .. r.why .. " - " .. tostring(r.pn) .. " remembers")
            end
        end
        save()
    end)
end

-- the officer's prompt: his mentor (and what was taught), or his proteges
function A.MentorPromptBlock(seed)
    seed = tostring(seed or "")
    if not A._mentorHydrated then A.MentorHydrate() end   -- live: the first prompt loads the ledger
    if seed == "" or (A.CorpsOutsideNavy and A.CorpsOutsideNavy(tok(seed))) then return "" end
    local out = ""
    local r = A._mentor.by[seed]
    if r then
        local taught = (#(r.taught or {}) > 0) and (" What they taught you: " .. table.concat(r.taught, "; ") .. " - keep it or not, that is your own judgement.") or ""
        if r.state == "active" then
            out = " YOUR MENTOR: " .. tostring(r.mn) .. ", who brought you on (" .. tostring(r.how) .. ")." .. taught
        else
            out = " YOUR LATE MENTOR: " .. tostring(r.mn) .. ", " .. tostring(r.why) .. "." .. taught
        end
    end
    local ps = {}
    for _, q in pairs(A._mentor.by) do if q.m == seed and q.state == "active" then ps[#ps + 1] = tostring(q.pn) end end
    table.sort(ps)
    if #ps > 0 then
        out = out .. " YOUR PROTEGES: " .. table.concat(ps, ", ") .. " - officers you commended and brought on. You may speak for them;"
            .. " you grant no rank (only the commander does)."
    end
    return out
end

log("aic_mentor.lua loaded")
if AI_Influence.GuardStore then AI_Influence.GuardStore(TOKEN, save, A.MentorHydrate) end   -- #781 never write before the read
