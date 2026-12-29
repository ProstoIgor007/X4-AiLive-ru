-- aic_harms.lua - #898 SPEC-898 THE GROUNDS LEDGER: dated, attributed harms between realms.
--
-- Why it exists (live 2026-10-27): no council had grounds for a sanction in a quiet galaxy, and the reasons were ours, not the
-- galaxy's. The "7-day" window was 7 game HOURS (GameDay is floor(seconds / 3600)); the record was the 30-slot world-event list,
-- which forgot a spy caught inside its own 5-hour window; four council realms (Vigor, Riptide, Kaori, Trinity) could never be a
-- party; and the grounds code logged only when a pair HAD grounds, so silence could not tell "none" from "never ran".
--
-- What it is: ONE ledger every council reads for "what did they do to us". A HARM is a record that realm (or the player) BY did
-- something to realm (or the player) ON at a known game time: the game saw it (SEEN), or code traced it from what the game saw
-- by a fixed rule (TRACED), or - only if the player allows it - someone reported it (REPORTED). It has a kind, a tier (computed,
-- never stored, never shown), an optional value, a family, and when the victim LEARNED of it (comms are a resource). Rumours,
-- model-made events, plague bulletins, crises, a governor's posture and gossip are never recorded. Obeying is never a harm.
--
-- The LLM decides; this file gives FACTS: dated, attributed lines (never ranked, never "should"), and which harms are legal
-- grounds for which move (warn_sanction, ultimatum, ...). Everything that decides an outcome here is deterministic: tiers,
-- windows, chain and family locks, used marks, comms delay. The answer JSON of the councils does not change.
--
-- Storage: its own guarded cards (#781/#805 never write before reading). An index card (aic_harms) and one shard per victim
-- (aic_harms_v_<id>) and per arms buyer (aic_harms_a_<id>) - a CLOSED set, every token registered when this file loads, so a
-- lost index can never let a shard be written over. Each shard stays under 9,000 bytes by age (windows), folding (exact totals
-- of old harms) and a defined eviction order - and nothing leaves without an ARCHIVE line in the debuglog.
-- Wire: md/ai_influence_galaxynews.xml Harm_emit (and md/aic_harms.xml's levers) raise AIChat.harm, one record per raise, each
-- with a sequence; MD keeps an outbox until this file says (harm_ack) the record is stored, and re-raises on harm_resync.
-- Its own file: aic_uix.lua is far past the editor limit. NEW LUA FILE: a full X4 restart is needed before it runs. Until then
-- every reader keeps its old path (the three states: absent / not ready / ready - section 8.3 of the spec).

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][HARMS] " .. tostring(m)) end end

-- ---------------------------------------------------------------- the knobs (SETTINGS POLITICAL > GRIEVANCES; read at each use)
A.HARMS_V = 1
A.HARMS = {
    ON = true,            -- realms remember harms (OFF: nothing new is recorded; what is on record still counts)
    KEEP_H = 336,         -- harms are remembered for (never shorter than the longest window: HarmsCfg clamps it)
    CLASSES = 2,          -- 1 SEEN, 2 SEEN AND TRACED, 3 ALSO REPORTED
    BLOCK_LINES = 8,      -- harms a council reads (6-12); a harm that backs a listed move is always shown
    WAR_H = 72,           -- a serious harm stays a reason for war for
    ENGAGE = 3,           -- fresh harms call councils: 0 OFF, 4 GRAVE ONLY, 3 SERIOUS AND GRAVE, 2 ALL
    YOU = true,           -- harms involving the player are recorded (never held against him while D1-ECON is NO)
    CHAIN_H = 72,         -- a harm cited in an ultimatum cannot ground a warning by that council for
    YARD_NEWS = 1,        -- who hears that a shipyard armed their enemy: 1 EVERYONE, 2 STATIONS IN THAT SECTOR
    COURIER_H = 2,        -- word of a harm far from the victim's stations arrives after (comms range ON or SATELLITE)
    STACK_N = 3,          -- small harms of one kind by one realm that count as a real harm
    STACK_VAL = 5000000,  -- ...or small losses that add up to this
    -- constants with no row: they decide what counts as evidence or how often a council is called, not how the game feels
    TRACE_H = 6, PRESS_H = 6, ENG_COOL_H = 6, ENG_W = { [4] = 40, [3] = 25, [2] = 10 }, RING_H = 2, RING_MAX = 400,
    SHARD_MAX = 9000, INDEX_MAX = 3000, CARD_OVERHEAD = 160, DEBOUNCE_S = 30, READY_WARN_S = 120,
    BLOCK_CHARS = 1200, LINE_CHARS = 180, MAX_DATED = 6, MAX_REASONS = 3, ACCUSED_MAX = 2, ALLIES_MAX = 2,
    -- fix pass (#898 review): the census runs once its burst of pictures has settled (every realm read, not the first one);
    -- MD's outbox is flushed early past FORCE_SEQ open records; the index and MD's ack go together, batched (ACK_N records or
    -- ACK_S seconds) unless a shard was saved; a migrated record within TWIN_S of a stored one of the same event is that event
    CENSUS_SETTLE_S = 3, FORCE_SEQ = 200, FORCE_GAP_S = 10, ACK_N = 25, ACK_S = 30, TWIN_S = 3600, ULT_KEEP_H = 48,
    -- the engine levers of md/aic_harms.xml (raids, police, yard builds, contested sectors, every council station). Each counts in
    -- the S0 probe from the first load; it RECORDS only once its slice ships, which S0's numbers decide (spec 10.2). Not a
    -- setting: a lever switched on before its numbers are in could flood the councils (the S0 ceiling).
    LEVERS = { yard = false, piracy = false, police = false, contest = false, stations = false },
}
local H = A.HARMS
local REL = function() return A.REL or { ALLY = 0.5, FRIEND = 0.01, ENEMY = -0.01, WAR = -0.1, KILL = -0.32 } end

-- every council realm (the census's own list, with the four the old resolver lacked) - the closed shard set is built from it
A.HARMS_REALMS = { "argon", "antigone", "alliance", "hatikvah", "teladi", "ministry", "paranid", "holyorder", "split", "freesplit",
                   "fallensplit", "boron", "terran", "pioneers", "scaleplate", "buccaneers", "court", "yaki", "kaori", "loanshark",
                   "trinity", "scavenger" }
local REALM = {}
for _, f in ipairs(A.HARMS_REALMS) do REALM[f] = true end
local NEVER = { player = true, xenon = true, khaak = true }   -- never a warner's target here (D1-ECON NO; Xenon/Kha'ak never)

-- F1: ONE resolver - the census realm ids, the static list, the player, the Xenon and the Kha'ak. Anything else is nil.
function A.FacId(x)
    x = tostring(x or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if x == "" or x == "?" then return nil end
    if x == "player" or x == "xenon" or x == "khaak" then return x end
    if REALM[x] then return x end
    if type(A._strat) == "table" and type(A._strat[x]) == "table" then return x end
    return nil
end

-- the merged knobs with their clamps (the econ ones live in aic_econ.lua's A.ECON)
function A.HarmsCfg()
    local E = type(A.ECON) == "table" and A.ECON or {}
    local c = {}
    for k, v in pairs(H) do c[k] = v end
    c.GROUND_H = tonumber(rawget(E, "GROUND_H")) or 168
    c.GROUND_MIN = tonumber(E.GROUND_MIN) or 2
    c.PEACE_H = tonumber(E.PEACE_H) or 0
    c.MAX_ON_TARGET = tonumber(E.MAX_ON_TARGET) or 3
    c.MAX_IN_FORCE = tonumber(E.MAX_IN_FORCE) or 3
    c.FAMILY_H = tonumber(E.FAMILY_H) or 168
    c.PIRACY = E.PIRACY ~= false
    c.POLICE = tonumber(E.POLICE) or 1
    c.YARDS = tonumber(E.YARDS) or 1
    c.CONTEST = E.CONTEST ~= false
    c.FOOTHOLD = tonumber(E.FOOTHOLD) or 1
    c.TOP = math.max(c.GROUND_H, tonumber(c.WAR_H) or 72, c.PEACE_H)
    local keep = tonumber(c.KEEP_H) or 336
    if A.TuneTrimCap then keep = tonumber(A.TuneTrimCap("p_harmsKeep", keep)) or keep end   -- before the saved settings land
    c.keepRaised = keep < c.TOP
    c.KEEP_H = math.max(keep, c.TOP)
    c.RANGE = tonumber(A.RANGE_MODE) or 0
    c.D1 = false   -- #890 D1-ECON: councils may not hold harms against the player until S8 ships and Ken rules YES
    return c
end

-- ---------------------------------------------------------------- the catalogue (spec section 6)
-- t tier (4 GRAVE, 3 SERIOUS, 2 MODERATE, 1 MINOR, 0 history); fam the family (5.4); sup: U reason for war, W warn (pay
-- compensation), S warn (stop trading), D denounce, R reparation/peace facts, F facts only; stack false = never adds up to a
-- ground; pub = public news (known to all at once); big = a MINOR kind against a capital ship or station is SERIOUS;
-- arms = stored in the buyer's arms shard; words = a word, not a deed; future = the feature is not built (no producer may exist);
-- pending = its producer ships with that slice (no producer yet; gate 16 holds both rules).
local function N(h) return math.max(1, math.floor(tonumber(h and h.n) or 1)) end
local function nm(id)
    id = tostring(id or "")
    if id == "" or id == "?" then return "unknown hands" end
    if id == "player" then return "the player" end
    local n = A.FactionName and A.FactionName(id)
    return (n and n ~= "") and tostring(n) or id
end
local function sec(h) return (h.w and h.w ~= "") and h.w or "a sector" end
local function around(h) return (h.w and h.w ~= "") and (" around " .. h.w) or "" end
local function inW(h) return (h.w and h.w ~= "") and (" in " .. h.w) or "" end
-- "our destroyer X" / "3 of our capital ships"; in the third person "Argon Federation's X"
local function obj(h, v, O, single, plural)
    local n = N(h)
    local x = (h.x and h.x ~= "" and n == 1) and h.x or single
    if v == "we" then return (n == 1) and ("our " .. x) or (n .. " of our " .. plural) end
    return (n == 1) and (O .. "'s " .. x) or (n .. " of " .. O .. "'s " .. plural)
end
local function times(h) local n = N(h); return (n == 1) and "" or (" (" .. n .. " times)") end
local function art(name) return (tostring(name):match("^[AEIOUaeiou]") and "an " or "a ") .. tostring(name) end

local KIND = {
    -- combat and territory
    sector_taken = { c = "st", t = 4, fam = "territory", sup = "UWDR", pub = true,
        say = function(h, v, B, O)
            local held = (h.x and h.x ~= "" and h.x ~= B) and (", now held by " .. h.x) or ""
            if v == "we" then return B .. " took " .. sec(h) .. " from us" .. held end
            if v == "acc" then return "we took " .. sec(h) .. " from " .. O end
            return B .. " took " .. sec(h) .. " from " .. O end },
    sector_lost = { c = "sl", t = 0, fam = "territory", sup = "F", pub = true, stack = false,
        say = function(h, v, B, O)
            local held = (h.x and h.x ~= "") and (", now held by " .. h.x) or ""
            if v == "we" then return sec(h) .. " was lost to unknown hands" .. held end
            return sec(h) .. " was lost by " .. O .. held end },
    realm_eliminated = { c = "re", t = 4, fam = "territory", sup = "URF", pub = true, stack = false,
        say = function(h, v, B, O)
            if v == "we" then return ((h.by ~= "?") and (B .. " took our last territory") or "we lost our last territory") end
            if v == "acc" then return "we took the last territory of " .. O end
            return O .. " lost its last territory" .. ((h.by ~= "?") and (" to " .. B) or "") end },
    station_lost = { c = "sx", t = 3, fam = "assets", sup = "UWDR", pub = true,
        say = function(h, v, B, O)
            local verb = (h.cap == 1) and " captured " or " destroyed "
            local o = obj(h, v, O, "station", "stations")
            if v == "we" then return B .. verb .. o .. ((N(h) > 1) and around(h) or inW(h)) end
            if v == "acc" then return "we" .. verb .. obj(h, "they", O, "station", "stations") .. inW(h) end
            return B .. verb .. o .. inW(h) end },
    capital_lost = { c = "cl", t = 3, fam = "assets", sup = "UWDR", pub = true,
        say = function(h, v, B, O)
            if v == "we" then return B .. " destroyed " .. obj(h, v, O, "capital ship", "capital ships") .. around(h) end
            if v == "acc" then return "we destroyed " .. obj(h, "they", O, "capital ship", "capital ships") .. around(h) end
            return B .. " destroyed " .. obj(h, v, O, "capital ship", "capital ships") .. around(h) end },
    show_of_force = { c = "sf", t = 1, sup = "DF", stack = false, words = true, pending = "S5",
        say = function(h, v, B, O)
            if v == "we" then return B .. " sent warships against us in a show of force" .. inW(h) end
            if v == "acc" then return "we sent warships against " .. O .. " in a show of force" end
            return B .. " sent warships against " .. O .. " in a show of force" end },
    player_kill = { c = "pk2", t = 3, fam = "assets", sup = "F", pending = "S6" },
    player_attacked = { c = "pa", t = 1, sup = "F", pending = "S6" },
    -- raids and police
    piracy_kill = { c = "pk", t = 1, fam = "raids", sup = "WDU", big = true,
        say = function(h, v, B, O)
            local n = N(h)
            local what = (n == 1) and ((h.x and h.x ~= "") and h.x or "ship") or (n .. " ships")
            if v == "we" then return B .. " raiders destroyed " .. ((n == 1) and ("our " .. what) or (n .. " of our ships")) .. around(h) end
            if v == "acc" then return "our raiders destroyed " .. ((n == 1) and ("a " .. O .. " ship") or (n .. " " .. O .. " ships")) .. around(h) end
            return B .. " raiders destroyed " .. ((n == 1) and ("a " .. O .. " ship") or (n .. " " .. O .. " ships")) .. around(h) end },
    plundered = { c = "pl", t = 1, fam = "raids", sup = "F", pending = "S6" },
    smuggling = { c = "sm", t = 1, fam = "police", sup = "WD",
        say = function(h, v, B, O)
            if v == "we" then return B .. " ships were caught carrying goods forbidden in our space" .. times(h) end
            if v == "acc" then return "our ships were caught carrying goods forbidden in " .. O .. " space" .. times(h) end
            return B .. " ships were caught smuggling into " .. O .. " space" .. times(h) end },
    police_kill = { c = "po", t = 1, fam = "police", sup = "WD", big = true,
        say = function(h, v, B, O)
            if v == "we" then return B .. " police destroyed " .. obj(h, v, O, "ship", "ships") .. around(h) end
            if v == "acc" then return "our police destroyed " .. obj(h, "they", O, "ship", "ships") .. around(h) end
            return B .. " police destroyed " .. obj(h, v, O, "ship", "ships") .. around(h) end },
    traffic_harass = { c = "th", t = 2, fam = "police", sup = "WDF", pub = true,
        say = function(h, v, B, O)
            local what = (h.x and h.x ~= "") and (" (" .. h.x .. ")") or ""
            if v == "we" then return B .. " patrols harassed our shipping" .. around(h) .. what .. times(h) end
            if v == "acc" then return "our patrols harassed " .. O .. " shipping" .. around(h) .. what .. times(h) end
            return B .. " patrols harassed " .. O .. " shipping" .. around(h) .. what .. times(h) end },
    -- arms (stored in the BUYER's arms shard; the victims are the council realms at war with the buyer: atw)
    warship_sold = { c = "ws", t = 3, fam = "arms", sup = "SWUD", arms = true, pub = true, stop = true,
        say = function(h, v, B, O)
            if v == "we" then return B .. " sold a warship to " .. O .. ", with whom we are at war" end
            if v == "acc" then return "we sold a warship to " .. O end
            return B .. " sold a warship to " .. O end },
    warship_given = { c = "wg", t = 3, fam = "arms", sup = "SWUD", arms = true, pub = true, stop = true,
        say = function(h, v, B, O)
            if v == "we" then return B .. " gave a warship to " .. O .. ", with whom we are at war" end
            if v == "acc" then return "we gave a warship to " .. O end
            return B .. " gave a warship to " .. O end },
    yard_built = { c = "yb", t = 1, fam = "arms", sup = "DF", arms = true, pub = true, bigTier = 2,
        say = function(h, v, B, O)
            local n = N(h)
            local what = (n == 1) and "a warship" or (n .. " warships")
            if v == "we" then return art(B) .. " shipyard" .. inW(h) .. " built " .. what .. " for " .. O .. ", with whom we are at war" end
            if v == "acc" then return "our shipyards built " .. what .. " for " .. O end
            return art(B) .. " shipyard built " .. what .. " for " .. O end },
    player_arms = { c = "pam", t = 3, fam = "arms", sup = "F", arms = true, pub = true,
        say = function(h, v, B, O)
            local n = N(h)
            local what = (n == 1) and "a warship" or (n .. " warships")
            if v == "we" then return B .. " delivered " .. what .. " to " .. O .. ", with whom we are at war" end
            if v == "acc" then return "we delivered " .. what .. " to " .. O end
            return B .. " delivered " .. what .. " to " .. O end },
    aid_to_enemy = { c = "ae", t = 2, fam = "arms", sup = "WD", arms = true, pending = "S5 (#890 A3)" },
    -- espionage
    spy_caught = { c = "sc", t = 3, fam = "espionage", sup = "WUD", pub = true,
        say = function(h, v, B, O)
            local who = (h.x and h.x ~= "") and (" (" .. h.x .. ")") or ""
            if v == "we" then return art(B) .. " spy was caught inside our realm" .. who end
            if v == "acc" then return "our agent was caught inside " .. O .. who end
            return art(B) .. " spy was caught inside " .. O end },
    spy_in_your_org = { c = "so", t = 3, fam = "espionage", sup = "F", pending = "S6" },
    your_spy_caught = { c = "ys", t = 3, fam = "espionage", sup = "F", pending = "S6" },
    intel_traced = { c = "it", t = 2, fam = "espionage", sup = "F", pending = "S6" },
    officer_turned = { c = "ot", t = 3, fam = "espionage", sup = "F", pending = "S6" },
    leak_traced = { c = "lt", t = 3, fam = "espionage", sup = "WUD", future = true },
    -- SPEC-BLUFF-01 G1 (aic_replygate.lua BluffCaught): the player claimed the authority of a realm's own command to one of its officers
    bluff_caught = { c = "bc", t = 1, fam = "espionage", sup = "F",
        say = function(h, v, B, O)
            if v == "we" then return B .. " claimed the authority of our own command to get classified material from one of our officers" .. times(h) end
            if v == "acc" then return "we claimed the authority of " .. O .. "'s command to get classified material from one of its officers" .. times(h) end
            return B .. " claimed the authority of " .. O .. "'s command to get classified material" .. times(h) end },
    -- defection and capture (the player's column)
    captain_defected = { c = "cd", t = 3, fam = "assets", sup = "F", pending = "S6" },
    ship_boarded = { c = "sb", t = 3, fam = "assets", sup = "F", pending = "S6" },
    ship_surrendered = { c = "ss", t = 3, fam = "assets", sup = "F", pub = true,
        say = function(h, v, B, O)
            local x = (h.x and h.x ~= "") and (" (" .. h.x .. ")") or ""
            if v == "we" then return B .. " forced the surrender of our ship" .. x .. inW(h) end
            if v == "acc" then return "our forces accepted the surrender of " .. O .. "'s ship" .. x .. inW(h) end
            return B .. " took " .. O .. "'s ship as a prize" .. x .. inW(h) end },
    quarter_broken = { c = "qb", t = 2, fam = "defiance", sup = "DF", stack = false,
        say = function(h, v, B, O)
            local x = (h.x and h.x ~= "") and (" aboard " .. h.x) or ""
            if v == "we" then return B .. " broke their safe-passage word to our captured crew" .. x end
            if v == "acc" then return "we broke our safe-passage pledge to " .. O .. "'s crew" .. x end
            return B .. " broke their safe-passage word to " .. O .. "'s crew" .. x end },
    -- money
    contract_failed = { c = "cf", t = 1, sup = "F", pending = "S6" },
    contract_revoked = { c = "cr", t = 1, sup = "F", pending = "S6" },
    dues_overdue = { c = "do", t = 2, sup = "F", pending = "S6" },
    loan_default = { c = "ld", t = 3, sup = "F", pending = "S6" },
    supply_broken = { c = "su", t = 2, sup = "F", pending = "S6" },
    supply_unpaid = { c = "sp", t = 2, fam = "duties", sup = "DF",
        say = function(h, v, B, O)
            if v == "we" then return B .. " failed to pay us owed supply contract premiums" .. times(h) end
            if v == "acc" then return "we failed to pay " .. O .. " owed supply contract premiums" .. times(h) end
            return B .. " failed to pay " .. O .. " owed supply contract premiums" .. times(h) end },
    tribute_short = { c = "ts", t = 2, fam = "duties", sup = "DF",
        say = function(h, v, B, O)
            if v == "we" then return B .. " paid us short tribute" .. times(h) end
            if v == "acc" then return "we paid " .. O .. " short tribute" .. times(h) end
            return B .. " paid " .. O .. " short tribute" end },
    demand_broken = { c = "db", t = 2, fam = "defiance", sup = "DF", stack = false,
        say = function(h, v, B, O)
            local x = (h.x and h.x ~= "") and (": a warship deal with " .. h.x .. " after giving in") or ""
            if v == "we" then return B .. " broke its word to us" .. x end
            if v == "acc" then return "we broke our word to " .. O .. x end
            return B .. " broke its word to " .. O .. x end },
    covenant_broken = { c = "cv", t = 3, fam = "duties", sup = "WDF", stack = false, pub = true,
        say = function(h, v, B, O)
            local x = (h.x and h.x ~= "") and (" on " .. h.x) or ""
            if v == "we" then return B .. " broke its warship end-use covenant with us" .. x end
            if v == "acc" then return "we broke our warship end-use covenant with " .. O .. x end
            return B .. " broke its warship end-use covenant with " .. O .. x end },
    -- diplomacy and duties
    ultimatum = { c = "ul", t = 1, sup = "DF", stack = false, words = true, pub = true,
        say = function(h, v, B, O)
            if v == "we" then return B .. " issued us an ultimatum" end
            if v == "acc" then return "we issued " .. O .. " an ultimatum" end
            return B .. " issued " .. O .. " an ultimatum" end },
    -- P2 is PENDING (fix pass, laws review #7): no move lets a realm answer an ultimatum, so a lapse is the issuer's own choice not
    -- to declare war - never a wrong by its target. It returns with an "answer the ultimatum" move (a ruling for Ken).
    ultimatum_ignored = { c = "ui", t = 2, sup = "DF", stack = false, pub = true, pending = "S5 (an answer move)",
        say = function(h, v, B, O)
            if v == "we" then return B .. " let our ultimatum lapse unanswered" end
            if v == "acc" then return "we let " .. O .. "'s ultimatum lapse unanswered" end
            return B .. " let " .. O .. "'s ultimatum lapse unanswered" end },
    denounced = { c = "dn", t = 1, sup = "D", stack = false, words = true, pub = true,
        say = function(h, v, B, O)
            if v == "we" then return B .. " denounced us" end
            if v == "acc" then return "we denounced " .. O end
            return B .. " denounced " .. O end },
    war_declared = { c = "wd", t = 4, sup = "RF", stack = false, pub = true,
        say = function(h, v, B, O)
            if v == "we" then return B .. " declared war on us" end
            if v == "acc" then return "we declared war on " .. O end
            return B .. " declared war on " .. O end },
    peace_refused = { c = "pr", t = 1, sup = "DF", stack = false, words = true, pub = true,
        say = function(h, v, B, O)
            if v == "we" then return B .. " refused our offer of peace" end
            if v == "acc" then return "we refused " .. O .. "'s offer of peace" end
            return B .. " refused " .. O .. "'s offer of peace" end },
    envoy_killed = { c = "ek", t = 3, fam = "envoys", sup = "WUD", pending = "S5 (killer read: open item 4)" },
    envoy_refused = { c = "er", t = 2, fam = "envoys", sup = "D", future = true },
    sanction_defied = { c = "sd", t = 2, fam = "defiance", sup = "F", stack = false,
        say = function(h, v, B, O)
            if v == "we" then return B .. " defied our demand" end
            if v == "acc" then return "we defied " .. O .. "'s demand" end
            return B .. " defied " .. O .. "'s demand" end },
    pact_voided = { c = "pv", t = 2, sup = "WD", future = true },
    rebellion = { c = "rb", t = 4, fam = "duties", sup = "UF", stack = false, pub = true,
        say = function(h, v, B, O)
            if v == "we" then return B .. " rose against us and broke its oath by force" end
            if v == "acc" then return "we rose against " .. O .. " and broke our oath by force" end
            return B .. " rose against " .. O end },
    oath_renounced = { c = "or", t = 3, fam = "duties", sup = "DUF", stack = false, pub = true,
        say = function(h, v, B, O)
            if v == "we" then return B .. " renounced its oath to us" end
            if v == "acc" then return "we renounced our oath to " .. O end
            return B .. " renounced its oath to " .. O end },
    call_refused = { c = "cx", t = 2, fam = "duties", sup = "DF",
        say = function(h, v, B, O)
            if v == "we" then return B .. " refused our call to arms" end
            if v == "acc" then return "we refused " .. O .. "'s call to arms" end
            return B .. " refused " .. O .. "'s call to arms" end },
    alliance_broken = { c = "ab", t = 2, sup = "DF", stack = false, pub = true,
        say = function(h, v, B, O)
            if v == "we" then return B .. " broke its alliance with us" end
            if v == "acc" then return "we broke our alliance with " .. O end
            return B .. " broke its alliance with " .. O end },
    sector_contested = { c = "sn", t = 2, fam = "territory", sup = "WD", pub = true,
        say = function(h, v, B, O)
            if v == "we" then return B .. " began contesting " .. sec(h) end
            if v == "acc" then return "we began contesting " .. sec(h) .. ", held by " .. O end
            return B .. " began contesting " .. O .. "'s " .. sec(h) end },
    foothold_grew = { c = "fg", t = 1, fam = "encroachment", sup = "DF",
        say = function(h, v, B, O)
            local x = (h.x and h.x ~= "") and (" (" .. h.x .. ")") or ""
            if v == "we" then return B .. " built more stations in our sectors" .. x end
            if v == "acc" then return "we built more stations in " .. O .. " sectors" .. x end
            return B .. " built more stations in " .. O .. " sectors" .. x end },
    -- the player's conduct (recorded only; ruling R7)
    friendly_fire = { c = "ff", t = 1, sup = "F", pending = "S6" },
    shakedown = { c = "sk", t = 1, sup = "F", pending = "S6" },
    contraband_found = { c = "cb", t = 1, sup = "F", pending = "S6" },
    security_incident = { c = "si", t = 1, sup = "F", pending = "S6" },
    relation_hit = { c = "rh", t = 1, sup = "F", pending = "S6" },
}
A.HARMS_KIND = KIND
local BYCODE = {}
for k, K in pairs(KIND) do K.k = k; BYCODE[K.c] = k end
A.HARMS_BYCODE = BYCODE
-- S5: a council's applied words and moves (md Strat_apply answers AIChat.strat_applied) are harms against their target
A.HARMS_STRAT_WORDS = { ultimatum = "ultimatum", denounce = "denounced", declare_war = "war_declared", refuse_peace = "peace_refused",
                        break_alliance = "alliance_broken" }
-- MD wire kinds that Lua turns into catalogue kinds by rule (4.11: an heir is not a taker)
A.HARMS_WIRE = { sector_flip = { "sector_taken", "sector_lost" }, realm_elim = { "realm_eliminated" } }
-- dedupe precedence on one death or capture (3.1): the record keeps the kind that comes first
A.HARMS_PRECEDENCE = { station_lost = 1, capital_lost = 2, piracy_kill = 3, player_kill = 4, player_attacked = 5, plundered = 5 }
-- what the council's facts never contain (6.9): any such kind is refused at the door
local NEVER_KINDS = { contagion = true, crisis = true, posture = true, pact = true, gossip = true, shift = true, intel = true }
-- 5.3 proportionality: which move each harm may support, and how it is used up. A new move adds its row here and calls
-- A.HarmsGrounds(fac, target, "<move>", now); gate 18 checks this table against the spec's.
A.HARMS_MOVE_RULE = {
    denounce = { built = true, min = 0, cite = "victim and allies", used = false },
    warn_sanction = { built = true, min = "GROUND_MIN", cite = "victim", used = "e" },
    warn_stop = { built = true, min = 3, cite = "victim", used = "e", kinds = { warship_sold = true, warship_given = true } },
    sanction_follow = { built = true, used = false },   -- impose / tighten / lift / comply / defy: they follow the warning
    ultimatum = { built = true, min = 3, cite = "victim", used = "w" },
    declare_war = { built = true, cite = "victim", used = "w" },
    demand_reparations = { built = true, min = 1, cite = "victim", used = false },
    break_alliance = { built = true, min = 0, cite = "victim", used = false },
    reinforce_front = { built = true, used = false },
    banker = { built = true, used = false },
    demand_extradition = { future = true, min = 3, used = "e" },
    expel_envoy = { future = true, min = 3, used = "e" },
    recall_agents = { future = true, used = false },
    end_trade_pact = { future = true, used = false },
    suzerain_moves = { future = true, min = 2, used = "e" },
}

-- ---------------------------------------------------------------- pure helpers
local function hrs(dt) return math.floor((tonumber(dt) or 0) / 3600) end
-- hours only (memory: a span counts game HOURS)
function A.HarmsAgo(dt)
    dt = tonumber(dt) or 0
    if dt < 3600 then return "within the hour" end
    local n = hrs(dt)
    return (n == 1) and "1 hour ago" or (n .. " hours ago")
end
function A.HarmsSpan(t0, t, now)
    t0, t, now = tonumber(t0) or 0, tonumber(t) or 0, tonumber(now) or 0
    local a, b = hrs(now - t), hrs(now - t0)
    if a == b then return A.HarmsAgo(now - t) end
    if now - t < 3600 then return "under an hour to " .. b .. " hours ago" end
    return a .. " to " .. b .. " hours ago"
end
local function kindOf(h) return KIND[tostring(h and h.k or "")] end
local function rankC(c) return (c == "R") and 3 or ((c == "I") and 2 or 1) end
local ATTR = { O = "seen", I = "traced", R = "reported by our agents" }
local function shardOf(h)
    local K = kindOf(h)
    return "aic_harms_" .. ((K and K.arms) and "a_" or "v_") .. tostring(h.on)
end
A.HarmsShardOf = shardOf

-- the tier BEFORE stacking (5.1 / 5.2): station_lost strategic = GRAVE, other stations SERIOUS; a MINOR kind against a capital
-- ship or a station is SERIOUS from the start; a yard's L/XL build is MODERATE
local function baseTier(h)
    local K = kindOf(h)
    if not K then return 0 end
    if h.k == "station_lost" then return (tonumber(h.s) == 1) and 4 or 3 end
    if K.bigTier and tonumber(h.b) == 1 then return K.bigTier end
    if K.big and tonumber(h.b) == 1 then return 3 end
    return K.t
end
A.HarmsBaseTier = baseTier
-- may this MINOR kind add up into a ground under the current settings? (words, a show of force, yard builds and footholds as
-- FACTS never do)
local function stacksToGround(h, cfg)
    local K = kindOf(h)
    if not K or K.stack == false or K.words then return false end
    if h.k == "yard_built" then return (tonumber(cfg.YARDS) or 1) == 2 end
    if h.k == "foothold_grew" then return (tonumber(cfg.FOOTHOLD) or 1) == 2 end
    return true
end
-- the tier after stacking: MINOR becomes MODERATE when, inside the ground window, the records of that (by, on, kind) reach
-- STACK_N occurrences or STACK_VAL credits. Never further: no pile of small harms is a reason for war.
function A.HarmsTier(h, list, now, cfg)
    local t = baseTier(h)
    if t ~= 1 or not stacksToGround(h, cfg) then return t end
    local gw = (tonumber(cfg.GROUND_H) or 168) * 3600
    local n, v = 0, 0
    for _, r in ipairs(list or {}) do
        if r.k == h.k and r.by == h.by and r.on == h.on and tonumber(r.f) ~= 1 and (tonumber(now) or 0) - (tonumber(r.t) or 0) <= gw then
            n, v = n + N(r), v + (tonumber(r.val) or 0)
        end
    end
    if n == 0 then n, v = N(h), tonumber(h.val) or 0 end
    if n >= (tonumber(cfg.STACK_N) or 3) or v >= (tonumber(cfg.STACK_VAL) or 5000000) then return 2 end
    return 1
end

-- when the victim learns of it (4.13): at once with comms range OFF, or for one in a sector where the victim holds a station (vs,
-- set by the producer: its own sector, its own realm, a public deal); else when word has travelled (the courier delay, until
-- #751's messengers carry it for real). kn = "p" (public) is what THIRD parties - the victim's allies - may read, at tk as well.
function A.HarmsKnownAt(victim, h, cfg)
    local t = tonumber(h.t) or 0
    if (tonumber(cfg.RANGE) or 0) == 0 or tonumber(h.vs) == 1 then return t end
    return t + (tonumber(cfg.COURIER_H) or 2) * 3600
end

-- the stacking key: MINOR/MODERATE of one kind by one realm against one victim per game day; at war, capital losses and
-- (non-strategic) station losses too - a hot war loses 17-25 fight ships a side in 2 h (the #766e header)
local function stackKey(h, cfg)
    local K = kindOf(h)
    if not K or K.stack == false or tonumber(h.f) == 1 then return nil end
    local bt = baseTier(h)
    local atWar = h.r ~= nil and tonumber(h.r) <= REL().WAR
    -- losses to unknown hands stack per day too (fix pass, engine #13): they are never a ground, and one record each pushed real
    -- grounds out of the victim's shard
    local loss = h.k == "capital_lost" or (h.k == "station_lost" and tonumber(h.s) ~= 1)
    local ok = (bt >= 1 and bt <= 2) or (bt == 3 and (atWar or h.by == "?") and loss)
    if not ok then return nil end
    return h.k .. "|" .. tostring(h.by) .. "|" .. tostring(h.on) .. "|" .. math.floor((tonumber(h.t) or 0) / 86400) .. "|" .. tostring(h.b or 0) .. "|" .. tostring(h.cap or 0)
end

local function joinSrc(a, b)
    a, b = tostring(a or ""), tostring(b or "")
    if a == "" then return b end
    if b == "" or ("+" .. a .. "+"):find("+" .. b .. "+", 1, true) then return a end
    return a .. "+" .. b
end

-- pure: one harm into a shard's list -> list, how ("dup" | "stack" | "new"), the record it landed in.
-- Dedupe first (3.1): one event is one harm - the key is the victim's object and the event, never the kind; on a collision the
-- kind that comes first in PRECEDENCE stays, the producers are joined, the higher value is kept (never the sum).
function A.HarmsAdd(list, h, now, cfg)
    list = type(list) == "table" and list or {}
    if h.dk and h.dk ~= "" then
        for _, r in ipairs(list) do
            if r.dk == h.dk then
                local pa, pb = A.HARMS_PRECEDENCE[r.k] or 9, A.HARMS_PRECEDENCE[h.k] or 9
                local kept = r.k
                if pb < pa then
                    r.k = h.k; kept = h.k
                    r.s, r.b, r.cap = h.s or r.s, h.b or r.b, h.cap or r.cap
                    if h.by and h.by ~= "?" then r.by = h.by end
                end
                r.src = joinSrc(r.src, h.src)
                if h.val and (not r.val or tonumber(h.val) > tonumber(r.val)) then r.val = tonumber(h.val) end
                -- whichever producer landed first, a strategic station stays strategic and a capture stays a capture (engine #5)
                for _, f in ipairs({ "s", "b", "cap" }) do
                    local m = math.max(tonumber(r[f]) or 0, tonumber(h[f]) or 0)
                    if m > 0 then r[f] = m end
                end
                return list, "dup", r, kept
            end
        end
    end
    local key = stackKey(h, cfg)
    if key then
        for _, r in ipairs(list) do
            if stackKey(r, cfg) == key then
                r.n = N(r) + N(h)
                if h.val then r.val = (tonumber(r.val) or 0) + tonumber(h.val) end
                r.t0 = math.min(tonumber(r.t0) or r.t, tonumber(h.t0) or h.t)
                if (tonumber(h.t) or 0) >= (tonumber(r.t) or 0) then
                    r.t = h.t; r.x = h.x or r.x; r.dk = h.dk or r.dk; r.w = h.w or r.w; r.wm = h.wm or r.wm
                end
                r.tk = math.min(tonumber(r.tk) or r.t, tonumber(h.tk) or h.t)
                r.src = joinSrc(r.src, h.src)
                return list, "stack", r
            end
        end
    end
    list[#list + 1] = h
    return list, "new", h
end

-- ---------------------------------------------------------------- pack / size / trim (section 7)
function A.HarmsPack(h, now, cfg, inShard)
    local t = {}
    for k, v in pairs(h) do
        if type(k) == "string" and k:sub(1, 1) ~= "_" then t[k] = v end
    end
    if inShard then t.on = nil end   -- the shard's token names it (aic_harms_v_<on> / aic_harms_a_<on>)
    local t0 = tonumber(t.t0) or tonumber(t.t)
    if tonumber(t.tk) == t0 then t.tk = nil end
    if t.t0 == t.t then t.t0 = nil end
    if tonumber(t.n) == 1 then t.n = nil end
    if t.c == "O" then t.c = nil end
    t.kn = nil   -- derived from the kind (KIND.pub) when it is read
    for _, k in ipairs({ "eng", "f", "apx", "vs", "s", "b", "cap", "aq", "rq" }) do if tonumber(t[k]) == 0 then t[k] = nil end end
    t.vs = nil   -- vs only decided tk
    if t.wm and now and cfg and (tonumber(now) - (tonumber(t.t) or 0)) > (tonumber(cfg.TRACE_H) or 6) * 3600 then t.wm = nil end
    -- the dedupe key only while a duplicate of the same event can still arrive (the producers raise it within seconds)
    if t.dk and now and cfg and (tonumber(now) - (tonumber(t.t) or 0)) > (tonumber(cfg.RING_H) or 2) * 3600 then t.dk = nil end
    local K = KIND[tostring(t.k)]
    if K and K.c then t.k = K.c end   -- the kind as its code (st, pk, ...)
    for _, k in ipairs({ "u", "uw", "es", "atw" }) do if type(t[k]) == "table" and next(t[k]) == nil then t[k] = nil end end
    return t
end
function A.HarmsUnpack(p, on)
    local h = {}
    for k, v in pairs(type(p) == "table" and p or {}) do h[k] = v end
    if h.on == nil and on then h.on = on end
    h.t = tonumber(h.t) or 0
    h.t0 = tonumber(h.t0) or h.t
    h.tk = tonumber(h.tk) or h.t0
    h.n = tonumber(h.n) or 1
    h.c = h.c or "O"
    if h.k and not KIND[h.k] and BYCODE[h.k] then h.k = BYCODE[h.k] end   -- the code back to the kind
    h.kn = (KIND[tostring(h.k)] and KIND[tostring(h.k)].pub) and "p" or "v"
    for _, k in ipairs({ "eng", "f", "apx" }) do h[k] = tonumber(h[k]) or 0 end
    if type(h.u) ~= "table" then h.u = nil end
    if type(h.uw) ~= "table" then h.uw = nil end
    if type(h.es) ~= "table" then h.es = nil end
    return h
end

-- a deterministic JSON length (the shard budget, without needing the codec; gate 10 checks it against the real codec)
local function jlen(v)
    local tv = type(v)
    if tv == "string" then
        local n = 2
        for i = 1, #v do local b = v:byte(i); n = n + ((b == 34 or b == 92) and 2 or ((b < 32) and 6 or 1)) end
        return n
    elseif tv == "number" then
        if v == math.floor(v) and math.abs(v) < 1e15 then return #string.format("%d", v) end
        return #string.format("%.14g", v)
    elseif tv == "boolean" then return v and 4 or 5
    elseif tv == "table" then
        local n, isArr = 2, (#v > 0 or next(v) == nil)
        local cnt = 0
        if isArr then for _, x in ipairs(v) do n = n + jlen(x); cnt = cnt + 1 end
        else for k, x in pairs(v) do n = n + jlen(tostring(k)) + 1 + jlen(x); cnt = cnt + 1 end end
        return n + math.max(0, cnt - 1)
    end
    return 4
end
A.HarmsJsonLen = jlen
function A.HarmsShardSize(list, now, cfg)
    local n = tonumber(cfg and cfg.CARD_OVERHEAD) or 320
    local packed = {}
    for i, h in ipairs(list or {}) do packed[i] = A.HarmsPack(h, now, cfg, true) end
    return n + jlen(packed), packed
end

local function foldable(h) return not (h.k == "sector_taken" or h.k == "realm_eliminated" or h.k == "sector_lost") end
-- pure: the shard trimmed BY AGE (7.3) -> list, archived { {h = record, why = words} }.
-- 1 inside TOP every record stays; 2 past TOP records fold into one per (kind, by), with exact totals (sector_taken,
-- sector_lost and realm_eliminated stay one per sector); 3 past KEEP_H archived; 4 over the budget, archived in a fixed order -
-- GRAVE inside the window never. Nothing leaves without an entry in `archived` (the live wrapper logs each).
function A.HarmsTrim(list, now, cfg)
    now = tonumber(now) or 0
    local TOP, KEEP, GW = cfg.TOP * 3600, cfg.KEEP_H * 3600, cfg.GROUND_H * 3600
    local out, arch, folds = {}, {}, {}
    for _, h in ipairs(list or {}) do
        local age = now - (tonumber(h.t) or 0)
        if age > KEEP then
            arch[#arch + 1] = { h = h, why = "past " .. cfg.KEEP_H .. " h" }
        elseif (tonumber(h.f) == 1 or age > TOP) and foldable(h) then
            local key = tostring(h.k) .. "|" .. tostring(h.by)
            local F = folds[key]
            if not F then
                F = { id = h.id, k = h.k, by = h.by, on = h.on, n = 0, t0 = tonumber(h.t0) or h.t, t = h.t, f = 1, c = h.c, x = h.x, w = h.w,
                      s = h.s, cap = h.cap, src = h.src }
                folds[key] = F
                out[#out + 1] = F
            end
            F.n = F.n + N(h)
            if h.val then F.val = (tonumber(F.val) or 0) + tonumber(h.val) end
            F.t0 = math.min(tonumber(F.t0) or F.t, tonumber(h.t0) or h.t)
            if (tonumber(h.t) or 0) > (tonumber(F.t) or 0) then F.t = h.t; F.x = h.x or F.x; F.w = h.w or F.w end
        else
            out[#out + 1] = h
        end
    end
    local size = A.HarmsShardSize(out, now, cfg)
    if size > cfg.SHARD_MAX then
        local function tierOf(h) return A.HarmsTier(h, out, now, cfg) end
        local steps = {
            { why = "budget: folded history", test = function(h) return tonumber(h.f) == 1 end },
            { why = "budget: minor, outside the window", test = function(h) return tierOf(h) <= 1 and now - h.t > GW end },
            { why = "budget: moderate, outside the window", test = function(h) return tierOf(h) == 2 and now - h.t > GW end },
            { why = "WINDOW EVICTION minor", test = function(h) return tierOf(h) <= 1 end, evict = true },
            { why = "WINDOW EVICTION moderate", test = function(h) return tierOf(h) == 2 end, evict = true },
            { why = "WINDOW EVICTION serious", test = function(h) return tierOf(h) == 3 end, evict = true, err = true },
        }
        for _, st in ipairs(steps) do
            while size > cfg.SHARD_MAX do
                local bi
                for i, h in ipairs(out) do
                    if st.test(h) and (not bi or (tonumber(h.t) or 0) < (tonumber(out[bi].t) or 0)) then bi = i end
                end
                if not bi then break end
                local h = table.remove(out, bi)
                arch[#arch + 1] = { h = h, why = st.why, evict = st.evict, err = st.err }
                size = A.HarmsShardSize(out, now, cfg)
            end
        end
    end
    return out, arch
end

-- ---------------------------------------------------------------- what a harm may support (5.3) and why it does not
-- the pair now, from the census pictures and the econ record (ctx.pair supplies the econ part; a fixture in the gate)
local function relNow(strat, a, b)
    local p = type(strat) == "table" and strat[a] or nil
    return p and tonumber((p.rels or {})[b]) or nil
end
local function lockedNow(strat, a, b)
    local p = type(strat) == "table" and strat[a] or nil
    return p and (p.relLocked or {})[b] == true or false
end
-- chain e (a warning) lives in u[fac] = "e:<t>"; chain w (an ultimatum) in uw[fac] = <t>, BESIDE it - an ultimatum never
-- overwrites the warning that came before it (fix pass, laws review #3: the e history is what keeps a second warning off the
-- same harm once the ultimatum's p_chainH has passed)
local function markOf(h, fac)
    local u = type(h.u) == "table" and h.u[fac] or nil
    if not u then return nil, nil end
    local ch, t = tostring(u):match("^(%a):(%-?[%d%.]+)$")
    return ch, tonumber(t)
end
local function eOf(h, fac) local ch, t = markOf(h, fac); if ch == "e" then return t or 0 end; return nil end
local function wOf(h, fac)
    local w = type(h.uw) == "table" and tonumber(h.uw[fac]) or nil
    if w then return w end
    local ch, t = markOf(h, fac)   -- a record written before the fix pass kept chain w in u
    if ch == "w" then return t or 0 end
    return nil
end
local function esOf(h, fac)
    local e = type(h.es) == "table" and h.es[fac] or nil
    if not e then return nil, nil end
    local s, t = tostring(e):match("^(%a):?(%-?[%d%.]*)$")
    return s, tonumber(t)
end
A.HarmsMark, A.HarmsEs, A.HarmsMarkE, A.HarmsMarkW = markOf, esOf, eOf, wOf

-- pure: nil when harm h is a ground for council `fac` to warn its harmer now (mode "warn" pay_compensation, "stop" stop
-- trading); else the reason code. ctx = { now, cfg, strat, fam, peace, pair = function(fac, g) -> {quietH, rec, inForce,
-- onTarget, vassal} | nil, list = the record list the tier is stacked over }
function A.HarmsClassify(h, fac, ctx, mode)
    local now, cfg = ctx.now, ctx.cfg
    local K = kindOf(h)
    local by = tostring(h.by or "")
    if not K then return "facts" end
    if tonumber(h.f) == 1 then return "old" end
    if by == "?" or by == "" then return "unknown" end
    if by == fac then return "facts" end
    if rankC(h.c) > (tonumber(cfg.CLASSES) or 2) then return "class" end
    if by == "player" then
        if not cfg.D1 then return "never" end   -- R7: D1-ECON NO - recorded, never held against him
        if not (ctx.youOnT and (tonumber(h.t) or 0) > tonumber(ctx.youOnT)) then return "never" end   -- L5: only what he did after he turned it on
    end
    if (tonumber(h.tk) or tonumber(h.t) or 0) > now then return "unknown_yet" end
    -- what the kind may support, and the settings that make a kind facts only
    if h.k == "yard_built" and (tonumber(cfg.YARDS) or 1) < 2 then return "yards" end
    if h.k == "foothold_grew" and (tonumber(cfg.FOOTHOLD) or 1) < 2 then return "foothold" end
    if h.k == "piracy_kill" and not cfg.PIRACY then return "raids" end
    if h.k == "smuggling" and (tonumber(cfg.POLICE) or 1) < 1 then return "police" end
    if h.k == "police_kill" and (tonumber(cfg.POLICE) or 1) < 2 then return "police" end
    if h.k == "sector_contested" and not cfg.CONTEST then return "contest" end
    if K.words then return "words" end
    if K.fam == "defiance" then return "defiance" end
    local supW = K.sup:find("W", 1, true) or (h.k == "yard_built") or (h.k == "foothold_grew")
    if mode == "stop" and not (K.stop and K.sup:find("S", 1, true)) then return "facts" end
    if not supW then return "facts" end
    if now - (tonumber(h.t) or 0) > (tonumber(cfg.GROUND_H) or 168) * 3600 then return "old" end
    local te, tw = eOf(h, fac), wOf(h, fac)
    local es = esOf(h, fac)
    if tw and now - tw < (tonumber(cfg.CHAIN_H) or 72) * 3600 then return "ultimatum" end
    -- an e chain is never re-armed on the same harm (spec 5.4), whatever an ultimatum did after it
    if te or es then
        if es == "d" then return "defied" end
        if es == "l" then return "lapsed" end
        return "answered"
    end
    local fk = fac .. ">" .. by .. ">" .. tostring(K.fam or "")
    local tm = K.fam and type(ctx.fam) == "table" and tonumber(ctx.fam[fk]) or nil
    if tm and now - tm < (tonumber(cfg.FAMILY_H) or 168) * 3600 then return "settled" end
    -- the pair at the harm: a harm between realms at war is a war's cost, not a ground - unless a peace came after it and the
    -- reparations setting allows it (arms harms are judged by atw: the victim was at war with the BUYER, not the seller)
    if not K.arms and h.r ~= nil and tonumber(h.r) <= REL().WAR then
        local pk = (fac < by) and (fac .. "|" .. by) or (by .. "|" .. fac)
        local tp = type(ctx.peace) == "table" and tonumber(ctx.peace[pk]) or nil
        local ph = tonumber(cfg.PEACE_H) or 0
        if not (ph > 0 and tp and tp >= (tonumber(h.t) or 0) and now - tp <= ph * 3600) then return "atwar_then" end
    end
    if K.arms then
        local inAtw = false
        for _, v in ipairs(type(h.atw) == "table" and h.atw or {}) do if v == fac then inAtw = true end end
        if not inAtw then return "facts" end
    end
    -- the pair now
    if NEVER[by] or not (type(ctx.strat) == "table" and ctx.strat[by]) then return "nocouncil" end
    if lockedNow(ctx.strat, fac, by) then return "locked" end
    local r = relNow(ctx.strat, fac, by)
    if r and r <= REL().WAR then return "atwar" end
    if r and r >= REL().ALLY then return "ally" end
    local ps = ctx.pair and ctx.pair(fac, by) or nil
    if type(ps) == "table" then
        if ps.vassal then return "vassal" end
        if ps.rec then return "standing" end
        if ps.quietH and ps.quietH > 0 then return "quiet" end
        if (tonumber(ps.inForce) or 0) >= (tonumber(cfg.MAX_IN_FORCE) or 3) then return "ourcap" end
        if (tonumber(ps.onTarget) or 0) >= (tonumber(cfg.MAX_ON_TARGET) or 3) then return "targetcap" end
    end
    local tier = A.HarmsTier(h, ctx.list, now, cfg)
    if mode == "stop" then
        if tier < 3 then return "floor" end
    elseif h.k == "yard_built" then
        -- GROUNDS for yard builds: compensation at the flat no-value band only, never stop_trading (R6)
        if tier < math.min(2, tonumber(cfg.GROUND_MIN) or 2) then return "floor" end
    elseif tier < (tonumber(cfg.GROUND_MIN) or 2) then
        return "floor"
    end
    return nil
end

-- the status words for a harm that backs no move (section 9): a fact about what is legal, never advice
function A.HarmsStatusText(code, h, fac, ctx)
    local now = ctx.now
    if code == "answered" then local t = eOf(h, fac) or select(2, esOf(h, fac)); return "you answered it with your warning " .. A.HarmsAgo(now - (t or now)) end
    if code == "ultimatum" then local t = wOf(h, fac); return "it is already a reason in your ultimatum " .. A.HarmsAgo(now - (t or now)) end
    if code == "defied" then local _, t = esOf(h, fac); return "they defied your warning " .. A.HarmsAgo(now - (t or now)) end
    if code == "lapsed" then local t = eOf(h, fac) or select(2, esOf(h, fac)); return "your warning of " .. A.HarmsAgo(now - (t or now)) .. " lapsed unanswered" end
    if code == "settled" then
        -- the time of the settlement, said as such (laws review #13: it is not the warning's age)
        local K = kindOf(h)
        local t = tonumber(type(ctx.fam) == "table" and ctx.fam[fac .. ">" .. tostring(h.by) .. ">" .. tostring(K and K.fam)]) or now
        return "a quarrel of this kind with them was settled " .. A.HarmsAgo(now - t)
    end
    if code == "atwar" or code == "atwar_then" then return "no warning possible: at war" end
    if code == "locked" then return "no warning possible: relation fixed" end
    if code == "ally" then return "no warning possible: allied" end
    if code == "vassal" then return "no warning possible: sworn by oath" end
    if code == "standing" then return "a warning of yours already stands against them" end
    if code == "quiet" then
        local ps = ctx.pair and ctx.pair(fac, h.by) or {}
        return "no warning possible until " .. math.max(1, math.ceil(tonumber(ps.quietH) or 1)) .. " hours from now"
    end
    if code == "ourcap" then return "no warning possible: you have " .. (tonumber(ctx.cfg.MAX_IN_FORCE) or 3) .. " in force" end
    if code == "targetcap" then
        local ps = ctx.pair and ctx.pair(fac, h.by) or {}
        return "no warning possible: already warned by " .. (tonumber(ps.onTarget) or tonumber(ctx.cfg.MAX_ON_TARGET) or 3) .. " realms"
    end
    if code == "yards" then return "no warning possible over yard builds" end
    if code == "foothold" then return "no warning possible over a growing foothold" end
    if code == "raids" then return "no warning possible over raids" end
    if code == "police" then return "no warning possible over police actions" end
    if code == "contest" then return "no warning possible over a contested sector" end
    if code == "words" then return "no warning possible over words alone" end
    if code == "defiance" then return "no warning possible over defiance" end
    if code == "floor" then return "below what a warning answers" end
    if code == "old" then return "older than a warning answers" end
    if code == "nocouncil" then return "they sit at no council" end
    return nil
end

-- the third-person, dated cause a warning's news carries (frozen text: a date, never a relative age)
function A.HarmsCauseCode(h)
    local function c(s) return (tostring(s or ""):gsub("[~|=%^]", " ")):sub(1, 40) end
    local K = kindOf(h)
    return "H~" .. tostring(K and K.c or "?") .. "~" .. c(h.by) .. "~" .. c(h.on) .. "~" .. math.floor((tonumber(h.t) or 0) / 86400)
        .. "~" .. N(h) .. "~" .. c(h.x) .. "~" .. c(h.w) .. "~" .. tostring(tonumber(h.cap) or 0)
end
function A.HarmsCause(code)
    local f = {}
    for x in (tostring(code or "") .. "~"):gmatch("([^~]*)~") do f[#f + 1] = x end
    if f[1] ~= "H" then return nil end
    local k = BYCODE[f[2]]
    local h = { k = k, by = f[3], on = f[4], n = tonumber(f[6]) or 1, x = (f[7] ~= "") and f[7] or nil, w = (f[8] ~= "") and f[8] or nil,
                cap = tonumber(f[9]) or 0 }
    local K = KIND[k or ""]
    local txt = (K and K.say) and K.say(h, "they", nm(h.by), nm(h.on)) or (nm(h.by) .. " harmed " .. nm(h.on))
    return txt .. " on day " .. tostring(f[5] or "?")
end

-- the council's own words for one harm (voice: "we" the victim, "acc" the harmer, "ally" a victim's ally, "they" anyone)
function A.HarmsPhrase(h, voice)
    local K = kindOf(h)
    local B, O = nm(h.by), nm(h.on)
    if voice == "ally" then O = "our ally " .. O; voice = "they" end
    if K and K.say then return K.say(h, voice, B, O) end
    return B .. " - " .. tostring(h.k)
end
local function attrOf(h)
    return ATTR[h.c or "O"] or "seen"
end
local function ageOf(h, now)
    local s = (N(h) > 1 and (tonumber(h.t0) or h.t) < (tonumber(h.t) or 0)) and A.HarmsSpan(h.t0, h.t, now) or A.HarmsAgo(now - (tonumber(h.t) or 0))
    if tonumber(h.apx) == 1 then s = "about " .. s end
    return s
end
A.HarmsAgeOf = ageOf

-- ---------------------------------------------------------------- pure: grounds, reasons for war, the block, the diagnosis
-- view = { v = { [victim id] = records }, a = { [buyer id] = records }, fam, peace }
local function victimRecords(view, fac)
    local out = {}
    for _, h in ipairs(((view or {}).v or {})[fac] or {}) do out[#out + 1] = h end
    -- arms harms against fac: stored once in the buyer's shard, read by every council in atw (each uses it apart)
    for _, list in pairs((view or {}).a or {}) do
        for _, h in ipairs(list) do
            for _, v in ipairs(type(h.atw) == "table" and h.atw or {}) do
                if v == fac and h.by ~= fac then
                    if h.k ~= "yard_built" or (tonumber((view.cfg or {}).YARD_NEWS) or 1) ~= 2 or (type(h.yv) == "table" and h.yv[fac]) then
                        out[#out + 1] = h
                    end
                    break
                end
            end
        end
    end
    return out
end
A.HarmsVictimRecords = victimRecords

-- the grounds council fac may warn `target` on -> { {kind, key, hk, code, text, val, names, d, age, cause, c, fam} } (a superset
-- of the old EconGrounds shape, so aic_econ's legalImpl reads it unchanged)
function A.HarmsGroundsPure(view, fac, target, move, strat, now, cfg, pair)
    local out = {}
    local list = victimRecords(view, fac)
    local ctx = { now = now, cfg = cfg, strat = strat, fam = view.fam, peace = view.peace, pair = pair, list = list, youOnT = view.youOnT }
    for _, h in ipairs(list) do
        if h.by == target then
            local K = kindOf(h)
            local code = A.HarmsClassify(h, fac, ctx, "warn")
            if code == nil then
                local stop = K.stop and A.HarmsClassify(h, fac, ctx, "stop") == nil
                local g = { kind = h.k, key = h.id, hk = h.id, c = h.c, fam = K.fam, d = tonumber(h.t) or 0,
                            age = hrs(now - (tonumber(h.t) or 0)),
                            text = A.HarmsPhrase(h, "we") .. " (" .. ageOf(h, now) .. ")",
                            code = A.HarmsCauseCode(h), cause = A.HarmsCause(A.HarmsCauseCode(h)),
                            val = (h.k ~= "yard_built") and tonumber(h.val) or nil,
                            names = stop and h.on or nil }
                out[#out + 1] = g
            end
        end
    end
    table.sort(out, function(x, y) if x.d ~= y.d then return x.d > y.d end return tostring(x.key) < tostring(y.key) end)
    return out
end

local GRIEV_KIND = { spy_caught = "scandal", sector_taken = "sector", realm_eliminated = "sector", station_lost = "station" }
-- the DATED reasons for war council fac may give (5.3 ultimatum row; 5.4 chains): SERIOUS or GRAVE harms by a council realm
-- inside p_warReasonH, plus any harm whose warning the target defied. Each: {against, kind, text, w, sector, hk, dated, t, wUsed}
function A.HarmsWarReasonsPure(view, fac, strat, now, cfg)
    local out = {}
    local list = victimRecords(view, fac)
    local WH = (tonumber(cfg.WAR_H) or 72) * 3600
    local GW = (tonumber(cfg.GROUND_H) or 168) * 3600
    for _, h in ipairs(list) do
        local K = kindOf(h)
        local by = tostring(h.by or "")
        if K and by ~= "?" and by ~= "" and by ~= fac and not NEVER[by] and type(strat) == "table" and strat[by]
           and tonumber(h.f) ~= 1 and rankC(h.c) <= (tonumber(cfg.CLASSES) or 2) and (tonumber(h.tk) or h.t) <= now then
            local age = now - (tonumber(h.t) or 0)
            local te, tw = eOf(h, fac), wOf(h, fac)
            local es = esOf(h, fac)
            local defied = (es == "d")
            local ok = false
            if defied then ok = age <= math.max(WH, GW)
            elseif K.sup:find("U", 1, true) and A.HarmsTier(h, list, now, cfg) >= 3 and age <= WH and not (te and (es == "o" or es == "m" or es == "l" or es == nil)) then ok = true end
            if ok then
                local txt = defied and ("they defied our demand over this: " .. A.HarmsPhrase(h, "we")) or A.HarmsPhrase(h, "we")
                local fresh = (now - (tonumber(h.tk) or h.t)) <= (tonumber(cfg.PRESS_H) or 6) * 3600
                out[#out + 1] = { against = by, kind = GRIEV_KIND[h.k] or h.k, dated = true, hk = h.id, t = tonumber(h.t) or 0,
                                  sector = (h.w ~= "" and h.w) or nil, wUsed = (tw ~= nil),
                                  text = txt .. " (" .. ageOf(h, now) .. ", " .. attrOf(h) .. ")",
                                  w = fresh and ((baseTier(h) >= 4) and 12 or 8) or 0 }
            end
        end
    end
    table.sort(out, function(x, y) if x.t ~= y.t then return x.t > y.t end return tostring(x.hk) < tostring(y.hk) end)
    return out
end

-- the DATED HARMS block (section 9). legal = the council's listed moves (a harm one of them rests on is always shown)
local FORBIDDEN = { "should", "must", "best", "strongest", "weak", "recommend", "rank" }
A.HARMS_FORBIDDEN = FORBIDDEN
function A.HarmsBlockPure(view, fac, strat, legal, now, cfg, pair, ready)
    if not ready then return "" end
    local binding = {}
    for _, x in ipairs(legal or {}) do
        for _, k in ipairs((type(x) == "table" and x.grounds) or {}) do binding[k] = true end
        for _, k in ipairs((type(x) == "table" and x.hks) or {}) do binding[k] = true end
    end
    local TOPs = (tonumber(cfg.TOP) or 168) * 3600
    local GWh = tonumber(cfg.GROUND_H) or 168
    local function visible(h)
        if tonumber(h.f) == 1 then return false end
        if rankC(h.c) > (tonumber(cfg.CLASSES) or 2) then return false end
        if h.by == "player" and not cfg.D1 then return false end
        if (tonumber(h.tk) or tonumber(h.t) or 0) > now then return false end
        return now - (tonumber(h.t) or 0) <= TOPs
    end
    local ctxList = victimRecords(view, fac)
    local ctx = { now = now, cfg = cfg, strat = strat, fam = view.fam, peace = view.peace, pair = pair, list = ctxList }
    local against, lockedBy = {}, {}
    for _, h in ipairs(ctxList) do
        if visible(h) then
            local by = tostring(h.by or "")
            if by ~= "" and by ~= "?" and lockedNow(strat, fac, by) and not binding[h.id] then
                local L = lockedBy[by]
                if not L then L = { by = by, n = 0, t0 = h.t, t = h.t, kinds = {} }; lockedBy[by] = L end
                L.n = L.n + N(h); L.t0 = math.min(L.t0, tonumber(h.t0) or h.t); L.t = math.max(L.t, h.t)
            else
                against[#against + 1] = h
            end
        end
    end
    local function line(h, voice)
        local tail = " (" .. ageOf(h, now) .. ", " .. attrOf(h)
            .. ((tonumber(h.val) and tonumber(h.val) > 0 and h.k ~= "yard_built") and ("; about " .. math.floor(tonumber(h.val)) .. " Cr") or "") .. ")"
        local st
        if voice == "we" and not binding[h.id] and h.by ~= "?" then
            local code = A.HarmsClassify(h, fac, ctx, "warn")
            st = code and A.HarmsStatusText(code, h, fac, ctx) or nil
        end
        tail = tail .. (st and (" - " .. st) or "")
        local body = A.HarmsPhrase(h, voice)
        local room = (tonumber(cfg.LINE_CHARS) or 180) - 2 - #tail
        if #body > room then body = (body:sub(1, math.max(10, room - 3)):match("^(.*%S)%s") or body:sub(1, math.max(10, room - 3))) .. "..." end
        return "- " .. body .. tail
    end
    -- the locked raiders: one line each, whatever their kinds (they never back a move)
    local all = {}
    for _, h in ipairs(against) do all[#all + 1] = { t = tonumber(h.tk) or h.t, h = h, by = tostring(h.by), id = tostring(h.id) } end
    for by, L in pairs(lockedBy) do
        all[#all + 1] = { t = L.t, by = by, id = "~" .. by, s = "- " .. nm(by) .. " struck us " .. ((L.n == 1) and "once" or (L.n .. " times")) .. " ("
            .. A.HarmsSpan(L.t0, L.t, now) .. ", seen) - no warning possible: relation fixed" }
    end
    table.sort(all, function(x, y) if x.t ~= y.t then return x.t > y.t end return x.id < y.id end)
    -- WE ARE ACCUSED OF: what fac did that its victims know - in their shards, and the warships it sold or gave to a realm at war
    -- with a council (the buyer's arms shard; laws review #14: a seller is told before it is warned over a sale); AGAINST OUR
    -- ALLIES: public harms done to its allies
    local accused, allies = {}, {}
    local allySet = {}
    for _, al in ipairs((type(strat) == "table" and type(strat[fac]) == "table" and strat[fac].allies) or {}) do allySet[al] = true end
    local function accusable(h) return h.by == fac and tonumber(h.f) ~= 1 and (tonumber(h.tk) or h.t) <= now and now - h.t <= TOPs end
    for vid, list in pairs(view.v or {}) do
        if vid ~= fac and (vid ~= "player" or cfg.D1) then
            for _, h in ipairs(list) do
                if h.by == fac then
                    if accusable(h) then accused[#accused + 1] = h end
                elseif allySet[vid] and visible(h) and h.kn == "p" and h.by ~= "player" then
                    allies[#allies + 1] = h
                end
            end
        end
    end
    for _, list in pairs(view.a or {}) do
        for _, h in ipairs(list) do
            if accusable(h) and type(h.atw) == "table" and #h.atw > 0 then accused[#accused + 1] = h end
        end
    end
    local function newest(a, b) if a.t ~= b.t then return a.t > b.t end return tostring(a.id) < tostring(b.id) end
    table.sort(accused, newest); table.sort(allies, newest)
    local budget = math.max(6, math.min(12, tonumber(cfg.BLOCK_LINES) or 8))
    local nAcc = math.min(#accused, tonumber(cfg.ACCUSED_MAX) or 2)
    local nAl = math.min(#allies, tonumber(cfg.ALLIES_MAX) or 2)
    local keepOthers = ((nAcc > 0) and 1 or 0) + ((nAl > 0) and 1 or 0)
    local room = budget - keepOthers
    -- AGAINST US: the newest within the room, and every line a listed move rests on
    local A1 = {}
    for _, e in ipairs(all) do
        local bind = e.h and binding[e.h.id] or false
        A1[#A1 + 1] = { s = e.s or line(e.h, "we"), bind = bind, by = e.by, on = false }
    end
    local shown = 0
    for _, x in ipairs(A1) do
        if shown < room or x.bind then x.on = true; shown = shown + 1 end
    end
    -- the other parts get what the budget leaves (at least one line each when they have something)
    local left = math.max(keepOthers, budget - shown)
    local L2, L3 = {}, {}
    for i = 1, #accused do L2[i] = { s = line(accused[i], "acc"), on = false } end
    for i = 1, #allies do L3[i] = { s = line(allies[i], "ally"), on = false } end
    -- one line each first (the promise), then the rest in turn
    local used = 0
    if nAcc > 0 and used < left then L2[1].on = true; used = used + 1 end
    if nAl > 0 and used < left then L3[1].on = true; used = used + 1 end
    for i = 2, nAcc do if used < left then L2[i].on = true; used = used + 1 end end
    for i = 2, nAl do if used < left then L3[i].on = true; used = used + 1 end end
    local function onCount(L) local n = 0; for _, x in ipairs(L) do if x.on then n = n + 1 end end; return n end
    if onCount(A1) == 0 and #L2 == 0 and #L3 == 0 then
        -- nothing any realm did (a harm by the player while councils may not hold it against him is not shown, so not "none")
        return "\nDATED HARMS: none by any realm against us in the last " .. GWh .. " hours.", 0
    end
    local header = "\nDATED HARMS (what our own people saw or traced" .. (((tonumber(cfg.CLASSES) or 2) >= 3) and ", or our agents reported" or "")
        .. "; times are game hours; what you do about them is your choice):"
    -- rendered from the parts; the overflow line counts every part not shown (laws review #8: recomputed after any cut)
    local function render()
        local parts = { header }
        local nA = onCount(A1)
        parts[#parts + 1] = "AGAINST US:" .. ((nA == 0) and (" none by any realm in the last " .. GWh .. " hours.") or "")
        for _, x in ipairs(A1) do if x.on then parts[#parts + 1] = x.s end end
        local n2, n3 = onCount(L2), onCount(L3)
        if n2 > 0 then parts[#parts + 1] = "WE ARE ACCUSED OF:"; for _, x in ipairs(L2) do if x.on then parts[#parts + 1] = x.s end end end
        if n3 > 0 then parts[#parts + 1] = "AGAINST OUR ALLIES:"; for _, x in ipairs(L3) do if x.on then parts[#parts + 1] = x.s end end end
        local hA, hBy, nb = 0, {}, 0
        for _, x in ipairs(A1) do if not x.on then hA = hA + 1; if not hBy[x.by] then hBy[x.by] = true; nb = nb + 1 end end end
        local h2, h3 = #L2 - n2, #L3 - n3
        local bits = {}
        if hA > 0 then bits[#bits + 1] = hA .. " older harm" .. ((hA == 1) and "" or "s") .. " against us by " .. nb .. " realm" .. ((nb == 1) and "" or "s") end
        if h2 > 0 then bits[#bits + 1] = h2 .. " more we are accused of" end
        if h3 > 0 then bits[#bits + 1] = h3 .. " more against our allies" end
        if #bits > 0 then parts[#parts + 1] = "(not shown: " .. table.concat(bits, "; ") .. ")" end
        return table.concat(parts, "\n"), hA + h2 + h3, { a = hA, acc = h2, al = h3 }
    end
    local txt, dropped, why = render()
    local cap = tonumber(cfg.BLOCK_CHARS) or 1200
    -- at most BLOCK_CHARS, cut in a fixed order - never a line a listed move rests on, never a header left without its line:
    -- 1 allies' lines past the first, 2 accusations past the first, 3 our oldest unbound lines (the newest stays), 4 the allies'
    -- part whole, 5 the accusations whole
    local function lastOn(L, keepFirst, unboundOnly)
        local firstOn
        for i, x in ipairs(L) do if x.on and not (unboundOnly and x.bind) then firstOn = firstOn or i end end
        for i = #L, 1, -1 do
            local x = L[i]
            if x.on and not (unboundOnly and x.bind) and not (keepFirst and i == firstOn) then return x end
        end
        return nil
    end
    local function newestOn(L) for _, x in ipairs(L) do if x.on then return x end end; return nil end
    local steps = {
        function() return lastOn(L3, true) end,
        function() return lastOn(L2, true) end,
        function()
            -- our newest line is kept, bound or not
            local keep = newestOn(A1)
            for i = #A1, 1, -1 do local x = A1[i]; if x.on and not x.bind and x ~= keep then return x end end
            return nil
        end,
        function() return newestOn(L3) end,
        function() return newestOn(L2) end,
    }
    for _, st in ipairs(steps) do
        while #txt > cap do
            local x = st()
            if not x then break end
            x.on = false
            txt, dropped, why = render()
        end
        if #txt <= cap then break end
    end
    return txt, dropped, why
end

-- the diagnosis behind the ECON GROUNDS line (10.4): every harm against fac in the ground window, by why it is not a ground
function A.HarmsDiagnosePure(view, fac, strat, now, cfg, pair)
    local list = victimRecords(view, fac)
    local ctx = { now = now, cfg = cfg, strat = strat, fam = view.fam, peace = view.peace, pair = pair, list = list }
    local d = { g = 0, k = 0, T = 0, n = 0, w = 0, l = 0, x = 0, f = 0, q = 0, s = 0, c = 0, y = 0, o = 0 }
    local gw = (tonumber(cfg.GROUND_H) or 168) * 3600
    local withG = {}
    for _, h in ipairs(list) do
        if tonumber(h.f) ~= 1 and now - (tonumber(h.t) or 0) <= gw and h.by ~= fac then
            d.n = d.n + 1
            local code = A.HarmsClassify(h, fac, ctx, "warn")
            if code == nil then d.g = d.g + 1; withG[h.by] = true
            elseif code == "atwar" or code == "atwar_then" then d.w = d.w + 1
            elseif code == "locked" then d.l = d.l + 1
            elseif code == "answered" or code == "ultimatum" or code == "defied" or code == "lapsed" then d.x = d.x + 1
            elseif code == "settled" then d.f = d.f + 1
            elseif code == "floor" then d.q = d.q + 1
            elseif code == "quiet" then d.s = d.s + 1
            elseif code == "targetcap" then d.c = d.c + 1
            elseif code == "unknown_yet" then d.y = d.y + 1
            else d.o = d.o + 1 end
        end
    end
    for _ in pairs(withG) do d.k = d.k + 1 end
    local p = type(strat) == "table" and strat[fac] or nil
    for g, r in pairs((type(p) == "table" and p.rels) or {}) do
        if not NEVER[g] and strat[g] and not lockedNow(strat, fac, g) and tonumber(r) and r > REL().WAR and r < REL().ALLY then d.T = d.T + 1 end
    end
    return d
end

-- ---------------------------------------------------------------- live state
A._harms = A._harms or nil
local S
local function fresh()
    return { shards = {}, answered = {}, dirty = {}, seqs = {}, q = {}, where = {}, ring = {}, ringN = 0,
              seen = {}, done = {}, idx = { v = A.HARMS_V, seq = 0, fl = 0, mig = {}, arch = {}, fst = {}, fam = {}, eng = {}, peace = {}, ign = {}, ult = {} },
              idxRead = false, readyLogged = false, bootAt = nil,
              stats = { dup = 0, skip = 0, unattr = 0, rec = 0, arch = 0, rejected = 0, off = 0, youOff = 0, errs = 0 },
              md = {}, clocks = false, stratFull = false, ackSent = 0, idxAt = -1e9, errSaid = {} }
end
S = fresh()
A._harms = S
local INDEX_TOKEN = "aic_harms"
local TOKENS = {}
for _, f in ipairs(A.HARMS_REALMS) do TOKENS[#TOKENS + 1] = "aic_harms_v_" .. f; TOKENS[#TOKENS + 1] = "aic_harms_a_" .. f end
TOKENS[#TOKENS + 1] = "aic_harms_v_player"
A.HARMS_TOKENS = TOKENS
local TOKSET = {}
for _, t in ipairs(TOKENS) do TOKSET[t] = true end

local function now() return (A.GameSeconds and A.GameSeconds()) or math.floor((GetCurTime and GetCurTime()) or 0) end
local function rt() return (GetCurTime and GetCurTime()) or 0 end   -- the poll clock (debounce, the ready warning)

function A.HarmsReady()
    if not S.idxRead then return false end
    for _, t in ipairs(TOKENS) do if not S.answered[t] then return false end end
    return true
end
local function unanswered()
    local l = {}
    if not S.idxRead then l[#l + 1] = INDEX_TOKEN end
    for _, t in ipairs(TOKENS) do if not S.answered[t] then l[#l + 1] = t end end
    return l
end

local function view()
    local v, a = {}, {}
    for tok, list in pairs(S.shards) do
        local id = tok:match("^aic_harms_v_(.+)$")
        if id then v[id] = list else
            local b = tok:match("^aic_harms_a_(.+)$")
            if b then a[b] = list end
        end
    end
    return { v = v, a = a, fam = S.idx.fam, peace = S.idx.peace, youOnT = S.idx.youOnT, cfg = A.HarmsCfg() }
end
A.HarmsView = view
local function pairState(fac, g)
    if A.EconPairState then
        local ok, ps = pcall(A.EconPairState, fac, g)
        if ok then return ps end
    end
    return nil
end
-- one error line per kind of failure per session (the error is said; a loop never floods the log)
local function errOnce(key, msg)
    S.stats.errs = S.stats.errs + 1
    if S.errSaid[key] then return end
    S.errSaid[key] = true
    log("[=ERROR=] " .. msg)
end

-- ---------------------------------------------------------------- saving (7.4)
-- fast: SERIOUS/GRAVE (the 30 s debounce); soon: a Lua-made record or mark - it has no outbox, so it is saved at the next poll
-- (engine #15: a save within 30 s of a spy caught, a defiance or a council's mark lost it)
local function markDirty(tok, fast, soon)
    local d = S.dirty[tok]
    if not d then d = { at = rt(), fast = false }; S.dirty[tok] = d end
    if fast then d.fast = true end
    if soon then d.now = true end
end
-- the sequences stored above the acknowledged mark, as ranges ("21-22,25") - on the index, so a reload never raises a stored
-- record again (engine #3: a stacked capital loss was counted twice after F5/F9)
local function packSeqs(set, fl)
    local l = {}
    for q in pairs(set) do if tonumber(q) and q > fl then l[#l + 1] = q end end
    table.sort(l)
    local out, i = {}, 1
    while i <= #l do
        local j = i
        while j < #l and l[j + 1] == l[j] + 1 do j = j + 1 end
        out[#out + 1] = (j > i) and (l[i] .. "-" .. l[j]) or tostring(l[i])
        i = j + 1
    end
    return table.concat(out, ",")
end
local function unpackSeqs(s)
    local out = {}
    for part in tostring(s or ""):gmatch("[^,]+") do
        local a, b = part:match("^(%d+)%-(%d+)$")
        if a then for q = tonumber(a), math.min(tonumber(b), tonumber(a) + 4000) do out[#out + 1] = q end
        elseif tonumber(part) then out[#out + 1] = tonumber(part) end
    end
    return out
end
A.HarmsPackSeqs, A.HarmsUnpackSeqs = packSeqs, unpackSeqs
-- the archive counts as one string ("v_argon:12,a_split:3"): 45 tokens as a map were a third of the index (engine #8)
local function packArch(t)
    local l = {}
    for k, v in pairs(t or {}) do
        v = tonumber(v)
        if v and v > 0 then l[#l + 1] = (tostring(k):gsub("^aic_harms_", "")) .. ":" .. math.floor(v) end
    end
    table.sort(l)
    return table.concat(l, ",")
end
local function unpackArch(s)
    local t = {}
    if type(s) == "table" then for k, v in pairs(s) do t[k] = tonumber(v) end; return t end
    for k, v in tostring(s or ""):gmatch("([^:,]+):(%d+)") do t["aic_harms_" .. k] = tonumber(v) end
    return t
end
-- the index card, as it is stored (the gate measures it with the real codec against INDEX_MAX). The footholds' last counts live
-- on their own card (aic_harms_fst): 22 realms' counts alone were two-thirds of the 3,000 B budget (engine #8)
local function indexCard()
    local c = A.NewCard()
    c.hv = A.HARMS_V   -- "hv", never "v": the card codec stamps v on every card
    local I = S.idx
    -- what can no longer matter is dropped here (never a record): family locks past the longest lock, engagement cool-downs,
    -- peaces past the longest reach of "War harms count after a peace" (168 h; engine #8), ultimatums past their answer
    local t = now()
    for k, v in pairs(I.fam) do if t - (tonumber(v) or 0) > 336 * 3600 then I.fam[k] = nil end end
    for k, v in pairs(I.eng) do if t - (tonumber(v) or 0) > H.ENG_COOL_H * 3600 then I.eng[k] = nil end end
    for k, v in pairs(I.ign) do if t - (tonumber(v) or 0) > 3 * 86400 then I.ign[k] = nil end end
    for k, v in pairs(I.peace) do if t - (tonumber(v) or 0) > (168 + 24) * 3600 then I.peace[k] = nil end end
    for k, u in pairs(I.ult) do if type(u) ~= "table" or t - (tonumber(u.tl) or 0) > H.ULT_KEEP_H * 3600 then I.ult[k] = nil end end
    c.seq, c.fl, c.mig, c.fam, c.eng, c.peace, c.youOnT, c.ign = I.seq, I.fl, I.mig, I.fam, I.eng, I.peace, I.youOnT, I.ign
    c.arch = packArch(I.arch)
    c.ult, c.t0L = I.ult, I.t0L
    c.ab = packSeqs(S.done, I.fl)
    local ss = {}
    for tok, list in pairs(S.shards) do if #list > 0 then ss[#ss + 1] = tok:sub(11) end end
    table.sort(ss)
    c.shards = table.concat(ss, ",")
    return c
end
A.HarmsIndexCard = indexCard
-- the footholds' last counts (L-G), on their own guarded card: read at load, written at the census that changed them
local FST_TOKEN = "aic_harms_fst"
A.HARMS_FST_TOKEN = FST_TOKEN
local function fstCard()
    local c = A.NewCard()
    c.hv = A.HARMS_V
    c.fst = S.idx.fst
    return c
end
A.HarmsFstCard = fstCard
local function saveFst()
    if not (A.StoreCard and A.NewCard) or not S.fstRead then return false end
    local ok = A.StoreCard(FST_TOKEN, fstCard())
    if ok then S.fstDirty = false; return true end
    if ok == false then errOnce("store:" .. FST_TOKEN, "AIC HARMS store of " .. FST_TOKEN .. " did not happen - retried at the next census") end
    return false
end
local function saveIndex()
    if not (A.StoreCard and A.NewCard) or not S.idxRead then return false end
    local ok = A.StoreCard(INDEX_TOKEN, indexCard())
    if ok then S.idxAt = rt(); S.idxDirty = false; return true end
    if ok == false then errOnce("store:" .. INDEX_TOKEN, "AIC HARMS store of " .. INDEX_TOKEN .. " did not happen - MD is not told to drop anything; retried") end
    return false
end
local function archiveLine(tok, h, why)
    local parts = {}
    for _, k in ipairs({ "id", "k", "by", "on", "t", "t0", "n", "val", "c", "w", "x" }) do
        if h[k] ~= nil then parts[#parts + 1] = k .. "=" .. tostring(h[k]) end
    end
    S.idx.arch[tok] = (tonumber(S.idx.arch[tok]) or 0) + 1
    S.stats.arch = S.stats.arch + 1
    log("AIC HARMS ARCHIVE " .. tok .. " " .. table.concat(parts, " ") .. " (" .. tostring(why) .. ")")
end
local function ack()
    local I = S.idx
    local moved = false
    while S.done[I.fl + 1] do S.done[I.fl + 1] = nil; I.fl = I.fl + 1; moved = true end
    for q in pairs(S.done) do if q <= I.fl then S.done[q] = nil end end
    return moved
end
local function saveShard(tok)
    if not (A.StoreCard and A.NewCard) then return false end
    if not S.answered[tok] then return false end   -- never written before it is read (the guard holds it too)
    local cfg = A.HarmsCfg()
    local t = now()
    local list, arch = A.HarmsTrim(S.shards[tok] or {}, t, cfg)
    for _, a in ipairs(arch) do
        archiveLine(tok, a.h, a.why)
        if a.evict then log("AIC HARMS WINDOW EVICTION " .. tok .. " " .. tostring(a.h.id) .. (a.err and " - [=ERROR=] a SERIOUS harm inside the window left the shard" or "")) end
        S.where[a.h.id] = nil
    end
    S.shards[tok] = list
    local c = A.NewCard()
    c.hv = A.HARMS_V
    local packed = {}
    for i, h in ipairs(list) do packed[i] = A.HarmsPack(h, t, cfg, true) end
    c.h = packed
    local ok = A.StoreCard(tok, c)
    if not ok then
        -- engine #9: a store that did not happen acknowledges nothing - MD keeps the records and the shard stays dirty (a write
        -- the store guard HOLDS until the read answers nil, and is saved by the guard itself: no error)
        if ok == false then errOnce("store:" .. tok, "AIC HARMS store of " .. tok .. " did not happen - its records stay in MD's outbox; retried") end
        local d = S.dirty[tok] or { fast = true }
        d.at = rt(); d.fast = true
        S.dirty[tok] = d
        return false
    end
    S.dirty[tok] = nil
    if S.seqs[tok] and #S.seqs[tok] > 0 then S.idxDirty = true end
    for _, q in ipairs(S.seqs[tok] or {}) do S.done[q] = true end
    S.seqs[tok] = nil
    return true
end
-- the save cadence: SERIOUS/GRAVE on a 30 s debounce, a Lua-made harm or mark at the next poll, MD's minor ones at the census
-- (the outbox holds them meanwhile). The index follows the shards (with the new fl), then MD is told what it may drop.
function A.HarmsFlush(all)
    local t = rt()
    local pick = {}
    for tok, d in pairs(S.dirty) do
        if all or d.now or (d.fast and t - (tonumber(d.at) or t) >= H.DEBOUNCE_S) then pick[tok] = true end
    end
    -- engine #3: a shard saved with MD sequences takes every other dirty shard holding MD sequences with it, so what is stored
    -- above the acknowledged mark stays small (and is on the index: c.ab)
    if next(pick) then
        for tok in pairs(S.dirty) do if S.seqs[tok] and #S.seqs[tok] > 0 and S.answered[tok] then pick[tok] = true end end
    end
    local toks = {}
    for tok in pairs(pick) do toks[#toks + 1] = tok end
    table.sort(toks)
    local any = false
    for _, tok in ipairs(toks) do if saveShard(tok) then any = true end end
    local moved = ack()
    local I = S.idx
    local sent = tonumber(S.ackSent) or 0
    -- the index and MD's ack go together: at once when a shard was saved (what it stores and what fl says must agree) or at a
    -- census; else batched - ACK_N records or ACK_S seconds (engine #4: every refused Xenon kill stored the index once a second)
    local changed = any or moved or S.idxDirty or I.fl > sent
    local due = any or all or (I.fl - sent >= H.ACK_N) or (t - (tonumber(S.idxAt) or -1e9) >= H.ACK_S)
    if changed and due and saveIndex() and I.fl > sent and AddUITriggeredEvent then
        pcall(function() AddUITriggeredEvent("ai_influence", "harm_ack", { fl = I.fl }) end)
        S.ackSent = I.fl
    end
    if S.fstDirty and (all or any) then saveFst() end   -- the footholds' counts change only at a census (which flushes everything)
    return any
end

-- ---------------------------------------------------------------- recording (the ONE way in)
local function ringAdd(dk, tok, id, t)
    if not dk or dk == "" then return end
    if not S.ring[dk] then S.ringN = S.ringN + 1 end
    S.ring[dk] = { tok = tok, id = id, t = t }
    if S.ringN > H.RING_MAX then
        local lim = t - H.RING_H * 3600
        for k, v in pairs(S.ring) do if (tonumber(v.t) or 0) < lim then S.ring[k] = nil; S.ringN = S.ringN - 1 end end
        if S.ringN > H.RING_MAX then
            local oldest, ok
            for k, v in pairs(S.ring) do if not ok or v.t < oldest then oldest, ok = v.t, k end end
            if ok then S.ring[ok] = nil; S.ringN = S.ringN - 1 end
        end
    end
end
local function engage(h, tier)
    local cfg = A.HarmsCfg()
    local min = tonumber(cfg.ENGAGE) or 3
    if min <= 0 or tier < min or tier < 2 then return end
    if tonumber(h.eng) == 1 or h.by == "player" or h.on == "player" or NEVER[h.on] then return end   -- R7: never for the player
    -- a SERIOUS or GRAVE loss to unknown hands still calls the victim's council (#619: a shipyard destroyed by an unidentified
    -- attacker - engine #11); a smaller one does not
    if h.by == "?" and tier < 3 then return end
    if tonumber(h.aq) == 1 then return end   -- the arms record's victims are not known yet (the first full census names them)
    if (tonumber(h.tk) or h.t) > now() then return end   -- engagement waits for the victim to learn of it
    if not A.StratEngage then return end
    local w = H.ENG_W[math.min(4, tier)] or 0
    if w <= 0 then return end
    h.eng = 1
    local K = kindOf(h)
    local victims = (K and K.arms) and (type(h.atw) == "table" and h.atw or {}) or { h.on }
    for _, v in ipairs(victims) do
        local key = tostring(v) .. ">" .. tostring(h.by)
        local last = tonumber(S.idx.eng[key])
        if v ~= h.by and not NEVER[v] and not (last and now() - last < H.ENG_COOL_H * 3600) then   -- once per pair per 6 h; a raid calls once
            S.idx.eng[key] = now()
            S.idxDirty = true
            pcall(A.StratEngage, v, w, A.HarmsPhrase(h, "we"))
        end
    end
end
-- the council realms at war with the buyer at this moment (the census's own relation rows)
local function atwOf(seller, buyer)
    local atw = {}
    for _, f in ipairs(A.HARMS_REALMS) do
        local r = relNow(A._strat, f, buyer)
        if f ~= buyer and f ~= seller and r and r <= REL().WAR then atw[#atw + 1] = f end
        if #atw >= 8 then break end
    end
    return atw
end
local REQ = { "k", "by", "on" }
-- live: dedupe, stack, store, engage, log -> the record it landed in, and how. Called only once the whole ledger is read
-- (engine #14: an id is only ever given once every stored id is known).
local function place(h)
    local tok = shardOf(h)
    local cfg = A.HarmsCfg()
    local t = now()
    -- the ring finds a duplicate whose key a later occurrence overwrote on its stacked record
    local rg = h.dk and S.ring[h.dk] or nil
    local list = S.shards[tok] or {}
    local how, rec, kept
    if rg and rg.tok == tok then
        for _, r in ipairs(list) do
            if r.id == rg.id and r.dk ~= h.dk then
                local saved = r.dk
                r.dk = h.dk
                list, how, rec, kept = A.HarmsAdd(list, h, t, cfg)
                if rec == r and how == "dup" then r.dk = saved end
                break
            end
        end
    end
    if not how then list, how, rec, kept = A.HarmsAdd(list, h, t, cfg) end
    S.shards[tok] = list
    if how == "new" then
        S.idx.seq = (tonumber(S.idx.seq) or 0) + 1
        rec.id = "H" .. S.idx.seq
        S.idxDirty = true
    end
    S.where[rec.id] = tok
    ringAdd(h.dk, tok, rec.id, t)
    local tier = A.HarmsTier(rec, list, t, cfg)
    local lua = not h._md and not h._mig
    markDirty(tok, tier >= 3 or lua, lua)
    if h._seq then S.seqs[tok] = S.seqs[tok] or {}; table.insert(S.seqs[tok], h._seq) end
    if how == "dup" then
        S.stats.dup = S.stats.dup + 1
        log("AIC HARM DUP " .. tostring(h.dk) .. " kept " .. tostring(kept or rec.k) .. " (+" .. tostring(h.src or "?") .. ")")
    else
        S.stats.rec = S.stats.rec + 1
        log("AIC HARM " .. ((how == "stack") and ("+" .. N(h) .. " ") or "") .. rec.id .. " " .. tostring(rec.k) .. " " .. tostring(rec.by)
            .. " -> " .. tostring(rec.on) .. " n=" .. N(rec) .. ((rec.val and (" val=" .. math.floor(rec.val))) or "")
            .. " c=" .. tostring(rec.c) .. ((type(rec.atw) == "table" and #rec.atw > 0) and (" atw=[" .. table.concat(rec.atw, ",") .. "]") or "")
            .. ((tonumber(rec.aq) == 1) and " atw=(the first full census)" or "")
            .. " tk=" .. ((tonumber(rec.tk) or rec.t) > rec.t and ("+" .. hrs(rec.tk - rec.t) .. "h") or "now")
            .. " src=" .. tostring(rec.src or "?"))
    end
    if not h._mig then engage(rec, tier) end
    return rec, how
end
function A.HarmRecord(h)
    if type(h) ~= "table" then return nil, "no record" end
    local cfg = A.HarmsCfg()
    local function reject(why)
        S.stats.rejected = S.stats.rejected + 1
        if h._seq then S.done[h._seq] = true end
        log("AIC HARM REFUSED " .. tostring(h.k) .. " " .. tostring(h.by) .. " -> " .. tostring(h.on) .. ": " .. why)
        return nil, why
    end
    if H.ON == false and not h._mig then
        -- laws review #12: counted, and said on every census line - never a silent drop
        S.stats.off = S.stats.off + 1
        if h._seq then S.done[h._seq] = true end
        return nil, "off"
    end
    for _, k in ipairs(REQ) do if h[k] == nil or tostring(h[k]) == "" then return reject("no " .. k) end end
    local k = tostring(h.k)
    if k:sub(1, 4) == "dyn_" or NEVER_KINDS[k] then return reject("never recorded: " .. k) end
    local K = KIND[k]
    if not K then return reject("unknown kind") end
    if K.future then return reject("a future kind has no producer") end
    if h.c == "R" and (tostring(h.rsrc or "") == "" or (tonumber(h.cred) or 0) < 1) then return reject("a report with no named source") end
    if h.cred ~= nil and tonumber(h.cred) and tonumber(h.cred) < 100 and h.c ~= "R" then return reject("a rumour (credibility " .. tostring(h.cred) .. ")") end
    local by = (h.by == "?") and "?" or A.FacId(h.by)
    local on = A.FacId(h.on)
    if not on then return reject("on unresolved: " .. tostring(h.on)) end
    if not by then
        -- engine #12: a harmer no realm answers for (a criminal, a smuggler, a visitor, another mod's faction) is unknown hands -
        -- the victim's loss stays on the record (law_harmNamed), the raw id said once here
        log("AIC HARM by " .. tostring(h.by) .. " answers to no realm: " .. k .. " -> " .. tostring(on) .. " kept as unknown hands")
        by = "?"
    end
    if by == on then return reject("same side") end
    if NEVER[on] and on ~= "player" then return reject("no council for " .. on) end
    if not TOKSET["aic_harms_" .. (K.arms and "a_" or "v_") .. on] then return reject("no record kept for " .. on) end
    if (by == "player" or on == "player") and H.YOU == false then
        S.stats.youOff = S.stats.youOff + 1   -- laws review #12: said on the census line
        if h._seq then S.done[h._seq] = true end
        return nil, "player harms off"
    end
    -- a vassal fights under its suzerain's banner: no combat harm between them (duty kinds are its own)
    local vv = A._vassals or {}
    if (K.fam == "assets" or K.fam == "raids") and ((type(vv[by]) == "table" and vv[by].s == on) or (type(vv[on]) == "table" and vv[on].s == by)) then
        return reject("one banner (vassal and suzerain)")
    end
    h.k, h.by, h.on = k, by, on
    h.t = math.floor(tonumber(h.t) or now())
    h.t0 = tonumber(h.t0) or h.t
    h.n = N(h)
    h.c = (h.c == "I" or h.c == "R") and h.c or "O"
    h.kn = K.pub and "p" or "v"
    -- engine #2: the pictures are in memory only - after a load the first census fills them one realm at a time. A record made
    -- before a FULL census has been read is stored at once and completed by that census (rq: the pair's relation; aq: who was at
    -- war with the buyer), never frozen from a partial picture
    if h.r == nil and not K.arms then
        local r = relNow(A._strat, on, by)
        if r then h.r = math.floor(r * 100 + 0.5) / 100
        elseif by ~= "?" and by ~= "player" and on ~= "player" and not S.stratFull then h.rq = 1 end
    end
    if K.arms and (type(h.atw) ~= "table" or #h.atw == 0) then
        if S.stratFull then h.atw = atwOf(by, on) else h.atw = {}; h.aq = 1 end
    end
    h.tk = A.HarmsKnownAt(on, h, cfg)
    h.f, h.eng, h.apx = tonumber(h.f) or 0, tonumber(h.eng) or 0, tonumber(h.apx) or 0
    if h.w then h.w = tostring(h.w):sub(1, 40) end
    if h.x then h.x = tostring(h.x):sub(1, 60) end
    if by == "?" then
        S.stats.unattr = S.stats.unattr + 1
        log("AIC HARM UNATTRIBUTED " .. k .. " -> " .. on .. ((h.w and h.w ~= "") and (" in " .. h.w) or "") .. ((h.x and h.x ~= "") and (", now held by " .. h.x) or ""))
    end
    if not A.HarmsReady() then S.q[#S.q + 1] = h; return h, "held until the ledger is read" end
    return place(h)
end

-- ---------------------------------------------------------------- MD's wire (3.2) and the outbox (3.3)
-- seq=<n>|at=<age now>|lo=<lowest in the outbox>|t0=<age the outbox began>|k=..|by=..|on=..|t=<age at the event>|n=..|val=..|wm=..
-- |r=..|c=..|dk=..|vs=..|km=..|s=..|b=..|cap=..|src=..|wn=<sector name>|xn=<example: the rest of the line>
function A.HarmsWireParse(param)
    local s = tostring(param or "")
    local head, xn = s, nil
    local i = s:find("|xn=", 1, true)
    if i then head, xn = s:sub(1, i - 1), s:sub(i + 4) end
    if s:sub(1, 3) == "xn=" then head, xn = "", s:sub(4) end
    local p = {}
    for pair in head:gmatch("([^|]+)") do
        local e = pair:find("=", 1, true)
        if e then p[pair:sub(1, e - 1)] = pair:sub(e + 1) end
    end
    p.xn = xn
    return p
end
-- base: the Lua time the line ARRIVED (a line held until the ledger is read keeps its own arrival time)
local function fromWire(p, base)
    local at, t = tonumber(p.at), tonumber(p.t)
    local off = (at and t) and (at - t) or 0
    local h = { k = p.k, by = (p.by == "" or p.by == nil) and "?" or p.by, on = p.on, t = (tonumber(base) or now()) - math.max(0, off), n = tonumber(p.n),
                val = tonumber(p.val), wm = (p.wm ~= "") and p.wm or nil, r = tonumber(p.r), c = (p.c ~= "") and p.c or nil,
                dk = (p.dk ~= "") and p.dk or nil, vs = tonumber(p.vs), s = tonumber(p.s), b = tonumber(p.b), cap = tonumber(p.cap),
                src = (p.src and p.src ~= "") and p.src or "md", w = (p.wn and p.wn ~= "") and p.wn or nil,
                x = (p.xn and p.xn ~= "") and p.xn or nil, _md = true }
    if p.atw and p.atw ~= "" then
        h.atw = {}
        for a in p.atw:gmatch("[^,]+") do h.atw[#h.atw + 1] = a end
    end
    return h
end
-- engine #1: when MD's outbox began (t0, on every raise and on the handshake): every MD record since then is in the outbox, so
-- only what happened before it is migrated from the world events
local function learnT0(p, base)
    local at, t0 = tonumber(p.at), tonumber(p.t0)
    if at and t0 and S.md.t0 == nil then
        S.md.t0 = math.floor((tonumber(base) or now()) - math.max(0, at - t0))
        log("AIC HARMS the wire's outbox began " .. hrs(math.max(0, at - t0)) .. " h ago: harms the engine raised since then come through it, older ones migrate")
    end
end
-- rule 4.11 an heir is not a taker: a flip is SEEN only when the new owner destroyed or captured a station of the loser in
-- that sector within TRACE_H; else TRACED to the ONE other realm that did; else lost to unknown hands, the heir a fact
function A.HarmsTraceFlip(list, heir, loser, wm, t, cfg)
    local cands, val = {}, 0
    local lim = (tonumber(t) or 0) - (tonumber(cfg.TRACE_H) or 6) * 3600
    for _, r in ipairs(list or {}) do
        if r.k == "station_lost" and r.on == loser and r.wm and r.wm == wm and (tonumber(r.t) or 0) >= lim and r.by and r.by ~= "?" and r.by ~= loser then
            cands[r.by] = true
            val = val + (tonumber(r.val) or 0)
        end
    end
    local n, one = 0, nil
    for c in pairs(cands) do n = n + 1; one = c end
    if heir and heir ~= "" and cands[heir] then return heir, "O", val end
    if n == 1 then return one, "I", val end
    return "?", nil, 0
end
function A.HarmsOnWire(param, base)
    local p = A.HarmsWireParse(param)
    base = tonumber(base) or now()
    learnT0(p, base)
    local seq = tonumber(p.seq)
    if seq == 0 then
        if not S.clocks then
            S.clocks = true
            log("AIC HARMS clocks: GameSeconds " .. tostring(now()) .. ", player.age " .. tostring(p.at) .. ", GameDay "
                .. tostring((A.GameDay and A.GameDay()) or "?"))
        end
        S.md.boot = tostring(p.at)
        return
    end
    if not seq then log("AIC HARM wire without a sequence - dropped: " .. tostring(param):sub(1, 120)) return end
    if not A.HarmsReady() then S.q[#S.q + 1] = { _wire = param, _at = base } return end
    if seq <= (tonumber(S.idx.fl) or 0) or S.seen[seq] then return end
    S.seen[seq] = true
    local lo = tonumber(p.lo)
    if lo and S.idx.fl < lo - 1 then
        log("AIC HARMS outbox gap: MD no longer holds seq " .. (S.idx.fl + 1) .. "-" .. (lo - 1) .. " (dropped there, said by its FULL line)")
        S.idx.fl = lo - 1
        S.idxDirty = true
    end
    -- engine #4: past FORCE_SEQ records open in MD's outbox, every dirty shard is saved at the next poll and acknowledged
    if lo and seq - lo >= H.FORCE_SEQ then S.forceFlush = true end
    if not S.clocks then
        S.clocks = true
        log("AIC HARMS clocks: GameSeconds " .. tostring(now()) .. ", player.age " .. tostring(p.at) .. ", GameDay " .. tostring((A.GameDay and A.GameDay()) or "?"))
    end
    local h = fromWire(p, base)
    h._seq = seq
    local cfg = A.HarmsCfg()
    if p.k == "sector_flip" or p.k == "realm_elim" then
        local loser = A.FacId(p.on)
        local list = loser and S.shards["aic_harms_v_" .. loser] or nil
        local heir = (p.by ~= "" and p.by) or nil
        local by, cls, val = A.HarmsTraceFlip(list, heir and A.FacId(heir), loser, h.wm, h.t, cfg)
        h.by = by
        h.c = cls or "O"
        if val > 0 then h.val = val end
        h.x = heir and nm(heir) or nil
        if p.k == "realm_elim" then h.k = "realm_eliminated"
        else h.k = (by == "?") and "sector_lost" or "sector_taken" end
        if by ~= "?" and cls == "I" then log("AIC HARM TRACED " .. h.k .. " " .. tostring(p.wn) .. " -> by " .. by .. " (heir " .. tostring(heir or "none") .. ")") end
        h.vs = 1
    end
    local ok, err = pcall(A.HarmRecord, h)
    if not ok then
        -- engine #6: an exception acknowledges nothing - the record stays in MD's outbox (raised again after a reload), said here
        S.stats.errs = S.stats.errs + 1
        log("[=ERROR=] AIC HARM wire error seq=" .. seq .. ": " .. tostring(err) .. " - kept in MD's outbox")
    end
end
-- the records that arrived before the whole ledger was read, placed in the order they came
local function drain()
    if not A.HarmsReady() or #S.q == 0 then return end
    local q = S.q
    S.q = {}
    local n, bad = 0, 0
    for _, x in ipairs(q) do
        local ok, err
        if x._wire then ok, err = pcall(A.HarmsOnWire, x._wire, x._at) else ok, err = pcall(place, x) end
        n = n + 1
        if not ok then bad = bad + 1; S.stats.errs = S.stats.errs + 1; log("[=ERROR=] AIC HARMS place error (a held record): " .. tostring(err)) end
    end
    log("AIC HARMS " .. n .. " record(s) held until the ledger was read, now placed" .. ((bad > 0) and (" - " .. bad .. " failed") or ""))
end
local function readyCheck()
    if A.HarmsReady() and not S.readyLogged then
        S.readyLogged = true
        log("AIC HARMS ledger ready: " .. #TOKENS .. " shard(s) in " .. string.format("%.1f", rt() - (S.bootAt or rt())) .. " s")
        drain()
    end
end

-- ---------------------------------------------------------------- the readers' API (8.1)
local function stateOrNil()
    if not A.HarmsReady() then return nil end
    return view()
end
function A.HarmsGrounds(fac, target, move, t)
    local v = stateOrNil()
    if not v then return {} end
    local cfg = A.HarmsCfg()
    return A.HarmsGroundsPure(v, tostring(fac), tostring(target), move or "warn_sanction", A._strat, tonumber(t) or now(), cfg, pairState)
end
function A.HarmsWarReasons(fac, t)
    local v = stateOrNil()
    if not v then return {} end
    return A.HarmsWarReasonsPure(v, tostring(fac), A._strat, tonumber(t) or now(), A.HarmsCfg())
end
function A.HarmsCouncilBlock(fac, legal)
    local ready = A.HarmsReady()
    if not ready then return "" end
    local cfg = A.HarmsCfg()
    local txt, dropped, why = A.HarmsBlockPure(view(), tostring(fac), A._strat, legal, now(), cfg, pairState, ready)
    local nl, first = 0, nil
    for l in tostring(txt or ""):gmatch("[^\n]+") do if l:sub(1, 2) == "- " then nl = nl + 1; first = first or l end end
    why = type(why) == "table" and why or { a = tonumber(dropped) or 0, acc = 0, al = 0 }
    log("AIC HARMS BLOCK " .. tostring(fac) .. ": " .. ((nl == 0) and tostring(txt or ""):gsub("^%s+", "") or (nl .. " line(s); the newest: " .. tostring(first):sub(3, 160)))
        .. (((tonumber(dropped) or 0) > 0) and ("; " .. dropped .. " line(s) not shown (" .. why.a .. " against us, " .. why.acc .. " accused, "
            .. why.al .. " allies)") or ""))
    return txt
end
-- simple queries: harms against `on` by `by` (nil = anyone) of these kinds within maxH hours, newest first
function A.HarmsFor(on, by, kinds, maxH)
    local v = stateOrNil()
    if not v then return nil end
    local want = {}
    for _, k in ipairs(kinds or {}) do want[k] = true end
    local t, out = now(), {}
    local lim = (tonumber(maxH) or 168) * 3600
    local function scan(list)
        for _, h in ipairs(list or {}) do
            if (next(want) == nil or want[h.k]) and (by == nil or h.by == by) and tonumber(h.f) ~= 1 and t - (tonumber(h.t) or 0) <= lim then out[#out + 1] = h end
        end
    end
    scan(v.v[on]); scan(v.a[on])
    table.sort(out, function(x, y) return x.t > y.t end)
    return out
end
-- warship deals between a and b, either way, within maxH (EconCouncilBlock: what a sanction would cost them)
function A.HarmsDeals(a, b, maxH)
    local v = stateOrNil()
    if not v then return nil end
    local t, n = now(), 0
    local lim = (tonumber(maxH) or 168) * 3600
    for _, pr in ipairs({ { a, b }, { b, a } }) do
        for _, h in ipairs(v.a[pr[2]] or {}) do
            if (h.k == "warship_sold" or h.k == "warship_given") and h.by == pr[1] and t - (tonumber(h.t) or 0) <= lim then n = n + N(h) end
        end
    end
    return n
end
local function findRec(id)
    local tok = S.where[id]
    if tok then for _, h in ipairs(S.shards[tok] or {}) do if h.id == id then return h, tok end end end
    for tk, list in pairs(S.shards) do for _, h in ipairs(list) do if h.id == id then S.where[id] = tk; return h, tk end end end
    return nil
end
A.HarmsFind = findRec
-- chain "e" (a warning), "w" (an ultimatum), nil (either)
function A.HarmsIsUsed(fac, keys, chain)
    fac = tostring(fac)
    for _, k in ipairs(keys or {}) do
        local h = findRec(k)
        if h then
            local te, tw = eOf(h, fac), wOf(h, fac)
            if (chain == "e" and te) or (chain == "w" and tw) or (chain == nil and (te or tw)) then return true end
        end
    end
    return false
end
-- a council used these harms for chain e (a warning) or w (an ultimatum: kept BESIDE an earlier warning, laws review #3)
function A.HarmsUse(keys, chain, warner, t)
    t = math.floor(tonumber(t) or now())
    warner = tostring(warner)
    local n = 0
    for _, k in ipairs(keys or {}) do
        local h, tok = findRec(k)
        if h then
            if chain == "w" then
                h.uw = type(h.uw) == "table" and h.uw or {}
                h.uw[warner] = t
            else
                h.u = type(h.u) == "table" and h.u or {}
                h.u[warner] = tostring(chain) .. ":" .. t
                if chain == "e" then h.es = type(h.es) == "table" and h.es or {}; h.es[warner] = "o:" .. t end
            end
            markDirty(tok, true, true)
            n = n + 1
        end
    end
    if n > 0 then log("AIC HARMS USED " .. n .. " by " .. warner .. " for chain " .. tostring(chain)) end
    return n
end
-- a move that was never made (a warning or an ultimatum whose envoy was lost, a warning MD refused): its harms are free again
-- for that council. chain "e" (the default) or "w"
function A.HarmsUnuse(keys, warner, chain)
    warner = tostring(warner)
    local n = 0
    for _, k in ipairs(keys or {}) do
        local h, tok = findRec(k)
        if h and chain == "w" then
            if type(h.uw) == "table" and h.uw[warner] then h.uw[warner] = nil; markDirty(tok, true, true); n = n + 1 end
        elseif h and type(h.u) == "table" and h.u[warner] and tostring(h.u[warner]):sub(1, 1) == "e" then
            h.u[warner] = nil
            if type(h.es) == "table" then h.es[warner] = nil end
            markDirty(tok, true, true)
            n = n + 1
        end
    end
    return n
end
-- the state of a warner's e chain on these harms: "m" met or lifted (a family lock starts), "d" defied (released to chain w),
-- "l" lapsed unanswered (used up, but no family lock: nothing was settled - laws review #6)
function A.HarmsChainState(keys, warner, state, t)
    t = math.floor(tonumber(t) or now())
    warner = tostring(warner)
    local n = 0
    for _, k in ipairs(keys or {}) do
        local h, tok = findRec(k)
        if h then
            h.es = type(h.es) == "table" and h.es or {}
            local cur = esOf(h, warner)
            if not (cur == "d" and (state == "m" or state == "l")) then   -- a defiance is never undone by a later lift or lapse
                h.es[warner] = tostring(state) .. ":" .. t
                if state == "m" then
                    local K = kindOf(h)
                    if K and K.fam and h.by and h.by ~= "?" then S.idx.fam[warner .. ">" .. h.by .. ">" .. K.fam] = t; S.idxDirty = true end
                end
                markDirty(tok, true, true)
                n = n + 1
            end
        end
    end
    if n > 0 then log("AIC HARMS CHAIN " .. warner .. " " .. tostring(state) .. " on " .. n .. " harm(s)") end
    return n
end
-- peace between two realms is remembered (e_afterPeace: a war's harms may ground a demand for compensation after it)
function A.HarmsPeace(a, b, t)
    a, b = tostring(a or ""), tostring(b or "")
    if a == "" or b == "" or a == b then return end
    local pk = (a < b) and (a .. "|" .. b) or (b .. "|" .. a)
    S.idx.peace[pk] = math.floor(tonumber(t) or now())
    S.idxDirty = true
end
-- laws review #4/#5: an ultimatum's OWN reasons (the line the council chose), kept until it is answered by war or withdrawn.
-- declare_war cites exactly these; an ultimatum whose envoy never arrived gives them back (chain w undone)
function A.HarmsUltSet(fac, g, cb, hks, t)
    local key = tostring(fac) .. ">" .. tostring(g)
    if cb == nil then
        S.idx.ult[key] = nil
    else
        local l = {}
        for _, k in ipairs(type(hks) == "table" and hks or {}) do l[#l + 1] = tostring(k) end
        S.idx.ult[key] = { cb = tostring(cb):sub(1, 300), hks = l, t = tonumber(t) or 0, tl = math.floor(now()) }
    end
    S.idxDirty = true
end
function A.HarmsUltGet(fac, g)
    local u = S.idx.ult[tostring(fac) .. ">" .. tostring(g)]
    return (type(u) == "table") and u or nil
end
function A.HarmsUltLost(fac, g)
    local u = A.HarmsUltGet(fac, g)
    if not u then return 0 end
    local n = A.HarmsUnuse(u.hks, fac, "w")
    S.idx.ult[tostring(fac) .. ">" .. tostring(g)] = nil
    S.idxDirty = true
    log("AIC HARMS the ultimatum of " .. tostring(fac) .. " to " .. tostring(g) .. " never arrived: " .. n .. " reason(s) free again")
    return n
end

-- ---------------------------------------------------------------- loading: the closed shard set, every token at file load (7.2)
local function onShard(tok, card)
    local stored = {}
    if type(card) == "table" and type(card.h) == "table" then
        local onId = tok:match("^aic_harms_[va]_(.+)$")
        for _, p in ipairs(card.h) do if type(p) == "table" then stored[#stored + 1] = A.HarmsUnpack(p, onId) end end
    end
    -- what is in memory before the read is merged INTO the stored list, newer last - never written over it (the FrontsHydrate rule)
    local mem = S.shards[tok] or {}
    S.shards[tok] = stored
    S.answered[tok] = true
    for _, h in ipairs(stored) do
        if h.id then
            S.where[h.id] = tok
            if h.dk then ringAdd(h.dk, tok, h.id, tonumber(h.t) or 0) end
            -- engine #14: new ids continue after the highest stored one, whatever the index says (a lost index restarts at 0)
            local n = tonumber(tostring(h.id):match("^H(%d+)$"))
            if n and n > (tonumber(S.idx.seq) or 0) then S.idx.seq = n; S.idxDirty = true end
        end
    end
    for _, h in ipairs(mem) do table.insert(S.shards[tok], h) end
    if #stored > 0 then log("harms restored: " .. tok:sub(11) .. " n=" .. #stored) end
    readyCheck()
end
local hydrated = {}
local function hydrateFst()
    if hydrated[FST_TOKEN] or not A.LoadCard then return end
    hydrated[FST_TOKEN] = true
    A.LoadCard(FST_TOKEN, function(card)
        if type(card) == "table" and type(card.fst) == "table" then
            for f, v in pairs(card.fst) do if type(v) == "table" and S.idx.fst[f] == nil then S.idx.fst[f] = v end end
        end
        S.fstRead = true
    end)
end
local function hydrateShard(tok)
    if hydrated[tok] or not A.LoadCard then return end
    hydrated[tok] = true
    A.LoadCard(tok, function(card) onShard(tok, card) end)
end
function A.HarmsPushMode(force)
    if not AddUITriggeredEvent then return false end
    local lv = H.LEVERS or {}
    local on = (H.ON ~= false) and 1 or 0
    local yd, pi, po, co, st = lv.yard and 1 or 0, lv.piracy and 1 or 0, lv.police and 1 or 0, lv.contest and 1 or 0, lv.stations and 1 or 0
    local key = string.format("%d:%d:%d:%d:%d:%d", on, yd, pi, po, co, st)
    if not force and S.lastModeKey == key then return false end
    S.lastModeKey = key
    pcall(function() AddUITriggeredEvent("ai_influence", "harm_mode", { on = on, yard = yd, piracy = pi, police = po, contest = co, stations = st }) end)
    return true
end
function A.HarmsHydrateIndex()
    if hydrated[INDEX_TOKEN] or not A.LoadCard then return end
    hydrated[INDEX_TOKEN] = true
    S.bootAt = S.bootAt or rt()
    A.LoadCard(INDEX_TOKEN, function(card)
        local I = S.idx
        if type(card) == "table" then
            I.seq = math.max(tonumber(I.seq) or 0, tonumber(card.seq) or 0)
            I.fl = math.max(tonumber(I.fl) or 0, tonumber(card.fl) or 0)
            for _, k in ipairs({ "mig", "fam", "eng", "peace", "ign", "ult" }) do
                if type(card[k]) == "table" then for f, v in pairs(card[k]) do if I[k][f] == nil then I[k][f] = v end end end
            end
            for f, v in pairs(unpackArch(card.arch)) do if I.arch[f] == nil then I.arch[f] = v end end
            -- an index from before the fix pass kept the footholds' counts: they move to their own card
            if type(card.fst) == "table" then
                for f, v in pairs(card.fst) do if I.fst[f] == nil then I.fst[f] = v; S.fstDirty = true end end
            end
            I.youOnT = I.youOnT or card.youOnT
            -- an index from before the fix pass has run its migration: no Lua-made harm migrates again
            I.t0L = I.t0L or tonumber(card.t0L) or 0
            -- the sequences stored above fl (engine #3): never raised again
            for _, q in ipairs(unpackSeqs(card.ab)) do if q > I.fl then S.done[q] = true; S.seen[q] = true end end
            -- the index's shard list is only a cross-check: every token was registered at load, whatever it says
            local listed = 0
            if type(card.shards) == "string" then for _ in card.shards:gmatch("[^,]+") do listed = listed + 1 end
            elseif type(card.shards) == "table" then listed = #card.shards end
            S.indexListed = listed
        else
            -- the ledger begins now: a harm Lua makes from here on is recorded live, an older one migrates (engine #1)
            I.t0L = I.t0L or math.floor(now())
        end
        S.ackSent = I.fl
        S.idxRead = true
        -- MD re-raises every outbox record after this sequence (a /reloadui loses Lua's state, never MD's outbox), and answers
        -- the handshake with the outbox's start (t0)
        if AddUITriggeredEvent then
            pcall(function() AddUITriggeredEvent("ai_influence", "harm_resync", { fl = S.idx.fl }) end)
            A.HarmsPushMode(true)
        end
        log("AIC HARMS index read: seq " .. tostring(S.idx.seq) .. ", MD records stored through " .. tostring(S.idx.fl) .. " - resync asked")
        readyCheck()
    end)
end

-- ---------------------------------------------------------------- migration (7.5): once per source, idempotent, never engages
-- MD's kinds (their outbox began at S.md.t0) and Lua's (the ledger began at S.idx.t0L): a migrated event at or after that start
-- is already live on the record (engine #1)
local MD_KIND = { station_lost = true, capital_lost = true, sector_taken = true, sector_lost = true, realm_eliminated = true,
                  warship_sold = true, warship_given = true }
-- pure: is m (a migrated record) the same event as r (a stored one)? the same victim, kind (a flip either way), sector and name
-- where both say one, harmer where both name one, and time within TWIN_S of r's span - the backstop for the hour around t0
function A.HarmsTwin(m, r, cfg)
    local function grp(k) return (k == "sector_taken" or k == "sector_lost") and "flip" or tostring(k) end
    if grp(m.k) ~= grp(r.k) or tostring(m.on) ~= tostring(r.on) or tonumber(r.f) == 1 then return false end
    local W = tonumber(cfg and cfg.TWIN_S) or 3600
    local mt, r0, r1 = tonumber(m.t) or 0, tonumber(r.t0) or tonumber(r.t) or 0, tonumber(r.t) or 0
    if mt < r0 - W or mt > r1 + W then return false end
    if m.by ~= "?" and r.by ~= "?" and m.by ~= r.by then return false end
    if (m.w or "") ~= "" and (r.w or "") ~= "" and m.w ~= r.w then return false end
    if (m.x or "") ~= "" and (r.x or "") ~= "" then
        local a, b = tostring(m.x), tostring(r.x)
        if not (a:sub(1, #b) == b or b:sub(1, #a) == a) then return false end
    end
    return true
end
local function mig(h)
    h._mig = true
    h.eng = 1
    h.apx = h.apx or 1
    h.src = h.src or "mig"
    -- every migrated record is dated to the middle of its hour (t = hour * 3600 + 1800)
    local cut = MD_KIND[tostring(h.k)] and S.md.t0 or S.idx.t0L
    if cut and (tonumber(h.t) or 0) - 1800 >= cut then S.migLive = (S.migLive or 0) + 1; return nil, "live" end
    local cfg = A.HarmsCfg()
    local on = A.FacId(h.on)
    if on then
        local K = KIND[tostring(h.k)]
        for _, r in ipairs(S.shards["aic_harms_" .. ((K and K.arms) and "a_" or "v_") .. on] or {}) do
            if A.HarmsTwin({ k = h.k, on = on, by = A.FacId(h.by) or "?", t = h.t, w = h.w, x = h.x }, r, cfg) then
                S.migTwin = (S.migTwin or 0) + 1
                return nil, "twin"
            end
        end
    end
    return A.HarmRecord(h)
end
-- pure: the world events -> harm records (C1/C2 under rule 4.11 as far as the events allow, C4, E1, A1/A2, P12)
function A.HarmsFromWorldEvents(evts)
    local out = {}
    local stations = {}
    for _, e in ipairs(evts or {}) do
        local to = tostring(e.to or "")
        if e.k == "combat" and (to:find(" was destroyed by ", 1, true) or to:find(" was captured by ", 1, true)) then
            local cap = to:find(" was captured by ", 1, true) ~= nil
            local sec = to:match("%) in (.-) was ") or to:match(" in (.-) was ")
            local af, bf = tostring(e.af or ""), tostring(e.bf or "")
            if bf ~= "" and not (cap and af == "") then   -- an ownerless "capture" is vanilla retiring a station (rule 4.9)
                local h = { k = "station_lost", s = 1, cap = cap and 1 or 0, by = (af ~= "") and af or "?", on = bf,
                            t = (tonumber(e.d) or 0) * 3600 + 1800, w = sec, x = to:match("^(.-) %(") or to:match("^(.-) was "),
                            dk = "wev:sx:" .. bf .. ":" .. tostring(e.d) .. ":" .. tostring(sec), src = "mig:wev", c = "O" }
                out[#out + 1] = h
                if sec then stations[#stations + 1] = h end
            end
        end
    end
    for _, e in ipairs(evts or {}) do
        local to = tostring(e.to or "")
        local af, bf = tostring(e.af or ""), tostring(e.bf or "")
        local t = (tonumber(e.d) or 0) * 3600 + 1800
        if e.k == "combat" and to:find(" has changed hands", 1, true) and bf ~= "" then
            local sec = to:match("^(.-) has changed hands")
            -- C1 only when the taker destroyed or captured a station of the loser there within TRACE_H, as far as the events tell
            local cands, val = {}, 0
            for _, s in ipairs(stations) do
                if s.on == bf and s.w == sec and s.t >= t - H.TRACE_H * 3600 and s.t <= t + 3600 and s.by ~= "?" then cands[s.by] = true end
            end
            local n, one = 0, nil
            for c in pairs(cands) do n = n + 1; one = c end
            local by, c = "?", "O"
            if af ~= "" and cands[af] then by = af elseif n == 1 then by, c = one, "I" end
            out[#out + 1] = { k = (by == "?") and "sector_lost" or "sector_taken", by = by, on = bf, t = t, w = sec, c = c,
                              x = (af ~= "") and nm(af) or nil, dk = "wev:flip:" .. bf .. ":" .. tostring(e.d) .. ":" .. tostring(sec), src = "mig:wev" }
        elseif e.k == "combat" and to:find("lies unclaimed", 1, true) and bf ~= "" then
            out[#out + 1] = { k = "sector_lost", by = "?", on = bf, t = t, w = to:match("^(.-) has fallen out of"), src = "mig:wev",
                              dk = "wev:flip:" .. bf .. ":" .. tostring(e.d) }
        elseif e.k == "security" and af ~= "" and bf ~= "" and af ~= "player" then
            out[#out + 1] = { k = "spy_caught", by = bf, on = af, t = t, dk = "esp:" .. af .. ":" .. bf .. ":" .. tostring(e.d), src = "mig:wev", vs = 1 }
        elseif e.k == "combat" and af ~= "" and bf ~= "" and (to:find(" sold the warship ", 1, true) or to:find(" handed the warship ", 1, true)) then
            local sold = to:find(" sold the warship ", 1, true) ~= nil
            local rawVal = sold and (to:match(" for a reported ([%d,]+) Cr") or to:match(" for ([%d,]+) Cr")) or nil
            local saleVal = (rawVal and tonumber((rawVal:gsub(",", "")))) or (sold and tonumber(e.val) or nil)
            out[#out + 1] = { k = sold and "warship_sold" or "warship_given", by = af, on = bf, t = t, val = saleVal,
                              x = to:match(" the warship (.-) to "), dk = "deal:wev:" .. af .. ":" .. bf .. ":" .. tostring(e.d), src = "mig:wev" }
        elseif e.k == "combat" and to:find(" REBELS against its suzerain", 1, true) and af ~= "" and bf ~= "" then
            out[#out + 1] = { k = "rebellion", by = af, on = bf, t = t, dk = "rebel:" .. af .. ":" .. tostring(e.d), src = "mig:wev" }
        end
    end
    return out
end
-- the warnings' cause codes (C~ / T~ / S~ / W~ with on, by, d) -> the migrated harms they used, and the chain state
function A.HarmsMigUsed(econ)
    local marks = {}
    local function one(warner, target, rec)
        if type(rec) ~= "table" then return end
        local code = tostring(rec.why or "")
        local k, on, by, d = code:match("^(%a)~([^~]*)~([^~]*)~([^~]*)")
        if not k then return end
        local kind = ({ C = "spy_caught", T = "sector_taken", S = "station_lost", W = "warship_sold" })[k]
        local state = rec.defied and "d" or ((rec.metT or A.EconMet and A.EconMet(rec)) and "m" or "o")
        marks[#marks + 1] = { warner = by, harmer = on, kind = kind, d = tonumber(d), state = state }
    end
    for by, l in pairs((econ and econ.warn) or {}) do for on, w in pairs(l) do one(by, on, w) end end
    for _, s in pairs((econ and econ.sanc) or {}) do one(s.by, s.on, s) end
    return marks
end
local function runMigration()
    local I, done = S.idx, 0
    S.migWait = nil
    local function flag(k, n, extra) I.mig[k] = math.floor(now()); S.idxDirty = true; log("AIC HARMS MIGRATED " .. k .. " n=" .. n .. (extra or "")); done = done + 1 end
    local function said() local l, t = S.migLive or 0, S.migTwin or 0; S.migLive, S.migTwin = 0, 0; return "; already live " .. l .. ", twins " .. t end
    if not I.mig.wev then
        if A._wevReady and S.md.t0 then
            local n, q = 0, 0
            S.migLive, S.migTwin = 0, 0
            for _, h in ipairs(A.HarmsFromWorldEvents(A._worldEvents)) do
                local r = mig(h)
                if r then n = n + 1; if h.by == "?" then q = q + 1 end end
            end
            flag("wev", n, " (unattributed " .. q .. said() .. ")")
        else S.migWait = A._wevReady and "the wire's start (MD has not said when its outbox began)" or "world events" end
    end
    if not I.mig.spybook then
        local book = A.SpyBookEnsure and A.SpyBookEnsure() or A._spyBook
        if type(book) == "table" then
            local n = 0
            S.migLive, S.migTwin = 0, 0
            for key, v in pairs(book.caught or {}) do
                local host, owner = tostring(key):match("^([^>]+)>(.+)$")
                local hh = tonumber(type(v) == "table" and v.h)
                if host and owner and hh and host ~= "player" and owner ~= "player" and now() - hh * 3600 <= 168 * 3600 then
                    if mig({ k = "spy_caught", by = owner, on = host, t = hh * 3600 + 1800, dk = "esp:" .. host .. ":" .. owner .. ":" .. hh, src = "mig:spybook", vs = 1 }) then n = n + 1 end
                end
            end
            flag("spybook", n, " (" .. said():sub(3) .. ")")
        else S.migWait = "the spy book" end
    end
    if not I.mig.claims then
        if A._stratLoaded and type(A._stratSt) == "table" and S.md.t0 then
            -- a claim migrates as a taking only where its holder is the taker the world event named; StratClaimFlip moves the
            -- holder to each later winner and keeps the first d, so otherwise it is a loss to unknown hands with the holder a fact
            local takers = {}
            for _, e in ipairs(A._worldEvents or {}) do
                local sec = tostring(e.to or ""):match("^(.-) has changed hands")
                if sec and e.af and e.bf then takers[tostring(e.bf) .. "|" .. sec] = tostring(e.af) end
            end
            local n, q = 0, 0
            S.migLive, S.migTwin = 0, 0
            for loser, list in pairs(A._stratSt.claims or {}) do
                for sec, c in pairs(type(list) == "table" and list or {}) do
                    if type(c) == "table" and c.holder and tonumber(c.d) and now() - tonumber(c.d) * 3600 <= 168 * 3600 and not takers[loser .. "|" .. sec] then
                        local by = "?"
                        if mig({ k = (by == "?") and "sector_lost" or "sector_taken", by = by, on = loser, t = tonumber(c.d) * 3600 + 1800, w = sec,
                                 x = nm(c.holder), dk = "claim:" .. loser .. ":" .. sec .. ":" .. tostring(c.d), src = "mig:claims" }) then
                            n = n + 1; if by == "?" then q = q + 1 end
                        end
                    end
                end
            end
            flag("claims", n, " (unattributed " .. q .. said() .. ")")
        else S.migWait = S.md.t0 and "the councils' claims" or "the wire's start (MD has not said when its outbox began)" end
    end
    if not I.mig.econ and I.mig.wev then
        if A._econLoaded and type(A._econ) == "table" then
            local marks, used = A.HarmsMigUsed(A._econ), 0
            for _, m in ipairs(marks) do
                if m.kind and m.warner and m.harmer then
                    local cand = {}
                    if m.kind == "warship_sold" then
                        for tok, list in pairs(S.shards) do
                            if tok:find("^aic_harms_a_") then for _, h in ipairs(list) do cand[#cand + 1] = { h = h, tok = tok } end end
                        end
                    else
                        for _, h in ipairs(S.shards["aic_harms_v_" .. tostring(m.warner)] or {}) do cand[#cand + 1] = { h = h, tok = "aic_harms_v_" .. tostring(m.warner) } end
                    end
                    for _, c in ipairs(cand) do
                        local h = c.h
                        if (h.k == m.kind or (m.kind == "warship_sold" and h.k == "warship_given")) and h.by == m.harmer and (not m.d or math.abs(math.floor(h.t / 3600) - m.d) <= 1) then
                            h.u = type(h.u) == "table" and h.u or {}
                            h.u[m.warner] = "e:" .. math.floor(now())
                            h.es = type(h.es) == "table" and h.es or {}
                            h.es[m.warner] = m.state .. ":" .. math.floor(now())
                            markDirty(c.tok, true)
                            used = used + 1
                        end
                    end
                end
            end
            flag("econ", #marks, " (used " .. used .. ")")
        else S.migWait = "the sanctions record" end
    end
    -- the player's column (service, loans) migrates with S6, when its kinds have producers
    if I.mig.wev and I.mig.spybook and I.mig.claims and I.mig.econ and not S.migSaid then
        S.migSaid = true
        if done == 0 then log("AIC HARMS migration: all sources done") end
    end
end

-- ---------------------------------------------------------------- the census: footholds, the heartbeat
-- L-G (R13): their station count in our sectors rose since the last census (the last counts are on the index card, so a
-- /reloadui never makes a false diff). Council realms only, and never a zero: a realm missing from the last count had none
-- there (engine #8: the card kept a zero for every faction that ever built in a realm's sectors)
function A.HarmsFootholdDiff(prev, pic)
    local out, nextF = {}, {}
    for g, n in pairs((pic and pic.fst) or {}) do
        n = tonumber(n) or 0
        if REALM[g] and n > 0 then nextF[g] = n end
    end
    if type(prev) == "table" then
        for g, n in pairs(nextF) do
            local was = tonumber(prev[g]) or 0
            if n > was then out[#out + 1] = { g = g, add = n - was, now = n } end
        end
    end
    table.sort(out, function(x, y) return x.g < y.g end)
    return out, nextF
end
local function onCensusPicture(params)
    if not (S.idxRead and A.HarmsReady() and S.fstRead) then return end   -- never a diff against counts not read yet
    local pic = A.StratParse and A.StratParse(params) or nil
    if type(pic) ~= "table" or not pic.fac or pic.fac == "" then return end
    local fac = pic.fac
    local prev = S.idx.fst[fac]
    local grew, nextF = A.HarmsFootholdDiff(prev, pic)
    local same = type(prev) == "table"
    if same then
        for g, n in pairs(nextF) do if tonumber(prev[g]) ~= n then same = false end end
        for g in pairs(prev) do if nextF[g] == nil then same = false end end
    end
    S.idx.fst[fac] = nextF
    if not same then S.fstDirty = true end   -- written only when a count changed
    for _, x in ipairs(grew) do
        local r = tonumber((pic.rels or {})[x.g])
        if r and r > REL().WAR and r < REL().ALLY and not (pic.relLocked or {})[x.g] then
            A.HarmRecord({ k = "foothold_grew", by = x.g, on = fac, n = x.add, x = "now " .. x.now .. " stations", src = "lua:census", vs = 1,
                           dk = "fst:" .. x.g .. ":" .. fac .. ":" .. x.now })
        end
    end
end
-- engine #2: the records made before the first FULL census, completed by it (relation of the pair; who was at war with the buyer)
local function fillPending()
    local na, nr = 0, 0
    for tok, list in pairs(S.shards) do
        for _, h in ipairs(list) do
            if tonumber(h.aq) == 1 then
                h.atw = atwOf(h.by, h.on); h.aq = nil; na = na + 1; markDirty(tok, true)
            end
            if tonumber(h.rq) == 1 then
                local r = relNow(A._strat, h.on, h.by)
                if r then h.r = math.floor(r * 100 + 0.5) / 100 end
                h.rq = nil; nr = nr + 1; markDirty(tok, true)
            end
        end
    end
    if na + nr > 0 then log("AIC HARMS completed by the first full census: " .. na .. " arms record(s) (who was at war with the buyer), " .. nr .. " relation(s)") end
end
-- did this census's burst reach every picture it raised? (aic_strategy keeps the pictures; one held back by its own load is not)
local function burstFull()
    local n = 0
    for _, p in pairs(A._strat or {}) do
        if type(p) == "table" and (tonumber(p.t) or -1e9) >= (tonumber(S.burstT0) or 0) - 1 then n = n + 1 end
    end
    return n >= math.max(1, tonumber(S.burstN) or 0), n
end
local function heartbeat(full)
    if not S.idxRead or not A.HarmsReady() then
        local un = unanswered()
        local t0 = S.bootAt or rt()
        local line = "AIC HARMS census: ledger not ready (" .. (#TOKENS + 1 - #un) .. " of " .. (#TOKENS + 1) .. " shard(s) read)"
        if rt() - t0 > H.READY_WARN_S then
            log(line .. " - [=ERROR=] AIC HARMS not ready: " .. #un .. " of " .. (#TOKENS + 1) .. " shard(s) unanswered: " .. table.concat(un, ", "):sub(1, 400))
        else log(line) end
        return
    end
    if full and not S.stratFull then
        S.stratFull = true
        local okf, errf = pcall(fillPending)
        if not okf then errOnce("fill", "AIC HARMS census error (completing records): " .. tostring(errf)) end
    end
    if S.stratFull then
        local ok, err = pcall(runMigration)
        if not ok then S.stats.errs = S.stats.errs + 1; log("[=ERROR=] AIC HARMS migration error: " .. tostring(err)) end
    else
        S.migWait = "a full census (every realm's picture)"
    end
    local cfg = A.HarmsCfg()
    local t = now()
    local v = view()
    local P, G, W = 0, 0, 0
    for fac in pairs(A._strat or {}) do
        if REALM[fac] then
            local okg, gr = pcall(A.HarmsDiagnosePure, v, fac, A._strat, t, cfg, pairState)
            if okg then P = P + gr.T; G = G + gr.g else errOnce("diag", "AIC HARMS census error (diagnosis " .. tostring(fac) .. "): " .. tostring(gr)) end
            local okw, wr = pcall(A.HarmsWarReasonsPure, v, fac, A._strat, t, cfg)
            if okw then for _, x in ipairs(wr) do if not x.wUsed then W = W + 1 end end
            else errOnce("reasons", "AIC HARMS census error (war reasons " .. tostring(fac) .. "): " .. tostring(wr)) end
        end
    end
    local Nn, Sn, oldest, o, i, r, u = 0, 0, 0, 0, 0, 0, 0
    for _, list in pairs(S.shards) do
        if #list > 0 then Sn = Sn + 1 end
        for _, h in ipairs(list) do
            Nn = Nn + 1
            oldest = math.max(oldest, t - (tonumber(h.t0) or h.t))
            if h.c == "I" then i = i + 1 elseif h.c == "R" then r = r + 1 else o = o + 1 end
            if h.by == "?" then u = u + 1 end
            -- engagement waits for the victim to learn (tk): a harm that became known since the last census calls its council now
            if tonumber(h.eng) ~= 1 and tonumber(h.f) ~= 1 and (tonumber(h.tk) or h.t) <= t and t - h.t <= H.PRESS_H * 3600 then
                pcall(engage, h, A.HarmsTier(h, list, t, cfg))
            end
        end
    end
    local m = S.md or {}
    local st = S.stats
    log("AIC HARMS census: " .. P .. " pair(s) scanned, " .. G .. " sanction ground(s), " .. W .. " war reason(s); ledger " .. Nn .. " harm(s) in "
        .. Sn .. " shard(s), oldest " .. hrs(oldest) .. " h; seen " .. o .. " traced " .. i .. " reported " .. r .. "; unattributed " .. u
        .. "; archived " .. st.arch .. "; skipped " .. tostring(m.skip or 0) .. " (recycle " .. tostring(m.rec or 0) .. ", method "
        .. tostring(m.km or 0) .. ", unconfirmed police " .. tostring(m.pol or 0) .. "); dup " .. st.dup
        -- laws review #12: switched off is said, with what it refused - a quiet galaxy and a closed ledger never read alike
        .. "; recording " .. ((H.ON == false) and ("OFF (" .. st.off .. " refused)") or "on") .. "; player harms "
        .. ((H.YOU == false) and ("off (" .. st.youOff .. " refused)") or "on")
        .. ((st.errs > 0) and ("; errors " .. st.errs) or "")
        .. (S.migWait and ("; migration waits for " .. S.migWait) or ""))
    if cfg.keepRaised and not S.keepSaid then S.keepSaid = true; log("AIC HARMS keep raised to " .. cfg.KEEP_H .. " h to cover the windows") end
    if S.indexListed and S.indexListed ~= Sn and not S.listSaid then
        S.listSaid = true
        log("AIC HARMS index lists " .. S.indexListed .. " shard(s), found " .. Sn)
    end
end
A.HarmsHeartbeat = heartbeat
-- the ECON GROUNDS line's numbers, for aic_econ.lua's census log and the DEBUG row
function A.HarmsDiagnose(fac)
    if not A.HarmsReady() then return nil end
    return A.HarmsDiagnosePure(view(), tostring(fac), A._strat, now(), A.HarmsCfg(), pairState)
end
-- FACTION PICTURES (DEBUG): one row per realm - harms in the window, grounds, and why there are none
function A.HarmsDebugRows()
    local out = {}
    if not A.HarmsReady() then
        out[1] = { fac = "the ledger", tt = "not ready: " .. #unanswered() .. " card(s) still being read" }
        return out
    end
    local cfg = A.HarmsCfg()
    local facs = {}
    for f in pairs(A._strat or {}) do if REALM[f] then facs[#facs + 1] = f end end
    table.sort(facs)
    for _, f in ipairs(facs) do
        local d = A.HarmsDiagnose(f)
        if d and d.n > 0 then
            local why = {}
            for _, x in ipairs({ { "w", "at war" }, { "l", "relation fixed" }, { "x", "answered" }, { "f", "settled" }, { "q", "below the floor" },
                                 { "s", "quiet time" }, { "c", "target capped" }, { "y", "not yet known" }, { "o", "facts only" } }) do
                if (d[x[1]] or 0) > 0 then why[#why + 1] = d[x[1]] .. " " .. x[2] end
            end
            out[#out + 1] = { fac = nm(f), tt = d.n .. " harm(s) in " .. cfg.GROUND_H .. " h, " .. d.g .. " ground(s) against " .. d.k .. " realm(s)"
                .. ((#why > 0) and (" - " .. table.concat(why, ", ")) or "") }
        end
    end
    if #out == 0 then out[1] = { fac = "every realm", tt = "no harm against any realm in the last " .. cfg.GROUND_H .. " hours" } end
    return out
end

-- the player switched "Councils may sanction you" on (#890 D1-ECON, S8): only harms after this moment ever count
function A.HarmsYouOn()
    S.idx.youOnT = math.floor(now())
    S.idxDirty = true
end

-- ---------------------------------------------------------------- events
local lastCensus = -1e9
-- engine #2: one census raises every realm's picture in a burst; the census runs once the burst has settled (no picture for
-- CENSUS_SETTLE_S), so it reads every realm - never only the first one after a load. force: run it now (the gate)
function A.HarmsCensusPoll(force)
    if not S.censusDue then return false end
    if not force and rt() - (tonumber(S.lastPic) or 0) < H.CENSUS_SETTLE_S then return false end
    S.censusDue = false
    local full = burstFull()
    local ok, err = pcall(heartbeat, full)
    if not ok then S.stats.errs = S.stats.errs + 1; log("[=ERROR=] AIC HARMS census error: " .. tostring(err)) end
    local okf, errf = pcall(A.HarmsFlush, true)   -- MD's minor harms are saved at the census (its outbox held them meanwhile)
    if not okf then S.stats.errs = S.stats.errs + 1; log("[=ERROR=] AIC HARMS flush error: " .. tostring(errf)) end
    return true
end
if RegisterEvent then
    RegisterEvent("AIChat.harm", function(_, param)
        local ok, err = pcall(A.HarmsOnWire, param)
        if not ok then S.stats.errs = S.stats.errs + 1; log("[=ERROR=] AIC HARM wire error " .. tostring(err)) end
    end)
    -- MD's 5-min counts (what it filtered out on purpose), for the census line
    RegisterEvent("AIChat.harm_flush", function(_, param)
        local p = A.HarmsWireParse(param)
        S.md.skip, S.md.rec, S.md.km, S.md.pol = tonumber(p.skip) or 0, tonumber(p.rec) or 0, tonumber(p.km) or 0, tonumber(p.pol) or 0
    end)
    RegisterEvent("AIChat.strat_picture", function(_, params)
        local okp, errp = pcall(onCensusPicture, params)
        if not okp then S.stats.errs = S.stats.errs + 1; log("[=ERROR=] AIC HARMS census error (a picture): " .. tostring(errp)) end
        local t = rt()
        if not S.censusDue then
            if t - lastCensus < 60 then return end   -- one census sends every realm's picture: once per census
            S.censusDue, S.burstT0, S.burstN, lastCensus = true, t, 0, t
        end
        S.burstN = (tonumber(S.burstN) or 0) + 1
        S.lastPic = t
    end)
    -- peace (md Strat_apply) is remembered for e_afterPeace; a council's words and moves, once APPLIED, are harms (S5: P1 an
    -- ultimatum, P3 a denunciation, P5 war declared, P6 a peace refused, P15 an alliance broken) - a refused one is nothing
    RegisterEvent("AIChat.strat_applied", function(_, params)
        local q = A.HarmsWireParse(params)
        if (q.bad or "") ~= "" then return end
        if q.kind == "accept_peace" or q.kind == "surrender" then pcall(A.HarmsPeace, q.fac, q.target) end
        local k = A.HARMS_STRAT_WORDS[tostring(q.kind or "")]
        if k and q.fac and q.target and q.target ~= "" and q.target ~= "none" then
            pcall(A.HarmRecord, { k = k, by = q.fac, on = q.target, src = "md:strat", vs = 1,
                dk = tostring(q.kind) .. ":" .. tostring(q.fac) .. ":" .. tostring(q.target) .. ":" .. math.floor(now() / 60) })
        end
    end)
    -- P12 / P13 (S5): a vassal that rises or renounces its oath (md aic_politics On_pol_release tells Lua as AIChat.vassal)
    RegisterEvent("AIChat.vassal", function(_, params)
        local q = A.HarmsWireParse(params)
        if q.on == "0" and q.v and q.s and q.v ~= "" and q.s ~= "" then
            if q.mode == "rebellion" then
                pcall(A.HarmRecord, { k = "rebellion", by = q.v, on = q.s, src = "md:politics", vs = 1, dk = "rebel:" .. q.v .. ":" .. math.floor(now() / 60) })
            elseif q.mode == "renounce" then
                pcall(A.HarmRecord, { k = "oath_renounced", by = q.v, on = q.s, src = "md:politics", vs = 1, dk = "renounce:" .. q.v .. ":" .. math.floor(now() / 60) })
            end
        end
    end)
    RegisterEvent("AIChat.poll", function()
        local okc, errc = pcall(A.HarmsCensusPoll)
        if not okc then S.stats.errs = S.stats.errs + 1; log("[=ERROR=] AIC HARMS census error: " .. tostring(errc)) end
        if S.idxRead then
            pcall(A.HarmsPushMode, false)
            local force = S.forceFlush and rt() - (tonumber(S.forceAt) or -1e9) >= H.FORCE_GAP_S
            if force then S.forceFlush = false; S.forceAt = rt() end
            local ok, err = pcall(A.HarmsFlush, force)
            if not ok then S.stats.errs = S.stats.errs + 1; log("[=ERROR=] AIC HARMS flush error: " .. tostring(err)) end
        end
    end)
end

-- every token of the closed set registers NOW, with an eager read (#805): a write before its read is held by the guard, and an
-- unregistered token can never pass straight through the guarded StoreCard (aic_storeguard.lua) over a stored shard
S.bootAt = rt()
if AI_Influence.GuardStore then
    AI_Influence.GuardStore(INDEX_TOKEN, saveIndex, A.HarmsHydrateIndex)
    AI_Influence.GuardStore(FST_TOKEN, saveFst, hydrateFst)
    for _, tok in ipairs(TOKENS) do
        AI_Influence.GuardStore(tok, function() saveShard(tok) end, function() hydrateShard(tok) end)
    end
else
    A.HarmsHydrateIndex()
    hydrateFst()
    for _, tok in ipairs(TOKENS) do hydrateShard(tok) end
end
log("aic_harms.lua loaded (" .. #TOKENS .. " shards registered, " .. (function() local n = 0; for _ in pairs(KIND) do n = n + 1 end; return n end)() .. " kinds)")
