-- aic_peacepay.lua - SPEC-PLAYER-PEACE-1 slice 2 (GH #45, #75; Claude, Gemini offline 2026-11-25): PEACE ON PAYMENT.
-- #721 carried the commander's peace offer to a council that accepts or refuses it. Here the offer can carry reparations, and a
-- council can answer "peace - if you pay": the war goes on until he pays.
--   1. HIS OFFER: a peace offer that names a sum to pay ("peace, and I will pay 2 million in reparations") keeps that sum. If the
--      council accepts his offer, the terms are his own sum.
--   2. THEIR PRICE: a council answering his offer may also accept ONLY ON PAYMENT of a sum it names (inside 300,000-30,000,000 Cr).
--      Worded as the victor's terms toward him ("he pays you" - #75: the floor model read a bare "reparations" both ways).
--   3. THE PAYMENT IS HIS DECISION, IN CONVERSATION: a council never bills the player (#837c, Ken's decision 7) and decisions are made
--      by talking (Ken 2026-11-10). While the terms stand, telling any of that realm's people he will pay puts the payment on the
--      table; the payment law takes two presses (aic_menu.lua). MD Peace_pay takes the press id once, moves the money only if he
--      has it and only to that realm (Money_log 'war reparations', Pay_credit), and answers here. Only a real payment ends the war:
--      the accepted peace then goes to md Strat_apply like any other (-0.05, out of the killing band, #608).
--   4. TERMS LAPSE after a day unpaid, and he is told; the war goes on. A promise is not a payment.
-- SETTINGS > POLITICAL > DIPLOMACY "Councils may ask you for reparations" ON* / OFF (OFF: councils accept or refuse his offer only;
-- a sum he named himself is still his to pay before the war ends).
-- Its own guarded card. No model call of its own (the council's sitting is the existing one). Gate: tools/playerpeacegate_test.py.
-- ASCII only in every literal (#422).

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][PEACEPAY] " .. tostring(m)) end end

A.PEACEPAY = A.PEACEPAY or {}
if A.PEACEPAY.terms == nil then A.PEACEPAY.terms = true end   -- "Councils may ask you for reparations" ON* / OFF
if A.PEACEPAY.cease == nil then A.PEACEPAY.cease = true end   -- slice 3 "A ceasefire follows peace with you" ON* / OFF
A.PEACEPAY_K = { min = 300000, max = 30000000, hardMax = 50000000, keep = 20, ceaseS = 24 * 3600, barS = 48 * 3600 }

local function now() return (GetCurTime and tonumber(GetCurTime())) or 0 end
local function s(x) return tostring(x == nil and "" or x) end
local function fmt(n) return (A.FormatCredits and A.FormatCredits(n)) or (tostring(math.floor(tonumber(n) or 0)) .. " Cr") end
local function ttl() return tonumber(A.STRAT_OFFER_TTL) or 86400 end
local NOT_REALM = { player = true, xenon = true, khaak = true }
local function fname(id)
    local p = A._strat and A._strat[id]
    if type(p) == "table" and p.name and p.name ~= "" then return tostring(p.name) end
    local ok, n = pcall(function() return A.FactionName and A.FactionName(id) end)
    return (ok and n and n ~= "") and tostring(n) or tostring(id or "?")
end
local function atWar(fac)
    local p = A._strat and A._strat[s(fac)]
    return type(p) == "table" and tonumber(p.relp) ~= nil and tonumber(p.relp) <= ((A.REL and A.REL.WAR) or -0.1)
end
local function has(low, list) for _, w in ipairs(list) do if low:find(w, 1, true) then return true end end return false end

-- ---------------------------------------------------------------- the record (its own guarded card): terms standing, paid
local TOKEN = "aic_peacepay"
A._peacepay = A._peacepay or { terms = {}, paid = {}, cease = {} }
local function save()
    if not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    c.v, c.terms, c.paid, c.cease = 1, A._peacepay.terms, A._peacepay.paid, A._peacepay.cease
    A.StoreCard(TOKEN, c)
end
function A.PeacePayHydrate()
    if A._peacepayHydrated or not A.LoadCard then return end
    A._peacepayHydrated = true
    A.LoadCard(TOKEN, function(card)
        if type(card) == "table" then
            for fac, t in pairs(type(card.terms) == "table" and card.terms or {}) do
                if type(t) == "table" and A._peacepay.terms[fac] == nil then A._peacepay.terms[fac] = t end
            end
            A._peacepay.cease = A._peacepay.cease or {}
            for fac, c in pairs(type(card.cease) == "table" and card.cease or {}) do
                if type(c) == "table" and A._peacepay.cease[fac] == nil then A._peacepay.cease[fac] = c end
            end
            if type(card.paid) == "table" then
                local seen, merged = {}, {}
                for _, p in ipairs(card.paid) do if type(p) == "table" then merged[#merged + 1] = p; seen[s(p.tx)] = true end end
                for _, p in ipairs(A._peacepay.paid or {}) do if not seen[s(p.tx)] then merged[#merged + 1] = p end end
                while #merged > A.PEACEPAY_K.keep do table.remove(merged, 1) end
                A._peacepay.paid = merged
            end
        end
        local n = 0
        for _ in pairs(A._peacepay.terms) do n = n + 1 end
        log("peace terms restored: " .. n .. " standing")
    end)
end

-- ---------------------------------------------------------------- 1. his offer: the sum he names to pay, or nil
local PAY_WORDS = { "pay", "reparation", "compensat", "indemnit", "restitution", "tribute" }
local NOT_PAY = { "you pay", "you will pay", "you'll pay", "you must pay", "pay me", "pay us", "they pay", "they will pay", "you owe" }
-- pure: "peace, and I will pay 2 million in reparations" -> 2000000; a sum asked OF them, two sums, or no pay word -> nil
function A.PeaceOfferAmount(said)
    local low = " " .. s(said):lower():gsub("%s+", " ") .. " "
    if not has(low, PAY_WORDS) or has(low, NOT_PAY) then return nil end
    local amt = A.GiftAmount and A.GiftAmount(said)
    if not amt or amt < A.PEACEPAY_K.min or amt > A.PEACEPAY_K.hardMax then return nil end
    return amt
end

-- ---------------------------------------------------------------- 2. their price: the council's option, its answer, its record
-- the council's legal list (aic_strategy.lua, beside his accept/refuse): peace ONLY ON PAYMENT, worded as the victor's terms
function A.PeaceTermsLegal(out, fac, pp)
    if A.PEACEPAY.terms == false or type(out) ~= "table" or type(pp) ~= "table" then return end
    local K = A.PEACEPAY_K
    out[#out + 1] = { kind = "peace_on_payment", target = "player", lo = K.min, hi = K.max, said = pp.said, via = pp.via,
        text = "accept the Commander's offer of peace ONLY IF HE PAYS YOU reparations first - the war goes on until he pays (it is"
            .. " his choice to pay). Name \"amount\": " .. K.min .. "-" .. K.max .. " Cr"
            .. ((tonumber(pp.amount) and (" (he offered to pay " .. math.floor(pp.amount) .. " Cr)")) or "") }
end
-- the answer chain (aic_strategy.lua, after StratCouncilAnswer): the sum must be named and inside the range - never clamped
function A.PeaceTermsAnswer(d, reply, legal)
    if type(d) ~= "table" or d.kind ~= "peace_on_payment" then return d end
    local x
    for _, c in ipairs(legal or {}) do if c.kind == d.kind and c.target == d.target then x = c end end
    if not x then return nil end
    local amt = A.EconAmountIn and A.EconAmountIn(reply)
    if not amt then
        local q = tostring(reply or ""):match('"amount"%s*:%s*"?([%d%.]+)')
        amt = tonumber(q)
    end
    if not amt or amt < x.lo or amt > x.hi then return nil end   -- the leader names the price, inside the range, or is asked again
    d.amount, d.line = math.floor(amt), x
    return d
end
-- pure: is this council decision terms the commander must pay before the war ends?
function A.PeaceTermsIsMove(d)
    if type(d) ~= "table" or s(d.target) ~= "player" then return false end
    if d.kind == "peace_on_payment" then return true end
    return d.kind == "accept_peace" and (tonumber(d.amount) or 0) > 0
end
-- the council chose terms: recorded, the commander told; nothing moves and the war goes on until he pays
function A.PeaceTermsApply(fac, d, legal, st, tnow)
    fac = s(fac)
    local amt = math.floor(tonumber(d and d.amount) or 0)
    if fac == "" or NOT_REALM[fac] or amt < 1 then return false, "no terms" end
    tnow = tonumber(tnow) or now()
    local own = d.kind == "accept_peace"   -- his own sum, accepted as offered
    A._peacepay.terms[fac] = { amount = amt, t = tnow, own = own or nil, statement = s(d.statement):sub(1, 200) }
    save()
    local name = fname(fac)
    log("AIC PEACEPAY TERMS " .. fac .. ": peace on payment of " .. amt .. " Cr (" .. (own and "his own offer" or "their price") .. ")")
    pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification",
        message = "[Diplomacy] The " .. name .. " leadership will make peace if you pay " .. fmt(amt) .. " in reparations."
            .. " Tell any of their people you will pay - within a day. Until then the war goes on." }) end)
    return true
end
-- pure on the record: the terms standing for this realm, or nil (lapsed terms are not standing)
function A.PeaceTermsFor(fac, tnow)
    local t = A._peacepay.terms[s(fac)]
    if type(t) ~= "table" then return nil end
    if (tonumber(tnow) or now()) - (tonumber(t.t) or 0) > ttl() then return nil end
    return t
end
-- 4. terms nobody paid lapse after a day; he is told (aic_strategy.lua's tick, beside StratPeaceLapse) -> true when they lapsed
function A.PeaceTermsLapse(fac, tnow)
    fac = s(fac)
    local t = A._peacepay.terms[fac]
    if type(t) ~= "table" then return false end
    local stillWar = atWar(fac)
    if (tonumber(tnow) or now()) - (tonumber(t.t) or 0) <= ttl() and stillWar then return false end
    A._peacepay.terms[fac] = nil
    save()
    if not stillWar then log("AIC PEACEPAY terms with " .. fac .. " closed - the two are no longer at war"); return true end
    log("AIC PEACEPAY terms with " .. fac .. " LAPSED unpaid (" .. s(t.amount) .. " Cr)")
    pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification",
        message = "[Diplomacy] You never paid the " .. fname(fac) .. " leadership's price for peace. The war goes on." }) end)
    return true
end
-- the foreign officer's prompt (aic_strategy.lua StratPeacePromptBlock): his leaders' terms, so his words agree with them
function A.PeaceTermsPrompt(fac)
    local t = A.PeaceTermsFor(fac)
    if not t then return "" end
    -- live 867: "answered" left gpt-6-luna unsure that his "your leaders have accepted" was true - it is, and the prompt says so
    return " YOUR LEADERS HAVE ACCEPTED THE COMMANDER'S OFFER OF PEACE - ON PAYMENT of " .. fmt(t.amount) .. " in reparations, and"
        .. " not before. If he says your leaders accepted, or that he will pay, he is telling the truth; the payment is put before him"
        .. " to confirm. Until it is paid the war goes on; never say it is paid or that the war is over."
end

-- ---------------------------------------------------------------- 3. the payment, in conversation (the payment law)
local SAY_PAY = { "pay", "reparation", "your price", "the price", "your terms", "the terms", "accept", "agree", "deal", "settle",
    "the money", "the credits", "transfer", "send it", "here it is", "here's", "here is" }
local NOT_NOW = { "not pay", "won't pay", "wont pay", "will not pay", "never pay", "refuse", "no deal", "too much", "too high",
    "not paying", "can't pay", "cannot pay", "?" }
-- pure on the record (aic_phrase.lua AttemptRead): with terms standing for this realm, a line in which he says he pays them states
-- a recorded fact - a payment, never a persuasion or a lie (live 867: "your leaders have accepted - I will pay" rolled Deceive and
-- failed, and the envoy remembered a lie)
function A.PeaceTermsTrueLine(ctx, text)
    if type(ctx) ~= "table" then return false end
    local fac = s(ctx.real_facid)
    if fac == "" or NOT_REALM[fac] or not A.PeaceTermsFor(fac) then return false end
    local low = " " .. s(text):lower():gsub("%s+", " ") .. " "
    return has(low, SAY_PAY) and not has(low, NOT_NOW)
end
-- after a reply (aic_uix.lua, before GiftNote): with terms standing for this realm, his line to any of its people that says he
-- pays puts the payment on the table -> the pending action, false (said, not offered), or nil
function A.PeaceTermsNote(token, ctx, text)
    if type(ctx) ~= "table" then return nil end
    local fac = s(ctx.real_facid)
    if fac == "" or NOT_REALM[fac] then return nil end
    if A.IsOwnCrew and A.IsOwnCrew(ctx) then return nil end
    local t = A.PeaceTermsFor(fac)
    if not t then return nil end
    local low = " " .. s(text):lower():gsub("%s+", " ") .. " "
    if not has(low, SAY_PAY) or has(low, NOT_NOW) then return nil end
    local tmg = rawget(_G, "X4_Terminal_Menu")
    if not (tmg and tmg.currentContext and s(tmg.currentContext.target) == s(ctx.target)) then return nil end
    if tmg._pendingAction then log("PEACEPAY not put on the table - another proposal is waiting for an answer"); return false end
    if not atWar(fac) then return nil end
    local name = fname(fac)
    local tx = "pp" .. fac .. math.floor(now()) .. math.floor(tonumber(t.amount) or 0)
    tmg._pendingAction = { control = "aic_peace_pay", peacepay = true, credits = math.floor(tonumber(t.amount) or 0), payee = fac,
        payname = name, why = "reparations - the price of peace", by = s(ctx.target), seed = s(ctx.seed or ctx.npc_seed or ""),
        tx = tx, token = s(token) }
    tmg._payArmed = nil
    if A.ChanRecordAfterReply then
        A.ChanRecordAfterReply(ctx.target, "[Reparations: " .. fmt(t.amount) .. " to the " .. name .. " leadership - their price for"
            .. " peace. Confirm below; the war ends only when it is paid.]")
    end
    log("PEACEPAY offered tx=" .. tx .. ": " .. s(t.amount) .. " Cr to " .. fac)
    return tmg._pendingAction
end
-- the inline gate (aic_uix.lua HubPending)
function A.PeaceHubPending(p)
    if type(p) ~= "table" or not p.peacepay then return nil end
    return { kind = "REPARATIONS", tx = p.tx, rows = {
        { label = "To", value = "the " .. s(p.payname) .. " leadership" },
        { label = "Why", value = "their price for peace" },
        { label = "You pay", value = fmt(p.credits) .. ", from your account", tone = "cost" },
        { label = "Received by", value = s(p.payname) .. " (its treasury)" },
        { label = "In return", value = "the war ends when it is paid" } } }
end
-- the second press (aic_menu.lua): the engine is asked; only its answer ends anything
A._peacePayOpen = A._peacePayOpen or {}
function A.PeacePayConfirm(pending, pid)
    if type(pending) ~= "table" or pending.control ~= "aic_peace_pay" then return false end
    local fac = s(pending.payee)
    local t = A.PeaceTermsFor(fac)
    local amt = tonumber(pending.credits)
    if not t or not amt or amt ~= math.floor(amt) or amt ~= math.floor(tonumber(t.amount) or -1) or amt < 1
        or amt > A.PEACEPAY_K.hardMax or NOT_REALM[fac] or not atWar(fac) then
        log("PEACEPAY not sent - the terms with " .. fac .. " no longer stand as offered (" .. s(pending.credits) .. " Cr)")
        return false
    end
    A._peacePayOpen[s(pending.tx)] = { token = pending.token, by = pending.by, fac = fac, amt = amt, name = pending.payname, t = now() }
    if AddUITriggeredEvent then
        pcall(function() AddUITriggeredEvent("ai_influence", "aic_peace_pay", { amt = amt, fac = fac, pid = s(pid), tx = s(pending.tx) }) end)
    end
    log("PEACEPAY confirmed tx=" .. s(pending.tx) .. " pid=" .. s(pid) .. ": " .. amt .. " Cr to " .. fac .. " - asked of the engine")
    return true
end
-- the engine's answer 'fac=|amt=|paid=|tx=': only the full sum, once, for the open payment, ends the war
function A.PeacePayDone(wire)
    local q = {}
    for k, v in tostring(wire or ""):gmatch("(%w+)=([^|]*)") do q[k] = v end
    local o = A._peacePayOpen[s(q.tx)]
    local paid, fac = tonumber(q.paid) or 0, s(q.fac)
    for _, p in ipairs(A._peacepay.paid or {}) do
        if s(p.tx) ~= "" and s(p.tx) == s(q.tx) then log("PEACEPAY receipt for tx=" .. s(q.tx) .. " was already counted - ignored"); return false end
    end
    if not o or s(o.fac) ~= fac then
        log("PEACEPAY receipt tx=" .. s(q.tx) .. " (" .. fac .. ", paid " .. paid .. ") matches no open payment - nothing counted")
        return false
    end
    A._peacePayOpen[s(q.tx)] = nil
    local name = o.name or fname(fac)
    local tmg = rawget(_G, "X4_Terminal_Menu")
    local here = tmg and tmg.currentContext and s(tmg.currentContext.target) == s(o.by)
    local function record(text)
        if not here then return end
        tmg.history = tmg.history or {}
        table.insert(tmg.history, { role = "assistant", err = true, text = text })
        if tmg.active and tmg.display then pcall(tmg.display) end
    end
    if paid < (tonumber(o.amt) or 0) then
        record("[The payment did not go through - nothing moved. The war goes on.]")
        log("PEACEPAY tx=" .. s(q.tx) .. " to " .. fac .. ": the engine moved " .. paid .. " of " .. s(o.amt) .. " - no peace")
        return false
    end
    A._peacepay.terms[fac] = nil
    A._peacepay.paid[#A._peacepay.paid + 1] = { tx = s(q.tx), fac = fac, amt = paid, t = now() }
    while #A._peacepay.paid > A.PEACEPAY_K.keep do table.remove(A._peacepay.paid, 1) end
    save()
    -- the war ends the way every accepted peace does: md Strat_apply re-checks the engine (still a war, the relation not locked)
    pcall(function() AddUITriggeredEvent("ai_influence", "strat_apply", { fac = fac, target = "player", kind = "accept_peace",
        statement = "", amount = 0, payer = "", payee = "", issued = math.floor(now()) }) end)
    if o.token and o.token ~= "" and A.WithCard and A.AddCardFact then
        pcall(A.WithCard, o.token, function(card)
            A.AddCardFact(card, "The Commander paid our leaders " .. fmt(paid) .. " in reparations, and they made peace.", "game_observed", 8, "peace")
        end)
    end
    if A.AddWorldEvent then
        local day = (A.GameDay and A.GameDay()) or 0
        A._worldEvents = A.AddWorldEvent(A._worldEvents or {}, "shift", "player", fac,
            "the commander paid the " .. name .. " leadership " .. fmt(paid) .. " in reparations to end the war", day,
            { vis = "public", af = "player", bf = fac, i = 70, u = "peace", ap = "diplomacy" })
        if A.PersistWorldEvents then pcall(A.PersistWorldEvents) end
    end
    record("[Paid: " .. fmt(paid) .. " in reparations to the " .. name .. " leadership. Their leaders end the war.]")
    log("PEACEPAY tx=" .. s(q.tx) .. " landed: " .. paid .. " Cr to " .. fac .. " - peace sent to the engine")
    return true
end

-- ---------------------------------------------------------------- slice 3: THE CEASEFIRE (probation, breach, the bar)
-- the engine's answer to any accepted peace (aic_strategy.lua's strat_applied listener): peace with the commander starts a day's
-- ceasefire, and he is told what would break it
function A.PeaceCeasefireApplied(q)
    if type(q) ~= "table" or s(q.target) ~= "player" or s(q.kind) ~= "accept_peace" or s(q.bad) ~= "" then return false end
    local old, new = tonumber(q.old), tonumber(q.new)
    local war = (A.REL and A.REL.WAR) or -0.1
    if not old or not new or old > war or new <= war then return false end
    local fac = s(q.fac)
    if fac == "" or NOT_REALM[fac] or A.PEACEPAY.cease == false then return false end
    A._peacepay.cease = A._peacepay.cease or {}
    local t = now()
    A._peacepay.cease[fac] = { t = t, untilT = t + A.PEACEPAY_K.ceaseS }
    save()
    log("AIC PEACEPAY CEASEFIRE " .. fac .. " until " .. math.floor(t + A.PEACEPAY_K.ceaseS))
    pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification",
        message = "[Diplomacy] A ceasefire with the " .. fname(fac) .. " holds for a day. If your forces destroy their ships or"
            .. " stations before it ends, the war resumes." }) end)
    return true
