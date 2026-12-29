-- ============================================================================================
-- AI INFLUENCE - WHO SIGNS FOR A REALM AT THE TABLE (F1, Ken's spending rulings 2026-10-27)
--
-- Ken 2026-10-27: officers never spend money - only the player, a governor (local government) or a faction council
-- decides; the military REQUESTS. At the negotiation table (aic_table.lua, GH #33) whoever the player was talking to - a
-- pilot, a captain, anyone - could sign a deal that spends his faction's treasury. Now:
--   SIGNS    the faction's representative (the vanilla entity type; MD Npc_state gives the role "faction representative"),
--            or the faction's COUNCIL: its seal on terms it accepted.
--   CARRIES  anyone else. He still negotiates in character; agreed terms are CARRIED to his council (the #721 / #788
--            pattern: a proposal stands for a day and presses that council to sit). The council decides from the terms as
--            facts (accept_terms_from / refuse_terms_from); the player is told who decides and roughly when, then the answer.
--            Accepted = sealed: for a day the player can sign exactly those terms at the table with anyone of that realm.
--            A realm that keeps no council (none in the councils' census, councils OFF) is not carried to: only its
--            representative signs, and the player is told so up front.
--   MD       Neg_settle refuses any signature without that authority (the engine reads the representative the table was
--            opened with; the seal is held in the save by Neg_seal WITH the terms it binds, and spent once).
-- Prices, valuation and the deal-size tiers are untouched (#33 freeze): only the signature moves. Its own file: the table and
-- aic_uix.lua are shared; aic_strategy.lua calls in through two hooks (NegCouncilLegal, NegCouncilApply).
-- Review fixes (2026-10-27): the council seals only the terms it read (ref); the seal binds the terms in MD, not just a key;
-- a sealed table signs on a second press (the payment law); Lua and MD reconcile the seal (neg_items / neg_settled carry it);
-- the store loads eagerly (GuardStore); player-named things reach the council's prompt cleaned.
-- ============================================================================================

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][NEGSIGN] " .. tostring(m)) end end

A.NEGSIGN = {
    SIGNERS = { ["faction representative"] = true, ["head of state"] = true },   -- the posts that sign for their realm (a council-named office: not built)
    KINDS = { accept_terms_from = true, refuse_terms_from = true },   -- the council's two answers
    NEVER = { player = true, xenon = true, khaak = true },   -- realms that keep no council (aic_strategy ENGAGE_NEVER)
    ENGAGE = 60,        -- the press on the council (>= the default threshold 50: it sits when its spacing allows)
    TTL = 86400,        -- a carried offer stands one game day; so does a council's seal
    TICK = 30,          -- seconds between store sweeps (lapses, re-presses)
    TERMS_MAX = 700,    -- the terms in words, as the council reads them
    LABEL_MAX = 80,     -- one item's name in the council's facts (a ship's name is the player's to choose)
    SAY_MAX = 160,      -- the carrier's last words, as the council reads them
    ARM_S = 10,         -- the payment law: SIGN on a council-sealed table waits this long for its second press
}

local function n(v, d) v = tonumber(v); if v == nil then return d or 0 end return v end
local function money(v) return (A.NegMoney and A.NegMoney(v)) or tostring(math.floor(n(v))) end
local function now() return (GetCurTime and GetCurTime()) or 0 end
local function notify(msg)
    pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification", message = msg }) end)
end
local function copy(t)
    if type(t) ~= "table" then return nil end
    local o = {}
    for k, v in pairs(t) do o[k] = v end
    return o
end
local function cap(s) s = tostring(s or ""); return (s:gsub("^%l", string.upper)) end
-- words that reach a council's prompt as FACTS (a ship's name is the player's to choose; the carrier's line is a model's): no
-- quote, brace, backslash or line break that could close the fact or start a move line of its own, and never longer than max
local function clean(s, max)
    s = tostring(s or ""):gsub("%c", " "):gsub('["\\{}]', ""):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    return s:sub(1, max or A.NEGSIGN.LABEL_MAX)
end
A.NegClean = clean
-- #85 (GH #85): the realm's NAME as the player reads it, never its raw id - the table read "cannot sign for civilian". A stored
-- fname that is the id itself is no name (aic_uix FacDisplay; the same rule here for a harness that loads this file alone).
local function facName(nm, fac, dflt)
    if A.FacDisplay then return A.FacDisplay(nm, fac, dflt) end
    nm, fac = tostring(nm or ""), tostring(fac or "")
    if nm ~= "" and nm ~= fac then return nm end
    return (fac ~= "" and ((A.FactionName and A.FactionName(fac)) or fac)) or dflt or ""
end

-- ---------------------------------------------------------------- pure: who may sign
-- the counterpart's post, from the conversation the table was opened from - only when that conversation IS with someone of
-- this realm and not the player's own (the test path, sim negotiate, opens a table with no one in particular: he signs nothing).
-- The live conversation context carries the post as npc_role (aic_uix currentContext); role is the older spelling.
function A.NegRoleFor(fac, ctx)
    if type(ctx) ~= "table" then return nil end
    if tostring(ctx.real_facid or "") ~= tostring(fac or "") or tostring(fac or "") == "" then return nil end
    if tostring(ctx.npc_owned or "") == "1" then return nil end
    local r = tostring(ctx.role or ctx.npc_role or "")
    return (r ~= "") and r:lower() or nil
end

-- may this table's counterpart sign for his realm? -> true, "rep"|"council" | false, why
function A.NegCanSign(sess)
    if type(sess) ~= "table" then return false, "no one" end
    if sess.sealed and tostring(sess.sealed) ~= "" then return true, "council" end
    local role = tostring(sess.role or ""):lower()
    if A.NEGSIGN.SIGNERS[role] then return true, "rep" end
    return false, (role ~= "") and role or "no post"
end

-- can this realm's council answer terms carried to it? -> true | false, "off" (councils OFF) | "none" (it keeps no council:
-- not in the councils' census nor their stored state, or a realm that never sits - the council would never be offered them)
function A.NegCouncilCanAnswer(fac)
    fac = tostring(fac or "")
    if A.STRAT_CFG and A.STRAT_CFG.enabled == false then return false, "off" end
    if fac == "" or A.NEGSIGN.NEVER[fac] then return false, "none" end
    local st = A._stratSt
    local known = (type(A._strat) == "table" and A._strat[fac] ~= nil)
        or (type(st) == "table" and type(st.prev) == "table" and st.prev[fac] ~= nil)
    if not known then return false, "none" end
    return true
end

-- who sits across the table, as the player reads it (the test path opens it with "<id> envoy": no one in particular)
function A.NegWho(sess)
    local who = tostring(type(sess) == "table" and sess.who or "")
    local fac = tostring(type(sess) == "table" and sess.fac or "")
    if who == "" or who == "their envoy" or (fac ~= "" and who == fac .. " envoy") then
        return "an envoy of " .. ((type(sess) == "table") and facName(sess.fname, sess.fac, "their realm") or "their realm")
    end
    return who
end
local function fname(sess) return (type(sess) == "table") and facName(sess.fname, sess.fac, "them") or "them" end
local function he(sess) return (type(sess) == "table" and sess.female) and "she" or "he" end

-- the counterpart's authority, for its prompt (aic_negotiate NegPrompt). A signer is told nothing new; anyone else is told he
-- cannot sign, only carry - and still decides as himself whether the terms are worth carrying.
function A.NegSignerPrompt(sess)
    if type(sess) ~= "table" or A.NegCanSign(sess) then return "" end
    local fn = facName(sess.fname, sess.fac, "your realm")
    return "\nYOUR AUTHORITY: you do not sign for " .. fn .. " - only its representative or its council does. You cannot commit your"
        .. " realm or its treasury. Negotiate as yourself; if the terms are worth it to you, answer accept: that means you will CARRY"
        .. " them to your council, and only your council decides. Say so in your own words - never say the deal is done."
end

-- why nobody at this table can carry terms (councils OFF, or a realm with no council): the table's dimmed button says it
function A.NegNoCouncilLine(sess, why)
    if why == "off" then return "Only their representative can sign for " .. fname(sess) .. ", and their council is not sitting." end
    return fname(sess) .. " keeps no council that could answer this - only their representative signs for it."
end

-- the table's line on who signs here (beside CONVERSATION)
function A.NegSignerLine(sess)
    local ok, how = A.NegCanSign(sess)
    local fn, who = fname(sess), cap(A.NegWho(sess))
    if ok and how == "council" then return "Sealed by the " .. fn .. " council - yours to sign." end
    if ok then return who .. " signs for " .. fn .. "." end
    local okC, whyC = A.NegCouncilCanAnswer(type(sess) == "table" and sess.fac)
    if not okC and whyC == "off" then return who .. " cannot sign for " .. fn .. " - only their representative can, while their council is not sitting." end
    if not okC then return who .. " cannot sign for " .. fn .. " - only their representative can; they keep no council to carry terms to." end
    return who .. " cannot sign for " .. fn .. " - agreed terms go to their council."
end

-- the CARRY button's mouse-over
function A.NegCarryOver(sess)
    return cap(A.NegWho(sess)) .. " cannot sign for " .. fname(sess) .. ". " .. cap(he(sess)) .. " carries these terms to their council, which decides."
end

-- roughly when the realm's council can next sit and answer: its spacing since its last sitting, then the galaxy-wide gap and
-- jitter between councils -> whole game hours, at least 1
function A.NegCouncilHours(st, fac, t, cfg)
    cfg = cfg or A.STRAT_CFG or {}
    local last = type(st) == "table" and type(st.last) == "table" and tonumber(st.last[tostring(fac)]) or nil
    local open = last and (last + n(cfg.spacing, 7200)) or n(t)
    local wait = math.max(0, open - n(t)) + n(cfg.gap, 300) + n(cfg.jitter, 300)
    return math.max(1, math.ceil(wait / 3600))
end
function A.NegHoursWords(h) h = math.max(1, math.floor(n(h, 1))) return (h == 1) and "an hour" or (h .. " hours") end

-- one side of the table in words, at market value (facts, never advice); every name cleaned
local function sideWords(list)
    local L = {}
    for _, it in ipairs(list or {}) do
        if it.kind == "credits" then L[#L + 1] = money(it.base) .. " Cr"
        else L[#L + 1] = clean(A.NegItemLabel(it)) .. " (market value " .. money(A.NegMarketValue(it)) .. " Cr)" end
    end
    return (#L > 0) and table.concat(L, ", ") or "nothing"
end

-- the terms in words, for the council and the log: what each side gives, at market value
function A.NegTermsWords(sess)
    local items = A.NegTableItems(sess)
    return ("the commander gives " .. sideWords(items.you) .. "; your realm gives " .. sideWords(items.them)):sub(1, A.NEGSIGN.TERMS_MAX)
end

-- what a council's seal binds: exactly what changes hands - ships both ways, credits both ways, their wares with their amounts
-- and agreed unit prices (#93), the shipping and their escort - taken from the settle payload itself (aic_negotiate NegSettlePayload).
-- MD keeps it with the seal (Neg_seal) and Neg_settle signs nothing else under it.
local SEAL_KEYS = { "crp", "crf", "na", "nb", "nw", "wt", "wesc" }
local function unitKey(v)
    local c = math.floor(n(v) * 100 + 0.5)   -- #92/#93 cents without modulo (dicegate scans "% 100")
    local whole = math.floor(c / 100)
    local cents = c - whole * 100
    return tostring(whole) .. ((cents > 0) and string.format(".%02d", cents) or "")
end
function A.NegSealTerms(ev)
    if type(ev) ~= "table" then return nil end
    local o = {}
    for _, k in ipairs(SEAL_KEYS) do if ev[k] ~= nil then o[k] = ev[k] end end
    for i = 1, math.floor(n(ev.na)) do o["a" .. i] = ev["a" .. i] end
    for i = 1, math.floor(n(ev.nb)) do o["b" .. i] = ev["b" .. i] end
    for i = 1, math.floor(n(ev.nw)) do
        o["w" .. i], o["ww" .. i], o["wa" .. i], o["wp" .. i] = ev["w" .. i], ev["ww" .. i], ev["wa" .. i], ev["wp" .. i]
    end
    return o
end
-- the same as one order-free line (as MD compares it: the same ships, the same ware lines and unit prices, whatever their order) -
-- the log and the gate's check that a signature under a seal carries exactly the sealed terms
function A.NegSealDigest(t)
    if type(t) ~= "table" then return "" end
    local function set(prefix, cnt, f)
        local L = {}
        for i = 1, math.floor(n(cnt)) do L[#L + 1] = f(i) end
        table.sort(L)
        return prefix .. "=" .. table.concat(L, ",")
    end
    return table.concat({ "crp=" .. math.floor(n(t.crp)), "crf=" .. math.floor(n(t.crf)),
        set("a", t.na, function(i) return tostring(t["a" .. i]) end), set("b", t.nb, function(i) return tostring(t["b" .. i]) end),
        set("w", t.nw, function(i)
            return tostring(t["w" .. i]) .. "~" .. tostring(t["ww" .. i]) .. "~" .. math.floor(n(t["wa" .. i])) .. "~" .. unitKey(t["wp" .. i])
        end),
        "wt=" .. tostring(t.wt or ""), "wesc=" .. math.floor(n(t.wesc)) }, "|")
end

-- the table's terms as a record that can be put back on a fresh table later: ids, amounts, credits, the shipping
function A.NegTermsRecord(sess, t)
    t = math.floor(n(t))
    local r = { fac = tostring(sess.fac), fname = facName(sess.fname, sess.fac, "their realm"), via = A.NegWho(sess),
                role = sess.role, seed = (sess.seed and tostring(sess.seed) ~= "") and tostring(sess.seed) or nil, t = t,
                state = "carried", on = { you = {}, them = {} },
                credits = { you = math.floor(n(sess.credits and sess.credits.you)), them = math.floor(n(sess.credits and sess.credits.them)) },
                svc = { deliver = (sess.on.them.svc_deliver and true) or false, escort = (sess.on.them.svc_escort and true) or false },
                terms = A.NegTermsWords(sess), say = clean(sess.say, 200) }
    r.id = r.fac .. "_" .. t
    for _, side in ipairs({ "you", "them" }) do
        for _, it in ipairs(sess.avail[side] or {}) do
            if sess.on[side][it.id] and it.kind ~= "service" then
                r.on[side][#r.on[side] + 1] = { id = it.id, q = (it.kind == "ware") and math.floor(n(it.qty)) or nil }
            end
        end
    end
    local sh = sess.ship or {}
    r.ship = { escort = sh.escort or "none", dest = sh.dest, mine = copy(sh.mine) or {} }
    r.logi = copy(sess.logi) or {}
    local okP, ev = pcall(A.NegSettlePayload, sess, 0)   -- what the seal will bind (the same payload SIGN sends)
    r.pay = okP and A.NegSealTerms(ev) or nil
    return r
end

-- put sealed terms back on a fresh table (its items as offered NOW). -> true | false, the item that is no longer on offer
function A.NegTermsRestore(sess, r)
    if type(sess) ~= "table" or type(sess.avail) ~= "table" or type(r) ~= "table" or type(r.on) ~= "table" then return false, "the terms" end
    local byId = { you = {}, them = {} }
    for _, side in ipairs({ "you", "them" }) do
        for _, it in ipairs(sess.avail[side] or {}) do byId[side][it.id] = it end
        for _, e in ipairs(r.on[side] or {}) do
            local it = byId[side][e.id]
            if not it or it.gated then return false, tostring(e.id) end
        end
    end
    sess.on = { you = {}, them = {} }
    for _, side in ipairs({ "you", "them" }) do
        for _, e in ipairs(r.on[side] or {}) do
            sess.on[side][e.id] = true
            if e.q then byId[side][e.id].qty = math.floor(n(e.q)) end   -- the amount sealed; Neg_settle re-checks the stock
        end
    end
    sess.credits = { you = math.floor(n(r.credits and r.credits.you)), them = math.floor(n(r.credits and r.credits.them)) }
    sess.ship = { escort = (r.ship and r.ship.escort) or "none", dest = r.ship and r.ship.dest, mine = copy(r.ship and r.ship.mine) or {} }
    sess.logi = copy(r.logi) or {}
    if A.NegShipSync then A.NegShipSync(sess, { deliver = (r.svc and r.svc.deliver) == true, escort = (r.svc and r.svc.escort) == true }) end
    return true
end

-- ---------------------------------------------------------------- the payment law on a sealed table
-- Terms a council SEALED come back to a table the player did not set up in this sitting: it opens on THE AGREEMENT with SIGN
-- ready. So there (law row "A payment needs a second press") the first SIGN only names what changes hands; a second press
-- within ARM_S signs. A timeout or another seal re-arms - it never signs on one press. A representative's table is agreed by
-- the player's own PROPOSE / ACCEPT press first, so it needs none.
function A.NegSignArmNeeded(sess) return type(sess) == "table" and sess.sealed ~= nil and tostring(sess.sealed) ~= "" end
function A.NegSignArmed(sess, t)
    local a = type(sess) == "table" and sess.signArm or nil
    return a ~= nil and a.key == tostring(sess.sealed) and n(t) >= n(a.t) and (n(t) - n(a.t)) <= A.NEGSIGN.ARM_S
end
-- one press on SIGN -> true: sign now | false: armed only (nothing is sent)
function A.NegSignPress(sess, t)
    if not A.NegSignArmNeeded(sess) then return true end
    if A.NegSignArmed(sess, t) then sess.signArm = nil return true end
    sess.signArm = { t = n(t), key = tostring(sess.sealed) }
    return false
end
function A.NegSignArmWords(sess)
    local items = A.NegTableItems(sess)
    return "PRESS SIGN AGAIN TO SIGN: you give " .. sideWords(items.you) .. "; " .. fname(sess) .. " gives " .. sideWords(items.them) .. "."
end

-- ---------------------------------------------------------------- the carried offers (one per realm, in their own card)
local TOKEN = "aic_negcarry"
local waiting
local function save()
    if not (A.StoreCard and A.NewCard) or A._negCarry == nil then return end   -- never written before it was read
    local c = A.NewCard()
    c.v, c.list = 1, {}
    for _, r in pairs(A._negCarry) do c.list[#c.list + 1] = r end
    A.StoreCard(TOKEN, c)
end
function A.NegCarryEnsure(after)
    if A._negCarry ~= nil then if after then after() end return end
    if not A.LoadCard then A._negCarry = {}; if after then after() end return end
    if waiting then if after then waiting[#waiting + 1] = after end return end
    waiting = { after }
    A.LoadCard(TOKEN, function(card)
        local m = {}
        if type(card) == "table" and type(card.list) == "table" then
            for _, r in ipairs(card.list) do if type(r) == "table" and r.fac then m[tostring(r.fac)] = r end end
        end
        A._negCarry = m
        local q = waiting or {}
        waiting = nil
        for _, f in ipairs(q) do pcall(f) end
    end)
end

-- press the realm's council to sit - once it may sit again (its last council + spacing): a press during its spacing only
-- decays away unheard (#795c). A press the councils would not take is not tried again until that spacing has passed (it
-- would only fill the log). -> true when pressed now
function A.NegCarryPress(r, t)
    if type(r) ~= "table" or r.state ~= "carried" or not A.StratEngage then return false end
    t = n(t, now())
    local spacing = n(A.STRAT_CFG and A.STRAT_CFG.spacing, 7200)
    if r.pressFail and t - n(r.pressFail) < spacing then return false end
    local last = A._stratSt and type(A._stratSt.last) == "table" and tonumber(A._stratSt.last[r.fac]) or nil
    local openAt = last and (last + spacing) or 0
    if t < openAt then return false end
    if r.pressedAt and n(r.pressedAt) >= openAt then return false end
    local ok, res = pcall(A.StratEngage, r.fac, A.NEGSIGN.ENGAGE, "the commander's terms from the negotiating table, carried by " .. tostring(r.via))
    if ok and res then r.pressedAt, r.pressFail = t, nil return true end
    r.pressFail = t
    log("AIC NEG carried terms [" .. tostring(r.id) .. "] could not press the " .. tostring(r.fac) .. " council - not tried again for "
        .. math.floor(spacing / 60) .. " min")
    return false
end

-- live: the agreed table is carried to the realm's council (the table's CARRY button). No money moves.
-- -> true, hours | false, why
function A.NegCarry(sess)
    if type(sess) ~= "table" or sess.state ~= "agreed" then return false, "nothing agreed" end
    if A.NegCanSign(sess) then return false, cap(A.NegWho(sess)) .. " can sign for " .. fname(sess) .. " here" end
    local okC, whyC = A.NegCouncilCanAnswer(sess.fac)
    if not okC then
        return false, (whyC == "off") and "their council is not sitting"
            or (fname(sess) .. " keeps no council that could answer it - only their representative signs")
    end
    local block = A.NegSignBlock and A.NegSignBlock(sess)
    if block then return false, block end
    local t = now()
    local r = A.NegTermsRecord(sess, t)
    local hours = A.NegCouncilHours(A._stratSt, r.fac, t)
    A.NegCarryEnsure(function()
        local old = A._negCarry[r.fac]
        A._negCarry[r.fac] = r   -- one standing offer per realm: the newest terms replace older ones
        if type(old) == "table" and old.state == "sealed" then
            pcall(function() AddUITriggeredEvent("ai_influence", "neg_seal", { fac = r.fac, key = tostring(old.id), on = 0 }) end)
            -- every loss the mod causes is announced: the sealed terms are gone
            notify("[Diplomacy] The terms the " .. r.fname .. " council sealed are withdrawn - the new terms go before it.")
            log("AIC NEG sealed terms [" .. tostring(old.id) .. "] WITHDRAWN - replaced by new terms [" .. r.id .. "]")
        end
        local pressed = A.NegCarryPress(r, t)
        save()
        notify("[Diplomacy] " .. cap(r.via) .. " will carry your terms to the " .. r.fname .. " council. Expect their answer within about "
            .. A.NegHoursWords(hours) .. ".")
        if A.PeopleDid then pcall(A.PeopleDid, r.via, r.fac, "carried the commander's terms from the negotiating table to you") end   -- #790
        if r.seed and A.WithCard and A.AddCardFact then
            A.WithCard("npc" .. r.seed:gsub("%-", "m"), function(c)
                pcall(A.AddCardFact, c, ("The player and I agreed terms at the negotiating table; I carried them to our council: " .. r.terms):sub(1, 400),
                    "game_observed", 10, "relationship")
            end)
        end
        log("AIC NEG CARRIED " .. r.fac .. " by " .. r.via .. " (" .. tostring(r.role or "no post") .. ") [" .. r.id .. "] - council "
            .. (pressed and "pressed" or "pressed when it may sit") .. ", answer in ~" .. hours .. " h" .. (old and " (replaces " .. tostring(old.id) .. ")" or "")
            .. ": " .. r.terms:sub(1, 300) .. " {" .. A.NegSealDigest(r.pay) .. "}")
    end)
    sess.state = "carried"
    sess.result = { cap(r.via) .. " will carry your terms to the " .. r.fname .. " council.",
                    "Their answer should come within about " .. A.NegHoursWords(hours) .. ". You will be told." }
    return true, hours
end

-- the council's moves (aic_strategy StratLegalActions): accept or refuse the terms carried to it, the terms as facts. Each
-- carries the key of the terms it names (ref): the answer is applied only to those terms (NegCouncilApply).
function A.NegCouncilIsMove(kind) return A.NEGSIGN.KINDS[tostring(kind or "")] == true end
function A.NegCouncilLegal(out, fac, pic, st, t)
    local r = type(A._negCarry) == "table" and A._negCarry[tostring(fac)] or nil
    if type(r) ~= "table" or r.state ~= "carried" or n(t, now()) - n(r.t) > A.NEGSIGN.TTL then return end
    local said = (r.say and r.say ~= "") and (" - WHAT " .. clean(r.via) .. " SAID AT THE TABLE, as reported: \"" .. clean(r.say, A.NEGSIGN.SAY_MAX) .. "\"") or ""
    out[#out + 1] = { kind = "accept_terms_from", target = "player", ref = tostring(r.id),
        text = "accept the commander's terms from the negotiating table - your realm signs them and pays what they say",
        note = "THE TERMS (carried by " .. clean(r.via) .. "): " .. clean(r.terms, A.NEGSIGN.TERMS_MAX) .. said }
    out[#out + 1] = { kind = "refuse_terms_from", target = "player", ref = tostring(r.id), text = "refuse the commander's terms from the negotiating table (he is told)" }
end

-- the council's answer (aic_strategy council()): sealed for a day, or refused - and the player is told either way. Only the
-- terms the council READ: if they were replaced while it sat (its model call runs for a while), its answer binds nothing - the
-- newer terms stay before it and the player is told.
function A.NegCouncilApply(fac, d, legal, st)
    fac = tostring(fac or "")
    local r = type(A._negCarry) == "table" and A._negCarry[fac] or nil
    if type(r) ~= "table" or r.state ~= "carried" or type(d) ~= "table" then
        log("AIC NEG COUNCIL " .. fac .. " answered " .. tostring(d and d.kind) .. " - no terms carried to it stand (nothing done)")
        return false
    end
    local ref
    for _, x in ipairs(legal or {}) do if x.kind == d.kind and tostring(x.target) == "player" then ref = x.ref end end
    A._negBook = A._negBook or {}
    if tostring(ref or "") ~= tostring(r.id) then
        log("AIC NEG COUNCIL " .. fac .. " answered " .. tostring(d.kind) .. " on terms [" .. tostring(ref) .. "] - the terms changed while it sat (now ["
            .. tostring(r.id) .. "]): nothing sealed or dropped, the newer terms stay before it")
        notify("[Diplomacy] The " .. r.fname .. " council answered the terms carried before - the newer terms, carried by " .. r.via .. ", are still before it.")
        A._negBook[#A._negBook + 1] = { fac = fac, kind = d.kind, out = "answered earlier terms - the newer ones are still before it" }
        return false
    end
    local t = now()
    local stmt = clean(d.statement, 200)
    if stmt ~= "" and not stmt:find("[%.!?]$") then stmt = stmt .. "." end
    -- their own words close the sentence ("...: "We will sign."") - or a full stop does
    local words = (stmt ~= "") and (': "' .. stmt .. '"') or "."
    if d.kind == "accept_terms_from" then
        r.state, r.sealedAt, r.statement = "sealed", t, stmt
        -- MD holds the seal WITH the terms it binds (Neg_seal): Neg_settle signs exactly these under it, nothing else
        local ev = { fac = fac, key = tostring(r.id), on = 1 }
        for k, v in pairs(r.pay or {}) do ev[k] = v end
        pcall(function() AddUITriggeredEvent("ai_influence", "neg_seal", ev) end)
        notify("[Diplomacy] The " .. r.fname .. " council accepts your terms, carried by " .. r.via .. words
            .. " Sign them at the table with anyone of " .. r.fname .. " within a day.")
        A._negBook[#A._negBook + 1] = { fac = fac, kind = d.kind, out = "sealed - yours to sign at the table" }
    else
        A._negCarry[fac] = nil
        notify("[Diplomacy] The " .. r.fname .. " council refuses your terms, carried by " .. r.via .. words)
        A._negBook[#A._negBook + 1] = { fac = fac, kind = d.kind, out = "refused - you were told" }
    end
    save()
    log("AIC NEG COUNCIL " .. fac .. " " .. ((d.kind == "accept_terms_from") and "SEALED" or "REFUSED") .. " the terms carried by "
        .. tostring(r.via) .. " [" .. tostring(r.id) .. "]" .. words)
    return true
end

-- the seal MD holds for this realm, as Neg_open names it on the table's items (seal=<key>, "" = none) -> key | "" | nil (not said)
function A.NegItemsSeal(param)
    return tostring(param or ""):match("|seal=([^|]*)")
end

-- sealed terms come back with anyone of that realm - agreed, and signable under the seal. MD holds the seal; this record is
-- only its copy: when MD names another seal, or none (signed, lapsed or lifted there), the copy is dropped and the player told.
local function restoreNow(sess, md)
    local r = type(A._negCarry) == "table" and A._negCarry[tostring(sess.fac)] or nil
    if type(r) ~= "table" then return false end
    sess.talk = sess.talk or {}
    if r.state == "carried" then
        sess.talk[#sess.talk + 1] = { who = sess.who, text = "(Your terms, carried by " .. tostring(r.via) .. ", are still before the " .. tostring(r.fname) .. " council.)" }
        return false
    end
    if r.state ~= "sealed" or now() - n(r.sealedAt) > A.NEGSIGN.TTL then return false end
    if md ~= nil and md ~= tostring(r.id) then
        A._negCarry[tostring(sess.fac)] = nil
        save()
        notify("[Diplomacy] The terms the " .. tostring(r.fname) .. " council sealed no longer stand.")
        log("AIC NEG sealed terms [" .. tostring(r.id) .. "] DROPPED - MD holds " .. ((md == "") and "no seal" or ("[" .. md .. "]")) .. " for " .. tostring(sess.fac))
        return false
    end
    local ok, missing = A.NegTermsRestore(sess, r)
    if not ok then
        sess.talk[#sess.talk + 1] = { who = sess.who, text = "(The terms the " .. tostring(r.fname) .. " council sealed cannot be put back: "
            .. tostring(missing) .. " is no longer on offer.)" }
        log("AIC NEG sealed terms [" .. tostring(r.id) .. "] NOT restored - " .. tostring(missing) .. " is no longer on offer")
        return false
    end
    sess.state, sess.sealed, sess.theirs, sess.signArm = "agreed", tostring(r.id), true, nil
    sess.talk[#sess.talk + 1] = { who = sess.who, text = "(The " .. tostring(r.fname) .. " council has sealed these terms. Sign, and it is done.)" }
    log("AIC NEG sealed terms [" .. tostring(r.id) .. "] restored at the table with " .. tostring(sess.who))
    return true
end
-- live (the table, onNegItems, with the items' param): waits for the store if it is not read yet (right after a load)
function A.NegSealRestore(sess, param)
    if type(sess) ~= "table" then return false end
    local md, res, sync = A.NegItemsSeal(param), false, true
    A.NegCarryEnsure(function()
        if A._neg ~= nil and A._neg ~= sess then return end   -- that table was closed meanwhile
        res = restoreNow(sess, md)
        if not sync then
            local m = rawget(_G, "AIC_Table_Menu")
            if type(m) == "table" and m.refresh then pcall(m.refresh) end
        end
    end)
    sync = false
    return res
end

-- live (the table, onNegSettled): terms MD signed under its seal are spent here too (MD names the seal it spent), whether or
-- not that table is still open
function A.NegCarryDone(fac, key)
    local done = false
    A.NegCarryEnsure(function()
        local r = A._negCarry[tostring(fac)]
        if type(r) ~= "table" or tostring(r.id) ~= tostring(key) then return end
        A._negCarry[tostring(fac)] = nil
        save()
        log("AIC NEG sealed terms [" .. tostring(key) .. "] signed - spent")
        done = true
    end)
    return done
end

-- the poll (aic_uix onPollTick): a carried offer nobody answered lapses after a day, and so do sealed terms nobody signed -
-- the player is told either way (silence is an answer too, #721b); an unanswered one is pressed again when its council may sit
function A.NegCarryTick(t)
    t = n(t, now())
    if A._negCarryTickAt and t >= A._negCarryTickAt and t - A._negCarryTickAt < A.NEGSIGN.TICK then return end
    A._negCarryTickAt = t
    A.NegCarryEnsure(function()
        local changed = false
        for fac, r in pairs(A._negCarry) do
            if type(r) ~= "table" then
                A._negCarry[fac], changed = nil, true
            elseif r.state == "carried" and t - n(r.t) > A.NEGSIGN.TTL then
                A._negCarry[fac], changed = nil, true
                notify("[Diplomacy] The " .. tostring(r.fname) .. " council never answered the terms " .. tostring(r.via) .. " carried.")
                log("AIC NEG carried terms [" .. tostring(r.id) .. "] LAPSED unanswered")
            elseif r.state == "sealed" and t - n(r.sealedAt) > A.NEGSIGN.TTL then
                A._negCarry[fac], changed = nil, true
                pcall(function() AddUITriggeredEvent("ai_influence", "neg_seal", { fac = tostring(fac), key = tostring(r.id), on = 0 }) end)
                notify("[Diplomacy] The terms the " .. tostring(r.fname) .. " council sealed lapsed unsigned.")
                log("AIC NEG sealed terms [" .. tostring(r.id) .. "] LAPSED unsigned")
            elseif r.state == "carried" and A.NegCarryPress(r, t) then
                changed = true
                log("AIC NEG carried terms [" .. tostring(r.id) .. "] pressed on the " .. tostring(fac) .. " council (it may sit now)")
            end
        end
        if changed then save() end
    end)
    -- the councils' book (aic_influence.lua): the sitting is recorded after its move is applied, so its outcome lands here
    local book = A._infBook and A._infBook.book
    if A._negBook and #A._negBook > 0 and type(book) == "table" then
        for _, f in ipairs(A._negBook) do
            for i = #book, 1, -1 do
                local e = book[i]
                if e.fac == f.fac and e.kind == f.kind and tostring(e.target) == "player" and e.out == nil then e.out = f.out break end
            end
        end
        A._negBook = {}
        if A.InfluenceSave then pcall(A.InfluenceSave) end
    end
end

-- #93 a cargo unit-price mismatch under a council seal is announced in-world through the diplomacy channel as well as on the table
local function onNegSettledSeal(_, param)
    local s = tostring(param or "")
    if not s:find("|done=0|auth=council|", 1, true) or not s:find("the cargo price changed from the terms the ", 1, true) then return end
    local fac = s:match("^fac=([^|]*)") or s:match("|fac=([^|]*)") or ""
    local r = type(A._negCarry) == "table" and A._negCarry[fac] or nil
    local fn = facName(r and r.fname, fac, "their realm")
    notify("[Diplomacy] The terms the " .. fn .. " council sealed changed - carry the new price to sign again.")
end
if RegisterEvent then RegisterEvent("AIChat.neg_settled", onNegSettledSeal) end

-- #781/#805 the store is read at UI load, not on the first poll: a table opened (or a council that sits) right after a load
-- sees the carried and sealed terms; a write before the read is held
if A.GuardStore then A.GuardStore(TOKEN, save, function() A.NegCarryEnsure() end) end

log("aic_negsign.lua loaded")
