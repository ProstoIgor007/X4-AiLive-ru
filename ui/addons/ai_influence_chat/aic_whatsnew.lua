-- aic_whatsnew.lua - WHATSNEW-1 (Ken 2026-11-26: "that looks fuckin hot as shit, if you can build that out exactly as it looks";
-- "make sure it tells the user what version they are on as well, like a version comparison and release dates").
-- The WHAT'S NEW page: the first entry of the SETTINGS board's list (aic_settings_boardui.lua), and a button on Simplified
-- SETTINGS. Two columns in X4's own widgets:
--   left   the notes: the banner (the release you fly, its name and date), a strip when GitHub has a newer one, THE HEADLINER
--          (amber edge), the themed groups (the group's icon, a bold hook, one plain line), FRESH IN THIS BUILD, the one
--          bug-fix line, and EARLIER / NEWER to page through releases
--   right  the comparison: YOUR VERSION (number, release date, build), NEWEST ON GITHUB (CHECK FOR UPDATES - the player's
--          own press, one read of GitHub's public release list; nothing about the player is sent), ALL RELEASES with dates
-- The words are aic_patchnotes.lua's. No automatic check here: that is UPDATE-CHECK-1, whose default Ken has not chosen.
-- Gate: tools/whatsnewgate_test.py. ASCII only in every literal.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][WHATSNEW] " .. tostring(m)) end end
local function realNow() local ok, t = pcall(function() return GetCurRealTime and GetCurRealTime() end); return (ok and tonumber(t)) or 0 end

A._whatsNew = A._whatsNew or { state = "idle" }   -- the check: idle / asking / done / failed; newest, behind, at, why
A._whatsNewView = A._whatsNewView or nil         -- the release shown (nil = the one installed)

-- pure: the check's state -> { line1, col1, line2, button } for NEWEST ON GITHUB. now = real seconds
function A.WhatsNewStatus(st, mine, now)
    st = type(st) == "table" and st or { state = "idle" }
    if st.state == "asking" then return { line1 = "Asking GitHub...", col1 = "label" } end
    if st.state == "failed" then
        return { line1 = "Could not reach GitHub.", col1 = "label", line2 = tostring(st.why or "Try again in a while."), button = "TRY AGAIN" }
    end
    if st.state == "done" and type(st.newest) == "table" then
        local mins = math.max(0, math.floor(((tonumber(now) or 0) - (tonumber(st.at) or 0)) / 60))
        local ago = (mins < 1) and "just now" or ((mins < 60) and (mins .. " min ago") or (math.floor(mins / 60) .. " h ago"))
        local d = A.PatchDate(st.newest.date)
        local cmp = A.PatchCompare(st.newest.tag, mine)
        if cmp == 1 then
            local n = math.max(1, tonumber(st.behind) or 1)
            return { line1 = "AiLive " .. A.PatchShow(st.newest.tag) .. (d and (" - released " .. d) or ""), col1 = "amber",
                     line2 = "You are " .. n .. ((n == 1) and " release behind." or " releases behind.") .. " Checked " .. ago .. ".",
                     newer = true, button = "CHECK AGAIN" }
        end
        return { line1 = "You have the newest AiLive.", col1 = "green", line2 = "GitHub's newest is " .. A.PatchShow(st.newest.tag)
                 .. (d and (", released " .. d) or "") .. ". Checked " .. ago .. ".", button = "CHECK AGAIN" }
    end
    return { line1 = "Not checked yet.", col1 = "label", button = "CHECK FOR UPDATES" }
end

-- the player's press: one read of GitHub's public release list (a generic client name; no query, no player data)
function A.WhatsNewCheck()
    local st = A._whatsNew
    if st.state == "asking" then return false end
    local function redraw() local hm = rawget(_G, "AIC_Hub_Menu"); if hm and type(hm.refresh) == "function" then pcall(hm.refresh) end end
    local own = rawget(_G, "AIC_HTTP")
    if not (own and own.new and own.initLibs and own.initLibs()) then
        st.state, st.why = "failed", "The secure link is not loaded."; return false
    end
    local okR, r = pcall(own.new, "GET")
    if not okR or type(r) ~= "table" then st.state, st.why = "failed", "The secure link is not loaded."; return false end
    st.state, st.why = "asking", nil
    local ok = pcall(function()
        r:setUrl(A.AILIVE_RELEASES_API); r:setTimeout(20)
        r:addHeader("Accept", "application/vnd.github+json"); r:addHeader("User-Agent", "AiLive-update-check")
        r:send(function(resp, err)
            local code = (not err and resp and resp.getStatus) and resp:getStatus() or 0
            local list = (code == 200 and A.DecodeJsonObject) and A.DecodeJsonObject((resp.getBody and resp:getBody()) or "") or nil
            local newest = list and A.PatchNewest(list, false) or nil
            if newest then
                st.state, st.newest, st.behind, st.at = "done", newest, A.PatchBehind(list, A.AILIVE_VERSION), realNow()
                st.remote = A.PatchRemoteNewer and A.PatchRemoteNewer(list, A.AILIVE_VERSION) or {}   -- 892: their notes, rearranged
                log("CHECK newest " .. tostring(newest.tag) .. " (installed " .. tostring(A.AILIVE_VERSION) .. ", behind " .. tostring(st.behind) .. ")")
            else
                st.state = "failed"
                st.why = (code == 403 or code == 429) and "GitHub asked us to wait - try again in an hour." or "Try again in a while."
                log("CHECK failed (" .. tostring(code) .. (err and (" " .. tostring(err)) or "") .. ")")
            end
            redraw()
        end)
    end)
    if not ok then st.state, st.why = "failed", "The check could not be sent." end
    return ok
end

-- 890 (Ken 2026-11-26: "add the discord invite button into the UI"; "if it's not proven try it"): the game is asked to open the
-- invite in the browser (OpenWebBrowser - NOT YET PROVEN in this game; the log says whether the call exists), and the invite is
-- always put on the clipboard too (CopyToClipboard - proven live 203), so the press works either way. -> state text
A._whatsNewDiscord = A._whatsNewDiscord or nil
function A.WhatsNewDiscord()
    local url = tostring(A.DISCORD_INVITE or "")
    local okF, ffi = pcall(require, "ffi")
    local opened, copied = false, false
    if okF and ffi then
        pcall(function() ffi.cdef[[ void OpenWebBrowser(const char* url); ]] end)
        local okO, eO = pcall(function() ffi.C.OpenWebBrowser(url) end)
        opened = okO
        log("DISCORD OpenWebBrowser " .. (okO and "called" or ("unavailable: " .. tostring(eO))))
        pcall(function() ffi.cdef[[ bool CopyToClipboard(const char*const text); ]] end)
        local okC = pcall(function() ffi.C.CopyToClipboard(url) end)
        copied = okC
        log("DISCORD CopyToClipboard " .. (okC and "done" or "failed"))
    end
    if opened and copied then A._whatsNewDiscord = "Your browser was asked to open the invite - it is on your clipboard too."   -- 891: the open is not yet seen
    elseif copied then A._whatsNewDiscord = "The invite is on your clipboard - paste it into your browser."
    else A._whatsNewDiscord = "Type this into your browser: " .. url:gsub("^https://", "") end
    return A._whatsNewDiscord
end

-- pure: the build this install is, from the BUILD line -> "888" | nil
function A.WhatsNewBuild(b) return tostring(b or ""):match("batch (%d+)") end

local C = {
    panel = { r = 3, g = 16, b = 28, a = 100 }, card = { r = 8, g = 24, b = 42, a = 100 }, blue = { r = 15, g = 82, b = 136, a = 100 },
    sel = { r = 26, g = 122, b = 194, a = 100 }, head = { r = 13, g = 63, b = 104, a = 100 }, strip = { r = 58, g = 42, b = 8, a = 100 },
    amber = { r = 255, g = 176, b = 84, a = 100 }, label = { r = 143, g = 182, b = 216, a = 100 }, value = { r = 226, g = 240, b = 253, a = 100 },
    accent = { r = 124, g = 200, b = 255, a = 100 }, green = { r = 70, g = 217, b = 92, a = 100 }, clear = { r = 0, g = 0, b = 0, a = 0 },
}
local COL = { amber = C.amber, green = C.green, label = C.label }

function A.WhatsNewDraw(frame, x, y, w, h)
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local Helper = rawget(_G, "Helper")
    local SX = Helper.scaleX
    local asc = K.ascii or function(t) return tostring(t) end
    local function act(fn) return function() local ok, e = pcall(fn); if not ok then log("action failed: " .. tostring(e)) end; hub.refresh() end end
    local function tbl(cols, props)
        props.tabOrder = K.nextTab()
        props.highlightMode = "off"
        props.backgroundID, props.backgroundColor = "solid", C.panel
        return frame:addTable(cols, props)
    end
    -- 892: releases newer than this install (from the player's last check) lead the list, their GitHub notes rearranged
    local notes = {}
    for _, r in ipairs(type(A._whatsNew.remote) == "table" and A._whatsNew.remote or {}) do notes[#notes + 1] = r end
    for _, n in ipairs(A.PATCH_NOTES or {}) do notes[#notes + 1] = n end
    local mine = A.AILIVE_VERSION
    local _, mineIdx = A.PatchEntry(mine, notes)
    local idx = A._whatsNewView and select(2, A.PatchEntry(A._whatsNewView, notes)) or mineIdx or 1   -- the view is kept by version
    if not idx or idx < 1 or idx > #notes then idx = mineIdx or 1 end
    local e = notes[idx]
    local function view(i) return function() A._whatsNewView = notes[i] and notes[i].ver or nil end end
    local st = A.WhatsNewStatus(A._whatsNew, mine, realNow())

    local gap = SX(12)
    local lw = math.floor((w - gap) * 0.64)
    local rw = w - gap - lw

    -- ================================================================ LEFT: the notes
    -- 890 (Ken: fix the gaps): three columns - a thin edge (the headliner's amber line), the icon, the words
    local lt = tbl(3, { x = x, y = y, width = lw, maxVisibleHeight = h })
    lt:setColWidthPercent(1, 1); lt:setColWidthPercent(2, 4)
    local function row(bg, joined) return lt:addRow(true, { bgColor = bg or C.clear, borderBelow = not joined }) end
    local function span(r, s, col, fs, bg)
        r[1]:setColSpan(3):createText(asc(s), { color = col or C.value, fontsize = fs or K.font(8), wordwrap = true, cellBGColor = bg })
    end
    local function pad(bg, fs) span(row(bg), " ", C.clear, fs or K.font(3), bg) end
    if not e then span(row(), "No release notes in this install.", C.label, K.font(9)); return end
    local viewingMine = (A.PatchCompare(e.ver, mine) == 0)
    -- the banner: one block (890, live 889: empty bars above and below, lines between its rows)
    span(row(C.blue, true), "   " .. (viewingMine and "YOU ARE FLYING" or (e.fromGitHub and "ON GITHUB - NOT INSTALLED YET" or "RELEASE NOTES")), e.fromGitHub and C.amber or C.label, K.font(7), C.blue)
    span(row(C.blue, true), "  AiLive " .. A.PatchShow(e.ver), C.value, K.font(15), C.blue)
    span(row(C.blue), "   " .. tostring(e.name or "") .. ((A.PatchDate(e.date) and (" - released " .. A.PatchDate(e.date))) or ""), C.accent, K.font(9), C.blue)
    -- a newer release on GitHub (only after the player's own check)
    if st.newer and viewingMine then
        span(row(C.strip), "   " .. st.line1 .. " - you are flying " .. A.PatchShow(mine) .. ". Get it from " .. tostring(A.AILIVE_RELEASES_URL) .. " or Nexus.",
            C.amber, K.font(8), C.strip)
        if notes[1] and notes[1].fromGitHub then   -- 892: read what is in it before installing
            local sr = row()
            sr[1]:setColSpan(3):createButton({ active = true, bgColor = C.strip, highlightColor = C.sel })
                :setText(asc("SEE WHAT'S IN " .. A.PatchShow(notes[1].ver)), { halign = "center", color = C.amber, fontsize = K.font(8) })
            sr[1].handlers.onClick = act(view(1))
        end
    end
    pad(nil, K.font(4))
    -- THE HEADLINER, with an amber edge
    if type(e.head) == "table" then
        local function hrow(s, col, fs)   -- 890 (live 889: a thick block): the edge is the 1% column, a thin amber line
            local r = row(C.card, true)
            r[1]:createText(" ", { cellBGColor = C.amber, fontsize = K.font(3) })
            r[2]:setColSpan(2):createText(asc(s), { color = col, fontsize = fs, wordwrap = true, cellBGColor = C.card })
        end
        hrow("THE HEADLINER", C.amber, K.font(7))
        hrow(e.head.title, C.value, K.font(12))
        hrow(e.head.line, C.label, K.font(8))
        hrow(" ", C.clear, K.font(3))
    end
    -- the groups: icon, a bold hook, one plain line
    local function icon(cell, key)
        local id = A.PATCH_ICON and A.PATCH_ICON[key]
        if id and not (A.CorpsIconValid and not A.CorpsIconValid(id)) then
            local s = math.floor(K.rowH(1) * 0.9)
            cell:createIcon(id, { width = s, height = s, color = C.accent })
        else
            cell:createText("-", { color = C.accent, fontsize = K.font(9), halign = "center" })
        end
    end
    for _, g in ipairs(type(e.groups) == "table" and e.groups or {}) do
        pad(nil, K.font(4))
        span(row(C.head), "  " .. tostring(g.title), C.label, K.font(7), C.head)
        for _, it in ipairs(type(g.items) == "table" and g.items or {}) do
            local r1 = row(nil, true)
            icon(r1[2], g.icon)
            r1[3]:createText(asc(it.hook), { color = C.value, fontsize = K.font(9), wordwrap = true })
            local r2 = row()
            r2[3]:createText(asc(it.line), { color = C.label, fontsize = K.font(8), wordwrap = true })
        end
    end
    -- built, not yet seen in play
    if type(e.fresh) == "table" and #e.fresh > 0 then
        pad(nil, K.font(4))
        span(row(C.head), "  FRESH IN THIS BUILD - tell us how they play on Discord", C.label, K.font(7), C.head)
        for _, f in ipairs(e.fresh) do
            local r = row()
            r[2]:createText("+", { color = C.accent, fontsize = K.font(9), halign = "center" })
            r[3]:createText(asc(f), { color = C.label, fontsize = K.font(8), wordwrap = true })
        end
    end
    -- every fix and speed-up, one line
    pad(nil, K.font(4))
    local fr = row()
    fr[2]:createText("*", { color = C.accent, fontsize = K.font(9), halign = "center" })
    fr[3]:createText(asc(A.PATCH_FIXES_LINE), { color = C.label, fontsize = K.font(8) })
    pad(nil, K.font(4))
    -- page through releases
    local nr = row()
    nr[1]:setColSpan(3)
    local older, newer = notes[idx + 1], notes[idx - 1]
    if older or newer then
        nr[1]:createButton({ active = true, bgColor = C.blue, highlightColor = C.sel })
            :setText(asc(older and ("< EARLIER VERSION - " .. A.PatchShow(older.ver)) or ("NEWER VERSION - " .. A.PatchShow(newer.ver) .. " >")), { halign = "center", color = C.value, fontsize = K.font(8) })
        nr[1].handlers.onClick = act(view(older and (idx + 1) or (idx - 1)))
        if older and newer then
            local nr2 = row()
            nr2[1]:setColSpan(3):createButton({ active = true, bgColor = C.card, highlightColor = C.sel })
                :setText(asc("NEWER VERSION - " .. A.PatchShow(newer.ver) .. " >"), { halign = "center", color = C.value, fontsize = K.font(8) })
            nr2[1].handlers.onClick = act(view(idx - 1))
        end
    end
    if hub.keepScroll then hub.keepScroll("whatsnew_notes", lt) end

    -- ================================================================ RIGHT: the comparison
    local rt = tbl(2, { x = x + lw + gap, y = y, width = rw, maxVisibleHeight = h })
    rt:setColWidthPercent(1, 62)
    local function rspan(s, col, fs, bg)
        local r = rt:addRow(true, { bgColor = bg or C.clear })
        r[1]:setColSpan(2):createText(asc(s), { color = col or C.value, fontsize = fs or K.font(8), wordwrap = true, cellBGColor = bg })
        return r
    end
    local mineE = A.PatchEntry(mine, notes)
    rspan("  YOUR VERSION", C.value, K.font(9), C.head)
    rspan("AiLive " .. A.PatchShow(mine), C.value, K.font(13), C.card)
    local rd = A.PatchDate(A.AILIVE_RELEASED) or (mineE and A.PatchDate(mineE.date))
    rspan((mineE and mineE.name and (mineE.name .. (rd and " - " or "")) or "") .. (rd and ("released " .. rd) or ""), C.accent, K.font(8), C.card)
    local bn = A.WhatsNewBuild(A.BUILD)
    if bn then rspan("Build " .. bn, C.label, K.font(7), C.card) end
    rspan(" ", C.clear, K.font(4))
    rspan("  NEWEST ON GITHUB", C.value, K.font(9), C.head)
    rspan(st.line1, COL[st.col1] or C.value, K.font(10), C.card)
    if st.line2 then rspan(st.line2, C.label, K.font(8), C.card) end
    if st.button then
        local r = rt:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(2):createButton({ active = (A._whatsNew.state ~= "asking"), bgColor = C.blue, highlightColor = C.sel })
            :setText(st.button, { halign = "center", color = C.value, fontsize = K.font(8) })
        r[1].handlers.onClick = act(function() A.WhatsNewCheck() end)
    end
    rspan("Checking reads GitHub's public list of AiLive releases. Nothing about you or your game is sent.", C.label, K.font(7))
    rspan(" ", C.clear, K.font(4))
    rspan("  ALL RELEASES", C.value, K.font(9), C.head)
    for i, n in ipairs(notes) do
        local on = (i == idx)
        local r = rt:addRow(true, { bgColor = C.clear })
        r[1]:createButton({ active = true, bgColor = on and C.sel or C.card, highlightColor = C.head })
            :setText(asc("  " .. A.PatchShow(n.ver) .. ((A.PatchCompare(n.ver, mine) == 0) and "  (yours)" or (n.fromGitHub and "  (new)" or ""))),
                { halign = "left", color = n.fromGitHub and C.amber or C.value, fontsize = K.font(8) })
        r[1].handlers.onClick = act(view(i))
        r[2]:createText(asc(A.PatchDate(n.date) or ""), { color = C.label, fontsize = K.font(7), halign = "right" })
    end
    -- 890 the community: the invite, and a button that opens it (or puts it on the clipboard)
    if A.DISCORD_INVITE then
        rspan(" ", C.clear, K.font(4))
        rspan("  COMMUNITY", C.value, K.font(9), C.head)
        rspan("Patch notes, bug reports and ideas - talk to the people who make AiLive.", C.label, K.font(8), C.card)
        rspan((tostring(A.DISCORD_INVITE):gsub("^https://", "")), C.accent, K.font(9), C.card)   -- one value, not gsub's two
        local r = rt:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(2):createButton({ active = true, bgColor = C.blue, highlightColor = C.sel })
            :setText("JOIN THE DISCORD", { halign = "center", color = C.value, fontsize = K.font(8) })
        r[1].handlers.onClick = act(function() A.WhatsNewDiscord() end)
        if A._whatsNewDiscord then rspan(A._whatsNewDiscord, C.green, K.font(7)) end
    end
    if hub.keepScroll then hub.keepScroll("whatsnew_side", rt) end
end

log("aic_whatsnew.lua loaded")
