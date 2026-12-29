-- aic_school_board.lua - EXAM-1 CORPS > SCHOOL: the pure data the SCHOOL board and its EXAM REVIEW draw. No widgets here
-- (the draw is aic_school_boardui.lua). Canvas: "AiLive UI - Every Screen", page CORPS + OFFICES, School.dc.html and
-- ExamReview.dc.html; ledger UI-CANVAS-SCHOOL answered by Ken 2026-11-07 (tab SCHOOL; doctrine named at each order).
-- This slice (S1) holds the exams: the record by officer, one officer's education, the chart at any turn, the turn's brief.
-- Enrolment with an acting officer, the head of school's review and proven lessons are the next slices (EXAM-1 record).

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function s(v) return (v == nil) and "" or tostring(v) end

-- pure: one exam's result in words and tone (tone keys: good / bad / npc / dim)
function A.SchoolResult(e)
    if type(e) ~= "table" then return "-", "dim" end
    local K = A.EXAM_K or { turns = 6 }
    if e.state == "sitting" then return "SITTING - turn " .. (#(e.turns or {}) + 1) .. " of " .. K.turns, "npc" end
    if e.state == "stopped" then return "STOPPED", "dim" end
    local sc = e.score or (A.ExamMarks and A.ExamMarks(e)) or {}
    if sc.pass then return "PASSED " .. s(sc.total), "good" end
    return "FAILED " .. s(sc.total) .. (sc.lost and " - convoy lost" or ""), "bad"
end

-- pure: an officer's exams, oldest first
local function exams(tok, list)
    local out = {}
    for _, e in ipairs(type(list) == "table" and list or {}) do if s(e.tok) == s(tok) then out[#out + 1] = e end end
    table.sort(out, function(a, b) return (tonumber(a.t) or 0) < (tonumber(b.t) or 0) end)
    return out
end
A.SchoolExamsOf = exams

-- pure: the review state of one sitting in a word (nil when none is due)
local function latestReview(e)
    if type(e) ~= "table" then return nil end
    if type(e.review) == "table" then return "REVIEWED" end
    if e.reviewState == "waiting" then return "IN REVIEW" end
    if e.reviewState == "failed" then return "NOT REVIEWED" end
    return nil
end
A.SchoolReviewWord = latestReview

-- pure: THE SCHOOL'S RECORD - one row per officer, their latest course: the first sitting and its latest re-sit, newest first.
-- filter ALL / SITTING / PASSED / FAILED reads the latest sitting.
A.SCHOOL_FILTERS = { "ALL", "SITTING", "PASSED", "FAILED" }
function A.SchoolRecord(list, filter)
    filter = filter or "ALL"
    local byTok, order = {}, {}
    for _, e in ipairs(type(list) == "table" and list or {}) do
        local k = s(e.tok)
        if not byTok[k] then byTok[k] = {}; order[#order + 1] = k end
        byTok[k][#byTok[k] + 1] = e
    end
    local rows = {}
    for _, k in ipairs(order) do
        local L = exams(k, byTok[k])
        local last = L[#L]
        local first, resit = last, nil
        if (tonumber(last.sit) or 1) > 1 then
            resit = last
            local f = last
            for _ = 1, 10 do   -- walk back to the first sitting of this course
                local p
                for _, e in ipairs(L) do if e.id == f.of then p = e end end
                if not p then break end
                f = p
                if (tonumber(f.sit) or 1) <= 1 then break end
            end
            first = f
        end
        local ft, fo = A.SchoolResult(first)
        local rt, ro = "-", "dim"
        if resit then rt, ro = A.SchoolResult(resit) end
        -- EXAM-1 S2: where the head of school's review of each sitting stands
        local rvf = latestReview(first)
        if rvf then ft = ft .. " - " .. rvf end
        local rvr = resit and latestReview(resit) or nil
        if rvr then rt = rt .. " - " .. rvr end
        local latest = resit or first
        local lt = A.SchoolResult(latest)
        local keep = filter == "ALL" or (filter == "SITTING" and latest.state == "sitting")
            or (filter == "PASSED" and lt:find("^PASSED")) or (filter == "FAILED" and lt:find("^FAILED"))
        if keep then
            rows[#rows + 1] = { tok = k, name = s(last.name), title = s(last.title), first = { id = first.id, text = ft, tone = fo },
                resit = { id = resit and resit.id or nil, text = rt, tone = ro }, t = tonumber(latest.t) or 0, sitting = latest.state == "sitting" }
        end
    end
    table.sort(rows, function(a, b) return a.t > b.t end)
    return rows
end

local function od(tr)
    if type(tr) ~= "table" then return "-" end
    if tr.kind == "battle" then   -- CLAUDE EXAM-2: one order per ship in plain words (Ken 2026-11-07: "without any weird symbology")
        local SHORT = { ESCORT = "escorts", ENGAGE = "attacks", RECON = "scouts", MOVE = "moves", HOLD = "holds", WITHDRAW = "falls back" }
        local w = {}
        for _, ship in ipairs({ "Raven 1", "Raven 2", "Raven 3" }) do
            local o = type(tr.orders) == "table" and tr.orders[ship] or nil
            if o then
                local v = s(o.verb):upper()
                w[#w + 1] = ship .. " " .. ((v == "DEPLOY SATELLITE") and "deploys its satellite" or (SHORT[v] or v:lower())) .. ((v == "ENGAGE") and (" " .. s(o.target)) or "")
            end
        end
        return (#w > 0) and table.concat(w, ", ") or "no orders"
    end
    if tr.a == "SCREEN" then return "SCREEN" end
    if tr.a == "NONE" or s(tr.a) == "" then return "NO ORDER" end
    return s(tr.a) .. " " .. s(tr.c)
end
A.SchoolOrderWords = od
local function short(tr)
    if type(tr) ~= "table" then return "-" end
    if tr.kind == "battle" then return od(tr) .. (((#(tr.lost or {})) > 0) and (" - lost " .. #tr.lost) or "") end   -- CLAUDE EXAM-2 S1b
    local r = s(tr.r)
    local what = (r == "scout") and (s(tr.n) .. " found") or ((r == "sunk") and "SUNK" or ((r == "hit") and "a HIT" or ((r == "miss") and "a miss" or r)))
    return od(tr) .. " - " .. what .. (((tonumber(tr.dmg) or 0) > 0) and "; struck" or "") .. (((tonumber(tr.hull) or 1) <= 0) and "; convoy lost" or "")
end

-- pure: one officer's EDUCATION - every sitting (oldest first) and, when the latest course has a re-sit, the same chart twice
function A.SchoolEducation(tok, list)
    local L = exams(tok, list)
    if #L == 0 then return nil end
    local last = L[#L]
    local out = { tok = s(tok), name = s(last.name), title = s(last.title), course = {}, diff = {} }
    for _, e in ipairs(L) do
        local t, tone = A.SchoolResult(e)
        local n = tonumber(e.sit) or 1
        out.course[#out.course + 1] = { id = e.id, step = (n > 1) and ("RE-SIT " .. (n - 1) .. " - THE SAME CHART") or "FIRST SITTING",
            what = (e.kind == "battle") and "Battle exam" or "Convoy escort exam", res = t, tone = tone, sitting = e.state == "sitting" }
    end
    if (tonumber(last.sit) or 1) > 1 then
        local first
        for _, e in ipairs(L) do if e.id == last.of then first = e end end
        if first then
            local n = math.max(#first.turns, #last.turns)
            for i = 1, n do
                local a, b = first.turns[i], last.turns[i]
                out.diff[#out.diff + 1] = { t = "T" .. i, first = a and short(a) or "-", resit = b and short(b) or "-",
                    changed = (a == nil) ~= (b == nil) or (a and b and (od(a) ~= od(b))) or false }
            end
            out.firstId, out.resitId = first.id, last.id
        end
    end
    -- the newest COMPLETED sitting decides the re-sit (a stopped one never completed and is set aside); nothing is sat while one runs
    local done
    for i = #L, 1, -1 do if L[i].state == "done" then done = L[i]; break end end
    out.lastId, out.canResit = (done or last).id, last.state ~= "sitting"
    for i = #L, 1, -1 do
        local e = L[i]
        if type(e.review) == "table" and s(e.review.lesson) ~= "" then
            out.lesson = { t = e.review.lesson, by = s(e.review.by), words = s(e.review.words), exam = e.id,
                after = ((tonumber(e.sit) or 1) > 1) and ("after re-sit " .. ((tonumber(e.sit) or 2) - 1)) or "after the first sitting" }
            break
        end
    end
    out.reviewWaiting = (done or last).reviewState == "waiting"
    -- a re-sit means something only after a lesson (live #1106b364: with nothing taught, it replayed word for word)
    out.lessonSince = (done and type(done.lesson) == "table" and s(done.lesson.t) ~= "") or false
    return out
end

-- pure: the replay's chart at turn k -> rows[y][x] = { ch, tone, order, fired }; tone: unknown/miss/hit/sunk/convoy/wake/raider/scout/lost
function A.ExamBoardCells(rec, k, reveal)
    local KK = A.EXAM_K
    local st = A.ExamReplay(rec, k)
    local tr = (k >= 1) and rec.turns[k] or nil
    local orderAt = tr and s(tr.c) or ""
    local scoutAt = {}
    for _, sc in ipairs(st.scouts) do scoutAt[sc.at] = sc.n end
    -- which raider cells fired on the turn shown (for the reveal): beside the convoy, unsunk, never hit before that turn
    local firedAt = {}
    if tr and (tr.from or tr.blocked) and reveal then
        local before = A.ExamReplay(rec, k - 1)
        for i, r in ipairs(rec.R or {}) do
            if not before.sunk[i] and before.hits[i] == 0 and not (st.hits[i] > before.hits[i]) then
                for _, c in ipairs(r.cells) do
                    if math.abs(c[1] - k) <= 1 and math.abs(c[2] - KK.lane) <= 1 then firedAt[A.ExamCell(c[1], c[2])] = true end
                end
            end
        end
    end
    local conv = math.max(1, math.min(k, KK.turns))
    local rows = {}
    for y = 1, KK.size do
        rows[y] = {}
        for x = 1, KK.size do
            local key = A.ExamCell(x, y)
            local v = st.shot[key]
            local c = { ch = "", tone = "unknown" }
            if y == KK.lane and x == conv then
                c = { ch = st.lost and "LOST" or "CONVOY", tone = st.lost and "lost" or "convoy", struck = tr and (tonumber(tr.dmg) or 0) > 0 }
            elseif y == KK.lane and x < conv then c = { ch = "-", tone = "wake" }
            elseif v == "miss" then c = { ch = "o", tone = "miss" }
            elseif v == "hit" then c = { ch = "HIT", tone = "hit" }
            elseif v == "sunk" then c = { ch = "SUNK", tone = "sunk" }
            elseif reveal then
                for _, r in ipairs(rec.R or {}) do
                    for _, rc in ipairs(r.cells) do if rc[1] == x and rc[2] == y then c = { ch = "R" .. r.len, tone = "raider" } end end
                end
            end
            if scoutAt[key] ~= nil and c.tone ~= "hit" and c.tone ~= "sunk" and c.tone ~= "convoy" then
                c.ch = ((c.ch ~= "" and c.ch ~= "-") and (c.ch .. " ") or "") .. "S" .. scoutAt[key]
                if c.tone == "unknown" then c.tone = "scout" end
            end
            if key == orderAt then c.order = true end
            if firedAt[key] then c.fired = true end
            rows[y][x] = c
        end
    end
    return rows, st
end

-- EXAM-2 S1c (the approved battle-map canvas): pure - the battle after turn k as a 10 x 10 map of 10 km squares, north at the
-- top, the same digits as the MGRS references in the SITREP. Only what the officer could know is drawn: their ships (lost ones
-- marked x), the convoy, the gate, their station, the highway entry, the asteroid field, their satellite, and the enemy as their
-- radar saw it - seen now (enemy) or last seen (stale, "?"). Never the hidden battle.
-- -> rows[1..10] (row 1 = northing 9), each rows[r][c] = { ch, tone }; tones: water/field/own/lost/convoy/enemy/stale/gate/station/finish/sat
function A.BattleExamMap(st)
    local rows = {}
    for r = 1, 10 do rows[r] = {}; for c = 1, 10 do rows[r][c] = { items = {}, tone = "water" } end end
    local function at(x, y)
        local c = math.max(1, math.min(10, math.floor(x / 10000) + 1))
        local r = 10 - math.max(0, math.min(9, math.floor(y / 10000)))
        return rows[r][c]
    end
    local RANK = { own = 1, lost = 2, enemy = 3, convoy = 4, stale = 5, sat = 6, gate = 7, station = 8, finish = 9, field = 10, water = 11 }
    local function put(x, y, ch, tone)
        local cell = at(x, y)
        cell.items[#cell.items + 1] = ch
        if (RANK[tone] or 99) < (RANK[cell.tone] or 99) then cell.tone = tone end
    end
    local function short(id) return (s(id):gsub("^Raven ", "R"):gsub("^Convoy ", "C"):gsub("^Xenon ", "X"):gsub("^Pirate ", "P")) end
    for _, f in ipairs(st.fields or {}) do
        for r = 1, 10 do
            for c = 1, 10 do
                local cx, cy = (c - 0.5) * 10000, (10 - r + 0.5) * 10000
                if math.sqrt((cx - f.x) ^ 2 + (cy - f.y) ^ 2) <= f.r + 5000 then rows[r][c].field = true end
            end
        end
    end
    put(st.gate.x, st.gate.y, "G", "gate")
    put(st.station.x, st.station.y, "S", "station")
    put(st.finish.x, st.finish.y, "H", "finish")
    for _, sat in ipairs(st.sats or {}) do put(sat.x, sat.y, "+", "sat") end
    for _, x in ipairs(st.ships or {}) do
        if x.side == "own" then put(x.x, x.y, x.alive and short(x.id) or ("x" .. short(x.id)), x.alive and "own" or "lost")
        elseif x.side == "convoy" and x.alive and not x.arrived then put(x.x, x.y, short(x.id), "convoy") end
    end
    for _, ct in ipairs(A.BattleContacts and A.BattleContacts(st, 6) or {}) do
        local p = A.BattleParseGrid and A.BattleParseGrid(ct.grid)
        if p then put(p.x, p.y, ct.fresh and short(ct.id) or ("?" .. short(ct.id)), ct.fresh and "enemy" or "stale") end
    end
    for r = 1, 10 do
        for c = 1, 10 do
            local cell = rows[r][c]
            if #cell.items == 0 and cell.field then cell.items[1] = "~"; cell.tone = "field" end
            cell.ch = table.concat(cell.items, " ", 1, math.min(#cell.items, 2)) .. ((#cell.items > 2) and " +" or "")
            cell.items, cell.field = nil, nil
        end
    end
    return rows
end

-- pure: the turn shown -> { head, where, order, lines = { { label, text, tone } }, other = { head, order, why, note } or nil, ask }
-- other = the same turn on the other sitting of the course (first sitting <-> re-sit), when the order differs
function A.ExamBoardTurn(rec, k, otherRec)
    local KK = A.EXAM_K
    local n = #rec.turns
    local out = { lines = {} }
    local function add(label, text, tone) out.lines[#out.lines + 1] = { label = label, text = text, tone = tone or "value" } end
    if k < 1 and rec.kind == "battle" then   -- CLAUDE EXAM-2 S1b (live #1107b377: the grid's opening text showed for a battle)
        out.head, out.where, out.order = "BEFORE THE FIRST ORDER", "", "The convoy sets out"
        add("THE EXAM", "A convoy of two freighters to escort across one 100 km square; the enemy comes through a gate - a scout, then a pack, then"
            .. " the main body. The officer sees only what radar shows and gives each ship an order every 2 minutes, for 8 turns.", "label")
        local p = rec.prep   -- CLAUDE EXAM-2 S1d: the orders process
        if type(p) == "table" then
            local HELD = { enemy = "the enemy estimate", field = "the asteroid field", turrets = "the station's turrets", pursuit = "how far to pursue", priority = "which freighter matters" }
            local hw = {}
            for _, h in ipairs(p.held or {}) do hw[#hw + 1] = HELD[h] or h end
            add("THE ORDER AS GIVEN", "Their SMESC order left out " .. table.concat(hw, ", ") .. " - details a careful officer asks about.", "label")
            if type(p.qs) == "table" and #p.qs > 0 then
                for _, qa in ipairs(p.qs) do add("THEY ASKED", "\"" .. s(qa.q) .. "\"  -  " .. s(qa.a), qa.topic and "good" or "npc") end
            elseif p.stage ~= "questions" then
                add("THEY ASKED", "Nothing - they went in with the order as given.", "npc")
            end
            if type(p.plan) == "table" then
                add("THEIR PLAN", "P1 " .. s(p.plan.p1) .. "  /  P2 " .. s(p.plan.p2) .. "  /  P3 " .. s(p.plan.p3) .. "  /  CONSOLIDATE " .. s(p.plan.cons)
                    .. ((s(p.plan.risk) ~= "") and ("  /  THE RISK " .. s(p.plan.risk)) or ""), "value")
            elseif p.stage == "done" then
                add("THEIR PLAN", "None given.", "bad")
            end
        end
        out.ask = "ASK THEM ABOUT THE EXAM"
        return out
    end
    if k < 1 then
        out.head, out.where, out.order = "BEFORE THE FIRST ORDER", "", "The convoy enters at A4"
        add("THE EXAM", "Two raiders hide on the chart, one 2 cells long and one 3. The officer sees only what each order tells them.", "label")
        out.ask = "ASK THEM ABOUT THE EXAM"
        return out
    end
    local tr = rec.turns[k]
    if not tr then return out end
    if rec.kind == "battle" then   -- CLAUDE EXAM-2 S1b: the battle turn - their orders per ship, their SALUTE report, what happened
        out.head = "TURN " .. k .. " OF " .. n
        out.where = "2 minutes of battle; the SITREP shows what they knew"
        out.order = od(tr)
        if s(tr.why) ~= "" then add("WHAT THEY WERE THINKING", "\"" .. s(tr.why) .. "\"", "value") end
        if s(tr.exp) ~= "" then add("WHAT THEY EXPECTED", s(tr.exp), "label") end
        if s(tr.report) ~= "" then add("THEIR REPORT", s(tr.report), "value") end
        add("DOCTRINE THEY APPLIED", (s(tr.doc) ~= "") and ("\"" .. s(tr.doc) .. "\" - " .. s(tr.docFrom)) or "None named - their own judgement",
            (s(tr.doc) ~= "") and "good" or "label")
        add("WHAT HAPPENED", (A.ExamTurnText(tr, k):gsub("^T%d+ .- %- ", "")), (#(tr.lost or {}) > 0) and "bad" or "value")
        local worthB = 40 / (A.BATTLE_K and A.BATTLE_K.turns or 8)
        local frB = tonumber(tr.fr) or 0
        add("THE EXAMINER", s(tr.note) .. " (" .. string.format("%.1f", frB * worthB) .. " of " .. string.format("%.1f", worthB) .. ")",
            (frB >= 1) and "good" or ((frB <= 0.3) and "bad" or "npc"))
        out.ask = "ASK THEM ABOUT TURN " .. k
        return out
    end
    local before = A.ExamReplay(rec, k - 1)
    out.head = "TURN " .. k .. " OF " .. n
    out.where = "the convoy at " .. A.ExamCell(k, KK.lane) .. ", hull " .. before.hull .. " when they gave it"
    out.order = od(tr)
    if s(tr.why) ~= "" then add("WHAT THEY WERE THINKING", "\"" .. s(tr.why) .. "\"", "value") end
    if s(tr.exp) ~= "" then add("WHAT THEY EXPECTED", s(tr.exp), "label") end
    add("DOCTRINE THEY APPLIED", (s(tr.doc) ~= "") and ("\"" .. s(tr.doc) .. "\" - " .. s(tr.docFrom)) or "None named - their own judgement",
        (s(tr.doc) ~= "") and "good" or "label")
    add("WHAT HAPPENED", (A.ExamTurnText(tr, k):gsub("^T%d+ [^-]+ %- ", "")), ((tonumber(tr.dmg) or 0) > 0) and "bad" or ((tr.r == "hit" or tr.r == "sunk") and "good" or "value"))
    local worth = 40 / KK.turns
    local fr = tonumber(tr.fr) or 0
    add("THE EXAMINER", s(tr.note) .. " (" .. string.format("%.1f", fr * worth) .. " of " .. string.format("%.1f", worth) .. ")",
        (fr >= 1) and "good" or ((fr <= 0.3) and "bad" or "npc"))
    local o = type(otherRec) == "table" and otherRec.turns and otherRec.turns[k] or nil
    if o and (o.a ~= tr.a or o.c ~= tr.c) then
        out.other = { head = (((tonumber(otherRec.sit) or 1) > 1) and "ON THE RE-SIT, TURN " or "ON THE FIRST SITTING, TURN ") .. k,
            order = od(o) .. " - " .. string.format("%.1f", (tonumber(o.fr) or 0) * worth) .. " of " .. string.format("%.1f", worth),
            why = (s(o.why) ~= "") and ("\"" .. s(o.why) .. "\"") or "", note = "Examiner: " .. s(o.note) }
    end
    out.ask = "ASK THEM ABOUT TURN " .. k
    return out
end

-- pure: the marks panel -> { verdict, tone, lines = { { k, v, note } }, live }
function A.ExamBoardMarks(rec)
    if rec.state == "sitting" then return { verdict = "SITTING", tone = "npc", lines = {}, live = true } end
    if rec.state == "stopped" then return { verdict = "STOPPED", tone = "dim", lines = {}, live = false } end
    local sc = rec.score or A.ExamMarks(rec)
    if rec.kind == "battle" then   -- CLAUDE EXAM-2 S1b
        return { verdict = sc.total .. " / 100  " .. (sc.pass and "PASSED" or "FAILED"), tone = sc.pass and "good" or "bad", mark = sc.mark,
            lines = { { k = "THE CONVOY", v = sc.m .. " / 40", note = (sc.delivered or 0) .. " of " .. (sc.convoy or 2) .. " freighters delivered" },
                      { k = "YOUR SHIPS", v = sc.a .. " / 20", note = (sc.own or 0) .. " of " .. (sc.ownMax or 3) .. " kept" },
                      { k = "THE ORDERS", v = sc.d .. " / " .. (sc.prep and 30 or 40), note = "the soundness of each turn's orders, on what they knew" },
                      sc.prep and { k = "PREPARATION", v = sc.prep .. " / 10", note = "asked about what was missing " .. s(sc.prepAsked) .. "/5, a plan for every phase and ship " .. s(sc.prepPlan) .. "/5" } or nil } }
    end
    return { verdict = sc.total .. " / 100  " .. (sc.pass and "PASSED" or "FAILED"), tone = sc.pass and "good" or "bad", mark = sc.mark,
        lines = { { k = "THE CONVOY", v = sc.m .. " / 40", note = sc.lost and "lost" or (sc.hull .. " of " .. A.EXAM_K.hull .. " hull home") },
                  { k = "RAIDERS", v = sc.r .. " / 20", note = (sc.sunk == 2 and "both sunk") or (sc.sunk == 1 and "one sunk") or "none sunk" },
                  { k = "THE ORDERS", v = sc.d .. " / 40", note = "the soundness of each order, on what they knew" } } }
end

-- pure: the other sitting of the same course (a re-sit's first sitting, or a first sitting's latest re-sit)
function A.ExamOtherSitting(rec, list)
    if type(rec) ~= "table" then return nil end
    if rec.of then for _, e in ipairs(list or {}) do if e.id == rec.of then return e end end end
    local best
    for _, e in ipairs(list or {}) do if e.of == rec.id and (not best or (tonumber(e.t) or 0) > (tonumber(best.t) or 0)) then best = e end end
    return best
end

if DebugError then DebugError("[AICHAT][SCHOOL] aic_school_board.lua loaded") end
