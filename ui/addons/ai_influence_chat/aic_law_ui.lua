-- aic_law_ui.lua - #887 THE CODE, to read: the hub's DOCTRINE > THE CODE page (aic_hub.lua calls AI_Influence.LawReaderDraw).
--
-- Ken 2026-10-27: "The player must be able to look at and read this in our UI." The page reads like the real book: the
-- contents (Parts -> Divisions -> sections) on the left, the section on the right - its number, title and full text by
-- subsection, its notes, then one line each in plain words: what must be proved, the evidence, the maximum, who tries it,
-- and the sections it refers to (click to follow). SEARCH finds a word or opens a number ("s.83", "FRO 107.02"); BACK and
-- FORWARD walk what was read; the selector shows another power's own code over the same sections, with where it differs.
-- AI_Influence.LawOpen(id, from, facid) opens the page at a section from anywhere - a citation in a letter or a chat - and
-- marks it CITED. Reading or citing a section changes nothing in the game.
--
-- HOUSE UI RULES (X4 fails silently on each): at most 13 columns a table; at most 21 tables a frame (this page draws 3, the
-- hub 3 more); 170 rows a table; a button only in a selectable row; a span never over a used cell or past the last column;
-- setColSpan before the widget, setText after it; one column of every multi-column table left without a width (#519); no
-- button icons (none are needed). Same tokens and widgets as the DOCTRINE pages (AIC_Hub_Menu.kit). ASCII only.
-- Gate: tools/lawgate_test.py draws this against the strict widget mock of corpsboarduigate.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][LAW] " .. tostring(m)) end end
local function trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end

