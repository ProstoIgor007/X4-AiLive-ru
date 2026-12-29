-- aic_school.lua - EXAM-1 S2 THE HEAD OF SCHOOL AND THE LESSON (Ken 2026-11-07: "I approve your recommendations" - the order: the
-- head of school's review and lesson, then the re-sit, the measurable proof that a lesson changes the orders on the same chart).
-- Canvas School.dc.html / ExamReview.dc.html (ledger UI-CANVAS-SCHOOL, answered).
--
-- THE HEAD OF SCHOOL: an officer the player appoints (CORPS > SCHOOL). Their own doctrine (their card) and the school's doctrine
-- (lessons the school has learned - from students who beat the examiner) shape what they teach, after your fleet doctrine.
-- THE REVIEW: when an exam ends, the head of school reads it - every order, what it did, what the student was thinking, the
-- examiner's marks - and writes ONE review to the student and ONE lesson: a general rule (never a cell), which the student now holds
-- as doctrine "learned at the fleet school" (LearnDoctrine, src school). One model call, category careers, through the governor
-- (held: it waits and is asked again at the poll). The head of school never reviews their own exam.
-- THE SCHOOL LEARNS: when a student passes at 85 or more, the review may name a rule the school should teach - it joins the school's
-- doctrine, "learned from a student".
-- THEN: RE-SIT the same chart (aic_exam.lua) - the same mind with one new lesson on the same chart; a changed order is the lesson's.
-- SETTINGS (MILITARY > OFFICERS): "The head of school's review" ON*/OFF. OFF: no review is asked, no lesson taught; the record stays.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][SCHOOL] " .. tostring(m)) end end
local function s(v) return (v == nil) and "" or tostring(v) end
local function now() return (GetCurTime and tonumber(GetCurTime())) or 0 end
local function rnow() return (GetCurRealTime and tonumber(GetCurRealTime())) or 0 end

A.SCHOOL = A.SCHOOL or {}
if A.SCHOOL.review == nil then A.SCHOOL.review = true end
A.SCHOOL_K = { maxTok = 1200, retryReal = 30, tries = 2, beat = 85, docMax = 8, lessonMin = 12, lessonMax = 200, wordsMax = 420 }
local K = A.SCHOOL_K

local function reviewOn()   -- read where it is used, every time
    return A.SCHOOL.review ~= false and A.SCHOOL.review ~= 0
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

-- ---------------------------------------------------------------- the store (its own guarded card)
local TOKEN = "aic_school"
A._school = A._school or { head = nil, doctrine = {}, queue = {} }
local function save()
    if not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    c.v, c.head, c.doctrine, c.queue = 1, A._school.head, A._school.doctrine, A._school.queue
    c.courses = A._school.courses or {}   -- S4a the courses under way (aic_school_course.lua)
    A.StoreCard(TOKEN, c)
