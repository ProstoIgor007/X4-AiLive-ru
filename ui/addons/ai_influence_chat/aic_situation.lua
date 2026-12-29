-- aic_situation.lua - #912 C5a (SPEC-912 contract 9.1; SPEC-416 v2 5, the retrieval fabric's query): THE SITUATION OF A DECISION.
-- Ken ruled 2026-10-28: "retrieval next". One situation per compile, built by code from the mode's OWN facts - no LLM call: who
-- decides, where, what is happening, and the NAMES in it (factions, sectors, ships, people). The compiler builds it once before
-- rendering (CompileDecisionEnvironment) and the briefing record logs it (sit=[...]). C5a only builds and logs it: nothing selects
-- by it yet, so every prompt stays byte for byte as before (each mode's parity gate holds that). C5b onward retrieve by it, behind
-- the SETTINGS switch "Briefings chosen by the situation". Reconcile: Notion "SPEC-912 C5 - RECONCILE". Gate:
-- tools/situationgate_test.py. Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][SITUATION] " .. tostring(m)) end end

A.SITUATION = A.SITUATION or {}
local MAX = { factions = 12, sectors = 8, ships = 12, people = 6 }   -- C5b a newscast's war line + its developments' actors

-- C5b SETTINGS > OTHER > CONNECTION "Briefings chosen by the situation" (o_sitSelect): 0 OFF - every briefing as before, byte for
-- byte; 1 BY NAMES - a provider that selects keeps what the situation names and says what it left out (no LLM call). The third
-- value, BY NAMES AND MEANING (one cached embedding per changed situation), comes with C5e.
if A.SITUATION_SELECT == nil then A.SITUATION_SELECT = 1 end

