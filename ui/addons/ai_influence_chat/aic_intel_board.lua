-- aic_intel_board.lua - UI-21 THE INTEL BOARD, the facts (the approved "AiLive UI - Every Screen" canvas, Intel artboard: what you
-- know and who is watching). Pure: every function takes the stores it reads and returns plain rows; aic_intel_boardui.lua draws
-- them. Who reads it: the INTEL tab (BOARD look), the player. Every word comes from an owner:
--   HEADER            your agents in place (the aic_agents card), the espionage switch, your security (counter-intelligence's open
--                     files) and how fast what you know fades (INTEL_DECAY_PER_DAY)
--   YOUR NETWORK      the agents card (#290-s5): name, realm, post, access, cover (exposure), reports
--   WHAT YOU KNOW     the ledger (_intelMirror + IntelAssess): what, about whom, how you got it, how sure, how old
--   COUNTER-INTEL     the persons-of-interest file (aic_ci.lua): open / pursued / caught, and the security log from its own dates
-- Fog of war (Ken 2026-10-26: game-facing intel is your agents and your counter-intelligence): nothing an AI realm holds that you
-- never found out; whether a secret you hold is a lie is never shown (`lie` is the world's truth, not yours) - a dispute is,
-- because your own sources disagree. A mod day is one game hour (GameDay), as everywhere in the mod.
-- Not drawn until a backend exists (UI-21 gaps): TASK / RECALL an agent, what your officers need to know, the canary trap, who
-- else knows an item and what it is worth, SELL / SHARE / BRIEF.
-- SETTINGS > OTHER > INTERFACE "Intel screen": BOARD (default) / CLASSIC (today's tab, unchanged).
AI_Influence = AI_Influence or {}
local A = AI_Influence
A.INTB = A.INTB or { look = 1 }
A.INTB.MAX_AGENTS, A.INTB.MAX_LEDGER, A.INTB.MAX_FILES, A.INTB.MAX_LOG = 12, 40, 8, 10

local function s(x) return tostring(x == nil and "" or x) end
local function realm(nameOf, id, dflt)
    id = s(id)
    if id == "" then return dflt or "?" end
    local n = nameOf and nameOf(id)
    return (n and n ~= "") and n or id
end

-- ---------------------------------------------------------------- HEADER
-- agents = the agents card's list, poi = the CI file, on = espionage switch, decay = points a day
function A.IntelBoardHeader(agents, poi, on, decay)
    local placed, quiet = 0, 0
    for _, a in ipairs(type(agents) == "table" and agents or {}) do
        if type(a) == "table" and a.st ~= "burned" then placed = placed + 1; if a.st == "suspect" then quiet = quiet + 1 end end
    end
    local open, pursued = 0, 0
    for _, p in pairs(type(poi) == "table" and poi or {}) do
        if type(p) == "table" and (p.st == "at large" or p.st == "pursued") then open = open + 1; if p.st == "pursued" then pursued = pursued + 1 end end
    end
    local sec = (open > 0)
        and { word = "ON ALERT", col = "bad", why = open .. ((open == 1) and " open file" or " open files") .. ((pursued > 0) and (", " .. pursued .. " pursued") or "") }
        or { word = "CALM", col = "good", why = "no foreign agent on file is at large" }
    return { placed = placed, quiet = quiet, esp = (on == false) and "OFF" or "ON", sec = sec,
             fade = "what you know fades: about " .. math.floor(tonumber(decay) or 6) .. "% of its certainty an hour" }   -- TIME-WORDS (DEC-111): IntelAssess takes it off per game hour (live 271: "1 h ago" at 94%)
end

-- ---------------------------------------------------------------- YOUR NETWORK
local TIER = { low = "on the edges", med = "mid-ranking", high = "senior" }
-- pure: how his cover stands, from the exposure contest (aic_uix EspionageTick: 4 = he goes quiet, 8 = burned)
function A.IntelBoardCover(a)
    if type(a) ~= "table" then return "?", "dim" end
    if a.st == "burned" then return "BURNED", "bad" end
    if a.st == "suspect" then return "gone quiet - someone may be watching", "warn" end
    local e = tonumber(a.exp)
    if e == nil then e = math.floor((tonumber(a.risk) or 5) / 12) end
    if e <= 1 then return "deep", "good" elseif e < 4 then return "holding", "accent" end
    return "wearing thin", "warn"
end
-- -> rows: agents in place first (by reports), the burned after them
function A.IntelBoardAgents(agents, nameOf, max)
    max = tonumber(max) or A.INTB.MAX_AGENTS
    local out = {}
    for _, a in ipairs(type(agents) == "table" and agents or {}) do
        if type(a) == "table" then
            local cov, col = A.IntelBoardCover(a)
            local dom = s(a.dom):gsub(",", ", ")
            out[#out + 1] = { id = s(a.id), name = s(a.nm ~= nil and a.nm or "an agent"), realm = realm(nameOf, a.fac, "a foreign realm"),
                              post = s(a.role ~= nil and a.role or "crew"),
                              access = (TIER[s(a.tier)] or s(a.tier)) .. ((dom ~= "") and (" - " .. dom) or ""),
                              cover = cov, coverCol = col, reports = tonumber(a.n) or 0, burned = a.st == "burned", since = tonumber(a.d) }
        end
    end
    table.sort(out, function(x, y)
        if x.burned ~= y.burned then return not x.burned end
        if x.reports ~= y.reports then return x.reports > y.reports end
        return x.name < y.name
    end)
    while #out > max do table.remove(out) end
    return out
end

-- ---------------------------------------------------------------- WHAT YOU KNOW
A.INTB.FILTERS = { "ALL", "SEEN", "COUNCIL", "SECRETS", "TRADE", "ON YOU" }   -- SEEN / COUNCIL: INTEL-WHAT-YOU-SAW slices 1-2 (aic_seen.lua)
local function kindOf(sec)
    if s(sec.about) == "player" or s(sec.k) == "held" then return "ON YOU" end
    if s(sec.k) == "trade" then return "TRADE" end
    if s(sec.k) == "seen" then return "SEEN" end
    if s(sec.k) == "council" then return "COUNCIL" end
    return "SECRETS"
end
local HOW = { agent = "your agent", bribed = "bribed out of", coerced = "forced out of", deceived = "let slip by",
              bought = "bought" }
-- pure: how you got it, in words; names = { [token or agent id] = name } (the agents card and your correspondents)
function A.IntelBoardHow(sec, names)
    local who = names and names[s(sec.srcNpc)] or nil
    local how = s(sec.how)
    if how == "agent" then return who and (who .. ", your agent") or "one of your agents" end
    if how == "bribed" or how == "coerced" or how == "deceived" then return HOW[how] .. " " .. (who or "a contact") end
    if how == "bought" then return "bought" end
    if s(sec.k) == "trade" then return "seen on the market" end
    if s(sec.k) == "seen" then
        local byN = names and names[s(sec.by)] or nil   -- 630: the ship by name when the roster knows its code (live: "seen by KGB-762")
        return "seen by " .. ((byN and s(byN) ~= "") and s(byN) or ((s(sec.by) ~= "") and s(sec.by) or "one of your ships"))
    end
    if s(sec.k) == "council" then return "told to you by " .. ((s(sec.by) ~= "") and s(sec.by) or "a council") end
    return who or "a contact"
end
-- pure (live 264): the CLASSIC intel ledger's SOURCE cell. It printed the raw realm id ("xenon"); a realm is named, a sighting says
-- which ship saw it, an item held on you says who holds it. -> text, and whether it is held on you (drawn red)
function A.IntelClassicSource(sec, nameOf)
    local function nm(id)
        id = s(id)
        if id == "" then return "" end
        local n = nameOf and nameOf(id) or nil
        return (n ~= nil and s(n) ~= "") and s(n) or id
    end
    local org = (s(sec.org) ~= "") and sec.org or sec.src
    if s(sec.about) == "player" or s(sec.k) == "held" then
        local who = nm(org)
        return "Held on you: " .. ((who ~= "") and who or "someone"), true
    end
    if s(sec.k) == "seen" then return "seen by " .. ((s(sec.by) ~= "") and s(sec.by) or "your ships"), false end
    return nm((s(sec.src) ~= "") and sec.src or sec.org), false
end
-- pure: what an item is about - its realm; a market item has none, so where it was seen (live 178: "?" on every trade row)
function A.IntelBoardAbout(sec, nameOf)
    if s(sec.src) ~= "" then return realm(nameOf, sec.src, "?") end
    if s(sec.sta) ~= "" or s(sec.sec) ~= "" then return (s(sec.sec) ~= "") and s(sec.sec) or s(sec.sta) end
    return "-"
end
-- pure (TIME-WORDS, DEC-111, Ken 2026-11-05): an item's age (IntelAssess: the ledger's HOUR clock, live 268 "31d" at game hour 43)
-- reads as how long ago, as FLEET does ("this hour", "31 h ago", "3 days ago"). A.TimeAgo (aic_fleet_board.lua) is read at call
-- time; without it the hours are given plainly. Unknown or negative -> "".
function A.IntelAgo(hours)
    local h = tonumber(hours)
    if h == nil or h < 0 then return "" end
    if A.TimeAgo then return A.TimeAgo(h) end
    return math.floor(h) .. " h ago"
end
-- secs = the ledger, assess = IntelAssess, filter = one of FILTERS. -> rows newest first, and counts per filter
function A.IntelBoardLedger(secs, assess, filter, nameOf, names, max)
    max = tonumber(max) or A.INTB.MAX_LEDGER
    filter = s(filter ~= nil and filter or "ALL")
    local rows, counts = {}, { ALL = 0, SEEN = 0, COUNCIL = 0, SECRETS = 0, TRADE = 0, ["ON YOU"] = 0 }
    for i = #(type(secs) == "table" and secs or {}), 1, -1 do
        local sec = secs[i]
        if type(sec) == "table" then
            local kd = kindOf(sec)
            counts.ALL, counts[kd] = counts.ALL + 1, (counts[kd] or 0) + 1
            if (filter == "ALL" or filter == kd) then   -- 630: every match is read, ordered by its age, then cut to max
                local age, eff, fresh, conf = 0, 0, "?", "?"
                if assess then age, eff, fresh, conf = assess(sec) end
                eff = tonumber(eff) or 0
                rows[#rows + 1] = { sid = s(sec.sid), kind = kd, age = tonumber(age) or 0, ago = A.IntelAgo(age), fresh = s(fresh), eff = eff, conf = s(conf),
                                    col = (eff >= 60 and "good") or (eff >= 25 and "accent") or "dim",
                                    what = s(sec.tt ~= nil and sec.tt or (sec.ware or sec.sid)),
                                    about = A.IntelBoardAbout(sec, nameOf), src = A.IntelBoardHow(sec, names),
                                    n = tonumber(sec.n) or 1, disputed = sec.disputed and true or false, ord = #rows + 1 }
            end
        end
    end
    -- CLAUDE (Codex paused) 630 (live 2026-11-13: "newest first", and a sighting renewed "this hour" sat under one "9 h ago"): the
    -- list came in the order things were FIRST learned. It is ordered by the age it shows; equal ages keep that first order.
    table.sort(rows, function(a, b)
        if a.age ~= b.age then return a.age < b.age end
        return a.ord < b.ord
    end)
    while #rows > max do table.remove(rows) end
    return rows, counts
end
-- ================================================================ WHAT YOU KNOW + WHO WANTS IT + OFFER IT (canvas IntelKnow)
-- INTEL-WHAT-YOU-SAW (DEC-107). Ken approved the canvas 2026-11-05 (DEC-109) WITHOUT a money column, and DEC-108 (A): what a
-- realm gives for intelligence is FAVOUR, never credits. BrokerIntel (aic_uix.lua) pays that favour by who already knows it
-- (IntelMarketValue); these rows say how much an item MATTERS to each realm - their reason to take it - from facts only:
--   the realm it is about, or one that already holds it            -> NOTHING (BrokerIntel refuses / the sale collapses)
--   a market price, or what a realm holds on you                    -> NOTHING
--   under 15% sure (BrokerIntel takes nothing under 15)             -> NOTHING, "too old to act on"
--   at war with the realm it is about (census: _strat[fid].wars)    -> HIGH
--   (live 272: a Xenon raid in Argon Prime read HIGH for all 15 realms - everyone is at war with the Xenon and Kha'ak, so for them
--    the war says nothing: when the sector's owner is known, the realm whose space it is gets HIGH, "in their own space", and the
--    others at war with them SOME, "not their space"; a sighting of any other realm keeps the war rule)
--   hostile to it (census relation <= -0.1, X4's hostile band)      -> SOME
--   otherwise                                                       -> LITTLE
--   under 30% sure, or two or more realms already knowing it, each lower it one step; a realm whose census is unread -> "?"
-- realms = { { fid, name } } (DOSSIER's list; the Xenon and Kha'ak keep no diplomacy and are skipped), pics = A._strat,
-- knownBy = realm ids (IntelKnownBy), eff = how sure now, secOwner = { [sector name] = owner realm id } or nil (unknown).
-- -> rows { fid, realm, val, why, can, own } best first (the sector's owner first among equals); can = worth offering at all
A.INTB.MIN_EFF = 15
local WSTEP = { "HIGH", "SOME", "LITTLE", "NOTHING" }
local WRANK = { HIGH = 1, SOME = 2, LITTLE = 3, NOTHING = 4 }
local NODIP = { xenon = true, khaak = true }
function A.IntelWorth(sec, realms, pics, knownBy, eff, nameOf, secOwner)
    local out = {}
    if type(sec) ~= "table" then return out end
    local kd, subj = kindOf(sec), s(sec.src)
    local sname = realm(nameOf, subj, "them")
    local known, nk = {}, 0
    for _, f in ipairs(type(knownBy) == "table" and knownBy or {}) do if not known[s(f)] then known[s(f)] = true; nk = nk + 1 end end
    eff = tonumber(eff) or 0
    local owner = (type(secOwner) == "table" and s(sec.sec) ~= "") and secOwner[s(sec.sec)] or nil
    for _, r in ipairs(type(realms) == "table" and realms or {}) do
        local fid = s(type(r) == "table" and r.fid or "")
        if fid ~= "" and fid ~= "player" and not NODIP[fid] then
            local val, why
            if kd == "TRADE" then val, why = "NOTHING", "a market price - known to everyone who docks there"
            elseif kd == "ON YOU" then val, why = "NOTHING", "what a realm holds on you is not yours to sell"
            elseif subj == "" then val, why = "NOTHING", "it is about nobody they deal with"
            elseif fid == subj then val, why = "NOTHING", "it is their own business"
            elseif known[fid] then val, why = "NOTHING", "they already know"
            elseif eff < A.INTB.MIN_EFF then val, why = "NOTHING", "too old to act on"
            else
                local pic = (type(pics) == "table") and pics[fid] or nil
                local war, rel = false, nil
                if type(pic) == "table" then
                    for _, w in ipairs(type(pic.wars) == "table" and pic.wars or {}) do if type(w) == "table" and s(w.enemy) == subj then war = true end end
                    rel = (type(pic.rels) == "table") and tonumber(pic.rels[subj]) or nil
                end
                -- live 273: whose space it is comes from the engine, so the owner rule does not wait for the census picture
                if owner ~= nil and s(owner) == fid then val, why = "HIGH", sname .. " in their own space"
                elseif type(pic) ~= "table" then val, why = "?", "where they stand is not known yet"
                elseif war and NODIP[subj] and owner ~= nil then val, why = "SOME", "at war with " .. sname .. ", but not their space"
                elseif war then val, why = "HIGH", "at war with " .. sname
                elseif rel and rel <= -0.1 then val, why = "SOME", "no friend of " .. sname
                else val, why = "LITTLE", "nothing much to them" end
                if val ~= "?" and eff < 30 and WRANK[val] < 4 then val, why = WSTEP[WRANK[val] + 1], why .. "; going stale" end
                if val ~= "?" and nk >= 2 and WRANK[val] < 4 then val, why = WSTEP[WRANK[val] + 1], why .. "; " .. nk .. " realms already know" end
            end
            out[#out + 1] = { fid = fid, realm = s(r.name ~= nil and r.name or realm(nameOf, fid, fid)), val = val, why = why, can = (val ~= "NOTHING"),
                              own = (owner ~= nil and s(owner) == fid) }
        end
    end
    table.sort(out, function(a, b)
        local ra, rb = WRANK[a.val] or 2.5, WRANK[b.val] or 2.5
        if ra ~= rb then return ra < rb end
        if a.own ~= b.own then return a.own end
        return a.realm < b.realm
    end)
    return out
end
-- pure: WHO ELSE KNOWS, by name (knownBy = IntelKnownBy's realm ids)
function A.IntelWhoElse(knownBy, nameOf)
    local n = {}
    for _, f in ipairs(type(knownBy) == "table" and knownBy or {}) do n[#n + 1] = realm(nameOf, f, f) end
    if #n == 0 then return "Nobody else has it" end
    if #n == 1 then return n[1] .. " has it too" end
    if #n == 2 then return n[1] .. " and " .. n[2] .. " have it too" end
    return n[1] .. ", " .. n[2] .. " and " .. (#n - 2) .. " more have it too"
end
-- pure: THE RISK, as md espionage_broker carries it out: a traced sale costs your standing with the realm it is about
-- (-0.06, "<realm> knows what you sold"); a fresher, surer item is likelier to be traced (BrokerIntel's blowback chance)
function A.IntelRisk(sec, buyerName, nameOf)
    if type(sec) ~= "table" then return "" end
    local kd, subj = kindOf(sec), s(sec.src)
    if kd == "TRADE" then return "Known to everyone: nothing to trace, and nothing to gain." end
    if kd == "ON YOU" then return "This is what a realm holds on you. It is not offered." end
    if subj == "xenon" or subj == "khaak" then return "The " .. realm(nameOf, subj, "Xenon") .. " keep no diplomacy: telling of them carries no risk." end
    local sn = realm(nameOf, subj, "the realm it is about")
    return "If " .. sn .. " traces it back to you, your standing with them falls and they learn what you sold"
        .. ((s(buyerName) ~= "") and (" to " .. s(buyerName)) or "") .. ". The fresher and surer it is, the easier it is to trace."
end
-- pure: the line OFFER IT puts in the channel's box - the player's own words to send or rewrite (favour, never a price)
function A.IntelOfferLine(sec, buyerName)
    local tt = s(type(sec) == "table" and (sec.tt or sec.sid) or "")
    return "I have intelligence your council will want: " .. tt .. ". I offer it in return for your favour."
end
-- pure: one item opened - only what the ledger holds (never `lie`)
function A.IntelBoardDetail(sec, assess, nameOf, names)
    if type(sec) ~= "table" then return nil end
    local age, eff, fresh, conf = 0, 0, "?", "?"
    if assess then age, eff, fresh, conf = assess(sec) end
    local out = { what = s(sec.tt ~= nil and sec.tt or sec.sid), lines = {} }
    local function kv(k, v, col) out.lines[#out.lines + 1] = { k = k, v = v, col = col } end
    if s(sec.src) ~= "" then kv("ABOUT", realm(nameOf, sec.src, "?")) end
    kv("HOW YOU GOT IT", A.IntelBoardHow(sec, names))
    kv("HOW SURE", s(conf) .. " (" .. math.floor(tonumber(eff) or 0) .. "%)" .. (((tonumber(sec.n) or 1) > 1) and (", " .. sec.n .. " independent sources") or ""),
       ((tonumber(eff) or 0) >= 60 and "good") or ((tonumber(eff) or 0) >= 25 and "accent") or "dim")
    kv("AGE", A.IntelAgo(age) .. " - " .. s(fresh))   -- TIME-WORDS (DEC-111): how long ago in game hours (was "N days", sweep 234)
    if s(sec.dom) ~= "" then kv("FIELD", s(sec.dom):gsub(",", ", ")) end
    if sec.up and tonumber(sec.up) then kv("PRICE SEEN", math.floor(tonumber(sec.up)) .. " Cr a unit" .. ((s(sec.sta) ~= "") and (" at " .. s(sec.sta)) or "")
        .. ((s(sec.sec) ~= "") and (", " .. s(sec.sec)) or "")) end
    if sec.disputed then kv("SOURCES DISAGREE", (s(sec.alt) ~= "") and ("another source says: " .. s(sec.alt)) or "another source says otherwise", "warn") end
    return out
end

-- ---------------------------------------------------------------- COUNTER-INTELLIGENCE
-- pure: one file's name as counter-intelligence knows it (aic_ci.lua CiDraw's words: the employer once it is established)
-- (a stored name that is the id itself is no name - the realm's name instead, as FacDisplay does)
local function fileLabel(p, nameOf)
    local emp = (s(p.on) ~= "" and s(p.on) ~= s(p.o)) and s(p.on) or realm(nameOf, p.o, "a foreign")
    if p.nm then return s(p.nm) .. (p.att and (" (" .. emp .. ")") or " (employer unknown)") end
    return emp .. " agent"
end
-- poi = the file, who(p) = A.CiWho for the officers approached. -> counts, rows (pursued first, then at large, then closed)
function A.IntelBoardFiles(poi, who, max, nameOf)
    max = tonumber(max) or A.INTB.MAX_FILES
    local counts, list = { open = 0, pursued = 0, caught = 0 }, {}
    for id, p in pairs(type(poi) == "table" and poi or {}) do
        if type(p) == "table" then
            if p.st == "at large" or p.st == "pursued" then counts.open = counts.open + 1 end
            if p.st == "pursued" then counts.pursued = counts.pursued + 1 end
            if p.st == "caught" then counts.caught = counts.caught + 1 end
            list[#list + 1] = { id = id, p = p }
        end
    end
    table.sort(list, function(a, b)
        local ra = (a.p.st == "pursued" and 0) or (a.p.st == "at large" and 1) or 2
        local rb = (b.p.st == "pursued" and 0) or (b.p.st == "at large" and 1) or 2
        if ra ~= rb then return ra < rb end
        return (tonumber(a.p.d or a.p.d0) or 0) > (tonumber(b.p.d or b.p.d0) or 0)
    end)
    local rows = {}
    for _, e in ipairs(list) do
        if #rows >= max then break end
        local p = e.p
        local times = ((tonumber(p.n) or 1) > 1) and (" (" .. p.n .. " times)") or ""
        local st = (p.st == "pursued" and ("pursued by " .. s(type(p.case) == "table" and p.case.nm or "counter-intelligence")))
            or (p.st == "caught" and "caught") or (p.st == "withdrawn" and "withdrawn")
            or (p.burned and "at large - the case was buried") or "at large"
        rows[#rows + 1] = { id = e.id, label = fileLabel(p, nameOf), open = (p.st == "at large" or p.st == "pursued"),
                            what = "approached " .. ((who and who(p)) or "your officers") .. times
                                .. ((type(p.after) == "table" and #p.after > 0) and ("; went after " .. table.concat(p.after, "; ")) or ""),
                            state = st, stateCol = (p.st == "pursued" and "warn") or (p.st == "caught" and "good") or (p.st == "at large" and "bad") or "dim",
                            canPursue = p.st == "at large" }
    end
    return counts, rows
end
-- pure: the security log - each file's own dates, newest first (first report, a later report, a case taken, a capture)
-- now = the ledger's hour clock (A.GameDay): each line says how long ago (TIME-WORDS, DEC-111; was "Day 9"); nil -> no time
function A.IntelBoardLog(poi, who, max, nameOf, now)
    max = tonumber(max) or A.INTB.MAX_LOG
    local ev = {}
    local function add(t, text) if tonumber(t) then ev[#ev + 1] = { t = tonumber(t), text = text } end end
    for _, p in pairs(type(poi) == "table" and poi or {}) do
        if type(p) == "table" then
            local lb = fileLabel(p, nameOf)
            add(p.d0, lb .. " reported approaching " .. ((who and who(p)) or "one of your officers"))
            if tonumber(p.d) and tonumber(p.d0) and tonumber(p.d) > tonumber(p.d0) then add(p.d, lb .. " reported again (" .. (tonumber(p.n) or 2) .. " times in all)") end
            if type(p.case) == "table" then add(p.dp or p.case.d, s(p.case.nm) .. " took the case on " .. lb) end
            if p.st == "caught" then add(p.dc, lb .. " caught") end
        end
    end
    table.sort(ev, function(a, b) return a.t > b.t end)
    while #ev > max do table.remove(ev) end
    for _, e in ipairs(ev) do e.when = (tonumber(now) ~= nil) and A.IntelAgo(tonumber(now) - e.t) or "" end
    return ev
end

if DebugError then DebugError("[AICHAT][INTB] aic_intel_board.lua loaded") end
