-- aic_intel_boardui.lua - UI-21 THE INTEL BOARD, drawn (the approved "AiLive UI - Every Screen" canvas, Intel artboard).
-- A header and three columns in X4's own widgets, the CORPS method (aic_dossier_boardui.lua, aic_influence_boardui.lua):
--   header  agents in place / espionage / your security / how fast what you know fades
--   left    YOUR NETWORK (your agents: realm, post, access, cover, reports)
--   middle  WHAT YOU KNOW (the ledger by kind; an item picked opens below it)
--   right   COUNTER-INTELLIGENCE (open / pursued / caught, the files with PURSUE - aic_ci.lua's own case picker and CiPursue) /
--           SECURITY LOG (the files' own dates)
-- Every fact comes from aic_intel_board.lua (pure, intelboardgate). Six tables: with the hub's two that is eight, under the
-- engine's 21. No button is drawn for what has no backend yet (TASK / RECALL, SELL / SHARE / BRIEF, the canary trap).
-- ASCII only in every literal. SETTINGS > OTHER > INTERFACE "Intel screen": BOARD (this) / CLASSIC (aic_hub.lua tabIntel).

AI_Influence = AI_Influence or {}

local function log(m) if DebugError then DebugError("[AICHAT][INTB] " .. tostring(m)) end end

local ui = AI_Influence._intbUI or { sel = "", filter = "ALL", loadedAt = -1e9 }
AI_Influence._intbUI = ui

local C = {
    cyan = { r = 79, g = 195, b = 255, a = 100 }, amber = { r = 245, g = 165, b = 36, a = 100 }, red = { r = 226, g = 96, b = 76, a = 100 },
    green = { r = 61, g = 220, b = 132, a = 100 }, grey = { r = 143, g = 182, b = 216, a = 100 }, panel = { r = 7, g = 17, b = 29, a = 100 },
    card = { r = 10, g = 26, b = 43, a = 100 }, head = { r = 13, g = 63, b = 104, a = 100 },
    sel = { r = 26, g = 122, b = 194, a = 100 }, value = { r = 226, g = 240, b = 253, a = 100 },
    label = { r = 143, g = 182, b = 216, a = 100 }, soft = { r = 207, g = 230, b = 251, a = 100 }, clear = { r = 0, g = 0, b = 0, a = 0 },
}
local TONE = { good = C.green, accent = C.cyan, bad = C.red, dim = C.grey, warn = C.amber, label = C.label, value = C.value }

local function realNow() local ok, t = pcall(function() return GetCurRealTime and GetCurRealTime() end); return (ok and tonumber(t)) or 0 end

-- ================================================================ WHAT YOU KNOW, WHO WANTS IT, OFFER IT (canvas IntelKnow)
-- INTEL-WHAT-YOU-SAW (DEC-107); Ken approved the canvas 2026-11-05 (DEC-109) without the money column; DEC-108 (A): a realm gives
-- FAVOUR for intelligence, never credits. Three columns as the canvas: the ledger | the item and who wants it | OFFER IT, THE
-- RISK, ITS SETTING. Not drawn - no backend yet: GIVE IT IN GOOD FAITH, BRIEFINGS ONLY, YOUR OWN FLEET, any price in credits.
-- Four tables of its own: with the header and the hub's two, seven - under the engine's 21.
local WORTHTONE = { HIGH = C.green, SOME = C.cyan, LITTLE = C.grey, NOTHING = C.grey, ["?"] = C.label }

-- whose space a sighting is in: { [sector name] = owner realm id } for the realms on the list, read from the engine as vanilla
-- menu_encyclopedia / menu_diplomacy do (C.GetNumSectorsByOwner / C.GetSectorsByOwner, then the sector's name); kept 5 minutes.
-- nil when the engine cannot answer (the worth rules then fall back to the war alone). A harness sets A.IntelSectorOwners.
local ffi = require("ffi")
local CF = ffi.C
pcall(function() ffi.cdef[[ uint32_t GetNumSectorsByOwner(const char* factionid); ]] end)
pcall(function() ffi.cdef[[ uint32_t GetSectorsByOwner(UniverseID* result, uint32_t resultlen, const char* factionid); ]] end)
pcall(function() ffi.cdef[[ const char* GetComponentName(UniverseID componentid); ]] end)
local secOwners, secOwnersAt = nil, -1e9
local function sectorOwners(realms)
    if AI_Influence.IntelSectorOwners then local ok, m = pcall(AI_Influence.IntelSectorOwners, realms); return ok and m or nil end
    local now = realNow()
    if secOwners and now - secOwnersAt < 300 then return secOwners end
    local map, n = {}, 0
    local ok = pcall(function()
        for _, r in ipairs(realms) do
            local fid = tostring(r.fid)
            local k = tonumber(CF.GetNumSectorsByOwner(fid)) or 0
            if k > 0 then
                local buf = ffi.new("UniverseID[?]", k)
                k = tonumber(CF.GetSectorsByOwner(buf, k, fid)) or 0
                for i = 0, k - 1 do
                    local nm = ffi.string(CF.GetComponentName(buf[i]))
                    if nm ~= "" then map[nm] = fid; n = n + 1 end
                end
            end
        end
    end)
    secOwners, secOwnersAt = (ok and n > 0) and map or nil, now
    log("sector owners read: " .. (ok and (n .. " sectors") or "the engine did not answer"))
    return secOwners
end

-- OFFER IT: the offer line waits for that realm's channel (aic_menu.lua onShowMenu puts it in the box for the player to send),
-- then the representative is hailed exactly as DOSSIER's HAIL does (the hub closes; md Rep_hail checks comms range)
function AI_Influence.IntelOfferGo(sec, target, rep)
    local A = AI_Influence
    if type(sec) ~= "table" or type(target) ~= "table" or not target.can then return false end
    A._intelOfferFill = { fac = tostring(target.fid), line = A.IntelOfferLine(sec, target.realm), at = realNow() }
    log("OFFER " .. tostring(sec.sid) .. " to " .. tostring(target.fid) .. " - the line waits for their channel")
    if A.DossierHail then return A.DossierHail(target.fid, rep) end
    return false
end

local function drawKnow(frame, x, y, w, h, E)
    local A, K, asc, act, tbl, head, line, SY = AI_Influence, E.K, E.asc, E.act, E.tbl, E.head, E.line, E.SY
    local gap = E.gap
    local w1, w3 = math.floor(w * 0.36), math.floor(w * 0.25)
    local w2 = w - w1 - w3 - gap * 2
    local x2, x3 = x + w1 + gap, x + w - w3

    -- LEFT: the ledger, the board's own rows and filters
    local lt = tbl(3, { x = x, y = y, width = w1, maxVisibleHeight = h })
    lt:setColWidthPercent(1, 20); lt:setColWidthPercent(3, 13)
    head(lt, 3, "WHAT YOU KNOW", "newest first")
    -- DEC-118 half 1: the world secrets told to you (aic_world.lua WorldSecretsHeld) count with SECRETS and ALL
    local held = (A.WorldSecretsTrading and A.WorldSecretsTrading() and A.WorldSecretsHeld) and A.WorldSecretsHeld() or {}
    local nh = #held
    local fr
    for i, f in ipairs(A.INTB.FILTERS) do
        local c = ((i - 1) % 3) + 1
        if c == 1 then fr = lt:addRow(true, { bgColor = C.clear }) end
        local on = (ui.filter == f)
        local cnt = (E.counts[f] or 0) + (((f == "ALL" or f == "SECRETS") and nh) or 0)
        fr[c]:createButton({ active = true, bgColor = on and C.sel or C.head, highlightColor = C.sel })
            :setText(asc(f .. "  " .. tostring(cnt)), { halign = "center", color = C.value, fontsize = K.font(7) })
        fr[c].handlers.onClick = act(function() ui.filter = f; ui.sel = ""; ui.to = nil end)
    end
    local showHeld = nh > 0 and (ui.filter == "ALL" or ui.filter == "SECRETS")
    if #E.secs == 0 and not showHeld then line(lt, 3, "  Nothing learned yet.", C.label)
    elseif #E.rows == 0 and not showHeld then line(lt, 3, "  Nothing of this kind.", C.label) end
    if showHeld then
        head(lt, 3, "SECRETS TOLD TO YOU")
        local tn = (function() local ok, t = pcall(function() return GetCurTime and GetCurTime() end); return (ok and tonumber(t)) or 0 end)()
        for i = nh, 1, -1 do
            local hr = held[i]
            local mark = (A.WORLD and A.WORLD.MARKS and A.WORLD.MARKS[tonumber(hr.lvl) or 2]) or "SECRET"
            local realmName = (A.WorldRealmName and A.WorldRealmName(hr.fac)) or tostring(hr.fac)
            local hrs = math.max(0, (tn - (tonumber(hr.t) or tn)) / 3600)
            local ago = (A.TimeAgo and A.TimeAgo(hrs)) or (math.floor(hrs) .. " h ago")
            local how = (A.WORLD and A.WORLD.SECRET_HOW and A.WORLD.SECRET_HOW[tostring(hr.how)]) or "told by"
            line(lt, 3, "  [" .. mark .. "] " .. realmName .. " - " .. tostring(hr.text), C.value, K.font(7))
            line(lt, 3, "      " .. how .. " " .. tostring(hr.from) .. ", " .. ago, C.label, K.font(6))
        end
    end
    for _, r in ipairs(E.rows) do
        local on = (r.sid == ui.sel)
        local a = lt:addRow(true, { bgColor = on and C.card or C.clear })
        a[1]:createText(asc(" " .. tostring(r.ago or "")), { color = TONE[r.col] or C.label, fontsize = K.font(7) })
        a[2]:createButton({ active = true, bgColor = on and C.sel or C.panel, highlightColor = C.head })
            :setText(asc(r.what), { halign = "left", color = (r.eff >= 25) and C.value or C.grey, fontsize = K.font(7) })
        a[2].handlers.onClick = act(function() ui.sel = r.sid; ui.to = nil end)
        a[3]:createText(asc(math.floor(r.eff) .. "%"), { color = TONE[r.col] or C.label, fontsize = K.font(7), halign = "right" })
    end
    if E.hub.keepScroll then E.hub.keepScroll("intb_know|" .. tostring(ui.filter), lt) end

    -- MIDDLE: the item, then who wants it and why
    local sec, det = E.selSec, E.det
    local knownBy = {}
    if sec and A.IntelKnownBy then
        local ok, kb = pcall(A.IntelKnownBy, tostring(sec.skey or sec.sid or ""), A._facLedger or {})
        if ok and type(kb) == "table" then knownBy = kb end
    end
    local hI = math.floor(h * 0.36)
    local it = tbl(2, { x = x2, y = y, width = w2, maxVisibleHeight = hI })
    it:setColWidthPercent(1, 30)
    head(it, 2, "THE ITEM")
    if not det then line(it, 2, "  Pick an item on the left.", C.label)
    else
        line(it, 2, "  " .. det.what, C.value, K.font(9))
        for _, kv in ipairs(det.lines) do
            local r = it:addRow(true, { bgColor = C.clear })
            r[1]:createText(asc("  " .. kv.k), { color = C.label, fontsize = K.font(7) })
            r[2]:createText(asc(kv.v), { color = TONE[kv.col] or C.value, fontsize = K.font(7), wordwrap = true })
        end
        local r = it:addRow(true, { bgColor = C.clear })
        r[1]:createText("  WHO ELSE KNOWS", { color = C.label, fontsize = K.font(7) })
        r[2]:createText(asc(A.IntelWhoElse(knownBy, E.nameOf)), { color = C.value, fontsize = K.font(7), wordwrap = true })
    end
    local eff = 0
    if sec and A.IntelAssess then local ok, _, e = pcall(A.IntelAssess, sec); if ok then eff = tonumber(e) or 0 end end
    local hf = A.HubFactions and A.HubFactions() or nil
    local realms = {}
    for _, f in ipairs(type(hf) == "table" and hf or {}) do if type(f) == "table" then realms[#realms + 1] = { fid = f.id, name = f.name } end end
    local worth = sec and A.IntelWorth(sec, realms, A._strat, knownBy, eff, E.nameOf, sectorOwners(realms)) or {}
    local target
    for _, wr in ipairs(worth) do if wr.fid == ui.to then target = wr end end
    if not target then for _, wr in ipairs(worth) do if wr.can then target = wr; ui.to = wr.fid; break end end end
    local wt = tbl(3, { x = x2, y = y + hI + gap, width = w2, maxVisibleHeight = h - hI - gap })
    wt:setColWidthPercent(1, 30); wt:setColWidthPercent(3, 14)
    head(wt, 3, "WHO WANTS IT, AND WHY")   -- live 272: a right-hand note was cut to "how much it m..."
    if not sec then line(wt, 3, "  Pick an item to see which realms would want it.", C.label)
    elseif hf == nil then line(wt, 3, "  Reading where you stand with the realms - a moment.", C.label)
    elseif #worth == 0 then line(wt, 3, "  No realm you deal with.", C.label) end
    for _, wr in ipairs(worth) do
        local on = target and (wr.fid == target.fid)
        local r = wt:addRow(true, { bgColor = on and C.card or C.clear })
        r[1]:createButton({ active = wr.can, bgColor = on and C.sel or C.panel, highlightColor = C.head })
            :setText(asc(wr.realm), { halign = "left", color = wr.can and C.value or C.grey, fontsize = K.font(7) })
        if wr.can then r[1].handlers.onClick = act(function() ui.to = wr.fid end) end
        r[2]:createText(asc(wr.why), { color = C.soft, fontsize = K.font(7), wordwrap = true })
        r[3]:createText(asc(wr.val), { color = WORTHTONE[wr.val] or C.label, fontsize = K.font(7), halign = "right" })
    end
    if E.hub.keepScroll then E.hub.keepScroll("intb_worth|" .. tostring(ui.sel), wt) end

    -- RIGHT: OFFER IT, THE RISK, ITS SETTING
    local ot = tbl(1, { x = x3, y = y, width = w3, maxVisibleHeight = h })
    head(ot, 1, "OFFER IT TO " .. string.upper(target and target.realm or "a realm"))
    local rep
    if target and A.RealmRepName then local ok, n = pcall(A.RealmRepName, target.fid); rep = ok and n or nil end
    local canGo = (sec ~= nil) and (target ~= nil) and target.can and (rep ~= nil)
    local br = ot:addRow(true, { bgColor = C.clear })
    br[1]:createButton({ active = canGo and true or false, bgColor = canGo and C.sel or C.panel, highlightColor = C.head, height = SY(22) })
        :setText(asc(((not sec) or (not target)) and "PICK AN ITEM AND A REALM" or ((not target.can) and "WORTH NOTHING TO THEM")
            or ((rep == nil) and "THEY HAVE NO REPRESENTATIVE") or ("OFFER IT - HAIL " .. string.upper(rep))), { halign = "center", fontsize = K.font(7) })
    if canGo then br[1].handlers.onClick = act(function() A.IntelOfferGo(sec, target, rep) end) end
    head(ot, 1, "THE RISK")
    line(ot, 1, "  " .. ((sec and A.IntelRisk(sec, target and target.realm, E.nameOf)) or "-"), C.soft, K.font(7))
    head(ot, 1, "ITS SETTING")
    line(ot, 1, "  What you know includes: " .. ((tonumber(A.SEEN and A.SEEN.mode) == 2) and "ONLY WHAT YOU GATHERED" or "EVERYTHING YOU SAW"), C.value, K.font(7))
    line(ot, 1, "  SETTINGS > POLITICAL > ESPIONAGE", C.label, K.font(7))
end

-- ================================================================ WHAT YOU TOLD (SPEC-MIDDLEMAN, Subterfuge proposition 14.5)
-- Your own words about other realms, newest first: to whom, about whom, what you said, and what came of it as far as you can know.
-- Whether their council believed you is not shown - you learn that from what it does (fog of war). One table of its own.
local function drawTold(frame, x, y, w, h, E)
    local A, K, asc, tbl, head, line = AI_Influence, E.K, E.asc, E.tbl, E.head, E.line
    local rows = A.ClaimsToldRows((A._claims and A._claims.list) or {}, (GetCurTime and GetCurTime()) or 0, E.nameOf)
    local t = tbl(4, { x = x, y = y, width = w, maxVisibleHeight = h })
    t:setColWidthPercent(1, 12); t:setColWidthPercent(2, 26); t:setColWidthPercent(4, 20)
    head(t, 4, "WHAT YOU TOLD", "newest first")   -- SHOW-DONT-TELL-1 (508)
    if #rows == 0 then line(t, 4, "  You have told no realm anything about another yet.", C.label) end
    for _, r in ipairs(rows) do
        local a = t:addRow(true, { bgColor = C.card })
        a[1]:createText(asc("  " .. r.ago), { color = C.label, fontsize = K.font(7) })
        a[2]:createText(asc("to " .. r.rep .. ", " .. r.to), { color = C.value, fontsize = K.font(8), wordwrap = true })
        a[3]:createText(asc(r.gist), { color = C.soft, fontsize = K.font(8), wordwrap = true })
        a[4]:createText(asc(r.state), { color = TONE[r.col] or C.label, fontsize = K.font(7), halign = "right" })
        line(t, 4, '      "' .. r.said .. '"', C.label, K.font(7))
    end
    local m = tonumber(A.CLAIMS and A.CLAIMS.mode)
    local hold = tonumber(A.CLAIMS and A.CLAIMS.holdH) or 24
    line(t, 4, "  SETTINGS > POLITICAL > DIPLOMACY - Lies can move councils: " .. ((m == 0) and "OFF" or ((m == 2) and "RUMOUR ONLY" or "CLAIMS"))
        .. "; A story holds for: " .. ((hold <= 12) and "12 H" or ((hold >= 48) and "2 DAYS" or "1 DAY")), C.label, K.font(7))
    -- W1 (Claude, live 329): the stories your officers spread for you - only what you know (no belief, no pressure, no "they heard")
    if A.RumoursSpreadRows then
        local okS, sr = pcall(A.RumoursSpreadRows, (A._rumours and A._rumours.list) or {}, (GetCurTime and GetCurTime()) or 0)
        sr = (okS and type(sr) == "table") and sr or {}
        head(t, 4, "WHAT YOUR OFFICERS SPREAD", "newest first")   -- SHOW-DONT-TELL-1 (508)
        if #sr == 0 then line(t, 4, "  None of your officers is spreading a story for you.", C.label) end
        for _, r in ipairs(sr) do
            local a = t:addRow(true, { bgColor = C.card })
            a[1]:createText(asc("  " .. r.ago), { color = C.label, fontsize = K.font(7) })
            a[2]:createText(asc(r.by .. ", among the " .. r.among), { color = C.value, fontsize = K.font(8), wordwrap = true })
            a[3]:createText(asc("about " .. r.about), { color = C.soft, fontsize = K.font(8), wordwrap = true })
            a[4]:createText(asc(r.state), { color = TONE[r.col] or C.label, fontsize = K.font(7), halign = "right" })
            line(t, 4, '      "' .. r.story .. '"', C.label, K.font(7))
        end
        local on = not (A.RUMOURS and A.RUMOURS.on == false)
        line(t, 4, "  SETTINGS > POLITICAL > ESPIONAGE - Whisper campaigns: " .. (on and "ON" or "OFF") .. "; Rumours can be traced: "
            .. ((A.RUMOURS and A.RUMOURS.trace == false) and "OFF" or "ON"), C.label, K.font(7))
    end
    if E.hub.keepScroll then E.hub.keepScroll("intb_told", t) end
end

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

    -- ---------------------------------------------------------------- the stores (read, never waited on)
    -- your agents: the card is read when the tab opens (and again after 20 s), then the page redraws
    if (A.LoadCard and realNow() - (tonumber(ui.loadedAt) or 0) > 20) then
        ui.loadedAt = realNow()
        A.LoadCard("aic_agents", function(card)
            A._intbAgents = (type(card) == "table" and type(card.agents) == "table") and card.agents or {}
            if hub.active and hub.tab == "INTEL" then hub.refresh() end
        end)
    end
    local poi = A._ciPoi
    if poi == nil and A.LoadCard and not A._ciAsked then   -- the CI file is read once after a load (aic_ci.lua CiDraw does the same)
        A._ciAsked = true
        A.LoadCard("aic_ai_agents", function(card) A._ciPoi = type(card) == "table" and card.poi or {}; hub.refresh() end)
    end
    if not A._ciBackfilled and A.CiBackfill then pcall(A.CiBackfill, function() hub.refresh() end) end
    local nameOf = function(id) local ok, n = pcall(function() return A.FactionName and A.FactionName(id) end); return ok and n or nil end
    local agents = A._intbAgents
    local names = {}
    for _, a in ipairs(type(agents) == "table" and agents or {}) do if type(a) == "table" and a.id then names[tostring(a.id)] = tostring(a.nm or "") end end
    for _, e in ipairs(A._initIndex or {}) do if type(e) == "table" and e.tk and (e.tg or "") ~= "" and not names[tostring(e.tk)] then names[tostring(e.tk)] = tostring(e.tg) end end
    -- 630: your own ships by name ("seen by the Aquila", never its code)
    for _, o in ipairs(A._corpsOfficersAll or A._corpsOfficers or {}) do
        if type(o) == "table" and tostring(o.id or "") ~= "" and tostring(o.ship or "") ~= "" and not names[tostring(o.id)] then
            names[tostring(o.id)] = "the " .. tostring(o.ship)
        end
    end
    local who = function(p) local ok, r = pcall(function() return A.CiWho and A.CiWho(p, A._corpsOfficers) end); return ok and r or nil end
    local hd = A.IntelBoardHeader(agents, poi, A.ESPIONAGE_ENABLED ~= false, A.INTEL_DECAY_PER_DAY)
    local secs = A._intelMirror or {}
    local rows, counts = A.IntelBoardLedger(secs, A.IntelAssess, ui.filter, nameOf, names)
    local selSec
    for _, sec in ipairs(secs) do if type(sec) == "table" and tostring(sec.sid) == ui.sel then selSec = sec end end
    if not selSec and rows[1] then ui.sel = rows[1].sid; for _, sec in ipairs(secs) do if type(sec) == "table" and tostring(sec.sid) == ui.sel then selSec = sec end end end
    local det = selSec and A.IntelBoardDetail(selSec, A.IntelAssess, nameOf, names) or nil
    local fcounts, files = A.IntelBoardFiles(poi, who, nil, nameOf)
    local events = A.IntelBoardLog(poi, who, nil, nameOf, (A.GameDay and A.GameDay()) or nil)   -- TIME-WORDS (DEC-111)

    local gap = SX(12)
    -- ================================================================ HEADER
    -- live 252: the DIRECTORATE switch row was taller than the text it replaced and scrolled out of a 46-px header
    local hh = A.DirectorateBoardDraw and SY(64) or SY(46)
    local ht = tbl(4, { x = x, y = y, width = w, maxVisibleHeight = hh })
    local hr = ht:addRow(true, { bgColor = C.card })
    hr[1]:createText(asc("  " .. ((agents == nil) and "..." or tostring(hd.placed)) .. ((hd.placed == 1) and " agent in place" or " agents in place")
        .. ((hd.quiet > 0) and (" (" .. hd.quiet .. " gone quiet)") or "")), { color = C.value, fontsize = K.font(9) })
    hr[2]:createText(asc("espionage " .. hd.esp), { color = (hd.esp == "ON") and C.green or C.grey, fontsize = K.font(9) })
    hr[3]:createText(asc("your security: " .. hd.sec.word), { color = TONE[hd.sec.col] or C.label, fontsize = K.font(9) })
    hr[4]:createText(asc(hd.fade), { color = C.label, fontsize = K.font(7), halign = "right", wordwrap = true })
    local hr2 = ht:addRow(true, { bgColor = C.card })
    -- the views: the board, THE DIRECTORATE (UI-CANVAS-3 Q1, aic_directorate_boardui.lua) and WHAT YOU KNOW / OFFER IT (IntelKnow)
    local function viewBtn(cell, id, label)
        cell:createButton({ active = true, bgColor = C.head, highlightColor = C.sel, height = SY(18) })
            :setText((ui.view == id) and "< BACK TO THE BOARD" or label, { halign = "center", fontsize = K.font(7) })
        cell.handlers.onClick = act(function() ui.view = (ui.view == id) and "board" or id end)
    end
    if A.DirectorateBoardDraw then
        viewBtn(hr2[1], "dir", "THE DIRECTORATE >")
        viewBtn(hr2[2], "know", "OFFER WHAT YOU KNOW >")
    else
        viewBtn(hr2[1]:setColSpan(2), "know", "OFFER WHAT YOU KNOW >")
    end
    if A.ClaimsToldRows then   -- SPEC-MIDDLEMAN: your words about other realms
        viewBtn(hr2[3], "told", "WHAT YOU TOLD >")
        hr2[4]:createText(asc(hd.sec.why), { color = C.label, fontsize = K.font(7), wordwrap = true })
    else
        hr2[3]:setColSpan(2):createText(asc(hd.sec.why), { color = C.label, fontsize = K.font(7) })
    end

    local by = y + hh + gap
    local bh = h - hh - gap
    local lw, rw = math.floor(w * 0.25), math.floor(w * 0.29)
    local cw = w - lw - rw - gap * 2
    local cx, rx = x + lw + gap, x + w - rw
    if ui.view == "know" then
        drawKnow(frame, x, by, w, bh, { K = K, asc = asc, act = act, tbl = tbl, head = head, line = line, SY = SY, gap = gap, hub = hub,
            counts = counts, rows = rows, secs = secs, selSec = selSec, det = det, nameOf = nameOf })
        return
    end
    if ui.view == "told" and A.ClaimsToldRows then
        drawTold(frame, x, by, w, bh, { K = K, asc = asc, tbl = tbl, head = head, line = line, hub = hub, nameOf = nameOf })
        return
    end
    if ui.view == "dir" and A.DirectorateBoardDraw then
        A.DirectorateBoardDraw(frame, x, by, w, bh, { K = K, C = C, act = act, tbl = tbl, head = head, line = line, asc = asc, SX = SX, SY = SY, hub = hub })
        return
    end

    -- ================================================================ LEFT: YOUR NETWORK
    local nt = tbl(2, { x = x, y = by, width = lw, maxVisibleHeight = bh })
    nt:setColWidthPercent(2, 26)
    head(nt, 2, "YOUR NETWORK")
    local ag = A.IntelBoardAgents(agents, nameOf)
    if agents == nil then line(nt, 2, "  Reading your network - a moment.", C.label)
    elseif #ag == 0 then line(nt, 2, "  Nobody works for you inside another realm.", C.label) end
    for _, a in ipairs(ag) do
        local r = nt:addRow(true, { bgColor = C.card })
        r[1]:createText(asc("  " .. a.name), { color = a.burned and C.grey or C.value, fontsize = K.font(8) })
        r[2]:createText(asc(a.reports .. ((a.reports == 1) and " report" or " reports")), { color = C.label, fontsize = K.font(7), halign = "right" })
        line(nt, 2, "    " .. a.realm .. " - " .. a.post .. ", " .. a.access, C.label, K.font(7))
        line(nt, 2, "    cover: " .. a.cover, TONE[a.coverCol] or C.label, K.font(7))
    end
    if hub.keepScroll then hub.keepScroll("intb_net", nt) end

    -- ================================================================ MIDDLE: WHAT YOU KNOW + the item picked
    local hL = math.floor(bh * 0.62)
    local lt = tbl(4, { x = cx, y = by, width = cw, maxVisibleHeight = hL })
    lt:setColWidthPercent(1, 12); lt:setColWidthPercent(3, 22); lt:setColWidthPercent(4, 12)
    head(lt, 4, "WHAT YOU KNOW", "newest first")
    -- INTEL-WHAT-YOU-SAW slices 1-2 added SEEN and COUNCIL: the chips run four to a row (the table has four columns)
    -- 525 DEC-118 half 1: the world secrets told to you count with SECRETS and ALL here too (live 523: only the OFFER view had them)
    local heldM = (A.WorldSecretsTrading and A.WorldSecretsTrading() and A.WorldSecretsHeld) and A.WorldSecretsHeld() or {}
    local nhM = #heldM
    local fr
    for i, f in ipairs(A.INTB.FILTERS) do
        local c = ((i - 1) % 4) + 1
        if c == 1 then fr = lt:addRow(true, { bgColor = C.clear }) end
        local on = (ui.filter == f)
        fr[c]:createButton({ active = true, bgColor = on and C.sel or C.head, highlightColor = C.sel })
            :setText(asc(f .. "  " .. tostring((counts[f] or 0) + (((f == "ALL" or f == "SECRETS") and nhM) or 0))), { halign = "center", color = C.value, fontsize = K.font(7) })
        fr[c].handlers.onClick = act(function() ui.filter = f; ui.sel = "" end)
    end
    local cols = lt:addRow(false, { bgColor = C.clear })
    cols[1]:createText(" AGE", { color = C.label, fontsize = K.font(7) })
    cols[2]:createText("WHAT", { color = C.label, fontsize = K.font(7) })
    cols[3]:createText("ABOUT", { color = C.label, fontsize = K.font(7) })
    cols[4]:createText("HOW SURE", { color = C.label, fontsize = K.font(7), halign = "right" })
    local showHeldM = nhM > 0 and (ui.filter == "ALL" or ui.filter == "SECRETS")
    if #secs == 0 and not showHeldM then line(lt, 4, "  Nothing learned yet.", C.label)
    elseif #rows == 0 and not showHeldM then line(lt, 4, "  Nothing of this kind.", C.label) end
    if showHeldM then
        head(lt, 4, "SECRETS TOLD TO YOU")
        local tn = (function() local ok, t = pcall(function() return GetCurTime and GetCurTime() end); return (ok and tonumber(t)) or 0 end)()
        for i = nhM, 1, -1 do
            local hr = heldM[i]
            local mark = (A.WORLD and A.WORLD.MARKS and A.WORLD.MARKS[tonumber(hr.lvl) or 2]) or "SECRET"
            local realmName = (A.WorldRealmName and A.WorldRealmName(hr.fac)) or tostring(hr.fac)
            local hrs = math.max(0, (tn - (tonumber(hr.t) or tn)) / 3600)
            local ago = (A.TimeAgo and A.TimeAgo(hrs)) or (math.floor(hrs) .. " h ago")
            local how = (A.WORLD and A.WORLD.SECRET_HOW and A.WORLD.SECRET_HOW[tostring(hr.how)]) or "told by"
            line(lt, 4, "  [" .. mark .. "] " .. realmName .. " - " .. tostring(hr.text), C.value, K.font(7))
            line(lt, 4, "      " .. how .. " " .. tostring(hr.from) .. ", " .. ago, C.label, K.font(6))
        end
    end
    for _, r in ipairs(rows) do
        local on = (r.sid == ui.sel)
        local a = lt:addRow(true, { bgColor = on and C.card or C.clear })
        a[1]:createText(asc(" " .. tostring(r.ago or "")), { color = TONE[r.col] or C.label, fontsize = K.font(7) })   -- TIME-WORDS (DEC-111)
        -- a clear button background draws as the engine's own blue (live 178: every row looked picked) - opaque, as CORPS
        a[2]:createButton({ active = true, bgColor = on and C.sel or C.panel, highlightColor = C.head })
            :setText(asc(r.what), { halign = "left", color = (r.eff >= 25) and C.value or C.grey, fontsize = K.font(7) })
        a[2].handlers.onClick = act(function() ui.sel = r.sid end)
        a[3]:createText(asc(r.about), { color = C.label, fontsize = K.font(7) })
        -- live #1107b395: three-day-old trade reads "0%" - a faded report says so in words, not as a number nobody can use
        a[4]:createText(asc(((tonumber(r.eff) or 0) < 1 and "faded" or (math.floor(r.eff) .. "%")) .. (r.disputed and " ?" or "")),
            { color = ((tonumber(r.eff) or 0) < 1) and C.grey or (TONE[r.col] or C.label), fontsize = K.font(7), halign = "right" })
    end
    if hub.keepScroll then hub.keepScroll("intb_ledger|" .. tostring(ui.filter), lt) end

    local st = tbl(2, { x = cx, y = by + hL + gap, width = cw, maxVisibleHeight = bh - hL - gap })
    st:setColWidthPercent(1, 28)
    head(st, 2, "SELECTED")
    if not det then line(st, 2, "  Pick an item above.", C.label)
    else
        line(st, 2, "  " .. det.what, C.value, K.font(8))
        for _, kv in ipairs(det.lines) do
            local r = st:addRow(true, { bgColor = C.clear })
            r[1]:createText(asc("  " .. kv.k), { color = C.label, fontsize = K.font(7) })
            r[2]:createText(asc(kv.v), { color = TONE[kv.col] or C.value, fontsize = K.font(7), wordwrap = true })
        end
    end

    -- ================================================================ RIGHT: COUNTER-INTELLIGENCE + SECURITY LOG
    local hC = math.floor(bh * 0.60)
    local ct = tbl(3, { x = rx, y = by, width = rw, maxVisibleHeight = hC })
    ct:setColWidthPercent(2, 34); ct:setColWidthPercent(3, 22)
    head(ct, 3, "COUNTER-INTELLIGENCE")
    local cr = ct:addRow(true, { bgColor = C.card })
    cr[1]:createText(asc("  " .. fcounts.open .. " OPEN FILES"), { color = (fcounts.open > 0) and C.red or C.label, fontsize = K.font(7) })
    cr[2]:createText(asc(fcounts.pursued .. " PURSUED"), { color = (fcounts.pursued > 0) and C.amber or C.label, fontsize = K.font(7) })
    cr[3]:createText(asc(fcounts.caught .. " CAUGHT"), { color = (fcounts.caught > 0) and C.green or C.label, fontsize = K.font(7), halign = "right" })
    if poi == nil then line(ct, 3, "  Reading the files - a moment.", C.label)
    elseif #files == 0 then line(ct, 3, "  No foreign agent is on file.", C.label) end
    for _, f in ipairs(files) do
        local r = ct:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(2):createText(asc("  " .. f.label), { color = f.open and C.red or C.grey, fontsize = K.font(8) })
        if f.canPursue then
            local picking = (A._ciPick == f.id)
            r[3]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel }):setText(picking and "CANCEL" or "PURSUE", { halign = "center", fontsize = K.font(7) })
            r[3].handlers.onClick = act(function() A._ciPick = (not picking) and f.id or nil end)
        else
            r[3]:createText(asc(f.state), { color = TONE[f.stateCol] or C.label, fontsize = K.font(7), halign = "right", wordwrap = true })
        end
        line(ct, 3, "    " .. f.what, C.label, K.font(7))
        if f.canPursue then line(ct, 3, "    " .. f.state, TONE[f.stateCol] or C.label, K.font(7)) end
        -- who takes the case: aic_ci.lua's own candidates (best case officer first) and CiPursue
        if A._ciPick == f.id and f.canPursue and A.CiCandidates and A.CiPursue then
            local waiting = A._corpsOfficers == nil
            A._ciRefresh = hub.refresh
            if not waiting and not A._ciTraitsLoading and A.CiLoadTraits then pcall(A.CiLoadTraits, hub.refresh) end
            local cands = A.CiCandidates(poi, f.id, A._corpsOfficers, A._rankRegistry, A._ciTraits)
            line(ct, 3, "    " .. ((#cands > 0 and "Who takes the case?") or (waiting and "Reading the corps roster - a moment.") or "Nobody in the corps is free to take it."), C.soft, K.font(7))
            for i = 1, math.min(5, #cands) do
                local c = cands[i]
                local pr = ct:addRow(true, { bgColor = C.card })
                pr[1]:setColSpan(2):createText(asc("    " .. c.title .. " - a " .. c.word .. " investigator"), { color = C.value, fontsize = K.font(7), wordwrap = true })
                pr[3]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel }):setText("ASSIGN", { halign = "center", fontsize = K.font(7) })
                pr[3].handlers.onClick = act(function() A._ciPick = nil; A.CiPursue(f.id, c, function() hub.refresh() end) end)
            end
        end
    end
    if hub.keepScroll then hub.keepScroll("intb_ci", ct) end

    local gt = tbl(2, { x = rx, y = by + hC + gap, width = rw, maxVisibleHeight = bh - hC - gap })
    gt:setColWidthPercent(1, 22)
    head(gt, 2, "SECURITY LOG")
    if #events == 0 then line(gt, 2, "  Nothing on the log.", C.label) end
    for _, e in ipairs(events) do
        local r = gt:addRow(true, { bgColor = C.clear })
        r[1]:createText(asc("  " .. e.when), { color = C.label, fontsize = K.font(7) })
        r[2]:createText(asc(e.text), { color = C.value, fontsize = K.font(7), wordwrap = true })
    end
end

AI_Influence.IntelBoardDraw = draw
if AIC_Hub_Menu then
    AIC_Hub_Menu.extraTabs = AIC_Hub_Menu.extraTabs or {}
    AIC_Hub_Menu.extraTabs.INTELBOARD = draw
    log("INTEL board registered")
else
    log("INTEL board NOT registered - the hub is not loaded")
end
log("aic_intel_boardui.lua loaded")
