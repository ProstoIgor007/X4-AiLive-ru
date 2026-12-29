-- aic_spydecide.lua - #882 slice B (SPEC-882): AI factions DECIDE to spy. Nothing automatic.
--
-- Ken 2026-10-26: "the other NPC factions should DECIDE to attempt to turn officers or conduct espionage. If it happens
-- automatically, a faction that would other wise NOT choose to conduct espionage against someone would have no choice. This
-- needs to be a ticker where they weigh the consequences and make the decision to do this or not to do this." K-1: motives "as
-- realistic as possible, as in trust errodes, politics seem off, not being met as an economical power".
--
-- The council pattern (aic_strategy.lua): MOTIVES grounded in facts build a pressure per pair; the dice decide WHETHER a faction
-- sits; at the sitting its head of intelligence (the LLM) chooses from a closed menu - PLACE an agent with orders and a term,
-- TASK one, RECALL one, TURN a named officer, or NOTHING (a real answer; logged with its reason). Code validates, re-checks the
-- world when the answer arrives and executes; the existing contests (aic_spycraft) decide success. If the model is down, nothing
-- is placed: no code ever picks for a faction. Every agent carries its orders and its term; an agent whose term is up stops
-- working and waits for its owner to renew or recall him (a chosen term ends at home 12 h after it is up).
-- Design: Notion "SPEC-882 slice B - factions DECIDE to spy (design v2)". Runs inside the AI espionage pass (aic_aiespionage.lua).

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(m) if DebugError then DebugError("[AICHAT][SPYDEC] " .. tostring(m)) end end

