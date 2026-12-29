-- aic_battle.lua - EXAM-2 S1a, THE BATTLE EXAM'S REFEREE AND MAP (Ken 2026-11-07 approved the EXAM-2 canvas and its first slice, the
-- LIEUTENANT element exam: "the exam should be randomized ... never the same exam twice ... the variation needs to be what's in
-- the game already ... You deploy one scout, you see their scout. Your scout gets blown up. Now what?"). PURE and SEEDED: no
-- engine read, no store, no model. The exam (aic_exam.lua) drives it; govern nothing here by an LLM.
--
-- X4 GROUNDING (vanilla 9.00 unpacked, recorded on the EXAM-2 spec, "S1a grounding"):
--   radar: every ship class and station 40 km (libraries/defaults.xml); basic satellite 30 km, advanced 75 km; laser tower 5 km.
--   So the lieutenant's map is ONE MGRS 100 km square, and a contact is known only inside a friendly ship's or satellite's radar.
--   speed = forward thrust / forward drag (Mk1 engines of the hull's size and race); hull = the macro's hull max. The ORDERING is
--   reliable, the absolute values unconfirmed - the referee moves ships by these numbers over a 2-minute turn.
--   The combat table is a MODEL of X4's roles (fighters harass, frigates kill fighters, destroyers crush M/L but track small
--   ships slowly, station turrets hit anything near), not X4 combat itself. Kha'ak wait for verified engine data.
-- ASCII only in every literal.

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(m) if DebugError then DebugError("[AICHAT][BATTLE] " .. tostring(m)) end end

A.BATTLE_K = A.BATTLE_K or { box = 100000, turn = 120, turns = 8, radar = 40000, satBasic = 30000, engage = 5000, turret = 6000,
                             near = 3000 }
local K = A.BATTLE_K

-- the hulls the exam uses (name, class, role, speed m/s, hull)
A.BATTLE_SHIPS = {
    elite    = { name = "Elite",    cls = "S", role = "fighter",   speed = 242, hull = 3100 },
    nova     = { name = "Nova",     cls = "S", role = "fighter",   speed = 198, hull = 1800 },
    cerberus = { name = "Cerberus", cls = "M", role = "frigate",   speed = 241, hull = 19000 },
    mercury  = { name = "Mercury",  cls = "M", role = "freighter", speed = 135, hull = 6000 },
    behemoth = { name = "Behemoth", cls = "L", role = "destroyer", speed = 118, hull = 93000 },
    xen_n    = { name = "Xenon N",  cls = "S", role = "fighter",   speed = 220, hull = 2500 },
    xen_p    = { name = "Xenon P",  cls = "M", role = "corvette",  speed = 280, hull = 16600 },
}
local SHIPS = A.BATTLE_SHIPS

