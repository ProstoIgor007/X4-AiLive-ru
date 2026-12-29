-- aic_school_course.lua - EXAM-1 S4a A COURSE AWAY FROM THE POST (Ken 2026-11-07 ledger SCHOOL-ORDER: "yes"; UI-CANVAS-SCHOOL
-- answer 2: "the officer loses their post ... an acting officer will take their command position while they are in school until
-- they graduate and will be injected back into their previous command position"). Canvas School.dc.html: IN SCHOOL NOW, ENROL.
--
-- A COURSE (Ken 2026-11-07: "you take an exam, the same exam a couple times to see if you improve, but then you take a new exam a
-- couple times to see if you improve ... if I failed one, I could retake it. It's the same exam ... But the next exam is not the
-- same as the first one. So we can maintain a structured improvement."): EXAMS IN A COURSE (setting) different exams, each on a new
-- chart. A failed attempt is reviewed (the head of school's lesson) and RE-SIT on the same chart, up to ATTEMPTS AT EACH EXAM
-- (setting); a pass moves on to the next exam; an exam still failed after its last attempt is failed. All passed = GRADUATED; any
-- failed = FAILED THE COURSE. Either way they return. A failed attempt with no lesson (the review OFF, no head of school, none
-- settled) is not re-sat: without a lesson the same mind replays the same chart word for word.
-- A serving officer leaves their post: the seat succeeds as on a loss (A.CorpsSucceed - the senior subordinate takes it ACTING) and
-- their ship is ordered to dock at your HQ - a real DockAndWait through the shared order wire (A.BuildOrderPayload dock step with
-- the HQ's idcode; MD's AIC ORDERSET resolves it galaxy-wide). When the course ends they return to the post: the acting officer
-- goes back to the seat they came from if it is still free; if you posted someone else meanwhile, your choice stands and the officer
-- awaits a posting. A new lieutenant with no post simply takes the course. WITHDRAW ends a course early the same way.
-- SETTINGS (MILITARY > OFFICERS): "Places in the school" 1*/2/3; "Exams in a course" 2*/3/4; "Attempts at each exam" 3*/6/2.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][SCHOOL] " .. tostring(m)) end end
local function s(v) return (v == nil) and "" or tostring(v) end
local function now() return (GetCurTime and tonumber(GetCurTime())) or 0 end
local function day() return (A.GameDay and A.GameDay()) or 0 end

A.SCHOOL = A.SCHOOL or {}
if A.SCHOOL.places == nil then A.SCHOOL.places = 1 end
if A.SCHOOL.exams == nil then A.SCHOOL.exams = 2 end
if A.SCHOOL.attempts == nil then A.SCHOOL.attempts = 3 end
A._school = A._school or { head = nil, doctrine = {}, queue = {} }
A._school.courses = A._school.courses or {}

local function clamp(v, d, lo, hi) local n = math.floor(tonumber(v) or d); return (n < lo) and lo or ((n > hi) and hi or n) end
-- read where they are used, every time (never a copy taken at load)
local function places()
    return clamp(A.SCHOOL.places, 1, 1, 3)
end
local function examsPer()
    return clamp(tonumber(A.SCHOOL.exams), 2, 1, 4)
end
local function attempts()
    return clamp(tonumber(A.SCHOOL.attempts), 3, 1, 6)
end
function A.SchoolPlaces() return places() end
function A.SchoolCourseShape() return examsPer(), attempts() end
local function examsOn() return A.EXAM == nil or (A.EXAM.on ~= false and A.EXAM.on ~= 0) end
local function save() if A.SchoolSave then A.SchoolSave() end end
local function refresh()
    local hub = rawget(_G, "AIC_Hub_Menu")
    if hub and hub.active and hub.tab == "CORPS" and hub.refresh then pcall(hub.refresh) end
end
-- CLAUDE VOICE-ALL V2: v = { tok, name, brief, key } - the officer it is about tells it in their own words; the plain line is the fallback
local function notice(title, body, v)
    if v and A.Voice then
        A.Voice({ family = "school", speaker = { token = v.tok, name = v.name, role = "an officer of the commander's fleet", officer = true },
            facts = A.VoiceFacts and A.VoiceFacts(body) or { body }, brief = v.brief, plain = { title = title, body = body, sender = "Fleet school" }, record = body,
            sender = v.name, key = v.key })
        return
    end
    pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = title, sender = "Fleet school", priority = "normal", cmdid = "", body = body }) end)
