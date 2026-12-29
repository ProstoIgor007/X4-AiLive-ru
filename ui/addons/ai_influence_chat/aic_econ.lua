-- aic_econ.lua - #890 SPEC-890 COUNCIL ECONOMIC STATECRAFT (GH #28 / SPEC-588), slice A1: SANCTIONS BETWEEN AI REALMS.
--
-- The council DECIDES (its own JSON answer, from a closed list of moves); this file gives it facts, checks the move against
-- the list and carries it out through md/aic_econ.xml Econ_apply. A1 is the design's first slice while Ken has not ruled
-- D1-ECON ("may councils sanction the player?" - default NO): the player is never a party here (P1/P2 wait for the ruling).
--   warn_sanction    a council warns a rival on a DATED, concrete harm of the last 7 days - a ground: a sector they took, a
--                    shipyard or wharf they destroyed or captured, a spy of theirs caught, a warship they sold or gave to our
--                    war enemy. The ground is used up by the warning (for that warner). With comms range on, the warning travels by envoy
--                    (aic_envoy.lua) and stands only once it has arrived.
--   impose_sanction  at a LATER council, on a warning that stands and whose demand is NOT MET: tier 1 for the setting's hours.
--                    T1 "trade sanction": no AI warship trade between the two, either way (WarNeedWhoMayBeAsked), no new supply
--                    run between their stations (md Trade_tick), relations a little colder - never past -0.09 (enemies, not
--                    war: the denounce floor of md Strat_apply).
--   tighten_sanction T2 "full sanction", after 6 h: a supply pact under way between them ends, relations cool further.
--   lift_sanction    ends it (relations are not restored); the pair's quiet time starts.
--   comply_sanction  the sanctioned council gives in and the STORED demand is carried out: compensation moves reserve to
--                    reserve (TreasuryMove, under the account rule md re-checks), or it stops all warship trade with the realm
--                    the demand names.
--   defy_sanction    it refuses; the sanctioner is told.
-- Sanctions move no money. A sanction that runs out with its demand unmet stands again as a warning for a day; peace between
-- two realms lifts everything between them; the setting OFF lifts everything at once, in one report. T3 (the engine lever
-- set_trade_restrictions noplayer) is a player-only lever and is not built: it waits behind the design's P3b probe.
-- Its own file: aic_uix.lua is past the editor limit; aic_strategy.lua calls in through its legal-move, answer and apply hooks.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][ECON] " .. tostring(m)) end end

