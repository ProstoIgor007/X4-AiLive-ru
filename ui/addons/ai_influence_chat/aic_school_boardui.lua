-- aic_school_boardui.lua - EXAM-1 CORPS > SCHOOL and its EXAM REVIEW, drawn from the approved canvas (Every Screen, page
-- CORPS + OFFICES: School.dc.html, ExamReview.dc.html; ledger UI-CANVAS-SCHOOL, Ken 2026-11-07). The data is
-- aic_school_board.lua's (pure) and the rules aic_exam.lua's. Drawn in the CORPS board's centre and right columns, like OFFICES.
-- SCHOOL: the exam set from an officer's file (EXAM), the exam under way, THE SCHOOL'S RECORD (first sitting, re-sit, when) and
-- one officer's EDUCATION (every sitting with REPLAY, the same chart twice, RE-SIT, ASK THEM ABOUT IT).
-- EXAM REVIEW: the chart at the turn shown (|< and T1..T6), REVEAL THE RAIDERS once the exam is over, the turn (order, what they
-- were thinking, what they expected, the doctrine they applied, what happened, the examiner), the same turn on the other sitting,
-- ASK THEM ABOUT TURN N; right: THE MARKS and EVERY ORDER.
-- Not in this slice (shown as not yet open, never as empty): the head of school, enrolment with an acting officer, the head of
-- school's review, lessons proven in service.

AI_Influence = AI_Influence or {}

