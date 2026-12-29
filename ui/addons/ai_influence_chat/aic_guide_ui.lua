-- aic_guide_ui.lua - ONBOARD-1 GETTING STARTED, drawn (the "AiLive UI - Every Screen" canvas, GettingStarted artboard; Ken
-- 2026-11-12 "use canvas design to make the introduction UI to the mod"). The lists and the tracking are aic_guide.lua's.
--   the strip   YOUR FIRST DAYS n / 9 | THE GUIDE | IN PLAIN WORDS, and the setting's value
--   a list      the nine things to do (ticked, NEXT) or the guide's pages
--   the one     WHAT TO DO + WHY IT MATTERS and SHOW ME, or WHAT IT IS + HOW TO START, OPEN and its settings; THE KEYS under it
--   the words   two columns, A to Z
-- Reached from THE WORLD (GETTING STARTED), from the setup guide's DONE FOR NOW, and once a save by a plain opening of the hub.
-- Three tables at most: with the hub's two, five - under the engine's 21. ASCII only.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][GUIDE] " .. tostring(m)) end end

A._guideUI = A._guideUI or { view = "DAYS", task = nil, page = "talk" }

local C = {
    panel = { r = 7, g = 17, b = 29, a = 100 }, head = { r = 13, g = 63, b = 104, a = 100 }, card = { r = 10, g = 26, b = 43, a = 100 },
    sel = { r = 26, g = 122, b = 194, a = 100 }, value = { r = 226, g = 240, b = 253, a = 100 }, label = { r = 143, g = 182, b = 216, a = 100 },
    soft = { r = 207, g = 230, b = 251, a = 100 }, green = { r = 61, g = 220, b = 132, a = 100 }, amber = { r = 245, g = 165, b = 36, a = 100 },
    blue = { r = 79, g = 195, b = 255, a = 100 }, clear = { r = 0, g = 0, b = 0, a = 0 },
}
A.GUIDE_KEYS = {
    { "CTRL+SHIFT+U", "Open this hub" }, { "CTRL+SHIFT+B", "Hail your target, or answer a call" },
    { "CTRL+SHIFT+J", "The battle tracker" }, { "CTRL+SHIFT+K", "Send a caller away" },
}
local MODE_NAME = { [1] = "FIRST DAYS", [3] = "NOTICES ONLY", [2] = "GUIDE ONLY", [0] = "OFF" }

