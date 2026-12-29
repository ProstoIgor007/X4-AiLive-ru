-- aic_reward.lua - CONSERVATION (the 2026-10-27 economic audit, queue rank 2): A CONTRACT'S REWARD IS PAID BY THE FACTION THAT
-- ISSUED IT. Until now MD paid every contract reward and revocation retainer with reward_player, which MINTS credits: nobody's
-- treasury fell, and the logbook said "Payment released from the faction treasury". Now:
--   posting - MintContract asks RewardPost first: the issuer posts only what it can fund - its real account (the census read of
--             faction.money) or its SPEC-618 spendable reserve (TreasuryPower), less what its other open contracts already hold.
--             A shortfall posts a smaller reward and the briefing says so; a treasury that cannot fund even a quarter of it posts
--             nothing, and the player is told in-world (at most once an hour per faction) - never a silent drop. An issuer whose
--             treasury has not been assessed yet (right after a load) waits up to WAIT for it; one never assessed posts nothing,
--             logged only (the player never saw an offer, so nothing is taken from him).
--   holding - what an open contract commits is HELD out of its issuer's funds: tentatively when it is posted, confirmed by MD when
--             the offer really stands (contract_offered - re-sent for every accepted mission after a load), kept for the mission
--             once accepted, released when it is withdrawn, fails or is paid. A repeated job id never resets an accepted hold.
--   paying  - MD OWNS THE DEBT: aic_contracts.xml records what is owed (Contract_dues) before it raises AIChat.contract_due, and
--             raises it again every 5 min until it is settled; this answers contract_pay with the cap the issuer's treasury can
--             bear. MD pays each debt once, FROM the faction (transfer_money, capped at its account or at that cap; a cap of 0 pays
--             nothing), writes Money_log and the logbook with the amount REALLY paid (a shortfall is announced), and returns
--             AIChat.contract_paid - the issuer's reserve falls by what was paid (TreasuryMove). Every unpaid earned balance stands.
--   the law - "Rewards come from the issuer's treasury" holds whatever the Faction treasuries setting: with it OFF negotiations
--             are uncapped, but a reward is still sized to the issuer's reserve and drawn from it.
--   other debts (CONSERVATION P1, rulings check 18) - a supply premium (kind supply) and a reparation installment owed to the player
--             (kind reparation) ride the same ledger and the same payment: sized here, paid by MD capped, the payer's reserve drawn
--             with the treasuries OFF too. As with rewards and retainers, they STAND until paid: MD asks again each hour, numbering each ask, and this echoes it.
--   in flight (the conservation fix review) - an ask sent to MD HOLDS what it may pay ("ask:<due>") until MD answers, so one payer's
--             debts asked in the same breath (a load, the hourly re-ask) share its reserve instead of each being capped at all of it.
--             The reserve is drawn ONCE per payment id: MD keeps a payment until this answers contract_drawn (the receipts lane's
--             pay_ack pattern) and the id is saved with the reserve it moved. A draw that cannot happen is an [=ERROR=] line.
-- Law 4a holds: this file moves no engine credits and reads no faction money itself; it sizes, holds and records.
-- Its own file: aic_uix.lua is past the editor limit; MintContract carries a one-line hook.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][REWARD] " .. tostring(m)) end end

