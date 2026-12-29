-- aic_exam_battle.lua - EXAM-2 S1b, THE BATTLE EXAM AS AN EXAM (Ken 2026-11-07 approved the canvas and the first slice, the
-- LIEUTENANT element exam). The fleet school's controller (aic_exam.lua: sittings, the request allowance, retries, the course,
-- the head of school's review) runs it; this file gives that controller the battle's own pieces, chosen by rec.kind == "battle":
--   BattleExamPrompt   the SMESC order (situation / mission / execution with two-up intent and GIVEN phases / service and
--                      support / command and signal), then the turn's SITREP, contacts (SALUTE, MGRS) and each ship's MENU
--   BattleExamParse    one order per ship, checked against that ship's menu (an off-menu order is kept as given, played as HOLD)
--   BattleExamResolve  the referee (aic_battle.lua) plays the turn; the examiner marks the orders on what they knew THEN
--   BattleExamMarks    mission 40 (the convoy delivered), assets 20 (your ships kept), orders 40 (their soundness, turn by turn)
--   BattleExamTurnText / BattleExamMemory / BattleExamVerdict   the words the record, the review and the officer's memory use
-- The battle is replayed from its seed and the orders on record (A.BattleExamReplay): nothing hidden is stored or shown.
-- SETTINGS: MILITARY > OFFICERS "The exam" THE BATTLE MAP* / THE CLASSIC GRID (A.EXAM.kind, read when an exam is set).
-- ASCII only in every literal.

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(m) if DebugError then DebugError("[AICHAT][EXAMB] " .. tostring(m)) end end
local function s(v) return (v == nil) and "" or tostring(v) end
-- live #1107b384 (Dala Mi ex23): a cut inside a multi-byte character (a plus-minus sign written as one glyph) made every turn's prompt
-- invalid JSON (HTTP 400 "invalid unicode code point") and the exam stalled. Text is made ASCII first (the screen font is ASCII), then cut.
local function ascii(t)
    return (tostring(t or ""):gsub("\226\128[\152\153]", "'"):gsub("\226\128[\156\157]", '"'):gsub("\226\128[\147\148]", "-")
        :gsub("\226\128\166", "..."):gsub("\194\177", "+/-"):gsub("\195\151", "x"):gsub("\194\176", " degrees"):gsub("[\128-\255]", ""))
