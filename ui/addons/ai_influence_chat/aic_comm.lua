-- ============================================================================================
-- AI INFLUENCE - COMM CHANNEL  (design 1c: 1c-commlink-full-menu.png)
--
-- The FULL-SCREEN conversation surface. 1b is the subtitle plate that floats over the cockpit
-- during a normal talk; this is the same conversation opened out into a room you can read:
-- correspondent and what she remembers on the left, the transcript and your input down the
-- middle, and what you can actually cite at her on the right.
--
-- IT IS A VIEW, NOT A SECOND CONVERSATION. Every value is read from the SAME live state 1b
-- renders - X4_Terminal_Menu.currentContext / .history / .currentChoices() / .lastCheck - and
-- every send routes back through X4_Terminal_Menu.onInput. There is deliberately no second
-- history, no second choice list and no second send path, because two sources of truth for one
-- conversation is how the wheel ended up permanently one turn behind in #228.
--
-- HARD-WON RENDER CONSTRAINTS (all proven in game, all cheap to violate):
--   * addTable(N) with N above ~12 makes the engine REFUSE THE WHOLE FRAME - no Lua error, the
--     UI silently reloads itself. Nothing here exceeds 12. See the methods-library note
--     "addtable-column-count-can-make-the-engine-refuse-the-whole-frame".
--   * Column widths are IMMUTABLE after the first addRow(). Set every setColWidthPercent first.
--   * A table narrower than the border padding (~2px) also kills the frame.
--   * fontsize takes FONT units (~8-13) via Helper.scaleFont - NOT Helper.scaleY pixels.
--   * ASCII only in rendered literals; Zekton draws a box glyph for anything else (#422).
-- ============================================================================================

local Helper = rawget(_G, "Helper")
local function refreshHelper() if not Helper then Helper = rawget(_G, "Helper") end return Helper end

AIC_Comm_Menu = {
    name   = "AIC_Comm",
    layer  = 4,
    active = false,
    cite   = nil,        -- the leverage line the player clicked, pending in the message box
}
local comm = AIC_Comm_Menu

local function log(m) if DebugError then DebugError("[AICHAT][COMM] " .. tostring(m)) end end

-- Same token values as aic_menu.lua / aic_hub.lua so the three surfaces cannot drift.
local TOK = {
    panel   = { r =   3, g =  10, b =  18, a = 90 },
    plate   = { r =   8, g =  10, b =  14, a = 72 },
    header  = { r =  15, g =  82, b = 136, a = 60 },
    track   = { r =  23, g =  69, b = 109, a = 70 },
    btn     = { r =  15, g =  82, b = 136, a = 100 },
    label   = { r = 143, g = 182, b = 216, a = 100 },
    value   = { r = 226, g = 240, b = 253, a = 100 },
    heading = { r = 207, g = 230, b = 251, a = 100 },
    accent  = { r = 124, g = 200, b = 255, a = 100 },
    good    = { r =  70, g = 217, b =  92, a = 100 },
    npc     = { r = 255, g = 176, b =  84, a = 100 },
    you     = { r = 120, g = 222, b = 140, a = 100 },
    bad     = { r = 226, g =  96, b =  76, a = 100 },
    dim     = { r = 120, g = 140, b = 160, a = 100 },
}

local function ascii(s)
    -- live 240: curly punctuation drew as blanks here ("I  ll") - fold it first (aic_chan.lua ChanAscii)
    if AI_Influence and AI_Influence.ChanAscii then return AI_Influence.ChanAscii(s) end
    s = tostring(s or "")
    local out = {}
    for i = 1, #s do
        local b = s:byte(i)
        out[#out + 1] = (b >= 32 and b <= 126) and string.char(b) or " "
    end
    return (table.concat(out):gsub("%s+$", ""))
end

local function clip(s, n)
    s = ascii(s)
    local A = rawget(_G, "AI_Influence")
    if A and A.UClip then return A.UClip(s, n) end   -- 739: count letters, never cut one in half
    if #s > n then return s:sub(1, n - 3) .. "..." end
    return s
end

-- Helper.scaleFont takes a FONT size, not a pixel height. Passing Helper.scaleY(18) here renders
-- roughly double and overflows every header bar - that cost a whole build once already.
local function font(size)
    local ok, v = pcall(function() return Helper.scaleFont("Zekton", size) end)
    if ok and type(v) == "number" and v > 0 then return v end
    return size
end

local function term() return rawget(_G, "X4_Terminal_Menu") end
local function bridge() return rawget(_G, "AI_Influence") end

local function call(fn, ...)
    local b = bridge()
    if type(b) ~= "table" or type(b[fn]) ~= "function" then return nil end
    local ok, v = pcall(b[fn], ...)
    if ok then return v end
    return nil
end

-- "2 h ago" / "1 d ago" from a stored game DAY, matching the design's memory gutter.
local function ago(day)
    local now = 0
    pcall(function() now = AI_Influence.GameDay() end)   -- #762 the one game clock
    local d = math.max(0, (tonumber(now) or 0) - (tonumber(day) or 0))
    if d <= 0 then return "now" end
    if d < 24 then return tostring(d) .. " h ago" end
    return tostring(math.floor(d / 24)) .. " d ago"
end

-- ---- small drawing primitives ---------------------------------------------------------------

local function note(frame, x, y, w, text, color)
    comm._tab = comm._tab + 1
    local t = frame:addTable(1, { tabOrder = comm._tab, x = x, y = y, width = w,
                                  backgroundID = "solid", backgroundColor = TOK.panel,
                                  highlightMode = "off" })
    t:addRow(false, {})[1]:createText(ascii(text), { color = color or TOK.dim, wordwrap = true,
                                                     fontsize = font(9) })
    return y + Helper.scaleY(22)
end

-- ---- one table per column ------------------------------------------------------------------
-- X4 DISPLAYS AT MOST 21 TABLES AT ONCE. Past that it logs "Widget system error. Already displaying
-- 21 tables. Cannot display more. Table in frame N will be skipped." and silently drops the rest:
-- no Lua error, the frame still shows, whole columns are simply missing. Proven in game 2026-10-22
-- with seeded data - this screen built 43 tables, and the transcript and the entire LEVERAGE column
-- vanished. So each column is ONE table and every line in it is a ROW. commfullgate fails above 21.

-- A full-width row in a table of `span` columns. Returns the row and its first (spanning) cell.
local function wideRow(t, span)
    local r = t:addRow(false, {})
    return r, r[1]:setColSpan(span)
end

local function barRow(t, span, text)
    local _, c = wideRow(t, span)
    c:createText(ascii(text), { halign = "center", color = TOK.heading, fontsize = font(10),
                                cellBGColor = TOK.header })
end

local function noteRow(t, span, text, color)
    local _, c = wideRow(t, span)
    c:createText(ascii(text), { color = color or TOK.dim, wordwrap = true, fontsize = font(9) })
end

-- A meter as a vanilla status bar INSIDE a row (menu_map.lua:31054 uses exactly this), instead of
-- the old track-plus-fill pair of stacked tables, which cost two tables per meter.
-- WIDTH IS REQUIRED. Without an explicit pixel width the bar draws zero wide: proven in game
-- 2026-10-22, every meter on this screen vanished. Vanilla always passes width with scaling=false.
local function meterRow(t, span, frac, color, w)
    frac = math.max(0, math.min(1, tonumber(frac) or 0))
    local _, c = wideRow(t, span)
    c:createStatusBar({ current = frac * 100, start = frac * 100, max = 100,
                        valueColor = color, markerColor = Color["statusbar_marker_hidden"],
                        cellBGColor = TOK.track, width = math.max(1, w - Helper.scaleX(4)),
                        height = Helper.scaleY(8),
                        scaling = false })
end

local function columnTable(frame, cols, x, y, w, maxH)
    comm._tab = comm._tab + 1
    return frame:addTable(cols, { tabOrder = comm._tab, x = x, y = y, width = w,
                                  backgroundID = "solid", backgroundColor = TOK.panel,
                                  highlightMode = "off", reserveScrollBar = false,
                                  maxVisibleHeight = maxH or 0 })
end

-- ---- the three columns ------------------------------------------------------------------------

local function drawCorrespondent(frame, x, y, w, bottom)
    local m = term()
    local ctx = (m and m.currentContext) or {}
    -- The correspondent is any NPC in the galaxy. MD sends the engine's own isfemale; nothing
    -- rendered below may assume which one it is.
    local PR = call("Pronouns") or { subj = "he", obj = "him", poss = "his", SUBJ = "HE", is = "is" }

    -- 3 columns on the memory gutter's proportions; every other row spans them.
    local t = columnTable(frame, 3, x, y, w, math.max(Helper.scaleY(200), bottom - y))
    t:setColWidthPercent(1, 22)
    t:setColWidthPercent(2, 62)
    t:setColWidthPercent(3, 16)

    barRow(t, 3, "CORRESPONDENT")
    local _, nc = wideRow(t, 3)
    nc:createText(clip(ctx.target or "Unknown", 30), { color = TOK.npc, fontsize = font(13),
                                                       cellBGColor = TOK.plate })
    -- 2026-10-29 your own captain's FLEET rank first, then his job (aic_rank.lua RankRailLines); anyone else as before
    local _b = bridge()
    local _okR, _fr, _job = false, nil, nil
    if _b and _b.RankRailLines then _okR, _fr, _job = pcall(_b.RankRailLines, _b._lastCard, (_b.RankRailCtx and _b.RankRailCtx(ctx, _b._lastCtx)) or ctx) end   -- live 241: the ship name, as the plate (GH #128)
    if _okR and _fr then
        noteRow(t, 3, ascii(_fr), TOK.value)
        noteRow(t, 3, ascii(_job or ctx.npc_role or "crew"), TOK.label)
    else
        noteRow(t, 3, ascii(ctx.npc_role or "crew"), TOK.label)
        -- #462 the rank the player granted (aic_rank.lua); absent until they promote someone.
        do
            local b = bridge()
            local rt = b and b.RankTitle and b.RankTitle(b._lastCard)
            if rt then noteRow(t, 3, rt, TOK.value) end
        end
    end

    -- Authority is REAL: RoleAuthority is what gates which orders this NPC can accept, so the
    -- line the player reads here is the same rule the engine enforces, not a flavour string.
    local auth = call("RoleAuthority", ctx.npc_role)
    if type(auth) == "table" then
        local tier = tonumber(auth.tier) or tonumber(auth.level)
        local can  = auth.can or auth.scope or auth.summary
        if tier or can then
            noteRow(t, 3, (tier and ("Authority Tier " .. tostring(tier)) or "Authority")
                    .. (can and (" - " .. clip(tostring(can), 40)) or ""), TOK.label)
        end
    elseif type(auth) == "number" then
        noteRow(t, 3, "Authority Tier " .. tostring(auth), TOK.label)
    end

    local function kvRow(label, value, color)
        local r = t:addRow(false, {})
        r[1]:createText(ascii(label), { color = TOK.label, fontsize = font(9) })
        r[2]:setColSpan(2):createText(ascii(value), { color = color or TOK.value, halign = "right",
                                                      fontsize = font(9) })
    end

    local st = call("RailStanding", ctx)
    if type(st) == "table" then
        -- #683 own crew: loyalty, coloured by its band (it was always a full green bar)
        local stc = (st.tone == "bad") and TOK.bad or ((st.tone == "warn") and TOK.npc or TOK.good)
        kvRow("Standing", ascii(tostring(st.word or ""))
              .. (st.value and ("  " .. tostring(st.value)) or ""), stc)
        meterRow(t, 3, st.frac, stc, w)
    end

    local tr = call("RailTrust", ctx)
    if type(tr) == "table" then
        local lies = tonumber(tr.lies) or 0
        kvRow("Trust", ascii(tostring(tr.word or ""))
              .. ((lies > 0) and (" - " .. tostring(lies) .. " detected lie"
                                  .. ((lies > 1) and "s" or "")) or ""),
              (lies > 0) and TOK.npc or TOK.value)
        meterRow(t, 3, tr.frac, (lies > 0) and TOK.npc or TOK.accent, w)
    end

    -- SHE REMEMBERS reads HubMemories - the same accessor the Dossier tab uses. One memory
    -- store, two presentations.
    barRow(t, 3, PR.SUBJ .. " REMEMBERS")
    local mem = call("HubMemories", 6)
    if type(mem) ~= "table" or #mem == 0 then
        noteRow(t, 3, PR.SUBJ:sub(1, 1) .. PR.subj:sub(2)
                .. " has not recorded anything about you yet.", TOK.dim)
        return
    end
    for i = 1, math.min(6, #mem) do
        local e = mem[i]
        local neg = (tonumber(e.sign) or 1) < 0
        local r = t:addRow(false, {})
        r[1]:createText(ago(e.day), { color = TOK.dim, fontsize = font(8) })
        r[2]:createText(clip((AI_Influence and AI_Influence.ChanMemoryLine) and AI_Influence.ChanMemoryLine(e.event) or e.event, 64),
            { color = TOK.value, wordwrap = true, fontsize = font(9) })   -- live 240: no repeated salutation
        -- WEIGHT, not a standing delta. The engine stores how much a memory matters; it does not
        -- store "this cost you 14 standing", so this column does not claim that it does.
        r[3]:createText((neg and "-" or "+") .. tostring(e.weight),
                        { color = neg and TOK.bad or TOK.good, halign = "right", fontsize = font(9) })
    end
end

local function drawLeverage(frame, x, y, w, bottom)
    local PR = call("Pronouns") or { subj = "he", poss = "his", has = "has" }
    local m = term()
    local ck = m and m.lastCheck
    -- LAST CHECK sits at the bottom of the column in the design; leave it room.
    local by = math.floor((Helper.viewHeight or 1080) * 0.86)
    local limit = (type(ck) == "table") and (by - Helper.scaleY(40)) or bottom
    local t = columnTable(frame, 2, x, y, w, math.max(Helper.scaleY(160), limit - y))
    t:setColWidthPercent(1, 76)
    t:setColWidthPercent(2, 24)
    barRow(t, 2, "LEVERAGE - CLICK TO CITE")

    local lev = call("CommLeverage", 5)
    if type(lev) ~= "table" or #lev == 0 then
        noteRow(t, 2, "Nothing on record to cite yet. Leverage is built from what " .. PR.subj
                .. " " .. PR.has .. " actually seen you do.", TOK.dim)
    else
        local seenLev = {}   -- live 240: the same fact cited twice ("the Commander relieved me of my mission" x2) is one button
        for i = 1, #lev do
            local it = lev[i]
            local key = clip(it.title, 44)   -- live 241: what the button shows - two facts that read the same are one
            if seenLev[key] then goto nextLev end
            seenLev[key] = true
            local neg = (tonumber(it.sign) or 1) < 0
            local r = t:addRow(true, {})
            r[1]:createButton({ active = true }):setText(clip(it.title, 44), { halign = "left" })
            r[1].handlers.onClick = function()
                comm.cite = ascii(it.title)
                comm.citePct = tonumber(it.pct_derived) or 0   -- #683 the number on the button is what the dice get
                comm.refresh()
            end
            r[2]:createText((neg and "" or "+") .. tostring(it.pct_derived) .. "%",
                            { color = neg and TOK.bad or TOK.good, halign = "right", fontsize = font(10) })
            noteRow(t, 2, clip(it.why, 46), TOK.dim)
            meterRow(t, 2, it.frac, neg and TOK.bad or TOK.accent, w)
            ::nextLev::
        end
    end

    -- The last dice result the conversation actually rolled; absent until one has been rolled.
    if type(ck) == "table" then
        local ct = columnTable(frame, 1, x, by - Helper.scaleY(30), w)
        barRow(ct, 1, "LAST CHECK")
        local tier = ascii(tostring(ck.tier or ""))
        local good = (tier:upper():find("SUCCESS") ~= nil)
        local _, c = wideRow(ct, 1)
        c:createText((AI_Influence and AI_Influence.DndRefusalLabel and AI_Influence.DndRefusalLabel(ck)) or (string.upper(ascii(tostring(ck.intent or "check"))) .. "  "
                     .. tostring(ck.chance) .. "% vs roll " .. tostring(ck.roll) .. " = " .. tier), -- CODEX DEC105 factual label only
                     { color = good and TOK.good or TOK.bad, fontsize = font(10) })
    end
end

local function drawTranscript(frame, x, y, w, bottom)
    local m = term()
    local hist = (m and m.history) or {}

    -- The design hangs the transcript off the BOTTOM of the centre column - new lines push the
    -- older ones up, the way a terminal does, rather than growing downward into the input.
    local rows = {}
    for i = math.max(1, #hist - 5), #hist do
        local h = hist[i]
        if h and tostring(h.text or "") ~= "" then rows[#rows + 1] = h end
    end
    if #rows == 0 then
        note(frame, x, bottom - Helper.scaleY(40), w,
             "Channel open. Say something, Commander - or pick a line below.", TOK.npc)
        return
    end

    -- The table gets the WHOLE column height. It used to start one guessed line-height per message
    -- above the bottom, and X4 refuses a table outright when its content needs more height than it
    -- is allowed ("Vertical space left (75) doesn't suffice ... Table will not be displayed"). One
    -- wrapped message was enough to make the entire transcript disappear (in game, 2026-10-22).
    comm._tab = comm._tab + 1
    local t = frame:addTable(2, { tabOrder = comm._tab, x = x, y = y, width = w,
                                  highlightMode = "off", reserveScrollBar = false,
                                  maxVisibleHeight = math.max(Helper.scaleY(60), bottom - y) })
    -- The speaker gutter: a narrow label column so the eye can find who said what without the
    -- names interrupting the prose. Same 14/86 split as the 1b plate.
    t:setColWidthPercent(1, 14)
    t:setColWidthPercent(2, 86)

    local npcName = string.upper(clip((m and m.currentContext and m.currentContext.target) or "NPC", 10))
    -- UI-15 (GH #107) THE NEW CHANNEL, same rows as the plate (aic_chan.lua) and every record whole: what the game wrote is its
    -- own marked line, never the correspondent's speech. SETTINGS "Comm channel look" CLASSIC keeps the rows below.
    local A = rawget(_G, "AI_Influence")
    if A and A.ChanDraw and type(A.CHAN) == "table" and A.CHAN.look ~= 2 then
        local okr, rv = pcall(A.ChanRows, hist, { from = math.max(1, #hist - 5), brief = false, check = m and m.lastCheck })
        if okr and type(rv) == "table" and #rv > 0 then
            local okd, ed = pcall(A.ChanDraw, t, rv, { name = npcName, font = "Zekton Italic", gfs = font(8), fs = font(10), clean = ascii,
                rowBg = TOK.plate,   -- RU: a dark plate behind every message of the expanded channel
                col = { you = TOK.you, them = TOK.npc, dir = { r = 175, g = 175, b = 215, a = 100 }, muted = TOK.label,
                        recText = { r = 190, g = 206, b = 222, a = 100 }, rec = A.CHAN_COL } })
            if not okd then DebugError("[AICHAT][CHAN] expanded draw failed: " .. tostring(ed)) end
            return
        end
    end
    for i = 1, #rows do
        local h = rows[i]
        local you = (h.role == "user")
        local r = t:addRow(false, { bgColor = TOK.plate })   -- RU: the same dark plate as the ChanDraw rows
        r[1]:createText(you and "YOU" or npcName,
                        { color = you and TOK.you or TOK.npc, fontsize = font(8) })
        r[2]:createText(ascii(h.text), { color = you and TOK.you or TOK.npc,
                                         wordwrap = true, fontsize = font(10) })
    end
end

-- The terms on the table, drawn in the centre column above the choices. Same source as the
-- compact plate - HubPending over menu._pendingAction - so the two surfaces cannot disagree
-- about what is being agreed to.
local function drawTerms(frame, x, y, w)
    local m = term()
    local pend = m and m._pendingAction
    if not pend then return y end
    local data = call("HubPending", pend)
    if type(data) ~= "table" then return y end

    -- One table: header, the term rows, the footer. See the 21-table note above.
    -- REVIEW opens design 1e, the agreement sheet. It has to live HERE: every proposal promotes
    -- itself to this screen (#445), so the REVIEW on the compact plate is never on screen while a
    -- proposal is - without this button the 1e sheet was unreachable in play (found 2026-10-22).
    local t = columnTable(frame, 3, x, y, w)
    t:setColWidthPercent(1, 40)
    t:setColWidthPercent(2, 44)
    t:setColWidthPercent(3, 16)
    local hr = t:addRow(true, {})
    hr[1]:createText("ON THE TABLE - " .. ascii(tostring(data.kind)),
                     { color = TOK.value, fontsize = font(11), cellBGColor = TOK.header })
    hr[2]:createText(data.tx and ("ref " .. string.upper(ascii(data.tx))) or "",
                     { color = TOK.label, halign = "right", fontsize = font(9), cellBGColor = TOK.header })
    hr[3]:createButton({ active = true }):setText("REVIEW", { halign = "center" })
    hr[3].handlers.onClick = function() comm._openSheet = true end
    y = y + Helper.scaleY(26)

    for _, r in ipairs(data.rows or {}) do
        local tone = tostring(r.tone or "")
        local vc = TOK.value
        if tone == "ok" then vc = TOK.good
        elseif tone == "gated" then vc = TOK.bad
        elseif tone == "cost" then vc = TOK.npc end
        local rr = t:addRow(false, {})
        rr[1]:createText(ascii(tostring(r.label)), { color = TOK.label, fontsize = font(10) })
        rr[2]:setColSpan(2):createText(ascii(tostring(r.value)), { color = vc, halign = "right", fontsize = font(10) })
        y = y + Helper.scaleY(22)
    end

    noteRow(t, 3, "Nothing moves until you say so. Turn them down to their face and they will"
                  .. " remember that you did.", TOK.label)
    return y + Helper.scaleY(30)
end

local function drawInput(frame, x, y, w)
    local m = term()

    -- Choices: three equal thirds, exactly as 1b. Twelve columns divides cleanly and stays well
    -- under the count that makes the engine refuse the frame.
    local choices = {}
    if m and type(m.currentChoices) == "function" then
        local ok, cs = pcall(m.currentChoices)
        if ok and type(cs) == "table" then
            for _, c in ipairs(cs) do
                if c and c.line and c.line ~= "" and #choices < 3 then choices[#choices + 1] = c end
            end
        end
    end

    comm._tab = comm._tab + 1
    local ct = frame:addTable(12, { tabOrder = comm._tab, x = x, y = y, width = w,
                                    backgroundID = "solid", backgroundColor = TOK.panel,
                                    highlightMode = "off" })
    if #choices > 0 then
        local r = ct:addRow(true, {})
        for slot = 1, 3 do
            local c = choices[slot]
            local cell = r[(slot - 1) * 4 + 1]
            cell:setColSpan(4)
            if c then
                cell:createButton({ active = true })
                    :setText(tostring(slot) .. ".  " .. clip(c.label, 34), { halign = "left" })
                cell.handlers.onClick = function()
                    -- UI-15 "Suggested lines" FILL THE BOX: the line goes in the box to edit and send (aic_chan.lua)
                    local A = rawget(_G, "AI_Influence")
                    if A and A.ChanSuggestAct and A.ChanSuggestAct(c.line, m and m._pendingAction) == "fill" then
                        -- focus AFTER the redraw (batch 158): focusing the old box and then rebuilding sent the line live
                        comm.editboxText, comm._fillActive, comm._focusAfterDraw = c.line, true, true
                        -- the click takes focus off the box and X4 reports that as "confirmed" in the same input frame (live,
                        -- batch 158: the filled line was sent at once) - this click is not Enter
                        comm._justFilled = true
                        log("suggested line put in the box (expanded): " .. tostring(c.line):sub(1, 60))
                    elseif m and m.onInput then
                        m.onInput(c.line)
                    end
                    comm.refresh()
                end
            else
                cell:createText("", {})
            end
        end
    end

    local r2 = ct:addRow(true, {})
    -- #461 Keep the widget so onUpdate can focus it (vanilla: menu_map.lua:26994 ActivateEditBox).
    -- In this full-screen frame a click first SELECTS the row and only a second click activates
    -- the box (in game, 2026-10-22). Focusing it on open and after each message removes the click.
    comm._editbox = r2[1]
    -- UI-15 a suggested line put in the box is drawn in it, with the caret (not select-all, which the first key would wipe)
    local eb = r2[1]:setColSpan(10):createEditBox({ height = Helper.standardButtonHeight,
                                         defaultText = comm.cite
                                             and ("You cited: " .. clip(comm.cite, 44))
                                             or "Type your message...",
                                         maxChars = 2000, selectTextOnActivation = not comm._fillActive })
    if comm._fillActive then eb:setText(ascii(comm.editboxText or ""), {}) end
    r2[1].handlers.onTextChanged = function(_, text, tc)
        if text ~= nil then comm.editboxText = text end   -- 898: X4 passes no third argument, so a tc gate never stored the words
        if text ~= nil and text ~= "" then comm._typedKeep = text end   -- INTENT-1 live 344: X4 passes no third argument here
    end
    r2[1].handlers.onEditBoxDeactivated = function(_, text, tc, confirmed)
        if tc and text ~= nil then comm.editboxText = text end
        if confirmed and not comm._rebuilding and not comm._justFilled then comm.send() end   -- batch 158/159: not a rebuild, not a suggestion click
    end
    r2[11]:setColSpan(2):createButton({ active = true }):setText("SEND", { halign = "center" })
    r2[11].handlers.onClick = function() comm.send() end
    -- INTENT-1: the attempt buttons under the input, as on the plate (aic_intent.lua AttemptButtonsRow)
    local _ia = rawget(_G, "AI_Influence")
    local _m = term()
    if _ia and _ia.AttemptButtonsRow and _m then
        pcall(_ia.AttemptButtonsRow, ct, _m.currentContext, function()
            comm._justFilled = true
            if tostring(comm.editboxText or "") == "" then comm.editboxText = comm._typedKeep or "" end   -- live 343: keep his words
            comm._fillActive = true
            comm._wantFocus = true
            if comm.display then pcall(comm.display) end
        end, font(9))
    end
end

-- ---- lifecycle --------------------------------------------------------------------------------

function comm.send()
    comm._typedKeep = nil   -- INTENT-1: a sent line is no longer kept for an attempt-button refill
    comm._wantFocus = true   -- keep typing: the box comes back focused after the redraw
    local m = term()
    local text = ascii(comm.editboxText or "")
    -- #685 A CITED LEVER IS ATTACHED, NOT PASTED (Ken 2026-10-24: "all it does, you click it and then it sends that same
    -- message ... it doesn't really remind her"). It used to be prepended, in the NPC's own first-person voice, so the
    -- player "said" "the player THREATENED me: ...". Now the player's words stay his; the record rides on his line as a
    -- record (aic_temper CiteUserNote) and its percentage on the dice (CiteBonus).
    if comm.cite and comm.cite ~= "" then
        local _A = rawget(_G, "AI_Influence")
        if _A then _A._cite = { t = comm.cite, pct = comm.citePct or 0 } end   -- consumed by this line's dice and prompt
        if text == "" then text = "I want to raise something from your own record." end
        if m then
            m.history = m.history or {}
            table.insert(m.history, { role = "assistant", err = true, text = "[You raised: " .. ascii(comm.cite) .. "]" })
        end
    end
    comm.cite, comm.citePct = nil, nil
    comm.editboxText, comm._fillActive = nil, nil
    if text == "" then return end
    if m and (m.onTyped or m.onInput) then pcall(m.onTyped or m.onInput, text) end   -- typed: a control token is a button's, never typed
    comm.refresh()
end

function comm.display()
    refreshHelper()
    if not Helper then log("display ABORT: Helper nil"); return end
    -- batch 158: a focused box destroyed by this rebuild must not count as "confirmed" (it sent a filled line live)
    comm._rebuilding = true
    if comm.frame then Helper.clearDataForRefresh(comm, comm.layer) end
    comm._tab = 0

    local vw = Helper.viewWidth or 1920
    local vh = Helper.viewHeight or 1080
    local mx = math.floor(vw * (36 / 2560))
    local my = math.floor(vh * (36 / 1440))

    comm.frame = Helper.createFrameHandle(comm, { x = 0, y = 0, width = vw, height = vh,
                                                  layer = comm.layer, standardButtons = {},
                                                  blurBackground = true })
    local frame = comm.frame

    -- NO FULL-SCREEN BACKDROP. Proven in game across 1c and 1e: backgroundID on
    -- createFrameHandle is ignored by the engine, and a table of EMPTY rows does not paint.
    -- The design asks for a panel fill behind the content anyway (rgba(3,10,18,.90)), so every
    -- content table below carries TOK.panel itself - the one thing proven to draw.

    local m = term()
    local ctx = (m and m.currentContext) or {}

    -- Title row. Fractions of the viewport, never fixed pixels: a hardcoded offset here is a
    -- 1080p bug the design review will not catch.
    comm._tab = comm._tab + 1
    -- CLAUDE SPEC-PRIVATE-1 (#274): one more button, only while it is switched on and only with someone it is meant for
    local brV = rawget(_G, "AI_Influence")
    local priv = (brV and brV.PrivateMay and rawget(_G, "AIC_Private_Menu") and brV.PrivateMay(ctx)) and true or false
    local tt = frame:addTable(priv and 4 or 3, { tabOrder = comm._tab, x = mx, y = my, width = vw - mx * 2,
                                   backgroundID = "solid", backgroundColor = TOK.panel,
                                   highlightMode = "off" })
    tt:setColWidthPercent(1, priv and 58 or 70)
    tt:setColWidthPercent(2, priv and 14 or 15)
    if priv then tt:setColWidthPercent(3, 14) end
    -- column 3 stays variable (the remaining 15%): with all three fixed, Helper cannot reserve the scrollbar and logs it
    -- (Forge x4-ui.reserve-scrollbar-no-variable-column, 2026-10-26)
    local hr = tt:addRow(true, {})
    hr[1]:createText("COMM CHANNEL    "
                     .. ascii("encrypted - " .. tostring(ctx.psector or "unknown sector")),
                     { color = TOK.heading, fontsize = font(13) })
    -- CLAUDE COMPANION-SHAPE-1 slice 2b (#265): with one of your own people the button opens THEIR file (WORLD > YOUR PEOPLE)
    -- (the screen draws without the bridge: the commfull gate runs it with no AI_Influence)
    local brP = rawget(_G, "AI_Influence")
    local ownP = brP and brP.YoursCanName and brP.YoursCanName(ctx)
    hr[2]:createButton({ active = true }):setText(ownP and "THEIR FILE" or "DOSSIER", { halign = "center" })
    hr[2].handlers.onClick = function()
        comm._justFilled = true   -- batch 162: a click that takes focus off a typed box is not Enter
        local h = rawget(_G, "AIC_Hub_Menu")
        if ownP and brP.YoursOpen then comm.handOff(); if brP.YoursOpen(ctx) then return end end
        if h and h.open then comm.handOff(); h.open("DOSSIER", true) end   -- #687c opened over a live comm (the NPC portrait stays); #853d quietly
    end
    if priv then
        hr[3]:createButton({ active = true }):setText("PRIVATE", { halign = "center" })
        hr[3].handlers.onClick = function() comm._justFilled = true; comm.handOff(); AIC_Private_Menu.openFor(ctx) end
    end
    local endCell = hr[priv and 4 or 3]
    endCell:createButton({ active = true }):setText("END", { halign = "center" })
    -- END ends the CONVERSATION, not just this screen. The plate handed off quietly when this
    -- channel opened (#451), so nothing else will close the native conversation underneath.
    endCell.handlers.onClick = function()
        comm._justFilled = true   -- batch 162: END with a typed line does not send it
        if AI_Influence.InspectClose and AI_Influence.InspectClose(comm, "esc") then return end   -- #896 C1 never conv_end mid-inspection (the officer's chat only)
        local ev = rawget(_G, "AddUITriggeredEvent")
        if ev then pcall(ev, "ai_influence", "conv_end", {}) end
        comm.close(true)   -- #853c ending: cancel when the chat opened at the conversation's top level
    end

    -- Three columns on the design's proportions: 23 / 53 / 24.
    local top   = my + Helper.scaleY(44)
    local body  = vw - mx * 2
    local lw    = math.floor(body * 0.23)
    local rw    = math.floor(body * 0.24)
    local gap   = math.floor(body * 0.015)
    local cw    = body - lw - rw - gap * 2
    local lx    = mx
    local cx    = mx + lw + gap
    local rx    = mx + lw + gap + cw + gap

    -- batch 157: 0.68, the band the compact plate's dock already uses (it takes clicks). At 0.86 the dock sat under the
    -- native conversation menu that stays up beneath this screen (#451): live 2026-11-03 the suggestion buttons took no
    -- clicks at all (no handler ran in four presses) while END and the LEVERAGE buttons higher up worked first time.
    local inputY  = math.floor(vh * 0.68)
    local transB  = inputY - Helper.scaleY(16)

    local ok, err = pcall(function()
        drawCorrespondent(frame, lx, top, lw, transB)
        -- Terms sit directly above the input, so the thing being agreed to and the buttons that
        -- agree to it are read as one block.
        local m2 = term()
        -- THE NATIVE WHEEL STAYS UP UNDER THIS SCREEN now that a hand-off keeps the conversation
        -- (#451), and its Back row sits at ~0.75-0.81 of the screen height, centred - measured in
        -- game 2026-10-22, it drew straight through the terms block. Terms END above that band and,
        -- since batch 157, above the input too (the input moved up to 0.68 - below 0.75 nothing takes a click).
        -- Height = header + one row per term + the footer.
        local nTerms = 0
        if m2 and m2._pendingAction then
            local d = call("HubPending", m2._pendingAction)
            nTerms = (type(d) == "table" and type(d.rows) == "table") and #d.rows or 0
        end
        local termsBottom = inputY - Helper.scaleY(10)
        local termsTop = termsBottom - Helper.scaleY(26 + 22 * nTerms + 34)
        local afterTerms = (m2 and m2._pendingAction)
                           and drawTerms(frame, cx, termsTop, cw) or nil
        drawTranscript(frame, cx, top, cw,
                       afterTerms and (termsTop - Helper.scaleY(10)) or transB)
        -- 640: the dock stops short of the NPC video frame (aic_chan.lua ChanDockWidth); the transcript above keeps its column
        local _A640 = rawget(_G, "AI_Influence")
        drawInput(frame, cx, inputY, (_A640 and _A640.ChanDockWidth) and _A640.ChanDockWidth(cx, cw, vw) or cw)
        drawLeverage(frame, rx, top, rw, transB)
    end)
    if not ok then
        log("COMM FAILED: " .. tostring(err))
        note(frame, cx, top, cw, "This panel failed to render: " .. tostring(err), TOK.bad)
    end

    frame:display()
    comm._rebuilding = nil
    log("display DONE cite=" .. tostring(comm.cite))
end

-- Deferred refresh, for the reason recorded in aic_hub.lua: calling display() from inside an
-- onClick rebuilds the frame but the engine keeps presenting the old one, so every click lands
-- one frame late. A flag plus an update tick is vanilla's own idiom.
comm.updateInterval = 0.1

function comm.onUpdate()
    comm._rebuilding, comm._justFilled = nil, nil   -- never outlive a tick (a display() that died, a click's input frame)
    -- Focus the message box once its widget id exists (it is assigned at display time).
    if comm._wantFocus and comm.active and comm._editbox and comm._editbox.id then
        comm._wantFocus = nil
        local act = rawget(_G, "ActivateEditBox")
        if act then pcall(act, comm._editbox.id) end
    end
    -- A card mutation landed (WithCard is async and sets the terminal's _cardDirty). The compact
    -- plate used to be the only reader, and after a hand-off it is closed, so its update tick no
    -- longer runs: in game 2026-10-22 /seedworld left HE REMEMBERS, Trust and LEVERAGE empty here
    -- until something else redrew. Whichever surface is open consumes the flag.
    local m = term()
    if m and m._cardDirty and comm.active then
        m._cardDirty = nil
        comm._refresh = true
    end
    if comm._refresh and comm.active then
        comm._refresh = nil
        comm.display()
        if comm._focusAfterDraw then comm._focusAfterDraw, comm._wantFocus = nil, true end   -- the NEW box, next tick
    end
    -- REVIEW -> design 1e. Deferred to the tick for the same reason as every other screen switch:
    -- opening a layer-4 menu from inside an onClick lets this menu's re-render paint over it.
    if comm._openSheet then
        comm._openSheet = nil
        local sm = rawget(_G, "AIC_Sheet_Menu")
        comm._handoff = true   -- #853d the engine closes this layer-4 menu when the sheet opens: a hand-off, not an ending
        if sm and sm.open then pcall(sm.open) end
    end
end

function comm.refresh() comm._refresh = true end

function comm.ensureRegistered()
    refreshHelper()
    _G.Menus = _G.Menus or {}
    local found = false
    for i, mm in ipairs(_G.Menus) do if mm.name == comm.name then _G.Menus[i] = comm; found = true; break end end
    if not found then table.insert(_G.Menus, comm) end
    if Helper and Helper.registerMenu and not comm._registered then
        local okr = pcall(Helper.registerMenu, comm); comm._registered = okr
    end
    log("ensureRegistered registered=" .. tostring(comm._registered == true))
    return comm._registered == true
end

function comm.open()
    comm._wantFocus = true
    comm._openRequested = true
    comm.ensureRegistered()
    if OpenMenu then OpenMenu(comm.name, nil, nil, true)
    elseif comm.onShowMenu then comm.onShowMenu() end
end

function comm.onShowMenu()
    refreshHelper()
    -- X4 restores whatever menu was active when the player saved. A bare load-restore must close
    -- rather than build a conversation frame nobody asked for.
    if not comm._openRequested then
        if Helper and Helper.closeMenuAndReturn then pcall(Helper.closeMenuAndReturn, comm) end
        comm.cleanup()
        return
    end
    comm._openRequested = false
    comm.active = true
    comm.display()
end

function comm.showMenuCallback() comm.onShowMenu() end
-- #853d a close we asked for (the sheet) keeps the conversation; any other close (Escape) of a chat opened at the
-- conversation's top level ends it like END, because returning there would finish it (g_finish) and strand the wheel.
function comm.onCloseElement(dueToClose)
    if comm._handoff then comm._handoff = nil; comm.handOff(); return end
    if AI_Influence.InspectClose and AI_Influence.InspectClose(comm, "esc") then return end   -- #896 C1 a backstop (M3 keeps a stop out of this channel; the officer's chat only)
    -- RU: Back/Escape in the expanded channel ends the conversation with the NPC, the same way END does:
    -- MD cancels the native conversation and this menu closes in the engine with no return and no auto
    -- menu. Returning to the wheel here (closeMenuAndReturn) stepped the conversation one action back and
    -- left the chat and the wheel mixed up.
    if dueToClose == "back" or dueToClose == "close" or dueToClose == nil then
        if AI_Influence.EndConversationFromBack then
            AI_Influence.EndConversationFromBack(comm)
        else
            local ev = rawget(_G, "AddUITriggeredEvent")
            if ev then pcall(ev, "ai_influence", "conv_end", {}) end
            local H = rawget(_G, "Helper")
            if H and H.closeMenu then pcall(H.closeMenu, comm, nil, false, false) end
        end
        comm.cleanup()
        return
    end
    -- the engine closed us because another menu opened over us: close quietly, keep the conversation
    comm.handOff()
end

-- #853d close quietly for a hand-off: no result, so the conversation underneath is kept (the plate's #508f)
function comm.handOff()
    comm.cleanup()
    refreshHelper()
    if Helper and Helper.closeMenu then pcall(Helper.closeMenu, comm, nil, false, false) end
end

function comm.cleanup()
    comm.active = false
    comm.frame = nil
end

function comm.close(ending)
    comm.cleanup()
    if ending and AI_Influence.CloseConvMenu then AI_Influence.CloseConvMenu(comm)
    elseif Helper and Helper.closeMenuAndReturn then pcall(Helper.closeMenuAndReturn, comm) end
end

pcall(comm.ensureRegistered)
log("aic_comm.lua loaded")
