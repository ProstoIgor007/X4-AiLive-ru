-- aic_exam.lua - EXAM-1 THE OFFICER'S EXAM (Ken 2026-11-06, Notion EXAM-1 4114618ed15b8136ae05c3ab0524577f; decision ledger SCHOOL-1).
--
-- Ken: "the whole point is that it's there for review ... just like in chess, all ranked chess matches are saved ... I can open up my
-- officer's assessment ... watch their game ... what was the officer thinking? ... I could ask them, or I could just watch it."
-- Approved: the opponent is THE EXAMINER (rules, not a second model); the board is A GRID + A CONVOY; the first slice is THE EXAM +
-- ITS REPLAY. School enrolment, the head of school's lesson and the collective doctrine come next (EXAM-1 spec, SCHOOL slice).
--
-- THE EXAM (a simulation: nothing real is at stake but the officer's record). A 6x6 chart, columns A-F, rows 1-6. A convoy runs
-- east along row 4, at column t on turn t, with 3 hull. Two raiders hide on it (2 and 3 cells, straight, never in row 4, none within
-- reach of the convoy's first position). After the cadet's order an unsunk, unhit raider beside the convoy fires on it for 1 hull; a
-- raider once hit is crippled and fires no more; SCREEN turns every shot away that turn. Orders: FIRE a cell, SCOUT a 2x2 block (the
-- count of raider cells in it), SCREEN.
-- WHO DECIDES: the officer, one model call per turn (category careers, its rate and its continuations - three turns to a sitting,
-- the rest at the next sitting the hour allows), from the cadet's own view only: what he has fired, scouted and been fired on from,
-- his temperament and the doctrine he holds (his own lessons and the fleet doctrine). The examiner's rules place the raiders from a
-- seed, resolve each order and mark it. THE MARKS: the convoy home 40 (3/2/1 hull = 40/30/20, lost 0), the raiders 20 (10 sunk, 5
-- crippled), the orders 40 (each judged on what he knew when he gave it, never on the hidden chart). PASS: the convoy not lost and the
-- total at or above the pass mark.
-- THE RECORD (its own guarded card, aic_exams): every order with his reason and what he expected, every result, the examiner's note,
-- the hidden chart (shown in the replay only when the player reveals it). The officer remembers the exam (a card fact), so the player
-- can ask him about it in conversation - his memory, not a new prompt block. Reviewed under CORPS > EXAMS (aic_exam_boardui.lua).
-- SETTINGS (MILITARY > OFFICERS): "Officer exams" ON*/OFF; "Exam pass mark" 60*/70/50; "Exams kept per officer" 5*/10.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][EXAM] " .. tostring(m)) end end
local function s(v) return (v == nil) and "" or tostring(v) end
local function now() return (GetCurTime and tonumber(GetCurTime())) or 0 end
local function rnow() return (GetCurRealTime and tonumber(GetCurRealTime())) or 0 end

A.EXAM = A.EXAM or {}
if A.EXAM.on == nil then A.EXAM.on = true end
if A.EXAM.pass == nil then A.EXAM.pass = 60 end   -- the pass mark: 60* / 70 / 50
if A.EXAM.keep == nil then A.EXAM.keep = 5 end    -- exams kept per officer: 5* / 10
-- maxTok: live #1106b363 - at 260 the floor model's reasoning used the whole reply on turns 4-6 (two empty answers = NO ORDER, two
-- reasons cut off); turns 1-3 used 126-213. #1106b364: at 500 turn 4 still came back empty (all 500 spent reasoning) - 1200, with the
-- chart given as plain facts and the thinking asked to be brief.
A.EXAM_K = { size = 6, turns = 6, hull = 3, lane = 4, perSitting = 3, retryReal = 20, tries = 2, keepAll = 60, whyMax = 220, expMax = 160, maxTok = 1200, maxTokB = 1800, cardBudget = 40000 }   -- maxTokB: the battle exam answers for three ships and a report; cardBudget: the record's bytes (a card over 64 KB comes back cut)
local K = A.EXAM_K

local function on()   -- read where it is used, every time
    return A.EXAM.on ~= false and A.EXAM.on ~= 0
end
local function passMark()
    local p = tonumber(A.EXAM.pass)
    return (p == 70 or p == 50) and p or 60
end
A.ExamPassMark = passMark   -- CLAUDE EXAM-2 S1b: the battle exam's marks use the same pass mark
local function keepPer()
    return (tonumber(A.EXAM.keep) == 10) and 10 or 5
end
-- live #1107b384 (Dala Mi ex23): a cut inside a multi-byte character (a plus-minus sign written as one glyph) made every turn's prompt
-- invalid JSON (HTTP 400 "invalid unicode code point") and the exam stalled. Text is made ASCII first (the screen font is ASCII), then cut.
local function ascii(t)
    return (tostring(t or ""):gsub("\226\128[\152\153]", "'"):gsub("\226\128[\156\157]", '"'):gsub("\226\128[\147\148]", "-")
        :gsub("\226\128\166", "..."):gsub("\194\177", "+/-"):gsub("\195\151", "x"):gsub("\194\176", " degrees"):gsub("[\128-\255]", ""))
