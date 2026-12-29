-- aic_perf.lua - #774 GH #59 P1+P2: AiLive measures its own workload (passive telemetry + a readout). No behaviour changes.
--
-- What it measures, honestly separated (spec "critical boundary"):
--   LUA SCOPES  - game-thread milliseconds of instrumented Lua functions (wrapped at load: same arguments, same results);
--   MD EVENTS   - how often each MD->Lua event arrives and its payload size (MD execution time is not measurable from
--                 here, so none is claimed);
--   MODEL CALLS - network/LLM latency per class (conversation vs background), errors, queue depth - never added to Lua ms.
-- Aggregates only (calls, total, max, EWMA, units, errors) + a ring of recent spikes; nothing is saved in the game save.
-- Readout: DEBUG > AILIVE PERFORMANCE, and a log summary every 5 minutes. Loaded LAST so every target exists.
-- Ken 2026-11-05: it SHIPS in the public release (never ripped out of the package), OFF by default; a developer turns it on
-- for the session with the chat-box command /perf on (/perf off, /perf for its state). Off, every wrapper passes straight
-- through and nothing is counted, logged or shown; the DEBUG button appears only while it is on.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][PERF] " .. tostring(m)) end end
-- the dev command (aic_menu.lua "/perf on" | "/perf off" | "/perf"): on = true/false switches it, nil reports; returns the line
function A.PerfSet(on)
    if on ~= nil then
        A.PERF.on = (on == true)
        if A.EmitUi then pcall(A.EmitUi, "perf_mode", { on = A.PERF.on and 1 or 0 }) end
        local hadGrp = false
        if type(A.PERF.bisectGroups) == "table" then
            for _, v in pairs(A.PERF.bisectGroups) do if v then hadGrp = true break end end
        end
        if not A.PERF.on and (A.PERF.bisect or hadGrp or A.PERF.bisectCounts) then
            A.PERF.bisect = false
            A.PERF.bisectGroups = {}
            A.PERF.bisectCounts = false
            if A.EmitUi then pcall(A.EmitUi, "perf_bisect", { on = 0 }) end
        end
        if A._perf then A._perf.lastTick = nil; A._perf.hit = {} end
        if A._perf then A._perf.wasBusy = nil end
        if A.PERF.on and A.PerfClockRetest then pcall(A.PerfClockRetest, 2000000); log("timing clock: " .. tostring(A._perf and A._perf.clock)) end   -- 896
        -- 907 a measuring session starts clean: the SUMMARY's per-second share is over this session only
        if A.PERF.on and A._perf and A.PerfClock then A._perf.scopes = {}; A._perf.onAt = A.PerfClock(); A._perf.lastSummaryCalls = 0 end
        -- GEMINI #59 PERF-7: install wrappers lazily registered after load and start a clean tick window
        if A.PERF.on then
            if A.PerfTickInstall then pcall(A.PerfTickInstall) end
            if A.PerfTickReset then pcall(A.PerfTickReset) end
        elseif A._perfTick then
            A._perfTick.depth = 0
        end
        log("performance readout " .. (A.PERF.on and "ON" or "OFF") .. " (dev command)")
    end
    if A.PERF.on then return "[AiLive performance readout ON for this session - DEBUG > AILIVE PERFORMANCE. Type /perf off to stop.]" end
    return "[AiLive performance readout OFF. Type /perf on to measure this session.]"
end

A.PERF_BISECT_GROUPS = {
    "galaxy-scan",
    "census",
    "fronts",
    "coalition",
    "governors",
    "combat-watch",
    "aiscripts-wait",
    "listeners",
}
local BISECT_MD_KEY = {
    ["galaxy-scan"]    = "galaxy_scan",
    ["census"]         = "census",
    ["fronts"]         = "fronts",
    ["coalition"]      = "coalition",
    ["governors"]      = "governors",
    ["combat-watch"]   = "combat_watch",
    ["aiscripts-wait"] = "aiscripts_wait",
    ["listeners"]      = "listeners",
}
local function canonBisectGroup(g)
    if type(g) ~= "string" then return nil end
    local k = string.lower((g:gsub("^%s+", ""):gsub("%s+$", "")))
    if k == "" then return nil end
    local hy = k:gsub("_", "-")
    if BISECT_MD_KEY[hy] then return hy end
    return nil
