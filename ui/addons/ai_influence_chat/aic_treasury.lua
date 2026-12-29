-- aic_treasury.lua - SPEC-618 T1/T2: A FACTION'S PURCHASING POWER, FROM ENGINE FACTS (GH #32).
--
-- Ken, 2026-10-22: "because the faction technically doesn't have any money, I could effectively sell it for an infinite
-- amount ... we need a formula ... multiple factors ... if a faction gets fucked up in one specific way, then they're
-- sort of helpless". Most AI factions run on a dummy account (hasownaccount=false, #587), so whatever price the
-- negotiator agreed was paid.
--
-- Law 4 (engine is the treasury) still holds: this builds NO money and keeps NO ledger. It is a CEILING computed afresh
-- from the census picture - the faction's stations, sectors, yards, shortages and wars - so one bad factor never
-- zeroes it (four independent income sources, a floor on the condition multiplier). The negotiator sees the ceiling as
-- a fact and decides inside it; code refuses a price above it, honestly. Real-account factions keep the engine's own
-- money check in MD (War_sale). The rolling reserve and war credit in SPEC-618 are Ken's call and are not built here.
-- Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}

local function log(msg)
    if DebugError then DebugError("[AICHAT][TREASURY] " .. tostring(msg)) end
end

-- the SPEC-618 starting weights (tunable; a settings row like #591 later)
AI_Influence.TREAS = {
    station = 25000, sector = 50000, yard = 200000, floor = 100000,   -- income per game hour, four sources
    short = 0.04, war = 0.08, modFloor = 0.5,                          -- condition: -4%/short station, -8%/council war
    hold = 24, credit = 12,                                            -- hours of income spendable; extra when desperate
    gouge = 1.5,                                                       -- most a desperate buyer pays over engine value
    cap = 48,                                                          -- #625 savings: at most this many hours of income
}

-- #625 (law 4a, Ken 2026-10-22: "I approve this system as long as it doesn't fuck with the vanilla AI ship building
-- process, or have this as a toggleable setting in our menu"). A MOD-SIDE reserve per faction: it accrues income each
-- census, is capped at 48 h of income, starts at 24 h, is drawn down by what the faction actually pays in OUR deals and
-- grows by what it is actually paid. It never touches faction.money, jobs, quotas, build storage or orders - vanilla
-- shipbuilding is untouched. OFF (SETTINGS) = no cap at all, as before #621.
AI_Influence.TREASURY_ENABLED = (AI_Influence.TREASURY_ENABLED ~= false)
AI_Influence.TREAS_V = 1
AI_Influence._treasL = AI_Influence._treasL or { fac = {} }

local function cnt(v) local n = tonumber(v); if n == nil or n < 0 then return 0 end return n end

-- pure: income per hour from a census picture, with its parts (nil picture = nil: never invented)
function AI_Influence.TreasuryIncome(pic, known)
    if type(pic) ~= "table" then return nil end
    local W = AI_Influence.TREAS
    local yards = cnt(pic.yards) + cnt(pic.wharfs)
    local base = W.station * cnt(pic.stations) + W.sector * cnt(pic.sec) + W.yard * yards + W.floor
    local wars = 0
    for _, w in ipairs(pic.wars or {}) do
        local e = tostring(w.enemy or "")
        if e ~= "xenon" and e ~= "khaak" and (known == nil or known[e] ~= nil) then wars = wars + 1 end
    end
    local mod = math.max(W.modFloor, (1 - W.short * cnt(pic.short)) * (1 - W.war * wars))
    return math.floor(base * mod), { stations = cnt(pic.stations), sectors = cnt(pic.sec), yards = yards,
                                     short = cnt(pic.short), wars = wars, mod = mod }
end

-- pure: at war with a COUNCIL faction that outnumbers it at least 2:1. Not the Xenon or Kha'ak: their fleet count is
-- galaxy-wide and outnumbers every faction, so live (#621) it made 14 of 15 factions "desperate" at once.
function AI_Influence.TreasuryDesperate(pic, known)
    if type(pic) ~= "table" or not pic.fc then return false end
    for _, w in ipairs(pic.wars or {}) do
        local e = tostring(w.enemy or "")
        if e ~= "xenon" and e ~= "khaak" and (known == nil or known[e] ~= nil)
           and w.theirFc and w.theirFc >= 2 * math.max(1, pic.fc) then return true, e end
    end
    return false
end

-- pure: accrue income into a ledger entry. A new entry starts at `hold` hours; accrual stops at `cap` hours, but a
-- reserve already above the cap (income fell, or it sold something) is kept, never clawed back.
-- #892 held = what the faction has LENT OUT (the principal still owed to it, plus a written-off loss while it weighs): income
-- refills the reserve only to the cap less that, so a loan's money stays out of the reserve until it is really repaid.
function AI_Influence.TreasuryAccrue(ent, inc, now, held)
    local W = AI_Influence.TREAS
    inc, now = tonumber(inc) or 0, tonumber(now) or 0
    if type(ent) ~= "table" or ent.r == nil then return { r = inc * W.hold, t = now } end
    local r = tonumber(ent.r) or 0
    local dt = math.max(0, now - (tonumber(ent.t) or now))
    local capR = inc * W.cap
    capR = math.max(0, capR - math.max(0, tonumber(held) or 0))   -- #892 what it has lent out stays out of the refill
    if r < capR then r = math.min(capR, r + inc * dt / 3600) end
    ent.r, ent.t = r, now
    return ent
end

-- pure: what the faction can spend on one purchase now. With a ledger entry: its reserve (+ war credit when desperate,
-- so it may go into debt that far); without one: a full 24 h of income (the #621 rule).
function AI_Influence.TreasuryPower(pic, known, ent)
    local inc, parts = AI_Influence.TreasuryIncome(pic, known)
    if not inc then return nil end
    local W = AI_Influence.TREAS
    local desp, foe = AI_Influence.TreasuryDesperate(pic, known)
    local base = (type(ent) == "table" and ent.r ~= nil) and (tonumber(ent.r) or 0) or inc * W.hold
    return math.max(0, math.floor(base + (desp and W.credit * inc or 0))), inc, desp, foe, parts
end

-- pure: the price ceiling for hulls of a known engine value (value 0/unknown = the spendable sum alone)
function AI_Influence.TreasuryCeiling(pic, value, known, ent)
    local power, inc, desp = AI_Influence.TreasuryPower(pic, known, ent)
    if not power then return nil end
    local v = tonumber(value) or 0
    local cap = power
    if v > 0 then cap = math.min(cap, math.floor(v * (desp and AI_Influence.TREAS.gouge or 1.0))) end
    return math.floor(cap), power, inc, desp
end

-- pure: the fact a negotiator reads (empty when the picture is unknown)
function AI_Influence.TreasuryFact(pic, value, known, ent)
    if not AI_Influence.TREASURY_ENABLED then return "" end
    local cap, power, inc, desp = AI_Influence.TreasuryCeiling(pic, value, known, ent)
    if not cap then return "" end
    return " YOUR FACTION'S PURCHASING POWER (engine facts: its stations, sectors, yards, shortages and wars): it can spend"
        .. " at most about " .. power .. " Cr on one purchase now (income about " .. inc .. " Cr per hour"
        .. (desp and "; at war and outnumbered, so it may borrow against its future" or "") .. "). "
        .. ((tonumber(value) or 0) > 0 and ("For these hulls it CANNOT pay more than " .. cap .. " Cr"
            .. (desp and " (up to " .. AI_Influence.TREAS.gouge .. "x their value - you are desperate)" or " (their engine value - you are not desperate enough to pay over it)")
            .. ". A price above that is impossible for your treasury, whatever you would like to pay.") or "")
end

-- the live picture for a faction (the Strat census, refreshed every 10 min, first 2 min after a load)
function AI_Influence.TreasuryPic(fac)
    return AI_Influence._strat and AI_Influence._strat[tostring(fac or "")] or nil
end

-- ---------------------------------------------------------------- the ledger (live)
local TREAS_TOKEN = "aic_treasury"
local censusBurst, censusDirty = false, false   -- #83 F2: batch TreasuryTick saves inside Strat_census; money paths stay immediate
local function save()
    censusDirty = false
    if not (AI_Influence.StoreCard and AI_Influence.NewCard) then return false end
    local c = AI_Influence.NewCard()
    c.v = AI_Influence.TREAS_V   -- schema version (GH #4): born versioned
    c.fac = AI_Influence._treasL.fac
    c.pend = AI_Influence._treasL.pend
    c.errandPaid = AI_Influence._treasL.errandPaid -- CODEX ERRAND-PAY-1: permanent debit ids saved with their reserve.
    c.paid = AI_Influence._treasL.paid   -- the payment law: the ids already credited (a replay credits nothing)
    c.recv = AI_Influence._treasL.recv   -- receipts of a realm the census does not assess (PayCredit cen=0)
    c.refundable = AI_Influence._treasL.refundable   -- #899 original settlements and once-only reversals
    c.payClosed = AI_Influence._treasL.payClosed
    c.loanDraws = AI_Influence._treasL.loanDraws -- CODEX LOAN-CAP: pending and settled draws share the reserve.
    c.advanceDraws = AI_Influence._treasL.advanceDraws -- CODEX DEC199: separate obligations, shared finite backing.
    c.rewardAsks = AI_Influence._treasL.rewardAsks
    return AI_Influence.StoreCard(TREAS_TOKEN, c)
end
function AI_Influence.TreasuryHydrate()
    if AI_Influence._treasHydrated then return end
    if not AI_Influence.LoadCard then AI_Influence._treasLoaded = true return end   -- nothing stored to wait for
    AI_Influence._treasHydrated = true
    AI_Influence.LoadCard(TREAS_TOKEN, function(card)
        -- the payment law: a credit that arrived before this read waited for it (the restored ids decide a replay); run them now
        AI_Influence._treasLoaded = true
        if type(card) == "table" then
            -- CODEX LOAN-CAP: only read-ready owners may dispatch; old cards have no holds.
            if type(card.loanDraws) == "table" then AI_Influence._treasL.loanDraws = card.loanDraws end
            if type(card.advanceDraws) == "table" then AI_Influence._treasL.advanceDraws = card.advanceDraws end
            if type(card.rewardAsks) == "table" then AI_Influence._treasL.rewardAsks = card.rewardAsks end
            -- CODEX ERRAND-PAY-1: additive; old cards need no migration and current claims are preserved.
            if type(card.errandPaid) == "table" then
                AI_Influence._treasL.errandPaid = AI_Influence._treasL.errandPaid or {}
                for pid, paid in pairs(card.errandPaid) do
                    if type(pid) == "string" and pid ~= "" and (paid == true or (type(paid) == "number" and paid == paid and paid >= 0 and paid < math.huge)) then AI_Influence._treasL.errandPaid[pid] = paid end
                end
            end
            -- END CODEX ERRAND-PAY-1
            if type(card.refundable) == "table" then AI_Influence._treasL.refundable = card.refundable end
            if type(card.payClosed) == "table" then AI_Influence._treasL.payClosed = card.payClosed end
        end
        if type(card) == "table" and type(card.recv) == "table" then
            AI_Influence._treasL.recv = AI_Influence._treasL.recv or {}
            for f, d in pairs(card.recv) do AI_Influence._treasL.recv[f] = (AI_Influence._treasL.recv[f] or 0) + (tonumber(d) or 0) end
        end
        if type(card) ~= "table" or type(card.fac) ~= "table" then if AI_Influence.PayDrain then AI_Influence.PayDrain() end return end
        local n = 0
        for f, e in pairs(card.fac) do
            if AI_Influence._treasL.fac[f] == nil and type(e) == "table" then AI_Influence._treasL.fac[f] = e; n = n + 1 end
        end
        if type(card.pend) == "table" then
            AI_Influence._treasL.pend = AI_Influence._treasL.pend or {}
            for f, d in pairs(card.pend) do AI_Influence._treasL.pend[f] = (AI_Influence._treasL.pend[f] or 0) + (tonumber(d) or 0) end
        end
        if type(card.paid) == "table" then
            local L, merged, have = AI_Influence._treasL, {}, {}
            for _, p in ipairs(card.paid) do p = tostring(p); if not have[p] then have[p] = true; merged[#merged + 1] = p end end
            for _, p in ipairs(L.paid or {}) do if not have[p] then have[p] = true; merged[#merged + 1] = p end end
            L.paid = merged
        end
        log("treasury ledger restored: " .. n .. " faction(s)")
        if AI_Influence.PayDrain then AI_Influence.PayDrain() end
    end)
end
local function now() return (GetCurTime and GetCurTime()) or 0 end

-- the faction's entry, accrued to now (nil when its picture is unknown)
function AI_Influence.TreasuryEntry(fac)
    fac = tostring(fac or "")
    local pic = AI_Influence.TreasuryPic(fac)
    if not pic then return nil end
    AI_Influence.TreasuryHydrate()
    local inc = AI_Influence.TreasuryIncome(pic, AI_Influence._strat)
    local e = AI_Influence.TreasuryAccrue(AI_Influence._treasL.fac[fac], inc, now(), AI_Influence.LoanHeld and AI_Influence.LoanHeld(fac) or 0)   -- #892 lent out
    AI_Influence._treasL.fac[fac] = e
    return e
end
-- called by the census for every faction picture: accrue and keep
function AI_Influence.TreasuryTick(fac)
    if not AI_Influence.TREASURY_ENABLED then return end
    local e = AI_Influence.TreasuryEntry(fac)
    if e then
        -- a settlement that landed while the picture was unknown (live #636: right after a UI reload) is applied now
        local pend = AI_Influence._treasL.pend
        local d = pend and tonumber(pend[tostring(fac)])
        if d and d ~= 0 then
            e.r = (tonumber(e.r) or 0) + d
            pend[tostring(fac)] = nil
            log("AIC TREASURY applied a deferred " .. (d < 0 and "payment of " or "receipt of ") .. math.floor(math.abs(d)) .. " Cr - " .. tostring(fac) .. " reserve now " .. math.floor(e.r))
        end
        -- receipts it was paid while the census did not assess it (PayCredit cen=0) join the reserve once it is assessed
        local rv = AI_Influence._treasL.recv and tonumber(AI_Influence._treasL.recv[tostring(fac)])
        if rv and rv > 0 then
            e.r = (tonumber(e.r) or 0) + rv
            AI_Influence._treasL.recv[tostring(fac)] = nil
            log("AIC TREASURY took in " .. math.floor(rv) .. " Cr of receipts - " .. tostring(fac) .. " reserve now " .. math.floor(e.r))
        end
        if censusBurst then censusDirty = true else save() end
    end
end
function AI_Influence.TreasuryCensusBegin()
    censusBurst = true
end
function AI_Influence.TreasuryCensusFlush()
    censusBurst = false
    if censusDirty then return save() end
    return false
end
-- a REAL settlement moved money: the payer's reserve goes down, the payee's up (#625). `always` (a contract reward, audit rank 2:
-- "Rewards come from the issuer's treasury" is a law) draws the reserve even with the Faction treasuries OFF.
-- Engine amounts are credits and can contain hundredths after a yard discount.
-- Keep those hundredths in conservation; a whole-credit floor would delete them.
function AI_Influence.PayAmount(value)
    local n = tonumber(value)
    if not n or n ~= n or n == math.huge or n == -math.huge or n < 0 or n > 90071992547409 then return nil end
    local amount = math.floor(n * 100 + 0.5) / 100
    return amount == math.floor(amount) and math.floor(amount) or amount
end
function AI_Influence.TreasuryMove(payer, payee, amount, why, always, deferSave)
    if not AI_Influence.TREASURY_ENABLED and not always then return end
    amount = AI_Influence.PayAmount(amount) or 0
    if amount <= 0 then return end
    for _, side in ipairs({ { payer, -1 }, { payee, 1 } }) do
        local f = tostring(side[1] or "")
        if f ~= "" and f ~= "player" then
            local e = AI_Influence.TreasuryEntry(f)
            if e then
                e.r = (tonumber(e.r) or 0) + side[2] * amount
                log("AIC TREASURY " .. (side[2] < 0 and "paid " or "earned ") .. amount .. " Cr - " .. f .. " reserve now " .. math.floor(e.r) .. " (" .. tostring(why or "") .. ")")
            else
                -- no picture yet (the census has not run since a reload): never drop real money on the floor - defer it
                AI_Influence._treasL.pend = AI_Influence._treasL.pend or {}
                AI_Influence._treasL.pend[f] = (AI_Influence._treasL.pend[f] or 0) + side[2] * amount
                log("AIC TREASURY deferred " .. (side[2] < 0 and "payment of " or "receipt of ") .. amount .. " Cr - " .. f .. " (no census picture yet; applied at its next census) (" .. tostring(why or "") .. ")")
            end
        end
    end
    if not deferSave then save() end
end

-- GEMINI #191 ATOMIC TREASURY MOVE: snapshot both sides inside treasury owner before TreasuryMove and restore cleanly on error/rejection.
local function snapTreasSide(fac)
    local f = tostring(fac or "")
    local s = { hasEntR = false, entRef = nil, rawNum = nil, rawHasR = false, rawR = nil, hasPend = false, hadPendKey = false, pendVal = nil }
    if f == "" or f == "player" then return s end
    if type(AI_Influence.TreasuryEntry) == "function" then
        local ok, e = pcall(AI_Influence.TreasuryEntry, f)
        if ok and type(e) == "table" and e.r ~= nil then
            s.hasEntR = true
            s.entRef = e
            s.entR = e.r
        end
    end
    if type(AI_Influence._treas) == "table" then
        if type(AI_Influence._treas[f]) == "number" then
            s.rawNum = AI_Influence._treas[f]
        elseif type(AI_Influence._treas[f]) == "table" and AI_Influence._treas[f].r ~= nil then
            s.rawHasR = true
            s.rawR = AI_Influence._treas[f].r
        end
    end
    if type(AI_Influence._treasL) == "table" then
        s.hasPend = true
        if type(AI_Influence._treasL.pend) == "table" then
            s.hadPendKey = (AI_Influence._treasL.pend[f] ~= nil)
            s.pendVal = AI_Influence._treasL.pend[f]
        end
    end
    return s
end

local function restoreTreasSide(fac, s)
    local f = tostring(fac or "")
    if f == "" or f == "player" or type(s) ~= "table" then return end
    if s.hasEntR and type(s.entRef) == "table" then
        s.entRef.r = s.entR
    end
    if type(AI_Influence._treas) == "table" then
        if s.rawNum ~= nil then
            AI_Influence._treas[f] = s.rawNum
        elseif s.rawHasR and type(AI_Influence._treas[f]) == "table" then
            AI_Influence._treas[f].r = s.rawR
        end
    end
    if s.hasPend and type(AI_Influence._treasL) == "table" and type(AI_Influence._treasL.pend) == "table" then
        if s.hadPendKey then
            AI_Influence._treasL.pend[f] = s.pendVal
        else
            AI_Influence._treasL.pend[f] = nil
        end
    end
end

function AI_Influence.TreasuryAtomicMove(payer, payee, amount, why, always, deferSave)
    if type(AI_Influence.TreasuryMove) ~= "function" then
        return false, "treasury_unavailable"
    end
    local snapPay = snapTreasSide(payer)
    local snapRec = snapTreasSide(payee)
    local ok, res = pcall(AI_Influence.TreasuryMove, payer, payee, amount, why, always, deferSave)
    if not ok or res == false then
        restoreTreasSide(payer, snapPay)
        restoreTreasSide(payee, snapRec)
        return false, ok and "treasury_rejected" or tostring(res or "treasury_error")
    end
    return true, nil
end


-- CODEX LOAN-CAP: pending native draws and their settlement share the existing
-- reserve card. A held transfer does not expire while its receipt is missing.
-- CODEX DEC199: typed advances must not enter the ordinary loan recovery/list.
function AI_Influence.TreasuryFundingHeld(fac, exceptKind, exceptRef)
    AI_Influence.TreasuryHydrate()
    if not AI_Influence._treasLoaded then return nil end
    local sum, L = 0, AI_Influence._treasL
    for _, kind in ipairs({"loan", "advance"}) do
        local draws
        if kind == "loan" then draws = L.loanDraws else draws = L.advanceDraws end
        for ref, d in pairs(draws or {}) do
            if not (kind == exceptKind and ref == exceptRef) and d.fac == fac and d.paid == nil then
                sum = sum + (tonumber(d.amt) or 0)
            end
        end
    end
    return sum
end
function AI_Influence.TreasuryLoanHeld(fac, except)
    return AI_Influence.TreasuryFundingHeld(fac, "loan", except)
end
local function advanceDrawMatches(d, terms)
    if type(d) ~= "table" or d.fac ~= terms.fac or type(d.terms) ~= "table" then return false end
    for k, v in pairs(terms) do if d.terms[k] ~= v then return false end end
    for k, v in pairs(d.terms) do if terms[k] ~= v then return false end end
    return true
end

function AI_Influence.TreasuryAdvanceReserve(o, cap, exact)
    if type(o) ~= "table" or type(o.ref) ~= "string" or o.ref == ""
        or type(o.fac) ~= "string" or o.fac == "" or o.fac == "player" then return nil end
    local amount = AI_Influence.PayAmount(o.amt)
    cap = AI_Influence.PayAmount(cap)
    if not amount or amount <= 0 or not cap or cap <= 0 then return nil end
    local held = AI_Influence.TreasuryFundingHeld(o.fac)
    if held == nil then return nil end
    local L = AI_Influence._treasL
    L.advanceDraws = L.advanceDraws or {}
    local d = L.advanceDraws[o.ref]
    if d then
        if not advanceDrawMatches(d, o) or d.paid ~= nil or (exact and (d.amt ~= amount or cap < amount)) then return nil end
    else
        local pic, entry = AI_Influence.TreasuryPic(o.fac), AI_Influence.TreasuryEntry(o.fac)
        if not pic or not entry or not AI_Influence.RewardHeldSum then return nil end
        local balance = tonumber(pic.treas)
        if not balance or balance < 0 then balance = (tonumber(entry.r) or 0) + ((L.pend and tonumber(L.pend[o.fac])) or 0) end
        local available = balance - held - AI_Influence.RewardHeldSum(AI_Influence._rewardHeld, o.fac, nil, now())
        local reserved = math.min(amount, cap, math.max(0, math.floor(available)))
        if reserved <= 0 or (exact and reserved ~= amount) then return nil end
        local terms = {}
        for k, v in pairs(o) do
            if type(v) == "table" or type(v) == "function" or type(v) == "userdata" then return nil end
            terms[k] = v
        end
        d = {fac=o.fac, amt=reserved, terms=terms}
        L.advanceDraws[o.ref] = d
    end
    if save() == false then return nil end -- a live object is never proof that this hold was saved
    return d
end
-- StoreCard queues the write. A real read of the unpaid hold must agree before any native transfer.
local function readAdvanceDraw(terms, paid, acct, callback, matchesExtra)
    local A = AI_Influence
    if not A._treasLoaded or not A.LoadCard or type(terms) ~= "table" or type(callback) ~= "function" then return false end
    local ref, amount = terms.ref, terms.amt
    local draws = A._treasL.advanceDraws
    local function matches(d, book)
        return advanceDrawMatches(d, terms) and d.amt == amount and d.paid == paid and d.acct == acct
            and (not matchesExtra or matchesExtra(d, book))
    end
    if not draws or not matches(draws[ref], A._treasL) then return false end
    A.LoadCard(TREAS_TOKEN, function(card, _, reason)
        local saved = type(card) == "table" and card.advanceDraws
        local current = A._treasL.advanceDraws
        if reason == "ok" and type(saved) == "table" and current
            and matches(current[ref], A._treasL) and matches(saved[ref], card) then
            callback(amount)
        else
            callback(nil)
        end
    end)
    return true
end

function AI_Influence.TreasuryAdvanceReadHold(terms, callback)
    return readAdvanceDraw(terms, nil, nil, callback)
end

function AI_Influence.TreasuryAdvanceReadBooked(terms, paid, acct, callback)
    return readAdvanceDraw(terms, paid, acct, callback)
end

function AI_Influence.TreasuryAdvanceSettle(ref, fac, paid, acct, terms)
    AI_Influence.TreasuryHydrate()
    if not AI_Influence._treasLoaded or type(ref) ~= "string" or ref == ""
        or type(fac) ~= "string" or fac == "" or fac == "player" or type(terms) ~= "table" then return nil end
    paid, acct = AI_Influence.PayAmount(paid), tostring(acct or "")
    if not paid or (acct ~= "0" and acct ~= "1") then return nil end
    local L = AI_Influence._treasL
    local d = L.advanceDraws and L.advanceDraws[ref]
    -- Unlike legacy loans, an unknown receipt cannot invent an advance or its creditor.
    if terms.fac ~= fac or not advanceDrawMatches(d, terms) or paid > d.amt then return nil end
    if d.paid ~= nil then
        if d.paid ~= paid or d.acct ~= acct then return nil end
        if save() == false then return nil end -- retry storage, never debit again
        return d
    end
    local oldEntry = L.fac[fac]
    local oldR, oldT = oldEntry and oldEntry.r, oldEntry and oldEntry.t
    local oldPend = L.pend and L.pend[fac]
    local ok, err = pcall(function()
        if paid > 0 and acct == "0" then
            AI_Influence.TreasuryMove(fac, "player", paid, "an advance for a delivery agreement", true, true)
        end
    end)
    if not ok then
        L.fac[fac] = oldEntry
        if oldEntry then oldEntry.r, oldEntry.t = oldR, oldT end
        L.pend = L.pend or {}; L.pend[fac] = oldPend
        log("ADVANCE TreasuryMove FAILED (settlement): " .. tostring(err))
        return nil
    end
    -- Both the reserve change and receipt share one saved card. A failed save is
    -- unacknowledged, but its live paid mark prevents a second debit on retry.
    d.paid, d.acct = paid, acct
    if save() == false then return nil end
    return d
end
local function creditAdvanceRecovery(L, fac, amount, acct)
    if amount <= 0 or acct ~= "0" then return true end
    local entry = L.fac[fac]
    local previousR, previousT = entry and entry.r, entry and entry.t
    local previousPending = L.pend and L.pend[fac]
    if pcall(AI_Influence.TreasuryMove, "player", fac, amount, "supply advance repayment", true, true) then return true end
    L.fac[fac] = entry
    if entry then entry.r, entry.t = previousR, previousT end
    if L.pend then L.pend[fac] = previousPending end
    return false
end

local function recoveryReserveMatches(book, fac, amount, acct)
    if amount <= 0 or acct == "1" then return true end
    local live = AI_Influence._treasL
    local current = live.fac and live.fac[fac]
    local saved = type(book.fac) == "table" and book.fac[fac]
    if current then
        if type(saved) ~= "table" or saved.r ~= current.r then return false end
    elseif saved then return false end
    local pending = live.pend and live.pend[fac]
    local savedPending = type(book.pend) == "table" and book.pend[fac] or nil
    return pending == savedPending
end

AI_Influence._advanceOffsetPending = AI_Influence._advanceOffsetPending or setmetatable({}, {__mode="k"})
local advanceOffsetPending = AI_Influence._advanceOffsetPending

-- Store the credited amount with its native serial before releasing the receipt.
function AI_Influence.TreasuryAdvanceRecover(ref, fac, station, ware, serial, debited, acct)
    AI_Influence.TreasuryHydrate()
    if not AI_Influence._treasLoaded or type(ref) ~= "string" or type(fac) ~= "string" then return nil end
    local L = AI_Influence._treasL
    local d = L.advanceDraws and L.advanceDraws[ref]
    local amount = AI_Influence.PayAmount(debited)
    local quota = d and type(d.terms) == "table" and tonumber(d.terms.units)
    if not d or d.fac ~= fac or type(d.terms) ~= "table" or d.terms.station ~= station or d.terms.ware ~= ware
        or not d.paid or d.paid <= 0 or d.close or not amount or (acct ~= "0" and acct ~= "1")
        or not quota or type(serial) ~= "number" or serial < 1 or serial > quota or serial ~= math.floor(serial) then return nil end
    local last = d.offset
    if last and serial == last.serial then
        if last.amount ~= amount or last.acct ~= acct or save() ~= true then return nil end
        return last
    end
    if last and advanceOffsetPending[last] then return nil end
    local total = AI_Influence.PayAmount((last and last.total or 0) + amount)
    if serial ~= (last and last.serial or 0) + 1 or not total or total > d.paid then return nil end
    if not creditAdvanceRecovery(L, fac, amount, acct) then return nil end
    d.offset = {serial=serial, amount=amount, acct=acct, total=total}
    advanceOffsetPending[d.offset] = true
    if save() ~= true then return nil end
    return d.offset
end

function AI_Influence.TreasuryAdvanceReadOffset(ref, offset, callback)
    local L = AI_Influence._treasL
    local d = L.advanceDraws and L.advanceDraws[ref]
    if not d or d.close or type(offset) ~= "table" or d.offset ~= offset then return false end
    local serial, amount, acct, total = offset.serial, offset.amount, offset.acct, offset.total
    return readAdvanceDraw(d.terms, d.paid, d.acct, function(confirmed)
        if confirmed then advanceOffsetPending[offset] = nil end
        callback(confirmed)
    end, function(draw, book)
        local o = draw.offset
        return not draw.close and type(o) == "table" and o.serial == serial and o.amount == amount
            and o.acct == acct and o.total == total and recoveryReserveMatches(book, d.fac, amount, acct)
    end)
end

AI_Influence._advanceClosePending = AI_Influence._advanceClosePending or setmetatable({}, {__mode="k"})
local advanceClosePending = AI_Influence._advanceClosePending

function AI_Influence.TreasuryAdvanceClose(terms, paid, delivered, recovered, origin)
    AI_Influence.TreasuryHydrate()
    if not AI_Influence._treasLoaded or type(terms) ~= "table" or type(terms.ref) ~= "string" then return nil end
    local L = AI_Influence._treasL
    local d = L.advanceDraws and L.advanceDraws[terms.ref]
    paid, recovered = AI_Influence.PayAmount(paid), AI_Influence.PayAmount(recovered)
    if not d or type(d.terms) ~= "table" or not paid or not recovered or recovered > paid or d.paid ~= paid
        or type(delivered) ~= "number" or delivered < 0 or delivered ~= math.floor(delivered) then return nil end
    for k, v in pairs(terms) do if d.terms[k] ~= v then return nil end end
    for k, v in pairs(d.terms) do if terms[k] ~= v then return nil end end
    local quota = tonumber(d.terms.units)
    if not quota or quota < 1 or delivered > quota or (origin == "kept") ~= (delivered == quota) then return nil end
    if paid == 0 then
        if origin ~= "unfunded" or delivered ~= 0 then return nil end
    elseif origin ~= "kept" and origin ~= "short" and origin ~= "lost" then return nil end
    if d.offset and advanceOffsetPending[d.offset] then return nil end
    if recovered ~= (d.offset and d.offset.total or 0) then return nil end
    local outstanding = AI_Influence.PayAmount(paid - recovered)
    local prior = d.close
    if prior and (prior.delivered ~= delivered or prior.recovered ~= recovered or prior.origin ~= origin) then return nil end
    d.close = prior or {delivered=delivered, recovered=recovered, origin=origin, outstanding=outstanding}
    if not prior then advanceClosePending[d.close] = true end
    local ok, stored = pcall(save)
    if not ok or stored ~= true then d.close = prior; return nil end
    return d.close
end

function AI_Influence.TreasuryAdvanceReadClose(terms, close, callback)
    local d = AI_Influence._treasL.advanceDraws and AI_Influence._treasL.advanceDraws[terms.ref]
    if not d or type(close) ~= "table" or d.close ~= close then return false end
    local delivered, recovered, origin = close.delivered, close.recovered, close.origin
    local outstanding = d.paid - recovered
    return readAdvanceDraw(terms, d.paid, d.acct, function(confirmed)
        if confirmed then advanceClosePending[close] = nil end
        callback(confirmed)
    end, function(draw)
        local saved = draw.close
        return type(saved) == "table" and saved.delivered == delivered and saved.recovered == recovered
            and saved.origin == origin and saved.outstanding == outstanding
    end)
end

AI_Influence._advanceCollectionPending = AI_Influence._advanceCollectionPending or setmetatable({}, {__mode="k"})
local advanceCollectionPending = AI_Influence._advanceCollectionPending

local function sameAdvanceCollection(row, wanted)
    return type(row) == "table" and row.serial == wanted.serial and row.before == wanted.before
        and row.asked == wanted.asked and row.amount == wanted.amount and row.received == wanted.received
        and row.acct == wanted.acct and row.total == wanted.total
end

-- Only a native receipt on a verified, closed advance can reduce its remaining debt.
-- Keep the opening balance immutable for replay of the original closure.
function AI_Influence.TreasuryAdvanceBookCollection(terms, receipt)
    local A = AI_Influence
    A.TreasuryHydrate()
    if not A._treasLoaded or type(terms) ~= "table" or type(receipt) ~= "table" then return nil end
    local L = A._treasL
    local d = L.advanceDraws and L.advanceDraws[terms.ref]
    if not advanceDrawMatches(d, terms) or type(d.close) ~= "table" or advanceClosePending[d.close] then return nil end
    local opening = A.PayAmount(d.close.outstanding)
    local before, asked = A.PayAmount(receipt.before), A.PayAmount(receipt.asked)
    local amount, received = A.PayAmount(receipt.amount), A.PayAmount(receipt.received)
    local serial, acct = tonumber(receipt.serial), receipt.acct
    if not opening or not before or before <= 0 or not asked or asked <= 0 or asked > before or not amount
        or amount > asked or not received or (acct ~= "0" and acct ~= "1")
        or received ~= ((acct == "1") and amount or 0)
        or not serial or serial < 1 or serial > 1000000000 or serial ~= math.floor(serial) then return nil end
    local total = A.PayAmount(opening - before + amount)
    if not total or total > opening then return nil end
    local nextReceipt = {serial=serial, before=before, asked=asked, amount=amount, received=received, acct=acct, total=total}
    local last = d.collection
    if last and serial == last.serial then
        if not sameAdvanceCollection(last, nextReceipt) or save() ~= true then return nil end
        return last
    end
    if last and advanceCollectionPending[last] then return nil end
    if serial ~= (last and last.serial or 0) + 1 or before ~= A.PayAmount(opening - (last and last.total or 0)) then return nil end
    if not creditAdvanceRecovery(L, d.fac, amount, acct) then return nil end
    d.collection = nextReceipt
    advanceCollectionPending[nextReceipt] = true
    if save() ~= true then return nil end
    return nextReceipt
end

function AI_Influence.TreasuryAdvanceReadCollection(terms, receipt, callback)
    local L = AI_Influence._treasL
    local d = L.advanceDraws and L.advanceDraws[terms.ref]
    if not d or type(receipt) ~= "table" or d.collection ~= receipt then return false end
    local opening = d.close.outstanding
    return readAdvanceDraw(terms, d.paid, d.acct, function(confirmed)
        if confirmed then advanceCollectionPending[receipt] = nil end
        callback(confirmed)
    end, function(draw, book)
        return type(draw.close) == "table" and draw.close.outstanding == opening
            and sameAdvanceCollection(draw.collection, receipt)
            and recoveryReserveMatches(book, d.fac, receipt.amount, receipt.acct)
    end)
end

local function advanceOutstanding(d)
    if type(d) == "table" and type(d.close) == "table" and type(d.terms) == "table" and not advanceClosePending[d.close] then
        local collection = d.collection
        if collection and advanceCollectionPending[collection] then return collection.before end
        return AI_Influence.PayAmount(d.close.outstanding - (collection and collection.total or 0)) or 0
    end
    return 0
end

function AI_Influence.SupplyAdvanceBalanceFor(fac)
    if type(fac) ~= "string" or fac == "" then return nil end
    AI_Influence.TreasuryHydrate()
    if not AI_Influence._treasLoaded then return nil end
    local total = 0
    for _, d in pairs(AI_Influence._treasL.advanceDraws or {}) do
        if type(d) == "table" and d.fac == fac then
            if d.close and advanceClosePending[d.close] then return nil end
            total = total + advanceOutstanding(d)
        end
    end
    return total
end

function AI_Influence.SupplyAdvanceDebts()
    AI_Influence.TreasuryHydrate()
    local rows = {}
    if not AI_Influence._treasLoaded then return {ready=false, rows=rows} end
    for ref, d in pairs(AI_Influence._treasL.advanceDraws or {}) do
        local outstanding = advanceOutstanding(d)
        if outstanding > 0 then
            rows[#rows+1] = {ref=ref, creditor=d.fac, station=d.terms.station, ware=d.terms.ware,
                outstanding=outstanding, due=d.terms.due, state="default"}
        end
    end
    table.sort(rows, function(a,b) return a.due < b.due or (a.due == b.due and a.ref < b.ref) end)
    return {ready=true, rows=rows}
end
-- END CODEX DEC199 SHARED BACKING
function AI_Influence.TreasuryLoanReserve(o, cap)
    if AI_Influence.TreasuryLoanHeld(o.fac) == nil then return nil end
    local L = AI_Influence._treasL
    L.loanDraws = L.loanDraws or {}
    local d = L.loanDraws[o.ref]
    if d then
        if d.fac ~= o.fac or d.paid ~= nil then return nil end
    else
        local terms = {}
        for k, v in pairs(o) do terms[k] = v end -- accepted immutable terms, never subsequent model text
        d = {fac=o.fac, amt=math.min(o.amt,cap), terms=terms}
        if d.amt <= 0 then return nil end
        L.loanDraws[o.ref] = d
    end
    if save() == false then return nil end
    return d
end
function AI_Influence.TreasuryLoanSettle(ref, fac, paid, acct, terms)
    AI_Influence.TreasuryHydrate()
    if not AI_Influence._treasLoaded then return nil end
    paid = AI_Influence.PayAmount(paid)
    if not paid or ref == "" or fac == "" or fac == "player" then return nil end
    local L = AI_Influence._treasL
    L.loanDraws = L.loanDraws or {}
    local d = L.loanDraws[ref]
    if d and (d.fac ~= fac or (d.paid == nil and paid > d.amt)) then return nil end
    if d and d.paid ~= nil then
        if d.paid ~= paid or d.acct ~= tostring(acct or "0") then return nil end
        if save() == false then return nil end -- retry failed persistence, never a second debit
        return d
    end
    d = d or {fac=fac,amt=paid,terms=terms} -- compatible native receipt from an older saved offer
    local oldEntry = L.fac[fac]
    local oldR,oldT = oldEntry and oldEntry.r,oldEntry and oldEntry.t
    local oldPend = L.pend and L.pend[fac]
    local ok,err = pcall(function()
        if paid > 0 and tostring(acct or "") ~= "1" then
            AI_Influence.TreasuryMove(fac,"player",paid,"a loan to the commander",true,true)
        end
    end)
    if not ok then
        L.fac[fac]=oldEntry
        if oldEntry then oldEntry.r,oldEntry.t=oldR,oldT end
        L.pend=L.pend or {};L.pend[fac]=oldPend
        log("LOAN TreasuryMove FAILED (settlement): "..tostring(err))
        return nil
    end
    d.paid,d.acct=paid,tostring(acct or "0")
    L.loanDraws[ref]=d
    if save() == false then return nil end
    return d
end

function AI_Influence.TreasuryLoanBooked(list)
    if not AI_Influence._treasLoaded then return end
    local draws=AI_Influence._treasL.loanDraws or {}
    local changed=false
    for _,l in ipairs(list or {}) do
        local ref=tostring(l.ref or "")
        local d=draws[ref] or (ref:sub(-1)=="x" and draws[ref:sub(1,-2)])
        if d and d.paid~=nil and not d.booked then d.booked=true;changed=true end
    end
    if changed then save() end
end

function AI_Influence.TreasuryRewardHold(due, fac, amount, job, ask)
    AI_Influence.TreasuryHydrate()
    if not AI_Influence._treasLoaded then return false end
    local L=AI_Influence._treasL
    L.rewardAsks=L.rewardAsks or {}
    local k="ask:"..tostring(due)
    local old=L.rewardAsks[k]
    if old and (old.fac~=fac or tostring(old.ask or "")~=tostring(ask or "")) then return false end
    L.rewardAsks[k]=old or {fac=fac,amt=amount,job=tostring(job),ask=ask,t=(GetCurTime and GetCurTime()) or 0}
    if save() == false then return false end
    return L.rewardAsks[k].amt
end
function AI_Influence.TreasuryRewardRelease(due, fac, pid)
    if not AI_Influence._treasLoaded then return false end
    local L=AI_Influence._treasL
    local k="ask:"..tostring(due)
    local h=L.rewardAsks and L.rewardAsks[k]
    if not h then
        if not L._rewardReleaseDirty then return true,true end
        local stored=save() ~= false -- REVIEW7b: retry only the pending atomic settlement, never a second debit.
        if stored then L._rewardReleaseDirty=nil end
        return stored,true
    end
    if h then
        local prefix="cp_"..tostring(due).."_"
        local tail=tostring(pid or ""):sub(1,#prefix)==prefix and tostring(pid):sub(#prefix+1)
        local ask=tail and tail:match("^(%d+)_%d+$")
        if h.fac~=fac or tostring(h.ask or 1)~=tostring(ask or "") then return true,false end
        L.rewardAsks[k]=nil
    end
    local stored=save() ~= false
    L._rewardReleaseDirty=not stored or nil -- volatile retry state; a reload restores the saved outstanding hold.
    return stored,true
end
-- END CODEX LOAN-CAP

-- validation for one price: ok, reason. Real-account factions are left to the engine's own money check in MD.
function AI_Influence.TreasuryCheck(fac, price, value, acct)
    if tostring(acct or "") == "1" then return true end
    if not AI_Influence.TREASURY_ENABLED then
        -- CODEX SPEC4X H4: OFF removes the mod economy, never creates money in an engine dummy account.
        if (tonumber(price) or 0) <= 0 then return true end   -- no outgoing payment (barter)
        return false, "it has no funded account with Faction treasuries OFF", 0
    end
    local pic = AI_Influence.TreasuryPic(fac)
    if not pic then return false, "its treasury has not been assessed yet (the census runs within minutes of a load) - ask again shortly" end
    local cap = AI_Influence.TreasuryCeiling(pic, value, AI_Influence._strat, AI_Influence.TreasuryEntry(fac))
    local pr = math.floor(tonumber(price) or 0)
    if pr > cap then return false, "its treasury cannot bear " .. pr .. " Cr - the most it can pay for this is " .. cap .. " Cr", cap end
    return true, nil, cap
end

-- one line per faction for the hub INTEL page and the log
function AI_Influence.TreasuryLine(fac)
    local pic = AI_Influence.TreasuryPic(fac)
    local ent = AI_Influence.TreasuryEntry(fac)
    local power, inc, desp, _, parts = AI_Influence.TreasuryPower(pic, AI_Influence._strat, ent)
    if not power then return nil end
    return string.format("%s: spend up to %s Cr (reserve %s of cap %s), income %s Cr/h (%d stations, %d sectors, %d yards, %d short, %d wars, x%.2f)%s",
        tostring((AI_Influence.FacDisplay and AI_Influence.FacDisplay(pic.name, fac)) or pic.name or "?"), power, math.floor(ent and ent.r or 0), inc * AI_Influence.TREAS.cap, inc, parts.stations,
        parts.sectors, parts.yards, parts.short, parts.wars, parts.mod, desp and " DESPERATE" or "")
end

-- ---------------------------------------------------------------- the payment law (Ken 2026-10-27)
-- "Conservation / engine-is-treasury: the player's credits that leave him must land in the counterparty faction's treasury, never
-- vanish." The engine keeps no faction account, so MD still takes the credits from the player (reward_player, read back - or
-- transfer_money for a hire) and logs them on Money_log; then it raises AIChat.pay_credit with the payment id, the payee faction and
-- what it REALLY took. The payee's reserve rises by exactly that, ONCE per payment id: a repeated event, or the same id after a
-- reload, credits nothing. With the treasuries OFF the reserve still keeps the receipt (`always`, as a contract reward does).
-- The id is minted on the player's SECOND press (aic_menu.lua, aic_table.lua): no press, no id, no payment.
AI_Influence.PAY_KEEP = 100   -- ids remembered (the save keeps them); far more than can ever be in flight
function AI_Influence.PayId(kind)
    AI_Influence._payN = (AI_Influence._payN or 0) + 1
    local t = (GetCurRealTime and GetCurRealTime()) or 0
    return string.format("%s_%d_%d", (tostring(kind or "pay"):gsub("[^%w]", "")), math.floor(t * 1000) % 1000000000, AI_Influence._payN)
end
-- MD keeps every credit it raised as OWED until Lua answers pay_ack (Pay_credit / Pay_ack / Pay_resend, ai_influence_chat.xml): an
-- event raised while this file was not listening (a load, /reloadui) is raised again, and the id check above makes that safe.
local function payAck(pid)
    if pid == "" then return end
    pcall(function() AddUITriggeredEvent("ai_influence", "pay_ack", { pid = pid }) end)   -- the module's one event: it moves nothing
end
-- acct "1" = the payee keeps a real engine account and MD's transfer_money already put the money there (the account rule, as
-- loans and War_sale): the id is recorded, the mod reserve is not moved (that would pay it twice). cen "0" = the census does not
-- assess this realm (no claimspace tag: the Ministry, Scale Plate, the Alliance ...), so it has no reserve to raise: the money is
-- kept as its RECEIPTS (saved; folded into its reserve if it is ever assessed) and the log says exactly that.
-- Returns true = credited, false = refused for good (both answered to MD), nil = not yet (MD raises it again).
-- GEMINI #191 / #192 / #193 (AGENT-WAYS): allow ec_EC<n>, sp_<id>, and sv_<id> escrows alongside upk_R<n>_<m>
local function isRefundablePid(pid)
    if type(pid) ~= "string" then return false end
    return pid:match("^upk_R%d+_%d+$") ~= nil or pid:match("^ec_EC%d+$") ~= nil or pid:match("^sp_[%w_%-]+$") ~= nil or pid:match("^sv_[%w_%-]+$") ~= nil
end
-- END GEMINI #191 (AGENT-WAYS)

function AI_Influence.PayCredit(pid, fac, amt, why, acct, cen, refundable)
    pid, fac = tostring(pid or ""), tostring(fac or "")
    amt = AI_Influence.PayAmount(amt) or 0
    local L = AI_Influence._treasL
    L.paid = L.paid or {}
    AI_Influence.TreasuryHydrate()
    if not AI_Influence._treasLoaded then   -- the stored ids are not read yet: a replay could not be told from a new payment
        AI_Influence._payQ = AI_Influence._payQ or {}
        table.insert(AI_Influence._payQ, { pid, fac, amt, why, acct, cen, refundable })
        log("AIC PAY credit " .. pid .. " waits for the treasury ledger to be read (" .. amt .. " Cr to " .. fac .. ")")
        return nil
    end
    if pid == "" then log("AIC PAY credit REFUSED - no payment id (" .. amt .. " Cr, " .. tostring(why) .. ")") return false end
    -- GEMINI #191 / #192 / #193 (AGENT-WAYS): guard PayCredit against legacy/stray Pay_resend reversal records
    local revEc = pid:match("^ecref_(EC%d+)$")
    local revUpk = pid:match("^upkr_(R%d+_%d+)$")
    local revSp = pid:match("^spref_([%w_%-]+)_r%d+$") or pid:match("^spref_([%w_%-]+)$")
    local revSv = pid:match("^svref_([%w_%-]+)_r%d+$") or pid:match("^svref_([%w_%-]+)$")
    if revEc or revUpk or revSp or revSv then
        local orig = revEc and ("ec_" .. revEc) or (revUpk and ("upk_" .. revUpk) or (revSp and ("sp_" .. revSp) or ("sv_" .. revSv)))
        return AI_Influence.PayReverse(pid, orig, fac, amt, why, "1")
    end
    if pid:match("^ecref_") or pid:match("^upkr_") or pid:match("^gspr_") or pid:match("^spref_") or pid:match("^svref_") then
        log("AIC PAY credit REFUSED - legacy reversal pid " .. pid .. " (" .. amt .. " Cr, " .. tostring(why) .. ")")
        payAck(pid)
        return false
    end
    -- END GEMINI #191 (AGENT-WAYS)
    local function rememberRefundable()
        if tostring(refundable or "") ~= "1" or not isRefundablePid(pid) or amt <= 0 or fac == "" or fac == "player" then return end
        L.refundable = L.refundable or {}
        if not L.refundable[pid] then
            L.refundable[pid] = { fac=fac, amt=amt, acct=tostring(acct or "")=="1" and "1" or "0", cen=tostring(cen or "")=="0" and "0" or "1", returned=0, rev={} }
            if AI_Influence._payCloseQ and AI_Influence._payCloseQ[pid] then
                AI_Influence._payCloseQ[pid]=nil
                AI_Influence.PayClose(pid)
            end
        end
    end
    -- Refundable identities outlive the general 100-id receipt window while active.
    if L.refundable and L.refundable[pid] then
        if type(L.refundable[pid]) ~= "table" then
            log("AIC PAY credit waits - unusable stored receipt " .. pid)
            return nil
        end
        log("AIC PAY credit SKIPPED - payment " .. pid .. " was already credited")
        payAck(pid)
        return false
    end
    for _, p in ipairs(L.paid) do
        if p == pid then log("AIC PAY credit SKIPPED - payment " .. pid .. " was already credited"); rememberRefundable(); save(); payAck(pid) return false end
    end
    if amt <= 0 then log("AIC PAY nothing taken for payment " .. pid .. " - nothing to credit") payAck(pid) return false end
    if fac == "" or fac == "player" then
        log("AIC PAY " .. amt .. " Cr left the player with NO counterparty faction to receive it (" .. tostring(why) .. ", " .. pid .. ")")
        payAck(pid)
        return false
    end
    L.paid[#L.paid + 1] = pid
    while #L.paid > AI_Influence.PAY_KEEP do table.remove(L.paid, 1) end
    if tostring(acct or "") == "1" then
        rememberRefundable()
        save()
        log("AIC PAY credited " .. amt .. " Cr to " .. fac .. "'s own account - the engine moved it (" .. tostring(why) .. ") pid=" .. pid)
        payAck(pid)
        return true
    end
    if tostring(cen or "") == "0" then
        L.recv = L.recv or {}
        L.recv[fac] = (L.recv[fac] or 0) + amt
        rememberRefundable()
        save()
        log("AIC PAY credited " .. amt .. " Cr to " .. fac .. " as its receipts - it keeps no assessed treasury; receipts now "
            .. math.floor(L.recv[fac]) .. " (" .. tostring(why) .. ") pid=" .. pid)
        payAck(pid)
        return true
    end
    local assessed = AI_Influence.TreasuryPic(fac) ~= nil
    local ok, err = pcall(AI_Influence.TreasuryMove, "player", fac, amt, why, true)   -- saves the ledger and the id with it
    if not ok then
        table.remove(L.paid)
        log("AIC PAY credit FAILED for " .. pid .. " (" .. amt .. " Cr to " .. fac .. "): " .. tostring(err))
        return nil
    end
    rememberRefundable()
    save()
    log("AIC PAY credited " .. amt .. " Cr to " .. fac .. (assessed and "" or " (held until its census - none has run since the load)")
        .. " (" .. tostring(why) .. ") pid=" .. pid)
    payAck(pid)
    return true
end
-- the credits that waited for the ledger's read, in the order they arrived
function AI_Influence.PayDrain()
    local q = AI_Influence._payQ
    AI_Influence._payQ = nil
    for _, x in ipairs(q or {}) do AI_Influence.PayCredit(x[1], x[2], x[3], x[4], x[5], x[6], x[7]) end
    local rq = AI_Influence._payRevQ
    AI_Influence._payRevQ = nil
    for _, x in ipairs(rq or {}) do AI_Influence.PayReverse(x[1], x[2], x[3], x[4], x[5], x[6]) end
end
if RegisterEvent then
    RegisterEvent("AIChat.pay_credit", function(_, param)
        local q = {}
        for k, v in tostring(param or ""):gmatch("([%w_]+)=([^|]*)") do q[k] = v end
        AI_Influence.PayCredit(q.pid, q.fac, q.amt, q.why, q.acct, q.cen, q.refundable)
    end)
end

-- #899: MD reports only the actual positive wallet delta from a refund. Reversing
-- a receipt never pays the player here, and never trusts a new payee/account flag.
-- Unknown original settlement waits for its owed credit; an event replay is inert.
function AI_Influence.PayReverse(pid, original, fac, amount, why, final)
    pid, original, fac = tostring(pid or ""), tostring(original or ""), tostring(fac or "")
    local amt = AI_Influence.PayAmount(amount)
    AI_Influence.TreasuryHydrate()
    if not AI_Influence._treasLoaded then
        AI_Influence._payRevQ = AI_Influence._payRevQ or {}
        if #AI_Influence._payRevQ < 100 then
            AI_Influence._payRevQ[#AI_Influence._payRevQ+1] = {pid,original,fac,amount,why,final}
        end
        return nil
    end
    if pid == "" or original == "" or pid == original or not amt or amt <= 0 then
        log("AIC PAY reversal REFUSED - invalid identity or amount")
        payAck(pid)
        return false
    end
    local L = AI_Influence._treasL
    local p = L.refundable and L.refundable[original]
    if type(p) ~= "table" then
        log("AIC PAY reversal "..pid.." waits for original settlement "..original)
        return nil
    end
    if p.closed then
        log("AIC PAY reversal REFUSED - service was completed "..original)
        payAck(pid)
        return false
    end
    if type(p.rev) ~= "table" or AI_Influence.PayAmount(p.returned) == nil or (p.acct ~= "0" and p.acct ~= "1") then
        log("AIC PAY reversal waits - unusable original receipt "..original)
        return nil
    end
    if p.rev[pid] then
        log("AIC PAY reversal SKIPPED - "..pid.." already recorded")
        save()
        payAck(pid)
        return false
    end
    local returned = AI_Influence.PayAmount(p.returned)
    local paid = AI_Influence.PayAmount(p.amt)
    if p.closed or fac ~= p.fac or not paid or amt > (AI_Influence.PayAmount(paid-returned) or 0) then
        log("AIC PAY reversal REFUSED - payee/amount does not match "..original)
        payAck(pid)
        return false
    end
    -- Prepare before touching the replay marker. Reserve and marker share ONE
    -- saved card; a failed store is retried without a second reserve movement.
    local receipts = math.max(0,tonumber(L.recv and L.recv[fac]) or 0)
    local oldPend = L.pend and L.pend[fac]
    local oldEntry = L.fac and L.fac[fac]
    local oldR,oldT = oldEntry and oldEntry.r,oldEntry and oldEntry.t
    local ok,err = pcall(function()
    if p.acct ~= "1" then
        local fromReceipts = math.min(receipts,amt)
        if fromReceipts > 0 then
            L.recv[fac] = receipts-fromReceipts
            if L.recv[fac] == 0 then L.recv[fac] = nil end
        end
        local remaining = AI_Influence.PayAmount(amt-fromReceipts) or 0
        if remaining > 0 then AI_Influence.TreasuryMove(fac,"",remaining,why,true,true) end
    end
    end)
    if not ok then
        L.recv=L.recv or {};L.recv[fac]=receipts>0 and receipts or nil
        L.pend=L.pend or {};L.pend[fac]=oldPend
        L.fac=L.fac or {};L.fac[fac]=oldEntry
        if oldEntry then oldEntry.r,oldEntry.t=oldR,oldT end
        log("AIC PAY reversal waits - reserve could not be updated: "..tostring(err))
        return nil
    end
    p.rev[pid], p.returned = amt, AI_Influence.PayAmount(returned+amt)
    save()
    log("AIC PAY reversed "..amt.." Cr from "..fac.." original="..original.." pid="..pid..(p.acct=="1" and " (engine account; record only)" or ""))
    if tostring(final or "")=="1" then AI_Influence.PayClose(original) end
    payAck(pid)
    return true
end
-- Completion makes a refund ineligible and bounds old metadata. Active receipts
-- are never evicted to make room for history. No engine or reserve moves here.
function AI_Influence.PayClose(pid)
    pid=tostring(pid or "")
    -- GEMINI #191 (AGENT-WAYS): accept ec_EC<n> as well as upk_R<n>_<m>
    pid=pid:match("^pid=(.+)$") or pid
    if not isRefundablePid(pid) then return end
    -- END GEMINI #191 (AGENT-WAYS)
    local L=AI_Influence._treasL
    local p=L.refundable and L.refundable[pid]
    if not p then
        AI_Influence._payCloseQ=AI_Influence._payCloseQ or {}
        AI_Influence._payCloseQ[pid]=true
        return
    end
    if not p.closed then
        -- Completion needs only an irreversible settled marker, not the full
        -- refund map. Keep every active receipt intact; the account owns history.
        L.refundable[pid]={closed=true}
        L.payClosed=L.payClosed or {}
        L.payClosed[#L.payClosed+1]=pid
        while #L.payClosed>100 do
            local k=table.remove(L.payClosed,1)
            if L.refundable[k] and L.refundable[k].closed then L.refundable[k]=nil end
        end
    end
    save()
end
if RegisterEvent then
    RegisterEvent("AIChat.pay_reverse",function(_,param)
        local q={}
        for k,v in tostring(param or ""):gmatch("([%w_]+)=([^|]*)") do q[k]=v end
        AI_Influence.PayReverse(q.pid,q.original,q.fac,q.amt,q.why,q.final)
    end)
    RegisterEvent("AIChat.pay_close",function(_,param) AI_Influence.PayClose(param) end)
end

log("aic_treasury.lua loaded")
if AI_Influence.GuardStore then AI_Influence.GuardStore(TREAS_TOKEN, save, AI_Influence.TreasuryHydrate) end   -- #781 never write before the read

