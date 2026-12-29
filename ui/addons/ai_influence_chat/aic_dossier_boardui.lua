-- aic_dossier_boardui.lua - UI-20 THE DOSSIER BOARD, drawn (the approved "AiLive UI - Every Screen" canvas, Dossier board).
-- Three columns in X4's own widgets, the CORPS method (aic_influence_boardui.lua, aic_fleet_boardui.lua):
--   left    REALMS - WHERE YOU STAND (every realm you know, one standing bar each; a realm picked opens it) / how many you
--           have not met (counted, never named), no diplomacy (folded)
--   middle  the realm (standing, your representative, their council) / BETWEEN YOU - THE RECORD / PEOPLE YOU KNOW THERE
--   right   WHAT THEY KNOW ABOUT YOU (only what your counter-intelligence found) / THEIR COUNCIL
-- Every fact comes from aic_dossier_board.lua (pure, dossierboardgate). Six tables: with the hub's two that is eight, under the
-- engine's 21. Slice 2: HAIL the realm's Faction Representative (md Rep_hail, comms range). Slice 3: NEGOTIATE. Slice 4 (DEC-99,
-- Ken 2026-11-04): CHRONICLE swaps the record for the whole history kept between you (aic_dossier_board.lua DosChronicle) -
-- THE LONG RECORD or THEIR SIDE OF THE STORY, by SETTINGS > POLITICAL > DIPLOMACY "DOSSIER CHRONICLE shows".
-- ASCII only in every literal. SETTINGS > OTHER > INTERFACE "Dossier screen": BOARD (this) / CLASSIC (aic_hub.lua tabDossier).

AI_Influence = AI_Influence or {}

local ffi = require("ffi")
-- not C: the colour table below is C, and inside draw() it hid the engine (live 179: no representative ever found)
local CF = ffi.C
pcall(function() ffi.cdef[[ UniverseID GetFactionRepresentative(const char* factionid); ]] end)
pcall(function() ffi.cdef[[ const char* GetComponentName(UniverseID componentid); ]] end)

local function log(m) if DebugError then DebugError("[AICHAT][DOSB] " .. tostring(m)) end end

-- HAIL the realm's representative: the hub closes first, then the channel opens on a clear screen (the CORPS hail's order,
-- aic_corps_boardui.lua CorpsHail); md Rep_hail checks comms range and says so when they cannot be reached
function AI_Influence.DossierHail(fac, name)
    local hub = AIC_Hub_Menu
    if not fac or fac == "" then return false, "no realm" end
    if hub and hub.overComm then return false, "End the current channel first." end
    log("HAIL " .. tostring(name) .. " (" .. tostring(fac) .. ") - closing the hub, then the channel")
    if hub and hub.close then pcall(hub.close) end
    pcall(function() AddUITriggeredEvent("ai_influence", "rep_hail", { fac = tostring(fac) }) end)
    return true
end

-- the realm's Faction Representative, by the engine (C.GetFactionRepresentative, as vanilla menu_diplomacy.lua) - shared with the
-- INFLUENCE board's ANSWER / OPEN THE TABLE; nil when the realm has none
function AI_Influence.RealmRepName(fid)
    local ok, n = pcall(function()
        local id = ConvertStringTo64Bit(tostring(CF.GetFactionRepresentative(fid)))
        if id == 0 then return nil end
        local nm = ffi.string(CF.GetComponentName(id))
        return (nm ~= "") and nm or nil
    end)
    return ok and n or nil
end

-- slice 3 NEGOTIATE (the approved canvas: "Opens the table with their representative, who can sign for them"): the same hail,
-- marked; when that realm's channel opens, the comm window's own NEGOTIATE hand-off takes you to the table (aic_menu.lua
-- onUpdate). Out of comms range nobody answers, and the mark lapses after a minute, so no later channel opens a table.
function AI_Influence.DossierNegotiate(fac, name)
    AI_Influence._negOnHail = { fac = tostring(fac or ""), at = (GetCurRealTime and GetCurRealTime()) or 0 }
    local ok, why = AI_Influence.DossierHail(fac, name)
    if not ok then AI_Influence._negOnHail = nil end
    log("NEGOTIATE " .. tostring(name) .. " (" .. tostring(fac) .. ") - " .. (ok and "hailed; the table opens when they answer" or tostring(why)))
    return ok, why