local function trim(v) return (tostring(v or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
-- pure: an empty situation
function A.SituationNew(who, where, what)
    local s = { who = trim(who), where = trim(where), what = trim(what),
                factions = {}, sectors = {}, ships = {}, people = {}, context = {}, _seen = {} }
    return s
end
-- C5e producer fidelity: the query is not the bounded diagnostic preview. Keep supplied text whole.
local function scope(s, mode, owner, role)
    s.mode, s.owner, s.role = mode, trim(owner), trim(role)
    return s
end
local function context(s, label, value)
    value = trim(value)
    if value ~= "" then s.context[#s.context + 1] = label .. ": " .. value end
end
function A.SituationQuery(s)
    if type(s) ~= "table" then return "" end
    local parts = { "Mode: " .. trim(s.mode), "Actor: " .. trim(s.who), "Role: " .. trim(s.role),
        "Owner: " .. trim(s.owner), "Location: " .. trim(s.where), "Decision focus: " .. trim(s.what) }
    for _, line in ipairs(type(s.context) == "table" and s.context or {}) do parts[#parts + 1] = line end
    return table.concat(parts, "\n")
end
-- Existing briefing-record control only. Fixed-size hashes/counts prove the focus without cutting query input or logging it.
function A.SituationTrace(s, mode)
    if type(s) ~= "table" or not A.PromptHash or (tonumber(A.COMPILER and A.COMPILER.trace) or 0) <= 0 then return end
    local what, query = trim(s.what), A.SituationQuery(s)
    log("mode=" .. tostring(mode) .. " focus_bytes=" .. #what .. " focus_hash=" .. A.PromptHash(what)
        .. " query_bytes=" .. #query .. " query_hash=" .. A.PromptHash(query))
end

-- pure: add one name of a kind, once, within the kind's cap -> s
function A.SituationAdd(s, kind, v)
    v = trim(v)
    if v == "" or v == "nil" or type(s) ~= "table" or type(s[kind]) ~= "table" then return s end
    local k = kind .. ":" .. v:lower()
    if s._seen[k] or #s[kind] >= (MAX[kind] or 8) then return s end
    s._seen[k] = true
    s[kind][#s[kind] + 1] = v
    return s
end
-- pure: every ship idcode written in a text
function A.SituationShipsIn(s, text)
    for id in tostring(text or ""):gmatch("(%u%u%u%-%d%d%d)") do A.SituationAdd(s, "ships", id) end
    return s
end
-- pure: the one-line form the briefing record carries
function A.SituationLine(s)
    if type(s) ~= "table" then return "" end
    local function j(t) return table.concat(t, ",") end
    return "f:" .. j(s.factions) .. " s:" .. j(s.sectors) .. " ships:" .. j(s.ships) .. " p:" .. j(s.people)
end

-- ---------------------------------------------------------------- one builder per compiled mode (T is the mode's own turn)
A.SITUATION.conversation = function(T)
    local ctx = T.ctx or {}
    local s = scope(A.SituationNew(ctx.target or ctx.name, ctx.psector or ctx.sector, T.text),
        "conversation", ctx.npc_seed or ctx.seed or T.token, ctx.role or "interlocutor")
    A.SituationAdd(s, "factions", ctx.real_facid or ctx.faction_id)
    A.SituationAdd(s, "sectors", ctx.psector)
    A.SituationAdd(s, "sectors", ctx.sector)
    A.SituationShipsIn(s, T.text)
    A.SituationAdd(s, "people", ctx.target or ctx.name)
    return s
end
A.SITUATION.plans = function(T)
    local f = T.f or {}
    local s = scope(A.SituationNew(T.who or f.cmdr, f.sector, f.plan), "plans", f.cmdrseed or T.cmdid or f.cmdid, "commander")
    A.SituationAdd(s, "factions", "player")
    A.SituationAdd(s, "sectors", f.sector)
    A.SituationAdd(s, "ships", T.cmdid or f.cmdid)
    A.SituationShipsIn(s, f.plan)
    A.SituationShipsIn(s, f.roster)
    A.SituationAdd(s, "people", f.cmdr)
    return s
end
A.SITUATION.council = function(T)
    local pic = T.pic or {}
    local what = {}
    for _, r in ipairs(type(T.reasons) == "table" and T.reasons or {}) do what[#what + 1] = tostring(r) end
    local s = scope(A.SituationNew(T.fac, "", table.concat(what, "; ")), "council", T.fac, "faction council")
    A.SituationAdd(s, "factions", T.fac)
    for _, w in ipairs(type(pic.wars) == "table" and pic.wars or {}) do A.SituationAdd(s, "factions", w.enemy) end
    for _, a in ipairs(type(pic.allies) == "table" and pic.allies or {}) do A.SituationAdd(s, "factions", a) end
    return s
end
A.SITUATION.governor = function(T)
    local f = T.f or {}
    local s = scope(A.SituationNew(f.gov, f.sectors, (f.urgent and f.urgent ~= "") and f.urgent or "periodic review"),
        "governor", f.govseed or f.govid, "civilian governor")
    context(s, "Station (engine observation)", f.station)
    context(s, "Mandate (player instruction)", f.mandate)
    context(s, "Threats (engine observation)", f.hosttxt)
    context(s, "Hostile count (engine observation)", f.hostn)
    context(s, "Available idle ships (engine observation)", f.idle)
    context(s, "Ships in scope (engine observation)", f.n)
    context(s, "Request-only scope (engine observation)", f.reqonly)
    context(s, "Roster (engine observation)", f.roster)
    context(s, "Earlier reported outcomes (not proof of objectives)", f.outc)
    A.SituationShipsIn(s, f.hosttxt)
    A.SituationAdd(s, "factions", "player")
    for _, sec in ipairs(A.GovSectorList and A.GovSectorList(f.sectors) or {}) do A.SituationAdd(s, "sectors", sec) end
    A.SituationAdd(s, "ships", f.govid)
    A.SituationShipsIn(s, f.urgent)
    A.SituationShipsIn(s, f.roster)
    return s
end
A.SITUATION.news = function(T)
    local s = scope(A.SituationNew("the GNN anchor", "the galaxy", T.devs), "news", "", "news anchor")
    for fac in tostring(T.warline or ""):gmatch("(%a+) lost") do A.SituationAdd(s, "factions", fac) end
    -- C5b the cycle's own developments name the rest (their actors, their sectors) - never the snapshot it selects from
    for _, e in ipairs(type(T.fresh) == "table" and T.fresh or {}) do
        if type(e) == "table" then
            A.SituationAdd(s, "factions", e.a); A.SituationAdd(s, "factions", e.b); A.SituationAdd(s, "sectors", e.sec)
        end
    end
    return s
end
A.SITUATION.polevent = function(T)
    local s = scope(A.SituationNew("a political correspondent", "", tostring(T.vn or "") .. " under " .. tostring(T.sn or "")),
        "polevent", "", "political correspondent")
    A.SituationAdd(s, "factions", T.vn)
    A.SituationAdd(s, "factions", T.sn)
    return s
end
A.SITUATION.autonomy = function(T)
    local f = T.f or {}
    local s = scope(A.SituationNew(f.ship, f.sector, (tonumber(f.hostn) or 0) > 0 and (tostring(f.hostn) .. " hostile(s) here") or "his sector"),
        "autonomy", f.cmdid or T.token, "commander")
    context(s, "Officer identity (engine observation)", f.cmdrseed)
    context(s, "Own hull percent (engine observation)", f.hull)
    context(s, "Own fleet count (engine observation)", f.fleet)
    context(s, "Stance toward player (engine observation)", T.stance)
    context(s, "Armament (engine observation)", f.armament)
    context(s, "Roster (engine observation)", f.roster)
    context(s, "Earlier reported outcomes (not proof of objectives)", f.outc)
    context(s, "Outcome ages (reported history)", f.outage)
    context(s, "Known contacts (faction observations, may be old)", f.known)
    A.SituationAdd(s, "factions", f.faction)
    A.SituationAdd(s, "sectors", f.sector)
    A.SituationAdd(s, "ships", f.cmdid)
    A.SituationShipsIn(s, f.known)
    return s
end

-- ---------------------------------------------------------------- C5b selection by names
-- pure: the snapshot's war fronts ("a~b=war;c~d=hostile" from MD, or "a~b,c~d") kept where the situation names a side; the rest
-- become one line that says how many were left out and who most of them involve. -> line, kept, left out (a list), or nil when
-- there is nothing to select by (no faction named) or nothing to leave out - the snapshot then goes whole, as before.
function A.SnapshotHotSelect(hot, s)
    hot = tostring(hot or "")
    if hot == "" or type(s) ~= "table" or type(s.factions) ~= "table" or #s.factions == 0 then return nil end
    local sep = hot:find(";", 1, true) and ";" or ","
    local want = {}
    for _, f in ipairs(s.factions) do want[tostring(f):lower()] = true end
    local kept, left, cnt = {}, {}, {}
    for it in (hot .. sep):gmatch("(.-)" .. sep) do
        if it ~= "" then
            local a, b = (it:match("^([^=]+)") or it):match("^%s*([^~]+)~([^~]-)%s*$")
            if a and not (want[a:lower()] or want[b:lower()]) then
                left[#left + 1] = it
                cnt[a] = (cnt[a] or 0) + 1
                cnt[b] = (cnt[b] or 0) + 1
            else
                kept[#kept + 1] = it   -- named, or unreadable (kept as written)
            end
        end
    end
    if #left == 0 then return nil end
    local top = {}
    for f, k in pairs(cnt) do top[#top + 1] = { f = f, k = k } end
    table.sort(top, function(x, y) if x.k ~= y.k then return x.k > y.k end return x.f < y.f end)
    local names = {}
    for i = 1, math.min(3, #top) do names[i] = top[i].f end
    local who = (#names >= 2) and (table.concat(names, ", ", 1, #names - 1) .. " and " .. names[#names]) or (names[1] or "")
    local line = table.concat(kept, sep) .. ((#kept > 0) and "; " or "") .. "and " .. #left .. " other standing hostilit"
        .. ((#left == 1) and "y" or "ies") .. " this cycle's news does not touch, most of them involving " .. who
    return line, #kept, left
end

-- #912 C5f-0 (SPEC-416 v2 s6 Tier 0 / Tier 1 - measured before anything is cut). Live, the council's legal moves are about 45% of
-- each council prompt (4,822 / 3,308 / 4,218 characters in the last three), and the record gave only their size. This names what
-- they spend: how many moves and of what kind; the characters in the move line itself (its exact JSON and words) and in each kind
-- of detail (YOUR REASONS / CASUS BELLI, THEIR TERMS, THE FRONT, THEIR WORDS); and how many moves, and characters, are about a
-- faction the situation names. The briefing record only - the prompt is untouched (councilgate's parity holds). C5f-1 is decided
-- from these numbers and shown to Ken first: any trim must never hide a reason that bears on a move the council may choose.
local MOVE_DETAIL = { { " - YOUR REASONS: ", "reasons" }, { " - YOUR CASUS BELLI: ", "reasons" }, { " - THEIR TERMS: ", "terms" },
    { " - THE FRONT: ", "fronts" }, { " - THEIR WORDS ", "words" } }
-- pure: lines (the exact move lines, one per legal move, in order), legal (the moves), sit (the situation) -> the measure
function A.CouncilMovesMeasure(lines, legal, sit)
    local m = { n = 0, base = 0, reasons = 0, terms = 0, fronts = 0, words = 0, kinds = {}, named = 0, namedChars = 0 }
    local named = {}
    for _, f in ipairs((type(sit) == "table" and type(sit.factions) == "table") and sit.factions or {}) do named[tostring(f):lower()] = true end
    for i, l in ipairs(type(lines) == "table" and lines or {}) do
        l = tostring(l)
        m.n = m.n + 1
        local a = (type(legal) == "table" and type(legal[i]) == "table") and legal[i] or nil
        local kind = (a and a.kind) or l:match('"action":"([%w_]+)"') or "?"
        m.kinds[kind] = (m.kinds[kind] or 0) + 1
        local cuts = {}
        for _, d in ipairs(MOVE_DETAIL) do
            local p = l:find(d[1], 1, true)
            if p then cuts[#cuts + 1] = { p = p, k = d[2] } end
        end
        table.sort(cuts, function(x, y) return x.p < y.p end)
        m.base = m.base + ((cuts[1] and cuts[1].p or (#l + 1)) - 1)
        for j, c in ipairs(cuts) do m[c.k] = m[c.k] + (((cuts[j + 1] and cuts[j + 1].p) or (#l + 1)) - c.p) end
        local tgt = a and tostring(a.target or ""):lower() or ""
        if tgt ~= "" and named[tgt] then m.named, m.namedChars = m.named + 1, m.namedChars + #l end
    end
    return m
end
-- council.moves' render calls it (aic_strategy.lua): the measure goes into the briefing record, nothing else
function A.CouncilMovesWhy(T)
    local ev = A.PromptWhy and A.PromptWhy("council.moves")
    if not ev or type(T) ~= "table" then return nil end
    local m = A.CouncilMovesMeasure(T.lines, T.legal, T.situation)
    local ks = {}
    for k, n in pairs(m.kinds) do ks[#ks + 1] = k .. "=" .. n end
    table.sort(ks)
    ev.inc[#ev.inc + 1] = "moves:" .. m.n
    ev.inc[#ev.inc + 1] = "line:" .. m.base
    ev.inc[#ev.inc + 1] = "reasons:" .. m.reasons
    ev.inc[#ev.inc + 1] = "terms:" .. m.terms
    ev.inc[#ev.inc + 1] = "fronts:" .. m.fronts
    ev.inc[#ev.inc + 1] = "words:" .. m.words
    ev.inc[#ev.inc + 1] = "named:" .. m.named .. "/" .. m.namedChars
    ev.inc[#ev.inc + 1] = "kinds:" .. table.concat(ks, ",")
    return m
end

-- #912 C5d-0 (measured before any selection by relevance). A council reads the top 5 rows of its realm's intel ledger, ranked by
-- how the report came (a turned officer and the commander's own words first) and its age (StratIntelBlock, #716 #883); nothing
-- asks whether a row is about a realm the decision concerns. This records, for the briefing record only, which rows went in and
-- which were left out, and for each whether it is about a faction the situation names - the count C5d-1 is decided from
-- (named rows crowded out of the 5). Whole-report packing supplies actual included indices when present.
function A.CouncilIntelWhy(rows, sit)
    local ev = A.PromptWhy and A.PromptWhy("council.intel")
    if not ev or type(rows) ~= "table" then return nil end
    local named = {}
    for _, f in ipairs((type(sit) == "table" and type(sit.factions) == "table") and sit.factions or {}) do named[tostring(f):lower()] = true end
    local kept, keptN, left, leftN = 0, 0, 0, 0
    -- CODEX C5: a ranked candidate may be withheld whole by the briefing budget.
    local pack = type(rows._whole) == "table" and rows._whole or nil
    if pack and (type(pack.included) ~= "table" or type(pack.reason) ~= "table") then pack = nil end
    for i, e in ipairs(rows) do
        local about = tostring(type(e) == "table" and e.src or "?")
        local isN = named[about:lower()] == true
        if (pack and pack.included[i] == true) or (not pack and i <= 5) then
            kept = kept + 1
            if isN then keptN = keptN + 1 end
        else
            left = left + 1
            if isN then leftN = leftN + 1 end
            ev.skip[#ev.skip + 1] = "about " .. about .. (isN and " (named by the situation)" or "") .. " - "
                .. ((pack and pack.reason[i]) or "not among the 5")
        end
    end
    ev.inc[#ev.inc + 1] = "kept:" .. kept .. " named:" .. keptN .. " left:" .. left .. " named-left:" .. leftN
    return { kept = kept, keptN = keptN, left = left, leftN = leftN }
end

-- #912 C5c-0 (measured before memories are given to governors and AI commanders). Neither prompt carries a memory of its own today:
-- a governor's card holds his own reports to the player (aic_governor.lua writes them), an AI commander's card holds what the
-- player said to him. This counts, once a game hour per character, how many memories his card holds and how many name something
-- in the decision's situation (its sector, its faction, the ships in play) - free: one card read, no recall call, no embedding.
-- The log only (MEMORY-0 ...); the prompts are untouched. C5c-1 is decided from these numbers.
A._memProbeAt = A._memProbeAt or {}
-- pure: the card's facts and the situation's names -> how many facts, how many name one of them
function A.MemoryProbeCount(card, names)
    local facts = (type(card) == "table" and type(card.facts) == "table") and card.facts or {}
    local low = {}
    for _, n in ipairs(type(names) == "table" and names or {}) do
        n = tostring(n or ""):lower()
        if #n >= 3 then low[#low + 1] = n end
    end
    local hit = 0
    for _, f in ipairs(facts) do
        local t = tostring(type(f) == "table" and f.t or ""):lower()
        for _, n in ipairs(low) do if t:find(n, 1, true) then hit = hit + 1 break end end
    end
    return #facts, hit
end
function A.MemoryProbe(mode, seed, who, names)
    seed = tostring(seed or "")
    if seed == "" or seed == "nil" or not A.LoadCard then return end
    local tok = "npc" .. seed:gsub("%-", "m")
    local hour = (A.GameDay and A.GameDay()) or 0
    if A._memProbeAt[tok] == hour then return end
    A._memProbeAt[tok] = hour
    A.LoadCard(tok, function(card)
        local n, hit = A.MemoryProbeCount(card, names)
        log("MEMORY-0 " .. tostring(mode) .. " " .. tostring(who) .. ": " .. n .. " memories on his card, " .. hit .. " naming this situation ("
            .. table.concat(type(names) == "table" and names or {}, ", "):sub(1, 120) .. ")")
    end)
end

local n = 0
for _ in pairs(A.SITUATION) do n = n + 1 end
log("aic_situation.lua loaded (" .. n .. " modes)")
