-- aic_sa.lua - #894 SELFDEF SLICE 2: THE OFFICER'S DECISION UNDER FIRE (situational awareness).
--
-- Ken 2026-10-27: "If a high ranking officer is attacked, they should trigger a decision/situational awareness turn and it should
-- not occur again for like 5-10 minutes, where they are given the opportunity to decide to defend themselves and how to handle the
-- situation, they should think about their fleet position, their strength and the opposition strength, then decide their COAs,
-- either up the chain of command to their one rank up, or the player, or, they decide for themselves if the threat is high enough
-- and send a sit rep to their superior officer, this is where consolidated reports come into play."
-- And: "high-ranking officers, they maneuver fleets, so they would get the reasoning turn where they get to decide how to lead the
-- fight. Smaller ships just react ... The only thing they might do is give a sit rep ... We have a reports and returns proforma".
--
-- Slice 1 (md/ai_influence_combat.xml Sd_*) is the reflex and answers in about a second. This is the officer on top of it: a
-- Commander or more senior officer whose command comes under fire, who is fired on himself, or who loses a ship gets ONE turn.
-- He reads the facts (MD Sa_facts), picks ONE course from a closed menu built only from what his ships can take now, and writes
-- his SITREP remarks. Code validates his answer, MD carries it out ship by ship (Sa_exec, the Sa_may guard), and his SITREP is
-- built from what actually happened (the receipt rows), never from his answer. If the call fails there is NO DECISION: Slice 1
-- stands and nothing goes out under his name. The player's own orders always stand. Comms range applies to every word.
-- Spec: SELFDEF slice 2 (Notion #894). Gate: tools/sagate_test.py. Runtime log gate: tools/salogcheck.py.

local A = rawget(_G, "AI_Influence") or {}
AI_Influence = A

local function now() return (A.GameSeconds and A.GameSeconds()) or 0 end   -- game seconds (MD stamps the same clock)
-- real seconds: how long a call to the model has been in flight (SETA does not speed up the model; law review #4)
local function rnow()
    local ok, t = pcall(function() return GetCurRealTime and GetCurRealTime() end)
    t = ok and tonumber(t) or nil
    return t or now()
end
local function log(m) if DebugError then DebugError("[AICHAT][SA] " .. tostring(m)) end end
-- the runtime log gate (salogcheck) reads Lua lines by the GAME clock: each SA line carries g=<game seconds>
local function slog(m) log(tostring(m) .. " g=" .. tostring(now())) end

A.SA_CFG = { on = true, cool = 420, budget = 6, window = 600, stale = 90, refreshMax = 20, waitFacts = 5, unodir = 120,
             ally = true, gap = 60, nodec = 120, tokens = 700, maxOpts = 9, qMax = 12, heldMax = 8, outMax = 1800,
             minReason = 12, minSitrep = 20,
             -- REPORTS R3b: how long a superior gathers his officers' reports before his one consolidated SITREP goes up (game s)
             consWindow = 420,
             -- UNDER FIRE (act or ask, and the facts' "firing"): fired on in the last fireLive s, or a ship lost in the last lossLive s
             fireLive = 60, lossLive = 120,
             -- a call in flight is given up after busyReal REAL seconds (the front slot's own 150 s is real time too; game seconds
             -- run 10x under SETA: law review #4)
             busyReal = 160,
             -- the state that must outlive a reload (cooldowns, held reports, windows) is saved at most every keepEvery game s
             keepEvery = 10, keepOut = 8, keepSub = 12 }

-- pure: is this officer's command under fire now? (one rule for the menu's act-or-ask and the facts' "firing")
function A.SaUnderFire(fire, lossT, t, cfg)
    cfg = cfg or A.SA_CFG
    fire = tonumber(fire) or -1
    if fire >= 0 and fire <= (cfg.fireLive or 60) then return true end
    return lossT ~= nil and (tonumber(t) or 0) - lossT <= (cfg.lossLive or 120)
end

-- ACT OR ASK (crit1 #12): a course that needs his superior's approval, by rank. Applies to the named rank and every rank below it.
-- Each line is quoted word for word from the rank's own approval list in aic_rank.lua (RANKS, the one source of rank truth);
-- the gate diffs them, so the regulations and this table cannot drift apart.
--   outmatched = the strength band is OUTGUNNED or OVERMATCHED; hostile = the exit's sector owner is at war with the player
A.SA_NEEDS = {
    { coa = "E1", when = "outmatched", rank = "captain",   line = "committing to a major engagement against a superior force" },
    { coa = "W2", when = "always",     rank = "commander", line = "moving the group out of its assigned sector" },
    { coa = "W2", when = "hostile",    rank = "captain",   line = "crossing into hostile territory" },
    { coa = "R1", when = "always",     rank = "commander", line = "moving the group out of its assigned sector" },
}
-- the order kinds MD carries out (Sa_exec); every other course gives no order
A.SA_KINDS = { E1 = "fight", D1 = "defend_area", D2 = "defend_sta", D3 = "defend_ally", W1 = "withdraw", W2 = "regroup", W3 = "dock",
               R1 = "reinforce" }
A.SA_NEXT = { E1 = "press the attack, report", D1 = "hold, report", D2 = "hold, report", D3 = "hold, report",
              W1 = "withdraw, repair, report", W2 = "regroup, then report", W3 = "dock, repair, report",
              R1 = "reinforcements on the way, report", S1 = "keep to standing orders, await support",
              P1 = "keep to standing orders, await your orders", H1 = "keep to standing orders, report", A1 = "carried out, report" }
local SEV = { loss = 3, fire = 2, support = 2, recommend = 2, contact = 1 }

A._sa = { last = {}, reopen = {}, ring = {}, q = {}, busy = nil, wait = nil, out = {}, win = {}, net = { t = -1, secs = {} },
          stats = { calls = 0, valid = 0, nodec = 0, h1fire = 0, coa = {} }, seq = 0, turns = {}, pend = {}, lastId = {}, lossT = {},
          lost = {}, call = {}, notes = {}, deferLog = {},
          -- callSeq fences a late answer (law review #4); secOf: each officer's sector as MD last saw it (fresher than the roster);
          -- keep*: the state card that outlives a reload (engine review #7)
          callSeq = 0, secOf = {}, keepT = -1e9, dirty = false, restored = nil,
          ledger = {}, actTimes = {} }

-- GEMINI SPEC-EMERGENCE-1 E0 (#175): read player's standing intent via Claude's getter only (seed first, ship id fallback; default: defend/engage/sector).
function A.SaStandingIntent(d)
    local def = { mission = "defend", roe = "engage", leash = "sector", set = false }
    local getter = rawget(A, "StandingIntent")
    if type(getter) ~= "function" then return def end
    local function pack(r)
        return {
            mission = tostring(r.mission or def.mission),
            roe = tostring(r.roe or def.roe),
            leash = tostring(r.leash or def.leash),
            set = (r.set == true),
        }
    end
    local function query(k)
        if k == nil or tostring(k) == "" then return nil end
        local ok, res = pcall(getter, tostring(k))
        if ok and type(res) == "table" then return res end
        return nil
    end
    if type(d) == "string" then
        local r = query(d)
        return r and pack(r) or def
    end
    if type(d) == "table" then
        local rSeed = d.seed and query(d.seed) or nil
        if rSeed and rSeed.set == true then return pack(rSeed) end
        local rId = d.id and query(d.id) or nil
        if rId and rId.set == true then return pack(rId) end
        if rSeed and rSeed.set == nil then return pack(rSeed) end
        if rId then return pack(rId) end
        if rSeed then return pack(rSeed) end
    end
    local okNil, rNil = pcall(getter, nil)
    if okNil and type(rNil) == "table" then return pack(rNil) end
    return def
end

-- ---------------------------------------------------------------- small pure helpers
local function trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
-- CODEX report readability: fold supported typography before the established ASCII wire cleanup.
local function asc(s)
    s = tostring(s or "")
    if A.PlainText then s = A.PlainText(s) end
    return (s:gsub("[\128-\255]", ""))
end
local function tokOf(seed)
    seed = tostring(seed or "")
    if seed == "" then return nil end
    return "npc" .. (seed:gsub("%-", "m"))
end
-- "k=v|k=v|plan=<the rest>": plan rides last and takes the rest of the line
local function fields(p)
    local s, f = tostring(p or ""), {}
    local i = s:find("|plan=", 1, true)
    if i then f.plan = s:sub(i + 6); s = s:sub(1, i - 1) elseif s:sub(1, 5) == "plan=" then f.plan = s:sub(6); s = "" end
    for pair in s:gmatch("[^|]+") do
        local k, v = pair:match("^([%w_]+)=(.*)$")
        if k then f[k] = v end
    end
    return f
end
A.SaKv = fields   -- (law review: A.SaFields is the SITREP builder below - one name, one meaning)
-- "a~b~c^a~b~c^" -> { {a, b, c}, ... }
local function recs(s)
    local out = {}
    for rec in tostring(s or ""):gmatch("[^%^]+") do
        local t = {}
        for x in (rec .. "~"):gmatch("([^~]*)~") do t[#t + 1] = x end
        out[#out + 1] = t
    end
    return out
end
local function splitc(s)
    local out = {}
    for x in tostring(s or ""):gmatch("[^:]+") do out[#out + 1] = x end
    return out
end
local function num(x, d) return tonumber(x) or d end

-- the ranks, from the regulations themselves
local function RANKS() local R = A.DoctrineTable and A.DoctrineTable() or nil; return type(R) == "table" and R or {} end
local function rankRow(key) for _, r in ipairs(RANKS()) do if r.key == key then return r end end return nil end
local function rn(key) return (A.RankN and A.RankN(key)) or 0 end
-- D14 (SPEC-AUTH-01 s15): the decision under fire is the POST's - an acting Commander leading a Task Group decides as its Commander
local function rankOf(o, registry)
    local k = (A.CorpsRankOf and A.CorpsRankOf(o, registry)) or "lieutenant"
    return (A.RankPostKey and type(o) == "table" and A.RankPostKey(o.token, k)) or k
end
-- CLAUDE (Codex paused) 593 RANK-STYLE-1 part 1 (Ken 2026-11-12: one officer, two titles on two screens): a report titles an
-- officer who is ACTING above their own rank by the one rule (aic_rank.lua RANK_STYLE: 1 Acting + post rank, 2 own rank, 3 post
-- rank). key = the rank the report shows (the post's, rankOf above); tok = the officer, nil when the report cannot say who
-- -> the officer's own rank key when they hold that post acting, else nil
local function actingOwn(key, tok)
    if not tok or tok == "" or not (A.RankEffective and A.RankPostKey) then return nil end
    local okE, own = pcall(A.RankEffective, tok, nil)
    if not okE or not own or own == key then return nil end
    local okP, post, billet = pcall(A.RankPostKey, tok, own)
    if okP and type(billet) == "table" and post == key then return own end
    return nil
end
local function rtitle(key, tok)
    local r = rankRow(key)
    local t = r and r.title or "Officer"
    local own = actingOwn(key, tok)
    if not own then return t end
    local mode = tonumber(A.RANK_STYLE) or 1
    if mode == 3 then return t end
    if mode == 2 then local o = rankRow(own); return o and o.title or t end
    return "Acting " .. t
end
local function rabbr(key, tok)
    local r = rankRow(key)
    local t = r and r.abbr or "OFF"
    local own = actingOwn(key, tok)
    if not own then return t end
    local mode = tonumber(A.RANK_STYLE) or 1
    if mode == 3 then return t end
    if mode == 2 then local o = rankRow(own); return o and o.abbr or t end
    return "A/" .. t
end
A.SaRankTitle, A.SaRankAbbr = rtitle, rabbr

-- pure: game seconds -> the date-time group of a report, HHH:MM
function A.SaDtg(s)
    s = math.max(0, math.floor(tonumber(s) or 0))
    return string.format("%03d:%02d", math.floor(s / 3600), math.floor((s % 3600) / 60))
end
-- pure: seconds as an officer says them - rounded to 5 s, "more than 10 minutes" above 600 s
function A.SaSecs(s)
    s = tonumber(s) or -1
    if s < 0 then return "an unknown time" end
    if s > 600 then return "more than 10 minutes" end
    return "about " .. math.max(5, math.floor((s + 2.5) / 5) * 5) .. " s"
end

-- ---------------------------------------------------------------- ONE COMMS RULE (crit1 #11)
-- Mirrors MD Sa_link: mode 0 OFF always; ON only the same sector; SATELLITE also when both ends are covered by a station or a
-- satellite of the player's (the player's own end always counts as covered). A missing sector on either side counts as in range,
-- as In_comms_range does. net = { [sector name] = true } from MD's coverage push (AIChat.sa_net).
function A.SaInComms(mode, a, b, net, bPlayer)
    mode = tonumber(mode) or 0
    if mode <= 0 then return true end
    if a == nil or a == "" or b == nil or b == "" or a == b then return true end
    if mode ~= 2 then return false end
    net = type(net) == "table" and net or {}
    return net[a] == true and (bPlayer == true or net[b] == true)
end
local function rangeMode() return tonumber(A.RANGE_MODE) or 0 end
-- an officer's sector as MD last reported it (contact rows, facts: law review) - the roster's can be 10 min old
function A.SaSecOf(tok, maxAge)
    local x = tok and A._sa and A._sa.secOf and A._sa.secOf[tok]
    if x and x.sec and x.sec ~= "" and now() - (tonumber(x.t) or -1e9) <= (maxAge or 120) then return x.sec end
    return nil
end
local function noteSec(tok, sec)
    if tok and sec and sec ~= "" and A._sa and A._sa.secOf then A._sa.secOf[tok] = { sec = sec, t = now() } end
end
local function netSet()
    local n = A._sa.net
    if type(n) == "table" and (tonumber(n.t) or -1) >= 0 and now() - n.t <= 180 then return n.secs or {} end
    return {}   -- coverage older than 3 min: out of comms is the safe answer
end

-- ---------------------------------------------------------------- the events MD sends, parsed (pure)
-- AIChat.sa_contact: key|sec|trig|focus|t|psec|mode|rows=id~seed~cls~fight~may~sd~chain~subs~km~q~pl~pilot~sector^|cmd=id~seed~sec~subs~op~pilot^
function A.SaParseContact(p)
    local f = fields(p)
    if not f.key or f.key == "" then return nil end
    local c = { key = f.key, sec = f.sec or "", trig = f.trig or "fire", focus = f.focus or "", t = num(f.t, 0), psec = f.psec or "",
                mode = num(f.mode, 0), rows = {}, cmds = {} }
    for _, r in ipairs(recs(f.rows)) do
        local row = { id = r[1], seed = r[2] or "", cls = r[3] or "", fight = r[4] == "1", may = r[5] or "", sd = r[6] or "-",
                      chain = splitc(r[7]), subs = num(r[8], 0), km = num(r[9], -1), q = r[10] == "1", pl = r[11] == "1", pilot = r[12] or "", sec = r[13] or "" }
        row.tok = tokOf(row.seed)
        if row.id and row.id ~= "" then c.rows[#c.rows + 1] = row end
    end
    for _, r in ipairs(recs(f.cmd)) do
        if r[1] and r[1] ~= "" then
            c.cmds[r[1]] = { id = r[1], seed = r[2] or "", sec = r[3] or "", subs = num(r[4], 0), op = r[5] == "1", pilot = r[6] or "", tok = tokOf(r[2]) }
        end
    end
    return c
end
-- AIChat.sa_facts (reply to sa_refresh)
function A.SaParseFacts(p)
    local f = fields(p)
    local x = { req = num(f.req, -1), key = f.key or "", gone = f.gone == "1", why = f.why, turn = f.turn or "", sec = f.sec or "",
                t = num(f.t, 0), trig = f.trig or "", psec = f.psec or "", pin = f.pin == "1", mode = num(f.mode, 0), net = f.net == "1",
                fire = num(f.fire, -1), age = num(f.age, 0), plan = trim(f.plan or ""), lost = {}, own = {}, foe = {}, fri = {},
                sta = {}, gate = {}, home = {},
                -- his superior's ship as MD sees it now: in comms (1/0, -1 = not found) and its sector
                supin = num(f.supin, -1), supsec = f.supsec or "" }
    if x.gone then return x end
    local r = recs(f.race)[1]
    if r and #r >= 8 then
        x.race = { oN = num(r[1], 0), oE = num(r[2], 0), oD = num(r[3], 0), tN = num(r[4], 0), tE = num(r[5], 0), tD = num(r[6], 0),
                   tth = num(r[7], 0), tus = num(r[8], 0) }
    end
    local m = recs(f.me)[1]   -- id~name~cls~sec~km~hull~shield~order~posture~may~tlose~on
    if m then
        x.me = { id = m[1], name = m[2] or "", cls = m[3] or "", sec = m[4] or "", km = num(m[5], -1), hull = num(m[6], 0),
                 shield = num(m[7], 0), order = m[8] or "", posture = m[9] or "", may = m[10] or "", tlose = num(m[11], -1), on = m[12] == "1", armament = m[13] or "" }
    end
    for _, o in ipairs(recs(f.own)) do   -- id~name~cls~fight~hull~shield~order~posture~may~sd~sdby~seed~chain~km~wd~led~pilot~subs~armament~engage~area
        x.own[#x.own + 1] = { id = o[1], name = o[2] or "", cls = o[3] or "", fight = o[4] == "1", hull = num(o[5], 0), shield = num(o[6], 0),
                              order = o[7] or "", posture = o[8] or "", may = o[9] or "", sd = o[10] or "-", sdby = o[11] or "",
                              seed = o[12] or "", chain = splitc(o[13]), km = num(o[14], -1), wd = o[15] == "1", led = o[16] or "",
                              pilot = o[17] or "", subs = num(o[18], 0), armament = o[19] or "", tok = tokOf(o[12]),
                              canEngage = o[20] == "1", inArea = o[21] == "1" }
    end
    for _, o in ipairs(recs(f.foe)) do   -- name~owner~cls~n~km~firing~xk
        x.foe[#x.foe + 1] = { name = o[1] or "a hostile", owner = o[2] or "", cls = o[3] or "", n = num(o[4], 1), km = num(o[5], 99),
                              firing = o[6] == "1", xk = o[7] == "1" }
    end
    for _, o in ipairs(recs(f.fri)) do x.fri[#x.fri + 1] = { owner = o[1] or "", n = num(o[2], 0) } end
    for _, o in ipairs(recs(f.sta)) do   -- id~name~kind~km~threat~dock~owner
        x.sta[#x.sta + 1] = { id = o[1], name = o[2] or "", kind = o[3] or "", km = num(o[4], 0), threat = o[5] == "1", dock = o[6] == "1", owner = o[7] or "" }
    end
    for _, o in ipairs(recs(f.gate)) do   -- sector~ours~hostiles~hostileowner
        x.gate[#x.gate + 1] = { sector = o[1] or "", ours = num(o[2], 0), hostiles = num(o[3], -1), howner = o[4] == "1" }
    end
    for _, o in ipairs(recs(f.home)) do x.home[#x.home + 1] = { id = o[1], name = o[2] or "", cls = o[3] or "", hull = num(o[4], 0) } end
    for n in tostring(f.lost or ""):gmatch("[^;]+") do local t = trim(n); if t ~= "" then x.lost[#x.lost + 1] = t end end
    return x
end

-- ---------------------------------------------------------------- WHO DECIDES (pure)
-- o = { token, subs, sector, op, npc, pl }: rank Commander or above (granted or acting, else by command), an NPC officer of an
-- operational ship of the player's that is not the player's own, in a sector (not on a highway)
function A.SaQualifies(o, registry)
    if type(o) ~= "table" or not o.token then return false end
    if A.CorpsOutsideNavy and A.CorpsOutsideNavy(o) then return false end
    if o.pl or o.npc == false or o.op == false then return false end
    if not o.sector or o.sector == "" then return false end
    local r = rankOf(o, registry)
    local n, cdr = A.RankN and A.RankN(r), A.RankN and A.RankN("commander")
    return n ~= nil and cdr ~= nil and n >= cdr
end
local function regUp(st, tok)
    local out = {}
    local ch = tok and st and A.CorpsChainOf and A.CorpsChainOf(st, tok)
    for _, c in ipairs(ch and ch.chain or {}) do if c.occ and c.occ.t then out[#out + 1] = c.occ.t end end
    return out
end
local function depthOf(st, tok)
    local ch = tok and st and A.CorpsChainOf and A.CorpsChainOf(st, tok)
    return ch and #ch.chain or 99
end
-- pure: ship id -> the officer's token aboard (rows and MD's commanders are fresh; the roster may be 10 min old)
function A.SaIdTok(rows, cmds, roster)
    local m = {}
    for _, o in ipairs(roster or {}) do if o.id and o.token then m[o.id] = o.token end end
    for id, cm in pairs(cmds or {}) do if cm.tok then m[id] = cm.tok end end
    for _, r in ipairs(rows or {}) do if r.tok then m[r.id] = r.tok end end
    return m
end
-- pure: the officers above a row, nearest first: its own pilot's registry chain, then each X4 commander above its ship and that
-- officer's registry chain (a wing behind an officer who is under him in the registry is under him too)
function A.SaUpOf(r, st, idTok)
    local up, seen = {}, {}
    local function add(t) if t and not seen[t] then seen[t] = true; up[#up + 1] = t end end
    for _, t in ipairs(regUp(st, r.tok)) do add(t) end
    for _, cid in ipairs(r.chain or {}) do
        local t = idTok and idTok[cid]
        if t then add(t); for _, u in ipairs(regUp(st, t)) do add(u) end end
    end
    return up
end
-- pure: his command among the rows - his own ship, every row whose registry chain holds him (the registry is authority, any
-- depth), every row whose X4 commander chain holds his ship or an officer under him; his own ship first, then nearest the fight;
-- capped at his rank's ships + 1 (the rest are "beyond your command" and keep to Slice 1). exclude = ids in another's command.
function A.SaCommandOf(d, rows, st, cap, exclude, idTok)
    local mine = {}
    for _, r in ipairs(rows or {}) do
        if not (exclude and exclude[r.id]) then
            local yes = (r.tok ~= nil and r.tok == d.tok) or (d.id ~= nil and r.id == d.id)
            if not yes then for _, c in ipairs(r.chain or {}) do if c == d.id then yes = true; break end end end
            if not yes then for _, t in ipairs(A.SaUpOf(r, st, idTok)) do if t == d.tok then yes = true; break end end end
            if yes then mine[#mine + 1] = r end
        end
    end
    table.sort(mine, function(a, b)
        local ao, bo = (a.id == d.id) and 0 or 1, (b.id == d.id) and 0 or 1
        if ao ~= bo then return ao < bo end
        local ak, bk = ((a.km or -1) < 0) and 1e9 or a.km, ((b.km or -1) < 0) and 1e9 or b.km
        if ak ~= bk then return ak < bk end
        return tostring(a.id) < tostring(b.id)
    end)
    cap = cap or 99
    local cmd, beyond = {}, {}
    for i, r in ipairs(mine) do if i <= cap then cmd[#cmd + 1] = r else beyond[#beyond + 1] = r end end
    return cmd, beyond
end
local function capOf(rankKey) local r = rankRow(rankKey); return ((r and (A.RankShips and A.RankShips(r) or tonumber(r.ships))) or 0) + 1 end   -- D14 m_postScale
-- pure: every officer who could decide for these rows - each row's own pilot, the registry chain above him, the X4 commanders
-- above his ship - with the freshest facts known about each (rows, then MD's commanders, then the roster)
function A.SaCandidates(f, st, registry, roster)
    local byTok, rowById, C, upOf = {}, {}, {}, {}
    for _, o in ipairs(roster or {}) do if o.token then byTok[o.token] = o end end
    for _, r in ipairs(f.rows or {}) do rowById[r.id] = r end
    local function put(tok, t)
        if not tok then return nil end
        local c = C[tok] or { tok = tok }
        for k, v in pairs(t) do if v ~= nil then c[k] = v end end
        C[tok] = c
        return c
    end
    local function fromRow(r)
        return { seed = r.seed, id = r.id, sec = (r.km >= 0) and f.sec or ((r.sec ~= "" and r.sec) or nil), subs = r.subs, pl = r.pl, op = not r.pl,
                 npc = r.seed ~= "", name = (r.pilot ~= "" and r.pilot) or nil }
    end
    local function fromCmd(cm)
        return { seed = cm.seed, id = cm.id, sec = (cm.sec ~= "" and cm.sec) or nil, subs = cm.subs, op = cm.op, npc = cm.seed ~= "",
                 name = (cm.pilot ~= "" and cm.pilot) or nil }
    end
    local function fromTok(tok)
        local o = byTok[tok]
        if o then
            -- force: the whole tree under his ship, as the chat counts his rank by command (#886/#887; law review #5)
            put(tok, { seed = o.seed, id = o.id, sec = A.SaSecOf(tok) or ((o.sector ~= "?" and o.sector) or nil), subs = o.subs, name = o.name,
                       skills = o.skills, op = true, npc = true, force = o.force })
            if o.id and f.cmds and f.cmds[o.id] then put(tok, fromCmd(f.cmds[o.id])) end
            if o.id and rowById[o.id] then put(tok, fromRow(rowById[o.id])) end
        else
            put(tok, {})
        end
        return C[tok]
    end
    local idTok = A.SaIdTok(f.rows, f.cmds, roster)
    for _, r in ipairs(f.rows or {}) do
        if r.tok then fromTok(r.tok); put(r.tok, fromRow(r)) end
        for _, cid in ipairs(r.chain or {}) do
            local cm = f.cmds and f.cmds[cid]
            if cm and cm.tok then
                fromTok(cm.tok)
                put(cm.tok, fromCmd(cm))
                if rowById[cid] then put(cm.tok, fromRow(rowById[cid])) end
            end
        end
        local up = A.SaUpOf(r, st, idTok)
        for _, t in ipairs(up) do if not C[t] then fromTok(t) end end
        upOf[r.id] = up
    end
    for tok, c in pairs(C) do
        c.rank = rankOf({ token = tok, subs = c.subs, force = c.force }, registry)
        c.rn = rn(c.rank)
        c.depth = depthOf(st, tok)
        c.q = A.SaQualifies({ token = tok, subs = c.subs, force = c.force, sector = c.sec, op = c.op, npc = c.npc, pl = c.pl }, registry) and c.id ~= nil
        c.name = c.name or (byTok[tok] and byTok[tok].name) or "an officer"
    end
    return C, upOf, idTok
end
local function senior(a, b)
    if a.rn ~= b.rn then return a.rn > b.rn end
    if a.depth ~= b.depth then return a.depth < b.depth end
    local sa, sb = (a.skills and tonumber(a.skills.combined)) or 0, (b.skills and tonumber(b.skills.combined)) or 0
    if sa ~= sb then return sa > sb end
    return tostring(a.id or "") < tostring(b.id or "")
end
local function contains(list, x) for _, v in ipairs(list or {}) do if v == x then return true end end return false end
-- pure: who decides (at most two) -> { d1 [, d2] } or nil, why. 1. the most senior qualifying officer on scene; 2. a second only
-- for rows outside the first's command whose chain holds another qualifying officer on scene who is not under the first (two
-- independent commands in one sector); 3. nobody on scene: per row, the first qualifying officer up its chain who is in comms -
-- the one covering most rows (tie: the lower rank, nearer); 4. nobody: no turn, Slice 1 stands.
function A.SaPickDeciders(f, st, registry, roster, mode, net)
    if type(f) ~= "table" or #(f.rows or {}) == 0 then return nil, "no ships of ours in the contact" end
    local C, upOf, idTok = A.SaCandidates(f, st, registry, roster)
    local function decider(c, remote, exclude)
        local cmd, beyond = A.SaCommandOf(c, f.rows, st, capOf(c.rank), exclude, idTok)
        return { tok = c.tok, seed = c.seed, id = c.id, name = c.name, sec = c.sec, rank = c.rank, rn = c.rn, depth = c.depth,
                 skills = c.skills, subs = c.subs, remote = remote and true or false, cmd = cmd, beyond = beyond }
    end
    local onScene = {}
    for _, c in pairs(C) do if c.q and c.sec == f.sec then onScene[#onScene + 1] = c end end
    table.sort(onScene, senior)
    if #onScene > 0 then
        local d1 = decider(onScene[1], false)
        local inD1 = {}
        for _, r in ipairs(d1.cmd) do inD1[r.id] = true end
        for _, r in ipairs(d1.beyond) do inD1[r.id] = true end
        local out = { d1 }
        for i = 2, #onScene do
            local c = onScene[i]
            local underD1 = inD1[c.id] or contains(regUp(st, c.tok), d1.tok)
            local aboveD1 = contains(regUp(st, d1.tok), c.tok)
            if not underD1 and not aboveD1 then
                local d2 = decider(c, false, inD1)
                if #d2.cmd > 0 then
                    d2.exclude = inD1
                    local ex = {}
                    for _, r in ipairs(d2.cmd) do ex[r.id] = true end
                    for _, r in ipairs(d2.beyond) do ex[r.id] = true end
                    d1.exclude = ex
                    out[2] = d2
                    break
                end
            end
        end
        return out
    end
    -- nobody of the rank on scene: the nearest qualifying officer up each row's chain who is in comms
    local cover = {}
    for _, r in ipairs(f.rows) do
        for _, t in ipairs(upOf[r.id] or {}) do
            local c = C[t]
            if c and c.q and A.SaInComms(mode, f.sec, c.sec, net) then cover[t] = (cover[t] or 0) + 1; break end
        end
    end
    local best
    for t, n in pairs(cover) do
        local c = C[t]
        if not best or n > best.n or (n == best.n and (c.rn < best.c.rn or (c.rn == best.c.rn and tostring(c.id) < tostring(best.c.id)))) then
            best = { c = c, n = n }
        end
    end
    if best then return { decider(best.c, true) } end
    local anyQ = false
    for _, c in pairs(C) do if c.q then anyQ = true end end
    return nil, anyQ and "no officer of the rank in comms with the contact" or "no officer of Commander rank or above in the chain"
end
-- pure: his superior - the nearest occupied billet above his (a vacant seat's branch answers to the next), skipping an officer no
-- longer on the roster; with no billet, his X4 commander's pilot when that officer outranks him; else the player
function A.SaSuperior(d, st, registry, roster, f)
    local byTok = {}
    for _, o in ipairs(roster or {}) do if o.token then byTok[o.token] = o end end
    local ch = d.tok and st and A.CorpsChainOf and A.CorpsChainOf(st, d.tok)
    if ch then
        for _, c in ipairs(ch.chain or {}) do
            local t = c.occ and c.occ.t
            local o = t and byTok[t]
            if o then
                local rk = rankOf(o, registry)
                return { tok = t, seed = o.seed, name = o.name, id = o.id, ship = o.ship, sec = (o.sector ~= "?" and o.sector) or nil, rank = rk }
            end
        end
        return { player = true }
    end
    local row
    for _, r in ipairs((f and (f.rows or f.own)) or {}) do if r.id == d.id then row = r end end
    local cid = row and row.chain and row.chain[1]
    local cm = cid and f and f.cmds and f.cmds[cid]
    if cm and cm.op and cm.tok and not (A.CorpsOutsideNavy and A.CorpsOutsideNavy(cm.tok)) then
        local o = byTok[cm.tok] or { token = cm.tok, subs = cm.subs }
        local rk = rankOf({ token = cm.tok, subs = o.subs or cm.subs }, registry)
        if rn(rk) > rn(d.rank) then
            return { tok = cm.tok, seed = cm.seed, name = o.name or cm.pilot, id = cid, ship = o.ship, sec = (cm.sec ~= "" and cm.sec) or o.sector, rank = rk }
        end
    end
    return { player = true }
end
local function supLabel(sup)
    if not sup or sup.player then return "the Commander" end
    return rtitle(sup.rank, sup.tok) .. " " .. tostring(sup.name)
end
A.SaSupLabel = supLabel

-- ---------------------------------------------------------------- THE FACTS BLOCK (pure)
-- pure: the strength band, a measurement (never a course of action): R = the time they need to destroy us over the time we need
function A.SaBand(tthem, tus, tD, oD)
    if tD ~= nil and tonumber(tD) == 0 then return "SUPERIOR" end
    if oD ~= nil and tonumber(oD) == 0 then return "OVERMATCHED" end
    tthem, tus = tonumber(tthem) or 0, tonumber(tus) or 0
    if tthem <= 0 then return "SUPERIOR" end
    local R = tus / tthem
    if R >= 2.5 then return "SUPERIOR" elseif R >= 1 then return "PARITY" elseif R >= 1 / 3 then return "OUTGUNNED" end
    return "OVERMATCHED"
end
local KIND_WORD = { fight = "engaging", withdraw = "withdrawing", defend = "holding", regroup = "regrouping", dock = "making for dock" }
local MAY_WORD = { ["x-on-orders"] = "on the Commander's orders - not yours to change", ["x-player-tasked"] = "on the Commander's orders - not yours to change",
                   ["x-queued"] = "on the Commander's orders - not yours to change", ["x-no-pilot"] = "nobody at the helm",
                   ["x-not-crewed"] = "not crewed", ["x-own-response"] = "answering fire on its own",
                   ["x-hold-fire"] = "holding fire on the Commander's orders", ["x-response-ignore"] = "set to ignore attacks",
                   ["x-docked-or-highway"] = "docked or in transit", ["x-dock-held"] = "held docked by its group", ["x-busy"] = "busy",
                   ["x-commander-aboard"] = "the Commander is aboard", ["x-gone"] = "lost" }
function A.SaShipState(r, byName)
    if r.may == "x-led" then return "follows its leader" .. ((r.led ~= "" and (" " .. r.led)) or "") end
    if r.may ~= "" and MAY_WORD[r.may] then return MAY_WORD[r.may] end
    if r.sd ~= "-" and r.sd ~= "" then
        local k = KIND_WORD[r.sd] or r.sd
        if r.sdby ~= "" and r.sdby == byName then return "on your earlier orders: " .. k end
        if r.sdby ~= "" then return "on the orders of " .. r.sdby .. ": " .. k end
        if r.wd then return "below the safe hull - withdrawing" end
        return "standing orders: " .. ((r.sd == "fight") and "returning fire" or (k .. " (hull " .. r.hull .. "%)"))
    end
    if r.wd then return "below the safe hull - withdrawing" end
    if r.posture == "modhold" then return "on an officer's movement order" end
    if r.posture == "leaderless" then return "at rest - its leader cannot lead it" end
    return "at rest"
end
local function joinNames(list, n)
    n = n or 3
    local out = {}
    for i, x in ipairs(list) do if i <= n then out[#out + 1] = x end end
    local s = table.concat(out, ", ")
    if #list > n then s = s .. " and " .. (#list - n) .. " more" end
    return s
end
-- pure: one short line each. d = { by, name, rankKey, cmd, beyond, sup, supIn, pin, officers, request, reports }
function A.SaFactsBlock(f, d)
    local L = {}
    local me = f.me or { name = "your ship", id = "", sec = f.sec, km = -1, on = true }
    local w = "WHERE: " .. f.sec .. "."
    if me.on then
        w = w .. " You are aboard " .. me.name .. " " .. me.id .. ((me.km >= 0) and (", " .. me.km .. " km from the enemy") or "") .. "."
    else
        w = w .. " You are aboard " .. me.name .. " " .. me.id .. " in " .. me.sec .. ", away from the fight."
    end
    local near
    for _, s in ipairs(f.sta or {}) do if s.kind ~= "ally" and (not near or s.km < near.km) then near = s end end
    if near then w = w .. " Nearest friendly station: " .. near.name .. " (" .. ((near.kind == "own") and "yours" or near.owner) .. ") " .. near.km .. " km." end
    if #(f.gate or {}) > 0 then
        local ex = {}
        for _, g in ipairs(f.gate) do
            ex[#ex + 1] = g.sector .. " (" .. ((g.hostiles < 0) and "no reports" or ((g.hostiles == 0) and "your ships report no hostile warships"
                or ("your ships report " .. g.hostiles .. " hostile warship" .. ((g.hostiles == 1) and "" or "s")))) .. (g.howner and "; hostile space" or "") .. ")"
        end
        w = w .. " Exits: " .. table.concat(ex, ", ") .. "."
    end
    L[#L + 1] = w
    if #(f.foe or {}) > 0 then
        -- "firing" only while the fire is live (the act-or-ask window), or the facts contradict UNDER FIRE (law review #6)
        local live = A.SaUnderFire(f.fire, nil, 0)
        local g, nearKm, firing, xk, stas = {}, nil, false, false, {}
        for _, e in ipairs(f.foe) do
            if e.cls == "ST" then stas[#stas + 1] = e.name
            else
                g[#g + 1] = e.n .. " " .. e.name .. (((e.firing and live) and " (firing)") or "")
                if not nearKm or e.km < nearKm then nearKm = e.km end
            end
            if e.firing then firing = true end
            if e.xk then xk = true end
        end
        local s = "ENEMY: " .. ((#g > 0) and table.concat(g, ", ") or "no warships")
        if nearKm then s = s .. " - nearest " .. nearKm .. " km" end
        if firing and live then s = s .. " - firing on your ships"
        elseif firing and (tonumber(f.fire) or -1) >= 0 then s = s .. " - last fired on your ships " .. A.SaSecs(f.fire) .. " ago" end
        s = s .. "."
        if #stas > 0 then s = s .. " Also " .. table.concat(stas, ", ") .. " (a station - never engaged)." end
        if xk then s = s .. " Xenon and Kha'ak attack on sight." end
        L[#L + 1] = s
    else
        L[#L + 1] = "ENEMY: none in contact now."
    end
    if me.armament and me.armament~="" then L[#L+1]="YOUR ARMAMENT: "..((A.ArmamentDescribe and A.ArmamentDescribe(me.armament)) or me.armament) end
    local ships = {}
    for _, r in ipairs(d.cmd or {}) do
        ships[#ships + 1] = r.name .. " " .. r.id .. " (" .. r.cls .. ") hull " .. r.hull .. "%" .. ((r.shield > 0) and (" shield " .. r.shield .. "%") or "")
            .. " - " .. A.SaShipState(r, d.by) .. ((r.armament and r.armament~="") and ("; "..((A.ArmamentDescribe and A.ArmamentDescribe(r.armament)) or r.armament)) or "")
    end
    local observed=tostring(me.armament or "")~=""
    for _,r in ipairs(d.cmd or {}) do if tostring(r.armament or "")~="" then observed=true end end
    if observed and A.ArmamentCoverageNote then L[#L+1]=A.ArmamentCoverageNote() end
    if A.ArmamentMissionNote then
        local detail=tostring(me.armament or ""):find("LOADOUT{",1,true)
        for _,r in ipairs(d.cmd or {}) do if tostring(r.armament or ""):find("LOADOUT{",1,true) then detail=true end end
        if detail then L[#L+1]=A.ArmamentMissionNote() end
    end
    local bey = {}
    for _, r in ipairs(d.beyond or {}) do bey[#bey + 1] = r.name .. " " .. r.id end
    L[#L + 1] = "YOUR SHIPS: " .. ((#ships > 0) and table.concat(ships, "; ") or "none here") .. ". Beyond your command: "
        .. ((#bey > 0) and joinNames(bey, 4) or "none") .. "."
    if f.race then
        local band = A.SaBand(f.race.tth, f.race.tus, f.race.tD, f.race.oD)
        if f.race.oD ~= nil and tonumber(f.race.oD) == 0 then
            L[#L + 1] = "STRENGTH: OVERMATCHED - your ships in contact have no measurable outgoing firepower against the hostile force; rough force comparison only, not a destruction timer."
        elseif f.race.tD ~= nil and tonumber(f.race.tD) == 0 then
            L[#L + 1] = "STRENGTH: SUPERIOR - hostile ships in contact show no measurable outgoing firepower; rough force comparison only."
        else
            local tus = tonumber(f.race.tus)
            local pace = (tus and tus >= 0 and tus < 30) and "heavy immediate fire"
                or ((tus and tus >= 0 and tus < 120) and "sustained danger" or "gradual attrition")
            local desc = (band == "OVERMATCHED" and "hostile firepower heavily outweighs your ships in contact")
                or (band == "OUTGUNNED" and "hostile firepower outweighs your ships in contact")
                or (band == "PARITY" and "forces in contact are closely matched")
                or "your ships in contact hold the firepower advantage"
            L[#L + 1] = "STRENGTH: " .. band .. " - " .. desc .. " (" .. pace .. "; rough force comparison only, not a destruction timer)."
        end
    else
        L[#L + 1] = "STRENGTH: not measured - none of your ships in contact."
    end
    if me.on and (me.tlose or -1) >= 0 then
        local tl = tonumber(me.tlose) or 0
        if tl < 30 then
            L[#L + 1] = "YOUR OWN SHIP: under severe hostile fire - high risk of loss if exposed (rough estimate, not a countdown)."
        elseif tl < 120 then
            L[#L + 1] = "YOUR OWN SHIP: under significant hostile fire - risk of loss in sustained contact (rough estimate, not a countdown)."
        else
            L[#L + 1] = "YOUR OWN SHIP: under light or distant pressure - low immediate risk of loss."
        end
    end
    if #(f.fri or {}) > 0 then
        local fr = {}
        for _, x in ipairs(f.fri) do fr[#fr + 1] = x.n .. " " .. x.owner .. " warship" .. ((x.n == 1) and "" or "s") end
        L[#L + 1] = "FRIENDLY FORCES HERE: " .. table.concat(fr, ", ") .. "."
    end
    L[#L + 1] = "LOSSES SO FAR: " .. ((#(f.lost or {}) > 0) and joinNames(f.lost, 6) or "none") .. "."
    L[#L + 1] = "UNDER FIRE: " .. ((f.fire >= 0) and ("yes - " .. f.fire .. " s ago.") or "no.")
    L[#L + 1] = "YOUR ORDERS: " .. ((f.plan ~= "") and f.plan:sub(1, 200) or "no mission orders on record.")
    local rr = rankRow(d.rankKey)
    if rr then
        L[#L + 1] = "YOUR AUTHORITY: " .. rr.title .. " - you may " .. table.concat(rr.authority or {}, "; ") .. "; ask first before "
            .. table.concat(rr.approval or {}, "; ") .. "."
    end
    local sp = "YOUR SUPERIOR: "
    if d.sup and not d.sup.player then
        sp = sp .. supLabel(d.sup) .. ((d.sup.ship and d.sup.ship ~= "") and (" aboard " .. d.sup.ship) or "") .. " - " .. (d.supIn and "in comms" or "out of comms") .. "."
            .. " The Commander (the player): " .. (d.pin and "in comms" or "out of comms") .. "."
    else
        sp = sp .. "the Commander (the player) - " .. (d.pin and "in comms" or "out of comms") .. "."
    end
    L[#L + 1] = sp
    if #(d.officers or {}) > 0 then L[#L + 1] = "OFFICERS HERE: " .. table.concat(d.officers, "; ") .. "." end
    if d.request then
        if d.request.kind == "recommend" then
            L[#L + 1] = "RECOMMENDATION FROM " .. d.request.from .. ": " .. d.request.words .. " - "
                .. (((d.request.due or -1) > 0) and ("carried out in " .. d.request.due .. " s unless you decide.") or "waits for your word.")
        else
            L[#L + 1] = "REQUEST FROM " .. d.request.from .. ": support."
        end
    end
    if d.reports and d.reports ~= "" then L[#L + 1] = "REPORTS FROM YOUR OFFICERS: " .. d.reports:sub(1, 600) end
    return table.concat(L, "\n")
end
-- pure: the officers on scene who do not decide: "LCDR Ada Ward (Elysium TGY-423) leads H GWV-847"
function A.SaOfficersHere(f, d, registry)
    local out = {}
    for _, r in ipairs(f.own or {}) do
        if #out < 4 and r.tok and r.tok ~= d.tok and r.subs > 0 and r.pilot ~= ""
            and not (A.CorpsOutsideNavy and A.CorpsOutsideNavy(r.tok)) then
            local led = {}
            for _, x in ipairs(f.own) do if x.chain[1] == r.id then led[#led + 1] = x.name .. " " .. x.id end end
            local rk = rankOf({ token = r.tok, subs = r.subs }, registry)
            out[#out + 1] = rabbr(rk, r.tok) .. " " .. r.pilot .. " (" .. r.name .. " " .. r.id .. ")" .. ((#led > 0) and (" leads " .. joinNames(led, 3)) or "")
        end
    end
    return out
end

-- ---------------------------------------------------------------- THE CLOSED MENU and ACT OR ASK (pure)
-- pure: the approval item a course needs at this rank (nil = within his authority). cond = { band, hostile }
function A.SaNeeds(coa, rankKey, cond)
    cond = cond or {}
    local n = rn(rankKey)
    for _, it in ipairs(A.SA_NEEDS) do
        if it.coa == coa and n > 0 and n <= rn(it.rank) then
            local w = it.when
            if w == "always" or (w == "outmatched" and (cond.band == "OUTGUNNED" or cond.band == "OVERMATCHED")) or (w == "hostile" and cond.hostile) then
                return it
            end
        end
    end
    return nil
end
-- pure: the menu. An option is listed only when at least one ship of his command can take it NOW (MD's own guard wrote `may`).
-- ctx = { cfg, rankKey, sup, supIn, pin, underFire, request = { kind, from, words, pending, turn } }
function A.SaMenu(f, d, ctx)
    ctx = ctx or {}
    local cfg = ctx.cfg or A.SA_CFG
    local intent = ctx.intent or A.SaStandingIntent(d)
    local orderable, fightable, defendable = {}, {}, {}
    for _, r in ipairs(d.cmd or {}) do
        local aggrOk = (intent.roe == "aggressive") and (r.may == "x-on-orders" or r.may == "x-player-tasked" or r.may == "x-queued")
        if r.may == "" or aggrOk then
            if r.canEngage or r.inArea then orderable[#orderable + 1] = r end
            if r.fight and r.canEngage then fightable[#fightable + 1] = r end
            if r.fight and r.inArea then defendable[#defendable + 1] = r end
        end
    end
    local shipFoes, nFoe = {}, 0
    for _, g in ipairs(f.foe or {}) do if g.cls ~= "ST" then shipFoes[#shipFoes + 1] = g; nFoe = nFoe + (g.n or 1) end end
    local band = f.race and A.SaBand(f.race.tth, f.race.tus, f.race.tD, f.race.oD) or "PARITY"
    local function ids(list) local o = {} for _, r in ipairs(list) do o[#o + 1] = r.id end return o end
    local function nm(list) local o = {} for _, r in ipairs(list) do o[#o + 1] = r.name end return joinNames(o, 3) end
    local function pl(n, w) return n .. " " .. w .. ((n == 1) and "" or "s") end
    local opts = {}
    local function add(o) opts[#opts + 1] = o end
    if #fightable > 0 and #shipFoes > 0 then
        -- each ship takes the nearest enemy warship it may fire on (Sa_exec): the words never promise one target (law review)
        local tg = shipFoes[1].name
        add({ id = "E1", order = true, ids = ids(fightable), words = "engage the enemy here",
              text = "ENGAGE - " .. pl(#fightable, "warship") .. " (" .. nm(fightable) .. ") each engage the nearest enemy warship ("
                  .. tg .. ((nFoe > 1) and (" and " .. (nFoe - 1) .. " more") or "") .. ")" })
    end
    if #defendable > 0 then
        add({ id = "D1", order = true, ids = ids(defendable), words = "hold the area",
              text = "DEFEND - hold a 10 km area here; engage what comes in (" .. pl(#defendable, "warship") .. ")" })
    end
    local own, ally, dock
    for _, s in ipairs(f.sta or {}) do
        if s.kind == "own" and not own then own = s elseif s.kind == "ally" and not ally then ally = s elseif s.kind == "dock" and not dock then dock = s end
    end
    if own and #defendable > 0 then
        add({ id = "D2", order = true, ids = ids(defendable), sta = own.id, words = "defend " .. own.name, text = "DEFEND " .. own.name .. " (your station)" })
    elseif ally and cfg.ally and ally.threat and #defendable > 0 then
        add({ id = "D3", order = true, ids = ids(defendable), sta = ally.id, words = "defend " .. ally.name, text = "DEFEND " .. ally.name .. " (" .. ally.owner .. "), under attack" })
    end
    if #orderable > 0 then
        add({ id = "W1", order = true, ids = ids(orderable), words = "withdraw, repair, then resume orders",
              text = "WITHDRAW - break contact, repair, then resume orders (" .. pl(#orderable, "ship") .. ")" })
    end
    local best
    for _, g in ipairs(f.gate or {}) do
        if g.hostiles <= 0 then
            if not best or (g.hostiles == 0 and best.hostiles ~= 0) or (g.hostiles == best.hostiles and g.ours > best.ours) then best = g end
        end
    end
    if best and #orderable > 0 then
        add({ id = "W2", order = true, ids = ids(orderable), gsec = best.sector, hostile = best.howner, words = "regroup in " .. best.sector,
              text = "REGROUP in " .. best.sector .. " (" .. ((best.hostiles == 0) and "your ships report no hostile warships" or "no reports")
                  .. (best.howner and "; hostile space" or "") .. ")" })
    end
    if dock and #orderable > 0 then
        add({ id = "W3", order = true, ids = ids(orderable), sta = dock.id, words = "dock at " .. dock.name,
              text = "DOCK at " .. dock.name .. " (" .. dock.owner .. "); larger ships withdraw" })
    end
    if (d.remote or ctx.request) and #(f.home or {}) > 0 then
        local h = {}
        for _, x in ipairs(f.home) do h[#h + 1] = x.id end
        local from = (f.me and f.me.sec) or "your sector"
        add({ id = "R1", order = true, ids = h, words = "send " .. pl(#h, "warship") .. " from " .. from,
              text = "REINFORCE - send " .. pl(#h, "warship") .. " from " .. from })
    end
    -- S1 only to an officer: when his superior is the Commander, P1 is that same request (two lines, one meaning, confuse the
    -- floor model - law review)
    if ctx.sup and ctx.supIn and not ctx.sup.player then
        add({ id = "S1", words = "call for support",
              text = "CALL FOR SUPPORT - ask " .. supLabel(ctx.sup) .. " for help (your ships keep to standing orders meanwhile)" })
    end
    local hasAction = false
    for _, o in ipairs(opts) do
        if o.order then hasAction = true; break end
    end
    local beyondAuthority = (band == "OUTGUNNED" or band == "OVERMATCHED")
    if not beyondAuthority then
        for _, o in ipairs(opts) do
            if o.order and A.SaNeeds(o.id, ctx.rankKey, { band = band, hostile = o.hostile }) then
                beyondAuthority = true
                break
            end
        end
    end
    if ctx.pin and ((not hasAction) or beyondAuthority) then
        add({ id = "P1", words = "ask the Commander for orders",
              text = "REFER TO THE COMMANDER - ask for orders (your ships keep to standing orders meanwhile)" })
    end
    add({ id = "H1", words = "stand on", text = "STAND ON - leave the fight to your ships' standing orders and report" })
    if ctx.request and ctx.request.pending then
        add({ id = "A1", words = "approve the recommendation of " .. ctx.request.from, approve = ctx.request.turn,
              text = "APPROVE the recommendation of " .. ctx.request.from .. ": " .. ctx.request.words })
    end
    -- ACT OR ASK: under fire, or the superior out of comms, he acts; else a course that needs approval is a RECOMMENDATION
    local unodir = tonumber(cfg.unodir) or 120
    for _, o in ipairs(opts) do
        if o.order then
            o.kind = A.SA_KINDS[o.id]
            local need = A.SaNeeds(o.id, ctx.rankKey, { band = band, hostile = o.hostile })
            o.need = need and need.line or nil
            if need and not ctx.underFire and ctx.supIn and ctx.sup then
                o.rec = true
                o.text = "RECOMMEND to " .. supLabel(ctx.sup) .. ": " .. o.words .. ((unodir > 0)
                    and (" (carried out in " .. unodir .. " s unless countermanded; your ships keep to standing orders meanwhile)")
                    or " (carried out only on approval; your ships keep to standing orders meanwhile)")
            end
            o.auth = (not need) and "own" or (ctx.underFire and "fire" or "comms")
        end
    end
    -- at most maxOpts lines: W3 goes first, then the station defence (D2/D3; D1 stays), then W2
    local maxN = tonumber(cfg.maxOpts) or 9
    for _, set in ipairs({ { W3 = true }, { D2 = true, D3 = true }, { W2 = true } }) do
        local i = #opts
        while #opts > maxN and i >= 1 do
            if set[opts[i].id] then table.remove(opts, i) end
            i = i - 1
        end
    end
    return opts, band
end
-- the words for his authority in a report: first person (his SITREP) and third person (the contact's roll)
function A.SaAuthWords(code, sup)
    if code == "fire" then return "on my own authority, under fire", "under fire" end
    if code == "comms" then return "on my own authority, " .. supLabel(sup) .. " out of comms", supLabel(sup) .. " out of comms" end
    return "within my authority", "within his authority"
end

-- ---------------------------------------------------------------- THE QUESTION and THE ANSWER (pure)
function A.SaPrompt(d, block, opts, extras)
    extras = extras or {}
    local L = {}
    for _, o in ipairs(opts) do L[#L + 1] = o.id .. ": " .. o.text end
    local idl = {}
    for _, o in ipairs(opts) do idl[#idl + 1] = o.id end
    local siLine = (type(extras.intent) == "table")
        and ("\nSTANDING INTENT: mission=" .. tostring(extras.intent.mission or "defend") .. ", roe=" .. tostring(extras.intent.roe or "engage") .. ", leash=" .. tostring(extras.intent.leash or "sector") .. ".")
        or ""
    return "You are " .. rtitle(d.rankKey, d.tok) .. " " .. tostring(d.name) .. ", commanding " .. tostring(d.scope or "the ships below") .. " in the Commander's fleet."
        .. ((extras.temper and extras.temper ~= "") and (" " .. extras.temper) or "")
        .. "\nYour ships are in contact with the enemy in " .. ((extras.fightSector and extras.fightSector ~= "") and extras.fightSector or "the reported area") .. ". Decide how to lead this fight."
        .. siLine
        .. "\nTHE FACTS (from your ships and the fleet net; do not add others):\n" .. block
        .. ((extras.conf and extras.conf ~= "") and ("\n" .. extras.conf) or "")
        .. "\nWHAT YOU CAN DO NOW (choose ONE id):\n" .. table.concat(L, "\n")
        .. "\nYou cannot order ships marked not yours, and you never fire on a station."
        .. "\nAct first within your standing intent when an action option fits; choose P1 or H1 only for a specific tactical reason from the facts and state that one-line reason in \"reason\"."
        .. '\nAnswer ONLY with JSON, reason first: {"reason":"<one or two sentences: your ships, the enemy, your orders>","coa":"<one id: '
        .. table.concat(idl, ", ") .. '>","sitrep":"<1-3 sentences to ' .. supLabel(d.sup) .. ', in your own voice>"}'
end
-- pure: one JSON string value, escapes read (copied from aic_career.lua: a reason cut at its first \" showed raw escapes)
local function jstr(t, key)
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
                -- Decode BMP escapes; PlainText below owns typography folding for raw and escaped JSON alike.
                -- Controls/surrogates stay excluded; this report path retains its ASCII output contract.
                local ch = ""
                if cp >= 32 and cp < 127 then ch = string.char(cp)
                elseif cp >= 128 and cp < 2048 then ch = string.char(192 + math.floor(cp / 64), 128 + cp % 64)
                elseif cp >= 2048 and cp <= 65535 and (cp < 55296 or cp > 57343) then
                    ch = string.char(224 + math.floor(cp / 4096), 128 + math.floor(cp / 64) % 64, 128 + cp % 64)
                end
                out[#out + 1] = ch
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
A.SaJstr = jstr
-- pure: the answer checked against the menu -> { opt, reason, sitrep (or nil) } | nil
function A.SaAnswer(raw, opts)
    local t = tostring(raw or "")
    local id, reason, sitrep = jstr(t, "coa"), jstr(t, "reason"), jstr(t, "sitrep")
    if not id or not reason then return nil end
    id = trim(id):upper()
    reason = trim(asc(reason):gsub("%s+", " "))
    if #reason < (A.SA_CFG.minReason or 12) then return nil end
    local opt
    for _, o in ipairs(opts or {}) do if o.id == id then opt = o end end
    if not opt then return nil end
    if sitrep then
        sitrep = trim(asc(sitrep):gsub("%s+", " "))
        if #sitrep < (A.SA_CFG.minSitrep or 20) then sitrep = nil else sitrep = sitrep:sub(1, 400) end
    end
    return { opt = opt, reason = reason:sub(1, 300), sitrep = sitrep }
end

-- ---------------------------------------------------------------- COOLDOWN, BUDGET, QUEUE (pure)
-- pure: may this officer take up a fight now? -> ok, why. Inside his cooldown only a loss in his command, a call for support (or
-- a recommendation) for him, or fire in ANOTHER contact reopens his turn - each once per window. mark: spend that reopen.
function A.SaCooling(store, tok, key, trig, t, cfg, mark)
    cfg = cfg or A.SA_CFG
    store.call = store.call or {}
    store.last = store.last or {}
    store.reopen = store.reopen or {}
    local c = store.call[tok]
    if c and t - c < (cfg.gap or 60) then return false, "gap" end
    local l = store.last[tok]
    if not l or t - l.t >= (cfg.cool or 420) then return true, nil end
    local why = (trig == "loss" and "loss") or ((trig == "support" or trig == "recommend") and "support")
        or ((trig == "fire" or trig == "contact") and key ~= l.inc and "other contact")
        or (trig == "fire" and l.calm and "under fire") or nil   -- 1222: he decided before a shot fell; now they are shooting
    if not why then return false, "cool" end
    local ro = store.reopen[tok]
    if not ro or ro.w ~= l.t then ro = { w = l.t }; store.reopen[tok] = ro end
    if ro[why] then return false, "cool" end
    if mark then ro[why] = true; store.dirty = true end
    return true, "reopen " .. why
end
-- pure: a decision was made (a reopened one keeps its window; else a new window starts)
function A.SaDecided(store, tok, key, t, reopened, cfg, calm)
    store.last = store.last or {}
    local l = store.last[tok]
    if reopened and l and t - l.t < ((cfg or A.SA_CFG).cool or 420) then l.inc = key; l.calm = calm or nil else store.last[tok] = { t = t, inc = key, calm = calm or nil } end
    store.dirty = true
end
-- pure: no decision - he may try again after `nodec` seconds
function A.SaNoDecisionCool(store, tok, t, cfg)
    cfg = cfg or A.SA_CFG
    store.last = store.last or {}
    local l = store.last[tok]
    local tt = t - (cfg.cool or 420) + (cfg.nodec or 120)
    if l then l.t = math.min(l.t, tt) else store.last[tok] = { t = tt, inc = "" } end
    store.dirty = true
end
-- pure: at most `budget` calls (re-asks included) in any `window` seconds
function A.SaBudgetOk(ring, t, cfg)
    cfg = cfg or A.SA_CFG
    local keep = {}
    for _, x in ipairs(ring) do if t - x < (cfg.window or 600) then keep[#keep + 1] = x end end
    for i = #ring, 1, -1 do ring[i] = nil end
    for i, x in ipairs(keep) do ring[i] = x end
    return #ring < (cfg.budget or 6)
end
-- pure: queue an officer's turn, coalesced per officer and contact (higher severity and the newer trigger win); at most qMax
-- (the lowest severity, then the oldest, goes - logged by the caller) -> the entry dropped, if any
function A.SaQueuePush(q, e, cfg)
    cfg = cfg or A.SA_CFG
    for _, x in ipairs(q) do
        if x.tok == e.tok and x.key == e.key then
            if (e.sev or 0) >= (x.sev or 0) then x.sev, x.trig = e.sev, e.trig end
            x.t = math.max(x.t or 0, e.t or 0)
            if e.d then x.d = e.d end
            if e.c then x.c = e.c end
            if e.req then x.req = e.req end
            return nil
        end
    end
    e.t0 = e.t0 or e.t
    q[#q + 1] = e
    if #q > (cfg.qMax or 12) then
        local wi
        for i, x in ipairs(q) do
            local w = wi and q[wi]
            if not w or (x.sev or 0) < (w.sev or 0) or ((x.sev or 0) == (w.sev or 0) and (x.t or 0) < (w.t or 0)) then wi = i end
        end
        return table.remove(q, wi)
    end
    return nil
end
-- pure: the next turn -> entry | nil, { stale entries dropped }, { entries deferred }. Highest severity first, then the oldest; an
-- entry whose latest trigger is older than `stale` is dropped (Slice 1 keeps the ships); hold(e) true = not now (the player is
-- talking to him) - it waits, and may go stale
function A.SaQueuePop(q, t, cfg, hold)
    cfg = cfg or A.SA_CFG
    local dropped, deferred = {}, {}
    for i = #q, 1, -1 do
        if t - (q[i].t or 0) > (cfg.stale or 90) then table.insert(dropped, 1, table.remove(q, i)) end
    end
    local bi
    for i, x in ipairs(q) do
        if x.nb and t < x.nb and x.nb - t < 60 then   -- 1218: held by the governor a moment ago: his turn comes back by itself
        elseif hold and hold(x) then deferred[#deferred + 1] = x
        elseif not bi or (x.sev or 0) > (q[bi].sev or 0) or ((x.sev or 0) == (q[bi].sev or 0) and (x.t or 0) < (q[bi].t or 0)) then bi = i end
    end
    if not bi then return nil, dropped, deferred end
    return table.remove(q, bi), dropped, deferred
end

-- ---------------------------------------------------------------- REPORTS AND RETURNS (pure)
local WHY = { ["x-on-orders"] = "on %s orders", ["x-player-tasked"] = "on %s orders", ["x-queued"] = "on %s orders",
              ["x-own-response"] = "answering fire on its own", ["x-hold-fire"] = "holding fire on %s orders", ["x-response-ignore"] = "set to ignore attacks",
              ["x-dock-held"] = "held docked", ["x-docked-or-highway"] = "docked or in transit", ["x-busy"] = "busy",
              ["x-no-pilot"] = "nobody at the helm", ["x-not-crewed"] = "not crewed", ["x-led"] = "follows its leader", ["x-gone"] = "lost",
              ["x-commander-aboard"] = "the Commander is aboard", lost = "lost", stale = "the order came too late", ["out of comms"] = "out of comms",
              ["contact over"] = "the contact was over", ["initiative off"] = "initiative switched off", ["the officer was lost"] = "the officer was lost",
              ["the Commander is aboard"] = "the Commander is aboard", ["not fit to fight"] = "not fit to fight", ["out of reach"] = "no target in reach",
              ["no such station"] = "the station is gone", ["no such exit"] = "the exit is gone", ["not authorised"] = "not authorised",
              ["not your station"] = "not our station", ["not an ally"] = "not an ally", ["hostile station"] = "the station is hostile" }
function A.SaWhy(res, det, toPlayer)
    if res == "STANDS" and det == "already breaking off" then return "already breaking off under standing orders" end   -- 1219: not a damaged ship
    if res == "STANDS" then return "not fit to fight - keeps to standing orders" end
    if res == "LAPSED" then return "the contact was over" end
    local w = WHY[det] or ((det and det ~= "") and det or "not taken")
    return (w:gsub("%%s", toPlayer and "your" or "the Commander's"))
end
-- pure: the receipt rows -> { { id, name, res, det } }
function A.SaRows(s)
    local out = {}
    for _, r in ipairs(recs(s)) do out[#out + 1] = { id = r[1], name = r[2] or r[1], res = r[3] or "", det = r[4] or "" } end
    return out
end
-- pure: the ACTION line, from what the ships actually did (crit1 #10) - never from his answer
function A.SaAction(words, rows, authFp, toPlayer)
    local taken, kept, asked, why = 0, 0, 0, {}
    for _, r in ipairs(rows or {}) do
        asked = asked + 1
        if r.res == "TAKEN" then taken = taken + 1 elseif r.res == "KEPT" then kept = kept + 1 else why[#why + 1] = r.name .. " " .. A.SaWhy(r.res, r.det, toPlayer) end
    end
    if asked == 0 then return words .. " (" .. authFp .. ")" end
    if taken == 0 and kept == 0 then return words .. " - NOT CARRIED OUT: " .. table.concat(why, "; ") end
    local ships = " of " .. asked .. " ship" .. ((asked == 1) and "" or "s")
    return words .. " - " .. ((taken > 0) and (taken .. ships .. " ordered" .. ((kept > 0) and (", " .. kept .. " already doing so") or ""))
            or (kept .. ships .. " already doing so"))
        .. ((#why > 0) and ("; " .. table.concat(why, "; ")) or "") .. " (" .. authFp .. ")"
end
-- Routine facts do not describe the tactical situation. Preserve them separately up the chain.
local function addRoutine(out, entries)
    for _, line in ipairs(entries or {}) do
        if #out >= (A.SA_CFG.keepSub or 12) then break end
        if type(line) == "string" and line ~= "" then out[#out + 1] = line end
    end
end

-- pure: the SITREP, fields in the proforma's fixed order. REMARKS only from his own words (absent when he wrote none).
function A.SaSitrep(F)
    local L = { "SITREP " .. F.dtg .. " FROM " .. F.who .. ((F.ship and F.ship ~= "") and (" (" .. F.ship .. ")") or ""),
                "LOC: " .. F.loc, "ENEMY: " .. F.enemy, "OWN: " .. F.own, "ACTION: " .. F.action, "LOSSES: " .. F.losses,
                "REQUEST: " .. F.request, "NEXT: " .. F.next }
    if F.sa and F.sa.routine and #F.sa.routine > 0 then L[#L + 1] = "ROUTINE: " .. table.concat(F.sa.routine, "; ") end
    if F.enemyFac and A.WarLedgerSitrepLine then
        local wl = A.WarLedgerSitrepLine(F.enemyFac)
        if wl ~= "" then L[#L + 1] = "WAR LEDGER: " .. wl end
    end
    -- GEMINI SPEC-ARTOFWAR-1 S2 (#174): concise five-factor read when enemy is observed
    if F.enemyFac and A.ArtOfWarSitrepLine then
        local aow = A.ArtOfWarSitrepLine(F.enemyFac)
        if aow ~= "" then L[#L + 1] = "ASSESSMENT: " .. aow end
    end
    if F.remarks and F.remarks ~= "" then L[#L + 1] = "REMARKS: " .. F.remarks end
    return table.concat(L, "\n")
end
-- pure: the enemy and his own force in a line each (from the facts)
function A.SaEnemyLine(f)
    local g = {}
    local live = f and A.SaUnderFire(f.fire, nil, 0)
    for _, e in ipairs((f and f.foe) or {}) do if e.cls ~= "ST" then g[#g + 1] = e.n .. " " .. e.name .. (((e.firing and live) and " (firing)") or "") end end
    return (#g > 0) and table.concat(g, ", ") or "none in contact"
end
function A.SaOwnLine(cmd, band)
    local n, h = 0, 0
    for _, r in ipairs(cmd or {}) do n = n + 1; h = h + (tonumber(r.hull) or 0) end
    if n == 0 then return "no ships of mine in contact" end
    return n .. " ship" .. ((n == 1) and "" or "s") .. " in contact, hull avg " .. math.floor(h / n + 0.5) .. "%" .. (band and (", " .. band) or "")
end
-- pure: one consolidated SITREP from the routine reports held for a superior (totals summed by code)
function A.SaConsolidate(entries, sup, dtg, remarks)
    local secs, enemyRaw, enemy, acts, req, keys, lost, routine = {}, {}, {}, {}, {}, {}, {}, {}
    local seenSec, seenLost, eng, wd = {}, {}, 0, 0
    -- a sector once, with its enemy; "" is no sector (law review #2: an empty string is true in Lua)
    local function addSec(loc, en)
        loc = tostring(loc or "")
        if loc == "" or seenSec[loc] then return end
        seenSec[loc] = true
        secs[#secs + 1] = loc
        en = (en ~= nil and tostring(en) ~= "") and tostring(en) or "as reported"
        enemyRaw[#enemyRaw + 1] = en
        enemy[#enemy + 1] = loc .. ": " .. en
    end
    for _, e in ipairs(entries or {}) do
        local s = e.sa or {}
        keys[#keys + 1] = e.key
        addRoutine(routine, s.routine)
        if not s.routineOnly then
            -- a consolidated report from below carries every sector and enemy line it summed (secs / enemyL)
            if type(s.secs) == "table" and #s.secs > 0 then
                for i, loc in ipairs(s.secs) do addSec(loc, type(s.enemyL) == "table" and s.enemyL[i] or nil) end
            else
                addSec(s.loc, s.enemy)
            end
            eng = eng + (tonumber(s.eng) or 0)
            wd = wd + (tonumber(s.wd) or 0)
            for _, x in ipairs(s.lost or {}) do if not seenLost[x] then seenLost[x] = true; lost[#lost + 1] = x end end
            -- REPORTS R3b (Ken 2026-10-29): the UNIT first ("Task Group 1A Element 2 (LT Rahim Fujiwara): withdrawing"), never "I"
            local head = (e.unit and e.unit ~= "") and (tostring(e.unit) .. " (" .. tostring(e.who) .. "): ") or (tostring(e.who) .. " - ")
            acts[#acts + 1] = head .. tostring(s.short or s.action or "reported") .. ((s.auth and s.auth ~= "") and (" (" .. s.auth .. ")") or "")
            if s.request and s.request ~= "none" and s.request ~= "" then req[#req + 1] = tostring(e.who) .. ": " .. s.request end
        end
    end
    -- "and N more" (MD's Sd_join past six names) counts N
    local nLost = 0
    for _, x in ipairs(lost) do nLost = nLost + (tonumber(tostring(x):match("^and (%d+) more$")) or 1) end
    local heading = "SITREP (CONSOLIDATED) " .. dtg .. " FROM " .. rabbr(sup.rank, sup.tok) .. " " .. tostring(sup.name)
        .. ((sup.ship and sup.ship ~= "") and (" (" .. sup.ship .. ")") or "")
    local title = "SITREP (CONSOLIDATED) - " .. supLabel(sup)
    if #acts == 0 and #routine > 0 then
        local body = heading .. "\nROUTINE: " .. table.concat(routine, "; ")
        if remarks and remarks ~= "" then body = body .. "\nREMARKS: " .. remarks end
        return { title = title, body = body, keys = keys, fields = { routine = routine, routineOnly = true } }
    end
    local L = { heading,
                "COMMAND: " .. #secs .. " contact" .. ((#secs == 1) and "" or "s") .. " - " .. ((#secs > 0) and table.concat(secs, ", ") or "as reported"),
                "ENEMY: " .. ((#enemy > 0) and table.concat(enemy, "; ") or "as reported"),
                "OWN: " .. eng .. " ships engaged, " .. wd .. " withdrew, losses " .. nLost .. ((#lost > 0) and (" (" .. joinNames(lost, 4) .. ")") or ""),
                "ACTIONS: " .. table.concat(acts, "; "),
                "REQUEST: " .. ((#req > 0) and table.concat(req, "; ") or "none") }
    if #routine > 0 then L[#L + 1] = "ROUTINE: " .. table.concat(routine, "; ") end
    if remarks and remarks ~= "" then L[#L + 1] = "REMARKS: " .. remarks end
    -- fields: what the next level up sums (its sectors, enemies, losses and requests - never "" or an empty list in their place)
    return { title = title, body = table.concat(L, "\n"), keys = keys,
             totals = { contacts = #secs, eng = eng, wd = wd, lost = nLost },
             fields = { secs = secs, enemyL = enemyRaw, loc = table.concat(secs, ", "), enemy = table.concat(enemy, "; "), eng = eng, wd = wd,
                        lost = lost, short = "consolidated report", request = (#req > 0) and table.concat(req, "; ") or "none",
                        routine = (#routine > 0) and routine or nil } }
end
-- pure: the after-action report at contact close (code-built: no call, never fails). c = parsed sa_close; mine = his decisions
function A.SaAar(c, d, mine, dtg)
    local dec = {}
    for _, x in ipairs(mine or {}) do dec[#dec + 1] = A.SaDtg(x.t) .. " " .. x.words .. " (" .. x.auth .. ")" end
    local mins = math.max(1, math.floor((tonumber(c.dur) or 0) / 60 + 0.5))
    local L = { "AAR " .. dtg .. " FROM " .. rabbr(d.rank, d.tok) .. " " .. tostring(d.name) .. ((d.ship and d.ship ~= "") and (" (" .. d.ship .. ")") or ""),
                "LOC: " .. c.sec .. ", " .. mins .. " min of contact",
                "ENEMY: " .. c.foe .. (((tonumber(c.more) or 0) > 0) and (" and " .. c.more .. " more") or "") .. " - " .. ((c.alive == "1") and "out of contact" or "destroyed"),
                "OWN: engaged " .. ((c.eng ~= "") and c.eng or "none") .. "; withdrew " .. ((c.wd ~= "") and c.wd or "none") .. "; lost " .. ((c.lost ~= "") and c.lost or "none"),
                "DECISIONS: " .. ((#dec > 0) and table.concat(dec, "; ") or "none"),
                "NEXT: " .. (((tonumber(c.left) or 0) > 0) and (c.left .. " still withdrawing") or "ships back on their orders") }
    return table.concat(L, "\n")
end

-- ---------------------------------------------------------------- LIVE: routing up the chain (comms bind every word)
local function ui(name, t)
    if not AddUITriggeredEvent then return false end
    if t == nil then return pcall(AddUITriggeredEvent, "ai_influence", name) end
    return pcall(AddUITriggeredEvent, "ai_influence", name, t)
end
local function card(tok, text, prov, w)
    if not tok or not A.AddCardFact then return end
    local fn = function(c) A.AddCardFact(c, text, prov or "game_observed", w or 6, "report") end
    if A.MemLand then pcall(A.MemLand, tok, fn) elseif A.WithCard then pcall(A.WithCard, tok, fn) end
end
local function rosterBy(tok)
    for _, o in ipairs(A._corpsOfficersAll or {}) do if o.token == tok then return o end end
    return nil
end
local function curSec(d)
    local s = d and d.tok and A.SaSecOf(d.tok)   -- where MD last saw him (law review: the roster's sector can be 10 min old)
    if s then return s end
    local o = d and d.tok and rosterBy(d.tok)
    return (o and o.sector ~= "?" and o.sector) or (d and d.sec)
end
-- m = { from = d, sup, title, body, fields, flash, kind = sitrep|aar|request|recommend|orders, key, toPlayer }
-- CODEX conflict reports retry until native admission is acknowledged. Reuse the saved transport key.
function A.SaConflictKnown(token, key)
    local seq = tonumber(tostring(key or ""):match("^conflict:m%d+:(%d+)$"))
    return seq ~= nil and (tonumber(A._sa and A._sa.conflict and A._sa.conflict[tostring(token)]) or 0) >= seq
end
function A.SaRoute(m)
    local S, d, sup = A._sa, m.from, m.sup
    local conflictSeq = m.kind == "conflict" and tonumber(tostring(m.key or ""):match("^conflict:m%d+:(%d+)$"))
    local conflictTok = conflictSeq and tostring(d.tok or "")
    S.conflict = S.conflict or {}
    if conflictTok and not m.force and A.SaConflictKnown(conflictTok,m.key) then return "duplicate" end
    local function admitted()
        if conflictTok then S.conflict[conflictTok] = math.max(tonumber(S.conflict[conflictTok]) or 0, conflictSeq); S.dirty = true end
    end
    local who = rtitle(d.rank, d.tok) .. " " .. tostring(d.name)
    local isRecord = m.record == true or tostring(m.body or ""):find("^Fleet record:") ~= nil
    if not sup or sup.player then
        if m.kind == "aar" then slog("AIC SA AAR [" .. tostring(d.id) .. "] " .. who .. " - kept on his record (the Commander has CONTACT ENDED)"); return "kept" end
        -- CODEX F7: only the final player SITREP uses the chosen report transport; every officer hop stays unchanged.
        -- GEMINI INBOX-1 (817 live): pass the real author's seed on comms_incoming so INBOX HAIL opens their channel;
        -- never synthesize a caller seed for OfficerCallOffer or when d.seed is explicitly empty.
        local rawSeed = tostring(d.seed or "")
        local call=m.kind=="sitrep" and m.flash==true and A.REPORT_BY_CALL==true and A.OfficerCallOffer and A.OfficerCallOffer({
            seed=rawSeed,cmdid=tostring(d.id or ""),text=m.body,title=m.title,who=who,
            post=tostring(d.ship or ""),urgent=m.flash==true})
        local authorSeed = not isRecord and rawSeed or nil
        if authorSeed == "" and d.seed == nil and type(d.tok) == "string" then
            local rawS = d.tok:match("^npc(m?%d+)$")
            if rawS then authorSeed = rawS:gsub("^m", "-") end
        end
        if not call then
            ui("comms_incoming", { title = m.title, body = m.body, sender = isRecord and "Fleet record" or who,
                priority = m.flash and "high" or "normal", cmdid = tostring(d.id or ""), seed = authorSeed })
        end
        card(d.tok, (isRecord and "" or "I reported to the Commander: ") .. m.body:gsub("\n", " / "):sub(1, 240),
            isRecord and "game_observed" or "npc_claim", 6)
        slog("AIC SA SITREP [" .. tostring(d.id) .. "] " .. who .. " -> the Commander sent: " .. m.body:gsub("\n", " / "):sub(1, 120))
        return "sent"
    end
    local supWho = supLabel(sup)
    if m.flash then
        -- a FLASH is never consolidated: his superior knows at once (the caller enqueues his turn)
        card(sup.tok, who .. " " .. (m.kind == "recommend" and "recommends" or "asks") .. ": " .. m.body:gsub("\n", " / "):sub(1, 240), "npc_claim", 8)
        card(d.tok, "I sent to " .. supWho .. ": " .. m.title, "npc_claim", 6)
        slog("AIC SA SITREP [" .. tostring(d.id) .. "] " .. who .. " -> " .. supWho .. " flash: " .. m.title)
        return "flash"
    end
    if not A.SaInComms(rangeMode(), curSec(d), curSec(sup), netSet()) and not m.force then
        S.out[#S.out + 1] = { m = m, t = now() }
        admitted()
        S.dirty = true
        slog("AIC SA SITREP [" .. tostring(d.id) .. "] " .. who .. " -> " .. supWho .. " held: " .. m.body:gsub("\n", " / "):sub(1, 120))
        return "held"
    end
    A._subReports = A._subReports or {}
    local q = A._subReports[sup.seed] or {}
    A._subReports[sup.seed] = q
    S.seq = S.seq + 1
    q[#q + 1] = { who = rabbr(d.rank, d.tok) .. " " .. tostring(d.name), text = m.body:gsub("\n", " / "), key = tostring(d.tok) .. "_" .. tostring(m.key) .. "_" .. S.seq, sa = m.fields,
                  unit = A.ReportUnitOf and A.ReportUnitOf(d.tok) or nil }   -- REPORTS R3b the unit first in the consolidation
    while #q > (A.SA_CFG.heldMax or 8) do
        local x = table.remove(q, 1)
        slog("AIC SA REPORT DROPPED " .. tostring(x.key) .. " - " .. supWho .. " holds " .. (A.SA_CFG.heldMax or 8) .. " already")
    end
    local flat = m.body:gsub("\n", " / "):sub(1, 240)
    local fromAbbr = rabbr(d.rank, d.tok) .. " " .. tostring(d.name)
    card(d.tok, (isRecord and "" or ("I reported to " .. supWho .. ": ")) .. flat, isRecord and "game_observed" or "npc_claim", 6)
    card(sup.tok, (isRecord and ("Record received from " .. fromAbbr .. ": ") or (fromAbbr .. " reported: ")) .. flat, "npc_claim", 8)
    admitted()
    if not S.win[sup.seed] then S.win[sup.seed] = { t0 = now(), done = false, sup = sup } end
    S.dirty = true
    slog("AIC SA SITREP [" .. tostring(d.id) .. "] " .. who .. " -> " .. supWho .. " routed: " .. m.body:gsub("\n", " / "):sub(1, 120))
    return "routed"
end
local function heldOrderRecordBody(m)
    local k = tostring(m and m.kind or "")
    local sh = tostring(m and m.fields and m.fields.short or ""):lower()
    local rec
    if k == "taskrep" or sh:find("queued orders ended", 1, true) then
        rec = "The queued orders have ended."
    elseif sh:find("order cancelled", 1, true) then
        rec = "The assigned order was cancelled."
    elseif sh:find("order replaced", 1, true) then
        rec = "The assigned order was replaced."
    elseif sh:find("order ran", 1, true) then
        rec = "The assigned order ran to its end."
    else
        rec = "The assigned order's outcome is unknown."
    end
    return "Fleet record: " .. rec .. " No detailed task report came back."
end
-- held reports go when the writer and his superior are in comms; lost with his ship; expire after outMax
function A.SaDeliverHeld()
    local S = A._sa
    local keep = {}
    for _, h in ipairs(S.out) do
        local d, sup = h.m.from, h.m.sup
        if d.seed and S.lost[d.seed] then
            slog("AIC SA REPORT LOST [" .. tostring(d.id) .. "] " .. tostring(d.name) .. " - his ship was lost before it was in comms: " .. tostring(h.m.title))
        elseif now() - h.t > (A.SA_CFG.outMax or 1800) then
            slog("AIC SA REPORT EXPIRED [" .. tostring(d.id) .. "] " .. tostring(d.name) .. " - never in comms for 30 min: " .. tostring(h.m.title))
        elseif A.SaInComms(rangeMode(), curSec(d), curSec(sup), netSet()) then
            local mk = tostring(h.m.kind or "")
            local mb = tostring(h.m.body or "")
            if (mk == "order" or mk == "taskrep") and not mb:find("^Fleet record:")
                and A.UnbackedClaims and #A.UnbackedClaims(mb, nil, nil, true, nil, true) > 0 then
                h.m.body = heldOrderRecordBody(h.m)
                h.m.title = (A.ReportTitle and A.ReportTitle(mk) or "TASKREP - ") .. "Fleet record"
                h.m.record = true
            end
            h.m.force = true
            A.SaRoute(h.m)
        else
            keep[#keep + 1] = h
        end
    end
    if #keep ~= #S.out then S.dirty = true end
    S.out = keep
end
local function supOfSeed(seed)
    for _, o in ipairs(A._corpsOfficersAll or {}) do if o.seed == seed then return o end end
    return nil
end
-- the consolidated SITREP of a superior at the end of his window: one per window, REMARKS in his words (one background call)
-- REPORTS R3 (Ken 2026-10-29): an officer's report held for his superior (aic_reports.lua #484) opens the superior's consolidation
-- window, as an SA report does in SaRoute - so his consolidated SITREP goes up when the window closes, even when he has nothing of
-- his own to report. -> true when a window opened
function A.SaOpenWindow(seed, p)
    local S = A._sa
    seed = tostring(seed or "")
    if not S or seed == "" or seed == "nil" or S.win[seed] then return false end
    local o = supOfSeed(seed)
    local sup = o and { tok = o.token, seed = o.seed, name = o.name, id = o.id, ship = o.ship, sec = o.sector, rank = rankOf(o, A._rankRegistry) }
        or { seed = seed, name = tostring((p and p.up) or "his superior") }
    S.win[seed] = { t0 = now(), done = false, sup = sup }
    S.dirty = true
    slog("AIC SA WINDOW opened for " .. supLabel(sup) .. " - " .. tostring(p and p.cmdr or "an officer") .. "'s report came up")
    return true
end
function A.SaRoutineMode()
    if A._tuneLoaded == true and A.TuneGet then return A.TuneGet("o_voiceRoutine") end
end

-- Put the speaker's own recorded fact in the existing report window. Never evict a
-- tactical report to make room. The producer retains its individual route on refusal.
local function queueRoutine(token, key, text, nativeShipId, nativeKey, persistResult)
    local S = A._sa
    if S.restored ~= true then return false end
    local officer = rosterBy(token)
    local seed = officer and tostring(officer.seed or "")
    if not seed or not seed:match("^%-?%d+$") or S.lost[seed] or not officer.id or officer.id == "" then return false end
    if nativeShipId and nativeShipId ~= officer.id then return false end
    if persistResult then
        if A.CardRoute and A.CardRoute("aic_sa_state") ~= "aic_sa_state" then return false end
    end
    local reportKey = "routine:" .. tostring(key)
    if persistResult then
        -- The window already owns this report while remarks are being written.
        for _, pending in ipairs(S.consWait or {}) do
            if pending.seed == seed and pending.active and pending.active() then
                for _, entry in ipairs(pending.entries) do
                    if entry.key == reportKey then return not nativeKey or A.SaKeep(true, nativeKey) end
                end
            end
        end
    end
    local w = S.win[seed]
    if w and w.done then return false end
    local line = trim(asc(tostring(text or "")):gsub("%s+", " "))
    if persistResult and line ~= trim(tostring(text or ""):gsub("%s+", " ")) then return false end
    if line == "" or (nativeShipId and #line > 240) then return false end
    line = line:sub(1, 240)
    A._subReports = A._subReports or {}
    local q = A._subReports[seed] or {}
    for _, e in ipairs(q) do
        if e.key == reportKey then return not nativeKey or A.SaKeep(true, nativeKey) end
    end
    if #q >= (A.SA_CFG.heldMax or 8) then return false end
    local savedCount = 0
    for _, held in pairs(A._subReports) do
        for _, e in ipairs(held) do if e.sa then savedCount = savedCount + 1 end end
    end
    for _, pending in ipairs(S.consWait or {}) do
        if pending.active and pending.active() then
            for _, e in ipairs(pending.entries) do
                if e.sa and e.sa.routine then savedCount = savedCount + 1 end
            end
        end
    end
    if savedCount >= (A.SA_CFG.keepSub or 12) then return false end
    local wasDirty = S.dirty
    if not w then A.SaOpenWindow(seed, { up = officer.name, cmdr = officer.name }) end
    A._subReports[seed] = q
    q[#q + 1] = { who = officer.name, text = line, key = reportKey, sa = { routine = { line }, routineOnly = true } }
    S.dirty = true
    if (nativeKey or persistResult) and not A.SaKeep(true, nativeKey) then
        q[#q] = nil
        if #q == 0 then A._subReports[seed] = nil end
        S.win[seed], S.dirty = w, wasDirty
        return false
    end
    slog("AIC SA ROUTINE queued " .. reportKey .. " for " .. tostring(officer.name))
    return true
end
function A.SaQueueRoutine(token, key, text, nativeShipId, nativeKey)
    return A.SaRoutineMode() == 1 and queueRoutine(token, key, text, nativeShipId, nativeKey)
end

-- DEC-233: own result in the top officer's window; subordinate legs keep their comms route.
local function foldOrderResults()
    return A._tuneLoaded == true and A.TuneGet and A.TuneGet("m_routineResults") == 1
end

function A.SaQueueOrderResult(token, key, text, ship)
    if not foldOrderResults() or not key or key == "" or not ship or ship == "" then return false end
    local superior = A.SaSuperior({tok=token, id=ship}, A._corps, A._rankRegistry, A._corpsOfficersAll, nil)
    if not superior or not superior.player then return false end
    return queueRoutine(token, "order:" .. key, text, ship, nil, true)
end

function A.SaQueueAcceptedResult(token, ship, text, nativeKey)
    if not foldOrderResults() or not nativeKey or not nativeKey:match("^v%d+$") then return false end
    local sender = rosterBy(token)
    if not sender or sender.id ~= ship then return false end
    local recipient = sender
    local route = {cmdid=ship, cmdr=sender.name}
    local chain = A.ReportChainUp and A.ReportChainUp(route, token)
    if chain == "chain" then
        recipient = supOfSeed(route.upseed)
    elseif not chain and sender.vcmd and sender.vcmd ~= "" then
        recipient = nil
        for _, officer in ipairs(A._corpsOfficersAll or {}) do
            if officer.id == sender.vcmd then recipient = officer; break end
        end
    end
    if not recipient or not recipient.token or not recipient.id then return false end
    if recipient ~= sender then
        local mode = rangeMode()
        if mode > 0 then
            local fromSector = A.SaSecOf(token) or sender.sector
            local toSector = A.SaSecOf(recipient.token) or recipient.sector
            if not fromSector or fromSector == "" or not toSector or toSector == "" then return false end
            if not A.SaInComms(mode, fromSector, toSector, netSet()) then return false end
        end
        text = tostring(sender.name or ship) .. ": " .. text
    end
    return queueRoutine(recipient.token, "ack:" .. nativeKey, text, recipient.id, nativeKey, true)
end

function A.SaConsolidateTick()
    local S = A._sa
    local t = now()
    -- the windows that are due, collected FIRST: routing a consolidated report up can open the next level's window, and a key
    -- added to S.win while pairs() walks it is undefined behaviour (law review)
    local due = {}
    for seed, w in pairs(S.win) do if t >= w.t0 + (A.SA_CFG.consWindow or A.SA_CFG.cool or 420) then due[#due + 1] = { seed = seed, w = w } end end
    table.sort(due, function(a, b) return tostring(a.seed) < tostring(b.seed) end)
    for _, dw in ipairs(due) do
        local seed, w = dw.seed, dw.w
        if S.win[seed] == w then
            if t >= (w.retryAt or 0) then -- leave a held window intact until its retry is due
            local q = (A._subReports or {})[seed] or {}
            local mine, rest = {}, {}
            for _, e in ipairs(q) do if e.sa then mine[#mine + 1] = e else rest[#rest + 1] = e end end
            S.win[seed] = nil
            S.dirty = true
            if not w.done and #mine > 0 then
                -- CODEX report recovery: a governor hold is not delivery. Retain the due trigger,
                -- without overwriting a newer window opened while asynchronous admission was pending.
                local function heldWindow()
                    local pending = S.win[seed] or w
                    pending.done, pending.retryAt = false, now() + 30
                    S.win[seed], S.dirty = pending, true
                end
                local hasRoutine, onlyRoutine = false, true
                for _, e in ipairs(mine) do
                    hasRoutine = hasRoutine or e.sa.routine ~= nil
                    onlyRoutine = onlyRoutine and e.sa.routineOnly == true
                end
                local plainRoutine = onlyRoutine and A.VOICE and A.VOICE.mode == 0
                local ticket = not plainRoutine and A.LlmAllow and A.LlmAllow("reports",{what="consolidate:"..seed,max_tokens=320}) or {}
                if ticket.held then
                    heldWindow()
                    if A.HealthNote then A.HealthNote("military","consolidation","budget held") end
                    slog("AIC SA CONSOLIDATED "..seed.." held - subordinate reports remain as sent")
                else
                if A._subReports then A._subReports[seed] = rest end
                local sup = w.sup
                local o = supOfSeed(seed)
                if o then sup = { tok = o.token, seed = o.seed, name = o.name, id = o.id, ship = o.ship, sec = o.sector, rank = rankOf(o, A._rankRegistry) } end
                local up = A.SaSuperior(sup, A._corps, A._rankRegistry, A._corpsOfficersAll, nil)
                local function send(remarks)
                    local C = A.SaConsolidate(mine, sup, A.SaDtg(now()), remarks)
                    local nk = {}
                    for _, k in ipairs(C.keys) do nk[#nk + 1] = tostring(k) end
                    slog("AIC SA CONSOLIDATED " .. supLabel(sup) .. " -> " .. supLabel(up) .. " keys=" .. #C.keys .. " (" .. table.concat(nk, ","):sub(1, 160) .. ")")
                    A.SaRoute({ from = sup, sup = up, title = C.title, body = C.body, kind = "sitrep", key = "c" .. seed, fields = C.fields })
                end
                local sys = "You are " .. supLabel(sup) .. (hasRoutine
                    and ". These are your routine entries and any reports received. Routine entries do not establish tactical events.\n"
                    or ". These reports came up to you from your officers in the last minutes:\n")
                for _, e in ipairs(mine) do sys = sys .. e.who .. ": " .. tostring(e.text):sub(1, 300) .. "\n" end
                sys = sys .. "Write the REMARKS of your consolidated situation report to " .. supLabel(up) .. ": 1-3 sentences in your own voice,"
                    .. " only from these reports. Respond with only the remarks."
                local answered = false
                -- #906 S1 remarks are "reports" on the background lane: they never take the front slot from a real decision (E10)
                local okS = not plainRoutine and A.SendDirect and pcall(A.SendDirect, { { role = "system", content = sys } }, { bg = true, max_tokens = 320, cat = "reports",ticket=ticket }, function(ok, reply, _, err)
                    if answered then return end
                    answered = true
                    S.dirty = true
                    -- #906 S1 refused: no remarks are written for him - the consolidated report goes with its fields only
                    if A.LlmHeld and A.LlmHeld(err) then
                        A._subReports=A._subReports or {};local q=A._subReports[seed] or {};A._subReports[seed]=q
                        for _,e in ipairs(mine)do q[#q+1]=e end
                        heldWindow()
                        slog("AIC SA CONSOLIDATED "..supLabel(sup).." held - subordinate reports remain as sent");return
                    end
                    local r = ok and trim(asc(tostring(reply or "")):gsub("%s+", " ")) or ""
                    if r:upper():find("^SILENT") then r = "" end
                    if not ok then slog("AIC SA CONSOLIDATED " .. supLabel(sup) .. " - remarks not written (" .. tostring(err) .. "): fields only") end
                    send((#r >= 8) and r:sub(1, 400) or nil)
                end)
                if not okS then answered = true; send(nil) end
                S.consWait = S.consWait or {}
                local pending = { t = t, fire = function()
                    if not answered then
                        answered = true
                        S.dirty = true
                        slog("AIC SA CONSOLIDATED " .. supLabel(sup) .. " - no remarks in 120 s: fields only")
                        send(nil)
                    end
                end }
                if not answered then
                    pending.seed, pending.window, pending.entries = seed, w, mine
                    pending.active = function() return not answered end
                end
                S.consWait[#S.consWait + 1] = pending
            end
            end
            end
        end
    end
    local keep = {}
    for _, c in ipairs(S.consWait or {}) do if t - c.t >= 120 then c.fire() else keep[#keep + 1] = c end end
    S.consWait = keep
end
-- his own SITREP folds the routine reports held for him in this window (one consumer, then the window is spent)
local function foldHeld(d, F)
    local S = A._sa
    if not d.seed then return 0 end
    local w = S.win[d.seed]
    local q = (A._subReports or {})[d.seed]
    if not w or w.done or not q then return 0 end
    local mine, rest = {}, {}
    for _, e in ipairs(q) do if e.sa then mine[#mine + 1] = e else rest[#rest + 1] = e end end
    if #mine == 0 then return 0 end
    A._subReports[d.seed] = rest
    w.done = true
    local eng, wd = 0, 0
    local who, routine = {}, {}
    addRoutine(routine, F.sa and F.sa.routine)
    -- their losses, sectors and requests are his report's too (law review #2: folded reports lost their losses)
    local lost, seenL = {}, {}
    for _, x in ipairs((F.sa and F.sa.lost) or {}) do if not seenL[x] then seenL[x] = true; lost[#lost + 1] = x end end
    local secs, enemyL, seenS = {}, {}, {}
    local function addSec(loc, en) loc = tostring(loc or ""); if loc ~= "" and not seenS[loc] then seenS[loc] = true; secs[#secs + 1] = loc; enemyL[#enemyL + 1] = en or "as reported" end end
    if F.sa then addSec(F.sa.loc, F.sa.enemy) end
    local req = {}
    for _, e in ipairs(mine) do
        addRoutine(routine, e.sa.routine)
        if not e.sa.routineOnly then
            eng = eng + (tonumber(e.sa.eng) or 0); wd = wd + (tonumber(e.sa.wd) or 0); -- REPORTS R3b2 (live: Ho t'Plt folded 8 reports): the UNIT first here too ("Task Group 1A Element 2 (LT Rahim Fujiwara): withdrawing")
            who[#who + 1] = ((e.unit and e.unit ~= "") and (tostring(e.unit) .. " (" .. tostring(e.who) .. ")") or tostring(e.who)) .. ": " .. tostring(e.sa.short or "reported")
            for _, x in ipairs(e.sa.lost or {}) do if not seenL[x] then seenL[x] = true; lost[#lost + 1] = x end end
            if type(e.sa.secs) == "table" and #e.sa.secs > 0 then
                for i, loc in ipairs(e.sa.secs) do addSec(loc, type(e.sa.enemyL) == "table" and e.sa.enemyL[i] or nil) end
            else
                addSec(e.sa.loc, e.sa.enemy)
            end
            if e.sa.request and e.sa.request ~= "none" and e.sa.request ~= "" then req[#req + 1] = e.who .. ": " .. e.sa.request end
        end
    end
    if #who > 0 then
        F.own = F.own .. "; under my officers: " .. eng .. " engaged, " .. wd .. " withdrew (" .. table.concat(who, "; ") .. ")"
    end
    F.losses = (#lost > 0) and joinNames(lost, 6) or "none"
    if #req > 0 then F.request = ((F.request and F.request ~= "none") and (F.request .. "; ") or "") .. table.concat(req, "; ") end
    if F.sa then
        F.sa.lost, F.sa.secs, F.sa.enemyL = lost, secs, enemyL
        F.sa.eng = (tonumber(F.sa.eng) or 0) + eng
        F.sa.wd = (tonumber(F.sa.wd) or 0) + wd
        F.sa.request = F.request
        if #routine > 0 then F.sa.routine = routine end
    end
    A._sa.dirty = true
    slog("AIC SA CONSOLIDATED [" .. tostring(d.id) .. "] " .. tostring(d.name) .. " folded keys=" .. #mine .. " into his own SITREP")
    return #mine
end

-- ---------------------------------------------------------------- LIVE: the turn
local function talkingTo(d)
    local term = rawget(_G, "X4_Terminal_Menu")
    if not (type(term) == "table" and term.active and A.Counterparty) then return false end
    local ok, cp = pcall(A.Counterparty)
    return ok and type(cp) == "table" and cp.name ~= nil and cp.name == d.name
end
local function dLabel(d) return "[" .. tostring(d.id) .. "] " .. rtitle(d.rank, d.tok) .. " " .. tostring(d.name) end

function A.SaOnContact(p)
    local S, cfg = A._sa, A.SA_CFG
    local c = A.SaParseContact(p)
    if not c or not cfg.on then return end
    local t = now()
    if c.trig == "loss" then S.lossT[c.key] = t end
    -- where MD sees each officer now (fresher than the roster for comms and routing)
    for _, r in ipairs(c.rows) do if r.tok then noteSec(r.tok, (r.sec ~= "" and r.sec) or ((r.km >= 0) and c.sec or nil)) end end
    for _, cm in pairs(c.cmds) do if cm.tok then noteSec(cm.tok, cm.sec) end end
    S.con = S.con or {}
    for k, x in pairs(S.con) do if t - (x.t or t) > 300 or t < (x.t or t) then S.con[k] = nil end end
    S.con[c.key] = { c = c, t = t }
    return A.SaOffer(c, t)
end
-- #277: an event the player's fleet hears of (a ship hit, one lost) goes to the officers of the contact it belongs to - the one
-- place a fight is decided. Same cooldowns, same queue (one entry per officer and contact). No fresh contact there: nothing.
function A.SaFromEvent(ev)
    local S, cfg = A._sa, A.SA_CFG
    if not cfg.on or type(ev) ~= "table" or ev.source == "sa_receipt" then return false end
    local ty = tostring(ev.type or ""):lower()
    if ty ~= "combat" and ty ~= "war" and ty ~= "loss" then return false end
    local sec, t, best = A.SaPlace(ev.where), now(), nil
    if not sec or tostring(ev.subtype or ""):match("^order_") then return false end
    for _, x in pairs(S.con or {}) do
        if x.c.sec == sec and t >= x.t and t - x.t <= (cfg.stale or 90) and (not best or x.t > best.t) then best = x end
    end
    if not best then
        -- said only where an officer of ours stands: a fight nobody of ours is near is no business of the fleet
        for _, o in ipairs(A._corpsOfficersAll or {}) do
            if (A.SaSecOf(o.token) or o.sector) == sec then return false, "no contact of ours in " .. sec end
        end
        return false
    end
    A.SaOffer(best.c, best.t, true)
    return true
end
function A.SaOffer(c, t, quiet)
    local S, cfg = A._sa, A.SA_CFG
    local ds, why = A.SaPickDeciders(c, A._corps, A._rankRegistry, A._corpsOfficersAll, rangeMode(), netSet())
    if not ds and quiet then return end
    if not ds then slog("AIC SA NO DECIDER " .. c.sec .. " - " .. tostring(why)); return end
    for _, d in ipairs(ds) do
        -- an officer already asked, or being asked, about this contact is not asked again for an event out of it
        if quiet and ((S.busy and S.busy.T.d.tok == d.tok) or (S.wait and S.wait.e.tok == d.tok)
            or not A.SaCooling(S, d.tok, c.key, c.trig, now(), cfg, false)) then return end
        local bey = #(d.beyond or {})
        slog("AIC SA DECIDER " .. dLabel(d) .. " " .. c.sec .. " - " .. (d.remote and ("remote in " .. tostring(d.sec)) or "on scene")
            .. " command=" .. #d.cmd .. ((bey > 0) and (" beyond=" .. bey) or "") .. " trig=" .. c.trig)
        local ok, cw = A.SaCooling(S, d.tok, c.key, c.trig, t, cfg, false)
        if not ok then
            local l = S.last[d.tok]
            local left = (cw == "gap") and math.max(0, (cfg.gap or 60) - (t - (S.call[d.tok] or t))) or (l and math.max(0, cfg.cool - (t - l.t)) or 0)
            slog("AIC SA COOL " .. dLabel(d) .. " " .. math.floor(left) .. "s left (" .. c.trig .. ")")
        else
            local dropped = A.SaQueuePush(S.q, { tok = d.tok, key = c.key, sec = c.sec, sev = SEV[c.trig] or 1, trig = c.trig, t = t, d = d, c = c }, cfg)
            slog("AIC SA QUEUED " .. dLabel(d) .. " " .. c.sec .. " trig=" .. c.trig .. " sev=" .. (SEV[c.trig] or 1) .. " queue=" .. #S.q)
            if dropped then slog("AIC SA STALE " .. dLabel(dropped.d) .. " " .. tostring(dropped.sec) .. " - the queue is full (" .. (cfg.qMax or 12) .. ")") end
        end
    end
end
-- a superior's own turn on a subordinate's call (S1) or recommendation: support severity, reopens once per window
function A.SaEnqueueSuperior(sup, T, kind, pending)
    local S, cfg = A._sa, A.SA_CFG
    if not sup or sup.player or not sup.tok then return false end
    local t = now()
    local d = { tok = sup.tok, seed = sup.seed, id = sup.id, name = sup.name, sec = sup.sec, rank = sup.rank, rn = rn(sup.rank),
                subs = (rosterBy(sup.tok) or {}).subs, remote = (sup.sec ~= T.f.sec), cmd = {}, beyond = {} }
    local ok, cw = A.SaCooling(S, d.tok, T.f.key, kind, t, cfg, false)
    if not ok then slog("AIC SA COOL " .. dLabel(d) .. " - " .. tostring(cw) .. " (" .. kind .. ")"); return false end
    A.SaQueuePush(S.q, { tok = d.tok, key = T.f.key, sec = T.f.sec, sev = SEV[kind] or 2, trig = kind, t = t, d = d, c = T.e and T.e.c,
                         req = { kind = kind, from = rtitle(T.d.rank, T.d.tok) .. " " .. tostring(T.d.name), fromD = T.d, words = (T.opt and T.opt.words) or "support",
                                 pending = pending, turn = pending and T.f.turn or nil, due = pending and T.unodir or nil } }, cfg)
    slog("AIC SA QUEUED " .. dLabel(d) .. " " .. T.f.sec .. " trig=" .. kind .. " sev=" .. (SEV[kind] or 2) .. " queue=" .. #S.q)
    return true
end

function A.SaTick()
    local S, cfg = A._sa, A.SA_CFG
    local t = now()
    if S.lastTick and t - S.lastTick < 2 and t >= S.lastTick then return end
    S.lastTick = t
    if S.qualsDue then   -- 1216: a rank was written (aic_rank registryPut): who may decide, and by what title
        local tok, known = S.qualsDue, false
        S.qualsDue = nil
        for _, o in ipairs(A._corpsOfficersAll or {}) do if o.token == tok then known = true; break end end
        pcall(A.SaPushQuals)
        -- 1217 (live 1216): the captain of a ship new since the last roster (10 min) is not on it - one fresh roster, which pushes again
        if not known and (S.rosterAsk == nil or t - S.rosterAsk >= 30 or t < S.rosterAsk) then S.rosterAsk = t; ui("corps_scope", {}) end
    end
    -- what must outlive a reload comes back first (engine review #7); nobody is asked before it has
    if S.restored ~= true then
        pcall(A.SaRestore)
        if S.restored ~= true then return end
    end
    pcall(A.SaDeliverHeld)
    pcall(A.SaConsolidateTick)
    pcall(A.SaKeep, false)
    if A.VerbExpirePending then pcall(A.VerbExpirePending, t) end   -- #277: an order never answered for stays unconfirmed
    if S.wait then
        if t - S.wait.t > (cfg.waitFacts or 5) then
            slog("AIC SA NO FACTS " .. dLabel(S.wait.e.d) .. " - no answer from the fleet net")
            A.SaNoDecisionCool(S, S.wait.e.tok, t, cfg)
            S.wait = nil
        end
        return
    end
    if S.busy then
        -- REAL seconds (law review #4): under SETA 150 game s are 15 real s, and the call was still in flight
        if rnow() - (S.busy.rt or rnow()) > (cfg.busyReal or 160) then
            slog("AIC SA NO DECISION " .. dLabel(S.busy.T.d) .. " - the call never came back")
            A.SaNoDecisionCool(S, S.busy.T.d.tok, t, cfg)
            S.busy = nil
        end
        return
    end
    if not cfg.on then S.q = {}; return end
    if #S.q == 0 then return end
    -- the front slot still holds a call (one given up here that never returned): wait, never spend a call on "slot busy"
    if A.FrontSlotState and (tonumber(A.FrontSlotState()) or 0) > 0 then return end
    local e, dropped, deferred = A.SaQueuePop(S.q, t, cfg, function(x) return talkingTo(x.d) end)
    for _, x in ipairs(dropped) do
        slog("AIC SA STALE " .. dLabel(x.d) .. " " .. tostring(x.sec) .. " waited " .. math.floor(t - (x.t0 or x.t)) .. "s")
        if x.nb and A.BudgetWaitCancel then pcall(A.BudgetWaitCancel, "fire", x.tok) end   -- 1218: his place in the line goes with him
    end
    for _, x in ipairs(deferred) do
        if (S.deferLog[x.tok] or -1e9) + 30 <= t then S.deferLog[x.tok] = t; slog("AIC SA DEFER " .. dLabel(x.d) .. " - in conversation with the Commander") end
    end
    if not e then return end
    if not A.SaBudgetOk(S.ring, t, cfg) then
        A.SaQueuePush(S.q, e, cfg)   -- waits for the ring to free (it may go stale)
        if (S.budgetLog or -1e9) + 30 <= t then S.budgetLog = t; slog("AIC SA BUDGET " .. #S.ring .. " decisions in " .. (cfg.window or 600) .. " s - " .. dLabel(e.d) .. " waits") end
        return
    end
    local ok, cw = A.SaCooling(S, e.tok, e.key, e.trig, t, cfg, true)
    if not ok then slog("AIC SA COOL " .. dLabel(e.d) .. " - " .. tostring(cw) .. " (" .. tostring(e.trig) .. ")"); return end
    if cw then e.reopen = cw; slog("AIC SA REOPEN " .. dLabel(e.d) .. " " .. cw:gsub("^reopen ", "")) end
    S.seq = S.seq + 1
    S.wait = { t = t, req = S.seq, e = e }
    -- his superior's ship rides along: MD reads where it is NOW and whether the two are in comms (law review: stale roster sector)
    local okS, sup0 = pcall(A.SaSuperior, { tok = e.d.tok, id = e.d.id, rank = e.d.rank }, A._corps, A._rankRegistry, A._corpsOfficersAll,
        { rows = e.c and e.c.rows, cmds = e.c and e.c.cmds })
    ui("sa_refresh", { key = e.key, by = tostring(e.d.id), req = S.seq, sup = (okS and type(sup0) == "table" and not sup0.player and sup0.id) and tostring(sup0.id) or "" })
end

-- the turn's context from fresh facts: his command now, his superior, who is in comms, the menu, the facts block, the prompt
function A.SaBuildTurn(e, f)
    local st, reg, roster = A._corps, A._rankRegistry, A._corpsOfficersAll
    local d0 = e.d
    local ro = d0.tok and rosterBy(d0.tok)
    local rk = rankOf({ token = d0.tok, subs = d0.subs, force = ro and ro.force or nil }, reg)
    local d = { tok = d0.tok, seed = d0.seed, id = d0.id, name = d0.name, rank = rk, rankKey = rk, rn = rn(rk), remote = not (f.me and f.me.on),
                sec = (f.me and f.me.sec ~= "" and f.me.sec) or d0.sec, ship = f.me and (f.me.name .. " " .. f.me.id) or nil }
    d.by = rtitle(rk, d.tok) .. " " .. tostring(d.name)
    d.cmd, d.beyond = A.SaCommandOf(d, f.own, st, capOf(rk), d0.exclude, A.SaIdTok(f.own, (e.c and e.c.cmds) or {}, roster))
    d.sup = A.SaSuperior(d, st, reg, roster, { rows = f.own, cmds = (e.c and e.c.cmds) or {} })
    d.pin = f.pin
    if d.sec and d.sec ~= "" then noteSec(d.tok, d.sec) end
    if d.sup.player then
        d.supIn = f.pin
    elseif f.supin == 0 or f.supin == 1 then
        -- MD read his superior's ship just now (Sa_link, the one rule): that answer, and the sector it is in, win over the roster
        d.supIn = (f.supin == 1)
        if f.supsec ~= "" then d.sup.sec = f.supsec; noteSec(d.sup.tok, f.supsec) end
    else
        d.supIn = A.SaInComms(rangeMode(), d.sec, curSec(d.sup), netSet())
    end
    d.officers = A.SaOfficersHere(f, d, reg)
    if st and st.by and st.by[d.tok] and A.CorpsLayout then
        local ok, L = pcall(A.CorpsLayout)
        local b = ok and L and L.byId and L.byId[st.by[d.tok]]
        if b and b.scope then d.scope = b.scope end
    end
    local S = A._sa
    local lossT = S.lossT[f.key]
    local underFire = A.SaUnderFire(f.fire, lossT, now())
    if e.req then
        d.request = { kind = e.req.kind, from = e.req.from, words = e.req.words, due = e.req.due, pending = e.req.pending, turn = e.req.turn }
        local held = (A._subReports or {})[d.seed]
        if held and #held > 0 then
            local L = {}
            for _, h in ipairs(held) do L[#L + 1] = h.who .. ": " .. tostring(h.text) end
            d.reports = table.concat(L, " || ")
        end
    end
    local intent = A.SaStandingIntent(d)
    local ctx = { cfg = A.SA_CFG, rankKey = rk, sup = d.sup, supIn = d.supIn, pin = d.pin, underFire = underFire, request = nil, intent = intent }
    if d.request then
        ctx.request = { kind = d.request.kind, from = d.request.from, words = d.request.words, turn = d.request.turn,
                        pending = (d.request.kind == "recommend" and d.request.pending) and true or false }
    end
    local opts, band = A.SaMenu(f, d, ctx)
    local block = A.SaFactsBlock(f, d)
    local extras = { fightSector = f.sec, intent = intent }
    local cards = A._corpsUI and A._corpsUI.cards
    if type(cards) == "table" and cards[d.tok] and A.CommandTemperament then local ok, tp = pcall(A.CommandTemperament, cards[d.tok]); if ok then extras.temper = tp end end
    if A.ConfBlockFor and f.me then local ok, cb = pcall(A.ConfBlockFor, d.tok, f.me.hull); if ok and type(cb) == "string" then extras.conf = trim(cb) end end
    local prompt = A.SaPrompt(d, block, opts, extras)
    return { e = e, f = f, d = d, opts = opts, band = band, block = block, prompt = prompt, ctx = ctx, underFire = underFire, intent = intent }
end

function A.SaOnFacts(p)
    local S = A._sa
    local f = A.SaParseFacts(p)
    if not S.wait or f.req ~= S.wait.req then return end
    local e = S.wait.e
    S.wait = nil
    if f.gone then slog("AIC SA NO FACTS " .. dLabel(e.d) .. " - " .. tostring(f.why)); return end
    if e.trig == "contact" and #(f.foe or {}) == 0 then
        slog("AIC SA NOTHING TO DECIDE " .. dLabel(e.d) .. " - no enemy in contact")
        return
    end
    f.at = now()
    local ok, T = pcall(A.SaBuildTurn, e, f)
    if not ok then slog("AIC SA NO DECISION " .. dLabel(e.d) .. " - the turn could not be built: " .. tostring(T)); return end
    if #T.opts <= 1 then slog("AIC SA NOTHING TO DECIDE " .. dLabel(e.d) .. " - no course but standing on"); return end
    S.open = S.open or {}
    for k, x in pairs(S.open) do if now() - (x.f.at or 0) > (A.SA_CFG.stale or 90) then S.open[k] = nil end end
    if f.turn then S.open[f.turn] = T end
    -- #277 (Ken 2026-12-21): Jev chooses first for the player's own captains when it is PRIMARY; unsure or silent, the model decides
    if not e.jevPassed and A.SaJevFirst and A.SaJevFirst(T) then return end
    A.SaCall(T, false)
end

function A.SaNoDecision(T, why, raw)
    local S = A._sa
    S.stats.nodec = (S.stats.nodec or 0) + 1
    A.SaNoDecisionCool(S, T.d.tok, now(), A.SA_CFG)
    slog("AIC SA NO DECISION " .. dLabel(T.d) .. " - " .. tostring(why) .. " raw=" .. tostring(raw or ""):gsub("%s+", " "):sub(1, 160))
end

-- GEMINI SPEC-EMERGENCE-1 E0 (#175): failed/unreadable call falls back to standing intent, never to nothing.
function A.SaStandingFallback(T)
    if type(T) ~= "table" or type(T.opts) ~= "table" then return nil end
    local byId = {}
    for _, o in ipairs(T.opts) do
        if o.order then byId[o.id] = o end
    end
    local intent = T.intent or A.SaStandingIntent(T.d)
    local orderIds = (intent.roe ~= "defensive") and { "E1", "D1", "D2", "D3", "W1" } or { "D1", "D2", "D3", "W1" }
    -- Own-authority first: never strip a recommendation into an unauthorized immediate order on model failure.
    for _, id in ipairs(orderIds) do
        local o = byId[id]
        if o and not o.rec then return o end
    end
    for _, id in ipairs(orderIds) do
        local o = byId[id]
        if o then return o end
    end
    return nil
end

function A.SaApplyStandingFallback(T, why, raw)
    local cfg = A.SA_CFG
    if not cfg.on then A.SaNoDecision(T, why, raw); return false end
    if A.SaJevRecover and A.SaJevRecover(T, why, raw) then return true end   -- #277: Jev as RECOVERY, once, before doctrine
    local t = now()
    if T and T.f and (t - (T.f.at or t) > (cfg.stale or 90)) then
        A.SaNoDecision(T, "the facts are " .. math.floor(t - T.f.at) .. " s old", raw)
        return false
    end
    local fb = A.SaStandingFallback(T)
    if not fb then
        A.SaNoDecision(T, why, raw)
        return false
    end
    local actOpt = {}
    for k, v in pairs(fb) do actOpt[k] = v end
    if not actOpt.auth then actOpt.auth = "own" end
    local intent = (T and T.intent) or A.SaStandingIntent(T and T.d)
    local oid = (T and T.d and (T.d.id or T.d.name)) or "?"
    slog("AIC SA FALLBACK " .. tostring(oid) .. " standing intent (" .. tostring(actOpt.id) .. ": " .. tostring(actOpt.words) .. ")" .. (actOpt.rec and " (recommend)" or "") .. " why=" .. tostring(why))
    local reason = "Model unavailable (" .. tostring(why or "fallback") .. "); " .. (actOpt.rec and "recommending" or "carrying out") .. " standing intent (" .. tostring(intent.mission) .. ", ROE " .. tostring(intent.roe) .. ")."
    local okD, derr = pcall(A.SaDecide, T, { opt = actOpt, reason = reason, sitrep = nil, fallback = true })
    if not okD then
        slog("AIC SA NO DECISION " .. dLabel(T.d) .. " - fallback could not be carried out: " .. tostring(derr))
        return false
    end
    return true
end

-- #277: the open contact turn a verb may act in, for this officer, with the first of the named courses it offers him | nil, why
function A.SaOpenTurn(turn, agent, coas)
    local S = A._sa
    local T = S.open and turn ~= nil and S.open[tostring(turn)] or nil
    if not T then return nil, "no contact turn on record" end
    if T.decided then return nil, "that turn is already decided" end
    local tok = type(agent) == "table" and tostring(agent.token or agent.id or "") or ""
    if tok ~= tostring(T.d.tok or "") then return nil, "another officer's contact" end
    for _, id in ipairs(coas or {}) do
        for _, o in ipairs(T.opts) do if o.id == id and o.order then return T, o end end
    end
    return nil, "not a course open to him in this contact"
end

-- #277 JEV FOR THE PLAYER'S OWN CAPTAINS (setting j_emergence). It picks one of the courses this turn offers him - the same list the
-- model would read - and the pick goes through the same SaDecide. The reason is the plain facts, never words put in his mouth.
local BAND_WORD = { SUPERIOR = "we are the stronger side", PARITY = "the strengths are about even", OUTGUNNED = "we are outgunned", OVERMATCHED = "we are overmatched" }
function A.SaJevReason(T)
    local n = 0
    for _, g in ipairs(T.f.foe or {}) do n = n + (tonumber(g.n) or 1) end   -- live 1204: "2 XEN B" is one row, two ships
    local L = { (n > 0) and (n .. " hostile contact" .. ((n == 1) and "" or "s") .. " in " .. (A.SaPlace(T.f.sec) or A.SA_NOWHERE)) or ("no hostile in contact in " .. (A.SaPlace(T.f.sec) or A.SA_NOWHERE)) }
    if BAND_WORD[T.band or ""] and n > 0 then L[#L + 1] = BAND_WORD[T.band] end
    L[#L + 1] = T.underFire and "we are under fire" or "we are not under fire"
    if #(T.f.lost or {}) > 0 then L[#L + 1] = #T.f.lost .. " of ours lost" end
    return table.concat(L, "; ")
end
-- pure (1223, live 1222: "under severe hostile fire" with UNDER FIRE: no in his facts): a reason or report that says he is being shot at
-- when his facts say he is not is not kept - the plain facts stand in its place.
function A.SaFalseFire(T, text)
    if T.underFire then return false end
    local low = " " .. tostring(text or ""):lower()
    for clause in low:gmatch("[^%.,;:]+") do
        local a = clause:find("%f[%a]under [%a%s%-]-%f[%a]fire%f[%A]")
        if a then
            local lead = clause:sub(1, a - 1)
            if not lead:find("%f[%a]not%f[%A]") and not lead:find("n't%f[%A]") and not lead:find("%f[%a]no%f[%A]") and not lead:find("%f[%a]if%f[%A]")
                and not lead:find("%f[%a]com[ei]") and not lead:find("%f[%a]before%f[%A]") and not lead:find("%f[%a]avoid") then return true end
        end
    end
    return false
end
local function saJev(T, tag, miss)
    if type(A.JevSaChoose) ~= "function" then return false end
    local S = A._sa
    S.callSeq = (S.callSeq or 0) + 1
    local my = S.callSeq
    S.busy = { t = now(), rt = rnow(), T = T, id = my }
    local sent = A.JevSaChoose(T, tag, function(ok, id, err)
        if not (S.busy and S.busy.id == my) then
            slog("AIC SA LATE " .. dLabel(T.d) .. " - Jev answered after its turn was given up: ignored")
            return
        end
        S.busy = nil
        local opt
        if ok and A.JevEmergenceMode() ~= 0 then for _, o in ipairs(T.opts) do if o.id == id then opt = o end end end
        if not opt then
            slog("AIC SA JEV PASS " .. dLabel(T.d) .. " - " .. tostring(err or "switched off meanwhile"))
            return miss()
        end
        slog("AIC SA JEV " .. dLabel(T.d) .. " " .. tostring(id) .. " (" .. tag .. ")")
        local okD, derr = pcall(A.SaDecide, T, { opt = opt, reason = A.SaJevReason(T), via = "jev" })
        if not okD then slog("AIC SA NO DECISION " .. dLabel(T.d) .. " - his answer could not be carried out: " .. tostring(derr)) end
    end)
    if not sent and S.busy and S.busy.id == my then S.busy = nil end
    return sent == true
end
function A.SaJevFirst(T)
    if T.jevTried or not A.JevEmergenceMode or A.JevEmergenceMode() ~= 2 then return false end
    T.jevTried = true
    return saJev(T, "primary", function() A.SaCall(T, false) end)
end
function A.SaJevRecover(T, why, raw)
    if type(T) ~= "table" or type(T.opts) ~= "table" or T.jevTried or not A.JevEmergenceMode or A.JevEmergenceMode() ~= 1 then return false end
    T.jevTried = true
    return saJev(T, "recovery", function() A.SaApplyStandingFallback(T, why, raw) end)
end

-- 1218 (live 1217, Jev off): the governor said "another's turn" and the officer lost his decision for good. Held is not refused:
-- his turn goes back in the queue and is asked again in 5 s, with fresh facts, until it is stale. False = nothing to wait for.
function A.SaWaitTurn(T, why)
    local S, cfg, e, t = A._sa, A.SA_CFG, T.e, now()
    if type(e) ~= "table" or not e.tok or not e.key then return false end
    if A.LlmRate and (tonumber(A.LlmRate("fire")) or 0) <= 0 then return false end
    if t - (e.t or 0) + 5 > (cfg.stale or 90) then return false end
    local ro = e.reopen and S.reopen and S.reopen[e.tok]
    if ro then ro[(tostring(e.reopen):gsub("^reopen ", ""))] = nil; e.reopen = nil end   -- his reopened turn was not used
    e.jevPassed = T.jevTried and true or e.jevPassed
    e.nb = t + 5
    local out = A.SaQueuePush(S.q, e, cfg)
    if not e.waitLog then e.waitLog = true; slog("AIC SA WAITS " .. dLabel(T.d) .. " - " .. tostring(why) .. "; asked again until the moment has passed") end
    if out then slog("AIC SA DROPPED " .. dLabel(out.d) .. " - the queue is full") end
    return true
end
function A.SaCall(T, reask)
    local S, cfg = A._sa, A.SA_CFG
    local t = now()
    if reask and not A.SaBudgetOk(S.ring, t, cfg) then A.SaNoDecision(T, "no answer, and no call left for a re-ask"); return end
    if not reask and not A.SaBudgetOk(S.ring, t, cfg) then A.SaNoDecision(T, "no call left in the budget"); return end
    local ticket=A.LlmAllow and A.LlmAllow("fire",{what=T.d.tok,max_tokens=cfg.tokens or 700,ticket=reask and T.budgetTicket or nil}) or {}
    if ticket.held then
        if A.HealthNote then A.HealthNote("military","selfdefence","budget held") end
        if not reask and A.SaJevRecover(T, "held: " .. tostring(ticket.held), "") then return end
        if not reask and A.SaWaitTurn(T, ticket.held) then return end
        A.SaNoDecision(T,"held: "..tostring(ticket.held));return
    end
    T.budgetTicket=ticket
    S.ring[#S.ring + 1] = t
    S.call[T.d.tok] = t
    S.dirty = true
    -- the call's own number: an answer that comes back after its turn was given up is fenced off (law review #4)
    S.callSeq = (S.callSeq or 0) + 1
    local my = S.callSeq
    S.busy = { t = t, rt = rnow(), T = T, id = my }
    S.stats.calls = (S.stats.calls or 0) + 1
    local idl = {}
    for _, o in ipairs(T.opts) do idl[#idl + 1] = o.id end
    local be = (A.ActiveBackend and A.ActiveBackend()) or {}
    local model = (be.model and be.model ~= "") and be.model or "server default"
    local prompt = T.prompt .. (reask and ('\nYour answer must be JSON with "coa" one of: ' .. table.concat(idl, ", ") .. ".") or "")
    slog("AIC SA CALL " .. dLabel(T.d) .. " " .. tostring(T.f.sec) .. " trig=" .. tostring(T.e.trig) .. " opts=" .. table.concat(idl, ",")
        .. " model=" .. model .. " prompt=" .. #prompt .. (reask and " (re-ask)" or ""))
    if not A.SendDirect then S.busy = nil;if A.LlmRelease then A.LlmRelease(ticket) end; A.SaApplyStandingFallback(T, "no line to the model"); return end
    local okS = pcall(A.SendDirect, { { role = "system", content = prompt } }, { front = true, max_tokens = cfg.tokens or 700, response_format = { type = "json_object" }, cat = "fire",ticket=ticket },
        function(ok, raw, _, err)
            if not (S.busy and S.busy.id == my) then
                slog("AIC SA LATE " .. dLabel(T.d) .. " - an answer came back after its turn was given up: ignored")
                return
            end
            S.busy = nil
            -- #906 S1 refused (the front slot was taken, or the service is out of credit / asks us to wait): no call went out, so
            -- none of his budget is spent - NO DECISION, and the vanilla AI keeps fighting
            if A.LlmHeld and A.LlmHeld(err) then
                for i = #S.ring, 1, -1 do if S.ring[i] == t then table.remove(S.ring, i); break end end
                A.SaNoDecision(T, tostring(err))
                return
            end
            local ans = ok and A.SaAnswer(raw, T.opts) or nil
            if not ans then
                -- one re-ask, and only for an answer that came back unreadable; a failed call falls back to standing intent (#175 E0)
                if not reask and ok then return A.SaCall(T, true) end
                A.SaApplyStandingFallback(T, ok and "no valid answer" or tostring(err), raw)
                return
            end
            local okD, derr = pcall(A.SaDecide, T, ans)
            if not okD then slog("AIC SA NO DECISION " .. dLabel(T.d) .. " - his answer could not be carried out: " .. tostring(derr)) end
        end)
    if not okS then S.busy = nil; A.SaApplyStandingFallback(T, "the call could not be made") end
end

-- the decision: recorded, then carried out by MD (orders) or sent up the chain (requests) - every word comes back as a report
function A.SaDecide(T, ans)
    local S, cfg = A._sa, A.SA_CFG
    local t = now()
    if not cfg.on then A.SaNoDecision(T, "initiative was switched off meanwhile"); return end
    if t - (T.f.at or t) > (cfg.stale or 90) then A.SaNoDecision(T, "the facts are " .. math.floor(t - T.f.at) .. " s old"); return end
    local o, d = ans.opt, T.d
    -- #277: one decision per turn, and only while he still commands (a late answer after his ship, or he, was lost orders nothing)
    if T.decided then slog("AIC SA LATE " .. dLabel(d) .. " - this turn is already decided: ignored"); return end
    if d.seed and S.lost[tostring(d.seed)] then A.SaNoDecision(T, "the officer was lost meanwhile"); return end
    if A.SaFalseFire(T, ans.reason) then
        slog("AIC SA REASON CORRECTED " .. dLabel(d) .. " - not under fire: " .. tostring(ans.reason))
        ans.reason = A.SaJevReason(T)
    end
    if ans.sitrep and A.SaFalseFire(T, ans.sitrep) then ans.sitrep = nil end
    T.decided = true
    if S.open and T.f.turn then S.open[T.f.turn] = nil end
    T.ans, T.opt = ans, o
    S.stats.valid = (S.stats.valid or 0) + 1
    S.stats.coa[o.id] = (S.stats.coa[o.id] or 0) + 1
    if o.id == "H1" and T.underFire then S.stats.h1fire = (S.stats.h1fire or 0) + 1 end
    local mode = (o.order and (o.rec and "recommend" or "act")) or ((o.id == "S1" or o.id == "P1") and "request") or ((o.id == "A1") and "approve") or "stand"
    slog("AIC SA COA " .. dLabel(d) .. " " .. o.id .. " " .. mode .. ": " .. ans.reason)
    A.SaDecided(S, d.tok, T.f.key, t, T.e.reopen ~= nil, cfg, not T.underFire)
    S.lastId[tostring(d.id)] = t
    -- HIS LATER DECISION belays his own earlier recommendation still waiting in this contact (engine review #3): MD drops it
    -- (Sa_orders, for a course with orders; "supersede" here for one without), and his SITREP says it is withdrawn. A1 is a
    -- superior's word on someone else's recommendation, not a course of his own.
    if o.id ~= "A1" then
        local mine = {}
        for turn, p in pairs(S.pend) do
            if turn ~= T.f.turn and p.byt and p.byt ~= "" and p.byt == tostring(d.tok or "") and p.key == T.f.key then mine[#mine + 1] = p end
        end
        if #mine > 0 then
            table.sort(mine, function(a, b) return (a.t or 0) < (b.t or 0) end)
            local w = {}
            for _, p in ipairs(mine) do w[#w + 1] = tostring(p.words); S.pend[p.turn] = nil end
            S.notes[d.tok] = "my earlier recommendation (" .. table.concat(w, "; ") .. ") is withdrawn"
            slog("AIC SA SUPERSEDED " .. dLabel(d) .. " " .. #mine .. " earlier recommendation(s) - his course is now " .. o.id)
        end
        if not o.order then
            ui("sa_pend", { act = "supersede", turn = tostring(T.f.turn or ""), byt = tostring(d.tok or ""), key = tostring(T.f.key or ""), who = d.by })
        end
    end
    -- a superior who answers a recommendation with any other course has refused it (STAND ON included: "denied - stand on")
    if d.request and d.request.pending and o.id ~= "A1" then
        ui("sa_pend", { act = "belay", turn = tostring(d.request.turn or ""), who = d.by })
    end
    card(d.tok, "[decided] " .. A.SaDtg(t) .. " " .. T.f.sec .. ": " .. o.words .. " - " .. ans.reason, "game_observed", 8)
    if (S.stats.valid + S.stats.nodec) % 10 == 0 then
        local cs = {}
        for k, v in pairs(S.stats.coa) do cs[#cs + 1] = k .. ":" .. v end
        table.sort(cs)
        slog("AIC SA STATS calls=" .. S.stats.calls .. " valid=" .. S.stats.valid .. " nodec=" .. S.stats.nodec .. " h1_under_fire=" .. S.stats.h1fire .. " coa=" .. table.concat(cs, ","))
    end
    local fp, tp = A.SaAuthWords(o.auth or "own", d.sup)
    T.authFp, T.authTp = fp, tp
    if o.order then
        local unodir = 0
        if o.rec then unodir = ((tonumber(cfg.unodir) or 120) > 0) and (tonumber(cfg.unodir) or 120) or -1 end
        T.unodir = unodir
        local pl = { initiative = 1, key = T.f.key, turn = T.f.turn, coa = o.id, kind = o.kind or A.SA_KINDS[o.id], by = d.by, byt = tostring(d.tok or ""),
                     words = o.words, n = #o.ids, sta = o.sta or "", gsec = o.gsec or "", unodir = unodir, auth = o.rec and "UNODIR" or tp,
                     frago = d.sup.player and 0 or 1, sup = d.sup.player and "player" or tostring(d.sup.tok),
                     roe = (T.intent and T.intent.roe) or "engage", trig = tostring((T.e and T.e.trig) or "contact") }
        for i, id in ipairs(o.ids) do pl["i" .. i] = id end
        S.turns[T.f.turn] = T
        ui("sa_orders", pl)
        if o.rec then
            -- RECOMMEND: a FLASH to his superior (the player or an NPC officer, whose own turn is queued)
            local F = A.SaFields(T, "recommended to " .. supLabel(d.sup) .. ": " .. o.words, "approval: " .. o.words)
            -- /belay and /approve: the bare word in a conversation is said to that person, never taken from it (law review #3)
            local body = A.SaSitrep(F) .. "\n" .. ((unodir > 0) and ("Carried out in " .. unodir .. " s unless you countermand: give those ships an order yourself, or type /belay.")
                or "Type /approve to carry it out, /belay to refuse.")
            local pd = { turn = T.f.turn, coa = o.id, by = d.by, words = o.words, t = t, key = T.f.key, byt = tostring(d.tok or ""), sec = T.f.sec, cmdid = tostring(d.id or "") }
            if d.sup.player then
                pd.sup = "player"
                S.pend[T.f.turn] = pd
                A.SaRoute({ from = d, sup = d.sup, title = "RECOMMEND - " .. T.f.sec, body = body, flash = true, kind = "recommend", key = T.f.key })
            else
                pd.sup = tostring(d.sup.tok)
                S.pend[T.f.turn] = pd
                A.SaRoute({ from = d, sup = d.sup, title = "RECOMMEND - " .. T.f.sec, body = body, flash = true, kind = "recommend", key = T.f.key })
                A.SaEnqueueSuperior(d.sup, T, "recommend", true)
            end
        end
        return
    end
    if o.id == "A1" then
        -- his SITREP is written when MD answers what it found (SaOnReceipt approve=1: carried out, or already gone - law review #8)
        S.turns[T.f.turn] = T
        ui("sa_pend", { act = "approve", turn = tostring(o.approve or ""), who = d.by, aturn = tostring(T.f.turn or "") })
        return
    end
    if o.id == "S1" then
        local F = A.SaFields(T, "call for support - my ships keep to standing orders (" .. fp .. ")", "support")
        A.SaNoteInto(F, d.tok)
        local body = A.SaSitrep(F)
        A.SaRoute({ from = d, sup = d.sup, title = "REQUEST - support - " .. T.f.sec, body = body, flash = true, kind = "request", key = T.f.key })
        if not d.sup.player then A.SaEnqueueSuperior(d.sup, T, "support", false) end
        return
    end
    if o.id == "P1" then
        slog("AIC SA P1 REASON " .. dLabel(d) .. ": " .. tostring(ans.reason))
        local F = A.SaFields(T, "refer to the Commander - my ships keep to standing orders; reason: " .. tostring(ans.reason), "orders")
        A.SaNoteInto(F, d.tok)
        local body = A.SaSitrep(F)
        A.SaRoute({ from = d, sup = { player = true }, title = "REQUEST ORDERS - " .. T.f.sec, body = body, flash = true, kind = "orders", key = T.f.key })
        if not d.sup.player then A.SaRoute({ from = d, sup = d.sup, title = "SITREP - " .. T.f.sec, body = body, kind = "sitrep", key = T.f.key, fields = F.sa }) end
        return
    end
    -- H1 STAND ON: a routine SITREP
    slog("AIC SA H1 REASON " .. dLabel(d) .. ": " .. tostring(ans.reason))
    local F = A.SaFields(T, "stand on - my ships keep to standing orders (" .. fp .. "); reason: " .. tostring(ans.reason), "none")
    A.SaNoteInto(F, d.tok)
    A.SaRoute({ from = d, sup = d.sup, title = "SITREP - " .. T.f.sec .. " - " .. rabbr(d.rank, d.tok) .. " " .. tostring(d.name), body = A.SaSitrep(F), kind = "sitrep", key = T.f.key, fields = F.sa })
end
-- a note he owes his superior (a recommendation of his belayed, lapsed or withdrawn) rides in his next SITREP's REQUEST line
function A.SaNoteInto(F, tok)
    local S = A._sa
    local n = tok and S.notes[tok]
    if not n then return false end
    F.request = ((F.request and F.request ~= "" and F.request ~= "none") and (F.request .. " - ") or "none - ") .. n
    if F.sa then F.sa.request = F.request end
    S.notes[tok] = nil
    return true
end
-- #277 pure: the first place name worth printing (a blank, "?", "-" or "null" is no place) | nil
function A.SaPlace(...)
    for i = 1, select("#", ...) do
        local x = select(i, ...)
        x = (x ~= nil) and trim(x) or ""
        if x ~= "" and x ~= "?" and x ~= "-" and x:lower() ~= "null" then return x end
    end
    return nil
end
A.SA_NOWHERE = "location unknown"
-- the SITREP fields of a turn (ACTION given by the caller, from the receipt rows when there were orders)
function A.SaFields(T, action, request)
    local d, f = T.d, T.f
    local F = { dtg = A.SaDtg(now()), who = rabbr(d.rank, d.tok) .. " " .. tostring(d.name), ship = d.ship, loc = A.SaPlace(f.sec) or A.SA_NOWHERE, enemy = f.asBefore or A.SaEnemyLine(f),
                own = f.asBefore or A.SaOwnLine(d.cmd, T.band), action = action, losses = (#(f.lost or {}) > 0) and joinNames(f.lost, 6) or "none",
                request = request or "none", next = A.SA_NEXT[T.opt and T.opt.id or "H1"] or "report", remarks = T.ans and T.ans.sitrep or nil }
    local eng, wd = 0, 0
    for _, r in ipairs(d.cmd or {}) do if r.sd == "fight" or r.sd == "defend" then eng = eng + 1 elseif r.sd ~= "-" and r.sd ~= "" then wd = wd + 1 end end
    F.sa = { loc = F.loc, enemy = F.enemy, eng = eng, wd = wd, lost = f.lost or {}, short = (T.opt and T.opt.words) or "stand on",
             auth = T.authTp, request = F.request }
    return F
end

-- the receipt: what MD did, ship by ship -> his SITREP (or a note that the recommendation waits / was belayed / lapsed)
function A.SaOnReceipt(p)
    local S = A._sa
    local r = fields(p)
    local turn = r.turn or ""
    local T = S.turns[turn]
    if r.pending == "1" then
        slog("AIC SA HELD " .. turn .. " " .. tostring(r.coa) .. " by " .. tostring(r.by) .. " - waits for approval")
        return
    end
    -- A1: the approving officer's SITREP, from what MD found (law review #8): carried out, or already gone before his word came
    if r.approve == "1" then
        S.turns[turn] = nil
        if not T then slog("AIC SA APPROVED " .. turn .. " - no turn on record (a reload): no SITREP"); return end
        local d = T.d
        local found = (tonumber(r.found) or 0) > 0
        local from = tostring(d.request and d.request.from or "my officer")
        local words = tostring(d.request and d.request.words or "")
        local action = found and ("approved the recommendation of " .. from .. " (" .. words .. ")")
            or ("approval of the recommendation of " .. from .. " (" .. words .. ") came too late - already carried out or lapsed")
        slog("AIC SA APPROVED " .. turn .. " " .. dLabel(d) .. " found=" .. tostring(r.found or 0))
        local F = A.SaFields(T, action, "none")
        A.SaNoteInto(F, d.tok)
        A.SaRoute({ from = d, sup = d.sup, title = "SITREP - " .. T.f.sec .. " - " .. rabbr(d.rank, d.tok) .. " " .. tostring(d.name), body = A.SaSitrep(F), kind = "sitrep", key = T.f.key, fields = F.sa })
        return
    end
    -- #277: one receipt settles a turn; a second copy of it reports and counts nothing
    S.settled = S.settled or {}
    if not T and not S.pend[turn] and S.settled[turn] then
        slog("AIC SA DUPLICATE " .. turn .. " " .. tostring(r.coa) .. " - this turn is settled: ignored")
        return
    end
    for k, at in pairs(S.settled) do if now() - at > 900 or now() < at then S.settled[k] = nil end end
    S.settled[turn] = now()
    if r.belayed == "1" or (r.lapsed == "1" and (r.rows or "") == "") then
        if A.VerbDropPending then pcall(A.VerbDropPending, turn, (r.belayed == "1") and "belayed" or "lapsed") end   -- #175 P2
        local pd = S.pend[turn]
        S.pend[turn] = nil
        S.turns[turn] = nil
        local what = (r.belayed == "1") and ("belayed by " .. tostring(r.who or "the Commander")) or "lapsed - the contact was over"
        slog("AIC SA " .. ((r.belayed == "1") and "BELAYED" or "LAPSED") .. " " .. turn .. " " .. tostring(r.coa) .. " by " .. tostring(r.by) .. " - " .. what)
        local tok = (r.byt and r.byt ~= "") and r.byt or (T and T.d.tok)
        local words = tostring((pd and pd.words) or (T and T.opt and T.opt.words) or r.coa)
        if r.own == "1" then
            -- superseded by his own later course: that course's SITREP already says it is withdrawn
            if tok then card(tok, "[recommendation] my recommendation to " .. words .. " was withdrawn by my later decision", "game_observed", 6) end
            return
        end
        if tok then
            S.notes[tok] = "my recommendation to " .. words .. " was " .. what
            card(tok, "[recommendation] " .. S.notes[tok], "game_observed", 6)
        end
        -- a recommendation the Commander was told "carried out in N s" never just vanishes (law review: silent lapse)
        local toCommander = (pd and pd.sup == "player") or r.sup == "player"
        if r.lapsed == "1" and toCommander then
            local sec = A.SaPlace(r.sec, pd and pd.sec, T and T.f.sec) or "the contact"
            local cmdid = (r.byid and r.byid ~= "" and r.byid) or (pd and pd.cmdid) or (T and tostring(T.d.id or "")) or ""
            local lseed = (T and T.d and tostring(T.d.seed or "")) or ""
            if lseed == "" and tok then
                local rawS = tostring(tok):match("^npc(m?%d+)$")
                if rawS then lseed = rawS:gsub("^m", "-") end
            end
            ui("comms_incoming", { title = "RECOMMENDATION LAPSED - " .. sec, sender = tostring(r.by or "your officer"), priority = "normal", cmdid = cmdid, seed = lseed,
                                   body = tostring(r.by or "Your officer") .. ": my recommendation to " .. words .. " lapsed - the contact was over before your word. Nothing was carried out." })
            slog("AIC SA LAPSED to the Commander - " .. sec .. " " .. words)
        end
        return
    end
    local pd = S.pend[turn]
    S.pend[turn] = nil
    local rows = A.SaRows(r.rows)
    if not T then
        -- after a reload (MD carried out a recommendation it held): who he is comes from the receipt
        local tok = A.SaPlace(r.byt, pd and pd.byt)
        local o = tok and rosterBy(tok)
        local rk = o and rankOf(o, A._rankRegistry) or "commander"
        local d = { tok = tok, seed = o and o.seed, id = A.SaPlace(r.byid, pd and pd.cmdid, o and o.id), name = (o and o.name) or tostring(r.by), rank = rk, sec = A.SaPlace(A.SaSecOf(tok), o and o.sector), ship = o and o.ship }
        d.sup = A.SaSuperior(d, A._corps, A._rankRegistry, A._corpsOfficersAll, nil)
        T = { d = d, f = { sec = r.sec or "", key = r.key or "", lost = {}, foe = {},
              asBefore = "as in my recommendation" },   -- 1224, live: "ENEMY: none in contact" on an attack approved after a load
              opt = { id = r.coa, words = A.SaPlace(r.words, pd and pd.words) or tostring(r.coa) }, band = nil }
    end
    local d = T.d
    -- #277 the place, once, for the title, LOC and the forwarded fields: the fight's own sector; failing that, where the officer
    -- was last seen, marked as such (he may lead it from another sector); never a blank line
    if not A.SaPlace(T.f.sec) then
        local seen = A.SaPlace(A.SaSecOf(d.tok, 1e9), d.sec)
        T.f.sec = A.SaPlace(r.sec, pd and pd.sec) or (seen and (seen .. " (last known position of " .. tostring(d.name) .. ")")) or A.SA_NOWHERE
    end
    local toPlayer = d.sup == nil or d.sup.player
    local auth = r.auth or ""
    local fp = (auth == "UNODIR" and "not countermanded - carried out unless otherwise directed") or (auth == "under fire" and T.opt and T.opt.rec and "carried out at once, under fire")
        or (auth:find("^approved by ") and auth) or T.authFp or "within my authority"
    local F = A.SaFields(T, A.SaAction(T.opt.words, rows, fp, toPlayer), "none")
    F.sa.auth = (auth ~= "" and auth) or T.authTp
    A.SaNoteInto(F, d.tok)
    foldHeld(d, F)
    local title = "SITREP - " .. tostring(T.f.sec) .. " - " .. rabbr(d.rank, d.tok) .. " " .. tostring(d.name)
    A.SaRoute({ from = d, sup = d.sup, title = title, body = A.SaSitrep(F), kind = "sitrep", key = r.key or T.f.key, fields = F.sa })
    -- his own words on the fight go into the after-action review the doctrine module already runs
    if A.AarNote and d.seed then pcall(A.AarNote, { seed = d.seed, who = rtitle(d.rank, d.tok) .. " " .. tostring(d.name), kind = "coa", coa = tostring(T.opt.words) .. " (" .. tostring(F.sa.auth or "") .. ")" }) end
    -- GEMINI SPEC-EMERGENCE-1 E0 (#175): record each real executed ship order in the action ledger
    local actT = now()
    local actKind = tostring(r.kind or A.SA_KINDS[r.coa] or r.coa or "")
    local actBy = tostring(r.by or (d and (d.by or d.name)) or "")
    local actWhy = tostring((T and T.e and T.e.trig) or "contact")
    S.ledger = S.ledger or {}
    S.actTimes = S.actTimes or {}
    -- #277: a new order is TAKEN, on a ship he was given to order; KEPT was already running and is no new act
    local asked, taken, kept, why = {}, 0, 0, nil
    for _, id in ipairs(T.opt and T.opt.ids or {}) do asked[tostring(id)] = true end
    local bound = next(asked) ~= nil
    for _, row in ipairs(rows) do
        local his = not bound or asked[tostring(row.id)] == true
        if his and row.res == "KEPT" then kept = kept + 1 elseif row.res ~= "TAKEN" and not why then why = (row.det ~= "" and row.det) or row.res end
        if his and row.res == "TAKEN" then
            taken = taken + 1
            S.ledger[#S.ledger + 1] = {
                t = actT, act = actKind, coa = tostring(r.coa or ""), agent = actBy,
                ship = tostring(row.id or ""), why = actWhy, receipt = tostring(row.res),
            }
            if #S.ledger > 100 then table.remove(S.ledger, 1) end
            S.actTimes[#S.actTimes + 1] = actT
            if #S.actTimes > 200 then table.remove(S.actTimes, 1) end
        end
    end
    -- #175 review P2 (build 972): a pending verb (timed or approved recommendation) becomes an act only now, on MD's receipt
    -- #277: only a ship that took a new order makes it one; all refused, or all already doing so, is no act
    if turn ~= "" then
        if taken > 0 then
            if A.VerbConfirmPending then pcall(A.VerbConfirmPending, turn, tostring(r.coa or "") .. ": " .. taken .. " of " .. #rows .. " ordered") end
        elseif A.VerbDropPending then
            pcall(A.VerbDropPending, turn, (kept > 0) and "already under way" or ("not carried out: " .. tostring(why or r.why or "no ship took it")))
        end
    end
    S.turns[turn] = nil
end
-- pure: "A, B and 3 more" (MD's Sd_join) -> { "A", "B", "and 3 more" }; "none" / "" -> {}
function A.SaSplitNames(s)
    local out = {}
    s = tostring(s or "")
    if s == "" or s == "none" then return out end
    for x in (s .. ","):gmatch("([^,]*),") do
        x = trim(x)
        local a, more = x:match("^(.-) and (%d+ more)$")
        if a then
            if trim(a) ~= "" then out[#out + 1] = trim(a) end
            out[#out + 1] = "and " .. more
        elseif x ~= "" then
            out[#out + 1] = x
        end
    end
    return out
end

-- the contact closed: each officer who decided in it writes his after-action report (code-built); it goes up an NPC chain and onto
-- his record; the player's closing return is CONTACT ENDED with its Command clause
function A.SaOnClose(p)
    local f = fields(p)
    local c = { key = f.key or "", sec = f.sec or "", dur = f.dur, foe = f.foe or "the enemy", alive = f.alive, more = f.more, eng = f.eng or "",
                wd = f.wd or "", lost = f.lost or "", left = f.left }
    local by = {}
    for _, x in ipairs(recs(f.dec)) do   -- by~coa~words~auth~t~n~byt
        local k = (x[7] and x[7] ~= "") and x[7] or x[1]
        by[k] = by[k] or { name = x[1], tok = (x[7] ~= "" and x[7]) or nil, list = {} }
        by[k].list[#by[k].list + 1] = { coa = x[2], words = x[3] or "", auth = x[4] or "", t = num(x[5], 0), n = num(x[6], 0) }
    end
    for _, b in pairs(by) do
        local o = b.tok and rosterBy(b.tok)
        local rk = o and rankOf(o, A._rankRegistry) or "commander"
        local d = { tok = b.tok, seed = o and o.seed, id = o and o.id, name = (o and o.name) or b.name, rank = rk, sec = o and o.sector, ship = o and o.ship }
        local aar = A.SaAar(c, d, b.list, A.SaDtg(now()))
        card(d.tok, "[aar] " .. aar:gsub("\n", " / "):sub(1, 300), "game_observed", 8)
        local sup = A.SaSuperior(d, A._corps, A._rankRegistry, A._corpsOfficersAll, nil)
        -- the AAR's own totals go up with it (law review #2: it went up as "0 engaged, losses 0")
        local eng, wd = A.SaSplitNames(c.eng), A.SaSplitNames(c.wd)
        local nE, nW = 0, 0
        for _, x in ipairs(eng) do nE = nE + (tonumber(x:match("^and (%d+) more$")) or 1) end
        for _, x in ipairs(wd) do nW = nW + (tonumber(x:match("^and (%d+) more$")) or 1) end
        A.SaRoute({ from = d, sup = sup, title = "AAR - " .. c.sec .. " - " .. rabbr(rk, d.tok) .. " " .. tostring(d.name), body = aar, kind = "aar", key = c.key,
                    fields = { loc = c.sec, enemy = c.foe, eng = nE, wd = nW, lost = A.SaSplitNames(c.lost), short = "after-action report", request = "none" } })
        for _, x in ipairs(b.list) do
            if A.AarNote and d.seed then pcall(A.AarNote, { seed = d.seed, who = rtitle(rk, d.tok) .. " " .. tostring(d.name), kind = "coa", coa = x.words .. " (" .. x.auth .. ")" }) end
        end
    end
    A._sa.lossT[c.key] = nil
end

-- ---------------------------------------------------------------- LIVE: overlaps, the chat words, settings
-- his turn is queued, in flight, or decided in the last 120 s (the plan review waits: his decision under fire stands)
function A.SaHolds(id)
    id = tostring(id or "")
    if id == "" then return false end
    local S = A._sa
    for _, e in ipairs(S.q) do if e.d and tostring(e.d.id) == id then return true end end
    if S.wait and S.wait.e and tostring(S.wait.e.d.id) == id then return true end
    if S.busy and S.busy.T and tostring(S.busy.T.d.id) == id then return true end
    local t = S.lastId[id]
    return t ~= nil and now() - t < 120
end
-- "/belay" / "/approve" typed into the chat box: every recommendation addressed to the player -> the line to show, or nil (the
-- line goes on to the person he is talking to). The law review #3: a word said to an NPC is never swallowed - the bare word is
-- taken only when nobody is on the other side of the chat AND something waits; the slash form always reaches his officers.
function A.SaCommand(text)
    local low = trim(text):lower()
    local slash = low:sub(1, 1) == "/"
    if slash then low = trim(low:sub(2)) end
    local act
    if low == "belay" or low == "belay that" then act = "belay" elseif low == "approve" or low == "approved" then act = "approve" else return nil end
    if not slash then
        local okC, cp = pcall(function() return A.Counterparty and A.Counterparty() end)
        if okC and type(cp) == "table" and cp.name ~= nil then return nil end
    end
    local S = A._sa
    local items = {}
    for turn, p in pairs(S.pend) do if p.sup == "player" then items[#items + 1] = p end end
    table.sort(items, function(a, b) return (a.t or 0) < (b.t or 0) end)
    if #items == 0 then return slash and "Nothing waiting for your word." or nil end
    ui("sa_pend", { act = act, turn = "*player", who = "the Commander" })
    local L = {}
    for _, p in ipairs(items) do L[#L + 1] = tostring(p.by) .. " - " .. tostring(p.words); S.pend[p.turn] = nil end
    slog("AIC SA " .. ((act == "belay") and "BELAY" or "APPROVE") .. " typed by the Commander: " .. #items .. " recommendation(s)")
    return ((act == "belay") and "Belayed: " or "Approved: ") .. table.concat(L, "; ") .. "."
end
-- the officers who may decide, to MD (their ships' ids)
function A.SaPushQuals()
    local reg = A._rankRegistry
    -- the granted ranks load lazily: until they are read, only rank by command is known - push now, and again once they are
    -- (law review #5: wrong officers qualified for up to 10 min after each load)
    if reg == nil and A.RankRegistryEnsure and not A._sa.regWait then
        A._sa.regWait = true
        pcall(A.RankRegistryEnsure, function() A._sa.regWait = nil; pcall(A.SaPushQuals) end)
        reg = A._rankRegistry
    end
    local p, n = {}, 0
    if A.SA_CFG.on then
        for _, o in ipairs(A._corpsOfficersAll or {}) do
            if n < 60 and o.id and o.id ~= "" and A.SaQualifies({ token = o.token, subs = o.subs, force = o.force, sector = "here", op = true, npc = true }, reg) then
                n = n + 1
                p["i" .. n] = o.id
            end
        end
    end
    p.n = n
    -- REPORTS R4 / R4b: every officer's label - rank, name and unit - and how senior (the rank's order), for the reflex's reports
    -- (md Sd_say). R4b live: a fighter's CONTACT still came from the ship, because only officers of Commander rank had one; his
    -- element leader is who it comes from.
    local m = 0
    for _, o in ipairs(A._corpsOfficersAll or {}) do
        if m < 80 and o.id and o.id ~= "" and not (A.CorpsOutsideNavy and A.CorpsOutsideNavy(o)) then
            m = m + 1
            local rk = rankOf(o, reg)
            local unit = A.ReportUnitOf and A.ReportUnitOf(o.token) or nil
            p["li" .. m] = o.id
            p["ll" .. m] = rtitle(rk, o.token) .. " " .. tostring(o.name or "") .. ((unit and unit ~= "") and (" - " .. unit) or "")
            p["lk" .. m] = rn(rk)
            p["ls" .. m] = tostring(o.seed or "")   -- 1223: who HAIL calls from that report in the INBOX
        end
    end
    p.ln = m
    ui("sa_quals", p)
    slog("AIC SA QUALS pushed " .. n .. " officer(s) of Commander rank or above")
    return n
end
local SNAP_COOL, SNAP_UNO = { 300, 420, 600 }, { 0, 60, 120, 300 }
local function snap(v, set)
    v = tonumber(v) or set[1]
    local best = set[1]
    for _, x in ipairs(set) do if math.abs(x - v) < math.abs(best - v) then best = x end end
    return best
end
-- the settings rows (MILITARY > INITIATIVE) write here: clamped, live, persisted by MD (Toggles.$sa*)
function A.SaSet(key, v)
    local c = A.SA_CFG
    local function on(x) return x == true or x == 1 or x == "1" or x == "true" end
    if key == "on" then
        c.on = on(v)
        ui("toggles_persist", { sa = c.on and 1 or 0 })
        if not c.on then A._sa.q = {} end
        pcall(A.SaPushQuals)
    elseif key == "cool" then
        c.cool = snap(v, SNAP_COOL)
        ui("toggles_persist", { sacool = c.cool })
    elseif key == "budget" then
        c.budget = math.max(2, math.min(12, math.floor(tonumber(v) or 6)))
        ui("toggles_persist", { sabudget = c.budget })
    elseif key == "unodir" then
        c.unodir = snap(v, SNAP_UNO)
        ui("toggles_persist", { saunodir = c.unodir })
    elseif key == "ally" then
        c.ally = on(v)
        ui("toggles_persist", { saally = c.ally and 1 or 0 })
    else
        return false
    end
    log("SETTING initiative " .. key .. " = " .. tostring(c[key == "on" and "on" or key]))
    return true
end
function A.SaOnToggles(p)
    local f, c = fields(p), A.SA_CFG
    if f.sa then c.on = (f.sa == "1") end
    if f.sacool then c.cool = snap(f.sacool, SNAP_COOL) end
    if f.sabudget then c.budget = math.max(2, math.min(12, math.floor(tonumber(f.sabudget) or 6))) end
    if f.saunodir then c.unodir = snap(f.saunodir, SNAP_UNO) end
    if f.saally then c.ally = (f.saally == "1") end
end
-- ---------------------------------------------------------------- WHAT OUTLIVES A RELOAD (engine review #7)
-- Cooldowns (a reload must not give the same fight a new turn at once), the budget ring, held reports out of comms, the
-- consolidation windows and the routine reports held for a superior lived only in Lua: a reload or /reloadui dropped them with no
-- LOST line. They are kept on one state card (the rank registry's pattern: StoreCard / LoadCard), at most every keepEvery game
-- seconds when something changed, and merged back on the first tick after Lua starts.
local KEEP_TOKEN = "aic_sa_state"
A.SA_KEEP_TOKEN = KEEP_TOKEN
local function clip(s, n) s = tostring(s or ""); return (#s > n) and s:sub(1, n) or s end
local function slimD(d)
    if type(d) ~= "table" then return nil end
    if d.player then return { player = true } end
    return { tok = d.tok, seed = d.seed, id = d.id, name = d.name, rank = d.rank, sec = d.sec, ship = d.ship }
end
local function slimF(f)
    if type(f) ~= "table" then return nil end
    local lost = {}
    for i, x in ipairs(f.lost or {}) do if i <= 8 then lost[#lost + 1] = clip(x, 60) end end
    local o = { loc = clip(f.loc, 80), enemy = clip(f.enemy, 160), eng = tonumber(f.eng) or 0, wd = tonumber(f.wd) or 0, lost = lost,
                short = clip(f.short, 80), auth = clip(f.auth, 80), request = clip(f.request, 160) }
    if f.routine then
        o.routine, o.routineOnly = {}, f.routineOnly == true
        addRoutine(o.routine, f.routine)
    end
    if type(f.secs) == "table" then
        o.secs, o.enemyL = {}, {}
        for i, s in ipairs(f.secs) do if i <= 6 then o.secs[i] = clip(s, 60); o.enemyL[i] = clip(type(f.enemyL) == "table" and f.enemyL[i] or "", 120) end end
    end
    return o
end
-- pure: the state that must outlive a reload, small (one card, well under its 12 KB)
function A.SaKeepBlob(S, subs, cfg)
    cfg = cfg or A.SA_CFG
    local t = now()
    local k = { v = 1, t = t, last = {}, reopen = {}, call = {}, ring = {}, out = {}, win = {}, sub = {}, conflict = {} }
    for tok, l in pairs(S.last or {}) do if t - (tonumber(l.t) or -1e9) < (cfg.cool or 420) then k.last[tok] = { t = l.t, inc = l.inc, calm = l.calm } end end
    -- CODEX: the latest native batch ordinal per officer suppresses an acknowledgement replay after reload.
    local admitted = {}
    for tok, seq in pairs(S.conflict or {}) do if type(tok)=="string" and tonumber(seq) then admitted[#admitted+1]={tok=tok,seq=tonumber(seq)} end end
    table.sort(admitted,function(a,b)return a.seq>b.seq end)
    for i,entry in ipairs(admitted) do if i<=120 then k.conflict[entry.tok]=entry.seq end end -- same bounded officer-census population
    for tok, ro in pairs(S.reopen or {}) do if k.last[tok] then k.reopen[tok] = ro end end
    for tok, c in pairs(S.call or {}) do if t - (tonumber(c) or -1e9) < (cfg.gap or 60) then k.call[tok] = c end end
    for _, x in ipairs(S.ring or {}) do if t - x < (cfg.window or 600) then k.ring[#k.ring + 1] = x end end
    local nOut = #(S.out or {})
    for i = math.max(1, nOut - (cfg.keepOut or 8) + 1), nOut do
        local h = S.out[i]
        k.out[#k.out + 1] = { t = h.t, m = { from = slimD(h.m.from), sup = slimD(h.m.sup), title = clip(h.m.title, 120), body = clip(h.m.body, 900),
                                             kind = h.m.kind, key = h.m.key, fields = slimF(h.m.fields) } }
    end
    for seed, w in pairs(S.win or {}) do k.win[seed] = { t0 = w.t0, done = w.done and true or false, sup = slimD(w.sup), retryAt = w.retryAt } end
    local nSub = 0
    local function keepEntry(seed, e)
        if not e.sa or nSub >= (cfg.keepSub or 12) then return false end
        nSub = nSub + 1
        k.sub[seed] = k.sub[seed] or {}
        table.insert(k.sub[seed], { who = clip(e.who, 60), text = clip(e.text, 600), key = e.key, sa = slimF(e.sa) })
        return true
    end
    for seed, q in pairs(subs or {}) do
        for _, e in ipairs(q) do keepEntry(seed, e) end
    end
    -- A routine fact is still pending while its consolidation waits for remarks.
    for _, pending in ipairs(S.consWait or {}) do
        if pending.active and pending.active() then
            for _, e in ipairs(pending.entries) do
                if e.sa and e.sa.routine and keepEntry(pending.seed, e) and not k.win[pending.seed] then
                    k.win[pending.seed] = { t0 = pending.window.t0, done = false, sup = slimD(pending.window.sup) }
                end
            end
        end
    end
    return k, math.max(0, nOut - #k.out)
end
-- the card is written when something changed (at most every keepEvery s; force = now)
function A.SaKeep(force, nativeKey)
    local S = A._sa
    if S.restored ~= true or not (A.StoreCard and A.NewCard) then return false end
    if not force and (not S.dirty or now() - (S.keepT or -1e9) < (A.SA_CFG.keepEvery or 10)) then return false end
    local k, cut = A.SaKeepBlob(S, A._subReports)
    local c = A.NewCard()
    c.sa = k
    if A.StoreCard(KEEP_TOKEN, c, nativeKey) == false then return false end
    S.dirty, S.keepT = false, now()
    if cut > 0 then slog("AIC SA KEEP " .. cut .. " older held report(s) not kept over a reload (cap " .. (A.SA_CFG.keepOut or 8) .. ")") end
    return true
end
-- pure: merge a kept state into the live one (the later stamp wins; nothing kept twice) -> counts
function A.SaMerge(S, subs, k)
    local n = { last = 0, out = 0, sub = 0, win = 0 }
    if type(k) ~= "table" then return n end
    S.last, S.reopen, S.call, S.ring, S.out, S.win = S.last or {}, S.reopen or {}, S.call or {}, S.ring or {}, S.out or {}, S.win or {}
    S.conflict = S.conflict or {}
    for tok, seq in pairs(k.conflict or {}) do
        if type(tok)=="string" and tonumber(seq) then S.conflict[tok]=math.max(tonumber(S.conflict[tok]) or 0,tonumber(seq)) end
    end
    for tok, l in pairs(k.last or {}) do
        local cur = S.last[tok]
        if not cur or (tonumber(l.t) or 0) > (tonumber(cur.t) or 0) then S.last[tok] = { t = tonumber(l.t) or 0, inc = l.inc or "", calm = l.calm or nil }; n.last = n.last + 1 end
    end
    for tok, ro in pairs(k.reopen or {}) do if not S.reopen[tok] then S.reopen[tok] = ro end end
    for tok, c in pairs(k.call or {}) do if (tonumber(c) or 0) > (tonumber(S.call[tok]) or 0) then S.call[tok] = tonumber(c) end end
    local seenR = {}
    for _, x in ipairs(S.ring) do seenR[x] = true end
    for _, x in ipairs(k.ring or {}) do if not seenR[x] then S.ring[#S.ring + 1] = x; seenR[x] = true end end
    table.sort(S.ring)
    local seenO = {}
    for _, h in ipairs(S.out) do seenO[tostring(h.m.key) .. "|" .. tostring(h.m.title)] = true end
    for _, h in ipairs(k.out or {}) do
        local id = tostring(h.m and h.m.key) .. "|" .. tostring(h.m and h.m.title)
        if h.m and h.m.from and not seenO[id] then seenO[id] = true; S.out[#S.out + 1] = { t = tonumber(h.t) or now(), m = h.m }; n.out = n.out + 1 end
    end
    for seed, w in pairs(k.win or {}) do if not S.win[seed] then S.win[seed] = w; n.win = n.win + 1 end end
    for seed, q in pairs(k.sub or {}) do
        subs[seed] = subs[seed] or {}
        local have = {}
        for _, e in ipairs(subs[seed]) do if e.key then have[e.key] = true end end
        for _, e in ipairs(q) do if e.key and not have[e.key] then table.insert(subs[seed], e); have[e.key] = true; n.sub = n.sub + 1 end end
    end
    return n
end
-- live: the first tick after Lua starts reads the card back (and asks MD to send again what it holds: a /reloadui starts Lua empty)
function A.SaRestore()
    local S = A._sa
    if S.restored == true then return end
    if not A.LoadCard then S.restored = true; return end
    if S.restored == "loading" then
        if rnow() - (S.restoreT or rnow()) > 15 then S.restored = true; slog("AIC SA RESTORE - the state card did not answer in 15 s: starting fresh") end
        return
    end
    S.restored = "loading"
    S.restoreT = rnow()
    ui("sa_sync")
    A.LoadCard(KEEP_TOKEN, function(card)
        local k = type(card) == "table" and card.sa or nil
        A._subReports = A._subReports or {}
        local n = A.SaMerge(S, A._subReports, k)
        S.restored = true
        if type(k) == "table" then
            slog("AIC SA RESTORED cooldowns=" .. n.last .. " held=" .. n.out .. " routine=" .. n.sub .. " windows=" .. n.win .. " (kept at g=" .. tostring(k.t) .. ")")
        end
    end)
end
function A.SaOnArmed(p)
    local f, S = fields(p), A._sa
    if f.sa then A.SA_CFG.on = (f.sa == "1") end
    S.pend = {}
    for _, x in ipairs(recs(f.pend)) do   -- turn~coa~by~sup~words~due~key~byt~sec~ship (#277: where the fight is, and his ship)
        if x[1] and x[1] ~= "" then S.pend[x[1]] = { turn = x[1], coa = x[2], by = x[3], sup = x[4], words = x[5], t = now(), key = x[7], byt = x[8],
                                                     sec = A.SaPlace(x[9]), cmdid = A.SaPlace(x[10]) } end
    end
    if S.restored ~= true then pcall(A.SaRestore) end
    slog("AIC SA FRESH STATE - initiative " .. (A.SA_CFG.on and "on" or "off") .. ", " .. tostring(f.quals or 0) .. " officer(s) armed in MD, "
        .. (function() local n = 0 for _ in pairs(S.pend) do n = n + 1 end return n end)() .. " recommendation(s) still waiting")
    pcall(A.SaPushQuals)
end
function A.SaOnNet(p)
    local f = fields(p)
    local secs = {}
    for s in tostring(f.secs or ""):gmatch("[^%^]+") do secs[s] = true end
    A._sa.net = { t = now(), secs = secs, mode = num(f.mode, 0) }
end
-- an officer lost: reports he still held go to his superior, marked (forwarded: <name> lost); his own held word is lost with him
function A.SaOnLost(p)
    local seed = tostring(p or ""):match("seed=([^|]*)")
    if not seed or seed == "" then return end
    local S = A._sa
    S.lost[seed] = true
    local q = (A._subReports or {})[seed]
    if not q then return end
    local mine, rest = {}, {}
    for _, e in ipairs(q) do if e.sa then mine[#mine + 1] = e else rest[#rest + 1] = e end end
    if #mine == 0 then return end
    A._subReports[seed] = rest
    S.win[seed] = nil
    local o = supOfSeed(seed)
    local who = o and o.name or "their officer"
    local dead = { tok = o and o.token, seed = seed, id = o and o.id, name = who, rank = o and rankOf(o, A._rankRegistry) or "commander", sec = o and o.sector }
    local up = A.SaSuperior(dead, A._corps, A._rankRegistry, A._corpsOfficersAll, nil)
    for _, e in ipairs(mine) do
        A.SaRoute({ from = { tok = nil, seed = nil, id = e.key, name = e.who, rank = "commander", sec = dead.sec }, sup = up, force = true,
                    title = "SITREP - forwarded", body = tostring(e.text) .. " (forwarded: " .. who .. " lost)", kind = "sitrep", key = e.key, fields = e.sa })
    end
    slog("AIC SA FORWARDED " .. #mine .. " report(s) held for " .. who .. " (lost) -> " .. supLabel(up))
end

-- GEMINI SPEC-EMERGENCE-1 E0 (#175): read-only action ledger and executed-acts-per-hour counters
function A.SaActionLedger()
    local S = A._sa or {}
    local out = {}
    for _, entry in ipairs(S.ledger or {}) do
        local c = {}
        for k, v in pairs(entry) do c[k] = v end
        out[#out + 1] = c
    end
    return out
end

function A.SaActsPerHour(curT)
    local S = A._sa or {}
    local t = tonumber(curT) or now()
    local cnt = 0
    for _, at in ipairs(S.actTimes or {}) do
        if t <= 0 or (t >= at and (t - at) <= 3600) then
            cnt = cnt + 1
        end
    end
    return cnt
end

if RegisterEvent then
    RegisterEvent("AIChat.sa_armed", function(_, p) pcall(A.SaOnArmed, p) end)
    RegisterEvent("AIChat.sa_contact", function(_, p) local ok, e = pcall(A.SaOnContact, p); if not ok then log("sa_contact ERROR " .. tostring(e)) end end)
    RegisterEvent("AIChat.sa_facts", function(_, p) local ok, e = pcall(A.SaOnFacts, p); if not ok then log("sa_facts ERROR " .. tostring(e)) end end)
    RegisterEvent("AIChat.sa_receipt", function(_, p) local ok, e = pcall(A.SaOnReceipt, p); if not ok then log("sa_receipt ERROR " .. tostring(e)) end end)
    RegisterEvent("AIChat.sa_close", function(_, p) local ok, e = pcall(A.SaOnClose, p); if not ok then log("sa_close ERROR " .. tostring(e)) end end)
    RegisterEvent("AIChat.sa_net", function(_, p) pcall(A.SaOnNet, p) end)
    RegisterEvent("AIChat.toggles_config", function(_, p) pcall(A.SaOnToggles, p) end)
    RegisterEvent("AIChat.corps_officers", function(_, _) pcall(A.SaPushQuals) end)
    RegisterEvent("AIChat.corps_lost", function(_, p) pcall(A.SaOnLost, p) end)
    RegisterEvent("AIChat.poll", function(_, _) local ok, e = pcall(A.SaTick); if not ok then log("tick ERROR " .. tostring(e)) end end)
end

log("aic_sa.lua loaded (officers under fire: Commander and above decide)")