end
local function activeBisectNames()
    local out = {}
    local bg = type(A.PERF.bisectGroups) == "table" and A.PERF.bisectGroups or {}
    for _, name in ipairs(A.PERF_BISECT_GROUPS) do
        if bg[name] then out[#out + 1] = name end
    end
    return out
end
local function bisectStatusText()
    local act = activeBisectNames()
    local parts = {}
    parts[#parts + 1] = "legacy=" .. (A.PERF.bisect and "ON(+300s)" or "OFF")
    parts[#parts + 1] = "groups(+600s)=" .. (#act > 0 and table.concat(act, ",") or "none")
    parts[#parts + 1] = "counts(+300s)=" .. (A.PERF.bisectCounts and "ON" or "OFF")
    return "[AiLive perf bisect status: " .. table.concat(parts, " | ") .. ". Valid: galaxy-scan, census, fronts, coalition, governors, combat-watch, aiscripts-wait, listeners, all, counts, status.]"
end

function A.PerfBisect(on, group)
    A.PERF.bisectGroups = type(A.PERF.bisectGroups) == "table" and A.PERF.bisectGroups or {}
    local rawGrp = type(group) == "string" and string.lower((group:gsub("^%s+", ""):gsub("%s+$", ""))) or ""
    if rawGrp == "" then
        if on ~= nil then
            A.PERF.bisect = (on == true)
            if not A.PERF.bisect then
                A.PERF.bisectGroups = {}
                A.PERF.bisectCounts = false
            end
            if A.EmitUi then pcall(A.EmitUi, "perf_bisect", { on = A.PERF.bisect and 1 or 0 }) end
            log("PERF bisect " .. (A.PERF.bisect and "ON (deferring strat_picture & census to +300s)" or "OFF"))
        else
            local act = activeBisectNames()
            if #act > 0 or A.PERF.bisectCounts then return bisectStatusText() end
        end
        if A.PERF.bisect then return "[AiLive perf bisect ON (deferring strat_picture & census passes until +300s). Type /perf bisect off to clear.]" end
        return "[AiLive perf bisect OFF. Type /perf bisect on to defer strat_picture & census passes on load.]"
    end
    if rawGrp == "status" then return bisectStatusText() end
    if rawGrp == "all" then
        if on ~= nil then
            local flag = (on == true)
            if flag then
                for _, name in ipairs(A.PERF_BISECT_GROUPS) do A.PERF.bisectGroups[name] = true end
            else
                A.PERF.bisect = false
                A.PERF.bisectGroups = {}
            end
            if A.EmitUi then pcall(A.EmitUi, "perf_bisect", { on = flag and 1 or 0, grp = "all" }) end
            log("PERF bisect group all " .. (flag and "ON (deferring all 8 groups to +600s on load)" or "OFF"))
            if flag then return "[AiLive perf bisect ALL ON (deferring all 8 groups to +600s on next load). Save+load to measure; /perf bisect off to clear.]" end
            return "[AiLive perf bisect ALL OFF.]"
        end
        return bisectStatusText()
    end
    if rawGrp == "counts" then
        if on ~= nil then
            A.PERF.bisectCounts = (on == true)
            if A.EmitUi then pcall(A.EmitUi, "perf_bisect", { on = A.PERF.bisectCounts and 1 or 0, grp = "counts" }) end
            log("PERF bisect counts " .. (A.PERF.bisectCounts and "ON (+300s fire-count witness on load)" or "OFF"))
        end
        if A.PERF.bisectCounts then return "[AiLive perf bisect counts ON (+300s fire-count dump on next load). Type /perf bisect counts off to clear.]" end
        return "[AiLive perf bisect counts OFF. Type /perf bisect counts on to arm +300s fire-count witness.]"
    end
    local canon = canonBisectGroup(rawGrp)
    if canon then
        if on ~= nil then
            local flag = (on == true)
            A.PERF.bisectGroups[canon] = flag and true or nil
            if A.EmitUi then pcall(A.EmitUi, "perf_bisect", { on = flag and 1 or 0, grp = BISECT_MD_KEY[canon] }) end
            log("PERF bisect group " .. canon .. (flag and " ON (deferring to +600s on load)" or " OFF"))
        end
        if A.PERF.bisectGroups[canon] then
            return "[AiLive perf bisect group " .. canon .. " ON (deferring to +600s on next load). Type /perf bisect " .. canon .. " off or /perf bisect off to clear.]"
        end
        return "[AiLive perf bisect group " .. canon .. " OFF. Type /perf bisect " .. canon .. " on to defer on next load.]"
    end
    return "[AiLive perf bisect: unknown group '" .. rawGrp .. "'. Groups: galaxy-scan, census, fronts, coalition, governors, combat-watch, aiscripts-wait, listeners, all, counts, status.]"
end

function A.PerfBisectCmd(raw)
    local s = string.lower(tostring(raw or "")):gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ")
    if s == "/perf bisect" then return A.PerfBisect(nil) end
    if s == "/perf bisect status" then return A.PerfBisect(nil, "status") end
    if s == "/perf bisect on" then return A.PerfBisect(true) end
    if s == "/perf bisect off" then return A.PerfBisect(false) end
    local rest = s:match("^/perf bisect%s+(.+)$")
    if rest then
        local grp, mode = rest:match("^(%S+)%s+(%S+)$")
        if grp and (mode == "on" or mode == "off") then return A.PerfBisect(mode == "on", grp) end
        if not rest:find("%s") then return A.PerfBisect(nil, rest) end
    end
    return "[Usage: /perf bisect [on|off|status|all on|off|counts on|off|<group> on|off]. Groups: galaxy-scan, census, fronts, coalition, governors, combat-watch, aiscripts-wait, listeners.]"
end

A.PERF = A.PERF or { on = false, bisect = false, bisectGroups = {}, bisectCounts = false, spikeMs = 8, ring = 20, logEvery = 300 }   -- OFF by default (Ken 2026-11-05)
if type(A.PERF.bisectGroups) ~= "table" then A.PERF.bisectGroups = {} end
if A.PERF.bisectCounts == nil then A.PERF.bisectCounts = false end
A._perf = A._perf or { scopes = {}, events = {}, http = {}, spikes = {}, t0 = nil }
local P = A._perf

local unpack = table.unpack or unpack   -- LuaJIT (Lua 5.1) has neither pack nor table.unpack
local function pack(...) return { n = select("#", ...), ... } end
-- #777 THE CLOCK MUST TICK INSIDE A FRAME. Live (#774): every scope read 0.0 ms - encoding a 6.5 KB card included -
-- because getElapsedTime() is the UI FRAME time, constant while one frame's Lua runs. A profiler on a frame clock reports
-- success and measures nothing. Windows' QueryPerformanceCounter (kernel32, reachable through LuaJIT's ffi.C) is the
-- real thing; os.clock is the fallback. A self-test at load proves the chosen clock advances within a single frame,
-- and if none does, Lua timings are switched OFF and the readout says so - never zeros dressed as data.
local qpc, qpf, clockName, clockErr
do
    local okf, ffi = pcall(require, "ffi")
    if not okf then clockErr = "no ffi: " .. tostring(ffi) else
        local okd, ed = pcall(ffi.cdef, "int QueryPerformanceCounter(int64_t *c); int QueryPerformanceFrequency(int64_t *f);")
        if not okd then clockErr = "cdef: " .. tostring(ed) end
        local b = ffi.new("int64_t[1]")
        -- ffi.C first; else kernel32 loaded by name (the exe may not re-export it)
        for _, lib in ipairs({ "C", "kernel32" }) do
            if not qpc then
                local okL, L = pcall(function() return (lib == "C") and ffi.C or ffi.load(lib) end)
                if okL then
                    local okq, r = pcall(function() return L.QueryPerformanceFrequency(b) end)
                    if okq and r ~= 0 and tonumber(b[0]) and tonumber(b[0]) > 0 then
                        qpf = tonumber(b[0])
                        local LL = L
                        qpc = function() LL.QueryPerformanceCounter(b); return tonumber(b[0]) / qpf end
                        clockName = "QueryPerformanceCounter (" .. lib .. ")"
                    else
                        clockErr = (clockErr and (clockErr .. "; ") or "") .. lib .. ": " .. tostring(r)
                    end
                else
                    clockErr = (clockErr and (clockErr .. "; ") or "") .. lib .. " load: " .. tostring(L)
                end
            end
        end
    end
end
local function frameClock()
    local t
    if getElapsedTime then pcall(function() t = getElapsedTime() end) end
    if not t and GetCurRealTime then pcall(function() t = GetCurRealTime() end) end
    return tonumber(t) or 0
end
-- 896 PERF-CLOCK: the mod's own LuaSocket (aic_http.lua loads socket.core) has gettime(), a wall clock that DOES tick inside a
-- frame (Windows system time, ~1 ms with the game's timer period). Looked up lazily: socket.core may load after this file.
local function socketClock()
    local sc = package and package.loaded and package.loaded["socket.core"]
    if type(sc) == "table" and type(sc.gettime) == "function" then return sc.gettime end
    return nil
end
local function clock()   -- seconds, high resolution
    if qpc then return qpc() end
    local sg = socketClock()
    if sg then return sg() end
    if os and os.clock then return os.clock() end
    return frameClock()
end
if not qpc then clockName = (os and os.clock) and "os.clock" or "frame clock" end
A.PerfClock, A.PerfFrameClock = clock, frameClock
-- pure: does this clock advance within one stretch of work? (a frame clock does not)
function A.PerfClockTicks(clk, work)
    local t0 = clk()
    local x = 0
    for i = 1, (work or 200000) do x = x + i % 7 end
    return clk() > t0, x
end

-- #777c X4's UI sandbox restricts the FFI to the game's own exports and has no ffi.load and no os.clock - live:
-- "Access to FFI function 'QueryPerformanceFrequency' is restricted!". The game exports no clock that ticks inside a
-- frame, so per-call milliseconds CANNOT be measured. What can be, honestly: how often each scope runs and how much work
-- it does, and the length of every update tick it ran in, against the median tick - attribution, not exact cost.
-- (If a ticking clock ever exists, per-call ms are recorded too: PERF.luaTiming.)
-- pure: fold one measurement into a scope's aggregate (ms nil = not measurable)
function A.PerfFold(s, ms, units, err)
    s = s or { calls = 0, ms = 0, max = 0, ewma = 0, units = 0, errors = 0, fN = 0, fMs = 0, fMax = 0 }
    s.calls = s.calls + 1
    if ms then
        s.ms = s.ms + ms
        if ms > s.max then s.max = ms end
        s.ewma = (s.calls == 1) and ms or (s.ewma * 0.8 + ms * 0.2)
        s.timed = true
    end
    s.units = s.units + (tonumber(units) or 0)
    if err then s.errors = s.errors + 1 end
    return s
end
-- pure: fold one update tick (dt ms) into the frame book; `hit` = the scopes that ran during it
function A.PerfTick(st, dt, hit, ringN)
    st.ticks = st.ticks or {}
    st.ticks[#st.ticks + 1] = dt
    while #st.ticks > (ringN or 600) do table.remove(st.ticks, 1) end
    st.tickN = (st.tickN or 0) + 1
    for name in pairs(hit or {}) do
        local s = st.scopes[name]
        if s then
            s.fN, s.fMs = (s.fN or 0) + 1, (s.fMs or 0) + dt
            if dt > (s.fMax or 0) then s.fMax = dt end
        end
    end
end
-- 907 pure: the 5-minute SUMMARY. With a ticking clock (896) each scope's MEASURED ms per call and its share of the wall time
-- since /perf on lead, sorted by total ms; tick attribution (the frames a scope ran in) is only the fallback when per-call
-- time cannot be measured - live 906 it printed "avg 846 ms" for a call that is a few ms, the length of the frame it ran in.
function A.PerfSummaryLine(top, med, nTicks, elapsed)
    local timed, parts, total = false, {}, 0
    for _, e in ipairs(top) do if e[2].timed then timed = true; total = total + (e[2].ms or 0) end end
    if timed then
        table.sort(top, function(a, b) return (a[2].ms or 0) > (b[2].ms or 0) end)
    else
        table.sort(top, function(a, b) return (a[2].fMs or 0) - (a[2].fN or 0) * med > (b[2].fMs or 0) - (b[2].fN or 0) * med end)
    end
    for i = 1, math.min(6, #top) do
        local nm, s = top[i][1], top[i][2]
        if timed then
            parts[#parts + 1] = string.format("%s %d calls %.1f ms total, %.2f ms avg (worst %.1f)", nm, s.calls, s.ms or 0, (s.calls > 0) and ((s.ms or 0) / s.calls) or 0, s.max or 0)
        else
            parts[#parts + 1] = string.format("%s %d calls, %d ticks avg %.1f ms (worst %.1f)", nm, s.calls, s.fN or 0, ((s.fN or 0) > 0) and (s.fMs / s.fN) or 0, s.fMax or 0)
        end
    end
    if #parts == 0 then return nil end
    local share = ""
    if timed and (tonumber(elapsed) or 0) > 0 then
        share = string.format("; AiLive scopes %.1f ms per s (%.2f%% of the time)", total / elapsed, total / (elapsed * 10))
    end
    return "SUMMARY median tick " .. string.format("%.1f", med) .. " ms over " .. tostring(nTicks) .. " ticks" .. share .. "; " .. table.concat(parts, "; ")
end
function A.PerfMedian(list)
    local c = {}
    for i, v in ipairs(list or {}) do c[i] = v end
    if #c == 0 then return 0 end
    table.sort(c)
    return c[math.floor((#c + 1) / 2)]
end
function A.PerfRecord(name, ms, units, err)
    if not A.PERF.on then return end
    P.scopes[name] = A.PerfFold(P.scopes[name], ms, units, err)
    P.hit = P.hit or {}
    P.hit[name] = true
    if ms and ms >= A.PERF.spikeMs then
        table.insert(P.spikes, 1, { n = name, ms = ms, at = clock() })
        while #P.spikes > A.PERF.ring do table.remove(P.spikes) end
    end
end
-- wrap tbl[key] so every call is timed; results and errors pass through untouched (unitsFn may count work done)
function A.PerfWrap(name, tbl, key, unitsFn)
    if type(tbl) ~= "table" or type(tbl[key]) ~= "function" or (P.wrapped and P.wrapped[name]) then return false end
    local orig = tbl[key]
    P.wrapped = P.wrapped or {}
    P.wrapped[name] = true
    tbl[key] = function(...)
        if not A.PERF.on then return orig(...) end
        local timed = A.PERF.luaTiming ~= false
        local t = timed and clock() or 0
        local res = pack(pcall(orig, ...))
        local ms = timed and ((clock() - t) * 1000) or nil
        local units = nil
        if unitsFn and res[1] then pcall(function() units = unitsFn(unpack(res, 2, res.n)) end) end
        A.PerfRecord(name, ms, units, not res[1])
        if not res[1] then error(res[2], 0) end
        return unpack(res, 2, res.n)
    end
    return true
end

-- GEMINI #59 PERF-7: per-frame and 1s poll-tick handler witness (zero clock calls when A.PERF.on is false)
A._perfTick = A._perfTick or { handlers = {}, rootMs = 0, depth = 0, startedAt = nil, lastReportAt = nil, reports = 0, wrapped = {} }
local T = A._perfTick

local function tickClock()
    if type(A._perfTickClock) == "function" then return tonumber(A._perfTickClock()) or 0 end
    if os and type(os.clock) == "function" then return tonumber(os.clock()) or 0 end
    local sg = socketClock()
    if sg then return tonumber(sg()) or 0 end
    if qpc then return tonumber(qpc()) or 0 end
    return frameClock()
end
A.PerfTickClock = tickClock

local function gameTime()
    if type(A._perfGameClock) == "function" then return tonumber(A._perfGameClock()) or 0 end
    if type(A.GameSeconds) == "function" then
        local ok, g = pcall(A.GameSeconds)
        if ok and (tonumber(g) or 0) > 0 then return tonumber(g) end
    end
    return frameClock()
end
A.PerfGameTime = gameTime

function A.PerfTickReset(nowGame)
    T.handlers = {}
    T.rootMs = 0
    T.depth = 0
    local now = tonumber(nowGame) or gameTime()
    T.startedAt = now
    T.lastReportAt = now
    T.reports = 0
end

function A.PerfTickRecord(name, ms, isRoot)
    if not A.PERF.on then return end
    local k = tostring(name or "handler")
    local dur = math.max(0, tonumber(ms) or 0)
    local h = T.handlers[k]
    if not h then
        h = { calls = 0, ms = 0, max = 0 }
        T.handlers[k] = h
    end
    h.calls = h.calls + 1
    h.ms = h.ms + dur
    if dur > h.max then h.max = dur end
    if isRoot then
        T.rootMs = (T.rootMs or 0) + dur
    end
end

function A.PerfTickBegin()
    T.depth = (T.depth or 0) + 1
    return tickClock(), (T.depth == 1)
end

function A.PerfTickEnd(name, t0, isRoot)
    T.depth = math.max(0, (T.depth or 1) - 1)
    local ms = math.max(0, (tickClock() - (tonumber(t0) or 0)) * 1000)
    A.PerfTickRecord(name, ms, isRoot)
    return ms
end

function A.PerfTickCall(name, fn, ...)
    if not A.PERF.on then return fn(...) end
    local t0, isRoot = A.PerfTickBegin()
    local res = pack(pcall(fn, ...))
    A.PerfTickEnd(name, t0, isRoot)
    if not res[1] then error(res[2], 0) end
    return unpack(res, 2, res.n)
end

function A.PerfTickWrapMethod(name, tbl, key)
    if type(tbl) ~= "table" or type(tbl[key]) ~= "function" then return false end
    T.wrapped = T.wrapped or {}
    if T.wrapped[name] then return true end
    local orig = tbl[key]
    T.wrapped[name] = true
    tbl[key] = function(...)
        if not A.PERF.on then return orig(...) end
        return A.PerfTickCall(name, orig, ...)
    end
    return true
end

A.PERF_SLOW_MS = A.PERF_SLOW_MS or 8.0

local POLL_TICK_STEPS = {
    "Player2HeartbeatTick", "EnsureContactIndex", "RemoteCommEnsure", "LogTabsEnsure",
    "FacForceProbeTick", "WarNeedProbeTick", "StratProbeTick", "StratSchedTick",
    "SupplyTick", "LoanTick", "InspectTick", "AssocTick", "NegCarryTick", "DocHydrate",
    "AarTick", "BoardTick", "OrderEndProbeTick", "HudStripTick", "AutobioTick", "EscortProbeTick",
    "FacLedgerEnsure", "PollUpdates", "CardPendingTick", "CardQueueTick",
    "HttpCallbackTick", "FrameWorkTick", "BudgetPersist", "BudgetPersistTick",
    "BudgetFlushNow", "JournalCompactTick", "JournalAppend", "JournalCompact",
    "JournalFlushTick", "JournalFlushNow", "BusFlushTick", "BusFlushNow",
    "OpordFlushTick", "OpordFlushNow", "PlanBudgetPoll", "BrokerResume", "NewsBudgetPoll",
}

local MENU_ONUPDATE = {
    { "onUpdate:hub", "AIC_Hub_Menu" },
    { "onUpdate:comm", "AIC_Comm_Menu" },
    { "onUpdate:terminal", "X4_Terminal_Menu" },
    { "onUpdate:hudstrip", "AIC_Hud_Strip" },
    { "onUpdate:proclaim_card", "AIC_ProclaimCard_Menu" },
    { "onUpdate:sheet", "AIC_Sheet_Menu" },
    { "onUpdate:table", "AIC_Table_Menu" },
}

function A.PerfTickInstall()
    local count = 0
    for _, m in ipairs(MENU_ONUPDATE) do
        if A.PerfTickWrapMethod(m[1], rawget(_G, m[2]), "onUpdate") then count = count + 1 end
    end
    if A.PerfTickWrapMethod("frame:HarnessTick", A, "HarnessTick") then count = count + 1 end
    if A.PerfTickWrapMethod("frame:KeysFrame", A, "KeysFrame") then count = count + 1 end
    for _, step in ipairs(POLL_TICK_STEPS) do
        if A.PerfTickWrapMethod("step:" .. step, A, step) then count = count + 1 end
    end
    return count
end

function A.PerfTickReportLine(st, gameSecs)
    st = st or T
    local rows = {}
    local sumMs = 0
    for name, h in pairs((st and st.handlers) or {}) do
        local ms = tonumber(h.ms) or 0
        sumMs = sumMs + ms
        rows[#rows + 1] = {
            name = tostring(name),
            calls = tonumber(h.calls) or 0,
            ms = ms,
            max = tonumber(h.max) or 0,
        }
    end
    table.sort(rows, function(a, b)
        if a.ms ~= b.ms then return a.ms > b.ms end
        if a.calls ~= b.calls then return a.calls > b.calls end
        return a.name < b.name
    end)
    local parts = {}
    for i = 1, math.min(10, #rows) do
        local r = rows[i]
        parts[#parts + 1] = string.format("%s=%d/%.2f/%.2f", r.name, r.calls, r.ms, r.max)
    end
    local root = tonumber(st and st.rootMs) or 0
    local totalMs = (root > 0) and root or sumMs
    local gs = math.max(0, tonumber(gameSecs) or 0)
    local msPerS = (gs > 0) and (totalMs / gs) or 0
    return string.format("AIC PERF TICK top10 %s | total_ms=%.2f game_s=%.1f lua_ms_per_s=%.3f",
        (#parts > 0) and table.concat(parts, " ") or "none", totalMs, gs, msPerS)
end

function A.PerfTickMaybeReport(nowGame)
    if not A.PERF.on then return nil end
    local now = tonumber(nowGame) or gameTime()
    if not T.startedAt then T.startedAt = now end
    if not T.lastReportAt then T.lastReportAt = T.startedAt; return nil end
    local every = tonumber(A.PERF.logEvery) or 300
    if every <= 0 then every = 300 end
    if (now - T.lastReportAt) < every then return nil end
    T.lastReportAt = now
    T.reports = (T.reports or 0) + 1
    local elapsed = math.max(0.001, now - (T.startedAt or now))
    local line = A.PerfTickReportLine(T, elapsed)
    if line then log(line) end
    return line
end
-- /GEMINI #59 PERF-7
function A.PerfEvent(name, bytes)
    if not A.PERF.on then return end
    local e = P.events[name] or { n = 0, bytes = 0, max = 0 }
    e.n = e.n + 1
    e.bytes = e.bytes + (tonumber(bytes) or 0)
    if (tonumber(bytes) or 0) > e.max then e.max = tonumber(bytes) end
    P.events[name] = e
end
function A.PerfHttp(cls, secs, ok)
    local h = P.http[cls] or { n = 0, secs = 0, max = 0, errors = 0 }
    h.n = h.n + 1
    h.secs = h.secs + secs
    if secs > h.max then h.max = secs end
    if not ok then h.errors = h.errors + 1 end
    P.http[cls] = h
end

-- pure: the readout - rows of { label, text, kind } (kind: head | row | dim)
function A.PerfRows(st, now)
    st = st or P
    local out = {}
    local function head(t) out[#out + 1] = { t, "", "head" } end
    local secs = math.max(1, (tonumber(now) or 0) - (tonumber(st.t0) or 0))
    local med = A.PerfMedian(st.ticks)
    head("LUA SCOPES - how often and how much (the game exposes no clock inside a frame: per-call ms cannot be measured)")
    local tickLabel = (type(rawget(_G, "AIC_HTTP")) == "table") and "active pump ticks (50 ms while HTTP busy)" or "update ticks"
    out[#out + 1] = { tickLabel, string.format("%d ticks | median %.1f ms (%.0f per s) | clock: %s", st.tickN or 0, med, (med > 0) and (1000 / med) or 0, tostring(st.clock or "?")), "row" }
    local names = {}
    for n in pairs(st.scopes or {}) do names[#names + 1] = n end
    table.sort(names, function(a, b)
        local sa, sb = st.scopes[a], st.scopes[b]
        if sa.timed or sb.timed then return (sa.ms or 0) > (sb.ms or 0) end   -- 907 measured ms lead when the clock ticks
        return ((sa.fMs or 0) - (sa.fN or 0) * med) > ((sb.fMs or 0) - (sb.fN or 0) * med)
    end)
    if #names == 0 then out[#out + 1] = { "-", "nothing measured yet", "dim" } end
    for _, n in ipairs(names) do
        local s = st.scopes[n]
        local fr = ((s.fN or 0) > 0) and string.format(" | ran in %d ticks: avg %.1f ms vs median %.1f, worst %.1f", s.fN, s.fMs / s.fN, med, s.fMax) or ""
        local ms = s.timed and string.format(" | %.1f ms measured (max %.1f)", s.ms, s.max) or ""
        out[#out + 1] = { n, string.format("%d calls", s.calls) .. ((s.units > 0) and (" | " .. s.units .. " units") or "") .. fr .. ms
            .. ((s.errors > 0) and (" | " .. s.errors .. " errors") or ""), "row" }
    end
    head("MD -> LUA EVENTS - counts and payload size (MD's own time is not measurable here)")
    local ev = {}
    for n in pairs(st.events or {}) do ev[#ev + 1] = n end
    table.sort(ev, function(a, b) return st.events[a].n > st.events[b].n end)
    if #ev == 0 then out[#out + 1] = { "-", "no events yet", "dim" } end
    for _, n in ipairs(ev) do
        local e = st.events[n]
        out[#out + 1] = { n, string.format("%d events (%.1f per min) | avg %d bytes | max %d", e.n, e.n * 60 / secs, math.floor(e.bytes / e.n), e.max), "row" }
    end
    head("MODEL CALLS - network latency, NOT game-thread time")
    for _, c in ipairs({ "conversation", "background" }) do
        local h = (st.http or {})[c]
        out[#out + 1] = { c, h and string.format("%d calls | avg %.1f s | max %.1f s | %d errors", h.n, h.secs / h.n, h.max, h.errors) or "none yet", h and "row" or "dim" }
    end
    if A.BgAdmitState then
        local bgN, fgN, q = A.BgAdmitState()
        out[#out + 1] = { "now", string.format("%d background running, %d queued, %d conversation turn(s) waiting", bgN, q, fgN), "row" }
    end
    head("SLOW TICKS - over twice the median, and what AiLive ran in them")
    if #(st.spikes or {}) == 0 then out[#out + 1] = { "-", "none", "dim" } end
    for _, s in ipairs(st.spikes or {}) do
        out[#out + 1] = { string.format("%.0f ms", s.ms), (s.what or s.n or "") .. string.format(" (%d s ago)", math.floor((tonumber(now) or 0) - (s.at or 0))), "row" }
    end
    return out
end

-- ---------------------------------------------------------------- the instrumentation (P1 first targets)
local function install()
    P.t0 = P.t0 or clock()
    local n = 0
    local function w(name, tbl, key, uf) if A.PerfWrap(name, tbl, key, uf) then n = n + 1 end end
    w("tracker.parse", A, "TrackerParse", function(s) return type(s) == "table" and #(s.officers or {}) + #(s.ships or {}) or 0 end)
    w("card.encode", A, "EncodeCard", function(s) return type(s) == "string" and #s or 0 end)
    w("memory.recall", A, "SemanticRecall", function(r) return type(r) == "table" and #r or 0 end)
    w("council.prompt", A, "StratCouncilPrompt", function(s) return type(s) == "string" and #s or 0 end)
    w("honours.sweep", A, "HonoursSweep")
    w("corps.officers", A, "CorpsOfficersParse", function(r) return type(r) == "table" and #r or 0 end)
    w("intel.merge", A, "OnWorldEvent")
    local hub = rawget(_G, "AIC_Hub_Menu")
    if hub then
        w("ui.hub.display", hub, "display")
        if type(hub.extraTabs) == "table" then
            for tab, _ in pairs(hub.extraTabs) do w("ui.hub." .. tostring(tab), hub.extraTabs, tab) end
        end
    end
    local strip = rawget(_G, "AIC_Hud_Strip")
    if strip then w("ui.hudstrip.display", strip, "display") end
    local term = rawget(_G, "X4_Terminal_Menu")
    if term then w("ui.comm.display", term, "display") end
    -- 907 the per-frame hooks: a menu's onUpdate runs every frame it is open (the event handlers are timed by aic_health)
    if hub then w("ui.hub.update", hub, "onUpdate") end
    if term then w("ui.comm.update", term, "onUpdate") end
    if strip then w("ui.hudstrip.update", strip, "onUpdate") end
    local tickN = A.PerfTickInstall and A.PerfTickInstall() or 0
    n = n + tickN
    -- model calls: latency by class, measured from the call to its reply (admission wait included)
    if type(A.SendDirect) == "function" and not P.httpWrapped then
        P.httpWrapped = true
        local orig = A.SendDirect
        A.SendDirect = function(messages, opts, cb)
            if not A.PERF.on or (type(opts) == "table" and opts._admitted) then return orig(messages, opts, cb) end
            local cls = (type(opts) == "table" and opts.bg) and "background" or "conversation"
            local t = clock()
            return orig(messages, opts, function(ok, ...)
                pcall(A.PerfHttp, cls, clock() - t, ok)
                if cb then return cb(ok, ...) end
            end)
        end
        n = n + 1
    end
    log("instrumented " .. n .. " scope(s)")
end

-- MD -> Lua events: an extra listener per event counts it and its payload (the existing listeners are untouched)
local EVENTS = { "AIChat.tracker", "AIChat.ctxrefresh", "AIChat.ctxship", "AIChat.open", "AIChat.strat_picture", "AIChat.battle",
                 "AIChat.world_event", "AIChat.card_loaded", "AIChat.order_end", "AIChat.optrack", "AIChat.corps_officers",
                 "AIChat.truth_fleets", "AIChat.toggles_config", "AIChat.hostile_event" }
if RegisterEvent then
    for _, ev in ipairs(EVENTS) do
        RegisterEvent(ev, function(_, param)
            if not A.PERF.on then return end
            local b = (type(param) == "string") and #param or 0
            pcall(A.PerfEvent, ev, b)
        end)
    end
    local lastLog = 0
    RegisterEvent("aic.http.update", function()
        if not A.PERF.on then return end
        -- #777c the frame book: each tick's length, and which scopes ran in it
        -- #106 Part 3: md/aic_http_pump.xml drops from 50 ms to a 1000 ms idle backstop when AIC_HTTP has no request in flight.
        -- Only fold active pump intervals (busy now, or finishing the last in-flight request on this pulse); clear lastTick/hit
        -- across idle 1 s backstop pulses so idle waits never record bogus 1000 ms SLOW TICKS or inflate s.fMs, while still
        -- allowing the 5-minute SUMMARY check below to run on schedule.
        local ft = frameClock()
        local hc = rawget(_G, "AIC_HTTP")
        local pumpKnown = type(hc) == "table" and type(hc.pendingCount) == "function"
        local busy = (not pumpKnown) or ((tonumber(hc.pendingCount()) or 0) > 0)
        -- GEMINI #59 PERF-2: 200 ms slow-wait pump ticks are intentional backoff, not 50 ms frame stalls
        if busy and pumpKnown and type(hc.pumpMode) == "function" and tonumber(hc.pumpMode()) == 2 then busy = false end
        local activeTick = busy or (P.wasBusy == true)
        P.wasBusy = busy
        if not activeTick then
            P.lastTick = nil
            P.hit = {}
        else
            if P.lastTick then
                local dt = (ft - P.lastTick) * 1000
                if dt > 0 then
                    local hit = P.hit or {}
                    A.PerfTick(P, dt, hit, 600)
                    local med = A.PerfMedian(P.ticks)
                    if #P.ticks >= 30 and dt > 2 * med and dt >= 33 then
                        local w = {}
                        for nm in pairs(hit) do w[#w + 1] = nm end
                        table.sort(w)
                        table.insert(P.spikes, 1, { ms = dt, at = ft, what = (#w > 0) and table.concat(w, ", ") or "no AiLive scope ran" })
                        while #P.spikes > A.PERF.ring do table.remove(P.spikes) end
                    end
                    P.hit = {}
                end
            else
                P.hit = {}
            end
            P.lastTick = busy and ft or nil
        end
        pcall(A.PerfTickMaybeReport)
        if ft - lastLog < A.PERF.logEvery then return end
        lastLog = ft
        if not P.t0 then return end
        local top, totalCalls = {}, 0
        for nm, s in pairs(P.scopes) do
            top[#top + 1] = { nm, s }
            totalCalls = totalCalls + (tonumber(s.calls) or 0)
        end
        if totalCalls <= (tonumber(P.lastSummaryCalls) or 0) then return end
        P.lastSummaryCalls = totalCalls
        local med = A.PerfMedian(P.ticks)
        local line = A.PerfSummaryLine(top, med, #(P.ticks or {}), clock() - (P.onAt or P.t0 or clock()))
        if line then log(line) end
    end)
    RegisterEvent("AIChat.poll", function()
        if not A.PERF.on then return end
        pcall(A.PerfTickMaybeReport)
    end)
end
-- 896 PERF-CLOCK: the self-test runs at load and again on /perf on (socket.core may have loaded since); a ~1 ms clock needs a
-- longer stretch of work to be seen ticking, so the retest uses more
function A.PerfClockRetest(work)
    if not qpc and socketClock() then clockName = "LuaSocket gettime (~1 ms)" end
    local ok = A.PerfClockTicks(clock, work)
    A._perf.clock = clockName .. (ok and "" or " (DOES NOT TICK within a frame - Lua timings OFF)")
    if ok then A.PERF.luaTiming = nil else A.PERF.luaTiming = false end
    return ok
end
local ticks = A.PerfClockRetest(2000000)
if not ticks then A.PERF.luaTiming = false end
pcall(install)
-- the raw pcall text ("attempt to call field 'load' ...") stays off the load line: a log watcher reads it as a fault
-- (the Forge debug watcher confirmed this line as the mod's error, 2026-10-26); it is kept for the DEBUG readout
A._perf.clockErr = clockErr
log("aic_perf.lua loaded - Lua timing clock: " .. A._perf.clock .. (clockErr and " (the high-resolution timer is not reachable from UI Lua here)" or ""))
