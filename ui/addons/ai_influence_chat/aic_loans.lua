-- aic_loans.lua - #892 SPEC-892 LOANS AND DEBT (N4), slices S1-S4 of the final design (Notion 4064618ed15b8101a5b1c322882c185a).
--
-- The commander borrows from a foreign lender in conversation and repays on a schedule; the lender decides what follows a
-- default. THE LENDER DECIDES (house law): a Teladi or Vigor manager or representative is given his house's books as facts - the
-- most he may lend now, the rates he may charge, the ships the commander could pledge - and chooses from that closed menu:
-- refuse, or offer a sum, a term, a rate band and a pledge. Code validates and never clamps (a sum over the line is refused, in
-- brackets, and the fact goes into his next turn); the dice are the backstop - a loan is a persuasion attempt and an offer stands
-- only on a persuade SUCCESS or EXCEPTIONAL on that line (PARTIAL: half the line, no fair rate). On a default the named banker
-- decides again, in the background, from a closed menu (reschedule, write off, wait, seize the pledge, demand a ship, post him
-- as a debtor) - re-asked twice, then HELD: never decided for him.
-- CONSERVATION: no NPC faction has a real account (9.00), so the mod's treasury reserve is the conservation layer. The lender's
-- reserve falls by what MD really paid (TreasuryMove), and the principal still lent out is HELD out of its refill
-- (TreasuryAccrue's cap); every installment really taken raises the reserve again. Every credit moves in MD (transfer_money,
-- read back) and is written in Money_log ("loan received", "loan repayment", "loan returned"). Pay-once on both lanes.
-- Every state change is announced to the commander (toast, comm, logbook). Own crew never lend or bill: their block is empty.
-- Its own file: aic_uix.lua is past the editor limit (one-line hooks only).

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][LOANS] " .. tostring(m)) end end
-- #85 (GH #85): a realm's NAME as the player reads it, never its raw id; a stored name that is the id itself is no name
-- (aic_uix FacDisplay; the same rule here for a harness that loads this file alone)
local function facName(nm, fac, dflt)
    if A.FacDisplay then return A.FacDisplay(nm, fac, dflt) end
    nm, fac = tostring(nm or ""), tostring(fac or "")
    if nm ~= "" and nm ~= fac then return nm end
    return (fac ~= "" and ((A.FactionName and A.FactionName(fac)) or fac)) or dflt or ""
end

-- SETTINGS (aic_tune.lua, ECONOMIC > LOANS): each is read where it is used.
--   ON loans at all | WHO 1 banks, 2 banks and the syndicate, 3 every friendly realm | SHARE % of its reserve a lender risks |
--   RATE interest x | TERM_MAX longest loan (h) | PERIOD_H an installment every (h) | MISSES missed before default |
--   MAX loans at once (unsettled defaults count) | DEFAULT 1 lenient, 2 firm, 3 harsh | HEAR 1 the lender, 2 its friends too,
--   3 every lender | LOSS_H a written-off debt weighs on the lender for (h)
A.LOAN = { ON = true, WHO = 2, SHARE = 25, RATE = 1, TERM_MAX = 48, PERIOD_H = 6, MISSES = 2, MAX = 3, DEFAULT = 3, HEAR = 2, LOSS_H = 72 }
-- fixed terms of the design
A.LOAN_K = { MIN = 100000, CEIL = 50000000, PAY_MAX = 100000000, TERMS = { 12, 24, 48 },
             BANDS = { fair = 4, standard = 8, steep = 15, predatory = 30 }, BAND_ORDER = { "fair", "standard", "steep", "predatory" },
             BANK = { teladi = true }, SYNDICATE = { loanshark = true }, ROLES = { manager = true, ["faction representative"] = true, ["head of state"] = true },
             OFFER_S = 900, SIGN_S = 6 * 3600, TIMEOUT_S = 60, RETRIES = 3, HIST = 24, KEEP = 20, PLEDGE_MIN = 0.75, SHIPS = 3,
             MERIT_MIN = -30, MERIT_MAX = 35, SEIZE_TRIES = 3, ASKS = 3, MARK_MIN = 0.01, MARK_MAX = 0.05, MARK_FULL = 20000000 }
local K = A.LOAN_K
A.LOAN_V = 1
A._loan = A._loan or { n = 0, seq = 0, list = {}, offers = {}, rec = {}, loss = {} }
local TOKEN = "aic_loans"

local function now() return (A.GameSeconds and A.GameSeconds()) or 0 end
local function credits(n)
    n = math.floor(tonumber(n) or 0)
    local s = tostring(math.abs(n)):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return ((n < 0) and "-" or "") .. s .. " Cr"
end
A.LoanCredits = credits
local function rel() return A.REL or { ALLY = 0.5, FRIEND = 0.01, ENEMY = -0.01, WAR = -0.1 } end

