-- aic_inbox_boardui.lua - INBOX-1 the hub's INBOX tab, the CORPS board's method (Ken 2026-10-26: the template for every board):
--   left    the reports, newest first, unread brighter; ALL / NEEDS YOU / LOSSES / CONTACTS / REPORTS / RECORDS with their unread
--           counts; MARK ALL READ and DELETE READ under the list
--   right   the report picked: who sent it, when, what it is; HAIL <the sender> (an officer by his seed aboard your ships - the
--           CORPS hail - or the manager of your station it came from), SHOW ON MAP (the ship or station it names), MARK UNREAD,
--           DELETE. Opening a report marks it read.
-- Facts from aic_inbox.lua (pure parts in inboxgate). Registers hub.extraTabs.INBOX; the tab is listed only once this file loaded.
-- ASCII only in every literal.

AI_Influence = AI_Influence or {}

local function log(m) if DebugError then DebugError("[AICHAT][INBOXB] " .. tostring(m)) end end

local ui = AI_Influence._inboxUI or { filter = "ALL", sel = nil }
AI_Influence._inboxUI = ui

local function s(v) if v == nil then return "" end return tostring(v) end

-- pure: how long ago, in game time
function AI_Influence.InboxAge(now, t)
    local d = math.floor((tonumber(now) or 0) - (tonumber(t) or 0))
    if d < 60 then return "JUST NOW" end
    if d < 3600 then return math.floor(d / 60) .. " MIN AGO" end
    if d < 86400 then return math.floor(d / 3600) .. " H AGO" end
    local n = math.floor(d / 86400)
    return n .. (n == 1 and " DAY AGO" or " DAYS AGO")
end

-- what the report's map target is now: { id, name, station, mine, code } or nil (gone, or none)
local function target(a)
    if not a or a == "" then return nil end
    local ok, r = pcall(function()
        local id = ConvertStringTo64Bit(a)
        if IsValidComponent and not IsValidComponent(id) then return nil end
        local name, owner, code = GetComponentData(id, "name", "owner", "idcode")
        local station = IsComponentClass and IsComponentClass(id, "station") or false
        return { id = id, name = s(name), station = station == true, mine = owner == "player", code = s(code) }
    end)
    return ok and r or nil
end

-- pure: the HAIL the report offers -> { how = "station"|"officer", label } or nil
function AI_Influence.InboxHailFor(it, tgt)
    if type(it) ~= "table" then return nil end
    local who = s(it.se) ~= "" and s(it.se) or "the sender"
    if tgt and tgt.station and tgt.mine and tgt.code ~= "" then return { how = "station", label = "HAIL " .. string.upper(who) } end
    if s(it.s) ~= "" and s(it.s) ~= "0" then return { how = "officer", label = "HAIL " .. string.upper(who) } end
    return nil
end

local function showOnMap(id)
    local hub = rawget(_G, "AIC_Hub_Menu")
    if not (hub and Helper and Helper.closeMenuAndOpenNewMenu) or hub.overComm then return false end
    local ok, e = pcall(function()
        Helper.closeMenuAndOpenNewMenu(hub, "MapMenu", { 0, 0, true, ConvertStringToLuaID(tostring(id)) })
        if hub.cleanup then hub.cleanup() end
    end)
    log("SHOW ON MAP " .. tostring(id) .. (ok and "" or (" FAILED: " .. tostring(e))))
    return ok
end

