-- aic_battles.lua - #629 SPEC-626 V2 (GH #34): NAMED BATTLES, each side's own name.
--
-- Ken, 2026-10-22: "Conflicts with large losses should be canonicalized by a name, factions can give the same battle
-- different names because they were experienced from different perspectives."
--
-- MD (galaxynews Battles) watches every capital and every player ship, clusters losses by sector and hands over a
-- closed battle with large losses as engine facts. Here each side that fought - a council faction or the player's own
-- fleet - names it through ONE short chronicler call (one call in flight at a time). The name is validated, the battle is
-- kept in the save (one id, a name per side), the side's own people hear it under THEIR name (world event, insider
-- text), the public hears one neutral line, and the side's council sees it in its recent history. The model only names
-- what happened; the numbers are the engine's. Toggle 'vet' (Veterancy and battle honours).

AI_Influence = AI_Influence or {}

local function log(msg)
    if DebugError then DebugError("[AICHAT][BATTLES] " .. tostring(msg)) end
end

AI_Influence.BATTLES_V, AI_Influence.BATTLES_KEEP = 1, 30
-- SETTINGS "Battles kept in the record", read at each trim; before the saved settings land a trim keeps up to the setting's
-- most (aic_tune.lua TuneTrimCap), so a load-order race never cuts a raised record back
function AI_Influence.BattlesKeepN()
    local n = tonumber(AI_Influence.BATTLES_KEEP) or 30
    if AI_Influence.TuneTrimCap then n = AI_Influence.TuneTrimCap("m_battlesKeep", n) or n end
    return n
end
AI_Influence._battles = AI_Influence._battles or { list = {} }
AI_Influence._battleQ = AI_Influence._battleQ or {}