A.LAW_UI_TABLES = 3        -- the tables this page draws (the hub's title, tab strip and page row are three more)
A.LAW_SEARCH_MAX = 30
A.LAW_PARA_MAX = 520       -- a long subsection is set as several rows, broken at a clause
A._lawUI = A._lawUI or { hist = { "" }, pos = 1 }
local U = A._lawUI
local PLACEHOLDER = "Search the Code, or a section: s.83"

-- ------------------------------------------------------------------------------------------------ pure helpers
-- the full text by subsection: "(1) ...", "(2) ..." in sequence (a mention of "(2)" inside (1) is not a new subsection);
-- a paragraph longer than `max` is broken at the last "; " or ". " before it
function A.LawParas(text, max)
    max = math.max(40, math.floor(tonumber(max) or A.LAW_PARA_MAX))
    local s = tostring(text or "")
    local starts = { 1 }
    local p1 = s:find(" (1) ", 1, true)
    if p1 then
        local pos, want = p1 + 1, 2
        while true do
            local p = s:find(" (" .. want .. ") ", pos, true)
            if not p then break end
            starts[#starts + 1] = p + 1
            pos, want = p + 1, want + 1
        end
    end
    local out = {}
    for i, a in ipairs(starts) do
        local b = (starts[i + 1] or (#s + 1)) - 1
        local para = trim(s:sub(a, b))
        while #para > max do
            local cut
            for k = max, math.floor(max * 0.5), -1 do
                local two = para:sub(k, k + 1)
                if two == "; " or two == ". " then cut = k; break end
            end
            if not cut then
                for k = max, math.floor(max * 0.5), -1 do if para:sub(k, k) == " " then cut = k; break end end
            end
            cut = cut or max
            out[#out + 1] = trim(para:sub(1, cut))
            para = trim(para:sub(cut + 1))
        end
        if para ~= "" then out[#out + 1] = para end
    end
    return out
end

local EVIDENCE_PLAIN = {
    -- live 225: the Code itself says "names the officer" / "names them" (FRO 107.02); these lines said "him"
    E0 = "Suspected - a matter under investigation; no record names the officer yet (FRO 107.02).",
    E1 = "Attributed - a record of the Fleet names them on reasonable grounds (FRO 107.02).",
    E2 = "Proven - a record of the Fleet names them, corroborated from a different source (FRO 107.02, 107.03).",
    E3 = "Aggravated - proven, with an aggravating circumstance the records show (FRO 107.07).",
}

-- pure: the court abbreviations in words
function A.LawPlainAuthority(s)
    s = tostring(s or ""):gsub("%f[%a]GCM%f[%A]", "General Court Martial"):gsub("%f[%a]SCM%f[%A]", "Standing Court Martial")
    return s
end

-- pure: the one-line plain-words rows of a section, under a code (`v`, optional: the Fleet's by default) - in that code's
-- own words and with its own maximum: { { label, text }, ... }. A code without trials names no court.
function A.LawPlainLines(id, v)
    local sec, e = A.LawSection(id)
    if not sec then return {} end
    local T = function(x) return A.LawText(x, v) end
    local offence = e.part and tostring(e.part.no) == "II"
    local out = {}
    local els = type(sec.elements) == "table" and sec.elements or {}
    if #els > 0 then
        local t = T(table.concat(els, "; "))
        out[#out + 1] = { offence and "TO PROVE" or "REQUIRES", t .. ((t:sub(-1) == ".") and "" or ".") }
    end
    if EVIDENCE_PLAIN[tostring(sec.evidence)] then out[#out + 1] = { offence and "TO CONVICT" or "EVIDENCE", T(EVIDENCE_PLAIN[tostring(sec.evidence)]) } end
    local m = A.LawMaxFor and A.LawMaxFor(id, v) or tostring(sec.max or "")
    if m ~= "" and m ~= "n/a" then out[#out + 1] = { "MAXIMUM", m .. ((m:sub(-1) == ".") and "" or ".") } end
    local au = tostring(sec.authority or "")
    local noTrial = type(v) == "table" and type(v.overlay) == "table" and v.overlay.no_trial
    if au ~= "" and au ~= "n/a" and not noTrial then out[#out + 1] = { offence and "TRIED BY" or "AUTHORITY", T(A.LawPlainAuthority(au)) .. "." } end
    return out
end

-- pure: the sections this one refers to (its text and notes), at most `max`
function A.LawRefs(id, max)
    local sec = A.LawSection(id)
    if not sec then return {} end
    local out = {}
    local ids, _, _, other = A.LawCite(tostring(sec.text or "") .. " " .. table.concat(type(sec.notes) == "table" and sec.notes or {}, " "))
    for _, rid in ipairs(ids) do
        if rid ~= trim(id) and #out < (max or 8) then out[#out + 1] = rid end
    end
    -- a section the Schedule sets out (s.142, s.157) is read in the Schedule
    for _, o in ipairs(other or {}) do
        if o.cls == "scheduled" and trim(id) ~= "Sch." and #out < (max or 8) then out[#out + 1] = "Sch."; break end
    end
    return out
end

-- ------------------------------------------------------------------------------------------------ where the reader is
-- `hist` is what was read ("" = the front page); BACK and FORWARD walk it. Opening a section cuts the forward steps.
function A.LawGo(id)
    id = trim(id)
    if id ~= "" and not A.LawSection(id) then return false end
    U.hist = (type(U.hist) == "table" and #U.hist > 0) and U.hist or { "" }
    U.pos = math.max(1, math.min(#U.hist, tonumber(U.pos) or 1))
    if U.hist[U.pos] ~= id then
        for i = #U.hist, U.pos + 1, -1 do table.remove(U.hist, i) end
        U.hist[#U.hist + 1] = id
        while #U.hist > 40 do table.remove(U.hist, 1) end
        U.pos = #U.hist
    end
    U.sel = (id ~= "") and id or nil
    if U.cited and U.cited.id ~= id then U.cited = nil end   -- CITED marks the section as it was cited, until another is opened
    return true
end
function A.LawBack()
    if (tonumber(U.pos) or 1) <= 1 then return false end
    U.pos = U.pos - 1
    local id = U.hist[U.pos]
    U.sel = (id and id ~= "") and id or nil
    return true
end
function A.LawForward()
    if (tonumber(U.pos) or 1) >= #(U.hist or {}) then return false end
    U.pos = U.pos + 1
    local id = U.hist[U.pos]
    U.sel = (id and id ~= "") and id or nil
    return true
end
-- the search box: a word searches; a section number or a citation opens it too
function A.LawSearchSet(q)
    q = trim(q)
    if q == "" or q == PLACEHOLDER then U.q = nil; return nil end
    U.q = q
    local ids, _, _, other = A.LawCite(q)
    if ids[1] then A.LawGo(ids[1]) elseif A.LawSection(q) then A.LawGo(q)
    elseif other[1] and other[1].cls == "scheduled" then A.LawGo("Sch.") end   -- "s.87": set out in the Schedule
    return U.q
end

-- open the reader at a section from anywhere (a citation in a letter, a chat, a court record): marks it CITED, with who
-- cited it (`from`, optional) and under whose code (`facid`, optional - the Fleet's by default). Opens nothing else.
function A.LawOpen(id, from, facid)
    local ids, _, _, other = A.LawCite(id)
    local sid = A.LawSection(id) and trim(id) or ids[1]
    if not sid and ((other[1] and other[1].cls == "scheduled") or A.LawScheduled(id)) then sid = "Sch." end   -- s.87 -> the Schedule
    if not sid then
        log("LawOpen: no section " .. tostring(id) .. " in the Code")
        return false
    end
    if facid ~= nil then
        local _, own = A.LawFaction(facid)
        U.fac = own and tostring(facid) or nil
    end
    U.q, U.qDraft = nil, nil
    A.LawGo(sid)
    U.cited = { id = sid, from = (from ~= nil and tostring(from) ~= "") and tostring(from) or nil }
    local hub = rawget(_G, "AIC_Hub_Menu")
    if hub then
        hub.docPage = "THE CODE"
        hub.tab = "DOCTRINE"
        if hub.active then
            if hub.refresh then hub.refresh() end
        elseif hub.open then
            pcall(hub.open, "DOCTRINE")
        end
    end
    return true, sid
end

-- ------------------------------------------------------------------------------------------------ the page
function A.LawReaderDraw(frame, x, y, w, h)
    local hub = rawget(_G, "AIC_Hub_Menu")
    local K = hub and hub.kit
    local H = rawget(_G, "Helper")
    if not (K and H and frame) then return 0 end
    local TOK, ascii, clip = K.TOK, K.ascii, K.clip
    local SX, SY = H.scaleX, H.scaleY
    local bottom = y + h
    local parts = A.LawIndex and A.LawIndex()
    if type(parts) ~= "table" or #parts == 0 then
        K.note(frame, x, y, w, "The Code of Service Discipline is not to hand - reload the interface.", TOK.bad)
        return 1
    end
    local v, own = A.LawFaction(U.fac)
    if not own then U.fac = nil end
    local code = (type(A.LAW) == "table" and A.LAW.code) or {}
    local ov = type(v.overlay) == "table" and v.overlay or {}
    local n = 0
    local function tbl(cols, props)
        n = n + 1
        props.tabOrder = K.nextTab()
        return frame:addTable(cols, props)
    end
    local function refresh() if hub.refresh then hub.refresh() end end
    local bh = tonumber(H.standardButtonHeight) or 33

    -- the bar: back, forward, contents, whose code, search
    local tb = tbl(10, { x = x, y = y, width = w, highlightMode = "off" })
    for i, p in ipairs({ 8, 9, 8, 13, 13, 12, 12, 7, 8 }) do tb:setColWidthPercent(i, p) end
    -- (column 10 left variable: reserveScrollBar needs one, #519)
    local r = tb:addRow(true, {})
    r[1]:createButton({ active = (tonumber(U.pos) or 1) > 1 }):setText("< BACK", { halign = "center" })
    r[1].handlers.onClick = function() A.LawBack(); refresh() end
    r[2]:createButton({ active = (tonumber(U.pos) or 1) < #(U.hist or {}) }):setText("FORWARD >", { halign = "center" })
    r[2].handlers.onClick = function() A.LawForward(); refresh() end
    r[3]:createButton({ active = true, bgColor = (U.sel == nil and U.q == nil) and TOK.sel or nil }):setText("CONTENTS", { halign = "center" })
    r[3].handlers.onClick = function() U.q, U.qDraft = nil, nil; A.LawGo(""); refresh() end
    local opts = {}
    for _, c in ipairs(A.LawCodes()) do opts[#opts + 1] = { id = c.id, text = ascii(clip(c.text, 58)), icon = "", displayremoveoption = false } end
    r[4]:setColSpan(2):createDropDown(opts, { height = bh, startOption = U.fac or "player" })
    r[4].handlers.onDropDownConfirmed = function(_, id) U.fac = (id and id ~= "player") and tostring(id) or nil; refresh() end
    r[6]:setColSpan(3):createEditBox({ height = bh, defaultText = (U.q and U.q ~= "") and ascii(U.q) or PLACEHOLDER,
                                       maxChars = 60, selectTextOnActivation = true })
    r[6].handlers.onTextChanged = function(_, text) if text ~= nil then U.qDraft = text end end
    r[6].handlers.onEditBoxDeactivated = function(_, text)
        if text ~= nil then U.qDraft = text end
        A.LawSearchSet(U.qDraft)
        refresh()
    end
    r[9]:createButton({ active = true }):setText("SEARCH", { halign = "center" })
    r[9].handlers.onClick = function() A.LawSearchSet(U.qDraft or U.q); refresh() end
    r[10]:createButton({ active = U.q ~= nil }):setText("CLEAR", { halign = "center" })
    r[10].handlers.onClick = function() U.q, U.qDraft = nil, nil; refresh() end
    local y1 = y + SY(38)

    local lw = math.floor(w * 0.34)
    local gap = SX(12)
    local rx, rw = x + lw + gap, w - lw - gap
    local ph = math.max(SY(80), bottom - y1 - SY(10))
    local cap = A.LawCapital(v)
    local chars = math.max(20, math.floor(lw / math.max(5, SX(8))))

    -- LEFT: the contents, or what a search found
    local lt = tbl(1, { x = x, y = y1, width = lw, maxVisibleHeight = ph, backgroundID = "solid", backgroundColor = TOK.panel })
    local function secRow(id)
        local sec = A.LawSection(id)
        local cited = U.cited and U.cited.id == id
        local mark = cited and "CITED" or (cap[id] and "CAPITAL" or "")
        local row = lt:addRow(true, {})
        local b = row[1]:createButton({ active = true, bgColor = (U.sel == id) and TOK.sel or (cited and TOK.chip) or nil })
            :setText(clip("   " .. A.LawShortNum(id, v) .. "   " .. A.LawTitle(id, v), chars - ((mark ~= "") and 9 or 0)),
                     { halign = "left", color = TOK.value })
        if mark ~= "" then b:setText2(mark, { halign = "right", color = cited and TOK.npc or TOK.bad }) end
        row[1].handlers.onClick = function() A.LawGo(id); refresh() end
    end
    if U.q then
        local res, total = A.LawSearch(U.q, A.LAW_SEARCH_MAX)
        local hr = lt:addRow(false, { bgColor = TOK.btn })
        hr[1]:createText(ascii("SEARCH  \"" .. U.q .. "\"  -  " .. ((total == 0) and "nothing found"
            or (total .. ((total == 1) and " section" or " sections")))), { color = TOK.accent })
        local _, unknown, _, other = A.LawCite(U.q)
        if #unknown > 0 then
            local ur = lt:addRow(false, {})
            ur[1]:createText(ascii("Not in the Code: " .. table.concat(unknown, ", ") .. ". A section is cited exactly as printed."),
                             { color = TOK.bad, wordwrap = true })
        end
        for _, o in ipairs(other) do
            local sc = A.LawScheduled(o.id)
            local orow = lt:addRow(false, {})
            orow[1]:createText(ascii((o.cls == "scheduled")
                and (A.LawShortNum(o.id, v) .. " " .. tostring(sc and sc.title or "") .. ": in force, set out in the Schedule (Sch.).")
                or (A.LawShortNum(o.id, v) .. ": not adopted into the Code (Sch.).")), { color = TOK.label, wordwrap = true })
        end
        for _, res1 in ipairs(res) do
            secRow(res1.id)
            if res1.snip and res1.snip ~= "" then
                local sr = lt:addRow(false, {})
                sr[1]:createText(ascii("      " .. res1.snip), { color = TOK.dim, wordwrap = true })
            end
        end
        if total > #res then
            local mr = lt:addRow(false, {})
            mr[1]:createText(ascii("...and " .. (total - #res) .. " more - add a word to narrow it."), { color = TOK.dim })
        end
    else
        for _, P in ipairs(parts) do
            local pr = lt:addRow(false, { bgColor = TOK.btn })
            pr[1]:createText(ascii("PART " .. tostring(P.no) .. "   " .. string.upper(P.title)), { color = TOK.accent })
            for _, D in ipairs(P.divs) do
                local dr = lt:addRow(false, {})
                dr[1]:createText(ascii(" Division " .. tostring(D.no) .. "  -  " .. D.title), { color = TOK.label })
                for _, id in ipairs(D.secs) do secRow(id) end
            end
        end
    end
    if hub.keepScroll then hub.keepScroll("law|contents|" .. tostring(U.fac) .. "|" .. tostring(U.q), lt) end

    -- RIGHT: the section, or the front page
    -- #887 review (ui 1) X4 SCROLLS A TABLE ONLY THROUGH ITS SELECTABLE ROWS (#508b, #597c, #687b): a long section or a
    -- power's front page is taller than the pane, and a table of unselectable rows taller than its space is not displayed at
    -- all. Every row is selectable, the highlight off, so the page scrolls inside the pane.
    local rt = tbl(2, { x = rx, y = y1, width = rw, maxVisibleHeight = ph, backgroundID = "solid", backgroundColor = TOK.panel,
                        highlightMode = "off" })
    rt:setColWidthPercent(1, 18)
    -- (column 2 left variable: reserveScrollBar needs one, #519)
    local function full(text, color, size, bg)
        local rr = rt:addRow(true, bg and { bgColor = bg } or {})
        rr[1]:setColSpan(2):createText(ascii(text), { color = color or TOK.label, wordwrap = true, fontsize = size })
    end
    local function pair(label, text, lc, tc)
        local rr = rt:addRow(true, {})
        rr[1]:createText(ascii(label), { color = lc or TOK.accent, halign = "right", wordwrap = true })
        rr[2]:createText(ascii(text), { color = tc or TOK.value, wordwrap = true })
    end
    local sec, ent
    if U.sel then sec, ent = A.LawSection(U.sel) end
    if sec then
        local id = U.sel
        full(A.LawCiteText(id, v) .. "   " .. string.upper(A.LawTitle(id, v)), TOK.heading, K.font(12))
        full("Part " .. tostring(ent.part.no) .. ", " .. ent.part.title .. "   /   Division " .. tostring(ent.div.no) .. ", " .. ent.div.title
             .. (own and ("   /   " .. tostring(v.code_name)) or ""), TOK.dim)
        if U.cited and U.cited.id == id then
            full("CITED" .. (U.cited.from and ("  -  " .. U.cited.from) or ""), TOK.npc, nil, TOK.chip)
        end
        for _, note in ipairs(A.LawVariantNotes(id, v)) do full(note, TOK.npc) end
        for _, para in ipairs(A.LawParas(A.LawText(sec.text, v))) do full(para, TOK.value) end
        local notes = type(sec.notes) == "table" and sec.notes or {}
        if #notes > 0 then
            full("NOTES", TOK.accent)
            for _, note in ipairs(notes) do full(A.LawText(note, v), TOK.label) end
        end
        for _, pl in ipairs(A.LawPlainLines(id, v)) do pair(pl[1], pl[2]) end
        local refs = A.LawRefs(id, 8)
        if #refs > 0 then
            full("SEE ALSO", TOK.accent)
            for _, rid in ipairs(refs) do
                local rr = rt:addRow(true, {})
                rr[1]:createButton({ active = true }):setText(ascii(A.LawShortNum(rid, v)), { halign = "center" })
                rr[1].handlers.onClick = function() A.LawGo(rid); refresh() end
                local rs = A.LawSection(rid)
                rr[2]:createText(ascii(rs and A.LawTitle(rid, v) or ""), { color = TOK.label })
            end
        end
    else
        full(string.upper(own and tostring(v.code_name) or tostring(code.title or "Code of Service Discipline")), TOK.heading, K.font(12))
        if own then
            local fn = (A.FactionName and A.FactionName(v.id)) or tostring(v.id)
            full(((fn ~= "" and fn ~= v.id) and ("The law of the " .. fn .. ". ") or "") .. tostring(v.differences or ""), TOK.value)
            local capo = type(v.capital_offences) == "table" and v.capital_offences or {}
            pair("CAPITAL", (#capo > 0) and (table.concat(capo, "; ") .. ".") or "No sentence of death.")
            if type(ov.mandatory) == "table" and #ov.mandatory > 0 then
                local m = {}
                for _, id in ipairs(ov.mandatory) do m[#m + 1] = A.LawShortNum(id, v) end
                pair("DEATH IS MANDATORY", table.concat(m, ", ") .. ".")
            end
            if ov.death_needs then pair("DEATH NEEDS", tostring(ov.death_needs) .. ".") end
            if ov.no_trial then pair("TRIALS", "None: " .. tostring(v.code_name) .. " is enforced without a court.") end
            if v.authority then pair("TRIED BY", tostring(v.authority) .. ".") end
            if ov.evidence_floor then pair("EVIDENCE", "Convicts on attribution: a record naming the officer is enough.") end
            if ov.mitigation then pair("MITIGATES", tostring(ov.mitigation) .. ".") end
            if ov.aggravation then pair("AGGRAVATES", tostring(ov.aggravation) .. ".") end
            if ov.public_interest_defence then pair("DEFENCE", "An officer who disclosed a crime by their own service may plead the public interest.") end
            if ov.erratic then pair("SENTENCES", "Erratic: death one day, nothing the next.") end
            if ov.sovereign then pair("SOVEREIGN", tostring(ov.sovereign) .. ".") end
            local rl = {}
            for _, r in ipairs(A.LawRulings(v)) do rl[#rl + 1] = (r:gsub("^%l", string.upper)) end
            if #rl > 0 then pair("A FOREIGN AGENT TAKEN", table.concat(rl, ".  ") .. ".") end
            if v.treason_of_allies then pair("SPIES AND ALLIES", tostring(v.treason_of_allies)) end
            if type(v.administrative) == "table" and #v.administrative > 0 then pair("ALSO FOLLOWS", table.concat(v.administrative, "; ") .. ".") end
            pair("CITED AS", tostring(v.cite_as or ""))
            full("Its sections are numbered as the Fleet's Code; where it differs, the section says so.", TOK.dim)
        else
            full(tostring(code.preamble or ""), TOK.value)
        end
        full("SCALE OF PUNISHMENTS   (" .. A.LawCiteText("139", v) .. ")", TOK.accent, nil, TOK.btn)
        for _, sc in ipairs(type(code.scale) == "table" and code.scale or {}) do
            local barred = false
            for _, f in ipairs(type(ov.forbid) == "table" and ov.forbid or {}) do if f == sc.id then barred = true end end
            local p = A.LawText(tostring(sc.punishment or ""), v)
            p = string.upper(p:sub(1, 1)) .. p:sub(2)
            -- what a punishment means in game is the Fleet's (its vessels, its conduct sheets): a power's own code shows the
            -- punishment, and whether it allows it (#887 review, lore 4)
            pair(tostring(sc.rank) .. ".", p .. (own and "" or ("  -  " .. tostring(sc["meaning in game"] or "")))
                 .. (barred and ("  (Not under " .. tostring(v.code_name) .. ".)") or ""), TOK.accent, barred and TOK.dim or TOK.value)
        end
        full("HOW TO READ IT", TOK.accent)
        full("Open a section from the contents, or search for a word or a number. A section is cited exactly as printed: s.78 is"
             .. " not s.78.1, and an inserted section carries a decimal. Your officers and the councils of other powers cite these"
             .. " sections in their own words; a citation alone charges no one.", TOK.label)
    end
    if hub.keepScroll then hub.keepScroll("law|read|" .. tostring(U.sel) .. "|" .. tostring(U.fac), rt) end
    return n
end

log("aic_law_ui.lua loaded: DOCTRINE > THE CODE")
