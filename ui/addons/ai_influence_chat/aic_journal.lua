-- aic_journal.lua - #871 THE BACKUP JOURNAL (GH #70, Ken 2026-10-26: "do the backup journal, build it yourself").
--
-- The save stays the truth. Every card the mod stores into the save (StoreCard) is ALSO appended to a journal file on disk, one
-- file per playthrough, beside the player's saves. When a load hands back a card the engine damaged (GH #70: the save's string
-- table written with id 0, so the stored text came back as a stray identifier and the card was QUARANTINED), the journal
-- restores the right version, writes it back into the save and tells the player in game what was recovered and what was not.
-- A merely EMPTY card is never filled from the journal; a recomputable index (aic_vec_*) is neither journaled nor reported.
--
-- #871b (adversarial review, verified against X4.exe's imports and the live debuglog): X4's UI Lua has NO io and NO os library,
-- and its FFI reaches only the game's own exports (no kernel32 CreateFile, no ffi.load). What does work with Protected UI off -
-- the mod's own LuaSocket proves it - is package.loadlib; and the game's lua51_64.dll exports luaopen_io. So the io library is
-- loaded from the game's own DLL. Folders cannot be made, so the journal is ONE file per playthrough in the folder above the
-- save folder (Documents\Egosoft\X4\<id>\aic_journal_<playthrough>.jlog). A probe writes and reads back before turning on; with
-- no file access the journal turns off and says why (AI_Influence.JournalStatus), and nothing it does can throw into the game.
--
-- WHICH VERSION (review of #871: game time alone restored cards from a future the player had abandoned by loading). MD starts a
-- new BRANCH on every load and remembers the branch the save was written on as its parent (integers survive GH #70). Every line
-- carries its branch; a "#B" line records each branch's parent and the game time it began. A restore walks the lineage: this
-- branch (any time), then its parent up to the moment this branch began, then the parent's parent up to the moment the parent
-- began, and so on. A sibling branch - an earlier attempt from the same save - is never on that path. With no lineage, no restore.
-- Lines: <game time>\t<branch>\t<token>\t<JSON>\n   and   #B\t<branch>\t<parent>\t<game time it began>\n

local A = rawget(_G, "AI_Influence") or {}
AI_Influence = A

local function log(m) if DebugError then DebugError("[AICHAT][JOURNAL] " .. tostring(m)) end end

local KEEP_NEWEST = 3              -- per card on active branch, always kept by a compaction
local KEEP_HOURS = 48              -- per card, one version per game hour kept within this horizon of newest write
local MAX_VERSIONS = 32            -- #83 PERF-83-S1D: hard per-token cap across all branches (winner + current newest protected)
local MAX_BYTES = 33554432         -- #83 PERF-83-S1D: 32 MiB total compacted journal ceiling (evicts oldest non-essential copies)
local MAX_GROW_BYTES = 16777216    -- #83 PERF-83-S1D: cap #C nextCompact headroom growth at +16 MiB above compacted size
A.JOURNAL_CFG = { KEEP_HOURS = KEEP_HOURS, MAX_VERSIONS = MAX_VERSIONS, MAX_BYTES = MAX_BYTES, MAX_GROW_BYTES = MAX_GROW_BYTES }   -- SETTINGS (aic_tune.lua): read at each compaction
local COMPACT_BYTES = 2097152      -- compact the file once it passes 2 MB
local COMPACT_RETRY = 60           -- wait a real minute between failed replacement attempts
local SLACK = 1                    -- MD sends the branch start as whole seconds
local SKIP = { "^aic_vec_", "^aic_private", "^aic_quar_aic_private", "^aic_shadow_aic_private" }       -- recomputable indexes: never journaled, never reported lost; 1210 (#274) private words live in the save only, so ERASE leaves no copy
-- #898 F7 per-prefix depth: the grounds ledger's shards (aic_harms_v_*/a_*) are not recomputable, so they stay journaled - at a
-- quarter of the depth (45 shards at 48 h each would crowd the file)
A.JOURNAL_PREFIX_H = A.JOURNAL_PREFIX_H or { ["^aic_harms_"] = 12 }
local J = A._journal or { on = false, why = "not started", pending = {}, appends = 0, deduped = 0, lastJson = {}, restored = {}, lost = {} }
A._journal = J
A.JOURNAL_COMPACT_BUDGET_MS = A.JOURNAL_COMPACT_BUDGET_MS or 3.5
A.JOURNAL_FLUSH_INTERVAL_S = A.JOURNAL_FLUSH_INTERVAL_S or 5.0
A.JOURNAL_FLUSH_BYTES = A.JOURNAL_FLUSH_BYTES or 49152
A._journalCompactPaced = (A._journalCompactPaced == true)
A._journalAppendPaced = (A._journalAppendPaced == true)
function A.SetJournalCompactPaced(on)
    A._journalCompactPaced = (on == true)
    return A._journalCompactPaced
end
function A.SetJournalAppendPaced(on)
    A._journalAppendPaced = (on == true)
    if not A._journalAppendPaced and type(A.JournalFlushNow) == "function" then
        pcall(A.JournalFlushNow, true)
    end
    return A._journalAppendPaced
end

local function jClock()
    if A._frameBudgetClock then
        local ok, t = pcall(A._frameBudgetClock)
        if ok and tonumber(t) then return tonumber(t) end
    end
    local okR, rt = pcall(function() return GetCurRealTime and GetCurRealTime() end)
    if okR and tonumber(rt) then return tonumber(rt) end
    return (os and os.clock and os.clock()) or 0
end

local function jPerf()
    if A.PERF and A.PERF.on and A.PerfTickBegin and A.PerfTickEnd then return A end
    return nil
end

local function jSlowLog(phase, ms, bytes)
    local thr = tonumber(A.PERF_SLOW_MS) or 8.0
    if (tonumber(ms) or 0) > thr and DebugError then
        DebugError(string.format("[AICHAT][PERF] AIC PERF SLOW %s ms=%.2f bytes=%d file_bytes=%d",
            tostring(phase), tonumber(ms) or 0, math.floor(tonumber(bytes) or 0), math.floor(tonumber(J.size) or 0)))
    end
end

local function flushAppendHandle(closeToo)
    local fh = J.appendFh
    if not fh then
        J.appendFhPath, J.appendDirty, J.appendBufBytes = nil, false, 0
        return true
    end
    local pf = jPerf()
    if J.appendDirty and type(fh.flush) == "function" then
        local flushed, flushErr
        if pf then
            local t0, isRoot = pf.PerfTickBegin()
            local okF, rF, errF = pcall(fh.flush, fh)
            local fMs = pf.PerfTickEnd("journal:append_flush", t0, isRoot) or 0
            jSlowLog("journal:append_flush", fMs, J.appendBufBytes or 0)
            flushed = okF and (rF == true)
            flushErr = okF and errF or rF
        else
            local okF, rF, errF = pcall(fh.flush, fh)
            flushed = okF and (rF == true)
            flushErr = okF and errF or rF
        end
        if not flushed then
            pcall(fh.close, fh)
            J.appendFh, J.appendFhPath, J.appendDirty, J.appendBufBytes = nil, nil, false, 0
            J.writeBlocked = "journal flush failed: " .. tostring(flushErr)
            log("flush FAILED: " .. J.writeBlocked)
            return false, J.writeBlocked
        end
        J.appendDirty = false
        J.appendBufBytes = 0
        J.appendLastFlush = jClock()
    end
    if closeToo == true then
        J.appendFh, J.appendFhPath, J.appendDirty, J.appendBufBytes = nil, nil, false, 0
        local closed, closeErr
        if pf then
            local t0, isRoot = pf.PerfTickBegin()
            local okC, rC, errC = pcall(fh.close, fh)
            local cMs = pf.PerfTickEnd("journal:append_close", t0, isRoot) or 0
            jSlowLog("journal:append_close", cMs, 0)
            closed = okC and (rC == true)
            closeErr = okC and errC or rC
        else
            local okC, rC, errC = pcall(fh.close, fh)
            closed = okC and (rC == true)
            closeErr = okC and errC or rC
        end
        if not closed then
            J.writeBlocked = "journal close failed: " .. tostring(closeErr)
            log("close FAILED: " .. J.writeBlocked)
            return false, J.writeBlocked
        end
    end
    return true
end

function A.JournalFlushTick(nowSec)
    if not J.on or not J.appendFh or not J.appendDirty then return false end
    local t = tonumber(nowSec) or jClock()
    local interval = tonumber(A.JOURNAL_FLUSH_INTERVAL_S) or 5.0
    local softBytes = tonumber(A.JOURNAL_FLUSH_BYTES) or 49152
    local last = tonumber(J.appendLastFlush) or 0
    if (J.appendBufBytes or 0) < softBytes and t >= last and (t - last) < interval then
        return false
    end
    return flushAppendHandle(false) == true
end

function A.JournalFlushNow(closeToo)
    if not J.appendFh then return false end
    if not J.appendDirty and not closeToo then return false end
    return flushAppendHandle(closeToo == true) == true
end

local function closeCompactJob()
    local job = J.compactJob
    if job and job.st and job.st.fh then
        pcall(function() job.st.fh:close() end)
        job.st.fh = nil
    end
    J.compactJob = nil
end

local function uiBusy()
    local term = rawget(_G, "X4_Terminal_Menu")
    if type(term) == "table" and term.active then return true end
    local hub = rawget(_G, "AIC_Hub_Menu")
    if type(hub) == "table" and hub.active then return true end
    return false
end

local function now()
    local ok, t = pcall(function() return GetCurTime and GetCurTime() end)
    return (ok and tonumber(t)) or 0
end
local function safe(token) return (tostring(token):gsub("[^%w_%-]", "_")) end
local function skip(token)
    for _, pat in ipairs(SKIP) do if tostring(token):match(pat) then return true end end
    return false
end

-- ---- file access: the io library, from the game's own lua51_64.dll when the sandbox has none -----------------------------
local function ioLib()
    if type(io) == "table" and type(io.open) == "function" then return io, "io" end
    if A._journalLoadlibOverride then return A._journalLoadlibOverride() end   -- the gate's hook (lupa cannot load X4's DLL)
    if type(package) == "table" and type(package.loadlib) == "function" then
        for _, p in ipairs({ "lua51_64.dll", ".\\lua51_64.dll" }) do
            local ok, f = pcall(package.loadlib, p, "luaopen_io")
            if ok and type(f) == "function" then
                local ok2, lib = pcall(f)
                if ok2 and type(lib) == "table" and type(lib.open) == "function" then return lib, "loadlib(" .. p .. ")" end
            end
        end
    end
    return nil, "no io (package.loadlib " .. ((type(package) == "table" and type(package.loadlib) == "function") and "found nothing" or "unavailable") .. ")"
end

local function saveFolder()
    if A._journalFolderOverride then return A._journalFolderOverride end   -- the gate's test hook
    local okf, ffi = pcall(require, "ffi")
    if not okf then return nil end
    pcall(ffi.cdef, "const char* GetSaveFolderPath(void);")   -- a game export (vanilla gameoptions.lua declares it)
    local ok, p = pcall(function() return ffi.string(ffi.C.GetSaveFolderPath()) end)
    if ok and p and p ~= "" then return p end
    return nil
end
local function parent(p) return (tostring(p):gsub("[/\\]+$", ""):match("^(.*)[/\\][^/\\]+$")) end

local function fread(path)
    if J.path and path == J.path and J.appendDirty then flushAppendHandle(false) end
    local f = J.io.open(path, "rb"); if not f then return nil end
    local s = f:read("*a"); f:close(); return s
end
-- GEMINI AGENT-WAYS SPEC-P2-API-2: read-only bounded file read via journal ioLib (e.g. Player2 api.port)
function A.JournalReadText(path, maxBytes)
    if type(path) ~= "string" or path == "" then return nil end
    local lib = (J and J.io) or ioLib()
    if not (type(lib) == "table" and type(lib.open) == "function") then return nil end
    if J and not J.io then J.io = lib end
    local okF, f = pcall(lib.open, path, "rb")
    if not (okF and f) then return nil end
    local lim = math.max(1, math.min(4096, tonumber(maxBytes) or 256))
    local okR, s = pcall(f.read, f, lim)
    pcall(f.close, f)
    return (okR and type(s) == "string") and s or nil
end
local function fwrite(path, s, mode)
    local f, openErr = J.io.open(path, mode or "wb")
    if not f then return false, openErr, false end
    local wrote, writeErr = f:write(s)
    local closed, closeErr = f:close()
    if not wrote then return false, writeErr, true end
    if closed ~= true then return false, closeErr, true end
    return true
end
local function fwriteAppendTimed(path, line)
    local pf = jPerf()
    if not pf then return fwrite(path, line, "ab") end
    local tOpen, rOpen = pf.PerfTickBegin()
    local f, openErr = J.io.open(path, "ab")
    local msOpen = pf.PerfTickEnd("journal:append_open", tOpen, rOpen) or 0
    jSlowLog("journal:append_open", msOpen, 0)
    if not f then return false, openErr, false end

    local tWrite, rWrite = pf.PerfTickBegin()
    local wrote, writeErr = f:write(line)
    local msWrite = pf.PerfTickEnd("journal:append_write", tWrite, rWrite) or 0
    jSlowLog("journal:append_write", msWrite, #line)

    local tClose, rClose = pf.PerfTickBegin()
    local closed, closeErr = f:close()
    local msClose = pf.PerfTickEnd("journal:append_close", tClose, rClose) or 0
    jSlowLog("journal:append_close", msClose, 0)

    if not wrote then return false, writeErr, true end
    if closed ~= true then return false, closeErr, true end
    return true
end
local function appendLinePaced(path, line)
    if J.appendFh and J.appendFhPath ~= path then
        local okFl, errFl = flushAppendHandle(true)
        if not okFl then return false, errFl, true end
    end
    local pf = jPerf()
    if not J.appendFh then
        local f, openErr
        if pf then
            local t0, isRoot = pf.PerfTickBegin()
            f, openErr = J.io.open(path, "ab")
            local ms = pf.PerfTickEnd("journal:append_open", t0, isRoot) or 0
            jSlowLog("journal:append_open", ms, 0)
        else
            f, openErr = J.io.open(path, "ab")
        end
        if not f then return false, openErr, false end
        if type(f.setvbuf) == "function" then pcall(f.setvbuf, f, "full", 65536) end
        J.appendFh = f
        J.appendFhPath = path
        J.appendDirty = false
        J.appendBufBytes = 0
        J.appendLastFlush = jClock()
    end
    local fh = J.appendFh
    local wrote, writeErr
    if pf then
        local t0, isRoot = pf.PerfTickBegin()
        wrote, writeErr = fh:write(line)
        local ms = pf.PerfTickEnd("journal:append_write", t0, isRoot) or 0
        jSlowLog("journal:append_write", ms, #line)
    else
        wrote, writeErr = fh:write(line)
    end
    if not wrote then
        pcall(fh.close, fh)
        J.appendFh, J.appendFhPath, J.appendDirty, J.appendBufBytes = nil, nil, false, 0
        return false, writeErr, true
    end
    if not J.appendDirty then
        J.appendDirty = true
        local t = jClock()
        local interval = tonumber(A.JOURNAL_FLUSH_INTERVAL_S) or 5.0
        local last = tonumber(J.appendLastFlush) or 0
        if last <= 0 or (t - last) >= interval then
            J.appendLastFlush = t
        end
    end
    J.appendBufBytes = (J.appendBufBytes or 0) + #line
    return true
end

local function realNow()
    return tonumber(GetCurRealTime and GetCurRealTime()) or now()
end

local function replaceJournal(text)
    if J.appendFh then
        local okFl, errFl = flushAppendHandle(true)
        if not okFl then return false, errFl end
    end
    local http = rawget(_G, "AIC_HTTP")
    local native = http and http.aicnet and http.aicnet()
    if not native or not native.journal_replace then return false, "safe replacement unavailable" end
    return native.journal_replace(J.path, text)
end

-- pure: the journal text -> { cards = { token = { {t, b, js}, ... } }, heads = { branch = { p, at } }, nextCompact = n|nil }
function A.JournalParse(s, headersOnly)
    local cards, heads, nextCompact = {}, {}, nil
    local text = tostring(s or "")
    local offset = 1
    while true do
        local newline = text:find("\n", offset, true)
        if not newline then break end
        local line = text:sub(offset, newline - 1)
        offset = newline + 1
        local nc = tonumber(line:match("^#C\t(%d+)$"))
        if nc and nc >= COMPACT_BYTES and nc < math.huge then
            nextCompact = nc
        else
            local b, p, at = line:match("^#B\t(%d+)\t(%d+)\t([%d%.%-]+)$")
            at = tonumber(at)
            if b and at and at >= 0 and at < math.huge then
                heads[b] = { p = p, at = at }
            elseif not headersOnly then
                local t, br, tok, js = line:match("^([%d%.%-]+)\t(%d+)\t([^\t]+)\t(.+)$")
                t = tonumber(t)
                if t and t >= 0 and t < math.huge then
                    local versions = cards[tok] or {}
                    versions[#versions + 1] = { t = t, b = br, js = js }
                    cards[tok] = versions
                end
            end
        end
    end
    return { cards = cards, heads = heads, nextCompact = nextCompact }
end

-- #83 PERF-83-S1C: stream startup in 64 KB chunks so a large journal does not allocate a single multi-hundred-MB string
-- just to read #B/#C headers, byte size and trailing newline.
local STARTUP_CHUNK = 65536
local function scanStartup(path)
    if J.path and path == J.path and J.appendDirty then flushAppendHandle(false) end
    local f = J.io.open(path, "rb")
    if not f then return { size = 0, heads = {}, nextCompact = nil, endsNl = true } end
    local heads, nextCompact, size, lastByte = {}, nil, 0, nil
    local atLineStart, hdrBuf = true, nil
    local function handleHeader(line)
        local nc = tonumber(line:match("^#C\t(%d+)$"))
        if nc and nc >= COMPACT_BYTES and nc < math.huge then
            nextCompact = nc
            return
        end
        local b, p, at = line:match("^#B\t(%d+)\t(%d+)\t([%d%.%-]+)$")
        at = tonumber(at)
        if b and at and at >= 0 and at < math.huge then heads[b] = { p = p, at = at } end
    end
    local okFirst, firstChunk = pcall(f.read, f, STARTUP_CHUNK)
    if not okFirst then
        f:close()
        local cur = fread(path) or ""
        local parsed = A.JournalParse(cur, true)
        return { size = #cur, heads = parsed.heads, nextCompact = parsed.nextCompact, endsNl = (#cur == 0 or cur:byte(#cur) == 10) }
    end
    local chunk = firstChunk
    while type(chunk) == "string" and #chunk > 0 do
        size = size + #chunk
        lastByte = chunk:byte(#chunk)
        local pos, n = 1, #chunk
        while pos <= n do
            local nl = chunk:find("\n", pos, true)
            if hdrBuf ~= nil then
                if nl then
                    handleHeader(hdrBuf .. chunk:sub(pos, nl - 1))
                    hdrBuf, atLineStart, pos = nil, true, nl + 1
                else
                    hdrBuf = (#hdrBuf + (n - pos + 1) <= 256) and (hdrBuf .. chunk:sub(pos)) or nil
                    atLineStart = false
                    break
                end
            elseif atLineStart then
                if chunk:byte(pos) == 35 then
                    if nl then
                        handleHeader(chunk:sub(pos, nl - 1))
                        atLineStart, pos = true, nl + 1
                    else
                        hdrBuf = (n - pos + 1 <= 256) and chunk:sub(pos) or nil
                        atLineStart = false
                        break
                    end
                elseif nl then
                    atLineStart, pos = true, nl + 1
                else
                    atLineStart = false
                    break
                end
            elseif nl then
                atLineStart, pos = true, nl + 1
            else
                break
            end
        end
        chunk = f:read(STARTUP_CHUNK)
    end
    f:close()
    return { size = size, heads = heads, nextCompact = nextCompact, endsNl = (size == 0 or lastByte == 10) }
end

-- #83 PERF-83-S1D: stream '\n'-terminated lines in 64 KB chunks with byte offsets so neither compaction nor quarantine
-- recovery ever allocates a multi-hundred-MB read("*a") string on a real journal file.
-- -> bytes read, complete, err. CLAUDE build 1056 (#83 review P1): a read error used to end the loop like EOF and report a
-- complete scan, so compaction rewrote a 2.9 MB journal from a partial read and lost a card's only record. err is set only
-- for a real read failure (a missing file is not one).
local function streamLines(path, onLine)
    if J.path and path == J.path and J.appendDirty then flushAppendHandle(false) end
    local f = J.io.open(path, "rb")
    if not f then return 0, false end
    local total
    if type(f.seek) == "function" then
        local okS, sz = pcall(f.seek, f, "end")
        if okS and tonumber(sz) then total = tonumber(sz); pcall(f.seek, f, "set", 0) end
    end
    local okFirst, firstChunk = pcall(f.read, f, STARTUP_CHUNK)
    if not okFirst then
        f:close()
        local cur = fread(path)
        if cur == nil then return 0, false, "read failed: " .. tostring(firstChunk) end
        if cur == "" then return 0, true end
        local offset = 1
        while true do
            local nl = cur:find("\n", offset, true)
            if not nl then break end
            local cont = onLine(cur:sub(offset, nl - 1), offset - 1)
            offset = nl + 1
            if cont == false then break end
        end
        return #cur, false
    end
    local carry, filePos, lineStart = "", 0, 0
    local chunk = firstChunk
    while type(chunk) == "string" and #chunk > 0 do
        filePos = filePos + #chunk
        local buf = (carry ~= "") and (carry .. chunk) or chunk
        local pos = 1
        while true do
            local nl = buf:find("\n", pos, true)
            if not nl then break end
            local line = buf:sub(pos, nl - 1)
            local step = #line + 1
            local okCb, cont = pcall(onLine, line, lineStart)
            lineStart = lineStart + step
            pos = nl + 1
            if not okCb then f:close(); error(cont) end
            if cont == false then f:close(); return filePos, true end
        end
        carry = (pos <= #buf) and buf:sub(pos) or ""
        local okR, c, rerr = pcall(f.read, f, STARTUP_CHUNK)
        if not okR or (c == nil and rerr ~= nil) then
            f:close()
            return filePos, false, "read error at byte " .. filePos .. ": " .. tostring(okR and rerr or c)
        end
        chunk = c
    end
    f:close()
    if total and filePos < total then return filePos, false, "short read: " .. filePos .. " of " .. total .. " bytes" end
    return filePos, true
end

local function parseHeaderLine(line, heads)
    if line:byte(1) ~= 35 then return false end
    if line:match("^#C\t(%d+)$") then return true end
    local b, p, at = line:match("^#B\t(%d+)\t(%d+)\t([%d%.%-]+)$")
    at = tonumber(at)
    if b and at and at >= 0 and at < math.huge then heads[b] = { p = p, at = at } end
    return true
end

local function parseRecordPrefix(line)
    local t1 = line:find("\t", 1, true)
    if not t1 then return nil end
    local t2 = line:find("\t", t1 + 1, true)
    if not t2 then return nil end
    local t3 = line:find("\t", t2 + 1, true)
    if not t3 or t3 >= #line then return nil end
    local t = tonumber(line:sub(1, t1 - 1))
    if not (t and t >= 0 and t < math.huge) then return nil end
    local br = line:sub(t1 + 1, t2 - 1)
    if not br:match("^%d+$") then return nil end
    local tok = line:sub(t2 + 1, t3 - 1)
    if tok == "" then return nil end
    return t, br, tok, t3
end

local function recordJson(v)
    if not v then return nil end
    if v.js ~= nil then return v.js end
    if not (v.off and v.len and J.path) then return nil end
    if J.appendDirty then flushAppendHandle(false) end
    local f = J.io.open(J.path, "rb")
    if not f then return nil end
    if type(f.seek) ~= "function" then f:close(); return nil end
    local okS, pos = pcall(f.seek, f, "set", v.off)
    if not okS or not pos then f:close(); return nil end
    local okR, js = pcall(f.read, f, v.len)
    f:close()
    return okR and type(js) == "string" and js or nil
end

local function loadRecoverIndex(path)
    if J.path and path == J.path and J.appendDirty then flushAppendHandle(false) end
    local cards, heads = {}, {}
    local probe = J.io.open(path, "rb")
    local canSeek = probe and type(probe.seek) == "function" or false
    if probe then probe:close() end
    local _, idxDone, idxErr = streamLines(path, function(line, lineStart)
        if not parseHeaderLine(line, heads) then
            local t, br, tok, tab3 = parseRecordPrefix(line)
            if t then
                local L = cards[tok] or {}
                if canSeek then
                    L[#L + 1] = { t = t, b = br, off = lineStart + tab3, len = #line - tab3 }
                else
                    L[#L + 1] = { t = t, b = br, js = line:sub(tab3 + 1) }
                end
                cards[tok] = L
            end
        end
    end)
    -- CLAUDE build 1057 (#83 review P1 on 1056): a partial index is never kept - it restored v1 while v2 sat on disk, and the
    -- cached copy kept answering v1 after the reads recovered. No index now; the next recovery reads the file again.
    if idxErr then return nil, idxErr end
    return { cards = cards, heads = heads }
end

-- ---- start ---------------------------------------------------------------------------------------------------------------
-- MD sends 'id=<playthrough>|t=<game time the branch began>|b=<branch>|p=<parent branch>' on every load and on request.
local function start(param)
    local s = tostring(param or "")
    local id = s:match("id=(%d+)") or s:match("^(%d+)$")
    local b, p, at = s:match("|b=(%d+)"), s:match("|p=(%d+)"), tonumber(s:match("|t=([%d%.]+)"))
    if not id or id == "0" then J.clockReady=false; J.on = false; J.why = "no playthrough id"; J.pending = {}; log("off: " .. J.why) return end
    if not b then J.clockReady=false; J.on = false; J.why = "no branch from MD"; J.pending = {}; log("off: " .. J.why) return end
    if J.on and J.playId == id and J.branch == b then return end
    pcall(flushAppendHandle, true)
    closeCompactJob()
    J.writeBlocked, J.appendWarning, J.compactWarning, J.compactRetryAfter, J.nextCompact = nil, nil, nil, nil, nil
    J.compactDue, J.lastJson, J.deduped = nil, {}, 0
    J.playId, J.branch, J.parent, J.branchAt = id, b, p or "0", at or 0
    -- CC1: keep only lineage headers from the startup read; age queries never read files.
    J.clockReady=b~="0"; J.clockHeads={}
    J.clockParent=p~=nil and at~=nil and at>=0 and at<math.huge
    local lib, how = ioLib()
    if not lib then J.on = false; J.why = "no file access: " .. tostring(how); J.pending = {}; log("off: " .. J.why) return end
    J.io = lib
    local sf = saveFolder()
    if not sf then J.on = false; J.why = "save folder unknown"; J.pending = {}; log("off: " .. J.why) return end
    local dir = parent(sf) or sf
    local path = dir .. "\\aic_journal_" .. safe(id) .. ".jlog"
    local probe = dir .. "\\aic_journal_probe.txt"
    local stamp = "probe " .. b .. " " .. tostring(now())
    if not (fwrite(probe, stamp) and fread(probe) == stamp) then
        J.on = false; J.why = "cannot write beside the saves (" .. how .. ", " .. dir .. ")"; J.pending = {}; log("off: " .. J.why) return
    end
    J.path, J.how, J.on, J.why, J.index = path, how, true, "ok", nil
    local meta = scanStartup(path)
    J.clockHeads = meta.heads
    J.size = meta.size
    J.nextCompact = meta.nextCompact
    local maxB = tonumber(A.JOURNAL_CFG.MAX_BYTES) or MAX_BYTES
    if maxB and maxB > 0 then
        local capLim = math.max(math.floor(maxB * 1.5), COMPACT_BYTES)
        if J.nextCompact and J.nextCompact > capLim then J.nextCompact = capLim end
    end
    if meta.size > 0 and not meta.endsNl then
        -- Keep complete records usable. An append here could join the partial line and hide the next record.
        J.writeBlocked = "incomplete journal line"
    elseif not J.clockHeads[b] then
        local head = string.format("#B\t%s\t%s\t%d\n", b, J.parent, math.floor(J.branchAt))
        local wrote, err = fwrite(path, head, "ab")
        if wrote then
            J.size = J.size + #head
            J.clockHeads[b] = { p = J.parent, at = J.branchAt }
        else
            J.writeBlocked = "branch header write failed: " .. tostring(err)
        end
    end
    if J.writeBlocked then log("writes paused: " .. J.writeBlocked) end
    log("on: " .. how .. " -> " .. path .. " (probe written and read back; branch " .. b .. " from " .. J.parent .. " at " .. tostring(J.branchAt)
        .. "; " .. J.size .. " bytes)")
    -- #871c the size, not an append count, decides compaction (live: 4.8 MB, because every /reloadui restarted the count of 200)
    -- #83 PERF-83-S1C: respect persisted #C nextCompact across reloads so a large retained journal does not re-compact on every load.
    if J.size > (J.nextCompact or COMPACT_BYTES) then pcall(A.JournalCompact) end
    local queued = J.pending; J.pending = {}
    for _, q in ipairs(queued) do A.JournalAppend(q[1], q[2], q[3]) end
end
function A.JournalStart(param)
    local ok, err = pcall(start, param)
    if not ok then J.on = false; J.why = "start failed: " .. tostring(err); J.pending = {}; log("off: " .. J.why) end
end

-- ---- write ---------------------------------------------------------------------------------------------------------------
function A.JournalAppend(token, jsonStr, t)
    if skip(token) or type(jsonStr) ~= "string" or jsonStr == "" or jsonStr:find("\n", 1, true) then return false end
    t = t or now()
    local tokKey = safe(token)
    if not J.on then
        if J.why == "not started" and #J.pending < 400 then
            local prev = J.pending[#J.pending]
            if not (prev and safe(prev[1]) == tokKey and prev[2] == jsonStr) then
                J.pending[#J.pending + 1] = { token, jsonStr, t }
            end
        end
        return false
    end
    if J.writeBlocked then return false end
    -- #83 F3: suppress consecutive byte-identical writes for the same token on the active branch (0 disk I/O when unchanged)
    if J.lastJson and J.lastJson[tokKey] == jsonStr then
        J.deduped = (J.deduped or 0) + 1
        return true
    end
    local line = string.format("%.3f\t%s\t%s\t%s\n", t, J.branch, tokKey, jsonStr)
    local pf = jPerf()
    local writeFn = (A._journalAppendPaced == true) and appendLinePaced or fwriteAppendTimed
    local ok, wrote, err, mayBePartial
    if pf then
        local t0, isRoot = pf.PerfTickBegin()
        ok, wrote, err, mayBePartial = pcall(writeFn, J.path, line)
        local ms = pf.PerfTickEnd("journal:append", t0, isRoot) or 0
        jSlowLog("journal:append", ms, #line)
    else
        ok, wrote, err, mayBePartial = pcall(writeFn, J.path, line)
    end
    if not (ok and wrote) then
        local detail = "journal append failed: " .. tostring(ok and err or wrote)
        -- An open refusal never touched the file. After a write/close failure the next append could join a partial line.
        if mayBePartial or not ok then J.writeBlocked = detail
        else J.appendWarning = detail end
        log("append FAILED for " .. tostring(token) .. ": " .. detail)
        return false
    end
    J.appendWarning = nil
    J.lastJson = J.lastJson or {}
    J.lastJson[tokKey] = jsonStr
    if J.index then local L = J.index.cards[tokKey] or {}; L[#L + 1] = { t = t, b = J.branch, js = jsonStr }; J.index.cards[tokKey] = L end
    J.appends = J.appends + 1
    J.size = (J.size or 0) + #line
    if J.compactJob and (J.compactJob.phase == "select" or J.compactJob.phase == "replace") then
        local tail = J.compactJob.tail
        tail[#tail + 1] = { tok = tokKey, line = line }
    end
    local limit = J.nextCompact or COMPACT_BYTES
    if A._journalCompactPaced == true then
        if J.size > limit then J.compactDue = true end
    elseif J.size > limit then
        if uiBusy() and J.size <= limit * 2 then
            J.compactDue = true
        else
            J.compactDue = nil
            pcall(A.JournalCompact)
        end
    end
    return true
end

local function decodeBackup(js)
    if type(A.DecodeCard) ~= "function" then return nil, "nojson" end
    local ok, card, why = pcall(A.DecodeCard, js)
    if not ok then return nil, "decode error" end
    if type(card) == "table" and why == "ok" then return card end
    return nil, why or "unreadable"
end

local function keepVersions(list, keepH, cutoffs, accept)
    local keep, hours, newest, cutoffIndex = {}, {}, nil, 1
    for _, v in ipairs(list) do
        if #keep >= KEEP_NEWEST and newest - v.t > keepH * 3600 then break end
        local h = math.floor(v.t / 3600)
        local cutoff = cutoffs and cutoffs[cutoffIndex]
        if (#keep < KEEP_NEWEST or (cutoff and v.t <= cutoff) or not hours[h])
            and (not accept or accept(v)) then
            newest = newest or v.t
            keep[#keep + 1] = v
            hours[h] = true
            while cutoffs and cutoffs[cutoffIndex] and v.t <= cutoffs[cutoffIndex] do
                cutoffIndex = cutoffIndex + 1
            end
        end
    end
    return keep
end

local function tokenKeepHours(token)
    local keepH = tonumber(A.JOURNAL_CFG.KEEP_HOURS) or KEEP_HOURS
    if A.TuneTrimCap then keepH = A.TuneTrimCap("o_journal", keepH) or keepH end   -- before the saved settings land: the setting's most
    if token then   -- #898 F7
        for pat, h in pairs(A.JOURNAL_PREFIX_H or {}) do if tostring(token):match(pat) then keepH = math.min(keepH, tonumber(h) or keepH) end end
    end
    return keepH
end

-- Newest few, then one per game hour and eligible fork, within the existing retention window.
function A.JournalKeep(list, token, cutoffs, verify)
    -- Several writes can share a saved timestamp. Their original append order breaks ties.
    local position = {}
    for i, version in ipairs(list) do position[version] = i end
    table.sort(list, function(a, b)
        if a.t == b.t then return position[a] > position[b] end
        return a.t > b.t
    end)
    local keepH = tokenKeepHours(token)
    local keep = keepVersions(list, keepH, cutoffs)
    if not verify then return keep end
    local retained, needsFallback = {}, false
    for _, v in ipairs(keep) do
        retained[v] = true
        if not verify(v) then needsFallback = true end
    end
    if not needsFallback then return keep end

    -- Preserve the normal slots for old readers and keep a verified fallback for damaged slots.
    for _, v in ipairs(keepVersions(list, keepH, cutoffs, verify)) do retained[v] = true end
    keep = {}
    for _, v in ipairs(list) do
        if retained[v] then keep[#keep + 1] = v end
    end
    return keep
end

-- #83 PERF-83-S1D: keep horizon-bounded versions relative to the journal's global clock, preserving fork cutoffs inside
-- the horizon, active-branch newest, and verified fallbacks when recent slots are corrupt.
local function keepHorizonVersions(list, keepN, floorT, cutoffs, accept)
    local keep, hours, ci = {}, {}, 1
    for _, v in ipairs(list) do
        local cut = cutoffs and cutoffs[ci]
        if #keep >= keepN and not cut and v.t < floorT then break end
        local h = math.floor(v.t / 3600)
        local want = (#keep < keepN) or (cut and v.t <= cut) or (v.t >= floorT and not hours[h])
        if want and (not accept or accept(v)) then
            keep[#keep + 1] = v
            hours[h] = true
            while cutoffs and cutoffs[ci] and v.t <= cutoffs[ci] do
                ci = ci + 1
            end
        end
    end
    return keep
end

local function lineageCutoffs(heads, branch, parentB, branchAt)
    local path = {}
    if not branch or branch == "0" then return path end
    path[branch] = math.huge
    local seen = { [branch] = true }
    local p, at, steps = parentB, branchAt, 1
    while p and p ~= "0" and not seen[p] and steps < 64 do
        path[p] = (tonumber(at) or 0) + SLACK
        seen[p] = true
        steps = steps + 1
        local h = heads and heads[p]
        if not h then break end
        p, at = h.p, h.at
    end
    return path
end

local function scanCompactMeta(path)
    local heads, maxT, hasLines = {}, 0, false
    local size, complete, err = streamLines(path, function(line)
        hasLines = true
        if not parseHeaderLine(line, heads) then
            local t = parseRecordPrefix(line)
            if t and t > maxT then maxT = t end
        end
    end)
    return { size = size, heads = heads, maxT = maxT, hasLines = hasLines, complete = complete, err = err }
end

local function deferCompaction(reason)
    J.compactWarning = "compaction deferred: " .. tostring(reason)
    J.compactRetryAfter = realNow() + COMPACT_RETRY
    log(J.compactWarning)
    return false
end

local function compactSelectToken(tok, list, heads, onPath, cutoffs, journalNewest, maxVers, verify, verified, allKept)
    if skip(tok) then return 0 end   -- 1210: what is no longer journaled leaves the file at its next rewrite
    local keepH = tokenKeepHours(tok)
    local floorT = journalNewest - keepH * 3600
    local winner = A.JournalPick(list, heads, J.branch, J.parent, J.branchAt, verify)
    local byB = {}
    for _, v in ipairs(list) do
        byB[v.b] = byB[v.b] or {}
        byB[v.b][#byB[v.b] + 1] = v
    end
    local tokKept, newestCur = {}, nil
    for b, bl in pairs(byB) do
        table.sort(bl, function(a, b2)
            if a.t == b2.t then return a.seq > b2.seq end
            return a.t > b2.t
        end)
        if b == J.branch then newestCur = bl[1] end
        local bCuts = {}
        for _, c in ipairs(cutoffs[b] or {}) do
            if c >= floorT then bCuts[#bCuts + 1] = c end
        end
        if onPath[b] and onPath[b] < math.huge then
            local have = false
            for _, c in ipairs(bCuts) do if c == onPath[b] then have = true break end end
            if not have then
                bCuts[#bCuts + 1] = onPath[b]
                table.sort(bCuts, function(x, y) return x > y end)
            end
        end
        if onPath[b] or bl[1].t >= floorT or #bCuts > 0 then
            local keepN = (b == J.branch) and KEEP_NEWEST or ((bl[1].t >= floorT) and 1 or 0)
            local bKept = keepHorizonVersions(bl, keepN, floorT, bCuts)
            local retained, needsFallback = {}, false
            for _, v in ipairs(bKept) do
                retained[v] = true
                if not verify(v) then needsFallback = true end
            end
            if needsFallback then
                for _, v in ipairs(keepHorizonVersions(bl, keepN, floorT, bCuts, verify)) do retained[v] = true end
                bKept = {}
                for _, v in ipairs(bl) do
                    if retained[v] then bKept[#bKept + 1] = v end
                end
            end
            for _, v in ipairs(bKept) do tokKept[#tokKept + 1] = v end
        end
    end
    table.sort(tokKept, function(a, b2)
        if a.t == b2.t then return a.seq > b2.seq end
        return a.t > b2.t
    end)
    if #tokKept > maxVers then
        local must, curCount, trimmed = {}, 0, {}
        if winner then
            local seen = false
            for _, v in ipairs(tokKept) do if v == winner then seen = true break end end
            if not seen then tokKept[#tokKept + 1] = winner end
            must[winner] = true
        end
        for _, v in ipairs(tokKept) do
            if v.b == J.branch and curCount < KEEP_NEWEST then
                must[v] = true
                curCount = curCount + 1
            end
        end
        for _, v in ipairs(tokKept) do if must[v] then trimmed[#trimmed + 1] = v end end
        for _, v in ipairs(tokKept) do
            if #trimmed >= maxVers then break end
            if not must[v] then trimmed[#trimmed + 1] = v end
        end
        tokKept = trimmed
    end
    local added = 0
    for _, v in ipairs(tokKept) do
        local line = string.format("%.3f\t%s\t%s\t%s\n", v.t, v.b, tok, v.js)
        local prot = (v == winner) or (newestCur and v == newestCur and verified[v] ~= false)
        allKept[#allKept + 1] = { v = v, tok = tok, line = line, prot = prot, ok = verified[v] ~= false }
        added = added + #line
    end
    return added
end

local function compactFinalizeAndReplace(metaSize, out, allKept, totalRecBytes, tail)
    local maxBytes = tonumber(A.JOURNAL_CFG.MAX_BYTES) or MAX_BYTES
    local headerBytes = 0
    for _, h in ipairs(out) do headerBytes = headerBytes + #h end
    if maxBytes and maxBytes > 0 and (headerBytes + 32 + totalRecBytes) > maxBytes then
        local evict = {}
        for _, rec in ipairs(allKept) do
            if not rec.prot then evict[#evict + 1] = rec end
        end
        table.sort(evict, function(a, b)
            if a.ok ~= b.ok then return not a.ok end
            if a.v.t == b.v.t then return a.v.seq < b.v.seq end
            return a.v.t < b.v.t
        end)
        local dropped = {}
        for _, rec in ipairs(evict) do
            if (headerBytes + 32 + totalRecBytes) <= maxBytes then break end
            dropped[rec] = true
            totalRecBytes = totalRecBytes - #rec.line
        end
        if next(dropped) ~= nil then
            local kept = {}
            for _, rec in ipairs(allKept) do
                if not dropped[rec] then kept[#kept + 1] = rec end
            end
            allKept = kept
        end
    end

    -- Write older versions first, so JournalPick sees the latest append last on a tie.
    table.sort(allKept, function(a, b)
        if a.v.t == b.v.t then return a.v.seq < b.v.seq end
        return a.v.t < b.v.t
    end)
    local after, harmsB = #allKept, 0
    for _, rec in ipairs(allKept) do
        out[#out + 1] = rec.line
        if tostring(rec.tok):match("^aic_harms_") then harmsB = harmsB + #rec.line end
    end
    for _, extra in ipairs(tail or {}) do
        out[#out + 1] = extra.line
        after = after + 1
        if tostring(extra.tok):match("^aic_harms_") then harmsB = harmsB + #extra.line end
    end

    local body = table.concat(out)
    local maxGrow = tonumber(A.JOURNAL_CFG.MAX_GROW_BYTES) or MAX_GROW_BYTES
    local nextLim = math.max(COMPACT_BYTES, math.min(math.floor((#body + 32) * 1.5), #body + 32 + maxGrow))
    local text = string.format("#C\t%d\n", nextLim) .. body
    local called, replaced, err = pcall(replaceJournal, text)
    if not called or not replaced then return false, (called and err or replaced) end
    J.compactWarning, J.compactRetryAfter, J.compactDue, J.purge = nil, nil, nil, nil
    J.index = nil
    J.size = #text
    J.nextCompact = math.max(nextLim, #text + COMPACT_BYTES)   -- what is kept may itself be large: never compact on every append
    return true, after, harmsB, #text, metaSize
end

-- 1210 (#274): rewrite the file now, whatever its size, so nothing of a private conversation stays in it
function A.JournalPurge()
    if not J.on then return false end
    J.purge, J.compactDue = true, true
    if A._journalCompactPaced ~= true then return (pcall(A.JournalCompact)) end
    return true
end

function A.JournalCompact()
    if not J.on or J.writeBlocked or (J.compactRetryAfter and realNow() < J.compactRetryAfter) then return false end
    local meta = scanCompactMeta(J.path)
    if meta and meta.err then return deferCompaction("journal read error in the first scan (" .. tostring(meta.err) .. ") - the journal is kept as it is") end
    if not meta or (meta.size < COMPACT_BYTES and not J.purge) then J.size = meta and meta.size or J.size; return false end
    local heads = meta.heads
    local journalNewest = math.max(now(), meta.maxT or 0)
    local onPath = lineageCutoffs(heads, J.branch, J.parent, J.branchAt)
    local out, cutoffs, maxCut = {}, {}, {}
    for b, h in pairs(heads) do
        local hdr = string.format("#B\t%s\t%s\t%d\n", b, h.p, math.floor(h.at))
        out[#out + 1] = hdr
        if h.p ~= "0" and h.p ~= b then
            local cut = h.at + SLACK
            local forks = cutoffs[h.p] or {}
            forks[#forks + 1] = cut
            cutoffs[h.p] = forks
            if not maxCut[h.p] or cut > maxCut[h.p] then maxCut[h.p] = cut end
        end
    end
    for _, forks in pairs(cutoffs) do table.sort(forks, function(a, b) return a > b end) end

    local cards, before, seq = {}, 0, 0
    local _, scanned, scanErr = streamLines(J.path, function(line)
        if line:byte(1) ~= 35 then
            local t, br, tok, tab3 = parseRecordPrefix(line)
            if t then
                before = before + 1
                seq = seq + 1
                local floorT = journalNewest - tokenKeepHours(tok) * 3600
                local keepBranch = onPath[br] or t >= floorT or (maxCut[br] and maxCut[br] >= floorT)
                if keepBranch then
                    local L = cards[tok] or {}
                    L[#L + 1] = { t = t, b = br, js = line:sub(tab3 + 1), seq = seq }
                    cards[tok] = L
                end
            end
        end
    end)

    if scanErr or scanned == false then
        return deferCompaction("journal read error in the second scan (" .. tostring(scanErr or "incomplete") .. ") - the journal is kept as it is")
    end
    local totalRecBytes = 0
    local verified, decoderUnavailable = {}, false
    local function verify(v)
        if verified[v] == nil then
            local card, why = decodeBackup(v.js)
            verified[v] = card ~= nil
            if why == "nojson" then decoderUnavailable = true end
        end
        return verified[v]
    end

    local maxVers = math.max(KEEP_NEWEST, tonumber(A.JOURNAL_CFG.MAX_VERSIONS) or MAX_VERSIONS)
    local allKept = {}
    for tok, list in pairs(cards) do
        local added = compactSelectToken(tok, list, heads, onPath, cutoffs, journalNewest, maxVers, verify, verified, allKept)
        if decoderUnavailable or added == nil then return deferCompaction("card decoder unavailable") end
        totalRecBytes = totalRecBytes + added
    end

    local okRep, afterOrErr, harmsB, newBytes, oldBytes = compactFinalizeAndReplace(meta.size, out, allKept, totalRecBytes, nil)
    if not okRep then return deferCompaction(afterOrErr) end
    log("compacted: " .. before .. " -> " .. afterOrErr .. " versions, " .. oldBytes .. " -> " .. newBytes .. " bytes")
    A._journalHarmsBytes = harmsB
    if DebugError then DebugError("[AICHAT][HARMS] AIC HARMS journal: " .. harmsB .. " byte(s) retained for harms shards") end   -- #898 F7
    return true
end

local function openCompactStream(path)
    if J.path and path == J.path and J.appendDirty then flushAppendHandle(false) end
    local f = J.io.open(path, "rb")
    if not f then return nil, "cannot open journal" end
    local total
    if type(f.seek) == "function" then
        local okS, sz = pcall(f.seek, f, "end")
        if okS and tonumber(sz) then total = tonumber(sz); pcall(f.seek, f, "set", 0) end
    end
    return { fh = f, total = total, carry = "", filePos = 0 }
end

local function stepCompactStream(st, onLine, tStart, budget)
    local f = st.fh
    if not f then return false, "stream closed" end
    local function finishFh()
        pcall(function() f:close() end)
        st.fh = nil
    end
    local firstFallback = false
    while true do
        local okR, c, rerr = pcall(f.read, f, STARTUP_CHUNK)
        if not okR then
            finishFh()
            if st.filePos > 0 then return false, "read error at byte " .. st.filePos .. ": " .. tostring(c) end
            local cur = fread(J.path)
            if cur == nil then return false, "read failed: " .. tostring(c) end
            firstFallback = true
            st.filePos = #cur
            local offset = 1
            while true do
                local nl = cur:find("\n", offset, true)
                if not nl then break end
                onLine(cur:sub(offset, nl - 1))
                offset = nl + 1
            end
            return true, nil
        end
        if c == nil and rerr ~= nil then
            finishFh()
            return false, "read error at byte " .. st.filePos .. ": " .. tostring(rerr)
        end
        if type(c) ~= "string" or #c == 0 then
            finishFh()
            if not firstFallback and st.total and st.filePos < st.total then
                return false, "short read: " .. st.filePos .. " of " .. st.total .. " bytes"
            end
            return true, nil
        end
        st.filePos = st.filePos + #c
        local buf = (st.carry ~= "") and (st.carry .. c) or c
        local pos = 1
        while true do
            local nl = buf:find("\n", pos, true)
            if not nl then break end
            onLine(buf:sub(pos, nl - 1))
            pos = nl + 1
        end
        st.carry = (pos <= #buf) and buf:sub(pos) or ""
        if budget >= 0 and ((jClock() - tStart) * 1000) >= budget then
            return false, nil   -- more chunks remain next frame
        end
    end
end

function A.JournalCompactTick(budgetMs)
    if not J.on or J.writeBlocked or uiBusy() then return false end
    if J.compactJob == nil then
        if not J.compactDue or (J.compactRetryAfter and realNow() < J.compactRetryAfter) then return false end
        local st, openErr = openCompactStream(J.path)
        if not st then return deferCompaction("journal read error in the first scan (" .. tostring(openErr) .. ") - the journal is kept as it is") end
        J.compactJob = { phase = "scan1", st = st, heads = {}, maxT = 0, tail = {} }
    end

    local job = J.compactJob
    local budget = tonumber(budgetMs) or tonumber(A.JOURNAL_COMPACT_BUDGET_MS) or 3.5
    local tStart = jClock()
    local pf = jPerf()

    if job.phase == "scan1" then
        local pt0, pRoot = nil, false
        if pf then pt0, pRoot = pf.PerfTickBegin() end
        local done, scanErr = stepCompactStream(job.st, function(line)
            if not parseHeaderLine(line, job.heads) then
                local t = parseRecordPrefix(line)
                if t and t > job.maxT then job.maxT = t end
            end
        end, tStart, budget)
        if pf then pf.PerfTickEnd("journal:compact_scan1", pt0, pRoot) end
        if scanErr then
            closeCompactJob()
            return deferCompaction("journal read error in the first scan (" .. tostring(scanErr) .. ") - the journal is kept as it is")
        end
        if not done then return true end
        local metaSize = job.st.filePos
        if metaSize < COMPACT_BYTES and not J.purge then
            J.size = metaSize
            J.compactDue = nil
            J.compactJob = nil
            return false
        end
        local st2, openErr2 = openCompactStream(J.path)
        if not st2 then
            J.compactJob = nil
            return deferCompaction("journal read error in the second scan (" .. tostring(openErr2) .. ") - the journal is kept as it is")
        end
        job.metaSize = metaSize
        job.journalNewest = math.max(now(), job.maxT or 0)
        job.onPath = lineageCutoffs(job.heads, J.branch, J.parent, J.branchAt)
        job.out, job.cutoffs, job.maxCut = {}, {}, {}
        for b, h in pairs(job.heads) do
            job.out[#job.out + 1] = string.format("#B\t%s\t%s\t%d\n", b, h.p, math.floor(h.at))
            if h.p ~= "0" and h.p ~= b then
                local cut = h.at + SLACK
                local forks = job.cutoffs[h.p] or {}
                forks[#forks + 1] = cut
                job.cutoffs[h.p] = forks
                if not job.maxCut[h.p] or cut > job.maxCut[h.p] then job.maxCut[h.p] = cut end
            end
        end
        for _, forks in pairs(job.cutoffs) do table.sort(forks, function(a, b) return a > b end) end
        job.st = st2
        job.cards, job.before, job.seq = {}, 0, 0
        job.phase = "scan2"
        if budget >= 0 and ((jClock() - tStart) * 1000) >= budget then return true end
    end

    if job.phase == "scan2" then
        local pt0, pRoot = nil, false
        if pf then pt0, pRoot = pf.PerfTickBegin() end
        local done, scanErr = stepCompactStream(job.st, function(line)
            if line:byte(1) ~= 35 then
                local t, br, tok, tab3 = parseRecordPrefix(line)
                if t then
                    job.before = job.before + 1
                    job.seq = job.seq + 1
                    local floorT = job.journalNewest - tokenKeepHours(tok) * 3600
                    local keepBranch = job.onPath[br] or t >= floorT or (job.maxCut[br] and job.maxCut[br] >= floorT)
                    if keepBranch then
                        local L = job.cards[tok] or {}
                        L[#L + 1] = { t = t, b = br, js = line:sub(tab3 + 1), seq = job.seq }
                        job.cards[tok] = L
                    end
                end
            end
        end, tStart, budget)
        if pf then pf.PerfTickEnd("journal:compact_scan2", pt0, pRoot) end
        if scanErr then
            closeCompactJob()
            return deferCompaction("journal read error in the second scan (" .. tostring(scanErr) .. ") - the journal is kept as it is")
        end
        if not done then return true end
        job.st = nil
        job.tokList = {}
        for tok in pairs(job.cards) do job.tokList[#job.tokList + 1] = tok end
        table.sort(job.tokList)
        job.tokIdx = 1
        job.allKept = {}
        job.verified = {}
        job.totalRecBytes = 0
        job.decoderUnavailable = false
        job.phase = "select"
        if budget >= 0 and ((jClock() - tStart) * 1000) >= budget then return true end
    end

    if job.phase == "select" then
        local pt0, pRoot = nil, false
        if pf then pt0, pRoot = pf.PerfTickBegin() end
        local function verify(v)
            if job.verified[v] == nil then
                local card, why = decodeBackup(v.js)
                job.verified[v] = card ~= nil
                if why == "nojson" then job.decoderUnavailable = true end
            end
            return job.verified[v]
        end
        local maxVers = math.max(KEEP_NEWEST, tonumber(A.JOURNAL_CFG.MAX_VERSIONS) or MAX_VERSIONS)
        while job.tokIdx <= #job.tokList do
            local tok = job.tokList[job.tokIdx]
            job.tokIdx = job.tokIdx + 1
            local added = compactSelectToken(tok, job.cards[tok], job.heads, job.onPath, job.cutoffs, job.journalNewest, maxVers, verify, job.verified, job.allKept)
            if job.decoderUnavailable or added == nil then
                if pf then pf.PerfTickEnd("journal:compact_select", pt0, pRoot) end
                J.compactJob = nil
                return deferCompaction("card decoder unavailable")
            end
            job.totalRecBytes = job.totalRecBytes + added
            if job.tokIdx <= #job.tokList and budget >= 0 and ((jClock() - tStart) * 1000) >= budget then
                if pf then pf.PerfTickEnd("journal:compact_select", pt0, pRoot) end
                return true
            end
        end
        if pf then pf.PerfTickEnd("journal:compact_select", pt0, pRoot) end
        job.phase = "replace"
        if budget >= 0 and ((jClock() - tStart) * 1000) >= budget then return true end
    end

    if job.phase == "replace" then
        local pt0, pRoot = nil, false
        if pf then pt0, pRoot = pf.PerfTickBegin() end
        local okRep, afterOrErr, harmsB, newBytes, oldBytes = compactFinalizeAndReplace(job.metaSize, job.out, job.allKept, job.totalRecBytes, job.tail)
        if pf then pf.PerfTickEnd("journal:compact_replace", pt0, pRoot) end
        J.compactJob = nil
        if not okRep then return deferCompaction(afterOrErr) end
        log("compacted: " .. job.before .. " -> " .. afterOrErr .. " versions, " .. oldBytes .. " -> " .. newBytes .. " bytes")
        A._journalHarmsBytes = harmsB
        if DebugError then DebugError("[AICHAT][HARMS] AIC HARMS journal: " .. harmsB .. " byte(s) retained for harms shards") end
        return true
    end
    return true
end

-- ---- read ----------------------------------------------------------------------------------------------------------------
-- pure: the version to restore. Walk the lineage: this branch at any time, then each ancestor up to the moment its child
-- began. The first branch on the path that has a version wins (the nearest history), newest within it.
function A.JournalPick(list, heads, branch, parentB, branchAt, accept)
    if not branch then return nil end
    local path, seen = { { b = branch, upto = math.huge } }, { [branch] = true }
    local p, at = parentB, branchAt
    while p and p ~= "0" and not seen[p] and #path < 64 do
        path[#path + 1] = { b = p, upto = (tonumber(at) or 0) + SLACK }
        seen[p] = true
        local h = heads and heads[p]
        if not h then break end
        p, at = h.p, h.at
    end
    if not list then return nil end
    for _, step in ipairs(path) do
        local best, accepted
        -- Typically already in append order. Start at the end to avoid decoding older copies unnecessarily.
        for i = #list, 1, -1 do
            local v = list[i]
            if v.b == step.b and v.t <= step.upto and (not best or v.t > best.t) then
                local candidate = not accept or accept(v)
                if candidate then best, accepted = v, candidate end
            end
        end
        if best then
            if accept then return best, accepted end
            return best
        end
    end
    return nil
end

local function recoverBackup(token)
    if not J.on then return nil end
    if not J.index then
        local idx, idxErr = loadRecoverIndex(J.path)
        if not idx then return nil, nil, nil, "journal read error (" .. tostring(idxErr) .. ") - not restored from a partial read" end
        J.index = idx
    end
    local unreadable
    local function accept(v)
        local card, why = decodeBackup(recordJson(v))
        unreadable = unreadable or why
        return card
    end
    local best, card = A.JournalPick(J.index.cards[safe(token)], J.index.heads, J.branch, J.parent, J.branchAt, accept)
    if not tostring(token):find("^aic_shadow_") then
        local sBest, sCard = A.JournalPick(J.index.cards[safe("aic_shadow_" .. tostring(token))], J.index.heads, J.branch, J.parent, J.branchAt, accept)
        if sBest and (not best or sBest.t > best.t) then best, card = sBest, sCard end
    end
    if not best then return nil, nil, nil, unreadable end
    return recordJson(best), best.t, card
end

function A.JournalRecover(token)
    local js, t = recoverBackup(token)
    if not js then return nil end
    return js, t
end

-- Called by onCardLoaded (aic_uix.lua) for a QUARANTINED card. Returns the decoded card and its JSON, or nil.
function A.JournalOnQuarantine(token, reason)
    if skip(token) then return nil end   -- a recomputable index rebuilds itself: not a loss
    local ok, js, t, card, unreadable = pcall(recoverBackup, token)
    if not ok or not card then
        if unreadable then
            reason = "journal copy unreadable (" .. tostring(unreadable) .. ")"
            log("RESTORE failed for " .. tostring(token) .. ": " .. reason)
        else
            log("RESTORE none for " .. tostring(token) .. " (" .. tostring(reason) .. ")" .. (J.on and " - no version on this timeline" or (" - journal off: " .. tostring(J.why))))
        end
        J.lost[#J.lost + 1] = { token = token, reason = reason }
        A.JournalAnnounceSoon()
        return nil
    end
    local called, written, writeWhy = pcall(function()
        if A.CardRoute and A.CardRoute(token) ~= token then return false, "record is held for review" end
        local storeFn = A.StoreCardRaw or A.StoreCard
        if not storeFn then return false, "save write unavailable" end
        return storeFn(token, card)
    end)
    if not called or written ~= true then
        local detail = tostring(called and (writeWhy or "save write refused") or written)
        J.lost[#J.lost + 1] = { token = token, reason = detail }
        log("RESTORE failed for " .. tostring(token) .. ": " .. detail)
        A.JournalAnnounceSoon()
        return nil
    end
    J.restored[#J.restored + 1] = { token = token, t = t }
    log("RESTORED " .. tostring(token) .. " from the journal (version of game time " .. string.format("%.0f", t)
        .. "; write accepted)")
    A.JournalAnnounceSoon()
    return card, js
end

-- ---- tell the player: one message per load, after the cards have settled (every loss the mod sees is announced) ---------
function A.JournalAnnounceSoon()
    local okR, rt = pcall(function() return GetCurRealTime and GetCurRealTime() end)
    J.announceAt = ((okR and tonumber(rt)) or 0) + 10
end

local function readable(token)
    return (tostring(token):gsub("^aic_", ""):gsub("^npcm?%d+$", "a personnel file"):gsub("_", " "))
end

function A.JournalAnnounceTick()
    if not J.announceAt then return end
    local okR, rt = pcall(function() return GetCurRealTime and GetCurRealTime() end)
    if not okR or (tonumber(rt) or 0) < J.announceAt then return end
    J.announceAt = nil
    local rec, lost = {}, {}
    for _, r in ipairs(J.restored) do rec[#rec + 1] = readable(r.token) end
    for _, l in ipairs(J.lost) do lost[#lost + 1] = readable(l.token) end
    if #rec == 0 and #lost == 0 then return end
    local body = "Some records came back damaged from the archive you loaded."
    if #rec > 0 then body = body .. " Restored from the backup journal: " .. table.concat(rec, ", ") .. "." end
    if #lost > 0 then body = body .. " Could not be recovered: " .. table.concat(lost, ", ") .. " - load an earlier archive to get them back." end
    log("ANNOUNCE " .. #rec .. " restored, " .. #lost .. " lost")
    pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", {
        title = "ARCHIVE CHECK", body = body, sender = "Fleet Records Office", priority = (#lost > 0) and "high" or "normal" }) end)
    J.restored, J.lost = {}, {}
end

function A.JournalStatus()
    return { on = J.on, why = J.why, how = J.how, path = J.path, playId = J.playId, branch = J.branch, parent = J.parent,
             branchAt = J.branchAt, pending = #J.pending, deduped = J.deduped or 0, compactDue = J.compactDue == true,
             writeBlocked = J.writeBlocked, appendWarning = J.appendWarning, compactWarning = J.compactWarning }
end

-- CC1: a dated observation can belong to a verified ancestor before its fork cutoff.
-- Use the restore owner's existing path/SLACK rules, without restoring a card or exposing heads.
function A.JournalTimeFits(play,branch,at)
    if not J.clockReady or type(play)~="string" or play~=J.playId or type(branch)~="string"
        or not branch:match("^%d+$") or branch=="0" or type(at)~="number" or at~=at or at<0 or at==math.huge then return false end
    return A.JournalPick({{b=branch,t=at}},J.clockHeads,J.branch,J.clockParent and J.parent or nil,J.branchAt)~=nil
end

-- MD answers on every game load and on request; until an answer comes the poll asks again every 5 s (the UI loads before a
-- save does, so the first request can find no MD listening)
function A.JournalPoll()
    if J.why == "not started" then
        local okR, rt = pcall(function() return GetCurRealTime and GetCurRealTime() end)
        rt = (okR and tonumber(rt)) or 0
        if not J.askedAt or rt - J.askedAt >= 5 then
            J.askedAt = rt
            if AddUITriggeredEvent then pcall(AddUITriggeredEvent, "ai_influence", "play_id") end
        end
    elseif J.compactDue and not uiBusy() then
        if A._journalCompactPaced == true then
            pcall(A.JournalCompactTick)
        else
            J.compactDue = nil
            pcall(A.JournalCompact)
        end
    end
    A.JournalAnnounceTick()
end

if RegisterEvent then
    RegisterEvent("AIChat.play_id", function(_, p) A.JournalStart(p) end)
    RegisterEvent("AIChat.poll", function() pcall(A.JournalPoll) end)
    RegisterEvent("AIChat.game_saved", function() pcall(A.JournalFlushNow, true) end)
    RegisterEvent("AIChat.mod_reset", function()
        pcall(A.JournalFlushNow, true)
        closeCompactJob()
    end)
end
if AddUITriggeredEvent then pcall(AddUITriggeredEvent, "ai_influence", "play_id") end
log("aic_journal.lua loaded")
