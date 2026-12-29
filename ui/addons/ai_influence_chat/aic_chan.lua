-- aic_chan.lua - THE COMM CHANNEL'S ROWS (UI-15, GH #107; Ken approved the "AiLive Comm Channel" concept 2026-11-03).
-- A pure data module: it turns the channel history into the rows the plate draws. Three kinds of line:
--   you  - what the commander said
--   them - what the correspondent said, with *stage directions* split out as their own line
--   rec  - what the GAME did: an entry written as a record (err = true, the "[...]" notes) AND a "[...]" line the receipts
--          append under a reply ("\n[Not carried out: ...]", "\n[Confirmed: ...]", "\n[No confirmation yet]"). Both used to be
--          drawn as the correspondent's speech, under their name (audit COMM-02) - and a record written after a reply pushed
--          the reply itself up into the grey one-line TURN slot.
-- A record gets a verb from the board's report-verb contract (ACCEPTED / UNDER WAY / DONE / REFUSED / FAILED / CANCELLED /
-- NOT CONFIRMED / WAITING ON YOU) or the receipt word the game already writes (RECEIVED, NOTHING HANDED OVER, ...). A record
-- the table does not know reads RECORD: shown, never dropped. Verbs stay short (14 letters at most): they sit in the gutter.
-- SETTINGS (SOCIAL > CONVERSATION): "Comm channel look" NEW / CLASSIC (CLASSIC draws the plate exactly as before);
-- "Game record lines" BRIEF / FULL (BRIEF clips a long record on the plate; EXPAND always shows it whole);
-- "Suggested lines" FILL THE BOX / SEND AT ONCE (batch 155: a suggestion is put in the box to edit and send, as the concept
-- draws it; SEND AT ONCE is the old one-click send).
AI_Influence = AI_Influence or {}
local A = AI_Influence
A.CHAN = A.CHAN or { look = 1, record = 1, fill = 1 }   -- look 1 NEW / 2 CLASSIC; record 1 BRIEF / 2 FULL; fill 1 FILL / 2 SEND
if A.CHAN.fill == nil then A.CHAN.fill = 1 end
A.CHAN.BRIEF_MAX = A.CHAN.BRIEF_MAX or 120
-- the verbs' colours (the approved concept's): green done, amber waiting on you, red refused/failed, blue facts, grey neutral
A.CHAN_COL = A.CHAN_COL or {
    green = { r = 61, g = 220, b = 132, a = 100 }, amber = { r = 245, g = 165, b = 36, a = 100 }, red = { r = 226, g = 96, b = 76, a = 100 },
    blue = { r = 79, g = 195, b = 255, a = 100 }, grey = { r = 143, g = 182, b = 216, a = 100 }, steel = { r = 110, g = 150, b = 190, a = 100 },
}

-- first match wins; patterns run on the lower-cased record with its brackets removed. A step-by-step receipt names its worst
-- outcome first, so one refused step is never hidden behind the step that went through.
local VERBS = {
    -- an explicit record prefix is the receipt's own verdict and outranks any word in the body (Codex FIX on 164: a confirmed
    -- ship named "Ship Under Way" read UNDER WAY, one named "Cancelled" read CANCELLED; both are ACCEPTED)
    { "^confirmed", "ACCEPTED", "blue" },
    { "^under way", "UNDER WAY", "green" },
    { "^nothing handed over", "NOTHING MOVED", "grey" },
    { "^the reply arrived", "GARBLED", "grey" },
    { "^transfer failed", "FAILED", "red" },
    { "^refused by doctrine", "REFUSED", "red" },
    { "^not carried out", "REFUSED", "red" },
    { "^promotion to .- withheld", "REFUSED", "red" },          -- aic_rank: the regulations or the bar said no
    { "^no promotion recorded", "NO ORDER GIVEN", "grey" },     -- aic_rank: the words did not confer a rank (live, batch 154)
    { "^no appointment recorded", "NO ORDER GIVEN", "grey" },   -- aic_rank: the player's own office (Codex 342204a, live batch 157)
    { "no appointment as .- recorded", "NO ORDER GIVEN", "grey" },   -- "Fleet Personnel: no appointment as X recorded" (544ed8c, live 160)
    { ": refused", "REFUSED", "red" },
    { ": failed", "FAILED", "red" },
    { "nothing was paid", "NOTHING MOVED", "grey" },
    { "^no confirmation yet", "NOT CONFIRMED", "grey" },
    { "cancelled", "CANCELLED", "grey" },
    { "off the table", "CANCELLED", "grey" },
    { "^you receive", "RECEIVED", "green" },
    { "^transfer complete", "DONE", "green" },
    { "^dossier delivered", "DELIVERED", "green" },
    { "^not now", "WAITING ON YOU", "amber" },
    { "^you authorise", "AUTHORISED", "blue" },
    { "^pay ", "WAITING ON YOU", "amber" },
    { "^hire ", "WAITING ON YOU", "amber" },
    { "^enter the amount", "WAITING ON YOU", "amber" },
    { "^you raised", "CITED", "blue" },
    { "under way", "UNDER WAY", "green" },
    { "accepted", "ACCEPTED", "blue" },
    { "^confirmed", "ACCEPTED", "blue" },
}

