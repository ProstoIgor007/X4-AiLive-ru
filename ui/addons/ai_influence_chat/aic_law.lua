-- aic_law.lua - #887 THE CODE OF SERVICE DISCIPLINE: the law itself, to find, search and cite.
--
-- Ken 2026-10-27: "the code of service discipline must not be a small task, it must be comprehensive, it must hold up in
-- lore and it must be what factions use to serve consequences, so it must read and deliver like the real life code of
-- service discipline. The player must be able to look at and read this in our UI" - and "we need to write a pseudo law so
-- council members and other officers can cite laws for consequences" (Notion #887; this replaces its v1 article table).
--
-- The text is AI_Influence.LAW (aic_law_data.lua, GENERATED from tools/law/csd.json by tools/lawgen.py - never edited by
-- hand). This file is the pure half: a section by its exact number, the contents, a search, the citations in a line of
-- free text, a faction's own code, and - for ordinary conversation and for council sittings - at most two bounded section
-- lines, given only when what was just said is a matter for the law. CITING NEVER EXECUTES ANYTHING: nothing here charges,
-- sentences, relieves or moves anyone. The courts and sentences (personnel core v2) act, from these same sections.
-- The reader is aic_law_ui.lua (DOCTRINE > THE CODE). Gate: tools/lawgate_test.py. Its own file: aic_uix.lua is past the
-- editor limit. ASCII only.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][LAW] " .. tostring(m)) end end

local function trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
local function capf(s) return (tostring(s or ""):gsub("^%l", string.upper)) end

-- cut at a word boundary, never mid-word
local function clipw(s, n)
    s = tostring(s or "")
    if #s <= n then return s end
    local cut = s:sub(1, n):match("^(.*)%s") or s:sub(1, n)
    return (cut:gsub("[%s,;:%-]+$", "")) .. "..."
end