end
-- pure on the record: the ceasefire standing with this realm, or nil (ended, broken or never made)
function A.PeaceCeasefireFor(fac, tnow)
    local c = A._peacepay.cease and A._peacepay.cease[s(fac)]
    if type(c) ~= "table" or c.broken then return nil end
    if (tonumber(tnow) or now()) > (tonumber(c.untilT) or 0) then return nil end
    return c
end
-- the engine saw his forces destroy something of a realm out of war with him ('fac=|name=|sec='): inside a standing ceasefire
-- that breaks it - md Ceasefire_broken sets the war again; every other kill is nobody's business here
function A.PeaceCeasefireKill(wire)
    local q = {}
    for k, v in tostring(wire or ""):gmatch("(%w+)=([^|]*)") do q[k] = v end
    local fac = s(q.fac)
    local c = A.PeaceCeasefireFor(fac)
    if not c or A.PEACEPAY.cease == false then return false end
    local t = now()
    c.broken, c.bar, c.what = t, t + A.PEACEPAY_K.barS, s(q.name):sub(1, 60)
    save()
    pcall(function() AddUITriggeredEvent("ai_influence", "aic_ceasefire_broken", { fac = fac }) end)
    local name = fname(fac)
    log("AIC PEACEPAY CEASEFIRE BROKEN " .. fac .. ": the commander's forces destroyed " .. s(q.name) .. " in " .. s(q.sec))
    pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification",
        message = "[Diplomacy] Your forces destroyed " .. ((s(q.name) ~= "") and s(q.name) or "one of their ships") .. " during the"
            .. " ceasefire. The " .. name .. " leadership calls it broken: the war resumes." }) end)
    if A.AddWorldEvent then
        local day = (A.GameDay and A.GameDay()) or 0
        A._worldEvents = A.AddWorldEvent(A._worldEvents or {}, "shift", "player", fac,
            "the commander's forces broke the ceasefire with the " .. name .. " - the war resumes", day,
            { vis = "public", af = "player", bf = fac, i = 80, u = "war", ap = "diplomacy" })
        if A.PersistWorldEvents then pcall(A.PersistWorldEvents) end
    end
    return true
