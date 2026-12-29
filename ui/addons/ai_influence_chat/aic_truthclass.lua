-- aic_truthclass.lua - SPEC-912 S1 TRUTH LABELS (F1, F16). Ken 2026-10-27: "very strict guardrails ... this is the core of
-- everything: how the AI understands and is given information."
--
-- Phase 0 found that two GLOBAL sentences override ~20 accurate block labels ("(engine facts ...)", "their own words",
-- "they can be stale or wrong"): the conversation's GROUNDING RULE told every NPC that everything marked as known facts,
-- news, standing or traffic is GROUND TRUTH (aic_uix.lua, the sys head; F1), and the GNN newscast called its whole feed
-- "VERIFIED GROUND TRUTH (engine-measured)" though most of it is reports, invented colour among them (F16). So rumour,
-- invented events and an NPC's own guesses reached the model labelled as the real state of the world.
-- S1 replaces exactly those two sentences with a legend that matches the block labels already there: engine facts are
-- the world; news is reports; what others said is hearsay; memories are impressions. Nothing else changes (one change per
-- slice - the gate proves the prompt differs ONLY in these spans).
-- Switch (guardrail 11): SETTINGS > SOCIAL > CONVERSATION "NPCs tell fact from rumour" (TRUTH.labels); OFF restores the old
-- sentences byte for byte. Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][TRUTH] " .. tostring(m)) end end

A.TRUTH = A.TRUTH or { labels = true }

-- the OLD sentences, byte for byte: the OFF path and the parity baseline
A.TRUTH_OLD_RULE = " GROUNDING RULE (critical): everything marked as known facts, news, standing or traffic in"
    .. " this prompt is GROUND TRUTH \226\128\148 the real state of the world."
A.TRUTH_OLD_NEWS = "THIS CYCLE'S VERIFIED GROUND TRUTH (engine-measured - build on it, never contradict it):\n"

A.TRUTH_RULE = " HOW TO WEIGH WHAT YOU ARE TOLD (critical): your ship, your hold, your orders, standing, traffic and"
    .. " anything marked as engine facts are the REAL state of the world - never contradict them. The galactic news is what"
    .. " is being reported: mostly true, but a report can be wrong or embellished. Rumours, gossip and anything someone told"
    .. " you are hearsay - say who said it. What you remember about the player is your own memory and impression, not proof."
A.TRUTH_NEWS = "THIS CYCLE'S RECORD (WAR FRONTS and the GALAXY SNAPSHOT are engine-measured - never contradict them; RECENT"
    .. " DEVELOPMENTS are reports - mostly true, a dispatch may be embellished):\n"

-- #912 S2d: the same legend DESCRIBING the evidence only - how a person reacts to hearsay is theirs (their lens, below), so the
-- prescription "say who said it" goes
A.TRUTH_RULE_DESC = " HOW TO WEIGH WHAT YOU ARE TOLD (critical): your ship, your hold, your orders, standing, traffic and"
    .. " anything marked as engine facts are the REAL state of the world - never contradict them. The galactic news is what"
    .. " is being reported: mostly true, but a report can be wrong or embellished. Rumours, gossip and anything someone told"
    .. " you are hearsay - what someone said, not what you saw. What you remember about the player is your own memory and"
    .. " impression, not proof."
function A.TruthRule()
    if A.TRUTH.labels == false then return A.TRUTH_OLD_RULE end
    return (A.TRUTH.lens == false) and A.TRUTH_RULE or A.TRUTH_RULE_DESC
end
function A.TruthNewsHeader() return (A.TRUTH.labels == false) and A.TRUTH_OLD_NEWS or A.TRUTH_NEWS end

-- #912 S2a (F4, F6, F20): text a MODEL wrote reaches other models as a report, never beside the record as if it were one.
-- Three writers put model text into the shared world ledger: the galaxy-event generator (dyn_*), an NPC's own security
-- report (security, from the conversation) and the vassal-story correspondent (a public pact). New rows carry src =
-- "model"; rows saved before the tag are recognised by kind - every ENGINE-raised security or pact row carries a subtype
-- (u = leak_traced, agent_exposed, vassal_released, rebellion) or a secret visibility, and the model's never do.
-- SETTINGS > SOCIAL > CONVERSATION "Invented news is told as rumour" (TRUTH.reports); OFF = one list, as before.
if A.TRUTH.reports == nil then A.TRUTH.reports = true end
function A.TruthReports() return A.TRUTH.reports ~= false end
function A.WorldEventIsModel(e)
    if type(e) ~= "table" then return false end
    if e.src == "model" then return true end
    if e.src ~= nil and e.src ~= "" then return false end
    local k = tostring(e.k or "")
    if k:sub(1, 4) == "dyn_" then return true end
    if (k == "security" or k == "pact") and tostring(e.u or "") == "" and (e.vis == nil or e.vis == "" or e.vis == "public")
       and tostring(e.to or "") ~= "" then return true end
    return false
