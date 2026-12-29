-- aic_dutylog.lua - MEMORY-QUALITY-1 slice 3 (#272): the work log is briefed as duty, apart from what they remember of you.
-- Claude, 2026-12-19. Ken: "the memories can't be a string of syntax ... it needs to be words and summaries of things."
--
-- Live 1188 (Meli Noore, raw dump C1188): "What you remember about the player" was six order-log and SITREP strings
-- ("I reported to the Commander: SITREP 361:21 FROM OFF Meli Noore (Drill (Mineral) Vanguard) / LOC:  / ENEMY: none in contact /
-- OWN: ... / ACTION: engage - NOT CARRIED OUT: FDO-530 no such course / LOSSES: none ...") and one real memory. In save_011, 543 of
-- 872 stored memories (62%) are category "report": by weight they take the eight places a briefing has, so a person asked how
-- they are has nothing of the commander to draw on.
--
-- What this file does (nothing is deleted or rewritten on the card - the records stay as filed):
--   1. the eight places go to what is NOT a report; the briefing asks the card for more until they are filled
--   2. at most A.DUTY.keep reports, newest first, ride in a block of their own, "YOUR RECENT DUTY", each as one plain sentence
--   3. a recalled archive page keeps at most A.DUTY.keep report lines, each as that same plain sentence
-- SETTINGS > SOCIAL > CONVERSATION "Memories in their own words" (s_memWords) governs it; OFF = briefed as filed, as before.
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][DUTY] " .. tostring(m)) end end

A.DUTY = A.DUTY or { keep = 3, personal = 8, wide = 40, lineMax = 260 }
A.DUTY_HEAD = " YOUR RECENT DUTY - your own log of orders and reports. It is the record of your work, not what you think of the"
    .. " commander: draw on it only when the talk turns to your work, and never recite it: "

function A.DutyOn() return not (A.MEMWORDS and A.MEMWORDS.on == false) end

local function s(v) return v == nil and "" or tostring(v) end
local function trim(t) return (s(t):gsub("^%s+", ""):gsub("%s+$", "")) end
-- cut at the last whole sentence or clause that fits; failing that at a word. Never mid-word, never a dangling opener
local function cut(t, max)
    t = trim(t)
    if #t <= max then return t end
    local c = t:sub(1, max)
    local stop
    for pos in c:gmatch("()[%.;] ") do if pos > max * 0.45 then stop = pos end end
    if stop then return (c:sub(1, stop - 1)) end
    c = c:gsub("%s+%S*$", "")
    return (c:gsub("[%s,;:%(%-]+$", ""))
end
-- a registration ("FDO-530") beside the ship's name says nothing aloud: "the Asp (WGA-187)", "the Ceres ERX-569" and
-- "(FDO-530: why)" lose it. Where it is the only name the ship has ("the attack on BME-553") it stays
local function nocode(t)
    t = s(t):gsub("%s*%(%u%u%u%-%d%d%d%)", "")
    t = t:gsub("(%u[%w']*%)?) %u%u%u%-%d%d%d%f[^%d]", "%1")
    t = t:gsub("%(%u%u%u%-%d%d%d:?%s*", "(")
    t = t:gsub("^%u%u%u%-%d%d%d:?%s*", "")
    t = t:gsub("(%d+) (%a+)%(s%)", function(n, w) return n .. " " .. w .. (n == "1" and "" or "s") end)
    return (t:gsub("%(%s*%)", ""):gsub("%s%s+", " "):gsub("%s+([%.,;:%)])", "%1"))
end

-- pure: the fields of a report's wire text ("... / ENEMY: none in contact / OWN: ...") -> { NAME = value }
local function wireFields(body)
    local f, n = {}, 0
    for part in (s(body) .. " / "):gmatch("(.-)%s/%s") do
        local k, v = part:match("^%s*(%u[%u ]+):%s*(.*)$")
        if k then f[k] = trim(v); n = n + 1 end
    end
    return f, n
end
local function none(v) v = s(v):lower(); return v == "" or v == "none" or v:find("^none ") ~= nil or v:find("^no ships of mine") ~= nil end

-- pure: one report as filed (or as the display prose left it) -> one plain sentence. A record this does not know is tidied
-- and cut; nothing is ever added to it
function A.DutyLine(text)
    local t = trim(text)
    local hour, body = t:match("SITREP[^%d/]-(%d+):%d+%s+FROM.-%s/%s(.*)$")
    if not hour then hour, body = t:match("AAR[^%d/]-(%d+):%d+%s+FROM.-%s/%s(.*)$") end
    if hour then
        local f = wireFields(body)
        local out = {}
        local to = t:match("^I reported to ([^:]-): SITREP")
        to = (to and to ~= "the Commander" and to ~= "the player") and (" to " .. to) or ""
        if f.LOC and f.LOC ~= "" then out[#out + 1] = "in " .. nocode(f.LOC) end
        for _, k in ipairs({ "IMMEDIATE", "PRIORITY", "ROUTINE" }) do
            if f[k] and f[k] ~= "" then out[#out + 1] = (nocode(f[k]):gsub("[%.%s]+$", "")) end
        end
        if f.ENEMY then out[#out + 1] = none(f.ENEMY) and "no enemy in contact" or ("enemy: " .. nocode(f.ENEMY)) end
        if f.OWN and not none(f.OWN) then out[#out + 1] = "own ships: " .. nocode(f.OWN) end
        if f.ACTION and f.ACTION ~= "" then
            local what, why = f.ACTION:match("^(.-)%s+%-%s+NOT CARRIED OUT:?%s*(.*)$")
            if what then
                why = trim(nocode(why))
                out[#out + 1] = "the order to " .. what .. " was not carried out" .. (why ~= "" and (" (" .. why .. ")") or "")
            else
                out[#out + 1] = "action: " .. nocode(f.ACTION)
            end
        end
        if f.LOSSES then out[#out + 1] = none(f.LOSSES) and "no losses" or ("losses: " .. nocode(f.LOSSES)) end
        if f.REQUEST and not none(f.REQUEST) then out[#out + 1] = "I asked for " .. nocode(f.REQUEST) end
        if #out > 0 then
            local line = "At hour " .. hour .. " I reported" .. to .. ": " .. table.concat(out, "; ")
            return cut(line:gsub("[%.%s]+$", ""), A.DUTY.lineMax)
        end
    end
    local tidy = (A.MemTidy and A.MemTidy(t)) or t
    return cut(nocode(tidy):gsub("[%.%s]+$", ""), A.DUTY.lineMax)
end

-- pure: is this archived memory body a report? (the archive holds the text only, so the shape decides)
local SHAPES = { "^Orders of mine ", "^I reported to the ", "^As governor I reported", "^After the fight %(", "^SITREP",
    "^%[incident%]", "^%[inquiry%]", "^%[loss%]" }
function A.DutyShaped(text)
    local t = trim(text)
    for _, p in ipairs(SHAPES) do if t:find(p) then return true end end
    return false
end

-- pure: the card's reports, by their filed text and by what the briefing shows of them -> { [text] = fact }
-- Live 1191: 12 of an own captain's 14 "memories that matter" (card.imp) were reports, and that list carries no category -
-- the briefing shows all of it first, so three order logs stayed among her memories. There the record's shape decides, and a
-- report's own hour stamp dates it
function A.DutyIndex(card)
    local idx = {}
    local prose = A.FactForDisplay or tostring
    local function put(raw, f)
        idx[raw] = f
        local ok, p = pcall(prose, raw)
        if ok and p then idx[s(p)] = f end
    end
    if type(card) ~= "table" then return idx end
    for _, f in ipairs(type(card.facts) == "table" and card.facts or {}) do
        if type(f) == "table" and f.c == "report" then put(s(f.t), f) end
    end
    for _, m in ipairs(type(card.imp) == "table" and card.imp or {}) do
        local raw = type(m) == "table" and s(m.t) or ""
        if raw ~= "" and not idx[raw] and (m.c == "report" or A.DutyShaped(raw)) then
            put(raw, { t = raw, c = "report", d = tonumber(m.d) or tonumber(raw:match("^I reported to [^:]-: %u+[^%d/]-(%d+):%d")) or 0 })
        end
    end
    return idx
end

-- the turn's memories -> personal (what they remember of the commander), duty (their reports, newest first, as plain sentences).
-- lines = what the pick chose (display text); recalled = recall chose them for this line (then nothing is added: it answered
-- the line). pick(k) = the card's k heaviest visible memories, to fill the places the reports gave up
function A.DutyBrief(card, lines, recalled, pick)
    if not A.DutyOn() or type(lines) ~= "table" or type(card) ~= "table" then return lines, nil end
    local idx = A.DutyIndex(card)
    local personal, duty, seen = {}, {}, {}
    for _, l in ipairs(lines) do
        local k = s(l)
        seen[k] = true
        if idx[k] then duty[#duty + 1] = { l = k, d = tonumber(idx[k].d) or 0, i = #duty } else personal[#personal + 1] = l end
    end
    if #duty == 0 then return lines, nil end
    if not recalled and type(pick) == "function" and #personal < A.DUTY.personal then
        local ok, wide = pcall(pick, A.DUTY.wide)
        for _, l in ipairs(ok and type(wide) == "table" and wide or {}) do
            if #personal >= A.DUTY.personal then break end
            local k = s(l)
            if not seen[k] and not idx[k] then personal[#personal + 1] = l; seen[k] = true end
        end
    end
    table.sort(duty, function(a, b) if a.d ~= b.d then return a.d > b.d end return a.i < b.i end)
    -- newest first, but one of a kind before a second of it: three "orders that could not be carried out" say one thing
    local out, said, kinds, later = {}, {}, {}, {}
    for _, e in ipairs(duty) do
        local line = A.DutyLine(e.l)
        local kind = line:match("^(.-):") or line
        kind = kind:gsub("%d+", "")
        if line ~= "" and not said[line] then
            said[line] = true
            if kinds[kind] then later[#later + 1] = line
            elseif #out < A.DUTY.keep then kinds[kind] = true; out[#out + 1] = line end
        end
    end
    for _, line in ipairs(later) do if #out >= A.DUTY.keep then break end out[#out + 1] = line end
    log("briefed " .. #personal .. " memories of the commander and " .. #out .. " of " .. #duty .. " reports as duty")
    return personal, out
end

-- the block (aic_providers.lua memory.duty): nothing when the turn carries no reports
function A.DutyBlockFor(T)
    local d = type(T) == "table" and T.dutyFacts or nil
    if type(d) ~= "table" or #d == 0 then return nil end
    return A.DUTY_HEAD .. table.concat(d, "; ") .. "."
end

-- a recalled archive page (aic_history.lua): at most A.DUTY.keep report lines over the whole recall, each as a plain sentence.
-- state = { n = 0 } shared by the pages of one recall. Lines that are not "Memory (...): <report>" pass untouched
function A.DutyArchivePage(text, state)
    if not A.DutyOn() or type(state) ~= "table" then return text end
    local out = {}
    for line in (s(text) .. "\n"):gmatch("(.-)\n") do
        local head, body = line:match("^(Memory %(hour %d+[^%)]*%): )(.*)$")
        if head and A.DutyShaped(body) then
            state.n = (state.n or 0) + 1
            if state.n <= A.DUTY.keep then out[#out + 1] = head .. A.DutyLine(body) .. "." else state.dropped = (state.dropped or 0) + 1 end
        else
            out[#out + 1] = line
        end
    end
    return table.concat(out, "\n")
end

log("aic_dutylog.lua loaded")
