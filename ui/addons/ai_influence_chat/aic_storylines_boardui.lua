-- aic_storylines_boardui.lua - STORY-1 S1: INFLUENCE > STORYLINES as the approved canvas draws it (Every Screen, Storylines artboard).
-- The CORPS method in X4's own widgets, two columns:
--   left    STORYLINES - each story's name, its chapter, its two realms and when it last moved (ended ones last, dimmed)
--   middle  the story picked: its chapter strip (TENSION, ULTIMATUM, WAR, TURNING POINT, PEACE OR RUIN - when each was reached)
--           and its beats, newest first: what the council did, its own public words, and where it left things
-- Every fact comes from aic_storylines.lua (A.StoryList over the councils' own records). Reading it changes nothing.
-- Reached from the INFLUENCE board's page switch (aic_influence_boardui.lua). ASCII only in every literal.

AI_Influence = AI_Influence or {}
local function log(m) if DebugError then DebugError("[AICHAT][STORYB] " .. tostring(m)) end end

local ui = AI_Influence._storyUI or { sel = "", mine = false }
AI_Influence._storyUI = ui

local C = {
    cyan = { r = 79, g = 195, b = 255, a = 100 }, amber = { r = 245, g = 165, b = 36, a = 100 }, red = { r = 226, g = 96, b = 76, a = 100 },
    green = { r = 61, g = 220, b = 132, a = 100 }, grey = { r = 143, g = 182, b = 216, a = 100 }, panel = { r = 7, g = 17, b = 29, a = 100 },
    card = { r = 10, g = 26, b = 43, a = 100 }, head = { r = 13, g = 63, b = 104, a = 100 }, now = { r = 42, g = 15, b = 12, a = 100 },
    sel = { r = 26, g = 122, b = 194, a = 100 }, ink = { r = 4, g = 8, b = 15, a = 100 }, value = { r = 226, g = 240, b = 253, a = 100 },
    label = { r = 143, g = 182, b = 216, a = 100 }, soft = { r = 207, g = 230, b = 251, a = 100 }, quote = { r = 255, g = 176, b = 84, a = 100 },
    dim = { r = 95, g = 143, b = 191, a = 100 }, clear = { r = 0, g = 0, b = 0, a = 0 },
}
local TONE = { good = C.green, accent = C.cyan, bad = C.red, dim = C.dim, warn = C.amber }

local function draw(frame, x, y, w, h)
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local Helper = rawget(_G, "Helper")
    local A = AI_Influence
    local SX = Helper.scaleX
    local asc = K.ascii or function(v) return tostring(v) end
    local function act(fn) return function() local ok, e = pcall(fn); if not ok then log("action failed: " .. tostring(e)) end; hub.refresh() end end
    local function tbl(cols, props)
        props.tabOrder = K.nextTab()
        props.highlightMode = props.highlightMode or "off"
        props.backgroundID, props.backgroundColor = "solid", props.backgroundColor or C.panel
        return frame:addTable(cols, props)
    end
    local function line(t, cols, text, col, fs)
        local r = t:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(cols):createText(asc(text), { color = col or C.label, fontsize = fs or K.font(8), wordwrap = true })
        return r
    end
    local function chip(cell, label, col) cell:createText(asc(label), { halign = "center", color = col, fontsize = K.font(7) }) end

    local all = (A.StoryList and A.StoryList()) or {}
    local list = {}
    for _, t in ipairs(all) do if not ui.mine or t.touches then list[#list + 1] = t end end
    local cur
    for _, t in ipairs(list) do if t.id == ui.sel then cur = t end end
    cur = cur or list[1]
    if cur then ui.sel = cur.id end

    local gap = SX(12)
    local lw, rw = math.floor(w * 0.26), math.floor(w * 0.24)
    local cw = w - lw - rw - gap * 2
    local cx, rx = x + lw + gap, x + w - rw

    -- ================================================================ LEFT: STORYLINES
    local lt = tbl(2, { x = x, y = y, width = lw, maxVisibleHeight = h })
    lt:setColWidthPercent(2, 30)
    local hr = lt:addRow(true, { bgColor = C.head })
    hr[1]:createText("  STORYLINES", { color = C.soft, fontsize = K.font(9) })
    hr[2]:createText(tostring(#list), { color = C.label, fontsize = K.font(8), halign = "right" })
    local fr = lt:addRow(true, { bgColor = C.clear })
    for i, f in ipairs({ { "ALL", false }, { "TOUCHES YOU", true } }) do
        local on = ui.mine == f[2]
        fr[i]:createButton({ active = true, bgColor = on and C.cyan or C.card, highlightColor = C.head, borderColor = C.cyan })
            :setText(f[1], { halign = "center", color = on and C.ink or C.cyan, fontsize = K.font(7) })
        fr[i].handlers.onClick = act(function() ui.mine = f[2] end)
    end
    if #list == 0 then
        line(lt, 2, "  No storyline yet.", C.label)
    end
    for _, t in ipairs(list) do
        local on = cur and cur.id == t.id
        local a = lt:addRow(true, { bgColor = on and C.card or C.clear })
        a[1]:createButton({ active = true, bgColor = on and C.sel or C.clear, highlightColor = C.head })
            :setText(asc(t.name), { halign = "left", color = t.ended and C.dim or C.value, fontsize = K.font(8) })
        a[1].handlers.onClick = act(function() ui.sel = t.id end)
        chip(a[2], t.chap, TONE[t.col] or C.label)
        line(lt, 2, "    " .. t.realms, C.label, K.font(7))
        line(lt, 2, "    " .. t.you, t.touches and C.amber or C.dim, K.font(7))
        line(lt, 2, "    last moved " .. t.last, C.dim, K.font(7))
    end
    local opens = tonumber(A.STORY and A.STORY.opens) or 1
    local how = (opens == 3) and "on any move between two realms"
        or ((opens == 2) and "when two realms' councils name each other twice in a day"
        or "on a declaration of war, an ultimatum, a surrender or a broken alliance - or when two realms' councils name each other twice in a day")
    line(lt, 2, "  A storyline opens " .. how .. ", and ends " .. (((tonumber(A.STORY and A.STORY.ends) or 86400) > 86400) and "three days" or "a day")
        .. " after peace or ruin. Its name comes from the place in the record, or from the two realms.", C.label, K.font(7))
    if hub.keepScroll then hub.keepScroll("story_list", lt) end

    -- ================================================================ MIDDLE: the story picked
    local ct = tbl(5, { x = cx, y = y, width = cw, maxVisibleHeight = h })
    ct:setColWidthPercent(1, 13); ct:setColWidthPercent(2, 13); ct:setColWidthPercent(4, 13); ct:setColWidthPercent(5, 13)
    local th = ct:addRow(true, { bgColor = C.head })
    th[1]:setColSpan(5):createText("  " .. asc(cur and cur.name or "THE STORY"), { color = C.soft, fontsize = K.font(9) })
    if not cur then
        line(ct, 5, "  No storyline yet.", C.label)
    else
        line(ct, 5, "  " .. cur.realms, C.label, K.font(8))
        -- the chapter strip
        local cr = ct:addRow(true, { bgColor = C.clear })
        local vr = ct:addRow(true, { bgColor = C.clear })
        for i, c in ipairs(cur.chapters) do
            local col = c.now and C.red or (c.past and C.cyan or C.dim)
            cr[i]:createText(asc(c.k), { halign = "center", color = col, fontsize = K.font(7) })
            vr[i]:createText(asc(c.v), { halign = "center", color = (c.now or c.past) and C.value or C.dim, fontsize = K.font(6) })
        end
        local bh = ct:addRow(true, { bgColor = C.head })
        bh[1]:setColSpan(5):createText("  WHAT HAPPENED - newest first", { color = C.soft, fontsize = K.font(8) })
        for _, b in ipairs(cur.beats) do
            local a = ct:addRow(true, { bgColor = C.card })
            a[1]:createText(asc("  " .. b.when), { color = C.label, fontsize = K.font(7) })
            if b.own then chip(a[2], "YOU", C.amber) else chip(a[2], "COUNCIL", C.cyan) end   -- 547 (live 546: your broken contract read COUNCIL)
            a[3]:setColSpan(2):createText(asc(b.what), { color = C.value, fontsize = K.font(8), wordwrap = true })
            chip(a[5], b.out, TONE[b.col] or C.label)
            if b.said ~= "" then
                local q = ct:addRow(true, { bgColor = C.clear })
                q[3]:setColSpan(3):createText(asc("\"" .. b.said .. "\""), { color = C.quote, fontsize = K.font(7), wordwrap = true })
            end
        end
    end
    if hub.keepScroll then hub.keepScroll("story_beats|" .. tostring(ui.sel), ct) end

    -- ================================================================ RIGHT: WHAT IT MEANS FOR YOU
    local rt = tbl(1, { x = rx, y = y, width = rw, maxVisibleHeight = h })
    local rh = rt:addRow(true, { bgColor = C.head })
    rh[1]:createText("  WHAT IT MEANS FOR YOU", { color = C.soft, fontsize = K.font(9) })
    if not cur then
        line(rt, 1, "  Pick a storyline.", C.label)
    else
        for _, r in ipairs(cur.stakes or {}) do
            line(rt, 1, "  " .. r.k, r.hot and C.amber or C.label, K.font(7))
            line(rt, 1, "    " .. r.v, r.hot and C.amber or C.value, K.font(8))
        end
        -- S3: answer them - hail either side's representative (the DOSSIER's own hail; nobody to speak for them, no button)
        local facs = (A.HubFactions and A.HubFactions()) or {}
        for _, nm in ipairs({ cur.a, cur.b }) do
            for _, f in ipairs(facs) do
                if tostring(f.name) == tostring(nm) and f.rep and A.DossierHail then
                    local br = rt:addRow(true, { bgColor = C.card })
                    br[1]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel, borderColor = C.cyan,
                            mouseOverText = "Hail " .. asc(f.rep) .. " of " .. asc(f.name) })
                        :setText(asc("HAIL " .. f.rep .. " (" .. f.name .. ")"), { halign = "center", color = C.value, fontsize = K.font(7) })
                    br[1].handlers.onClick = function() A.DossierHail(f.id, f.rep) end
                end
            end
        end
        -- S4 YOUR MOVE: a step either council can take now - the button hails its representative with the request in the box
        local okL, levers = pcall(function() return A.StoryLevers and A.StoryLevers(cur, facs) end)
        if not (okL and type(levers) == "table") then levers = {} end
        -- S4c WARN YOUR CAPTAINS (DEC-165): your own ships in their space, warned - and sent to the rally sector - with one press
        local okW, warn = pcall(function() return A.StoryWarnLever and A.StoryWarnLever(cur, facs) end)
        if okW and type(warn) == "table" then levers[#levers + 1] = warn end
        if #levers > 0 then
            local lh = rt:addRow(true, { bgColor = C.head })
            lh[1]:createText("  YOUR MOVE", { color = C.soft, fontsize = K.font(9) })
            for _, lv in ipairs(levers) do
                if lv.note then
                    line(rt, 1, "  " .. lv.note, C.label, K.font(7))
                else
                    local lr = rt:addRow(true, { bgColor = C.card })
                    lr[1]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel, borderColor = C.amber,
                            mouseOverText = asc(lv.line) })
                        :setText(asc(lv.label), { halign = "center", color = C.value, fontsize = K.font(7) })
                    if lv.warn then
                        lr[1].handlers.onClick = function() A.StoryWarnPress(cur); local h = AIC_Hub_Menu; if h and h.refresh then h.refresh() end end
                    else
                        lr[1].handlers.onClick = function() A.StoryLeverHail(lv) end
                    end
                end
            end
        end
    end
end

-- S4: hail the realm's representative with the request waiting in the box (aic_menu.lua puts it there when he answers); the
-- player sends it or not. The mark lapses after a minute, so no later channel inherits it.
function AI_Influence.StoryLeverHail(lv)
    local A = AI_Influence
    if type(lv) ~= "table" or not lv.fac or not A.DossierHail then return false end
    A._lineOnHail = { fac = tostring(lv.fac), line = tostring(lv.line or ""), at = (GetCurRealTime and GetCurRealTime()) or 0 }
    local ok, why = A.DossierHail(lv.fac, lv.rep)
    if not ok then A._lineOnHail = nil end
    log("YOUR MOVE " .. tostring(lv.move) .. " -> " .. tostring(lv.fac) .. " about " .. tostring(lv.about) .. " - " .. (ok and "hailed" or tostring(why)))
    return ok, why
end

AI_Influence.StorylinesBoardDraw = draw
log("aic_storylines_boardui.lua loaded")
