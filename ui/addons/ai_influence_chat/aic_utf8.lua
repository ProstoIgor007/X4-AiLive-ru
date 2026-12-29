-- aic_utf8.lua - NOTHING BUT WELL-FORMED TEXT REACHES THE SAVE (#832)
--
-- Live 2026-10-25: loading autosave_02 logged "LIBXML2 ... line 8057428, error 81: Invalid bytes in character encoding", and
-- the mod's whole state came back empty (AIC SCHEMA none on record; 27 of 30 cards empty; the corps rebuilt from E0). The
-- line was an officer's card: a remembered report the model wrote with typographic characters (U+202F narrow no-break space,
-- U+2011 non-breaking hyphen), cut by a byte-length :sub(1, N) in the middle of a 3-byte character ("is now active\xe2\x80").
-- Lua strings are bytes; the save is XML, and XML refuses a broken sequence.
--
-- Every write of ours from Lua to MD goes through AddUITriggeredEvent("ai_influence", ...), so that is where the text is
-- made well-formed: a broken or illegal sequence is dropped, everything valid passes untouched (ASCII is not even scanned).
local A = AI_Influence
if not A then return end
local function log(m) if DebugError then DebugError("[AICHAT][UTF8] " .. tostring(m)) end end
local byte, char, concat = string.byte, string.char, table.concat

-- pure: s with every byte that is not part of a well-formed UTF-8 sequence (or is an XML-illegal control) removed
function A.Utf8Clean(s)
    if type(s) ~= "string" or not s:find("[%z\1-\8\11\12\14-\31\128-\255]") then return s end
    local out, n, i, len = {}, 0, 1, #s
    while i <= len do
        local c = byte(s, i)
        local need, lo, hi = 0, 0x80, 0xBF
        if c < 0x80 then
            if c >= 0x20 or c == 9 or c == 10 or c == 13 then n = n + 1; out[n] = char(c) end
            i = i + 1
        else
            if c >= 0xC2 and c <= 0xDF then need = 1
            elseif c >= 0xE0 and c <= 0xEF then need = 2; if c == 0xE0 then lo = 0xA0 elseif c == 0xED then hi = 0x9F end
            elseif c >= 0xF0 and c <= 0xF4 then need = 3; if c == 0xF0 then lo = 0x90 elseif c == 0xF4 then hi = 0x8F end
            end
            local ok = need > 0 and i + need <= len
            if ok then
                local c2 = byte(s, i + 1)
                ok = c2 >= lo and c2 <= hi
                for k = 2, need do
                    if ok then local ck = byte(s, i + k); ok = ck >= 0x80 and ck <= 0xBF end
                end
            end
            if ok then n = n + 1; out[n] = s:sub(i, i + need); i = i + need + 1 else i = i + 1 end
        end
    end
    return concat(out)
end

-- pure: a param (string, or a table of them, a few levels deep) made well-formed; returns it and how many strings changed
function A.Utf8CleanParam(p, depth)
    if type(p) == "string" then local c = A.Utf8Clean(p); return c, (c ~= p) and 1 or 0 end
    if type(p) ~= "table" or (depth or 0) > 3 then return p, 0 end
    local fixed = 0
    for k, v in pairs(p) do
        if type(v) == "string" or type(v) == "table" then
            local c, f = A.Utf8CleanParam(v, (depth or 0) + 1)
            if f > 0 then p[k] = c; fixed = fixed + f end
        end
    end
    return p, fixed
end

if type(AddUITriggeredEvent) == "function" and not A._utf8Wrapped then
    A._utf8Wrapped = true
    local orig = AddUITriggeredEvent
    -- GEMINI UI-EVENT-2ARG-1 (#200) & REA70-ENVELOPE-1 (#208): preserve 2-arg stack count (lua_gettop == 2) so
    -- X4.exe 0x140B1C969 skips LuaToScriptValue, while still cleaning 2-arg aic_* payload strings before saving.
    AddUITriggeredEvent = function(screen, control, ...)
        local n = select("#", ...)
        if n == 0 or (n == 1 and select(1, ...) == nil) then
            if type(screen) == "string" and screen:sub(1, 4) == "aic_" and type(control) == "string" then
                local ok, c = pcall(A.Utf8Clean, control)
                if ok and type(c) == "string" and c ~= control then
                    control = c
                    log("broken text cleaned before it reached the save: " .. screen .. " (1 string(s))")
                end
            end
            return orig(screen, control)
        end
        local param = select(1, ...)
        if screen == "ai_influence" and param ~= nil then
            local ok, c, f = pcall(A.Utf8CleanParam, param)
            if ok then
                param = c
                if f > 0 then log("broken text cleaned before it reached the save: " .. tostring(control) .. " (" .. f .. " string(s))") end
            end
        end
        return orig(screen, control, param, select(2, ...))
    end
end
log("aic_utf8.lua loaded")
