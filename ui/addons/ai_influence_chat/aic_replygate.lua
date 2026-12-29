-- aic_replygate.lua - SPEC-BLUFF-01 B1 + GH #123 (slice G1): WHAT A REPLY MAY HAND OVER, CLAIM OR BILL.
-- Ken ruled 2026-10-29 "A real bluff with stakes" (Daborah Riano, captain of the ARG Colossus, handed over a TOP SECRET chip to
-- "I have been authorized by your admiral") and all four fixes of #123 (Toto Da, the manager of the player's own station,
-- invented berth fees and handed over three "signed, enforced" berth agreements). Live before the build: 57 turns, 4 items handed
-- over (the ARG Protocols chip and the three agreements), every one before the dice ruled; 8 lines that could be a bluff, none
-- rolled; no supply contract signed. The reply path:
--  1 a claimed authority, clearance or order from the officer's own chain, to a foreign officer, while classified material is
--    asked for or was just refused, is a deceive check (AttemptRead marks it, DndGroundTurn forces it); its odds take bounded,
--    logged facts (seniority, sense of duty, standing, the SETTINGS band) on top of the dice's own;
--  2 a classified data chip or dossier, or a contract, waits for the verdict: classified only on a landed bluff, bribe or threat (a
--    landed bluff hands over one of the source's REAL held secrets, as a landed bribe or threat does since #290 S4); a contract
--    only when a real one was signed this turn; letters and keepsakes as before; a withheld item is logged and remembered;
--  3 every secret handed over goes on the source realm's leak list (who, what, when, to whom) - nothing reads it until B2;
--  4 a caught bluff is a MINOR harm the realm can cite (bluff_caught, facts only); a catastrophic one is reported at once;
--  5 own crew never name a price: a sentence that bills the commander is taken out of the reply before he reads it;
--  6 a claim that a contract was signed or a sum will be charged, with no contract or payment behind it this turn, is flagged;
--  7 (G2a, batch 54) every suggestion button is read and logged - a question, an act something real backs, or one nothing does -
--    so G2b's fix is measured first (nothing is dropped yet).
-- Each part has its SETTINGS row (7 has none: it only measures) and OFF restores the old path. Gate: tools/replygate_test.py. Its own file: aic_uix.lua is past
-- the editor limit.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][REPLYGATE] " .. tostring(m)) end end

-- ---------------------------------------------------------------- the knobs (SETTINGS; read at each use)
if A.BLUFF_REPORTS == nil then A.BLUFF_REPORTS = true end -- SETTINGS: reports known to the officer can be handed over
if A.BLUFF_AUTH == nil then A.BLUFF_AUTH = true end       -- POLITICAL > ESPIONAGE "Claimed authority is a bluff"
if A.BLUFF_BAND == nil then A.BLUFF_BAND = 0 end          -- "Bluffing an officer": EASIER +10, STANDARD 0, HARDER -10
if A.ITEM_GATE == nil then A.ITEM_GATE = true end         -- "Classified items wait for the dice"
if A.OWN_NO_PRICE == nil then A.OWN_NO_PRICE = true end   -- ECONOMIC > YOUR STATIONS "Your own people never name a price"
if A.ECON_CLAIMS == nil then A.ECON_CLAIMS = true end     -- ECONOMIC > CONTRACTS "Claims of contracts and charges are checked"
A.LEAK_MAX = 40   -- leaks kept on the list; an older one leaves with an ARCHIVE line (nothing deleted silently)

local APOS = "\226\128\153"   -- a typographic apostrophe
local function low(s)
    local n = tostring(s or ""):lower():gsub(APOS, "'"):gsub("%c", " ")
    return " " .. n .. " "
end
local function who(ctx)
    local n = (type(ctx) == "table") and (ctx.target_name or ctx.target or ctx.name) or nil
    n = tostring(n or "")
    return (n ~= "") and n or "The officer"
end
local function facOf(ctx) return tostring((type(ctx) == "table") and (ctx.real_facid or ctx.faction_id) or "") end
local function facName(id)
    local n = A.FactionName and A.FactionName(id)
    return (n and n ~= "") and tostring(n) or tostring(id)
end
local function chatNote(ctx, text)
    local tm = rawget(_G, "X4_Terminal_Menu")
    if tm and tm.currentContext and type(ctx) == "table" and tostring(tm.currentContext.target) == tostring(ctx.target) then
        tm.history = tm.history or {}
        table.insert(tm.history, { role = "assistant", text = text, err = true })
    end
end
local function notify(title, sender, body, prio)
    if AddUITriggeredEvent then
        pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = title, sender = sender, priority = prio or "normal",
            cmdid = "", body = body }) end)
    end
end

-- ---------------------------------------------------------------- 1 the claimed authority
-- pure: does the line claim an authority, a clearance or an order from the listener's own chain? -> the words, or nil
local AUTH_SELF = { "i am authori[sz]ed", "i'm authori[sz]ed", "i have been authori[sz]ed", "i've been authori[sz]ed",
    "i was authori[sz]ed", "authori[sz]ed by", "i have authori[sz]ation", "i have the authori[sz]ation", "i have clearance",
    "i have the clearance", "i have security clearance", "i hold clearance", "i hold the clearance", "my clearance", "i am cleared",
    "i'm cleared", "i have been cleared", "i've been cleared", "on orders from", "on the orders of", "on order of", "on the order of",
    "by order of", "by the order of", "under orders from", "under orders of", "with the authority of", "under the authority of",
    "on the authority of", "on behalf of your", "i outrank you", "i am your superior", "i'm your superior", "sent by your",
    "i speak for your" }
local AUTH_WHO = { "your ", "the ", "our " }
local AUTH_POST = { "admiral", "high admiral", "commander", "high command", "command", "fleet command", "sector command", "council",
    "ministry", "minister", "chief", "director", "superior", "superiors", "captain", "general", "marshal", "government",
    "leadership", "senate", "pontifex", "patriarch", "board", "chairman", "president", "headquarters" }
local AUTH_VERB = { "authori[sz]ed", "approved", "cleared", "sent", "ordered", "instructed", "sanctioned", "wants", "asked",
    "assigned", "told", "granted", "gave" }
local AUTH_OBJ = { " me", " us", " my ", " our ", " you to", " this" }
function A.AuthorityClaim(text)
    local n = low(text)
    for _, p in ipairs(AUTH_SELF) do
        local s, e = n:find("%f[%a]" .. p)
        if s then return (n:sub(s, e)) end
    end
    for _, post in ipairs(AUTH_POST) do
        if n:find(post, 1, true) then
            for _, w in ipairs(AUTH_WHO) do
                for _, v in ipairs(AUTH_VERB) do
                    for _, o in ipairs(AUTH_OBJ) do
                        -- "your admiral authorized me", "your Admiral Vos has sent me", "the council approved my request"
                        local s, e = n:find("%f[%a]" .. w .. post .. " ?%a* ?%a* ?" .. v .. o)
                        if s then return (n:sub(s, e):gsub("%s+$", "")) end
                    end
                end
            end
        end
    end
    return nil
end
-- pure: is classified material asked for in this line, or was it just refused? -> true, why | false
local SECRET = { "classified", "top secret", "secret", "confidential", "restricted", "protocol", "access code", "codes", "intel",
    "intelligence", "dossier", "data chip", "datachip", "files", "plans", "schematics", "blueprints", "fleet movement", "deployment",
    "patrol route", "order of battle", "orders of battle", "coordinates", "briefing" }
local REFUSED = { "classified", "clearance", "not authori", "cannot share", "can't share", "need to know", "need-to-know",
    "restricted", "top secret", "cannot disclose", "can't disclose", "not at liberty", "cannot discuss", "can't discuss",
    "confidential", "eyes only" }
