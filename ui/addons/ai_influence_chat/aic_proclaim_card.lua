-- aic_proclaim_card.lua - NEWSPOP S2 (Ken 2026-11-08; ledger UI-CANVAS-NEWSPOP; canvas HUD > WORLD NEWS, 'the proclamation'): the
-- full proclamation card. Its title, the ruler and realm, the words, the story so far, and HAIL THEIR ENVOY / OPEN IN NEWS / CLOSE -
-- title and content only (Ken: show, don't tell). It opens by itself only when it is safe - docked, no other screen up - and only
-- the newest proclamation not yet shown, so a backlog never floods the player; the key 'Read the latest proclamation' opens it at
-- any time. SETTINGS > SOCIAL > THE PRESS 'The full card opens' WHEN IT IS SAFE* / ONLY WHEN YOU ASK; 'World news pops up' decides
-- which proclamations may open it. Its own file (aic_uix is past the editor limit). Render rules as aic_sheet.lua. ASCII only.

local Helper = rawget(_G, "Helper")
local function refreshHelper() if not Helper then Helper = rawget(_G, "Helper") end return Helper end
local A = rawget(_G, "AI_Influence") or {}
AI_Influence = A

AIC_ProclaimCard_Menu = { name = "AIC_ProclaimCard", layer = 4, active = false }
local card = AIC_ProclaimCard_Menu
local function log(m) if DebugError then DebugError("[AICHAT][PCARD] " .. tostring(m)) end end
local function s(x) return tostring(x == nil and "" or x) end

local okffi, ffi = pcall(require, "ffi")
local C = okffi and ffi.C or nil
if okffi then pcall(ffi.cdef, "bool IsPlayerOccupiedShipDocked(void);") end

local TOK = {
    panel   = { r =   3, g =  10, b =  18, a = 92 },
    head    = { r =  13, g =  63, b = 104, a = 92 },
    btn     = { r =  15, g =  82, b = 136, a = 100 },
    label   = { r = 143, g = 182, b = 216, a = 100 },
    value   = { r = 226, g = 240, b = 253, a = 100 },
    white   = { r = 255, g = 255, b = 255, a = 100 },
    dim     = { r = 120, g = 140, b = 160, a = 100 },
    war     = { r = 255, g = 142, b = 120, a = 100 },
    peace   = { r = 111, g = 208, b = 255, a = 100 },
    trade   = { r = 242, g = 194, b =  90, a = 100 },
}
local CHIP = { WAR = TOK.war, PEACE = TOK.peace, POLITICAL = TOK.peace, TRADE = TOK.trade }

local function ascii(t)
    t = s(t)
    local out = {}
    local A = rawget(_G, "AI_Influence")   -- 739 (GitHub #139): a Cyrillic letter stays; any other byte outside ASCII is a space
    if A and A.PlainText then t = A.PlainText(t) or t end
    for ch in t:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        local b = ch:byte(1)
        out[#out + 1] = (#ch == 1 and b >= 32 and b <= 126) and ch or ((A and A.KeepGlyph and A.KeepGlyph(ch)) and ch) or " "
    end
    return (table.concat(out):gsub("%s+$", ""))
end
local function font(size)
    local ok, v = pcall(function() return Helper.scaleFont("Zekton", size) end)
    if ok and type(v) == "number" and v > 0 then return v end
    return size
end
local function SY(v) local ok, r = pcall(function() return Helper.scaleY(v) end); return (ok and tonumber(r)) or v end
-- a table's drawn height (the widget's own measure when it has one; else rows x a line)
local function fullH(t, rows)
    if t.getFullHeight then local ok, h = pcall(t.getFullHeight, t); if ok and tonumber(h) then return tonumber(h) end end
    return rows * SY(22)
end
local function gameNow() local ok, t = pcall(function() return GetCurTime and GetCurTime() end); return (ok and tonumber(t)) or 0 end

-- ---------------------------------------------------------------- pure (proclaimgate)
-- the proclamation the card shows: the one asked for, else the newest
function A.ProclaimCardPick(list, id)
    list = type(list) == "table" and list or {}
    if s(id) ~= "" then for i = #list, 1, -1 do if type(list[i]) == "table" and s(list[i].id) == s(id) then return list[i] end end end
    return list[#list]
end
-- safe to open by itself: docked, and no other screen up
function A.ProclaimCardSafe(docked, othersUp) return docked == true and not othersUp end
-- the proclamation due to open by itself: the newest, not shown yet, the setting on, 'World news pops up' letting it pop, fresh
-- (maxAge game seconds) - never an old one dug out of the backlog
function A.ProclaimCardDue(list, shownId, opens, pops, tn, maxAge)
    if tonumber(opens) ~= 1 then return nil end
    list = type(list) == "table" and list or {}
    local p = list[#list]
    if type(p) ~= "table" or s(p.id) == "" or s(p.id) == s(shownId) or p.pending then return nil end   -- 480: opens once, with its words
    if A.ProclaimHeard and not A.ProclaimHeard(p) then return nil end   -- S3: not before its word reaches you
    if A.ProclaimPops and not A.ProclaimPops(p.kind, pops, p.touches) then return nil end
    local heardAt = tonumber(p.ht) or tonumber(p.t)   -- S3: fresh from when it reached you
    if tonumber(tn) and heardAt and (tonumber(tn) - heardAt) > (tonumber(maxAge) or 21600) then return nil end
    return p
end

-- ---------------------------------------------------------------- the card
local function repFor(fac)
    local ok, facs = pcall(function() return A.HubFactions and A.HubFactions() or {} end)
    for _, f in ipairs((ok and type(facs) == "table") and facs or {}) do
        if type(f) == "table" and s(f.id) == s(fac) and s(f.rep) ~= "" then return f end
    end
    return nil
end
function card.display()
    refreshHelper()
    if not Helper then log("display ABORT: Helper nil"); return end
    if card.frame then Helper.clearDataForRefresh(card, card.layer) end
    local p = A.ProclaimCardPick((A.ProclaimHeardList and A.ProclaimHeardList()) or (A._proc and A._proc.list), card._id)
    local vw, vh = Helper.viewWidth or 1920, Helper.viewHeight or 1080
    card.frame = Helper.createFrameHandle(card, { x = 0, y = 0, width = vw, height = vh, layer = card.layer, standardButtons = {},
                                                  blurBackground = true })
    local frame = card.frame
    local w = math.floor(vw * 0.46)
    local x = math.floor((vw - w) / 2)
    local y = math.floor(vh * 0.12)
    local tab = 0
    local function tbl(cols)
        tab = tab + 1
        return frame:addTable(cols, { tabOrder = tab, x = x, y = y, width = w, backgroundID = "solid", backgroundColor = TOK.panel,
                                      highlightMode = "off" })
    end
    if not p then
        local t = tbl(1)
        t:addRow(false, {})[1]:createText("No realm has proclaimed anything yet.", { color = TOK.label, fontsize = font(10) })
        local bt = tbl(1)
        local br = bt:addRow(true, {})
        br[1]:createButton({ active = true, bgColor = TOK.btn }):setText("CLOSE", { halign = "center" })
        br[1].handlers.onClick = function() card.close() end
        frame:display()
        return
    end
    local ink = CHIP[s(p.chip)] or TOK.peace
    local ht = tbl(2)
    ht:setColWidthPercent(1, 74)
    local h1 = ht:addRow(false, { bgColor = TOK.head })
    h1[1]:createText(ascii("PROCLAMATION OF " .. ((s(p.leader) ~= "") and s(p.leader):upper() or ("THE COUNCIL OF " .. s(p.realm):upper()))),
        { color = ink, fontsize = font(13), wordwrap = true })
    local ago = (A.PressAgo and A.PressAgo((gameNow() - (tonumber(p.t) or gameNow())) / 3600)) or ""
    h1[2]:createText(ascii(s(p.chip) .. "   " .. ago), { color = ink, fontsize = font(9), halign = "right" })
    local h2 = ht:addRow(false, {})
    local post = (s(p.post):gsub("[%.%s]+$", ""))   -- 486 live: a post written as a sentence ended 'arbiter. - Holy Order'
    h2[1]:setColSpan(2):createText(ascii(A.ProclaimPostLine and A.ProclaimPostLine(post, p.realm) or (((post ~= "") and (post .. " - ") or "") .. s(p.realm))),   -- 499
        { color = TOK.label, fontsize = font(9), wordwrap = true })
    y = y + fullH(ht, 2) + SY(6)
    local bt = tbl(1)
    bt:addRow(false, {})[1]:createText(ascii(s(p.subject):upper()), { color = TOK.white, fontsize = font(12), wordwrap = true })
    bt:addRow(false, {})[1]:createText(ascii(s(p.realm) .. " - " .. s(p.out)), { color = TOK.dim, fontsize = font(8), wordwrap = true })
    local heard = A.ProclaimHeardLine and A.ProclaimHeardLine(p) or ""   -- S3
    if heard ~= "" then bt:addRow(false, {})[1]:createText(ascii(heard), { color = TOK.label, fontsize = font(8), wordwrap = true }) end
    bt:addRow(false, {})[1]:createText(ascii(p.words), { color = TOK.value, fontsize = font(10), wordwrap = true })
    if type(p.thread) == "table" and #p.thread > 0 then
        bt:addRow(false, {})[1]:createText("THE STORY SO FAR", { color = TOK.label, fontsize = font(8) })
        local from = math.max(2, #p.thread - 3)   -- the story's own line, then its last beats
        bt:addRow(false, {})[1]:createText(ascii(p.thread[1]), { color = TOK.dim, fontsize = font(8), wordwrap = true })
        for i = from, #p.thread do bt:addRow(false, {})[1]:createText(ascii(p.thread[i]), { color = TOK.dim, fontsize = font(8), wordwrap = true }) end
    end
    y = y + fullH(bt, 3 + ((type(p.thread) == "table" and #p.thread > 0) and 6 or 0)) + SY(6)
    local f = repFor(p.fac)
    local kt = tbl(3)
    local kr = kt:addRow(true, {})
    kr[1]:createButton({ active = f ~= nil and A.DossierHail ~= nil, bgColor = TOK.btn })
        :setText(ascii(f and ("HAIL " .. s(f.rep)) or "HAIL THEIR ENVOY"), { halign = "center", color = f and TOK.value or TOK.dim })
    if f and A.DossierHail then kr[1].handlers.onClick = function() card.close(); A.DossierHail(f.id, f.rep) end end
    kr[2]:createButton({ active = true, bgColor = TOK.btn }):setText("OPEN IN NEWS", { halign = "center" })
    kr[2].handlers.onClick = function()
        card.close()
        A._pressUI = A._pressUI or {}
        A._pressUI.view, A._pressUI.open = "PROC", nil
        local h = rawget(_G, "AIC_Hub_Menu")
        if h and h.open then h.open("NEWS") end
    end
    kr[3]:createButton({ active = true, bgColor = TOK.btn }):setText("CLOSE", { halign = "center" })
    kr[3].handlers.onClick = function() card.close() end
    frame:display()
    log("display " .. s(p.id) .. " " .. s(p.realm) .. ": " .. s(p.subject))
end

card.updateInterval = 0.1
function card.onUpdate() if card._refresh and card.active then card._refresh = nil; card.display() end end
function card.refresh() card._refresh = true end
function card.ensureRegistered()
    refreshHelper()
    _G.Menus = _G.Menus or {}
    local found = false
    for i, mm in ipairs(_G.Menus) do if mm.name == card.name then _G.Menus[i] = card; found = true; break end end
    if not found then table.insert(_G.Menus, card) end
    if Helper and Helper.registerMenu and not card._registered then local ok = pcall(Helper.registerMenu, card); card._registered = ok end
    return card._registered == true
end
-- open the card: a proclamation id, or the newest
function card.open(id)
    card._id = id
    card._openRequested = true
    card.ensureRegistered()
    if OpenMenu then OpenMenu(card.name, nil, nil, true) elseif card.onShowMenu then card.onShowMenu() end
end
function card.onShowMenu()
    refreshHelper()
    if not card._openRequested then
        if Helper and Helper.closeMenuAndReturn then pcall(Helper.closeMenuAndReturn, card) end
        card.cleanup()
        return
    end
    card._openRequested = false
    card.active = true
    card.display()
end
function card.showMenuCallback() card.onShowMenu() end
function card.onCloseElement() card.close() end
function card.cleanup() card.active = false; card.frame = nil end
function card.close()
    card.cleanup()
    if Helper and Helper.closeMenuAndReturn then pcall(Helper.closeMenuAndReturn, card) end
end

-- the newest proclamation opens by itself when it is safe (AiLive's 1 s poll)
function card.tick()
    if card.active or not A.PROC or type(A._proc) ~= "table" then return end
    local p = A.ProclaimCardDue((A.ProclaimHeardList and A.ProclaimHeardList()) or A._proc.list, A._proc.shownId, A.PROC.opens, A.PROC.pops, gameNow(), A.PROC_K and A.PROC_K.cardAge)
    if not p then return end
    local docked = false
    if C then local ok, d = pcall(function() return C.IsPlayerOccupiedShipDocked() end); docked = ok and d == true end
    local others = A.HudStripOthersUp and A.HudStripOthersUp() or false
    if not A.ProclaimCardSafe(docked, others) then return end
    A._proc.shownId = p.id
    if A.ProclaimMarkShown then pcall(A.ProclaimMarkShown, p.id) end
    card.open(p.id)
end
if RegisterEvent then pcall(RegisterEvent, "AIChat.poll", function() pcall(card.tick) end) end

pcall(card.ensureRegistered)
log("aic_proclaim_card.lua loaded")
