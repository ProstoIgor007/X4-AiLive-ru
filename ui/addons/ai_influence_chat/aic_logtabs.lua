-- aic_logtabs.lua - LOGTABS-1 (Ken 2026-12-09, #211): AiLive's own tabs in X4's Logbook. X4's Messages inbox cannot be cleared, so
-- with SETTINGS > OTHER > COMMS "AiLive reports go to" = AILIVE TABS the reports live in AiLive's store (aic_inbox.lua) and are read
-- here, sorted by what they are about: GOVERNMENT, MILITARY, NEWS, ECONOMY, PERSONNEL - cleared a tab at a time.
--
-- HOW: the Logbook is vanilla menu_playerinfo.lua. Vanilla calls menu.createLogbookHeader and menu.createLogbook through its menu
-- table, so both are wrapped (the aic_remotecomm.lua pattern): the header gains ONE "AILIVE" button in its empty right-hand column,
-- and only while an AiLive tab is selected does createLogbook draw AiLive's view. Every vanilla tab, its Clear and the ticker run
-- the original functions untouched. With the setting on LOGBOOK or MESSAGES there is no button and vanilla is exactly as before.
-- An engine logbook category cannot be added (write_to_logbook / GetLogbook take X4's own list), hence AiLive's own store.
-- Its own file: aic_uix.lua is far past the editor limit. ASCII only in every literal.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][LOGTABS] " .. tostring(m)) end end
local function s(v) return v == nil and "" or tostring(v) end

-- ---- pure: the tabs and what a report is about ------------------------------------------------------------------------------
A.LOGTABS = {
    { id = "aic_all",  key = "all",  label = "ALL" },
    { id = "aic_gov",  key = "gov",  label = "GOVERNMENT" },
    { id = "aic_mil",  key = "mil",  label = "MILITARY" },
    { id = "aic_news", key = "news", label = "NEWS" },
    { id = "aic_econ", key = "econ", label = "ECONOMY" },
    { id = "aic_pers", key = "pers", label = "PERSONNEL" },
}
A.LOGTABS_PAGE = 50
-- first match wins, in this order: a news wire about a war is news, a governor's request is government, a fleet's order is military
local WORDS = {
    { "news", { "GNN", "WIRE", "NEWS", "BULLETIN", "BROADCAST", "HEADLINE" } },
    { "gov",  { "GOVERNOR", "COUNCIL", "MINISTRY", "MINISTER", "ULTIMATUM", "TREATY", "DECREE", "SENATE", "REALM", "DIPLOMA", "ENVOY",
                "ALLIANCE", "COALITION", "PACT", "EMBASSY", "SANCTION", "CHANCELLOR", "TRIBUTE", "VASSAL", "CEASEFIRE",
                "PEACE", "AMBASSADOR", "DECLARATION" } },
    { "pers", { "PROMOT", "APPOINT", "BOARD", "HONOUR", "HONOR", "MEDAL", "CAREER", "TRIAL", "COURT", "RECRUIT", "DEFECT",
                "OBITUARY", "RETIRE", "PERSONNEL", "CORPS", "COMMENDATION", "DISCIPLIN" } },
    { "econ", { "TRADE", "CONTRACT", "PAYMENT", "CREDITS", "MARKET", "SUPPLY", "CARGO", "WHARF", "SHIPYARD", "CHARTER", "TAX",
                "PRICE", "PROFIT", "SHORTAGE", "PRODUCTION", "MINING", "PROSPECT", "INVOICE", "RECEIPT", "FREIGHT" } },
    { "mil",  { "CONTACT", "LOSS", "LOST", "FLEET", "ADMIRAL", "ORDER", "ENGAGE", "DISTRESS", "TASK", "WITHDR", "ESCORT", "PATROL",
                "COMBAT", "ATTACK", "SITREP", "TASKREP", "MISSION", "FLASHPOINT", "STAND", "CAPTAIN", "COMMANDER", "SQUADRON",
                "WING", "BATTLE", "HOSTILE", "DEFEN", "STRIKE", "OFFENSIVE", "SIEGE", "BLOCKADE", "PIRATE", "XENON", "KHAAK" } },
}
local KEYS = { gov = true, mil = true, news = true, econ = true, pers = true }
-- -> "gov" | "mil" | "news" | "econ" | "pers" | "" (only under ALL). An explicit tab the sender gave (wire v2: it.lt) wins.
function A.LogTabOf(it)
    if type(it) ~= "table" then return "" end
    if KEYS[s(it.lt)] then return s(it.lt) end
    -- the title decides; the sender only when the title says nothing ("Report from Admiral X" is the title's word, a realm's name
    -- inside a title - "Antigone Republic" - is no word of any tab)
    for _, text in ipairs({ s(it.ti), s(it.se) }) do
        local u = " " .. string.upper(text) .. " "
        for _, g in ipairs(WORDS) do
            for _, w in ipairs(g[2]) do if u:find("%f[%w]" .. w) then return g[1] end end
        end
    end
    return ""
end
function A.LogTabById(id)
    for _, t in ipairs(A.LOGTABS) do if t.id == id then return t end end
    return nil
end
-- newest first: the reports a tab shows, filtered by a search text (title, sender or text, case ignored)
function A.LogTabList(items, key, search)
    local l, q = {}, string.lower(s(search))
    for _, it in pairs(items or {}) do
        if key == "all" or A.LogTabOf(it) == key then
            if q == "" or string.lower(s(it.ti) .. " " .. s(it.se) .. " " .. s(it.b)):find(q, 1, true) then l[#l + 1] = it end
        end
    end
    table.sort(l, function(a, b) return (tonumber(a.i) or 0) > (tonumber(b.i) or 0) end)
    return l
end
function A.LogTabUnread(items, key)
    local n = 0
    for _, it in pairs(items or {}) do if it.u == 1 and (key == "all" or A.LogTabOf(it) == key) then n = n + 1 end end
    return n
end

-- ---- the gate: the setting decides whether the Logbook shows AiLive's tabs -------------------------------------------------
function A.LogTabsOn()
    local v = A.TuneGet and A.TuneGet("o_reportLog") or nil
    return tonumber(v) == 3
end

-- ---- drawing ---------------------------------------------------------------------------------------------------------------
local function items() return (A._inbox and A._inbox.items) or {} end
local function now() return (A.GameSeconds and A.GameSeconds()) or 0 end
local function ago(t) return A.InboxAge and string.lower(A.InboxAge(now(), t)) or "" end
local function mapTarget(a)
    if not a or a == "" then return nil end
    local ok, r = pcall(function()
        local id = ConvertStringTo64Bit(tostring(a))
        if IsValidComponent and not IsValidComponent(id) then return nil end
        return id
    end)
    return ok and r or nil
end

-- the AILIVE button in the vanilla header's empty right-hand column (row 2 = the category icons)
function A.LogTabsHeaderButton(menu, titletable)
    local row = titletable.rows and titletable.rows[2]
    local col = tonumber(titletable.numcolumns) or 0
    if not row or col < 2 or row[col] == nil then return end
    local sel = s(menu.logbookData and menu.logbookData.category):sub(1, 4) == "aic_"
    local unread = A.LogTabUnread(items(), "all")
    local label = "AILIVE" .. (unread > 0 and (" (" .. unread .. ")") or "")
    row[col]:createButton({ height = menu.sideBarWidth, scaling = false, mouseOverText = "AiLive reports - government, military, news, economy, personnel",
        bgColor = sel and Color["row_background_selected"] or Color["row_title_background"] })
        :setText(label, { halign = "center", font = Helper.standardFontBold })
    row[col].handlers.onClick = function()
        menu._aicLogClear = nil
        return menu.buttonLogbookCategory("AiLive - All", (menu._aicLogLast or "aic_all"), col)
    end
end

function A.LogTabsDraw(menu, frame, tp)
    local data = menu.logbookData
    local tab = A.LogTabById(s(data.category)) or A.LOGTABS[1]
    menu._aicLogLast = tab.id
    local titletable = menu.createLogbookHeader(frame, tp)
    local all = items()

    -- the AiLive sub-tabs
    local subtable = frame:addTable(#A.LOGTABS, { tabOrder = 3, width = tp.width, x = tp.x, y = titletable.properties.y + titletable:getFullHeight() + Helper.borderSize })
    local srow = subtable:addRow(true, { fixed = true })
    for i, t in ipairs(A.LOGTABS) do
        local n = #A.LogTabList(all, t.key, "")
        local un = A.LogTabUnread(all, t.key)
        srow[i]:createButton({ bgColor = (t.id == tab.id) and Color["row_background_selected"] or Color["row_title_background"], scaling = false,
            height = Helper.scaleY(Helper.subHeaderHeight), mouseOverText = n .. " reports, " .. un .. " unread" })
            :setText(t.label .. (n > 0 and (" " .. n) or ""), { halign = "center", font = (un > 0) and Helper.standardFontBold or Helper.standardFont })
        srow[i].handlers.onClick = function()
            menu._aicLogClear = nil
            menu.logbookData.searchtext = ""
            return menu.buttonLogbookCategory("AiLive - " .. t.label, t.id, nil)
        end
    end

    -- the reports
    local list = A.LogTabList(all, tab.key, data.searchtext)
    local page = A.LOGTABS_PAGE
    local numPages = math.max(1, math.ceil(#list / page))
    data.curPage = math.max(1, math.min(tonumber(data.curPage) or 1, numPages))
    data.numPages = numPages
    local y0 = subtable.properties.y + subtable:getFullHeight() + 2 * Helper.borderSize
    local buttonsize = Helper.scaleY(Helper.standardTextHeight)
    local infotable = frame:addTable(10, { tabOrder = 1, width = tp.width, x = tp.x, y = y0, maxVisibleHeight = tp.height - (y0 - tp.y) })
    infotable:setColWidth(1, tp.width / 3, false)
    for c = 4, 7 do infotable:setColWidth(c, buttonsize, false) end
    infotable:setColWidth(8, tp.width / 3 - 4 * (buttonsize + Helper.borderSize), false)
    infotable:setColWidth(9, buttonsize, false)
    infotable:setColWidth(10, buttonsize, false)

    local row = infotable:addRow(nil, { fixed = true, bgColor = Color["row_title_background"] })
    row[1]:setColSpan(10):createText("AiLive - " .. tab.label, { font = Helper.titleFont, halign = "center", scaling = false,
        fontsize = Helper.scaleFont(Helper.titleFont, Helper.standardFontSize), height = Helper.scaleY(Helper.subHeaderHeight), titleColor = Color["row_title"] })
    row = infotable:addRow(true, { fixed = true })
    local boxH = math.max(Helper.editboxMinHeight or 0, Helper.scaleY(Helper.subHeaderHeight))   -- vanilla's search-row height
    row[1]:setColSpan(3):createEditBox({ description = "Search", defaultText = "Search...", height = boxH, scaling = false }):setText(s(data.searchtext), { halign = "left", x = Helper.standardTextOffsetx })
    row[1].handlers.onEditBoxDeactivated = function(_, text) if text ~= data.searchtext then data.searchtext = text; data.curPage = 1; menu.noupdate = nil; menu.refreshInfoFrame() end end
    row[4]:createButton({ scaling = false }):setText("X", { halign = "center", font = Helper.standardFontBold })
    row[4].handlers.onClick = function() data.searchtext = ""; menu.refreshInfoFrame() end
    row[5]:createButton({ scaling = false, active = data.curPage > 1 }):setIcon("widget_arrow_skip_left_01", { width = buttonsize, height = buttonsize })
    row[5].handlers.onClick = function() data.curPage = 1; menu.refreshInfoFrame() end
    row[6]:createButton({ scaling = false, active = data.curPage > 1 }):setIcon("widget_arrow_left_01", { width = buttonsize, height = buttonsize })
    row[6].handlers.onClick = function() data.curPage = data.curPage - 1; menu.refreshInfoFrame() end
    row[7]:setColSpan(2):createText(data.curPage .. " / " .. numPages, { halign = "center" })
    row[9]:createButton({ scaling = false, active = data.curPage < numPages }):setIcon("widget_arrow_right_01", { width = buttonsize, height = buttonsize })
    row[9].handlers.onClick = function() data.curPage = data.curPage + 1; menu.refreshInfoFrame() end
    row[10]:createButton({ scaling = false, active = data.curPage < numPages }):setIcon("widget_arrow_skip_right_01", { width = buttonsize, height = buttonsize })
    row[10].handlers.onClick = function() data.curPage = numPages; menu.refreshInfoFrame() end
    infotable:addEmptyRow(Helper.standardTextHeight / 2)

    local first = (data.curPage - 1) * page + 1
    local shown = {}
    if #list == 0 then
        row = infotable:addRow(false, {})
        local msg = (s(data.searchtext) ~= "") and "--- nothing matches the search ---"
            or ((A.InboxReady and not A.InboxReady()) and "--- reading the reports ---" or "--- no reports here ---")
        row[1]:setColSpan(10):createText(msg, { halign = "center" })
    end
    local indent = Helper.scaleY(Helper.standardTextHeight)
    local last = math.min(#list, first + page - 1)
    for k = first, last do
        local it = list[k]
        shown[#shown + 1] = it.i
        local color = (it.u == 1) and Color["text_logbook_highlight"] or Color["text_normal"]
        local tgt = mapTarget(it.a)
        row = infotable:addRow(true, { borderBelow = false })
        row[1]:setColSpan(tgt and 8 or 9):createText(s(it.ti), { font = Helper.standardFontBold, color = color, wordwrap = true })
        if tgt then
            row[9]:createButton({ scaling = false, mouseOverText = "Show on map" }):setIcon("widget_arrow_right_01", { color = Color["text_normal"] })
            row[9].handlers.onClick = function()
                Helper.closeMenuAndOpenNewMenu(menu, "MapMenu", { 0, 0, true, tgt })
                menu.cleanup()
            end
        end
        row[10]:createButton({ scaling = false, mouseOverText = "Delete this report" }):setText("X", { halign = "center", color = Color["text_negative"] })
        row[10].handlers.onClick = function()
            if A.InboxAct then A.InboxAct("delete", it.i) end
            menu.refreshInfoFrame()
        end
        if s(it.se) ~= "" then
            row = infotable:addRow(false, { borderBelow = false })
            row[1]:setColSpan(10):createText("From: " .. s(it.se), { x = indent })
        end
        if s(it.b) ~= "" then
            row = infotable:addRow(false, { borderBelow = false })
            row[1]:setColSpan(10):createText(s(it.b), { x = indent, color = Color["text_normal"], wordwrap = true })   -- only the title marks an unread report
        end
        row = infotable:addRow(false, {})
        row[1]:setColSpan(10):createText(ago(it.t), { x = indent })
        if k ~= last then   -- vanilla's thin line between entries
            row = infotable:addRow(false, { bgColor = Color["row_title"] })
            row[1]:setColSpan(10):createText("", { fontsize = 1, minRowHeight = 1 })
        end
    end
    infotable:setTopRow(menu.settoprow)
    infotable:setSelectedRow(menu.setselectedrow)
    menu.settoprow = nil
    menu.setselectedrow = nil

    -- MARK ALL READ / CLEAR THIS TAB (two clicks: the first arms it, the button says what the second will delete)
    -- While the store is still reading its pages back after a load, the counts are short and a clear would miss the reports not
    -- read yet (they would come back), so both buttons wait: the read is pushed along and the view redraws when it is done.
    local loading = A.InboxLoading and A.InboxLoading()
    if loading then
        menu._aicLogClear = nil
        menu._aicLogWait = true
        if A.InboxEnsureAll then pcall(A.InboxEnsureAll) end
    end
    local buttontable = frame:addTable(2, { tabOrder = 2, borderEnabled = false, width = tp.width, x = tp.x, y = infotable.properties.y })
    row = buttontable:addRow(false, { fixed = true })
    row[1]:setColSpan(2):createText("")
    row = buttontable:addRow(true, { fixed = true, bgColor = Color["row_background_blue"] })
    row[1]:createButton({ active = (not loading) and A.LogTabUnread(all, tab.key) > 0 }):setText("Mark all read", { halign = "center" })
    row[1].handlers.onClick = function()
        for _, it in ipairs(A.LogTabList(all, tab.key, "")) do if it.u == 1 and A.InboxAct then A.InboxAct("read", it.i) end end
        if A.InboxFlush then pcall(A.InboxFlush, true) end
        menu.refreshInfoFrame()
    end
    local armed = (not loading) and menu._aicLogClear == tab.id
    local nTab = #A.LogTabList(all, tab.key, "")
    row[2]:createButton({ active = (not loading) and nTab > 0, bgColor = armed and Color["row_background_selected"] or nil })
        :setText(loading and "Loading reports..." or (armed and ("Delete all " .. nTab .. " reports in " .. tab.label .. "?") or ("Clear " .. tab.label)), { halign = "center" })
    row[2].handlers.onClick = function()
        if A.InboxLoading and A.InboxLoading() then   -- a page came due between the draw and the click: wait for it
            menu._aicLogClear = nil
            menu._aicLogWait = true
            if A.InboxEnsureAll then pcall(A.InboxEnsureAll) end
            menu.refreshInfoFrame()
            return
        end
        if not armed then menu._aicLogClear = tab.id; menu.refreshInfoFrame(); return end
        menu._aicLogClear = nil
        local n = 0
        for _, it in ipairs(A.LogTabList(all, tab.key, "")) do
            if A.InboxDelete and A._inbox and A.InboxDelete(A._inbox, it.i) then n = n + 1 end
        end
        if A.InboxFlush then pcall(A.InboxFlush, true) end
        log("AIC LOGTABS cleared " .. n .. " reports from " .. tab.label)
        menu.refreshInfoFrame()
    end
    local maxVisibleHeight = infotable.properties.maxVisibleHeight - buttontable:getFullHeight() - Helper.frameBorder
    buttontable.properties.y = buttontable.properties.y + math.min(maxVisibleHeight, infotable:getFullHeight())
    infotable.properties.maxVisibleHeight = buttontable.properties.y - infotable.properties.y

    titletable:addConnection(1, 2, true)
    subtable:addConnection(2, 2)
    infotable:addConnection(3, 2)
    buttontable:addConnection(4, 2)

    -- what was on screen is read now (the store keeps it; the count on the AILIVE button drops)
    local marked = 0
    for _, i in ipairs(shown) do
        local it = all[i]
        if it and it.u == 1 and A.InboxSetUnread and A._inbox then A.InboxSetUnread(A._inbox, i, false); marked = marked + 1 end
    end
    if marked > 0 and A.InboxFlush then pcall(A.InboxFlush, false) end
end

-- ---- the hook --------------------------------------------------------------------------------------------------------------
local function patch(menu)
    if type(menu) ~= "table" or menu.name ~= "PlayerInfoMenu" or menu._aicLogTabs then return end
    if type(menu.createLogbookHeader) ~= "function" or type(menu.createLogbook) ~= "function" or type(menu.buttonLogbookCategory) ~= "function" then return end
    menu._aicLogTabs = true
    local origHeader, origBook = menu.createLogbookHeader, menu.createLogbook
    menu.createLogbookHeader = function(frame, tp, ...)
        local t = origHeader(frame, tp, ...)
        if A.LogTabsOn() then
            local ok, err = pcall(A.LogTabsHeaderButton, menu, t)
            if not ok then log("header button failed: " .. tostring(err)) end
        end
        return t
    end
    menu.createLogbook = function(frame, tp, ...)
        local data = menu.logbookData
        if data and s(data.category):sub(1, 4) == "aic_" then
            if A.LogTabsOn() then
                local ok, err = pcall(A.LogTabsDraw, menu, frame, tp)
                if ok then return end
                log("AIC LOGTABS draw failed: " .. tostring(err))
            end
            data.category, data.name, data.curPage = "all", ReadText(1001, 2963), 1   -- setting off, or a failed draw: vanilla's All
        end
        return origBook(frame, tp, ...)
    end
    log("AIC LOGTABS hooked the Logbook")
end

function A.LogTabsEnsure()
    if A._aicLogTabsPatched then return true end
    if type(Menus) ~= "table" then return false end
    for _, m in ipairs(Menus) do
        patch(m)
        if type(m) == "table" and m._aicLogTabs then A._aicLogTabsPatched = true end
    end
    return A._aicLogTabsPatched == true
end
if not A.LogTabsEnsure() then log("PlayerInfoMenu not registered yet - will patch when it registers") end
if Helper and type(Helper.registerMenu) == "function" and not A._aicLogRegWrapped then
    A._aicLogRegWrapped = true
    local origReg = Helper.registerMenu
    Helper.registerMenu = function(m, ...)
        local r = origReg(m, ...)
        pcall(patch, m)
        if type(m) == "table" and m._aicLogTabs then A._aicLogTabsPatched = true end
        return r
    end
end

-- the view waiting on the store's pages redraws once they are all read
function A.LogTabsPoll()
    if type(Menus) ~= "table" then return end
    for _, m in ipairs(Menus) do
        if type(m) == "table" and m._aicLogWait and not (A.InboxLoading and A.InboxLoading()) then
            m._aicLogWait = nil
            if m.shown and m.logbookData and s(m.logbookData.category):sub(1, 4) == "aic_" and type(m.refreshInfoFrame) == "function" then
                pcall(m.refreshInfoFrame)
            end
        end
    end
end
if RegisterEvent and not A._aicLogPollReg then
    A._aicLogPollReg = true
    RegisterEvent("AIChat.poll", function() pcall(A.LogTabsPoll) end)
end

log("aic_logtabs.lua loaded")