-- ------------------------------------------------------------------------------------------------ the index (built once)
local IDX, FLEET
local function index()
    if IDX then return IDX end
    local law = type(A.LAW) == "table" and A.LAW or {}
    local code = type(law.code) == "table" and law.code or {}
    local byId, order, parts = {}, {}, {}
    for _, p in ipairs(code.parts or {}) do
        local P = { no = p.no, title = tostring(p.title or ""), divs = {} }
        for _, d in ipairs(p.divisions or {}) do
            local D = { no = d.no, title = tostring(d.title or ""), secs = {} }
            for _, s in ipairs(d.sections or {}) do
                local id = trim(s.s)
                if id ~= "" and not byId[id] then
                    order[#order + 1] = id
                    local notes = table.concat(type(s.notes) == "table" and s.notes or {}, " ")
                    byId[id] = { sec = s, part = P, div = D, n = #order,
                                 tl = tostring(s.title or ""):lower(), xl = tostring(s.text or ""):lower(),
                                 notes = notes, nl = notes:lower() }
                    D.secs[#D.secs + 1] = id
                end
            end
            P.divs[#P.divs + 1] = D
        end
        parts[#parts + 1] = P
    end
    local facs = {}
    for _, f in ipairs(type(law.factions) == "table" and law.factions or {}) do
        if type(f) == "table" and f.id then facs[tostring(f.id)] = f end
    end
    -- the Schedule (Sch.) as data (lawgen.py): sections in force but not printed, and those not adopted (#887 review, lore 3)
    local sched = {}
    for _, e in ipairs(type(code.scheduled) == "table" and code.scheduled or {}) do
        if type(e) == "table" and e.s then sched[trim(e.s)] = e end
    end
    IDX = { byId = byId, order = order, parts = parts, facs = facs, code = code, sched = sched,
            na = type(code.not_adopted) == "table" and code.not_adopted or {} }
    return IDX
end
-- after the data is replaced (a test, or a reload of the data file)
local CODE_NAMES
function A.LawReset() IDX, FLEET, CODE_NAMES = nil, nil, nil end

-- pure: one section by its EXACT number, as printed: "78" is not "78.1"; "FRO 107.02", "FSO 3", "Sch.".
-- Returns the section and its place (part, division) - or nil. Never the nearest number.
function A.LawSection(id)
    local e = index().byId[trim(id)]
    if not e then return nil end
    return e.sec, e
end

-- pure: a section the Schedule sets out (in force, not printed): { s, title, max, offence } - or nil
function A.LawScheduled(id)
    return index().sched[trim(id)]
end

-- pure: the Schedule's "Not adopted" entry a plain section number falls in ("98", "110" in "107 to 113") - or nil
function A.LawNotAdopted(id)
    id = trim(id)
    if not id:find("^%d+%.?%d*$") then return nil end
    local n = tonumber(id)
    for _, r in ipairs(index().na) do
        if type(r) == "table" and n >= (tonumber(r.lo) or math.huge) and n <= (tonumber(r.hi) or -math.huge) then return r end
    end
    return nil
end

-- pure: the contents for the reader - { { no, title, divs = { { no, title, secs = { id, ... } } } } } - and the count
function A.LawIndex()
    local I = index()
    return I.parts, #I.order
end

-- pure: every section id, in the Code's order
function A.LawIds()
    local out = {}
    for i, id in ipairs(index().order) do out[i] = id end
    return out
end

-- ------------------------------------------------------------------------------------------------ the codes
local function fleetCode()
    if FLEET then return FLEET end
    local c = index().code
    FLEET = { id = "player", fleet = true, code_name = tostring(c.title or "Code of Service Discipline"),
              cite_as = tostring(c.short or "CSD") .. " s.83", overlay = {}, rulings = {}, capital_offences = {} }
    return FLEET
end

-- pure: the code a power serves under - its own variant (and true), or the Fleet's Code (and false) for the player, for
-- nobody, and for a power the Code has no variant for
function A.LawFaction(facid)
    local f = index().facs[tostring(facid or "")]
    if f then return f, true end
    return fleetCode(), false
end

-- pure: the codes the reader can show - the Fleet's first, then each power's own, in the Code's order
function A.LawCodes()
    local out = { { id = "player", text = "The Fleet - " .. fleetCode().code_name } }
    local law = type(A.LAW) == "table" and A.LAW or {}
    for _, f in ipairs(type(law.factions) == "table" and law.factions or {}) do
        local fid = tostring(f.id or "")
        -- #85 the realm by name, never its id; #85 review: a code with no name of its own is the realm's name alone (it read
        -- "Argon Federation - Argon Federation")
        local fn = (A.FacDisplay and A.FacDisplay(nil, fid, fid)) or (A.FactionName and A.FactionName(fid)) or fid
        local cn = tostring(f.code_name or "")
        local named = fn ~= "" and fn ~= fid
        out[#out + 1] = { id = fid, text = named and (fn .. ((cn ~= "") and (" - " .. cn) or "")) or ((cn ~= "") and cn or fn) }
    end
    return out
end

-- pure: how a code prints a section: "CSD", "s." / "Federal Code", "s." / "Protectorate Service Code", "art. "
function A.LawCitePrefix(v)
    if type(v) ~= "table" or v.fleet then return tostring(index().code.short or "CSD"), "s." end
    local c = tostring(v.cite_as or "")
    local i = c:find("%s+s%.%d")
    if i then return c:sub(1, i - 1), "s." end
    i = c:find("%s+art%.%s*%d")
    if i then return c:sub(1, i - 1), "art. " end
    return tostring(v.code_name or ""), "s."
end

-- pure: a section as cited under a code: "CSD s.83", "Writ of Xaar s.78", "Protectorate Service Code art. 88". The
-- Regulations and the Security Orders keep their own numbers ("FRO 107.02", "FSO 3").
function A.LawCiteText(id, v)
    id = trim(id)
    if id:find("^FRO ") or id:find("^FSO ") then return id end
    local pre, style = A.LawCitePrefix(v)
    if id == "Sch." then return pre .. " Schedule" end
    return pre .. " " .. style .. id
end

-- pure: the short number the contents print ("s.83", "art. 83", "FRO 107.02", "Sch.")
function A.LawShortNum(id, v)
    id = trim(id)
    if id:find("^FRO ") or id:find("^FSO ") or id == "Sch." then return id end
    local _, style = A.LawCitePrefix(v)
    return style .. id
end

-- #887 review (lore 4): a power's own code speaks of its own service and its own sovereign, never of "the Fleet" and "the
-- Commander-in-Chief" - the sections are numbered as the Fleet's, the words are the power's (csd.json factions[].terms).
-- The Fleet's own instruments keep their names (the Fleet Defence Act, the Fleet Regulations, Fleet Security Orders).
local function poss(x) return (x:sub(-1) == "s") and (x .. "'") or (x .. "'s") end
local KEEP_AFTER_FLEET = { "^ Defence", "^ Regulations", "^ Security" }
function A.LawText(s, v)
    s = tostring(s or "")
    local t = (type(v) == "table" and not v.fleet and type(v.terms) == "table") and v.terms or nil
    if not t then return s end
    local sv, so = tostring(t.service or ""), tostring(t.sovereign or "")
    if so ~= "" then
        local bare = capf((so:gsub("^the%s+", "")))
        s = s:gsub("([Tt])he Commander%-in%-Chief's", function(T) local r = poss(so); return (T == "T") and capf(r) or r end)
        s = s:gsub("([Tt])he Commander%-in%-Chief", function(T) return (T == "T") and capf(so) or so end)
        s = s:gsub("Commander%-in%-Chief's", function() return poss(bare) end)
        s = s:gsub("Commander%-in%-Chief", function() return bare end)
    end
    if sv ~= "" then
        s = s:gsub("([Tt])he Fleet's", function(T) local r = poss(sv); return (T == "T") and capf(r) or r end)
        local src = s
        s = src:gsub("()([Tt])he Fleet%f[%W]", function(pos, T)
            local nxt = src:sub(pos + 9, pos + 21)
            for _, k in ipairs(KEEP_AFTER_FLEET) do if nxt:find(k) then return nil end end
            return (T == "T") and capf(sv) or sv
        end)
    end
    return s
end
-- pure: a section's title under a code
function A.LawTitle(id, v)
    local sec = A.LawSection(id)
    return sec and A.LawText(sec.title, v) or ""
end

-- ------------------------------------------------------------------------------------------------ citations in free text
-- the number that starts at i: "78.1(2)(b)" -> "78.1", "83." -> "83", "165.191" -> "165.191"
local function numAt(s, i)
    local n = s:match("^%d+%.%d+", i) or s:match("^%d+", i)
    if not n then return nil end
    return n, i + #n - 1
end
-- what a citation is introduced by (on the lower-cased line). [3] `list`: a plural keyword may cite several numbers
-- ("ss.75.1, 77.1 and 78", "sections 78 and 78.1"); a singular one cites one, so "s.83 and 4 days" never reads s.4.
-- [4] `weak` (#887 review, lore 1): "section 2" is as often a part of a ship ("hull breach in section 2") as of the Code, so
-- a citation by the word section alone never makes a line a matter for the law - "s.83" does.
local CITE_KEYS = {
    { "()%f[%a]fro%s*()", "FRO" },
    { "()%f[%a]fso%s*()", "FSO" },
    { "()%f[%a]ss%.%s*()", "S", true },
    { "()%f[%a]sections%s+()", "S", true, true },
    { "()%f[%a]section%s+()", "S", false, true },
    { "()%f[%a]arts%.%s*()", "S", true },
    { "()%f[%a]articles%s+()", "S", true },
    { "()%f[%a]article%s+()", "S" },
    { "()%f[%a]art%.%s*()", "S" },
    { "()%f[%a]s%.%s*()", "S" },
    { "()%f[%a]csd%s+()", "S" },
}
local RANGE_SEP = "^%s+to%s+"
local LIST_SEP = { "^%s*,%s*", "^%s+and%s+", "^%s+or%s+", RANGE_SEP, "^%s*&%s*" }
-- a number in a list that COUNTS something is no section: "sections 83 and 2 officers were present", "ss.83, 2 days later"
local COUNTED = {}
for w in ("day days hour hours minute minutes week weeks month months year years officer officers ship ships man men crew"
    .. " more time times credit credits cr wing wings sector sectors fighter fighters people marine marines pilot pilots"
    .. " station stations squadron squadrons others of_them"):gmatch("%S+") do COUNTED[w] = true end

-- the printed sections strictly between two plain numbers, in numeric order: "ss.79 to 81" also cites s.80
local function between(lo, hi)
    lo, hi = tonumber(lo), tonumber(hi)
    local out = {}
    if not (lo and hi) or hi <= lo then return out end
    for _, id in ipairs(index().order) do
        local n = id:find("^%d+%.?%d*$") and tonumber(id)
        if n and n > lo and n < hi then out[#out + 1] = id end
    end
    table.sort(out, function(a, b) return tonumber(a) < tonumber(b) end)
    return out
end

local function classify(id)
    local I = index()
    if I.byId[id] then return "printed" end
    if I.sched[id] then return "scheduled" end
    if A.LawNotAdopted(id) then return "not_adopted" end
    return nil
end

-- pure: the sections a line of text cites, in the order it cites them. Returns
--   ids      - the cited sections that are PRINTED, each once ("s.78" is 78, never 78.1)
--   unknown  - what was cited that the Code does not have, as written ("s.999", "FRO 19.75", "article 1") - reported, never
--              guessed at or rounded to a neighbour
--   hits     - every citation: { id, raw, ok, cls = "printed"|"scheduled"|"not_adopted"|nil, weak, at }
--   other    - the cited sections the Schedule accounts for, each once: { id, cls = "scheduled"|"not_adopted", raw }
function A.LawCite(text)
    local s = tostring(text or "")
    local low = s:lower()
    local hits = {}
    local function hit(id, raw, at, weak)
        local cls = classify(id)
        hits[#hits + 1] = { id = id, raw = raw, ok = cls == "printed", cls = cls, at = at, weak = weak or nil }
    end
    for _, k in ipairs(CITE_KEYS) do
        for a, e in low:gmatch(k[1]) do
            local n, j = numAt(low, e)
            if n then
                local id = (k[2] == "S") and n or (k[2] .. " " .. n)
                hit(id, s:sub(a, j), a, k[4])
                if k[3] then
                    -- the rest of the list; subsection marks belong to the number before them: 78.1(2)(b)
                    local prev = n
                    while true do
                        local q = j + 1
                        while low:sub(q, q) == "(" do
                            local c = low:find(")", q, true)
                            if not c or c - q > 6 then break end
                            q = c + 1
                        end
                        local moved = false
                        for _, sp in ipairs(LIST_SEP) do
                            local _, b = low:find(sp, q)
                            if b then
                                local p = b + 1
                                local _, d = low:find("^s%.%s*", p)
                                if d then p = d + 1 end
                                local n2, j2 = numAt(low, p)
                                local nx = n2 and low:match("^%s+(%a+)", j2 + 1)
                                if n2 and not (nx and COUNTED[nx]) then
                                    if sp == RANGE_SEP then
                                        for i, rid in ipairs(between(prev, n2)) do hit(rid, "s." .. rid, p - 1 + i / 100, k[4]) end
                                    end
                                    hit(n2, "s." .. n2, p, k[4])
                                    j, prev, moved = j2, n2, true
                                end
                                break
                            end
                        end
                        if not moved then break end
                    end
                end
            end
        end
    end
    for a in low:gmatch("()%f[%a]sch%.") do hit("Sch.", s:sub(a, a + 3), a) end
    table.sort(hits, function(x, y) return x.at < y.at end)
    local ids, unknown, other, seenI, seenU, seenO = {}, {}, {}, {}, {}, {}
    for _, h in ipairs(hits) do
        if h.ok then
            if not seenI[h.id] then seenI[h.id] = true; ids[#ids + 1] = h.id end
        elseif h.cls then
            if not seenO[h.id] then seenO[h.id] = true; other[#other + 1] = { id = h.id, cls = h.cls, raw = h.raw } end
        elseif not seenU[h.raw] then
            seenU[h.raw] = true
            unknown[#unknown + 1] = h.raw
        end
    end
    return ids, unknown, hits, other
end

-- ------------------------------------------------------------------------------------------------ search
local STOP = { the = true, of = true, a = true, an = true, ["and"] = true, ["or"] = true, to = true, ["in"] = true, ["for"] = true,
               by = true, on = true, is = true, it = true, be = true, he = true, his = true, what = true, does = true, say = true,
               about = true, with = true, any = true, under = true }
local WHERE = { "title", "text", "notes" }

local function snippet(src, low, w)
    local p = low:find(w, 1, true)
    if not p then return clipw(src, 150) end
    local a = math.max(1, p - 50)
    local b = math.min(#src, p + #w + 100)
    local out = src:sub(a, b)
    if a > 1 then out = "..." .. (out:match("^%S*%s(.*)$") or out) end
    if b < #src then out = (out:match("^(.*)%s%S*$") or out) .. "..." end
    return out
end

-- pure: search the Code - its titles, texts and notes, case-insensitively. Every word must be found (a citation or a bare
-- number in the box opens that section first; a section the Schedule sets out finds the Schedule). Ranked by where it hit:
-- a title above a text above a note, then by the Code's own order. Capped at `max` (30); returns the results and how many
-- there were in all.
--   result: { id, title, where = "cited"|"number"|"title"|"text"|"notes", score, snip }
function A.LawSearch(q, max)
    max = math.max(1, math.floor(tonumber(max) or 30))
    local raw = trim(q)
    local low = raw:lower()
    local I = index()
    local res, seen = {}, {}
    local function put(id, score, where)
        local e = I.byId[id]
        if not e or seen[id] then return end
        seen[id] = true
        res[#res + 1] = { id = id, title = tostring(e.sec.title or ""), score = score, where = where, n = e.n }
    end
    -- a section number first, however short: "2" is s.2 (#887 review, lore 11)
    put(raw, 900, "number")
    put(raw:upper(), 900, "number")   -- "fro 107.02" typed in lower case
    local toks = {}
    if #low >= 2 then
        local ids, _, _, other = A.LawCite(raw)
        for _, id in ipairs(ids) do put(id, 1000, "cited") end
        for _, o in ipairs(other) do if o.cls == "scheduled" then put("Sch.", 1000, "cited") end end
        for word in low:gmatch("[%w%.'%-]+") do
            local w = word:gsub("^[%.'%-]+", ""):gsub("[%.'%-]+$", "")
            if #w >= 2 and not STOP[w] then toks[#toks + 1] = w end
        end
        if #toks == 0 and #low >= 3 then toks[1] = low end
    end
    for _, id in ipairs(I.order) do
        if #toks > 0 and not seen[id] then
            local e = I.byId[id]
            local sc, best, ok = 0, 3, true
            for _, w in ipairs(toks) do
                if e.tl:find(w, 1, true) then sc = sc + 30; best = 1
                elseif e.xl:find(w, 1, true) then sc = sc + 10; best = math.min(best, 2)
                elseif e.nl:find(w, 1, true) then sc = sc + 3
                else ok = false; break end
            end
            if ok then
                if #toks > 1 and e.tl:find(low, 1, true) then sc = sc + 20
                elseif #toks > 1 and e.xl:find(low, 1, true) then sc = sc + 5 end
                put(id, sc, WHERE[best])
            end
        end
    end
    table.sort(res, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        return a.n < b.n
    end)
    local out = {}
    for i = 1, math.min(max, #res) do
        local r = res[i]
        local e = I.byId[r.id]
        local w = toks[1] or low
        if r.where == "notes" then r.snip = snippet(e.notes, e.nl, w)
        elseif r.where == "title" or r.where == "cited" or r.where == "number" then r.snip = clipw(tostring(e.sec.text or ""), 150)
        else r.snip = snippet(tostring(e.sec.text or ""), e.xl, w) end
        out[i] = r
    end
    return out, #res
end

-- ------------------------------------------------------------------------------------------------ a code's differences
local function has(list, x)
    for _, y in ipairs(type(list) == "table" and list or {}) do if tostring(y) == x then return true end end
    return false
end

-- pure: the sections a code punishes by death - a set { [id] = true }.
--   the Fleet's: the OFFENCES (Part II) whose maximum is death - never s.139.1, the procedure for a sentence of death
--   a variant's: the sections its overlay names for death when it names them (the Terran "AGI collaboration (art. 130 ...)"
--   is one charge under art. 130, not every civil offence); otherwise the sections its capital offences cite
function A.LawCapital(v)
    local out = {}
    if type(v) ~= "table" or v.fleet then
        for _, id in ipairs(index().order) do
            local e = index().byId[id]
            local m = tostring(e.sec.max or ""):lower()
            if tostring(e.part.no) == "II" and m:find("^death") then out[id] = true end
        end
        return out
    end
    local ov = type(v.overlay) == "table" and v.overlay or {}
    if has(ov.forbid, "DEATH") then return out end
    if type(ov.death) == "table" and #ov.death > 0 then
        for _, id in ipairs(ov.death) do
            if index().byId[tostring(id)] then out[tostring(id)] = true end
        end
        return out
    end
    for _, c in ipairs(type(v.capital_offences) == "table" and v.capital_offences or {}) do
        for _, id in ipairs((A.LawCite(c))) do out[id] = true end
    end
    return out
end

-- split a maximum at its top-level "; " (a ";" inside brackets belongs to its clause)
local function clauses(m)
    local out, depth, cur = {}, 0, {}
    local i = 1
    while i <= #m do
        local ch = m:sub(i, i)
        if ch == "(" then depth = depth + 1 elseif ch == ")" then depth = math.max(0, depth - 1) end
        if ch == ";" and depth == 0 then
            out[#out + 1] = trim(table.concat(cur)); cur = {}
        else
            cur[#cur + 1] = ch
        end
        i = i + 1
    end
    if #cur > 0 then out[#out + 1] = trim(table.concat(cur)) end
    return out
end
local BARS = { { "^death", "DEATH" }, { "^imprisonment for life", "LIFE" }, { "^imprisonment for six days or more", "CONFINE_LONG" },
               { "^imprisonment for less than six days", "CONFINE_SHORT" } }

-- pure: a section's maximum under a code. The Fleet's as printed; a power's own: death where its code makes the section
-- capital, otherwise the Fleet's maximum without what that code does not allow (#887 review, lore 5: "Pact terms s.88 ...
-- Maximum: imprisonment for life" while Scale Plate shoots deserters).
function A.LawMaxFor(id, v)
    local sec = A.LawSection(id)
    if not sec then return "" end
    local m = tostring(sec.max or "")
    if type(v) ~= "table" or v.fleet or m == "" or m == "n/a" then return m end
    if A.LawCapital(v)[trim(id)] then return "death" end
    local ov = type(v.overlay) == "table" and v.overlay or {}
    local keep = {}
    for _, c in ipairs(clauses(m)) do
        local lc, barred = c:lower(), false
        for _, b in ipairs(BARS) do
            if lc:find(b[1]) and (b[2] == "DEATH" or has(ov.forbid, b[2])) then barred = true end
        end
        if not barred then keep[#keep + 1] = c end
    end
    if #keep == 0 then
        -- nothing of the Fleet's maximum is allowed: the gravest punishment this code does allow
        for _, sc in ipairs(type(index().code.scale) == "table" and index().code.scale or {}) do
            if sc.id ~= "DEATH" and not has(ov.forbid, sc.id) then keep[1] = tostring(sc.punishment or ""); break end
        end
    end
    return A.LawText(table.concat(keep, "; "), v)
end

local EV_PLAIN = { E0 = "suspicion", E1 = "attribution: a record naming him is enough", E2 = "proof", E3 = "aggravated proof" }

-- pure: how a power's own code differs on one section, in short in-world lines (none for the Fleet's Code). The
-- consequence first; "No trial" last (#887 review, lore 5: the recall gives the first lines, and the consequence is the one
-- that must not be lost).
function A.LawVariantNotes(id, v)
    local out = {}
    if type(v) ~= "table" or v.fleet then return out end
    local sec = A.LawSection(id)
    if not sec then return out end
    id = trim(id)
    local ov = type(v.overlay) == "table" and v.overlay or {}
    local name = tostring(v.code_name or "")
    local maxl = tostring(sec.max or ""):lower()
    if A.LawCapital(v)[id] then
        out[#out + 1] = has(ov.mandatory, id) and ("Under " .. name .. " death is mandatory: he shall suffer death.")
            or ("A capital offence under " .. name .. ".")
        if ov.death_needs then out[#out + 1] = "Death needs: " .. tostring(ov.death_needs) .. "." end
    elseif has(ov.forbid, "DEATH") and maxl:find("death", 1, true) then
        out[#out + 1] = name .. " allows no sentence of death."
    elseif maxl:find("death", 1, true) then
        out[#out + 1] = "Not a capital offence under " .. name .. "."
    end
    if has(ov.forbid, "LIFE") and maxl:find("life", 1, true) then out[#out + 1] = name .. " allows no imprisonment for life." end
    if has(ov.forbid, "CONFINE_LONG") and maxl:find("imprisonment", 1, true) then out[#out + 1] = name .. " imprisons no one." end
    if has(ov.aggravated, id) then out[#out + 1] = "Graver under " .. name .. " than in the Fleet's Code." end
    if ov.evidence_floor and sec.evidence == "E2" then
        out[#out + 1] = name .. " convicts on " .. (EV_PLAIN[tostring(ov.evidence_floor)] or tostring(ov.evidence_floor)) .. "."
    end
    if ov.no_trial then out[#out + 1] = "No trial: " .. name .. " is enforced without a court." end
    return out
end

-- pure: how a code rules on a foreign agent taken: { "an ally's agent: expelled", ... } (none for the Fleet's Code, whose
-- rule is FRO 105.05)
local RULING_WHO = { ally = "an ally's agent", neutral = "a neutral power's agent", hostile = "an enemy's agent",
                     employer = "an employer's agent", any = "any foreign agent" }
local RULING_ORDER = { "ally", "neutral", "hostile", "employer", "any" }
function A.LawRulings(v)
    local out = {}
    if type(v) ~= "table" or type(v.rulings) ~= "table" then return out end
    for _, k in ipairs(RULING_ORDER) do
        if v.rulings[k] then out[#out + 1] = RULING_WHO[k] .. ": " .. string.lower(tostring(v.rulings[k])) end
    end
    return out
end

-- ------------------------------------------------------------------------------------------------ recall (prompts)
-- A line is a matter for the law only when it carries a LAW-SPECIFIC word, whole-word. Never on combat or trade words
-- alone: "charge the frigate", "discharge the missiles", "execute the manoeuvre", "depth charges", "docking charges", "your
-- order has been executed", "docking regulations", "punishing fire", "hull breach in section 2", "a deserted station" are
-- war and trade, not law - so those words count only in their legal forms (#887 review, lore 1 and ui 2).
-- #912 S3 (F21) THE QUESTION ASKED PLAINLY. "What does your Code say about a pilot who deserts?" retrieved nothing: the gate
-- knew "the Code" but not "your Code", "deserting" but not "deserts", and no "what does the law say". These are legal frames
-- only (never "docking regulations", "a deserted station", "deserts of ice"), consulted only while LAW_CFG.plain is on -
-- SETTINGS > MILITARY "Officers know their Code when asked plainly" (OFF = the gate as before, byte for byte).
local function plainOn() return not (type(A.LAW_CFG) == "table" and A.LAW_CFG.plain == false) end
local LAW_WORDS_PLAIN = {
    "%f[%a]your%s+regulations%f[%A]", "%f[%a]our%s+regulations%f[%A]", "%f[%a]the%s+regulations%s+say", "%f[%a]against%s+regulations%f[%A]",
    "%f[%a]fleet%s+law%f[%A]", "%f[%a]the%s+law%s+says?%f[%A]", "%f[%a]under%s+the%s+law%f[%A]", "%f[%a]by%s+law%f[%A]",
    "%f[%a]under%s+your%s+law%f[%A]", "%f[%a]your%s+law%s+says?%f[%A]",
    -- CL1/CL2 security clearances (FSO 6, FSO 7): asked about his clearance, his screening, or what is classified
    -- (never bare "clearance" or "cleared for": in X4 that is docking - "I need your clearance code", "cleared for docking")
    "%f[%a]security%s+clearances?%f[%A]", "%f[%a]cleared%s+for%s+top%s+secret%f[%A]", "%f[%a]cleared%s+for%s+secret%f[%A]",
    "%f[%a]security%s+screening%f[%A]", "%f[%a]classified%f[%A]", "%f[%a]top%s+secret%f[%A]",
    -- the verb: "a pilot who deserts", "if a captain deserts his squadron" - never "deserts of ice"
    "%f[%a]who%s+deserts%f[%A]", "%f[%a]deserts%s+h[ie][sr]%f[%A]", "%f[%a]deserts%s+their%f[%A]", "%f[%a]deserts%s+the%s+fleet%f[%A]",
    "%f[%a]deserts%s+the%s+squadron%f[%A]", "%f[%a]deserts%s+%a+%s+post%f[%A]",
}
-- the Code by its owner, capital C as "the Code" is: "your Code", "our Code", "his Code", "their Code"
local CODE_OWNED = { "%f[%a][Yy]our Code%f[%A]", "%f[%a][Oo]ur Code%f[%A]", "%f[%a][Hh]is Code%f[%A]", "%f[%a][Tt]heir Code%f[%A]" }
local LAW_WORDS = {
    "%f[%a]courts?[%s%-]+martial",
    "%f[%a]charges%s+against%f[%A]", "%f[%a]on%s+charges%s+of%f[%A]", "%f[%a]press%a*%s+charges%f[%A]",
    "%f[%a]drop%a*%s+the%s+charges%f[%A]", "%f[%a]fac%a*%s+charges%f[%A]",
    "%f[%a]charge[%s%-]+sheet", "%f[%a]charged%s+with%f[%A]",
    "%f[%a]charge%s+him%s+with%f[%A]", "%f[%a]charge%s+her%s+with%f[%A]", "%f[%a]charge%s+you%s+with%f[%A]",
    "%f[%a]on%s+a%s+charge%f[%A]", "%f[%a]lay%s+a%s+charge", "%f[%a]laid%s+a%s+charge", "%f[%a]bring%s+a%s+charge",
    "%f[%a]brought%s+a%s+charge", "%f[%a]the%s+charge%s+against",
    "%f[%a]articles%s+of%f[%A]", "code%s+of%s+service%s+discipline", "%f[%a]csd%f[%A]", "%f[%a]service%s+discipline",
    "%f[%a]defen[cs]e%s+act%f[%A]", "%f[%a]military%s+law%f[%A]",
    "%f[%a]fleet%s+regulations%f[%A]", "%f[%a]service%s+regulations%f[%A]", "%f[%a]military%s+regulations%f[%A]",
    "%f[%a]naval%s+regulations%f[%A]", "%f[%a]regulations%s+and%s+orders%f[%A]",
    "%f[%a]treason", "%f[%a]traitor", "%f[%a]mutin",
    "%f[%a]desertion%f[%A]", "%f[%a]deserters?%f[%A]", "%f[%a]deserting%f[%A]",
    -- "deserted his post", never "a desert outpost" or "the abandoned outpost"
    "%f[%a]desert%a*%s+post%f[%A]", "%f[%a]desert%a*%s+[%a']+%s+post%f[%A]",
    "%f[%a]abandon%a*%s+post%f[%A]", "%f[%a]abandon%a*%s+[%a']+%s+post%f[%A]",
    "%f[%a]insubordinat", "%f[%a]disobe",
    "%f[%a]punishments?%f[%A]", "%f[%a]punished%s+for%f[%A]", "%f[%a]punish%s+him%f[%A]", "%f[%a]punish%s+her%f[%A]",
    "%f[%a]punish%s+you%f[%A]", "%f[%a]punish%s+me%f[%A]",
    "%f[%a]demot", "%f[%a]strip%a*%s+[%a']+%s+of%s+rank%f[%A]", "%f[%a]strip%a*%s+[%a']+%s+of%s+[%a']+%s+rank%f[%A]",
    "%f[%a]reliev%a*%s+of%s+%a*%s*command%f[%A]", "%f[%a]reliev%a*%s+of%s+%a*%s*duty%f[%A]",
    "%f[%a]reliev%a*%s+%a+%s+of%s+%a*%s*command%f[%A]", "%f[%a]reliev%a*%s+%a+%s+of%s+%a*%s*duty%f[%A]",
    "%f[%a]reliev%a*%s+%a+%s+%a+%s+of%s+%a*%s*command%f[%A]", "%f[%a]reliev%a*%s+%a+%s+%a+%s+of%s+%a*%s*duty%f[%A]",
    "%f[%a]removal%s+from%s+command",
    "%f[%a]dishono[u]?rabl[ey]%s+discharge", "%f[%a]discharged?%s+you%f[%A]", "%f[%a]discharged?%s+him%f[%A]",
    "%f[%a]discharged?%s+her%f[%A]", "%f[%a]discharged?%s+from%s+the%s+fleet", "%f[%a]discharged?%s+from%s+the%s+service",
    "%f[%a]discharged?%s+from%s+the%s+navy",
    "%f[%a]execute%s+him%f[%A]", "%f[%a]execute%s+her%f[%A]", "%f[%a]execute%s+you%f[%A]", "%f[%a]execute%s+me%f[%A]",
    "%f[%a]executed%s+for%f[%A]", "%f[%a]public%s+execution", "%f[%a]execution%s+for%f[%A]", "%f[%a]firing%s+squad",
    "%f[%a]put%s+to%s+death", "%f[%a]death%s+sentence", "%f[%a]sentence%s+of%s+death", "%f[%a]sentenced%f[%A]",
    "%f[%a]maximum%s+sentence", "%f[%a]sentence%s+for%f[%A]", "%f[%a]sentence%s+him%f[%A]", "%f[%a]sentence%s+her%f[%A]",
    "%f[%a]sentence%s+you%f[%A]", "%f[%a]his%s+sentence%f[%A]", "%f[%a]her%s+sentence%f[%A]",
    "%f[%a]imprison%a*%s+him%f[%A]", "%f[%a]imprison%a*%s+her%f[%A]",
    "%f[%a]under%s+arrest", "%f[%a]arrest%s+him%f[%A]", "%f[%a]arrest%s+her%f[%A]", "%f[%a]arrest%s+you%f[%A]", "%f[%a]arrested%f[%A]",
    "%f[%a]tribunal", "%f[%a]summary%s+hearing", "%f[%a]plead%a*%s+guilty", "%f[%a]awol%f[%A]", "%f[%a]absent%s+without%s+leave",
    "%f[%a]dereliction", "%f[%a]conduct%s+unbecoming",
    "%f[%a]for%s+cowardice%f[%A]", "%f[%a]cowardice%s+in%s+the%s+face%f[%A]", "%f[%a]cowardice%s+before%s+the%s+enemy",
    "%f[%a]defected%f[%A]", "%f[%a]defection", "%f[%a]defectors?%f[%A]", "%f[%a]board%s+of%s+inquiry", "%f[%a]court%s+of%s+inquiry",
    -- the law in plain words (#887 review, lore 2): orders refused, an unlawful order, the brig, theft, drink, bribes, a
    -- trial, guilt, crimes, a spy caught, a man who fled
    "%f[%a]refus%a*%s+[%a%s]-orders?%f[%A]", "%f[%a]unlawful", "%f[%a]lawful%s+command", "%f[%a]lawful%s+orders?%f[%A]",
    "%f[%a]illegal%s+orders?%f[%A]", "%f[%a]brig%f[%A]", "%f[%a]stole%s+from%f[%A]", "%f[%a]drunk%s+on%s+duty", "%f[%a]brib",
    "%f[%a]on%s+trial%f[%A]", "%f[%a]guilty%f[%A]", "%f[%a]crimes?%f[%A]", "%f[%a]offences?%f[%A]", "against%s+the%s+law%f[%A]",
    "%f[%a]spy%f[%A][^.!?]-%f[%a]caught%f[%A]", "%f[%a]caught%f[%A][^.!?]-%f[%a]spy%f[%A]",
    "%f[%a]he%s+fled%f[%A]", "%f[%a]she%s+fled%f[%A]", "%f[%a]you%s+fled%f[%A]",
}
-- a superior struck ("struck the captain", "struck a superior") - never "we struck the Xenon frigate"
for _, r in ipairs({ "superior", "captain", "commander", "lieutenant", "admiral", "commodore", "officer", "ensign" }) do
    LAW_WORDS[#LAW_WORDS + 1] = "%f[%a]struck%s+[%a']*%s*" .. r .. "%f[%A]"
end
-- a man to be executed ("he will be executed") - never "your order has been executed"
for _, p in ipairs({ "he", "she" }) do
    for _, f in ipairs({ "will%s+be", "was", "has%s+been", "must%s+be", "shall%s+be", "is%s+to%s+be" }) do
        LAW_WORDS[#LAW_WORDS + 1] = "%f[%a]" .. p .. "%s+" .. f .. "%s+executed%f[%A]"
    end
end
-- each power's own code by name ("the Writ of Xaar", "Patriarchal Law") is the law too - two words or more, so "the rules"
-- of the Vigor Syndicate never fires on "the rules of engagement"
local function codeNames()
    if CODE_NAMES then return CODE_NAMES end
    CODE_NAMES = {}
    local function addName(n)
        n = tostring(n or ""):lower():gsub("%b()", ""):gsub(",.*$", ""):gsub("^%s*the%s+", "")
        n = trim(n)
        local words = 0
        for _ in n:gmatch("%S+") do words = words + 1 end
        if words >= 2 then CODE_NAMES[#CODE_NAMES + 1] = "%f[%a]" .. n:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0") .. "%f[%A]" end
    end
    local law = type(A.LAW) == "table" and A.LAW or {}
    for _, f in ipairs(type(law.factions) == "table" and law.factions or {}) do
        addName(f.code_name)
        addName((A.LawCitePrefix(f)))
    end
    return CODE_NAMES
end

-- pure: does this line carry a law-specific word? (the position, and what matched) - nil when it does not
function A.LawWordIn(text)
    local s = tostring(text or "")
    local low = s:lower()
    for _, p in ipairs(LAW_WORDS) do
        local a = low:find(p)
        if a then return a, p end
    end
    local a = s:find("%f[%a][Tt]he Code%f[%A]")   -- "the Code", capital C: not "the code to the cargo bay"
    if a then return a, "the Code" end
    if plainOn() then   -- #912 S3 (F21)
        for _, p in ipairs(LAW_WORDS_PLAIN) do
            local b = low:find(p)
            if b then return b, p end
        end
        for _, p in ipairs(CODE_OWNED) do
            local b = s:find(p)
            if b then return b, p end
        end
    end
    for _, p in ipairs(codeNames()) do
        a = low:find(p)
        if a then return a, p end
    end
    return nil
end

-- what the law says on each matter, once the line is about the law. In the order the line raises them - the GRAVE matters
-- (treason, spying, mutiny: [3] = true) before the rest - and the first section of each matter before the second of any.
local TOPICS = {
    { { "%f[%a]treason", "%f[%a]traitor", "%f[%a]turncoat", "%f[%a]betray" }, { "78.1" }, true },
    { { "%f[%a]spy%f[%A]", "%f[%a]spies%f[%A]", "%f[%a]spying", "%f[%a]espionage", "%f[%a]leak", "%f[%a]secrets?%f[%A]",
        "%f[%a]classified", "%f[%a]foreign%s+agent", "%f[%a]informant" }, { "75.1", "78" }, true },
    { { "%f[%a]mutin" }, { "80", "79" }, true },
    { { "%f[%a]defect[eiot]" }, { "88", "194.1" } },
    { { "%f[%a]desert", "%f[%a]abandon%a*%s+post%f[%A]", "%f[%a]abandon%a*%s+[%a']+%s+post%f[%A]" }, { "88" } },
    { { "%f[%a]awol%f[%A]", "absent%s+without%s+leave", "%f[%a]absence" }, { "90" } },
    { { "%f[%a]insubordinat", "%f[%a]insolen", "%f[%a]contempt", "%f[%a]insult" }, { "85" } },
    { { "%f[%a]disobe", "%f[%a]refus%a*%s+[%a%s]-orders?%f[%A]", "%f[%a]ignor%a*%s+%a*%s*orders?%f[%A]" },
      { "83", "FRO 19.015" } },
    { { "%f[%a]struck%f[%A]", "%f[%a]strik%a*%s+an?%s+superior", "%f[%a]assault" }, { "84" } },
    { { "%f[%a]coward", "%f[%a]fled%f[%A]", "%f[%a]ran%s+from" }, { "74", "73" } },
    { { "%f[%a]fail%a*%s+to%s+engage", "%f[%a]refus%a*%s+to%s+engage", "%f[%a]not%s+engag" }, { "73" } },
    { { "%f[%a]courts?[%s%-]+martial", "%f[%a]tribunal", "%f[%a]on%s+trial%f[%A]", "%f[%a]trial%f[%A]", "%f[%a]try%s+him%f[%A]",
        "%f[%a]try%s+her%f[%A]" }, { "165.191", "165" } },
    { { "%f[%a]charges?%f[%A]", "%f[%a]charged%f[%A]", "%f[%a]charge[%s%-]+sheet" }, { "FRO 102.07", "FRO 103.05" } },
    { { "%f[%a]demot", "%f[%a]reduc%a*%s+in%s+rank", "%f[%a]reduce%s+you", "%f[%a]strip%a*%s+[%a']+%s+of%s+[%a']*%s*rank%f[%A]" },
      { "143", "FRO 104.10" } },
    { { "%f[%a]reliev", "%f[%a]removal%s+from%s+command" }, { "FRO 101.09", "FRO 15.01" } },
    { { "%f[%a]discharg", "%f[%a]dismiss", "%f[%a]cashier", "%f[%a]disgrace" }, { "141", "FRO 15.01" } },
    { { "%f[%a]execut", "%f[%a]firing%s+squad", "put%s+to%s+death", "%f[%a]death%s+sentence", "sentence%s+of%s+death" }, { "139.1" } },
    { { "%f[%a]punish", "%f[%a]sentenc", "%f[%a]imprison" }, { "139", "203.1" } },
    { { "%f[%a]arrest", "%f[%a]custody", "%f[%a]brig%f[%A]" }, { "155", "158" } },
    { { "%f[%a]drunk", "%f[%a]intoxicat" }, { "97" } },
    { { "%f[%a]stole", "%f[%a]steal", "%f[%a]theft", "%f[%a]thief", "%f[%a]embezzl" }, { "114" } },
    { { "%f[%a]neglig", "%f[%a]dereliction", "%f[%a]neglect" }, { "124" } },
    { { "%f[%a]false%s+report", "%f[%a]falsif", "%f[%a]forged", "%f[%a]forgery" }, { "125" } },
    { { "%f[%a]false%s+accusation", "%f[%a]false%s+charge" }, { "96" } },
    { { "%f[%a]perjur", "%f[%a]false%s+evidence", "under%s+oath" }, { "119" } },
    { { "%f[%a]conspir" }, { "128" } },
    { { "%f[%a]scandal", "%f[%a]unbecoming" }, { "92" } },
    { { "%f[%a]lost%s+%a*%s*ship", "%f[%a]lose%s+%a*%s*ship", "%f[%a]hazard", "%f[%a]strand" }, { "104" } },
    { { "%f[%a]escort" }, { "105" } },
    { { "without%s+orders", "unlawful%s+engagement", "rules%s+of%s+engagement", "opened%s+fire" }, { "77.1" } },
    { { "%f[%a]prisoners?%f[%A]", "%f[%a]pows?%f[%A]" }, { "76" } },
    { { "%f[%a]mercy", "%f[%a]pardon", "%f[%a]clemency" }, { "249.1" } },
    { { "%f[%a]appeal" }, { "230" } },
    { { "%f[%a]evidence", "%f[%a]proof", "%f[%a]corroborat", "%f[%a]witness" }, { "FRO 107.02", "FRO 107.03" } },
    { { "summary%s+hearing", "%f[%a]infraction" }, { "163", "FRO 120.02" } },
    { { "%f[%a]inquir", "%f[%a]investigat" }, { "FRO 108.01", "FRO 101.09" } },
    { { "foreign%s+service", "approached%s+by", "%f[%a]recruited" }, { "FSO 1" } },
    { { "%f[%a]seniority" }, { "144" } },
    { { "lawful%s+command", "lawful%s+order", "unlawful%s+order", "illegal%s+order", "manifestly%s+unlawful" }, { "FRO 19.015", "83" } },
    { { "%f[%a]disloyal", "%f[%a]sedit" }, { "94", "82" } },
    { { "%f[%a]brib", "%f[%a]kickback" }, { "117" } },
    { { "subject%s+to%s+the%s+code" }, { "60" } },
    { { "%f[%a]guilty%f[%A]", "%f[%a]plead" }, { "192", "FRO 107.02" } },
    { { "%f[%a]crimes?%f[%A]", "%f[%a]offences?%f[%A]", "against%s+the%s+law", "%f[%a]legal%f[%A]", "%f[%a]illegal%f[%A]" }, { "129", "130" } },
}
-- #912 S3 (F21): matters a plain question raises that the list above does not name (only while LAW_CFG.plain is on)
local TOPICS_PLAIN = {
    { { "%f[%a]coward" }, { "73", "74" } },
    { { "%f[%a]drink%a*%s+on%s+duty", "%f[%a]drinking%s+on%s+watch" }, { "97" } },
    { { "%f[%a]security%s+clearances?%f[%A]", "%f[%a]cleared%s+for%s+t?o?p?%s*secret%f[%A]", "%f[%a]classified%f[%A]", "%f[%a]top%s+secret%f[%A]" }, { "FSO 6" } },
    { { "%f[%a]screening%f[%A]", "%f[%a]screened%f[%A]" }, { "FSO 7" } },
}
A.LAW_RECALL_MAX = 2
A.LAW_UNKNOWN_MAX = 3      -- made-up citations echoed back, at most (#887 review, ui 7)

-- the section's text without its own number in front ("83 Every person..." -> "Every person..."), in the code's own words
local function headOf(sec, n, v)
    local t, id = tostring(sec.text or ""), tostring(sec.s or "")
    local bare = id:gsub("^FRO%s+", "")
    if t:sub(1, #bare + 1) == bare .. " " then t = t:sub(#bare + 2) end
    return clipw(A.LawText(t, v), n)
end

-- F5/F6: retain the existing index, topic ordering and two-section allowance. Only legal lines get here.
-- Flag-striking and yielding a ship are surrender; mineral/production yield is not.
local function surrenderTopic(low)
    local flagA, flagB
    for _, verb in ipairs({ "strik%a*", "struck" }) do
        for _, article in ipairs({ "", "the%s+", "their%s+", "his%s+", "her%s+", "our%s+", "your%s+", "my%s+" }) do
            local a, b = low:find("%f[%a]" .. verb .. "%s+" .. article .. "colou?rs?%f[%A]")
            if a and (not flagA or a < flagA) then flagA, flagB = a, b end
        end
    end
    local at = low:find("%f[%a]surrender") or flagA
    if not at and low:find("%f[%a]enemy%f[%A]") then
        for _, article in ipairs({ "", "the%s+", "their%s+", "his%s+", "her%s+", "our%s+", "your%s+", "my%s+", "a%s+" }) do
            for _, object in ipairs({ "ship", "vessel", "station", "command", "position", "fleet", "forces" }) do
                local a = low:find("%f[%a]yield%a*%s+" .. article .. object .. "%f[%A]")
                if a and (not at or a < at) then at = a end
            end
        end
    end
    if not at then return nil end
    local fire
    for _, pattern in ipairs({ "%f[%a]fir%a*%s+on%f[%A]", "%f[%a]fir%a*%s+at%f[%A]", "%f[%a]shoot%a*%s+at%f[%A]", "%f[%a]shoot%a*%s+surrender" }) do
        local a, b = low:find(pattern)
        if a and a < at then
            local between = low:sub(b + 1, at - 1)
            if #between <= 100 and not between:find("[%.;!?]") and not between:find("%f[%a]then%f[%A]")
                and not between:find("%f[%a]before%f[%A]") and not between:find("%f[%a]after%f[%A]")
                and not between:find("%f[%a]until%f[%A]") then fire = true end
        end
    end
    return { at = at, id = fire and "FRO 19.015" or "73", hint = "surrender", flagA = flagA, flagB = flagB }
end
local EXCERPT_SKIP = { they = true, their = true, them = true, her = true, she = true, ["if"] = true, who = true,
    when = true, which = true, would = true, could = true, should = true, still = true, have = true, been = true,
    happens = true, happen = true, this = true, that = true, code = true, section = true, clause = true,
    commander = true, commanders = true, officer = true, officers = true, person = true,
    guilty = true, offence = true, accused = true, punishment = true, sentence = true, conviction = true,
    liable = true, death = true, imprisonment = true, life = true, cowardice = true, traitorously = true }
local EXCERPT_MAX = 900
local function bodyOf(sec, v)
    local t, id = tostring(sec.text or ""), tostring(sec.s or "")
    local bare = id:gsub("^FRO%s+", "")
    if t:sub(1, #bare + 1) == bare .. " " then t = t:sub(#bare + 2) end
    return A.LawText(t, v)
end
-- Whole governing prefix + whole operative clause. A centred word fragment can silently lose a qualification.
-- The shared sentencing tail is not a clause discriminator: the adjusted maximum below owns those bands.
local function recallExcerpt(sec, query, hits, hint, v)
    local body = bodyOf(sec, v)
    local marks, count = {}, {}
    for a, letter in body:gmatch("()%((%l)%)") do
        if a == 1 or body:sub(a - 1, a - 1):match("[%s,;]") then
            marks[#marks + 1] = { at = a, letter = letter }; count[letter] = (count[letter] or 0) + 1
        end
    end
    if #marks < 2 or marks[1].letter ~= "a" then
        -- A short rule with no penalty (e.g. FRO19.015) can be given whole when its actual topic was raised.
        if hint and tostring(sec.max or "") == "n/a" and #body <= EXCERPT_MAX then return body, true end
        return nil
    end
    local clauses = {}
    for i, mark in ipairs(marks) do
        local part = trim(body:sub(mark.at, marks[i + 1] and marks[i + 1].at - 1 or #body))
        if i == #marks then
            local tail = part:lower():find(",%s*is%s+guilty%s+of%s+an?%s+offence")
            if tail then part = trim(part:sub(1, tail - 1)) end
        end
        clauses[#clauses + 1] = { text = part:gsub("[,;]%s*$", ""), letter = mark.letter }
    end
    local requested, seen = {}, {}
    for _, hit in ipairs(hits) do
        if hit.id == tostring(sec.s) and hit.raw and query:sub(hit.at, hit.at + #hit.raw - 1) == hit.raw then
            local letter = query:sub(hit.at + #hit.raw):match("^%s*%((%a)%)")
            if letter and not seen[letter:lower()] then requested[#requested + 1] = letter:lower(); seen[letter:lower()] = true end
        end
    end
    local selected = {}
    if #requested > 0 then
        for _, letter in ipairs(requested) do
            if not count[letter] then return nil, false, " Requested clause (" .. letter .. ") is not present in this section." end
            if count[letter] ~= 1 then return nil end -- repeated nested labels need their full subsection, never a guessed one
            for _, clause in ipairs(clauses) do if clause.letter == letter then selected[#selected + 1] = clause.text end end
        end
    else
        local words, used = {}, {}
        for word in query:lower():gmatch("%a+") do
            if #word >= 4 and not STOP[word] and not EXCERPT_SKIP[word] then
                local stem = word:gsub("ing$", ""):gsub("ed$", ""):gsub("s$", "")
                if #stem >= 4 then word = stem end
                if not used[word] then words[#words + 1] = word; used[word] = true end
            end
        end
        local best, bestScore, tied = nil, 0, false
        for _, clause in ipairs(clauses) do
            local low, score = clause.text:lower(), 0
            for _, word in ipairs(words) do if low:find("%f[%a]" .. word .. "%a*%f[%A]") then score = score + 1 end end
            if hint and low:find(hint, 1, true) then score = score + 100 end
            if count[clause.letter] == 1 then
                if score > bestScore then best, bestScore, tied = clause, score, false
                elseif score > 0 and score == bestScore then tied = true end
            end
        end
        if best and not tied then selected[1] = best.text end
    end
    if #selected == 0 then return nil end
    local excerpt = trim(body:sub(1, marks[1].at - 1)) .. " ... " .. table.concat(selected, " ... ")
    if #excerpt > EXCERPT_MAX then return nil, false, " The requested clause is not included in this brief; do not infer its rule from the heading." end
    return excerpt .. " ...", true
end

-- pure: for ordinary conversation (an officer) or a council sitting: at most two short lines of the Code - the sections the
-- line cites, then those on the matters it raises - and ONLY when the line is about the law (a law-specific word, or a
-- citation such as "s.83" of a section in force; "section 2" alone is not enough). "" otherwise, and "" when the law has
-- nothing to give on it (no bare header). `who`: the power whose code it is (nil / "player" = the Fleet's Code).
-- opts.council: the council's header; opts.force: the matter is known to be one for the law (a spy caught in the realm).
-- Citing a section is words: this tells the speaker what the law says; it charges no one.
-- #912 S3 (F12) A SECTION THAT DOES NOT EXIST, CITED IN A REPLY. LawCite ran on the player's line only; the reply was never
-- checked. A section the speaker cites that is not in his Code is a checkable false claim: logged (LAWCHECK) and counted
-- (A._lawFalse), never shown to the player (honesty lives in the logs). Returns the unknown ids (empty = clean).
A._lawFalse = A._lawFalse or 0
function A.LawCheckReply(reply, who, tag)
    if not plainOn() then return {} end
    local s = tostring(reply or "")
    if s == "" then return {} end
    local okc, _, unknown = pcall(A.LawCite, s)
    if not okc or type(unknown) ~= "table" or #unknown == 0 then return {} end
    A._lawFalse = (tonumber(A._lawFalse) or 0) + 1
    local v = A.LawFaction(who)
    log("LAWCHECK " .. tostring(tag or "") .. " the reply cites " .. table.concat(unknown, ", ") .. " - not in "
        .. tostring(v.code_name or "the Code") .. " (false citations so far: " .. A._lawFalse .. ")")
    return unknown
end

function A.LawRecall(text, who, opts)
    local s = tostring(text or "")
    if s:find("^%s*$") then return "" end
    local _, unknown, hits, other = A.LawCite(s)
    local strong = false
    for _, h in ipairs(hits) do
        if not h.weak and h.cls then strong = true; break end   -- "s.83", "s.87" (Schedule), "s.98" (not adopted)
    end
    if not (opts and opts.force) and not strong and not A.LawWordIn(s) then return "" end
    local low = s:lower()
    local v = A.LawFaction(who)
    local ov = type(v.overlay) == "table" and v.overlay or {}
    local I = index()
    local picks, seen = {}, {}
    local function add(id)
        if not id or #picks >= A.LAW_RECALL_MAX or seen[id] then return end
        local e = I.byId[id]
        if not e and not I.sched[id] then return end
        -- a code without trials has no courts and no Fleet Regulations; a code without death no sentence of death (lore 5)
        if e and ov.no_trial and (tostring(e.part.no) == "IV" or tostring(e.part.no) == "V" or id == "139.1") then return end
        if id == "139.1" and has(ov.forbid, "DEATH") then return end
        seen[id] = true
        picks[#picks + 1] = id
    end
    for _, h in ipairs(hits) do if h.ok or h.cls == "scheduled" then add(h.id) end end
    local raised = {}
    local surrender = surrenderTopic(low)
    local hints = {}
    if surrender then
        raised[#raised + 1] = { at = surrender.at, k = 0, ids = { surrender.id }, grave = 1 }
        hints[surrender.id] = surrender.hint
    end
    for k, t in ipairs(TOPICS) do
        local at
        for _, p in ipairs(t[1]) do
            local a = low:find(p)
            -- "struck their colours" is not striking a superior. A separate actual assault still keeps its topic.
            if a and surrender and surrender.flagA and p == "%f[%a]struck%f[%A]"
                and a >= surrender.flagA and a <= surrender.flagB then a = low:find(p, surrender.flagB + 1) end
            if a and (not at or a < at) then at = a end
        end
        if at then raised[#raised + 1] = { at = at, k = k, ids = t[2], grave = t[3] and 0 or 1 } end
    end
    table.sort(raised, function(x, y)
        if x.grave ~= y.grave then return x.grave < y.grave end
        if x.at ~= y.at then return x.at < y.at end
        return x.k < y.k
    end)
    if plainOn() then   -- #912 S3 (F21): matters asked about plainly (after the listed ones, so nothing before moves)
        for k, t in ipairs(TOPICS_PLAIN) do
            local at
            for _, p in ipairs(t[1]) do
                local a = low:find(p)
                if a and (not at or a < at) then at = a end
            end
            if at then raised[#raised + 1] = { at = at, k = 1000 + k, ids = t[2], grave = 1 } end
        end
        table.sort(raised, function(x, y)
            if x.grave ~= y.grave then return x.grave < y.grave end
            if x.at ~= y.at then return x.at < y.at end
            return x.k < y.k
        end)
    end
    for round = 1, 2 do for _, r in ipairs(raised) do add(r.ids[round]) end end
    local na = {}
    for _, o in ipairs(other) do if o.cls == "not_adopted" then na[#na + 1] = o.id end end
    if #picks == 0 and #unknown == 0 and #na == 0 then return "" end   -- nothing the law gives: no bare header (ui 3, lore 7)
    local name = tostring(v.code_name or "")
    local cite = v.fleet and A.LawCiteText("83", v) or tostring(v.cite_as or "")
    local _, style = A.LawCitePrefix(v)
    local out = {}
    if opts and opts.council then
        out[1] = "\nYOUR REALM'S LAW, as it bears on what just happened: " .. name .. " (a section is cited by its number, exactly"
            .. " as printed: '" .. cite .. "'). You may cite it in your statement; citing it decides nothing by itself."
    else
        out[1] = " THE LAW YOU SERVE UNDER: " .. name .. ". If you cite it, cite a section by its number exactly as printed ('"
            .. cite .. "'; " .. style .. "78 is not " .. style .. "78.1) and never a section not given here. Citing a section is your word, not a"
            .. " sentence: it charges no one."
    end
    for _, id in ipairs(picks) do
        local e = I.byId[id]
        local l
        if e then
            local excerpt, _, missing = recallExcerpt(e.sec, s, hits, hints[id], v)
            l = "- " .. A.LawCiteText(id, v) .. " " .. A.LawTitle(id, v) .. ": " .. (excerpt or headOf(e.sec, 110, v)) .. (missing or "")
            local m = A.LawMaxFor(id, v)
            if m ~= "" and m ~= "n/a" then
                -- Conditional bands are one rule; never cut off the qualifier or an alternative penalty.
                l = l .. " Maximum: " .. m .. ((m:sub(-1) == ".") and "" or ".")
            end
            local vn = A.LawVariantNotes(id, v)
            for i = 1, math.min(2, #vn) do l = l .. " " .. vn[i] end
        else
            local sc = I.sched[id]
            l = "- " .. A.LawCiteText(id, v) .. " " .. capf(A.LawText(sc.title, v)) .. ": in force, set out in the Schedule."
            local m = tostring(sc.max or "")
            if m ~= "" and m ~= "n/a" then l = l .. " Maximum: " .. A.LawText(m, v) .. "." end
        end
        out[#out + 1] = l
    end
    if #unknown > 0 then
        local shown = {}
        for i = 1, math.min(A.LAW_UNKNOWN_MAX, #unknown) do shown[i] = unknown[i] end
        out[#out + 1] = "- Not in " .. name .. ": " .. table.concat(shown, ", ") .. ((#unknown > #shown) and ", and others" or "")
            .. " - there is no such section."
    end
    if #na > 0 then
        local shown = {}
        for i = 1, math.min(A.LAW_UNKNOWN_MAX, #na) do shown[i] = A.LawCiteText(na[i], v) end
        out[#out + 1] = "- Not in force: " .. table.concat(shown, ", ") .. ((#na > #shown) and ", and others" or "")
            .. " - not adopted into " .. name .. "."
    end
    return table.concat(out, "\n")
end

-- ------------------------------------------------------------------------------------------------ settings + prompt hooks
-- SETTINGS: MILITARY "Officers cite the Code" (your officers; a foreign officer his own power's law), POLITICAL "Councils
-- cite their law". Both ON by default; persisted in their own save card.
A.LAW_CFG = A.LAW_CFG or { officers = true, councils = true }
if A.LAW_CFG.plain == nil then A.LAW_CFG.plain = true end   -- #912 S3: the Code found when asked plainly (saved with the rest)
A._lawCfgTouched = A._lawCfgTouched or {}   -- switches the player set this session: the stored record never undoes them
local CFG_TOKEN = "aic_law_cfg"
function A.LawCfgSave()
    if not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    c.v = 1
    for k, val in pairs(A.LAW_CFG) do c[k] = val end
    A.StoreCard(CFG_TOKEN, c)
end
function A.LawCfgSet(key, v)
    if A.LAW_CFG[key] == nil then return false end
    A.LAW_CFG[key] = v and true or false
    A._lawCfgTouched[key] = true
    A.LawCfgSave()
    log("THE CODE setting " .. tostring(key) .. " = " .. tostring(A.LAW_CFG[key]))
    return true
end
function A.LawHydrate()
    if A._lawHydrated or not A.LoadCard then return end
    A._lawHydrated = true
    A.LoadCard(CFG_TOKEN, function(card)
        if type(card) ~= "table" then return end
        for k in pairs(A.LAW_CFG) do
            -- #887 review (lore 12): a switch set before the record was read stands; the held write then saves it
            if card[k] ~= nil and not A._lawCfgTouched[k] then A.LAW_CFG[k] = card[k] and true or false end
        end
        log("THE CODE settings restored: officers cite it " .. (A.LAW_CFG.officers and "ON" or "OFF")
            .. ", councils " .. (A.LAW_CFG.councils and "ON" or "OFF"))
    end)
end

-- an officer of the player's, in conversation (RankPromptBlock) or reporting (aic_reports): the Fleet's Code
function A.LawPromptOfficer(said)
    if A.LAW_CFG.officers == false then return "" end
    local ok, s = pcall(A.LawRecall, said, "player")
    return (ok and type(s) == "string") and s or ""
end
-- who of another power serves under its code (#887 review, ui 4): its captains, marines, crews, police and officials - never
-- a trader or a civilian, who is told no law of service
local SERVES = { captain = true, marine = true, service_crew = true, police_security = true, faction_representative = true,
                 high_command = true, head_of_state = true }
-- an officer of another power: his own power's code, and only a power the Code has a variant for
function A.LawPromptForeign(facid, said, role)
    if A.LAW_CFG.officers == false then return "" end
    if A.RoleAuthority then
        local okr, _, arche = pcall(A.RoleAuthority, role)
        if okr and arche and not SERVES[arche] then return "" end
    end
    local _, own = A.LawFaction(facid)
    if not own then return "" end
    local ok, s = pcall(A.LawRecall, said, facid)
    return (ok and type(s) == "string") and s or ""
end
-- a faction council (StratCouncilPrompt): what just happened and its grievances are the line. `griev` the grievance lines
-- as listed; `raw` the grievances themselves ({ kind, text, against }) - a spy caught inside the realm ("scandal") is a
-- matter for its law whatever the words, and the council is told how its code rules on a foreign agent taken (lore 6).
-- A power whose code sits in no council (csd.json council = false: the Pact, the Faithful, the clans) gets none.
function A.LawPromptCouncil(fac, reasons, griev, raw)
    if A.LAW_CFG.councils == false then return "" end
    local v, own = A.LawFaction(fac)
    if not own or v.council == false then return "" end
    local force = false
    for _, g in ipairs(type(raw) == "table" and raw or {}) do
        if type(g) == "table" and g.kind == "scandal" then force = true end
    end
    local said = table.concat(type(reasons) == "table" and reasons or {}, "; ") .. " " .. table.concat(type(griev) == "table" and griev or {}, " ")
    local ok, s = pcall(A.LawRecall, said, fac, { council = true, force = force })
    s = (ok and type(s) == "string") and s or ""
    if force and s ~= "" then
        local rl = A.LawRulings(v)
        if #rl > 0 then s = s .. "\n- " .. tostring(v.code_name) .. " on a foreign agent taken: " .. table.concat(rl, "; ") .. "." end
    end
    return s
end

if A.GuardStore then A.GuardStore(CFG_TOKEN, A.LawCfgSave, A.LawHydrate) end   -- #781 never write before the read
do
    local _, n = A.LawIndex()
    log("aic_law.lua loaded: the Code of Service Discipline, " .. tostring(n) .. " sections, "
        .. tostring(type(A.LAW) == "table" and type(A.LAW.factions) == "table" and #A.LAW.factions or 0) .. " codes of other powers")
end