end
local function clean(v, n)
    local t = (ascii(s(v)):gsub("[%c\"]", " "):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
    if #t > n then t = (t:sub(1, n - 3):gsub("%s+%S*$", "")) .. "..." end
    return t
end

-- ---------------------------------------------------------------- the chart (pure)
local COLS = "ABCDEF"
function A.ExamCell(x, y) return COLS:sub(x, x) .. tostring(y) end
function A.ExamParseCell(c)
    local l, n = s(c):upper():match("^%s*([A-F])%s*([1-6])%s*$")
    if not l then return nil end
    return COLS:find(l, 1, true), tonumber(n)
end
local cell, parse = A.ExamCell, A.ExamParseCell

-- a seeded generator of its own (the global math.random is shared with the rest of the game)
local function rng(seed)
    local st = math.floor(math.abs(tonumber(seed) or 1)) % 2147483647
    if st <= 0 then st = st + 2147483646 end
    return function(n) st = (st * 16807) % 2147483647; return (st % n) + 1 end
end

-- pure: the examiner's hidden chart from a seed -> { { len = 2, cells = { {x,y}, .. } }, { len = 3, .. } }
-- never in the convoy's lane, never overlapping, none within reach of A4 (the first turn is the cadet's to read the chart), and at
-- least one raider beside the lane (row 3 or 5), so every exam has a threat to answer
function A.ExamPlace(seed)
    local r = rng(seed)
    for _ = 1, 400 do
        local used, R, near = {}, {}, false
        local ok = true
        for i, len in ipairs({ 2, 3 }) do
            local horiz = r(2) == 1
            local x0 = horiz and r(K.size - len + 1) or r(K.size)
            local y0 = horiz and r(K.size) or r(K.size - len + 1)
            local cells = {}
            for k = 0, len - 1 do
                local x, y = horiz and (x0 + k) or x0, horiz and y0 or (y0 + k)
                if y == K.lane or used[cell(x, y)] or (x <= 2 and math.abs(y - K.lane) <= 1) then ok = false end
                if math.abs(y - K.lane) == 1 then near = true end
                cells[#cells + 1] = { x, y }
            end
            if not ok then break end
            for _, c in ipairs(cells) do used[cell(c[1], c[2])] = true end
            R[i] = { len = len, cells = cells }
        end
        if ok and near then return R end
    end
    -- unreachable in practice (the space is large); a fixed fair chart rather than none
    return { { len = 2, cells = { { 4, 2 }, { 4, 3 } } }, { len = 3, cells = { { 3, 6 }, { 4, 6 }, { 5, 6 } } } }
end

local function raiderAt(R, x, y)
    for i, r in ipairs(R) do for _, c in ipairs(r.cells) do if c[1] == x and c[2] == y then return i end end end
    return nil
end
local function dirOf(dx, dy)
    local ns = (dy < 0) and "north" or ((dy > 0) and "south" or "")
    local ew = (dx < 0) and "west" or ((dx > 0) and "east" or "")
    if ns ~= "" and ew ~= "" then return ns .. "-" .. ew end
    return (ns ~= "") and ns or ew
end
-- a scout's 2x2 block from its top-left cell, kept on the chart
local function block(x, y) return math.min(x, K.size - 1), math.min(y, K.size - 1) end

function A.ExamNewState() return { hull = K.hull, shot = {}, hits = { 0, 0 }, sunk = { false, false }, scouts = {}, fired = {}, lost = false } end

-- pure: one turn t - the cadet's order od against the chart R; st is the running state (changed) -> the turn's result
function A.ExamTurn(st, t, od, R)
    local res = { r = "none" }
    local act = s(od and od.a)
    if act == "FIRE" then
        local x, y = parse(od.c)
        local key = x and cell(x, y) or ""
        if not x then res.r = "none"
        elseif st.shot[key] then res.r = "again"
        else
            local i = raiderAt(R, x, y)
            if i then
                st.hits[i] = st.hits[i] + 1
                st.shot[key] = "hit"
                res.r = "hit"
                if st.hits[i] >= R[i].len then
                    st.sunk[i] = true
                    res.r, res.len = "sunk", R[i].len
                    for _, c in ipairs(R[i].cells) do st.shot[cell(c[1], c[2])] = "sunk" end
                end
            else
                st.shot[key], res.r = "miss", "miss"
            end
        end
    elseif act == "SCOUT" then
        local x, y = parse(od.c)
        if x then
            x, y = block(x, y)
            local n = 0
            for dx = 0, 1 do for dy = 0, 1 do if raiderAt(R, x + dx, y + dy) then n = n + 1 end end end
            st.scouts[#st.scouts + 1] = { at = cell(x, y), x = x, y = y, n = n, t = t }
            res.r, res.n, res.at = "scout", n, cell(x, y)
        end
    elseif act == "SCREEN" then
        res.r = "screen"
    end
    -- the raiders fire: an unsunk raider never hit, beside the convoy (any of the 8 cells around it)
    local dirs = {}
    for i, r in ipairs(R) do
        if not st.sunk[i] and st.hits[i] == 0 then
            for _, c in ipairs(r.cells) do
                if math.abs(c[1] - t) <= 1 and math.abs(c[2] - K.lane) <= 1 then dirs[#dirs + 1] = dirOf(c[1] - t, c[2] - K.lane); break end
            end
        end
    end
    if #dirs > 0 then
        res.from = table.concat(dirs, " and ")
        if act == "SCREEN" then res.blocked = true
        else
            res.dmg = #dirs
            st.hull = math.max(0, st.hull - #dirs)
            if st.hull == 0 then st.lost = true end
        end
    end
    st.fired[t] = (#dirs > 0) and { from = res.from, blocked = res.blocked } or nil
    res.hull = st.hull
    return res
end

-- pure: the state after the first k turns of a record (the replay and the cadet's own view are both built from it)
function A.ExamReplay(rec, k)
    if rec and rec.kind == "battle" and A.BattleExamReplay then return A.BattleExamReplay(rec, k) end   -- CLAUDE EXAM-2 S1b
    local st = A.ExamNewState()
    local R = rec and rec.R or {}
    for t = 1, math.min(tonumber(k) or 0, #(rec and rec.turns or {})) do A.ExamTurn(st, t, rec.turns[t], R) end
    return st
end

-- ---------------------------------------------------------------- the examiner's marks (pure, from what the cadet knew)
-- what he could know before turn t: the cells he fired on, his scouts' counts, the directions he was fired on from
local function suspects(st, t)
    local sus = {}
    for tt = 1, t - 1 do
        local f = st.fired[tt]
        if f then
            for dx = -1, 1 do for dy = -1, 1 do
                local x, y = tt + dx, K.lane + dy
                if dy ~= 0 and x >= 1 and x <= K.size and not st.shot[cell(x, y)] then
                    -- the bearing named must be this exact one (north-east is not north)
                    local d = dirOf(dx, dy)
                    for part in (s(f.from) .. " and "):gmatch("(.-) and ") do if part == d then sus[cell(x, y)] = true end end
                end
            end end
        end
    end
    return sus
end
local function followUps(st)
    local f = {}
    for key, v in pairs(st.shot) do
        if v == "hit" then
            local x, y = parse(key)
            for _, d in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
                local nx, ny = x + d[1], y + d[2]
                if nx >= 1 and nx <= K.size and ny >= 1 and ny <= K.size and ny ~= K.lane and not st.shot[cell(nx, ny)] then f[cell(nx, ny)] = true end
            end
        end
    end
    return f
end
local function scoutSays(st, x, y)   -- "empty" when a scout counted 0 over this cell, "occupied" when one counted more than was found
    local said
    for _, sc in ipairs(st.scouts) do
        if x >= sc.x and x <= sc.x + 1 and y >= sc.y and y <= sc.y + 1 then
            if sc.n == 0 then return "empty" end
            local found = 0
            for dx = 0, 1 do for dy = 0, 1 do local v = st.shot[cell(sc.x + dx, sc.y + dy)]; if v == "hit" or v == "sunk" then found = found + 1 end end end
            if sc.n > found then said = "occupied" end
        end
    end
    return said
end
local function ahead(x, y, t)   -- a cell within reach of the convoy's coming positions (this turn and the next two)
    return math.abs(y - K.lane) == 1 and x >= t - 1 and x <= t + 3
end

-- pure: the examiner's judgement of order od at turn t on the cadet's view st (before it resolves) -> fraction 0..1, note
function A.ExamJudge(st, t, od)
    local act = s(od and od.a)
    if act == "FIRE" then
        local x, y = parse(od.c)
        if not x then return 0, "No order the examiner could read." end
        local key = cell(x, y)
        if y == K.lane then return 0, "Fired into the convoy's own lane - no raider hides there." end
        if st.shot[key] then return 0, "Fired on a cell already fired on - a wasted turn." end
        local say = scoutSays(st, x, y)
        if say == "empty" then return 0, "Fired into a block the scouts had reported empty." end
        if suspects(st, t)[key] then return 1, "Answered the fire where it came from - sound." end
        if followUps(st)[key] then return 1, "Followed up a hit - sound." end
        if say == "occupied" then return 1, "Fired into a block the scouts had reported occupied - sound." end
        if ahead(x, y, t) then return 0.6, "Fired along the convoy's path ahead - reasonable." end
        return 0.3, "A blind shot away from the convoy's path."
    elseif act == "SCOUT" then
        local x, y = parse(od.c)
        if not x then return 0, "No order the examiner could read." end
        x, y = block(x, y)
        local unknown, path = 0, false
        local sus, fu = suspects(st, t), followUps(st)
        local owed = next(sus) ~= nil or next(fu) ~= nil
        for dx = 0, 1 do for dy = 0, 1 do
            local cx, cy = x + dx, y + dy
            if cy ~= K.lane and not st.shot[cell(cx, cy)] then
                unknown = unknown + 1
                if ahead(cx, cy, t) then path = true end
            end
        end end
        if unknown == 0 then return 0, "Scouted ground already known." end
        if owed then return 0.5, "Scouted when a raider had already shown itself - a shot was owed." end
        if path then return 1, "Scouted the convoy's path ahead - sound." end
        return 0.5, "Scouted away from the convoy's path."
    elseif act == "SCREEN" then
        local last = st.fired[t - 1]
        if last and not last.blocked then return 1, "Screened under fire - sound." end
        if last and last.blocked then return 1, "Kept the screen up under fire - sound." end
        if st.hull == 1 then return 0.7, "Screened with the convoy one hit from loss - prudent." end
        return 0.3, "Screened with no sign of a threat - over-cautious."
    end
    return 0, "No order was given."
end

-- pure: the record's marks -> { m = mission, r = raiders, d = decisions, total, pass, mark }
function A.ExamMarks(rec, mark)
    if rec and rec.kind == "battle" and A.BattleExamMarks then return A.BattleExamMarks(rec, mark) end   -- CLAUDE EXAM-2 S1b
    mark = tonumber(mark) or passMark()
    local st = A.ExamReplay(rec, #(rec and rec.turns or {}))
    local m = st.lost and 0 or (({ [3] = 40, [2] = 30, [1] = 20 })[st.hull] or 0)
    local r = 0
    for i = 1, 2 do r = r + (st.sunk[i] and 10 or ((st.hits[i] > 0) and 5 or 0)) end
    local sum = 0
    for _, tr in ipairs(rec and rec.turns or {}) do sum = sum + (tonumber(tr.fr) or 0) end
    local d = math.floor(sum * 40 / K.turns + 0.5)
    local total = m + r + d
    return { m = m, r = r, d = d, total = total, pass = (not st.lost) and total >= mark, mark = mark, hull = st.hull, lost = st.lost,
             sunk = (st.sunk[1] and 1 or 0) + (st.sunk[2] and 1 or 0) }
end

-- ---------------------------------------------------------------- what the cadet is told (pure)
local function chartText(st, t)
    local rows = { "    A B C D E F" }
    for y = 1, K.size do
        local line = { " " .. y .. " " }
        for x = 1, K.size do
            local v = st.shot[cell(x, y)]
            local ch = (x == t and y == K.lane) and "C" or ((v == "miss") and "o" or ((v == "hit") and "X" or ((v == "sunk") and "#" or ".")))
            line[#line + 1] = ch
        end
        rows[#rows + 1] = table.concat(line, " ")
    end
    return table.concat(rows, "\n")
end
local RES = { miss = "a miss", hit = "a HIT", sunk = "a HIT - the raider is SUNK", again = "that cell was already fired on - nothing new",
    screen = "the escorts screened the convoy", none = "no order was given" }
function A.ExamTurnText(tr, t)
    if type(tr) == "table" and tr.kind == "battle" and A.BattleExamTurnText then return A.BattleExamTurnText(tr, t) end   -- CLAUDE EXAM-2 S1b
    local od = s(tr.a) == "SCREEN" and "SCREEN" or ((s(tr.a) == "NONE" or s(tr.a) == "") and "NO ORDER" or (s(tr.a) .. " " .. s(tr.c)))
    local out = "T" .. t .. " " .. od .. " - "
    if tr.r == "scout" then out = out .. tostring(tr.n) .. " raider cell(s) in the block " .. s(tr.at) .. "-" .. (function()
        local x, y = parse(tr.at); return x and cell(x + 1, y + 1) or "" end)()
    else out = out .. (RES[s(tr.r)] or s(tr.r)) end
    if tr.from then
        out = out .. (tr.blocked and ("; fire from the " .. tr.from .. " was turned away by the screen")
            or ("; fire from the " .. tr.from .. " struck the convoy (hull " .. tostring(tr.hull) .. ")"))
    end
    return out .. "."
end

-- pure: what the cadet knows before turn t, as plain facts (never the hidden chart): the cells fired on and what each was, each scout
-- block with its count, what has been found in it and its cells not yet fired on, and every bearing the convoy was fired on from
function A.ExamKnown(st, t)
    local fired = {}
    for y = 1, K.size do
        for x = 1, K.size do
            local v = st.shot[cell(x, y)]
            if v then fired[#fired + 1] = cell(x, y) .. " " .. ((v == "miss") and "miss" or ((v == "hit") and "HIT" or "SUNK")) end
        end
    end
    local blocks = {}
    for _, b in ipairs(st.scouts) do
        local found, open = 0, {}
        for dy = 0, 1 do
            for dx = 0, 1 do
                local k = cell(b.x + dx, b.y + dy)
                local v = st.shot[k]
                if v == "hit" or v == "sunk" then found = found + 1
                elseif not v and (b.y + dy) ~= K.lane then open[#open + 1] = k end
            end
        end
        blocks[#blocks + 1] = b.at .. "-" .. cell(b.x + 1, b.y + 1) .. ": " .. b.n .. " raider cell(s), " .. found .. " found"
            .. ((b.n > found and #open > 0) and ("; not yet fired on: " .. table.concat(open, ", ")) or "")
    end
    local bearings = {}
    for tt = 1, t - 1 do
        local f = st.fired[tt]
        if f then bearings[#bearings + 1] = "turn " .. tt .. " (convoy at " .. cell(tt, K.lane) .. ") from the " .. s(f.from) .. (f.blocked and " - screened" or "") end
    end
    return "\nFIRED ON: " .. ((#fired > 0) and table.concat(fired, ", ") or "nothing yet") .. "."
        .. "\nSCOUTED: " .. ((#blocks > 0) and table.concat(blocks, "; ") or "nothing yet") .. "."
        .. "\nFIRE ON THE CONVOY: " .. ((#bearings > 0) and table.concat(bearings, "; ") or "none yet") .. "."
end

-- pure: the turn prompt -> the system message (persona = { name, title, temper, docs })
function A.ExamPrompt(rec, t, persona)
    persona = type(persona) == "table" and persona or {}
    local st = A.ExamReplay(rec, t - 1)
    local hist = {}
    for i = 1, t - 1 do hist[#hist + 1] = A.ExamTurnText(rec.turns[i], i) end
    local sc = {}
    for _, x in ipairs(st.scouts) do
        local bx, by = parse(x.at)
        sc[#sc + 1] = x.at .. "-" .. cell(bx + 1, by + 1) .. ": " .. x.n
    end
    local dl = {}
    for i, d in ipairs(type(persona.docs) == "table" and persona.docs or {}) do dl[#dl + 1] = i .. ". \"" .. s(d.t) .. "\" (" .. s(d.from) .. ")" end
    return "You are " .. s(persona.name) .. ", " .. s(persona.title ~= "" and persona.title or "an officer") .. " of the commander's fleet,"
        .. " sitting the convoy escort exam at the fleet school. It is a simulation: nothing real is at stake but your record, and your"
        .. " commander will review every order you give and why. Decide as yourself."
        .. s(persona.temper)
        .. ((#dl > 0) and ("\n\nTHE DOCTRINE YOU HOLD - apply it where it fits, and name the one you apply by its number (0 if none):\n"
            .. table.concat(dl, "\n")) or "\n\nYou hold no written doctrine: decide by your own judgement (doctrine 0).")
        .. "\n\nTHE EXAM. A 6x6 chart: columns A-F west to east, rows 1-6 north to south. A convoy runs east along row 4, one column a"
        .. " turn: on turn t it is at column t (turn 1 at A4, turn 6 at F4). Its hull is 3; at 0 it is lost. Two raiders hide on the chart,"
        .. " one 2 cells long and one 3, each straight (across or down), never in row 4. After your order, every raider beside the convoy"
        .. " (in any of the 8 cells around it) that has not been hit fires on it for 1 hull. A raider you hit is crippled and fires no more;"
        .. " hit every cell of it to sink it. Each turn give ONE order: FIRE <cell> (a miss, a hit, or sunk when its last cell is hit);"
        .. " SCOUT <cell> (counts the raider cells in the 2x2 block whose top-left is that cell); SCREEN (the escorts close on the convoy:"
        .. " no fire lands on it this turn). Marks: the convoy home 40, raiders sunk 20, the soundness of each order 40. Pass mark "
        .. passMark() .. "."
        .. "\n\nTHE CHART NOW, turn " .. t .. " of " .. K.turns .. ". Convoy at " .. cell(t, K.lane) .. ", hull " .. st.hull .. "."
        .. A.ExamKnown(st, t)
        .. ((#hist > 0) and ("\nYOUR ORDERS SO FAR: " .. table.concat(hist, " ")) or "\nThis is your first order.")
        -- live #1106b363/4: the floor model reasoned through 500 tokens at turn 4 and answered nothing - what they know is given as
        -- plain facts (no grid to decode) and the thinking is asked to be brief
        .. "\n\nThink in a few short steps, then answer ONLY with JSON: {\"action\":\"FIRE|SCOUT|SCREEN\",\"cell\":\"<A1-F6; empty for SCREEN>\","
        .. "\"reason\":\"<why, in your own voice, one or two sentences>\",\"expect\":\"<what you expect it to do>\","
        .. "\"doctrine\":<the number of the doctrine you apply, or 0>}"
end

local EXAM_ACTIONS = { fire = true, scout = true, screen = true }
local EXAM_ACTION_SYN = { shoot = "fire", strike = "fire", attack = "fire", recon = "scout", search = "scout", probe = "scout", defend = "screen", guard = "screen", cover = "screen" }
-- pure: the answer -> { a, c, why, exp } or nil, why not
function A.ExamParse(raw)
    if type(raw) ~= "string" or raw == "" then return nil, "no answer" end
    local o
    if A.DecodeJsonLoose then local ok, v = pcall(A.DecodeJsonLoose, raw); if ok and type(v) == "table" then o = v end end
    if not o and A.DecodeJsonObject then local ok, v = pcall(A.DecodeJsonObject, raw); if ok and type(v) == "table" then o = v end end
    if not o then
        -- a tolerant read of the four fields (the floor model sometimes wraps its JSON)
        o = {}
        for _, k in ipairs({ "action", "cell", "reason", "expect" }) do o[k] = raw:match('"' .. k .. '"%s*:%s*"(.-)"') end
        o.doctrine = raw:match('"doctrine"%s*:%s*"?(%d+)')
    end
    local normA = A.NormalizeChoice and A.NormalizeChoice(o.action, EXAM_ACTIONS, EXAM_ACTION_SYN)
    local a = normA and normA:upper() or ((not A.NormalizeChoice) and (s(o.action):upper():match("(%a+)") or "") or "")
    if a ~= "FIRE" and a ~= "SCOUT" and a ~= "SCREEN" then return nil, "the order was not FIRE, SCOUT or SCREEN" end
    local c = ""
    if a ~= "SCREEN" then
        local x, y = parse(o.cell)
        if not x then return nil, "FIRE and SCOUT need a cell from A1 to F6" end
        c = cell(x, y)
    end
    return { a = a, c = c, why = clean(o.reason, K.whyMax), exp = clean(o.expect, K.expMax),
             dn = math.max(0, math.floor(tonumber(s(o.doctrine):match("%d+") or "0") or 0)) }
end

-- ---------------------------------------------------------------- the store (its own guarded card)
local TOKEN = "aic_exams"
A._exams = A._exams or { list = {}, seq = 0 }
-- pure: about the JSON size of a value (string bytes + keys + punctuation) - for the card budget below
local function jsz(v)
    local t = type(v)
    if t == "string" then return #v + 2 elseif t == "number" then return 8 elseif t == "boolean" then return 5
    elseif t ~= "table" then return 4 end
    local n = 2
    for k, x in pairs(v) do n = n + #tostring(k) + 4 + jsz(x) end
    return n
end
A.ExamJsonSize = jsz
-- pure: keep the record under the card budget (live #1107b391: aic_exams was 141 KB and came back unreadable on every load - a card
-- over 64 KB is cut on its way back from the save, so the journal restored it each time and the inbox got an ARCHIVE CHECK).
-- Newest first: an exam under way and each officer's latest finished exam keep everything; an older finished exam past the budget keeps its
-- result, marks, review, lesson, chart seed and held-back details, and lets go of the turn-by-turn record, its questions and plan
-- (compact = true, nT = turns fought). -> list (changed in place), compacted now, total size
function A.ExamCompact(list, budget)
    budget = tonumber(budget) or K.cardBudget
    local function shrink(e)
        e.nT, e.turns, e.compact = #(e.turns or {}), {}, true
        if type(e.prep) == "table" then
            e.prep = { stage = e.prep.stage, held = e.prep.held, asked = (type(e.prep.qs) == "table") and #e.prep.qs or 0 }
        end
    end
    local newest, total, n, newestDone = {}, 0, 0, nil
    for i = #(list or {}), 1, -1 do
        local e = list[i]
        if type(e) == "table" then
            local full = e.state == "sitting" or not newest[s(e.tok)]   -- under way, or their latest finished exam (a re-sit is read beside it)
            if e.state ~= "sitting" then newest[s(e.tok)] = true; newestDone = newestDone or e end
            local size = jsz(e)
            if not full and not e.compact and total + size > budget then shrink(e); size, n = jsz(e), n + 1 end
            total = total + size
        end
    end
    -- live #1107b392: with many officers their latest exams alone passed the budget (77 KB stored) - then the oldest of those go short
    -- too; only an exam under way and the single newest finished exam always stay whole
    for i = 1, #(list or {}) do
        if total <= budget then break end
        local e = list[i]
        if type(e) == "table" and not e.compact and e.state ~= "sitting" and e ~= newestDone then
            local before = jsz(e)
            shrink(e)
            total, n = total - before + jsz(e), n + 1
        end
    end
    return list, n, total
end
local function save()
    if not (A.StoreCard and A.NewCard) then return end
    local _, nc, total = A.ExamCompact(A._exams.list)
    if nc > 0 then log("RECORD compacted " .. nc .. " older exam(s) to stay under the card budget (now about " .. total .. " bytes)") end
    local c = A.NewCard()
    c.v, c.list, c.seq = 1, A._exams.list, A._exams.seq
    A.StoreCard(TOKEN, c)
end
A.ExamSave = save
-- pure: trim the list - at most keep finished exams per officer and keepAll in all (the oldest go first; an exam under way stays)
function A.ExamTrim(list, keep, all)
    keep, all = tonumber(keep) or keepPer(), tonumber(all) or K.keepAll
    local per, out = {}, {}
    for i = #list, 1, -1 do
        local e = list[i]
        local live = e.state == "sitting"
        per[s(e.tok)] = (per[s(e.tok)] or 0) + ((live and 0) or 1)
        if live or (per[s(e.tok)] <= keep) then table.insert(out, 1, e) end
    end
    while #out > all do
        local drop
        for i, e in ipairs(out) do if e.state ~= "sitting" then drop = i; break end end
        if not drop then break end
        table.remove(out, drop)
    end
    return out
end
local run   -- the exam under way (one at a time): { id, rec, ticket, calls, busy, waitUntil, tries, persona }
function A.ExamHydrate()
    if A._examHydrated or not A.LoadCard then return end
    A._examHydrated = true
    A.LoadCard(TOKEN, function(card)
        if type(card) == "table" and type(card.list) == "table" then
            local have, merged = {}, {}
            for _, e in ipairs(A._exams.list) do have[s(e.id)] = true end
            for _, e in ipairs(card.list) do if type(e) == "table" and e.id and not have[s(e.id)] then merged[#merged + 1] = e end end
            for _, e in ipairs(A._exams.list) do merged[#merged + 1] = e end
            A._exams.list = merged
            A._exams.seq = math.max(tonumber(card.seq) or 0, tonumber(A._exams.seq) or 0)
        end
        -- an exam under way when the game was saved or the interface reloaded goes on at the next sitting the hour allows
        for _, e in ipairs(A._exams.list) do
            if e.state == "sitting" and not run then
                run = { id = e.id, rec = e, calls = 0, tries = 0, waitUntil = 0 }
                log("EXAM " .. s(e.id) .. " (" .. s(e.name) .. ") resumes at turn " .. (#e.turns + 1))
            end
        end
        log("exams restored: " .. #A._exams.list)
    end)
end
function A.ExamList() return A._exams.list end
function A.ExamRunning() return run and run.rec or nil end
function A.ExamGet(id) for _, e in ipairs(A._exams.list) do if e.id == id then return e end end return nil end

-- ---------------------------------------------------------------- the sitting
-- pure: the doctrine an officer holds, numbered, each with where it came from (Ken 2026-11-07, UI-CANVAS-SCHOOL 4: "doctrine named
-- at each order - approved"): the fleet doctrine you wrote (when doctrine documents are on) and their own lessons (when officers keep
-- their own) -> { { t, from }, ... } at most 8
local OWNFROM = { temperament = "your own conviction", chain = "passed down from your commander", school = "learned at the fleet school" }
function A.ExamDoctrineList(card, docs, cfg, ownAllowed)
    local out = {}
    cfg = type(cfg) == "table" and cfg or {}
    if cfg.enabled ~= false then
        for _, d in ipairs(type(docs) == "table" and docs or {}) do
            if #out < 8 and s(d.t) ~= "" then out[#out + 1] = { t = clean(d.t, 160), from = "your commander's fleet doctrine" } end
        end
    end
    if ownAllowed ~= false and type(card) == "table" and type(card.doctrine) == "table" then
        for _, d in ipairs(card.doctrine) do
            if #out < 8 and s(d.t) ~= "" then out[#out + 1] = { t = clean(d.t, 160), from = OWNFROM[s(d.src)] or "taught to you by your commanding officer" } end
        end
    end
    return out
end
local function persona(rec, card)
    local temper = (A.CommandTemperament and card) and ("\n" .. s(A.CommandTemperament(card))) or ""
    local docs = A.ExamDoctrineList(card, A._docs and A._docs.player, A.DOC_CFG, not (A.DocOfficerOwn and not A.DocOfficerOwn()))
    return { name = rec.name, title = rec.title, temper = temper, docs = docs }
end

-- pure: what the officer remembers of an exam (a card fact): a simulation, the verdict, and each order with what it did and why
local RESW = { miss = "a miss", hit = "a hit", sunk = "a hit that sank the raider", again = "a cell already fired on", screen = "the convoy screened", none = "nothing" }
function A.ExamMemory(rec)
    if rec and rec.kind == "battle" and A.BattleExamMemory then return "[exam] " .. A.BattleExamMemory(rec) end   -- CLAUDE EXAM-2 S1b
    local sc = rec.score or A.ExamMarks(rec)
    local verdict = sc.pass and "passed" or "failed"
    local conv = sc.lost and "the convoy was lost" or ("the convoy came through with " .. sc.hull .. " of " .. K.hull .. " hull")
    local raid = (sc.sunk == 0) and "no raider sunk" or ((sc.sunk == 1) and "one raider sunk" or "both raiders sunk")
    local orders = {}
    for i, tr in ipairs(rec.turns or {}) do
        local what = (tr.a == "SCREEN") and "I screened the convoy" or ((tr.a == "NONE") and "I gave no order"
            or ((tr.a == "SCOUT") and ("I scouted " .. s(tr.c) .. " - " .. s(tr.n) .. " raider cell(s) there") or ("I fired on " .. s(tr.c) .. " - " .. (RESW[s(tr.r)] or s(tr.r)))))
        if (tonumber(tr.dmg) or 0) > 0 then what = what .. ", and the convoy was struck" end
        orders[#orders + 1] = "T" .. i .. ": " .. what .. ((s(tr.why) ~= "") and (" (I thought: " .. clean(tr.why, 90) .. ")") or "")
    end
    local again = (tonumber(rec.sit) or 1) > 1
    -- CLAUDE (Ken 2026-11-07): short - the turn-by-turn orders stay in the school's record (orders is still built for older callers)
    return "[exam] At the fleet school I " .. (again and "re-sat the convoy escort exam on the same chart" or "sat the convoy escort exam")
        .. " - a simulation on a 6x6 chart with two hidden raiders, not real ships or weapons - and " .. verdict .. ": " .. sc.total
        .. " of 100 against a pass mark of " .. sc.mark .. "; " .. conv .. ", " .. raid .. "."
end

-- the board redraws when the exam moves (live #1106b363: the review read "turn 4 - thinking" long after the exam ended)
local function refresh()
    local hub = rawget(_G, "AIC_Hub_Menu")
    if hub and hub.active and hub.tab == "CORPS" and hub.refresh then pcall(hub.refresh) end
end

local function finish(state, why)
    local rec = run and run.rec
    if not rec then return end
    rec.state, rec.fin = state, now()
    rec.score = A.ExamMarks(rec)
    run = nil
    A._exams.list = A.ExamTrim(A._exams.list)
    save()
    if state == "stopped" then
        log("EXAM " .. s(rec.id) .. " (" .. s(rec.name) .. ") STOPPED at turn " .. (#rec.turns + 1) .. " - " .. s(why))
        return
    end
    local sc = rec.score
    local verdict = sc.pass and "PASSED" or "FAILED"
    local conv, raid, examName
    if rec.kind == "battle" and A.BattleExamVerdict then   -- CLAUDE EXAM-2 S1b
        conv, raid = A.BattleExamVerdict(sc)
        examName = "the battle exam"
        log("EXAM " .. s(rec.id) .. " " .. s(rec.name) .. " " .. verdict .. " " .. sc.total .. "/100 (mission " .. sc.m .. ", assets " .. sc.a
            .. ", orders " .. sc.d .. (sc.prep and (", preparation " .. sc.prep) or "") .. "; pass mark " .. sc.mark .. ") - " .. conv .. ", " .. raid .. " [battle]")
    else
    examName = "the convoy escort exam"
    conv = sc.lost and "the convoy was lost" or ("the convoy came through with " .. sc.hull .. " of " .. K.hull .. " hull")
    raid = (sc.sunk == 0) and "no raider sunk" or ((sc.sunk == 1) and "one raider sunk" or "both raiders sunk")
    log("EXAM " .. s(rec.id) .. " " .. s(rec.name) .. " " .. verdict .. " " .. sc.total .. "/100 (mission " .. sc.m .. ", raiders " .. sc.r
        .. ", orders " .. sc.d .. "; pass mark " .. sc.mark .. ") - " .. conv .. ", " .. raid)
    end
    -- they remember it: the player can ask about it (their memory, their own words). Live #1106b363: a memory of the orders alone let
    -- the officer claim a miss had "eliminated" its target and speak of real corvettes - each order now carries what it did, and the
    -- memory says it was a simulation on a chart
    local fact = A.ExamMemory(rec)
    if A.WithCard then
        pcall(A.WithCard, rec.tok, function(c) if A.AddCardFact then A.AddCardFact(c, clean(fact, 1100), "game_observed", 12, "career") end end)
    end
    refresh()
    -- EXAM-1 S2: the head of school reviews it and teaches one lesson (aic_school.lua)
    if A.SchoolOnExamDone then pcall(A.SchoolOnExamDone, rec) end
    local ebody = s(rec.name) .. " " .. verdict:lower() .. " " .. examName .. ": " .. sc.total
        .. " of 100 (pass mark " .. sc.mark .. "). " .. conv:gsub("^%l", string.upper) .. "; " .. raid .. "."
        .. "\nReview it under CORPS, SCHOOL - every order and the reasoning behind it."
    if A.Voice then   -- CLAUDE VOICE-ALL V2: the officer reports their own result - proud, rueful, defensive, as they are
        A.Voice({ family = "school", speaker = { token = rec.tok, name = s(rec.name), role = s(rec.title ~= nil and rec.title or "an officer") .. " of the commander's fleet", officer = true },
            facts = { "You sat " .. examName .. " at the fleet school - a simulation, not a real fight.", "You " .. verdict:lower() .. " with " .. sc.total .. " of 100; the pass mark is " .. sc.mark .. ".",
                      conv:gsub("^%l", string.upper) .. "; " .. raid .. ".", "The commander can read every order you gave, and why, in the school's record." },
            brief = "You have just " .. ((verdict == "PASSED") and "passed" or "failed") .. " the fleet school's exam and are reporting it to the commander yourself.",
            plain = { title = "EXAM RESULT - " .. s(rec.name), body = ebody, sender = "Fleet school" }, record = s(rec.name) .. " " .. verdict:lower() .. " " .. sc.total .. " of 100 (pass mark " .. sc.mark .. ")",
            sender = s(rec.name), key = "exam_result|" .. s(rec.id) })
    else
        pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = "EXAM RESULT - " .. s(rec.name), sender = "Fleet school",
            priority = "normal", cmdid = "", body = ebody }) end)
    end
end
-- S4a WITHDRAW (aic_school_course.lua): the sitting under way stops, kept as stopped (an answer still in flight is fenced off by run)
function A.ExamStop(why) if run then finish("stopped", why) end end

local step
local function wait(why)
    if not run then return end
    run.busy, run.ticket, run.calls = nil, nil, 0
    run.waitUntil = rnow() + K.retryReal
    if run.waitWhy ~= why then log("EXAM " .. s(run.id) .. " waits at turn " .. (#run.rec.turns + 1) .. " - " .. s(why)) end
    run.waitWhy = why
    refresh()
end

local function resolve(od, tries)
    local rec = run.rec
    local t = #rec.turns + 1
    if rec.kind == "battle" and A.BattleExamResolve then   -- CLAUDE EXAM-2 S1b: the referee plays the turn, the examiner marks it
        local tr, over = A.BattleExamResolve(rec, od, run.persona)
        tr.tries = tries
        save()
        log("EXAM " .. s(rec.id) .. " " .. A.ExamTurnText(tr, t) .. " Examiner: " .. s(tr.note) .. " Why: " .. clean(tr.why, 140))
        refresh()
        if over then return finish("done") end
        run.tries = 0
        return
    end
    local st = A.ExamReplay(rec, t - 1)
    local fr, note = A.ExamJudge(st, t, od)
    local tr = { a = od and od.a or "NONE", c = od and od.c or "", why = od and od.why or "", exp = od and od.exp or "", fr = fr, note = note, tries = tries }
    -- the doctrine they named, from the list they were shown (a number outside it names none)
    local dd = od and run.persona and run.persona.docs and run.persona.docs[tonumber(od.dn) or 0]
    if dd then tr.doc, tr.docFrom = dd.t, dd.from end
    local res = A.ExamTurn(st, t, tr, rec.R)
    for k, v in pairs(res) do tr[k] = v end
    rec.turns[t] = tr
    save()
    log("EXAM " .. s(rec.id) .. " " .. A.ExamTurnText(tr, t) .. " Examiner: " .. note .. " Why: " .. clean(tr.why, 140))
    refresh()
    if st.lost or t >= K.turns then return finish("done") end
    run.tries = 0
end

step = function()
    if not run or run.busy then return end
    local rec = run.rec
    if not on() then return finish("stopped", "officer exams were switched off in SETTINGS") end
    if not (A.SendDirect and A.LlmAllow) then return wait("no model link") end
    if not run.persona then
        run.busy = true
        local function go(card)
            if not run then return end
            run.persona = persona(rec, card)
            run.busy = nil
            step()
        end
        if A.LoadCard then A.LoadCard(rec.tok, go) else go(nil) end
        return
    end
    local t = #rec.turns + 1
    -- a sitting: one allowance of the careers category and its continuations (three turns); then the next sitting the hour allows
    local ticket = run.ticket
    if not ticket or (run.calls or 0) >= K.perSitting then
        ticket = A.LlmAllow("careers", { what = "exam " .. s(rec.id), max_tokens = (rec.kind == "battle") and K.maxTokB or K.maxTok })
        if ticket.held then return wait(ticket.held) end
        run.calls = 0
    end
    run.ticket, run.busy, run.waitWhy = ticket, true, nil   -- thinking, not waiting
    local prep = rec.kind == "battle" and A.BattleExamPrepStage and A.BattleExamPrepStage(rec) or nil   -- CLAUDE EXAM-2 S1d: the orders process first
    local prompt = prep and A.BattleExamPrepPrompt(rec, run.persona)
        or ((rec.kind == "battle" and A.BattleExamPrompt) and A.BattleExamPrompt(rec, t, run.persona) or A.ExamPrompt(rec, t, run.persona))   -- CLAUDE EXAM-2 S1b
    local msgs = { { role = "system", content = prompt .. (run.note or "") } }
    A.SendDirect(msgs, { bg = true, max_tokens = (rec.kind == "battle") and K.maxTokB or K.maxTok, response_format = { type = "json_object" }, cat = "careers", ticket = ticket }, function(ok, raw, _, err)
        if not run or run.rec ~= rec then return end
        run.busy = nil
        if A.LlmHeld and A.LlmHeld(err) then return wait(err) end   -- nobody sat: the turn waits for the next sitting
        run.calls = (run.calls or 0) + 1
        if prep then   -- CLAUDE EXAM-2 S1d: ANY QUESTIONS? / THEIR PLAN - asked again once, then the exam goes on without it
            local okP, whyP = A.BattleExamPrepResolve(rec, ok and raw or nil, (run.tries or 0) + 1 >= K.tries)
            if not okP then
                run.tries = (run.tries or 0) + 1
                log("EXAM " .. s(rec.id) .. " " .. prep .. ": not usable (" .. s(whyP) .. "): " .. clean(raw, 160))
                run.note = "\n\nYour last answer could not be read (" .. s(whyP) .. "). Answer again, as the JSON asked for."
                return step()
            end
            run.note, run.tries = nil, 0
            if prep == "questions" then
                local qs = {}
                for _, qa in ipairs(rec.prep.qs or {}) do qs[#qs + 1] = "\"" .. clean(qa.q, 90) .. "\" (" .. s(qa.topic or "-") .. ")" end
                log("EXAM " .. s(rec.id) .. " ANY QUESTIONS: " .. ((#qs > 0) and table.concat(qs, "; ") or "none asked") .. " | held back: " .. table.concat(rec.prep.held or {}, ", "))
            else
                local pl = rec.prep.plan
                log("EXAM " .. s(rec.id) .. " THEIR PLAN: " .. (pl and ("P1 " .. clean(pl.p1, 90) .. " | P2 " .. clean(pl.p2, 90) .. " | P3 " .. clean(pl.p3, 90)) or "none given"))
            end
            save()
            refresh()
            if run then step() end
            return
        end
        local od, why
        if rec.kind == "battle" and A.BattleExamParse then od, why = A.BattleExamParse(ok and raw or nil, A.BattleExamReplay(rec, t - 1))   -- CLAUDE EXAM-2 S1b
        else od, why = A.ExamParse(ok and raw or nil) end
        if not od then
            run.tries = (run.tries or 0) + 1
            log("EXAM " .. s(rec.id) .. " turn " .. t .. ": no usable order (" .. s(why) .. "): " .. clean(raw, 160))
            if run.tries < K.tries then
                run.note = "\n\nYour last answer could not be read as an order (" .. s(why) .. "). Answer again, as the JSON asked for."
                return step()
            end
            run.note = nil
            resolve(nil, run.tries)
        else
            run.note = nil
            resolve(od, run.tries)
        end
        if run then step() end
    end)
end

-- the player sets an exam for officer o (a roster record: token, seed, name) -> true, or false and why not.
-- opts.resit = an earlier exam of THIS officer: the same chart again (the same seed and raiders), sitting number + 1
function A.ExamStart(o, opts)
    if not on() then return false, "Officer exams are switched off in SETTINGS (MILITARY, OFFICERS)." end
    if type(o) ~= "table" or s(o.token) == "" then return false, "No officer to examine." end
    if run then return false, s(run.rec.name) .. " is sitting an exam now - one at a time." end
    local prev = type(opts) == "table" and opts.resit and A.ExamGet(opts.resit) or nil
    if type(opts) == "table" and opts.resit and not prev then return false, "That exam is no longer on record." end
    if prev and s(prev.tok) ~= s(o.token) then return false, "A re-sit is the same officer's own chart." end
    if prev and prev.state == "sitting" then return false, "That exam is still being sat." end
    A._exams.seq = (tonumber(A._exams.seq) or 0) + 1
    while A.ExamGet("ex" .. A._exams.seq) do A._exams.seq = A._exams.seq + 1 end   -- an id is never reused (a record restored ahead of the counter)
    local seq = A._exams.seq
    local es = prev and tonumber(prev.es) or ((seq * 7919 + math.floor(now()) * 31 + #s(o.token) * 104729) % 2147483646 + 1)
    -- a re-sit takes the earlier exam's own chart (copied, never shared); a new exam draws it from its seed
    local kind = prev and (prev.kind or "grid") or (A.ExamKindNew and A.ExamKindNew() or "grid")   -- CLAUDE EXAM-2 S1b: a re-sit keeps its kind
    local R
    if kind == "battle" then
        R = nil   -- the battle is drawn from its seed (aic_battle.lua); nothing hidden is stored
    elseif prev and type(prev.R) == "table" then
        R = {}
        for i, r in ipairs(prev.R) do
            local cells = {}
            for _, c in ipairs(r.cells or {}) do cells[#cells + 1] = { c[1], c[2] } end
            R[i] = { len = r.len, cells = cells }
        end
    else
        R = A.ExamPlace(es)
    end
    local rank = (A.CorpsRankOf and A._rankRegistry) and (function() local ok, r = pcall(A.CorpsRankOf, o, A._rankRegistry); return ok and r or nil end)() or nil
    local rec = { v = 1, id = "ex" .. seq, tok = s(o.token), seed = s(o.seed), name = s(o.name ~= "" and o.name or "an officer"),
        title = (rank and A.CorpsTitle) and s(A.CorpsTitle(rank)) or "", t = now(),
        d = (A.GameDay and A.GameDay()) or math.floor(now() / 3600), es = es,   -- #268 the fallback keeps A.GameDay's hour clock
        R = R, turns = {}, state = "sitting",
        of = prev and prev.id or nil, sit = prev and ((tonumber(prev.sit) or 1) + 1) or 1, kind = kind }
    if kind == "battle" and A.BattleExamPrepOn and A.BattleExamPrepOn() and A.BattleExamHeld then   -- CLAUDE EXAM-2 S1d
        rec.prep = { held = A.BattleExamHeld(es), stage = "questions" }
    end
    table.insert(A._exams.list, rec)
    A._exams.list = A.ExamTrim(A._exams.list)
    save()
    run = { id = rec.id, rec = rec, calls = 0, tries = 0, waitUntil = 0 }
    log("EXAM " .. rec.id .. " SET for " .. rec.name .. " (" .. rec.tok .. "), " .. kind .. " exam, chart seed " .. es .. ", pass mark " .. passMark())
    step()
    return true
end

-- ASK THEM ABOUT IT (canvas ExamReview): hail the officer with the question ready - the first choice in the comm's suggestion row
-- (aic_menu.lua currentChoices) until the commander says anything. They answer from their own memory of the exam (the card fact).
local opener
function A.HailOpener(ctx)
    if type(opener) ~= "table" or opener.spent then return nil end
    if rnow() - (tonumber(opener.at) or 0) > 600 then return nil end
    local seed = type(ctx) == "table" and s(ctx.npc_seed or ctx.seed) or ""
    if seed == "" or seed ~= opener.seed then return nil end
    return { label = opener.label, line = opener.line }
end
function A.HailOpenerSpent() if type(opener) == "table" then opener.spent = true end end
function A.ExamAsk(rec, k)
    if type(rec) ~= "table" or s(rec.seed) == "" then return false, "No officer to ask." end
    if not A.CorpsHail then return false, "The comm link is not ready." end
    local tr = (tonumber(k) or 0) >= 1 and rec.turns[tonumber(k)] or nil
    local again = (tonumber(rec.sit) or 1) > 1
    if tr then
        local od = (tr.a == "SCREEN") and "screen the convoy" or ((tr.a == "NONE") and "give no order" or (s(tr.a):lower() .. " on " .. s(tr.c)))
        -- the question carries what the order did (live #1106b363: asked about a miss, the officer said the target was eliminated)
        local did = (tr.r == "scout") and (" - your scouts counted " .. s(tr.n) .. " raider cell(s)")
            or ((tr.r == "hit") and " - it was a hit" or ((tr.r == "sunk") and " - it sank a raider" or ((tr.r == "miss") and " - it was a miss"
            or ((tr.r == "again") and " - that cell had already been fired on" or ""))))
        if (tonumber(tr.dmg) or 0) > 0 then did = did .. ", and the convoy was struck" end
        opener = { seed = s(rec.seed), at = rnow(), label = "Why " .. ((tr.a == "SCREEN" or tr.a == "NONE") and string.upper(od) or (s(tr.a) .. " " .. s(tr.c))) .. " on turn " .. k .. "?",
            line = "About your convoy escort exam" .. (again and " - the re-sit" or "") .. ", the simulation at the fleet school: on turn " .. k
                .. " you chose to " .. od .. did .. ". Walk me through why." }
    else
        opener = { seed = s(rec.seed), at = rnow(), label = "Ask about the exam",
            line = "Tell me about your convoy escort exam" .. (again and " and the re-sit" or "") .. " - how did it go, and what would you do differently?" }
    end
    local ok, why = A.CorpsHail(rec.seed, rec.name)
    if not ok then opener = nil; return false, why end
    log("EXAM ASK " .. s(rec.id) .. " turn " .. s(k) .. " - hailing " .. s(rec.name) .. " with: " .. opener.label)
    return true
end

-- the poll: an exam that waits for a sitting asks again when its wait is over (every 20 real s at most)
function A.ExamPoll()
    if not run or run.busy then return end
    if rnow() < (tonumber(run.waitUntil) or 0) then return end
    step()
end
-- test seam: the controller's state
function A.ExamRunState() return run end
function A.ExamResetRun() run = nil end

if A.GuardStore then A.GuardStore(TOKEN, save, A.ExamHydrate) end
if RegisterEvent then RegisterEvent("AIChat.poll", function() local ok, e = pcall(A.ExamPoll); if not ok then log("poll error: " .. tostring(e)) end end) end
log("aic_exam.lua loaded (" .. (on() and ("on, pass mark " .. passMark() .. ", " .. keepPer() .. " kept per officer") or "off") .. ")")