function AI_Influence.SchoolBoardDraw(frame, tbl, act, cx, y, cw, h, rx, rw, ui, K, C, hub)
    local A = AI_Influence
    local asc = K.ascii or function(t) return tostring(t) end
    local Helper = rawget(_G, "Helper")
    local SY = (Helper and Helper.scaleY) or function(v) return v end
    local SEL = C.cardSel or C.cyan
    local function tone(k) return ({ good = C.green, bad = C.red, npc = C.amber, dim = C.grey, accent = C.cyan, label = C.label, value = C.value })[k] or C.value end
    local list = (A.ExamList and A.ExamList()) or {}
    local tn = (GetCurTime and tonumber(GetCurTime())) or 0
    local ago = A.InfluenceAgo or function(sec) return math.floor((tonumber(sec) or 0) / 3600) .. " h ago" end
    local running = A.ExamRunning and A.ExamRunning() or nil
    local on = A.EXAM and A.EXAM.on ~= false and A.EXAM.on ~= 0
    ui.schoolView = ui.schoolView or "school"
    if ui.schoolView == "review" and not (ui.examSel and A.ExamGet(ui.examSel)) then ui.schoolView = "school" end

    -- ================================================================ EXAM REVIEW
    if ui.schoolView == "review" then
        local rec = A.ExamGet(ui.examSel)
        local other = A.ExamOtherSitting(rec, list)
        local n = #rec.turns
        -- live #1106b363: watching an exam being sat follows the newest turn until the player picks one
        if ui.examTurn == nil then ui.examFollow = true end
        if ui.examFollow or ui.examTurn > n then ui.examTurn = n end
        local k = ui.examTurn
        local live = rec.state == "sitting"
        local KK = A.EXAM_K
        local ct = tbl(7, { x = cx, y = y, width = cw, maxVisibleHeight = h })
        ct:setColWidthPercent(1, 10)
        for i = 2, 6 do ct:setColWidthPercent(i, 15) end   -- column 7 takes the rest (X4 needs one free column for the scrollbar)
        local hr = ct:addRow(true, { bgColor = C.head })
        hr[1]:setColSpan(5):createText(asc("  EXAM REVIEW - " .. tostring(rec.name) .. ((tostring(rec.title or "") ~= "") and (", " .. rec.title) or "")),
            { color = C.value, fontsize = K.font(10) })
        hr[6]:setColSpan(2):createButton({ active = true, bgColor = C.panel, highlightColor = C.track })
            :setText("BACK TO THE SCHOOL", { halign = "center", color = C.cyan, fontsize = K.font(7) })
        hr[6].handlers.onClick = act(function() ui.schoolView = "school" end)
        -- the two sittings of the course (the same chart)
        if other then
            local first, resit = rec, other
            if (tonumber(rec.sit) or 1) > 1 then first, resit = other, rec end
            local sr = ct:addRow(true, { bgColor = C.clear })
            for i, e in ipairs({ first, resit }) do
                local lbl = ((i == 1) and "FIRST SITTING  " or "RE-SIT, THE SAME CHART  ") .. (A.SchoolResult(e))
                local c = sr[(i == 1) and 1 or 4]
                c:setColSpan(3):createButton({ active = true, bgColor = (e.id == rec.id) and SEL or C.panel, highlightColor = C.track })
                    :setText(asc(lbl), { halign = "center", color = (e.id == rec.id) and C.value or C.label, fontsize = K.font(7) })
                c.handlers.onClick = act(function() ui.examSel, ui.examTurn = e.id, math.min(k, #e.turns) end)
            end
        end
        -- CLAUDE EXAM-2 (Ken 2026-11-07: "the orders, their response, and the officer being tested's execution plan ... without any weird
        -- symbology"): a battle exam opens as a plain TRANSCRIPT - the order as given, their questions, their plan, then every turn in words;
        -- THE MAP, TURN BY TURN is one press away
        local transcript = rec.kind == "battle" and A.BattleExamTranscript ~= nil and ui.examView ~= "map"
        if rec.kind == "battle" and A.BattleExamTranscript then
            local vr = ct:addRow(true, { bgColor = C.clear })
            vr[1]:setColSpan(3):createButton({ active = true, bgColor = transcript and SEL or C.panel, highlightColor = C.track })
                :setText("READ IT AS A TRANSCRIPT", { halign = "center", color = transcript and C.value or C.cyan, fontsize = K.font(7) })
            vr[1].handlers.onClick = act(function() ui.examView = "transcript" end)
            vr[4]:setColSpan(4):createButton({ active = true, bgColor = (not transcript) and SEL or C.panel, highlightColor = C.track })
                :setText("THE MAP, TURN BY TURN", { halign = "center", color = (not transcript) and C.value or C.cyan, fontsize = K.font(7) })
            vr[4].handlers.onClick = act(function() ui.examView = "map" end)
        end
        if transcript then
            for _, sec in ipairs(A.BattleExamTranscript(rec)) do
                local sh = ct:addRow(true, { bgColor = C.track })
                sh[1]:setColSpan(7):createText(asc("  " .. tostring(sec.h)), { color = C.cyan, fontsize = K.font(8) })
                for _, l in ipairs(sec.lines or {}) do
                    local lr = ct:addRow(true, { bgColor = C.clear })
                    lr[1]:setColSpan(7):createText(asc("  " .. tostring(l)), { color = C.soft, fontsize = K.font(7), wordwrap = true })
                end
            end
            if live then
                local lr = ct:addRow(true, { bgColor = C.clear })
                lr[1]:setColSpan(7):createText("  The exam is being sat now - each turn appears here as it is decided.", { color = C.amber, fontsize = K.font(7), wordwrap = true })
            end
        else
        if rec.kind == "battle" and A.BattleExamReplay and A.BattleSitrep then   -- CLAUDE EXAM-2 S1b/S1c: THE BATTLE MAP, then the SITREP
        local stB = A.BattleExamReplay(rec, k)
        if A.BattleExamMap and ct.getFullHeight then   -- S1c: its own 11-column table under the header; the turn panel continues below it
            local usedH = ct:getFullHeight() + SY(6)
            local mrows = A.BattleExamMap(stB)
            local mt = tbl(11, { x = cx, y = y + usedH, width = cw })
            mt:setColWidthPercent(1, 6)
            for i = 2, 10 do mt:setColWidthPercent(i, 9) end
            local mh = mt:addRow(true, { bgColor = C.track })
            mh[1]:setColSpan(11):createText(asc("  THE BATTLE MAP - square " .. tostring(stB.sq) .. " - " .. ((k == 0) and "before the first order"
                or ("after turn " .. k .. " of " .. n)) .. " - what their ships could see"), { color = C.cyan, fontsize = K.font(8) })
            local MBG = { water = C.panel, field = C.track, own = { r = 12, g = 60, b = 92, a = 100 }, lost = { r = 70, g = 20, b = 18, a = 100 },
                convoy = { r = 14, g = 70, b = 40, a = 100 }, enemy = { r = 110, g = 30, b = 26, a = 100 }, stale = { r = 90, g = 60, b = 14, a = 100 },
                gate = C.lineDim or C.track, station = C.track, finish = C.track, sat = C.track }
            local MTX = { water = C.label, field = C.grey, own = C.cyan, lost = C.red, convoy = C.green, enemy = C.white, stale = C.amber,
                gate = C.amber, station = C.green, finish = C.gold, sat = C.cyan }
            for r = 1, 10 do
                local row = mt:addRow(false, { bgColor = C.clear })
                row[1]:createText(tostring(10 - r), { halign = "center", color = C.label, fontsize = K.font(7) })
                for c = 1, 10 do
                    local cell = mrows[r][c]
                    row[c + 1]:createText(asc((cell.ch ~= "" and cell.ch) or " "), { halign = "center", color = MTX[cell.tone] or C.label,
                        fontsize = K.font(7), cellBGColor = MBG[cell.tone] or C.panel, minRowHeight = SY(20) })
                end
            end
            local mf = mt:addRow(false, { bgColor = C.clear })
            mf[1]:createText("", { fontsize = K.font(6) })
            for c = 1, 10 do mf[c + 1]:createText(tostring(c - 1), { halign = "center", color = C.label, fontsize = K.font(7) }) end
            local ml = mt:addRow(true, { bgColor = C.clear })
            ml[1]:setColSpan(11):createText("  R1-R3 your ships (xR lost)   C1-C2 the convoy   X/P the enemy seen now   ?X/?P last seen   G gate   S your station"
                .. "   H highway entry   + your satellite   ~ asteroid field.   Each square is 10 km: the digits read like the grid references.",
                { color = C.label, fontsize = K.font(6), wordwrap = true })
            local mapH = mt:getFullHeight() + SY(8)
            ct = tbl(7, { x = cx, y = y + usedH + mapH, width = cw, maxVisibleHeight = math.max(SY(120), h - usedH - mapH) })
            ct:setColWidthPercent(1, 10)
            for i = 2, 6 do ct:setColWidthPercent(i, 15) end
        end
        local hb = ct:addRow(true, { bgColor = C.track })
        hb[1]:setColSpan(7):createText(asc("  THE BATTLE - " .. ((k == 0) and "before the first order" or ("after turn " .. k .. " of " .. n))
            .. " (what their ships could see)"), { color = C.cyan, fontsize = K.font(8) })
        for line in (A.BattleSitrep(stB, (k > 0) and stB.log[#stB.log] or nil) .. "\n"):gmatch("(.-)\n") do
            if line ~= "" then
                local lr = ct:addRow(true, { bgColor = C.clear })
                lr[1]:setColSpan(7):createText(asc("  " .. line), { color = line:find("LOST") and C.red or (line:find("CONTACT") and C.amber or C.soft), fontsize = K.font(7), wordwrap = true })
            end
        end
        else
        local tr0 = ct:addRow(true, { bgColor = C.track })
        tr0[1]:setColSpan(5):createText(asc("  THE CHART - " .. ((k == 0) and "before the first order" or ("after turn " .. k .. " of " .. n))),
            { color = C.cyan, fontsize = K.font(8) })
        tr0[6]:setColSpan(2):createButton({ active = not live, bgColor = ui.examReveal and C.amber or C.panel, highlightColor = C.track })
            :setText(live and "HIDDEN UNTIL THE END" or (ui.examReveal and "HIDE THE RAIDERS" or "REVEAL THE RAIDERS"),
                { halign = "center", color = live and C.grey or (ui.examReveal and C.ink or C.cyan), fontsize = K.font(7) })
        tr0[6].handlers.onClick = act(function() ui.examReveal = not ui.examReveal end)
        local cols = ct:addRow(false, { bgColor = C.clear })
        cols[1]:createText("", { fontsize = K.font(7) })
        for x = 1, KK.size do cols[x + 1]:createText(string.sub("ABCDEF", x, x), { halign = "center", color = C.label, fontsize = K.font(7) }) end
        local TONE = { unknown = C.panel, miss = C.track, hit = { r = 120, g = 36, b = 30, a = 100 }, sunk = { r = 70, g = 20, b = 18, a = 100 },
            convoy = { r = 12, g = 60, b = 92, a = 100 }, lost = { r = 70, g = 20, b = 18, a = 100 }, wake = C.you, raider = C.vacSel, scout = C.watch }
        local TXT = { unknown = C.label, miss = C.grey, hit = C.white, sunk = C.red, convoy = C.cyan, lost = C.red, wake = C.green, raider = C.amber, scout = C.gold }
        local cells = A.ExamBoardCells(rec, k, ui.examReveal and not live)
        for yy = 1, KK.size do
            local r = ct:addRow(false, { bgColor = C.clear })
            r[1]:createText(tostring(yy) .. ((yy == KK.lane) and "  LANE" or ""), { halign = "center", color = (yy == KK.lane) and C.cyan or C.label, fontsize = K.font(7) })
            for x = 1, KK.size do
                local c = cells[yy][x]
                local bg = TONE[c.tone] or C.panel
                if c.tone == "unknown" then
                    bg = (yy == KK.lane) and { r = 11, g = 34, b = 56, a = 100 } or (((x + yy) % 2 == 0) and C.card or C.track)
                end
                if c.struck then bg = { r = 110, g = 30, b = 26, a = 100 } end
                if c.fired then bg = { r = 110, g = 30, b = 26, a = 100 } end
                if c.order then bg = C.lineDim end
                local txt = (c.ch ~= "" and c.ch) or " "
                if c.fired then txt = txt .. " FIRED" end
                r[x + 1]:createText(asc(txt), { halign = "center", color = c.order and C.gold or (TXT[c.tone] or C.label), fontsize = K.font(8),
                    cellBGColor = bg, minRowHeight = SY(24) })
            end
        end
        end   -- CLAUDE EXAM-2 S1b: the grid's chart
        -- the turn bar: before the first order, then each turn (its underline is the examiner's mark)
        local sb = ct:addRow(true, { bgColor = C.clear })
        sb[1]:createButton({ active = k > 0, bgColor = (k == 0) and SEL or C.panel, highlightColor = C.track })
            :setText("|<", { halign = "center", color = C.cyan, fontsize = K.font(8) })
        sb[1].handlers.onClick = act(function() ui.examTurn, ui.examFollow = 0, false end)
        for i = 1, ((rec.kind == "battle") and math.min(6, (A.BATTLE_K and A.BATTLE_K.turns or 8)) or KK.turns) do   -- CLAUDE EXAM-2 S1b: the bar has 6 cells
            local t = rec.turns[i]
            if t then
                local fr = tonumber(t.fr) or 0
                local col = (fr >= 1) and C.green or ((fr <= 0.3) and C.red or C.amber)
                sb[i + 1]:createButton({ active = true, bgColor = (i == k) and SEL or C.panel, highlightColor = C.track })
                    :setText(asc("T" .. i .. " " .. A.SchoolOrderWords(t)), { halign = "center", color = (i == k) and C.value or col, fontsize = K.font(7) })
                sb[i + 1].handlers.onClick = act(function() ui.examTurn, ui.examFollow = i, false end)
            else
                sb[i + 1]:createText(live and (i == n + 1) and "..." or "", { halign = "center", color = C.grey, fontsize = K.font(7) })
            end
        end
        if rec.kind == "battle" then   -- CLAUDE EXAM-2 S1b: turns 7 and 8 of the battle on a second bar row
            local sb2 = ct:addRow(true, { bgColor = C.clear })
            sb2[1]:createText("", {})
            for i = 7, (A.BATTLE_K and A.BATTLE_K.turns or 8) do
                local t = rec.turns[i]
                local cell = sb2[i - 5]
                if t then
                    local fr = tonumber(t.fr) or 0
                    local col = (fr >= 1) and C.green or ((fr <= 0.3) and C.red or C.amber)
                    cell:createButton({ active = true, bgColor = (i == k) and SEL or C.panel, highlightColor = C.track })
                        :setText(asc("T" .. i .. " " .. A.SchoolOrderWords(t)), { halign = "center", color = (i == k) and C.value or col, fontsize = K.font(7) })
                    cell.handlers.onClick = act(function() ui.examTurn, ui.examFollow = i, false end)
                else
                    cell:createText(live and (i == n + 1) and "..." or "", { halign = "center", color = C.grey, fontsize = K.font(7) })
                end
            end
        end
        local lg = ct:addRow(true, { bgColor = C.clear })
        local hull = (rec.kind == "battle") and 0 or A.ExamReplay(rec, k).hull   -- CLAUDE EXAM-2 S1b
        if rec.kind == "battle" then lg[1]:setColSpan(7):createText("  Each turn's mark is its colour: green sound, amber questionable, red unsound.", { color = C.label, fontsize = K.font(7) }) else
        lg[1]:setColSpan(7):createText(asc("  Convoy hull " .. hull .. " of " .. KK.hull .. ".   Gold: the cell ordered that turn."
            .. " S: a scout's count (top-left of its block). Red: fire on the convoy" .. ((ui.examReveal and not live) and "; R: a raider, FIRED: it fired that turn." or ".")),
            { color = C.label, fontsize = K.font(7), wordwrap = true })
        end   -- CLAUDE EXAM-2 S1b
        -- the turn shown: the officer's mind
        local T = A.ExamBoardTurn(rec, k, other)
        local th = ct:addRow(true, { bgColor = C.head })
        th[1]:setColSpan(4):createText(asc("  " .. tostring(T.head or "")), { color = C.value, fontsize = K.font(9) })
        th[5]:setColSpan(3):createText(asc(tostring(T.where or "")), { color = C.soft, fontsize = K.font(7), halign = "right" })
        local orow = ct:addRow(true, { bgColor = C.clear })
        orow[1]:setColSpan(7):createText(asc("  " .. tostring(T.order or "")), { color = C.value, fontsize = K.font(12) })
        for _, l in ipairs(T.lines or {}) do
            local lr = ct:addRow(true, { bgColor = C.clear })
            lr[1]:setColSpan(7):createText(asc("  " .. l.label), { color = C.label, fontsize = K.font(6) })
            local vr = ct:addRow(true, { bgColor = C.clear })
            vr[1]:setColSpan(7):createText(asc("  " .. l.text), { color = tone(l.tone), fontsize = K.font(8), wordwrap = true })
        end
        if T.other then
            local o1 = ct:addRow(true, { bgColor = C.track })
            o1[1]:setColSpan(7):createText(asc("  " .. T.other.head .. ":  " .. T.other.order), { color = C.gold, fontsize = K.font(7) })
            if T.other.why ~= "" then
                local o2 = ct:addRow(true, { bgColor = C.track })
                o2[1]:setColSpan(7):createText(asc("  " .. T.other.why), { color = C.soft, fontsize = K.font(7), wordwrap = true })
            end
            local o3 = ct:addRow(true, { bgColor = C.track })
            o3[1]:setColSpan(7):createText(asc("  " .. T.other.note), { color = C.label, fontsize = K.font(7), wordwrap = true })
        end
        local ar = ct:addRow(true, { bgColor = C.clear })
        ar[1]:setColSpan(3):createButton({ active = A.ExamAsk ~= nil, bgColor = C.btn or C.head, highlightColor = C.track })
            :setText(asc(T.ask or "ASK THEM ABOUT IT"), { halign = "center", color = C.value, fontsize = K.font(7) })
        ar[1].handlers.onClick = act(function()
            local ok, why = A.ExamAsk(rec, k)
            if not ok then ui.msg, ui.msgBad = why, true end
        end)
        ar[4]:setColSpan(4):createText(asc("Hails them with the question ready; they remember the exam."), { color = C.label, fontsize = K.font(7), wordwrap = true })
        end   -- CLAUDE EXAM-2: the transcript / the map
        if hub.keepScroll then hub.keepScroll("examrev|" .. tostring(rec.id) .. "|" .. k, ct) end

        -- RIGHT: the marks and every order
        local pt = tbl(2, { x = rx, y = y, width = rw, maxVisibleHeight = h })
        pt:setColWidthPercent(1, 64)
        local ph = pt:addRow(true, { bgColor = C.head })
        ph[1]:setColSpan(2):createText("  THE MARKS", { color = C.value, fontsize = K.font(10) })
        local M = A.ExamBoardMarks(rec)
        local vr = pt:addRow(true, { bgColor = C.clear })
        vr[1]:setColSpan(2):createText(asc("  " .. M.verdict), { color = tone(M.tone), fontsize = K.font(11) })
        if live then
            local run = A.ExamRunState and A.ExamRunState()
            local w = pt:addRow(true, { bgColor = C.clear })
            w[1]:setColSpan(2):createText(asc("  Turn " .. (n + 1) .. " of " .. ((rec.kind == "battle" and A.BATTLE_K) and A.BATTLE_K.turns or KK.turns) .. ((run and run.waitWhy and not run.busy)
                and " - waiting for the examiners' next sitting." or " - thinking.")), { color = C.amber, fontsize = K.font(7), wordwrap = true })
        end
        for _, l in ipairs(M.lines or {}) do
            local r = pt:addRow(true, { bgColor = C.clear })
            r[1]:createText(asc("  " .. l.k .. " - " .. l.note), { color = C.soft, fontsize = K.font(7), wordwrap = true })
            r[2]:createText(asc(l.v), { color = C.value, fontsize = K.font(8), halign = "right" })
        end
        if M.mark then
            local r = pt:addRow(true, { bgColor = C.clear })
            r[1]:setColSpan(2):createText(asc("  Pass mark " .. M.mark .. ", with the convoy home."), { color = C.label, fontsize = K.font(7) })
        end
        local eh = pt:addRow(true, { bgColor = C.head })
        eh[1]:setColSpan(2):createText("  EVERY ORDER", { color = C.value, fontsize = K.font(10) })
        if rec.compact then   -- an older exam kept short to fit the record (aic_exam.lua ExamCompact)
            local cr = pt:addRow(true, { bgColor = C.clear })
            cr[1]:setColSpan(2):createText(asc("  No longer on file - only each officer's latest exams keep every order (" .. tostring(rec.nT or 0) .. " turns were fought)."),
                { color = C.label, fontsize = K.font(7), wordwrap = true })
        end
        for i, t in ipairs(rec.turns or {}) do
            local fr = tonumber(t.fr) or 0
            local r = pt:addRow(true, { bgColor = (i == k) and C.track or C.clear })
            r[1]:createButton({ active = true, bgColor = (i == k) and SEL or C.panel, highlightColor = C.track })
                :setText(asc("T" .. i .. " " .. A.SchoolOrderWords(t)), { halign = "left", color = C.value, fontsize = K.font(7) })
            r[1].handlers.onClick = act(function() ui.examTurn, ui.examFollow = i, false end)
            r[2]:createText(asc(string.format("%.1f", fr * 40 / KK.turns)), { halign = "right", fontsize = K.font(7),
                color = (fr >= 1) and C.green or ((fr <= 0.3) and C.red or C.amber) })
            local nr = pt:addRow(true, { bgColor = (i == k) and C.track or C.clear })
            nr[1]:setColSpan(2):createText(asc("   " .. tostring(t.note or "")), { color = C.label, fontsize = K.font(6), wordwrap = true })
        end
        -- EXAM-1 S2 THE HEAD OF SCHOOL'S REVIEW (canvas ExamReview.dc.html): this sitting's, or for a re-sit the one that taught the lesson
        local rv = (type(rec.review) == "table" and rec) or (other and type(other.review) == "table" and other) or nil
        local rh = pt:addRow(true, { bgColor = C.head })
        rh[1]:setColSpan(2):createText("  THE HEAD OF SCHOOL'S REVIEW", { color = C.value, fontsize = K.font(10) })
        local function rline(text, col, size)
            local r = pt:addRow(true, { bgColor = C.clear })
            r[1]:setColSpan(2):createText(asc(text), { color = col, fontsize = K.font(size or 7), wordwrap = true })
        end
        if rv then
            local R = rv.review
            rline("  " .. tostring(R.by) .. ((tostring(R.byTitle or "") ~= "") and (", " .. R.byTitle) or "") .. (rv.id ~= rec.id and " - after the first sitting" or ""), C.label, 7)
            rline("  \"" .. tostring(R.words) .. "\"", C.soft, 7)
            rline("  THE LESSON - TAUGHT TO " .. string.upper(tostring(rv.name)), C.green, 6)
            rline("  \"" .. tostring(R.lesson) .. "\"", C.value, 8)
            if R.school then rline("  The school learned from them: \"" .. tostring(R.school) .. "\"", C.gold, 7) end
        elseif rec.reviewState == "waiting" then
            rline("  The head of school is reviewing this exam.", C.amber, 7)
        elseif rec.reviewState == "failed" then
            rline("  The head of school could not settle on a lesson from this exam.", C.grey, 7)
        elseif rec.reviewState == "off" then
            rline("  Not reviewed: the head of school's review was switched off in SETTINGS when this exam ended.", C.grey, 7)
        elseif rec.reviewState == "nohead" then
            rline("  Not reviewed: there was no head of school when this exam ended.", C.grey, 7)
        elseif rec.reviewState == "own" then
            rline("  Not reviewed: the head of school does not review their own exam.", C.grey, 7)
        elseif live then
            -- live #1106b370: it promised a review while the review was switched off
            local hd = A.SchoolHead and A.SchoolHead()
            rline((A.SCHOOL and A.SCHOOL.review == false) and "  No review: the head of school's review is switched off in SETTINGS."
                or (not hd) and "  No head of school to review it - APPOINT one under SCHOOL."
                or (hd.token == rec.tok) and "  No review: the head of school does not review their own exam."
                or "  The head of school reviews the exam when it is over.", (A.SCHOOL and A.SCHOOL.review == false or not hd) and C.grey or C.label, 7)
        else
            rline((A.SchoolHead and A.SchoolHead()) and "  Not reviewed when it ended."   -- an exam from before 371 kept no reason; never guess one
                or "  No head of school to review it - APPOINT one under SCHOOL.", C.grey, 7)
        end
        if hub.keepScroll then hub.keepScroll("examrevr|" .. tostring(rec.id), pt) end
        return
    end

    -- ================================================================ SCHOOL
    local st = tbl(4, { x = cx, y = y, width = cw, maxVisibleHeight = h })
    st:setColWidthPercent(1, 34); st:setColWidthPercent(2, 25); st:setColWidthPercent(3, 25)
    local hr = st:addRow(true, { bgColor = C.head })
    hr[1]:setColSpan(2):createText("  THE FLEET SCHOOL", { color = C.value, fontsize = K.font(10) })
    hr[3]:setColSpan(2):createText("", {})   -- SHOW-DONT-TELL-1 (519)
    -- the officer chosen from their file (EXAM)
    -- S4a ENROL (canvas ENROL AN OFFICER): the officer chosen from their file (EXAM) takes a course
    local courses = A.SchoolCourses and A.SchoolCourses() or {}
    local nplaces = A.SchoolPlaces and A.SchoolPlaces() or 1
    if ui.schoolFor then
        local o = ui.schoolFor
        local armed = ui.pend and ui.pend.kind == "enrol|" .. tostring(o.token)
        local inSchool = A.SchoolCourseOf and A.SchoolCourseOf(o.token)
        local full = #courses >= nplaces
        local posted = A._corps and A._corps.by and A._corps.by[o.token]
        local can = on and not inSchool and not full and A.SchoolEnrol ~= nil
        local r = st:addRow(true, { bgColor = C.track })
        r[1]:setColSpan(2):createText(asc("  ENROL " .. string.upper(tostring(o.name or "")) .. " IN THE FLEET SCHOOL"), { color = C.cyan, fontsize = K.font(8) })
        r[3]:createButton({ active = can, bgColor = armed and C.red or C.panel, highlightColor = C.track })
            :setText(armed and "PRESS AGAIN TO ENROL" or "ENROL", { halign = "center", color = can and C.value or C.grey, fontsize = K.font(8) })
        r[3].handlers.onClick = act(function()
            if not armed then ui.pend = { kind = "enrol|" .. tostring(o.token) }; return end
            ui.pend = nil
            local ok, why = A.SchoolEnrol(o)
            if ok then
                ui.schoolFor, ui.schoolSel = nil, o.token
                local e = A.ExamRunning and A.ExamRunning()
                if e and e.tok == o.token then ui.schoolView, ui.examSel, ui.examTurn, ui.examFollow = "review", e.id, nil, true end
                ui.msg, ui.msgBad = tostring(o.name) .. " is enrolled in the fleet school.", false
            else ui.msg, ui.msgBad = why, true end
        end)
        r[4]:createButton({ active = true, bgColor = C.panel, highlightColor = C.track }):setText("CANCEL", { halign = "center", color = C.label, fontsize = K.font(8) })
        r[4].handlers.onClick = act(function() ui.schoolFor, ui.pend = nil, nil end)
        local nr = st:addRow(true, { bgColor = C.clear })
        local note = (not on) and "Officer exams are switched off in SETTINGS (MILITARY, OFFICERS)."
            or (inSchool and (tostring(o.name) .. " is in school already.")
            or (full and "The school is full - a place frees when a course ends (Places in the school, SETTINGS)."
            or ((posted and (tostring(o.name) .. " leaves their post for the course: the senior officer under them holds it acting (if one is eligible), and their ship is ordered to dock at your HQ or a station you own. They return to the post when the course ends. ")
                or "A first course - they hold no post. ")
                .. (function() local ne, na = 2, 3; if A.SchoolCourseShape then ne, na = A.SchoolCourseShape() end
                    return "The course: " .. ne .. " exam" .. ((ne == 1) and "" or "s") .. ", each on a new chart; a failed exam is reviewed by the head of school and re-sat on the same chart, up to "
                        .. na .. " attempt" .. ((na == 1) and "" or "s") .. ". Every order is kept to replay, with what they were thinking." end)())))
        nr[1]:setColSpan(4):createText(asc("  " .. note), { color = C.label, fontsize = K.font(7), wordwrap = true })
    end
    -- EXAM-1 S2 THE HEAD OF SCHOOL (canvas School.dc.html, left column): who reviews the exams, and what the school teaches
    local head = A.SchoolHead and A.SchoolHead() or nil
    local hsh = st:addRow(true, { bgColor = C.track })
    hsh[1]:setColSpan(3):createText(asc("  HEAD OF SCHOOL" .. (head and ("  -  " .. tostring(head.name) .. ((tostring(head.title or "") ~= "") and (", " .. head.title) or "")) or "")),
        { color = C.cyan, fontsize = K.font(8) })
    hsh[4]:createButton({ active = true, bgColor = ui.schoolPick and SEL or C.panel, highlightColor = C.track })
        :setText(head and (ui.schoolPick and "CLOSE" or "REPLACE") or (ui.schoolPick and "CLOSE" or "APPOINT"), { halign = "center", color = C.cyan, fontsize = K.font(7) })
    hsh[4].handlers.onClick = act(function() ui.schoolPick, ui.pend = not ui.schoolPick, nil end)
    if head and not ui.schoolPick then
        local lines = A.SchoolTeaching and A.SchoolTeaching() or {}
        if #lines == 0 then
            local r = st:addRow(true, { bgColor = C.clear })
            r[1]:setColSpan(4):createText("  Teaches from their own judgement and your fleet doctrine - nothing written of their own yet.", { color = C.label, fontsize = K.font(7), wordwrap = true })
        end
        for _, l in ipairs(lines) do
            local r = st:addRow(true, { bgColor = C.clear })
            r[1]:setColSpan(3):createText(asc("  \"" .. l.t .. "\""), { color = C.value, fontsize = K.font(7), wordwrap = true })
            r[4]:createText(asc(l.from), { color = l.from:find("student", 1, true) and C.gold or C.cyan, fontsize = K.font(6), wordwrap = true })
        end
        local rs = A.SchoolReviewState and A.SchoolReviewState() or { queue = {} }
        local r = st:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(4):createText(asc("  Reviews every exam and teaches one lesson from it, after your fleet doctrine." .. ((#(rs.queue or {}) > 0)
            and ("  Reviewing now: " .. #rs.queue .. (rs.waitWhy and " (waiting for the next sitting)" or "")) or "")
            .. ((A.SCHOOL and A.SCHOOL.review == false) and "  Their review is switched off in SETTINGS." or "")), { color = C.label, fontsize = K.font(6), wordwrap = true })
    elseif not head and not ui.schoolPick then
        local r = st:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(4):createText("  No head of school: exams are marked, but nobody reviews them or teaches a lesson. APPOINT one of your officers.",
            { color = C.label, fontsize = K.font(7), wordwrap = true })
    end
    if ui.schoolPick then
        -- the picker: officers you track, two presses to appoint (the first arms)
        local pick = {}
        for _, o in ipairs(A.CorpsOfficerList and A.CorpsOfficerList(A._corps, A._corpsOfficers) or A._corpsOfficers or {}) do   -- CLAUDE NCM-1 UI
            if type(o) == "table" and o.token and not (head and head.token == o.token) then pick[#pick + 1] = o end
        end
        table.sort(pick, function(a, b) return tostring(a.name) < tostring(b.name) end)
        local pr = st:addRow(true, { bgColor = C.clear })
        pr[1]:setColSpan(4):createText("  Appoint as head of school (press twice):", { color = C.label, fontsize = K.font(7) })
        local row
        for i, o in ipairs(pick) do
            if i > 12 then break end
            if (i - 1) % 4 == 0 then row = st:addRow(true, { bgColor = C.clear }) end
            local c = row[((i - 1) % 4) + 1]
            local armed = ui.pend and ui.pend.kind == "head|" .. tostring(o.token)
            c:createButton({ active = true, bgColor = armed and C.red or C.panel, highlightColor = C.track })
                :setText(asc(armed and "APPOINT?" or tostring(o.name)), { halign = "center", color = C.value, fontsize = K.font(7) })
            c.handlers.onClick = act(function()
                if not armed then ui.pend = { kind = "head|" .. tostring(o.token) }; return end
                ui.pend, ui.schoolPick = nil, false
                local ok, why = A.SchoolAppoint(o)
                ui.msg, ui.msgBad = ok and (tostring(o.name) .. " is head of the fleet school.") or why, not ok
            end)
        end
        if #pick == 0 then
            local r = st:addRow(true, { bgColor = C.clear })
            r[1]:setColSpan(4):createText("  No officer you track to appoint.", { color = C.grey, fontsize = K.font(7) })
        end
    end
    -- S4a IN SCHOOL NOW (canvas): each course - where their post stands, the stage, OPEN THE EXAM, WITHDRAW
    local run = A.ExamRunState and A.ExamRunState()
    local ih = st:addRow(true, { bgColor = C.track })
    ih[1]:setColSpan(3):createText("  IN SCHOOL NOW", { color = C.cyan, fontsize = K.font(8) })
    ih[4]:createText(#courses .. " of " .. nplaces .. " place" .. ((nplaces == 1) and "" or "s") .. " (SETTINGS)", { color = C.label, fontsize = K.font(7), halign = "right" })
    for _, c in ipairs(courses) do
        local r = st:addRow(true, { bgColor = C.clear })
        r[1]:createText(asc("  " .. tostring(c.name)), { color = C.value, fontsize = K.font(8) })
        r[2]:setColSpan(2):createText(asc((c.way == "back")
            and ("off " .. tostring(c.scope) .. (c.acting and (" - " .. tostring(c.acting.n) .. " acting") or " - no one acting")
                .. (c.dock and ("; their ship ordered to dock at " .. tostring(c.dock.name)) or ""))
            or "a first course - no post"), { color = C.label, fontsize = K.font(7), wordwrap = true })
        local exId = c.cur
        r[4]:createButton({ active = exId ~= nil, bgColor = C.panel, highlightColor = C.track })
            :setText("OPEN THE EXAM", { halign = "center", color = exId and C.cyan or C.grey, fontsize = K.font(7) })
        r[4].handlers.onClick = act(function() if exId then ui.schoolView, ui.examSel, ui.examTurn, ui.examFollow = "review", exId, nil, true end end)
        local n = A.SchoolStageN and A.SchoolStageN(c) or 1
        local sit = running and running.tok == c.tok and running or nil
        local now = sit and ("turn " .. (#sit.turns + 1) .. " of " .. ((sit.kind == "battle" and A.BATTLE_K) and A.BATTLE_K.turns or A.EXAM_K.turns) .. ((run and run.waitWhy and not run.busy) and " - waiting for the examiners' next sitting" or " - thinking"))
            or ((c.stage == "review") and "the head of school is reviewing the failed attempt"
            or ((c.stage == "enrolled" or c.stage == "next" or c.stage == "retake" or c.stage == "redo") and "waiting for the examiner (one sitting at a time)" or ""))
        local where = A.SchoolCourseWhere and A.SchoolCourseWhere(c) or ""
        local sr = st:addRow(true, { bgColor = C.clear })
        sr[1]:setColSpan(3):createText(asc("  " .. string.upper(A.SCHOOL_STAGES[n] or "") .. ((where ~= "") and (" - " .. where) or "") .. ((now ~= "") and (" - " .. now) or "")),
            { color = C.amber, fontsize = K.font(7), wordwrap = true })
        local armedW = ui.pend and ui.pend.kind == "withdraw|" .. tostring(c.tok)
        sr[4]:createButton({ active = true, bgColor = armedW and C.red or C.panel, highlightColor = C.track })
            :setText(armedW and "PRESS AGAIN" or "WITHDRAW", { halign = "center", color = armedW and C.value or C.label, fontsize = K.font(7) })
        sr[4].handlers.onClick = act(function()
            if not armedW then ui.pend = { kind = "withdraw|" .. tostring(c.tok) }; return end
            ui.pend = nil
            local ok, why = A.SchoolWithdraw(c.tok)
            ui.msg, ui.msgBad = ok and (tostring(c.name) .. " is withdrawn from the school.") or why, not ok
        end)
    end
    if running and not (A.SchoolCourseOf and A.SchoolCourseOf(running.tok)) then
        -- a sitting outside any course (a re-sit from EDUCATION)
        local r = st:addRow(true, { bgColor = C.clear })
        r[1]:createText(asc("  " .. tostring(running.name)), { color = C.value, fontsize = K.font(8) })
        r[2]:setColSpan(2):createText(asc("a re-sit outside a course - turn " .. (#running.turns + 1) .. " of " .. A.EXAM_K.turns), { color = C.amber, fontsize = K.font(7), wordwrap = true })
        r[4]:createButton({ active = true, bgColor = C.panel, highlightColor = C.track }):setText("OPEN THE EXAM", { halign = "center", color = C.cyan, fontsize = K.font(7) })
        r[4].handlers.onClick = act(function() ui.schoolView, ui.examSel, ui.examTurn = "review", running.id, nil end)
    end
    if #courses == 0 and not running then
        local r = st:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(4):createText("  Nobody is in school.", { color = C.label, fontsize = K.font(7), wordwrap = true })
    elseif #courses >= nplaces then
        local r = st:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(4):createText("  The school is full.", { color = C.label, fontsize = K.font(7), wordwrap = true })
    end
    -- THE SCHOOL'S RECORD
    ui.schoolFilter = ui.schoolFilter or "ALL"
    local rh = st:addRow(true, { bgColor = C.head })
    rh[1]:setColSpan(4):createText("  THE SCHOOL'S RECORD", { color = C.value, fontsize = K.font(9) })
    local fr = st:addRow(true, { bgColor = C.clear })
    for i, f in ipairs(A.SCHOOL_FILTERS) do
        local onf = ui.schoolFilter == f
        fr[i]:createButton({ active = true, bgColor = onf and SEL or C.panel, highlightColor = C.track })
            :setText(f, { halign = "center", color = onf and C.value or C.label, fontsize = K.font(7) })
        fr[i].handlers.onClick = act(function() ui.schoolFilter = f end)
    end
    local ch = st:addRow(false, { bgColor = C.clear })
    for i, t in ipairs({ "  OFFICER", "FIRST SITTING", "RE-SIT", "WHEN" }) do ch[i]:createText(t, { color = C.label, fontsize = K.font(7) }) end
    local rows = A.SchoolRecord(list, ui.schoolFilter)
    if #rows == 0 then
        local r = st:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(4):createText((#list == 0) and "  No exam on record yet." or "  None in this filter.", { color = C.label, fontsize = K.font(7) })
    end
    if not ui.schoolSel and rows[1] then ui.schoolSel = rows[1].tok end
    for _, rw0 in ipairs(rows) do
        local sel = ui.schoolSel == rw0.tok
        local r = st:addRow(true, { bgColor = sel and C.track or C.clear })
        r[1]:createButton({ active = true, bgColor = sel and SEL or C.panel, highlightColor = C.track })
            :setText(asc("  " .. rw0.name), { halign = "left", color = C.value, fontsize = K.font(7) })
        r[1].handlers.onClick = act(function() ui.schoolSel = rw0.tok end)
        r[2]:createText(asc(rw0.first.text), { color = tone(rw0.first.tone), fontsize = K.font(7) })
        r[3]:createText(asc(rw0.resit.text), { color = tone(rw0.resit.tone), fontsize = K.font(7) })
        r[4]:createText(asc(ago(math.max(0, tn - rw0.t))), { color = C.label, fontsize = K.font(7) })
    end
    local sf = st:addRow(true, { bgColor = C.clear })
    sf[1]:setColSpan(4):createText(asc("  SETTINGS > MILITARY > OFFICERS:  Officer exams " .. (on and "ON" or "OFF") .. "   Pass mark "
        .. tostring((A.EXAM and tonumber(A.EXAM.pass)) or 60) .. "   Exams kept per officer " .. tostring((A.EXAM and tonumber(A.EXAM.keep)) or 5)
        .. "   An exam is 6 of the officers' thinking calls, three to a sitting."), { color = C.grey, fontsize = K.font(6), wordwrap = true })
    if hub.keepScroll then hub.keepScroll("school|" .. tostring(ui.schoolFilter), st) end

    -- RIGHT: one officer's EDUCATION
    local pt = tbl(2, { x = rx, y = y, width = rw, maxVisibleHeight = h })
    pt:setColWidthPercent(1, 66)
    local ph = pt:addRow(true, { bgColor = C.head })
    ph[1]:setColSpan(2):createText("  EDUCATION", { color = C.value, fontsize = K.font(10) })
    local E = ui.schoolSel and A.SchoolEducation(ui.schoolSel, list) or nil
    if not E then
        -- live #1106b371: EXAM from an officer's file left the previous officer here; an officer with no exam yet says so
        local fo = ui.schoolFor
        local r = pt:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(2):createText(asc((fo and ui.schoolSel == fo.token) and ("  " .. tostring(fo.name) .. " has not sat an exam yet - ENROL them above.")
            or "  Pick an officer in the record."), { color = C.label, fontsize = K.font(7), wordwrap = true })
        return
    end
    local nr = pt:addRow(true, { bgColor = C.clear })
    nr[1]:setColSpan(2):createText(asc("  " .. E.name .. ((E.title ~= "") and (", " .. E.title) or "")), { color = C.cyan, fontsize = K.font(9) })
    for _, c in ipairs(E.course) do
        local r = pt:addRow(true, { bgColor = C.clear })
        r[1]:createText(asc("  " .. c.step .. " - " .. c.res), { color = tone(c.tone), fontsize = K.font(7), wordwrap = true })
        r[2]:createButton({ active = true, bgColor = C.panel, highlightColor = C.track })
            :setText(c.sitting and "WATCH" or "REPLAY", { halign = "center", color = C.cyan, fontsize = K.font(7) })
        r[2].handlers.onClick = act(function() ui.schoolView, ui.examSel, ui.examTurn = "review", c.id, nil end)
    end
    -- EXAM-1 S2 WHAT THEY TOOK AWAY - NOW IN THEIR DOCTRINE (canvas School.dc.html, right column)
    if E.lesson then
        local lh = pt:addRow(true, { bgColor = C.track })
        lh[1]:setColSpan(2):createText("  WHAT THEY TOOK AWAY - NOW IN THEIR DOCTRINE", { color = C.green, fontsize = K.font(7) })
        local l1 = pt:addRow(true, { bgColor = C.clear })
        l1[1]:setColSpan(2):createText(asc("  \"" .. E.lesson.t .. "\""), { color = C.value, fontsize = K.font(8), wordwrap = true })
        local l2 = pt:addRow(true, { bgColor = C.clear })
        l2[1]:setColSpan(2):createText(asc("  taught by " .. E.lesson.by .. " " .. E.lesson.after .. " - in their file as learned at the fleet school"),
            { color = C.label, fontsize = K.font(6), wordwrap = true })
    end
    if #E.diff > 0 then
        local dh = pt:addRow(true, { bgColor = C.track })
        dh[1]:setColSpan(2):createText("  THE SAME CHART, TWICE", { color = C.gold, fontsize = K.font(7) })
        for _, d in ipairs(E.diff) do
            local r = pt:addRow(true, { bgColor = d.changed and C.watch or C.clear })
            r[1]:setColSpan(2):createText(asc("  " .. d.t .. "  " .. d.first .. "  ->  " .. d.resit), { color = d.changed and C.gold or C.soft, fontsize = K.font(6), wordwrap = true })
        end
    end
    local o = nil
    for _, x in ipairs(A._corpsOfficers or {}) do if type(x) == "table" and x.token == E.tok then o = x end end
    local br = pt:addRow(true, { bgColor = C.clear })
    -- live #1106b364: a re-sit with nothing taught in between replayed the first sitting word for word (the same mind on the same
    -- chart decides the same) - RE-SIT is offered once a lesson has been taught after the last sitting (the head of school's review,
    -- the next part of the school); until then it says so
    if E.lessonSince then
        local canRe = on and E.canResit and not running and o ~= nil
        local armed = ui.pend and ui.pend.kind == "resit|" .. tostring(E.lastId)
        br[1]:createButton({ active = canRe, bgColor = armed and C.red or C.panel, highlightColor = C.track })
            :setText(armed and "PRESS AGAIN TO RE-SIT" or "RE-SIT THE SAME CHART", { halign = "center", color = canRe and (armed and C.value or C.cyan) or C.grey, fontsize = K.font(7) })
        br[1].handlers.onClick = act(function()
            if not armed then ui.pend = { kind = "resit|" .. tostring(E.lastId) }; return end
            ui.pend = nil
            local ok, why = A.ExamStart(o, { resit = E.lastId })
            if ok then
                local e = A.ExamRunning and A.ExamRunning()
                if e then ui.schoolView, ui.examSel, ui.examTurn, ui.examFollow = "review", e.id, nil, true end
            else ui.msg, ui.msgBad = why, true end
        end)
    else
        local why = E.reviewWaiting and "  The head of school is reviewing it: RE-SIT comes after the lesson."
            or ((A.SchoolHead and A.SchoolHead()) and "  RE-SIT comes after a lesson from the head of school." or "  RE-SIT comes after a lesson - APPOINT a head of school.")
        br[1]:createText(why, { color = C.grey, fontsize = K.font(6), wordwrap = true })
    end
    br[2]:createButton({ active = A.ExamAsk ~= nil, bgColor = C.panel, highlightColor = C.track })
        :setText("ASK THEM", { halign = "center", color = C.cyan, fontsize = K.font(7) })
    br[2].handlers.onClick = act(function()
        local ok, why = A.ExamAsk(A.ExamGet(E.lastId), 0)
        if not ok then ui.msg, ui.msgBad = why, true end
    end)
    if not o then
        local r = pt:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(2):createText("  No longer on the roster you track: no re-sit.", { color = C.grey, fontsize = K.font(6), wordwrap = true })
    end
    if hub.keepScroll then hub.keepScroll("schoolr|" .. tostring(ui.schoolSel), pt) end
end

if DebugError then DebugError("[AICHAT][SCHOOL] aic_school_boardui.lua loaded") end