A.SPYDEC_CFG = {
    gap = 900, jitter = 900,            -- one sitting galaxy-wide per 15-30 min of game time (its own slot; councils keep theirs)
    spacingH = 6, nothingH = 24,        -- a faction's next sitting: 6 h after a decision, 24 h after it chose to do nothing
    thresh = 60, placeMin = 10,         -- pressure that always sits; pressure a target needs to be offered at all
    decay = 0.8, addCap = 15,           -- pressure: p = p * decay^hours + min(addCap, motive weights) (the council's shape)
    tokens = 700, minReason = 12, maxTargets = 6, maxTurn = 2,
    hours = { 24, 48, 96, 168 }, defHours = 48, overH = 12,
    ownerMax = 2, playerReadH = 6, failMax = 3, failCoolH = 6, allyTargets = false,
    pairsPerOwner = 6, logMax = 12, burnH = 168, busyMax = 600,
}
-- motives that only AMPLIFY a real grievance - on their own they are no reason to spy (else every pair in the galaxy, or every
-- faction with a bigger neighbour, would carry pressure)
local AMP = { blind = true, navy = true }
A.SPY_AMPLIFIERS = AMP
local CFG = A.SPYDEC_CFG
-- CLAUDE AGENT-WAYS PASSIVE-GALAXY (2), Ken 2026-11-08: SETTINGS POLITICAL > ESPIONAGE "How restless the galaxy is" - how long a
-- head of intelligence who chose NOTHING waits before sitting again: CALM 24 h / ACTIVE* 12 h / VOLATILE 6 h (was always 24)
A.GALAXY = A.GALAXY or {}
if A.GALAXY.restless == nil then A.GALAXY.restless = 2 end
A.GALAXY_REST_H = { 24, 12, 6 }
function A.GalaxyRestHours() return A.GALAXY_REST_H[tonumber(A.GALAXY.restless) or 2] or CFG.nothingH end
-- END CLAUDE AGENT-WAYS PASSIVE-GALAXY (2)
local BOOK = "aic_spy_book"
local RELBOOK = "aic_spy_rel"
local NOSPY = { player = true, xenon = true, khaak = true }
local NOTARGET = { xenon = true, khaak = true }
local DOMS = { "military", "political", "economic" }

local function nm(f)
    if f == "player" then return "the commander" end
    return tostring((A.FactionName and A.FactionName(f)) or f)
end
local function num(v) return tonumber(v) end

-- ==================================================================== the book (its own card; read once, kept in memory)
-- "bv", never "v": the card codec stamps v = 3 on every card it encodes and reads v as its own schema version
function A.SpyBookNorm(b)
    b = type(b) == "table" and b or {}
    b.bv = 1
    for _, k in ipairs({ "p", "rel", "lost", "caught", "last", "fail", "home", "skip", "holds" }) do b[k] = type(b[k]) == "table" and b[k] or {} end
    b.log = type(b.log) == "table" and b.log or {}
    return b
end
function A.SpyBookEnsure()
    if type(A._spyBook) == "table" then return A._spyBook end
    if A._spyBookLoading or not A.LoadCard then return nil end
    A._spyBookLoading = true
    A.LoadCard(BOOK, function(card)
        local b = A.SpyBookNorm(type(card) == "table" and card.book or nil)
        -- the relation baselines (M2, "trust erodes") live on their own card: one per candidate pair, too many for the book
        A.LoadCard(RELBOOK, function(rc)
            A._spyBookLoading = nil
            b.rel = A.SpyRelUnpack(type(rc) == "table" and rc.rel or nil)
            A._spyBook = b
            for _, f in ipairs(A._spyPend or {}) do pcall(f, A._spyBook) end   -- what happened before the book was read
            A._spyPend = nil
            log("book read: " .. (function() local n = 0 for _ in pairs(b.p) do n = n + 1 end return n end)() .. " pair(s) under pressure")
        end)
    end)
    return nil
end
function A.SpyBookSave()
    local b = A._spyBook
    if type(b) ~= "table" or not (A.StoreCard and A.NewCard) then return end
    local rel = b.rel
    b.rel = nil   -- encoded synchronously: the book card never carries the baselines
    local c = A.NewCard()
    c.book = b
    pcall(A.StoreCard, BOOK, c)
    b.rel = rel
    if A._spyRelDirty then
        A._spyRelDirty = nil
        local rc = A.NewCard()
        rc.rel = A.SpyRelPack(rel)
        pcall(A.StoreCard, RELBOOK, rc)
    end
end
-- live: run fn(book) now, or once the book has been read
local function withBook(fn)
    if type(A._spyBook) == "table" then fn(A._spyBook); return end
    A._spyPend = A._spyPend or {}
    if #A._spyPend < 32 then A._spyPend[#A._spyPend + 1] = fn end
    A.SpyBookEnsure()
end

-- the relation sample of a pair (the M2 baseline): stored as "r|h|band" - the book's largest table, kept small
local function relGet(book, key)
    local s = book.rel[key]
    if type(s) ~= "string" then return nil end
    local r, h, b = s:match("^([^|]+)|([^|]+)|([^|]*)$")
    if not tonumber(r) then return nil end
    return { r = tonumber(r), h = tonumber(h), b = tonumber(b) }
end
local function relPut(book, key, r, h, b) book.rel[key] = string.format("%.3f|%d|%d", tonumber(r) or 0, tonumber(h) or 0, tonumber(b) or 2) end
A.SpyRelGet = relGet
-- pure: the baselines as STORED - one string per owner ("target=r*1000,hour,band;...") instead of one entry per pair
function A.SpyRelPack(rel)
    local by = {}
    for key, s in pairs(type(rel) == "table" and rel or {}) do
        local o, t = tostring(key):match("^([^>]+)>(.+)$")
        local r, h, b = tostring(s):match("^([^|]+)|([^|]+)|([^|]*)$")
        if o and tonumber(r) then
            by[o] = by[o] or {}
            by[o][#by[o] + 1] = t .. "=" .. math.floor(tonumber(r) * 1000 + 0.5) .. "," .. (tonumber(h) or 0) .. "," .. (tonumber(b) or 2)
        end
    end
    local out = {}
    for o, list in pairs(by) do table.sort(list); out[o] = table.concat(list, ";") end
    return out
end
function A.SpyRelUnpack(packed)
    local rel = {}
    for o, s in pairs(type(packed) == "table" and packed or {}) do
        for t, r, h, b in tostring(s):gmatch("([^;=]+)=(%-?%d+),(%-?%d+),(%-?%d+)") do
            rel[o .. ">" .. t] = string.format("%.3f|%d|%d", tonumber(r) / 1000, tonumber(h), tonumber(b))
        end
    end
    return rel
end

-- pure: one-off pressure on a pair (an agent caught, a band dropped), capped
function A.SpyBump(book, key, n)
    book.p[key] = math.min(100, (tonumber(book.p[key]) or 0) + (tonumber(n) or 0))
end
-- live: an agent was exposed. owner lost one inside host; host caught one of owner's. Both remember (M8) and both take pressure.
-- owner "player" = the player's own agent, caught by an AI host (only the host's side applies).
function A.SpyBurnNote(owner, host, name, day)
    owner, host = tostring(owner or ""), tostring(host or "")
    if owner == "" or host == "" or owner == host then return end
    day = tonumber(day) or (A.GameDay and A.GameDay()) or 0
    withBook(function(book)
        if owner ~= "player" then
            book.lost[owner .. ">" .. host] = { h = day, nm = name and tostring(name):sub(1, 40) or nil }
            A.SpyBump(book, owner .. ">" .. host, 30)
        end
        if host ~= "player" then
            book.caught[host .. ">" .. owner] = { h = day }
            A.SpyBump(book, host .. ">" .. owner, 20)
        end
        A.SpyBookSave()
    end)
end

-- ==================================================================== facts
-- pure: the relation as the game shows it (-30..+30, logarithmic: UI = 10 * log10(1000 * |r|)) and its band
function A.SpyRelUI(r)
    r = tonumber(r) or 0
    if math.abs(r) < 0.001 then return 0 end
    local v = 10 * math.log10(1000 * math.abs(r))
    return (r < 0 and -1 or 1) * math.floor(v + 0.5)
end
function A.SpyBand(r)
    local R = A.REL or { ALLY = 0.5, FRIEND = 0.01, ENEMY = -0.01, WAR = -0.1 }
    r = tonumber(r) or 0
    if r >= R.ALLY then return 4, "allied" elseif r >= R.FRIEND then return 3, "friendly"
    elseif r > R.ENEMY then return 2, "neutral" elseif r > R.WAR then return 1, "hostile" end
    return 0, "at war"
end
-- pure: owner's relation with target (the census picture; the player through relp)
function A.SpyRelOf(ctx, o, t)
    local pic = ctx.strat and ctx.strat[o]
    if not pic then return nil end
    if t == "player" then return tonumber(pic.relp) end
    return pic.rels and tonumber(pic.rels[t]) or nil
end
-- pure: is target an ally the rule keeps off-limits (engine ally, or a sworn vassal link)
function A.SpyIsAlly(ctx, o, t)
    local r = A.SpyRelOf(ctx, o, t)
    if r and r >= ((A.REL and A.REL.ALLY) or 0.5) then return true end
    local v = ctx.vassals or {}
    if type(v[o]) == "table" and v[o].s == t then return true end
    if type(v[t]) == "table" and v[t].s == o then return true end
    return false
end
local function hotBucket(hot, o, t)
    for a, b, bucket in tostring(hot or ""):gmatch("([%w_]+)~([%w_]+)=(%a+);") do
        if (a == o and b == t) or (a == t and b == o) then return bucket end
    end
    return nil
end
local function offerAge(o, now)   -- hours since a council offer (old saves stored a bare time)
    if type(o) == "number" then o = { t = o } end
    if type(o) ~= "table" or not tonumber(o.t) then return nil end
    return math.floor((now - tonumber(o.t)) / 3600)
end

-- pure: the motives behind owner o considering espionage against target t -> { {k, w, text} }, heaviest first.
-- Every line is a fact the owner itself can know; the weights are never shown.
function A.SpyMotives(ctx, book, o, t, day)
    local out = {}
    local function add(k, w, text) out[#out + 1] = { k = k, w = w, text = text } end
    local po, pt = ctx.strat[o], ctx.strat[t]
    local T = nm(t)
    -- M1 open hostility (the engine's own buckets)
    local hb = hotBucket(ctx.hot, o, t)
    if hb == "war" then add("war", 6, "We are at war with " .. T .. ": our warships and theirs fight on sight.")
    elseif hb == "hostile" then add("hostile", 4, T .. " is hostile to us.") end
    -- M2 trust erodes (a baseline sample, refreshed every 48 h)
    local key = o .. ">" .. t
    local r = A.SpyRelOf(ctx, o, t)
    local s = relGet(book, key)
    if r and s and tonumber(s.r) then
        local drop = tonumber(s.r) - r
        local hrs = day - (tonumber(s.h) or day)
        if drop >= 0.02 and hrs >= 6 then
            local _, b0 = A.SpyBand(s.r)
            local _, b1 = A.SpyBand(r)
            add("trust", math.min(5, 1 + math.floor(drop / 0.05)), "Relations with " .. T .. " have fallen from " .. A.SpyRelUI(s.r) .. " (" .. b0 .. ") to "
                .. A.SpyRelUI(r) .. " (" .. b1 .. ") over the last " .. hrs .. " hours.")
        end
    end
    -- M3 politics feel off: the target is friendly with someone we are at war with (public diplomacy)
    if pt and po and t ~= "player" then
        local ids = {}
        for e in pairs(pt.rels or {}) do ids[#ids + 1] = e end
        table.sort(ids)
        local R = A.REL or { FRIEND = 0.01, WAR = -0.1 }
        for _, e in ipairs(ids) do
            if e ~= o and e ~= t and not NOTARGET[e] and (tonumber(pt.rels[e]) or 0) >= R.FRIEND and tonumber(po.rels and po.rels[e]) and po.rels[e] <= R.WAR then
                add("politics", 3, T .. " is on friendly terms with " .. nm(e) .. ", with whom we are at war.")
                break
            end
        end
    end
    -- M5 snubbed: OUR own offer to them, delivered (not still travelling), a day old and not taken up
    local st, now = ctx.st or {}, ctx.now or 0
    local pend = type(st.pend) == "table" and st.pend or {}
    local ttlH = math.floor((A.STRAT_OFFER_TTL or 86400) / 3600)
    local al = st.alliance and st.alliance[o] and st.alliance[o][t]
    local ag = al and not pend["alliance|" .. o .. "|" .. t] and offerAge(al, now)
    if ag and ag >= ttlH and ag <= 72 then add("snub", 4, "We offered " .. T .. " an alliance " .. ag .. " hours ago; it was not taken up.") end
    local pc = st.peace and st.peace[o] and st.peace[o][t]
    local pg = pc and not pend["peace|" .. o .. "|" .. t] and offerAge(pc, now)
    if pg and pg >= ttlH and pg <= 72 then add("snub", 4, "We put terms of peace to " .. T .. " " .. pg .. " hours ago; they went unanswered.") end
    -- M6 not met as an economic power: their stations inside our sectors
    local fst = po and po.fst and tonumber(po.fst[t])
    if fst and fst >= 1 then add("presence", (fst >= 6) and 3 or 2, T .. " keeps " .. fst .. " station" .. ((fst == 1) and "" or "s") .. " inside our sectors.") end
    -- M7 fear: their ultimatum or war goal against us (still standing), a navy far larger than ours
    local ultPend = pend["ult|" .. t .. "|" .. o]   -- still on its way by envoy: we have not received it
    local ul = not ultPend and st.ult and st.ult[t] and st.ult[t][o]
    local ua = ul and offerAge(ul, now)
    if ua and ua <= ttlH then add("fear", 6, T .. " has delivered an ultimatum to us.") end
    local gl = not ultPend and st.goals and st.goals[t] and st.goals[t][o]
    local ga = type(gl) == "table" and offerAge(gl, now)
    -- a war goal is known to us once its ultimatum was delivered, or once the war it was named for is on
    if ga and ga <= 72 and gl.sector and ((ua and ua <= ttlH) or hb == "war") then add("fear", 6, T .. " has named " .. tostring(gl.sector) .. " its war goal against us.") end
    if pt and po and tonumber(pt.fc) and tonumber(po.fc) and pt.fc >= 1.5 * math.max(1, po.fc) and (r or 0) < ((A.REL and A.REL.FRIEND) or 0.01) then
        add("navy", 2, T .. "'s navy is far larger than ours.")   -- an amplifier: a larger navy alone is no grievance
    end
    -- M8 reciprocity
    local lo = book.lost[key]
    if type(lo) == "table" and day - (tonumber(lo.h) or -1e9) <= CFG.burnH then
        add("revenge", 5, T .. " exposed our agent" .. (lo.nm and (" " .. lo.nm) or "") .. " " .. (day - lo.h) .. " hours ago; their security will be watchful.")
    end
    local ca = book.caught[key]
    if type(ca) == "table" and day - (tonumber(ca.h) or -1e9) <= CFG.burnH then
        add("revenge", 4, "We exposed " .. ((t == "player") and "an agent of the commander's" or ("a " .. T .. " agent")) .. " inside our realm " .. (day - ca.h) .. " hours ago.")
    end
    -- M9 the unknown: only alongside a real motive (otherwise every pair in the galaxy would carry pressure)
    local hasReal = false
    for _, x in ipairs(out) do if not AMP[x.k] then hasReal = true end end
    if hasReal then
        local newest
        for _, e in ipairs((ctx.ledger and ctx.ledger[o]) or {}) do
            if type(e) == "table" and tostring(e.src or "") == t and tonumber(e.d) then newest = math.max(newest or -1e9, e.d) end
        end
        if not newest then add("blind", 2, "Our intelligence holds nothing on " .. T .. ".")
        elseif day - newest > 72 then add("blind", 2, "Our newest word on " .. T .. " is " .. (day - newest) .. " hours old.") end
    end
    table.sort(out, function(a, b) if a.w ~= b.w then return a.w > b.w end return a.k < b.k end)
    return out
end

-- pure: the pairs that can be considered at all - live factions in this session's census (isactive), never Xenon/Kha'ak; the
-- player is a target, never an owner
function A.SpyCandidates(ctx)
    local owners, targets = {}, {}
    for f in pairs(ctx.strat or {}) do
        if not NOSPY[f] then owners[#owners + 1] = f end
        if not NOTARGET[f] and f ~= "player" then targets[#targets + 1] = f end
    end
    targets[#targets + 1] = "player"
    table.sort(owners); table.sort(targets)
    return owners, targets
end

-- pure: one pressure step (once per game hour). Decays by the hours elapsed, adds this hour's motives, keeps the strongest
-- pairsPerOwner per owner, samples relations for the pairs that remain. -> { [key] = motives } for this step
function A.SpyPressureStep(book, ctx, day)
    local hrs = math.max(1, day - (tonumber(book.hr) or (day - 1)))
    local f = CFG.decay ^ math.min(hrs, 48)
    for k, v in pairs(book.p) do book.p[k] = (tonumber(v) or 0) * f end
    local owners, targets = A.SpyCandidates(ctx)
    local mot, seenRel = {}, {}
    for _, o in ipairs(owners) do
        for _, t in ipairs(targets) do
            if t ~= o then
                local key = o .. ">" .. t
                local m = A.SpyMotives(ctx, book, o, t, day)
                local w, real = 0, false
                for _, x in ipairs(m) do w = w + x.w; if not AMP[x.k] then real = true end end
                if real then
                    mot[key] = m
                    book.p[key] = (tonumber(book.p[key]) or 0) + math.min(CFG.addCap, w)
                end
                -- the M2 baseline is kept for EVERY candidate pair with a known relation (refreshed every 48 h), so trust that
                -- erodes can start pressure on its own; a band that dropped is a jolt (compared before any refresh)
                local r = A.SpyRelOf(ctx, o, t)
                local s = relGet(book, key)
                if r then
                    seenRel[key] = true
                    local bnow = A.SpyBand(r)
                    if s and tonumber(s.b) and bnow < s.b then A.SpyBump(book, key, 20); log("PRESSURE " .. key .. " +20: relations dropped a band") end
                    if not s or day - (tonumber(s.h) or 0) >= 48 then relPut(book, key, r, day, bnow)
                    else relPut(book, key, s.r, s.h, bnow) end
                end
            end
        end
    end
    -- integers, pruned, the strongest per owner
    local byOwner = {}
    for k, v in pairs(book.p) do
        v = math.floor(v + 0.5)
        if v < 1 and not mot[k] then book.p[k] = nil
        else
            book.p[k] = v
            local o = k:match("^([^>]+)>")
            byOwner[o] = byOwner[o] or {}
            byOwner[o][#byOwner[o] + 1] = k
        end
    end
    for _, ks in pairs(byOwner) do
        table.sort(ks, function(a, b) if book.p[a] ~= book.p[b] then return book.p[a] > book.p[b] end return a < b end)
        for i = CFG.pairsPerOwner + 1, #ks do book.p[ks[i]] = nil end
    end
    for k in pairs(book.rel) do if not seenRel[k] then book.rel[k] = nil end end   -- pairs that are no longer candidates
    A._spyRelDirty = true
    for k, v in pairs(book.lost) do if day - (tonumber(v.h) or 0) > CFG.burnH then book.lost[k] = nil end end
    for k, v in pairs(book.caught) do if day - (tonumber(v.h) or 0) > CFG.burnH then book.caught[k] = nil end end
    book.hr = day
    return mot
end

-- ==================================================================== orders (what an agent can be told, and what it really does)
-- pure: the orders offered for a target, in a fixed sequence (listed, never ranked)
function A.SpyOrdersFor(ctx, book, o, t)
    if t == "player" then return { "COLLECT:military", "COLLECT:economic", "FIND" } end
    local out = { "COLLECT:military", "COLLECT:political", "COLLECT:economic" }
    -- FILE reads the host's own file on the commander: offered only when the owner has a reason to want it
    local mp = A.SpyMotives(ctx, book, o, "player", ctx.day or 0)
    for _, x in ipairs(mp) do if not AMP[x.k] then out[#out + 1] = "FILE"; break end end
    return out
end
-- pure: an order token -> its record ({k, dom}) or nil
function A.SpyOrderOf(tok)
    tok = tostring(tok or ""):upper():gsub("^[%s:]+", ""):gsub("[%s:]+$", ""):gsub("[%s%-_:]+", ":")
    local k, p = tok:match("^(%u+):?(%u*)$")
    if k == "COLLECT" and (p == "MILITARY" or p == "POLITICAL" or p == "ECONOMIC") then return { k = "COLLECT", dom = p:lower() } end
    if (k == "FILE" or k == "FIND") and p == "" then return { k = k } end
    return nil
end
-- pure: an order in words (prompts, the owner-only secret, logs) - what it really does
function A.SpyOrderWords(ord, target)
    ord = type(ord) == "table" and ord or {}
    local T = nm(target)
    if ord.k == "COLLECT" and target == "player" then
        return (ord.dom == "economic") and "estimating the commander's wealth" or "counting the commander's armed ships and tracking where he operates"
    end
    if ord.k == "COLLECT" then return "gathering " .. tostring(ord.dom) .. " intelligence inside " .. T end
    if ord.k == "FILE" then return "reading " .. T .. "'s own file on the commander" end
    if ord.k == "FIND" then return "working the commander's officers for his plans" end
    if ord.k == "TURN" then return "working on " .. tostring(ord.nm or "one of the commander's officers") .. " to turn him" end
    return "awaiting orders"
end
local ORDER_HELP = {
    ["COLLECT"] = "COLLECT:<domain> - he reads what his post inside the target lets him see of that domain (more once he has risen, after a day in place).",
    ["COLLECT@player"] = "COLLECT:military - he counts the commander's armed ships and tracks where he operates; COLLECT:economic - he estimates the commander's wealth. One reading every few hours.",
    ["FILE"] = "FILE - he reads the target's own intelligence file on the commander, once he has risen after a day in place: give him 48 hours or more.",
    ["FIND"] = "FIND - he works the commander's officers for his plans: each approach may turn one, or be reported to the commander's security.",
}

-- ==================================================================== the sitting: facts, menu, prompt
local function coverWord(a)
    local e = tonumber(a.exp) or 0
    return (e <= 2) and "deep" or ((e <= 5) and "holding" or "thin")
end
local function liveAgents(agents) local out = {} for _, a in ipairs(agents or {}) do if not a.gone then out[#out + 1] = a end end return out end
local function corpsName(tk)
    if A.CorpsOutsideNavy and A.CorpsOutsideNavy(tk) then return nil end
    for _, o in ipairs(A._corpsOfficersAll or A._corpsOfficers or {}) do if o.token == tk and o.name then return tostring(o.name) end end
    return nil
end
local function orgName(t) return (t == "player") and "the commander's organisation" or nm(t) end

-- pure: the closed menu for owner o -> menu { opts = {...}, listed = { [agentId] = true } }
function A.SpyMenu(ctx, book, o, agents, day)
    local menu, opts, listed = {}, {}, {}
    local live = liveAgents(agents)
    local nAi, nPl, nOwn, have = 0, 0, 0, {}
    for _, a in ipairs(live) do
        if a.target == "player" then nPl = nPl + 1 else nAi = nAi + 1 end
        if a.owner == o then nOwn = nOwn + 1 end
        have[tostring(a.owner) .. ">" .. tostring(a.target)] = true
    end
    local MAXAI = (A.AIESP and A.AIESP.MAX_AGENTS) or 6
    local MAXPL = (A.AIESP and A.AIESP.PLAYER_AGENTS) or 2
    local function add(o2) opts[#opts + 1] = o2; o2.id = "O" .. #opts end
    local mine = {}
    for _, a in ipairs(live) do if a.owner == o then mine[#mine + 1] = a end end
    table.sort(mine, function(x, y) return tostring(x.id) < tostring(y.id) end)
    -- 1. his agents that need a decision (term up, or awaiting orders) - first, so none is left unaddressed
    local function agentOpts(a)
        listed[a.id] = { needs = a.needs, over = a.over }   -- as the menu saw him (an apply only acts if he is still so)
        local ally = A.SpyIsAlly(ctx, o, a.target) and not CFG.allyTargets
        if not ally then add({ kind = "TASK", aid = a.id, target = a.target, name = a.name, orders = A.SpyOrdersFor(ctx, book, o, a.target) }) end
        add({ kind = "RECALL", aid = a.id, target = a.target, name = a.name, ally = ally })
    end
    for _, a in ipairs(mine) do if a.needs then agentOpts(a) end end
    -- 2. PLACE: every eligible target (a real motive, pressure >= placeMin), filtered by pressure, listed in id order
    local cand = {}
    for key, p in pairs(book.p) do
        local oo, t = key:match("^([^>]+)>(.+)$")
        if oo == o and (tonumber(p) or 0) >= CFG.placeMin and not have[key] and (t == "player" or (ctx.strat and ctx.strat[t])) and not NOTARGET[t]
           and not (A.SpyIsAlly(ctx, o, t) and not CFG.allyTargets) then
            local real = false
            for _, x in ipairs(A.SpyMotives(ctx, book, o, t, day)) do if not AMP[x.k] then real = true break end end
            if real then cand[#cand + 1] = { t = t, p = p } end
        end
    end
    table.sort(cand, function(x, y) if x.p ~= y.p then return x.p > y.p end return x.t < y.t end)
    local places = {}
    for i = 1, math.min(CFG.maxTargets, #cand) do places[#places + 1] = cand[i].t end
    table.sort(places)
    if nOwn < CFG.ownerMax then
        for _, t in ipairs(places) do
            if (t == "player" and nPl < MAXPL) or (t ~= "player" and nAi < MAXAI) then
                add({ kind = "PLACE", target = t, orders = A.SpyOrdersFor(ctx, book, o, t) })
            end
        end
    end
    -- 3. TURN: only an officer this agent has already worked (he refused him), still within reach and known by name. A pinned
    -- TURN waits out the man's refusal cool by itself (aic_knowledge.lua), so the menu offers it whatever the refusal's age.
    local nTurn = 0
    for _, a in ipairs(mine) do
        if a.target == "player" and not a.needs and not a.over and type(a.refused) == "table" then
            local tks = {}
            for tk in pairs(a.refused) do
                local turned = false
                for _, x in ipairs(type(a.turnedAll) == "table" and a.turnedAll or {}) do if x.tk == tk then turned = true end end
                if not turned and corpsName(tk) and not (A._knowGone and A._knowGone[tostring(tk)]) then tks[#tks + 1] = tk end
            end
            table.sort(tks)
            for _, tk in ipairs(tks) do
                if nTurn >= CFG.maxTurn then break end
                nTurn = nTurn + 1
                add({ kind = "TURN", aid = a.id, target = "player", name = a.name, tk = tk, tnm = corpsName(tk) })
            end
        end
    end
    -- 4. his other agents: new orders, or home
    for _, a in ipairs(mine) do if not a.needs and not listed[a.id] then agentOpts(a) end end
    menu.opts, menu.listed = opts, listed
    return menu
end

-- pure: the prompt for owner o's head of intelligence
function A.SpyDecidePrompt(ctx, book, o, menu, agents, day, review)
    local L = {}
    local function p(s) L[#L + 1] = s end
    local leader = (A.StratLeader and A.StratLeader(o)) or ("the leadership of " .. nm(o))
    p("You head the intelligence service of " .. nm(o) .. ", answering to " .. leader .. ".")
    if A.CultureDescriptor then local ok, cd = pcall(A.CultureDescriptor, o); if ok and cd and cd ~= "" then p(tostring(cd)) end end
    p("Decide whether to run an espionage operation now. Weigh what it could gain against what it costs if an agent is caught. Doing nothing is a real choice.")
    p("")
    p("THE FACTS (do not add others):")
    local seen, targets = {}, {}
    for _, op in ipairs(menu.opts) do if op.target and not seen[op.target] then seen[op.target] = true; targets[#targets + 1] = op.target end end
    table.sort(targets)
    for _, t in ipairs(targets) do
        local r = A.SpyRelOf(ctx, o, t)
        local _, band = A.SpyBand(r or 0)
        p("- " .. nm(t) .. ((t == "player") and "" or (" (" .. t .. ")")) .. ": relations " .. (r and (A.SpyRelUI(r) .. ", " .. band) or "unknown") .. ".")
        local m = A.SpyMotives(ctx, book, o, t, day)
        for i = 1, math.min(6, #m) do p("    " .. m[i].text) end
        if t == "player" then
            p("    If one of our agents is caught, the commander's counter-intelligence will hunt him: his name and cover come out, and in time whom he works for.")
        else
            p("    If one of our agents is caught inside " .. nm(t) .. ", they will know he was ours: a scandal their council can hold against us.")
        end
    end
    local mine = {}
    for _, a in ipairs(liveAgents(agents)) do if a.owner == o then mine[#mine + 1] = a end end
    if #mine > 0 then
        p("")
        p("OUR AGENTS:")
        for _, a in ipairs(mine) do
            local term = a.over and "his term is up" or (tonumber(a.untilHr) and ((a.untilHr - day) .. " hours left in his term") or "no term set")
            p("- " .. tostring(a.name or a.id) .. ", inside " .. nm(a.target) .. ": " .. A.SpyOrderWords(a.ord, a.target) .. "; " .. term .. "; cover " .. coverWord(a) .. "."
                .. ((type(a.ord) == "table" and a.ord.why) and (" (" .. tostring(a.ord.why) .. ")") or ""))
        end
    end
    local hm = book.home and book.home[o]
    if type(hm) == "table" and tonumber(hm.h) and day - hm.h <= 72 then
        p((#mine > 0 and "" or "\n") .. "- " .. tostring(hm.nm or "An agent") .. " came home from " .. nm(hm.t) .. " " .. (day - hm.h) .. " hours ago (" .. tostring(hm.why or "his term served") .. ").")
    end
    local last = book.last[o]
    if type(last) == "table" and tonumber(last.h) then
        p("")
        local k = tostring(last.k or "")
        if k == "LAPSED" then p("Your last order, " .. (day - last.h) .. " hours ago, could not be carried out: " .. tostring(last.r or "") .. ".")
        elseif k ~= "" and k ~= "HELD" then p("Your last word on espionage, " .. (day - last.h) .. " hours ago: " .. k .. (last.r and (" - \"" .. tostring(last.r) .. "\"") or "") .. ".") end
    end
    p("")
    if review and review.brief then p(review.brief) end
    p("THE OPTIONS (choose exactly one):")
    p("NOTHING = no operation now. Say why.")
    for _, op in ipairs(menu.opts) do
        if op.kind == "PLACE" then
            p(op.id .. " = PLACE an agent inside " .. nm(op.target) .. ". His order (pick ONE): " .. table.concat(op.orders, ", "))
        elseif op.kind == "TASK" then
            p(op.id .. " = TASK " .. tostring(op.name or op.aid) .. " (inside " .. nm(op.target) .. ") with a new order (pick ONE): " .. table.concat(op.orders, ", "))
        elseif op.kind == "RECALL" then
            p(op.id .. " = RECALL " .. tostring(op.name or op.aid) .. " from " .. nm(op.target) .. (op.ally and " (they are our allies now: an agent among allies is a betrayal if caught)" or ""))
        elseif op.kind == "TURN" then
            p(op.id .. " = TURN: send " .. tostring(op.name or op.aid) .. " back to " .. tostring(op.tnm) .. ", who refused him before (he tries again once that man's guard is down), for what he knows")
        end
    end
    p("")
    p("WHAT THE ORDERS DO:")
    local hasAi, hasPl, hasFile = false, false, false
    for _, op in ipairs(menu.opts) do
        if op.orders then
            if op.target == "player" then hasPl = true else hasAi = true end
            for _, tok in ipairs(op.orders) do if tok == "FILE" then hasFile = true end end
        end
    end
    if hasAi then p(ORDER_HELP.COLLECT) end
    if hasFile then p(ORDER_HELP.FILE) end
    if hasPl then p(ORDER_HELP["COLLECT@player"]); p(ORDER_HELP.FIND) end
    p("An agent works ONE order at a time. To change it later, TASK him again at a later sitting.")
    p("Whatever an agent does is what exposes him; an idle agent keeps his cover best. An agent whose term is up comes home unless you task him again.")
    p("hours = his term (PLACE, TASK and TURN): 24, 48, 96 or 168 (" .. tostring(CFG.defHours) .. " if you leave it out).")   -- SETTINGS: Agent term
    p("")
    p("Answer with JSON only, in this shape (replace each <...>):")
    p('{"option":"<an option id like O2, or NOTHING>","order":"<ONE order of that option, exactly as written - for example COLLECT:military>","hours":"<24, 48, 96 or 168>","reason":"<why, in one or two sentences>"}')
    return table.concat(L, "\n")
end

-- ==================================================================== the answer (pure; nil = unreadable or illegal)
local function jstr(t, key)   -- a JSON string field, read by hand (the floor model's JSON is not always clean) - aic_career's reader
    local i = t:match('"' .. key .. '"%s*:%s*"()')
    if not i then return nil end
    local out = {}
    while i <= #t do
        local c = t:sub(i, i)
        if c == '"' then return table.concat(out) end
        if c == "\\" then
            local n = t:sub(i + 1, i + 1)
            if n == "u" then
                local cp = tonumber(t:sub(i + 2, i + 5), 16) or 0
                out[#out + 1] = (cp >= 32 and cp < 127) and string.char(cp) or ((cp == 0x2018 or cp == 0x2019) and "'")
                    or ((cp == 0x201C or cp == 0x201D) and '"') or ((cp == 0x2013 or cp == 0x2014) and "-") or ""
                i = i + 6
            else
                out[#out + 1] = (n == "n" or n == "r" or n == "t") and " " or n
                i = i + 2
            end
        else
            out[#out + 1] = c
            i = i + 1
        end
    end
    return nil
end
local NOTHING_WORDS = { "NOTHING", "NONE", "WAIT", "HOLD" }
-- #882c pure: the option's orders that appear in a free-text order field ("COLLECT:military | COLLECT:economic | FIND" -> 3)
function A.SpyOrdersNamed(ordS, op)
    local s = " " .. tostring(ordS or ""):upper():gsub("[%s%-_]*:[%s%-_]*", ":") .. " "
    local hit = {}
    for _, tok in ipairs((op and op.orders) or {}) do
        local o = A.SpyOrderOf(tok)
        if o then
            local word = (o.k == "COLLECT") and ("COLLECT:" .. tostring(o.dom):upper()) or o.k
            if s:find("%f[%w]" .. word:gsub(":", "%%:") .. "%f[%W]") then hit[#hit + 1] = o end
        end
    end
    return hit
end
function A.SpyDecideAnswer(raw, menu)
    local t = tostring(raw or "")
    local dec = A.DecodeJsonLoose and A.DecodeJsonLoose(t) or nil
    if type(dec) ~= "table" then dec = nil end
    local optS = (dec and type(dec.option) == "string") and dec.option or jstr(t, "option")
    if not optS then return nil end
    local up = optS:upper()
    local isNothing = false
    for _, w in ipairs(NOTHING_WORDS) do if up:find("%f[%w]" .. w .. "%f[%W]") then isNothing = true end end
    local oid = up:match("%f[%w](O%d+)%f[%W]")
    if isNothing and oid then return nil end   -- "NOTHING - O1 is too risky" is not a placement
    if up:find("<", 1, true) then return nil end   -- the placeholder echoed back
    local reason = ((dec and type(dec.reason) == "string") and dec.reason or jstr(t, "reason") or ""):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if #reason < CFG.minReason or reason:find("<", 1, true) then return nil end
    reason = reason:sub(1, 140)
    if isNothing then return { opt = "NOTHING", reason = reason } end
    if not oid then return nil end
    local op
    for _, o2 in ipairs(menu.opts or {}) do if o2.id == oid then op = o2 end end
    if not op then return nil end
    local ans = { opt = op, reason = reason }
    local function hours()   -- left out = 48 (the prompt says so); written, it must be one of the four terms
        if dec then
            if dec.hours == nil or dec.hours == "" then return CFG.defHours end
            local hv = tonumber(tostring(dec.hours):match("^%s*(%-?%d+)%s*$"))
            for _, h in ipairs(CFG.hours) do if hv == h then return hv end end
            return nil
        end
        if not t:find('"hours"%s*:') then return CFG.defHours end
        local hv = tonumber(t:match('"hours"%s*:%s*"?%s*(%-?%d+)%s*"?%s*[,}]'))
        for _, h in ipairs(CFG.hours) do if hv == h then return hv end end
        return nil
    end
    if op.kind == "TURN" then
        ans.hours = hours()
        if not ans.hours then return nil end
    end
    if op.kind == "PLACE" or op.kind == "TASK" then
        local ordS = (dec and type(dec.order) == "string") and dec.order or jstr(t, "order")
        if not ordS or ordS == "" or ordS:find("<", 1, true) then return nil end   -- an order is the faction's choice: never defaulted
        local want = A.SpyOrderOf(ordS)
        if not want then
            -- #882c a messy field that names exactly ONE of this option's orders is his choice; several = ask him to pick one
            local named = A.SpyOrdersNamed(ordS, op)
            if #named == 1 then want = named[1]
            elseif #named > 1 then return nil, "one", op
            else return nil end
        end
        local ok = false
        for _, tok in ipairs(op.orders or {}) do
            local o3 = A.SpyOrderOf(tok)
            if o3 and o3.k == want.k and o3.dom == want.dom then ok = true end
        end
        if not ok then return nil end
        ans.order = want
        ans.hours = hours()
        if not ans.hours then return nil end
        -- FILE reads only what a RISEN agent can reach (a day in place): a 24-hour term could never deliver anything
        if want.k == "FILE" and ans.hours <= ((A.AIESP and A.AIESP.RISE_DAYS) or 24) then return nil end
    end
    return ans
end

-- ==================================================================== placing and applying (inside WithCard on the agents card)
-- live-pure: the ONLY writer of a new agent record. Built in full, appended last (WithCard stores even after an error).
function A.SpyPlace(card, owner, target, ord, hours, why, day)
    card.agents = type(card.agents) == "table" and card.agents or {}
    local a = { id = owner .. ">" .. target .. "@" .. tostring(day), owner = owner, target = target, placed = day, n = 0, risk = 0, exp = 0,
                ord = { k = ord.k, dom = ord.dom, set = day }, untilHr = day + (tonumber(hours) or CFG.defHours), dec = owner .. "@" .. tostring(day),
                why = tostring(why or ""):sub(1, 140), ally = false, v = 2 }
    if A.SpyIdentity then A.SpyIdentity(a) end
    card.agents[#card.agents + 1] = a
    return a
end
-- live: the agent leaves his post (recalled, or his term served). One who turned the commander's officers, or is on the
-- commander's file, leaves a TRAIL: a pursuing case officer can still run him down for a week (that exposure names everyone he
-- turned - the loss law). Otherwise he is gone at once.
function A.SpyDepart(card, a, day, why)
    local p = type(card.poi) == "table" and card.poi[a.id] or nil
    local trail = p and p.st ~= "caught" and p.st ~= "withdrawn"
    log("HOME " .. tostring(a.name or a.id) .. " (" .. tostring(a.owner) .. " from " .. tostring(a.target) .. "): " .. tostring(why) .. (trail and " - a trail stays" or ""))
    if trail then a.gone = day; a.needs = nil; return false end
    for i, x in ipairs(card.agents or {}) do if x == a then table.remove(card.agents, i) break end end
    if A.CiNoteWithdrawn then A.CiNoteWithdrawn(card, a) end
    return true
end
local function findAgent(card, id)
    for _, a in ipairs(type(card.agents) == "table" and card.agents or {}) do if a.id == id and not a.gone then return a end end
    return nil
end
local function bookLog(book, e)
    book.log[#book.log + 1] = e
    while #book.log > CFG.logMax do table.remove(book.log, 1) end
end
-- live-pure: apply a validated answer. -> kind applied, or "LAPSED", plus a line for the log
function A.SpyDecideApply(card, book, o, sit, ans, day, ctx)
    if A.ESPIONAGE_ENABLED == false then return "OFF", "espionage switched off - the answer is set aside" end
    if (A._spySit or {})[o] ~= sit.id then return "STALE", "a later sitting replaced this one" end
    local kind = (ans.opt == "NOTHING") and "NOTHING" or ans.opt.kind
    local op = ans.opt
    local why, lapse = nil, nil
    card.agents = type(card.agents) == "table" and card.agents or {}
    local nmF = nm
    if kind == "PLACE" then
        local t = op.target
        local live = liveAgents(card.agents)
        local nAi, nPl, nOwn = 0, 0, 0
        for _, a in ipairs(live) do
            if a.target == "player" then nPl = nPl + 1 else nAi = nAi + 1 end
            if a.owner == o then nOwn = nOwn + 1 end
            if a.owner == o and a.target == t then lapse = "he already has an agent inside " .. nmF(t) end
        end
        if not lapse and t ~= "player" and not (ctx.strat and ctx.strat[t]) then lapse = nmF(t) .. " is no longer there to spy on" end
        if not lapse and A.SpyIsAlly(ctx, o, t) and not CFG.allyTargets then lapse = nmF(t) .. " is now an ally" end
        if not lapse and nOwn >= CFG.ownerMax then lapse = "he already runs as many agents as he can" end
        if not lapse and ((t == "player" and nPl >= ((A.AIESP and A.AIESP.PLAYER_AGENTS) or 2)) or (t ~= "player" and nAi >= ((A.AIESP and A.AIESP.MAX_AGENTS) or 6))) then
            lapse = "no agent could be spared"
        end
        if not lapse then
            local a = A.SpyPlace(card, o, t, ans.order, ans.hours, ans.reason, day)
            why = "PLACED " .. tostring(a.name) .. " inside " .. nmF(t) .. ": " .. A.SpyOrderWords(a.ord, t) .. " for " .. ans.hours .. " h"
            if A.AddWorldEvent then   -- #553 s8f the placement is a secret its OWNER's insiders hold (b empty: the target cannot)
                A._worldEvents = A.AddWorldEvent(A._worldEvents or {}, "intel", o, "", "", day, { vis = "secret-strategic", ap = "political", af = o,
                    tt = nmF(o) .. " has placed an agent inside " .. orgName(t) .. ", " .. A.SpyOrderWords(a.ord, t) })
                if A.PersistWorldEvents then pcall(A.PersistWorldEvents) end   -- #898 F3
            end
        end
    elseif kind == "TASK" or kind == "RECALL" or kind == "TURN" then
        local a = findAgent(card, op.aid)
        if not a then lapse = tostring(op.name or op.aid) .. " was no longer at his post"
        elseif kind == "TASK" then
            if A.SpyIsAlly(ctx, o, a.target) and not CFG.allyTargets then lapse = nmF(a.target) .. " is now an ally"
            else
                a.ord = { k = ans.order.k, dom = ans.order.dom, set = day }
                a.untilHr, a.over, a.home, a.needs = day + ans.hours, nil, nil, nil
                a.dec, a.why = o .. "@" .. tostring(day), ans.reason
                why = "TASKED " .. tostring(a.name) .. " inside " .. nmF(a.target) .. ": " .. A.SpyOrderWords(a.ord, a.target) .. " for " .. ans.hours .. " h"
                if A.AddWorldEvent then
                    A._worldEvents = A.AddWorldEvent(A._worldEvents or {}, "intel", o, "", "", day, { vis = "secret-strategic", ap = "political", af = o,
                        tt = nmF(o) .. " has given its agent inside " .. orgName(a.target) .. " new orders: " .. A.SpyOrderWords(a.ord, a.target) })
                    if A.PersistWorldEvents then pcall(A.PersistWorldEvents) end   -- #898 F3
                end
            end
        elseif kind == "RECALL" then
            A.SpyDepart(card, a, day, "recalled")
            why = "RECALLED " .. tostring(a.name) .. " from " .. nmF(a.target)
        else   -- TURN
            if a.target ~= "player" or (A._knowGone and A._knowGone[tostring(op.tk)]) then lapse = tostring(op.tnm) .. " is out of reach"
            else
                a.ord = { k = "TURN", tk = op.tk, nm = op.tnm, set = day }
                a.untilHr, a.over, a.home, a.needs = day + ans.hours, nil, nil, nil   -- every order has a term his owner chose
                a.dec, a.why = o .. "@" .. tostring(day), ans.reason
                why = "TURN " .. tostring(a.name) .. " -> " .. tostring(op.tnm) .. " for " .. ans.hours .. " h"
            end
        end
    end
    if lapse then
        book.holds[o] = nil
        book.last[o] = { h = day, k = "LAPSED", r = lapse:sub(1, 100) }
        for k, v in pairs(book.p) do if k:match("^([^>]+)>") == o then book.p[k] = math.floor(v * 0.5) end end
        bookLog(book, { h = day, o = o, k = "LAPSED", t = tostring(op and (op.target or op.aid) or ""), r = lapse:sub(1, 100) })
        return "LAPSED", lapse
    end
    -- a decision was made: every agent the menu listed has been addressed; an overstaying one not renewed goes home
    for _, a in ipairs(card.agents) do
        local addressed = type(op) == "table" and op.aid == a.id
        local snap = sit.listed and sit.listed[a.id]
        -- only if he is still as the menu showed him (a term that ran out after the menu was not put to his owner)
        if not a.gone and not addressed and type(snap) == "table" and snap.needs == a.needs and snap.over == a.over then
            if a.over then a.home = true else a.needs = nil end   -- term up and not renewed: home; awaiting orders: asked, answered
        end
    end
    for k, v in pairs(book.p) do if k:match("^([^>]+)>") == o then book.p[k] = math.floor(v * 0.3) end end
    if kind == "NOTHING" and sit.review then
        sit.review.sample.reason = tostring(ans.reason):sub(1, 160)
        book.holds[o] = sit.review.sample
    else
        book.holds[o] = nil
    end
    book.last[o] = { h = day, k = kind, r = tostring(ans.reason):sub(1, 100) }
    book.fail[o] = nil
    bookLog(book, { h = day, o = o, k = kind, t = tostring(op ~= "NOTHING" and type(op) == "table" and (op.target or op.aid) or ""),
                    r = tostring(ans.reason):sub(1, 100) })
    return kind, why or ("NOTHING - \"" .. tostring(ans.reason) .. "\"")
end

-- ==================================================================== the ticker (called by the AI espionage pass, on its live card)
-- pure: the owners due a sitting this hour, in order: those with an agent awaiting a decision first (longest waiting), then by
-- pressure (the dice decide whether a pressured faction sits; a faction at 60+ always does)
function A.SpyQueue(ctx, book, agents, day)
    local owners = A.SpyCandidates(ctx)
    local forced, pressed = {}, {}
    local need = {}
    for _, a in ipairs(liveAgents(agents)) do
        if a.needs then
            local since = tonumber(a.over) or tonumber(a.migHr) or tonumber(type(a.ord) == "table" and a.ord.set) or day
            need[a.owner] = math.min(need[a.owner] or 1e9, since)
        end
    end
    for _, o in ipairs(owners) do
        local last = book.last[o]
        local lastH = math.max(type(last) == "table" and tonumber(last.h) or -1e9, tonumber(book.skip and book.skip[o]) or -1e9)
        local fail = book.fail[o]
        local cooling = type(fail) == "table" and tonumber(fail.untilH) and day < fail.untilH
        if not cooling and day - lastH >= 1 then
            if need[o] then
                forced[#forced + 1] = { o = o, since = need[o] }
            else
                local spacing = (type(last) == "table" and last.k == "NOTHING") and A.GalaxyRestHours() or CFG.spacingH   -- CLAUDE AGENT-WAYS PASSIVE-GALAXY (2)
                if day - lastH >= spacing then
                    local pmax = 0
                    for k, v in pairs(book.p) do if k:match("^([^>]+)>") == o then pmax = math.max(pmax, tonumber(v) or 0) end end
                    if pmax >= CFG.placeMin then
                        local roll = (A.Roll100 and A.Roll100("spydec|" .. o .. "|" .. tostring(day))) or 101
                        if pmax >= CFG.thresh or (A.StratRoll and A.StratRoll(pmax, roll)) then pressed[#pressed + 1] = { o = o, p = pmax } end
                    end
                end
            end
        end
    end
    table.sort(forced, function(a, b) if a.since ~= b.since then return a.since < b.since end return a.o < b.o end)
    table.sort(pressed, function(a, b) if a.p ~= b.p then return a.p > b.p end return a.o < b.o end)
    local q = {}
    for _, x in ipairs(forced) do q[#q + 1] = { o = x.o, why = "an agent awaits orders" } end
    for _, x in ipairs(pressed) do q[#q + 1] = { o = x.o, why = "pressure " .. x.p } end
    return q
end

local function ctxNow(hot, day)
    return { strat = A._strat or {}, st = A._stratSt or {}, hot = hot, ledger = A._facLedger or {}, vassals = A._vassals or {},
             now = (GetCurTime and GetCurTime()) or 0, day = day }
end
A.SpyCtx = ctxNow

-- live: hold a sitting for owner o (the LLM decides; nothing happens without its answer)
function A.SpySit(card, book, o, ctx, day, reason)
    local menu = A.SpyMenu(ctx, book, o, card.agents, day)
    if #menu.opts == 0 then
        book.skip[o] = day   -- not a decision: only its spacing
        log("SITS " .. o .. ": nothing it could do (no target with a real motive in reach, no agent to task) - not asked")
        return false
    end
    if not A.SendDirect then log("HELD " .. o .. " - no model") return false end
    local ticket=A.LlmAllow and A.LlmAllow("espionage",{what=o,max_tokens=CFG.tokens}) or {}
    if ticket.held then
        A._spyNextAt=ctx.now+300
        if A.HealthNote then A.HealthNote("political","spy","budget held") end
        return false
    end
    local now = ctx.now
    A._spyNextAt = now + CFG.gap + math.random(0, CFG.jitter)
    A._spySit = A._spySit or {}
    A._spySeq = (A._spySeq or 0) + 1
    local sit = { id = o .. "@" .. tostring(day) .. "#" .. A._spySeq, listed = menu.listed }
    A._spySit[o] = sit.id
    if A.StratHoldReview then
        local pressure = 0
        for key, value in pairs(book.p) do
            if key:match("^([^>]+)>") == o then pressure = math.max(pressure, tonumber(value) or 0) end
        end
        sit.review = A.StratHoldReview(book.holds[o], (ctx.strat or {})[o], pressure)
    end
    local prompt = A.SpyDecidePrompt(ctx, book, o, menu, card.agents, day, sit.review)
    local parts = {}
    for _, op in ipairs(menu.opts) do parts[#parts + 1] = op.id .. " " .. op.kind .. " " .. tostring(op.target or op.aid) end
    log("SITS " .. o .. " (" .. tostring(reason) .. "): " .. table.concat(parts, ", ") .. ", NOTHING")
    local tries = 0
    local function ask(extra)
        tries = tries + 1
        local msgs = { { role = "system", content = prompt } }
        if extra then msgs[#msgs + 1] = { role = "user", content = extra } end
        A._spyBusy, A._spyBusyAt = sit.id, (GetCurTime and GetCurTime()) or now   -- before the call: a refusal answers synchronously
        local okS = pcall(A.SendDirect, msgs, { bg = true, max_tokens = CFG.tokens, response_format = { type = "json_object" }, cat = "espionage",ticket=ticket }, function(ok, raw, _, errText)
            if A._spyBusy == sit.id then A._spyBusy = nil end
            if (A._spySit or {})[o] ~= sit.id then log("a late answer for " .. o .. " - a later sitting replaced it") return end
            -- #906 S1 every refusal (queue full, the service out of credit or asking us to wait) is the same: nobody sat
            if not ok and ((A.LlmHeld and A.LlmHeld(errText)) or tostring(errText):find("queue full", 1, true)) then
                A._spyNextAt = ((GetCurTime and GetCurTime()) or now) + 60   -- no answer from him: the slot is given back
                log("DEFERRED " .. o .. ": " .. tostring(errText))
                return
            end
            local ans, why, wop
            if ok then ans, why, wop = A.SpyDecideAnswer(raw, menu) end
            if ans and ans.opt == "NOTHING" and sit.review and not A.StratHoldReasonAllowed(sit.review, ans.reason) then
                log("HOLD REASON " .. o .. " repeats the previous reason")
                ans, why = nil, "repeat"
            end
            if not ans and ok and tries < 2 then
                if why == "repeat" then
                    return ask("You may still choose NOTHING. Give a fresh reason based on the current facts, or say what you are waiting to learn.")
                end
                log("SITS " .. o .. ": " .. (why == "one" and "more than one order named" or "unreadable answer") .. ", asked once more: " .. tostring(raw):gsub("%s+", " "):sub(1, 200))
                if why == "one" and type(wop) == "table" then   -- #882c he chose the option; he must pick the one order himself
                    return ask("You chose " .. tostring(wop.id) .. ". An agent works ONE order at a time - you named several. Answer again with the JSON only:"
                        .. " the same option, exactly ONE of these orders: " .. table.concat(wop.orders or {}, ", ") .. " (you can task him with another later), the hours, and your reason.")
                end
                return ask("Your answer could not be used. Answer again with the JSON only, using one option id from the list (or NOTHING), ONE order exactly as written, and a real reason.")
            end
            local day2 = (A.GameDay and A.GameDay()) or day
            if not ans then
                local f = type(book.fail[o]) == "table" and book.fail[o] or { n = 0 }
                f.n = (tonumber(f.n) or 0) + 1
                if f.n >= CFG.failMax then f.untilH, f.n = day2 + CFG.failCoolH, 0 end
                book.fail[o] = f
                book.last[o] = { h = day2, k = "HELD" }
                log("HELD " .. o .. " - " .. (ok and ("no valid decision: " .. tostring(raw):gsub("%s+", " "):sub(1, 300)) or ("call failed: " .. tostring(errText))) .. " (nothing decided for it)")
                A.SpyBookSave()
                return
            end
            if A.WithCard then
                A.WithCard("aic_ai_agents", function(c2)
                    local k, line = A.SpyDecideApply(c2, book, o, sit, ans, day2, ctxNow(A.AiEspHot and A.AiEspHot(c2, A._hotPairs) or nil, day2))
                    log(o .. ": " .. tostring(k) .. " - " .. tostring(line))
                    A._aiAgents = c2.agents
                    A.SpyBookSave()
                end)
            end
        end)
        if not okS then if A._spyBusy == sit.id then A._spyBusy = nil end;if A.LlmRelease then A.LlmRelease(ticket) end end
    end
    ask(nil)
    return true
end

-- live: one tick, on the AI espionage pass's live card (so its agents, terms and needs are this tick's, not the last)
function A.SpyDecideTick(card, day, hot)
    if A.ESPIONAGE_ENABLED == false then return end
    local book = A.SpyBookEnsure()
    if not book then return end
    -- the facts must be in this session: the census pictures and the engine's hot pairs (a step on half the facts would decay
    -- every pair to nothing)
    if type(A._strat) ~= "table" or next(A._strat) == nil or hot == nil then return end
    local ctx = ctxNow(hot, day)
    if A._spyBusy and ctx.now - (tonumber(A._spyBusyAt) or 0) > CFG.busyMax then A._spyBusy = nil; log("a sitting never answered - the slot is free again") end
    local dirty = false
    if tostring(book.hr) ~= tostring(day) then
        A.SpyPressureStep(book, ctx, day)
        dirty = true
        local top = {}
        for k, v in pairs(book.p) do if v >= CFG.placeMin then top[#top + 1] = k .. " " .. v end end
        table.sort(top)
        if #top > 0 then log("PRESSURE " .. table.concat(top, ", ")) end
    end
    if A._spyNextAt == nil then A._spyNextAt = ctx.now + 180 end   -- after a load: let the world settle first
    if not A._spyBusy and ctx.now >= A._spyNextAt then
        local q = A.SpyQueue(ctx, book, card.agents, day)
        if #q > 0 then
            if #q > 1 then log("QUEUE " .. #q .. ": " .. (function() local s = {} for i = 1, math.min(6, #q) do s[#s + 1] = q[i].o end return table.concat(s, ", ") end)()) end
            if A.SpySit(card, book, q[1].o, ctx, day, q[1].why) then dirty = true end
            dirty = true
        end
    end
    if dirty then A.SpyBookSave() end
end

-- live: an agent came home (his term served, or not renewed) - his owner's book remembers it (the next sitting says so)
function A.SpyHomeNote(owner, name, target, why, day)
    owner = tostring(owner or "")
    if owner == "" then return end
    withBook(function(book)
        bookLog(book, { h = tonumber(day) or 0, o = owner, k = "HOME", t = tostring(target or ""), r = (tostring(name or "an agent") .. ": " .. tostring(why or "")):sub(1, 100) })
        book.home[owner] = { h = tonumber(day) or 0, nm = name and tostring(name):sub(1, 40) or nil, t = tostring(target or ""), why = tostring(why or ""):sub(1, 40) }
        A.SpyBookSave()
    end)
end

-- debug: make a faction sit at the next tick (the FACTION PICTURES panel and the console use it)
function A.SpyDecideForce(fac)
    fac = tostring(fac or "")
    withBook(function(book) book.last[fac] = nil; book.fail[fac] = nil; book.p[fac .. ">player"] = math.max(tonumber(book.p[fac .. ">player"]) or 0, CFG.thresh) end)
    A._spyNextAt = 0
    log("FORCE " .. fac .. " - it will consider espionage at the next tick")
end

-- live: what an agent counted of the commander (MD Esp_player_read) goes on his faction's own intelligence
function A.SpyOnRead(param)
    local g = {}
    for k, v in tostring(param or ""):gmatch("([%w_]+)=([^|]*)") do g[k] = v end
    local ef, tt = tostring(g.ef or ""), tostring(g.tt or "")
    if ef == "" or tt == "" or not A.RecordIntel then return end
    local day = (A.GameDay and A.GameDay()) or 0
    pcall(A.RecordIntel, { sid = "read:" .. ef .. ":" .. tostring(g.ap or "") .. ":" .. tostring(day), skey = "read:" .. ef .. ":" .. tostring(g.ap or ""), tt = tt, d = day,
        src = "player", srcNpc = "aiagent:" .. ef .. "@player", cred = 90, org = ef, tier = "high", how = "agent reading", dom = tostring(g.ap or "military") }, ef)
    log("READING " .. ef .. ": " .. tt:sub(1, 120))
end
if RegisterEvent then
    RegisterEvent("AIChat.esp_read", function(_, p) pcall(A.SpyOnRead, p) end)
end
log("aic_spydecide.lua loaded")