end
-- the engine's answer from md Ceasefire_broken ('fac=|old=|new=|bad='): logged, nothing more to decide
function A.PeaceCeasefireDone(wire)
    local q = {}
    for k, v in tostring(wire or ""):gmatch("(%w+)=([^|]*)") do q[k] = v end
    log("AIC PEACEPAY CEASEFIRE BROKEN applied " .. s(q.fac) .. ": rel " .. s(q.old) .. " -> " .. s(q.new)
        .. ((s(q.bad) ~= "") and (" (" .. s(q.bad) .. ")") or ""))
    return true
end
-- his new offer of peace (aic_strategy.lua StratPlayerOffersPeace): within two days of breaking a ceasefire they will not hear it
-- -> the refusal in words, or nil
function A.PeaceOfferBarred(fac, tnow)
    local c = A._peacepay.cease and A._peacepay.cease[s(fac)]
    if type(c) ~= "table" or not c.bar or (tonumber(tnow) or now()) > (tonumber(c.bar) or 0) then return nil end
    pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification",
        message = "[Diplomacy] The " .. fname(fac) .. " leadership will not hear of peace from you so soon after you broke the last ceasefire." }) end)
    return "they will not hear of peace so soon after the broken ceasefire"
end
-- their officers know the ceasefire (aic_strategy.lua StratPeacePromptBlock, beside the terms)
function A.PeaceCeasefirePrompt(fac)
    local c = A.PeaceCeasefireFor(fac)
    if not c then return "" end
    local h = math.max(1, math.floor(((tonumber(c.untilT) or 0) - now()) / 3600 + 0.5))
    return " A CEASEFIRE HOLDS BETWEEN YOUR PEOPLE AND THE COMMANDER for about " .. h .. " more hour(s): peace was made, and it is"
        .. " on probation. If his forces destroy any of your ships or stations before it ends, your leaders will call it broken."
