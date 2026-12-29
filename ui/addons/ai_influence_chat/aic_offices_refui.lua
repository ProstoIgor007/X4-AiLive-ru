-- aic_offices_refui.lua - OFFICES OF STATE, the reference "just like the military ranks element" (Government UI spec 5.12,
-- DEC-100 slice GB3, the Governor-only scope agreed with Codex 2026-11-09). One renderer, two doors: GOVERNMENT > OFFICES (a lens
-- of the board) and DOCTRINE > OFFICES OF STATE (a page beside RANKS). It draws only what Codex's read-only getter returns:
--   AI_Influence.OfficeWarrant(key) -> { office, title, abbr, available = { office, holders }, holders = { { token, name,
--     sectors = { { id, name } } } }, reports, responsible, filled, removed, clauses = { { id, label, text, source } }, revision }
-- An office the game has not established (available.office ~= true) is not drawn: the reference never claims a power the game
-- does not have. RANKS' labels word for word (spec P9). Reading it changes nothing.
-- SETTINGS > POLITICAL > GOVERNMENT: "Officials quote their warrant" (p_warrantQuote, Codex's binding - what the governor carries
-- into conversation) and "Show office duties" (p_officeDuties, this file: the one-line duties on an official's file on the board).
-- ASCII only in every literal.

AI_Influence = AI_Influence or {}

local function log(m) if DebugError then DebugError("[AICHAT][OFFREF] " .. tostring(m)) end end

local ui = AI_Influence._offrefUI or { open = {} }
AI_Influence._offrefUI = ui

-- the offices the reference asks about, chart order, under their portfolio headers (spec 5.12). GB3: the Governor alone has a
-- warrant; the rest stay listed here so a later slice only has to make its getter answer available.office = true.
AI_Influence.OFFICE_CHART = AI_Influence.OFFICE_CHART or {
    { head = "SECTORS", keys = { "governor" } },
}

-- the clause labels, RANKS' words first (spec 5.12: "Reports to", "Responsible for", "Decides on their own", "Must ask you first")
AI_Influence.OFFICE_LABELS = {
    own = "Decides on their own", advise = "Advises", spend = "May spend", command = "Commands", ask = "Must ask you first",
    never = "Never",
}
local LABEL_ORDER = { "own", "advise", "spend", "command", "ask", "never" }
-- the generated warrant (aic_gov_data.lua, Codex's lawgen) marks each clause with a kind letter, as THE CODE does
local KIND_LABEL = { D = "own", A = "advise", S = "spend", C = "command", R = "ask", N = "never" }
local function cap1(s) s = tostring(s or ""); return (s:gsub("^%l", string.upper)) end

local function list(t) return type(t) == "table" and t or {} end
local function str(v, d) if v == nil or v == "" then return d end return tostring(v) end
-- the generated text is also the official's briefing, where "the player" is the commander; on this page the commander reads it
local function you(s)
    s = tostring(s or "")
    s = s:gsub("The player's", "Your"):gsub("The player", "You"):gsub("the player's", "your"):gsub("the player", "you")
    return s
end

-- read one office through the getter; nil when the game has not established it (or the getter is not there)
function AI_Influence.OfficeRead(key)
    local A = AI_Influence
    if type(A.OfficeWarrant) ~= "function" then return nil end
    local ok, w = pcall(A.OfficeWarrant, key)
    if not ok or type(w) ~= "table" or type(w.available) ~= "table" or w.available.office ~= true then return nil end
    -- the short code (GOV) lives in the generated data (aic_gov_data.lua) when the getter does not carry it
    if not w.abbr and type(A.GOV) == "table" and type(A.GOV.offices) == "table" and type(A.GOV.offices[key]) == "table" then
        w.abbr = A.GOV.offices[key].abbr
    end
    return w
end

-- pure: the holders' line of an office row. holders unread -> "holders not available yet"; none -> "vacant"
function AI_Influence.OfficeHoldersText(w)
    if type(w) ~= "table" then return "" end
    if not (type(w.available) == "table" and w.available.holders == true) then return "holders not available yet" end
    local hs = list(w.holders)
    if #hs == 0 then return "vacant" end
    if #hs == 1 then
        local h, secs = hs[1], {}
        for _, s in ipairs(list(h.sectors)) do if type(s) == "table" and s.name then secs[#secs + 1] = tostring(s.name) end end
        return str(h.name, "?") .. ((#secs > 0) and (" - " .. table.concat(secs, ", ")) or "")
    end
    return #hs .. " held"
end

-- pure: one office -> its fields in RANKS' order. Each field { label, id = clause id or nil, text }. "Decides on their own" and
-- "May spend" always show (spec DOC-18); a label with no clause is otherwise left out.
function AI_Influence.OfficeFields(w)
    local A, out = AI_Influence, {}
    if type(w) ~= "table" then return out end
    if w.reports then out[#out + 1] = { label = "Reports to", text = you(w.reports) } end
    local resp = w.responsible or w.job
    if resp then out[#out + 1] = { label = "Responsible for", text = cap1(you(resp)) } end
    local by = {}
    for _, c in ipairs(list(w.clauses)) do
        local ctext = type(c) == "table" and (c.text or c.t) or nil
        if ctext then
            local k = (A.OFFICE_LABELS[tostring(c.label or "")] and tostring(c.label)) or KIND_LABEL[tostring(c.k or "")] or "own"
            by[k] = by[k] or {}
            table.insert(by[k], c)
        end
    end
    for _, k in ipairs(LABEL_ORDER) do
        local cs = by[k]
        if cs then
            for i, c in ipairs(cs) do
                out[#out + 1] = { label = (i == 1) and A.OFFICE_LABELS[k] or "", id = c.id and tostring(c.id) or nil, text = cap1(you(c.text or c.t)) }
            end
        elseif k == "own" or k == "spend" then
            out[#out + 1] = { label = A.OFFICE_LABELS[k], text = "Nothing." }
        end
    end
    if w.filled then out[#out + 1] = { label = "Filled by", text = you(w.filled) } end
    if w.removed then out[#out + 1] = { label = "Removed by", text = you(w.removed) } end
    return out
end

-- pure: the whole reference -> rows { kind = "head"|"office"|"field"|"none", ... }. offices = { [key] = warrant or nil };
-- open = { [key] = true } for the rows drawn open
function AI_Influence.OfficesRefRows(chart, offices, open)
    local A, rows, any = AI_Influence, {}, false
    for _, grp in ipairs(list(chart)) do
        local got = {}
        for _, key in ipairs(list(grp.keys)) do
            local w = offices and offices[key]
            if w then got[#got + 1] = { key = key, w = w } end
        end
        if #got > 0 then
            rows[#rows + 1] = { kind = "head", text = tostring(grp.head) }
            for _, g in ipairs(got) do
                any = true
                local isOpen = open and open[g.key] and true or false
                rows[#rows + 1] = { kind = "office", key = g.key, open = isOpen,
                                    text = string.upper(str(g.w.title, g.key)) .. (g.w.abbr and ("  (" .. tostring(g.w.abbr) .. ")") or ""),
                                    holders = A.OfficeHoldersText(g.w) }
                if isOpen then
                    for _, f in ipairs(A.OfficeFields(g.w)) do
                        rows[#rows + 1] = { kind = "field", label = f.label, id = f.id, text = f.text }
                    end
                end
            end
        end
    end
    if not any then rows[#rows + 1] = { kind = "none", text = "No office of state is established." } end
    return rows
end

-- pure: an official's duties on one line for his file on the board (p_officeDuties ON): the clause ids and their first words
function AI_Influence.OfficeDutiesLine(w, maxLen)
    if type(w) ~= "table" then return nil end
    local parts = {}
    for _, c in ipairs(list(w.clauses)) do
        if type(c) == "table" and (c.text or c.t) then
            local t = cap1(you(c.text or c.t)):gsub("%s+", " ")
            t = t:match("^(.-)[%.;:]") or t
            parts[#parts + 1] = (c.id and (tostring(c.id) .. " ") or "") .. t
        end
    end
    if #parts == 0 then return nil end
    local s = table.concat(parts, "; ")
    maxLen = tonumber(maxLen) or 200
    if #s > maxLen then s = s:sub(1, maxLen - 3):gsub("%s+%S*$", "") .. "..." end
    return s
end

-- the setting (aic_tune: GOVB.duties; ON by default)
function AI_Influence.OfficeDutiesOn()
    local G = AI_Influence.GOVB
    return not (type(G) == "table" and G.duties == false)
end

-- draw the reference into an existing table t of ncol columns (both doors). act(fn) wraps a click (the hub's redraw).
-- GB3 native step 1 (Codex review 2026-11-10): the reference names the warrant template it drew - once per office per template - so the
-- draw can be matched with the briefings' 'AIC OFFICES prompt governor path=conv|review th=...'. Only the template's hash as the getter
-- returns it (template_revision); the opaque resolved revision is not the template and is not logged as one.
local drewTh = {}
function AI_Influence.OfficesRefDrewTh() return drewTh end
function AI_Influence.OfficesRefDraw(t, ncol, K, C, asc, act)
    local A = AI_Influence
    asc = asc or function(s) return tostring(s) end
    local offices = {}
    for _, grp in ipairs(list(A.OFFICE_CHART)) do
        for _, key in ipairs(list(grp.keys)) do offices[key] = A.OfficeRead(key) end
    end
    for _, grp in ipairs(list(A.OFFICE_CHART)) do
        for _, key in ipairs(list(grp.keys)) do
            local w = offices[key]
            local th = type(w) == "table" and w.template_revision or nil
            if th ~= nil and drewTh[key] ~= tostring(th) then
                drewTh[key] = tostring(th)
                log("AIC OFFICES reference draw " .. tostring(key) .. " th=" .. tostring(th))
            end
        end
    end
    local rows = A.OfficesRefRows(A.OFFICE_CHART, offices, ui.open)
    local tr = t:addRow(true, { bgColor = C.head })
    tr[1]:setColSpan(ncol):createText("  OFFICES OF STATE", { color = C.value, fontsize = K.font(9) })
    for _, r in ipairs(rows) do
        if r.kind == "head" then
            local hr = t:addRow(true, { bgColor = C.card })
            hr[1]:setColSpan(ncol):createText(asc("  " .. r.text), { color = C.label, fontsize = K.font(7) })
        elseif r.kind == "office" then
            local orow = t:addRow(true, { bgColor = C.clear })
            orow[1]:setColSpan(math.max(1, ncol - 1)):createButton({ active = true, bgColor = r.open and C.sel or C.panel, highlightColor = C.track })
                :setText(asc((r.open and "[-] " or "[+] ") .. r.text), { halign = "left", color = C.cyan, fontsize = K.font(8) })
            orow[1].handlers.onClick = act(function() ui.open[r.key] = (not ui.open[r.key]) or nil end)
            orow[ncol]:createText(asc(r.holders), { color = (r.holders == "vacant") and C.amber or C.value, fontsize = K.font(7) })
        elseif r.kind == "field" then
            local fr = t:addRow(true, { bgColor = C.clear })
            fr[1]:createText(asc("      " .. r.label), { color = C.label, fontsize = K.font(7) })
            fr[2]:setColSpan(math.max(1, ncol - 1)):createText(asc((r.id and (r.id .. "  ") or "") .. r.text), { color = C.soft, fontsize = K.font(7), wordwrap = true })
        else
            local nr = t:addRow(true, { bgColor = C.clear })
            nr[1]:setColSpan(ncol):createText(asc("  " .. r.text), { color = C.label, fontsize = K.font(7) })
        end
    end
    return #rows
end

-- the DOCTRINE door: OFFICES OF STATE as a page beside RANKS (aic_hub dispatch), its own table and palette
local PAL = {
    head = { r = 13, g = 63, b = 104, a = 100 }, card = { r = 11, g = 26, b = 43, a = 100 }, sel = { r = 15, g = 45, b = 74, a = 100 },
    panel = { r = 7, g = 17, b = 29, a = 100 }, track = { r = 15, g = 45, b = 74, a = 100 }, cyan = { r = 79, g = 195, b = 255, a = 100 },
    value = { r = 226, g = 240, b = 253, a = 100 }, soft = { r = 207, g = 230, b = 251, a = 100 }, label = { r = 143, g = 182, b = 216, a = 100 },
    amber = { r = 245, g = 165, b = 36, a = 100 }, clear = { r = 0, g = 0, b = 0, a = 0 },
}
function AI_Influence.OfficesRefPageDraw(frame, x, y, w, h)
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local asc = K.ascii or function(t) return tostring(t) end
    local t = frame:addTable(4, { tabOrder = (K.nextTab and K.nextTab()) or 1, x = x, y = y, width = w, maxVisibleHeight = h, highlightMode = "off" })
    t:setColWidthPercent(1, 24); t:setColWidthPercent(2, 46); t:setColWidthPercent(3, 10)
    local function act(fn) return function() local ok, e = pcall(fn); if not ok then log("action failed: " .. tostring(e)) end; hub.refresh() end end
    AI_Influence.OfficesRefDraw(t, 4, K, PAL, asc, act)
    if hub.keepScroll then hub.keepScroll("doc_offices", t) end
end

log("aic_offices_refui.lua loaded")
