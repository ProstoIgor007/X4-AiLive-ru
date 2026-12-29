-- aic_settings_boardui.lua - UI-24 THE SETTINGS BOARD, drawn (the approved "AiLive UI - Every Screen" canvas, Settings board).
-- Three columns in X4's own widgets, the CORPS method (aic_power_boardui.lua, aic_intel_boardui.lua):
--   left    EVERY SETTING - each tab and its count; the tab picked lists its groups, each with its count
--   middle  the group picked: every row with its help, what it is now and its controls, the default marked (*) where known
--   right   CHANGED FROM DEFAULT (RESET) / IS IT RUNNING / CANNOT BE UNDONE (the erase, two presses) / BUILD & CONNECTION
-- Every row is aic_hub.lua's own (hub.settingsItems): its get / set / step / follow / confirmOff are called exactly as the
-- classic page calls them, so a setting behaves the same on either page. A destructive OFF and the erase keep their two presses.
-- Facts from aic_settings_board.lua (pure, settingsboardgate). Three tables: with the hub's two that is five, under the engine's
-- 21. ASCII only in every literal. SETTINGS > OTHER > INTERFACE "Settings screen": BOARD (this) / CLASSIC (aic_hub.lua
-- tabSettings); a board that fails to draw falls back to CLASSIC (aic_hub.lua tabSettingsBoard).

AI_Influence = AI_Influence or {}

local function log(m) if DebugError then DebugError("[AICHAT][SETB] " .. tostring(m)) end end

local C = {
    cyan = { r = 79, g = 195, b = 255, a = 100 }, amber = { r = 245, g = 165, b = 36, a = 100 }, red = { r = 226, g = 96, b = 76, a = 100 },
    green = { r = 61, g = 220, b = 132, a = 100 }, grey = { r = 143, g = 182, b = 216, a = 100 }, panel = { r = 7, g = 17, b = 29, a = 100 },
    card = { r = 10, g = 26, b = 43, a = 100 }, head = { r = 13, g = 63, b = 104, a = 100 }, changed = { r = 18, g = 22, b = 12, a = 100 },
    sel = { r = 26, g = 122, b = 194, a = 100 }, value = { r = 226, g = 240, b = 253, a = 100 }, btn = { r = 11, g = 26, b = 43, a = 100 },
    label = { r = 143, g = 182, b = 216, a = 100 }, soft = { r = 207, g = 230, b = 251, a = 100 }, clear = { r = 0, g = 0, b = 0, a = 0 },
}

local function realNow() local ok, t = pcall(function() return GetCurRealTime and GetCurRealTime() end); return (ok and tonumber(t)) or 0 end