A.REWARD = A.REWARD or {
    FLOOR = 0.25,           -- an issuer that cannot fund this share of the reward it meant to offer posts nothing
    MIN = 10000,            -- nor a contract worth less than this
    MAX = 5000000,          -- the most one contract is posted at (MD's per-payment ceiling, as Supply_pay / Tribute_pay)
    TENT_TTL = 120,         -- a hold taken at posting lapses if MD never confirms the offer (a duplicate job, or no station)
    OFFER_TTL = 3 * 3600,   -- an unaccepted offer's hold lapses (offers run 2 h)
    HELD_TTL = 12 * 3600,   -- an accepted contract's hold lapses (the longest mission window is 2 h + 5 h)
    SAY_GAP = 3600,         -- a faction's "cannot fund" notice at most once an hour
    WAIT = 900,             -- a payment due (or a post) right after a reload waits this long for the issuer's treasury to be assessed
    ASK_TTL = 120,          -- an ask in flight holds what it may pay until MD answers (it answers at once; MD asks again in 5 min)
}
A._rewardHeld = A._rewardHeld or {}   -- job -> { fac, amt, t, acc, tent }: what an open contract has committed of its issuer's funds;
                                      -- "ask:<due>" -> { fac, amt, t, ask = due, job }: what an ask MD has not answered yet may pay
A._rewardDue = A._rewardDue or {}     -- due id -> a payment waiting for the census to assess its issuer (MD keeps the debt itself)
A._rewardPostQ = A._rewardPostQ or {} -- job -> { fac, param, t }: a post waiting for its issuer's treasury to be assessed
A._rewardSaid = A._rewardSaid or {}   -- fac -> when it last said it could not fund a contract

local DEFAULT_SUMMARY = "A faction at war is paying for combat support along its contested frontier."   -- MintContract's own
local function int(v) return math.floor(tonumber(v) or 0) end
local function now()
    if A.GameSeconds then
        local ok, t = pcall(A.GameSeconds)
        if ok and tonumber(t) then return tonumber(t) end
    end
    return (GetCurTime and GetCurTime()) or 0
end
local function kv(param)
    local q = {}
    for k, v in tostring(param or ""):gmatch("([%w_]+)=([^|]*)") do q[k] = v end
    return q
end

-- pure: a faction's live holds (lapsed ones are dropped), not counting `except` (the contract being paid or re-posted - one key, or a
-- list). An ask in flight ("ask:<due>") holds the money its own contract's hold held: that hold is not counted a second time.
function A.RewardHeldSum(held, fac, except, t)
    local R, sum, skip, over = A.REWARD, 0, {}, {}
    if type(except) == "table" then for _, k in pairs(except) do skip[tostring(k)] = true end
    elseif except ~= nil then skip[tostring(except)] = true end
    for job, h in pairs(held or {}) do
        local ttl = h.ask and (R.ASK_TTL or 120) or (h.acc and R.HELD_TTL or (h.tent and R.TENT_TTL or R.OFFER_TTL))
        if (tonumber(t) or 0) - (tonumber(h.t) or 0) > ttl then held[job] = nil
        elseif h.ask and h.job then over[tostring(h.job)] = true end
    end
    -- CODEX LOAN-CAP: native asks survive UI reload and never expire before settlement.
    local pending=(held==A._rewardHeld and A._treasL and A._treasL.rewardAsks) or {}
    for _,h in pairs(pending) do if h.job then over[tostring(h.job)]=true end end
    for job, h in pairs(held or {}) do
        if h.fac == fac and not skip[job] and not over[job] and not pending[job] then sum = sum + int(h.amt) end
    end
    for job,h in pairs(pending) do
        if h.fac==fac and not skip[job] then sum=sum+int(h.amt) end
    end
    return sum
end

-- pure: what the issuer can commit to a contract now (nil only when `on` is false - no caller in this file passes that: the law
-- holds whatever the Faction treasuries setting). A real account commits what it holds; a dummy account its SPEC-618 spendable
-- (reserve, plus war credit when desperate); with no census picture (after a reload) its STORED reserve; a faction never
-- assessed commits nothing.
function A.RewardFunds(pic, ent, held, on, known)
    if not on then return nil, "off" end
    held = int(held)
    if type(pic) == "table" and tonumber(pic.treas) and tonumber(pic.treas) >= 0 then
        return math.max(0, int(pic.treas) - held), "account"
    end
    local power
    if type(pic) == "table" and A.TreasuryPower then power = A.TreasuryPower(pic, known, ent) end
    if power == nil and type(ent) == "table" and tonumber(ent.r) then power = math.max(0, int(ent.r)) end
    if power == nil then return 0, "unassessed" end
    return math.max(0, int(power) - held), "reserve"
end

-- pure: the reward a contract is posted at -> amount (0 = not posted), why (nil | "reduced" | "short" | "none")
function A.RewardPostAmount(asked, funds)
    local R = A.REWARD
    asked = math.min(int(asked), R.MAX)
    if asked <= 0 then return 0, "none" end
    if funds == nil or funds >= asked then return asked, nil end
    if funds < math.max(R.MIN, asked * R.FLOOR) then return 0, "short" end
    return math.floor(funds / 1000) * 1000, "reduced"
end

local function notify(msg)
    pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification", message = msg }) end)
end
-- the issuer's name in-world: the census picture's, else the name MD pushed for it (never the raw id while either is known)
local function name(fac)
    local pic = A.TreasuryPic and A.TreasuryPic(fac)
    if type(pic) == "table" and pic.name and pic.name ~= "" then return tostring(pic.name) end
    local n = A.FactionName and A.FactionName(fac)
    return (n and n ~= "") and tostring(n) or tostring(fac)
