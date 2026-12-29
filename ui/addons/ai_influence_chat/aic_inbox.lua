-- aic_inbox.lua - INBOX-1 (Ken 2026-11-22): AiLive's own inbox. X4's Messages cannot delete anything and a message cannot call its
-- sender back, so with SETTINGS > OTHER > COMMS "AiLive reports go to" = AILIVE INBOX every AiLive report comes here instead:
-- the hub's INBOX tab (aic_inbox_boardui.lua) lists them by category, marks them read, deletes them, shows the ship on the map and
-- HAILs the officer who wrote it.
--
-- WIRE (the contract confirmed on the board 2026-11-23; the MD side is md/ai_influence_galaxynews.xml Comms_write, Gemini's lane):
--   AIC.inbox_attach   param = the report's ship or station, or 0 (raised IMMEDIATELY before the item)
--   AIC.inbox_item     param = '1|high|log|senderSeed|title|sender|body'
--                      title and sender escaped % -> %25 and | -> %7C; body is the verbatim rest of the line (it may hold |)
-- A raise_lua_event has ONE scalar param (common.xsd): the attachment cannot ride in the item, so it comes first on its own.
--
-- STORE: X4 keeps a card under 12,000 bytes, too small for a campaign of reports. So the inbox is a CLOSED set of guarded cards
-- (#781 never written before it is read): aic_inbox (the sequence and the count of unread reports the inbox could not keep) and
-- forty pages aic_inbox_p01..p40 of ten reports each. A report keeps its page for life, so a new one rewrites one page.
-- CAP: 300 kept; past that the oldest READ report goes first. Unread are never dropped while the inbox has room (400); past that
-- the oldest unread goes and the board says how many - never silently.
-- Its own file: aic_uix.lua is far past the editor limit. ASCII only in every literal.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][INBOX] " .. tostring(m)) end end

-- 818 (live 817): a consolidated SITREP ran past 700 characters and was cut. 1,100 characters, eight to a page (still under the
-- 12,000-byte card), fifty pages: the same 400 reports.
A.INBOX = A.INBOX or { PAGES = 50, PER_PAGE = 8, SOFT = 300, BODY_MAX = 1100, TITLE_MAX = 100, SENDER_MAX = 80, DEBOUNCE_S = 2, INLINE_MAX_BYTES = 9000 }
if not A.INBOX.INLINE_MAX_BYTES then A.INBOX.INLINE_MAX_BYTES = 9000 end
A.INBOX_FILTERS = { "ALL", "NEEDS YOU", "LOSSES", "CONTACTS", "REPORTS", "RECORDS" }
A.INBOX_META = "aic_inbox"

function A.InboxPageToken(p) return string.format("aic_inbox_p%02d", tonumber(p) or 0) end

local function s(v) if v == nil then return "" end return tostring(v) end
local function cut(t, n) t = s(t); if #t > n then return t:sub(1, n - 3) .. "..." end; return t end
local function flag(v) v = s(v); return v == "1" or v == "true" end

-- ---- pure: the wire --------------------------------------------------------------------------------------------------------
function A.InboxUnescape(t) return (s(t):gsub("%%7[Cc]", "|"):gsub("%%25", "%%")) end

-- '1|high|log|senderSeed|title|sender|body' -> { h, log, s, ti, se, b } or nil, why
function A.InboxParse(param)
    local raw = s(param)
    -- LOGTABS-1 (#211) wire v2: '2|high|log|tab|senderSeed|title|sender|body' - the Logbook tab the sender chose (gov/mil/news/econ/
    -- pers, or empty for the words to decide). v1 lines stay valid.
    local lt = ""
    if raw:sub(1, 2) == "2|" then
        local h2, l2, t2, rest = raw:match("^2|([^|]*)|([^|]*)|([^|]*)|(.+)$")   -- the rest is a v1 tail (.+, so the v1 probe text stays unique)
        if not h2 then return nil, "not a report line" end
        lt = ({ gov = 1, mil = 1, news = 1, econ = 1, pers = 1 })[t2] and t2 or ""
        raw = "1|" .. h2 .. "|" .. l2 .. "|" .. rest
    end
    local v, high, lg, seed, title, sender, body = raw:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|(.*)$")
    if not v then return nil, "not a report line" end
    if v ~= "1" then return nil, "unknown report version " .. v end
    title, sender = A.InboxUnescape(title), A.InboxUnescape(sender)
    if title == "" and body == "" then return nil, "an empty report" end
    return { h = flag(high) and 1 or 0, log = flag(lg) and 1 or 0, s = seed, ti = cut(title, A.INBOX.TITLE_MAX),
             se = cut(sender, A.INBOX.SENDER_MAX), b = cut(body, A.INBOX.BODY_MAX), lt = (lt ~= "") and lt or nil }
end

-- ---- pure: what a report is (by its title, as the senders name them) ------------------------------------------------------
local function has(u, words)
    for _, w in ipairs(words) do if u:find("%f[%w]" .. w .. "%f[%W]") then return true end end
    return false
end
local NEEDS = { "REQUEST", "REQUESTS", "GOVERNOR", "DISTRESS", "NEED", "NEEDS", "NEEDED", "URGENT", "DECISION", "APPROVAL", "PERMISSION", "PETITION" }
local LOSSES = { "LOSS", "LOSSES", "LOST", "MISSING", "DESTROYED", "DISAPPEARED", "DISAPPEARANCE", "KILLED", "KIA", "MIA", "DEAD", "OBITUARY" }
local CONTACTS = { "CONTACT", "CONTACTS", "SIGHTING", "SIGHTED" }
local REPORTS = { "SITREP", "TASKREP", "REPORT", "AFTER ACTION", "STATUS", "UPDATE", "BRIEFING", "FEASIBILITY", "VIABILITY" }
function A.InboxCategory(title)
    local u = " " .. string.upper(s(title)) .. " "
    if u:find("ORDER CONFLICT", 1, true) then return "RECORDS" end   -- a fleet record, not a request
    if u:find("APPROVED", 1, true) or u:find("FINDINGS", 1, true) then return "RECORDS" end   -- a decision already made
    if has(u, LOSSES) then return "LOSSES" end
    if has(u, NEEDS) then return "NEEDS YOU" end
    if has(u, CONTACTS) then return "CONTACTS" end
    if has(u, REPORTS) then return "REPORTS" end
    return "RECORDS"
end

-- ---- pure: the store -------------------------------------------------------------------------------------------------------
function A.InboxNew() return { items = {}, seq = 0, dropped = 0, dirty = {}, ready = false, answered = {}, pending = {}, coldMap = {}, mode = "inline", metaUnread = 0, metaTotal = 0 } end

local function count(st) local n = 0; for _ in pairs(st.items) do n = n + 1 end; return n end
local function hasColdPages(st) st = st or A._inbox; return type(st and st.coldMap) == "table" and next(st.coldMap) ~= nil end
A.InboxCount = function(st) return count(st or A._inbox or A.InboxNew()) end

local function oldest(st, unreadToo)
    local best
    for _, it in pairs(st.items) do
        if (unreadToo or it.u ~= 1) and (not best or it.i < best.i) then best = it end
    end
    return best
end

local function drop(st, it, why, out)
    st.items[it.i] = nil
    if it.p then st.dirty[it.p] = true end
    out[#out + 1] = { it = it, why = why }
end

-- make room for one more: past SOFT the oldest read goes; only a full inbox (PAGES * PER_PAGE) drops the oldest unread, counted
function A.InboxMakeRoom(st)
    local cfg, out = A.INBOX, {}
    while count(st) >= cfg.SOFT do
        local it = oldest(st, false)
        if not it then break end
        drop(st, it, "read, past " .. cfg.SOFT, out)
    end
    while count(st) >= cfg.PAGES * cfg.PER_PAGE do
        local it = oldest(st, true)
        if not it then break end
        drop(st, it, "unread, the inbox full", out)
        st.dropped = (tonumber(st.dropped) or 0) + 1
        st.metaDirty = true
    end
    return out
end

function A.InboxPlace(st, it)
    local cfg, used = A.INBOX, {}
    for _, o in pairs(st.items) do if o.p then used[o.p] = (used[o.p] or 0) + 1 end end
    for p = 1, cfg.PAGES do
        if (used[p] or 0) < cfg.PER_PAGE then it.p = p; st.dirty[p] = true; return p end
    end
    return nil
end

-- a parsed report into the store: its sequence, its time, its category, unread -> the item, what had to go
function A.InboxAdd(st, it, now, attach)
    if not st.ready or hasColdPages(st) then
        st.pending[#st.pending + 1] = { it = it, now = now, attach = attach }
        if st == A._inbox and hasColdPages(st) and A.InboxEnsureAll then A.InboxEnsureAll() end
        return it, {}
    end
    local gone = A.InboxMakeRoom(st)
    st.seq = (tonumber(st.seq) or 0) + 1
    it.i, it.t, it.u = st.seq, math.floor(tonumber(now) or 0), 1
    it.k = it.k or A.InboxCategory(it.ti)
    it.a = attach
    it.log = nil
    if not A.InboxPlace(st, it) then gone[#gone + 1] = { it = it, why = "no page free" }; return nil, gone end
    st.items[it.i] = it
    st.metaDirty = true
    return it, gone
end

-- newest first, by filter
function A.InboxList(st, filter)
    if st == A._inbox and hasColdPages(st) and A.InboxEnsureAll then A.InboxEnsureAll() end
    local l = {}
    for _, it in pairs(st.items) do
        if filter == nil or filter == "ALL" or it.k == filter then l[#l + 1] = it end
    end
    table.sort(l, function(a, b) return a.i > b.i end)
    return l
end

function A.InboxUnreadIn(st, filter)
    local n = 0
    for _, it in pairs(st.items) do if it.u == 1 and (filter == nil or filter == "ALL" or it.k == filter) then n = n + 1 end end
    return n
end

function A.InboxSetUnread(st, i, unread)
    local it = st.items[tonumber(i) or -1]
    if not it then return false end
    local u = unread and 1 or 0
    if it.u == u then return true end
    it.u = u
    st.dirty[it.p] = true
    return true
end

function A.InboxDelete(st, i)
    local it = st.items[tonumber(i) or -1]
    if not it then return false end
    st.items[it.i] = nil
    st.dirty[it.p] = true
    return true
end

function A.InboxMarkAllRead(st)
    local n = 0
    for _, it in pairs(st.items) do if it.u == 1 then it.u = 0; st.dirty[it.p] = true; n = n + 1 end end
    return n
end

function A.InboxDeleteRead(st)
    local n = 0
    for i, it in pairs(st.items) do if it.u ~= 1 then st.items[i] = nil; st.dirty[it.p] = true; n = n + 1 end end
    return n
end

function A.InboxPackItems(st)
    local l = {}
    for _, it in pairs((type(st) == "table" and type(st.items) == "table") and st.items or {}) do
        l[#l + 1] = { i = it.i, t = it.t, k = it.k, h = it.h, u = it.u, s = it.s, ti = it.ti, se = it.se, b = it.b, a = it.a, p = it.p, lt = it.lt }
    end
    table.sort(l, function(a, b) return a.i < b.i end)
    return l
end

function A.InboxEstimateBytes(items)
    local tot = 160
    for _, it in ipairs(items or {}) do
        tot = tot + 96 + #s(it.s) + #s(it.k) + #s(it.ti) + #s(it.se) + #s(it.b) + #s(it.a)
    end
    return tot
end

function A.InboxInlineFits(st)
    local items = A.InboxPackItems(st)
    if #items == 0 then return true end
    local lim = tonumber(A.INBOX.INLINE_MAX_BYTES) or 9000
    if A.EncodeCard and A.NewCard then
        local c = A.NewCard()
        c.ib = { v = 2, mode = "inline", seq = st.seq or 0, dropped = st.dropped or 0, unread = 0, total = #items, used = {}, it = items }
        local ok, js = pcall(A.EncodeCard, c)
        if ok and type(js) == "string" then return #js <= lim end
    end
    return A.InboxEstimateBytes(items) <= lim
end

function A.InboxUsedPages(st)
    local seen, out = {}, {}
    for _, it in pairs((type(st) == "table" and type(st.items) == "table") and st.items or {}) do
        local p = tonumber(it.p)
        if p and p >= 1 and p <= A.INBOX.PAGES and not seen[p] then seen[p] = true; out[#out + 1] = p end
    end
    table.sort(out)
    return out
end

-- page p as stored, and back
function A.InboxPackPage(st, p)
    local l = {}
    for _, it in pairs(st.items) do
        if it.p == p then l[#l + 1] = { i = it.i, t = it.t, k = it.k, h = it.h, u = it.u, s = it.s, ti = it.ti, se = it.se, b = it.b, a = it.a, lt = it.lt } end
    end
    table.sort(l, function(a, b) return a.i < b.i end)
    return { v = 1, it = l }
end

function A.InboxUnpackPage(st, p, payload)
    local n = 0
    if type(payload) ~= "table" or type(payload.it) ~= "table" then return 0 end
    for _, r in ipairs(payload.it) do
        local i = tonumber(type(r) == "table" and r.i)
        if i and not st.items[i] then
            local pg = tonumber(r.p) or p
            local it = { i = i, t = tonumber(r.t) or 0, k = s(r.k) ~= "" and s(r.k) or A.InboxCategory(r.ti), h = tonumber(r.h) or 0,
                         u = (tonumber(r.u) == 0) and 0 or 1, s = s(r.s), ti = s(r.ti), se = s(r.se), b = s(r.b),
                         a = (r.a ~= nil and s(r.a) ~= "") and s(r.a) or nil, p = pg, lt = (s(r.lt) ~= "") and s(r.lt) or nil }
            if not it.p then A.InboxPlace(st, it); if st.dirty and it.p then st.dirty[it.p] = nil end end
            st.items[i] = it
            if i > (tonumber(st.seq) or 0) then st.seq = i end
            n = n + 1
        end
    end
    return n
end

-- ---- the live store --------------------------------------------------------------------------------------------------------
A._inbox = A._inbox or A.InboxNew()
local S = A._inbox
local changedAt = nil

local function gameNow() return (A.GameSeconds and A.GameSeconds()) or math.floor((GetCurTime and GetCurTime()) or 0) end
local function realNow() local ok, t = pcall(function() return GetCurRealTime() end); return (ok and tonumber(t)) or 0 end
local function touched() changedAt = realNow() end

local function refreshHub()
    local hub = rawget(_G, "AIC_Hub_Menu")
    if hub and hub.active and hub.tab == "INBOX" and hub.refresh then pcall(hub.refresh) end
end

local function archive(gone)
    for _, g in ipairs(gone or {}) do
        log("AIC INBOX ARCHIVE " .. tostring(g.it.i) .. " (" .. tostring(g.why) .. ") " .. s(g.it.ti) .. " - " .. s(g.it.se) .. ": " .. s(g.it.b))
    end
end

local function saveMeta()
    if not (A.StoreCard and A.NewCard) or not S.ready or hasColdPages(S) then return false end
    local c = A.NewCard()
    local unread, total = A.InboxUnreadIn(S), count(S)
    if A.InboxInlineFits(S) then
        S.mode = "inline"
        c.ib = { v = 2, mode = "inline", seq = S.seq, dropped = S.dropped, unread = unread, total = total, used = {}, it = A.InboxPackItems(S) }
    else
        S.mode = "paged"
        c.ib = { v = 2, mode = "paged", seq = S.seq, dropped = S.dropped, unread = unread, total = total, used = A.InboxUsedPages(S) }
    end
    local ok = A.StoreCard(A.INBOX_META, c)
    if ok then S.metaDirty = nil end
    return ok
end

local function savePage(p)
    if not (A.StoreCard and A.NewCard) or not S.ready or hasColdPages(S) then return false end
    local c = A.NewCard()
    c.ib = A.InboxPackPage(S, p)
    local ok = A.StoreCard(A.InboxPageToken(p), c)
    if ok then S.dirty[p] = nil end
    return ok
end

function A.InboxFlush(force)
    if not S.ready or hasColdPages(S) then return 0 end
    if not force and changedAt and realNow() - changedAt < A.INBOX.DEBOUNCE_S then return 0 end
    local n = 0
    if A.InboxInlineFits(S) then
        local need = S.metaDirty or (next(S.dirty) ~= nil) or (S.mode ~= "inline")
        if need and saveMeta() then
            S.dirty = {}
            n = n + 1
        end
        return n
    end
    if S.mode ~= "paged" then
        S.mode = "paged"
        for _, p in ipairs(A.InboxUsedPages(S)) do S.dirty[p] = true end
        S.metaDirty = true
    end
    for p in pairs(S.dirty) do if savePage(p) then n = n + 1 end end
    if S.metaDirty and saveMeta() then n = n + 1 end
    return n
end

local function drainPending()
    if not S.ready or hasColdPages(S) then return end
    local held = S.pending
    S.pending = {}
    for _, q in ipairs(held) do
        local it, gone = A.InboxAdd(S, q.it, q.now, q.attach)
        archive(gone)
        if it then log("AIC INBOX stored " .. it.i .. " [" .. it.k .. "] (held during the read) " .. it.ti) end
    end
    if #held > 0 then touched() end
end

local function becameReady()
    S.ready = true
    drainPending()
    if S.migrated then
        S.metaDirty = true
        if not A.InboxInlineFits(S) then
            S.mode = "paged"
            for _, p in ipairs(A.InboxUsedPages(S)) do S.dirty[p] = true end
        end
        touched()
    end
    log("AIC INBOX ready: " .. count(S) .. " report(s), " .. A.InboxUnreadIn(S) .. " unread, sequence " .. tostring(S.seq)
        .. ((tonumber(S.dropped) or 0) > 0 and (", " .. S.dropped .. " unread dropped for room so far") or ""))
    refreshHub()
end

local function markPageUnused(p)
    local tok = A.InboxPageToken(p)
    S.answered[tok] = true
    if A.GuardMarkLoaded then A.GuardMarkLoaded(tok) end
end

local function loadOnePage(pp, onDone)
    local tok = A.InboxPageToken(pp)
    if S.answered[tok] then
        if S.coldMap then S.coldMap[pp] = nil end
        if onDone then onDone() end
        return
    end
    A.LoadCard(tok, function(card, _, why)
        local n = A.InboxUnpackPage(S, pp, type(card) == "table" and card.ib or nil)
        if card == nil and why and why ~= "empty" then log("AIC INBOX page " .. tok .. " could not be read (" .. tostring(why) .. ") - read as empty") end
        if n > 0 then log("AIC INBOX page " .. tok .. ": " .. n .. " report(s)") end
        S.answered[tok] = true
        if S.coldMap then S.coldMap[pp] = nil end
        if onDone then onDone() end
    end)
end

local function answered(tok)
    S.answered[tok] = true
    if S.ready then return end
    if not S.answered[A.INBOX_META] then return end
    for p = 1, A.INBOX.PAGES do if not S.answered[A.InboxPageToken(p)] then return end end
    becameReady()
end

function A.InboxEnsureAll()
    if not hasColdPages(S) or S.loadingCold or not A.LoadCard then return end
    S.loadingCold = true
    local list = {}
    for p in pairs(S.coldMap) do list[#list + 1] = p end
    table.sort(list)
    for _, pp in ipairs(list) do
        loadOnePage(pp, function()
            if not hasColdPages(S) then
                S.loadingCold = false
                drainPending()
                refreshHub()
            end
        end)
    end
end

function A.InboxHydrate()
    if S.hydrating or not A.LoadCard then return end
    S.hydrating = true
    A.LoadCard(A.INBOX_META, function(card)
        local m = type(card) == "table" and card.ib or nil
        if type(m) == "table" then
            if (tonumber(m.seq) or 0) > (tonumber(S.seq) or 0) then S.seq = tonumber(m.seq) end
            S.dropped = tonumber(m.dropped) or 0
            S.metaUnread = tonumber(m.unread) or 0
            S.metaTotal = tonumber(m.total) or 0
        end
        S.answered[A.INBOX_META] = true
        if type(m) == "table" and tonumber(m.v) == 2 and m.mode == "inline" then
            S.mode = "inline"
            if type(m.it) == "table" then A.InboxUnpackPage(S, 1, { it = m.it }) end
            for p = 1, A.INBOX.PAGES do markPageUnused(p) end
            becameReady()
        elseif type(m) == "table" and tonumber(m.v) == 2 and m.mode == "paged" then
            S.mode = "paged"
            local used, usedSet = {}, {}
            for _, pv in ipairs(type(m.used) == "table" and m.used or {}) do
                local p = tonumber(pv)
                if p and p >= 1 and p <= A.INBOX.PAGES and not usedSet[p] then usedSet[p] = true; used[#used + 1] = p end
            end
            table.sort(used)
            for p = 1, A.INBOX.PAGES do if not usedSet[p] then markPageUnused(p) end end
            if #used == 0 then
                becameReady()
            else
                S.coldMap = S.coldMap or {}
                for idx = 2, #used do S.coldMap[used[idx]] = true end
                loadOnePage(used[1], function()
                    if not S.ready then
                        S.ready = true
                        if not hasColdPages(S) then drainPending() end
                        log("AIC INBOX ready (paged): " .. count(S) .. " loaded, unread " .. tostring(math.max(A.InboxUnreadIn(S), tonumber(S.metaUnread) or 0)))
                        refreshHub()
                    end
                end)
            end
        elseif card == nil then
            S.mode = "inline"
            for p = 1, A.INBOX.PAGES do markPageUnused(p) end
            becameReady()
        else
            S.migrated = true
            for p = 1, A.INBOX.PAGES do
                loadOnePage(p, function() answered(A.InboxPageToken(p)) end)
            end
        end
    end)
end

-- ---- the wire --------------------------------------------------------------------------------------------------------------
local pendingAttach = nil

local function attachId(p)
    if p == nil or p == 0 or s(p) == "0" or s(p) == "" then return nil end
    local ok, id = pcall(function() return ConvertStringTo64Bit(tostring(p)) end)
    if not ok or id == nil or s(id) == "0" then return nil end
    return s(id)
end

function A.InboxReceive(param, attach)
    local it, why = A.InboxParse(param)
    if not it then log("AIC INBOX refused a report (" .. tostring(why) .. "): " .. s(param):sub(1, 160)); return nil end
    local stored, gone = A.InboxAdd(S, it, gameNow(), attach)
    archive(gone)
    if S.ready and stored and stored.i then   -- a report queued while the inbox pages load has no number yet (live 1116: nil k)
        log("AIC INBOX stored " .. stored.i .. " [" .. stored.k .. "] " .. (stored.h == 1 and "URGENT " or "") .. stored.ti .. " - " .. stored.se
            .. (stored.s ~= "" and (" (seed " .. stored.s .. ")") or "") .. (stored.a and " with a map target" or ""))
    elseif S.ready and stored then
        log("AIC INBOX queued while its pages load: " .. s(it.ti))
    elseif not S.ready then
        log("AIC INBOX held until the inbox is read: " .. it.ti)
        A.InboxHydrate()
    end
    touched()
    refreshHub()
    return stored or it
end

if RegisterEvent then
    RegisterEvent("AIC.inbox_attach", function(_, p) pendingAttach = attachId(p) end)
    RegisterEvent("AIC.inbox_item", function(_, p)
        local a = pendingAttach
        pendingAttach = nil
        A.InboxReceive(p, a)
    end)
    RegisterEvent("AIChat.poll", function()
        if S.ready and (next(S.dirty) ~= nil or S.metaDirty) then pcall(A.InboxFlush, false) end
    end)
end

-- ---- what the board asks ---------------------------------------------------------------------------------------------------
function A.InboxUnread()
    if not S.ready then return 0 end
    if hasColdPages(S) then return math.max(A.InboxUnreadIn(S), tonumber(S.metaUnread) or 0) end
    return A.InboxUnreadIn(S)
end
function A.InboxReady() return S.ready == true end
function A.InboxLoading() return S.ready ~= true or hasColdPages(S) end   -- LOGTABS-1: the pages are still being read back

function A.InboxAct(what, i)
    if not S.ready then return false end
    if hasColdPages(S) and A.InboxEnsureAll then A.InboxEnsureAll(); return false end
    local ok = false
    if what == "read" then ok = A.InboxSetUnread(S, i, false)
    elseif what == "unread" then ok = A.InboxSetUnread(S, i, true)
    elseif what == "delete" then ok = A.InboxDelete(S, i)
    elseif what == "allread" then ok = A.InboxMarkAllRead(S) > 0
    elseif what == "delread" then ok = A.InboxDeleteRead(S) > 0 end
    if ok then
        log("AIC INBOX " .. what .. (i and (" " .. tostring(i)) or ""))
        if what == "delete" or what == "delread" or what == "allread" then A.InboxFlush(true) else touched() end
    end
    return ok
end

-- every page and the index under the record guard: written only after its stored copy is read (#781/#805)
if A.GuardStore then
    -- 818 (live 817): every token is registered BEFORE the one read starts. GuardStore runs its hydrate at once, and a page read
    -- that began before its own token was registered was never marked read by the guard - every page write was held for good, so
    -- a report vanished on /reloadui while the index kept its count. The same deferral as aic_upkeep.lua.
    local function hydrate() if S.registered then A.InboxHydrate() end end
    A.GuardStore(A.INBOX_META, saveMeta, hydrate)
    for p = 1, A.INBOX.PAGES do local pp = p; A.GuardStore(A.InboxPageToken(p), function() return savePage(pp) end, hydrate) end
    S.registered = true
    hydrate()
else
    pcall(A.InboxHydrate)
end

log("aic_inbox.lua loaded")