end
A.SchoolSave = save
local readHead   -- below: the head's own doctrine for the board
local headCheckAt = 0   -- SCHOOL-STAFF part 1: the poll looks at the head every 30 real seconds
function A.SchoolHydrate()
    if A._schoolHydrated or not A.LoadCard then return end
    A._schoolHydrated = true
    A.LoadCard(TOKEN, function(card)
        if type(card) == "table" then
            if type(card.head) == "table" and not A._school.head then A._school.head = card.head end
            if type(card.doctrine) == "table" and #A._school.doctrine == 0 then A._school.doctrine = card.doctrine end
            if type(card.queue) == "table" then for _, id in ipairs(card.queue) do A._school.queue[#A._school.queue + 1] = id end end
            A._school.courses = A._school.courses or {}
            if type(card.courses) == "table" then
                for k, v in pairs(card.courses) do if type(v) == "table" and v.stage ~= "done" and not A._school.courses[k] then A._school.courses[k] = v end end
            end
        end
        readHead()
        local nc = 0
        for _ in pairs(A._school.courses or {}) do nc = nc + 1 end
        log("school restored: head " .. s(A._school.head and A._school.head.name or "none") .. ", " .. #A._school.doctrine .. " school lesson(s), "
            .. #A._school.queue .. " review(s) waiting, " .. nc .. " in school")
    end)
end
local function refresh()
    local hub = rawget(_G, "AIC_Hub_Menu")
    if hub and hub.active and hub.tab == "CORPS" and hub.refresh then pcall(hub.refresh) end
end
-- the head of school's own doctrine, read from their card for the board (in memory only; re-read on appointment and at load)
readHead = function()
    local h = A._school.head
    if not (h and A.LoadCard) then A._school.headCard = nil; return end
    A.LoadCard(h.token, function(c) if A._school.head == h then A._school.headCard = c; refresh() end end)
end
function A.SchoolTeaching() return A.SchoolDoctrineLines(A._school.headCard, A._school.doctrine) end

-- ---------------------------------------------------------------- the head of school
function A.SchoolHead() return A._school.head end
-- SCHOOL-STAFF part 1 (Ken 2026-11-07; the defect: nothing checked the head was still serving, so a head who died or left the
-- corps would go on "writing" reviews in their voice): the post falls vacant once the corps roster is read and the head is not on
-- it - recorded, announced in-world (every loss the mod sees is announced), reviews wait for a new head. -> the head, or nil
function A.SchoolHeadCheck()
    local head = A._school.head
    if not head then return nil end
    local roster = A._corpsOfficers
    if type(roster) ~= "table" or #roster == 0 then return head end   -- the roster is not read yet: no verdict
    for _, o in ipairs(roster) do if type(o) == "table" and s(o.token) == s(head.token) then return head end end
    A._school.head = nil
    A._school.lastHead = { token = head.token, name = head.name, left = now(), why = "no longer in the corps" }
    save()
    log("HEAD OF SCHOOL VACANT - " .. s(head.name) .. " is no longer in the corps; reviews wait for a new head")
    local nbody = s(head.name) .. " no longer heads the fleet school: they are no longer in your corps."
        .. " Exams are still set and marked; the reviews and lessons wait until a new head is appointed (CORPS, SCHOOL)."
    if A.Voice then   -- CLAUDE VOICE-ALL V2: the school's registrar tells it (no person heads the school now)
        A.Voice({ family = "school", speaker = { name = "The registrar of the fleet school", role = "who keeps the school's rolls" },
            facts = A.VoiceFacts(nbody), brief = "The fleet school has lost its head; exams go on, but nobody reviews them or teaches their lessons until the commander appoints one.",
            plain = { title = "FLEET SCHOOL - NO HEAD", body = nbody, sender = "Fleet school" }, record = nbody, sender = "Fleet school", key = "school_nohead|" .. s(head.token) })
    else
        pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = "FLEET SCHOOL - NO HEAD", sender = "Fleet school",
            priority = "normal", cmdid = "", body = nbody }) end)
    end
    if A.SchoolBoardRefresh then pcall(A.SchoolBoardRefresh) end
    return nil
