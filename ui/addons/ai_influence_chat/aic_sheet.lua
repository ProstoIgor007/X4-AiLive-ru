-- ============================================================================================
-- AI INFLUENCE - AGREEMENT SHEET  (design 1e: 1e-gate-agreement-sheet.png)
--
-- The heavy-commitment confirm gate. 1d is the everyday approval and renders INLINE in the
-- conversation; this is for treaties, tribute and asset transfers, and it reads as a contract:
-- numbered clauses, each with the consequence of breaking it, over an explicit statement of what
-- the save is about to change.
--
-- SAME PENDING ACTION AS 1d. It reads menu._pendingAction through AI_Influence.AgreementSheet -
-- there is no second proposal object, so the sheet cannot present terms the inline gate does not
-- also hold.
--
-- THE RULE THAT MAKES IT WORTH READING: non-events are still printed. "Ships spawned: none" and
-- "Sector transfer: disabled_until_tested" appear even though nothing happens. An omitted row
-- reads as "unknown"; a stated nothing reads as "nothing". That is the whole point of the sheet.
--
-- Render constraints (proven in game, cheap to violate):
--   * addTable(N) above ~12 makes the engine refuse the WHOLE frame, silently. Nothing here
--     exceeds 12.
--   * Column widths are immutable after the first addRow().
--   * fontsize takes FONT units via Helper.scaleFont, not scaleY pixels.
--   * ASCII only in rendered literals.
-- ============================================================================================

local Helper = rawget(_G, "Helper")
local function refreshHelper() if not Helper then Helper = rawget(_G, "Helper") end return Helper end

AIC_Sheet_Menu = { name = "AIC_Sheet", layer = 4, active = false }
local sheet = AIC_Sheet_Menu

local function log(m) if DebugError then DebugError("[AICHAT][SHEET] " .. tostring(m)) end end

local TOK = {
    panel   = { r =   3, g =  10, b =  18, a = 90 },
    header  = { r =  15, g =  82, b = 136, a = 60 },
    btn     = { r =  15, g =  82, b = 136, a = 100 },
    btnPri  = { r =  26, g = 122, b = 194, a = 100 },
    label   = { r = 143, g = 182, b = 216, a = 100 },
    value   = { r = 226, g = 240, b = 253, a = 100 },
    heading = { r = 207, g = 230, b = 251, a = 100 },
    accent  = { r = 124, g = 200, b = 255, a = 100 },
    good    = { r =  70, g = 217, b =  92, a = 100 },
    npc     = { r = 255, g = 176, b =  84, a = 100 },
    you     = { r =  70, g = 217, b =  92, a = 100 },
    bad     = { r = 226, g =  96, b =  76, a = 100 },
    dim     = { r = 120, g = 140, b = 160, a = 100 },
}