local function trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
local function unbracket(s)
    s = trim(s)
    -- live 247: "[RAW] capture stopped and cleared" read "RAW] capture..." - a leading tag is part of the words, kept whole
    if s:match("^%[%u[%u%d_]*%]%s") then return s end
    if s:sub(1, 1) == "[" then s = s:sub(2) end   -- each side on its own: a record cut short still reads by its first words
    if s:sub(-1) == "]" then s = s:sub(1, -2) end
    return trim(s)
end

-- pure: one record -> { verb, col, text } (col = a key of the plate's palette; the text keeps its own words, brackets removed)
-- the ship codes of your people -> their names, as the flight notices name them (aic_hudstrip.lua): the tracker's pilot, else
-- the corps roster's officer. Codes not in it stay as they are.
function A.ChanCodeNames()
    local names = {}
    for _, o in ipairs((A._tracker and A._tracker.officers) or {}) do
        if type(o) == "table" and o.id and o.id ~= "" then names[o.id] = ((o.pilot or "") ~= "" and o.pilot) or o.name end
    end
    for _, o in ipairs(type(A._corpsOfficers) == "table" and A._corpsOfficers or {}) do
        if type(o) == "table" and o.id and o.id ~= "" and not names[o.id] and (o.name or "") ~= "" then
            names[o.id] = o.name   -- the line already names the ship's class ("Asp now on patrol")
        end
    end
    return names
end
function A.ChanRecord(raw)
    local body = unbracket(raw)
    -- live 245: "Confirmed: WGA-187 (patrol): ..." - a ship of ours reads as its pilot, as on the flight notices
    -- GEMINI #191 (AGENT-WAYS): escort charter records name the protected vessel ("XYK-699 (Cerberus Vanguard)"), not its pilot
    local _bl = body:lower()
    if not (_bl:find("escort charter", 1, true) or _bl:find("warship escort", 1, true)) then
        local names = A.ChanCodeNames()
        body = body:gsub("%f[%w](%u%u%u%-%d%d%d)%f[^%w]", function(c) return names[c] end)
    end
    -- live 176: "Confirmed: weapons_free: ..." - the game's words, not an order's internal name (engine ids through OrderWords,
    -- the mod's own verbs by their spaces)
    if A.OrderWords then body = A.OrderWords(body) end
    if A.StepWords then body = A.StepWords(body) end   -- 643
    body = body:gsub("(%l)_(%l)", "%1 %2")
    -- CLAUDE (Codex paused) 634 (live 2026-11-13: "ACKNOWLEDGED - Aquila now on moving"): a duty that is a doing word reads
    -- "now moving", "now holding position"; a duty that is a thing stays "now on patrol", "now on escort duty"
    body = body:gsub(" now on (%l+ing)%f[%A]", " now %1")
    local low = body:lower()
    for _, v in ipairs(VERBS) do
        if low:find(v[1]) then return { verb = v[2], col = v[3], text = body } end
    end
    return { verb = "RECORD", col = "steel", text = body }
end

-- pure: a reply -> its parts in order: { kind = "say"|"dir"|"rec", text }. *x* is a stage direction; a line that is wholly
-- "[...]" is a record the game appended under the reply.
function A.ChanSplitReply(raw)
    local parts = {}
    for line in (tostring(raw or "") .. "\n"):gmatch("(.-)\r?\n") do
        local t = trim(line)
        if t:match("^%[.*%]$") then
            parts[#parts + 1] = { kind = "rec", text = t }
        elseif t ~= "" then
            local pos = 1
            while pos <= #t do
                local a1, a2, d = t:find("%*(.-)%*", pos)
                local say = trim(t:sub(pos, (a1 or (#t + 1)) - 1))
                if say ~= "" then
                    if parts[#parts] and parts[#parts].kind == "say" then parts[#parts].text = parts[#parts].text .. " " .. say
                    else parts[#parts + 1] = { kind = "say", text = say } end
                end
                if not a1 then break end
                d = trim(d)
                if d ~= "" then parts[#parts + 1] = { kind = "dir", text = d } end
                pos = a2 + 1
            end
        end
    end
    return parts
end

local function recRow(raw, brief)
    local r = A.ChanRecord(raw)
    local text = r.text
    local max = tonumber(A.CHAN.BRIEF_MAX) or 120
    -- live 452: "No petition: Chi t'Nnt did not agree ... Nothing was put ..." - a 125-letter line lost its last two words to save
    -- five letters. BRIEF now cuts only a line that is really long, and at the end of a sentence when one fits.
    if brief and #text > max + 40 then
        local cut
        for i = max - 4, 30, -1 do
            if text:sub(i, i) == "." and (text:sub(i + 1, i + 1) == " " or i == #text) then cut = i; break end
        end
        text = cut and (text:sub(1, cut) .. " ...") or (text:sub(1, max - 4):gsub("%s+%S*$", "") .. " ...")
    end
    return { kind = "rec", verb = r.verb, col = r.col, text = text }
end

-- pure (#383, 820): the spoken reply inside a JSON-shaped answer -> text, or nil when none can be read. Live 819 (gpt-oss-120b,
-- Takahashi): '{"final{" :"reply\":\"Commander, Admiral Jackson has not yet ...' - the object quoted once more, so the key reads
-- reply\":\" and the plain pattern missed it. A reply cut before its closing quote is still not speech: nil.
function A.ChanJsonReply(txt)
    local t = tostring(txt or "")
    local inner = t:match('"reply"%s*:%s*"(.-)"%s*,') or t:match('"reply"%s*:%s*"(.-)"%s*}')
    if not inner then inner = t:match('reply\\"%s*:%s*\\"(.-)\\"%s*[,}]') end
    if not inner or trim(inner) == "" then return nil end
    -- 821 (review P3): the quoted-again shape escapes twice (\\n, \\") - any run of backslashes before n or a quote goes
    return trim((inner:gsub('\\+"', '"'):gsub("\\+n", " "):gsub("\n", " ")))
end

-- pure: the rows of the latest exchange - the commander's last line and everything after it, in order (the correspondent's
-- speech, their stage directions, every record). history = { { role, text, err } }, oldest first. opts.brief clips long
-- records (SETTINGS "Game record lines" BRIEF). With no line from the commander yet, the latest entry alone. opts.from: start
-- at that entry instead (EXPAND shows the last few entries whole).
function A.ChanRows(history, opts)
    opts = opts or {}
    local h = type(history) == "table" and history or {}
    local from = #h
    for i = #h, 1, -1 do
        if type(h[i]) == "table" and h[i].role == "user" and not h[i].err then from = i break end
    end
    if tonumber(opts.from) then from = math.floor(tonumber(opts.from)) end
    if from < 1 then from = 1 end
    local rows = {}
    for i = from, #h do
        local it = h[i]
        local txt = type(it) == "table" and it.text
        if txt and trim(txt) ~= "" then
            if it.role == "user" and not it.err then
                rows[#rows + 1] = { kind = "you", text = trim(txt) }
            elseif it.err then
                rows[#rows + 1] = recRow(txt, opts.brief)
            elseif trim(txt):sub(1, 1) == "{" then
                -- #383 never raw JSON on the plate: the reply inside it, or a plain record that it was lost
                local inner = A.ChanJsonReply(txt)
                if inner then rows[#rows + 1] = { kind = "them", text = inner }
                else rows[#rows + 1] = recRow("[The reply arrived cut short - nothing was ordered. Say it again.]", false) end
            else
                for _, p in ipairs(A.ChanSplitReply(txt)) do
                    if p.kind == "rec" then rows[#rows + 1] = recRow(p.text, opts.brief)
                    else rows[#rows + 1] = { kind = (p.kind == "dir") and "dir" or "them", text = p.text } end
                end
            end
        end
    end
    -- batch 161: one record line, said once - live on 160 the rank gate's note and the receipt's fallback note were the same
    -- words, drawn twice in a row
    for i = #rows, 2, -1 do
        local a, b = rows[i], rows[i - 1]
        if a.kind == "rec" and b.kind == "rec" and a.text == b.text then table.remove(rows, i) end
    end
    -- batch 160: the turn's dice check is a record of its own, right after the commander's LATEST line - the one it judged
    -- (UI-15 proof 1; EXPAND shows earlier exchanges above it)
    local lastYou
    for i = #rows, 1, -1 do if rows[i].kind == "you" then lastYou = rows[i].text; break end end
    local cr = A.ChanCheckRow(opts.check, lastYou)   -- the check judged the latest line until a newer one pins it (aic_menu)
    if cr then
        -- live 340: a check pinned to its line (aic_menu stamps .line when a new line is sent) stays under THAT line; out of view, none
        local want = type(opts.check) == "table" and opts.check.line and trim(tostring(opts.check.line)) or nil
        local at
        for i = #rows, 1, -1 do if rows[i].kind == "you" and (not want or rows[i].text == want) then at = i + 1 break end end
        if at or not want then table.insert(rows, at or (#rows + 1), cr) end
    end
    return rows
end

-- pure: the plate's dice check ({ intent, chance, roll, tier } - aic_uix.lua sets X4_Terminal_Menu.lastCheck) -> a CHECK record
-- row, coloured by how it fell; nil when there was no check. The words are the plate's own: what was tried, the odds, the roll.
local CHECK_COL = { CRITICAL = "green", SUCCESS = "green", PARTIAL = "amber", FAIL = "red", CATASTROPHIC = "red" }
function A.ChanCheckRow(ck, line)
    if type(ck) ~= "table" or not ck.intent then return nil end
    local tier = string.upper(tostring(ck.tier or ""))
    local intent = tostring(ck.intent):gsub("^%l", string.upper)
    if ck.claim and tostring(ck.intent) == "deceive" then intent = "Claim" end   -- 619 CLAIM-DICE-1: "Deceive" names the DECEIVE button only
    local text = intent .. " - " .. tostring(ck.chance or "?") .. "% chance, rolled " .. tostring(ck.roll or "?")
                 .. ((tier ~= "") and (": " .. tier) or "")
    text = (A.DndRefusalLabel and A.DndRefusalLabel(ck)) or text -- CODEX DEC105 data-label hook, no layout change
    -- DEC-133 UX (live 451): a petition carry says why its odds are what they are - your standing, their interests, earlier asks
    if tostring(ck.intent) == "persuade" and A.PetitionCheckWhy then
        local okW, why = pcall(A.PetitionCheckWhy, ck.line or line)
        if okW and type(why) == "string" and why ~= "" then text = text .. " - " .. why end
    end
    return { kind = "rec", verb = "CHECK", col = CHECK_COL[tier] or "steel", text = text }
end

-- pure: the correspondent's reply before this exchange (the quiet TURN line above it): speech only, records and stage
-- directions left out, and which of their replies it was. nil when there is none.
function A.ChanPrevSaid(history)
    local h = type(history) == "table" and history or {}
    local last
    for i = #h, 1, -1 do
        if type(h[i]) == "table" and h[i].role == "user" and not h[i].err then last = i break end
    end
    for i = (last or 1) - 1, 1, -1 do
        local it = h[i]
        if type(it) == "table" and it.role ~= "user" and not it.err and it.text then
            local said = {}
            if trim(it.text):sub(1, 1) == "{" then   -- 820 (live 819): the TURN line showed a raw JSON reply; its speech, or nothing
                local inner = A.ChanJsonReply(it.text)
                if inner then said[1] = inner end
            else
                for _, p in ipairs(A.ChanSplitReply(it.text)) do if p.kind == "say" then said[#said + 1] = p.text end end
            end
            if #said > 0 then
                local n = 0
                for j = 1, i do local e = h[j]; if type(e) == "table" and e.role ~= "user" and not e.err then n = n + 1 end end
                return table.concat(said, " "), n
            end
        end
    end
    return nil
end

-- pure: about how many plate lines the rows take (the plate places itself from the bottom up, so over-counting is the safe side)
function A.ChanLines(rows, prev, perLine)
    perLine = tonumber(perLine) or 70
    local n = prev and 1 or 0
    for _, r in ipairs(rows or {}) do
        local t = tostring(r.text or "")
        if r.kind == "you" and #t > 140 then t = t:sub(1, 140) end
        n = n + math.max(1, math.ceil(#t / perLine))
    end
    return math.max(1, n)
end

-- the draw: adds the rows to a transcript table (column 1 the speaker gutter, column 2 the text). o = { name, turn (which of
-- the correspondent's replies prev was), prev (ChanPrevSaid), font (the italic face), gfs / fs (gutter / text font size, nil =
-- the table's own), clean (the surface's text cleaner), col = { you, them, dir, muted, rec = { green, amber, red, blue, grey, steel }, recText } }. Returns the
-- number of rows drawn.
function A.ChanDraw(ht, rows, o)
    o = o or {}
    local col = o.col or {}
    local recCol = col.rec or {}
    local n = 0
    local function line(label, labelColor, text, textColor, italic)
        if o.clean then text = tostring(o.clean(text) or "") end   -- the surface's own ASCII guard (Zekton has no other glyphs)
        local row = ht:addRow(false, o.rowBg and { bgColor = o.rowBg } or {})   -- RU: optional dark plate behind a message (expanded channel)
        row[1]:createText(label or "", { color = labelColor or col.muted, fontsize = o.gfs or 8 })
        if italic then row[2]:createText(text, { wordwrap = true, color = textColor, font = o.font, fontsize = o.fs })
        else row[2]:createText(text, { wordwrap = true, color = textColor, fontsize = o.fs }) end
        n = n + 1
    end
    if o.prev and o.prev ~= "" then
        local p = tostring(o.prev)
        if #p > 110 then p = p:sub(1, 110):gsub("%s+%S*$", "") .. " ..." end
        line("TURN " .. tostring(math.max(1, tonumber(o.turn) or 1)), col.muted, p, col.muted)
    end
    local name = A.ChanGutterName(o.name)   -- live 235: never "DANIELLE S"
    local named = false
    for _, r in ipairs(rows or {}) do
        if r.kind == "you" then
            local t = tostring(r.text)
            if #t > 140 then t = t:sub(1, 140) .. " ..." end
            line("YOU", col.you, t, col.you)
            named = false
        elseif r.kind == "them" then
            line(named and "" or name, col.them, r.text, col.them)
            named = true
        elseif r.kind == "dir" then
            line("", nil, r.text, col.dir, true)
        elseif r.kind == "rec" then
            -- the game's own line: its verb in the gutter in the verb's colour, the words plain beside it
            line(r.verb, recCol[r.col] or recCol.steel, r.text, col.recText)
            named = false   -- a reply after a record names its speaker again
        end
    end
    -- batch 162 THE THINKING STATE (o.thinking: the commander's line is the newest and his answer is on its way)
    if o.thinking then line(name, col.muted, ". . .", col.muted, true) end
    if n == 0 then line(name, col.them, "Say something, Commander - or pick a line below.", col.them) end
    return n
end

-- pure: what a click on a suggested line does. "fill" puts it in the box to edit and send (SETTINGS "Suggested lines" FILL
-- THE BOX); "send" sends it at once - SEND AT ONCE, and always for a control the plate shows as a choice (a payment's
-- "__pay_full", a confirm gate's yes/no while an action is pending), which is a button, not a line to edit.
function A.ChanSuggestAct(line, pending)
    line = tostring(line or "")
    if (A.CHAN and A.CHAN.fill) == 2 or pending or line == "" or line:match("^%s*__") then return "send" end
    return "fill"
end

-- UI-16 (a player on Nexus, 2026-12-05: "so the player can reply with a single digit during combat"): "1", "2" or "3" typed alone
-- says that suggested line - the numbers the row already draws beside them. SETTINGS (SOCIAL > CONVERSATION) "Type a number to
-- say a suggestion". A number is said as it is when he is still answering, when a payment or a yes/no is on the table, when
-- his last line asks for a number ("how many fighters?") and when his reply carries its own numbered list (he knows his list).
if A.CHAN.num == nil then A.CHAN.num = true end
A.CHAN_ASKS_NUMBER = { "how many", "how much", "how far", "how long", "how soon", "what number", "which number", "number of",
    "what amount", "a number", "what price", "how big", "what size" }
-- pure: (the typed text, the choices the row draws from, the conversation history, the pending action) -> the line to say | nil
function A.ChanNumberPick(text, choices, history, pending)
    if (A.CHAN and A.CHAN.num) == false or pending then return nil end
    local d = tostring(text or ""):match("^%s*([1-3])%s*[%.%)]?%s*$")
    if not d then return nil end
    local shown = {}   -- the same three the row draws, in the same order (aic_menu.lua, aic_comm.lua)
    for _, c in ipairs(choices or {}) do
        if type(c) == "table" and c.line and c.line ~= "" and #shown < 3 then shown[#shown + 1] = c end
    end
    local c = shown[tonumber(d)]
    if not c or tostring(c.line):match("^%s*__") then return nil end
    local last
    for i = #(history or {}), 1, -1 do
        local h = history[i]
        if type(h) == "table" and not h.err then last = h break end
    end
    if last and last.role == "user" then return nil end   -- he is still answering: no numbers are drawn
    if last then
        local low = " " .. tostring(last.text or ""):lower():gsub("%s+", " ") .. " "
        for _, q in ipairs(A.CHAN_ASKS_NUMBER) do
            if low:find(q, 1, true) then return nil end
        end
        if low:find("[%s%(]1[%.%)]%s") and low:find("[%s%(]2[%.%)]%s") then return nil end
    end
    return tostring(c.line)
end

-- pure: the rail's "he knows" chips for this correspondent. Own crew serve under you - they are not sizing up your wealth,
-- fleet or holdings (Ken 2026-10-26), so a known-UNKNOWN chip is dropped for them; the facts they hold stay. nil when none.
function A.ChanKnows(knows, own)
    if type(knows) ~= "table" then return nil end
    local out, seen = {}, {}
    for _, it in ipairs(knows) do
        local key = (type(it) == "table") and tostring(it.t or "") or tostring(it or "")
        if not (own and type(it) == "table" and it.unknown) and not seen[key] then seen[key] = true; out[#out + 1] = it end   -- live 235: one chip per topic
    end
    return (#out > 0) and out or nil
end

-- pure (live 235): the rail's "she knows" chip for one remembered fact - a short topic, as the canvas (1b) draws them
-- ("fleet: 6 ships", "convoy strike"), never the memory's first 16 characters ("I reported to.." three times over).
local FACT_TOPICS = {   -- live 238: the right-hand chip holds ~12 characters ("spoke with y...") - every topic fits it
    { "^I reported to the player", "briefed you" },   -- live 245: a report to you is not one sent up
    { "^I reported to [^:]+: SITREP", "SITREP sent" },
    { "^I reported to ", "report sent" },
    { "^%u+ [^:]- reported: SITREP", "SITREP heard" },
    { "^[^:]- reported: ", "report heard" },
    { "^I received [%w%s]-operation orders?", "new orders" },
    { "^the operation plan I was given", "the op plan" },
    { "^I completed a mission", "mission done" },   -- live 245: it read "I.."
    { "^I called the player for help", "help request" },
    { "^As governor I reported to the player", "briefed you" },
    { "^Spoke with you", "spoke to you" },
    { "^We talked", "spoke to you" },   -- MEMORY-QUALITY-1 #272: an unsummarised conversation, as MemEpisodeWords reads it
    { "^%[episode%]", "spoke to you" },
    { "^Day %d+ at [^:]+: ", "spoke to you" },   -- a conversation with you, as MemProse reads it
    { "^came under fire", "under fire" },
    { "^Orders I gave that did NOT happen", "order failed" },
    { "^Orders of mine that could not be carried out", "order failed" },   -- MemProse's words for the same record
    { "^Some of my orders could not be carried out", "order failed" },
    { "^the Commander relieved me", "stood down" },
    { "^the orders of ", "ship orders" },
    { "days? of service on record", "service days" },
    { "on operations away from home", "time away" },
    { "^%[approached%]", "an approach" },
    { "^%[Payment proposal lapsed", "offer lapsed" },   -- live 515: the chip read "[Payment.."
    { "^%[Payment proposed", "payment asked" },
    { "^%[Payment not confirmed", "not paid" },
    -- CLAUDE (Codex paused) 639 (live 2026-11-13, canvas 1b: chips read "The missio.." and "the comma.."): the memories that had no topic
    { "^The mission \"", "passed down" },                       -- a mission of hers that is with an officer under her
    { "^On day %d+ the Commander ordered", "direct order" },    -- you ordered one of her officers directly
    { "^the commander told me in confidence", "a confidence" },
    { "^the commander let me in on", "a confidence" },
    { "^the commander told me", "you told me" },
    { "^the commander wrote to me", "your letter" },
    { "^the commander sent ", "your letter" },
    { "^the commander threatened me", "your threat" },
    { "^the commander insulted me", "your insult" },
    { "^the commander has a story about", "your story" },
    -- 641 (live 640: "the comman.." - "the commander lied to me: ..."): the wrongs she holds against you (aic_temper.lua)
    { "^[Tt]he commander lied to me", "caught a lie" },
    { "^the commander THREATENED me", "your threat" },
    { "^the commander INSULTED me", "your insult" },
    { "^the commander demoted me", "demoted me" },
    -- 642 (live 641: "825-02-15.." - "[inquiry] 825-02-15: a board under Akira Jackson heard a ship lost on an officer's order")
    { "^%d+%-%d%d%-%d%d: a board under", "an inquiry" },
    -- 647 (live 643, raw646: "AAR 156:23 FROM CDRE Yannet Keppel (Aquila) / LOC: ..." read "AAR 156:23.."; a report led by its
    -- date-time group read "156:19.."): the reports she filed
    { "^AAR %d+:%d%d", "AAR filed" },
    { "^SITREP %d+:%d%d", "SITREP filed" },
    { "^%d+:%d%d FROM ", "report filed" },
    { "^%d+:%d%d ", "report filed" },
}
-- CLAUDE (Codex paused) 640 - pure (live 2026-11-13: in the expanded channel SEND and the third suggested line lay under the NPC
-- video frame): the width of the dock. It ends where the compact plate ends (1650/2560 of the screen), clear of the video, and is
-- never wider than its column; a layout this does not understand is left as it is.
A.CHAN_DOCK_R = 1650 / 2560
function A.ChanDockWidth(cx, cw, vw)
    cx, cw, vw = tonumber(cx) or 0, tonumber(cw) or 0, tonumber(vw) or 0
    local w = math.floor(vw * A.CHAN_DOCK_R) - cx
    if w < cw * 0.5 then return cw end
    return math.min(cw, w)
end
-- pure (live 235): the speaker's name in the transcript gutter - whole when it fits, else the first name; never "DANIELLE S"
function A.ChanGutterName(name)
    local n = string.upper(tostring(name or "NPC"):gsub("[^%w%s'%-]", ""))
    n = n:gsub("^%s+", ""):gsub("%s+$", "")
    if n == "" then return "NPC" end
    if #n <= 10 then return n end
    local first = n:match("^(%S+)") or n
    return first:sub(1, 10)
end
-- raw (live 321, optional): the record as stored. A corrected record ("[corrected] The 150000-credit proposal ... was not signed")
-- reads as prose without its tag, and its chip read "The 150000.." - as if she knew of a debt. A correction says so.
function A.ChanFactLabel(text, raw)
    local r = tostring(raw or "")
    if r:find("^%[corrected%]") then
        local low = r:lower()
        for _, w in ipairs({ "credit", "payment", "cash", "charge", "bill", "pay " }) do
            if low:find(w, 1, true) then return "nothing owed" end
        end
        return "set right"
    end
    if r:find("^%[aar%]") then return "AAR filed" end          -- 647: by the record's own kind, whatever its prose
    if r:find("^%[sitrep%]") then return "SITREP filed" end
    local t = tostring(text or ""):gsub("^%s+", "")
    for _, p in ipairs(FACT_TOPICS) do if t:find(p[1]) then return p[2] end end
    if #t <= 12 then return t end
    local cut = ""   -- whole words within 10 characters, then ".." - never mid-word, never wider than the chip
    for w in t:gmatch("%S+") do
        local nxt = (cut == "") and w or (cut .. " " .. w)
        if #nxt > 10 then break end
        cut = nxt
    end
    if #cut < 5 then cut = t:sub(1, 10) end   -- live 245: never a chip of one word too short to mean anything ("I..")
    return cut .. ".."
end

-- pure (live 240): text the game font can draw. The EXPAND view turned every UTF-8 byte into a space ("Wayfarer: I  ll name",
-- "Peterson   first"); curly quotes and dashes fold to ASCII first (aic_plaintext.lua), anything still outside ASCII becomes one space.
function A.ChanAscii(s)
    s = tostring(s or "")
    if A.PlainText then s = A.PlainText(s) or s end
    s = s:gsub("[\192-\255][\128-\191]*", function(ch) return (A.KeepGlyph and A.KeepGlyph(ch)) and ch or " " end)   -- 739 #139
        :gsub("[%z\1-\31\127]", " ")
    return (s:gsub("  +", " "):gsub("%s+$", ""))
end
-- pure (live 240): a report memory re-addressed its recipient and spent the line on it ("I reported to Commander Callum Peterson:
-- Commander Callum Peterson, ..."); the repeated salutation goes, the substance stays
function A.ChanMemoryLine(s)
    s = tostring(s or "")
    local to, rest = s:match("^I reported to ([^:]+): (.*)$")
    if to and rest:sub(1, #to) == to then
        rest = rest:sub(#to + 1):gsub("^[,.;:%s]+", "")
        if rest ~= "" then return "I reported to " .. to .. ": " .. rest end
    end
    return s
end

-- CLAUDE (Codex paused) 562 THE MESSAGE BOX KEEPS THE KEYBOARD. Pure: what the plate does with its box around a redraw.
-- mode = A.COMM_KEEP_TYPING (2 after a send and after a reply* / 1 after a send / 0 no, as before); when = "send" | "reply";
-- live = the words in the box right now. -> { focus = bool, text = <words to draw back into the new box> or nil }
if A.COMM_KEEP_TYPING == nil then A.COMM_KEEP_TYPING = 2 end
function A.ChanKeepTyping(mode, when, live)
    mode = tonumber(mode) or 2
    if mode == 0 or (when ~= "send" and when ~= "reply") or (when == "reply" and mode < 2) then return { focus = false } end
    local words = tostring(live or "")
    -- a line just sent leaves an empty box; a reply arriving must not eat what he typed while it was on its way
    if when == "reply" and words:gsub("%s", "") ~= "" then return { focus = true, text = words } end
    return { focus = true }
end

-- LIE-RESIDUE-1 (DEC-195, Ken 2026-11-14 approved): a statement the old reader rolled as a lie (fixed since) left "the player
-- lied to me: ..." on an officer's file - a wrong to the temper and the leverage read (aic_temper.lua FactSign), a "caught a lie"
-- chip on the rail. One correction record in place of it, the way every other correction is kept ("[corrected] ..."), applied
-- once by hand with "sim unlie" on that officer's channel. pure on the card -> how many were corrected.
function A.LieResidueCorrect(card)
    if type(card) ~= "table" or type(card.facts) ~= "table" then return 0 end
    local n = 0
    for _, f in ipairs(card.facts) do
        local t = type(f) == "table" and tostring(f.t or "") or ""
        if t:sub(1, 21) == "the player lied to me" then
            local said = t:match('^the player lied to me:%s*"(.-)"%s*$') or ""
            f.t = "[corrected] I took the commander's words" .. ((said ~= "") and (' ("' .. said .. '")') or "")
                .. " for a lie. They were not a lie: the fault that read them so has been put right."
            f.w = math.min(tonumber(f.w) or 9, 9)
            n = n + 1
        end
    end
    if n > 0 and (tonumber(card.plies) or 0) > 0 then card.plies = math.max(0, math.floor(tonumber(card.plies)) - n) end
    return n
end

if DebugError then DebugError("[AICHAT][CHAN] aic_chan.lua loaded") end