end
function A.SchoolAppoint(o)
    if type(o) ~= "table" or s(o.token) == "" then return false, "No officer to appoint." end
    local rank = (A.CorpsRankOf and A._rankRegistry) and (function() local ok, r = pcall(A.CorpsRankOf, o, A._rankRegistry); return ok and r or nil end)() or nil
    local prev = A._school.head
    A._school.head = { token = s(o.token), seed = s(o.seed), name = s(o.name), title = (rank and A.CorpsTitle) and s(A.CorpsTitle(rank)) or "", t = now() }
    save()
    readHead()
    log("HEAD OF SCHOOL " .. s(o.name) .. ((prev and prev.token ~= o.token) and (" (was " .. s(prev.name) .. ")") or ""))
    if A.WithCard then
        pcall(A.WithCard, o.token, function(c) if A.AddCardFact then
            A.AddCardFact(c, "[school] The commander appointed me head of the fleet school: I review the officers' exams and teach each one lesson.", "game_observed", 11, "career")
        end end)
    end
    local hbody = s(o.name) .. " is appointed head of the fleet school. They will review every exam and teach one lesson from it."
    if A.Voice then   -- CLAUDE VOICE-ALL V2: the new head answers the appointment in their own words
        A.Voice({ family = "school", speaker = { token = o.token, name = s(o.name), role = "the new head of the fleet school", officer = true },
            facts = { "The commander has just appointed you head of the fleet school.", "You will review every officer's exam and teach each of them one lesson from it." },
            brief = "The commander has just given you the fleet school - its exams, its reviews and its lessons are now yours.",
            plain = { title = "HEAD OF SCHOOL - " .. s(o.name), body = hbody, sender = "Fleet school" }, record = hbody, sender = s(o.name), key = "school_head|" .. s(o.token) })
    else
        pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = "HEAD OF SCHOOL - " .. s(o.name), sender = "Fleet school",
            priority = "normal", cmdid = "", body = hbody }) end)
    end
    refresh()
    return true
end

-- pure: the school's doctrine and the head's own lessons, each with where it came from -> { { t, from }, ... }
function A.SchoolDoctrineLines(headCard, schoolDoc)
    local out = {}
    for _, d in ipairs(type(headCard) == "table" and type(headCard.doctrine) == "table" and headCard.doctrine or {}) do
        if #out < K.docMax and s(d.t) ~= "" then out[#out + 1] = { t = clean(d.t, 160), from = (d.src == "temperament") and "their own conviction" or "their own doctrine" } end
    end
    for _, d in ipairs(type(schoolDoc) == "table" and schoolDoc or {}) do
        if #out < K.docMax and s(d.t) ~= "" then out[#out + 1] = { t = clean(d.t, 160), from = "learned from a student - " .. s(d.by) } end
    end
    return out
end

