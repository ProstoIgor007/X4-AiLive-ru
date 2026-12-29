-- aic_doctrine_board.lua - UI-27 the DOCTRINE board, the facts (pure; doctrineboardgate). The approved "AiLive UI - Every Screen"
-- canvas, Doctrine board. Slice 1 is HONOURS AND AWARDS: every honour of the Fleet by family with how many of your officers hold
-- it; one honour - what it is for, who may award it, what it takes, how it is given - and its holders, each with the deed on
-- their citation. Only what is recorded (aic_honours.lua: the catalogue, HONOURS_INFO, HONOURS_LIVE and each officer's service
-- record). The canvas's AWAITING THE AWARD / CONFER IT and the ceremony in the fleet news are Honours v2 (Ken 2026-10-28,
-- later) and are not drawn. Slice 2 is OPERATION ORDER (below). OUR DOCTRINE keeps its classic page (with ADD and REMOVE)
-- until its board slice.
-- ASCII only in every literal (#422).

AI_Influence = AI_Influence or {}
local A = AI_Influence

A.DOCB = A.DOCB or { look = 1 }   -- SETTINGS > OTHER > INTERFACE "Doctrine screen": 1 BOARD, 2 CLASSIC
-- #71 (approved): SETTINGS > MILITARY > DOCTRINE "Operation order SEND": 1 INTO THE CHAT (you press SEND) / 2 SENDS AT ONCE
if A.DOCB.send == nil then A.DOCB.send = 1 end

-- #71 pure: the written order waiting for the channel that just opened -> line, sendNow (or nil). Only the officer it was sent to,
-- and only within two minutes (a hail that never connects must not drop the order into a later, unrelated chat).
-- 824 (#104 UI-12): the chat box holds 2000 characters (aic_menu.lua / aic_comm.lua maxChars) - a longer written order would be
-- cut there and sent half. pure: text -> its length, the limit, and whether it fits.
A.DOC_CHAT_MAX = 2000
function A.DocOrderFits(text)
    local n = #tostring(text or "")
    return n, A.DOC_CHAT_MAX, n <= A.DOC_CHAT_MAX
end
function A.DocOrderFillFor(fill, ctxSeed, now)
    if type(fill) ~= "table" or tostring(fill.line or "") == "" then return nil end
    local s = tostring(ctxSeed or "")
    if s == "" or s ~= tostring(fill.seed or "") then return nil end
    if (tonumber(now) or 0) - (tonumber(fill.at) or -1e9) > 120 then return nil end
    local _, _, fits = A.DocOrderFits(fill.line)
    if not fits then return nil end   -- 824: never drop a cut order into the box
    return tostring(fill.line), fill.send == true
end
A.DOCB.FAMILIES = { { "personal", "PERSONAL DECORATIONS" }, { "unit", "UNIT AWARDS" }, { "campaign", "CAMPAIGN AND SERVICE" },
                    { "insignia", "QUALIFICATION INSIGNIA" } }
A.DOCB.MAX_HOLDERS = 12

local function s(x) return tostring(x == nil and "" or x) end
local function n(x) return tonumber(x) or 0 end

-- pure: how many officers hold each honour -> { [code] = officers }
local function holdersOf(store)
    local out = {}
    for _, rec in pairs(type(store) == "table" and store or {}) do
        if type(rec) == "table" and type(rec.awards) == "table" then
            for code in pairs(rec.awards) do out[code] = (out[code] or 0) + 1 end
        end
    end
    return out
end

-- pure: the left list. guide = A.HonoursGuide() ({ code, name, group, live }); store = A._honours
-- -> { { name, items = { { code, name, count, live, words } } } } in the Fleet's precedence, empty families left out
function A.DocBoardHonours(guide, store)
    local by = holdersOf(store)
    local fam = {}
    for _, g in ipairs(type(guide) == "table" and guide or {}) do
        if type(g) == "table" then
            local k = s(g.group)
            fam[k] = fam[k] or {}
            local c = by[g.code] or 0
            fam[k][#fam[k] + 1] = { code = g.code, name = s(g.name), count = c, live = g.live == true,
                words = (c > 0) and (c .. " held") or ((g.live == true) and "none yet" or "not awarded yet") }
        end
    end
    local out = {}
    for _, f in ipairs(A.DOCB.FAMILIES) do
        if fam[f[1]] and #fam[f[1]] > 0 then out[#out + 1] = { name = f[2], items = fam[f[1]] } end
    end
    return out
end

-- pure: how an honour is given, from who awards it (HONOURS_INFO.by)
function A.DocBoardHow(by, live)
    by = s(by)
    if live ~= true then return "Not awarded yet: the regulation exists, but the Fleet does not yet track the deed that earns it." end
    if by == "automatic" then return "From the record, as soon as the deed is logged - no one signs it." end
    if by:find("the Fleet", 1, true) then return "By the Fleet, " .. (by:match("the Fleet,%s*(.+)$") or "from the record") .. ", when the record shows the deed." end
    return "Signed by " .. by:gsub("^his ", "their "):gsub("^her ", "their ") .. ", for a deed on the record."
end

-- pure: one honour in full. nameOf(token) -> "Rank Name" or nil; day = the game day now (for "N days ago")
-- -> { code, name, f, by, req, how, live, holders = { { who, when, deed, where, times } } (newest deed first), more }
function A.DocBoardHonour(code, guide, store, nameOf, day)
    local g
    for _, x in ipairs(type(guide) == "table" and guide or {}) do if type(x) == "table" and x.code == code then g = x end end
    if not g then return nil end
    local holders = {}
    for tok, rec in pairs(type(store) == "table" and store or {}) do
        local a = type(rec) == "table" and type(rec.awards) == "table" and rec.awards[code] or nil
        if type(a) == "table" then
            local c = type(a.cites) == "table" and a.cites[1] or {}
            local where = {}
            -- live 231: "came under fire and fought aboard the Dragon Raider" was followed by "aboard the Dragon Raider, in Argon
            -- Prime" - a place the citation already names is not said twice
            local said = s(c.t):lower()
            local function told(p) return said:find(p:lower(), 1, true) ~= nil end
            if s(c.ship) ~= "" and not told("aboard the " .. s(c.ship)) then where[#where + 1] = "aboard the " .. s(c.ship) end
            -- live 1108b448: "at the battle in Argon Prime, destroyed 1 capital ship ..." was followed by ", in the battle in Argon
            -- Prime" - the check looked for "in <battle>" and the citation says "at <battle>". A battle or sector named anywhere is told.
            if s(c.bn) ~= "" and not told(s(c.bn)) then where[#where + 1] = "in " .. s(c.bn) end
            if s(c.sec) ~= "" and s(c.bn) == "" and not told(s(c.sec)) then where[#where + 1] = "in " .. s(c.sec) end
            local d = tonumber(c.d)
            local who = (nameOf and nameOf(tok)) or nil
            holders[#holders + 1] = { tok = s(tok), who = (s(who) ~= "") and s(who) or "an officer no longer on the roster",
                when = d and ((n(day) - d <= 0) and ("day " .. d .. ", today") or ("day " .. d)) or "-", d = d or -1,
                deed = (s(c.t) ~= "") and s(c.t) or "the record holds no citation for it",
                where = table.concat(where, ", "), times = n(a.n) }
        end
    end
    table.sort(holders, function(p, q) if p.d ~= q.d then return p.d > q.d end return p.who < q.who end)
    local more = math.max(0, #holders - A.DOCB.MAX_HOLDERS)
    while #holders > A.DOCB.MAX_HOLDERS do table.remove(holders) end
    return { code = g.code, name = s(g.name), f = s(g.f), by = s(g.by), req = s(g.req), live = g.live == true,
             how = A.DocBoardHow(g.by, g.live == true), grades = g.grades, holders = holders, more = more }
end

-- ================================================================================= slice 2: OPERATION ORDER
-- UI-CANVAS-6 (Ken approved 2026-11-03: "I approve the SMESC design"): the same sheet as the classic page - its intro, each
-- heading's "how it works", each line's blank, example and guidance, HOW TO ISSUE IT, the full example, WORDS YOU WILL HEAR,
-- the 13 lines, YOUR ORDER, COPY and CLEAR - with each line's guidance beside its own box. Every word comes from
-- FIELD_MANUAL.opord / issue / example / terms and SMESC_FIELDS (aic_rank.lua); the order is SmescCompose's, unchanged.
A.DOCB.ORDER_HEADS = { "SITUATION", "MISSION", "EXECUTION", "SUPPORT", "COMMAND" }
A.DOCB.ORDER_LETTERS = { "S", "M", "E", "S", "C" }
-- the full example order line by line (FIELD_MANUAL.example), for PUT THIS ORDER ON THE SHEET; doctrineboardgate holds each
-- line to the example's own words
A.DOCB.EXAMPLE_ORDER = {
    enemy = "Xenon raiders have hit our miners in Hatikvah's Choice", friendly = "the Hatikvah militia is nearby",
    limits = "do not leave Hatikvah's Choice",
    mission = "your squadron escorts the miners in Hatikvah's Choice until I relieve you, in order to keep them working",
    intent = "no miner lost and the ore keeps flowing", phases = "phase 1 form up on the miners, phase 2 patrol around them",
    tasks = "Alpha wing screens, Beta wing attacks raiders", planb = "if a Xenon capital ship appears, pull the miners back to the station",
    supply = "resupply at our Basic Trading Station", command = "you command", fall = "your Beta wing leader takes over",
    report = "on contact and when relieved" }

-- pure: one line of a heading's blank as the hint under its label
--   "Enemy: ______  (who, how many, where - or 'unknown')" -> "who, how many, where - or 'unknown'"
--   "If ______ happens, then ______  (the plan B)"          -> "If ... happens, then ... (the plan B)"
--   "In command: ______"                                    -> "" (the blank says no more than the label)
function A.DocBoardHint(line)
    local t = s(line):gsub("^%a[%w %./]*:%s*", "", 1)
    local p = t:match("^______%s*%((.+)%)%s*$")
    if p then return p end
    t = t:gsub("______", "..."):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if t == "..." then return "" end
    return t
end

-- pure: the sheet. draft = the lines typed so far (hub.opDraft); fields = SMESC_FIELDS; opord = FIELD_MANUAL.opord
-- -> { sections = { { n, letter, head, title, sub, how, filled, total, fields = { { id, label, hint, ex, why, value, filled } } } },
--      composed = { { head, text } } (SmescCompose's order, a heading per row), filled, total }
function A.DocBoardOrder(draft, fields, opord)
    draft = type(draft) == "table" and draft or {}
    local secs, byHead = {}, {}
    for i, h in ipairs(A.DOCB.ORDER_HEADS) do
        local o = type(opord) == "table" and type(opord[i]) == "table" and opord[i] or {}
        local title, sub = s(o.head):match("^(.-)%s+%-%s+(.+)$")
        local lines = {}
        for ln in (s(o.blank) .. "\n"):gmatch("([^\n]*)\n") do if ln ~= "" then lines[#lines + 1] = ln end end
        secs[i] = { n = i, letter = A.DOCB.ORDER_LETTERS[i], head = h, title = title or s(o.head), sub = sub or "", how = s(o.how),
                    fields = {}, filled = 0, total = 0, parts = {}, _ex = type(o.ex) == "table" and o.ex or {}, _lines = lines }
        byHead[h] = secs[i]
    end
    local filled, total = 0, 0
    for _, f in ipairs(type(fields) == "table" and fields or {}) do
        local sec = type(f) == "table" and byHead[f.head]
        if sec then
            local k = #sec.fields + 1
            local e = type(sec._ex[k]) == "table" and sec._ex[k] or {}
            local raw = s(draft[f.id])
            local v = raw:gsub("^%s+", ""):gsub("%s+$", "")
            sec.fields[k] = { id = f.id, label = (f.prefix and s(e[1]) ~= "") and s(e[1]) or s(f.label), hint = A.DocBoardHint(sec._lines[k]),
                              ex = s(e[2]), why = s(e[3]), value = raw, filled = v ~= "" }
            sec.total, total = sec.total + 1, total + 1
            if v ~= "" then
                sec.filled, filled = sec.filled + 1, filled + 1
                -- SmescCompose's words exactly: a bare line as written (plan B starts "if"), the rest "label: value"
                sec.parts[#sec.parts + 1] = f.bare and ((f.prefix and not v:lower():find("^" .. f.prefix)) and (f.prefix .. v) or v)
                                            or (s(f.label):lower() .. ": " .. v)
            end
        end
    end
    local composed = {}
    for _, sec in ipairs(secs) do
        if #sec.parts > 0 then composed[#composed + 1] = { head = sec.head, text = table.concat(sec.parts, "; ") .. "." } end
        sec.parts, sec._ex, sec._lines = nil, nil, nil
    end
    return { sections = secs, composed = composed, filled = filled, total = total }
end

-- pure: WORDS YOU WILL HEAR as each word and its meaning -> { { k, v } } ("WARNO - a warning order, ... FRAGO - a change ...")
function A.DocBoardTerms(text)
    local t = s(text):gsub("^WORDS YOU WILL HEAR:%s*", "")
    local marks = {}
    for a, k, b in t:gmatch("()(%u[%u ]-%u) %- ()") do marks[#marks + 1] = { a = a, k = k, b = b } end
    local out = {}
    for i, m in ipairs(marks) do
        local v = t:sub(m.b, (marks[i + 1] and marks[i + 1].a or (#t + 1)) - 1):gsub("^%s+", ""):gsub("%s+$", "")
        out[#out + 1] = { k = m.k, v = v:sub(1, 1):upper() .. v:sub(2) }
    end
    return out
end

-- ================================================================================= slice 3: OUR DOCTRINE
-- The approved Doctrine canvas board's OUR DOCTRINE: each tenet numbered (D-1 ...), with its record while it stood and
-- whether it binds (a sector fence officers hold even against an order) or guides; the boards of inquiry and their
-- findings; what your officers recommend; the last officer's own lessons. Only what aic_doctrine.lua and aic_board.lua
-- record. THEIR DOCTRINE (the canvas's third panel) waits for a source: no record of another realm's doctrine reaches the
-- player, and their documents are their own.
-- pure: your tenets. docs = A._docs.player; enabled = DOC_CFG.enabled; clauses = PlayerDoctrineClauses() (the fences)
-- -> { { n, text, scope, live, state, binding } }
-- now = GameDay() (hours, optional): live 840 "written on day 295" was a game HOUR stamp; with now it reads as how long ago
function A.DocBoardOurs(docs, enabled, clauses, now)
    local fence = {}
    for _, c in ipairs(type(clauses) == "table" and clauses or {}) do
        if type(c) == "table" and c.kind == "geofence" then fence[s(c.text)] = s(c.sector) end
    end
    local out = {}
    for i, d in ipairs(type(docs) == "table" and docs or {}) do
        if type(d) == "table" then
            local w, l = n(d.w), n(d.l)
            local rec = (w + l > 0) and ("While it stood: " .. w .. ((w == 1) and " mission won, " or " missions won, ") .. l
                                         .. ((l == 1) and " ship lost" or " ships lost"))
                        or "No mission has ended under it yet"
            if n(d.d) > 0 then
                local h = tonumber(now) and (tonumber(now) - n(d.d)) or nil
                local ago = (h and h >= 0) and ((A.TimeAgo and A.TimeAgo(h)) or (math.floor(h) .. " h ago")) or ""
                rec = rec .. ((s(ago) ~= "") and (" - written " .. s(ago)) or (" - written on day " .. n(d.d)))
            end
            if s(d.was) ~= "" then rec = rec .. " - revised from \"" .. s(d.was) .. "\"" end
            local sec = fence[s(d.t)]
            -- DOCTRINE-2 (live 689: the column read COMB / EXTR / GENE): the branch the tenet belongs to, by its whole name
            local br = (A.DocBranch and A.DocBranch(d.scope)) or (s(d.scope) ~= "" and s(d.scope) or "general")
            out[#out + 1] = { n = "D-" .. i, i = i, text = s(d.t), scope = string.upper(br), live = rec,
                              binding = sec, state = (enabled == false) and "OFF" or (sec and "BINDING" or "GUIDANCE"),
                              why = (enabled == false) and "doctrine documents are off - officers are not reading it"
                                    or (sec and ("officers will not take ships into " .. sec .. " unless you order it regardless of doctrine")
                                    or "every officer of yours reads it as standing guidance; your orders come first") }
        end
    end
    return out
end
-- pure: what your officers recommend -> { { i, by, what, because } }
function A.DocBoardRecs(recs)
    local out = {}
    for i, r in ipairs(type(recs) == "table" and recs or {}) do
        if type(r) == "table" then
            local what = (r.change == "add") and ("add \"" .. s(r.text) .. "\"") or (r.change == "drop") and ("drop \"" .. s(r.was) .. "\"")
                         or ("revise \"" .. s(r.was) .. "\" to \"" .. s(r.text) .. "\"")
            out[#out + 1] = { i = i, by = s(r.by), what = what, because = s(r.because) }
        end
    end
    return out
end
-- pure: the boards of inquiry, newest first (A._boards.list) -> { { who, finding, tone, what, board, said, disputes, d } }
A.DOCB.FINDING_TONE = { exonerated = "good", commendation = "good", ["insufficient evidence"] = "dim", ["concern noted"] = "amber",
                        ["doctrine review"] = "amber", reprimand = "bad", ["relief recommended"] = "bad" }
function A.DocBoardCases(list, max)
    local out = {}
    for _, b in ipairs(type(list) == "table" and list or {}) do
        if type(b) == "table" and #out < (tonumber(max) or 6) then
            local f = s(b.finding)
            out[#out + 1] = { who = s(b.who), finding = string.upper(f), tone = A.DOCB.FINDING_TONE[f] or "dim",
                              what = s(b.kind) .. ((s(b.evidence) ~= "") and (" - " .. s(b.evidence)) or ""),
                              board = (s(b.board) ~= "") and ("Board: " .. s(b.board)) or "", said = s(b.statement), reason = s(b.reason),
                              disputes = s(b.resp) == "dispute", d = s(b.d) }
        end
    end
    return out
end
-- live 231: the narrow scope column cut each heading at six letters ("LOGIST", "ENGAGE") - a whole word that fits instead
local SCOPE_WORD = { ENGAGEMENT = "ENGAGEMENT", LOGISTICS = "LOGISTICS", RISK = "RISK", ["FLEET-STRUCTURE"] = "STRUCTURE",
                     ["FLEET STRUCTURE"] = "STRUCTURE", LESSON = "LESSON", CONSTRUCTION = "BUILDING", RECONNAISSANCE = "RECON" }
function A.DocBoardScopeWord(scope)
    local up = string.upper(s(scope))
    if SCOPE_WORD[up] then return SCOPE_WORD[up] end
    local w = up:match("^[%a]+") or up
    return (#w <= 10) and w or w:sub(1, 10)
end

-- pure: the last officer's own lessons (card.doctrine) -> { name, own (false when set aside), lessons = { { scope, short, text, record } } }
function A.DocBoardOfficer(card, officerOwn)
    if type(card) ~= "table" or type(card.doctrine) ~= "table" or #card.doctrine == 0 then return nil end
    local L = {}
    for _, d in ipairs(card.doctrine) do
        if type(d) == "table" then
            local sc = string.upper(s(d.s) ~= "" and s(d.s) or "lesson")
            L[#L + 1] = { scope = sc, short = A.DocBoardScopeWord(sc), text = s(d.t),
                          record = n(d.w) .. " won, " .. n(d.l) .. " lost" .. ((s(d.was) ~= "") and (" - revised from \"" .. s(d.was) .. "\"") or "")
                                   .. (d.q and " - IN QUESTION" or "") }
        end
    end
    return { name = s(card.name), own = officerOwn ~= false, lessons = L }
end

-- #104 part 2 (UI-12 "warn on add when the place does not resolve"): a fence on a place that is no sector the player knows by
-- name blocks nothing (aic_doctrine.lua DocClauseParse) - say so instead of keeping silent. -> the warning, or nil
function A.DocBoardFenceWarn(text, sectors)
    local place = A.DocFencePlace and A.DocFencePlace(text)
    if not place or place == "" then return nil end
    if A.DocClauseParse and A.DocClauseParse(text, sectors) then return nil end
    return "\"" .. place .. "\" is no sector you know by that name, so this blocks nothing - your officers read it as guidance."
        .. " Use the sector's name as the map shows it."
end

-- ================================================================================= #104 part 3: THEIR DOCTRINE
-- The canvas's third panel, "THEIR DOCTRINE - WHAT YOU KNOW": each realm's numbered rules with where they came from, and the
-- changes its council made (was -> now, because, when). The source is aic_doctrine.lua FactionDoctrinesView (Gemini b0b4fe81).
-- SETTINGS > POLITICAL > COUNCILS "Rival doctrine visible": 1 WITH INTEL (default - fog of war: only a realm where your agent
-- is in place, or whose council minutes you hold) / 2 ALWAYS (every realm, its rules read as a published code).
if A.DOCB.rival == nil then A.DOCB.rival = 1 end
A.DOCB.RIVAL_CHANGES = A.DOCB.RIVAL_CHANGES or 3
-- pure: the realms you have intel on. agents = the aic_agents card (fac, nm, st); secrets = your intel ledger (k, src)
-- -> { [fac] = "your agent <name>" | "council minutes you hold" }
function A.DocBoardIntelFacs(agents, secrets)
    local out = {}
    for _, a in ipairs(type(agents) == "table" and agents or {}) do
        if type(a) == "table" and s(a.fac) ~= "" and s(a.st) ~= "burned" and not out[s(a.fac)] then
            out[s(a.fac)] = "your agent " .. ((s(a.nm) ~= "") and s(a.nm) or "in place")
        end
    end
    for _, sec in ipairs(type(secrets) == "table" and secrets or {}) do
        if type(sec) == "table" and s(sec.k) == "council" and s(sec.src) ~= "" and not out[s(sec.src)] then
            out[s(sec.src)] = "council minutes you hold"
        end
    end
    return out
end
local CHANGE_WORD = { drop = "dropped", revise = "revised", add = "added" }
-- live 839: "Day 294:" meant nothing (the stamp is a game HOUR) and the stored reason is cut at 160 characters mid-word
-- ("showing that bol"). When it was reads as how long ago (A.TimeAgo, DEC-111); a cut reason ends on a whole word and "...".
local function changeAgo(now, d)
    if not (tonumber(now) and n(d) > 0) or tonumber(now) < n(d) then return "" end
    local h = tonumber(now) - n(d)
    local w = (A.TimeAgo and A.TimeAgo(h)) or (math.floor(h) .. " h ago")
    return (s(w) ~= "") and (s(w):sub(1, 1):upper() .. s(w):sub(2) .. ": ") or ""
end
local function changeWhy(why)
    why = s(why):gsub("^%s+", ""):gsub("%s+$", "")
    if why == "" then return "" end
    if #why >= 158 then why = (why:match("^(.*%S)%s+%S*$") or why) .. "..." end
    return " - their reason: " .. why
end
-- pure: the rows. views = FactionDoctrinesView(); mode = DOCB.rival; intel = DocBoardIntelFacs(...); now = GameDay() (hours)
-- -> rows { { fac, name, src, tenets = { { n, text, origin } }, changes = { line } } }, hidden (realms not shown)
function A.DocBoardTheirs(views, mode, intel, maxChanges, now)
    local always = tonumber(mode) == 2
    intel = type(intel) == "table" and intel or {}
    maxChanges = tonumber(maxChanges) or A.DOCB.RIVAL_CHANGES
    local rows, hidden = {}, 0
    for _, v in ipairs(type(views) == "table" and views or {}) do
        if type(v) == "table" and s(v.fac) ~= "" then
            local src = intel[s(v.fac)] or (always and "their published code" or nil)
            if not src then
                hidden = hidden + 1
            else
                local T, C = {}, {}
                for _, t in ipairs(type(v.tenets) == "table" and v.tenets or {}) do
                    if type(t) == "table" and s(t.t) ~= "" then
                        T[#T + 1] = { n = (n(t.n) > 0) and n(t.n) or (#T + 1), text = s(t.t), origin = s(t.origin) }
                    end
                end
                for _, e in ipairs(type(v.amendments) == "table" and v.amendments or {}) do
                    if #C >= maxChanges then break end
                    if type(e) == "table" and CHANGE_WORD[s(e.change)] then
                        local what
                        if s(e.change) == "drop" then what = "dropped rule " .. n(e.which) .. " (\"" .. s(e.was) .. "\")"
                        elseif s(e.change) == "revise" then what = "revised rule " .. n(e.which) .. " to \"" .. s(e.tenet) .. "\" (was \"" .. s(e.was) .. "\")"
                        else what = "added \"" .. s(e.tenet) .. "\"" end
                        local ago = changeAgo(now, e.d)
                        C[#C + 1] = ago .. ((ago ~= "") and "their" or "Their") .. " council " .. what .. changeWhy(e.why)
                    end
                end
                rows[#rows + 1] = { fac = s(v.fac), name = (s(v.name) ~= "") and s(v.name) or s(v.fac), src = src, tenets = T, changes = C }
            end
        end
    end
    return rows, hidden
end

-- DOCTRINE-2 phase 2 (contract 41c4618e; CLAUDE, Gemini offline): the two break-off lines on OUR DOCTRINE and who set them, read
-- the way md Relief_limit reads them - a set flag of 1 is the Commander's order, obeyed exactly; 0 (RESET) or an untouched built
-- line lets each crew's piloting and morale move it; no flag (an older save) counts a changed number as set. md = A.MD_TUNE,
-- the values MD echoed at load (aic_tune.lua). pure: md -> rows { label, value, state, why }, and the withdraw switch's note or nil.
A.DOCB_STANDING = {
    { md = "reliefhull",   flag = "reliefhullset",   built = 40, label = "Break off at hull",   unit = "% hull" },
    { md = "reliefshield", flag = "reliefshieldset", built = 35, label = "Break off at shield", unit = "% shields" },
}
function A.DocBoardStanding(md)
    md = (type(md) == "table") and md or {}
    local rows = {}
    for _, d in ipairs(A.DOCB_STANDING) do
        local v = tonumber(md[d.md])
        if v then
            local f = tonumber(md[d.flag])
            local exact
            if f == 1 then exact = true elseif f == 0 then exact = false else exact = (v ~= d.built) end
            local state, why
            if d.md == "reliefshield" and v == 0 then
                state, why = "OFF", "Shields never send a captain out of the fight."
            elseif exact then
                state, why = "YOUR ORDER", "Obeyed exactly: every captain breaks off at " .. v .. "%."
            else
                state, why = "BUILT LINE", "Each crew moves it with its piloting and morale: a veteran crew stays in longer."
            end
            rows[#rows + 1] = { label = d.label, value = v .. d.unit, state = state, why = why }
        end
    end
    local note = nil
    if #rows > 0 and tonumber(md.reliefwithdraw) == 0 then
        note = "Withdraw when badly hurt is OFF: under fire, your captains do not withdraw on these lines."
    end
    return rows, note
end

if DebugError then DebugError("[AICHAT][DOCB] aic_doctrine_board.lua loaded") end
