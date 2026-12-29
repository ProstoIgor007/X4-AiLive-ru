-- aic_account.lua - #893 SPEC-893 part A: YOUR ACCOUNT, a sub-view of the POWER tab (POWER > YOUR ACCOUNT; Notion
-- 4064618ed15b81daaaadd175159aacc2). Read only: every credit AiLive moved on the player's account, from the #784 ledger
-- (Money_log: the engine's own delta, its cause and counterparty), with nothing dropped - rows past the live cap are in the
-- archive (aic_ledger.lua), read here on demand.
--
--   the balance        MD's own player.money, read when the page opens (md/aic_account.xml Acct_read) and once a game hour
--   the last 24 h      AiLive in, AiLive out, and "Everything else": the balance's change less AiLive's own rows
--   BY CAUSE           Contracts, Tribute and supply, Deals, People, Your orders, Other - over 24 h and 7 days; an unknown
--                      cause is Other and still shown
--   STATEMENT          [ALL] [IN] [OUT], 40 rows a page, [NEWER] [OLDER] - OLDER reads the archive, chunk by chunk; the
--                      folded totals close it
--   LOSSES             what AiLive's records mark as lost (none are written yet: the allowance and receipt slices add them)
--
-- Times are relative ("12 min ago", "7 h ago") - never "day N". ASCII only (#422). Tables: the hub's 2 + the sub-view strip +
-- 3 = 6 of X4's 21; at most 6 columns and ~45 rows in any one.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][ACCOUNT] " .. tostring(m)) end end

A.ACCT = { PER = 40, SNAP_KEEP = 168, ASK_S = 10, DAY = 86400, WEEK = 604800, LOSSES = 12 }
A._acct = A._acct or { view = "OVERVIEW", filter = "ALL", page = 1, snaps = {}, asked = -1000 }
local S = A._acct
local TOKEN = "aic_acct_snap"

-- ---------------------------------------------------------------- the balance readings (A2a)
local function saveSnaps()
    if not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    c.v, c.s = 1, {}
    for i, s in ipairs(S.snaps) do c.s[i] = string.format("%.0f|%.2f", s.t, s.m) end
    A.StoreCard(TOKEN, c)
end
-- pure: one MD reading "t=<game s>|m=<Cr>[|now=1]"
function A.AcctSnapParse(param)
    local q = {}
    for k, v in tostring(param or ""):gmatch("([%w_]+)=([^|]*)") do q[k] = v end
    local t, m = tonumber(q.t), tonumber(q.m)
    if not (t and m) then return nil end
    return { t = math.floor(t), m = math.floor(m*100+0.5)/100, now = (q.now == "1") }
end
-- pure: an hourly reading is always kept; one asked for by the page only when the last kept is an hour old. Keeps `keep`.
-- Returns the list and whether it changed. (A reading moves no money: the oldest past 168 leave with nothing lost.)
function A.AcctSnapAdd(list, s, keep)
    local last, changed = list[#list], false
    if s and ((not s.now) or (not last) or (s.t - last.t >= 3600)) then
        if not (last and last.t == s.t) then list[#list + 1] = { t = s.t, m = s.m }; changed = true end
    end
    while #list > (keep or A.ACCT.SNAP_KEEP) do table.remove(list, 1); changed = true end
    return list, changed
end
function A.AcctHydrate()
    if S.hydrated or not A.LoadCard then return end
    S.hydrated = true
    A.LoadCard(TOKEN, function(card)
        local mine = S.snaps
        S.snaps = {}
        if type(card) == "table" and type(card.s) == "table" then
            for _, x in ipairs(card.s) do
                local t, m = tostring(x):match("^(%-?%d+)|(%-?%d+)$")
                if t then S.snaps[#S.snaps + 1] = { t = tonumber(t), m = tonumber(m) } end
            end
        end
        for _, x in ipairs(mine) do S.snaps[#S.snaps + 1] = x end   -- readings from before the read stay
        table.sort(S.snaps, function(p, q) return p.t < q.t end)
        while #S.snaps > A.ACCT.SNAP_KEEP do table.remove(S.snaps, 1) end
        log("balance readings restored: " .. #S.snaps)
    end)
end

local function hubOnAccount()
    local hub = rawget(_G, "AIC_Hub_Menu")
    return (hub and hub.active and hub.tab == "POWER" and (S.view == "ACCOUNT" or S.view == "REQUESTS")) and hub or nil
end
function A.AcctOnRow()
    local hub = hubOnAccount()
    if hub and hub.refresh then pcall(hub.refresh) end
end
if RegisterEvent then
    RegisterEvent("AIChat.acct_snap", function(_, param)
        local s = A.AcctSnapParse(param)
        if not s then return end
        if not S.hydrated then A.AcctHydrate() end
        S.bal, S.balT = s.m, s.t
        local _, changed = A.AcctSnapAdd(S.snaps, s, A.ACCT.SNAP_KEEP)
        if changed then saveSnaps() end
        local hub = hubOnAccount()
        if hub and hub.refresh then pcall(hub.refresh) end
    end)
end

-- ---------------------------------------------------------------- the page, as facts (pure)
local function rowT(r) return (A.LedgerRowT and A.LedgerRowT(r)) or tonumber(r.t) or ((tonumber(r.day) or 0) * 3600) end
local function credits(n)
    n = tonumber(n) or 0
    if A.LedgerCredits then return n==0 and "0 Cr" or A.LedgerCredits(n) end
    local whole,tail=string.format(math.abs(n)%1==0 and "%.0f" or "%.2f",math.abs(n)):match("^(%d+)(.*)$")
    local s = whole:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "") .. tail
    return ((n < 0) and "-" or ((n > 0) and "+" or "")) .. s .. " Cr"
end
A.AcctCredits = credits
local function plain(n)
    n = math.floor(tonumber(n) or 0)
    local s = string.format("%.0f", math.abs(n)):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return ((n < 0) and "-" or "") .. s .. " Cr"
end
local function causes() return A.LEDGER_CAUSES or { { k = "other", title = "Other" } } end
local function causeOf(r) return (A.LedgerCause and A.LedgerCause(r.why, r.tag)) or "other" end
local function titleOf(k) return (A.LedgerCauseTitle and A.LedgerCauseTitle(k)) or "Other" end
local function sums(rows, into)
    if A.LedgerSums then return A.LedgerSums(rows, into) end
    return into or {}
end
local function addSums(a, b) if A.LedgerSumsAdd then return A.LedgerSumsAdd(a, b) end; return a end
local function isLoss(r)
    return tostring(r.what or ""):lower():sub(1, 4) == "lost" or tostring(r.tag or ""):sub(1, 5) == "lost:"
end
function A.AcctDetail(r)
    local d = tonumber(r.d) or 0
    local s = tostring(r.why or "") .. ((tonumber(r.ik) or 0)>0 and "; goods valuation, no credits moved" or "")
    if r.what and r.what ~= "" then s = s .. " - " .. tostring(r.what) end
    -- 605: a trade reads by its goods (aic_ledger.lua LedgerWhoWord); the ship's code without brackets inside brackets
    if (r.who or "") ~= "" then s = s .. ((A.LedgerWhoWord and A.LedgerWhoWord(r)) or ((d < 0) and ", to " or ", from ")) .. tostring(r.who) end
    if r.by and r.by ~= "" then s = s .. " (by " .. (tostring(r.by):gsub("%s*%((%u%u%u%-%d%d%d)%)$", " %1")) .. ")" end
    return s
end

-- st = { live, open, chunks, cache, fold, now, bal, balT, snaps, filter = "ALL"|"IN"|"OUT", page, per }
-- -> { bal, balAgo, dayIn, dayOut, other, otherSince, otherFull, causes = { { k, title, d24, d7 } }, partial, need = { k },
--      rows = { { ago, d, amt, cause, detail } }, page, pages, shown, more, nextK, fold, losses = { text } }
function A.AcctView(st)
    st = st or {}
    local now = tonumber(st.now) or 0
    local live, open, chunks, cache, fold = st.live or {}, st.open or {}, st.chunks or {}, st.cache or {}, st.fold
    local v = { need = {}, causes = {}, rows = {}, losses = {}, partial = false }
    local needSeen = {}
    local function need(k) if not needSeen[k] then needSeen[k] = true; v.need[#v.need + 1] = k end end
    -- the sums of every row with since < t <= upto; a sealed chunk wholly inside counts by its exact sums, one that straddles
    -- the edge by its rows (read on demand: until they land the window is marked partial)
    -- (partial: a chunk it needs is still being read; unsplit: part of the span survives only as totals, which cannot be split)
    local function win(since, upto)
        local s, partial, unsplit = {}, false, false
        local function addRows(rows)
            for _, r in ipairs(rows) do
                local t = rowT(r)
                if t > since and (not upto or t <= upto) then sums({ r }, s) end
            end
        end
        addRows(live); addRows(open)
        for i = #chunks, 1, -1 do
            local e = chunks[i]
            if (tonumber(e.b) or 0) <= since then break end
            if (tonumber(e.a) or 0) > since and (not upto or (tonumber(e.b) or 0) <= upto) then addSums(s, e.s)
            elseif cache[e.k] then
                if #cache[e.k] > 0 or (tonumber(e.n) or 0) == 0 then addRows(cache[e.k]) else unsplit = true end
            else partial = true; need(e.k) end
        end
        if fold and (tonumber(fold.b) or 0) > since then
            if (tonumber(fold.a) or 0) > since and (not upto or (tonumber(fold.b) or 0) <= upto) then addSums(s, fold.s) else unsplit = true end
        end
        return s, partial, unsplit
    end
    local s24, p24, u24 = win(now - A.ACCT.DAY)
    local s7, p7, u7 = win(now - A.ACCT.WEEK)
    v.partial, v.unsplit = p24 or p7, u24 or u7
    v.dayIn, v.dayOut = 0, 0
    v.ik24,v.ik7=0,0
    for _,e in pairs(s24)do v.ik24=v.ik24+(tonumber(e.ik) or 0) end
    for _,e in pairs(s7)do v.ik7=v.ik7+(tonumber(e.ik) or 0) end
    for _, e in pairs(s24) do v.dayIn, v.dayOut = v.dayIn + e.i, v.dayOut + e.o end
    for _, c in ipairs(causes()) do
        local a, b = s24[c.k], s7[c.k]
        v.causes[#v.causes + 1] = { k = c.k, title = c.title, d24 = a and (a.i - a.o) or 0, d7 = b and (b.i - b.o) or 0,
                                    n24 = a and a.n or 0, n7 = b and b.n or 0 }
    end
    -- the balance, and everything else: its change since the reading a day before, less what AiLive's rows moved
    v.bal = tonumber(st.bal)
    if v.bal and st.balT then
        v.balAgo = (A.LedgerAgo and A.LedgerAgo({ t = st.balT }, now)) or ""
        local snaps, base = st.snaps or {}, nil
        for i = #snaps, 1, -1 do if snaps[i].t <= st.balT - A.ACCT.DAY then base = snaps[i]; break end end
        if not base then for i = 1, #snaps do if snaps[i].t < st.balT then base = snaps[i]; break end end end
        if base then
            local s, partial, unsplit = win(base.t, st.balT)
            local net = 0
            for _, e in pairs(s) do net = net + e.i - e.o end
            v.other = (v.bal - base.m) - net
            v.otherSince = base.t
            v.otherFull = math.abs((st.balT - A.ACCT.DAY) - base.t) <= 1800
            -- #893 review: "reading" only while a chunk is being read; a span kept only as totals never resolves, and says so
            v.otherPartial, v.otherUnsplit = partial, unsplit
        end
    end
    -- the statement, newest first: the live rows, the open chunk, then each sealed chunk read so far
    local list, more, nextK = {}, false, nil
    local function addRev(rows) for i = #rows, 1, -1 do list[#list + 1] = rows[i] end end
    addRev(live); addRev(open)
    for i = #chunks, 1, -1 do
        local e = chunks[i]
        local rows = cache[e.k]
        if not rows then more, nextK = true, e.k; break end
        if #rows == 0 and (tonumber(e.n) or 0) > 0 then
            list[#list + 1] = { summary = true, n = e.n, s = e.s, t = e.b }   -- its rows could not be read: its exact totals stand
        else addRev(rows) end
    end
    local f = tostring(st.filter or "ALL")
    local shown = {}
    for _, r in ipairs(list) do
        local d = tonumber(r.d) or 0
        if r.summary or ((d ~= 0 or (tonumber(r.ik) or 0)>0) and (f == "ALL" or (f == "IN" and (d > 0 or (tonumber(r.ik) or 0)>0)) or (f == "OUT" and d < 0))) then shown[#shown + 1] = r end
    end
    local per = math.max(1, tonumber(st.per) or A.ACCT.PER)
    v.shown, v.pages = #shown, math.max(1, math.ceil(#shown / per))
    v.page = math.max(1, math.min(v.pages, math.floor(tonumber(st.page) or 1)))
    for i = (v.page - 1) * per + 1, math.min(#shown, v.page * per) do
        local r = shown[i]
        if r.summary then
            local ti, to = 0, 0
            for _, e in pairs(r.s or {}) do ti, to = ti + e.i, to + e.o end
            v.rows[#v.rows + 1] = { ago = "", d = ti - to, amt = credits(ti - to), cause = "Archive",
                                    detail = r.n .. " older entries kept as totals: in " .. plain(ti) .. ", out " .. plain(to) .. (function()local n=0;for _,e in pairs(r.s or {})do n=n+(tonumber(e.ik) or 0)end;return n>0 and ("; goods in kind worth "..plain(n)) or "" end)() }
        else
            v.rows[#v.rows + 1] = { ago = (A.LedgerAgo and A.LedgerAgo(r, now)) or "", d = tonumber(r.d) or 0, amt = (tonumber(r.ik) or 0)>0 and ("IN KIND "..plain(r.ik)) or credits(r.d),
                                    cause = titleOf(causeOf(r)), detail = A.AcctDetail(r) }
        end
    end
    v.more, v.nextK = more, nextK
    if fold and not more then
        local ti, to = 0, 0
        for _, e in pairs(fold.s or {}) do ti, to = ti + e.i, to + e.o end
        v.fold = { n = fold.n, i = ti, o = to, a = fold.a, b = fold.b }
    end
    -- losses AiLive's records mark (newest first)
    for _, r in ipairs(list) do
        if not r.summary and isLoss(r) and #v.losses < A.ACCT.LOSSES then
            local ago = (A.LedgerAgo and A.LedgerAgo(r, now)) or ""
            v.losses[#v.losses + 1] = credits(r.d) .. ": " .. A.AcctDetail(r) .. ((ago ~= "") and (" (" .. ago .. ")") or "")
        end
    end
    return v
end

-- ---------------------------------------------------------------- the page, drawn
local function realNow()
    local ok, t = pcall(function() return GetCurRealTime and GetCurRealTime() end)
    if ok and tonumber(t) then return tonumber(t) end
    return (A.LedgerNow and A.LedgerNow()) or 0
end
function A.AcctState()
    local arc = (A.LedgerArchive and A.LedgerArchive()) or {}
    return { view = S.view, live = (A._ledger and A._ledger.rows) or {}, open = arc.open or {}, chunks = arc.ch or {}, cache = arc.cache or {},
             fold = arc.fold, now = (A.LedgerNow and A.LedgerNow()) or 0, bal = S.bal, balT = S.balT, snaps = S.snaps,
             filter = S.filter, page = S.want or S.page, per = A.ACCT.PER }
end

function A.AcctDraw(frame, x, y, w, h)
    local hub = rawget(_G, "AIC_Hub_Menu")
    local K = hub.kit
    local TOK, Helper = K.TOK, rawget(_G, "Helper")
    local rt = realNow()
    if rt - (tonumber(S.asked) or -1000) > A.ACCT.ASK_S then
        S.asked = rt
        pcall(function() AddUITriggeredEvent("ai_influence", "acct_read") end)   -- GEMINI UI-EVENT-2ARG-1 (#200): read only: MD answers with the balance
    end
    if A.LedgerHydrate then pcall(A.LedgerHydrate) end
    if A.LedgerArcHydrate then pcall(A.LedgerArcHydrate) end
    if not S.hydrated then pcall(A.AcctHydrate) end
    local V = A.AcctView(A.AcctState())
    local arcL = ((A.LedgerArchive and A.LedgerArchive()) or {}).loading or {}
    if S.want and (V.page >= S.want or not (V.more and V.nextK and arcL[V.nextK])) then S.want = nil end   -- arrived, or nothing in flight
    S.page = V.page
    for _, k in ipairs(V.need) do if A.LedgerChunkRows then A.LedgerChunkRows(k, function() if hub.refresh then hub.refresh() end end) end end

    local gap = Helper.scaleX(16)
    local lw = math.floor((w - gap) * 0.36)
    local rw = w - lw - gap
    local rx = x + lw + gap
    local function A_(s) return K.ascii(s) end

    -- LEFT: the balance, the day, by cause, losses
    local L = frame:addTable(3, { tabOrder = K.nextTab(), x = x, y = y, width = lw, maxVisibleHeight = h, highlightMode = "off",
                                  backgroundID = "solid", backgroundColor = TOK.panel })
    L:setColWidthPercent(1, 46)
    L:setColWidthPercent(2, 27)
    local function head(t)
        local r = L:addRow(false, { bgColor = TOK.header })
        r[1]:setColSpan(3):createText("  " .. A_(string.upper(t)), { color = TOK.heading, fontsize = K.font(12) })
    end
    local function sub(t)
        local r = L:addRow(false, {})
        r[1]:setColSpan(3):createText(A_(string.upper(t)), { color = TOK.label, fontsize = K.font(10) })
    end
    local function kv(label, value, col)
        local r = L:addRow(false, {})
        r[1]:createText(A_(label), { color = TOK.label })
        r[2]:setColSpan(2):createText(A_(value), { color = col or TOK.value, halign = "right" })
    end
    local function line(t, col)
        local r = L:addRow(false, {})
        r[1]:setColSpan(3):createText(A_(t), { color = col or TOK.dim, wordwrap = true })
    end
    local function tone(n) n = tonumber(n) or 0; return (n > 0) and TOK.good or ((n < 0) and TOK.bad or TOK.value) end
    head("Your account")
    if V.bal then kv("Balance", plain(V.bal)) else kv("Balance", "Reading...", TOK.dim) end
    sub("Last 24 hours")
    kv("Your dealings paid in", credits(V.dayIn), (V.dayIn > 0) and TOK.good or TOK.value)     -- 605: was "AiLive paid in"
    kv("Your dealings paid out", credits(-V.dayOut), (V.dayOut > 0) and TOK.bad or TOK.value)
    if V.other then
        local since = V.otherFull and "Everything else" or ("Everything else, since " .. ((A.LedgerAgo and A.LedgerAgo({ t = V.otherSince }, A.AcctState().now)) or "then"))
        kv(since, credits(V.other) .. (V.otherPartial and " (reading)" or (V.otherUnsplit and " (part in archive totals)" or "")), tone(V.other))
    else
        kv("Everything else", "No reading yet", TOK.dim)
    end
    local hr = L:addRow(false, { bgColor = TOK.header })
    hr[1]:createText("  BY CAUSE", { color = TOK.heading, fontsize = K.font(12) })
    hr[2]:createText("24 H", { color = TOK.heading, fontsize = K.font(10), halign = "right" })
    hr[3]:createText("7 DAYS", { color = TOK.heading, fontsize = K.font(10), halign = "right" })
    for _, c in ipairs(V.causes) do
        local r = L:addRow(false, {})
        r[1]:createText(A_(c.title), { color = TOK.label })
        r[2]:createText(A_((c.n24 > 0) and credits(c.d24) or "-"), { color = tone(c.d24), halign = "right" })
        r[3]:createText(A_((c.n7 > 0) and credits(c.d7) or "-"), { color = tone(c.d7), halign = "right" })
    end
    if (V.ik24 or 0)>0 or (V.ik7 or 0)>0 then line("Goods received in kind: worth "..plain(V.ik24).." in 24 h; "..plain(V.ik7).." in 7 days. These values are separate from cash.") end
    if V.partial then line("Reading older records...") end
    if V.unsplit then line("Some entries in this span survive only as archive totals, and are not counted above.") end
    head("Losses")
    if #V.losses == 0 then line("Nothing lost on record.") end
    for _, t in ipairs(V.losses) do line(t, TOK.bad) end
    local onOrder = A.AcctOnOrderLines()
    if #onOrder > 0 then head("On order"); for _, t in ipairs(onOrder) do line(t) end end
    if hub.keepScroll then hub.keepScroll("acct_left", L) end

    -- RIGHT: the statement's controls, then the statement
    local bh = Helper.scaleY(tonumber(Helper.standardButtonHeight) or 33)
    local C = frame:addTable(6, { tabOrder = K.nextTab(), x = rx, y = y, width = rw, highlightMode = "off" })
    C:setColWidthPercent(1, 11); C:setColWidthPercent(2, 11); C:setColWidthPercent(3, 11)
    C:setColWidthPercent(4, 37); C:setColWidthPercent(5, 15)
    local cr = C:addRow(true, {})
    for i, f in ipairs({ "ALL", "IN", "OUT" }) do
        local on = (S.filter == f)
        cr[i]:createButton({ active = true, bgColor = on and TOK.sel or TOK.btn }):setText(f, { halign = "center", color = TOK.value })
        cr[i].handlers.onClick = function() S.filter, S.page, S.want = f, 1, nil; hub.refresh() end
    end
    cr[4]:createText(A_("Page " .. V.page .. " of " .. V.pages .. (V.more and "+" or "") .. " - " .. V.shown .. " entr" .. ((V.shown == 1) and "y" or "ies")),
                     { color = TOK.label, halign = "center" })
    cr[5]:createButton({ active = V.page > 1 }):setText("NEWER", { halign = "center" })
    cr[5].handlers.onClick = function() if V.page > 1 then S.page = V.page - 1 end; hub.refresh() end
    cr[6]:createButton({ active = (V.page < V.pages) or V.more }):setText("OLDER", { halign = "center" })
    cr[6].handlers.onClick = function()
        if V.page < V.pages then S.page = V.page + 1
        elseif V.more and V.nextK and A.LedgerChunkRows then
            S.want = V.page + 1   -- the next page once the older chunk is read
            A.LedgerChunkRows(V.nextK, function() if hub.refresh then hub.refresh() end end)
        end
        hub.refresh()
    end
    local sy = y + bh + Helper.scaleY(8)
    local R = frame:addTable(4, { tabOrder = K.nextTab(), x = rx, y = sy, width = rw, maxVisibleHeight = math.max(Helper.scaleY(60), h - (sy - y)),
                                  highlightMode = "off", backgroundID = "solid", backgroundColor = TOK.panel })
    R:setColWidthPercent(1, 13); R:setColWidthPercent(2, 19); R:setColWidthPercent(3, 17)
    local th = R:addRow(false, { bgColor = TOK.header })
    th[1]:createText("  WHEN", { color = TOK.heading, fontsize = K.font(10) })
    th[2]:createText("AMOUNT", { color = TOK.heading, fontsize = K.font(10), halign = "right" })
    th[3]:createText("CAUSE", { color = TOK.heading, fontsize = K.font(10) })
    th[4]:createText("STATEMENT" .. ((S.filter ~= "ALL") and (" - " .. S.filter .. " ONLY") or ""), { color = TOK.heading, fontsize = K.font(10) })
    for _, row in ipairs(V.rows) do
        local r = R:addRow(false, {})
        r[1]:createText("  " .. A_(row.ago), { color = TOK.dim })
        r[2]:createText(A_(row.amt), { color = tone(row.d), halign = "right" })
        r[3]:createText(A_(row.cause), { color = TOK.label })
        r[4]:createText(A_(row.detail), { color = TOK.value, wordwrap = true })
    end
    local function foot(t, col)
        local r = R:addRow(false, {})
        r[1]:setColSpan(4):createText("  " .. A_(t), { color = col or TOK.dim, wordwrap = true })
    end
    if #V.rows == 0 and not V.more then foot("No entries on record.") end
    if V.more and V.page >= V.pages then
        foot((S.want and "Reading older records..." ) or "Older entries are in the archive - OLDER reads them.")
    elseif V.fold and V.page >= V.pages then
        foot("Before these: " .. V.fold.n .. " older entries folded into exact totals - in " .. plain(V.fold.i) .. ", out " .. plain(V.fold.o) .. ".")
    end
    if hub.keepScroll then hub.keepScroll("acct_stmt_" .. tostring(S.filter) .. "_" .. tostring(V.page), R) end
end

-- the sub-view strip at the top of POWER: OVERVIEW | YOUR ACCOUNT. Returns the height it took, and whether it drew the page.
function A.AcctStrip(frame, x, y, w, h)
    local hub = rawget(_G, "AIC_Hub_Menu")
    if not (hub and hub.kit) then return 0, false end
    local K = hub.kit
    local TOK, Helper = K.TOK, rawget(_G, "Helper")
    -- UI-CANVAS-13..16 (Ken approved 2026-11-08): the further POWER views join the strip when their file registers one
    -- (A.ACCT_VIEWS[id] = { label, order, draw }) - SWORN TO YOU first (aic_sworn_boardui.lua)
    local views = { { "OVERVIEW", "OVERVIEW" }, { "ACCOUNT", "YOUR ACCOUNT" }, { "REQUESTS", "REQUESTS" } }
    local more = {}
    for id, xv in pairs(A.ACCT_VIEWS or {}) do
        -- UI-CANVAS-18: a view may hide itself (POWER > ACCORDS while "Accords" is OFF); a hidden view that was open falls back
        local hid = type(xv) == "table" and type(xv.hidden) == "function" and xv.hidden() == true
        if hid and S.view == id then S.view = "OVERVIEW" end
        if type(xv) == "table" and type(xv.draw) == "function" and not hid then more[#more + 1] = { id, tostring(xv.label or id), tonumber(xv.order) or 99 } end
    end
    -- live 679: two views of equal order (PRESSURE, ACCORDS) swapped places between loads - ties go by label
    table.sort(more, function(a, b) if a[3] ~= b[3] then return a[3] < b[3] end return a[2] < b[2] end)
    for _, m in ipairs(more) do views[#views + 1] = { m[1], m[2] } end
    local t = frame:addTable(#views, { tabOrder = K.nextTab(), x = x, y = y, width = math.min(w, Helper.scaleX(233 * #views)), highlightMode = "off" })
    for i = 1, #views - 1 do t:setColWidthPercent(i, math.floor(100 / #views)) end
    local r = t:addRow(true, {})
    for i, v in ipairs(views) do
        local on = (S.view == v[1])
        r[i]:createButton({ active = v[1] ~= "REQUESTS" or type(A.UpkeepDraw) == "function", bgColor = on and TOK.sel or TOK.btn }):setText(v[2], { halign = "center", color = TOK.value })
        r[i].handlers.onClick = function() S.view, S.page, S.want = v[1], 1, nil; hub.refresh() end
    end
    local dy = Helper.scaleY(tonumber(Helper.standardButtonHeight) or 33) + Helper.scaleY(10)
    local xv = A.ACCT_VIEWS and A.ACCT_VIEWS[S.view]
    if type(xv) == "table" and type(xv.draw) == "function" then
        local ok, err = pcall(xv.draw, frame, x, y + dy, w, h - dy)
        if not ok then
            log(tostring(S.view) .. " page FAILED: " .. tostring(err))
            if K.note then K.note(frame, x, y + dy, w, "This page failed to draw: " .. tostring(err), TOK.bad) end
        end
        return dy, true
    end
    if S.view ~= "ACCOUNT" and S.view ~= "REQUESTS" then return dy, false end
    -- UI-CANVAS-15 (Ken approved 2026-11-08): YOUR ACCOUNT has two pages, STATEMENT and WHAT YOU OWE (aic_owe_boardui.lua)
    if S.view == "ACCOUNT" and type(A.OweDraw) == "function" then
        local st = frame:addTable(2, { tabOrder = K.nextTab(), x = x, y = y + dy, width = math.min(w, Helper.scaleX(420)), highlightMode = "off" })
        local sr = st:addRow(true, {})
        for i, v in ipairs({ { "STATEMENT", "STATEMENT" }, { "OWE", "WHAT YOU OWE" } }) do
            local on = ((S.sub or "STATEMENT") == v[1])
            sr[i]:createButton({ bgColor = on and TOK.sel or TOK.btn }):setText(v[2], { halign = "center", color = TOK.value })
            sr[i].handlers.onClick = function() S.sub = v[1]; hub.refresh() end
        end
        dy = dy + Helper.scaleY(tonumber(Helper.standardButtonHeight) or 33) + Helper.scaleY(8)
        if S.sub == "OWE" then
            local ok, err = pcall(A.OweDraw, frame, x, y + dy, w, h - dy)
            if not ok then
                log("WHAT YOU OWE page FAILED: " .. tostring(err))
                if K.note then K.note(frame, x, y + dy, w, "This page failed to draw: " .. tostring(err), TOK.bad) end
            end
            return dy, true
        end
    end
    local draw = S.view == "REQUESTS" and A.UpkeepDraw or A.AcctDraw
    if type(draw) ~= "function" then
        if K.note then K.note(frame, x, y + dy, w, "The requests page is unavailable.", TOK.bad) end
        return dy, true
    end
    local ok, err = pcall(draw, frame, x, y + dy, w, h - dy)
    if not ok then
        log("ACCOUNT page FAILED: " .. tostring(err))
        if K.note then K.note(frame, x, y + dy, w, "This page failed to draw: " .. tostring(err), TOK.bad) end
    end
    return dy, true
end

-- #893 A2b: attribute completed native transactions to accepted player orders. Read only.
A.ACCT.RCPT, A.ACCT.RCPT_H = true, 4
A._acctRcpt = A._acctRcpt or { rows = {}, pending = {}, seq = 0, last = -1000 }
local R = A._acctRcpt
local RCPT_TOKEN = "aic_acct_rcpt"
-- CODEX A2b: these accepted actions preserve the native queue (aic_opord_execution $svPre).
-- A refused order or a name/formation/mandate change does not end a running commanded trade.
local RCPT_KEEP_QUEUE = { delegate=true, relieve=true, form_up=true, wing=true, formation=true,
    disband=true, release=true, dismiss=true, rename=true, callsign=true, adjust=true, withdraw=true }
local okffi, ffi = pcall(require, "ffi")
local EC = okffi and ffi.C or nil
local function decl(s) if okffi then pcall(ffi.cdef, s) end end
decl("typedef uint64_t UniverseID;")
decl([[typedef struct { double time; int64_t money; int64_t entryid; const char* eventtype; const char* eventtypename;
    UniverseID partnerid; const char* partnername; const char* partneridcode; int64_t tradeentryid;
    const char* tradeeventtype; const char* tradeeventtypename; UniverseID buyerid; UniverseID sellerid;
    const char* ware; uint32_t amount; int64_t price; bool complete; } TransactionLogEntry;]])
decl("uint32_t GetNumTransactionLog(UniverseID componentid, double starttime, double endtime);")
decl("uint32_t GetTransactionLog(TransactionLogEntry* result, uint32_t resultlen, UniverseID componentid, double starttime, double endtime);")
decl("UniverseID GetPlayerID(void);")
decl("const char* GetObjectIDCode(UniverseID componentid);")
local function txt(p) return (p == nil) and "" or ffi.string(p) end
local function idc(id) return (id == 0) and "" or txt(EC.GetObjectIDCode(id)) end
-- A native order wrapper is a player-account transfer; its linked trade must be complete.
local function rcptSideName(id)
    if id == 0 or not (GetComponentData and ConvertStringTo64Bit) then return "" end
    local ok, name = pcall(function() return GetComponentData(ConvertStringTo64Bit(tostring(id)), "name") end)
    return (ok and name) and tostring(name) or ""
end
local function rcptShipLabel(x)
    local name, code = tostring(x.name or x.ship), tostring(x.ship or "")
    if name == code or code == "" or name:find(code, 1, true) then return name end
    return name .. " (" .. code .. ")"
end
local function rcptClose(i, why)
    local x = table.remove(R.rows, i)
    log("RCPT close #" .. x.k .. " " .. x.ship .. " " .. x.leg .. ": " .. x.got .. " units recorded - " .. why)
end
local function rcptCard()
    local c = A.NewCard()
    c.v, c.seq, c.r = 1, R.seq, {}
    local function field(v) return tostring(v or ""):gsub("[|\r\n]", " ") end
    for _, x in ipairs(R.rows) do
        local used = {}; for k in pairs(x.used) do used[#used + 1] = k end; table.sort(used)
        local p = {}; for _, k in ipairs({ "k", "ship", "name", "leg", "ware", "n", "stn", "stnName", "cmd", "t0", "tEnd", "got", "sup" }) do p[#p + 1] = field(x[k]) end
        p[#p + 1] = table.concat(used, ","); p[#p + 1] = field(x.obsTotal)   -- 599 field 15: the engine's total for an observed sale
        c.r[#c.r + 1] = table.concat(p, "|")
    end
    return c
end
local function saveRcpt()
    if not (A.NewCard and A.StoreCard) then return end
    local c = rcptCard()
    while #R.rows > 0 and (#R.rows > 24 or (A.LedgerBytes and A.LedgerBytes(c) > 10000)) do
        rcptClose(1, "receipt list full; later trades count under Everything else"); c = rcptCard()
    end
    A.StoreCard(RCPT_TOKEN, c)
end
function A.AcctRcptHydrate()
    if R.asked or not A.LoadCard then return end
    R.asked = true
    A.LoadCard(RCPT_TOKEN, function(c)
        R.seq, R.rows = tonumber(type(c) == "table" and c.seq) or 0, {}
        for _, s in ipairs(type(c) == "table" and type(c.r) == "table" and c.r or {}) do
            local p = {}; for v in (tostring(s) .. "|"):gmatch("([^|]*)|") do p[#p + 1] = v end
            if (#p == 14 or #p == 15) and p[2]:match("^%u%u%u%-%d%d%d$") and (p[4] == "buy" or p[4] == "sell") and tonumber(p[10]) and tonumber(p[11]) then
                local x = { k = p[1], ship = p[2], name = p[3], leg = p[4], ware = p[5], n = tonumber(p[6]) or 0,
                    stn = p[7], stnName = p[8], cmd = p[9], t0 = tonumber(p[10]), tEnd = tonumber(p[11]), got = tonumber(p[12]) or 0,
                    sup = tonumber(p[13]), used = {} }
                for id in p[14]:gmatch("[^,]+") do x.used[id] = true end
                x.obsTotal = tonumber(p[15])
                R.rows[#R.rows + 1] = x
            else log("RCPT unreadable expectation; its trades stay under Everything else") end
        end
        R.ready = true; log("RCPT expectations restored: " .. #R.rows)
        local pending = R.pending; R.pending = {}
        for _, q in ipairs(pending) do A.AcctExpectFromOutcome(q.p, q.t) end
    end)
end
-- Keep every step, but only accepted queue-replacing steps supersede; only pinned accepted trades open expectations.
function A.AcctOutcomeSteps(param)
    local raw = tostring(param or "")
    local meta, lines = raw:match("^(.-)|lines=(.*)$")
    if not meta then return {}, "", "" end
    local q = {}; for k, v in meta:gmatch("([%w_]+)=([^|]*)") do q[k] = v end
    local out = {}
    for line in (lines .. "; "):gmatch("(.-); ") do
        local si, verb, to, result = line:match("^step (%d+) ([%w_]+)(.-): (.*)$")
        if si then
            local x = { si = si, leg = verb, who = to:gsub("^ to ", ""), result = result }
            x.name = result:match("^ACCEPTED %- (.-) now on ")
            local n, ware, stnName, stn = result:match(" %(ordered to buy (%d+) (.-) at (.-) (%u%u%u%-%d%d%d)%)$")
            x.n, x.ware, x.stnName, x.stn = tonumber(n), ware, stnName, stn
            out[#out + 1] = x
        end
    end
    return out, q.cmdid or "", q.auto or ""
end
function A.AcctShipOf(x, cmd)
    local who = tostring(x.who or "")
    if who == "" or who == "self" then return cmd:match("^%u%u%u%-%d%d%d$") end
    local code = who:match("^(%u%u%u%-%d%d%d)")
    if code then return code end
    if A.OwnShipByName then return A.OwnShipByName(who) or (x.name and A.OwnShipByName(x.name)) end
end
function A.AcctExpectFromOutcome(param, now)
    now = tonumber(now) or A.LedgerNow()
    if not R.ready or (A.TuneSet and not A._tuneLoaded) then
        R.pending[#R.pending + 1] = { p = param, t = now }; A.AcctRcptHydrate(); return
    end
    local steps, cmd, auto = A.AcctOutcomeSteps(param)
    local changed, touched = false, {}
    for _, x in ipairs(steps) do
        if x.name and not RCPT_KEEP_QUEUE[x.leg] then
            local ship = A.AcctShipOf(x, cmd); if ship then touched[ship] = true end
        end
    end
    for _, old in ipairs(R.rows) do if touched[old.ship] and not old.sup then old.sup = now; changed = true end end
    for _, x in ipairs(steps) do
        local ship = A.AcctShipOf(x, cmd)
        if ship then
            if A.ACCT.RCPT ~= false and auto == "0" and x.name and (x.leg == "sell" or (x.leg == "buy" and x.n and x.n > 0 and x.stn and x.ware)) then
                R.seq = R.seq + 1
                local h = math.max(1, math.min(8, tonumber(A.ACCT.RCPT_H) or 4))
                R.rows[#R.rows + 1] = { k = tostring(R.seq), ship = ship, name = x.name, leg = x.leg, ware = x.ware or "", n = x.n or 0,
                    stn = x.stn or "", stnName = x.stnName or "", cmd = cmd, t0 = now - 5, tEnd = now + h * 3600, got = 0, used = {} }
                log("RCPT expect #" .. R.seq .. " " .. ship .. " " .. x.leg .. " " .. (x.ware or "cargo") .. " (wait " .. h .. " h)"); changed = true
            end
        elseif x.name and (x.leg == "buy" or x.leg == "sell") then log("RCPT skip: ship not pinned; trade stays under Everything else") end
    end
    if A.ACCT.RCPT == false and not R.offLogged then R.offLogged = true; log("RCPT off - trades on your orders count under Everything else") end
    if changed then saveRcpt(); A.AcctOnRow() end
end
-- CLAUDE (Codex paused) 599 (live 597: the Nereid sold 80 Smart Chips; the account showed "id=9 type=orderqueue_remove link=0/ ...
-- partner=QAL-103 units=0 cents=552000 ware=" and receipt #5 closed with nothing): a SALE's proceeds reach the player's account
-- as an order-removal entry with NO trade attached - no units, no ware, no buyer. A cancelled purchase's refund has the same
-- shape, so the entry alone proves nothing. It is this sale's money only when the engine's own completed deal for this very
-- order says the same sum. MD sends that deal's figures when it observes the transfer (ai_influence_combat.xml
-- Order_trade_capture -> AIChat.trade_observed); nothing here is estimated. -> true when an open sale took the figures.
function A.AcctTradeObserved(param)
    local q = {}
    for k, v in tostring(param or ""):gmatch("([%w_]+)=([^|]*)") do q[k] = v end
    local amt, total = tonumber(q.amt), tonumber(q.total)
    if q.verb ~= "sell" or not q.ship or not amt or amt <= 0 or not total or total <= 0 then return false end
    for i = #R.rows, 1, -1 do
        local x = R.rows[i]
        if x.ship == q.ship and x.leg == "sell" and not x.obsTotal then
            x.obsTotal, x.n, x.ware = total, amt, tostring(q.ware or "")
            x.stn, x.stnName = tostring(q.stn or ""), tostring(q.sname or "")
            log("RCPT #" .. x.k .. " " .. x.ship .. " sale observed by the engine: " .. amt .. " " .. x.ware .. " for " .. plain(total) .. " in all")
            saveRcpt()
            return true
        end
    end
    return false
end
-- Native player money uses trade or a linked orderqueue_add/remove wrapper; never count an uncompleted reservation.
function A.AcctTxRead(t0, t1)
    if not EC then return nil, "no engine" end
    local ok, rows = pcall(function()
        local id = EC.GetPlayerID()
        local n = tonumber(EC.GetNumTransactionLog(id, t0, t1)) or 0
        if n > 4096 then error("too many account entries in the requested span") end
        local out = {}
        if n == 0 then return out end
        local buf = ffi.new("TransactionLogEntry[?]", n)
        n = math.min(n, tonumber(EC.GetTransactionLog(buf, n, id, t0, t1)) or 0)
        for i = 0, n - 1 do
            local e = buf[i]; local ware = txt(e.ware)
            local wname = ware
            if ware ~= "" and GetWareData then wname = GetWareData(ware, "name") or ware end
            local row = { id = tostring(e.entryid):gsub("U?LL$", ""), t = tonumber(e.time), c = tonumber(e.money), ty = txt(e.eventtype),
                tradeTy = txt(e.tradeeventtype), tradeid = tostring(e.tradeentryid):gsub("U?LL$", ""),
                ware = ware, wname = wname, amt = tonumber(e.amount), pc = tonumber(e.price), buyer = idc(e.buyerid), seller = idc(e.sellerid),
                pname = txt(e.partnername), pidc = txt(e.partneridcode), complete = e.complete == true }
            if row.ty == "orderqueue_add" or row.ty == "orderqueue_remove" then
                row.bname, row.sname = rcptSideName(e.buyerid), rcptSideName(e.sellerid)
            end
            out[#out + 1] = row
            -- Bounded diagnostics retain the native contract when a relevant entry is rejected.
            for _, x in ipairs(R.rows) do
                if row.buyer == x.ship or row.seller == x.ship or row.pidc == x.ship then
                    local sig = row.id .. ":" .. row.ty .. ":" .. row.tradeTy .. ":" .. tostring(row.complete)
                    x.readSeen = x.readSeen or {}; x.readN = x.readN or 0
                    if not x.readSeen[sig] and x.readN < 4 then
                        x.readSeen[sig] = true; x.readN = x.readN + 1
                        log("RCPT native " .. x.ship .. " id=" .. row.id .. " type=" .. row.ty .. " link=" .. row.tradeid .. "/" .. row.tradeTy
                            .. " complete=" .. tostring(row.complete) .. " buyer=" .. row.buyer .. " seller=" .. row.seller
                            .. " partner=" .. row.pidc .. " units=" .. row.amt .. " cents=" .. row.c .. " ware=" .. row.ware)
                    end
                end
            end
        end
        return out
    end)
    if ok then return rows end
    return nil, tostring(rows)
end
function A.AcctMatch(x, rows)
    local out, got, selected = {}, x.got, {}
    local sale = x.obsPaid == true   -- 599: one observed sale, one entry
    local sorted = {}; for _, e in ipairs(rows or {}) do sorted[#sorted + 1] = e end
    table.sort(sorted, function(a, b) return a.t < b.t end)
    local stop = math.min(x.tEnd, x.sup and (x.sup + 300) or x.tEnd)
    for _, e in ipairs(sorted) do
        local linked = e.tradeTy == "trade" and tostring(e.tradeid or ""):match("^[1-9]%d*$") ~= nil
        local paid = e.ty == "trade" or (linked and ((x.leg == "buy" and e.ty == "orderqueue_add") or (x.leg == "sell" and e.ty == "orderqueue_remove")))
        local match = e.id and paid and e.complete == true and e.t >= x.t0 and e.t <= stop and (e.amt or 0) > 0
            and not selected[e.id] and not x.used[e.id] and not (A.LedgerHasTag and A.LedgerHasTag("rcpt:" .. e.id))
        if match then
            if x.leg == "buy" then
                match = e.c < 0 and e.buyer == x.ship and e.wname == x.ware and (e.pidc == x.stn or e.seller == x.stn) and got < x.n
            else match = e.c > 0 and e.seller == x.ship end
        end
        -- 599 the observed sale's proceeds: an unlinked order-removal entry on this ship, once, of the engine's own sum (to the
        -- rounding of a unit price: 1 Cr and half a cent a unit - a refund of a similar purchase is not "close enough")
        if not match and x.leg == "sell" and x.obsTotal and not sale and e.id and e.ty == "orderqueue_remove" and not linked
            and e.complete == true and e.t >= x.t0 and e.t <= stop and (e.c or 0) > 0 and e.pidc == x.ship
            and not selected[e.id] and not x.used[e.id] and not (A.LedgerHasTag and A.LedgerHasTag("rcpt:" .. e.id))
            and math.abs(e.c / 100 - x.obsTotal) <= 1 + (tonumber(x.n) or 0) / 200 then
            match, sale = true, true
            e.sale, e.amt, e.wname, e.bname, e.buyer = true, x.n, x.ware, x.stnName, x.stn
            e.pc = (x.n > 0) and (e.c / x.n) or 0
        end
        if match then out[#out + 1] = e; selected[e.id] = true; got = got + e.amt end
    end
    return out
end
function A.AcctReceiptRow(x, e)
    local function rounded(v) return (v < 0) and -math.floor(-v + 0.5) or math.floor(v + 0.5) end
    local price = string.format("%.2f", (e.pc or 0) / 100):gsub("%.00$", "")
    local name, code = e.pname, e.pidc
    if e.ty == "orderqueue_add" then name, code = e.sname or x.stnName or "", e.seller or x.stn or ""
    elseif e.ty == "orderqueue_remove" then name, code = e.bname or "", e.buyer or "" end
    local who = (name or "") .. (((code or "") ~= "") and (((name or "") ~= "") and (" (" .. code .. ")") or code) or "")
    return { d = rounded(e.c / 100), day = math.floor(e.t / 3600), t = math.floor(e.t),
        why = (x.leg == "buy") and "bought under your order" or "sold under your order", who = who,
        what = e.amt .. " " .. e.wname .. " at " .. price .. " Cr each", by = rcptShipLabel(x), tag = "rcpt:" .. e.id }
end
function A.AcctRcptTick()
    if not R.ready then A.AcctRcptHydrate(); return end
    -- Saved OFF must land before any attribution, including after UI reload.
    if A._sg and A._sg.reg.aic_tune_cfg and not A._sg.loaded.aic_tune_cfg then return end
    if #R.pending > 0 then
        local pending = R.pending; R.pending = {}
        for _, q in ipairs(pending) do A.AcctExpectFromOutcome(q.p, q.t) end
    end
    if A.ACCT.RCPT == false then
        if #R.rows > 0 then while #R.rows > 0 do rcptClose(1, "receipts OFF") end; saveRcpt(); A.AcctOnRow() end
        return
    end
    if #R.rows == 0 or (A._sg and not A._sg.loaded.aic_ledger) then return end
    local rt, now = realNow(), A.LedgerNow()
    if rt - R.last < 15 then return end
    R.last = rt
    local t0 = now; for _, x in ipairs(R.rows) do t0 = math.min(t0, x.t0) end
    local entries, err = A.AcctTxRead(t0, now)
    if not entries then
        if not R.readError then R.readError = true; log("RCPT the engine's trade record could not be read: " .. tostring(err)) end
        local expired = false
        for i = #R.rows, 1, -1 do
            local x = R.rows[i]
            if now >= x.tEnd or (x.sup and now >= x.sup + 300) then
                rcptClose(i, "wait ended without a readable receipt; trade stays under Everything else"); expired = true
            end
        end
        if expired then saveRcpt(); A.AcctOnRow() end
        return
    end
    local changed = false
    for _, x in ipairs(R.rows) do
        for _, e in ipairs(A.AcctMatch(x, entries)) do
            local row = A.AcctReceiptRow(x, e)
            A.LedgerAdd(row); x.used[e.id] = true; x.got = x.got + e.amt
            if e.sale then x.obsPaid = true end
            x.tEnd = math.min(x.tEnd, e.t + 600)
            log("RCPT #" .. x.k .. " " .. x.ship .. " " .. row.why .. ": " .. credits(row.d) .. " (engine entry " .. e.id .. ")")
            changed = true
        end
    end
    for i = #R.rows, 1, -1 do
        local x = R.rows[i]
        local why = (x.leg == "buy" and x.got >= x.n) and "complete" or (x.sup and now >= x.sup + 300) and "superseded by a newer order"
            or (now >= x.tEnd and "wait ended; later trades count under Everything else")
        if why then rcptClose(i, why); changed = true end
    end
    if changed then saveRcpt(); A.AcctOnRow() end
end
-- CLAUDE (Codex paused) 604 (live 603: after a proven sale the captain answered "I have not received any payment confirmation"
-- with the entry in her briefing - she repeated her own earlier report): the account book's own entries for THIS ship's trades
-- on the Commander's orders ride on his question (aic_providers.lua puts the line first). Pure.
local PAID_ASK = { "paid", "payment", "pay ", "sale", "sold", "bought", "cost", "earn", "credits", "money", "proceeds", "go through",
                   "went through", "transaction" }   -- a question about what happened; never the order words "sell" / "buy"
function A.AcctAsksPaid(text)
    local t = " " .. tostring(text or ""):lower() .. " "
    for _, w in ipairs(PAID_ASK) do if t:find(w, 1, true) then return true end end
    return false
end
-- rows = the live ledger rows, oldest first; shipCode = the speaker's ship (AAA-123) -> the line, or nil
function A.AcctPaidFactsFor(rows, shipCode, shipName, text, now, max, hours)
    shipCode = tostring(shipCode or "")
    if not shipCode:match("^%u%u%u%-%d%d%d$") or not A.AcctAsksPaid(text) or not A.LedgerLines then return nil end
    now = tonumber(now) or A.LedgerNow()
    local keep, span = {}, (tonumber(hours) or 12) * 3600
    for _, r in ipairs(type(rows) == "table" and rows or {}) do
        if type(r) == "table" and tostring(r.tag or ""):sub(1, 5) == "rcpt:" and tostring(r.by or ""):find(shipCode, 1, true)
            and (now - rowT(r)) <= span then keep[#keep + 1] = r end
    end
    if #keep == 0 then return nil end
    local lines = A.LedgerLines(keep, tonumber(max) or 3, now)
    if #lines == 0 then return nil end
    local ship = tostring(shipName or "") ~= "" and tostring(shipName) or shipCode
    return "PAID - YOUR ACCOUNT BOOK'S OWN ENTRIES for the trades of your ship " .. ship .. " on my orders (this IS the payment record;"
        .. " any report or order record that says payment is not confirmed was written before the entry was made, and is out of"
        .. " date): " .. table.concat(lines, "; ")
end
function A.AcctOnOrderLines()
    local out = {}
    if A.ACCT.RCPT == false then return out end
    for i, x in ipairs(R.rows) do
        if i > 5 then out[#out + 1] = "and " .. (#R.rows - 5) .. " more"; break end
        out[#out + 1] = rcptShipLabel(x) .. ": " .. x.leg .. ((x.leg == "buy") and (" " .. x.n .. " " .. x.ware .. " at " .. x.stnName) or " cargo")
            .. " - " .. A.LedgerAgo({ t = x.t0 + 5 }, A.LedgerNow())
    end
    return out
end
if A.GuardStore then A.GuardStore(RCPT_TOKEN, saveRcpt, A.AcctRcptHydrate) else A.AcctRcptHydrate() end
if RegisterEvent then
    RegisterEvent("AIChat.order_outcome", function(_, p)
        local ok, err = pcall(A.AcctExpectFromOutcome, p, A.LedgerNow()); if not ok then log("RCPT outcome failed: " .. tostring(err)) end
    end)
    RegisterEvent("AIChat.trade_observed", function(_, p)   -- 599 MD's observed transfer (the engine's own deal figures)
        local ok, err = pcall(A.AcctTradeObserved, p); if not ok then log("RCPT observed transfer failed: " .. tostring(err)) end
    end)
    RegisterEvent("AIChat.poll", function()
        local ok, err = pcall(A.AcctRcptTick); if not ok and not R.tickError then R.tickError = true; log("RCPT tick failed: " .. tostring(err)) end
    end)
end

if A.GuardStore then A.GuardStore(TOKEN, saveSnaps, A.AcctHydrate) end   -- #781 never write before the read
log("aic_account.lua loaded")