-- the knobs (SETTINGS, aic_tune.lua: ECONOMIC > STATECRAFT). The module reads them where it uses them.
A.ECON = {
    ON = true,          -- councils use economic pressure (OFF lifts every sanction and warning at once)
    HOURS = 24,         -- a sanction lasts this many game hours
    MAX_TIER = 2,       -- strongest sanction: 1 TRADE, 2 FULL (3 EMBARGO only once the P3b probe has passed - not built)
    SOUR = 1,           -- sanctions sour relations x0 / x1 / x2
    QUIET_H = 72,       -- after a lift, an expiry or a demand met, the same council may not warn that realm again for this long
    WARN_H = 24, CARRY_H = 48, TIGHTEN_H = 6, MAX_IN_FORCE = 3, MAX_LINES = 6,
    -- #898 SPEC-898 the grounds ledger (aic_harms.lua). The window is in game HOURS on the seconds clock: the old GROUND_DAYS = 7
    -- compared GameDay stamps, which are HOURS (floor(seconds / 3600)) - "the last 7 days" was 7 hours. R1 default: 168 h.
    GROUND_H = 168,     -- a harm is grounds for a sanction for (e_groundH)
    GROUND_MIN = 2,     -- smallest harm a sanction may answer: 1 MINOR, 2 MODERATE, 3 SERIOUS (e_groundMin)
    PEACE_H = 0,        -- war harms count this long after a peace (0 OFF, R5) (e_afterPeace)
    MAX_ON_TARGET = 3,  -- most warnings and sanctions in force against one realm, across all warners (R12) (e_maxOnTarget)
    FAMILY_H = 168,     -- one warning per kind of quarrel every (R15) (e_familyH)
    PIRACY = true,      -- raids give grounds (R2) (e_piracy)
    POLICE = 1,         -- police actions give grounds: 0 OFF, 1 SMUGGLERS CAUGHT, 2 BOTH WAYS (R3) (e_police)
    YARDS = 1,          -- warships built for an enemy: 0 OFF, 1 FACTS, 2 GROUNDS (R6; GROUNDS also needs Ken's #33 clearance) (e_yards)
    CONTEST = true,     -- a newly contested sector gives grounds (R4) (e_contest)
    FOOTHOLD = 1,       -- a growing foothold: 1 FACTS, 2 GROUNDS (R13) (e_foothold)
    HIT = 0.03, FLOOR = -0.09,
    COMP_MIN = 300000, COMP_MAX = 30000000, COMP_NOVAL = 3000000,
    HIST_MAX = 40, CARD_BUDGET = 6000, ANSWER_S = 600,   -- md answers within a frame; ANSWER_S without one = never answered
    REARM_P = 40,       -- design 10.4: a sanction that ran out unmet re-arms its warning and presses the sanctioner's council
    MSG_MAX = 500,      -- one announcement (the cause is whole: review #890 #3)
}
-- #898 GROUND_DAYS / SPY_DAYS: deprecated aliases equal to GROUND_H (GameDay stamps are hours, so the old comparisons are right in
-- hours) until every reader has moved; groundsgate check 30 fails any use outside this line and code marked "fallback (#898)"
setmetatable(A.ECON, { __index = function(t, k) if k == "GROUND_DAYS" or k == "SPY_DAYS" then return rawget(t, "GROUND_H") end end })
-- what each move presses on the other side (the house engagement path, aic_strategy council): the target must answer
local ENGAGE = { warn_sanction = 60, impose_sanction = 40, tighten_sanction = 30, lift_sanction = 0, comply_sanction = 40, defy_sanction = 30 }
local MOVES = {}
for k, v in pairs(ENGAGE) do
    MOVES[k] = true
    if type(A.STRAT_ENGAGE) == "table" then A.STRAT_ENGAGE[k] = v end
end
-- a warning to another realm travels by envoy with comms range on (aic_envoy.lua); every other move needs no messenger
if type(A.ENVOY) == "table" and type(A.ENVOY.KINDS) == "table" then A.ENVOY.KINDS.warn_sanction = true end
function A.EconIsMove(kind) return MOVES[tostring(kind or "")] == true end

local NEVER = { player = true, xenon = true, khaak = true }   -- D1-ECON: not the player in this slice; never Xenon or Kha'ak
local function fresh() return { warn = {}, sanc = {}, quiet = {}, used = {}, cut = {}, hist = {}, archived = 0 } end
A._econ = A._econ or fresh()

local function now() return (GetCurTime and GetCurTime()) or 0 end
local function today() return (A.GameDay and A.GameDay()) or 0 end
local function rel() return A.REL or { ALLY = 0.5, FRIEND = 0.01, ENEMY = -0.01, WAR = -0.1, KILL = -0.32 } end
local function sanctionPairExcluded(fac, target, pic)
    local other = A._strat and A._strat[target] or {}
    return (pic.relExcluded or {})[target] or (other.relExcluded or {})[fac]
        or (pic.relLocked or {})[target] or (other.relLocked or {})[fac]
end
local function fname(id)
    if id == "player" then return "the player" end
    return (A.FactionName and A.FactionName(id)) or tostring(id)
end
local function pk(by, on) return tostring(by) .. ">" .. tostring(on) end
-- a ground is used up PER WARNER (review #890 #1): one warship sold to the Split harms every realm at war with the Split, and
-- each may warn on it once; the key names the realm whose warning used it
local function uk(by, k) return tostring(by) .. "|" .. tostring(k) end
-- pure: whole items joined by "; " up to max characters - a cause is never cut mid-sentence; an item longer than max on its
-- own is cut at a word and marked
local function capJoin(items, max)
    local out = ""
    for _, s in ipairs(items or {}) do
        s = tostring(s)
        local nxt = (out == "") and s or (out .. "; " .. s)
        if #nxt <= max then out = nxt
        elseif out == "" then out = (s:sub(1, max - 3):match("^(.*%S)%s") or s:sub(1, max - 3)) .. "..."; break
        else break end
    end
    return out
end
A.EconCapJoin = capJoin
-- a record's CAUSE is stored as its newest ground's code ("W~on~by~day~s~buyer": a warship sold/given to by's war enemy;
-- "T~on~by~day~sector": a sector taken; "S~on~by~day~c|d~station": a station captured/destroyed; "C~on~by~day": a spy
-- caught) plus how many more grounds it rests on, and is put into words when the news is made - in the third person, dated
-- by game day, whole, with the realms' names as they are then (review #890 #3: the council's own "we" words, cut at 80
-- characters, were frozen into the news; and whole words for every record did not fit the card budget)
local function causeText(code)
    code = tostring(code or "")
    if code:match("^H~") then   -- #898 a harm from the grounds ledger: worded by aic_harms.lua, dated by its day number
        local t = A.HarmsCause and A.HarmsCause(code)
        if t then return t end
        local g = {}
        for x in (code .. "~"):gmatch("([^~]*)~") do g[#g + 1] = x end
        return fname(g[3]) .. " harmed " .. fname(g[4]) .. " on day " .. tostring(g[5] or "?")
    end
    if not code:match("^[WTSC]~") then return code end   -- plain words (a record written before codes, or by a test)
    local f = {}
    for x in (code .. "~"):gmatch("([^~]*)~") do f[#f + 1] = x end
    -- #898 F2: the stamp is a GameDay HOUR (floor(seconds / 3600)); frozen text names the DAY - an absolute date, never an age
    local k, on, by, d = f[1], f[2], f[3], (tonumber(f[4]) and tostring(math.floor(tonumber(f[4]) / 24)) or tostring(f[4] or "?"))
    if k == "W" then return fname(on) .. ((f[5] == "g") and " gave" or " sold") .. " a warship to " .. fname(f[6]) .. ", " .. fname(by) .. "'s war enemy, on day " .. d
    elseif k == "T" then return fname(on) .. " took " .. tostring(f[5] or "a sector") .. " from " .. fname(by) .. " on day " .. d
    elseif k == "S" then return fname(on) .. ((f[5] == "c") and " captured " or " destroyed ") .. fname(by) .. "'s " .. tostring(f[6] or "station") .. " on day " .. d
    end
    return "a spy of " .. fname(on) .. " was caught inside " .. fname(by) .. "'s realm on day " .. d
end
local function causeOf(rec, default)
    local w = type(rec) == "table" and rec.why or nil
    if w == nil or w == "" then return default or "harm done to it" end
    local n = tonumber(rec.whyN) or 0
    return causeText(w) .. ((n > 0) and (", and " .. n .. " more harm" .. ((n > 1) and "s" or "")) or "")
end
A.EconCauseOf = causeOf
local function hash(s)
    local h = 5381
    s = tostring(s or "")
    for i = 1, #s do h = (h * 33 + s:byte(i)) % 4294967296 end
    return string.format("g%08x", h)
end
-- text that rides the k=v| wire back from MD: no separators, ASCII only, one line
local function clean(s)
    local t = tostring(s or ""):gsub("[|=]", " "):gsub("[^\32-\126]", ""):gsub("%s+", " ")
    return t
end
local function hrs(sec) return math.max(1, math.ceil((tonumber(sec) or 0) / 3600)) end
local function warnOf(by, on) local w = A._econ.warn[tostring(by)]; return w and w[tostring(on)] or nil end
local function sancOf(by, on) return A._econ.sanc[pk(by, on)] end
local function recOf(by, on) return sancOf(by, on) or warnOf(by, on) end
local function dropWarn(by, on)
    local l = A._econ.warn[tostring(by)]
    if l then l[tostring(on)] = nil; if next(l) == nil then A._econ.warn[tostring(by)] = nil end end
end

-- ---------------------------------------------------------------- the save (GuardStore: never written before it is read)
local TOKEN = "aic_econ"
A.ECON_V = 1
local function save()
    if not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    c.v = A.ECON_V
    local Z = A._econ
    c.warn, c.sanc, c.quiet, c.used, c.cut, c.hist, c.archived = Z.warn, Z.sanc, Z.quiet, Z.used, Z.cut, Z.hist, Z.archived
    A.StoreCard(TOKEN, c)
end
A.EconSave = save

-- one line in the record ("time|what|by>on|words", compact: the card budget); past HIST_MAX the oldest goes to the debuglog
-- (ECON ARCHIVE) and is counted - never dropped silently
local function hist(k, by, on, x)
    local Z = A._econ
    Z.hist[#Z.hist + 1] = math.floor(now()) .. "|" .. tostring(k) .. "|" .. tostring(by) .. ">" .. tostring(on) .. "|" .. clean(x):sub(1, 28)
    while #Z.hist > A.ECON.HIST_MAX do
        local o = table.remove(Z.hist, 1)
        Z.archived = (tonumber(Z.archived) or 0) + 1
        log("ECON ARCHIVE #" .. Z.archived .. " " .. tostring(o))
    end
end

-- ---------------------------------------------------------------- pure: grounds, ranges, demands
-- the DATED harms `on` did to `fac` in the last GROUND_DAYS (a spy: SPY_DAYS) - the only grounds a warning may stand on.
-- Each has a stable key (used up by the warning it supports), the realm it names (warships sold or given to OUR war enemy),
-- the harm's value when the record states one, and its day. Lore rivalries, enmity, opportunity, an ally's war, footholds and
-- standing claims are reasons for war (aic_strategy grievances), never grounds for a sanction.
-- #898 F2: an age from a GameDay stamp is in HOURS
local function agoH(h)
    h = math.floor(tonumber(h) or 0)
    if A.HarmsAgo then return A.HarmsAgo(h * 3600) end
    return (h <= 0) and "within the hour" or ((h == 1) and "1 hour ago" or (h .. " hours ago"))
end
function A.EconGrounds(fac, on, evts, day, strat, used)
    -- #898 the grounds ledger (aic_harms.lua) is the ONE source once it runs: it keeps harms by age, attributed, deduped. Loaded
    -- but not read yet: no grounds (a false "none" never reaches a council - legalImpl offers no new warning meanwhile).
    if A.HarmsGrounds then
        if not (A.HarmsReady and A.HarmsReady()) then return {} end
        return A.HarmsGrounds(fac, on, "warn_sanction")
    end
    -- fallback (#898): aic_harms.lua is not running yet (a new Lua file needs a full restart) - the old reader, in hours
    local out = {}
    local E, R = A.ECON, rel()
    local pic = type(strat) == "table" and strat[fac] or nil
    if type(pic) ~= "table" then return out end
    used = used or {}
    local seen = {}
    for i = #(evts or {}), 1, -1 do
        local e = evts[i]
        if type(e) == "table" then
            local age = (tonumber(day) or 0) - (tonumber(e.d) or -999)
            local af, bf, to = tostring(e.af or ""), tostring(e.bf or ""), tostring(e.to or "")
            local g
            -- text: the council's own voice, for its prompt; code: the same harm as a cause code (causeText puts it in the
            -- third person, dated - review #890 #3: "with whom we are at war 1 day(s) ago" was frozen into later news)
            local d0 = tostring(tonumber(e.d) or 0)
            local function nm(s) return tostring(s):gsub("~", "-") end
            if e.k == "combat" and bf == fac and af == on and age >= 0 and age <= E.GROUND_DAYS then   -- fallback (#898)
                if to:find(" has changed hands", 1, true) then
                    local sec = to:match("^(.-) has changed hands") or "a sector"
                    g = { kind = "sector", text = fname(on) .. " took " .. sec .. " from us", code = "T~" .. on .. "~" .. fac .. "~" .. d0 .. "~" .. nm(sec) }
                elseif to:find(" was destroyed by ", 1, true) or to:find(" was captured by ", 1, true) then
                    local cap = to:find(" was captured by ", 1, true)
                    local sta = to:match("^(.-) was ") or "station"
                    g = { kind = "station", text = fname(on) .. (cap and " captured" or " destroyed") .. " our " .. sta,
                          code = "S~" .. on .. "~" .. fac .. "~" .. d0 .. "~" .. (cap and "c" or "d") .. "~" .. nm(sta) }
                end
            elseif e.k == "security" and af == fac and bf == on and age >= 0 and age <= E.SPY_DAYS then   -- fallback (#898)
                g = { kind = "scandal", text = "a spy of " .. fname(on) .. " was caught inside our realm", code = "C~" .. on .. "~" .. fac .. "~" .. d0 }
            elseif e.k == "combat" and af == on and bf ~= "" and bf ~= fac and bf ~= on and age >= 0 and age <= E.GROUND_DAYS   -- fallback (#898)
                and (to:find(" handed the warship ", 1, true) or to:find(" sold the warship ", 1, true))
                and tonumber((pic.rels or {})[bf]) and pic.rels[bf] <= R.WAR then
                local sold = to:find(" sold the warship ", 1, true)
                local rawVal = sold and (to:match(" for a reported ([%d,]+) Cr") or to:match(" for ([%d,]+) Cr")) or nil
                local saleVal = (rawVal and tonumber((rawVal:gsub(",", "")))) or (sold and tonumber(e.val) or nil)
                g = { kind = "supply", names = bf, val = saleVal,
                      text = fname(on) .. (sold and " sold" or " gave") .. " a warship to " .. fname(bf) .. ", with whom we are at war",
                      code = "W~" .. on .. "~" .. fac .. "~" .. d0 .. "~" .. (sold and "s" or "g") .. "~" .. bf }
            end
            if g then
                g.key = hash(tostring(e.k) .. "|" .. af .. "|" .. bf .. "|" .. tostring(e.d) .. "|" .. to)
                g.d, g.age = tonumber(e.d) or 0, age
                g.text = g.text .. " (" .. agoH(age) .. ")"   -- #898 F2: GameDay stamps are hours
                g.cause = causeText(g.code)
                if not used[uk(fac, g.key)] and not seen[g.key] then seen[g.key] = true; out[#out + 1] = g end
            end
        end
    end
    return out
end

-- pure: the compensation a council may name. H known: max(300k, H/2) .. min(30M, max(3M, 2H)); unknown: 300k .. 3M.
-- Between AI realms also capped at what the target's treasury holds. nil = no sum it could pay.
function A.EconCompRange(H, reserve)
    local E = A.ECON
    local lo, hi
    H = tonumber(H)
    if H and H > 0 then lo, hi = math.max(E.COMP_MIN, math.floor(H / 2)), math.min(E.COMP_MAX, math.max(E.COMP_NOVAL, 2 * H))
    else lo, hi = E.COMP_MIN, E.COMP_NOVAL end
    if reserve ~= nil then hi = math.min(hi, math.floor(tonumber(reserve) or 0)) end
    if hi < lo then return nil end
    return lo, math.floor(hi)
end

-- pure: a sum as the floor model writes it -> credits, or nil: 1500000, "1,500,000", "1 500 000", "1.5M", "1.5 million", "300k"
function A.EconAmount(v)
    if type(v) == "number" then return (v > 0) and math.floor(v) or nil end
    local s = tostring(v or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    s = s:gsub("%s*cr$", ""):gsub("%s*credits?$", "")
    local num, suf = s:match("^(%d[%d,%. ]*)%s*(%a*)$")
    if not num then return nil end
    num = num:gsub("[, ]", "")
    if select(2, num:gsub("%.", "")) > 1 then return nil end   -- "1.500.000" is not a number we can read for certain
    local n = tonumber(num)
    if not n then return nil end
    local mult = ({ [""] = 1, k = 1000, thousand = 1000, m = 1000000, mn = 1000000, million = 1000000, b = 1000000000, bn = 1000000000, billion = 1000000000 })[suf]
    if not mult then return nil end
    n = math.floor(n * mult + 0.5)
    return (n > 0) and n or nil
end
-- pure: the "amount" field of a council's reply (quoted or not), or nil
function A.EconAmountIn(reply)
    local t = tostring(reply or "")
    local q = t:match('"amount"%s*:%s*"([^"]*)"')
    if not q then
        q = t:match('"amount"%s*:%s*(%d[%d,%. ]*%a*)')
        if q then q = q:gsub("[,%s]+$", "") end
    end
    return q and A.EconAmount(q) or nil
end

local function demandText(dm)
    dm = tostring(dm or "")
    local x = dm:match("^stop_trading_with:(.+)$")
    if x then return "stop all warship trade with " .. fname(x) end
    if dm == "pay_compensation" then return "pay compensation" end
    return dm
end
A.EconDemandText = demandText

-- pure: is the stored demand met? -> met, the evidence in words. A payment: paid in full. A demand to stop trading: the
-- council gave in, and no warship deal with that realm since (a deal after giving in breaks it: EconOnSupply).
function A.EconMet(rec)
    if type(rec) ~= "table" then return false, "" end
    if rec.demand == "pay_compensation" then
        local paid, owed = tonumber(rec.paid) or 0, tonumber(rec.amount) or 0
        if owed > 0 and paid >= owed then return true, "they paid " .. math.floor(paid) .. " Cr" end
        return false, (paid > 0) and ("they paid " .. math.floor(paid) .. " of " .. math.floor(owed) .. " Cr") or ("nothing paid of " .. math.floor(owed) .. " Cr")
    end
    if rec.metT then return true, "they gave in and have kept to it" end
    local n = tonumber(rec.sales) or 0
    if n > 0 then return false, n .. " more warship deal(s) with them since the warning" end
    return false, rec.defied and "they defied it" or "no answer from them yet"
end

-- pure: the relation after a sanction's hit - never past FLOOR, and a relation already at or below it is left alone (the
-- denounce rule of md Strat_apply; md Econ_apply runs the same formula)
function A.EconNudge(old, hit)
    old, hit = tonumber(old) or 0, tonumber(hit) or 0
    local F = A.ECON.FLOOR
    if hit <= 0 or old <= F then return old end
    return math.max(old - hit, F)
end
-- the hit of one tier at the player's setting (NONE / A LITTLE / MORE)
function A.EconHit() return A.ECON.HIT * (tonumber(A.ECON.SOUR) or 1) end

-- ---------------------------------------------------------------- lanes: what a sanction stops (AI <-> AI)
-- -> nil, or the in-world reason this lane is closed between a and b (either direction). "warship": AI warship trade, which a
-- demand to stop trading that was given in to also closes.
function A.EconBlocks(a, b, lane)
    a, b = tostring(a or ""), tostring(b or "")
    if a == "" or b == "" or a == b then return nil end
    local Z, t = A._econ, now()
    for _, p in ipairs({ { a, b }, { b, a } }) do
        local r = Z.sanc[pk(p[1], p[2])]
        if type(r) == "table" and (tonumber(r.untilT) or 0) > t then
            return fname(p[1]) .. " has " .. fname(p[2]) .. " under sanction - " .. hrs(r.untilT - t) .. " h left"
        end
    end
    if lane == "warship" then
        for _, p in ipairs({ { a, b }, { b, a } }) do
            local c = tonumber(Z.cut[pk(p[1], p[2])])
            if c and c > t then return fname(p[1]) .. " has stopped all warship trade with " .. fname(p[2]) .. " - " .. hrs(c - t) .. " h left" end
        end
    end
    return nil
end
-- a sanction (not a warning) stands between the two, either way
local function sanctioned(a, b)
    local Z = A._econ
    return Z.sanc[pk(a, b)] ~= nil or Z.sanc[pk(b, a)] ~= nil
end
local function vassalLink(a, b)
    local v = A._vassals or {}
    return (type(v[a]) == "table" and v[a].s == b) or (type(v[b]) == "table" and v[b].s == a)
end
local function inForceBy(fac)
    local n = 0
    for _, r in pairs(A._econ.sanc) do if r.by == fac then n = n + 1 end end
    for _ in pairs(A._econ.warn[fac] or {}) do n = n + 1 end
    return n
end
-- #898 R12: warnings and sanctions in force against one realm, by every warner
local function onTarget(g)
    local n = 0
    for _, r in pairs(A._econ.sanc) do if r.on == g then n = n + 1 end end
    for _, l in pairs(A._econ.warn) do if l[g] then n = n + 1 end end
    return n
end
A.EconOnTarget = onTarget
-- #898 the pair as this record sees it now (aic_harms.lua says why a harm backs no move: quiet time, caps, a standing record)
function A.EconPairState(fac, g)
    local q = tonumber(A._econ.quiet[pk(fac, g)])
    local t = now()
    return { quietH = (q and q > t) and ((q - t) / 3600) or nil, rec = recOf(fac, g) ~= nil, inForce = inForceBy(fac), onTarget = onTarget(g),
             vassal = vassalLink(fac, g) }
end

-- ---------------------------------------------------------------- announcements (who, what, cause - in-world words)
-- CLAUDE AGENT-WAYS 411 (NEWS, live 410 "Segaris Pioneers's sanctions"): a name ending in s takes an apostrophe alone
local function poss(n) n = tostring(n or ""); return (n:sub(-1) == "s") and (n .. "'") or (n .. "'s") end
-- pure: the one text each apply path produces
function A.EconText(kind, fac, target, rec, extra)
    extra = extra or {}
    local a, b = fname(fac), fname(target)
    local why = causeOf(rec, "harm done to it")
    local dm = demandText(rec and rec.demand)
    if kind == "warn_sanction" then
        return a .. " warns " .. b .. ": " .. dm .. " or face sanctions. Cause: " .. why .. "."
    elseif kind == "impose_sanction" then
        return a .. " imposes sanctions on " .. b .. " for " .. tostring(extra.hours or A.ECON.HOURS) .. " h: no warship trade and no supply runs between them."
            .. " Cause: " .. why .. ". Demand: " .. dm .. "."
    elseif kind == "tighten_sanction" then
        return a .. " tightens its sanctions on " .. b .. " to a full sanction: any supply pact between them ends. Cause: " .. why .. ". Demand: " .. dm .. "."
    elseif kind == "lift_sanction" then
        return a .. (extra.warning and " withdraws its warning to " or " lifts its sanctions on ") .. b .. ". Cause: " .. tostring(extra.cause or "the decision of its council") .. "."
    elseif kind == "expire_sanction" then
        return poss(a) .. " sanctions on " .. b .. " have run out. Cause: their time is up"
            .. (extra.rearmed and ("; the demand to " .. dm .. " is unmet, so the warning stands again for " .. A.ECON.WARN_H .. " h") or "") .. "."
    elseif kind == "comply_sanction" then
        local how = (rec and rec.demand == "pay_compensation") and ("it pays " .. math.floor(tonumber(extra.pay) or 0) .. " Cr in compensation")
            or ("it stops all warship trade with " .. fname(tostring(rec and rec.demand or ""):match("^stop_trading_with:(.+)$") or "?"))
        return a .. " bows to " .. poss(b) .. " demand: " .. how .. ". Cause: " .. poss(b) .. " " .. ((extra.sanc and "sanctions") or "warning") .. " (" .. why .. ")."
    elseif kind == "defy_sanction" then
        return a .. " defies " .. poss(b) .. " demand to " .. dm .. ". Cause: " .. poss(b) .. " " .. ((extra.sanc and "sanctions") or "warning") .. " (" .. why .. ")."
    end
    return a .. " - " .. tostring(kind) .. " - " .. b .. ". Cause: " .. why .. "."
end
-- the popup goes to the player only when he is friendly with one side; everything else reaches him as galaxy news. An AI-AI
-- WARNING never pops (design section 9: "Logbook 'Sanctions Warning'; world event") - only what changes the lanes and the
-- answers to it do (review #890 5f: popup volume)
local NOPOP = { warn_sanction = true }
local function pop(a, b)
    local F = rel().FRIEND
    for _, f in ipairs({ a, b }) do
        local p = A._strat and A._strat[f]
        if type(p) == "table" and tonumber(p.relp) and tonumber(p.relp) >= F then return 1 end
    end
    return 0
end
A.EconPop = pop

-- live: MD carries the move out (md/aic_econ.xml Econ_apply) and answers AIChat.econ_applied (and strat_applied for the
-- councils' book when the move was a council's)
local function send(kind, fac, target, rec, extra)
    extra = extra or {}
    local p = { fac = tostring(fac), target = tostring(target), kind = kind, msg = clean(extra.msg or A.EconText(kind, fac, target, rec, extra)):sub(1, A.ECON.MSG_MAX),
                pop = (not NOPOP[kind]) and pop(fac, target) or 0, council = extra.council and 1 or nil, statement = (extra.statement and extra.statement ~= "") and clean(extra.statement):sub(1, 200) or nil,
                hit = extra.hit, hours = extra.hours, pay = extra.pay, cut = extra.cut }
    pcall(function() AddUITriggeredEvent("ai_influence", "econ_apply", p) end)
    log("ECON SEND " .. kind .. " " .. tostring(fac) .. " -> " .. tostring(target) .. ": " .. p.msg:sub(1, 200))
    return p
end

-- live: MD's copy of the sanctioned pairs (md Trade_tick reads it), rebuilt from this record - three pairs per event
function A.EconSync()
    if not AddUITriggeredEvent then return 0 end
    local t, list = now(), {}
    for _, r in pairs(A._econ.sanc) do
        local h = ((tonumber(r.untilT) or 0) - t) / 3600
        if h > 0 then list[#list + 1] = { r.by, r.on, math.floor(h * 100 + 0.5) / 100 } end
    end
    table.sort(list, function(x, y) return (x[1] .. ">" .. x[2]) < (y[1] .. ">" .. y[2]) end)
    local i, first = 1, true
    repeat
        local p = { reset = first and 1 or 0, n = 0 }
        for j = 1, 3 do
            local x = list[i]
            if not x then break end
            p.n, p["a" .. j], p["b" .. j], p["h" .. j] = j, x[1], x[2], x[3]
            i = i + 1
        end
        pcall(function() AddUITriggeredEvent("ai_influence", "econ_sync", p) end)
        first = false
    until i > #list
    return #list
end

local function quiet(by, on, t)
    A._econ.quiet[pk(by, on)] = (t or now()) + (tonumber(A.ECON.QUIET_H) or 72) * 3600
end
local function freeGrounds(w, by)
    for _, k in ipairs((w and w.grounds) or {}) do A._econ.used[uk(by, k)] = nil end
    if A.HarmsUnuse and w and w.grounds then pcall(A.HarmsUnuse, w.grounds, by) end   -- #898
end
-- #898 the warner's chain on its harms: "m" met or lifted (a family lock starts), "d" defied (released to an ultimatum), "l"
-- lapsed unanswered (used up, no family lock: nothing was settled - fix pass, laws review #6, a ruling for Ken)
local function chain(rec, warner, state)
    if A.HarmsChainState and type(rec) == "table" and rec.grounds then pcall(A.HarmsChainState, rec.grounds, warner, state) end
end
-- an envoy whose warning was refused, or lapsed undelivered, carries nothing: his record goes, so his arrival presses nobody
-- and his departure mints no secret (aic_envoy.lua finds no record and does nothing) - review #890 #1
local function dropEnvoy(st, fac, kind, target)
    local n = 0
    for id, e in pairs((type(st) == "table" and type(st.envoys) == "table" and st.envoys) or {}) do
        if type(e) == "table" and e.fac == fac and tostring(e.target) == tostring(target) and e.kind == kind
           and (e.terms == nil or (type(e.terms) == "table" and e.terms.econ)) then
            st.envoys[id] = nil
            n = n + 1
            log("ECON ENVOY " .. tostring(id) .. " recalled - the " .. tostring(kind) .. " he carried does not stand")
        end
    end
    if n > 0 and A._stratSave then pcall(A._stratSave) end
    return n
end
-- the warning's own council is told it was never given (a lost envoy, or one that never arrived in CARRY_H)
local function tellLost(s, by, on)
    if type(s) ~= "table" then return end
    -- CODEX COUNCIL REASONS: do not evict another unread cause to add this receipt.
    local kept = A.StratWhyAdd and A.StratWhyAdd(s, by,
        "our envoy carrying the warning to " .. fname(on) .. " never arrived - they never heard it")
    if not kept then log("ECON council reason held - reason owner unavailable or full") end
    return kept
    -- END CODEX COUNCIL REASONS
end
local function notify(msg)
    pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification", message = clean(msg) }) end)
end

-- ---------------------------------------------------------------- reconciliation (each census, each council, each load)
function A.EconOff(why)
    local Z = A._econ
    local n = 0
    for _ in pairs(Z.sanc) do n = n + 1 end
    for _, l in pairs(Z.warn) do for _ in pairs(l) do n = n + 1 end end
    local nc = 0
    for _ in pairs(Z.cut) do nc = nc + 1 end
    if n == 0 and nc == 0 then return 0 end
    -- #898 fix pass (laws review #6): the setting voids every warning and sanction - their harms are free again, and no quarrel
    -- is locked by it (marking them met locked every family for a week on a toggle-off playtest)
    for _, r in pairs(Z.sanc) do freeGrounds(r, r.by) end
    for by, l in pairs(Z.warn) do for _, w in pairs(l) do freeGrounds(w, by) end end
    Z.sanc, Z.warn, Z.cut = {}, {}, {}
    hist("off", "", "", n .. " lifted (" .. tostring(why or "setting") .. ")")
    A.EconSync()
    notify("[Diplomacy] The realms' councils no longer use economic pressure: " .. n .. " sanction(s) and warning(s) between them lifted at once"
        .. ((nc > 0) and (", and " .. nc .. " promise(s) to stop warship trade released") or "") .. ".")
    log("ECON OFF - " .. n .. " sanction(s)/warning(s) lifted, " .. nc .. " trade stop(s) released (" .. tostring(why or "setting") .. ")")
    save()
    return n
end

-- peace between two realms lifts every warning and sanction between them, both ways
function A.EconLiftBetween(a, b, cause)
    local Z, n = A._econ, 0
    for _, p in ipairs({ { a, b }, { b, a } }) do
        local by, on = p[1], p[2]
        local r = Z.sanc[pk(by, on)]
        if r then Z.sanc[pk(by, on)] = nil; n = n + 1; chain(r, by, "m"); send("lift_sanction", by, on, r, { cause = cause }) end
        local w = warnOf(by, on)
        if w then dropWarn(by, on); n = n + 1; chain(w, by, "m"); if w.tDeliv then send("lift_sanction", by, on, w, { cause = cause, warning = true }) end end
        if Z.cut[pk(by, on)] then Z.cut[pk(by, on)] = nil end
    end
    if n > 0 then hist("peace", a, b, n .. " lifted: " .. tostring(cause)); log("ECON " .. n .. " lifted between " .. tostring(a) .. " and " .. tostring(b) .. " - " .. tostring(cause)); save() end
    return n
end

function A.EconReconcile(t)
    t = t or now()
    local Z, E = A._econ, A.ECON
    if A.ECON.ON == false then return A.EconOff("setting") end
    local changed = false
    -- md/aic_econ.xml answers within a frame; one that never answered (a new MD file needs a save-reload) is said, and undone:
    -- an unconfirmed sanction goes back to the warning it came from, an unconfirmed payment is not counted
    for id, r in pairs(Z.sanc) do
        if r.pend and t - (tonumber(r.t0) or t) > E.ANSWER_S then
            Z.sanc[id] = nil
            changed = true
            if type(r.w0) == "table" then Z.warn[r.by] = Z.warn[r.by] or {}; Z.warn[r.by][r.on] = r.w0 end
            log("ECON IMPOSE " .. tostring(r.by) .. " -> " .. tostring(r.on) .. " never confirmed by md/aic_econ.xml in " .. E.ANSWER_S
                .. " s (is the new MD file loaded? save and reload) - rolled back to the warning")
        end
    end
    local function stale(rec, by, on)
        if type(rec) == "table" and rec.paying and t - (tonumber(rec.payT) or t) > E.ANSWER_S then
            log("ECON PAYMENT " .. tostring(on) .. " -> " .. tostring(by) .. " of " .. tostring(rec.paying) .. " Cr never confirmed by md/aic_econ.xml - not counted")
            rec.paying, rec.payT = nil, nil
            changed = true
        end
    end
    for by, l in pairs(Z.warn) do for on, w in pairs(l) do stale(w, by, on) end end
    for _, r in pairs(Z.sanc) do stale(r, r.by, r.on) end
    for id, r in pairs(Z.sanc) do
        if (tonumber(r.untilT) or 0) <= t then
            Z.sanc[id] = nil
            changed = true
            local met = A.EconMet(r)
            quiet(r.by, r.on, t)
            if met then chain(r, r.by, "m") end   -- #898
            if not met then
                -- a demand still unmet: the stored warning stands again, for a day (and a later council may impose again)
                Z.warn[r.by] = Z.warn[r.by] or {}
                Z.warn[r.by][r.on] = { t = t, tDeliv = t, demand = r.demand, amount = r.amount, paid = r.paid, why = r.why, whyN = r.whyN, rearmed = true,
                                       defied = r.defied, sales = r.sales, grounds = r.grounds }
            end
            hist("expire", r.by, r.on, met and "demand met" or "demand unmet: warning re-armed")
            send("expire_sanction", r.by, r.on, r, { rearmed = not met })
            -- design 10.4: the warning stands again and the sanctioner's council is pressed to weigh it (review #890 5d)
            if not met and A.StratEngage then
                pcall(A.StratEngage, r.by, tonumber(E.REARM_P) or 40, "our sanction on " .. fname(r.on) .. " ran out with our demand unmet ("
                    .. demandText(r.demand) .. ") - our warning stands again for " .. E.WARN_H .. " h")
            end
        end
    end
    for by, l in pairs(Z.warn) do
        for on, w in pairs(l) do
            if w.carried and t - (tonumber(w.t) or t) > E.CARRY_H * 3600 then
                l[on] = nil; changed = true
                -- never delivered = never given: its grounds are free again and its envoy carries nothing (review #890 #1)
                freeGrounds(w, by)
                dropEnvoy(A._stratSt, by, "warn_sanction", on)
                tellLost(A._stratSt, by, on)
                hist("lapse", by, on, "never delivered")
                log("ECON WARN " .. by .. " -> " .. on .. " lapsed - never delivered in " .. E.CARRY_H .. " h; its grounds are free again")
            elseif w.tDeliv and t - w.tDeliv > E.WARN_H * 3600 then
                l[on] = nil; changed = true
                chain(w, by, "l")   -- #898 a warning let lapse: its harm is used (never re-armed), no quarrel is settled by it
                hist("lapse", by, on, "warning lapsed")
                log("ECON WARN " .. by .. " -> " .. on .. " lapsed after " .. E.WARN_H .. " h (" .. demandText(w.demand) .. ")")
            end
        end
        if next(l) == nil then Z.warn[by] = nil end
    end
    for k, v in pairs(Z.cut) do if (tonumber(v) or 0) <= t then Z.cut[k] = nil; changed = true end end
    for k, v in pairs(Z.quiet) do if (tonumber(v) or 0) <= t then Z.quiet[k] = nil end end
    local keep = ((tonumber(E.GROUND_H) or 168) + 24) * 3600   -- #898 hours (the ledger's own marks are the truth; Z.used is for old saves)
    for k, v in pairs(Z.used) do if t - (tonumber(v) or 0) > keep then Z.used[k] = nil end end
    if changed then A.EconSync(); save() end
    return 0
end

-- ---------------------------------------------------------------- the council: legal moves, facts, answer, apply
local function answerLines(add, fac)
    local Z, E = A._econ, A.ECON
    local function one(by, r, isSanc)
        if A.EconMet(r) then return end
        local dm = r.demand
        local stands = isSanc and ("their sanction stands, " .. hrs((tonumber(r.untilT) or 0) - now()) .. " h left") or "their warning stands"
        local tail = " CAUSE: " .. causeOf(r, "harm done to them") .. "."
        if dm == "pay_compensation" then
            local owed = math.floor((tonumber(r.amount) or 0) - (tonumber(r.paid) or 0))
            local ent = (A.TREASURY_ENABLED ~= false) and A.TreasuryEntry and A.TreasuryEntry(fac) or nil
            local held = ent and math.floor(tonumber(ent.r) or 0) or nil
            if owed > 0 and held and held >= owed and not r.paying then   -- a payment on its way is not offered twice
                add({ kind = "comply_sanction", target = by, owed = true, pay = owed,
                      text = "give in to " .. fname(by) .. "'s demand: pay them " .. owed .. " Cr in compensation from your treasury (you hold " .. held .. " Cr)." .. tail })
            end
        else
            local x = tostring(dm or ""):match("^stop_trading_with:(.+)$")
            if x then
                add({ kind = "comply_sanction", target = by, owed = true, cut = x,
                      text = "give in to " .. fname(by) .. "'s demand: stop all warship trade with " .. fname(x) .. " for "
                          .. (isSanc and hrs((tonumber(r.untilT) or 0) - now()) or tonumber(E.HOURS)) .. " h - nothing sold, given or bought between you." .. tail })
            end
        end
        if not r.defied then
            add({ kind = "defy_sanction", target = by, owed = true,
                  text = "defy " .. fname(by) .. "'s demand to " .. demandText(dm) .. " (they are told; " .. stands .. ")." .. tail })
        end
    end
    for by, l in pairs(Z.warn) do
        local w = l[fac]
        if type(w) == "table" and w.tDeliv and not w.carried then one(by, w, false) end
    end
    for _, r in pairs(Z.sanc) do if r.on == fac and not r.pend then one(r.by, r, true) end end
end

local function legalImpl(out, fac, pic, st, t)
    local Z, E, R = A._econ, A.ECON, rel()
    -- consistency: no alliance toward a realm under sanction, either way (the sanction must be lifted first)
    for i = #out, 1, -1 do
        local x = out[i]
        if (x.kind == "offer_alliance" or x.kind == "accept_alliance") and sanctioned(fac, x.target) then table.remove(out, i) end
    end
    if A.ECON.ON == false then return end
    -- the stored record is read before any move is offered: a council that sat first would re-offer a used ground, and the
    -- load merge would then keep two records for one direction (review #890 5c)
    if not A._econLoaded then log("ECON LEGAL " .. tostring(fac) .. ": the record is not read yet - no trade-and-sanctions move this sitting") return end
    A.EconReconcile(t)
    local keepAll, rest = {}, {}
    local function add(x) if x.owed or x.kind == "lift_sanction" then keepAll[#keepAll + 1] = x else rest[#rest + 1] = x end end
    answerLines(add, fac)
    local rels = pic.rels or {}
    -- our own warnings and sanctions: lift always; impose / tighten when the facts allow
    for on, w in pairs(Z.warn[fac] or {}) do
        if not w.carried then
            local met, ev = A.EconMet(w)
            local r = tonumber(rels[on])
            add({ kind = "lift_sanction", target = on, text = "withdraw your warning to " .. fname(on) .. " (relations are not restored). YOUR DEMAND: "
                .. demandText(w.demand) .. " - " .. (met and "MET" or "NOT MET") .. " (" .. ev .. ")." })
            if w.tDeliv and (tonumber(w.t) or t) < t and t - w.tDeliv <= E.WARN_H * 3600
                and not met and r and r > R.WAR and r < R.ALLY and not sanctionPairExcluded(fac, on, pic) then
                local h = tonumber(A.ECON.HOURS) or 24
                add({ kind = "impose_sanction", target = on, fresh = 1e9,
                      text = "impose a trade sanction on " .. fname(on) .. " for " .. h .. " h: your people's warship trade and supply runs with theirs stop"
                          .. ((A.EconHit() > 0) and "; relations cool a little (never into war)" or "") .. ". It moves no money. YOUR DEMAND: "
                          .. demandText(w.demand) .. " - NOT MET (" .. ev .. "). CAUSE: " .. causeOf(w) .. "." })
            end
        end
    end
    local maxTier = tonumber(A.ECON.MAX_TIER) or 2
    for _, s in pairs(Z.sanc) do
        if s.by == fac and not s.pend then
            local met, ev = A.EconMet(s)
            add({ kind = "lift_sanction", target = s.on, text = "lift your sanction on " .. fname(s.on) .. " (" .. hrs((tonumber(s.untilT) or 0) - t)
                .. " h left; relations are not restored). YOUR DEMAND: " .. demandText(s.demand) .. " - " .. (met and "MET" or "NOT MET") .. " (" .. ev .. ")." })
            if maxTier >= 2 and (tonumber(s.tier) or 1) < 2 and t - (tonumber(s.t0) or t) >= E.TIGHTEN_H * 3600
                and not met and not sanctionPairExcluded(fac, s.on, pic) then
                add({ kind = "tighten_sanction", target = s.on, fresh = 1e9,
                      text = "tighten your sanction on " .. fname(s.on) .. " to a full sanction: any supply pact under way between your realms ends"
                          .. ((A.EconHit() > 0) and ", and relations cool further (never into war)" or "") .. ". YOUR DEMAND: " .. demandText(s.demand)
                          .. " - NOT MET (" .. ev .. ")." })
            end
        end
    end
    -- new warnings: only on a dated ground, only toward a realm that sits at a council, never at war, toward an ally, across a
    -- vassal oath or a locked relation; one record per direction; a quiet time after the last; at most MAX_IN_FORCE at once
    -- #898 the grounds ledger is loaded but not read yet: no NEW warning this sitting (its grounds would read as "none")
    local harmsWait = A.HarmsGrounds ~= nil and not (A.HarmsReady and A.HarmsReady())
    if harmsWait then log("ECON LEGAL " .. tostring(fac) .. ": the grounds ledger is not read yet - no new warning this sitting") end
    if inForceBy(fac) < E.MAX_IN_FORCE and not harmsWait then
        local ids = {}
        for g in pairs(rels) do ids[#ids + 1] = g end
        table.sort(ids)
        local day = today()
        for _, g in ipairs(ids) do
            local r = tonumber(rels[g])
            local q = tonumber(Z.quiet[pk(fac, g)])
            local open = g ~= fac and not NEVER[g] and A._strat and A._strat[g] and not A._strat[g].locked and not (pic.relLocked or {})[g] and r and r > R.WAR and r < R.ALLY
               and not vassalLink(fac, g) and not recOf(fac, g) and not (q and q > t)
            local capped = open and onTarget(g) >= (tonumber(E.MAX_ON_TARGET) or 3)   -- #898 R12: at most this many on one realm
            if capped then log("AIC ECON TARGET CAP " .. g .. ": " .. onTarget(g) .. " warning(s) and sanction(s) in force against it - " .. tostring(fac) .. " is offered none") end
            if open and not capped then
                local grounds = A.EconGrounds(fac, g, A._worldEvents, day, A._strat, Z.used)
                if #grounds > 0 then
                    local names, byX, all, H, newest = {}, {}, {}, 0, -1
                    for _, gr in ipairs(grounds) do
                        all[#all + 1] = gr.key
                        if gr.val then H = H + gr.val end
                        if gr.d > newest then newest = gr.d end
                        if gr.names then
                            if not byX[gr.names] then byX[gr.names] = { keys = {}, texts = {}, codes = {}, d = -1 }; names[#names + 1] = gr.names end
                            local b = byX[gr.names]
                            b.keys[#b.keys + 1] = gr.key; b.texts[#b.texts + 1] = gr.text; b.codes[#b.codes + 1] = gr.code
                            if gr.d > b.d then b.d = gr.d end
                        end
                    end
                    table.sort(names)
                    for _, x in ipairs(names) do
                        local b = byX[x]
                        local why = capJoin(b.texts, 220)
                        add({ kind = "warn_sanction", target = g, demand = "stop_trading_with:" .. x, grounds = b.keys, why = why, fresh = b.d,
                              whyCode = b.codes[1], whyMore = #b.codes - 1,
                              text = "warn " .. fname(g) .. ": stop all warship trade with " .. fname(x) .. ", your enemy, or face sanctions (a sanction can"
                                  .. " follow only at a LATER council, and only if they do not give in). GROUND: " .. why .. "." })
                    end
                    -- compensation: only with the treasuries on (no money move is offered while TreasuryMove would do nothing)
                    local ent = (A.TREASURY_ENABLED ~= false) and A.TreasuryEntry and A.TreasuryEntry(g) or nil
                    local lo, hi
                    if ent then lo, hi = A.EconCompRange((H > 0) and H or nil, tonumber(ent.r) or 0) end
                    if lo then
                        local texts = {}
                        for _, gr in ipairs(grounds) do texts[#texts + 1] = gr.text end
                        local why = capJoin(texts, 220)
                        add({ kind = "warn_sanction", target = g, demand = "pay_compensation", grounds = all, why = why, lo = lo, hi = hi, fresh = newest,
                              whyCode = grounds[1].code, whyMore = #grounds - 1,
                              text = "warn " .. fname(g) .. ": pay you compensation or face sanctions (a sanction can follow only at a LATER council, and only"
                                  .. " if they do not pay). GROUND: " .. why .. "." .. ((H > 0) and (" The harm is worth about " .. math.floor(H) .. " Cr.") or "")
                                  .. ' Name "amount": ' .. lo .. "-" .. hi .. " Cr (their treasury holds " .. math.floor(tonumber(ent.r) or 0) .. ")." })
                    end
                end
            end
        end
    end
    -- at most MAX_LINES: the owed answers and the lifts always; of the rest the freshest grounds; then the list in id order
    local room = math.max(0, E.MAX_LINES - #keepAll)
    local dropped = {}
    if #rest > room then
        local idx = {}
        for i, x in ipairs(rest) do idx[#idx + 1] = i end
        table.sort(idx, function(i, j)
            local fi, fj = tonumber(rest[i].fresh) or 0, tonumber(rest[j].fresh) or 0
            if fi ~= fj then return fi > fj end
            return i < j
        end)
        local keepI = {}
        for n, i in ipairs(idx) do if n <= room then keepI[i] = true else dropped[#dropped + 1] = rest[i].kind .. ":" .. rest[i].target .. (rest[i].demand and ("/" .. rest[i].demand) or "") end end
        local kept = {}
        for i, x in ipairs(rest) do if keepI[i] then kept[#kept + 1] = x end end
        rest = kept
    end
    for _, x in ipairs(keepAll) do out[#out + 1] = x end
    for _, x in ipairs(rest) do out[#out + 1] = x end
    if #dropped > 0 then log("ECON LEGAL " .. tostring(fac) .. ": " .. #dropped .. " line(s) not listed (at most " .. E.MAX_LINES .. "): " .. table.concat(dropped, ", ")) end
end
-- council hook (aic_strategy StratLegalActions, after AssocLegal; never for a realm whose relations the game locked)
function A.EconLegal(out, fac, pic, st, t)
    if type(out) ~= "table" or type(pic) ~= "table" then return end
    local ok, err = pcall(legalImpl, out, tostring(fac), pic, st, tonumber(t) or now())
    if not ok then log("ECON LEGAL ERROR " .. tostring(fac) .. ": " .. tostring(err)) end
end

-- the facts the council reads beside its moves (aic_strategy StratCouncilPrompt): records both ways, treasury, what a sanction
-- would cost, allies' sanctions - facts, never advice
function A.EconCouncilBlock(fac, legal)
    local Z, t = A._econ, now()
    local L, econLine, askAmount = {}, false, false
    for _, x in ipairs(legal or {}) do
        if MOVES[x.kind] then econLine = true end
        if x.lo then askAmount = true end
    end
    for on, w in pairs(Z.warn[fac] or {}) do
        local met, ev = A.EconMet(w)
        L[#L + 1] = "- you warned " .. fname(on) .. ": " .. demandText(w.demand) .. (w.carried and " - your envoy is still carrying it"
            or (" - " .. (met and "MET" or "NOT MET") .. " (" .. ev .. ")" .. (w.rearmed and "; it stands again after your sanction ran out" or "")))
    end
    for _, s in pairs(Z.sanc) do
        if s.by == fac then
            local met, ev = A.EconMet(s)
            L[#L + 1] = "- you have " .. fname(s.on) .. " under a " .. (((tonumber(s.tier) or 1) >= 2) and "full" or "trade") .. " sanction, " .. hrs((tonumber(s.untilT) or 0) - t)
                .. " h left: " .. demandText(s.demand) .. " - " .. (met and "MET" or "NOT MET") .. " (" .. ev .. ")"
        elseif s.on == fac then
            L[#L + 1] = "- " .. fname(s.by) .. " has you under a " .. (((tonumber(s.tier) or 1) >= 2) and "full" or "trade") .. " sanction, " .. hrs((tonumber(s.untilT) or 0) - t)
                .. " h left: their demand is that you " .. demandText(s.demand) .. (A.EconMet(s) and " (you have met it)" or "")
        end
    end
    for by, l in pairs(Z.warn) do
        local w = l[fac]
        if type(w) == "table" and w.tDeliv and not w.carried then
            L[#L + 1] = "- " .. fname(by) .. " has warned you: " .. demandText(w.demand) .. " or face sanctions" .. (A.EconMet(w) and " (you have met it)" or "")
        end
    end
    local pic = A._strat and A._strat[fac]
    for _, al in ipairs((type(pic) == "table" and pic.allies) or {}) do
        for _, s in pairs(Z.sanc) do
            if s.by == al and s.on ~= fac then L[#L + 1] = "- your ally " .. fname(al) .. " has " .. fname(s.on) .. " under sanction" end
        end
    end
    if #L == 0 and not econLine then return "" end
    if econLine and A.TREASURY_ENABLED ~= false and A.TreasuryEntry and type(pic) == "table" then
        local ent = A.TreasuryEntry(fac)
        local power, desp
        if A.TreasuryPower then
            local p, _, dsp = A.TreasuryPower(pic, A._strat, ent)
            power, desp = p, dsp
        end
        if ent and power then
            L[#L + 1] = "- your treasury holds " .. math.floor(tonumber(ent.r) or 0) .. " Cr (you could spend up to " .. math.floor(power) .. " Cr on one purchase"
                .. (desp and ", borrowing because you are at war and outnumbered" or "") .. ")"
        end
    end
    -- what a sanction would cost us, from OUR own records: warship deals with each realm we could warn (last 7 days)
    local seenT = {}
    for _, x in ipairs(legal or {}) do
        if x.kind == "warn_sanction" and not seenT[x.target] then
            seenT[x.target] = true
            local GH = tonumber(A.ECON.GROUND_H) or 168
            local n = A.HarmsDeals and A.HarmsReady and A.HarmsReady() and A.HarmsDeals(fac, x.target, GH) or nil   -- #898 the ledger
            if n == nil then
                n = 0
                local day = today()
                for _, e in ipairs(A._worldEvents or {}) do   -- fallback (#898): the old reader while the ledger is absent
                    local to = tostring(e.to or "")
                    if e.k == "combat" and (to:find(" sold the warship ", 1, true) or to:find(" handed the warship ", 1, true))
                       and ((e.af == fac and e.bf == x.target) or (e.af == x.target and e.bf == fac)) and day - (tonumber(e.d) or -999) <= A.ECON.GROUND_DAYS then n = n + 1 end   -- fallback (#898)
                end
            end
            L[#L + 1] = "- a sanction on " .. fname(x.target) .. " would stop " .. n .. " warship deal(s) of the last " .. GH .. " hours between your realms and any supply runs between your stations"
        end
    end
    L[#L + 1] = "- a sanction stops warship trade and supply runs between two realms and moves no money; it can never start a war by itself"
    if askAmount then L[#L + 1] = '- a move whose line says Name "amount" needs "amount" in your answer: a number of credits inside the range shown' end
    return "\nTRADE AND SANCTIONS (facts, not advice):\n" .. table.concat(L, "\n")
end

-- the leader's econ decision, read against the line it names (aic_strategy council, right after StratCouncilAnswer). Not an
-- econ move -> unchanged. An econ move -> d with its demand / amount / line, or nil (malformed: asked again once, then HOLD -
-- never decided for him): a demand missing, not listed, or a copied enumeration ("a|b"); a sum missing or outside the range.
function A.EconAnswer(d, reply, legal)
    if type(d) ~= "table" or not MOVES[tostring(d.kind)] then return d end
    local t = tostring(reply or "")
    local cands = {}
    for _, x in ipairs(legal or {}) do if x.kind == d.kind and x.target == d.target then cands[#cands + 1] = x end end
    if #cands == 0 then return nil end
    local x
    if cands[1].demand then
        local dm = (t:match('"demand"%s*:%s*"([^"]*)"') or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
        if dm == "" or dm == "none" or dm:find("|", 1, true) then return nil end
        for _, c in ipairs(cands) do if c.demand == dm then x = c end end
        if not x then return nil end
    else
        x = cands[1]
    end
    local amt
    if x.lo then
        amt = A.EconAmountIn(t)
        if not amt or amt < x.lo or amt > x.hi then return nil end   -- out of range is malformed, never clamped: the leader names it
    end
    d.demand, d.amount, d.line = x.demand, amt, x
    return d
end

-- pure on the record: nil when the move can be carried out now, else the refusal in words (it lands in the councils' book).
-- aic_strategy asks it BEFORE the move goes anywhere - an envoy, pressure on the other council - so a refused move reaches
-- nobody (review #890 #1: a refused warning still sent its envoy, and the target answered a warning that did not exist).
-- applyImpl asks it again: the one list of refusals for both.
local function checkMove(fac, d)
    local Z = A._econ
    local g = tostring(d.target or "")
    local line = d.line
    if type(line) ~= "table" then return "it was not among the council's choices" end
    if A.ECON.ON == false then return "the realms no longer use economic pressure" end
    local pa, pb = A._strat and A._strat[fac], A._strat and A._strat[g]
    if not (type(pa) == "table" and type(pb) == "table") then return "one of the realms is out of reach" end
    local r = tonumber((pa.rels or {})[g])
    if d.kind ~= "lift_sanction" and r and r <= rel().WAR then return "the two are at war" end
    if (d.kind == "impose_sanction" or d.kind == "tighten_sanction") and sanctionPairExcluded(fac, g, pa) then
        return "diplomacy is currently excluded for this pair"
    end
    if d.kind == "warn_sanction" then
        if recOf(fac, g) then return "a warning or sanction of ours already stands against them" end
        for _, k in ipairs(line.grounds or {}) do if Z.used[uk(fac, k)] then return "the harm it rests on was answered already" end end
        if A.HarmsIsUsed and A.HarmsIsUsed(fac, line.grounds, "e") then return "the harm it rests on was answered already" end   -- #898
    elseif d.kind == "impose_sanction" then
        local w = warnOf(fac, g)
        if not (w and w.tDeliv and not w.carried) then return "no warning of ours has reached them" end
        if A.EconMet(w) then return "the demand is met" end
    elseif d.kind == "tighten_sanction" then
        local s = sancOf(fac, g)
        if not s or s.pend or (tonumber(s.tier) or 1) >= 2 then return "no trade sanction to tighten" end
        if A.EconMet(s) then return "the demand is met" end
        if (tonumber(A.ECON.MAX_TIER) or 2) < 2 then return "the strongest sanction allowed is a trade sanction" end
    elseif d.kind == "lift_sanction" then
        local w = warnOf(fac, g)
        if not (sancOf(fac, g) or (w and not w.carried)) then return "nothing of ours stands against them" end
    elseif d.kind == "comply_sanction" or d.kind == "defy_sanction" then
        local s = sancOf(g, fac)
        local rec = s or warnOf(g, fac)
        if not rec or (not s and not rec.tDeliv) then return "no warning or sanction of theirs stands against us" end
        if A.EconMet(rec) then return "their demand is met already" end
        if d.kind == "comply_sanction" then
            if rec.demand == "pay_compensation" then
                local owed = math.floor((tonumber(rec.amount) or 0) - (tonumber(rec.paid) or 0))
                local ent = (A.TREASURY_ENABLED ~= false) and A.TreasuryEntry and A.TreasuryEntry(fac) or nil
                if owed <= 0 then return "nothing is owed" end
                if rec.paying then return "a payment is already on its way" end
                if not (ent and (tonumber(ent.r) or 0) >= owed) then return "our treasury cannot pay " .. owed .. " Cr" end
            elseif not tostring(rec.demand or ""):match("^stop_trading_with:(.+)$") then
                return "no demand we can carry out"
            end
        end
    else
        return "unknown move"
    end
    return nil
end
-- council hook (aic_strategy council, before the envoy and the pressure): nil = the move may go out; else why it may not
function A.EconCheck(fac, d)
    if type(d) ~= "table" or not MOVES[tostring(d.kind)] then return nil end
    local ok, why = pcall(checkMove, tostring(fac), d)
    if not ok then log("ECON CHECK ERROR " .. tostring(fac) .. " " .. tostring(d.kind) .. ": " .. tostring(why)); why = "it could not be weighed" end
    if why then log("ECON " .. tostring(fac) .. " " .. tostring(d.kind) .. " -> " .. tostring(d.target) .. " REFUSED before it was sent: " .. why) end
    return why
end

local function applyImpl(fac, d, legal, st, byEnvoy)
    local Z, E, t = A._econ, A.ECON, now()
    local g = tostring(d.target or "")
    local line = d.line
    local function refuse(why) log("ECON " .. tostring(fac) .. " " .. tostring(d.kind) .. " -> " .. g .. " REFUSED at execution: " .. why); return false, why end
    local bad = checkMove(fac, d)
    if bad then return refuse(bad) end
    local said = clean(d.statement):sub(1, 200)
    if d.kind == "warn_sanction" then
        -- the cause every announcement names: the newest ground's code and how many more (causeOf words it - review #890 #3)
        local w = { t = t, demand = line.demand, amount = (line.lo and d.amount) or nil, grounds = line.grounds,
                    why = line.whyCode, whyN = ((tonumber(line.whyMore) or 0) > 0) and line.whyMore or nil }
        for _, k in ipairs(line.grounds or {}) do Z.used[uk(fac, k)] = t end
        if A.HarmsUse then pcall(A.HarmsUse, line.grounds, "e", fac) end   -- #898 used by THIS warner, chain e open
        Z.warn[fac] = Z.warn[fac] or {}
        Z.warn[fac][g] = w
        if byEnvoy and A.EnvoyHold and A.EnvoyHold(st, fac, d, { econ = true, kind = d.kind, fac = fac, target = g, demand = line.demand, statement = said }) then
            w.carried = true
            log("ECON WARN " .. fac .. " -> " .. g .. " (" .. line.demand .. ") - it stands when the envoy arrives")
        else
            w.tDeliv = t
            send("warn_sanction", fac, g, w, { council = true, statement = said })
        end
        hist("warn", fac, g, line.demand .. (w.amount and (" " .. w.amount) or ""))
    elseif d.kind == "impose_sanction" then
        local w = warnOf(fac, g)
        local h = tonumber(A.ECON.HOURS) or 24
        local s = { by = fac, on = g, tier = 1, demand = w.demand, amount = w.amount, paid = w.paid, t0 = t, untilT = t + h * 3600, why = w.why, whyN = w.whyN,
                    pend = true, w0 = w, grounds = w.grounds }   -- #898 the harms it rests on stay with it
        Z.warn[fac][g] = nil
        if next(Z.warn[fac]) == nil then Z.warn[fac] = nil end
        Z.sanc[pk(fac, g)] = s
        send("impose_sanction", fac, g, s, { council = true, statement = said, hit = A.EconHit(), hours = h })
        hist("impose", fac, g, s.demand)
    elseif d.kind == "tighten_sanction" then
        local s = sancOf(fac, g)
        s.tier = 2
        send("tighten_sanction", fac, g, s, { council = true, statement = said, hit = A.EconHit() })
        hist("tighten", fac, g, s.demand)
    elseif d.kind == "lift_sanction" then
        local s = sancOf(fac, g)
        local w = warnOf(fac, g)
        if s then Z.sanc[pk(fac, g)] = nil
        else Z.warn[fac][g] = nil; if next(Z.warn[fac]) == nil then Z.warn[fac] = nil end end
        chain(s or w, fac, "m")   -- #898 lifted: settled for good, the family lock starts
        quiet(fac, g, t)
        send("lift_sanction", fac, g, s or w, { council = true, statement = said, warning = (s == nil) })
        hist("lift", fac, g, s and "sanction lifted" or "warning withdrawn")
    elseif d.kind == "comply_sanction" or d.kind == "defy_sanction" then
        -- fac answers g (the realm that warned or sanctioned it); the STORED demand is what is carried out
        local s = sancOf(g, fac)
        local rec = s or warnOf(g, fac)
        if d.kind == "defy_sanction" then
            rec.defied = t
            -- #898 P10: the defiance is a harm against the warner, and it releases the warning's harms to an ultimatum at once
            chain(rec, g, "d")
            if A.HarmRecord then pcall(A.HarmRecord, { k = "sanction_defied", by = fac, on = g, src = "lua:econ", vs = 1, dk = "defy:" .. fac .. ":" .. g .. ":" .. math.floor(t) }) end
            send("defy_sanction", fac, g, rec, { council = true, statement = said, sanc = s ~= nil })
            hist("defy", fac, g, rec.demand)
        elseif rec.demand == "pay_compensation" then
            local owed = math.floor((tonumber(rec.amount) or 0) - (tonumber(rec.paid) or 0))
            rec.paying, rec.payT = owed, t
            send("comply_sanction", fac, g, rec, { council = true, statement = said, pay = owed, sanc = s ~= nil })
            hist("comply", fac, g, "pays " .. owed)
        else
            local x = tostring(rec.demand or ""):match("^stop_trading_with:(.+)$")
            rec.metT = t
            chain(rec, g, "m")   -- #898 the demand met: settled, the family lock starts
            Z.cut[pk(fac, x)] = (s and tonumber(s.untilT)) or (t + (tonumber(A.ECON.HOURS) or 24) * 3600)
            quiet(g, fac, t)
            send("comply_sanction", fac, g, rec, { council = true, statement = said, cut = x, sanc = s ~= nil })
            hist("comply", fac, g, "stops trade with " .. x)
        end
    else
        return refuse("unknown move")
    end
    save()
    return true
end
-- council hook (aic_strategy council, the econ branch): carry out the decision. -> true when it was recorded and sent; else
-- false and why. A move refused (or failed) after its envoy left takes his record back (review #890 #1).
function A.EconApply(fac, d, legal, st, byEnvoy)
    if type(d) ~= "table" then return false, "no decision" end
    local ok, res, why = pcall(applyImpl, tostring(fac), d, legal, st, byEnvoy)
    if not ok then log("ECON APPLY ERROR " .. tostring(fac) .. " " .. tostring(d.kind) .. ": " .. tostring(res)); res, why = false, "it could not be carried out" end
    if res ~= true and byEnvoy then dropEnvoy(st, tostring(fac), tostring(d.kind), tostring(d.target)) end
    return res == true, why
end

-- aic_envoy.lua: the envoy carrying a warning arrived - it stands from now (and MD announces it)
function A.EconDeliver(s, e, terms)
    local by, on = tostring(e and e.fac or ""), tostring(e and e.target or "")
    local w = warnOf(by, on)
    if not (w and w.carried) then return false end
    w.carried, w.tDeliv = nil, now()
    send("warn_sanction", by, on, w, { council = true, statement = terms and terms.statement })
    log("ECON WARN " .. by .. " -> " .. on .. " DELIVERED by envoy - it stands from now")
    save()
    return true
end
-- aic_envoy.lua: the envoy never arrived - the warning was never given: its grounds are free again and its council is told
function A.EconLost(s, e)
    local by, on = tostring(e and e.fac or ""), tostring(e and e.target or "")
    local w = warnOf(by, on)
    if not (w and w.carried) then return false end
    A._econ.warn[by][on] = nil
    if next(A._econ.warn[by]) == nil then A._econ.warn[by] = nil end
    freeGrounds(w, by)
    tellLost(s, by, on)
    hist("lost", by, on, "never arrived")
    log("ECON WARN " .. by .. " -> " .. on .. " NEVER ARRIVED - the warning was never given; its grounds are free again")
    save()
    return true
end

-- MD's answer (md/aic_econ.xml -> AIChat.econ_applied): a refusal undoes what the decision recorded; a payment lands on the
-- treasuries only now, for what MD actually moved
function A.EconResult(q)
    local Z, t = A._econ, now()
    local by, on, kind, bad = tostring(q.fac or ""), tostring(q.target or ""), tostring(q.kind or ""), tostring(q.bad or "")
    if kind == "warn_sanction" and bad ~= "" then
        local w = warnOf(by, on)
        if w then dropWarn(by, on); freeGrounds(w, by) end
    elseif kind == "impose_sanction" then
        local s = sancOf(by, on)
        if s and bad ~= "" then
            Z.sanc[pk(by, on)] = nil
            if type(s.w0) == "table" then Z.warn[by] = Z.warn[by] or {}; Z.warn[by][on] = s.w0 end
        elseif s then
            s.pend, s.w0 = nil, nil
        end
        A.EconSync()
    elseif kind == "tighten_sanction" and bad ~= "" then
        local s = sancOf(by, on)
        if s then s.tier = 1 end
    elseif kind == "comply_sanction" then
        local rec = recOf(on, by)
        if rec and rec.paying then
            local want = rec.paying
            rec.paying, rec.payT = nil, nil
            local paid = math.floor(tonumber(q.paid) or 0)
            if bad == "" and paid > 0 then
                paid = math.min(paid, want)
                if A.TreasuryMove then A.TreasuryMove(by, on, paid, "compensation under a sanction") end
                rec.paid = (tonumber(rec.paid) or 0) + paid
                if A.EconMet(rec) then rec.metT = t; quiet(on, by, t); chain(rec, on, "m") end   -- #898 paid in full: settled
                log("ECON PAID " .. by .. " -> " .. on .. " " .. paid .. " Cr compensation (" .. tostring(q.acct) .. ")")
            end
        elseif rec and bad ~= "" and rec.metT then
            rec.metT = nil
            local x = tostring(rec.demand or ""):match("^stop_trading_with:(.+)$")
            if x then Z.cut[pk(by, x)] = nil end
        end
    end
    log("ECON APPLIED " .. by .. " -> " .. on .. " " .. kind .. ": rel " .. tostring(q.old) .. " -> " .. tostring(q.new)
        .. ((tonumber(q.ended) or 0) > 0 and " (a supply pact between them ended)" or "") .. (bad ~= "" and (" REFUSED: " .. bad) or ""))
    if (tonumber(q.ended) or 0) > 0 and A.TradeTalksOnSanctionEnd then pcall(A.TradeTalksOnSanctionEnd, by, on) end
    save()
end

-- a warship deal between two AI realms (md War_supply's world event): it counts against a demand to stop that trade, and breaks
-- a promise already given
function A.EconOnSupply(from, to, t)
    local Z = A._econ
    from, to = tostring(from or ""), tostring(to or "")
    if from == "" or to == "" then return end
    local dm = "stop_trading_with:" .. to
    local function hit(rec, by)
        if type(rec) == "table" and rec.demand == dm then
            rec.sales = (tonumber(rec.sales) or 0) + 1
            if rec.metT then
                rec.metT = nil
                Z.cut[pk(from, to)] = nil
                chain(rec, by, "d")   -- #898 M11: released to chain w
                if A.HarmRecord then pcall(A.HarmRecord, { k = "demand_broken", by = from, on = by, x = fname(to), src = "lua:econ", vs = 1, dk = "broke:" .. from .. ":" .. tostring(by) .. ":" .. math.floor(now()) }) end
                hist("broke", from, by, "dealt with " .. to .. " anyway")
                log("ECON " .. from .. " broke its word to " .. tostring(by) .. ": a warship deal with " .. to .. " after giving in")
            end
        end
    end
    for by, l in pairs(Z.warn) do hit(l[from], by) end
    for _, s in pairs(Z.sanc) do if s.on == from then hit(s, s.by) end end
    save()
end

-- ---------------------------------------------------------------- load, census, events
function A.EconHydrate()
    if A._econHydrated or not A.LoadCard then return end
    A._econHydrated = true
    A.LoadCard(TOKEN, function(card)
        A._econLoaded = true
        local Z = A._econ
        if type(card) == "table" then
            for _, k in ipairs({ "sanc", "quiet", "used", "cut" }) do
                if type(card[k]) == "table" then for f, v in pairs(card[k]) do if Z[k][f] == nil then Z[k][f] = v end end end
            end
            if type(card.warn) == "table" then
                for by, l in pairs(card.warn) do
                    if type(l) == "table" then
                        Z.warn[by] = Z.warn[by] or {}
                        for on, w in pairs(l) do if Z.warn[by][on] == nil then Z.warn[by][on] = w end end
                    end
                end
            end
            Z.archived = (tonumber(Z.archived) or 0) + (tonumber(card.archived) or 0)   -- this session's archive count adds to the saved one
            if type(card.hist) == "table" then
                local h = {}
                for _, e in ipairs(card.hist) do if type(e) == "string" then h[#h + 1] = e end end
                for _, e in ipairs(Z.hist) do h[#h + 1] = e end
                Z.hist = h
                while #Z.hist > A.ECON.HIST_MAX do
                    local o = table.remove(Z.hist, 1)
                    Z.archived = (tonumber(Z.archived) or 0) + 1
                    log("ECON ARCHIVE #" .. Z.archived .. " " .. tostring(o))
                end
            end
            local ns, nw = 0, 0
            for _ in pairs(Z.sanc) do ns = ns + 1 end
            for _, l in pairs(Z.warn) do for _ in pairs(l) do nw = nw + 1 end end
            log("ECON state restored: " .. ns .. " sanction(s), " .. nw .. " warning(s)")
        end
        pcall(A.EconReconcile)
        pcall(A.EconSync)
    end)
end

-- each census lists every dated ground a council could warn on, once per change (the in-game proof that a warning stands on a
-- real harm - Ken watches the log for it before the probe convenes that council)
local groundSeen = {}
function A.EconGroundsLog()
    if A.ECON.ON == false or type(A._strat) ~= "table" then return 0 end
    local n, day, facs = 0, today(), {}
    for f in pairs(A._strat) do facs[#facs + 1] = f end
    table.sort(facs)
    -- #898 honest silence: every council realm, every census, zeros included - a quiet galaxy, harms that are not grounds and a
    -- reader that never ran can be told apart
    if A.HarmsGrounds then
        if not (A.HarmsReady and A.HarmsReady()) then log("AIC ECON GROUNDS: ledger not ready - no grounds counted this census") return 0 end
        for _, f in ipairs(facs) do
            local okd, d = pcall(A.HarmsDiagnose, f)
            if okd and type(d) == "table" then
                n = n + d.g
                log("AIC ECON GROUNDS " .. f .. ": " .. d.g .. " ground(s) against " .. d.k .. " of " .. d.T .. " open realm(s); " .. d.n .. " harm(s) against "
                    .. f .. " in the window: " .. d.w .. " at war, " .. d.l .. " locked, " .. d.x .. " used, " .. d.f .. " family-locked, " .. d.q
                    .. " under the floor, " .. d.s .. " by realms in quiet time, " .. d.c .. " target capped, " .. d.y .. " not yet known (comms)")
            elseif not okd then log("AIC ECON GROUNDS " .. f .. ": diagnosis error " .. tostring(d)) end
        end
        return n
    end
    log("AIC ECON GROUNDS: ledger absent - old readers in use")   -- fallback (#898): aic_harms.lua not running yet
    for _, f in ipairs(facs) do
        local pic = A._strat[f]
        local gs = {}
        for g in pairs((type(pic) == "table" and pic.rels) or {}) do if A._strat[g] and not NEVER[g] and g ~= f then gs[#gs + 1] = g end end
        table.sort(gs)
        for _, g in ipairs(gs) do
            local gr = A.EconGrounds(f, g, A._worldEvents, day, A._strat, A._econ.used)
            local ks, ts = {}, {}
            for _, x in ipairs(gr) do ks[#ks + 1] = x.key; ts[#ts + 1] = x.text end
            local sig = table.concat(ks, ",")
            if (groundSeen[f .. ">" .. g] or "") ~= sig then
                groundSeen[f .. ">" .. g] = sig
                if #gr > 0 then
                    n = n + 1
                    log("AIC ECON GROUND " .. f .. " -> " .. g .. ": " .. #gr .. " dated ground(s): " .. table.concat(ts, "; "):sub(1, 300))
                end
            end
        end
    end
    return n
end

local lastTick = -1e9
local function parse(params)
    local p = {}
    for pair in tostring(params or ""):gmatch("([^|]+)") do
        local eq = pair:find("=", 1, true)
        if eq then p[pair:sub(1, eq - 1)] = pair:sub(eq + 1) end
    end
    return p
end
if not A._econWorldWrapped and A.OnWorldEvent then
    A._econWorldWrapped = true
    local orig = A.OnWorldEvent
    A.OnWorldEvent = function(param)
        local r = orig(param)
        pcall(function()
            local p = type(param) == "table" and param or parse(param)
            local to = tostring(p.to or "")
            if p.kind == "combat" and (to:find(" handed the warship ", 1, true) or to:find(" sold the warship ", 1, true)) and tostring(p.af or "") ~= "" then
                A.EconOnSupply(p.af, p.bf, now())
            end
        end)
        return r
    end
end
if RegisterEvent then
    RegisterEvent("AIChat.econ_applied", function(_, params)
        local ok, err = pcall(A.EconResult, parse(params))
        if not ok then log("ECON RESULT ERROR: " .. tostring(err)) end
    end)
    -- peace (md Strat_apply: accept_peace / surrender carried out) lifts every warning and sanction between the two
    RegisterEvent("AIChat.strat_applied", function(_, params)
        local q = parse(params)
        if (q.kind == "accept_peace" or q.kind == "surrender") and (q.bad or "") == "" and q.fac ~= "player" and q.target ~= "player" then
            pcall(A.EconLiftBetween, q.fac, q.target, "peace between them")
        end
    end)
    -- each census: expiries, lapses, MD's copy (at most once a minute: one census sends every realm's picture)
    RegisterEvent("AIChat.strat_picture", function()
        local t = now()
        if t - lastTick < 60 then return end
        lastTick = t
        if not A._econLoaded then return end
        local ok, err = pcall(A.EconReconcile, t)
        if not ok then log("ECON RECONCILE ERROR: " .. tostring(err)) end
        pcall(A.EconSync)
        local okg, errg = pcall(A.EconGroundsLog)
        if not okg then log("ECON GROUNDS ERROR: " .. tostring(errg)) end
    end)
end

-- ---------------------------------------------------------------- TRADE-TALKS-1: negotiated realm trade pacts
A.TRADE_TALKS = A.TRADE_TALKS or { mode = 1, maxRows = 16, maxPaid = 64 }
if A.TRADE_TALKS.mode == nil then A.TRADE_TALKS.mode = 1 end

function A.TradeTalksNegotiated()
    if A.TRADE_COUNCIL_ON == false or A.TREASURY_ENABLED == false then return false end
    local m = A.TRADE_TALKS and A.TRADE_TALKS.mode
    if tonumber(m) == 0 or m == false or m == "as_before" then return false end
    return true
end

local TT_TOKEN = "aic_trade_talks"
A._tradeTalks = A._tradeTalks or { list = {}, paidSet = {}, paidOrder = {} }

local function ttNormRow(r)
    if type(r) ~= "table" or tostring(r.a or "") == "" or tostring(r.b or "") == "" then return nil end
    return {
        id = tostring(r.id or ""),
        a = tostring(r.a),
        b = tostring(r.b),
        ware = tostring(r.ware or ""),
        qty = math.max(0, math.floor(tonumber(r.qty) or 0)),
        price = math.max(0, math.floor(tonumber(r.price) or 0)),
        dur = math.max(1, math.floor(tonumber(r.dur) or 1)),
        state = tostring(r.state or "offered"),
        delivered = math.max(0, math.floor(tonumber(r.delivered) or 0)),
        paid = math.max(0, math.floor(tonumber(r.paid) or 0)),
        held = math.max(0, math.floor(tonumber(r.held) or 0)),
        tranches = math.max(0, math.floor(tonumber(r.tranches) or 0)),
        reason = tostring(r.reason or ""):sub(1, 120),
        d = math.floor(tonumber(r.d) or today()),
        t = math.floor(tonumber(r.t) or now()),
    }
end

local function ttSave()
    if not (A._tradeTalksLoaded and A.StoreCard and A.NewCard) then return false end
    local T = A._tradeTalks
    local c = A.NewCard()
    c.tv = 1
    c.list = T.list
    c.paid = T.paidOrder
    return A.StoreCard(TT_TOKEN, c)
end
A.TradeTalksSave = ttSave

function A.TradeTalksEnsure()
    if A._tradeTalksLoaded then return A._tradeTalks end
    if A._tradeTalksLoading then return nil end
    if not A.LoadCard then A._tradeTalksLoaded = true; return A._tradeTalks end
    A._tradeTalksLoading = true
    A.LoadCard(TT_TOKEN, function(card)
        A._tradeTalksLoading = nil
        local T = A._tradeTalks
        if type(card) == "table" then
            local merged, seenId = {}, {}
            for _, r in ipairs(type(card.list) == "table" and card.list or {}) do
                local nr = ttNormRow(r)
                if nr then
                    merged[#merged + 1] = nr
                    if nr.id ~= "" then seenId[nr.id .. "|" .. nr.a .. "|" .. nr.b] = nr end
                end
            end
            for _, r in ipairs(T.list or {}) do
                local nr = ttNormRow(r)
                if nr then
                    local key = nr.id .. "|" .. nr.a .. "|" .. nr.b
                    if nr.id ~= "" and seenId[key] then
                        for k2, v2 in pairs(nr) do seenId[key][k2] = v2 end
                    else
                        merged[#merged + 1] = nr
                    end
                end
            end
            local maxR = tonumber(A.TRADE_TALKS and A.TRADE_TALKS.maxRows) or 16
            while #merged > maxR do table.remove(merged, 1) end
            T.list = merged
            local po, ps = {}, {}
            for _, dk in ipairs(type(card.paid) == "table" and card.paid or {}) do
                dk = tostring(dk)
                if dk ~= "" and not ps[dk] then ps[dk] = true; po[#po + 1] = dk end
            end
            for _, dk in ipairs(T.paidOrder or {}) do
                dk = tostring(dk)
                if dk ~= "" and not ps[dk] then ps[dk] = true; po[#po + 1] = dk end
            end
            local maxP = tonumber(A.TRADE_TALKS and A.TRADE_TALKS.maxPaid) or 64
            while #po > maxP do local old = table.remove(po, 1); ps[old] = nil end
            T.paidOrder, T.paidSet = po, ps
        end
        A._tradeTalksLoaded = true
        if A._tradeTalksDirty then A._tradeTalksDirty = nil; pcall(ttSave) end
    end)
    return A._tradeTalksLoaded and A._tradeTalks or nil
end

local function ttTouchSave()
    A.TradeTalksEnsure()
    if A._tradeTalksLoaded then pcall(ttSave) else A._tradeTalksDirty = true end
end

local function ttUpsert(id, a, b, patch)
    A.TradeTalksEnsure()
    local T = A._tradeTalks
    local row
    for i = #T.list, 1, -1 do
        local r = T.list[i]
        if tostring(r.id) == tostring(id) and r.a == tostring(a) and r.b == tostring(b) then row = r; break end
    end
    if not row then
        row = { id = tostring(id or ""), a = tostring(a), b = tostring(b), ware = "", qty = 0, price = 0, dur = 1,
                state = "offered", delivered = 0, paid = 0, held = 0, tranches = 0, reason = "", d = today(), t = now() }
        T.list[#T.list + 1] = row
        local maxR = tonumber(A.TRADE_TALKS and A.TRADE_TALKS.maxRows) or 16
        while #T.list > maxR do table.remove(T.list, 1) end
    end
    for k, v in pairs(patch or {}) do row[k] = v end
    row.d = row.d or today()
    row.t = now()
    ttTouchSave()
    return row
end

-- INFLUENCE book hooks for trade_offer / trade_counter / trade_accept / trade_refuse
if type(A.INFLUENCE_OFFER_KINDS) == "table" then
    A.INFLUENCE_OFFER_KINDS.trade_offer = "trade pact offered"
    A.INFLUENCE_OFFER_KINDS.trade_counter = "counter-offer made"
end

local TRADE_MOVE_WORDS = {
    trade_offer = "offer trade pact to",
    trade_counter = "counter trade offer from",
    trade_accept = "accept trade pact with",
    trade_refuse = "refuse trade offer from",
}
if not A._tradeInfWrapped and A.InfluenceSitting then
    A._tradeInfWrapped = true
    local origMove = A.InfluenceMove
    if origMove then
        A.InfluenceMove = function(kind, target, sector)
            local w = TRADE_MOVE_WORDS[tostring(kind)]
            if w then
                local tn = (target and target ~= "" and target ~= "none") and fname(target) or nil
                local s = w .. (tn and (" " .. tn) or "")
                if sector and sector ~= "" then s = s .. " in " .. tostring(sector) end
                return s
            end
            return origMove(kind, target, sector)
        end
    end
    local origOut = A.InfluenceOutcome
    if origOut then
        A.InfluenceOutcome = function(kind, target, old, new)
            local who = (target and target ~= "" and fname(target)) or "them"
            local whose = (A.InfluencePossessive and A.InfluencePossessive(who)) or (who .. "'s")
            if kind == "trade_accept" then return "trade pact signed with " .. who end
            if kind == "trade_refuse" then return "refused " .. whose .. " trade offer" end
            return origOut(kind, target, old, new)
        end
    end
    local origAns = A.InfluenceAnswered
    if origAns then
        A.InfluenceAnswered = function(st, fac, kind, offerer, answerRef)
            if kind == "trade_accept" or kind == "trade_counter" or kind == "trade_refuse" then
                if type(st) ~= "table" or type(st.book) ~= "table" then return nil end
                for i = #st.book, 1, -1 do
                    local e = st.book[i]
                    if e.fac == offerer and tostring(e.target) == tostring(fac)
                        and (e.kind == "trade_offer" or e.kind == "trade_counter") and e.offerOpen then
                        e.offerOpen = nil
                        local how = (kind == "trade_refuse") and "refused by "
                            or ((kind == "trade_counter") and "countered by " or "accepted by ")
                        local base = (A.INFLUENCE_OFFER_KINDS and A.INFLUENCE_OFFER_KINDS[e.kind]) or "trade offer"
                        e.out = base .. " - " .. how .. fname(fac) .. (answerRef and (" at " .. answerRef) or "")
                        e.answeredBy = answerRef
                        return e
                    end
                end
                return nil
            end
            return origAns(st, fac, kind, offerer, answerRef)
        end
    end
    local origSit = A.InfluenceSitting
    A.InfluenceSitting = function(fac, reasons, legal, d, t0, extra)
        local e = origSit(fac, reasons, legal, d, t0, extra)
        local k = type(d) == "table" and tostring(d.kind or "") or ""
        if e and TRADE_MOVE_WORDS[k] and not (extra and extra.bad and extra.bad ~= "") then
            if type(extra) == "table" then
                e.tradeId = extra.offer_id and tostring(extra.offer_id) or e.tradeId
                e.tradeTerms = (extra.ware and extra.qty and extra.price)
                    and (tostring(extra.qty) .. " " .. tostring(extra.ware) .. " at " .. tostring(extra.price) .. " Cr (" .. tostring(extra.dur or 1) .. " shipments)")
                    or nil
            end
            if k == "trade_counter" or k == "trade_accept" or k == "trade_refuse" then
                local closed = A.InfluenceAnswered and A.InfluenceAnswered(A._infBook, fac, k, d.target, e.ref)
                if closed then e.answers = closed.ref end
            end
            if A.InfluenceApplied then
                A.InfluenceApplied(A._infBook, { fac = fac, kind = k, target = d.target, bad = "" })
            end
            if (k == "trade_offer" or k == "trade_counter") and e.tradeTerms and e.out then
                e.out = e.out .. " (" .. e.tradeTerms .. ")"
            elseif k == "trade_accept" and e.tradeTerms then
                e.out = "signed - " .. e.tradeTerms
            elseif k == "trade_refuse" and type(extra) == "table" and tostring(extra.reason or "") ~= "" then
                e.out = (e.out or "refused") .. " (" .. tostring(extra.reason) .. ")"
            end
            if A.InfluenceSave then pcall(A.InfluenceSave) end
        end
        return e
    end
end

function A.TradeTalksUpdateBook(offerId, a, b, outText)
    local bk = A._infBook and A._infBook.book
    if type(bk) ~= "table" then return nil end
    for i = #bk, 1, -1 do
        local e = bk[i]
        if type(e) == "table" and e.kind == "trade_accept"
            and ((offerId and tostring(e.tradeId or "") == tostring(offerId))
                 or ((e.fac == a and e.target == b) or (e.fac == b and e.target == a))) then
            e.out = tostring(outText)
            if A.InfluenceSave then pcall(A.InfluenceSave) end
            return e
        end
    end
    return nil
end

function A.TradeTalksNews(a, b, summary)
    summary = clean(summary):sub(1, 240)
    if summary == "" or not A.OnWorldEvent then return end
    pcall(A.OnWorldEvent, "kind=pact|ap=economic|a=" .. clean(fname(a)) .. "|b=" .. clean(fname(b))
        .. "|af=" .. tostring(a) .. "|bf=" .. tostring(b) .. "|org=" .. tostring(a)
        .. "|to=" .. summary .. "|tt=" .. summary)
end

function A.TradeTalksRoll(seedStr)
    if type(A._tradeRollFn) == "function" then
        local ok, v = pcall(A._tradeRollFn, seedStr)
        if ok and tonumber(v) then return math.max(1, math.min(100, math.floor(tonumber(v)))) end
    end
    local s = tostring(seedStr or "") .. "|" .. tostring(today())
    if A.Roll100 then return A.Roll100(s) end
    local h = 5381
    for i = 1, #s do h = (h * 33 + s:byte(i)) % 4294967296 end
    return (A.Roll100 and A.Roll100(s)) or ((h % 100) + 1)
end

local TT_ACTION_SYNONYMS = {
    ["trade offer"] = "trade_offer", ["trade-offer"] = "trade_offer", offer = "trade_offer", propose = "trade_offer", bid = "trade_offer",
    wait = "hold", pass = "hold",
    ["trade accept"] = "trade_accept", ["trade-accept"] = "trade_accept", accept = "trade_accept", agree = "trade_accept", sign = "trade_accept",
    ["trade counter"] = "trade_counter", ["trade-counter"] = "trade_counter", counter = "trade_counter", counteroffer = "trade_counter", ["counter-offer"] = "trade_counter",
    ["trade refuse"] = "trade_refuse", ["trade-refuse"] = "trade_refuse", refuse = "trade_refuse", decline = "trade_refuse", reject = "trade_refuse",
}
function A.TradeTalksNormalizeAction(rawAction, allowed)
    if type(allowed) ~= "table" then return "" end
    if A.NormalizeChoice then
        return A.NormalizeChoice(rawAction, allowed, TT_ACTION_SYNONYMS) or ""
    end
    local s = tostring(rawAction or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    return allowed[s] and s or ""
end
local function ttCleanLine(v, maxLen)
    local s = tostring(v or "")
    if s == "" then return "" end
    if A.CleanSayLine then return A.CleanSayLine(s, maxLen) end
    return clean(s):sub(1, maxLen)
end
local function ttDecodeJson(raw)
    if A.DecodeJsonLoose then
        local obj = A.DecodeJsonLoose(raw)
        if type(obj) == "table" then return obj end
    end
    if type(raw) ~= "string" or raw == "" or not (json and json.decode) then return nil end
    local s = raw:match("(%b{})") or raw
    local ok, obj = pcall(json.decode, s)
    return (ok and type(obj) == "table") and obj or nil
end

local function ttBuyerReserve(a, acct, amoney)
    if acct == "real" then return math.max(0, math.floor(tonumber(amoney) or 0)) end
    local ent = A.TreasuryEntry and A.TreasuryEntry(a)
    return math.max(0, math.floor(tonumber(ent and ent.r) or 0))
end

local function ttClampOffer(qty, price, dur, stockCap, minP, maxP, reserveCap)
    dur = math.max(2, math.min(8, math.floor(tonumber(dur) or 4)))
    price = math.max(minP, math.min(maxP, math.floor(tonumber(price) or minP)))
    qty = math.max(500, math.min(5000, math.floor(tonumber(qty) or 1000)))
    if stockCap and stockCap >= 500 then qty = math.min(qty, stockCap) end
    if reserveCap and price > 0 then
        local maxAfford = math.floor(reserveCap / price)
        if maxAfford < 500 then return nil, price, dur end
        qty = math.min(qty, maxAfford)
    end
    return qty, price, dur
end

local function ttCallCouncil(fac, sysPrompt, maxTok, cb)
    if not A.SendDirect then cb(nil, "unavailable") return end
    local ticket = A.LlmAllow and A.LlmAllow("economy", { what = "tradetalk|" .. tostring(fac), max_tokens = maxTok }) or {}
    if ticket.held then
        if A.HealthNote then A.HealthNote("economic", "tradecouncil", "budget held") end
        cb(nil, "held")
        return
    end
    A.SendDirect({ { role = "system", content = sysPrompt } },
        { bg = true, max_tokens = maxTok, response_format = { type = "json_object" }, cat = "economy", ticket = ticket },
        function(ok, raw, _, err)
            if A.LlmHeld and A.LlmHeld(err) then cb(nil, "held") return end
            if not ok then cb(nil, tostring(err or "failed")) return end
            cb(ttDecodeJson(raw), nil)
        end)
end

function A.TradeCouncilNegotiated(param)
    if not A.TradeTalksNegotiated() then return end
    local g = (A.parseBackendConfig and A.parseBackendConfig(param)) or parse(param)
    if not (g and g.a and g.b) then return end
    local a, b = tostring(g.a), tostring(g.b)
    local offerId = tostring(g.offer_id or "")
    if not offerId:match("^[1-9]%d*$") then return end
    A.TradeTalksEnsure()
    local ware = tostring(g.ware or "supplies")
    local sev = math.max(1, math.min(100, math.floor(tonumber(g.sev) or 60)))
    local relVal = tonumber(g.rel) or 0.5
    local acct = tostring(g.acct or "ledger")
    local refPrice = math.max(10, math.floor(tonumber(g.avg) or 0))
    if tonumber(g.avg) == nil or tonumber(g.avg) <= 0 then refPrice = 100 end
    local minP = math.max(1, math.floor(refPrice * 0.5))
    local maxP = math.max(minP + 1, math.ceil(refPrice * 1.5))
    local stockNum = tonumber(g.stock)
    local stockCap = (stockNum and stockNum >= 500) and math.min(5000, math.floor(stockNum)) or 5000

    local function sendDecision(agree, qty, price, dur, reserve, stmt)
        if AddUITriggeredEvent then
            pcall(function()
                AddUITriggeredEvent("ai_influence", "trade_pact", {
                    a = a, b = b, offer_id = offerId, agree = agree == true, negotiated = 1,
                    quantity = qty, price = price, dur = dur, reserve = reserve, statement = stmt
                })
            end)
        end
    end

    if acct == "mixed" then
        ttUpsert(offerId, a, b, { ware = ware, qty = 0, price = refPrice, dur = 1, state = "refused",
                                  reason = "incompatible realm accounts" })
        sendDecision(false, 0, 0, 1, 0, "")
        log("TRADE TALKS refused before sitting (" .. a .. " / " .. b .. "): mixed accounts")
        return
    end

    local buyerRes = ttBuyerReserve(a, acct, g.amoney)
    if buyerRes < 500 * minP then
        ttUpsert(offerId, a, b, { ware = ware, qty = 500, price = minP, dur = 2, state = "refused",
                                  reason = "buyer reserve short" })
        sendDecision(false, 0, 0, 1, buyerRes, "")
        log("TRADE TALKS skipped (" .. a .. " / " .. b .. "): buyer reserve " .. buyerRes .. " Cr below minimum pact")
        return
    end

    -- build 994 (#179): a partner need not be an ally any more - the councils hear what the realm really is to them
    local partnerA = (relVal >= 0.1) and "Your ally " or "The neighbouring realm "
    local partnerB = (relVal >= 0.1) and "Your ally " or "The neighbouring realm "
    local whyA = { "station " .. tostring(g.need or "in our space") .. " is short of " .. ware .. " (severity " .. sev .. "/100)" }
    local legalA = { { kind = "trade_offer", target = b }, { kind = "hold", target = "none" } }
    local sysA = "You sit on the trade council of " .. fname(a) .. ". Your station " .. tostring(g.need or "in your realm")
        .. " faces a real shortage of " .. ware .. " (severity " .. sev .. "/100). " .. partnerA .. fname(b)
        .. " holds surplus stock (" .. stockCap .. " units) at " .. tostring(g.have or "their station")
        .. "; relations stand at " .. string.format("%.2f", relVal) .. ". Reference unit price is " .. refPrice
        .. " Cr (allowed range " .. minP .. "-" .. maxP .. " Cr). Your realm can commit at most " .. buyerRes .. " Cr."
        .. ' Choose from the closed list ONLY and respond STRICT JSON: {"action":"trade_offer|hold","qty":<500-'
        .. stockCap .. '>,"price":<' .. minP .. '-' .. maxP .. '>,"dur":<2-8>,"statement":"<1-2 sentences in your realm\'s voice>"}'

    ttCallCouncil(a, sysA, 180, function(objA)
        local actA = type(objA) == "table" and A.TradeTalksNormalizeAction(objA.action, { trade_offer = true, hold = true }) or ""
        local oQty, oPrice, oDur, stmtA
        if actA == "hold" then
            if A.InfluenceSitting then pcall(A.InfluenceSitting, a, whyA, legalA, { kind = "hold", target = "none", statement = ttCleanLine(objA.statement, 220) }, now()) end
            ttUpsert(offerId, a, b, { ware = ware, qty = 0, price = refPrice, dur = 2, state = "refused", reason = "buyer council held" })
            sendDecision(false, 0, 0, 1, buyerRes, "")
            return
        elseif actA == "trade_offer" then
            oQty, oPrice, oDur = ttClampOffer(objA.qty, objA.price, objA.dur, stockCap, minP, maxP, buyerRes)
            local sA = ttCleanLine(objA.statement, 220)
            stmtA = (sA ~= "" and sA or clean(fname(a) .. " offers to buy " .. ware .. " from " .. fname(b) .. ".")):sub(1, 220)
        else
            local r1 = A.TradeTalksRoll(offerId .. "|offer|" .. a .. "|" .. b)
            local chance1 = math.max(20, math.min(90, math.floor(35 + sev * 0.4 + relVal * 20)))
            log("TRADE TALKS dice backstop (offer " .. a .. " -> " .. b .. "): roll " .. r1 .. " vs " .. chance1)
            if r1 > chance1 then
                ttUpsert(offerId, a, b, { ware = ware, qty = 0, price = refPrice, dur = 2, state = "refused", reason = "council declined to bid" })
                sendDecision(false, 0, 0, 1, buyerRes, "")
                return
            end
            oQty, oPrice, oDur = ttClampOffer(1000, refPrice, 3, stockCap, minP, maxP, buyerRes)
            stmtA = fname(a) .. " proposes a supply pact for " .. ware .. " with " .. fname(b) .. "."
        end
        if not oQty then
            ttUpsert(offerId, a, b, { ware = ware, qty = 500, price = oPrice or minP, dur = oDur or 2, state = "refused", reason = "buyer reserve short" })
            sendDecision(false, 0, 0, 1, buyerRes, "")
            return
        end

        ttUpsert(offerId, a, b, { ware = ware, qty = oQty, price = oPrice, dur = oDur, state = "offered", reason = "" })
        if A.InfluenceSitting then
            pcall(A.InfluenceSitting, a, whyA, legalA,
                { kind = "trade_offer", target = b, statement = stmtA }, now(),
                { offer_id = offerId, ware = ware, qty = oQty, price = oPrice, dur = oDur })
        end

        -- Council 2: Supplier answers (trade_accept | trade_counter | trade_refuse)
        local whyB = { fname(a) .. " offered to buy " .. oQty .. " " .. ware .. " at " .. oPrice .. " Cr over " .. oDur .. " shipments" }
        local legalB = { { kind = "trade_accept", target = a }, { kind = "trade_counter", target = a }, { kind = "trade_refuse", target = a } }
        local sysB = "You sit on the trade council of " .. fname(b) .. ". " .. partnerB .. fname(a)
            .. " offers to buy " .. oQty .. " " .. ware .. " at " .. oPrice .. " Cr per unit across " .. oDur
            .. " shipments (total " .. (oQty * oPrice) .. " Cr; market reference " .. refPrice .. " Cr). Your station "
            .. tostring(g.have or "in your realm") .. " holds " .. stockCap .. " units; relations are "
            .. string.format("%.2f", relVal) .. ". Choose from the closed list ONLY and respond STRICT JSON: "
            .. '{"action":"trade_accept|trade_counter|trade_refuse","qty":<500-' .. stockCap .. '>,"price":<'
            .. minP .. '-' .. maxP .. '>,"dur":<2-8>,"reason":"<brief reason if refusing or countering>","statement":"<1-2 sentences>"}'

        ttCallCouncil(b, sysB, 180, function(objB)
            local actB = type(objB) == "table" and A.TradeTalksNormalizeAction(objB.action, { trade_accept = true, trade_counter = true, trade_refuse = true }) or ""
            local stmtB = ttCleanLine(type(objB) == "table" and objB.statement or "", 220)
            local reasonB = ttCleanLine(type(objB) == "table" and objB.reason or "", 120)
            if actB ~= "trade_accept" and actB ~= "trade_counter" and actB ~= "trade_refuse" then
                local r2 = A.TradeTalksRoll(offerId .. "|reply|" .. b .. "|" .. a)
                local ratio = oPrice / math.max(1, refPrice)
                local chance2 = math.max(15, math.min(90, math.floor(30 + relVal * 35 + (ratio - 0.8) * 50)))
                log("TRADE TALKS dice backstop (reply " .. b .. " -> " .. a .. "): roll " .. r2 .. " vs " .. chance2)
                actB = (r2 <= chance2) and "trade_accept" or "trade_refuse"
                if actB == "trade_refuse" and reasonB == "" then reasonB = "terms did not meet supplier floor" end
                if stmtB == "" then
                    stmtB = (actB == "trade_accept")
                        and (fname(b) .. " agrees to supply " .. ware .. " to " .. fname(a) .. ".")
                        or (fname(b) .. " declines " .. fname(a) .. "'s offer for " .. ware .. ".")
                end
            end

            if actB == "trade_accept" then
                local resNow = ttBuyerReserve(a, acct, g.amoney)
                if resNow < oQty * oPrice then
                    ttUpsert(offerId, a, b, { ware = ware, qty = oQty, price = oPrice, dur = oDur, state = "refused", reason = "buyer reserve short" })
                    if A.InfluenceSitting then
                        pcall(A.InfluenceSitting, b, whyB, legalB, { kind = "trade_refuse", target = a, statement = stmtB }, now(),
                            { offer_id = offerId, ware = ware, qty = oQty, price = oPrice, dur = oDur, reason = "buyer reserve short" })
                    end
                    sendDecision(false, 0, 0, 1, resNow, "")
                    return
                end
                ttUpsert(offerId, a, b, { ware = ware, qty = oQty, price = oPrice, dur = oDur, state = "signed", reason = "" })
                if A.InfluenceSitting then
                    pcall(A.InfluenceSitting, b, whyB, legalB, { kind = "trade_accept", target = a, statement = stmtB }, now(),
                        { offer_id = offerId, ware = ware, qty = oQty, price = oPrice, dur = oDur })
                end
                sendDecision(true, oQty, oPrice, oDur, resNow, stmtB)
                log("TRADE TALKS SIGNED (" .. a .. " <- " .. b .. "): " .. oQty .. " " .. ware .. " @ " .. oPrice .. " Cr / " .. oDur .. " tranches")
                return
            elseif actB == "trade_refuse" then
                if reasonB == "" then reasonB = "supplier council refused terms" end
                ttUpsert(offerId, a, b, { ware = ware, qty = oQty, price = oPrice, dur = oDur, state = "refused", reason = reasonB })
                if A.InfluenceSitting then
                    pcall(A.InfluenceSitting, b, whyB, legalB, { kind = "trade_refuse", target = a, statement = stmtB }, now(),
                        { offer_id = offerId, ware = ware, qty = oQty, price = oPrice, dur = oDur, reason = reasonB })
                end
                sendDecision(false, 0, 0, 1, buyerRes, stmtB)
                log("TRADE TALKS REFUSED (" .. b .. " -> " .. a .. "): " .. reasonB)
                return
            end

            -- One counter round: supplier countered, buyer decides trade_accept | trade_refuse
            local cQty = math.max(500, math.min(stockCap, math.floor(tonumber(objB.qty) or oQty)))
            local cPrice = math.max(minP, math.min(maxP, math.floor(tonumber(objB.price) or oPrice)))
            local cDur = math.max(2, math.min(8, math.floor(tonumber(objB.dur) or oDur)))
            if stmtB == "" then stmtB = fname(b) .. " counters at " .. cQty .. " " .. ware .. " for " .. cPrice .. " Cr per unit." end
            ttUpsert(offerId, a, b, { ware = ware, qty = cQty, price = cPrice, dur = cDur, state = "countered", reason = reasonB })
            if A.InfluenceSitting then
                pcall(A.InfluenceSitting, b, whyB, legalB, { kind = "trade_counter", target = a, statement = stmtB }, now(),
                    { offer_id = offerId, ware = ware, qty = cQty, price = cPrice, dur = cDur })
            end

            local resCounter = ttBuyerReserve(a, acct, g.amoney)
            local whyA2 = { fname(b) .. " countered our " .. ware .. " offer: " .. cQty .. " units at " .. cPrice .. " Cr over " .. cDur .. " shipments" }
            local legalA2 = { { kind = "trade_accept", target = b }, { kind = "trade_refuse", target = b } }
            if resCounter < cQty * cPrice then
                local whyShort = "buyer reserve short for counter-offer"
                ttUpsert(offerId, a, b, { ware = ware, qty = cQty, price = cPrice, dur = cDur, state = "refused", reason = whyShort })
                if A.InfluenceSitting then
                    pcall(A.InfluenceSitting, a, whyA2, legalA2,
                        { kind = "trade_refuse", target = b, statement = fname(a) .. " cannot meet that price from current reserves." }, now(),
                        { offer_id = offerId, ware = ware, qty = cQty, price = cPrice, dur = cDur, reason = whyShort })
                end
                sendDecision(false, 0, 0, 1, resCounter, "")
                return
            end

            local sysA2 = "You sit on the trade council of " .. fname(a) .. ". " .. fname(b)
                .. " countered your offer with " .. cQty .. " " .. ware .. " at " .. cPrice .. " Cr per unit over "
                .. cDur .. " shipments (total " .. (cQty * cPrice) .. " Cr; your reserve can cover " .. resCounter
                .. " Cr). This is the final counter-round. Choose from the closed list ONLY and respond STRICT JSON: "
                .. '{"action":"trade_accept|trade_refuse","reason":"<if refusing>","statement":"<1-2 sentences>"}'

            ttCallCouncil(a, sysA2, 160, function(objA2)
                local actA2 = type(objA2) == "table" and A.TradeTalksNormalizeAction(objA2.action, { trade_accept = true, trade_refuse = true }) or ""
                local stmtA2 = ttCleanLine(type(objA2) == "table" and objA2.statement or "", 220)
                local reasonA2 = ttCleanLine(type(objA2) == "table" and objA2.reason or "", 120)
                if actA2 ~= "trade_accept" and actA2 ~= "trade_refuse" then
                    local r3 = A.TradeTalksRoll(offerId .. "|counter|" .. a .. "|" .. b)
                    local chance3 = math.max(20, math.min(90, math.floor(35 + sev * 0.35 + relVal * 25)))
                    log("TRADE TALKS dice backstop (counter " .. a .. " -> " .. b .. "): roll " .. r3 .. " vs " .. chance3)
                    actA2 = (r3 <= chance3) and "trade_accept" or "trade_refuse"
                end
                local resFinal = ttBuyerReserve(a, acct, g.amoney)
                if actA2 == "trade_accept" and resFinal >= cQty * cPrice then
                    if stmtA2 == "" then stmtA2 = fname(a) .. " accepts " .. fname(b) .. "'s counter-offer for " .. ware .. "." end
                    ttUpsert(offerId, a, b, { ware = ware, qty = cQty, price = cPrice, dur = cDur, state = "signed", reason = "" })
                    if A.InfluenceSitting then
                        pcall(A.InfluenceSitting, a, whyA2, legalA2, { kind = "trade_accept", target = b, statement = stmtA2 }, now(),
                            { offer_id = offerId, ware = ware, qty = cQty, price = cPrice, dur = cDur })
                    end
                    sendDecision(true, cQty, cPrice, cDur, resFinal, stmtA2)
                    log("TRADE TALKS SIGNED ON COUNTER (" .. a .. " <- " .. b .. "): " .. cQty .. " " .. ware .. " @ " .. cPrice .. " Cr / " .. cDur .. " tranches")
                else
                    if reasonA2 == "" then reasonA2 = (resFinal < cQty * cPrice) and "buyer reserve short" or "counter-offer declined" end
                    if stmtA2 == "" then stmtA2 = fname(a) .. " declines " .. fname(b) .. "'s counter-offer." end
                    ttUpsert(offerId, a, b, { ware = ware, qty = cQty, price = cPrice, dur = cDur, state = "refused", reason = reasonA2 })
                    if A.InfluenceSitting then
                        pcall(A.InfluenceSitting, a, whyA2, legalA2, { kind = "trade_refuse", target = b, statement = stmtA2 }, now(),
                            { offer_id = offerId, ware = ware, qty = cQty, price = cPrice, dur = cDur, reason = reasonA2 })
                    end
                    sendDecision(false, 0, 0, 1, resFinal, stmtA2)
                    log("TRADE TALKS COUNTER REFUSED (" .. a .. " / " .. b .. "): " .. reasonA2)
                end
            end)
        end)
    end)
end

function A.TradeTalksOnTranche(q)
    if type(q) ~= "table" then return end
    A.TradeTalksEnsure()
    local T = A._tradeTalks
    local offerId = tostring(q.offer_id or "")
    local a, b = tostring(q.a or ""), tostring(q.b or "")
    if offerId == "" or a == "" or b == "" then return end
    local st = tostring(q.state or "")
    local row
    for i = #T.list, 1, -1 do
        local r = T.list[i]
        if tostring(r.id) == offerId and r.a == a and r.b == b then row = r; break end
    end
    if not row then
        row = ttUpsert(offerId, a, b, { ware = tostring(q.ware or ""), price = tonumber(q.price) or 0, state = "signed" })
    end
    if st == "tranche" or st == "closed" then
        local qty = math.floor(tonumber(q.qty) or 0)
        local price = math.floor(tonumber(q.price) or tonumber(row.price) or 0)
        local trIdx = math.floor(tonumber(q.tranche) or ((row.tranches or 0) + 1))
        local acct = tostring(q.acct)
        if qty <= 0 or (price <= 0 and acct ~= "engine") then return end
        local paidSet = T.paidSet
        local dk = offerId .. ":" .. tostring(trIdx)
        if paidSet[dk] then return end
        paidSet[dk] = true
        T.paidOrder[#T.paidOrder + 1] = dk
        local maxP = tonumber(A.TRADE_TALKS and A.TRADE_TALKS.maxPaid) or 64
        while #T.paidOrder > maxP do local old = table.remove(T.paidOrder, 1); paidSet[old] = nil end

        -- build 1007 (#185): acct=engine is the engine's own sale at docking (paid = qty x the trade's unit price, 0 when
        -- the engine gave no price); it is never replaced by the negotiated price, which would book money nobody paid
        local amt
        if acct == "engine" then
            amt = math.max(0, math.floor(tonumber(q.paid) or 0))
        elseif acct == "real" and tonumber(q.paid) and tonumber(q.paid) > 0 then
            amt = math.floor(tonumber(q.paid))
        else
            amt = qty * price
        end
        if A.TreasuryMove then
            A.TreasuryMove(a, b, amt, "trade pact " .. tostring(q.ware or row.ware or "goods"))
        end
        local rem = tonumber(q.rem)
        row.delivered = (tonumber(row.delivered) or 0) + qty
        row.paid = (tonumber(row.paid) or 0) + amt
        row.tranches = trIdx
        row.held = 0
        row.state = (st == "closed" or (rem ~= nil and rem <= 0)) and "closed" or "delivering"
        row.t = now()
        ttTouchSave()

        local dur = math.max(tonumber(row.dur) or 1, trIdx)
        if row.state == "closed" then
            A.TradeTalksUpdateBook(offerId, a, b, "closed - " .. row.delivered .. " " .. tostring(row.ware) .. " delivered, paid " .. row.paid .. " Cr")
        else
            A.TradeTalksUpdateBook(offerId, a, b, "delivering " .. trIdx .. "/" .. dur .. " - paid " .. row.paid .. " Cr")
        end

        if acct ~= "real" and acct ~= "engine" and AddUITriggeredEvent and A.TreasuryEntry then
            local entA = A.TreasuryEntry(a)
            local nextRes = math.max(0, math.floor(tonumber(entA and entA.r) or 0))
            pcall(function()
                AddUITriggeredEvent("ai_influence", "trade_reserve", { offer_id = offerId, a = a, b = b, reserve = nextRes })
            end)
        end
        log("TRADE TALKS PAID tranche #" .. trIdx .. " (" .. a .. " -> " .. b .. "): " .. qty .. " x " .. price .. " = " .. amt .. " Cr (" .. row.state .. ")")
    elseif st == "dispatched" or st == "loaded" then
        -- build 1007 (#185): a real freighter carries the tranche; nothing is paid until it delivers
        row.state = "delivering"
        row.t = now()
        ttTouchSave()
        local what = (st == "dispatched") and ("a freighter is carrying " .. (tonumber(q.qty) or 0) .. " " .. tostring(q.ware or row.ware or "goods"))
            or ("the freighter has loaded " .. (tonumber(q.qty) or 0) .. " " .. tostring(q.ware or row.ware or "goods"))
        A.TradeTalksUpdateBook(offerId, a, b, what)
        log("TRADE TALKS " .. st:upper() .. " (" .. a .. " / " .. b .. "): " .. what)
    elseif st == "failed" then
        row.reason = clean(q.reason or "the delivery failed"):sub(1, 120)
        row.t = now()
        ttTouchSave()
        A.TradeTalksUpdateBook(offerId, a, b, "a delivery failed - " .. row.reason)
        log("TRADE TALKS DELIVERY FAILED (" .. a .. " / " .. b .. "): " .. row.reason)
    elseif st == "held" then
        row.held = math.max(1, math.floor(tonumber(q.held) or ((row.held or 0) + 1)))
        row.reason = clean(q.reason or "buyer reserve short"):sub(1, 120)
        row.t = now()
        ttTouchSave()
        A.TradeTalksUpdateBook(offerId, a, b, "shipment held - " .. row.reason)
        log("TRADE TALKS HELD (" .. a .. " / " .. b .. "): " .. row.reason)
    elseif st == "broken" then
        row.state = "broken"
        row.reason = clean(q.reason or "buyer reserve short"):sub(1, 120)
        row.t = now()
        ttTouchSave()
        A.TradeTalksUpdateBook(offerId, a, b, "broken - " .. row.reason)
        log("TRADE TALKS BROKEN (" .. a .. " / " .. b .. "): " .. row.reason)
    end
end

function A.TradeTalksOnSanctionEnd(f1, f2)
    A.TradeTalksEnsure()
    local T = A._tradeTalks
    for i = #T.list, 1, -1 do
        local r = T.list[i]
        if (r.state == "signed" or r.state == "delivering" or r.state == "offered" or r.state == "countered")
            and ((r.a == f1 and r.b == f2) or (r.a == f2 and r.b == f1)) then
            r.state = "broken"
            r.reason = "ended by sanction"
            r.t = now()
            A.TradeTalksUpdateBook(r.id, r.a, r.b, "broken - ended by sanction")
            A.TradeTalksNews(r.a, r.b, "The " .. tostring(r.ware) .. " trade pact between " .. fname(r.a) .. " and " .. fname(r.b) .. " ended under sanctions.")
        end
    end
    ttTouchSave()
end

function A.TradeTalksView(fac)
    A.TradeTalksEnsure()
    local T = A._tradeTalks
    local out = {}
    local want = (fac ~= nil and tostring(fac) ~= "") and tostring(fac) or nil
    for i = #(T.list or {}), 1, -1 do
        local r = T.list[i]
        if type(r) == "table" and (not want or r.a == want or r.b == want) then
            local other = (want and r.a == want) and r.b or ((want and r.b == want) and r.a or r.b)
            out[#out + 1] = {
                with = other,
                a = r.a,
                b = r.b,
                ware = r.ware,
                qty = r.qty,
                price = r.price,
                dur = r.dur,
                state = r.state,
                delivered = r.delivered or 0,
                paid = r.paid or 0,
                reason = r.reason or "",
                d = r.d or 0,
            }
            if #out >= 8 then break end
        end
    end
    return out
end
A.RealmTradeTalks = A.TradeTalksView

-- CLAUDE SPEC-AISCRIPTS-1 (#185): receipts from order.aic.convoy.deliver - a real freighter's legs. Slice 1 records them (the
-- log line and a short per-deal history); the realm trade pact reads "delivered" when it moves off the teleported tranches.
A._convoys = A._convoys or {}
function A.ConvoyOnEvent(g)
    if type(g) ~= "table" then return false end
    local deal = tostring(g.deal or "")
    local rec = A._convoys[deal] or { events = {} }
    A._convoys[deal] = rec
    rec.events[#rec.events + 1] = { e = tostring(g.event or ""), qty = tonumber(g.qty), ship = g.ship, why = g.reason }
    while #rec.events > 12 do table.remove(rec.events, 1) end
    if g.event == "delivered" then rec.delivered = (rec.delivered or 0) + (tonumber(g.qty) or 0) end
    log("AIC CONVOY " .. tostring(g.event) .. " deal=" .. deal .. " ship=" .. tostring(g.ship) .. (g.qty and (" qty=" .. tostring(g.qty)) or "")
        .. (g.reason and (" reason=" .. tostring(g.reason)) or "") .. (g.at and (" at " .. tostring(g.at)) or ""))
    return true
end

if RegisterEvent then
    RegisterEvent("AIChat.convoy_event", function(_, params)
        local ok, err = pcall(A.ConvoyOnEvent, parse(params))
        if not ok then log("CONVOY EVENT ERROR: " .. tostring(err)) end
    end)
    RegisterEvent("AIChat.trade_tranche", function(_, params)
        local ok, err = pcall(A.TradeTalksOnTranche, parse(params))
        if not ok then log("TRADE TRANCHE ERROR: " .. tostring(err)) end
    end)
end

if A.GuardStore then A.GuardStore(TOKEN, save, A.EconHydrate) else A.EconHydrate() end   -- #781 never write before the read
log("aic_econ.lua loaded")
