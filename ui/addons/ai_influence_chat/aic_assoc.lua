-- aic_assoc.lua - #788 SPEC-4X-POWER-01 piece C: ASSOCIATION BY GENUINE CONSENT ("protectorate or vassalage by genuine
-- acceptance, with independent sovereignty and real obligations; exit possible"; "partners can refuse or withdraw").
--
-- Before: any person of a civilized faction could SELL the whole faction's independence for credits (the #285 broker -
-- one NPC deciding for a realm), and a vassal left only when a happiness formula rolled a rebellion. Now, the way the
-- player's peace offers already work (#721, Bannerlord DiplomacyManager: a proposal stands, the other side's leadership
-- answers):
--   PROPOSAL  the player proposes that a realm come under his protection - to anyone of that faction; they CARRY it to
--             their leadership (they cannot sign it). It stands for a day and presses their council to sit.
--   CONSENT   that faction's council decides - accept_protection / refuse_protection - from engine facts: its wars and
--             losses (its picture), the player's real warships (the Officer Corps census), his record with it, the terms.
--             Accepted -> the existing vassal registry (MD On_pol_vassalize, src 'council'); its property stays its own.
--   EXIT      a realm sworn to the player may renounce_protection at any council; its loyalty, the tribute it really paid
--             and how long it has been sworn are facts it weighs. Unrest under the player is a pressure on that council,
--             never an automatic dice rebellion (MD no longer rolls one for the player's vassals).
-- The registry's state reaches Lua through AIChat.vassal (formed / each politics tick / released). Its own file:
-- aic_uix.lua is past the editor limit; aic_strategy.lua calls in through two hooks.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][ASSOC] " .. tostring(m)) end end
-- #85 (GH #85): a realm's NAME as the player reads it, never its raw id; a stored name that is the id itself is no name
-- (aic_uix FacDisplay; the same rule here for a harness that loads this file alone)
local function facName(nm, fac, dflt)
    if A.FacDisplay then return A.FacDisplay(nm, fac, dflt) end
    nm, fac = tostring(nm or ""), tostring(fac or "")
    if nm ~= "" and nm ~= fac then return nm end
    return (fac ~= "" and ((A.FactionName and A.FactionName(fac)) or fac)) or dflt or ""
end

