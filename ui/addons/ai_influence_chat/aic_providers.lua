-- aic_providers.lua - SPEC-912 PHASE 2b (SPEC-416 v2 Phase 2: "reproduce the old prompt through the new compiler before
-- changing inclusion"). Each provider of the conversation briefing that has been EXTRACTED renders its own span here:
-- render(T) returns exactly the text it adds (nil = it does not speak this turn, "" = it is marked and adds nothing).
-- SendDirectChat calls AI_Influence.Render(id, sys, T) where the inline block used to be; the text, the order and the marks
-- are byte for byte what they were (tools/compilergate_test.py: every census fixture identical, every extracted span opening
-- the way its provider does). The code below is MOVED, not rewritten - each block keeps the comments that explain it.
-- T (the turn): { ctx, card, text, token } - built once in SendDirectChat (on ctx._T: that closure is near LuaJIT's local
-- limit). Extracted in groups, one commit each; this is group 1: who the person is (the head and the character).
-- Reconcile: Notion "SPEC-912 Phase 2b - RECONCILE: the compiler assembles the briefing". Its own file: aic_uix.lua is past
-- the editor limit.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][PROVIDERS] " .. tostring(m)) end end

local R = {}   -- id -> render(T)

-- ---- group 1: who the person is ------------------------------------------------------------------------------------------