end
-- the issuer's picture and reserve entry: accrued when the census knows it, else the stored one - each with what TreasuryMove
-- deferred to it and the census has not applied yet (it never does while the Faction treasuries are OFF)
local function books(fac)
    local pic = A.TreasuryPic and A.TreasuryPic(fac)
    local L = A._treasL
    local pend = (L and L.pend and tonumber(L.pend[fac])) or 0
    if pic and A.TreasuryEntry then
        local e = A.TreasuryEntry(fac)
        if type(e) == "table" and pend ~= 0 then return pic, { r = math.max(0, int((tonumber(e.r) or 0) + pend)), t = e.t } end
        return pic, e
    end
    if A.TreasuryHydrate then pcall(A.TreasuryHydrate) end
    L = A._treasL
    local st = L and L.fac and L.fac[fac]
    if type(st) == "table" and tonumber(st.r) then
        pend = (L.pend and tonumber(L.pend[fac])) or 0
        return nil, { r = math.max(0, int(tonumber(st.r) + pend)) }
    end
    return nil, nil
end
-- MintContract's param again, from its parsed table (each value came from a split on '|', so it holds none)
local function reparam(c)
    local t = {}
    for k, v in pairs(c) do
        if type(v) == "string" or type(v) == "number" then t[#t + 1] = tostring(k) .. "=" .. tostring(v) end
    end
    table.sort(t)
    return table.concat(t, "|")
end

-- MintContract's hook: size the reward to what the issuer can fund. false = not posted (said in-world, or waiting for the census)
function A.RewardPost(c)
    if type(c) ~= "table" then return false end
    local fac = tostring(c.faction or "")
    if fac == "" or fac == "player" then return false end
    local job = tostring(c.job)
    local asked = int(tonumber(c.reward) or 250000)   -- MintContract's own default
    local t = now()
    local h = A._rewardHeld[job]
    if h and h.acc then
        -- this job is accepted and running: MD will not post it twice, and its hold stands as it is (a repeated id never resets it)
        c.reward = int(h.amt)
        log("REWARD " .. fac .. " " .. job .. " is accepted and running - its hold of " .. int(h.amt) .. " Cr stands")
        return true
    end
    local pic, ent = books(fac)
    local held = A.RewardHeldSum(A._rewardHeld, fac, job, t)
    -- CODEX LOAN-CAP: unconfirmed loans consume the same backing; unread is not zero.
    local loans=A.TreasuryLoanHeld and A.TreasuryLoanHeld(fac)
    local funds,src
    if A.TreasuryLoanHeld and loans==nil then funds,src=0,"unassessed"
    else funds,src=A.RewardFunds(pic,ent,held+(loans or 0),true,A._strat) end
    if src == "unassessed" then
        -- not "too low": its treasury is not known yet (the census runs within minutes of a load). The post waits for it.
        local q = A._rewardPostQ[job]
        A._rewardPostQ[job] = { fac = fac, param = reparam(c), t = q and q.t or t }
        log("REWARD " .. fac .. " " .. job .. ": its treasury has not been assessed yet - the post waits for it (" .. A.REWARD.WAIT .. " s at most)")
        return false
    end
    A._rewardPostQ[job] = nil
    local amt, why = A.RewardPostAmount(asked, funds)
    if amt <= 0 then
        log("REWARD " .. fac .. " cannot fund " .. job .. ": asked " .. asked .. " Cr, can commit " .. tostring(funds)
            .. " (" .. tostring(src) .. ", " .. held .. " held by its open contracts) - not posted")
        if t - (A._rewardSaid[fac] or -1e12) >= A.REWARD.SAY_GAP then
            A._rewardSaid[fac] = t
            notify("[Contracts] " .. name(fac) .. " cannot fund the contract it meant to post"
                .. (c.title and (" (" .. tostring(c.title) .. ")") or "") .. ": its treasury is too low.")
        end
        return false
    end
    if why == "reduced" then
        local plain = tostring(c.summary or DEFAULT_SUMMARY)
        c.task = c.task or plain   -- the objective keeps the plain task; the funds line belongs to the briefing
        c.summary = plain .. " Funds are short: " .. amt .. " Cr is all its treasury can commit."
        log("REWARD " .. fac .. " reduces " .. job .. " from " .. asked .. " to " .. amt .. " Cr (" .. tostring(src) .. ")")
    end
    c.reward = amt
    -- held now (so a second post in the same breath sees it), confirmed when MD really posts the offer (contract_offered)
    if not h then A._rewardHeld[job] = { fac = fac, amt = amt, t = t, tent = true } end
    log("REWARD " .. fac .. " posts " .. job .. " at " .. amt .. " Cr (can commit " .. tostring(funds) .. ", " .. tostring(src) .. ")")
    return true
end

-- MD posted the offer (or, after a load, an accepted mission still runs: acc=1): the issuer's funds are held for it
function A.RewardOffered(param)
    local q = kv(param)
    local job, fac, amt = tostring(q.job or ""), tostring(q.fac or ""), int(q.amt)
    if job == "" or fac == "" or fac == "player" or amt <= 0 then return end
    local acc = (q.acc == "1")
    local h = A._rewardHeld[job]
    if h and h.acc and not acc then return end   -- an accepted mission's hold is never reset by a repeated offer
    A._rewardHeld[job] = { fac = fac, amt = amt, t = now(), acc = acc or nil }
    log("REWARD " .. fac .. " holds " .. amt .. " Cr for " .. job .. (acc and " (an accepted mission, after a load)" or " (the offer stands)"))
end
-- MD withdrew an offer that was never accepted: its hold is released (an accepted one is released by its ending or payment)
function A.RewardReleased(param)
    local j = tostring(kv(param).job or "")
    local h = A._rewardHeld[j]
    if h and not h.acc then A._rewardHeld[j] = nil end
end

-- the kinds of debt MD records (anything else is a reward); the treasury log's words for each
local KINDS = { retainer = true, supply = true, reparation = true }
local WHY = { retainer = "retainer for a revoked contract", supply = "supply contract premium", reparation = "war reparations" }
-- CODEX ERRAND-PAY-1: the agreed errand debt uses the same conserved cap and once-only reserve draw.
KINDS.errand, WHY.errand = true, "delivery errand top-up"
-- END CODEX ERRAND-PAY-1
-- pure: MD's wire -> the payment due (the due id is FIRST, the title LAST and may hold anything, so it is read greedily; the ask
-- number of a standing debt is read only before the title)
function A.RewardDueParse(param)
    local p = tostring(param or "")
    local function f(k) return p:match("^" .. k .. "=([^|]*)") or p:match("|" .. k .. "=([^|]*)") end
    local head = p:match("^(.-)|title=") or p
    local kd = f("kind")
    local q = { due = f("due"), job = f("job"), fac = f("fac"), amt = int(f("amt")), kind = KINDS[kd] and kd or "reward",
                ask = tonumber(head:match("^ask=([^|]*)") or head:match("|ask=([^|]*)")), title = p:match("|title=(.*)$") or "a contract" }
    if not q.due or q.due == "" or not q.job or q.job == "" or not q.fac or q.fac == "" or q.amt <= 0 then return nil end
    return q