local function draw(frame, x, y, w, h)
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local Helper = rawget(_G, "Helper")
    local SX, SY = Helper.scaleX, Helper.scaleY
    local asc = K.ascii or function(t) return tostring(t) end
    local U = A._guideUI
    local function act(fn) return function() local ok, e = pcall(fn); if not ok then log("action failed: " .. tostring(e)) end; hub.refresh() end end
    local function tbl(cols, p)
        p.tabOrder, p.highlightMode, p.backgroundID, p.backgroundColor = K.nextTab(), "off", "solid", p.backgroundColor or C.panel
        return frame:addTable(cols, p)
    end
    local function head(t, cols, text, right)
        local r = t:addRow(true, { bgColor = C.head })
        if right then
            r[1]:setColSpan(cols - 1):createText(asc("  " .. text), { color = C.value, fontsize = K.font(8) })
            r[cols]:createText(asc(right), { color = C.soft, fontsize = K.font(8), halign = "right" })
        else
            r[1]:setColSpan(cols):createText(asc("  " .. text), { color = C.value, fontsize = K.font(8) })
        end
    end
    local function line(t, cols, text, col, fs)
        local r = t:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(cols):createText(asc(text), { color = col or C.label, fontsize = fs or K.font(8), wordwrap = true })
    end

    if not A.GuideShown() then   -- OFF: nothing is offered; say where the setting is
        local t = tbl(1, { x = x, y = y, width = math.min(w, SX(900)), maxVisibleHeight = h })
        head(t, 1, "GETTING STARTED")
        line(t, 1, "  Getting started is OFF.", C.value, K.font(9))
        line(t, 1, "  SETTINGS > OTHER > INTERFACE", C.label, K.font(8))
        return
    end
    local tracked = A.GuideTracked()
    if not tracked and U.view == "DAYS" then U.view = "GUIDE" end
    local rows, nDone, nxt = A.GuideRows(A._guide)
    if not U.task then U.task = (nxt and nxt.k) or rows[1].k end

    -- ================================================================ the strip
    local st = tbl(5, { x = x, y = y, width = w, backgroundColor = C.clear })
    st:setColWidthPercent(1, 17); st:setColWidthPercent(2, 11); st:setColWidthPercent(3, 13); st:setColWidthPercent(5, 34)
    local sr = st:addRow(true, { bgColor = C.clear })
    local views = { { "DAYS", "YOUR FIRST DAYS  " .. nDone .. " / " .. #rows }, { "GUIDE", "THE GUIDE" }, { "WORDS", "IN PLAIN WORDS" } }
    for i, v in ipairs(views) do
        local on = (U.view == v[1])
        sr[i]:createButton({ active = (v[1] ~= "DAYS") or tracked, bgColor = on and C.sel or C.head, highlightColor = C.sel }):setText(v[2], { halign = "center", fontsize = K.font(8) })
        sr[i].handlers.onClick = act(function() U.view = v[1] end)
    end
    sr[5]:createText(asc("Getting started: " .. (MODE_NAME[tonumber(A.GUIDE.mode) or 1] or "FIRST DAYS") .. "   SETTINGS > OTHER > INTERFACE"),
        { color = C.label, fontsize = K.font(7), halign = "right" })
    local y2 = y + ((st.getFullHeight and st:getFullHeight()) or K.rowH(1.5)) + SY(8)   -- the strip's real height where the engine gives it
    local h2 = h - (y2 - y)

    -- ================================================================ IN PLAIN WORDS
    if U.view == "WORDS" then
        local words = A.GuideWords(A.DocBoardTerms and A.FIELD_MANUAL and A.DocBoardTerms(A.FIELD_MANUAL.terms) or nil)
        local wt = tbl(4, { x = x, y = y2, width = w, maxVisibleHeight = h2 })
        wt:setColWidthPercent(1, 11); wt:setColWidthPercent(3, 11); wt:setColWidthPercent(2, 39)
        head(wt, 4, "IN PLAIN WORDS", #words .. " words")
        local half = math.ceil(#words / 2)
        for i = 1, half do
            local a, b = words[i], words[i + half]
            local r = wt:addRow(true, { bgColor = C.clear })
            r[1]:createText(asc("  " .. a.k), { color = C.blue, fontsize = K.font(8) })
            r[2]:createText(asc(a.v), { color = C.value, fontsize = K.font(8), wordwrap = true })
            if b then
                r[3]:createText(asc(b.k), { color = C.blue, fontsize = K.font(8) })
                r[4]:createText(asc(b.v), { color = C.value, fontsize = K.font(8), wordwrap = true })
            end
        end
        return
    end

    -- ================================================================ a list, and the one thing picked
    local gap = SX(12)
    local lw = math.floor(w * 0.34)
    local rw = w - lw - gap
    local isDays = (U.view == "DAYS")
    local lt = tbl(3, { x = x, y = y2, width = lw, maxVisibleHeight = h2 })
    lt:setColWidthPercent(1, 9); lt:setColWidthPercent(3, 17)
    local cur
    if isDays then
        head(lt, 3, "YOUR FIRST DAYS", nDone .. " of " .. #rows .. " done")
        for _, t in ipairs(rows) do
            local on = (U.task == t.k)
            local isNext = (nxt and nxt.k == t.k) and true or false
            local r = lt:addRow(true, { bgColor = on and C.card or C.clear })
            r[1]:createText(t.done and "  X" or ("  " .. t.n), { color = t.done and C.green or C.label, fontsize = K.font(8) })
            r[2]:createButton({ active = true, bgColor = on and C.sel or C.head, highlightColor = C.sel }):setText(asc(t.name), { halign = "left", fontsize = K.font(8) })
            r[2].handlers.onClick = act(function() U.task = t.k end)
            r[3]:createText(t.done and "DONE" or (isNext and "NEXT" or ""), { color = t.done and C.green or C.amber, fontsize = K.font(7), halign = "center" })
            if on then cur = { name = t.name, chip = t.done and "DONE" or (isNext and "NEXT" or "TO DO"), chipCol = t.done and C.green or (isNext and C.amber or C.label),
                h1 = "WHAT TO DO", t1 = t.how, h2 = "WHY IT MATTERS", t2 = t.why, tab = t.tab, go = "SHOW ME - " .. tostring(t.tab), space = (t.tab == nil) } end
        end
    else
        head(lt, 3, "THE GUIDE", #A.GUIDE_PAGES .. " pages")
        for _, p in ipairs(A.GUIDE_PAGES) do
            local on = (U.page == p.k)
            local r = lt:addRow(true, { bgColor = on and C.card or C.clear })
            r[1]:setColSpan(2):createButton({ active = true, bgColor = on and C.sel or C.head, highlightColor = C.sel }):setText(asc("  " .. p.name), { halign = "left", fontsize = K.font(8) })
            r[1].handlers.onClick = act(function() U.page = p.k end)
            r[3]:createText(asc(p.tab or ""), { color = C.label, fontsize = K.font(7), halign = "center" })
            if on then cur = { name = p.name, h1 = "WHAT IT IS", t1 = p.what, h2 = "HOW TO START", t2 = p.start, tab = p.tab, go = "OPEN " .. tostring(p.tab), set = p.set } end
        end
    end
    if not cur then return end

    local rt = tbl(3, { x = x + lw + gap, y = y2, width = rw, maxVisibleHeight = h2 })
    rt:setColWidthPercent(1, 24); rt:setColWidthPercent(3, 12)
    local nr = rt:addRow(true, { bgColor = C.card })
    nr[1]:setColSpan(2):createText(asc("  " .. cur.name), { color = C.value, fontsize = K.font(11) })
    nr[3]:createText(asc(cur.chip or ""), { color = cur.chipCol or C.label, fontsize = K.font(8), halign = "right" })
    -- 666 ONBOARD-LETTER-1 (Ken 2026-11-14 = A): the second-in-command's latest letter, under the task it speaks of - their
    -- name and their words, nothing else
    local kept = isDays and A.GuideLetterFor and A.GuideLetterFor(A._guide, U.task) or nil
    if kept then
        head(rt, 3, string.upper(tostring(kept.from)))
        line(rt, 3, "  " .. kept.text, C.value, K.font(9))
    end
    head(rt, 3, cur.h1)
    line(rt, 3, "  " .. cur.t1, C.value, K.font(9))
    head(rt, 3, cur.h2)
    line(rt, 3, "  " .. cur.t2, C.soft, K.font(9))
    local br = rt:addRow(true, { bgColor = C.clear })
    if cur.tab then
        local can = (hub.tabShown == nil) or hub.tabShown(cur.tab)
        br[1]:createButton({ active = can and true or false, bgColor = C.sel, highlightColor = C.head }):setText(asc(cur.go), { halign = "center", fontsize = K.font(8) })
        br[1].handlers.onClick = act(function() if can then hub.tab = cur.tab end end)
        br[2]:setColSpan(2):createText(asc(cur.set and ("  " .. cur.set) or ""), { color = C.label, fontsize = K.font(8) })
    else
        br[1]:setColSpan(3):createText(asc(cur.space and "  DONE OUT IN SPACE" or ("  " .. tostring(cur.set or ""))), { color = C.label, fontsize = K.font(8) })
    end
    head(rt, 3, "THE KEYS")
    for _, k in ipairs(A.GUIDE_KEYS) do
        local r = rt:addRow(true, { bgColor = C.clear })
        r[1]:createText("  " .. k[1], { color = C.blue, fontsize = K.font(8) })
        r[2]:setColSpan(2):createText(k[2], { color = C.soft, fontsize = K.font(8) })
    end
end

A.GuideDraw = draw
if AIC_Hub_Menu then
    AIC_Hub_Menu.extraTabs = AIC_Hub_Menu.extraTabs or {}
    AIC_Hub_Menu.extraTabs.GUIDE = draw
    log("GETTING STARTED registered")
end
log("aic_guide_ui.lua loaded")
