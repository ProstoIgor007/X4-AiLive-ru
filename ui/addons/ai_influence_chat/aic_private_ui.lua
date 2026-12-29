-- ============================================================================================
-- AI INFLUENCE - PRIVATE CONVERSATION, the screen   CLAUDE SPEC-PRIVATE-1 (#274)
-- Opened from the PRIVATE button of the comm channel (aic_comm.lua), only for someone aic_private.lua allows. It has its own
-- box and its own lines: nothing typed here reaches X4_Terminal_Menu.onInput. LEAVE goes back to the channel. Same render
-- limits as aic_comm.lua (12 columns at most, widths before rows, font units, ASCII).
-- ============================================================================================
local Helper = rawget(_G, "Helper")
local function refreshHelper() if not Helper then Helper = rawget(_G, "Helper") end return Helper end
AIC_Private_Menu = { name = "AIC_Private", layer = 4, active = false, updateInterval = 0.1 }
local pm = AIC_Private_Menu
local function log(m) if DebugError then DebugError("[AICHAT][PRIVATEUI] " .. tostring(m)) end end
local TOK = {
    panel = { r = 12, g = 8, b = 16, a = 94 }, heading = { r = 236, g = 214, b = 226, a = 100 }, npc = { r = 255, g = 176, b = 84, a = 100 },
    you = { r = 120, g = 222, b = 140, a = 100 }, label = { r = 143, g = 182, b = 216, a = 100 }, value = { r = 226, g = 240, b = 253, a = 100 },
    bad = { r = 226, g = 96, b = 76, a = 100 },
}
local function ascii(x)
    local A = rawget(_G, "AI_Influence")
    if A and A.ChanAscii then return A.ChanAscii(x) end
    return (tostring(x or ""):gsub("[^\32-\126]", " "))
end
local function font(size)
    local ok, v = pcall(function() return Helper.scaleFont("Zekton", size) end)
    return (ok and type(v) == "number" and v > 0) and v or size
end

function pm.display()
    refreshHelper()
    if not Helper then return end
    local A = rawget(_G, "AI_Influence")
    local who = pm.who
    if not (A and A.PrivateRoute and who) then return end
    pm._rebuilding = true
    if pm.frame then Helper.clearDataForRefresh(pm, pm.layer) end
    local vw, vh = Helper.viewWidth or 1920, Helper.viewHeight or 1080
    local w = math.floor(vw * 0.56)
    local x, y = math.floor((vw - w) / 2), math.floor(vh * 0.07)
    pm.frame = Helper.createFrameHandle(pm, { x = 0, y = 0, width = vw, height = vh, layer = pm.layer, standardButtons = {}, blurBackground = true })
    local frame = pm.frame
    local route, why = A.PrivateRoute()
    local agreed = route and A.PrivateAgreed(route)

    local tt = frame:addTable(3, { tabOrder = 1, x = x, y = y, width = w, backgroundID = "solid", backgroundColor = TOK.panel, highlightMode = "off" })
    tt:setColWidthPercent(1, 68)
    tt:setColWidthPercent(2, 16)
    local hr = tt:addRow(true, {})
    hr[1]:createText("PRIVATE    " .. ascii(who.name), { color = TOK.heading, fontsize = font(13) })
    if agreed then
        hr[2]:createButton({ active = not pm.waiting }):setText(pm.eraseArmed and "ERASE - SURE?" or "ERASE", { halign = "center" })
        hr[2].handlers.onClick = function()
            pm._justClicked = true
            if pm.eraseArmed then A.PrivateErase(who.tok); pm.eraseArmed, pm.error = nil, nil else pm.eraseArmed = true end
            pm.refresh()
        end
    else
        hr[2]:createText("", {})
    end
    hr[3]:createButton({ active = true }):setText("LEAVE", { halign = "center" })
    hr[3].handlers.onClick = function() pm._justClicked = true; pm._leave = true end

    local top, inputY = y + Helper.scaleY(44), math.floor(vh * 0.68)
    if not route or not agreed then
        -- THE NOTICE: what it is, where the words go, what it costs, what is kept - before a first word is sent
        local t = frame:addTable(1, { tabOrder = 2, x = x, y = top, width = w, backgroundID = "solid", backgroundColor = TOK.panel,
                                      highlightMode = "off", maxVisibleHeight = inputY - top - Helper.scaleY(20) })
        for _, line in ipairs(route and A.PrivateNotice(route) or { why == "off" and "Private conversations are switched off in SETTINGS." or tostring(why) }) do
            t:addRow(false, {})[1]:createText(ascii(line), { color = TOK.value, wordwrap = true, fontsize = font(10) })
        end
        if route then
            local b = frame:addTable(2, { tabOrder = 3, x = x, y = inputY, width = w, backgroundID = "solid", backgroundColor = TOK.panel, highlightMode = "off" })
            local r = b:addRow(true, {})
            r[1]:createButton({ active = true }):setText("I AM AN ADULT AND I AGREE", { halign = "center" })
            r[1].handlers.onClick = function() pm._justClicked = true; A.PrivateAgree(route); pm._wantFocus = true; pm.refresh() end
            r[2]:createButton({ active = true }):setText("NOT NOW", { halign = "center" })
            r[2].handlers.onClick = function() pm._justClicked = true; pm._leave = true end
        end
    else
        local rec = A.PrivateLog(who.tok)
        local t = frame:addTable(2, { tabOrder = 2, x = x, y = top, width = w, backgroundID = "solid", backgroundColor = TOK.panel, highlightMode = "off",
                                      reserveScrollBar = false, maxVisibleHeight = math.max(Helper.scaleY(60), inputY - top - Helper.scaleY(16)) })
        t:setColWidthPercent(1, 14)
        t:setColWidthPercent(2, 86)
        local function row(l, text, col)
            local r = t:addRow(false, {})
            r[1]:createText(ascii(l), { color = col, fontsize = font(8) })
            r[2]:createText(ascii(text), { color = col, wordwrap = true, fontsize = font(10) })
        end
        local first = string.upper(ascii(tostring(who.name):match("^(%S+)") or who.name)):sub(1, 10)
        if #rec.h == 0 and not pm.waiting then row("", "The door closes. No one else hears this.", TOK.label) end
        for i = math.max(1, #rec.h - 5), #rec.h do
            local h = rec.h[i]
            row(h.r == "u" and "YOU" or first, h.t, h.r == "u" and TOK.you or TOK.npc)
        end
        if pm.waiting then row("YOU", pm.waiting, TOK.you); row(first, "...", TOK.label) end
        if pm.error then row("", pm.error, TOK.bad) end
        local it = frame:addTable(12, { tabOrder = 3, x = x, y = inputY, width = w, backgroundID = "solid", backgroundColor = TOK.panel, highlightMode = "off" })
        local r = it:addRow(true, {})
        pm._editbox = r[1]
        local eb = r[1]:setColSpan(10):createEditBox({ height = Helper.standardButtonHeight, defaultText = "Say something...", maxChars = 1200,
                                                      selectTextOnActivation = false })
        if tostring(pm.typed or "") ~= "" then eb:setText(ascii(pm.typed), {}) end
        r[1].handlers.onTextChanged = function(_, text) if text ~= nil then pm.typed = text end end
        r[1].handlers.onEditBoxDeactivated = function(_, text, _, confirmed)
            if text ~= nil and not pm._rebuilding then pm.typed = text end
            if confirmed and not pm._rebuilding and not pm._justClicked then pm.send() end
        end
        r[11]:setColSpan(2):createButton({ active = not pm.waiting }):setText("SEND", { halign = "center" })
        r[11].handlers.onClick = function() pm.send() end
    end
    frame:display()
    pm._rebuilding = nil
end

function pm.send()
    local A = rawget(_G, "AI_Influence")
    local text = ascii(pm.typed or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if text == "" or pm.waiting or not pm.who then return end
    pm.typed, pm.error, pm.eraseArmed, pm.waiting, pm._wantFocus = nil, nil, nil, text, true
    pm.serial = (pm.serial or 0) + 1
    local mine = pm.serial
    local sent, err = pcall(A.PrivateSay, pm.who, text, function(ok, why)
        if mine ~= pm.serial then return end   -- left, or opened with someone else since: the line is kept in the record all the same
        pm.waiting = nil
        if not ok then pm.error, pm.typed = tostring(why), text end
        pm._wantFocus = true
        pm.refresh()
    end)
    if not sent then   -- never leave the door stuck on "waiting"
        if DebugError then DebugError("[AICHAT][PRIVATE] the line could not be sent: " .. tostring(err)) end
        pm.waiting, pm.error, pm.typed = nil, "The line could not be sent. Try it again.", text
    end
    pm.refresh()
end
function pm.refresh() pm._refresh = true end
function pm.onUpdate()
    pm._rebuilding, pm._justClicked = nil, nil
    if pm._leave then pm._leave = nil; pm.leave(); return end
    if pm._wantFocus and pm.active and not pm._refresh and pm._editbox and pm._editbox.id then
        pm._wantFocus = nil
        if ActivateEditBox then pcall(ActivateEditBox, pm._editbox.id) end
    end
    if pm._refresh and pm.active then pm._refresh = nil; pm.display() end
end
-- the PRIVATE button: only for someone aic_private.lua allows; their memories are read first (never written)
function pm.openFor(ctx)
    local A = rawget(_G, "AI_Influence")
    local tok, e = A.PrivateMay(ctx)
    if not tok then return false end
    pm.who = { tok = tok, e = e, name = tostring(e.n ~= "" and e.n or ctx.target or "?"), female = ctx.npc_female == true or ctx.npc_female == 1 or ctx.npc_female == "1",
               ship = tostring(ctx.ship_name or ctx.ship or ""), story = (A.PastBlock and A.PastBlock(e)) or "" }
    if A.LoadCard then
        local who = pm.who
        A.LoadCard(tok, function(card) who.mem = A.PrivateMemories(card) end)
        if A.PrivatePagesRead then A.PrivatePagesRead(tok) end
    end
    if A._privAfter then A._privAfter[tok] = nil end   -- back before the last answer came: the evening goes on
    pm.waiting, pm.error, pm.eraseArmed, pm.typed, pm._wantFocus = nil, nil, nil, nil, true
    pm.serial = (pm.serial or 0) + 1
    pm.ensureRegistered()
    pm._openRequested = true
    if OpenMenu then OpenMenu(pm.name, nil, nil, true) else pm.onShowMenu() end
    return true
end
function pm.onShowMenu()
    refreshHelper()
    if not pm._openRequested then   -- a load restoring whatever screen was up: never open this one unasked
        if Helper and Helper.closeMenuAndReturn then pcall(Helper.closeMenuAndReturn, pm) end
        pm.active, pm.frame = false, nil
        return
    end
    pm._openRequested, pm.active = nil, true
    pm.display()
end
function pm.showMenuCallback() pm.onShowMenu() end
function pm.leave()
    local A = rawget(_G, "AI_Influence")
    if pm.active and pm.who and A and A.PrivateCarry then pcall(A.PrivateCarry, pm.who) end   -- one memory of the evening goes with them
    pm.active, pm.frame, pm.waiting, pm.typed, pm.error = false, nil, nil, nil, nil
    pm.serial = (pm.serial or 0) + 1
    refreshHelper()
    if Helper and Helper.closeMenu then pcall(Helper.closeMenu, pm, nil, false, false) end
    local cm = rawget(_G, "AIC_Comm_Menu")
    if cm and cm.open then cm.open() end
end
function pm.onCloseElement() pm.leave() end
function pm.ensureRegistered()
    refreshHelper()
    _G.Menus = _G.Menus or {}
    local found = false
    for i, mm in ipairs(_G.Menus) do if mm.name == pm.name then _G.Menus[i] = pm; found = true; break end end
    if not found then table.insert(_G.Menus, pm) end
    if Helper and Helper.registerMenu and not pm._registered then pm._registered = pcall(Helper.registerMenu, pm) end
end
pcall(pm.ensureRegistered)
log("aic_private_ui.lua loaded")