end

-- the cap a payment is made against: what the issuer can bear less its OTHER open contracts and its OTHER asks in flight (its own
-- hold and its own ask are this money), whatever the Faction treasuries setting; nil = its treasury cannot be read yet (the census
-- has not run since a reload)
function A.RewardPayCap(fac, job, due)
    local pic, ent = books(fac)
    if not pic and not ent then return nil end
    local loans=A.TreasuryLoanHeld and A.TreasuryLoanHeld(fac)
    if A.TreasuryLoanHeld and loans==nil then return nil end
    local funds = A.RewardFunds(pic, ent, A.RewardHeldSum(A._rewardHeld, fac, { tostring(job), "ask:" .. tostring(due) }, now())+(loans or 0), true, A._strat)
    return math.max(0, int(funds))
end

-- the agreed sum goes to MD as agreed: MD applies its own per-payment ceiling and announces it as a shortfall
local function send(q, cap)
    cap = math.max(0, int(cap))
    -- IN FLIGHT (the conservation fix review): what MD may pay on this ask is HELD until it answers (contract_paid clears it), so the
    -- payer's next debt asked in the same breath is capped at what is left - before, two 300,000 debts asked together from a 400,000
    -- reserve were each capped at 400,000 and MD paid 600,000. MD pays at most the debt, the cap and its 5M ceiling.
    local hold = math.min(int(q.amt), cap, A.REWARD.MAX)
    -- CODEX LOAN-CAP: persist before native dispatch, including across reload/late receipts.
    if A.TreasuryRewardHold then
        local admitted=A.TreasuryRewardHold(q.due,q.fac,hold,q.job,q.ask)
        if admitted==false then q.t=q.t or now();A._rewardDue[q.due]=q;return end
        if int(q.amt)>admitted then cap=math.min(cap,admitted) end
        hold=math.min(hold,admitted)
    end
    A._rewardHeld["ask:" .. tostring(q.due)] = (hold > 0) and { fac = q.fac, amt = hold, t = now(), ask = tostring(q.due), job = tostring(q.job) } or nil
    pcall(function() AddUITriggeredEvent("ai_influence", "contract_pay", { due = q.due, fac = q.fac, amt = q.amt, cap = cap, job = q.job, kind = q.kind, title = q.title,
        ask = q.ask }) end)   -- a standing debt's ask number goes back as MD sent it (MD pays each ask once)
    log("REWARD due (" .. q.kind .. ") " .. q.job .. " [" .. q.due .. (q.ask and (" ask " .. q.ask) or "") .. "]: " .. q.amt .. " Cr from " .. q.fac .. ", its treasury can bear " .. cap .. " Cr")
