-- aic_force.lua - THE WHOLE FORCE (FORCE-1; Ken 2026-11-14, live on 653: "she doesn't understand the difference between our
-- fleet (corps) and her vanilla fleet").
--
-- Seen: Admiral Akira Jackson, whose post is "the Fleet" and who has 26 officers seated under her, was asked "what is your
-- assessment of our fleet strength, and makeup" and answered "eight corvettes plus my flagship", then "No ships under my direct
-- command have been lost" an hour after the Helios went down. Her briefing was honest and incomplete: YOUR FLEET lists the ships
-- in her own formation (the engine's commander links), the corps chain lists the officers seated under her, and nothing adds the
-- two up. A derived fact belongs in the briefing, not in what the officer can work out (the #367 rule).
--
-- This file states the sum: every ship that answers to an officer - their own, their own formation, and the ships of every
-- officer seated under them at any depth with those officers' formations - by size, by task, by name and by sector, with the
-- ships lost in the last day. The head of the chain also learns which of the Commander's ships no officer of theirs holds.
-- It rides on the Commander's own line when that line is about the fleet (a fact that must beat the officer's own earlier
-- answers rides there), through one marked hook in aic_providers.lua.
-- Read from: the Corps census (A._corpsOfficersAll), the corps chain (aic_mandate.lua AuthChainUnder / AuthChainBelow), the
-- loss log (A._mia.losses). Nothing is stored. No model call of its own. Governed by SETTINGS > MILITARY "orders go down the
-- corps chain" (m_authChain): with the chain off no officer has a force beyond their formation and nothing is attached.
-- Consumers: an own officer's answer in conversation. ASCII only.
local A = AI_Influence
if not A then return end
local function log(m) if DebugError then DebugError("[AICHAT][FORCE] " .. tostring(m)) end end
local function s(x) return tostring(x == nil and "" or x) end
local function num(x) return tonumber(x) or 0 end
local function ships(n) return n .. ((n == 1) and " ship" or " ships") end

A.FORCE_K = A.FORCE_K or { lossHours = 24, names = 40, sectors = 5, losses = 4 }
local K = A.FORCE_K

-- ---------------------------------------------------------------- pure (forcegate)
-- 667 (Codex's review of 661): did the loss record land READABLE? A card, or a save that truly has none ("empty" / no reason),
-- is a read; a card that failed to parse, failed its checksum or comes from a newer version is not - then nothing may be
-- said about losses, least of all "none".
function A.ForceLossRecordRead(card, reason)
    if type(card) == "table" then return true end
    return reason == nil or reason == "empty"
end
-- every ship under `id` by the engine's commander links, any depth -> { [ship id] = true }
function A.ForceFormation(rows, id)
    local kids = {}
    for _, r in ipairs(type(rows) == "table" and rows or {}) do
        local v = s(r.vcmd)
        if v ~= "" then
            kids[v] = kids[v] or {}
            kids[v][#kids[v] + 1] = s(r.id)
        end
    end
    local out, queue, guard = {}, { s(id) }, 0
    while #queue > 0 and guard < 2000 do
        local cur = table.remove(queue)
        guard = guard + 1
        for _, k in ipairs(kids[cur] or {}) do
            if not out[k] and k ~= s(id) then
                out[k] = true
                queue[#queue + 1] = k
            end
        end
    end
    return out
end
-- the force of the officer on ship ownId, whose corps chain seats the officers on the ships chainIds (any depth)
-- -> { all = rows that answer to him, form = how many of them are in his own formation, chain = how many more come through
--      the chain, rest = the Commander's ships that do not answer to him, hasOwn }
function A.ForceOf(rows, ownId, chainIds)
    rows = type(rows) == "table" and rows or {}
    ownId = s(ownId)
    local mine, form = { [ownId] = true }, A.ForceFormation(rows, ownId)
    for k in pairs(form) do mine[k] = true end
    for _, cid in ipairs(type(chainIds) == "table" and chainIds or {}) do
        cid = s(cid)
        if cid ~= "" then
            mine[cid] = true
            for k in pairs(A.ForceFormation(rows, cid)) do mine[k] = true end
        end
    end
    local all, rest, seen, hasOwn, nForm = {}, {}, {}, false, 0
    for _, r in ipairs(rows) do
        local id = s(r.id)
        if id ~= "" and not seen[id] and s(r.ship):lower() ~= "space suit" then   -- a pilot adrift is not a ship of the fleet
            seen[id] = true
            if mine[id] then
                all[#all + 1] = r
                if id == ownId then hasOwn = true elseif form[id] then nForm = nForm + 1 end
            else
                rest[#rest + 1] = r
            end
        end
    end
    return { all = all, form = nForm, chain = #all - nForm - (hasOwn and 1 or 0), rest = rest, hasOwn = hasOwn }
end
local SIZES = { { "XL", "extra-large" }, { "L", "large" }, { "M", "medium" }, { "S", "small" } }
local RANK = { XL = 1, L = 2, M = 3, S = 4 }
-- "2 extra-large, 5 large, 20 medium, 8 small" ("" when no row carries a size)
function A.ForceSizes(list)
    local n, parts = {}, {}
    for _, r in ipairs(list) do n[s(r.cls)] = num(n[s(r.cls)]) + 1 end
    for _, z in ipairs(SIZES) do if num(n[z[1]]) > 0 then parts[#parts + 1] = n[z[1]] .. " " .. z[2] end end
    return table.concat(parts, ", ")
end
-- "30 fighting, 3 trading, 2 mining" ("" when the census carries no task for any of them). 661 (Codex's review): only a
-- ship the census calls a fighting ship is counted as one - a builder, any other task, and a ship with no task read are not.
function A.ForceTasks(list)
    local fight, trade, mine, build, other, known = 0, 0, 0, 0, 0, 0
    for _, r in ipairs(list) do
        local p = s(r.purpose):lower()
        if p ~= "" then known = known + 1 end
        if p == "fight" then fight = fight + 1
        elseif p == "trade" then trade = trade + 1
        elseif p == "mine" then mine = mine + 1
        elseif p == "build" then build = build + 1
        elseif p ~= "" then other = other + 1 end
    end
    if known == 0 then return "" end
    local parts = {}
    if fight > 0 then parts[#parts + 1] = fight .. " fighting" end
    if trade > 0 then parts[#parts + 1] = trade .. " trading" end
    if mine > 0 then parts[#parts + 1] = mine .. " mining" end
    if build > 0 then parts[#parts + 1] = build .. " building" end
    if other > 0 then parts[#parts + 1] = other .. " on other duties" end
    return table.concat(parts, ", ")
end
-- "3 x Asgard, Astra, Ceres" - the largest first, then by name; at most max groups, the rest counted
function A.ForceNames(list, max)
    local order, by = {}, {}
    for _, r in ipairs(list) do
        local name = s(r.ship)
        if name ~= "" then
            if not by[name] then
                by[name] = { name = name, n = 0, rank = RANK[s(r.cls)] or 5 }
                order[#order + 1] = by[name]
            end
            by[name].n = by[name].n + 1
            if (RANK[s(r.cls)] or 5) < by[name].rank then by[name].rank = RANK[s(r.cls)] or 5 end
        end
    end
    table.sort(order, function(a, b) if a.rank ~= b.rank then return a.rank < b.rank end return a.name < b.name end)
    max = math.max(1, math.floor(tonumber(max) or K.names))
    local parts, left = {}, 0
    for i, g in ipairs(order) do
        if i <= max then parts[#parts + 1] = (g.n > 1) and (g.n .. " x " .. g.name) or g.name else left = left + g.n end
    end
    return table.concat(parts, ", ") .. ((left > 0) and (" and " .. left .. " more") or "")
end
-- "Argon Prime 25, Second Contact II Flashpoint 5" - the fullest sector first
function A.ForceSectors(list, max)
    local order, by = {}, {}
    for _, r in ipairs(list) do
        local sec = s(r.sector)
        if sec ~= "" and sec ~= "?" then
            if not by[sec] then by[sec] = { sec = sec, n = 0 } order[#order + 1] = by[sec] end
            by[sec].n = by[sec].n + 1
        end
    end
    table.sort(order, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.sec < b.sec end)
    max = math.max(1, math.floor(tonumber(max) or K.sectors))
    local parts, left = {}, 0
    for i, g in ipairs(order) do
        if i <= max then parts[#parts + 1] = g.sec .. " " .. g.n else left = left + g.n end
    end
    return table.concat(parts, ", ") .. ((left > 0) and (", elsewhere " .. left) or "")
end
-- the ships lost within `hours` (the loss log's clock is game hours), newest first -> "the Helios in <sector>, 1 hour ago, to ..."
function A.ForceLosses(losses, hourNow, hours, max)
    local parts = {}
    hourNow, hours = num(hourNow), num(hours)
    max = math.max(1, math.floor(tonumber(max) or K.losses))
    for i = #(type(losses) == "table" and losses or {}), 1, -1 do
        local e = losses[i]
        local age = type(e) == "table" and (hourNow - (tonumber(e.d) or -1e9)) or 1e9
        if age >= 0 and age <= hours and s(e.ship) ~= "" and #parts < max then
            local h = math.floor(age)
            parts[#parts + 1] = "the " .. s(e.ship) .. ((s(e.sector) ~= "" and s(e.sector) ~= "?") and (" in " .. s(e.sector)) or "")
                .. ", " .. ((h <= 0) and "within the hour" or (h .. ((h == 1) and " hour ago" or " hours ago")))
                .. ((A.LossKiller and A.LossKiller(e)) or "")
        end
    end
    return parts
end
-- is the Commander's line about the fleet as a whole?
local ASK = { " fleet", " force ", " forces ", " strength", " makeup", " make up of ", " composition", " order of battle", " how many ships",
              " our ships", " my ships", " ships do ", " losses", " have we lost", " we lost ", " lost any", " vessels", " navy ", " armada",
              " capital ship", " warships" }
function A.ForceAsks(text)
    local q = " " .. s(text):lower():gsub("[^%w']+", " ") .. " "
    for _, w in ipairs(ASK) do if q:find(w, 1, true) then return true end end
    return false
end
-- the fact itself. f = ForceOf's result, head = true for the officer nobody stands above (the rest of the Commander's ships are
-- named to them), lost = ForceLosses' rows, or nil when the loss record has not been read yet (661: never "no losses" then)
function A.ForceText(f, head, lost, hours)
    if type(f) ~= "table" or type(f.all) ~= "table" or #f.all == 0 then return nil end
    local n, rest = #f.all, #f.rest
    local split = (f.hasOwn and "your own ship, " or "") .. f.form .. " in your own formation and " .. f.chain
        .. " more through the officers seated under you"
    local t
    -- 655 (live 654: "of the thirty-one vessels in our force, fourteen are not under my command" - the ships outside her chain
    -- were named after her own and read as part of them; replayed 0 of 4 right as sent): the head of the chain reads the whole
    -- fleet FIRST, then the part that is theirs, then the other part under its own count
    if head then
        t = "THE COMMANDER'S WHOLE FLEET (the Corps record and the ships' own commander links, this moment): " .. ships(n + rest) .. ". "
            .. n .. " of them answer to you - " .. split .. "."
            .. ((rest > 0) and (" The other " .. rest .. " answer to no officer of yours; they are counted in the " .. (n + rest)
                .. " and not in your " .. n .. ".") or " Every one of them answers to you.")
            .. " YOUR " .. n .. ":"
    else
        t = "THE FORCE THAT ANSWERS TO YOU (the Corps record and the ships' own commander links, this moment): " .. ships(n)
            .. " in all - " .. split .. "."
    end
    local sizes, tasks = A.ForceSizes(f.all), A.ForceTasks(f.all)
    if sizes ~= "" then t = t .. " By size: " .. sizes .. "." end
    if tasks ~= "" then t = t .. " By task: " .. tasks .. "." end
    t = t .. " The ships: " .. A.ForceNames(f.all, K.names) .. "."
    local where = A.ForceSectors(f.all, K.sectors)
    if where ~= "" then t = t .. " Where they are: " .. where .. "." end
    if head and rest > 0 then
        t = t .. " THE OTHER " .. rest .. ", outside your chain: " .. A.ForceNames(f.rest, K.names) .. "."
    end
    hours = math.floor(num(hours))
    if lost == nil then
        t = t .. " The loss record is not to hand yet: if he asks about losses, say you do not have them before you, and claim none."
    elseif type(lost) == "table" and #lost > 0 then
        t = t .. " Lost from the Commander's fleet in the last " .. hours .. " hours: " .. table.concat(lost, "; ") .. "."
    else
        t = t .. " No ship of the Commander's fleet was lost in the last " .. hours .. " hours."
    end
    return t .. " When the Commander says \"the fleet\", \"our fleet\" or \"our forces\" he means "
        .. ((head and rest > 0) and ("the whole fleet of " .. (n + rest) .. ", of which you lead " .. n) or "all of this force")
        .. ", never only your"
        .. " own formation: the YOUR FLEET part of your briefing lists that formation alone. An earlier line of yours that counted"
        .. " fewer ships, or no losses, is out of date. Answer from this when he asks about the fleet; do not recite it unasked"
end

-- ---------------------------------------------------------------- live
-- the fact for this officer on this line -> text | nil (not an own officer, nobody seated under them, the line is not about the
-- fleet, or the census has not read their ship)
function A.ForceFactsFor(ctx, text)
    if not A.ForceAsks(text) then return nil end
    if type(ctx) ~= "table" or not (A.NpcIsOwned and A.NpcIsOwned(ctx)) then return nil end
    if not (A.AuthChainUnder and A.AuthChainBelow) then return nil end
    local under = A.AuthChainUnder(ctx)
    if type(under) ~= "table" or #under == 0 then return nil end
    local rows = type(A._corpsOfficersAll) == "table" and A._corpsOfficersAll or {}
    local tok = A.ResolveNpcToken and A.ResolveNpcToken(ctx) or nil
    local own
    for _, r in ipairs(rows) do if s(r.token) == s(tok) then own = r break end end
    if not own then return nil end
    local ids = {}
    for _, o in ipairs(under) do ids[#ids + 1] = o.id end
    for _, o in ipairs(A.AuthChainBelow(ctx) or {}) do ids[#ids + 1] = o.id end
    local f = A.ForceOf(rows, own.id, ids)
    local c = (A.CorpsChainOf and type(A._corps) == "table") and A.CorpsChainOf(A._corps, tok) or nil
    local head = type(c) == "table" and c.superior == nil
    local losses = (type(A._mia) == "table" and type(A._mia.losses) == "table") and A._mia.losses or {}
    local hourNow = 0
    pcall(function() hourNow = (A.GameDay and tonumber(A.GameDay())) or 0 end)
    -- 661 (Codex's review): before the loss record is read (aic_mia.lua) an empty log is not "no losses"
    local lost = (A._miaLoaded == true) and A.ForceLosses(losses, hourNow, K.lossHours, K.losses) or nil
    local t = A.ForceText(f, head, lost, K.lossHours)
    if t then
        log(s(own.name) .. " " .. s(own.id) .. ": " .. #f.all .. " ship(s) answer to them (own formation " .. f.form .. ", through the chain "
            .. f.chain .. "), " .. #f.rest .. " of the Commander's do not" .. (head and " - head of the chain" or "") .. ", "
            .. (lost and (#lost .. " lost in " .. K.lossHours .. " h") or "the loss record is not read yet"))
    end
    return t
end

log("aic_force.lua loaded")
