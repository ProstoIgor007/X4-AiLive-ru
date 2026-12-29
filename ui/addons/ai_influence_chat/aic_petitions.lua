-- aic_petitions.lua - REP-PETITION (Ken 2026-11-06, decision ledger ref 119: "I'll take your recommendations and approve the config
-- settings, consider it decided").
-- A realm's representative can carry the commander's request to its council ONLY as a recorded petition:
--   1. the representative's reply carries it as a typed field (the model reports whether he agreed to carry it; it decides nothing
--      about the council) - offered only to a faction representative of a council realm, when the line names another realm;
--   2. code records it: the move asked for (peace, an alliance, a break, a denouncement, an ultimatum, war, a sanction warned or
--      lifted) against one other realm, by whom, in his own words. One open petition per realm (or three, by setting);
--   3. AT THEIR NEXT SITTING (default) the petition is owed a sitting (aic_strategy StratOwe - the councils' own protected path,
--      inside the request governor); ONLY WHEN THEY SIT ANYWAY waits for a sitting something else calls;
--   4. the council reads it beside its other facts (aic_claims ClaimsCouncilBlock) as his request only - it decides with its own
--      legal moves, nothing is forced;
--   5. the answer is read from the council's PUBLIC record of that sitting (aic_influence InfluenceSitting): the move asked for, made
--      -> GRANTED; something else -> DECLINED, with their own words; the step not open to them then -> NOT OPEN; agreed but refused
--      by the engine -> COULD NOT BE DONE. Two days without a sitting on it -> LAPSED;
--   6. the representative calls the commander back with the answer (comms_incoming, through the comms owner), and in later talk he
--      knows whether it is still before his council or how it was answered - he never says it was granted while it waits.
-- SETTINGS > POLITICAL > COUNCILS: "Petitions to a council" ON* / OFF; "A petition is answered" AT THEIR NEXT SITTING* / ONLY WHEN
-- THEY SIT ANYWAY; "Open petitions per realm" 1* / 3. Its own guarded card (aic_petitions). No model call of its own: it rides the
-- conversation reply and the council's own sitting. ASCII only in every literal.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][PETITION] " .. tostring(m)) end end
local function s(v) return (v == nil) and "" or tostring(v) end
local function now() return (GetCurTime and tonumber(GetCurTime())) or 0 end

A.PETITION = A.PETITION or {}
if A.PETITION.on == nil then A.PETITION.on = true end
if A.PETITION.answer == nil then A.PETITION.answer = 1 end   -- 1 AT THEIR NEXT SITTING* / 2 ONLY WHEN THEY SIT ANYWAY
if A.PETITION.open == nil then A.PETITION.open = 1 end       -- open petitions per realm: 1* / 3
if A.PETITION.carry == nil then A.PETITION.carry = 1 end     -- DEC-133 the carry roll: 1 BY YOUR STANDING* / 2 BY STANDING AND THEIR INTERESTS / 3 AS ANY PERSUASION
A.PETITION_K = { ttl = 2 * 86400, keep = 24, saidMax = 160, shownFor = 86400, asked = 12 }

-- the field's short words -> the council move asked for; and the moves at a sitting that grant it
A.PETITION_MOVE = { peace = "seek_peace", seek_peace = "seek_peace", accept_peace = "accept_peace", alliance = "offer_alliance",
    offer_alliance = "offer_alliance", break_alliance = "break_alliance", denounce = "denounce", ultimatum = "ultimatum",
    war = "declare_war", declare_war = "declare_war", lift_sanction = "lift_sanction", warn_sanction = "warn_sanction",
    sanction = "warn_sanction", accord="propose_accord", propose_accord="propose_accord" } -- CODEX ACCORDS A1
A.PETITION_GRANTS = { seek_peace = { seek_peace = true, accept_peace = true, demand_reparations = "on their terms" },
    accept_peace = { accept_peace = true, seek_peace = true }, offer_alliance = { offer_alliance = true, accept_alliance = true },
    break_alliance = { break_alliance = true }, denounce = { denounce = true, ultimatum = "further" }, ultimatum = { ultimatum = true },
    declare_war = { declare_war = true }, lift_sanction = { lift_sanction = true }, warn_sanction = { warn_sanction = true, impose_sanction = true } }
local GIST = { seek_peace = "offer peace to %s", accept_peace = "accept the peace %s offered", offer_alliance = "offer %s an alliance",
    break_alliance = "break the alliance with %s", denounce = "denounce %s", ultimatum = "issue an ultimatum to %s",
    declare_war = "declare war on %s", lift_sanction = "lift the sanction on %s", warn_sanction = "warn %s with a sanction" }