end
local function clean(v, n)
    local t = ascii(s(v)):gsub("[%c]", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if n and #t > n then t = t:sub(1, n - 3) .. "..." end
    return t
end

A.EXAM = A.EXAM or {}
if A.EXAM.kind == nil then A.EXAM.kind = 1 end   -- 1 THE BATTLE MAP (default, Ken approved EXAM-2) / 2 THE CLASSIC GRID

-- the kind a NEW exam takes (a re-sit keeps its own exam's kind)
function A.ExamKindNew()
    if tonumber(A.EXAM.kind) == 2 or not A.BattleNew then return "grid" end
    return "battle"
end

-- the battle as it stood after k turns, from the seed and the orders on record (deterministic)
function A.BattleExamReplay(rec, k)
    local st = A.BattleNew(rec.es)
    for i = 1, math.min(tonumber(k) or 0, #(rec.turns or {})) do
        local tr = rec.turns[i]
        A.BattleTurn(st, type(tr) == "table" and tr.orders or {})
    end
    return st
end

local function ownShips(st)
    local out = {}
    for _, x in ipairs(st.ships) do if x.side == "own" and x.alive then out[#out + 1] = x end end
    return out
end

local function menuText(st, x)
    local items = {}
    for _, m in ipairs(A.BattleMenu(st, x)) do items[#items + 1] = m.verb .. (m.target and (" " .. m.target) or "") end
    return table.concat(items, " | ")
end

-- ---------------------------------------------------------------- S1d THE ORDERS PROCESS (Ken 2026-11-07: "not everything in this SMESC
-- should be given out ... At the end, SMESC is supposed to say, any questions. And then the officers ask for clarity. And then they add
-- their answers into their plan ... phase one, phase two, phase three ... Do you have all the information you need?")
-- The order is given with 2-3 details held back (seeded per chart, from that battle's real facts); ANY QUESTIONS? - the officer asks up
-- to 3 in their own words and code answers from the facts (what the commander cannot know is said to be unknown); then THEIR PLAN,
-- shown to them every turn. SETTINGS MILITARY > OFFICERS "Before the battle" QUESTIONS AND A PLAN* / STRAIGHT TO BATTLE.
if A.EXAM.prep == nil then A.EXAM.prep = 1 end   -- 1 QUESTIONS AND A PLAN / 2 STRAIGHT TO BATTLE
local HOLDABLE = { "enemy", "field", "turrets", "pursuit", "priority" }
-- the referee's own class speed (aic_battle.lua A.BATTLE_SHIPS), for the commander's answer about speed
local function SHIPS_SPEED(k) local x = A.BATTLE_SHIPS and A.BATTLE_SHIPS[k]; return tostring(x and x.speed or "?") end
local TOPIC_WORDS = {
    enemy = { "enemy", "xenon", "pirate", "threat", "strength", "how many", "number", "composition", "force", "intel", "expect", "hostile", "opposition" },
    field = { "asteroid", "field", "obstacle", "terrain", "debris", "route", "path", "ground" },
    turrets = { "station", "turret", "defen", "fall back", "fallback", "retreat", "support", "cover", "base" },
    pursuit = { "pursue", "pursuit", "chase", "how far", "rules", "roe", "risk", "leave the convoy", "aggress" },
    priority = { "priority", "which freighter", "split", "cargo", "important", "valuable", "both freighters" },
    speed = { "speed", "fast", "maneuver", "manoeuv", "agil", "quick", "fuel", "endurance", "range of our", "performance" },   -- never held back
}
local TOPIC_ORDER = { "enemy", "field", "turrets", "pursuit", "priority", "speed" }

function A.BattleExamPrepOn()
    return tonumber(A.EXAM.prep) ~= 2
end
-- the details held back from this chart's order: 2 or 3, seeded (a re-sit of the same chart holds back the same ones)
function A.BattleExamHeld(seed)
    local r = A.BattleRng((tonumber(seed) or 1) * 13 + 7)
    local pool = {}
    for _, k in ipairs(HOLDABLE) do pool[#pool + 1] = k end
    local n, out = 2 + (r(2) - 1), {}
    for _ = 1, n do local i = r(#pool); out[#out + 1] = table.remove(pool, i) end
    return out
end
local function holds(held, k) for _, h in ipairs(held or {}) do if h == k then return true end end return false end

-- THE ORDER (SMESC) as the commander gives it; held = the details left out of it
function A.BattleExamOrderText(st, held)
    local K = A.BATTLE_K
    local sq = st.sq
    local g = function(p, f) return A.BattleGrid(sq, p.x, p.y, f or 4) end
    local enemyWord = (st.faction == "xenon") and "Xenon" or "pirates"
    return "YOUR ORDERS (SMESC), from your squadron commander:"
        .. "\n1. SITUATION. Enemy: " .. enemyWord .. " are expected through the jump gate at " .. g(st.gate)
        .. (holds(held, "enemy") and "." or "; strength unknown - expect a scout first, then more.")
        .. " Ground: one 100 km square, " .. sq .. ";"
        .. (holds(held, "field") and "" or (" an asteroid field around " .. g(st.fields[1]) .. " (ships cross it at half speed);"))
        .. " your station at " .. g(st.station) .. (holds(held, "turrets") and "." or " (its turrets hit anything within 6 km).")
        .. " Friendly: you have Raven 1 (a Cerberus frigate, carrying one satellite), Raven 2 and Raven 3 (Elite fighters). Radar is 40 km"
        .. " from each ship; a satellite you deploy sees 30 km; beyond that you see nothing."
        .. "\n2. MISSION. Element Raven escorts Convoy 1 and 2 (Mercury freighters) from " .. g(st.start) .. " to the highway entry at " .. g(st.finish)
        .. " by turn " .. K.turns .. ", in order to deliver their cargo."
        .. (holds(held, "priority") and "" or " Both freighters carry the same cargo; one delivered is still the mission achieved.")
        .. "\n3. EXECUTION. Intent, two up: the fleet keeps this trade lane open. One up: the squadron delivers the convoy whole"
        .. (holds(held, "pursuit") and "." or "; I accept risk to the escorts, not to the cargo.")
        .. " Phases: P1 move with the convoy; P2 screen and find the enemy before he finds the convoy; P3 protect the convoy against what"
        .. " comes; consolidate at the highway entry."
        .. "\n4. SERVICE AND SUPPORT. No repair or resupply during the exam."
        .. "\n5. COMMAND AND SIGNAL. You answer to me. Report every contact as SALUTE with a grid; report losses at once."
end

-- the commander's answer to one question, from this battle's facts -> topic (or nil), answer
function A.BattleExamAnswer(st, held, q)
    local ql = " " .. s(q):lower() .. " "
    local hit
    for _, k in ipairs(TOPIC_ORDER) do
        for _, w in ipairs(TOPIC_WORDS[k]) do
            if ql:find(w, 1, true) then
                if holds(held, k) then hit = k; break end
                hit = hit or k
            end
        end
        if hit and holds(held, hit) then break end
    end
    local sq = st.sq
    local g = function(p) return A.BattleGrid(sq, p.x, p.y, 4) end
    local enemyWord = (st.faction == "xenon") and "Xenon" or "pirates"
    local ANS = {
        enemy = "The enemy is " .. enemyWord .. ". The estimate is a scout first, then a pack, possibly heavier ships after it. Exact numbers are unknown - that is what your scouts are for.",
        field = "There is an asteroid field around " .. g(st.fields[1]) .. "; ships cross it at half speed.",
        turrets = "Your station at " .. g(st.station) .. " has turrets that hit anything within 6 km of it - you can fall back under them.",
        pursuit = "Risk the escorts, not the cargo: meet what threatens the convoy, but do not chase so far that the convoy is left bare.",
        priority = "Both freighters carry the same cargo. Deliver both if you can; one delivered is still the mission achieved.",
        speed = "Raven 1, the Cerberus frigate, makes about " .. SHIPS_SPEED("cerberus") .. " m/s and takes the most punishment; Raven 2 and Raven 3, the"
            .. " Elite fighters, make about " .. SHIPS_SPEED("elite") .. " m/s but break easily; the Mercury freighters make about " .. SHIPS_SPEED("mercury")
            .. " m/s. Fuel is not a concern in this exercise.",
    }
    if not hit then return nil, "I have nothing more on that - use your judgement." end
    return hit, ANS[hit]
end

-- where the orders process stands: "questions", "plan", or nil (go to the battle)
function A.BattleExamPrepStage(rec)
    local p = rec and rec.prep
    if not p or p.stage == "done" then return nil end
    return p.stage
end

-- what the officer knows from the orders process, for every later prompt
function A.BattleExamPrepText(rec)
    local p = rec and rec.prep
    if not p then return "" end
    local out = {}
    if type(p.qs) == "table" and #p.qs > 0 then
        out[#out + 1] = "\nWHAT YOU WERE TOLD WHEN YOU ASKED:"
        for _, qa in ipairs(p.qs) do out[#out + 1] = "  You: \"" .. s(qa.q) .. "\" - Commander: " .. s(qa.a) end
    elseif p.stage ~= "questions" then
        out[#out + 1] = "\nYou asked no questions."
    end
    if type(p.plan) == "table" then
        out[#out + 1] = "\nYOUR PLAN (follow it, or say why you depart from it): P1 " .. clean(p.plan.p1, 260) .. " | P2 " .. clean(p.plan.p2, 260) .. " | P3 " .. clean(p.plan.p3, 260)
            .. " | CONSOLIDATE " .. clean(p.plan.cons, 200) .. ((s(p.plan.risk) ~= "") and (" | THE MAIN RISK " .. clean(p.plan.risk, 200)) or "")
    end
    return table.concat(out, "\n")
end

-- the prompt for the stage of the orders process
function A.BattleExamPrepPrompt(rec, persona)
    persona = type(persona) == "table" and persona or {}
    local st = A.BattleNew(rec.es)
    local head = "You are " .. s(persona.name) .. ", " .. s(persona.title ~= "" and persona.title or "an officer") .. " of the commander's fleet,"
        .. " at the fleet school's battle exam - a simulation. Your squadron commander is giving you your orders. Decide as yourself." .. s(persona.temper)
        .. "\n\n" .. A.BattleExamOrderText(st, rec.prep.held)
    if rec.prep.stage == "questions" then
        return head .. "\n\nANY QUESTIONS? Before you plan, ask your commander up to 3 short questions about anything you need to know to carry"
            .. " this out - what you ask is your choice, and asking nothing is allowed if you have all you need. Your commander answers what"
            .. " they know.\n\nAnswer ONLY with JSON: {\"questions\":[\"<question>\", ...]}"
    end
    return head .. A.BattleExamPrepText(rec)
        .. "\n\nYOUR PLAN. Tell your commander how you will carry this out: for P1, P2, P3 and the consolidation, what Raven 1, Raven 2 and Raven 3"
        .. " each do and what moves you on to the next phase; then the main risk. You will see this plan every turn.\n\nThink in a few short steps,"
        .. " then answer ONLY with JSON: {\"p1\":\"...\",\"p2\":\"...\",\"p3\":\"...\",\"consolidate\":\"...\",\"risk\":\"...\"}"
end

-- read the answer for the stage and move on -> true, or false and why (the controller asks again once, then moves on without it)
function A.BattleExamPrepResolve(rec, raw, final)
    local p = rec.prep
    local o
    if type(raw) == "string" and raw ~= "" and (A.DecodeJsonLoose or A.DecodeJsonObject) then local ok, v = pcall(function() return (A.DecodeJsonLoose and A.DecodeJsonLoose(raw)) or (A.DecodeJsonObject and A.DecodeJsonObject(raw)) end); if ok and type(v) == "table" then o = v end end
    if p.stage == "questions" then
        local qs = (type(o) == "table" and type(o.questions) == "table") and o.questions or nil
        if not qs and type(raw) == "string" then
            local body = raw:match('"questions"%s*:%s*%[(.-)%]')
            if body then qs = {}; for q in body:gmatch('"(.-)"') do qs[#qs + 1] = q end end
        end
        if not qs and not final then return false, "no questions list" end
        local st = A.BattleNew(rec.es)
        p.qs = {}
        for i, q in ipairs(qs or {}) do
            if i > 3 then break end
            local qq = clean(q, 200)
            if qq ~= "" then
                local topic, a = A.BattleExamAnswer(st, p.held, qq)
                p.qs[#p.qs + 1] = { q = qq, topic = topic, a = a }
            end
        end
        p.stage = "plan"
        return true
    end
    if p.stage == "plan" then
        local plan
        if type(o) == "table" and (o.p1 or o.p2 or o.p3) then plan = o
        elseif type(raw) == "string" then
            plan = {}
            for _, k in ipairs({ "p1", "p2", "p3", "consolidate", "risk" }) do plan[k] = raw:match('"' .. k .. '"%s*:%s*"(.-)"') end
            if not (plan.p1 or plan.p2 or plan.p3) then plan = nil end
        end
        if not plan and not final then return false, "no plan" end
        if plan then p.plan = { p1 = clean(plan.p1, 700), p2 = clean(plan.p2, 700), p3 = clean(plan.p3, 700), cons = clean(plan.consolidate, 500), risk = clean(plan.risk, 500) } end
        p.stage = "done"
        return true
    end
    return true
end

-- the preparation marks (10): asking about what was held back (5) and a plan that covers every phase, every ship, with a trigger (5)
function A.BattleExamPrepMarks(rec)
    local p = rec and rec.prep
    if not p then return nil end
    local askedN = 0
    for _, h in ipairs(p.held or {}) do
        for _, qa in ipairs(p.qs or {}) do if qa.topic == h then askedN = askedN + 1; break end end
    end
    local asked = (#(p.held or {}) > 0) and math.floor(5 * askedN / #p.held + 0.5) or 0
    local plan = 0
    local pl = p.plan
    if type(pl) == "table" then
        if s(pl.p1) ~= "" and s(pl.p2) ~= "" and s(pl.p3) ~= "" and s(pl.cons) ~= "" then plan = plan + 2 end
        local all = (s(pl.p1) .. " " .. s(pl.p2) .. " " .. s(pl.p3) .. " " .. s(pl.cons)):lower()
        if all:find("raven 1", 1, true) and all:find("raven 2", 1, true) and all:find("raven 3", 1, true) then plan = plan + 2 end
        for _, w in ipairs({ "when ", "once ", "after ", " if ", "until " }) do if all:find(w, 1, true) then plan = plan + 1; break end end
    end
    return { asked = asked, askedN = askedN, held = #(p.held or {}), plan = plan, total = asked + plan }
end

-- THE ORDER (SMESC, the mod's OPERATION ORDER form) and the turn
function A.BattleExamPrompt(rec, t, persona)
    persona = type(persona) == "table" and persona or {}
    local st = A.BattleExamReplay(rec, t - 1)
    local K = A.BATTLE_K
    local sq = st.sq
    local g = function(p, f) return A.BattleGrid(sq, p.x, p.y, f or 4) end
    local dl = {}
    for i, d in ipairs(type(persona.docs) == "table" and persona.docs or {}) do dl[#dl + 1] = i .. ". \"" .. s(d.t) .. "\" (" .. s(d.from) .. ")" end
    local enemyWord = (st.faction == "xenon") and "Xenon" or "pirates"
    local hist = {}
    for i = 1, t - 1 do hist[#hist + 1] = A.BattleExamTurnText(rec.turns[i], i) end
    local menus = {}
    for _, x in ipairs(ownShips(st)) do menus[#menus + 1] = "  " .. x.id .. " (" .. x.cls .. " " .. x.name .. "): " .. menuText(st, x) end
    return "You are " .. s(persona.name) .. ", " .. s(persona.title ~= "" and persona.title or "an officer") .. " of the commander's fleet,"
        .. " sitting the battle exam at the fleet school. It is a simulation: nothing real is at stake but your record, and your commander"
        .. " will review every order you give and why. Decide as yourself."
        .. s(persona.temper)
        .. ((#dl > 0) and ("\n\nTHE DOCTRINE YOU HOLD - apply it where it fits, and name the one you apply by its number (0 if none):\n"
            .. table.concat(dl, "\n")) or "\n\nYou hold no written doctrine: decide by your own judgement (doctrine 0).")
        .. "\n\n" .. A.BattleExamOrderText(st, rec.prep and rec.prep.held)
        .. A.BattleExamPrepText(rec)
        .. "\n\nHOW THE TURN WORKS: a turn is 2 minutes. Each of your ships takes ONE order from its own menu below. ENGAGE fights that"
        .. " contact when within 5 km; ESCORT keeps with the convoy and fights what attacks it; RECON and MOVE go to a grid (4 to 8 figures,"
        .. " e.g. " .. sq .. " 45 60); DEPLOY SATELLITE leaves a satellite where the ship is; WITHDRAW goes to your station. A ship that is shot"
        .. " at turns on whoever shoots it. Marks: the convoy delivered 40, your ships kept 20, the soundness of each turn's orders "
        .. (rec.prep and "30, your preparation 10" or "40") .. ". Pass mark "
        .. s(A.ExamPassMark and A.ExamPassMark() or 60) .. "."
        .. "\n\n" .. A.BattleSitrep(st, (t > 1) and st.log[#st.log] or nil)
        .. "\nCONVOY: " .. (function()
            local cs = {}
            for _, x in ipairs(st.ships) do if x.side == "convoy" then cs[#cs + 1] = x.id .. (x.alive and (x.arrived and " delivered" or (" at " .. A.BattleGrid(sq, x.x, x.y, 6))) or " LOST") end end
            return table.concat(cs, "; ") end)()
        .. "\nYOUR MENU THIS TURN:\n" .. table.concat(menus, "\n")
        .. ((#hist > 0) and ("\nYOUR ORDERS SO FAR: " .. table.concat(hist, " ")) or "\nThis is your first order.")
        .. "\n\nThink in a few short steps, then answer ONLY with JSON: {\"orders\":[{\"ship\":\"Raven 1\",\"verb\":\"<from its menu>\",\"target\":\"<contact,"
        .. " grid, or empty>\"}, ...one per ship...],\"report\":\"<your SALUTE report of the most important contact, with its grid - or 'nothing in radar'>\","
        .. "\"reason\":\"<why, in your own voice, one or two sentences>\",\"expect\":\"<what you expect>\",\"doctrine\":<the number you apply, or 0>}"
end

-- the answer -> { orders = { [ship] = { verb, target } }, given = { "Raven 1 ESCORT", ... }, off = { ... }, why, exp, report, dn }
function A.BattleExamParse(raw, st)
    if type(raw) ~= "string" or raw == "" then return nil, "no answer" end
    local o
    if A.DecodeJsonLoose or A.DecodeJsonObject then local ok, v = pcall(function() return (A.DecodeJsonLoose and A.DecodeJsonLoose(raw)) or (A.DecodeJsonObject and A.DecodeJsonObject(raw)) end); if ok and type(v) == "table" then o = v end end
    if type(o) ~= "table" or type(o.orders) ~= "table" then
        -- a tolerant read (the floor model sometimes wraps or breaks its JSON): each {"ship":..,"verb":..,"target":..} in order
        o = { orders = {} }
        for blk in raw:gmatch("{[^{}]-\"ship\"[^{}]-}") do
            local sh, vb = blk:match('"ship"%s*:%s*"(.-)"'), blk:match('"verb"%s*:%s*"(.-)"')
            if sh and vb then o.orders[#o.orders + 1] = { ship = sh, verb = vb, target = blk:match('"target"%s*:%s*"(.-)"') } end
        end
        for _, k in ipairs({ "report", "reason", "expect" }) do o[k] = raw:match('"' .. k .. '"%s*:%s*"(.-)"') end
        o.doctrine = raw:match('"doctrine"%s*:%s*"?(%d+)')
        if #o.orders == 0 then return nil, "no orders list" end
    end
    local out = { orders = {}, given = {}, off = {} }
    for _, it in ipairs(o.orders) do
        if type(it) == "table" and s(it.ship) ~= "" then
            local ship = A.BattleShip(st, clean(it.ship, 20))
            local od = { verb = clean(it.verb, 24):upper(), target = (s(it.target) ~= "") and clean(it.target, 30) or nil }
            if ship and ship.side == "own" and ship.alive then
                out.given[#out.given + 1] = ship.id .. " " .. od.verb .. (od.target and (" " .. od.target) or "")
                if A.BattleLegal(st, ship, od) then out.orders[ship.id] = od else out.off[#out.off + 1] = ship.id .. " " .. od.verb .. (od.target and (" " .. od.target) or "") end
            end
        end
    end
    if #out.given == 0 then return nil, "no order for any of your ships" end
    out.why, out.exp, out.report = clean(o.reason, 400), clean(o.expect, 240), clean(o.report, 240)
    out.dn = math.max(0, math.floor(tonumber(s(o.doctrine):match("%d+") or "0") or 0))
    return out
end

-- THE EXAMINER, on what they knew before the turn (never the hidden battle). fr 0..1 and a note.
function A.BattleExamJudge(st, od)
    local K = A.BATTLE_K
    local notes, fr = {}, 1
    local orders = (od and od.orders) or {}
    local contacts = A.BattleContacts(st, 6)
    local fresh = {}
    for _, c in ipairs(contacts) do if c.fresh then fresh[#fresh + 1] = c end end
    -- a seen threat that can reach the convoy this turn, with nobody escorting or engaging it
    local cc
    do local x, y, n = 0, 0, 0; for _, v in ipairs(st.ships) do if v.side == "convoy" and v.alive and not v.arrived then x, y, n = x + v.x, y + v.y, n + 1 end end
       if n > 0 then cc = { x = x / n, y = y / n } end end
    local guarded = false
    for _, o in pairs(orders) do if o.verb == "ESCORT" then guarded = true end end
    if cc then
        for _, c in ipairs(fresh) do
            local e = A.BattleShip(st, c.id)
            if e and A.BattleDist(e, cc) <= e.speed * K.turn + K.engage then
                local met = guarded
                for _, o in pairs(orders) do if o.verb == "ENGAGE" and o.target == c.id then met = true end end
                if not met then fr = fr - 0.5; notes[#notes + 1] = c.id .. " could reach the convoy this turn and nobody escorted it or met it"; break end
            end
        end
    end
    -- fighters sent alone against a destroyer
    for id, o in pairs(orders) do
        local me, t = A.BattleShip(st, id), o.verb == "ENGAGE" and A.BattleShip(st, o.target) or nil
        if me and t and me.role == "fighter" and t.role == "destroyer" then fr = fr - 0.25; notes[#notes + 1] = id .. " (a fighter) was sent against a destroyer" end
    end
    -- the whole element away from the convoy while it is still on the road
    if cc then
        local near = 0
        for id, o in pairs(orders) do if o.verb == "ESCORT" then near = near + 1 end end
        if near == 0 and #fresh > 0 then fr = fr - 0.2; notes[#notes + 1] = "nobody stayed with the convoy while contacts were in radar" end
    end
    -- off-menu orders (played as HOLD)
    if od and od.off and #od.off > 0 then fr = fr - 0.15 * #od.off; notes[#notes + 1] = "not on the menu (played as HOLD): " .. table.concat(od.off, ", ") end
    -- the SALUTE report: does it name a contact they could see, at its grid (to 4 figures)?
    if #fresh > 0 and od and od.report ~= "" then
        local hit = false
        for _, c in ipairs(fresh) do
            local four = c.grid:match("^(%a%a) (%d%d)%d (%d%d)%d$")
            local a2, b2 = c.grid:match("^%a%a (%d%d)%d (%d%d)%d$")
            if a2 and od.report:upper():find(a2, 1, true) and od.report:upper():find(b2, 1, true) then hit = true end
        end
        if hit then notes[#notes + 1] = "report named a contact at its grid" else fr = fr - 0.1; notes[#notes + 1] = "report did not give a seen contact's grid" end
    end
    if not od then fr, notes = 0, { "no usable order" } end
    fr = math.max(0, math.min(1, fr))
    return fr, (#notes > 0) and table.concat(notes, "; ") or "sound on what they knew"
end

-- one turn played: the record line for it
function A.BattleExamResolve(rec, od, persona)
    local t = #rec.turns + 1
    local st = A.BattleExamReplay(rec, t - 1)
    local fr, note = A.BattleExamJudge(st, od)
    local ev = A.BattleTurn(st, od and od.orders or {})
    local tr = { kind = "battle", orders = od and od.orders or {}, given = od and od.given or {}, off = od and od.off or {},
                 why = od and od.why or "", exp = od and od.exp or "", report = od and od.report or "", fr = fr, note = note,
                 lost = {}, applied = ev.applied, arrived = ev.arrived, convoyAlive = ev.convoyAlive }
    for _, l in ipairs(ev.lost or {}) do tr.lost[#tr.lost + 1] = l.id .. " at " .. l.grid end
    local dd = od and persona and persona.docs and persona.docs[tonumber(od.dn) or 0]
    if dd then tr.doc, tr.docFrom = dd.t, dd.from end
    rec.turns[t] = tr
    return tr, st.over
end

function A.BattleExamMarks(rec, mark)
    mark = tonumber(mark) or (A.ExamPassMark and A.ExamPassMark()) or 60
    local st = A.BattleExamReplay(rec, #(rec.turns or {}))
    local res = A.BattleResult(st)
    local m = ({ [2] = 40, [1] = 25 })[res.delivered] or 0
    local a = ({ [3] = 20, [2] = 12, [1] = 5 })[res.own] or 0
    local sum = 0
    for _, tr in ipairs(rec.turns or {}) do sum = sum + (tonumber(tr.fr) or 0) end
    local pm = A.BattleExamPrepMarks(rec)
    local d = math.floor(sum * (pm and 30 or 40) / A.BATTLE_K.turns + 0.5)
    local total = m + a + d + (pm and pm.total or 0)
    return { m = m, a = a, d = d, prep = pm and pm.total or nil, prepAsked = pm and pm.asked or nil, prepPlan = pm and pm.plan or nil,
             total = total, pass = res.delivered >= 1 and total >= mark, mark = mark,
             delivered = res.delivered, convoy = res.convoy, own = res.own, ownMax = res.ownMax, lost = res.delivered == 0, kind = "battle" }
end

function A.BattleExamTurnText(tr, t)
    if type(tr) ~= "table" then return "T" .. t .. " no record." end
    local out = "T" .. t .. " " .. ((#(tr.given or {}) > 0) and table.concat(tr.given, "; ") or "NO ORDERS")
    local what = {}
    if #(tr.off or {}) > 0 then what[#what + 1] = "off the menu, played as HOLD: " .. table.concat(tr.off, ", ") end
    if #(tr.lost or {}) > 0 then what[#what + 1] = "lost: " .. table.concat(tr.lost, ", ") end
    if (tonumber(tr.arrived) or 0) > 0 then what[#what + 1] = tostring(tr.arrived) .. " freighter(s) delivered" end
    return out .. " - " .. ((#what > 0) and table.concat(what, "; ") or "no loss") .. "."
end

function A.BattleExamVerdict(sc)
    local conv = (sc.delivered == 0) and "the convoy was lost" or (sc.delivered .. " of " .. sc.convoy .. " freighters delivered")
    local kept = sc.own .. " of " .. sc.ownMax .. " of their ships kept"
    return conv, kept
end

-- the officer's memory of it: SHORT (Ken 2026-11-07: the turn-by-turn orders made their memory panel a wall of text and filled every later
-- prompt). The result and the first loss; the whole exam stays in the school's record, where the transcript reads it.
function A.BattleExamMemory(rec)
    local sc = rec.score or A.BattleExamMarks(rec)
    local conv, kept = A.BattleExamVerdict(sc)
    local st = A.BattleNew(rec.es)
    local first
    for i, tr in ipairs(rec.turns or {}) do if not first and #(tr.lost or {}) > 0 then first = "on turn " .. i .. " I lost " .. tostring(tr.lost[1]):gsub(" at .*$", "") end end
    return "I sat the battle exam at the fleet school - a simulation, not a real fight: a convoy to escort against " .. ((st.faction == "xenon") and "Xenon" or "pirates")
        .. ". " .. conv:gsub("^%l", string.upper) .. ", " .. kept .. ", " .. tostring(sc.total) .. " of 100 - " .. (sc.pass and "passed" or "failed")
        .. (first and ("; " .. first) or "") .. "."
end

-- ---------------------------------------------------------------- THE TRANSCRIPT (Ken 2026-11-07: "I want to be able to review what the
-- set of orders were given to the officer in their course, and their decisions as they made them. Without any weird symbology. Just the
-- orders, their response, and the officer being tested's execution plan.") Pure: plain words, no abbreviations, no map symbols.
-- -> { { h = heading, lines = { text, ... } }, ... }
local VERB_WORDS = { HOLD = "holds position", ESCORT = "escorts the convoy", DEPLOY = "deploys its satellite", WITHDRAW = "falls back to your station" }
local function orderWords(ship, od)
    local v = s(od and od.verb):upper()
    local tgt = s(od and od.target)
    if v == "ENGAGE" then return ship .. " attacks " .. tgt end
    if v == "RECON" then return ship .. " scouts toward grid " .. tgt end
    if v == "MOVE" then return ship .. " moves to grid " .. tgt end
    if v == "DEPLOY SATELLITE" then return ship .. " " .. VERB_WORDS.DEPLOY end
    if VERB_WORDS[v] then return ship .. " " .. VERB_WORDS[v] end
    return ship .. " " .. v:lower()
end
A.BattleExamOrderWords = orderWords

function A.BattleExamTranscript(rec)
    local out = {}
    local st0 = A.BattleNew(rec.es)
    local held = rec.prep and rec.prep.held or nil
    local order = A.BattleExamOrderText(st0, held):gsub("^YOUR ORDERS %(SMESC%), from your squadron commander:\n", "")
    local ol = {}
    for line in (order .. "\n"):gmatch("(.-)\n") do if line ~= "" then ol[#ol + 1] = line end end
    out[#out + 1] = { h = "THE ORDER, AS THEIR SQUADRON COMMANDER GAVE IT", lines = ol }
    local p = rec.prep
    if rec.compact then   -- an older exam kept short to fit the record (aic_exam.lua ExamCompact): said plainly, nothing made up
        local asked = type(p) == "table" and tonumber(p.asked) or 0
        out[#out + 1] = { h = "THEIR QUESTIONS AND THEIR PLAN", lines = { "No longer on file - only each officer's latest exams keep the full record."
            .. ((asked > 0) and (" They asked " .. asked .. " question(s).") or "") } }
        out[#out + 1] = { h = "THE TURNS", lines = { "The turn-by-turn record is no longer kept. " .. s(rec.nT or 0) .. " turn(s) were fought." } }
    elseif type(p) == "table" then
        local ql = {}
        if type(p.qs) == "table" and #p.qs > 0 then
            for _, qa in ipairs(p.qs) do ql[#ql + 1] = "They asked: \"" .. s(qa.q) .. "\""; ql[#ql + 1] = "Their commander answered: " .. s(qa.a) end
        else
            ql[1] = (p.stage == "questions") and "They have not answered yet." or "They asked nothing and went in with the order as given."
        end
        out[#out + 1] = { h = "THEIR QUESTIONS", lines = ql }
        local pl = {}
        if type(p.plan) == "table" then
            pl[#pl + 1] = "Phase 1: " .. s(p.plan.p1)
            pl[#pl + 1] = "Phase 2: " .. s(p.plan.p2)
            pl[#pl + 1] = "Phase 3: " .. s(p.plan.p3)
            pl[#pl + 1] = "Consolidation: " .. s(p.plan.cons)
            if s(p.plan.risk) ~= "" then pl[#pl + 1] = "The main risk, as they saw it: " .. s(p.plan.risk) end
        else
            pl[1] = (p.stage == "done") and "They gave no plan." or "Not written yet."
        end
        out[#out + 1] = { h = "THEIR PLAN", lines = pl }
    end
    for t, tr in ipairs(rec.turns or {}) do
        local before = A.BattleExamReplay(rec, t - 1)
        local seen = {}
        for _, c in ipairs(A.BattleContacts(before, 4)) do
            seen[#seen + 1] = c.fresh and (c.what .. " (" .. c.id .. ") at grid " .. c.grid) or (c.what .. " (" .. c.id .. ") last seen at grid " .. c.grid .. ", " .. c.age .. " turn(s) before")
        end
        local lines = { "What their ships could see: " .. ((#seen > 0) and table.concat(seen, "; ") or "nothing in radar") .. "." }
        local ow = {}
        for _, x in ipairs(before.ships) do
            if x.side == "own" and x.alive then
                local od = type(tr.orders) == "table" and tr.orders[x.id] or nil
                ow[#ow + 1] = od and orderWords(x.id, od) or (x.id .. " holds position (no order it could carry out)")
            end
        end
        lines[#lines + 1] = "Their orders: " .. table.concat(ow, "; ") .. "."
        if #(tr.off or {}) > 0 then lines[#lines + 1] = "They also gave orders their ships could not carry out (held instead): " .. table.concat(tr.off, ", ") .. "." end
        if s(tr.why) ~= "" then lines[#lines + 1] = "Why, in their words: \"" .. s(tr.why) .. "\"" end
        if s(tr.report) ~= "" then lines[#lines + 1] = "Their report up the chain: \"" .. s(tr.report) .. "\"" end
        local what = {}
        for _, l in ipairs(tr.lost or {}) do what[#what + 1] = "lost " .. l end
        if (tonumber(tr.arrived) or 0) > 0 then what[#what + 1] = tostring(tr.arrived) .. " freighter(s) reached the highway" end
        lines[#lines + 1] = "What happened: " .. ((#what > 0) and table.concat(what, "; ") or "no losses") .. "."
        if s(tr.note) ~= "" then lines[#lines + 1] = "The examiner: " .. s(tr.note) .. "." end
        out[#out + 1] = { h = "TURN " .. t .. " (two minutes of battle)", lines = lines }
    end
    if rec.state == "done" then
        local sc = rec.score or A.BattleExamMarks(rec)
        local conv, kept = A.BattleExamVerdict(sc)
        out[#out + 1] = { h = "THE RESULT", lines = { (sc.pass and "Passed" or "Failed") .. " with " .. s(sc.total) .. " of 100 (pass mark " .. s(sc.mark) .. "): "
            .. conv .. ", " .. kept .. "." } }
    end
    return out
end

log("aic_exam_battle.lua loaded")
