-- aic_patronage.lua - CLAUDE POPULARITY S1: THE GIFT (Ken 2026-11-06, ledger "POPULARITY vs THE CROWN", approved in full; and
-- "GIFTS AND BRIBES IN KIND"). Ken's Bannerlord story: a player paid a village for water and food, again and again, until its
-- people loved him more than their king - and the king summoned him and sent him to the northern front.
--
-- S1 (this file): in conversation with ANOTHER realm's NPC the commander offers credits for its people - "here, have 20 million
-- so your people can buy food". Roleplay is welcome (as plagues are): what the money is FOR is his words; that it MOVES is real.
--   1. OFFER: the line is read as a gift only when it gives money to them and asks nothing back (a deal or a bribe goes to the
--      table). The NPC is told on that turn that it is offered, not yet given; the inline gate shows ON THE TABLE - GIFT.
--   2. THE PAYMENT LAW: the first press arms it, the second pays (aic_menu.lua, as every payment). The money lands ONCE in that
--      realm's treasury (MD Gift_people: Pay_once, Money_log, Pay_credit - as a negotiation sweetener does).
--   3. GRATITUDE: the engine's answer (AIChat.gift_done) - and only that - warms that realm's people (W2 opinion, A.OpinionDeed),
--      the NPC remembers it, the wire carries it as a real deed, and the record under the conversation says what moved.
-- S2 (below): THE PEOPLE AND THE CROWN. A realm's people also hold an opinion of their OWN government, from what it has really done
--   (engine facts in its census picture: wars and their age, losses on each side, sectors lost, shortages). When they think more
--   warmly of the commander than of their own government, its council is told so at its sitting - and its ruler decides what that
--   means: a republic may court him, a throne may fear him. "Something must be done about him" can then include a story spread to
--   tarnish him (W1c). SETTINGS > SOCIAL > WORLD "How rulers read a popular commander" BY THEIR NATURE* / ALWAYS WELCOME / ALWAYS
--   THREATENED.
-- Later slices: S3 summons and demands, S4 conversation and dice.
-- PRICE-1 (below): EVERYONE HAS A PRICE - a bribe's odds come from the offer against the person's price.
-- SETTINGS > SOCIAL > WORLD "Gifts to other realms' people" ON* / OFF and "Largest gift" (50,000,000 Cr*).
-- No model call of its own. Gate: tools/patronagegate_test.py.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][PATRON] " .. tostring(m)) end end

A.PATRON = A.PATRON or {}
if A.PATRON.gifts == nil then A.PATRON.gifts = true end        -- "Gifts to other realms' people" ON* / OFF
if A.PATRON.cap == nil then A.PATRON.cap = 50000000 end        -- "Largest gift" 50,000,000 Cr*
if A.PATRON.crown == nil then A.PATRON.crown = 1 end           -- "How rulers read a popular commander" 1 BY THEIR NATURE* / 2 WELCOME / 3 THREATENED
if A.PATRON.lasting == nil then A.PATRON.lasting = 1 end       -- GIFT-FADE-1 "A gift's goodwill" 1 PART OF IT LASTS* / 0 FADES AWAY
A.PATRON_K = { minGift = 1000, hardMax = 100000000, keep = 40, purposeMax = 60,
    crownBase = 20, crownPeace = 10, crownPerDay = 5, crownWarMax = 15, crownLosing = 10, crownWinning = 5, crownLossMin = 10,
    crownPerSector = 10, crownSectorMax = 20, crownPerShort = 2, crownShortMax = 10, outshine = 20 }

local function now() return (GetCurTime and tonumber(GetCurTime())) or 0 end
local function s(x) return tostring(x == nil and "" or x) end
local function fmt(n) return (A.FormatCredits and A.FormatCredits(n)) or (tostring(math.floor(tonumber(n) or 0)) .. " Cr") end
local NOT_REALM = { player = true, xenon = true, khaak = true }
local function fname(id)
    local p = A._strat and A._strat[id]
    if type(p) == "table" and p.name and p.name ~= "" then return tostring(p.name) end
    local ok, n = pcall(function() return A.FactionName and A.FactionName(id) end)
    return (ok and n and n ~= "") and tostring(n) or tostring(id or "?")
end

-- ---------------------------------------------------------------- the record (its own guarded card): what he gave, to whom
local TOKEN = "aic_patronage"
A._patron = A._patron or { gifts = {} }
local function save()
    if not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    c.v, c.gifts, c.demands, c.dseq = 1, A._patron.gifts, A._patron.demands, A._patron.dseq
    A.StoreCard(TOKEN, c)
