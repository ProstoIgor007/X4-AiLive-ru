-- aic_world_boardui.lua - SETUP-1 THE WORLD tab, drawn (the approved "AiLive UI - Every Screen" canvas, World artboard; Ken DEC-103
-- 2026-11-04, canvas DEC-109 2026-11-05). The CORPS method, X4's own widgets. Slice 1 draws HOUSE RULES only:
--   left    THE WORLD's pages (only those with a store behind them are drawn: HOUSE RULES today)
--   middle  the four slots as chips, the slot's rules (ON/OFF, EDIT, REMOVE), one edit box + ADD (X4's edit box is single-line)
--   right   WHO HEARS IT, WHAT IT COSTS (an estimate of the words each call carries), whether they hear it yet, ITS SETTING
-- Every fact comes from aic_world.lua (store + pure rules, worldgate). Four tables: with the hub's two, six - under 21.
-- live 274: the editor's table must keep X4's default highlight mode - with highlightMode "off" a click never selects the row,
-- so the edit box never activates and typing goes nowhere (the DOCTRINE board's editor, which works, never sets it).
-- ASCII only in every literal. No button is drawn for what has no store yet (THE GALAXY, FACTS, SECRETS, TRADITIONS, LEADERS,
-- YOUR COMMANDER - later slices of the same canvas).

AI_Influence = AI_Influence or {}

local function log(m) if DebugError then DebugError("[AICHAT][WORLDB] " .. tostring(m)) end end

local ui = AI_Influence._worldUI or { slot = "CONVERSATIONS", draft = nil, editing = nil, msg = nil }
AI_Influence._worldUI = ui
ui.page = ui.page or "HOUSE RULES"   -- 284: HOUSE RULES / PUBLIC FACTS / TRADITIONS
ui.realm = ui.realm or "argon"
ui.leader = ui.leader or "argon"   -- 293

local C = {
    cyan = { r = 79, g = 195, b = 255, a = 100 }, amber = { r = 245, g = 165, b = 36, a = 100 }, red = { r = 226, g = 96, b = 76, a = 100 },
    green = { r = 61, g = 220, b = 132, a = 100 }, grey = { r = 143, g = 182, b = 216, a = 100 }, panel = { r = 7, g = 17, b = 29, a = 100 },
    card = { r = 10, g = 26, b = 43, a = 100 }, head = { r = 13, g = 63, b = 104, a = 100 },
    sel = { r = 26, g = 122, b = 194, a = 100 }, value = { r = 226, g = 240, b = 253, a = 100 },
    label = { r = 143, g = 182, b = 216, a = 100 }, soft = { r = 207, g = 230, b = 251, a = 100 }, clear = { r = 0, g = 0, b = 0, a = 0 },
}

-- who hears each slot (the canvas's words), and the calls that carry it
local WHO = {
    CONVERSATIONS = "Every reply a character gives you: hails, the comms, calls they make to you, negotiations at the table.",
    ORDERS_COMBAT = "Your own officers whenever they talk to you on the comms - answering an order, reporting, arguing a plan.",   -- 279: what is wired
    EVENTS = "The writer of galaxy events, the evening newscast, the vassals' political news and the analyst of faction talks.",   -- 301
    STATEMENTS = "Every faction council, and each realm's envoy in faction-to-faction talks: how they weigh things and word what they say.",   -- 301
}

-- the pages that have a store behind them (the World canvas: THE GALAXY, SECRETS, LEADERS and YOUR COMMANDER come later)
local PAGES = {
    { k = "THE GALAXY", d = "What every character knows of the world, read before anyone speaks." },   -- 286
    { k = "HOUSE RULES", d = "Your own rules for how this galaxy tells its story, such as \"Teladi never miss a mention of profit\"." },
    { k = "PUBLIC FACTS", d = "What anyone in the galaxy may know - your lore, true for everyone." },
    { k = "SECRETS", d = "Classified lore: each secret belongs to one realm, and only those cleared there know it." },   -- 290
    { k = "TRADITIONS", d = "How each people does things: what they find insulting, generous or normal." },
    { k = "FACTION LEADERS", d = "Who speaks for each realm: a head with a name, a character and a voice, who chairs its council." },   -- 293
    { k = "YOUR COMMANDER", d = "Who you are. People know it only as far as word of you has travelled." },   -- 289
    -- CLAUDE COMPANION-SHAPE-1 slice 2b (#265): anyone in your service, named and written (aic_past.lua)
    { k = "YOUR PEOPLE", d = "Anyone in your service: what they are to you, and the past you write for them." },
}
local function pageKey(u)   -- 284: the list a lore page writes; nil for HOUSE RULES
    if u.page == "THE GALAXY" then return "GALAXY" end   -- 286
    if u.page == "PUBLIC FACTS" then return "FACTS" end
    if u.page == "SECRETS" then return "SECRETS" end   -- 290
    if u.page == "FACTION LEADERS" then return "LEAD:" .. tostring(u.leader or "argon") .. ":" .. tostring(u.leadSec or "personality") end   -- 293
    if u.page == "YOUR COMMANDER" then return "CMDR" end   -- 289
    if u.page == "TRADITIONS" then return "TRAD:" .. tostring(u.realm or "argon") end
    return nil
end

-- live 276 (one SAVE, two commits: the rule kept its old text and the new words came in as a second rule): X4 runs a button's
-- click BEFORE the edit box's deactivation, and the typed text reaches us with that deactivation. So ADD/SAVE only ask for a
-- commit (made on the next draw); the deactivation, which carries the text, commits at once and cancels the ask. Enter commits
-- the same way. One gesture, one commit. A click in and out of an empty box commits nothing.
local function commitRule()
    local A, hub = AI_Influence, AIC_Hub_Menu
    ui.pendingCommit = nil
    local text = tostring(ui.draft or "")
    local ok, why
    local key = pageKey(ui)   -- 284: a lore page writes its own list
    if key then
        if ui.editing then ok, why = A.WorldListEdit(key, ui.editing, text)
        elseif key == "SECRETS" then ok, why = A.WorldSecretAdd(text, ui.secFac or "player", ui.secLvl or 2)   -- 290: whose, and its marking
        else ok, why = A.WorldListAdd(key, text) end
    elseif ui.editing then ok, why = A.WorldRuleEdit(ui.slot, ui.editing, text) else ok, why = A.WorldRuleAdd(ui.slot, text) end
    if ok then ui.draft, ui.editing, ui.msg = nil, nil, nil else ui.msg = why or "not kept" end
    if hub and hub.refresh then hub.refresh() end
end
AI_Influence.WorldCommitRule = commitRule   -- the gate drives it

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
        if props.highlightMode == nil then props.highlightMode = "off" elseif props.highlightMode == "default" then props.highlightMode = nil end
        props.backgroundID, props.backgroundColor = "solid", props.backgroundColor or C.panel
        return frame:addTable(cols, props)
    end
    local function head(t, cols, title)
        local r = t:addRow(true, { bgColor = C.head })
        r[1]:setColSpan(cols):createText("  " .. title, { color = C.soft, fontsize = K.font(9) })
    end
    local function line(t, cols, text, col, fs)
        local r = t:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(cols):createText(asc(text), { color = col or C.label, fontsize = fs or K.font(8), wordwrap = true })
        return r
    end
    -- live 275: WorldEnsure calls its callback at once when the rules are already read, so passing a refresh on every draw
    -- redrew the hub every tick (2932 redraws in a minute): the edit box lost focus before a key could land and CLOSE missed.
    -- Ask (and refresh) only while the rules are still being read.
    if A.WorldEnsure and not (A._world and A._world.st) then
        A.WorldEnsure(function() if hub.active and hub.tab == "WORLD" then hub.refresh() end end)
    end
    local st = A._world and A._world.st
    if ui.pendingCommit and st then commitRule() end   -- ADD/SAVE asked and no deactivation carried the text in: commit now
    local gap = SX(12)
    local lw, rw = math.floor(w * 0.20), math.floor(w * 0.27)
    local cw = w - lw - rw - gap * 2
    local cx, rx = x + lw + gap, x + w - rw

    -- ================================================================ LEFT: the pages of THE WORLD
    local nt = tbl(1, { x = x, y = y, width = lw, maxVisibleHeight = h })
    head(nt, 1, "THE WORLD")
    for _, pg in ipairs(PAGES) do   -- 284: a page per store
        local on = (ui.page == pg.k)
        local nr = nt:addRow(true, { bgColor = C.clear })
        nr[1]:createButton({ active = true, bgColor = on and C.sel or C.head, highlightColor = C.sel }):setText(pg.k, { halign = "left", fontsize = K.font(8) })
        nr[1].handlers.onClick = act(function() if ui.page ~= pg.k then ui.page, ui.editing, ui.draft, ui.msg, ui.pendingCommit = pg.k, nil, nil, nil, nil end end)
        if on then line(nt, 1, "  " .. pg.d, C.label, K.font(7)) end
    end
    line(nt, 1, "  Lore and house rules shape how characters speak and report. They never change the dice, money, ships or orders - where they would, the game wins.", C.label, K.font(7))
    if hub.extraTabs and hub.extraTabs.SETUP then   -- SETUP-1: the guide again, whenever the player wants it
        local gr = nt:addRow(true, { bgColor = C.clear })
        gr[1]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel }):setText("OPEN THE SETUP GUIDE", { halign = "center", fontsize = K.font(7) })
        gr[1].handlers.onClick = act(function() hub.tab = "SETUP" end)
        if A.WelcomeDraw and tonumber(A.SETUP and A.SETUP.mode) == 1 then   -- CLAUDE ONBOARD-2: the welcome again, from its first step
            local wr = nt:addRow(true, { bgColor = C.clear })
            wr[1]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel }):setText("RUN THE WELCOME AGAIN", { halign = "center", fontsize = K.font(7) })
            wr[1].handlers.onClick = act(function() A._welcome = { step = 1 }; hub.tab = "SETUP" end)
        end
    end
    if hub.extraTabs and hub.extraTabs.GUIDE and A.GuideShown and A.GuideShown() then   -- CLAUDE (Codex paused) 610 ONBOARD-1
        local gg = nt:addRow(true, { bgColor = C.clear })
        gg[1]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel }):setText("GETTING STARTED", { halign = "center", fontsize = K.font(7) })
        gg[1].handlers.onClick = act(function() hub.tab = "GUIDE" end)
    end
    if hub.extraTabs and hub.extraTabs.GUIDE then   -- RU: the handbook of the mod itself, under the buttons above
        local mg = nt:addRow(true, { bgColor = C.clear })
        mg[1]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel }):setText("MOD GUIDE", { halign = "center", fontsize = K.font(7) })
        mg[1].handlers.onClick = act(function() if A._guideUI then A._guideUI.view = "GUIDE" end; hub.tab = "GUIDE" end)
    end

    -- ================================================================ #265 slice 2b: YOUR PEOPLE (its own branch, drawn by aic_past.lua)
    if ui.page == "YOUR PEOPLE" then
        if A.YoursWorldDraw then
            A.YoursWorldDraw({ frame = frame, tbl = tbl, head = head, line = line, act = act, C = C, K = K, hub = hub,
                                cx = cx, cw = cw, rx = rx, rw = rw, y = y, h = h })
        end
        return
    end

    -- ================================================================ 286: THE GALAXY (its own branch; the lore pages below untouched)
    if ui.page == "THE GALAXY" then
        local mode = tonumber(A.WORLD.galaxyMode) or 1
        local mine = st and type(st.galaxy) == "table"
        local chH = SY(30) + SY(tonumber(Helper.standardButtonHeight) or 33) + SY(6)
        local ht = tbl(4, { x = cx, y = y, width = cw, maxVisibleHeight = chH })
        ht:setColWidthPercent(1, 50); ht:setColWidthPercent(2, 20); ht:setColWidthPercent(3, 15)
        head(ht, 4, "THE GALAXY - WHAT EVERY CHARACTER KNOWS OF THE WORLD")
        local sr = ht:addRow(true, { bgColor = C.clear })
        local state = (mode == 3) and "  OFF: nobody hears it. Your lines stay here."
            or (mode == 2) and "  In use: yours."
            or (mine and "  In use: the written default. Yours is kept below - USE MINE to send it."
                or "  In use: the written default. Change a line and it becomes yours.")
        sr[1]:setColSpan(3):createText(asc(state), { color = (mode == 3) and C.grey or C.label, fontsize = K.font(7), wordwrap = true })
        if mode == 2 then
            sr[4]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel }):setText("USE THE DEFAULT", { halign = "center", fontsize = K.font(7) })
            sr[4].handlers.onClick = act(function() A.WorldGalaxyUse(1) end)
        elseif mode == 1 and mine then
            sr[4]:createButton({ active = true, bgColor = C.sel, highlightColor = C.head }):setText("USE MINE", { halign = "center", fontsize = K.font(7) })
            sr[4].handlers.onClick = act(function() A.WorldGalaxyUse(2) end)
        end
        local gt = tbl(4, { x = cx, y = y + chH + SY(4), width = cw, maxVisibleHeight = h - chH - SY(4), highlightMode = "default" })   -- the edit box needs it
        gt:setColWidthPercent(2, 14); gt:setColWidthPercent(3, 12); gt:setColWidthPercent(4, 14)
        -- 287 GENERATE A DRAFT (the World canvas): the request box, GENERATE, then THE DRAFT with APPLY IT / DISCARD.
        -- X4 runs the button's click before the box hands over its text (live 276): GENERATE only asks, and the box's deactivation
        -- (or the next draw) sends exactly one call. A click in and out of the box never spends a call.
        local GG = A._galaxyGen or {}
        local function runGen()
            ui.pendingGen = nil
            if A.WorldGalaxyGenerate and A.WorldGalaxyGenerate(ui.genAsk) then ui.genAsk = nil end
            if hub.refresh then hub.refresh() end
        end
        if ui.pendingGen and st and not GG.busy then runGen() end
        local gh = gt:addRow(true, { bgColor = C.card })
        gh[1]:setColSpan(4):createText("  GENERATE A DRAFT - DESCRIBE THE GALAXY YOU WANT IN ONE LINE", { color = C.soft, fontsize = K.font(7) })
        local qr = gt:addRow(true, { bgColor = C.clear })
        local qb = qr[1]:setColSpan(3):createEditBox({ height = Helper.standardButtonHeight, maxChars = A.WORLD.MAX_CHARS, selectTextOnActivation = (ui.genAsk == nil),
            defaultText = "e.g. An old, war-weary galaxy where the Teladi run every market" })
        if ui.genAsk ~= nil then qb:setText(asc(ui.genAsk), {}) end
        qr[1].handlers.onTextChanged = function(_, text) if text ~= nil then ui.genAsk = text end end
        qr[1].handlers.onEditBoxDeactivated = function(_, text, tc, conf)
            if text ~= nil then ui.genAsk = text end
            if conf and ui.pendingGen and tostring(ui.genAsk or ""):match("%S") then runGen() end
        end
        qr[4]:createButton({ active = (st ~= nil) and not GG.busy, bgColor = C.sel, highlightColor = C.head })
            :setText(GG.busy and "WRITING..." or "GENERATE", { halign = "center", fontsize = K.font(8) })
        qr[4].handlers.onClick = function() ui.pendingGen = true; hub.refresh() end
        if GG.msg then line(gt, 4, "  " .. tostring(GG.msg), C.red, K.font(7)) end
        if type(GG.draft) == "table" and #GG.draft > 0 then
            local dh = gt:addRow(true, { bgColor = C.head })
            dh[1]:setColSpan(2):createText("  THE DRAFT - NOT IN USE UNTIL YOU APPLY IT", { color = C.amber, fontsize = K.font(7) })
            dh[3]:createButton({ active = true, bgColor = C.sel, highlightColor = C.head }):setText("APPLY IT", { halign = "center", fontsize = K.font(7) })
            dh[3].handlers.onClick = act(function() A.WorldGalaxyApply() end)
            dh[4]:createButton({ active = true, bgColor = C.card, highlightColor = C.sel }):setText("DISCARD", { halign = "center", fontsize = K.font(7) })
            dh[4].handlers.onClick = act(function() A.WorldGalaxyDiscard() end)
            for _, r in ipairs(GG.draft) do line(gt, 4, "  " .. tostring(r.text), C.amber, K.font(8)) end
        end
        local items = st and A.WorldListOf(st, "GALAXY") or {}
        if not st then line(gt, 4, "  Reading the world - a moment.", C.label)
        elseif #items == 0 then line(gt, 4, "  No line here. Write one below, or USE THE DEFAULT.", C.label) end
        for _, r in ipairs(items) do
            local on = r.on ~= false
            local a = gt:addRow(true, { bgColor = (ui.editing == r.id) and C.card or C.clear })
            a[1]:createText(asc("  " .. tostring(r.text) .. (r.def and "   - the written default" or "")), { color = on and C.value or C.grey, fontsize = K.font(8), wordwrap = true })
            a[2]:createButton({ active = true, bgColor = on and C.head or C.panel, highlightColor = C.sel })
                :setText(on and "ON" or "OFF", { halign = "center", color = on and C.green or C.grey, fontsize = K.font(7) })
            a[2].handlers.onClick = act(function() A.WorldListToggle("GALAXY", r.id) end)
            a[3]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel }):setText((ui.editing == r.id) and "CANCEL" or "EDIT", { halign = "center", fontsize = K.font(7) })
            a[3].handlers.onClick = act(function()
                if ui.editing == r.id then ui.editing, ui.draft = nil, nil else ui.editing, ui.draft = r.id, r.text end
                ui.msg = nil
            end)
            a[4]:createButton({ active = true, bgColor = C.card, highlightColor = C.sel }):setText("REMOVE", { halign = "center", fontsize = K.font(7) })
            a[4].handlers.onClick = act(function() A.WorldListRemove("GALAXY", r.id); if ui.editing == r.id then ui.editing, ui.draft = nil, nil end end)
        end
        local er = gt:addRow(true, { bgColor = C.clear })
        local eb = er[1]:setColSpan(3):createEditBox({ height = Helper.standardButtonHeight, maxChars = A.WORLD.MAX_CHARS, selectTextOnActivation = (ui.draft == nil),
            defaultText = "Type a line about the galaxy, e.g. The Boron never fire first" })
        if ui.draft ~= nil then eb:setText(asc(ui.draft), {}) end
        er[1].handlers.onTextChanged = function(_, text) if text ~= nil then ui.draft = text end end
        er[1].handlers.onEditBoxDeactivated = function(_, text, tc, conf)
            if text ~= nil then ui.draft = text end
            if conf and tostring(ui.draft or ""):match("%S") then commitRule()
            elseif conf then ui.pendingCommit = nil end
        end
        er[4]:createButton({ active = st ~= nil, bgColor = C.sel, highlightColor = C.head }):setText(ui.editing and "SAVE" or "ADD", { halign = "center", fontsize = K.font(8) })
        er[4].handlers.onClick = function() ui.pendingCommit = true; hub.refresh() end
        line(gt, 4, ui.msg and ("  Not kept: " .. tostring(ui.msg))
            or ("  One line each, up to " .. A.WORLD.MAX_GALAXY .. ". Every line rides every reply, so keep it to what changes how people talk."),
            ui.msg and C.red or C.label, K.font(7))
        if hub.keepScroll then hub.keepScroll("world_galaxy", gt) end

        local rt = tbl(1, { x = rx, y = y, width = rw, maxVisibleHeight = h })
        head(rt, 1, "WHO READS IT")
        line(rt, 1, "  Every character you talk to, before every reply. Councils and the news do not read it yet.", C.value, K.font(8))
        local heard = A.WorldGalaxyHeard and A.WorldGalaxyHeard()
        line(rt, 1, heard and "  Conversations carry it now." or "  Conversations do not carry it yet. Your lines are kept meanwhile.", heard and C.green or C.amber, K.font(7))
        head(rt, 1, "WHAT IT COSTS")
        local text = st and A.WorldGalaxyText(st, mode) or nil
        local words = text and math.floor(#text / 4 + 0.5) or 0
        line(rt, 1, (words > 0) and ("  About " .. words .. " tokens on every reply. A long galaxy costs on every reply, so keep it short.")
            or "  Nothing: the galaxy is OFF or every line is switched off.", C.soft, K.font(7))
        head(rt, 1, "THE GAME WINS")
        line(rt, 1, "  The game's real state - who owns what, who is at war - is read live and never needs writing here. Where your galaxy differs, the game wins.", C.label, K.font(7))
        head(rt, 1, "ITS SETTING")
        line(rt, 1, "  The galaxy: " .. ((mode == 3) and "OFF" or (mode == 2) and "YOURS" or "WRITTEN DEFAULT"), C.value, K.font(8))
        line(rt, 1, "  SETTINGS > SOCIAL > CONVERSATION. OFF: characters know only the live game state and their own memories.", C.label, K.font(7))
        return
    end

    -- ================================================================ 293: FACTION LEADERS (its own branch; the lore pages below untouched)
    if ui.page == "FACTION LEADERS" then
        local R = A.WORLD.REALMS
        local idx = 1
        for i, id in ipairs(R) do if id == ui.leader then idx = i end end
        ui.leader = R[idx]
        local fac = ui.leader
        local L = st and A.WorldLeaderOf(st, fac)
        local GG = A._leaderGen or { busy = {} }
        local mode = tonumber(A.WORLD.leadersMode) or 1
        local chH = SY(30) + SY(tonumber(Helper.standardButtonHeight) or 33) + SY(6)
        local ht = tbl(4, { x = cx, y = y, width = cw, maxVisibleHeight = chH })
        ht:setColWidthPercent(1, 12); ht:setColWidthPercent(2, 64); ht:setColWidthPercent(3, 12)
        head(ht, 4, "FACTION LEADERS - WHO SPEAKS FOR EACH REALM")
        local sr = ht:addRow(true, { bgColor = C.clear })
        sr[1]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel }):setText("<", { halign = "center", fontsize = K.font(8) })
        sr[1].handlers.onClick = act(function() ui.leader = R[(idx - 2) % #R + 1]; ui.editing, ui.draft, ui.msg = nil, nil, nil end)
        sr[2]:createText(asc(string.upper(A.WorldRealmName(fac)) .. (L and "   - DRAWN UP" or "")), { halign = "center", color = C.value, fontsize = K.font(9) })
        sr[3]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel }):setText(">", { halign = "center", fontsize = K.font(8) })
        sr[3].handlers.onClick = act(function() ui.leader = R[idx % #R + 1]; ui.editing, ui.draft, ui.msg = nil, nil, nil end)
        sr[4]:createText(asc(idx .. " of " .. #R), { halign = "center", color = C.label, fontsize = K.font(7) })
        local lt = tbl(4, { x = cx, y = y + chH + SY(4), width = cw, maxVisibleHeight = h - chH - SY(4), highlightMode = "default" })   -- the edit box needs it
        lt:setColWidthPercent(2, 14); lt:setColWidthPercent(3, 12); lt:setColWidthPercent(4, 14)
        if not st then line(lt, 4, "  Reading the world - a moment.", C.label)
        elseif not L then
            line(lt, 4, GG.busy[fac] and ("  Drawing up the head of " .. A.WorldRealmName(fac) .. " - a moment.")
                or ("  Not drawn up yet. " .. ((mode == 3) and "Faction leaders are OFF: this realm decides by its temperament alone."
                    or "This leader is drawn up the first time you talk with someone of their realm - or now.")), C.label)
            local br = lt:addRow(true, { bgColor = C.clear })
            br[4]:createButton({ active = (not GG.busy[fac]) and mode ~= 3, bgColor = C.sel, highlightColor = C.head })
                :setText(GG.busy[fac] and "DRAWING UP..." or "DRAW UP", { halign = "center", fontsize = K.font(8) })
            br[4].handlers.onClick = act(function() A.WorldLeaderGenerate(fac, true) end)
            if GG.msg then line(lt, 4, "  " .. tostring(GG.msg), C.red, K.font(7)) end
        else
            local nr = lt:addRow(true, { bgColor = C.card })
            nr[1]:setColSpan(4):createText(asc("  " .. tostring(L.name)), { color = C.value, fontsize = K.font(11) })
            line(lt, 4, "  " .. ((tostring(L.post or "") ~= "") and tostring(L.post) or ("Head of " .. A.WorldRealmName(fac))), C.soft, K.font(8))   -- 298 (live 297: a blank post)
            line(lt, 4, "  " .. tostring(L.how or "drawn up") .. " - generated, then yours to edit line by line", C.label, K.font(7))
            -- 295 DRAW UP AGAIN: a second press replaces this head (the old one stays until the new one arrives)
            local armed = (ui.redrawArm == fac)
            local ar = lt:addRow(true, { bgColor = C.clear })
            ar[1]:setColSpan(3):createText(armed and "  Press again to replace this head with a new one - their lines go with them." or "", { color = C.amber, fontsize = K.font(7) })
            ar[4]:createButton({ active = (not GG.busy[fac]) and mode ~= 3, bgColor = armed and C.sel or C.card, highlightColor = C.sel })
                :setText(GG.busy[fac] and "DRAWING UP..." or (armed and "REPLACE" or "DRAW UP AGAIN"), { halign = "center", fontsize = K.font(7) })
            ar[4].handlers.onClick = act(function()
                if ui.redrawArm == fac then ui.redrawArm = nil; A.WorldLeaderGenerate(fac, true, true) else ui.redrawArm = fac end
            end)
            for _, sec in ipairs(A.WORLD.LEAD_SECTIONS) do
                local key = "LEAD:" .. fac .. ":" .. sec.k
                local shr = lt:addRow(true, { bgColor = C.head })
                shr[1]:setColSpan(4):createText("  " .. sec.t, { color = C.soft, fontsize = K.font(7) })
                for _, r in ipairs(A.WorldListOf(st, key)) do
                    local on = r.on ~= false
                    local a = lt:addRow(true, { bgColor = (ui.editing == r.id) and C.card or C.clear })
                    a[1]:createText(asc("  " .. tostring(r.text)), { color = on and C.value or C.grey, fontsize = K.font(8), wordwrap = true })
                    a[2]:createButton({ active = true, bgColor = on and C.head or C.panel, highlightColor = C.sel })
                        :setText(on and "ON" or "OFF", { halign = "center", color = on and C.green or C.grey, fontsize = K.font(7) })
                    a[2].handlers.onClick = act(function() A.WorldListToggle(key, r.id) end)
                    a[3]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel }):setText((ui.editing == r.id) and "CANCEL" or "EDIT", { halign = "center", fontsize = K.font(7) })
                    a[3].handlers.onClick = act(function()
                        if ui.editing == r.id then ui.editing, ui.draft = nil, nil else ui.editing, ui.draft, ui.leadSec = r.id, r.text, sec.k end
                        ui.msg = nil
                    end)
                    a[4]:createButton({ active = true, bgColor = C.card, highlightColor = C.sel }):setText("REMOVE", { halign = "center", fontsize = K.font(7) })
                    a[4].handlers.onClick = act(function() A.WorldListRemove(key, r.id); if ui.editing == r.id then ui.editing, ui.draft = nil, nil end end)
                end
            end
            -- ADD TO: which section the next line joins (X4's edit box is one line)
            local si = 1
            for i, sec in ipairs(A.WORLD.LEAD_SECTIONS) do if sec.k == ui.leadSec then si = i end end
            ui.leadSec = A.WORLD.LEAD_SECTIONS[si].k
            if not ui.editing then
                local tr = lt:addRow(true, { bgColor = C.card })
                tr[1]:createText(asc("  ADD TO: " .. A.WORLD.LEAD_SECTIONS[si].t), { color = C.value, fontsize = K.font(7) })
                tr[2]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel }):setText("<", { halign = "center", fontsize = K.font(8) })
                tr[2].handlers.onClick = act(function() ui.leadSec = A.WORLD.LEAD_SECTIONS[(si - 2) % #A.WORLD.LEAD_SECTIONS + 1].k end)
                tr[3]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel }):setText(">", { halign = "center", fontsize = K.font(8) })
                tr[3].handlers.onClick = act(function() ui.leadSec = A.WORLD.LEAD_SECTIONS[si % #A.WORLD.LEAD_SECTIONS + 1].k end)
            end
            local er = lt:addRow(true, { bgColor = C.clear })
            local eb = er[1]:setColSpan(3):createEditBox({ height = Helper.standardButtonHeight, maxChars = A.WORLD.MAX_CHARS, selectTextOnActivation = (ui.draft == nil),
                defaultText = "Add to this leader: a habit, a grudge, a fear" })
            if ui.draft ~= nil then eb:setText(asc(ui.draft), {}) end
            er[1].handlers.onTextChanged = function(_, text) if text ~= nil then ui.draft = text end end
            er[1].handlers.onEditBoxDeactivated = function(_, text, tc, conf)
                if text ~= nil then ui.draft = text end
                if conf and tostring(ui.draft or ""):match("%S") then commitRule()
                elseif conf then ui.pendingCommit = nil end
            end
            er[4]:createButton({ active = st ~= nil, bgColor = C.sel, highlightColor = C.head }):setText(ui.editing and "SAVE" or "ADD", { halign = "center", fontsize = K.font(8) })
            er[4].handlers.onClick = function() ui.pendingCommit = true; hub.refresh() end
            line(lt, 4, ui.msg and ("  Not kept: " .. tostring(ui.msg)) or ("  Up to " .. A.WORLD.MAX_LEAD_LINES .. " lines a section. Switch a line OFF to keep it without the council reading it."),
                ui.msg and C.red or C.label, K.font(7))
        end
        if hub.keepScroll then hub.keepScroll("world_lead|" .. tostring(fac), lt) end

        local rt = tbl(1, { x = rx, y = y, width = rw, maxVisibleHeight = h })
        head(rt, 1, "WHO READS IT")
        line(rt, 1, "  Their realm's council whenever it decides - the leader chairs it in their own voice - and their people, who speak of their leader when you talk.", C.value, K.font(8))
        local heard = A.WorldLeaderHeard and A.WorldLeaderHeard()
        line(rt, 1, heard and "  Councils carry it now." or "  Councils do not carry it yet. The leaders are kept meanwhile.", heard and C.green or C.amber, K.font(7))
        head(rt, 1, "WHAT IT COSTS")
        local ct = (st and L and mode ~= 3) and A.WorldLeaderCouncilText(st, fac, mode) or nil
        line(rt, 1, ct and ("  About " .. math.floor(#ct / 4 + 0.5) .. " tokens on each of this realm's council calls. Drawing up a leader is one call.")
            or "  Nothing until a leader is drawn up. Drawing one up is one call.", C.soft, K.font(7))
        head(rt, 1, "GENERATE ALL")
        local n, all = 0, #R
        if st then n, all = A.WorldLeaderCount(st) end
        line(rt, 1, "  " .. n .. " of " .. all .. " leaders are drawn up." .. ((n < all) and (" GENERATE ALL makes the other " .. (all - n) .. " now: one call each, started by you, one after another.") or ""), C.label, K.font(7))
        local gr = rt:addRow(true, { bgColor = C.clear })
        local anyBusy = false
        for _ in pairs(GG.busy or {}) do anyBusy = true end
        gr[1]:createButton({ active = st ~= nil and n < all and not anyBusy and mode ~= 3, bgColor = C.sel, highlightColor = C.head })
            :setText(anyBusy and "DRAWING UP..." or "GENERATE ALL", { halign = "center", fontsize = K.font(8) })
        gr[1].handlers.onClick = act(function() A.WorldLeadersAll(true) end)
        line(rt, 1, "  Until a leader exists, the realm decides by its temperament, as it does today.", C.label, K.font(7))
        head(rt, 1, "ITS SETTING")
        line(rt, 1, "  Faction leaders: " .. ((mode == 2) and "ALL AT THE START" or (mode == 3) and "OFF" or "ON FIRST CONTACT"), C.value, K.font(8))
        line(rt, 1, "  SETTINGS > POLITICAL > COUNCILS. OFF: realms decide by temperament alone; no leader is drawn up.", C.label, K.font(7))
        return
    end

    -- ================================================================ 284: PUBLIC FACTS and TRADITIONS (the same three columns)
    if ui.page ~= "HOUSE RULES" then
        local facts = (ui.page == "PUBLIC FACTS")
        local cmdr = (ui.page == "YOUR COMMANDER")   -- 289
        local secrets = (ui.page == "SECRETS")   -- 290
        local key = pageKey(ui)
        local chH = SY(30) + SY(tonumber(Helper.standardButtonHeight) or 33) + SY(6)
        local ht = tbl(4, { x = cx, y = y, width = cw, maxVisibleHeight = chH })
        if cmdr then   -- 289
            head(ht, 4, "YOUR COMMANDER - WHO YOU ARE")
            local sr = ht:addRow(true, { bgColor = C.clear })
            sr[1]:setColSpan(4):createText("  Yours to write. People know it only as far as word of you has travelled; a realm that only knows your name hears your first line.", { color = C.label, fontsize = K.font(7), wordwrap = true })
        elseif secrets then   -- 290
            head(ht, 4, "SECRETS - CLASSIFIED, KNOWN ONLY TO THOSE CLEARED")
            local sr = ht:addRow(true, { bgColor = C.clear })
            sr[1]:setColSpan(4):createText("  Each line names who may know it: a character of that realm cleared to its marking. Nobody else does.", { color = C.label, fontsize = K.font(7), wordwrap = true })
        elseif facts then
            head(ht, 4, "PUBLIC FACTS - WHAT ANYONE MAY KNOW")
            local sr = ht:addRow(true, { bgColor = C.clear })
            sr[1]:setColSpan(4):createText("  Yours to write - true for everyone. Only the facts that touch a conversation are sent.", { color = C.label, fontsize = K.font(7), wordwrap = true })
        else
            ht:setColWidthPercent(1, 12); ht:setColWidthPercent(2, 64); ht:setColWidthPercent(3, 12)
            head(ht, 4, "TRADITIONS - HOW EACH PEOPLE DOES THINGS")
            local R = A.WORLD.REALMS
            local idx = 1
            for i, id in ipairs(R) do if id == ui.realm then idx = i end end
            local sr = ht:addRow(true, { bgColor = C.clear })
            sr[1]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel }):setText("<", { halign = "center", fontsize = K.font(8) })
            sr[1].handlers.onClick = act(function() ui.realm = R[(idx - 2) % #R + 1]; ui.editing, ui.draft, ui.msg = nil, nil, nil end)
            sr[2]:createText(asc(string.upper(A.WorldRealmName(ui.realm))), { halign = "center", color = C.value, fontsize = K.font(9) })
            sr[3]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel }):setText(">", { halign = "center", fontsize = K.font(8) })
            sr[3].handlers.onClick = act(function() ui.realm = R[idx % #R + 1]; ui.editing, ui.draft, ui.msg = nil, nil, nil end)
            sr[4]:createText(asc(idx .. " of " .. #R), { halign = "center", color = C.label, fontsize = K.font(7) })
        end
        local lt = tbl(4, { x = cx, y = y + chH + SY(4), width = cw, maxVisibleHeight = h - chH - SY(4), highlightMode = "default" })   -- the edit box needs it
        lt:setColWidthPercent(2, 14); lt:setColWidthPercent(3, 12); lt:setColWidthPercent(4, 14)
        local items = st and A.WorldListOf(st, key) or {}
        local firstOn   -- 289: the line a realm that only knows your name hears
        if cmdr then for _, r in ipairs(items) do if r.on ~= false then firstOn = r.id; break end end end
        if not st then line(lt, 4, "  Reading the world - a moment.", C.label)
        elseif #items == 0 then
            line(lt, 4, cmdr and "  Your story is not written yet. Add a line below - where you come from, what you did before, what you will not do. Until then nobody hears anything of your past."
                or secrets and "  No secret yet. Pick whose it is and its marking below, then write it in one line."
                or facts and "  No public fact yet. Write one below: something everyone in the galaxy knows, in one line."
                or "  No tradition written for this people. Add one below, or leave it: they speak by their temperament alone.", C.label)
        end
        for _, r in ipairs(items) do
            local on = r.on ~= false
            local a = lt:addRow(true, { bgColor = (ui.editing == r.id) and C.card or C.clear })
            a[1]:createText(asc("  " .. tostring(r.text) .. (r.def and "   - the written default" or "") .. ((cmdr and r.id == firstOn) and "   - your first line" or "") .. (secrets and ("   - " .. A.WorldSecretWho(r)) or "")), { color = on and C.value or C.grey, fontsize = K.font(8), wordwrap = true })
            a[2]:createButton({ active = true, bgColor = on and C.head or C.panel, highlightColor = C.sel })
                :setText(on and "ON" or "OFF", { halign = "center", color = on and C.green or C.grey, fontsize = K.font(7) })
            a[2].handlers.onClick = act(function() A.WorldListToggle(key, r.id) end)
            a[3]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel }):setText((ui.editing == r.id) and "CANCEL" or "EDIT", { halign = "center", fontsize = K.font(7) })
            a[3].handlers.onClick = act(function()
                if ui.editing == r.id then ui.editing, ui.draft = nil, nil else ui.editing, ui.draft = r.id, r.text end
                ui.msg = nil
            end)
            a[4]:createButton({ active = true, bgColor = C.card, highlightColor = C.sel }):setText("REMOVE", { halign = "center", fontsize = K.font(7) })
            a[4].handlers.onClick = act(function() A.WorldListRemove(key, r.id); if ui.editing == r.id then ui.editing, ui.draft = nil, nil end end)
        end
        if secrets and not ui.editing then   -- 290: whose the next secret is and its marking (X4's edit box is one line)
            local SR = { "player" }
            for _, id in ipairs(A.WORLD.REALMS) do SR[#SR + 1] = id end
            local si = 1
            for i, id in ipairs(SR) do if id == ui.secFac then si = i end end
            ui.secFac, ui.secLvl = SR[si], (tonumber(ui.secLvl) == 3) and 3 or 2
            local nr = lt:addRow(true, { bgColor = C.card })
            nr[1]:createText(asc("  NEXT SECRET BELONGS TO: " .. ((ui.secFac == "player") and "YOUR FLEET" or string.upper(A.WorldRealmName(ui.secFac)))), { color = C.value, fontsize = K.font(7) })
            nr[2]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel }):setText("<", { halign = "center", fontsize = K.font(8) })
            nr[2].handlers.onClick = act(function() ui.secFac = SR[(si - 2) % #SR + 1] end)
            nr[3]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel }):setText(">", { halign = "center", fontsize = K.font(8) })
            nr[3].handlers.onClick = act(function() ui.secFac = SR[si % #SR + 1] end)
            nr[4]:createButton({ active = true, bgColor = (ui.secLvl == 3) and C.sel or C.head, highlightColor = C.sel })
                :setText(A.WORLD.MARKS[ui.secLvl], { halign = "center", fontsize = K.font(7) })
            nr[4].handlers.onClick = act(function() ui.secLvl = (ui.secLvl == 3) and 2 or 3 end)
        end
        local er = lt:addRow(true, { bgColor = C.clear })
        local eb = er[1]:setColSpan(3):createEditBox({ height = Helper.standardButtonHeight, maxChars = A.WORLD.MAX_CHARS, selectTextOnActivation = (ui.draft == nil),
            defaultText = cmdr and "Type a line about yourself, e.g. Born on Argon Prime, served in the Argon navy"
                or secrets and "Type the secret, e.g. The Ministry is quietly buying up the Company's debts" or facts and "Type a fact, e.g. The Teladi Company sells to anyone who pays" or "Type a tradition of this people, in one line" })
        if ui.draft ~= nil then eb:setText(asc(ui.draft), {}) end
        er[1].handlers.onTextChanged = function(_, text) if text ~= nil then ui.draft = text end end
        er[1].handlers.onEditBoxDeactivated = function(_, text, tc, conf)
            if text ~= nil then ui.draft = text end
            if conf and tostring(ui.draft or ""):match("%S") then commitRule()
            elseif conf then ui.pendingCommit = nil end
        end
        er[4]:createButton({ active = st ~= nil, bgColor = C.sel, highlightColor = C.head }):setText(ui.editing and "SAVE" or "ADD", { halign = "center", fontsize = K.font(8) })
        er[4].handlers.onClick = function() ui.pendingCommit = true; hub.refresh() end
        line(lt, 4, ui.msg and ("  Not kept: " .. tostring(ui.msg))
            or (secrets and ("  One line each, up to " .. A.WORLD.MAX_SECRETS .. ". Switch a secret OFF to keep it without anyone knowing it."))
            or (cmdr and ("  One line each, up to " .. A.WORLD.MAX_CMDR .. ". Your first line that is ON is your headline: a realm that only knows your name hears just that."))
            or ("  One line each, up to " .. (facts and A.WORLD.MAX_FACTS or A.WORLD.MAX_TRAD) .. (facts and "" or " for this people") .. ". Switch a line OFF to keep it without using it."),
            ui.msg and C.red or C.label, K.font(7))
        if hub.keepScroll then hub.keepScroll("world_lore|" .. tostring(key), lt) end
        if secrets then   -- 290: SECRETS' right column
            local rt = tbl(1, { x = rx, y = y, width = rw, maxVisibleHeight = h })
            local nobody = tonumber(A.WORLD.secretsMode) == 2
            head(rt, 1, "WHO READS IT")
            line(rt, 1, "  Only a character of the secret's realm whose clearance reaches its marking - your own officers for your fleet's secrets. Three at most a reply, the most classified first.", C.value, K.font(8))
            local heard = A.WorldSecretsHeard and A.WorldSecretsHeard()
            line(rt, 1, heard and "  Conversations carry it now." or "  Conversations do not carry it yet. Your secrets are kept meanwhile.", heard and C.green or C.amber, K.font(7))
            head(rt, 1, "HOW A SECRET GETS OUT")
            line(rt, 1, "  The way any secret does: a cleared character may tell you - out of trust, for a price or under pressure - or deflect and deny, as their character would.", C.label, K.font(7))
            head(rt, 1, "NOT INTELLIGENCE")
            line(rt, 1, "  A secret is your lore. It never becomes a sighting, a report or intelligence to trade - what really happens in the game reaches people as news and intelligence, and the game wins.", C.label, K.font(7))
            head(rt, 1, "WHAT IT COSTS")
            local most = 0
            if st and not nobody then
                local per = {}
                for _, r in ipairs(A.WorldListOf(st, "SECRETS")) do
                    if r.on ~= false then local f = tostring(r.fac or ""); per[f] = per[f] or {}; per[f][#per[f] + 1] = #tostring(r.text or "") + 14 end
                end
                for _, l in pairs(per) do
                    table.sort(l, function(a, b) return a > b end)
                    local t = 0
                    for i = 1, math.min(#l, A.WORLD.SEND_SECRETS) do t = t + l[i] end
                    if t > most then most = t end
                end
                if most > 0 then most = math.floor((most + 300) / 4 + 0.5) end
            end
            line(rt, 1, (most == 0) and "  Nothing: no secret is sent."
                or ("  From nothing to about " .. most .. " tokens a reply: only a cleared character's own secrets are sent."), C.soft, K.font(7))
            head(rt, 1, "ITS SETTING")
            line(rt, 1, "  Who may know a secret: " .. (nobody and "NOBODY" or "BY CLEARANCE"), C.value, K.font(8))
            line(rt, 1, "  SETTINGS > POLITICAL > ESPIONAGE. NOBODY: the secrets stay on this page and are never told to anyone.", C.label, K.font(7))
            return
        end
        if cmdr then   -- 289: YOUR COMMANDER's right column - who has heard of you, realm by realm (fog of war: the unmet only counted)
            local rt = tbl(1, { x = rx, y = y, width = rw, maxVisibleHeight = h })
            local mode = tonumber(A.WORLD.cmdrMode) or 1
            head(rt, 1, "WHO READS IT")
            line(rt, 1, "  Anyone you speak to - but only as much of your story as has reached their people. Your own crew know all of it.", C.value, K.font(8))
            local heard = A.WorldCmdrHeard and A.WorldCmdrHeard()
            line(rt, 1, heard and "  Conversations carry it now." or "  Conversations do not carry it yet. Your lines are kept meanwhile.", heard and C.green or C.amber, K.font(7))
            head(rt, 1, "WHO HAS HEARD OF YOU")
            if mode == 3 then line(rt, 1, "  Nobody: your story is switched OFF.", C.label, K.font(7))
            elseif mode == 2 then line(rt, 1, "  Everyone you speak to knows your whole story - except the Xenon and the Kha'ak, who never will.", C.label, K.font(7))
            else
                local facs, known
                pcall(function() facs = A.HubFactions and A.HubFactions() end)
                if type(IsFactionKnown) == "function" then known = function(id) local ok, k = pcall(IsFactionKnown, id); return ok and k == true end end
                local rows, _, never = A.WorldCmdrHeardBy(facs, known, A._initIndex, mode)
                if #rows == 0 then line(rt, 1, "  Nobody yet: you have not met any realm.", C.label, K.font(7)) end
                local part = {}   -- 290 (live 289): the whole story realm by realm with its reason; the rest on one line
                for _, r in ipairs(rows) do
                    if r.reach == "FULL" then line(rt, 1, "  " .. r.name .. " - your whole story (" .. r.why .. ")", C.value, K.font(7))
                    else part[#part + 1] = r.name end
                end
                if #part > 0 then line(rt, 1, "  Your name and first line: " .. table.concat(part, ", ") .. ".", C.soft, K.font(7)) end
                if never > 0 then line(rt, 1, "  " .. never .. ((never == 1) and " realm you have not met: nothing yet." or " realms you have not met: nothing yet."), C.label, K.font(7)) end
                line(rt, 1, "  The Xenon and the Kha'ak: nothing, and they never will.", C.label, K.font(7))
            end
            head(rt, 1, "WHAT IT COSTS")
            local most = (st and mode ~= 3) and A.WorldCmdrMax(st) or 0
            line(rt, 1, (most == 0) and "  Nothing: no line of yours is sent."
                or ("  From nothing to about " .. most .. " tokens a reply: only what has reached that character is sent."), C.soft, K.font(7))
            head(rt, 1, "ITS SETTING")
            line(rt, 1, "  Your story spreads: " .. ((mode == 2) and "EVERYONE KNOWS IT" or (mode == 3) and "OFF" or "AS WORD TRAVELS"), C.value, K.font(8))
            line(rt, 1, "  SETTINGS > SOCIAL > CONVERSATION. EVERYONE KNOWS IT: every character knows all of it. OFF: nobody hears it; it stays here.", C.label, K.font(7))
            return
        end

        local rt = tbl(1, { x = rx, y = y, width = rw, maxVisibleHeight = h })
        head(rt, 1, "WHO READS IT")
        line(rt, 1, facts and "  Any character a fact touches, when they talk to you: one that names their realm or a realm you name, or shares a word with what you say or where they are."
            or "  Characters of that people when they talk to you, and anyone you name that people to. Your own crew speak for themselves.", C.value, K.font(8))
        local heard = A.WorldLoreHeard and A.WorldLoreHeard()
        line(rt, 1, heard and "  Conversations carry it now." or "  Conversations do not carry it yet. Your lines are kept meanwhile.", heard and C.green or C.amber, K.font(7))
        head(rt, 1, "WHAT IT COSTS")
        local most = (st and A.WORLD.loreOn ~= false) and A.WorldLoreMax(st) or 0
        line(rt, 1, (A.WORLD.loreOn == false) and "  Nothing: public facts and traditions are switched OFF."
            or ("  From nothing to about " .. most .. " tokens a reply: only the lines that touch the conversation are sent - four facts and three traditions at most."), C.soft, K.font(7))
        head(rt, 1, facts and "NOT THE SAME AS NEWS" or "WHERE THEY SHOW")
        line(rt, 1, facts and "  Public facts are your lore. What actually happens in the game reaches people as news, at the speed news travels."
            or "  In how characters speak and what they find insulting, generous or normal. A tradition never changes the dice or the price rules.", C.label, K.font(7))
        head(rt, 1, "ITS SETTING")
        line(rt, 1, "  Public facts and traditions: " .. ((A.WORLD.loreOn ~= false) and "ON" or "OFF"), C.value, K.font(8))
        line(rt, 1, "  SETTINGS > SOCIAL > CONVERSATION. OFF: the lists stay here, but nobody reads them.", C.label, K.font(7))
        return
    end

    -- ================================================================ MIDDLE: the slot's rules and the editor
    -- the slot chips: a table of their own, four equal cells (live 274: sharing the rules' columns cut "ORDERS AND COMB...")
    -- live 275: rowH(1) + the unscaled button height clipped the chip row out of sight - the button height is scaled as the hub's
    -- own tab strip does it, and the title row gets its own room
    local chH = SY(30) + SY(tonumber(Helper.standardButtonHeight) or 33) + SY(6)
    local ht = tbl(4, { x = cx, y = y, width = cw, maxVisibleHeight = chH })
    ht:setColWidthPercent(1, 25); ht:setColWidthPercent(2, 25); ht:setColWidthPercent(3, 25)
    head(ht, 4, "HOUSE RULES")
    local sr = ht:addRow(true, { bgColor = C.clear })
    for i, slot in ipairs(A.WORLD.SLOTS) do
        local on = (ui.slot == slot)
        local n = st and #A.WorldRulesOf(st, slot) or 0
        sr[i]:createButton({ active = true, bgColor = on and C.sel or C.head, highlightColor = C.sel })
            :setText(asc(A.WORLD.SLOT_NAME[slot] .. "  " .. n), { halign = "center", color = C.value, fontsize = K.font(7) })
        sr[i].handlers.onClick = act(function() ui.slot = slot; ui.editing = nil; ui.msg = nil end)
    end
    local mt = tbl(4, { x = cx, y = y + chH + SY(4), width = cw, maxVisibleHeight = h - chH - SY(4), highlightMode = "default" })   -- the edit box needs it
    mt:setColWidthPercent(2, 14); mt:setColWidthPercent(3, 12); mt:setColWidthPercent(4, 14)
    local rules = st and A.WorldRulesOf(st, ui.slot) or {}
    if not st then line(mt, 4, "  Reading your house rules - a moment.", C.label)
    elseif #rules == 0 then line(mt, 4, "  No rule here yet. Write one below: one line, in your own words.", C.label) end
    for _, r in ipairs(rules) do
        local on = r.on ~= false
        local a = mt:addRow(true, { bgColor = (ui.editing == r.id) and C.card or C.clear })
        a[1]:createText(asc("  " .. tostring(r.text)), { color = on and C.value or C.grey, fontsize = K.font(8), wordwrap = true })
        a[2]:createButton({ active = true, bgColor = on and C.head or C.panel, highlightColor = C.sel })
            :setText(on and "ON" or "OFF", { halign = "center", color = on and C.green or C.grey, fontsize = K.font(7) })
        a[2].handlers.onClick = act(function() A.WorldRuleToggle(ui.slot, r.id) end)
        a[3]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel }):setText((ui.editing == r.id) and "CANCEL" or "EDIT", { halign = "center", fontsize = K.font(7) })
        a[3].handlers.onClick = act(function()
            if ui.editing == r.id then ui.editing, ui.draft = nil, nil else ui.editing, ui.draft = r.id, r.text end
            ui.msg = nil
        end)
        a[4]:createButton({ active = true, bgColor = C.card, highlightColor = C.sel }):setText("REMOVE", { halign = "center", fontsize = K.font(7) })
        a[4].handlers.onClick = act(function() A.WorldRuleRemove(ui.slot, r.id); if ui.editing == r.id then ui.editing, ui.draft = nil, nil end end)
    end
    local er = mt:addRow(true, { bgColor = C.clear })
    local eb = er[1]:setColSpan(3):createEditBox({ height = Helper.standardButtonHeight, maxChars = A.WORLD.MAX_CHARS, selectTextOnActivation = (ui.draft == nil),
        defaultText = "Type a rule, e.g. Teladi never miss a chance to mention profit" })
    -- live 276: defaultText is only a placeholder (typing replaced it) - EDIT puts the rule's own words IN the box to change
    if ui.draft ~= nil then eb:setText(asc(ui.draft), {}) end
    er[1].handlers.onTextChanged = function(_, text) if text ~= nil then ui.draft = text end end
    er[1].handlers.onEditBoxDeactivated = function(_, text, tc, conf)
        if text ~= nil then ui.draft = text end
        if conf and tostring(ui.draft or ""):match("%S") then commitRule()
        elseif conf then ui.pendingCommit = nil end   -- in and out of an empty box: nothing to keep, no complaint
    end
    er[4]:createButton({ active = st ~= nil, bgColor = C.sel, highlightColor = C.head }):setText(ui.editing and "SAVE" or "ADD", { halign = "center", fontsize = K.font(8) })
    er[4].handlers.onClick = function() ui.pendingCommit = true; hub.refresh() end   -- committed on the next draw unless the box commits first
    line(mt, 4, ui.msg and ("  Not kept: " .. tostring(ui.msg))
        or ("  One line per rule, up to " .. A.WORLD.MAX_PER_SLOT .. " a slot. Switch a rule OFF to keep it without using it."),
        ui.msg and C.red or C.label, K.font(7))
    if hub.keepScroll then hub.keepScroll("world_rules|" .. tostring(ui.slot), mt) end

    -- ================================================================ RIGHT: who hears it, what it costs, the setting
    local rt = tbl(1, { x = rx, y = y, width = rw, maxVisibleHeight = h })
    head(rt, 1, "WHO HEARS IT")
    line(rt, 1, "  " .. WHO[ui.slot], C.value, K.font(8))
    local heard = A.WorldHeardIn and A.WorldHeardIn(ui.slot)
    line(rt, 1, heard and "  They hear these rules on every call of theirs."
        or "  They do not hear these rules yet: this kind of call has not been opened to house rules. Your rules are kept meanwhile.",
        heard and C.green or C.amber, K.font(7))
    head(rt, 1, "WHAT IT COSTS")
    local text = st and A.WorldRulesText(st, ui.slot, A.WORLD.rulesOn ~= false) or nil   -- live 277: OFF sends nothing, so it costs nothing
    local words = text and math.floor(#text / 4 + 0.5) or 0   -- about four letters a token: an estimate, never a bill
    line(rt, 1, (words > 0) and ("  About " .. words .. " tokens on every call that hears it. Switched-off rules cost nothing.")
        or ((A.WORLD.rulesOn == false) and "  Nothing: house rules are switched OFF." or "  Nothing: no rule of this slot is on."), C.soft, K.font(7))
    head(rt, 1, "ITS SETTING")
    line(rt, 1, "  House rules: " .. ((A.WORLD.rulesOn ~= false) and "ON" or "OFF"), C.value, K.font(8))
    line(rt, 1, "  SETTINGS > SOCIAL > CONVERSATION. OFF: nobody hears them; your rules stay here.", C.label, K.font(7))
end

AI_Influence.WorldBoardDraw = draw
if AIC_Hub_Menu then
    AIC_Hub_Menu.extraTabs = AIC_Hub_Menu.extraTabs or {}
    AIC_Hub_Menu.extraTabs.WORLD = draw
    log("WORLD tab registered")
else
    log("WORLD tab NOT registered - the hub is not loaded")
end
log("aic_world_boardui.lua loaded")
