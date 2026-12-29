-- aic_treaty_ui.lua - UI-CANVAS-18 POWER > ACCORDS (Ken approved 2026-11-12, DEC-157: "the layout ... with the answer buttons replaced
-- by HAIL (decisions spoken), placed as a POWER view"; SPEC-908 section 9.2). CLAUDE, paired with Codex's ACCORDS A1 backend
-- (aic_treaty.lua, md/aic_treaty.xml): A1 founds two-realm common-defence Accords, takes formal notice by word and lets a member leave.
-- The three columns of the drawing, as far as A1 has facts for them:
--   left    YOUR ACCORD - its seat, when it was founded, the Assembly of Ambassadors with each seat FULL or on NOTICE, HAIL a fellow
--           member's ambassador (that is where notice is given, by word). With no Accord: who could found one with you and the fact
--           that would found it, HAIL their representative to propose it (the proposal is carried to their council by word, rolled
--           and answered there - no button decides it).
--   centre  THE RECORD - your Accord's minutes (or how an Accord is made, when you have none).
--   right   THE GALAXY - every other Accord as publicly known.
-- Read only, through the agreed getters (A.TreatyAvailable / TreatyList / TreatyMine / TreatyCouldFound / TreatyMinutes): a getter
-- that answers nil + reason draws "not available" with that reason - never an empty Accord; a signing that awaits confirmation is
-- drawn as awaiting, never as an Accord. HAIL only for an ambassador or representative the backend says is a real, available person
-- (contact.kind "entity"); an abstract desk is named with no HAIL. No store, no model call. SETTINGS > POLITICAL > ACCORDS (the
-- eight A1 rows); "Accords" OFF hides the view. The CORPS method: 3 tables + the hub's 2 + the strip = 6 of the engine's 21.
-- ASCII only in every literal.

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(m) if DebugError then DebugError("[AICHAT][ACCORDS] " .. tostring(m)) end end
local function s(x) return tostring(x == nil and "" or x) end

A._accordUI = A._accordUI or { sel = nil }   -- this board's own state key (never shared with another board)
local ui = A._accordUI

-- live 678: called by the hub's update tick about once a second while POWER is open (aic_hub.lua hub.onUpdate) -> true = redraw.
-- Only while POWER > ACCORDS is the view and a read is pending; counts down so a read that never comes stops asking.
function A.AccordsBoardWatch()
    local acct = A._acct
    if type(acct) ~= "table" or acct.view ~= "ACCORDS" or not ui.waiting then return false end
    ui.waiting = ui.waiting - 1
    if ui.waiting <= 0 then ui.waiting = nil end
    return true
end

local function ago(secs)
    local h = math.max(0, (tonumber(secs) or 0) / 3600)
    local t = (A.TimeAgo and A.TimeAgo(h)) or ""
    if t ~= "" then return t end
    if h < 1 then return "less than an hour ago" end
    if h < 48 then return math.floor(h + 0.5) .. " h ago" end
    return math.floor(h / 24 + 0.5) .. " days ago"
end
local function inHours(secs)
    local h = (tonumber(secs) or 0) / 3600
    if h <= 0 then return "now" end
    if h < 1 then return "within the hour" end
    if h < 48 then return "in about " .. math.floor(h + 0.5) .. " h" end
    return "in about " .. math.floor(h / 24 + 0.5) .. " days"
end
-- who can be hailed: only a real, available person (aic_treaty.lua publicContact: kind "entity", available)
local function hailOf(fac, contact)
    if type(contact) == "table" and contact.kind == "entity" and contact.available == true and s(contact.name) ~= "" then
        return { fac = fac, name = s(contact.name) }
    end
    return nil
end
local function contactWords(contact)
    if type(contact) ~= "table" or s(contact.name) == "" then return "no ambassador known" end
    if contact.kind == "abstract" then return s(contact.name) .. " (their desk - not someone you can hail)" end
    if contact.available ~= true then return s(contact.name) .. " (out of reach)" end
    return s(contact.name)
end
-- a realm as the player reads it: the name the getter gave, else the game's name for it - never the raw id (#85)
local function realmName(name, fac)
    if A.FacDisplay then return s(A.FacDisplay(name, fac, "a realm")) end
    return (s(name) ~= "") and s(name) or "a realm"
end
-- live 679: the seat read "EYY-634, cluster_14_sector001_macro" - a sector's macro name is the engine's, never the player's.
-- Resolved to the sector's own name (GetMacroData, as aic_uix.lua resolves sectors); unresolved, it is left out, never shown raw.
local function placeName(v)
    v = s(v)
    if not v:find("_macro", 1, true) then return v end
    local ok, nm = pcall(function() return GetMacroData and GetMacroData(v, "name") end)
    if ok and type(nm) == "string" and nm ~= "" and not nm:find("_macro", 1, true) then return nm end
    return ""
end
A.AccordPlaceName = placeName
local function seatWords(seat)
    if type(seat) ~= "table" then return "no seat on record" end
    local st, sec = s(seat.station), placeName(seat.sector)
    if st ~= "" and sec ~= "" then return st .. ", " .. sec end
    if sec ~= "" then return sec end
    if st ~= "" then return st end
    return "no seat on record"
end

-- pure: the board's whole picture from the getters. inp = { on, playerParty, avail, why, list, listWhy, could, couldWhy,
-- minutes = { [id] = { { t, txt } } }, now, noticeH } -> { state = "off" | "unavailable" | "member" | "none", ... }
function A.AccordBoardFacts(inp)
    inp = type(inp) == "table" and inp or {}
    local now = tonumber(inp.now) or 0
    local out = { settings = "SETTINGS > POLITICAL > ACCORDS: Accords on or off, whether other realms found them, whether you can be"
        .. " party to one, the threat a founding needs, the notice a member must give, the wait before rejoining, the signing ceremony." }
    if inp.on == false then out.state, out.why = "off", "Accords are off." return out end
    if inp.avail ~= true then
        out.state, out.why = "unavailable", (s(inp.why) ~= "" and s(inp.why) or "The Accord record is not to hand yet") .. "."
        return out
    end
    if type(inp.list) ~= "table" then
        out.state, out.why = "unavailable", (s(inp.listWhy) ~= "" and s(inp.listWhy) or "The Accord record is not to hand yet") .. "."
        return out
    end
    local mine, others = nil, {}
    for _, c in ipairs(inp.list) do
        if type(c) == "table" then if c.mine then mine = c else others[#others + 1] = c end end
    end
    -- THE GALAXY: every other Accord as publicly known
    out.others = {}
    for _, c in ipairs(others) do
        local names = {}
        for _, m in ipairs(type(c.members) == "table" and c.members or {}) do names[#names + 1] = realmName(m.name, m.fac) end
        out.others[#out.others + 1] = { name = s(c.name), line = table.concat(names, " and ") .. " - seat " .. seatWords(c.seat)
            .. " - founded " .. ago(now - (tonumber(c.founded) or now)) }
    end
    if mine then
        out.state = "member"
        local m = { name = s(mine.name), purpose = "for common defence", seat = seatWords(mine.seat),
                    founded = "founded " .. ago(now - (tonumber(mine.founded) or now)), members = {}, minutes = {} }
        local onNotice = false
        for _, mem in ipairs(type(mine.members) == "table" and mine.members or {}) do
            if mem.fac ~= "player" then
                local seat = (s(mem.seat) == "NOTICE") and "NOTICE" or "FULL"
                local row = { fac = mem.fac, name = realmName(mem.name, mem.fac), seat = seat, amb = contactWords(mem.ambassador),
                              hail = hailOf(mem.fac, mem.ambassador) }
                if seat == "NOTICE" then
                    row.notice = "leaves " .. inHours((tonumber(mem.noticeEnds) or now) - now)
                    onNotice = true
                end
                m.members[#m.members + 1] = row
            elseif s(mem.seat) == "NOTICE" then
                m.yours = "You have given notice: you leave " .. inHours((tonumber(mem.noticeEnds) or now) - now) .. "."
                onNotice = true
            end
        end
        if not m.yours then m.yours = "Your seat is FULL." end
        local mins = type(inp.minutes) == "table" and inp.minutes[mine.id] or nil
        if type(mins) == "table" then
            for _, e in ipairs(mins) do m.minutes[#m.minutes + 1] = { when = ago(now - (tonumber(e.t) or now)), text = s(e.txt) } end
        else
            m.minutesWhy = "The minutes are not to hand yet."
        end
        m.leave = onNotice and "Notice has been given; the Accord ends when it runs out."
            or ("To leave, HAIL a fellow member's ambassador and give formal notice. Your seat then stands on NOTICE for "
                .. math.floor(tonumber(inp.noticeH) or 6) .. " h before you are out.")
        out.mine = m
        return out
    end
    out.state = "none"
    out.could = {}
    if inp.playerParty == false then
        out.couldWhy = "You cannot be party to an Accord (SETTINGS > POLITICAL > ACCORDS)."
    elseif type(inp.could) ~= "table" then
        out.couldWhy = (s(inp.couldWhy) ~= "" and s(inp.couldWhy) or "The realms' current position is not to hand yet") .. "."
    else
        for _, c in ipairs(inp.could) do
            out.could[#out.could + 1] = { fac = c.fac, name = realmName(c.name, c.fac), fact = s(c.fact), rep = contactWords(c.representative),
                                          hail = hailOf(c.fac, c.representative) }
        end
        if #out.could == 0 then out.couldWhy = "No realm shares a reason with you to found one now." end
    end
    out.how = {
        "- An Accord binds two realms to defend each other. It is founded on a fact both can see: a common enemy, an attacker of both,"
            .. " a loss to the Xenon or the Kha'ak, or a harm one suffered from a realm at war with the other.",
        "- To propose one, HAIL that realm's representative and ask them to carry your proposal to their council - for example:"
            .. " \"Please carry my proposal to your council: found a common-defence Accord with me.\"",
        "- They weigh whether to carry it; their council decides at its sitting, and you hear the answer.",
        "- A member may leave by giving formal notice; its seat stands on NOTICE until the time runs out.",
    }
    return out
end

local C = {
    amber = { r = 245, g = 165, b = 36, a = 100 }, red = { r = 226, g = 96, b = 76, a = 100 }, cyan = { r = 79, g = 195, b = 255, a = 100 },
    green = { r = 61, g = 220, b = 132, a = 100 }, grey = { r = 143, g = 182, b = 216, a = 100 }, panel = { r = 7, g = 17, b = 29, a = 100 },
    card = { r = 10, g = 26, b = 43, a = 100 }, head = { r = 13, g = 63, b = 104, a = 100 }, sel = { r = 26, g = 122, b = 194, a = 100 },
    value = { r = 226, g = 240, b = 253, a = 100 }, label = { r = 143, g = 182, b = 216, a = 100 }, soft = { r = 207, g = 230, b = 251, a = 100 },
    clear = { r = 0, g = 0, b = 0, a = 0 },
}

-- the stores, read through the getters (never waited on)
local function gather()
    local now = (GetCurTime and tonumber(GetCurTime())) or 0
    local T = A.TREATY or {}
    local inp = { on = T.on ~= false, playerParty = T.playerParty ~= false, now = now, noticeH = T.noticeH, minutes = {} }
    if not A.TreatyAvailable then inp.avail, inp.why = false, "The Accord record is not to hand yet" return inp end
    local okA, av, why = pcall(A.TreatyAvailable)
    inp.avail, inp.why = okA and av == true, okA and why or "The Accord record could not be read"
    if not inp.avail then return inp end
    local okL, list, lwhy = pcall(A.TreatyList)
    if okL then inp.list, inp.listWhy = list, lwhy end
    if type(inp.list) == "table" then
        for _, c in ipairs(inp.list) do
            if type(c) == "table" and c.mine and A.TreatyMinutes then
                local okM, mins = pcall(A.TreatyMinutes, c.id, 8)
                if okM and type(mins) == "table" then inp.minutes[c.id] = mins end
            end
        end
    end
    if A.TreatyCouldFound then
        local okC, could, cwhy = pcall(A.TreatyCouldFound)
        if okC then inp.could, inp.couldWhy = could, cwhy end
    end
    return inp
end

local function draw(frame, x, y, w, h)
    local hub = rawget(_G, "AIC_Hub_Menu")
    local K = hub and hub.kit
    local Helper = rawget(_G, "Helper")
    if not (K and Helper) then return end
    local SX = Helper.scaleX
    local asc = K.ascii or function(t) return tostring(t) end
    local function tbl(cols, props)
        props.tabOrder = K.nextTab()
        props.highlightMode = props.highlightMode or "off"
        props.backgroundID, props.backgroundColor = "solid", props.backgroundColor or C.panel
        return frame:addTable(cols, props)
    end
    local function head(t, cols, title, right)
        local r = t:addRow(true, { bgColor = C.head })
        r[1]:setColSpan(right and (cols - 1) or cols):createText("  " .. asc(title), { color = C.soft, fontsize = K.font(9) })
        if right then r[cols]:createText(asc(right), { color = C.label, fontsize = K.font(7), halign = "right" }) end
    end
    local function line(t, cols, text, col, fs)
        local r = t:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(cols):createText(asc(text), { color = col or C.label, fontsize = fs or K.font(8), wordwrap = true })
    end
    local function hailButton(cell, who)
        cell:createButton({ active = A.DossierHail ~= nil, bgColor = C.head, highlightColor = C.sel })
            :setText(asc("HAIL " .. who.name), { halign = "center", fontsize = K.font(7) })
        cell.handlers.onClick = function()
            local ok, why = false, "no channel"
            if A.DossierHail then ok, why = A.DossierHail(who.fac, who.name) end
            log("HAIL " .. tostring(who.name) .. " (" .. tostring(who.fac) .. ") from POWER > ACCORDS: " .. tostring(ok and "opening" or why))
            if not ok then ui.msg = why; hub.refresh() end
        end
    end

    local F = A.AccordBoardFacts(gather())
    -- live 678: the first open after a load read "not to hand yet" until reopened. While a read is pending the hub redraws this
    -- view once a second (A.AccordsBoardWatch, at most 15 times) and stops as soon as it is to hand.
    local pending = tostring(F.why or ""):find("not to hand", 1, true) or tostring(F.couldWhy or ""):find("not to hand", 1, true)
    if pending then ui.waiting = ui.waiting or 15 else ui.waiting = nil end
    if F.state == "off" or F.state == "unavailable" then
        local t = tbl(1, { x = x, y = y, width = math.min(w, SX(900)), maxVisibleHeight = h })
        head(t, 1, "ACCORDS")
        line(t, 1, "Not available: " .. F.why, C.amber)
        line(t, 1, F.settings, C.grey, K.font(7))
        return
    end
    local gap = SX(10)
    local lw = math.floor(w * 0.36)
    local cw = math.floor(w * 0.30)
    local rw = w - lw - cw - 2 * gap
    local cx, rx = x + lw + gap, x + lw + cw + 2 * gap

    -- ---------------------------------------------------------------- left: YOUR ACCORD, or who could found one with you
    local lt = tbl(3, { x = x, y = y, width = lw, maxVisibleHeight = h })
    lt:setColWidthPercent(3, 38)
    if F.state == "member" then
        local m = F.mine
        head(lt, 3, "YOUR ACCORD", m.purpose)
        line(lt, 3, string.upper(m.name), C.value, K.font(9))
        line(lt, 3, "Seat: " .. m.seat .. " - " .. m.founded, C.label, K.font(7))
        line(lt, 3, m.yours, C.soft, K.font(7))
        head(lt, 3, "THE ASSEMBLY OF AMBASSADORS")
        for _, r in ipairs(m.members) do
            local row = lt:addRow(true, { bgColor = C.card })
            row[1]:setColSpan(2):createText(asc("  " .. r.name), { color = C.value, fontsize = K.font(8) })
            row[3]:createText(asc(r.seat), { color = (r.seat == "NOTICE") and C.amber or C.green, fontsize = K.font(7), halign = "right" })
            line(lt, 3, "    ambassador: " .. r.amb .. (r.notice and (" - " .. r.notice) or ""), C.label, K.font(7))
            if r.hail then
                local hr = lt:addRow(true, { bgColor = C.clear })
                hr[1]:setColSpan(2):createText("", {})
                hailButton(hr[3], r.hail)
            end
        end
        line(lt, 3, m.leave, C.grey, K.font(7))
    else
        head(lt, 3, "YOU ARE IN NO ACCORD")
        head(lt, 3, "WHO COULD FOUND ONE WITH YOU", (#F.could > 0) and (#F.could .. ((#F.could == 1) and " realm" or " realms")) or nil)
        if F.couldWhy then line(lt, 3, F.couldWhy, C.label, K.font(7)) end
        for _, c in ipairs(F.could) do
            local row = lt:addRow(true, { bgColor = C.card })
            row[1]:setColSpan(3):createText(asc("  " .. c.name), { color = C.value, fontsize = K.font(8) })
            line(lt, 3, "    founded on: " .. c.fact, C.label, K.font(7))   -- live 678: "the fact:" read like a form field
            line(lt, 3, "    representative: " .. c.rep, C.label, K.font(7))
            if c.hail then
                local hr = lt:addRow(true, { bgColor = C.clear })
                hr[1]:setColSpan(2):createText("", {})
                hailButton(hr[3], c.hail)
            end
        end
    end
    if ui.msg then line(lt, 3, "Not reached: " .. s(ui.msg), C.amber, K.font(7)) end
    if hub.keepScroll then hub.keepScroll("accords_yours", lt) end

    -- ---------------------------------------------------------------- centre: THE RECORD
    local ct = tbl(2, { x = cx, y = y, width = cw, maxVisibleHeight = h })
    ct:setColWidthPercent(1, 28)
    if F.state == "member" then
        local m = F.mine
        head(ct, 2, "THE RECORD - ITS MINUTES")
        if m.minutesWhy then line(ct, 2, m.minutesWhy, C.label, K.font(7)) end
        if not m.minutesWhy and #m.minutes == 0 then line(ct, 2, "Nothing is minuted yet.", C.label, K.font(7)) end
        for _, e in ipairs(m.minutes) do
            local r = ct:addRow(true, { bgColor = C.card })
            r[1]:createText(asc("  " .. e.when), { color = C.label, fontsize = K.font(7) })
            r[2]:createText(asc(e.text), { color = C.value, fontsize = K.font(7), wordwrap = true })
        end
    else
        head(ct, 2, "HOW AN ACCORD IS MADE")
        for _, l in ipairs(F.how) do line(ct, 2, l, C.soft, K.font(7)) end
    end
    if hub.keepScroll then hub.keepScroll("accords_record", ct) end

    -- ---------------------------------------------------------------- right: THE GALAXY
    local rt = tbl(1, { x = rx, y = y, width = rw, maxVisibleHeight = h })
    head(rt, 1, "THE GALAXY - ACCORDS KNOWN")
    if #F.others == 0 then line(rt, 1, "No other Accord is known.", C.label, K.font(7)) end
    for _, c in ipairs(F.others) do
        local r = rt:addRow(true, { bgColor = C.card })
        r[1]:createText(asc("  " .. c.name), { color = C.value, fontsize = K.font(8) })
        line(rt, 1, "    " .. c.line, C.label, K.font(7))
    end
    line(rt, 1, F.settings, C.grey, K.font(7))
    if hub.keepScroll then hub.keepScroll("accords_galaxy", rt) end
end

A.AccordBoardDraw = draw
-- the POWER sub-view strip (aic_account.lua A.AcctStrip) draws registered views in its own strip; "Accords" OFF hides this one
A.ACCT_VIEWS = A.ACCT_VIEWS or {}
A.ACCT_VIEWS.ACCORDS = { label = "ACCORDS", order = 55, draw = draw,
    hidden = function() return type(A.TREATY) == "table" and A.TREATY.on == false end }
log("aic_treaty_ui.lua loaded")
