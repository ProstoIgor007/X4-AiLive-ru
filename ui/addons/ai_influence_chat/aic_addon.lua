-- aic_addon.lua - ADDON-API-1 (Ken 2026-11-11 "implement your recommended changes"): a small, stable surface for add-ons that run
-- beside AiLive (first user: a player's speech add-on). Read-only: it LABELS model requests and ANNOUNCES two moments. It changes
-- no prompt, no order, no money and no dice, and it makes no model call. Five things:
--   1. header X-AiLive-Category on each model request - the category the meter already tracks (conv, plans, news, voices ...)
--   2. headers X-AiLive-Speaker-Seed / -Name / -Serves-Player / -Rank on a conversation turn
--   3. header X-AiLive-Reask on a receipt re-ask: done | rewrite | promotion
--   4. event "reply": a reply reached the chat            { seed, name, serves_player, ok, text, said, n }
--   5. event "officer_report": a report opened in the chat { id, seed, text }
-- An add-on announces itself and listens (same Lua state, any load order after this file):
--     local v = AI_Influence.AddonEnable("my_addon")        -- the interface version, or nil when the player turned it OFF
--     AI_Influence.AddonOn("my_addon", "reply", function(p) ... end)
-- SETTINGS > OTHER > INTERFACE "Add-on interface" WHEN AN ADD-ON ASKS* / ALWAYS / OFF. With no add-on installed the default sends
-- nothing and wraps nothing: every request and every callback is exactly what it was. Headers, never body fields: a strict
-- OpenAI-shaped backend may refuse a body field it does not know. Gate: tools/addongate_test.py. ASCII only.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][ADDON] " .. tostring(m)) end end

A.ADDON = A.ADDON or {}
if A.ADDON.mode == nil then A.ADDON.mode = 1 end   -- "Add-on interface" 1 WHEN AN ADD-ON ASKS* / 2 ALWAYS / 0 OFF
A.ADDON_VERSION = 1
A.ADDON_EVENTS = { reply = true, officer_report = true }
-- runtime only, never saved: who asked, and who listens
A._addon = A._addon or { asked = {}, on = {}, n = 0 }

-- pure: is the interface live right now?
function A.AddonActive()
    local mode = tonumber(A.ADDON.mode) or 1
    if mode == 0 then return false end
    if mode == 2 then return true end
    return next(A._addon.asked) ~= nil
end

-- an add-on says it is here -> the interface version, or nil when the player has it OFF
function A.AddonEnable(name)
    name = tostring(name or ""):gsub("[^%w_%-%.]", ""):sub(1, 40)
    if name == "" then return nil end
    if not A._addon.asked[name] then
        A._addon.asked[name] = true
        log("add-on '" .. name .. "' asked for the interface (version " .. A.ADDON_VERSION .. ")"
            .. ((tonumber(A.ADDON.mode) == 0) and " - it is OFF in SETTINGS > OTHER > INTERFACE" or ""))
    end
    if tonumber(A.ADDON.mode) == 0 then return nil end
    return A.ADDON_VERSION
end

-- listen to one of A.ADDON_EVENTS -> true, or false with a reason. A listener is kept while the setting is OFF and simply not called.
function A.AddonOn(name, event, fn)
    if type(fn) ~= "function" then return false, "a function is required" end
    event = tostring(event or "")
    if not A.ADDON_EVENTS[event] then return false, "unknown event '" .. event .. "'" end
    A.AddonEnable(name)
    A._addon.on[event] = A._addon.on[event] or {}
    table.insert(A._addon.on[event], { name = tostring(name or ""), fn = fn })
    return true
end

-- announce a moment to whoever listens. A listener's error is logged once per add-on and never reaches the caller.
function A.AddonEmit(event, payload)
    if not A.AddonActive() then return 0 end
    local list, sent = A._addon.on[event], 0
    for _, l in ipairs(list or {}) do
        local ok, err = pcall(l.fn, payload)
        if ok then sent = sent + 1
        elseif not l.failed then
            l.failed = true
            log("listener of '" .. l.name .. "' for '" .. tostring(event) .. "' failed: " .. tostring(err))
        end
    end
    return sent
end

-- pure: a value that is safe inside one HTTP header line - printable ASCII only, no line break can survive, at most 80 characters
function A.AddonHeaderValue(v)
    local s = tostring(v == nil and "" or v)
    s = s:gsub("[%c]", " "):gsub("[\128-\255]", "?"):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    return s:sub(1, 80)
end

-- who is speaking in this conversation -> { seed, name, serves, rank } or nil when the interface is not live
function A.AddonSpeaker(ctx)
    if not A.AddonActive() or type(ctx) ~= "table" then return nil end
    local seed = tostring(ctx.npc_seed or ctx.seed or "")
    local serves = (tostring(ctx.real_facid or "") == "player") or (tostring(ctx.npc_owned or "") == "1")
    local rank = ""
    if serves and seed ~= "" and A.RankTitleForSeed then
        local ok, r = pcall(A.RankTitleForSeed, seed)
        if ok and r then rank = tostring(r) end
    end
    return { seed = seed, name = tostring(ctx.target_name or ctx.target or ""), serves = serves, rank = rank }
end

-- pure: the labels for one model request -> { { name, value }, ... } ({} when the interface is not live)
function A.AddonHeaders(opts)
    if not A.AddonActive() or type(opts) ~= "table" then return {} end
    local out = { { "X-AiLive-Addon-Api", tostring(A.ADDON_VERSION) } }
    local function add(k, v)
        v = A.AddonHeaderValue(v)
        if v ~= "" then out[#out + 1] = { k, v } end
    end
    add("X-AiLive-Category", opts._cat or opts.cat)
    add("X-AiLive-Reask", opts.reask)
    local sp = opts.speaker
    if type(sp) == "table" then
        add("X-AiLive-Speaker-Seed", sp.seed)
        add("X-AiLive-Speaker-Name", sp.name)
        add("X-AiLive-Speaker-Serves-Player", sp.serves and "1" or "0")
        add("X-AiLive-Speaker-Rank", sp.rank)
    end
    return out
end

-- the conversation's reply callback, tapped: the original is called first and exactly as before, then "reply" is announced.
-- Not live, or nobody listens -> the very same function comes back.
function A.AddonReplyTap(ctx, said, onReply)
    if type(onReply) ~= "function" or not A.AddonActive() then return onReply end
    local list = A._addon.on.reply
    if not list or #list == 0 then return onReply end
    local n = 0
    return function(ok, text, ...)
        onReply(ok, text, ...)
        n = n + 1
        local sp = A.AddonSpeaker(ctx) or {}
        pcall(A.AddonEmit, "reply", { seed = sp.seed or "", name = sp.name or "", serves_player = sp.serves and true or false,
            ok = ok and true or false, text = tostring(text or ""), said = tostring(said or ""), n = n })
    end
end

log("aic_addon.lua loaded")
