-- aic_diagnose.lua - HEALTH-DIAG-1 (Ken 2026-11-17, from a Nexus report: "if we can deduce a problem to a probability, then we can
-- explain what's probably happening in the debug ... a probable solution based on deterministic factors").
-- The report: 213/213 files started, "Player2 link: OK - 0 replies ... 33 bounced ... Internal server error". Every fact needed to
-- name the cause was on the page; nothing put them together. This reads the SYSTEMS HEALTH rows and the link's counters
-- (aic_health.lua) and says, in order of how sure the rule is, what is probably wrong and what to do. Deterministic: each rule is
-- a fact pattern, never a guess by a model. CERTAIN = the evidence admits one cause; LIKELY = the most common cause of that pattern;
-- POSSIBLE = worth checking. Protected UI Mode cannot be named here - with it on, this page never loads - so the game side says it
-- (md/aic_build.xml Ui_watch).
AI_Influence = AI_Influence or {}
local A = AI_Influence

local function sum(t, lo, hi)
    local n = 0
    for k, v in pairs(type(t) == "table" and t or {}) do
        local c = tonumber(k)
        if c and c >= lo and c <= hi then n = n + (tonumber(v) or 0) end
    end
    return n
end
local function n(t, k) return tonumber(type(t) == "table" and t[k]) or 0 end

-- pure: rows = A.HealthReport rows { key, st, detail }; S = the health state (S.llm counters, polls); svc = the service's name;
-- local_ = the service is a model server on this PC; loadedFor = seconds since this interface loaded
-- -> { { sure = "CERTAIN"|"LIKELY"|"POSSIBLE", cause = "...", fix = "..." }, ... } most certain first (empty = nothing wrong)
function A.HealthDiagnose(rows, S, svc, local_, loadedFor)
    local by = {}
    for _, r in ipairs(type(rows) == "table" and rows or {}) do by[r.key] = r end
    S = type(S) == "table" and S or {}
    local L = type(S.llm) == "table" and S.llm or {}
    svc = tostring(svc or "Player2")
    local out = {}
    local function say(sure, cause, fix) out[#out + 1] = { sure = sure, cause = cause, fix = fix } end
    local ok = tonumber(L.ok) or 0
    local codes, fails = L.codes, L.fails
    local c5, c401, c402, c429, c404, c400 = sum(codes, 500, 599), n(codes, "401") + n(codes, "403"), n(codes, "402"),
        n(codes, "429"), n(codes, "404"), n(codes, "400") + n(codes, "422")
    local unreachable = n(fails, "timeout") + n(fails, "transport")
    local junk = n(fails, "empty") + n(fails, "badjson")
    local mod = by.modules
    if mod and mod.st == "down" then
        say("LIKELY", "Some of AiLive's files did not start: " .. tostring(mod.detail),
            "Replace the whole x4_ai_influence folder with the one from the release zip (do not copy over the old one), then load your"
            .. " save. If it happens again, send us the debug log lines that name the file.")
    end
    local tr = by.transport
    if tr and tr.st == "down" then
        say("LIKELY", "AiLive's network library did not load, so no character can reach " .. svc .. ".",
            "Your antivirus has probably blocked the file lua3p\\luasocket\\core.dll, or the lua3p folder is missing. Allow the"
            .. " x4_ai_influence folder in your antivirus, or reinstall the whole folder, then restart X4.")
    end
    -- 709 (GH #138): the hotkeys did not come on - the helper file was blocked, missing or failed to start
    local ky = by.keys
    if ky and ky.st == "down" then
        say("LIKELY", "AiLive's hotkeys are off (" .. tostring(ky.detail) .. ").",
            "Your antivirus has probably blocked lua3p\\aickeys\\aickeys.dll, or the folder is incomplete. Allow the x4_ai_influence folder"
            .. " in your antivirus, or reinstall the whole folder, then restart X4. Until then, open AiLive from the AiLive tab in the"
            .. " game's top menu.")
    end
    if c401 > 0 then
        say("CERTAIN", svc .. " refused the requests as not signed in or not allowed (HTTP " .. (n(codes, "401") > 0 and "401" or "403") .. ").",
            local_ and "Check the API key and address under SETTINGS > OTHER > CONNECTION." or "Open the Player2 app and sign in, then try again.")
    end
    if c402 > 0 then
        say("CERTAIN", "Your " .. svc .. " account is out of credit (HTTP 402).",
            "Add credit or wait for your free allowance to renew; characters answer again as soon as it clears.")
    end
    if c429 > 0 then
        say("LIKELY", svc .. " asked AiLive to slow down (HTTP 429).",
            "It clears by itself. If it keeps happening, lower how much the galaxy thinks for itself under SETTINGS > OTHER.")
    end
    if c404 > 0 and ok == 0 then
        say("LIKELY", svc .. " does not know the address or the model AiLive asks for (HTTP 404).",
            "Check the address and model name under SETTINGS > OTHER > CONNECTION.")
    end
    if ok == 0 and c5 >= 3 then
        say("LIKELY", "AiLive is running, but " .. svc .. " answered every request with a server error (" .. c5 .. " times, HTTP 5xx),"
            .. " so no character can reply.",
            local_ and "Look at your server's own window for its error: most often the model did not load, or the request is larger than"
                .. " its context. Then try again."
            or "Restart the Player2 app and check you are signed in. Try Player2's own chat: if that fails too, Player2 itself is having"
                .. " trouble - try again later. If only AiLive fails, send us the debug log lines that contain 'SendDirect HTTP'.")
    elseif ok > 0 and c5 >= 3 then
        say("POSSIBLE", svc .. " sometimes answers with a server error (" .. c5 .. " times); AiLive retries those calls.",
            "Nothing to do unless characters stop answering.")
    end
    if ok == 0 and unreachable >= 2 then
        say("LIKELY", "AiLive cannot reach " .. svc .. " at all (" .. unreachable .. " calls timed out or could not connect).",
            local_ and "Start your model server and check the address and port under SETTINGS > OTHER > CONNECTION."
            or "Start the Player2 app - it must be running while you play - and check that nothing (a firewall) blocks it.")
    end
    -- 711 (live 2026-11-17, 0 of 88 calls answered): Player2's own routing adds a field ('reasoning_effort') that the model it
    -- routes to refuses - HTTP 400 "Extra inputs are not permitted" (#875). The fault is the service's, not a malformed request.
    local why = tostring(L.lastWhy or "")
    -- 715 (review agent on 711): only Player2 itself can have this routing fault - a local server's 400 stays the malformed rule
    local p2up = (not local_) and c400 > 0 and (why:find("reasoning_effort", 1, true) or why:find("Extra inputs are not permitted", 1, true)
        or why:find("messages: Field required", 1, true))
    if p2up then
        say(ok == 0 and "LIKELY" or "POSSIBLE", svc .. " is turning AiLive's calls away because of a fault on its own side (HTTP 400: the"
            .. " service adds a setting that its own model refuses)" .. ((ok == 0) and ", so no character can reply." or "; AiLive retries those calls."),
            "Nothing to change in AiLive or your game - it clears when Player2 fixes it, so try again later. To keep playing now, a model"
            .. " server on your own PC can stand in (SETTINGS > OTHER > CONNECTION).")
    end
    if ok == 0 and c400 >= 3 and c5 == 0 and c401 == 0 and not p2up then
        say("POSSIBLE", svc .. " rejects AiLive's requests as malformed (HTTP 400, " .. c400 .. " times).",
            "Send us the debug log lines that contain 'SendDirect HTTP' - the service's own reason is in them.")
    end
    if junk >= 3 then
        say("POSSIBLE", "The model's replies came back empty or unreadable " .. junk .. " times.",
            "A small model can do this: try a stronger model, or for your own server a larger context.")
    end
    local hd = by.handlers
    if hd and hd.st == "down" then
        say("CERTAIN", "A part of AiLive fails every time it runs: " .. tostring(hd.detail),
            "Please send us the debug log lines that contain 'handler error'. The rest of AiLive keeps working.")
    end
    local gl = by.game
    if gl and gl.st ~= "ok" and tonumber(loadedFor) and tonumber(loadedFor) >= 60 then
        say("LIKELY", "The game side of AiLive is not answering the interface.",
            "Load a save (not only the main menu) and check that AiLive is enabled for this save in X4's Extensions menu.")
    end
    local rec = by.records
    if rec and rec.st == "down" then
        say("POSSIBLE", "Some saved records came back damaged and could not be restored: " .. tostring(rec.detail),
            "Keep a copy of this save and send us the debug log; the records that were restored are fine.")
    end
    return out
end

-- the page's lines: { "LIKELY", "cause - what to do" } (empty when nothing looks wrong)
local loadedAt = GetCurRealTime and GetCurRealTime() or nil
function A.HealthDiagnoseRows()
    local H = A._health or {}
    local rows = {}
    if A.HealthReport then
        local okR, r = pcall(A.HealthReport, H, A.HEALTH_MODULES, A.JournalStatus and A.JournalStatus() or nil, nil, rawget(_G, "AIC_HTTP") ~= nil)
        if okR and type(r) == "table" then rows = r end
    end
    local svc = A.ServiceName and A.ServiceName() or "Player2"
    local okB, local_ = pcall(function() return A.LocalBackend and A.ActiveBackend and A.LocalBackend(A.ActiveBackend()) end)
    local loadedFor = (GetCurRealTime and loadedAt) and (GetCurRealTime() - loadedAt) or nil
    local d = A.HealthDiagnose(rows, H, svc, okB and local_ or false, loadedFor)
    local out = {}
    for _, x in ipairs(d) do out[#out + 1] = { x.sure, x.cause .. " - " .. x.fix } end
    return out
end

if DebugError then DebugError("[AICHAT][DIAG] aic_diagnose.lua loaded") end
