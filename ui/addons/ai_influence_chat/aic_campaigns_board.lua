-- aic_campaigns_board.lua - UI-28 FLEET > CAMPAIGNS, the facts (the approved "AiLive UI - Every Screen" canvas, Campaigns
-- board; UI-CANVAS-4, Ken 2026-11-03: a second FLEET view beside THE OPERATIONS ROOM). Pure: it reads only Codex's read model
-- AI_Influence.UndertakingView() (aic_undertakings.lua) - the campaigns, operations and missions the player has genuinely
-- learned, each at the version learned, aged from when it was SEEN (passing it on does not make it newer). It never reads a
-- private record, never issues an order and never asks a model. The first campaigns are another realm's classified ones
-- (SPEC754-SLICE-1), so nothing here is the player's to order. ASCII only in every literal (campaignsboardgate).
AI_Influence = AI_Influence or {}
local A = AI_Influence
A.CAMPB = A.CAMPB or {}

local function s(x) return tostring(x == nil and "" or x) end

-- the lifecycle family agreed on the SPEC-754 CONTRACT row, and its tone on screen
A.CAMPB.LIFE_TONE = { PROPOSED = "dim", AUTHORIZED = "accent", ACTIVE = "good", PAUSED = "gold", CLOSED = "label" }
-- the record's receipt in the report-verbs contract's own words; anything else was not seen
A.CAMPB.LAST_WORD = { ACCEPTED = "ACCEPTED", ["NO ORDER GIVEN"] = "NO ORDER GIVEN" }
local OBJECTIVE = { MET = "met", ["NOT MET"] = "not met" }
local ROOT = { campaign = true, undertaking = true }

-- pure: how long ago a record was seen, in game time; an unknown clock says so (never "just now")
function A.CampaignAgo(age, unknown)
    if unknown or type(age) ~= "number" or age ~= age or age < 0 or age == math.huge then return "when, not known" end
    if age < 120 then return "moments before" end
    if age < 7200 then return math.floor(age / 60) .. " min ago" end
    if age < 172800 then return math.floor(age / 3600) .. " h ago" end
    return math.floor(age / 86400) .. " days ago"
end