end

local ui = AI_Influence._dosUI or { sel = "" }
AI_Influence._dosUI = ui

local C = {
    cyan = { r = 79, g = 195, b = 255, a = 100 }, amber = { r = 245, g = 165, b = 36, a = 100 }, red = { r = 226, g = 96, b = 76, a = 100 },
    green = { r = 61, g = 220, b = 132, a = 100 }, grey = { r = 143, g = 182, b = 216, a = 100 }, panel = { r = 7, g = 17, b = 29, a = 100 },
    card = { r = 10, g = 26, b = 43, a = 100 }, head = { r = 13, g = 63, b = 104, a = 100 }, track = { r = 14, g = 34, b = 54, a = 100 },
    sel = { r = 26, g = 122, b = 194, a = 100 }, value = { r = 226, g = 240, b = 253, a = 100 },
    label = { r = 143, g = 182, b = 216, a = 100 }, soft = { r = 207, g = 230, b = 251, a = 100 }, clear = { r = 0, g = 0, b = 0, a = 0 },
}
local TONE = { good = C.green, accent = C.cyan, bad = C.red, dim = C.grey, warn = C.amber, label = C.label, value = C.value }

local function now() local ok, t = pcall(function() return GetCurTime and GetCurTime() end); return (ok and tonumber(t)) or 0 end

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
    -- live 229: in the 4-column record table the note sat in the 24% column alone and read "... and whethe..." - on a table of
    -- four columns or more it takes the last two
    local function head(t, cols, title, right)
        local r = t:addRow(true, { bgColor = C.head })
        local span = (right and cols >= 4) and 2 or 1
        r[1]:setColSpan(right and (cols - span) or cols):createText("  " .. title, { color = C.soft, fontsize = K.font(9) })
        if right then
            local c = r[cols - span + 1]
            if span > 1 then c = c:setColSpan(span) end
            c:createText(asc(right), { color = C.label, fontsize = K.font(7), halign = "right" })
        end
    end
    local function line(t, cols, text, col, fs)
        local r = t:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(cols):createText(asc(text), { color = col or C.label, fontsize = fs or K.font(8), wordwrap = true })
        return r
    end
    local function bar(cell, pct, col, width)
        local _Cm = rawget(_G, "Color")
        cell:createStatusBar({ current = pct, start = pct, max = 100, valueColor = col, markerColor = _Cm and _Cm["statusbar_marker_hidden"],
                               cellBGColor = C.track, width = math.max(1, math.floor(width)), height = SY(6), scaling = false })
    end

    -- the realm's Faction Representative, by the engine (C.GetFactionRepresentative, as vanilla menu_diplomacy.lua); a harness sets
    -- A.DosRepName instead
    local function repName(fid)
        if A.DosRepName then local ok, n = pcall(A.DosRepName, fid); return ok and n or nil end
        return A.RealmRepName(fid)
    end

    -- ---------------------------------------------------------------- the stores (read, never waited on)
    local facs
    pcall(function() facs = A.HubFactions and A.HubFactions() end)
    -- live 844-847: after /reloadui the relation table stays empty until worldsync's 60 s tick (835), so this board read 'You know
    -- of no other realm yet' for a minute. Ask MD once for a fresh read of each realm the census already pictured (the existing
    -- worldsync_fac request, aic_supply SupplyRefreshRel); hub.onUpdate redraws the board when the answers land.
    if (type(facs) ~= "table" or #facs == 0) and type(A._strat) == "table" and A.SupplyRefreshRel and not hub.dosRelAsked then
        hub.dosRelAsked = true
        local n = 0
        for fac in pairs(A._strat) do if A.SupplyRefreshRel(fac) then n = n + 1 end end
        hub._dosWaitRel = (n > 0) and ((GetCurRealTime and tonumber(GetCurRealTime())) or 0) or nil
        log("relations empty after a load - asked MD for " .. n .. " realm(s)")
    end
    -- the engine's own word on which realms you know (vanilla IsFactionKnown, the target monitor's test)
    local known = (type(IsFactionKnown) == "function") and function(id)
        local ok, k = pcall(IsFactionKnown, id)
        return ok and k == true
    end or nil
    local met, never, none = A.DosRealms(facs, known)
    local cur
    for _, r in ipairs(met) do if r.id == ui.sel then cur = r end end
    if not cur then cur = met[1]; ui.sel = cur and cur.id or "" end
    local t0 = now()
    local book = (A._infBook and A._infBook.book) or {}
    local cfg = A.HarmsCfg and A.HarmsCfg() or nil
    local knownAt = (A.HarmsKnownAt and cfg) and function(v, hh) return A.HarmsKnownAt(v, hh, cfg) end or nil
    local rec, ready = {}, false
    if cur then rec, ready = A.DosRecord(cur.id, A.HarmsFor, knownAt, A.HarmsPhrase, A.HarmsAgo, t0, book) end
    -- live 258: the money that passed between you (aic_ledger.lua) is part of the record too - newest first, the same 14
    local pplNames = {}
    if cur then for _, e in ipairs(A._initIndex or {}) do if tostring(e.fid or "") == cur.name and tostring(e.tg or "") ~= "" then pplNames[tostring(e.tg)] = true end end end
    local ledgerRows = (type(A._ledger) == "table" and type(A._ledger.rows) == "table") and A._ledger.rows or {}
    if cur and A.DosMoneyRows then
        for _, r in ipairs((A.DosMoneyRows(ledgerRows, cur.name, pplNames, 1, t0, A.HarmsAgo))) do rec[#rec + 1] = r end
        -- REP-PETITION: what you asked their council, and how it was answered (aic_petitions.lua)
        if A.PetitionDosRows then for _, r in ipairs(A.PetitionDosRows(cur.id, t0, A.HarmsAgo)) do rec[#rec + 1] = r end end
        table.sort(rec, function(a, b) return (tonumber(a.t) or 0) > (tonumber(b.t) or 0) end)
        while #rec > (tonumber(A.DOSB.MAX_REC) or 14) do table.remove(rec) end
    end
    local people = cur and A.DosPeople(A._initIndex, cur.name) or {}
    local knows = cur and A.DosKnows(A._ciPoi, cur.id) or {}
    local sittings = {}
    if cur and A.InfBoardRecord then
        -- their OWN sittings (the record filter also keeps the moves aimed at them)
        for _, e in ipairs((A.InfBoardRecord(book, cur.id, t0, tonumber(A.STRAT_OFFER_TTL) or 86400, nil, 12))) do
            if e.fac == cur.id and #sittings < 4 then sittings[#sittings + 1] = e end   -- 542: a hold with a dissent is a row too
        end
    end

    local gap = SX(12)
    local lw, rw = math.floor(w * 0.23), math.floor(w * 0.25)
    local cw = w - lw - rw - gap * 2
    local cx, rx = x + lw + gap, x + w - rw

    -- ================================================================ LEFT: REALMS - WHERE YOU STAND
    local lt = tbl(2, { x = x, y = y, width = lw, maxVisibleHeight = h })
    lt:setColWidthPercent(2, 30)
    head(lt, 2, "REALMS - WHERE YOU STAND")
    if #met == 0 then line(lt, 2, "  You know of no other realm yet.", C.label) end
    for _, r in ipairs(met) do
        local on = r.id == ui.sel
        local a = lt:addRow(true, { bgColor = on and C.card or C.clear })
        -- live 177/178: a clear button background draws as the engine's own blue, so every row looked picked - opaque, as CORPS
        a[1]:createButton({ active = true, bgColor = on and C.sel or C.panel, highlightColor = C.head })
            :setText(asc(r.name), { halign = "left", color = C.value, fontsize = K.font(8) })
        a[1].handlers.onClick = act(function() ui.sel = r.id end)
        a[2]:createText(asc(((r.val > 0) and "+" or "") .. r.val .. "  " .. r.word), { color = TONE[r.col] or C.label, fontsize = K.font(7), halign = "right" })
        local b = lt:addRow(true, { bgColor = on and C.card or C.clear })
        bar(b[1]:setColSpan(2), math.floor(r.frac * 100 + 0.5), TONE[r.col] or C.cyan, lw - SX(12))
    end
    -- a realm you have not met keeps its name in the fog: counted, never named
    if never > 0 then line(lt, 2, "  " .. never .. ((never == 1) and " realm you have" or " realms you have") .. " not met yet.", C.label, K.font(7)) end
    if #none > 0 then line(lt, 2, "  NO DIPLOMACY - " .. table.concat(none, ", "), C.label, K.font(7)) end
    if hub.keepScroll then hub.keepScroll("dosb_realms", lt) end

    -- ================================================================ MIDDLE: the realm, the record, the people
    local hTop = math.floor(h * 0.16)
    local hRec = math.floor(h * 0.50)
    local ht = tbl(2, { x = cx, y = y, width = cw, maxVisibleHeight = hTop })
    ht:setColWidthPercent(2, 34)
    if not cur then
        head(ht, 2, "THE REALM")
        line(ht, 2, "  Pick a realm on the left.", C.label)
    else
        local hr = ht:addRow(true, { bgColor = C.head })
        hr[1]:createText("  " .. asc(cur.name), { color = C.soft, fontsize = K.font(10) })
        hr[2]:createText(asc(cur.word .. "  " .. ((cur.val > 0) and "+" or "") .. cur.val), { color = TONE[cur.col] or C.label, fontsize = K.font(9), halign = "right" })
        -- slice 2: the realm's own Faction Representative (vanilla's diplomacy screen names them too); HAIL reaches them over the
        -- comm-link, within comms range (SETTINGS comms range) - md/ai_influence_hotkey.xml Rep_hail
        -- POPULARITY (Ken 2026-11-06): their people's mood about you, in words (aic_dossier_board DosPeopleMood)
        if A.DosPeopleMood and A.CommanderStanding then
            local okM, mood, mc = pcall(function()
                return A.DosPeopleMood(cur.id, A.CommanderStanding(cur.id), A.CrownOutshone and A.CrownOutshone(cur.id) ~= nil)
            end)
            if okM and mood then
                local pm = ht:addRow(true, { bgColor = C.clear })
                pm[1]:createText(asc("  " .. mood), { color = TONE[mc] or C.soft, fontsize = K.font(8), wordwrap = true })
            end
        end
        if A.DemandDossierLine then   -- POPULARITY S3: what this realm demands of you, and what came of it
            local okDd, dline, dc = pcall(A.DemandDossierLine, cur.id)
            if okDd and dline then
                local pd = ht:addRow(true, { bgColor = C.clear })
                pd[1]:createText(asc("  " .. dline), { color = TONE[dc] or C.soft, fontsize = K.font(8), wordwrap = true })
            end
        end
        if A.PeaceDossierLine then   -- CLAUDE PEACE-1: the peace between you right now - terms standing, the ceasefire, or the bar
            local okPd, pline, pc = pcall(A.PeaceDossierLine, cur.id)
            if okPd and pline then
                local pr = ht:addRow(true, { bgColor = C.clear })
                pr[1]:createText(asc("  " .. pline), { color = TONE[pc] or C.soft, fontsize = K.font(8), wordwrap = true })
            end
        end
        local erep = repName(cur.id)
        local pendingC = A.DosContactsPending and A.DosContactsPending(A.ContactIndexState)   -- FIX6: still being read
        local rr = ht:addRow(true, { bgColor = C.clear })
        rr[1]:createText(asc("  " .. (cur.rep and ("Represented to you by " .. cur.rep .. ".")
            or (erep and ("Their representative is " .. erep .. (pendingC and ". Your record with them is still being read." or ". You have not spoken yet."))) or "Nobody there speaks for them.")),
            { color = C.soft, fontsize = K.font(8), wordwrap = true })
        if erep then
            rr[2]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel }):setText(asc("HAIL " .. erep), { halign = "center", color = C.value, fontsize = K.font(7) })
            rr[2].handlers.onClick = function() A.DossierHail(cur.id, erep) end
        else
            rr[2]:createText("", {})
        end
        -- slice 3: NEGOTIATE - the table with their representative, who can sign for the realm (only where the table exists)
        if erep and rawget(_G, "AIC_NegOpen") then
            local nr = ht:addRow(true, { bgColor = C.clear })
            nr[1]:createText("", { color = C.label, fontsize = K.font(7) })   -- SHOW-DONT-TELL-1 (506): the button, not a caption explaining it
            nr[2]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel,
                    mouseOverText = "Opens the table with their representative, who can sign for the realm" })
                :setText("NEGOTIATE", { halign = "center", color = C.value, fontsize = K.font(7) })
            nr[2].handlers.onClick = function() A.DossierNegotiate(cur.id, erep) end
        end
        local last = sittings[1]
        -- live #1106b359: a council that sat and held is not "has not sat" (A.DosCouncilLine, aic_dossier_board.lua)
        local own = A.DosOwnSittings and A.DosOwnSittings(book, cur.id) or nil
        local cline = A.DosCouncilLine and A.DosCouncilLine(last, own, t0, A.InfluenceAgo)
            or (last and ("Their council, last sitting " .. last.when .. ": " .. (last.move or last.what) .. " - " .. last.out .. ".") or "Their council has not sat on record.")
        line(ht, 2, "  " .. cline, C.label, K.font(7))
    end

    local tt = tbl(4, { x = cx, y = y + hTop + gap, width = cw, maxVisibleHeight = hRec - gap })
    tt:setColWidthPercent(1, 14); tt:setColWidthPercent(2, 16); tt:setColWidthPercent(4, 24)
    local chronMode = (tonumber(A.DOSB and A.DOSB.chron) == 2) and 2 or 1
    local chronOn = ui.chron and cur ~= nil
    if chronOn then
        -- live 257: "THE CHRONICLE - THE LONG REC..." - the title cell is the first two columns (30%); the title is the view's own name
        head(tt, 4, (chronMode == 2) and "THEIR SIDE OF THE STORY" or "THE LONG RECORD", "the chronicle, oldest first")
    else
        head(tt, 4, "BETWEEN YOU - THE RECORD")   -- SHOW-DONT-TELL-1 (508)
    end
    -- DEC-99: CHRONICLE opens the whole history; pressed again it returns to the newest record
    if cur then
        local br = tt:addRow(true, { bgColor = C.clear })
        br[1]:setColSpan(3):createText("", { color = C.label, fontsize = K.font(7) })   -- SHOW-DONT-TELL-1 (506): the record's title says what it is
        br[4]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel,
                mouseOverText = chronOn and "Back to the newest record" or "The whole history between you and this realm" })
            :setText(chronOn and "< THE RECORD" or "CHRONICLE", { halign = "center", color = C.value, fontsize = K.font(7) })
        br[4].handlers.onClick = act(function() ui.chron = not ui.chron end)
    end
    local function recRow(e, mid)
        local r = tt:addRow(true, { bgColor = C.clear })
        r[1]:createText(asc(" " .. e.when), { color = C.label, fontsize = K.font(7) })
        r[2]:createText(asc(mid), { color = TONE[e.col] or C.label, fontsize = K.font(7), halign = "center" })
        r[3]:createText(asc(e.text), { color = C.value, fontsize = K.font(8), wordwrap = true })
        r[4]:createText(asc(e.note or ""), { color = C.label, fontsize = K.font(7), wordwrap = true })
    end
    if chronOn then
        -- the stores the chronicle reads, live: the grounds ledger's held view (folded totals included), its own classification
        -- for how a harm by you weighs with this realm now, the battle chronicler, the warship ledger
        local fid = cur.id
        local st = { now = t0, ago = A.HarmsAgo, phrase = A.HarmsPhrase, book = book, knownAt = knownAt,
                     battles = (A._battles and A._battles.list) or {}, deals = (type(A._warDeals) == "table") and A._warDeals[fid] or nil,
                     money = ledgerRows, realmName = cur.name, people = pplNames }
        local hv
        pcall(function() if A.HarmsReady and A.HarmsReady() and A.HarmsView then hv = A.HarmsView() end end)
        if hv and A.HarmsVictimRecords then
            st.harms = function(on) local ok, l = pcall(A.HarmsVictimRecords, hv, on); return ok and l or {} end
            local ctx = { now = t0, cfg = cfg, strat = A._strat, fam = hv.fam, peace = hv.peace, list = st.harms(fid), youOnT = hv.youOnT,
                          pair = A.EconPairState and function(f, g) local ok, ps = pcall(A.EconPairState, f, g); return ok and ps or nil end or nil }
            st.classify = function(hh)
                if not (A.HarmsClassify and cfg) then return "facts" end
                local ok, code = pcall(A.HarmsClassify, hh, fid, ctx, "warn")
                if not ok then return "facts" end
                return code
            end
        end
        local rows, apart, cready, dropped = A.DosChronicle(fid, chronMode, st)
        if dropped and dropped > 0 then line(tt, 4, "  " .. dropped .. " older lines are not shown.", C.label, K.font(7)) end
        if not cready and #rows == 0 then line(tt, 4, "  The record of what passed between you is still being read.", C.label)
        elseif #rows == 0 then line(tt, 4, (chronMode == 2) and "  Nothing you did has reached them, and nothing stands between you."
            or "  Nothing has passed between you on record.", C.label) end
        for _, e in ipairs(rows) do recRow(e, (chronMode == 2 and e.weigh) or e.dir) end
        if chronMode == 2 and #apart > 0 then
            local ar = tt:addRow(true, { bgColor = C.head })
            ar[1]:setColSpan(4):createText(asc("  WHAT THEY HAVE NOT HEARD - " .. #apart .. ((#apart == 1) and " thing only you know" or " things only you know")),
                { color = C.soft, fontsize = K.font(8) })
            for _, e in ipairs(apart) do recRow(e, "UNHEARD") end
        end
        -- one line when what is shown changes, never one per redraw
        local sig = tostring(fid) .. "|" .. chronMode .. "|" .. #rows .. "|" .. #apart .. "|" .. tostring(dropped or 0) .. "|" .. tostring(st.harms ~= nil)
        if ui.chronSig ~= sig then
            ui.chronSig = sig
            log("CHRONICLE " .. tostring(fid) .. " mode " .. chronMode .. ": " .. #rows .. " line(s), " .. #apart .. " unheard, "
                .. tostring(dropped or 0) .. " older not shown, ledger " .. (st.harms and "read" or "not ready"))
        end
    else
        if not cur then line(tt, 4, "  -", C.label)
        elseif not ready and #rec == 0 then line(tt, 4, "  The record of what passed between you is still being read.", C.label)
        elseif #rec == 0 then line(tt, 4, "  Nothing has passed between you on record.", C.label) end
        for _, e in ipairs(rec) do recRow(e, e.dir) end
    end
    if hub.keepScroll then hub.keepScroll("dosb_record|" .. tostring(ui.sel) .. (chronOn and ("|chron" .. chronMode) or ""), tt) end

    local pt = tbl(2, { x = cx, y = y + hTop + hRec + gap, width = cw, maxVisibleHeight = h - hTop - hRec - gap })
    pt:setColWidthPercent(2, 40)
    head(pt, 2, "PEOPLE YOU KNOW THERE")
    if #people == 0 then
        local pend = A.DosContactsPending and A.DosContactsPending(A.ContactIndexState)   -- FIX6: still being read
        line(pt, 2, pend and "  Who you have met here is still being read." or "  You have spoken with nobody of this realm.", C.label)
    end
    for _, p in ipairs(people) do
        local r = pt:addRow(true, { bgColor = C.clear })
        r[1]:createText(asc("  " .. p.name), { color = C.value, fontsize = K.font(8) })
        r[2]:createText(asc(p.note), { color = C.label, fontsize = K.font(7), halign = "right" })
    end

    -- ================================================================ RIGHT: WHAT THEY KNOW / THEIR COUNCIL
    local hK = math.floor(h * 0.36)
    local kt = tbl(1, { x = rx, y = y, width = rw, maxVisibleHeight = hK })
    head(kt, 1, "WHAT THEY KNOW ABOUT YOU")
    if #knows == 0 then line(kt, 1, "  Nothing traced to them.", C.label) end
    for _, k in ipairs(knows) do
        line(kt, 1, "  " .. k.what, C.value, K.font(8))
        line(kt, 1, "    " .. k.how, C.label, K.font(7))
    end

    -- CLAUDE SECTOR-ROLES-1 UI (918): THEIR SPACE - the realm's sectors by role, only the ones you know (A.SectorRoles)
    local hS = math.floor(h * 0.22)
    local spt = tbl(1, { x = rx, y = y + hK + gap, width = rw, maxVisibleHeight = hS })
    head(spt, 1, "THEIR SPACE")
    local spView = (cur and A.SectorRoles) and A.SectorRoles(cur.id) or nil
    for _, l in ipairs(A.DosSpaceLines and A.DosSpaceLines(spView) or {}) do
        line(spt, 1, l.text, TONE[l.tone] or C.label, K.font(7))
    end

    local ct = tbl(2, { x = rx, y = y + hK + gap + hS + gap, width = rw, maxVisibleHeight = h - hK - hS - 2 * gap })
    ct:setColWidthPercent(1, 70)
    head(ct, 2, "THEIR COUNCIL")
    if #sittings == 0 then
        local own0 = A.DosOwnSittings and A.DosOwnSittings(book, cur and cur.id) or { n = 0 }
        line(ct, 2, (own0.n > 0) and ("  No move on record - they sat " .. own0.n .. ((own0.n == 1) and " time" or " times") .. " and held.")
            or "  No sitting of theirs on record.", C.label)
    end
    -- live 177: two real sittings with the same move read as one line drawn twice - each says when it sat
    for _, e in ipairs(sittings) do
        local r = ct:addRow(true, { bgColor = C.clear })
        r[1]:createText(asc("  " .. (e.move or e.what)), { color = C.value, fontsize = K.font(7), wordwrap = true })
        r[2]:createText(asc(e.out), { color = TONE[e.outCol] or C.label, fontsize = K.font(7), halign = "right" })
        if (e.when or "") ~= "" then line(ct, 2, "    sat " .. e.when, C.label, K.font(7)) end
    end
end

AI_Influence.DossierBoardDraw = draw
if AIC_Hub_Menu then
    AIC_Hub_Menu.extraTabs = AIC_Hub_Menu.extraTabs or {}
    AIC_Hub_Menu.extraTabs.DOSSIERBOARD = draw
    log("DOSSIER board registered")
else
    log("DOSSIER board NOT registered - the hub is not loaded")
end
log("aic_dossier_boardui.lua loaded")
