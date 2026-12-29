-- aic_career.lua - #878 SPEC-878 OFFICER CAREER PATH AND STEWARDSHIP (Ken 2026-10-26: "superior officers are frequently thinking
-- about their subordinates' career path ... how they will get to the next promotion ... the player doesn't have to constantly
-- track every officer's career"). Spec: docs/SPEC-878-career-stewardship.md.
--
-- Slice A (this part) is the CAREER PATH: for one officer, his next rank, every requirement still missing, what moves it (a
-- task, a posting, a campaign, time, the fleet's growth, the player in person), how far along it is, and - only where it is
-- time - when. It reads the regulations themselves (AI_Influence.PROMO_REQ): the words cannot drift from the rule.
-- Career recommendations are separate from awards and promotion decisions. Qualified delegated promotions are reviewed below.

local A = rawget(_G, "AI_Influence") or {}
AI_Influence = A

local function log(m) if DebugError then DebugError("[AICHAT][CAREER] " .. tostring(m)) end end
local function gsNow() return (A.GameSeconds and A.GameSeconds()) or 0 end   -- game seconds (pacing)
local function dayNow() return (A.GameDay and A.GameDay()) or 0 end         -- game days (1 = one game hour)

local NEXT = { lieutenant = "lieutenant_commander", lieutenant_commander = "commander", commander = "captain",
               captain = "commodore", commodore = "rear_admiral", rear_admiral = "admiral" }
local RN = { lieutenant = 1, lieutenant_commander = 2, commander = 3, captain = 4, commodore = 5, rear_admiral = 6, admiral = 7 }
A.CAREER_NEXT = NEXT

-- what moves each requirement, aligned index for index with PROMO_REQ (a row of the wrong length fails the gate)
--   ORDERS   a task his superior can give his ship (recon, logistics)      POSTING  a seat (the player confirms it)
--   MISSIONS operations he completes as a commander                         COMBAT   battles and campaigns (advice only)
--   TIME     days in rank / in service                                     FLEET    an open seat of that rank (the fleet grows)
A.PROMO_LEVER = {
    lieutenant_commander = { { lever = "ORDERS", prog = "first" }, { lever = "TIME" }, { lever = "TIME" } },
    commander    = { { lever = "ORDERS", prog = "pin" }, { lever = "ORDERS", prog = "awards", n = 2 }, { lever = "TIME" }, { lever = "TIME" } },
    captain      = { { lever = "POSTING", prog = "seat", rn = 3 }, { lever = "ORDERS", prog = "msm" }, { lever = "ORDERS", prog = "awards", n = 3 },
                     { lever = "TIME" }, { lever = "TIME" } },
    commodore    = { { lever = "POSTING", prog = "seat", rn = 3 }, { lever = "MISSIONS", prog = "merit", rn = 4, tour = 5, ops = 3 },
                     { lever = "COMBAT", prog = "camp", n = 1 }, { lever = "TIME" }, { lever = "TIME" } },
    rear_admiral = { { lever = "POSTING", prog = "seat", rn = 5 }, { lever = "MISSIONS", prog = "merit", rn = 4, tour = 5, ops = 3 },
                     { lever = "COMBAT", prog = "stars", n = 2 }, { lever = "TIME" }, { lever = "TIME" } },
    admiral      = { { lever = "MISSIONS", prog = "dcm", rn = 5, tour = 7, ops = 2 }, { lever = "COMBAT", prog = "camp", n = 2 },
                     { lever = "POSTING", prog = "seat", rn = 5 }, { lever = "TIME" }, { lever = "TIME" } },
}
A.CAREER_LEVER_WORD = { ORDERS = "BY ORDERS", POSTING = "A POSTING", MISSIONS = "OPERATIONS", COMBAT = "IN ACTION", TIME = "TIME",
                        FLEET = "THE FLEET", ["IN PERSON"] = "IN PERSON" }

local function personal(rec)
    local n = 0
    for code in pairs(type(rec) == "table" and type(rec.awards) == "table" and rec.awards or {}) do
        local h = A.HONOURS_BY and A.HONOURS_BY[code]
        if h and h.kind == "personal" then n = n + 1 end
    end
    return n
end
local function tally(rec, k) return tonumber(type(rec) == "table" and type(rec.tally) == "table" and rec.tally[k]) or 0 end
local function campaigns(rec)
    local a = type(rec) == "table" and type(rec.awards) == "table" and rec.awards.campaign or nil
    return a and (a.n or 1) or 0, a and (a.stars or 0) or 0
end

-- pure: the seats he could take that would give him a command of that weight -> count (vacant, authorised, eligible)
function A.CareerSeatsFor(st, rank, minRn)
    if type(st) ~= "table" or not (A.CorpsLayout and A.CorpsState and A.CorpsEligible) then return 0 end
    local n = 0
    for id, b in pairs(A.CorpsLayout().byId) do
        if (RN[b.rank] or 0) >= minRn and A.CorpsState(st, id) == "vacant" then
            local ok = A.CorpsEligible(st, id, rank, true)
            if ok then n = n + 1 end
        end
    end
    return n
end

-- pure: one officer's road to his next rank
-- rec = his service record (HonoursRecord), rank = his rank (CorpsRankOf), o = his roster row, st = the corps store, now = game day
-- -> { next, items = { { label, ok, lever, prog, eta } }, vacancy = { ok, why }, ready, readyIfVacant, actionable, etaTime } | { top = true }
function A.CareerProjection(rec, rank, o, st, now)
    rank = tostring(rank or "lieutenant")
    local nx = NEXT[rank]
    if not nx then return { top = true, rank = rank } end
    local req, lev = A.PROMO_REQ and A.PROMO_REQ[nx], A.PROMO_LEVER[nx]
    if not (req and lev) then return { top = true, rank = rank } end
    now = tonumber(now) or 0
    rec = (type(rec) == "table") and rec or (A.HonoursNewRecord and A.HonoursNewRecord(now)) or { since = now, rankSince = now, awards = {} }
    local blank = A.HonoursNewRecord and A.HonoursNewRecord(0) or { since = 0, rankSince = 0, awards = {} }
    local seatId = type(st) == "table" and st.by and o and st.by[o.token] or nil
    local seat = seatId and st.seat and st.seat[seatId] or nil
    local seatRn = (seatId and A.CorpsLayout and A.CorpsLayout().byId[seatId]) and (RN[A.CorpsLayout().byId[seatId].rank] or 0) or 0
    local tour = seat and math.max(0, now - (tonumber(seat.d) or now)) or 0
    local out = { next = nx, rank = rank, items = {}, actionable = 0 }
    local allTime, etaMax = true, 0
    for i, f in ipairs(req) do
        if not A.HonoursRequirementActive or A.HonoursRequirementActive(f) then
            local ok, label = f(rec, now)
            local L = lev[i] or { lever = "IN PERSON" }
            if not label or label == "" then local _, l = f(blank, 0); label = l end
            local it = { ok = ok and true or false, lever = L.lever, kind = L.prog, label = tostring(label or ""):gsub("%s*%(has %d+%)", ""):gsub("%s*%(holds %d+%)", "") }
            if L.lever == "TIME" then
                local need, have = tostring(label):match("^(%d+) days? .-%(has (%d+)%)")
                need, have = tonumber(need), tonumber(have)
                if need and have then
                    it.prog = math.min(have, need) .. "/" .. need
                    it.eta = math.max(0, need - have)
                end
            elseif L.prog == "first" then
                it.prog = "decorations " .. personal(rec) .. "/1, recon " .. tally(rec, "recon") .. "/3, logistics " .. tally(rec, "logi") .. "/5"
            elseif L.prog == "pin" then
                it.prog = "recon " .. tally(rec, "recon") .. "/3, logistics " .. tally(rec, "logi") .. "/10"
            elseif L.prog == "awards" then
                it.prog = personal(rec) .. "/" .. L.n
            elseif L.prog == "msm" then
                it.prog = "logistics " .. tally(rec, "logi") .. "/5"
            elseif L.prog == "seat" then
                local open = A.CareerSeatsFor(st, rank, L.rn)
                it.prog = (open > 0) and (open .. " open seat" .. ((open == 1) and "" or "s") .. " he could take") or "no open seat he could take"
                it.seats = open
            elseif L.prog == "merit" or L.prog == "dcm" then
                local inSeat = seatRn >= L.rn
                it.prog = (inSeat and ("tour " .. math.floor(tour) .. "/" .. L.tour) or ("needs a " .. tostring(A.CorpsTitle and A.CorpsTitle(({ "lieutenant", "lieutenant_commander", "commander", "captain", "commodore", "rear_admiral", "admiral" })[L.rn]) or "senior") .. "'s seat"))
                    .. ", operations " .. tally(rec, "ops") .. "/" .. L.ops
            elseif L.prog == "camp" then
                local c = campaigns(rec)
                it.prog = "campaigns " .. c .. "/" .. L.n
            elseif L.prog == "stars" then
                local _, s = campaigns(rec)
                it.prog = "battle stars " .. s .. "/" .. L.n
            end
            if not it.ok then
                if L.lever ~= "TIME" then allTime = false end
                if L.lever == "ORDERS" or L.lever == "MISSIONS" or L.lever == "POSTING" then out.actionable = out.actionable + 1 end
                if L.lever == "TIME" and it.eta then etaMax = math.max(etaMax, it.eta) end
            end
            out.items[#out.items + 1] = it
        end
    end
    local okV, whyV = true, nil
    if A.CorpsPromoVacancy and type(st) == "table" then
        okV, whyV = A.CorpsPromoVacancy(st, nx, o and o.token, A._corpsOfficersAll or A._corpsOfficers, A._rankRegistry)
    end
    out.vacancy = { ok = okV and true or false, why = whyV }
    local allOk = true
    for _, it in ipairs(out.items) do if not it.ok then allOk = false end end
    out.readyIfVacant = allOk
    out.ready = allOk and out.vacancy.ok
    if not allOk and allTime then out.etaTime = etaMax end
    return out
end

-- pure: the PATH lines the officer file shows -> { { text, tone } }  (tone: good / npc / label / accent)
function A.CareerPathLines(p)
    if type(p) ~= "table" then return {} end
    if p.top then return { { text = "The highest rank of the corps.", tone = "label" } } end
    local title = A.CorpsTitle and A.CorpsTitle(p.next) or p.next
    local out = {}
    if p.ready then out[1] = { text = "Ready for " .. title .. " - promotion is given in person.", tone = "good" }
    -- live 1108b449: Yannet Keppel's file read "His record meets Lieutenant Commander" - officers are men and women (UI-22)
    elseif p.readyIfVacant then out[1] = { text = "Their record meets " .. title .. "; there is no place available in that grade.", tone = "npc" }
    elseif p.etaTime then out[1] = { text = "Next: " .. title .. " - only time stands between them and it: " .. p.etaTime .. " day" .. ((p.etaTime == 1) and "" or "s") .. ".", tone = "accent" }
    else out[1] = { text = "Next: " .. title .. ".", tone = "label" } end
    for _, it in ipairs(p.items) do
        if not it.ok then
            local tag = A.CAREER_LEVER_WORD[it.lever] or it.lever
            local s = "[" .. tag .. "] " .. it.label .. (it.prog and (" - " .. it.prog) or "")
            if it.lever == "TIME" and it.eta then s = "[" .. tag .. "] " .. it.label .. " - " .. it.eta .. " more day" .. ((it.eta == 1) and "" or "s") end
            out[#out + 1] = { text = s, tone = (it.lever == "TIME") and "label" or "npc" }
        end
    end
    if p.readyIfVacant and not p.vacancy.ok and p.vacancy.why then out[#out + 1] = { text = "[THE FLEET] " .. tostring(p.vacancy.why), tone = "label" } end
    return out
end

-- ==================================================================== SLICE B - STEWARDSHIP (the superior looks after them)
-- Every so often one seated superior looks 1..REACH seats down his own chain: at the officers under him (what each still needs)
-- and at the empty seats of his command (who could take them). Reporting seniors choose ONE thing; the Career Manager may
-- choose his configured number of distinct officers from the same menu code builds and checks: propose a
-- posting, recommend a promotion, advise a task, or wait. He appoints, promotes and relieves no one - the player does (a
-- proposal reaches the Orders of the Day with CONFIRM). Dice decide WHETHER he reviews this time (his pressure); the model
-- decides WHAT. One review in flight for the whole corps, paced by game time.
A.CAREER_CFG = { gap = 600, jitter = 300, supCool = 7200, maxSubs = 4, maxSeats = 2, maxOpts = 8, tokens = 700, minReason = 12,
                 failCool = 21600, failMax = 3,
                 -- #878d: unanswered advice at most / its life; CAREER lines kept in the corps log; an undelivered letter's life;
                 -- how long a DISMISS is remembered (game seconds)
                 maxAdvice = 6, adviceMax = 43200, maxLog = 6, letterMax = 86400, declineFor = 86400,
                 -- SPEC-CAREER-02 CM1 (Ken 2026-10-29): who looks after a career when the corps has not chosen (SETTINGS "Who looks
                 -- after careers"): "senior" = his reporting senior, "any" = any seated superior in reach (the old rule); and the
                 -- rest, in game hours ("days"), before the same officer is put forward again once an item about him is settled
                 who = "senior", rest = 6 }
A.CAREER_MODES = { "off", "advise", "act" }
-- CODEX CM-PACE: this office shares the existing reviewer, menu and store, not a second scheduler.
A.CAREER_CFG.cmCool, A.CAREER_CFG.cmPicks = 1800, 3
A.CAREER_CFG.promoCap, A.CAREER_CFG.promoParade = 3, 4
function A.CareerReviewCooldown(tok)
    if A.CareerOfficeHolder and A.CareerOfficeHolder()==tok then
        local n=A.CAREER_CFG.cmCool
        return (n==1800 or n==3600 or n==7200) and n or 1800
    end
    return A.CAREER_CFG.supCool
end
function A.CareerReviewLimit(tok)
    if A.CareerOfficeHolder and A.CareerOfficeHolder()==tok then
        local n=A.CAREER_CFG.cmPicks
        return (n==1 or n==3 or n==5) and n or 3
    end
    return 1
end
function A.CareerHoldReview(store,tok,untilT)
    store.last=store.last or {};store.reviewUntil=store.reviewUntil or {}
    store.last[tok]=untilT-A.CareerReviewCooldown(tok) -- retain the legacy timestamp's meaning for old readers
    store.reviewUntil[tok]=untilT -- an explicit safety rest must survive a cadence/office change
end
local function reviewReady(store,tok,gs)
    local untilT=tonumber(store.reviewUntil and store.reviewUntil[tok])
    return gs >= (untilT or ((tonumber(store.last and store.last[tok]) or -1e9)+A.CareerReviewCooldown(tok)))
end
-- END CODEX CM-PACE

-- pure: how many seats below supBid the seat subBid sits (nil when it is not in his chain)
function A.CareerDepth(supBid, subBid)
    if not (A.CorpsLayout and supBid and subBid) then return nil end
    local L, d, cur = A.CorpsLayout(), 0, subBid
    while cur do
        if cur == supBid then return d end
        local b = L.byId[cur]
        cur = b and b.parent or nil
        d = d + 1
        if d > 8 then return nil end
    end
    return nil
end
-- SPEC-CAREER-02 CM1 (Ken 2026-10-29: "Reporting senior + office"). Live, 7 of the 9 officers who looked after careers were
-- Lieutenants acting as Element leaders, and three officers were put forward by two different superiors. As the services do it,
-- an officer has ONE reporting senior: the nearest superior over his seat who holds a command post of Task Group level or above
-- (an Element is a tactical pair, not an administrative unit) with authority above the subordinate's rank.
-- CAREERS-1: acting command uses the existing setting. The seat does not change the officer's recorded rank.
local function srank(tok) return (A.RankEffective and A.RankEffective(tok)) or "lieutenant" end
-- pure: the nearest such command over seat bid for an officer of rank number rn -> his token, his seat (nil when none)
function A.CareerSeniorSeat(st, bid, rn)
    if type(st) ~= "table" or type(st.seat) ~= "table" or not A.CorpsLayout then return nil end
    local L = A.CorpsLayout()
    local b0 = L.byId[bid]
    local cur, n = b0 and b0.parent or nil, 0
    while cur and n < 8 do
        local b, occ = L.byId[cur], st.seat[cur]
        if b and (RN[b.rank] or 0) >= RN.commander and type(occ) == "table" and occ.t then
            local rank = srank(occ.t)
            local authority = A.RankPostKey and A.RankPostKey(occ.t, rank, st) or rank
            if (RN[authority] or 0) > (tonumber(rn) or 0) then return occ.t, cur end
        end
        cur = b and b.parent or nil
        n = n + 1
    end
    return nil
end
-- pure: his reporting senior -> token, seat (nil for an officer without a seat, or with no qualified commander over him)
function A.CareerReportingSenior(st, subTok)
    local bid = type(st) == "table" and type(st.by) == "table" and st.by[subTok] or nil
    if not bid then return nil end
    return A.CareerSeniorSeat(st, bid, RN[srank(subTok)] or 1)
end
-- pure: may this superior look after this officer? both seated, on the roster, and - by the corps' rule - his reporting senior
-- (CM1), or any superior whose seat is 1..D above his (the old rule, "any")
function A.CareerMayCommand(st, supTok, subTok, D, officers)
    if type(st) ~= "table" or type(st.by) ~= "table" or not supTok or supTok == subTok then return false end
    if A.CorpsServeAs and (A.CorpsServeAs(supTok, st, A._rankRegistry) ~= "officer" or A.CorpsServeAs(subTok, st, A._rankRegistry) ~= "officer") then
        return false
    end
    local _, _, who = A.CareerCfg(st)
    -- CM2 the Fleet Career Manager: every officer with no reporting senior (the unposted too), or everyone under THE CAREER
    -- MANAGER ONLY - when that rule is in force the reporting seniors stand down
    local cm = A.CareerOfficeHolder and A.CareerOfficeHolder() or nil
    if cm and supTok == cm then
        local on = false
        for _, o in ipairs(officers or {}) do if o.token == subTok then on = true end end
        return on and (who == "cm" or A.CareerReportingSenior(st, subTok) == nil)
    end
    if who == "cm" then return false end
    local sb, ub = st.by[supTok], st.by[subTok]
    if not (sb and ub) then return false end
    if who == "senior" then
        if A.CareerReportingSenior(st, subTok) ~= supTok then return false end
    else
        local dd = A.CareerDepth(sb, ub)
        if not dd or dd < 1 or dd > (tonumber(D) or 3) then return false end
    end
    for _, o in ipairs(officers or {}) do if o.token == subTok then return true end end
    return false
end
-- pure: the officers about whom a career item is open now (CM1 "one at a time", corps-wide) -> { [token] = "advice" | "task" |
-- "promotion" | "posting" }
function A.CareerOpenItems(store)
    local out = {}
    store = type(store) == "table" and store or {}
    for tok in pairs(store.endorse or {}) do out[tok] = "promotion" end
    for _, pr in pairs(store.propose or {}) do if pr.tok then out[pr.tok] = out[pr.tok] or "posting" end end
    for tok in pairs(store.advise or {}) do out[tok] = "advice" end
    for tok in pairs(store.task or {}) do out[tok] = "task" end
    return out
end
-- pure: the rest after an item about him is settled, in game seconds
function A.CareerRestS(st) local _, _, _, r = A.CareerCfg(st); return (tonumber(r) or 0) * 3600 end
-- pure: the officers under him in reach -> { { o, bid, depth } }
function A.CareerSubordinates(st, supTok, D, officers)
    local out = {}
    for _, o in ipairs(officers or {}) do
        if A.CareerMayCommand(st, supTok, o.token, D, officers) then
            out[#out + 1] = { o = o, bid = st.by[o.token], depth = A.CareerDepth(st.by[supTok], st.by[o.token]) }
        end
    end
    return out
end
-- pure: how much an officer's career wants attention (0..100); hours = game hours since his superior last looked at him
function A.CareerPressure(proj, hours)
    if type(proj) ~= "table" or proj.top then return 0 end
    local act, other = 0, 0
    for _, it in ipairs(proj.items or {}) do
        if not it.ok then
            if it.lever == "ORDERS" or it.lever == "MISSIONS" or it.lever == "POSTING" then act = act + 1
            elseif it.lever ~= "TIME" then other = other + 1 end
        end
    end
    local p = 0
    if proj.readyIfVacant then p = 60 end
    if act > 0 then p = p + 20 * math.min(2, act) end
    if act == 1 and other == 0 then p = p + 30 end
    if p > 0 then p = p + math.min(40, 5 * math.max(0, tonumber(hours) or 0)) end
    return math.max(0, math.min(100, p))
end

local function title(r) return (A.CorpsTitle and A.CorpsTitle(r)) or tostring(r) end
local function abbr(r) return (A.CORPS_ABBR and A.CORPS_ABBR[r]) or title(r) end
local function missingText(proj)
    local t = {}
    for _, it in ipairs(proj.items or {}) do
        if not it.ok then t[#t + 1] = it.label .. ((it.prog and it.lever ~= "TIME") and (" (" .. it.prog .. ")") or "") end
    end
    return table.concat(t, "; ")
end

-- pure: has the player turned this down lately? (DISMISS is remembered: the same seat, task or recommendation is not offered again
-- until the time runs out - review finding: a dismissed proposal came back with a new comm at the next review)
local function declined(store, key, gs) return (tonumber(store.declined and store.declined[key]) or 0) > (tonumber(gs) or 0) end
local function count(t) local n = 0 for _ in pairs(t or {}) do n = n + 1 end return n end

local function sameCareerChoice(a,b)
    for _,k in ipairs({"kind","tok","rank","bid","task","verb","sector","dest","appId"}) do
        if tostring(a[k] or "")~=tostring(b[k] or "") then return false end
    end
    return (a.acting==true)==(b.acting==true)
end

-- pure: the menu for one superior -> options { { id, kind, tok, name, rank, bid, scope, acting, text } }, facts (lines), pressure
-- ctx = { st, officers, registry, honours, now (game day), mode, D, store, gs }
local promotionTarget
local passedPromotionReview

function A.CareerMenu(sup, ctx)
    local st, officers, now = ctx.st, ctx.officers or {}, tonumber(ctx.now) or 0
    local store = type(ctx.store) == "table" and ctx.store or {}
    local gs = tonumber(ctx.gs) or 0
    local L = A.CorpsLayout()
    local opts, facts, maxp = {}, {}, 0
    -- A previously selected choice is rechecked for eligibility, not whether it still wins a short-list ranking.
    local wanted=type(ctx.check)=="table" and ctx.check or nil
    local function add(o)
        if wanted then
            if sameCareerChoice(o,wanted) then o.id=wanted.id;opts[#opts+1]=o end
        elseif #opts<A.CAREER_CFG.maxOpts then o.id="O"..(#opts+1);opts[#opts+1]=o end
    end
    local supBid = st.by and st.by[sup.token]
    -- the officers under him, most in need first
    local subs = A.CareerSubordinates(st, sup.token, ctx.D, officers)
    local cmTok = A.CareerOfficeHolder and A.CareerOfficeHolder() or nil
    local isCM = cmTok ~= nil and cmTok == sup.token
    if isCM and st == A._corps and store == A._career and A.CorpsCommissionRequests
        and (not wanted or wanted.appId) then
        local r = A.CorpsCommissionRequests(sup.token, wanted and wanted.appId)[1]
        if r then
            facts[#facts+1] = tostring(r.name) .. " applied for officer training. " .. tostring(r.reviewer)
                .. " recommended the application." .. (r.reason and (" The pilot said: " .. r.reason) or "")
            add({ kind="GRANT_COMMISSION", tok=r.tok, name=r.name, appId=r.id,
                text="Authorize Lieutenant training for " .. tostring(r.name) .. "." })
            add({ kind="DECLINE_COMMISSION", tok=r.tok, name=r.name, appId=r.id,
                text="Decline " .. tostring(r.name) .. "'s application for officer training." })
            maxp = math.max(maxp, 60)
        end
    end
    local cap = A.CareerPromotionCap(st)
    if isCM and cap > 0 then
        local included = {}
        for _, sub in ipairs(subs) do included[sub.o.token] = true end
        for _, o in ipairs(officers) do
            local record = ctx.honours and ctx.honours[o.token]
            local rank = NEXT[A.CorpsRankOf(o, ctx.registry)]
            if o.token ~= sup.token and not included[o.token] and record and rank and (RN[rank] or 99) <= cap
                and A.HonoursCheck(record, rank, now, true) and promotionTarget(st, o.token, rank) then
                subs[#subs + 1] = { o = o, bid = st.by[o.token], reviewOnly = true }
            end
        end
    end
    for _, s in ipairs(subs) do
        local rk = (A.CorpsRankOf and A.CorpsRankOf(s.o, ctx.registry)) or "lieutenant"
        s.rank = rk
        s.proj = A.CareerProjection(ctx.honours and ctx.honours[s.o.token], rk, s.o, st, now)
        s.p = A.CareerPressure(s.proj, (gs - (tonumber(store.seen and store.seen[s.o.token]) or 0)) / 3600)
        if s.p > maxp then maxp = s.p end
    end
    table.sort(subs, function(a, b) return a.p > b.p end)
    local nAdv = count(store.advise)
    local open = A.CareerOpenItems(store)   -- CM1 one career item per officer, corps-wide
    local _, _, who = A.CareerCfg(st)
    for i, s in ipairs(subs) do
        if ((not wanted and i<=A.CAREER_CFG.maxSubs) or (wanted and wanted.kind~="POSTING" and wanted.tok==s.o.token)) and s.p>0 then
            local pr = s.proj
            facts[#facts + 1] = "- " .. abbr(s.rank) .. " " .. tostring(s.o.name) .. " (" .. tostring((s.bid and L.byId[s.bid] and L.byId[s.bid].scope) or "without a post") .. ", the " .. tostring(s.o.ship)
                .. "): next " .. title(pr.next) .. (pr.readyIfVacant and " - HIS RECORD MEETS THE REGULATIONS" or (". Still needs: " .. missingText(pr))) .. "."
            local en = store.endorse and store.endorse[s.o.token]
            -- #886/#887 S1 review (law-ui 4): no recommendation for an officer the Admiral barred from promotion
            local barredE = A.PersonnelBarred and A.PersonnelBarred(s.o.token, "promote", { read = true })
            if pr.readyIfVacant and not barredE and not (en and en.rank == pr.next)
                and not declined(store, "E:" .. s.o.token .. ":" .. tostring(pr.next), gs) then
                local review = cap and cap > 0 and promotionTarget(st, s.o.token, pr.next)
                if not review or not cmTok or isCM then
                    add({ kind = "ENDORSE", tok = s.o.token, name = s.o.name, rank = pr.next,
                          text = "Recommend " .. abbr(s.rank) .. " " .. tostring(s.o.name)
                              .. " for promotion to " .. title(pr.next) .. " - the record meets the regulations."
                              .. (review and " Their commanding officer decides without further approval."
                                  or " The Commander-in-Chief decides.") })
                end
            end
            -- CM1: one item at a time - an open recommendation (a promotion outranks a task) or posting proposal counts too
            local busy = (store.advise and store.advise[s.o.token]) or (store.task and store.task[s.o.token]) or open[s.o.token]
                or (tonumber(store.cool and store.cool[s.o.token]) or 0) > gs or declined(store, "T:" .. s.o.token, gs)
            -- a task is offered only for a ship that could take it now (ADVISE too: advice the ship cannot follow is noise), and
            -- ADVISE's unanswered advice is capped (review finding: it piled up below the five visible rows)
            local free = not s.reviewOnly and A.CareerShipFree(s.o, sup)
            local room = ctx.mode == "act" or nAdv < A.CAREER_CFG.maxAdvice
            local ms = (not busy and free and room) and A.CareerMissionFor(s.o, pr, st) or nil   -- CM3a the mission that moves what is missing
            if ms then
                add({ kind = "TASK", task = ms.task, verb = ms.verb, tok = s.o.token, name = s.o.name, sector = s.o.sector, dest = ms.dest,
                      text = (ms.task == "logistics") and ("Advise sending " .. abbr(s.rank) .. " " .. tostring(s.o.name) .. "'s miner on "
                              .. A.CareerTaskWords("mine_here", s.o.sector) .. " - toward " .. ms.label .. ". Your decision.")
                          or (ms.task == "front") and ("Advise posting " .. abbr(s.rank) .. " " .. tostring(s.o.name) .. "'s ship to " .. A.CareerTaskWords("patrol", ms.dest)
                              .. " - " .. tostring(ms.risk) .. " - toward " .. ms.label .. ". Your decision.") or (((ms.verb == "delegate") and ("Give " .. abbr(s.rank) .. " " .. tostring(s.o.name) .. " " .. A.CareerTaskWords(ms.verb, s.o.sector))
                              or ("Send " .. abbr(s.rank) .. " " .. tostring(s.o.name) .. "'s ship on " .. A.CareerTaskWords(ms.verb, s.o.sector)))
                          .. " - toward " .. ms.label .. ".") })
            end
        end
    end
    -- the empty seats of his command, and who could take them (unposted officers first; those who need a command most)
    local seats = 0
    -- CM2 while the office is filled the Career Manager alone proposes postings, for every vacant seat in the Fleet
    if supBid or isCM then
        local proposed = {}
        for _, pr in pairs(store.propose or {}) do proposed[pr.tok] = true end
        local vac = {}
        for id, b in pairs(L.byId) do
            local dd = A.CareerDepth(supBid, id)
            -- CM1: the seats he looks after are those he would be the reporting senior of
            local mine
            if cmTok then mine = isCM
            else
                mine = (who == "senior") and (A.CareerSeniorSeat(st, id, RN[b.rank] or 1) == sup.token)
                    or (who ~= "senior" and dd and dd >= 1 and dd <= (tonumber(ctx.D) or 3))
            end
            if (not wanted or (wanted.kind=="POSTING" and wanted.bid==id)) and mine
                and A.CorpsState(st,id)=="vacant" and not (store.propose and store.propose[id]) then vac[#vac+1]=id end
        end
        table.sort(vac, function(a, b) return (RN[L.byId[a].rank] or 0) > (RN[L.byId[b].rank] or 0) or (RN[L.byId[a].rank] == RN[L.byId[b].rank] and a < b) end)
        for _, id in ipairs(vac) do
            if seats >= A.CAREER_CFG.maxSeats then break end
            local cands = A.CorpsCandidates and A.CorpsCandidates(st, id, officers, ctx.registry) or {}
            local pool = {}
            for _, c in ipairs(cands) do
                -- CM1: an officer with a career task or advice open is not posted meanwhile
                if (not wanted or wanted.tok==c.o.token) and not (st.by and st.by[c.o.token]) and not proposed[c.o.token] and not declined(store, "P:" .. id .. ":" .. c.o.token, gs)
                   and not (open[c.o.token] == "task" or open[c.o.token] == "advice") and (tonumber(store.cool and store.cool[c.o.token]) or 0) <= gs then
                    local proj = A.CareerProjection(ctx.honours and ctx.honours[c.o.token], c.rank, c.o, st, now)
                    local needs = false
                    for _, it in ipairs(proj.items or {}) do if not it.ok and it.lever == "POSTING" then needs = true end end
                    pool[#pool + 1] = { c = c, needs = needs, skill = tonumber(c.o.skills and c.o.skills.combined) or 0 }
                end
            end
            table.sort(pool, function(a, b) if a.needs ~= b.needs then return a.needs end return a.skill > b.skill end)
            if #pool > 0 then
                seats = seats + 1
                maxp = math.max(maxp, 60)
                local b = L.byId[id]
                facts[#facts + 1] = "- OPEN SEAT " .. tostring(b.scope) .. " (needs a " .. title(b.rank) .. "): " .. #pool .. " officer" .. ((#pool == 1) and "" or "s") .. " without a post could take it."
                for k = 1, math.min(2, #pool) do
                    local c = pool[k].c
                    add({ kind = "POSTING", tok = c.o.token, name = c.o.name, rank = c.rank, bid = id, scope = b.scope, acting = c.acting,
                          text = "Propose " .. abbr(c.rank) .. " " .. tostring(c.o.name) .. " for " .. tostring(b.scope) .. (c.acting and (" (as acting " .. title(b.rank) .. ")") or "")
                              .. (pool[k].needs and " - it gives him the command his next rank needs." or ".") })
                end
            end
        end
    end
    return opts, facts, maxp
end

-- pure: the question (facts only; a closed list; JSON)
function A.CareerPrompt(sup, supScope, opts, facts, temper, maxPicks)
    local multi=(tonumber(maxPicks) or 1)>1
    local L = {}
    local trainingDecision = false
    for _, o in ipairs(opts) do
        L[#L + 1] = o.id .. ": " .. o.text
        if o.appId then trainingDecision = true end
    end
    return "You are " .. tostring(sup.title or "") .. " " .. tostring(sup.name) .. ", commanding " .. tostring(supScope) .. " in the Admiral's fleet."
        .. (temper and temper ~= "" and (" " .. temper) or "")
        .. " Part of your duty is the careers of the officers under you: what each still needs for the next rank, and who should hold"
        .. " the empty seats of your command.\nTHE FACTS (do not add others):\n" .. table.concat(facts, "\n")
        .. (multi and ("\nWHAT YOU CAN DO NOW (choose UP TO "..maxPicks.." ids for different officers and different empty posts, or WAIT):\n")
            or "\nWHAT YOU CAN DO NOW (choose ONE id, or WAIT):\n") .. table.concat(L, "\n") .. "\nWAIT: nothing for now."
        .. (trainingDecision and "\nYou decide the listed training application. Approval authorizes a course. The pilot earns the commission on graduation."
            or "\nThis round only proposes or recommends. The authority named in the option decides.")
        .. (multi and '\nAnswer ONLY with JSON: {"choices":[{"option":"<one id from the list>","reason":"<one sentence, in your own voice, from the facts>"}]}. Use fewer choices or {"option":"WAIT","reason":"<one sentence from the facts>"} if nothing else is warranted.'
            or '\nAnswer ONLY with JSON: {"option":"<one id from the list, or WAIT>","reason":"<one sentence, in your own voice, from the facts>"}')
end

-- pure: one JSON string value, escapes read (review finding: '"([^"]*)"' cut a reason at its first \" and showed raw unicode escapes in comms)
local function jstr(t, key)
    local i = t:match('"' .. key .. '"%s*:%s*"()')
    if not i then return nil end
    local out = {}
    while i <= #t do
        local c = t:sub(i, i)
        if c == '"' then return table.concat(out) end
        if c == "\\" then
            local n = t:sub(i + 1, i + 1)
            if n == "u" then
                local cp = tonumber(t:sub(i + 2, i + 5), 16) or 0
                out[#out + 1] = (cp >= 32 and cp < 127) and string.char(cp) or ((cp == 0x2018 or cp == 0x2019) and "'")
                    or ((cp == 0x201C or cp == 0x201D) and '"') or ((cp == 0x2013 or cp == 0x2014) and "-") or ""
                i = i + 6
            else
                out[#out + 1] = (n == "n" or n == "r" or n == "t") and " " or n
                i = i + 2
            end
        else
            out[#out + 1] = c
            i = i + 1
        end
    end
    return nil
end
-- pure: the answer, checked against the menu -> { opt = option | "WAIT", reason } | nil
function A.CareerAnswer(raw, opts)
    local t = tostring(raw or "")
    local dec = A.DecodeJsonLoose and A.DecodeJsonLoose(t) or nil
    local id = (type(dec) == "table" and type(dec.option) == "string") and dec.option or jstr(t, "option")
    local rawReason = (type(dec) == "table" and type(dec.reason) == "string") and dec.reason or jstr(t, "reason")
    local reason = (rawReason or ""):gsub("%s+", " ")
    if not id then return nil end
    id = id:gsub("^%s+", ""):gsub("%s+$", ""):upper()
    reason = reason:gsub("^%s+", ""):gsub("%s+$", "")
    if #reason < A.CAREER_CFG.minReason then return nil end
    if id == "WAIT" then return { opt = "WAIT", reason = reason:sub(1, 300) } end
    for _, o in ipairs(opts or {}) do if o.id == id then return { opt = o, reason = reason:sub(1, 300) } end end
    return nil
end

-- CODEX CM-PACE: decode the whole batch; payloads may select only the original closed-menu objects.
function A.CareerAnswers(raw,opts,limit)
    limit=math.max(1,math.min(5,tonumber(limit) or 1))
    if limit==1 then local one=A.CareerAnswer(raw,opts);return one and {one} or nil end
    local dec, repaired
    if A.DecodeJsonLoose then dec, repaired = A.DecodeJsonLoose(raw) end
    local obj = (type(dec) == "table" and not repaired) and dec or (A.DecodeJsonObject and A.DecodeJsonObject(raw))
    if type(obj)~="table" then return nil end
    local picks=type(obj.choices)=="table" and obj.choices or {obj}
    local byId={};for _,o in ipairs(opts or {}) do byId[o.id]=o end
    local out,seen,people,posts={}, {},{},{}
    local wait
    for i=1,math.min(16,#picks) do
        local p=picks[i]
        if type(p)=="table" and type(p.option)=="string" and type(p.reason)=="string" then
            local id=p.option:match("^%s*(.-)%s*$"):upper()
            local reason=p.reason:gsub("%s+"," "):match("^%s*(.-)%s*$")
            if #reason>=A.CAREER_CFG.minReason then
                local o=byId[id]
                if id=="WAIT" then wait=reason:sub(1,300)
                elseif o and type(o.tok)=="string" and o.tok~="" and (o.kind=="TASK" or o.kind=="ENDORSE"
                    or ((o.kind=="GRANT_COMMISSION" or o.kind=="DECLINE_COMMISSION") and type(o.appId)=="string" and o.appId~="")
                    or (o.kind=="POSTING" and type(o.bid)=="string" and o.bid~=""))
                    and not seen[id] and not people[o.tok] and not (o.kind=="POSTING" and posts[o.bid]) then
                    out[#out+1]={opt=o,reason=reason:sub(1,300)};seen[id]=true;people[o.tok]=true
                    if o.kind=="POSTING" then posts[o.bid]=true end
                    if #out>=limit then break end
                end
            end
        end
    end
    if #out>0 then return out end
    return wait and {{opt="WAIT",reason=wait}} or nil
end

-- END CODEX CM-PACE

-- pure: one line in the corps log; CAREER lines are kept to the newest few so they never push out the posting, loss and
-- confirmation history other systems read (review finding: the repair's evidence fell off a 40-entry log full of CAREER lines)
function A.CareerLog(st, day, who, what)
    st.log = st.log or {}
    table.insert(st.log, 1, { d = day, what = "CAREER " .. what, who = who })
    local n = 0
    for i = 1, #st.log do
        local e = st.log[i]
        if e and tostring(e.what):find("^CAREER ") then n = n + 1; if n > A.CAREER_CFG.maxLog then e.drop = true end end
    end
    local keep = {}
    for _, e in ipairs(st.log) do if not e.drop then keep[#keep + 1] = e end end
    st.log = keep
    while #st.log > 40 do table.remove(st.log) end
end

-- Record a decision in the store and the corps log -> the comm to send (nil = none)
-- A proposal or a recommendation travels as a letter: it is on the board, and in the log, only once the letter is delivered
-- (dl = false until AIChat.comms_delivered; comms are a resource - review finding: the board showed an out-of-range officer's
-- proposal before his held comm had arrived)
function A.CareerApply(store, st, sup, ans, gs, day, mode)
    store.propose, store.endorse, store.advise, store.seen = store.propose or {}, store.endorse or {}, store.advise or {}, store.seen or {}
    local o = ans.opt
    if o == "WAIT" then return nil end
    if o.kind == "GRANT_COMMISSION" or o.kind == "DECLINE_COMMISSION" then
        if st == A._corps and store == A._career and sup.token and A.CorpsCommissionDecide
            and A.CorpsCommissionDecide(o.appId, o.kind == "GRANT_COMMISSION", sup.token, ans.reason) then
            store.seen[o.tok] = gs
            local action = o.kind == "GRANT_COMMISSION" and "authorizes officer training for " or "declines officer training for "
            A.CareerLog(st, day, sup.name, action .. tostring(o.name) .. ".")
        end
        return nil
    end
    store.seen[o.tok] = gs
    if o.kind == "POSTING" then
        local ck = "P:" .. tostring(o.bid) .. ":" .. tostring(o.tok) .. ":" .. tostring(gs)
        store.propose[o.bid] = { tok = o.tok, n = o.name, rank = o.rank, acting = o.acting and true or nil, scope = o.scope, by = sup.name, byT = sup.token,
                                 reason = ans.reason, d = day, made = gs, ck = ck, dl = false,
                                 lg = "proposes " .. tostring(o.name) .. " for " .. tostring(o.scope) .. "." }
        return { ckey = ck, title = "POSTING - " .. tostring(o.scope), body = tostring(sup.name) .. " proposes " .. tostring(o.name) .. " for " .. tostring(o.scope)
            .. (o.acting and " as acting." or ".") .. " " .. ans.reason .. "\nConfirm in the Officer Corps - the decision is yours." }
    elseif o.kind == "ENDORSE" then
        local ck = "E:" .. tostring(o.tok) .. ":" .. tostring(gs)
        store.endorse[o.tok] = { rank = o.rank, by = sup.name, byT = sup.token, reason = ans.reason, d = day, made = gs, ck = ck, dl = false,
                                 lg = "recommends " .. tostring(o.name) .. " for " .. title(o.rank) .. "." }
        -- CM1 a promotion outranks a career task: advice about him is withdrawn (a task already under way runs on)
        if store.advise[o.tok] then store.advise[o.tok] = nil; log("advice for " .. tostring(o.name) .. " withdrawn - his promotion comes first") end
        if store == A._career and st == A._corps and A._tuneLoaded == true and promotionTarget(st, o.tok, o.rank) then
            local entry = store.endorse[o.tok]
            entry.reviewState, entry.dl = "pending", nil
            A.CareerLog(st, day, sup.name, "puts " .. tostring(o.name) .. " up for the commanding officer's promotion review.")
            return nil
        end
        return { ckey = ck, title = "PROMOTION - " .. tostring(o.name), body = tostring(sup.name) .. " recommends " .. tostring(o.name) .. " for promotion to " .. title(o.rank)
            .. ". " .. ans.reason .. "\nPromotion is given in person." }
    elseif o.kind == "TASK" and mode == "act" and o.task ~= "front" and o.task ~= "logistics" then   -- CM3b/CM3c always advice
        store.task = store.task or {}
        store.task[o.tok] = { task = o.task, verb = o.verb or "explore", sector = o.sector, by = sup.name, byT = sup.token, reason = ans.reason, d = day,
                              n = o.name, state = "pending", made = gs }
        A.CareerLog(st, day, sup.name, "orders " .. tostring(o.name) .. " on " .. A.CareerTaskWords(o.verb, o.dest or o.sector) .. ".")
        return nil
    elseif o.kind == "TASK" then
        store.advise[o.tok] = { task = o.task, verb = o.verb, sector = o.sector, dest = o.dest, by = sup.name, byT = sup.token, reason = ans.reason, d = day, n = o.name, made = gs }
        A.CareerLog(st, day, sup.name, "would send " .. tostring(o.name) .. " on " .. A.CareerTaskWords(o.verb, o.dest or o.sector) .. ".")
        return nil   -- advice waits in the Orders of the Day; it does not ring
    end
    return nil
end
-- pure: a letter arrived (or was lost with its ship) -> true when it was one of ours
function A.CareerLetter(store, st, key, lost, day)
    for _, m in ipairs({ "propose", "endorse" }) do
        for k, e in pairs(store[m] or {}) do
            if e.ck == key then
                if lost then store[m][k] = nil
                else
                    e.dl = nil
                    if e.lg and type(st) == "table" then A.CareerLog(st, day, e.by, e.lg); e.lg = nil end
                end
                return true
            end
        end
    end
    return false
end

-- ==================================================================== SLICE C - ACT: the superior's order, and how it ends
A.CAREER_TASK = { minutes = 30, grace = 600, pendingMax = 7200, coolDone = 7200, coolFail = 14400, hullMin = 70, lostWin = 600,
                  reconMinutes = 70,
                  opMinutes = 30, opWait = 7200 }   -- CM3a: the two-hour timer covers admission, not the admitted mandate   -- #878e a recon is answered by Recon_watch within its hour (+ grace)
-- at rest: the census's house idle flag (no order, or Wait as its own default order). A player's Hold position / Move to / Dock and
-- wait is HIS order, not rest (review finding: MoveWait and DockAndWait counted as idle, and the supersede cancelled his queue).
-- This table is only the fallback for a census row without the flag.
local IDLE = { [""] = true, Wait = true }
-- the engine's skill floor for Explore (vanilla order.move.recon.explore: 60); MD refuses the step below it (#515)
function A.CareerSkillFloor() return tonumber(A.OrderRequiredSkill and A.OrderRequiredSkill("Explore")) or 60 end
-- #878e pure: which reconnaissance this pilot can fly. A pilot good enough to explore sweeps his own sector (Explore); below the
-- floor he flies to the NEXT sector over and reports what is there (the mod's recon verb: MoveWait, no skill floor; answered by
-- Recon_watch on arrival). Both count toward the regulations' recon - neither is a renamed errand. (Live: every junior in Ken's
-- save sat at combined skill 0-40, so the recon path never moved.)
function A.CareerTaskVerb(o)
    local sk = tonumber(type(o) == "table" and o.skills and o.skills.combined) or 0
    return (sk >= A.CareerSkillFloor()) and "explore" or "recon"
end
-- pure: what the task is, in words
function A.CareerTaskWords(verb, sector)
    if verb == "recon" then return "reconnaissance of the next sector over" end
    if verb == "mine_here" then return "a mining run in " .. tostring(sector or "his sector") .. " (one hold; nothing bought or sold)" end   -- CM3c
    if verb == "patrol" then return "a patrol of the front at " .. tostring(sector or "the front") .. " for " .. A.CAREER_TASK.minutes .. " minutes" end
    if verb == "delegate" then return "an operation: hold and patrol " .. tostring(sector or "his sector") .. " with his ships for " .. A.CAREER_TASK.opMinutes .. " minutes" end
    return "a reconnaissance sweep of " .. tostring(sector or "his sector")
end
-- pure: why his superior may NOT send this ship anywhere -> reason | nil (free)
function A.CareerWhyNotFree(o, sup)
    if type(o) ~= "table" then return "he is not on the roster" end
    if o.pt then return "you tasked that ship yourself" end
    if sup and o.id and sup.id and o.id == sup.id then return "it is his commander's own ship" end
    if (tonumber(o.hull) or 100) < A.CAREER_TASK.hullMin then return "the hull is under " .. A.CAREER_TASK.hullMin .. "%" end
    if o.state == "transit" then return "the ship is on a highway" end
    local idle
    if o.idle ~= nil then idle = (o.idle == true) else idle = IDLE[tostring(o.order or "")] == true end
    if not idle then return "the ship is under orders (" .. tostring((o.order and o.order ~= "") and o.order or "busy") .. ")" end
    return nil
end
function A.CareerShipFree(o, sup) return not (o and A.UpkeepHeld and A.UpkeepHeld(o.id)) and A.CareerWhyNotFree(o, sup) == nil end
-- SPEC-CAREER-02 CM3a (Ken 2026-10-29 K3: "Recon, Operations, Logistics, Front advice"). Live, every one of ~19 career tasks was
-- recon: the menu offered a task only when "recon" was in the gap's text, so an officer short of a decoration or of logistics got
-- recon or nothing. The mission offered is now the one that moves what is MISSING: an officer who commands ships (not a fighter -
-- a fighter takes orders, not a mandate) and lacks a personal decoration (his first, or another) is given an OPERATION - a
-- one-phase mission from his reporting senior, made his mandate by MD's Career_operation and completed through his own plan
-- review (the MISSION COMPLETE path pays a merit and the Achievement Medal); a recon gap gets recon, as before. Logistics waits for
-- Ken (CM3-Q1: the only runs that count are trade runs, and they spend your money - an officer never spends); front advice has
-- its own reconcile. SETTINGS MILITARY > CAREERS "Career missions: operations" (ON; OFF = recon only, as before).
function A.CareerOpsOn(st)
    st = st or A._corps
    local c = type(st) == "table" and type(st.career) == "table" and st.career or {}
    if c.ops ~= nil then return c.ops ~= false end
    return A.CAREER_CFG.ops ~= false
end
function A.CareerSetOps(v)
    local st = A._corps
    if type(st) ~= "table" then return end
    st.career = type(st.career) == "table" and st.career or {}
    st.career.ops = (v ~= false and v ~= "off") and true or false
    if A.CorpsSave then A.CorpsSave() end
    log("career missions: operations " .. (st.career.ops and "ON" or "OFF"))
end
-- pure: the mission for this officer's gap -> { task, verb, label } | nil
function A.CareerMissionFor(o, pr, st)
    if type(o) ~= "table" or type(pr) ~= "table" then return nil end
    local commands = (tonumber(o.subs) or 0) > 0 and tostring(o.cls or "") ~= "S"
    for _, it in ipairs(pr.items or {}) do
        if not it.ok and it.lever == "ORDERS" then
            if (it.kind == "first" or it.kind == "awards") and commands and A.CareerOpsOn(st) then
                return { task = "operation", verb = "delegate", label = it.label }
            end
            -- SPEC-CAREER-02 CM3c (Ken DEC-57): an idle MINER short of logistics gets a mining run - MiningPlayer is ONE run that
            -- ends FINISHED (it counts toward the MSM and the Logistics device) and spends nothing. Always advice you confirm. A
            -- trade run is never offered: it buys with your money, and officers never spend.
            if o.purpose == "mine" and (it.prog or ""):find("logistics", 1, true) and A.CareerLogiOn(st) then
                return { task = "logistics", verb = "mine_here", label = it.label }
            end
            if (it.prog or ""):find("recon", 1, true) then
                return { task = "recon", verb = A.CareerTaskVerb(o), label = it.label }   -- #878e by the pilot's skill
            end
            if (it.kind == "first" or it.kind == "awards") and A.CareerFrontOn(st) then   -- CM3b a decoration he can fight for
                local f = A.CareerFront(type(A._battles) == "table" and A._battles.list or {}, (A.GameSeconds and A.GameSeconds()) or 0, 24)
                if f then
                    return { task = "front", verb = "patrol", label = it.label, dest = f.sec,
                             risk = f.n .. " battle" .. ((f.n == 1) and "" or "s") .. " there in the last day; " .. A.CareerFoeName(f.foe) .. " lost " .. f.theirs
                                 .. ", we lost " .. f.ours }
                end
            end
        end
    end
    return nil
end
-- SPEC-CAREER-02 CM3b (Ken K3: front advice). Where the player's officers could fight for a decoration: aic_fronts is AI against
-- AI only (the player, the Xenon and the Kha'ak sit at no council), so the source is aic_battles - closed battles with each side's
-- losses, the player's and the Xenon's included. The front is the sector of the most battles in the last day where a side hostile
-- to the player fought (the Xenon, the Kha'ak, or a realm at war with him); the risk is the engine's numbers. Always ADVICE: the
-- player decides, and CONFIRM sends a 30-minute patrol there. SETTINGS MILITARY > CAREERS "Career missions: front advice".
-- SPEC-CAREER-02 CM3c (Ken DEC-57): a logistics mission is ADVICE you CONFIRM; OFF = never offered. Kept with the corps (per save).
function A.CareerLogiOn(st)
    st = st or A._corps
    local c = type(st) == "table" and type(st.career) == "table" and st.career or {}
    if c.logi ~= nil then return c.logi ~= false end
    return A.CAREER_CFG.logi ~= false
end
function A.CareerSetLogi(v)
    local st = A._corps
    if type(st) ~= "table" then return end
    st.career = type(st.career) == "table" and st.career or {}
    st.career.logi = (v ~= false and v ~= "off") and true or false
    if A.CorpsSave then A.CorpsSave() end
    log("career missions: logistics " .. (st.career.logi and "ADVICE" or "OFF"))
end
function A.CareerFrontOn(st)
    st = st or A._corps
    local c = type(st) == "table" and type(st.career) == "table" and st.career or {}
    if c.front ~= nil then return c.front ~= false end
    return A.CAREER_CFG.front ~= false
end
function A.CareerSetFront(v)
    local st = A._corps
    if type(st) ~= "table" then return end
    st.career = type(st.career) == "table" and st.career or {}
    st.career.front = (v ~= false and v ~= "off") and true or false
    if A.CorpsSave then A.CorpsSave() end
    log("career missions: front advice " .. (st.career.front and "ON" or "OFF"))
end
local ALWAYS_HOSTILE = { xenon = true, khaak = true }
local function hostileToPlayer(f)
    f = tostring(f or ""):lower()
    if ALWAYS_HOSTILE[f] then return true end
    local pic = type(A._strat) == "table" and A._strat[f] or nil
    return type(pic) == "table" and tonumber(pic.relp) ~= nil and tonumber(pic.relp) <= ((A.REL and A.REL.WAR) or -0.1)
end
function A.CareerFoeName(f)
    local n = A.FactionName and A.FactionName(f)
    return (n and n ~= "") and tostring(n) or ((tostring(f) == "xenon") and "the Xenon" or ((tostring(f) == "khaak") and "the Kha'ak" or tostring(f)))
end
-- pure: the battles list, the game clock (seconds), the window (hours) -> { sec, n, foe, theirs, ours, t } | nil
function A.CareerFront(list, now, maxH)
    local per = {}
    for _, b in ipairs(type(list) == "table" and list or {}) do
        local h = ((tonumber(now) or 0) - (tonumber(type(b) == "table" and b.t) or -1e12)) / 3600
        if type(b) == "table" and tostring(b.sec or "") ~= "" and h >= 0 and h <= (tonumber(maxH) or 24) then
            local foe
            for f in pairs(type(b.lost) == "table" and b.lost or {}) do if f ~= "player" and hostileToPlayer(f) then foe = foe or f end end
            for f in pairs(type(b.kill) == "table" and b.kill or {}) do if f ~= "player" and hostileToPlayer(f) then foe = foe or f end end
            if foe then
                local e = per[b.sec] or { sec = b.sec, n = 0, foe = foe, theirs = 0, ours = 0, t = 0 }
                e.n = e.n + 1
                e.theirs = e.theirs + (tonumber(b.lost[foe]) or 0)
                e.ours = e.ours + (tonumber(type(b.lost) == "table" and b.lost.player) or 0)
                e.t = math.max(e.t, tonumber(b.t) or 0)
                per[b.sec] = e
            end
        end
    end
    local best
    for _, e in pairs(per) do if not best or e.n > best.n or (e.n == best.n and e.t > best.t) then best = e end end
    return best
end
-- pure: the operation as his mission (one phase; his plan review decides when it is done; no wire separators)
function A.CareerMissionText(t, o, sup)
    local sec = tostring((type(t) == "table" and t.sector) or (type(o) == "table" and o.sector) or "your sector")
    local s = "CAREER OPERATION from " .. tostring(type(sup) == "table" and sup.name or "your commander") .. ": hold and patrol " .. sec
        .. " with your ships for " .. A.CAREER_TASK.opMinutes .. " minutes, engaging any hostile that enters it. PHASE 1 [active]: patrol "
        .. sec .. " - done when " .. A.CAREER_TASK.opMinutes .. " minutes have passed with the sector held and your ships intact."
    return (s:gsub("[|=]", "/"))
end
-- pure: can these two officers speak (the comms setting binds officers as it binds the player)
--   mode 0 OFF: always; 1 ON / 2 SATELLITE: in the same sector (SATELLITE's coverage between officers is not tracked yet)
function A.CareerInComms(mode, a, b)
    mode = tonumber(mode) or 0
    if mode == 0 then return true end
    return type(a) == "table" and type(b) == "table" and a.sector ~= nil and a.sector ~= "" and a.sector == b.sector
end
-- pure: the order payload for a recon sweep (the shared order builder; the ship's own id addresses it; never the player's tag).
-- career = 1: MD checks the LIVE ship again at dispatch (the roster is up to 10 min old) and shows no "Order set acknowledged" popup.
function A.CareerTaskPayload(t, o)
    if not (A.BuildOrderPayload and o and o.id) then return nil end
    local verb = (type(t) == "table" and t.verb) or A.CareerTaskVerb(o)
    local p
    if verb == "patrol" then   -- CM3b a patrol of the front (his own ship; until = minutes, so it ends FINISHED)
        if not (type(t) == "table" and t.dest) then return nil end
        p = A.BuildOrderPayload({ { verb = "patrol", sector = t.dest, ["until"] = A.CAREER_TASK.minutes } }, o.id)
    elseif verb == "mine_here" then   -- CM3c one mining run in his own sector; MD gives the hull's default ware (#476)
        p = A.BuildOrderPayload({ { verb = "mine_here", sector = o.sector } }, o.id)
    elseif verb == "recon" then
        -- #878e no sector named: MD sends him through a KNOWN gate to the next sector over (Lua has no adjacency)
        p = A.BuildOrderPayload({ { verb = "recon", sector = "" } }, o.id)
    else
        p = A.BuildOrderPayload({ { verb = "explore", sector = o.sector, ["until"] = A.CAREER_TASK.minutes } }, o.id)
    end
    if type(p) == "table" then p.career = 1 end
    return p
end
-- pure: an order-end receipt for a task -> new state (DONE / FAILED) | nil
-- (an order the engine refused never ends - it never began: that answer comes as AIChat.order_outcome, CareerOnOutcome)
function A.CareerTaskEnd(line, t, o)
    local v, id, k = tostring(line or ""):match("step %d+ ([%w_]+) to ([%w%-]+): (%u+)")
    if not v or not (t and o and id == o.id and v == t.verb) then return nil end
    if k == "FINISHED" or k == "COMPLETED" then return "DONE" end
    if k == "REPLACED" then return "SUPERSEDED" end
    return "FAILED"
end
local function finish(store, tok, state, why)
    local t = store.task and store.task[tok]
    if not t then return end
    store.hist = store.hist or {}
    store.hist[tok] = store.hist[tok] or {}
    -- the ship, who ordered it and when it ended are kept: a loss reported a moment after the order's own end is still this task's
    table.insert(store.hist[tok], 1, { task = t.task, verb = t.verb, sector = t.dest or t.sector, by = t.by, byT = t.byT, n = t.n, ship = t.ship, sent = t.sent ~= nil, job = t.job, mid = t.mid, issued = tonumber(t.sent),
                                       state = state, why = why, d = (A.GameDay and A.GameDay()) or 0, at = gsNow() })
    while #store.hist[tok] > 3 do table.remove(store.hist[tok]) end
    store.cool = store.cool or {}
    store.cool[tok] = gsNow() + math.max((state == "DONE") and A.CAREER_TASK.coolDone or A.CAREER_TASK.coolFail, A.CareerRestS())   -- CM1 rest
    store.task[tok] = nil
    log("TASK " .. tostring(t.n) .. " " .. state .. (why and (" - " .. why) or ""))
end
-- #886/#887 S1 (Personnel Core v2 4.9): a relief ends HIS career task (RELIEVED) and every task he ordered for his officers
-- (RECALLED, "his commander was relieved"); neither is a failure, and a later loss of that ship is never laid on him (EC18)
function A.CareerOnRelieved(tok, why)
    local store = A._career
    if type(store) ~= "table" then if A.CareerEnsure then A.CareerEnsure(function() pcall(A.CareerOnRelieved, tok, why) end) end return 0 end
    local n = 0
    if store.task and store.task[tok] then finish(store, tok, "RELIEVED", why or "relieved of his post"); n = n + 1 end
    local by = {}
    for t, x in pairs(store.task or {}) do if x.byT == tok then by[#by + 1] = t end end
    table.sort(by)
    for _, t in ipairs(by) do finish(store, t, "RECALLED", "his commander was relieved"); n = n + 1 end
    -- #103: a relieved officer leaves no proposals, task advice or unreviewed recommendations in the Orders of the Day
    local isCM = (A.CareerOfficeHolder and A.CareerOfficeHolder() == tok) or false
    if not isCM then
        for bid, pr in pairs(store.propose or {}) do
            if pr.byT == tok then store.propose[bid] = nil; n = n + 1 end
        end
        for t, a in pairs(store.advise or {}) do
            if a.byT == tok then store.advise[t] = nil; n = n + 1 end
        end
        for t, e in pairs(store.endorse or {}) do
            if e.byT == tok and not (type(e.review) == "table" and passedPromotionReview and passedPromotionReview(e.review)) then
                store.endorse[t] = nil; n = n + 1
            end
        end
    end
    local aOwn = store.advise and store.advise[tok]
    if aOwn and aOwn.byT and type(A._corps) == "table" and not (A._corps.by and A._corps.by[tok])
       and not (A.CareerOfficeHolder and A.CareerOfficeHolder() == aOwn.byT) then
        store.advise[tok] = nil; n = n + 1
    end
    if n > 0 and A.CareerSave then A.CareerSave() end
    return n
end
local function rosterRow(tok)
    for _, x in ipairs(A._corpsOfficers or {}) do if x.token == tok then return x end end
end
-- CM1: the native queue owner reports the pilot and ship after an accepted player replacement.
function A.CareerOnPlayerOrder(tok, ship, at)
    if not tok or not ship or ship == "" or not at then return false end
    local store = A._career
    if type(store) ~= "table" then
        A.CareerEnsure(function() A.CareerOnPlayerOrder(tok, ship, at) end)
        return false
    end
    local t = store.task and store.task[tok]
    local o = rosterRow(tok)
    local assignedHere = o and o.id == ship
    local hit = false
    -- Once admitted, a career operation can end only through its own mandate.
    if t and (t.verb ~= "delegate" or t.state == "pending")
        and (t.ship == ship or (t.state == "pending" and not t.ship and assignedHere))
        and (tonumber(t.sent or t.made) or math.huge) <= at then
        finish(store, tok, "SUPERSEDED", "the Admiral's order superseded his assignment")
        hit = true
    end
    local advice = store.advise and store.advise[tok]
    if advice and assignedHere and (tonumber(advice.made) or math.huge) <= at then
        store.advise[tok] = nil
        store.cool = store.cool or {}
        store.cool[tok] = math.max(tonumber(store.cool[tok]) or 0, gsNow() + A.CareerRestS())
        log("advice for " .. tostring(advice.n or tok) .. " withdrawn - the Admiral's order superseded it")
        hit = true
    end
    if hit then A.CareerSave() end
    return hit
end
function A.CareerOnRetask(param)
    local ship, seed, stamp = tostring(param or ""):match("^id=([^|]+)|seed=(%-?%d+)|at=([^|]+)$")
    if not ship then return false end
    local at = tonumber(stamp)
    if not at or at ~= at or at < 0 or at == math.huge then return false end
    return A.CareerOnPlayerOrder("npc" .. seed:gsub("^%-", "m"), ship, at)
end
-- batch106: a finite native order's clock can start after travel. Its deadline asks the exact existing watch;
-- it cannot erase the task or turn missing evidence into a failure. Recon and operation retain their dedicated owners.
local WATCHED_TASK = { patrol = true, explore = true, mine_here = true }
local function watchKey(tok, t)
    return "career:" .. tostring(t.ship or "") .. ":" .. tostring(t.sent or t.made or 0) .. ":" .. tostring(tok)
end
local function operationSeed(tok)
    local seed = tostring(tok):match("^npc(m?%d+)$")
    return seed and seed:gsub("^m", "-") or ""
end
local function watchOperation(tok, t, gs)
    if not t.job then t.job, t.legacyOp = watchKey(tok, t), true end
    local plan = t.legacyOp and t.sector and t.by and A.CareerMissionText(t, nil, { name = t.by }) or ""
    t.nextProbe = gs + 600
    pcall(function()
        AddUITriggeredEvent("ai_influence", "career_op_watch", {
            id = t.ship, key = t.job, mid = t.mid or "", seed = operationSeed(tok),
            from = t.via or "", issued = tonumber(t.sent) or 0, plan = plan
        })
    end)
end
function A.CareerWatchAsk(tok, t)
    if not (type(t) == "table" and WATCHED_TASK[t.verb] and t.ship and tonumber(t.sent)) then return false end
    if not t.job then t.job, t.legacy = watchKey(tok, t), true end
    t.nextProbe = gsNow() + 60
    local ok = pcall(function()
        AddUITriggeredEvent("ai_influence", "career_watch", { id = t.ship, key = t.job, verb = t.verb,
            issued = tonumber(t.sent), legacy = t.legacy and 1 or 0, inspect = 0 })
    end)
    return ok
end
function A.CareerOnWatch(param)
    local q = {}
    for pair in tostring(param or ""):gmatch("([^|]+)") do local k, v = pair:match("^([^=]+)=(.*)$"); if k then q[k] = v end end
    if q.inspect == "1" then log("WATCH INSPECT " .. tostring(q.id) .. " " .. tostring(q.state) .. " count=" .. tostring(q.count)); return end
    local store = A._career
    if type(store) ~= "table" then A.CareerEnsure(function() pcall(A.CareerOnWatch, param) end); return end
    for tok, t in pairs(store.task or {}) do
        if WATCHED_TASK[t.verb] and t.ship == q.id and t.job and t.job == q.key then
            local gs = gsNow()
            if q.state == "LIVE" then
                t.state, t.unconfirmed, t.legacy, t.missedAt = "running", nil, nil, nil
                t["until"] = math.max(tonumber(t["until"]) or gs, gs + 600)
            elseif q.state == "MISSING" and tonumber(t.missedAt) then
                -- CLAUDE (#182 Step 1 A12, 2026-12-01): the order was already missing at the last check and its grace has run - it
                -- ends like an unwatched task with no end receipt, instead of pushing its own deadline back forever
                finish(store, tok, "EXPIRED", "the order is no longer on the ship and no end receipt came")
                if A.CareerSave then A.CareerSave() end
                return tok
            elseif q.state == "MISSING" or q.state == "AMBIGUOUS" then
                t.unconfirmed = true; t["until"] = gs + 600
                if q.state == "MISSING" then t.missedAt = gs end
            else return end
            t.nextProbe = gs + 600
            log("TASK " .. tostring(t.n) .. " watch " .. q.state .. " - " .. tostring(t.ship))
            if A.CareerSave then A.CareerSave() end
            return tok
        end
    end
end
local function matchesTaskReceipt(t, p)
    local k, issued = tostring(p.careerkey or ""), tonumber(p.issued)
    if t.job then
        if k == t.job then return true end
        return t.legacy == true and k == "" and issued ~= nil and math.abs(issued - (tonumber(t.sent) or -1e9)) <= 5
    end
    -- Old active tasks may receive an end before their first status query binds the legacy watch.
    return k == "" and (issued == nil or math.abs(issued - (tonumber(t.sent) or -1e9)) <= 5)
end
if RegisterEvent then RegisterEvent("AIChat.career_watch", function(_, p) pcall(A.CareerOnWatch, p) end) end
-- live: send pending work; accepted native orders settle through their own exact lifecycle.

-- Runs in every mode (OFF and ADVISE cancel what their superiors had pending; what is under way still ends or expires).
function A.CareerSendPending()
    local store = A._career
    if type(store) ~= "table" or type(store.task) ~= "table" or type(A._corps) ~= "table" then return end
    local gs = gsNow()
    local mode = tonumber(A.RANGE_MODE) or 0
    local cmode, D = A.CareerCfg(A._corps)
    local dirty = false
    for tok, t in pairs(store.task) do
        local o, sup = rosterRow(tok), rosterRow(t.byT)
        if t.state == "pending" then
            local why, state = nil, "CANCELLED"
            if cmode == "off" then why = "stewardship is off"
            elseif cmode ~= "act" and not t.po then why = "his commander's orders now wait for you"
            elseif not o then why, state = "no longer on the roster", "FAILED"
            elseif not sup then why = "his commander is gone"
            elseif not A.CareerMayCommand(A._corps, t.byT, tok, D, A._corpsOfficers) then why = "no longer under " .. tostring(t.by) .. "'s command"
            elseif gs > (tonumber(t.made) or gs) + A.CAREER_TASK.pendingMax then why, state = "never in comms", "EXPIRED"
            elseif t.sector and o.sector ~= t.sector then why = "the ship has left " .. tostring(t.sector)
            else why = A.CareerWhyNotFree(o, sup) end
            if why then finish(store, tok, state, why); dirty = true
            elseif A.CareerInComms(mode, sup, o) then
                local p = (t.verb ~= "delegate") and A.CareerTaskPayload(t, o) or nil
                if t.verb == "delegate" and sup.id then   -- CM3a an operation: MD's Career_operation makes it his mission from his senior's ship
                    t.state, t.sent, t["until"], t.ship, t.via = "sent", gs, gs + A.CAREER_TASK.opWait, o.id, sup.id
                    store.opSeq = (tonumber(store.opSeq) or 0) + 1
                    t.job = watchKey(tok, t) .. ":" .. tostring(store.opSeq)
                    pcall(function()
                        AddUITriggeredEvent("ai_influence", "career_op", {
                            oid = o.id, from = sup.id, text = A.CareerMissionText(t, o, sup),
                            key = t.job, seed = operationSeed(tok)
                        })
                    end)
                    log("TASK " .. tostring(t.n) .. " sent: an operation in " .. tostring(o.sector) .. " (" .. tostring(o.id) .. "), given by " .. tostring(t.by))
                    dirty = true
                elseif p then
                    local mins = (t.verb == "recon") and A.CAREER_TASK.reconMinutes or A.CAREER_TASK.minutes
                    t.state, t.sent, t["until"], t.ship = "sent", gs, gs + mins * 60 + A.CAREER_TASK.grace, o.id
                    if WATCHED_TASK[t.verb] then t.job, t.legacy = watchKey(tok, t), nil; p.careerkey = t.job end
                    if sup.id and sup.seed then
                        p.careerfrom, p.careerfromseed = sup.id, tostring(sup.seed)
                    end
                    pcall(function() AddUITriggeredEvent("ai_influence", "player_orders", p) end)
                    log("TASK " .. tostring(t.n) .. " sent: " .. A.CareerTaskWords(t.verb, t.dest or t.sector) .. " (" .. tostring(o.id) .. "), ordered by " .. tostring(t.by))
                    dirty = true
                end
            end
        elseif t.verb == "delegate" and (t.state == "sent" or t.state == "running") then
            -- A career mandate lives on its native record after admission, through save/load and mode changes.
            if gs >= (tonumber(t.nextProbe) or 0) and (t.state == "running" or gs > (tonumber(t["until"]) or 0)) then
                watchOperation(tok, t, gs)
            end
        elseif (t.state == "sent" or t.state == "running") and gs > (tonumber(t["until"]) or gs) then
            if WATCHED_TASK[t.verb] then
                t.unconfirmed = true
                if gs >= (tonumber(t.nextProbe) or 0) then A.CareerWatchAsk(tok, t); dirty = true end
            else finish(store, tok, "EXPIRED", "no end receipt"); dirty = true end
        end
    end
    if dirty then A.CareerSave() end
end
-- live: the order lifecycle's receipt decides how it ended - never the superior
function A.CareerOnOrderEnd(p)
    local store = A._career
    if type(store) ~= "table" then A.CareerEnsure(function() pcall(A.CareerOnOrderEnd, p) end) return end
    if type(store.task) ~= "table" or type(p) ~= "table" then return end
    for tok, t in pairs(store.task) do
        if t.ship and matchesTaskReceipt(t, p) then
            local state = A.CareerTaskEnd(p.line, t, { id = t.ship })
            if state and WATCHED_TASK[t.verb] and tostring(p.line):match(": UNKNOWN") then
                t.unconfirmed, t.nextProbe, t["until"] = true, gsNow() + 600, gsNow() + 600
                A.CareerSave()
            elseif state then finish(store, tok, state, tostring(p.line):sub(1, 120)); A.CareerSave() end
        end
    end
end
-- live: the engine's first answer to the order (AIChat.order_outcome): ACCEPTED -> under way; REFUSED -> it ends now, with the
-- engine's reason (a refusal never produces an order_end - review finding: the task read "ordered" for an hour, then EXPIRED).
-- Direct orders settle through the accepted native retask or exact order-end receipt.
function A.CareerOnOutcome(param)
    local header = tostring(param or ""):match("^(.-)|lines=") or ""
    local consultation = header:match("|consult=([^|]*)")
    if consultation == "waiting" or consultation == "carried" then return end
    local store = A._career
    if type(store) ~= "table" then A.CareerEnsure(function() pcall(A.CareerOnOutcome, param) end) return end
    if type(store.task) ~= "table" then return end
    local s = tostring(param or "")
    local cmd, auto = s:match("cmdid=([^|]*)"), s:match("|auto=(%d)")
    local lines = s:match("|lines=(.*)$") or ""
    if not cmd or cmd == "" or auto ~= "1" then return end
    local key = s:match("|careerkey=([^|]*)")
    for tok, t in pairs(store.task) do
        if t.verb ~= "delegate" and t.ship == cmd and (t.state == "sent" or t.state == "running")
            and (not t.job or t.legacy or key == t.job) then
            local k, why = lines:match("step %d+ " .. tostring(t.verb or "explore") .. "[^:]*: (%u+)([^;]*)")
            if k == "REFUSED" then finish(store, tok, "FAILED", "refused" .. tostring(why or "")); A.CareerSave()
            elseif k and t.state == "sent" then t.state = "running"; if WATCHED_TASK[t.verb] then A.CareerWatchAsk(tok, t) end; A.CareerSave() end
        end
    end
end
-- live: a ship lost on a career task is announced - who, what, where, who ordered it, what did it (law: every loss the mod causes).
-- Only a task that was SENT (a pending one never moved the ship), and also one whose order ended a moment before the loss arrived
-- (review finding: an INVALIDATED order_end can come first, and the loss went unannounced).
function A.CareerOnLost(param)
    local store = A._career
    if type(store) ~= "table" then A.CareerEnsure(function() pcall(A.CareerOnLost, param) end) return end
    local q = {}
    for pair in tostring(param or ""):gmatch("([^|]+)") do
        local k, v = pair:match("^([^=]+)=(.*)$")
        if k then q[k] = v end
    end
    if not q.id or q.id == "" then return end
    local gs = gsNow()
    local hit, tokHit, entry
    for tok, t in pairs(store.task or {}) do
        if t.ship == q.id and (t.state == "sent" or t.state == "running") then hit, tokHit = t, tok end
    end
    if not hit then
        for _, hs in pairs(store.hist or {}) do
            for _, h in ipairs(hs) do
                if h.ship == q.id and h.sent and h.state ~= "DONE" and h.state ~= "LOST" and h.state ~= "RELIEVED" and h.state ~= "RECALLED"   -- #886/#887 S1 EC18
                   and gs - (tonumber(h.at) or -1e9) <= A.CAREER_TASK.lostWin then hit, entry = h, h end
            end
        end
    end
    local dirty = false
    if hit then
        local cause = ((q.by and q.by ~= "") and (" - " .. q.by .. ((q.byship and q.byship ~= "") and (" (" .. q.byship .. ")") or "")) or "")
        local body = tostring(hit.n) .. "'s " .. tostring(q.ship or "ship") .. " was lost in " .. tostring(q.sector or "unknown space")
            .. " on " .. ((hit.verb == "recon") and "reconnaissance" or ((hit.verb == "delegate") and "a career operation" or ((hit.verb == "patrol") and "a patrol of the front" or "a reconnaissance sweep"))) .. " ordered by " .. tostring(hit.by) .. cause .. "."
        pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = "LOSS - " .. tostring(q.ship or hit.n), sender = "Fleet Personnel",
            priority = "high", cmdid = "", body = body }) end)
        store.last = store.last or {}
        if hit.byT then A.CareerHoldReview(store,hit.byT,gs+21600) end   -- his next review waits 6 h
        if entry then entry.state, entry.why = "LOST", body else finish(store, tokHit, "LOST", body) end
        dirty = true
    end
    local deadTok
    for _, o in ipairs(A._corpsOfficersAll or A._corpsOfficers or {}) do
        if o.id == q.id or (q.seed and q.seed ~= "" and tostring(o.seed) == tostring(q.seed)) then deadTok = o.token; break end
    end
    if not deadTok and q.seed and q.seed ~= "" then deadTok = "npc" .. tostring(q.seed):gsub("%-", "m") end
    if deadTok then
        local by = {}
        for t, x in pairs(store.task or {}) do if x.byT == deadTok then by[#by + 1] = t end end
        table.sort(by)
        for _, t in ipairs(by) do finish(store, t, "RECALLED", "his commander was lost in action"); dirty = true end
        for bid, pr in pairs(store.propose or {}) do
            if pr.byT == deadTok or pr.tok == deadTok then store.propose[bid] = nil; dirty = true end
        end
        for t, a in pairs(store.advise or {}) do
            if a.byT == deadTok or t == deadTok then store.advise[t] = nil; dirty = true end
        end
        for t, e in pairs(store.endorse or {}) do
            if t == deadTok or (e.byT == deadTok and not (type(e.review) == "table" and passedPromotionReview and passedPromotionReview(e.review))) then
                store.endorse[t] = nil; dirty = true
            end
        end
    end
    if dirty then A.CareerSave() end
end
-- #878e live: a recon is answered by Recon_watch (AIChat.recon_report): ok=1 from this ship -> DONE (the report itself counts
-- toward the badge in aic_honours); ok=0 (lost, or not there within the hour) -> FAILED with the reason
function A.CareerOnRecon(param)
    local store = A._career
    if type(store) ~= "table" then A.CareerEnsure(function() pcall(A.CareerOnRecon, param) end) return end
    if type(store.task) ~= "table" then return end
    local q = {}
    for pair in tostring(param or ""):gmatch("([^|]+)") do
        local k, v = pair:match("^([^=]+)=(.*)$")
        if k then q[k] = v end
    end
    if not q.id or q.id == "" then return end
    for tok, t in pairs(store.task) do
        if t.verb == "recon" and t.ship == q.id and (t.state == "sent" or t.state == "running") then
            if q.ok == "1" then finish(store, tok, "DONE", "reported from " .. tostring(q.sector or "the sector"))
            else finish(store, tok, "FAILED", tostring(q.why or "no report")) end
            A.CareerSave()
        end
    end
end
if RegisterEvent then
    RegisterEvent("AIChat.recon_report", function(_, p) pcall(A.CareerOnRecon, p) end)
    RegisterEvent("AIChat.corps_lost", function(_, p) pcall(A.CareerOnLost, p) end)
    RegisterEvent("AIChat.order_outcome", function(_, p) pcall(A.CareerOnOutcome, p) end)
    RegisterEvent("AIChat.career_retask", function(_, p) pcall(A.CareerOnRetask, p) end)
end
-- CM3a: admission and replay share the career request key. The engine supplies the mandate ID.
function A.CareerOnOpResult(param)
    local store = A._career
    if type(store) ~= "table" then
        A.CareerEnsure(function() A.CareerOnOpResult(param) end)
        return nil
    end
    local q = {}
    for pair in tostring(param or ""):gmatch("([^|]+)") do
        local k, v = pair:match("^([^=]+)=(.*)$")
        if k then q[k] = v end
    end
    if not q.seed or q.seed == "" or not q.key or q.key == "" then return nil end
    local tok = "npc" .. q.seed:gsub("^%-", "m")
    local t = store.task and store.task[tok]
    if not t or t.verb ~= "delegate" or t.ship ~= q.id or t.job ~= q.key
        or (t.state ~= "sent" and t.state ~= "running") then return nil end
    if q.ok == "0" and t.state == "sent" then
        finish(store, tok, "FAILED", "refused - " .. tostring(q.why or "no reason given"))
    elseif q.state == "missing" then
        if gsNow() <= (tonumber(t["until"]) or 0) then return nil end
        finish(store, tok, "UNCONFIRMED", "no confirmed outcome for this operation")
    else
        if not q.mid or q.mid == "" or (t.mid and t.mid ~= q.mid) then return nil end
        if q.ok == "1" or q.state == "active" then
            if t.mid == q.mid and t.state == "running" then return tok end
            t.mid, t.state, t.legacyOp = q.mid, "running", nil
            log("TASK " .. tostring(t.n) .. " under way: the operation is his mission now")
        elseif q.state == "completed" then
            t.mid = q.mid
            finish(store, tok, "DONE", "his plan review called the mission complete")
        elseif q.state == "revoked" or q.state == "reassigned" then
            t.mid = q.mid
            finish(store, tok, "CANCELLED", q.state == "revoked" and "the operation was ended by command" or "the officer no longer commands the ship")
        else return nil end
    end
    A.CareerSave()
    return tok
end

-- An immediate merit receipt is only evidence for the exact mandate and actual completing pilot.
-- The status request covers typed operations without merit and missed receipts after reload.
function A.CareerOnMission(p)
    if type(p) ~= "table" or not p.mid or p.mid == "" or not p.seed then return nil end
    local store = A._career
    local tok = "npc" .. tostring(p.seed):gsub("^%-", "m")
    local t = type(store) == "table" and store.task and store.task[tok]
    if not t or t.verb ~= "delegate" or t.ship ~= p.cmdid or not t.mid or t.mid ~= p.mid or t.state ~= "running" then return nil end
    finish(store, tok, "DONE", "his plan review called the mission complete")
    A.CareerSave()
    return tok
end
if RegisterEvent then RegisterEvent("AIChat.career_op", function(_, p) pcall(A.CareerOnOpResult, p) end) end
-- live: the player orders the advice himself (ADVISE): it becomes his commander's order, sent when they can speak
-- -> ok, what to tell him (never "Ordered." for an order that was not given - review finding)
function A.CareerOrderAdvice(tok)
    local store = A._career
    local a = type(store) == "table" and store.advise and store.advise[tok]
    if not a then return false, "that task is no longer possible" end
    if A.CorpsOutsideNavy and A.CorpsOutsideNavy(tok) then
        store.advise[tok] = nil
        A.CareerSave()
        return false, "this pilot serves as civilian crew"
    end
    local o, sup = rosterRow(tok), rosterRow(a.byT)
    local _, D = A.CareerCfg(A._corps)
    if a.byT and (not sup or (A.PersonnelBarred and A.PersonnelBarred(a.byT, "post", { read = true }))
       or (type(A._corps) == "table" and not A.CareerMayCommand(A._corps, a.byT, tok, D, A._corpsOfficers))) then
        store.advise[tok] = nil
        A.CareerSave()
        return false, (not sup and "his commander is gone") or ("no longer under " .. tostring(a.by or "his commander") .. "'s command")
    end
    local why = (not o and "he is no longer on the roster") or (not sup and "his commander is gone") or A.CareerWhyNotFree(o, sup)
    if not why and a.sector and o.sector ~= a.sector then why = "the ship has left " .. tostring(a.sector) end
    if why then return false, why end
    store.task = store.task or {}
    store.task[tok] = { task = a.task, verb = a.verb or A.CareerTaskVerb(o), sector = a.sector, dest = a.dest, by = a.by, byT = a.byT, reason = a.reason, d = a.d, n = a.n,
                        state = "pending", made = gsNow(), po = true }
    store.advise[tok] = nil
    A.CareerSendPending()
    local t = store.task[tok]
    if not t then
        local h = store.hist and store.hist[tok] and store.hist[tok][1]
        return false, (h and h.why) or "that task is no longer possible"
    end
    A.CareerSave()
    if t.state == "pending" then return true, "Ordered - it goes out when " .. tostring(a.by) .. " has comms with him." end
    return true, "Ordered."
end

-- pure: the officer file's line for what his superior has put in motion for him
function A.CareerTaskLine(tok)
    local s = A._career
    if type(s) ~= "table" then return nil end
    local t = s.task and s.task[tok]
    if t then
        local st = t.unconfirmed and "awaiting an engine receipt; outcome unconfirmed" or ((t.state == "pending") and "waiting for comms" or ((t.state == "running") and "under way" or "ordered"))
        return "ASSIGNED by " .. tostring(t.by) .. ": " .. A.CareerTaskWords(t.verb, t.dest or t.sector) .. " - " .. st .. "."
    end
    local a = s.advise and s.advise[tok]
    if a then return tostring(a.by) .. " would assign " .. A.CareerTaskWords(a.verb, a.dest or a.sector) .. "." end
    local e = s.endorse and s.endorse[tok]
    if e and e.reviewState == "vacancy" then return "Ready for " .. title(e.rank) .. " - no place available in that grade." end
    if e and e.reviewState == "not_yet" then
        return "Promotion to " .. title(e.rank) .. " deferred - " .. tostring(e.review.outcomeReason or e.review.reason)
    end
    if e and e.reviewState then return "Awaiting the commanding officer's review for " .. title(e.rank) .. "." end
    if e and e.dl ~= false then return tostring(e.by) .. " recommends promotion to " .. title(e.rank) .. "." end
    return nil
end

-- ---------------------------------------------------------------- live
local TOKEN = "aic_career"
-- callers wait for the card: an event that arrives before it is loaded is replayed, not dropped (review finding: losses and
-- receipts in the first ~10 min after a load, and always in OFF mode, were lost)
function A.CareerEnsure(cb)
    if type(A._career) == "table" then if cb then cb(A._career) end return end
    if cb then
        A._careerWait = A._careerWait or {}
        if #A._careerWait < 32 then A._careerWait[#A._careerWait + 1] = cb end
    end
    if not A.LoadCard or A._careerLoading then return end
    A._careerLoading = true
    A.LoadCard(TOKEN, function(card)
        A._careerLoading = nil
        local s = type(card) == "table" and type(card.career) == "table" and card.career or {}
        s.v = 1
        s.propose, s.endorse, s.advise, s.seen, s.last, s.fail = s.propose or {}, s.endorse or {}, s.advise or {}, s.seen or {}, s.last or {}, s.fail or {}
        s.declined = s.declined or {}
        -- CODEX CM-PACE: legacy last timestamps also encode six-hour loss/failure rests. Preserve every
        -- already scheduled window once; subsequent real reviews use the selected manager cadence.
        if s.pace~=1 then
            s.reviewUntil=type(s.reviewUntil)=="table" and s.reviewUntil or {}
            for tok,at in pairs(s.last) do
                if type(at)=="number" and s.reviewUntil[tok]==nil then s.reviewUntil[tok]=at+A.CAREER_CFG.supCool end
            end
            s.pace=1
        end
        A._career = s
        if type(A._corps) == "table" and type(A._corpsOfficers) == "table" and A._rankRegistry ~= nil then
            if A.CareerPrune(s, A._corps, A._corpsOfficers, A._rankRegistry, gsNow()) > 0 then A.CareerSave() end
        end
        local w = A._careerWait or {}
        A._careerWait = nil
        for _, f in ipairs(w) do pcall(f, s) end
    end)
end
function A.CareerSave()
    if type(A._career) ~= "table" or not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    c.career = A._career
    A.StoreCard(TOKEN, c)
end
-- the setting, kept with the corps (per save): mode off / advise / act, reach 1..3
function A.CareerCfg(st)
    st = st or A._corps
    local c = type(st) == "table" and type(st.career) == "table" and st.career or {}
    local mode = (c.mode == "off" or c.mode == "act") and c.mode or "advise"
    local w = c.who or A.CAREER_CFG.who
    -- CM1; CM2 "cm" = THE CAREER MANAGER ONLY, in force while the office is filled (vacant: as A REPORTING SENIOR)
    local who = (w == "any") and "any" or ((w == "cm" and A.CareerOfficeHolder and A.CareerOfficeHolder()) and "cm" or "senior")
    local rest = math.max(0, math.min(48, tonumber(c.rest) or tonumber(A.CAREER_CFG.rest) or 6))
    return mode, math.max(1, math.min(3, tonumber(c.reach) or 3)), who, rest, (w == "any" or w == "cm") and w or "senior"
end
function A.CareerSetCfg(mode, reach, who, rest)
    local st = A._corps
    if type(st) ~= "table" then return end
    st.career = type(st.career) == "table" and st.career or {}
    if mode then st.career.mode = mode end
    if reach then st.career.reach = math.max(1, math.min(3, tonumber(reach) or 3)) end
    if who then st.career.who = (who == "any" or who == "cm") and who or "senior" end
    if rest then st.career.rest = math.max(0, math.min(48, tonumber(rest) or 6)) end
    if A.CorpsSave then A.CorpsSave() end
    log("stewardship " .. tostring(st.career.mode or "advise") .. ", reach " .. tostring(st.career.reach or 3)
        .. ((who or rest) and (", " .. tostring(st.career.who or A.CAREER_CFG.who) .. ", rest " .. tostring(st.career.rest or A.CAREER_CFG.rest)) or ""))
end
-- ============================================================================================================================
-- SPEC-CAREER-02 CM2 (Ken 2026-10-29, DEC-56: DUAL-HATTED by default, a full-time SHORE POST selectable; APPOINT / RELIEVE in his
-- officer file): THE FLEET CAREER MANAGER. An office the player appoints - an officer of Commander rank or above who is not barred.
-- While it is filled he alone proposes postings, for every vacant seat in the corps, and he looks after the careers of every
-- officer with no reporting senior (the unposted, and the top commanders); the reporting seniors keep the rest ("Who looks after
-- careers" THE CAREER MANAGER ONLY: he looks after everyone and they stand down). Vacant: as CM1 - each reporting senior proposes
-- the postings of his own command. DUAL-HATTED he keeps his seat and ship; A SHORE POST takes him out of his seat, which falls to
-- succession (announced). The office falls vacant - announced, every loss is - if the officer leaves the roster or is barred.
-- DEC91 removes the rank floor. Kept in the career store, saved with it. Gate: tools/careerofficegate_test.py.
-- CODEX DEC91: the office is an appointment at any rank, not a promotion or a command post.
local function onRoster(tok)
    for _, o in ipairs(A._corpsOfficers or {}) do if o.token == tok then return o end end
    return nil
end
-- pure: may he hold the office? -> true | false, why (in words)
function A.CareerOfficeEligible(tok)
    tok = tostring(tok or "")
    local o = onRoster(tok)
    if not o then return false, "this officer is not on the Fleet's roster" end
    if A.CorpsOutsideNavy and A.CorpsOutsideNavy(o) then return false, "this pilot serves as civilian crew" end
    if A.CorpsNcmMember and A.CorpsNcmMember(A._corps, o) then return false, "this pilot serves in the non-commissioned ranks" end
    if A.PersonnelBarred and A.PersonnelBarred(tok, "post", { read = true }) then return false, "this officer is barred from posting" end
    return true, nil, o
end
-- the holder's token while the office is lawfully held, else nil (no side effects)
function A.CareerOfficeHolder()
    local s = A._career
    local of = type(s) == "table" and type(s.office) == "table" and s.office or nil
    if not (of and of.t) then return nil end
    if not A.CareerOfficeEligible(of.t) then return nil end
    return of.t
end
-- SETTINGS "The Career Manager is" (kept with the corps): false = DUAL-HATTED (built default), true = A SHORE POST
function A.CareerOfficeShore(st)
    st = st or A._corps
    return type(st) == "table" and type(st.career) == "table" and st.career.cmShore == true or false
end
function A.CareerSetOfficeShore(v)
    local st = A._corps
    if type(st) ~= "table" then return end
    st.career = type(st.career) == "table" and st.career or {}
    st.career.cmShore = (v == true or v == "shore") or nil
    if A.CorpsSave then A.CorpsSave() end
    log("the Career Manager is " .. (st.career.cmShore and "a shore post (he leaves his seat)" or "dual-hatted (he keeps his seat)"))
end
local function officeComm(title_, body)
    if not AddUITriggeredEvent then return end
    pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = title_, sender = "Fleet Personnel", priority = "normal", cmdid = "", body = body }) end)
end
-- the Admiral's APPOINT -> true, words | false, why
function A.CareerAppointOffice(tok)
    tok = tostring(tok or "")
    if type(A._career) ~= "table" then return false, "the Fleet's career records are still being read" end
    local ok, why, o = A.CareerOfficeEligible(tok)
    if not ok then return false, why end
    local prev = A.CareerOfficeHolder()
    if prev == tok then return false, "this officer already holds the office" end
    -- CODEX DEC91: display/succession may retain a holder while records load; a fresh appointment must wait.
    if not A.PersonnelBarred then return false, "the Fleet's personnel records are still being read" end
    local barred, _, _, barState = A.PersonnelBarred(tok, "post")
    if barred then
        return false, barState == "pending" and "the Fleet's personnel records are still being read" or "this officer is barred from posting"
    end
    local st = A._corps
    local bid = type(st) == "table" and st.by and st.by[tok] or nil
    local L = A.CorpsLayout and A.CorpsLayout() or nil
    local scope = bid and L and L.byId[bid] and L.byId[bid].scope or nil
    local who = title(srank(tok)) .. " " .. tostring(o.name)
    local seatWords
    if bid and A.CareerOfficeShore(st) and A.CorpsRelieveSucceed then
        local res, text = A.CorpsRelieveSucceed(bid, "appointed Fleet Career Manager, a shore post", "order of the Commander-in-Chief", "relief")
        seatWords = res and (" The previous post as " .. tostring(scope) .. " is vacated for the office" .. ((text and text ~= "") and (": " .. tostring(text)) or ".")) or ""
    elseif bid then
        seatWords = " The post as " .. tostring(scope) .. " is retained."
    else
        seatWords = ""
    end
    A._career.office = { t = tok, n = tostring(o.name), d = dayNow() }
    if type(st) == "table" and type(A._corpsOfficers) == "table" then
        A.CareerPrune(A._career, st, A._corpsOfficers, A._rankRegistry, gsNow())
    end
    A.CareerSave()
    if prev then log("Career Manager " .. tostring(prev) .. " replaced by " .. who) end
    log("CAREER MANAGER appointed: " .. who .. (bid and (A.CareerOfficeShore(st) and " (shore post)" or " (dual-hatted)") or " (no seat)"))
    local body = who .. " is appointed Fleet Career Manager from service day " .. tostring(dayNow()) .. "." .. seatWords
        .. " The Career Manager proposes every posting in the Fleet, and looks after the careers of the officers with no reporting senior."
    officeComm("APPOINTMENT - Fleet Career Manager", body)
    return true, body
end
-- the Admiral's RELIEVE, or the office falling vacant -> true when it was held
function A.CareerVacateOffice(why, byAdmiral)
    local s = A._career
    local of = type(s) == "table" and type(s.office) == "table" and s.office or nil
    if not (of and of.t) then return false end
    s.office = nil
    if type(A._corps) == "table" and type(A._corpsOfficers) == "table" then
        A.CareerPrune(s, A._corps, A._corpsOfficers, A._rankRegistry, gsNow())
    end
    A.CareerSave()
    local who = title(srank(of.t)) .. " " .. tostring(of.n)
    log("CAREER MANAGER vacant: " .. who .. " - " .. tostring(why))
    officeComm("VACANT - Fleet Career Manager", who .. (byAdmiral and " is relieved of the office of Fleet Career Manager" or " no longer holds the office of Fleet Career Manager")
        .. ((why and why ~= "") and (": " .. tostring(why)) or "") .. ". Until it is filled again, each officer's reporting senior proposes the postings of his own command.")
    return true
end
-- the tick's check: a holder who is no longer eligible loses the office, said in a comm
function A.CareerOfficeCheck()
    local s = A._career
    local of = type(s) == "table" and type(s.office) == "table" and s.office or nil
    if not (of and of.t) then return false end
    local ok, why = A.CareerOfficeEligible(of.t)
    if ok then return false end
    return A.CareerVacateOffice(why, false)
end
-- the CAREER MANAGER row of his file (aic_corps_ui.lua, beside DISCIPLINE)
function A.CareerOfficeDraw(dt, o, k)
    local K, TOK, hub = k.K, k.TOK, k.hub
    local function refresh() if hub and hub.refresh then hub.refresh() end end
    local ui = A._corpsUI or {}
    A._corpsUI = ui
    if type(ui.cmo) ~= "table" or ui.cmo.tok ~= o.token then ui.cmo = { tok = o.token } end
    local D = ui.cmo
    local holder = A.CareerOfficeHolder()
    local hr = dt:addRow(true, { bgColor = TOK.header })
    hr[1]:setColSpan(2):createText("CAREER MANAGER", { halign = "left", color = TOK.heading, fontsize = K.font(11) })
    if type(A._career) ~= "table" then k.dline(dt, "Reading the Fleet's career records...", TOK.dim); A.CareerEnsure(); return end
    local of = A._career.office
    if holder == o.token then
        k.dline(dt, "Fleet Career Manager since service day " .. tostring(of and of.d or "?") .. ": he proposes every posting, and looks after the careers of the officers with no reporting senior.", TOK.npc)
    elseif holder and of then
        k.dline(dt, "The office is held by " .. tostring(of.n) .. ".", TOK.dim)
    else
        k.dline(dt, "The office of Fleet Career Manager is vacant: each reporting senior proposes the postings of his own command.", TOK.dim)
    end
    local ok, why = A.CareerOfficeEligible(o.token)
    local r = dt:addRow(true, {})
    if holder == o.token then
        r[1]:setColSpan(2):createButton({ active = true, bgColor = TOK.btn }):setText("RELIEVE OF THE OFFICE", { halign = "center", color = TOK.value, fontsize = K.font(9) })
        r[1].handlers.onClick = function() A.CareerVacateOffice("by order of the Commander-in-Chief", true); D.msg = "Relieved of the office."; refresh() end
    else
        local shore = A.CareerOfficeShore()
        r[1]:setColSpan(2):createButton({ active = ok == true, bgColor = TOK.btn })
            :setText(ok and ("APPOINT FLEET CAREER MANAGER" .. ((shore and A._corps and A._corps.by and A._corps.by[o.token]) and " (LEAVES HIS POST)" or "")) or ("CANNOT HOLD THE OFFICE - " .. string.upper(tostring(why))),
                { halign = "center", color = ok and TOK.value or TOK.dim, fontsize = K.font(9) })
        r[1].handlers.onClick = function()
            if not ok then return end
            local done, msg = A.CareerAppointOffice(o.token)
            D.msg = done and "Appointed." or tostring(msg)
            refresh()
        end
    end
    if D.msg then k.dline(dt, D.msg, TOK.value) end
end

-- CAREERS-1: the briefing, review and writer share the saved ceiling.
function A.CareerPromotionCap(st)
    if st == nil or st ~= A._corps or A._tuneLoaded ~= true or A.CareerCfg(st) == "off" then return 0 end
    local cap = A.TuneGet and A.TuneGet("m_officerPromoCap")
    if cap == 2 or cap == 3 or cap == 4 then return cap end
    return 0
end

-- This is the ceiling for a review. The actual candidate, reviewer and eligibility
-- still have to pass promotionTarget and promotionEligible before any decision can write.
function A.CareerPromotionDelegated(st, current, rank, acting)
    local grade = RN[rank]
    return not acting and grade ~= nil and NEXT[current] == rank and grade <= A.CareerPromotionCap(st)
end

-- Use the same current authority, regulations and grade capacity at
-- request admission and at the point of writing.
promotionTarget = function(st, tok, rank)
    if A.CorpsServeAs then
        local svc = A.CorpsServeAs(tok, st, A._rankRegistry)
        if svc == "civilian" then return nil, "this pilot serves as civilian crew" end
        if svc == "ncm" then return nil, "this pilot serves in the non-commissioned ranks" end
    elseif A.CorpsNcmMember and A.CorpsNcmMember(st, tok) then
        return nil, "this pilot serves in the non-commissioned ranks"
    end
    local current, _, record = A.RankEffective(tok)
    if not A.CareerPromotionDelegated(st, current, rank, record and record.a) then
        return nil, "this promotion is reserved for the Commander-in-Chief"
    end
    local candidate = rosterRow(tok)
    local bid = st and st.by and st.by[tok]
    local occ = bid and st.seat and st.seat[bid]
    local superior = occ and occ.t == tok and A.CorpsSuperiorOf(st, bid)
    local reviewer = superior and rosterRow(superior.t)
    local authority = reviewer and srank(reviewer.token)
    if authority and A.RankPostKey then authority = A.RankPostKey(reviewer.token, authority, st) end
    if not candidate or not reviewer or (RN[authority] or 0) <= (RN[current] or 0) then
        return nil, "the reviewing officer no longer has command authority over this officer"
    end
    return { candidate = candidate, reviewer = reviewer, rank = rank, current = current, v0 = record and tonumber(record.v) or 0 }
end

local function promotionEligible(st, target)
    local tok = target.candidate.token
    if not A.PersonnelBarred or A.PersonnelBarred(tok, "promote") or A.PersonnelBarred(target.reviewer.token, "post") then
        return false, "Fleet Personnel has not cleared this promotion"
    end
    local record = A._honours and A._honours[tok]
    if type(record) ~= "table" or not A.HonoursCheck or not A.HonoursCheck(record, target.rank, dayNow(), true) then
        return false, "the service record does not meet the promotion regulations"
    end
    local vacancy, why = A.CorpsPromoVacancy(st, target.rank, tok,
        A._corpsOfficersAll or A._corpsOfficers, A._rankRegistry, true)
    if not vacancy then return false, why, "vacancy" end
    return true
end

passedPromotionReview = function(review)
    local roll, chance = review.roll, review.chance
    return review.choice == "PROMOTE" and type(roll) == "number" and type(chance) == "number"
        and roll % 1 == 0 and chance % 1 == 0 and roll >= 1 and roll <= 100 and chance >= 1 and chance < 100 and roll <= chance
end

-- Only the exact saved verdict can authorize the rank writer.
function A.CareerPromotionWriteCheck(req, current)
    local store, st = A._career, A._corps
    local tok, rank = tostring(req.tok), tostring(req.to)
    local entry = store and store.endorse and store.endorse[tok]
    local review = type(entry) == "table" and entry.review
    if type(review) ~= "table" or entry.rank ~= rank or review.decision ~= req.decision
        or review.by ~= req.by or review.v0 ~= req.v0 or review.choice ~= "PROMOTE"
        or type(review.reason) ~= "string" or not review.reason:find("%S") then
        return false, "there is no matching promotion review"
    end
    if not passedPromotionReview(review) then return false, "the promotion review did not pass" end
    local target, why = promotionTarget(st, tok, rank)
    if not target then return false, why end
    if target.reviewer.token ~= review.by or target.v0 ~= review.v0 or target.current ~= current then
        return false, "the reviewing officer or rank record has changed"
    end
    local eligible, held = promotionEligible(st, target)
    if not eligible then return false, held end
    return true, nil, { by = tostring(target.reviewer.name or ""), reason = review.reason:sub(1, 180) }
end

function A.CareerReviewChance(days, card)
    local traits = type(card) == "table" and type(card.dnd) == "table" and card.dnd or {}
    local duty, doubt = tonumber(traits.duty) or 5, tonumber(traits.suspicion) or 5
    local temperament = math.max(-10, math.min(10, (duty - doubt) * 2))
    return math.floor(math.max(25, math.min(75, 45 + math.min(20, days / 2) + temperament)))
end

local function promotionChance(target, card)
    local record = A._honours[target.candidate.token]
    local days = math.max(0, dayNow() - (tonumber(record.rankSince) or dayNow()))
    return A.CareerReviewChance(days, card)
end

-- An interrupted rank write is recoverable through the rank owner's saved decision.
local function promotionWasRecorded(decision, event)
    if event.recorded then return true end
    for _, done in ipairs(A._rankDone or {}) do if done == decision then return true end end
    return false
end

local function promotionParadeTick(store, gs)
    if A._tuneLoaded ~= true or not AddUITriggeredEvent then return end
    local cadence = A.TuneGet and A.TuneGet("m_promoParade")
    if cadence ~= 4 and cadence ~= 8 and cadence ~= 0 then return end
    local batch = store.paradeBatch
    if not batch then
        local ready, changed = {}, false
        for decision, e in pairs(store.promotionParade or {}) do
            if promotionWasRecorded(decision, e) then
                ready[#ready + 1] = { decision = decision, event = e }
            else
                local pending = store.endorse and store.endorse[e.tok]
                if not (pending and pending.review and pending.review.decision == decision) then
                    store.promotionParade[decision], changed = nil, true
                end
            end
        end
        table.sort(ready, function(a, b)
            if a.event.made == b.event.made then return a.decision < b.decision end
            return a.event.made < b.event.made
        end)
        if #ready == 0 or gs < ready[1].event.made + cadence * 3600 then
            if changed then A.CareerSave() end
            return
        end
        local ids, names = {}, {}
        for i = 1, cadence == 0 and 1 or #ready do
            local r = ready[i]
            local name = A.RankClip(tostring(r.event.n or ""), 72)
            ids[i], names[i] = r.decision, name .. " to " .. title(r.event.rank)
        end
        store.paradeSerial = (tonumber(store.paradeSerial) or 0) + 1
        batch = { key = "career_parade_" .. store.paradeSerial, ids = ids, day = dayNow(),
                  title = "PROMOTION PARADE - " .. #ids .. (#ids == 1 and " officer" or " officers"),
                  body = "Fleet Personnel announced the promotion of " .. table.concat(names, ", ") .. "." }
        store.paradeBatch = batch
        A.CareerSave()
    end
    local sentAt = A._paradeSentAt
    if A._paradeSentKey == batch.key and sentAt and gs >= sentAt and gs - sentAt < 60 then return end
    A._paradeSentKey, A._paradeSentAt = batch.key, gs
    pcall(AddUITriggeredEvent, "ai_influence", "comms_incoming", {
        title = batch.title, body = batch.body, sender = "Fleet Personnel", priority = "normal",
        cmdid = "", ckey = batch.key, once = 1, promotionparade = 1
    })
end

local function promotionParadeDelivered(store, st, key)
    local batch = store.paradeBatch
    if not batch or batch.key ~= key or type(st) ~= "table" then return false end
    local logged = false
    for _, row in ipairs(st.log or {}) do if row.parade == key then logged = true; break end end
    if not logged then
        A.CareerLog(st, batch.day, "Fleet Personnel", batch.body)
        st.log[1].parade = key
        if A.CorpsSave then A.CorpsSave() end
    end
    for _, id in ipairs(batch.ids) do
        local event = store.promotionParade[id]
        if event and A.PersonnelCardWrite then
            A.PersonnelCardWrite(event.tok, { d = id .. ":parade", facts = {
                { t = "[records] My promotion to " .. title(event.rank) .. " was announced at the Fleet's promotion parade.",
                  w = 10, c = "career" }
            } })
        end
        store.promotionParade[id] = nil
    end
    store.paradeBatch = nil
    A.CareerSave()
    log("PROMOTION PARADE " .. key .. " delivered officers=" .. #batch.ids)
    return true
end

local function writeReviewedPromotion(store, entry, target)
    local tok, verdict = target.candidate.token, entry.review
    -- Prepare the parade record before the rank write. Only a completed rank
    -- decision can make it announceable, including after a save in between.
    store.promotionParade = store.promotionParade or {}
    local event = { tok = tok, n = target.candidate.name, rank = target.rank, by = target.reviewer.name, made = gsNow() }
    store.promotionParade[verdict.decision] = event
    A.CareerSave()
    local ok, why = A.RankSet({ kind = "career_promote", tok = tok, name = target.candidate.name, to = target.rank,
        by = verdict.by, decision = verdict.decision, v0 = verdict.v0 })
    if ok then
        event.recorded = true
        store.endorse[tok] = nil
        log("PROMOTION RECORDED " .. tok .. " " .. target.rank .. " decision=" .. verdict.decision)
    else
        store.promotionParade[verdict.decision] = nil
        entry.reviewAt = gsNow() + A.CAREER_CFG.gap
        log("PROMOTION HELD " .. tok .. " - " .. tostring(why))
    end
    A.CareerSave()
    if ok then promotionParadeTick(store, gsNow()) end
end

local function promotionReviewTick(store, st, gs)
    if A._tuneLoaded ~= true or count(store.promotionParade) >= 64 then return false end
    local selected, target, selectedAt
    local canRecover = A.CareerPromotionCap(st) > 0
    local recovered = false
    for tok, entry in pairs(store.endorse or {}) do
        -- Older recommendations without a delivery flag were already visible.
        -- A letter still explicitly awaiting delivery cannot go to the CO.
        local recover = canRecover and not entry.reviewState and entry.dl ~= false
        if (entry.reviewState or recover) and gs >= (tonumber(entry.reviewAt) or 0) then
            local t, why = promotionTarget(st, tok, entry.rank)
            if not t then
                if entry.reviewState then
                    entry.reviewState, entry.review = nil, nil
                    A.CareerSave()
                    officeComm("PROMOTION REVIEW", "The recommendation for " .. tostring((rosterRow(tok) or {}).name or "this officer")
                        .. " goes to the Commander-in-Chief. " .. why .. ".")
                end
            else
                local eligible, _, status = promotionEligible(st, t)
                if recover then
                    entry.reviewState, entry.review = status or "pending", nil
                    recovered = true
                end
                if not eligible then
                    local state = status or "pending"
                    if entry.reviewState ~= state then entry.reviewState = state; A.CareerSave() end
                else
                    local made = tonumber(entry.made) or 0
                    if not selected or made < selectedAt or (made == selectedAt and tok < target.candidate.token) then
                        selected, target, selectedAt = entry, t, made
                    end
                end
            end
        end
    end
    if recovered then A.CareerSave() end
    if not selected then return false end
    local tok, co = target.candidate.token, target.reviewer
    local old = selected.review
    if type(old) == "table" and passedPromotionReview(old) and old.by == co.token and old.v0 == target.v0 then
        writeReviewedPromotion(store, selected, target)
        return true
    end
    local ticket = A.LlmAllow and A.LlmAllow("careers", { what = co.token, max_tokens = 240 }) or {}
    if ticket.held then return false end
    local card = A._corpsUI and A._corpsUI.cards and A._corpsUI.cards[co.token]
    local temper = A.CommandTemperament and A.CommandTemperament(card) or ""
    local rules = A.HonoursCriteriaBlock(target.candidate.token, target.rank)
    local chance = promotionChance(target, card)
    local prompt = "You are " .. co.name .. ", " .. target.candidate.name .. "'s commanding officer."
        .. temper .. " The Fleet has verified this officer meets the requirements for " .. title(target.rank)
        .. ": " .. rules .. ". " .. tostring(selected.by) .. " puts them forward: " .. tostring(selected.reason)
        .. " You decide this delegated review. No further approval is required."
        .. ' Choose PROMOTE or NOT YET. Reply with a JSON object with your choice in "option" and one sentence based on the record in "reason".'
    local call = {}
    A._careerReviewId, A._careerBusy = call, true
    store.nextAt = gs + A.CAREER_CFG.gap
    log("PROMOTION REVIEW " .. tok .. " by=" .. co.token .. " grade=" .. target.rank)
    local sent = pcall(A.SendDirect, { { role = "system", content = prompt } },
        { bg = true, cat = "careers", max_tokens = 240, response_format = { type = "json_object" }, ticket = ticket },
        function(ok, raw, _, errText)
            if A._careerReviewId ~= call then return end
            A._careerReviewId, A._careerBusy = nil, nil
            if A._career ~= store or A._corps ~= st or store.endorse[tok] ~= selected or A.CareerCfg(st) == "off" then return end
            -- A held request never reached the commanding officer. Use the existing short career retry.
            if not ok and ((A.LlmHeld and A.LlmHeld(errText)) or tostring(errText):find("queue full", 1, true)) then
                store.nextAt = gsNow() + 60
                A.CareerSave()
                log("PROMOTION REVIEW " .. tok .. " held - the recommendation remains pending")
                return
            end
            local fresh = promotionTarget(st, tok, target.rank)
            if not fresh or fresh.reviewer.token ~= co.token or fresh.v0 ~= target.v0 then return end
            local admitted = promotionEligible(st, fresh)
            if not admitted then return end
            local answer = ok and A.CareerAnswer(raw, { { id = "PROMOTE" }, { id = "NOT YET" } })
            if not answer or type(answer.opt) ~= "table" then
                selected.reviewAt = gsNow() + A.CAREER_CFG.gap
                A.CareerSave()
                return
            end
            store.promotionSerial = (tonumber(store.promotionSerial) or 0) + 1
            local decision = "career:promotion:" .. tok .. ":" .. store.promotionSerial
            local roll = math.random(1, 100)
            selected.review = { decision = decision, by = co.token, v0 = target.v0, choice = answer.opt.id,
                roll = roll, chance = chance, reason = answer.reason }
            log("PROMOTION VERDICT " .. tok .. " choice=" .. answer.opt.id .. " roll=" .. roll .. "/" .. chance)
            if passedPromotionReview(selected.review) then
                writeReviewedPromotion(store, selected, fresh)
            else
                selected.reviewState, selected.reviewAt = "not_yet", gsNow() + math.max(A.CAREER_CFG.gap, A.CareerRestS(st))
                local outcome = answer.opt.id == "NOT YET" and answer.reason
                    or "The commanding officer supported the promotion. The review did not clear it this time."
                selected.review.outcomeReason = outcome
                A.CareerLog(st, dayNow(), co.name, "defers promotion for " .. target.candidate.name .. ".")
                if A.PersonnelCardWrite then
                    A.PersonnelCardWrite(tok, { d = decision .. ":deferred", facts = {
                        { t = "[records] My promotion was deferred after " .. co.name .. "'s review. " .. outcome, w = 10, c = "career" }
                    } })
                end
                A.CareerSave()
                if A.CorpsSave then A.CorpsSave() end
                officeComm("PROMOTION REVIEW", target.candidate.name .. " remains in their present rank. " .. outcome)
            end
        end)
    if not sent and A._careerReviewId == call then
        A._careerReviewId, A._careerBusy = nil, nil
        if A.LlmRelease then A.LlmRelease(ticket) end
        A.CareerSave()
    end
    return true
end

local function rankedName(o, r)
    local nm = tostring(type(o) == "table" and o.name or "")
    if nm == "" or not r then return nil end
    local t = title(r)
    if nm:sub(1, #t + 1) == t .. " " then return nm end
    return t .. " " .. nm
end

-- Clear stale proposals, old recommendations, expired advice and absent or relieved officers.
function A.CareerPrune(store, st, officers, registry, gs)
    local n, on = 0, {}
    for _, o in ipairs(officers or {}) do on[o.token] = o end
    local L = A.CorpsLayout and A.CorpsLayout() or nil
    local function rk(o) return (A.CorpsRankOf and A.CorpsRankOf(o, registry)) or nil end
    local of = type(store) == "table" and type(store.office) == "table" and store.office or nil
    local function notOfficer(tokOrRow)
        if A.CorpsServeAs then return A.CorpsServeAs(tokOrRow, st, registry or A._rankRegistry) ~= "officer" end
        return A.CorpsNcmMember and A.CorpsNcmMember(st, tokOrRow) or false
    end
    local cmTok = (of and of.t and on[of.t]
        and not (A.PersonnelBarred and A.PersonnelBarred(of.t, "post", { read = true }))
        and not notOfficer(of.t)) and of.t or nil
    local _, reachD, who = A.CareerCfg(st)
    local function supSeatRank(supTok, supO, supOcc)
        local regHas = type(registry) == "table" and registry[supTok] ~= nil
        local sr = (regHas and rk(supO)) or (supOcc and supOcc.r) or rk(supO)
        if not sr then return nil, nil end
        local auth = (A.RankPostKey and A.RankPostKey(supTok, sr, st)) or sr
        return sr, auth
    end
    local function mayPropose(byT, bid)
        local supO = on[byT]
        if not supO then return false end
        if A.PersonnelBarred and A.PersonnelBarred(byT, "post", { read = true }) then return false end
        if notOfficer(byT) then return false end
        local sr, auth = supSeatRank(byT, supO, nil)
        if cmTok == byT then return true, supO, sr end
        local supBid = type(st) == "table" and st.by and st.by[byT] or nil
        local supOcc = supBid and st.seat and st.seat[supBid] or nil
        if not (supOcc and supOcc.t == byT) or (A.CorpsAbsent and A.CorpsAbsent(supOcc)) then return false end
        local dd = A.CareerDepth and A.CareerDepth(supBid, bid) or nil
        if not dd or dd < 1 then return false end
        sr, auth = supSeatRank(byT, supO, supOcc)
        local b = L and L.byId[bid] or nil
        if auth and b and (RN[auth] or 0) <= (RN[b.rank] or 0) then return false end
        return true, supO, sr
    end
    local function mayLookAfter(byT, subTok, subO)
        local supO = on[byT]
        if not supO or byT == subTok or notOfficer(subO or subTok) then return false end
        if A.PersonnelBarred and A.PersonnelBarred(byT, "post", { read = true }) then return false end
        if notOfficer(byT) then return false end
        local sr, auth = supSeatRank(byT, supO, nil)
        if cmTok == byT and (who == "cm" or not A.CareerReportingSenior or A.CareerReportingSenior(st, subTok) == nil) then
            return true, supO, sr
        end
        if who == "cm" then return false end
        local supBid = type(st) == "table" and st.by and st.by[byT] or nil
        local subBid = type(st) == "table" and st.by and st.by[subTok] or nil
        local supOcc = supBid and st.seat and st.seat[supBid] or nil
        if not (supOcc and supOcc.t == byT and subBid) or (A.CorpsAbsent and A.CorpsAbsent(supOcc)) then return false end
        local dd = A.CareerDepth and A.CareerDepth(supBid, subBid) or nil
        if not dd or dd < 1 or (who ~= "senior" and dd > (tonumber(reachD) or 3)) then return false end
        if who == "senior" and A.RankEffective and A.CareerReportingSenior and A.CareerReportingSenior(st, subTok) ~= byT then return false end
        sr, auth = supSeatRank(byT, supO, supOcc)
        local subR = rk(subO) or (st.seat and st.seat[subBid] and st.seat[subBid].r) or nil
        if auth and subR and (RN[auth] or 0) <= (RN[subR] or 0) then return false end
        return true, supO, sr
    end
    for bid, pr in pairs(store.propose or {}) do
        local o = on[pr.tok]
        local stale = (pr.dl == false and gs > (tonumber(pr.made) or gs) + A.CAREER_CFG.letterMax)
        local okBy, supO, sr = true, nil, nil
        if pr.byT ~= nil then okBy, supO, sr = mayPropose(pr.byT, bid) end
        if A.CorpsState(st, bid) ~= "vacant" or not o or notOfficer(o) or (st.by and st.by[pr.tok]) or (rk(o) and rk(o) ~= pr.rank) or stale or not okBy then
            store.propose[bid] = nil; n = n + 1
        elseif supO and sr and pr.by then
            local freshBy = rankedName(supO, sr)
            if freshBy and pr.by ~= freshBy then pr.by = freshBy; n = n + 1 end
        end
    end
    for tok, e in pairs(store.endorse or {}) do
        local o = on[tok]
        local stale = (e.dl == false and gs > (tonumber(e.made) or gs) + A.CAREER_CFG.letterMax)
        local okBy, supO, sr = true, nil, nil
        local approved = type(e.review) == "table" and passedPromotionReview(e.review)
        local realBy = e.byT ~= nil and (on[e.byT] ~= nil or (type(registry) == "table" and registry[e.byT] ~= nil)
            or (A.PersonnelBarred and A.PersonnelBarred(e.byT, "post", { read = true }))
            or notOfficer(e.byT))
        if realBy and not approved then okBy, supO, sr = mayLookAfter(e.byT, tok, o) end
        if not o or notOfficer(o) or (rk(o) and (RN[rk(o)] or 0) >= (RN[e.rank] or 99)) or stale or not okBy then
            store.endorse[tok] = nil; n = n + 1
        elseif supO and sr and e.by then
            local freshBy = rankedName(supO, sr)
            if freshBy and e.by ~= freshBy then e.by = freshBy; n = n + 1 end
        end
    end
    for tok, a in pairs(store.advise or {}) do
        if a.made == nil then a.made = gs end
        local expired = gs > a.made + A.CAREER_CFG.adviceMax
        local okBy, supO, sr = true, nil, nil
        if a.byT ~= nil then okBy, supO, sr = mayLookAfter(a.byT, tok, on[tok]) end
        if not on[tok] or expired or not okBy then
            store.advise[tok] = nil; n = n + 1
            if on[tok] and expired then
                store.cool = store.cool or {}
                store.cool[tok] = math.max(tonumber(store.cool[tok]) or 0, gs + A.CareerRestS(st))   -- CM1 rest
            end
        elseif supO and sr and a.by then
            local freshBy = rankedName(supO, sr)
            if freshBy and a.by ~= freshBy then a.by = freshBy; n = n + 1 end
        end
    end
    for _, m in ipairs({ "seen", "cool", "fail", "hist", "last", "reviewUntil" }) do
        for tok in pairs(store[m] or {}) do if not on[tok] then store[m][tok] = nil; n = n + 1 end end
    end
    for k, untilT in pairs(store.declined or {}) do if (tonumber(untilT) or 0) <= gs then store.declined[k] = nil; n = n + 1 end end
    return n
end
-- pure: who reviews next -> { o, p, rn, opts, facts } (most senior first among those in need and off cooldown). Menus are built
-- rank by rank, most senior first, and the search stops at the first rank with work (review finding: a full menu for every
-- seated officer, then every projection computed twice more, on the UI thread)
function A.CareerNextSup(st, officers, registry, honours, store, gs, day, D, mode)
    local L = A.CorpsLayout()
    local sups = {}
    for _, o in ipairs(officers or {}) do
      if not (A.CorpsOutsideNavy and A.CorpsOutsideNavy(o)) then
        local bid = st.by and st.by[o.token]
        -- CM1: a reviewer holds a Task Group or higher command (the senior rule) and is not away on a career task.
        local _, _, whoR = A.CareerCfg(st)
        -- CM2 the Career Manager reviews with or without a seat (A SHORE POST); under THE CAREER MANAGER ONLY nobody else does
        local isCM = (A.CareerOfficeHolder and A.CareerOfficeHolder() == o.token) or false
        local okR = (bid or isCM) and not (store.task and store.task[o.token])
            and (isCM or (whoR ~= "senior" and whoR ~= "cm") or (whoR == "senior" and (RN[(L.byId[bid] or {}).rank] or 0) >= RN.commander))
        if okR and reviewReady(store,o.token,gs)
           and (tonumber(store.fail and store.fail[o.token]) or 0) < A.CAREER_CFG.failMax then
            sups[#sups + 1] = { o = o, rn = isCM and (RN[srank(o.token)] or 0) or (RN[(L.byId[bid] or {}).rank] or 0) }
        end
      end
    end
    table.sort(sups, function(a, b) return a.rn > b.rn end)
    local best
    for _, s in ipairs(sups) do
        if best and s.rn < best.rn then break end
        local opts, facts, p = A.CareerMenu(s.o, { st = st, officers = officers, registry = registry, honours = honours, now = day, D = D, store = store, gs = gs, mode = mode })
        if #opts > 0 and (not best or p > best.p) then best = { o = s.o, p = p, rn = s.rn, opts = opts, facts = facts } end
    end
    return best
end
-- #902 R3 pure: why no superior reviews anyone this pass - nobody holds a seat ("no seated superior"), or the seated are all
-- resting or have nothing to look after
function A.CareerIdleWhy(st, officers)
    local seated = 0
    for _, o in ipairs(officers or {}) do
        if not (AI_Influence.CorpsOutsideNavy and AI_Influence.CorpsOutsideNavy(o)) and st and st.by and st.by[o.token] then seated = seated + 1 end
    end
    if seated == 0 then return "no seated superior", 0 end
    return "nothing to review", seated
end
-- #902 R3 the tick's outcome, counted for the hourly AIC HEALTH line (aic_health.lua); a silent return is never invisible
local function note(o) if A.HealthNote then A.HealthNote("social", "career", o) end end
function A.CareerTick()
    local st, officers = A._corps, A._corpsOfficers
    if type(st) ~= "table" or not officers then note("no corps yet") return end
    if A.CorpsNavyOnly then officers = A.CorpsNavyOnly(officers) end
    if type(A._career) ~= "table" then A.CareerEnsure(); note("records loading") return end
    if type(A._rankRegistry) == "table" then promotionParadeTick(A._career, gsNow()) end
    pcall(A.CareerSendPending)   -- every mode: what is pending goes out or is cancelled; what is under way ends or expires
    local store, gs, day = A._career, gsNow(), dayNow()
    pcall(A.CareerOfficeCheck)   -- CM2 the office falls vacant, said in a comm, when its holder may no longer hold it
    if A._rankRegistry ~= nil and A.CareerPrune(store, st, officers, A._rankRegistry, gs) > 0 then A.CareerSave() end
    local mode, D = A.CareerCfg(st)
    if mode == "off" then note("off") return end
    if A._careerBusy or not A.SendDirect then note("busy") return end
    if A._rankRegistry == nil or type(A._honours) ~= "table" then note("records loading") return end
    if gs < (tonumber(store.nextAt) or 0) then note("waiting") return end
    if promotionReviewTick(store, st, gs) then return end
    local best = A.CareerNextSup(st, officers, A._rankRegistry, A._honours, store, gs, day, D, mode)
    if not best then
        store.nextAt = gs + A.CAREER_CFG.gap
        -- #902 R3 (live: careers silent from 179018 - every seat emptied by demotions, CareerNextSup returned nil, no line): say
        -- why, when the reason changes and at most once a game hour while it holds
        local why, seated = A.CareerIdleWhy(st, officers)
        note(why)
        if why ~= A._careerIdleSaid or gs - (tonumber(A._careerIdleAt) or -1e9) >= 3600 then
            A._careerIdleSaid, A._careerIdleAt = why, gs
            log("review: " .. why .. " (" .. seated .. " of " .. #officers .. " officer(s) seated) - nobody looks after a career this pass")
        end
        return
    end
    -- never while the player is talking to him or one of his officers
    local term = rawget(_G, "X4_Terminal_Menu")
    if type(term) == "table" and term.active and A.Counterparty then
        local cp = A.Counterparty()
        if cp and cp.name == best.o.name then note("in conversation") return end
    end
    -- CODEX CM-PACE: do not spend a default manager window before a saved slower choice is hydrated.
    if A.CareerOfficeHolder()==best.o.token and A.TuneGet and A._tuneLoaded~=true then note("settings loading");return end
    local ticket=A.LlmAllow and A.LlmAllow("careers",{what=best.o.token,max_tokens=A.CAREER_CFG.tokens}) or {}
    if ticket.held then store.nextAt=gs+300;note("budget held");return end
    A._careerIdleSaid = nil
    store.nextAt = gs + A.CAREER_CFG.gap + math.random(0, A.CAREER_CFG.jitter)
    -- the dice decide WHETHER he looks this time (his pressure), never what he decides
    store.budgetWon=store.budgetWon or {}
    local won=store.budgetWon[best.o.token]
    local roll=won and won.roll or math.random(1,100)
    if not (won or best.p >= 50 or (A.StratRoll and A.StratRoll(best.p, roll))) then
        log("review " .. tostring(best.o.name) .. " - not this time (pressure " .. best.p .. ", roll " .. roll .. ")")
        note("not this time")
        if A.LlmRelease then A.LlmRelease(ticket) end
        return
    end
    store.budgetWon[best.o.token]={roll=roll,at=gs}
    local sup = best.o
    local L = A.CorpsLayout()
    local supBid = st.by[sup.token]
    -- CODEX DEC91: a genuine Career Manager may have no command seat (including A SHORE POST).
    local supSeat = supBid and L.byId[supBid]
    local supOcc = supBid and st.seat and st.seat[supBid]
    if not (supOcc and supOcc.t == sup.token) then supSeat = nil end
    local supScope = supSeat and supSeat.scope
    if not supScope and A.CareerOfficeHolder() == sup.token then supScope = "Fleet Career Manager" end
    if not supScope then
        store.budgetWon[sup.token] = nil
        if A.LlmRelease then A.LlmRelease(ticket) end
        note("the reviewer's post changed"); A.CareerSave(); return
    end
    note("asked")
    local rk = (A.CorpsRankOf and A.CorpsRankOf(sup, A._rankRegistry)) or (supSeat and supSeat.rank) or srank(sup.token)
    local opts, facts = best.opts, best.facts
    local card = (A._corpsUI and A._corpsUI.cards) and A._corpsUI.cards[sup.token] or nil
    local temper = (type(card) == "table" and A.CommandTemperament) and A.CommandTemperament(card) or ""
    local wasCM=A.CareerOfficeHolder()==sup.token
    local requestLimit=A.CareerReviewLimit(sup.token)
    local prompt = A.CareerPrompt({ name = sup.name, title = title(rk), token = sup.token }, supScope, opts, facts, temper,requestLimit)
    local reviewId,answered={},false
    A._careerReviewId=reviewId
    A._careerBusy = true
    local prevLast=store.last[sup.token]
    local prevHold=store.reviewUntil and store.reviewUntil[sup.token]
    store.last[sup.token] = gs
    if store.reviewUntil then store.reviewUntil[sup.token]=nil end
    log("review " .. tostring(sup.name) .. " (" .. tostring(supScope) .. "): " .. #opts .. " option(s), pressure " .. best.p)
    local okS = pcall(A.SendDirect, { { role = "system", content = prompt } }, { bg = true, max_tokens = A.CAREER_CFG.tokens, response_format = { type = "json_object" }, cat = "careers", ticket=ticket }, function(ok, raw, _, errText)
        if answered or A._careerReviewId~=reviewId then return end
        answered=true;A._careerReviewId=nil;A._careerBusy=nil
        if A._career~=store or A._corps~=st then log("review "..tostring(sup.name)..": records changed - answer set aside");return end
        -- a full background queue is no answer from him: no failure counted, his window not spent (review finding)
        -- #906 S1 ...nor any other refusal (held: the service out of credit / asking us to wait): one test, LlmHeld
        if not ok and ((A.LlmHeld and A.LlmHeld(errText)) or tostring(errText):find("queue full", 1, true)) then
            store.last[sup.token] = prevLast
            if store.reviewUntil then store.reviewUntil[sup.token]=prevHold end
            store.nextAt=gsNow()+60
            A.CareerSave()
            log("review " .. tostring(sup.name) .. " deferred: " .. tostring(errText))
            return
        end
        store.budgetWon[sup.token]=nil
        local answers = ok and A.CareerAnswers(raw, opts,requestLimit) or nil
        if not answers then
            store.fail[sup.token] = (tonumber(store.fail[sup.token]) or 0) + 1
            if store.fail[sup.token] >= A.CAREER_CFG.failMax then A.CareerHoldReview(store,sup.token,gsNow()+A.CAREER_CFG.failCool); store.fail[sup.token] = 0 end
            log("review " .. tostring(sup.name) .. " NO DECISION: " .. tostring(ok and raw or errText):gsub("%s+", " "):sub(1, 160))
            A.CareerSave()
            return
        end
        store.fail[sup.token] = 0
        -- CODEX CM-PACE: settings/office and each semantic option are checked against the current world.
        local mode2,D2=A.CareerCfg(st)
        local currentSup=rosterRow(sup.token)
        local currentBid=st.by and st.by[sup.token]
        local currentOcc=currentBid and st.seat and st.seat[currentBid]
        if mode2=="off" or not currentSup or (wasCM and A.CareerOfficeHolder()~=sup.token)
            or (not wasCM and not (currentOcc and currentOcc.t==sup.token))
            or type(A._rankRegistry)~="table" or type(A._honours)~="table" then
            log("review "..tostring(sup.name)..": stewardship, reviewer or records changed - answer set aside");A.CareerSave();return
        end
        local limit=math.min(requestLimit,A.CareerReviewLimit(sup.token))
        local applied,comms=0,{}
        for _,ans in ipairs(answers) do
            if applied>=limit then break end
            if ans.opt=="WAIT" then log("review "..tostring(sup.name)..": WAIT - "..ans.reason)
            else
                local live=A.CareerMenu(currentSup,{st=st,officers=A._corpsOfficers,registry=A._rankRegistry,honours=A._honours,
                    store=store,gs=gsNow(),now=dayNow(),mode=mode2,D=D2,check=ans.opt})
                local possible
                for _,o in ipairs(live) do if sameCareerChoice(o,ans.opt) then possible=o;break end end
                if possible then
                    local comm=A.CareerApply(store,st,{name=title(rk).." "..tostring(sup.name),token=sup.token},
                        {opt=possible,reason=ans.reason},gsNow(),dayNow(),mode2)
                    applied=applied+1
                    log("review "..tostring(sup.name)..": "..tostring(possible.text).." - "..ans.reason)
                    if comm then comms[#comms+1]=comm end
                else log("review "..tostring(sup.name)..": "..tostring(ans.opt.text).." - no longer possible") end
            end
        end
        if mode2=="act" and applied>0 then pcall(A.CareerSendPending) end
        A.CareerSave()
        if A.CorpsSave then A.CorpsSave() end
        for _,comm in ipairs(comms) do
            pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = comm.title, sender = title(rk) .. " " .. tostring(sup.name),
                priority = "normal", cmdid = tostring(sup.id or ""), ckey = comm.ckey, body = comm.body }) end)
        end
        if AIC_Hub_Menu and AIC_Hub_Menu.refresh and AIC_Hub_Menu.tab == "CORPS" then pcall(AIC_Hub_Menu.refresh) end
    end)
    if not okS and not answered then
        A._careerBusy=nil;A._careerReviewId=nil;store.last[sup.token]=prevLast
        if store.reviewUntil then store.reviewUntil[sup.token]=prevHold end
        store.nextAt=gsNow()+60;if A.LlmRelease then A.LlmRelease(ticket) end;A.CareerSave()
    end
end
-- the player's answer to a proposal or a piece of advice; DISMISS (declined = true) is remembered for a while, CONFIRM is not
function A.CareerDismiss(kind, key, declinedByPlayer)
    local s = A._career
    if type(s) ~= "table" then return end
    s.declined = s.declined or {}
    local gs = gsNow()
    if kind == "POSTING" then
        local pr = s.propose[key]
        if declinedByPlayer and pr then s.declined["P:" .. tostring(key) .. ":" .. tostring(pr.tok)] = gs + A.CAREER_CFG.declineFor end
        s.propose[key] = nil
    elseif kind == "CAREER" then
        if declinedByPlayer then s.declined["T:" .. tostring(key)] = gs + A.CAREER_CFG.declineFor end
        s.advise[key] = nil
        s.cool = s.cool or {}
        s.cool[key] = math.max(tonumber(s.cool[key]) or 0, gs + A.CareerRestS())   -- CM1 rest
    elseif kind == "ENDORSE" then
        local e = s.endorse[key]
        if declinedByPlayer and e then s.declined["E:" .. tostring(key) .. ":" .. tostring(e.rank)] = gs + A.CAREER_CFG.declineFor end
        s.endorse[key] = nil
    end
    A.CareerSave()
end
-- live: the letter carrying a proposal or a recommendation was delivered (or lost with its ship: nobody will know)
local function onLetter(param, lost)
    local key = tostring(param or ""):match("key=([^|]*)")
    if not key or key == "" then return end
    A.CareerEnsure(function(s)
        if not lost and promotionParadeDelivered(s, A._corps, key) then return end
        if A.CareerLetter(s, A._corps, key, lost, dayNow()) then
            log("letter " .. key .. (lost and " LOST with the ship" or " delivered"))
            A.CareerSave()
            if not lost and A.CorpsSave then A.CorpsSave() end
            if AIC_Hub_Menu and AIC_Hub_Menu.refresh and AIC_Hub_Menu.tab == "CORPS" then pcall(AIC_Hub_Menu.refresh) end
        end
    end)
end
if RegisterEvent then
    RegisterEvent("AIChat.comms_delivered", function(_, p) pcall(onLetter, p, false) end)
    RegisterEvent("AIChat.comms_lost", function(_, p) pcall(onLetter, p, true) end)
end

A.CareerEnsure()   -- loaded at start, as the corps and the honours are: the events above need it from the first frame
log("aic_career.lua loaded")