local function draw(frame, x, y, w, h)
    local A = AI_Influence
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local TOK = K.TOK
    local Helper = rawget(_G, "Helper")
    local SX = Helper.scaleX
    local asc = K.ascii or function(t) return tostring(t) end
    local function act(fn) return function() pcall(fn); hub.refresh() end end
    local st = A._inbox or (A.InboxNew and A.InboxNew()) or { items = {} }
    local now = (A.GameSeconds and A.GameSeconds()) or 0
    local leftW = math.floor(w * 0.42)
    local rx = x + leftW + SX(16)
    local rw = w - leftW - SX(16)
    local bold = Helper.standardFontBold

    -- ============================================================ LEFT: the reports
    local lt = frame:addTable(6, { tabOrder = K.nextTab(), x = x, y = y, width = leftW, maxVisibleHeight = h, backgroundID = "solid", backgroundColor = TOK.panel })
    for i = 1, 5 do lt:setColWidthPercent(i, 16) end
    local hr = lt:addRow(false, { bgColor = TOK.header })
    local unread = A.InboxUnread and A.InboxUnread() or 0
    hr[1]:setColSpan(4):createText("  INBOX", { color = TOK.heading, fontsize = K.font(11) })
    hr[5]:setColSpan(2):createText(unread > 0 and (unread .. " UNREAD  ") or "", { color = TOK.accent, halign = "right" })
    -- where new reports go now (SETTINGS > OTHER > COMMS): the inbox keeps what it holds whatever the choice
    local dest = A.TuneGet and A.TuneGet("o_reportLog") or nil
    if dest and dest ~= 3 then
        local nr = lt:addRow(false, {})
        nr[1]:setColSpan(6):createText(asc("  New reports go to " .. (dest == 2 and "Messages" or "the Logbook") .. " (SETTINGS > OTHER > COMMS)."),
            { color = TOK.dim, wordwrap = true, fontsize = K.font(7) })
    end
    local fr = lt:addRow(true, {})
    for i, f in ipairs(A.INBOX_FILTERS or { "ALL" }) do
        local on = ui.filter == f
        local n = (A.InboxUnreadIn and st.ready) and A.InboxUnreadIn(st, f) or 0
        fr[i]:createButton({ active = true, bgColor = on and TOK.sel or TOK.btn })
            :setText(asc(f .. (n > 0 and (" " .. n) or "")), { halign = "center", color = on and TOK.value or TOK.label, fontsize = K.font(7) })
        fr[i].handlers.onClick = act(function() ui.filter = f end)
    end
    local list = (A.InboxList and st.ready) and A.InboxList(st, ui.filter) or {}
    if not st.ready then
        local r = lt:addRow(false, {})
        r[1]:setColSpan(6):createText("  The inbox is being read.", { color = TOK.label })
    elseif #list == 0 then
        local r = lt:addRow(false, {})
        r[1]:setColSpan(6):createText((ui.filter == "ALL") and "  Nothing has come in." or "  Nothing here.", { color = TOK.label })
    end
    for _, it in ipairs(list) do
        local on = ui.sel == it.i
        local fresh = it.u == 1
        local r = lt:addRow(true, { bgColor = on and TOK.sel or nil })
        local b = r[1]:setColSpan(6):createButton({ active = true, bgColor = on and TOK.sel or TOK.btn, height = Helper.scaleY(36) })
        local first = (it.h == 1 and "URGENT  " or "") .. it.ti
        -- 818 (live 817): y is an offset from the middle, up positive - y 18 drew the sender line over the title. Title above, sender below.
        b:setText(asc("  " .. first), { halign = "left", y = 9, color = fresh and TOK.value or TOK.label, font = (fresh and bold) or nil, fontsize = K.font(8) })
        b:setText2(asc(it.se .. "   " .. it.k .. "   " .. A.InboxAge(now, it.t) .. "  "), { halign = "right", y = -9, color = TOK.dim, fontsize = K.font(7) })
        local i = it.i
        r[1].handlers.onClick = act(function() ui.sel = i; A.InboxAct("read", i) end)
    end
    if (tonumber(st.dropped) or 0) > 0 then
        local r = lt:addRow(false, {})
        r[1]:setColSpan(6):createText(asc("  " .. st.dropped .. " unread report" .. (st.dropped == 1 and " was" or "s were") .. " removed when the inbox was full."),
            { color = TOK.bad, wordwrap = true, fontsize = K.font(7) })
    end
    local ft = lt:addRow(true, {})
    local anyUnread = st.ready and (A.InboxUnreadIn and A.InboxUnreadIn(st) or 0) > 0
    local anyRead = false
    if st.ready then for _, it in pairs(st.items) do if it.u ~= 1 then anyRead = true; break end end end
    ft[1]:setColSpan(3):createButton({ active = anyUnread, bgColor = TOK.btn }):setText("MARK ALL READ", { halign = "center", color = TOK.value, fontsize = K.font(7) })
    ft[1].handlers.onClick = act(function() A.InboxAct("allread") end)
    ft[4]:setColSpan(3):createButton({ active = anyRead, bgColor = TOK.btn }):setText("DELETE READ", { halign = "center", color = TOK.value, fontsize = K.font(7) })
    ft[4].handlers.onClick = act(function()
        A.InboxAct("delread")
        if ui.sel and not st.items[ui.sel] then ui.sel = nil end
    end)
    if hub.keepScroll then hub.keepScroll("inbox|" .. tostring(ui.filter), lt) end

    -- ============================================================ RIGHT: the report
    local rt = frame:addTable(4, { tabOrder = K.nextTab(), x = rx, y = y, width = rw, maxVisibleHeight = h, backgroundID = "solid", backgroundColor = TOK.panel })
    for i = 1, 3 do rt:setColWidthPercent(i, 25) end
    local it = ui.sel and st.items and st.items[ui.sel] or nil
    if not it then
        local r = rt:addRow(false, { bgColor = TOK.header })
        r[1]:setColSpan(4):createText("  THE REPORT", { color = TOK.heading, fontsize = K.font(11) })
        local p = rt:addRow(false, {})
        p[1]:setColSpan(4):createText("  Pick a report to read it.", { color = TOK.label })
        return
    end
    local r = rt:addRow(false, { bgColor = TOK.header })
    r[1]:setColSpan(4):createText(asc("  " .. it.ti), { color = TOK.heading, fontsize = K.font(11), wordwrap = true })
    local m = rt:addRow(false, {})
    m[1]:setColSpan(4):createText(asc("  " .. (it.h == 1 and "URGENT - " or "") .. it.k .. " - " .. A.InboxAge(now, it.t)),
        { color = it.h == 1 and TOK.bad or TOK.label, fontsize = K.font(7) })
    local f = rt:addRow(false, {})
    f[1]:createText("  FROM", { color = TOK.label, fontsize = K.font(8) })
    f[2]:setColSpan(3):createText(asc(it.se ~= "" and it.se or "-"), { color = TOK.value, wordwrap = true, fontsize = K.font(8) })
    local tgt = target(it.a)
    if it.a then
        local o = rt:addRow(false, {})
        o[1]:createText("  ABOUT", { color = TOK.label, fontsize = K.font(8) })
        o[2]:setColSpan(3):createText(asc(tgt and tgt.name or "No longer on the map"), { color = tgt and TOK.value or TOK.dim, wordwrap = true, fontsize = K.font(8) })
    end
    local body = rt:addRow(false, {})
    body[1]:setColSpan(4):createText(asc(it.b), { color = TOK.value, wordwrap = true, x = SX(10), fontsize = K.font(9) })   -- 818: was the tiny default
    local hail = A.InboxHailFor(it, tgt)
    local busy = hub.overComm == true
    local br = rt:addRow(true, {})
    br[1]:createButton({ active = hail ~= nil and not busy and ((hail and hail.how == "station" and A.StationHail ~= nil) or (hail and hail.how == "officer" and A.CorpsHail ~= nil)), bgColor = TOK.btn })
        :setText(asc(K.clip and K.clip(hail and hail.label or "HAIL", 24) or (hail and hail.label or "HAIL")), { halign = "center", color = TOK.accent, fontsize = K.font(7) })
    br[1].handlers.onClick = act(function()
        if hail.how == "station" then A.StationHail(tgt.code, it.se) else A.CorpsHail(it.s, it.se) end
    end)
    br[2]:createButton({ active = tgt ~= nil and not busy, bgColor = TOK.btn }):setText("SHOW ON MAP", { halign = "center", color = TOK.accent, fontsize = K.font(7) })
    br[2].handlers.onClick = function() if tgt then showOnMap(tgt.id) end end
    br[3]:createButton({ active = true, bgColor = TOK.btn }):setText("MARK UNREAD", { halign = "center", color = TOK.value, fontsize = K.font(7) })
    br[3].handlers.onClick = act(function() A.InboxAct("unread", it.i); ui.sel = nil end)
    br[4]:createButton({ active = true, bgColor = TOK.btn }):setText("DELETE", { halign = "center", color = TOK.bad, fontsize = K.font(7) })
    br[4].handlers.onClick = act(function() A.InboxAct("delete", it.i); ui.sel = nil end)
    if hub.keepScroll then hub.keepScroll("inbox_right", rt) end
end

local function register()
    local hub = rawget(_G, "AIC_Hub_Menu")
    if not (hub and hub.extraTabs) then return false end
    hub.extraTabs.INBOX = draw
    return true
end
if not register() and RegisterEvent then
    RegisterEvent("AIChat.poll", function() if not AI_Influence._inboxTabOn then AI_Influence._inboxTabOn = register() end end)
end

log("aic_inbox_boardui.lua loaded")