A.ASSOC = { TRIB_MIN = 1, TRIB_MAX = 10, TRIB_DEFAULT = 5, ENGAGE = 60, LOW_LOYALTY = 30,
            AI_OFFERS = true }   -- SETTINGS (aic_tune.lua): AI realms may offer each other protection (#797)
A._vassals = A._vassals or {}            -- vassal faction id -> { s, hap, trib, ageH, t }

-- pure: the MD wire -> the mirror (on=0 removes)
function A.AssocVassalIn(mirror, param)
    local q = {}
    for k, v in tostring(param or ""):gmatch("([%w_]+)=([^|]*)") do q[k] = v end
    if not q.v or q.v == "" then return nil end
    if q.on == "0" then mirror[q.v] = nil return nil end
    local e = mirror[q.v] or {}
    e.s, e.hap, e.trib, e.ageH = q.s, tonumber(q.hap) or e.hap, tonumber(q.trib) or e.trib, tonumber(q.ageH) or e.ageH
    e.unrest = (q.unrest == "1")
    e.guard, e.home = tonumber(q.guard), (q.home and q.home ~= "") and q.home or e.home   -- #791 protection really given
    if q.guardKnown ~= nil then e.guardKnown = (q.guardKnown == "1") elseif q.guard and (tonumber(q.guard) or -1) < 0 then e.guardKnown = false end
    e.lic = tonumber(q.lic) or e.lic   -- #812 licences the oath granted the commander
    e.mil, e.hot, e.lt = tonumber(q.mil) or e.mil, tonumber(q.hot) or e.hot, tonumber(q.lt) or e.lt   -- #813 the estates, persisted by MD
    e.tick = (q.unrest ~= nil)   -- #813 a politics tick (the formation event carries no unrest field)
    mirror[q.v] = e
    return e
end

-- pure: is the player proposing that this realm come under his protection? -> true, tribute (1-10) | false
local WORDS = { "protectorate", "my protection", "under my protection", "under my protecti", "my vassal", "vassalage", "vassal",
                "tributary", "swear fealty", "fealty", "pledge allegiance", "allegiance to me", "under my banner", "join my realm",
                "become part of my", "associate with me", "association with me" }
local NOT = { "no vassal", "never be my", "don't want you", "do not want you", "not asking you to", "release you", "free you" }
function A.AssocIsProposal(said)
    local t = " " .. tostring(said or ""):lower() .. " "
    for _, w in ipairs(NOT) do if t:find(w, 1, true) then return false end end
    local hit = false
    for _, w in ipairs(WORDS) do if t:find(w, 1, true) then hit = true break end end
    if not hit then return false end
    local n = tonumber(t:match("(%d+)%s*%%")) or tonumber(t:match("(%d+)%s*percent"))
    if n then n = math.max(A.ASSOC.TRIB_MIN, math.min(A.ASSOC.TRIB_MAX, math.floor(n))) end
    return true, n or A.ASSOC.TRIB_DEFAULT
end

-- #902 R6 NO FAKE SUCCESS. An oath exists only through MD's vassal registry, which drops pol_vassalize while Galactic politics
-- is OFF (aic_politics.xml: Politics.$Enabled == 1, no else) - live, a council's "ACCEPTED: X under Y" was logged and nothing
-- happened. And a proposal is answered only by a council: with Faction councils OFF none sits, so "they will carry it" was a
-- promise that could only lapse. pure: can a protection deal be made now? -> true | false, why
function A.AssocOpen(mdTune, stratCfg)
    if type(mdTune) == "table" and tonumber(mdTune.pol) == 0 then return false, "galactic politics is off" end
    if type(stratCfg) == "table" and stratCfg.enabled == false then return false, "no council sits" end
    return true
end
-- live: the proposal is carried to the realm's leadership (stands one game-day, presses its council)
function A.AssocPlayerProposes(fac, said, via, now)
    fac = tostring(fac or "")
    local s = A._stratSt
    if fac == "" or fac == "player" or fac == "xenon" or fac == "khaak" or type(s) ~= "table" then return false, "no such party" end
    local ok, trib = A.AssocIsProposal(said)
    if not ok then return false, "not a proposal" end
    local open, shut = A.AssocOpen(A.MD_TUNE, A.STRAT_CFG)
    if not open then return false, shut end
    if A._vassals[fac] then return false, "already sworn" end
    local pic = A._strat and A._strat[fac]
    if type(pic) == "table" and pic.relp and pic.relp <= ((A.REL and A.REL.WAR) or -0.1) then return false, "at war - peace first" end
    now = now or (GetCurTime and GetCurTime()) or 0
    s.assoc = s.assoc or {}
    local o = s.assoc[fac]
    if type(o) == "table" and o.t and now - o.t <= (A.STRAT_OFFER_TTL or 86400) then return false, "already on the table" end
    said = tostring(said):gsub("%s+", " "):sub(1, 200)
    s.assoc[fac] = { t = now, said = said, via = tostring(via or "an envoy"), trib = trib, carried = true }
    A.AssocPress(fac, s.assoc[fac])
    if A.StratOwe then A.StratOwe(fac,"your proposal of protection") end
    if A.StratSaveSt then pcall(A.StratSaveSt) end
    log("PROPOSAL to " .. fac .. " (tribute " .. trib .. ") through " .. tostring(via) .. ": " .. said:sub(1, 120))
    pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification",
        message = "[Diplomacy] " .. tostring(via or "Their officer") .. " will carry your proposal of protection to their leadership." }) end)
    return true
end