local function clean(s, n)   -- one line, no wire separators, bounded
    s = tostring(s or ""):gsub("[\r\n|=~%^]", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    return s:sub(1, n or 200)
end

-- pure: the MD wire -> a battle (nil without a sector or losses)
function AI_Influence.BattleParse(param)
    local p = {}
    for pair in tostring(param or ""):gmatch("([^|]+)") do
        local k, v = pair:match("^([^=]+)=(.*)$")
        if k then p[k] = v end
    end
    local b = { sec = p.sec or "", mins = tonumber(p.mins) or 0, hour = tonumber(p.day) or 0, n = tonumber(p.n) or 0,
                caps = tonumber(p.caps) or 0, lost = {}, capl = {}, kill = {}, notable = p.names or "", names = {}, lines = {} }
    for rec in tostring(p.lost or ""):gmatch("([^%^]+)") do
        local f, n, c = rec:match("^%$?([^~]+)~(%d+)~(%d+)$")
        if f then b.lost[f], b.capl[f] = tonumber(n), tonumber(c) end
    end
    for rec in tostring(p.kill or ""):gmatch("([^%^]+)") do
        local f, n = rec:match("^%$?([^~]+)~(%d+)$")
        if f then b.kill[f] = tonumber(n) end
    end
    -- #633 aces: "fac~ship~captain~seed~kills[~ours]^" (killer ships with a named captain, 2+ kills - or, #698d, any
    -- kill of the player's own ships; "ours" = how many of them, absent on battles recorded before #698d)
    b.aces = {}
    -- #731 a 7th field: the killer ship's hull % at the battle's close (-1 = gone or unknown) - the valour honours
    for rec in tostring(p.aces or ""):gmatch("([^%^]+)") do
        local x = {}
        for v in (rec .. "~"):gmatch("([^~]*)~") do x[#x + 1] = v end
        if (x[1] or "") ~= "" and tonumber(x[5]) then
            b.aces[#b.aces + 1] = { fac = x[1], ship = x[2] or "", cap = x[3] or "", seed = x[4] or "", n = tonumber(x[5]), pk = tonumber(x[6]) or 0,
                                    hull = tonumber(x[7]) }
        end
    end
    -- #733 the force balance at the battle's start: "fac~weight^" (hull-class weighted; absent on older battles)
    b.force = {}
    for rec in tostring(p.force or ""):gmatch("([^%^]+)") do
        local f, w = rec:match("^%$?([^~]+)~(%d+)$")
        if f then b.force[f] = tonumber(w) end
    end
    -- #698e the captains lost with their ships: "seed~ship[~byfac~byseed~byship]^" (#705: who brought each one down)
    b.dead = {}
    for rec in tostring(p.dead or ""):gmatch("([^%^]+)") do
        local f = {}
        for x in (rec .. "~"):gmatch("([^~]*)~") do f[#f + 1] = x end
        if (f[1] or "") ~= "" then b.dead[#b.dead + 1] = { seed = f[1], ship = f[2] or "", byfac = f[3] or "", byseed = f[4] or "", byship = f[5] or "" } end
    end
    -- #760 the commanders present at the battle's start: "fac~seed^"
    b.cmdrs = {}
    for rec in tostring(p.cmdrs or ""):gmatch("([^%^]+)") do
        local f, s = rec:match("^%$?([^~]+)~([^~]+)$")
        if f then b.cmdrs[#b.cmdrs + 1] = { fac = f, seed = s } end
    end
    if b.sec == "" or b.n <= 0 then return nil end
    b.id = "B" .. b.hour .. "-" .. clean(b.sec, 40):gsub("%s", "")
    return b
end

-- pure: the sides that fought (lost or killed), sorted, Xenon and Kha'ak included as sides but never asked to name it
function AI_Influence.BattleSides(b)
    local seen, out = {}, {}
    for f in pairs(b.lost) do if not seen[f] then seen[f] = true; out[#out + 1] = f end end
    for f in pairs(b.kill) do if not seen[f] then seen[f] = true; out[#out + 1] = f end end
    table.sort(out)
    return out
end

local function fname(id)
    if id == "player" then return "the player's fleet" end
    return (AI_Influence.FactionName and AI_Influence.FactionName(id)) or tostring(id)
end

-- CLAUDE (Codex paused) 633 (live 2026-11-13: a NEWS war card ended "... Riptide Rakers lost 2, Z" - nine sides, cut at 220
-- characters in the middle of a name): pure - the public line of a battle, always whole. Every side when they fit; else the
-- heaviest losers by name and the rest counted ("and 4 others lost 5 between them" - words PressBattleSides reads as no side).
function AI_Influence.BattlePublicLine(b, max)
    max = tonumber(max) or 220
    local head = "A major battle in " .. clean(b.sec, 60) .. ": "
    local sides = AI_Influence.BattleSides(b)
    -- live #1108b470: "no realm lost 2" - ownerless derelicts are abandoned ships, not a realm
    local function part(f) return ((f == "ownerless") and "abandoned ships" or fname(f)) .. " lost " .. (b.lost[f] or 0) end
    local parts = {}
    for i, f in ipairs(sides) do parts[i] = part(f) end
    local full = clean(head .. table.concat(parts, ", ") .. ".", 9999)
    if #full <= max or #sides < 3 then return full end
    local order, total = {}, 0
    for i, f in ipairs(sides) do order[i] = f; total = total + (b.lost[f] or 0) end
    table.sort(order, function(x, y)
        local lx, ly = b.lost[x] or 0, b.lost[y] or 0
        if lx ~= ly then return lx > ly end
        return x < y
    end)
    for keep = #order - 2, 1, -1 do
        local named, restLost = {}, 0
        for i, f in ipairs(order) do
            if i <= keep then named[#named + 1] = part(f) else restLost = restLost + (b.lost[f] or 0) end
        end
        local line = clean(head .. table.concat(named, ", ") .. ", and " .. (#order - keep) .. " others lost " .. restLost .. " between them.", 9999)
        if #line <= max then return line end
    end
    return clean(head .. #order .. " forces lost " .. total .. " between them.", 9999)
end

-- pure: who names it - the player's fleet and every council faction that fought (known = the census pictures)
function AI_Influence.BattleNamers(b, known)
    local out = {}
    for _, f in ipairs(AI_Influence.BattleSides(b)) do
        if f == "player" or (f ~= "xenon" and f ~= "khaak" and (known == nil or known[f] ~= nil)) then out[#out + 1] = f end
    end
    return out
end

-- pure: the chronicler's prompt for one side
function AI_Influence.BattlePrompt(b, fac)
    local others = {}
    for _, f in ipairs(AI_Influence.BattleSides(b)) do
        if f ~= fac then
            others[#others + 1] = fname(f) .. " lost " .. (b.lost[f] or 0) .. " ship(s) (" .. (b.capl[f] or 0) .. " capital)"
                .. " and destroyed " .. (b.kill[f] or 0)
        end
    end
    local who = (fac == "player") and "the player's own fleet" or fname(fac)
    -- DEAD-WORLD 474 (Ken 2026-11-08): the story so far between this realm and the others it fought (the public storylines)
    local story = {}
    if fac ~= "player" and AI_Influence.StoryThreadFor then
        for _, f in ipairs(AI_Influence.BattleSides(b)) do
            if f ~= fac and f ~= "player" and f ~= "ownerless" then
                local ok, lines = pcall(AI_Influence.StoryThreadFor, fac, 1, 4, f)
                if ok and type(lines) == "table" then for _, l in ipairs(lines) do story[#story + 1] = l end end
            end
        end
    end
    local storyTxt = (#story > 0) and ("THE STORY SO FAR between your realm and the enemy (the public record):\n" .. table.concat(story, "\n")
        .. "\nYour line may tie this battle into that story.\n") or ""
    return "You are the official chronicler of " .. who .. ". A battle has just ended. ENGINE FACTS (exact, not a story): in "
        .. b.sec .. ", over " .. b.mins .. " minutes. Your side lost " .. (b.lost[fac] or 0) .. " ship(s) ("
        .. (b.capl[fac] or 0) .. " capital) and destroyed " .. (b.kill[fac] or 0) .. ". "
        .. (#others > 0 and ("The other side(s): " .. table.concat(others, "; ") .. ". ") or "")
        .. (b.notable ~= "" and ("Capital ships lost: " .. b.notable .. ". ") or "")
        .. "Name this battle as YOUR people will remember it - 2 to 6 words, in your side's own voice (a victory, a stand,"
        .. " a disaster, a betrayal - as your side saw it). Do not change the numbers.\n" .. storyTxt
        .. 'Answer ONLY with JSON: {"name":"<2-6 words>","line":"<two or three sentences: how your people speak of it - who stood, who fell, what it means for them>"}'
end

-- pure: the chronicler's answer -> name, line (nil when malformed - nothing is named for it)
function AI_Influence.BattleAnswer(raw)
    local t = tostring(raw or "")
    local dec = AI_Influence.DecodeJsonLoose and AI_Influence.DecodeJsonLoose(t) or nil
    local name = (type(dec) == "table" and type(dec.name) == "string") and dec.name or t:match('"name"%s*:%s*"(.-)"')
    local line = (type(dec) == "table" and type(dec.line) == "string") and dec.line or t:match('"line"%s*:%s*"(.-)"')
    if not name then return nil end
    name = clean(name, 60)
    local words = select(2, name:gsub("%S+", ""))
    if words < 2 or words > 8 then return nil end
    return name, clean(line or "", 500)   -- 474: two or three sentences
end

-- pure: a side's recent battles as a council fact (empty when none). b.t and now are the same clock (GetCurTime).
function AI_Influence.BattleLine(list, fac, now, maxH)
    local out = {}
    for i = #(list or {}), 1, -1 do
        local b = list[i]
        local h = math.max(0, math.floor(((tonumber(now) or 0) - (tonumber(b and b.t) or 0)) / 3600))
        if type(b) == "table" and (b.lost[fac] or b.kill[fac]) and h <= (maxH or 72) and #out < 3 then
            out[#out + 1] = "'" .. tostring(b.names[fac] or ("the battle in " .. b.sec)) .. "' in " .. b.sec .. " ("
                .. h .. " h ago): you lost " .. (b.lost[fac] or 0) .. ", destroyed " .. (b.kill[fac] or 0)
        end
    end
    if #out == 0 then return "" end
    return "\nRECENT BATTLES (engine facts, under your people's names for them): " .. table.concat(out, "; ") .. "."
end

-- ---------------------------------------------------------------- live
local TOKEN = "aic_battles"
-- #779 NEVER WRITE BEFORE THE READ. Live: the record was 29,299 bytes (30 battles) at 94277; after a UI reload a new
-- battle arrived before the lazy load finished and save() wrote a one-battle list over it (1,107 bytes at 96672) - the
-- history was gone. A save asked for before the stored record is loaded and merged is HELD and done right after.
local function save()
    if not (AI_Influence.StoreCard and AI_Influence.NewCard) then return end
    if not AI_Influence._battlesLoaded then
        AI_Influence._battlesSavePending = true
        if AI_Influence.BattlesHydrate then AI_Influence.BattlesHydrate() end
        return
    end
    local c = AI_Influence.NewCard()
    c.v = AI_Influence.BATTLES_V   -- born versioned (GH #4)
    c.list = AI_Influence._battles.list
    c.cands, c.ranks = AI_Influence._battles.cands, AI_Influence._battles.ranks   -- #633
    AI_Influence.StoreCard(TOKEN, c)
end
function AI_Influence.BattlesHydrate()
    if AI_Influence._battlesHydrated or not AI_Influence.LoadCard then return end
    AI_Influence._battlesHydrated = true
    AI_Influence.LoadCard(TOKEN, function(card)
        AI_Influence._battlesLoaded = true   -- #779 the read is done (a missing card is an empty record, not a failure)
        if type(card) ~= "table" or type(card.list) ~= "table" then
            if AI_Influence._battlesSavePending then AI_Influence._battlesSavePending = nil; AI_Influence.BattlesSave() end
            return
        end
        local have = {}
        for _, b in ipairs(AI_Influence._battles.list) do have[b.id] = true end
        for _, b in ipairs(card.list) do if type(b) == "table" and not have[b.id] then table.insert(AI_Influence._battles.list, 1, b) end end
        for f, L in pairs(type(card.cands) == "table" and card.cands or {}) do
            if AI_Influence._battles.cands[f] == nil then AI_Influence._battles.cands[f] = L end
        end
        for sd, r in pairs(type(card.ranks) == "table" and card.ranks or {}) do
            if AI_Influence._battles.ranks[sd] == nil then AI_Influence._battles.ranks[sd] = r end
        end
        while #AI_Influence._battles.list > AI_Influence.BattlesKeepN() do table.remove(AI_Influence._battles.list, 1) end
        log("battles restored: " .. #AI_Influence._battles.list)
        if AI_Influence._battlesSavePending then AI_Influence._battlesSavePending = nil; AI_Influence.BattlesSave() end   -- #779 the held save, now merged
    end)
end
local function now() return (GetCurTime and GetCurTime()) or 0 end

-- pure: the capitals THIS side lost, from the MD notable list ("Titan of argon, Syn of terran")
function AI_Influence.BattleOwnLosses(notable, fac)
    local out = {}
    for item in tostring(notable or ""):gmatch("([^,]+)") do
        local nm, f = item:match("^%s*(.-) of ([%w_]+)%s*$")
        if nm and f == fac then out[#out + 1] = nm end
    end
    return out
end

local function publish(b, fac)
    if not AI_Influence.OnWorldEvent then return end
    local public = (not b.published) and AI_Influence.BattlePublicLine(b, 220) or ""   -- 633: whole, never cut mid-name
    b.published = true
    -- #631 its own words, then the engine's numbers and the capitals it lost by name (never an invented "they lost more")
    local own = AI_Influence.BattleOwnLosses(b.notable, fac)
    local insider = clean(b.names[fac] .. " (" .. b.sec .. "): " .. ((b.lines[fac] or "") ~= "" and (b.lines[fac] .. " ") or "")
        .. "We lost " .. (b.lost[fac] or 0) .. " ship(s)" .. (#own > 0 and (", among them the " .. table.concat(own, ", the ")) or "")
        .. "; we destroyed " .. (b.kill[fac] or 0) .. ".", 700)   -- 474: the longer line keeps the engine's numbers
    pcall(AI_Influence.OnWorldEvent, "kind=combat|a=" .. fac .. "|b=" .. clean(b.sec, 60) .. "|af=" .. fac .. "|org=" .. fac
        .. "|tt=" .. insider .. "|to=" .. public)
end

local runNext
runNext = function()
    if AI_Influence._battleBusy then return end
    local job = AI_Influence._battleQ[1]
    if not job then return end
    if not AI_Influence.SendDirect then return end
    -- live #1108b472: 3 of 21 names lost - 'reply_tok=120 max=120' with no answer (the model's reasoning spent it all) and one
    -- cut at '{"name":"The Sc'. 474 (Ken: 'stop caring about token limits'): 700 for the reasoning plus a two-to-three sentence line.
    local ticket=AI_Influence.LlmAllow and AI_Influence.LlmAllow("colour",{what=tostring(job.b.id)..":"..tostring(job.fac),max_tokens=700}) or {}
    if ticket.held then
        if AI_Influence.HealthNote then AI_Influence.HealthNote("military","battlenames","budget held") end
        if AI_Influence.LlmRetryLater and not AI_Influence._battleRetry then
            AI_Influence._battleRetry=true
            AI_Influence.LlmRetryLater(function() AI_Influence._battleRetry=nil;runNext() end,60)
        end
        return
    end
    table.remove(AI_Influence._battleQ,1)
    AI_Influence._battleBusy = true
    local b, fac = job.b, job.fac
    AI_Influence.SendDirect({ { role = "system", content = AI_Influence.BattlePrompt(b, fac) } },
        { bg = true, max_tokens = 700, response_format = { type = "json_object" }, cat = "colour",ticket=ticket }, function(ok, reply, _, err)
        AI_Influence._battleBusy = false
        -- #906 S1 refused: the job goes back to the head of the queue and the queue stops (no recursive drain); it resumes on the
        -- next battle or a minute from now
        if AI_Influence.LlmHeld and AI_Influence.LlmHeld(err) then
            table.insert(AI_Influence._battleQ, 1, job)
            log("AIC BATTLE name for " .. fac .. " held (" .. tostring(err) .. ") - the job waits (" .. #AI_Influence._battleQ .. " in the queue)")
            -- #906 S1 fix (review L10): ONE retry pending at a time - each battle that arrived in an outage started its own
            -- minute-by-minute loop
            if AI_Influence.LlmRetryLater and not AI_Influence._battleRetry then
                AI_Influence._battleRetry = true
                AI_Influence.LlmRetryLater(function() AI_Influence._battleRetry = nil; runNext() end, 60)
            end
            return
        end
        local name, line = AI_Influence.BattleAnswer(ok and reply or nil)
        if name then
            b.names[fac], b.lines[fac] = name, line or ""
            save()
            publish(b, fac)
            log("AIC BATTLE NAMED by " .. fac .. ": '" .. name .. "' (" .. b.sec .. ") - " .. tostring(line):sub(1, 120))
        else
            log("AIC BATTLE name from " .. fac .. " malformed - left unnamed for that side: " .. tostring(reply):sub(1, 120))
        end
        runNext()
    end)
end

AI_Influence.BattlesSave = function() return save() end
local function onBattle(_, param)
    if AI_Influence.VET_ENABLED == false then return end
    AI_Influence.BattlesHydrate()
    local b = AI_Influence.BattleParse(param)
    if not b then log("battle event ignored: " .. tostring(param):sub(1, 120)) return end
    b.t = now()
    table.insert(AI_Influence._battles.list, b)
    while #AI_Influence._battles.list > AI_Influence.BattlesKeepN() do table.remove(AI_Influence._battles.list, 1) end
    save()
    if not (AI_Influence.TRACK_CFG and AI_Influence.TRACK_CFG.ai == false) then   -- #729 AI faction careers can be switched off
        AI_Influence._battles.cands = AI_Influence.PromoteCandidates(AI_Influence._battles.cands, b, AI_Influence._strat)   -- #633
    end
    save()
    if AI_Influence.RivalsOnBattle then pcall(AI_Influence.RivalsOnBattle, b) end   -- #698 the enemy captains we keep meeting
    if AI_Influence.MentorOnBattle then pcall(AI_Influence.MentorOnBattle, b) end   -- #701 a mentor lost with his ship
    if AI_Influence.ConfOnBattle then pcall(AI_Influence.ConfOnBattle, b) end   -- #751 confidence and morale from the battle
    local namers = AI_Influence.BattleNamers(b, AI_Influence._strat)
    log("AIC BATTLE " .. b.id .. " in " .. b.sec .. ": " .. b.n .. " lost (" .. b.caps .. " capital); sides "
        .. table.concat(AI_Influence.BattleSides(b), ",") .. "; named by " .. table.concat(namers, ","))
    for _, f in ipairs(namers) do AI_Influence._battleQ[#AI_Influence._battleQ + 1] = { b = b, fac = f } end
    local kept={}
    for _,job in ipairs(AI_Influence._battleQ)do
        local present=false
        for _,battle in ipairs(AI_Influence._battles.list)do if battle.id==job.b.id then present=true;break end end
        if present then kept[#kept+1]=job else log("AIC BATTLE name job lapsed for "..tostring(job.b.id).." - battle left the record; left unnamed") end
    end
    AI_Influence._battleQ=kept
    while #AI_Influence._battleQ>8 do
        local old=table.remove(AI_Influence._battleQ,1)
        log("AIC BATTLE name queue full - "..tostring(old.b.id).." left unnamed (8 waiting)")
    end
    runNext()
end

-- ---------------------------------------------------------------- V4: AI promotions at councils (#633)
-- Ken: "this is how the NPCs would promote their officers". A council faction's captain with 3+ kills in a named battle is
-- put before that faction's next council as a candidate, with the engine facts. The leaders MAY promote one (an optional
-- "promote" field, like the doctrine amendment); code accepts only a listed name, records the new rank, and the faction's
-- own people hear of it. Nothing is promoted for them.
AI_Influence.PROMOTE_MIN, AI_Influence.PROMOTE_KEEP = 3, 3
AI_Influence.AI_LADDER = { "Captain", "Commodore", "Rear Admiral", "Vice Admiral", "Admiral" }
AI_Influence._battles.cands = AI_Influence._battles.cands or {}   -- fac -> { {cap, ship, seed, n, battle} }
AI_Influence._battles.ranks = AI_Influence._battles.ranks or {}   -- seed -> rank index on AI_LADDER

-- pure: add a battle's aces to the candidate lists (council factions only, newest first, bounded, no duplicates)
function AI_Influence.PromoteCandidates(cands, b, known)
    cands = cands or {}
    for _, a in ipairs(b.aces or {}) do
        if a.n >= AI_Influence.PROMOTE_MIN and a.fac ~= "player" and a.fac ~= "xenon" and a.fac ~= "khaak"
           and (known == nil or known[a.fac] ~= nil) and a.cap ~= "" then
            local L = cands[a.fac] or {}
            for i = #L, 1, -1 do if L[i].seed == a.seed then table.remove(L, i) end end
            table.insert(L, 1, { cap = a.cap, ship = a.ship, seed = a.seed, n = a.n, battle = b.id, sec = b.sec })
            while #L > AI_Influence.PROMOTE_KEEP do table.remove(L) end
            cands[a.fac] = L
        end
    end
    return cands
end

-- pure: the next rank on the AI ladder for an officer (Captain -> Commodore when we never recorded one)
function AI_Influence.PromoteNext(ranks, seed)
    local cur = tonumber((ranks or {})[tostring(seed)]) or 1
    return math.min(cur + 1, #AI_Influence.AI_LADDER)
end

-- pure: the council block (empty when there is no candidate)
function AI_Influence.PromoteBlock(cands, fac, names)
    local L = (cands or {})[fac]
    if not L or #L == 0 then return "" end
    local lines = {}
    for _, c in ipairs(L) do
        lines[#lines + 1] = "- " .. c.cap .. " of the " .. c.ship .. ": " .. c.n .. " kills in '" .. tostring((names and names[c.battle]) or ("the battle in " .. c.sec)) .. "'"
    end
    return "\nOFFICERS YOUR COMMANDERS RECOMMEND FOR PROMOTION (engine facts):\n" .. table.concat(lines, "\n")
        .. '\nYou MAY promote ONE of them: add "promote":"<their exact name>" to your JSON. If you promote no one, leave it out.'
end

-- pure: the council's choice -> the candidate, or nil (only a listed name; never one we invent)
function AI_Influence.PromotePick(cands, fac, reply)
    local nm = tostring(reply or ""):match('"promote"%s*:%s*"([^"]*)"')
    if not nm or nm == "" then return nil end
    nm = nm:lower():gsub("^%s+", ""):gsub("%s+$", "")
    for i, c in ipairs((cands or {})[fac] or {}) do
        if c.cap:lower() == nm then return c, i end
    end
    return nil
end

local function battleNames(fac)
    local m = {}
    for _, b in ipairs(AI_Influence._battles.list) do if b.names and b.names[fac] then m[b.id] = b.names[fac] end end
    return m
end
function AI_Influence.FactionPromotionBlock(fac)
    if AI_Influence.VET_ENABLED == false then return "" end
    AI_Influence.BattlesHydrate()
    return AI_Influence.PromoteBlock(AI_Influence._battles.cands, tostring(fac or ""), battleNames(fac))
end
-- called by the council with its reply (like the doctrine amendment): returns the line it logged, or nil
function AI_Influence.FactionPromote(fac, reply)
    if AI_Influence.VET_ENABLED == false then return nil end
    if AI_Influence.TRACK_CFG and AI_Influence.TRACK_CFG.ai == false then return nil end   -- #729
    local c, i = AI_Influence.PromotePick(AI_Influence._battles.cands, fac, reply)
    if not c then return nil end
    local nr = AI_Influence.PromoteNext(AI_Influence._battles.ranks, c.seed)
    AI_Influence._battles.ranks[c.seed] = nr
    table.remove(AI_Influence._battles.cands[fac], i)
    local title = AI_Influence.AI_LADDER[nr]
    local bn = battleNames(fac)[c.battle] or ("the battle in " .. c.sec)
    local text = clean(c.cap .. " of the " .. c.ship .. " was promoted to " .. title .. " by the " .. fname(fac) .. " leadership for "
        .. c.n .. " kills in '" .. bn .. "'.", 240)
    if AI_Influence.OnWorldEvent then
        pcall(AI_Influence.OnWorldEvent, "kind=combat|a=" .. fac .. "|b=" .. clean(c.sec, 60) .. "|af=" .. fac .. "|org=" .. fac .. "|tt=" .. text .. "|to=")
    end
    save()
    log("AIC STRAT PROMOTE " .. fac .. ": " .. text)
    return text
end

function AI_Influence.BattleLineFor(fac)
    if AI_Influence.VET_ENABLED == false then return "" end
    AI_Influence.BattlesHydrate()
    return AI_Influence.BattleLine(AI_Influence._battles.list, tostring(fac or ""), now(), 72)
end

if RegisterEvent then
    RegisterEvent("AIChat.battle", onBattle)
end

-- live 2026-10-27: the first council after a load sat 0.1 s before this record's lazy read landed ("offered (0 battles on
-- record)", the card loaded right after) - a front it had could not be offered. Registered with the store guard, the read
-- starts at UI load (#805 eager), as aic_fronts does; save() keeps its own hold (#779).
if AI_Influence.GuardStore then AI_Influence.GuardStore(TOKEN, save, AI_Influence.BattlesHydrate) end

log("aic_battles.lua loaded")