local function clean(v, n)
    local t = (s(v):gsub("[%c\"]", " "):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
    n = n or 120
    if #t > n then t = (t:sub(1, n - 3):gsub("%s+%S*$", "")) .. "..." end
    return t
end
local function fname(id)
    local p = A._strat and A._strat[id]
    if type(p) == "table" and p.name and p.name ~= "" then return tostring(p.name) end
    local ok, n = pcall(function() return A.FactionName and A.FactionName(id) end)
    return (ok and n and n ~= "") and tostring(n) or "another realm"
end
local function on()   -- read where it is used, every time
    return A.PETITION.on ~= false and A.PETITION.on ~= 0
end
local function cap()
    return (tonumber(A.PETITION.open) == 3) and 3 or 1
end
local function ago(t, tn)
    local h = math.floor(math.max(0, (tonumber(tn) or now()) - (tonumber(t) or 0)) / 3600)
    return (h < 1) and "within the hour" or (h .. " h ago")
end

-- pure: what the petition asks, in words ("offer peace to the Teladi Company")
function A.PetitionGist(p, nameOf)
    if type(p)=="table" and p.move=="propose_accord" then return "found a common-defence Accord with the Commander's realm" end
    if type(p)=="table" and p.move=="carry_accord_notice" then return "carry formal notice of withdrawal from the Accord" end
    nameOf = nameOf or fname
    return string.format(GIST[s(p and p.move)] or "act against %s", nameOf(p and p.about))
end

-- ---------------------------------------------------------------- the store (its own guarded card, merged never replaced)
local TOKEN = "aic_petitions"
local accordScope, accordRead
local function currentAccordScope()
    local status = A.JournalStatus and A.JournalStatus()
    local function valid(value)
        return type(value) == "string" and value:match("^%d+$") and value:find("[1-9]")
    end
    if status and valid(status.playId) and valid(status.branch) then return status.playId .. ":" .. status.branch end
end
local function validAccordRead(card, reason)
    if reason == "empty" then return card == nil end
    if reason ~= "ok" and reason ~= "journal" then return false end
    local current = A.NewCard and A.NewCard()
    return type(card) == "table" and type(card.list) == "table" and type(card.v) == "number"
        and type(current) == "table" and type(current.v) == "number" and card.v >= 1 and card.v <= current.v
        and type(card.seq) == "number" and card.seq >= 0 and card.seq < math.huge and card.seq % 1 == 0
end
A._pet = A._pet or { list = {}, seq = 0 }
local function save()
    if not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    c.v, c.list, c.seq = 1, A._pet.list, A._pet.seq
    c.asked = A._pet.asked   -- 454: the asks a representative would not carry (the DOSSIER record)
    return A.StoreCard(TOKEN, c)
end
A.PetitionSave = save
local function trim(list)
    while #list > A.PETITION_K.keep do
        local p = table.remove(list, 1)
        log("ARCHIVE " .. s(p.id) .. " (" .. s(p.fac) .. ": " .. s(p.move) .. " " .. s(p.about) .. ", " .. s(p.state) .. ") - the oldest of " .. (A.PETITION_K.keep + 1))
    end
end
function A.PetitionHydrate()
    if A._petHydrated or not A.LoadCard then return end
    A._petHydrated = true
    local requestedScope = currentAccordScope()
    A.LoadCard(TOKEN, function(card, raw, reason)
        if requestedScope and requestedScope == currentAccordScope() and accordScope == nil then
            accordScope, accordRead = requestedScope, validAccordRead(card, reason)
        end
        if type(card) == "table" and type(card.list) == "table" then
            local have, merged = {}, {}
            for _, p in ipairs(A._pet.list) do have[s(p.id)] = true end
            for _, p in ipairs(card.list) do
                if type(p) == "table" and p.fac and not have[s(p.id)]
                    and (p.move ~= "propose_accord" or (requestedScope and requestedScope == accordScope and accordRead)) then
                    merged[#merged + 1] = p
                end
            end
            for _, p in ipairs(A._pet.list) do merged[#merged + 1] = p end
            trim(merged)
            A._pet.list = merged
            A._pet.seq = math.max(tonumber(card.seq) or 0, tonumber(A._pet.seq) or 0)
            if type(card.asked) == "table" then
                local seen, all = {}, {}
                for _, a in ipairs(card.asked) do
                    if type(a) == "table" and a.fac then all[#all + 1] = a; seen[s(a.t) .. "|" .. s(a.rep)] = true end
                end
                for _, a in ipairs(A._pet.asked or {}) do if not seen[s(a.t) .. "|" .. s(a.rep)] then all[#all + 1] = a end end
                table.sort(all, function(x, y) return (tonumber(x.t) or 0) < (tonumber(y.t) or 0) end)
                while #all > A.PETITION_K.asked do table.remove(all, 1) end
                A._pet.asked = all
            end
        end
        log("petitions restored: " .. #A._pet.list)
    end)
end

-- 454 (live 453: Hola Ba refused to carry one, and the DOSSIER still read "Nothing has passed between you on record"): an ask a
-- representative would not carry, or left without a clear answer, is part of what passed between you - kept (12, saved) and drawn
-- on the DOSSIER record. Only an ask the reply answered through the field: a refusal in words alone is not guessed into the record.
local function noteAsk(f, who, move, about, why)
    A._pet.asked = A._pet.asked or {}
    local L = A._pet.asked
    L[#L + 1] = { t = now(), fac = f, rep = who, move = move, about = about, why = why }
    while #L > A.PETITION_K.asked do table.remove(L, 1) end
    save()
end

-- pure: the open petitions to realm fac (all realms when fac is nil)
function A.PetitionOpen(fac, list)
    local out = {}
    for _, p in ipairs(list or A._pet.list or {}) do
        if p.state == "open" and (fac == nil or p.fac == fac) then out[#out + 1] = p end
    end
    return out
end

-- ---------------------------------------------------------------- the representative's turn: the field offered, and what he knows
local function isRep(ctx)
    if type(ctx) ~= "table" or s(ctx.npc_owned) == "1" then return false end
    local r = s(ctx.role or ctx.npc_role):lower()
    return r == "faction representative" or r == "head of state"
end
local function sovConst(ctx, fac)
    if type(ctx) ~= "table" or s(ctx.role or ctx.npc_role):lower() ~= "head of state" then return nil end
    return A.FactionConstitution and A.FactionConstitution(fac) or nil
end
local function councilRealm(f)
    if f == "" or f == "player" or f == "xenon" or f == "khaak" then return false end
    local realms = (A.ClaimRealms and A.ClaimRealms()) or {}
    return realms[f] ~= nil
end
-- STORY-1 S4: may the commander ask this realm's representative to carry a petition now? -> true | false, why (nil = no word)
function A.PetitionCanAsk(f)
    f = s(f)
    if not on() or not councilRealm(f) then return false, nil end
    if #A.PetitionOpen(f) >= cap() then return false, fname(f) .. "'s council has your petition before it." end
    return true
end
A.PETITION_SCHEMA = ' "petition":{"move":"peace|accept_peace|alliance|break_alliance|denounce|ultimatum|war|lift_sanction|warn_sanction",'
    .. '"about":"<the other realm - never your own>","carry":true,"said":"<his request, short>"} - include this ONLY when the'
    .. " commander's LAST line asks YOU to take a request to your realm's council: that your realm make peace with, ally with, break"
    .. " with, denounce, threaten, go to war with, or warn or lift a sanction on ANOTHER realm. carry is true if you agree to put it"
    .. " before your council; false if you will not - and then say plainly that you will not take it to them (never promise to present"
    .. " it, pass it on or raise it). Only the council decides; never say it is granted or done."
-- ---------------------------------------------------------------- DEC-133 (Ken 2026-11-07): carrying it is a persuasion the dice judge
-- The roll stays (never dropped); your real standing with his realm adds merit - ALLIED +20, FRIENDLY +10, NEUTRAL 0, UNFRIENDLY -10,
-- HOSTILE -20 - and by setting the realm's own interest in what you ask adds up to +15. The dice (aic_uix DndTurnCheck, Codex) bound it
-- (-20..35) and keep the 95% ceiling and the repeat penalty. Ken's dice rule: it can never always work, and never never work.
A.PETITION_STAND = { { 0.50, 20 }, { 0.125, 10 }, { -0.125, 0 }, { -0.50, -10 } }
function A.PetitionStandMerit(rel)   -- pure: X4's relation (-1..1) -> merit; unknown = 0
    rel = tonumber(rel)
    if not rel then return 0 end
    for _, b in ipairs(A.PETITION_STAND) do if rel >= b[1] then return b[2] end end
    return -20
end

-- CODEX ACCORDS A1: resolve only the Commander's own founding proposal, never another realm's consent.
local function accordRequest(text)
    local x=" "..s(text):lower():gsub("[^%a' ]"," "):gsub("%s+"," ").." "
    if not x:find(" accord ",1,true) then return false end
    local verb=x:find(" propose ",1,true) or x:find(" found ",1,true) or x:find(" form ",1,true)
        or x:find(" found a ",1,true) or x:find(" founding ",1,true)
    if not verb then return false end
    -- An inquiry or quoted report is not an attempt to create an obligation.
    if x:match("^%s*what ") or x:match("^%s*how ") or x:match("^%s*why ") or x:match("^%s*who ")
        or x:find(" do not ",1,true) or x:find(" don't ",1,true) or x:find(" never ",1,true)
        or x:find(" no need to ",1,true) or x:find(" not with me ",1,true) or x:find(" not with us ",1,true)
        or x:find(" on behalf of ",1,true) or x:find(" i heard ",1,true) or x:find(" they proposed ",1,true) then return false end
    for _,phrase in ipairs({" with me "," with us "," with my realm "," with my faction "," between our realms ",
        " between our factions "," our realms "," our factions "," with you "," with your realm "}) do
        if x:find(phrase,1,true) then return true end
    end
    return false
end
local ACCORD_SCHEMA=' "petition":{"move":"propose_accord","about":"player","carry":true,"said":"<his proposal, short>"}'
    .." — only for his own founding proposal to your realm. The carry roll decides whether you put it before your council."
    .." Your agreement to carry is not signing: only the council chooses whether to sign, and an Accord exists only after confirmed founding."

local MOVE_WORDS = {
    { "break_alliance", { "break the alliance", "break their alliance", "break off", "break with", "end the alliance", "end their alliance" } },
    { "lift_sanction", { "lift the sanction", "lift their sanction", "lift sanction", "end the sanction" } },
    { "seek_peace", { "peace", "truce", "ceasefire", "cease fire", "end the war", "stop the war" } },
    { "offer_alliance", { "alliance", "ally with", "ally themselves", "allies with" } },
    { "denounce", { "denounce", "condemn" } },
    { "ultimatum", { "ultimatum" } },
    { "warn_sanction", { "sanction" } },
    { "declare_war", { "declare war", "go to war", "war on", "war against", "war with", "attack" } } }
function A.PetitionMoveOf(text)   -- pure: the move the commander's own words ask for, or nil
    local x = " " .. s(text):lower():gsub("[^%a ]", " "):gsub("%s+", " ") .. " "
    for _, mw in ipairs(MOVE_WORDS) do
        for _, w in ipairs(mw[2]) do if x:find(w, 1, true) then return mw[1] end end
    end
    return nil
end
local function griev(st, from, against)
    for _, g in ipairs((st and st.griev and st.griev[from]) or {}) do if type(g) == "table" and g.against == against then return true end end
    return false
end
-- pure: how well the move suits the council's own picture (pic = its strategy picture: rels, wars; st = the councils' state), 0..15.
-- Truth in the data: the council's own record only. Realm conditions stay in shadow, and nothing of it is said to anyone - it moves the odds.
function A.PetitionInterest(pic, move, about, st, fac)
    if type(pic) ~= "table" or not move or not about then return 0 end
    local REL = A.REL or { ALLY = 0.5, FRIEND = 0.01, WAR = -0.1 }
    local r = pic.rels and tonumber(pic.rels[about])
    local war = r ~= nil and r <= REL.WAR
    local d = 0
    if move == "seek_peace" or move == "accept_peace" then
        if war and A.ClaimWarWorn then d = tonumber(A.ClaimWarWorn(pic, about)) or 0 end   -- a realm losing its war wants peace
    elseif move == "declare_war" or move == "ultimatum" or move == "denounce" or move == "warn_sanction" then
        if r ~= nil and r >= 0.125 then return 0 end   -- friends are slow to turn on each other
        if r ~= nil and r < 0 then d = d + 10 end
        if griev(st, fac, about) then d = d + 5 end
    elseif move == "offer_alliance" then
        if war then return 0 end
        if type(pic.wars) == "table" and #pic.wars > 0 then d = d + 10 end   -- a realm at war needs friends
        if r ~= nil and r >= 0.125 then d = d + 5 end
    elseif move == "break_alliance" then
        if griev(st, fac, about) then d = d + 10 end
        if r ~= nil and r < 0.125 then d = d + 5 end
    elseif move == "lift_sanction" then
        if r ~= nil and r >= 0 then d = d + 5 end
    end
    return math.max(0, math.min(15, math.floor(d)))
end
-- the merit this turn's carry roll earns, by the setting (read where it is used). lastP = his latest petition there (a follow-up's subject)
-- DEC-133 custody (Codex FIX, replay 6/11 on 451-455: a dossier ask that named Terran got the field and the petition's merit; a
-- question filed with the dice off; a peace request filed war): the field and its odds ride only a real request to CARRY something -
-- the line asks it be taken to the council, names one move and one realm (or follows up a petition of his on record).
-- DEC-133 (Codex replays on 458-470): "council" alone counted - opinion and status questions got the field, "Do not carry a petition"
-- rolled and filed, "peace or war" filed the first move. A request is an affirmative ask to CARRY, not negated, naming one step.
local CARRY_ASK = { " carry ", " carrying ", " take it to", " take this to", " take my ", " take our ", " put it before", " put this before",
    " bring it before", " bring this before", " present it", " present this", " present my ", " present our ", " petition your ",
    " ask your council", " ask your leaders", " ask your government", " ask your rulers", " ask your realm", " ask them to",
    " urge your ", " persuade your ", " convince your ", " tell your council", " tell your leaders", " plead " }
local NEGATE = { " not ", " don't ", " dont ", " never ", " no need to " }
-- DEC-133 (Codex 472 replay): "Do not under any circumstances carry ..." passed a 14-letter window. A negation anywhere earlier in the
-- carry clause counts, unless one of these stands between it and the ask ("Do not hesitate, please carry it" is a request)
local UNNEGATE = { " but ", " however ", " instead ", " rather ", " please ", " just ", " so ", " now " }
local function negatedBefore(clause)   -- pure: the clause up to the ask word -> true when its last negation still governs the ask
    local last
    for _, ng in ipairs(NEGATE) do
        local from = 1
        while true do
            local a, b = clause:find(ng, from, true)
            if not a then break end
            if not last or b > last then last = b end
            from = a + 1
        end
    end
    if not last then return false end
    local tail = clause:sub(last)
    for _, r in ipairs(UNNEGATE) do if tail:find(r, 1, true) then return false end end
    return true
end
A.PETITION_TWO_STEPS = "two different steps named"
A.PETITION_DICE_RULE = "His request that you carry it to your council IS the persuasion the dice judge this turn, even when he asks it as a"
    .. " question: if it lands (SUCCESS, EXCEPTIONAL or PARTIAL) you agree to carry it - carry true - and you may still say what you think"
    .. " of it and that only the council decides; if it fails you refuse - carry false.\n"
-- DEC-133: "they have been at war with us for years" describes a war, it asks for none
local STATE_WAR = { " at war with ", " at war against ", " at war " }
local function movesOf(text)   -- the distinct moves named, each phrase counted once (end the war is peace, not war)
    local x = " " .. s(text):lower():gsub("[^%a ]", " "):gsub("%s+", " ") .. " "
    for _, w in ipairs(STATE_WAR) do
        while true do
            local a, b = x:find(w, 1, true)
            if not a then break end
            x = x:sub(1, a) .. string.rep(" ", b - a - 1) .. x:sub(b)
        end
    end
    local out, seen = {}, {}
    for _, mw in ipairs(MOVE_WORDS) do
        for _, w in ipairs(mw[2]) do
            local a, b = x:find(w, 1, true)
            if a then
                if not seen[mw[1]] then seen[mw[1]] = true; out[#out + 1] = mw[1] end
                x = x:sub(1, a - 1) .. string.rep(" ", b - a + 1) .. x:sub(b + 1)
            end
        end
    end
    return out, x
end
-- pure: does this line ask for something to be carried to the council at all (asked, negated or naming two steps)? The claims
-- reader skips such a line when it falls back to the commander's own words (live #1109b520 W-16)
function A.PetitionIsCarryAsk(text)
    local x = " " .. s(text):lower():gsub("[^%a' ]", " "):gsub("%s+", " ") .. " "
    for _, w in ipairs(CARRY_ASK) do if x:find(w, 1, true) then return true end end
    return accordRequest(text)
end
function A.PetitionRequestOf(text, f, lastP)   -- pure-ish (reads the realm list): -> { move, about [, followup] } or nil, why
    -- sentence marks stay as "|" so the carry clause can be found; every other non-letter is a space
    local x = " " .. s(text):lower():gsub("[%.;!%?]", " | "):gsub("[^%a'| ]", " "):gsub("%s+", " ") .. " "
    local at
    for _, w in ipairs(CARRY_ASK) do
        local p = x:find(w, 1, true)
        if p and (not at or p < at) then at = p end
    end
    local founding = accordRequest(text)
    if not at and founding then at = 1 end -- Direct proposal still asks the representative to carry it.
    if not at then return nil, "the line asks nothing be carried" end
    local cs = 1   -- the carry clause starts after the last sentence mark before the ask
    for i = at, 1, -1 do if x:sub(i, i) == "|" then cs = i; break end end
    if negatedBefore(x:sub(cs, at)) then return nil, "the line asks that nothing be carried" end
    -- two different steps: anywhere in the line with "or" (the 472 rule), or inside the request itself whatever joins them
    local ce = x:find("|", at, true) or #x
    local moves, asked = movesOf(text), movesOf(x:sub(at, ce))
    if (#moves >= 2 and x:find(" or ", 1, true)) or #asked >= 2 then return nil, A.PETITION_TWO_STEPS end
    if founding then
        if #moves > 0 then return nil, A.PETITION_TWO_STEPS end
        return { move = "propose_accord", about = "player" }
    end
    local move = A.PetitionMoveOf(text)
    local named = A.ClaimRealmsNamed and A.ClaimRealms and A.ClaimRealmsNamed(text, A.ClaimRealms(), f)
    local n = type(named) == "table" and #named or 0
    if move and n == 1 then return { move = move, about = named[1] } end
    if n == 0 and not move and type(lastP) == "table" and lastP.move and lastP.about then
        return { move = lastP.move, about = lastP.about, followup = true }   -- "take it to them again": his petition on record
    end
    return nil, (not move) and "no move named" or ((n == 0) and "no realm named" or "more than one realm named")
end
-- PETITION-CARRY-ODDS (Ken 2026-11-08 "Yes"): the messenger is the easy step, the council the hard one. BY STANDING*: allied 75,
-- friendly 60, neutral 40, unfriendly 20, hostile 5; HARDER: half those; AS ANY PERSUASION: today's persuade odds with the DEC-133
-- standing merit. Their interests add up to +15 in every mode; only asking for the same petition again costs -10 each.
A.PETITION_CARRY_BASE = { { 0.50, 75, "allied" }, { 0.125, 60, "friendly" }, { -0.125, 40, "neutral" }, { -0.50, 20, "unfriendly" } }
function A.PetitionCarryBase(rel)   -- pure: X4's relation -> base chance, band; unknown reads neutral
    rel = tonumber(rel)
    if not rel then return 40, "neutral" end
    for _, b in ipairs(A.PETITION_CARRY_BASE) do if rel >= b[1] then return b[2], b[3] end end
    return 5, "hostile"
end
function A.PetitionPriorSame(f, move, about, asked, list)   -- pure: how often this realm was asked for this petition before
    local n = 0
    for _, L in ipairs({ asked or {}, list or {} }) do
        for _, a in ipairs(L) do
            if type(a) == "table" and a.fac == f and a.about == about
                and (a.move == move or ((a.move == "seek_peace" or a.move == "accept_peace") and (move == "seek_peace" or move == "accept_peace"))) then
                n = n + 1
            end
        end
    end
    return n
end
-- the odds of this turn's carry roll, by the setting (read where it is used). -> merit, why, parts, chance (nil = today's rule)
function A.PetitionCarryMerit(f, req)
    local mode = tonumber(A.PETITION.carry) or 1
    local move, about = req and req.move, req and req.about
    local okR, rel = pcall(function() return A.SupplyRelOf and A.SupplyRelOf(f) end)
    rel = okR and rel or nil
    -- live #1108b451: right after /reloadui the live census (A._strat) is empty until its next pass - interest read 0 for a
    -- Terran peace petition the stored war picture supports at 15. ClaimPics gives the census, or the stored wars meanwhile.
    local pics = (A.ClaimPics and A.ClaimPics()) or A._strat or {}
    local i = A.PetitionInterest(pics[f], move, about, A._stratSt, f)
    -- DEC-118 half 1: a secret of theirs you hold is leverage with their realm (SECRET +10, TOP SECRET +15; the dice and cap stay)
    local okS, held = pcall(function() return A.WorldSecretHeldFrom and A.WorldSecretHeldFrom(f) end)
    held = okS and tonumber(held) or 0
    local sec = (held >= 3) and 15 or ((held == 2) and 10 or 0)
    local swhy = (sec > 0) and (", their secret you hold +" .. sec) or ""
    if mode == 3 then
        local st = A.PetitionStandMerit(rel)
        return st + i + sec, "as any persuasion: standing " .. st .. ", interest " .. i .. swhy, { mode = 3, stand = st, interest = i, secret = sec }, nil
    end
    local base, band = A.PetitionCarryBase(rel)
    if mode == 2 then base = math.floor(base / 2) end
    local prior = A.PetitionPriorSame(f, move, about, A._pet.asked, A._pet.list)
    return 0, band .. " " .. base .. ", interest " .. i .. swhy .. ", asked before " .. prior,
        { mode = mode, base = base, band = band, interest = i, prior = prior, secret = sec }, base + i + sec - 10 * prior
end
local function trimmed(v) return (s(v):gsub("^%s+", ""):gsub("%s+$", "")) end
-- pure: the CHECK row's reason for this line's carry roll, in the player's words (UX, live 451: "Persuade - 5% chance" said
-- nothing of the +20 the setting promises, nor of the -40 four earlier asks cost). nil when this line asked no carry.
function A.PetitionCheckWhy(line, w)
    w = w or A._petCarryWhy
    if type(w) ~= "table" or trimmed(w.line) == "" or trimmed(line) ~= trimmed(w.line) then return nil end
    local p, bits = (type(w.parts) == "table") and w.parts or {}, {}
    local n
    if p.mode == 3 then
        local st = tonumber(p.stand) or 0
        bits[#bits + 1] = "weighed as any persuasion: your standing " .. ((st >= 0) and ("+" .. st) or tostring(st))
        n = math.max(0, math.floor(tonumber(w.prior) or 0))   -- today's rule: every earlier persuasion of this person counts
    else
        bits[#bits + 1] = "carrying a petition: " .. s(p.band) .. " " .. math.floor(tonumber(p.base) or 0) .. ((p.mode == 2) and " (harder)" or "")
        n = math.max(0, math.floor(tonumber(p.prior) or 0))   -- by standing: only this petition asked again counts
    end
    if (tonumber(p.interest) or 0) > 0 then bits[#bits + 1] = "their interests +" .. math.floor(p.interest) end
    if (tonumber(p.secret) or 0) > 0 then bits[#bits + 1] = "their secret you hold +" .. math.floor(p.secret) end
    if n > 0 then
        local what = (p.mode == 3) and "asked" or "asked for this"
        bits[#bits + 1] = ((n == 1) and (what .. " once before") or (what .. " " .. n .. " times before")) .. " -" .. (10 * n)
    end
    return table.concat(bits, "; ")
end

-- what the representative is told on this turn (aic_claims ClaimSchemaFor prefixes it). -> text ("" for nothing), offer
-- offer (DEC-133, read by the paired dice step): { carryAsk = true, merit } when the field is offered; { carryAsk = false, closed = true }
-- when a genuine single request was resolved but cannot be carried (no census yet, a step closed to them: no persuasion roll);
-- { carryAsk = false } on any other
-- turn with a representative (the step after the dice still hands his reply here, so an OFF or unoffered petition keeps its record line)
local function accordAwaitingConfirmation(p)
    return p.move == "propose_accord" and A.TreatyPetitionPending and A.TreatyPetitionPending(p)
end

-- A declaration of withdrawal is itself the act. Reported speech, hypotheticals and mixed requests do not deliver it.
local function noticeSpeech(text)
    local line=trimmed(text):lower():gsub("%s+"," ")
    local bare=line:gsub("%.$","")
    local words=bare:match("^i (.+)$") or bare:match("^we (.+)$")
    if words then
        words=words:gsub("^hereby ","")
        if words=="give formal notice of withdrawal from the accord" then return "direct" end
        if words=="give formal notice that i am withdrawing from the accord"
            or words=="give formal notice that we are withdrawing from the accord" then return "direct" end
    end
    local carry=line:match("^please carry (.-)%.?$") or line:match("^will you carry (.-)%??$")
    if carry=="my formal notice of withdrawal from the accord to your council"
        or carry=="our formal notice of withdrawal from the accord to your council" then return "carry" end
end
local function noticeRecipient(ctx,f)
    if ctx.courier then return nil,"This is not a direct conversation with the representative" end
    if A.TreatyNoticeRecipient then return A.TreatyNoticeRecipient(f,s(ctx.npc_seed or ctx.seed)) end
    return nil,"The Accord's record is unavailable"
end
local function noticeContext(T,f,route)
    local cid,why,identity=noticeRecipient(T.ctx,f)
    local offer={noticeRoute=route,accordId=cid,accordScope=identity,carryAsk=false,closed=true}
    if not cid then
        return "\nFormal notice cannot be received in this conversation. "..why..". Do not say it arrived.",offer
    end
    if route=="direct" then
        return "\nThe commander is giving your realm formal notice of withdrawal. No consent or persuasion is required."
            .." Acknowledge his words. The notice has yet to be entered and his obligations continue.",offer
    end
    if not on() or not councilRealm(f) then return "\nYou cannot carry this notice to your council. Say so plainly.",offer end
    local req={move="carry_accord_notice",about="player"}
    local merit,_,parts,chance=A.PetitionCarryMerit(f,req)
    local ok,prior=pcall(function() return A.DndPolicyAttempts and A.DndPolicyAttempts("persuade",T.card) end)
    A._petCarryWhy={line=s(T.text),parts=parts,prior=(ok and tonumber(prior)) or 0}
    offer.carryAsk,offer.closed,offer.merit,offer.chance=true,false,merit,chance
    local rule=A.DND_ENABLED~=false and A.PETITION_DICE_RULE or ""
    return "\nThe commander asks you to take his formal notice to your own council. This is a request to carry it."
        .." The council cannot veto his withdrawal. Do not say it is entered yet.\n"..rule
        ..' "petition":{"move":"carry_accord_notice","about":"player","carry":true} - carry true if you agree, false if you refuse.',offer
end

local ACCORD_NO_DATE = " No date is confirmed. If asked when, explain that it is uncertain; do not give a date or a waiting period."

function A.PetitionContextFor(T)
    if type(T) ~= "table" or not isRep(T.ctx) then return "" end
    local f = s(T.ctx.real_facid)
    if f == "" or f == "player" then return "" end
    local route=noticeSpeech(T.text)
    if route then return noticeContext(T,f,route) end
    local NO = { carryAsk = false }
    if not on() or not councilRealm(f) then
        -- live #1106b355 (OFF): Tammanckoknnid rolled a persuade SUCCESS and said "I will carry your petition to the council" - with
        -- petitions OFF nothing carries it. OFF means representatives carry no requests: he is told so, and says so. The same for a
        -- realm that sits no council in AiLive (live: the Alliance of the Word - "I can carry it through the proper channels").
        local namedOff = A.ClaimNamesRealm and A.ClaimNamesRealm((A.KnowSaid and (A.KnowSaid(T.text))) or T.text, A.ClaimRealms(), f)
        if not namedOff and not accordRequest(T.text) then return "", NO end
        return "\nYou do not carry the commander's requests to your council: if he asks you to take one to them, say plainly that you"
            .. " will not - never promise to present, pass on or raise it with them.", NO
    end
    A.PetitionSweep(now())
    local L, tn, lastP = {}, now(), nil
    for _, p in ipairs(A._pet.list) do
        if p.fac == f then
            if not lastP or (tonumber(p.t) or 0) >= (tonumber(lastP.t) or 0) then lastP = p end
            if p.state == "open" then
                local signing = accordAwaitingConfirmation(p)
                local status = signing and ". Your council agreed to sign. Founding still awaits confirmation."
                    or ". It has NOT been answered yet - do not say it was granted or refused."
                if p.move == "propose_accord" then
                    if not signing then
                        status = status .. (p.owed and " Your council owes this petition a sitting."
                            or " It waits until your council sits on its own.")
                    end
                    status = status .. ACCORD_NO_DATE
                end
                L[#L + 1] = "- before your council since " .. ago(p.t, tn) .. ": the commander asks that your realm " .. A.PetitionGist(p) .. status
            elseif tn - (tonumber(p.answered) or 0) <= A.PETITION_K.shownFor then
                L[#L + 1] = "- your council answered his petition that your realm " .. A.PetitionGist(p) .. ": " .. s(p.outcome)
            end
        end
    end
    local text = ""
    if #L > 0 then text = "\nTHE COMMANDER'S PETITIONS TO YOUR COUNCIL (the record):\n" .. table.concat(L, "\n") end
    local named = A.ClaimNamesRealm and A.ClaimNamesRealm((A.KnowSaid and (A.KnowSaid(T.text))) or T.text, A.ClaimRealms(), f)
    -- live #1106b358: "You know what I want" (no realm named) after a petition answered that hour - Imanckabssit promised "I shall
    -- present your petition to the council" with no field offered, so nothing was recorded. A follow-up to a petition of the last day
    -- is offered the field too: a promise to carry it again becomes a real petition (or a refusal on record)
    if not named and #L == 0 and not accordRequest(T.text) then return text, NO end
    if #A.PetitionOpen(f) >= cap() then
        return text .. "\nA petition of his is already before your council: if he asks for another, tell him it must wait for that answer.", NO
    end
    local req, rwhy = A.PetitionRequestOf((A.KnowSaid and (A.KnowSaid(T.text))) or T.text, f, lastP)
    if not req then
        log("PETITION field not offered to " .. f .. "'s representative - " .. s(rwhy))
        if rwhy == A.PETITION_TWO_STEPS then
            return text .. "\nHe named two different steps for your council: ask him which one he wants carried before you agree to carry anything.", NO
        end
        return text, NO
    end
    -- DEC-133 (live P-5 at 454365, before the first census after a reload): with no picture of the realm yet a locked target was offered
    if not (type(A._strat) == "table" and A._strat[f]) then
        log("PETITION field not offered to " .. f .. "'s representative - no current picture of their council yet (the census comes within minutes of a reload)")
        -- DEC-133 pairing (Codex 774a33c9): a resolved request that cannot be carried is no persuasion attempt - closed = no dice
        return text .. "\nYou have not yet had your realm's latest word on how it stands: if he asks you to carry a request, tell him you must first"
            .. " learn how things stand before you carry anything - do not promise to.", { carryAsk = false, closed = true }
    end
    local stepOk, stepWhy = A.PetitionStepOpen(f, req)
    if not stepOk then
        log("PETITION field not offered to " .. f .. "'s representative - not a step open to their council now: " .. s(stepWhy))
        return text .. "\nThe commander asks that your realm " .. A.PetitionGist(req) .. ". That is no step your council can take now"
            .. (stepWhy and (" - " .. stepWhy) or "") .. ": tell him so plainly, in your own words, and do not promise to carry it.",
            { carryAsk = false, closed = true }
    end
    A._petOffered = s(T.text)
    local merit, mwhy, mparts, mchance = A.PetitionCarryMerit(f, req)
    -- the CHECK row (aic_chan) says why: the parts this turn's roll is given, and the earlier asks the dice will count
    local okA, prior = pcall(function() return A.DndPolicyAttempts and A.DndPolicyAttempts("persuade", T.card) end)
    A._petCarryWhy = { line = s(T.text), parts = mparts, prior = (okA and tonumber(prior)) or 0 }
    log("PETITION field offered to " .. f .. "'s representative (" .. (named and "the line names another realm" or "a petition of his is on their record")
        .. ") - carry roll " .. (mchance and ("chance " .. mchance) or ("merit " .. merit)) .. " (" .. mwhy .. ")")
    -- live #1109b522 (Terrel Gerra, carry rolls EXCEPTIONAL and SUCCESS, refused both times): "Will you carry ...?" read as a question,
    -- which the dice text says is no attempt - the request to carry IS the attempt the dice judged; dice OFF keeps his own word
    local diceRule = (AI_Influence.DND_ENABLED ~= false) and A.PETITION_DICE_RULE or ""
    local c = sovConst(T.ctx, f)
    if c then
        if c.binds == "now" then
            text = text .. "\nCONSTITUTIONAL AUTHORITY: as " .. c.ruler_title .. " (" .. c.government
                .. "), your word commits your realm directly through its validated execution lane; agreeing (carry:true) queues a sovereign decree, refusing (carry:false) rejects it. Never claim ships or credits are created or already delivered before execution."
        else
            text = text .. "\nCONSTITUTIONAL AUTHORITY: under " .. c.government
                .. ", your word is a pledge pending ratification by " .. c.check_body
                .. "; agreeing (carry:true) puts it before them for a vote, never say it is bound until ratified."
        end
    end
    if req.move == "propose_accord" then
        local timing = (tonumber(A.PETITION.answer) ~= 2 and A.StratOwe)
            and " If you carry the petition and it is recorded, your council owes it a sitting."
            or " If you carry the petition, it waits until your council sits on its own."
        text = text .. "\nACCORD TIMING:" .. timing .. ACCORD_NO_DATE
    end
    return text .. "\n" .. diceRule .. (req.move=="propose_accord" and ACCORD_SCHEMA or A.PETITION_SCHEMA), { carryAsk = true, merit = merit, chance = mchance, move = req.move, about = req.about }
end

-- pure: one reply field -> a petition record, or nil and why
function A.PetitionRead(field, fac, realms)
    if type(field) ~= "table" then return nil, "no field" end
    local move = A.PETITION_MOVE[s(field.move):lower()]
    if not move then return nil, "an unknown request '" .. clean(field.move, 24) .. "'" end
    if field.carry == false or s(field.carry):lower() == "false" then return nil, "the representative refused to carry it" end
    -- DEC-133: only his explicit yes carries it (boolean true or the string "true"); left out or "maybe" is no answer
    if field.carry ~= true and s(field.carry):lower() ~= "true" then return nil, "no clear answer whether he carries it" end
    local about
    if move=="propose_accord" then
        if s(field.about):lower()~="player" then return nil,"a founding proposal must name your own realm" end
        about="player"
    else about=A.ClaimRealmOf and A.ClaimRealmOf(field.about,realms or {}) end
    if not about then return nil, "no single realm called '" .. clean(field.about, 40) .. "'" end
    if about == fac then return nil, "a request about their own realm" end
    return { move = move, about = about }
end

-- called from aic_claims ClaimsFromReply (the reply hook in aic_uix) on a turn the dice step did not pair, or from PetitionAfterRoll
-- below with gate = { receipt, offered } (DEC-133): the field recorded, its sitting owed. -> the petition or nil
local CARRIED = { EXCEPTIONAL = true, SUCCESS = true, PARTIAL = true }
local function carryFailure(receipt,offered)
    if not offered then return "no petition was asked of him on this turn" end
    if A.DND_ENABLED==false then return nil end
    if type(receipt)~="table" then return "no persuasion was weighed on this turn" end
    if receipt.held then return "he held to an earlier refusal" end
    if not CARRIED[s(receipt.verdict):upper()] or tonumber(receipt.roll)==nil then
        return "the persuasion did not land ("..s(receipt.verdict)..")"
    end
end
local function noticeAfterRoll(raw,ctx,text,decode,receipt,offer)
    if not isRep(ctx) or noticeSpeech(text)~=offer.noticeRoute then return nil end
    local function record(line)
        if A.ChanRecordAfterReply then pcall(A.ChanRecordAfterReply,ctx.target,line) end
    end
    local f=s(ctx.real_facid)
    local cid,why,identity=noticeRecipient(ctx,f)
    if not cid or cid~=offer.accordId or identity~=offer.accordScope then
        record("[No formal notice delivered: "..(why or "the membership record has changed")..".]")
        return nil
    end
    if offer.noticeRoute=="carry" then
        local obj=raw
        if type(raw)~="table" and type(decode)=="function" then
            local ok,out=pcall(decode,s(raw));obj=ok and out or nil
        end
        local field=type(obj)=="table" and obj.petition
        local replied=type(field)=="table" and field.move=="carry_accord_notice" and field.about=="player"
            and type(field.carry)=="boolean"
        local weighed=type(receipt)=="table" and receipt.kind=="persuade" and receipt or nil
        if not on() or not councilRealm(f) or carryFailure(weighed,offer.carryAsk==true) or not replied or not field.carry then
            if replied and offer.carryAsk and on() then
                noteAsk(f,clean(ctx.target,60),"carry_accord_notice","player","would not carry it")
            end
            record("[Not carried: "..fname(f).."'s council has received no formal notice through this request.]")
            return nil
        end
    end
    local sent,result=A.TreatyGiveNotice("player",cid)
    if sent then
        record("[Formal notice awaits confirmation. The Accord remains in force.]")
    else
        record("[No formal notice delivered: "..s(result)..".]")
    end
end
function A.PetitionFromReply(raw, ctx, text, token, decode, gate)
    if not isRep(ctx) then return nil end
    if not on() then   -- OFF: nothing is carried; a reply that says it carries one anyway gets the record under it
        local o = raw
        if type(raw) ~= "table" and type(decode) == "function" then local ok, d = pcall(decode, s(raw)); o = ok and d or nil end
        local fld = type(o) == "table" and o.petition or nil
        if type(fld) == "table" and fld.carry ~= false and s(fld.carry):lower() ~= "false" and A.ChanRecordAfterReply then
            pcall(A.ChanRecordAfterReply, ctx.target, "[No petition: petitions to a council are switched off - nothing was put before them.]")
            log("PETITION not recorded - petitions are OFF (" .. s(ctx.real_facid) .. ", " .. s(ctx.target) .. ")")
        end
        return nil
    end
    local f = s(ctx.real_facid)
    if not councilRealm(f) then return nil end
    local obj = raw
    if type(raw) ~= "table" then
        if type(decode) ~= "function" then return nil end
        local ok, o = pcall(decode, s(raw))
        obj = ok and o or nil
    end
    local field = type(obj) == "table" and obj.petition or nil
    if type(field) ~= "table" then
        if A._petOffered == s(text) then log("PETITION field was offered to " .. f .. " but the reply carried none") end
        return nil
    end
    local rec, why = A.PetitionRead(field, f, A.ClaimRealms())
    -- live #1106b353: a failed persuade, carry=false, and his words still promised to "present your suggestion to the council" -
    -- the record under his reply says what really happened (record lines keep dialogue honest)
    local who, realm = clean(ctx.target, 60), fname(f)
    local function record(line) if A.ChanRecordAfterReply then pcall(A.ChanRecordAfterReply, ctx.target, line) end end
    if not rec then
        log("PETITION not recorded - " .. s(why) .. " (" .. f .. ", " .. s(ctx.target) .. ")")
        local mv = A.PETITION_MOVE[s(field.move):lower()]
        local ab = A.ClaimRealmOf and A.ClaimRealmOf(field.about, A.ClaimRealms() or {}) or nil
        if mv == "propose_accord" and type(gate) == "table" and gate.move == mv and gate.about == "player" then ab = "player" end
        if why == "the representative refused to carry it" then
            record("[No petition: " .. who .. " did not agree to take your request to the council of " .. realm .. ". Nothing was put before them.]")
            noteAsk(f, who, mv, ab, "would not carry it")
        elseif why == "no clear answer whether he carries it" then
            record("[No petition: " .. who .. " gave no clear answer to taking your request to the council of " .. realm .. ". Nothing was put before them.]")
            noteAsk(f, who, mv, ab, "no clear answer")
        end
        return nil
    end
    if rec.move=="propose_accord" then -- CODEX ACCORDS A1: no inferred player consent or unpaired model-only founding
        local actual=A.PetitionRequestOf(text,f)
        if type(gate)~="table" or gate.offered~=true or not actual or actual.move~="propose_accord" or actual.about~="player"
            or gate.move~="propose_accord" or gate.about~="player" or not A.PetitionAccordReady() then
            record("[No founding proposal: no clear proposal of yours was carried on this turn.]");return nil
        end
    end
    -- DEC-133 custody: the reply files only what the commander asked (peace sought or accepted are one request)
    if type(gate) == "table" and gate.move and gate.about then
        local peace = { seek_peace = true, accept_peace = true }
        if not (rec.about == gate.about and (rec.move == gate.move or (peace[rec.move] and peace[gate.move]))) then
            log("PETITION not recorded - the reply asks " .. s(rec.move) .. " about " .. s(rec.about) .. ", the commander asked " .. s(gate.move)
                .. " about " .. s(gate.about) .. " (" .. f .. ", " .. s(ctx.target) .. ")")
            record("[No petition: what " .. who .. " agreed to carry was not what you asked. Nothing was put before them.]")
            return nil
        end
    end
    A.PetitionSweep(now())
    if #A.PetitionOpen(f) >= cap() then
        log("PETITION not recorded - " .. f .. " already has " .. cap() .. " open")
        record("[No petition: one of yours already waits on the council of " .. realm .. ".]")
        return nil
    end
    for _, p in ipairs(A.PetitionOpen(f)) do
        if p.move == rec.move and p.about == rec.about then
            log("PETITION " .. p.id .. " already asks that")
            record("[Already before their council: your petition that " .. realm .. " " .. A.PetitionGist(p) .. ".]")
            return p
        end
    end
    -- DEC-133: the paired turn files it only on its own grounded persuade result - a landed roll (EXCEPTIONAL, SUCCESS or PARTIAL)
    -- and his explicit yes. A failed, catastrophic, held or missing roll carries nothing: the record under his reply says so. With the
    -- dice switched off by the commander, his word decides, as it does for every persuasion then.
    if type(gate) == "table" then
        local rc = gate.receipt
        local no = carryFailure(rc,gate.offered)
        if no then
            log("PETITION not recorded - " .. no .. " (" .. f .. ", " .. s(ctx.target) .. ")")
            record("[Not carried: " .. who .. " will not take your request to the council of " .. realm .. ". Nothing was put before them.]")
            if gate.offered then noteAsk(f, who, rec.move, rec.about, "would not carry it") end
            return nil
        end
        if type(rc) == "table" then log("PETITION carried on a " .. s(rc.verdict) .. " (" .. s(rc.roll) .. " against " .. s(rc.chance) .. "%)") end
    end
    local said = clean((A.KnowSaid and (A.KnowSaid(text))) or text, A.PETITION_K.saidMax)   -- his own words
    if said == "" then said = clean(field.said, A.PETITION_K.saidMax) end
    A._pet.seq = (tonumber(A._pet.seq) or 0) + 1
    local p = { id = "P-" .. A._pet.seq, t = now(), fac = f, rep = clean(ctx.target, 60), move = rec.move, about = rec.about,
                said = said, state = "open", tk = s(token) }
    local c = sovConst(ctx, f)
    if c then
        p.role = "head of state"
        p.binds = c.binds
        p.check_body = c.check_body
        p.commitment = (c.binds == "now") and "bound" or "pending_ratification"
    end
    if rec.move=="propose_accord" then -- CODEX ACCORDS A1: actual landed carry precedes this call
        local filed,why
        if A.TreatyPetitionFiled then
            filed,why=A.TreatyPetitionFiled(p,function()
                local before=A._pet.list
                local keep={}
                for i=math.max(1,#before-A.PETITION_K.keep+2),#before do keep[#keep+1]=before[i] end
                keep[#keep+1]=p
                A._pet.list=keep
                if save()==true then return true end
                A._pet.list=before
                return false
            end)
        end
        if not filed then record("[No founding proposal: "..s(why or "the terms could not be put before their council")..".]");return nil end
    else
        table.insert(A._pet.list, p)
        trim(A._pet.list)
    end
    local how = "waits for a sitting"
    if c and c.binds == "now" then
        if A.StratOwe then
            local ok, owed = pcall(A.StratOwe, f, "sovereign decree by " .. p.rep .. ": that we " .. A.PetitionGist(p))
            if ok and owed then p.owed = true; how = "sovereign decree queued" end
        end
        -- build 1022 (#161 review P2): "dispatched" only when the council's lane really admitted it
        record("[Commitment bound (sovereign decree): " .. who .. " commits " .. realm .. " to " .. A.PetitionGist(p)
            .. (p.owed and " - dispatched to the realm decision lane for validated execution.]"
                or " - it binds the realm, but their council cannot take it up yet; it goes before them when they next sit.]"))
    elseif c then
        if tonumber(A.PETITION.answer) ~= 2 and A.StratOwe then
            local ok, owed = pcall(A.StratOwe, f, "pledge pending ratification by " .. c.check_body .. ", from " .. p.rep .. ": that we " .. A.PetitionGist(p))
            if ok and owed then p.owed = true; how = "a sitting is owed" end
        end
        record("[Pledge recorded (pending ratification): " .. who .. " brings your request before " .. c.check_body .. " of " .. realm
            .. " - that they " .. A.PetitionGist(p) .. ". Not bound until ratified " .. (p.owed and "at their next sitting" or "when they next sit") .. ".]")
    else
        if tonumber(A.PETITION.answer) ~= 2 and A.StratOwe then
            local ok, owed = pcall(A.StratOwe, f, "the commander's petition, carried by " .. p.rep .. ": that we " .. A.PetitionGist(p))
            if ok and owed then p.owed = true; how = "a sitting is owed" end
        end
        record("[Petition recorded: " .. who .. " takes your request to the council of " .. realm .. " - that they " .. A.PetitionGist(p)
            .. ". Their answer comes " .. (p.owed and "at their next sitting" or "when they next sit") .. ".]")
    end
    log("PETITION " .. p.id .. " recorded: the commander asked " .. f .. " (" .. p.rep .. ") that it " .. A.PetitionGist(p) .. " - " .. how
        .. ": \"" .. said .. "\"")
    save()
    return p
end

-- DEC-133: the paired dice step (aic_uix, Codex) hands over this turn's reply once, after its grounded roll.
-- receipt = { kind, chance, roll, verdict, held } (nil when no persuasion was weighed); offer = PetitionContextFor's second result
function A.PetitionAfterRoll(raw, ctx, text, token, decode, receipt, offer)
    if type(offer) ~= "table" then return nil end
    if offer.noticeRoute then return noticeAfterRoll(raw,ctx,text,decode,receipt,offer) end
    return A.PetitionFromReply(raw, ctx, text, token, decode, { receipt = receipt, offered = offer.carryAsk == true, move = offer.move, about = offer.about })
end

-- ---------------------------------------------------------------- the council reads it (aic_claims ClaimsCouncilBlock appends this)
function A.PetitionCouncilLines(fac, t)
    if not on() then return nil end
    t = tonumber(t) or now()
    A.PetitionSweep(t)
    local L = {}
    for _, p in ipairs(A.PetitionOpen(s(fac))) do
        p.read = p.read or t
        if p.move=="propose_accord" then accord=true end
        if p.commitment == "bound" then
            L[#L + 1] = "- SOVEREIGN DECREE by " .. s(p.rep) .. ", " .. ago(p.t, t) .. ": commits your realm to " .. A.PetitionGist(p)
                .. " (commander's request: \"" .. s(p.said) .. "\") - execute this move if it is among your legal moves, or state why changed circumstances prevent it."
        elseif p.commitment == "pending_ratification" then
            L[#L + 1] = "- PLEDGE PENDING RATIFICATION (" .. s(p.check_body) .. "), carried by " .. s(p.rep) .. ", " .. ago(p.t, t)
                .. ": the commander asks that your realm " .. A.PetitionGist(p) .. " (his words: \"" .. s(p.said) .. "\")."
        else
            L[#L + 1] = "- carried by " .. s(p.rep) .. ", " .. ago(p.t, t) .. ": the commander asks that your realm " .. A.PetitionGist(p)
                .. " (his words: \"" .. s(p.said) .. "\")."
        end
    end
    if #L == 0 then return nil end
    if accord then return "\nTHE COMMANDER'S PETITION TO YOUR COUNCIL: his founding proposal is answered separately in the ACCORD slot."
        .." Agreeing to sign is not proof of founding; that result must still be confirmed.\n"..table.concat(L,"\n") end
    return "\nTHE COMMANDER'S PETITION TO YOUR COUNCIL (his request only - nothing obliges you; your council grants it by making that"
        .. " move this sitting if it is among your moves, or declines it, and may say why in its statement):\n" .. table.concat(L, "\n")
end

-- ---------------------------------------------------------------- the answer, from the council's public record of the sitting
-- pure: one open petition against one sitting's public record e (aic_influence InfluenceRecord) and its legal moves
-- -> state, outcome words (or nil: the sitting broke up, the petition stays open)
-- pure: what a council did at a sitting, in the past tense ("offered peace to the Teladi Company")
local DID = { hold = "made no move", seek_peace = "offered peace to %s", accept_peace = "accepted the peace %s offered",
    demand_reparations = "offered %s peace on terms of reparations", refuse_peace = "refused the peace %s offered",
    offer_alliance = "offered %s an alliance", accept_alliance = "accepted the alliance %s offered", break_alliance = "broke their alliance with %s",
    denounce = "denounced %s", ultimatum = "issued an ultimatum to %s", declare_war = "declared war on %s", surrender = "surrendered to %s",
    lift_sanction = "lifted their sanction on %s", warn_sanction = "warned %s with a sanction", impose_sanction = "put a sanction on %s",
    tighten_sanction = "tightened their sanction on %s" }
function A.PetitionDid(kind, target, nameOf)
    nameOf = nameOf or fname
    local f = DID[s(kind)]
    if f then return (f:find("%%s") and string.format(f, nameOf(target))) or f end
    return "chose to " .. ((A.InfluenceMove and A.InfluenceMove(kind, target, nil)) or (s(kind):gsub("_", " ")))
end
-- pure: where the two realms stand, as the council's own picture has it (pics = A._strat) -> words or nil
local PEACE_MOVE = { seek_peace = true, accept_peace = true }
function A.PetitionRelWords(fac, about, pics, nameOf, move)
    nameOf = nameOf or fname
    local pic = type(pics) == "table" and pics[s(fac)] or nil
    local r = pic and pic.rels and tonumber(pic.rels[s(about)])
    if not r then return nil end
    local R = A.REL or { ALLY = 0.5, FRIEND = 0.01, WAR = -0.1 }
    local b = nameOf(about)
    -- peace is offered in a war: a peace petition to a realm not at war with them says so (live #1106b357 P-2)
    if PEACE_MOVE[s(move)] and r > (tonumber(R.WAR) or -0.1) then return "they were not at war with " .. b end
    if r <= (tonumber(R.WAR) or -0.1) then return "they are at war with " .. b end
    if r <= -0.09 then return "their relations with " .. b .. " are already hostile" end
    if r >= (tonumber(R.ALLY) or 0.5) then return "they are allied with " .. b end
    if r >= 0.125 then return "they are on friendly terms with " .. b end
    return "their relations with " .. b .. " are neutral"
end
-- live #1108b467 P-4: an envoy carried "denounce the Duke's Buccaneers" on an 85% roll to a realm already hostile to them - denounce
-- was never on its council's list, so the roll bought nothing. A step is offered only when the council's own list can hold it today
-- (the edges of aic_strategy.lua's legal moves); a relation the picture does not hold never blocks.
local STEP_OPEN = {
    denounce = function(r, R) return r > -0.09 end,
    seek_peace = function(r, R) return r <= R.WAR end,
    accept_peace = function(r, R) return r <= R.WAR end,
    offer_alliance = function(r, R) return r >= 0.125 and r < R.ALLY end,
    break_alliance = function(r, R) return r >= R.ALLY end,
    ultimatum = function(r, R) return r > R.WAR and r < 0.125 end,
    declare_war = function(r, R) return r > R.WAR and r < 0 end,
}
-- pure: (realm, { move, about }, pics = A._strat) -> true | false, why (the relation in words)
function A.PetitionStepOpen(f, req, pics)
    pics = pics or A._strat
    if type(req)=="table" and req.move=="propose_accord" then -- CODEX ACCORDS A1
        if req.about~="player" or not A.PetitionAccordReady() then return false,"the founding proposal record is not to hand yet" end
        if not A.TreatyPetitionOpen then return false,"Accords are not available" end
        return A.TreatyPetitionOpen(f)
    end
    local test = STEP_OPEN[s(type(req) == "table" and req.move)]
    local pic = type(pics) == "table" and pics[s(f)] or nil
    -- live #1108b468 P-5: a relation the game holds fixed ('L' in AIC STRAT RELS) never reaches the council's list (aic_strategy.lua
    -- skips it) - no step about that realm is open, whatever the number reads
    if type(req) == "table" and pic and type(pic.relLocked) == "table" and pic.relLocked[s(req.about)] then
        return false, "their relations with " .. fname(req.about) .. " are fixed - no sitting of theirs can change them"
    end
    -- DEC-133: a realm whose relation moves the game locks (a sworn vassal: aic_strategy.lua's pic.locked path) takes no relation step
    if type(req) == "table" and pic and pic.locked then
        return false, "their realm's dealings with other realms are bound by its oath - no sitting of theirs can take that step"
    end
    local r = test and pic and type(pic.rels) == "table" and tonumber(pic.rels[s(req.about)]) or nil
    if not r then return true end
    local RL = A.REL or {}
    if test(r, { WAR = tonumber(RL.WAR) or -0.1, ALLY = tonumber(RL.ALLY) or 0.5 }) then return true end
    return false, A.PetitionRelWords(f, req.about, pics, nil, req.move)
end
function A.PetitionJudge(p, e, legal, nameOf, pics)
    nameOf = nameOf or fname
    pics = pics or A._strat
    if type(e) ~= "table" or e.held then return nil end
    if p.move=="propose_accord" then
        if A.TreatyPetitionOutcome then return A.TreatyPetitionOutcome(p) end
        return nil
    end
    local grants = A.PETITION_GRANTS[s(p.move)] or {}
    local said = s(e.said)
    local words = (said ~= "") and (" In their words: \"" .. said .. "\"") or ""
    local g = grants[s(e.kind)]
    if g and s(e.target) == s(p.about) then
        if e.refused then return "failed", "they agreed, but it could not be carried out - " .. (s(e.out):gsub("^could not be carried out %- ", "")) .. "." .. words end
        if p.commitment == "pending_ratification" then
            return "granted", "BOUND (RATIFIED) - " .. s(p.check_body) .. " ratified it and " .. A.PetitionDid(e.kind, e.target, nameOf) .. ((g == "on their terms") and ", on their own terms" or "") .. "." .. words
        elseif p.commitment == "bound" then
            return "granted", "BOUND (EXECUTED) - " .. A.PetitionDid(e.kind, e.target, nameOf) .. ((g == "on their terms") and ", on their own terms" or "") .. "." .. words
        end
        return "granted", "GRANTED - they " .. A.PetitionDid(e.kind, e.target, nameOf) .. ((g == "on their terms") and ", on their own terms" or "") .. "." .. words
    end
    local open = false
    for _, x in ipairs(legal or {}) do
        if grants[s(x.kind)] and s(x.target) == s(p.about) then open = true end
    end
    if not open then
        -- live #1108b469: P-5 read 'their relations with Duke's Buccaneers are neutral' - the relation is fixed by the game
        local ppic = type(pics) == "table" and p.fac and pics[s(p.fac)] or nil
        local why = (ppic and type(ppic.relLocked) == "table" and ppic.relLocked[s(p.about)])
            and ("their relations with " .. nameOf(p.about) .. " are fixed - no sitting of theirs can change them")
            or (p.fac and A.PetitionRelWords(p.fac, p.about, pics, nameOf, p.move))
        local instead = (s(e.kind) ~= "" and s(e.kind) ~= "hold") and (" They " .. A.PetitionDid(e.kind, e.target, nameOf) .. " instead.") or ""
        return "notopen", "it was not a step open to them at that sitting" .. (why and (": " .. why) or "") .. " - they did not "
            .. A.PetitionGist(p, nameOf) .. "." .. instead .. words
    end
    -- build 1022 (#161 review P2): a bound sovereign decree is not declined by a sitting that held (or did something else) while the
    -- step stayed open - the decree still binds, waits for a sitting that carries it out, and otherwise lapses
    if p.commitment == "bound" then return nil, "pending" end
    return "declined", "DECLINED - they " .. A.PetitionDid(e.kind, e.target, nameOf) .. " instead." .. words
end

local TITLE = { granted = "PETITION GRANTED", declined = "PETITION DECLINED", notopen = "PETITION NOT TAKEN UP", failed = "PETITION AGREED",
                lapsed = "PETITION LAPSED" }
local function callBack(p)
    local realm = fname(p.fac)
    local o = (s(p.outcome):gsub("^%u+ %- ", ""))
    o = o:sub(1, 1):upper() .. o:sub(2)
    local w = { title = TITLE[s(p.state)] or "YOUR PETITION", sender = s(p.rep) .. " (" .. realm .. ")",
                body = "Commander, the council of " .. realm .. " " .. ((p.state == "lapsed") and "never took up" or "heard") .. " your petition that"
                    .. " we " .. A.PetitionGist(p) .. ". " .. o }
    if A.Voice then   -- CLAUDE VOICE-ALL V1 (Ken 2026-11-07): the representative brings the council's answer in their own words
        local brief = ({ granted = "Your council has granted what the commander asked, and you bring them the news.",
                         declined = "Your council has said no to the commander's petition, and you must tell them.",
                         notopen = "Your council could not take the step the commander asked of it, and you must tell them why.",
                         failed = "Your council agreed to the commander's petition, but it did not take effect.",
                         lapsed = "Your council never took up the commander's petition, and you are telling them so." })[s(p.state)]
            or "Your council has answered the commander's petition."
        local facts = { "The commander petitioned your council of " .. realm .. " that you " .. A.PetitionGist(p) .. "." }
        if s(p.said) ~= "" then facts[#facts + 1] = "The commander's own words: \"" .. s(p.said) .. "\"" end
        facts[#facts + 1] = "What became of it: " .. o
        A.Voice({ family = "petition", speaker = { token = (s(p.tk) ~= "") and p.tk or nil, name = s(p.rep), role = "who speaks for " .. realm .. " to the commander",
                faction = realm },
            facts = facts,
            brief = brief, plain = { title = w.title, body = w.body }, record = "your petition to " .. realm .. " - " .. o,
            sender = w.sender, priority = "normal", key = "petition_" .. s(p.id), event = { once = 1, ckey = "petition_" .. s(p.id) } })
    elseif AddUITriggeredEvent then
        pcall(AddUITriggeredEvent, "ai_influence", "comms_incoming", { title = w.title, body = w.body, sender = w.sender, priority = "normal",
            once = 1, ckey = "petition_" .. s(p.id) })
    end
    log("PETITION " .. s(p.id) .. " " .. s(p.state) .. " - " .. w.sender .. " calls the commander back: " .. w.body)
    return w
end
A.PetitionCallBack = callBack

-- CODEX ACCORDS A1: neither a main move nor a selected signature completes a founding petition.
function A.PetitionAccordReady()
    if not A._petHydrated then A.PetitionHydrate() end
    local scope = currentAccordScope()
    if not scope then return false end
    if accordScope ~= scope and A.LoadCard then
        -- Eager hydration can begin before the save identity arrives. Verify this save before filing.
        accordScope, accordRead = scope, false
        A.LoadCard(TOKEN, function(card, raw, reason)
            if accordScope ~= scope or currentAccordScope() ~= scope then return end
            if not validAccordRead(card, reason) then return end
            local current = {}
            for _, p in ipairs(A._pet.list) do
                if p.move ~= "propose_accord" then current[#current + 1] = p end
            end
            for _, p in ipairs(card and card.list or {}) do
                if type(p) == "table" and p.move == "propose_accord" then current[#current + 1] = p end
            end
            table.sort(current, function(a, b) return (tonumber(a.t) or 0) < (tonumber(b.t) or 0) end)
            A._pet.list = current
            trim(current)
            if card then A._pet.seq = math.max(A._pet.seq, card.seq) end
            accordRead = true
        end)
    end
    return accordRead == true and accordScope == scope
end
function A.PetitionTreatyResolve()
    if not on() or not A.PetitionAccordReady() or not A.TreatyPetitionOutcome then return 0 end
    local done=0
    for _,p in ipairs(A.PetitionOpen()) do
        if p.move=="propose_accord" then
            local state,outcome=A.TreatyPetitionOutcome(p)
            if state then
                p.state,p.outcome,p.answered=state,outcome,now()
                callBack(p);done=done+1
            end
        end
    end
    if done>0 then save() end
    return done
end

-- called from aic_influence InfluenceSitting for every sitting (e = the public record just written; nil d = broke up)
function A.PetitionSitting(fac, e, legal, t)
    t = tonumber(t) or now()
    local done = {}
    for _, p in ipairs(A.PetitionOpen(s(fac))) do
        if p.move ~= "propose_accord" and p.read then   -- Accord answers use the separate, read-back outcome path
            local st, out = A.PetitionJudge(p, e, legal)
            if st then
                p.state, p.outcome, p.answered, p.ref = st, out, t, e and e.ref
                done[#done + 1] = p
                callBack(p)
            elseif out == "pending" then
                -- build 1022: the decree still binds - owed again to their next sitting
                p.read = nil
                if A.StratOwe then
                    local ok, owed = pcall(A.StratOwe, s(fac), "sovereign decree by " .. s(p.rep) .. " still binds: that we " .. A.PetitionGist(p))
                    p.owed = (ok and owed) and true or nil
                end
                log("PETITION " .. p.id .. " stays open - the sovereign decree still binds; the sitting " .. s(e and e.ref)
                    .. " did not carry it out" .. (p.owed and " (owed again)" or ""))
            else
                log("PETITION " .. p.id .. " stays open - the sitting " .. s(e and e.ref) .. " broke up without a decision")
                p.read = nil
            end
        end
    end
    if #done > 0 then save() end
    return done
end

-- lapse: two days without a sitting that read it
function A.PetitionSweep(t)
    t = tonumber(t) or now()
    local n = 0
    for _, p in ipairs(A._pet.list or {}) do
        if p.state == "open" and not accordAwaitingConfirmation(p) and t - (tonumber(p.t) or t) > A.PETITION_K.ttl then
            p.state, p.answered = "lapsed", t
            p.outcome = p.move == "propose_accord"
                and "LAPSED - the founding proposal expired without a confirmed answer."
                or p.commitment == "bound"
                and "LAPSED - the sovereign decree was not carried out within two days. I can carry it again if you wish."
                or "LAPSED - it was never taken up: the council did not sit on it in two days. I can carry it again if you wish."
            callBack(p)
            n = n + 1
        end
    end
    if n > 0 then save() end
    return n
end

-- the board: INFLUENCE > OPEN BUSINESS "WAITING ON THEIR COUNCIL" (and answers of the last day)
function A.PetitionRows(t)
    t = tonumber(t) or now()
    A.PetitionSweep(t)
    local out = {}
    for i = #(A._pet.list or {}), 1, -1 do
        local p = A._pet.list[i]
        if p.state == "open" then
            local confirming = accordAwaitingConfirmation(p)
            local rkind = confirming and "SIGNING AWAITS CONFIRMATION"
                or ((p.commitment == "bound") and "BOUND (SOVEREIGN DECREE)")
                or ((p.commitment == "pending_ratification") and "PENDING RATIFICATION")
                or "WAITING ON THEIR COUNCIL"
            local rterms = confirming and "Their council agreed to sign. The founding still awaits confirmation."
                or ((p.commitment == "bound") and ("Decreed by " .. s(p.rep) .. " - queued for realm execution"))
                or ((p.commitment == "pending_ratification") and ("Pledge by " .. s(p.rep) .. " - pending ratification by " .. s(p.check_body) .. ((p.owed and " (sitting owed)") or "")))
                or ("Carried by " .. s(p.rep) .. ((p.owed and " - a sitting is owed") or " - when their council next sits"))
            out[#out + 1] = { kind = rkind,
                left = "asked " .. ago(p.t, t), fac = p.fac, mine = true, open = true,
                what = "Your petition: that " .. fname(p.fac) .. " " .. A.PetitionGist(p),
                terms = rterms }
        elseif t - (tonumber(p.answered) or 0) <= A.PETITION_K.shownFor then
            out[#out + 1] = { kind = TITLE[s(p.state)] or "ANSWERED", left = ago(p.answered, t), fac = p.fac, mine = false,
                what = "Your petition: that " .. fname(p.fac) .. " " .. A.PetitionGist(p), terms = s(p.outcome) }
        end
    end
    return out
end

-- DOSSIER > BETWEEN YOU - THE RECORD (live #1106b354: Antigone's dossier said "Nothing has passed between you on record" with a
-- petition answered that hour): every petition to this realm's council, newest first, in the record's own row shape
local DOSCOL = { open = "warn", granted = "good", declined = "bad", notopen = "dim", failed = "warn", lapsed = "dim" }
local DOSNOTE = { open = "waiting on their council", granted = "granted", declined = "declined", notopen = "not open to them then",
    failed = "agreed, but it could not be done", lapsed = "never taken up" }
function A.PetitionDosRows(fac, tn, ago, list, asked)
    tn = tonumber(tn) or now()
    local out = {}
    -- 454: the asks they would not carry (asked defaults to the store only when the petitions do: a test list stands alone)
    for _, a in ipairs(asked or ((list == nil) and A._pet.asked) or {}) do
        if type(a) == "table" and a.fac == s(fac) then
            local what = a.move and ("that they " .. A.PetitionGist(a)) or "a request"
            out[#out + 1] = { t = tonumber(a.t) or 0, when = (ago and ago(math.max(0, tn - (tonumber(a.t) or 0)))) or "", dir = "PETITION",
                col = "dim", text = "you asked " .. s(a.rep) .. " to take your request to their council - " .. what, note = s(a.why) }
        end
    end
    for _, p in ipairs(list or A._pet.list or {}) do
        if type(p) == "table" and p.fac == s(fac) then
            out[#out + 1] = { t = tonumber(p.t) or 0, when = (ago and ago(math.max(0, tn - (tonumber(p.t) or 0)))) or "", dir = "PETITION",
                col = DOSCOL[s(p.state)] or "accent", text = "you asked their council, through " .. s(p.rep) .. ", that they " .. A.PetitionGist(p),
                note = p.state == "open" and accordAwaitingConfirmation(p) and "signing awaits confirmation"
                    or (p.state == "open" and p.commitment == "bound" and "bound (sovereign decree, queued)")
                    or (p.state == "open" and p.commitment == "pending_ratification" and ("pending ratification (" .. s(p.check_body) .. ")"))
                    or DOSNOTE[s(p.state)] or s(p.state) }
        end
    end
    return out
end

if A.GuardStore then A.GuardStore(TOKEN, save, A.PetitionHydrate) end
log("aic_petitions.lua loaded (" .. (on() and ("on, " .. ((tonumber(A.PETITION.answer) == 2) and "when they sit anyway" or "at their next sitting")) or "off") .. ")")