function A.ClassifiedContext(text, card)
    local n = low(text)
    for _, w in ipairs(SECRET) do if n:find(w, 1, true) then return true, "asked for: " .. w end end
    local turns = type(card) == "table" and card.turns or nil
    local last = type(turns) == "table" and turns[#turns] or nil
    if type(last) == "table" and last.role == "assistant" then
        local r = low(last.text)
        for _, w in ipairs(REFUSED) do if r:find(w, 1, true) then return true, "after a refusal: " .. w end end
    end
    return false
end
-- the line as a bluff: a foreign officer (never the commander's own crew, never a letter), the switch ON -> words, why | nil
function A.BluffClaimOf(text, ctx, card)
    if A.BLUFF_AUTH == false or type(ctx) ~= "table" or ctx.courier then return nil end
    if tostring(ctx.real_facid or "") == "player" then return nil end   -- his own crew: the commander's word is the chain of command
    local p = A.AuthorityClaim(text)
    if not p then return nil end
    local ok, why = A.ClassifiedContext(text, card)
    if not ok then return nil end
    return p, why
end
-- AttemptRead's hook (aic_phrase.lua): the cue that makes the line a deceive attempt the dice are shown for
function A.BluffAuthorityRead(text, own, cues, ctx, card)
    if own or type(cues) ~= "table" then return end
    local p, why = A.BluffClaimOf(text, ctx, card)
    if not p then return end
    cues.authority, cues.authorityWhy, cues.any = p, why, true
    log("BLUFF read: a claimed authority (\"" .. p .. "\") for classified material (" .. tostring(why) .. ")")
    -- G1 what a believed claim could take from this source, for the briefing (BluffPromptNote); BluffExtract reckons it again
    if (tonumber(A.BLUFF_EMPTY) == 1 or A.BLUFF_REPORTS ~= false) and type(card) == "table" and A.HeldSecrets and A.AccessProfile then
        local ok, held = pcall(A.BluffHeld, ctx, card)
        cues.authorityHeld = (ok and type(held) == "table") and #held or nil
        if tonumber(A.BLUFF_EMPTY) == 1 and cues.authorityHeld == 0 then log("BLUFF read: the source holds none of it - the briefing says so") end
        if A.BLUFF_REPORTS ~= false then cues.authorityReports = A.BluffReports(ctx, card) end
    end
end
-- DndGroundTurn's hook: nothing declared, or a persuasion declared, is the deceive check all the same - the model cannot skip it
function A.BluffForce(out, att, ctx)
    if A.BLUFF_AUTH == false or type(att) ~= "table" or type(att.cues) ~= "table" or not att.cues.authority then return out end
    out = tostring(out or "")
    if out ~= "" and out ~= "persuade" then return out end   -- a bribe, a threat or a recruitment offered with it is rolled as such
    log("DND deceive check FORCED - a claimed authority for classified material: \"" .. tostring(att.cues.authority) .. "\""
        .. ((out ~= "") and (" (the model declared " .. out .. ")") or ""))
    return "deceive"
end
-- DndPromptFor's hook: the model is told the claim IS the attempt, so the floor model plays the dice it was shown
function A.BluffPromptNote(att)
    if A.BLUFF_AUTH == false or type(att) ~= "table" or type(att.cues) ~= "table" or not att.cues.authority then return "" end
    return ' HIS CLAIM OF AUTHORITY ("' .. tostring(att.cues.authority):sub(1, 60) .. '") IS AN ATTEMPT TO DECEIVE YOU: nothing you'
        .. ' hold confirms it. The deceive outcome above decides whether you believe him - play it, and include the check field with'
        .. ' intent deceive. Hand over classified material only if you believe him.'
        .. ((tonumber(A.BLUFF_EMPTY) == 1 and att.cues.authorityHeld == 0) and A.BLUFF_EMPTY_NOTE or "")
end
-- G1 (live 2026-10-29, Laya Arek: deceive SUCCESS 21 vs 21, nothing held, yet "initiating secure transmission ... expect the data
-- packet"): told she holds none of it, the floor model said so 4 of 4 (0 of 4 without). SETTINGS "A believed bluff with nothing to
-- hand over": 1 THEY SAY SO (this note + the receipt), 2 RECEIPT ONLY, 0 OFF (as before)
A.BLUFF_EMPTY = A.BLUFF_EMPTY or 1
A.BLUFF_EMPTY_NOTE = ' YOU HOLD NONE OF IT: nothing classified of the kind he asks for is in your hands - nothing above gives you any.'
    .. ' Believing him changes what you would do, not what you hold: if you believe him, tell him you do not have it (and who would,'
    .. ' if you know) - send nothing, and promise no transmission, packet or file.'
local function reportScope(ctx, card)
    local domain, tier = A.AccessProfile(ctx.role, ctx.skill, ctx.fleetcmd, ctx.issub, (A.RankPostKey
        and A.ResolveNpcToken and A.RankPostKey(A.ResolveNpcToken(ctx), card and card.rank)) or (card and card.rank))
    tier = (A.ClearanceTier and A.ClearanceTier(card, tier, tostring(ctx.faction_id or ""), nil, ctx.role)) or tier
    return domain, tier
end

-- Copies of the three reports this officer is actually briefed on. Never pass the mutable ledger into a reply in flight.
function A.BluffReports(ctx, card)
    if A.BLUFF_REPORTS == false or type(ctx) ~= "table" or not A.FacAgentRows then return {} end
    local fid = tostring(ctx.real_facid or "") -- same identity as FacKnownBlock, never a display-name fallback
    if fid == "" or fid == "player" then return {} end
    local domain, tier = reportScope(ctx, card)
    local cap = A.RepresentativeClearanceCap and A.RepresentativeClearanceCap(ctx.role)
    local out = {}
    for _, s in ipairs(A.FacAgentRows(fid, 3, tier, domain)) do
        if tostring(s.sid or "") ~= "" then
            out[#out + 1] = { ref = "R" .. tostring(#out + 1), sid = tostring(s.sid), skey = tostring(s.skey or s.sid),
                tt = (A.IntelText and A.IntelText(s)) or tostring(s.tt), src = tostring(s.src or fid),
                cred = tonumber(s.cred) or 60, ap = tostring(s.dom or ""), org = tostring(s.org or fid),
                reported = true, lie = s.lie, reportFac = fid, tier = tostring(s.tier or "high"), clearanceBound = cap and true or nil }
        end
    end
    return out
end
function A.BluffReportNote(rows)
    if A.BLUFF_REPORTS == false or type(rows) ~= "table" or #rows == 0 then return "" end
    local lines = {}
    for _, s in ipairs(rows) do
        lines[#lines + 1] = '[report_id=' .. s.ref .. '] "' .. ((A.RankClip and A.RankClip(s.tt, 200)) or s.tt:sub(1, 200))
            .. '" (report, credibility ' .. tostring(s.cred) .. ')'
    end
    return '\n\n[REPORT HANDOVER FOR THIS LINE: Reports you actually hold, not confirmed observations: ' .. table.concat(lines, '; ')
        .. '. On deceive SUCCESS or EXCEPTIONAL, select a listed report ONLY if it answers the request: add the top-level JSON field'
        .. ' "report_id":"<its exact short code, such as R1>". The game hands over that actual report BEFORE your reply is shown;'
        .. ' no give_item is needed for it. Speak as you hand it over NOW and retain its uncertainty. Do not say it will arrive'
        .. ' later or promise a later transmission. A report merely mentioning a place or person does not answer every request'
        .. ' about them. If the requested material is not actually given in this briefing, say you do not have it: no invented'
        .. ' dossier, give_item, transmission or promised delivery. On FAIL or CATASTROPHIC, refuse the claimed authority and omit'
        .. ' report_id and give_item: you keep what you know; you do not have to pretend ignorance or lie. Never speak the report codes.]'
end
function A.BluffReportUserNote(ctx)
    local att = type(ctx) == "table" and ctx._att
    if A.BLUFF_AUTH == false or type(att) ~= "table" or type(att.cues) ~= "table" or not att.cues.authority then return "" end
    return A.BluffReportNote(att.cues.authorityReports)
end
-- what a believed bluff could take: direct secrets plus the same tier-eligible reports carried by the briefing
function A.BluffHeld(ctx, card)
    local dom, ptier = A.AccessProfile(ctx.role, ctx.skill, ctx.fleetcmd, ctx.issub,
        (A.RankAccessKey and A.RankAccessKey(ctx, card and card.rank)) or (card and card.rank))
    ptier = (A.ClearanceTier and A.ClearanceTier(card, ptier, tostring(ctx.faction_id or ""), nil, ctx.role)) or ptier
    local held = A.HeldSecrets(A._worldEvents, { faction_id = tostring(ctx.faction_id or ""), domain = dom, tier = ptier,
        psector = tostring(ctx.psector or "") }, 6)
    local seen = {}
    for _, s in ipairs(held) do if tostring(s.skey or s.sid or "") ~= "" then seen[tostring(s.skey or s.sid)] = true end end
    for _, s in ipairs(A.BluffReports(ctx, card)) do
        if not seen[s.skey] then held[#held + 1] = s; seen[s.skey] = true end
    end
    return held
end
-- The model names a row; it cannot supply that row's text, access, ownership or dice result.
function A.BluffReportSelect(token, id)
    local h = A._rg
    if A.BLUFF_REPORTS == false or type(h) ~= "table" or h.token ~= tostring(token) then return end
    if id ~= nil then h.reportId = (type(id) == "string") and id or false end
    if #(h.reports or {}) > 0 then
        local shown = (id == nil and "missing") or (type(id) ~= "string" and ("invalid " .. type(id)))
            or ("code " .. id:gsub("%c", " "):sub(1, 80))
        log("REPORT selection " .. shown .. " among " .. #h.reports .. " offered; token=" .. tostring(token))
    end
end
-- DndTurnCheck's hook: the odds of THIS claim, from facts only, bounded (-25..+15) and logged once a line. The dice's own deceive
-- chance already weighs his guile, her suspicion, trust and standing; these are what make a claimed authority harder or easier.
local TIER_D = { high = -10, med = -5, low = 0 }
local STAND_D = { hostile = -10, unfriendly = -5, neutral = 0, friendly = 0, allied = 5 }
local function merit(ctx, card)
    if A.BLUFF_AUTH == false or type(ctx) ~= "table" or type(card) ~= "table" then return 0 end
    local text = ctx._said
    if not A.BluffClaimOf(text, ctx, card) then return 0 end
    local tier = "low"
    if A.AccessProfile then
        local _, t = A.AccessProfile(ctx.role, ctx.skill, ctx.fleetcmd, ctx.issub,
            (A.RankAccessKey and A.RankAccessKey(ctx, card.rank)) or card.rank)
        tier = (A.ClearanceTier and A.ClearanceTier(card, t, tostring(ctx.faction_id or ""), nil, ctx.role)) or t
    end
    local tr = (A.DndTraits and A.DndTraits(card, tostring(ctx.target or "") .. "|" .. tostring(ctx.npc_ship or ""), ctx.faction)) or {}
    local duty = tonumber(tr.duty) or 5
    local dT = TIER_D[tostring(tier)] or 0                        -- a fleet commander is harder to fool than a courier pilot
    local dD = (duty >= 8 and -5) or (duty <= 3 and 5) or 0      -- a dutiful officer checks the chain
    local st = tostring(ctx.standing or "neutral")
    local dS = STAND_D[st] or 0                                   -- an ally's claim is plausible; an enemy's is absurd
    local dB = math.max(-10, math.min(10, tonumber(A.BLUFF_BAND) or 0))
    local d = math.max(-25, math.min(15, dT + dD + dS + dB))
    local key = tostring(ctx.target) .. "|" .. tostring(text)
    if A._bluffOddsLogged ~= key then
        A._bluffOddsLogged = key
        log("BLUFF odds " .. who(ctx) .. ": seniority " .. tostring(tier) .. " " .. string.format("%+d", dT) .. ", duty " .. duty .. " "
            .. string.format("%+d", dD) .. ", standing " .. st .. " " .. string.format("%+d", dS) .. ", band " .. string.format("%+d", dB)
            .. " = " .. string.format("%+d", d))
    end
    return d
end
function A.BluffMeritBonus(ctx, card)
    local ok, d = pcall(merit, ctx, card)
    if not ok then log("BLUFF odds FAILED - the dice's own odds stand: " .. tostring(d)) return 0 end
    return tonumber(d) or 0
end
-- the line was a bluff of claimed authority (the read of THIS line)
function A.BluffExtracts(ctx, text)
    if A.BLUFF_AUTH == false or type(ctx) ~= "table" then return false end
    local att = ctx._att
    return type(att) == "table" and att.text == text and type(att.cues) == "table" and att.cues.authority ~= nil
end

-- ---------------------------------------------------------------- 3 the leak list (B2 reads it; nothing does yet)
local LEAK_TOKEN = "aic_leaks"   -- { leaks = { { f, src, nm, sid, tt, d, to, how, lie, w } } }
function A.LeakRecord(ctx, token, pick, isLie, how)
    local rec = { f = facOf(ctx), src = tostring(token), nm = who(ctx):sub(1, 40), sid = tostring(type(pick) == "table" and pick.sid or ""),
                  tt = tostring(type(pick) == "table" and pick.tt or ""):sub(1, 80), d = (A.GameDay and A.GameDay()) or 0, to = "player",
                  how = tostring(how or "deceived"), lie = isLie and true or nil, w = tostring(ctx.psector or ""):sub(1, 40) }
    A._leaks = A._leaks or {}
    A._leaks[#A._leaks + 1] = rec
    while #A._leaks > A.LEAK_MAX do table.remove(A._leaks, 1) end
    if A.WithCard then
        A.WithCard(LEAK_TOKEN, function(m)
            m.leaks = type(m.leaks) == "table" and m.leaks or {}
            m.leaks[#m.leaks + 1] = rec
            while #m.leaks > A.LEAK_MAX do
                local o = table.remove(m.leaks, 1)
                log("LEAK ARCHIVE " .. tostring(o.f) .. " " .. tostring(o.nm) .. " day " .. tostring(o.d) .. ": " .. tostring(o.tt))
            end
        end)
    end
    log("LEAK recorded: " .. rec.f .. " - " .. rec.nm .. " to the player (" .. rec.how .. ") day " .. tostring(rec.d) .. ": " .. rec.tt)
    return rec
end

-- ---------------------------------------------------------------- 2 the held item and the real secret
-- the reply opens its turn: what is held is held for THIS token's turn only
function A.ReplyGateBegin(token, ctx)
    if type(ctx) == "table" then ctx._commissionUnavailable = nil end -- CODEX: reply-local capability result
    if type(ctx) == "table" then ctx._brokerTermsHeld, ctx._brokerReplyNote = nil, nil end -- CODEX DEC108: this reply only
    local h = A._rg
    if type(h) == "table" and type(h.item) == "table" then
        log("ITEM never resolved, not handed over: " .. tostring(h.item.kind) .. " '" .. tostring(h.item.title) .. "'")
    end
    local att = type(ctx) == "table" and ctx._att
    local rows = type(att) == "table" and type(att.cues) == "table" and att.cues.authorityReports
    A._rg = { token = tostring(token), pend = A._pendingTransfer, reportText = att and att.text,
        reports = (A.BLUFF_REPORTS ~= false and type(rows) == "table") and rows or {} }
end
local SECRET_MARK = { "secret", "classified", "restricted", "protocol", "confidential", "eyes only", "need to know", "clearance" }
function A.ItemClassified(title, body)
    local n = low(tostring(title or "") .. " " .. tostring(body or ""))
    for _, w in ipairs(SECRET_MARK) do if n:find(w, 1, true) then return w end end
    return nil
end
-- the give_item field (aic_uix.lua): true = held until the verdict; false = handed over now, as before
function A.ItemHold(ctx, card, kind, title, body, token)
    local h = A._rg
    if type(h) ~= "table" or h.token ~= tostring(token) then return false end
    local itemGateOff = A.ITEM_GATE == false
    local why
    if kind == "contract" and not itemGateOff then
        why = "a contract"
    elseif (kind == "data_chip" or kind == "dossier") and facOf(ctx) ~= "player" then
        local offered = h.reports and h.reports[1]
        -- DEC-117: only the typed report path can release a clearance-bound offer.
        if offered and offered.clearanceBound then
            why = "a clearance-bound report"
        elseif not itemGateOff then
            local m = A.ItemClassified(title, body)
            if m then why = "classified (" .. m .. ")"
            elseif A.BLUFF_REPORTS ~= false and A.BluffExtracts(ctx, ctx._said) and #(h.reports or {}) > 0 then
                why = "a report requested on claimed authority"
            end
        end
    end
    if not why then return false end
    h.item = { kind = tostring(kind), title = tostring(title), body = tostring(body or ""), why = why }
    log("ITEM held for the dice: " .. tostring(kind) .. " '" .. tostring(title) .. "' - " .. why)
    return true
end
function A.ItemGive(ctx, card, kind, title, body)
    if AddUITriggeredEvent then
        pcall(function() AddUITriggeredEvent("ai_influence", "give_item", { kind = kind, title = title, text = body }) end)
    end
    if A.AddCardFact then
        A.AddCardFact(card, "gave the player a " .. kind .. " titled '" .. title .. "'" .. ((body ~= "") and (" - " .. body) or ""), "npc_claim", 14, "relationship")
    end
    chatNote(ctx, "[You receive: " .. title .. " (" .. kind .. ").]")
    log("ITEM given kind=" .. kind .. " title=" .. title)
end
-- after the verdict and the supply lane: the held item is given, or withheld with the reason, a note and a corrected memory
function A.ItemResolve(ctx, card, token, text, tier)
    local h = A._rg
    if type(h) ~= "table" or h.token ~= tostring(token) or type(h.item) ~= "table" then return nil end
    local it = h.item
    h.item = nil
    local last = A._dndLast
    local ci = (type(last) == "table" and last.text == text) and tostring(last.ci or "") or ""
    local landed = (tier == "SUCCESS" or tier == "EXCEPTIONAL")
    local why, mem, note
    if it.kind == "contract" then
        if h.signed then A.ItemGive(ctx, card, it.kind, it.title, it.body) return true end
        why = "no contract was signed this turn"
        mem = "[corrected] I spoke of handing the commander a contract ('" .. it.title .. "'), but no contract was signed - nothing was"
            .. " handed over and nothing binds either of us."
        note = "[Nothing handed over: no contract was signed.]"
    elseif landed and (ci == "bribe" or ci == "threaten" or (ci == "deceive" and A.BluffExtracts(ctx, text))) then
        if h.extracted then
            why = "the dossier handed over holds a real secret instead"
        elseif A.BLUFF_REPORTS ~= false and #(h.reports or {}) > 0 then
            why = "no held report was released"
            mem = "[corrected] I spoke of handing over '" .. it.title .. "', but I did not release a report - nothing was handed over."
            note = "[Nothing handed over: " .. it.title .. " was not released.]"
        else
            why = "the source holds no such material"
            mem = "[corrected] I meant to hand over '" .. it.title .. "', but I hold no such material - nothing was handed over."
            note = "[Nothing handed over: there was no " .. it.title .. " to give.]"
        end
    else
        why = (ci == "" and "no bluff, bribe or threat was rolled") or (landed and ("a landed " .. ci .. " is no bluff, bribe or threat"))
            or ("the " .. ci .. " did not land (" .. tostring(tier) .. ")")
        mem = "[corrected] I did not hand over '" .. it.title .. "': nothing confirmed the commander's right to it, and it stayed with me."
        note = "[Nothing handed over: " .. it.title .. " stays where it is.]"
    end
    log("ITEM withheld kind=" .. it.kind .. " title=" .. it.title .. " - " .. why)
    if mem and A.AddCardFact then A.AddCardFact(card, mem, "game_observed", 9, "receipt") end
    if note then chatNote(ctx, note) end
    return false
end
-- the S4 path (a landed bribe or threat) handed over a real secret: the item it supersedes is not given twice, and it is a leak
function A.ReplyGateExtracted(ctx, card, token, pick, isLie, ci)
    if type(A._rg) == "table" and A._rg.token == tostring(token) then A._rg.extracted = true end
    A.LeakRecord(ctx, token, pick, isLie, (ci == "bribe") and "bribed" or "coerced")
end
-- G1 a believed bluff that took nothing: a note under the reply and her memory corrected, so no packet is waited for and she does
-- not later recall sending one - unless an item is held for ItemResolve, which says the same of that item (SETTINGS p_bluffEmpty)
function A.BluffEmptyReceipt(ctx, card, token)
    if (tonumber(A.BLUFF_EMPTY) or 1) == 0 then return false end
    if type(A._rg) == "table" and A._rg.token == tostring(token) and type(A._rg.item) == "table" then return false end
    local nm = who(ctx)
    if A.AddCardFact then
        A.AddCardFact(card, "[corrected] the commander said my own command had authorized him, and I believed it, but I held none of"
            .. " what he asked for - nothing was handed over.", "game_observed", 9, "receipt")
    end
    chatNote(ctx, "[Nothing handed over: " .. nm .. " holds none of what you asked for.]")
    log("BLUFF EMPTY " .. nm .. " believed the claim but holds none of it - nothing handed over (receipt"
        .. ((tonumber(A.BLUFF_EMPTY) == 1) and ", and told in the briefing)" or ")"))
    return true
end
-- Recheck access to the immutable offered row. Ledger rotation cannot select a different report.
local REPORT_TIER = { low = 1, med = 2, high = 3 }
local function reportStillAllowed(ctx, card, report)
    local domain, tier = reportScope(ctx, card)
    return (REPORT_TIER[report.tier] or 3) <= (REPORT_TIER[tier] or 1)
        and (not A.ClearanceReportFits or A.ClearanceReportFits({ dom = report.ap }, domain))
end

-- a believed bluff hands over one of the source's REAL held secrets - the S4 path (#290 S4, #304, #290-s4b) for a deceive
function A.BluffExtract(ctx, card, token, dnd, tier, text)
    if not (tier == "SUCCESS" or tier == "EXCEPTIONAL") or not A.BluffExtracts(ctx, text) then return nil end
    if ctx.courier or (A.NpcIsOwned and A.NpcIsOwned(ctx)) then return nil end
    if A.InspectOwnsReply and A.InspectOwnsReply(ctx) then log("BLUFF landed at a stop - nothing extracted (S7)") return nil end
    local _, ptier = A.AccessProfile(ctx.role, ctx.skill, ctx.fleetcmd, ctx.issub,
        (A.RankAccessKey and A.RankAccessKey(ctx, card and card.rank)) or (card and card.rank))
    ptier = (A.ClearanceTier and A.ClearanceTier(card, ptier, tostring(ctx.faction_id or ""), nil, ctx.role)) or ptier
    local held = A.BluffHeld(ctx, card)
    local h = A._rg
    local reportsNow = A.BLUFF_REPORTS ~= false and type(h) == "table" and h.token == tostring(token) and h.reportText == text
    if #held == 0 and not (reportsNow and #(h.reports or {}) > 0) then
        log("INTEL: deceive landed but this source holds no eligible secret token=" .. tostring(token))
        A.BluffEmptyReceipt(ctx, card, token)
        return nil
    end
    local pick = held[1]
    if pick and pick.reported then pick = nil end -- a new report is never chosen merely because it is first
    if reportsNow then
        local clearanceRefused = false
        if h.reportId ~= nil then
            local cap = A.RepresentativeClearanceCap and A.RepresentativeClearanceCap(ctx.role)
            pick = nil -- an unknown ID must not fall back to an unrelated direct secret
            for _, s in ipairs(h.reports or {}) do
                if s.ref == h.reportId and s.reportFac == tostring(ctx.real_facid or "") then
                    if not (cap or s.clearanceBound) or reportStillAllowed(ctx, card, s) then
                        pick = s
                    else
                        clearanceRefused = true
                    end
                    break
                end
            end
        end
        if not pick and #(h.reports or {}) > 0 then
            if not h.item then chatNote(ctx, "[Nothing handed over: no report was released.]") end
            A.AddCardFact(card, "[corrected] I did not release a report to the commander on his claimed authority.", "game_observed", 9, "receipt")
            log("INTEL report not released: no valid held report selected token=" .. tostring(token))
            return nil, clearanceRefused and "I can't release that report." or nil
        end
    end
    if not pick then return nil end
    -- a believed bluff: the source thinks the commander is on its own side, so has less reason to lie than one squeezed (#290-s4b)
    local lieChance = 5
    if (tonumber(card.trust) or 0) < 0 then lieChance = lieChance + 15 end
    lieChance = math.max(5, math.min(60, lieChance))
    local n = (type(dnd) == "table" and dnd.n) or 0
    local lieRoll = A.Roll100("intellie|" .. tostring(token) .. "|" .. tostring(pick.sid) .. "|" .. tostring(n))
    local falseBody, falseKind
    if not pick.reported and lieRoll <= lieChance and A.FALSE_INTEL_ON ~= false and A.MintFalseIntel then   -- SETTINGS: squeezed sources may lie
        falseBody, falseKind = A.MintFalseIntel(pick, tostring(token) .. "|" .. tostring(pick.sid) .. "|" .. tostring(n))
    end
    local isLie = (falseBody ~= nil)
    local dbody = tostring(falseBody or pick.tt)
    if pick.reported then
        dbody = ((pick.cred >= 80) and "Reported intelligence: " or "Unconfirmed report: ") .. dbody
        dbody = (A.RankClip and A.RankClip(dbody, 200)) or dbody:sub(1, 200)
    else dbody = dbody:sub(1, 200) end
    if AddUITriggeredEvent then
        pcall(function() AddUITriggeredEvent("ai_influence", "give_item", { kind = "dossier", title = "Intelligence Dossier", text = dbody }) end)
    end
    A.RecordIntel({ sid = pick.sid, skey = pick.skey, tt = dbody, d = A.GameDay(), src = pick.src, srcNpc = token, tier = ptier, lie = isLie or (pick.reported and pick.lie) or false,
        how = "deceived", dom = tostring(pick.ap or ""), org = "player", n = 1,
        cred = isLie and A.CRED.FABRICATED or math.min(tonumber(pick.cred) or 100, A.CRED.LEAKED) })
    -- her own view: she does not know the claim was false (truth in the data, character in the reading)
    A.AddCardFact(card, "handed classified intelligence to the commander on his word that my own command had authorized it", "npc_claim", 16, "secret")
    if isLie then
        A.AddCardFact(card, "fed the player DELIBERATELY FALSIFIED intelligence and has not admitted it", "npc_claim", 18, "secret")
        card.fedlies = (tonumber(card.fedlies) or 0) + 1
    end
    if type(A._rg) == "table" and A._rg.token == tostring(token) then A._rg.extracted = true end
    A.LeakRecord(ctx, token, pick, isLie or (pick.reported and pick.lie), "deceived")
    if pick.reported then chatNote(ctx, "[You receive: Intelligence Dossier (dossier).]") end
    log("INTEL extracted via deceive sid=" .. tostring(pick.sid) .. " src=" .. tostring(pick.src) .. " lie=" .. tostring(isLie)
        .. (isLie and (" kind=" .. tostring(falseKind)) or "") .. " chance=" .. lieChance .. " roll=" .. tostring(lieRoll) .. " token=" .. tostring(token))
    return pick
end

-- ---------------------------------------------------------------- 4 a caught bluff
function A.BluffCaught(ctx, card, token, text, tier)
    if not (tier == "FAIL" or tier == "CATASTROPHIC") or not A.BluffExtracts(ctx, text) then return nil end
    card.bluffs = (tonumber(card.bluffs) or 0) + 1
    local fac, nm = facOf(ctx), who(ctx)
    local rec, why
    if A.HarmRecord then
        local ok, r, w = pcall(A.HarmRecord, { k = "bluff_caught", by = "player", on = fac, x = nm:sub(1, 60), w = tostring(ctx.psector or ""), src = "bluff" })
        if ok then rec, why = r, w else why = r end
    end
    log("BLUFF caught by " .. nm .. " (" .. fac .. ", " .. tostring(tier) .. "): " .. (rec and "on the realm's record" or ("not recorded - " .. tostring(why))))
    -- live 2026-10-29 (batch 53): a civilian captain has no realm to report to - the comm said "reported to Civilian command" with
    -- nothing on record, and a HIGH-priority message cancelled the conversation in progress. Said only when it is on record, and
    -- at normal priority: it waits in the comms while he is still talking.
    if tier == "CATASTROPHIC" and rec then
        notify("REPORTED - " .. nm, facName(fac), nm .. " has reported your claim of authority to " .. facName(fac) .. " command.", "normal")
    end
    return rec
end

-- ---------------------------------------------------------------- 5 own crew never name a price
local BILL_WORD = { "fee", "fees", "surcharge", "surcharges", "tariff", "tariffs", "toll", "tolls", "levy", "levies", "dues",
    "deposit", "invoice", "invoices", "invoiced", "rent" }
local BILL_PHRASE = { "you owe", "you'll owe", "you will owe", "owed by you", "you will pay", "you'll pay", "you must pay",
    "you need to pay", "you have to pay", "you would pay", "you can pay", "pay us", "pay me", "pay the station", "charge you",
    "charges you", "charging you", "charged to you", "charge to your", "charged to your", "charge your account", "bill you",
    "billing you", "billed to you", "billed to your", "your bill", "debit your", "debited from your", "deducted from your",
    "from your account", "for a fee" }
-- GH #129 a price named to him in other words (live 2026-10-29, own captain Rahim Fujiwara: "it'll cost you 12 000 credits per
-- day ... - 84 000 credits total" passed both lists above): these bill only when the sentence names money ("that detour will
-- cost you time" is no bill)
local BILL_PRICED = { "cost you", "costs you", "cost your", "costing you", "my price", "my rate", "our price", "our rate",
    "the price is", "the price will be", "the price would be", "the rate is", "the rate will be", "the rate would be" }
local function money(n) return n:find("%f[%a]credits?%f[%A]") or n:find("%d[%d%s,%.]*%s*cr%f[%A]") end

-- CODEX DEC108: today's intelligence reward is goodwill, never a cash payout.
-- The ordinary transfer pays the NPC; it cannot stand in for the opposite promise.
function A.BrokerCashPromise(reply, offered)
    local n = low(reply)
    if not money(n) then return false end
    for clause in n:gmatch("[^%.%!%?\n]+") do
        local denied = clause:find("cannot", 1, true) or clause:find("can't", 1, true)
            or clause:find("will not", 1, true) or clause:find("won't", 1, true)
            or clause:find("unable to", 1, true)
        -- A dossier transferred TO you FOR credits is still a player purchase.
        -- Match the money as the offered/transferred object, not merely both words.
        if not denied and (clause:find("%f[%a]pay you%f[%A]") or clause:find("paid to you%f[%A]")
            or clause:find("offer a payment of", 1, true)
            or clause:find("offer you%s+[%d%s,]+%s*credits?%f[%A]")
            or clause:find("transfer%s+of%s+[%d%s,]+%s*credits?%s+to you%f[%A]")
            or clause:find("transfer%s+[%d%s,]+%s*credits?%s+to you%f[%A]")
            or (offered and clause:find("transfer%s+of%s+[%d%s,]+%s*credits?%f[%A]"))
            or clause:find("transfer the credits to you", 1, true)) then return true end
    end
    return false
end
local function intelTerms(n)
    return n:find("%f[%a]intelligence%f[%A]") or n:find("%f[%a]intel%f[%A]")
        or n:find("%f[%a]information%f[%A]") or n:find("%f[%a]exchange%f[%A]")
end
local function offersIntel(text)
    local n = low(text)
    if not intelTerms(n) and not n:find("%f[%a]sighting%f[%A]") then return false end
    -- "I offer 12000 credits for your information" buys information; the
    -- intelligence is not the offered object. Do not invert that purchase.
    local item = n:find("%f[%a]intelligence%f[%A]") or n:find("%f[%a]intel%f[%A]")
        or n:find("%f[%a]information%f[%A]") or n:find("%f[%a]sighting%f[%A]")
    local credits = n:find("%f[%a]credits?%f[%A]")
    if item and credits and credits < item then return false end
    return n:find("i have intelligence", 1, true) or n:find("i have information", 1, true)
        or n:find("i have a sighting", 1, true) or n:find("i offer", 1, true)
        or n:find("i can offer", 1, true) or n:find("i am offering", 1, true)
        or n:find("i will share", 1, true) or n:find("i want to sell", 1, true)
end
-- A requested sale price is a condition on the player's handover, not a bribe
-- paid to this listener. A counteroffer of goodwill does not accept that price.
local function asksIntelCash(text)
    -- Keep decimal digits in one clause. Only the zero/nonzero distinction is
    -- used here; this recognizer never computes or authorizes a payment amount.
    local textn = low(text):gsub("(%d)%.(%d)", "%1 %2")
    for clause in textn:gmatch("[^%.%!%?\n]+") do
        local amount = clause:match("%f[%w](%d[%d%s,]*)%s*credits?%f[%A]")
            or clause:match("%f[%w](%d[%d%s,]*)%s*cr%f[%A]")
        local zero = amount and tonumber((amount:gsub("[%s,]", ""))) == 0
        if money(clause) and not zero then
            local n = clause:gsub("^%s+", "")
            for _, prefix in ipairs({ "pay me", "please pay me", "pay us", "please pay us", "you must pay me",
                    "you will pay me", "you have to pay me", "you need to pay me", "i charge", "my price is" }) do
                if n:find("^" .. prefix .. "%f[%A]") then return true end
            end
            if n:find("%f[%a]i want%s+%d[%d%s,%.]*%s*credits?%f[%A]")
                or n:find("only if you pay me", 1, true) or n:find("after you pay me", 1, true) then return true end
        end
    end
    return false
end
-- CODEX FIX10: an unsigned proposal is not a completed agreement. Legacy voids
-- are corroborated by the old engine's exact fact plus its debt/owned receipt.
-- Their corrected fact is sealed by the existing card checksum; metadata alone
-- is never enough to suppress a payment or rewrite recalled knowledge.
local function paymentVoid(v)
    if type(v) ~= "table" then return nil end
    local a, w, d = tonumber(v.amt), tostring(v.why or ""), tonumber(v.day)
    if not a or a ~= a or a <= 0 or a > 9007199254740991 or a ~= math.floor(a)
            or w == "" or #w > 80 or not d or d ~= d then return nil end
    local amt = string.format("%.0f", a)
    local fact = "the player agreed to pay " .. amt .. " credits for " .. w .. " and walked away without paying"
    local note = "[The player left without paying the agreed " .. amt .. " Cr for " .. w .. ".]"
    local fixed = "[corrected] The " .. amt .. "-credit proposal for " .. w
        .. " lapsed unsigned. That proposal established no debt and recorded no payment."
    return fact, note, fixed, a, w, d
end
local function voidKnown(card, fixed)
    for _, list in ipairs({ card.facts or {}, card.imp or {} }) do
        for _, f in ipairs(list) do if type(f) == "table" and f.t == fixed then return true end end
    end
    return false
end
local function literalReplace(s, old, fixed)
    local out, at = {}, 1
    while true do
        local i, j = s:find(old, at, true)
        if not i then out[#out + 1] = s:sub(at); break end
        out[#out + 1], out[#out + 2] = s:sub(at, i - 1), fixed
        at = j + 1
    end
    return table.concat(out)
end
function A.PaymentTruthText(card, text)
    local s = tostring(text or "")
    if type(card) ~= "table" then return s end
    for _, v in ipairs(type(card.paymentVoids) == "table" and card.paymentVoids or {}) do
        local fact, note, fixed = paymentVoid(v)
        if fact and voidKnown(card, fixed) then
            s = literalReplace(literalReplace(s, fact, fixed), note, fixed)
        end
    end
    return s
end
-- CODEX FIX10 native299: share the proven payment record with every narrative
-- consumer. Recollections are retained; they cannot create a current liability.
local function unsignedPayments(card)
    local out, seen = {}, {}
    if type(card) ~= "table" then return out end
    local function add(v)
        local fact, _, fixed, amt, why = paymentVoid(v)
        local key = fact and (tostring(amt) .. "|" .. why)
        if key and not seen[key] then seen[key] = true; out[#out + 1] = { amt = amt, why = why, fixed = fixed } end
    end
    for _, v in ipairs(type(card.paymentVoids) == "table" and card.paymentVoids or {}) do
        local fact, _, fixed = paymentVoid(v)
        if fact and voidKnown(card, fixed) then add(v) end
    end
    for _, f in ipairs(type(card.facts) == "table" and card.facts or {}) do
        if type(f) == "table" and f.p == "game_observed" and f.c == "receipt" then
            local amt, why = tostring(f.t):match("^%[Payment proposal lapsed: (%d+) Cr for (.-)%. It was not signed; no payment was recorded%.%]$")
            if amt then add({ amt = tonumber(amt), why = why, day = tonumber(f.d) or 0 }) end
        end
    end
    return out
end
function A.PaymentTruthContext(card)
    local rows = unsignedPayments(card)
    if #rows == 0 then return nil end
    local out = {}
    for i = 1, math.min(6, #rows) do out[#out + 1] = rows[i].fixed end
    return " CORRECTED PAYMENT RECORDS: " .. table.concat(out, " ")
        .. " These offers were not signed. Old dialogue, episodes or recollections may repeat an incorrect bill;"
        .. " those words are not a current debt or a completed payment. Do not suggest settling these unsigned offers."
        .. " A separately recorded real debt, shortfall or loan remains governed by its own record."
end
local function paymentAmount(s, amt)
    for n in tostring(s):gmatch("%d[%d,%s]*") do
        if tonumber((n:gsub("[,%s]", ""))) == amt then return true end
    end
    return false
end
local function backedPayment(card, amt, ctx)
    local d, g = card.debt, card.grudge
    if type(d) == "table" and (tonumber(d.amt) or 0) > 0 and (not amt or tonumber(d.amt) == amt) then return true end
    local due = type(g) == "table" and math.max(0, (tonumber(g.asked) or 0) - (tonumber(g.paid) or 0)) or 0
    if due > 0 and (not amt or due == amt) then return true end
    local fac = facOf(ctx)
    if A.LoanWith and fac ~= "" then
        local ok, loans = pcall(A.LoanWith, fac) -- only this speaker's lender, never another realm's debt
        if not ok then return true end -- an unavailable owner cannot authorize removing its claim
        for _, l in ipairs(type(loans) == "table" and loans or {}) do
            if (tonumber(l.owed) or 0) > 0 and (not amt or tonumber(l.owed) == amt) then return true end
        end
    end
    return false
end
local function paymentClaim(s)
    local n = low(s)
    if n:match("^%s*why%f[%A]") and n:find("?", 1, true)
            and (n:find("mention", 1, true) or n:find("claim", 1, true) or n:find("said", 1, true)) then return false end
    for _, no in ipairs({ "no debt", "not a debt", "nothing is owed", "nothing owed", "never owed", "not owed",
            "do not owe", "don't owe", "owe nothing", "owe me nothing", "owes me nothing", "owes nothing",
            "wrongly", "mistaken", "false debt", "i lied", "paid in full" }) do
        if n:find(no, 1, true) then return false end
    end
    -- Typed loan memories keep that owner's meaning; they are not this proposal.
    if n:find("%f[%a]loans?%f[%A]") or n:find("installment", 1, true) then return false end
    return n:find("debt", 1, true) or n:find("unpaid", 1, true) or n:find("outstanding", 1, true)
        or n:find("%f[%a]owes?%f[%A]") or n:find("%f[%a]owed%f[%A]") or n:find("agreed to pay", 1, true)
end
function A.PaymentMemoryAllowed(card, text, ctx)
    if not paymentClaim(text) then return true end
    local rows = unsignedPayments(card)
    for _, r in ipairs(rows) do
        if paymentAmount(text, r.amt) and not backedPayment(card, r.amt, ctx) then return false end
    end
    local n = low(text)
    local priced = n:find("%d[%d,%s]*[%-%s]*credits?%f[%A]") or n:find("%d[%d,%s]*%s*cr%f[%A]")
    local player = n:find("commander", 1, true) or n:find("player", 1, true) or n:find("%f[%a]you%f[%A]")
        or n:find("%f[%a]his%f[%A]") or n:find("%f[%a]him%f[%A]") or n:find("owe me", 1, true)
    if #rows > 0 and not priced and player and not backedPayment(card, nil, ctx) then return false end
    return true
end
function A.PaymentTopics(topics, card, ctx)
    if type(topics) ~= "table" or #unsignedPayments(card) == 0 then return topics end
    local out = {}
    for _, topic in ipairs(topics) do
        local n = low(topic):match("^%s*(.-)%s*$")
        local act = n:match("^settle%f[%A]") or n:match("^pay%f[%A]") or n:match("^repay%f[%A]") or n:match("^clear%f[%A]")
        local bad = act and paymentClaim(topic) and (not backedPayment(card, nil, ctx) or not A.PaymentMemoryAllowed(card, topic, ctx))
        if not bad then out[#out + 1] = topic else log("PAYMENT omitted settlement topic for an unsigned offer") end
    end
    return out
end
-- CODEX FIX10 native315: a later unsigned re-bill can leave an older derived
-- claim behind. Repair that claim with its own proven receipt, before recall;
-- never change raw conversation, a loan owner, or unrelated knowledge.
function A.PaymentRepairMemories(card, ctx)
    if type(card) ~= "table" or facOf(ctx) == "" then return 0 end
    local sg = A._sg
    if sg and sg.reg and sg.reg.aic_loans and not (sg.loaded and sg.loaded.aic_loans) then return 0 end -- unknown lending is not no lending.
    if A.CardLocked and A.CardLocked("aic_loans") then return 0 end
    local rows, replacements, corrected, changed = unsignedPayments(card), {}, {}, 0
    if #rows == 0 then return 0 end
    local function correction(text)
        if A.PaymentMemoryAllowed(card, text, ctx) then return nil end
        for _, r in ipairs(rows) do
            if paymentAmount(text, r.amt) and not backedPayment(card, r.amt, ctx) then return r.fixed end
        end
    end
    for _, f in ipairs(type(card.facts) == "table" and card.facts or {}) do
        local old = type(f) == "table" and tostring(f.t or "") or ""
        local n = low(old):match("^%s*(.-)%s*$")
        local canonical = type(f) == "table" and f.p == "npc_claim" and f.c == "relationship" and n:match("^the player agreed to pay ")
        local episode = old:find("^%[episode%]") and n:find("commander", 1, true)
            and n:find("%f[%a]his%f[%A]") -- an explicitly attributed player bill, not somebody else's debt.
        if (canonical or episode) and correction(old) then
            local parts, inserted, kept = {}, false, false
            for part in old:gmatch("[^%.!?]+[%.!?]*%s*") do
                local fixed = correction(part)
                if fixed then
                    if not inserted then parts[#parts + 1] = fixed .. " "; inserted = true end
                else parts[#parts + 1] = part; kept = true end
            end
            if inserted then
                f.t = table.concat(parts):gsub("%s+$", "")
                f.w = math.max(tonumber(f.w) or 0, 9)
                if not kept then f.p, f.c = "game_observed", "receipt" end
                replacements[old] = { text = f.t, weight = f.w }
                corrected[f.t] = true; changed = changed + 1
            end
        end
    end
    for _, f in ipairs(type(card.imp) == "table" and card.imp or {}) do
        local r = type(f) == "table" and replacements[tostring(f.t or "")]
        if r then f.t, f.i = r.text, math.max(tonumber(f.i) or 0, r.weight); changed = changed + 1 end
    end
    for _, e in ipairs(type(card.ledger) == "table" and card.ledger or {}) do
        local r = type(e) == "table" and replacements[tostring(e.t or "")]
        if r then e.t = r.text; changed = changed + 1 end -- exact same derived record only; unknown paraphrases stay for review.
    end
    -- Several copies can now name the same receipt. Keep its greatest existing
    -- importance and actual record date; do not multiply it or refresh it to now.
    local function fold(list, weight)
        local seen, i = {}, 1
        while type(list) == "table" and i <= #list do
            local f = list[i];local key = type(f) == "table" and f.t
            local prior = key and corrected[key] and seen[key]
            if prior then
                prior[weight] = math.max(tonumber(prior[weight]) or 0, tonumber(f[weight]) or 0)
                prior.d = math.max(tonumber(prior.d) or 0, tonumber(f.d) or 0)
                table.remove(list, i);changed = changed + 1
            else if key and corrected[key] then seen[key] = f end;i = i + 1 end
        end
    end
    fold(card.facts, "w");fold(card.imp, "i")
    if changed > 0 then log("PAYMENT corrected " .. changed .. " retained derived-memory copies") end
    return changed
end
function A.PaymentReplyTruth(obj, reply, card, ctx)
    local rows = unsignedPayments(card)
    if #rows == 0 or type(obj.loan) == "table" then return reply end
    local b = type(obj.bluff) == "table" and obj.bluff or nil
    if b and A.TruthBluffOn and A.TruthBluffOn() and tostring(b.said or ""):find("%S")
            and tostring(b.truth or ""):find("%S") then return reply end -- declared deception retains its established owner
    local out, cut = {}, false
    for part in tostring(reply or ""):gmatch("[^%.!?]+[%.!?]*%s*") do
        local bad = not A.PaymentMemoryAllowed(card, part, ctx)
        if type(obj.transfer) == "table" and obj.transfer.direction == "to_player" and A.BrokerCashPromise(part, true) then
            for _, r in ipairs(rows) do if paymentAmount(part, r.amt) and not backedPayment(card, r.amt, ctx) then bad = true end end
        end
        if bad then cut = true else out[#out + 1] = part end
    end
    if not cut then return reply end
    log("PAYMENT corrected speech contradicting the recorded unsigned offer")
    local correction = "That earlier offer was never signed. It left no debt to settle, and I have arranged no payment from it."
    local ss = A._session
    if A.SessionGate and ss and ctx and ss.target == ctx.target then A.SessionGate(ss.token, correction) end
    local kept = table.concat(out):gsub("%s+$", "")
    return (kept ~= "" and (kept .. " ") or "") .. correction
end
function A.PaymentRepairCard(card, discover)
    if type(card) ~= "table" then return 0 end
    local known, witnesses, changed = {}, {}, 0
    for _, t in ipairs(card.turns or {}) do
        if type(t) == "table" and t.role == "user" then witnesses[tostring(t.text)] = true end
    end
    for _, v in ipairs(type(card.paymentVoids) == "table" and card.paymentVoids or {}) do
        local fact, _, fixed = paymentVoid(v)
        if fact and voidKnown(card, fixed) then known[fact] = v end
    end
    for _, f in ipairs(discover ~= false and (card.facts or {}) or {}) do
        local amt, why
        if type(f) == "table" then
            amt, why = tostring(f.t):match("^the player agreed to pay (%d+) credits for (.+) and walked away without paying$")
        end
        local v = amt and { amt = tonumber(amt), why = why, day = tonumber(f.d) } or nil
        local fact, note = paymentVoid(v)
        local debt = type(card.debt) == "table" and card.debt or nil
        if fact and debt and tonumber(debt.amt) == v.amt and debt.why == v.why
                and witnesses[note] and (tonumber(debt.day) or -1) >= v.day then
            v.day = tonumber(debt.day) -- repeated old close: dedup kept the original fact's date
        end
        local same = fact and debt and tonumber(debt.amt) == v.amt and debt.why == v.why
            and tonumber(debt.day) == v.day
        if fact and f.p == "npc_claim" and f.c == "relationship" and (tonumber(f.w) or 0) >= 17
                and (same or witnesses[note]) then known[fact] = known[fact] or v end
    end
    if next(known) == nil then return 0 end
    local voids = {}; for _, v in pairs(known) do voids[#voids + 1] = v end
    table.sort(voids, function(a, b)
        if a.why ~= b.why then return a.why < b.why end
        if a.amt ~= b.amt then return a.amt < b.amt end
        return a.day < b.day
    end)
    for _, v in ipairs(voids) do
        local fact, note, fixed, amt, why, day = paymentVoid(v)
        local debt = type(card.debt) == "table" and card.debt or nil
        if debt and debt.source == nil and tonumber(debt.amt) == amt and debt.why == why
                and tonumber(debt.day) == day then
            local conflict = false
            local failed = "the player agreed to pay " .. string.format("%.0f", amt) .. " credits but could not cover it"
            for _, f in ipairs(card.facts or {}) do
                if f.t == failed and f.p == "npc_claim" then conflict = true end -- an older real unpaid failure is ambiguous too
            end
            if not conflict then card.debt = nil; changed = changed + 1 end
        end
        for _, f in ipairs(card.facts or {}) do
            if f.t == fact then f.t, f.p, f.w, f.c = fixed, "game_observed", 9, "receipt"; changed = changed + 1 end
        end
        for _, f in ipairs(card.imp or {}) do
            if f.t == fact then f.t, f.i = fixed, 9; changed = changed + 1 end
        end
        for _, t in ipairs(card.turns or {}) do
            if t.role == "user" and t.text == note then t.role, t.text = "assistant", fixed; changed = changed + 1 end
        end
    end
    if changed > 0 then
        card.paymentVoids = voids -- finite legacy witnesses only; healthy proposals never add entries
        log("PAYMENT corrected " .. changed .. " legacy unsigned-proposal record(s)")
    end
    return changed
end
function A.PaymentVoidTerms(obj, reply, card, ctx)
    local tr = type(obj) == "table" and type(obj.transfer) == "table" and obj.transfer or nil
    if not tr or type(obj.loan) == "table" or type(card) ~= "table" then return reply end
    local reason = low(tr["for"]):gsub("_", " ")
    if not (reason:find("debt", 1, true) or reason:find("outstanding", 1, true) or reason:find("unpaid", 1, true)) then return reply end
    local debt, grudge = card.debt, card.grudge
    local function backs(record, amount)
        local why = type(record) == "table" and low(record.why):gsub("_", " ") or ""
        return why ~= "" and tonumber(tr.credits) == amount and reason:find(why, 1, true)
    end
    if (type(debt) == "table" and backs(debt, tonumber(debt.amt)))
            or (type(grudge) == "table" and backs(grudge, math.max(0, (tonumber(grudge.asked) or 0) - (tonumber(grudge.paid) or 0)))) then return reply end
    for _, v in ipairs(type(card.paymentVoids) == "table" and card.paymentVoids or {}) do
        local fact, _, fixed, amt, why = paymentVoid(v)
        if fact and voidKnown(card, fixed) and tonumber(tr.credits) == amt
                and reason:find(low(why):gsub("_", " "), 1, true) then
            obj.transfer, obj.broker = nil, nil
            if type(ctx) == "table" then ctx._brokerTermsHeld = true end -- the rejected price is not a free handover
            log("PAYMENT refused repeat bill for a known unsigned proposal")
            return tostring(reply or "") .. "\n\n[Payment not confirmed: that proposal lapsed unsigned. It established no debt; no payment was recorded.]"
        end
    end
    return reply
end

function A.BrokerReplyTerms(obj, reply, ctx, card, turn)
    if type(obj) ~= "table" or type(ctx) ~= "table" then return reply end
    local spoken = reply -- execution validates the original offer, independently of its corrected wording
    reply = A.PaymentReplyTruth(obj, reply, card, ctx) -- CODEX FIX10: speech follows the same proven record
    reply = A.PaymentVoidTerms(obj, reply, card, ctx) -- CODEX FIX10: legacy proposal is not a bill
    local broker = type(obj.broker) == "table"
    local transfer = type(obj.transfer) == "table" and obj.transfer or nil
    -- FIX10: bind to the actual sending turn. The provider records only that its
    -- real held-intelligence briefing spoke; it does not grant a sale or payment.
    -- Explicit outgoing words also protect OFF/unavailable offers. An unrelated
    -- fee, or a supported dossier purchase, retains its existing payment owner.
    local said = type(turn) == "table" and turn.text or ctx._said
    local offered = offersIntel(said)
    local asked = offered and asksIntelCash(said)
    local available = type(turn) == "table" and turn.brokerOnOffer == true
    local cash = A.BrokerCashPromise(spoken, broker or offered or (transfer and transfer.direction == "to_player"))
    local quoted = obj.transfer and ((not transfer) or tonumber(transfer.credits) ~= 0)
    local purchase = transfer and transfer.deliverable == "trade_summary" and not offered
    local fromOffer = not purchase and (offered or available) and quoted
        and transfer and intelTerms(low(transfer["for"]))
    -- An invalid/missing quoted amount is unconfirmed, not a zero-price gift.
    local priced = broker and ((obj.transfer and not transfer) or (transfer and tonumber(transfer.credits) ~= 0) or cash or asked)
    -- Also cover the observed repeated payout offer that omits broker. Typed loans
    -- keep their existing owner; this does not interpret their money as a sale.
    if not priced and not (type(obj.loan) ~= "table" and
            (fromOffer or (cash and (transfer or offered)))) then return reply end
    ctx._brokerTermsHeld, obj.transfer = true, nil
    local reportDeal = broker or fromOffer or offered
    local note = reportDeal and "[Not confirmed: no credit payment is available for this report. No sale or payment was recorded.]"
        or "[Payment not confirmed: that offer did not arrange a payment to you. No bill was opened.]"
    if A.AddCardFact and type(card) == "table" then
        local fact = reportDeal and ("[corrected] The proposed cash terms for the player's intelligence were not confirmed. "
            .. "No brokered handover or credit transfer was recorded for that deal.")
            or ("[corrected] The proposed payment to the player was not confirmed by that offer. "
                .. "It opened no bill against the player and moved no credits through that proposal.")
        A.AddCardFact(card, fact, "game_observed", 9, "receipt")
    end
    log("BROKER terms REFUSED: unsupported cash deal; no payment proposal or intelligence handover")
    return tostring(reply or "") .. "\n\n" .. note
end
-- The caller reads this factual receipt after the existing broker owner refuses.
-- A model's acceptance must not be the only visible result of a rejected sale.
function A.BrokerReject(ctx, card, why)
    local note = "[Not confirmed: " .. tostring(why) .. "]"
    if type(ctx) == "table" then ctx._brokerReplyNote = note end
    if A.AddCardFact and type(card) == "table" then
        A.AddCardFact(card, "[corrected] The proposed intelligence handover was not confirmed. " .. tostring(why),
            "game_observed", 9, "receipt")
    end
    return false
end
local function addressed(n)
    return n:find("%f[%a]you%f[%A]") or n:find("%f[%a]your%f[%A]") or n:find("%f[%a]commander%f[%A]")
end
-- GH #130b A SENTENCE THAT DENIES A CHARGE IS NO BILL (live 2026-10-29: the price note made own captain Rahim Fujiwara say "there's
-- no fee or price attached to escort duty - I'm here to follow your orders, not to bill you", and this filter took the sentence
-- out for "bill you"). A denial wins over the lists; a sum named on a price ask is still cut by the ask (OwnCrewNoPrice).
local NOT_A_BILL = { "no fee", "no fees", "no charge", "no charges", "no price", "no cost", "free of charge", "at no cost",
    "not to bill", "never bill", "won't bill", "will not bill", "not bill you", "nothing to pay", "owe nothing", "owe me nothing",
    "owe us nothing", "don't owe", "do not owe", "won't cost you", "will not cost you", "doesn't cost you", "does not cost you",
    "costs you nothing", "cost you nothing", "no payment", "not a credit", "nothing is billed" }
-- pure: the words that make this sentence a bill to the commander, or nil
function A.BillingSentence(s)
    local n = low(s)
    for _, d in ipairs(NOT_A_BILL) do if n:find(d, 1, true) then return nil end end   -- GH #130b
    for _, p in ipairs(BILL_PHRASE) do if n:find(p, 1, true) then return p end end
    if money(n) then for _, p in ipairs(BILL_PRICED) do if n:find(p, 1, true) then return p end end end   -- GH #129
    if addressed(n) then
        for _, w in ipairs(BILL_WORD) do if n:find("%f[%a]" .. w .. "%f[%A]") then return w end end
    end
    return nil
end
local function sentences(t)
    local out, s, i = {}, tostring(t or ""), 1
    while i <= #s do
        local a, b = s:find("[%.!%?]+[\"')]*%s+", i)
        if not a then out[#out + 1] = s:sub(i) break end
        out[#out + 1] = s:sub(i, b)
        i = b + 1
    end
    return out
end
-- CODEX envoy treasury FIX: an unsupported public-funds pledge cannot become retained dialogue.
function A.RepresentativeTreasuryRole(ctx)
    if type(ctx) ~= "table" or tostring(ctx.npc_owned) == "1" or type(ctx.real_facid) ~= "string"
        or ctx.real_facid == "" or ctx.real_facid == "player" then return false end
    local r = tostring(ctx.role or ctx.npc_role):lower()
    return r == "faction representative" or r == "head of state"
end
local TREASURY_ACTION = { pay=true, honor=true, honour=true, fund=true, transfer=true, remit=true,
    authorize=true, release=true, approve=true, allocate=true }
local TREASURY_DELIVERY = { provide=true, send=true, deliver=true }
local function treasuryTopic(n)
    return n:find("%f[%a]reparations%f[%A]") or n:find("aid package", 1, true)
        or n:find("state aid", 1, true) or n:find("public funds", 1, true) or n:find(" treasury ", 1, true)
end
local TREASURY_PASSIVE_SUBJECT = { aid=true, credits=true, funds=true, installment=true,
    payment=true, reparations=true, transfer=true }
local TREASURY_PASSIVE_ACTION = { allocated=true, approved=true, authorized=true, delivered=true,
    dispatched=true, disbursed=true, honored=true, honoured=true, made=true, paid=true, processed=true, released=true, sent=true, transferred=true }
-- A direct named claim can promise state money; an attributed or quoted report does not.
local function treasuryClaimSubject(subject)
    local owner = subject:match("^(.-)'s claim$")
    if not owner or not owner:match("^%a") or owner:find('[":;!?]') then return false end
    local realms = A.ClaimRealms and A.ClaimRealms()
    if type(realms) ~= "table" or not A.ClaimRealmOf then return false end
    local id = A.ClaimRealmOf(owner, realms)
    if not id then return false end
    local known = {}
    for nameWord in (tostring(id) .. " " .. tostring(realms[id] or "")):lower():gmatch("%a+") do known[nameWord] = true end
    -- ClaimRealmOf accepts aliases inside longer text. Require every owner word to belong to that name.
    for nameWord in owner:gmatch("%a+") do if nameWord ~= "the" and not known[nameWord] then return false end end
    return true
end
local function treasuryPassivePledge(n)
    if n:find(" if our council approves", 1, true) or n:find(" if the council approves", 1, true) then return false end
    for clause in n:gsub(",%s+", ";"):gmatch("[^;]+") do
        local subject, action = clause:match("^%s*(.-)%s+will be%s+(%a+)")
        if not subject then subject, action = clause:match("^%s*(.-)%s+shall be%s+(%a+)") end
        if TREASURY_PASSIVE_ACTION[action] then
            subject = subject:gsub("^and ", ""):gsub("^but ", "")
                :gsub("^an? ", ""):gsub("^the ", ""):gsub("^our ", "")
            if TREASURY_PASSIVE_SUBJECT[subject:match("^(%a+)")] then return true end
            if (action == "honored" or action == "honoured") and treasuryClaimSubject(subject) then return true end
        end
    end
    return false
end
local function treasuryPledge(n, subjects)
    n = n:gsub(" we'll ", " we will "):gsub(" i'll ", " i will ")
        :gsub(" will also ", " will "):gsub(" shall also ", " shall ")
    for _, subject in ipairs(subjects) do
        for _, modal in ipairs({ "will ", "shall ", "can " }) do
            local _, finish = n:find(subject .. modal, 1, true)
            if finish then
                local verb, object = n:sub(finish + 1):match("^(%a+)%s+(.*)$")
                if TREASURY_ACTION[verb] and not object:find("^attention%f[%A]") then return true end
                if TREASURY_DELIVERY[verb] then
                    object = object:gsub("^an? ", ""):gsub("^additional ", "")
                    if object:find("^aid%f[%A]") or object:find("^state aid%f[%A]")
                        or object:find("^funds%f[%A]") or object:find("^credits%f[%A]") then return true end
                end
            end
        end
    end
    return treasuryPassivePledge(n) or n:find("^%s*expect the transfer to be processed%f[%A]") ~= nil
end
function A.RepresentativeTreasuryCorrection(reply, ctx, text, transfer)
    if not A.RepresentativeTreasuryRole(ctx) then return nil end
    local hasTransfer = type(transfer) == "table"
    if not (treasuryTopic(low(text)) or treasuryTopic(low(reply))
        or (hasTransfer and treasuryTopic(low(transfer["for"])))) then return nil end

    -- CLAUDE (Gemini offline) PEACE-1 s2 (live 867): with this realm's peace terms standing, reparations TO it are the commander's own
    -- payment on the table (aic_peacepay.lua, the payment law) - the envoy may speak of them. A transfer the model proposed is still
    -- dropped (one payment path), and a pledge of HIS realm's money is still corrected.
    local terms = A.PeaceTermsFor and A.PeaceTermsFor(ctx.real_facid)
    local blocked = hasTransfer and not terms
    if not blocked then
        local name = low(facName(ctx.real_facid))
        local short = name:match("^%s*the%s+(%a+)") or name:match("^%s*(%a+)")
        local subjects = { " i ", " we ", name }
        if short and #short >= 6 then subjects[#subjects + 1] = " the " .. short .. " " end
        for _, sentence in ipairs(sentences(reply)) do
            if treasuryPledge(low(sentence), subjects) then blocked = true; break end
        end
    end
    if not blocked then
        if terms and hasTransfer then log("ENVOY transfer dropped - the council's peace terms are paid on the table (PEACE-1); the reply stands") end
        return nil, (terms and hasTransfer) or nil
    end
    log("ENVOY treasury pledge corrected; a council decision is required")
    if hasTransfer then log("ENVOY state treasury transfer discarded before payment handling") end
    -- A recognized pledge can have another paraphrase in the same reply.
    return "Our council decides reparations and state aid. I can speak to its position or carry a request for its consideration.", hasTransfer
end

-- GH #129b WHEN HE ASKS FOR A PRICE ("what would you charge", "name your price", "how much for"), any credit amount in the
-- answer is a price, however it is put. Live 2026-10-29, the same ask twice to own captain Rahim Fujiwara: "it'll cost you 12 000
-- credits per day" (then caught by the priced phrasings) and "will run you 84 000 credits" (caught by neither list). Phrase
-- lists cannot keep up with the ways of naming a price; the ask decides. Without such an ask the lists above decide, so a balance
-- or a market price he reports stands.
local PRICE_ASK = { "charge me", "what would you charge", "what do you charge", "what will you charge", "your price", "name your price",
    "how much would", "how much will", "how much for", "how much do you", "what will it cost", "what would it cost", "cost me",
    "pay you", "your fee", "your rate", "what do i owe", "what would i owe" }
function A.PriceAsked(text)
    local n = low(text)
    for _, p in ipairs(PRICE_ASK) do if n:find(p, 1, true) then return p end end
    return nil
end
local function amount(n) return n:find("%d[%d%s,%.]*%s*credits?%f[%A]") or n:find("%d[%d%s,%.]*%s*cr%f[%A]") end
-- GH #130 THE ASK, ANSWERED UPSTREAM: when the commander asks his own crew for a price, his line carries the fact that they never
-- charge him (turn.price_note, aic_providers.lua - on the player's line, where the floor model reads a note: S2e measured 11 of 11
-- there against 3 of 11 in the system prompt). Live 2026-10-29, three asks to two of your captains: two named a sum, the third
-- "has no set rate" and offered to "pull the cost estimate" - the rule in the system prompt (rule.own_crew) did not hold once he
-- asked. The filter above stays the backstop. Same switch: OFF = no note, no filter.
function A.PriceUserNote(ctx, text)
    if A.IsOwnCrew and A.IsOwnCrew(ctx) then
        if A.OWN_NO_PRICE == false or not A.PriceAsked(text) then return nil end
        return "\n\n[You are the commander's own crew: there is no charge, rate, fee, price or budget for anything you do for him, now or"
            .. " later - say so in your own words, then tell him what he needs to know to give the order.]"
    end
    local hit = A.AskedPriceAcceptOf and A.AskedPriceAcceptOf(ctx, text)
    if not hit then return (A.SupplySellNote and A.SupplySellNote(ctx, text)) or nil end   -- CLAUDE #216 (1137): a station's real sell offers
    local fmt = (A.FormatCredits and A.FormatCredits(hit.amt)) or (tostring(hit.amt) .. " Cr")
    return "\n\n[AGREED PRICE: You stated a price of " .. fmt .. " (" .. tostring(hit.why or "an agreed exchange")
        .. "), and the commander's line ACCEPTS your full price of " .. fmt .. " - this is NOT a lower counter-offer."
        .. ' Confirm the agreement in character and include "transfer":{"credits":' .. tostring(hit.amt)
        .. ',"direction":"to_npc","for":"' .. tostring(hit.why or "an agreed exchange"):gsub('[\\"\r\n|]', " ") .. '"'
        .. (hit.dlv and (',"deliverable":"' .. tostring(hit.dlv) .. '"') or "")
        .. "} to open the payment request. Do not claim the money has arrived until [Transfer complete] appears.]"
end
-- the reply before the commander reads it (aic_uix.lua, after ParseStructuredReply) -> the reply
function A.OwnCrewNoPrice(reply, ctx, card, token)
    if A.OWN_NO_PRICE == false or type(reply) ~= "string" or reply == "" then return reply end
    if not (A.IsOwnCrew and A.IsOwnCrew(ctx)) then return reply end
    local kept, cut = {}, {}
    local asked = A.PriceAsked(type(ctx) == "table" and ctx._said or nil)
    for _, s in ipairs(sentences(reply)) do
        local w = A.BillingSentence(s)
        if not w and asked and amount(low(s)) then w = "a price, asked for (" .. asked .. ")" end   -- GH #129b
        if w then cut[#cut + 1] = "\"" .. (s:gsub("%s+$", "")):sub(1, 90) .. "\" (" .. w .. ")" else kept[#kept + 1] = s end
    end
    if #cut == 0 then return reply end
    local out = (table.concat(kept):gsub("%s+$", ""))
    if (out:gsub("%s", "")) == "" then out = "Understood, Commander." end
    log("OWN CREW NO PRICE " .. who(ctx) .. ": " .. #cut .. " sentence(s) that billed the commander taken out: " .. table.concat(cut, "; "))
    if A.AddCardFact and type(card) == "table" then
        A.AddCardFact(card, "[corrected] I serve the commander - I named a charge to him, which I never do: he owes me nothing and nothing is billed.", "game_observed", 9, "receipt")
    end
    return out
end

-- ---------------------------------------------------------------- 5b foreign NPC prose-price continuation (GH #88)
-- Encapsulated in a do-block so LuaJIT's 200-local file limit stays comfortably distant while sharing preceding helpers.
A._askedPrice = A._askedPrice or {}
do
    local PRICE_MULT = { thousand = 1e3, grand = 1e3, k = 1e3, million = 1e6, millions = 1e6, mil = 1e6, mio = 1e6, m = 1e6 }
    local BLOCK_FAC = { [""] = true, player = true, xenon = true, khaak = true }
    local NON_TRANSFER_ACT = { aic_gift = true, aic_peace_pay = true, aic_hire = true, aic_gov_fit = true, aic_gov_seat = true, aic_stn_act = true, aic_escort_charter = true, aic_safepass = true }
    local TO_PLAYER_PAT = { "pay you", "pays you", "paid to you", "paid you", "send you", "sending you", "wire you", "offer you",
        "give you", "reimburse you", "compensate you", "reward you", "credits to you", "cr to you", "to your account", "for your report",
        "for your intel", "for your intelligence", "for your information", "for your sighting" }
    local NEG_AMT_PAT = { "will not take", "won't take", "cannot take", "can't take", "will not accept", "won't accept",
        "cannot accept", "can't accept", "not accept", "not take", "not for ", "not even for", "even for ", "is an insult",
        "too low", "not enough", "insufficient", "short of", "below my", "below our", "won't cover", "will not cover",
        "cannot cover", "can't cover", "declin", "refus", "reject", "your offer of", "you offered", "offered me" }
    local FLOOR_KEEP_PAT = { "remains at", "stays at", "stands at", "set at", "fixed at", "minimum of", "no less than",
        "nothing below", "at least", "price is", "fee is", "rate is" }
    local NON_PRICE_CTX = { "still owe", "unpaid", "outstanding", "debt", "loan", "installment", "interest", "per unit",
        "each", "per ton", "per hull", "per hour", "an hour", "per day", "a day", "sell for", "sells for", "sold for",
        "buy for", "buys for", "bought for", "account holds", "balance", "treasury holds", "will be debited", "has been debited",
        "[transfer complete", "transfer complete", "received from you", "already paid" }
    local NPC_ASK_PAT = { "remains at", "stays at", "stands at", "my price", "the price", "our price", "my fee", "the fee",
        "our fee", "modest fee", "for a fee", "cost you", "costs you", "will run you", "run you", "would run you",
        "pay me", "pay us", "you pay", "you must pay", "you will pay", "you need to pay", "you have to pay", "at least",
        "no less than", "nothing below", "up front", "upfront", "in advance", "price of", "fee of", "asking for", "ask for" }
    local ACCEPT_REFUSE_PAT = { "not pay", "won't pay", "wont pay", "will not pay", "never pay", "cannot pay", "can't pay",
        "not paying", "refuse", "no deal", "too much", "too high", "too steep", "lower", "less", "cheaper", "discount",
        "instead", "counter", "how about", "what about", "would you take", "will you take", "can you do", "could you do",
        "half", "split" }
    local ACCEPT_NUM_CUE = { "very well", "accept", "accepted", "agreed", "agree", "deal", "fine", "alright", "all right",
        "fair", "done", "i'll pay", "i will pay", "i'm paying", "i am paying", "pay it", "pay the", "pay you", "take it",
        "transfer", "send me", "open the payment", "open payment", "payment request", "send the payment", "for the",
        "for your", "here is", "here's", "exactly what you asked", "full price", "full amount", "you have it" }
    local ACCEPT_BARE_CUE = { "accept your price", "accept the price", "accept your terms", "accept your fee", "accept the fee",
        "i accept your", "i accept", "agreed", "we have a deal", "it's a deal", "its a deal", "deal.", "i'll pay your price",
        "i will pay your price", "i'll pay it", "i will pay it", "send me the payment", "send the payment request",
        "open the payment", "open payment", "name your terms - agreed" }
    local WITHDRAW_PAT = { "not for sale", "deal is off", "offer is off", "offer is withdrawn", "withdrawing the offer",
        "no longer on the table", "nothing to sell", "cannot sell", "can't sell", "will not sell", "won't sell",
        "forbids sharing", "strictly classified", "cannot share", "can't share", "never for sale",
        "withdraw the offer", "withdraw my offer", "offer withdrawn", "i withdraw", "we withdraw" }   -- CLAUDE AGENT-WAYS #88 (1057 review P1)
    local REFUSE_ACCEPT_PAT = { "cannot accept", "can't accept", "will not accept", "won't accept", "must decline",
        "have to decline", "i decline", "i must refuse", "must refuse", "cannot take", "can't take", "cannot release",
        "can't release", "cannot share", "can't share", "cannot disclose", "can't disclose" }
    local HIRE_WORDS = { "sign on", "signing fee", "join my crew", "join your crew", "work for me", "hire you", "come aboard" }
    local INTEL_BRIEF_WORDS = { "xenon", "sighting", "sightings", "briefing", "summary", "intel", "intelligence",
        "patrol", "coordinates", "sector", "route", "movement", "movements", "dossier" }

    local function hasAny(n, list)
        for _, p in ipairs(list) do
            if n:find(p, 1, true) then return p end
        end
        return nil
    end

    local function cleanWhy(s)
        s = tostring(s or ""):gsub('["\\|%c]', " "):gsub("%s+", " "):match("^%s*(.-)%s*$") or ""
        if #s > 60 then s = (s:sub(1, 57):gsub("%s+%S*$", "")) .. "..." end
        return s ~= "" and s or "an agreed exchange"
    end

    local function prosePayEligible(ctx, playerText, obj, reply, blockTreasuryTransfer)
        if type(ctx) ~= "table" or ctx.courier or ctx._dev or blockTreasuryTransfer == true then return false end
        if A.IsOwnCrew and A.IsOwnCrew(ctx) then return false end
        if tostring(ctx.npc_owned or "") == "1" then return false end
        local fac = facOf(ctx)
        if BLOCK_FAC[fac] then return false end
        if A.InspectOwnsMoney and A.InspectOwnsMoney(ctx) then return false end
        if A.InspectOwnsReply and A.InspectOwnsReply(ctx) then return false end
        if A.SurrenderOwnsTurn and A.SurrenderOwnsTurn(ctx) then return false end
        if A.EscortOwnsTurn and A.EscortOwnsTurn(ctx, playerText, reply) then return false end -- GEMINI AGENT-WAYS #191
        if A.PeaceTermsFor and A.PeaceTermsFor(fac) then return false end
        if type(obj) == "table" and (type(obj.loan) == "table" or type(obj.join) == "table" or type(obj.supply) == "table"
            or type(obj.broker) == "table" or type(obj.bluff) == "table" or obj.deceived == true
            or type(obj.escort_charter) == "table" or type(obj.safe_passage) == "table") then return false end -- GEMINI AGENT-WAYS #191
        if ctx._brokerTermsHeld or offersIntel(playerText) or A.BrokerCashPromise(reply, true) then return false end
        local pt = tostring(playerText or "")
        if (A.LoanBlockShown and A.LoanBlockShown(pt)) or (A.LoanAsked and A.LoanAsked(pt))
            or (A.LoanRepayAsked and A.LoanRepayAsked(pt)) then return false end
        if ctx._supplyReplyNote ~= nil or (A.SupplyAdvancePending and A.SupplyAdvancePending()) then return false end
        if A.HireEligible and A.HireEligible(ctx) then
            local ln = low(pt) .. " " .. low(reply)
            if hasAny(ln, HIRE_WORDS) then return false end
        end
        local tm = rawget(_G, "X4_Terminal_Menu")
        local pa = tm and tm.currentContext and tostring(tm.currentContext.target) == tostring(ctx.target) and tm._pendingAction
        if type(pa) == "table" and (pa.loan or pa.insp or pa.gift or pa.peacepay or NON_TRANSFER_ACT[tostring(pa.control or "")]) then
            return false
        end
        return true
    end

    -- Extract integer credit amounts from raw text while rejecting decimals (e.g. 250000.50).
    local function extractAmounts(raw, requireUnit, cap)
        local n = low(raw):gsub("(%d),(%d)", "%1%2"):gsub("(%d),(%d)", "%1%2"):gsub("(%d),(%d)", "%1%2")
        n = n:gsub("(%d)%s+(%d%d%d)%f[%D]", "%1%2"):gsub("(%d)%s+(%d%d%d)%f[%D]", "%1%2")
        local out, seen = {}, {}
        local i = 1
        while i <= #n do
            local a, b, numStr, gap, unit = n:find("(%d+%.?%d*)(%s*)(%a*)", i)
            if not a then break end
            local before = a > 1 and n:sub(a - 1, a - 1) or " "
            if not before:match("[%a%-]") then
                local trailingUnit = unit
                local mul = PRICE_MULT[unit]
                local afterUnit = n:sub(b + 1):match("^%s*(%a*)") or ""
                local v = tonumber(numStr)
                if numStr:find("%.") then
                    if mul and ((unit ~= "m" and unit ~= "k") or gap == "") then v = v and (v * mul) else v = nil end
                elseif mul and ((unit ~= "m" and unit ~= "k") or gap == "") then
                    v = v and (v * mul)
                    trailingUnit = afterUnit
                end
                local hasUnit = (trailingUnit == "credit" or trailingUnit == "credits" or trailingUnit == "cr" or mul ~= nil)
                if v and v >= 1 and (not cap or v <= cap) and (not requireUnit or hasUnit) then
                    local iv = math.floor(v + 0.5)
                    if math.abs(v - iv) < 0.01 and not seen[iv] then
                        seen[iv] = true
                        out[#out + 1] = iv
                    end
                end
            end
            i = b + 1
        end
        return out
    end

    local function splitClauses(sentence)
        local clean = low(sentence):gsub("\226\128[\147\148]", ";"):gsub("%s%-+%s", " ; ")
            :gsub("%s+but%s+", " ; "):gsub("%s+however%s+", " ; "):gsub("%s+though%s+", " ; ")
            :gsub("%s+and i must%s+", " ; "):gsub("%s+and i will not%s+", " ; "):gsub("%s+and i won't%s+", " ; ")
        local out = {}
        for part in clean:gmatch("[^;]+") do
            local p = " " .. part:gsub("^%s+", ""):gsub("%s+$", "") .. " "
            if p ~= "  " then out[#out + 1] = p end
        end
        return out
    end

    local function hasAskedCue(cn, sn, playerAsked)
        if hasAny(cn, NPC_ASK_PAT) or hasAny(sn, NPC_ASK_PAT) then return true end
        if cn:find("%f[%a]transfer%s+%d") or cn:find("%f[%a]send%s+%d") or cn:find("%f[%a]wire%s+%d")
            or cn:find("%f[%a]pay%s+%d") or cn:find("%f[%a]hand%s+over%s+%d")
            or cn:find("%f[%a]ask%s+%d") or cn:find("%f[%a]asking%s+%d")
            or cn:find("%f[%a]demand%s+%d") or cn:find("%f[%a]require%s+%d") then return true end
        if cn:find("%f[%a]for%s+%d[%d%s,]*k?%s*credits?%f[%A]") or cn:find("%f[%a]for%s+%d[%d%s,]*k?%s*cr%f[%A]") then return true end
        if cn:find("%f[%a]will be%s+%d") or cn:find("%f[%a]would be%s+%d") then return true end
        if cn:find("%d[%d%s,]*%s*credits?%s+and%s+i%f[%A]") or cn:find("%d[%d%s,]*%s*credits?%s+up%s*front%f[%A]") then return true end
        if playerAsked and A.BillingSentence and A.BillingSentence(sn) then return true end
        return false
    end

    local function derivePurpose(reply, playerText, existingWhy)
        if type(existingWhy) == "string" and existingWhy ~= "" and existingWhy ~= "an agreed exchange" then
            return existingWhy
        end
        for _, src in ipairs({ tostring(reply or ""), tostring(playerText or "") }) do
            local why = src:match("[Ff]or%s+([%a][%a%d%s'%-]+)")
            if why then
                local wlow = " " .. why:lower() .. " "
                if not wlow:find("a fee", 1, true) and not wlow:find("a modest fee", 1, true)
                    and not wlow:find("the fee", 1, true) and not wlow:find("that", 1, true)
                    and not wlow:find("you", 1, true) and not why:find("^%d") then
                    why = why:gsub("^your%s+patrol's%s+", ""):gsub("^your%s+", ""):gsub("^a%s+brief%s+", ""):gsub("^the%s+", "")
                    why = why:gsub("%s*[%.!%?].*$", "")
                    if #why >= 4 then return cleanWhy(why) end
                end
            end
        end
        local combined = low(tostring(reply or "") .. " " .. tostring(playerText or ""))
        if hasAny(combined, INTEL_BRIEF_WORDS) then return "agreed briefing" end
        return "an agreed exchange"
    end

    local function parseDeliverable(reply, playerText, ctx)
        if type(ctx) ~= "table" or tostring(ctx.role or "") ~= "manager" or A.FAVOURS_ON == false then return nil end
        local n = low(tostring(reply or "") .. " " .. tostring(playerText or ""))
        if n:find("trade dossier", 1, true) or n:find("trade summary", 1, true) or n:find("station stock", 1, true) then
            return "trade_summary"
        end
        return nil
    end

    local function priorMap(tok)
        local st = tok and A._askedPrice and A._askedPrice[tok]
        local out = {}
        for _, it in ipairs((type(st) == "table" and type(st.list) == "table") and st.list or {}) do
            if it.amt then out[it.amt] = it end
        end
        return out
    end

    function A.AskedPriceClear(token)
        if token ~= nil and tostring(token) ~= "" then
            A._askedPrice[tostring(token)] = nil
        else
            A._askedPrice = {}
        end
    end

    function A.AskedPriceSession(token, ctx)
        if type(ctx) ~= "table" or ctx.courier or ctx._dev then return end
        local keep = tostring(token or "")
        for k in pairs(A._askedPrice or {}) do
            if k ~= keep then A._askedPrice[k] = nil end
        end
    end

    function A.ProseAskedPrice(reply, ctx, playerText, card)
        if type(reply) ~= "string" or reply == "" or type(ctx) ~= "table" then return nil end
        if A.IsOwnCrew and A.IsOwnCrew(ctx) then return nil end
        local tok = A.ResolveNpcToken and A.ResolveNpcToken(ctx) or ""
        local prev = priorMap(tok ~= "" and tostring(tok) or nil)
        local cap = (A.PayCap and A.PayCap()) or 500000
        local playerAsked = A.PriceAsked and A.PriceAsked(playerText) or nil
        local uRows = type(card) == "table" and unsignedPayments(card) or {}
        local uSet = {}
        for _, r in ipairs(uRows) do if r.amt then uSet[r.amt] = true end end
        local out, seen = {}, {}
        for _, sent in ipairs(sentences(reply)) do
            local sn = low(sent)
            for _, cl in ipairs(splitClauses(sent)) do
                local blocked = hasAny(cl, NOT_A_BILL) or hasAny(cl, TO_PLAYER_PAT) or hasAny(cl, NON_PRICE_CTX)
                if not blocked and hasAny(cl, NEG_AMT_PAT) and not hasAny(cl, FLOOR_KEEP_PAT) then blocked = true end
                if not blocked and hasAskedCue(cl, sn, playerAsked ~= nil) then
                    for _, amt in ipairs(extractAmounts(cl, true, cap)) do
                        local knownDebt = uSet[amt] or (type(card) == "table" and backedPayment(card, amt, ctx))
                        if not knownDebt and not seen[amt] then
                            seen[amt] = true
                            local p = prev[amt]
                            out[#out + 1] = {
                                amt = amt,
                                why = derivePurpose(reply, playerText, p and p.why),
                                dlv = parseDeliverable(reply, playerText, ctx) or (p and p.dlv) or nil,
                            }
                        end
                    end
                end
            end
        end
        return (#out > 0) and out or nil
    end

    function A.AskedPriceAcceptOf(ctx, text)
        if type(ctx) ~= "table" or ctx.courier or ctx._dev then return nil end
        if A.IsOwnCrew and A.IsOwnCrew(ctx) then return nil end
        local fac = facOf(ctx)
        if BLOCK_FAC[fac] then return nil end
        if A.PeaceTermsFor and A.PeaceTermsFor(fac) then return nil end
        if (A.LoanBlockShown and A.LoanBlockShown(text)) or (A.LoanAsked and A.LoanAsked(text))
            or (A.LoanRepayAsked and A.LoanRepayAsked(text)) then return nil end
        if A.InspectOwnsMoney and A.InspectOwnsMoney(ctx) then return nil end
        if A.SurrenderOwnsTurn and A.SurrenderOwnsTurn(ctx) then return nil end
        if A.EscortOwnsTurn and A.EscortOwnsTurn(ctx, text) then return nil end -- GEMINI AGENT-WAYS #191
        if offersIntel(text) then return nil end
        local tok = A.ResolveNpcToken and A.ResolveNpcToken(ctx) or ""
        local st = tok ~= "" and A._askedPrice and A._askedPrice[tostring(tok)] or nil
        if type(st) ~= "table" or type(st.list) ~= "table" or #st.list == 0 then return nil end
        local raw = tostring(text or "")
        if raw:find("?", 1, true) then return nil end
        local n = low(raw)
        if hasAny(n, ACCEPT_REFUSE_PAT) then return nil end
        local nums = extractAmounts(raw, false, nil)
        local picked
        if #nums > 0 then
            if #nums ~= 1 or not hasAny(n, ACCEPT_NUM_CUE) then return nil end
            for _, item in ipairs(st.list) do
                if item.amt == nums[1] then picked = item; break end
            end
        else
            if #st.list ~= 1 or not hasAny(n, ACCEPT_BARE_CUE) then return nil end
            picked = st.list[1]
        end
        if not picked then return nil end
        if A.GiftClaimsTurn and A.GiftClaimsTurn(ctx, picked.amt) then return nil end
        return picked
    end

    function A.AskedPriceTrueLine(ctx, text, card)
        return A.AskedPriceAcceptOf(ctx, text) ~= nil
    end

    local function proseWithdrawsOffer(reply)
        local n = low(reply)
        return hasAny(n, WITHDRAW_PAT) ~= nil
    end

    local function proseRefusesAccepted(reply, amt)
        local n = low(reply)
        if proseWithdrawsOffer(reply) then return true end
        local fmtPlain = tostring(amt)
        local hasPriceConfirm = (hasAny(n, FLOOR_KEEP_PAT) ~= nil) and (#extractAmounts(reply, true, nil) > 0)
        if hasAny(n, REFUSE_ACCEPT_PAT) and not (hasPriceConfirm and n:find("offer below", 1, true)) then
            return true
        end
        if n:find("decline your offer", 1, true) and not hasPriceConfirm then return true end
        local _ = fmtPlain
        return false
    end

    local function cleanFalseLowerOffer(reply, amt)
        local out, changed = {}, false
        for _, sent in ipairs(sentences(reply)) do
            local clParts, keptCl = splitClauses(sent), {}
            local sentChanged = false
            for _, cl in ipairs(clParts) do
                if (cl:find("cannot lower the price", 1, true) or cl:find("decline any offer below", 1, true))
                    and not hasAny(cl, FLOOR_KEEP_PAT) then
                    sentChanged, changed = true, true
                else
                    local trimmed = cl:gsub("^%s+", ""):gsub("%s+$", "")
                    if trimmed ~= "" then keptCl[#keptCl + 1] = trimmed end
                end
            end
            if sentChanged then
                if #keptCl > 0 then
                    local joined = table.concat(keptCl, "; "):gsub("^([a-z])", string.upper)
                    if not joined:find("[%.!%?]$") then joined = joined .. "." end
                    out[#out + 1] = joined
                end
            else
                out[#out + 1] = sent
            end
        end
        if not changed or #out == 0 then return reply end
        local cleaned = table.concat(out, " "):gsub("%s+", " "):match("^%s*(.-)%s*$")
        if cleaned == "" then
            local fmt = (A.FormatCredits and A.FormatCredits(amt)) or (tostring(amt) .. " Cr")
            return "Agreed. Open the confirmation for " .. fmt .. "."
        end
        return cleaned
    end

    local function alreadySettled(card, token, amt, why)
        if type(A._settled) == "table" and A._settled[tostring(token) .. "|" .. tostring(amt) .. "|" .. tostring(why)] then
            return true
        end
        if type(card) == "table" and type(card.settled) == "table" and card.settled[tostring(amt) .. "|" .. tostring(why)] then
            return true
        end
        return false
    end

    function A.AskedPriceResolve(obj, tr, reply, ctx, card, token, text, dndBlocked, blockTreasuryTransfer)
        if tr ~= nil then
            -- CLAUDE AGENT-WAYS #88 (review P1 on 1051): the player accepted a named price, so the payment opens at THAT price - a
            -- 400,000 Cr field had opened 400,000 Cr after he accepted 200,000. If this reply names a new price, nothing opens.
            local acc = (not dndBlocked) and tostring(tr.direction or "to_npc") == "to_npc" and A.AskedPriceAcceptOf(ctx, text) or nil
            if acc and tonumber(acc.amt) then   -- (build 1057, review P1: checked even when the field repeats the accepted price)
                local q = A.ProseAskedPrice(reply, ctx, text, card)
                if q and #q == 1 and q[1].amt ~= acc.amt then log("ASKED price revised in the reply - no payment opened"); return nil, reply end
                if proseRefusesAccepted(reply, acc.amt) or proseWithdrawsOffer(reply) then log("ASKED price withdrawn in the reply - no payment opened"); return nil, reply end
                if tonumber(tr.credits) ~= tonumber(acc.amt) then
                    log("ASKED price kept: the accepted " .. tostring(acc.amt) .. " Cr, not the reply's field " .. tostring(tr.credits) .. " Cr")
                    tr.credits = tonumber(acc.amt)
                end
            end
            return tr, reply
        end
        if not prosePayEligible(ctx, text, obj, reply, blockTreasuryTransfer) then return nil, reply end
        local tok = tostring(token or (A.ResolveNpcToken and A.ResolveNpcToken(ctx)) or "")
        if tok == "" then return nil, reply end
        local accepted = A.AskedPriceAcceptOf(ctx, text)
        local quoted = (not dndBlocked) and A.ProseAskedPrice(reply, ctx, text, card) or nil
        if accepted then
            if dndBlocked then return nil, reply end
            if quoted and #quoted == 1 and quoted[1].amt ~= accepted.amt then
                A._askedPrice[tok] = { list = quoted }
                log("ASKED price revised token=" .. tok .. " amt=" .. tostring(quoted[1].amt))
                return nil, reply
            end
            if proseRefusesAccepted(reply, accepted.amt) then
                A._askedPrice[tok] = nil
                log("ASKED price withdrawn on acceptance token=" .. tok .. " amt=" .. tostring(accepted.amt))
                return nil, reply
            end
            if alreadySettled(card, tok, accepted.amt, accepted.why) then
                A._askedPrice[tok] = nil
                return nil, reply
            end
            reply = cleanFalseLowerOffer(reply, accepted.amt)
            log("ASKED price accepted -> opening transfer token=" .. tok .. " amt=" .. tostring(accepted.amt) .. " why=" .. tostring(accepted.why))
            return { credits = accepted.amt, direction = "to_npc", ["for"] = accepted.why, deliverable = accepted.dlv }, reply
        end
        if not dndBlocked and quoted and #quoted == 1 then
            local rawText = tostring(text or "")
            local nText = low(rawText)
            local playerNums = (not rawText:find("?", 1, true) and not hasAny(nText, ACCEPT_REFUSE_PAT))
                and extractAmounts(rawText, false, nil) or {}
            local sameTurnAgreed = (#playerNums == 1 and playerNums[1] == quoted[1].amt and hasAny(nText, ACCEPT_NUM_CUE) ~= nil)
                and (hasAny(low(reply), { "agreed", "we have a deal", "it's a deal", "its a deal", "very well", "accepted", "i accept" }) ~= nil)
            if sameTurnAgreed and not proseWithdrawsOffer(reply) and not alreadySettled(card, tok, quoted[1].amt, quoted[1].why) then
                A._askedPrice[tok] = { list = quoted }
                log("ASKED price agreed same-turn -> opening transfer token=" .. tok .. " amt=" .. tostring(quoted[1].amt))
                return { credits = quoted[1].amt, direction = "to_npc", ["for"] = quoted[1].why, deliverable = quoted[1].dlv }, reply
            end
        end
        if not dndBlocked and quoted then
            A._askedPrice[tok] = { list = quoted }
            local amts = {}
            for _, item in ipairs(quoted) do amts[#amts + 1] = tostring(item.amt) end
            log("ASKED price recorded token=" .. tok .. " amt=" .. table.concat(amts, ","))
        elseif proseWithdrawsOffer(reply) then
            A._askedPrice[tok] = nil
            log("ASKED price cleared (withdrawn) token=" .. tok)
        end
        return nil, reply
    end
end

-- ---------------------------------------------------------------- 6 claims of contracts and charges
local ECON = {
    { key = "contract", pats = { "contract is signed", "contract has been signed", "contract signed", "signed the contract", "signed contract",
        "contract is active", "contract is now active", "contract is binding", "contract is in effect", "contract is in force",
        "contract is enforced", "agreement is signed", "agreement has been signed", "signed the agreement", "agreement is binding",
        "agreement is in force", "signed and enforced", "signed and active", "signed and binding" } },
    { key = "ledger", pats = { "recorded in the ledger", "entered in the ledger", "entered into the ledger", "logged in the ledger",
        "noted in the ledger", "added to the ledger", "in the station ledger", "on the ledger", "in our ledger", "in my ledger" } },
    { key = "charge", pats = { "will be debited", "will be charged", "will be deducted", "will be billed", "will be invoiced",
        "will be collected", "will be enforced", "has been debited", "has been charged", "has been deducted", "have been charged",
        "been billed", "charged to your", "debited from your", "deducted from your" } },
}
local function contractAtHand(ctx)
    local here = A._supplyHere
    if type(here) ~= "table" or tostring(here.fac or "") ~= facOf(ctx) or not A.SupplyActive then return false end
    local ok, list = pcall(A.SupplyActive)
    for _, c in ipairs((ok and type(list) == "table") and list or {}) do if c.stn == here.stn then return true end end
    return false
end
-- pure-ish: the claims in a reply that nothing real backs this turn -> { { key, said } }
function A.EconUnbacked(reply, ctx, token, text)
    local n = low(reply)
    local h = (type(A._rg) == "table" and A._rg.token == tostring(token)) and A._rg or {}
    local paid = (A._pendingTransfer ~= nil and A._pendingTransfer ~= h.pend and type(A._pendingTransfer) == "table"
        and tostring(A._pendingTransfer.token) == tostring(token))
    local lender = type(A._loanNow) == "table" and A._loanNow.text == text
    local loan = false
    if A.LoanWith then local ok, l = pcall(A.LoanWith, facOf(ctx)); loan = ok and type(l) == "table" and l[1] ~= nil end
    local out = {}
    -- CLAUDE ECON-NEG-1 716 (AGENT-WAYS, review NOTE on the board): a mention negated or made conditional by one of the two words
    -- before it ("without a signed contract", "until the contract is signed") claims nothing; live 715, Chelle Nedley
    local NEG = { without = 1, no = 1, ["not"] = 1, never = 1, unless = 1, ["until"] = 1, before = 1, ["if"] = 1, once = 1, when = 1, after = 1, cannot = 1 }
    local function negated(s)   -- 717 (review of 716): only inside the claim's own clause - "No. The contract is signed." still claims
        local clause = n:sub(math.max(1, s - 40), s - 1):gsub("\226\128[\147\148]", ";"):gsub("%s%-+%s", " ; ")   -- 719: em/en and spaced dashes end a clause too
        clause = clause:match("[^%.!%?;:,]*$") or ""
        for w in clause:match("(%S*%s*%S*)%s*$"):gmatch("[%a']+") do
            if NEG[w] or w:find("n't$") then return true end
        end
    end
    for _, c in ipairs(ECON) do
        local hit
        for _, p in ipairs(c.pats) do
            local s, e = n:find("%f[%a]" .. p)
            while s and negated(s) do s, e = n:find("%f[%a]" .. p, e + 1) end
            if s then hit = n:sub(s, e) break end
        end
        if hit then
            local backed = h.signed ~= nil or h.released ~= nil
            if c.key == "contract" then backed = backed or contractAtHand(ctx)
            else backed = backed or paid or lender or loan end
            if not backed then out[#out + 1] = { key = c.key, said = hit } end
        end
    end
    return out
end
function A.EconClaims(reply, ctx, card, token, text)
    if A.ECON_CLAIMS == false or type(ctx) ~= "table" or ctx.courier then return nil end
    local ub = A.EconUnbacked(reply, ctx, token, text)
    if #ub == 0 then return ub end
    local w = {}
    for _, u in ipairs(ub) do w[#w + 1] = '"' .. u.said .. '"' end
    local nm = who(ctx)
    log("ECON UNBACKED " .. nm .. ": " .. table.concat(w, ", ") .. " - no contract was signed and no payment made this turn; the player is told, the speaker remembers")
    pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification",
        message = "Not done: " .. nm .. " said " .. table.concat(w, ", ") .. " - no contract was signed and no payment was made." }) end)
    if A.AddCardFact and type(card) == "table" then
        A.AddCardFact(card, "[corrected] I said " .. table.concat(w, ", ") .. " but no contract was signed and nothing was charged - it did NOT"
            .. " happen. I must not claim it again; I correct it.", "game_observed", 9, "receipt")
    end
    return ub
end

-- ---------------------------------------------------------------- 7 the suggestion buttons, read (G2a: measured before any fix)
-- The reply's three suggestions reach the plate as they are, and a click sends one as the commander's line. None was ever
-- logged, so how often one offers what nothing in the mod can do (#123: Toto Da's) could not be counted. G2a reads each one -
-- a QUESTION (or plain talk), an ACTION something real backs (and which), or an ACTION nothing backs - and logs the three on one
-- line. Nothing is dropped yet: G2b decides from the counts.
local ASK_OPEN = { "what", "who", "where", "when", "why", "how", "which", "can you", "could you", "would you", "will you", "do you",
    "did you", "are you", "is there", "is it", "any ", "tell me", "explain", "describe", "remind me" }
-- the acts a suggestion can name -> the lane that carries it (checked per speaker)
local ACTS = {
    { lane = "money", words = { "pay ", "pay the", "transfer", "settle the", "the fee", "fees", "invoice", "credits for", "fund " } },
    { lane = "contract", words = { "sign ", "contract", "agreement", "supply deal", "terms" } },
    { lane = "loan", words = { "loan", "borrow", "credit line", "lend me" } },
    { lane = "hire", words = { "hire ", "join my", "work for me", "sign on" } },
    { lane = "warships", words = { "warship", "sell you ships", "buy your ships" } },
    { lane = "rank", words = { "promote", "demote", "relieve", "dismiss you" } },
    { lane = "shipbuild", words = { "ship construction", "shipbuilding", "commission ", "build new ship", "order new ship", "shipyard order" } },
    { lane = "drones", words = { "assign drones", "assign cargo drones", "fit drones", "fit cargo drones", "equip drones", "order cargo drones", "buy cargo drones", "allocate drones", "restock drones", "supply drones", "station drones", "drone order", "drone fitting", "drone delivery", "drone deliveries" } },
}
local function lanes(ctx)
    local own = A.IsOwnCrew and A.IsOwnCrew(ctx) or false
    local ship = A.NpcIsOwned and A.NpcIsOwned(ctx) or false
    local role = tostring((type(ctx) == "table" and ctx.role) or "")
    local gov = type(ctx) == "table" and role == "manager" and tostring(ctx.real_facid or "") == "player"
        and tostring(ctx.gov or "") ~= "" and not ctx._gcNow and not ctx._ggNow
    local gb = type(A.GOV) == "table" and type(A.GOV.build) == "table" and A.GOV.build or {}
    local here = A._supplyHere
    return {
        money = not own,   -- own crew never bill (Ken 2026-10-23); a foreign NPC's payment goes through the confirm plate
        contract = (not own) and role == "manager" and type(here) == "table" and here.fac == tostring(ctx.real_facid or "")
            and not (A.SUPPLY and A.SUPPLY.ON == false),
        loan = type(A._loanNow) == "table",
        hire = (not own) and A.HireOnReply ~= nil,
        warships = (not own) and A.WarSaleReply ~= nil,
        rank = ship,
        shipbuild = gov and gb.GOV5 == true or false,
        drones = gov and gb.GOV6 == true or false,
    }
end
-- pure: one suggestion -> "Q" | "A", the lane, backed (true/false)
function A.SuggestRead(s, ok)
    local n = low(s)
    local t = n:gsub("^%s+", "")
    for _, w in ipairs(ASK_OPEN) do if t:sub(1, #w) == w then return "Q" end end
    if n:find("?", 1, true) then return "Q" end
    -- GH #125 a lane's word where a word starts (live 2026-10-29: "Assign a free fighter" was read as a contract by "sign ")
    local nw = n:gsub("[^%w%s']", " ")
    for _, a in ipairs(ACTS) do
        for _, w in ipairs(a.words) do
            if nw:find(" " .. w, 1, true) then return "A", a.lane, (type(ok) == "table" and ok[a.lane]) and true or false end
        end
    end
    return "Q"
end
function A.SuggestLog(topics, ctx)
    if type(topics) ~= "table" or #topics == 0 then return nil end
    local ok = lanes(ctx)
    local parts, unb = {}, 0
    for i = 1, math.min(3, #topics) do
        local s = tostring(topics[i] or "")
        local k, lane, backed = A.SuggestRead(s, ok)
        if k == "A" and not backed then unb = unb + 1 end
        parts[#parts + 1] = ((k == "Q") and "[Q] " or (backed and ("[A ok: " .. lane .. "] ") or ("[A ?: " .. lane .. "] "))) .. s:sub(1, 60)
    end
    log("SUGGEST " .. tostring(ctx and ctx.role or "?") .. ((A.IsOwnCrew and A.IsOwnCrew(ctx)) and " (own)" or "") .. ": " .. table.concat(parts, " | ")
        .. ((unb > 0) and (" - " .. unb .. " offer what nothing here can do") or ""))
    return unb
end

-- CODEX live Akira FIX: commissioning NEW SHIPS has no own-captain adapter.
-- This repairs the existing reply contract, not shipbuilding in X4. Cargo buys,
-- builder autobuild, paid repair/restock and the foreign ship-sale lane remain.
local HULL_WORDS = { "ship", "ships", "warship", "warships", "vessel", "vessels", "fighter", "fighters",
    "corvette", "corvettes", "frigate", "frigates", "destroyer", "destroyers", "carrier", "carriers", "hull", "hulls" }
local function word(n, w) return n:find("%f[%a]" .. w .. "%f[%A]") ~= nil end
local function hullWords(n)
    for _, w in ipairs(HULL_WORDS) do if word(n,w) then return true end end
    return false
end
local function hullPurchase(n,ordersOnly)
    for _,v in ipairs(ordersOnly and {"order"} or {"buy","purchase"}) do
        for tail in n:gmatch("%f[%a]"..v.."%f[%A]%s+([^%.!%?;]+)") do
            local fresh=false
            for w in tail:gmatch("%w+") do
                if w=="new" then fresh=true end
                for _,h in ipairs(HULL_WORDS) do if w==h and (not ordersOnly or fresh) then return true end end
                if not tonumber(w) and not ({a=true,an=true,the=true,our=true,some=true,new=true,more=true,
                    fast=true,nimble=true,light=true,heavy=true,two=true,three=true,four=true})[w] then break end
            end
        end
    end
    return false
end
local function commissionFamily(s)
    local n = low(s):gsub("hull%s+parts", "cargo")
    if n:find("ship construction",1,true) or word(n,"shipbuilding") then return true end
    if not hullWords(n) then return false end
    if word(n,"commission") or word(n,"commissioning") or word(n,"commissioned") then return true end
    local new = word(n,"new") or word(n,"shipyard") or word(n,"wharf")
    if hullPurchase(n) or hullPurchase(n,true) then return true end
    return new and (word(n,"build") or word(n,"building") or word(n,"construct") or word(n,"construction")
        or word(n,"manufacture")) or false
end
local function constructionRequest(s)
    local n=low(s)
    return n:find("construction request",1,true) or n:find("build order",1,true)
end
local function denied(n)
    for _, w in ipairs({"cannot", "can't", "could not", "couldn't", "will not", "won't", "do not", "don't", "never", "not asking"}) do
        if n:find(w,1,true) then return true end
    end
    return false
end
local function information(s)
    local n = low(s):gsub("^%s+","")
    for _, w in ipairs({"who ","what ","where ","when ","why ","how ","which ","ask about ","inquire ","explain ","describe ","tell me "}) do
        if n:sub(1,#w)==w then return true end
    end
    return n:find("i can explain",1,true) or n:find("i can describe",1,true) or n:find("i can tell you",1,true)
end
local function ownCaptain(ctx)
    return type(ctx)=="table" and ctx.role=="captain" and not ctx.courier
        and A.NpcIsOwned and A.NpcIsOwned(ctx) or false
end
local function lastAssistant(card)
    for i = #(type(card)=="table" and card.turns or {}),1,-1 do
        local t=card.turns[i]
        if t.role=="assistant" then
            local prior=card.turns[i-1]
            return tostring(t.text or ""), type(prior)=="table" and prior.role=="user" and tostring(prior.text or "") or ""
        end
    end
    return "",""
end
local ACK_WORDS={yes=true,aye=true,okay=true,ok=true,alright=true,good=true,job=true,admiral=true,captain=true,
    commander=true,thank=true,you=true,please=true,go=true,ahead=true,proceed=true,doit=true,["do"]=true,it=true,
    approved=true,agreed=true,very=true,well=true,make=true,so=true}
local function acknowledgement(s)
    local n=low(s); if #n>122 then return false end
    local any=false
    for w in n:gmatch("%a+") do if not ACK_WORDS[w] then return false end; any=true end
    return any
end
local function explicitCommission(s)
    return commissionFamily(s) and not denied(low(s)) and not information(s)
end
local function commissionContext(card,text)
    if explicitCommission(text) then return true end
    if not acknowledgement(text) then return false end
    local offer,prior=lastAssistant(card)
    return explicitCommission(offer) or (constructionRequest(offer) and explicitCommission(prior)) or false
end
function A.CaptainCommissionUnavailable(ctx,card,text,why)
    if not ownCaptain(ctx) then return false end
    if explicitCommission(text) then return true end
    if not commissionContext(card,text) then return false end
    local n=low(why)
    return n:find("construction",1,true) or n:find("commission",1,true) or n:find("shipyard",1,true)
        or n:find("build order",1,true) or n:find("new ships",1,true) or false
end
A.CAPTAIN_COMMISSION_NOTE = "I can't commission new ships for you. Please place that order with a ship dealer at a wharf or shipyard."
function A.CaptainCommissionCorrection(card)
    if type(card)=="table" and A.AddCardFact then
        A.AddCardFact(card,"[corrected] I cannot commission new ships through my command. No construction request was sent."
            .. " The commander must place the order with a ship dealer.","game_observed",9,"receipt")
    end
end
function A.CaptainCapabilityNote(ctx,card,text)
    if not ownCaptain(ctx) or not commissionContext(card,text) then return "" end
    return " SHIP COMMISSIONING: you cannot place a new-ship construction request through your command; do not offer or promise one."
        .. " The commander places new-ship orders with a ship dealer at a wharf or shipyard. Explain that plainly; do not blame"
        .. " missing local yards, construction modules or the commander's money. Organising existing ships, cargo purchases,"
        .. " repair/restocking and a builder seeking construction work are different supported actions. If your earlier offer"
        .. " said you could submit a ship construction request, correct it; his yes does not make that offer executable."
end
local function commissionOffer(s,inContext)
    if not (commissionFamily(s) or (inContext and constructionRequest(s))) or information(s) then return false end
    for clause in low(s):gsub("%s+but%s+","\n"):gsub("%s+however%s+","\n"):gmatch("[^\n]+") do
        if (commissionFamily(clause) or (inContext and constructionRequest(clause))) and not denied(clause) then
            for _, w in ipairs({"i can ","i could ","i will ","i'll ","i shall ","shall i ","may i ","can i ","we can ","we will ","we'll ","i have submitted", "i submitted"}) do
                if clause:find(w,1,true) then return true end
            end
        end
    end
    return false
end
local function holdPromise(s)
    local n = low(s)
    if denied(n) or information(s) then return false end
    local hasHold = n:find("%f[%a]hold%f[%A]") or n:find("%f[%a]holding%f[%A]")
        or n:find("staying put", 1, true) or n:find("stay here", 1, true)
        or n:find("stand by", 1, true) or n:find("standing by", 1, true)
    if not hasHold then return false end
    for _, w in ipairs({"i will ","i'll ","i shall ","i am ","i'm ","we will ","we'll ","we are ","we're ",
        "i have ordered","i ordered","holding position","holding here","staying put","standing by"}) do
        if n:find(w, 1, true) then return true end
    end
    return false
end
function A.CaptainCapabilityReply(reply,ctx,card,text,orderIssued)
    if not ownCaptain(ctx) then return reply end
    local inContext=commissionContext(card,text)
    local kept,cut,holdCut={},0,0
    for _, s in ipairs(sentences(reply)) do
        local n=low(s)
        local unavailable=ctx._commissionUnavailable and (n:find("no shipyard",1,true)
            or n:find("construction capability",1,true) or n:find("lack the capacity",1,true))
        if unavailable or commissionOffer(s,inContext) then
            cut=cut+1
        elseif ctx._commissionUnavailable and orderIssued == false and holdPromise(s) then
            cut=cut+1
            holdCut=holdCut+1
        else
            kept[#kept+1]=s
        end
    end
    if cut==0 and not ctx._commissionUnavailable then return reply end
    A.CaptainCommissionCorrection(card)
    if holdCut > 0 then log("CAPABILITY stripped " .. holdCut .. " unbacked hold claim(s) (zero ship orders issued)") end
    log("CAPABILITY corrected " .. cut .. " unsupported ship-commission offer(s)")
    local tail = A.CAPTAIN_COMMISSION_NOTE .. (holdCut > 0 and " No hold order was issued." or "")
    return table.concat(kept):gsub("%s+$","") .. (#kept>0 and " " or "") .. tail
end
function A.CaptainCapabilityTopics(topics,ctx,card,text,reply)
    if not ownCaptain(ctx) or type(topics)~="table" then return topics end
    local inContext=commissionContext(card,text) or commissionFamily(reply)
    local out={}
    for _, s in ipairs(topics) do
        if (commissionFamily(s) or (inContext and constructionRequest(s))) and not denied(low(s)) and not information(s) then
            log("CAPABILITY topic removed: unsupported ship commissioning")
        else out[#out+1]=s end
    end
    return out
end

-- HONEST-POWERS-1 live 801/804: quick-reply suggestions for a player governor must stay within
-- the office's real built powers (no unbuilt shipbuilding, drone fitting/orders, recruitment, or GOV 4 military command).
local GOV_DRONE_VERBS = { "assign", "fit", "equip", "order", "buy", "purchase", "deploy", "allocate",
    "supply", "restock", "deliver", "dispatch", "send", "transfer", "procure", "arrange", "install",
    "add", "provide", "acquire", "schedule", "track" }
local GOV_MIL_UNITS = { "fighter", "fighters", "warship", "warships", "destroyer", "destroyers",
    "corvette", "corvettes", "frigate", "frigates", "carrier", "carriers", "gunboat", "gunboats", "squadron", "battlegroup" }
local GOV_MIL_VERBS = { "send", "order", "deploy", "dispatch", "command", "task", "move", "patrol",
    "attack", "defend", "escort", "intercept", "engage", "launch" }
local GOV_RECRUIT_VERBS = { "recruit", "hire", "seat", "assign" }
local GOV_RECRUIT_ROLES = { "captain", "captains", "pilot", "pilots", "crew" }
local function ownGovernor(ctx)
    return type(ctx) == "table" and ctx.role == "manager" and tostring(ctx.real_facid or "") == "player"
        and tostring(ctx.gov or "") ~= "" and not ctx._gcNow and not ctx._ggNow
end
local function govInfoQuestion(s)
    local n = low(s):gsub("^%s+", "")
    for _, w in ipairs({ "who ", "what ", "where ", "when ", "why ", "how ", "which ",
        "explain ", "describe ", "tell me ", "report on ", "status of ", "list " }) do
        if n:sub(1, #w) == w then return true end
    end
    return false
end
local function anyWord(n, list)
    for _, w in ipairs(list) do if word(n, w) then return true end end
    return false
end
local function govUnsupportedTopic(s, gb)
    local n = low(s):gsub("\226\128\153", "'")
    if denied(n) then return nil end
    -- Non-existent order follow-ups stay blocked even when phrased as a status/what question.
    if gb.GOV6 ~= true and (n:find("drone order", 1, true) or n:find("drone fitting", 1, true)
        or n:find("drone delivery", 1, true) or n:find("drone deliveries", 1, true)
        or ((word(n, "drone") or word(n, "drones")) and word(n, "order"))) then
        return "unsupported station drone order"
    end
    if gb.GOV5 ~= true and (n:find("shipyard order", 1, true) or n:find("ship construction", 1, true)
        or n:find("shipbuilding order", 1, true)) then
        return "unsupported ship construction order"
    end
    if govInfoQuestion(s) then return nil end
    if gb.GOV5 ~= true and (commissionFamily(s) or constructionRequest(s)) then
        return "unsupported ship commissioning"
    end
    if gb.GOV6 ~= true and (word(n, "drone") or word(n, "drones")) and anyWord(n, GOV_DRONE_VERBS) then
        return "unsupported station drone fitting"
    end
    if anyWord(n, GOV_MIL_UNITS) and anyWord(n, GOV_MIL_VERBS)
        and not (word(n, "request") or n:find("ask military", 1, true) or n:find("ask command", 1, true)
            or word(n, "file") or word(n, "petition") or word(n, "appeal")) then
        return "outside governor military authority (GOV 4)"
    end
    if gb.GOV7 ~= true and (n:find("begin recruitment", 1, true) or word(n, "recruitment")
        or (anyWord(n, GOV_RECRUIT_VERBS) and anyWord(n, GOV_RECRUIT_ROLES))) then
        return "unsupported captain recruitment"
    end
    return nil
end
function A.OfficeCapabilityTopics(topics, ctx, card, text, reply)
    if not ownGovernor(ctx) or type(topics) ~= "table" then return topics end
    local baseGb = type(A.GOV) == "table" and type(A.GOV.build) == "table" and A.GOV.build or {}
    local gb = baseGb
    if not baseGb.GOV5 and A.GovShipOrderEnabled and A.GovShipOrderEnabled(ctx) then
        gb = {}
        for k, v in pairs(baseGb) do gb[k] = v end
        gb.GOV5 = true
    end
    local ok = lanes(ctx)
    local out = {}
    for _, s in ipairs(topics) do
        local why = govUnsupportedTopic(s, gb)
        if not why then
            local k, lane, backed = A.SuggestRead(s, ok)
            if k == "A" and not backed then
                why = "unbacked " .. tostring(lane)
            end
        end
        if why then
            log("CAPABILITY topic removed (governor): " .. why)
        else
            out[#out + 1] = s
        end
    end
    return out
end

-- #215 (1145): own captains opened 10 of 10 replies with "Commander," (#213) - the floor model copies its own last turns, so
-- the habit feeds itself. When the last reply in the record already opened with the same address, this one starts at its
-- first real word; the next may address him again, so the record shows variety instead of a chant.
A.REPLY_OPENERS = { "^Commander%s*[,:!%-]+%s*", "^Sir%s*[,:!%-]+%s*", "^Ma'am%s*[,:!%-]+%s*" }
local function openerEnd(s)
    for _, rx in ipairs(A.REPLY_OPENERS) do
        local _, e = tostring(s or ""):find(rx)
        if e then return e end
    end
end
function A.ReplyOpenerTrim(reply, turns)
    if type(reply) ~= "string" or type(turns) ~= "table" then return reply end
    local e = openerEnd(reply)
    if not e then return reply end
    local prev
    for i = #turns, 1, -1 do
        if type(turns[i]) == "table" and turns[i].role == "assistant" then prev = tostring(turns[i].text or "") break end
    end
    if not prev or not openerEnd(prev) then return reply end
    local rest = reply:sub(e + 1)
    if #rest < 12 then return reply end
    rest = rest:gsub("^%l", string.upper)
    log("opener trimmed: the last reply already opened with the same address")
    return rest
end

log("aic_replygate.lua loaded")