local function ascii(s)
    s = tostring(s or "")
    local out = {}
    local A = rawget(_G, "AI_Influence")   -- 739 (GitHub #139): a Cyrillic letter stays; any other byte outside ASCII is a space
    if A and A.PlainText then s = A.PlainText(s) or s end
    for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        local b = ch:byte(1)
        out[#out + 1] = (#ch == 1 and b >= 32 and b <= 126) and ch or ((A and A.KeepGlyph and A.KeepGlyph(ch)) and ch) or " "
    end
    return (table.concat(out):gsub("%s+$", ""))
end

local function font(size)
    local ok, v = pcall(function() return Helper.scaleFont("Zekton", size) end)
    if ok and type(v) == "number" and v > 0 then return v end
    return size
end

local function term() return rawget(_G, "X4_Terminal_Menu") end

local function toneColor(t)
    t = tostring(t or "")
    if t == "good" then return TOK.good end
    if t == "bad"  then return TOK.bad end
    if t == "dim"  then return TOK.label end
    return TOK.value
end

function sheet.display()
    refreshHelper()
    if not Helper then log("display ABORT: Helper nil"); return end
    if sheet.frame then Helper.clearDataForRefresh(sheet, sheet.layer) end
    sheet._tab = 0

    local vw = Helper.viewWidth or 1920
    local vh = Helper.viewHeight or 1080

    sheet.frame = Helper.createFrameHandle(sheet, { x = 0, y = 0, width = vw, height = vh,
                                                    layer = sheet.layer, standardButtons = {},
                                                    blurBackground = true })
    local frame = sheet.frame

    -- The design centres a 1140px sheet on a 2560px canvas: 44.5% of the width.
    local w  = math.floor(vw * (1140 / 2560))
    local x  = math.floor((vw - w) / 2)
    local y  = math.floor(vh * 0.10)

    local m = term()
    local pending = m and m._pendingAction
    local br = rawget(_G, "AI_Influence")
    local data = nil
    if br and br.AgreementSheet and pending then
        local ok, v = pcall(br.AgreementSheet, pending)
        if ok and type(v) == "table" then data = v end
    end

    -- NO FULL-SCREEN BACKDROP. Two approaches were tried and both failed in game: backgroundID
    -- on createFrameHandle is ignored by the engine, and a table of EMPTY rows does not paint (the
    -- clause text rendered over bare cockpit and was unreadable). The design asks for a panel fill
    -- behind the content, not a page sheet - so every table below carries TOK.panel itself, which
    -- is the one thing proven to draw.

    -- Header: title left, tx id + idempotency marker right.
    sheet._tab = sheet._tab + 1
    local ht = frame:addTable(2, { tabOrder = sheet._tab, x = x, y = y, width = w,
                                   backgroundID = "solid", backgroundColor = TOK.panel,
                                   highlightMode = "off", reserveScrollBar = false })
    ht:setColWidthPercent(1, 55)
    ht:setColWidthPercent(2, 45)
    local hr = ht:addRow(false, {})
    hr[1]:createText("TERMS OFFERED", { color = TOK.heading, fontsize = font(13) })
    hr[2]:createText(data and data.tx and ("ref " .. string.upper(ascii(data.tx))) or "",
                     { color = TOK.label, halign = "right", fontsize = font(9) })
    y = y + Helper.scaleY(34)

    if not data then
        sheet._tab = sheet._tab + 1
        local nt = frame:addTable(1, { tabOrder = sheet._tab, x = x, y = y, width = w,
                                       backgroundID = "solid", backgroundColor = TOK.panel,
                                       highlightMode = "off" })
        nt:addRow(false, {})[1]:createText(
            "Nobody has put terms to you. This opens when someone does.",
            { color = TOK.label, wordwrap = true, fontsize = font(10) })
        frame:display()
        return
    end

    -- Parties line. Player green, faction amber - colour is state, not decoration.
    sheet._tab = sheet._tab + 1
    local pt = frame:addTable(1, { tabOrder = sheet._tab, x = x, y = y, width = w,
                                   backgroundID = "solid", backgroundColor = TOK.panel,
                                   highlightMode = "off" })
    pt:addRow(false, {})[1]:createText(
        "Between you and " .. ascii(data.who)
        .. (data.by and (", entered by " .. ascii(data.by)) or "")
        .. (data.role and (" (" .. ascii(data.role) .. ")") or "") .. ".",
        { color = TOK.value, wordwrap = true, fontsize = font(10) })
    y = y + Helper.scaleY(30)

    -- Clauses: mono number gutter, clause text, consequence note beneath.
    for _, c in ipairs(data.clauses or {}) do
        sheet._tab = sheet._tab + 1
        local ct = frame:addTable(2, { tabOrder = sheet._tab, x = x, y = y, width = w,
                                       backgroundID = "solid", backgroundColor = TOK.panel,
                                       highlightMode = "off", reserveScrollBar = false })
        ct:setColWidthPercent(1, 8)
        ct:setColWidthPercent(2, 92)
        local r = ct:addRow(false, {})
        r[1]:createText(ascii(c.n), { color = TOK.accent, fontsize = font(10) })
        r[2]:createText(ascii(c.text), { color = TOK.value, wordwrap = true, fontsize = font(10) })
        y = y + Helper.scaleY(26)
        if c.note then
            sheet._tab = sheet._tab + 1
            local nt2 = frame:addTable(2, { tabOrder = sheet._tab, x = x, y = y, width = w,
                                            backgroundID = "solid", backgroundColor = TOK.panel,
                                            highlightMode = "off", reserveScrollBar = false })
            nt2:setColWidthPercent(1, 8)
            nt2:setColWidthPercent(2, 92)
            local r2 = nt2:addRow(false, {})
            r2[1]:createText("", {})
            r2[2]:createText(ascii(c.note), { color = TOK.label, wordwrap = true, fontsize = font(9) })
            y = y + Helper.scaleY(22)
        end
        y = y + Helper.scaleY(6)
    end

    -- WHAT THIS COSTS YOU - the section that justifies the whole screen.
    y = y + Helper.scaleY(8)
    sheet._tab = sheet._tab + 1
    local sb = frame:addTable(1, { tabOrder = sheet._tab, x = x, y = y, width = w,
                                   backgroundID = "solid", backgroundColor = TOK.header,
                                   highlightMode = "off" })
    sb:addRow(false, {})[1]:createText("WHAT THIS COSTS YOU",
                                       { color = TOK.heading, fontsize = font(10) })
    y = y + Helper.scaleY(30)

    for _, d in ipairs(data.diff or {}) do
        sheet._tab = sheet._tab + 1
        local dt = frame:addTable(2, { tabOrder = sheet._tab, x = x, y = y, width = w,
                                       backgroundID = "solid", backgroundColor = TOK.panel,
                                       highlightMode = "off", reserveScrollBar = false })
        dt:setColWidthPercent(1, 35)
        dt:setColWidthPercent(2, 65)
        local r = dt:addRow(false, {})
        r[1]:createText(ascii(d.label), { color = TOK.label, fontsize = font(10) })
        r[2]:createText(ascii(d.value), { color = toneColor(d.tone), halign = "right",
                                          fontsize = font(10) })
        y = y + Helper.scaleY(24)
    end

    -- SIGN / COUNTER / WALK AWAY. Every one of these routes back through the conversation's own
    -- onInput, so signing here is the same act as confirming inline - one code path, one receipt.
    y = y + Helper.scaleY(14)
    sheet._tab = sheet._tab + 1
    local bt = frame:addTable(10, { tabOrder = sheet._tab, x = x, y = y, width = w,
                                    backgroundID = "solid", backgroundColor = TOK.panel,
                                    highlightMode = "off" })
    -- #456 ONE PATH, AND BACK TO THE CONVERSATION. The buttons send the SAME lines the choice row
    -- sends (menu.currentChoices), so signing here cannot drift from confirming inline. Before this,
    -- WALK AWAY sent "__refuse", which no handler knew: the deal stayed pending and the model was
    -- handed the literal text "__refuse" as the player's words (in game, 2026-10-22). And after any
    -- button the sheet just closed, so the correspondent's answer went into history with no screen
    -- open to show it. Now every button returns to the comm channel.
    sheet._drawn = pending   -- the payment law: SIGN acts on THESE terms only (sheet.act)
    local isPayDrawn = pending and (pending.control == "aic_transfer" or pending.control == "aic_hire")

    local br2 = bt:addRow(true, {})
    br2[1]:setColSpan(4):createButton({ active = true, mouseOverText = isPayDrawn
            and "Names the sum and who receives it - press again in the channel to pay" or nil })
        :setText("SIGN AND TRANSFER", { halign = "center" })
    br2[1].handlers.onClick = function() sheet.act("sign") end
    br2[5]:setColSpan(4):createButton({ active = true })
        :setText("COUNTER-OFFER", { halign = "center" })
    -- A non-payment proposal has no amount to counter; the channel opens and the player says it.
    br2[5].handlers.onClick = function() sheet.act("counter") end
    br2[9]:setColSpan(2):createButton({ active = true })
        :setText("WALK AWAY", { halign = "center" })
    -- Refusing is a conversational move the correspondent answers, never a silent dismiss.
    br2[9].handlers.onClick = function() sheet.act("walk") end

    frame:display()
    log("display DONE clauses=" .. tostring(#(data.clauses or {})))
end

-- #456 ONE PATH, AND BACK TO THE CONVERSATION. The buttons send the SAME lines the choice row sends (menu.currentChoices), so
-- signing here cannot drift from confirming inline. THE PAYMENT LAW (Ken 2026-10-27, law row "A payment needs a second press"):
-- SIGN is a press like the channel's - on a payment it ARMS (the channel names the sum and who receives it) and a second press
-- pays. It used to pay at once with __pay_signed: SIGN is the sheet's only button, so a click that refocused the window could
-- fire it (the #465 failure, 240,000 Cr on a stray click). And it signs only the terms the sheet DREW: a proposal replaced
-- underneath it (a reply landed with new terms) is redrawn, never paid unseen.
function sheet.choiceLine(m, which)
    if not (m and type(m.currentChoices) == "function") then return nil end
    local ok, cs = pcall(m.currentChoices)
    if not ok or type(cs) ~= "table" or #cs == 0 then return nil end
    local pend = m._pendingAction
    local isPay = pend and pend.control == "aic_transfer"
    if which == "sign" then return cs[1] and cs[1].line end
    if which == "walk" then return cs[#cs] and cs[#cs].line end
    if which == "counter" then return isPay and cs[2] and cs[2].line or nil end
    return nil
end
function sheet.act(which)
    local m = term()
    if (which == "sign" or which == "counter") and m and m._pendingAction ~= sheet._drawn then
        log("SIGN refused - the terms changed after the sheet was drawn; redrawn, nothing sent")
        if sheet.active then sheet.refresh() end
        return false
    end
    local line = sheet.choiceLine(m, which)
    sheet.close()
    if line and m and m.onInput then pcall(m.onInput, line) end
    local cm = rawget(_G, "AIC_Comm_Menu")
    if cm and cm.open then pcall(cm.open) end
    return true
end

sheet.updateInterval = 0.1
function sheet.onUpdate()
    if sheet._refresh and sheet.active then sheet._refresh = nil; sheet.display() end
end
function sheet.refresh() sheet._refresh = true end

function sheet.ensureRegistered()
    refreshHelper()
    _G.Menus = _G.Menus or {}
    local found = false
    for i, mm in ipairs(_G.Menus) do if mm.name == sheet.name then _G.Menus[i] = sheet; found = true; break end end
    if not found then table.insert(_G.Menus, sheet) end
    if Helper and Helper.registerMenu and not sheet._registered then
        local ok = pcall(Helper.registerMenu, sheet); sheet._registered = ok
    end
    log("ensureRegistered registered=" .. tostring(sheet._registered == true))
    return sheet._registered == true
end

function sheet.open()
    sheet._openRequested = true
    sheet.ensureRegistered()
    if OpenMenu then OpenMenu(sheet.name, nil, nil, true)
    elseif sheet.onShowMenu then sheet.onShowMenu() end
end

function sheet.onShowMenu()
    refreshHelper()
    if not sheet._openRequested then
        if Helper and Helper.closeMenuAndReturn then pcall(Helper.closeMenuAndReturn, sheet) end
        sheet.cleanup()
        return
    end
    sheet._openRequested = false
    sheet.active = true
    sheet.display()
end

function sheet.showMenuCallback() sheet.onShowMenu() end
function sheet.onCloseElement() sheet.close() end
function sheet.cleanup() sheet.active = false; sheet.frame = nil end
function sheet.close()
    sheet.cleanup()
    if AI_Influence.LeaveConvSurface then AI_Influence.LeaveConvSurface(sheet)   -- #853d the sheet always sits over a chat
    elseif Helper and Helper.closeMenuAndReturn then pcall(Helper.closeMenuAndReturn, sheet) end
end

pcall(sheet.ensureRegistered)
log("aic_sheet.lua loaded")
