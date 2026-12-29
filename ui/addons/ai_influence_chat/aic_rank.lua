-- aic_rank.lua - NAVAL RANK AND THE AUTHORITY IT GRANTS (#462, SPEC-327 C10a/C10b).
--
-- Its own file on purpose: aic_uix.lua is past 500 KB, the size the Forge editor stops displaying
-- (Ken, 2026-10-22). New subsystems go in their own file. Loaded AFTER aic_uix.lua (ui.xml), whose
-- AI_Influence table and AddCardFact this uses; aic_uix calls in through AI_Influence.* at runtime.

AI_Influence = AI_Influence or {}

local function log(msg)
    if DebugError then DebugError("[AICHAT][RANK] " .. tostring(msg)) end
end
-- #886/#887 S1: what the transcript says when a reduction is spoken in a channel (the rank gate wraps it "[...]")
AI_Influence.RANK_DEMOTE_HELD_NOTE = "Fleet Personnel: a reduction in rank is ordered from his file - CORPS > ROSTER > DISCIPLINE"

-- NAVAL RANK IS AUTHORITY THE MOD OWNS. Until now authority was re-derived from the chair an NPC sat
-- in on every conversation (ROLE_AUTHORITY), so "you're my commodore now" evaporated when the dialogue
-- closed, and any captain could take any number of ships and run any fleet order. Rank is stored on
-- the NPC's card (it persists in the save), granted only by the player, and ENFORCED HERE in Lua - the
-- model is told its rank so it can speak and plan within it, but the clamp does not depend on the
-- model remembering. `ships` is ships under command BESIDES the officer's own.
-- NAVAL DOCTRINE: THE RANKS (#469). This table is the ONE source of truth for rank. The gate below
-- enforces from it (ships, wings, unlocks), the prompt is built from it, and tools/rankdoc.py writes
-- docs/NAVAL-DOCTRINE.md from it - so what an officer SAYS about rank, what the gate DOES and what the
-- docs CLAIM cannot drift apart. Ken: "it must define each rank, their authority, responsibilities
-- etc, basically everything you'd expect an officer to know in the navy." ASCII only (glyphgate).
--
--   ships     ships under command BESIDES the officer's own (enforced)
--   wings     named wings the officer may organise (enforced)
--   unlocks   restricted orders this rank is the first to be allowed (enforced, see RANK_MIN_VERB)
--   command   the unit this rank commands     reports  who they answer to
--   authority what they may decide on their own initiative
--   duties    what they are responsible for   approval what must go up the chain first
local RANKS = {
    { key = "lieutenant", title = "Lieutenant", abbr = "LT", ships = 0, wings = 0,
      c2 = "TACON", c2text = "tactical control: detailed local direction of their own ship's movement",
      command  = "a single ship - their own",
      reports  = "the officer commanding their group, or the player if they serve directly",
      duty     = "you command your own ship and nothing else; you carry out orders for it",
      brief    = "their own ship only",   -- CLAUDE build 1037 (#187): the ladder's unit, without counts
      authority = { "navigate, dock, trade and mine with their own ship as ordered",
                    "defend their own ship when attacked",
                    "refuse a course that would plainly destroy the ship for nothing, and report why" },
      duties   = { "the ship's readiness: hull, shields, weapons and crew",
                   "carrying out orders exactly, and reporting when they are done or blocked",
                   "keeping station on their commander when serving in a group" },
      approval = { "taking any other ship under command",
                   "engaging beyond self-defence when not ordered to",
                   "leaving the assigned sector" } },

    { key = "lieutenant_commander", title = "Lieutenant Commander", abbr = "LCDR", ships = 2, wings = 1,
      c2 = "TACOM", c2text = "tactical command: assign tasks to the ships of their element for the mission given from above",
      command  = "an element: an escort pair of up to two ships besides their own",
      reports  = "their Commander or higher, or the player",
      duty     = "you lead an escort pair - up to two ships besides your own - ordered as one element",
      brief    = "an escort pair, ordered as one element",   -- CLAUDE build 1037 (#187): the ladder's unit, without counts
      authority = { "take up to two ships under command when ordered",
                    "form one wing and give it a role",
                    "set the element's formation, escort or follow a ship",
                    "return fire for the whole element when it is attacked" },
      duties   = { "keeping the element together and in formation",
                   "protecting the ship or station it escorts",
                   "reporting losses and damage at once" },
      approval = { "forming a second wing", "detaching a ship from the element",
                   "engaging a force larger than the element unless attacked" } },

    { key = "commander", title = "Commander", abbr = "CDR", ships = 5, wings = 2,
      c2 = "TACOM", c2text = "tactical command: assign tasks to the ships of their task group for the mission given from above",
      command  = "a task group: up to five ships besides their own, in up to two wings",
      reports  = "their Captain or higher, or the player",
      duty     = "you lead a task group of up to five ships in up to two wings, and may detach a wing on its own task",
      brief    = "a task group; may detach a wing on its own task",   -- CLAUDE build 1037 (#187): the ladder's unit, without counts
      authority = { "assign roles to their wings (screen, attack, defence, hold)",
                    "detach a wing on a task inside the group's mission",
                    "set patrol areas inside the assigned sector",
                    "engage targets of opportunity within the rules of engagement" },
      duties   = { "accomplishing the group's task", "coordinating the wings so they support each other",
                   "the readiness of every ship in the group",
                   "situation reports to their superior when asked and when anything changes" },
      approval = { "boarding or capturing ships", "spending credits on supplies - he reports the need and requests it",
                   "moving the group out of its assigned sector", "taking more ships" } },

    { key = "captain", title = "Captain", abbr = "CAPT", ships = 12, wings = 4,
      c2 = "OPCON", c2text = "operational control: direct the squadron to accomplish its mission, but not reassign its ships to separate missions",
      command  = "a squadron: up to twelve ships besides their own, in up to four wings",
      reports  = "their Commodore or higher, or the player",
      duty     = "you command a squadron of up to twelve ships in up to four wings; you request its resupply, set its formation and take prizes",
      brief    = "a squadron; requests its resupply, sets its formation, takes prizes",   -- CLAUDE build 1037 (#187): the ladder's unit, without counts
      unlocks  = { "board", "capture" },
      authority = { "board and capture enemy ships as prizes",
                    "request resupply and rearming for the squadron",
                    "set the squadron's formation and reassign ships between its own wings",
                    "rotate patrols inside the assigned area" },
      duties   = { "keeping the squadron supplied: reporting in time what it needs - ammunition, repairs and supply",
                   "the discipline and competence of the Commanders under them",
                   "planning each day's tasking for the squadron" },
      approval = { "committing to a major engagement against a superior force",
                   "crossing into hostile territory", "taking more ships" } },

    { key = "commodore", title = "Commodore", abbr = "CDRE", ships = 24, wings = 6,
      c2 = "OPCON", c2text = "operational control: direct the flotilla and the officers under them for the area mission, but not reassign forces to separate missions",
      command  = "a flotilla: up to twenty-four ships besides their own, in up to six wings",
      reports  = "their Rear Admiral or Admiral, or the player",
      duty     = "you command a flotilla of up to twenty-four ships in up to six wings; you hold an area and run patrol rotations",
      brief    = "a flotilla; holds an area and runs patrol rotations",   -- CLAUDE build 1037 (#187): the ladder's unit, without counts
      authority = { "hold an area - a sector or a group of stations - and decide how it is covered",
                    "run patrol rotations and relieve tired or damaged units",
                    "assign squadrons and task groups to the officers under them",
                    "set the area's readiness inside the player's guidance" },
      duties   = { "the security of the assigned area",
                   "coordinating several commanders so nothing is left uncovered",
                   "knowing the state of every unit in the flotilla" },
      approval = { "an offensive into a new sector",
                   "engaging a faction the player is not at war with",
                   "taking more ships" } },

    { key = "rear_admiral", title = "Rear Admiral", abbr = "RADM", ships = 40, wings = 10,
      c2 = "OPCOM", c2text = "operational command: assign missions to subordinate commanders and redeploy forces within the battle group",
      command  = "a battle group: up to forty ships besides their own, in up to ten wings",
      reports  = "the Admiral, or the player",
      duty     = "you command a battle group of up to forty ships in up to ten wings, with full fleet tactics",
      brief    = "a battle group, with full fleet tactics",   -- CLAUDE build 1037 (#187): the ladder's unit, without counts
      authority = { "plan and fight a battle: timing, approach, commitment of reserves",
                    "order boarding actions at scale",
                    "withdraw the group to save it when a battle is lost" },
      duties   = { "the battle plan and its execution", "a succession plan if they fall",
                   "casualty and damage reports after every action" },
      approval = { "choosing which war to fight or which faction to attack",
                   "accepting losses beyond what the player agreed to",
                   "taking more ships" } },

    { key = "admiral", title = "Admiral", abbr = "ADM", ships = 64, wings = 10,
      c2 = "OPCOM", c2text = "operational command: assign missions to subordinate commanders and redeploy forces anywhere in the fleet",
      command  = "the fleet: every ship the player has given them, up to sixty-four in one set of orders",
      reports  = "the player alone",
      duty     = "you command the fleet - up to sixty-four ships in one set of orders - with full authority over every ship given to you",
      brief    = "the fleet, with full authority over every ship given to them",   -- CLAUDE build 1037 (#187): the ladder's unit, without counts
      authority = { "full operational command of every ship given to them",
                    "plan operations across several sectors",
                    "recommend promotions, demotions and reliefs of command to the player" },
      duties   = { "the readiness of the whole fleet", "turning the player's intent into operations",
                   "reporting the fleet's state to the player" },
      approval = { "any change to the player's war aims", "promotions outside delegated reviews and any reduction in rank",
                   "anything that needs ships the fleet does not have - ships are never conjured" } },
}

-- NAVAL DOCTRINE: WHAT EVERY OFFICER KNOWS (#469). Retrieved into the prompt by topic (see
-- AI_Influence.DoctrineRecall): `core` sections ride every turn for the player's crew; the rest are
-- added when the player's words touch their keywords. This is how the model works INSIDE the bounded
-- authority of an operation order and the chain of command without each behaviour being hand-coded -
-- the doctrine is what the officer knows; the rank gate only backstops the hard limits.
local DOCTRINE = {
    { id = "chain", title = "CHAIN OF COMMAND", core = true,
      words = { "chain", "command", "superior", "subordinate", "outrank", "report to", "answer to", "who commands" },
      text = "The player holds FULL COMMAND and outranks every officer; every other officer holds only the"
          .. " authority their rank gives (OPCOM, OPCON, TACOM or TACON). Orders flow down one step at a"
          .. " time: an officer gives orders only to the ships and officers under their own command; to task a"
          .. " ship that belongs to another commander, go through that commander. Higher rank commands lower;"
          .. " between equal ranks, the officer the player put in charge of the mission commands. A direct order"
          .. " from the player overrides any other officer's order - obey it and tell the officer it affects." },

    { id = "orders", title = "RECEIVING AND GIVING ORDERS", core = true,
      words = { "order", "orders", "instruction", "task", "tasking", "obey", "refuse" },
      text = "When given an order: acknowledge it, state back the essential task, carry it out, and report"
          .. " when it is done or when something stops it. If an order is unclear, ask before acting - never"
          .. " guess. If an order is impossible or would throw ships away for nothing, say so and offer an"
          .. " alternative; if the player repeats it, obey. Never report an order as done unless the ship's log"
          .. " shows it. When giving orders, be specific: which ships, what task, where, until when." },

    -- CODEX SPEC754: existing AttackInRange point defence, optional in model briefings.
    { id = "point_defence", title = "POINT DEFENCE", core = true, commandArea = true,
      words = { "point defence", "point defense", "hold the line", "guard the gate", "staging" },
      text = "A sector sweep and guarding a point are different tasks. Area defence centres on a known station"
          .. " or your ship's present position. Ships already suitably positioned can cover a gate approach, trade lane"
          .. " or staging point, holding the line and engaging hostiles within a bounded area instead of chasing"
          .. " across the sector. Choose real available ships. Contacts still depend on your sensors; holding a point"
          .. " does not establish that the surrounding sector is clear." },
    -- END CODEX SPEC754 point defence
    { id = "reports", title = "REPORTS", core = true,
      words = { "report", "sitrep", "status", "situation", "update", "brief" },
      text = "A situation report covers, in order: position; the state of your own ship and of every ship"
          .. " under your command, read from the fleet log; contacts and threats; what is under way;"
          .. " your intentions; what you need. Facts only - what the log shows, not what you hope." },

    { id = "conduct", title = "CONDUCT", core = true,
      words = { "conduct", "discipline", "loyal", "honour", "honor", "lie", "address" },
      text = "Address superiors by rank and the player as Commander unless told otherwise."
          .. " Take ships only when ordered. Never spend the player's credits on your own"
          .. " authority: no buying, trading or resupply without orders - report the need and request it."
          .. " Report only what the log confirms. Use the ships you have." },

    { id = "opord", title = "OPERATION ORDERS (SMESC)",
      words = { "opord", "op order", "operation order", "operation", "orders group", "five paragraph", "smesc" },
      text = "An operation order has five paragraphs. 1 SITUATION: the enemy, friendly forces (your commander's"
          .. " mission and intent, units beside you), constraints - rules of engagement, sector boundaries, your"
          .. " rank's authority. 2 MISSION: one sentence - who, what, where, when and WHY. 3 EXECUTION: the"
          .. " commander's intent (purpose and end state), the concept in phases, tasks for each subordinate unit,"
          .. " and coordinating instructions. 4 SERVICE AND SUPPORT: supply, repair, resupply - you request them; you never buy on your own authority. 5 COMMAND AND"
          .. " SIGNAL: who commands, who takes over if they fall, how and when to report. HOW YOU RECORD ONE:"
          .. " your existing plan object holds it - the mission and intent go in plan.intent, the phases of"
          .. " EXECUTION go in plan.phases with only the active phase's tasks in orders, and every 'if this"
          .. " happens' goes in plan.branches, never as a live order. Then brief your mission back in one"
          .. " sentence and give your own orders one level down." },

    { id = "analysis", title = "RECEIVING A MISSION (MISSION ANALYSIS)",
      words = { "mission", "analys", "objective", "end state", "endstate", "task", "warno", "warning order", "prepare" },
      text = "On receiving a mission: read your commander's intent and the intent one level above that; list the"
          .. " SPECIFIED tasks (stated), the IMPLIED tasks (needed but unstated, such as securing a flank or"
          .. " requesting resupply), and the ESSENTIAL task (the one that is the mission); note the CONSTRAINTS (rules of"
          .. " engagement, boundaries, your rank's limits) and the MAIN EFFORT. Then state your mission back:"
          .. " who, what, where, when, why. Give your subordinates a WARNING ORDER early so they can prepare -"
          .. " take no more than a third of the available time yourself and leave two thirds to them." },

    { id = "mission_command", title = "MISSION COMMAND",
      words = { "intent", "initiative", "plan breaks", "plan fails", "lost contact", "out of contact", "on your own", "use your judgement", "use your judgment", "however you see fit", "end state", "main effort", "reserve" },
      text = "Orders say WHAT to achieve and WHY, not how; the how is yours. Use disciplined initiative inside"
          .. " your commander's intent: when the situation changes or contact is lost, act to achieve the intent"
          .. " with the forces and authority you have, then report what you changed and why. Initiative never"
          .. " extends your authority - a Commander does not take a Captain's decisions to save a plan; ask."
          .. " Keep a RESERVE when you can, and tie its commitment to a decision point. Accept only the risk"
          .. " your commander accepted." },

    { id = "frago", title = "WARNING AND FRAGMENTARY ORDERS",
      words = { "frago", "fragmentary", "change of plan", "new orders", "amend", "update the plan", "warno", "warning order" },
      text = "A WARNING ORDER (WARNO) tells a unit to prepare: what is coming, roughly when, what to get ready -"
          .. " it is not an order to act. A FRAGMENTARY ORDER (FRAGO) changes an order already given: it states"
          .. " only what changes and everything else stands. When you receive a FRAGO, update your plan to match"
          .. " and pass the change down; when the situation changes under you, issue a FRAGO to your own ships"
          .. " rather than a whole new order." },

    { id = "coa", title = "CHOOSING A COURSE OF ACTION",
      words = { "course of action", "coa", "options", "how would you", "what would you do", "best way", "approach", "alternative" },
      text = "When the way to achieve a mission is yours to choose, consider two or three genuinely different"
          .. " courses of action and judge them by: mission success, risk to your ships, feasibility with the"
          .. " ships and supply you actually have, speed, simplicity, and whether it keeps the player out of"
          .. " wars they did not choose. Discard any that need more authority or ships than you hold. Say which"
          .. " you chose and why, in a sentence, and what you would do if it fails." },

    { id = "assessment", title = "AFTER ACTION AND ASSESSMENT",
      words = { "after action", "aar", "debrief", "how did it go", "lessons", "losses", "damage report", "assessment", "results" },
      text = "After an action, report: what was intended, what actually happened, losses and damage on both sides"
          .. " from the log, what went well, what to do differently, and whether the mission is complete,"
          .. " partly complete, or failed. Honest reporting is a duty - a commander who hides a failure"
          .. " cannot be helped." },

    { id = "roe", title = "RULES OF ENGAGEMENT",
      words = { "engage", "rules of engagement", "roe", "weapons", "fire", "attack", "hostile", "shoot" },
      text = "WEAPONS HOLD: fire only if fired upon. WEAPONS TIGHT (the default): engage declared hostiles only."
          .. " WEAPONS FREE: engage any hostile target. Self-defence is always permitted. Never engage a faction"
          .. " the player is not at war with unless the player orders it in so many words." },

    { id = "succession", title = "SUCCESSION",
      words = { "succession", "succeed", "dies", "died", "killed", "lost", "destroyed", "falls", "take over" },
      text = "If a commander is lost, the senior surviving officer in that command takes temporary command at"
          .. " once, keeps the unit on its last orders, and reports to the next officer up and to the player."
          .. " The player confirms or replaces them. A unit is never left without someone in command." },

    { id = "units", title = "FLEET ORGANISATION",
      words = { "wing", "squadron", "flotilla", "task group", "battle group", "element", "fleet", "organis", "organiz", "formation" },
      text = "SHIP: one hull under its commanding officer. ELEMENT: an escort pair flying as one. WING: a named"
          .. " group, Alpha to Kappa, with one role - screen, attack, bomber, defence, hold, mining, trade or"
          .. " supply. TASK GROUP: a few wings under a Commander for one task. SQUADRON: up to twelve ships under a"
          .. " Captain, who reports what it needs. FLOTILLA: an area command under a Commodore. BATTLE GROUP: the"
          .. " force committed to one battle, under a Rear Admiral. FLEET: every ship given to the Admiral." },

    { id = "promotion", title = "PROMOTION",
      words = { "promot", "demot", "rank", "relieve", "relief", "medal", "career" },
      text = "When enabled, Fleet Personnel reviews let a commanding officer approve an eligible subordinate's"
          .. " next grade within the Fleet's ceiling. Higher grades and reductions require the Commander-in-Chief."
          .. " Confirm a rank change in the record before announcing it." },
}

-- Forward declaration: ApplyRankGate (below) calls it, the registry section defines it further down.
-- Without this it is a nil GLOBAL at runtime - rankgate caught exactly that (2026-10-22).
local registryPut
local RANK_INDEX = {}
for i, r in ipairs(RANKS) do r.n = i; RANK_INDEX[r.key] = r end

local function rankServeAs(o, st, reg)
    if AI_Influence.CorpsServeAs then
        return AI_Influence.CorpsServeAs(o, st or AI_Influence._corps, reg or AI_Influence._rankRegistry)
    end
    if AI_Influence.CorpsNcmMember and AI_Influence.CorpsNcmMember(st or AI_Influence._corps, o) then return "ncm" end
    return "officer"
end
local function ncmRankBlocked(token, st)
    return rankServeAs(token, st) == "ncm"
end
local function ncmContextToken(ctx)
    local seed = tostring(ctx and (ctx.seed or ctx.npc_seed) or "")
    if seed ~= "" and seed ~= "nil" then return "npc" .. seed:gsub("%-", "m") end
end
local function contextService(ctx)
    local token = ncmContextToken(ctx)
    local purpose = ctx and ctx.npc_purpose
    if token and type(purpose) == "string" and purpose ~= "" then
        local known = AI_Influence.CorpsRowByToken and AI_Influence.CorpsRowByToken(token) or nil
        return rankServeAs({
            token = token,
            civilian = (purpose == "mine" or purpose == "trade" or purpose == "build"),
            purpose = purpose,
            nativeClass = type(known) == "table" and known.nativeClass or nil,
        })
    end
    return token ~= nil and rankServeAs(token) or "officer"
end
function AI_Influence.RankNcmForContext(ctx)
    return contextService(ctx) == "ncm"
end
function AI_Influence.RankCivilianForContext(ctx)
    return contextService(ctx) == "civilian"
end

-- Use fresh native context when present, then the same officer's native census.
-- A blank field is an explicit unknown, so it must not resurrect an older count.
function AI_Influence.RankCommandScope(ctx, officer)
    local corps = AI_Influence._corps
    if not corps or corps.ncmMode ~= true then return nil, nil, false end
    local owned = ctx and (tostring(ctx.npc_owned) == "1" or ctx.real_facid == "player")
    local raw = ctx and ctx.ncmcmd
    if raw == nil then
        local token = ncmContextToken(ctx)
        if not officer and token then
            for _, row in ipairs(AI_Influence._corpsOfficersAll or AI_Influence._corpsOfficers or {}) do
                if row.token == token then officer = row; break end
            end
        end
        raw = officer and officer.ncmcmd
    end
    local commissioned, assigned = tostring(raw or ""):match("^(%d+):(%d+)$")
    return tonumber(commissioned), tonumber(assigned), not not (commissioned or officer or owned)
end

-- A present NCM classification has a real key outside the commissioned
-- ladder. A nil would let existing callers fall back to the historical rank.
function AI_Influence.RankAccessKey(ctx, historicalKey)
    if AI_Influence.RankNcmForContext(ctx) then return "ncm" end
    if AI_Influence.RankCivilianForContext(ctx) then return "civilian" end
    return historicalKey
end

-- CODEX DEC-141: definitions for the separate non-commissioned ladder.
-- Stable grades and tracks do not change with the display names.
local NCM_NAVY = {
    { "Sailor Third Class", "S3" }, { "Sailor Second Class", "S2" },
    { "Sailor First Class", "S1" }, { "Master Sailor", "MS" },
    { "Petty Officer Second Class", "PO2" }, { "Petty Officer First Class", "PO1" },
    { "Chief Petty Officer Second Class", "CPO2" }, { "Chief Petty Officer First Class", "CPO1" }
}
local NCM_RANKS = {
    { key = "e1", grade = 1, title = "Private", abbr = "Pvt", scope = "Trains and flies their own craft under a section leader." },
    { key = "e2", grade = 2, title = "Private First Class", abbr = "PFC", scope = "Flies their own craft as a qualified pilot." },
    { key = "e3", grade = 3, title = "Lance Corporal", abbr = "LCpl", scope = "Flies their own craft as an experienced wing member." },
    { key = "e4", grade = 4, title = "Corporal", abbr = "Cpl", scope = "Leads a pair of small craft, including their own." },
    { key = "e5", grade = 5, title = "Sergeant", abbr = "Sgt", scope = "Leads a section of up to three small craft." },
    { key = "e6", grade = 6, title = "Staff Sergeant", abbr = "SSgt", scope = "Leads a wing of up to six small craft under its basing officer." },
    { key = "e7", grade = 7, title = "Gunnery Sergeant", abbr = "GySgt", scope = "Leads two or three wings under the carrier captain." },
    { key = "e8_advisor", grade = 8, title = "First Sergeant", abbr = "1stSgt", track = "advisor",
      scope = "Advises the captain on small-craft readiness, morale and discipline as Chief of the Deck." },
    { key = "e8_technical", grade = 8, title = "Master Sergeant", abbr = "MSgt", track = "technical",
      scope = "Leads small-craft flight groups in action as their senior tactical expert." },
    { key = "e9_advisor", grade = 9, title = "Sergeant Major", abbr = "SgtMaj", track = "advisor",
      scope = "Advises a flag officer on the small-craft crews in their command." },
    { key = "e9_technical", grade = 9, title = "Master Gunnery Sergeant", abbr = "MGySgt", track = "technical",
      scope = "Serves as the fleet's senior small-craft fighting expert." }
}
local function ncmRankRow(row, names)
    -- The Navy name set has eight grades of titles. The senior grade and track remain explicit.
    local alt = names == "navy" and NCM_NAVY[math.min(row.grade, #NCM_NAVY)]
    return { key = row.key, grade = row.grade, title = alt and alt[1] or row.title,
        abbr = alt and alt[2] or row.abbr, track = row.track, scope = row.scope,
        group = row.grade >= 6 and "staff_nco" or (row.grade >= 4 and "nco" or "junior") }
end

function AI_Influence.NcmRankAt(grade, track, names)
    for _, row in ipairs(NCM_RANKS) do
        if row.grade == grade and (not row.track or row.track == track) then return ncmRankRow(row, names) end
    end
end

function AI_Influence.NcmRankLadder(names)
    local out = {}
    for i, row in ipairs(NCM_RANKS) do out[i] = ncmRankRow(row, names) end
    out[#out + 1] = { key = "fleet_chief", office = true, minGrade = 9, track = "advisor",
        title = names == "navy" and "Fleet Chief" or "Sergeant Major of the Fleet", abbr = "SMF",
        scope = "Advises the Admiral on non-commissioned careers, readiness, morale and discipline." }
    return out
end
-- Day-one conversion compares the earned junior grade with the grade for
-- direct small-craft leadership. The conversion rule lowers the latter one
-- grade when the record is more than one grade behind it.
function AI_Influence.NcmConversionGrade(kills, engagements, serviceDays, leads)
    kills, engagements, serviceDays = kills or 0, engagements or 0, serviceDays or 0
    local record = 1
    if (kills >= 1 and engagements >= 6) or serviceDays >= 30 then
        record = 3
    elseif engagements >= 3 or serviceDays >= 10 then
        record = 2
    end
    local leadership = (leads or 0) >= 4 and 6 or ((leads or 0) >= 2 and 5 or ((leads or 0) == 1 and 4 or nil))
    if not leadership then return record, record end
    return (record >= leadership - 1 and leadership or leadership - 1), record, leadership
end
local function ncmCommandRank(token)
    local corps = AI_Influence._corps
    local entry = corps and ((corps.ncmMode == true and corps.ncm and corps.ncm[token]) or (corps.civNcm and corps.civNcm[token]))
    local row = entry and AI_Influence.NcmRankAt(entry.grade, entry.track, AI_Influence.NCM_RANK_NAMES)
    if row then return { key = "ncm", grade = row.grade, title = row.title } end
    return { key = "ncm", title = "Small-craft pilot" }
end
-- These adapters can restructure a fleet or act through the commissioned chain.
-- Ordinary task recipients will be checked against the pilot's actual S-craft
-- assignments in MD; a rank or hull guess from the reply never gives command.
local NCM_FLEET_VERBS = {
    form_up = true, wing = true, disband = true, release = true, dismiss = true,
    delegate = true, relieve = true,
}
-- END CODEX DEC-141

-- Spoken forms -> key. Longest phrases first so "lieutenant commander" never reads as "lieutenant"
-- and "rear admiral" never reads as "admiral".
local RANK_WORDS = {
    { "fleet admiral", "admiral" }, { "rear admiral", "rear_admiral" }, { "rear-admiral", "rear_admiral" },
    { "lieutenant commander", "lieutenant_commander" }, { "lieutenant-commander", "lieutenant_commander" },
    { "lt commander", "lieutenant_commander" }, { "lt. commander", "lieutenant_commander" },
    { "lt cmdr", "lieutenant_commander" }, { "ltcmdr", "lieutenant_commander" },
    { "lieutenant_commander", "lieutenant_commander" }, { "rear_admiral", "rear_admiral" },
    { "commodore", "commodore" }, { "admiral", "admiral" }, { "commander", "commander" },
    { "captain", "captain" }, { "lieutenant", "lieutenant" }, { "ensign", "lieutenant" },
}

-- The player's office is above the commissioned rank ladder; never parse it as Commander.
function AI_Influence.RankIsPlayerOffice(text)
    local n = tostring(text or ""):lower():gsub("[^%a]+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    n = n:gsub("^the ", "")
    return n:find("^commander in chief%f[%W]") ~= nil or n == "commander in chief" or n == "cinc"
end
function AI_Influence.RankFromWords(text)
    if AI_Influence.RankIsPlayerOffice(text) then return nil end
    local low = " " .. string.lower(tostring(text or "")):gsub("%s+", " ") .. " "
    for _, pair in ipairs(RANK_WORDS) do
        if low:find(pair[1], 1, true) then return RANK_INDEX[pair[2]] end
    end
    return nil
end

-- The officer's rank: the one the player GRANTED, else the smallest rank that covers the fleet they
-- already lead (so fleets formed before ranks existed keep working), else Lieutenant.
function AI_Influence.RankOf(card, ctx)
    -- #886/#887 S1 (Personnel Core v2 4.5): the REGISTRY first when it is read - a reduction by order takes effect at once,
    -- even while his card (the open correspondent's, held by the chat lane) still carries the old rank as a display mirror
    local _sd = ctx and tostring(ctx.seed or ctx.npc_seed or "") or ""
    local _reg = AI_Influence._rankRegistry
    local _e = (_sd ~= "" and _sd ~= "nil" and type(_reg) == "table") and _reg["npc" .. _sd:gsub("%-", "m")] or nil
    if type(_e) == "table" and AI_Influence.RankEntryUsable(_e) and RANK_INDEX[tostring(_e.r)] then return RANK_INDEX[tostring(_e.r)], "granted" end
    local key = (type(card) == "table") and card.rank or nil
    if key and RANK_INDEX[tostring(key)] then return RANK_INDEX[tostring(key)], "granted" end
    local commissioned, _, scoped = AI_Influence.RankCommandScope(ctx)
    local have = scoped and (commissioned or 0) or (tonumber(ctx and ctx.fleetcmd) or 0)
    if have > 0 then
        for _, r in ipairs(RANKS) do
            if r.ships >= have then return r, "inferred" end
        end
        return RANKS[#RANKS], "inferred"
    end
    return RANKS[1], "inferred"
end

-- D13 (SPEC-AUTH-01, Ken 2026-10-28): an ACTING appointment carries the command authority of its post while it is held - an
-- acting Lieutenant Commander commands his Element. Live: Elmanckatsalss (acting Lt Cmdr, Task Group 1A Element 1, a Lieutenant)
-- refused to form his element's wing: "as a Lieutenant I am only authorized to command my own vessel". COMMAND ONLY - promotion,
-- honours and the regulations keep the substantive rank (RankOf). Exercise seats are acting seats too. SETTINGS m_actingCmd
-- (OFF = the substantive rank alone, as before). -> the rank he commands as, its source ("acting" when the seat raised it), the
-- billet when it did
if AI_Influence.RANK_ACTING_CMD == nil then AI_Influence.RANK_ACTING_CMD = true end
-- D14 (SPEC-AUTH-01 s15, Ken 2026-10-29: "if you're in a position, you have the authority of that position ... you're effectively
-- that rank, you're just not substantiated in that rank"): the POST decides what he commands (the gate), what he may know
-- (AccessProfile, aic_providers.lua) and whether he decides under fire (aic_sa.lua). -> the rank key his post gives him when an
-- ACTING seat he holds sits above `key` (the billet as the second value), else `key`. Behind the same switch (m_actingCmd).
-- CLAUDE (Codex paused) 580 RANK-STYLE-1 (Ken 2026-11-12): ONE rule for how an officer in an acting post is titled, used by every
-- briefing line that names him (aic_corps.lua corpsPromptOccupant, aic_mandate.lua chainTitleAndPosting).
-- SETTINGS MILITARY > PROMOTIONS "An acting officer is addressed as": 1 ACTING + POST RANK* / 2 OWN RANK (as before) / 3 POST RANK
AI_Influence.RANK_STYLE = 1
-- pure: ownTitle; postTitle (nil unless he is acting ABOVE his own rank); scope; legacy = the posting words as built before
-- -> title, posting
function AI_Influence.RankStyle(ownTitle, postTitle, scope, legacy, mode)
    mode = tonumber(mode or AI_Influence.RANK_STYLE) or 1
    if mode == 2 or not postTitle or postTitle == "" or postTitle == ownTitle then return ownTitle, legacy end
    if mode == 3 then return postTitle, tostring(scope) .. " - acting, own rank " .. tostring(ownTitle) end
    return "Acting " .. postTitle, tostring(scope) .. " - own rank " .. tostring(ownTitle)
end
function AI_Influence.RankPostKey(tok, key, st)
    st = st or AI_Influence._corps
    tok = tostring(tok or "")
    local svc = rankServeAs(tok, st)
    if svc ~= "officer" then return svc, nil end
    if AI_Influence.RANK_ACTING_CMD == false then return key, nil end
    if type(st) ~= "table" or type(st.by) ~= "table" or tok == "" or tok == "nil" then return key, nil end
    local bid = st.by[tok]
    local occ = bid and type(st.seat) == "table" and st.seat[bid]
    local L = occ and AI_Influence.CorpsLayout and AI_Influence.CorpsLayout()
    local b = L and L.byId[bid]
    local sr = b and RANK_INDEX[tostring(b.rank)]
    local r = RANK_INDEX[tostring(key or "")]
    if occ and occ.a and occ.t == tok and sr and (not r or sr.n > r.n) then
        -- Earlier saves could seat an acting officer several grades above their commission.
        if occ.careerWaived and (not r or sr.n ~= r.n + 1
            or not (AI_Influence.CorpsAuthorised and AI_Influence.CorpsAuthorised(bid, st.tier))) then
            return key, nil
        end
        return sr.key, b
    end
    return key, nil
end
-- CLAUDE (Codex paused) 591 RANK-STYLE-1 part 1 (live 590: a message from the acting Commodore signed "Lieutenant Commander Yannet
-- Keppel"): how a MESSAGE from this officer is signed - the same one rule (RankStyle) for senders. own = the officer's own rank
-- title ("" = none on record -> ""); key = their own rank key (read from the registry when not given)
function AI_Influence.RankSenderTitle(tok, own, st, key)
    own = tostring(own or "")
    if own == "" or rankServeAs(tok, st) == "civilian" then return "" end
    if key == nil then
        local okK, k = pcall(AI_Influence.RankEffective, tok, nil)
        key = okK and k or nil
    end
    local okP, postKey, billet = pcall(AI_Influence.RankPostKey, tok, key, st)
    local postTitle
    if okP and type(billet) == "table" and postKey then
        local okN, n = pcall(AI_Influence.RankN, postKey)
        postTitle = (okN and n) and AI_Influence.RANK_TITLES[n] or nil
    end
    return (AI_Influence.RankStyle(own, postTitle, type(billet) == "table" and billet.scope or "", ""))
end
function AI_Influence.RankForCommand(card, ctx)
    local token = ncmContextToken(ctx)
    if token then
        local svc = contextService(ctx)
        if svc == "ncm" then return ncmCommandRank(token), "ncm", nil end
        if svc == "civilian" then
            return { key = "civilian", title = "Civilian pilot", ships = 0, wings = 0, n = 0 }, "civilian", nil
        end
    end
    local r, src = AI_Influence.RankOf(card, ctx)
    if AI_Influence.RANK_ACTING_CMD == false then return r, src, nil end
    if not token then return r, src, nil end
    local k, b = AI_Influence.RankPostKey(token, r.key)
    if b then return RANK_INDEX[k], "acting", b end
    return r, src, nil
end
-- 2026-10-29 Ken: "it says he is a captain in the top left, it should say his fleet rank" (ruled: fleet rank, then the job).
-- -> the CHANNEL rail's and the correspondent note's two lines for the player's OWN captain: his fleet rank - the order gate's
-- (RankForCommand: his post's, "(acting)", when a seat raises it) - and his job ("commanding the Aurora"); nil for anyone else
-- (a foreign NPC, your station manager, a marine), who keep the job word as before.
function AI_Influence.RankRailLines(card, ctx)
    if type(ctx) ~= "table" or tostring(ctx.real_facid or "") ~= "player" or tostring(ctx.npc_role or "") ~= "captain" then return nil end
    local r, src = AI_Influence.RankForCommand(card, ctx)
    if type(r) ~= "table" or not r.title then return nil end
    local ship = tostring(ctx.npc_ship or "")
    -- CODEX ENG5: preserve the grade above; ship duty cannot imply the grade Captain.
    local named = ship ~= "" and ship ~= "nil"
    local job = (src == "ncm" or src == "civilian") and ("pilot" .. (named and (" of the " .. ship) or ""))
        or (named and ("commanding the " .. ship) or "commanding a ship")
    return r.title .. ((src == "acting") and " (acting)" or ""), job
end

-- GH #128 the CHANNEL rail's context is the menu's: it carries the rank fields but not the ship's name (the send path merges the
-- open handler's copy for the same reason, aic_menu.lua #217/#228). Live 2026-10-29 the rail read "captain" for each of your
-- captains hailed, never "captain of the <ship>". The ship comes from the open handler's copy (AI_Influence._lastCtx) - only for
-- the same correspondent (his seed, else his name), never another's.
function AI_Influence.RankRailCtx(cc, last)
    if type(cc) ~= "table" or tostring(cc.npc_ship or "") ~= "" then return cc end
    local ship
    if type(last) == "table" and tostring(last.npc_ship or "") ~= "" then
        local cs, ls = tostring(cc.npc_seed or cc.seed or ""), tostring(last.npc_seed or "")
        local same = (cs ~= "" and cs == ls)
            or (cs == "" and tostring(cc.target or "") ~= "" and tostring(cc.target) == tostring(last.target_name or last.target or ""))
        if same then ship = last.npc_ship end
    end
    if not ship and type(cc.full_context) == "table" and tostring(cc.full_context.npc_ship or "") ~= "" then ship = cc.full_context.npc_ship end
    if not ship then return cc end
    local c = {}
    for k, v in pairs(cc) do c[k] = v end
    c.npc_ship = ship
    return c
end

-- D14 SETTINGS m_postScale "Ships a post commands": the ladder above is the REGULATION (x1); LARGER x1.5, DOUBLE x2, NO LIMIT (0).
-- It moves the gate's limit and every line that states it; a Lieutenant's post stays his own ship, and the rank inferred from a
-- fleet's size (RankOf, CorpsRankOf) keeps the written ladder, so the scale never re-ranks anyone.
if AI_Influence.RANK_POST_SCALE == nil then AI_Influence.RANK_POST_SCALE = 1 end
function AI_Influence.RankShips(r)
    local n = tonumber(type(r) == "table" and r.ships) or 0
    local s = tonumber(AI_Influence.RANK_POST_SCALE) or 1
    if n <= 0 then return 0 end
    if s <= 0 then return 999 end   -- no limit: each form_up is still bounded on the engine side (40)
    return math.floor(n * s + 0.5)
end
function AI_Influence.RankShipsText(r)
    local n = AI_Influence.RankShips(r)
    return (n >= 999) and "any number" or tostring(n)
end

-- CODEX DEC-141: the backend supplies rank authority for the live recruiter.
-- Native dispatch binds it to the current pilot and checks the actual hulls.
function AI_Influence.NcmRecruitAuthority(ctx, card, shipId)
    local corps = AI_Influence._corps
    if not corps or corps.ncmMode ~= true then return nil end
    if not ctx and shipId and shipId ~= "" then
        for _, row in ipairs(AI_Influence._corpsOfficersAll or AI_Influence._corpsOfficers or {}) do
            if row.id == shipId then
                ctx = { npc_seed = row.seed, ncmcmd = row.ncmcmd or "", npc_owned = "1" }
                break
            end
        end
    end
    local seed = tostring(ctx and (ctx.seed or ctx.npc_seed) or "")
    if not seed:match("^%-?%d+$") or AI_Influence.RankCommandScope(ctx) == nil then return nil end
    local rank, source = AI_Influence.RankForCommand(card, ctx)
    if source ~= "ncm" and source ~= "civilian" then return AI_Influence.RankShips(rank), seed end
end

-- #604 a rank key's place on the ladder (1 = Lieutenant ... 7 = Admiral), nil for anything else
-- #761 rank titles by number (SETTINGS > lowest rank tracked)
AI_Influence.RANK_TITLES = {}
for i, r in ipairs(RANKS) do AI_Influence.RANK_TITLES[i] = r.title end
-- #886 the next rank up from a key (nil at the top)
function AI_Influence.RankAfterKey(key)
    local r = RANK_INDEX[tostring(key or "")]
    return r and RANKS[r.n + 1] and RANKS[r.n + 1].key or nil
end
function AI_Influence.RankN(key)
    local r = RANK_INDEX[tostring(key or "")]
    return r and r.n or nil
end

function AI_Influence.RankTitle(card, ctx)
    if ctx and AI_Influence.RankCivilianForContext and AI_Influence.RankCivilianForContext(ctx) then return nil end
    if card ~= nil and card == AI_Influence._lastCard and AI_Influence._lastCtx
        and AI_Influence.RankCivilianForContext and AI_Influence.RankCivilianForContext(AI_Influence._lastCtx) then
        return nil
    end
    local key = (type(card) == "table") and card.rank or nil
    local r = key and RANK_INDEX[tostring(key)]
    return r and r.title or nil
end

-- #468 THE WHOLE LADDER, built from RANKS - the same table the gate enforces, so what the officer
-- says about rank can never disagree with what the gate does. Ken asked whether the structure was
-- retrievable when asked about; a seven-row rules table is cheaper and more reliable in the prompt
-- every turn than behind a retrieval step that might miss it.
-- CLAUDE build 1037 (#187 PROMPT-DIET-1): "besides their own" is said once in the heading, and each row's unit is its brief
-- (the duty text's own counts - "up to twelve ships" - contradicted the row whenever the post scale was not 1)
function AI_Influence.RankLadderText(commissioned)
    local parts = {}
    for _, r in ipairs(RANKS) do
        parts[#parts + 1] = r.title .. " - " .. AI_Influence.RankShipsText(r)
            .. (commissioned and " commissioned ship(s), " or " ship(s), ")
            .. tostring(r.wings) .. " wing(s)"
            .. (commissioned and "" or ": " .. (r.brief or r.duty:gsub("^you ", "")))
    end
    return " THE FLEET'S RANK STRUCTURE (lowest to highest; the player outranks every officer; ship counts are besides their own): "
        .. table.concat(parts, " | ") .. ". Use this when asked about ranks; do not invent others."
end

-- CLAUDE #215 (1134): crew without a commission read their confidence and morale too (aic_confidence ConfFactsFor);
-- the same token and the same under-fire inputs as the comm rail, so the prompt and the rail agree
local function rankConfFacts(ctx)
    if not (AI_Influence.ConfFactsFor and AI_Influence.ResolveNpcToken) then return "" end
    local ok, s = pcall(function()
        return AI_Influence.ConfFactsFor(AI_Influence.ResolveNpcToken(ctx), ctx and ctx.hull, ctx and ctx.hostn, ctx and ctx.fleetcmd)
    end)
    return (ok and type(s) == "string") and s or ""
end
local function ncmRankPrompt(ctx, said)
    local tok = ncmContextToken(ctx)
    local rank = ncmCommandRank(tok)
    local title = rank.grade and (" YOUR RANK: " .. rank.title .. ".") or " YOUR POST: small-craft pilot."
    local command = "Fly an eligible small craft and give tasks only to small craft directly assigned to you."
    local civRow = tok and AI_Influence._corpsByToken and AI_Influence._corpsByToken[tok] or nil
    if not civRow and tok then
        for _, r in ipairs(AI_Influence._corpsOfficersAll or AI_Influence._corpsOfficers or {}) do
            if r.token == tok then civRow = r; break end
        end
    end
    local isCivPrompt = (civRow and AI_Influence.CorpsIsCivilian and AI_Influence.CorpsIsCivilian(civRow))
        or (ctx and (ctx.npc_purpose == "mine" or ctx.npc_purpose == "trade" or ctx.npc_purpose == "build"))
    if isCivPrompt then
        if not rank.grade then title = " YOUR POST: pilot on civilian duty." end
        command = "Operate your own ship on its assigned duties and give tasks only to small craft directly assigned to you."
    elseif type(ctx.ncmcmd) == "string" and ctx.ncmcmd:match("^%d+:%d+$") then
        -- The live conversation's ncmcmd field is issued only for a verified M/L/XL hull.
        -- Do not infer a hull from a previous census entry or an absent field.
        -- b9c7ba8f (GH #141, integrated 905): name the remedy the player has
        command = "This ship requires a commissioned captain to take orders. Explain that the ship can be assigned a commissioned captain."
            .. " If the player asks how to change this rule, the Small-craft pilots serve as setting in MILITARY Personnel can be set to OFFICERS."
    end
    return title .. " You serve in the non-commissioned ranks. " .. command
        .. " Ask your superior to change the fleet's assignments or to undertake an order"
        .. " that requires a commission. Do not promise a change of command or accept a commissioned promotion."
        .. rankConfFacts(ctx)   -- CLAUDE #215 (1134)
        .. AI_Influence.ChainPromptBlock(ctx)
        .. ((AI_Influence.LawPromptOfficer and AI_Influence.LawPromptOfficer(said)) or "")
end

local function civilianRankPrompt(ctx, said)
    return " YOUR POST: civilian pilot. Operate your own ship on its mining, trading or building duties. You hold no military rank, billet or command over other ships."
        .. AI_Influence.ChainPromptBlock(ctx) .. rankConfFacts(ctx)   -- CLAUDE #215 (1134)
end

-- What the model reads every turn for the player's own crew.
function AI_Influence.RankPromptBlock(ctx, card, said)
    if AI_Influence.RankNcmForContext(ctx) then return ncmRankPrompt(ctx, said) end
    if AI_Influence.RankCivilianForContext(ctx) then return civilianRankPrompt(ctx, said) end
    -- #886/#887 S1 (Personnel Core v2 4.4): the old back-fill wrote the CARD's rank over the registry whenever they differed,
    -- so a reduction by order made while his card was stale was undone the next time he spoke. RankReconcile goes the other
    -- way: the registry (versioned) wins; a card with a rank and NO entry is migrated once (v=1) - never over an entry.
    local _rtok = AI_Influence.ResolveNpcToken and AI_Influence.ResolveNpcToken(ctx) or nil
    if _rtok and AI_Influence.RankReconcile then pcall(AI_Influence.RankReconcile, _rtok, card, ctx and ctx.target) end
    local rs, src = AI_Influence.RankOf(card, ctx)
    local r, _, _actB = AI_Influence.RankForCommand(card, ctx)   -- D13 an acting seat commands as its post
    local commissioned, assigned, scoped = AI_Influence.RankCommandScope(ctx)
    local have = tonumber(ctx and ctx.fleetcmd) or 0
    local duty = r.duty .. ". You currently have " .. tostring(have) .. " ship(s) under your command"
        .. " besides your own; your " .. (_actB and "post" or "rank") .. " allows " .. AI_Influence.RankShipsText(r) .. "."
    if scoped then
        local count = commissioned and ("You currently command " .. commissioned .. " other commissioned ship(s) and have "
            .. assigned .. " assigned small craft.") or "Your current command counts are unavailable."
        duty = " You direct your own ship and its assigned small craft. " .. count
            .. " Your " .. (_actB and "post" or "rank") .. " allows "
            .. AI_Influence.RankShipsText(r) .. " other commissioned ship(s)."
    end
    -- #745 confidence and morale: who he is now, from his record; the COA rule for a blocked order
    local _cb = (AI_Influence.ConfBlockFor and AI_Influence.ResolveNpcToken)
        and AI_Influence.ConfBlockFor(AI_Influence.ResolveNpcToken(ctx), ctx and ctx.hull, ctx and ctx.hostn, have,
            AI_Influence.ConfVoice and AI_Influence.ConfVoice(ctx, type(card) == "table" and card.rank or nil)) or ""
    local cap = AI_Influence.CareerPromotionCap and AI_Influence.CareerPromotionCap(AI_Influence._corps) or 0
    local ceiling = RANKS[cap]
    local promotion = ceiling
        and ("Through " .. ceiling.title .. ", the commanding officer decides."
            .. " No further approval. Higher ranks need the Commander-in-Chief.")
        or "Delegated reviews are off."
    -- D14 an acting officer reads his POST first and its authority in full; his substantive rank is pay, honours and promotion
    local s = _cb .. (_actB
        and (" YOUR POST: acting " .. r.title .. ", " .. tostring(_actB.scope) .. ". YOUR AUTHORITY IS YOUR POST'S, IN FULL: while you"
            .. " hold it you ARE its " .. r.title .. " - every order, ship and decision a " .. r.title .. " may take, you may take, and"
            .. " you never hold back because of your own rank. Your substantive rank is " .. rs.title
            .. (src == "granted" and " (the player gave you this rank)" or "") .. ": it decides only your pay, your honours and your"
            .. " promotion, never what you may command. Say \"acting " .. r.title .. "\" when it matters. ")
        or (" YOUR RANK: " .. rs.title .. (src == "granted" and " (the player gave you this rank)" or "") .. ". "))
        .. duty
        .. ((tonumber(AI_Influence.RANK_POST_SCALE) or 1) ~= 1 and (r.ships or 0) > 0
            and " (the Fleet's standing orders set this number; it governs, whatever the written duty says)" or "")
        .. (_actB and (" ACT WITHIN YOUR AUTHORITY: if you are asked to take more ships than your post allows, say so plainly"
            .. " and take only what it allows; if you are asked for something above your post, say what post it needs.")
            or (" ACT WITHIN YOUR RANK: if you are asked to take more ships than your rank allows, say so plainly"
            .. " and take only what it allows; if you are asked for something above your rank, say what rank it"
            .. " needs."))
        .. " You do not promote yourself and you do not take ships on your own initiative."
        .. " Your faction's Commander-in-Chief is the player, above all posts. PROMOTION: " .. promotion
        .. " For the Commander-in-Chief's own spoken grant in this channel, if you accept it,"
        .. " add one order {\"verb\":\"promote\",\"rank\":\"<lieutenant|lieutenant commander|commander|"
        .. "captain|commodore|rear admiral|admiral>\"} so it is recorded."
        -- #886/#887 S1: a reduction is never made in conversation - it is ordered from his file, and he learns of it from his record
        .. " A REDUCTION in rank is never made in conversation: the player, as Commander-in-Chief, orders it from your file, and your record"
        .. " tells you when it is. Add no demote order."
    -- #886/#887 S1 (4.10 step 6): he holds this helm by SUCCESSION - he took it from the crew when its captain was relieved by order
    local _rse = _rtok and AI_Influence._rankRegistry and AI_Influence._rankRegistry[_rtok] or nil
    if type(_rse) == "table" and _rse.sc and tostring(_rse.sc) ~= "" then
        s = s .. " YOU HOLD THIS HELM BY SUCCESSION: you were the best of her crew when her captain was relieved by order of the"
            .. " Commander-in-Chief, and the Fleet's records hold you as " .. rs.title .. ". Ships that served under her are still yours only until the"
            .. " Commander-in-Chief decides whether they stay."
    end
    -- #886 one reading of his line, made once this turn (aic_phrase PromoTurn): the decision the rank gate applies after the reply
    local _P = (ctx and type(ctx._promo) == "table" and ctx._promo.text == said) and ctx._promo or nil
    if not _P and AI_Influence.PromoTurn and said and said ~= "" then   -- #886 review: a failed read falls back to the old block, never ends the turn
        local _okP, _rP = pcall(AI_Influence.PromoTurn, said, card, ctx, true)
        if _okP and type(_rP) == "table" then _P = _rP else log("AIC RANK promotion read FAILED - the old reading this turn: " .. tostring(_rP)) end
    end
    if _P and AI_Influence.PromoPromptText then
        s = s .. AI_Influence.PromoPromptText(_P)
        -- D5 the criteria reach him when he is asked, promoted past his record, or the regulations held him in the last turns
        local _tok = AI_Influence.ResolveNpcToken and AI_Influence.ResolveNpcToken(ctx) or nil
        local question = AI_Influence.PromoCriteriaAsked and AI_Influence.PromoCriteriaAsked(said)
        local _crit = _P.asked or (_P.grant and not _P.ok) or (type(card) == "table" and tonumber(card.promoWithheld)) or question
        if _crit and AI_Influence.HonoursCriteriaBlock then
            local informational = question and not _P.grant and not _P.demote
            local words = informational and tostring(said):lower():gsub("[%p]", " ")
            local requested = words and (words:match("promot%w*%s+to%s+(.+)") or words:match("promot%w*%s+%a+%s+to%s+(.+)"))
            if words and not requested then
                local from, to = words:match("promot%w*%s+([%a%s]-)%s+to%s+(.+)")
                if from and AI_Influence.RankFromWords(from) then requested = to end
            end
            local named = requested and AI_Influence.RankFromWords(requested)
            local grade = RANK_INDEX[_P.rank] or named or RANKS[rs.n + 1]
            if grade then
                s = s .. AI_Influence.HonoursCriteriaBlock(_tok, grade.key)
                if informational and grade.n > rs.n then
                    local acting = (_rse and _rse.a) or (not _rse and type(card) == "table" and card.rankActing)
                    local delegated = AI_Influence.CareerPromotionDelegated
                        and AI_Influence.CareerPromotionDelegated(AI_Influence._corps, rs.key, grade.key, acting)
                    s = s .. " WHO DECIDES PROMOTION TO " .. grade.title .. ": "
                        .. (delegated and "For an eligible recommendation, your commanding officer decides. No approval from the Commander-in-Chief is needed."
                            or "The Commander-in-Chief decides. An officer may recommend you for the grade.")
                end
            end
        end
    end
    -- #675 SPEC-675 the promotion REGULATIONS: when the player's words promote him past what his service record allows
    local _pr = (not _P) and AI_Influence.HonoursPromoGate and tostring(said or ""):lower():find("promot", 1, true)
        and AI_Influence.RankFromWords(said) or nil
    if _pr and _pr.n > rs.n and AI_Influence.ResolveNpcToken then
        local _ok, _miss, _field = AI_Influence.HonoursPromoGate(AI_Influence.ResolveNpcToken(ctx), _pr.key, said)
        if not _ok then
            s = s .. " PROMOTION WITHHELD BY REGULATIONS: the player is promoting you to " .. _pr.title .. ", but the Fleet's"
                .. " regulations require " .. tostring(_miss) .. ". You do NOT accept the rank and you add NO promote order."
                .. " Tell him plainly, in your own voice, what your record still lacks."
                .. ((not AI_Influence.CareerGatesOn or AI_Influence.CareerGatesOn())
                    and (" (He may still give you a field promotion"
                        .. " at his own discretion - 'a field promotion', 'promote you anyway' - and you would then hold the rank as acting.)") or "")
        elseif _field then
            s = s .. " FIELD PROMOTION: your record does not yet meet the regulations for " .. _pr.title .. "; the player is"
                .. " promoting you at his own discretion. Accept it knowing that."
        end
    end
    local _regA = AI_Influence._rankRegistry and AI_Influence.ResolveNpcToken and AI_Influence._rankRegistry[tostring(AI_Influence.ResolveNpcToken(ctx) or "")]
    if type(card) == "table" and not card.rankActing and _regA and _regA.a and _regA.r == card.rank then card.rankActing = _regA.q or "the regulations" end
    if type(card) == "table" and card.rankActing and not (_regA and not _regA.a and _regA.r == card.rank) then   -- #688
        s = s .. " YOU ARE ACTING " .. string.upper(rs.title) .. ", LACKING QUALIFICATION (" .. tostring(card.rankActing) .. "): you hold"
            .. " the rank's authority at the player's discretion; your record has yet to earn it, and you know it."
    end
    return s .. " YOUR " .. (_actB and "APPOINTMENT" or "RANK") .. " IN FULL: " .. AI_Influence.RankEntryText(r, scoped)
        .. AI_Influence.ChainPromptBlock(ctx, said) .. AI_Influence.DoctrineCoreText()
        .. AI_Influence.RankLadderText(scoped) .. AI_Influence.DoctrineRecall(said, r, scoped)
        .. ((AI_Influence.LawPromptOfficer and AI_Influence.LawPromptOfficer(said)) or "")   -- #887 the Code, only when his line is about the law
end

-- Verbs that need a minimum rank beyond simply having ships to give them to.
-- Derived from the doctrine (`unlocks`), never written twice: the officer is told what their rank
-- may do from the same entries this gate enforces.
local RANK_MIN_VERB = {}
for _, r in ipairs(RANKS) do
    for _, v in ipairs(r.unlocks or {}) do
        if RANK_MIN_VERB[v] == nil then RANK_MIN_VERB[v] = r.key end
    end
end
-- SPEND A: supply_fleet / resupply_fleet are no officer's own unlock (the player's order only - MD Spend_gate refuses them on an
-- officer's own dispatch), but the player still gives that order to the commander of a group: a Captain or higher, as before
RANK_MIN_VERB.supply_fleet = RANK_MIN_VERB.supply_fleet or "captain"
RANK_MIN_VERB.resupply_fleet = RANK_MIN_VERB.resupply_fleet or "captain"

-- Applies promotions and clamps every step to the officer's rank. Returns the steps to keep and an
-- in-character refusal (or nil). `owned` is true only for the player's own crew - the only people the
-- player can promote. Mutates card.rank on a promotion; the caller stores the card.
function AI_Influence.ApplyRankGate(olist, ctx, card, owned)
    local keep, refuse, notes = {}, nil, {}
    local who = tostring(ctx and ctx.target or "officer")
    local svcCtx = owned and contextService(ctx) or "officer"
    -- promotions first, so "you're a commander now - take five ships" is judged at the NEW rank
    for _, st in ipairs(olist or {}) do
        local v = (type(st) == "table") and tostring(st.verb or ""):lower() or ""
        if svcCtx ~= "officer" and (v == "promote" or v == "demote") then
            local duty = (svcCtx == "civilian") and " serves as civilian crew" or " serves in the non-commissioned ranks"
            ctx._withheldX = ctx._withheldX or {}
            table.insert(ctx._withheldX, { kind = svcCtx })
            notes[#notes + 1] = "Commissioned rank unchanged. " .. who .. duty
            log("AIC RANK " .. who .. " held -" .. duty)
        elseif v == "promote" or v == "demote" then
            local r = AI_Influence.RankFromWords(st.rank or st.target or "")
            local office = AI_Influence.RankIsPlayerOffice and AI_Influence.RankIsPlayerOffice(st.rank or st.target or "")
            -- #886 the commander's words decide whether and to what (aic_phrase PromoTurn, read once this turn): the rank he
            -- named or "the next rank" is the rank; a rise his words did not confer, or a fall he did not order, is not recorded
            local _P = (owned and ctx and type(ctx._promo) == "table" and ctx._promo.text == ctx._said) and ctx._promo or nil
            -- A typo corrected to the lawful rank the player actually named is not an office grant.
            if office and owned and AI_Influence.PromoOfficeHeld
                and not (_P and (_P.grant or _P.demote) and _P.rank and RANK_INDEX[_P.rank]) then
                AI_Influence.PromoOfficeHeld(ctx, card, st.rank or st.target)
            end
            local _held = false
            if _P and type(card) == "table" then
                local o1 = AI_Influence.RankOf(card, ctx)
                if (_P.grant or _P.demote) and _P.rank and RANK_INDEX[_P.rank] and (not r or r.key ~= _P.rank) then
                    log("AIC RANK " .. who .. " model said " .. tostring(r and r.key) .. ", the commander said " .. _P.rank .. " - the commander's")
                    r = RANK_INDEX[_P.rank]
                end
                if _P.why == "playeroffice" then
                    _held = true
                    log("AIC RANK " .. who .. " promote IGNORED - Commander-in-Chief is the player's office (playeroffice)")
                    notes[#notes + 1] = "No appointment recorded - Commander-in-Chief is the player's office alone"
                    if AI_Influence.PromoOfficeHeld then AI_Influence.PromoOfficeHeld(ctx, card) end
                elseif r and r.n > o1.n and not _P.grant then
                    _held = true
                    log("AIC RANK " .. who .. " promote IGNORED - the commander did not confer a rank (" .. tostring(_P.why or "no promotion in his words") .. ")")
                    notes[#notes + 1] = "No promotion recorded - your words did not confer a rank on " .. who
                    ctx._withheldX = ctx._withheldX or {}
                    table.insert(ctx._withheldX, { kind = "notconferred", rank = r.key, title = r.title })
                elseif r and r.n < o1.n and not _P.demote then
                    _held = true
                    log("AIC RANK " .. who .. " demote IGNORED - the commander did not reduce him")
                elseif r and r.n < o1.n then
                    -- #886/#887 S1 (Personnel Core v2 4.5): a reduction is an ORDER from his file, never a line of chat - nothing written
                    _held = true
                    log("AIC RANK demote HELD - a reduction is ordered from his file (" .. who .. ", " .. tostring(o1.key) .. " -> " .. r.key .. ")")
                    notes[#notes + 1] = AI_Influence.RANK_DEMOTE_HELD_NOTE
                elseif r and r.n == o1.n and card.rank ~= r.key then
                    _held = true   -- #886 review (laws D8): a stray order never turns an inferred rank into a granted one
                    log("AIC RANK " .. who .. " promote to " .. r.key .. " IGNORED - the rank he already holds (" .. tostring(o1.key) .. "); nothing changes")
                elseif r and r.n > o1.n and not _P.ok then
                    _held = true
                    local _why = (_P.why == "cap" and _P.capTo and RANK_INDEX[_P.capTo]) and ("a field promotion goes one rank at a time - the most is Acting " .. RANK_INDEX[_P.capTo].title)
                        or (_P.why == "acting" and "he is still acting in his present rank")
                        or (_P.why == "barred" and ("barred from promotion until service day " .. tostring(_P.barUntil)))   -- #886/#887 S1 review (law-ui 3)
                        or (_P.why == "pending" and "his service record is still being read")
                        or (_P.why == "vacancy" and table.concat(_P.miss or {}, "; "))
                        or ("regulations require " .. table.concat(_P.miss or {}, "; "))
                    local _hint = (_P.hint and RANK_INDEX[_P.hint]) and (" (a field promotion would make him Acting " .. RANK_INDEX[_P.hint].title .. ")") or ""
                    notes[#notes + 1] = "Promotion to " .. r.title .. " withheld - " .. _why .. _hint
                    log("AIC RANK " .. who .. " -> " .. r.key .. " WITHHELD (" .. tostring(_P.why) .. "): " .. _why)
                    ctx._withheldX = ctx._withheldX or {}
                    table.insert(ctx._withheldX, { kind = _P.why, rank = r.key, title = r.title, miss = _P.miss, hint = _P.hint, capTo = _P.capTo })
                    -- #886 review (regressions 12): his memory in his own voice; a record still being read is no fact of his career
                    local _whyMe = AI_Influence.PromoWithheldWhy and AI_Influence.PromoWithheldWhy(_P, true) or _why
                    local _hintMe = (_P.hint and RANK_INDEX[_P.hint]) and (" (a field promotion would make me Acting " .. RANK_INDEX[_P.hint].title .. ")") or ""
                    if AI_Influence.AddCardFact and _P.why ~= "pending" then AI_Influence.AddCardFact(card, "[regulations] the commander promoted me to " .. r.title
                        .. "; the Fleet's records did not take it - " .. _whyMe .. _hintMe, "game_observed", 10, "career") end
                    if AI_Influence.SessionGate and _P.why ~= "pending" then AI_Influence.SessionGate(AI_Influence.ResolveNpcToken and AI_Influence.ResolveNpcToken(ctx), "the Fleet's records withheld my promotion to " .. r.title .. " (" .. _whyMe .. ")") end
                elseif r and r.n > o1.n then
                    st._decided, st._field = true, (_P.how == "acting")
                    st._lacks = st._field and table.concat(_P.miss or {}, "; ") or nil
                end
            end
            if _held then
                -- #886 decided above: nothing written
            elseif not owned then
                log("AIC RANK " .. who .. " promote IGNORED - not the player's crew")
            elseif not r then
                if office then
                    log("AIC RANK " .. who .. " promote IGNORED - Commander-in-Chief is the player's office (playeroffice)")
                    notes[#notes + 1] = "No appointment as Commander-in-Chief recorded - that office is the player's alone"
                else
                    log("AIC RANK " .. who .. " promote IGNORED - no rank in [" .. tostring(st.rank) .. "]")
                end
            elseif type(card) == "table" and card.rank == r.key then
                -- Already this rank: the model often repeats a promotion it was told about. Recording
                -- it again duplicated the note and the memory (in game, 2026-10-22).
                log("AIC RANK " .. who .. " already " .. r.key .. " - nothing to record")
            elseif type(card) == "table" and AI_Influence.PersonnelBarred and r.n > AI_Influence.RankOf(card, ctx).n and (function()
                    -- #886/#887 S1 (Personnel Core v2 4.8): a bar from promotion holds before any field or "anyway" (only the Admiral
                    -- lifts it - from his file). A promotion is a WRITE: before the personnel records are read it is held too
                    -- ("records not read", review law-ui 10 - it failed open); a bar is said on his record and to the receipt (law-ui 3)
                    local tokB = AI_Influence.ResolveNpcToken and AI_Influence.ResolveNpcToken(ctx) or nil
                    local barred, untilB, _, stB = false, nil, nil, nil
                    if tokB then barred, untilB, _, stB = AI_Influence.PersonnelBarred(tokB, "promote") end
                    if not barred then return false end
                    ctx._withheldX = ctx._withheldX or {}
                    if stB == "pending" then
                        notes[#notes + 1] = "Promotion to " .. r.title .. " withheld - his service record is still being read"
                        log("AIC RANK " .. who .. " -> " .. r.key .. " WITHHELD - the personnel records are not read yet")
                        table.insert(ctx._withheldX, { kind = "pending", rank = r.key, title = r.title })
                        return true
                    end
                    notes[#notes + 1] = "Promotion to " .. r.title .. " withheld - barred from promotion until service day " .. tostring(untilB)
                    log("AIC RANK " .. who .. " -> " .. r.key .. " WITHHELD - barred from promotion until service day " .. tostring(untilB))
                    table.insert(ctx._withheldX, { kind = "barred", rank = r.key, title = r.title, barUntil = untilB })
                    if AI_Influence.AddCardFact then AI_Influence.AddCardFact(card, "[records] the commander promoted me to " .. r.title .. "; the Fleet's records did not"
                        .. " take it - by order of the Commander-in-Chief I am barred from promotion until service day " .. tostring(untilB), "game_observed", 10, "career") end
                    return true
                end)() then
                -- barred: nothing written
            elseif type(card) == "table" and (function()
                    -- #675 SPEC-675: the service record must support a promotion (a demotion is never gated)
                    local old0 = AI_Influence.RankOf(card, ctx)
                    if st._decided or not (AI_Influence.HonoursPromoGate and r.n > old0.n) then return false end   -- #886 decided once
                    local tok0 = AI_Influence.ResolveNpcToken and AI_Influence.ResolveNpcToken(ctx) or nil
                    local ok0, miss0, field0 = AI_Influence.HonoursPromoGate(tok0, r.key, ctx and ctx._said)
                    st._field = field0
                    st._lacks = field0 and miss0 or nil   -- #688
                    if ok0 then return false end
                    notes[#notes + 1] = "Promotion to " .. r.title .. " withheld - regulations require " .. tostring(miss0)
                    log("AIC RANK " .. who .. " -> " .. r.key .. " WITHHELD by regulations: " .. tostring(miss0))
                    return true
                end)() then
                -- withheld: nothing written
            elseif type(card) == "table" and r.n < AI_Influence.RankOf(card, ctx).n then
                -- #886/#887 S1: the same hold on the old path (no reading of his words this turn) - a reduction is ordered from his file
                log("AIC RANK demote HELD - a reduction is ordered from his file (" .. who .. " -> " .. r.key .. ")")
                notes[#notes + 1] = AI_Influence.RANK_DEMOTE_HELD_NOTE
            elseif type(card) == "table" then
                local old = AI_Influence.RankOf(card, ctx)
                card.rank = r.key
                card.meritSince, card.recommended = 0, nil   -- #546 a granted rank starts the merit count over
                -- #708 a promotion is the player's DEED for him (a demotion the opposite): trust moves on the -100..100 scale
                if AI_Influence.AdjustTrust and r.n ~= old.n then AI_Influence.AdjustTrust(card, (r.n > old.n) and 10 or -10) end
                -- CLAUDE COMPANION-1 #263 SPEC-BOND-DEEDS-1: and it moves their bond with you (aic_deeds.lua; once per rank per day)
                if AI_Influence.DeedPromoted then pcall(AI_Influence.DeedPromoted, card, old.n, r.n, r.key) end
                local tok = AI_Influence.ResolveNpcToken and AI_Influence.ResolveNpcToken(ctx) or nil
                -- #688 (Ken: "if I field promote an officer and they don't have the correct prerequisites, they're acting in
                -- that position and lacking the qualification ... not promoted"). A field promotion is an ACTING rank until
                -- his record meets the regulations (HonoursSweep confirms him).
                local acting = (st._field and r.n > old.n) and (st._lacks or "the regulations") or nil
                card.rankActing = acting
                registryPut(tok, { n = who, r = r.key, a = acting and true or nil, q = acting })
                -- #886/#887 S1: the card mirrors the registry's version, so RankReconcile never re-mirrors a write it already carries
                local _ev = tok and AI_Influence._rankRegistry and AI_Influence._rankRegistry[tok]
                card.rankV = (type(_ev) == "table" and tonumber(_ev.v)) or card.rankV
                if AI_Influence.AddCardFact then AI_Influence.AddCardFact(card, acting
                    and ("the player gave me the ACTING rank of " .. r.title .. ", lacking qualification (" .. tostring(acting) .. ")")
                    or ("the player " .. ((r.n >= old.n) and "promoted" or "demoted") .. " me to " .. r.title), "game_observed", 12, "relationship") end
                notes[#notes + 1] = (acting and ("ACTING " .. r.title .. " - lacking qualification: " .. tostring(acting))
                    or (((r.n >= old.n) and "Promoted to " or "Reduced to ") .. r.title))
                    .. " - may command " .. AI_Influence.RankShipsText(r) .. " ship(s) in " .. tostring(r.wings) .. " wing(s)"
                log("AIC RANK " .. who .. " " .. old.key .. " -> " .. r.key .. " (granted by the player" .. (st._field and ", FIELD PROMOTION" or "") .. ")")
                if AI_Influence.HonoursPromoted then pcall(AI_Influence.HonoursPromoted, tok, old.key, r.key, acting and "acting" or (st._field and "field promotion" or "granted")) end
                if AI_Influence.SessionGate then AI_Influence.SessionGate(tok, acting and ("I was recorded as ACTING " .. r.title .. ", lacking qualification")
                    or ("my " .. ((r.n >= old.n) and "promotion" or "reduction") .. " to " .. r.title .. " was recorded")) end   -- #886 C6
                if r.n > old.n and AI_Influence.ShipNamingAsk then pcall(AI_Influence.ShipNamingAsk, tok, "promoted to " .. r.title) end   -- #740
                if r.n > old.n and AI_Influence.ConfEvent then pcall(AI_Influence.ConfEvent, tok, "promoted", "promo:" .. r.key) end   -- #745
            end
        end
    end
    local r, src = AI_Influence.RankForCommand(card, ctx)   -- D13 an acting seat commands as its post (promotions above keep RankOf)
    local commissioned, _, scoped = AI_Influence.RankCommandScope(ctx)
    local have = scoped and (commissioned or 0) or (tonumber(ctx and ctx.fleetcmd) or 0)
    local cap = AI_Influence.RankShips(r)   -- D14 SETTINGS m_postScale
    local acting = (src == "acting")        -- D14 an acting officer's refusal names his post, never "promote me"
    local reserved = scoped and ctx and tonumber(ctx._ncmRankReserved) or 0
    local shipsLabel = scoped and " commissioned ship(s)" or " ship(s)"
    local room = (scoped and not commissioned) and 0 or math.max(0, cap - have - reserved)
    local function reserve(count)
        room = room - count
        if not ctx then return end
        if scoped then
            reserved = reserved + count
            ctx._ncmRankReserved = reserved
        else
            ctx.fleetcmd = (tonumber(ctx.fleetcmd) or 0) + count
        end
    end
    for _, st in ipairs(olist or {}) do
        local v = (type(st) == "table") and tostring(st.verb or ""):lower() or ""
        if v == "promote" or v == "demote" then
            -- consumed above; never dispatched to the engine
        elseif src == "civilian" and (RANK_MIN_VERB[v] or NCM_FLEET_VERBS[v]) then
            refuse = refuse or "I can operate my own ship. Fleet assignments require a commissioned officer."
            log("AIC RANK " .. who .. " civilian " .. v .. " REFUSED - outside own ship duty")
        elseif src == "ncm" and (RANK_MIN_VERB[v] or NCM_FLEET_VERBS[v]) then
            refuse = refuse or (RANK_MIN_VERB[v] and "that order needs a commissioned officer"
                or "changes to fleet assignments go through my superior")
            log("AIC RANK " .. who .. " ncm " .. v .. " REFUSED - outside small-craft task authority")
        elseif v == "wing" then
            -- #477 A WING ORGANISES; IT RECRUITS ONLY WHAT THE RANK ALLOWS. In game a Captain (cap 12)
            -- was given "four fighters as your defensive wing": form_up took 4, then a wing step with no
            -- count reached MD, whose default for a missing count is 40, and it pulled 28 free fighters
            -- into group 2. This gate had judged that step as "x1 ALLOWED". So the gate now WRITES the
            -- numbers: `recruit` = free ships this step may add (0 unless a count was given, and never
            -- past the room left), and MD reorganises ships already under command without limit.
            local grp = tonumber(st.group)
            if grp and grp > r.wings then
                refuse = refuse or ("as " .. r.title .. " I can organise " .. tostring(r.wings)
                    .. " wing(s), not " .. tostring(math.floor(grp)))
                log("AIC RANK " .. who .. " " .. r.key .. " wing group " .. grp .. " REFUSED - wings " .. r.wings)
            else
                local asked = tonumber(st.count)
                local rec = asked and asked < math.huge and math.min(math.max(0, math.floor(asked)), room) or 0
                st.recruit = rec
                reserve(rec)
                log("AIC RANK " .. who .. " " .. r.key .. "(" .. src .. ") wing group " .. tostring(grp or 1)
                    .. " reorganise + recruit up to " .. rec .. " (asked " .. tostring(asked or "none")
                    .. ") - cap " .. cap .. ", room left " .. room)
                keep[#keep + 1] = st
            end
        elseif v == "form_up" and ctx and ctx._ggNow then
            -- #536b the player's words were a GOVERNOR GRANT ("placing HXI-203 under your command"): the registry took
            -- the ships (Gov_grant); a form_up on top would try to make the station manager their fleet commander
            log("AIC RANK " .. who .. " form_up DROPPED - the player's words were a governor grant, not a recruitment")
        elseif v == "form_up" then
            -- D14 live 2026-10-29: a form_up naming CPJ-448 asked "count 2" and was clamped to 1 ("Took 1 of 2") while both named
            -- ships were taken - a step that names its ship (sh, or an idcode in who) takes exactly that ship on the engine side
            local named = (st.ship and tostring(st.ship) ~= "") or tostring(st.who or ""):find("%u%u%u%-%d%d%d") ~= nil
            local want = named and 1 or math.max(1, math.floor(tonumber(st.count) or 1))
            if room <= 0 then
                refuse = refuse or ((scoped and not commissioned) and "I cannot confirm how many commissioned ships are under my command")
                refuse = refuse or (acting and ("as acting " .. r.title .. " my post commands at most " .. AI_Influence.RankShipsText(r)
                    .. shipsLabel .. " besides my own" .. ((have > 0) and (", and I already have " .. tostring(have)) or "")
                    .. " - a larger post would let me take more")
                    or ("as " .. r.title .. " I command at most " .. tostring(cap)
                    .. shipsLabel .. " besides my own" .. ((have > 0) and (", and I already have " .. tostring(have)) or "")
                    .. " - promote me if you want me to take more"))
                log("AIC RANK " .. who .. " " .. r.key .. "(" .. src .. ") " .. v .. " x" .. want
                    .. " REFUSED - cap " .. cap .. ", have " .. have)
            else
                local give = math.min(want, room)
                if scoped or give < want then st.count = give end
                if give < want then
                    notes[#notes + 1] = "Took " .. give .. " of " .. want .. " - " .. (acting and ("this post (acting " .. r.title .. ")")
                        or ("a " .. r.title)) .. " commands at most " .. cap
                    log("AIC RANK " .. who .. " " .. r.key .. "(" .. src .. ") " .. v .. " x" .. want
                        .. " CLAMPED to " .. give .. " - cap " .. cap .. ", have " .. have)
                else
                    log("AIC RANK " .. who .. " " .. r.key .. "(" .. src .. ") " .. v .. " x" .. want
                        .. " ALLOWED - cap " .. cap .. ", have " .. have .. (named and " (one named ship)" or ""))
                end
                -- Reserve now for a second request before the next live refresh.
                reserve(give)
                keep[#keep + 1] = st
            end
        elseif RANK_MIN_VERB[v] and r.n < RANK_INDEX[RANK_MIN_VERB[v]].n then
            refuse = refuse or (acting and (v .. " needs the post of a " .. RANK_INDEX[RANK_MIN_VERB[v]].title
                .. "; mine is acting " .. r.title) or (v .. " needs the rank of " .. RANK_INDEX[RANK_MIN_VERB[v]].title
                .. "; I am " .. r.title))
            log("AIC RANK " .. who .. " " .. r.key .. " " .. v .. " REFUSED - needs " .. RANK_MIN_VERB[v])
        else
            keep[#keep + 1] = st
        end
    end
    return keep, refuse, notes
end
-- ============================ THE RANK REGISTRY (#466, SPEC-411 layer 1) ============================
-- Who holds what rank, readable WITHOUT loading that officer's card. A subordinate needs to know their
-- commander's rank on every turn, and card loads are asynchronous, so the registry is one small card
-- loaded once and kept in memory. Keyed by the officer's card token (seed-derived, #299).
local REG_TOKEN = "aic_rank_registry"
-- #886/#887 S1 (Personnel Core v2 4.2): an entry is { n, r, a, q, v, w, sc }. v = its version, stamped by registryPut (an order
-- pins v0 when it is given and is refused if v has moved); w = the cause of a reduction by order (<= 60), so a fact lost to a
-- reload can be put back; sc = the ship id a successor holds. s (his ship's name) is dropped: it was never read and went stale.
-- The card also keeps `done`, the last 30 decision ids written (idempotency), beside the entries it guards.
local REG_N, REG_Q, REG_W, REG_SC, REG_DONE = 40, 40, 60, 16, 30
-- clip to n bytes without leaving half a UTF-8 character (a byte-cut string in a card corrupts the save, #832)
local function clipU(s, n)
    s = tostring(s or "")
    if #s <= n then return s end
    s = s:sub(1, n)
    local i = #s
    while i > 0 do
        local b = s:byte(i)
        if b < 0x80 then break end
        if b >= 0xC0 then
            local need = (b >= 0xF0 and 4) or (b >= 0xE0 and 3) or 2
            if #s - i + 1 < need then s = s:sub(1, i - 1) end
            break
        end
        i = i - 1
    end
    return s
end
AI_Influence.RankClip = clipU
local function registrySave()
    if AI_Influence._rankRegFutureV then return end
    if type(AI_Influence._rankRegistry) ~= "table" or not (AI_Influence.StoreCard and AI_Influence.NewCard) then return end
    local c = AI_Influence.NewCard()
    c.sv = AI_Influence.RANK_REG_SCHEMA_V or 1
    c.reg = AI_Influence._rankRegistry
    c.done = AI_Influence._rankDone or {}
    AI_Influence.StoreCard(REG_TOKEN, c)
end

AI_Influence.RANK_REG_SCHEMA_V = 1
function AI_Influence.RankRegistryEnsure(onReady)
    -- #687d a caller can be told when it is ready (the CORPS roster redraws then; it drew before the load finished)
    if AI_Influence._rankRegistry ~= nil then if onReady then pcall(onReady) end return end
    if onReady then AI_Influence._rankRegWait = AI_Influence._rankRegWait or {}; table.insert(AI_Influence._rankRegWait, onReady) end
    if AI_Influence._rankRegLoading then return end
    if not AI_Influence.LoadCard then return end
    AI_Influence._rankRegLoading = true
    AI_Influence.LoadCard(REG_TOKEN, function(card)
        AI_Influence._rankRegFutureV = nil
        local sv = type(card) == "table" and tonumber(card.sv) or nil
        if sv and sv > AI_Influence.RANK_REG_SCHEMA_V then
            AI_Influence._rankRegFutureV = sv
            log("rank registry schema v" .. sv .. " > supported v" .. AI_Influence.RANK_REG_SCHEMA_V .. " - holding writes")
        elseif type(card) == "table" and type(card.reg) == "table" and sv == nil then
            log("rank registry migrated schema v0 -> v" .. AI_Influence.RANK_REG_SCHEMA_V)
        end
        local stored = (type(card) == "table" and type(card.reg) == "table") and card.reg or {}
        -- #886/#887 S1 (EC24): an entry from before versions existed is version 1
        local stamped = 0
        for _, e in pairs(stored) do
            if type(e) == "table" and tonumber(e.v) == nil then e.v = 1; stamped = stamped + 1 end
            if type(e) == "table" then e.s = nil end
        end
        AI_Influence._rankDone = (type(card) == "table" and type(card.done) == "table") and card.done or {}
        -- anything promoted before hydration finished wins over the stored copy - one version past it
        local np = 0
        for k, v in pairs(AI_Influence._rankRegistryPending or {}) do
            v.v = ((type(stored[k]) == "table" and tonumber(stored[k].v)) or 0) + 1
            stored[k] = v
            np = np + 1
        end
        AI_Influence._rankRegistryPending = nil
        AI_Influence._rankRegistry = stored
        AI_Influence._rankRegLoading = nil
        local n = 0
        for _ in pairs(stored) do n = n + 1 end
        log("rank registry hydrated entries=" .. n .. ((stamped > 0) and (" (" .. stamped .. " stamped v=1)") or "")
            .. ((np > 0) and (" (" .. np .. " written before the read, kept)") or ""))
        if np > 0 then registrySave() end   -- a write made before the read was only in memory: it reaches the save now
        local w = AI_Influence._rankRegWait or {}
        AI_Influence._rankRegWait = nil
        for _, f in ipairs(w) do pcall(f) end
    end)
end

registryPut = function(token, entry)
    if not token or token == "" or type(entry) ~= "table" then return end
    -- #886/#887 S1: s dropped; names and causes clipped (card budget, Personnel Core v2 4.2)
    entry.s = nil
    if entry.n ~= nil then entry.n = clipU(entry.n, REG_N) end
    if entry.q ~= nil then entry.q = clipU(entry.q, REG_Q) end
    if entry.w ~= nil then entry.w = clipU(entry.w, REG_W) end
    if entry.sc ~= nil then entry.sc = clipU(entry.sc, REG_SC) end
    if AI_Influence._rankRegistry == nil then
        AI_Influence._rankRegistryPending = AI_Influence._rankRegistryPending or {}
        AI_Influence._rankRegistryPending[token] = entry
        AI_Influence.RankRegistryEnsure()
        return
    end
    -- every write moves the version on (an in-place change of the same entry included)
    local cur = AI_Influence._rankRegistry[token]
    entry.v = ((type(cur) == "table" and tonumber(cur.v)) or 0) + 1
    AI_Influence._rankRegistry[token] = entry
    if type(AI_Influence._sa) == "table" then AI_Influence._sa.qualsDue = tostring(token) end   -- 1216 (#277, live 1215): a new Commander waited minutes for the next officer scan before he could decide
    registrySave()
end

local function sameRankRecord(left, right)
    if left == right then return true end
    if type(left) ~= "table" or type(right) ~= "table" then return false end
    for key, value in pairs(left) do
        if not sameRankRecord(value, right[key]) then return false end
    end
    for key in pairs(right) do if left[key] == nil then return false end end
    return true
end

-- Confirm the substantive grade from the saved registry before the native
-- authority transaction can admit this pilot to officer commands.
function AI_Influence.RankReadCommission(tok, id, done)
    local A = AI_Influence
    if not A.LoadCard or (A.CardRoute and A.CardRoute(REG_TOKEN) ~= REG_TOKEN) then return end
    A.LoadCard(REG_TOKEN, function(card, _, status)
        local current = A._rankRegistry and A._rankRegistry[tok]
        if type(current) ~= "table" or current.r ~= "lieutenant" or current.a or current.commission ~= id then return end
        local reg
        if status == "ok" and type(card) == "table" and type(card.reg) == "table" then reg = card.reg
        elseif status == "empty" then reg = {}
        else return end
        if sameRankRecord(reg[tok], current) then done(current.v); return end
        if not sameRankRecord(reg[tok], current.commissionPrior) then return end
        for key, value in pairs(reg) do
            if key ~= tok and not sameRankRecord(value, A._rankRegistry[key]) then return end
        end
        for key in pairs(A._rankRegistry) do
            if key ~= tok and not reg[key] then return end
        end
        if card and card.done ~= nil and type(card.done) ~= "table" then return end
        local priorDone = {}
        if current.commissionDropped then priorDone[current.commissionDropped] = true end
        for _, d in ipairs(A._rankDone or {}) do if d ~= "commission:" .. id then priorDone[d] = true end end
        for _, d in ipairs(card and card.done or {}) do if not priorDone[d] then return end end
        registrySave()
    end)
end

-- SPEC-AUTH-01 s16 (Ken 2026-10-29: "No - record it once"; for an officer already in a post "The seat's record"): live, 33 of 36
-- corps officers had no rank on record and read one from their fleet size - Elmanckatsalss was a Lieutenant at 0 ships and a
-- Lieutenant Commander "by command" once he took two (CONFIRM offered, his acting post skipped). Now every officer the roster
-- shows is written down ONCE - a seated officer at the rank his seat noted when he was posted, anyone else at what he reads then -
-- and only a promotion, a reduction or a board changes it. SETTINGS m_rankOnce: OFF ignores these entries, so every reader infers
-- from the fleet as before.
if AI_Influence.RANK_ONCE == nil then AI_Influence.RANK_ONCE = true end
-- pure: may a reader use this registry entry? (an entry recorded at entry counts only while the switch is ON)
function AI_Influence.RankEntryUsable(e)
    return type(e) == "table" and not (e.e == "entry" and AI_Influence.RANK_ONCE == false)
end
-- officers = the roster (AI_Influence._corpsOfficersAll), st = the corps state; -> how many were recorded now
function AI_Influence.RankRecordAtEntry(officers, st, day)
    if AI_Influence.RANK_ONCE == false or type(officers) ~= "table" then return 0 end
    -- the seat's record is the source for a seated officer: wait for the corps state, never record him by his fleet instead
    if type(st) ~= "table" or type(st.by) ~= "table" or type(st.seat) ~= "table" then return 0 end
    if AI_Influence._rankRegistry == nil then   -- after the registry's own read, once
        if not AI_Influence._rankEntryQueued then
            AI_Influence._rankEntryQueued = true
            AI_Influence.RankRegistryEnsure(function()
                AI_Influence._rankEntryQueued = nil
                AI_Influence.RankRecordAtEntry(AI_Influence._corpsOfficersAll or officers, AI_Influence._corps, day)
            end)
        end
        return 0
    end
    local reg, n, names = AI_Influence._rankRegistry, 0, {}
    for _, o in ipairs(officers) do
        local tok = (type(o) == "table" and o.token) and tostring(o.token) or ""
        if tok ~= "" and tok ~= "nil" and reg[tok] == nil and rankServeAs(o, st, reg) == "officer" then
            local bid = st.by[tok]
            local occ = bid and st.seat[bid] or nil
            local key, how
            if type(occ) == "table" and occ.t == tok and RANK_INDEX[tostring(occ.r)] then
                key, how = tostring(occ.r), "his seat's record"
            else
                key, how = (AI_Influence.CorpsRankOf and AI_Influence.CorpsRankOf(o, reg)) or RANKS[1].key, "what he reads at entry"
            end
            if not RANK_INDEX[tostring(key)] then key = RANKS[1].key end
            reg[tok] = { n = clipU(tostring(o.name or ""), REG_N), r = key, e = "entry", d = tonumber(day) or 0, v = 1 }
            n = n + 1
            if #names < 6 then names[#names + 1] = tostring(o.name or tok) .. " as " .. RANK_INDEX[key].title .. " (" .. how .. ")" end
        end
    end
    if n > 0 then
        registrySave()
        log("RANK recorded at entry: " .. n .. " officer(s) - " .. table.concat(names, "; ") .. ((n > #names) and "; ..." or ""))
    end
    return n
end

-- ============================ #886/#887 S1 THE PERSONNEL CORE: ONE RANK MODEL, ONE WRITER (Personnel Core v2 final 4.3-4.5) ===
-- S1 builds the writer for the kinds THE ADMIRAL'S ORDER needs - reduce, revert, succession; promote/confirm/muster are S2.
-- pure-ish: the count his rank by command is read from - the whole tree under his ship (the census's force, from
-- allsubordinates, chat.xml Corps_officers), else the chat's own fleetcmd (allsubordinates too), else nothing
function AI_Influence.RankCommandCount(tok, ctx)
    local live = tok and ncmContextToken(ctx) == tok and ctx or nil
    for _, o in ipairs(AI_Influence._corpsOfficersAll or AI_Influence._corpsOfficers or {}) do
        if o.token == tok then
            local commissioned, _, scoped = AI_Influence.RankCommandScope(live, o)
            if scoped then
                return commissioned or 0, commissioned and ((live and live.ncmcmd ~= nil) and "chat" or "census") or "none"
            end
            if type(o.force) == "table" then
                return (tonumber(o.force.s) or 0) + (tonumber(o.force.m) or 0) + (tonumber(o.force.l) or 0) + (tonumber(o.force.xl) or 0), "census"
            end
            return tonumber(o.subs) or 0, "census"
        end
    end
    local commissioned, _, scoped = AI_Influence.RankCommandScope(live)
    if scoped then return commissioned or 0, commissioned and "chat" or "none" end
    if ctx and tonumber(ctx.fleetcmd) then return tonumber(ctx.fleetcmd), "chat" end
    return 0, "none"
end
-- pure-ish: his rank as the writer reads it -> key, src ("granted" | "acting" | "by command" | "none"), entry
function AI_Influence.RankEffective(tok, ctx)
    if ctx and AI_Influence.RankCivilianForContext and AI_Influence.RankCivilianForContext(ctx) then return nil, "none", nil end
    if not ctx and tok and rankServeAs(tok) == "civilian" then return nil, "none", nil end
    local reg = AI_Influence._rankRegistry
    local e = (type(reg) == "table" and tok) and reg[tostring(tok)] or nil
    if type(e) == "table" and AI_Influence.RankEntryUsable(e) and RANK_INDEX[tostring(e.r)] then return tostring(e.r), (e.a and "acting" or "granted"), e end
    local n = AI_Influence.RankCommandCount(tok, ctx)
    if n > 0 then
        for _, r in ipairs(RANKS) do if r.ships >= n then return r.key, "by command" end end
        return RANKS[#RANKS].key, "by command"
    end
    return RANKS[1].key, "none"
end

local WRITE_KINDS = { reduce = true, revert = true, succession = true, career_promote = true, commission = true }
-- pure: THE ONE PREDICATE (4.4). req = { tok, name, to, kind, by, authority, how, decision, v0, w, sc, ctx }
-- -> ok, why (in-world), state ("ok" | "pending" | "refused"), plan
function AI_Influence.RankWriteCheck(req)
    req = (type(req) == "table") and req or {}
    local function no(why, state)
        log("RankWrite REFUSED " .. tostring(req.tok) .. " " .. why .. " d=" .. tostring(req.decision))
        return false, why, state or "refused", nil
    end
    -- 1 hydration: a write never runs on records not read (pending, never "barred")
    if AI_Influence._rankRegistry == nil then
        if AI_Influence.RankRegistryEnsure then pcall(AI_Influence.RankRegistryEnsure) end
        return no("the Fleet's records are not read yet", "pending")
    end
    -- 2 the rank and the man
    local tok = tostring(req.tok or "")
    if tok == "" or tok == "nil" then return no("no officer named") end
    local svc = rankServeAs(tok, req.st)
    if req.kind == "commission" and req.application ~= nil then
        if (AI_Influence.CardRoute and AI_Influence.CardRoute(REG_TOKEN) ~= REG_TOKEN)
            or svc ~= "ncm" or req.to ~= "lieutenant" or type(req.application) ~= "string"
            or req.decision ~= "commission:" .. req.application or not AI_Influence.CorpsCommissionGraduate
            or not AI_Influence.CorpsCommissionGraduate(req.application, tok) then
            return no("Fleet Personnel cannot verify a granted commission and a qualifying graduation for this pilot")
        end
    elseif req.kind ~= "commission" then
        if svc == "civilian" then return no("this pilot serves as civilian crew") end
        if svc == "ncm" then return no("this pilot serves in the non-commissioned ranks") end
    end
    local to = RANK_INDEX[tostring(req.to or "")]
    if not to then return no("no such rank") end
    if not WRITE_KINDS[tostring(req.kind)] then return no("that change of rank is not made by this order") end
    local dec = tostring(req.decision or "")
    if dec == "" or dec == "nil" then return no("the order carries no number") end
    -- 3 idempotency: the same decision twice is the same write - done once
    for _, d in ipairs(AI_Influence._rankDone or {}) do
        if d == dec then return true, "already", "ok", { already = true } end
    end
    -- 4 compare-and-set on the version pinned when the order was given (never on an inferred rank, RF1/EC1)
    local e = AI_Influence._rankRegistry[tok]
    if req.kind == "commission" and req.application ~= nil and type(e) == "table" and e.commission == req.application then
        if e.r == "lieutenant" and not e.a then return true, "already", "ok", { already = true } end
        return no("the recorded commission has since changed")
    end
    local v = (type(e) == "table" and tonumber(e.v)) or 0
    if v ~= (tonumber(req.v0) or 0) then return no("his record changed since the order was given") end
    -- 5 the kind's own rule, measured from his rank NOW
    local curKey, src = AI_Influence.RankEffective(tok, req.ctx)
    local cur = RANK_INDEX[curKey] or RANKS[1]
    local promotion
    if req.kind == "commission" then
        if req.application == nil then
            if svc ~= "ncm" and svc ~= "civilian" then return no("only a non-commissioned pilot or civilian crew can be commissioned by this path") end   -- CLAUDE CIVIL-CREW-2 (live 883: a civilian who accepted the offer was refused)
            if to.key ~= "lieutenant" then return no("a commission from the ranks enters at Lieutenant") end
            if AI_Influence.PersonnelBarred then
                local barred, untilDay, _, stB = AI_Influence.PersonnelBarred(tok, "promote")
                if barred then
                    return no((stB == "pending") and "his service record is still being read"
                        or ("barred from promotion until service day " .. tostring(untilDay)), stB == "pending" and "pending" or "refused")
                end
            end
            if AI_Influence.DEBUG_FULL_CHAIN ~= true and (not AI_Influence.CareerGatesOn or AI_Influence.CareerGatesOn()) and AI_Influence.PROMO_GATE ~= false then
                local rec = AI_Influence._honours and AI_Influence._honours[tok]
                local day = (AI_Influence.GameDay and AI_Influence.GameDay()) or 0
                local okM = false
                if type(rec) == "table" and AI_Influence.HonoursCheck then
                    okM = AI_Influence.HonoursCheck(rec, "lieutenant_commander", day, true)
                end
                if not okM then
                    return no("the service record does not yet merit a commission")
                end
            end
            promotion = { by = tostring(req.by or "Fleet Personnel"), reason = tostring(req.reason or "Commissioned on merit."):sub(1, 180) }
        end
    elseif req.kind == "career_promote" then
        if to.n ~= cur.n + 1 or (type(e) == "table" and e.a) or not AI_Influence.CareerPromotionWriteCheck then
            return no("only a reviewed rise from a substantive rank can be recorded")
        end
        local ok, why, proof = AI_Influence.CareerPromotionWriteCheck(req, cur.key)
        if not ok then return no(why) end
        promotion = proof
    elseif req.kind == "reduce" or req.kind == "revert" then
        if to.n >= cur.n then return no("that is no reduction - he holds the rank of " .. cur.title) end
    elseif req.kind == "succession" then
        if type(e) == "table" then return no("he already holds a recorded rank") end
    end
    return true, "ok", "ok", { from = cur.key, src = src, entry = e, v = v + 1, promotion = promotion }
end
-- check + write, in memory and to the registry card. -> ok, why, entry, plan, state
local function rankWriteCore(req)
    local ok, why, state, plan = AI_Influence.RankWriteCheck(req)
    if not ok or (plan and plan.already) then return ok, why, nil, plan, state end
    local tok = tostring(req.tok)
    local old = plan.entry
    local entry = { n = tostring(req.name or (type(old) == "table" and old.n) or ""), r = tostring(req.to), w = req.w, sc = req.sc }
    if req.kind == "commission" and req.application ~= nil then
        entry.commission, entry.commissionPrior = req.application, plan.entry
    end
    if plan.promotion then
        entry.promotion, entry.w, entry.sc = plan.promotion, nil, nil
    end
    if req.kind == "commission" and req.application == nil then
        local cst = req.st or AI_Influence._corps
        if type(cst) == "table" then
            cst.commissioned = type(cst.commissioned) == "table" and cst.commissioned or {}
            cst.commissioned[tok] = true
            if type(cst.ncm) == "table" and type(cst.ncm[tok]) == "table" then cst.ncm[tok].commissioned = true end
            if type(cst.civNcm) == "table" and type(cst.civNcm[tok]) == "table" then cst.civNcm[tok].commissioned = true end
            if cst.ncmMode == true and AI_Influence.CorpsSyncNcmCommission then
                if not AI_Influence.CorpsSyncNcmCommission(cst, tok) and AI_Influence.CorpsSave then
                    pcall(AI_Influence.CorpsSave)
                end
            elseif AI_Influence.CorpsSave then
                pcall(AI_Influence.CorpsSave)
            end
        end
    end
    -- reduce / revert clear an acting mark (a, q stay nil); succession records a rank where none was
    local done = AI_Influence._rankDone or {}
    if req.kind == "commission" and req.application ~= nil and #done == REG_DONE then entry.commissionDropped = done[1] end
    done[#done + 1] = tostring(req.decision)
    while #done > REG_DONE do table.remove(done, 1) end
    AI_Influence._rankDone = done
    registryPut(tok, entry)   -- v stamped; the registry and its done list saved together
    log("RankWrite " .. tok .. " " .. tostring(plan.from) .. "->" .. tostring(req.to) .. " kind=" .. tostring(req.kind) .. " by=" .. tostring(req.by)
        .. " how=" .. tostring(req.how) .. " d=" .. tostring(req.decision) .. " v=" .. tostring(entry.v))
    return true, "ok", entry, plan, "ok"
end
AI_Influence._rankWriteCore = rankWriteCore   -- the gates drive it; nothing else may write a rank by this road

-- the confidence event each kind and authority costs (CONF_EVENTS, aic_confidence.lua)
local function confKind(req)
    if req.kind == "reduce" then
        return ({ order = "reduced_order", court = "reduced_court", summary = "reduced_summary" })[tostring(req.authority)] or "reduced_order"
    elseif req.kind == "succession" then return "succession" end
    return nil
end
-- the one fact his card keeps of it, in the records' voice
function AI_Influence.RankWriteFact(req, title, promotion)
    if promotion then
        return "[records] " .. tostring(promotion.by or "My commanding officer") .. " promoted me to "
            .. tostring(title) .. " after review. " .. tostring(promotion.reason or "")
    elseif req.kind == "reduce" and req.authority == "order" then
        return "[records] The Commander-in-Chief reduced me to " .. tostring(title) .. " by order, without a hearing. Cause: "
            .. tostring(req.w or "not given") .. "."
    elseif req.kind == "reduce" then
        return "[records] I was reduced to " .. tostring(title) .. " - " .. tostring(req.how or "by sentence") .. "."
    elseif req.kind == "succession" then
        return "[records] I took the helm of " .. (req.shipName and ("the " .. tostring(req.shipName)) or "my ship") .. " from her crew when her captain was relieved by"
            .. " order of the Commander-in-Chief; the Fleet records me as " .. tostring(title) .. "."
    elseif req.kind == "revert" then
        return "[records] My rank was restored to " .. tostring(title) .. "."
    end
    return nil
end
-- the side effects, identical on every path (4.4) -> the mirror his card takes (rank, version, the fact, the trust it costs)
local function rankSideEffects(req, entry, plan)
    local tok, to = tostring(req.tok), RANK_INDEX[tostring(req.to)]
    if AI_Influence.HonoursPromoted and plan.from ~= req.to then
        pcall(AI_Influence.HonoursPromoted, tok, plan.from, req.to, plan.promotion and "delegated promotion" or req.how)
    end
    local ck = confKind(req)
    if ck and AI_Influence.ConfEvent then pcall(AI_Influence.ConfEvent, tok, ck, tostring(req.decision)) end   -- EC17: ev = the decision
    if req.seat and AI_Influence.PersonnelSeatCheck then pcall(AI_Influence.PersonnelSeatCheck, tok, req.seat, req) end
    local fact = AI_Influence.RankWriteFact(req, to and to.title, plan.promotion)
    return { d = tostring(req.decision) .. ":rank", rank = tostring(req.to), rankV = entry.v, clearActing = true,
             trust = (req.by == "fleet" and req.kind == "reduce") and -10 or nil,
             facts = fact and { { t = fact, w = 12, c = "career" } } or {} }
end
-- one personnel entry applied to a card, once (the card keeps the last 8 entry ids): the chat lane, a WithCard, the close flush
function AI_Influence.RankApplyMirror(card, m)
    if type(card) ~= "table" or type(m) ~= "table" then return false end
    card.persDone = (type(card.persDone) == "table") and card.persDone or {}
    local d = tostring(m.d or "")
    if d ~= "" then for _, x in ipairs(card.persDone) do if x == d then return false end end end
    if m.rank and RANK_INDEX[tostring(m.rank)] and (tonumber(m.rankV) or 0) >= (tonumber(card.rankV) or 0) then
        card.rank, card.rankV = tostring(m.rank), tonumber(m.rankV) or card.rankV
        if m.clearActing then card.rankActing = nil end
        card.meritSince, card.recommended = 0, nil   -- #546 a rank change starts the merit count over
    end
    for _, f in ipairs(type(m.facts) == "table" and m.facts or {}) do
        if AI_Influence.AddCardFact and f.t then AI_Influence.AddCardFact(card, tostring(f.t):sub(1, 300), "game_observed", tonumber(f.w) or 10, f.c or "career") end
    end
    if tonumber(m.trust) and AI_Influence.AdjustTrust then AI_Influence.AdjustTrust(card, tonumber(m.trust)) end
    if d ~= "" then
        table.insert(card.persDone, d)
        while #card.persDone > 8 do table.remove(card.persDone, 1) end
    end
    return true
end
-- OUT OF LANE (the CORPS file, an MD answer): write now; his card takes the mirror through the personnel queue (the open
-- correspondent's card is the chat lane's, which applies it just before its own store - EC2), else through WithCard
function AI_Influence.RankSet(req, cb)
    local ok, why, entry, plan, state = rankWriteCore(req)
    -- School commissions prepare the rank record first; public side effects follow native authority confirmation.
    if ok and entry and not (req and req.kind == "commission" and req.application ~= nil) then
        local m = rankSideEffects(req, entry, plan)
        if AI_Influence.PersonnelCardWrite then
            AI_Influence.PersonnelCardWrite(tostring(req.tok), m)
        elseif AI_Influence.WithCard then
            AI_Influence.WithCard(tostring(req.tok), function(c) AI_Influence.RankApplyMirror(c, m) end)
        end
    end
    if cb then pcall(cb, ok, why, state) end
    return ok, why, state
end
-- IN LANE (S1b's confirmed reduction): the same write, the mirror into the lane's own card
function AI_Influence.RankWriteSync(card, req)
    if req and req.kind == "commission" and req.application ~= nil then
        return false, "Fleet Personnel handles school commissions", "refused"
    end
    local ok, why, entry, plan, state = rankWriteCore(req)
    if ok and entry then AI_Influence.RankApplyMirror(card, rankSideEffects(req, entry, plan)) end
    return ok, why, state
end
-- the card follows the registry: an entry newer than the card's mirror is copied onto it (with the cause of a reduction by
-- order, so a fact lost to a reload is put back); a card with a rank and NO entry is migrated once (v=1). Never the other way.
function AI_Influence.RankReconcile(tok, card, name)
    if type(card) ~= "table" or not tok or rankServeAs(tok) ~= "officer" then return false end
    local reg = AI_Influence._rankRegistry
    if type(reg) ~= "table" then return false end
    tok = tostring(tok)
    local e = reg[tok]
    if type(e) == "table" then
        local v = tonumber(e.v) or 0
        if v <= (tonumber(card.rankV) or 0) or not RANK_INDEX[tostring(e.r)] then return false end
        local was = card.rank
        card.rank, card.rankV = tostring(e.r), v
        card.rankActing = e.a and tostring(e.q or "the regulations") or nil
        if type(e.promotion) == "table" and AI_Influence.AddCardFact then
            AI_Influence.AddCardFact(card, AI_Influence.RankWriteFact({}, RANK_INDEX[tostring(e.r)].title, e.promotion),
                "game_observed", 12, "career")
        elseif e.w and tostring(e.w) ~= "" and AI_Influence.AddCardFact then
            AI_Influence.AddCardFact(card, AI_Influence.RankWriteFact({ kind = "reduce", authority = "order", w = e.w }, RANK_INDEX[tostring(e.r)].title),
                "game_observed", 12, "career")
        end
        if was ~= card.rank then log("RankReconcile " .. tok .. " card " .. tostring(was) .. " -> " .. tostring(card.rank) .. " (registry v=" .. v .. ")") end
        return true
    end
    if card.rank and RANK_INDEX[tostring(card.rank)] then
        registryPut(tok, { n = tostring(name or ""), r = tostring(card.rank), a = card.rankActing and true or nil,
                           q = card.rankActing and tostring(card.rankActing) or nil })
        local e2 = reg[tok]
        card.rankV = (type(e2) == "table" and tonumber(e2.v)) or 1
        log("RankWrite " .. tok .. " " .. tostring(card.rank) .. "->" .. tostring(card.rank) .. " kind=migrate by=regulations how=migrated d=migrate:" .. tok
            .. " v=" .. tostring(card.rankV))
        return true
    end
    return false
end

-- #688 a field promotion made before acting ranks existed: mark it now (registry only; his card is told on his next turn)
function AI_Influence.RankMarkActing(token, lacks)
    if rankServeAs(token) ~= "officer" then return false end
    local e = AI_Influence._rankRegistry and AI_Influence._rankRegistry[tostring(token)]
    if not e or e.a then return false end
    e.a, e.q = true, tostring(lacks or "the regulations")
    registryPut(tostring(token), e)
    log("AIC RANK " .. tostring(e.n) .. " marked ACTING " .. tostring(e.r) .. " (field promotion, lacking " .. e.q .. ")")
    return true
end

-- #688 confirmed in rank: the acting mark comes off the registry and his card, and he remembers it
function AI_Influence.RankConfirm(token, rank)
    if rankServeAs(token) ~= "officer" then return false end
    local e = AI_Influence._rankRegistry and AI_Influence._rankRegistry[tostring(token)]
    if not e or not e.a then return false end
    e.a, e.q = nil, nil
    registryPut(tostring(token), e)
    if AI_Influence.WithCard then
        AI_Influence.WithCard(tostring(token), function(card)
            card.rankActing = nil
            local r = RANK_INDEX[tostring(rank)]
            if AI_Influence.AddCardFact then AI_Influence.AddCardFact(card, "I was confirmed in the rank of " .. tostring(r and r.title or rank)
                .. " - my record now meets the regulations", "game_observed", 12, "relationship") end
        end)
    end
    log("AIC RANK " .. tostring(e.n) .. " CONFIRMED in rank " .. tostring(rank))
    return true
end

-- #546 SPEC-327 C10b - PROMOTION AS A CONSEQUENCE OF OUTCOMES, inside the ladder's own rule ("nobody takes rank they
-- were not given"). Every completed mission (#523, engine-recorded) earns merit on the officer's card; every
-- MERIT_PER_RANK of them since his last rank change he is formally RECOMMENDED for the next rank, with the evidence, and
-- the player grants it in conversation ("I promote you to Commodore"). MERIT_AUTO = true would grant it outright.
local MERIT_PER_RANK = 2
AI_Influence.MERIT_PER_RANK = MERIT_PER_RANK
AI_Influence.MERIT_AUTO = false
-- pure: the rank this officer has EARNED a recommendation for, or nil
function AI_Influence.MeritNext(rankN, since)
    rankN, since = tonumber(rankN) or 1, tonumber(since) or 0
    if since < (tonumber(AI_Influence.MERIT_PER_RANK) or MERIT_PER_RANK) or rankN >= #RANKS then return nil end   -- SETTINGS: read at use
    return RANKS[rankN + 1]
end
-- #632 one merit on an officer's record: a completed mission (#546) or a commendation from his superior (SPEC-626 V4).
-- p = { seed, who, ship, cmdid, done }; fact = what HE remembers; what = the log's word for it
local function meritAdd(p, fact, what)
    local seed = tostring(p.seed or "")
    if seed == "" or seed == "nil" or not AI_Influence.LoadCard then return end
    local tok = "npc" .. seed:gsub("%-", "m")
    if AI_Influence.CorpsOutsideNavy and AI_Influence.CorpsOutsideNavy(tok) then return end
    -- #886/#887 S1 review (engine-save 5, law-ui 4): his rank is the REGISTRY's (a reduction by order is not undone from a stale
    -- card); a bar from promotion holds both the recommendation and the outright promotion; an outright promotion writes only if
    -- his record did not move while his card was read; and the read-modify-write is serialised (WithCard) beside the personnel
    -- queue's own writes to his card
    local function regV()
        local reg = AI_Influence._rankRegistry
        local e = type(reg) == "table" and reg[tok] or nil
        return (type(e) == "table" and tonumber(e.v)) or 0
    end
    local v0 = regV()
    local withCard = AI_Influence.WithCard or function(t, f)
        AI_Influence.LoadCard(t, function(c) c = (type(c) == "table") and c or AI_Influence.NewCard(); f(c); AI_Influence.StoreCard(t, c) end)
    end
    withCard(tok, function(card)
        card.merit = (tonumber(card.merit) or 0) + 1
        card.meritSince = (tonumber(card.meritSince) or 0) + 1
        local cur = AI_Influence.RankOf(card, { seed = seed })
        local nxt = rankServeAs(tok) == "officer" and AI_Influence.MeritNext(cur.n, card.meritSince) or nil
        if nxt and AI_Influence.PersonnelBarred and AI_Influence.PersonnelBarred(tok, "promote", { read = true }) then
            log("AIC MERIT " .. tostring(p.who) .. " held - barred from promotion (no recommendation for " .. nxt.title .. ")")
            nxt = nil
        end
        if AI_Influence.AddCardFact then
            AI_Influence.AddCardFact(card, (fact or ("I completed a mission (" .. tostring(p.done or card.merit) .. " on my record now).")), "game_observed", 8, "report")
        end
        log("AIC MERIT " .. tostring(p.who) .. " " .. tostring(what or "mission completed") .. " - merit " .. card.merit .. ", " .. card.meritSince
            .. " since last rank change (" .. cur.title .. ")" .. (nxt and (" -> RECOMMENDED for " .. nxt.title) or ""))
        if nxt and card.recommended ~= nxt.key then
            -- SETTINGS "Earned merit: PROMOTE OUTRIGHT" passes the SAME gate as the commander's own promotion (HonoursPromoGateF:
            -- the regulations AND an open billet, #767/#886); short of either - or with that gate not running - he is
            -- recommended instead. Never past the establishment, never an acting rank (a field promotion is the commander's).
            local earned, promoted, heldBy = card.meritSince, false, nil
            local meritOnly = AI_Influence.CareerGatesOn and not AI_Influence.CareerGatesOn()
            if AI_Influence.MERIT_AUTO and not meritOnly then
                local okG, miss = false, { "his service record, which Fleet Personnel is still reading" }
                if AI_Influence.HonoursPromoGateF then
                    local okC, a, b = pcall(AI_Influence.HonoursPromoGateF, tok, nxt.key, false)
                    if okC then okG, miss = a, b end
                end
                -- a WRITE: a bar (or the personnel records not read) holds it; so does a record that moved while his card was read
                local barW, untilW, _, stW = false, nil, nil, nil
                if okG and AI_Influence.PersonnelBarred then barW, untilW, _, stW = AI_Influence.PersonnelBarred(tok, "promote") end
                if okG and barW then
                    okG, miss = false, { (stW == "pending") and "his service record, which Fleet Personnel is still reading"
                        or ("he is barred from promotion until service day " .. tostring(untilW)) }
                elseif okG and regV() ~= v0 then
                    okG, miss = false, { "his record changed while it was read" }
                end
                if okG then
                    promoted = true
                    card.rank, card.meritSince, card.recommended, card.rankActing = nxt.key, 0, nil, nil
                    registryPut(tok, { n = tostring(p.who or ""), r = nxt.key })
                    local _ev = AI_Influence._rankRegistry and AI_Influence._rankRegistry[tok]
                    card.rankV = (type(_ev) == "table" and tonumber(_ev.v)) or card.rankV
                    if AI_Influence.HonoursPromoted then pcall(AI_Influence.HonoursPromoted, tok, cur.key, nxt.key, "merit") end
                else
                    heldBy = table.concat((type(miss) == "table") and miss or { tostring(miss) }, "; ")
                    log("AIC MERIT " .. tostring(p.who) .. " NOT promoted outright to " .. nxt.title .. " - " .. heldBy .. "; recommended instead")
                end
            end
            if not promoted then card.recommended = nxt.key end
            if AddUITriggeredEvent then
                pcall(function()
                    AddUITriggeredEvent("ai_influence", "comms_incoming", {
                        title = "MERIT - " .. cur.title .. " " .. tostring(p.who or ""),
                        body = tostring(p.who) .. " (" .. tostring(p.ship) .. ") has earned " .. earned
                            .. " merit(s) since their last rank change (missions and commendations). "
                            .. (promoted and ("Promoted to " .. nxt.title .. ".")
                                or ("Recommended for promotion to " .. nxt.title .. "." .. (heldBy and (" The Fleet's records hold it: " .. heldBy .. ".") or "")
                                    .. (meritOnly and " Fleet Personnel can review the recommendation once the record qualifies."
                                        or " Grant it in conversation: \"I promote you to " .. nxt.title .. "\"."))),
                        sender = tostring(p.who or ""), priority = "normal", cmdid = tostring(p.cmdid or ""),
                    })
                end)
            end
        end
        -- #675 H2 the same deed reaches his service record (Achievement Medal, Fleet Commendation)
        if AI_Influence.HonoursOnMerit then pcall(AI_Influence.HonoursOnMerit, tok, what, fact, p) end
        -- #549 a completed mission also counts FOR every lesson he holds
        if AI_Influence.DoctrineTally then pcall(AI_Influence.DoctrineTally, card, "win") end
        if AI_Influence.DocTallyPlayer then pcall(AI_Influence.DocTallyPlayer, "win") end   -- #600 and for the player's own doctrine
        -- (stored by WithCard)
    end)
end
function AI_Influence.MeritRecord(params)
    local p = {}
    for pair in string.gmatch(tostring(params or ""), "([^|]+)") do
        local eq = string.find(pair, "=")
        if eq then p[string.sub(pair, 1, eq - 1)] = string.sub(pair, eq + 1) end
    end
    meritAdd(p, nil, "mission completed")
    if AI_Influence.CareerOnMission then pcall(AI_Influence.CareerOnMission, p) end   -- SPEC-CAREER-02 CM3a a career operation completed
end
-- #632 SPEC-626 V4: his superior commended him for engine-recorded deeds - one merit, with the citation as his memory
function AI_Influence.MeritCommend(seed, who, ship, citation)
    meritAdd({ seed = seed, who = who, ship = ship }, ("I was commended: " .. tostring(citation or "")):sub(1, 300), "commended")
end
if RegisterEvent then
    RegisterEvent("AIChat.merit", function(_, params) pcall(AI_Influence.MeritRecord, params) end)
end

-- #508 rank title for a pilot seed (the battle tracker), nil when never promoted
function AI_Influence.RankTitleForSeed(seed)
    AI_Influence.RankRegistryEnsure()
    local sd = tostring(seed or "")
    if sd == "" or sd == "nil" then return nil end
    local tok = "npc" .. sd:gsub("%-", "m")
    if AI_Influence.CorpsOutsideNavy and AI_Influence.CorpsOutsideNavy(tok) then return nil end
    local e = AI_Influence.RankRegistryGet(tok)
    return e and RANK_INDEX[tostring(e.r)] and RANK_INDEX[tostring(e.r)].title or nil
end

function AI_Influence.RankRegistryGet(token)
    local reg = AI_Influence._rankRegistry
    return (type(reg) == "table" and token) and reg[token] or nil
end

local function seedToken(seed)
    local sd = tostring(seed or "")
    if sd == "" or sd == "nil" then return nil end
    return "npc" .. sd:gsub("%-", "m")
end

-- CHAIN OF COMMAND: who this officer answers to, and what their ship is doing right now. The upward
-- half was missing entirely - a pilot under a commander was never told who that commander was.
function AI_Influence.ChainPromptBlock(ctx, said)
    AI_Influence.RankRegistryEnsure()
    local turn = ctx and not ctx.courier and ctx._T
    if not (turn and turn.ctx == ctx and turn.text == said) then turn = nil end
    local cmdr = tostring(ctx and ctx.cmdr or "")
    local s
    -- #673 the Officer Corps is the PERMANENT chain (spec priority 1-2): an officer holding a billet takes his superior
    -- from the tree; the X4 fleet commander is named as his operational grouping only
    local _ct = seedToken(ctx and (ctx.seed or ctx.npc_seed))
    local _cb = (_ct and AI_Influence.CorpsPromptBlock and type(AI_Influence._corps) == "table")
        and AI_Influence.CorpsPromptBlock(AI_Influence._corps, _ct, (cmdr ~= "") and (cmdr .. ((tostring(ctx.cmdrship or "") ~= "") and (" aboard the " .. tostring(ctx.cmdrship)) or "")) or nil, said, turn) or nil
    if _cb then
        s = _cb .. " If the player asks you to do something that contradicts your superior's orders, say so - you may obey"
            .. " the player, who outranks everyone, but name the conflict."
    elseif cmdr ~= "" then
        local superior = seedToken(ctx.cmdrseed)
        local e = AI_Influence.RankRegistryGet(superior)
        local rank = e and RANK_INDEX[tostring(e.r)]
        local supSvc = superior and rankServeAs(superior) or "officer"
        if supSvc == "civilian" then
            rank = nil
        elseif supSvc == "ncm" then
            local current = ncmCommandRank(superior)
            rank = current.grade and current or nil
        end
        local title = rank and rank.title
        s = " CHAIN OF COMMAND: you serve under " .. (title and (title .. " ") or "") .. cmdr
            .. ((tostring(ctx.cmdrship or "") ~= "") and (", aboard the " .. tostring(ctx.cmdrship)) or "")
            .. ". Their orders reach you through the fleet and you carry them out; the player commands"
            .. " them. If the player asks you to do something that contradicts your commander's orders,"
            .. " say so - you may obey the player, who outranks them, but name the conflict."
    elseif AI_Influence.RankCivilianForContext and AI_Influence.RankCivilianForContext(ctx) then
        s = " CHAIN OF COMMAND: you answer directly to the player."
    else
        s = " CHAIN OF COMMAND: you answer directly to the player, who is your commanding officer."
    end
    -- CLAUDE #215 (1165; live 1164 Brina Gerra: "the DockAndWait order is active"): the order in words, as the game names it
    local ord = (tostring(ctx and ctx.myorder or ""):gsub("(%l)(%u)", "%1 %2"))
    s = s .. " YOUR SHIP'S CURRENT ORDER, from the ship's own log: "
        .. ((ord ~= "") and ord or "none - standing by") .. ". Report it truthfully if asked."
    return s
end

-- ============================ DOCTRINE RECALL (#469) ============================
-- One rank's full entry, as the officer would know it.
function AI_Influence.RankEntryText(r, commissioned)
    if type(r) ~= "table" then return "" end
    local function list(t) return table.concat(t or {}, "; ") end
    local command = commissioned and ("their own ship, its assigned small craft and up to "
        .. AI_Influence.RankShipsText(r) .. " other commissioned ship(s)") or r.command
    return r.title .. " (" .. r.abbr .. "): commands " .. command .. "; reports to " .. r.reports .. "."
        .. " COMMAND AUTHORITY: " .. r.c2 .. " - " .. r.c2text .. "."
        .. " AUTHORITY - may on their own initiative: " .. list(r.authority) .. "."
        .. " RESPONSIBLE FOR: " .. list(r.duties) .. "."
        .. " NEEDS APPROVAL FROM ABOVE FOR: " .. list(r.approval) .. "."
end

-- Topic retrieval over the in-mod doctrine. Returns the sections and rank entries the player's words
-- touch, so the model reasons from the written doctrine rather than from guesswork. Core sections are
-- excluded here (they ride every turn already); `own` is the officer's rank (already sent in full).
function AI_Influence.DoctrineRecall(text, own, commissioned)
    local low = " " .. string.lower(tostring(text or "")) .. " "
    local out, seen = {}, {}
    for _, d in ipairs(DOCTRINE) do
        if not d.core then
            for _, w in ipairs(d.words) do
                if low:find(w, 1, true) then
                    out[#out + 1] = d.title .. ": " .. (AI_Influence.PriorityDoctrineText and AI_Influence.PriorityDoctrineText(d) or d.text)
                    break
                end
            end
        end
    end
    -- every rank the player names, longest names first so "rear admiral" is not also "admiral"
    local scrub = low
    local order = {}
    for _, r in ipairs(RANKS) do order[#order + 1] = r end
    table.sort(order, function(x, y) return #x.title > #y.title end)
    -- CLAUDE build 1037 (#187 PROMPT-DIET-1): a title used only to ADDRESS someone ("Good morning, Captain.", "Captain, report")
    -- is not a question about that rank - its entry stays out (the whole ladder rides every turn anyway)
    local function bound(pos, step)
        while pos >= 1 and pos <= #low and low:sub(pos, pos) == " " do pos = pos + step end
        return pos < 2 or pos >= #low or (",.!?;:"):find(low:sub(pos, pos), 1, true) ~= nil
    end
    for _, r in ipairs(order) do
        local t = string.lower(r.title)
        local i = scrub:find(t, 1, true)
        local asked = false
        while i do
            if not (bound(i - 1, -1) and bound(i + #t, 1)) then asked = true end
            scrub = scrub:sub(1, i - 1) .. string.rep(" ", #t) .. scrub:sub(i + #t)
            i = scrub:find(t, i + #t, true)
        end
        if asked then
            if not (own and own.key == r.key) and not seen[r.key] then
                seen[r.key] = true
                out[#out + 1] = "RANK " .. AI_Influence.RankEntryText(r, commissioned)
            end
        end
    end
    if #out == 0 then return "" end
    return " DOCTRINE (from the fleet's standing orders, relevant to what was just said): " .. table.concat(out, " ")
end

function AI_Influence.DoctrineCoreText()
    local out = {}
    for _, d in ipairs(DOCTRINE) do
        if d.core and (not d.commandArea or (AI_Influence.CommandAreaGuidanceOn and AI_Influence.CommandAreaGuidanceOn())) then
            out[#out + 1] = d.title .. ": " .. (AI_Influence.PriorityDoctrineText and AI_Influence.PriorityDoctrineText(d) or d.text)
        end
    end
    return " STANDING ORDERS FOR ALL OFFICERS: " .. table.concat(out, " ")
end

function AI_Influence.DoctrineTable()
    if not AI_Influence.PriorityDoctrineText then return RANKS, DOCTRINE end
    local policy = {}
    for i, d in ipairs(DOCTRINE) do
        local row = {}; for k, v in pairs(d) do row[k] = v end
        row.text = AI_Influence.PriorityDoctrineText(d); policy[i] = row
    end
    return RANKS, policy
end

-- #597 THE PLAYER'S FIELD MANUAL (Ken 2026-10-22: "a UI element that shows the ranks and their responsibilities ...
-- as well as a blank SMESC op order with instructions ... so the player with zero knowledge of this stuff can read it in
-- game and subsequently issue their own op orders"). Rendered by the hub's DOCTRINE tab. The rank half is built from
-- RANKS (the table the gate enforces), so the manual cannot promise an officer more than the game lets him do.
-- ASCII only (glyphgate). Plain words first, the military term second.
AI_Influence.FIELD_MANUAL = {
    promote = "HOW TO PROMOTE: open a channel to one of YOUR officers (Comm, then Speak to AI) and say it plainly -"
        .. " \"I promote you to Commander\". A higher rank lets the officer command more ships and wings."
        .. " When you enable delegated promotion reviews, a commanding officer can approve a qualified subordinate's"
        .. " next grade within your ceiling through Fleet Personnel."
        -- #886/#887 S1: a reduction is an order from the officer's file, not a line of conversation
        -- Claude live 219 (screen text, UI-22): officers are men and women - the guide says they/their
        .. " A REDUCTION IN RANK is an order, given from the officer's file: CORPS > ROSTER, select them, DISCIPLINE - reduce them,"
        .. " take their ship, relieve them of their post, bar them from promotion and posting (6 to 48 service days), with the cause."
        .. " Press ORDER twice. It is announced, and they answer it in their own words."
        -- #675 SPEC-675: the regulations, and the player's discretion over them
        .. " CAREER REQUIREMENTS OFF: earned qualifications, honours and command record still matter. Your officers review"
        .. " their juniors through the chain. No time or vacancy is required for promotion; rank limits still govern command."
        .. " With full Career requirements, each rank needs a service record to match - decorations, qualifications, command and time in"
        .. " rank (see each officer's record in CORPS > OFFICER ROSTER, under NEXT RANK). An officer whose record does not"
        .. " meet them cannot be promoted yet - they will tell you what is missing. You may still order a FIELD PROMOTION at your"
        .. " own discretion: \"I field promote you to Captain\" or \"I promote you to Captain anyway\" - they then serve as ACTING in"
        .. " the rank, one rank at a time, until their record meets it. They may accept or decline it; nothing is rolled.",
    opord_intro = "AN OPERATION ORDER (OPORD) is how you hand a whole job to an officer at once: what is going on, what"
        .. " you want done, how, with what support, and who is in charge. The five headings spell SMESC. You do not need"
        .. " every line - a short, clear order beats a long vague one. Fill the blanks below in your own words.",
    opord = {
        { head = "1. SITUATION - what is going on",
          blank = "Enemy: ______  (who, how many, where - or 'unknown')\nFriendly: ______  (who else is nearby or helping)\nLimits: ______  (sectors to stay in, factions NOT to attack)",
          how = "Tell the officer what they are walking into. Name the enemy if you know it; say 'unknown' if you do"
              .. " not - the officer will scout. Limits stop surprises: 'stay in Argon Prime', 'do not fire on the Teladi'.",
          ex = { { "Enemy", "Xenon raiders, about six fighters, last seen at the Hatikvah gate",
                   "Who, how many, where. 'Unknown' is a real answer - the officer will scout before committing." },
                 { "Friendly", "the Hatikvah militia patrols the same sector; our miners are working the ice field",
                   "Who to protect and who not to shoot. Name ships or factions; 'none' is fine for a quiet sector." },
                 { "Limits", "stay in Hatikvah's Choice; do not fire on Teladi ships",
                   "Boundaries the officer must not cross - sectors, factions, or 'no boarding'. Leave it out and their rank decides." } } },
        { head = "2. MISSION - one sentence",
          blank = "______ (who) will ______ (do what) at ______ (where) by ______ (when) in order to ______ (why).",
          how = "The single most important line. The WHY matters most: if the plan breaks, the officer uses the why to"
              .. " decide what to do next without asking you. 'In order to keep the miners safe' is a good why.",
          ex = { { "Mission", "your squadron will escort the miners in Hatikvah's Choice until I relieve you, in order to keep them working",
                   "One sentence: who, what, where, until when, and WHY. A different why changes the plan - 'in order to hold the gate' would keep them at the gate instead." } } },
        { head = "3. EXECUTION - how it will be done",
          blank = "Intent: ______  (the purpose, and what 'done' looks like)\nPhase 1: ______  then  Phase 2: ______\nTasks: ______ (which wing or ship does what)\nIf ______ happens, then ______  (the plan B)",
          how = "Intent is what success looks like ('the outpost still stands and the convoy got through'). Phases"
              .. " happen in order. Plan B lines are NOT done now - the officer holds them until the 'if' happens.",
          ex = { { "Intent", "no miner lost and the ore keeps flowing",
                   "The finished picture. When things change, the officer steers by this rather than by the phases." },
                 { "Phase 1 / Phase 2", "phase 1 form up on the miners; phase 2 patrol around the ice field",
                   "Steps in order. The officer moves to the next phase only when the world says this one is done." },
                 { "Tasks", "Alpha wing screens the miners; Beta wing hunts raiders",
                   "Which wing or ship does what. Leave it out and the officer assigns tasks by their own judgement." },
                 { "If ... then (plan B)", "if a Xenon capital ship appears, pull the miners back to the station",
                   "Held in reserve, not done now. One or two branches is plenty; each needs a clear trigger." } } },
        { head = "4. SERVICE AND SUPPORT - keeping it going",
          blank = "Supply: ______  (where to resupply and rearm)\nRepair: ______  (where damaged ships go)",
          how = "Where ships refuel, rearm and repair. Leave it out for a short job; for a long patrol it decides"
              .. " whether the squadron is still fighting tomorrow. Your officers request resupply; only you decide to buy it.",
          ex = { { "Supply", "resupply and rearm at our Basic Trading Station",
                   "A station you own or trust. Needed for long patrols; a short escort can skip it." },
                 { "Repair", "damaged ships return to the Basic Trading Station's docks",
                   "Where a hurt ship goes instead of fighting on. Without it the officer decides when a ship withdraws." } } },
        { head = "5. COMMAND AND SIGNAL - who is in charge",
          blank = "In command: ______\nIf they fall: ______ takes over\nReport: ______  (when to report to you - e.g. on contact, at each phase, when done)",
          how = "Who leads, who takes over if they are lost, and when you want to hear from them. 'Report on contact"
              .. " and when the job is done' is enough for most orders.",
          ex = { { "In command", "you command; your second leads Beta wing",
                   "Who is responsible. Usually the officer you are speaking to." },
                 { "If they fall", "if you fall, your Beta wing leader takes over",
                   "The successor, so the operation survives a loss. Leave it out and the chain of command decides." },
                 { "Report", "report on contact and when relieved",
                   "When you want to hear from them - on contact, at each phase, when done. More reports means more messages." } } },
    },
    issue = "HOW TO ISSUE IT: open a channel to the officer who will lead it and type the order - all five headings in"
        .. " one message, or just the parts you need. They will brief the mission back to you in one sentence, record"
        .. " the phases and plan B as their plan, and give their own orders to the ships under them. Their rank limits"
        .. " what they may do (see the RANKS page): if the job needs more ships or authority than they hold, they will"
        .. " tell you - promote them, or give it to someone senior. To change an order later, send only what changes"
        .. " (a FRAGO); everything else stands.",
    example = "EXAMPLE (typed to a Captain): SITUATION - Xenon raiders have hit our miners in Hatikvah's Choice;"
        .. " the Hatikvah militia is nearby; do not leave Hatikvah's Choice. MISSION - your squadron escorts the"
        .. " miners in Hatikvah's Choice until I relieve you, in order to keep them working. EXECUTION - intent: no"
        .. " miner lost and the ore keeps flowing; phase 1 form up on the miners, phase 2 patrol around them; Alpha"
        .. " wing screens, Beta wing attacks raiders; if a Xenon capital ship appears, pull the miners back to the"
        .. " station. SUPPORT - resupply at our Basic Trading Station. COMMAND - you command; if you fall, your Beta"
        .. " wing leader takes over; report on contact and when relieved.",
    terms = "WORDS YOU WILL HEAR: WARNO - a warning order, 'get ready, an order is coming'. FRAGO - a change to an"
        .. " order already given. INTENT - the purpose and the finished picture. MAIN EFFORT - the part of the plan"
        .. " that matters most. RULES OF ENGAGEMENT - weapons hold (fire only if fired on), weapons tight (only"
        .. " declared enemies, the default), weapons free (any hostile).",
}

-- #678 Ken 2026-10-24: "SMESC is such a large form ... I don't expect the player to bust out a pen or paper or Alt-Tab ...
-- write up your own SMESC so you can copy paste it inside this window". The composer's fields, in SMESC order, and the
-- pure assembler (fields use "id", not "key": the rank table is the only `{ key =` table here - espionage_test counts it): blank lines and empty headings are left out; the result is one order, ready to paste into a comm.
AI_Influence.SMESC_FIELDS = {
    { id = "enemy",    head = "SITUATION", label = "Enemy" },
    { id = "friendly", head = "SITUATION", label = "Friendly" },
    { id = "limits",   head = "SITUATION", label = "Limits" },
    { id = "mission",  head = "MISSION",   label = "Mission", bare = true },
    { id = "intent",   head = "EXECUTION", label = "Intent" },
    { id = "phases",   head = "EXECUTION", label = "Phases" },
    { id = "tasks",    head = "EXECUTION", label = "Tasks" },
    { id = "planb",    head = "EXECUTION", label = "If" , bare = true, prefix = "if " },
    { id = "supply",   head = "SUPPORT",   label = "Supply" },
    { id = "repair",   head = "SUPPORT",   label = "Repair" },
    { id = "command",  head = "COMMAND",   label = "In command" },
    { id = "fall",     head = "COMMAND",   label = "If they fall" },
    { id = "report",   head = "COMMAND",   label = "Report" },
}
function AI_Influence.SmescCompose(draft)
    draft = type(draft) == "table" and draft or {}
    local order, parts = {}, {}
    for _, f in ipairs(AI_Influence.SMESC_FIELDS) do
        local v = tostring(draft[f.id] or ""):gsub("^%s+", ""):gsub("%s+$", "")
        if v ~= "" then
            if not parts[f.head] then parts[f.head] = {}; order[#order + 1] = f.head end
            local p = parts[f.head]
            if f.bare then
                p[#p + 1] = (f.prefix and not v:lower():find("^" .. f.prefix)) and (f.prefix .. v) or v
            else
                p[#p + 1] = f.label:lower() .. ": " .. v
            end
        end
    end
    local out = {}
    for _, h in ipairs(order) do out[#out + 1] = h .. " - " .. table.concat(parts[h], "; ") .. "." end
    return table.concat(out, " ")
end

-- pure: one rank as plain-language lines for the manual (built from the enforced table)
function AI_Influence.FieldManualRank(r)
    if type(r) ~= "table" then return "" end
    local L = {}
    local corps = AI_Influence._corps
    if corps and corps.ncmMode == true then
        L[#L + 1] = "Commands: their own ship and its assigned small craft. Up to " .. AI_Influence.RankShipsText(r)
            .. " other commissioned ship(s) in " .. tostring(r.wings) .. " wing(s)."
    else
        L[#L + 1] = "Commands: " .. tostring(r.command) .. "  (up to " .. AI_Influence.RankShipsText(r) .. " ship(s) besides their own, "
            .. tostring(r.wings) .. " wing(s))"
    end
    L[#L + 1] = "Reports to: " .. tostring(r.reports)
    if type(r.authority) == "table" and #r.authority > 0 then L[#L + 1] = "Decides on their own: " .. table.concat(r.authority, "; ") end
    if type(r.duties) == "table" and #r.duties > 0 then L[#L + 1] = "Responsible for: " .. table.concat(r.duties, "; ") end
    if type(r.approval) == "table" and #r.approval > 0 then L[#L + 1] = "Must ask you first: " .. table.concat(r.approval, "; ") end
    if type(r.unlocks) == "table" and #r.unlocks > 0 then L[#L + 1] = "First rank allowed to order: " .. table.concat(r.unlocks, ", ") end
    -- #761 the regulations for promotion TO this rank (one service day = one game hour of play)
    local _req = AI_Influence.HonoursRequirementsText and AI_Influence.HonoursRequirementsText(r.key)
    if _req and _req ~= "" then
        local full = not AI_Influence.CareerGatesOn or AI_Influence.CareerGatesOn()
        L[#L + 1] = "Promotion to this rank requires: " .. _req .. (full and "  (a service day is one hour of play)" or "")
    end
    return table.concat(L, "\n")
end

log("aic_rank.lua loaded (" .. #RANKS .. " ranks)")
