-- ============================================================================
-- AI INFLUENCE CHAT — menu shell GENERATED to the X4 Mod Studio UIBuilder "standard" template
-- (the proven render pattern, verified in-game + against 24 vanilla menus): read Helper LAZILY
-- (nil at file load), register DEFERRED the moment Helper exists, then OpenMenu(name) → engine
-- calls onShowMenu → Helper.createFrameHandle → frame:display(). Caching Helper at load or
-- registering at file scope silently breaks rendering (X4_STANDALONE_MENU_SCHEMA).
-- Widgets (designer order): header, chat/transcript, input, SEND button, CLOSE button.
-- The HTTP/LLM transport is companion logic in aic_uix.lua (this file is the window).
-- ============================================================================

-- Helper is nil when this file first loads — read it lazily and re-fetch at use time.
local Helper = rawget(_G, "Helper")
local function refreshHelper() if not Helper then Helper = rawget(_G, "Helper") end return Helper end

local ffi = require("ffi")
local C = ffi.C
ffi.cdef [[
    void AddPlayerLogEntry(const char* category, const char* title, const char* text);
    int64_t GetCurrentUTCDataTime(void);
    const char* GetPlayerName(void);
]]

local function playerName()
    local ok, name = pcall(function() return ffi.string(C.GetPlayerName()) end)
    if ok and name and name ~= "" then return name end
    return "Player"
end

