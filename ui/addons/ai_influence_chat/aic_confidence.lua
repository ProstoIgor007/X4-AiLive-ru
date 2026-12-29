-- ============================================================================================
-- AI INFLUENCE - CONFIDENCE AND MORALE (#745)
--
-- Ken, 2026-10-24, after the Okinawa's captain answered an order he could not carry out ("racks empty") with "what
-- would you have me do instead?": "in the CAF ... don't come to me with problems, come to me with solutions ...
-- these are the problems and these are my solutions ... COAs ... some officers have a personality that's ... more
-- timid and more inclined to ask for more direction ... this could be a confidence thing ... a bar, 0 to 100. The
-- more you fail, the more your confidence goes down ... the higher your confidence is, the less likely you are to
-- ask for directions ... and will just formulate your own plan." Then: "all officers should have a confidence stat
-- ... it changes based on their career ... Also morale ... if you're getting absolutely pounded, your morale should
-- go down. And you should make decisions based on your confidence and your morale."
--
-- CONFIDENCE (0-100) is the career: a slow net of the officer's REAL record - orders carried through, operations
-- completed, decorations, promotions, ships lost, a board's finding. It starts from a stable temperament seeded by
-- who he is (some men are timid, some are not), then the record moves it. Gains slow near the top; a proud man falls
-- harder. MORALE (0-100) is the moment: it drops fast when his ships are hit and lost, and drifts back toward a
-- baseline his confidence sets. Under fire RIGHT NOW (hull, outnumbered) it is lower still - from the engine's facts.
--
-- The NUMBERS are code (deterministic: the floor model, GPT-OSS-120B, cannot keep a running tally). What they MEAN
-- for his conduct is told to him in plain bands; how he plays it is his. Every bad turn always gets COAs: the band
-- decides whether he asks you to choose, recommends one, or states his plan.
-- ============================================================================================

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][CONF] " .. tostring(m)) end end
local function hour() return (A.GameDay and A.GameDay()) or 0 end
local function clamp(v) v = tonumber(v) or 0; if v < 0 then return 0 elseif v > 100 then return 100 end return v end

A.CONF = { lo = 35, hi = 75, MAX = 300, KEEP_EV = 40, KEEP_HIST = 6, RECOVER = 4,
           ALONE = true }   -- SETTINGS (aic_tune.lua) #752: bold officers act on their own judgement
-- what moves them: { confidence, morale, what happened (his record, in words) }
A.CONF_EVENTS = {
    done       = { 2,   2,   "an order carried through" },
    shiplost   = { -4,  -12, "a ship under him lost" },
    ownhit     = { 0,   -8,  "his own ship badly hit" },
    complete   = { 4,   8,   "an operation completed" },
    phase      = { 1,   3,   "a phase of an operation done" },
    award      = { 4,   6,   "decorated" },
    commended  = { 5,   6,   "commended by his superior" },
    promoted   = { 5,   8,   "promoted" },
    exonerated = { 1,   3,   "cleared by a board of inquiry" },
    concern    = { -3,  -2,  "a board of inquiry noted concern" },
    reprimand  = { -8,  -6,  "reprimanded by a board of inquiry" },
    relief     = { -12, -10, "a board recommended his relief" },
    answered   = { 0,   2,   "a loss under his commander was answered for" },   -- CLAUDE 572 LOSS-ARC-1 beat 2 (aic_lossarc.lua)
    -- #751 Ken: "you're in a lot of battles and you don't lose a lot of men or ships, your confidence goes up"
    battlewon  = { 4,   8,   "a battle won with light losses" },
    battlecost = { 1,   -4,  "a battle won at heavy cost" },
    battlelost = { -6,  -10, "a battle lost" },
    -- #886/#887 S1 (Personnel Core v2 D-6, 4.9): what personnel acts cost him - a reduction by the Admiral's order, without a
    -- hearing, costs more than a court's; the peers and the chain around him feel it too (by order more than by a court)
    relieved_order     = { -10, -10, "relieved of his post by order" },
    reduced_order      = { -14, -12, "reduced in rank by order, without a hearing" },
    reduced_court      = { -10, -8,  "reduced in rank by a court" },
    reduced_summary    = { -8,  -6,  "reduced in rank at a summary hearing" },
    peer_reduced_order = { -2,  -4,  "saw a fellow officer reduced without a hearing" },
    peer_reduced_court = { 0,   -1,  "saw a fellow officer reduced by a court" },
    succession         = { 3,   4,   "took command when his captain was relieved" },
    barred             = { -4,  -6,  "barred from promotion and posting" },
    bar_lifted         = { 2,   4,   "his bar from promotion and posting lifted" },
    confined           = { -12, -15, "held under guard" },
    charged            = { -4,  -8,  "charged under the Code" },
    convicted          = { -10, -10, "convicted by a court" },
    acquitted          = { 2,   5,   "charged and cleared" },
}