-- press the realm's council to sit. #788b live: right after a UI reload the census had not yet re-delivered Argon's picture,
-- StratEngage refused an unknown faction and the pressure was lost - so an unpressed proposal is retried by the poll.
function A.AssocPress(fac, o, now)
    if type(o) ~= "table" or not o.carried or not A.StratEngage then return false end
    now = now or (GetCurTime and GetCurTime()) or 0
    -- #791c re-pressed once per council spacing while unanswered: pressure decays, and a realm that sat recently must wait
    -- out its spacing - the proposal must not die of silence while it still stands
    -- #795c pressed when it can matter: once the realm is next ALLOWED to sit (its last council + spacing). Pressing during
    -- the spacing only decays away (live: Argon sat at 110843; a press at 112039 had decayed before its spacing ended).
    local every = (A.STRAT_CFG and A.STRAT_CFG.spacing) or 7200
    local last = A._stratSt and A._stratSt.last and tonumber(A._stratSt.last[fac])
    local openAt = last and (last + every) or 0
    if now < openAt then return false end
    if o.pressed and o.pressedAt and o.pressedAt >= openAt then return false end
    if not (A._strat and A._strat[fac]) then return false end
    local ok, r = pcall(A.StratEngage, fac, A.ASSOC.ENGAGE, "the player proposes that we come under the commander's protection, through " .. tostring(o.via))
    if ok and r then
        o.pressed, o.pressedAt = true, now
        if A.StratSaveSt then pcall(A.StratSaveSt) end
        return true
    end
    return false
end
function A.AssocTick(now)
    local s = A._stratSt
    if type(s) ~= "table" or type(s.assoc) ~= "table" then return end
    now = now or (GetCurTime and GetCurTime()) or 0
    for fac, o in pairs(s.assoc) do
        if type(o) == "table" and o.carried and o.t and now - o.t > (A.STRAT_OFFER_TTL or 86400) then
            -- #791c a proposal nobody answered lapses - and the commander hears it (silence is an answer too)
            s.assoc[fac] = nil
            if A.StratSaveSt then pcall(A.StratSaveSt) end
            pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification",
                message = "[Diplomacy] The " .. facName((A._strat and A._strat[fac] or {}).name, fac) .. " leadership never answered your proposal of protection." }) end)
            log("proposal to " .. fac .. " LAPSED unanswered")
        elseif type(o) == "table" then
            local was = o.pressed
            if A.AssocPress(fac, o, now) then log("proposal to " .. fac .. (was and " pressed again (still unanswered)" or " now before its council (its picture arrived)")) end
        end
    end
end

-- the person the player talks to: he can carry it, never sign it
function A.AssocPromptBlock(fac, said)
    fac = tostring(fac or "")
    if fac == "" or fac == "player" then return "" end
    local e = A._vassals[fac]
    if e and e.s == "player" then
        return " YOUR REALM IS SWORN TO THE COMMANDER'S PROTECTION (a tributary; your realm keeps its own sectors and ships)."
            .. " Only your leadership can renounce that oath - say what you think of it as yourself."
    end
    if not A.AssocIsProposal(said) then return "" end
    -- #902 R6 nobody can take it up now: the person says so as himself instead of promising to carry it (#788d: words and engine agree)
    if not A.AssocOpen(A.MD_TUNE, A.STRAT_CFG) then
        return " If the commander proposes that your realm come under the commander's protection: your leadership is not hearing any such"
            .. " proposal now, so you cannot carry it - say so as yourself, and never agree to it."
    end
    return " If the commander proposes that your realm come under the commander's protection, YOU decide whether to carry the proposal to your"
        .. " leadership (from who you are, your post and what you think of the commander) - only your leaders can accept or refuse it, so never"
        .. ' agree to it yourself. Only if you will carry it up, include "carry_proposal":true in your JSON - and say so in your words.'
end
-- #788d the reply: the person CHOSE to carry it (live: Elin Sillarne said "I cannot forward that proposal" while the code had
-- carried it anyway - words and engine disagreed). Only a "carry_proposal":true puts it on the leadership's table.
function A.AssocOnReply(obj, ctx, said)
    if type(obj) ~= "table" or obj.carry_proposal ~= true then return false end
    if type(ctx) ~= "table" or tostring(ctx.real_facid or "") == "player" then return false end
    local ok, why = A.AssocPlayerProposes(ctx.real_facid, said, tostring(ctx.target or "one of their officers"))
    if not ok then log("carry_proposal from " .. tostring(ctx.target) .. " not tabled: " .. tostring(why)) end
    if ok and A.PeopleDid then pcall(A.PeopleDid, ctx.target, ctx.real_facid, "carried the commander's proposal of protection to you") end   -- #790
    return ok