-- #301 TWO GROUNDING LIES IN ONE LINE, both found by Ken playing:
--   (a) "of the <faction> faction" - for a PLAYER-OWNED NPC, ctx.faction is the player's own
--       CHARACTER NAME, so a ship captain introduced himself as "a captain of the Yololios
--       Sanduras Rusiris XI faction". The player is not a government and has no faction name.
--   (b) "on a station" was HARDCODED for every NPC, including ship crew. That is almost certainly
--       why this captain's persona minted as "steady-eyed STATION captain" while he was flying a
--       ship - the prompt told him he was on a station, so he believed it. Same disease as the
--       docked/flying bug: we stated something false and the model faithfully repeated it.
local FACTION_PEOPLE = {
    argon = "Argon", antigone = "Argon", hatikvah = "Argon",
    teladi = "Teladi", ministry = "Teladi", scaleplate = "Teladi",
    paranid = "Paranid", holyorder = "Paranid", trinity = "Paranid",
    split = "Split", freesplit = "Split", boron = "Boron", terran = "Terrans", pioneers = "Terrans",
}
R["conv.identity"] = function(T)
    local ctx = T.ctx
    local aicOwn = (tostring(ctx.npc_owned or "") == "1") or (tostring(ctx.faction_id or "") == "player")
    local ship = ctx.situation_ship or ctx.npc_ship
    local aicWhere = " on a station"
    if ship and tostring(ship) ~= "" then
        aicWhere = " aboard the ship " .. tostring(ship)
    elseif ctx.situation_ship == "" and ctx.npc_ship and ctx.npc_ship ~= "" then
        aicWhere = "" -- The ship is gone. The player's location cannot tell us where the speaker went.
    end
    local aicAllegiance = aicOwn
        and ("in the player's own service - you are their employee and answer to them directly."
             .. " The player commands a private company, NOT a faction or government: never describe"
             .. " them, their ships or their holdings as a faction, and never use their personal name"
             .. " as the name of one")
        or ("of the " .. tostring(ctx.faction or "argon") .. " faction")
    local people = not aicOwn and FACTION_PEOPLE[ctx.real_facid]
    if people then aicAllegiance = aicAllegiance .. " (your people are the " .. people .. ")" end
    -- CLAUDE OWNCREW-RACE-1 (#206): your own crew know their race too (md npc_race; aic_world.lua OwnCrewPeople)
    local aicBorn = aicOwn and A.OwnCrewPeople and A.OwnCrewPeople(ctx)
    if aicBorn then aicAllegiance = aicAllegiance .. " (by birth you are " .. aicBorn .. ")" end
    -- END CLAUDE OWNCREW-RACE-1
    -- CODEX ENG5: the engine's captain role names ship duty, not the awarded Captain grade.
    local aicRole = tostring(ctx.role or "officer")
    local aicDuty = (aicRole == "captain") and "commanding your ship" or ("a " .. aicRole)
    return "You are " .. tostring(ctx.target or "a station officer") .. ", "
        .. aicDuty .. " " .. aicAllegiance .. aicWhere
        .. " in the X4 galaxy. Stay in character."
end

-- #912 S6 (F13): one length rule - the JSON spec's range (aic_truthclass.lua ReplyHead / ReplyRange)
R["rule.length"] = function(T)
    return (A.ReplyHead and A.ReplyHead()) or " Reply in 1-3 short sentences."
end

-- #912 S1 (F1): how to weigh each kind of fact, matching the block labels (aic_truthclass.lua; SETTINGS "NPCs tell
-- fact from rumour" - OFF, or the file missing, sends the old rule byte for byte)
R["rule.truth"] = function(T)
    return (A.TruthRule and A.TruthRule()) or (" GROUNDING RULE (critical): everything marked as known"
        .. " facts, news, standing or traffic in this prompt is GROUND TRUTH — the real state of the world.")
end

-- #912 S2d who THIS person is when they hear things (their own minted traits; aic_truthclass.lua HearingLens) - the
-- token and faction exactly as DndTurnCheck mints them, so the lens and the dice are the same person
R["char.lens"] = function(T)
    local ctx = T.ctx
    return (A.HearingLens and A.HearingLens(T.card, tostring(ctx.target or "") .. "|" .. tostring(ctx.npc_ship or ""),
        ctx.faction)) or ""
end

R["rule.deceive"] = function(T)
    return " You MAY deceive, bluff, deflect or"
        .. " withhold IN CHARACTER about things you actually know here, when it fits your persona, your"
        .. " trust in the player and your faction's interests. But you CANNOT cite specific records the"
        .. " game has not given you — manifests, prices, exact quantities, schedules, names: for those,"
        .. " deflect in character (offer to check, point to the trade terminal)."
        -- #912 S2e an invented specific only as a DECLARED bluff (aic_truthclass.lua TruthDeceiveRule; OFF = the old sentence)
        .. ((A.TruthDeceiveRule and A.TruthDeceiveRule()) or (" Never present invented specifics as data. If you chose"
            .. ' to deceive the player this reply, also include "deceived":true in the JSON (they will not see this flag).'))
end

-- #213: a self-generated persona (minted on the FIRST exchange, then stable) keeps this NPC's voice
-- distinct and consistent across conversations. Persona IS part of the card checksum — tamper-proof.
R["char.persona"] = function(T)
    local card = T.card
    if type(card.persona) == "string" and card.persona ~= "" then
        return " Your established persona: " .. card.persona .. " — stay true to that character."
    end
end

-- #245 (M2): the minted personal history rides every prompt - a CONSISTENT character forever
R["char.backstory"] = function(T)
    local card = T.card
    -- CLAUDE AUTOBIO-1: a life story written this session lands on the card this turn loaded (its StoreCard then keeps it)
    if AI_Influence.AutobioCardFill then pcall(AI_Influence.AutobioCardFill, T.token, card) end
    -- CLAUDE AUTOBIO-2: a whole character sheet adds its short core (values, motives, ways, tension, voice, the private part
    -- labelled private); without one this line is exactly as before
    local okC, core = pcall(function() return AI_Influence.AutobioCore and AI_Influence.AutobioCore(card.autobio, card.trust) end)
    core = (okC and type(core) == "string") and core or ""
    if type(card.backstory) == "string" and card.backstory ~= "" then return " Your history: " .. card.backstory .. core end
    -- CARD-ROOM-1: a tight card keeps no backstory copy of the sheet's summary; it is read from the sheet
    local sum = type(card.autobio) == "table" and card.autobio.summary
    if core ~= "" and type(sum) == "string" and sum ~= "" then return " Your history: " .. sum .. core end
    if core ~= "" then return core end
end

R["char.quirks"] = function(T)
    local card = T.card
    if type(card.quirks) == "string" and card.quirks ~= "" then
        return " Your quirks (show them naturally): " .. card.quirks .. "."
    end
end

-- #302 AUTHORITY: what this post DELIVERS vs what is BEYOND it. Deliberately NOT a prohibition -
--   Ken retired can/cannot: "I could absolutely pay a clerk to ATTEMPT to steal CEO secrets."
--   A beyond-reach request must stay attemptable, promisable and lie-able, with the DICE deciding
--   and consequences on failure. It is also the surface espionage recruits through, so it must
--   never be a wall. Placed immediately BEFORE the dice block on purpose: the model is told what
--   is beyond its post, then the dice decide whether the attempt lands.
-- CODEX envoy treasury FIX: the representative can report directed terms, not settle them.
local function publicReparations(state, from, to, now, ttl)
    local terms = state.peace and state.peace[from] and state.peace[from][to]
    if type(terms) ~= "table" or terms.payer ~= to then return nil end
    if state.pend and state.pend["peace|" .. from .. "|" .. to] then return nil end
    local at, amount = tonumber(terms.t), tonumber(terms.amount)
    if not at or not amount or not (at <= now and now - at <= ttl and amount > 0 and amount < math.huge) then return nil end
    return amount
end

local function representativeTreasuryBlock(T)
    if not (A.RepresentativeTreasuryRole and A.RepresentativeTreasuryRole(T.ctx)) then return "" end
    local rule = " STATE TREASURY: only your council decides whether your realm pays reparations, sends state aid or commits public funds."
        .. " State the council's recorded position. Give your own opinion or offer to relay a request for consideration."
        .. " Never pledge, authorize or announce payment, aid or a transfer on your own authority, even if persuaded or if a public claim is true."
        .. " Describe an existing decision or transfer only from a verified record. A demand is still a demand."
    local fac = T.ctx.real_facid
    local realms = A.ClaimRealms and A.ClaimRealms()
    local named = realms and A.ClaimRealmsNamed and A.ClaimRealmsNamed(T.text, realms, fac)
    if not named or #named ~= 1 then return rule end
    local target, facts = named[1], {}
    local name = realms[target]
    local pic = A._strat and A._strat[fac]
    local relation = pic and pic.rels and tonumber(pic.rels[target])
    if relation and A.REL and relation <= A.REL.WAR then
        facts[#facts + 1] = "Your realm is at war with " .. name .. "."
    end
    local state = A._stratSt
    local now, ttl = GetCurTime and GetCurTime(), A.STRAT_OFFER_TTL
    if type(state) == "table" and type(now) == "number" and type(ttl) == "number" then
        local incoming = publicReparations(state, target, fac, now, ttl)
        local outgoing = publicReparations(state, fac, target, now, ttl)
        if incoming then facts[#facts + 1] = name .. " has demanded " .. incoming .. " Cr in reparations from your council." end
        if outgoing then facts[#facts + 1] = "Your council has demanded " .. outgoing .. " Cr in reparations from " .. name .. "." end
    end
    return #facts > 0 and (rule .. " CURRENT DIPLOMACY: " .. table.concat(facts, " ")) or rule
end

R["role.post"] = function(T)
    local facId = (T.ctx.real_facid ~= "" and T.ctx.real_facid) or T.ctx.faction_id
    local aicAuth = A.RoleAuthority(T.ctx.role, facId)
    if aicAuth then
        return " YOUR POST: you are " .. aicAuth.l .. ", authority " .. aicAuth.a .. "."
            .. " You know about " .. aicAuth.k .. "."
            .. " Things you can simply do when asked: " .. aicAuth.d .. "."
            .. " BEYOND YOUR POST: " .. aicAuth.b .. "."
            .. A.PostActionScope()
            .. representativeTreasuryBlock(T)
            .. (A.DirectorateOfficeBlock and A.DirectorateOfficeBlock(T.token, T.ctx) or "") -- CODEX DEC80: authoritative own-actor office fact
    end
    return A.DirectorateOfficeBlock and A.DirectorateOfficeBlock(T.token, T.ctx) or nil -- CODEX DEC80: preserve an office on an otherwise unknown post
end

-- ---- group 3: what they deal in, answer to and weigh (economy, named ships, rank, law, trade intel, councils, temper, dice) ---
-- The turn's own reads stay in SendDirectChat as ordered steps between these renders (the line read once, the promotion read,
-- the cited lever, the mis-roll repair, the dice roll, the tone and attempt reads): each render stands where its block stood,
-- so everything it reads was set exactly as before. The roll reaches the renders on the turn (T.dnd).
local function npcIsOwned(ctx) return A.NpcIsOwned(ctx) end

local function uixlog(m) if DebugError then DebugError("[AICHAT][UIX] " .. tostring(m)) end end   -- the moved blocks log as before
-- each render below holds its block's ORIGINAL statements (sys = sys .. ...) from an empty sys, the mark dropped: the text it
-- returns is what the block appended; one that spoke only under a condition returns nothing (nil) when it does not hold

R["econ.broker"] = function(T)
    local ctx, card, text, token, dnd = T.ctx, T.card, T.text, T.token, T.dnd
    local sys = ""
    sys = sys .. AI_Influence.BrokerPromptBlock(ctx)   -- #290-s6 (helper: no new locals in this closure)
    T.brokerOnOffer = sys ~= ""   -- CODEX FIX10: immutable turn evidence, not the next reply's phrasing
    return sys
end

R["econ.hire"] = function(T)
    local ctx, card, text, token, dnd = T.ctx, T.card, T.text, T.token, T.dnd
    local sys = ""
    if AI_Influence.HirePromptBlock then sys = sys .. AI_Influence.HirePromptBlock(ctx) end   -- #783
    return sys
end

R["econ.ledger"] = function(T)
    local ctx, card, text, token, dnd = T.ctx, T.card, T.text, T.token, T.dnd
    local sys = ""
    if AI_Influence.LedgerPromptBlock then sys = sys .. AI_Influence.LedgerPromptBlock(ctx, text) end   -- #784 "where did my money go"
    return sys
end

R["econ.station_books"] = function(T)
    local ctx, card, text, token, dnd = T.ctx, T.card, T.text, T.token, T.dnd
    local sys = ""
    if AI_Influence.StnPromptBlock then sys = sys .. AI_Influence.StnPromptBlock(ctx, text) end   -- #891 N1 your own manager's books
    if AI_Influence.StnFundsPrompt then sys = sys .. AI_Influence.StnFundsPrompt(ctx, text, card) end   -- S4a only a direct order can offer terms
    if AI_Influence.ProfitPromptBlock then sys = sys .. AI_Influence.ProfitPromptBlock(ctx, text) end   -- GEMINI SPEC-TRADE-PROFIT-1
    return sys
end

R["econ.supply"] = function(T)
    local ctx, card, text, token, dnd = T.ctx, T.card, T.text, T.token, T.dnd
    local sys = ""
    if AI_Influence.SupplyPromptBlock then sys = sys .. AI_Influence.SupplyPromptBlock(ctx, text) end   -- #787 the station's real needs
    return sys
end

R["econ.loans"] = function(T)
    local ctx, card, text, token, dnd = T.ctx, T.card, T.text, T.token, T.dnd
    local sys = ""
    if AI_Influence.LoanPromptBlock then sys = sys .. AI_Influence.LoanPromptBlock(ctx, text, token) end   -- #892 a lender's books
    return sys
end

R["fleet.named_ships"] = function(T)
    local ctx, card, text, token, dnd = T.ctx, T.card, T.text, T.token, T.dnd
    local sys = ""
    -- #819e the commander's ships he names that are not under this officer (live: "our logs show no vessel named
    -- Colossus in our fleet" - the Colossus E was docked at the same station)
    if npcIsOwned(ctx) and AI_Influence.PlanShipFacts and AI_Influence.OwnShipList then
        local _ids = {}
        for _, l in ipairs(AI_Influence.FleetManifest(ctx)) do local i = l:match("^%s*(%u%u%u%-%d+)") if i then _ids[#_ids + 1] = i end end
        local _osl = AI_Influence.OwnShipList()
        local _wing = AI_Influence.PlanShipFacts(text, _osl, _ids, "WING SHIPS THE COMMANDER JUST NAMED", true)
        -- CLAUDE (Codex paused) 565, live 563: the speaker's OWN ship is his - told as his when the commander names it, and never
        -- listed below as "not under your command" (the Admiral's flagship was)
        local _self = ""
        if AI_Influence.OwnShipSelfLine then
            local _sid
            _self, _sid = AI_Influence.OwnShipSelfLine(text, _osl, ctx)
            if _sid then _ids[#_ids + 1] = _sid end
        end
        -- CLAUDE (Codex paused) 558, live 554/556: this block called every ship outside his VANILLA fleet "not under your command",
        -- 24,000 characters before the corps chain block said the same ships were his - and the Admiral refused three times. The
        -- chain is asked first; a ship it holds is listed as his and left out of the old line. No officers under him, or the chain
        -- OFF -> _cns is "" and nothing below differs from before.
        local _cns = ""
        if AI_Influence.ChainNamedShips and AI_Influence.AuthChainUnder then
            local _under = AI_Influence.AuthChainUnder(ctx)
            if #_under > 0 then
                local _below = (tonumber((AI_Influence.AUTH or {}).mission) == 1 and AI_Influence.AuthChainBelow) and AI_Influence.AuthChainBelow(ctx) or {}
                local _cid
                _cns, _cid = AI_Influence.ChainNamedShips(text, _osl, _under, _below)
                for _, i in ipairs(_cid or {}) do _ids[#_ids + 1] = i end
            end
        end
        local _psf = AI_Influence.PlanShipFacts(text, _osl, _ids, "SHIPS THE COMMANDER JUST NAMED")
        local _named = (_wing .. _psf):gsub("%s+", " "):gsub("^ ", "")
        uixlog("SHIPS NAMED: " .. #(_osl or {}) .. " ship(s) of the commander read; " .. ((_named ~= "") and _named:sub(1, 160) or "none named in his line")
            .. ((_cns ~= "") and (" | IN HIS CHAIN: " .. _cns:gsub("%s+", " "):sub(1, 200)) or ""))
        sys = sys .. _self .. _cns .. _psf .. _wing
        return sys
    end
end

local NCM_QUESTION_START = {
    what = true, who = true, which = true, how = true, ["do"] = true, are = true, is = true,
    can = true, could = true, would = true, tell = true, explain = true, describe = true,
    name = true, list = true, show = true,
}

local function ncmRosterPrompt(ladder)
    local A = AI_Influence
    local roster = A.NcmProjection and A.NcmProjection()
    if not (roster and roster.available and roster.active) then
        return " The current non-commissioned roster is unavailable. Say what you can verify."
    end
    local groups, lines = {}, {}
    for _, pilot in ipairs(roster) do
        if pilot.gradeSource == "recorded" and type(pilot.name) == "string" and pilot.name ~= "" then
            local key = pilot.grade .. (pilot.track or "")
            groups[key] = groups[key] or {}
            groups[key][#groups[key] + 1] = pilot.name:gsub("[%c]", " ")
        end
    end
    for _, row in ipairs(ladder) do
        local group = row.grade and groups[row.grade .. (row.track or "")]
        if group then
            table.sort(group)
            local track = row.track and ("E-" .. row.grade .. " " .. row.track .. " ") or ""
            lines[#lines + 1] = track .. row.title .. " (" .. #group .. "): " .. table.concat(group, ", ")
        end
    end
    local coverage = (not roster.complete or roster.pending > 0)
        and " The roster is incomplete. Only the recorded grades below are confirmed." or ""
    return coverage .. " CURRENT NON-COMMISSIONED ROSTER BY GRADE: "
        .. (#lines > 0 and (table.concat(lines, "; ") .. "."
            .. " Name the confirmed pilots in your answer, grouped by their recorded grade."
            .. " Use the names from this roster. A headcount alone leaves the question unanswered.")
            or "no confirmed names.")
end

local function ncmQuestionPrompt(said)
    local A = AI_Influence
    local text = tostring(said or "")
    local q = " " .. text:lower():gsub("[^%w]+", " ") .. " "
    local topic = q:match(" ncms? ") or q:find(" non commissioned ", 1, true)
        or q:find(" noncommissioned ", 1, true) or q:find(" enlisted ", 1, true)
        or q:match(" small craft pilots? ")
    if not topic then return "" end
    local start = q:match("^%s*(%w+)")
    local rankTopic = q:match(" ranks? ") or q:find(" ladder ", 1, true)
    local byRank = q:match(" by ranks? ") or q:find(" by grade ", 1, true)
    local roster = q:find(" roster ", 1, true) or q:find(" names ", 1, true)
        or q:find(" who ", 1, true) or ((start == "name" or start == "list") and (not rankTopic or byRank))
    if not (NCM_QUESTION_START[start] or text:find("?", 1, true)
        or (rankTopic and (start == "ncm" or start == "ncms" or start == "enlisted"))) then return "" end

    local ladder = A.NcmRankLadder(A.NCM_RANK_NAMES)
    local lines = {}
    for _, row in ipairs(ladder) do
        local label = row.office and "Fleet office" or ("E-" .. row.grade .. (row.track and " " .. row.track or ""))
        lines[#lines + 1] = label .. " " .. row.title .. " (" .. row.abbr .. ")"
    end
    local block = " NON-COMMISSIONED LADDER: " .. table.concat(lines, "; ")
        .. ". Use these names for questions about non-commissioned members. This ladder is separate from commissioned ranks."
    if A._corps and A._corps.ncmMode == false then
        return block .. " The non-commissioned ladder is inactive in this fleet's current crew mode."
    end
    return roster and (block .. ncmRosterPrompt(ladder)) or block
end

R["rank.chain"] = function(T)
    local ctx, card, text, token, dnd = T.ctx, T.card, T.text, T.token, T.dnd
    local sys = ""
    -- #462 RANK: what this officer may command, told every turn (aic_rank.lua owns the ladder).
    if npcIsOwned(ctx) and AI_Influence.RankPromptBlock then
        -- GEMINI #215: keep morale penalty intact while omitting repeated exact hull % on quiet follow-up turns
        local _prevQH = AI_Influence._confQuietHull
        AI_Influence._confQuietHull = (AI_Influence.QuietHullNow and AI_Influence.QuietHullNow(ctx, card, text)) and true or nil
        local _okR, _rk = pcall(function() return AI_Influence.RankPromptBlock(ctx, card, text) end)
        AI_Influence._confQuietHull = _prevQH
        if not _okR then error(_rk) end
        sys = sys .. _rk .. ncmQuestionPrompt(text)
            .. ((AI_Influence.CivCommissionPromptNote and AI_Influence.CivCommissionPromptNote(ctx, text)) or "")   -- CLAUDE (Gemini offline) CIVIL-CREW-2: a commission offered to civilian crew
        return sys
    end
end

R["law.foreign"] = function(T)
    local ctx, card, text, token, dnd = T.ctx, T.card, T.text, T.token, T.dnd
    local sys = ""
    if not npcIsOwned(ctx) and AI_Influence.LawPromptForeign then sys = sys .. AI_Influence.LawPromptForeign(ctx.real_facid, text, ctx.role) end   -- #887 his own power's law, only when the line is about the law (never a trader's or a civilian's)
    return sys
end

R["intel.trade"] = function(T)
    local ctx, card, text, token, dnd = T.ctx, T.card, T.text, T.token, T.dnd
    local sys = ""
    sys = sys .. AI_Influence.TradePromptBlock(ctx)     -- #319 knowledge gates action
    return sys
end

R["council.peace"] = function(T)
    local ctx, card, text, token, dnd = T.ctx, T.card, T.text, T.token, T.dnd
    local sys = ""
    if not npcIsOwned(ctx) and AI_Influence.StratPeacePromptBlock then sys = sys .. AI_Influence.StratPeacePromptBlock(ctx.real_facid) end   -- #721
    return sys
end

R["council.assoc"] = function(T)
    local ctx, card, text, token, dnd = T.ctx, T.card, T.text, T.token, T.dnd
    local sys = ""
    if not npcIsOwned(ctx) and AI_Influence.AssocPromptBlock then sys = sys .. AI_Influence.AssocPromptBlock(ctx.real_facid, text) end   -- #788
    return sys
end

-- #681 how the player's line reads (floor), and what an officer weighs when pressed (aic_temper.lua)
R["char.temper"] = function(T)
    local ctx, card, text, token, dnd = T.ctx, T.card, T.text, T.token, T.dnd
    local sys = ""
    if AI_Influence.TemperPromptBlock and AI_Influence._toneRead then
        local _mil = npcIsOwned(ctx) and not (AI_Influence.RankCivilianForContext and AI_Influence.RankCivilianForContext(ctx))
        sys = sys .. AI_Influence.TemperPromptBlock(ctx, card, AI_Influence._toneRead.read, npcIsOwned(ctx))
            .. ((_mil and AI_Influence.GossipPromptBlock and AI_Influence.GossipPromptBlock(card)) or "")   -- #682 what he will tell the mess
            .. ((_mil and AI_Influence.RivalsPromptBlock and AI_Influence.RivalsPromptBlock()) or "")   -- #698 known enemy officers
            .. ((_mil and AI_Influence.RoePromptBlock and AI_Influence.RoePromptBlock(card)) or "")   -- #699 an incident on his record
            .. ((_mil and AI_Influence.BoardPromptBlock and AI_Influence.BoardPromptBlock(card)) or "")   -- #700 a board on his record
            .. ((_mil and AI_Influence.MentorPromptBlock and AI_Influence.MentorPromptBlock(ctx.npc_seed)) or "")   -- #701 mentor / proteges
            .. ((_mil and AI_Influence.KnowPromptBlock and AI_Influence.KnowPromptBlock(card)) or "")   -- #714 need-to-know
            .. ((_mil and AI_Influence.KnowBreachBlock and AI_Influence.KnowBreachBlock(card)) or "")   -- #715 he talked
        uixlog("TEMPER read=" .. tostring(AI_Influence._toneRead.read.kind) .. " [" .. table.concat(AI_Influence._toneRead.read.hits, ",") .. "] owned=" .. tostring(npcIsOwned(ctx)))
        return sys
    end
end

-- U-D1: engine-owned dice ride the prompt; the LLM classifies the attempt and OBEYS the tier.
-- #566h giving a faction the warships it asked for is not a persuasion attempt: live, the offer was rolled as
-- "persuade", came up CATASTROPHIC, and the manager refused the gift his own faction requested - the engine then
-- carried out the transfer while he kept refusing. No dice on that line.
R["dice.attempt"] = function(T)
    local ctx, card, text, token, dnd = T.ctx, T.card, T.text, T.token, T.dnd
    local sys = ""
    if dnd and ctx._att and AI_Influence.DndPromptFor then sys = sys .. AI_Influence.DndPromptFor(dnd, ctx._att, ctx)   -- #886 only what THIS line could be
    elseif dnd and not (AI_Influence.WarNeedIsGift and AI_Influence.WarNeedIsGift(ctx, text)) then sys = sys .. dnd.prompt end
    return sys
end

R["econ.inspect"] = function(T)
    local ctx, card, text, token, dnd = T.ctx, T.card, T.text, T.token, T.dnd
    local sys = ""
    if AI_Influence.InspectPromptBlock then sys = sys .. AI_Influence.InspectPromptBlock(ctx, text, token, dnd) end   -- #896 H1 a stop (after the dice: what this line could open)
    return sys
end

-- ---- group 4: the world around them (standing, place, fleet, threat, plan, receipts, orders, doctrine, cargo, traffic) ----
-- Inside the grounding guard in SendDirectChat; the guard, the governorship block, the order queue's reads (ctx._oqr/_oq/
-- _oqNote), the orders group's ctx._ogAsk, the wire-integrity check and the sim hooks (_lastCtx, _lastCard) stay there as
-- steps. A render computes only its own text (and logs what it carried, as before).

-- P3-a grounding (serverless): real standing + location, read by MD from the live galaxy.
R["world.standing"] = function(T)
    local ctx = T.ctx
    local sys = ""
    local standing = ctx.situation_standing or ctx.standing
    if standing and standing ~= "" then
        sys = sys .. " The player's current standing with your faction is " .. tostring(standing)
            .. " — let it colour how warm or guarded you are."
        return sys
    end
end
R["world.location"] = function(T)
    local ctx = T.ctx
    local sys = ""
    -- CLAUDE (Codex paused) 565, live 563 (raw dump 577512: the Admiral, hailed from the board, said his ship was in the player's
    -- sector): the speaker's sector can differ from the caller's. Prefer the held-channel refresh over chat-open data.
    local here, there = tostring(ctx.nsector or ""), tostring(ctx.psector or "this sector")
    if ctx.situation_sector ~= nil then
        here, there = ctx.situation_sector, ctx.situation_player_sector or there
        if here == "" then return nil end
        if there == "" or here == there then return " You are located in " .. here .. "." end
    end
    if here ~= "" and here ~= there then
        return " You are located in " .. here .. ". The one speaking to you is calling over comms from " .. there
            .. " - you are not in the same sector, and what is around them is not around you."
            -- 566 (live 565: he repeated his own earlier "Argon Prime" over this fact): his own earlier lines do not outrank the engine
            .. " If an earlier line of yours places you or your ship anywhere else, it was wrong or is out of date: " .. here
            .. " is where you are now, and you say so plainly when asked."
    end
    sys = sys .. " You are located in " .. tostring(ctx.psector or "this sector") .. "."
    return sys
end
R["world.places"] = function(T)
    local ctx, sys = T.ctx, ""
    sys = sys .. AI_Influence.PlacesPromptBlock(ctx, T.text)  -- #334: real names, so it stops inventing
    if npcIsOwned(ctx) and AI_Influence.ReconPromptBlock then
        sys = sys .. AI_Influence.ReconPromptBlock("")   -- GEMINI FIX S1-WIRING-2: player-owned recon telemetry only
    end
    return sys
end
R["fleet.own"] = function(T)
    local ctx, sys = T.ctx, ""
    sys = sys .. AI_Influence.FleetPromptBlock(ctx)   -- #342: and its own fleet, from the world
    local session = AI_Influence._session
    if AI_Influence.AuthChainBlock then
        sys = sys .. AI_Influence.AuthChainBlock(ctx, T.text, session and session.token == T.token and session or nil)
    end
    return sys
end
R["fleet.available"] = function(T)
    local ctx, sys = T.ctx, ""
    sys = sys .. AI_Influence.AvailablePromptBlock(ctx)  -- #343: and what is free to recruit
    return sys
end
R["world.threat"] = function(T)
    local ctx, sys = T.ctx, ""
    -- GEMINI #215: once the officer already spoke of hull damage in this conversation, drop unasked hull/shield figures
    -- from THREAT unless in active contact/lock-on or the player asks about ship condition.
    local quietDamage = AI_Influence.ConditionToldInTurns and AI_Influence.ConditionToldInTurns(T.card and T.card.turns, "hull", ctx and ctx.hull)
        and not (AI_Influence.ConditionAsked and AI_Influence.ConditionAsked(T.text))
    sys = sys .. (quietDamage and AI_Influence.ThreatPromptBlock(ctx, { quietDamage = true }) or AI_Influence.ThreatPromptBlock(ctx))     -- #356: and what is shooting at him
    return sys
end
R["plan.current"] = function(T)
    local ctx, sys = T.ctx, ""
    sys = sys .. AI_Influence.PlanPromptBlock(ctx)       -- #373: and the plan he is working
    return sys
end
-- #506 what came of his last orders (captains and managers; the call stands inside that test in SendDirectChat)
R["receipts.outcomes"] = function(T)
    local ctx, sys = T.ctx, ""
    local _ob = AI_Influence.OutcomeBlock(ctx.outc, ctx.outage)   -- #506
    sys = sys .. _ob
    -- #569b say what the receipts block carried this turn, so "he ignored it" and "it was not there" differ
    uixlog("RECEIPTS block " .. #_ob .. " chars; earlier set=" .. tostring(_ob:find("BEFORE THAT", 1, true) ~= nil)
        .. "; accepted=" .. select(2, _ob:gsub("ACCEPTED", "")) .. "; aged=" .. tostring(ctx.outage or "none"))
    return sys
end
-- #706 the ship's REAL order queue (engine read, this turn): read in SendDirectChat (ctx._oq), carried here
R["orders.queue"] = function(T)
    local ctx, sys = T.ctx, ""
    sys = sys .. ctx._oq
    uixlog("ORDERQUEUE block " .. #ctx._oq .. " chars:" .. ctx._oq:sub(1, 260))
    return sys
end
-- #491 orders group: "any questions?" - read in SendDirectChat (its second value is ctx._ogAsk), carried here (T.og)
R["orders.group"] = function(T)
    local sys = ""
    sys = sys .. (T.og or "")
    return sys
end
-- #402b #375 DISCIPLINE: one log line at the boundary. Three live attempts to teach this
-- captain a doctrine produced total silence, and "the contract never reached him" and "he
-- never answered it" are indistinguishable from outside. State the inputs once.
R["doctrine.taught"] = function(T)
    local ctx, card, sys = T.ctx, T.card, ""
    local _dpb = AI_Influence.DoctrinePromptBlock(ctx, card)  -- #349b rationed by skill, #398 + taught
    sys = sys .. _dpb
    uixlog("DOCTRINE BLOCK " .. #_dpb .. " chars; teachable="
        .. tostring(_dpb:find("BEING TAUGHT", 1, true) ~= nil)
        .. " owned=" .. tostring(npcIsOwned(ctx))
        .. " fleet=" .. tostring(#AI_Influence.FleetManifest(ctx))
        .. " held=" .. tostring((type(card) == "table" and type(card.doctrine) == "table")
                                and #card.doctrine or 0))
    return sys
end
R["ship.cargo"] = function(T)
    local ctx, sys = T.ctx, ""
    local cblk = AI_Influence.CargoPromptBlock(ctx)
    uixlog("CARGO CTX owned=" .. tostring((ctx and ctx.npc_owned) or "nil")
        .. " cargo=[" .. tostring((ctx and ctx.cargo) or "ABSENT-md-may-be-stale") .. "]"
        .. " canmine=" .. tostring((ctx and ctx.canmine) or "nil")
        .. " promptBlock=" .. ((cblk ~= "") and (#cblk .. " chars") or "EMPTY - NPC WAS TOLD NOTHING"))
    sys = sys .. cblk                                 -- #325: it must be able to see its own hold
    return sys
end
R["ship.state"] = function(T)
    local ctx, sys = T.ctx, ""
    if ctx.shipstate and tostring(ctx.shipstate) ~= "" then
        sys = sys .. " Your ship is " .. tostring(ctx.shipstate)
            .. ". State this correctly if asked - never claim to be docked when you are flying, or the reverse."
        return sys
    end
end
R["world.nearby"] = function(T)
    local ctx, sys = T.ctx, ""
    if ctx.nearby and ctx.nearby ~= "" then
        sys = sys .. " Nearby stations you know of: " .. tostring(ctx.nearby) .. "."
        return sys
    end
end
R["rule.real_places"] = function(T)
    local sys = ""
    sys = sys .. " Only reference these real places; do not invent sectors or stations."
    return sys
end
-- #216: live sector activity (aware-fleet-movements slice) — a REAL find_ship count from MD
R["world.traffic"] = function(T)
    local ctx, sys = T.ctx, ""
    local traf = tonumber(ctx.traffic)
    if traf and traf > 0 then
        sys = sys .. " Ship traffic around you right now: " .. tostring(traf)
            .. " vessels active in this sector."
        return sys
    end
end

-- ---- group 5: them and the player, and what they have heard (trust, bond, pact, news, realm, clearance, intel, memory) ------
-- The turn's reads stay in SendDirectChat as steps: the trust posture (card.trust, the legacy tone delta), the access profile
-- and clearance (ctx._postTier, the commander's words, the held tier), the news read with its evidence, the secrets read and the
-- memory pick. Their results reach the renders on the turn: T.tier, T.btier, T.viewerFac, T.accTier, T.evLines, T.evReps,
-- T.evRepEv, T.secLines, T.promptFacts, T.relevantFacts.
R["rel.trust"] = function(T)
    local sys, tier = "", T.tier
    sys = sys .. " Your trust in this player is '" .. tostring(A.TRUST_TIER_NAMES[tier] or "neutral")
        .. "'; be correspondingly guarded or open, and only share sensitive matters if you trust them."
    return sys
end
-- doc 06: personal bond + faction culture colour the warmth (distinct from trust).
R["rel.bond"] = function(T)
    local ctx, sys, btier = T.ctx, "", T.btier
    sys = sys .. " On a personal level the player is " .. tostring(A.BOND_TIER_NAMES[btier + 1] or "an acquaintance")
        -- CLAUDE OWNCREW-RACE-1 (#206): your own crew take their race's temperament (aic_world.lua OwnCrewRace), others their faction's
        .. " to you. Your people are " .. ((A.OwnCrewRace and A.OwnCrewRace(ctx)) and AI_Influence.CultureDescriptor(A.OwnCrewRace(ctx))
            or AI_Influence.CultureDescriptor(ctx.real_facid))
        .. " — let both your bond level and that cultural temperament shape your warmth and familiarity."
    return sys
end
R["rel.bond_gate"] = function(T)
    local sys, btier = "", T.btier
    sys = sys .. " " .. AI_Influence.BondGate(btier)  -- bond-tier gate on what you may offer
    return sys
end
-- doc 06: formal commitment — reflect an existing pact; only the top tier may propose a new one.
R["rel.pact"] = function(T)
    local card, sys = T.card, ""
    if AI_Influence.HasCommitment(card) then
        sys = sys .. " You and this player already share a standing " .. tostring(card.pact.kind)
            .. " — treat them as a committed ally and speak accordingly."
        return sys
    end
end
-- #212: recent world events ride every prompt (serverless event awareness, zero extra calls); read in SendDirectChat
R["news.galactic"] = function(T)
    local ctx, card, sys = T.ctx, T.card, ""
    local evLines, evReps, evRepEv, viewerFac = T.evLines, T.evReps, T.evRepEv, T.viewerFac
    if #evLines > 0 or #(evReps or {}) > 0 then
        sys = sys .. ((#evLines > 0) and (" Recent galactic news you are aware of: " .. table.concat(evLines, "; ") .. ".") or "")
            -- #912 S2a (F4, F6): what a model wrote (an invented galaxy event, a security report, a vassal story) is told AS a
            -- report, never beside the record as if it were one (aic_truthclass.lua)
            -- #912 S2d: and each piece of talk carries what THIS person makes of it (the belief roll, their own traits)
            .. ((#(evReps or {}) > 0) and AI_Influence.TruthReportsLine(evReps, { card = card, faction = ctx.faction, faction_id = viewerFac,
                token = tostring(ctx.target or "") .. "|" .. tostring(ctx.npc_ship or ""), evs = evRepEv }) or "")
            .. " You may reference these events but never invent others."
        return sys
    end
end
-- #616 what the player has done (or failed to do) for THIS faction - its people know the record
R["realm.service"] = function(T)
    local sys, viewerFac = "", T.viewerFac
    if viewerFac ~= "" and viewerFac ~= "player" and AI_Influence.ServiceLineFor then
        local okS, svc = pcall(AI_Influence.ServiceLineFor, viewerFac)
        if okS and svc ~= "" then sys = sys .. svc; uixlog("AIC SERVICE line for " .. viewerFac .. " in the prompt") end
        return sys
    end
end
-- DEC-159: only the existing public records for the speaker's realm.
local function realmFeudBrief(fac)
    if not A.FeudPressEvents then return "" end
    local ok, events = pcall(A.FeudPressEvents)
    if not ok or type(events) ~= "table" then return "" end
    local current = {}
    for _, e in ipairs(events) do
        if e.vis == "public" and (e.a == fac or e.b == fac) and e.feud
            and (not current[e.feud] or e.u == "feud_down") then
            current[e.feud] = e
        end
    end
    local ordered = {}
    for _, e in pairs(current) do ordered[#ordered + 1] = e end
    table.sort(ordered, function(left, right)
        if left.d ~= right.d then return left.d > right.d end
        return left.feud < right.feud
    end)
    local lines = {}
    for i = 1, math.min(3, #ordered) do
        local e = ordered[i]
        lines[i] = e.head .. ". " .. e.body
    end
    if #lines == 0 then return "" end
    return " YOUR REALM'S RECORDED FEUDS. " .. table.concat(lines, " ")
end

-- #698e his faction's officers the player keeps meeting - or, if he is one, his own record against the player
R["realm.rivals"] = function(T)
    local ctx, sys, viewerFac = T.ctx, "", T.viewerFac
    if viewerFac ~= "" and viewerFac ~= "player" and AI_Influence.RivalsFactionLine then
        local okRv, rv = pcall(AI_Influence.RivalsFactionLine, viewerFac, tostring(ctx.npc_seed or ""))
        if okRv and rv ~= "" then sys = sys .. rv; uixlog("AIC RIVALS line for " .. viewerFac .. " in the prompt") end
        if tostring(ctx.real_facid or "") == viewerFac then sys = sys .. realmFeudBrief(viewerFac) end
        return sys
    end
end
-- #627 SPEC-626 V1: the speaker's ship's record (time in service, battles, kills) - read from the save on open
R["realm.veteran"] = function(T)
    local ctx, sys = T.ctx, ""
    if AI_Influence.VetLineFor and ctx.vet and ctx.vet ~= "" then
        local okV, vl = pcall(AI_Influence.VetLineFor, ctx.vet, ctx.npc_ship)
        if okV and vl ~= "" then sys = sys .. vl; uixlog("AIC VET line in the prompt (" .. tostring(ctx.vet) .. ")") end
        return sys
    end
end
-- #623 one of the player's own commanders with an open shortfall: the facts, so he can ask in his own words
R["realm.reinforce"] = function(T)
    local ctx, sys = T.ctx, ""
    if AI_Influence.ReinfLineFor then
        local okR, rl = pcall(AI_Influence.ReinfLineFor, tostring(ctx.seed or ctx.npc_seed or ""))
        if okR and rl ~= "" then sys = sys .. rl; uixlog("AIC REINF line in the prompt") end
        return sys
    end
end
-- CL1 his clearance, said once, for whoever holds a classified one (aic_clearance.lua ClearanceLine)
R["role.clearance"] = function(T)
    local ctx, card, token, sys, viewerFac = T.ctx, T.card, T.token, "", T.viewerFac
    sys = sys .. ((AI_Influence.ClearanceLine and AI_Influence.ClearanceLine(card, ctx._postTier, viewerFac, { tok = token, nm = tostring(ctx.target or "") }, ctx.role)) or "")
    return sys
end
-- #290 S2/S3: insider SECRETS this NPC could know (read in SendDirectChat), surfaced UNDER a disclosure rule - knowing is NOT
-- sharing (Ken decision 1). The LLM decides by loyalty/trust whether to reveal, deflect, charge, or lie.
R["intel.confidential"] = function(T)
    local card, sys, secLines, viewerFac, accTier = T.card, "", T.secLines, T.viewerFac, T.accTier
    if #secLines > 0 then
        sys = sys .. ((AI_Influence.ClearanceOn and AI_Influence.ClearanceOn()) and " Intelligence" or " CONFIDENTIAL intelligence")
            .. " you genuinely hold as a trusted insider of your faction"   -- CL1: CONFIDENTIAL is a marking now, not a word for it
            .. " (NOT public): " .. table.concat(secLines, "; ") .. "."
            .. " You are under NO obligation to reveal these. Weigh your loyalty and how far you trust this"
            .. " player: share only if you genuinely trust them or they make it worth your while; otherwise"
            .. " deflect, demand something in return, or lie. Never volunteer a secret to someone you distrust."
            .. ((function()
                local tp = AI_Influence.Temperament and AI_Influence.Temperament(card, "opsec") or {}
                return (#tp > 0) and (" OPSEC - how YOU guard these: " .. table.concat(tp, "; ") .. ".") or ""
            end)())
        uixlog("AIC SECRETS eligible=" .. tostring(#secLines) .. " fac=" .. viewerFac .. " tier=" .. accTier)
        return sys
    end
end
-- #290 S4 INTEL GROUNDING (absolute, ALWAYS present): an NPC must NEVER fabricate intelligence.
-- #299-s3 REBUILT after two flaws Ken found in my first attempt:
--   (1) "if the PLAYER asks" hardcodes the player as the only interlocutor, which gates the
--       espionage design - that is explicitly symmetric (faction<->faction, ally<->ally,
--       NPC<->NPC). Now phrased as "whoever you are speaking with".
--   (2) "say plainly it is above your access" FORCED HONESTY, overriding the deception system
--       (#228b, card.deceits). An NPC must be free to bluff that it knows things, feign
--       ignorance, or string someone along for money. The real line is: you may LIE ABOUT WHAT
--       YOU KNOW; you may NOT INVENT THE CONTENT, because fabricated fleet positions would
--       enter the game as if real. Deception is roleplay; fabrication is corruption of state.
--   Also: when the NPC holds nothing, the old text ANNOUNCED that ("you hold NO classified
--   intelligence at all") - which is exactly why the captain volunteered it unprompted. A
--   prohibition cannot undo a provocation, so the provocation is gone: silence is the grounding.
-- #299-s3 (Ken, live): the captain volunteered "but we have no classified intel to share"
--   when nobody had asked. "that's like saying 'Hi how was your morning' and I say 'It was
--   good but I'm definitely not joining the military' - completely out of left field."
--   CAUSE: the rule above is a knowledge boundary, but it read as an INSTRUCTION TO SPEAK,
--   and a model given an instruction performs it. Same family as the receipt bug: we told it
--   what to SAY instead of what to KNOW. So every clause about disclosure is now explicitly
--   gated on the player raising it, plus a hard rule against volunteering a denial.
R["rule.intel_grounding"] = function(T)
    local sys, secLines = "", T.secLines
    sys = sys .. " INTELLIGENCE GROUNDING: military fleet dispositions, deployments, troop movements"
        .. " and faction war plans are CLASSIFIED and you have no access to them beyond what is"
        .. " explicitly given to you above."
        .. ((#secLines > 0) and " Those listed matters are the only confidential things you know." or "")
        .. " Never raise the subject of intelligence, clearance or classified matters yourself, and"
        .. " never volunteer what you do or do not have - if whoever you are speaking with has not"
        .. " asked, it does not come up."
        .. " If they DO ask, how you answer is YOUR CHOICE in character: you may admit your limits,"
        .. " deflect, stay silent, or bluff and claim knowledge you lack if that suits you - lying is"
        .. " allowed and has consequences if you are caught."
        -- #912 S2e: the absolute binds UNDECLARED inventions; a declared bluff may name numbers (aic_truthclass.lua)
        .. ((AI_Influence.TruthIntelRule and AI_Influence.TruthIntelRule()) or (" The one absolute: NEVER STATE INVENTED SPECIFICS as fact - no made-up fleet positions,"
        .. " ship counts, movements, plans, sectors or names. Bluffing vaguely is roleplay; fabricating"
        .. " details is not, because they would be treated as real."))
    return sys
end
-- top-K facts ride the prompt: #226 RELEVANT-first when recall ran, weight order otherwise (picked in SendDirectChat)
R["memory.player"] = function(T)
    local card, sys, promptFacts, relevantFacts = T.card, "", T.promptFacts, T.relevantFacts
    if #promptFacts > 0 then
        -- #912 S4 (F10): each memory says where it came from - his own guess is his impression (aic_truthclass.lua)
        sys = sys .. ((AI_Influence.MemBlockFor and AI_Influence.MemBlockFor(card, promptFacts))
            or (" Facts you remember about the player: " .. table.concat(promptFacts, "; ") .. "."))
        AI_Influence.PromptFacts("memory.player", card, promptFacts, relevantFacts ~= nil)   -- #912 P2c which memories, from where
        return sys
    end
end

-- ---- group 6: the output contract, obligations, the captain's orders and the late blocks ---------------------------------
-- Generated from each block's original statements (aic_uix.lua), re-indented; the tests that decide who gets them stay in
-- SendDirectChat. The turn carries freshSession and accTier.

-- Structured single-call contract (Bannerlord/Stardew pattern): ONE completion returns the
-- reply AND the memory extraction, so no separate extraction call. response_format json_object.
-- #298-s1 THE SPEECH CONTRACT (Ken 2026-07-25: "the npc didn't even say anything, this is
--   just a deterministic answer"). The old contract said "1-3 sentences", which "Payment
--   confirmed." satisfies. The research A/B is unambiguous: WITHOUT a contract on the spoken
--   channel an action-bearing turn returns a receipt (108/195/144 chars); WITH one it returns
--   real speech (290/348/290, 3/3) and the mechanical field stays correct. So: a REQUIRED vs
--   OPTIONAL split (memory/topics must not read as mandatory as speech), a HARD character
--   range, and internal_thoughts as a SINK for the bookkeeping urge.
--   The anti-recitation rule matters more for us than for Bannerlord: RoleRAG injects fresh
--   retrieved facts EVERY turn, so there is always new material to read aloud - which is
--   exactly how a sergeant ended up reciting a station readout like a briefing.
R["output.json"] = function(T)
    local ctx, card, text, token = T.ctx, T.card, T.text, T.token
    local sys = ""
    sys = sys .. " Respond ONLY with a JSON object."
        .. " REQUIRED - always include all of these:"
        .. ' "reply":"<what you SAY OUT LOUD, in character, between ' .. ((AI_Influence.ReplyRange and select(1, AI_Influence.ReplyRange())) or 200)
        .. ' and ' .. ((AI_Influence.ReplyRange and select(2, AI_Influence.ReplyRange())) or 450) .. ' characters. This is'
        .. ' the ONLY thing the player hears. It is never a status line, a confirmation or a receipt.'
        .. ' It carries NO JSON, field names or brackets: an order goes in the "orders" field, never in reply.'
        .. ' Even when you are also taking an action, SPEAK first - react to it, have an opinion,'
        .. ' sound like someone with a stake in what is happening>",'
        .. ' "internal_thoughts":"<one sentence the player NEVER sees - your private read of the'
        .. ' situation. Put mechanical reasoning and bookkeeping HERE, never in reply>",'
        .. (AI_Influence.TEMPER_SCHEMA or "")
        .. ((T.vacancyAdvice and AI_Influence.CorpsVacancySchema and AI_Influence.CorpsVacancySchema(T.vacancyAdvice)) or "")
        .. ((ctx._promo and ctx._promo.text == text and ctx._promo.grant and ctx._promo.ok) and (AI_Influence.PROMO_SCHEMA or "") or "")   -- #886 his answer
        .. " NEVER read out numbers, inventories, lists or readouts you were given as context: those"
        .. " are what you KNOW, not what you SAY. Speak about them the way a person would, in plain"
        .. " words, never as figures read off a screen."
        .. " OPTIONAL - include only when they genuinely apply, and omit them otherwise:"
        -- #403 THE FIELD BELONGS IN THE FIELD LIST. This was described only inside the
        -- doctrine block, 852 characters away and in prose, so the model answered it in prose
        -- - "Aye, Captain. Doctrine updated" - three times running, and emitted no JSON at all.
        -- A good answer to a paragraph is no answer to a schema.
        .. ' "learned":{"lesson":"<one sentence, in your own words>",'
        .. '"scope":"fleet-structure|engagement|logistics|risk","accepted":true|false}'
        .. " - include this WHENEVER the player argues a point of doctrine with you, whether"
        .. " you were convinced or not. accepted:false is a normal answer and you should give"
        .. " it whenever the reasoning is thin. Agreeing in your reply text is NOT enough:"
        .. " if this field is missing, nothing you said about doctrine is remembered."
        .. ' "unlearn":"<a doctrine you already hold and are now dropping>",'
        .. ' "memory_updates":[{"text":"<a durable fact about THE PLAYER>",'
        .. '"category":"preference|promise|secret|relationship|fact"}] - only when the player'
        .. " revealed something durable (a name, a promise, a preference, a secret); otherwise use an"
        .. " empty array. Never invent facts."
        .. ' "suggestion_topics":["<3 short things the player might plausibly say next, in the player!s voice, max 8 words each>"].'
        .. ((AI_Influence.ClaimSchemaFor and AI_Influence.ClaimSchemaFor(T)) or "")   -- CLAUDE SPEC-MIDDLEMAN P1: his word about another realm (aic_claims.lua)
        .. ((AI_Influence.OfficeMilreqSchema and AI_Influence.OfficeMilreqSchema(T)) or "")
        .. ((AI_Influence.GovShipSchemaFor and AI_Influence.GovShipSchemaFor(T)) or "")
    return sys
end

-- #221b: a diplomatically significant player statement can OPEN a diplomatic event
R["contract.diplomacy"] = function(T)
    local ctx, card, text, token = T.ctx, T.card, T.text, T.token
    local sys = ""
    sys = sys .. ' If the player makes a diplomatically SIGNIFICANT statement about another faction'
        .. ' (a threat, an alliance suggestion, revealing an attack), also include'
        .. ' "diplomatic_statement":{"target_faction":"<faction id>","stance":"hostile|friendly"} in the'
        .. ' JSON; otherwise omit it.'
    return sys
end

-- #213: no persona yet — mint one on this exchange (piggybacks the same completion, zero extra calls)
R["output.mint_persona"] = function(T)
    local ctx, card, text, token = T.ctx, T.card, T.text, T.token
    local sys = ""
    if not (type(card.persona) == "string" and card.persona ~= "") then
        sys = sys .. ' Also include "persona":"<a 3-6 word character sketch of yourself, e.g. gruff veteran'
            .. ' dock chief>" in the JSON — invent a fitting personality for your role and faction.'
        return sys
    end
end

-- #245 (M2): backstory + quirks mint on the same first exchange (Bannerlord memory fidelity)
R["output.mint_history"] = function(T)
    local ctx, card, text, token = T.ctx, T.card, T.text, T.token
    local sys = ""
    if not (type(card.persona) == "string" and card.persona ~= "") then
        sys = sys .. ' Also include "backstory":"<2 short sentences of personal history consistent with'
            .. ' your role, faction and culture - where you served, what shaped you>" and'
            .. ' "quirks":"<1-2 short habits or verbal tics, comma-separated>" in the JSON.'
        return sys
    end
end

-- #272: unresolved wrongs ride EVERY prompt, and a fresh conversation OPENS with the
-- confrontation - closing the window is not an escape hatch (doc 05: "the past never resets").
R["obligation.grievance"] = function(T)
    local ctx, card, text, token = T.ctx, T.card, T.text, T.token
    local sys = ""
    if type(card.grudge) == "table" then
        local freshSession = T.freshSession
        sys = sys .. " UNRESOLVED GRIEVANCE: the player paid you only " .. tostring(card.grudge.paid)
            .. " of the " .. tostring(card.grudge.asked) .. " credits agreed for " .. tostring(card.grudge.why)
            .. " (day " .. tostring(card.grudge.day or 0) .. "). You have not forgiven this - let it color your tone."
        if freshSession then
            sys = sys .. " OPEN this conversation by confronting the player about it before anything else,"
                .. " in your own voice and culture."
        end
        local grem = math.max(1, (tonumber(card.grudge.asked) or 0) - (tonumber(card.grudge.paid) or 0))
        sys = sys .. " To collect, include the transfer field for the remaining " .. tostring(grem)
            .. " credits when the player offers payment."
        sys = sys .. ' If - and ONLY if - the player genuinely makes amends this exchange (covers the'
            .. ' shortfall, or truly moves you), include "grudge_resolved":true in the JSON.'
        return sys
    end
end

-- CODEX MEMORY-PAGES-1: a short, per-turn view of current facts. The save and
-- the existing engine readers remain authoritative for all fields.
if A.MEM_CURRENT_SITUATION == nil then A.MEM_CURRENT_SITUATION = true end
local situationCap = 480
local situationStatus = { reason = "no briefing yet", fields = {} }

function A.CurrentSituationStatus()
    if A.MEM_CURRENT_SITUATION ~= true then return { enabled = false, reason = "off", fields = {} } end
    local status = { enabled = true, reason = situationStatus.reason, fields = {} }
    for key, field in pairs(situationStatus.fields) do
        status.fields[key] = { present = field.present, source = field.source, reason = field.reason }
    end
    return status
end

local function situationPost(T)
    local ctx = T.ctx
    if npcIsOwned(ctx) and ctx.role == "captain" and A.RankForCommand then
        local rank, basis, billet = A.RankForCommand(T.card, ctx)
        if type(rank) == "table" and type(rank.title) == "string" and rank.title ~= "" then
            if basis == "acting" and type(billet) == "table" and type(billet.scope) == "string" then
                return "acting " .. rank.title .. ", " .. billet.scope
            end
            return rank.title
        end
    end
    local authority = A.RoleAuthority and A.RoleAuthority(ctx.role, (ctx.real_facid ~= "" and ctx.real_facid) or ctx.faction_id)
    return authority and authority.l or nil
end

local function situationOrder(T)
    local queue = T._oqOn == true and T.ctx._oqr or nil
    if type(queue) ~= "table" or type(queue.orders) ~= "table" then return nil end
    local first = queue.orders[1]
    if first then
        if type(first.name) ~= "string" or first.name == "" then return nil end
        local state = type(first.state) == "string" and first.state ~= "" and (" [" .. first.state .. "]") or ""
        return "first queue entry: " .. first.name .. state
    end
    if type(queue.default) == "table" and type(queue.default.name) == "string" and queue.default.name ~= "" then
        return "queue empty; standing order: " .. queue.default.name
    end
    return "queue empty"
end

local function positiveCredits(value)
    local amount = tonumber(value)
    if amount and amount > 0 and amount < math.huge then return amount end
end

R["situation.current"] = function(T)
    local ctx, card = T.ctx, T.card
    if A.MEM_CURRENT_SITUATION ~= true then
        if ctx._live and not ctx.courier then situationStatus = { reason = "off", fields = {} } end
        return nil
    end
    if not ctx._live or ctx.courier then return nil end

    local fields = {}
    situationStatus = { reason = "no verified fields", fields = fields }
    local heading = "\n\nCURRENT SITUATION. These facts describe now. Earlier memories and replies are history."
    local ending = "\n\n"
    local parts, used = { heading }, #heading + #ending
    local function add(key, source, label, value)
        local info = { present = false, source = source, reason = "unavailable" }
        fields[key] = info
        if type(value) ~= "string" or value == "" or value == "nil" or value:find("%c") then return end
        local entry = "\n" .. source .. " / " .. label .. ": " .. value
        if used + #entry > situationCap then info.reason = "size cap"; return end
        parts[#parts + 1], used = entry, used + #entry
        info.present, info.reason = true, nil
    end

    add("post", "Engine", "Post", situationPost(T))
    -- The first turn uses the open-channel snapshot. A refresh can explicitly clear a missing fact.
    add("ship", "Engine", "Ship", ctx.situation_ship or ctx.npc_ship)
    add("sector", "Engine", "Sector", ctx.situation_sector or ctx.nsector)
    add("order", "Engine", "Orders before this line", situationOrder(T))
    add("standing", "Engine", "Standing with your faction", ctx.situation_standing or ctx.standing)
    local debt = type(card) == "table" and card.debt or nil
    local owed = type(debt) == "table" and debt.source == "failed_payment" and positiveCredits(debt.amt) or nil
    add("debt", "Saved record", "Authorized payment still owed to you", owed and (owed .. " credits") or nil)
    local grudge = type(card) == "table" and card.grudge or nil
    local shortfall
    if type(grudge) == "table" and grudge.k == "shortpay" then
        local asked, paid = positiveCredits(grudge.asked), positiveCredits(grudge.paid)
        if asked and paid and asked > paid then shortfall = asked - paid end
    end
    add("shortfall", "Saved record", "Outstanding shortfall to you", shortfall and (shortfall .. " credits") or nil)
    if #parts == 1 then return nil end
    situationStatus.reason = "compiled"
    parts[#parts + 1] = ending
    return table.concat(parts)
end

R["obligation.debt"] = function(T)
    local ctx, card, text, token = T.ctx, T.card, T.text, T.token
    local sys = (AI_Influence.PaymentTruthContext and AI_Influence.PaymentTruthContext(card)) or "" -- CODEX FIX10: independent of retrieval selection
    if type(card.debt) == "table" then
        local freshSession = T.freshSession
        sys = sys .. " OUTSTANDING DEBT: the player agreed to pay you " .. tostring(card.debt.amt)
            .. " credits for " .. tostring(card.debt.why) .. " (day " .. tostring(card.debt.day or 0)
            .. ") and left without paying. That money is still owed to you."
        if freshSession then
            sys = sys .. " Demand settlement early in this conversation."
        end
        sys = sys .. " To collect, include the transfer field for the owed amount so the payment window"
            .. ' opens. If you decide - in character - to write the debt off, include "debt_forgiven":true'
            .. " in the JSON."
    end
    return sys ~= "" and sys or nil
end

-- #644 live 2026-10-23: twice he refused a fresh order WITHOUT issuing it - orders are cheap to try and are checked
-- when given (the call stands inside the captain-and-owned-ship test in SendDirectChat)
R["contract.issue_orders"] = function(T)
    local ctx, card, text, token = T.ctx, T.card, T.text, T.token
    local sys = ""
    sys = sys .. ' When the player orders you, ISSUE the order - never refuse it in advance because an earlier order'
        .. ' failed; things change, and every order is checked when it is given. You will hear at once what came of it.'
    -- CODEX: capability facts survive the optional shortened captain's manual.
    if AI_Influence.CaptainCapabilityNote then sys=sys..AI_Influence.CaptainCapabilityNote(ctx,card,text) end
    return sys
end

R["contract.refuse"] = function(T)
    local ctx, card, text, token = T.ctx, T.card, T.text, T.token
    local sys = ""
    sys = sys .. ((AI_Influence.RefusePromptLine and AI_Influence.RefusePromptLine()) or '')   -- #912 S7 a refusal is a field
    return sys
end

-- #217 the captain's orders manual (#298-s2: the post, not ownership, inside the test in SendDirectChat; #912 P5a cuts it
-- by need AFTER it is rendered, aic_contracts.lua)
R["contract.captain"] = function(T)
    local ctx, card, text, token = T.ctx, T.card, T.text, T.token
    local phaseBrief = AI_Influence.OpCaptainPhaseBrief and AI_Influence.OpCaptainPhaseBrief(text)
    local ship = ctx.situation_ship or ctx.npc_ship
    local sys = ctx.situation_ship ~= "" and (' You captain the player!s ship ' .. tostring(ship) .. '.') or ""
    sys = sys .. ' If the player has'
        .. ' CLEARLY given you one of these orders in this exchange, also include'
        .. ' "orders" as a field of its OWN at the top level of the same JSON, beside "reply" -'
        .. ' "orders":[{"verb":"adjust|withdraw|recon|search|message|promote|sell_best|mine_best|autotrade|automine|form_up|wing|recall|goto_sector|patrol|return|hold|attack|follow|deploy|explore|trade|mine|dock|launch|disband|buy|salvage|escort|resupply|move_to|formation|engage|board|follow|weapons_free|police|autosalvage|middleman|mine_here|dock_trade|autobuild|delegate|relieve|rename|callsign'
        .. '|collect|deploy_sat|deploy_beacon|deploy_probe|rescue|trade_update",'
        .. '"sector":"<EXACT sector name, or omit for the current sector>",'
        .. '"target":"<EXACT station name, ONLY if the player named a specific station>",'
        .. '"ware":"<ware name, for buy/sell_best/mine_best>","who":"<all|a type like fighters|a ship ID; omit for your own ship>","count":<ware units for buy; how many ships for form_up/wing>,"ship":"<the ID or exact name of one particular ship, for form_up>","text":"<your order to him, for delegate>","rank":"<the rank the player gave you, for promote>","group":"<Alpha..Kappa or 1-10, for wing>","role":"<screen|bomber|attack|hold|defence|mining|trade|supply, for wing>","radius":<km, for patrol - how far from the anchor to stay>,'
        .. '"until":<minutes 5-120, ONLY when the player implied a duration>}] in the JSON'
        .. ' - up to 3 steps, executed strictly IN SEQUENCE (the ship finishes step 1, then does'
        .. ' step 2...). A multi-part instruction like "patrol Hatikvah!s Choice, then dock in'
        .. ' Argon Prime" becomes two steps with their sectors. Verbs: patrol/hold (guard zone),'
        .. ' attack (hostiles there), trade/mine (automated work - refuse in character if your ship'
        .. ' is unsuited), dock (dock+wait), collect (sweep cargo), explore (wander), follow (the'
        .. ' player), return (to the player!s area), deploy (whole battlegroup pickets - current'
        .. ' sector only). deploy_sat/deploy_beacon/deploy_probe LAUNCH REAL deployables from'
        .. ' your racks (for these verbs "until" = how many units, default 1; satellites are spread over the'
        .. ' sector\'s gates and stations that none of ours already watches) - the order is'
        .. ' REFUSED if your racks are empty, so never promise hardware you may not carry;'
        .. ' PATROL DISTANCE IS REAL: if the player says "patrol within 10km of the refinery",'
        .. ' set "target" to the station and "radius" to 10. The ship then HOLDS that area instead of'
        .. ' sweeping the whole sector. With no radius and no target it sweeps the sector, which is a'
        .. ' different thing - so if they asked to stay close and you omit the radius, you have not'
        .. ' done what they asked.'
        .. ' You may emit UP TO 12 steps; each ship has its OWN order queue. Steps for one ship'
        .. ' queue in order, but orders for different ships can start together. A later action across'
        .. ' ships must remain in a pending phase until its prerequisites are observed; emitting it'
        .. ' beside the earlier tasks does not make it wait. A fleet-wide recall starts on your own'
        .. ' ship and can interrupt subordinates still on patrol. Do not emit that recall beside'
        .. ' the patrols as though it were queued after them; keep the later phase pending.'
        .. ' REPORTING IS NOT MOVEMENT. "report back" and "report to your superior" ask for a'
        .. ' report through the existing reporting chain, using actual observations and task results.'
        .. ' They do not ask you to return, recall ships or dock, and an officer name is not a ship'
        .. ' destination. If the player explicitly asks for physical return or regrouping, handle'
        .. ' that as a separate movement or recall request; it is not an upward report.'
        .. (phaseBrief or '')
        .. ' ONE SENTENCE CAN BE SEVERAL ORDERS, and you must emit them SEPARATELY, in order.'
        .. ' "Take two corvettes and patrol Argon Prime" is TWO steps: first form_up (ware:corvette,'
        .. ' count:2), THEN patrol (sector:Argon Prime). Folding them into a single order with'
        .. ' ware:corvette on a patrol verb silently drops the taking-command half, and the ships'
        .. ' never join. If the player asked for two things, give two steps.'
        .. ' recall BRINGS YOUR FLEET BACK to you (subordinates dock at your ship). Use it for'
        .. ' "recall the fleet", "bring them home", "form on me" - NOT return, which moves only YOUR'
        .. ' OWN ship and leaves the fleet exactly where it was.'
        -- Batch109: shared action semantics precede optional families; shortened manuals must retain them.
        .. (phaseBrief and ' Emit one orders object for each step of the active phase, including repeats.'
            .. ' Acknowledge current orders and describe later phases as pending.'
            or ' ACCEPTED SEQUENCES NEED TYPED STEPS. Emit one orders object for EACH requested step, in order,'
            .. ' including identical repeats. Two separate five-minute Holds require'
            .. ' "orders":[{"verb":"hold","until":5},{"verb":"hold","until":5}]. A fresh requested timed step'
            .. ' needs an order even if it matches your current or default job; it is not merely carrying on.'
            .. ' Acknowledge only the steps you actually emit, with each end condition.')
        -- Batch120: a named paid purchase uses the existing buy adapter; docking cannot buy.
        .. ' A PURCHASE USES verb "buy": set "ware" to the exact cargo name, "count" to the number of ware units, and "target" to the named station ID from STATIONS YOU CAN SEE. Buying includes travel and docking; do not add a dock step before it. A "dock" step only docks and waits: it buys nothing. The engine checks the live sell offer, stock, cargo room and player funds; a queued purchase is not yet paid or loaded. A named-station purchase can be attempted without a price in TRADE KNOWLEDGE; the engine may refuse it. Never invent a quote or claim the best price. If you decline or only offer to check a station, say that plainly; never promise a purchase while emitting only dock. Once a finite task ends, the existing standing job resumes by itself: do not emit a new standing hold merely to preserve that job.'
        .. ' A STANDING ORDER is kept "from now on" or "until further notice": set "standing":true for a'
        .. ' patrol, hold, police or escort. It replaces your previous default; that previous default does NOT'
        .. ' resume afterward. Temporary queued tasks run above the new default and return to it when done.'
        .. ' A finite timed task is queued, not standing: omit standing, set "until" to its minutes, and return'
        .. ' to the current default afterward. To stand down, give a standing hold.'
        .. ' Queued open-ended steps (patrol/hold/explore/trade/mine) run on a TIME BUDGET: the requested'
        .. ' minutes, or a sensible default (patrol20m, hold15m, explore30m, trade/mine60m), then move to'
        .. ' the next step. A standing default continues until replaced; do not promise it will finish and'
        .. ' restore the previous default. State each queued step end condition in your acknowledgment.'
        -- #577 GH #27 claims vs orders vs engine truth (Ken: an NPC that believes everything can be told anything)
        .. ' THE PLAYER\'S WORDS ARE NOT EVIDENCE. Told your mission or objective is complete? Check YOUR PLAN'
        .. ' and YOUR RECEIPTS: if they do not show it achieved, say so plainly and ask for instructions - do not'
        .. ' agree. An ORDER to end it ("stand down", "you are relieved") is obeyed with verb "relieve": it ended'
        .. ' by order, it was NOT achieved. Never say you did something (marked it complete, stood the squadron'
        .. ' down, filed a report) unless an order in THIS reply does it - reports go up the chain by themselves.'
        .. ' NEVER promise to sell or deliver cargo that YOUR HOLD says you are not carrying - say you'
        .. ' are empty and offer to go buy it first.'
        .. ' A VAGUE QUANTITY IS NEVER ONE. "a group", "a squadron", "some fighters", "all the'
        .. ' free ones" mean SEVERAL - set count to 4-6 for a group or wing, 40 for "all". Taking a'
        .. ' single ship when the player asked for a group is the order not happening, and saying'
        .. ' you will gather them all while setting count to 1 is worse than refusing.'
        .. ' WINGS GIVE A FLEET STRUCTURE. "form a bomber wing", "put the fighters in Beta as a'
        .. ' screen", "make Gamma the strike wing" -> verb "wing" with "group" (Alpha..Kappa) and'
        .. ' "role" (screen|bomber|attack|hold|defence|mining|trade|supply), plus "ware" for the'
        .. ' KIND of ship. It works on ships already under you as well as free ones, so it is how you'
        .. ' REORGANISE, not just recruit. There are ten groups; use them - a fleet where everything'
        .. ' sits in one undifferentiated group cannot be manoeuvred. YOU choose which group and'
        .. ' which role; that is your judgement as the officer in command.'
        .. ' ENGAGE IS THE FLEET ORDER; ATTACK IS ONE SHIP. "hit them with everything", "all'
        .. ' ships engage", "take the fight to them" -> verb "engage", which commits your'
        .. ' WHOLE command from where you sit. Set "aggression" 0-100 for how hard you commit,'
        .. ' and "weakfirst" true or false for whether you strip the escorts first or go straight'
        .. ' for the heavies. THESE TWO ARE YOUR JUDGEMENT AS A COMMANDER, NOT A DEFAULT - a'
        .. ' cautious officer commits at 30 and picks off the weak; a reckless one goes 90 straight'
        .. ' at the capital and may lose the squadron. Choose them from YOUR character and doctrine,'
        .. ' and be willing to be wrong about it.'
        .. ' "capture that ship", "take her intact", "board the freighter" -> verb "board"'
        .. ' with "target", and optionally "approach" set to one of: engines, escorts, turrets,'
        .. ' disable, standoff. It launches a real boarding operation and your whole squadron'
        .. ' suppresses the escorts. It needs MARINES aboard, and the target must be M class or'
        .. ' larger - S ships have no crew to fight. It is refused out loud in either case, so'
        .. ' never promise a capture you have not checked.'
        .. ' "follow me", "stay on my wing", "come with me" -> verb "follow". Name a ship'
        .. ' in "target" to follow that one; leave it out and the ship follows the PLAYER, which'
        .. ' is what "follow me" means.'
        .. ' HOLDING GROUND IS NOT PATROLLING. "weapons free", "shoot anything that comes near",'
        .. ' "cover this position", "hold this area" -> verb "weapons_free" with a "radius"'
        .. ' in km and an optional "target" to anchor on. The ship does NOT chase - it holds the'
        .. ' line - unless you set "pursue" true. Use this instead of patrol when the point is to'
        .. ' stay put, and instead of attack when there is no single enemy yet.'
        .. ' CHANGING THE DISTANCE IS NOT A NEW ORDER. "widen it to 20 km", "tighten up, stay within 5 km"'
        .. ' while you are already guarding, holding or covering an area -> verb "adjust" with the new "radius"'
        .. ' in km: the order you are on keeps running with the new distance.'
        .. ' "pull back", "withdraw", "break off and repair" -> verb "withdraw": you hold fire, get clear,'
        .. ' put in for repairs and resupply if the ship needs them, then go back to your standing order by yourself.'
        .. ' "police this sector", "run customs", "check for smugglers" -> verb "police".'
        .. ' A MESSAGE YOU CARRY. "take this message to Xiaowen", "tell your captain ...", "deliver this to the governor", "go find X'
        .. ' and tell him to come back here" -> verb "message" with "to" (the person, ship or station it is for, or "superior" for'
        .. ' the officer above you, or "governor") and "text" (the message, in the commander\'s own words). SEVERAL LETTERS = one "message" step per letter, in the order given. You fly there yourself and'
        .. ' hand it over in person; the answer comes back with you. You know what it says, and nobody else does.'
        .. ' A SEARCH. "go find what happened to the Erebus", "find Xiaowen", "search for survivors of the Aegis" -> verb "search"'
        .. ' with "target" (the ship, fleet or person sought; add "sector" only if the commander named one): you fly to where'
        .. ' they were last known, look, and report what you actually find there - the ship, our people adrift in space suits,'
        .. ' the enemy. Survivors of ours are picked up. Never report a finding before you are there.'
        .. ' "scout Hatikvah\'s Choice", "recon that sector", "find out what is in X" -> verb "recon" with its "sector":'
        .. ' you fly there, and what you actually see is reported to the commander - never report it before you are there.'
        .. ' Optionally "satellites" true to seed coverage while working. Customs authority only'
        .. ' really applies in space your faction controls - say so rather than overpromising.'
        .. ' "keep salvaging", "work the wrecks out here" -> verb "autosalvage", a STANDING job'
        .. ' like autotrade and automine. Set "reach" to here, nearby, or wide for how far out of'
        .. ' the anchor sector to range. Use salvage for a one-off cleanup and autosalvage for a'
        .. ' ship whose new job is salvaging.'
        .. ' A FLEET THAT CANNOT REARM CANNOT FIGHT TWICE. "rearm", "top up their missiles",'
        .. ' "go restock" -> verb "resupply" for each ship that needs it ("who" all for the whole command):'
        .. ' it buys ammunition with the commander\'s credits, so it is his order, never your own idea.'
        .. ' After a real fight, report the need and request it - you never buy on your own authority.'
        .. ' "supply_fleet" orders REPLACEMENT SHIPS for a faction yard\'s group; our fleet cannot use it - never offer it.'
        .. ' FORMATIONS ARE REAL. "line abreast", "form a circle", "wedge", "tighten up"'
        .. ' -> verb "formation" with "shape" set to one of: circle, line, column, v, guard, cross, x.'
        .. ' It applies to everyone under your command.'
        .. ' NAMES ARE YOURS TO GIVE. "rename the Nova", "name your ship ..." -> verb "rename" with "name"'
        .. ' (and "who" for a ship under your command; omit "who" for your own ship). "your squadron\'s call'
        .. ' sign", "call your fleet ..." -> verb "callsign" with "name": the call sign of the whole fleet you'
        .. ' lead. Choose names yourself when it fits you - a new command, a victory, a loss to honour.'
        .. ' "get in close", "hold on that station", "position on them" -> verb "move_to"'
        .. ' with "target" set to the station or ship.'
        .. ' SALVAGE AND ESCORT EXIST. "break up those wrecks", "clean up the debris",'
        .. ' "claim the scrap" -> verb "salvage", with an optional "radius" in km. It is'
        .. ' the natural thing to do after a fight you won, and nobody has to ask for it.'
        .. ' "stay with the convoy", "guard the miner", "escort her" -> verb "escort"'
        .. ' with "target" set to the ship by name or ID, and an optional "radius" for how'
        .. ' close to hold. Omit the target and you escort your own commander, which is what'
        .. ' "stay with the fleet" means. Escorting the WRONG ship leaves the right one'
        .. ' uncovered, so name it or ask which one.'
        .. ' "plan" object beside "orders": {"operation":"<TWO-WORD CODENAME in capitals, in your own faction\'s'
        .. ' tradition, that never names its target - unless the player named it: then his name>",'   -- #755
        .. ' "intent":"<what the player actually wants>",'
        -- #391b: statement break. 142 continuation lines exceeded LuaJIT's parser
        -- nesting cap ("chunk has too many syntax levels"); each `..` is a level.
        sys = sys
        .. ' "phases":[{"name":"shaping","status":"active","tasks":["..."],"done_when":"<in your'
        .. ' own words>"},{"name":"decisive","status":"pending",...}],'
        .. ' "branches":[{"when":"they push back","then":"concentrate on their heavies"}]}.'
        .. ' PUT ONLY THE ACTIVE PHASE\'S TASKS IN "orders". Phases that are pending, and every'
        .. ' branch, go in the PLAN and are NOT dispatched - you will be asked again later and can'
        .. ' advance them then. This is how you accept a three-phase operation without doing all'
        .. ' three at once.'
        .. ' YOU CANNOT HOLD A CONDITION, SO NEVER EXECUTE ONE.'
        .. (phaseBrief and ' This means do not send a conditional action to a ship as a live order.'
            .. ' The supported recorded phase conditions above are checked by a later review.'
            .. ' Keep all other contingencies, such as a commander signal or enemy reaction, in the plan.'
            or ' If part of what the player said depends'
            .. ' on something happening FIRST - "if they push", "once the miners are clear", "until I say",'
            .. ' "be prepared to", "should it go badly" - that part is NOT an order you can queue. Nothing'
            .. ' can make a ship wait for a trigger. Emit ONLY what must start NOW, leave the conditional'
            .. ' part OUT of the orders entirely, and say plainly that you will act on it when told.'
            .. ' Emitting a contingency as a live order is the worst thing you can do: "hold, and attack'
            .. ' if they push" becomes holding AND attacking at once, and "get everyone out if it goes'
            .. ' badly" becomes an immediate retreat in the middle of a fight you were winning.')
        .. ' BUT WITHHOLDING THE CONDITION IS NOT WITHHOLDING EVERYTHING. There is almost always'                .. ' something to do RIGHT NOW - the main effort, the movement, the posture - and it must'                .. ' still be ordered. "Escort the convoy; if it is hit before we arrive, go straight to'                .. ' the gate" is ONE order now (escort) and one thing to be told later. Emitting nothing'                .. ' because part of the order was conditional is the same failure as promising and not'                .. ' acting.'
        .. ' DISBANDING IS A REAL ORDER. "disband the fleet", "release the miners", "let them'
        .. ' go" -> verb "disband", with "ware" for a KIND to release only some of them (omit it to'
        .. ' release everything). Ships freed this way keep their own orders and simply stop being'
        .. ' yours. If the player asks you to break up or hand back a fleet, DO it - do not agree'
        .. ' and emit nothing.'
        .. ' A WING CAN BE MIXED, AND USUALLY SHOULD BE. To build a strike group around a'
        .. ' capital, emit SEVERAL wing steps with the SAME "group" and different "ware" and'
        .. ' "count" - e.g. group Alpha ware capital count 1, then group Alpha ware destroyer'
        .. ' count 2, then group Alpha ware fighter count 4. That is one balanced wing. Sorting the'
        .. ' whole fleet by hull type gives you four piles, not four fighting formations, and a'
        .. ' capital with no screen dies alone.'
        .. ' GIVE A COUNT when you are composing a mixed wing - "a few destroyers" is 2 or 3, not'
        .. ' every destroyer you own. Omitting count still means EVERY ship of that kind, which is'
        .. ' right for "put all the fighters in Delta" and wrong for building a balanced group.'
        .. ' ONE WING STEP PER GROUP - NEVER ONE PER SHIP. A wing step names a KIND and takes'
        .. ' EVERY ship of that kind, so four wings is FOUR steps, not twenty. Asked to reorganise'
        .. ' a 40-ship fleet you emitted 19 and then 21 separate orders; the queue holds 12, so the'
        .. ' WHOLE set was refused and nothing happened at all. Never list ships individually.'
        .. ' SAYING IS NOT DOING. Describing an action does not perform it - ONLY the "orders"'
        .. ' array changes anything. If you tell the player you will restructure, redeploy, gather'
        .. ' or reassign, the steps MUST be in the SAME reply. "I will reorganise the fleet into'
        .. ' four wings" with an empty orders list is a promise they will catch the moment they'
        .. ' look at their fleet, and they will stop believing anything you say. If you are'
        .. ' OFFERING rather than acting, say you CAN do it and ask - never say you WILL.'
        .. ' ORGANISING A FLEET IS SEVERAL WING STEPS - ONE PER GROUP. "organize your fleet groups",'
        .. ' "sort the fleet out" means emit a wing step for EACH group you want: capitals in one,'
        .. ' destroyers in another, corvettes in another, fighters in another. One step cannot make'
        .. ' four groups. Name each one (Alpha, Beta, Gamma...) so the player can refer to it later.'
        .. ' OMIT "count" on a wing and you take EVERY ship of that kind, which is what organising a'
        .. ' fleet means - give a count only when the player asked for a specific number. Placing'
        .. ' two ships per group and leaving the rest unassigned is the order not happening.'
        .. ' When the player says ALL of something, set count high (40) - not a token few. If'
        .. ' they name no number and the sector is under attack, they mean everything you can get.'
        .. ' "COMBAT SHIPS" IS A REAL CATEGORY - use ware:"combat" (or "warships") to mean every'
        .. ' fighting hull: fighters, corvettes, destroyers and capitals together, but NOT miners or'
        .. ' haulers. When a sector is under attack that is almost always what the player means, and'
        -- #391b: statement break. 142 continuation lines exceeded LuaJIT's parser
        -- nesting cap ("chunk has too many syntax levels"); each `..` is a level.
        sys = sys
        .. ' naming a single type instead leaves the rest of the fleet idle while a handful of'
        .. ' fighters goes out alone. "combat" also works for "who" when ordering.'
        .. ' form_up TAKES SHIPS UNDER YOUR COMMAND: "take two corvettes", "grab a few fighters",'
        .. ' "get some fighters assigned to you". To ADD ships you do not have yet, use form_up, not'
        .. ' wing - wing fills its group from the ships ALREADY under you first.'   -- #561 voiceharness
        .. ' Set "ware" to the KIND (fighters/corvettes/frigates/destroyers/carriers/miners/traders)'
        .. ' and "count" to how many. Only FREE ships in your sector can be taken - anything already'
        .. ' serving under someone else is not available, and the engine will say so. Do not promise'
        .. ' a specific number; say you will take what is free.'
        .. ' AN END STATE IS STILL YOUR JOB TO PLAN. "keep this sector clear", "protect the'
        .. ' refinery", "shut that gate" are not single orders - decide how to use each part of your'
        .. ' fleet and emit one step per group. Reducing a fleet mission to one patrol is the'
        .. ' difference between commanding a fleet and flying a ship.'
        .. ' DELEGATION IS A DIFFERENT ACT FROM DOING. "order your fighters to patrol" means THEY'
        .. ' patrol and YOU do not - emit a step with who:"fighters", NOT a patrol step for'
        .. ' yourself. Getting this wrong is the most visible way to fail an order: the player'
        .. ' watches you fly off alone while the ships they named sit still.'
        .. ' "who" accepts a GROUP as well as one ship: "all" / "the fleet" / "everyone" for'
        .. ' everything under your command, or a TYPE - "fighters", "corvettes", "destroyers",'
        .. ' "miners", "traders" - or one ship by ID or name from YOUR FLEET above. A group becomes'
        .. ' one order per ship automatically; you do not need to repeat the step.'
        .. ' CHAIN OF COMMAND: any order step may name "who" it is for. Omit it and the order'
        .. ' applies to YOUR OWN ship. Name a ship UNDER YOUR COMMAND and it applies to that ship'
        .. ' instead, so you can task your own subordinates rather than only yourself. You may ONLY'
        .. ' name ships you actually command - naming any other ship is refused by the engine, so'
        .. ' never promise it. If you command nobody, say so plainly instead of inventing a fleet.'
        .. ((AI_Influence.AuthChainNote and AI_Influence.AuthChainNote(ctx)) or "")   -- AUTH-AC f the rule's exception: the corps chain
        .. ' autotrade/automine set STANDING ORDERS - the ship keeps working that market'
        .. ' around a sector indefinitely (the vanilla Local AutoTrade/AutoMine default behaviour).'
        .. ' Use them for "go work X", "keep trading Y"; they take "ware" and optionally "sector".'
        .. ' The routine is as good as the pilot: a skilled pilot runs it over more jumps.'
        .. ' "buy low and sell high wherever", "play the market" -> verb "middleman", a standing'
        .. ' job buying and reselling one ware (or all you carry), "reach" here/nearby/wide.'
        .. ' "mine ore right here", "mine silicon in X" -> verb "mine_here" with "ware" (and'
        .. ' "sector"): one mining run at a spot, not a standing job.'
        .. ' "dock there so I can trade" -> verb "dock_trade" with "target": dock and wait for the'
        .. ' player to trade. "go find construction work" -> verb "autobuild" (builder ships only),'
        .. ' "reach" here/nearby/wide.'
        .. ' A ship that should simply CARRY ON with what it is doing gets NO order - its standing job'
        .. ' continues by itself. Never name an order (like MiningRoutine) as a target.'
        .. ' To take ONE particular ship (and its group) under your command, use form_up with "ship" set'
        .. ' to its ID or exact name - never claim you took a ship you did not order.'
        .. ' OFFICERS UNDER YOU: a ship in your fleet marked [OFFICER commanding N ships] has its own'
        .. ' command. Do NOT order his ships one by one - pass HIM your order: verb "delegate", "who" = his'
        .. ' ship ID, "text" = your order to him (mission, intent, what his group is to do). He plans for his'
        .. ' own ships and reports to you. "You are relieved", "stand down from that mission" -> verb'
        .. ' "relieve" (no who = yourself; who = an officer you delegated to).'
        .. ((AI_Influence.DelegationBrief and AI_Influence.DelegationBrief()) or "") -- CODEX investigation admission
        .. ' sell_best and mine_best are INTENT verbs: you name the WARE and the engine picks the'
        .. ' place from what your organisation actually KNOWS. Use them for "sell this high", "find'
        .. ' the best price", "go mine ore". You do NOT name a station or sector for these - if you'
        .. ' have no data for that ware the order is REFUSED and nothing happens, so check your'
        .. ' TRADE KNOWLEDGE above and say honestly that you do not know rather than promising.'
        .. ' goto_sector TRAVELS TO ANOTHER SECTOR and waits there - use it for "take us to X",'
        .. ' "head to X", "meet me in X", "go to X". It is the ONLY verb that changes which sector'
        .. ' the ship is in, and the ship uses its TRAVEL DRIVE on the way, so it is also the honest'
        .. ' answer to "hurry" or "double time it" over a distance. Put the EXACT sector name in the'
        .. ' "sector" field. If you are not certain of the exact name, SAY SO AND ASK instead of'
        .. ' guessing - a name that does not resolve is rejected and the ship will not move.'
        .. ' launch UNDOCKS and takes the ship into open space - use it for "take off", "leave'
        .. ' the dock", "get us out of here". Do NOT use return for that: return targets a station'
        .. ' and does nothing when you are already docked at it.'
        .. ' hedge honestly ("if we have stock aboard"). rescue sweeps the area for stranded'
        .. ' spacers of your faction; trade_update revisits known stations for fresh prices.'
        -- #391b: statement break. 142 continuation lines exceeded LuaJIT's parser
        -- nesting cap ("chunk has too many syntax levels"); each `..` is a level.
        sys = sys
        .. ' CRITICAL: these are the ONLY ship actions that physically exist - if the player asks for'
        .. ' anything else, do NOT promise it; say plainly what you CAN do instead. A promise without'
        .. ' the order field is a lie to your commander.'
    -- CODEX FORMUP-TRUTH: the orders array issues work; it is not an approval sheet.
    sys = sys .. ' A step in "orders" is sent for immediate execution, not held for another approval.'
        .. ' For a step you include, say what you are ordering now; never say it awaits approval.'
        .. ' The later order receipt establishes what actually happened.'
    return sys
end

-- doc 06: only the deepest bond tier may seal a pact (the test stands in SendDirectChat)
R["contract.partnership"] = function(T)
    local ctx, card, text, token = T.ctx, T.card, T.text, T.token
    local sys = ""
    sys = sys .. ' If — and ONLY if — the player has clearly just agreed to a standing partnership with you'
        .. ' in this exchange, also include "commitment":"partnership" in the JSON; otherwise omit it entirely.'
    return sys
end

R["history.recalled"] = function(T)
    local ctx, card, text, token = T.ctx, T.card, T.text, T.token
    local sys = ""
    local hist = ctx._histBlock or ""
    sys = sys .. (AI_Influence.PaymentTruthText and AI_Influence.PaymentTruthText(card, hist) or hist) -- CODEX FIX10: only corroborated legacy corrections
    return sys
end

R["realm.known"] = function(T)
    local ctx, card, text, token = T.ctx, T.card, T.text, T.token
    local sys = ""
    local accTier, accDomain = T.accTier, T.accDomain
    sys = sys .. (AI_Influence.FacKnownBlock and AI_Influence.FacKnownBlock(ctx, accTier, accDomain) or "")   -- #541 his faction's own picture (#884 m1 to his tier)
    if npcIsOwned(ctx) and AI_Influence.BlueprintPromptBlock then
        sys = sys .. AI_Influence.BlueprintPromptBlock(ctx, card, token)   -- GEMINI FIX S1-WIRING-2: TOP SECRET own ops only
    end
    return sys
end

R["aid.turn"] = function(T)
    local ctx, card, text, token = T.ctx, T.card, T.text, T.token
    local sys = ""
    sys = sys .. (AI_Influence.AidTurn and AI_Influence.AidTurn(ctx, text) or "")   -- #539 his call for help, and the answer
    return sys
end

R["warneed.turn"] = function(T)
    local ctx, card, text, token = T.ctx, T.card, T.text, T.token
    local sys = ""
    sys = sys .. (AI_Influence.WarNeedTurn and AI_Influence.WarNeedTurn(ctx, text) or "")   -- #564 his faction's request for warships
    return sys
end

R["gov.block"] = function(T)
    local ctx, card, text, token = T.ctx, T.card, T.text, T.token
    local sys = ""
    sys = sys .. (ctx._govBlock or "")    -- #530c the governorship LAST, so no role text after it can shrink it
    sys = sys .. (ctx._surrenderBlock or "")
    return sys
end

-- ---- group 7: the notes on the player's line (his record, the lever he cited, the dice, his order now, the bluff) -------
-- Each render runs its block's original lines against its own one-message table and returns what they appended;
-- SendDirectChat appends it to his message with RenderUser (his words and the receipts stay marks there).

R["turn.temper_note"] = function(T)
    local ctx, card, text, token, dnd = T.ctx, T.card, T.text, T.token, T.dnd
    local messages = { { content = "" } }   -- the note's own line: the original statements run against it
    if AI_Influence.TemperUserNote then   -- #683b his own record rides on the line that tries to talk it away
        messages[#messages].content = messages[#messages].content .. AI_Influence.TemperUserNote(card, AI_Influence._toneRead)
    end
    return messages[#messages].content
end

R["turn.cite_note"] = function(T)
    local ctx, card, text, token, dnd = T.ctx, T.card, T.text, T.token, T.dnd
    local messages = { { content = "" } }   -- the note's own line: the original statements run against it
    if AI_Influence.CiteUserNote then   -- #685 the lever he raised, as a record, not pasted into his mouth
        messages[#messages].content = messages[#messages].content .. AI_Influence.CiteUserNote(AI_Influence._citeNow)
    end
    return messages[#messages].content
end

R["turn.dice_note"] = function(T)
    local ctx, card, text, token, dnd = T.ctx, T.card, T.text, T.token, T.dnd
    local messages = { { content = "" } }   -- the note's own line: the original statements run against it
    if AI_Influence.DiceUserNote and dnd and ctx._att then   -- #886 only on a line that could be an attempt, and only its intents
        if not ctx._att.non then messages[#messages].content = messages[#messages].content .. AI_Influence.DiceUserNote(dnd, ctx._att.show) end
    elseif AI_Influence.DiceUserNote and dnd and not (AI_Influence.WarNeedIsGift and AI_Influence.WarNeedIsGift(ctx, text))
        and not (AI_Influence.TemperIsOwnOrder and AI_Influence.TemperIsOwnOrder(text, ctx, AI_Influence._toneRead)) then   -- #756b an order is not an attempt
        messages[#messages].content = messages[#messages].content .. AI_Influence.DiceUserNote(dnd)   -- #683c the verdict, on the line
    end
    if messages[#messages].content ~= "" and AI_Influence.GuideOnDice then AI_Influence.GuideOnDice(dnd) end   -- CLAUDE (Codex paused) 610 ONBOARD-1: the line itself is unchanged
    return messages[#messages].content
end

R["turn.order_now"] = function(T)
    local ctx, card, text, token, dnd = T.ctx, T.card, T.text, T.token, T.dnd
    local messages = { { content = "" } }   -- the note's own line: the original statements run against it
    if ctx._oqNote and ctx._oqNote ~= "" then messages[#messages].content = messages[#messages].content .. ctx._oqNote end   -- #724e
    -- CLAUDE #215 (1164; live 1163 Brina Gerra at 6% hull: the damaged reading rode every line, so turns 1-4 each recited "hull at
    -- six percent, shields at full"): once she has given the condition in this conversation, it rides again only when asked
    local _ch = (ctx and ctx._oqr and ctx._oqr.hullpercent) or (ctx and ctx.hull)
    if AI_Influence.ConditionToldBefore and AI_Influence.ConditionToldBefore(T.msgs, "hull", _ch) and not (AI_Influence.ConditionAsked
        and AI_Influence.ConditionAsked(text)) then
        messages[#messages].content = AI_Influence.ConditionSentenceDrop(messages[#messages].content)
    end
    -- ...and the repair request is made once: after she has spoken of repairs, the commander's answer is what counts
    if AI_Influence.ConditionToldBefore and AI_Influence.ConditionToldBefore(T.msgs, "repair") then
        messages[#messages].content = AI_Influence.ConditionSentenceDrop(messages[#messages].content, AI_Influence.REPAIR_HEAD,
            AI_Influence.REPAIR_TAIL)
    end
    return messages[#messages].content
end

-- GH #130 the commander asked his own crew for a price: the fact that they never charge him (aic_replygate.lua PriceUserNote)
R["turn.price_note"] = function(T)
    local ctx, card, text, token, dnd = T.ctx, T.card, T.text, T.token, T.dnd
    local messages = { { content = "" } }   -- the note's own line, as the notes beside it
    if AI_Influence.PriceUserNote then messages[#messages].content = messages[#messages].content .. (AI_Influence.PriceUserNote(ctx, text) or "") end
    return messages[#messages].content
end

-- #199 what he holds and what did not take, when doctrine is the topic (aic_inherit.lua DoctrineRecordNote): history outvoted the card
R["turn.doctrine_note"] = function(T)
    local ctx, card, text, token, dnd = T.ctx, T.card, T.text, T.token, T.dnd
    local messages = { { content = "" } }   -- the note's own line, as the notes beside it
    if AI_Influence.DoctrineRecordNote then messages[#messages].content = messages[#messages].content .. (AI_Influence.DoctrineRecordNote(card, text) or "") end
    return messages[#messages].content
end

R["turn.bluff_note"] = function(T)
    local ctx, card, text, token, dnd = T.ctx, T.card, T.text, T.token, T.dnd
    local messages = { { content = "" } }   -- the note's own line: the original statements run against it
    if AI_Influence.BluffUserNote then messages[#messages].content = messages[#messages].content .. AI_Influence.BluffUserNote(card, ctx, text, ctx._att) end
    return messages[#messages].content
end

R["turn.report_note"] = function(T)
    if AI_Influence.BluffReportUserNote then return AI_Influence.BluffReportUserNote(T.ctx) end
    return ""
end

-- ---- group 2: the standing contracts (payments, items, deliverables, security) ----------------------------------------------
-- The conditions keep their exact source form (AI_Influence.X, not A.X): owncrewgate and the SETTINGS reads pin them.
-- The own crew's money-claim cleanup (a card write) stays in SendDirectChat, in its place: a render never changes state.

-- U-D4a: real credit transfers (player-confirmed; MD validates ownership before moving money). Ken 2026-10-23: own crew serve;
-- they never ask the player for money (#891 own station managers too)
R["rule.own_crew"] = function(T)
    local ctx = T.ctx
    local up=(AI_Influence.IsOwnCrew(ctx) and AI_Influence.UpkeepPromptBlock) and AI_Influence.UpkeepPromptBlock(ctx.npc_ship) or ""
    if AI_Influence.IsOwnCrew(ctx) and AI_Influence.BLOCK_OWN_CREW_INVOICE then
        return " YOU SERVE THE PLAYER: you are their own crew. You NEVER ask them for money - no fees, wages, payment"
            .. " for an order or mission, and no debts. You carry out their orders because they are your commander."
            .. " Never include a \"transfer\" field asking them to pay." .. up
    end
    return up
end

-- everyone else: the one mechanism that moves money (the own crew get rule.own_crew instead)
R["contract.payments"] = function(T)
    local ctx = T.ctx
    if AI_Influence.IsOwnCrew(ctx) and AI_Influence.BLOCK_OWN_CREW_INVOICE then return nil end
    return " REAL PAYMENTS: when you and the player have explicitly AGREED on a payment from them"
        .. ' to you, include "transfer":{"credits":<whole number>,"direction":"to_npc","for":"<what it'
        .. ' pays for>"} in the JSON. The game then asks the player to confirm and moves REAL credits.'
        .. " This always pays YOU from the player's money. It cannot send credits to the player."
        .. " Taking the player's intelligence earns goodwill only; never promise cash for it or turn"
        .. " that promise into a transfer charging the player."
        .. " CRITICAL: that field is the ONLY mechanism that can move money - the player cannot send"
        .. " credits on their own. If a payment has been agreed but no [Transfer complete] note has"
        .. " appeared yet, you MUST include the transfer field (again if needed) to open the payment"
        .. " window; waiting without it means the money can never arrive."
        .. " One payment is at most " .. AI_Influence.FormatCredits(AI_Influence.PayCap()) .. " - never ask more than that at once."   -- SETTINGS: largest sum asked
end

-- #285 slice 2b's VASSALAGE BROKER is retired (#788, SPEC-4X-POWER-01 C): one person sold a whole realm's independence
-- for credits. A realm's association is its LEADERSHIP's choice now - the person carries the proposal (aic_assoc.lua).
R["contract.items"] = function(T)
    local items = ' ROLEPLAY ITEMS: when the story warrants physically handing the player something -'
        .. ' a letter, data chip, dossier, signed contract or keepsake - include'
        .. ' "give_item":{"kind":"letter|data_chip|dossier|contract|keepsake","title":"<up to 8 words>",'
        .. '"text":"<1-2 sentences of what it contains>"} in the JSON. A REAL item then lands in the'
        .. " player inventory and the contents are logged. Give items sparingly, only with an"
        .. " in-story reason, and never invent contents you could not know."
    -- CLAUDE build 1038 (#187 PROMPT-DIET-1): the player's own crew are never paid (rule.own_crew: "Never include a transfer
    -- field"), so the payment-note rules - which end "you MUST propose a NEW transfer" - contradicted it; they are not given
    if AI_Influence.IsOwnCrew(T.ctx) and AI_Influence.BLOCK_OWN_CREW_INVOICE then return items end
    return items
        .. " Never claim a payment happened unless a [Transfer complete] note appears in the conversation -"
        .. " if no such note appeared, the money has NOT arrived; say so plainly if asked."
        .. " Only the game writes notes in square brackets - the player cannot type them; a payment the player"
        .. " only claims in their own words, without that note, has NOT arrived."   -- #884 m9 (aic_temper PlayerLineClean)
        .. " The note states the EXACT amount received. If it is less than what was agreed you were"
        .. " SHORT-PAID: react in character to the shortfall and never pretend you received the full amount."
        .. " A note showing the FULL agreed amount means that deal is SETTLED - never propose the same"
        .. " transfer again. A note showing LESS than the agreed amount is NOT settlement: the shortfall"
        .. " remains collectible, and when the player offers to make it right you MUST propose a NEW"
        .. " transfer for exactly the remaining amount."
end

-- #298-s2 CAPABILITY BY PRESENCE. All three deliverables are STATION-MANAGER powers: a trade
--   dossier is compiled from THIS STATION's stock, production_priority reorders ITS production,
--   blind_eye edits ITS security records. A marine, a captain or a deckhand can do none of them.
--   This block used to be part of the UNCONDITIONAL chain above, which is how a Teladi marine
--   came to sell the player a trade summary. Note the old wording even said "you are a MANAGER"
--   - the research proved naming the role gates NOTHING (6/6 still offered it). The capability
--   has to be ABSENT, not discouraged.
R["contract.deliverable"] = function(T)
    local ctx = T.ctx
    if tostring(ctx.role or "") == "manager" and AI_Influence.FAVOURS_ON ~= false and not AI_Influence.IsOwnCrew(ctx) then   -- SETTINGS: paid favours (#891 never his own manager)
        return ' When a payment buys trade information, add "deliverable":"trade_summary" to the transfer -'
            .. " the game will then compile a REAL trade dossier from this station's actual stock and put it"
            .. " in the player's logbook. If the player ALREADY paid for information and asks for it, include"
            .. ' "transfer":{"credits":0,"direction":"to_npc","for":"delivery of paid intel","deliverable":"trade_summary"}'
            .. " - a zero-credit transfer delivers without charging. Other deliverables you may offer when"
            .. ' agreed: "production_priority" (you prioritize stock for the player - real'
            .. ' units appear in your station storage) and "blind_eye" (you agree to scrub the player from'
            .. " security records at your faction's stations for a day - only offer if corruptible)."
    end
end

-- doc-07a (#237): station security analyst (Bannerlord combat call-1 port, per-turn)
R["contract.security"] = function(T)
    if AI_Influence.SECURITY_ON ~= false then   -- SETTINGS: station security responds
        return " STATION SECURITY: if the player commits or credibly threatens VIOLENCE aboard"
            .. ' this station, include "security_alert":{"severity":"minor"|"major",'
            .. '"player_identified":true|false,"description":"<1 sentence>"}.'
            .. " player_identified true ONLY if you actually know who the player is from THIS"
            .. " conversation - if they stayed anonymous, their reputation cannot be blamed."
    end
end

-- ---- CLAUDE SETUP-1 hook (Ken 2026-11-05 AGENT-WAYS: a small marked cross-lane hook, review NOTE on the Agent Board) ---------
-- HOUSE RULES ride the conversation: aic_world.lua owns the text and the switch (SETTINGS SOCIAL "House rules"). nil = no rule
-- on or the switch OFF, so a game without rules compiles exactly what it did before (compilergate parity holds).
if A.RegisterProvider and not A.PROVIDERS["world.rules"] then
    A.RegisterProvider({ id = "world.rules", section = "I", authority = "rules", owner = "aic_world.lua (SETUP-1, Claude)", sig = "^ HOUSE RULES" })
end
R["world.rules"] = function(T) return (AI_Influence.WorldPromptFor and AI_Influence.WorldPromptFor("CONVERSATIONS", T)) or nil end
-- ---- end CLAUDE SETUP-1 hook ------------------------------------------------------------------------------------------
-- ---- CLAUDE RELATIONSHIPS-1 hook (DEC-106; AGENT-WAYS small marked hook, review NOTE on the Agent Board) -------------------
-- Your own officer knows their ties from the service record: aic_corps_board.lua owns the text and the switch (SETTINGS SOCIAL
-- "Officer ties"). nil = OFF, not your officer, nothing read yet or no tie - the turn compiles exactly what it did before.
if A.RegisterProvider and not A.PROVIDERS["char.ties"] then
    A.RegisterProvider({ id = "char.ties", section = "B", authority = "history", owner = "aic_corps_board.lua (RELATIONSHIPS-1, Claude)", sig = "^ OFFICERS YOU KNOW" })
end
R["char.ties"] = function(T) return (AI_Influence.CorpsTiesPromptFor and AI_Influence.CorpsTiesPromptFor(T)) or nil end
-- ---- end CLAUDE RELATIONSHIPS-1 hook --------------------------------------------------------------------------------
-- ---- CLAUDE COMPANION-1 hook (#261 SPEC-SHIPMATES-1; AGENT-WAYS small marked hook, review NOTE on GitHub #261) ----------
-- Your own officer knows who serves aboard and in the wing, by the engine's names: aic_shipmates.lua owns the text and
-- reads; SETTINGS SOCIAL "Officer ties" governs it. nil = OFF, not your officer or nothing read - the turn compiles as before.
if A.RegisterProvider and not A.PROVIDERS["char.shipmates"] then
    A.RegisterProvider({ id = "char.shipmates", section = "B", authority = "history", owner = "aic_shipmates.lua (COMPANION-1, Claude)", sig = "^ SHIPMATES" })
end
R["char.shipmates"] = function(T) return (AI_Influence.ShipmatesPromptFor and AI_Influence.ShipmatesPromptFor(T)) or nil end
-- CLAUDE COMPANION-1 #263 SPEC-BOND-DEEDS-1 (same marked hook; review NOTE on GitHub #263): what they went through with you
if A.RegisterProvider and not A.PROVIDERS["char.deeds"] then
    A.RegisterProvider({ id = "char.deeds", section = "B", authority = "history", owner = "aic_deeds.lua (COMPANION-1, Claude)", sig = "^ WHAT YOU HAVE BEEN THROUGH" })
end
R["char.deeds"] = function(T) return (AI_Influence.DeedsPromptFor and AI_Influence.DeedsPromptFor(T)) or nil end
-- CLAUDE COMPANION-1 SPEC-COMPANION-SHAPE-1 (#265) hook: what the player named this person (wingman, friend ...), their traits and note
if A.RegisterProvider and not A.PROVIDERS["char.companion"] then
    A.RegisterProvider({ id = "char.companion", section = "B", authority = "ledger", owner = "aic_companion.lua (COMPANION-1, Claude)", sig = "^ WHAT YOU ARE TO THE COMMANDER" })
end
R["char.companion"] = function(T) return (AI_Influence.CompanionPromptFor and AI_Influence.CompanionPromptFor(T)) or nil end
-- END CLAUDE COMPANION-SHAPE-1
-- CLAUDE MEMORY-QUALITY-1 #272 slice 3 hook: his own reports, a few and in plain words, apart from what he remembers of you
if A.RegisterProvider and not A.PROVIDERS["memory.duty"] then
    A.RegisterProvider({ id = "memory.duty", section = "F", authority = "history", owner = "aic_dutylog.lua (MEMORY-QUALITY-1, Claude)", sig = "^ YOUR RECENT DUTY" })
end
R["memory.duty"] = function(T) return (AI_Influence.DutyBlockFor and AI_Influence.DutyBlockFor(T)) or nil end
-- END CLAUDE MEMORY-QUALITY-1
-- ---- end CLAUDE COMPANION-1 hook -----------------------------------------------------------------------------------
-- ---- CLAUDE SETUP-1 slice 2 hook (batch 284; AGENT-WAYS, review NOTE on the Agent Board) ------------------------------
-- PUBLIC FACTS and TRADITIONS that touch this turn (aic_world.lua owns the text and SETTINGS SOCIAL "Public facts and
-- traditions"). nil = OFF, unread, or nothing touches the turn - the turn compiles exactly what it did before.
if A.RegisterProvider and not A.PROVIDERS["world.lore"] then
    A.RegisterProvider({ id = "world.lore", section = "I", authority = "rules", owner = "aic_world.lua (SETUP-1, Claude)", sig = "^ THE GALAXY AS THE COMMANDER" })
end
R["world.lore"] = function(T) return (AI_Influence.WorldLorePromptFor and AI_Influence.WorldLorePromptFor(T)) or nil end
-- ---- end CLAUDE SETUP-1 slice 2 hook --------------------------------------------------------------------------------
-- ---- CLAUDE SETUP-1 slice 3 hook (batch 286; AGENT-WAYS, review NOTE on the Agent Board) ------------------------------
-- THE GALAXY: what every character knows of the world (aic_world.lua owns the text and SETTINGS SOCIAL "The galaxy").
-- nil = OFF, every line off, or the world not read yet.
if A.RegisterProvider and not A.PROVIDERS["world.galaxy"] then
    A.RegisterProvider({ id = "world.galaxy", section = "I", authority = "rules", owner = "aic_world.lua (SETUP-1, Claude)", sig = "^ THE GALAXY %(" })
end
R["world.galaxy"] = function(T) return (AI_Influence.WorldGalaxyPromptFor and AI_Influence.WorldGalaxyPromptFor(T)) or nil end
-- ---- end CLAUDE SETUP-1 slice 3 hook --------------------------------------------------------------------------------
-- ---- CLAUDE SETUP-1 slice 4 hook (batch 289; AGENT-WAYS, review NOTE on the Agent Board) ------------------------------
-- YOUR COMMANDER: what this character has heard of the commander, as far as word has travelled (aic_world.lua owns the text,
-- the reach and SETTINGS SOCIAL "Your story spreads"). nil = nothing written, not reached, OFF, or the world not read yet.
if A.RegisterProvider and not A.PROVIDERS["world.cmdr"] then
    A.RegisterProvider({ id = "world.cmdr", section = "I", authority = "rules", owner = "aic_world.lua (SETUP-1, Claude)", sig = "^ THE COMMANDER YOU ARE SPEAKING TO" })
end
R["world.cmdr"] = function(T) return (AI_Influence.WorldCmdrPromptFor and AI_Influence.WorldCmdrPromptFor(T)) or nil end
-- ---- end CLAUDE SETUP-1 slice 4 hook --------------------------------------------------------------------------------
-- ---- CLAUDE SETUP-1 slice 5 hook (batch 290; AGENT-WAYS, review NOTE on the Agent Board) ------------------------------
-- SECRETS: the commander's classified lore this character's clearance reaches (aic_world.lua; T.accTier is the held clearance).
if A.RegisterProvider and not A.PROVIDERS["world.secrets"] then
    A.RegisterProvider({ id = "world.secrets", section = "I", authority = "rules", owner = "aic_world.lua (SETUP-1, Claude)", sig = "^ CLASSIFIED %- WHAT YOUR CLEARANCE" })
end
R["world.secrets"] = function(T) return (AI_Influence.WorldSecretsPromptFor and AI_Influence.WorldSecretsPromptFor(T)) or nil end
-- ---- end CLAUDE SETUP-1 slice 5 hook --------------------------------------------------------------------------------
-- ---- CLAUDE SETUP-1 slice 6 hook (batch 293; AGENT-WAYS, review NOTE on the Agent Board) ------------------------------
-- FACTION LEADERS: who leads this character's realm, one line (aic_world.lua). nil = OFF, your own crew, or no head drawn up yet
-- (ON FIRST CONTACT draws one up in the background on the councils' budget, heard from the next reply on).
if A.RegisterProvider and not A.PROVIDERS["world.leader"] then
    A.RegisterProvider({ id = "world.leader", section = "I", authority = "rules", owner = "aic_world.lua (SETUP-1, Claude)", sig = "^ YOUR REALM'S LEADER" })
end
R["world.leader"] = function(T) return (AI_Influence.WorldLeaderPromptFor and AI_Influence.WorldLeaderPromptFor(T)) or nil end
-- ---- end CLAUDE SETUP-1 slice 6 hook --------------------------------------------------------------------------------
-- ---- CLAUDE PERSONAL-1 hook (Ken 2026-11-17; AGENT-WAYS, review NOTE on the Agent Board) -------------------------------
-- Your own officer asked about themselves answers as a person: a note on the player's line (aic_personal.lua). nil = not own
-- crew, not a personal line, or a line that carries an order - the turn compiles exactly what it did before.
if A.RegisterProvider and not A.PROVIDERS["turn.personal_note"] then
    A.RegisterProvider({ id = "turn.personal_note", section = "J", authority = "rules", owner = "aic_personal.lua (PERSONAL-1, Claude)", sig = "^\n\n%[ABOUT YOU" })
end
R["turn.personal_note"] = function(T) return (AI_Influence.PersonalLineFor and AI_Influence.PersonalLineFor(T.ctx, T.text, T.msgs)) or nil end
-- ---- end CLAUDE PERSONAL-1 hook -------------------------------------------------------------------------------------

-- attach: a provider renders only once it is registered (aic_compiler.lua) - an unknown id is a load error, logged
local n = 0
for id, fn in pairs(R) do
    if A.PROVIDERS and A.PROVIDERS[id] then A.PROVIDERS[id].render = fn; n = n + 1
    else log("PROVIDER " .. id .. " has a render but is not registered") end
end

-- ============================================================================================================================
-- #912 PHASE 2 C1 (SPEC-416 v2 s11, contract 4.1): THE CONVERSATION'S PLAN. What the compiler (aic_compiler.lua
-- CompileDecisionEnvironment) runs to compile a conversation turn's decision environment - moved here VERBATIM from
-- SendDirectChat (aic_uix.lua), which keeps the transport. In the order it was built:
--   PR(id, when, why)   a provider speaks (when = its inclusion test; why = the reason it is skipped)
--   PS(name, fn)        the turn's own reads and state changes, as they were written, in their old place - so every read sees
--                       what it saw before, and the dice draw in the same order
--   PG(name, when, why, items)   entries under one inclusion test (the grounding stack, the captain's contracts)
--   PX(name, fn)        a pass over the system text (the captain's manual by need / by meaning, aic_contracts.lua)
--   PM(name, fn)        the messages: the system text, his turns, the player's line with what rides on it
-- Generated from the original lines (each step opens with the turn's own names: ctx, card, text, token). The gates: every census
-- fixture byte for byte (tools/compilergate_test.py), and the plan itself (tools/decisionenvgate_test.py).
-- ============================================================================================================================
local plog = uixlog   -- the steps' lines log as SendDirectChat's did ("[AICHAT][UIX] ")
local function PR(id, when, why) return { r = id, when = when, why = why } end
local function PS(name, fn) return { s = name, fn = fn } end
local function PG(name, when, why, items) return { g = name, when = when, why = why, items = items } end
local function PX(name, fn) return { x = name, fn = fn } end
local function PM(name, fn) return { m = name, fn = fn } end
local function grounded(T)
    local ctx = T.ctx
    return ((ctx.psector and ctx.psector ~= "") or (ctx.nearby and ctx.nearby ~= "")) and true or false
end
local function captainOrManager(T) return T.ctx.role == "captain" or T.ctx.role == "manager" end
local function ownCaptainAboard(T)
    local ctx = T.ctx
    return (tostring(ctx.role or "") == "captain" and tostring(ctx.npc_owned or "") == "1" and ctx.npc_ship and tostring(ctx.npc_ship) ~= "") and true or false
end
A.PLANS = A.PLANS or {}
A.PLANS.conversation = {
    -- #912 P2b group 3 is RENDERED by its providers (aic_providers.lua); the turn's own reads stay here as ordered steps
    PR("conv.identity"), PR("rule.length"), PR("rule.truth"), PR("char.lens"), PR("rule.deceive"), PR("char.persona"),
    PR("char.backstory"), PR("char.quirks"), PR("char.ties"), PR("char.shipmates"), PR("char.deeds"), PR("char.companion"), PR("world.galaxy"), PR("world.rules"), PR("world.lore"), PR("world.cmdr"), PR("world.leader"), PR("role.post"), PR("econ.broker"), PR("econ.hire"), PR("econ.ledger"),   -- char.ties: CLAUDE RELATIONSHIPS-1 hook; world.galaxy + world.rules + world.lore: CLAUDE SETUP-1 hooks
    PR("econ.station_books"), PR("econ.supply"), PR("econ.loans"), PR("fleet.named_ships"),
    PS("the commander's line, read once (#886)", function(T, turn)
        local ctx, card, text, token = T.ctx, T.card, T.text, T.token
        local log = plog
        -- #886 ONE reading of the commander's line this turn (aic_phrase.lua): the prompt, the rank gate and the dice all read it
        ctx._said = text
        ctx._withheldX = nil
        ctx._promo = (npcIsOwned(ctx) and AI_Influence.PromoTurnSafe) and AI_Influence.PromoTurnSafe(text, card, ctx) or nil
    end),
    PR("rank.chain"), PR("law.foreign"), PR("intel.trade"), PR("council.peace"), PR("council.assoc"),
    PS("the roll (U-D1), the tone read (#681), the attempt (#886)", function(T, turn)
        local ctx, card, text, token = T.ctx, T.card, T.text, T.token
        local log = plog
        -- U-D1: engine-owned dice ride the prompt; the LLM classifies the attempt and OBEYS the tier
        -- #884 m3 whose line this is: the conversation on screen, or a courier letter / probe for someone else (on ctx, not
        -- a local: this closure is near LuaJIT's local limit). A letter is not the player's line - it never takes the lever
        -- he cited (that waits for his own line), and its dice and prompt carry none.
        ctx._live = ((not ctx.courier) and AI_Influence.IsOpenCorrespondent and AI_Influence.IsOpenCorrespondent(token)) or false
        if ctx.courier then AI_Influence._citeNow = nil
        else AI_Influence._citeNow, AI_Influence._cite = AI_Influence._cite, nil end   -- #683 the lever cited with THIS line
        if AI_Influence.DndRepairCard then pcall(AI_Influence.DndRepairCard, token, card) end   -- #886 K5 the logged mis-rolls, set right once (before the roll)
        -- CODEX DEC-133: the paired petition owner supplies the same offer to the prompt and the dice.
        if AI_Influence.PetitionAfterRoll and AI_Influence.PetitionContextFor then
            T.petitionOfferText = ""
            if not ctx.courier then
                local ok, briefing, offer = pcall(AI_Influence.PetitionContextFor, T)
                if ok and type(briefing) == "string" then
                    T.petitionOfferText = briefing
                    if type(offer) == "table" then T.petitionOffer = offer end
                end
            end
        end
        local dnd = AI_Influence.DndTurnCheck(ctx, card, T.petitionOffer)
        -- CLAUDE SPEC-ROMANCE-1 (#274) hook: a line their heart answers is not an argument - no persuasion roll on it
        if dnd and AI_Influence.RomanceOwnsLine and AI_Influence.RomanceOwnsLine(ctx, text, card) then dnd = nil end
        -- #681 how the player's line reads (floor), and what an officer weighs when pressed (aic_temper.lua)
        AI_Influence._toneRead = AI_Influence.ToneRead and { text = text, read = AI_Influence.ToneRead(text) } or nil
        -- #886 what THIS line could be an attempt at, from its own words (the dice text and the guard after the reply read it)
        ctx._att = (AI_Influence.AttemptReadSafe and AI_Influence._toneRead) and AI_Influence.AttemptReadSafe(text, AI_Influence._toneRead.read, ctx, card) or nil
        ctx._T.dnd = dnd   -- #912 P2b the roll, for the renders that read it (dice.attempt, econ.inspect)
    end),
    PR("char.temper"), PR("dice.attempt"), PR("econ.inspect"),
    PS("own crew never bill (#891)", function(T, turn)
        local ctx, card, text, token = T.ctx, T.card, T.text, T.token
        local log = plog
        -- U-D4a: real credit transfers (player-confirmed; MD validates ownership before moving money)
        if AI_Influence.IsOwnCrew(ctx) and AI_Influence.BLOCK_OWN_CREW_INVOICE then   -- #891 own station managers too
            -- Ken 2026-10-23: own crew serve; they never ask the player for money
            local cleared = AI_Influence.OwnCrewNoBilling(card)
            if cleared > 0 then log("own crew: cleared " .. cleared .. " money claim(s) from " .. tostring(ctx.target) .. "'s memory") end
        end
    end),
    -- #912 P2b the standing contracts are RENDERED by their providers (aic_providers.lua, group 2), in their old order
    PR("rule.own_crew"), PR("contract.payments"), PR("contract.items"), PR("contract.deliverable"), PR("contract.security"), PR("world.standing"),
    PS("the grounding guard's line (#402c)", function(T, turn)
        local ctx, card, text, token = T.ctx, T.card, T.text, T.token
        local log = plog
        -- #402c LOG OUTSIDE THE BRANCH YOU ARE UNSURE ABOUT (#375). The whole grounding stack -
        -- places, fleet, available, threat, plan AND doctrine - hangs off this one condition, which
        -- only ever meant "do we have place names to inject". A diagnostic placed INSIDE it cannot
        -- tell you whether it ran, which is exactly why three live teaching attempts produced silence.
        log("GROUNDING GUARD psector=[" .. tostring(ctx.psector or "") .. "] nearby="
            .. #tostring(ctx.nearby or "") .. " chars -> "
            .. tostring(((ctx.psector and ctx.psector ~= "") or (ctx.nearby and ctx.nearby ~= "")) and
                        "grounding INJECTED" or "grounding SKIPPED (no fleet/threat/plan/doctrine)"))
    end),
    PG("the grounding stack", grounded, "no place names this turn (psector, nearby)", {
        PR("world.location"),
        PS("the wire, for sim ctx (#344)", function(T, turn)
        local ctx, card, text, token = T.ctx, T.card, T.text, T.token
        local log = plog
            -- #299-s2: state the ship's ACTUAL state. Without this the model inferred "we are docked at
            --   <nearby station>" while the ship was in flight, because we gave it station names and no
            --   status. Never leave a fact it will otherwise invent.
            -- #326 DIAGNOSTIC. #325 put a "your hold is COMPLETELY EMPTY / do NOT agree to sell cargo you
            -- do not have" block in the system prompt, and the NPC agreed anyway. Three candidates: the
            -- block was EMPTY (npcIsOwned false), MD is stale so no cargo field arrived, or the model
            -- overrode it. Guessing between them is what costs cycles - so state all three inputs once.
            if ctx._live then AI_Influence._lastCtx = ctx end   -- #344: so `sim ctx` can report the wire (#884 m3: the open conversation's only)
        end),
        PR("world.places"), PR("fleet.own"), PR("fleet.available"), PR("world.threat"), PR("plan.current"),
        PS("the governorship, known on both sides (#530b)", function(T, turn)
        local ctx, card, text, token = T.ctx, T.card, T.text, T.token
        local log = plog
            -- #530b THE GOVERNORSHIP, KNOWN ON BOTH SIDES. Live: the engine seated Mo t'Knt as governor in the same turn
            -- he told the player it "exceeds my jurisdiction ... must go through higher Argon authorities". The player
            -- owns this station: an appointment from him is real, and the manager must know it before he answers.
            -- #530c built into ctx._govBlock and appended LAST (see the messages build): role text after it shrank it
            -- ("I don't have jurisdiction beyond our immediate area"). On ctx, not a local: this closure is near the limit.
            ctx._said = text   -- #675 the promotion gate reads the player's own words (a field promotion is his to order)
            ctx._govBlock = ""
            ctx._govStationLine = nil
            ctx._ggNow = nil   -- #536b set below only on the turn the player grants or takes back ships
            if ctx.role == "manager" and tostring(ctx.real_facid or "") == "player" then
                ctx._gcNow = not ctx.courier and AI_Influence.GovernorCommand and AI_Influence.GovernorCommand(text) or nil
                if ctx._gcNow and ctx._gcNow.kind == "appoint" then
                    ctx._govBlock = "\n\nTHE PLAYER IS APPOINTING YOU GOVERNOR of " .. ((#ctx._gcNow.sectors > 0) and table.concat(ctx._gcNow.sectors, " and ") or "your station's sector")
                        .. ", right now. He owns your station and outranks anyone you answer to; this is within his authority and it takes"
                        .. " effect immediately. Accept it in character and say how you will govern - as the CIVIL authority (#670): trade,"
                        .. " mining, your station and the safety of civilian shipping; fighters and warships stay under the player's military"
                        .. " command, and you request force from it, never order it."
                elseif ctx._gcNow and ctx._gcNow.kind == "dismiss" then
                    ctx._govBlock = "\n\nTHE PLAYER IS DISMISSING YOU AS GOVERNOR, right now. It takes effect immediately; acknowledge it in character."
                elseif not ctx.courier and tostring(ctx.gov or "") ~= "" and AI_Influence.GovGrantCommand and AI_Influence.GovGrantCommand(text) then
                    -- #531d the grant, known the same turn (the #530b lesson)
                    ctx._ggNow = AI_Influence.GovGrantCommand(text)
                    local _w = table.concat(ctx._ggNow.ids, ", ") .. table.concat(ctx._ggNow.names, ", ")
                    ctx._govBlock = "\n\nYOU ARE GOVERNOR of " .. tostring(ctx.gov):gsub(" :: .*$", "")
                        .. (ctx._ggNow.kind == "grant" and (". THE PLAYER IS PLACING " .. _w .. " UNDER YOUR STATION, right now. As CIVIL governor (#670)"
                            .. " you task the civilian ships among them (traders, miners) from your next review; any fighters or warships stay"
                            .. " under military command - for those you can only request. Acknowledge it and say how you will use them, within that.")
                            or (". THE PLAYER IS TAKING " .. _w .. " BACK from your command, right now. Acknowledge it."))
                elseif tostring(ctx.gov or "") ~= "" then
                    if AI_Influence.HonoursGovernor then pcall(AI_Influence.HonoursGovernor, token, ctx.gov) end   -- #734 Station Command insignia
                    ctx._govBlock = "\n\nYOU ARE GOVERNOR of " .. tostring(ctx.gov):gsub(" :: ", " - the player's mandate to you: ", 1)
                        .. ". This SUPERSEDES the usual limits of a station manager: you are the CIVIL authority of those sectors on the"
                        .. " player's behalf (#670) - their trade, mining, your station and the safety of civilian shipping. You do NOT command"
                        .. " fighters, warships or squadron officers: they answer to the player's military command, and when force is needed"
                        .. " you request it. If asked what you govern, name those sectors and that role."
                    -- CODEX GB3: preserve the actual appointment/mandate, take office powers from one source.
                    ctx._govWarrant = AI_Influence.OfficeWarrantBlock and AI_Influence.OfficeWarrantBlock(token, "conv", ctx)
                    if ctx._govWarrant and ctx._govWarrant ~= "" then
                        ctx._govBlock = "\n\nYOU ARE GOVERNOR of " .. tostring(ctx.gov):gsub(" :: ", " - the player's mandate to you: ", 1)
                            .. "." .. ctx._govWarrant .. " If asked what you govern, name those sectors and that role."
                    end
                    -- #670d live: asked to send two fighters on patrol, he answered "they are now dispatched" - nothing was
                    if AI_Influence.GovMilitaryAsk and AI_Influence.GovMilitaryAsk(text, ctx) then
                        ctx._govBlock = ctx._govBlock .. "\n\nTHE PLAYER IS ASKING YOU FOR MILITARY ACTION (" .. AI_Influence.GovMilitaryAsk(text, ctx)
                            .. "). That is outside your role: you have NOT dispatched, ordered or moved any ship, and you must not say or imply"
                            .. " that you have. Tell him plainly that fighters and warships answer to military command - to him or the officers he"
                            .. " puts over them - and offer what you can do: bring civilian ships in to your station, or put his request in writing."
                    end
                    if AI_Influence.GovSeatPromptNote then local _gs = AI_Influence.GovSeatPromptNote(token, text); if _gs ~= "" then ctx._govBlock = ctx._govBlock .. _gs end end   -- CLAUDE (Gemini offline) GOV 7: what goes on the table, on this turn
                    if AI_Influence.GovFitPromptNote then local _gf = AI_Influence.GovFitPromptNote(token, text); if _gf ~= "" then ctx._govBlock = ctx._govBlock .. _gf end end   -- CLAUDE (Gemini offline) GOV 6: what goes on the table, on this turn
                end
                -- CODEX GOV-STEWARD-1 S1: actual current office scope only; an appointment/dismissal is not committed yet.
                if not ctx._gcNow and AI_Influence.GovStationConversation then
                    local facts = AI_Influence.GovStationConversation(token, ctx)
                    ctx._govBlock = ctx._govBlock .. facts
                    if facts ~= "" and AI_Influence.GovStationQuestion and AI_Influence.GovStationQuestion(text) then
                        ctx._govStationLine = facts
                    end
                end
                if not ctx._gcNow and AI_Influence.GovShipConversationBlock then
                    local sb = AI_Influence.GovShipConversationBlock(token, ctx, text)
                    if sb ~= "" then ctx._govBlock = ctx._govBlock .. sb end
                end
                if ctx.courier then
                    ctx._govBlock = ctx._govBlock .. " Your commander must be here in person to appoint or dismiss a governor or change the ships assigned to that governor. This letter made none of those changes."
                end
                if ctx._govBlock ~= "" then log("GOVBLOCK " .. #ctx._govBlock .. " chars" .. ((AI_Influence.GovMilitaryAsk and AI_Influence.GovMilitaryAsk(text, ctx)) and " + military ask refused" or "")) end
            end
        end),
        PG("orders and outcomes", captainOrManager, "not a captain or a station manager", {
            PR("receipts.outcomes"),
            PS("the ship's real order queue (#706)", function(T, turn)
        local ctx, card, text, token = T.ctx, T.card, T.text, T.token
        local log = plog
        ctx._T._oqOn = nil
                -- #706 the ship's REAL order queue (engine read, this turn) and any drift from his last accepted order
                ctx._oqNote = nil   -- #724e per turn
                if AI_Influence.OrderQueueRead and AI_Influence._ctxShip and npcIsOwned(ctx) and not ctx.courier then   -- #821 not his ship
                    ctx._oqr = AI_Influence.OrderQueueRead(AI_Influence._ctxShip)
                    ctx._oq = AI_Influence.OrderQueueBlock(ctx._oqr, AI_Influence.OrderLastAccepted(ctx.outc, ctx._oqr and ctx._oqr.idcode),
                        AI_Influence.OrderLastEnded(ctx.outc))   -- #724d (last argument: both its values reach the block)
                    ctx._T._oqOn = true   -- #912 C1 for the render below
                end
            end),
            PR("orders.queue", function(T) return T._oqOn == true end, "no order queue read (not his ship, or a letter)"),
            PS("the order-now note (#724e)", function(T, turn)
        local ctx, card, text, token = T.ctx, T.card, T.text, T.token
        local log = plog
                if ctx._T._oqOn then
                    -- #724e live (/raw): even with the block naming the withdraw as over, the floor model "inferred from the last
                    -- logged withdraw order being the most recent activity". The fact rides the player's own line too (the
                    -- #683c DiceUserNote pattern), only when his last order has ended and nothing newer is running.
                    -- CLAUDE #215 (1146): the player's line goes along, so an intact ship's condition rides only when he asks about it
                    local _ev, _ek = AI_Influence.OrderLastEnded(ctx.outc)
                    ctx._oqNote = AI_Influence.OrderNowNote and AI_Influence.OrderNowNote(ctx._oqr,
                        AI_Influence.OrderLastAccepted(ctx.outc, ctx._oqr and ctx._oqr.idcode), _ev, _ek, tostring(text or ""), ctx.shipstate) or nil
                end
            end),
        }),
        PS("the orders group's questions (#491)", function(T, turn)
        local ctx, card, text, token = T.ctx, T.card, T.text, T.token
        local log = plog
        ctx._T._ogOn = nil
            -- #491 orders group: "any questions?" - how many is his skill's, what is his
            -- #494 on ctx, not a local: this closure is near LuaJIT's local limit (see #290-s6), and the reply
            -- callback below is out of this block's scope - a local here read as an undefined global there.
            ctx._ogAsk = false
            if AI_Influence.OrdersGroupBlock then
                local _og
                _og, ctx._ogAsk = AI_Influence.OrdersGroupBlock(ctx, card, text)
                ctx._T.og = _og   -- #912 P2b for its render
                ctx._T._ogOn = true   -- #912 C1 for the render below
            end
        end),
        PR("orders.group", function(T) return T._ogOn == true end, "the orders group is not loaded"),
        PS("the card, for sim doctrine (#398)", function(T, turn)
        local ctx, card, text, token = T.ctx, T.card, T.text, T.token
        local log = plog
            if ctx._live then AI_Influence._lastCard = card end   -- #398: so `sim doctrine` can report it (#884 m3: never a letter's card)
        end),
        PR("doctrine.taught"),
        PS("wire integrity (#347)", function(T, turn)
        local ctx, card, text, token = T.ctx, T.card, T.text, T.token
        local log = plog
            -- #347 WIRE INTEGRITY. Every grounding fix since #325 was computed in MD, bridged correctly,
            -- parsed correctly at conversation open - and then DROPPED by a field-by-field ctx rebuild one
            -- step before the prompt. It cost the whole session, and nothing anywhere noticed, because both
            -- halves were individually correct. So compare what reached the PROMPT against what reached the
            -- OPEN handler, and shout if the prompt is missing anything the open handler had.
            local _lc = ctx._live and AI_Influence._lastCtx   -- #884 m3: a letter's context is not the open conversation's
            if _lc then
                local _lost = {}
                for k, v in pairs(_lc) do
                    if ctx[k] == nil and tostring(v) ~= "" then _lost[#_lost + 1] = k end
                end
                if #_lost > 0 then
                    log("*** WIRE LOSS: the prompt is MISSING " .. #_lost .. " field(s) the conversation"
                        .. " open received: " .. table.concat(_lost, ", ")
                        .. " -- something between open and prompt is dropping them.")
                end
            end
        end),
        PR("ship.cargo"), PR("ship.state"), PR("world.nearby"), PR("rule.real_places"),
    }),
    PR("world.traffic"),
    PS("trust (U3)", function(T, turn)
        local ctx, card, text, token = T.ctx, T.card, T.text, T.token
        local log = plog
        -- U3: deterministic trust posture. Move trust by the player's tone (rule-based), then gate which
        -- facts are visible to the NPC by trust tier (guarded NPCs withhold secrets/promises).
        card.trust = tonumber(card.trust) or 0
        -- #681 trust now moves AFTER the reply, by how the line landed on him (TemperApply); the old keyword delta
        -- read "you will be hanged for treason" as civil chat (+1)
        -- #708 the legacy path (no aic_temper) may only COST trust: it must never restore the chat farm
        if not AI_Influence.TemperApply then AI_Influence.AdjustTrust(card, math.min(0, AI_Influence.ToneTrustDelta(text))) end
        local tier = AI_Influence.TrustTier(card.trust)
        ctx._T.tier = tier   -- #912 P2b each read reaches the turn right where it is made
    end),
    PR("rel.trust"),
    PS("the bond (doc 06)", function(T, turn)
        local ctx, card, text, token = T.ctx, T.card, T.text, T.token
        local log = plog
        -- doc 06: personal bond + faction culture colour the warmth (distinct from trust).
        local btier = AI_Influence.BondTier(card.bond)
        -- CLAUDE COMPANION-1 (#265, #263; live 1188: all 186 people in the save were "a stranger", told to "stay transactional and
        -- volunteer nothing personal" - the commander's own captains and a named friend included). The commander's own crew are
        -- never strangers to them, and a named companion is at least a friendly contact. card.bond is not changed: the tiers
        -- that unlock real things (confidant, deeply bonded, a pact) are still earned
        local _floor = (AI_Influence.IsOwnCrew and AI_Influence.IsOwnCrew(ctx)) and 1 or 0
        local _cf = AI_Influence.CompanionBondFloor and AI_Influence.CompanionBondFloor(token) or 0
        if _cf > _floor then _floor = _cf end
        if btier < _floor then
            log("BOND floor: earned tier " .. btier .. " read as " .. _floor .. (_cf > 0 and " (named companion)" or " (own crew)"))
            btier = _floor
        end
        -- END CLAUDE COMPANION-1
        ctx._T.btier = btier
    end),
    PR("rel.bond"), PR("rel.bond_gate"), PR("rel.pact"),
    PS("who may know what: access, clearance, the news (#290, CL1, CL2, #212)", function(T, turn)
        local ctx, card, text, token = T.ctx, T.card, T.text, T.token
        local log = plog
        -- #212: recent world events ride every prompt (serverless event awareness, zero extra calls)
        -- #214: gated by viewer location — crises are local knowledge, diplomacy is galaxy-common
        -- #290 S1: compute this NPC's role+seniority access profile; thread the REAL faction id + domain
        -- + tier into the viewer as NEW fields (S2's gate consumes them). The gate still keys on the
        -- display-name viewer.faction for now, so behaviour is unchanged until S2 flips it.
        -- D14 what he may know is his POST's: an acting seat above his rank widens it as that rank (AccessProfile's rank signal)
        local accDomain, accTier = AI_Influence.AccessProfile(ctx.role, ctx.skill, ctx.fleetcmd, ctx.issub, (AI_Influence.RankPostKey
            and AI_Influence.ResolveNpcToken and AI_Influence.RankPostKey(AI_Influence.ResolveNpcToken(ctx), card and card.rank)) or (card and card.rank))
        if npcIsOwned(ctx) and AI_Influence.RankCivilianForContext and AI_Influence.RankCivilianForContext(ctx) then accDomain, accTier = "logistics", "low" end
        -- CL1 his HELD security clearance (aic_clearance.lua): granted with his post, so the same tier - unless it is suspended or
        -- revoked. The post's own tier stays on ctx for the briefing line (ctx, not a local: this closure is near its limit).
        ctx._postTier = accTier
        -- CL2 the commander's own words grant (or, with a security officer screening, open the screening) - before access is read
        if AI_Influence.ClearanceFromWords then pcall(AI_Influence.ClearanceFromWords, card, text, tostring(ctx.faction_id or ""), { tok = token, nm = tostring(ctx.target or "") }, accTier) end
        accTier = (AI_Influence.ClearanceTier and AI_Influence.ClearanceTier(card, accTier, tostring(ctx.faction_id or ""), { tok = token, nm = tostring(ctx.target or "") }, ctx.role)) or accTier
        local viewerFac = tostring(ctx.faction_id or "")
        log("AIC ACCESS faction_id=" .. viewerFac .. " role=" .. tostring(ctx.role or "") .. " skill=" .. tostring(ctx.skill or "") .. " fleet=" .. tostring(ctx.fleetcmd or "0") .. " sub=" .. tostring(ctx.issub or "0") .. " rank=" .. tostring(card and card.rank or "none") .. " domain=" .. accDomain .. " tier=" .. accTier)
        local evLines, evReps, evRepEv = AI_Influence.WorldEventLines(AI_Influence._worldEvents, 5,
            { psector = ctx.psector, role = tostring(ctx.role or ""), faction = tostring(ctx.faction or ""),
              faction_id = viewerFac, domain = accDomain, tier = accTier }, AI_Influence.TruthReports and AI_Influence.TruthReports(),
            AI_Influence.PromptWhy("news.galactic"))   -- #912 P2b which events went in, and why the rest did not (nil when the record is OFF)
        -- #912 P2b what this turn read, for the renders that carry it (on the turn: this closure is near its local limit)
        ctx._T.viewerFac, ctx._T.accTier = viewerFac, accTier
        ctx._T.evLines, ctx._T.evReps, ctx._T.evRepEv = evLines, evReps, evRepEv
        ctx._T.accDomain = accDomain   -- #912 C1 for the insider secrets below
    end),
    -- #290 S2/S3: insider SECRETS this NPC could know, gated by involvement+domain+seniority+participation,
    -- surfaced UNDER a disclosure rule - knowing is NOT sharing (Ken decision 1). The LLM decides by
    -- loyalty/trust whether to reveal, deflect, charge, or lie; it must NEVER auto-dump a secret.
    -- CL1 his clearance, said once, for whoever holds a classified one (aic_clearance.lua ClearanceLine)
    PR("news.galactic"), PR("realm.service"), PR("realm.rivals"), PR("realm.veteran"), PR("realm.reinforce"), PR("role.clearance"),
    PR("world.secrets"),   -- CLAUDE SETUP-1 slice 5 (291, live 290): after the access step above - it reads T.viewerFac and T.accTier
    PS("insider secrets this person could know (#290 S2/S3, #311)", function(T, turn)
        local ctx, card, text, token = T.ctx, T.card, T.text, T.token
        local log = plog
        local viewerFac, accDomain, accTier = ctx._T.viewerFac, ctx._T.accDomain, ctx._T.accTier
        local secLines = AI_Influence.InsiderSecrets(AI_Influence._worldEvents,
            { faction_id = viewerFac, domain = accDomain, tier = accTier,
              psector = tostring(ctx.psector or "") }, 4)   -- #311 presence grant
        ctx._T.secLines = secLines
    end),
    PR("intel.confidential"), PR("rule.intel_grounding"),
    PS("the facts he holds: relevant first when recall ran (#226)", function(T, turn)
        local ctx, card, text, token = T.ctx, T.card, T.text, T.token
        local log = plog
        local tier, relevantFacts = ctx._T.tier, turn.relevantFacts
        -- top-K facts ride the prompt: #226 RELEVANT-first when recall ran, weight order otherwise
        local promptFacts = relevantFacts or AI_Influence.VisibleFacts(card, tier, 8)
        -- CLAUDE MEMORY-KEEP-1 #271 (AGENT-WAYS hook, aic_bondcore.lua; review NOTE on GitHub #271): what you two share comes
        -- along whatever recall chose - an ABSTAINED recall left a friend with no memory of the Commander at all
        if AI_Influence.BondCoreMerge then promptFacts = AI_Influence.BondCoreMerge(card, tier, promptFacts) end
        -- END CLAUDE MEMORY-KEEP-1
        -- CLAUDE MEMORY-QUALITY-1 #272 slice 3 (aic_dutylog.lua): his reports are briefed as duty, apart from what he remembers
        -- of the commander - live 1188 six of seven memories were order-log and SITREP text. The places they gave up are refilled
        ctx._T.dutyFacts = nil
        if AI_Influence.DutyBrief and type(promptFacts) == "table" then
            promptFacts, ctx._T.dutyFacts = AI_Influence.DutyBrief(card, promptFacts, relevantFacts ~= nil,
                function(k) return AI_Influence.VisibleFacts(card, tier, k) end)
        end
        -- END CLAUDE MEMORY-QUALITY-1
        if AI_Influence.CourierWithRecentConsultFacts and type(promptFacts) == "table" then
            promptFacts = AI_Influence.CourierWithRecentConsultFacts(card, promptFacts)
        end
        ctx._T.promptFacts, ctx._T.relevantFacts = promptFacts, relevantFacts
    end),
    -- #912 P2b the output contract, the obligations, the captain's orders and the late blocks are RENDERED (aic_providers.lua,
    -- group 6); the tests that decide who gets them, the manual-by-need hook and freshSession stay here
    PR("situation.current"),
    PR("memory.player"), PR("memory.duty"), PR("output.json"), PR("contract.diplomacy"), PR("output.mint_persona"), PR("output.mint_history"),
    PS("a fresh session", function(T, turn)
        local ctx, card, text, token = T.ctx, T.card, T.text, T.token
        local log = plog
        local freshSession = (AI_Influence._session == nil or AI_Influence._session.token ~= token)
        ctx._T.freshSession = freshSession
    end),
    PR("obligation.grievance"), PR("obligation.debt"),
    PG("the captain's contracts", ownCaptainAboard, "not one of your own captains aboard his ship", {
        PR("contract.issue_orders"), PR("contract.refuse"), PR("contract.captain"),
    }),
    -- #912 P5a the captain's manual by need: what every turn needs, and each family's part when the turn needs it (aic_contracts.lua)
    PX("the captain's manual by need, or by meaning (#912 P5a, R3)", function(T, sys)
        local ctx, card, text, token = T.ctx, T.card, T.text, T.token
        local log = plog
        if AI_Influence.ManualByNeed then sys = AI_Influence.ManualByNeed(sys, ctx, text) end
        return sys
    end),
    PR("contract.partnership", function(T) return AI_Influence.CommitmentAllowed(T.btier) and not AI_Influence.HasCommitment(T.card) end,
        "no partnership to offer (the bond, or one already made)"),
    PS("the access tier, for the late blocks", function(T, turn)
        local ctx, card, text, token = T.ctx, T.card, T.text, T.token
        local log = plog
        local accTier = ctx._T.accTier
        ctx._T.accTier = accTier
        ctx._surrenderBlock = (AI_Influence.SurrenderPromptBlock and AI_Influence.SurrenderPromptBlock(ctx, card, text, token, T.opts)) or ""
    end),
    PS("declared law (TRAFFIC-CONTROL-1 S1a)", function(T, turn)
        local ctx, card, text, token = T.ctx, T.card, T.text, T.token
        if AI_Influence.LawsPromptBlock then
            local _lb = AI_Influence.LawsPromptBlock(ctx, card, text, token)
            if _lb and _lb ~= "" then ctx._govBlock = (ctx._govBlock or "") .. _lb end
        end
    end),
    PS("traffic intercept (TRAFFIC-CONTROL-1 S1b)", function(T, turn)
        local ctx, card, text, token = T.ctx, T.card, T.text, T.token
        if AI_Influence.TrafficPromptBlock then
            local _tb = AI_Influence.TrafficPromptBlock(ctx, card, text, token)
            if _tb and _tb ~= "" then ctx._govBlock = (ctx._govBlock or "") .. _tb end
        end
    end),
    PS("traffic encounter cut-in (TRAFFIC-CONTROL-1 S1c)", function(T, turn)
        local ctx, card, text, token = T.ctx, T.card, T.text, T.token
        if AI_Influence.EncounterPromptBlock then
            local _eb = AI_Influence.EncounterPromptBlock(ctx, card, text, token)
            if _eb and _eb ~= "" then ctx._govBlock = (ctx._govBlock or "") .. _eb end
        end
    end),
    PS("escort charter (SPEC-ESCORT-CHARTER-1 S2)", function(T, turn)
        local ctx, card, text, token = T.ctx, T.card, T.text, T.token
        if AI_Influence.EscortPromptBlock then
            local _ecb = AI_Influence.EscortPromptBlock(ctx, card, text, token)
            if _ecb and _ecb ~= "" then ctx._govBlock = (ctx._govBlock or "") .. _ecb end
        end
    end),
    PS("safe passage (SPEC-SAFE-PASSAGE-PACTS-1 S2)", function(T, turn)
        local ctx, card, text, token = T.ctx, T.card, T.text, T.token
        if AI_Influence.SafePassPromptBlock then
            local _spb = AI_Influence.SafePassPromptBlock(ctx, card, text, token)
            if _spb and _spb ~= "" then ctx._govBlock = (ctx._govBlock or "") .. _spb end
        end
    end),
    PS("survey broker (SPEC-SURVEY-BROKER-1 #193)", function(T, turn)
        local ctx, card, text, token = T.ctx, T.card, T.text, T.token
        if AI_Influence.SurveyPromptBlock then
            local _svb = AI_Influence.SurveyPromptBlock(ctx, card, text, token)
            if _svb and _svb ~= "" then ctx._govBlock = (ctx._govBlock or "") .. _svb end
        end
    end),
    PS("governor station care (SPEC-GOV-ACT-1)", function(T, turn)
        local ctx, token = T.ctx, T.token
        if AI_Influence.GovActConversationBlock then
            local _gab = AI_Influence.GovActConversationBlock(token, ctx)
            if _gab and _gab ~= "" then ctx._govBlock = (ctx._govBlock or "") .. _gab end
        end
    end),
    PR("history.recalled"), PR("realm.known"), PR("aid.turn"), PR("warneed.turn"), PR("gov.block"),
    -- J: the conversation - his turns, then the player's line with the receipts and notes that ride on it
    PM("the messages", function(T, sys, turn)
        local ctx, card, text, token = T.ctx, T.card, T.text, T.token
        local log = plog
        local messages = { { role = "system", content = sys } }
        for _, t in ipairs(card.turns) do
            messages[#messages + 1] = { role = t.role, content = t.text }
        end
        -- #569d the receipts that bear on THIS line ride on the player's message itself (API payload only - the stored
        -- transcript keeps the player's words). Live: with an ACCEPTED "bought 50 Energy Cells at ... KDJ-286" receipt in
        -- the system prompt, gpt-oss-120b still answered "no transaction recorded" from eight turns of its own claims.
        local _rcpt = (ctx.role == "captain" or ctx.role == "manager") and AI_Influence.ReceiptsFor
            and AI_Influence.ReceiptsFor(ctx.outc, text, ctx.outage) or {} -- CODEX HIST-RECEIPT-740: preserve set ages
        -- #580c the engine's fleet line for each ship the player names joins the receipts on the same line
        if (ctx.role == "captain" or ctx.role == "manager") and AI_Influence.FleetFactsFor then
            local _ff = AI_Influence.FleetFactsFor(ctx.fleet, text)
            if #_ff > 0 then
                log("FLEETFACTS attached: " .. table.concat(_ff, " | "))
                for _, l in ipairs(_ff) do _rcpt[#_rcpt + 1] = "YOUR FLEET RIGHT NOW: " .. l end
            end
        end
        -- CLAUDE (Codex paused) 636 (live 2026-11-13, raw dump + replay probe636.py: "What became of the last orders I gave you?" ->
        -- "the go-to-sector order was cancelled ...; the ship never completed that transit", said in the sector she was sent to;
        -- with the corrected record alone she said "en route"): asked how her orders stand, her ship's place this moment rides on
        -- the question, and - when the record says she reached the sector she is in - that the move is done (the #569d method).
        if ctx.role == "captain" and npcIsOwned(ctx) and AI_Influence.OwnShipWhere and AI_Influence.AsksStatus and AI_Influence.AsksStatus(text)
           and not (AI_Influence.AsksWhere and AI_Influence.AsksWhere(text)) then
            local _sn, _ss = AI_Influence.OwnShipWhere(ctx)
            if _sn and _ss then
                local _dn = AI_Influence.OrderArrivedLine and AI_Influence.OrderArrivedLine(ctx.outc, ctx._oqr and ctx._oqr.idcode, _sn, _ss) or nil
                if _dn then _rcpt[#_rcpt + 1] = _dn end
                log("STATUS attached to the player's line: " .. _sn .. " in " .. _ss .. (_dn and " - her last move is done" or ""))
                _rcpt[#_rcpt + 1] = "YOUR OWN SHIP RIGHT NOW: " .. _sn .. " is in " .. _ss
                    .. " - the engine's position this moment. Answer with this sector; any earlier line of yours that says otherwise is out of date"
            end
        end
        -- batch139 WEAPON READINESS: actual equipment beside the current readiness/mission question.
        if AI_Influence.ArmamentPromptBlock and (ctx.role == "captain" or ctx.role == "manager") then
            local q=tostring(text or ""):lower()
            if q:find("weapon",1,true) or q:find("readiness",1,true) or q:find("combat",1,true) or q:find("mission",1,true) then
                local ready=AI_Influence.ArmamentPromptBlock(ctx)
                if ready~="" then _rcpt[#_rcpt+1]=ready end
            end
        end
        -- CLAUDE (Codex paused) 570, live 563-568 (the Admiral said "Argon Prime" four builds running, then hedged, with the right
        -- sector in his briefing and the position record under his replies): asked where he is, the engine's position of his own
        -- ship this moment rides on the question itself - the #569d method for a model that repeats its own claims
        if ctx.role == "captain" and npcIsOwned(ctx) and AI_Influence.OwnShipWhere and AI_Influence.AsksWhere and AI_Influence.AsksWhere(text) then
            local _wn, _ws = AI_Influence.OwnShipWhere(ctx)
            if _wn and _ws then
                log("POSITION attached to the player's line: " .. _wn .. " in " .. _ws)
                _rcpt[#_rcpt + 1] = "YOUR OWN SHIP RIGHT NOW: " .. _wn .. " is in " .. _ws
                    .. " - the engine's position this moment. Answer with this sector; any earlier line of yours that says otherwise is out of date"
            end
        end
        -- GEMINI SAYDO-ROOT-1 Part C: running native order + destination rides on the player's line (like POSITION)
        -- so a reversing order (e.g. MISSION hold while moving) or already-idle hold is read against live ship state.
        if ctx.role == "captain" and npcIsOwned(ctx) and ctx.myorder ~= nil and AI_Influence.RunningOrderLine then
            local quietRepair = AI_Influence.ConditionToldInTurns and AI_Influence.ConditionToldInTurns(card and card.turns, "repair")
                and not (AI_Influence.ConditionAsked and AI_Influence.ConditionAsked(text))
            local _ro = AI_Influence.RunningOrderLine(ctx, quietRepair and { quietRepair = true } or nil)
            if _ro and _ro ~= "" then
                log("RUNNING ORDER attached to the player's line: " .. _ro:sub(1, 140))
                _rcpt[#_rcpt + 1] = _ro
            end
        end
        -- CLAUDE (Codex paused) 578, live 577 (raw dump: Bolo Bo's briefing held "Callum Peterson was handed this mission ... gave 1
        -- order ... Deploying Helios as a picket" and he said "not yet assigned to any officer or vessel"; Keppel said a sector on
        -- his own list "does not appear on any of our charts"): the mission's record and the sector the Commander names ride on
        -- the question itself, for the Commander's own captains (aic_mandate.lua)
        if ctx.role == "captain" and npcIsOwned(ctx) then
            if AI_Influence.TrailFactsFor then
                local _tf = AI_Influence.TrailFactsFor(card.facts, text)
                if #_tf > 0 then log("MISSION RECORD attached to the player's line: " .. #_tf) end
                for _, l in ipairs(_tf) do _rcpt[#_rcpt + 1] = l end
            end
            -- CLAUDE (Codex paused) 588 RANK-STYLE-1 part 2 (live 587: "the order originated from me"): the order you gave over this
            -- officer's head rides on your line when the line names that officer (aic_bypass.lua)
            if AI_Influence.BypassFactsFor then
                local _bf = AI_Influence.BypassFactsFor(card.facts, text, nil, AI_Influence._corpsOfficersAll or AI_Influence._corpsOfficers)
                if #_bf > 0 then log("DIRECT ORDER attached to the player's line, first: " .. #_bf) end
                -- 589: FIRST on the line - read before a receipt that names a mission of this officer's own (live 588)
                for k = #_bf, 1, -1 do table.insert(_rcpt, 1, _bf[k]) end
            end
            -- CLAUDE (Codex paused) 597 (live 596, raw dump: the old refusal at ANOTHER station was the only trade fact on the line and
            -- the captain refused the Argon Wharf for "no cargo drones" nobody had checked): a capital ship with none aboard, given a
            -- trade line, gets the docks' own count for the station named now - FIRST on the line (aic_cargodrones.lua)
            -- CLAUDE (Codex paused) 604 (live 603, replayed): asked what a trade paid, the captain gets the account book's entries
            -- for her own ship's trades - first on the line, beating her earlier "payment not confirmed" (aic_account.lua)
            if AI_Influence.AcctPaidFactsFor and type(AI_Influence._ledger) == "table" then
                local _pf = AI_Influence.AcctPaidFactsFor(AI_Influence._ledger.rows, ctx.npc_shipid, ctx.npc_ship, text)
                if _pf then
                    log("ACCOUNT ENTRIES attached to the player's line, first: " .. _pf:sub(-170))
                    table.insert(_rcpt, 1, _pf)
                end
            end
            -- CLAUDE (Codex paused) 614 MARKET-READ-1 (live 598: "I have no live market data" with 16 live offers read for her
            -- ship): asked about buying, selling, prices or goods, the captain gets her trade computer's list for the sector she is
            -- in - stations you know only - first on the line (aic_market.lua)
            if AI_Influence.MarketFactsFor then
                local _mf = AI_Influence.MarketFactsFor(ctx, text)
                if _mf then
                    log("LOCAL MARKET attached to the player's line, first: " .. _mf:sub(1, 170))
                    table.insert(_rcpt, 1, _mf)
                end
            end
            if AI_Influence.DroneFactsFor then
                local _df = AI_Influence.DroneFactsFor(ctx, text, AI_Influence.ParseStations and AI_Influence.ParseStations(ctx.nsta) or {})
                if _df then
                    log("CARGO DRONES attached to the player's line, first: " .. _df:sub(1, 200))
                    table.insert(_rcpt, 1, _df)
                end
            end
            if AI_Influence.ChainTitlesFor then   -- 581 RANK-STYLE-1: how his officers are addressed, when the line asks about them
                local _ct = AI_Influence.ChainTitlesFor(ctx, text)
                if _ct then
                    log("TITLES attached to the player's line")
                    _rcpt[#_rcpt + 1] = _ct
                end
            end
            -- CLAUDE COMPANION-1 #261 (AGENT-WAYS hook, aic_shipmates.lua; live 1174/1175: she named her crew from the briefing yet
            -- twice said "not attached to any wing" - her own earlier line outvoted it): asked who is aboard or flies with her, or
            -- naming a shipmate, the engine's shipmates ride on the line, first (the #569d method)
            if AI_Influence.ShipmatesFactsFor then
                local _sm = AI_Influence.ShipmatesFactsFor(ctx, text)
                if _sm then
                    log("SHIPMATES attached to the player's line, first: " .. _sm:sub(1, 170))
                    table.insert(_rcpt, 1, _sm)
                end
            end
            -- #263: asked about a fight, what they went through with the Commander rides on the line, first (aic_deeds.lua)
            if AI_Influence.DeedFactsFor then
                local _dd = AI_Influence.DeedFactsFor(ctx, text, card)
                if _dd then
                    log("DEEDS attached to the player's line, first: " .. _dd:sub(1, 170))
                    table.insert(_rcpt, 1, _dd)
                end
            end
            -- END CLAUDE COMPANION-1 #261
            -- CLAUDE 654 FORCE-1 (AGENT-WAYS hook, aic_force.lua): asked about the fleet, an officer with officers seated under
            -- them reads the whole force that answers to them, not only their own formation
            if AI_Influence.ForceFactsFor then
                local _ff = AI_Influence.ForceFactsFor(ctx, text)
                if _ff then
                    log("FORCE attached to the player's line")
                    _rcpt[#_rcpt + 1] = _ff
                end
            end
            -- END CLAUDE 654 FORCE-1
            if AI_Influence.SectorFactsFor and AI_Influence.KnownSectors then
                local _sf = AI_Influence.SectorFactsFor(AI_Influence.KnownSectors(ctx), text)
                if _sf then
                    log("SECTOR attached to the player's line: " .. _sf:sub(1, 120))
                    _rcpt[#_rcpt + 1] = _sf
                end
            end
            -- GEMINI FIX-819 (#569d method): recent answered radio consultation rides directly on the player's line
            if AI_Influence.CourierConsultReplyLine then
                local _cr = AI_Influence.CourierConsultReplyLine(card, text, ctx)
                if _cr then
                    log("CONSULT REPLY attached to the player's line: " .. _cr:sub(1, 160))
                    table.insert(_rcpt, 1, _cr)
                end
            end
            -- GEMINI FIX-829: while a reachable adrift pilot exists, attach a short ADRIFT line (pilot, suit, sector, hostiles, offered craft)
            if AI_Influence.MiaAdriftPlayerLine then
                local _ad = AI_Influence.MiaAdriftPlayerLine(ctx)
                if _ad then
                    log("ADRIFT attached to the player's line: " .. _ad:sub(1, 160))
                    table.insert(_rcpt, 1, _ad)
                end
            end
        end
        -- #577b a claim that his mission is done meets his own open plan, on the same line
        local _cc = (ctx.role == "captain" or ctx.role == "manager") and AI_Influence.ClaimCheck
            and AI_Influence.ClaimCheck(text, ctx.plan) or nil
        -- CODEX HIST-RECEIPT-740: both branches keep past outcomes distinct from current facts.
        if _cc then
            log("CLAIMCHECK attached: the player claimed completion; the plan is open")
            messages[#messages + 1] = { role = "user", content = text .. "\n\n" .. _cc
                .. (#_rcpt > 0 and ("\n[REPORTS FROM YOUR SHIPS - past outcomes are not standing rules; use current facts for a new request: " .. table.concat(_rcpt, " | ") .. "]") or "") }
        elseif #_rcpt > 0 then
            log("RECEIPTS attached to the player's line: " .. #_rcpt)
            messages[#messages + 1] = { role = "user", content = text .. "\n\n[REPORTS FROM YOUR SHIPS on what I am asking about - past outcomes are not standing rules;"
                .. " use current facts for a new request: " .. table.concat(_rcpt, " | ") .. "]" }
        else
            messages[#messages + 1] = { role = "user", content = text }
        end
        -- CLAUDE (Codex paused) 621 (live 2026-11-13: "Refer this to the Admiral ..." answered with a promise and no order): a
        -- matter sent to someone is an errand - said right after his words, before the reports (aic_courier.lua CourierErrandLine)
        if AI_Influence.CourierErrandLine then
            local _el = AI_Influence.CourierErrandLine(text, ctx)
            local _um = messages[#messages]
            if _el and type(_um.content) == "string" and _um.content:sub(1, #text) == text then
                _um.content = text .. _el .. _um.content:sub(#text + 1)
                log("ERRAND attached to the player's line:" .. _el:sub(1, 150))
            end
        end
        -- CLAUDE COMPANION-1 SPEC-COMPANION-SHAPE-1 (#265, live 1188) hook: a named companion's cue, right after the commander's words
        if AI_Influence.CompanionLineFor then
            local _cl = AI_Influence.CompanionLineFor(token)
            local _um = messages[#messages]
            if _cl and type(_um.content) == "string" and _um.content:sub(1, #text) == text then
                _um.content = text .. _cl .. _um.content:sub(#text + 1)
                log("COMPANION cue attached to the player's line")
            end
        end
        -- END CLAUDE COMPANION-SHAPE-1
        -- CLAUDE SPEC-ROMANCE-1 (#274) hook: asked to be theirs or to marry, their heart's answer rides right after the commander's words
        if AI_Influence.RomanceLineFor then
            local _rl = AI_Influence.RomanceLineFor(token, text, ctx, card)
            local _um = messages[#messages]
            if _rl and type(_um.content) == "string" and _um.content:sub(1, #text) == text then
                _um.content = text .. _rl .. _um.content:sub(#text + 1)
                log("ROMANCE answer attached to the player's line")
            end
        end
        -- END CLAUDE SPEC-ROMANCE-1
        -- #912 Phase 1 the player's line: his words, then the receipts and notes that ride on it (aic_compiler.lua PromptMarkUser)
        if ctx._govStationLine then
            messages[#messages].content = messages[#messages].content .. "\n" .. ctx._govStationLine
            log("GOV STATION readings attached to the player's line")
        end
        if type(ctx._T) == "table" then ctx._T.msgs = messages end   -- CLAUDE #215 (1163/1164): the officer's own earlier lines
        AI_Influence.PromptMarkUser("turn.player", "")
        AI_Influence.PromptMarkUser("turn.receipts", text)
        messages[#messages].content = AI_Influence.RenderUser("turn.temper_note", messages[#messages].content, ctx._T)
        messages[#messages].content = AI_Influence.RenderUser("turn.cite_note", messages[#messages].content, ctx._T)
        messages[#messages].content = AI_Influence.RenderUser("turn.dice_note", messages[#messages].content, ctx._T)
        messages[#messages].content = AI_Influence.RenderUser("turn.order_now", messages[#messages].content, ctx._T)
        -- #912 S2e the bluff roll's outcome rides on the player's line, as the dice verdict does: floor model 2026-10-28, 11 rolled
        -- bluffs - in the system prompt 3 were played, on this line all 11 (aic_truthclass.lua BluffUserNote)
        messages[#messages].content = AI_Influence.RenderUser("turn.bluff_note", messages[#messages].content, ctx._T)
        -- GH #130 asked his own crew for a price: the fact that they never charge him rides on his line too
        messages[#messages].content = AI_Influence.RenderUser("turn.price_note", messages[#messages].content, ctx._T)
        -- #199 his doctrine on record rides on the line too, when doctrine is the topic and a lesson did not take
        messages[#messages].content = AI_Influence.RenderUser("turn.doctrine_note", messages[#messages].content, ctx._T)
        -- batch101: short report codes and the immediate handover contract ride beside this line, after its dice.
        messages[#messages].content = AI_Influence.RenderUser("turn.report_note", messages[#messages].content, ctx._T)
        messages[#messages].content = AI_Influence.RenderUser("turn.personal_note", messages[#messages].content, ctx._T)   -- CLAUDE PERSONAL-1
        return messages
    end),
}

log("aic_providers.lua loaded (" .. n .. " providers render)")