end
function A.RewardDue(param)
    local q = A.RewardDueParse(param)
    if not q then log("REWARD due refused: unreadable '" .. tostring(param) .. "'") return end
    if A._rewardDue[q.due] then return end   -- already waiting for the census (MD asks again every 5 min until it is settled)
    local cap = A.RewardPayCap(q.fac, q.job, q.due)
    if cap == nil then
        q.t = now()
        A._rewardDue[q.due] = q
        log("REWARD due " .. q.job .. " [" .. q.due .. "] waits for " .. q.fac .. "'s treasury to be assessed (the census runs within minutes of a load)")
        return
    end
    send(q, cap)
end
-- a payment that waited for the census: paid once the issuer's treasury can be read; after WAIT, against nothing known (MD then
-- pays only from a real account, and says what it could not pay). A post that waited for the census is made once it can be.
function A.RewardTick()
    local t = now()
    local dues, posts = {}, {}
    for id, q in pairs(A._rewardDue) do dues[#dues + 1] = id end
    for job in pairs(A._rewardPostQ) do posts[#posts + 1] = job end
    for _, id in ipairs(dues) do
        local q = A._rewardDue[id]
        local cap = A.RewardPayCap(q.fac, q.job, q.due)
        if cap ~= nil then A._rewardDue[id] = nil; send(q, cap)
        elseif t - (q.t or t) >= A.REWARD.WAIT then A._rewardDue[id] = nil; send(q, 0) end
    end
    for _, job in ipairs(posts) do
        local p = A._rewardPostQ[job]
        local pic, ent = books(p.fac)
        if pic or ent then
            A._rewardPostQ[job] = nil
            log("REWARD " .. p.fac .. "'s treasury is assessed - posting " .. job)
            if A.MintContract then pcall(A.MintContract, p.param) end
        elseif t - (p.t or t) >= A.REWARD.WAIT then
            A._rewardPostQ[job] = nil
            log("REWARD " .. p.fac .. " " .. job .. " not posted: its treasury was never assessed (the census reads the factions that hold space)")
        end
    end
end
-- THE DRAW, ONCE PER PAYMENT (the conservation fix review, finding 4): MD keeps a payment it made from a dummy account until this
-- answers contract_drawn (aic_contracts.xml Contract_drawn / Contract_drawn_resend - the receipts lane's pay_ack), and the payment id
-- is saved WITH the reserve TreasuryMove moves (the treasury card), so a save or a /reloadui between MD's payment and the draw is drawn
-- on the re-send, and a re-send of a drawn payment draws nothing. -> true (drawn before), false (claimed now: draw it), nil (the
-- stored ids are not read yet - MD sends it again)
local function claim(pid, kind)
    if pid == "" then return false end   -- an older MD sends no id: drawn as it comes (it is never sent again)
    if A.TreasuryHydrate then pcall(A.TreasuryHydrate) end
    local L = A._treasL
    if not A._treasLoaded or type(L) ~= "table" then return nil end
    -- CODEX ERRAND-PAY-1: durable errand debit ids share the reserve's card/save, not the bounded ordinary cache.
    if kind == "errand" then
        L.errandPaid = L.errandPaid or {}
        if L.errandPaid[pid] then return true end
        L.errandPaid[pid] = now()
        return false
    end
    -- END CODEX ERRAND-PAY-1
    L.paid = L.paid or {}
    for _, p in ipairs(L.paid) do if p == pid then return true end end
    L.paid[#L.paid + 1] = pid
    while #L.paid > (A.PAY_KEEP or 100) do table.remove(L.paid, 1) end
    return false
end
local function unclaim(pid, kind)
    local L = A._treasL
    -- CODEX ERRAND-PAY-1: a failed reserve move must remain retryable.
    if kind == "errand" and type(L) == "table" and type(L.errandPaid) == "table" then L.errandPaid[pid] = nil; return end
    -- END CODEX ERRAND-PAY-1
    if pid ~= "" and type(L) == "table" and type(L.paid) == "table" and L.paid[#L.paid] == pid then table.remove(L.paid) end
end
-- MD paid (or could not): the issuer's reserve falls by what really reached the player; the contract's hold and the ask's are released
function A.RewardPaid(param)
    local q = kv(param)
    local paid, asked = int(q.paid), int(q.asked)
    local pid, how, ack = tostring(q.pid or ""), "", true
    -- a real account paid from itself (the engine's own books fell): its mod reserve is not drawn a second time
    if paid > 0 and tostring(q.acct or "") ~= "1" then
        -- CODEX ERRAND-PAY-1: MD retains the reserve ACK after the bounded Lua pid cache rolls over.
        if q.kind == "errand" and q.reserve_drawn == "1" and pid ~= "" then
            how = " - sent again: its reserve draw is acknowledged already"
        -- END CODEX ERRAND-PAY-1
        elseif not A.TreasuryMove then
            ack = false   -- never silent (finding 3): the player has the credits and no treasury fell
            log("[=ERROR=] AIC REWARD reserve NOT drawn: " .. paid .. " Cr reached the player from " .. tostring(q.fac) .. " (" .. tostring(WHY[q.kind] or "contract reward")
                .. ", " .. pid .. ") and no treasury fell - aic_treasury.lua is not loaded (MD sends it again)")
        else
            local seen = claim(pid, q.kind)
            if seen == nil then
                ack, how = false, " - the treasury ledger is not read yet: its reserve is drawn when MD sends it again"
            elseif seen then
                how = " - sent again: its reserve was drawn already"
            else
                -- CODEX LOAN-CAP: a newly held ask saves its draw/replay id
                -- together with releasing the hold, never between those steps.
                local L=A._treasL
                local h=L.rewardAsks and L.rewardAsks["ask:"..tostring(q.due)]
                local prefix="cp_"..tostring(q.due).."_"
                local tail=pid:sub(1,#prefix)==prefix and pid:sub(#prefix+1)
                local reserved=h and h.fac==q.fac and tostring(h.ask or 1)==tostring(tail and tail:match("^(%d+)_%d+$") or "") or false
                local old=L.fac[q.fac];local oldR,oldT=old and old.r,old and old.t
                local oldPend=L.pend and L.pend[q.fac]
                local ok, err = pcall(A.TreasuryMove, q.fac, "player", paid, WHY[q.kind] or "contract reward", true, reserved)
                if not ok then
                    L.fac[q.fac]=old;if old then old.r,old.t=oldR,oldT end
                    L.pend=L.pend or {};L.pend[q.fac]=oldPend
                    unclaim(pid, q.kind)
                    ack = false
                    log("[=ERROR=] AIC REWARD reserve NOT drawn: " .. paid .. " Cr from " .. tostring(q.fac) .. " (" .. tostring(WHY[q.kind] or "contract reward")
                        .. ", " .. pid .. "): " .. tostring(err) .. " (MD sends it again)")
                end
            end
        end
    end
    -- CODEX LOAN-CAP: a failed reserve draw retains its backing until MD retries.
    if ack then
        local released=true
        if A.TreasuryRewardRelease and q.due then ack,released=A.TreasuryRewardRelease(q.due,q.fac,pid) end
        if ack and released then
            if q.job then A._rewardHeld[tostring(q.job)] = nil end
            if q.due then A._rewardDue[tostring(q.due)] = nil; A._rewardHeld["ask:" .. tostring(q.due)] = nil end
        end
    end
    -- MD keeps only a payment from a dummy account (paid, acct 0) until this answers; the answer moves nothing
    if ack and pid ~= "" and paid > 0 and tostring(q.acct or "") ~= "1" then
        pcall(function() AddUITriggeredEvent("ai_influence", "contract_drawn", { pid = pid }) end)
    end
    log("REWARD paid (" .. tostring(q.kind) .. ") " .. tostring(q.job) .. " [" .. tostring(q.due) .. "]: " .. paid .. " of " .. asked .. " Cr from " .. tostring(q.fac)
        .. (tostring(q.acct or "") == "1" and " (its own account)" or "") .. how
        .. (paid < asked and " - SHORT, the rest stands as its debt (asked again in an hour)" or ""))
end

-- #900 The existing reward owner consumes MD's current debt/terms snapshot.
-- No card can authorize cargo or revive a debt from a different save branch.
A._inKind = A._inKind or { debts = {}, scan = {}, pressed = {}, history = {} }
local function ikOn() return A.TuneGet and A.TuneGet("e_inKindOn") == true end
local function ikEvent(control, p)
    if not AddUITriggeredEvent then return false end
    return pcall(AddUITriggeredEvent, "ai_influence", control, p or {})
end
local function ikName(fac) return (A.FactionName and A.FactionName(fac)) or "the issuing realm" end
local function ikText(p)
    return p.qty .. " " .. p.name .. " (" .. p.unit .. " Cr each; up to " .. (p.qty*p.unit) .. " Cr)"
end
function A.InKindBegin() A._inKind.next,A._inKind.nextHistory = {},{} end
function A.InKindDebt(wire)
    local q=kv(wire);local n=tonumber(q.left)
    if not A._inKind.next or not q.due or not q.fac or not n or n<=0 then return end
    A._inKind.next[q.due]={due=q.due,fac=q.fac,left=n,kind=q.kind,state=q.state or "",offer=q.offer or "",quiet=tonumber(q.quiet) or 0,pkgs={}}
end
function A.InKindPackage(wire)
    local head,name=tostring(wire or ""):match("^(.-)|name=(.*)$")
    if not head then return end
    local q=kv(head);local d=A._inKind.next and A._inKind.next[q.due]
    local qty,unit,untilT=tonumber(q.qty),tonumber(q.unit),tonumber(q["until"])
    if not d or not q.id or not qty or qty<1 or qty~=math.floor(qty) or not unit or unit<1 or not untilT then return end
    d.pkgs[#d.pkgs+1]={id=q.id,sid=q.sid,wid=q.wid,qty=qty,unit=unit,untilT=untilT,got=tonumber(q.got) or 0,
        heard=q.heard=="1",name=tostring(name):gsub("[|\r\n]"," ")}
end
function A.InKindEnd()
    local Z=A._inKind;if not Z.next then return end
    Z.debts,Z.next,Z.ready=Z.next,nil,true
    Z.history,Z.nextHistory=Z.nextHistory or {},nil
    log("AIC INKIND SYNC debts="..(function()local n=0;for _ in pairs(Z.debts)do n=n+1 end;return n end)())
end
function A.InKindTick()
    local Z,t=A._inKind,now()
    if Z.sync and t<Z.sync then Z.sync=nil;Z.scan={};Z.pressed={};Z.ready=false end
    if not Z.sync or t-Z.sync>=30 then Z.sync=t;ikEvent("inkind_sync") end
    if not Z.ready or not ikOn() then return end
    local best={}
    for _,d in pairs(Z.debts)do
        if d.state=="" and d.left>=50000 and t>=d.quiet and d.fac~="player" and (not best[d.fac] or d.left>best[d.fac].left) then best[d.fac]=d end
    end
    for fac,d in pairs(best)do
        if not Z.scan[d.due] or t-Z.scan[d.due]>=3600 then Z.scan[d.due]=t;ikEvent("inkind_scan",{due=d.due}) end
        if #d.pkgs>0 and (not Z.pressed[fac] or t-Z.pressed[fac]>=86400) and A.StratEngage then
            Z.pressed[fac]=t;A.StratEngage(fac,30,"owes the commander "..d.left.." Cr it could not pay; real goods are available to offer")
        end
    end
end
function A.InKindLegal(out,fac,pic)
    if not ikOn() or not A._inKind.ready or fac=="player" or type(pic)~="table" or pic.locked or (tonumber(pic.relp) or -1)<=-0.1 then return end
    local best
    for _,d in pairs(A._inKind.debts)do
        if d.fac==fac and (not best or d.left>best.left)then best=d end
    end
    if not best or best.state~="" or now()<best.quiet then return end
    for _,p in ipairs(best.pkgs)do
        if now()<p.untilT and p.qty*p.unit<=best.left then
            out[#out+1]={kind="settle_in_kind",target="player",demand=p.id,due=best.due,
                text="offer collection of "..ikText(p).." against "..best.left.." Cr owed; stock may change, only actual delivery settles debt; the remainder stays owed"}
        end
    end
end
function A.InKindCouncilBlock(fac)
    if not ikOn() or not A._inKind.ready then return "" end
    local lines={}
    for _,d in pairs(A._inKind.debts)do
        if d.fac==fac then lines[#lines+1]="- earned debt to the commander: "..d.left.." Cr ("..tostring(d.kind).."); "..(d.state~="" and d.state or "unpaid") end
    end
    local h=A._inKind.history[fac];if h then lines[#lines+1]="- last goods settlement: "..h end
    if #lines==0 then return "" end
    return "\nDEBTS TO THE COMMANDER (current saved engine record; facts, not advice):\n"..table.concat(lines,"\n")
        .."\nGoods in the listed choices are not reserved. Offering is your choice; hold is also available. No money moves when goods are collected."
end
function A.InKindAnswer(d,reply,legal)
    if type(d)~="table" or d.kind~="settle_in_kind" then return d end
    local id=tostring(reply or ""):match('"demand"%s*:%s*"([^"]+)"')
    if not id or id=="none" or id:find("|",1,true) then return nil end
    for _,x in ipairs(legal or {})do
        if x.kind==d.kind and x.target==d.target and x.demand==id then d.demand,d.line=id,x;return d end
    end
    return nil
end
function A.InKindApply(fac,d)
    local line=type(d)=="table" and d.line
    local debt=line and A._inKind.debts[line.due]
    if not ikOn() or not line or not debt or debt.fac~=fac or debt.state~="" then return false end
    local listed=false;for _,p in ipairs(debt.pkgs)do if p.id==d.demand and now()<p.untilT then listed=true end end
    if not listed then return false end
    local who=A.StratLeader and A.StratLeader(fac)
    local by=type(who)=="table" and (who.name or who.nm) or who
    return ikEvent("inkind_propose",{due=debt.due,pkg=d.demand,by=tostring(by or ikName(fac)),said=tostring(d.statement or ""):sub(1,600)})
end
function A.InKindOrders()
    local out={};if not A._inKind.ready then return out end
    for _,d in pairs(A._inKind.debts)do
        local p=d.pkgs[1]
        if p and p.heard and now()<p.untilT then
            if d.state=="OFFERED" and ikOn() then
                out[#out+1]={kind="SETTLEMENT",color="accent",icon="aic_corps_ord_security",pri=2,
                    text=ikName(d.fac).." owes "..d.left.." Cr. Offers collection of "..ikText(p)..". Stock may change; only goods received reduce the debt.",
                    act={{label="ACCEPT",act="inkind",arg=d.due,offer=p.id,two=true},{label="DECLINE",act="inkind_decline",arg=d.due,offer=p.id}}}
            elseif d.state=="COLLECTING" then
                out[#out+1]={kind="SETTLEMENT",color="accent",icon="aic_corps_ord_security",pri=2,
                    text="COLLECTION: "..ikText(p)..". Received "..p.got.."/"..p.qty.."; "..d.left.." Cr still owed. Dock a ship with compatible free cargo space; "..math.max(0,math.ceil((p.untilT-now())/3600)).." hours remain.",act=p.got==0 and {{label="WITHDRAW",act="inkind_withdraw",arg=d.due,offer=p.id,two=true}} or {}}
            end
        end
    end
    return out
end
function A.InKindOrderAct(a)
    local d=A._inKind.debts[tostring(a.arg)]
    local p=d and d.pkgs[1]
    local withdraw=a.act=="inkind_withdraw" and d and d.state=="COLLECTING" and p and p.got==0
    if not p or not p.heard or p.id~=a.offer or (not withdraw and (d.state~="OFFERED" or not ikOn())) or now()>=p.untilT then return false,"That goods offer no longer stands." end
    local ok=ikEvent("inkind_answer",{due=d.due,offer=p.id,answer=withdraw and "withdraw" or (a.act=="inkind" and "accept" or "decline")})
    return ok,ok and "Answer sent; awaiting the issuer's confirmation." or "The answer could not be sent."
end
function A.InKindOutcome(wire)
    local q=kv(wire)
    log("AIC INKIND OUTCOME "..tostring(q.due).." left="..tostring(q.left).." "..tostring(q.why))
end
function A.InKindHistory(wire)
    local head,why=tostring(wire or ""):match("^(.-)|why=(.*)$")
    if not head or not A._inKind.nextHistory then return end
    local q=kv(head);if q.fac then A._inKind.nextHistory[q.fac]=tostring(why).." At game hour "..math.floor((tonumber(q.t) or 0)/3600).."; "..tostring(q.left).." Cr remained owed." end
end

if RegisterEvent then
    -- every handler is guarded: an error here must never escape into the UI (MD keeps the debt and asks again)
    local function on(ev, f)
        RegisterEvent(ev, function(_, param)
            local ok, err = pcall(f, param)
            if not ok then log("REWARD " .. ev .. " handler failed: " .. tostring(err)) end
        end)
    end
    on("AIChat.contract_due", function(p) A.RewardDue(p) end)
    on("AIChat.contract_paid", function(p) A.RewardPaid(p) end)
    on("AIChat.contract_offered", function(p) A.RewardOffered(p) end)
    on("AIChat.contract_released", function(p) A.RewardReleased(p) end)
    on("AIChat.contract_claimed", function(p)   -- accepted: its hold lasts the mission, not the offer
        local h = A._rewardHeld[tostring(kv(p).job)]
        if h then h.acc, h.t, h.tent = true, now(), nil end
    end)
    on("AIChat.contract_aborted", function(p)   -- failed / timed out / abandoned: nothing is owed
        local j = kv(p).job
        if j then A._rewardHeld[tostring(j)] = nil end
    end)
    on("AIChat.poll", function() A.RewardTick();A.InKindTick() end)
    on("AIChat.inkind_begin", A.InKindBegin)
    on("AIChat.inkind_debt", A.InKindDebt)
    on("AIChat.inkind_package", A.InKindPackage)
    on("AIChat.inkind_history", A.InKindHistory)
    on("AIChat.inkind_end", A.InKindEnd)
    on("AIChat.inkind_outcome", A.InKindOutcome)
end
log("aic_reward.lua loaded")