-- ---------------------------------------------------------------- the review (pure parts)
-- pure: the review prompt for exam rec by the head (persona = { name, title, temper, docs, fleet })
function A.SchoolReviewPrompt(rec, persona)
    persona = type(persona) == "table" and persona or {}
    local sc = rec.score or A.ExamMarks(rec)
    local turns = {}
    for i, tr in ipairs(rec.turns or {}) do
        turns[#turns + 1] = A.ExamTurnText(tr, i) .. ((s(tr.why) ~= "") and (" Their thinking: \"" .. clean(tr.why, 160) .. "\"") or " (no reason given)")
            .. " Examiner: " .. s(tr.note)
    end
    local dl = {}
    for _, d in ipairs(type(persona.docs) == "table" and persona.docs or {}) do dl[#dl + 1] = "- \"" .. s(d.t) .. "\" (" .. s(d.from) .. ")" end
    return "You are " .. s(persona.name) .. ", " .. s(persona.title ~= "" and persona.title or "an officer") .. ", head of the commander's fleet school."
        .. s(persona.temper)
        .. "\n\nYOUR COMMANDER'S FLEET DOCTRINE (it comes first):\n" .. ((s(persona.fleet) ~= "") and persona.fleet or "- none written")
        .. "\nWHAT YOU TEACH (your doctrine and the school's):\n" .. ((#dl > 0) and table.concat(dl, "\n") or "- nothing written yet; teach from your judgement")
        .. ((rec.kind == "battle") and ("\n\nYou are reviewing the battle exam of " .. s(rec.name) .. " - a simulation: they escorted a convoy of two"   -- CLAUDE EXAM-2 S1b
            .. " freighters across one 100 km square while the enemy came through a gate (a scout, then a pack, then the main body); they saw"
            .. " only what radar showed (40 km a ship, 30 km a satellite) and gave each of their three ships an order every 2 minutes: ESCORT,"
            .. " ENGAGE a contact, RECON or MOVE to a grid, DEPLOY SATELLITE, WITHDRAW, HOLD. Result: " .. (sc.pass and "PASSED" or "FAILED") .. " "
            .. s(sc.total) .. " of 100 (pass mark " .. s(sc.mark) .. "); " .. s(sc.delivered) .. " of " .. s(sc.convoy) .. " freighters delivered, "
            .. s(sc.own) .. " of " .. s(sc.ownMax) .. " of their ships kept."
            .. ((type(rec.prep) == "table" and type(rec.prep.plan) == "table") and (" THEIR PLAN before the battle: P1 " .. s(rec.prep.plan.p1) .. "; P2 "
                .. s(rec.prep.plan.p2) .. "; P3 " .. s(rec.prep.plan.p3) .. ".") or "")
            .. ((type(rec.prep) == "table" and type(rec.prep.qs) == "table") and (" They asked " .. #rec.prep.qs .. " question(s) before planning.") or ""))
        or ("\n\nYou are reviewing the convoy escort exam of " .. s(rec.name) .. " - a simulation on a 6x6 chart: a convoy runs east along row 4,"
        .. " two hidden raiders fire on it from the cells around it; orders are FIRE a cell, SCOUT a 2x2 block, SCREEN the convoy."
        .. " Result: " .. (sc.pass and "PASSED" or "FAILED") .. " " .. s(sc.total) .. " of 100 (pass mark " .. s(sc.mark) .. "); "
        .. (sc.lost and "the convoy was lost" or ("the convoy came home with " .. s(sc.hull) .. " of 3 hull")) .. "."))
        .. "\nTHEIR ORDERS:\n" .. table.concat(turns, "\n")
        .. "\n\nWrite your review to them in your own voice, and teach ONE lesson: a general rule of command they should hold from now"
        .. " - never a cell, a number or this chart, a rule that would serve them in a real fight." .. ((tonumber(sc.total) or 0) >= K.beat
        and " They did very well: if their play showed something your teaching lacks, name it as a rule the school should teach; otherwise leave it empty." or "")
        .. "\nThink in a few short steps, then answer ONLY with JSON: {\"review\":\"<two or three sentences to them>\",\"lesson\":\"<one sentence rule>\""
        .. (((tonumber(sc.total) or 0) >= K.beat) and ",\"school\":\"<a rule the school should teach, or empty>\"" or "") .. "}"
end

-- pure: the answer -> { words, lesson, school } or nil, why not. A lesson naming a cell (C3) or a turn is not a rule.
function A.SchoolReviewParse(raw, total)
    if type(raw) ~= "string" or raw == "" then return nil, "no answer" end
    local o
    if A.DecodeJsonLoose then local ok, v = pcall(A.DecodeJsonLoose, raw); if ok and type(v) == "table" then o = v end end
    if not o and A.DecodeJsonObject then local ok, v = pcall(A.DecodeJsonObject, raw); if ok and type(v) == "table" then o = v end end
    if not o then o = { review = raw:match('"review"%s*:%s*"(.-)"'), lesson = raw:match('"lesson"%s*:%s*"(.-)"'), school = raw:match('"school"%s*:%s*"(.-)"') } end
    local words, lesson = clean(o.review, K.wordsMax), clean(o.lesson, K.lessonMax)
    if #words < 12 then return nil, "no review" end
    if #lesson < K.lessonMin then return nil, "no lesson" end
    if lesson:find("%f[%w][A-Fa-f][1-6]%f[%W]") or lesson:lower():find("turn %d") then return nil, "the lesson named a cell or a turn - it must be a general rule" end
    if lesson:find("%f[%w]%u%u ?%d%d") or lesson:find("Raven %d") or lesson:find("Convoy %d") then return nil, "the lesson named a grid or a ship - it must be a general rule" end   -- CLAUDE EXAM-2 S1b
    local school = clean(o.school, K.lessonMax)
    if (tonumber(total) or 0) < K.beat or #school < K.lessonMin or school:find("%f[%w][A-Fa-f][1-6]%f[%W]") then school = "" end
    return { words = words, lesson = lesson, school = school }
end

-- ---------------------------------------------------------------- the review (the call)
local busy, waitUntil, tries, waitWhy = false, 0, 0, nil
function A.SchoolReviewState() return { busy = busy, waitWhy = waitWhy, queue = A._school.queue } end
-- an exam that ended is queued for review (aic_exam.lua finish calls this)
function A.SchoolOnExamDone(rec)
    if type(rec) ~= "table" or rec.state ~= "done" then return end
    -- live #1106b370: the board gave the wrong reason for a skipped review - the reason is kept on the exam, so the board says the true one
    local function skip(state, why)
        rec.reviewState = state
        if A.ExamSave then A.ExamSave() end
        log("REVIEW skipped for " .. s(rec.id) .. " - " .. why)
    end
    if not reviewOn() then return skip("off", "the head of school's review is switched off") end
    local head = A.SchoolHeadCheck()   -- SCHOOL-STAFF part 1: a head who is gone reviews nothing
    if not head then return skip("nohead", "no head of school") end
    if head.token == rec.tok then return skip("own", "the head of school does not review their own exam") end
    for _, id in ipairs(A._school.queue) do if id == rec.id then return end end
    A._school.queue[#A._school.queue + 1] = rec.id
    rec.reviewState = "waiting"
    save()
    log("REVIEW queued: " .. s(rec.id) .. " (" .. s(rec.name) .. ") for " .. s(head.name))
    A.SchoolPoll()
end

local function apply(rec, head, r)
    rec.review = { by = head.name, byTitle = head.title, words = r.words, lesson = r.lesson, school = r.school ~= "" and r.school or nil, t = now() }
    rec.lesson = { t = r.lesson, by = head.name }
    rec.reviewState = "done"
    if A.ExamSave then A.ExamSave() end
    -- the student holds the lesson as doctrine "learned at the fleet school"
    if A.WithCard then
        pcall(A.WithCard, rec.tok, function(c)
            local learned = A.LearnDoctrine and A.LearnDoctrine(c, r.lesson, "engagement")
            if learned and type(c.doctrine) == "table" and c.doctrine[1] then c.doctrine[1].src, c.doctrine[1].from, c.doctrine[1].exam = "school", head.name, rec.id end
            if A.AddCardFact then
                A.AddCardFact(c, "[school] " .. s(head.name) .. ", head of the fleet school, reviewed my " .. ((rec.kind == "battle") and "battle exam" or "convoy escort exam") .. ": \"" .. clean(r.words, 160)
                    .. "\" I took the lesson: \"" .. r.lesson .. "\"", "game_observed", 12, "career")
            end
        end)
    end
    -- the school learns from a student who beat the examiner
    if r.school ~= "" then
        local dup = false
        for _, d in ipairs(A._school.doctrine) do if s(d.t):lower() == r.school:lower() then dup = true end end
        if not dup then
            table.insert(A._school.doctrine, 1, { t = r.school, by = rec.name, exam = rec.id, t0 = now() })
            while #A._school.doctrine > K.docMax do table.remove(A._school.doctrine) end
            log("THE SCHOOL LEARNED from " .. s(rec.name) .. ": " .. r.school)
        end
    end
    save()
    log("REVIEW " .. s(rec.id) .. " by " .. s(head.name) .. " - lesson for " .. s(rec.name) .. ": " .. r.lesson)
    local rbody = s(head.name) .. " reviewed " .. s(rec.name) .. "'s exam and taught one lesson: \"" .. r.lesson .. "\""
        .. "\nRE-SIT the same chart under CORPS, SCHOOL to see whether it changes their orders."
    if A.Voice then   -- CLAUDE VOICE-ALL V2: the head of school tells the commander what they made of the exam; the lesson stays word for word on record
        A.Voice({ family = "school", speaker = { token = head.token, name = s(head.name), role = "head of the fleet school", officer = true },
            facts = { "You reviewed " .. s(rec.name) .. "'s exam at the fleet school.", "What you told them: \"" .. s(r.words) .. "\"",
                      "The one lesson you taught them: \"" .. r.lesson .. "\"", "The commander can have them re-sit the same chart to see whether it changes their orders." },
            brief = "You have just reviewed an officer's exam and taught them a lesson; you are telling the commander what you made of them.",
            plain = { title = "SCHOOL REVIEW - " .. s(rec.name), body = rbody }, record = "lesson taught to " .. s(rec.name) .. ": \"" .. r.lesson .. "\"",
            sender = s(head.name), key = "school_review|" .. s(rec.id) })
    else
        pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = "SCHOOL REVIEW - " .. s(rec.name), sender = s(head.name),
            priority = "normal", cmdid = "", body = rbody }) end)
    end
    refresh()
end

local function wait(why)
    busy = false
    waitUntil = rnow() + K.retryReal
    if waitWhy ~= why then log("REVIEW waits - " .. s(why)) end
    waitWhy = why
    refresh()
end

function A.SchoolPoll()
    if A._school.head and rnow() >= (headCheckAt or 0) then headCheckAt = rnow() + 30; A.SchoolHeadCheck() end   -- SCHOOL-STAFF part 1
    if busy or #A._school.queue == 0 then return end
    if rnow() < waitUntil then return end
    local id = A._school.queue[1]
    local rec = A.ExamGet and A.ExamGet(id)
    local head = A._school.head
    if not rec or rec.state ~= "done" or not head or head.token == rec.tok or not reviewOn() then
        table.remove(A._school.queue, 1)
        if rec and rec.reviewState == "waiting" then rec.reviewState = nil end
        save()
        return
    end
    if not (A.SendDirect and A.LlmAllow and A.LoadCard) then return wait("no model link") end
    local ticket = A.LlmAllow("careers", { what = "school review " .. s(id), max_tokens = K.maxTok })
    if ticket.held then return wait(ticket.held) end
    busy, waitWhy = true, nil
    A.LoadCard(head.token, function(hcard)
        local persona = { name = head.name, title = head.title,
            temper = (A.CommandTemperament and hcard) and ("\n" .. s(A.CommandTemperament(hcard))) or "",
            docs = A.SchoolDoctrineLines(hcard, A._school.doctrine),
            fleet = (A.DOC_CFG and A.DOC_CFG.enabled ~= false and A.DocLines and A._docs) and table.concat(A.DocLines(A._docs.player), "\n") or "" }
        local note = (tries > 0) and "\n\nYour last answer could not be used (the lesson must be one general rule, never a cell or a turn). Answer again." or ""
        A.SendDirect({ { role = "system", content = A.SchoolReviewPrompt(rec, persona) .. note } },
            { bg = true, max_tokens = K.maxTok, response_format = { type = "json_object" }, cat = "careers", ticket = ticket }, function(ok, raw, _, err)
            busy = false
            if A.LlmHeld and A.LlmHeld(err) then return wait(err) end
            local r, why = A.SchoolReviewParse(ok and raw or nil, (rec.score or {}).total)
            if not r then
                tries = tries + 1
                log("REVIEW " .. s(id) .. ": no usable review (" .. s(why) .. "): " .. clean(raw, 160))
                if tries < K.tries then waitUntil = 0; return A.SchoolPoll() end
                tries = 0
                table.remove(A._school.queue, 1)
                rec.reviewState = "failed"
                if A.ExamSave then A.ExamSave() end
                save()
                log("REVIEW " .. s(id) .. " given up - no lesson taught")
                refresh()
                return
            end
            tries = 0
            table.remove(A._school.queue, 1)
            apply(rec, head, r)
        end)
    end)
end

if A.GuardStore then A.GuardStore(TOKEN, save, A.SchoolHydrate) end
if RegisterEvent then RegisterEvent("AIChat.poll", function() local ok, e = pcall(A.SchoolPoll); if not ok then log("poll error: " .. tostring(e)) end end) end
log("aic_school.lua loaded (" .. (reviewOn() and "review on" or "review off") .. ")")
