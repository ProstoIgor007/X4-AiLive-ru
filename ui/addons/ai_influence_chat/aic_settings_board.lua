-- aic_settings_board.lua - UI-24 THE SETTINGS BOARD, the facts (pure; settingsboardgate). The approved "AiLive UI - Every
-- Screen" canvas, Settings board. Every fact comes from the rows SETTINGS already lists (aic_hub.lua hub.settingsItems): no
-- setting is re-implemented here, and nothing is set from this file.
--   EVERY SETTING          each tab with its count and its groups (aic_hub.lua SET_GROUPS order; a row with no group under
--                          GENERAL, first) - the same counts the classic page shows
--   a group's rows         in list order
--   the default            only where the code knows it: a tuned row's built value (aic_tune.lua TuneBase - a profile's value
--                          for its members); every other row has no default mark and is never called changed
--   CHANGED FROM DEFAULT   the rows whose known default differs from what they are now
--   IS IT RUNNING          the background systems since the last reload (aic_health.lua ticks): ran / held by the hourly
--                          budget / failed / not run yet
-- ASCII only in every literal (#422).

AI_Influence = AI_Influence or {}
local A = AI_Influence

A.SETB = A.SETB or { look = 1 }
local GENERAL = "GENERAL"
A.SETB.GENERAL = GENERAL

local function s(x) return tostring(x == nil and "" or x) end
local function groupOf(it, fn) return (fn and fn(it)) or GENERAL end

-- pure: the scoreboard. items = hub.settingsItems(...); cats = SET_CATS; groupsOf = SET_GROUPS; gfn(it) -> its group or nil
-- -> { { name, count, groups = { { name, n } } } } in cats order, and the total
function A.SetBoardScore(items, cats, groupsOf, gfn)
    local out, by, total = {}, {}, 0
    for _, c in ipairs(cats or {}) do by[c] = { name = c, count = 0, groups = {}, gi = {} }; out[#out + 1] = by[c] end
    for _, it in ipairs(type(items) == "table" and items or {}) do
        local c = type(it) == "table" and by[it.cat]
        if c then
            c.count, total = c.count + 1, total + 1
            local g = groupOf(it, gfn)
            if not c.gi[g] then c.gi[g] = { name = g, n = 0 }; c.groups[#c.groups + 1] = c.gi[g] end
            c.gi[g].n = c.gi[g].n + 1
        end
    end
    for _, c in ipairs(out) do
        local order = {}
        for i, g in ipairs((groupsOf or {})[c.name] or {}) do order[g] = i end
        table.sort(c.groups, function(a, b)
            local oa = (a.name == GENERAL) and 0 or (order[a.name] or 999)
            local ob = (b.name == GENERAL) and 0 or (order[b.name] or 999)
            if oa ~= ob then return oa < ob end
            return a.name < b.name
        end)
        c.gi = nil
    end
    return out, total
end

-- pure: one tab's group, its rows in list order
function A.SetBoardRows(items, cat, group, gfn)
    local out = {}
    for _, it in ipairs(type(items) == "table" and items or {}) do
        if type(it) == "table" and it.cat == cat and groupOf(it, gfn) == group then out[#out + 1] = it end
    end
    return out
end

local function same(a, b)
    if a == b then return true end
    local x, y = tonumber(a), tonumber(b)
    return x ~= nil and y ~= nil and math.abs(x - y) < 1e-9
end
A.SetBoardSame = same

-- pure: a row's built value, when the code knows it (a tuned row only); base(key) -> aic_tune TuneBase. Returns the value as the
-- row's get() gives it (a choice as its option id), and the raw value to set it back with
function A.SetBoardDefault(it, base)
    -- live #1106b357: a row with no tune key may state its built value (def); RESET then goes through its own setter
    if type(it) == "table" and not it.tune and it.def ~= nil and (it.kind == "bool" or it.kind == "choice" or it.kind == "step") then
        if it.kind == "choice" then return tostring(it.def), it.def end
        return it.def, it.def
    end
    if type(it) ~= "table" or not it.tune or type(base) ~= "function" then return nil end
    -- 730 (seen live 725): a typed row (a layer's model, an address) has a built value too - list it and let RESET put it back
    if it.kind ~= "bool" and it.kind ~= "choice" and it.kind ~= "step" and it.kind ~= "text" then return nil end
    local ok, v = pcall(base, it.tune)
    if not ok or v == nil then return nil end
    -- live 185: aic_tune keeps an MD bool minted 0 as the number 0 (its and/or idiom), and 0 is true in Lua - the board read
    -- "OFF - default ON" for two rows built OFF
    if it.kind == "bool" and type(v) == "number" then v = (v ~= 0) end
    if it.kind == "choice" then return tostring(v), v end
    if it.kind == "text" then return tostring(v), tostring(v) end
    return v, v
end

-- pure: a row now: { now, def, raw, changed, nowText, defText }
function A.SetBoardState(it, base)
    local st = {}
    if type(it) ~= "table" then return st end
    if it.get then local ok, v = pcall(it.get); if ok then st.now = v end end
    st.def, st.raw = A.SetBoardDefault(it, base)
    st.changed = (st.def ~= nil and st.now ~= nil and not same(st.now, st.def)) or false
    local function optText(id)
        for _, o in ipairs(it.opts or {}) do if s(o.id) == s(id) then return s(o.text) end end
        return string.upper(s(id))
    end
    if it.kind == "bool" then
        if st.now ~= nil then st.nowText = st.now and "ON" or "OFF" end
        if st.def ~= nil then st.defText = st.def and "ON" or "OFF" end
    else
        if it.text then local ok, t = pcall(it.text); if ok and t ~= nil then st.nowText = (s(t):gsub(" %- YOUR CHOICE$", "")) end end
        if it.kind == "text" and st.now ~= nil and s(st.now) == "" then st.nowText = "NOT SET" end
        if st.def ~= nil then
            if it.kind == "text" then st.defText = (s(st.def) == "") and "NOT SET" or s(st.def)
            elseif it.kind == "choice" then st.defText = optText(st.def)
            elseif it.fmt then local ok, t = pcall(it.fmt, st.def); st.defText = ok and s(t) or s(st.def)
            else st.defText = s(st.def) end
        end
    end
    return st
end

-- pure: every row changed from its known default, in list order -> { it, id, label, cat, group, nowText, defText, raw }
function A.SetBoardChanged(items, base, gfn)
    local out = {}
    for _, it in ipairs(type(items) == "table" and items or {}) do
        local st = A.SetBoardState(it, base)
        if st.changed then
            out[#out + 1] = { it = it, id = it.id, label = s(it.label), cat = it.cat, group = groupOf(it, gfn),
                              nowText = st.nowText or "?", defText = st.defText or "?", raw = st.raw }
        end
    end
    return out
end

-- pure: IS IT RUNNING since the last reload. ticks = aic_health's { [name] = { runs, out = { outcome = n } } }; expect =
-- A.HEALTH_TICKS (the ones that should report). A system counts once: failed (an error outcome) > ran > held by the hourly
-- budget (its only outcome) > not run yet (expected, no report)
-- 476: elapsed = game seconds since the reload (A.HealthElapsed); a system that has not run is NOT DUE YET (waiting) inside its
-- schedule (every x 1.5 + 60 s) and OVERDUE past it - quiet stays the two together. Without elapsed or a schedule: quiet only.
A.SETB_DUE = function(every) return (tonumber(every) or 0) * 1.5 + 60 end
function A.SetBoardRunning(ticks, expect, elapsed)
    local r = { ran = 0, held = 0, failed = 0, quiet = 0, n = 0, waiting = 0, overdue = 0 }
    local seen, everyOf = {}, {}
    for _, e in ipairs(type(expect) == "table" and expect or {}) do
        if type(e) == "table" and e[1] then everyOf[s(e[1])] = (A.HealthEvery and A.HealthEvery(e)) or tonumber(e.every) end
    end
    local function one(name)
        if seen[name] then return end
        seen[name] = true
        r.n = r.n + 1
        local t = type(ticks) == "table" and ticks[name] or nil
        local out = (type(t) == "table" and type(t.out) == "table") and t.out or {}
        local runs = type(t) == "table" and (tonumber(t.runs) or 0) or 0
        if (tonumber(out.error) or 0) > 0 then r.failed = r.failed + 1
        elseif runs <= 0 then
            r.quiet = r.quiet + 1
            local ev, el = everyOf[name], tonumber(elapsed)
            if ev and el then
                if el <= A.SETB_DUE(ev) then r.waiting = r.waiting + 1 else r.overdue = r.overdue + 1 end
            end
        else
            local other = false
            for k, n in pairs(out) do if k ~= "budget held" and (tonumber(n) or 0) > 0 then other = true end end
            if other then r.ran = r.ran + 1 else r.held = r.held + 1 end
        end
    end
    for _, e in ipairs(type(expect) == "table" and expect or {}) do if type(e) == "table" and e[1] then one(s(e[1])) end end
    local names = {}
    for name in pairs(type(ticks) == "table" and ticks or {}) do names[#names + 1] = s(name) end
    table.sort(names)
    for _, name in ipairs(names) do one(name) end
    return r
end

-- CLAUDE QOL-SETTINGS-1 (Ken 2026-11-21 approved; players said they cannot find their way, #141 never found 'Small-craft pilots
-- serve as' among 513 rows): SEARCH and STARTER PRESETS. Pure: nothing is set from this file (the board applies a plan through
-- aic_tune.lua's own TuneSet, so a preset only ever sets rows SETTINGS already lists).

-- RU: string.lower may be locale-aware and is not safe for UTF-8 - fold ASCII and the Russian capitals by hand
local function ruLower(x)
    x = x:gsub("[A-Z]", function(c) return string.char(c:byte() + 32) end)
    x = x:gsub("\208([\144-\159])", function(c) return "\208" .. string.char(c:byte() + 32) end)   -- A-P
    x = x:gsub("\208([\160-\175])", function(c) return "\209" .. string.char(c:byte() - 32) end)   -- R-YA
    x = x:gsub("\208\129", "\209\145")   -- YO
    return x
end

-- pure: the rows whose name, help, tab or group hold every word typed (any case), in list order, at most max (default 40)
-- RU: a Russian word finds the row by the Russian text the screen shows (aic_ru.lua A.RuText), as well as by the English one
function A.SetBoardSearch(items, q, gfn, max)
    local words = {}
    for w in ruLower(s(q)):gmatch("%S+") do words[#words + 1] = w end
    if #words == 0 then return {} end
    local out, cap = {}, tonumber(max) or 40
    local tr = A.RuText or A.RuTranslate
    local function ru(x)
        if type(tr) ~= "function" then return x end
        local ok, r = pcall(tr, x)
        return (ok and type(r) == "string") and r or x
    end
    for _, it in ipairs(type(items) == "table" and items or {}) do
        if type(it) == "table" then
            local label, note, cat, grp = s(it.label), s(it.note), s(it.cat), s(groupOf(it, gfn))
            local hay = ruLower(label .. " " .. note .. " " .. cat .. " " .. grp .. " " ..
                               ru(label) .. " " .. ru(note) .. " " .. ru(cat) .. " " .. ru(grp))
            local all = true
            for _, w in ipairs(words) do if not hay:find(w, 1, true) then all = false break end end
            if all then out[#out + 1] = it; if #out >= cap then break end end
        end
    end
    return out
end

-- the starter presets: each names only existing tuned rows; STANDARD puts every row any preset touches back to its default
A.SETB.PRESET_KEYS = { "m_ncmCrew", "m_careerGates", "m_reportBy", "m_reportChain", "m_questions", "m_mandate" }
A.SETB.PRESETS = {
    { id = "SIMPLE", label = "SIMPLE",
      note = "Every pilot is an officer, no career requirements, reports come as messages up the chain, no questions after orders, no objections to missions.",
      set = { m_ncmCrew = 0, m_careerGates = false, m_reportBy = 0, m_reportChain = true, m_questions = 0, m_mandate = 0 } },
    { id = "STANDARD", label = "STANDARD", note = "These rows back to how AiLive was built.", reset = true },
    { id = "FULL", label = "FULL MILITARY",
      note = "Small-craft pilots enlisted, career requirements, officers call you to report up the chain, ask questions by skill, object to missions and review them.",
      set = { m_ncmCrew = 1, m_careerGates = true, m_reportBy = 1, m_reportChain = true, m_questions = 1, m_mandate = 2 } },
}

-- pure: a preset id -> { { key, value } } in PRESET_KEYS order, or nil. base(key) -> a row's built value (aic_tune TuneBase);
-- STANDARD leaves out a row whose built value is unknown (it is never guessed)
function A.SetBoardPresetPlan(id, base)
    local p
    for _, x in ipairs(A.SETB.PRESETS) do if x.id == id then p = x end end
    if not p then return nil end
    local plan = {}
    for _, k in ipairs(A.SETB.PRESET_KEYS) do
        local v
        if p.reset then v = (type(base) == "function") and base(k) or nil else v = p.set[k] end
        if v ~= nil then plan[#plan + 1] = { key = k, value = v } end
    end
    return plan
end

if DebugError then DebugError("[AICHAT][SETB] aic_settings_board.lua loaded") end