end

-- council hook (aic_strategy StratLegalActions): the moves this realm has about the player's protection
-- #797 SYMMETRY (spec: "same restrictions player versus NPC", "preserve AI faction autonomy"): an AI realm may offer its
-- protection to a weaker friendly realm that is at war; that realm's own council answers; any sworn realm may renounce.
A.ASSOC.AI_TRIB = 3
-- #811 the tribute's terms in words (aic_tribute.lua is the one source; a bare rate if it is not loaded)
local function tribTerms(r) return (A.TributeTermsText and A.TributeTermsText(r)) or (tostring(r or "?") .. "% of its income") end
local function aiLegal(out, fac, pic, st, now)
    local ttl = A.STRAT_OFFER_TTL or 86400
    local mine = A._vassals[fac]
    -- a realm sworn to ANOTHER realm may renounce at its own council (the player's case is handled below)
    if mine and mine.s ~= "player" and mine.s ~= "" then
        out[#out + 1] = { kind = "renounce_protection", target = mine.s,
            note = "YOUR OATH to " .. tostring((A._strat[mine.s] or {}).name or mine.s) .. ": tribute " .. tribTerms(mine.trib)
                .. ", your people's loyalty " .. tostring(mine.hap and math.floor(mine.hap) or "?") .. "/100"
                .. ((A.EstatesLine and mine.tension) and (". " .. A.EstatesLine(mine)) or "") }   -- #813
        return
    end
    if mine then return end
    -- answers to offers made TO this realm
    for g, offers in pairs((st and st.protect) or {}) do
        local o = type(offers) == "table" and offers[fac]
        if type(o) == "table" and o.t and now - o.t <= ttl and g ~= fac and not A._vassals[g] then
            local gp = A._strat[g] or {}
            out[#out + 1] = { kind = "accept_protection", target = g, trib = o.trib, note = "THE TERMS: you would pay them tribute of " .. tribTerms(o.trib)
                .. " (only from what your treasury holds), keep all your sectors, stations and ships, and may renounce it at a"
                .. " later council - THEIR WARSHIPS: " .. tostring(gp.fc or "unknown") .. " against your " .. tostring(pic.fc or "unknown") }
            out[#out + 1] = { kind = "refuse_protection", target = g }
        end
    end
    -- offers this realm may make: a friendly, weaker realm at war, sworn to nobody, not already offered
    for g, r in pairs((A.ASSOC.AI_OFFERS ~= false) and pic.rels or {}) do   -- SETTINGS: OFF = no realm offers protection
        local gp = A._strat[g]
        local offered = st and st.protect and st.protect[fac] and st.protect[fac][g]
        if g ~= fac and g ~= "player" and g ~= "xenon" and g ~= "khaak" and type(gp) == "table" and not A._vassals[g]
            and tonumber(r) and tonumber(r) >= 0.1 and type(gp.wars) == "table" and #gp.wars > 0
            and tonumber(gp.fc) and tonumber(pic.fc) and tonumber(gp.fc) * 2 < tonumber(pic.fc)
            and not (type(offered) == "table" and offered.t and now - offered.t <= ttl) then
            out[#out + 1] = { kind = "offer_protection", target = g, note = "THEIR SITUATION: at war with " .. #gp.wars .. " realm(s), "
                .. tostring(gp.fc) .. " warships against your " .. tostring(pic.fc) .. "; they would pay you tribute of " .. tribTerms(A.ASSOC.AI_TRIB)
                .. " from what they hold, and the measure of your word is the warships you keep in their home" }
        end
    end
end
-- #815 POLITICAL SWAY (Ken 2026-10-25: "heavy influence on their politics, economy, and military"). The commander may ASK a
-- sworn realm - a call to arms (join his wars) or counsel peace (end its own wars). A request stands for a game day and
-- presses that realm's council; the council sees it as a heavy fact on the matching moves (a call to arms is itself a lawful
-- cause: war on the commander's enemies becomes a legal move). It still DECIDES - an oath binds policy, it does not dictate it.
-- Whether it honoured the request is recorded and told.
A.SUZ = { TTL = 86400, ENGAGE = 60 }
local SUZ_TEXT = { call = "a call to arms against your suzerain's enemies", peace = "counsel to make peace in your own wars" }
function A.AssocSuzerainRequest(v, kind, now, st)
    if type(A.MD_TUNE) == "table" and tonumber(A.MD_TUNE.pol) == 0 then return false end
    st = st or A._stratSt
    if not (st and SUZ_TEXT[kind]) then return false end
    local e = A._vassals[v]
    if not (e and e.s == "player") then return false end
    st.suzreq = st.suzreq or {}
    st.suzreq[v] = { kind = kind, t = now or ((GetCurTime and GetCurTime()) or 0) }
    if A.StratSaveSt then pcall(A.StratSaveSt) end
    if A.StratEngage then pcall(A.StratEngage, v, A.SUZ.ENGAGE, "the commander, our suzerain, sends " .. SUZ_TEXT[kind]) end
    log("SUZERAIN asks " .. tostring(v) .. ": " .. kind)
    return true
end
function A.AssocSuzCancel(v, st)
    st = st or A._stratSt
    if not (st and st.suzreq and st.suzreq[v]) then return false end
    st.suzreq[v] = nil
    if A.StratSaveSt then pcall(A.StratSaveSt) end
    log("SUZERAIN cancels request to " .. tostring(v))
    return true
end
-- pure: the standing request of the commander to this realm, or nil
function A.AssocSuzReq(st, fac, now)
    local r = st and st.suzreq and st.suzreq[fac]
    if type(r) ~= "table" or not r.t or (now or 0) - r.t > A.SUZ.TTL then return nil end
    return r
end
-- pure: the last settled council outcome for a suzerain request to this realm, or nil
function A.AssocSuzLast(st, fac)
    st = st or A._stratSt
    local r = st and st.suzreq and st.suzreq["last:" .. tostring(fac or "")]
    return type(r) == "table" and r or nil
end
local NOISE = { xenon = true, khaak = true }
-- pure (#102): the commander's current enemies that this vassal is not yet fighting
function A.AssocSuzCallTargets(fac, pic)
    local out = {}
    local warThr = (A.REL and A.REL.WAR) or -0.1
    pic = pic or ((A._strat or {})[fac])
    local rels = type(pic) == "table" and pic.rels or {}
    for g, gp in pairs(A._strat or {}) do
        local atWarWithPlayer = type(gp) == "table" and tonumber(gp.relp) and tonumber(gp.relp) <= warThr
        local already = tonumber(rels[g]) and tonumber(rels[g]) <= warThr
        if g ~= fac and not NOISE[g] and atWarWithPlayer and not already then out[g] = gp end
    end
    return out
end
function A.AssocSuzHasEnemies(fac)
    return next(A.AssocSuzCallTargets(fac)) ~= nil
end
-- pure: add the request's moves and facts to this council's legal list (the commander's own vassals only)
function A.AssocSuzLegal(out, fac, pic, st, now)
    local e = A._vassals[fac]
    local r = A.AssocSuzReq(st, fac, now)
    if not (e and e.s == "player" and r) then return end
    if r.kind == "call" then
        local targets = A.AssocSuzCallTargets(fac, pic)
        local keys = {}
        for g in pairs(targets) do keys[#keys + 1] = g end
        table.sort(keys)
        for _, g in ipairs(keys) do
            local gp = targets[g]
            local note = "THE COMMANDER, YOUR SUZERAIN, CALLS YOU TO ARMS against " .. facName(gp.name, g)
                .. " - a lawful cause under your oath. Refusing is your right; it will be remembered."
            local found = false
            for _, x in ipairs(out) do
                if x.kind == "declare_war" and x.target == g then x.note = ((x.note and (x.note .. " ")) or "") .. note; found = true end
            end
            if not found then out[#out + 1] = { kind = "declare_war", target = g, note = note, suz = true } end
        end
    elseif r.kind == "peace" then
        for _, x in ipairs(out) do
            if x.kind == "seek_peace" or x.kind == "accept_peace" then
                x.note = ((x.note and (x.note .. " ")) or "") .. "THE COMMANDER, YOUR SUZERAIN, COUNSELS PEACE here."
            end
        end
    end
end
-- live: after a council of a realm with a standing request - honoured or not, and the request is spent
function A.AssocCouncilDone(fac, d, st)
    local now = (GetCurTime and GetCurTime()) or 0
    local r = A.AssocSuzReq(st, fac, now)
    if not r or type(d) ~= "table" then return end
    if type(A.MD_TUNE) == "table" and tonumber(A.MD_TUNE.pol) == 0 then
        st.suzreq[fac] = nil
        if A.StratSaveSt then pcall(A.StratSaveSt) end
        return
    end
    local pic = (A._strat or {})[fac]
    local warThr = (A.REL and A.REL.WAR) or -0.1
    local tgt = tostring(d.target or "")
    local rels = type(pic) == "table" and pic.rels or {}
    local honoured = false
    if r.kind == "call" then
        honoured = (d.kind == "declare_war" and tgt ~= "" and A.AssocSuzCallTargets(fac, pic)[tgt] ~= nil)
    elseif r.kind == "peace" then
        honoured = ((d.kind == "seek_peace" or d.kind == "accept_peace") and tgt ~= "" and not NOISE[tgt]
            and tonumber(rels[tgt]) ~= nil and tonumber(rels[tgt]) <= warThr)
    end
    st.suzreq[fac] = nil
    st.suzreq["last:" .. tostring(fac)] = {
        kind = r.kind, honoured = honoured, move = tostring(d.kind or ""),
        target = tgt, statement = tostring(d.statement or ""):sub(1, 200), t = now
    }
    if A.StratSaveSt then pcall(A.StratSaveSt) end
    local nm = facName((pic or {}).name, fac)
    local msg = honoured and (nm .. " answers your " .. (r.kind == "call" and "call to arms" or "counsel of peace") .. ".")
        or (nm .. " heard your " .. (r.kind == "call" and "call to arms" or "counsel of peace") .. " - and chose otherwise.")
    pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification", message = msg }) end)
    log("SUZERAIN request to " .. tostring(fac) .. " (" .. r.kind .. "): " .. (honoured and "HONOURED" or "NOT honoured") .. " - council chose " .. tostring(d.kind))
    if not honoured and r.kind == "call" and A.HarmRecord then   -- #898 P14 a duty refused, on the record (the player is its suzerain)
        pcall(A.HarmRecord, { k = "call_refused", by = fac, on = "player", src = "lua:assoc", vs = 1, dk = "call:" .. tostring(fac) .. ":" .. math.floor(now) })
    end
end
function A.AssocLegal(out, fac, pic, st, now)
    -- #902 R6 with Galactic politics OFF no oath can be sworn, kept or renounced (every vassal was released): no protection move
    -- is on any council's menu, so no council can "accept" what MD would drop
    if type(A.MD_TUNE) == "table" and tonumber(A.MD_TUNE.pol) == 0 then return end
    pcall(A.AssocSuzLegal, out, fac, pic, st, now)   -- #815
    pcall(aiLegal, out, fac, pic, st, now)   -- #797
    local e = A._vassals[fac]
    if e and e.s == "player" then
        local paid = 0
        for _, r in ipairs((A._ledger and A._ledger.rows) or {}) do
            -- the ledger names the payer by its knownname (aic_politics Money_log who): compared with its NAME, never the id
            if r.why == "tribute from a vassal" and (tonumber(r.d) or 0) > 0 and r.who == facName(pic and pic.name, fac) then paid = paid + r.d end
        end
        out[#out + 1] = { kind = "renounce_protection", target = "player",
            note = "YOUR OATH: sworn " .. ((e.ageH and e.ageH >= 0) and (math.floor(e.ageH / 24) .. " day(s)") or "some time")
                .. ", tribute " .. tribTerms(e.trib) .. " (paid only from what your treasury holds)"
                .. ", your people's loyalty " .. tostring(e.hap and math.floor(e.hap) or "?") .. "/100"
                .. ((paid > 0) and (", tribute paid recently " .. math.floor(paid) .. " Cr") or "")
                .. (e.unrest and " - THERE IS UNREST at being the commander's tributary" or "")
                .. ((e.guard and e.guard >= 0 and e.home) and ((e.guard > 0) and (" - THE COMMANDER KEEPS " .. e.guard .. " warship(s) in your home, " .. e.home)
                    or (" - THE COMMANDER KEEPS NO warships in your home, " .. e.home)) or "") .. ((A.EstatesLine and e.tension) and (" " .. A.EstatesLine(e)) or "") }
        return
    end
    if e then return end   -- sworn to someone else: not the player's to court
    local o = st and st.assoc and st.assoc[fac]
    -- #788d an offer from before the person decided (no `carried`) never reaches the council: their "no" stands
    if type(o) ~= "table" or not o.carried or not o.t or now - o.t > (A.STRAT_OFFER_TTL or 86400) then return end
    if type(pic) == "table" and pic.relp and pic.relp <= ((A.REL and A.REL.WAR) or -0.1) then return end
    local sc = (type(A._corps) == "table" and A._corps.scope) or nil
    local force = sc and ("THE COMMANDER'S WARSHIPS (engine census): " .. (sc.s or 0) .. " small, " .. (sc.m or 0) .. " medium, " .. (sc.l or 0) .. " large, "
        .. (sc.xl or 0) .. " capital; the commander owns " .. (sc.sector or 0) .. " sector(s)") or "the commander's strength is unknown to you"
    local note = "THE TERMS: you would pay the commander tribute of " .. tribTerms(o.trib) .. " (only from what your treasury holds),"
        .. " keep all your sectors, stations and ships, and may renounce it at a later council - " .. force
        .. " - THE COMMANDER'S WORDS (through " .. tostring(o.via) .. "): \"" .. tostring(o.said) .. "\""
    out[#out + 1] = { kind = "accept_protection", target = "player", trib = o.trib, note = note }
    out[#out + 1] = { kind = "refuse_protection", target = "player", note = "(the commander is told)" }
end

-- council hook (aic_strategy council): carry out the realm's choice. -> true when it was one of these moves
function A.AssocApply(fac, d, legal, st)
    local now = (GetCurTime and GetCurTime()) or 0
    -- #902 R6 a protection move decided before Galactic politics was switched OFF is set aside, never logged as carried out
    if type(d) == "table" and type(A.MD_TUNE) == "table" and tonumber(A.MD_TUNE.pol) == 0
       and (d.kind == "offer_protection" or d.kind == "accept_protection" or d.kind == "refuse_protection" or d.kind == "renounce_protection") then
        if d.kind ~= "offer_protection" and d.target ~= "player" and st and st.protect and st.protect[d.target] then st.protect[d.target][fac] = nil end
        if d.target == "player" and st and st.assoc then st.assoc[fac] = nil end
        log("SET ASIDE: " .. tostring(fac) .. " " .. tostring(d.kind) .. " " .. tostring(d.target) .. " - galactic politics is off, no oath can be sworn or broken")
        -- #902 review E13: the influence book says so too (it read "sworn"); legal == nil is the envoy's arrival (aic_envoy.lua)
        if A.InfluenceSetAside then pcall(A.InfluenceSetAside, fac, d.kind, d.target, legal == nil) end
        return true
    end
    -- #797 AI <-> AI: an offer is recorded (the target's council is pressed by the house engagement path); its answer acts
    if d.kind == "offer_protection" then
        st.protect = st.protect or {}
        st.protect[fac] = st.protect[fac] or {}
        st.protect[fac][d.target] = { t = now, trib = A.ASSOC.AI_TRIB }
        log("OFFER " .. fac .. " -> " .. tostring(d.target) .. " (tribute " .. A.ASSOC.AI_TRIB .. ")")
        return true
    end
    if d.target ~= "player" and (d.kind == "accept_protection" or d.kind == "refuse_protection") then
        local o = st and st.protect and st.protect[d.target] and st.protect[d.target][fac]
        if st and st.protect and st.protect[d.target] then st.protect[d.target][fac] = nil end
        if d.kind == "accept_protection" and type(o) == "table" then
            pcall(function() AddUITriggeredEvent("ai_influence", "pol_vassalize", { v = fac, s = d.target, src = "council", trib = o.trib or A.ASSOC.AI_TRIB }) end)
        end
        log((d.kind == "accept_protection") and ("ACCEPTED: " .. fac .. " under " .. tostring(d.target)) or ("REFUSED: " .. fac .. " declines " .. tostring(d.target)))
        return true
    end
    if d.kind == "renounce_protection" and d.target ~= "player" then
        pcall(function() AddUITriggeredEvent("ai_influence", "pol_release", { v = fac, mode = "renounce" }) end)
        log("RENOUNCED: " .. fac .. " leaves " .. tostring(d.target))
        return true
    end
    if d.kind == "accept_protection" then
        local trib = A.ASSOC.TRIB_DEFAULT
        for _, x in ipairs(legal or {}) do if x.kind == "accept_protection" then trib = x.trib or trib end end
        if st and st.assoc then st.assoc[fac] = nil end
        pcall(function() AddUITriggeredEvent("ai_influence", "pol_vassalize", { v = fac, s = "player", src = "council", trib = trib }) end)
        pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification",
            message = "[Diplomacy] The " .. facName((A._strat[fac] or {}).name, fac) .. " leadership ACCEPTS your protection: \"" .. tostring(d.statement):sub(1, 140) .. "\"" }) end)
        log("ACCEPTED by " .. fac .. "'s council (tribute " .. trib .. ")")
        return true
    elseif d.kind == "refuse_protection" then
        if st and st.assoc then st.assoc[fac] = nil end
        pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification",
            message = "[Diplomacy] The " .. facName((A._strat[fac] or {}).name, fac) .. " leadership REFUSES your protection: \"" .. tostring(d.statement):sub(1, 140) .. "\"" }) end)
        log("REFUSED by " .. fac .. "'s council")
        return true
    elseif d.kind == "renounce_protection" then
        pcall(function() AddUITriggeredEvent("ai_influence", "pol_release", { v = fac, mode = "renounce" }) end)
        pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification",
            message = "[Diplomacy] The " .. facName((A._strat[fac] or {}).name, fac) .. " leadership RENOUNCES its oath to you: \"" .. tostring(d.statement):sub(1, 140) .. "\"" }) end)
        log("RENOUNCED by " .. fac .. "'s council")
        return true
    end
    return false