end
local function fact(tok, text, w)
    if A.WithCard and A.AddCardFact and s(tok) ~= "" then pcall(A.WithCard, tok, function(c) A.AddCardFact(c, text, "game_observed", w or 11, "career") end) end
end

-- ---------------------------------------------------------------- the courses (kept on the school's own card, aic_school)
function A.SchoolCourses()
    local out = {}
    A._school.courses = A._school.courses or {}   -- a store from before S4a has none
    for _, c in pairs(A._school.courses) do if type(c) == "table" and c.stage ~= "done" then out[#out + 1] = c end end
    table.sort(out, function(a, b) return (tonumber(a.t0) or 0) < (tonumber(b.t0) or 0) end)
    return out
end
function A.SchoolCourseOf(tok)
    local c = (A._school.courses or {})[s(tok)]
    return (type(c) == "table" and c.stage ~= "done") and c or nil
end
-- pure: the canvas stages (School.dc.html ST) -> index 1..5
A.SCHOOL_STAGES = { "ENROLLED", "EXAM", "REVIEW", "RE-SIT", "GRADUATED" }
function A.SchoolStageN(c)
    local st = s(c and c.stage)
    if st == "review" then return 3 end
    if st == "retake" or (st == "sitting" and (tonumber(c.att) or 1) > 1) then return 4 end
    if st == "sitting" then return 2 end
    if st == "done" or st == "end" then return 5 end
    return 1
end
-- pure: one line for where a course stands -> "exam 1 of 2, attempt 2 of 3"
function A.SchoolCourseWhere(c)
    if type(c) ~= "table" or (tonumber(c.k) or 0) < 1 then return "" end
    local n, m = examsPer(), attempts()
    return "exam " .. c.k .. " of " .. n .. ", attempt " .. (tonumber(c.att) or 1) .. " of " .. m
end

-- ---------------------------------------------------------------- your HQ (vanilla GetHQs("player"), as the player-info menu reads it)
local okffi, ffi = pcall(require, "ffi")
local C = (okffi and ffi) and ffi.C or nil
if okffi and ffi then
    pcall(ffi.cdef, "uint32_t GetNumHQs(const char* factionid);")
    pcall(ffi.cdef, "uint32_t GetHQs(UniverseID* result, uint32_t resultlen, const char* factionid);")
    pcall(ffi.cdef, "const char* GetObjectIDCode(UniverseID objectid);")
    pcall(ffi.cdef, "uint32_t GetNumAllFactionStations(const char* factionid);")
    pcall(ffi.cdef, "uint32_t GetAllFactionStations(UniverseID* result, uint32_t resultlen, const char* factionid);")
end
local function stationOf(id)
    local code = ffi.string(C.GetObjectIDCode(id))
    if code == "" then return nil end
    local nm = GetComponentData and GetComponentData(id, "name") or nil
    local sec = GetComponentData and GetComponentData(id, "sector") or nil
    return { id = code, name = (s(nm) ~= "") and s(nm) or code, sector = s(sec) }
end
-- where the ship docks: your HQ (vanilla GetHQs("player")); with no HQ (live #1106b373: a creative start has none) a station you
-- own - one in the officer's own sector first (vanilla GetAllFactionStations("player"), as the player-info menu reads it)
-- -> { id = idcode, name, kind = "hq" | "station" } | nil (you own no station: the ship stays where it is, and the notice says so)
function A.SchoolHQ(sector)
    if not (C and ffi) then return nil end
    local ok, hq = pcall(function()
        local n = tonumber(C.GetNumHQs("player")) or 0
        if n > 0 then
            local buf = ffi.new("UniverseID[?]", n)
            n = tonumber(C.GetHQs(buf, n, "player")) or 0
            if n > 0 then
                local st = stationOf(ConvertStringTo64Bit(tostring(buf[0])))
                if st then st.kind = "hq"; return st end
            end
        end
        local m = tonumber(C.GetNumAllFactionStations("player")) or 0
        if m < 1 then return nil end
        local buf = ffi.new("UniverseID[?]", m)
        m = tonumber(C.GetAllFactionStations(buf, m, "player")) or 0
        local first
        for i = 0, m - 1 do
            local st = stationOf(ConvertStringTo64Bit(tostring(buf[i])))
            if st then
                st.kind = "station"
                if s(sector) ~= "" and st.sector == s(sector) then return st end
                first = first or st
            end
        end
        return first
    end)
    return ok and hq or nil
end

local function rosterO(tok)
    for _, x in ipairs(A._corpsOfficers or {}) do if type(x) == "table" and x.token == tok then return x end end
end
local function asO(c) return rosterO(c.tok) or { token = c.tok, seed = c.seed, name = c.name } end

-- ---------------------------------------------------------------- ENROL
function A.SchoolEnrol(o)
    if not examsOn() then return false, "Officer exams are switched off in SETTINGS (MILITARY, OFFICERS)." end
    if type(o) ~= "table" or s(o.token) == "" then return false, "No officer to enrol." end
    if A.CorpsOutsideNavy and A.CorpsOutsideNavy(o) then return false, s(o.name) .. " flies as civilian crew - the school is for the navy." end   -- CIVIL-CREW-2
    local tok = s(o.token)
    if A.SchoolCourseOf(tok) then return false, s(o.name) .. " is in school already." end
    local head = A._school.head
    if head and head.token == tok then return false, "The head of school teaches here - they cannot enrol in their own school." end
    if #A.SchoolCourses() >= places() then return false, "The school is full - a place frees when a course ends (Places in the school, SETTINGS)." end
    local c = { tok = tok, seed = s(o.seed), name = (s(o.name) ~= "") and s(o.name) or "an officer", t0 = now(), stage = "enrolled", way = "new",
        k = 0, att = 0, res = {} }
    local st = A._corps
    local bid = (type(st) == "table" and type(st.by) == "table") and st.by[tok] or nil
    if bid and A.CorpsSucceed then
        local L = A.CorpsLayout and A.CorpsLayout()
        local b = L and L.byId and L.byId[bid]
        local occ = st.seat[bid]
        local before = {}
        for k, v in pairs(st.seat) do before[k] = v end
        -- the seat succeeds as on a loss: the senior subordinate takes it ACTING (the corps' own transaction)
        local res = A.CorpsSucceed(st, bid, day(), "attending the fleet school")
        if not res then return false, "Their post could not be handed over." end
        if A.CorpsSave then A.CorpsSave() end
        c.way, c.bid, c.scope = "back", bid, (b and b.scope) and s(b.scope) or s(bid)
        c.wasActing, c.rank, c.ship, c.shipName = (occ and occ.a) and true or false, occ and occ.r or nil, s(occ and occ.sid), s(occ and occ.s)
        -- live #1107b374: the seat kept the class name from before the ship was christened ("Dragon Raider"); the roster has its name ("Acheron")
        local ro0 = rosterO(tok)
        if ro0 and s(ro0.ship) ~= "" and (s(ro0.id) == "" or s(ro0.id) == c.ship) then c.shipName = s(ro0.ship) end
        -- live #1106b373: the return re-appointed through today's eligibility and refused ("rank too low for a Captain billet") - the
        -- seat is kept exactly as it was (acting, waiver and all) and given back, never re-judged (Ken: "injected back into their
        -- previous command position")
        local function copy(t) local o = {}; for k, v in pairs(t or {}) do o[k] = v end; return o end
        c.occ = copy(occ)
        if res.acting then
            c.acting, c.from = { t = s(res.acting.t), n = s(res.acting.n) }, res.from
            local was = res.from and before[res.from]
            c.fromActing = (was and was.a) and true or false
            c.fromOcc = was and copy(was) or nil
        end
        -- their ship is ordered to dock at your HQ (a real DockAndWait: the shared order wire, MD resolves the idcode galaxy-wide)
        local ro = rosterO(tok)
        local hq = A.SchoolHQ and A.SchoolHQ((ro and ro.sector) or o.sector)
        if c.ship ~= "" and hq and A.BuildOrderPayload then
            local p = A.BuildOrderPayload({ { verb = "dock", target = hq.id } }, c.ship)
            local okE = pcall(function() AddUITriggeredEvent("ai_influence", "player_orders", p) end)
            if okE then c.dock = { id = hq.id, name = hq.name } end
            log("SCHOOL DOCK " .. c.shipName .. " (" .. c.ship .. ") -> " .. hq.name .. " (" .. hq.id .. ")" .. (okE and " - ordered" or " - the order could not be sent"))
        elseif c.ship ~= "" then
            log("SCHOOL DOCK none for " .. c.shipName .. " (" .. c.ship .. ") - you have no headquarters and own no station; the ship stays where it is")
        end
        fact(tok, "[school] The commander sent me back to the fleet school: I left " .. c.scope
            .. (c.acting and (", which " .. c.acting.n .. " holds acting") or "") .. " until my course ends.", 11)
        if c.acting then fact(c.acting.t, "[records] I took ACTING command of " .. c.scope .. " while " .. c.name .. " is at the fleet school.", 11) end
    end
    A._school.courses = A._school.courses or {}
    A._school.courses[tok] = c
    save()
    log("SCHOOL ENROL " .. c.name .. " (" .. tok .. ") - " .. examsPer() .. " exam(s), up to " .. attempts() .. " attempt(s) each; " .. ((c.way == "back")
        and ("left " .. c.scope .. (c.acting and (", " .. c.acting.n .. " acting") or ", no one eligible - the post answers to the next above")) or "no post: a first course"))
    notice("IN SCHOOL - " .. c.name, (c.way == "back")
        and (c.name .. " leaves " .. c.scope .. " for the fleet school. "
            .. (c.acting and (c.acting.n .. " holds it ACTING until the course ends.") or "No officer is eligible to take it; it answers to the next officer above until they return.")
            .. (c.dock and (" Their ship, the " .. c.shipName .. ", is ordered to dock at " .. c.dock.name .. ".")
                or ((c.ship ~= "") and (" You have no headquarters and own no station, so the " .. c.shipName .. " stays where it is.") or ""))
            .. " The course: " .. examsPer() .. " exams on new charts; a failed exam is reviewed and re-sat, up to " .. attempts() .. " attempts.")
        or (c.name .. " starts a course at the fleet school: " .. examsPer() .. " exams on new charts; a failed exam is reviewed and re-sat, up to " .. attempts() .. " attempts."),
        { tok = tok, name = c.name,
          brief = (c.way == "back") and ("The commander has sent you back to the fleet school, and you leave your post, " .. s(c.scope) .. ", for the course.")
              or "The commander has sent you to the fleet school for your first course." })
    A.SchoolCoursePoll()
    refresh()
    return true
end

-- ---------------------------------------------------------------- back to the post
-- the seat as it was when they left (kept at enrol), given back unchanged: a return, not a new appointment. -> ok
local function restoreSeat(st, bid, rec, tok, name, scope, d)
    if type(rec) ~= "table" or s(rec.t) ~= s(tok) or st.seat[bid] then return false end
    if st.by[tok] and st.by[tok] ~= bid then return false end   -- posted elsewhere meanwhile: that posting stands
    local o = {}
    for k, v in pairs(rec) do o[k] = v end
    st.seat[bid], st.by[tok] = o, bid
    table.insert(st.log, 1, { d = d, what = "returned to " .. s(scope) .. " (from the fleet school)", who = s(name) })
    while #st.log > 40 do table.remove(st.log) end
    return true
end
-- -> text for the notice, returned (bool)
local function backToPost(c)
    if c.way ~= "back" or not c.bid then return "", false end
    local st = A._corps
    if type(st) ~= "table" or not (A.CorpsAssign and A.CorpsRelieve) then return " Their post could not be checked - the Officer Corps is not loaded.", false end
    local occ = st.seat[c.bid]
    local d = day()
    local actingHere = c.acting and occ and occ.t == c.acting.t
    if occ and not actingHere then
        return " " .. s(occ.n) .. " was posted to " .. c.scope .. " meanwhile: your choice stands, and " .. c.name .. " awaits a posting.", false
    end
    local tail = ""
    if actingHere then
        local back = false
        if c.from and not st.seat[c.from] then
            st.seat[c.bid], st.by[occ.t] = nil, nil
            local fromScope = (A.CorpsLayout and A.CorpsLayout().byId[c.from] or {}).scope
            back = restoreSeat(st, c.from, c.fromOcc, occ.t, occ.n, fromScope or c.from, d)
                or (A.CorpsAssign(st, c.from, { token = occ.t, rank = occ.r, name = occ.n, ship = occ.s, id = occ.sid }, c.fromActing, d) and true or false)
            if back then tail = " " .. s(occ.n) .. " returns to the post they held before."
            else st.seat[c.bid], st.by[occ.t] = occ, c.bid end   -- could not: put them back where they were for the step below
        end
        if not back and st.seat[c.bid] and st.seat[c.bid].t == occ.t then   -- they could not go back: they step aside, unposted
            A.CorpsRelieve(st, c.bid, c.name .. " returned from the fleet school", d)
            tail = " " .. s(occ.n) .. " steps aside and awaits a posting (the post they held before is filled)."
        end
        fact(occ.t, "[records] I handed command of " .. c.scope .. " back to " .. c.name .. " when they returned from the fleet school.", 10)
    end
    local okP, why = restoreSeat(st, c.bid, c.occ, c.tok, c.name, c.scope, d), nil
    if not okP and not c.occ then   -- a course from before the seat was kept: the corps' own appointment, as before
        okP, why = A.CorpsAssign(st, c.bid, { token = c.tok, rank = c.rank, name = c.name, ship = c.shipName, id = c.ship }, c.wasActing, d)
    elseif not okP then
        why = (st.by[c.tok] and st.by[c.tok] ~= c.bid) and "they were posted elsewhere meanwhile" or "the post is not free"
    end
    if A.CorpsSave then A.CorpsSave() end
    if not okP then return tail .. " They could not be given back " .. c.scope .. " (" .. s(why) .. ") and await a posting.", false end
    return " They return to " .. c.scope .. "." .. tail, true
end

-- pure: the course's record, exam by exam -> "exam 1 PASSED 77 on attempt 2; exam 2 FAILED after 3 attempts (best 45)"
local ORD = { "1st", "2nd", "3rd", "4th", "5th", "6th" }
function A.SchoolCourseRecord(c)
    local parts, failed = {}, 0
    for i, e in ipairs(type(c) == "table" and type(c.res) == "table" and c.res or {}) do
        if e.passed then parts[#parts + 1] = "exam " .. i .. " PASSED " .. s(e.score) .. ((tonumber(e.tries) or 1) > 1 and (" on the " .. (ORD[tonumber(e.tries)] or e.tries) .. " attempt") or " first time")
        elseif e.done then
            failed = failed + 1
            parts[#parts + 1] = "exam " .. i .. " FAILED" .. (e.noLesson and " (no lesson to re-sit with)" or (" after " .. s(e.tries) .. " attempt" .. ((tonumber(e.tries) or 1) == 1 and "" or "s")))
                .. " (best " .. s(e.best or e.score) .. ")"
        end
    end
    return table.concat(parts, "; "), failed
end

-- kind "end" (the course ran its exams) | "withdrawn"
local function endCourse(c, kind)
    c.stage, c.t1 = "done", now()
    local post, returned = backToPost(c)
    local rec, failed = A.SchoolCourseRecord(c)
    local verdict = (kind == "withdrawn") and "withdrawn" or ((failed > 0) and "failed" or "graduated")
    c.ended = verdict
    local lessons = {}
    for _, e in ipairs(c.res or {}) do for _, id in ipairs(e.ids or {}) do
        local r = A.ExamGet and A.ExamGet(id)
        if r and r.lesson and s(r.lesson.t) ~= "" then lessons[#lessons + 1] = "\"" .. s(r.lesson.t) .. "\"" end
    end end
    local head = (verdict == "withdrawn") and " is withdrawn from the fleet school by your order." or ((verdict == "failed") and " fails the course at the fleet school." or " graduates from the fleet school.")
    local body = c.name .. head .. ((rec ~= "") and (" " .. rec:gsub("^%l", string.upper) .. ".") or "")
        .. ((#lessons > 0) and (" Lessons taken: " .. table.concat(lessons, " ")) or "") .. post
        .. ((c.dock) and (" The " .. c.shipName .. " stays docked at " .. c.dock.name .. " until it is ordered out.") or "")
    log("SCHOOL " .. string.upper(verdict) .. " " .. c.name .. " - " .. ((rec ~= "") and rec or "no exam finished") .. " |" .. post)
    fact(c.tok, "[school] " .. ((verdict == "withdrawn") and "I was withdrawn from the fleet school before my course ended."
        or ((verdict == "failed") and "I failed my course at the fleet school." or "I graduated from the fleet school."))
        .. ((rec ~= "") and (" " .. rec .. ".") or "") .. (returned and (" I returned to " .. c.scope .. ".") or ""), 11)
    notice(((verdict == "withdrawn") and "WITHDRAWN - " or ((verdict == "failed") and "FAILED THE COURSE - " or "GRADUATED - ")) .. c.name, body,
        { tok = c.tok, name = c.name,   -- no key: two different courses read differently; a true repeat is the same text
          brief = (verdict == "withdrawn") and "The commander has withdrawn you from the fleet school before your course ended." or ((verdict == "failed")
              and "You have just failed your course at the fleet school." or "You have just graduated from the fleet school.") })
    A._school.courses[c.tok] = nil
    save()
    refresh()
end

function A.SchoolWithdraw(tok)
    local c = A.SchoolCourseOf(tok)
    if not c then return false, "They are not in school." end
    local running = A.ExamRunning and A.ExamRunning()
    if running and s(running.tok) == c.tok and A.ExamStop then A.ExamStop("withdrawn from the fleet school by the commander") end
    endCourse(c, "withdrawn")
    return true
end

-- ---------------------------------------------------------------- the course moves on (AIChat.poll, and when called)
local function nextOrEnd(c) c.stage = ((tonumber(c.k) or 0) >= examsPer()) and "end" or "next" end
function A.SchoolCoursePoll()
    local list = A.SchoolCourses()
    if #list == 0 or not examsOn() then return end
    for _, c in ipairs(list) do
        c.res = c.res or {}
        if c.stage == "sitting" then
            local r = A.ExamGet and A.ExamGet(c.cur)
            local e = c.res[c.k]
            if not r or r.state == "stopped" then
                -- the attempt was lost or stopped (exams switched off): the same attempt is sat again on the same chart
                c.att = math.max(0, (tonumber(c.att) or 1) - 1)
                c.stage = (r and c.cur) and "retake" or ((c.att > 0) and "retake" or "redo")
                save()
            elseif r.state == "done" and e then
                local sc = r.score or (A.ExamMarks and A.ExamMarks(r)) or {}
                e.tries, e.score = c.att, tonumber(sc.total) or 0
                e.best = math.max(tonumber(e.best) or 0, e.score)
                if sc.pass then
                    e.passed, e.done = true, true
                    nextOrEnd(c)
                elseif c.att >= attempts() then
                    e.done = true   -- failed after its last attempt
                    nextOrEnd(c)
                else
                    c.stage = "review"   -- a failed attempt: the head of school's lesson, then the same exam again
                end
                save()
            end
        end
        if c.stage == "review" then
            local r = A.ExamGet and A.ExamGet(c.cur)
            local rs = r and r.reviewState
            if r and r.lesson and rs == "done" then
                c.stage = "retake"
                save()
            elseif rs ~= "waiting" then
                -- no lesson: a re-sit would replay word for word - the exam is failed here
                local e = c.res[c.k]
                if e then e.done, e.noLesson = true, true end
                nextOrEnd(c)
                save()
            end
        end
        if c.stage == "end" then return endCourse(c, "end") end
        if (c.stage == "enrolled" or c.stage == "next" or c.stage == "retake" or c.stage == "redo") and not (A.ExamRunning and A.ExamRunning()) and A.ExamStart then
            -- one sitting at a time, the oldest course first. A re-sit is the same chart; the next exam is a NEW chart.
            local again = (c.stage == "retake") and c.cur
            local ok = A.ExamStart(asO(c), again and { resit = c.cur } or nil)
            if ok then
                local r = A.ExamRunning and A.ExamRunning()
                if again then
                    c.att = (tonumber(c.att) or 0) + 1
                else
                    if c.stage ~= "redo" then c.k = (tonumber(c.k) or 0) + 1 end
                    c.att = 1
                    c.res[c.k] = c.res[c.k] or {}
                end
                local e = c.res[c.k]
                e.ids = e.ids or {}
                if r then e.ids[#e.ids + 1] = r.id; r.course = c.way end
                c.cur, c.stage = r and r.id or c.cur, "sitting"
                log("SCHOOL " .. c.name .. " sits " .. A.SchoolCourseWhere(c) .. (again and " (the same chart)" or " (a new chart)"))
                save()
                refresh()
            end
            return
        end
    end
end

if RegisterEvent then RegisterEvent("AIChat.poll", function() local ok, e = pcall(A.SchoolCoursePoll); if not ok then log("course poll error: " .. tostring(e)) end end) end
log("aic_school_course.lua loaded (" .. places() .. " place(s), " .. examsPer() .. " exam(s) a course, " .. attempts() .. " attempt(s) each)")