-- pure: a stable temperament, 30..64, from who he is (the seed-derived token)
function A.ConfSeed(token)
    local s, t = 0, tostring(token or "")
    for i = 1, #t do s = (s * 31 + t:byte(i)) % 100003 end
    return 30 + (s % 35)
end

-- pure: a fresh entry
function A.ConfNew(token, now)
    local c = A.ConfSeed(token)
    return { c = c, m = 50 + math.floor((c - 50) * 0.3), t = now or 0, ev = {}, h = {} }
end

-- pure: morale's baseline - a confident man settles higher
function A.MoraleBase(c) return 50 + (clamp(c) - 50) * 0.4 end

-- pure: morale now (drifts back toward the baseline, RECOVER points a game hour)
function A.MoraleNow(e, now)
    if type(e) ~= "table" then return 50 end
    local m, base = clamp(e.m), A.MoraleBase(e.c)
    local dt = math.max(0, (tonumber(now) or 0) - (tonumber(e.t) or 0))
    if m < base then m = math.min(base, m + A.CONF.RECOVER * dt)
    elseif m > base then m = math.max(base, m - A.CONF.RECOVER * 0.5 * dt) end
    return math.floor(m + 0.5)
end

-- pure: the engine's facts of THIS moment lower it further (not stored - it is the fight he is in)
function A.MoraleUnderFire(m, hull, hostn, fleet, quietHull)
    local h, n, f = tonumber(hull), tonumber(hostn) or 0, tonumber(fleet) or 0
    local why = {}
    if h and h < 50 then
        m = m - 15
        why[#why + 1] = quietHull and "your ship has hull damage" or ("your hull is at " .. math.floor(h) .. "%")
    end
    if n > 0 and n > f + 1 then m = m - 10; why[#why + 1] = n .. " hostile ships against your " .. (f + 1) end
    return clamp(m), why
end

-- pure: apply one event of his record -> true when applied (an evidence id counts once)
function A.ConfApply(e, kind, ev, now)
    local d = A.CONF_EVENTS[kind]
    if type(e) ~= "table" or not d then return false end
    ev = tostring(ev or "")
    if ev ~= "" then
        for _, x in ipairs(e.ev) do if x == ev then return false end end
        table.insert(e.ev, ev)
        while #e.ev > A.CONF.KEEP_EV do table.remove(e.ev, 1) end
    end
    local c = clamp(e.c)
    local dc = d[1]
    if dc > 0 then dc = dc * (1 - c / 125) else dc = dc * (0.6 + c / 125) end   -- gains slow near the top; pride falls harder
    e.m = A.MoraleNow(e, now)
    e.c = clamp(c + dc)
    e.m = clamp(e.m + d[2])
    e.t = now or e.t
    table.insert(e.h, 1, d[3])
    while #e.h > A.CONF.KEEP_HIST do table.remove(e.h) end
    return true
end

function A.ConfBand(c)
    c = clamp(c)
    if c < A.CONF.lo then return "unsure" elseif c >= A.CONF.hi then return "bold" end
    return "steady"
end
function A.MoraleWord(m)
    m = clamp(m)
    if m < 25 then return "shaken" elseif m < 45 then return "strained" elseif m < 70 then return "steady" end
    return "high"
end

-- pure: who is speaking - a military officer or a civilian. From what the conversation already knows: his role (captain /
-- marine / manager / crew), a granted rank, ships under him, and what his ship is for (a trader's or miner's captain is a
-- civilian). #749 Ken: "civilians should not speak like this ... a COA is a military term".
function A.ConfVoice(ctx, rank)
    ctx = type(ctx) == "table" and ctx or {}
    local role, purpose = tostring(ctx.role or ctx.npc_role or ""), tostring(ctx.npc_purpose or "")
    if (rank and rank ~= "") or role == "marine" or (tonumber(ctx.fleetcmd) or 0) > 0 then return "military" end
    if role == "captain" and purpose ~= "trade" and purpose ~= "mine" then return "military" end
    return "civilian"
end

-- pure: what the band means when an order cannot be carried out as given. #749 Ken, on the first live answer ("Blocker:
-- ... COA 1 - ... Recommendation: COA 2 ... Do you approve?"): "it reads like a system message, it should sound way more
-- natural like the officer is speaking back". The SHAPE stays (the problem, the ways round it, which he would pick, the
-- question) - it is spoken, in his own words, with no headings, labels or jargon.
function A.ConfCoaRule(c, m, voice)
    local band = A.ConfBand(c)
    local civ = (voice == "civilian")
    local s = "IF AN ORDER CANNOT BE CARRIED OUT AS GIVEN, OR SOMETHING IS IN THE WAY: never bring only the problem - bring the way"
        .. " round it too. Say it as you would speak it" .. (civ and ", as the civilian you are" or " on the bridge") .. ": a few plain"
        .. " sentences in your own voice - no headings, no labels, no numbered lists, no brackets, and never words like"
        .. " 'blocker', 'COA' or 'course of action'. Say what is in the way, then the ways you see round it"
        .. (civ and " (\"I have another idea...\", \"what I could do instead is...\")" or " (\"I can...\", \"or we could...\")")
        .. ", each with what it costs in time or risk, then which you would choose."
        .. " Each way must be something your ships really can do, with ships and equipment you have actually been told about:"
        .. " fly somewhere; dock at a wharf, shipyard or equipment dock to resupply (that is how deployment racks are refilled);"
        .. " buy or sell at a station; escort, patrol, hold or attack; deploy what is in your racks; or hand it to another ship"
        .. " that the facts show has what it needs. Never invent transfers between ships, construction, carriers or times."
    if band == "unsure" then
        s = s .. " You are not sure of yourself: offer two ways, say which you lean towards, and ask which they would like."
    elseif band == "bold" then
        s = s .. " You trust your own judgement: say which way you will take (\"I'll ... unless you'd rather I didn't\") and mention"
            .. " the other in a few words. Never claim it is already under way - you act on their word."
    else
        s = s .. " Offer two or three ways, say which you would pick and why, and ask whether they agree"
            .. (civ and " (\"Shall I go ahead?\")." or " (\"Shall I?\", \"With your permission...\").")
    end
    m = tonumber(m) or 50
    if m < 35 then
        s = s .. " Your morale is low: you lean towards the safer way - breaking off, regrouping, repair - and you may say your crews need a rest."
    elseif m >= 75 then
        s = s .. " Your morale is high: you lean towards the bolder way."
    end
    return s
end

-- pure: the block his prompt carries. e = registry entry (or nil: a fresh temperament)
function A.ConfPromptBlock(e, now, token, hull, hostn, fleet, voice, quietHull)
    e = (type(e) == "table") and e or A.ConfNew(token, now)
    local c = math.floor(clamp(e.c) + 0.5)
    local m = A.MoraleNow(e, now)
    local mf, why = A.MoraleUnderFire(m, hull, hostn, fleet, quietHull or (A._confQuietHull == true))
    local hist = (#(e.h or {}) > 0) and (" - from your own record: " .. table.concat(e.h, "; ")) or " - your temperament; you have little record yet"
    return " YOUR CONFIDENCE: " .. c .. "/100 (" .. A.ConfBand(c) .. ")" .. hist .. "."
        .. " YOUR MORALE: " .. mf .. "/100 (" .. A.MoraleWord(mf) .. ")" .. ((#why > 0) and (" - right now " .. table.concat(why, ", ")) or "") .. "."
        .. " These are facts about you: let them shape how you speak and decide; never quote the numbers."
        .. " " .. A.ConfCoaRule(c, mf, voice)
end

-- ---------------------------------------------------------------- the registry (synchronous: every prompt path reads it)
local REG_TOKEN = "aic_conf_registry"
A.CONF_SCHEMA_V = 1
A._conf = A._conf
local pending, dirty, lastSave = {}, false, 0

function A.ConfEnsure(onReady)
    if A._conf ~= nil then if onReady then pcall(onReady) end return end
    if onReady then pending[#pending + 1] = onReady end
    if A._confLoading or not A.LoadCard then return end
    A._confLoading = true
    A.LoadCard(REG_TOKEN, function(card)
        A._confFutureV = nil
        local sv = type(card) == "table" and tonumber(card.sv) or nil
        if sv and sv > A.CONF_SCHEMA_V then
            A._confFutureV = sv
            log("confidence registry schema v" .. sv .. " > supported v" .. A.CONF_SCHEMA_V .. " - holding writes")
        elseif type(card) == "table" and type(card.conf) == "table" and sv == nil then
            log("confidence registry migrated schema v0 -> v" .. A.CONF_SCHEMA_V)
        end
        A._conf = (type(card) == "table" and type(card.conf) == "table") and card.conf or {}
        A._confLoading = nil
        local n = 0
        for _ in pairs(A._conf) do n = n + 1 end
        log("confidence registry hydrated entries=" .. n)
        local w = pending
        pending = {}
        for _, f in ipairs(w) do pcall(f) end
    end)
end

local function prune()
    local keys = {}
    for k, v in pairs(A._conf) do keys[#keys + 1] = { k = k, t = tonumber(v.t) or 0 } end
    if #keys <= A.CONF.MAX then return end
    table.sort(keys, function(a, b) return a.t < b.t end)
    for i = 1, #keys - A.CONF.MAX do A._conf[keys[i].k] = nil end
end

function A.ConfSave(force)
    if A._confFutureV then return end
    if not dirty and not force then return end
    local t = (GetCurRealTime and GetCurRealTime()) or 0
    if not force and t - lastSave < 20 then return end
    if not (A.StoreCard and A.NewCard and A._conf) then return end
    prune()
    local c = A.NewCard()
    c.sv = A.CONF_SCHEMA_V
    c.conf = A._conf
    A.StoreCard(REG_TOKEN, c)
    dirty, lastSave = false, t
end
if RegisterEvent then RegisterEvent("aic.http.update", function() pcall(A.ConfSave) end) end

-- the entry for a token (nil until the registry is loaded; a prompt then uses his temperament)
function A.ConfGet(token)
    if not token or token == "" then return nil end
    if A._conf == nil then A.ConfEnsure() return nil end
    return A._conf[tostring(token)]
end

-- live: one event of his record
function A.ConfEvent(token, kind, ev)
    -- #886/#887 S1 (EC17): an unknown kind is said, never dropped in silence
    if token and token ~= "" and not A.CONF_EVENTS[kind] then log("CONF unknown event kind " .. tostring(kind) .. " for " .. tostring(token) .. " - not applied") return end
    if not token or token == "" or not A.CONF_EVENTS[kind] then return end
    if A._conf == nil then A.ConfEnsure(function() A.ConfEvent(token, kind, ev) end) return end
    local now = hour()
    local e = A._conf[tostring(token)] or A.ConfNew(token, now)
    if A.ConfApply(e, kind, ev, now) then
        A._conf[tostring(token)] = e
        dirty = true
        log("CONF " .. tostring(token) .. " " .. kind .. " -> confidence " .. math.floor(e.c + 0.5) .. " (" .. A.ConfBand(e.c) .. "), morale " .. math.floor(e.m + 0.5))
    end
end

-- pure: the block for a seed (reports / AI officers carry a seed, not a token)
function A.ConfTokenOfSeed(seed)
    seed = tostring(seed or "")
    if seed == "" or seed == "nil" then return nil end
    return "npc" .. seed:gsub("%-", "m")
end
function A.ConfBlockFor(token, hull, hostn, fleet, voice, quietHull)
    if not token then return "" end
    return A.ConfPromptBlock(A.ConfGet(token), hour(), token, hull, hostn, fleet, voice, quietHull)
end

-- CLAUDE #215 (1134): the short form for crew without a commission (NCM and civilian pilots). Their rank prompt carried no
-- confidence or morale at all, while the comm rail showed it (live #213: rail MORALE STRAINED 35, she said morale was "solid").
-- The same facts the rail reads (RailConfidence), no COA rule.
function A.ConfFactsFor(token, hull, hostn, fleet, quietHull)
    if not token then return "" end
    local e = A.ConfGet(token) or A.ConfNew(token, hour())
    local c = math.floor(clamp(e.c) + 0.5)
    local mf, why = A.MoraleUnderFire(A.MoraleNow(e, hour()), hull, hostn, fleet, quietHull or (A._confQuietHull == true))
    mf = math.floor(mf + 0.5)
    return " YOUR CONFIDENCE: " .. c .. "/100 (" .. A.ConfBand(c) .. "). YOUR MORALE: " .. mf .. "/100 (" .. A.MoraleWord(mf) .. ")"
        .. ((#why > 0) and (" - right now " .. table.concat(why, ", ")) or "") .. "."
        .. " These are facts about you: let them colour how you speak; never quote the numbers, and never call your morale or"
        .. " your crew's better than it is."
end

-- #751 pure: how a named battle went for one side - the engine's kills and losses (aic_battles), nil if it took no part
function A.ConfBattleKind(b, fac)
    if type(b) ~= "table" then return nil end
    local k, l = tonumber((b.kill or {})[fac]) or 0, tonumber((b.lost or {})[fac]) or 0
    if k == 0 and l == 0 then return nil end
    if l > k then return "battlelost" end
    if k > l and l * 3 <= k then return "battlewon" end
    return "battlecost"
end
-- live: a named battle closed - every captain the engine credits in it (its aces, any faction) is moved by how it went
-- for his side. AI faction officers only while SETTINGS > tracking keeps AI careers on (#729).
function A.ConfOnBattle(b)
    if type(b) ~= "table" then return end
    local aiOff = A.TRACK_CFG and A.TRACK_CFG.ai == false
    -- #760 every commander who led in it, and every ace it credits (once each: the evidence id is the battle)
    local seen = {}
    local function move(fac, seed)
        local kind = A.ConfBattleKind(b, fac)
        local tok = A.ConfTokenOfSeed(seed)
        if kind and tok and not seen[tok] and not (aiOff and fac ~= "player") then
            seen[tok] = true
            A.ConfEvent(tok, kind, "battle:" .. tostring(b.id))
        end
    end
    for _, x in ipairs(b.aces or {}) do move(x.fac, x.seed) end
    for _, x in ipairs(b.cmdrs or {}) do move(x.fac, x.seed) end
end

-- live: the order lifecycle (aic_tracker order_end) - only the officers the Corps tracks (SETTINGS > tracking)
function A.ConfOnOrderEnd(p)
    if type(p) ~= "table" then return end
    local id, k = tostring(p.line or ""):match("step %d+ [%w_]+ to ([%w%-]+): (%u+)")
    if not k then return end
    local kind = (k == "FINISHED" or k == "COMPLETED") and "done" or ((k == "INVALIDATED") and "shiplost" or nil)
    if not kind then return end
    for _, o in ipairs(A._corpsOfficers or {}) do
        if o.id == p.cmdid and o.token then
            return A.ConfEvent(o.token, kind, "end:" .. tostring(p.cmdid) .. ":" .. tostring(id) .. ":" .. tostring(p.line):sub(1, 40))
        end
    end
end

-- live: his own reports (aic_reports) - losses, his own ship hit hard, phases, a completed operation
function A.ConfOnReport(p, token)
    if type(p) ~= "table" or not token then return end
    local kind = ({ loss = "shiplost", complete = "complete", phase = "phase" })[tostring(p.kind)]
    if tostring(p.kind) == "contact" and (tonumber(p.hull) or 100) < 50 then kind = "ownhit" end
    if not kind then return end
    A.ConfEvent(token, kind, tostring(p.kind) .. ":" .. tostring(p.sid or "") .. ":" .. tostring(p.detail or ""):sub(1, 30) .. ":" .. math.floor(hour()))
end

-- live: the COA rule for the officer on screen (the receipt rewrite)
function A.ConfCoaFor(token, ctx)
    if not token then return nil end
    local e = A.ConfGet(token) or A.ConfNew(token, hour())
    local m = A.MoraleUnderFire(A.MoraleNow(e, hour()), ctx and ctx.hull, ctx and ctx.hostn, ctx and ctx.fleetcmd)
    local re = A._rankRegistry and A._rankRegistry[tostring(token)]   -- SPEC-AUTH-01 s16: an entry recorded at entry counts while m_rankOnce is ON
    return A.ConfCoaRule(e.c, m, A.ConfVoice(ctx, (re and (not A.RankEntryUsable or A.RankEntryUsable(re))) and re.r or nil))
end
-- pure: what he has to build COAs from - his own ship (hold, racks), the ships under him, ships free to take
function A.CoaFacts(ctx)
    if type(ctx) ~= "table" then return nil end
    local parts = {}
    parts[#parts + 1] = "your ship " .. tostring(ctx.npc_ship or "?") .. ": hold [" .. tostring(ctx.cargo or "") .. "]"
        .. ", deployment racks [" .. A.RacksWords(ctx.myracks) .. "]"
    if ctx.fleet and ctx.fleet ~= "" then parts[#parts + 1] = "ships under you: " .. tostring(ctx.fleet):sub(1, 700) end
    if ctx.avail and ctx.avail ~= "" then parts[#parts + 1] = "ships free to take: " .. tostring(ctx.avail):sub(1, 300) end
    return table.concat(parts, ". ")
end
-- pure: "s,b,p" (MD myracks) -> words
function A.RacksWords(r)
    local s, b, p = tostring(r or ""):match("^(%d+),(%d+),(%d+)$")
    if not s then return "unknown" end
    if s == "0" and b == "0" and p == "0" then return "EMPTY - no satellites, nav beacons or resource probes" end
    return s .. " satellites, " .. b .. " nav beacons, " .. p .. " resource probes"
end

-- #750 pure: THE WAYS HE REALLY HAS, for the refusal the engine gave - computed, not imagined. Live #749 (gpt-oss-120b,
-- empty racks): spoken beautifully, and still "a transfer from a nearby carrier" and "a week or more" - none of it real.
-- The floor model follows a list it is handed; it does not follow a prohibition. Each way is a fact or a real order.
function A.CoaWays(bad, ctx)
    ctx = type(ctx) == "table" and ctx or {}
    local why = table.concat(bad or {}, " "):lower()
    local ways = {}
    if why:find("racks", 1, true) then
        local docks = {}
        for _, st in ipairs((A.AllStations and A.AllStations(ctx)) or {}) do
            local n = tostring(st.name or "")
            local l = n:lower()
            if (l:find("wharf", 1, true) or l:find("shipyard", 1, true) or l:find("equipment dock", 1, true)) and #docks < 2 then docks[#docks + 1] = n end
        end
        ways[#ways + 1] = "take the ship to " .. ((#docks > 0) and table.concat(docks, " or ") or "the nearest wharf, shipyard or equipment dock")
            .. " so satellites can be fitted to the racks, then come back and launch them (the flight there and back)"
        local have = {}
        for entry in tostring(ctx.fleet or ""):gmatch("[^;]+") do
            local id, n = entry:match("(%u%u%u%-%d%d%d)"), entry:match("racks=%[(%d+) satellites")
            if id and tonumber(n) and tonumber(n) > 0 then have[#have + 1] = id .. " (" .. n .. " aboard)" end
        end
        ways[#ways + 1] = (#have > 0) and ("give the job to a ship under you that carries satellites: " .. table.concat(have, ", "))
            or "(fact: no ship under you carries satellites - do not offer one)"
        local b = tostring(ctx.myracks or ""):match("^%d+,(%d+),%d+$")
        if tonumber(b) and tonumber(b) > 0 then ways[#ways + 1] = "launch a nav beacon instead - you carry " .. b end
    end
    return ways
end

-- #752 pure: the way a BOLD officer takes by himself, as a real order step - nil when no way is an order he can give
-- (Ken: "the higher your confidence is ... you will just formulate your own plan ... do shit on the fly").
-- Only a way the engine can execute and that cannot cost the player anything: flying his own ship to a dock.
function A.CoaAct(bad, ctx)
    local why = table.concat(bad or {}, " "):lower()
    if why:find("racks", 1, true) then
        for _, st in ipairs((A.AllStations and A.AllStations(ctx)) or {}) do
            local n = tostring(st.name or "")
            local l = n:lower()
            if l:find("wharf", 1, true) or l:find("shipyard", 1, true) or l:find("equipment dock", 1, true) then
                return { verb = "dock", target = n }, "you ordered your ship to dock at " .. n .. " so satellites can be fitted to the racks"
            end
        end
    end
    return nil
end
-- pure: is this officer bold enough to act on his own judgement right now? (confidence 75+, morale not shaken)
function A.ConfActsAlone(token)
    if A.CONF.ALONE == false then return false end   -- SETTINGS: OFF = every officer waits for an order
    local e = token and (A.ConfGet(token) or A.ConfNew(token, hour())) or nil
    if not e then return false end
    return A.ConfBand(e.c) == "bold" and A.MoraleNow(e, hour()) >= 25
end

-- live: the chat rail (aic_menu) - { c, band, m, word } for the NPC on screen
function A.RailConfidence(ctx)
    local tok = A.ResolveNpcToken and A.ResolveNpcToken(ctx)
    if not tok then return nil end
    local e = A.ConfGet(tok) or A.ConfNew(tok, hour())
    local m = A.MoraleUnderFire(A.MoraleNow(e, hour()), ctx and ctx.hull, ctx and ctx.hostn, ctx and ctx.fleetcmd)
    return { c = math.floor(clamp(e.c) + 0.5), band = A.ConfBand(e.c), m = math.floor(m + 0.5), word = A.MoraleWord(m) }
end

log("aic_confidence.lua loaded")