end

-- pure on the record (DOSSIER, aic_dossier_boardui.lua): the peace between him and this realm right now -> line, tone, or nil.
-- Terms standing, the ceasefire on probation, or the two days they will not hear him - one line, the most pressing first.
function A.PeaceDossierLine(fac, tnow)
    tnow = tonumber(tnow) or now()
    local function hours(untilT) return math.max(1, math.floor(((tonumber(untilT) or tnow) - tnow) / 3600 + 0.5)) end
    local t = A.PeaceTermsFor(fac, tnow)
    if t then
        return "Their leaders will make peace if you pay " .. fmt(t.amount) .. " in reparations - about " .. hours((tonumber(t.t) or tnow) + ttl())
            .. " h left. Tell any of their people you will pay.", "warn"
    end
    local c = A._peacepay.cease and A._peacepay.cease[s(fac)]
    if type(c) == "table" then
        if c.bar and tnow <= (tonumber(c.bar) or 0) then
            return "You broke the ceasefire: they will not hear of peace from you for about " .. hours(c.bar) .. " h.", "bad"
        end
        if not c.broken and tnow <= (tonumber(c.untilT) or 0) then
            return "Ceasefire: the peace is on probation for about " .. hours(c.untilT) .. " h - if your forces destroy their ships or"
                .. " stations, the war resumes.", "warn"
        end
    end
    return nil
end

if A.GuardStore then A.GuardStore(TOKEN, save, A.PeacePayHydrate) end
if RegisterEvent then
    RegisterEvent("AIChat.peace_paid", function(_, p)
        local ok, e = pcall(A.PeacePayDone, p)
        if not ok then log("peace payment answer failed: " .. tostring(e)) end
    end)
    RegisterEvent("AIChat.ceasefire_kill", function(_, p)
        local ok, e = pcall(A.PeaceCeasefireKill, p)
        if not ok then log("ceasefire witness failed: " .. tostring(e)) end
    end)
    RegisterEvent("AIChat.ceasefire_broken", function(_, p)
        local ok, e = pcall(A.PeaceCeasefireDone, p)
        if not ok then log("ceasefire answer failed: " .. tostring(e)) end
    end)
end
log("aic_peacepay.lua loaded")