local function draw(frame, x, y, w, h)
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local Helper = rawget(_G, "Helper")
    local A = AI_Influence
    local SX = Helper.scaleX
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

    -- ---------------------------------------------------------------- the rows SETTINGS lists (aic_hub.lua), read once a draw
    local st, toggles
    pcall(function() st = A.HubStatus and A.HubStatus() end)
    if A.MdBuildFill then st = A.MdBuildFill(st) end   -- live 264: the Systems build at load
    pcall(function() toggles = A.HubToggles and A.HubToggles() end)
    local items = hub.settingsItems(A, toggles)
    local gfn = hub.settingGroup
    local cats, total = A.SetBoardScore(items, hub.SET_CATS, hub.SET_GROUPS, gfn)
    hub.setCat = hub.setCat or "POLITICAL"
    hub.setbGroup = hub.setbGroup or {}
    hub.setArm = hub.setArm or {}
    local cur
    for _, c in ipairs(cats) do if c.name == hub.setCat then cur = c end end
    cur = cur or cats[1]
    local gsel = hub.setbGroup[cur.name]
    local okG = false
    for _, g in ipairs(cur.groups) do if g.name == gsel then okG = true end end
    if not okG then gsel = cur.groups[1] and cur.groups[1].name or nil; hub.setbGroup[cur.name] = gsel end
    local base = A.TuneBase
    local function isArmed(id) local a = tonumber(hub.setArm[id]); return a ~= nil and (realNow() - a) <= (hub.SET_ARM_S or 8) end

    local gap = SX(12)
    local lw, rw = math.floor(w * 0.19), math.floor(w * 0.27)
    local cw = w - lw - rw - gap * 2
    local cx, rx = x + lw + gap, x + w - rw

    -- ================================================================ LEFT: EVERY SETTING
    local lt = tbl(2, { x = x, y = y, width = lw, maxVisibleHeight = h })
    lt:setColWidthPercent(1, 74)
    -- CLAUDE WHATSNEW-1 (Ken 2026-11-26): WHAT'S NEW is the first entry; picked, the notes and the version comparison take the
    -- middle and right (aic_whatsnew.lua A.WhatsNewDraw, two tables in place of this board's two)
    local wn = (hub.setCat == "WHATSNEW") and A.WhatsNewDraw ~= nil
    if A.WhatsNewDraw then
        local wr = lt:addRow(true, { bgColor = C.clear })
        wr[1]:setColSpan(2):createButton({ active = true, bgColor = wn and C.sel or C.btn, highlightColor = C.head })
            :setText("  WHAT'S NEW", { halign = "left", color = C.value, fontsize = K.font(9) })
        wr[1].handlers.onClick = act(function() hub.setCat = "WHATSNEW"; hub.setArm = {}; hub.wipeArmed = nil end)
    end
    head(lt, 2, "EVERY SETTING", tostring(total))
    -- CLAUDE QOL-SETTINGS-1 (Ken 2026-11-21): SEARCH every row by its name and its help - type a word, press Enter
    hub.setQuery = hub.setQuery or ""
    local searching = hub.setQuery ~= ""
    local sr = lt:addRow(true, { bgColor = C.clear })
    sr[1]:createEditBox({ height = Helper.standardButtonHeight, defaultText = asc(hub.setQuery) })
    sr[1].handlers.onEditBoxDeactivated = function(_, typed)
        local q = tostring(typed or ""):gsub("^%s+", ""):gsub("%s+$", ""):sub(1, 60)
        if q == hub.setQuery then return end
        hub.setQuery, hub.setbOpen = q, nil
        if q ~= "" and hub.setCat == "WHATSNEW" then hub.setCat = nil end   -- 891 (live 890): a search shows its rows, not the notes
        hub.refresh()
    end
    sr[2]:createButton({ active = searching, bgColor = C.btn, highlightColor = C.head })
        :setText("CLEAR", { halign = "center", fontsize = K.font(7) })
    sr[2].handlers.onClick = act(function() hub.setQuery, hub.setbOpen = "", nil end)
    line(lt, 2, searching and ("  Showing rows that mention: " .. hub.setQuery) or "  Search: type a word, press Enter.", C.grey, K.font(7))
    for _, c in ipairs(cats) do
        local on = (not wn) and (c.name == cur.name)
        local r = lt:addRow(true, { bgColor = C.clear })
        r[1]:createButton({ active = true, bgColor = on and C.sel or C.btn, highlightColor = C.head })
            :setText(asc("  " .. c.name), { halign = "left", color = C.value, fontsize = K.font(8) })
        r[1].handlers.onClick = act(function() hub.setCat = c.name; hub.setArm = {}; hub.wipeArmed = nil end)
        r[2]:createText(tostring(c.count), { color = on and C.value or C.label, fontsize = K.font(8), halign = "right" })
        if on then
            for _, g in ipairs(c.groups) do
                local gon = (g.name == gsel)
                local gr = lt:addRow(true, { bgColor = C.clear })
                gr[1]:createButton({ active = true, bgColor = gon and C.head or C.panel, highlightColor = C.head })
                    :setText(asc("      " .. g.name), { halign = "left", color = gon and C.value or C.soft, fontsize = K.font(7) })
                gr[1].handlers.onClick = act(function() hub.setbGroup[c.name] = g.name; hub.setArm = {} end)
                gr[2]:createText(tostring(g.n), { color = C.label, fontsize = K.font(7), halign = "right" })
            end
        end
    end
    line(lt, 2, "  The count is every row you can change.", C.grey, K.font(7))
    if hub.keepScroll then hub.keepScroll("setb_tabs", lt) end
    if wn then   -- CLAUDE WHATSNEW-1
        local okW, eW = pcall(A.WhatsNewDraw, frame, cx, y, w - lw - gap, h)
        if not okW then log("WHAT'S NEW failed to draw: " .. tostring(eW)) end
        return
    end

    -- ================================================================ MIDDLE: the group's rows
    local rows = gsel and A.SetBoardRows(items, cur.name, gsel, gfn) or {}
    if searching and A.SetBoardSearch then rows = A.SetBoardSearch(items, hub.setQuery, gfn, 40) end   -- QOL-SETTINGS-1
    local mt = tbl(4, { x = cx, y = y, width = cw, maxVisibleHeight = h })
    mt:setColWidthPercent(1, 40); mt:setColWidthPercent(2, 20); mt:setColWidthPercent(3, 20)
    if searching then
        head(mt, 4, asc("SEARCH - " .. hub.setQuery), tostring(#rows) .. (#rows >= 40 and "+ found" or " found"))
        if #rows == 0 then line(mt, 4, "  No row mentions that. Try another word - pilot, report, money, comms, news.", C.label) end
    else
        head(mt, 4, asc(cur.name .. ((gsel and gsel ~= A.SETB.GENERAL) and (" - " .. gsel) or "")), "* is the default")
        if #rows == 0 then line(mt, 4, "  Nothing to set here yet.", C.label) end
    end
    -- X4 draws at most 170 rows in one table (#891): past ~40 rows a group's help is kept for the row picked
    local compact = (#rows * 4 + 4) > 165
    for _, it in ipairs(rows) do
        local S = A.SetBoardState(it, base)
        local unavailable = false
        if it.get then local okv, gv = pcall(it.get); unavailable = (not okv) or gv == nil end
        local inactive
        if not unavailable and it.inactive then local okI, why = pcall(it.inactive); if okI and why then inactive = tostring(why) end end
        local val, vcol
        if unavailable then val, vcol = "UNAVAILABLE", C.grey
        elseif it.kind == "law" then val, vcol = "ALWAYS ON", C.green
        elseif it.kind == "bool" then val, vcol = S.nowText or "?", (S.now and C.green or C.grey)
        else val, vcol = S.nowText or "UNAVAILABLE", C.value end
        if inactive then vcol = C.grey end
        local bg = S.changed and C.changed or C.card
        local r1 = mt:addRow(true, { bgColor = bg })
        local picked = hub.setbOpen == it.id
        r1[1]:createButton({ active = true, bgColor = bg, highlightColor = C.head })
            :setText(asc("  " .. tostring(it.label) .. (searching and ("  (" .. tostring(it.cat) .. " > " .. tostring(gfn(it) or A.SETB.GENERAL) .. ")") or "")),
                { halign = "left", color = C.value, fontsize = K.font(8) })
        r1[1].handlers.onClick = act(function() hub.setbOpen = (not picked) and it.id or nil end)
        r1[2]:createText(asc(val), { color = vcol, fontsize = K.font(8) })
        if S.changed then
            r1[3]:setColSpan(2):createText(asc("CHANGED - default " .. tostring(S.defText)), { color = C.amber, fontsize = K.font(7), halign = "right" })
        elseif S.def ~= nil then
            r1[3]:setColSpan(2):createText("default", { color = C.grey, fontsize = K.font(7), halign = "right" })
        else
            r1[3]:setColSpan(2):createText("", {})
        end
        if (not compact) or picked then line(mt, 4, "    " .. tostring(it.note or ""), C.label, K.font(7)) end
        local cr = mt:addRow(true, { bgColor = C.clear })
        local function mark(id, label) return label .. ((S.def ~= nil and A.SetBoardSame(id, S.def)) and " *" or "") end
        if unavailable then
            cr[1]:setColSpan(4):createText(asc("    This part of AiLive is not running - see DEBUG > SYSTEMS HEALTH."), { color = C.grey, fontsize = K.font(7), wordwrap = true })
        elseif inactive then
            cr[1]:setColSpan(4):createText(asc("    " .. inactive), { color = C.grey, fontsize = K.font(7), wordwrap = true })
        elseif it.kind == "law" then
            cr[1]:setColSpan(4):createText("    One of AiLive's laws: always in force.", { color = C.grey, fontsize = K.font(7) })
        elseif it.kind == "bool" then
            local on = S.now and true or false
            local armed = it.confirmOff and isArmed(it.id)
            cr[1]:createText("Set it to", { color = C.cyan, fontsize = K.font(7), halign = "right" })
            cr[2]:createButton({ active = true, bgColor = on and C.sel or C.btn, highlightColor = C.head })
                :setText(mark(true, "ON"), { halign = "center", fontsize = K.font(7) })
            cr[2].handlers.onClick = act(function() hub.setArm[it.id] = nil; if not on then it.set(true) end end)
            cr[3]:createButton({ active = true, bgColor = ((not on) and C.sel) or (armed and C.red) or C.btn, highlightColor = C.head })
                :setText(armed and tostring(it.confirmOff) or mark(false, "OFF"), { halign = "center", fontsize = K.font(7) })
            -- a destructive OFF arms on the first press and acts on the second (the classic page's rule)
            cr[3].handlers.onClick = act(function()
                if on and it.confirmOff and not isArmed(it.id) then hub.setArm[it.id] = realNow(); return end
                hub.setArm[it.id] = nil
                if on then it.set(false) end
            end)
            cr[4]:createText("", {})
        elseif it.kind == "step" then
            local function can(d) if not it.canStep then return true end; local okC, c = pcall(it.canStep, d); return (not okC) or c == true end
            cr[1]:createText("Change it", { color = C.cyan, fontsize = K.font(7), halign = "right" })
            cr[2]:createButton({ active = can(-1), bgColor = C.btn, highlightColor = C.head }):setText("- LESS", { halign = "center", fontsize = K.font(7) })
            cr[2].handlers.onClick = act(function() it.step(-1) end)
            cr[3]:createButton({ active = can(1), bgColor = C.btn, highlightColor = C.head }):setText("+ MORE", { halign = "center", fontsize = K.font(7) })
            cr[3].handlers.onClick = act(function() it.step(1) end)
            cr[4]:createText("", {})
        elseif it.kind == "choice" then
            cr[1]:createText("Choose", { color = C.cyan, fontsize = K.font(7), halign = "right" })
            local opts = it.opts or {}
            -- live 453/454: an option is drawn in a third of the row, and 25 letters is what fits ("ONLY WHERE SOMETHING STANDS"
            -- read "ONLY WHERE SOMETHING STA..."). A row whose options do not all fit, as drawn with the default's " *", is a dropdown.
            local fits = #opts <= 3
            for _, o in ipairs(opts) do
                if fits and #asc(mark(tostring(o.id), tostring(o.text))) > (tonumber(A.SETB_FIT) or 25) then fits = false end
            end
            if fits then
                for i = 1, 3 do
                    local o = opts[i]
                    if o then
                        local on = tostring(S.now) == tostring(o.id)
                        cr[i + 1]:createButton({ active = true, bgColor = on and C.sel or C.btn, highlightColor = C.head })
                            :setText(asc(mark(tostring(o.id), tostring(o.text))), { halign = "center", fontsize = K.font(7) })
                        cr[i + 1].handlers.onClick = act(function() if not on then it.set(o.id) end end)
                    else
                        cr[i + 1]:createText("", {})
                    end
                end
            else
                local dd = {}
                for _, o in ipairs(opts) do dd[#dd + 1] = { id = o.id, text = asc(mark(tostring(o.id), tostring(o.text))), icon = "", displayremoveoption = false } end
                cr[2]:setColSpan(3):createDropDown(dd, { height = Helper.standardButtonHeight, startOption = S.now })
                cr[2].handlers.onDropDownConfirmed = function(_, id) if id then pcall(it.set, id) end; hub.refresh() end
            end
        elseif it.kind == "key" then
            local br = A
            local capturing = br.KeysCapturing and br.KeysCapturing() == it.keyId
            cr[1]:createText(asc(hub.keysNote and hub.keysNote[it.keyId] or (capturing and "Press the new keys now" or "Change it")),
                { color = C.cyan, fontsize = K.font(7), halign = "right", wordwrap = true })
            if capturing then
                cr[2]:setColSpan(2):createButton({ active = true, bgColor = C.btn }):setText("CANCEL", { halign = "center", fontsize = K.font(7) })
                cr[2].handlers.onClick = act(function() br.KeysCaptureCancel() end)
                cr[4]:createText("", {})
            else
                cr[2]:createButton({ active = br.KeysCaptureStart ~= nil, bgColor = C.btn }):setText("REBIND", { halign = "center", fontsize = K.font(7) })
                cr[2].handlers.onClick = act(function()
                    hub.keysNote = hub.keysNote or {}
                    hub.keysNote[it.keyId] = nil
                    br.KeysCaptureStart(it.keyId, function(text, why)
                        hub.keysNote = hub.keysNote or {}
                        hub.keysNote[it.keyId] = text and ("Set to " .. text:gsub("%+", " + ")) or ("Not set: " .. tostring(why))
                        hub.refresh()
                    end)
                end)
                cr[3]:createButton({ active = br.KeysReset ~= nil, bgColor = C.btn }):setText("DEFAULT", { halign = "center", fontsize = K.font(7) })
                cr[3].handlers.onClick = act(function()
                    local ok, why = br.KeysReset(it.keyId)
                    hub.keysNote = hub.keysNote or {}
                    hub.keysNote[it.keyId] = ok and "Back to the default" or ("Not set: " .. tostring(why))
                end)
                cr[4]:createText("", {})
            end
        elseif it.kind == "text" then
            -- CLAUDE LOCAL-ADDR-1 (live 673: the address and model rows drew no box on this board - the classic page had the branch,
            -- this one did not): type it, press Enter; a value the row does not take is said, and the old one kept
            -- RU: the value is the box's real text (not only a placeholder), so focusing it no longer wipes the setting;
            -- a DEFAULT button beside it puts the row's own default back (the language prompt, an address)
            hub.textNote = hub.textNote or {}
            cr[1]:createText(asc(hub.textNote[it.id] or "Type it"), { color = C.cyan, fontsize = K.font(7), halign = "right", wordwrap = true })
            local okV, cv = pcall(function() return it.get and it.get() end)
            local curv = tostring((okV and cv) or "")
            local eb = cr[2]:setColSpan(2):createEditBox({ height = Helper.standardButtonHeight, defaultText = "Type it" })
            if curv ~= "" then eb:setText(asc(curv), {}) end
            cr[2].handlers.onEditBoxDeactivated = function(_, typed)
                if typed == nil or typed == curv then return end
                local okS, took = pcall(it.set, typed)
                hub.textNote[it.id] = (okS and took) and "Set" or "Not taken - kept the old one"
                hub.refresh()
            end
            cr[4]:createButton({ active = true, bgColor = C.btn, highlightColor = C.head }):setText("DEFAULT", { halign = "center", fontsize = K.font(7) })
            cr[4].handlers.onClick = act(function()
                local okS, took = pcall(it.reset)
                hub.textNote[it.id] = (okS and took) and "Set" or "Not taken - kept the old one"
            end)
        else
            cr[1]:setColSpan(4):createText("", {})
        end
        if it.follow and not unavailable then
            local fr = mt:addRow(true, { bgColor = C.clear })
            fr[1]:createText("Follow this profile", { color = C.cyan, fontsize = K.font(7), halign = "right" })
            fr[2]:setColSpan(2):createButton({ active = true, bgColor = isArmed(it.id) and C.red or C.btn })
                :setText(isArmed(it.id) and "PRESS AGAIN TO CLEAR YOUR CHOICES" or "FOLLOW", { halign = "center", fontsize = K.font(7) })
            fr[2].handlers.onClick = act(function()
                if not isArmed(it.id) then hub.setArm[it.id] = realNow(); return end
                hub.setArm[it.id] = nil
                it.follow()
            end)
            fr[4]:createText("", {})
        end
    end
    -- CLAUDE OPENROUTER-1 REFRESH MODELS: the live list, sorted into AiLive's categories; pressing a row makes it the model
    if (gsel == "CONNECTION" or gsel == "MODELS") and A.OpenRouterModelView then   -- + LAYERS-1: the MODELS page picks per layer
        local P = hub.orPick or { cost = "any", kind = "any", sort = "price", q = "", page = 1, target = "default" }
        P.target = P.target or "default"
        hub.orPick = P
        local function cycle(key, vals) return function()
            local i = 1
            for k, v in ipairs(vals) do if v[1] == P[key] then i = k end end
            P[key] = vals[(i % #vals) + 1][1]; P.page = 1
        end end
        local function name(vals, v) for _, x in ipairs(vals) do if x[1] == v then return x[2] end end return "?" end
        local COSTS = { { "any", "ANY COST" }, { "free", "FREE" }, { "budget", "BUDGET" }, { "mid", "MID" }, { "premium", "PREMIUM" } }
        local KINDS = { { "any", "ANY KIND" }, { "fits", "FITS AILIVE" }, { "think", "THINKS FIRST" }, { "rp", "ROLEPLAY" }, { "open", "UNFILTERED" } }
        local SORTS = { { "price", "CHEAPEST" }, { "tested", "BEST TESTED" }, { "name", "BY NAME" }, { "room", "MOST ROOM" } }   -- + MODEL-PICK-1
        -- LAYERS-1: PICK FOR - the default model, or one layer's own
        local TARGETS = { { "default", "PICK FOR: DEFAULT" } }
        for _, L in ipairs(A.LAYERS or {}) do TARGETS[#TARGETS + 1] = { L.key, "PICK FOR: " .. L.label } end
        head(mt, 4, "OPENROUTER MODELS", A.OpenRouterModelsStatus and A.OpenRouterModelsStatus() or "")
        local br = mt:addRow(true, { bgColor = C.clear })
        br[1]:createButton({ active = A.OpenRouterRefreshModels ~= nil, bgColor = C.btn, highlightColor = C.head })
            :setText("REFRESH MODELS", { halign = "center", fontsize = K.font(7) })
        br[1].handlers.onClick = act(function() A.OpenRouterRefreshModels() end)
        br[2]:createButton({ active = true, bgColor = C.btn, highlightColor = C.head }):setText(name(COSTS, P.cost), { halign = "center", fontsize = K.font(7) })
        br[2].handlers.onClick = act(cycle("cost", COSTS))
        br[3]:createButton({ active = true, bgColor = C.btn, highlightColor = C.head }):setText(name(KINDS, P.kind), { halign = "center", fontsize = K.font(7) })
        br[3].handlers.onClick = act(cycle("kind", KINDS))
        br[4]:createButton({ active = true, bgColor = C.btn, highlightColor = C.head }):setText(name(SORTS, P.sort), { halign = "center", fontsize = K.font(7) })
        br[4].handlers.onClick = act(cycle("sort", SORTS))
        if A.LAYERS then   -- LAYERS-1
            local tr = mt:addRow(true, { bgColor = C.clear })
            tr[1]:createButton({ active = true, bgColor = (P.target ~= "default") and C.changed or C.btn, highlightColor = C.head })
                :setText(name(TARGETS, P.target), { halign = "center", fontsize = K.font(7) })
            tr[1].handlers.onClick = act(function()
                local i = 1
                for k, v in ipairs(TARGETS) do if v[1] == P.target then i = k end end
                P.target = TARGETS[(i % #TARGETS) + 1][1]
            end)
            local tgtNote = (P.target == "default") and "Pressing a model makes it the default for every layer that has none of its own."
                or ("Pressing a model gives " .. tostring(A.LAYER_BY_KEY[P.target] and A.LAYER_BY_KEY[P.target].label) .. " its own model. "
                    .. ((A.LayerStatus and A.LayerStatus(P.target)) or ""))
            -- 803 (Codex 030fedaf): a layer whose own model came back empty twice is shown as running on the default
            local fOk, failing, why = pcall(function() return A.LayerFailing and P.target ~= "default" and A.LayerFailing(P.target) end)
            if fOk and failing == true then
                tgtNote = tostring(A.LAYER_BY_KEY[P.target] and A.LAYER_BY_KEY[P.target].label) .. " FAILING - using the default. "
                    .. tostring(why or "") .. " " .. tgtNote
            end
            if A.LayerPickNote then tgtNote = tgtNote .. " " .. A.LayerPickNote(P.target) end   -- MODEL-PICK-1: what it needs, best tested
            tr[2]:setColSpan(3):createText(asc(tgtNote), { color = C.label, fontsize = K.font(7), wordwrap = true })
        end
        local sr = mt:addRow(true, { bgColor = C.clear })
        sr[1]:createText("Search by name or maker", { color = C.cyan, fontsize = K.font(7), halign = "right" })
        sr[2]:setColSpan(3):createEditBox({ height = Helper.standardButtonHeight, defaultText = asc(P.q or "") })
        sr[2].handlers.onEditBoxDeactivated = function(_, typed)
            if typed == nil or typed == P.q then return end
            P.q, P.page = tostring(typed), 1
            hub.refresh()
        end
        local list = A.OR_MODELS and A.OR_MODELS.list
        if list then
            local v = A.OpenRouterModelView(list, { cost = P.cost, kind = P.kind, sort = P.sort, q = P.q, page = P.page, per = 12,
                score = function(m) return A.LayerTestRank and A.LayerTestRank(P.target, m.id) or nil end,   -- 746: our verdict, then passes
                testcost = function(m) local r = A.LayerTest and A.LayerTest(P.target, m.id) return r and r.per100 or nil end })   -- 753
            P.page = v.page
            local curModel = A.CLOUD and A.CLOUD.model
            if P.target ~= "default" and A.LayerModelNow then curModel = A.LayerModelNow(P.target) end   -- LAYERS-1
            if v.total == 0 then line(mt, 4, "  No model matches - try ANY COST or ANY KIND.", C.label, K.font(7)) end
            for _, m in ipairs(v.rows) do
                local mine = (m.id == curModel)
                local rr = mt:addRow(true, { bgColor = mine and C.changed or C.card })
                rr[1]:createButton({ active = A.OpenRouterSetModel ~= nil, bgColor = mine and C.changed or C.card, highlightColor = C.head })
                    :setText(asc("  " .. m.id), { halign = "left", color = C.value, fontsize = K.font(7) })
                rr[1].handlers.onClick = act(function()
                    if P.target ~= "default" and A.LayerSetModel then A.LayerSetModel(P.target, m.id)
                    elseif A.TuneSet then A.TuneSet("o_orModel", m.id)   -- 725 (live 724): the saved model and the connection agree
                    else A.OpenRouterSetModel(m.id) end
                end)
                rr[2]:createText(asc(A.OpenRouterPriceText(m)), { color = (m.per100 == 0) and C.green or C.value, fontsize = K.font(7) })
                local warn = (P.target ~= "default" and A.LayerFitWarnings) and A.LayerFitWarnings(P.target, m) or {}   -- LAYERS-1
                local tags = A.OpenRouterTags(m)
                local tt = A.LayerTestText and A.LayerTestText(P.target, m.id) or ""   -- MODEL-PICK-1: "TESTED 6/6 1.4s" for this layer
                if tt ~= "" then tags = tags:gsub("TESTED", tt, 1) end
                rr[3]:createText(asc(tags .. ((#warn > 0) and ("  ! " .. table.concat(warn, " ")) or "")),
                    { color = (#warn > 0) and C.amber or C.cyan, fontsize = K.font(7) })
                rr[4]:createText(asc((m.ctx >= 1000) and (math.floor(m.ctx / 1000) .. "k room") or "?"), { color = C.grey, fontsize = K.font(7), halign = "right" })
            end
            local pr = mt:addRow(true, { bgColor = C.clear })
            pr[1]:createButton({ active = v.page > 1, bgColor = C.btn }):setText("PREVIOUS", { halign = "center", fontsize = K.font(7) })
            pr[1].handlers.onClick = act(function() P.page = math.max(1, P.page - 1) end)
            pr[2]:setColSpan(2):createText("page " .. v.page .. " of " .. v.pages .. " - " .. v.total .. " models", { color = C.label, fontsize = K.font(7), halign = "center" })
            pr[4]:createButton({ active = v.page < v.pages, bgColor = C.btn }):setText("NEXT", { halign = "center", fontsize = K.font(7) })
            pr[4].handlers.onClick = act(function() P.page = P.page + 1 end)
        end
        line(mt, 4, "  Price is per 100 replies at AiLive's usual size (about 16,000 tokens in, 400 out); FREE models are rate limited."
            .. " FITS: takes the reply format AiLive asks for and has room for the full briefing. THINKS: reasons first, smarter but slower."
            .. " RP: describes itself as made for roleplay or stories. FILTERED: its provider screens content and may refuse combat."
            .. " AILIVE'S OWN: the model AiLive is built around. TESTED 6/6 1.4s $0.13 PICK: how many of the real game requests we sent it"
            .. " for the layer in PICK FOR (all layers for DEFAULT) it answered right, its usual reply time, what 100 of them cost, and our"
            .. " verdict after reading the replies (PICK, GOOD, CHEAPER ALT, OK, AVOID; PICK x2 = picked for two layers) - BEST TESTED sorts"
            .. " by the verdict, then the score. Press a model to use it."
            .. " With PICK FOR on a layer, ! marks a poor fit for it: NO JSON (it may not keep AiLive's reply format), TOO SMALL (the"
            .. " layer's prompt will not fit), SLOW (over 5 seconds in our tests, or untested and it thinks first - not for decisions under fire), RATE LIMITED (a free model; calls"
            .. " may wait).", C.grey, K.font(7))
        if gsel == "MODELS" and A.LayersClearAll then   -- LAYERS-1
            local cr = mt:addRow(true, { bgColor = C.clear })
            local armedC = isArmed("layers|clear")
            cr[1]:createButton({ active = true, bgColor = armedC and C.red or C.btn, highlightColor = C.head })
                :setText(armedC and "PRESS AGAIN" or "CLEAR ALL LAYERS", { halign = "center", fontsize = K.font(7) })
            cr[1].handlers.onClick = act(function()
                if not isArmed("layers|clear") then hub.setArm["layers|clear"] = realNow(); return end
                hub.setArm["layers|clear"] = nil
                A.LayersClearAll()
            end)
            cr[2]:setColSpan(3):createText("Every layer goes back to the default model.", { color = C.label, fontsize = K.font(7) })
        end
    end
    if hub.keepScroll then hub.keepScroll("setb_rows|" .. tostring(cur.name) .. "|" .. tostring(gsel), mt) end

    -- ================================================================ RIGHT: changed / running / the erase / build
    local rt = tbl(3, { x = rx, y = y, width = rw, maxVisibleHeight = h })
    rt:setColWidthPercent(1, 50); rt:setColWidthPercent(2, 25)
    -- CLAUDE QOL-SETTINGS-1 (Ken 2026-11-21): STARTER PRESETS - each sets only rows SETTINGS lists, through aic_tune's own setter;
    -- two presses (the first says what changes), and CHANGED FROM DEFAULT below shows what it set
    if A.SetBoardPresetPlan and A.TuneSet then
        head(rt, 3, "STARTER PRESETS")
        for _, p in ipairs(A.SETB.PRESETS or {}) do
            local armedP = isArmed("preset|" .. p.id)
            local pr = rt:addRow(true, { bgColor = C.card })
            pr[1]:setColSpan(2):createText(asc("  " .. p.label), { color = C.value, fontsize = K.font(8) })
            pr[3]:createButton({ active = true, bgColor = armedP and C.amber or C.btn, highlightColor = C.head })
                :setText(armedP and "PRESS AGAIN" or "USE", { halign = "center", fontsize = K.font(7) })
            pr[3].handlers.onClick = act(function()
                if not armedP then hub.setArm = {}; hub.setArm["preset|" .. p.id] = realNow(); return end
                hub.setArm = {}
                local plan, n, bad = A.SetBoardPresetPlan(p.id, A.TuneBase) or {}, 0, {}
                for _, e in ipairs(plan) do
                    local okS, took, why = pcall(A.TuneSet, e.key, e.value)
                    if okS and took then n = n + 1 else bad[#bad + 1] = e.key .. ": " .. tostring(okS and why or took) end
                end
                hub.presetNote = p.label .. ": " .. n .. " of " .. #plan .. " rows set" .. ((#bad > 0) and (" - not set: " .. table.concat(bad, "; ")) or ".")
                log("PRESET " .. p.id .. " " .. hub.presetNote)
            end)
            line(rt, 3, "    " .. (armedP and ("Press again to set: " .. p.note) or p.note), armedP and C.amber or C.label, K.font(7))
        end
        if hub.presetNote then line(rt, 3, "  " .. hub.presetNote, C.green, K.font(7)) end
    end
    local changed = A.SetBoardChanged(items, base, gfn)
    head(rt, 3, "CHANGED FROM DEFAULT", tostring(#changed))
    if #changed == 0 then line(rt, 3, "  Everything is as it was built.", C.label, K.font(7)) end
    for i, c in ipairs(changed) do
        if i > 30 then line(rt, 3, "  and " .. (#changed - 30) .. " more.", C.grey, K.font(7)); break end
        local r = rt:addRow(true, { bgColor = C.card })
        r[1]:setColSpan(2):createText(asc("  " .. c.label), { color = C.value, fontsize = K.font(7) })
        -- RESET is aic_tune.lua's own setter with the built value; a destructive OFF back to its default still takes two presses
        local danger = c.it.confirmOff and c.raw == false
        local armed = danger and isArmed("reset|" .. tostring(c.id))
        r[3]:createButton({ active = (c.it.tune and A.TuneSet ~= nil) or (not c.it.tune and c.it.set ~= nil), bgColor = armed and C.red or C.btn, highlightColor = C.head })
            :setText(armed and "PRESS AGAIN" or "RESET", { halign = "center", fontsize = K.font(7) })
        r[3].handlers.onClick = act(function()
            if danger and not armed then hub.setArm["reset|" .. tostring(c.id)] = realNow(); return end
            hub.setArm["reset|" .. tostring(c.id)] = nil
            if c.it.tune then A.TuneSet(c.it.tune, c.raw, { reset = true }) elseif c.it.set then c.it.set(c.raw) end   -- DOCTRINE-2: a RESET clears the set-flag
        end)
        line(rt, 3, "    " .. c.cat .. ((c.group ~= A.SETB.GENERAL) and (" > " .. c.group) or "") .. ": " .. c.nowText .. " - default " .. c.defText, C.grey, K.font(7))
    end
    line(rt, 3, "  Only settings whose built value is known are listed.", C.grey, K.font(7))

    local run = A.SetBoardRunning(A._health and A._health.ticks, A.HEALTH_TICKS, A.HealthElapsed and A.HealthElapsed())
    head(rt, 3, "IS IT RUNNING", "since the last reload")
    -- 476 (Ken: 'it says 3 that haven't run ... that's a fault'): not due yet and overdue read apart; only overdue is a fault
    local timed = (run.waiting or 0) + (run.overdue or 0)
    local rest = (timed > 0) and (run.waiting .. " not due yet, " .. run.overdue .. " OVERDUE" .. ((run.quiet > timed) and (", " .. (run.quiet - timed) .. " not run yet") or ""))
        or (run.quiet .. " not run yet")
    line(rt, 3, "  " .. run.ran .. " systems working, " .. run.held .. " held by the hourly thinking budget, " .. run.failed .. " failing, "
        .. rest .. ".", (run.failed > 0 or (run.overdue or 0) > 0) and C.red or C.value, K.font(7))
    line(rt, 3, "  An ON that never runs is a fault, not a choice. The details are on DEBUG > SYSTEMS HEALTH.", C.grey, K.font(7))

    head(rt, 3, "CANNOT BE UNDONE")
    line(rt, 3, "  Erase what every correspondent remembers about you, and the reports you have gathered. Your ships, your credits and your standings are untouched.", C.label, K.font(7))
    local wr = rt:addRow(true, { bgColor = C.clear })
    local wipeReady = hub.wipeReady ~= nil and hub.wipeReady()   -- 528 ERASE-1: real only with the backend's erase
    wr[1]:setColSpan(2):createButton({ active = wipeReady, bgColor = hub.wipeArmed and C.red or C.btn, highlightColor = C.head })
        :setText(hub.wipeArmed and "PRESS AGAIN TO ERASE" or "ERASE WHAT THEY REMEMBER", { halign = "center", fontsize = K.font(7) })
    wr[1].handlers.onClick = act(function() hub.wipePress() end)
    if hub.wipeArmed then
        wr[3]:createButton({ active = true, bgColor = C.btn }):setText("KEEP IT", { halign = "center", fontsize = K.font(7) })
        wr[3].handlers.onClick = act(function() hub.wipeArmed = nil end)
    else
        wr[3]:createText("", {})
    end
    line(rt, 3, wipeReady and "  Two presses: the first says what goes, the second does it." or "  Not available yet.", C.grey, K.font(7))
    local el = AI_Influence._eraseLast   -- 538: what the last erase did
    if type(el) == "table" then
        line(rt, 3, "  Erased: " .. tostring(el.forgot) .. " of " .. tostring(el.people) .. " people remembered you; " .. tostring(el.talks or 0)
            .. " conversation record(s) and " .. tostring(el.reports) .. " report(s) gone.", C.value, K.font(7))
    end

    if hub.setCat == "JEV" then   -- CLAUDE SPEC-JEV-1 (#202): what Jev is, its own key, what it did this session
        head(rt, 3, "WHAT JEV IS")
        for _, ln in ipairs(A.JEV_WHAT or {}) do line(rt, 3, "  " .. ln, C.grey, K.font(7)) end
        head(rt, 3, "JEV KEY")
        local jok, jhave, jline = false, false, ""
        if A.JevKeyStatus then jok, jhave, jline = pcall(A.JevKeyStatus) end
        line(rt, 3, "  " .. ((hub.jevKeyMsg and (hub.jevKeyMsg .. " ")) or "") .. (jok and tostring(jline) or "Key status unavailable."),
             (jok and jhave) and C.value or C.label, K.font(7))
        local jr = rt:addRow(true, { bgColor = C.clear })
        jr[1]:setColSpan(2):createButton({ active = A.JevKeyFromClipboard ~= nil, bgColor = C.btn, highlightColor = C.head })
            :setText("SAVE JEV KEY FROM CLIPBOARD", { halign = "center", fontsize = K.font(7) })
        jr[1].handlers.onClick = act(function()
            local okK, _, msg = pcall(A.JevKeyFromClipboard)
            hub.jevKeyMsg = okK and tostring(msg) or "The key could not be saved."
        end)
        jr[3]:createButton({ active = A.JevKeyForget ~= nil, bgColor = C.btn, highlightColor = C.head })
            :setText("FORGET JEV KEY", { halign = "center", fontsize = K.font(7) })
        jr[3].handlers.onClick = act(function() local ok, m = pcall(A.JevKeyForgetText); hub.jevKeyMsg = ok and m or "The key was NOT forgotten." end)
        line(rt, 3, "  " .. ((A.JevSessionLine and A.JevSessionLine()) or ""), C.grey, K.font(7))
    end
    -- CLAUDE OPENROUTER-1: the key goes from the clipboard straight into Windows' own encryption (core.dll): never typed, shown,
    -- saved in the game or written to a log; only its last four characters are ever displayed
    head(rt, 3, "OPENROUTER KEY")
    local okS, haveKey, keyLine = false, false, ""
    if A.OpenRouterKeyStatus then okS, haveKey, keyLine = pcall(A.OpenRouterKeyStatus) end
    line(rt, 3, "  " .. ((hub.orKeyMsg and (hub.orKeyMsg .. " ")) or "") .. (okS and tostring(keyLine) or "Key status unavailable."),
         (okS and haveKey) and C.value or C.label, K.font(7))
    local kr = rt:addRow(true, { bgColor = C.clear })
    kr[1]:setColSpan(2):createButton({ active = A.OpenRouterKeyFromClipboard ~= nil, bgColor = C.btn, highlightColor = C.head })
        :setText("SAVE KEY FROM CLIPBOARD", { halign = "center", fontsize = K.font(7) })
    kr[1].handlers.onClick = act(function()
        local okK, _, msg = pcall(A.OpenRouterKeyFromClipboard)
        hub.orKeyMsg = okK and tostring(msg) or "The key could not be saved."
    end)
    kr[3]:createButton({ active = A.OpenRouterKeyForget ~= nil, bgColor = C.btn, highlightColor = C.head })
        :setText("FORGET KEY", { halign = "center", fontsize = K.font(7) })
    kr[3].handlers.onClick = act(function() local ok, m = pcall(A.OpenRouterKeyForgetText); hub.orKeyMsg = ok and m or "The key was NOT forgotten." end)
    line(rt, 3, "  Copy your key from openrouter.ai, then press SAVE. It is kept encrypted for your Windows account, outside your saves;"
        .. " the clipboard is cleared.", C.grey, K.font(7))
    -- CLAUDE SPEC-JEV-1 (#202): the same key serves Jev, whichever service runs the conversation
    line(rt, 3, "  JEV (its own tab) uses this key too unless you save one for it there - even while Player2 or your own server runs"
        .. " your conversations.", C.grey, K.font(7))

    if hub.setCat == "OTHER" and A.backendProvider == "player2" then
        head(rt, 3, "PLAYER2 APP")
        local p2Line = (A.P2HealthDetail and A.P2HealthDetail()) or (A.P2JoulesLine and A.P2JoulesLine()) or "Player2 active"
        line(rt, 3, "  " .. p2Line, C.value, K.font(7))
        local pr = rt:addRow(true, { bgColor = C.clear })
        pr[1]:setColSpan(2):createButton({ active = A.P2FetchJoules ~= nil, bgColor = C.btn, highlightColor = C.head })
            :setText("REFRESH JOULES", { halign = "center", fontsize = K.font(7) })
        pr[1].handlers.onClick = function()
            local cbRan = false
            local ok, err = pcall(A.P2FetchJoules, function(okJ, val)
                cbRan = true
                if not okJ then hub.p2ProfMsg = "Joules refresh failed: " .. tostring(val or "unavailable")
                else hub.p2ProfMsg = nil end
                if hub.refresh then pcall(hub.refresh) end
            end, "now")
            if not ok then log("action failed: " .. tostring(err)) end
            if not cbRan and hub.refresh then pcall(hub.refresh) end
        end
        pr[3]:createButton({ active = A.P2FetchProfiles ~= nil, bgColor = C.btn, highlightColor = C.head })
            :setText("LIST PROFILES", { halign = "center", fontsize = K.font(7) })
        pr[3].handlers.onClick = function()
            local cbRan = false
            local ok, err = pcall(A.P2FetchProfiles, function(okP, list)
                cbRan = true
                if okP and type(list) == "table" then
                    if #list == 0 then
                        hub.p2ProfMsg = "No Player2 AI profiles configured."
                    else
                        local names = {}
                        for _, item in ipairs(list) do names[#names + 1] = tostring(item.name) end
                        hub.p2ProfMsg = "Profiles: " .. table.concat(names, ", ")
                    end
                else
                    hub.p2ProfMsg = "Profile list unavailable: " .. tostring(list)
                end
                if hub.refresh then pcall(hub.refresh) end
            end)
            if not ok then log("action failed: " .. tostring(err)) end
            if not cbRan and hub.refresh then pcall(hub.refresh) end
        end
        if type(hub.p2ProfMsg) == "string" and hub.p2ProfMsg ~= "" then
            line(rt, 3, "  " .. hub.p2ProfMsg, C.grey, K.font(7))
        end
    end
    head(rt, 3, "BUILD & CONNECTION")
    local function kv(k, v, col)
        local r = rt:addRow(true, { bgColor = C.clear })
        r[1]:createText(asc("  " .. k), { color = C.label, fontsize = K.font(7) })
        r[2]:setColSpan(2):createText(asc(v), { color = col or C.value, fontsize = K.font(7), wordwrap = true })
    end
    if st then
        kv("Interface build", hub.buildLabel and hub.buildLabel(st.lua) or tostring(st.lua))
        kv("Systems build", st.md or "not reported yet - open a channel once", st.md and C.value or C.grey)
        kv("Model backend", (A.P2BackendSummary and A.P2BackendSummary(st)) or (tostring(st.provider or "?") .. (st.model and ("  /  " .. st.model) or "")))
        if st.save then kv("Save id", st.save, C.grey) end
    else
        kv("Status", "unavailable - the mod interface did not finish loading; reload the UI", C.red)
    end
    if hub.keepScroll then hub.keepScroll("setb_right", rt) end
end

AI_Influence.SettingsBoardDraw = draw
if AIC_Hub_Menu then
    AIC_Hub_Menu.extraTabs = AIC_Hub_Menu.extraTabs or {}
    AIC_Hub_Menu.extraTabs.SETTINGSBOARD = draw
    log("SETTINGS board registered")
else
    log("SETTINGS board NOT registered - the hub is not loaded")
end
log("aic_settings_boardui.lua loaded")
