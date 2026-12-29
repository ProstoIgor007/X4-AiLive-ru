-- aic_hudstrip.lua - SPEC-503 PHASE 1b: THE ALWAYS-VISIBLE BATTLE-TRACKER STRIP (#578).
--
-- Ken: "a dedicated UI element that is visible to the player in game that shows what ships are tasked or delegated and
-- their ranks/actions like a battle tracker". Phase 1 is the full FLEET tab; this is the strip that stays on screen
-- while flying: one line per commanding officer - his ship, who he is, how many ships under him, how many sit IDLE
-- (red), hostiles near him (amber), what he is doing. Same data as the tracker (MD Tracker_req snapshot), no new reads.
--
-- How it stays out of the way (vanilla ego_helptext draws tutorial hints in flight the same way, helptext.lua 455-466):
-- playerControls = true (the ship still flies), keepHUDVisible / keepCrosshairVisible, no blur, no start animation,
-- no standard buttons. Toggle: "sim hud" in any AiLive channel.
-- Its own file: aic_uix.lua is past the editor limit (new-subsystems-get-their-own-file).

AI_Influence = AI_Influence or {}

local Helper = rawget(_G, "Helper")
local function refreshHelper() if not Helper then Helper = rawget(_G, "Helper") end return Helper end

local function log(msg)
    if DebugError then DebugError("[AICHAT][HUD] " .. tostring(msg)) end
end

-- the FLEET tab's tokens (design_handoff 1j): green ship, blue label, red idle, amber threat, light value
local TOK = {
    panel = { r = 3, g = 10, b = 18, a = 72 },
    head  = { r = 143, g = 182, b = 216, a = 100 },
    ship  = { r = 70, g = 217, b = 92, a = 100 },
    label = { r = 143, g = 182, b = 216, a = 100 },
    value = { r = 226, g = 240, b = 253, a = 100 },
    bad   = { r = 226, g = 96, b = 76, a = 100 },
    warn  = { r = 255, g = 176, b = 84, a = 100 },
    headBg = { r = 13, g = 63, b = 104, a = 85 },   -- UI-18 the Hud board's header strip (rgba(13,63,104,0.85))
}

-- ---------------------------------------------------------------- pure (trackergate_test.py)

-- the strip's lines from a TrackerParse snapshot: officers in command order, at most `max`
function AI_Influence.HudStripLines(snap, max)
    local out = {}
    if type(snap) ~= "table" or not AI_Influence.TrackerRows then return out end
    local under, idle = {}, {}
    for _, s in ipairs(snap.ships or {}) do
        under[s.cmdr] = (under[s.cmdr] or 0) + 1
        if s.idle then idle[s.cmdr] = (idle[s.cmdr] or 0) + 1 end
    end
    local host = {}
    for _, h in ipairs(snap.hostiles or {}) do
        local cur = host[h.cmdr]
        if not cur then host[h.cmdr] = { n = h.n or 0, km = h.km or 0 }
        else cur.n = cur.n + (h.n or 0); if (h.km or 0) < cur.km then cur.km = h.km end end
    end
    for _, r in ipairs(AI_Influence.TrackerRows(snap)) do
        if r.kind == "officer" and #out < (max or 4) then
            local o = r.data
            -- #627 SPEC-626 V1: a veteran crew wears its badge on the battle tracker
            local badge = (AI_Influence.VET_ENABLED ~= false and AI_Influence.VetBadge) and AI_Influence.VetBadge(AI_Influence.VetParse(o.vet)) or ""
            out[#out + 1] = { depth = r.depth, ship = tostring(o.name) .. " " .. tostring(o.id) .. (badge ~= "" and (" [" .. badge .. "]") or ""), who = o.pilot,
                              n = under[o.id] or 0, idle = idle[o.id] or 0, order = o.order,
                              host = host[o.id] and host[o.id].n or 0, km = host[o.id] and host[o.id].km or 0,
                              mandate = (o.state == "active"),
                              need = AI_Influence.ReinfNeedFor and AI_Influence.ReinfNeedFor(o.id) or 0 }   -- #623
        end
    end
    return out
end

-- what the right-hand cell says, and in which colour: a threat first, then idle ships, then the order
function AI_Influence.HudStripStatus(l)
    if (l.host or 0) > 0 then return l.host .. " hostile" .. (l.host > 1 and "s" or "") .. " " .. math.floor(l.km or 0) .. "km", "warn" end
    if (l.idle or 0) > 0 then return l.idle .. " IDLE", "bad" end
    if (l.need or 0) > 0 then return "short " .. l.need, "warn" end   -- #623 open losses, not yet made good
    return tostring(l.order or "none"), "value"
end

-- ---------------------------------------------------------------- the strip

AIC_Hud_Strip = {
    name = "AIC_HudStrip",
    layer = 1,              -- vanilla's helptext layer: below the conversation overlay (4) and the hub (4)
    active = false,
    enabled = false,
}
local strip = AIC_Hud_Strip
local releaseView   -- forward: onCloseElement (above its definition) calls it; a later `local function` would be a nil global here

local function font(size)
    local ok, v = pcall(function() return Helper.scaleFont("Zekton", size) end)
    if ok and type(v) == "number" and v > 0 then return v end
    return size
end

function strip.display()
    refreshHelper()
    if not Helper then log("display ABORT: Helper nil"); return end
    if strip.frame then Helper.clearDataForRefresh(strip, strip.layer) end
    local vw = Helper.viewWidth or 1920
    local vh = Helper.viewHeight or 1080
    -- UI-18 D2 (approved canvas, Hud board): YOUR COMMANDERS on the left, the notice stack on the right, one frame across the
    -- top band (no background of its own: only its two tables draw), clear of X4's target info (top centre), ship status
    -- (bottom centre) and messages (bottom left). Two tables: the engine's 21 is shared by every open frame (live 18537).
    local w = math.floor(vw * 0.29)
    local nw = math.floor(vw * 0.27)
    local x, y = math.floor(vw * 0.012), math.floor(vh * 0.10)
    local fw = vw - 2 * x
    -- 901 PERF (live A/B on 900: Flight notices OFF 22.2 FPS vs ON 18.6 - ~9 ms a frame with no redraws at all): the frame
    -- spanned the whole top band even when only the notice stack shows. Without YOUR COMMANDERS it covers the stack's column
    -- only, and is shorter; the stack table then sits at x 0 of that frame.
    local fx, fh = x, math.floor(vh * 0.40)
    if not strip.enabled then fx, fw, fh = x + fw - nw, nw, math.floor(vh * 0.30) end
    strip.frame = Helper.createFrameHandle(strip, {
        x = fx, y = y, width = fw, height = fh, layer = strip.layer,
        standardButtons = {}, playerControls = true, keepHUDVisible = true, keepCrosshairVisible = true,
        -- #578b NOT the mini widget system: live, it drew only the first cell of the first row (no panel, no lines);
        -- vanilla helptext uses it only for its single-text case
        blurBackground = false, startAnimation = false,
        enableDefaultInteractions = false, exclusiveInteractions = false, closeOnUnhandledClick = false,
    })
    local A = AI_Influence
    local function plainOrder(o) o = tostring(o or ""); return ((A.ORDER_WORDS and A.ORDER_WORDS[o]) or (o ~= "" and o:lower()) or "no orders") end
    -- ---------------------------------------------------------------- YOUR COMMANDERS (the battle strip, restyled)
    if strip.enabled then
        local t = strip.frame:addTable(5, { tabOrder = 0, x = 0, y = 0, width = w, highlightMode = "off",
                                            backgroundID = "solid", backgroundColor = TOK.panel })
        t:setColWidthPercent(1, 24); t:setColWidthPercent(2, 46); t:setColWidthPercent(3, 10); t:setColWidthPercent(4, 10)
        local hr = t:addRow(false, { bgColor = TOK.headBg })
        hr[1]:setColSpan(2):createText("YOUR COMMANDERS", { color = TOK.value, fontsize = font(9) })
        hr[4]:setColSpan(2):createText("CTRL+SHIFT+J", { color = TOK.label, fontsize = font(7), halign = "right" })
        local cr = t:addRow(false, {})
        for i, c in ipairs({ "SHIP", "OFFICER - DOING", "UNDER", "IDLE", "HOSTILE" }) do cr[i]:createText(c, { color = TOK.label, fontsize = font(7) }) end
        local lines = A.HudStripLines(A._tracker, 4)
        if #lines == 0 then
            local r = t:addRow(false, {})
            r[1]:setColSpan(5):createText("no officer commands ships yet", { color = TOK.label, fontsize = font(9) })
        end
        for _, l in ipairs(lines) do
            local r = t:addRow(false, {})
            local sid = tostring(l.ship):match("(%u%u%u%-%d%d%d)") or tostring(l.ship)
            r[1]:createText(string.rep(" ", l.depth) .. sid, { color = TOK.ship, fontsize = font(9) })
            r[2]:createText(tostring(l.who or "") .. " - " .. plainOrder(l.order), { color = TOK.value, fontsize = font(9) })
            r[3]:createText(tostring(l.n or 0), { color = TOK.value, fontsize = font(9) })
            r[4]:createText(tostring(l.idle or 0), { color = ((l.idle or 0) > 0) and TOK.bad or TOK.label, fontsize = font(9) })
            r[5]:createText(tostring(l.host or 0), { color = ((l.host or 0) > 0) and TOK.warn or TOK.label, fontsize = font(9) })
        end
    end
    -- ---------------------------------------------------------------- NOTICES (aic_hudnotices.lua): newest on top, at most 4
    local notices = strip.notices and strip.notices() or {}
    if #notices > 0 then
        local VERB = { ["WAITING ON YOU"] = TOK.warn, DONE = TOK.ship, REFUSED = TOK.bad, FAILED = TOK.bad, LOSS = TOK.label,
                       CANCELLED = TOK.label, ["NOT CONFIRMED"] = TOK.label, ["INCOMING CALL"] = TOK.warn,
                       ["INCOMING CALL - URGENT"] = TOK.bad, ["WAITING TO CALL"] = TOK.label, PROCLAMATION = TOK.warn }
        local nt = strip.frame:addTable(2, { tabOrder = 0, x = fw - nw, y = 0, width = nw, highlightMode = "off",
                                             backgroundID = "solid", backgroundColor = TOK.panel })
        nt:setColWidthPercent(1, 28)
        local hr = nt:addRow(false, { bgColor = TOK.headBg })
        hr[1]:createText("NOTICES", { color = TOK.value, fontsize = font(9) })
        local th = A.HubThink and A.LLM_BUDGET and A.BudgetWindowUsed and A.HubThink(A.BudgetWindowUsed(), A.LLM_BUDGET.HOUR)
        hr[2]:createText(th and ("THINKING " .. th.text) or "", { color = TOK.label, fontsize = font(7), halign = "right" })
        for _, n in ipairs(notices) do
            local r = nt:addRow(false, {})
            r[1]:createText(" " .. n.verb, { color = VERB[n.verb] or TOK.label, fontsize = font(8) })
            r[2]:createText(tostring(n.title), { color = TOK.value, fontsize = font(9), wordwrap = true })
            local r2 = nt:addRow(false, {})
            r2[1]:createText(" ", { fontsize = font(7) })
            r2[2]:createText(tostring(n.text or ""), { color = TOK.label, fontsize = font(7), wordwrap = true })
        end
    end
    strip.frame:display()
    -- #578k say whether the engine actually took the view (a silent non-display is the house failure mode)
    if not strip._shownOnce then
        local up = false
        for _, v in ipairs((View and View.menus) or {}) do if v.name == strip.name then up = true break end end
        log("display: view " .. (up and "registered" or "NOT registered"))
        if up then strip._shownOnce = true end
    end
end

-- #578f is any OTHER Helper view (the map, a conversation, the hub) on screen? Read from the engine's view registry
-- (viewhelper.lua View.menus: { name, type } per registered view) - every addon's views, vanilla's included. Live: a
-- scan of the addon `Menus` table saw only AiLive's own menus, so the strip was drawn over the open map.
-- UI-18 live 172: vanilla re-opens its in-flight menu bar (TopLevelMenu, menu_toplevel.lua) whenever a menu closes in flight
-- (helper.lua closeMenu, allowAutoMenu) - it is part of the flight view, not a menu over it. Counted, the strip stayed down
-- after every conversation and its notices never showed.
local IN_FLIGHT = { TopLevelMenu = true }
local function aMenuIsShown()
    -- measured live (#578g): entries are named by MENU ("AIC_HudStrip", "MapMenu"), not by Helper layer
    local own = strip.name
    for _, v in ipairs((View and View.menus) or {}) do
        if type(v) == "table" and v.type == "Helper" and v.name ~= own and not v.minimized and not IN_FLIGHT[v.name] then return true end
    end
    return false
end
AI_Influence.HudStripOthersUp = aMenuIsShown

-- #578c driven by AiLive's own 1 s poll (MD AIChat.poll): a frame shown WITHOUT OpenMenu gets no Helper onUpdate
-- (helper.lua sets onUpdateHandler only in showMenu). Opening any menu clears every Helper view (View.clearMenus), so
-- while the strip is ON and was cleared, it comes back as soon as no menu is shown.
function strip.tick()
    if not strip._hydrated then
        strip._hydTicks = (strip._hydTicks or 0) + 1
        if strip._hydTicks >= 5 then strip.hydrate() end   -- after load, once the card bridge is up (warneed pattern)
    end
    -- UI-18 D2: the frame is up while YOUR COMMANDERS is ON, or while a notice stands on the stack (Flight notices ON)
    local list = strip.notices and strip.notices() or {}
    local nsig, hsig = "", ""
    -- a call's countdown changes every second: its text is part of the signature, so the card redraws as it counts down
    -- 900 PERF (live profile 899: 125 full redraws in 51 s while a call rang - a frame rebuild costs the engine far more than its
    -- 0.75 ms of Lua): a NEW or GONE notice redraws at once; a ringing call's countdown text redraws at most every 5 s
    for _, n in ipairs(list) do
        hsig = hsig .. tostring(n.verb) .. tostring(n.title) .. "|"
        nsig = nsig .. tostring(n.verb) .. tostring(n.title) .. (n.call and tostring(n.text) or "") .. "|"
    end
    local rnow = (GetCurRealTime and GetCurRealTime()) or 0
    if hsig ~= (strip._noticeHardSig or "") then
        strip._noticeHardSig, strip._noticeSig, strip._refresh = hsig, nsig, true
    elseif nsig ~= (strip._noticeSig or "") and rnow - (tonumber(strip._countAt) or 0) >= 5 then
        strip._noticeSig, strip._refresh, strip._countAt = nsig, true, rnow
    end
    if not strip.enabled and #list == 0 then
        if strip.active then strip.close() end
        return
    end
    -- #578g measure, don't guess: what the view registry actually holds, logged whenever it changes
    local okV, sig = pcall(function()
        local t = {}
        for _, v in ipairs((View and View.menus) or {}) do t[#t + 1] = tostring(v.name) .. ":" .. tostring(v.type) .. (v.minimized and "(min)" or "") end
        return (View and "views=" or "View=nil ") .. table.concat(t, ",")
    end)
    if okV and sig ~= strip._lastViews then strip._lastViews = sig; log("VIEWS " .. sig) end
    if not strip.active then
        -- #578e while the strip is down, ANY Helper view on screen is someone else's (the map, a conversation):
        -- View.hasMenu is the engine's own answer (helper.lua uses it the same way). Live: the `shown` flag alone
        -- missed the map and the strip was drawn back over it.
        -- (#578h no View.hasMenu fallback: it counted the strip's own lingering entry and kept it down for good)
        local busy = aMenuIsShown()
        -- #578k registered first: live, after a reload the restored strip was 'shown' into nothing (views stayed empty)
        if not busy then strip._openRequested = true; strip.ensureRegistered(); strip.onShowMenu() end
        return
    end
    -- #578d a menu on screen (a conversation, the hub) owns that space: live, the strip sat on the channel's sidebar.
    -- Step aside; tick() brings it back when the menu closes.
    if aMenuIsShown() then strip.close(); return end
    if not strip._ticked then strip._ticked = true; log("tick running") end
    local okT, t = pcall(function() return GetCurTime and GetCurTime() end)
    t = (okT and tonumber(t)) or 0
    -- the same snapshot the FLEET tab reads, every 10 s while the strip is up
    if AI_Influence.TrackerRequest and t > 0 and (t - (tonumber(strip._asked) or 0)) >= 10 then
        strip._asked = t
        pcall(AI_Influence.TrackerRequest)
    end
    if strip._refresh then strip._refresh = nil; strip.display() end
end
AI_Influence.HudStripTick = strip.tick

-- Helper's view close callback (another menu opening): #578i release the view too - live, only marking it inactive left
-- the entry registered and the strip drawn over the map. tick() brings it back when no menu is up.
function strip.onCloseElement()
    refreshHelper()
    if strip.active then releaseView("another menu opened") end
    strip.cleanup()
end

function strip.refresh() strip._refresh = true end

-- UI-18 D2: the notice stack (aic_hudnotices.lua), nothing when Flight notices is OFF or the module did not load. The
-- Orders of the Day notice appears when its decisions change and stands HUDN.life like any other: a permanent banner for
-- a promotion the player has chosen to leave is noise, and CORPS still lists it.
function strip.notices()
    local A = AI_Influence
    if not (A.HudNotices and A.HUDN) or (tonumber(A.HUDN.on) or 1) ~= 1 then return {} end
    local okT, now = pcall(function() return GetCurTime and GetCurTime() end)
    now = (okT and tonumber(now)) or 0
    local names = {}
    for _, o in ipairs((A._tracker and A._tracker.officers) or {}) do names[o.id] = (o.pilot ~= "" and o.pilot) or o.name end
    -- live 172: a captain the tracker does not list (Bolo Bo, DBP-934) read as his ship's code - the corps roster names him and his ship
    for _, o in ipairs(type(A._corpsOfficers) == "table" and A._corpsOfficers or {}) do
        if type(o) == "table" and o.id and o.id ~= "" and not names[o.id] and (o.name or "") ~= "" then
            names[o.id] = o.name .. (((o.ship or "") ~= "") and (" (" .. o.ship .. ")") or "")
        end
    end
    strip._lossSeen = A.HudLossSeen(A._mia and A._mia.losses, strip._lossSeen, now)
    local rest = A.HudNoticesFromFlow(A._flow, names, now, A.HUDN.life)
    for _, n in ipairs(A.HudNoticesFromLosses(A._mia and A._mia.losses, A._mia and A._mia.list, strip._lossSeen, now, A.HUDN.life)) do rest[#rest + 1] = n end
    local waiting = {}
    -- 896 PERF: the Orders of the Day were rebuilt every second (this runs on the 1 s poll) for a notice that changes rarely;
    -- live A/B 2026-11-27: Flight notices OFF lifted 20.6 -> 23.4 FPS on a main-thread-bound PC. Rebuilt every 10 s now.
    if type(A._corps) == "table" and A.CorpsOrders then
        if strip._ordersAt and now >= strip._ordersAt and now - strip._ordersAt < 10 and type(strip._orders) == "table" then
            waiting = strip._orders
        else
            local ok, o = pcall(A.CorpsOrders, A._corps, A._corpsOfficers or {}, { day = (A.GameDay and A.GameDay()) or 0, registry = A._rankRegistry,
                honours = A._honours, mia = A._mia, poi = A._ciPoi, reviews = A._corps.review, career = A._career })
            if ok and type(o) == "table" then waiting = o end
            strip._orders, strip._ordersAt = waiting, now
        end
    end
    -- 902 PERF (live A/B 900/901: the frame on screen costs ~3 FPS on a CPU-bound PC, whatever its size): the standing "decisions
    -- waiting" notice re-armed its life whenever the first item's text changed, so the strip never closed. It re-arms when the
    -- NUMBER waiting changes; CORPS still lists them all.
    local wsig = tostring(#waiting)
    if wsig ~= strip._waitSig then strip._waitSig, strip._waitAt = wsig, now end
    if #waiting > 0 and now - (tonumber(strip._waitAt) or now) > A.HUDN.life then waiting = {} end
    local stack = A.HudNotices(waiting, rest, A.HUDN.max)
    -- UI-29 INCOMING (aic_callcard.lua): a ringing officer's call and who waits to call sit on top of the stack
    -- Codex F7: OfficerCallLine() refreshes the read-only projection (its `since` follows the native clock) on every redraw
    local callLine = (A.OfficerCallLine and A.OfficerCallLine()) or A._callLine
    if A.CallCardNotices and A.CallOnTop and type(callLine) == "table" then
        local okC, calls = pcall(A.CallCardNotices, callLine, now, A.CallKeys and A.CallKeys() or nil)
        if okC and type(calls) == "table" and #calls > 0 then stack = A.CallOnTop(calls, stack, A.HUDN.max) end
    end
    -- NEWSPOP S1 (aic_proclaim.lua): the newest proclamation, below a ringing call ("World news pops up" decides which)
    if A.ProclaimNotices and A.ProclaimOnTop and type(A._proc) == "table" then
        local keyText = A.KeysBinding and A.KeysBinding("news") or nil
        local okP, rows = pcall(A.ProclaimNotices, A._proc.list, now, A.PROC_K and A.PROC_K.life, A.PROC and A.PROC.pops, 1, keyText)
        if okP and type(rows) == "table" and #rows > 0 then stack = A.ProclaimOnTop(rows, stack, A.HUDN.max) end
    end
    return stack
end

function strip.ensureRegistered()
    refreshHelper()
    _G.Menus = _G.Menus or {}
    local found = false
    for i, m in ipairs(_G.Menus) do if m.name == strip.name then _G.Menus[i] = strip; found = true; break end end
    if not found then table.insert(_G.Menus, strip) end
    if Helper and Helper.registerMenu and not strip._registered then
        local ok = pcall(Helper.registerMenu, strip); strip._registered = ok
    end
    return strip._registered == true
end

function strip.onShowMenu()
    refreshHelper()
    if not strip._openRequested then   -- a save restoring this menu must not raise it by itself (aic_menu guard)
        if Helper and Helper.closeMenuAndReturn then pcall(Helper.closeMenuAndReturn, strip) end
        strip.cleanup()
        return
    end
    strip._openRequested = false
    strip.active = true
    if AI_Influence.TrackerRequest then pcall(AI_Influence.TrackerRequest) end   -- #578b the first picture now, not in 10 s
    strip.display()
    log("strip shown")
end
function strip.showMenuCallback() strip.onShowMenu() end

function strip.cleanup()
    strip.active = false
    strip.frame = nil
end

-- #578c NEVER through OpenMenu. Live: opened as a menu, the strip made X4 treat a menu as open, and the map key stopped
-- working. Vanilla helptext never calls OpenMenu - it only registers its view - so the game's own hotkeys keep working.
function strip.open()
    strip._openRequested = true
    strip.ensureRegistered()
    strip.onShowMenu()
end

-- #578h the view itself, by its registry id (viewhelper keys View.menus by id = "Helper" .. layer). Live: the strip's
-- entry stayed registered and kept drawing, stale, over the open map.
releaseView = function(why)
    local ok1, e1 = true, nil
    if Helper and Helper.clearFrame then ok1, e1 = pcall(Helper.clearFrame, strip, strip.layer) end
    local found = false
    if View and View.unregisterMenu then
        for _, v in ipairs(View.menus or {}) do
            if v.name == strip.name then found = true; pcall(View.unregisterMenu, v.id) break end
        end
    end
    log("strip stepped aside (" .. tostring(why) .. "; clearFrame " .. (ok1 and "ok" or ("failed: " .. tostring(e1)))
        .. "; view " .. (found and "released" or "already gone") .. ")")
end

function strip.close()
    refreshHelper()
    if strip.active then releaseView("closed") end
    strip.cleanup()
end

-- #578j the player's choice survives a UI reload and a game load: kept on its own save card
local HUD_TOKEN = "aic_hud"
local function saveChoice()
    if not (AI_Influence.StoreCard and AI_Influence.NewCard) then return end
    local c = AI_Influence.NewCard()
    c.hud = strip.enabled and "on" or "off"
    AI_Influence.StoreCard(HUD_TOKEN, c)
end
function strip.hydrate()
    if strip._hydrated or not AI_Influence.LoadCard then return end
    strip._hydrated = true
    AI_Influence.LoadCard(HUD_TOKEN, function(card)
        if type(card) == "table" and card.hud == "on" and not strip.enabled then
            strip.enabled = true          -- tick() raises it as soon as no menu is up
            log("strip restored ON from the save")
        end
    end)
end

-- "sim hud": on / off. Returns the new state.
function strip.toggle()
    strip.enabled = not strip.enabled
    if strip.enabled then strip.open() else strip.close() end
    saveChoice()
    log("strip " .. (strip.enabled and "ON" or "OFF"))
    return strip.enabled
end

log("aic_hudstrip.lua loaded")