-- ---------------------------------------------------------------- the store (#781 guarded: never written before it is read)
local function save()
    if not (A.StoreCard and A.NewCard) then return false end
    local S = A._loan
    local c = A.NewCard()
    c.v, c.n, c.seq, c.list, c.offers, c.rec, c.loss = A.LOAN_V, S.n, S.seq, S.list, S.offers, S.rec, S.loss
    local sent=A.StoreCard(TOKEN, c)
    if sent==true and A.TreasuryLoanBooked then A.TreasuryLoanBooked(S.list) end
    return sent
end
A.LoanSave = save
-- pure: a stored card merged into the live store (live records made before the read landed are kept, after the stored ones)
function A.LoanMerge(S, card)
    if type(card) ~= "table" then return S end
    local mine = S.list
    S.list = {}
    local seen = {}
    for _, l in ipairs(type(card.list) == "table" and card.list or {}) do if type(l) == "table" then S.list[#S.list + 1] = l; seen[tostring(l.ref)] = true end end
    for _, l in ipairs(mine or {}) do if not seen[tostring(l.ref)] then S.list[#S.list + 1] = l end end
    S.offers = S.offers or {}
    for r, o in pairs(type(card.offers) == "table" and card.offers or {}) do if S.offers[r] == nil then S.offers[r] = o end end
    S.rec = S.rec or {}
    for f, r in pairs(type(card.rec) == "table" and card.rec or {}) do
        local m = S.rec[f]
        if m == nil then S.rec[f] = r
        elseif type(r) == "table" then
            m.repaid = math.max(tonumber(m.repaid) or 0, tonumber(r.repaid) or 0)
            m.defaults = math.max(tonumber(m.defaults) or 0, tonumber(r.defaults) or 0)
            m.by = m.by or {}
            for b, n in pairs(type(r.by) == "table" and r.by or {}) do m.by[b] = math.max(tonumber(m.by[b]) or 0, tonumber(n) or 0) end
            m.refused = m.refused or {}
            for _, t in ipairs(type(r.refused) == "table" and r.refused or {}) do m.refused[#m.refused + 1] = t end
        end
    end
    S.loss = S.loss or {}
    for f, ls in pairs(type(card.loss) == "table" and card.loss or {}) do if S.loss[f] == nil then S.loss[f] = ls end end
    S.n = math.max(tonumber(card.n) or 0, tonumber(S.n) or 0)
    S.seq = math.max(tonumber(card.seq) or 0, tonumber(S.seq) or 0)
    return S
end
function A.LoanHydrate()
    if A._loanHydrated or not A.LoadCard then return end
    A._loanHydrated = true
    A.LoadCard(TOKEN, function(card)
        A.LoanMerge(A._loan, card)
        A._loanRestored=type(card)=="table" and card.list or nil
        A._loanLoaded = true
        log("loans restored: " .. #A._loan.list .. " loan(s) on the books")
        -- every offer still on the books is checked against MD's pay-once record: a save that fell between MD paying and these
        -- books being written must not leave the money with him and no loan on the books (#892 review)
        for r, o in pairs(A._loan.offers or {}) do
            if type(o) == "table" then pcall(function() AddUITriggeredEvent("ai_influence", "loan_check", { ref = tostring(r), fac = tostring(o.fac or "") }) end) end
        end
    end)
end

-- ---------------------------------------------------------------- pure readers
-- pure: a sum as a floor model writes it -> credits (nil = not a sum). 5000000 | "5,000,000" | "5m" | "5 million" | "500k" | "1.5 bn"
local UNIT = { [""] = 1, cr = 1, credit = 1, credits = 1, k = 1e3, thousand = 1e3, m = 1e6, mil = 1e6, mio = 1e6, mn = 1e6, million = 1e6,
               millions = 1e6, b = 1e9, bn = 1e9, billion = 1e9 }
function A.ParseCredits(v)
    if type(v) == "number" then return (v >= 0) and math.floor(v) or nil end
    local s = tostring(v or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if s == "" then return nil end
    local num, unit = s:match("^([%d][%d,%.]*)%s*(%a*)")
    if not num then return nil end
    if UNIT[unit] == nil then
        for _, suf in ipairs({ "credits", "credit", "cr" }) do
            if #unit >= #suf and unit:sub(-#suf) == suf then unit = unit:sub(1, #unit - #suf) break end
        end
    end
    local f = UNIT[unit]
    if not f then return nil end
    if num:find(",", 1, true) and not num:find("%.") then num = num:gsub(",", "")
    elseif num:find(",", 1, true) then num = num:gsub(",", "") end
    local n = tonumber(num)
    if not n then return nil end
    return math.floor(n * f + 0.5)
end
-- pure: the first sum named in the commander's own line (an ID code is never a sum; a bare number under 10,000 is not either)
function A.ParseCreditsIn(text)
    local t = " " .. tostring(text or ""):lower():gsub("%a%a%a%-%d+", " ") .. " "
    for num, unit in t:gmatch("([%d][%d,%.]*)%s*(%a*)") do
        local u = unit
        if UNIT[u] == nil and #u > 2 and u:sub(-2) == "cr" then u = u:sub(1, #u - 2) end
        if u ~= "h" and u ~= "hours" and u ~= "hour" and u ~= "days" and u ~= "day" and u ~= "percent" then
            local v = A.ParseCredits(num .. " " .. unit)
            if v and (UNIT[u] and u ~= "" or v >= 10000) then return v end
        end
    end
    return nil
end
-- pure: a term as written -> hours (12 | "24h" | "24 hours" | "2 days")
function A.LoanParseTerm(v)
    if type(v) == "number" then return math.floor(v) end
    local s = tostring(v or ""):lower()
    local n, u = s:match("([%d%.]+)%s*(%a*)")
    n = tonumber(n)
    if not n then return nil end
    if u:sub(1, 1) == "d" then n = n * 24 end
    return math.floor(n + 0.5)
end
-- pure: the rate bands a lender may charge (fair/standard/steep everywhere; predatory from the syndicate only)
function A.LoanRates(fac, partial)
    local out = {}
    for _, b in ipairs(K.BAND_ORDER) do
        if not (b == "predatory" and not K.SYNDICATE[tostring(fac or "")]) and not (partial and b == "fair") then out[#out + 1] = b end
    end
    return out
end
-- pure: the schedule. total = P x (1 + rate x term/24); n = max(1, floor(term/period)) installments; the last takes the remainder.
-- pct (optional) = the rate a banker already OFFERED: his terms stand even if the Interest setting changes before the signature
function A.LoanSchedule(P, term_h, band, period_h, pctAt)
    P = math.floor(tonumber(P) or 0)
    term_h = tonumber(term_h) or 24
    period_h = math.max(1, tonumber(period_h) or tonumber(A.LOAN.PERIOD_H) or 6)
    local pct = tonumber(pctAt) or (K.BANDS[tostring(band)] or K.BANDS.standard) * (tonumber(A.LOAN.RATE) or 1)
    local total = math.floor(P * (1 + pct / 100 * term_h / 24) + 0.5)
    local n = math.max(1, math.floor(term_h / period_h))
    local inst = math.ceil(total / n)
    return { total = total, n = n, inst = inst, pct = pct, period_h = period_h, term_h = term_h, last = total - inst * (n - 1) }
end
function A.LoanAsked(said)
    local t = " " .. tostring(said or ""):lower() .. " "
    -- idioms that ask for no money ("lend me a hand", "lend an ear", "borrow a moment")
    t = t:gsub("lend %a* ?a hand", " "):gsub("lend %a* ?an ear", " "):gsub("lend %a* ?your ear", " "):gsub("borrow a moment", " "):gsub("borrow your time", " ")
    for _, w in ipairs({ " loan", " lend", " borrow", "line of credit", "credit line", " financing", " finance me", " finance my", " a stake " }) do
        if t:find(w, 1, true) then return true end
    end
    return false
end
-- pure: "all" (pay it off) | "arrears" (catch up) | nil
function A.LoanRepayAsked(said)
    local t = " " .. tostring(said or ""):lower() .. " "
    local any = false
    for _, w in ipairs({ "repay", "pay back", "pay off", "pay you back", "settle my", "settle the", "clear my debt", "clear the debt", "pay what i owe", "pay my debt", "pay the debt" }) do
        if t:find(w, 1, true) then any = true break end
    end
    if not any then return nil end
    for _, w in ipairs({ "arrears", "catch up", "overdue", "missed", "behind" }) do if t:find(w, 1, true) then return "arrears" end end
    return "all"
end

local RUNNING = { active = true }
local UNSETTLED = { default = true }
function A.LoanRunning(l) return type(l) == "table" and RUNNING[l.state] == true end
function A.LoanUnsettled(l) return type(l) == "table" and UNSETTLED[l.state] == true end
local function open(l) return A.LoanRunning(l) or A.LoanUnsettled(l) end
function A.LoanWith(fac, list)
    local out = {}
    for _, l in ipairs(list or A._loan.list) do if l.fac == fac and open(l) then out[#out + 1] = l end end
    return out
end
function A.LoanCount(list)
    local n = 0
    for _, l in ipairs(list or A._loan.list) do if open(l) then n = n + 1 end end
    return n
end
-- pure: the principal a lender still has out to the commander, plus a written-off loss that weighs on it while it decays
function A.LoanHeldOf(fac, S, t)
    S = S or A._loan
    t = tonumber(t) or now()
    local h = 0
    for _, l in ipairs(S.list or {}) do if l.fac == fac and open(l) then h = h + math.max(0, tonumber(l.pout) or 0) end end
    local span = math.max(1, (tonumber(A.LOAN.LOSS_H) or 72) * 3600)
    for _, x in ipairs((S.loss or {})[fac] or {}) do
        local age = math.max(0, t - (tonumber(x.t) or t))
        if age < span then h = h + (tonumber(x.amt) or 0) * (1 - age / span) end
    end
    return math.floor(h)
end
function A.LoanHeld(fac) return A.LoanHeldOf(tostring(fac or ""), A._loan, now()) end
-- the record a lender holds: { repaid, defaults, by = {banker = n}, refused = {t} }
local function recOf(fac)
    local R = A._loan.rec
    R[fac] = R[fac] or { repaid = 0, defaults = 0, by = {}, refused = {} }
    local r = R[fac]
    r.by, r.refused = r.by or {}, r.refused or {}
    return r
end
-- pure: the defaults a lender hears of elsewhere (setting HEAR): 1 none, 2 from its friends (relation FRIEND or allies), 3 all
function A.LoanHeardDefaults(fac, rec, pic, hear)
    hear = tonumber(hear) or tonumber(A.LOAN.HEAR) or 2
    if hear <= 1 then return 0 end
    local friends = {}
    if type(pic) == "table" then
        for g, r in pairs(pic.rels or {}) do if (tonumber(r) or -1) >= rel().FRIEND then friends[g] = true end end
        for _, g in ipairs(pic.allies or {}) do friends[g] = true end
    end
    local n = 0
    for g, r in pairs(rec or {}) do
        if g ~= fac and type(r) == "table" and (hear >= 3 or friends[g]) then n = n + (tonumber(r.defaults) or 0) end
    end
    return n
end
-- pure: who may lend. -> kind ("bank" | "syndicate" | "realm") or nil, why. relp = his standing with them (nil = unknown, 0)
function A.LoanLenderKind(fac, relp, who)
    fac = tostring(fac or "")
    who = tonumber(who) or tonumber(A.LOAN.WHO) or 2
    local v = A._vassals and A._vassals[fac]
    if type(v) == "table" and v.s == "player" then return nil, "a realm sworn to you does not lend to its overlord" end
    local r = tonumber(relp) or 0
    local kind
    if K.BANK[fac] then kind = "bank"
    elseif K.SYNDICATE[fac] and who >= 2 then kind = "syndicate"
    elseif who >= 3 and not K.SYNDICATE[fac] then
        if r < rel().FRIEND then return nil, "it lends only to friends" end
        kind = "realm"
    else return nil, "it is no lender" end
    if kind == "syndicate" then
        if r <= rel().WAR then return nil, "you are at war with it" end
    elseif r <= rel().ENEMY then return nil, "your standing with it is too low" end
    return kind
end
-- the speaker at hand: a lender's post (manager or representative), never own crew, the commander's own station, or a letter
function A.LoanSpeaker(ctx)
    if type(ctx) ~= "table" then return nil, "no one" end
    if ctx.courier then return nil, "a letter" end
    if tostring(ctx.npc_owned or "") == "1" then return nil, "own crew" end
    local fac = tostring(ctx.real_facid or "")
    if fac == "" or fac == "player" then return nil, "your own" end
    local role = tostring(ctx.role or ctx.npc_role or ""):lower()
    if not K.ROLES[role] then return nil, "not a post that lends" end
    return fac
end
local function relOf(fac)
    if A.SupplyRelOf then local ok, r = pcall(A.SupplyRelOf, fac); if ok and tonumber(r) then return tonumber(r) end end
    local pic = A.TreasuryPic and A.TreasuryPic(fac)
    return type(pic) == "table" and tonumber(pic.relp) or nil
end
A.LoanRelOf = relOf
local function atWar(relp) return (tonumber(relp) or 0) <= rel().WAR end
-- pure: the most this lender may lend now: SHARE of its live reserve, the trust ladder, the hard ceiling; a PARTIAL halves it
function A.LoanCreditLine(r, relp, partial)
    local share = math.floor((tonumber(r) or 0) * (tonumber(A.LOAN.SHARE) or 25) / 100)
    local trust = K.CEIL
    if A.NegTrustCeiling and A.NEG_TRUST_CEILING ~= false then
        local ok, t = pcall(A.NegTrustCeiling, relp)
        if ok and type(t) == "table" and tonumber(t.cap) then trust = tonumber(t.cap) end
    end
    local line = math.min(share, trust, K.CEIL)
    if partial then line = math.floor(line / 2) end
    return math.max(0, math.floor(line / 100000) * 100000), { share = share, trust = trust }
end
-- the ships the commander could pledge: the latest wire (MD Loan_here), minus those pledged elsewhere, top SHIPS by value
function A.LoanPledges(here, list, n)
    local taken = {}
    for _, l in ipairs(list or A._loan.list) do if open(l) and type(l.pledge) == "table" then taken[l.pledge.code] = true end end
    local ships = {}
    for _, s in ipairs(type(here) == "table" and here.ships or {}) do if not taken[s.code] then ships[#ships + 1] = s end end
    table.sort(ships, function(a, b) return (a.value or 0) > (b.value or 0) end)
    local out = {}
    for i = 1, math.min(n or K.SHIPS, #ships) do out[i] = ships[i] end
    return out
end
-- pure: MD's wire -> { ships = { {code, name, value} } }
function A.LoanHereParse(param)
    local p = tostring(param or "")
    local ships = {}
    local body = p:match("ships=([^|]*)") or ""
    for rec in body:gmatch("([^%^]+)") do
        local c, nm, v = rec:match("^([^~]*)~([^~]*)~([^~]*)$")
        if c and c ~= "" and tonumber(v) then ships[#ships + 1] = { code = c, name = nm, value = math.floor(tonumber(v)) } end
    end
    return { ships = ships, forRef = p:match("fr=([^|]*)"), t = now() }
end
-- pure: a pledge named by the model -> the ship from the list (code, or an exact name that matches one ship); "none" -> false
function A.LoanPledgeOf(v, pledges)
    if v == nil or v == false then return false end
    local s = tostring(v):gsub("^%s+", ""):gsub("%s+$", "")
    local low = s:lower()
    if low == "" or low == "none" or low == "no" or low == "nothing" or low == "null" or low == "false" then return false end
    local code = s:upper():match("(%u%u%u%-%d+)")
    for _, p in ipairs(pledges or {}) do if code and p.code == code then return p end end
    local hit
    for _, p in ipairs(pledges or {}) do
        if tostring(p.name):lower() == low then if hit then return nil end; hit = p end
    end
    return hit
end

-- ---------------------------------------------------------------- the lender's view of the commander (facts for D1)
local STAND_MERIT = { ally = 10, member = 5, friendly = 0, neutral = 0, unfriendly = -10, enemy = -25 }
-- -> view or nil, why (why is in-world: the reason his house will not lend now)
function A.LoanView(ctx, fac)
    fac = fac or A.LoanSpeaker(ctx)
    if not fac then return nil, "not a lender" end
    if A.LOAN.ON == false then return nil, "his house is not lending now" end
    if not A.TREASURY_ENABLED then return nil, "his house's books are closed" end   -- law: no treasury, no loan
    local pic = A.TreasuryPic and A.TreasuryPic(fac)
    if not pic then return nil, "his house's books are not open to you yet" end
    local relp = relOf(fac)
    local kind, why = A.LoanLenderKind(fac, relp)
    if not kind then return nil, why end
    local mine = A.LoanWith(fac)
    for _, l in ipairs(mine) do
        if A.LoanUnsettled(l) then return nil, "you are in default with his house" end
        return nil, "you already have a loan from his house"
    end
    local cnt = A.LoanCount()
    if cnt >= (tonumber(A.LOAN.MAX) or 3) then return nil, "you already carry " .. cnt .. " loans" end
    local e = A.TreasuryEntry and A.TreasuryEntry(fac)
    local r = math.floor((e and tonumber(e.r)) or 0)
    local line = A.LoanCreditLine(r, relp, false)
    if line < K.MIN then return nil, "his house cannot spare a loan now" end
    local termMax = math.min(48, tonumber(A.LOAN.TERM_MAX) or 48)
    local terms = {}
    for _, h in ipairs(K.TERMS) do if h <= termMax then terms[#terms + 1] = h end end
    local rec = recOf(fac)
    local heard = A.LoanHeardDefaults(fac, A._loan.rec, pic, A.LOAN.HEAR)
    return { fac = fac, fname = facName(pic.name or (ctx and ctx.faction), fac), kind = kind, relp = relp,
             ui = (A.NegUIStanding and math.floor(A.NegUIStanding(relp or 0) + 0.5)) or 0, r = r, line = line,
             rates = A.LoanRates(fac, false), terms = terms, pledges = A.LoanPledges(A._loanHere, nil, K.SHIPS),
             repaid = tonumber(rec.repaid) or 0, defaults = tonumber(rec.defaults) or 0, heard = heard, running = cnt }
end
-- pure: the merit of a loan ask (one merit slot a line). -> { bonus, parts, pledge (the code his merit counted) }
function A.LoanMerit(said, v, rec, banker, t)
    if type(v) ~= "table" then return nil end
    rec = rec or {}
    t = tonumber(t) or now()
    local bonus, parts = 0, {}
    local band = A.PowerBand and A.PowerBand(v.relp or 0)
    if band and STAND_MERIT[band] then bonus = bonus + STAND_MERIT[band]; parts[#parts + 1] = string.format("standing %+d (%s)", STAND_MERIT[band], band) end
    local rp = tonumber(rec.repaid) or 0
    if rp > 0 then local b = math.min(15, 5 * rp); bonus = bonus + b; parts[#parts + 1] = string.format("repaid %+d (%d loan(s) repaid to his house)", b, rp) end
    local mb = tonumber((rec.by or {})[tostring(banker or "")]) or 0
    if mb > 0 then local b = math.min(20, 10 * mb); bonus = bonus + b; parts[#parts + 1] = string.format("his own client %+d (%d repaid to him)", b, mb) end
    local df = tonumber(rec.defaults) or 0
    if df > 0 then local b = -math.min(30, 15 * df); bonus = bonus + b; parts[#parts + 1] = string.format("defaults %+d (%d with his house)", b, df) end
    if (v.heard or 0) > 0 then local b = -math.min(20, 10 * v.heard); bonus = bonus + b; parts[#parts + 1] = string.format("heard of %+d (%d default(s) elsewhere)", b, v.heard) end
    local nr = 0
    for _, x in ipairs(rec.refused or {}) do if t - (tonumber(x) or 0) < 86400 then nr = nr + 1 end end
    if nr > 0 then local b = -math.min(20, 10 * nr); bonus = bonus + b; parts[#parts + 1] = string.format("asked again %+d (%d refusal(s) today)", b, nr) end
    if (v.running or 0) > 0 then local b = -5 * v.running; bonus = bonus + b; parts[#parts + 1] = string.format("carries %+d (%d loan(s) running)", b, v.running) end
    local pledge
    local want = A.ParseCreditsIn(said)
    local low = tostring(said or ""):lower()
    for _, p in ipairs(v.pledges or {}) do
        if low:find(tostring(p.code):lower(), 1, true) or (tostring(p.name) ~= "" and low:find(tostring(p.name):lower(), 1, true)) then
            if want and (p.value or 0) >= want then pledge = p.code; bonus = bonus + 10; parts[#parts + 1] = string.format("pledge %+d (the %s, worth %s)", 10, p.name, credits(p.value)) end
            break
        end
    end
    bonus = math.max(K.MERIT_MIN, math.min(K.MERIT_MAX, bonus))
    return { bonus = bonus, parts = parts, pledge = pledge }
end
-- read once by the dice for THIS line's persuade chance (aic_uix.lua DndTurnCheck), then cleared. nil = no loan ask this line
function A.LoanMeritBonus()
    local m = A._loanMeritNow
    A._loanMeritNow = nil
    if type(m) ~= "table" then return nil end
    log("LOAN MERIT " .. string.format("%+d", m.bonus) .. " on the persuade chance: " .. ((#m.parts > 0) and table.concat(m.parts, "; ") or "nothing for or against"))
    return m.bonus
end
-- was the lender's block in THIS line's prompt? (the dice floor for a loan ask)
function A.LoanBlockShown(text) local n = A._loanNow; return type(n) == "table" and n.mode == "lend" and n.text == text end

-- ---------------------------------------------------------------- D1: the banker's prompt block (at most ~220 tokens)
local function owedOf(l) return math.max(0, math.floor(tonumber(l.owed) or 0)) end
local function nextInst(l) return math.min(owedOf(l), (tonumber(l.inst) or 0) * (1 + (tonumber(l.arrears) or 0))) end
function A.LoanPromptBlock(ctx, said, token)
    A._loanNow, A._loanMeritNow = nil, nil
    local fac = A.LoanSpeaker(ctx)
    if not fac then return "" end
    if not A._loanHydrated then A.LoanHydrate() end
    local mine = A.LoanWith(fac)
    local asked = A.LoanAsked(said)
    if #mine == 0 and not asked then
        -- the feature is found in play: a lender's people know their house lends (one line; the books open when he asks)
        if A.LOAN.ON ~= false and A.TREASURY_ENABLED and A.LoanLenderKind(fac, relOf(fac)) then return " Your house extends credit to captains in good standing." end
        return ""
    end
    local who = tostring(ctx.target or "")
    if #mine > 0 then
        local L = {}
        for _, l in ipairs(mine) do
            L[#L + 1] = credits(owedOf(l)) .. " still owed of " .. credits(l.total) .. " (" .. tostring(l.k or 0) .. " of " .. tostring(l.n) .. " installments of "
                .. credits(l.inst) .. " taken" .. (((l.arrears or 0) > 0) and (", " .. l.arrears .. " missed") or "")
                .. ((l.state == "default") and ", IN DEFAULT" or "") .. ((type(l.pledge) == "table") and (", pledge " .. l.pledge.name .. " " .. l.pledge.code) or "")
                .. ")" .. ((type(l.offer) == "table") and ((l.offer.kind == "resched") and (" - your house's new terms await his signature: " .. credits(l.offer.total) .. " in " .. l.offer.n .. " installments")
                    or (" - your house demands his " .. tostring(l.offer.name) .. " " .. tostring(l.offer.code))) or "")
        end
        A._loanNow = { text = said, fac = fac, mode = "books", repay = A.LoanRepayAsked(said), by = who }
        log("LOAN books in the prompt (" .. #mine .. " loan(s) with " .. fac .. ")" .. (A._loanNow.repay and (" - he asks to repay (" .. A._loanNow.repay .. ")") or ""))
        return " YOUR HOUSE'S BOOKS - THE COMMANDER'S DEBT: " .. table.concat(L, "; ") .. ". Installments are taken from his account on schedule."
            .. " If he asks to repay or catch up, his payment is put to him to confirm - you need not name a sum. No new loan while he owes your house."
            .. " Money moves ONLY through the books - never the transfer field."
    end
    local v, why = A.LoanView(ctx, fac)
    if not v then
        A._loanNow = { text = said, fac = fac, mode = "closed", why = why, by = who }
        log("LOAN asked, no lending: " .. tostring(why))
        return " LENDING: your house will not lend to the commander now - " .. tostring(why) .. ". If he asks for credit, refuse in your own words."
            .. " Never put money through the transfer field."
    end
    local rec = recOf(fac)
    A._loanMeritNow = A.LoanMerit(said, v, rec, who, now())
    A._loanNow = { text = said, fac = fac, mode = "lend", view = v, by = who, pledgeMerit = A._loanMeritNow and A._loanMeritNow.pledge or nil }
    local P = {}
    for _, p in ipairs(v.pledges) do P[#P + 1] = p.code .. " " .. p.name .. " " .. credits(p.value) end
    local codes = { "none" }
    for _, p in ipairs(v.pledges) do codes[#codes + 1] = p.code end
    local rates = {}
    for _, b in ipairs(v.rates) do rates[#rates + 1] = b .. " " .. math.floor(K.BANDS[b] * (tonumber(A.LOAN.RATE) or 1) * 10 + 0.5) / 10 .. "%" end
    local tl = {}
    for _, h in ipairs(v.terms) do tl[#tl + 1] = tostring(h) end
    local fix = A._loanFix
    local fixs = (type(fix) == "table" and fix.fac == fac and now() - (fix.t or 0) < 1800) and (" YOUR CLERKS REFUSED YOUR LAST TERMS: " .. tostring(fix.why) .. ".") or ""
    log("LOAN lending block: line " .. v.line .. " (reserve " .. v.r .. "), " .. #v.pledges .. " pledge(s), rates " .. table.concat(v.rates, "/"))
    return " LENDING (your books): lend the commander at most " .. credits(v.line) .. " now (" .. tostring(A.LOAN.SHARE) .. "% of your " .. credits(v.r)
        .. " reserve; his standing " .. string.format("%+d", v.ui) .. "). HIS RECORD with your house: " .. v.repaid .. " repaid, " .. v.defaults
        .. " defaults; elsewhere: " .. ((v.heard > 0) and (v.heard .. " defaults") or "none") .. ". PLEDGES HE COULD OFFER: " .. ((#P > 0) and table.concat(P, "; ") or "none")
        .. ". TERMS: " .. table.concat(tl, "|") .. " h; rate/day " .. table.concat(rates, " | ") .. "; installments every " .. tostring(A.LOAN.PERIOD_H)
        .. " h from his account; " .. tostring(A.LOAN.MISSES) .. " missed = default, then you decide. A partial success: at most "
        .. credits(math.floor(v.line / 200000) * 100000) .. ", no fair rate." .. fixs
        .. " A request for credit IS a persuade attempt: declare the check. Money moves ONLY through \"loan\", never transfer."
        .. " To lend: \"loan\":{\"why\":\"<one sentence from these facts>\",\"decision\":\"offer\",\"amount\":<" .. K.MIN .. "-" .. v.line .. ">,"
        .. "\"term_h\":<" .. table.concat(tl, "|") .. ">,\"rate\":\"<" .. table.concat(v.rates, "|") .. ">\",\"collateral\":\"<" .. table.concat(codes, "|") .. ">\"}."
        .. " To refuse, say so (optionally \"loan\":{\"why\":\"...\",\"decision\":\"refuse\"})."
end

-- ---------------------------------------------------------------- validation (refuses, never clamps)
-- the model's own words echoed back (to him in brackets, and into his next turn): one short line, never a paragraph
local function echo(v) return (tostring(v):gsub("[%c%[%]|]", " "):sub(1, 40)) end
A.LoanEcho = echo
-- pure: the banker's answer against his view and THIS line's dice. -> terms or nil, why (in-world), code
function A.LoanValidate(lo, v, tier, ci, pledgeMerit)
    if type(lo) ~= "table" then return nil, "no terms", "none" end
    if type(v) ~= "table" then return nil, "he does not lend", "view" end
    if tostring(lo.decision or ""):lower() ~= "offer" then return nil, "no offer", "decision" end
    local partial = false
    if A.DND_ENABLED ~= false then
        if tostring(ci or "") ~= "persuade" or not (tier == "SUCCESS" or tier == "EXCEPTIONAL" or tier == "PARTIAL") then
            return nil, "he has not agreed to lend", "dice"
        end
        partial = (tier == "PARTIAL")
    end
    local amt = A.ParseCredits(lo.amount)
    if not amt then return nil, "no sum was named", "amount" end
    if amt < K.MIN then return nil, "his house lends no less than " .. credits(K.MIN), "amount" end
    local line = partial and math.floor(v.line / 200000) * 100000 or v.line
    if amt > line then return nil, credits(amt) .. " is more than his house will lend you now (at most " .. credits(line) .. ")", "amount" end
    local th = A.LoanParseTerm(lo.term_h or lo.term)
    local okT = false
    for _, h in ipairs(v.terms or {}) do if th == h then okT = true end end
    if not okT then return nil, "a term of " .. echo(lo.term_h or lo.term) .. " is not one his house writes (" .. table.concat(v.terms or {}, ", ") .. " h)", "term" end
    local band = tostring(lo.rate or ""):lower():gsub("%s+rate$", ""):gsub("^%s+", ""):gsub("%s+$", "")
    local okR = false
    for _, b in ipairs(A.LoanRates(v.fac, partial)) do if band == b then okR = true end end
    if not okR then return nil, "the " .. ((band ~= "") and echo(band) or "unnamed") .. " rate is not his to offer" .. (partial and " on these terms" or ""), "rate" end
    local pledge = A.LoanPledgeOf(lo.collateral or lo.pledge, v.pledges)
    if pledge == nil then return nil, "the pledge " .. echo(lo.collateral or lo.pledge) .. " is not a ship of yours he can take", "pledge" end
    if pledgeMerit and not (pledge and pledge.code == pledgeMerit) then return nil, "the pledge you offered is not on his terms", "pledge" end
    local sc = A.LoanSchedule(amt, th, band)
    return { amt = amt, term_h = th, rate = band, pct = sc.pct, total = sc.total, n = sc.n, inst = sc.inst, period_h = sc.period_h,
             pledge = pledge or nil, partial = partial }
end

-- ---------------------------------------------------------------- telling the commander
local function sayNow(text)
    local tm = rawget(_G, "X4_Terminal_Menu")
    if tm and tm.active then
        tm.history = tm.history or {}
        table.insert(tm.history, { role = "assistant", err = true, text = text })
        if tm.display then pcall(tm.display) end
    end
end
-- said on the next poll, so it lands under the banker's reply (OnReply runs before the reply is appended)
local function say(text) A._loanSay = A._loanSay or {}; A._loanSay[#A._loanSay + 1] = text end
function A.LoanSayFlush() local q = A._loanSay; A._loanSay = nil; for _, t in ipairs(q or {}) do sayNow(t) end end
local function notify(msg)
    log("TOLD: " .. tostring(msg))
    pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification", message = msg }) end)
end
local function comm(title, sender, body)
    log("COMM " .. tostring(title) .. " from " .. tostring(sender) .. ": " .. tostring(body):gsub("%s+", " "):sub(1, 200))
    -- CLAUDE VOICE-ALL V8 (AGENT-WAYS): the lender speaks; the plain line otherwise
    if A.VoiceFrom and A.VoiceFrom({ name = tostring(sender), role = "who holds the commander's loan" }, title, body, "high", "",
        "You are writing to the commander about the loan between you.", tostring(sender), "personnel") then return end
    pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = title, sender = tostring(sender), priority = "high", cmdid = "", body = body }) end)
end
local function remember(tok, text, w)
    if not (A.WithCard and A.AddCardFact) or tostring(tok or "") == "" then return end
    pcall(A.WithCard, tok, function(card) A.AddCardFact(card, text, "game_observed", w or 12, "relationship") end)
end
local function menuNow() return rawget(_G, "X4_Terminal_Menu") end
local function setPending(p, note)
    local tm = menuNow()
    if not tm then return false end
    if tm._pendingAction and not tm._pendingAction.loan then
        log("LOAN pending not set - another proposal is on the table")
        say("[Another proposal is on the table - answer it first, then ask again.]")
        return false
    end
    tm._pendingAction = p
    if note then say(note) end
    return true
end

-- ---------------------------------------------------------------- the banker's reply
local function findLoan(ref) for _, l in ipairs(A._loan.list) do if tostring(l.ref) == tostring(ref) then return l end end end
A.LoanFind = findLoan
local function capOf(fac)
    if not A.TREASURY_ENABLED then return -1 end
    local e = A.TreasuryEntry and A.TreasuryEntry(fac)
    return math.floor((e and tonumber(e.r)) or 0)
end

-- CODEX LOAN-CAP: only this owner may sign a saved offer. Its captured cap is
-- display evidence; current backing and competing obligations decide dispatch.
function A.LoanConfirm(p)
    A.LoanHydrate()
    if A.TreasuryHydrate then A.TreasuryHydrate() end
    if not A._loanLoaded or not A._treasLoaded then
        setPending(p)
        return false,"The lender's books are still being read. Confirm again shortly."
    end
    if not A.LOAN.ON or not A.TREASURY_ENABLED then return false,"The lender is not offering new loans." end
    if type(p)~="table" or p.control~="loan_pay" or p.kind~="offer" then return false,"This is not an open loan offer." end
    local ref=tostring(p.ref or "")
    local o=A._loan.offers[ref]
    local tm=menuNow()
    if type(o)~="table" or findLoan(ref) or tostring(p.fac)~=o.fac or tonumber(p.amt)~=o.amt
       or not tm or tostring((tm.currentContext or {}).real_facid or "")~=o.fac then
        return false,"That loan offer is no longer available."
    end
    local d=A._treasL.loanDraws and A._treasL.loanDraws[ref]
    if not d and now()-(tonumber(o.t) or 0)>K.OFFER_S then return false,"That loan offer has expired." end
    if d and d.paid~=nil then return false,"The lender's payment is already on record." end
    if not d then
        local e=A.TreasuryEntry and A.TreasuryEntry(o.fac)
        local pic=A.TreasuryPic and A.TreasuryPic(o.fac)
        if not e or not A.RewardHeldSum or not A.TreasuryLoanHeld then
            setPending(p)
            return false,"The lender cannot confirm its available funds yet."
        end
        local balance=(type(pic)=="table" and tonumber(pic.treas) and tonumber(pic.treas)>=0) and tonumber(pic.treas)
            or ((tonumber(e.r) or 0)+((A._treasL.pend and tonumber(A._treasL.pend[o.fac])) or 0))
        local cap=math.max(0,math.floor(balance-A.RewardHeldSum(A._rewardHeld,o.fac,nil,now())-(A.TreasuryLoanHeld(o.fac) or balance)))
        if cap<=0 then return false,"The lender has no uncommitted funds for this loan." end
        d=A.TreasuryLoanReserve(o,cap)
    else
        d=A.TreasuryLoanReserve(o,d.amt) -- REVIEW7b: a prior failed save is not a durable reservation.
    end
    if not d then setPending(p);return false,"The lender has not confirmed the transfer." end
    local sent=pcall(AddUITriggeredEvent,"ai_influence","loan_pay",{ref=ref,fac=d.fac,amt=d.terms.amt,cap=d.amt})
    d.checked=now()
    return sent,sent and "Your confirmation has been sent to the lender. Its payment is not yet confirmed." or "The lender has not confirmed the transfer."
end
-- END CODEX LOAN-CAP

local function nextSeq() A._loan.seq = (tonumber(A._loan.seq) or 0) + 1; return "S" .. A._loan.seq end
function A.LoanOnReply(obj, ctx, said, token)
    local dl = A._dndLast
    A._dndLast = nil
    if type(ctx) ~= "table" or ctx.courier then return end
    local cur = A._loanNow
    local lo = (type(obj) == "table" and type(obj.loan) == "table") and obj.loan or nil
    if type(cur) ~= "table" or cur.text ~= said then
        if lo and tostring(lo.decision or ""):lower() == "offer" then log("LOAN terms from someone who has no books to lend from - ignored") end
        return
    end
    local fac = cur.fac
    if cur.mode == "books" then
        local mine = A.LoanWith(fac)
        local l = mine[1]
        if not l then return end
        -- terms written while he owes the house are no offer: he is told so, never left wondering (#892 review)
        if lo and tostring(lo.decision or ""):lower() == "offer" then say("[No new loan: you still owe " .. l.fname .. " " .. credits(owedOf(l)) .. ".]") end
        local low = " " .. tostring(said or ""):lower() .. " "
        local askTerms = A.LoanAsked(said) or low:find("terms", 1, true) or low:find(" sign", 1, true) or low:find("debt", 1, true) or low:find(" ship", 1, true)
        if not cur.repay and type(l.offer) == "table" and now() <= (tonumber(l.offer.exp) or 0) and (not l.offer.shown or askTerms) then
            local o = l.offer
            o.shown = true
            local p = (o.kind == "demand")
                and { control = "loan_seize", loan = 1, kind = "demand", ref = l.ref, fac = fac, code = o.code, consent = 1, tx = l.ref .. "-D", by = l.by, vfaction = l.fname, why = "to settle a debt" }
                or { control = "loan_sign", loan = 1, kind = "resched", ref = l.ref, fac = fac, tx = l.ref .. "-R", by = l.by, vfaction = l.fname, why = "new terms for a debt" }
            setPending(p, (o.kind == "demand") and ("[" .. l.fname .. " demands the " .. tostring(o.name) .. " (" .. tostring(o.code) .. ") to settle your debt of " .. credits(owedOf(l)) .. ". Confirm or decline below.]")
                or ("[" .. l.fname .. "'s new terms: repay " .. credits(o.total) .. " in " .. o.n .. " installments of " .. credits(o.inst) .. ", one every " .. o.period_h .. " h. Confirm or decline below.]"))
            return
        end
        if cur.repay then
            if A._loan.coll and A._loan.coll.ref == l.ref then say("[A payment to " .. l.fname .. " is being taken now - ask again in a moment.]") return end
            -- the pledge is called in: no payment stops it now (a payoff racing the seizure would cost him the money AND the ship)
            if type(l.seize) == "table" then say("[" .. l.fname .. " has called in the " .. tostring(l.seize.name) .. " - no payment stops it now.]") return end
            local amt = ((cur.repay == "arrears") and (tonumber(l.arrears) or 0) > 0) and math.min(owedOf(l), (tonumber(l.inst) or 0) * l.arrears) or owedOf(l)
            amt = math.min(amt, K.PAY_MAX)   -- MD moves at most PAY_MAX at once: a larger debt is paid in more than one payment
            if amt <= 0 then return end
            local seq = nextSeq()
            if setPending({ control = "loan_collect", loan = 1, kind = "payoff", ref = l.ref, fac = fac, amt = amt, seq = seq, k = "pay", pc = "",
                            tx = l.ref .. "-P", by = l.by, vfaction = l.fname, why = "repaying a loan" },
                "[Repay " .. l.fname .. " " .. credits(amt) .. " now" .. ((amt >= owedOf(l)) and " - your loan is closed."
                    or (" - your missed installments are cleared; " .. credits(owedOf(l) - amt) .. " still owed after it.")) .. " Confirm or decline below.]") then
                l.paySeq, l.payT = seq, now()   -- no installment is taken while his own repayment waits for his press
                log("LOAN repayment put to him: " .. l.ref .. " " .. amt .. " Cr (" .. cur.repay .. ")")
            end
            save()
        end
        return
    end
    if cur.mode ~= "lend" then
        -- closed books: terms he writes anyway are refused in words, never dropped in silence (#892 review)
        if lo and tostring(lo.decision or ""):lower() == "offer" then say("[No loan: " .. tostring(cur.why or "his house will not lend now") .. ".]") end
        return
    end
    local tier = (type(dl) == "table" and dl.text == said) and dl.tier or nil
    local ci = (type(dl) == "table" and dl.text == said) and dl.ci or nil
    local rec = recOf(fac)
    local dec = lo and tostring(lo.decision or ""):lower() or ""
    if dec == "refuse" or (ci == "persuade" and (tier == "FAIL" or tier == "CATASTROPHIC")) then
        rec.refused[#rec.refused + 1] = now()
        while #rec.refused > 6 do table.remove(rec.refused, 1) end
        save()
        log("LOAN refused by " .. tostring(cur.by) .. " (" .. fac .. "): " .. ((dec == "refuse") and tostring(lo.why or "his decision") or ("the dice: " .. tostring(tier))))
        if dec ~= "offer" then return end
    end
    if dec ~= "offer" then return end
    local terms, why, code = A.LoanValidate(lo, cur.view, tier, ci, cur.pledgeMerit)
    if not terms then
        log("LOAN terms REFUSED (" .. tostring(code) .. "): " .. tostring(why) .. " | tier=" .. tostring(tier) .. " ci=" .. tostring(ci))
        say("[No loan: " .. tostring(why) .. ".]")
        if code ~= "dice" then A._loanFix = { fac = fac, why = why, t = now() } end
        return
    end
    for ref in pairs((A._treasL and A._treasL.loanDraws) or {}) do
        A._loan.n=math.max(tonumber(A._loan.n) or 0,tonumber(tostring(ref):match("^L(%d+)$")) or 0)
    end
    A._loan.n = (tonumber(A._loan.n) or 0) + 1
    local ref = "L" .. A._loan.n
    local v = cur.view
    A._loan.offers[ref] = { ref = ref, fac = fac, fname = v.fname, by = tostring(ctx.target or ""), tok = tostring(token or ""), role = tostring(ctx.role or ctx.npc_role or ""),
                            amt = terms.amt, term_h = terms.term_h, rate = terms.rate, pct = terms.pct, period_h = terms.period_h,
                            pledge = terms.pledge or nil, t = now(), why = tostring(lo.why or ""):sub(1, 200), tier = tier }
    save()
    local cap = capOf(fac)
    local p = { control = "loan_pay", loan = 1, kind = "offer", ref = ref, fac = fac, amt = terms.amt, cap = cap, tx = ref,
                by = tostring(ctx.target or ""), vfaction = v.fname, why = "a loan", deliverable = credits(terms.amt) .. " now" }
    setPending(p, "[Loan offered: " .. credits(terms.amt) .. " now from " .. v.fname .. "; you repay " .. credits(terms.total) .. " in " .. terms.n
        .. " installments of " .. credits(terms.inst) .. ", one every " .. terms.period_h .. " h, taken from your account"
        .. (terms.pledge and (" - pledge: the " .. terms.pledge.name .. " (" .. terms.pledge.code .. ")") or " - no pledge") .. ". Confirm or decline below.]")
    log("LOAN OFFER " .. ref .. " by " .. tostring(ctx.target) .. " (" .. fac .. "): " .. terms.amt .. " Cr, " .. terms.term_h .. " h, " .. terms.rate .. " " .. terms.pct
        .. "%/day -> " .. terms.total .. " in " .. terms.n .. " x " .. terms.inst .. (terms.pledge and (", pledge " .. terms.pledge.code) or "") .. " | tier=" .. tostring(tier) .. " cap=" .. cap)
end

-- ---------------------------------------------------------------- the agreement sheet and the inline gate (pending.loan)
local function offerOf(p)
    if type(p) ~= "table" or not p.loan then return nil end
    if p.kind == "offer" then return A._loan.offers[tostring(p.ref)] end
    return findLoan(p.ref)
end
function A.LoanSheet(p)
    local o = offerOf(p)
    if not o then return nil end
    local clauses = {}
    local function clause(t, n) clauses[#clauses + 1] = { n = string.format("%02d", #clauses + 1), text = t, note = n } end
    local fname = tostring(o.fname or p.vfaction or "the lender")
    local diff = {}
    if p.kind == "offer" then
        local sc = A.LoanSchedule(o.amt, o.term_h, o.rate, o.period_h, o.pct)
        clause(fname .. " lends you " .. credits(o.amt) .. " now.", "Paid from its treasury on signature.")
        clause("You repay " .. credits(sc.total) .. " in " .. sc.n .. " installments of " .. credits(sc.inst) .. ", one every " .. sc.period_h .. " h, taken from your account.",
               "A " .. o.rate .. " rate: " .. sc.pct .. "% a day over " .. o.term_h .. " h.")
        if type(o.pledge) == "table" then
            clause("Pledge: the " .. o.pledge.name .. " (" .. o.pledge.code .. "). If it is called in, the ship goes with her crew and her cargo, and no change is given.",
                   "Sell it, strip it or lose it and the loan is in default at once.")
        else clause("No pledge.", nil) end
        clause(tostring(A.LOAN.MISSES) .. " missed installments, or a sold or stripped pledge, means default - then " .. fname .. " decides what follows.", nil)
        diff[#diff + 1] = { label = "Credits", value = "+ " .. credits(o.amt), tone = "good" }
        diff[#diff + 1] = { label = "Owed", value = "- " .. credits(sc.total), tone = "bad" }
    elseif p.kind == "resched" and type(o.offer) == "table" then
        clause("Your debt to " .. fname .. " of " .. credits(owedOf(o)) .. " is rewritten.", nil)
        clause("You repay " .. credits(o.offer.total) .. " in " .. o.offer.n .. " installments of " .. credits(o.offer.inst) .. ", one every " .. o.offer.period_h .. " h, taken from your account.",
               "A " .. o.offer.rate .. " rate over " .. o.offer.term_h .. " h. The missed installments are cleared.")
        diff[#diff + 1] = { label = "Owed", value = "- " .. credits(o.offer.total), tone = "bad" }
    elseif p.kind == "demand" and type(o.offer) == "table" then
        clause("You hand over the " .. tostring(o.offer.name) .. " (" .. tostring(o.offer.code) .. ") to " .. fname .. ", with her crew and her cargo.", "No change is given.")
        clause("Your debt of " .. credits(owedOf(o)) .. " is settled.", nil)
        diff[#diff + 1] = { label = "Ship", value = "- " .. tostring(o.offer.name), tone = "bad" }
    elseif p.kind == "payoff" then
        clause("You pay " .. fname .. " " .. credits(p.amt) .. " now.", (tonumber(p.amt) or 0) >= owedOf(o) and "Your loan is closed."
               or ("Your missed installments are cleared; " .. credits(owedOf(o) - (tonumber(p.amt) or 0)) .. " still owed."))
        diff[#diff + 1] = { label = "Credits", value = "- " .. credits(p.amt), tone = "bad" }
    else return nil end
    clause("No third power's standing with either of you moves because of this.", "This stays between the two of you.")
    diff[#diff + 1] = { label = "Territory", value = "nothing changes hands", tone = "dim" }
    return { tx = tostring(p.tx or p.ref), who = fname, by = (tostring(p.by or "") ~= "") and tostring(p.by) or nil, role = nil, clauses = clauses, diff = diff }
end
local KINDS = { offer = "LOAN OFFERED", resched = "NEW TERMS", demand = "SHIP DEMANDED", payoff = "REPAYMENT" }
function A.LoanHubPending(p)
    local s = A.LoanSheet(p)
    if not s then return nil end
    local o = offerOf(p)
    local give, take
    if p.kind == "offer" then give, take = credits(o.amt) .. " now", credits(A.LoanSchedule(o.amt, o.term_h, o.rate, o.period_h, o.pct).total) .. " in installments"
    elseif p.kind == "resched" then give, take = "new terms for your debt", credits(o.offer.total) .. " in installments"
    elseif p.kind == "demand" then give, take = "your debt settled", "the " .. tostring(o.offer.name)
    else give, take = "your debt cleared", credits(p.amt) .. ", on signature" end
    return { kind = KINDS[p.kind] or "LOAN", tx = s.tx, rows = { { label = "They provide", value = give }, { label = "You provide", value = take, tone = "cost" },
             { label = "Clearance", value = "authorised", tone = "ok" } } }
end

-- ---------------------------------------------------------------- the money lanes come back (MD -> Lua)
-- the FIRST value of a key wins: MD sends its own fields first and free text (a ship's or a captain's name) last, so a name
-- such as "Behemoth|ok=1" can never stand in for a field MD set (#892 review: a renamed pledge faked a seizure)
local function q(param)
    local t = {}
    for k, v in tostring(param or ""):gmatch("([%w_]+)=([^|]*)") do if t[k] == nil then t[k] = v end end
    return t
end
A.LoanParam = q
-- a lender's reserve moves with the money MD really moved - ALWAYS (law: a loan is paid from the lender's treasury), even if the
-- treasuries were switched off between the offer and the signature; a lender paid from its own real account (acct=1) is not
-- counted twice; a failure is logged, never swallowed
local function move(payer, payee, amt, why, acct)
    if tostring(acct or "") == "1" then log("LOAN " .. tostring(why) .. ": " .. tostring(amt) .. " Cr moved on the lender's own account - its reserve is not touched") return end
    if not A.TreasuryMove then log("LOAN " .. tostring(why) .. ": NO TreasuryMove - the lender's reserve did not move by " .. tostring(amt) .. " Cr") return end
    local ok, e = pcall(A.TreasuryMove, payer, payee, amt, why, true)
    if not ok then log("LOAN TreasuryMove FAILED (" .. tostring(why) .. ", " .. tostring(amt) .. " Cr): " .. tostring(e)) end
end
local function payPrincipal(l, paid)
    local ow = math.max(1, owedOf(l))
    local share = math.floor((tonumber(l.pout) or 0) * math.min(1, paid / ow) + 0.5)
    l.pout = math.max(0, (tonumber(l.pout) or 0) - share)
    return share
end
local function hist(l, what, amt)
    l.hist = l.hist or {}
    l.hist[#l.hist + 1] = { t = now(), w = what, a = amt }
    while #l.hist > K.HIST do table.remove(l.hist, 1) end
end
local function trim()
    local S = A._loan
    while #S.list > K.KEEP do
        local drop
        for i, x in ipairs(S.list) do if not open(x) then drop = i break end end
        if not drop then break end
        table.remove(S.list, drop)
    end
end
-- pure-ish: a signed offer became a loan of `paid` (MD's readback)
function A.LoanOpenFrom(o, paid, t)
    local sc = A.LoanSchedule(paid, o.term_h, o.rate, o.period_h, o.pct)   -- the rate he offered, not the setting at the signature
    local l = { ref = o.ref, fac = o.fac, fname = o.fname, by = o.by, tok = o.tok, principal = paid, pout = paid, rate = o.rate, pct = sc.pct,
                term_h = o.term_h, period_h = sc.period_h, n = sc.n, inst = sc.inst, total = sc.total, owed = sc.total, paid = 0, k = 0,
                misses = 0, arrears = 0, t0 = t, due = t + sc.period_h * 3600, state = "active", pledge = o.pledge, hist = {}, waits = 0, asks = 0,
                said = (o.why ~= nil and tostring(o.why) ~= "") and tostring(o.why):sub(1, 200) or nil }   -- CLAUDE OWE (UI-CANVAS-15): his reason at the signing
    hist(l, "lent", paid)
    return l
end
function A.LoanOnPaid(param)
    local x = q(param)
    if not A._loanHydrated then A.LoanHydrate() end
    if A.TreasuryHydrate then A.TreasuryHydrate() end
    if not A._loanLoaded or not A._treasLoaded then
        A._loanPayQ=A._loanPayQ or {};A._loanPayQ[#A._loanPayQ+1]=param
        return
    end
    local paid, asked = math.floor(tonumber(x.paid) or 0), math.floor(tonumber(x.asked) or 0)
    local ref=tostring(x.ref or "")
    if findLoan(ref) or findLoan(ref.."x") then return end
    local d=A._treasL.loanDraws and A._treasL.loanDraws[ref]
    if d and d.booked then return end -- terminal debt history may already have been trimmed
    local o = A._loan.offers[ref] or (d and d.terms)
    if d and paid==0 and x.why=="dup" and d.paid==nil then
        pcall(AddUITriggeredEvent,"ai_influence","loan_check",{ref=ref,fac=d.fac})
        return
    end
    -- The reserve draw and its permanent replay marker are one treasury save.
    local settled=A.TreasuryLoanSettle and A.TreasuryLoanSettle(ref,tostring(x.fac or ""),paid,x.acct,o)
    if not settled then log("LOAN "..ref.." awaits its matched reserve settlement") return end
    A._loan.offers[ref] = nil
    local tm = menuNow()
    if tm and type(tm._pendingAction) == "table" and tm._pendingAction.loan and tostring(tm._pendingAction.ref) == tostring(x.ref) then tm._pendingAction = nil end
    if paid <= 0 then
        local why = ({ dup = "it was already paid", cap = "its treasury cannot bear it", fac = "the lender cannot be found" })[tostring(x.why)] or "no money moved"
        notify("[Loan] " .. facName(o and o.fname, x.fac) .. " lent you nothing: " .. why .. ".")
        log("LOAN " .. tostring(x.ref) .. " NOT paid (" .. tostring(x.why) .. ")")
        save()
        return
    end
    if not o then
        -- the offer is not on the books (lost to a reload): the money goes straight back, and he is told
        A._loan.n = (tonumber(A._loan.n) or 0) + 1
        local pic = A.TreasuryPic and A.TreasuryPic(x.fac)
        local l = A.LoanOpenFrom({ ref = tostring(x.ref) .. "x", fac = x.fac, fname = facName(type(pic) == "table" and pic.name, x.fac), by = "", tok = "",
                                   term_h = 24, rate = "fair", period_h = 1 }, paid, now())
        l.total, l.owed, l.n, l.inst, l.pct, l.due, l.back = paid, paid, 1, paid, 0, now(), true
        A._loan.list[#A._loan.list + 1] = l
        trim(); save()
        notify("[Loan] " .. credits(paid) .. " arrived from " .. l.fname .. " with no agreement on record - it is being returned.")
        return
    end
    local l = A.LoanOpenFrom(o, paid, now())
    A._loan.list[#A._loan.list + 1] = l
    trim(); save()
    notify("[Loan] " .. o.fname .. " lent you " .. credits(paid) .. ((paid < asked) and (" (of " .. credits(asked) .. " agreed - all its treasury could bear)") or "")
        .. ": repay " .. credits(l.total) .. " in " .. l.n .. " installments of " .. credits(l.inst) .. ", one every " .. l.period_h .. " h, from your account.")
    remember(o.tok, "[loan] I lent the commander " .. credits(paid) .. " on behalf of " .. o.fname .. ": " .. credits(l.total) .. " to be repaid in " .. l.n
        .. " installments" .. ((type(l.pledge) == "table") and (", against the " .. l.pledge.name .. " " .. l.pledge.code) or "") .. ".", 13)
    log("LOAN " .. l.ref .. " OPEN: " .. paid .. " Cr from " .. l.fac .. " -> owed " .. l.total .. " in " .. l.n .. " x " .. l.inst .. ", held by the lender " .. A.LoanHeld(l.fac))
end
-- MD's answer to loan_check (sent for every offer on the books when they are read): was = what MD paid on that ref (-1 = never).
-- Paid and not on the books: booked now, on the offer's own terms - money never stays with him with no loan behind it
function A.LoanOnChecked(param)
    local x = q(param)
    local was = math.floor(tonumber(x.was) or -1)
    local ref=tostring(x.ref or "")
    local d=A._treasL and A._treasL.loanDraws and A._treasL.loanDraws[ref]
    local o=A._loan.offers[ref] or (d and d.terms)
    if type(o)~="table" or findLoan(ref) or findLoan(ref.."x") then return end
    if was<0 then
        if d and d.paid==nil then
            -- Same fixed allocation/ref: native pay-once handles a delayed original.
            if A.TreasuryLoanReserve(o,d.amt) then pcall(AddUITriggeredEvent,"ai_influence","loan_pay",{ref=ref,fac=d.fac,amt=o.amt,cap=d.amt}) end
        end
        return
    end
    if was==0 and not d then return end -- an old unsigned offer remains unsigned
    log("LOAN "..ref.." native payment readback "..was.." Cr")
    A.LoanOnPaid("ref="..ref.."|fac="..o.fac.."|paid="..was.."|asked="..o.amt.."|why=checked|acct="..tostring(x.acct or "0"))
end

local function settle(l, state, why)
    l.state, l.ended, l.offer, l.seize, l.decideHeld = state, why, nil, nil, nil
    l.pout, l.pendSeq, l.paySeq = 0, nil, nil   -- l.seen is kept: a late repeat of a seq already applied is never applied twice
    hist(l, state, 0)
end
local function unmark(l)
    if type(l.mark) == "table" and (tonumber(l.mark.applied) or 0) > 0 then
        pcall(function() AddUITriggeredEvent("ai_influence", "loan_mark", { ref = l.ref, fac = l.fac, mode = "unmark", applied = l.mark.applied, captured = l.mark.captured, d = 0 }) end)
        l.mark.lifted = true
    end
end
function A.LoanRepaid(l)
    settle(l, "repaid", "repaid in full")
    local r = recOf(l.fac)
    r.repaid = (tonumber(r.repaid) or 0) + 1
    if tostring(l.by or "") ~= "" then r.by[l.by] = (tonumber(r.by[l.by]) or 0) + 1 end
    unmark(l)
    notify("[Loan] Your loan from " .. l.fname .. " is repaid in full.")
    remember(l.tok, "[loan] The commander repaid the " .. credits(l.total) .. " he owed my house in full.", 12)
end
function A.LoanOnCollected(param)
    local x = q(param)
    if not A._loanHydrated then A.LoanHydrate() end
    local l = findLoan(x.ref)
    local c = A._loan.coll
    if c and c.seq == x.seq then A._loan.coll = nil end
    if not l then log("LOAN collection for an unknown loan " .. tostring(x.ref) .. " - nothing to apply") return end
    local paid, asked = math.floor(tonumber(x.paid) or 0), math.floor(tonumber(x.asked) or 0)
    if not open(l) then
        -- money MD really took for a debt settled meanwhile (a write-off that crossed an installment in flight): it is never burned
        -- in silence - it goes onto the lender's books, and he is told who has it and why (#892 review)
        if paid > 0 and x.again ~= "1" and not (l.seen or {})[x.seq] then
            l.seen = l.seen or {}
            l.seen[x.seq] = true
            l.late = (tonumber(l.late) or 0) + paid
            move("player", l.fac, paid, "a payment after the debt was settled", x.acct)
            hist(l, "late payment", paid)
            local how = ({ written_off = "written off", seized = "settled with a ship", surrendered = "settled with a ship", repaid = "repaid", void = "void" })[l.state] or "settled"
            notify("[Loan] " .. l.fname .. " took " .. credits(paid) .. " from your account as the debt was " .. how .. " - it stays on " .. l.fname .. "'s books.")
            save()
        end
        log("LOAN collection " .. tostring(x.seq) .. " for a settled loan " .. tostring(x.ref) .. " (" .. tostring(l.state) .. ", paid " .. paid .. ") - no installment applied")
        return
    end
    if l.pendSeq == x.seq then l.pendSeq = nil end
    if l.paySeq == x.seq then l.paySeq, l.payT = nil, nil end
    local tm = menuNow()
    if tm and type(tm._pendingAction) == "table" and tm._pendingAction.loan and tm._pendingAction.seq == x.seq then tm._pendingAction = nil end
    if (l.seen or {})[x.seq] then log("LOAN collection " .. tostring(x.seq) .. " already applied") return end
    l.seen = l.seen or {}
    l.seen[x.seq] = true
    if x.gone == "1" then
        settle(l, "void", "the lender is gone")
        notify("[Loan] " .. l.fname .. " is gone: your debt to it is void.")
        save()
        return
    end
    if paid > 0 then
        move("player", l.fac, paid, "loan repayment", x.acct)
        local ps = payPrincipal(l, paid)
        l.owed = math.max(0, owedOf(l) - paid)
        l.paid = (tonumber(l.paid) or 0) + paid
        local covered = math.max(1, math.floor(paid / math.max(1, tonumber(l.inst) or paid) + 0.5))
        l.k = math.min(l.n, (tonumber(l.k) or 0) + covered)
        if x.k == "inst" then l.due = (tonumber(l.due) or now()) + l.period_h * 3600 end
        l.arrears, l.misses = 0, 0
        hist(l, (x.k == "inst") and "installment" or "payment", paid)
        log("LOAN " .. l.ref .. " PAID " .. paid .. " Cr (" .. tostring(x.k) .. "; principal " .. ps .. ") -> owed " .. l.owed .. ", lender holds " .. A.LoanHeld(l.fac))
        if l.owed <= 0 then
            if l.back then settle(l, "returned", "returned unasked-for money"); notify("[Loan] " .. credits(l.paid) .. " returned to " .. l.fname .. ".")
            else A.LoanRepaid(l) end
        else
            notify("[Loan] " .. ((x.k == "inst") and "Installment" or "Payment") .. " to " .. l.fname .. ": " .. credits(paid) .. " taken. Still owed: " .. credits(l.owed) .. ".")
        end
    elseif x.why == "limit" then
        -- MD would not move it (over what one payment may carry): nothing was taken, and that is no missed installment
        if x.k ~= "pay" then l.due = now() + (tonumber(l.period_h) or 1) * 3600 end
        notify("[Loan] " .. l.fname .. "'s clerks could not take " .. credits(asked) .. " in one payment - nothing was taken; it is tried again at the next installment.")
        log("LOAN " .. l.ref .. " collection " .. tostring(x.seq) .. " over the payment limit - nothing taken, no miss counted")
    elseif x.k == "inst" then
        l.misses = (tonumber(l.misses) or 0) + 1
        l.arrears = (tonumber(l.arrears) or 0) + 1
        l.due = (tonumber(l.due) or now()) + l.period_h * 3600
        hist(l, "missed", 0)
        notify("[Loan] Installment to " .. l.fname .. " MISSED: you did not have " .. credits(asked) .. ". Missed: " .. l.misses .. " of " .. tostring(A.LOAN.MISSES) .. ".")
        log("LOAN " .. l.ref .. " MISSED (" .. l.misses .. "/" .. tostring(A.LOAN.MISSES) .. ")")
    else
        -- money he must return (k=back) he could not pay now: tried again next period, never every second (#892 review)
        if x.k ~= "pay" then l.due = now() + (tonumber(l.period_h) or 1) * 3600 end
        notify("[Loan] You do not have " .. credits(asked) .. " to pay " .. l.fname .. ".")
    end
    -- the pledge is re-read at every installment: still his, still worth most of what it was pledged at
    local pv = tonumber(x.pv)
    if x.k == "inst" and open(l) and type(l.pledge) == "table" and pv and pv > -2 then
        l.pledge.last = pv
        if pv < 0 or pv < K.PLEDGE_MIN * (tonumber(l.pledge.value) or 0) then
            l.pledge.broken = true
            notify("[Loan] Your pledge, the " .. l.pledge.name .. " (" .. l.pledge.code .. "), " .. ((pv < 0) and "is no longer yours" or "has lost its worth")
                .. ": your loan from " .. l.fname .. " is in default.")
            A.LoanDefault(l, "the pledge was " .. ((pv < 0) and "sold or lost" or "stripped"))
            save()
            return
        end
    end
    if l.state == "active" and (tonumber(l.misses) or 0) >= (tonumber(A.LOAN.MISSES) or 2) then
        A.LoanDefault(l, l.misses .. " installments missed")
    elseif l.state == "default" and paid <= 0 and x.k == "inst" and l.askAtMiss then
        l.askAtMiss = nil
        A.LoanDecide(l)
    end
    trim(); save()
end


-- CODEX LOAN-CAP: recover the confirmed terms even when the two card saves
-- straddled a reload. Never expire or release a transfer on an unanswered check.
function A.LoanRecoverDraws()
    if A.TreasuryHydrate then A.TreasuryHydrate() end
    if not A._loanLoaded or not A._treasLoaded then return end
    if A._loanRestored and A.TreasuryLoanBooked then A.TreasuryLoanBooked(A._loanRestored);A._loanRestored=nil end
    local queued=A._loanPayQ;A._loanPayQ=nil
    for _,param in ipairs(queued or {}) do A.LoanOnPaid(param) end
    for ref,d in pairs(A._treasL.loanDraws or {}) do
        A._loan.n=math.max(tonumber(A._loan.n) or 0,tonumber(tostring(ref):match("^L(%d+)$")) or 0)
        if not d.booked and d.paid~=nil and (findLoan(ref) or findLoan(ref.."x")) then save() end
        if not d.booked and type(d.terms)=="table" and d.paid~=0 and not findLoan(ref) and not findLoan(ref.."x") then
            if not A._loan.offers[ref] then A._loan.offers[ref]=d.terms;save() end
            if d.paid~=nil then
                A.LoanOnPaid("ref="..ref.."|fac="..d.fac.."|paid="..d.paid.."|asked="..d.terms.amt.."|why=checked|acct="..d.acct)
            elseif not d.checked or now()-d.checked>=K.TIMEOUT_S then
                d.checked=now()
                pcall(AddUITriggeredEvent,"ai_influence","loan_check",{ref=ref,fac=d.fac})
            end
        end
    end
end
-- END CODEX LOAN-CAP

-- ---------------------------------------------------------------- the schedule (the poll)
function A.LoanTick()
    if A._loanSay then A.LoanSayFlush() end
    if not A._loanHydrated then A.LoanHydrate() return end
    A.LoanRecoverDraws()
    if not A._loanLoaded then return end
    local t = now()
    if t <= 0 then return end
    local S = A._loan
    local changed = false
    if A._loanDeciding and t - (tonumber(A._loanDecT) or t) > 300 then
        local l = findLoan(A._loanDeciding)
        if l then l.decideHeld = t end
        log("LOAN decision for " .. tostring(A._loanDeciding) .. " HELD - no answer in time; asked again next period")
        A.LoanNextDecision()
        changed = true
    end
    for r, o in pairs(S.offers) do
        if not (A._treasL.loanDraws and A._treasL.loanDraws[r]) and t - (tonumber(o.t) or t) > K.OFFER_S then S.offers[r] = nil; changed = true; log("LOAN offer " .. r .. " lapsed unsigned") end
    end
    for _, l in ipairs(S.list) do
        if open(l) then
            if l.paySeq and t - (tonumber(l.payT) or t) > K.OFFER_S then l.paySeq, l.payT, changed = nil, nil, true end
            if type(l.offer) == "table" and t > (tonumber(l.offer.exp) or 0) then
                notify("[Loan] " .. l.fname .. "'s " .. ((l.offer.kind == "demand") and "demand" or "new terms") .. " lapsed unsigned.")
                l.offer = nil
                changed = true
                A.LoanDecide(l)
            end
            if l.state == "default" and l.decideHeld and t >= (tonumber(l.decideHeld) or t) + l.period_h * 3600 then l.decideHeld = nil; A.LoanDecide(l); changed = true end
            -- never while his own repayment waits for his press, or a payment for this loan is in flight (he would pay AND lose her)
            if l.seize and t >= (tonumber(l.seize.next) or 0) and not l.seize.sent and not l.paySeq and not (S.coll and S.coll.ref == l.ref) then
                l.seize.sent = t
                pcall(function() AddUITriggeredEvent("ai_influence", "loan_seize", { ref = l.ref, fac = l.fac, code = l.seize.code, consent = 0 }) end)
                log("LOAN " .. l.ref .. " seizing the " .. tostring(l.seize.name) .. " " .. tostring(l.seize.code))
            elseif l.seize and l.seize.sent and t - l.seize.sent > 2 * K.TIMEOUT_S then
                l.seize.sent = nil   -- unanswered: asked again (MD answers a repeat from its record - a ship is never taken twice)
            end
        end
    end
    local tm = menuNow()
    local pa = tm and tm._pendingAction
    if type(pa) == "table" and pa.loan then
        local ctx = tm.currentContext or {}
        local pl = (pa.kind ~= "offer") and findLoan(pa.ref) or nil
        -- a lapsed offer, terms or demand, or a repayment no longer waiting, is never dispatched by a late "yes" (a ship is never taken on stale terms)
        -- law: no treasury, no loan - an unsigned offer is withdrawn the moment the treasuries (or loans) are switched off
        local closed = pa.kind == "offer" and (not A.TREASURY_ENABLED or A.LOAN.ON == false)
        local stale = (pa.kind == "offer" and not S.offers[tostring(pa.ref)]) or (tostring(ctx.real_facid or "") ~= tostring(pa.fac)) or closed
            or ((pa.kind == "resched" or pa.kind == "demand") and not (pl and open(pl) and type(pl.offer) == "table" and pl.offer.kind == pa.kind))
            or (pa.kind == "payoff" and not (pl and open(pl) and pl.paySeq == pa.seq))
        if stale then
            tm._pendingAction = nil
            if closed then S.offers[tostring(pa.ref)] = nil; changed = true; sayNow("[" .. tostring(pa.vfaction or "The lender") .. " withdraws the loan: its books are closed.]") end
            log("LOAN pending " .. tostring(pa.kind) .. " " .. tostring(pa.ref) .. " withdrawn (" .. (closed and "treasuries or loans switched off" or "lapsed, or another correspondent") .. ")")
        end
    end
    local c = S.coll
    if c then
        if t - (tonumber(c.t) or t) > K.TIMEOUT_S then
            c.tries = (tonumber(c.tries) or 0) + 1
            local l = findLoan(c.ref)
            if c.tries > K.RETRIES or not l then
                S.coll = nil
                if l then l.collHeld = t; notify("[Loan] The payment to " .. l.fname .. " could not be confirmed - it will be tried again at the next installment.") end
                log("LOAN collection " .. tostring(c.seq) .. " HELD after " .. K.RETRIES .. " retries")
            else
                c.t = t
                log("LOAN collection " .. c.seq .. " unanswered - asked again (" .. c.tries .. "/" .. K.RETRIES .. ")")
                pcall(function() AddUITriggeredEvent("ai_influence", "loan_collect", c.p) end)
            end
            changed = true
        end
    else
        for _, l in ipairs(S.list) do
            if open(l) and not l.paySeq and t >= (tonumber(l.due) or math.huge) and owedOf(l) > 0
               and not (l.collHeld and t < l.collHeld + l.period_h * 3600) and not l.seize then
                l.collHeld = nil
                l.pendSeq = l.pendSeq or nextSeq()   -- the same seq until a result lands: MD never takes one installment twice
                local amt = math.min(nextInst(l), K.PAY_MAX)   -- MD moves at most PAY_MAX at once: the rest is taken next time
                local p = { ref = l.ref, fac = l.fac, amt = amt, seq = l.pendSeq, k = l.back and "back" or "inst",
                            pc = (type(l.pledge) == "table" and not l.pledge.broken) and l.pledge.code or "" }
                S.coll = { ref = l.ref, seq = l.pendSeq, t = t, tries = 0, p = p }
                pcall(function() AddUITriggeredEvent("ai_influence", "loan_collect", p) end)
                log("LOAN collecting " .. l.ref .. " " .. amt .. " Cr (" .. p.k .. ", seq " .. p.seq .. ")")
                changed = true
                break
            end
        end
    end
    if changed then save() end
end

-- ---------------------------------------------------------------- default: D2, the banker decides
-- the tiers a setting allows: 1 LENIENT, 2 FIRM, 3 HARSH
local TIER_OF = { reschedule = 1, write_off = 1, wait = 1, seize_pledge = 2, demand_ship = 2, mark_debtor = 3 }
-- pure: the legal menu for a default. facts = { relp, locked, ships = { {code,name,value} } } -> { id, ... } (at most 5)
function A.LoanDecideMenu(l, facts, tier)
    tier = tonumber(tier) or tonumber(A.LOAN.DEFAULT) or 3
    facts = facts or {}
    local war = atWar(facts.relp)
    local m = {}
    local function add(id, ok) if ok and TIER_OF[id] <= tier then m[#m + 1] = id end end
    local usable = type(l.pledge) == "table" and not l.pledge.broken and (l.pledge.last == nil or tonumber(l.pledge.last) >= 0)
    add("reschedule", not l.resched and not war)
    add("write_off", true)
    add("wait", (tonumber(l.waits) or 0) < 2)
    add("seize_pledge", usable and not l.seizeFailed)
    add("demand_ship", (not usable) and #(facts.ships or {}) > 0 and not war and not l.demanded)
    add("mark_debtor", not facts.locked and (tonumber(facts.relp) or 0) > rel().WAR and not (type(l.mark) == "table" and not l.mark.lifted))
    while #m > 5 do table.remove(m) end
    return m
end
local CHOICE_TEXT = {
    reschedule = "new terms for what he owes, which he must sign within 6 hours",
    write_off = "forgive the debt - your house remembers it",
    wait = "give him time - collection goes on, and you decide again at his next missed installment",
    seize_pledge = "take the pledged ship, with her crew and her cargo (no change is given)",
    demand_ship = "demand one of his ships to settle the debt (he must hand it over within 6 hours)",
    mark_debtor = "post him as a debtor - your faction's standing with him falls until he repays",
}
function A.LoanDecidePrompt(l, menu, facts)
    facts = facts or {}
    local opts = {}
    for _, id in ipairs(menu) do opts[#opts + 1] = "- \"" .. id .. "\": " .. CHOICE_TEXT[id] end
    local ships = {}
    for _, s in ipairs(facts.ships or {}) do ships[#ships + 1] = s.code .. " " .. s.name .. " " .. credits(s.value) end
    local pl = (type(l.pledge) == "table") and (l.pledge.name .. " " .. l.pledge.code .. " (pledged at " .. credits(l.pledge.value)
        .. (l.pledge.broken and ", SOLD OR STRIPPED" or ((tonumber(l.pledge.last) and l.pledge.last >= 0) and (", now worth " .. credits(l.pledge.last)) or "")) .. ")") or "none"
    return "You are " .. tostring(l.by ~= "" and l.by or "the banker") .. " of " .. tostring(l.fname) .. ". The commander borrowed " .. credits(l.principal)
        .. " from your house and has DEFAULTED. FACTS: owed " .. credits(owedOf(l)) .. " of " .. credits(l.total) .. "; paid " .. credits(l.paid or 0) .. "; "
        .. tostring(l.arrears or 0) .. " installment(s) of " .. credits(l.inst) .. " missed; pledge " .. pl .. "; your house still has "
        .. credits(l.pout or 0) .. " of its principal out; his standing " .. string.format("%+d", (A.NegUIStanding and math.floor(A.NegUIStanding(facts.relp or 0) + 0.5)) or 0)
        .. "; his record with your house: " .. tostring(facts.repaid or 0) .. " repaid, " .. tostring(facts.defaults or 0) .. " default(s); rescheduled before: "
        .. (l.resched and "yes" or "no") .. "; at war with you: " .. (atWar(facts.relp) and "yes" or "no") .. "."
        .. ((#ships > 0 and (type(l.pledge) ~= "table" or l.pledge.broken)) and (" HIS SHIPS: " .. table.concat(ships, "; ") .. ".") or "")
        .. "\nDecide what your house does. Choose ONE:\n" .. table.concat(opts, "\n")
        .. "\nAnswer ONLY with JSON: {\"reason\":\"<one sentence from these facts>\",\"choice\":\"<" .. table.concat(menu, "|") .. ">\""
        .. (((function() for _, id in ipairs(menu) do if id == "demand_ship" then return true end end end)()) and ",\"ship\":\"<an ID code from HIS SHIPS, for demand_ship>\"" or "")
        .. (((function() for _, id in ipairs(menu) do if id == "reschedule" then return true end end end)()) and (",\"rate\":\"<" .. table.concat(A.LoanRates(l.fac), "|") .. ", for reschedule>\",\"term_h\":<12|24|48, for reschedule>") or "")
        .. ",\"say\":\"<your message to him, 1-3 sentences, in character>\"}"
end
local LOAN_CHOICE_SYNONYMS = {
    ["write off"] = "write_off", ["write-off"] = "write_off", writeoff = "write_off", forgive = "write_off",
    ["seize pledge"] = "seize_pledge", ["seize-pledge"] = "seize_pledge", seize = "seize_pledge",
    ["demand ship"] = "demand_ship", ["demand-ship"] = "demand_ship",
    ["mark debtor"] = "mark_debtor", ["mark-debtor"] = "mark_debtor", mark = "mark_debtor",
    rescheduled = "reschedule", hold = "wait", defer = "wait",
}
-- pure: his answer -> { choice, reason, say, ship, rate, term_h } or nil (anything off the list is malformed)
function A.LoanDecideAnswer(raw, menu, l, facts)
    local allowed = {}
    for _, id in ipairs(menu or {}) do allowed[id] = true end
    local obj = A.DecodeJsonLoose and A.DecodeJsonLoose(raw) or nil
    local rawChoice, rawReason, rawSay, rawRate, rawTerm, rawShip
    if type(obj) == "table" then
        rawChoice, rawReason, rawSay = obj.choice, obj.reason, obj.say
        rawRate, rawTerm, rawShip = obj.rate, obj.term_h, obj.ship
    else
        local t = tostring(raw or "")
        local function f(k) return (t:match('"' .. k .. '"%s*:%s*"([^"]*)"') or ""):gsub("^%s+", ""):gsub("%s+$", "") end
        rawChoice, rawReason, rawSay = f("choice"), f("reason"), f("say")
        rawRate, rawTerm, rawShip = f("rate"), t:match('"term_h"%s*:%s*"?(%d+)'), f("ship")
    end
    local choice = A.NormalizeChoice and A.NormalizeChoice(rawChoice, allowed, LOAN_CHOICE_SYNONYMS)
        or tostring(rawChoice or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if not allowed[choice] then return nil end
    local reasonStr = tostring(rawReason or "")
    local reason = A.CleanSayLine and A.CleanSayLine(reasonStr, 300)
        or reasonStr:gsub("\\n", " "):gsub('\\"', '"'):gsub("^%s+", ""):gsub("%s+$", "")
    if #reason < 8 then return nil end
    local sayStr = tostring(rawSay or "")
    local say = A.CleanSayLine and A.CleanSayLine(sayStr, 400)
        or sayStr:gsub("\\n", " "):gsub('\\"', '"'):gsub("^%s+", ""):gsub("%s+$", ""):sub(1, 400)
    if say == "" then say = reason end
    local d = { choice = choice, reason = reason:sub(1, 300), say = say }
    if choice == "reschedule" then
        local rates = {}
        for _, b in ipairs(A.LoanRates(l.fac)) do rates[b] = true end
        local rate = A.NormalizeChoice and A.NormalizeChoice(rawRate, rates)
            or tostring(rawRate or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
        if not rates[rate] then return nil end
        d.rate = rate
        d.term_h = type(rawTerm) == "number" and rawTerm or tonumber(tostring(rawTerm or ""):match("%d+"))
        local okt = false
        for _, h in ipairs(K.TERMS) do if h == d.term_h and h <= (tonumber(A.LOAN.TERM_MAX) or 48) then okt = true end end
        if not okt then return nil end
    elseif choice == "demand_ship" then
        local code = tostring(rawShip or ""):upper():match("(%u%u%u%-%d+)")
        for _, s in ipairs((facts or {}).ships or {}) do if s.code == code then d.ship = s end end
        if not d.ship then return nil end
    end
    return d
end
function A.LoanDefault(l, cause)
    if l.state ~= "default" then
        l.state, l.cause = "default", cause
        local r = recOf(l.fac)
        r.defaults = (tonumber(r.defaults) or 0) + 1
        hist(l, "default", 0)
        notify("[Loan] You are in DEFAULT on your loan from " .. l.fname .. " (" .. tostring(cause) .. "). " .. ((l.by ~= "") and l.by or l.fname) .. " will decide what follows.")
        remember(l.tok, "[loan] The commander defaulted on the " .. credits(l.total) .. " he owes my house (" .. tostring(cause) .. ").", 15)
        log("LOAN " .. l.ref .. " DEFAULT: " .. tostring(cause))
    end
    A.LoanDecide(l)
end
-- the decision is asked with fresh facts: his ships now (MD Loan_here, fr=ref), then the banker in the background
function A.LoanDecide(l)
    if not (type(l) == "table" and l.state == "default") then return end
    -- saved with the loan: a decision lost to a reload (or still queued) is asked again next period - the tick re-asks a held one;
    -- cleared only when his decision is applied (#892 review: a reload left a default undecided for good)
    l.decideHeld = now()
    if A._loanDeciding and A._loanDeciding ~= l.ref then
        A._loanQueue = A._loanQueue or {}
        for _, r in ipairs(A._loanQueue) do if r == l.ref then return end end
        A._loanQueue[#A._loanQueue + 1] = l.ref
        return
    end
    A._loanTickets=A._loanTickets or {};A._loanTickets[l.ref]=nil
    A._loanDeciding, A._loanDecT = l.ref, now()
    A._loanDecN = (tonumber(A._loanDecN) or 0) + 1   -- this decision's number: an answer to an older one is dropped
    l.asks = 0
    pcall(function() AddUITriggeredEvent("ai_influence", "loan_here", { fr = l.ref }) end)
    log("LOAN " .. l.ref .. " decision: reading his ships first")
end
local function nextDecision()
    if A._loanTickets and A._loanDeciding then A._loanTickets[A._loanDeciding]=nil end
    A._loanDeciding, A._loanDecT = nil, nil
    local qd = A._loanQueue
    if qd and #qd > 0 then local r = table.remove(qd, 1); local l = findLoan(r); if l then A.LoanDecide(l) end end
end
A.LoanNextDecision = nextDecision
function A.LoanAsk(l, facts)
    local menu = A.LoanDecideMenu(l, facts)
    if #menu == 0 then nextDecision() return end
    if not A.SendDirect then l.decideHeld = now(); log("LOAN decision HELD - no conversation service") nextDecision() return end
    A._loanTickets=A._loanTickets or {}
    local ticket=A.LlmAllow and A.LlmAllow("economy",{what=l.ref,max_tokens=220,ticket=A._loanTickets[l.ref]}) or {}
    if ticket.held then
        l.decideHeld=now()
        if A.HealthNote then A.HealthNote("economic","loans","budget held") end
        log("LOAN decision for "..l.ref.." HELD - asked again next period; collection goes on")
        save();nextDecision();return
    end
    A._loanTickets[l.ref]=ticket
    l.asks = (tonumber(l.asks) or 0) + 1
    local prompt = A.LoanDecidePrompt(l, menu, facts)
    local dn = A._loanDecN
    A.SendDirect({ { role = "system", content = prompt } }, { bg = true, max_tokens = 220, response_format = { type = "json_object" }, cat = "economy",ticket=ticket }, function(ok, raw, _, err)
        -- an answer that lands after this decision was HELD (300 s) is dropped: it is asked again next period, and it never ends
        -- the decision another loan has in progress (#892 review)
        if A._loanDeciding ~= l.ref or A._loanDecN ~= dn then log("LOAN late answer for " .. tostring(l.ref) .. " dropped - that decision was held; asked again next period") return end
        -- #906 S1 refused (the banker never thought): the ask is not spent and never re-asked at once - held to the next period,
        -- collection goes on (the existing HELD path's retry stamp)
        if A.LlmHeld and A.LlmHeld(err) then
            l.asks = math.max(0, (tonumber(l.asks) or 1) - 1)
            l.decideHeld = now()
            log("LOAN decision for " .. l.ref .. " held (" .. tostring(err) .. ") - asked again next period; collection goes on")
            save()
            return nextDecision()
        end
        if l.state ~= "default" then log("LOAN " .. l.ref .. " is no longer in default (" .. tostring(l.state) .. ") - the decision is dropped") return nextDecision() end
        local d = ok and A.LoanDecideAnswer(raw, menu, l, facts) or nil
        if not d then
            log("LOAN decision for " .. l.ref .. " unusable (" .. l.asks .. "/" .. K.ASKS .. "): " .. tostring(raw):gsub("%s+", " "):sub(1, 160))
            if l.asks < K.ASKS then return A.LoanAsk(l, facts) end
            l.decideHeld = now()
            log("LOAN decision for " .. l.ref .. " HELD - asked again next period; collection goes on")
            save()
            return nextDecision()
        end
        A.LoanApply(l, d, facts)
        save()
        nextDecision()
    end)
end
-- the banker's decision, executed and announced (his words, then the fact)
function A.LoanApply(l, d, facts)
    local who = (tostring(l.by or "") ~= "") and l.by or l.fname
    local fact
    l.decideHeld = nil   -- decided: nothing to ask again
    l.decided = l.decided or {}
    l.decided[#l.decided + 1] = { t = now(), c = d.choice, say = tostring(d.say or ""):sub(1, 240) }   -- CLAUDE OWE (UI-CANVAS-15): his words
    if d.choice == "reschedule" then
        local sc = A.LoanSchedule(owedOf(l), d.term_h, d.rate)
        l.resched = true
        l.offer = { kind = "resched", total = sc.total, n = sc.n, inst = sc.inst, rate = d.rate, pct = sc.pct, term_h = d.term_h, period_h = sc.period_h, exp = now() + K.SIGN_S }
        fact = "New terms: repay " .. credits(sc.total) .. " in " .. sc.n .. " installments of " .. credits(sc.inst) .. ", one every " .. sc.period_h
            .. " h. Sign them with any of " .. l.fname .. "'s people within 6 hours."
    elseif d.choice == "write_off" then
        local lost = math.floor(tonumber(l.pout) or 0)
        A._loan.loss[l.fac] = A._loan.loss[l.fac] or {}
        table.insert(A._loan.loss[l.fac], { amt = lost, t = now() })
        settle(l, "written_off", "written off")
        fact = "Your debt of " .. credits(l.owed) .. " is written off. " .. l.fname .. " will remember it."
    elseif d.choice == "wait" then
        l.waits = (tonumber(l.waits) or 0) + 1
        l.askAtMiss = true
        fact = "Time to pay: collection goes on, and your next missed installment is yours to answer for."
    elseif d.choice == "seize_pledge" then
        l.seize = { code = l.pledge.code, name = l.pledge.name, tries = 0, next = now() }
        fact = "Your pledge, the " .. l.pledge.name .. " (" .. l.pledge.code .. "), is called in - she goes with her crew and her cargo."
    elseif d.choice == "demand_ship" then
        l.demanded = true
        l.offer = { kind = "demand", code = d.ship.code, name = d.ship.name, value = d.ship.value, exp = now() + K.SIGN_S }
        fact = "Hand over the " .. d.ship.name .. " (" .. d.ship.code .. ") within 6 hours to settle your debt of " .. credits(owedOf(l))
            .. " - sign with any of " .. l.fname .. "'s people."
    elseif d.choice == "mark_debtor" then
        local dd = A.LoanMarkDelta(owedOf(l))
        l.mark = { d = dd }
        pcall(function() AddUITriggeredEvent("ai_influence", "loan_mark", { ref = l.ref, fac = l.fac, mode = "mark", d = dd, applied = 0, captured = 0 }) end)
        -- his decision, not yet the fact: MD's notification says when the standing really falls, and a mark that cannot fall is told
        fact = l.fname .. " is posting you as a debtor: its standing with you falls until you repay. Collection goes on."
    end
    comm("LOAN - " .. tostring(l.fname), who, tostring(d.say) .. "\n\n" .. fact)
    remember(l.tok, "[loan] The commander defaulted; I decided: " .. d.choice:gsub("_", " ") .. " - " .. d.reason, 14)
    log("LOAN " .. l.ref .. " DECIDED by " .. tostring(who) .. ": " .. d.choice .. " - " .. d.reason)
end
-- pure: the debtor mark scales with the debt: 0.01 .. 0.05 (vanilla's exposed-spy hit is 0.05)
function A.LoanMarkDelta(owed)
    local f = math.min(1, math.max(0, (tonumber(owed) or 0) / K.MARK_FULL))
    return math.floor((K.MARK_MIN + (K.MARK_MAX - K.MARK_MIN) * f) * 10000 + 0.5) / 10000
end
function A.LoanOnHere(param)
    local h = A.LoanHereParse(param)
    if h.forRef and h.forRef ~= "" then
        -- a read for a decision already held (or another loan's turn now) is ignored: it never ends the decision in progress
        if A._loanDeciding ~= h.forRef then log("LOAN ships read for " .. tostring(h.forRef) .. " came after its decision was held - ignored") return end
        local l = findLoan(h.forRef)
        if not l or l.state ~= "default" then return nextDecision() end
        -- the pledge's readback rides the same search: listed = still his (he may be aboard her: then she is not listed, and not seizable now)
        if type(l.pledge) == "table" then
            local seen
            for _, s in ipairs(h.ships) do if s.code == l.pledge.code then seen = s end end
            if seen then l.pledge.last = seen.value; if seen.value < K.PLEDGE_MIN * (tonumber(l.pledge.value) or 0) then l.pledge.broken = true end end
        end
        local r = recOf(l.fac)
        local pic = A.TreasuryPic and A.TreasuryPic(l.fac)
        local facts = { relp = relOf(l.fac), locked = type(pic) == "table" and (pic.locked or (pic.relLocked or {}).player) or false,
                        ships = A.LoanPledges(h, nil, K.SHIPS), repaid = r.repaid, defaults = r.defaults }
        return A.LoanAsk(l, facts)
    end
    A._loanHere = h
    log("LOAN pledgeable ships at hand: " .. #h.ships)
end
function A.LoanOnSeized(param)
    local x = q(param)
    local l = findLoan(x.ref)
    if not l then return end
    if x.ok == "1" then
        local consent = (x.consent == "1")
        settle(l, consent and "surrendered" or "seized", consent and ("settled with the " .. tostring(x.name)) or ("the " .. tostring(x.name) .. " was seized"))
        unmark(l)   -- the debt is settled in kind: a debtor's mark is lifted with it
        l.seize = nil
        comm("LOAN - " .. tostring(l.fname), (l.by ~= "") and l.by or l.fname, "The " .. tostring(x.name) .. " (" .. tostring(x.code) .. ") is ours now"
            .. ((tostring(x.cap or "") ~= "") and (", with her captain " .. x.cap) or "") .. ", " .. tostring(x.crew or 0) .. " crew and " .. tostring(x.cargo or 0)
            .. " units of cargo. Your debt of " .. credits(l.owed) .. " is settled.")
        remember(l.tok, "[loan] I took the " .. tostring(x.name) .. " from the commander to settle his debt of " .. credits(l.owed) .. ".", 14)
        if tostring(x.seed or "") ~= "" then
            remember("npc" .. tostring(x.seed):gsub("%-", "m"), "[seized] My ship, the " .. tostring(x.name) .. ", was pledged against the commander's loan and taken by "
                .. l.fname .. " - I went with her.", 14)
        end
        log("LOAN " .. l.ref .. " SETTLED IN KIND: " .. tostring(x.name) .. " " .. tostring(x.code) .. " to " .. l.fac)
    else
        local why = tostring(x.why)
        if type(l.seize) == "table" then
            l.seize.tries = (tonumber(l.seize.tries) or 0) + 1
            l.seize.sent = nil
            if why == "aboard" and l.seize.tries < K.SEIZE_TRIES then
                l.seize.next = now() + l.period_h * 3600
                notify("[Loan] " .. l.fname .. " came for the " .. tostring(l.seize.name) .. ", but you are aboard her. They will come again.")
            else
                l.seize, l.seizeFailed = nil, true
                notify("[Loan] " .. l.fname .. " could not take the " .. tostring(x.name ~= "" and x.name or "ship") .. " (" .. ((why == "aboard") and "you stayed aboard" or "she is no longer yours") .. ").")
                A.LoanDecide(l)
            end
        else
            notify("[Loan] The ship was not handed over: " .. ((why == "aboard") and "you are aboard her" or "she is no longer yours") .. ".")
        end
    end
    save()
end
function A.LoanOnMarked(param)
    local x = q(param)
    local l = findLoan(x.ref)
    if not l then return end
    if x.mode == "unmark" then
        log("LOAN " .. l.ref .. " debtor mark lifted: " .. tostring(x.applied))
        if tonumber(x.applied) and tonumber(x.applied) > 0 then notify("[Loan] " .. l.fname .. " no longer posts you as a debtor: your standing is restored.") end
        save()
        return
    end
    if x.ok == "1" then
        l.mark = { applied = tonumber(x.applied) or 0, captured = tonumber(x.captured) or 0 }
        log("LOAN " .. l.ref .. " debtor mark: -" .. tostring(x.applied) .. " (was " .. tostring(x.captured) .. ")")
    else
        l.mark = { applied = 0, captured = 0, lifted = true }
        log("LOAN " .. l.ref .. " debtor mark not applied (" .. tostring(x.why) .. ")")
        -- the banker's comm said it would fall: he is told it did not (#892 review)
        notify("[Loan] " .. l.fname .. "'s posting changes nothing: " .. ((x.why == "locked") and "your standing with it is fixed"
            or (x.why == "fac") and "it is gone" or "your standing with it can fall no further for a debt") .. ".")
    end
    save()
end
function A.LoanOnSigned(param)
    local x = q(param)
    local l = findLoan(x.ref)
    if not (l and type(l.offer) == "table" and l.offer.kind == "resched") then
        log("LOAN signature for no pending terms: " .. tostring(x.ref))
        notify("[Loan] Those terms are no longer on the table - nothing was signed.")
        return
    end
    local o = l.offer
    l.offer = nil
    l.total, l.owed, l.n, l.inst, l.k = o.total, o.total, o.n, o.inst, 0
    l.rate, l.pct, l.term_h, l.period_h = o.rate, tonumber(o.pct) or A.LoanSchedule(1, o.term_h, o.rate).pct, o.term_h, o.period_h
    l.misses, l.arrears, l.state, l.due, l.askAtMiss = 0, 0, "active", now() + o.period_h * 3600, nil
    hist(l, "rescheduled", o.total)
    notify("[Loan] New terms signed with " .. l.fname .. ": " .. credits(o.total) .. " in " .. o.n .. " installments of " .. credits(o.inst) .. ".")
    remember(l.tok, "[loan] The commander signed our new terms for his debt: " .. credits(o.total) .. ".", 12)
    save()
end

-- ---------------------------------------------------------------- the record a faction remembers (its people and councils)
function A.LoanLineFor(fac)
    local parts, rep, dft = {}, 0, 0
    for _, l in ipairs(A._loan.list) do
        if l.fac == fac then
            if l.state == "active" then parts[#parts + 1] = credits(owedOf(l)) .. " still owed on a loan of " .. credits(l.principal) .. ((tonumber(l.arrears) or 0) > 0 and (", " .. l.arrears .. " installment(s) missed") or ", paid on time")
            elseif l.state == "default" then parts[#parts + 1] = "IN DEFAULT on a loan of " .. credits(l.principal) .. " (" .. credits(owedOf(l)) .. " owed)"
            elseif l.state == "written_off" then parts[#parts + 1] = "a debt of " .. credits(l.owed) .. " written off"
            elseif l.state == "seized" or l.state == "surrendered" then parts[#parts + 1] = "a default settled with his ship"
            end
        end
    end
    local r = A._loan.rec[fac]
    if type(r) == "table" then rep, dft = tonumber(r.repaid) or 0, tonumber(r.defaults) or 0 end
    if #parts == 0 and rep == 0 and dft == 0 then return "" end
    return " LOANS TO THE PLAYER (your house's books): " .. rep .. " repaid in full, " .. dft .. " default(s)" .. ((#parts > 0) and ("; " .. table.concat(parts, "; ")) or "") .. "."
end

-- what the commander owes, for his own account page: { {fname, owed, state, nextIn (s), missed, pledge} } and one line
function A.LoanDebts(t)
    t = tonumber(t) or now()
    local out = {}
    for _, l in ipairs(A._loan.list) do
        if open(l) then
            out[#out + 1] = { fname = l.fname, owed = owedOf(l), state = l.state, nextIn = math.max(0, (tonumber(l.due) or t) - t),
                              missed = tonumber(l.arrears) or 0, pledge = (type(l.pledge) == "table") and (l.pledge.name .. " " .. l.pledge.code) or nil }
        end
    end
    return out
end
function A.LoanDebtsLine()
    local d = A.LoanDebts()
    if #d == 0 then return "Debts: none." end
    local p, sum = {}, 0
    for _, x in ipairs(d) do
        sum = sum + x.owed
        p[#p + 1] = credits(x.owed) .. " to " .. tostring(x.fname) .. ((x.state == "default") and " (IN DEFAULT)" or (" (next installment in " .. math.max(1, math.floor(x.nextIn / 3600 + 0.5)) .. " h)"))
    end
    return "Debts: " .. credits(sum) .. " - " .. table.concat(p, "; ") .. "."
end

-- ---------------------------------------------------------------- MD -> Lua
if RegisterEvent then
    RegisterEvent("AIChat.loan_paid", function(_, p) local ok, e = pcall(A.LoanOnPaid, p); if not ok then log("loan_paid failed: " .. tostring(e)) end end)
    RegisterEvent("AIChat.loan_collected", function(_, p) local ok, e = pcall(A.LoanOnCollected, p); if not ok then log("loan_collected failed: " .. tostring(e)) end end)
    RegisterEvent("AIChat.loan_here", function(_, p) local ok, e = pcall(A.LoanOnHere, p); if not ok then log("loan_here failed: " .. tostring(e)); nextDecision() end end)
    RegisterEvent("AIChat.loan_seized", function(_, p) local ok, e = pcall(A.LoanOnSeized, p); if not ok then log("loan_seized failed: " .. tostring(e)) end end)
    RegisterEvent("AIChat.loan_marked", function(_, p) local ok, e = pcall(A.LoanOnMarked, p); if not ok then log("loan_marked failed: " .. tostring(e)) end end)
    RegisterEvent("AIChat.loan_signed", function(_, p) local ok, e = pcall(A.LoanOnSigned, p); if not ok then log("loan_signed failed: " .. tostring(e)) end end)
    RegisterEvent("AIChat.loan_checked", function(_, p) local ok, e = pcall(A.LoanOnChecked, p); if not ok then log("loan_checked failed: " .. tostring(e)) end end)
    -- the commander opened a channel: if the speaker holds a lender's post, his pledgeable ships are read now (MD Loan_here)
    RegisterEvent("AIChat.open", function(_, p)
        local s = tostring(p or "")
        local function f(k) return s:match("|" .. k .. "=([^|]*)") or s:match("^" .. k .. "=([^|]*)") or "" end
        local fac = f("real_facid")
        if K.ROLES[f("npc_role"):lower()] and f("npc_owned") ~= "1" and fac ~= "player" and fac ~= "" and A.LOAN.ON ~= false and A.LoanLenderKind(fac, relOf(fac)) then
            pcall(function() AddUITriggeredEvent("ai_influence", "loan_here", {}) end)
        end
    end)
end
if A.GuardStore then A.GuardStore(TOKEN, save, A.LoanHydrate) end   -- #781 never write before the read
pcall(A.LoanHydrate)
log("aic_loans.lua loaded")