end

if RegisterEvent then
    RegisterEvent("AIChat.vassal", function(_, param)
        local e = A.AssocVassalIn(A._vassals, param)
        local q = tostring(param or "")
        local v=q:match("v=([^|]*)")
        local pending=v and A._polPending and A._polPending[v]
        local prior=pending and A.parseBackendConfig and A.parseBackendConfig(pending.param)
        if v and (q:match("on=([^|]*)") == "0" or not e or e.s ~= "player") and A._stratSt and A._stratSt.suzreq then
            if A._stratSt.suzreq[v] ~= nil or A._stratSt.suzreq["last:" .. v] ~= nil then
                A._stratSt.suzreq[v], A._stratSt.suzreq["last:" .. v] = nil, nil
                if A.StratSaveSt then pcall(A.StratSaveSt) end
            end
        end
        if v and A.NewsPolDrop and (q:match("on=([^|]*)")=="0" or (prior and e and tostring(prior.s or "")~=tostring(e.s or ""))) then A.NewsPolDrop(v)end
        if e and e.tick and A.EstatesTick then pcall(A.EstatesTick, q:match("v=([^|]*)"), e) end   -- #813
        if e and e.unrest then   -- #800 every vassal, not only the commander's
            local v = q:match("v=([^|]*)")
            local who = (e.s == "player") and "the commander's" or (tostring((A._strat and A._strat[e.s] or {}).name or e.s) .. "'s")
            if v and A.StratEngage then pcall(A.StratEngage, v, 40, "unrest: our people's loyalty to " .. who .. " rule has fallen to " .. tostring(math.floor(e.hap or 0)) .. "/100") end
        end
    end)
end
log("aic_assoc.lua loaded")
