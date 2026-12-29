-- aic_debug_board.lua - UI-26 the DEBUG board, the facts (pure; debugboardgate). The approved "AiLive UI - Every Screen" canvas,
-- Debug board (UI-CANVAS-2 D1, Ken 2026-11-03, step two after IS IT LANDING?):
--   SYSTEMS HEALTH  four tiles - files started, event handlers, settings loaded, the model link - then build and connection,
--                   the last things that went wrong, and every check aic_health.lua makes
--   THINKING        the model calls of the real hour by category, against what each may use in an hour of play
-- Only what aic_health.lua and aic_budget.lua already count. The canvas's WATCH / SILENT (fired against landed, per system)
-- waits for Codex's counter and is not drawn; nothing here guesses it.
-- ASCII only in every literal (#422).

AI_Influence = AI_Influence or {}
local A = AI_Influence

A.DBGB = A.DBGB or {}

local function s(x) return tostring(x == nil and "" or x) end
local function n(x) return tonumber(x) or 0 end

-- pure: how long ago, in words (real seconds)
function A.DebugAgo(now, t)
    if not t then return "-" end
    local d = math.max(0, math.floor(n(now) - n(t)))
    if d < 120 then return d .. " s ago" end
    if d < 7200 then return math.floor(d / 60) .. " min ago" end
    return math.floor(d / 3600) .. " h ago"
end

-- pure: the four tiles and the strip above them.
-- H = A._health; mods = A.HEALTH_MODULES ({ file, name }); set = { n = rows on the SETTINGS page, changed = rows changed from
-- the built value }; svc = the model service's name; now = real seconds
-- -> tiles { { key, title, big, sub, st = "ok" | "check" | "down" } }, strip { started, of, failing, faults }
function A.DebugTiles(H, mods, set, svc, now)
    H = type(H) == "table" and H or {}
    mods = type(mods) == "table" and mods or {}
    local loaded, missing = 0, {}
    for _, m in ipairs(mods) do
        if type(H.loaded) == "table" and H.loaded[m[1]] then loaded = loaded + 1 else missing[#missing + 1] = s(m[2]) end
    end
    local tiles = {}
    -- files: as aic_health.lua's own START CHECK judges them - nothing is called missing before the game's first ping
    tiles[1] = { key = "files", title = "FILES STARTED", big = loaded .. "/" .. #mods,
        st = (not H.firstPoll) and "check" or ((#missing == 0) and "ok" or "down"),
        sub = (not H.firstPoll) and "waiting for the game to finish loading"
            or ((#missing == 0) and "every file ran to its last line" or (#missing .. " did not start: " .. table.concat(missing, ", "))) }
    local hn, worst, wn = 0, nil, 0
    for ev, e in pairs(type(H.handlerErr) == "table" and H.handlerErr or {}) do
        hn = hn + 1
        if type(e) == "table" and n(e.n) > wn then worst, wn = ev, n(e.n) end
    end
    tiles[2] = { key = "handlers", title = "EVENT HANDLERS", big = tostring(n(H.guarded)), st = (hn == 0) and "ok" or "down",
        sub = (hn == 0) and "watched, none has failed" or (hn .. " failing - the worst " .. s(worst) .. ", " .. wn .. "x") }
    set = type(set) == "table" and set or {}
    tiles[3] = { key = "settings", title = "SETTINGS LOADED", big = tostring(n(set.n)), st = (n(set.n) > 0) and "ok" or "check",
        sub = (n(set.n) == 0) and "the settings page has not been read yet"
            or ((n(set.changed) == 0) and "all as they were built" or (n(set.changed) .. " changed from the built values")) }
    -- the link: aic_health.lua's own rule - three calls in a row that got no answer is DOWN, one in the last ten is CHECK
    local L = type(H.llm) == "table" and H.llm or {}
    local r = type(L.recent) == "table" and L.recent or {}
    local tail3 = #r >= 3 and r[#r] == "fail" and r[#r - 1] == "fail" and r[#r - 2] == "fail"
    local any = false
    for i = math.max(1, #r - 9), #r do if r[i] == "fail" then any = true end end
    local none = (n(L.ok) + n(L.gaveup)) == 0 and n(L.bounce) == 0
    local st = none and "check" or (tail3 and "down" or (any and "check" or "ok"))
    local WORD = { ok = "OK", check = "CHECK", down = "DOWN" }
    tiles[4] = { key = "link", title = string.upper((s(svc) ~= "") and s(svc) or "Player2") .. " LINK", big = none and "-" or WORD[st], st = st,
        sub = none and "no call since the last reload"
            or (n(L.ok) .. " replies, " .. n(L.gaveup) .. " got no answer" .. (L.lastOk and (", the last reply " .. A.DebugAgo(now, L.lastOk)) or "")) }
    local nf = 0
    for _ in pairs(type(H.faults) == "table" and H.faults or {}) do nf = nf + 1 end
    return tiles, { started = loaded, of = #mods, failing = hn, faults = nf }
end

-- pure: the strip's words
function A.DebugStripText(strip)
    strip = type(strip) == "table" and strip or {}
    return n(strip.started) .. " / " .. n(strip.of) .. " FILES STARTED   -   " .. n(strip.failing)
        .. ((n(strip.failing) == 1) and " HANDLER FAILING" or " HANDLERS FAILING") .. "   -   " .. n(strip.faults)
        .. ((n(strip.faults) == 1) and " AREA REPORTING FAILURES" or " AREAS REPORTING FAILURES")
end

-- pure: a log line as a reader sees it - the [AICHAT][AREA] prefix becomes "AREA: "
local function plainLine(t)
    t = s(t):gsub("^%[AICHAT%]%[([%w_]+)%]%s*", "%1: "):gsub("^%[AICHTTP%]%s*", "NETWORK: ")
    return t
end

-- pure: the last things that went wrong since the last reload, newest first, at most max (default 6): a handler that failed, an
-- area that reported a failure, a record that came back damaged, calls to the service that got no answer
-- -> { { when, what, kind } } (an empty list means nothing went wrong that aic_health.lua can see)
function A.DebugWrong(H, now, max)
    H = type(H) == "table" and H or {}
    local out = {}
    for ev, e in pairs(type(H.handlerErr) == "table" and H.handlerErr or {}) do
        if type(e) == "table" then
            out[#out + 1] = { t = e.t, kind = "handler", what = "The " .. s(ev) .. " handler failed " .. n(e.n) .. "x: " .. plainLine(e.last) }
        end
    end
    for tag, e in pairs(type(H.faults) == "table" and H.faults or {}) do
        if type(e) == "table" then
            out[#out + 1] = { t = e.t, kind = "fault", what = s(tag) .. " reported a failure " .. n(e.n) .. "x - the latest: " .. plainLine(e.last) }
        end
    end
    local q = type(H.quarantined) == "table" and H.quarantined or {}
    if #q > 0 then
        out[#out + 1] = { t = nil, kind = "records", what = #q .. ((#q == 1) and " saved record came back damaged" or " saved records came back damaged")
            .. " (" .. table.concat(q, ", "):sub(1, 100) .. "); " .. n(H.restored) .. " restored, " .. n(H.lost) .. " lost" }
    end
    local L = type(H.llm) == "table" and H.llm or {}
    if n(L.gaveup) > 0 then
        out[#out + 1] = { t = L.lastFail, kind = "link", what = n(L.gaveup) .. ((n(L.gaveup) == 1) and " call to the service" or " calls to the service") .. " got no answer" }
    end
    table.sort(out, function(a, b)
        if (a.t ~= nil) ~= (b.t ~= nil) then return a.t ~= nil end
        if a.t and b.t and a.t ~= b.t then return a.t > b.t end
        return a.what < b.what
    end)
    local res = {}
    for i = 1, math.min(tonumber(max) or 6, #out) do
        res[i] = { when = A.DebugAgo(now, out[i].t), what = out[i].what, kind = out[i].kind }
    end
    return res, #out
end

-- the categories in a player's words (aic_budget.lua's A.LLM_CAT keys)
A.DBGB.CAT_WORDS = {
    fire = "Under fire", reports = "Reports", plans = "Plans", councils = "Councils", news = "News", voices = "Voices",
    diplomacy = "Diplomacy", governors = "Governors", economy = "Economy", careers = "Careers", espionage = "Espionage",
    memory = "Memory", autonomy = "Own initiative", colour = "Colour", jev = "Quick decisions", conv = "Your conversations", dev = "Debug",
}

-- pure: the THINKING rows - one per category that ran this real hour or has an allowance, in aic_budget.lua's order.
-- hour = A.LlmHour() ({ [cat] = { n, e, r, b, f, h, pt, ct, es } }); order = A.LLM_CAT_ORDER; cats = A.LLM_CAT (exempt ones are
-- never held); rateOf(cat) = calls allowed in an hour of play (0 = held, 99 or more = no limit)
-- -> rows { { cat, word, calls, may, tokens, est, held, failed, camp } }, total { calls, tokens, held, failed, camp }
-- camp = A.LlmCampaign() (the campaign's totals per category; nil = not readable -> camp nil, never a made-up zero)
function A.DebugThinkingRows(hour, order, cats, rateOf, camp)
    hour = type(hour) == "table" and hour or {}
    cats = type(cats) == "table" and cats or {}
    local rows, tot = {}, { calls = 0, tokens = 0, held = 0, failed = 0, camp = (type(camp) == "table") and 0 or nil }
    for _, c in ipairs(type(order) == "table" and order or {}) do
        local st = type(hour[c]) == "table" and hour[c] or {}
        local calls, tokens = n(st.n) + n(st.e), n(st.pt) + n(st.ct)
        local cs = (type(camp) == "table") and ((type(camp[c]) == "table") and (n(camp[c].n) + n(camp[c].e)) or 0) or nil
        local may
        if type(cats[c]) == "table" and cats[c].exempt then
            may = "never held"
        else
            local r = rateOf and n(rateOf(c)) or 0
            may = (r <= 0) and "held" or ((r == 99) and "no limit" or tostring(r))
        end
        if calls > 0 or n(st.h) > 0 or n(st.f) > 0 or may ~= "never held" or (cs or 0) > 0 then
            rows[#rows + 1] = { cat = c, word = A.DBGB.CAT_WORDS[c] or c, calls = calls, may = may, tokens = tokens,
                est = n(st.es) > 0, held = n(st.h), failed = n(st.f), camp = cs }
            tot.calls, tot.tokens, tot.held, tot.failed = tot.calls + calls, tot.tokens + tokens, tot.held + n(st.h), tot.failed + n(st.f)
            if tot.camp then tot.camp = tot.camp + (cs or 0) end
        end
    end
    return rows, tot
end

-- pure: a token count in short form (1234 -> 1.2K)
function A.DebugShort(v)
    v = n(v)
    if v >= 1e6 then return string.format("%.1fM", v / 1e6) end
    if v >= 1e3 then return string.format("%.1fK", v / 1e3) end
    return tostring(math.floor(v))
end

-- FACTION PICTURES (#537 / #552 / #898; a debug view, never gameplay - Ken #883): what each AI faction's own record holds.
-- Ken 2026-11-04 (DEC-8): it lives on DEBUG; SETTINGS > OTHER > INTERFACE "Faction pictures shown on" keeps it on FLEET instead.
A.DBGB.facPics = A.DBGB.facPics or 1   -- 1 DEBUG (the ruling), 2 FLEET (the alternative, aic_hub.lua's classic FLEET page)
-- FLEET means the classic FLEET page, the only FLEET page with the section: while the FLEET board is shown it stays on DEBUG,
-- so the choice never hides it everywhere (live 2026-11-04)
function A.DebugFacPicsOnFleet()
    return (tonumber(A.DBGB.facPics) or 1) == 2 and (tonumber(type(A.FLEETB) == "table" and A.FLEETB.look) or 1) == 2
end

-- pure: the rows, in one shape for both pages. snapFacs = the battle tracker's factions ({ fac, n, ex, sector, age, by });
-- ledger = A._facLedger ({ [owner] = { { tt, d, cred, src } } }, the last two of each); harms = A.HarmsDebugRows() ({ fac, tt });
-- fn = { name(id), text(e), via(e), day } -> { { name, knows, where, source, tone = "good" | "dim" } }
function A.DebugFacPicRows(snapFacs, ledger, harms, fn)
    fn = type(fn) == "table" and fn or {}
    local rows = {}
    for _, e in ipairs(type(snapFacs) == "table" and snapFacs or {}) do
        if type(e) == "table" then
            rows[#rows + 1] = { name = s(e.fac), knows = n(e.n) .. " hostile - e.g. " .. s(e.ex), where = s(e.sector),
                source = "seen " .. math.floor(n(e.age) + 0.5) .. " min ago by " .. s(e.by), tone = (n(e.age) < 10) and "good" or "dim" }
        end
    end
    local owners = {}
    for owner in pairs(type(ledger) == "table" and ledger or {}) do owners[#owners + 1] = owner end
    table.sort(owners, function(a, b) return s(a) < s(b) end)
    for _, owner in ipairs(owners) do
        local led = ledger[owner]
        if type(led) == "table" then
            for i = #led, math.max(1, #led - 1), -1 do
                local e = led[i]
                if type(e) == "table" and s(e.tt) ~= "" then
                    local nm = fn.name and fn.name(owner) or ""
                    rows[#rows + 1] = { name = (s(nm) ~= "") and s(nm) or s(owner), knows = (fn.text and fn.text(e)) or s(e.tt), where = "",
                        source = ((fn.via and fn.via(e)) or ("agent inside " .. s(e.src))) .. " - credibility " .. n(e.cred) .. ", "
                            .. math.max(0, n(fn.day) - n(e.d)) .. " h old",
                        tone = (n(e.cred) >= 50) and "good" or "dim" }
                end
            end
        end
    end
    for _, hr in ipairs(type(harms) == "table" and harms or {}) do
        if type(hr) == "table" then rows[#rows + 1] = { name = s(hr.fac), knows = s(hr.tt), where = "", source = "harms on record", tone = "dim" } end
    end
    return rows
end

-- the rows from the live state (both pages call this)
function A.DebugFacPicLive()
    local snap = A._tracker
    local harms = {}
    if A.HarmsDebugRows then pcall(function() harms = A.HarmsDebugRows() or {} end) end
    return A.DebugFacPicRows(snap and snap.factions, A._facLedger, harms, {
        name = A.FactionName, text = A.IntelText, via = A.IntelVia and function(e) return A.IntelVia(e, "player") end,
        day = (A.GameDay and A.GameDay()) or 0 })
end

-- UI-26 COPY REPORT (the approved Debug board): SYSTEMS HEALTH as plain text for a bug report - exactly what the page draws,
-- nothing else (no save id, no key). f = { strip, lua, md, svc, wrong = { { when, what } }, rows = { { label, text, st } } }
function A.DebugReportText(f)
    f = type(f) == "table" and f or {}
    local L = { "AiLive - SYSTEMS HEALTH", tostring(f.strip or "") }
    L[#L + 1] = "Interface build: " .. tostring(f.lua or "unknown")
    L[#L + 1] = "Systems build: " .. tostring(f.md or "not reported yet")
    L[#L + 1] = "Model service: " .. tostring(f.svc or "unknown")
    -- HEALTH-DIAG-1: what is probably wrong, first - the reader of a pasted report sees the deduction before the evidence
    if type(f.diag) == "table" and #f.diag > 0 then
        L[#L + 1] = "What is probably wrong:"
        for _, d in ipairs(f.diag) do L[#L + 1] = "  " .. tostring(d[1]) .. " - " .. tostring(d[2]) end
    end
    L[#L + 1] = "The last things that went wrong:"
    if type(f.wrong) ~= "table" or #f.wrong == 0 then L[#L + 1] = "  nothing since the last reload" end
    for _, e in ipairs(type(f.wrong) == "table" and f.wrong or {}) do L[#L + 1] = "  " .. tostring(e.when) .. " - " .. tostring(e.what) end
    L[#L + 1] = "Every check:"
    for _, r in ipairs(type(f.rows) == "table" and f.rows or {}) do
        L[#L + 1] = "  " .. tostring(r[1]) .. ": " .. tostring(r[2]) .. ((r[3] == "down") and "  [DOWN]" or "")
    end
    return table.concat(L, "\n")
end
-- pure: what a pasted report must not carry (live 208: the backup journal's path held the Windows user name and the Steam id) -
-- a user folder becomes <your user folder>, an X4 profile id becomes <id>
function A.DebugScrub(t)
    return (tostring(t or ""):gsub("%a:[\\/]+[Uu]sers[\\/]+[^\\/]+", "<your user folder>"):gsub("([\\/]X4[\\/]+)%d%d%d%d+", "%1<id>"))
end
-- pure: the report as scrubbed lines (the screen keeps its own text; only the copy is scrubbed)
function A.DebugReportLines(f)
    local out = {}
    for line in (A.DebugReportText(f) .. "\n"):gmatch("([^\n]*)\n") do out[#out + 1] = A.DebugScrub(line) end
    return out
end

-- PLAYBOOK-1 debug issuer ('sim playbook', aic_menu.lua): a request id MD will take. MD ignores any id at or below the last one
-- it armed (md/aic_playbook.xml State.$LastNonce, saved with the game). The id is the GAME-time tenth plus a running count, but the
-- count starts again after a UI reload: with the game paused (X4 stops when it loses focus) the same tenth gave the same id and MD
-- ignored the request (the exact Lua replay, PLAYBOOK-1). The last id issued is kept where readLast/writeLast put it - the player's
-- blackboard, which survives a UI reload and is saved and loaded with the game like MD's own record - and the next id is above it.
function A.PlaybookNonce(gameTime, readLast, writeLast)
    A._pbNonce = (tonumber(A._pbNonce) or 0) + 1
    local nonce = math.floor((tonumber(gameTime) or 0) * 10) + A._pbNonce
    local last = 0
    if readLast then local ok, v = pcall(readLast); last = (ok and tonumber(v)) or 0 end
    if nonce <= last then nonce = math.floor(last) + 1 end
    if writeLast then pcall(writeLast, nonce) end
    return nonce
end

if DebugError then DebugError("[AICHAT][DBGB] aic_debug_board.lua loaded") end