-- Menu table. Exposed as a global so the companion transport (aic_uix.lua) can find it.
X4_Terminal_Menu = {
    name = "X4_Terminal",
    layer = 4,
    active = false,
    currentContext = { faction = "argon", target = "Faction Officer" },
    editboxText = "",
    npcState = "normal",
    history = {},
    suggestions = {},   -- P1 (#113): {label,line} choices rendered as BUTTONS (the conversation flows by picking)
    typing = false,     -- the edit-box is shown ONLY when true; reached solely via "Type my own message"
}
local menu = X4_Terminal_Menu

local function log(m) if DebugError then DebugError("[AICHAT][MENU] " .. tostring(m)) end end

-- U-D1b: X4's UI font renders exotic punctuation as boxes - fold LLM text to ASCII for display.
-- Escape-proof construction (string.char): literal multi-byte escapes get mangled in transit.
local function asciiClean(s)
    s = tostring(s or "")
    local E = string.char(226, 128)
    s = s:gsub(E .. string.char(148), " - ")            -- em dash
    s = s:gsub(E .. string.char(147), "-")              -- en dash
    -- #597e the hyphen family the floor model emits (live: "PHE<U+2011>742", "Re<U+2011>assigning" drew a box glyph)
    s = s:gsub(E .. string.char(144), "-"):gsub(E .. string.char(145), "-"):gsub(E .. string.char(146), "-")
    s = s:gsub(E .. string.char(149), " - ")            -- horizontal bar
    s = s:gsub(E .. string.char(139), "")               -- zero-width space
    s = s:gsub(E .. string.char(166), "...")            -- ellipsis
    s = s:gsub(E .. string.char(152), "'"):gsub(E .. string.char(153), "'")
    s = s:gsub(E .. string.char(156), string.char(34)):gsub(E .. string.char(157), string.char(34))
    s = s:gsub(E .. string.char(175), " "):gsub(E .. string.char(137), " "):gsub(E .. string.char(130), " ")
    s = s:gsub(string.char(194, 160), " ")              -- no-break space
    return s
end

-- One formatter for the whole mod, owned by aic_uix.lua (loaded first, see ui.xml).
local function formatCredits(value)
    local br = rawget(_G, "AI_Influence")
    if br and br.FormatCredits then return br.FormatCredits(value) end
    return tostring(value) .. " Cr"   -- bridge not up yet: show the number, never hide the price
end

-- Idempotent + DEFERRED registration. Completes the engine registration (which OpenMenu needs) the
-- moment Helper is available. Called from the poll tick / open path, by which time Helper exists.
function menu.ensureRegistered()
    refreshHelper()
    _G.Menus = _G.Menus or {}
    local found = false
    for i, m in ipairs(_G.Menus) do if m.name == menu.name then _G.Menus[i] = menu; found = true; break end end
    if not found then table.insert(_G.Menus, menu) end
    if Helper and Helper.registerMenu and not menu._registered then
        local ok = pcall(Helper.registerMenu, menu); menu._registered = ok
    end
    log("ensureRegistered Helper=" .. tostring(Helper ~= nil) .. " registered=" .. tostring(menu._registered == true) .. " #Menus=" .. tostring(#_G.Menus))
    return menu._registered == true
end

-- 502 (live #1109b501): a new correspondent never inherits the last one's dice check or read line (the expanded channel's END
-- does not pass through menu.cleanup); the same correspondent keeps them
local function ctxKey(c)
    if type(c) ~= "table" then return "" end
    return tostring(c.token or c.npc_token or c.seed or "") .. "|" .. tostring(c.target or "")
end
function menu.takeContext(context)
    if type(context) ~= "table" then return end
    if ctxKey(context) ~= ctxKey(menu.currentContext) then menu.lastCheck = nil; menu.lastOdds = nil end
    menu.currentContext = context
end

-- PUBLIC: open the window. Pass a context table; onShowMenu reads it when the engine fires.
function menu.open(context)
    menu.takeContext(context)
    menu._openRequested = true
    menu.ensureRegistered()
    if OpenMenu then log("OpenMenu"); OpenMenu(menu.name, nil, nil, true)
    elseif menu.onShowMenu then menu.onShowMenu() end
end

-- Engine entry: called by OpenMenu after a short delay.
function menu.onShowMenu()
    refreshHelper()
    -- Guard: X4 auto-restores whatever menu was active when the player saved; only build the frame
    -- for a REAL player-initiated open (open paths set _openRequested). A bare load-restore closes.
    if not menu._openRequested then
        if Helper and Helper.closeMenuAndReturn then pcall(Helper.closeMenuAndReturn, menu) end
        menu.cleanup()
        return
    end
    menu._openRequested = false
    menu.active = true
    -- INTEL > OFFER WHAT YOU KNOW (canvas IntelKnow): OFFER IT hailed this realm with the offer ready - it goes in the box for the
    -- player to send or rewrite (the same answer, the same dice as saying it yourself). Only that realm's channel, within 2 minutes.
    local _ofA = rawget(_G, "AI_Influence")
    local _of = _ofA and _ofA._intelOfferFill
    if type(_of) == "table" then
        _ofA._intelOfferFill = nil
        local _cf = menu.currentContext and tostring(menu.currentContext.real_facid or menu.currentContext.faction_id or "") or ""
        local _now = (GetCurRealTime and GetCurRealTime()) or 0
        if _cf ~= "" and _cf == tostring(_of.fac) and _now - (tonumber(_of.at) or -1e9) < 120 then menu._fillLine = _of.line end
    end
    -- #71 DOCTRINE > OPERATION ORDER > SEND TO: the written order goes in this officer's box (and is sent at once when SETTINGS says
    -- SENDS AT ONCE) - only his channel, within two minutes (aic_doctrine_board.lua DocOrderFillFor)
    local _od = _ofA and _ofA._orderFill
    if type(_od) == "table" and _ofA.DocOrderFillFor then
        _ofA._orderFill = nil
        local _cs = menu.currentContext and tostring(menu.currentContext.npc_seed or menu.currentContext.seed or "") or ""
        local _line, _now2 = _ofA.DocOrderFillFor(_od, _cs, (GetCurRealTime and GetCurRealTime()) or 0)
        if _line then menu._fillLine, menu._sendFill = _line, _now2 or nil end
    end
    -- #912 R3b the order families are read when a channel opens (one embeddings request a session, nothing once read): live
    -- 2026-10-28 the session's first order was the turn that read them, so it went out with the whole manual (55,928 chars)
    if AI_Influence and AI_Influence.ContractVecsWarm then pcall(AI_Influence.ContractVecsWarm) end
    -- 1212: their long memory is read while the player types, not after the first line is sent (aic_history.lua HistWarm)
    if AI_Influence and AI_Influence.HistWarm and AI_Influence.ResolveNpcToken and menu.currentContext then
        pcall(function() AI_Influence.HistWarm((AI_Influence.ResolveNpcToken(menu.currentContext))) end)
    end
    menu.display()
    -- #110 the lift: draw once more a moment AFTER the open, whatever the card does (see menu.liftDue)
    menu._liftAt = ((GetCurRealTime and GetCurRealTime()) or 0) + menu.LIFT_S
end

-- #110 THE LIFT. A channel opens with the native conversation, and the overlay drawn in that same moment sits UNDER the
-- conversation's menu, which takes the keys: live 2026-10-28, a stranger's channel (its empty card answered in the same
-- frame, so the redraw on card load came too early) took a click into the input and the typed text, but Return reached the
-- conversation - "Next section: g_cancel", the line never sent. An officer's channel worked because his card's answer came
-- one round trip later, and its redraw landed after the conversation menu. So every channel draws once more LIFT_S after it
-- opens, card or not.
menu.LIFT_S = 0.3
-- pure: is the lift due at `now`? (it fires once: the caller clears _liftAt)
function menu.liftDue(now)
    return menu._liftAt ~= nil and menu.active == true and (tonumber(now) or 0) >= menu._liftAt
end

function menu.showMenuCallback(_, context)
    menu.takeContext(context)   -- 502
    menu.onShowMenu()
end

-- P1 (#113): the conversation flows through CHOICE BUTTONS, not a forced text box. Presets show
-- instantly; the LLM batch (AI_Influence.FetchSuggestions, conversation-aware via #112) replaces them
-- and refreshes after each reply. The edit-box is opt-in via "Type my own message".
menu.PRESET_CHOICES = {
    { label = "Ask about the situation", line = "What is the situation here?" },
    { label = "Who are you?", line = "Who are you, and what is your posting here?" },
    { label = "Any news?", line = "Have you heard any news lately?" },
}

-- THE PAYMENT LAW (Ken 2026-10-27, law row "A payment needs a second press"): a payment's first press only ARMS it for
-- PAY_ARM_S seconds and names the sum and who receives it; a second press inside that window pays. After a timeout the plain
-- confirm shows again and the next press re-arms - it never pays. Payments: aic_transfer, and a signing fee (aic_hire).
menu.PAY_ARM_S = 10
-- The arm belongs to THAT proposal (the pending table itself), never to an id: a re-proposal of the same deal mints the same tx
-- (aic_uix.lua djb2), and two people asking the same fee used to share a hire tx - either let ONE press pay.
function menu.payArmed(pending)
    local a = menu._payArmed
    local now = (GetCurRealTime and GetCurRealTime()) or 0
    return a ~= nil and type(pending) == "table" and a.p == pending and (now - (a.t or 0)) <= menu.PAY_ARM_S
end
-- a payment is confirmed only to the person who proposed it: the one in the chat now (name, and seed when both are known)
function menu.payHere(p)
    if type(p) ~= "table" then return false end
    local cc = menu.currentContext or {}
    if tostring(p.by or "") ~= "" and tostring(cc.target or "") ~= tostring(p.by) then return false end
    local ps, cs = tostring(p.seed or ""), tostring(cc.npc_seed or cc.seed or "")
    if ps ~= "" and cs ~= "" and ps ~= cs then return false end
    return true
end
-- "Enter a different amount": the typed text must BE a sum - digits (50000, 50,000, 50 000), or k / m (50k, 1.5m), with an
-- optional "Cr" / "credits". Anything else is no sum ("5000 for 2 ships" used to read as 50002 Cr, "50k" as 50 Cr).
function menu.parseCredits(s)
    s = string.lower(tostring(s or ""))
    s = s:gsub("^%s+", ""):gsub("%s+$", "")
    s = s:gsub("%s*credits?$", ""):gsub("%s*cr$", "")
    s = s:gsub("[,%s']", "")
    local n, suf = s:match("^(%d+%.?%d*)([km]?)$")
    local v = n and tonumber(n)
    if not v then return nil end
    if suf == "k" then v = v * 1000 elseif suf == "m" then v = v * 1000000 elseif n:find("%.") then return nil end
    v = math.floor(v + 0.5)
    if v <= 0 then return nil end
    return v
end
-- CLAUDE (Codex paused) 562 (Ken 2026-11-12, live): after a send the plate's new box had no focus and the next keys went to the
-- cockpit as hotkeys. The decision is aic_chan.lua A.ChanKeepTyping; this applies it. Call BEFORE the redraw.
function menu.keepTyping(when)
    local A = rawget(_G, "AI_Influence")
    if not (A and A.ChanKeepTyping) then return end
    local k = A.ChanKeepTyping(A.COMM_KEEP_TYPING, when, menu._liveText)
    if when == "send" then menu._liveText = nil end
    if not k.focus then return end
    if k.text then menu.editboxText, menu._fillActive = k.text, true end   -- drawn in the new box, the caret after it
    menu._wantFocus = true                                                -- menu.onUpdate focuses the new box on the next tick
end
-- the player's TYPED line (the chat box, the channel's box): a control token is a button's, never something typed
function menu.onTyped(text)
    menu._fillActive = nil   -- UI-15 a filled line is sent (or replaced): the box draws empty again
    menu._typedKeep = nil   -- INTENT-1: a sent line is no longer kept for an attempt-button refill
    text = tostring(text or "")
    if text:match("^%s*__") then
        log("typed control token dropped: " .. text:sub(1, 40))
        text = text:gsub("^%s*_+", "")
    end
    -- UI-16: "1", "2" or "3" alone says that suggested line (aic_chan.lua ChanNumberPick); the comm sends through here too
    local _nA = rawget(_G, "AI_Influence")
    if _nA and _nA.ChanNumberPick then
        local okn, picked = pcall(function() return _nA.ChanNumberPick(text, menu.currentChoices(), menu.history, menu._pendingAction) end)
        if okn and picked then
            log("typed " .. text:gsub("%s+", "") .. " - says suggestion: " .. picked:sub(1, 60))
            text = picked
        end
    end
    return menu.onInput(text)
end
function menu.payeeName(p)
    if type(p) == "table" and p.payname ~= nil and tostring(p.payname) ~= "" then return tostring(p.payname) end
    local ok, cp = pcall(function() return AI_Influence.Counterparty() end)
    return (ok and type(cp) == "table" and cp.party) or "your correspondent"
end

function menu.currentChoices()
    -- C2: with a pending influence action, the wheel ITSELF becomes the confirm gate — dedicated
    -- Confirm/Decline wedges (onInput's yes/no gate is unchanged; these just feed it).
    if menu._pendingAction then
        if menu._pendingAction.insp and AI_Influence.InspectChoices then local ic = AI_Influence.InspectChoices(menu._pendingAction); if ic then return ic end end   -- #896 M4
        -- the payment law: an offer made by someone else (it outlived its chat) is never put to this person - no confirm is drawn
        if (menu._pendingAction.control == "aic_survey" or menu._pendingAction.control == "aic_safepass" or menu._pendingAction.control == "aic_escort_charter" or menu._pendingAction.control == "aic_transfer" or menu._pendingAction.control == "aic_hire" or menu._pendingAction.control == "aic_gift" or menu._pendingAction.control == "aic_peace_pay" or menu._pendingAction.control == "aic_gov_fit" or menu._pendingAction.control == "aic_gov_seat") and not menu.payHere(menu._pendingAction) then
            if menu.suggestions and #menu.suggestions > 0 then return menu.suggestions end
            return menu.PRESET_CHOICES
        end
        -- #270: payments are a REAL choice - pay what they asked, type your own number, or refuse
        if menu._pendingAction.control == "aic_transfer" then
            -- #465 armed state: the second press is the one that pays (see onInput __pay_full).
            local _armed = menu.payArmed(menu._pendingAction)
            return { { label = (_armed and "Press again to pay " or "Confirm - pay ")
                               .. formatCredits(menu._pendingAction.credits), line = "__pay_full" },
                     { label = "Enter a different amount", line = "__pay_custom" },
                     { label = "Refuse to pay", line = "__pay_refuse" } }
        end
        -- the payment law: a signing fee is a payment - the same two presses (aic_hire.lua HireOnReply / HireConfirm)
        if menu._pendingAction.control == "aic_hire" then
            local _armed = menu.payArmed(menu._pendingAction)
            return { { label = (_armed and "Press again to hire - " or "Confirm - hire for ")
                               .. formatCredits(menu._pendingAction.credits), line = "__pay_full" },
                     { label = "Decline the offer", line = "__pay_refuse" } }
        end
        -- PEACE-1 s2 (CLAUDE): reparations are a payment - the same two presses (aic_peacepay.lua PeacePayConfirm)
        -- GOV 6 (CLAUDE): a drone order spends the station's money later - the same two presses (aic_govfit.lua GovFitConfirm)
        -- GOV 7 (CLAUDE): seating a captain changes who flies your ship - the same two presses (aic_govseat.lua GovSeatConfirm)
        if menu._pendingAction.control == "aic_gov_seat" then
            local _armed = menu.payArmed(menu._pendingAction)
            return { { label = (_armed and "Press again to seat a captain aboard the " or "Confirm - seat a captain aboard the ") .. tostring(menu._pendingAction.shipName), line = "__pay_full" },
                     { label = "Not now", line = "__pay_refuse" } }
        end
        if menu._pendingAction.control == "aic_gov_fit" then
            local _armed = menu.payArmed(menu._pendingAction)
            return { { label = (_armed and "Press again to order " or "Confirm - order ") .. tostring(menu._pendingAction.n) .. " cargo drones", line = "__pay_full" },
                     { label = "Not now", line = "__pay_refuse" } }
        end
        if menu._pendingAction.control == "aic_peace_pay" then
            local _armed = menu.payArmed(menu._pendingAction)
            return { { label = (_armed and "Press again to pay " or "Confirm - pay ") .. formatCredits(menu._pendingAction.credits) .. " reparations", line = "__pay_full" },
                     { label = "Not now", line = "__pay_refuse" } }
        end
        -- POPULARITY S1: a gift to another realm's people is a payment - the same two presses (aic_patronage.lua GiftConfirm)
        if menu._pendingAction.control == "aic_gift" then
            local _armed = menu.payArmed(menu._pendingAction)
            return { { label = (_armed and "Press again to give " or "Confirm - give ") .. formatCredits(menu._pendingAction.credits), line = "__pay_full" },
                     { label = "Withdraw the offer", line = "__pay_refuse" } }
        end
        -- GEMINI #191 (AGENT-WAYS): escort charter two-press confirm choices
        if menu._pendingAction.control == "aic_escort_charter" and AI_Influence.EscortChoices then
            local ec = AI_Influence.EscortChoices(menu._pendingAction, menu.payArmed(menu._pendingAction))
            if ec then return ec end
        end
        -- GEMINI #192 (AGENT-WAYS): safe-passage two-press confirm choices
        if menu._pendingAction.control == "aic_safepass" and AI_Influence.SafePassChoices then
            local sc = AI_Influence.SafePassChoices(menu._pendingAction, menu.payArmed(menu._pendingAction))
            if sc then return sc end
        end
        -- GEMINI #193: survey broker two-press confirm choices
        if menu._pendingAction.control == "aic_survey" and AI_Influence.SurveyChoices then
            local svc = AI_Influence.SurveyChoices(menu._pendingAction, menu.payArmed(menu._pendingAction))
            if svc then return svc end
        end
        return { { label = "Confirm - do it", line = "yes" },   -- #422 ASCII: em dash renders as a box glyph
                 { label = "Decline the proposal", line = "no" } }
    end
    -- EXAM-1 ASK THEM ABOUT IT: a hail from the exam review opens with the question ready, first, until the commander speaks
    local _hx = rawget(_G, "AI_Influence")   -- the comm draws with no bridge loaded too (commgate nobridge)
    local _ho = _hx and _hx.HailOpener and _hx.HailOpener(menu.currentContext)
    if _ho then
        local base = (menu.suggestions and #menu.suggestions > 0) and menu.suggestions or menu.PRESET_CHOICES
        local out = { _ho }
        for i = 1, math.min(2, #base) do out[#out + 1] = base[i] end
        return out
    end
    if menu.suggestions and #menu.suggestions > 0 then return menu.suggestions end
    return menu.PRESET_CHOICES
end

function menu.requestSuggestions()
    local bridge = rawget(_G, "AI_Influence")
    if not (bridge and bridge.FetchSuggestions) then return end
    -- #228: serverless topics ride EACH reply (SendDirectChat hands them to menu.suggestions
    -- directly) - the bridge-era GET below would just time out against a dead endpoint.
    if bridge.SendDirectChat then return end
    local ctx = menu.currentContext or {}
    pcall(function()
        bridge.FetchSuggestions(ctx.faction, ctx.target, ctx.save_id, function(list)
            if type(list) == "table" and #list > 0 then
                menu.suggestions = list
                if menu.active and menu.display then menu.display() end
            end
        end)
    end)
end

function menu.startTyping()
    menu.typing = true
    if menu.active and menu.display then menu.display() end
end

-- ============================================================================
-- C2 (#158): FULL-WHEEL PRESENTATION — the conversation lives in a RADIAL, not a box (Ken 2026-07-04,
-- screenshots on record; ME grammar). Hub = NPC's latest line; wedges = choices at polar positions.
-- C2a research verdict (grounded): X4 ships NO native radial widget — menu_interactmenu.xpl is a
-- rectangular list (width 260, zero polar math in 414KB) and helper.xpl has none either — so we draw
-- our own: ONE small frame per wedge positioned via cos/sin (multi-frame menus are a proven vanilla
-- pattern — the map menu runs several frames on one layer).
-- ============================================================================
local WHEEL = {
    rx = 340, ry = 195,       -- ellipse radii (pre-scale px @1920x1080)
    wedgeW = 250, wedgeH = 44,
    hubW = 520, hubH = 168,
    leftAngles = { 150, 180, 210 },  -- ME reply side: three conversation choices
    typeAngle = 30,                  -- right-top: free text (demoted to ONE wedge)
    byeAngle = 330,                  -- right-bottom: Goodbye ("Have it your way.")
}

local function wedgePos(cx, cy, angleDeg)
    local a = math.rad(angleDeg)
    local x = cx + Helper.scaleX(WHEEL.rx) * math.cos(a) - Helper.scaleX(WHEEL.wedgeW) / 2
    local y = cy - Helper.scaleY(WHEEL.ry) * math.sin(a) - Helper.scaleY(WHEEL.wedgeH) / 2
    return x, y
end

-- ONE FRAME PER LAYER is an ENGINE INVARIANT (helper.lua:4247 menu.frames[layer] = frameid — each
-- display() EVICTS the previous frame; live-proven: six frames → one surviving wedge). So the wheel
-- is ONE full-screen frame with POSITIONED TABLES — the vanilla pattern (interactmenu.lua:3745/:3846
-- addTable{ x=, y=, backgroundID="solid" }).
local function addWedge(frame, cx, cy, angleDeg, label, active, onClick, bg)
    local wW = Helper.scaleX(WHEEL.wedgeW)
    local x, y = wedgePos(cx, cy, angleDeg)
    menu._tab = (menu._tab or 0) + 1
    local t = frame:addTable(1, { tabOrder = menu._tab, x = x, y = y, width = wW,
                                  backgroundID = "solid",
                                  backgroundColor = bg or Color["frame_background_semitransparent"],
                                  highlightMode = "off" })
    local row = t:addRow(true, {})
    row[1]:createButton({ active = active ~= false }):setText(tostring(label), { halign = "center" })
    if onClick and active ~= false then row[1].handlers.onClick = onClick end
end

-- ============================================================================================
-- #422 SPEC-421 / mockup 1b — tokens and a RESOLUTION-INDEPENDENT layout basis.
--
-- THE SCALING FACT, read out of the engine rather than assumed (helper.lua):
--     function Helper.scaleX(x) return Helper.round(x * Helper.uiScale) end
--     Helper.uiScale  = C.GetUIScale(false)          <- the player's UI-SCALE PREFERENCE
--     Helper.viewWidth = GetWidgetSystemSizes().width <- the REAL viewport, tracks windowed mode
--
-- So scaleX/scaleY do NOT adapt to resolution - they honour an accessibility setting. Anything
-- laid out through them alone is pinned to whatever pixel count the author typed.
-- The rule this file now follows:
--     LAYOUT      (positions, plate widths, rail width)  -> FRACTIONS of viewWidth/viewHeight
--     TYPOGRAPHY  (row heights, paddings, control sizes) -> Helper.scaleX/Y, so the player's
--                                                           UI-scale preference still applies
--     NEVER a bare pixel.
-- The design bundle quotes true pixels at 2560x1440; those are converted to fractions here once,
-- so 1080p, 1440p, 4K and any windowed size all get the same proportions.
-- ============================================================================================
local TOK = {
    plate      = { r =   3, g =   6, b =  11, a =  85 },  -- the chat panel: dark, NOT opaque.
    header     = { r =  15, g =  82, b = 136, a =  60 },  -- proposal header strip; same source token as the comm plate.
    railEdge   = { r =  26, g = 122, b = 194, a = 100 },  -- #1a7ac2 selection / rail border
    track      = { r =  23, g =  69, b = 109, a = 70 },   -- meter track
    chip       = { r =  15, g =  82, b = 136, a = 55 },   -- known-fact chip
    chipUnk    = { r =  15, g =  82, b = 136, a = 18 },   -- known-UNKNOWN: barely-there fill
    label      = { r = 143, g = 182, b = 216, a = 100 },  -- #8fb6d8
    value      = { r = 226, g = 240, b = 253, a = 100 },  -- #e2f0fd
    accent     = { r = 124, g = 200, b = 255, a = 100 },  -- #7cc8ff
    good       = { r =  70, g = 217, b =  92, a = 100 },  -- #46d95c player/positive
    npc        = { r = 255, g = 176, b =  84, a = 100 },  -- #ffb054
    bad        = { r = 226, g =  96, b =  76, a = 100 },  -- #e2604c
}

-- #427 FONT SIZES ARE NOT PIXELS. X4's fontsize unit runs ~9-13 (vanilla config tables:
-- standardFontSize 9-10, headerFontSize 13) and is scaled by Helper.scaleFont; Helper.scaleY is
-- pixel geometry. Passing scaleY() as a fontsize renders at roughly double size.
local function _font(size)
    local ok, v = pcall(function() return Helper.scaleFont("Zekton", size) end)
    if ok and type(v) == "number" and v > 0 then return v end
    return size
end

-- Design geometry as FRACTIONS of the viewport (from the 2560x1440 mock).
local LAY = {
    railX      =   40 / 2560,
    railY      =  220 / 1440,
    railW      =  300 / 2560,
    plateL     =  600 / 2560,   -- plate LEFT edge: unchanged from the old centred 53% layout
    -- Plate RIGHT edge. MEASURED off the live window, not off the design canvas: the INFORMATION
    -- video's left edge sits at 0.664 of screen width (it is a parallelogram, and 0.664 is its
    -- leftmost point at the height our input row occupies). 0.645 leaves ~30px of clear air at
    -- 1440p. An earlier 0.685 was eyeballed from a screenshot and still clipped the END button.
    plateR     = 1650 / 2560,
    meterH     =    8 / 1440,   -- design says 7-10px track
    chipH      =   26 / 1440,
    rowGap     =   18 / 1440,
}

-- A meter is TWO one-row tables, not a drawn graphic: track underneath, fill on top, exactly as
-- the design specifies ("never a bar alone" - always paired with a numeric readout by the caller).
local function addMeter(frame, x, y, w, h, pct, fillColor)
    pct = math.max(0, math.min(1, tonumber(pct) or 0))
    menu._tab = (menu._tab or 0) + 1
    local track = frame:addTable(1, { tabOrder = menu._tab, x = x, y = y, width = w,
                                      backgroundID = "solid", backgroundColor = TOK.track,
                                      highlightMode = "off" })
    track:addRow(false, {})[1]:createText("", { height = h })
    if pct > 0.001 then
        menu._tab = menu._tab + 1
        local fill = frame:addTable(1, { tabOrder = menu._tab, x = x, y = y,
                                         width = math.max(1, math.floor(w * pct)),
                                         backgroundID = "solid", backgroundColor = fillColor or TOK.railEdge,
                                         highlightMode = "off" })
        fill:addRow(false, {})[1]:createText("", { height = h })
    end
end

-- MOOD is DERIVED, never persisted (SPEC-421 Q2). Adding a saved field for one line of flavour
-- would cost save-schema weight for no mechanical gain, and SPEC-416 v2 already says this class of
-- value belongs to a retrieval/derivation layer rather than a stored one.
-- trustTier is 0..3 (AI_Influence.TrustTier); standFrac is 0..1 (RailStanding.frac). Either may be
-- nil, in which case the neutral reading is used rather than a fabricated extreme.
local function derivedMood(trustTier, standFrac, npcState)
    if npcState == "scared" then return "Rattled - watching the door" end
    if npcState == "aggressive" then return "Openly hostile" end
    local t = tonumber(trustTier)
    local s = tonumber(standFrac)
    if s and s <= 0.2 then return "Cold - counting grievances" end
    if t then
        if t >= 3 then return "Candid - speaking freely" end
        if t == 2 then return "Warm - willing to deal" end
        if t == 1 then return "Guarded - measuring you" end
        return "Impatient - counting losses"
    end
    return "Reading you"
end

-- Render the wheel (hub + wedges + optional typing dock). Replaces the boxed layout entirely.
function menu.display()
    refreshHelper()
    log("display ENTER Helper=" .. tostring(Helper ~= nil) .. " Color=" .. tostring(rawget(_G, "Color") ~= nil))
    if not Helper then log("display ABORT: Helper nil"); return end
    menu._rebuilding = true   -- batch 158: a focused box destroyed by this rebuild is not the player pressing Enter
    -- C2 v2 (Ken's mockup 2026-07-05): INVISIBLE OVERLAY. The native conversation wheel below owns the
    -- CHOICES (ai_influence_conversation.xml keeps it open across turns); this window is ONLY floating
    -- text + a bare input. Zero borders, zero backgrounds — the send button is the single visible chrome.
    if menu.frame then Helper.clearDataForRefresh(menu, menu.layer) end
    menu._tab = 0
    -- CLAUDE SIMPLE-UI-1 887: PEOPLE's GIVE AN ORDER opened this officer's channel - the order is started in the box (30 s, this seed only)
    do
        local _A = rawget(_G, "AI_Influence")
        local d = _A and _A._simpleOrderDraft
        local c = menu.currentContext
        if type(d) == "table" and type(c) == "table" then
            local okT, t0 = pcall(GetCurRealTime)
            t0 = okT and tonumber(t0) or 0
            if t0 - (tonumber(d.at) or 0) > 30 then _A._simpleOrderDraft = nil
            elseif tostring(c.npc_seed or c.seed or "") == d.seed then
                _A._simpleOrderDraft = nil
                menu.editboxText, menu._fillActive, menu._wantFocus = d.text, true, true
                log("GIVE AN ORDER: the order started in the box")
            end
        end
    end

    local vw = Helper.viewWidth or 1920
    local vh = Helper.viewHeight or 1080
    local cx = vw / 2
    -- Wheel centre sits low so the NPC stays visible above it (same instinct as the old box anchor).
    local cy = vh - Helper.scaleY(430)

    -- THE one frame (engine invariant: one frame per layer) — full-view, NO background, NO buttons:
    -- pure floating text above the native wheel (ME framing: words, not forms).
    menu.frame = Helper.createFrameHandle(menu, { x = 0, y = 0, width = vw, height = vh,
                                                  layer = menu.layer, standardButtons = {},
                                                  blurBackground = false })   -- native no-blur look (interactmenu.lua:3629)
    local frame = menu.frame

    -- ---- #422 D1: THE LEFT STATE RAIL (SPEC-421) -------------------------------------------
    -- The one genuinely new region in 1b. It answers "who am I talking to and where do I stand"
    -- without the player having to read it out of the prose. Values come from the REAL bridge
    -- (AI_Influence is a global; this file already reaches it in six other places) - nothing here
    -- is placeholder. If the bridge cannot answer, the block is SKIPPED rather than faked.
    local railX = math.floor(vw * LAY.railX)
    local railY = math.floor(vh * LAY.railY)
    local railW = math.floor(vw * LAY.railW)
    local rowGap = math.floor(vh * LAY.rowGap)
    local meterH = math.max(3, math.floor(vh * LAY.meterH))
    do
        -- #461 THE RAIL IS ONE TABLE. Each label, value, meter and chip used to be its own table -
        -- up to 16 for the rail alone, 19 for the plate - and X4 displays at most 21 tables at
        -- once, skipping the rest silently (proven on 1c, 2026-10-22). Two columns so the knows
        -- chips can sit two to a row; every other line spans both.
        local br = rawget(_G, "AI_Influence")
        menu._tab = menu._tab + 1
        local rt = frame:addTable(2, { tabOrder = menu._tab, x = railX, y = railY, width = railW,
                                       highlightMode = "off", reserveScrollBar = false })
        local function span(text, props)
            local r = rt:addRow(false, {})
            r[1]:setColSpan(2):createText(text, props)
        end
        local function railLabel(text) span(string.upper(tostring(text)), { color = TOK.label }) end
        local function railValue(text, color)
            span(tostring(text), { color = color or TOK.value, wordwrap = true })
        end
        local function gap() span(" ", { fontsize = _font(4) }) end
        -- A meter is a vanilla status bar in a row (menu_map.lua:31054). It needs an explicit
        -- pixel width, or it draws zero wide.
        local function meter(frac, color)
            local r = rt:addRow(false, {})
            frac = math.max(0, math.min(1, tonumber(frac) or 0))
            r[1]:setColSpan(2):createStatusBar({ current = frac * 100, start = frac * 100, max = 100,
                valueColor = color, markerColor = Color["statusbar_marker_hidden"],
                cellBGColor = TOK.track, width = math.max(1, railW - Helper.scaleX(4)),
                height = meterH, scaling = false })
        end

        railLabel("channel")
        railValue(tostring(menu.currentContext and menu.currentContext.target or "NPC"), TOK.npc)
        local _fac  = menu.currentContext and menu.currentContext.faction
        local _role = menu.currentContext and menu.currentContext.npc_role
        local _fid  = menu.currentContext and menu.currentContext.real_facid
        local _sub  = nil
        if _role and tostring(_role) ~= "" then
            if _fac and tostring(_fac) ~= "" and tostring(_fid or "") ~= "player" then
                _sub = tostring(_fac) .. " " .. tostring(_role)
            else
                _sub = tostring(_role)
            end
        elseif _fac and tostring(_fac) ~= "" and tostring(_fid or "") ~= "player" then
            _sub = tostring(_fac)
        end
        -- 2026-10-29 Ken: "it should say his fleet rank": your own captain's FLEET rank (the order gate's, "(acting)" when a seat
        -- raises it), then his job (aic_rank.lua RankRailLines); anyone else as before
        local _fr, _job = nil, nil
        if br and br.RankRailLines then
            -- GH #128 the ship's name is in the open handler's copy, not the menu's context
            local okR, a, b = pcall(br.RankRailLines, br._lastCard, (br.RankRailCtx and br.RankRailCtx(menu.currentContext, br._lastCtx)) or menu.currentContext)
            if okR then _fr, _job = a, b end
        end
        if _fr then
            railValue(asciiClean(_fr), TOK.value)
            railValue(asciiClean(_job or _sub or ""), TOK.label)
        else
            if _sub then railValue(asciiClean(_sub), TOK.label) end
            -- #462 the rank the player granted, when there is one (aic_rank.lua).
            do
                local _rt = br and br.RankTitle and br.RankTitle(br._lastCard)
                if _rt then railValue(_rt, TOK.value) end
            end
        end
        gap()

        -- STANDING / TRUST: meter + WORD/NUMBER, never a bar alone (design rule). nil means
        -- "nothing real to report" and the block is skipped rather than drawn at zero.
        local standing, trust
        if br then
            local okS, st = pcall(function() return br.RailStanding and br.RailStanding(menu.currentContext) end)
            if okS and type(st) == "table" then standing = st end
            local okT, t = pcall(function() return br.RailTrust and br.RailTrust(menu.currentContext) end)
            if okT and type(t) == "table" then trust = t end
        end
        -- CLAUDE SIMPLE-UI-1 P2: SIMPLIFIED shows who they are, their post and one mood word; standing, trust, confidence, morale
        -- and what they know stay on CLASSIC (rule 1: words, not numbers). The mood word still reads the real standing and trust.
        local _simpleRail = br and br.SimpleUIOn and br.SimpleUIOn()
        local _keepS, _keepT = standing, trust
        if _simpleRail then standing, trust = nil, nil end
        if standing then
            -- CLAUDE (Codex paused) 640 (live 2026-11-13: "STANDING  YOUR CREW - DISAFFEC..." was cut on the rail): your own people
            -- read by their loyalty alone - the rail already says whose captain this is
            local _sl, _sw = "standing   ", tostring(standing.word)
            if standing.own and _sw:find("^YOUR CREW %- ") then _sl, _sw = "loyalty   ", (_sw:gsub("^YOUR CREW %- ", "")) end
            railLabel(_sl .. _sw
                      .. (standing.value and ("   " .. ((standing.value >= 0) and "+" or "")
                                              .. tostring(math.floor(standing.value))) or ""))
            meter(standing.frac, (standing.frac >= 0.4) and TOK.good or TOK.bad)
            gap()
        end
        if trust then
            railLabel("trust   " .. tostring(trust.word) .. "   "
                      .. ((trust.value >= 0) and "+" or "") .. tostring(math.floor(trust.value)))
            meter(trust.frac, (trust.tier >= 2 and TOK.good) or (trust.tier == 1 and TOK.npc) or TOK.bad)
            gap()
        end
        standing, trust = _keepS, _keepT   -- CLAUDE SIMPLE-UI-1 P2: the mood word below reads them in both interfaces

        -- #745 confidence (his career) and morale (the moment), word and number, never a bar alone
        do
            local okC, cf = pcall(function() return br and br.RailConfidence and br.RailConfidence(menu.currentContext) end)
            if _simpleRail then okC = false end   -- CLAUDE SIMPLE-UI-1 P2: no confidence/morale numbers in SIMPLIFIED
            -- own crew = real_facid "player" (RailStanding's test; npc_owned is not set for every own officer - live #745)
            if okC and type(cf) == "table" and menu.currentContext and tostring(menu.currentContext.real_facid or "") == "player" then
                railLabel("confidence   " .. tostring(cf.band) .. "   " .. tostring(cf.c))
                meter(cf.c / 100, (cf.c >= 35) and TOK.good or TOK.bad)
                railLabel("morale   " .. tostring(cf.word) .. "   " .. tostring(cf.m))
                meter(cf.m / 100, (cf.m >= 45) and TOK.good or TOK.bad)
                gap()
            end
        end
        railLabel("mood")
        -- CLAUDE COMPANION-SHAPE-1 (#265) 1195: a named companion meets you as what they are to you, unless afraid, hostile or aggrieved
        local _mood = derivedMood(trust and trust.tier, standing and standing.frac, menu.npcState)
        local _mA = rawget(_G, "AI_Influence")
        if _mA and _mA.CompanionMood and menu.npcState ~= "scared" and menu.npcState ~= "aggressive"
           and not (standing and tonumber(standing.frac) and tonumber(standing.frac) <= 0.2) then
            local _okM, _cm = pcall(_mA.CompanionMood, menu.currentContext)
            if _okM and _cm then _mood = _cm end
        end
        railValue(_mood, TOK.value)
        gap()

        -- SHE KNOWS: chips, two per row. A held fact is filled; a known-UNKNOWN is barely filled,
        -- so the player reads the shape of her ignorance alongside her knowledge.
        local knows
        if br then
            local okK, k = pcall(function() return br.RailKnows and br.RailKnows(menu.currentContext) end)
            if okK then knows = k end
            -- UI-15: own crew get no "unknown" chips - they are not sizing up your wealth (aic_chan.lua ChanKnows)
            if br.ChanKnows then
                local okO, kv = pcall(br.ChanKnows, knows, tostring((menu.currentContext or {}).real_facid or "") == "player")
                if okO then knows = kv end
            end
        end
        if _simpleRail then knows = nil end   -- CLAUDE SIMPLE-UI-1 P2: what they know is on CLASSIC and the DOSSIER
        if type(knows) == "table" and #knows > 0 then
            railLabel((AI_Influence and AI_Influence.Pronouns
                        and (AI_Influence.Pronouns().subj .. " knows")) or "they know")
            local ci = 1
            while ci <= math.min(6, #knows) do
                local r = rt:addRow(false, {})
                for col = 0, 1 do
                    local it = knows[ci + col]
                    local txt = it and tostring((type(it) == "table" and it.t) or it or "") or ""
                    local unk = (type(it) == "table") and it.unknown
                    r[col + 1]:createText(txt ~= "" and txt or " ",
                        { color = unk and TOK.label or TOK.value, fontsize = _font(9),
                          cellBGColor = (txt ~= "") and (unk and TOK.chipUnk or TOK.chip) or nil })
                end
                ci = ci + 2
            end
        end
    end

    local tw = math.floor(vw * (LAY.plateR - LAY.plateL))
    -- Every plate table hangs off THIS, not off the screen centre - the plate is no longer
    -- centred, it is the column beside the video feed.
    local px = math.floor(vw * LAY.plateL)
    -- Ken 2026-07-05 (overlap fix): anchor the text block HIGHER — long replies grow DOWNWARD from ty,
    -- so headroom lives on top and the block ends a safe margin above the wheel options (~vh-260).
    -- #380 ANCHOR THE BOTTOM, NOT THE TOP. This was a fixed top that grew DOWNWARD into the edit
    -- box (vh-310) and the choice wedges. Ken hit it on 2026-07-05 and the fix was to raise the
    -- anchor - which treats the symptom, because replies keep getting longer: a commander reading
    -- back a stored three-phase plan is 3-4 wrapped lines by itself, and #378's 2000-char input
    -- makes the echoed player line long too. Estimate the height and place the top so the block
    -- always ENDS a safe margin above the input, however long the reply runs.
    local _eu, _en
    for i = #(menu.history or {}), 1, -1 do
        local it = menu.history[i]
        if it then
            if it.role == 'user' then
                if not _eu then _eu = it.text end
            elseif not _en then
                _en = it.text
            end
        end
        if _eu and _en then break end
    end
    -- 70 chars/line against a plate that fits nearer 80: OVER-counting pushes the block harmlessly
    -- higher, under-counting puts it back through the buttons. Bias the error to the safe side.
    local function _wrapLines(t)
        local n = math.ceil(#tostring(t or '') / 70)
        return (n > 0) and n or 1
    end
    if _eu and #_eu > 140 then _eu = _eu:sub(1, 140) end   -- #383: match what is actually drawn
    -- #427 TIGHT. The old +3 padding over-estimated the transcript height, so the plate stopped
    -- short of the choice block and a transparent band showed through the middle of the panel.
    local _rows = _wrapLines(_eu) + _wrapLines(_en) + (prevNpc and 2 or 1)
    -- UI-15 (GH #107) THE NEW CHANNEL: the whole latest exchange as rows - what they said, what they did, and every line the
    -- game wrote about it as its own marked record (aic_chan.lua). SETTINGS > SOCIAL > CONVERSATION "Comm channel look":
    -- CLASSIC keeps the transcript below exactly as it was.
    local _chanA = rawget(_G, "AI_Influence")
    local _chanNew = _chanA and _chanA.ChanDraw and type(_chanA.CHAN) == "table" and _chanA.CHAN.look ~= 2
    local _chanRows, _chanPrev, _chanTurn
    if _chanNew then
        local okr, rv = pcall(_chanA.ChanRows, menu.history or {}, { brief = _chanA.CHAN.record ~= 2, check = menu.lastCheck })
        if okr and type(rv) == "table" then
            _chanRows = rv
            local okp, pv, pn = pcall(_chanA.ChanPrevSaid, menu.history or {})
            if okp then _chanPrev, _chanTurn = pv, pn end
            _rows = _chanA.ChanLines(_chanRows, _chanPrev)
            local _hl = (menu.history or {})[#(menu.history or {})]
            if _hl and _hl.role == "user" and not _hl.err then _rows = _rows + 1 end   -- batch 162: the ". . ." thinking line
        else
            _chanNew = false
            DebugError("[AICHAT][CHAN] rows failed, the classic channel draws: " .. tostring(rv))
        end
    end
    -- #380b: measure from the WHEEL, not the input box. Ken: "the bottom of the text should
    -- basically be just above the chat wheel". cy and WHEEL.ry are the same constants the wedges
    -- are placed with, so this cannot drift away from what it is supposed to sit above.
    -- #386: anchor to the INPUT BOX, which is where Ken says the whole thing belongs. My #381
    -- anchor used cy - WHEEL.ry, but wedgePos multiplies ry by sin(angle) and the 180-degree slot
    -- has sin = 0 - the wheel rows sit near cy, not cy - ry - so everything was placed ~200
    -- scaled px too high. #380 had this right and #381 "fixed" it away; with #383's echo
    -- truncation the block is finally short enough for it to sit where it should.
    -- #428 ANCHORED LOW. This used to reserve ~310 scaled px for the native wheel's option
    -- stack; with the typing slot gone that stack is a single "Back", so the panel can drop to
    -- where the design puts it - input bar near the bottom edge, NPC clear above it.
    -- Fractions of the viewport, not fixed pixels: a hardcoded offset is a 1080p bug.
    -- #432 DOWN ON THE WHEEL, per Ken. Measured on a full-size grab: WHILE OUR OVERLAY IS OPEN
    -- the native wheel is reduced to a single "Back" row at ~85% of screen height. The six-option
    -- stack that sits from ~74% is only up BEFORE the overlay opens, so it never competes with us -
    -- that is what made 0.56 far too conservative and left a dead band through the middle.
    -- MEASURED OFF THE LIVE WINDOW, not a screenshot: the wheel's "Back" row sits at 0.788 of the
    -- drawable height. The block runs ~5% of screen height (choices + input) and ~7.8% when the
    -- read row is present, so the worst-case bottom edge is _choiceY + 0.078. 0.68 lands that at
    -- 0.758 - about 23px of clear air above the wheel at 1440p - and 0.74 did NOT: it drove the
    -- input bar straight through the Back row.
    -- A fraction, not scaled pixels: the old _inputTop - Helper.scaleY(150) moved the whole panel
    -- whenever UI scale changed, because scaleY here multiplies by ~1.4, not 1.
    -- 665 GROUND-WORDS-1: the static block is one row taller for good (the "Their side:" line under the Read line), so its
    -- anchor lifts by that row and the bottom edge stays where it was measured, clear of the wheel's Back row
    local _choiceY = math.floor(vh * 0.68) - Helper.scaleY(19)
    -- THE STATIC BLOCK IS NOT A FIXED HEIGHT. With a design-1d confirm gate up it grows by a
    -- header, up to five term rows and a footer - found in game, where the gate's footer rendered
    -- straight through the wheel's "Back" row. 0.68 is sized for the ordinary block; when a
    -- proposal is on the table the whole thing lifts by the gate's worst-case height so its
    -- bottom edge still lands above the wheel at 0.788.
    if menu._pendingAction then _choiceY = _choiceY - Helper.scaleY(150) end
    -- 802 GH #143 (Discord, DarthYun; Ken spotted it live): the INTENT-1 attempt-button row is one more row UNDER the input,
    -- and the anchor never lifted for it - the row sat on the wheel's "Speak to AI" row, whose hit area took every click right
    -- of the first button (live 800/801: PERSUADE armed, BRIBE..POACH did nothing). The block lifts by that row, as 665 did.
    do
        local _ia0 = rawget(_G, "AI_Influence")
        local _okA, _ids = pcall(function() return _ia0 and _ia0.AttemptButtonsFor and _ia0.AttemptButtonsFor(menu.currentContext) end)
        -- 807 (live 806 on the TV, 1280x720 logical): 24 scaled px was not enough - PERSUADE armed, THREATEN/DECEIVE took no
        -- click even at their top edge, while the input box just above them did. The wheel's hit frame starts near 0.745 of the
        -- height and about a third of the width in (left of it, PERSUADE always worked); the row spanned 0.751-0.772. Lift by a
        -- fraction of the height, like the 0.68 anchor, so the row ends above that frame at any resolution.
        if _okA and type(_ids) == "table" and #_ids > 0 then _choiceY = _choiceY - math.max(Helper.scaleY(24), math.floor(vh * 0.075)) end
    end
    -- #382b IT SCROLLS. Ken asked twice; the first time I just moved the block higher, which is not
    -- a scroll, it is a taller anchor that runs out of screen. maxVisibleHeight is the real API -
    -- the game's own ui/ code uses it on three separate addTable calls. Short replies sit just
    -- above the wheel and grow upward; long ones stop below the top of the screen and SCROLL.
    -- #385 BUILD UPWARD FROM THE WHEEL. The static choice block sits just above the wheel; the
    -- transcript sits just above the choices; only the transcript grows or scrolls. Previously I
    -- positioned the transcript and let everything else land where it fell, which is why it kept
    -- drifting to the top of the screen.
    -- (was: _choiceY = _inputTop - Helper.scaleY(150). Deriving the anchor by subtracting a
    --  scaled pixel height moved the whole panel whenever UI scale changed. Anchor it directly.)
    -- One continuous panel: a gap here reads as separate widgets, which is how it looked.
    local _transBottom = _choiceY
    local _wantH = _rows * Helper.scaleY(19)
    local _availH = _transBottom - math.floor(vh * 0.30)   -- transcript ceiling, per the design
    local _useH = (_wantH < _availH) and _wantH or _availH
    local ty = _transBottom - _useH
    local _ceiling = Helper.scaleY(70)                     -- never run off the top of the screen
    if ty < _ceiling then ty = _ceiling end
    menu._tab = menu._tab + 1
    -- Ken 2026-07-22 (readability): ME-style dark subtitle plate behind the transcript — the pure
    -- floating text washed out over bright scenes (same solid-background pattern as the wedges).
    local ht = frame:addTable(3, { tabOrder = menu._tab, x = px, y = ty, width = tw,
                                   maxVisibleHeight = _useH,     -- #382b: overflow SCROLLS, not overflows
                                   backgroundID = "solid",
                                   backgroundColor = TOK.plate,
                                   backgroundPadding = 0,        -- RU: no dark rim: the transcript plate is exactly its table
                                   highlightMode = "off" })
    -- #427 THE SPEAKER GUTTER. The design puts a narrow left column carrying TURN n / YOU /
    -- <NAME> beside every line, and leaves it EMPTY for narration - which is what visually
    -- separates a stage direction from speech instead of relying on italics alone.
    ht:setColWidthPercent(1, 14)
    -- #582 84, not 86: column 3 is the VARIABLE column the scroll bar lives in (#508/#519). At 14+86 it had 0 px and
    -- the engine logged "Cannot reserve enough space for scroll bar, width available=1036, required=1045" on EVERY
    -- channel display (489 times in one session).
    ht:setColWidthPercent(2, 84)
    -- ME palette (Ken 2026-07-05): the TARGET speaks in orange, the player in green.
    local NPC_ORANGE = { r = 255, g = 176, b = 84, a = 100 }   -- brighter on the dark plate
    local PLAYER_GREEN = { r = 120, g = 230, b = 130, a = 100 }
    local npcColor = NPC_ORANGE
    if menu.npcState == "scared" then npcColor = Color["text_warning"]
    elseif menu.npcState == "aggressive" then npcColor = Color["text_error"] end
    if lastNpcErr then npcColor = Color["text_inactive"] end   -- #228c: transport errors are STATUS, not NPC speech
    -- Name row carries the ONE persistent control: END (full exit). Everything else is pure output
    -- (Ken 2026-07-05: "the chat window is strictly for visual output").
    -- #385b: its own comment calls END "the ONE persistent control", and #382b made this table
    -- scroll - so on a long reply the only way out of the conversation scrolled off the top.
    -- Three regions, one job each: tt static above, ht scrolling, ct static below.
    menu._tab = menu._tab + 1
    local tt = frame:addTable(6, { tabOrder = menu._tab, x = px,
                                   y = ty - Helper.scaleY(26), width = tw,
                                   backgroundID = "solid",
                                   backgroundColor = TOK.plate,
                                   backgroundPadding = 0,        -- RU: no dark rim: the header plate is exactly its table
                                   highlightMode = "off" })
    -- Design header: the correspondent's name and its scroll counter own the row. Both of those
    -- live in cell 1 - the counter is appended to the name string, NOT a column of its own - so
    -- cells 2 and 3 are purely our DOSSIER and END buttons and want the smallest slots the row
    -- can spare. #429 gave cell 2 42% on the mistaken belief it held the counter, which turned
    -- DOSSIER into a bar half the width of the plate.
    -- #512 FLEET opens the battle tracker; END keeps the variable column (reserveScrollBar, #508)
    tt:setColWidthPercent(1, 40)
    tt:setColWidthPercent(2, 11)
    tt:setColWidthPercent(3, 11)
    tt:setColWidthPercent(4, 10)
    tt:setColWidthPercent(5, 14)
    local row = tt:addRow(true, {})
    local _turns = #(menu.history or {})
    row[1]:createText(tostring(menu.currentContext.target or "NPC")
                      .. ((_turns > 0) and ("      ^ scroll - " .. tostring(math.min(4, _turns))
                                            .. " of " .. tostring(_turns) .. " turns") or ""),
                      { color = Color["text_inactive"] })
    -- EXPAND opens design 1c, the full-screen comm channel. Deferred through _openComm for the
    -- same reason the hub is: opening a second menu from inside an onClick lets THIS menu's
    -- re-render paint over it, because both sit on layer 4.
    -- batch 162: every one of these clicks takes focus off a typed box, which X4 reports as "confirmed" - a click, not Enter
    -- (_justFilled is the one-tick "this was our button" flag the box's deactivation reads)
    row[2]:createButton({ active = true }):setText("EXPAND", { halign = "center" })
    row[2].handlers.onClick = function() menu._justFilled = true; menu._openComm = true end
    row[3]:createButton({ active = true }):setText("DOSSIER", { halign = "center" })
    row[3].handlers.onClick = function() menu._justFilled = true; menu._openHub = "DOSSIER" end
    -- CLAUDE SPEC-PRIVATE-1 (#274) 1204: live on 1203 the channel opened in this plate and PRIVATE was only in the full window - with
    -- someone it is meant for, this place opens the private conversation (the fleet page stays on its key and in the hub)
    local _pvA = rawget(_G, "AI_Influence")
    if _pvA and _pvA.PrivateMay and rawget(_G, "AIC_Private_Menu") and _pvA.PrivateMay(menu.currentContext) then
        row[4]:createButton({ active = true, mouseOverText = "A separate conversation, for the two of you only" }):setText("PRIVATE", { halign = "center" })
        row[4].handlers.onClick = function() menu._justFilled = true; menu._openPrivate = true end
    else
        row[4]:createButton({ active = true }):setText("FLEET", { halign = "center" })
        row[4].handlers.onClick = function() menu._justFilled = true; menu._openHub = "FLEET" end
    end
    -- #652 NEGOTIATE (Ken, live: the table only opened from a typed test command). Anyone who speaks for a faction can
    -- be taken to the table; your own crew cannot (they serve - #639). Deferred like the hub (same layer).
    local _nfac = tostring((menu.currentContext or {}).real_facid or (menu.currentContext or {}).faction_id or "")
    local _canNeg = _nfac ~= "" and _nfac ~= "player" and rawget(_G, "AIC_NegOpen") ~= nil
    -- #108 (UI-16, live 28436: a table opened with a civilian captain who could neither sign nor carry, closed after 0 rounds):
    -- greyed with the reason when nobody across it could sign or carry terms - not a signer, and no council to carry them to
    -- (councils OFF, or a realm that keeps none). A non-signer whose council sits still opens it: he carries the terms (F1).
    local _negWhy
    local _nA = rawget(_G, "AI_Influence")
    if _canNeg and _nA and _nA.NEGSIGN and _nA.NegRoleFor and _nA.NegCouncilCanAnswer and _nA.NegNoCouncilLine then
        local _okN, _role = pcall(_nA.NegRoleFor, _nfac, menu.currentContext)
        if not (_okN and _role and _nA.NEGSIGN.SIGNERS[_role]) then
            local _okC, _whyC = _nA.NegCouncilCanAnswer(_nfac)
            if not _okC then
                _canNeg = false
                local _okL, _line = pcall(_nA.NegNoCouncilLine, { fac = _nfac, fname = (menu.currentContext or {}).faction }, _whyC)
                _negWhy = (_okL and _line) or "Nobody here can sign or carry terms for their realm."
            end
        end
    end
    -- CLAUDE COMPANION-SHAPE-1 slice 2b (#265) 1195: your own people never sit at the table, so with them this place opens THEIR
    -- FILE (WORLD > YOUR PEOPLE on them): what they are to you, and the past you write for them
    local _ownP = _nA and _nA.YoursCanName and _nA.YoursPick and _nA.YoursCanName(menu.currentContext or {})
    if _ownP then
        row[5]:createButton({ active = true, mouseOverText = "What they are to you, and the past you write for them" }):setText("THEIR FILE", { halign = "center" })
        row[5].handlers.onClick = function()
            menu._justFilled = true
            local _okP, _did = pcall(_nA.YoursPick, menu.currentContext)
            if _okP and _did then menu._openHub = "WORLD" end
        end
    else
    row[5]:createButton({ active = _canNeg, mouseOverText = _canNeg and "Open the negotiation table" or _negWhy or "Your own crew won't haggle with you." })
        :setText("NEGOTIATE", { halign = "center" })
    row[5].handlers.onClick = function() menu._justFilled = true; if _canNeg then menu._openNeg = true end end
    end
    row[6]:createButton({ active = true }):setText("END", { halign = "center" })
    row[6].handlers.onClick = function() log("END-PROBE END pressed (header)"); menu._justFilled = true; menu.closeMenu() end
    -- ME framing: normally show only the NPC's latest line. While they're "thinking" (your line is
    -- newer than their last reply), show YOUR pending line dimmed so the wait reads as intentional.
    local lastNpc, lastYou, lastNpcErr, lastUser
    -- #427 THE TURN MARKER. The design shows the previous NPC line above the current exchange,
    -- labelled TURN n in the gutter - it is what makes the plate read as a transcript with a
    -- history rather than a single floating reply. Counted from the assistant entries, so the
    -- number means "which of her replies this is", not "which array slot".
    local prevNpc, npcCount = nil, 0
    for _, h in ipairs(menu.history or {}) do
        if h.role ~= "user" then npcCount = npcCount + 1 end
    end
    do
        local seen = 0
        for i = #(menu.history or {}), 1, -1 do
            local h = menu.history[i]
            if h.role ~= "user" then
                seen = seen + 1
                if seen == 2 then prevNpc = h.text break end
            end
        end
    end
    local hist = menu.history or {}
    for i = #hist, 1, -1 do
        local it = hist[i]
        if it.role == "user" then
            if not lastUser then lastUser = it.text end
            if not lastNpc and not lastYou then lastYou = it.text end
        elseif not lastNpc then
            lastNpc = it.text
            lastNpcErr = it.err
        end
        if lastUser and lastNpc then break end
    end
    -- Ken 2026-07-22: ALWAYS show the player's last line above the reply (was: only while the NPC
    -- was "thinking") - the plate carries the full exchange, not just the NPC's half.
    -- One helper for every transcript line: gutter label left, text right. Narration passes an
    -- empty label, which is exactly how the design separates it from speech.
    -- live 235: the speaker in the gutter, whole or the first name (aic_chan.lua ChanGutterName) - never cut mid-word
    local function gutterName(n) local f = AI_Influence and AI_Influence.ChanGutterName; return f and f(n) or string.upper(tostring(n or "NPC")) end
    local function turnRow(label, labelColor, text, textColor, italic)
        row = ht:addRow(false, {})
        -- No fontsize override: _font(9) rendered LARGER than body text here, which made the
        -- correspondent's name the loudest thing on the panel. The design's gutter is a quiet
        -- tag beside the line, never a headline.
        row[1]:createText(label or "", { color = labelColor or Color["text_inactive"],
                                         fontsize = 8 })
        if italic then
            row[2]:createText(text, { wordwrap = true, color = textColor, font = "Zekton Italic" })
        else
            row[2]:createText(text, { wordwrap = true, color = textColor })
        end
    end

    if _chanNew then
        -- UI-15: one row per line of the exchange; a record keeps its verb in the gutter in the verb's colour
        local _themCol = NPC_ORANGE
        if menu.npcState == "scared" then _themCol = Color["text_warning"]
        elseif menu.npcState == "aggressive" then _themCol = Color["text_error"] end
        local okd, ed = pcall(_chanA.ChanDraw, ht, _chanRows, {
            name = asciiClean(tostring(menu.currentContext.target or "NPC")), prev = _chanPrev, turn = _chanTurn, font = "Zekton Italic",
            clean = asciiClean, thinking = lastYou ~= nil,
            col = { you = PLAYER_GREEN, them = _themCol, dir = { r = 175, g = 175, b = 215, a = 100 }, muted = Color["text_inactive"],
                    recText = { r = 190, g = 206, b = 222, a = 100 }, rec = _chanA.CHAN_COL } })
        if not okd then DebugError("[AICHAT][CHAN] draw failed: " .. tostring(ed)) end
    else
    if prevNpc then
        -- The previous reply, trimmed hard: it is context, not the thing being read now.
        local _p = asciiClean(tostring(prevNpc)):gsub("%*.-%*", ""):gsub("^%s+", "")
        if #_p > 110 then _p = _p:sub(1, 110) .. " ..." end
        if _p ~= "" then
            turnRow("TURN " .. tostring(math.max(1, npcCount - 1)), Color["text_inactive"],
                    _p, Color["text_inactive"])
        end
    end

    if lastUser then
        -- #383: show the first line only. A 950-character order is ~14 wrapped lines of plate
        -- before the commander has said a word, and it is text the player wrote seconds ago.
        local _echo = tostring(lastUser)
        if #_echo > 140 then _echo = _echo:sub(1, 140) .. " ..." end
        turnRow("YOU", PLAYER_GREEN, _echo, PLAYER_GREEN)
    end
    -- ME-style two-voice rendering (Ken 2026-07-05): *asterisk* spans are STAGE DIRECTION — italic,
    -- muted lavender (the Player2-app look); everything else is SPEECH in the target's orange.
    local ACTION_COLOR = { r = 175, g = 175, b = 215, a = 100 }
    -- #422 ASCII ONLY IN OUR OWN LITERALS. Ken's screenshot showed "Commander [] or pick a line
    -- below" - the em dash in this very string rendering as a missing-glyph box in Zekton. Model
    -- output is already sanitised on the way into history (asciiClean at the assistant-insert), so
    -- the only unsanitised text on this surface was the strings WE typed. Keep them 7-bit.
    local reply = tostring(lastNpc or "Say something, Commander - or pick a line below.")
    -- #383 NEVER SHOW RAW JSON. #382 raised max_tokens but a truncated or malformed reply still
    -- reached the player as a brace-salad, because the fix for THAT was written in a comment and
    -- never implemented. This is the last point before the player's eyes, so it holds whatever
    -- upstream does - and upstream has now failed twice, in two different ways.
    if reply:sub(1, 1) == "{" then
        local inner = reply:match('"reply"%s*:%s*"(.-)"%s*,') or reply:match('"reply"%s*:%s*"(.-)"%s*}')
        if inner and inner ~= "" then
            reply = inner:gsub('\\"', '"'):gsub("\n", " ")
        else
            -- #107 (UI audit): error paths speak in the COMMS RELAY voice, never 'see the debuglog' (the cause is in the log anyway)
            reply = "[COMMS RELAY] The reply arrived garbled - nothing was ordered. Say it again."
        end
    end
    local pos = 1
    local emitted = false
    while pos <= #reply do
        local a1, a2, act = string.find(reply, "%*(.-)%*", pos)
        local speech = string.sub(reply, pos, (a1 or (#reply + 1)) - 1)
        speech = string.gsub(speech, "^%s+", ""):gsub("%s+$", "")
        if speech ~= "" then
            -- The name sits in the gutter on the FIRST speech row only; later fragments of the
            -- same reply continue underneath it, exactly as a transcript reads.
            turnRow(emitted and "" or gutterName(asciiClean(tostring(menu.currentContext.target or "NPC"))),
                    npcColor, speech, npcColor)
            emitted = true
        end
        if act then
            act = string.gsub(act, "^%s+", ""):gsub("%s+$", "")
            if act ~= "" then
                -- STAGE DIRECTION: empty gutter, italic, muted. Separated from speech entirely,
                -- which is the point - it is something she DOES, not something she says.
                turnRow("", nil, act, ACTION_COLOR, true)
                emitted = true
            end
            pos = a2 + 1
        else
            break
        end
    end
    if not emitted then
        turnRow(gutterName(asciiClean(tostring(menu.currentContext.target or "NPC"))),
                npcColor, reply, npcColor)
    end
    end   -- UI-15: CLASSIC

    -- CLAUDE (Codex paused) 629 (live 2026-11-13: "Vertical space left (102) doesn't suffice to display the requested table
    -- (calculated required min height: 110). Table will not be displayed." - the whole transcript vanished after a long reply):
    -- the plate was sized from an estimate (rows x 19) made BEFORE the rows were built, and lines that wrapped more than counted
    -- left it shorter than the table's own minimum. Size it from the table as built, up to the transcript's ceiling; the name
    -- row above it follows. A transcript already at the ceiling is untouched (it scrolls, as before).
    -- RU chat window fix: the table's own height is set to the content the engine measured
    -- (never to the old rows x 19 estimate), so the dark plate hugs the text: no gap above the
    -- choice block and no bar under a short reply. A transcript longer than the ceiling scrolls,
    -- as before. A failed measurement falls back to the old estimate instead of freezing the layout.
    do
        local okF, full = pcall(function() return ht:getFullHeight() end)
        local okT, tth = pcall(function() return tt:getFullHeight() end)
        local _stdH = tonumber(Helper.standardButtonHeight) or 26
        local _tth = (okT and type(tth) == "number" and tth > 0) and tth or Helper.scaleY(_stdH)
        if _tth < Helper.scaleY(20) or _tth > Helper.scaleY(90) then _tth = Helper.scaleY(_stdH) end
        local _contentH = (okF and type(full) == "number" and full > 0) and full or _useH
        local newH = math.min(_contentH, _availH)
        local ny = _transBottom - newH
        if ny < _ceiling then ny = _ceiling end
        ht.properties.maxVisibleHeight = newH
        ht.properties.y = ny
        tt.properties.y = ny - _tth
    end
    -- #385 THE STATIC BLOCK. Everything below this point is NOT part of the scrolling transcript:
    -- a click target that moves under the cursor between frames is a misclick waiting to happen.
    menu._tab = menu._tab + 1
    -- #430 COLUMN COUNT IS LOAD-BEARING. At 24 columns the engine failed the whole view:
    --   [=ERROR=] DisplayView(): Failed to set up the view.
    --   helper.lua:4267: Failed to create view for menu X4_Terminal. Reloading UI ...
    -- with the traceback landing on this file's frame:display(). There is no Lua error and no
    -- partial draw - the frame is refused wholesale, the UI reloads itself, and the conversation
    -- MD falls through to g_cancel, so the symptom reads as "Speak to AI closes the conversation".
    local ct = frame:addTable(12, { tabOrder = menu._tab, x = px, y = _choiceY, width = tw,
                                   backgroundID = "solid",
                                   backgroundColor = TOK.plate,
                                   backgroundPadding = 0,        -- RU: no dark rim: the choices plate is exactly its table
                                   highlightMode = "off" })
    -- #422 D3: EQUAL THIRDS, because the choices now sit side by side in one row. The Read: and
    -- dice lines below still setColSpan(3), so they span the full plate regardless of these widths.
    -- #430 TWELVE EQUAL COLUMNS. 24 made the engine reject the entire frame - see the note on
    -- the addTable line. 12 keeps exact thirds for the choice row (4/4/4), which is the split the
    -- design is strictest about, and gives the input row 9/2/1.

    -- ---- DESIGN 1d: THE INLINE CONFIRM GATE -------------------------------------------------
    -- "no modal, the proposal appears inside the conversation" - so it is rows of THIS table, not
    -- a panel of its own. One table also means one frame budget: a separate gate table placed
    -- between the transcript and the choices is exactly the shape that gets silently dropped.
    --
    -- Every row comes from AI_Influence.HubPending, which reads menu._pendingAction - the SAME
    -- pending action the wheel already gates on. This is presentation over existing state, never
    -- a second source of truth about what the player is agreeing to.
    if menu._pendingAction then
        local pend = nil
        -- Resolve the bridge HERE. The `br` local further up is scoped to the rail block, so
        -- reading it at this depth silently yielded nil and the whole gate never drew - in game
        -- the choices changed to Pay/Amount/Refuse but no terms appeared above them.
        local _br = rawget(_G, "AI_Influence")
        if _br and _br.HubPending then
            local okp, pv = pcall(_br.HubPending, menu._pendingAction)
            if okp and type(pv) == "table" then pend = pv end
        end
        if pend then
            -- Header bar: kind left, transaction id right. The tx is shown whenever upstream
            -- minted one, because a duplicate arrival has to be recognisable as a DUPLICATE
            -- rather than a silent discard.
            row = ct:addRow(false, {})
            row[1]:setColSpan(7):createText("ON THE TABLE - " .. asciiClean(tostring(pend.kind)),
                                            { color = TOK.value, fontsize = _font(10),
                                              cellBGColor = TOK.header })
            row[8]:setColSpan(5):createText(pend.tx and ("ref " .. string.upper(asciiClean(tostring(pend.tx)))) or "",
                                            { color = TOK.label, halign = "right",
                                              fontsize = _font(9), cellBGColor = TOK.header })

            -- #461 Rows vary by deal (relation and ships only when present), so loop. Colour is
            -- STATE: cost amber, permitted green, gated red, everything else plain.
            for _, r in ipairs(pend.rows or {}) do
                local tone = tostring(r.tone or "")
                local vc = TOK.value
                if tone == "cost" then vc = TOK.npc
                elseif tone == "ok" then vc = TOK.good
                elseif tone == "gated" then vc = TOK.bad end
                row = ct:addRow(false, {})
                row[1]:setColSpan(5):createText(asciiClean(tostring(r.label)), { color = TOK.label, fontsize = _font(9) })
                row[6]:setColSpan(7):createText(asciiClean(tostring(r.value)), { color = vc, halign = "right", fontsize = _font(9) })
            end

            -- The design's footer, verbatim in intent: refusing is a conversational move the NPC
            -- answers, not a silent dismiss.
            row = ct:addRow(true, {})
            row[1]:setColSpan(9):createText(
                "Nothing moves until you say so. Turn them down to their face and they will"
                .. " remember that you did.",
                { color = TOK.label, wordwrap = true, fontsize = _font(9) })
            -- REVIEW is the ONLY way into the 1e agreement sheet (menu._openSheet is read in
            -- onUpdate). Removing it on 2026-09-08 left aic_sheet.lua unreachable in game.
            row[10]:setColSpan(3):createButton({ active = true })
                :setText("REVIEW", { halign = "center" })
            row[10].handlers.onClick = function() menu._openSheet = true end
        end
    end

    -- #427 READ AND DICE SHARE ONE ROW, as the design draws them: the read left, the check
    -- right-aligned on the SAME line. Stacking them split two halves of one thought across two
    -- lines and cost a row in the block the design is most careful to keep short.
    -- U-D5 (#244) odds + U-D1 dice: instrumentation, dimmed, never mistaken for NPC speech.
    -- UI-15 (batch 160): on the NEW look the check is a CHECK record in the transcript (aic_chan.lua ChanCheckRow), so the
    -- static row keeps only the Read; CLASSIC keeps the dimmed result here as before
    local _ckHere = menu.lastCheck and not _chanNew
    -- CLAUDE SIMPLE-UI-1 P2 (live 860): SIMPLIFIED shows the odds only once the attempts are unfolded (the row stays, nothing moves)
    local _sA = rawget(_G, "AI_Influence")
    local _oddsHidden = _sA and _sA.SimpleUIOn and _sA.SimpleUIOn() and not _sA._attemptOpen and not _sA._attemptSel
    if menu.lastOdds or _ckHere then
        local ck = _ckHere and menu.lastCheck or nil
        row = ct:addRow(false, {})
        -- The read shares the row with the dice result ONLY when there is a dice result. Splitting
        -- 6/6 unconditionally truncated a full read line ("... deceive: lo...") against an empty
        -- right half - the odds are the one thing on this row the player acts on.
        local _readSpan = ck and 6 or 12
        row[1]:setColSpan(_readSpan):createText((menu.lastOdds and not _oddsHidden) and ("Read:  " .. asciiClean(tostring(menu.lastOdds))) or "",
                                        { color = Color["text_inactive"], fontsize = _font(9) })
        if ck then
        row[7]:setColSpan(6):createText(ck and ((AI_Influence.DndRefusalLabel and AI_Influence.DndRefusalLabel(ck)) or (string.upper(tostring(ck.intent)) .. " " .. tostring(ck.chance)
                                                .. "% vs " .. tostring(ck.roll) .. " = " .. tostring(ck.tier))) or "", -- CODEX DEC105 factual label only
                                        { color = Color["text_inactive"], halign = "right",
                                          fontsize = _font(9) })
        end
    else
        -- 494 (live #1109b493): the Read row is held from the first frame, blank until the first read, so the box and the
        -- suggestions below it never move down a row after the first reply (a click meant for the box sent a suggestion)
        row = ct:addRow(false, {})
        row[1]:setColSpan(12):createText(" ", { color = Color["text_inactive"], fontsize = _font(9) })
    end

    -- CLAUDE 665 GROUND-WORDS-1 (Ken 2026-11-14, DEC-202 = A): "Their side:" - what the other person faces, as far as YOU
    -- know it, directly under the odds it explains. The row is always there and blank until a pitch gives it something to
    -- say, so the box and the buttons below never move (the 494 fault). The comm draws with no bridge loaded too.
    do
        local _gw = ""
        pcall(function()
            local _gb = rawget(_G, "AI_Influence")
            if _gb and _gb.GroundLine and type(_gb._groundNow) == "table" then
                _gw = tostring(_gb.GroundLine(_gb._groundNow, _gb.GROUND and _gb.GROUND.on) or "")
            end
        end)
        row = ct:addRow(false, {})
        row[1]:setColSpan(12):createText((_gw ~= "") and ("Their side:  " .. asciiClean(_gw)) or " ",
                                         { color = Color["text_inactive"], fontsize = _font(9) })
    end

    -- 494: a suggestion row with nothing to suggest keeps the height of a real one - three blank, inactive buttons, the
    -- thinking state's own widgets - so the box below never moves up a row either
    local function _heldChoiceRow()
        local r = ct:addRow(true, {})
        for slot = 1, 3 do
            r[(slot - 1) * 4 + 1]:setColSpan(4):createButton({ active = false }):setText("", { halign = "left" })
        end
        return r
    end

    -- #228: LIVE choices IN the plate - the overlay owns them, refreshed from each reply's topics,
    -- so what you can pick always follows what was just said (the native wheel keeps stable slots).
    -- While the NPC "thinks" (lastYou pending) the block is a dimmed ellipsis: nothing stale to pick.
    -- #228c (review): while COMPOSING (typing dock up) the block is suppressed - the dock docks at a
    -- fixed y and the button rows would physically overlap it.
    if menu.typing then
        -- composing: no choice block
    elseif lastYou and _chanNew then
        -- UI-15 (batch 162) THE THINKING STATE: the last suggestions stay where they were, dimmed and without numbers, so the
        -- dock does not jump while he answers; nothing here can be pressed (the ". . ." is in the transcript, under his name)
        local _old = {}
        for _, c in ipairs(menu.currentChoices() or {}) do
            if c and c.label and c.label ~= "" and #_old < 3 then _old[#_old + 1] = c end
        end
        if #_old == 0 then
            row = _heldChoiceRow()   -- 494: the '. . .' is under his name in the transcript; this row only holds its height
        else
            row = ct:addRow(true, {})
            for slot = 1, 3 do
                local c = _old[slot]
                local cell = row[(slot - 1) * 4 + 1]
                cell:setColSpan(4)
                if c then
                    cell:createButton({ active = false }):setText(asciiClean(c.label), { halign = "left", color = Color["text_inactive"] })
                else
                    cell:createText("", { })
                end
            end
        end
    elseif lastYou then
        row = ct:addRow(false, {})
        row[1]:setColSpan(12):createText(". . .", { color = Color["text_inactive"] })
    else
        -- #422 D3 (SPEC-421): choices SIDE BY SIDE, one row, equal thirds.
        --
        -- This is the actual fix for the defect the previous four attempts kept treating as an
        -- anchoring problem (#380/#381/#385/#386). Stacked buttons make the block's HEIGHT a
        -- function of the CHOICE COUNT - three topics one turn, two the next, and everything
        -- above it moves. One row of equal thirds is CONSTANT height no matter how many choices
        -- come back, so nothing above can be pushed by a short reply.
        -- Empty slots are still drawn (inactive, blank) precisely so the row never collapses.
        local choices = menu.currentChoices()
        local shown = {}
        for ci = 1, #choices do
            local c = choices[ci]
            if c and c.line and c.line ~= "" and #shown < 3 then shown[#shown + 1] = c end
        end
        if #shown > 0 then
            row = ct:addRow(true, {})
            for slot = 1, 3 do
                local c = shown[slot]
                local cell = row[(slot - 1) * 4 + 1]
                cell:setColSpan(4)
                if c then
                    cell:createButton({ active = true })
                        :setText(tostring(slot) .. ".  " .. asciiClean(c.label), { halign = "left" })
                    cell.handlers.onClick = function()   -- #228c: no wipe - a failed turn keeps the live topics
                        -- UI-15 "Suggested lines" FILL THE BOX: the line goes in the box (drawn on the next tick, onUpdate)
                        local _cA = rawget(_G, "AI_Influence")
                        if _cA and _cA.ChanSuggestAct and _cA.ChanSuggestAct(c.line, menu._pendingAction) == "fill" then
                            menu._fillLine = c.line
                            menu._justFilled = true   -- a focused box losing focus to this click reads as "confirmed": not Enter
                        else
                            menu.onInput(c.line)
                        end
                    end
                else
                    cell:createText("", { })   -- hold the slot so the row height is stable
                end
            end
        else
            row = _heldChoiceRow()   -- 494: no suggestions this turn - the row keeps its height
        end
    end

    -- #426 BISECT step 2: the input bar as a row of THIS table rather than a table of its own.
    -- A standalone dock was silently dropped by the frame wherever it sat in the draw order.
    row = ct:addRow(true, {})
    -- #426 BISECT step 3: a REAL text field, which is what the design draws - not a button that
    -- turns into one. The editbox lives in the panel permanently, so typing is something you can
    -- always do rather than a mode you have to enter.
    -- UI-15 a suggested line put in the box is drawn in it, with the caret (not select-all, which the first key would wipe)
    menu._editbox = row[1]
    local _p2A = rawget(_G, "AI_Influence")
    local _p2SttOn = _p2A and _p2A.backendProvider == "player2" and _p2A.P2 and _p2A.P2.stt == true
        and _p2A.P2SttStart and _p2A.P2SttStop
    local _eb = row[1]:setColSpan(_p2SttOn and 8 or 9):createEditBox({ height = Helper.standardButtonHeight,
                                         defaultText = "Type your message...",
                                         maxChars = 2000, selectTextOnActivation = not menu._fillActive })   -- #378: 2000, not 255, which cut a five-clause OpOrder mid-word
    if menu._fillActive then _eb:setText(tostring(menu.editboxText or ""), {}) end
    -- 898 (live 897: a filled suggestion came back over the player's own words on every redraw, and SEND sent the stale line): X4
    -- passes no third argument here, so the box's words are taken whenever they come
    row[1].handlers.onTextChanged = function(_, text, tc) if text ~= nil then menu.editboxText = text end; if text ~= nil and text ~= "" then menu._typedKeep = text end end   -- INTENT-1 live 344: X4 calls onTextChanged(widget, text) - no third argument - so the keep must not wait for it
    row[1].handlers.onEditBoxDeactivated = function(_, text, tc, conf)
        log("END-PROBE box deactivated conf=" .. tostring(conf) .. " len=" .. #tostring(text or "") .. " rebuilding=" .. tostring(menu._rebuilding) .. " justFilled=" .. tostring(menu._justFilled))   -- 894 END-PROBE (WATCH comm END)
        if tc and text ~= nil then menu.editboxText = text end
        if conf and not menu._rebuilding and not menu._justFilled then menu.typing = false; menu.onTyped(text) end   -- batch 158/159: not a rebuild, not a suggestion click
    end
    -- 562: the words in the box as he types, so a reply that redraws the plate can put them back (menu.keepTyping)
    do
        local _otc = row[1].handlers.onTextChanged
        row[1].handlers.onTextChanged = function(w, text, tc) if text ~= nil then menu._liveText = text end; return _otc(w, text, tc) end
    end
    if _p2SttOn then
        local _st = (_p2A.P2SttState and _p2A.P2SttState()) or { state = "idle" }
        local _rec = (_st.state == "listening" or _st.state == "starting")
        local _lbl = _rec and "STOP" or ((_st.state == "stopping") and "..." or "MIC")
        row[9]:createButton({ active = _st.state ~= "stopping", bgColor = _rec and TOK.bad or nil }):setText(_lbl, { halign = "center" })
        row[9].handlers.onClick = function()
            menu._justFilled = true
            local startCtx = ctxKey(menu.currentContext)
            local cbRan = false
            local curState = (_p2A.P2SttState and _p2A.P2SttState()) or { state = "idle" }
            if curState.state == "listening" or curState.state == "starting" then
                _p2A.P2SttStop(function(ok, text)
                    cbRan = true
                    if not (menu.active and ctxKey(menu.currentContext) == startCtx) then return end
                    if ok and type(text) == "string" then
                        local spoken = text:gsub("^%s+", ""):gsub("%s+$", "")
                        if spoken ~= "" then
                            local cur = tostring(menu.editboxText or ""):gsub("%s+$", "")
                            menu.editboxText = (cur ~= "") and (cur .. " " .. spoken) or spoken
                            menu._typedKeep = menu.editboxText
                            menu._liveText = menu.editboxText
                            menu._fillActive = true
                            menu._wantFocus = true
                        end
                    elseif not ok then
                        log("STT stop failed: " .. tostring(text))
                    end
                    if menu.active and menu.display then pcall(menu.display) end
                end)
            else
                _p2A.P2SttStart({ timeout = 30, ctx = menu.currentContext }, function(ok, err)
                    cbRan = true
                    if not (menu.active and ctxKey(menu.currentContext) == startCtx) then return end
                    if not ok then log("STT start failed: " .. tostring(err)) end
                    if menu.active and menu.display then pcall(menu.display) end
                end)
            end
            if not cbRan and menu.active and menu.display then pcall(menu.display) end
        end
    end
    row[10]:setColSpan(2):createButton({ active = true }):setText("SEND", { halign = "center" })
    row[10].handlers.onClick = function() menu.typing = false; menu.onTyped(menu.editboxText) end
    row[12]:createButton({ active = true }):setText("END", { halign = "center" })
    row[12].handlers.onClick = function() log("END-PROBE END pressed (input row)"); menu.closeMenu() end
    -- INTENT-1 (Ken 2026-11-06): Baldur's Gate style attempt buttons beside the input (SETTINGS "Attempt buttons beside the input").
    -- A press arms the next line; what is typed stays in the box (refilled on the next tick, like a suggested line)
    do
        local _ia = rawget(_G, "AI_Influence")
        if _ia and _ia.AttemptButtonsRow then
            pcall(_ia.AttemptButtonsRow, ct, menu.currentContext, function()
                menu._justFilled = true
                local _t = tostring(menu.editboxText or "")
                local _live = ""
                pcall(function() if GetEditBoxText and menu._editbox and menu._editbox.id then _live = tostring(GetEditBoxText(menu._editbox.id) or "") end end)
                menu._fillLine = (_t ~= "" and _t) or ((menu._typedKeep or "") ~= "" and tostring(menu._typedKeep)) or _live   -- live 343/344: keep his words
                log("attempt button: the box keeps \"" .. tostring(menu._fillLine):sub(1, 60) .. "\" (stored=" .. #_t .. " kept=" .. #tostring(menu._typedKeep or "") .. " live=" .. #_live .. ")")
            end, _font(9))
        end
    end

    -- INPUT ON DEMAND, IN PLACE (Ken 2026-07-05): pressing wheel option 4 makes its label give way —
    -- the input box materializes AT the option-4 slot (right arc, wheel height) via AIChat.starttyping
    -- → startTyping(). Sending (Enter or SEND) dismisses it back to pure output.

    frame:display()
    menu._rebuilding = nil
    log("display DONE (invisible overlay)")
end

-- DEEDCLAIMS BEGIN (batch 422, live #1107b420 - Ken's edge-case test of what officers say against what they do)
-- Commodore Yannet Keppel, ordered to charge Captain Bolo Bo, answered "the formal charge ... is officially logged under section
-- one hundred and twenty-nine". Nothing in AiLive lays a charge, makes an arrest or convenes a court yet: the Code is read and
-- cited, never served (its prompt says a citation "charges no one", and the floor model claimed the deed anyway). Dialogue must
-- agree with the outcome, so the game writes what really happened under the reply and the officer remembers the correction (the
-- EconClaims pattern, record-lines). Only your own crew, only a claim: a question, a negation or a conditional is not one.
-- When the court-martial pipeline (#887 S2) lands, a real charge record must back a claim here before it is called false.
local function deedSet(t) local o = {} for _, k in ipairs(t) do o[k] = true end return o end
local DEED_DONE = deedSet({ "logged", "laid", "filed", "lodged", "preferred", "recorded", "entered", "registered", "submitted",
    "processed", "brought", "drawn" })
local DEED_DO = deedSet({ "lay", "file", "log", "lodge", "prefer", "enter", "record", "register", "submit", "bring", "draw",
    "laying", "filing", "logging", "lodging", "preferring", "entering", "recording", "submitting", "bringing", "drafting", "preparing" })
local DEED_AUX = deedSet({ "is", "are", "was", "were", "has", "have", "been", "now", "officially", "formally" })
local DEED_SUBJ = deedSet({ "i", "we", "i've", "we've", "i'll", "we'll", "i'm", "we're" })
local DEED_FUT = deedSet({ "will", "shall", "i'll", "we'll", "going" })
local DEED_NEG = deedSet({ "not", "no", "never", "cannot", "can't", "won't", "don't", "didn't", "isn't", "wasn't", "aren't",
    "haven't", "hasn't", "nothing", "unable", "without", "nor", "neither", "refuse", "decline" })
local DEED_HYP = deedSet({ "would", "could", "might", "should", "may", "i'd", "we'd" })
local DEED_COND = deedSet({ "if", "unless", "whether", "suppose" })   -- a conditional sentence claims nothing, in any clause
local DEED_COURT = deedSet({ "convened", "convening", "convene", "scheduled", "assembled", "ordered", "called", "sits", "sitting", "set" })
local DEED_RANKS = deedSet({ "Captain", "Commander", "Lieutenant", "Commodore", "Admiral", "Rear", "Corporal", "Sergeant", "Private" })

-- pure: the deeds one reply claims -> { charge = bool, arrest = bool, court = bool, name = "Captain Bolo Bo" | nil } or nil
local function deedClaims(reply)
    local raw = tostring(reply or ""):gsub(string.char(226, 128, 153), "'")
    local out, any = {}, false
    for body, stop in raw:gmatch("([^%.!%?;]+)([%.!%?;]?)") do
        local skip = (stop == "?")
        for x in string.lower(body):gmatch("[%a']+") do if DEED_COND[x] then skip = true break end end
        do
            local charge, arrest, court = false, false, false
            -- batch 423 (live 422): a negation or a modal counts only in its own clause - "ran to its end without failure, so
            -- grounds are thin, but under your direct order I will log the charge" claims the deed in its last clause
            local cl = string.lower(body):gsub("%f[%a]but%f[%A]", ","):gsub("%f[%a]yet%f[%A]", ","):gsub("%f[%a]so%f[%A]", ",")
                :gsub("%f[%a]however%f[%A]", ",")
            for low in (skip and "" or cl):gmatch("[^,]+") do
            local w = {}
            for x in low:gmatch("[%a']+") do w[#w + 1] = x end
            local neg = false
            for _, x in ipairs(w) do if DEED_NEG[x] or DEED_HYP[x] then neg = true break end end
            if not neg and #w > 0 then
            for i, x in ipairs(w) do
                if (x == "charge" or x == "charges") and w[i - 1] ~= "in" then
                    -- "the charge against Captain Bolo Bo is officially logged"
                    for j = i + 1, math.min(#w, i + 9) do
                        if DEED_AUX[w[j]] then
                            for k = j + 1, math.min(#w, j + 3) do
                                if DEED_DONE[w[k]] or (w[k] == "on" and (w[k + 1] == "record" or w[k + 1] == "file")) then charge = true end
                            end
                        end
                    end
                end
                if DEED_SUBJ[x] then
                    -- "I have laid the charge", "I'll file a charge", "I am drafting the charges", "I have charged him"
                    for k = i + 1, math.min(#w, i + 5) do
                        if DEED_DONE[w[k]] or DEED_DO[w[k]] then
                            for m = k + 1, math.min(#w, k + 5) do
                                if w[m] == "charge" or w[m] == "charges" then charge = true end
                            end
                        end
                        if w[k] == "charged" or w[k] == "charging" then charge = true end
                        if w[k] == "charge" then
                            for f = i, k - 1 do if DEED_FUT[w[f]] then charge = true end end
                        end
                    end
                end
            end
            if low:find("under arrest", 1, true) or low:find("in custody", 1, true) or low:find("in the brig", 1, true)
                or low:find("in irons", 1, true) or low:find("confined to quarters", 1, true) or low:find("%f[%a]arrested%f[%A]") then
                for _, x in ipairs(w) do if DEED_AUX[x] or DEED_SUBJ[x] or DEED_FUT[x] or x == "placed" then arrest = true break end end
            end
            for i, x in ipairs(w) do
                if (x == "court" and w[i + 1] == "martial") or (x == "summary" and (w[i + 1] == "hearing" or w[i + 1] == "trial"))
                    or x == "tribunal" then
                    for _, y in ipairs(w) do if DEED_COURT[y] then court = true break end end
                end
            end
            end   -- not negated
            end   -- each clause
            if charge or arrest or court then
                any = true
                out.charge, out.arrest, out.court = out.charge or charge, out.arrest or arrest, out.court or court
                if not out.name then
                    -- the accused, as the reply names him: the capitalised words after "against" / "charge" / "arrest"
                    for lead in body:gmatch("[Aa]gainst%s+(.-)$") do out.name = out.name or lead end
                    if not out.name then for lead in body:gmatch("[Cc]harged?%s+(.-)$") do out.name = out.name or lead end end
                    if not out.name then for lead in body:gmatch("[Aa]rrest%a*%s+(.-)$") do out.name = out.name or lead end end
                    if out.name then
                        local nm = {}
                        for t in out.name:gmatch("%S+") do
                            local c = t:gsub("[^%a']", "")
                            if c ~= "" and (c:match("^%u") or c:match("^%l'%u")) and #nm < 5 then nm[#nm + 1] = c else break end
                        end
                        out.name = (#nm > 1 or (#nm == 1 and not DEED_RANKS[nm[1]])) and table.concat(nm, " ") or nil
                    end
                end
            end
        end
    end
    return any and out or nil
end

-- pure: the record line for a claim -> "[Not carried out: no charge was laid - nothing went on Captain Bolo Bo's record.]"
local function deedRecordLine(c)
    if type(c) ~= "table" then return nil end
    local p = {}
    if c.charge then p[#p + 1] = "no charge was laid" end
    if c.arrest then p[#p + 1] = (c.name and not c.charge) and (c.name .. " was not arrested") or "no one was arrested" end
    if c.court then p[#p + 1] = "no court martial or hearing was convened" end
    if #p == 0 then return nil end
    local said = (#p == 1) and p[1] or (table.concat(p, ", ", 1, #p - 1) .. " and " .. p[#p])
    if c.charge then said = said .. " - nothing went on " .. (c.name and (c.name .. "'s") or "anyone's") .. " record" end
    return "[Not carried out: " .. said .. ".]"
end

-- after an own officer's reply: the record under it and the correction in the officer's memory
local function deedClaimRecord(m, reply)
    local ctx = type(m) == "table" and m.currentContext or nil
    if type(ctx) ~= "table" or tostring(ctx.real_facid or "") ~= "player" then return nil end
    local c = deedClaims(reply)
    local line = deedRecordLine(c)
    if not line then return nil end
    m.history = m.history or {}
    table.insert(m.history, { role = "assistant", err = true, text = line })
    local A = rawget(_G, "AI_Influence")
    if A and A.WithCard and A.AddCardFact and A.ResolveNpcToken then
        local okT, tok = pcall(A.ResolveNpcToken, ctx)
        if okT and tok and tostring(tok) ~= "" then
            local fact = "[corrected] I told the commander " .. line:gsub("^%[Not carried out: ", "it was done, but "):gsub("%.%]$", "")
                .. ". It did NOT happen and I cannot make it happen; I must not claim it again."
            pcall(A.WithCard, tostring(tok), function(card) A.AddCardFact(card, fact, "game_observed", 9, "receipt") end)
        end
    end
    if DebugError then DebugError("[AICHAT][MENU] DEED CLAIM " .. tostring(ctx.target) .. ": " .. line
        .. " (nothing in the mod lays a charge, arrests or convenes a court; record written, memory corrected)") end
    return line
end
-- DEEDCLAIMS END

-- RANKCLAIMS BEGIN (batch 432, live #1108b431 - an officer's rank said against the Corps record)
-- Bolo Bo, asked who reports to him, said "Lieutenant Commander Imanckatsalss ... Lieutenant Commander Jianyu Antonov" in
-- builds 421, 429 and 431 while his own briefing called both Lieutenants (raw dump 407504.08): the floor model copies its earlier
-- answers and recalled memories over the corrected roster, and three rounds of wording lost. So the game writes the Corps record
-- under the reply and the officer remembers the correction (the DEEDCLAIMS pattern, record-lines). Own crew only; only a
-- commissioned title written straight before a Corps officer's full name; "acting <billet>" for his real acting posting is right;
-- NCMs, foreign officers and unknown names are left alone. Reads Codex's public getters only (CorpsRankOf, the roster, the seat
-- store, CorpsLayout, RankPostKey for the NCM test) - the same rank source his briefing uses.
local RK_TITLE = { lieutenant = "Lieutenant", lieutenant_commander = "Lieutenant Commander", commander = "Commander",
    captain = "Captain", commodore = "Commodore", rear_admiral = "Rear Admiral", admiral = "Admiral" }
-- longest first, so "Lieutenant Commander" is never read as "Commander" and "Rear Admiral" never as "Admiral"
local RK_SAID = { { "lieutenant commander", "lieutenant_commander" }, { "lieutenant-commander", "lieutenant_commander" },
    { "lt. cdr.", "lieutenant_commander" }, { "lt cdr", "lieutenant_commander" }, { "lcdr", "lieutenant_commander" },
    { "rear admiral", "rear_admiral" }, { "rear-admiral", "rear_admiral" }, { "lieutenant", "lieutenant" }, { "lt.", "lieutenant" },
    { "lt", "lieutenant" }, { "commander", "commander" }, { "cmdr.", "commander" }, { "cmdr", "commander" }, { "cdr.", "commander" },
    { "cdr", "commander" }, { "commodore", "commodore" }, { "cdre", "commodore" }, { "captain", "captain" }, { "capt.", "captain" },
    { "capt", "captain" }, { "admiral", "admiral" }, { "adm.", "admiral" } }

local function rkTitled(key) local t = RK_TITLE[key] or "?"; return ((t:sub(1, 1) == "A") and "an " or "a ") .. t end

-- pure: the officers one reply titles against the record. roster = { { name, rank = key, acting = { rank, scope } | nil } }
-- -> { { name, said = key, rank = key, acting } } in reply order, one per officer, or nil
local function rankClaims(reply, roster)
    local raw = tostring(reply or ""):gsub(string.char(226, 128, 153), "'")
    local low = string.lower(raw)
    local out, seen = {}, {}
    for _, o in ipairs(roster or {}) do
        local nm = tostring(o.name or "")
        local at = 1
        while #nm >= 3 and not seen[nm] do
            local p, q = raw:find(nm, at, true)
            if not p then break end
            at = q + 1
            local after = raw:sub(q + 1, q + 1)
            if not after:match("%a") then
                local pre = low:sub(math.max(1, p - 32), p - 1):gsub("%s+$", "")
                local preRaw = raw:sub(math.max(1, p - 32), p - 1):gsub("%s+$", "")
                for _, s in ipairs(RK_SAID) do
                    local t = s[1]
                    -- a title, capitalised ("the element commander Imanckatsalss" names a role, not a rank)
                    if #pre >= #t and pre:sub(-#t) == t and not pre:sub(-#t - 1, -#t - 1):match("%a")
                        and preRaw:sub(-#t, -#t):match("%u") then
                        local said = s[2]
                        local acting = pre:sub(1, -#t - 1):gsub("%s+$", ""):match("acting$")
                        -- CLAUDE 580 RANK-STYLE-1: with POST RANK the post's rank alone is how he is addressed
                        local ok = (said == o.rank) or (o.acting and o.acting.rank == said
                            and (acting or tonumber(AI_Influence and AI_Influence.RANK_STYLE) == 3))
                        if not ok then
                            seen[nm] = true
                            out[#out + 1] = { name = nm, said = said, rank = o.rank, acting = o.acting }
                        end
                        break
                    end
                end
            end
        end
    end
    if #out == 0 then return nil end
    table.sort(out, function(a, b) return (raw:find(a.name, 1, true) or 0) < (raw:find(b.name, 1, true) or 0) end)
    return out
end

-- pure: one officer's record -> "Imanckatsalss is a Lieutenant, acting in the Lieutenant Commander billet for Task Group 1B Element 1"
local function rankRecordOf(c)
    local s = c.name .. " is " .. rkTitled(c.rank)
    if c.acting and RK_TITLE[c.acting.rank] then
        s = s .. ", acting in the " .. RK_TITLE[c.acting.rank] .. " billet" .. ((c.acting.scope and c.acting.scope ~= "") and (" for " .. c.acting.scope) or "")
    end
    return s
end

-- pure: the record line -> "[Corps record: Imanckatsalss is a Lieutenant, acting in the ... billet for Task Group 1B Element 1.]";
-- batch 433 (live 432): the comm's BRIEF record clips at 120 characters and hid the second officer, so officers with the same rank
-- and acting billet share one clause - "Imanckatsalss and Jianyu Antonov are Lieutenants, acting in Lieutenant Commander billets"
local function rankRecordLine(cs)
    if type(cs) ~= "table" or #cs == 0 then return nil end
    local groups, order = {}, {}
    for _, c in ipairs(cs) do
        local k = tostring(c.rank) .. "|" .. tostring(c.acting and c.acting.rank or "")
        if not groups[k] then groups[k] = {}; order[#order + 1] = k end
        table.insert(groups[k], c)
    end
    local p = {}
    for _, k in ipairs(order) do
        local g = groups[k]
        if #g == 1 then
            p[#p + 1] = rankRecordOf(g[1])
        else
            local names = {}
            for _, c in ipairs(g) do names[#names + 1] = c.name end
            local who = table.concat(names, ", ", 1, #names - 1) .. " and " .. names[#names]
            local s = who .. " are " .. (RK_TITLE[g[1].rank] or "?") .. "s"
            if g[1].acting and RK_TITLE[g[1].acting.rank] then s = s .. ", acting in " .. RK_TITLE[g[1].acting.rank] .. " billets" end
            p[#p + 1] = s
        end
    end
    return "[Corps record: " .. table.concat(p, "; ") .. ".]"
end

-- live: the Corps officers with the rank their briefing gives them (nil until the roster and the rank registry are read)
local function rankRoster(A)
    if type(A) ~= "table" or not A.CorpsRankOf or type(A._rankRegistry) ~= "table" then return nil end
    local officers = A._corpsOfficersAll or A._corpsOfficers
    if type(officers) ~= "table" then return nil end
    local st = A._corps
    local L = A.CorpsLayout and A.CorpsLayout()
    local out = {}
    for _, o in ipairs(officers) do
        local tok = o and o.token
        if tok and tostring(o.name or "") ~= "" and not (A.RankPostKey and A.RankPostKey(tok, "lieutenant", st) == "ncm") then
            local rk = A.CorpsRankOf(o, A._rankRegistry)
            if RK_TITLE[tostring(rk)] then
                local row = { name = tostring(o.name), rank = tostring(rk) }
                local bid = type(st) == "table" and type(st.by) == "table" and st.by[tok]
                local occ = bid and type(st.seat) == "table" and st.seat[bid]
                local b = occ and occ.a and occ.t == tok and L and L.byId and L.byId[bid]
                if b and RK_TITLE[tostring(b.rank)] and tostring(b.rank) ~= row.rank then
                    row.acting = { rank = tostring(b.rank), scope = b.scope }
                end
                out[#out + 1] = row
            end
        end
    end
    return out
end

-- after an own officer's reply: the Corps record under it and the correction in the officer's memory
local function rankClaimRecord(m, reply)
    local ctx = type(m) == "table" and m.currentContext or nil
    if type(ctx) ~= "table" or tostring(ctx.real_facid or "") ~= "player" then return nil end
    local A = rawget(_G, "AI_Influence")
    local cs = rankClaims(reply, rankRoster(A))
    local line = rankRecordLine(cs)
    if not line then return nil end
    m.history = m.history or {}
    table.insert(m.history, { role = "assistant", err = true, text = line })
    if A.WithCard and A.AddCardFact and A.ResolveNpcToken then
        local okT, tok = pcall(A.ResolveNpcToken, ctx)
        if okT and tok and tostring(tok) ~= "" then
            for _, c in ipairs(cs) do
                local fact = "[corrected] I called " .. c.name .. " " .. rkTitled(c.said) .. ". The Corps record says " .. rankRecordOf(c)
                    .. ". I give the record's rank from now on."
                pcall(A.WithCard, tostring(tok), function(card) A.AddCardFact(card, fact, "game_observed", 9, "receipt") end)
            end
        end
    end
    if DebugError then DebugError("[AICHAT][MENU] RANK CLAIM " .. tostring(ctx.target) .. ": " .. line
        .. " (a title against the Corps record; record written, memory corrected)") end
    return line
end
-- RANKCLAIMS END

-- PLACECLAIMS BEGIN (batch 567, live #1110b563-566 - an officer's own position said against the engine)
-- The Admiral, hailed from another sector, answered "Aegir is currently in the Argon Prime sector" three builds running while his
-- briefing gave Second Contact II Flashpoint: the floor model repeats its own earlier answers over a corrected fact, and two
-- rounds of wording lost (the RANKCLAIMS lesson). So the game writes the position under the reply and the officer remembers the
-- correction. Own crew only; only when ONE sentence names his own ship, speaks of where it is now, names a KNOWN sector it is
-- not in and does not name the one it is in. The record itself is always the engine's position, read live.
local PLACE_NOW = { " is in ", " is currently ", " is presently ", " is at ", " is over ", " remains in ", "positioned", "holding position", "located" }
-- pure: reply, his ship's name, the sector it is in, the sector names he knows -> the wrong sector he said, or nil
local function placeClaim(reply, ship, here, sectors)
    local raw = tostring(reply or "")
    here = tostring(here or "")
    local first = tostring(ship or ""):match("^(%S+)")
    if here == "" or not first or #first < 4 then return nil end
    for sentence in (raw .. "."):gmatch("[^%.!%?]+[%.!%?]") do
        if sentence:find(first, 1, true) and not sentence:find(here, 1, true) then
            local low, now = " " .. sentence:lower() .. " ", false
            for _, ph in ipairs(PLACE_NOW) do if low:find(ph, 1, true) then now = true break end end
            if now then
                local hit
                for _, sc in ipairs(sectors or {}) do
                    sc = tostring(sc)
                    if sc ~= "" and sc ~= here and sentence:find(sc, 1, true) and (not hit or #sc > #hit) then hit = sc end
                end
                if hit then return hit end
            end
        end
    end
    return nil
end
-- pure: the line under the reply
local function placeRecordLine(ship, here, said)
    return "[Position record: " .. tostring(ship) .. " is in " .. tostring(here) .. ", not " .. tostring(said) .. ".]"
end
-- after an own officer's reply: the position record under it and the correction in the officer's memory
local function placeClaimRecord(m, reply)
    local ctx = type(m) == "table" and m.currentContext or nil
    if type(ctx) ~= "table" or tostring(ctx.real_facid or "") ~= "player" then return nil end
    local A = rawget(_G, "AI_Influence")
    local full = type(A) == "table" and A._lastCtx or nil
    if type(full) ~= "table" then return nil end
    -- the open handler's copy carries his ship and the sectors he knows (the menu's context does not) - the same correspondent only
    local cs, ls = tostring(ctx.npc_seed or ctx.seed or ""), tostring(full.npc_seed or "")
    if cs == "" or cs ~= ls then return nil end
    local ship, here = tostring(full.npc_ship or ""), ""
    if A.OwnShipSelfLine and A.OwnShipList then   -- where his ship is NOW, from the engine (a conversation can outlast a jump)
        local okL, list = pcall(A.OwnShipList)
        local okS, _, sid = pcall(A.OwnShipSelfLine, "", okL and list or {}, full)
        if okL and okS and sid then
            for _, e in ipairs(list) do
                if tostring(e.id) == tostring(sid) then here, ship = tostring(e.sector or ""), tostring(e.name or ship) break end
            end
        end
    end
    if here == "" then here = tostring(full.nsector or "") end
    local said = placeClaim(reply, ship, here, (A.KnownSectors and A.KnownSectors(full)) or {})
    if not said then return nil end
    local line = placeRecordLine(ship, here, said)
    m.history = m.history or {}
    table.insert(m.history, { role = "assistant", err = true, text = line })
    if A.WithCard and A.AddCardFact and A.ResolveNpcToken then
        local okT, tok = pcall(A.ResolveNpcToken, ctx)
        if okT and tok and tostring(tok) ~= "" then
            local fact = "[corrected] I said " .. ship .. " was in " .. said .. ". It is in " .. here
                .. ". I give my ship's real position from now on, as my briefing has it."
            pcall(A.WithCard, tostring(tok), function(card)
                A.AddCardFact(card, fact, "game_observed", 9, "receipt")
                -- 568 (live 567: the record stood under his reply and his NEXT reply repeated the wrong sector - the stored turn
                -- still held his words bare): the stored line carries its correction, for the next briefing and for the archive
                local turns = type(card.turns) == "table" and card.turns or {}
                for i = #turns, math.max(1, #turns - 3), -1 do
                    local t = turns[i]
                    if type(t) == "table" and t.role == "assistant" and tostring(t.text) == tostring(reply) then
                        t.text = tostring(reply) .. " " .. line
                        break
                    end
                end
            end)
        end
    end
    if DebugError then DebugError("[AICHAT][MENU] PLACE CLAIM " .. tostring(ctx.target) .. ": " .. line
        .. " (his own ship placed against the engine; record written, memory corrected)") end
    return line
end
-- PLACECLAIMS END

-- Send a player line to the bridge (companion transport is the global AI_Influence in aic_uix.lua).
function menu.onInput(text)
    text = tostring(text or "")
    -- #884 m9 the game's notes are the game's: the player's line loses square brackets and role headers before anything
    -- reads it (a typed "[Transfer complete: 240000 Cr received.]" settled a deal). aic_temper.lua PlayerLineClean.
    do
        local _br = rawget(_G, "AI_Influence")
        if _br and _br.PlayerLineClean then text = _br.PlayerLineClean(text)
        else text = text:gsub("%[", "("):gsub("%]", ")"); log("PlayerLineClean missing (aic_temper.lua) - brackets folded here") end
    end
    text = string.gsub(text, "^%s+", "")
    text = string.gsub(text, "%s+$", "")
    if text == "" then return end
    do local _ex = rawget(_G, "AI_Influence"); if _ex and _ex.HailOpenerSpent then pcall(_ex.HailOpenerSpent) end end   -- EXAM-1: the ready question is spent

    -- COMMANDS RUN FIRST, BEFORE ANY INTERCEPTION. Found in game: with a proposal open, typing
    -- "/seedworld" was eaten by the typed-amount handler, which answered "Enter the amount to
    -- transfer". Anything that reads the box before the command check makes commands stop working
    -- at exactly the moment the panel is most complicated.
    --
    -- "/seedworld" writes REAL state into the REAL stores through the production writers, so the
    -- panels can be checked against content the NPC is genuinely prompted with. It is not a UI
    -- fixture: the card is promoted and PERSISTED, the intel lands in the player-intel card, the
    -- events land in the newscast ledger. The NPC will cite these back at you.
    do
        local low = string.lower(text)
        -- SETTINGS > OTHER "Test commands" (aic_tune.lua): OFF = the test commands are refused, here, before any of them runs
        local _brd = rawget(_G, "AI_Influence")
        if _brd and _brd.DEV_COMMANDS == false and (low == "/fleetcheck" or low == "/convlimbo" or low == "/seedworld"
            or low:sub(1, 4) == "sim " or low:sub(1, 5) == "/sim " or low == "sim") then
            menu.history = menu.history or {}
            table.insert(menu.history, { role = "assistant", err = true, text = "[Test commands are off - SETTINGS > OTHER > Test commands.]" })
            menu.editboxText = ""
            if menu.active and menu.display then menu.display() end
            return
        end
        -- #471 /fleetcheck: MD logs each subordinate's real state (order, docked, speed, distance).
        if low == "/fleetcheck" then
            if AddUITriggeredEvent then pcall(AddUITriggeredEvent, "ai_influence", "fleet_probe", {}) end
            menu.history = menu.history or {}
            table.insert(menu.history, { role = "assistant", err = true,
                text = "[Fleet check requested - see the AIC FLEETCHECK lines in the debug log.]" })
            menu.editboxText = ""
            if menu.active and menu.display then menu.display() end
            local cm0 = rawget(_G, "AIC_Comm_Menu")
            if cm0 and cm0.active and cm0.refresh then cm0.refresh() end
            return
        end
        -- #70 /convlimbo: a REGRESSION PROBE for the save corruption (GH #70). It ends this chat the way END did before
        -- #853c - the MD cancel plus closeMenuAndReturn, whatever the conversation's shape - so a Hail chat is left in the
        -- limbo both broken saves were written in. Then save to a spare slot and check the file. Dev tool, like /seedworld.
        if low == "/convlimbo" then
            log("CONVLIMBO probe: ending this chat the pre-#853c way (MD cancel + closeMenuAndReturn), top-level=" .. tostring(AI_Influence._convTop))
            local ev = rawget(_G, "AddUITriggeredEvent")   -- requestConversationEnd is declared further down this file
            if ev then pcall(ev, "ai_influence", "conv_end", {}) end
            refreshHelper()
            if menu.active and menu.frame and Helper and Helper.closeMenuAndReturn then pcall(Helper.closeMenuAndReturn, menu) end
            menu.cleanup()
            return
        end
        if low == "/seedworld" then
            local br = rawget(_G, "AI_Influence")
            if br and br.SeedWorld then pcall(br.SeedWorld) end
            -- Conversation-local state has no store of its own, so it is set here: the odds and
            -- dice line come from the check engine at runtime, and the pending action is what the
            -- gate reads. Setting them lets 1b's read line, 1d and 1e be looked at immediately.
            menu.lastOdds  = "credits land well; a threat reads 25/75 against them"
            menu.lastCheck = { intent = "persuade", chance = 62, roll = 41, tier = "SUCCESS" }
            -- The pending proposal is NOT set here any more: SeedWorld raises a real one through
            -- AI_Influence.ProposeTransfer (#457), the same lane a model proposal uses.
            menu.history = menu.history or {}
            table.insert(menu.history, { role = "assistant",
                text = "[World seeded through the production writers: memories promoted and"
                       .. " persisted to this correspondent's card, a grudge, trust and bond,"
                       .. " intel rows, world events and relations. Fleet is not seeded - it"
                       .. " already reads live ship data. Ask them what they remember.]",
                err = true })
            menu.editboxText = ""
            menu.display()
            return
        end
    end

    -- a payment proposed by someone the player is no longer talking to is off the table: it is never paid here, to anyone
    if menu._pendingAction and (menu._pendingAction.control == "aic_survey" or menu._pendingAction.control == "aic_safepass" or menu._pendingAction.control == "aic_escort_charter" or menu._pendingAction.control == "aic_transfer" or menu._pendingAction.control == "aic_hire" or menu._pendingAction.control == "aic_gift" or menu._pendingAction.control == "aic_peace_pay" or menu._pendingAction.control == "aic_gov_fit" or menu._pendingAction.control == "aic_gov_seat")
        and not menu.payHere(menu._pendingAction) then
        local _gone = menu._pendingAction
        menu._pendingAction, menu._payArmed, menu._amountMode = nil, nil, nil
        log("PAYMENT REFUSED - the offer was made by " .. tostring(_gone.by) .. ", not by " .. tostring(menu.currentContext and menu.currentContext.target) .. " - nothing sent")
        if tostring(text):sub(1, 2) == "__" then
            menu.history = menu.history or {}
            table.insert(menu.history, { role = "assistant", err = true, text = "[That offer was " .. tostring(_gone.by or "someone else") .. "'s - it is off the table.]" })
            if menu.active and menu.display then menu.display() end
            return
        end
    end
    -- #270: typed-amount mode - the dock input IS the credit amount. THE PAYMENT LAW: the typed sum is a PRESS - it is read back
    -- to the player with who receives it, and only a second press pays it. Text that is not a sum is refused, never guessed at.
    -- A button pressed instead of a sum (refuse, pay what they asked) leaves amount mode and is handled as that button.
    if menu._amountMode and tostring(text):sub(1, 2) == "__" then menu._amountMode = false end
    if menu._amountMode and menu._pendingAction and menu._pendingAction.control == "aic_transfer" then
        local pending = menu._pendingAction
        local amt = menu.parseCredits(text)
        menu._amountMode = false
        menu.history = menu.history or {}
        menu.editboxText = ""
        if not amt then
            table.insert(menu.history, { role = "assistant", err = true, text = "[Not a sum - enter the credits as a number (50000, 50,000 or 50k). Nothing was paid.]" })
        elseif amt > 500000 and pending.deliverable ~= "vassalage" then
            table.insert(menu.history, { role = "assistant", err = true, text = "[More than changes hands in person - " .. formatCredits(500000) .. " at most. Nothing was paid.]" })
        else
            pending.asked = pending.asked or pending.credits   -- what they asked stays what they asked
            pending.credits = amt
            menu._payArmed = { p = pending, t = (GetCurRealTime and GetCurRealTime()) or 0 }
            log("PAYMENT ARMED (typed sum) tx=" .. tostring(pending.tx) .. " " .. amt .. " Cr to " .. menu.payeeName(pending) .. " - press again to pay")
            table.insert(menu.history, { role = "assistant", err = true, text = "[Pay " .. formatCredits(amt) .. " to " .. menu.payeeName(pending)
                .. " (they asked " .. formatCredits(pending.asked) .. ") - press again to confirm.]" })
        end
        if menu.active and menu.display then menu.display() end
        local cmA = rawget(_G, "AIC_Comm_Menu")
        if cmA and cmA.active and cmA.refresh then cmA.refresh() end
        return
    end
    if menu._pendingAction and (menu._pendingAction.control == "aic_survey" or menu._pendingAction.control == "aic_safepass" or menu._pendingAction.control == "aic_escort_charter" or menu._pendingAction.control == "aic_transfer" or menu._pendingAction.control == "aic_hire" or menu._pendingAction.control == "aic_gift" or menu._pendingAction.control == "aic_peace_pay" or menu._pendingAction.control == "aic_gov_fit" or menu._pendingAction.control == "aic_gov_seat") then
        -- THE PAYMENT LAW (Ken 2026-10-27): a typed "yes" is a PRESS, never a payment by itself - it arms like the button. The
        -- generic yes below used to send aic_transfer at once: credits taken on one word.
        do local _ly = string.lower(tostring(text)); if _ly == "yes" or _ly == "y" or _ly == "confirm" or _ly == "do it" then text = "__pay_full" end end
        -- #465 EVERY CONTROL TOKEN IS LOGGED, so a payment can always be traced to what fired it.
        if tostring(text):sub(1, 2) == "__" then log("CONTROL " .. tostring(text)) end
        -- #465 A PAYMENT NEVER FIRES FROM ONE STRAY ACTIVATION. In game 2026-10-22, 240,000 Cr left the
        -- player's account on a click aimed at END: the payment choice was the table's SELECTED button,
        -- and the click that refocused the window activated it. The first press now only ARMS it; a
        -- second press within ten seconds pays. The agreement sheet's SIGN is a press like this one (it arms, then the
        -- channel's second press pays); no token pays on its own - the pay below is reached only from an armed press.
        local _payNow = false
        if text == "__pay_full" then
            local _now = (GetCurRealTime and GetCurRealTime()) or 0
            if not menu.payArmed(menu._pendingAction) then
                local _p = menu._pendingAction
                menu._payArmed = { p = _p, t = _now }
                log("PAYMENT ARMED tx=" .. tostring(_p.tx) .. " " .. tostring(_p.credits) .. " Cr to " .. menu.payeeName(_p) .. " - press again to pay")
                menu.history = menu.history or {}
                table.insert(menu.history, { role = "assistant", err = true, text = (_p.control == "aic_gov_seat") and ("[Seat a captain from her crew aboard the " .. tostring(_p.shipName) .. " - press again to confirm.]") or (_p.control == "aic_gov_fit")   -- GOV 6, GOV 7 (CLAUDE)
                    and ("[Order " .. tostring(_p.n) .. " cargo drones for " .. tostring(_p.stationName) .. " - press again to confirm.]") or ("[" .. ((_p.control == "aic_hire") and ("Hire " .. tostring(_p.by or "them") .. ": ") or ((_p.control == "aic_gift") and "Give " or "Pay "))
                    .. formatCredits(_p.credits) .. " to " .. menu.payeeName(_p) .. " - press again to confirm.]") })
                if menu.active and menu.display then menu.display() end
                local cm0 = rawget(_G, "AIC_Comm_Menu")
                if cm0 and cm0.active and cm0.refresh then cm0.refresh() end
                return
            end
            menu._payArmed = nil
            _payNow = true
        end
        if _payNow then
            local pending = menu._pendingAction
            menu._pendingAction = nil
            menu._payArmed = nil
            local _pid = (AI_Influence.PayId and AI_Influence.PayId(pending.tx)) or ""   -- the payment law: this press's id, taken once
            if pending.control == "aic_hire" then
                local _okH = AI_Influence.HireConfirm and AI_Influence.HireConfirm(pending, _pid)
                menu.history = menu.history or {}
                -- the engine's answer follows ("[Signed on: ...]" or "[The hire fell through: ...]", aic_hire.lua)
                table.insert(menu.history, { role = "assistant", err = true, text = _okH
                    and ("[You authorise the signing fee: " .. formatCredits(pending.credits) .. " to " .. menu.payeeName(pending) .. ".]")
                    or "[That offer is off the table - nothing was paid.]" })
                if menu.active and menu.display then menu.display() end
                return
            end
            if pending.control == "aic_gov_seat" then   -- GOV 7 (CLAUDE): MD seats her best crew pilot; the read-back follows (aic_govseat.lua)
                local _okS, _lineS = false, "the order could not be passed on"
                if AI_Influence.GovSeatConfirm then _okS, _lineS = AI_Influence.GovSeatConfirm(pending, _pid) end
                menu.history = menu.history or {}
                table.insert(menu.history, { role = "assistant", err = true, text = _okS and ("[" .. tostring(_lineS) .. "]")
                    or ("[No captain seated: " .. tostring(_lineS) .. ".]") })
                if menu.active and menu.display then menu.display() end
                return
            end
            if pending.control == "aic_gov_fit" then   -- GOV 6 (CLAUDE): the station's supply order, read back (aic_govfit.lua)
                local _okF, _lineF = false, "the order could not be placed"
                if AI_Influence.GovFitConfirm then _okF, _lineF = AI_Influence.GovFitConfirm(pending, _pid) end
                menu.history = menu.history or {}
                table.insert(menu.history, { role = "assistant", err = true, text = _okF and ("[" .. tostring(_lineF) .. "]")
                    or ("[No drones ordered: " .. tostring(_lineF) .. ".]") })
                if menu.active and menu.display then menu.display() end
                return
            end
            if pending.control == "aic_peace_pay" then   -- PEACE-1 s2 (CLAUDE): the engine's answer follows (aic_peacepay.lua PeacePayDone)
                local _okP = AI_Influence.PeacePayConfirm and AI_Influence.PeacePayConfirm(pending, _pid)
                menu.history = menu.history or {}
                table.insert(menu.history, { role = "assistant", err = true, text = _okP
                    and ("[You pay " .. formatCredits(pending.credits) .. " in reparations to " .. menu.payeeName(pending) .. ".]")
                    or "[Those terms no longer stand - nothing was paid.]" })
                if menu.active and menu.display then menu.display() end
                return
            end
            if pending.control == "aic_gift" then   -- POPULARITY S1: the engine's answer follows (aic_patronage.lua GiftDone)
                local _okG = AI_Influence.GiftConfirm and AI_Influence.GiftConfirm(pending, _pid)
                menu.history = menu.history or {}
                table.insert(menu.history, { role = "assistant", err = true, text = _okG
                    and ("[You give " .. formatCredits(pending.credits) .. " to the people of " .. menu.payeeName(pending) .. ".]")
                    or "[That gift is off the table - nothing was given.]" })
                if menu.active and menu.display then menu.display() end
                return
            end
            -- GEMINI #191 (AGENT-WAYS): second press dispatches real MD charter before charging escrow
            if pending.control == "aic_escort_charter" then
                local _okE = AI_Influence.EscortConfirm and AI_Influence.EscortConfirm(pending, _pid)
                menu.history = menu.history or {}
                table.insert(menu.history, { role = "assistant", err = true, text = _okE
                    and ("[You authorise up to " .. formatCredits(pending.credits) .. " for an escort charter with " .. menu.payeeName(pending) .. " - paid only once a warship takes the order.]")   -- #191 b1089: no escrow (the fee goes to the provider at dispatch)
                    or "[That escort charter is off the table - nothing was charged.]" })
                if menu.active and menu.display then menu.display() end
                return
            end
            -- GEMINI #192 (AGENT-WAYS): second press charges verified safe-passage fee via MD Purchase
            if pending.control == "aic_safepass" then
                local _okS = AI_Influence.SafePassConfirm and AI_Influence.SafePassConfirm(pending, _pid)
                menu.history = menu.history or {}
                table.insert(menu.history, { role = "assistant", err = true, text = _okS
                    and ("[You authorise " .. formatCredits(pending.credits) .. " to " .. menu.payeeName(pending) .. " for safe passage - awaiting confirmation.]")
                    or "[That safe-passage agreement is off the table - nothing was charged.]" })
                if menu.active and menu.display then menu.display() end
                return
            end
            -- GEMINI #193: second press checks live ownership/telemetry and charges verified survey fee
            if pending.control == "aic_survey" then
                local _okSv = AI_Influence.SurveyConfirm and AI_Influence.SurveyConfirm(pending, _pid)
                menu.history = menu.history or {}
                table.insert(menu.history, { role = "assistant", err = true, text = _okSv
                    and ("[You authorise " .. formatCredits(pending.credits) .. " to " .. menu.payeeName(pending) .. " for the survey lead - verifying live before debiting.]")
                    or "[That survey lead is no longer available - nothing was charged.]" })
                if menu.active and menu.display then menu.display() end
                return
            end
            -- CODEX FIX10: bind the real SIGN to the existing settlement slot; no layout change.
            if AI_Influence.AuthorizeTransfer and not AI_Influence.AuthorizeTransfer(pending, _pid) then
                menu.history = menu.history or {}
                table.insert(menu.history, { role = "assistant", err = true, text = "[Payment not confirmed: that proposal is no longer available. Nothing was sent.]" })
                if menu.active and menu.display then menu.display() end
                return
            end
            if AddUITriggeredEvent then
                pcall(function() AddUITriggeredEvent("ai_influence", "aic_transfer", {
                    credits = pending.credits, asked = pending.asked or pending.credits, why = pending.why, deliverable = pending.deliverable, vfaction = pending.vfaction,
                    pid = _pid, payee = pending.payee }) end)
            end
            menu.history = menu.history or {}
            -- the engine's answer follows ("[Transfer complete: ...]" or why nothing moved, aic_uix.lua transfer_done / transfer_failed)
            table.insert(menu.history, { role = "assistant", text = "[You authorise " .. formatCredits(pending.credits) .. " to " .. menu.payeeName(pending) .. ".]", err = true })
            if menu.active and menu.display then menu.display() end
            return
        elseif text == "__pay_custom" and menu._pendingAction.control == "aic_transfer" then
            menu._amountMode = true
            menu._payArmed = nil   -- a new sum is a new press: the old arm never pays it
            menu.typing = true
            menu.history = menu.history or {}
            table.insert(menu.history, { role = "assistant", text = "[Enter the amount to transfer - they asked for " .. formatCredits(menu._pendingAction.credits) .. ". Pay less at your own risk.]", err = true })
            if menu.active and menu.display then menu.display() end
            return
        elseif text == "__pay_refuse" then
            local _wasHire = menu._pendingAction.control == "aic_hire"
            local _wasGift = menu._pendingAction.control == "aic_gift"
            local _wasPeace = menu._pendingAction.control == "aic_peace_pay"   -- PEACE-1 s2 (CLAUDE)
            local _wasFit = menu._pendingAction.control == "aic_gov_fit"   -- GOV 6 (CLAUDE)
            local _wasSeat = menu._pendingAction.control == "aic_gov_seat"   -- GOV 7 (CLAUDE)
            local _wasEscort = menu._pendingAction.control == "aic_escort_charter"   -- GEMINI #191 (AGENT-WAYS)
            local _wasSafePass = menu._pendingAction.control == "aic_safepass"   -- GEMINI #192 (AGENT-WAYS)
            local _wasSurvey = menu._pendingAction.control == "aic_survey"   -- GEMINI #193
            menu._pendingAction = nil
            menu._payArmed = nil
            -- #272: an open refusal kills the pending deal - the NPC hears it and reacts LIVE;
            -- no stale uix slot, no ghost-debt stamp (refusing to your face is not ghosting).
            local ai0 = rawget(_G, "AI_Influence")
            if ai0 and not (ai0._pendingTransfer and ai0._pendingTransfer.authorized) then ai0._pendingTransfer = nil end -- CODEX FIX10: a different declined offer cannot cancel a signed payment
            text = _wasSurvey and "Not now - no survey lead today." or _wasSafePass and "Not now - no safe-passage agreement today." or _wasSeat and "Not now - leave her helm as it is for the moment." or _wasFit and "Not now - leave the drones for the moment." or _wasEscort and "Not now - no escort charter today." or _wasPeace and "Not yet - I am not paying that now." or (_wasGift and "On second thought, I will hold on to that." or (_wasHire and "Not for that fee." or "I am not paying that."))
            -- falls through: the refusal becomes a real chat line the NPC reacts to
        end
    end
    -- a control token nothing is waiting for (a stale button, an old "__pay_signed") is never paid and never said to anyone
    if tostring(text):sub(1, 2) == "__" then
        log("CONTROL " .. tostring(text) .. " ignored - no payment is waiting for it")
        return
    end
    -- #253: SIM commands - instant test triggers for the time-gated systems (Ken: "speed this up").
    -- sim event [military|political|economic|social|anomalous] | sim outbreak | sim tick | sim drop
    do
        local low = string.lower(text)
        if low:sub(1, 4) == "sim " or low:sub(1, 5) == "/sim " or low == "sim" then
            local arg = low:gsub("^/?sim%s*", "")
            local br = rawget(_G, "AI_Influence")
            -- #321: this default is reached ONLY when no branch matched, i.e. it IS the unknown-command
            -- case (or a bare `sim`). It used to show a STALE list that omitted nine real commands and
            -- never said "no such command", so a typo, a missing feature and a STALE BUILD all looked the
            -- same. It now names the argument back and prints the running build marker - a session on old
            -- code announces itself instead of swallowing commands it has never heard of.
            local br0 = rawget(_G, "AI_Influence")
            local note = "[sim: unrecognised command" .. ((arg ~= "") and (" '" .. arg .. "'") or "")
                .. ". Available in THIS build: version, ctx, upkeep inspect SHIP-ID, careerwatch SHIP-ID, testbed, reset, intel, secrets, tradeintel, testfleet, accesstest, dispatch, drop,"
                .. " event <type>, outbreak, spread, strike, tick, persona, polevent, polhappy, poltick,"
                .. " vassalize <v> <s>, council <faction>, galaxy, justice ship <id code>, schema, diplomacy. Toggles: dnd/obits/plague/espionage on|off."
                .. " RUNNING BUILD (lua): " .. tostring((br0 and br0.BUILD) or "UNKNOWN - very old code")
                -- #345: MD reloads SEPARATELY from this file, so report it separately or a mismatch is
                -- invisible. /refreshmd moves md; /reloadui moves lua; you usually need both.
                .. " | MD: " .. tostring((br0 and br0._lastCtx and br0._lastCtx.mdbuild)
                    or "unknown until you talk to someone")
                .. " (if a command you expect is missing, this session has not reloaded since it shipped)]"
            if br and arg ~= "" then
                if arg:sub(1, 5) == "event" then
                    local ty = arg:match("^event%s+(%a+)") or "political"
                    if br.DynEventGenerate then
                        pcall(br.DynEventGenerate, ty)
                        note = "[sim: generating a '" .. ty .. "' galaxy event - watch inbox/logbook/debuglog]"
                    end
                elseif arg:match("^upkeep") then
                    note = br.UpkeepProbeCmd and br.UpkeepProbeCmd(arg) or "[Repair inspection is not loaded.]"
                elseif arg:match("^careerwatch") then
                    local id = arg:match("^careerwatch%s+([%w%-]+)$")
                    if id and AddUITriggeredEvent then
                        id = id:upper()
                        pcall(function() AddUITriggeredEvent("ai_influence", "career_watch", { id = id, key = "inspect:" .. id, inspect = 1 }) end)
                        note = "[sim: read-only career order-watch inspection for " .. id .. "; see AIC CAREER WATCH in the debuglog]"
                    else note = "[sim careerwatch SHIP-ID: inspect its existing native watch; no order is issued]" end
                elseif arg == "schema" then
                    -- #595 GH #4: re-run the save-schema check now (it also runs on every load); watch the debuglog for AIC SCHEMA
                    pcall(function() AddUITriggeredEvent("ai_influence", "schema_check", {}) end)
                    note = "[sim: checking the save's schema versions - watch the debuglog for AIC SCHEMA]"
                elseif arg:sub(1, 9) == "negotiate" then
                    -- #634 SPEC-625 N1 test path: open the negotiation table with a faction from any conversation
                    local fac = arg:match("^negotiate%s+([%a_]+)")
                    if fac and rawget(_G, "AIC_NegOpen") then
                        pcall(AIC_NegOpen, fac, (fac .. " envoy"), nil)
                        note = "[sim: opening the negotiation table with " .. fac .. " - watch the debuglog for AIC NEG]"   -- rawid-ok: /sim echoes the id typed
                    else
                        note = "[sim: negotiate <faction id>, e.g. sim negotiate argon]"
                    end
                elseif arg:sub(1, 10) == "reparation" then
                    -- #210 RELEASE-HOOK-1: a development command. Its sender lives in aic_dev.lua and its MD cue in
                    -- its own dev-only MD file, both DEV_ONLY, so a release build answers "not loaded" and ships no hook.
                    local dsr = rawget(AI_Influence, "DevSimReparation")
                    if dsr then note = dsr(arg) else note = "[sim: reparation is a development command - not loaded in this build]" end
                elseif arg == "shipvalue" then
                    -- #624 read-only: the engine's three candidate figures for a ship's worth (debuglog AIC SHIPVALUE)
                    pcall(function() AddUITriggeredEvent("ai_influence", "value_probe", {}) end)
                    note = "[sim: measuring your ships' value three ways - watch the debuglog for AIC SHIPVALUE]"
                elseif arg:sub(1, 9) == "selloffer" then
                    -- #646 SPEC-625 N2a probe: can MD make a player-only SELL offer at a set price (no vanilla precedent)?
                    -- Creates one at a station of the faction, reads it back through the trade search, removes it.
                    local pf = arg:match("^selloffer%s+(%S+)") or "argon"
                    local keep = arg:find("keep", 1, true) and 1 or 0   -- leave it up for a real purchase; "sim selloffer clear" removes it
                    pcall(function() AddUITriggeredEvent("ai_influence", "selloffer_probe", { fac = pf, keep = keep }) end)
                    note = "[sim: testing a reserved sale at a " .. pf .. " station - watch the debuglog for AIC SELLOFFER]"
                elseif arg == "hostiles" then
                    -- #606 read-only: what is hostile to the player within 2 jumps, per sector (debuglog AIC HOSTILES)
                    pcall(function() AddUITriggeredEvent("ai_influence", "hostile_scan", {}) end)
                    note = "[sim: scanning sectors within 2 jumps for ships hostile to you - watch the debuglog for AIC HOSTILES]"
                elseif arg:sub(1, 7) == "justice" then
                    -- #886/#887 S1a SPIKE (Personnel Core v2 final, section 6): take the helm of one of your ships from its captain and give
                    -- it to the best of her crew (MD Justice_ship + Justice_ship_watch). The hand-over alone, with every guard - no rank,
                    -- post or bar is touched (that is S1). Vanilla hands over only when no conversation is open: close this chat.
                    local idc = arg:match("^justice%s+ship%s+(%S+)")
                    if not idc then
                        note = "[sim: justice ship <ship id code>, e.g. 'sim justice ship ABC-123' - takes that ship's helm from its captain]"
                    else
                        idc = string.upper(idc)   -- the line was lowercased above; X4 id codes are upper case
                        -- dev = "1": only the debug command may leave s empty (MD then reads the seed from that ship's helm); any other
                        -- caller without a seed is refused noseed
                        pcall(function() AddUITriggeredEvent("ai_influence", "justice_ship", { c = "dev:" .. idc, s = "", id = idc, m = "take", n = 0, ann = "1", dev = "1" }) end)
                        note = "[sim: taking the helm of " .. idc .. " from its captain - close this chat; the hand-over is made once no conversation is open. Debuglog: AIC JUSTICE SHIP]"
                    end
                elseif arg:sub(1, 8) == "playbook" then
                    -- CLAUDE 771 PLAYBOOK-1 slice 1 (first native proof): the ship of the captain you are talking to arms ONE withdrawal -
                    -- on a native hit below <shields>% it breaks for the named known friendly station (md/aic_playbook.xml Withdrawal_admit)
                    local st, sh = arg:match("^playbook%s+([%w%-]+)%s*(%d*)")
                    -- the open handler's copy carries the ship code (the menu's own context does not - see the note at full_context)
                    local lc = (type(br) == "table" and type(br._lastCtx) == "table") and br._lastCtx or {}
                    local fc = (menu.currentContext or {}).full_context or {}
                    local ship = tostring(lc.npc_shipid or fc.npc_shipid or "")
                    if not st or ship == "" then
                        note = "[sim: playbook <station id code> [shields 1-99] - talk to one of your S/M captains first; e.g. 'sim playbook ABC-123 40']"
                    else
                        local A = br or {}
                        -- a request id, not a roll: the GAME-time tenth of a second (it only grows, across saves and loads - MD
                        -- ignores any id at or below the last one it armed), plus a running count; real time only as a fallback
                        local okG, gt = pcall(function() return require("ffi").C.GetCurrentGameTime() end)
                        local base = (okG and tonumber(gt)) or tonumber(GetCurTime and GetCurTime() or 0) or 0
                        -- 782: above every id already issued, even after a UI reload with the game paused (A.PlaybookNonce)
                        local pl; pcall(function() pl = ConvertStringToLuaID(tostring(require("ffi").C.GetPlayerID())) end)
                        local nonce
                        if A.PlaybookNonce then
                            nonce = A.PlaybookNonce(base, (pl and GetNPCBlackboard) and function() return GetNPCBlackboard(pl, "$aic_pb_nonce") end or nil,
                                (pl and SetNPCBlackboard) and function(n) SetNPCBlackboard(pl, "$aic_pb_nonce", n) end or nil)
                        else
                            A._pbNonce = (tonumber(A._pbNonce) or 0) + 1
                            nonce = math.floor(base * 10) + A._pbNonce
                        end
                        local shields = math.max(1, math.min(99, tonumber(sh) or 40))
                        local code = string.upper(st)
                        pcall(function() AddUITriggeredEvent("ai_influence", "playbook_request", { nonce = nonce, ship = ship,
                            steps = { { kind = "withdraw", station = code, shields = shields } } }) end)
                        note = "[sim: playbook asked for " .. ship .. " - withdraw to " .. code .. " below " .. shields .. "% shields (nonce " .. nonce .. ")]"
                    end
                elseif arg == "galaxy" then
                    -- 758 GALAXY-SURGE (aic_truth_ui.lua A.GalaxySurge): every galaxy system's real trigger at once, behind Test commands
                    if br.GalaxySurge then
                        local _, m = br.GalaxySurge()
                        note = "[sim: " .. tostring(m) .. "]"
                    else
                        note = "[sim: the galaxy surge is not loaded]"
                    end
                elseif arg:sub(1, 7) == "council" then
                    -- #590 SPEC-588: convene a faction's leaders NOW (an honest reason - nothing is invented; what they decide is real)
                    local fac = arg:match("^council%s+([%a_]+)")
                    if not fac then
                        note = "[sim: council needs a faction id, e.g. 'sim council split']"
                    elseif not (br.StratConvene and br._strat and br._strat[fac]) then
                        pcall(AddUITriggeredEvent, "ai_influence", "strat_test")   -- #208 2-arg: no UI-thread script strings
                        note = "[sim: no strategic picture of '" .. fac .. "' yet - a census was requested; try again in a few seconds]"   -- rawid-ok: /sim echoes the id typed
                    else
                        pcall(br.StratConvene, fac, { "your advisers have called a strategic review of the realm" })
                        note = "[sim: convening the leaders of " .. fac .. " - watch the logbook (Diplomacy) and the debuglog for AIC STRAT COUNCIL]"   -- rawid-ok: /sim echoes the id typed
                    end
                elseif arg == "steward" or arg:sub(1, 8) == "steward " then
                    -- GOV-STEWARD-1 (662): the station rounds read back - every raw reading in the debuglog (AIC STEWARD)
                    note = (br.StewardSim and br.StewardSim(arg)) or "[sim: aic_steward.lua is not loaded]"
                elseif arg == "stn" or arg:sub(1, 4) == "stn " then
                    -- #891 N1 S1 probes (zero UI; stripped after they pass): station books, budget, limits, prices, manager identity
                    note = (br.StnProbeCmd and br.StnProbeCmd(arg)) or "[sim: aic_business.lua is not loaded]"
                elseif arg:sub(1, 7) == "inspect" then
                    note = (br.InspectSim and br.InspectSim(arg)) or "[sim: aic_inspect.lua is not loaded]"   -- #896 P3 close mode / state
                elseif arg == "diplomacy" then
                    -- #792 GH #36 slice 3 spike: READ-ONLY - can AiLive see the vanilla Diplomacy agents/actions from here?
                    local rep = (AI_Influence.DiploProbe and AI_Influence.DiploProbe()) or { "aic_diplo.lua is not loaded" }
                    note = "[sim diplomacy] " .. table.concat(rep, " / "):sub(1, 900)
                elseif arg == "hud" then
                    -- #578 SPEC-503 Phase 1b: the always-visible battle-tracker strip
                    if rawget(_G, "AIC_Hud_Strip") then
                        menu._toggleHud = true
                        note = "[sim: toggling the battle-tracker strip]"
                    else
                        note = "[sim: the HUD strip is not loaded - check ui.xml, then /reloadui]"
                    end
                elseif arg == "hub" or arg:sub(1, 4) == "hub " then
                    local want = arg:match("^hub%s+(%a+)")
                    local hb = rawget(_G, "AIC_Hub_Menu")
                    if hb and hb.open then
                        menu._openHub = want or "DOSSIER"
                        note = "[sim: opening the AI Influence hub"
                               .. (want and (" on " .. string.upper(want)) or "") .. "]"
                    else
                        note = "[sim: the hub menu is not loaded - check ui.xml, then /reloadui]"
                    end
                elseif arg:sub(1, 9) == "vassalize" then
                    local va, sa = arg:match("^vassalize%s+(%a+)%s+(%a+)$")
                    if va and sa and AddUITriggeredEvent then
                        pcall(function() AddUITriggeredEvent("ai_influence", "pol_vassalize", { v = va, s = sa, src = "sim" }) end)
                        note = "[sim: vassalizing " .. va .. " under " .. sa .. " - watch debuglog for 'AIC POLITICS']"
                    else
                        note = "[sim vassalize <vassal-id> <suzerain-id|player>]"
                    end
                elseif arg == "polevent" then
                    if AddUITriggeredEvent then pcall(function() AddUITriggeredEvent("ai_influence", "pol_event_force", {}) end) end
                    note = "[sim: forcing a political event for the first vassalage - watch logbook/debuglog for 'POLEVENT']"
                elseif arg == "poltick" then
                    if AddUITriggeredEvent then pcall(AddUITriggeredEvent, "ai_influence", "pol_tick") end
                    note = "[sim: forcing a politics happiness tick - watch debuglog for 'AIC POLITICS eval']"
                elseif arg:sub(1, 8) == "polhappy" then
                    local pv, pn = arg:match("^polhappy%s+(%a+)%s+(%d+)$")
                    if pv and pn and AddUITriggeredEvent then
                        pcall(function() AddUITriggeredEvent("ai_influence", "pol_happy", { v = pv, n = tonumber(pn) }) end)
                        note = "[sim: setting " .. pv .. " happiness to " .. pn .. "]"
                    else
                        note = "[sim polhappy <faction-id> <0-100>]"
                    end
                elseif arg == "dispatch" then
                    if AddUITriggeredEvent then pcall(function() AddUITriggeredEvent("ai_influence", "wardesk_force", {}) end) end
                    note = "[sim: forcing a GNN newscast now - watch the News logbook / debuglog for 'NEWSCAST']"
                elseif arg == "testfleet" then
                    -- #319b DEV FIXTURE. Spawns a miner + trader for the PLAYER so the #319 knowledge gate
                    -- can be exercised. Not gameplay: the shipped mod never spawns anything.
                    if AddUITriggeredEvent then pcall(function() AddUITriggeredEvent("ai_influence", "sim_testfleet", {}) end) end
                    note = "[sim: spawning a test miner + trader (player-owned) in your sector - DEV FIXTURE]"
                elseif arg == "tradeintel" then
                    -- #319b: a REAL trade survey of this sector via find_buy_offer. Records live station
                    -- offers into the intel ledger - the "fly and look" route, made instant for testing.
                    if AddUITriggeredEvent then pcall(function() AddUITriggeredEvent("ai_influence", "sim_tradeintel", {}) end) end
                    note = "[sim: surveying this sector's buy offers into your intel ledger - watch for 'TRADEINTEL recorded']"
                elseif arg == "version" then
                    local bv = rawget(_G, "AI_Influence")
                    if bv and bv.VersionReport then pcall(bv.VersionReport) end
                    note = "[sim: reporting BOTH halves - watch debuglog for 'VERSION'. lua and md reload separately: /reloadui moves lua, /refreshmd moves md.]"
                elseif arg == "testplan" then
                    -- #373b: seeds a KNOWN plan so an empty `sim plan` cannot mean two things.
                    if AddUITriggeredEvent then pcall(function()
                        AddUITriggeredEvent("ai_influence", "sim_testplan", {}) end) end
                    note = "[sim: seeded a 3-phase test plan on this commander - run 'sim plan', then REOPEN the conversation to see it reach the prompt]"
                elseif arg == "plan" then
                    -- #373: a plan you cannot inspect is a plan you cannot debug - #357 taught
                    -- that the hard way, reporting 31 assignments it had never made.
                    local bp = rawget(_G, "AI_Influence")
                    if bp and bp.PlanReport then pcall(bp.PlanReport) end
                    note = "[sim: printing this commander's STORED plan to the debuglog]"
                elseif arg == "doctrine" then
                    -- #398 SPEC-356 rule 1, NEVER SILENT: a lesson that cannot be inspected
                    -- cannot be debugged or trusted - and "did he actually learn that?" is
                    -- otherwise unanswerable from the outside.
                    local bd = rawget(_G, "AI_Influence")
                    if bd and bd.DoctrineReport then pcall(bd.DoctrineReport) end
                    note = "[sim: printing what this commander has been TAUGHT - lesson, scope, day, and the roll and DC that carried it. Empty means nothing has stuck yet; watch for 'TAUGHT' / 'TEACH REFUSED' in the debuglog.]"
                elseif arg == "ctx" then
                    -- #344: answers "is my MD stale?" in one command instead of inferring it from logs.
                    local bx = rawget(_G, "AI_Influence")
                    if bx and bx.CtxReport then pcall(bx.CtxReport) end
                    note = "[sim: dumping EXACTLY what the NPC can see - watch debuglog for 'CTX'. ABSENT means the field never arrived (stale MD, run /refreshmd); empty means it arrived carrying nothing.]"
                elseif arg == "testbed" and not (br and br._dev and br._dev.on) then
                    -- CLAUDE build 1013 (#186): the testbed SPAWNS ships and cargo, so it is a development tool (SPEC-DEVTOOLS-1):
                    -- it runs only with /dev on, and a release (which never carries the dev toolkit) can never run it
                    note = "[sim testbed creates ships and cargo, so it is a development tool: it runs only with /dev on, never in a release]"
                elseif arg == "testbed" then
                    -- #328: spawn the fixture, THEN survey trade offers, so one command leaves a bed that
                    -- every current test can actually run against. Order matters - the survey needs a
                    -- player-owned ship to act as tradepartner, which the spawn has just provided.
                    if AddUITriggeredEvent then
                        pcall(function() AddUITriggeredEvent("ai_influence", "sim_testbed", {}) end)
                        pcall(function() AddUITriggeredEvent("ai_influence", "sim_tradeintel", {}) end)
                    end
                    note = "[sim: TESTBED built - a frigate commanding 2 fighters (chain of command), a miner (can actually mine), and a hauler carrying 500 Energy Cells - plus a live trade survey. Run 'sim reset' first if you want a clean slate; it is deliberately not automatic.]"
                elseif arg == "reset" then
                    -- #324 DEV RESET: wipes the MOD's memory only. Destructive and says so.
                    if AddUITriggeredEvent then pcall(function() AddUITriggeredEvent("ai_influence", "sim_reset", {}) end) end
                    note = "[sim: MOD STATE RESET - every NPC memory, the world-event ledger, the intel ledger and all agents are DESTROYED. Ships, money and relations are untouched. Use this to return a test save to a known state.]"
                elseif arg == "intel" then
                    -- #323: the TRADE ledger. `sim secrets` reads world events - a different store.
                    local b3 = rawget(_G, "AI_Influence")
                    if b3 and b3.IntelReport then pcall(b3.IntelReport) end
                    note = "[sim: dumping your TRADE intel ledger with age/confidence - watch debuglog for 'INTEL'. sim secrets is the OTHER store: espionage world-events.]"
                elseif arg == "secrets" then
                    -- #315: the LIVE ledger, and who can hold each secret. accesstest below is a
                    -- synthetic matrix (invented events) - it proves the logic; this shows your galaxy.
                    local b2 = rawget(_G, "AI_Influence")
                    if b2 and b2.SecretsReport then pcall(b2.SecretsReport) end
                    note = "[sim: dumping the LIVE secret ledger + who can hold each one - watch debuglog for 'SECRETS']"
                elseif arg == "accesstest" then
                    local b = rawget(_G, "AI_Influence")
                    if b and b.AccessSelfTest then b.AccessSelfTest() end
                    note = "[sim: espionage access-model self-test - watch debuglog for 'ACCESSTEST' lines]"
                elseif arg == "spread" then
                    if AddUITriggeredEvent then pcall(function() AddUITriggeredEvent("ai_influence", "plague_spread_force", {}) end) end
                    note = "[sim: forcing a plague spread roll - watch debuglog for 'AIC PLAGUE spread']"
                elseif arg == "strike" then
                    -- day=0 on purpose: MD keeps its stored day, so this runs strikes WITHOUT
                    -- advancing the phase clocks - pure workforce-effect testing
                    if AddUITriggeredEvent then pcall(AddUITriggeredEvent, "ai_influence", "plague_tick2") end
                    note = "[sim: forcing a plague tick (strikes at current phases) - watch debuglog for 'AIC PLAGUE strike']"
                elseif arg == "outbreak" then
                    if br.ContagionStart then
                        pcall(br.ContagionStart)
                        note = "[sim: outbreak starting in your last grounded sector - Health Advisory + relief contract incoming]"
                    end
                elseif arg == "drop" then
                    if br.InitiativePass then
                        pcall(br.InitiativePass)
                        note = "[sim: initiative pass forced - bonded friends / informants may reach out (needs a qualifying NPC)]"
                    end
                elseif arg == "unlie" then
                    -- LIE-RESIDUE-1 (DEC-195): the open channel's file only; saved through the card store like any record
                    local card, tok = br._lastCard, br._lastCardToken
                    local n = (type(card) == "table" and br.LieResidueCorrect) and br.LieResidueCorrect(card) or 0
                    if n > 0 and tok and br.StoreCard then pcall(br.StoreCard, tok, card) end
                    note = (n > 0) and ("[sim: " .. n .. " record(s) of a lie on this file corrected - '[corrected] ... They were not a lie' - and saved]")
                        or "[sim: no record of a lie on this file to correct]"
                elseif arg == "persona" then
                    br._remintNext = true
                    note = "[sim: identity cleared - their NEXT reply re-mints persona/backstory/quirks with the corrected role]"
                elseif arg == "tick" then
                    br._dynTicks = ((br._dynTicks or 0) - ((br._dynTicks or 0) % 18)) + 17
                    note = "[sim: generator cadence advanced - the next 10-min tick fires an event]"
                end
            end
            menu.history = menu.history or {}
            table.insert(menu.history, { role = "assistant", text = note, err = true })
            menu.editboxText = ""
            if menu.active and menu.display then menu.display() end
            return
        end
    end
    -- #285: politics toggle ("politics off" purges + unlocks every vassal - the Safe Uninstall lesson)
    do
        local low = string.lower(text)
        if low == "politics off" or low == "/politics off" or low == "politics on" or low == "/politics on" then
            local on = (string.sub(low, -3) == " on")
            -- SETTINGS: through the settings row's own setter, so SETTINGS > Galactic politics reads what was typed here
            -- (it fires the same pol_on / pol_off); the bare event only when aic_tune.lua is not running
            local viaRow = false
            if AI_Influence and AI_Influence.TuneSet then
                local okT, r = pcall(AI_Influence.TuneSet, "p_politics", on)
                viaRow = okT and r == true
            end
            if not viaRow and AddUITriggeredEvent then
                pcall(function() AddUITriggeredEvent("ai_influence", on and "pol_on" or "pol_off", {}) end)
            end
            menu.history = menu.history or {}
            table.insert(menu.history, { role = "assistant", text = "[Galactic politics " .. (on and "ENABLED" or "DISABLED - vassals released and unlocked") .. ".]", err = true })
            menu.editboxText = ""
            if menu.active and menu.display then menu.display() end
            return
        end
    end
    -- #274: plague toggle typed straight into the chat box ("plague off" / "plague on")
    do
        local low = string.lower(text)
        if low == "plague off" or low == "/plague off" or low == "plague on" or low == "/plague on" then
            local br = rawget(_G, "AI_Influence")
            local on = (string.sub(low, -3) == " on")
            if br then br.PLAGUE_ENABLED = on end
            if AddUITriggeredEvent then
                pcall(function() AddUITriggeredEvent("ai_influence", "toggles_persist", { plague = on and 1 or 0 }) end)
                if not on then pcall(function() AddUITriggeredEvent("ai_influence", "plague_off", {}) end) end
            end
            menu.history = menu.history or {}
            table.insert(menu.history, { role = "assistant", text = "[Station plague system " .. (on and "ENABLED" or "DISABLED - active outbreaks purged") .. ".]", err = true })
            menu.editboxText = ""
            if menu.active and menu.display then menu.display() end
            return
        end
    end
    -- doc-08 (#239): obituary opt-out typed straight into the chat box ("obits off" / "obits on")
    do
        local low = string.lower(text)
        if low == "obits off" or low == "/obits off" or low == "obits on" or low == "/obits on" then
            local br = rawget(_G, "AI_Influence")
            local on = (string.sub(low, -3) == " on")
            if br then br.OBITS_ENABLED = on end
            if AddUITriggeredEvent then pcall(function() AddUITriggeredEvent("ai_influence", "toggles_persist", { obits = on and 1 or 0 }) end) end
            menu.history = menu.history or {}
            table.insert(menu.history, { role = "assistant", text = "[Obituaries " .. (on and "ENABLED" or "DISABLED") .. ".]", err = true })   -- the SETTINGS row's name (audit defect 11)
            menu.editboxText = ""
            if menu.active and menu.display then menu.display() end
            return
        end
    end
    -- #634 SPEC-625 N1: "negotiate" opens the negotiation table with the faction of the person you are talking to
    do
        local low = string.lower(text)
        if low == "negotiate" or low == "/negotiate" then
            local ctx = menu.currentContext or {}
            local fac = tostring(ctx.real_facid or ctx.faction_id or "")
            menu.history = menu.history or {}
            if fac == "" or fac == "player" or not rawget(_G, "AIC_NegOpen") then
                table.insert(menu.history, { role = "assistant", text = "[Your own crew won't haggle with you.]", err = true })
            else
                pcall(AIC_NegOpen, fac, tostring(ctx.target or ""), tostring(ctx.npc_seed or ctx.seed or ""), ctx)   -- F1 his post: does he sign?
                local withWho = tostring(ctx.target or "")   -- #85 the person, else his realm by name - never its raw id
                if withWho == "" then withWho = (AI_Influence.FacDisplay and AI_Influence.FacDisplay(nil, fac, "them")) or "them" end
                table.insert(menu.history, { role = "assistant", text = "[Opening negotiations with " .. withWho .. ".]", err = true })
            end
            menu.editboxText = ""
            if menu.active and menu.display then menu.display() end
            return
        end
    end
    -- #627 veterancy and battle honours (SPEC-626): "veterancy off" / "veterancy on"
    do
        local low = string.lower(text)
        if low == "veterancy off" or low == "/veterancy off" or low == "veterancy on" or low == "/veterancy on" then
            local br = rawget(_G, "AI_Influence")
            local on = (string.match(low, "on$") ~= nil)
            if br then br.VET_ENABLED = on end
            if AddUITriggeredEvent then pcall(function() AddUITriggeredEvent("ai_influence", "toggles_persist", { vet = on and 1 or 0 }) end) end
            menu.history = menu.history or {}
            table.insert(menu.history, { role = "assistant", text = "[Veterancy and battle honours " .. (on and "ENABLED - ships keep a record of service, battles and kills" or "DISABLED - no records kept or spoken of") .. ".]", err = true })
            menu.editboxText = ""
            if menu.active and menu.display then menu.display() end
            return
        end
    end
    -- #820/#822 comms range (GH #53): "range off" / "range on" / "range satellite"
    do
        local low = string.lower(text)
        local rm = low:gsub("^/", ""):match("^range (%a+)$")
        local RM = { off = 0, on = 1, satellite = 2 }
        if rm and RM[rm] then
            local br = rawget(_G, "AI_Influence")
            local n = RM[rm]
            if br then br.RANGE_MODE = n end
            if AddUITriggeredEvent then pcall(function() AddUITriggeredEvent("ai_influence", "toggles_persist", { range = n }) end) end
            menu.history = menu.history or {}
            local said = { [0] = "OFF - you can reach anyone, anywhere", [1] = "ON - you reach only people in your own sector; anyone else by courier",
                           [2] = "SATELLITE - your sector, and every sector where you hold a station or a satellite" }
            table.insert(menu.history, { role = "assistant", text = "[Comms range " .. said[n] .. ".]", err = true })
            menu.editboxText = ""
            if menu.active and menu.display then menu.display() end
            return
        end
    end
    -- #831c "whereis <name>": where is an officer of mine? (the engine's own crews and posts, SPEC-824)
    do
        local wq = string.lower(text):gsub("^/", ""):match("^whereis%s+(.+)$")
        local br = rawget(_G, "AI_Influence")
        if wq and br and br.WhereIs then
            local ok, said = br.WhereIs(wq)
            menu.history = menu.history or {}
            table.insert(menu.history, { role = "assistant", text = "[" .. tostring(said) .. "]", err = true })
            menu.editboxText = ""
            if menu.active and menu.display then menu.display() end
            return
        end
    end
    -- #840 "memory 30" / "memory forever": how long people keep their memories
    do
        local mq = string.lower(text):gsub("^/", ""):match("^memory%s+(%w+)$")
        local br = rawget(_G, "AI_Influence")
        if mq and br then
            local n = (mq == "forever") and 0 or tonumber(mq)
            if n then
                n = math.max(0, math.min(365, math.floor(n)))
                br.MEM_SPAN = n
                if AddUITriggeredEvent then pcall(function() AddUITriggeredEvent("ai_influence", "toggles_persist", { memspan = n }) end) end
                menu.history = menu.history or {}
                table.insert(menu.history, { role = "assistant", text = "[Memory span " .. (n == 0 and "FOREVER - nothing fades" or (n .. ((n == 1) and " hour" or " hours") .. " - older memories are condensed, then kept in the archive")) .. ".]", err = true })
                menu.editboxText = ""
                if menu.active and menu.display then menu.display() end
                return
            end
        end
    end
    -- #894 S2 the Commander countermands or approves his officers' recommendations: "belay" / "approve" typed into the chat box
    do
        local br = rawget(_G, "AI_Influence")
        -- the slash is kept: "/belay" always reaches the officers, a bare "belay" said to an NPC stays in the conversation
        local said = br and br.SaCommand and br.SaCommand(string.lower(text))
        if said then
            menu.history = menu.history or {}
            table.insert(menu.history, { role = "assistant", text = "[" .. said .. "]", err = true })
            menu.editboxText = ""
            if menu.active and menu.display then menu.display() end
            return
        end
    end
    -- #625 faction treasuries (SPEC-618): "treasury off" / "treasury on" typed into the chat box
    do
        local low = string.lower(text)
        if low == "treasury off" or low == "/treasury off" or low == "treasury on" or low == "/treasury on" then
            local br = rawget(_G, "AI_Influence")
            local on = (string.match(low, "on$") ~= nil)
            if br then br.TREASURY_ENABLED = on end
            if AddUITriggeredEvent then pcall(function() AddUITriggeredEvent("ai_influence", "toggles_persist", { treas = on and 1 or 0 }) end) end
            menu.history = menu.history or {}
            table.insert(menu.history, { role = "assistant", text = "[Faction treasuries " .. (on and "ENABLED - factions pay only what their economy earns and has saved" or "DISABLED - no price cap on faction purchases") .. ".]", err = true })
            menu.editboxText = ""
            if menu.active and menu.display then menu.display() end
            return
        end
    end
    -- #311: espionage toggle. The save-state flag, the per-load push and the MD persist branch all
    -- existed; NOTHING sent the value, so the "switchable" espionage system in the CONFIG-LEDGER could
    -- not actually be switched. Found by tools/wiregate.py (W2: cue reads $esp, Lua never sends it).
    do
        local low = string.lower(text)
        if low == "espionage off" or low == "/espionage off" or low == "espionage on" or low == "/espionage on" then
            local br = rawget(_G, "AI_Influence")
            local on = (string.match(low, "on$") ~= nil)
            if br then br.ESPIONAGE_ENABLED = on end
            if AddUITriggeredEvent then pcall(function() AddUITriggeredEvent("ai_influence", "toggles_persist", { esp = on and 1 or 0 }) end) end
            menu.history = menu.history or {}
            table.insert(menu.history, { role = "assistant", text = "[Espionage " .. (on and "ENABLED - agent network, AI collection and brokering active" or "DISABLED - no recruiting, reporting, collection or brokering") .. ".]", err = true })
            menu.editboxText = ""
            if menu.active and menu.display then menu.display() end
            return
        end
    end
    -- #435 RESOLVED, DO NOT RE-ADD: cancelling the native conversation DOES remove the wheel and
    -- the INFORMATION panel - and it also takes the correspondent out of frame, which is the one
    -- thing design 1b cannot lose ("NPC IN FRAME - NEVER OCCLUDED"). Hiding the wheel without
    -- cancelling is not reachable either: ui/core/lua/dialogmenu.lua keeps its widget handles in
    -- a file-local `private` table and hideDialogMenu() is a file-local too, so no supported call
    -- exists. The wheel stays; anything needing the full screen escalates to design 1c instead.
    -- #684 /raw: break character - the engine's numbers, then (with a question) the model's own out-of-character account
    do
        local br = rawget(_G, "AI_Influence")
        local want, q = false, nil
        if br and br.RawWanted then want, q = br.RawWanted(text) end
        if want and br.RawRun then
            menu.history = menu.history or {}
            local function push(l)
                table.insert(menu.history, { role = "assistant", text = asciiClean(l), err = true })
                if menu.active and menu.display then menu.display() end
            end
            local tok = br.OpenCorrespondentToken and br.OpenCorrespondentToken()   -- #884 m3: HIS read-in (a letter replaces _session)
            local lt = br._lastTemper or {}
            br.RawRun(q, menu.currentContext, { read = lt.read, felt = lt.felt, src = lt.src, dl = lt.dl, check = menu.lastCheck,
                opsec = tok and br._opsecLocal and br._opsecLocal[tok] }, push)
            menu.editboxText = ""
            if menu.active and menu.display then menu.display() end
            return
        end
    end
    -- U-D1: dice-layer toggle typed straight into the chat box ("dnd off" / "dnd on")
    do
        local low = string.lower(text)
        if low == "dnd off" or low == "/dnd off" or low == "dnd on" or low == "/dnd on" then
            local br = rawget(_G, "AI_Influence")
            local on = (string.sub(low, -3) == " on")
            if br then br.DND_ENABLED = on end
            if AddUITriggeredEvent then pcall(function() AddUITriggeredEvent("ai_influence", "toggles_persist", { dnd = on and 1 or 0 }) end) end
            menu.history = menu.history or {}
            table.insert(menu.history, { role = "assistant", text = "[Dice checks " .. (on and "ENABLED" or "DISABLED") .. ".]", err = true })
            menu.editboxText = ""
            if menu.active and menu.display then menu.display() end
            return
        end
    end
    -- Ken 2026-11-05: the performance readout ships OFF; a developer turns it on here (not listed in any help): "/perf on",
    -- "/perf off", "/perf" for its state (aic_perf.lua A.PerfSet). Session only - nothing is saved.
    do
        local low = string.lower(text)
        if low == "/perf" or low == "/perf on" or low == "/perf off" then
            local br = rawget(_G, "AI_Influence")
            local msg = "[The AiLive performance readout is not loaded.]"
            if br and br.PerfSet then msg = br.PerfSet((low == "/perf on" and true) or ((low == "/perf off") and false) or nil) end
            menu.history = menu.history or {}
            table.insert(menu.history, { role = "assistant", text = msg, err = true })
            menu.editboxText = ""
            if menu.active and menu.display then menu.display() end
            return
        end
        -- GEMINI AGENT-WAYS #59 PERF-4/PERF-5: /perf bisect [on|off|status|all|counts|<group> on|off] dev switch (preserves /perf line above)
        if low == "/perf bisect" or low:sub(1, 13) == "/perf bisect " then
            local br = rawget(_G, "AI_Influence")
            local msg = "[The AiLive performance readout is not loaded.]"
            if br and br.PerfBisectCmd then msg = br.PerfBisectCmd(low) elseif br and br.PerfBisect then msg = br.PerfBisect((low == "/perf bisect on" and true) or ((low == "/perf bisect off") and false) or nil) end
            menu.history = menu.history or {}
            table.insert(menu.history, { role = "assistant", text = msg, err = true })
            menu.editboxText = ""
            if menu.active and menu.display then menu.display() end
            return
        end
        -- SPEC-DEVTOOLS-1 (#172, Ken 2026-11-29): "/dev ..." - the development-only spawn toolkit (aic_dev.lua, never in a release).
        -- Without that file (every player build) the line falls through to the "typed in the wrong place" notice below.
        if low == "/dev" or low:sub(1, 5) == "/dev " then
            local br = rawget(_G, "AI_Influence")
            if br and br.DevCommand then
                menu.history = menu.history or {}
                table.insert(menu.history, { role = "assistant", text = br.DevCommand(text), err = true })
                menu.editboxText = ""
                if menu.active and menu.display then menu.display() end
                return
            end
        end
        -- 903 CREW-MOVE slice 1 (Ken 2026-11-27): "/swapcaptains <id> <id>" - two captains exchange ships by shuttle (aic_crewswap.lua)
        if low == "/swapcaptains" or low:sub(1, 14) == "/swapcaptains " then
            local br = rawget(_G, "AI_Influence")
            local msg = (br and br.CrewSwapCommand) and br.CrewSwapCommand(text) or "[The captain exchange is not loaded.]"
            menu.history = menu.history or {}
            table.insert(menu.history, { role = "assistant", text = msg, err = true })
            menu.editboxText = ""
            if menu.active and menu.display then menu.display() end
            return
        end
        -- GEMINI SPEC-SABOTAGE-1 S0 (AGENT-WAYS): "/panels [idcode|status]" and "/hackpanel <type> [idcode]" dev probe (aic_sabotage.lua)
        if low == "/panels" or low:sub(1, 8) == "/panels " or low == "/hackpanel" or low:sub(1, 11) == "/hackpanel " then
            local br = rawget(_G, "AI_Influence")
            local msg = (br and br.SabotageProbeCommand) and br.SabotageProbeCommand(text) or "[The sabotage probe is not loaded.]"
            menu.history = menu.history or {}
            table.insert(menu.history, { role = "assistant", text = msg, err = true })
            menu.editboxText = ""
            if menu.active and menu.display then menu.display() end
            return
        end
    end

    -- CLAUDE (Codex paused) 569 (live 568): "/refreshmd", meant for the game's F11 console, was typed here - the box keeps the
    -- keyboard since 562 - and went to the Admiral as speech; he answered it with a hold order for his ship. Every command this
    -- box knows has run above. A line that still starts with "/" is a command typed in the wrong place: it is sent to nobody.
    if text:sub(1, 1) == "/" then
        local _clean = asciiClean or tostring
        menu.history = menu.history or {}
        table.insert(menu.history, { role = "assistant", err = true,
            text = "[\"" .. _clean(text:sub(1, 40)) .. "\" is not a command here, and it was not sent to anyone. Console commands go in the game's console (F11).]" })
        menu.editboxText = ""
        if menu.keepTyping then menu.keepTyping("send") end
        if menu.active and menu.display then menu.display() end
        return
    end

    -- Confirm gate: if an influence action is pending (held by aic_uix.handleUpdates), a
    -- 'yes'/'confirm' DISPATCHES it and an explicit 'no' declines it.
    -- #457 ANYTHING ELSE IS TALK, NOT A DECLINE. It used to decline: asking "what exactly are you
    -- asking me to pay for?" killed the deal before the answer arrived (in game, 2026-10-22). A
    -- negotiation needs questions. The proposal stays on the table and the line goes to the
    -- correspondent as a normal turn; it still ends when the conversation does.
    local _low0 = string.lower(text)
    local _isNo = (_low0 == "no" or _low0 == "n" or _low0 == "decline" or _low0 == "refuse")
    local _isYes = (_low0 == "yes" or _low0 == "y" or _low0 == "confirm" or _low0 == "do it")
    if menu._pendingAction and not _isYes and not _isNo then
        -- keep it pending; fall through to the chat turn below
    elseif menu._pendingAction then
        local pending = menu._pendingAction
        menu._pendingAction = nil
        menu._payArmed = nil   -- the payment law: an arm never outlives its proposal
        local low = string.lower(text)
        if low == "yes" or low == "y" or low == "confirm" or low == "do it" then
            -- CODEX LOAN-CAP: saved terms/current shared backing; Claude reviews this backend-only hook.
            if pending.control == "loan_pay" and pending.kind == "offer" then
                local ok, sent, why = false, false, nil
                if AI_Influence.LoanConfirm then ok, sent, why = pcall(AI_Influence.LoanConfirm, pending) end
                menu.history = menu.history or {}
                table.insert(menu.history, { role = "user", text = text })
                table.insert(menu.history, { role = "assistant", text = "[" .. tostring((ok and why) or "The lender has not confirmed the transfer.") .. "]" })
                menu.editboxText = ""
                if menu.active and menu.display then menu.display() end
                return
            end -- END CODEX LOAN-CAP
            if pending.control == "aic_stn_act" then -- CODEX S4A: approve only saved terms with a fresh account read.
                local safe, sent, why = false, false, nil
                if AI_Influence.StnApprove then safe, sent, why = pcall(AI_Influence.StnApprove, pending) end
                menu.history = menu.history or {}
                table.insert(menu.history, { role = "user", text = text })
                table.insert(menu.history, { role = "assistant", err = true, text = "[" .. tostring((safe and why) or "The account confirmation could not be sent. Nothing moved.") .. "]" })
                menu.editboxText = ""
                if menu.active and menu.display then menu.display() end
                return
            end
            menu.history = menu.history or {}
            table.insert(menu.history, { role = "user", text = text })
            table.insert(menu.history, { role = "assistant", text = "[Confirmed] Dispatching." })
            menu.editboxText = ""
            if menu.active and menu.display then menu.display() end
            if AddUITriggeredEvent then AddUITriggeredEvent("ai_influence", pending.control or "action", pending) end
            return
        else
            if pending.control == "aic_stn_act" and pending.dc == "aic_stn_decline" and AddUITriggeredEvent then pcall(function() AddUITriggeredEvent("ai_influence", pending.dc, { s = pending.s, n = pending.n }) end) end -- CODEX S4A: exact saved decline identity.
            if pending.insp and AI_Influence.InspectDeclined and AI_Influence.InspectDeclined(pending) then menu.editboxText = ""; if menu.active and menu.display then menu.display() end; return end   -- #896 M5
            menu.history = menu.history or {}
            table.insert(menu.history, { role = "assistant", text = "[Declined the proposal.]" })
            -- #272: a declined transfer clears the uix pending slot as well (stale-slot bug)
            if pending.control == "aic_transfer" then
                local ai1 = rawget(_G, "AI_Influence")
                if ai1 and not (ai1._pendingTransfer and ai1._pendingTransfer.authorized) then ai1._pendingTransfer = nil end -- CODEX FIX10: a different declined offer cannot cancel a signed payment
            end
            -- fall through: send this message as a normal chat turn
        end
    end

    -- #228c (review): ONE turn in flight at a time - a concurrent send races LoadCard/StoreCard
    -- on the same card (last writer wins; an exchange would vanish from NPC memory) and desyncs
    -- the transcript. Refuse quietly until the pending reply lands (failure replies also land).
    do
        local hist = menu.history or {}
        if #hist > 0 and hist[#hist].role == "user" then log("send refused: turn in flight") return end
    end
    log("SEND: " .. text)
    menu.history = menu.history or {}
    -- INTENT-1: an armed attempt button rides THIS line (aic_intent.lua)
    do local _ia = rawget(_G, "AI_Influence"); if _ia and _ia.AttemptStamp then pcall(_ia.AttemptStamp, text) end end
    -- live 340: the last roll belongs to the line it judged - a new line pins it there (aic_chan ChanRows), never under this one
    if type(menu.lastCheck) == "table" and not menu.lastCheck.line then
        for i = #menu.history, 1, -1 do
            local it = menu.history[i]
            if type(it) == "table" and it.role == "user" and not it.err then menu.lastCheck.line = it.text; break end
        end
    end
    table.insert(menu.history, { role = "user", text = text })
    menu.editboxText = ""
    if menu.keepTyping then menu.keepTyping("send") end   -- 562: the new box takes the keyboard, so the next keys are his next line and not the cockpit's
    if menu.active and menu.display then menu.display() end

    local requestId = "chat_" .. tostring(tonumber(C.GetCurrentUTCDataTime()))
    local bridge = rawget(_G, "AI_Influence")
    if not bridge or not bridge.SendToBridge then
        pcall(function() C.AddPlayerLogEntry("news", "AI Error", "Bridge client not loaded in the X4 UI runtime.") end)
        return
    end
    -- P1 serverless lane: the chat turn goes DIRECT to Player2 (card-backed, no bridge). The bridge
    -- lane below is preserved as the fallback while the migration completes.
    if bridge.SendDirectChat then
        -- #347 THE BUG THAT MADE EVERY GROUNDING FIX LOOK BROKEN. The ctx below is REBUILT FIELD BY FIELD,
        -- so a field that is not explicitly named here is SILENTLY DROPPED between MD and the prompt. #299
        -- hit this once and fixed it for a single field (seed) with a comment saying exactly that; nobody
        -- generalised it. Everything bridged since then - cargo, ksecs, mysta, nsta, fleet, avail, mdbuild -
        -- arrived at the conversation-open handler correctly and then died right here. That is why the NPC
        -- promised to sell an empty hold, invented "ARG Prime", denied owning miners, and said its fleet was
        -- empty while commanding six ships: the facts were computed, bridged, parsed - and thrown away one
        -- step before use.
        -- Two independent failures, both fixed by construction:
        --   1. the whitelist dropped unnamed fields  -> START from the whole context, do not enumerate
        --   2. menu.currentContext.full_context was STALE (npc_ship was whitelisted and still missing)
        --      -> prefer the OPEN handler's copy, which sim ctx proves is current on every open
        local fc = menu.currentContext.full_context or {}
        local lc = bridge._lastCtx or {}
        local ctx = {}
        for k, v in pairs(fc) do ctx[k] = v end
        for k, v in pairs(lc) do ctx[k] = v end   -- the open handler's copy is the fresher of the two
        -- 783 RELIEF-3 (review P1 on f05751e4): a loss call opened into this chat binds its rescue offer on the live context
        -- (A.RescueBindCall -> currentContext._rescueOffer). This ctx is rebuilt from full_context/_lastCtx, so the offer was
        -- dropped and a spoken 'yes' sent nothing. Carry it to the turn and take it off the chat: one answer, one use.
        if menu.currentContext._rescueOffer ~= nil then
            ctx._rescueOffer = menu.currentContext._rescueOffer
            menu.currentContext._rescueOffer = nil
        end
        local sentTarget = menu.currentContext.target   -- #228c: a reply belongs to the conversation it was sent in
        -- The explicit entries below are RENAMES (real_facid -> faction_id, npc_seed -> seed, ...), not a
        -- filter. They overlay the copy; they no longer define it.
        for k, v in pairs({
            target = menu.currentContext.target,
            faction = menu.currentContext.faction,
            faction_id = ctx.real_facid,   -- #290 S1: resolved faction id (display name won't match ledger ids)
            shipstate = ctx.shipstate,      -- #299-s2: docked / in transit / flying (grounds the reply)
            seed = ctx.npc_seed,            -- #299: the CARD KEY. ctx is rebuilt field-by-field here, so
                                           -- setting context["seed"] upstream was not enough - without
                                           -- this line ResolveNpcToken falls back to the colliding
                                           -- name|faction|role key and NPCs keep inheriting strangers'
                                           -- memories. Stays a STRING: seeds exceed 2^53.
            skill = ctx.npc_skill,          -- #290 S1: combinedskill = seniority (secondary signal)
            fleetcmd = ctx.fleetcmd,        -- #290: fleet size this NPC commands = PRIMARY command authority
            issub = ctx.issub,              -- #290: 1 if a subordinate in another fleet
            role = ctx.npc_role or ctx.role or "officer",
            standing = ctx.standing,   -- P3-a grounded context from MD
            psector = ctx.psector,
            nearby = ctx.nearby,
            traffic = ctx.traffic,     -- #216 live sector ship-traffic count
            npc_owned = ctx.npc_owned, -- #217 owned-captain flag (gates conversational orders)
            npc_ship = ctx.npc_ship,   -- #217 ship name for the order acknowledgement
            pmoney = ctx.pmoney,       -- U-D2: REAL wallet (credits) -> Credit Leverage
            pfleet = ctx.pfleet,      -- U-D2: player fight ships in this sector -> Resolve
        }) do ctx[k] = v end
        -- 783 RELIEF-3 (review P1 on 0aa2a4a2): everything above is taken NOW, when the line is sent - the context, whom it is for
        -- (sentTarget) and any rescue offer bound to this chat. Only the model call below waits for the listener's reading
        -- (INTENT-1), so a chat switched during that wait cannot hand this line to another conversation: a delayed 'yes' had
        -- approved the OTHER call's offer.
        local function _go()   -- INTENT-1: the turn below waits for the listener's reading (sent at the end of this block)
        bridge.SendDirectChat(ctx, text, function(ok, reply, recordOnly)
            -- #228c (review): if the player moved on to another NPC while this was in flight, drop
            -- the UI write - the card write upstream is token-correct and unaffected.
            if tostring(menu.currentContext and menu.currentContext.target) ~= tostring(sentTarget) then
                log("late reply dropped (partner changed since send)")
                return
            end
            menu.history = menu.history or {}
            -- HONEST-POWERS-1 contract (Codex 1dafe198): a factual line that replaced an unsupported promise, when his own
            -- correction failed, is a RECORD, never his words - a third callback argument, or ctx._officeRecord set this turn
            recordOnly = ok and (recordOnly or ctx._officeRecord ~= nil) or nil
            if recordOnly then log("office record shown as a record, not as his words") end
            table.insert(menu.history, { role = "assistant", text = asciiClean(reply), err = ((not ok) or recordOnly) or nil })
            -- #679 asked about doctrine: the RECORD under his words (the model can say anything; the card cannot)
            local _A = rawget(_G, "AI_Influence")
            if _A and _A.RumourChanFlush then pcall(_A.RumourChanFlush, menu) end   -- W1 (live 327): a story order's record, under his words
            if ok and deedClaimRecord then pcall(deedClaimRecord, menu, reply) end   -- batch 422 (live 420): a charge, arrest or court claimed with nothing behind it
            if ok and rankClaimRecord then pcall(rankClaimRecord, menu, reply) end   -- batch 432 (live 431): a title against the Corps record
            if ok and placeClaimRecord then pcall(placeClaimRecord, menu, reply) end   -- batch 567 (live 563-566): his own ship placed against the engine
            if ok and _A and _A.DocAsked and _A.DocAsked(text) and _A.DocRecordNotes then
                local _her = tostring((menu.currentContext and menu.currentContext.npc_female) or "") == "1"   -- #759 her pronoun
                local _notes = _A.DocRecordNotes((_A._docs and _A._docs.player) or {}, _A._lastCard, _her and "Her" or "His")
                for _, n in ipairs(_notes) do table.insert(menu.history, { role = "assistant", err = true, text = asciiClean(n) }) end
                log("DOCTRINE record shown beside the answer: " .. table.concat(_notes, " "):sub(1, 240))
            end
            if menu.active and menu.keepTyping then menu.keepTyping("reply") end   -- 562: keep the box, and the words typed while he waited
            if menu.active and menu.display then menu.display() end
            -- #456 the reply must reach whichever surface is open. After a hand-off the plate is
            -- inactive and only the 1c channel is on screen; it used to wait for some other redraw.
            local cm = rawget(_G, "AIC_Comm_Menu")
            if cm and cm.active and cm.refresh then cm._wantFocus = true; cm.refresh() end
            log(ok and ("direct chat reply len=" .. tostring(#tostring(reply))) or ("direct chat FAILED: " .. tostring(reply)))
        end)
        end   -- _go: the turn, sent once the listener has read the line (INTENT-1)
        -- INTENT-1 Stage C: the listener reads what the line attempts before the reply (aic_intent.lua); at once when it is off
        local _rc = {}
        for k, v in pairs(menu.currentContext.full_context or {}) do _rc[k] = v end
        for k, v in pairs(bridge._lastCtx or {}) do _rc[k] = v end
        _rc.target, _rc.role = menu.currentContext.target, _rc.npc_role or _rc.role
        if bridge.IntentReadThen then bridge.IntentReadThen(_rc, text, menu.history, _go) else _go() end
        return
    end
    bridge.SendToBridge({
        request_id = requestId,
        faction_id = menu.currentContext.faction or "argon",
        npc_name = menu.currentContext.target,   -- the NPC's real personal name (e.g. "Selaia Erris")
        save_id = menu.currentContext.save_id,
        source = "pop-up",
        trigger_type = "player_chat",
        user_text = text,
        player_name = playerName(),
        prompt_vars = menu.currentContext.full_context or {},
    }, function(success, _, err)
        if success then log("bridge accepted " .. requestId)
        else pcall(function() C.AddPlayerLogEntry("news", "AI Error", "Failed to transmit: " .. tostring(err)) end) end
    end)
end

-- #230b: vanilla helper routes ESC/hide to menu.onCloseElement - we never defined it (nil-call
-- error in helper.xpl onHide). Standard behavior: close the overlay (closeMenu is guarded-safe).
menu.updateInterval = 0.1

function menu.onUpdate()
    menu._rebuilding, menu._justFilled = nil, nil   -- never outlive a tick (a display() that returned early, a click's input frame)
    local aiR = rawget(_G, "AI_Influence")
    if aiR and aiR._awaitOutc and aiR.ReceiptTick then pcall(aiR.ReceiptTick) end   -- #641 the held reply's safety net
    -- A card mutation landed while the panel was up (WithCard is async). Repaint once so the
    -- rail shows what the correspondent now actually remembers.
    if menu._cardDirty and menu.active then
        menu._cardDirty = nil
        menu.display()
    end
    -- UI-15 "Suggested lines" FILL THE BOX: the clicked line is drawn in the box, then the box is focused once its widget
    -- exists (vanilla menu_map.lua ActivateEditBox; aic_comm.lua does the same) - Enter or SEND sends it
    if menu._wantFocus and menu.active and menu._editbox and menu._editbox.id then
        menu._wantFocus = nil
        local act = rawget(_G, "ActivateEditBox")
        if act then pcall(act, menu._editbox.id) end
        log("END-PROBE box focused by the menu")   -- 894 END-PROBE: pairs with 'box deactivated' and 'END pressed'
    end
    if menu._fillLine and menu.active then
        menu.editboxText, menu._fillActive, menu._fillLine = menu._fillLine, true, nil
        if menu.editboxText ~= "" then menu._typedKeep = menu.editboxText end
        menu._wantFocus = true
        log("suggested line put in the box: " .. tostring(menu.editboxText):sub(1, 60))
        menu.display()
        if menu._sendFill then   -- #71 SENDS AT ONCE: as if SEND were pressed on the filled order
            menu._sendFill = nil
            log("written order sent at once (SETTINGS Operation order SEND)")
            menu.typing = false
            menu.onTyped(menu.editboxText)
        end
    end
    if menu.liftDue((GetCurRealTime and GetCurRealTime()) or 0) then   -- #110 the lift, once
        menu._liftAt = nil
        log("#110 lift: the channel drawn again above the conversation menu")
        menu.display()
    end
    -- the payment law: an arm that lapsed (10 s) is cleared and the buttons redrawn - "Press again to pay" never outlives it
    if menu._payArmed and not menu.payArmed(menu._pendingAction) then
        menu._payArmed = nil
        log("PAYMENT arm lapsed - the next press names the sum again")
        if menu.active and menu.display then menu.display() end
        local cmL = rawget(_G, "AIC_Comm_Menu")
        if cmL and cmL.active and cmL.refresh then cmL.refresh() end
    end
    if menu._toggleHud then
        menu._toggleHud = nil
        local hs = rawget(_G, "AIC_Hud_Strip")
        if hs and hs.toggle then pcall(hs.toggle) end
    end
    -- UI-20 slice 3 DOSSIER > NEGOTIATE: the representative that board hailed has answered - straight to the table, by this
    -- window's own NEGOTIATE path below. The mark lapses after a minute (out of range nobody answered).
    local nh = aiR and aiR._negOnHail
    if nh and menu.active then
        local ctx = menu.currentContext or {}
        local fac = tostring(ctx.real_facid or ctx.faction_id or "")
        if ((GetCurRealTime and GetCurRealTime()) or 0) - (tonumber(nh.at) or 0) > 60 then
            aiR._negOnHail = nil
        elseif fac ~= "" and fac == nh.fac then
            aiR._negOnHail = nil
            menu._openNeg = true
            log("NEGOTIATE from DOSSIER: " .. fac .. "'s representative answered - opening the table")
        end
    end
    -- STORY-1 S4 YOUR MOVE: the representative a storyline lever hailed has answered - the request waits in the box (a suggested
    -- line's own path above); sending it is the player's press. The mark lapses after a minute.
    local lh = aiR and aiR._lineOnHail
    if lh and menu.active then
        local ctx = menu.currentContext or {}
        local fac = tostring(ctx.real_facid or ctx.faction_id or "")
        if ((GetCurRealTime and GetCurRealTime()) or 0) - (tonumber(lh.at) or 0) > 60 then
            aiR._lineOnHail = nil
        elseif fac ~= "" and fac == lh.fac then
            aiR._lineOnHail = nil
            menu._fillLine = tostring(lh.line or "")
            log("YOUR MOVE: " .. fac .. "'s representative answered - the request waits in the box")
        end
    end
    if (menu._openHub or menu._openComm or menu._openNeg or menu._openSheet) and AI_Influence.InspectOwnsReply and AI_Influence.InspectOwnsReply(menu.currentContext) then   -- #896 M6 (the officer's chat only)
        menu._openHub, menu._openComm, menu._openNeg, menu._openSheet = nil, nil, nil, nil
        menu.history = menu.history or {}
        table.insert(menu.history, { role = "assistant", err = true, text = "[Not now - the officer is waiting on you.]" })
        if menu.active and menu.display then menu.display() end
    end
    if menu._openHub then
        local want = menu._openHub
        menu._openHub = nil
        local hb = rawget(_G, "AIC_Hub_Menu")
        menu._handoff = true   -- see menu.onCloseElement: a hand-off is not the end of the conversation
        if hb and hb.open then pcall(hb.open, want, true) end   -- #687c a hand-off: the conversation (and its portrait) stays
    end
    -- TERMS PROMOTE THEMSELVES TO THE EXPANDED VIEW. Ken, 2026-08-10: with a transfer on the
    -- table the compact plate is the wrong surface - the block grows past the wheel and it sits
    -- over the F11 chat window. A negotiation is exactly what the full screen is for, so the
    -- moment a proposal ARRIVES (nil -> set, once, not every frame) the channel opens out.
    if menu._pendingAction and not menu._promotedFor and not menu._pendingAction.insp then   -- #896 M3 a stop's ruling stays in the conversation menu
        menu._promotedFor = tostring(menu._pendingAction.tx or menu._pendingAction.control or "1")
        menu._openComm = true
    elseif not menu._pendingAction then
        menu._promotedFor = nil
    end

    -- EXPAND -> design 1c, the full-screen comm channel. Same deferral as the hub: both menus
    -- live on layer 4, so opening one from inside an onClick lets this menu's own re-render
    -- paint straight over it.
    if menu._openComm then
        menu._openComm = nil
        local cm = rawget(_G, "AIC_Comm_Menu")
        menu._handoff = true
        if cm and cm.open then pcall(cm.open) end
    end
    -- CLAUDE SPEC-PRIVATE-1 (#274): PRIVATE -> its own screen; the same deferral and hand-off as EXPAND
    if menu._openPrivate then
        menu._openPrivate = nil
        menu._handoff = true
        local okP, did = pcall(AIC_Private_Menu.openFor, menu.currentContext)
        if not (okP and did) then menu._handoff = nil end
    end
    -- #652 NEGOTIATE -> the table, with the person you are speaking to (their seed: the marks land on THEIR card)
    if menu._openNeg then
        menu._openNeg = nil
        local ctx = menu.currentContext or {}
        local fac = tostring(ctx.real_facid or ctx.faction_id or "")
        if fac ~= "" and fac ~= "player" and rawget(_G, "AIC_NegOpen") then
            menu._handoff = true
            pcall(AIC_NegOpen, fac, tostring(ctx.target or ""), tostring(ctx.npc_seed or ctx.seed or ""), ctx)   -- F1 his post: does he sign?
        end
    end
    -- REVIEW -> design 1e, the agreement sheet. Same deferral, same reason.
    if menu._openSheet then
        menu._openSheet = nil
        local sm = rawget(_G, "AIC_Sheet_Menu")
        menu._handoff = true
        if sm and sm.open then pcall(sm.open) end
    end
end

-- #451 A HAND-OFF IS NOT THE END OF THE CONVERSATION. Opening the 1c channel, the hub or the 1e sheet
-- on our layer makes the engine close this plate through onCloseElement, which ran closeMenu, which
-- raises conv_end. Proven in game 2026-10-22: every 1c open was followed ~50 ms later by "AIC CONV
-- END requested" - the native conversation was cancelled and cleanup() wiped the dice line and odds
-- the 1c LAST CHECK reads. It was latent until #447 gave cancel_conversation a valid actor; before
-- that the engine rejected the cancel at load and nothing happened. So: when WE asked for the other
-- screen, close the plate quietly and keep the conversation-scoped state.
-- RU: Back/Escape ends the WHOLE conversation with the NPC (the player's rule: Back cancels the dialogue
-- and closes the chat). closeMenuAndReturn only stepped the conversation one action back - the wheel came
-- back under a half-closed chat and everything after that misbehaved. So: ask MD to cancel the native
-- conversation, close this menu in the engine with NO return and NO auto menu, and let the close pass the
-- fresh-chat guard in the AIChat.close handler (it spares a chat opened less than 3 s ago).
function AI_Influence.EndConversationFromBack(m)
    AI_Influence._ruForceClose = true
    local ev = rawget(_G, "AddUITriggeredEvent")
    if ev then pcall(ev, "ai_influence", "conv_end", {}) end
    local H = rawget(_G, "Helper")
    -- RU: hand CancelConversation to the engine as the DEFERRED result of closeMenu (the same thing
    -- vanilla closeMenuAndCancel does, but with allowAutoMenu = false so the action wheel does not come
    -- back under the closed chat). The old immediate CancelConversation() ran before the menu was gone
    -- and the standard action menu stayed open after Back.
    local cm = rawget(_G, "closeMenu")
    local cc = rawget(_G, "CancelConversation")
    if cm and cc then
        pcall(cm, m, cc, false)
    elseif H and H.closeMenu then
        pcall(H.closeMenu, m, nil, false, false)
    end
    if not (cm and cc) then
        local uc = rawget(_G, "UnsuspendConversation")
        if uc then pcall(uc) end
        if cc then pcall(cc) end
    end
    if AI_Influence.RuDiag then pcall(AI_Influence.RuDiag, "back: conversation ended (menu=" .. tostring(m and m.name) .. ")") end
end

function menu.onCloseElement(dueToClose)
    local p2 = rawget(_G, "AI_Influence")
    if p2 and p2.P2SttCancel then pcall(p2.P2SttCancel) end
    if menu._handoff then
        menu._handoff = nil
        log("onCloseElement: hand-off to another surface - conversation kept")
        -- #508f the engine asked us to close and we never did, so it kept this menu "open": the next "Speak
        -- to AI" logged "OpenMenu returned OK" and drew nothing (found in game after chat -> FLEET -> CLOSE).
        -- Close it in the ENGINE with no close reason: per vanilla helper.lua that runs no CancelConversation
        -- and no sound, so the conversation underneath is kept, which is what a hand-off means.
        refreshHelper()
        if Helper and Helper.closeMenu then pcall(Helper.closeMenu, menu, nil, false, false) end
        menu.frame = nil
        menu.active = false
        menu.typing = false
        return
    end
    -- RU: Back/Escape in the compact chat ends the whole conversation with the NPC (like END).
    if dueToClose == "back" or dueToClose == "close" or dueToClose == nil then
        if AI_Influence.EndConversationFromBack then AI_Influence.EndConversationFromBack(menu) end
        menu.cleanup()
        return
    end
    menu.closeMenu()
end

function menu.cleanup()
    menu._amountMode = nil
    menu._liftAt = nil   -- #110 a closed channel is never lifted
    menu.lastOdds = nil
    menu.lastCheck = nil
    menu.frame = nil
    menu.active = false
    menu.typing = false      -- lifecycle nesting (Ken): input NEVER outlives the window
    menu.editboxText = ""
    menu._fillActive = nil
    menu._typedKeep = nil
    menu._liveText = nil
    menu._wantFocus = nil
    menu._justFilled = nil
end

-- #406 ONE PRESS CLOSES BOTH HALVES. The overlay floats on the game's own conversation wheel, which
-- MD keeps open across turns - so closing only our frame left the wheel underneath and the player had
-- to keep pressing. Ask MD to cancel the native conversation FIRST; it fires
-- event_conversation_finished, which raises AIChat.close, which closes this overlay through the path
-- that already existed. We still close locally afterwards so a stale MD (no /refreshmd) leaves the
-- button no worse than before rather than dead.
local function requestConversationEnd()
    local ev = rawget(_G, "AddUITriggeredEvent")
    if ev then pcall(ev, "ai_influence", "conv_end", {}) end
end

-- #853c HOW THE CHAT LETS GO OF THE CONVERSATION. Opened from the "Speak to AI" choice, the chat sits one section below the
-- top: returning from the menu lands the conversation back on its first section and the cancel MD sends then ends it
-- cleanly (log: returned_to_section default, then g_cancel). Opened at a conversation's TOP level - "Talk to <name>"
-- (aic_speak) or an answered officer call - there is nothing to return to: the engine goes to g_finish, the cancel lands
-- mid-finish, and the "Speak to AI" wheel stayed on screen for good (seen in game 2026-10-26, over the map, hub and
-- cockpit). There, ending the chat cancels the conversation the vanilla way (helper.lua closeMenuAndCancel -> g_cancel).
-- MD marks the top-level case with AIChat.conv_top; every chat open clears the mark first.
function AI_Influence.CloseConvMenu(m)
    if not (Helper and m) then return end
    if AI_Influence._convTop and Helper.closeMenuAndCancel then
        AI_Influence._convTop = nil
        log("closing a chat opened at the conversation's top level - cancelling the conversation")
        pcall(Helper.closeMenuAndCancel, m)
    elseif Helper.closeMenuAndReturn then
        pcall(Helper.closeMenuAndReturn, m)
    end
end

-- #853d LEAVING A SURFACE HANDED OFF FROM A TOP-LEVEL CHAT. The hub, the 1e sheet and the 1c's own hand-offs used
-- closeMenuAndReturn too, and at a conversation's top level that finishes the conversation (g_finish) - the one the
-- hand-off was meant to keep (review of #853c). There, close quietly (no result: the conversation is kept, #508f) and
-- ask MD to reopen the chat over the live conversation (Reopen_chat refuses once it has ended). Everything else returns
-- as before, which lands a Speak-to-AI chat back on its section.
function AI_Influence.LeaveConvSurface(m)
    if not (Helper and m) then return end
    if AI_Influence.InspectOwnsSurface and AI_Influence.InspectOwnsSurface(m) then   -- #896 M2 a surface left over the officer's chat: the stop decides, and the surface closes
        AI_Influence.InspectClose(m, "esc")
        if m.active and Helper.closeMenu then pcall(Helper.closeMenu, m, nil, false, false) end
        return
    end
    if AI_Influence._convTop and Helper.closeMenu then
        log("leaving " .. tostring(m.name) .. " over a top-level chat - back to the chat")
        pcall(Helper.closeMenu, m, nil, false, false)
        local ev = rawget(_G, "AddUITriggeredEvent")
        if ev then pcall(ev, "ai_influence", "reopen_chat", {}) end
    elseif Helper.closeMenuAndReturn then
        pcall(Helper.closeMenuAndReturn, m)
    end
end

function menu.closeMenu()
    refreshHelper()
    if AI_Influence and AI_Influence.P2SttCancel then pcall(AI_Influence.P2SttCancel) end
    if AI_Influence.InspectClose and AI_Influence.InspectClose(menu, "esc") then return end   -- #896 M1 never conv_end mid-inspection (InspectClose closes once, guards re-entry)
    requestConversationEnd()
    -- #228d (Ken's stuck wheel): closeMenuAndReturn on a menu that is NOT open pops whatever menu
    -- IS open - during a conversation start that ate the NATIVE conversation menu and stranded a
    -- choice-less wheel hub. Close the engine menu only when the overlay is actually open.
    if menu.active and menu.frame and Helper then
        AI_Influence.CloseConvMenu(menu)   -- #853c return, or cancel when the chat opened at the conversation's top level
    end
    menu.cleanup()
end

-- #886/#887 S1a SPIKE: MD Justice_ship / Justice_ship_watch answer on AIChat.justice_ship ('ok=0|c=|id=|why=|text=' or
-- 'ok=1|c=|id=|seed=|nseed=|new=|old=|role=|mand=|mandby=|subs='). The commander's comm is MD's own (Comms_write); this logs the
-- answer and echoes it into an open chat. (A Lua event listener, not the menu registration the note below is about.)
if RegisterEvent then
    RegisterEvent("AIChat.justice_ship", function(_, p)
        local s = tostring(p or "")
        local f = {}
        for k, v in s:gmatch("([%w_]+)=([^|]*)") do f[k] = v end
        log("JUSTICE SHIP " .. s)
        local line
        if f.ok == "1" then
            line = "[justice ship " .. tostring(f.id) .. ": " .. tostring(f.old) .. " -> " .. tostring(f.new) .. "; the old captain is now "
                .. tostring(f.role) .. "; standing orders revoked " .. tostring(f.mand) .. "+" .. tostring(f.mandby) .. "]"
        else
            line = "[justice ship " .. tostring(f.id) .. ": not done (" .. tostring(f.why) .. ") - " .. tostring(f.text or "") .. "]"
        end
        if menu.active then
            menu.history = menu.history or {}
            table.insert(menu.history, { role = "assistant", text = line, err = true })
            if menu.display then pcall(menu.display) end
        end
    end)
end

-- CLAUDE 771 PLAYBOOK-1: md/aic_playbook.xml reports every withdrawal step on AIChat.playbook_step ('nonce=|step=|state=|reason=');
-- running / withdrawing / safe / refused / failed / cancelled are told apart - logged, and echoed into an open chat
if RegisterEvent then
    RegisterEvent("AIChat.playbook_step", function(_, p)
        local s = tostring(p or "")
        local f = {}
        for k, v in s:gmatch("([%w_]+)=([^|]*)") do f[k] = v end
        log("PLAYBOOK STEP " .. s)
        local line = "[playbook " .. tostring(f.nonce) .. " step " .. tostring(f.step) .. ": " .. tostring(f.state)
            .. ((f.reason and f.reason ~= "") and (" - " .. f.reason) or "") .. "]"
        if menu.active then
            menu.history = menu.history or {}
            table.insert(menu.history, { role = "assistant", text = line, err = true })
            if menu.display then pcall(menu.display) end
        end
    end)
end

-- NOTE: registration is DEFERRED (Helper is nil at file load). The companion poll tick + open path
-- call menu.ensureRegistered(). No file-scope registration.
log("aic_menu.lua loaded")   -- #876 the health check counts this file as started
return menu