end
function A.PatronHydrate()
    if A._patronHydrated or not A.LoadCard then return end
    A._patronHydrated = true
    A.LoadCard(TOKEN, function(card)
        if type(card) == "table" and type(card.gifts) == "table" then
            local seen, merged = {}, {}
            for _, g in ipairs(card.gifts) do if type(g) == "table" then merged[#merged + 1] = g; seen[s(g.tx)] = true end end
            for _, g in ipairs(A._patron.gifts or {}) do if not seen[s(g.tx)] then merged[#merged + 1] = g end end
            while #merged > A.PATRON_K.keep do table.remove(merged, 1) end
            A._patron.gifts = merged
        end
        if type(card) == "table" and type(card.demands) == "table" then
            local seenD, md = {}, {}
            for _, d in ipairs(card.demands) do if type(d) == "table" then md[#md + 1] = d; seenD[s(d.id)] = true end end
            for _, d in ipairs(A._patron.demands or {}) do if not seenD[s(d.id)] then md[#md + 1] = d end end
            A._patron.demands = md
            A._patron.dseq = math.max(tonumber(card.dseq) or 0, tonumber(A._patron.dseq) or 0)
        end
        log("gifts restored: " .. #(A._patron.gifts or {}))
    end)
end

-- ---------------------------------------------------------------- pure: is this line a gift? -> { amt, purpose } or nil
local MULT = { thousand = 1e3, grand = 1e3, k = 1e3, million = 1e6, millions = 1e6, mil = 1e6, mio = 1e6, m = 1e6,
               billion = 1e9, bn = 1e9 }
-- pure: the one sum named in a line ("20 million", "20m", "1.5 million", "20,000,000 credits", "5k"); two sums = nil
function A.GiftAmount(text)
    local low = " " .. s(text):lower():gsub("(%d),(%d)", "%1%2"):gsub("(%d),(%d)", "%1%2") .. " "
    local found
    for num, gap, word in low:gmatch("(%d+%.?%d*)(%s*)(%a*)") do
        local v = tonumber(num)
        local mul = MULT[word]
        if mul and (word ~= "m" and word ~= "k" or gap == "") then v = v * mul
        elseif num:find("%.") then v = nil end
        if v and v >= A.PATRON_K.minGift then
            if found then return nil end
            found = math.floor(v + 0.5)
        end
    end
    return found
end
local GIVE = { "here, have", "here have", "have this", "take this", "take these", "take it", "here's", "here is", "i give", "i'll give",
    "i will give", "i'm giving", "i am giving", "giving you", "give you", "give your", "donate", "donating", "as a gift", "a gift of",
    "gift you", "i'll send", "i will send", "i'm sending", "sending you", "accept this", "please accept", "let me give", "i want to give" }
local FOR = { "people", "food", "water", "supplies", "supply", "medicine", "medical", "relief", "rebuild", "repair", "workers",
    "families", "children", "hungry", "starving", "plague", "sick", "help", "aid", "community", "colony", "needs", "need", "station",
    "crew", "citizens", "population", "refugees", "hospital", "shelter", "housing", "fuel", "power" }
-- a deal, a bribe or a loan is not a gift (the table, the bribe button, the loan desk); a question or a condition offers nothing
local NOT = { "?", " if ", " unless ", " in exchange", " in return", " for your help", " look the other way", " pay you to ",
    " you owe", " loan", " lend", " borrow", " invest", " repay", " bribe", " sweetener", " for your silence", " so that you ",
    " would you", " could you", " how much", " what would",
    -- an ask of the listener in the same line (live 337 probe: "for your people - now tell me where the Xenon fleet is" read as a gift)
    " tell me", " show me", " give me", " get me", " find me", " bring me", " send me", " help me", " for me", " owe me", " i need you",
    " i want you", " you will ", " you must ", " you'll ", " forget you", " forget that", " keep quiet", " keep it quiet", " say nothing",
    " don't tell", " do not tell", " look away", " turn a blind eye", " in turn" }
local function has(low, list) for _, w in ipairs(list) do if low:find(w, 1, true) then return true end end return false end
function A.GiftFromLine(text)
    local raw = s(text)
    local low = " " .. raw:lower():gsub("%s+", " ") .. " "
    local declared = A.DeclaredFor and A.DeclaredFor(raw) == "gift"   -- INTENT-1: GIVE pressed - his button says it is a gift
    if not declared then
        if has(low, NOT) then return nil end
        if not has(low, GIVE) then return nil end
        if not has(low, FOR) then return nil end
    end
    local amt = A.GiftAmount(raw)
    if not amt then return nil end
    -- what it is for: his words after the first "for" / "so" (roleplay: "food", "clean water", "your people's medicine")
    -- live 337: "so your people can buy food" was recorded as "for your people can buy food" - keep the player's own connector
    local conn, rest = raw:match("([Ff]or)%s+(.-)[%.!]*$")
    if not conn then conn, rest = raw:match("([Ss]o)%s+(.-)[%.!]*$") end
    local purpose = rest and (conn:lower() .. " " .. rest) or ""
    purpose = purpose:gsub("%s+", " ")
    if #purpose > A.PATRON_K.purposeMax then purpose = (purpose:sub(1, A.PATRON_K.purposeMax - 3):gsub("%s+%S*$", "")) .. "..." end
    if purpose == "" then purpose = "for their people" end
    return { amt = amt, purpose = purpose }
end

-- THE DISTINCTION (Ken 2026-11-06: "a bribe is not a gift ... we don't want people trying to give things away out of the goodness of
-- their heart getting marked up as a bribe"). ONE test, used by the intent reader (aic_phrase AttemptCues, CLAUDE hook) AND by the
-- gift's own path, so the two can never disagree: a GIFT is money offered for their people with no condition ("if", "in exchange",
-- "look the other way" ...), no ask of the listener and no threat in the same line. Anything tied to something he wants is a
-- bribe or a deal and goes the old way. A giving imperative ("take this", "have this", "accept this") is the gift itself, not an ask.
local GIVING_ASK = { take = true, have = true, accept = true, here = true, heres = true, keep = true, use = true, please = true }
function A.GiftIs(text, cue)
    if not A.GiftFromLine(text) then return false end
    if type(cue) ~= "table" or (A.DeclaredFor and A.DeclaredFor(text) == "gift") then return true end
    if cue.bribe or cue.social or cue.threaten or cue.poach or cue.deceive or cue.loan then return false end
    if cue.persuade then
        local w = tostring(cue.persuade):lower():match('^"(%a+)')
        if not (w and GIVING_ASK[w]) then return false end
    end
    return true
end
-- the intent reader's verdict on the line, or nil when it is not loaded (the gift's own words then decide)
local function readerSaysGift(text)
    if not A.AttemptCues then return nil end
    local ok, c = pcall(A.AttemptCues, text, false, {}, nil)
    if not ok or type(c) ~= "table" then return nil end
    return c.gift == true
end
-- pure: how much a gift warms a realm's people (W2 opinion points): 100k +5, 1M +13, 10M +21, 20M +23, 50M +26, at most 30
function A.GiftWarmth(amt)
    amt = tonumber(amt) or 0
    if amt <= 0 then return 0 end
    if amt < 100000 then return 2 end
    return math.min(30, math.floor(8 * math.log10(amt / 100000) + 5))
end

-- ---------------------------------------------------------------- the turn: what the NPC is told (ClaimSchemaFor hook)
function A.GiftOrderSchema(T)
    if not A.PATRON.gifts or type(T) ~= "table" or type(T.ctx) ~= "table" then return "" end
    if A.WorldOwnCrew and A.WorldOwnCrew(T) then return "" end
    local f = s(T.ctx.real_facid)
    if f == "" or NOT_REALM[f] then return "" end
    local g = A.GiftFromLine(T.text)
    if not g or g.amt > (tonumber(A.PATRON.cap) or 0) or readerSaysGift(T.text) == false then return "" end
    log("GIFT on the table for " .. f .. "'s " .. s(T.ctx.target) .. ": the NPC is told it is offered, not given")
    return " A GIFT OFFERED: the commander is offering your people " .. fmt(g.amt) .. " (" .. g.purpose .. "), asking nothing back."
        .. " Nothing has moved yet: it arrives the moment he confirms it on his side - there is nothing for you to do, no procedure"
        .. " and no terminal. Answer as yourself: thank him, ask why, or turn it down; do not say you have received it, and do not"
        .. " ask him to pay it some other way."
end

-- ---------------------------------------------------------------- the offer (aic_uix, after a foreign NPC's reply: CLAUDE hook)
local function djb(str)
    local h = 5381
    for i = 1, #str do h = (h * 33 + str:byte(i)) % 4294967296 end
    return string.format("gift-%06x", h % 16777216)
end
function A.GiftNote(token, ctx, text)
    if A.DemandContact then pcall(A.DemandContact, ctx) end   -- S3: speaking with its people answers a summons
    if not A.PATRON.gifts or type(ctx) ~= "table" then return nil end
    local fac = s(ctx.real_facid)
    if fac == "" or NOT_REALM[fac] then return nil end
    if A.IsOwnCrew and A.IsOwnCrew(ctx) then return nil end
    local g = A.GiftFromLine(text)
    if not g then return nil end
    if readerSaysGift(text) == false then log("GIFT not offered - the line asks something in return (a deal or a bribe, not a gift)"); return nil end
    local tmg = rawget(_G, "X4_Terminal_Menu")
    if not (tmg and tmg.currentContext and s(tmg.currentContext.target) == s(ctx.target)) then return nil end
    if tmg._pendingAction then log("GIFT not put on the table - another proposal is waiting for an answer"); return nil end
    local name = (s(ctx.faction) ~= "") and s(ctx.faction) or fname(fac)
    local cap = tonumber(A.PATRON.cap) or 0
    if g.amt > cap then
        if A.ChanRecordAfterReply then A.ChanRecordAfterReply(ctx.target, "[More than one gift can carry - " .. fmt(cap) .. " at most. Nothing was offered.]") end
        log("GIFT refused before the table: " .. g.amt .. " is over the largest gift " .. cap)
        return false
    end
    local tx = djb(s(token) .. "|" .. g.amt .. "|" .. g.purpose .. "|" .. math.floor(now()))
    tmg._pendingAction = { control = "aic_gift", gift = true, credits = g.amt, why = g.purpose, payee = fac, payname = name,
        by = s(ctx.target), seed = s(ctx.seed or ctx.npc_seed or ""), tx = tx, token = s(token) }
    tmg._payArmed = nil
    if A.ChanRecordAfterReply then
        A.ChanRecordAfterReply(ctx.target, "[Gift offered: " .. fmt(g.amt) .. " to the people of " .. name .. " - " .. g.purpose
            .. ". Confirm below; nothing moves until you do.]")
    end
    log("GIFT offered tx=" .. tx .. ": " .. g.amt .. " Cr to the people of " .. name .. " (" .. fac .. ") " .. g.purpose)
    return tmg._pendingAction
end

-- live 337: "Please accept 200k for the families on your station" -> Lani Ygon's reply ALSO proposed a payment ("aid to station
-- families", 200,000 Cr) through the model's transfer lane, which replaced the gift on the table: a payment, not a gift. The model
-- lane asks here first (aic_uix ProposeTransfer, CLAUDE hook) - a gift already on the table for this person, or the commander's own
-- line being a gift of this very sum, is never also their request.
function A.GiftClaimsTurn(ctx, amt)
    local tmg = rawget(_G, "X4_Terminal_Menu")
    local p = tmg and tmg._pendingAction
    if type(p) == "table" and p.control == "aic_gift" and s(p.by) == s(ctx and ctx.target) then return true end
    local t = A._toneRead and A._toneRead.text
    if t and A.PATRON.gifts then
        local g = A.GiftFromLine(t)
        if g and readerSaysGift(t) ~= false and math.abs(g.amt - (tonumber(amt) or -1)) < 1 then return true end
    end
    return false
end

-- the inline gate (aic_uix HubPending: CLAUDE hook)
function A.GiftHubPending(p)
    if type(p) ~= "table" or not p.gift then return nil end
    return { kind = "GIFT", tx = p.tx, rows = {
        { label = "To", value = "the people of " .. s(p.payname) },
        { label = "Why", value = s(p.why) },
        { label = "You give", value = fmt(p.credits) .. ", from your account", tone = "cost" },
        { label = "Received by", value = s(p.payname) .. " (its treasury)" },
        { label = "In return", value = "nothing asked" } } }
end

-- the second press (aic_menu, the payment law): the engine is asked; only its answer moves anything here
A._giftOpen = A._giftOpen or {}
function A.GiftConfirm(pending, pid)
    if type(pending) ~= "table" or pending.control ~= "aic_gift" then return false end
    if not A.PATRON.gifts then log("GIFT not sent - gifts are switched off"); return false end
    -- Codex ACK amendment: the late recheck at the press - the current cap governs execution, never only the offer; a sum that is
    -- not a whole number of credits inside 1..cap, or a realm that cannot receive it, is refused (never rounded)
    local amt, cap = tonumber(pending.credits), math.min(tonumber(A.PATRON.cap) or 0, A.PATRON_K.hardMax)
    if not amt or amt ~= math.floor(amt) or amt < A.PATRON_K.minGift or amt > cap or NOT_REALM[s(pending.payee)] or s(pending.payee) == "" then
        log("GIFT not sent - " .. s(pending.credits) .. " Cr to " .. s(pending.payee) .. " is outside what can be given now (cap " .. cap .. ")")
        return false
    end
    A._giftOpen[s(pending.tx)] = { token = pending.token, by = pending.by, fac = pending.payee, amt = pending.credits,
        why = pending.why, name = pending.payname, t = now() }
    if AddUITriggeredEvent then
        pcall(function() AddUITriggeredEvent("ai_influence", "aic_gift", { amt = amt, cap = cap, fac = pending.payee, pid = s(pid),
            tx = s(pending.tx) }) end)
    end
    log("GIFT confirmed tx=" .. s(pending.tx) .. " pid=" .. s(pid) .. ": " .. s(pending.credits) .. " Cr to " .. s(pending.payee) .. " - asked of the engine")
    return true
end

-- the engine's answer: 'fac=|amt=|paid=|tx=|why='
function A.GiftDone(wire)
    local q = {}
    for k, v in tostring(wire or ""):gmatch("(%w+)=([^|]*)") do q[k] = v end
    local o = A._giftOpen[s(q.tx)]
    local paid = tonumber(q.paid) or 0
    local fac = s(q.fac)
    -- Codex ACK amendment: a receipt counts only for the offer it belongs to - the same tx, the same payee, never more than was
    -- offered, never twice (a replayed or duplicate receipt warms nobody and writes no memory or news)
    for _, g in ipairs(A._patron.gifts or {}) do
        if s(g.tx) ~= "" and s(g.tx) == s(q.tx) then log("GIFT receipt for tx=" .. s(q.tx) .. " was already counted - ignored"); return false end
    end
    if not o or s(o.fac) ~= fac or paid > (tonumber(o.amt) or 0) then
        log("GIFT receipt tx=" .. s(q.tx) .. " (" .. fac .. ", paid " .. paid .. ") matches no open offer - nothing counted")
        return false
    end
    A._giftOpen[s(q.tx)] = nil   -- this receipt settles that offer, once (a stray receipt never closes the real one)
    local partial = paid > 0 and paid < (tonumber(o.amt) or 0)
    local name = (o and o.name) or fname(fac)
    local purpose = (o and o.why) or ((s(q.why) ~= "") and q.why) or "for their people"
    local tmg = rawget(_G, "X4_Terminal_Menu")
    local here = o and tmg and tmg.currentContext and s(tmg.currentContext.target) == s(o.by)
    local function record(text)
        if not here then return end
        tmg.history = tmg.history or {}
        table.insert(tmg.history, { role = "assistant", err = true, text = text })
        if tmg.active and tmg.display then pcall(tmg.display) end
    end
    if paid <= 0 then
        record("[The gift did not go through - nothing moved.]")
        log("GIFT tx=" .. s(q.tx) .. " to " .. fac .. ": the engine moved nothing (asked " .. s(q.amt) .. ")")
        return false
    end
    local warm = A.GiftWarmth(paid)
    local kept = 0   -- GIFT-FADE-1: the share of this gift's warmth that lasts (aic_rumours.lua OpinionGift)
    if A.OpinionGift then
        local okG, _, add = pcall(A.OpinionGift, fac, "player", warm, "a gift of " .. fmt(paid) .. " " .. purpose)
        if okG then kept = tonumber(add) or 0 end
    elseif A.OpinionDeed then pcall(A.OpinionDeed, fac, "player", warm, "a gift of " .. fmt(paid) .. " " .. purpose) end
    if A.AddWorldEvent then
        local day = (A.GameDay and A.GameDay()) or 0
        A._worldEvents = A.AddWorldEvent(A._worldEvents or {}, "shift", "player", fac,
            "the commander gave the people of " .. name .. " " .. fmt(paid) .. " " .. purpose, day,
            { vis = "public", af = "player", bf = fac, i = math.min(90, 30 + warm * 2), u = "gift", ap = "social" })
        if A.PersistWorldEvents then pcall(A.PersistWorldEvents) end
    end
    if o and s(o.token) ~= "" and A.WithCard and A.AddCardFact then
        pcall(A.WithCard, o.token, function(card)
            A.AddCardFact(card, "The commander gave our people " .. fmt(paid) .. " " .. purpose .. ".", "game_observed", 8, "gift")
        end)
    end
    A._patron.gifts[#A._patron.gifts + 1] = { tx = s(q.tx), fac = fac, amt = paid, why = purpose, t = now(), by = o and o.by, tok = o and o.token,
        w = warm, k = kept }   -- GIFT-FADE-1: its warmth when given and the part of it that lasts (the PEOPLE board shows the fade)
    if A.DemandBreach then pcall(A.DemandBreach, fac, "gifts", "he gave their people " .. fmt(paid) .. " after the demand") end
    while #A._patron.gifts > A.PATRON_K.keep do table.remove(A._patron.gifts, 1) end
    save()
    record(partial and ("[Given: " .. fmt(paid) .. " of the " .. fmt(o.amt) .. " offered, to the people of " .. name .. ".]")
        or ("[Given: " .. fmt(paid) .. " to the people of " .. name .. ".]"))
    log("GIFT tx=" .. s(q.tx) .. " landed: " .. paid .. " Cr to " .. fac .. " - its people warm to the commander by " .. warm
        .. ((kept > 0) and (", " .. string.format("%.1f", kept) .. " of it lasting") or ""))
    return true
end

-- ---------------------------------------------------------------- GIFT-FADE-1 (Ken 2026-11-14, DEC-196): show the fade
-- pure: what one gift is worth to its realm's people now -> { given, now, lasting, left } (left = seconds until the fading part is
-- gone, 0 once it has). A gift recorded before GIFT-FADE-1 has no w/k: its warmth comes from its sum and none of it lasts.
function A.GiftFade(g, t)
    if type(g) ~= "table" then return nil end
    t = tonumber(t) or now()
    local w = tonumber(g.w) or A.GiftWarmth(tonumber(g.amt) or 0)
    local k = math.max(0, math.min(w, tonumber(g.k) or 0))
    local on = tonumber(A.PATRON.lasting) ~= 0
    local fading = w - k
    local dt = math.max(0, t - (tonumber(g.t) or t))
    local half = (A.OPINION_K and A.OPINION_K.half) or 86400
    local cur = (A.OpinionDecay and A.OpinionDecay(fading, dt)) or 0
    local left = 0
    if cur >= 1 and fading > 1 then left = math.max(0, half * (math.log(fading) / math.log(2)) - dt) end
    local lasting = on and k or 0
    return { given = w, now = cur + lasting, lasting = lasting, left = left }
end
local function inAbout(sec)
    local h = (tonumber(sec) or 0) / 3600
    if h < 1.5 then return "within the hour" end
    if h < 36 then return "in about " .. math.floor(h + 0.5) .. " hours" end
    local d = math.floor(h / 24 + 0.5)
    return "in about " .. d .. ((d == 1) and " day" or " days")
end
local function plus(v) return string.format("%+d", math.floor((tonumber(v) or 0) + 0.5)) end
-- the line under a gift on the PEOPLE board: "+8 when given, +5 now, settles at +2 in about 2 days"
function A.GiftFadeText(g, t)
    local f = A.GiftFade(g, t)
    if not f then return "" end
    local head = plus(f.given) .. " when given"
    if f.left > 0 then
        return head .. ", " .. plus(f.now) .. " now, " .. ((f.lasting >= 0.5) and ("settles at " .. plus(f.lasting) .. " ") or "gone ") .. inAbout(f.left)
    end
    if f.lasting >= 0.5 then return head .. ", " .. plus(f.lasting) .. " lasting" end
    return head .. ", faded"
end

-- what the commander has given a realm's people since `since` (S2/S3 read it): total, count
function A.GiftsTo(fac, since)
    local tot, n = 0, 0
    for _, g in ipairs(A._patron.gifts or {}) do
        if g.fac == fac and (tonumber(g.t) or 0) >= (tonumber(since) or 0) then tot = tot + (tonumber(g.amt) or 0); n = n + 1 end
    end
    return tot, n
end

-- ---------------------------------------------------------------- S2: the people and the crown
-- pure: what a realm's people think of their OWN government, from engine facts in its census picture -> value, reasons
function A.CrownStanding(pic)
    if type(pic) ~= "table" then return nil end
    local K, v, why = A.PATRON_K, A.PATRON_K.crownBase, {}
    local fname0 = function(id) return fname(id) end
    local wars = type(pic.wars) == "table" and pic.wars or {}
    if #wars == 0 then v = v + K.crownPeace; why[#why + 1] = "the realm is at peace" end
    local secLost = 0
    for _, w in ipairs(wars) do
        local h = tonumber(w.hours) or 0
        if h >= 24 then
            local d = math.floor(h / 24)
            v = v - math.min(K.crownWarMax, d * K.crownPerDay)
            why[#why + 1] = "the war with " .. fname0(w.enemy) .. " has dragged on " .. d .. ((d == 1) and " day" or " days")
        end
        local ml, tl = tonumber(w.myLoss), tonumber(w.theirLoss)
        if ml and tl then
            if ml >= K.crownLossMin and ml > tl * 1.5 then v = v - K.crownLosing; why[#why + 1] = "it is losing the war with " .. fname0(w.enemy)
            elseif tl >= K.crownLossMin and tl > ml * 1.5 then v = v + K.crownWinning; why[#why + 1] = "it is winning against " .. fname0(w.enemy) end
        end
        if tonumber(w.sec0) and tonumber(pic.sec) and tonumber(pic.sec) < tonumber(w.sec0) then secLost = math.max(secLost, w.sec0 - pic.sec) end
    end
    if secLost > 0 then
        v = v - math.min(K.crownSectorMax, secLost * K.crownPerSector)
        why[#why + 1] = secLost .. ((secLost == 1) and " sector" or " sectors") .. " lost"
    end
    local short = tonumber(pic.short) or 0
    if short > 0 then v = v - math.min(K.crownShortMax, short * K.crownPerShort); why[#why + 1] = "its stations are short of what they need" end
    return math.max(-100, math.min(100, v)), why
end
-- the commander's standing with a realm's people (W2 opinion, faded to now) - 0 when nobody there has an opinion of him
function A.CommanderStanding(fac, t)
    local r = A._opinion and A._opinion.m and A._opinion.m[fac] and A._opinion.m[fac].player
    if type(r) ~= "table" then return 0 end
    t = tonumber(t) or now()
    if A.OpinionNow then return A.OpinionNow(r, t) end   -- GIFT-FADE-1: the faded part plus the lasting part of gifts
    return A.OpinionDecay and A.OpinionDecay(r.v, t - (tonumber(r.t) or t)) or (tonumber(r.v) or 0)
end
-- does the commander outshine this realm's government in its own people's eyes? -> cmdr, crown, reasons (or nil)
function A.CrownOutshone(fac, t)
    local pic = A._strat and A._strat[fac]
    if type(pic) ~= "table" or NOT_REALM[fac] then return nil end
    local cmdr = A.CommanderStanding(fac, t)
    local crown, why = A.CrownStanding(pic)
    if not crown or cmdr < A.PATRON_K.outshine or cmdr <= crown then return nil end
    return cmdr, crown, why
end
local CROWN_STEER = {
    [2] = " Your realm does not fear a foreigner's good name: his standing with your people is no threat to you.",
    [3] = " A foreigner your people think better of than of their own government is a danger to your rule.",
}
-- the council line (aic_claims ClaimsCouncilBlock appends it): only when he outshines the crown
function A.CrownCouncilLines(fac, t)
    local cmdr, crown, why = A.CrownOutshone(fac, t)
    if not cmdr then return nil end
    local tot, n = A.GiftsTo(fac, (tonumber(t) or now()) - 7 * 86400)
    local gifts = (n > 0) and (" He has given your people " .. fmt(tot) .. " in " .. n .. ((n == 1) and " gift" or " gifts") .. " this week, not through you.") or ""
    local mode = tonumber(A.PATRON.crown) or 1
    log("CROWN " .. fname(fac) .. ": its people think more warmly of the commander (" .. math.floor(cmdr) .. ") than of their own government (" .. crown .. ")")
    return "\nTHE PEOPLE AND THE CROWN: your people now speak more warmly of the commander (" .. string.format("%+d", math.floor(cmdr))
        .. ") than of your own government (" .. string.format("%+d", crown) .. ((#why > 0) and (": " .. table.concat(why, "; ")) or "") .. ")."
        .. gifts .. (CROWN_STEER[mode] or " Whether that is a danger to you, an opportunity, or nothing at all is yours to judge.")
end

-- ================================================================ S3: DEMANDS AND THE SUMMONS (Ken 2026-11-06: "a ruler should be able
-- to make demands of you, even when you're not under their protection ... this is what threats are ... this is how you get things
-- that you want"). A council with grounds may demand something of the commander - only what the game can check:
--   demand_stop_gifts    stop courting its people with gifts      (kept while no gift of his reaches them before the deadline)
--   demand_stop_stories  stop his officers' stories about it      (kept while no new story of his about them starts)
--   summon_commander     come and answer in person                (kept when he speaks with one of its people before the deadline)
-- Offered only with grounds (his gifts to its people this week; lies about it traced to his officers; its people thinking better of
-- him than of their own government), one at a time, a day's rest after each. Delivered as a transmission; its people know of it
-- (ClaimSchemaFor); his DOSSIER shows it; its council reads what he did, and a defiance presses it to sit. What follows a defiance is
-- that council's call: another demand, a story spread about him, its words.
-- SETTINGS > POLITICAL > DIPLOMACY "Rulers make demands of you" ON* / OFF and "Time to meet a demand" 1 DAY* / 12 H / 2 DAYS.
if A.PATRON.demands == nil then A.PATRON.demands = true end
if A.PATRON.demandH == nil then A.PATRON.demandH = 24 end
A.PATRON_K.demandKeep, A.PATRON_K.demandCoolS, A.PATRON_K.demandPress, A.PATRON_K.demandShowS = 20, 86400, 40, 3 * 86400
A._patron.demands = A._patron.demands or {}
A._patron.dseq = A._patron.dseq or 0
local DEMAND = {
    demand_stop_gifts = { what = "stop courting our people with gifts", you = "stop courting their people with gifts", key = "gifts" },
    demand_stop_stories = { what = "stop your officers spreading stories about us", you = "stop your officers spreading stories about them", key = "stories" },
    summon_commander = { what = "come and answer to us in person", you = "come and answer to them in person", key = "answer" },
}
A.DEMAND_KINDS = DEMAND
function A.DemandIsMove(kind) return DEMAND[tostring(kind or "")] ~= nil end
local function dlist() A._patron.demands = A._patron.demands or {}; return A._patron.demands end
local function openDemand(fac)
    local L = dlist()
    for i = #L, 1, -1 do if L[i].fac == fac and L[i].state == "OPEN" then return L[i] end end
    return nil
end
local function lastClosed(fac)
    local L = dlist()
    for i = #L, 1, -1 do if L[i].fac == fac and L[i].state ~= "OPEN" then return tonumber(L[i].at) or tonumber(L[i].t) end end
    return nil
end
-- the council's legal list (via RumourLegal, the CLAUDE W1c hook in aic_strategy): a demand only with its grounds
function A.DemandLegal(out, fac, pic, st, tnow)
    if type(out) ~= "table" or not A.PATRON.demands or NOT_REALM[fac] then return 0 end
    local t = tonumber(tnow) or now()
    if openDemand(fac) then return 0 end
    local lc = lastClosed(fac)
    if lc and t - lc < A.PATRON_K.demandCoolS then return 0 end
    local tot, ng = A.GiftsTo(fac, t - 7 * 86400)
    local caught = (A._claims and A._claims.caught and tonumber(A._claims.caught[fac])) or 0
    local outshone = A.CrownOutshone and A.CrownOutshone(fac, t)
    local H = tonumber(A.PATRON.demandH) or 24
    local n = 0
    local function add(kind, why)
        out[#out + 1] = { kind = kind, target = "player", note = "YOUR GROUNDS: " .. why,
            text = "demand that the commander " .. DEMAND[kind].you:gsub(" them", " you"):gsub(" their ", " your ")
                .. " - he has " .. H .. " hours; whether he does is recorded, and what you do about it is yours" }
        n = n + 1
    end
    if ng > 0 then add("demand_stop_gifts", "he gave your people " .. fmt(tot) .. " in " .. ng .. ((ng == 1) and " gift" or " gifts") .. " this week, not through you") end
    if caught > 0 then add("demand_stop_stories", "your people traced lies about your realm to his officers") end
    if ng > 0 or caught > 0 or outshone then
        add("summon_commander", outshone and "your people now think better of him than of your own government"
            or ((ng > 0) and "his gifts to your people, not through you" or "lies about you traced to his officers"))
    end
    return n
end
-- the council chose one (via RumourCouncilApply): recorded, and the commander is told in a transmission
function A.DemandApply(fac, d, legal)
    if type(d) ~= "table" or not A.DemandIsMove(d.kind) then return nil end
    if not A.PATRON.demands then log("DEMAND by " .. s(fac) .. " not sent - rulers' demands are switched off"); return nil end
    local x
    for _, y in ipairs(legal or {}) do if type(y) == "table" and y.kind == d.kind and y.target == "player" then x = y end end
    if not x then log("DEMAND " .. s(d.kind) .. " by " .. s(fac) .. " was not on its list - nothing sent"); return nil end
    if openDemand(fac) then log("DEMAND by " .. s(fac) .. " not sent - one is already open"); return nil end
    local t, H = now(), tonumber(A.PATRON.demandH) or 24
    A._patron.dseq = (tonumber(A._patron.dseq) or 0) + 1
    local said = s(d.statement):gsub("[%c]", " "):sub(1, 300)
    local dm = { id = "D-" .. A._patron.dseq, fac = fac, kind = d.kind, t = t, due = t + H * 3600, state = "OPEN", said = said,
        why = s(x.note):gsub("^YOUR GROUNDS: ", "") }
    local L = dlist()
    L[#L + 1] = dm
    while #L > A.PATRON_K.demandKeep do table.remove(L, 1) end
    save()
    local body = ((said ~= "") and ("\"" .. said .. "\" ") or "") .. "The council of " .. fname(fac) .. " demands that you "
        .. DEMAND[d.kind].you .. " - within " .. H .. " hours."
    local prio = (d.kind == "summon_commander") and "high" or "normal"
    if A.Voice and A.VoiceRealmSpeaker then   -- CLAUDE VOICE-ALL V4: the council's demand, delivered by its representative in their own words
        local sp = A.VoiceRealmSpeaker(fac, fname(fac))
        local facts = { "Your council of " .. fname(fac) .. " demands that the commander " .. DEMAND[d.kind].you .. ".", "The commander has " .. H .. " hours." }
        if said ~= "" then facts[#facts + 1] = "Your council's own words: \"" .. said .. "\"" end
        if s(dm.why) ~= "" then facts[#facts + 1] = "Why: " .. s(dm.why) end
        A.Voice({ family = "demand", speaker = sp, facts = facts, brief = "Your council has made a demand of the commander, with a deadline, and you are delivering it.",
            plain = { title = "DEMAND - " .. fname(fac), body = body, sender = fname(fac) }, record = "demand: " .. DEMAND[d.kind].you .. " within " .. H .. " hours",
            sender = sp.name .. ", " .. fname(fac), priority = prio, cmdid = "demand_" .. dm.id, key = "demand|" .. dm.id })
    elseif AddUITriggeredEvent then
        pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = "DEMAND - " .. fname(fac), sender = fname(fac),
            priority = prio, cmdid = "demand_" .. dm.id, body = body }) end)
    end
    log("DEMAND " .. dm.id .. " " .. fname(fac) .. " -> the commander: " .. DEMAND[d.kind].you .. " within " .. H .. " h (" .. dm.why .. ")")
    return dm
end
local function press(fac, why)
    if not A.StratEngage then return false end
    local ok, adm = pcall(A.StratEngage, fac, A.PATRON_K.demandPress, why)
    return ok and adm == true
end
-- he did the thing he was told to stop (GiftDone: "gifts"; RumourAgreed: "stories") - defied at once
function A.DemandBreach(fac, key, how)
    local dm = openDemand(fac)
    if not dm or DEMAND[dm.kind].key ~= key then return nil end
    dm.state, dm.at, dm.how = "DEFIED", now(), s(how)
    save()
    local taken = press(fac, "the commander defied your demand that he " .. DEMAND[dm.kind].you .. ": " .. s(how))
    log("DEMAND " .. dm.id .. " DEFIED: " .. s(how) .. (taken and " - presses its council" or " - its council did not take the pressure"))
    return dm
end
-- he spoke with one of its people (GiftNote's call after a foreign reply): a summons is answered
function A.DemandContact(ctx)
    if type(ctx) ~= "table" then return nil end
    local dm = openDemand(s(ctx.real_facid))
    if not dm or dm.kind ~= "summon_commander" then return nil end
    dm.state, dm.at, dm.how = "MET", now(), "he came and answered to " .. s(ctx.target)
    save()
    log("DEMAND " .. dm.id .. " MET: " .. dm.how)
    return dm
end
-- the roster pass: a deadline passes - nothing breached is kept; a summons not answered is defied
function A.DemandsTick(t)
    t = tonumber(t) or now()
    local n = 0
    for _, dm in ipairs(dlist()) do
        if dm.state == "OPEN" and t >= (tonumber(dm.due) or 0) then
            if dm.kind == "summon_commander" then
                dm.state, dm.at, dm.how = "DEFIED", t, "he never came to answer"
                press(dm.fac, "the commander ignored your summons")
            else
                dm.state, dm.at, dm.how = "MET", t, "he kept to it until the time you gave ran out"
            end
            n = n + 1
            log("DEMAND " .. dm.id .. " " .. dm.state .. " at the deadline: " .. dm.how)
        end
    end
    if n > 0 then save() end
    return n
end
local function agoWords(secs)
    local h = math.floor((tonumber(secs) or 0) / 3600)
    return (h < 1) and "within the hour" or (h .. " h ago")
end
-- its council reads its demands and what he did (aic_claims ClaimsCouncilBlock appends it)
function A.DemandCouncilLines(fac, t)
    t = tonumber(t) or now()
    local L = {}
    for _, dm in ipairs(dlist()) do
        if dm.fac == fac and (dm.state == "OPEN" or t - (tonumber(dm.at) or t) <= A.PATRON_K.demandShowS) then
            local st = (dm.state == "OPEN") and ("he still has " .. math.max(0, math.floor(((tonumber(dm.due) or t) - t) / 3600)) .. " h")
                or ((dm.state == "MET") and ("he complied - " .. s(dm.how)) or ("he DEFIED it - " .. s(dm.how)))
            L[#L + 1] = "- " .. agoWords(t - (tonumber(dm.t) or t)) .. " you demanded that he " .. DEMAND[dm.kind].what:gsub(" us", " you"):gsub(" our ", " your ")
                .. ": " .. st
        end
    end
    if #L == 0 then return nil end
    return "\nYOUR DEMANDS OF THE COMMANDER (what he did is fact; what you do about it is yours):\n" .. table.concat(L, "\n")
end
-- what its people know in conversation (aic_claims ClaimSchemaFor prefixes it) - only with an open or recent demand
function A.DemandContextFor(T)
    if type(T) ~= "table" or type(T.ctx) ~= "table" then return "" end
    local fac = s(T.ctx.real_facid)
    if fac == "" or NOT_REALM[fac] then return "" end
    local t = now()
    for i = #dlist(), 1, -1 do
        local dm = dlist()[i]
        if dm.fac == fac and (dm.state == "OPEN" or t - (tonumber(dm.at) or t) <= A.PATRON_K.demandShowS) then
            local st = (dm.state == "OPEN") and "he has not answered it yet" or ((dm.state == "MET") and "he complied" or "he defied it")
            return " YOUR REALM'S DEMAND: your council demanded that the commander " .. DEMAND[dm.kind].you:gsub(" them", " you"):gsub(" their ", " your ")
                .. "; " .. st .. ". You know of it; speak of it as yourself if it matters."
        end
    end
    return ""
end
-- his DOSSIER: what this realm demands of him, in words (and what came of it)
function A.DemandDossierLine(fac, t)
    t = tonumber(t) or now()
    for i = #dlist(), 1, -1 do
        local dm = dlist()[i]
        if dm.fac == fac and (dm.state == "OPEN" or t - (tonumber(dm.at) or t) <= A.PATRON_K.demandShowS) then
            if dm.state == "OPEN" then
                return "They demand that you " .. DEMAND[dm.kind].you .. " - " .. math.max(0, math.floor(((tonumber(dm.due) or t) - t) / 3600)) .. " h left.", "warn"
            elseif dm.state == "MET" then
                return "You met their demand that you " .. DEMAND[dm.kind].you .. ".", "good"
            end
            return "You defied their demand that you " .. DEMAND[dm.kind].you .. ".", "bad"
        end
    end
    return nil
end

-- ================================================================ A GIFT FOLLOWED BY AN ASK IS A BRIBE (Ken 2026-11-06, overruling my
-- recommendation: "take a step back and look at that conversation as a whole ... This is not a gift, then a question. This is a bribe
-- ... they would hand it back to you because they understand that the thing they were just given is part of what you just asked for")
-- After a gift lands with a realm's people, an ask of that realm's people for something of VALUE (a favour, looking away, its
-- secrets, its credit) within giftAskS is read as tied to the gift: the intent reader rolls it as a bribe, the gift as the price
-- (aic_phrase AttemptCues, the CLAUDE line). The roll decides (aic_uix, the CLAUDE outcome line): taken - the gift stays and they
-- remember what it bought; refused - they hand it back (MD Gift_refund moves it back once, the treasury credit is reversed), the
-- warmth it bought turns cold, and they remember he tried to buy them. An ask for nothing ("how are your people holding up?") is not
-- an ask of value and changes nothing. SETTINGS > SOCIAL > WORLD "A gift followed by an ask" READ AS A BRIBE* / ALWAYS A GIFT.
if A.PATRON.giftAsk == nil then A.PATRON.giftAsk = 1 end
A.PATRON_K.giftAskS = 1800
local function lastGiftTo(fac, since)
    for i = #(A._patron.gifts or {}), 1, -1 do
        local g = A._patron.gifts[i]
        if g.fac == fac and (tonumber(g.t) or 0) >= since and not g.bribed then return g end
    end
    return nil
end
-- pure: does a line ask the listener for something of VALUE? (the intent reader misses plain information asks - live 337 probe:
-- "now tell me where the Xenon fleet is" read nothing at all)
local ASK_VALUE = { "tell me where", "tell me what your", "tell me who", "tell me how many", "tell me your", "show me", "give me",
    "send me", "where is your", "where are your", "your fleet", "your ships", "your plans", "your secrets", "your codes", "your patrols",
    "your defences", "your defenses", "look the other way", "look away", "turn a blind eye", "let my ships", "let us pass",
    "forget you saw", "keep quiet", "keep it quiet", "intel", "information on", "information about", "a favour", "a favor",
    "do me a", "i need you to", "i want you to" }
function A.AskOfValue(text)
    local low = " " .. s(text):lower():gsub("%s+", " ") .. " "
    for _, w in ipairs(ASK_VALUE) do if low:find(w, 1, true) then return w end end
    return nil
end
-- pure-ish: this line asks the realm he just gave to for something of value -> the gift record (or nil)
function A.GiftAskIsBribe(text, cue)
    if tonumber(A.PATRON.giftAsk) ~= 1 or type(cue) ~= "table" then return nil end
    local tmg = rawget(_G, "X4_Terminal_Menu")
    local fac = tmg and tmg.currentContext and s(tmg.currentContext.real_facid) or ""
    if fac == "" or NOT_REALM[fac] then return nil end
    local valued = cue.social or cue.loan or (type(cue.persuade) == "string" and cue.persuade:find("secret", 1, true)) or A.AskOfValue(text)
    if not valued then return nil end
    local g = lastGiftTo(fac, now() - A.PATRON_K.giftAskS)
    if not g then return nil end
    A._giftBribeTurn = { text = s(text), tx = g.tx, fac = fac, amt = g.amt }
    return g
end
-- the roll's answer (aic_uix, the CLAUDE outcome line) - only for the very line the gift was tied to
function A.GiftBribeOutcome(ctx, intent, tier, held, text, card)
    local gb = A._giftBribeTurn
    if intent ~= "bribe" or held or type(gb) ~= "table" or gb.text ~= s(text) then return nil end
    A._giftBribeTurn = nil
    local g
    for _, x in ipairs(A._patron.gifts or {}) do if s(x.tx) == s(gb.tx) then g = x end end
    if not g or g.bribed then return nil end
    local failed = (tier == "FAIL" or tier == "CATASTROPHIC")
    g.bribed = failed and "refused" or "taken"
    save()
    if failed then
        if AddUITriggeredEvent then
            pcall(function() AddUITriggeredEvent("ai_influence", "aic_gift_refund", { fac = g.fac, amt = g.amt, tx = s(g.tx) }) end)
        end
        log("GIFT " .. s(g.tx) .. " was a bribe and was REFUSED (" .. s(tier) .. ") - they hand it back")
    else
        local fact = "The commander's gift of " .. fmt(g.amt) .. " was the price of what he asked next - and we gave it."
        -- live 340 (incident): never WithCard the conversation's own card mid-turn. Its load answered with the card from BEFORE
        -- the turn and its store landed after the turn's, undoing the turn (the attempt was never counted: the same roll, twice).
        -- The turn's own card takes the fact; the turn's store keeps it.
        if type(card) == "table" and A.AddCardFact then pcall(A.AddCardFact, card, fact, "game_observed", 8, "bribe")
        elseif g.tok and A.WithCard and A.AddCardFact then pcall(A.WithCard, g.tok, function(c) A.AddCardFact(c, fact, "game_observed", 8, "bribe") end) end
        log("GIFT " .. s(g.tx) .. " was a bribe and was TAKEN (" .. s(tier) .. ") - the gift stays")
    end
    return g.bribed
end
-- the engine's answer to a refund: 'fac=|amt=|back=|tx='
function A.GiftRefundDone(wire)
    local q = {}
    for k, v in tostring(wire or ""):gmatch("(%w+)=([^|]*)") do q[k] = v end
    local back, fac = tonumber(q.back) or 0, s(q.fac)
    local g
    for _, x in ipairs(A._patron.gifts or {}) do if s(x.tx) == s(q.tx) then g = x end end
    if not g or g.refunded or g.fac ~= fac then log("GIFT refund answer tx=" .. s(q.tx) .. " matches no refused gift - nothing counted"); return false end
    g.refunded = back
    save()
    local tmg = rawget(_G, "X4_Terminal_Menu")
    local here = tmg and tmg.currentContext and s(tmg.currentContext.real_facid) == fac
    if back <= 0 then
        if here then table.insert(tmg.history, { role = "assistant", err = true, text = "[They refused it, but nothing could be handed back.]" }) end
        log("GIFT refund tx=" .. s(q.tx) .. ": nothing moved back")
        return false
    end
    -- the conservation law: a realm that paid from its own account (acct=1) is not drawn again; a dummy account's reserve is, once
    if tostring(q.acct or "") ~= "1" then
        if A.TreasuryMove then pcall(A.TreasuryMove, fac, "player", back, "a gift handed back", true) end
    end
    if A.OpinionDeed then pcall(A.OpinionDeed, fac, "player", -2 * A.GiftWarmth(back), "he tried to buy them with a gift") end
    if g.tok and A.WithCard and A.AddCardFact then
        pcall(A.WithCard, g.tok, function(card) A.AddCardFact(card, "The commander gave us " .. fmt(back) .. " and then tried to buy our secrets with it. We handed it back.", "game_observed", 9, "bribe") end)
    end
    if here then
        tmg.history = tmg.history or {}
        table.insert(tmg.history, { role = "assistant", err = true, text = "[They hand your gift back: " .. fmt(back) .. " returned to you.]" })
        if tmg.active and tmg.display then pcall(tmg.display) end
    end
    log("GIFT refund tx=" .. s(q.tx) .. ": " .. back .. " Cr back from " .. fac .. "; the warmth it bought turns cold")
    return true
end

-- ---------------------------------------------------------------- PRICE-1: EVERYONE HAS A PRICE (Ken 2026-11-06, spec PRICE-1)
-- "you have to be able to look for that one desperate dock worker or that one desperate officer who, given the value of the reward
-- is high enough, would just sell out their entire faction." A person's PRICE comes only from facts the game has: the post (what a
-- person in it handles and earns), the minted character (greed lowers it, duty raises it - never infinite), the realm's real
-- condition (S2 CrownStanding: a dragging or losing war, sectors lost, shortages) and, for a station manager, his own station badly
-- short. The offer against that price adds merit to the bribe roll (aic_uix DndTurnCheck, the CLAUDE PRICE-1 line). The roll is
-- never dropped and the chance still tops out at 95%: a true believer can refuse a fortune.
-- SETTINGS > SOCIAL > WORLD "Everyone has a price" ON* / OFF and "How far money sways" NORMAL* / STRONG / WEAK.
if A.PATRON.price == nil then A.PATRON.price = true end
if A.PATRON.sway == nil then A.PATRON.sway = 1 end
A.PATRON_K.post = { crew = 50000, ["service crew"] = 40000, marine = 80000, police = 300000, captain = 400000, manager = 1500000,
    ["faction representative"] = 20000000, ["head of state"] = 100000000 }
A.PATRON_K.postDefault = 200000
A.PATRON_K.swayM = { [1] = 60, [2] = 80, [3] = 35 }
local function prole(ctx) return s(ctx.role or ctx.npc_role or ""):lower() end
local function nice(v)   -- two significant figures: a price is a judgement, not a ledger line
    v = math.floor(tonumber(v) or 0)
    if v < 100 then return v end
    local p = 10 ^ (math.floor(math.log10(v)) - 1)
    return math.floor(v / p + 0.5) * p
end
-- pure: what it would take to buy this person -> price (Cr), words, reasons; nil for his own people, OFF, or no realm
function A.PersonPrice(ctx, card)
    if not A.PATRON.price or type(ctx) ~= "table" then return nil end
    local fac = s(ctx.real_facid)
    if fac == "" or NOT_REALM[fac] or s(ctx.npc_owned) == "1" then return nil end
    local K, why = A.PATRON_K, {}
    local r = prole(ctx)
    local base = K.post[r] or K.postDefault
    local price = base
    if r == "captain" then
        local subs = tonumber(ctx.fleetcmd) or 0
        if subs > 0 then price = price * (1 + math.min(subs, 20) / 4); why[#why + 1] = "commands " .. subs .. ((subs == 1) and " ship" or " ships") end
    end
    local t = (type(card) == "table" and type(card.dnd) == "table") and card.dnd or {}
    local greed, duty = tonumber(t.greed) or 5, tonumber(t.duty) or 5
    price = price * math.max(0.15, math.min(8, 2 ^ ((duty - greed) / 3)))
    if greed >= duty + 3 then why[#why + 1] = "greedy" elseif duty >= greed + 3 then why[#why + 1] = "devoted to duty" end
    local pic = A._strat and A._strat[fac]
    local crown, cwhy = nil, nil
    if type(pic) == "table" then crown, cwhy = A.CrownStanding(pic) end
    if crown then
        local mood = math.max(0.5, math.min(1.2, 1 + (crown - K.crownBase) / 200))
        price = price * mood
        if mood < 1 and type(cwhy) == "table" then
            for _, w in ipairs(cwhy) do if not w:find("peace", 1, true) and not w:find("winning", 1, true) then why[#why + 1] = w; break end end
        end
    end
    local h = A._supplyHere
    if r == "manager" and type(h) == "table" and h.fac == fac and type(h.offers) == "table" then
        for _, o in ipairs(h.offers) do
            if (tonumber(o.lvl) or 0) >= 70 then price = price * 0.8; why[#why + 1] = "his station is badly short"; break end
        end
    end
    price = nice(math.max(1000, price))
    local q = price / base
    local words = (q <= 0.4) and "would sell for little" or ((q <= 1.2) and "has a price" or ((q <= 3) and "costly to buy" or "loyal to the bone"))
    return price, words, why
end
-- pure-ish: the sum offered with THIS line -> amount, how ("named" in the line, or "gift": the gift he just gave this realm)
function A.BribeOffer(ctx)
    local said = s(type(ctx) == "table" and ctx._said)
    local amt = A.GiftAmount(said)
    if amt then return amt, "named" end
    local il = A._intentLine   -- INTENT-1: the listener's own reading (what he wants) before any word list
    local readerWants = type(il) == "table" and il.text == (said:gsub("^%s+", ""):gsub("%s+$", "")) and il.via == "gift"
    if tonumber(A.PATRON.giftAsk) == 1 and (readerWants or A.AskOfValue(said)) then
        local g = lastGiftTo(s(ctx.real_facid), now() - A.PATRON_K.giftAskS)
        if g and tonumber(g.amt) then return tonumber(g.amt), "gift" end
    end
    return nil
end
-- the bribe roll's merit (aic_uix DndTurnCheck asks once per turn, for the bribe intent only) -> 0..M
function A.BribeMerit(ctx, card)
    if not A.PATRON.price or type(ctx) ~= "table" or ctx.courier then return 0 end
    local T = ctx._T
    if type(T) == "table" then
        if T._priced then return 0 end   -- once per turn: the plate's next-turn odds carry no offer
        T._priced = true
    end
    A._priceNow = nil
    local said = s(ctx._said)
    if said == "" or A.GiftFromLine(said) then return 0 end   -- a gift is not a bribe (Ken): it costs no roll and buys nothing
    local amt, how = A.BribeOffer(ctx)
    if not amt then return 0 end
    local price, words = A.PersonPrice(ctx, card)
    if not price then return 0 end
    local ratio = amt / price
    local M = A.PATRON_K.swayM[tonumber(A.PATRON.sway) or 1] or A.PATRON_K.swayM[1]
    local m = 0
    if ratio >= 0.1 then m = math.floor(M * math.max(0, math.min(1, math.log10(ratio * 10) / math.log10(50))) + 0.5) end
    A._priceNow = { said = said, amt = amt, price = price, words = words, merit = m, how = how, fac = s(ctx.real_facid), role = prole(ctx) }
    log("PRICE " .. s(ctx.target) .. " of " .. s(ctx.real_facid) .. " (" .. prole(ctx) .. "): price " .. price .. " (" .. words .. "), offered "
        .. amt .. " (" .. how .. ") -> bribe merit +" .. m)
    return m
end
-- what the person is told on that turn (aic_claims ClaimSchemaFor prefixes it): how big the sum is to someone in their post - so
-- the reply matches the dice (a fortune taken, or refused by a true believer); never what the dice said
function A.PriceContextFor(T)
    local p = A._priceNow
    if type(T) ~= "table" or type(p) ~= "table" or p.said ~= s(T.text) then return "" end
    local base = A.PATRON_K.post[p.role] or A.PATRON_K.postDefault
    local q = p.amt / base
    local size = (q >= 20) and "a fortune - more than you could hope to earn in your life"
        or ((q >= 3) and "a great deal of money" or ((q >= 0.5) and "a fair sum" or "small change"))
    return " THE SUM ON OFFER: " .. fmt(p.amt) .. ((p.how == "gift") and " (the gift he just gave you)" or "")
        .. " - to someone in your post that is " .. size .. "."
end

if A.GuardStore then A.GuardStore(TOKEN, save, A.PatronHydrate) end
if RegisterEvent then
    RegisterEvent("AIChat.gift_done", function(_, p)
        local ok, e = pcall(A.GiftDone, p)
        if not ok then log("gift answer failed: " .. tostring(e)) end
    end)
    RegisterEvent("AIChat.gift_refund_done", function(_, p)
        local ok, e = pcall(A.GiftRefundDone, p)
        if not ok then log("gift refund answer failed: " .. tostring(e)) end
    end)
end
log("aic_patronage.lua loaded")
