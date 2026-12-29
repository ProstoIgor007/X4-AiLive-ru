-- aic_debug_boardui.lua - UI-26 the DEBUG board, drawn (the approved "AiLive UI - Every Screen" canvas, Debug board, step two).
-- aic_truth_ui.lua keeps the DEBUG tab and its list of pages; two of them are drawn here, each as ONE table of its own:
--   SYSTEMS HEALTH  "Is AiLive running, and is it doing what it says?" - the strip, four tiles (files started, event handlers,
--                   settings loaded, the model link), BUILD & CONNECTION, THE LAST THINGS THAT WENT WRONG, EVERY CHECK
--                   (aic_health.lua's rows) and RUN START CHECK
--   THINKING        what was asked of the service in the real hour, by category, against what each may ask, and the allowance
-- Every fact comes from aic_debug_board.lua (pure, debugboardgate). ASCII only in every literal (#422).

AI_Influence = AI_Influence or {}

local function log(m) if DebugError then DebugError("[AICHAT][DBGB] " .. tostring(m)) end end
local function realNow() local ok, t = pcall(function() return GetCurRealTime and GetCurRealTime() end); return (ok and tonumber(t)) or 0 end

local ui = AI_Influence._dbgbUI or { asked = nil }
AI_Influence._dbgbUI = ui

-- RUN START CHECK: aic_health.lua's own report, asked again now - written to the log and shown under the button. It never re-sends
-- the in-game message the first check sends (that is told once a session).
function AI_Influence.DebugRunStartCheck()
    local A = AI_Influence
    if not A.HealthReport then return nil end
    local H = A._health or {}
    local rows, missing = A.HealthReport(H, A.HEALTH_MODULES, A.JournalStatus and A.JournalStatus() or nil, realNow(), rawget(_G, "AIC_HTTP") ~= nil)
    local bad = 0
    for _, r in ipairs(rows or {}) do if r.st == "down" then bad = bad + 1 end end
    local words = ((#(missing or {}) == 0) and ("all " .. #(A.HEALTH_MODULES or {}) .. " files started") or (#missing .. " file(s) did not start"))
        .. ", " .. bad .. " check(s) down"
    ui.asked = { t = realNow(), words = words }
    log("START CHECK (asked from DEBUG): " .. words)
    return words
end

local function tone(TOK, st) return (st == "ok" and TOK.good) or (st == "down" and TOK.bad) or (st == "check" and TOK.npc) or TOK.value end

-- SYSTEMS HEALTH: one table, four columns
function AI_Influence.DebugHealthDraw(frame, x, y, w, h)
    local A = AI_Influence
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local TOK = K.TOK
    local asc = K.ascii or function(t) return tostring(t) end
    local H = A._health or {}
    local now = realNow()
    -- the settings page as SETTINGS draws it: how many rows, how many changed from the built value
    local set = { n = 0, changed = 0 }
    pcall(function()
        local items = hub.settingsItems(A, A.HubToggles and A.HubToggles() or nil)
        set.n = #items
        if A.SetBoardChanged then set.changed = #A.SetBoardChanged(items, A.TuneBase, hub.settingGroup) end
    end)
    local svc = (A.ServiceName and A.ServiceName()) or "Player2"
    local tiles, strip = A.DebugTiles(H, A.HEALTH_MODULES, set, svc, now)

    local t = frame:addTable(4, { tabOrder = K.nextTab(), x = x, y = y, width = w, maxVisibleHeight = h, backgroundID = "solid", backgroundColor = TOK.panel })
    t:setColWidthPercent(1, 25); t:setColWidthPercent(2, 25); t:setColWidthPercent(3, 25)
    local function head(text, right)
        local r = t:addRow(false, { bgColor = TOK.header })
        r[1]:setColSpan(right and 3 or 4):createText("  " .. asc(text), { color = TOK.heading, fontsize = K.font(11) })
        if right then r[4]:createText(asc(right), { color = TOK.label, halign = "right" }) end
    end
    local function wide(text, col)
        local r = t:addRow(false, {})
        r[1]:setColSpan(4):createText(asc(text), { color = col or TOK.label, wordwrap = true })
    end
    local function kv(k, v, col)
        local r = t:addRow(true, {})
        r[1]:createText(asc("  " .. k), { color = TOK.label })
        r[2]:setColSpan(3):createText(asc(v), { color = col or TOK.value, wordwrap = true })
    end

    head("SYSTEMS HEALTH", "since the last reload")
    wide("  Is AiLive running, and is it doing what it says?", TOK.heading)
    wide("  " .. A.DebugStripText(strip), (strip.failing > 0) and TOK.bad or TOK.accent)
    -- HEALTH-DIAG-1: what the evidence below adds up to, first (aic_diagnose.lua); nothing drawn when nothing looks wrong
    local diag = {}
    if A.HealthDiagnoseRows then pcall(function() diag = A.HealthDiagnoseRows() or {} end) end
    if #diag > 0 then
        head("WHAT IS PROBABLY WRONG")
        for _, d in ipairs(diag) do
            local r = t:addRow(true, {})
            r[1]:createText(asc("  " .. tostring(d[1])), { color = (d[1] == "POSSIBLE") and TOK.value or TOK.bad })
            r[2]:setColSpan(3):createText(asc(tostring(d[2])), { color = TOK.value, wordwrap = true })
        end
    end
    -- the four tiles: titles, figures, what they mean
    local r1, r2, r3 = t:addRow(false, {}), t:addRow(false, {}), t:addRow(false, {})
    for i, tl in ipairs(tiles) do
        r1[i]:createText(asc("  " .. tl.title), { color = TOK.label, fontsize = K.font(8) })
        r2[i]:createText(asc("  " .. tl.big), { color = tone(TOK, tl.st), fontsize = K.font(16) })
        r3[i]:createText(asc("  " .. tl.sub), { color = TOK.dim, wordwrap = true })
    end

    head("BUILD & CONNECTION")
    local st
    pcall(function() st = A.HubStatus and A.HubStatus() end)
    if A.MdBuildFill then st = A.MdBuildFill(st) end   -- live 264: the Systems build at load
    if st then
        kv("Interface build", hub.buildLabel and hub.buildLabel(st.lua) or tostring(st.lua))
        kv("Systems build", st.md or "not reported yet - open a channel once", st.md and TOK.value or TOK.dim)
        kv("Model service", tostring(st.provider or svc) .. (st.model and ("  /  " .. st.model) or ""))
    end
    local j
    pcall(function() j = A.JournalStatus and A.JournalStatus() end)
    if type(j) == "table" then
        kv("Backup journal", j.on and "writing" or ("off - " .. tostring(j.why or "not reported")), j.on and TOK.good or TOK.npc)
    end

    local wrong, total = A.DebugWrong(H, now, 6)
    head("THE LAST THINGS THAT WENT WRONG", (total > #wrong) and (#wrong .. " of " .. total) or nil)
    if #wrong == 0 then
        wide("  Nothing since the last reload: no handler failed, no area reported a failure, no saved record came back damaged and"
            .. " every call to the service was answered.", TOK.good)
    else
        for _, e in ipairs(wrong) do
            local r = t:addRow(true, {})
            r[1]:createText(asc("  " .. e.when), { color = TOK.label })
            r[2]:setColSpan(3):createText(asc(e.what), { color = TOK.bad, wordwrap = true })
        end
    end

    head("EVERY CHECK")
    if A.HealthRows then
        for _, l in ipairs(A.HealthRows()) do
            local r = t:addRow(true, {})
            r[1]:createText(asc("  " .. tostring(l[1])), { color = TOK.label })
            r[2]:setColSpan(3):createText(asc(l[2]), { color = (l[3] == "ok" and TOK.good) or (l[3] == "down" and TOK.bad) or TOK.value, wordwrap = true })
        end
    end
    local br = t:addRow(true, {})
    br[1]:createButton({ active = A.HealthReport ~= nil, bgColor = TOK.btn }):setText("RUN START CHECK", { halign = "center", color = TOK.value })
    br[1].handlers.onClick = function()
        local ok, e = pcall(A.DebugRunStartCheck)
        if not ok then log("RUN START CHECK failed: " .. tostring(e)) end
        hub.refresh()
    end
    br[2]:setColSpan(3):createText(asc(ui.asked and ("  Asked " .. A.DebugAgo(now, ui.asked.t) .. ": " .. ui.asked.words)
        or "  Checks again now what the start check checked when the game loaded."), { color = TOK.dim, wordwrap = true })
    -- COPY REPORT (the approved Debug board; live 203 proved the game's CopyToClipboard): this page as text for a bug report
    local cr = t:addRow(true, {})
    cr[1]:createButton({ active = A.DebugReportText ~= nil, bgColor = TOK.btn }):setText("COPY REPORT", { halign = "center", color = TOK.value })
    cr[1].handlers.onClick = function()
        local lines = A.DebugReportLines({ strip = A.DebugStripText(strip), lua = st and (hub.buildLabel and hub.buildLabel(st.lua) or st.lua),
            md = st and st.md, svc = st and (tostring(st.provider or svc) .. (st.model and (" / " .. st.model) or "")) or svc,
            wrong = wrong, rows = A.HealthRows and A.HealthRows() or {},
            diag = A.HealthDiagnoseRows and A.HealthDiagnoseRows() or nil })   -- HEALTH-DIAG-1
        local ok = pcall(function()
            local ffi = require("ffi")
            pcall(function() ffi.cdef[[ bool CopyToClipboard(const char*const text); ]] end)
            -- each line made safe for the game font on its own: the kit folds a line break into a space (live 208 pasted one line)
            local safe = {}
            for _, l in ipairs(lines) do safe[#safe + 1] = asc(l) end
            ffi.C.CopyToClipboard(table.concat(safe, "\r\n"))
        end)
        ui.copied = { t = realNow(), ok = ok }
        hub.refresh()
    end
    cr[2]:setColSpan(3):createText(asc(ui.copied and (ui.copied.ok and ("  Copied " .. A.DebugAgo(now, ui.copied.t) .. " - paste it into your report (Ctrl+V).")
        or "  Copy failed - the report is in the log after RUN START CHECK.") or "  This page as text, to paste into a bug report."),
        { color = (ui.copied and not ui.copied.ok) and TOK.bad or TOK.dim, wordwrap = true })
    if hub.keepScroll then hub.keepScroll("dbgb_health", t) end
end

-- THINKING: one table, six columns
function AI_Influence.DebugThinkingDraw(frame, x, y, w, h)
    local A = AI_Influence
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local TOK = K.TOK
    local asc = K.ascii or function(t) return tostring(t) end
    -- live 2026-11-08: a 7th column, THIS CAMPAIGN (Ken read the last real hour's zeros as "never fires")
    local t = frame:addTable(7, { tabOrder = K.nextTab(), x = x, y = y, width = w, maxVisibleHeight = h, backgroundID = "solid", backgroundColor = TOK.panel })
    t:setColWidthPercent(1, 22); t:setColWidthPercent(2, 10); t:setColWidthPercent(3, 15); t:setColWidthPercent(4, 13); t:setColWidthPercent(5, 10)
    t:setColWidthPercent(6, 10)
    local function wide(text, col, fs)
        local r = t:addRow(false, {})
        r[1]:setColSpan(7):createText(asc(text), { color = col or TOK.label, wordwrap = true, fontsize = fs })
    end
    local hr = t:addRow(false, { bgColor = TOK.header })
    hr[1]:setColSpan(7):createText("  THINKING - what AiLive asked the service in the last real hour, and this campaign", { color = TOK.heading, fontsize = K.font(11) })
    if not (A.LlmHour and A.LLM_CAT_ORDER) then
        wide("  The thinking meter is not running - it may still be loading.", TOK.dim)
        return
    end
    local sum
    pcall(function() sum = A.BudgetSummary and A.BudgetSummary() end)
    if sum then wide("  " .. sum, TOK.value) end
    local svc
    pcall(function() svc = A.LlmServiceState and A.LlmServiceState() end)
    if type(svc) == "table" and svc.exhausted then
        wide("  The service says the account is spent: the galaxy's own thinking waits; your conversations still try.", TOK.bad)
    elseif type(svc) == "table" and (tonumber(svc.pauseUntil) or 0) > realNow() then
        wide("  The service asked us to wait: the galaxy's own thinking resumes in " .. math.ceil((tonumber(svc.pauseUntil) or 0) - realNow()) .. " s.", TOK.npc)
    end
    local camp
    pcall(function() camp = A.LlmCampaign and A.LlmCampaign() end)
    local rows, tot = A.DebugThinkingRows(A.LlmHour(), A.LLM_CAT_ORDER, A.LLM_CAT, A.LlmRate, camp)
    local ch = t:addRow(false, { bgColor = TOK.header })
    local heads = { "  WHAT THINKS", "CALLS", "MAY USE / HOUR", "TOKENS", "HELD", "FAILED", "THIS CAMPAIGN" }
    for i, s in ipairs(heads) do ch[i]:createText(s, { color = TOK.heading }) end
    for _, r in ipairs(rows) do
        local rr = t:addRow(true, {})
        rr[1]:createText(asc("  " .. r.word), { color = TOK.label })
        rr[2]:createText(tostring(r.calls), { color = (r.calls > 0) and TOK.value or TOK.dim })
        rr[3]:createText(asc(r.may), { color = (r.may == "held") and TOK.bad or TOK.value })
        rr[4]:createText(A.DebugShort(r.tokens) .. (r.est and "~" or ""), { color = (r.tokens > 0) and TOK.value or TOK.dim })
        rr[5]:createText(tostring(r.held), { color = (r.held > 0) and TOK.npc or TOK.dim })
        rr[6]:createText(tostring(r.failed), { color = (r.failed > 0) and TOK.bad or TOK.dim })
        rr[7]:createText((r.camp == nil) and "-" or ((r.camp > 0) and tostring(r.camp) or "never"),
            { color = (r.camp == nil) and TOK.dim or ((r.camp > 0) and TOK.value or TOK.bad) })
    end
    local tr = t:addRow(false, { bgColor = TOK.header })
    tr[1]:createText("  ALL", { color = TOK.heading })
    tr[2]:createText(tostring(tot.calls), { color = TOK.heading })
    tr[3]:createText("", {})
    tr[4]:createText(A.DebugShort(tot.tokens), { color = TOK.heading })
    tr[5]:createText(tostring(tot.held), { color = TOK.heading })
    tr[6]:createText(tostring(tot.failed), { color = TOK.heading })
    tr[7]:createText((tot.camp == nil) and "-" or tostring(tot.camp), { color = TOK.heading })
    wide("  CALLS count the questions asked in the last real hour; MAY USE is how many each may ask in an hour of play (SETTINGS"
        .. " > OTHER > THINKING). A held call is asked again later - nothing is decided for it. ~ marks tokens the service did not"
        .. " report, estimated from the text. THIS CAMPAIGN counts every call since this save's meter began (the save keeps it);"
        .. " never means that kind of thinking has not run once in this campaign.", TOK.dim)
    if hub.keepScroll then hub.keepScroll("dbgb_think", t) end
end

-- FACTION PICTURES (Ken 2026-11-04, DEC-8): what each AI faction's own record holds - a debug view. One table, four columns.
function AI_Influence.DebugFacPicDraw(frame, x, y, w, h)
    local A = AI_Influence
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local TOK = K.TOK
    local asc = K.ascii or function(t) return tostring(t) end
    if A.TrackerRequest and not A._tracker and not A._trackerAsked then pcall(A.TrackerRequest) end
    local t = frame:addTable(4, { tabOrder = K.nextTab(), x = x, y = y, width = w, maxVisibleHeight = h, backgroundID = "solid", backgroundColor = TOK.panel })
    t:setColWidthPercent(1, 18); t:setColWidthPercent(2, 44); t:setColWidthPercent(3, 14)
    local hr = t:addRow(false, { bgColor = TOK.header })
    hr[1]:setColSpan(4):createText("  FACTION PICTURES - what each AI faction's own record holds (debug)", { color = TOK.heading, fontsize = K.font(11) })
    local nr = t:addRow(false, {})
    nr[1]:setColSpan(4):createText(asc("  The hostiles each realm's own sensors saw, what its spies brought back and how it learned it, and the harms on its"
        .. " record. Its own knowledge, not yours. SETTINGS > OTHER > INTERFACE can show this on the classic FLEET page instead."), { color = TOK.label, wordwrap = true })
    local rows = A.DebugFacPicLive and A.DebugFacPicLive() or {}
    local ch = t:addRow(false, { bgColor = TOK.header })
    for i, s in ipairs({ "  FACTION", "KNOWS", "WHERE", "SOURCE" }) do ch[i]:createText(s, { color = TOK.heading }) end
    if #rows == 0 then
        local r = t:addRow(false, {})
        r[1]:setColSpan(4):createText("  No realm has seen, learned or recorded anything since the last reload.", { color = TOK.dim })
    end
    for _, r in ipairs(rows) do
        local rr = t:addRow(true, {})
        rr[1]:createText(asc("  " .. r.name), { color = TOK.npc })
        rr[2]:createText(asc(r.knows), { color = TOK.value, wordwrap = true })
        rr[3]:createText(asc(r.where), { color = TOK.label })
        rr[4]:createText(asc(r.source), { color = (r.tone == "good") and TOK.good or TOK.dim, wordwrap = true })
    end
    if hub.keepScroll then hub.keepScroll("dbgb_facpics", t) end
end

log("aic_debug_boardui.lua loaded")
