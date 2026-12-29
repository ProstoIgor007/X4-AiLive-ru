-- aic_press_data.lua - #901 S1 THE PRESS, as data (the approved GNN front page's machinery; drawn by aic_press_ui.lua).
-- Pure: the world-event ledger (A._worldEvents) in, story THREADS out. Nothing here draws, saves or calls a model.
--   A.PressPublic(e)            one visibility rule (#901 4.3): "public" | "claim" | nil
--   A.PressSubtype(e)           what happened (u): the stored |u=, the council's token, or - for rows saved before |u= - the prose
--   A.PressCanon(x)             one realm, one key (#901 4.5): an id, a display name or "you" -> the canonical id
--   A.PressThreads(evts, nowh)  every public, typed event folded into the story it belongs to (Bannerlord's AddEventUpdate: one
--                               event that develops, never a new story per development); an epidemic is ONE story
--   A.PressFront(threads)       the front page: the lead, the second stories, the desks and the ticker
-- An event this module cannot type stays on THE WIRE (the old list) and never leads the paper: a model-written row (dyn_*, an
-- untyped pact, a conversation's security alert) is not news the paper vouches for (#901 4.3, Ken's player-text rule).

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][PRESS] " .. tostring(m)) end end

-- knobs (SETTINGS > SOCIAL > THE PRESS, aic_tune.lua) - read where they are used, never copied at load
A.PRESS = A.PRESS or {}
local P = A.PRESS
if P.quietH == nil then P.quietH = 24 end          -- a story with no new report for this many game hours stops being DEVELOPING
if P.plagueOne == nil then P.plagueOne = true end  -- one epidemic = one story (OFF: every bulletin is its own story)
if P.maxThreads == nil then P.maxThreads = 40 end  -- the most stories kept in view; the quietest go first
if P.paper == nil then P.paper = true end          -- NEWS drawn as the newspaper (OFF: the plain list of dispatches)
if P.masthead == nil then P.masthead = 1 end       -- 1 GNN - GALACTIC NEWS NETWORK, 2 THE GALACTIC DISPATCH
if P.ticker == nil then P.ticker = true end        -- the BREAKING line on the front page

-- THE CATALOGUE (#901 4.4): subtype -> { section, weight 1-10, thread family }. close = ends its story; ask = waits on an answer.
local CAT = {
    -- MILITARY
    declare_war = { "MILITARY", 9, "conflict", war = true }, war = { "MILITARY", 9, "conflict", war = true },
    flip = { "MILITARY", 8, "front" }, unclaimed = { "MILITARY", 6, "front" },
    fall = { "MILITARY", 10, "realm", close = true },
    station_lost = { "MILITARY", 7, "conflict" }, station_captured = { "MILITARY", 8, "conflict" },
    strike = { "MILITARY", 6, "conflict" }, show = { "MILITARY", 5, "conflict" },
    player_kill = { "MILITARY", 3, "kills" }, sale = { "MILITARY", 4, "arms" }, gift = { "MILITARY", 4, "arms" },
    combat = { "MILITARY", 5, "combat" },   -- a combat row from before |u=: its own prose, its own story
    -- POLITICAL
    accept_peace = { "POLITICAL", 9, "conflict", close = true }, surrender = { "POLITICAL", 9, "conflict", close = true },
    peace = { "POLITICAL", 9, "conflict", close = true },
    seek_peace = { "POLITICAL", 5, "conflict", ask = true }, refuse_peace = { "POLITICAL", 5, "conflict" },
    ultimatum = { "POLITICAL", 7, "conflict", ask = true }, demand_reparations = { "POLITICAL", 6, "conflict", ask = true },
    denounce = { "POLITICAL", 4, "rel" }, offer_alliance = { "POLITICAL", 5, "rel", ask = true },
    accept_alliance = { "POLITICAL", 8, "rel" }, break_alliance = { "POLITICAL", 8, "rel" },
    improve = { "POLITICAL", 2, "rel" }, worsen = { "POLITICAL", 2, "rel" }, bucket = { "POLITICAL", 3, "rel" },
    rebellion = { "POLITICAL", 9, "realm" }, vassal_released = { "POLITICAL", 7, "realm" },
    agent_exposed = { "POLITICAL", 8, "spy" }, leak_traced = { "POLITICAL", 8, "spy" }, ai_exposure = { "POLITICAL", 7, "spy" },
    coalition_murmur = { "POLITICAL", 5, "coalition" }, coalition_grievance = { "POLITICAL", 6, "coalition" },   -- GEMINI SPEC-COALITION-1 S1+S2 (#173)
    coalition_entente = { "POLITICAL", 8, "coalition" }, coalition_ebb = { "POLITICAL", 7, "coalition", close = true },   -- GEMINI SPEC-COALITION-1 S1+S2 (#173)
    -- ECONOMIC
    sanction = { "ECONOMIC", 6, "sanction" }, claim = { "ECONOMIC", 4, "trade" },
    power_crisis = { "ECONOMIC", 4, "grid" }, shipyard_shortage = { "ECONOMIC", 6, "yard" },
    equipdock_shortage = { "ECONOMIC", 5, "yard" },   -- GEMINI AGENT-WAYS SPEC-CRISIS-SUPPLY-2: equipment-dock shortage story thread
    -- SOCIAL
    outbreak = { "SOCIAL", 6, "plague" }, spread = { "SOCIAL", 4, "plague" }, peak = { "SOCIAL", 5, "plague" },
    contained = { "SOCIAL", 2, "plague" }, sitecleared = { "SOCIAL", 2, "plague" },
    allclear = { "SOCIAL", 7, "plague", close = true },
    workforce_migration = { "SOCIAL", 4, "migration" },   -- GEMINI AGENT-WAYS SPEC-WORKFORCE-MIGRATION-1
    -- FEUDS (Ken 2026-11-08 "Rivals should be ai-ai as well"): two realms' captains who keep meeting in battle (aic_rivals)
    feud = { "MILITARY", 5, "feud" }, feud_down = { "MILITARY", 7, "feud", close = true },
}
A.PRESS_CAT = CAT   -- for the gate
-- the paper's section names (the concept's strip): FRONT PAGE / WAR / DIPLOMACY / ECONOMY / SOCIETY
A.PRESS_SECTIONS = { MILITARY = "WAR", POLITICAL = "DIPLOMACY", ECONOMIC = "ECONOMY", SOCIAL = "SOCIETY" }

-- the council's own tokens (aic_strategy moves, the MD pulse buckets, the #221 verbs) as subtypes
local MOVE = { declare_war = 1, accept_peace = 1, surrender = 1, seek_peace = 1, refuse_peace = 1, ultimatum = 1, denounce = 1,
               demand_reparations = 1, offer_alliance = 1, accept_alliance = 1, break_alliance = 1, improve = 1, worsen = 1 }
local BUCKET = { war = 1, hostile = 1, neutral = 1, friendly = 1, allied = 1 }
-- rows saved before the |u= wire: what the prose says (the exact words each producer writes; aic_uix plague_event, galaxynews,
-- diplomacy, chat.xml, aic_politics). First match wins.
local PROSE = {
    contagion = { { "has broken out", "outbreak" }, { "has jumped to", "spread" }, { "reached its peak", "peak" },
                  { "is contained", "contained" }, { "clear of the pathogen", "sitecleared" }, { "epidemic is over", "allclear" } },
    combat = { { "has changed hands", "flip" }, { "lies unclaimed", "unclaimed" }, { "LAST territory", "fall" },
               { ") was captured by", "station_captured" }, { ") was destroyed by", "station_lost" },
               { "warships are attacking", "strike" }, { "warships are moving on", "show" },
               { "destroyed the", "player_kill" }, { "sold the warship", "sale" }, { "sold warships to", "sale" },
               { "handed the warship", "gift" }, { "handed warships to", "gift" }, { "REBELS against", "rebellion" } },
    security = { { "traced leaked intelligence", "leak_traced" }, { "exposed an agent", "agent_exposed" } },
    pact = { { "released from vassalage", "vassal_released" } },
}

-- #901 4.3 ONE visibility rule. A secret never reaches the paper; a secret deal's public cover story is a CLAIM.
function A.PressPublic(e)
    if type(e) ~= "table" then return nil end
    local k, to, vis = tostring(e.k or ""), tostring(e.to or ""), e.vis
    if to == "" then return nil end
    if k == "posture" or k == "intel" or e.u == "seed" or e.u == "incident" then return nil end
    if k == "shift" and to == "hold" then return nil end   -- a zero change is not news
    if vis == "secret-strategic" then return nil end
    if vis == "secret-terms" then return "claim" end
    if vis == nil or vis == "" or vis == "public" then return "public" end
    return nil
end

-- what happened. nil = the paper cannot vouch for it: it stays on THE WIRE and never makes a story.
function A.PressSubtype(e)
    if type(e) ~= "table" then return nil end
    local k, to = tostring(e.k or ""), tostring(e.to or "")
    local u = e.u and tostring(e.u) or ""
    if u ~= "" then return CAT[u] and u or nil end
    if k:sub(1, 4) == "dyn_" then return nil end                          -- a model's invented galaxy event: wire only
    if MOVE[to] then return to end
    if k == "war" and (to == "war" or to == "") then return "war" end
    if k == "peace" then return "peace" end
    if k == "shift" and e.ap == "economic" then return "sanction" end
    if k == "shift" and BUCKET[to] then return "bucket" end
    if k == "crisis" and CAT[to] then return to end
    if e.vis == "secret-terms" and k == "pact" then return "claim" end
    for _, p in ipairs(PROSE[k] or {}) do
        if to:find(p[1], 1, true) then return p[2] end
    end
    if k == "combat" then return "combat" end
    return nil   -- an untyped pact or security row (#901 4.3: fails closed)
end

-- #901 4.5 one realm, one key. FacId (#898 F1) knows ids; display names come back through the registry MD pushes on load.
local _rev, _revN = nil, -1
local function revMap()
    local names = type(A._facNames) == "table" and A._facNames or {}
    local n = 0
    for _ in pairs(names) do n = n + 1 end
    if _rev and n == _revN then return _rev end
    _rev, _revN = {}, n
    for id, nm in pairs(names) do _rev[tostring(nm):lower()] = tostring(id) end
    for _, id in ipairs(type(A.HARMS_REALMS) == "table" and A.HARMS_REALMS or {}) do
        local ok, nm = pcall(function() return A.FactionName and A.FactionName(id) end)
        if ok and nm and nm ~= id then _rev[tostring(nm):lower()] = id end
    end
    return _rev
end
local _unknown = {}
function A.PressCanon(x)
    x = tostring(x or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if x == "" then return "" end
    local lx = x:lower()
    if lx == "player" or lx == "you" or lx == "the player" then return "player" end
    if A.FacId then
        local ok, id = pcall(A.FacId, x)
        if ok and id then return id end
    end
    local id = revMap()[lx]
    if id then return id end
    if not _unknown[x] then _unknown[x] = true; log("canon unknown '" .. x .. "' - kept as itself") end
    return x
end

-- the player is "you" on the page, never "the player" (Ken's player-text rule)
function A.PressYou(s)
    s = tostring(s or "")
    s = s:gsub("^The player's ", "Your "):gsub("^The player ", "You "):gsub(" the player's ", " your "):gsub(" the player", " you")
    return s
end

local function pairKey(a, b)
    if a == "" then return b end
    if b == "" or a == b then return a end
    if a > b then a, b = b, a end
    return a .. "~" .. b
end
local function threadKey(fam, ca, cb, e, u)
    if fam == "conflict" or fam == "rel" or fam == "sanction" or fam == "spy" or fam == "arms" or fam == "trade" or fam == "front"
       or fam == "combat" then
        return fam .. ":" .. pairKey(ca, cb)
    end
    if fam == "realm" then return "realm:" .. ((u == "fall") and ca or (ca ~= "" and ca or cb)) end
    if fam == "kills" then return "kills:" .. pairKey(ca, cb) end
    if fam == "grid" then return "grid:" .. tostring(e.sec or e.b or "") end
    if fam == "yard" then return "yard:" .. tostring(e.stn or e.a or "") end
    if fam == "feud" then return "feud:" .. tostring(e.feud or "") end   -- one story per pair of captains
    return fam .. ":" .. pairKey(ca, cb)
end

-- the composed line for one event: the batch-4 composer (one composer, never a token on screen), with "you" for the player
local function line(e, pa, pb)
    if e.u == "feud" or e.u == "feud_down" then return { head = tostring(e.head or ""), body = tostring(e.body or "") } end   -- aic_rivals wrote it
    local c = A.NewsCompose and A.NewsCompose(e, pa, pb)
    if not c then return nil end
    local body = A.PressYou(c.body)
    -- CLAUDE (Codex paused) 634: a battle line stored before 633 may have been cut in the middle of a name
    if tostring(e.k or "") == "combat" and tostring(e.to or ""):find("^A major battle in ") and not tostring(e.to or ""):find("%.%s*$") then
        body = A.PressBattleWhole(body)
    end
    return { head = A.PressYou(c.head), body = body }
end
-- pure (634, live 2026-11-13: "... Riptide Rakers lost 2, Z"): a list of losses that was cut ends on its last whole side
function A.PressBattleWhole(body)
    body = tostring(body or "")
    if body:find("%.%s*$") then return body end
    local keep = body:match("^(.*lost %d+)%s*,[^,]*$")
    if keep then return keep .. ", and others." end
    return body
end
-- pure (live 242): a battle's sides from its public line ("A major battle in Family Zhin: Argon Federation lost 3, Xenon lost 5.")
-- - aic_battles.lua publish names a realm and the SECTOR (a=fac, b=sector), so the sides are read from the line it writes
function A.PressBattleSides(to)
    local list = tostring(to or ""):match("^A major battle in [^:]+: (.-)%.?$")
    if not list then return nil end
    local out = {}
    -- 307 (live 306): ownerless wrecks or drones are not a side - "Argon Federation, Hatikvah Free League, no realm and Xenon"
    for side in (list .. ","):gmatch("%s*(.-) lost %d+%s*,") do if side ~= "no realm" and side ~= "abandoned ships" then out[#out + 1] = side end end   -- 471
    return (#out > 0) and out or nil
end
local function partyName(x)
    x = tostring(x or "")
    if x == "" then return "" end
    if x == "player" then return "you" end
    local ok, nm = pcall(function() return A.FactionName and A.FactionName(x) end)
    return (ok and nm and nm ~= "") and nm or x
end

local function freshness(age)
    if age <= 2 then return 1.0 elseif age <= 8 then return 0.8 elseif age <= 24 then return 0.6 end
    return 0.4
end
-- the player's stake (#901 5.2): a party is you x2; your ally or your enemy x1.5 (the census relp bands, as the MD pulse buckets)
local function stake(ca, cb)
    if ca == "player" or cb == "player" then return 2 end
    local S = type(A._strat) == "table" and A._strat or {}
    for _, f in ipairs({ ca, cb }) do
        local r = type(S[f]) == "table" and tonumber(S[f].relp) or nil
        if r and (r <= -0.1 or r >= 0.5) then return 1.5 end
    end
    return 1
end

-- an epidemic's state from its bulletins: stations struck, cleared, the stage
local function plagueState(items)
    local seen, order, latest, stage, first = {}, {}, {}, "outbreak", nil
    for _, it in ipairs(items) do
        local stn = tostring(it.stn ~= "" and it.stn or it.n)
        -- one station per name AND sector: "PIO MRE Packing Facility I" stands in Segaris and in Gaian Prophecy
        local key = stn .. "|" .. tostring(it.sec or "")
        if (it.u == "outbreak" or it.u == "spread") and not first and it.stn ~= "" then
            first = it.stn .. ((it.sec ~= "" and it.sec ~= "?") and (" in " .. it.sec) or "")
        end
        if it.u ~= "allclear" then
            if not seen[key] then seen[key] = true; order[#order + 1] = key end
            latest[key] = it.u
        end
        stage = it.u
    end
    -- live 1108b444/446: a station declared clear and then struck again still counted as clear ("4 of 4 declared clear" while
    -- three were struck that hour); and a station whose strike bulletin had left the ledger was cleared but not counted as
    -- struck ("spreads to 4 stations ... 3 declared clear, 4 still fighting"). Every station any bulletin names was struck;
    -- it is clear only while its own newest bulletin says so. struck = clear + still fighting, always.
    local ns, nc = #order, 0
    for _, k in ipairs(order) do if latest[k] == "sitecleared" then nc = nc + 1 end end
    return ns, nc, stage, first, ns - nc
end
-- a bulletin saved before |stn=: where it struck, read from the plague handler's own words (aic_uix AIChat.plague_event)
function A.PressPlaguePlace(to)
    to = tostring(to or "")
    local w = to:match("aboard (.-)%. ") or to:match("jumped to (.-)%. ") or to:match("outbreak at (.-) has reached")
        or to:match("efforts at (.-) are taking") or to:match("declare (.-) clear of")
    if not w then return "", "" end
    local stn, sec = w:match("^(.*) in (.-)$")
    if stn then return stn, sec end
    return w, ""
end
-- an epidemic's headline and deck, from its tally (one story, never one row per bulletin)
-- pure: whose council a story's pull quote is signed by - the realm that made the quoted move (th.quoteBy), else the story's
-- first party, else "the realm"
function A.PressQuoteBy(th)
    th = type(th) == "table" and th or {}
    local by = tostring(th.quoteBy or "")
    if by == "" then by = tostring(th.pa or "") end
    return (by ~= "") and by or "the realm"
end

-- pure: a station line's "(kind)" dropped where the name already says it. Live 1108b444: "FRF Split Wharf (wharf) in
-- Tharka's Ravine XVI was destroyed by ..." The MD writes "(kind)" on purpose (the parsers key on ") was destroyed by"),
-- so only the paper's printed headline is tidied; "(defence platform)" after a name without those words stays.
function A.PressTidyHead(t)
    if type(t) ~= "string" then return t end
    local out = t:gsub("()%s%(([%a ]+)%)", function(pos, kind)
        local k = kind:lower()
        if t:sub(1, pos - 1):lower():sub(-#k) == k then return "" end
    end)
    return out
end

function A.PressPlagueWords(ns, nc, stage, first, na)
    ns, nc, na = tonumber(ns) or 0, tonumber(nc) or 0, tonumber(na)
    if stage == "allclear" then
        return "The epidemic is over", (ns > 0) and ("It struck " .. ns .. (ns == 1 and " station" or " stations") .. " before it was beaten.") or ""
    end
    local head
    if ns <= 1 then head = first and ("Outbreak aboard " .. first) or "An outbreak is spreading"
    else head = "Epidemic spreads to " .. ns .. " stations" end
    local deck = (first and ns > 1) and ("It began aboard " .. first .. ".") or ""
    if nc > 0 then deck = deck .. (deck ~= "" and " " or "") .. nc .. (nc == 1 and " station has" or " stations have") .. " been declared clear." end
    if na and na > 0 and nc > 0 then deck = deck .. " " .. na .. (na == 1 and " is" or " are") .. " still fighting it." end
    if stage == "peak" then deck = deck .. (deck ~= "" and " " or "") .. "Medical services are overwhelmed." end
    return head, deck
end

-- #901 5.1 the threads. evts oldest first (the ledger's own order); nowh = the game hour now.
function A.PressThreads(evts, nowh)
    nowh = tonumber(nowh) or 0
    local quiet = tonumber(P.quietH) or 24
    local live, all = {}, {}
    local ep, epN = nil, 0
    local typed, wire = 0, 0
    for _, e in ipairs(type(evts) == "table" and evts or {}) do
        local vis = A.PressPublic(e)
        local u = vis and A.PressSubtype(e) or nil
        if vis and not u then wire = wire + 1 end
        if u then
            typed = typed + 1
            local c = CAT[u]
            -- a crisis row's a/b are a station and a sector, not realms
            local realmRow = c[3] ~= "grid" and c[3] ~= "yard"
            local ca = realmRow and A.PressCanon(e.af or e.a) or ""
            local cb = realmRow and A.PressCanon(e.bf or e.b) or ""
            local stn, sec = tostring(e.stn or ""), tostring(e.sec or "")
            if c[3] == "plague" and stn == "" then stn, sec = A.PressPlaguePlace(e.to) end
            local key
            if c[3] == "plague" then
                if P.plagueOne == false then
                    key = "plague:" .. tostring(e.n or #all)
                else
                    if u == "outbreak" or not ep then epN = epN + 1; ep = "plague:" .. tostring(e.ep or e.n or epN) end
                    key = ep
                end
            else
                key = threadKey(c[3], ca, cb, e, u)
            end
            local th = live[key]
            -- a story that ended stays ended; a new happening starts a new one. live 242: one peace drew two cards ("made peace",
            -- then "ended their war" the same hour) - a closing report within the hour of the close that ended the story joins it
            if th and th.closed and not (c.close and ((tonumber(e.d) or 0) - (tonumber(th.last) or 0)) <= 1) then th = nil end
            if not th then
                local pa, pb, place = realmRow and partyName(e.af or e.a) or "", realmRow and partyName(e.bf or e.b) or "", nil
                -- live 242: "Zyarth Patriarchy vs Family Zhin" - a battle row's b is the sector, not a realm
                if c[3] == "combat" and tostring(e.bf or "") == "" and tostring(e.b or "") ~= "" then
                    local sides = A.PressBattleSides(e.to)
                    -- live 243: "vs" only between exactly two sides; three or more are listed - the line does not say who fought whom
                    if sides and #sides == 2 then pa, pb = sides[1], sides[2]
                    elseif sides and #sides > 2 then pa, pb = table.concat(sides, ", ", 1, #sides - 1) .. " and " .. sides[#sides], ""
                    else pb, place = "", tostring(e.b) end
                end
                th = { key = key, fam = c[3], sec = c[1], items = {}, w = 0, first = tonumber(e.d) or 0, ca = ca, cb = cb,
                       pa = pa, pb = pb, place = place,
                       war = false, closed = false, claim = false, you = false }
                live[key] = th
                all[#all + 1] = th
            end
            local l = line(e, partyName(e.a), partyName(e.b))
            -- by: the realm whose council made this move and speaks its statement (the headline's own first party)
            th.items[#th.items + 1] = { u = u, d = tonumber(e.d) or 0, n = e.n, head = l and A.PressTidyHead(l.head) or nil, body = l and l.body or "",
                                        st = e.st, stn = stn, sec = sec, by = realmRow and partyName(e.af or e.a) or "" }
            th.last = tonumber(e.d) or 0
            th.sec = c[1]   -- a story is filed where its latest development belongs (a war's peace offer is DIPLOMACY)
            if ca == "player" or cb == "player" or e.org == "player" then th.you = true end
            if c[2] > th.w then th.w = c[2] end
            if c.war then th.war = true; th.warSince = th.warSince or (tonumber(e.d) or 0) end
            if vis == "claim" then th.claim = true end
            if c.close then th.closed = true end
            if c[3] == "plague" and c.close and ep == key then ep = nil end
        end
    end
    local out = {}
    for _, th in ipairs(all) do
        local n = #th.items
        local last = th.items[n]
        -- aggregation (#901 5.2): +1 for each further report of weight 4+, at most +3
        local agg = 0
        for i = 1, n - 1 do if (CAT[th.items[i].u] or {})[2] and CAT[th.items[i].u][2] >= 4 then agg = agg + 1 end end
        if agg > 3 then agg = 3 end
        th.n = n
        th.age = math.max(0, nowh - (th.last or 0))
        th.since = math.max(0, nowh - (th.first or 0))
        th.developing = (not th.closed) and n > 1 and th.age <= quiet
        th.open = (not th.closed) and th.age <= quiet
        th.stage = last.u
        th.score = (math.min(10, th.w + agg)) * (th.you and 2 or stake(th.ca, th.cb)) * freshness(th.age)
        -- the story's headline and deck: the newest composed report
        for i = n, 1, -1 do
            if th.items[i].head then th.head, th.deck = th.items[i].head, th.items[i].body; break end
        end
        if th.fam == "plague" then
            local ns, nc, stage, first, na = plagueState(th.items)
            th.struck, th.cleared, th.stage, th.fighting = ns, nc, stage, na
            th.head, th.deck = A.PressPlagueWords(ns, nc, stage, first, na)
        end
        for i = n, 1, -1 do
            -- live 228: Argon's reparations demand was signed "the council of Terran Protectorate" - the thread's first party,
            -- who declared the war - not the realm that said it
            if th.items[i].st and th.items[i].st ~= "" then th.quote, th.quoteBy = th.items[i].st, th.items[i].by; break end
        end
        -- a council move's composed body IS its statement in quotes: the quote is printed once, as the pull quote
        if th.quote and th.deck == ('"' .. th.quote .. '"') then th.deck = "" end
        -- a war story with nothing else to say carries one fact from the record: how long the war has run
        if (th.deck or "") == "" and th.war and not th.closed and th.warSince then
            local hw = math.max(0, nowh - th.warSince)
            -- live 227: "They have been at war for 1 hours." - one hour is singular, and under an hour says so
            local n, unit = (hw < 48) and math.floor(hw) or math.floor(hw / 24), (hw < 48) and "hour" or "day"
            th.deck = (hw < 1) and "They have been at war for less than an hour."
                or ("They have been at war for " .. n .. " " .. unit .. ((n == 1) and "" or "s") .. ".")
        end
        local lastCat = CAT[last.u] or {}
        th.tags = {}
        if th.closed and th.fam == "conflict" then th.tags[#th.tags + 1] = "PEACE"
        elseif th.war and not th.closed then th.tags[#th.tags + 1] = "AT WAR" end
        if lastCat.ask and not th.closed then th.tags[#th.tags + 1] = "AWAITING ANSWER"; th.asked = last.d end
        if th.claim then th.tags[#th.tags + 1] = "ANNOUNCED" end
        if th.fam == "plague" then
            th.tags[#th.tags + 1] = (th.stage == "allclear" and "ALL CLEAR") or (th.stage == "peak" and "AT ITS PEAK")
                or ((th.stage == "contained" or th.stage == "sitecleared") and "EASING") or "SPREADING"
        end
        if th.head or th.fam == "plague" then out[#out + 1] = th end
    end
    table.sort(out, function(x, y)
        if x.score ~= y.score then return x.score > y.score end
        return (x.last or 0) > (y.last or 0)
    end)
    local cap = tonumber(P.maxThreads) or 40
    while #out > cap do table.remove(out) end
    A._pressStat = { typed = typed, wire = wire, threads = #out }
    return out
end

-- PASSIVE-GALAXY (4), Ken 2026-11-08: THE GALAXY THIS WEEK - what moved and what held, from the public record only. Council
-- sittings are public (the DOSSIER shows every one, holds included); spy sittings are secret and never read here.
P.weekDays = P.weekDays or 3   -- SETTINGS SOCIAL > THE PRESS "The week covers": 1 / 3* / 7 days of game time
-- pure: book = the councils' sittings (aic_influence), threads = PressThreads, feudEv = FeudPressEvents; nowT seconds, nowH hours
function A.PressWeek(book, threads, feudEv, nowT, nowH, days)
    days = tonumber(days) or tonumber(P.weekDays) or 3
    nowT, nowH = tonumber(nowT) or 0, tonumber(nowH) or 0
    local spanS, spanH = days * 86400, days * 24
    local W = { days = days, sat = 0, held = 0, moved = {}, heldBy = {}, heldOrder = {}, wars = {}, peace = {}, waiting = {},
                battles = 0, feudsNew = {}, feudsEnded = {}, heldSaid = {}, heldSaidT = {} }
    for _, e in ipairs(type(book) == "table" and book or {}) do
        if type(e) == "table" and e.fac and (nowT - (tonumber(e.t) or -1e12)) <= spanS then
            W.sat = W.sat + 1
            if e.held or e.kind == "hold" then
                W.held = W.held + 1
                if not W.heldBy[e.fac] then W.heldOrder[#W.heldOrder + 1] = e.fac end
                W.heldBy[e.fac] = (W.heldBy[e.fac] or 0) + 1
                -- DEAD-WORLD 475: the words it held with (the newest), so a hold is told, not only counted
                if tostring(e.said or "") ~= "" and (tonumber(e.t) or 0) >= (W.heldSaidT[e.fac] or -1e18) then
                    W.heldSaid[e.fac], W.heldSaidT[e.fac] = tostring(e.said), tonumber(e.t) or 0
                end
            else
                W.moved[#W.moved + 1] = { fac = e.fac, kind = e.kind, target = e.target, out = e.out, t = tonumber(e.t) or 0, said = e.said }
            end
        end
    end
    -- live #1108b460: "No war began" under a council list that declared one - the paper's event ledger is capped and had dropped
    -- the war; the councils' book remembers. Wars, peace and open asks come from the book; the paper adds what it does not hold.
    local seen = {}
    local function pair(a, b) a, b = tostring(a or ""), tostring(b or ""); return (a < b) and (a .. "|" .. b) or (b .. "|" .. a) end
    local WAR, PEACE, ASK = { declare_war = true }, { accept_peace = true, surrender = true, peace = true },
        { ultimatum = true, seek_peace = true, offer_alliance = true, demand_reparations = true }
    for _, m in ipairs(W.moved) do
        local out = tostring(m.out or ""):lower()
        if WAR[m.kind] then W.wars[#W.wars + 1] = { fac = m.fac, target = m.target, kind = m.kind }; seen["w" .. pair(m.fac, m.target)] = true
        elseif PEACE[m.kind] then W.peace[#W.peace + 1] = { fac = m.fac, target = m.target, kind = m.kind }; seen["p" .. pair(m.fac, m.target)] = true
        elseif ASK[m.kind] and out:find("awaiting", 1, true) then
            W.waiting[#W.waiting + 1] = { fac = m.fac, target = m.target, kind = m.kind, out = m.out }; seen["a" .. pair(m.fac, m.target)] = true
        end
    end
    for _, th in ipairs(type(threads) == "table" and threads or {}) do
        local pk = pair(th.ca, th.cb)
        for _, it in ipairs(th.items or {}) do
            if (nowH - (tonumber(it.d) or -1e9)) <= spanH and it.head then
                if (it.u == "war" or it.u == "declare_war") and not seen["w" .. pk] then W.wars[#W.wars + 1] = it.head; seen["w" .. pk] = true
                elseif (it.u == "peace" or it.u == "accept_peace" or it.u == "surrender") and not seen["p" .. pk] then W.peace[#W.peace + 1] = it.head; seen["p" .. pk] = true
                elseif th.fam == "combat" then W.battles = W.battles + 1 end
            end
        end
        if th.asked and not th.closed and (nowH - (tonumber(th.asked) or -1e9)) <= spanH and th.head and not seen["a" .. pk] then
            W.waiting[#W.waiting + 1] = th.head; seen["a" .. pk] = true
        end
    end
    for _, e in ipairs(type(feudEv) == "table" and feudEv or {}) do
        if (nowH - (tonumber(e.d) or -1e9)) <= spanH then
            if e.u == "feud" then W.feudsNew[#W.feudsNew + 1] = e.head elseif e.u == "feud_down" then W.feudsEnded[#W.feudsEnded + 1] = e.head end
        end
    end
    return W
end
-- pure: the week's words, section by section ({ { title, { lines } } }); names through nameOf(id) and moves through moveOf(kind, target)
function A.PressWeekLines(W, nameOf, moveOf)
    nameOf = nameOf or function(x) return tostring(x) end
    local span = (W.days == 1) and "the last day" or ("the last " .. W.days .. " days")
    local out = {}
    -- live #1108b462: "declare war on Argon Federation - war declared on Argon Federation" said it twice; a result that names the
    -- other realm stands alone, else the move and its result
    local function moved(x)
        local o = tostring(x.out or "")
        local tn = x.target and tostring(nameOf(x.target)) or ""
        if o ~= "" and tn ~= "" and o:find(tn, 1, true) then return nameOf(x.fac) .. ": " .. o end
        return nameOf(x.fac) .. ": " .. ((moveOf and moveOf(x.kind, x.target)) or tostring(x.kind or "?"):gsub("_", " "))
            .. ((o ~= "") and (" - " .. o) or "")
    end
    local c = {}
    if W.sat == 0 then
        c[1] = "No council sat in " .. span .. "."
    else
        c[1] = "The councils sat " .. W.sat .. ((W.sat == 1) and " time" or " times") .. ": " .. #W.moved .. ((#W.moved == 1) and " move, " or " moves, ")
            .. W.held .. " held."
        for _, m in ipairs(W.moved) do
            c[#c + 1] = moved(m)
            if tostring(m.said or "") ~= "" then c[#c + 1] = '    "' .. tostring(m.said) .. '"' end   -- DEAD-WORLD 475: in its own words
        end
        if #W.heldOrder > 0 then
            local h = {}
            for _, f in ipairs(W.heldOrder) do h[#h + 1] = nameOf(f) .. ((W.heldBy[f] > 1) and (" (" .. W.heldBy[f] .. ")") or "") end
            c[#c + 1] = "Held: " .. table.concat(h, ", ") .. "."
            for _, f in ipairs(W.heldOrder) do
                local hs = W.heldSaid and tostring(W.heldSaid[f] or "") or ""
                if hs ~= "" then c[#c + 1] = "    " .. nameOf(f) .. ' held: "' .. hs .. '"' end
            end
        end
    end
    out[#out + 1] = { "THE COUNCILS", c }
    -- a book row is { fac, target, kind[, out] }; a paper row is its headline
    local function said(x, verb)
        if type(x) ~= "table" then return tostring(x) end
        if verb then return nameOf(x.fac) .. " " .. verb .. " " .. nameOf(x.target) end
        return moved(x)
    end
    local wp = {}
    for _, s in ipairs(W.wars) do wp[#wp + 1] = said(s, "declared war on") end
    for _, s in ipairs(W.peace) do wp[#wp + 1] = said(s, "made peace with") end
    if #wp == 0 then wp[1] = "No war began and no peace was made." end
    out[#out + 1] = { "WAR AND PEACE", wp }
    local wt = {}
    for _, s in ipairs(W.waiting) do wt[#wt + 1] = said(s) end
    if #wt == 0 then wt[1] = "Nothing waits on an answer." end
    out[#out + 1] = { "WAITING ON AN ANSWER", wt }
    local fd = {}
    for _, s in ipairs(W.feudsNew) do fd[#fd + 1] = s end
    for _, s in ipairs(W.feudsEnded) do fd[#fd + 1] = s end
    if #fd == 0 then fd[1] = "No new feud between captains, and none ended." end
    out[#out + 1] = { "FEUDS", fd }
    out[#out + 1] = { "THE FRONTS", { (W.battles == 0) and "No major battle was reported." or (W.battles .. ((W.battles == 1) and " major battle was" or " major battles were") .. " reported.") } }
    return out, span
end

-- the front page (the approved concept): a lead, up to four second stories, the desks and the ticker. Every story appears once.
function A.PressFront(threads)
    local f = { lead = nil, second = {}, front = {}, outbreak = {}, supply = {}, ticker = {} }
    local used = {}
    for _, th in ipairs(type(threads) == "table" and threads or {}) do
        if th.w >= 6 and th.fam ~= "plague" then f.lead = th; used[th] = true; break end
    end
    if not f.lead and threads and threads[1] then f.lead = threads[1]; used[threads[1]] = true end
    for _, th in ipairs(threads or {}) do
        if not used[th] and th.fam ~= "plague" and #f.second < 4 and th.score >= 2 then f.second[#f.second + 1] = th; used[th] = true end
    end
    for _, th in ipairs(threads or {}) do
        if not used[th] then
            if th.fam == "plague" then
                if #f.outbreak < 3 then f.outbreak[#f.outbreak + 1] = th; used[th] = true end
            elseif th.sec == "MILITARY" then
                if #f.front < 4 then f.front[#f.front + 1] = th; used[th] = true end
            elseif th.sec == "ECONOMIC" then
                if #f.supply < 4 then f.supply[#f.supply + 1] = th; used[th] = true end
            end
        end
    end
    for _, th in ipairs(threads or {}) do
        if th.w >= 7 and th.age <= 6 and #f.ticker < 3 then f.ticker[#f.ticker + 1] = th end
    end
    return f
end

-- the threads of one section (the concept's WAR / DIPLOMACY / ECONOMY / SOCIETY pages), best first
function A.PressSection(threads, sec)
    local out = {}
    for _, th in ipairs(type(threads) == "table" and threads or {}) do
        if th.sec == sec then out[#out + 1] = th end
    end
    return out
end

log("aic_press_data.lua loaded catalogue=" .. (function() local n = 0; for _ in pairs(CAT) do n = n + 1 end; return n end)())