-- pure: the record's own words, without the "LEVEL NAME: " the owner puts in front of every secret
function A.CampaignWords(r)
    local t = s(r and r.text)
    local pre = s(r and r.level):upper() .. " " .. s(r and r.name) .. ": "
    if r and r.name and t:sub(1, #pre) == pre then t = t:sub(#pre + 1) end
    return t
end

-- pure: what a row is called on screen
function A.CampaignTitle(r)
    local n = s(r.name)
    if r.level == "operation" then return "Operation " .. n end
    if r.level == "mission" or r.level == "task" then return n .. " (mission)" end
    return n
end

-- pure: the whole view.
-- view = UndertakingView() -> { rows = { { id, revision, kind, level, owner, target, sector, parent, name, lifecycle, receipt,
--   objective, text, observedAt, age, clockUnknown, actions } }, viewRevision, actions }; nameOf(faction) -> the realm's name
-- -> { camps = { { id, name, life, tone, purpose, who, theatre, seen, parts, found, rows = { row } } },
--      counts = { known, under, closed }, rev }
-- row = { id, depth, level, title, task, who, life, tone, word, met, seen, fields = { { k, v } }, actions, history }
function A.CampaignBoard(view, nameOf)
    nameOf = nameOf or s
    local rows = (type(view) == "table" and type(view.rows) == "table") and view.rows or {}
    local byId, kids, order = {}, {}, {}
    for _, r in ipairs(rows) do
        if type(r) == "table" and type(r.id) == "string" and r.id ~= "" and not byId[r.id] then byId[r.id] = r; order[#order + 1] = r end
    end
    for _, r in ipairs(order) do
        if r.parent and byId[r.parent] then
            kids[r.parent] = kids[r.parent] or {}
            table.insert(kids[r.parent], r)
        end
    end
    local function nm(f) local ok, n = pcall(nameOf, f); return (ok and n and s(n) ~= "") and s(n) or s(f) end
    local function row(r, depth)
        local life = s(r.lifecycle)
        local seen = A.CampaignAgo(r.age, r.clockUnknown)
        local word = A.CAMPB.LAST_WORD[s(r.receipt)] or "NOT CONFIRMED"
        local met = OBJECTIVE[s(r.objective)] or "not known"
        local actions = {}
        for _, a in ipairs(type(r.actions) == "table" and r.actions or {}) do
            if type(a) == "table" and a.label then actions[#actions + 1] = { label = s(a.label), why = s(a.why), on = a.on ~= false } end
        end
        return { id = r.id, depth = depth, level = s(r.level), title = A.CampaignTitle(r), task = A.CampaignWords(r),
            who = nm(r.owner), life = life, tone = A.CAMPB.LIFE_TONE[life] or "dim", word = word, met = met, seen = seen,
            fields = { { "REALM", nm(r.owner) }, { "AGAINST", nm(r.target) }, { "THEATRE", s(r.sector) },
                       { "WHAT YOU KNOW", A.CampaignWords(r) }, { "SEEN", seen .. " - as it stood then; passing it on does not make it newer" },
                       { "ITS AIM MET", met }, { "LAST WORD", word } },
            actions = actions,
            history = { "Version " .. s(r.revision) .. ", learned from your sources; seen " .. seen .. "." } }
    end
    -- a campaign's operations in order, each followed by its missions
    local function tree(parentId, depth, out)
        local list = kids[parentId] or {}
        table.sort(list, function(a, b) return s(a.id) < s(b.id) end)
        for _, k in ipairs(list) do
            out[#out + 1] = row(k, depth)
            tree(k.id, depth + 1, out)
        end
        return out
    end
    local camps, under, closed = {}, 0, 0
    local function card(c, rs)
        local ops, missions = 0, 0
        for _, x in ipairs(rs) do
            if x.level == "operation" then ops = ops + 1 elseif x.level == "mission" or x.level == "task" then missions = missions + 1 end
        end
        c.parts = ops .. " operation" .. (ops == 1 and "" or "s") .. ", " .. missions .. " mission" .. (missions == 1 and "" or "s") .. " known"
        c.rows = rs
        camps[#camps + 1] = c
    end
    for _, r in ipairs(order) do
        if ROOT[r.level] and not (r.parent and byId[r.parent]) then
            local top = row(r, 0)
            local rs = { top }
            tree(r.id, 1, rs)
            card({ id = r.id, name = s(r.name), life = top.life, tone = top.tone, purpose = top.task,
                   who = nm(r.owner) .. " against " .. nm(r.target), theatre = s(r.sector), seen = top.seen, found = true }, rs)
            if r.lifecycle == "CLOSED" then closed = closed + 1 elseif r.lifecycle == "ACTIVE" or r.lifecycle == "AUTHORIZED" then under = under + 1 end
        end
    end
    -- an operation or mission learned without its campaign: grouped by who and whom, and said so
    local loose, looseKeys = {}, {}
    for _, r in ipairs(order) do
        if not ROOT[r.level] and not (r.parent and byId[r.parent]) then
            local k = s(r.owner) .. "|" .. s(r.target)
            if not loose[k] then loose[k] = {}; looseKeys[#looseKeys + 1] = k end
            table.insert(loose[k], r)
        end
    end
    for _, k in ipairs(looseKeys) do
        local first = loose[k][1]
        local rs = {}
        table.sort(loose[k], function(a, b) return s(a.id) < s(b.id) end)
        for _, r in ipairs(loose[k]) do rs[#rs + 1] = row(r, 0); tree(r.id, 1, rs) end
        card({ id = "loose|" .. k, name = "NOT UNCOVERED", life = "", tone = "dim",
               purpose = "Part of a campaign of " .. nm(first.owner) .. " against " .. nm(first.target) .. " - the campaign itself is not known to you.",
               who = nm(first.owner) .. " against " .. nm(first.target), theatre = s(first.sector), seen = rs[1].seen, found = false }, rs)
    end
    return { camps = camps, counts = { known = #camps - #looseKeys, under = under, closed = closed },
             rev = (type(view) == "table" and s(view.viewRevision)) or "" }
end

-- pure: the header's two settings in their own page words (SETTINGS > MILITARY > AI FORCES)
function A.CampaignSettingsWords(cfg)
    cfg = type(cfg) == "table" and cfg or {}
    return { mode = (tonumber(cfg.mode) == 0) and "OFF" or "RECORDED", on = tonumber(cfg.mode) ~= 0,
             access = (tonumber(cfg.access) == 0) and "CURRENT MILITARY ACCESS" or "PERSONAL KNOWLEDGE" }
end

if DebugError then DebugError("[AICHAT][CAMPB] aic_campaigns_board.lua loaded") end