end
A.TRUTH_REPORTS_HEAD = " Unconfirmed reports going around (they may be exaggerated or false - if you pass one on, say it is talk): "
-- #912 S2d: what the talk IS, not what to do with it (whether they pass it on as fact is their lens)
A.TRUTH_REPORTS_HEAD_DESC = " Talk going around that nobody has confirmed (it may be true, exaggerated or false): "
-- hear (optional, #912 S2d belief roll): { card, token, faction, faction_id, evs = the ledger rows behind `list`, line for
-- line } - each piece of talk then carries what THIS person makes of it (A.BeliefRoll)
function A.TruthReportsLine(list, hear)
    if type(list) ~= "table" or #list == 0 then return "" end
    local items = list
    if type(hear) == "table" and A.BeliefOn() then
        items = {}
        for i, l in ipairs(list) do
            local b = A.BeliefRoll(hear, (type(hear.evs) == "table") and hear.evs[i] or nil, l)
            items[i] = b and (tostring(l) .. " (" .. b.play .. ")") or l
        end
    end
    return ((A.TRUTH.lens == false) and A.TRUTH_REPORTS_HEAD or A.TRUTH_REPORTS_HEAD_DESC) .. table.concat(items, "; ") .. "."
end
-- the council's WHAT JUST HAPPENED: its engine reasons stay there; a galaxy event (reason "galaxy event: <title>", aic_uix.lua
-- DynEventGenerate -> StratEngage) goes to its own line as a report (F20, Ken 2026-10-27: keep, label and limit)
A.TRUTH_GALAXY_PREFIX = "galaxy event: "
function A.TruthCouncilHappened(reasons)
    reasons = type(reasons) == "table" and reasons or {}
    local old = "\nWHAT JUST HAPPENED: " .. ((#reasons > 0) and table.concat(reasons, "; ") or "a routine review of the realm") .. "."
    if not A.TruthReports() then return old end
    local rec, rep = {}, {}
    for _, r in ipairs(reasons) do
        local s = tostring(r)
        if s:sub(1, #A.TRUTH_GALAXY_PREFIX) == A.TRUTH_GALAXY_PREFIX then rep[#rep + 1] = s:sub(#A.TRUTH_GALAXY_PREFIX + 1)
        else rec[#rec + 1] = s end
    end
    if #rep == 0 then return old end
    return "\nWHAT JUST HAPPENED: " .. ((#rec > 0) and table.concat(rec, "; ") or "nothing on your realm's record has changed") .. "."
        -- floor model, 2026-10-28: "unconfirmed ... may be false" alone let gpt-oss-120b write "we have seized three Antigone carriers
        -- through their mutiny" in 1 sample of 6 - so it also says what NOT to do with a report
        .. "\nGNN REPORTS (unconfirmed talk, NOT your realm's record - it may be exaggerated or false; never count it as something"
        -- #912 S2d: the realm's own reckoning stays true (knowledge); whether the leaders believe the talk, use it or call it a
        -- report is theirs - "and if you mention it, call it a report" prescribed that for every council
        .. " you have gained or lost" .. ((A.TRUTH.lens == false) and ", and if you mention it, call it a report" or "") .. "): "
        .. table.concat(rep, "; ") .. "."
end

-- #912 S2d THE CHARACTER'S LENS. Ken 2026-10-28: "if everybody knows fake news is fake, then everyone's super intelligent ...
-- very unrealistic ... how do personality traits affect the output of the compiler?" - and: understand the philosophy, do not
-- build a gullibility rule. The governing principle: TRUTH IN THE DATA, CHARACTER IN THE READING. The compiler says honestly
-- what each piece of evidence is (S1 legend, S2a labels); WHO THIS PERSON IS comes from their own minted traits (DndTraits:
-- suspicion, duty, greed, nerve, 0-10, fixed per person, tinted by culture); WHAT THEY DO WITH IT is theirs. So this states
-- the person, never a rule: a trusting dockhand passes a scandal on as fact, a loyal officer is slow to believe what shames
-- his own people, a frightened one makes bad news worse in the telling - and none of it changes the labels underneath.
-- Every suspicion band says something (the extremes alone left most people with no lens and the floor model's one sensible
-- default). SETTINGS > SOCIAL > CONVERSATION "People hear through who they are" (TRUTH.lens; OFF = S2a as shipped, byte for
-- byte) and "How much people believe what they hear" (TRUTH.lean: -3 TRUSTING, 0 AS THEY ARE, +3 DOUBTING).
if A.TRUTH.lens == nil then A.TRUTH.lens = true end
if A.TRUTH.lean == nil then A.TRUTH.lean = 0 end
local SUSPICION = {
    { 2, "you take people at their word and pass on what you hear the way you heard it" },
    { 4, "you believe most of what you hear unless it sounds wrong to you" },
    { 6, "you weigh what you hear by who it came from" },
    { 8, "you doubt talk you have not seen for yourself" },
    { 10, "you trust nothing you have not seen with your own eyes, the news included" },
}
-- token/faction exactly as the dice mint them (DndTurnCheck), so a person's lens and their dice are the same person
function A.HearingLens(card, token, faction)
    if A.TRUTH.lens == false or type(card) ~= "table" then return "" end
    local t = (A.DndTraits and A.DndTraits(card, token, faction)) or card.dnd or {}
    local function v(x) return math.max(0, math.min(10, math.floor(tonumber(x) or 5))) end
    local susp = math.max(0, math.min(10, v(t.suspicion) + math.floor(tonumber(A.TRUTH.lean) or 0)))
    local parts = {}
    for _, b in ipairs(SUSPICION) do if susp <= b[1] then parts[#parts + 1] = b[2]; break end end
    local duty, greed, nerve = v(t.duty), v(t.greed), v(t.nerve)
    if duty >= 7 then
        parts[#parts + 1] = "you are loyal to your own people - slow to believe what shames them, quick to believe what shames their enemies"
    elseif duty <= 3 then
        parts[#parts + 1] = "you owe your own people little - you repeat what shames them as readily as anything else"
    end
    if greed >= 7 then parts[#parts + 1] = "you listen for what a piece of news could be worth to you" end
    if nerve <= 3 then parts[#parts + 1] = "alarming news frightens you, and it grows when you pass it on"
    elseif nerve >= 8 then parts[#parts + 1] = "alarming talk does not move you" end
    return " HOW YOU TAKE WHAT YOU HEAR (this is who you are, not a rule): " .. table.concat(parts, "; ") .. "."
end

-- #912 S2d THE BELIEF ROLL (decision ledger 2026-10-28, Ken: "Belief roll, like the dice"). Measured on the floor model
-- (gpt-oss-120b, 4 variants x 6 people): the written lens above moved NOBODY - the label wording decided every reply. The
-- dice note is the one thing the floor model reliably plays, so belief goes the same way: PERSONALITY SETS THE ODDS, THE
-- DICE DECIDE, THE CHARACTER PLAYS IT. Per person, per piece of talk, one seeded roll (the same person hearing the same
-- talk always lands the same way - a reload never re-rolls). The odds are theirs:
--   suspicion (after the lean setting) - the trusting believe, the suspicious doubt;
--   duty, when the talk is about their OWN people - the loyal are slow to believe it, the disloyal quick;
--   duty, when it is about a faction their people are at WAR with (the ledger's war rows) - the loyal believe it readily;
--   nerve, when the talk is alarming (a military or anomalous event, a security report) - the frightened believe it.
-- Only TALK is rolled: what the engine recorded is never rolled (knowledge is true). The labels underneath do not move.
-- SETTINGS > SOCIAL > CONVERSATION "Belief is left to the dice" (TRUTH.roll; OFF = the written lens alone).
if A.TRUTH.roll == nil then A.TRUTH.roll = true end
function A.BeliefOn() return A.TRUTH.lens ~= false and A.TRUTH.roll ~= false end
A.BELIEF_TIERS = {   -- roll <= chance believes; up to 20 past it is unsure; beyond, they doubt it
    -- worded like the dice note, as an outcome: floor model 2026-10-28, 18 people - "you believe this one" was played 11 of
    -- 18 (believers still hedged), these 17 of 18
    { id = "BELIEVE", play = "you believe it - to you it is simply true" },
    { id = "UNSURE", play = "you are not sure what to make of it" },
    { id = "DOUBT", play = "you don't believe a word of it" },
}
local function norm(s) return (tostring(s or ""):lower():gsub("[^%a]", "")) end
-- is ledger name `x` (a display name or an id) this faction (`fid` id, `fname` display name)?
local function isFac(x, fid, fname)
    x = norm(x)
    if x == "" or x == "all" then return false end
    fid, fname = norm(fid), norm(fname)
    return x == fid or x == fname or (#fid >= 4 and x:find(fid, 1, true) ~= nil)
end
-- the factions this person's people are at war with, from the ledger's war/peace rows (the engine's record)
function A.BeliefEnemies(evts, fid, fname)
    local war = {}
    for _, e in ipairs(type(evts) == "table" and evts or {}) do
        if type(e) == "table" and (e.k == "war" or e.k == "peace") then
            local a, b = e.af or e.a, e.bf or e.b
            local other = isFac(a, fid, fname) and b or (isFac(b, fid, fname) and a) or nil
            if other then war[norm(other)] = (e.k == "war") or nil end
        end
    end
    return war
end
-- a ledger name against the enemy ids ("Holy Order of the Pontifex" -> "holyorder...")
local function inWar(enemies, x)
    x = norm(x)
    if type(enemies) ~= "table" or x == "" then return false end
    for k in pairs(enemies) do if x == k or (#k >= 4 and x:find(k, 1, true)) then return true end end
    return false
end
local ALARM = { dyn_military = true, dyn_anomalous = true, security = true, combat = true }
-- pure: the chance (5..95) that this person believes this piece of talk, and what it is about (for the trace)
function A.BeliefChance(traits, e, fid, fname, enemies)
    local function v(x) return math.max(0, math.min(10, math.floor(tonumber(x) or 5))) end
    local susp = math.max(0, math.min(10, v(traits.suspicion) + math.floor(tonumber(A.TRUTH.lean) or 0)))
    local duty, nerve = v(traits.duty), v(traits.nerve)
    local c, about = 50 - 6 * (susp - 5), "others"
    if type(e) == "table" then
        -- a security report names where it was filed, not who it is about: an incident, never "their people"
        local a, b = e.af or e.a, e.bf or e.b
        if e.k == "security" or e.k == "combat" then a, b = nil, nil end
        if isFac(a, fid, fname) or isFac(b, fid, fname) then
            c, about = c - 5 * (duty - 5), "own"
        elseif inWar(enemies, a) or inWar(enemies, b) then
            c, about = c + 3 * (duty - 5), "enemy"
        end
        if ALARM[tostring(e.k or "")] then c, about = c + 4 * (5 - nerve), about .. "+alarm" end
    end
    return math.max(5, math.min(95, c)), about
end
-- hear = { card, token, faction, faction_id }; e = the ledger row (or nil); line = the text as heard
function A.BeliefRoll(hear, e, line)
    if not A.BeliefOn() or type(hear) ~= "table" or type(hear.card) ~= "table" then return nil end
    local traits = (A.DndTraits and A.DndTraits(hear.card, hear.token, hear.faction)) or hear.card.dnd or {}
    hear.enemies = hear.enemies or A.BeliefEnemies(A._worldEvents, hear.faction_id, hear.faction)
    local chance, about = A.BeliefChance(traits, e, hear.faction_id, hear.faction, hear.enemies)
    local key = (type(e) == "table" and tonumber(e.n)) and ("n" .. tostring(e.n)) or tostring(line or "")
    local roll = A.Roll100 and A.Roll100("belief|" .. tostring(hear.token) .. "|" .. key) or 50
    local tier = (roll <= chance) and A.BELIEF_TIERS[1] or ((roll <= chance + 20) and A.BELIEF_TIERS[2] or A.BELIEF_TIERS[3])
    log("BELIEF " .. tostring(hear.token) .. " " .. key .. " about=" .. about .. " chance=" .. chance .. " roll=" .. roll .. " -> " .. tier.id)
    return { id = tier.id, play = tier.play, chance = chance, roll = roll, about = about }
end

-- #912 S2b (F20, Ken 2026-10-27: "keep, label and limit") HOW HARD A TALE PRESSES A COUNCIL. A galaxy event is a model's
-- invention; its faction_engagement (the leaders who must respond, and how strongly) went straight into council pressure,
-- capped only at 100 - so one invented tale at 50+ convened a council by itself (the threshold is 50: STRAT_CFG.thresh).
-- The tale still presses (it is labelled a report since S2a), but at most TRUTH.press: NORMAL 40 is enough to stir the
-- leaders and to weigh in the pressure roll, never enough to call a council alone; real events do the rest.
-- SETTINGS > POLITICAL > DIPLOMACY "How hard galaxy events press leaders": OFF 0 / LIGHT 20 / NORMAL 40 / FULL 100
-- (FULL = as before, byte for byte: StratEngageApply caps at 100 anyway).
if A.TRUTH.press == nil then A.TRUTH.press = 40 end
function A.TruthEventPress(amount)
    local a = math.floor(tonumber(amount) or 0)
    local cap = math.floor(tonumber(A.TRUTH.press) or 40)
    if cap <= 0 or a <= 0 then return 0 end
    return math.min(a, cap)
end

-- #912 S2c (F11) A MOVE IS TOLD IN WORDS. A relations row (k = "shift") carries the engine's token in `to` - the council's
-- move (declare_war, seek_peace ... md/ai_influence_diplomacy.xml), a standing bucket (friendly ...), "hold", or, for a
-- sanction (ap = economic, md/aic_econ.xml), a whole sentence - and the news line people hear printed it raw: "relations
-- between X and Y have shifted to seek_peace". The actor is `a` (the diplomacy wire sends org = a). Anything else (seeded
-- prose, words we do not know) keeps the old line. SETTINGS > SOCIAL > CONVERSATION "Diplomatic news in plain words"
-- (TRUTH.words; OFF = the old line, byte for byte).
if A.TRUTH.words == nil then A.TRUTH.words = true end
local SHIFT_WORDS = {
    declare_war = "%s declared war on %s", accept_peace = "%s accepted peace with %s", surrender = "%s surrendered to %s",
    seek_peace = "%s sought peace with %s", refuse_peace = "%s refused peace with %s",
    ultimatum = "%s issued an ultimatum to %s", denounce = "%s denounced %s",
    demand_reparations = "%s demanded reparations from %s", offer_alliance = "%s offered an alliance to %s",
    accept_alliance = "%s accepted an alliance with %s", break_alliance = "%s broke its alliance with %s",
}
local SHIFT_BETWEEN = { improve = "relations between %s and %s improved", worsen = "relations between %s and %s worsened",
    hold = "relations between %s and %s are unchanged", war = "%s and %s are at war", hostile = "%s and %s are now hostile",
    neutral = "relations between %s and %s are now neutral", friendly = "%s and %s are now on friendly terms",
    allied = "%s and %s are now allies" }
-- the line a relations row reads as, or nil = the caller's old line
function A.ShiftWords(e)
    if type(e) ~= "table" then return nil end
    -- An Accord bulletin already names the confirmed action; it is never a report of a standing change.
    if e.k=="accord" and type(e.to)=="string" and e.to~="" then return e.to end
    if A.TRUTH.words == false then return nil end
    local a, b, to = tostring(e.a or ""), tostring(e.b or ""), tostring(e.to or "")
    if a == "" or b == "" or to == "" then return nil end
    if e.ap == "economic" then return to end   -- md/aic_econ.xml writes the whole sentence
    local f = SHIFT_WORDS[to] or SHIFT_BETWEEN[to]
    return f and string.format(f, a, b) or nil
end

-- #912 S2e SPEECH IS FREE, THE ENGINE KNOWS THE BLUFF (decision ledger 2026-10-28; Ken: "a council can't lie about a fleet
-- it doesn't have ... there's gameplay here that we're leaving on the table"; "the engine says he's bluffing"). Knowledge is
-- true, speech is free, actions are real. Two absolutes in the conversation forbade every invented specific - "Never present
-- invented specifics as data" and the intel grounding's "NEVER STATE INVENTED SPECIFICS as fact" - so "try it, we have a
-- billion ships" could not be said. Their reason (an invented detail would be treated as real) holds for an UNDECLARED
-- invention, not for a bluff the engine knows: so an invented specific is allowed only as a DECLARED bluff
-- ("bluff":{"said","truth"} - the other side never sees it). A declared bluff is a stat (card.bluffs) and a debug line,
-- never a fact in anyone's knowledge. The player's read on it is ROLLED - his way with people against the bluffer's nerve
-- (a steady liar holds) - and always LOGGED; it reaches the Read line only if he turns "Sense a bluff" on (default OFF,
-- Ken: "the player should not be automatically made aware ... keep a debug log"). Conversations first; councils later.
-- SETTINGS > SOCIAL > CONVERSATION "People may bluff" (TRUTH.bluff; OFF = the old sentences byte for byte) and "Sense a
-- bluff" (TRUTH.bluffRead).
if A.TRUTH.bluff == nil then A.TRUTH.bluff = true end
if A.TRUTH.bluffRead == nil then A.TRUTH.bluffRead = false end
function A.TruthBluffOn() return A.TRUTH.bluff ~= false end
A.TRUTH_DECEIVE_OLD = " Never present invented specifics as data. If you chose to deceive the player this reply, also include"
    .. ' "deceived":true in the JSON (they will not see this flag).'
A.TRUTH_DECEIVE_NEW = " Never present invented specifics as data - except as a deliberate bluff or lie you choose to tell, and"
    .. " then you declare it: if anything you say this reply is something you know is false, include"
    .. ' "bluff":{"said":"<the false thing, in a few words>","truth":"<what is really so, as far as you know>"} in the JSON (the other side never sees it).'
A.TRUTH_INTEL_OLD = " The one absolute: NEVER STATE INVENTED SPECIFICS as fact - no made-up fleet positions,"
    .. " ship counts, movements, plans, sectors or names. Bluffing vaguely is roleplay; fabricating"
    .. " details is not, because they would be treated as real."
A.TRUTH_INTEL_NEW = " The one absolute: a made-up fleet position, ship count, movement, plan, sector or name is only ever a"
    .. ' DELIBERATE bluff, declared in "bluff" - never an invented detail passed off as real.'
function A.TruthDeceiveRule() return A.TruthBluffOn() and A.TRUTH_DECEIVE_NEW or A.TRUTH_DECEIVE_OLD end
function A.TruthIntelRule() return A.TruthBluffOn() and A.TRUTH_INTEL_NEW or A.TRUTH_INTEL_OLD end
-- pure: the chance (5..95) the player senses a bluff - his way with people (DndPlayerStats.negotiation, 0-10) against the
-- bluffer's nerve (DndTraits, 0-10): a steady liar holds, a nervous one shows it
function A.BluffReadChance(stats, traits)
    local neg = math.max(0, math.min(10, tonumber(type(stats) == "table" and stats.negotiation) or 4))
    local nerve = math.max(0, math.min(10, tonumber(type(traits) == "table" and traits.nerve) or 5))
    return math.max(5, math.min(95, math.floor(40 + 5 * (neg - 4) - 6 * (nerve - 5))))
end
A._bluffSeen = A._bluffSeen or {}
A._bluffRolled = A._bluffRolled or {}

-- THE BLUFF ROLL. Floor model 2026-10-28 (12 captains under threat, gpt-oss-120b): with the written permission alone NOBODY
-- bluffed - 0 of 12, every one told the truth ("there are no warships behind me - just this lone courier") - the S2d lesson
-- again: on the floor model a written permission changes nothing, the dice do. Ken: "it could just say bluff roll ... the
-- engine says he's bluffing". So, like the dice: on a line that threatens a foreign NPC or presses him about his strength or
-- backing, ONE seeded roll per person per turn decides whether he bluffs; the odds are his - nerve (the bold bluff, the
-- frightened do not) and greed, shifted by "How often people bluff" (TRUTH.bluffLean). On BLUFF he is told so, as the dice
-- tell a check's outcome; on "honest" nothing is said (no prescription). The engine knows either way: it is logged
-- (BLUFFROLL) and a rolled bluff is counted whether or not the model declares it. His own crew are never rolled.
if A.TRUTH.bluffLean == nil then A.TRUTH.bluffLean = 0 end
-- A topic is not a challenge to the listener's strength: "Paranid warship movements" once rolled a bluff.
-- Use the shared word/clause reader, with the listener as the subject; ordinary quantities and file backups stay ordinary.
local STRENGTH_Q
local STRENGTH_SPECS = {
    "your (fleet|warships|reinforcements|escort|military backing|strength)",
    "how many (ships|warships|fighters|destroyers|carriers|escorts) (do you have|do you really have|have you got|are under your command)",
    "do you have (backup|reinforcements|an escort|support)",
    "who (backs|supports|protects|is backing|is supporting) you",
    "(are you|you are|you seem|you look) (alone|unprotected|outnumbered)",
    "(help|backup|reinforcements) (coming for you|on the way to you)",
    "(will|can|would) your (friends|allies) (help|back|protect|defend) you",
    "you have no (backup|reinforcements|escort|warships|fleet)"
}
-- pure: does this line give him an occasion to bluff - a threat, or a push on HIS strength / backing?
function A.BluffOccasion(text, att)
    if type(att) == "table" then
        if att.own then return false end
        if (type(att.show) == "table" and att.show.threaten) or (type(att.read) == "table" and att.read.kind == "threat") then return true end
    end
    STRENGTH_Q = STRENGTH_Q or A.PhraseCompile(STRENGTH_SPECS)
    for _, clause in ipairs(A.PhraseSegments(A.PhraseNorm(text))) do
        if A.PhraseHit(clause.t, STRENGTH_Q) then return true end
    end
    return false
end
-- pure: the chance (5..90) he bluffs - nerve and greed, then the lean setting
function A.BluffChance(traits)
    local function v(x) return math.max(0, math.min(10, math.floor(tonumber(x) or 5))) end
    traits = type(traits) == "table" and traits or {}
    local c = 30 + 6 * (v(traits.nerve) - 5) + 3 * (v(traits.greed) - 5) + math.floor(tonumber(A.TRUTH.bluffLean) or 0)
    return math.max(5, math.min(90, c))
end
-- floor model 2026-10-28, lean 60 (11 rolled bluffs each): "you BLUFF ... Declare it" in the system prompt -> 1 of 4 played;
-- this wording in the system prompt -> 3 of 11; this wording on the player's line (BluffUserNote, where the dice verdict
-- rides) -> 11 of 11 played and declared, 0 undeclared counts, the one honest roll stayed honest
A.TRUTH_BLUFF_NOTE = " BLUFF CHECK - the dice have ALREADY decided: you are BLUFFING this turn, and you MUST play it. If this line"
    .. " threatens you or presses you about your strength or backing, answer with strength you do NOT have: say something"
    .. " specific and FALSE that makes you look stronger - warships close by that are not there, friends already on their way,"
    .. ' a trap waiting. Do not admit you are alone or weak. Put the false thing in "bluff":{"said":"<what you claimed>",'
    .. '"truth":"<what is really so>"}.'
-- the bluff note for THIS line ("" when there is no occasion, he is your own, or the dice said honest)
function A.BluffPromptFor(card, ctx, text, att)
    if not A.TruthBluffOn() or type(card) ~= "table" or type(ctx) ~= "table" then return "" end
    if tostring(ctx.real_facid or "") == "player" then return "" end
    if not A.BluffOccasion(text, att) then return "" end
    local dtok = tostring(ctx.target or "") .. "|" .. tostring(ctx.npc_ship or "")
    local traits = (A.DndTraits and A.DndTraits(card, dtok, ctx.faction)) or card.dnd or {}
    local chance = A.BluffChance(traits)
    local n = #(type(card.turns) == "table" and card.turns or {}) + 1
    local roll = A.Roll100 and A.Roll100("bluff|" .. dtok .. "|" .. n) or 100
    local bluff = roll <= chance
    A._bluffRolled[dtok] = bluff or nil
    log("BLUFFROLL " .. dtok .. " turn=" .. n .. " chance=" .. chance .. " roll=" .. roll .. " -> " .. (bluff and "BLUFF" or "honest"))
    return bluff and A.TRUTH_BLUFF_NOTE or ""
end
-- the outcome on the player's line, bracketed like the other notes there ("" on no occasion / honest / his own crew)
function A.BluffUserNote(card, ctx, text, att)
    local note = A.BluffPromptFor(card, ctx, text, att)
    return (note ~= "") and ("\n\n[" .. note:gsub("^%s+", "") .. "]") or ""
end

-- the reply is in: a bluff the dice ROLLED or the model DECLARED is a stat, the read roll and a debug line. Never touches
-- card.facts. Returns the record, or nil (no bluff, or bluffing OFF). ctx/token as the conversation has them.
function A.BluffRecord(card, obj, token, ctx)
    if not A.TruthBluffOn() or type(card) ~= "table" then return nil end
    ctx = type(ctx) == "table" and ctx or {}
    local dtok = tostring(ctx.target or "") .. "|" .. tostring(ctx.npc_ship or "")   -- the dice's person (DndTurnCheck)
    local rolled = A._bluffRolled[dtok] == true
    A._bluffRolled[dtok] = nil
    local b = (type(obj) == "table" and type(obj.bluff) == "table") and obj.bluff or nil
    local said = b and tostring(b.said or ""):gsub("[%c|]", " "):sub(1, 160) or ""
    local declared = said:gsub("%s", "") ~= ""
    if not declared and not rolled then return nil end
    if not declared then said = "(the dice said bluff; the reply declared nothing)" end
    local truth = b and tostring(b.truth or ""):gsub("[%c|]", " "):sub(1, 160) or ""
    card.bluffs = (tonumber(card.bluffs) or 0) + 1
    local traits = (A.DndTraits and A.DndTraits(card, dtok, ctx.faction)) or card.dnd or {}
    local stats = (A.DndPlayerStats and A.DndPlayerStats(ctx, card)) or {}
    local chance = A.BluffReadChance(stats, traits)
    local roll = A.Roll100 and A.Roll100("bluffread|" .. dtok .. "|" .. tostring(card.bluffs)) or 100
    local seen = roll <= chance
    local shown = seen and A.TRUTH.bluffRead == true
    A._bluffSeen[tostring(token)] = shown or nil
    log("BLUFF " .. tostring(token) .. " n=" .. card.bluffs .. " rolled=" .. (rolled and "yes" or "no") .. " declared=" .. (declared and "yes" or "no")
        .. " said=" .. said .. " | truth=" .. truth .. " | read chance=" .. chance
        .. " roll=" .. roll .. " -> " .. (seen and "SEEN" or "MISSED") .. (seen and (shown and " (shown)" or " (not shown: Sense a bluff is OFF)") or ""))
    return { said = said, truth = truth, chance = chance, roll = roll, seen = seen, shown = shown, rolled = rolled, declared = declared }
end
-- the Read line's word for the reply just in: once, then gone
function A.BluffReadShown(token)
    local k = tostring(token)
    local v = A._bluffSeen[k]
    A._bluffSeen[k] = nil
    return v == true
end

-- #912 S4 (F10) HIS OWN GUESS IS HIS IMPRESSION. The model's memory_updates are filed as npc_claim and were rendered under
-- "Facts you remember about the player" beside what the engine saw (game_observed) and what the player said (player_claim) -
-- so a guess made one turn ("The player is secretly working for the Teladi") came back the next as a fact. Each line now
-- says where it came from: what he saw stays plain; what the player said is the player's word; his own inference is his
-- impression. Lines that already name their source (gossip: "X told me", "in confidence") are left as they are. Truth in
-- the data: he may still believe his impression - the label only says honestly what it is.
-- SETTINGS > SOCIAL > CONVERSATION "People know a hunch from a fact" (TRUTH.impress; OFF = the old block byte for byte).
if A.TRUTH.impress == nil then A.TRUTH.impress = true end
A.TRUTH_MEM_OLD = " Facts you remember about the player: "
A.TRUTH_MEM_NEW = " What you remember about the player - what you saw, what you were told, and your own impressions (an impression"
    .. " is not proof): "
local ATTRIB = { "told me", "told you", "said ", "heard", "confided", "in confidence", "rumou?r", "reported" }
-- floor model 2026-10-28 (gpt-oss-120b, his own guess "the player is secretly working for the Teladi"): OFF 7 of 10 told it
-- as seen or known ("I've observed your dealings with the Teladi"); "your own impression: " 2 of 5; this label 0 of 6
A.TRUTH_IMPRESS_LABEL = "a hunch of yours - you never saw it happen: "
A.TRUTH_TOLD_LABEL = "the player told you: "
-- the memory block's header and lines; lines = the rendered memories (VisibleFacts / RecallFor), card = whose they are
function A.MemBlockFor(card, lines)
    if type(lines) ~= "table" or #lines == 0 then return "" end
    if A.TRUTH.impress == false or type(card) ~= "table" then return A.TRUTH_MEM_OLD .. table.concat(lines, "; ") .. "." end
    local prose = A.FactForDisplay or tostring
    -- an engine-filed memory carries its source as a leading marker ("[records]", "[episode]" - he was there, "[heard]",
    -- "[corrected]", "[loan]" ...) that the display prose strips; only the model's own memory_updates are unmarked. A marked
    -- memory keeps its source; only an UNMARKED claim can be his impression.
    local byText = {}
    for _, f in ipairs(type(card.facts) == "table" and card.facts or {}) do
        local t = tostring(f.t or "")
        local p = t:find("^%s*%[[%a ]+%]") and "marked" or f.p
        byText[t] = p
        local okp, pt = pcall(prose, t)
        if okp and pt then byText[tostring(pt)] = p end
    end
    local out = {}
    for i, l in ipairs(lines) do
        local s = tostring(l)
        local p, low, named = byText[s], s:lower(), false
        s = s:gsub("%.+$", "")   -- the block adds its own full stop (OFF printed "Teladi..")
        for _, k in ipairs(ATTRIB) do if low:find(k) then named = true; break end end
        if not named and (p == "npc_claim" or p == "model_color") then out[i] = A.TRUTH_IMPRESS_LABEL .. s
        elseif not named and p == "player_claim" then out[i] = A.TRUTH_TOLD_LABEL .. s
        else out[i] = s end
    end
    return A.TRUTH_MEM_NEW .. table.concat(out, "; ") .. "."
end

-- #912 S6 (F13) ONE LENGTH RULE. The conversation said "Reply in 1-3 short sentences." in its first line and "between 200
-- and 450 characters" in its JSON spec: two rules that disagree, and the model obeys whichever it weighs last. The JSON range
-- is the deliberate one (a hard range - the Bannerlord port); the head sentence goes, and the range is the player's:
-- SETTINGS > SOCIAL > CONVERSATION "How much people say" (A.REPLY_LEN: 1 BRIEF 100-250, 2 NORMAL 200-450, 3 FULL 350-700).
-- A.REPLY_ONE = false is the slice switch: both old rules, byte for byte.
if A.REPLY_ONE == nil then A.REPLY_ONE = true end
if A.REPLY_LEN == nil then A.REPLY_LEN = 2 end
A.REPLY_RANGES = { { 100, 250 }, { 200, 450 }, { 350, 700 } }
A.REPLY_HEAD_OLD = " Reply in 1-3 short sentences."
function A.ReplyHead() return (A.REPLY_ONE == false) and A.REPLY_HEAD_OLD or "" end
function A.ReplyRange()
    if A.REPLY_ONE == false then return 200, 450 end
    local r = A.REPLY_RANGES[math.floor(tonumber(A.REPLY_LEN) or 2)] or A.REPLY_RANGES[2]
    return r[1], r[2]
end

-- #912 S7 refusal and C-ORD-01 / DEC-70: reply intent owns new ship orders by default.
-- The old raw-command floors remain an explicit opt-in; refusal recognition is independent.
if A.REFUSE_OPEN == nil then A.REFUSE_OPEN = true end
if A.ORDER_COMMAND_RECOVERY == nil then A.ORDER_COMMAND_RECOVERY = false end
function A.OrderCommandRecoveryOn() return A.ORDER_COMMAND_RECOVERY == true end
-- Preserve the legacy opt-in prompt exactly; strict mode omits its implicit-execution promise.
A.REFUSE_PROMPT = ' If you will NOT carry out an order the player gave you - it is unlawful, suicidal or against your conscience -'
    .. ' say so in character and include "refuse":{"why":"<your reason>"} in the JSON: the order is then NOT issued, and your'
    .. ' refusal goes on your record. Without "refuse", an order he gave is carried out.'
A.ORDER_EXPLICIT_PROMPT = ' Ship orders change only through explicit supported orders in your reply JSON. If you omit orders'
    .. ' or return an empty orders array, existing ship orders stay unchanged; prose alone issues no command.'
    .. ' If you accept new work, include its typed order. When refusing, emit no orders.'
function A.RefusePromptLine()
    if A.OrderCommandRecoveryOn() then return (A.REFUSE_OPEN ~= false) and A.REFUSE_PROMPT or "" end
    local refusal = (A.REFUSE_OPEN ~= false) and A.REFUSE_PROMPT:gsub(' Without "refuse", an order he gave is carried out%.$', '') or ""
    return refusal .. A.ORDER_EXPLICIT_PROMPT
end
-- the reply's refusal, if any: logged, the player told, the officer's record. obj = the decoded reply; owned = his own officer.
-- Returns { why } or nil.
function A.RefusalOf(obj, ctx, card, text, owned)
    if A.REFUSE_OPEN == false or not owned or type(obj) ~= "table" then return nil end
    local r = obj.refuse
    local why = (type(r) == "table") and r.why or ((type(r) == "string") and r or nil)
    why = tostring(why or ""):gsub("[%c|]", " "):sub(1, 160)
    if why:gsub("%s", "") == "" then return nil end
    ctx = type(ctx) == "table" and ctx or {}
    local who = tostring(ctx.target_name or ctx.target or "the officer")
    local said = tostring(text or ""):gsub("[%c|]", " "):sub(1, 120)
    -- CODEX: consent to an unavailable capability is not an act of insubordination.
    if A.CaptainCommissionUnavailable and A.CaptainCommissionUnavailable(ctx,card,text,why) then
        ctx._commissionUnavailable=true
        if A.CaptainCommissionCorrection then A.CaptainCommissionCorrection(card) end
        log("CAPABILITY unavailable " .. who .. ": no ship-construction order was issued")
        pcall(function() AddUITriggeredEvent("ai_influence","action",{type="show_notification",
            message="NO ORDER GIVEN for ship construction: "..who.." cannot commission new ships; arrange them with a ship dealer."}) end)
        return {why="ship commissioning must be arranged with a ship dealer",unavailable=true}
    end
    log("REFUSED " .. who .. ": \"" .. said .. "\" - " .. why .. " (the order floors stand down)")
    pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification",
        message = who .. " refuses: " .. why }) end)
    if type(card) == "table" and A.AddCardFact then
        A.AddCardFact(card, "[refused] I refused the commander's order (\"" .. said .. "\"): " .. why, "game_observed", 6, "relationship")
    end
    return { why = why }
end

log("aic_truthclass.lua loaded")