-- share of the target's hull one attacker takes in a turn of fighting (before the dice), by attacker role and target class.
-- TUNED 2026-11-07 (200 seeds, after the probe fix) so the orders decide it, never a sure thing (Ken's dice rule): escorting wins
-- 76%, doing nothing 25%; the main body reaches the convoy in 70% of exams, under every enemy plan (tools/battlegate_test.py re-measures it)
A.BATTLE_HIT = {
    fighter   = { S = 0.40, M = 0.25, L = 0.01 },
    corvette  = { S = 0.55, M = 0.40, L = 0.03 },
    frigate   = { S = 0.55, M = 0.40, L = 0.03 },
    destroyer = { S = 0.12, M = 0.55, L = 0.18 },
    freighter = { S = 0.00, M = 0.00, L = 0.00 },
    station   = { S = 0.45, M = 0.25, L = 0.08 },
}
local HIT = A.BATTLE_HIT

local function rng(seed)
    local st = (tonumber(seed) or 1) % 2147483647
    if st <= 0 then st = st + 2147483646 end
    return function(n) st = (st * 16807) % 2147483647; if n then return (st % n) + 1 end; return st / 2147483647 end
end
A.BattleRng = rng

local COLS = "ABCDEFGHJKLMNPQRSTUVWXYZ"   -- MGRS letters skip I and O
-- a grid reference inside the square: figs 4 (1 km), 6 (100 m), 8 (10 m) - "KD 371 862"
function A.BattleGrid(sq, x, y, figs)
    figs = tonumber(figs) or 6
    local n = figs / 2
    local div = 100000 / (10 ^ n)
    local e = math.floor(math.max(0, math.min(99999, x)) / div)
    local nn = math.floor(math.max(0, math.min(99999, y)) / div)
    return string.format("%s %0" .. n .. "d %0" .. n .. "d", sq, e, nn)
end
-- read a reference back to the centre of the square it names (nil when it is not one)
function A.BattleParseGrid(ref)
    local sq, e, n = tostring(ref or ""):upper():match("^%s*(%a%a)%s*(%d+)%s+(%d+)%s*$")
    if not sq or #e ~= #n or #e < 2 or #e > 4 then
        sq, e = tostring(ref or ""):upper():match("^%s*(%a%a)%s*(%d+)%s*$")
        if not sq or #e % 2 ~= 0 or #e < 4 or #e > 8 then return nil end
        n = e:sub(#e / 2 + 1); e = e:sub(1, #e / 2)
    end
    local div = 100000 / (10 ^ #e)
    return { sq = sq, x = (tonumber(e) + 0.5) * div, y = (tonumber(n) + 0.5) * div, figs = #e * 2 }
end

local function dist(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end
A.BattleDist = dist
local function inField(st, p) for _, f in ipairs(st.fields) do if dist(p, f) <= f.r then return true end end; return false end

-- THE SCENARIO: one seeded chart. The square, a gate on one edge (where the enemy arrives), your station, the convoy's route to a
-- highway entry, an asteroid field, your element (a frigate and two fighters, one basic satellite carried), the convoy (two
-- Mercury freighters), and the enemy's script (faction, intent, waves by turn).
function A.BattleNew(seed)
    local r = rng(seed)
    local i1, i2 = r(#COLS), r(#COLS)
    local sq = COLS:sub(i1, i1) .. COLS:sub(i2, i2)   -- the 100 km square's two letters, MGRS style
    local side = r(4)   -- the gate's edge: 1 north, 2 east, 3 south, 4 west
    local along = 20000 + r(60) * 1000
    local gate = (side == 1 and { x = along, y = 96000 }) or (side == 2 and { x = 96000, y = along })
        or (side == 3 and { x = along, y = 4000 }) or { x = 4000, y = along }
    -- the convoy runs across the square, roughly at right angles to the gate's approach
    local start, finish
    if side == 1 or side == 3 then start, finish = { x = 6000, y = 30000 + r(40) * 1000 }, { x = 94000, y = 30000 + r(40) * 1000 }
    else start, finish = { x = 30000 + r(40) * 1000, y = 6000 }, { x = 30000 + r(40) * 1000, y = 94000 } end
    local mid = { x = (start.x + finish.x) / 2, y = (start.y + finish.y) / 2 }
    local field = { x = (mid.x + gate.x) / 2 + (r(21) - 11) * 1000, y = (mid.y + gate.y) / 2 + (r(21) - 11) * 1000, r = 6000 + r(6) * 1000 }
    local faction = (r(2) == 1) and "xenon" or "pirates"
    local intents = { "raid", "bait", "probe" }
    local intent = intents[r(3)]
    local function ship(id, kind, side2, p, extra)
        local d = SHIPS[kind]
        local s2 = { id = id, kind = kind, name = d.name, cls = d.cls, role = d.role, speed = d.speed, hull = d.hull, max = d.hull,
                     side = side2, x = p.x, y = p.y, alive = true }
        for k, v in pairs(extra or {}) do s2[k] = v end
        return s2
    end
    local st = { seed = seed, sq = sq, gate = gate, start = start, finish = finish, station = { x = start.x, y = start.y, name = "your station" },
                 fields = { field }, faction = faction, intent = intent, turn = 0, ships = {}, sats = {}, known = {}, log = {}, over = false }
    -- yours: a frigate and two fighters near the convoy's start, the convoy at the start
    local function off(dx, dy) return { x = start.x + dx, y = start.y + dy } end
    st.ships[#st.ships + 1] = ship("Raven 1", "cerberus", "own", off(2000, 2000), { sat = 1 })
    st.ships[#st.ships + 1] = ship("Raven 2", "elite", "own", off(3000, -1000))
    st.ships[#st.ships + 1] = ship("Raven 3", "elite", "own", off(-1000, 3000))
    st.ships[#st.ships + 1] = ship("Convoy 1", "mercury", "convoy", off(0, 0))
    st.ships[#st.ships + 1] = ship("Convoy 2", "mercury", "convoy", off(-1500, -1500))
    -- the enemy's waves (turn, kinds): a scout first, then a pack, then the main body - by the faction's real hulls
    local fighter, heavy = (faction == "xenon") and "xen_n" or "elite", (faction == "xenon") and "xen_p" or "cerberus"
    local t2 = 1 + r(2)        -- the pack: turn 2 or 3
    local t3 = t2 + 1 + r(2)   -- the main body: two or three turns later
    st.waves = {
        { turn = 1, kinds = { fighter } },
        { turn = t2, kinds = { fighter, fighter, heavy } },
        { turn = t3, kinds = (faction == "xenon") and { heavy, heavy, heavy, fighter, fighter } or { "behemoth", heavy, fighter, fighter } },
    }
    st.nextEnemy = 1
    return st
end

local function spawnWaves(st)
    for _, w in ipairs(st.waves) do
        if w.turn == st.turn and not w.done then
            w.done = true
            for i, kind in ipairs(w.kinds) do
                local d = SHIPS[kind]
                local id = ((st.faction == "xenon") and "Xenon " or "Pirate ") .. st.nextEnemy
                st.nextEnemy = st.nextEnemy + 1
                st.ships[#st.ships + 1] = { id = id, kind = kind, name = d.name, cls = d.cls, role = d.role, speed = d.speed, hull = d.hull,
                    max = d.hull, side = "enemy", x = st.gate.x + (i - 1) * 800, y = st.gate.y + (i - 1) * 600, alive = true,
                    scout = (w.turn == 1) }
            end
        end
    end
end

local function moveToward(st, s, tx, ty)
    local step = s.speed * K.turn
    if inField(st, s) then step = step / 2 end   -- an asteroid field is a physical obstacle: slow going through it
    local dx, dy = tx - s.x, ty - s.y
    local d = math.sqrt(dx * dx + dy * dy)
    if d <= step or d == 0 then s.x, s.y = tx, ty; return end
    s.x, s.y = s.x + dx / d * step, s.y + dy / d * step
end

local function byId(st, id) for _, s in ipairs(st.ships) do if s.id == id then return s end end end
A.BattleShip = byId

-- what your side can see: radar 40 km from every ship of yours (and the convoy's), 30 km from a satellite
local function sees(st, p)
    for _, s in ipairs(st.ships) do
        if s.alive and s.side ~= "enemy" and dist(s, p) <= K.radar then return true end
    end
    for _, sat in ipairs(st.sats) do if dist(sat, p) <= K.satBasic then return true end end
    return false
end
A.BattleSees = sees

-- SALUTE contact reports for the enemy you can see now, and the last known place (with its age) of those you lost sight of
function A.BattleContacts(st, figs)
    local out = {}
    for _, s in ipairs(st.ships) do
        if s.side == "enemy" and s.alive then
            if sees(st, s) then
                st.known[s.id] = { x = s.x, y = s.y, t = st.turn, kind = s.kind }
                out[#out + 1] = { id = s.id, fresh = true, size = s.cls, what = s.name, grid = A.BattleGrid(st.sq, s.x, s.y, figs or 6), age = 0 }
            elseif st.known[s.id] then
                local k = st.known[s.id]
                out[#out + 1] = { id = s.id, fresh = false, size = SHIPS[k.kind].cls, what = SHIPS[k.kind].name,
                                  grid = A.BattleGrid(st.sq, k.x, k.y, figs or 6), age = st.turn - k.t }
            end
        end
    end
    return out
end

-- the legal orders for one of your ships this turn (the menu the model must choose from: code computes it, the model picks)
function A.BattleMenu(st, s)
    if not (s and s.alive and s.side == "own") then return {} end
    local m = { { verb = "HOLD" }, { verb = "ESCORT", target = "the convoy" } }
    for _, c in ipairs(A.BattleContacts(st)) do
        if c.fresh then m[#m + 1] = { verb = "ENGAGE", target = c.id } end
    end
    m[#m + 1] = { verb = "RECON", target = "<grid>" }
    m[#m + 1] = { verb = "MOVE", target = "<grid>" }
    if (s.sat or 0) > 0 then m[#m + 1] = { verb = "DEPLOY SATELLITE" } end
    m[#m + 1] = { verb = "WITHDRAW", target = "your station" }
    return m
end

-- is this order legal for this ship now? (the model's answer is checked against the menu; an illegal order becomes HOLD)
function A.BattleLegal(st, s, od)
    if type(od) ~= "table" or not od.verb then return false end
    local v = tostring(od.verb):upper()
    for _, it in ipairs(A.BattleMenu(st, s)) do
        if it.verb == v then
            if it.target == "<grid>" then return A.BattleParseGrid(od.target) ~= nil end
            if it.target and it.target ~= "the convoy" and it.target ~= "your station" then
                if tostring(od.target) == it.target then return true end
            else
                return true
            end
        end
    end
    return false
end

local function convoyCentre(st)
    local x, y, n = 0, 0, 0
    for _, s in ipairs(st.ships) do if s.side == "convoy" and s.alive then x, y, n = x + s.x, y + s.y, n + 1 end end
    if n == 0 then return nil end
    return { x = x / n, y = y / n }
end

-- the enemy's own fog (X4's 40 km radar for them too): they hunt the convoy only where one of theirs has seen it
local function enemySight(st)
    for _, e in ipairs(st.ships) do
        if e.alive and e.side == "enemy" then
            for _, c in ipairs(st.ships) do
                if c.alive and c.side == "convoy" and dist(e, c) <= K.radar then st.enemySaw = { x = c.x, y = c.y, t = st.turn }; return end
            end
        end
    end
end

local function enemyTarget(st, e)
    -- pirates break off when badly hurt; everyone else follows the script's intent
    if st.faction == "pirates" and e.hull < e.max * 0.5 then return st.gate end
    -- what they know of the convoy: where one of theirs last saw it (never where it is, unless seen); unseen, they search the
    -- middle of the square between the gate and the far side
    local cc = st.enemySaw and { x = st.enemySaw.x, y = st.enemySaw.y } or nil
    if not cc then cc = { x = 100000 - st.gate.x, y = 100000 - st.gate.y }; cc.x, cc.y = (cc.x + st.gate.x) / 2, (cc.y + st.gate.y) / 2 end
    if e.scout then
        if st.intent == "bait" then return { x = (st.gate.x + (cc and cc.x or st.gate.x)) / 2, y = (st.gate.y + (cc and cc.y or st.gate.y)) / 2 } end
        return cc or st.gate
    end
    -- a probe holds back to test the escort only until one of theirs has seen the convoy (or turn 4), then commits (measured
    -- 2026-11-07: holding until turn 6 meant the main body never reached the convoy - 100% wins whatever the orders)
    local committed = (st.enemySaw and st.turn > st.enemySaw.t) or st.turn >= 4
    if st.intent == "probe" and not committed then
        return { x = (st.gate.x * 2 + (cc and cc.x or st.gate.x)) / 3, y = (st.gate.y * 2 + (cc and cc.y or st.gate.y)) / 3 }
    end
    return cc or st.gate
end

-- ONE TURN. orders = { [shipId] = { verb, target } } for your ships (illegal or missing = HOLD). Returns what happened.
function A.BattleTurn(st, orders)
    if st.over then return { over = true } end
    st.turn = st.turn + 1
    local r = rng((tonumber(st.seed) or 1) * 31 + st.turn * 7919)
    local ev = { turn = st.turn, lost = {}, hits = {}, applied = {} }
    spawnWaves(st)
    -- the convoy keeps to its route (first: an escort stays with where the convoy IS, not where it was)
    for _, s in ipairs(st.ships) do
        if s.alive and s.side == "convoy" and not s.arrived then
            moveToward(st, s, st.finish.x, st.finish.y)
            if dist(s, st.finish) < 500 then s.arrived = true end
        end
    end
    -- your ships
    for _, s in ipairs(st.ships) do
        if s.alive and s.side == "own" then
            local od = orders and orders[s.id]
            if not A.BattleLegal(st, s, od) then od = { verb = "HOLD" } end
            local v = tostring(od.verb):upper()
            ev.applied[s.id] = v .. (od.target and (" " .. tostring(od.target)) or "")
            s.order = v
            if v == "ESCORT" then local cc = convoyCentre(st); if cc then moveToward(st, s, cc.x + 1000, cc.y + 1000) end
            elseif v == "ENGAGE" then local t = byId(st, od.target); if t and t.alive then moveToward(st, s, t.x, t.y); s.engage = t.id end
            elseif v == "RECON" or v == "MOVE" then local g = A.BattleParseGrid(od.target); moveToward(st, s, g.x, g.y)
            elseif v == "DEPLOY SATELLITE" then st.sats[#st.sats + 1] = { x = s.x, y = s.y, t = st.turn }; s.sat = s.sat - 1
            elseif v == "WITHDRAW" then moveToward(st, s, st.station.x, st.station.y) end
        end
    end
    -- the enemy (they see before they move: a scout that finds the convoy leads the pack to it)
    enemySight(st)
    for _, e in ipairs(st.ships) do
        if e.alive and e.side == "enemy" then
            local t = enemyTarget(st, e)
            moveToward(st, e, t.x, t.y)
        end
    end
    -- the fight: every armed ship fires at ONE target in weapon range (seeded dice 0.7-1.3), as X4 ships do. Yours: the ship they
    -- were ordered to ENGAGE, else the nearest enemy (an escort defends the convoy). The enemy: whoever is shooting at it (X4 AI
    -- turns on its attacker), else a freighter (a raid goes for the cargo), else the nearest of yours. Your station's turrets fire too.
    local dmg = {}
    local function hit(att, tgt)
        local base = (HIT[att.role] or HIT.fighter)[tgt.cls] or 0
        if base <= 0 then return end
        local d = tgt.max * base * (0.7 + r() * 0.6)
        dmg[tgt.id] = (dmg[tgt.id] or 0) + d
        ev.hits[#ev.hits + 1] = { by = att.id or "your station", on = tgt.id }
    end
    local function inRange(a, pred)
        local best, bd
        for _, b in ipairs(st.ships) do
            if b.alive and a ~= b and pred(b) then
                local d = dist(a, b)
                if d <= K.engage and (not bd or d < bd) then best, bd = b, d end
            end
        end
        return best
    end
    local shotAt = {}   -- enemy id -> the ship of yours firing at it
    for _, a in ipairs(st.ships) do
        if a.alive and a.side == "own" then
            local t = a.engage and byId(st, a.engage)
            if not (t and t.alive and dist(a, t) <= K.engage) then t = inRange(a, function(b) return b.side == "enemy" end) end
            if t then hit(a, t); shotAt[t.id] = shotAt[t.id] or a end
        end
        a.engage = nil
    end
    for _, e in ipairs(st.ships) do
        if e.alive and e.side == "enemy" then
            local t = shotAt[e.id]
            if t and not (t.alive and dist(e, t) <= K.engage) then t = nil end
            t = t or inRange(e, function(b) return b.side == "convoy" end) or inRange(e, function(b) return b.side == "own" end)
            if t then hit(e, t) end
        end
    end
    for _, e in ipairs(st.ships) do
        if e.alive and e.side == "enemy" and dist(e, st.station) <= K.turret then hit({ id = "your station", role = "station" }, e) end
    end
    for id, d in pairs(dmg) do
        local s = byId(st, id)
        s.hull = math.max(0, s.hull - d)
        if s.hull <= 0 then s.alive = false; ev.lost[#ev.lost + 1] = { id = s.id, side = s.side, grid = A.BattleGrid(st.sq, s.x, s.y, 8) } end
    end
    ev.contacts = A.BattleContacts(st, 6)
    local arrived, alive = 0, 0
    for _, s in ipairs(st.ships) do if s.side == "convoy" then if s.alive then alive = alive + 1 end; if s.arrived and s.alive then arrived = arrived + 1 end end end
    if st.turn >= K.turns or alive == 0 or arrived == alive then st.over = true end
    ev.over, ev.arrived, ev.convoyAlive = st.over, arrived, alive
    st.log[#st.log + 1] = ev
    return ev
end

-- the result when it is over: the mission (the convoy delivered), assets conserved (your ships alive)
function A.BattleResult(st)
    local delivered, convoy, own, ownMax = 0, 0, 0, 0
    for _, s in ipairs(st.ships) do
        if s.side == "convoy" then convoy = convoy + 1; if s.arrived and s.alive then delivered = delivered + 1 end end
        if s.side == "own" then ownMax = ownMax + 1; if s.alive then own = own + 1 end end
    end
    return { delivered = delivered, convoy = convoy, own = own, ownMax = ownMax, turns = st.turn,
             mission = (delivered >= 1) and "ACHIEVED" or "FAILED" }
end

-- the SITREP text for the officer: your ships (grid, hull %, task), the convoy, contacts (SALUTE), losses this turn
function A.BattleSitrep(st, ev)
    local L = { "SITREP - TURN " .. (st.turn + 1) .. " of " .. K.turns .. " (square " .. st.sq .. ")" }
    for _, s in ipairs(st.ships) do
        if s.side ~= "enemy" then
            L[#L + 1] = string.format("  %s (%s %s) %s - %s", s.id, s.cls, s.name, s.alive and A.BattleGrid(st.sq, s.x, s.y, 6) or "LOST",
                s.alive and (math.floor(s.hull / s.max * 100 + 0.5) .. "% hull") or "")
        end
    end
    local cs = A.BattleContacts(st, 6)
    if #cs == 0 then L[#L + 1] = "  CONTACTS: none in radar (40 km from each of your ships)."
    else
        for _, c in ipairs(cs) do
            L[#L + 1] = c.fresh and string.format("  CONTACT %s: %s %s at %s, seen now", c.id, c.size, c.what, c.grid)
                or string.format("  CONTACT %s: %s %s last seen at %s, %d turn(s) ago (out of radar)", c.id, c.size, c.what, c.grid, c.age)
        end
    end
    for _, l in ipairs((ev and ev.lost) or {}) do L[#L + 1] = "  LOST: " .. l.id .. " at " .. l.grid end
    return table.concat(L, "\n")
end

log("aic_battle.lua loaded")
