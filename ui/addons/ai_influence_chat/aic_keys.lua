-- aic_keys.lua - SPEC-854 Part B: OUR OWN HOTKEYS (Ken 2026-10-26: "figure out how those mods added in hotkeys and implement your
-- own version ... we won't ship a mod that requires other mods"). The old hotkeys went through a third-party hotkey API, which needs
-- another mod and an external key-capture program: on Ken's PC they never fired.
--
-- aickeys.dll (first-party, built and verified by Codex: imports only GetAsyncKeyState / GetForegroundWindow /
-- GetWindowThreadProcessId, allowlisted keys, foreground-only, no hooks) is loaded by explicit path over aic_http's dirs. One
-- onUpdate polls the few keys the bindings use every frame; nothing else reads the keyboard. A chord fires when its key goes down
-- with EXACTLY its modifiers, once per press; it re-arms only when the key is released with X4 in front - a nil poll (another
-- window in front) disarms everything, so coming back with keys held fires nothing. Nothing fires while you type in the chat or
-- while a binding is being captured. Every chord needs Ctrl, Shift or Alt: a bare letter would fire in flight.
-- Defaults (free in Ken's profile and in vanilla): Ctrl+Shift+U the hub, Ctrl+Shift+B hail your target's captain, Ctrl+Shift+J
-- the battle tracker. Rebinding: SETTINGS > KEYS. Bindings live in X4's own user data (C.SetUserData), not in a save.

local A = rawget(_G, "AI_Influence") or {}
AI_Influence = A

local function log(m) if DebugError then DebugError("[AICHAT][KEYS] " .. tostring(m)) end end

local CTRL, SHIFT, ALT = 0x11, 0x10, 0x12
-- UI-29 INCOMING: while an officer's call rings, the hail key answers it (the approved board: "it hails when nobody is calling")
-- and "away" sends the caller off to leave word. K is free in Ken's profile with Ctrl and Shift (X, as drawn, is Shift+X match
-- speed and Ctrl+X cut there).
A.KEYS = {
    { id = "hub", label = "Open the AiLive hub", default = "CTRL+SHIFT+U" },
    { id = "hail", label = "Hail your target's captain - or answer a call", default = "CTRL+SHIFT+B" },
    { id = "tracker", label = "Open the battle tracker", default = "CTRL+SHIFT+J" },
    { id = "away", label = "Send a caller away (they leave word)", default = "CTRL+SHIFT+K" },
    { id = "news", label = "Read the latest proclamation (NEWS > PROCLAMATIONS)", default = "CTRL+SHIFT+N" },   -- NEWSPOP S1
}

-- ---- names (pure) ---------------------------------------------------------------------------------------------------------
-- key name -> virtual key, inside the DLL's allowlist (letters, digits, F1-F12, numpad digits)
function A.KeysVk(name)
    name = string.upper(tostring(name or ""))
    if #name == 1 and name:match("[A-Z0-9]") then return name:byte() end
    local f = tonumber(name:match("^F(%d%d?)$") or "")
    if f and f >= 1 and f <= 12 then return 0x6F + f end
    local n = tonumber(name:match("^NUM(%d)$") or "")
    if n then return 0x60 + n end
    return nil
end
function A.KeysName(vk)
    vk = tonumber(vk) or 0
    if (vk >= 0x41 and vk <= 0x5A) or (vk >= 0x30 and vk <= 0x39) then return string.char(vk) end
    if vk >= 0x70 and vk <= 0x7B then return "F" .. (vk - 0x6F) end
    if vk >= 0x60 and vk <= 0x69 then return "NUM" .. (vk - 0x60) end
    return nil
end
-- "CTRL+SHIFT+U" -> { ctrl, shift, alt, vk, text } | nil, why
function A.KeysParse(s)
    local b = { ctrl = false, shift = false, alt = false }
    for part in string.upper(tostring(s or "")):gmatch("[^+%s]+") do
        if part == "CTRL" then b.ctrl = true elseif part == "SHIFT" then b.shift = true elseif part == "ALT" then b.alt = true
        else
            if b.vk then return nil, "two keys" end
            b.vk = A.KeysVk(part)
            if not b.vk then return nil, "not a key we can read: " .. part end
        end
    end
    if not b.vk then return nil, "no key" end
    if not (b.ctrl or b.shift or b.alt) then return nil, "needs Ctrl, Shift or Alt" end
    b.text = A.KeysText(b)
    return b
end
function A.KeysText(b)
    local p = {}
    if b.ctrl then p[#p + 1] = "CTRL" end
    if b.shift then p[#p + 1] = "SHIFT" end
    if b.alt then p[#p + 1] = "ALT" end
    p[#p + 1] = A.KeysName(b.vk) or "?"
    return table.concat(p, "+")
end

-- ---- the matcher (pure) ---------------------------------------------------------------------------------------------------
-- the keys to poll: the three modifiers, then every bound key once
function A.KeysPollList(binds)
    local list, seen = { CTRL, SHIFT, ALT }, { [CTRL] = true, [SHIFT] = true, [ALT] = true }
    for _, b in pairs(binds) do if b.vk and not seen[b.vk] then seen[b.vk] = true; list[#list + 1] = b.vk end end
    return list
end
-- one frame: down = { [vk] = true } or nil (X4 not in front). Returns the ids that fire.
function A.KeysStep(st, binds, down)
    st.held = st.held or {}
    local fired = {}
    if down == nil then
        for id in pairs(binds) do st.held[id] = true end   -- must be released in front before it can fire
        return fired
    end
    local c, s, a = down[CTRL] == true, down[SHIFT] == true, down[ALT] == true
    for id, b in pairs(binds) do
        if not down[b.vk] then
            st.held[id] = false
        elseif not st.held[id] then
            st.held[id] = true   -- one decision per press: a press with the wrong modifiers does not fire later
            if c == b.ctrl and s == b.shift and a == b.alt then fired[#fired + 1] = id end
        end
    end
    table.sort(fired)
    return fired
end
-- the capture of a new binding: the first non-modifier key that goes DOWN with at least one modifier. -> binding | nil, why
function A.KeysCaptureStep(cap, down)
    cap.prev = cap.prev or {}
    if down == nil then cap.prev = {}; return nil end
    local got, why
    for vk, isDown in pairs(down) do
        if isDown and vk ~= CTRL and vk ~= SHIFT and vk ~= ALT and not cap.prev[vk] then
            local b = { ctrl = down[CTRL] == true, shift = down[SHIFT] == true, alt = down[ALT] == true, vk = vk }
            if b.ctrl or b.shift or b.alt then b.text = A.KeysText(b); got = b else why = "hold Ctrl, Shift or Alt with the key" end
        end
    end
    cap.prev = {}
    for vk, isDown in pairs(down) do cap.prev[vk] = isDown end
    return got, why
end
-- every key the capture can read (51: the modifiers, letters, digits, F-keys) - one poll, under the DLL's 64
function A.KeysCaptureList()
    local l = { CTRL, SHIFT, ALT }
    for vk = 0x41, 0x5A do l[#l + 1] = vk end
    for vk = 0x30, 0x39 do l[#l + 1] = vk end
    for vk = 0x70, 0x7B do l[#l + 1] = vk end
    return l
end

-- ---- live -----------------------------------------------------------------------------------------------------------------
local K = A._keys or { st = {}, binds = {}, why = "not loaded yet" }
A._keys = K

local okffi, ffi = pcall(require, "ffi")
local C = okffi and ffi.C or nil
if okffi then pcall(ffi.cdef, "const char* GetUserData(const char* name); void SetUserData(const char* name, const char* value);") end
local function udGet(name)
    if A._keysStore then return A._keysStore[name] end   -- the gate's store
    local ok, v = pcall(function() return ffi.string(C.GetUserData(name)) end)
    return ok and v or nil
end
local function udSet(name, value)
    if A._keysStore then A._keysStore[name] = value; return true end
    return pcall(function() C.SetUserData(name, value) end)
end

function A.KeysLoadBinds()
    K.binds = {}
    for _, k in ipairs(A.KEYS) do
        local saved = udGet("aic_keys_" .. k.id)
        local b = (saved and saved ~= "") and A.KeysParse(saved) or nil
        if saved and saved ~= "" and not b then log("binding for " .. k.id .. " (" .. saved .. ") unreadable - default " .. k.default) end
        K.binds[k.id] = b or A.KeysParse(k.default)
    end
    K.list = A.KeysPollList(K.binds)
    return K.binds
end
function A.KeysBinding(id) return K.binds[id] and K.binds[id].text or nil end

local function loadDll()
    if K.tried then return K.lib end
    K.tried = true
    if A._keysLibOverride then K.lib = A._keysLibOverride(); K.why = K.lib and "on" or "no module"; return K.lib end
    local dirs = (rawget(_G, "AIC_HTTP") and AIC_HTTP.lua3pDirs and AIC_HTTP.lua3pDirs()) or { "extensions/x4_ai_influence/lua3p/" }
    local lasterr
    for _, dir in ipairs(dirs) do
        local ok, f, err = pcall(package.loadlib, dir .. "aickeys/aickeys.dll", "luaopen_aickeys")
        if ok and type(f) == "function" then
            local ok2, lib = pcall(f)
            if ok2 and type(lib) == "table" and type(lib.poll) == "function" then
                K.lib, K.why = lib, "on"
                log("aickeys loaded from " .. dir .. " (" .. tostring(lib._VERSION) .. ")")
                return lib
            end
            lasterr = lib
        else lasterr = ok and err or f end
    end
    K.why = "not loaded: " .. tostring(lasterr)
    log("hotkeys unavailable - " .. K.why)
    return nil
end

local function poll(list)
    local r = { pcall(K.lib.poll, (unpack or table.unpack)(list)) }
    if not r[1] then log("poll failed: " .. tostring(r[2])); return nil end
    if r[2] == nil then return nil end   -- X4 is not the foreground window
    local down = {}
    for i, vk in ipairs(list) do down[vk] = r[i + 1] == true end
    return down
end

-- what each binding does
A.KEYS_RUN = {
    hub = function()
        local h = rawget(_G, "AIC_Hub_Menu")
        if not (h and h.open) then return "the hub is not loaded" end
        -- 644 (live 643: the key passed the hub its own remembered tab, so "a tab was asked for" was always true and the
        -- once-a-save landing on GETTING STARTED never happened): a plain opening asks for no tab - the hub keeps its own
        if h.active and h.close then h.close() else h.open(nil) end
    end,
    tracker = function()
        local h = rawget(_G, "AIC_Hub_Menu")
        if not (h and h.open) then return "the hub is not loaded" end
        if h.active and h.tab == "FLEET" and h.close then h.close() return nil end
        local was = h.active
        h.open("FLEET")
        if was and h.refresh then h.refresh() end   -- 477: an open hub on another tab redraws on FLEET
    end,
    hail = function()
        if not AddUITriggeredEvent then return "no UI events" end
        -- live 255 (Ken): answering a call with the hub open drew the chat UNDER the hub - a blank screen. The channel opens
        -- only after the hub has closed, as CORPS HAIL does (CorpsHail); a hub opened over a live comm is left alone.
        local hub = rawget(_G, "AIC_Hub_Menu")
        if hub and hub.active and not hub.overComm and hub.close then pcall(hub.close, "conv") end   -- live 259: no result, no auto menu
        -- UI-29: a ringing call is answered first - the exact call, by its id (a stale id is the backend's no-op)
        local call = A.CallRinging and A.CallRinging((A.OfficerCallLine and A.OfficerCallLine()) or A._callLine) or nil
        if call then AddUITriggeredEvent("ai_influence", "call_answer", call); return nil end
        AddUITriggeredEvent("ai_influence", "hail_target")   -- GEMINI UI-EVENT-2ARG-1 (#200): MD: the target's captain or manager, through the Hail channel
    end,
    news = function()   -- NEWSPOP S1: NEWS > PROCLAMATIONS, newest first; pressed again there, the hub closes
        -- 479 S2: the newest proclamation on its own card (pressed again, the card closes); with none yet, NEWS as before
        local pc = rawget(_G, "AIC_ProclaimCard_Menu")
        if pc and pc.active and pc.close then pc.close(); return nil end
        if pc and pc.open and type(A._proc) == "table" and #((A.ProclaimHeardList and A.ProclaimHeardList()) or A._proc.list or {}) > 0 then   -- S3: what has reached you
            local hh = rawget(_G, "AIC_Hub_Menu")
            if hh and hh.active and hh.close then pcall(hh.close) end
            pc.open(nil)
            return nil
        end
        local h = rawget(_G, "AIC_Hub_Menu")
        if not (h and h.open) then return "the hub is not loaded" end
        local ui = A._pressUI or {}
        A._pressUI = ui
        if h.active and h.tab == "NEWS" and ui.view == "PROC" and h.close then h.close(); return nil end
        ui.view, ui.open = "PROC", nil
        local was = h.active
        h.open("NEWS")
        if was and h.refresh then h.refresh() end   -- 477 live: an open hub took the tab but did not redraw
    end,
    away = function()
        if not AddUITriggeredEvent then return "no UI events" end
        local call = A.CallRinging and A.CallRinging((A.OfficerCallLine and A.OfficerCallLine()) or A._callLine) or nil
        if not call then return "nobody is calling" end
        AddUITriggeredEvent("ai_influence", "call_decline", call)   -- they leave word: their report reaches the messages
    end,
}

-- UI-29: the key texts the call card names ({ answer, away }); empty when the hotkeys are not running
function A.CallKeys()
    if not K.lib then return {} end
    return { answer = A.KeysBinding("hail"), away = A.KeysBinding("away") }
end

function A.KeysSuppressed()
    if K.capture then return "capturing a binding" end
    local chat = rawget(_G, "X4_Terminal_Menu")
    if type(chat) == "table" and chat.active and chat.typing then return "typing in the chat" end
    return nil
end

local activityKeys=A.KeysCaptureList()
for vk=0x60,0x69 do activityKeys[#activityKeys+1]=vk end
function A.KeysActivity()
    if not A.BudgetActivity or not A.LLM_BUDGET or tonumber(A.LLM_BUDGET.AWAY)==0 then return end
    local rt=(GetCurRealTime and GetCurRealTime()) or 0
    if rt<(K.activityAt or 0) then return end
    K.activityAt=rt+.1
    local down=poll(activityKeys)
    for _,held in pairs(down or {})do if held then A.BudgetActivity("foreground key");break end end
end
function A.KeysFrame()
    if not K.lib then return end
    A.KeysActivity()
    if K.capture then
        local down = poll(A.KeysCaptureList())
        local got, why = A.KeysCaptureStep(K.capture, down)
        local rt = (GetCurRealTime and GetCurRealTime()) or 0
        if got then
            local cap = K.capture
            K.capture = nil
            A.KeysSet(cap.id, got.text, cap.done)
        elseif why and not K.capture.warned then
            K.capture.warned = true
            K.capture.note = why
            if K.capture.done then pcall(K.capture.done, nil, why) end
        elseif rt - (K.capture.t0 or rt) > 20 then
            local cap = K.capture
            K.capture = nil
            log("capture for " .. cap.id .. " timed out")
            if cap.done then pcall(cap.done, nil, "timed out - nothing pressed") end
        end
        return
    end
    local down = poll(K.list)
    local fired = A.KeysStep(K.st, K.binds, down)
    if #fired == 0 then return end
    local sup = A.KeysSuppressed()
    for _, id in ipairs(fired) do
        if sup then log(id .. " not run - " .. sup)
        else
            local ok, err = pcall(A.KEYS_RUN[id])
            log(id .. " (" .. tostring(K.binds[id].text) .. ")" .. ((ok and not err) and "" or (" - " .. tostring(err))))
        end
    end
end

-- rebinding (SETTINGS > KEYS)
function A.KeysCaptureStart(id, done)
    if not K.lib then if done then pcall(done, nil, "hotkeys are not available: " .. tostring(K.why)) end return end
    K.capture = { id = id, done = done, t0 = (GetCurRealTime and GetCurRealTime()) or 0 }
    log("capturing a new binding for " .. id)
end
function A.KeysCaptureCancel() K.capture = nil end
function A.KeysCapturing() return K.capture and K.capture.id or nil end
function A.KeysSet(id, text, done)
    local b, why = A.KeysParse(text)
    if not b then if done then pcall(done, nil, why) end return false, why end
    for other, ob in pairs(K.binds) do
        if other ~= id and ob.text == b.text then
            local msg = b.text .. " is already used for: " .. tostring(other)
            if done then pcall(done, nil, msg) end
            return false, msg
        end
    end
    udSet("aic_keys_" .. id, b.text)
    K.binds[id] = b
    K.list = A.KeysPollList(K.binds)
    K.st.held = K.st.held or {}
    K.st.held[id] = true   -- the keys that set it are still down: it must be released before it fires
    log("binding " .. id .. " = " .. b.text)
    if done then pcall(done, b.text) end
    return true
end
function A.KeysReset(id)
    for _, k in ipairs(A.KEYS) do if k.id == id then return A.KeysSet(id, k.default) end end
end
function A.KeysStatus() return { on = K.lib ~= nil, why = K.why, binds = K.binds } end

-- MD could not hail (no target, or nobody to answer): say so in the console voice
if RegisterEvent then
    RegisterEvent("AIChat.hail_none", function(_, why)
        log("hail key: " .. tostring(why))
        if AddUITriggeredEvent then
            pcall(AddUITriggeredEvent, "ai_influence", "action", { type = "show_notification", message = tostring(why or "Nobody to hail.") })
        end
    end)
end

-- CLAUDE REA70 Part B2 (#208): every ai_influence UI event rides the router envelope (AI_Influence.EmitUi, aic_uix.lua), so no
-- call site changes. Armed on the first live frame below; gates never run one, so their AddUITriggeredEvent stubs see the
-- one-event calls as before. The envelope carries flat string-keyed tables only: a nested table or a list keeps the one-event
-- path, so nothing reaches MD stringified ("table: 0x..."). Other screens pass through untouched.
function A.UiNested(p)
    if type(p) ~= "table" then return false end
    for k, v in pairs(p) do if type(v) == "table" or type(k) ~= "string" then return true end end
    return false
end
function A.ArmUiRouter()
    if A._uiRouterArmed or type(AddUITriggeredEvent) ~= "function" or type(A.EmitUi) ~= "function" then return false end
    A._uiRouterArmed = true
    local inner = AddUITriggeredEvent
    AddUITriggeredEvent = function(screen, control, ...)
        if screen == "ai_influence" and select("#", ...) <= 1 and not A.UiNested((...)) then return A.EmitUi(control, (...)) end
        return inner(screen, control, ...)
    end
    log("UI events ride the router (REA70 Part B2)")
    return true
end

-- boot: the bindings, the DLL, and the one per-frame poll this addon owns
-- 709 (GH #138, a Nexus player: "1 system failed to start - hotkeys"): an error here used to stop the file before its loaded line,
-- so the health page could only say the file never started. Now the file always reports, and the hotkeys row names the reason.
local bootOk, bootErr = pcall(function()
    A.KeysLoadBinds()
    -- CLAUDE SPEC-HARNESS-1 (Ken 2026-11-29): the one per-frame hook this addon owns also ticks the development test harness when it
    -- is present (A.HarnessTick - aic_harness.lua, never in a release; nil there). KeysFrame itself does nothing without the DLL.
    loadDll()
    if SetScript then
        -- GEMINI AGENT-WAYS REA70-ENVELOPE-1 (#208) + #59 PERF-8: arm paced queues on first live onUpdate frame.
        local cardPacedArmed = false
        local httpPacedArmed = false
        SetScript("onUpdate", function()
            if A.HarnessTick then pcall(A.HarnessTick) end
            if not httpPacedArmed and A.SetFrameWorkPaced then
                httpPacedArmed = true
                local hc = rawget(_G, "AIC_HTTP")
                if hc and hc.SetCallbackPaced then pcall(hc.SetCallbackPaced, true) end
                pcall(A.SetFrameWorkPaced, true)
                if A.SetBudgetPersistPaced then pcall(A.SetBudgetPersistPaced, true) end
            end
            if A.HttpCallbackTick then pcall(A.HttpCallbackTick) end
            if A.FrameWorkTick then pcall(A.FrameWorkTick) end
            if A.BudgetPersistTick then pcall(A.BudgetPersistTick) end
            if not cardPacedArmed and A.SetCardQueuePaced then
                cardPacedArmed = true
                pcall(A.SetCardQueuePaced, true)
                if A.SetJournalCompactPaced then pcall(A.SetJournalCompactPaced, true) end
                if A.SetJournalAppendPaced then pcall(A.SetJournalAppendPaced, true) end
            end
            if A.CardQueueTick then pcall(A.CardQueueTick) end
            if A.JournalFlushTick then pcall(A.JournalFlushTick) end
            if A.BusFlushTick then pcall(A.BusFlushTick) end
            if A.OpordFlushTick then pcall(A.OpordFlushTick) end
            if A.JournalCompactTick then pcall(A.JournalCompactTick) end
            if not A._uiRouterArmed and A.ArmUiRouter then pcall(A.ArmUiRouter) end   -- CLAUDE REA70 Part B2 (#208)
            pcall(A.KeysFrame)
        end)
    end
end)
if not bootOk then K.lib, K.why = nil, "start failed: " .. tostring(bootErr); log("hotkeys unavailable - " .. K.why) end
log("aic_keys.lua loaded (" .. (K.lib and "on" or ("off: " .. tostring(K.why))) .. "; hub " .. tostring(A.KeysBinding("hub"))
    .. ", hail " .. tostring(A.KeysBinding("hail")) .. ", tracker " .. tostring(A.KeysBinding("tracker")) .. ")")
