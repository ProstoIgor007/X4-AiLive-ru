-- aic_power_boardui.lua - UI-23 THE POWER BOARD, drawn (the approved "AiLive UI - Every Screen" canvas, Power board).
-- Under the POWER sub-view strip (aic_account.lua A.AcctStrip: OVERVIEW / YOUR ACCOUNT / REQUESTS), the OVERVIEW is drawn as
-- the board, in X4's own widgets, the CORPS method (aic_dossier_boardui.lua, aic_intel_boardui.lua):
--   left    HOW YOU MEASURE UP (you, then every realm you have met, in public bands with a bar each; the business you have there)
--   right   YOUR STATIONS - THEIR BOOKS / TRADE BY CAUSE (last 24 h) / ASSOCIATIONS (CALL TO ARMS, COUNSEL PEACE, RELEASE:
--           aic_power.lua's own requests, the release behind its CONFIRM)
-- Every fact comes from aic_power_board.lua (pure, powerboardgate). Four tables: with the hub's two and the strip that is seven,
-- under the engine's 21. ASCII only in every literal. SETTINGS > OTHER > INTERFACE "Power screen": BOARD (this) / CLASSIC
-- (aic_power.lua's four columns).

AI_Influence = AI_Influence or {}

local ffi = require("ffi")
local CF = ffi.C
pcall(function() ffi.cdef[[ uint32_t GetNumAllFactionShips(const char* factionid); ]] end)
pcall(function() ffi.cdef[[ uint32_t GetAllFactionShips(UniverseID* result, uint32_t resultlen, const char* factionid); ]] end)
pcall(function() ffi.cdef[[ bool IsComponentClass(UniverseID componentid, const char* classname); ]] end)
pcall(function() ffi.cdef[[ const char* GetObjectIDCode(UniverseID objectid); ]] end)
pcall(function() ffi.cdef[[ int64_t GetSupplyBudget(UniverseID containerid); ]] end)
pcall(function() ffi.cdef[[ int64_t GetTradeWareBudget(UniverseID containerid); ]] end)

local function log(m) if DebugError then DebugError("[AICHAT][PWRB] " .. tostring(m)) end end

local ui = AI_Influence._pwrbUI or { readAt = -1e9, you = nil, stations = nil }
AI_Influence._pwrbUI = ui

local C = {
    cyan = { r = 79, g = 195, b = 255, a = 100 }, amber = { r = 245, g = 165, b = 36, a = 100 }, red = { r = 226, g = 96, b = 76, a = 100 },
    green = { r = 61, g = 220, b = 132, a = 100 }, grey = { r = 143, g = 182, b = 216, a = 100 }, panel = { r = 7, g = 17, b = 29, a = 100 },
    card = { r = 10, g = 26, b = 43, a = 100 }, head = { r = 13, g = 63, b = 104, a = 100 }, track = { r = 14, g = 34, b = 54, a = 100 },
    sel = { r = 26, g = 122, b = 194, a = 100 }, value = { r = 226, g = 240, b = 253, a = 100 }, youbg = { r = 10, g = 28, b = 20, a = 100 },
    label = { r = 143, g = 182, b = 216, a = 100 }, soft = { r = 207, g = 230, b = 251, a = 100 }, clear = { r = 0, g = 0, b = 0, a = 0 },
}
local TONE = { good = C.green, accent = C.cyan, bad = C.red, dim = C.grey, warn = C.amber, label = C.label, value = C.value }

local function realNow() local ok, t = pcall(function() return GetCurRealTime and GetCurRealTime() end); return (ok and tonumber(t)) or 0 end

-- ---------------------------------------------------------------- the engine, read live (vanilla menu_playerinfo.lua's reads)
-- your money and your warships: the census's own measure for every realm (M/L/XL ships whose purpose is to fight)
local function readYou()
    local A = AI_Influence
    if A.PwrbReadYou then local ok, y = pcall(A.PwrbReadYou); return ok and y or nil end
    local you = {}
    pcall(function() you.money = GetPlayerMoney() end)
    pcall(function()
        local n = CF.GetNumAllFactionShips("player")
        local buf = ffi.new("UniverseID[?]", n)
        n = CF.GetAllFactionShips(buf, n, "player")
        local war = 0
        for i = 0, n - 1 do
            local id = ConvertStringTo64Bit(tostring(buf[i]))
            if CF.IsComponentClass(id, "ship_m") or CF.IsComponentClass(id, "ship_l") or CF.IsComponentClass(id, "ship_xl") then
                if GetComponentData(id, "primarypurpose") == "fight" then war = war + 1 end
            end
        end
        you.war = war
    end)
    return you
end
AI_Influence.PowerReadYou = AI_Influence.PowerReadYou or readYou   -- SIMPLE-UI-1: TODAY's fleet line reads the same count
-- each station's own account against the budget it asks for, and its manager
local function readStations()
    local A = AI_Influence
    if A.PwrbReadStations then local ok, l = pcall(A.PwrbReadStations); return ok and l or nil end
    local list = {}
    local ok = pcall(function()
        for _, st in ipairs(GetContainedStationsByOwner("player", nil, true) or {}) do
            local name, sector, money, need, mgr = GetComponentData(st, "name", "sector", "money", "productionmoney", "tradenpc")
            local e = { name = name, sector = sector, money = money, need = need }
            -- vanilla's estimated budget (menu_playerinfo.lua): production + supply + trade wares
            pcall(function()
                local id64 = ConvertIDTo64Bit(st)
                e.code = ffi.string(CF.GetObjectIDCode(id64))
                e.need = (tonumber(need) or 0) + tonumber(CF.GetSupplyBudget(id64)) / 100 + tonumber(CF.GetTradeWareBudget(id64)) / 100
            end)
            if mgr then pcall(function() e.mgr = GetComponentData(mgr, "name") end) end
            list[#list + 1] = e
        end
    end)
    return ok and list or nil
end
AI_Influence.PowerBoardReadStations = readStations   -- UI-25 CORPS > OFFICES lists the same managers

local function draw(frame, x, y, w, h)
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local Helper = rawget(_G, "Helper")
    local A = AI_Influence
    local SX, SY = Helper.scaleX, Helper.scaleY
    local asc = K.ascii or function(t) return tostring(t) end
    local function act(fn) return function() local ok, e = pcall(fn); if not ok then log("action failed: " .. tostring(e)) end; hub.refresh() end end
    local function tbl(cols, props)
        props.tabOrder = K.nextTab()
        props.highlightMode = props.highlightMode or "off"
        props.backgroundID, props.backgroundColor = "solid", props.backgroundColor or C.panel
        return frame:addTable(cols, props)
    end
    local function head(t, cols, title, right)
        local r = t:addRow(true, { bgColor = C.head })
        r[1]:setColSpan(right and (cols - 1) or cols):createText("  " .. title, { color = C.soft, fontsize = K.font(9) })
        if right then r[cols]:createText(asc(right), { color = C.label, fontsize = K.font(7), halign = "right" }) end
    end
    local function line(t, cols, text, col, fs)
        local r = t:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(cols):createText(asc(text), { color = col or C.label, fontsize = fs or K.font(8), wordwrap = true })
        return r
    end
    local function bar(cell, pct, col, width)
        local _Cm = rawget(_G, "Color")
        cell:createStatusBar({ current = pct, start = pct, max = 100, valueColor = col, markerColor = _Cm and _Cm["statusbar_marker_hidden"],
                               cellBGColor = C.track, width = math.max(1, math.floor(width)), height = SY(5), scaling = false })
    end

    -- the POWER sub-view strip first: YOUR ACCOUNT and REQUESTS keep their own pages
    if A.AcctStrip then local ok, dy, done = pcall(A.AcctStrip, frame, x, y, w, h); if ok and done then return end; if ok and tonumber(dy) then y, h = y + dy, h - dy end end

    -- ---------------------------------------------------------------- the stores (read, never waited on)
    local now = (GetCurTime and GetCurTime()) or 0
    if A._power and A.POWER and now - (A._power.asked or -1000) > A.POWER.ASK_S then   -- aic_power.lua's census, as the classic tab asks it
        A._power.asked = now
        pcall(function() AddUITriggeredEvent("ai_influence", "power_census") end)   -- GEMINI UI-EVENT-2ARG-1 (#200)
    end
    if A.ServiceHydrate then pcall(A.ServiceHydrate) end
    if A.LedgerHydrate then pcall(A.LedgerHydrate) end
    if realNow() - (tonumber(ui.readAt) or -1e9) > 10 then
        ui.readAt = realNow()
        ui.you, ui.stations = readYou(), readStations()
    end
    local cen = A._power and A._power.cen
    local released = A._power and A._power.released or {}
    local you = nil
    if type(ui.you) == "table" then you = { money = ui.you.money, war = ui.you.war, sec = cen and cen.sec, stn = cen and cen.stn } end
    -- live #1107b396: after a load the live census (A._strat) is empty for up to ten minutes; Codex's A.PowerRealmCensus (397 window)
    -- keeps the last recorded comparison - the board shows it, said to be the last census, until a fresh one comes in
    local strat, restoredAsOf = A._strat, nil
    if not (type(strat) == "table" and next(strat) ~= nil) and A.PowerRealmCensus then
        local okR, v = pcall(A.PowerRealmCensus)
        if okR and type(v) == "table" and type(v.rows) == "table" and next(v.rows) ~= nil then strat, restoredAsOf = v.rows, tonumber(v.asOf) or 0 end
    end
    local function nameOf(id, nm)
        local pic = strat and strat[id]
        nm = nm or (type(pic) == "table" and pic.name) or nil
        if A.FacDisplay then local ok, n = pcall(A.FacDisplay, nm, id, "an unknown realm"); if ok and n then return n end end
        return (nm and nm ~= "") and nm or "an unknown realm"
    end
    local known = (type(IsFactionKnown) == "function") and function(id) local ok, k = pcall(IsFactionKnown, id); return ok and k == true end
        or (A.PwrbKnown or function() return false end)
    local ledger = A._ledger and A._ledger.rows or {}
    local bizCtx = { vas = cen and cen.vas, released = released, st = A._stratSt, svc = A._service and A._service.fac,
                     deals = A._warDeals, supply = A._supply and A._supply.list, ledger = ledger }
    local function bizOf(fac, pic, band)
        bizCtx.band = band
        return A.PowerBoardBusiness(fac, nameOf(fac, pic and pic.name), bizCtx)
    end
    local realms, unmet = A.PowerBoardRealms(strat, known, you, bizOf, A.PowerBand, nameOf, A.TreasuryIncome)
    local stations = A.PowerBoardStations(ui.stations)
    local av = (A.AcctView and A.AcctState) and A.AcctView(A.AcctState()) or { causes = {} }
    local trade = A.PowerBoardTrade(av.causes, ledger, A.LedgerCause and function(r) return A.LedgerCause(r.why, r.tag) end,
        A.AcctDetail, A.LedgerRowT, (A.LedgerNow and A.LedgerNow()) or now, A.ACCT and A.ACCT.DAY)
    local reqOf = A.AssocSuzReq and function(fac) local ok, r = pcall(A.AssocSuzReq, A._stratSt, fac, now); return ok and r or nil end
    local assoc = A.PowerBoardAssoc(cen, A._stratSt, released, nameOf, A.TributeTermsText, reqOf)

    local gap = SX(12)
    local rw = math.floor(w * 0.30)
    local lw = w - rw - gap
    local rx = x + lw + gap

    -- ================================================================ LEFT: HOW YOU MEASURE UP
    local mt = tbl(6, { x = x, y = y, width = lw, maxVisibleHeight = h })
    local P = { 20, 11, 11, 11, 11 }
    for i, p in ipairs(P) do mt:setColWidthPercent(i, p) end
    head(mt, 6, "HOW YOU MEASURE UP")   -- SHOW-DONT-TELL-1 (508)
    local hr = mt:addRow(false, { bgColor = C.clear })
    for i, t in ipairs({ "  REALM", "TERRITORY", "STATIONS", "ECONOMY", "WARSHIPS", "YOUR BUSINESS THERE" }) do
        hr[i]:createText(t, { color = C.label, fontsize = K.font(7) })
    end
    local censused = type(strat) == "table" and next(strat) ~= nil
    -- live 236: the census cue (ai_influence_galaxynews.xml Strat_picture) runs every 10min - the board says so, not "every few minutes"
    if not censused then line(mt, 6, "  The census of the realms comes in every ten minutes of play - the first since the load is on its way.", C.label)
    elseif restoredAsOf then
        local clock = (A.GameSeconds and tonumber(A.GameSeconds())) or now   -- the census stamps observedAt on A.GameSeconds
        local agoS = math.max(0, clock - restoredAsOf)
        local ago = (A.TimeAgo and A.TimeAgo(agoS / 3600)) or (math.floor(agoS / 60) .. " min ago")   -- DEC-111 A.TimeAgo takes hours
        if ago == "" then ago = "earlier" end
        line(mt, 6, "  From the last census (" .. tostring(ago) .. ").", C.label)   -- SHOW-DONT-TELL-1 (513)
    end
    local cellW = math.floor(lw * 0.11) - SX(10)
    for _, r in ipairs(realms) do
        local bg = r.you and C.youbg or C.card
        local a = mt:addRow(true, { bgColor = bg })
        a[1]:createText(asc("  " .. r.name), { color = TONE[r.col] or C.value, fontsize = K.font(8) })
        for i, c in ipairs(r.cells) do
            a[i + 1]:createText(asc(c.t), { color = c.exact and C.value or ((c.lvl == nil) and C.grey or C.soft), fontsize = K.font(7) })
        end
        local words = {}
        for _, b in ipairs(r.biz or {}) do words[#words + 1] = b.t end
        local bcol = (r.biz and r.biz[1]) and (TONE[r.biz[1].col] or C.label) or C.label
        a[6]:createText(asc(table.concat(words, ", ")), { color = bcol, fontsize = K.font(7), wordwrap = true })
        local b = mt:addRow(false, { bgColor = bg })
        b[1]:createText("", {})
        for i, c in ipairs(r.cells) do
            if c.lvl ~= nil then bar(b[i + 1], c.lvl * 25, r.you and C.green or C.cyan, cellW) else b[i + 1]:createText("", {}) end
        end
        b[6]:createText("", {})
    end
    if unmet > 0 then line(mt, 6, "  " .. unmet .. ((unmet == 1) and " realm you have not met is" or " realms you have not met are") .. " not shown.", C.label, K.font(7)) end
    if hub.keepScroll then hub.keepScroll("pwrb_realms", mt) end

    -- ================================================================ RIGHT: YOUR STATIONS / TRADE BY CAUSE / ASSOCIATIONS
    local hS = math.floor(h * 0.32)
    local hT = math.floor(h * 0.30)
    local hA = h - hS - hT - gap * 2

    local st = tbl(3, { x = rx, y = y, width = rw, maxVisibleHeight = hS })
    st:setColWidthPercent(1, 52); st:setColWidthPercent(2, 24)   -- the last column is left to the table (reserveScrollBar, #519)
    head(st, 3, "YOUR STATIONS - THEIR BOOKS")
    if ui.stations == nil then line(st, 3, "  Reading your stations - a moment.", C.label)
    elseif #stations == 0 then line(st, 3, "  You own no stations.", C.label)
    else
        local sh = st:addRow(false, { bgColor = C.clear })
        sh[1]:createText("  STATION", { color = C.label, fontsize = K.font(7) })
        sh[2]:createText("ACCOUNT", { color = C.label, fontsize = K.font(7), halign = "right" })
        sh[3]:createText("BUDGET", { color = C.label, fontsize = K.font(7), halign = "right" })
    end
    for _, s in ipairs(stations) do
        local r = st:addRow(true, { bgColor = C.card })
        r[1]:createText(asc("  " .. s.name .. ((s.code ~= "") and (" (" .. s.code .. ")") or "")), { color = C.value, fontsize = K.font(8) })
        r[2]:createText(asc(s.funds), { color = TONE[s.col] or C.value, fontsize = K.font(7), halign = "right" })
        r[3]:createText(asc(s.need), { color = C.label, fontsize = K.font(7), halign = "right" })
        line(st, 3, "    " .. s.mgr .. ((s.sector ~= "") and (", " .. s.sector) or ""), C.label, K.font(7))
        line(st, 3, "    " .. s.note, TONE[s.col] or C.label, K.font(7))
    end
    if hub.keepScroll then hub.keepScroll("pwrb_stations", st) end

    local tt = tbl(2, { x = rx, y = y + hS + gap, width = rw, maxVisibleHeight = hT })
    tt:setColWidthPercent(1, 70)
    head(tt, 2, "TRADE BY CAUSE", "last 24 h")
    if #trade == 0 then line(tt, 2, "  No money moved through your dealings in the last 24 hours.", C.label) end
    for _, e in ipairs(trade) do
        local r = tt:addRow(true, { bgColor = C.card })
        r[1]:createText(asc("  " .. e.title .. " (" .. e.n .. ")"), { color = C.value, fontsize = K.font(8) })
        r[2]:createText(asc(e.amt), { color = (e.d > 0) and C.green or C.red, fontsize = K.font(8), halign = "right" })
        if e.what then line(tt, 2, "    last: " .. e.what, C.label, K.font(7)) end
    end
    if av.partial then line(tt, 2, "  Older entries are still being read; the sums may grow.", C.grey, K.font(7)) end
    if hub.keepScroll then hub.keepScroll("pwrb_trade", tt) end

    local at = tbl(3, { x = rx, y = y + hS + hT + gap * 2, width = rw, maxVisibleHeight = hA })
    head(at, 3, "ASSOCIATIONS")
    if #assoc == 0 then line(at, 3, "  No oath binds you or any realm to you, and nothing is on the table.", C.label) end
    for _, o in ipairs(assoc) do
        local r = at:addRow(true, { bgColor = C.card })
        r[1]:setColSpan(2):createText(asc("  " .. o.who), { color = C.value, fontsize = K.font(8) })
        r[3]:createText(asc(o.state), { color = TONE[o.col] or C.label, fontsize = K.font(7), halign = "right" })
        line(at, 3, "    " .. o.what, C.label, K.font(7))
        if o.last then line(at, 3, "    " .. o.last, C.grey, K.font(7)) end
        if (o.asks and #o.asks > 0) or o.release then
            local br = at:addRow(true, { bgColor = C.clear })
            local col = 1
            for _, kind in ipairs(o.asks or {}) do
                -- #815 a request is not destructive: one press asks their council
                br[col]:createButton({ active = A.AssocSuzerainRequest ~= nil, bgColor = C.head, highlightColor = C.sel })
                    :setText((kind == "call") and "CALL TO ARMS" or "COUNSEL PEACE", { halign = "center", fontsize = K.font(7) })
                br[col].handlers.onClick = act(function() A.AssocSuzerainRequest(o.fac, kind) end)
                col = col + 1
            end
            for c = col, o.release and 2 or 3 do br[c]:createText("", {}) end
            if o.release then
                -- #794 releasing a realm from its oath is your own act, behind CONFIRM (aic_power.lua's two presses)
                local pend = A._power and A._power.pend
                local arm = pend and pend.v == o.fac
                br[3]:createButton({ active = true, bgColor = arm and C.red or C.head, highlightColor = C.sel })
                    :setText(arm and "CONFIRM RELEASE" or "RELEASE", { halign = "center", fontsize = K.font(7) })
                br[3].handlers.onClick = act(function()
                    if arm then
                        A._power.pend = nil
                        AddUITriggeredEvent("ai_influence", "pol_release", { v = o.fac, mode = "peaceful" })
                        log("RELEASE " .. tostring(o.fac) .. " from the oath - the commander's own act")
                        A._power.released = A._power.released or {}
                        A._power.released[o.fac] = true
                        A._power.asked = -1000
                    else
                        A._power.pend = { v = o.fac }
                    end
                end)
            end
        end
    end
    if hub.keepScroll then hub.keepScroll("pwrb_assoc", at) end
end

AI_Influence.PowerBoardDraw = draw
if AIC_Hub_Menu then
    AIC_Hub_Menu.extraTabs = AIC_Hub_Menu.extraTabs or {}
    AIC_Hub_Menu.extraTabs.POWERBOARD = draw
    log("POWER board registered")
else
    log("POWER board NOT registered - the hub is not loaded")
end
log("aic_power_boardui.lua loaded")
