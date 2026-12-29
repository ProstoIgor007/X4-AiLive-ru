-- aic_strategy.lua - #588 GH #28 SPEC-588 STRATEGIC LEADERSHIP: faction heads who think.
--
-- S1 THE STRATEGIC PICTURE. MD (ai_influence_galaxynews.xml Strat_census, every 10 min, zero LLM calls) sends what each
-- faction's leader can know about his own position from the ENGINE: fight ships, sectors, shipyards/wharfs, each war's
-- age and losses on both sides since it began, sectors held at its start, allies, standing with the player.
-- This file keeps it and renders it as FACTS for the Council (S3). It never ranks options for him - Ken: "I am not
-- negotiating with a deterministic system." (SPEC-409's scorer survives only as the LLM-off fallback.)
-- Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}

-- CODEX DEAD-WORLD J: only the native routes the DEBUG screen already exposes.
local debugRunRoutes = {
    Plan_review = "debug_run",
    Gov_review = "debug_run",
    Trade_tick = "debug_run",
    Strat_census = "strat_test",
    Newscast = "wardesk_force",
}

local function debugRunEvent(control, payload)
    if type(AddUITriggeredEvent) ~= "function" then return false end
    local ok, accepted = pcall(AddUITriggeredEvent, "ai_influence", control, payload)
    return ok and accepted ~= false
end

-- CLAUDE build 1028 (#185): SETTINGS ECONOMIC > MARKETS "Realm convoys take escorts" - 0 OFF, 1 IN DANGER (default), 2 ALWAYS
AI_Influence.CONVOY_ESCORT = AI_Influence.CONVOY_ESCORT or 1
function AI_Influence.DebugRunMdConfig()
    if not AI_Influence._tuneLoaded then return false end
    return debugRunEvent("debug_run_config", {
        dev = AI_Influence.DEV_COMMANDS ~= false and 1 or 0,
        trade = AI_Influence.TRADE_COUNCIL_ON ~= false and 1 or 0,
        escort = tonumber(AI_Influence.CONVOY_ESCORT) or 1,
    })
end

function AI_Influence.DebugRunMd(what)
    if not AI_Influence._tuneLoaded then return false, "settings are still loading" end
    if AI_Influence.DEV_COMMANDS == false then return false, "test commands are off" end
    if what == "Trade_tick" and AI_Influence.TRADE_COUNCIL_ON == false then
        return false, "allied trade councils are off"
    end
    local control = debugRunRoutes[what]
    if not control then return false, "no game-side trigger for that check" end
    local payload = control == "debug_run" and { what = what } or (control == "strat_test" and { go = "1" } or {})
    local sent = debugRunEvent(control, payload)
    return sent, sent and "requested" or "the request could not be raised"
end

local function log(msg)
    if DebugError then DebugError("[AICHAT][STRAT] " .. tostring(msg)) end
end

local function parse(params)
    local t = {}
    for k, v in string.gmatch(tostring(params or ""), "([^|=]+)=([^|]*)") do t[k] = v end
    return t
end

AI_Influence._strat = AI_Influence._strat or {}   -- fac -> picture
local censusEpoch = {}   -- advances only when a previously observed realm drops out

-- pure: the MD wire -> a picture table. Unknown counts are -1 on the wire and nil here (never invented).
function AI_Influence.StratParse(params)
    local p = type(params) == "table" and params or parse(params)
    local function num(v) local n = tonumber(v); if n == nil or n < 0 then return nil end; return n end
    local pic = { fac = p.fac, name = (p.name and p.name ~= "") and p.name or (p.fac and AI_Influence.FactionName and AI_Influence.FactionName(p.fac)) or p.fac, fc = num(p.fc), sec = num(p.sec),
                  yards = num(p.yards), wharfs = num(p.wharfs), relp = tonumber(p.relp), ltot = num(p.ltot),
                  wars = {}, allies = {} }
    for rec in tostring(p.wars or ""):gmatch("([^%^]+)") do
        -- #588b a 7th field: hours since our ledger for this war began (equal to its age when we saw it start)
        local g, h, ml, tl, tfc, s0, th = rec:match("^([^~]*)~([^~]*)~([^~]*)~([^~]*)~([^~]*)~([^~]*)~([^~]*)$")
        if not g then g, h, ml, tl, tfc, s0 = rec:match("^([^~]*)~([^~]*)~([^~]*)~([^~]*)~([^~]*)~([^~]*)$") end
        if g and g ~= "" then
            pic.wars[#pic.wars + 1] = { enemy = g, hours = num(h), myLoss = num(ml), theirLoss = num(tl), theirFc = num(tfc), sec0 = num(s0),
                                        tracked = num(th) }
        end
    end
    for a in tostring(p.allies or ""):gmatch("([^,]+)") do pic.allies[#pic.allies + 1] = a end
    -- #590 every diplomatic relation (id~rel~locked) - the Council's legal moves are built from these
    pic.rels, pic.relLocked = {}, {}
    for rec in tostring(p.rels or ""):gmatch("([^%^]+)") do
        local g, r, lk = rec:match("^([^~]*)~([^~]*)~([^~]*)$")
        if g and g ~= "" and tonumber(r) then pic.rels[g] = tonumber(r); pic.relLocked[g] = (lk == "1") end
    end
    pic.relExcluded = {}
    for g in tostring(p.excluded or ""):gmatch("([^,]+)") do pic.relExcluded[g] = true end
    pic.locked = (p.locked == "1")
    -- #611 S4 presence (engine): their stations inside our sectors (fst g~n^); ours inside theirs (ost g~n~sector^)
    pic.fst, pic.ost = {}, {}
    for rec in tostring(p.fst or ""):gmatch("([^%^]+)") do
        local g, n = rec:match("^([^~]*)~([^~]*)$")
        if g and g ~= "" and tonumber(n) then pic.fst[g] = tonumber(n) end
    end
    for rec in tostring(p.ost or ""):gmatch("([^%^]+)") do
        local g, n, sec = rec:match("^([^~]*)~([^~]*)~(.*)$")
        if g and g ~= "" and tonumber(n) then pic.ost[g] = { n = tonumber(n), sec = sec } end
    end
    -- #594 S5 economy (nil = unknown/absent: never invented)
    pic.stations, pic.short, pic.treas = num(p.stations), num(p.short), num(p.treas)
    return pic
end

local function fname(id)
    if id == "player" then return "the player" end   -- #721 a party to peace (GH #45)
    return (AI_Influence.FactionName and AI_Influence.FactionName(id)) or tostring(id)
end

-- pure: the picture as plain statements of fact. No advice, no score, no "should".
function AI_Influence.StratPictureText(pic)
    if type(pic) ~= "table" or not pic.fac then return "" end
    local L = {}
    local own = {}
    if pic.fc then own[#own + 1] = pic.fc .. " warships" end
    if pic.sec then own[#own + 1] = pic.sec .. " sectors" end
    if pic.yards and pic.wharfs then
        own[#own + 1] = (pic.yards + pic.wharfs == 0) and "no working shipyard or wharf (cannot build warships)"
            or (pic.yards .. " shipyard(s) and " .. pic.wharfs .. " wharf(s)")
    end
    L[#L + 1] = "OUR STRENGTH: " .. (#own > 0 and table.concat(own, ", ") or "unknown") .. "."
    -- #594 S5: can we sustain it - the economy as facts
    local eco = {}
    if pic.stations then eco[#eco + 1] = pic.stations .. " stations" end
    if pic.short then
        eco[#eco + 1] = (pic.short > 0) and (pic.short .. " of our stations known to be out of energy cells (production stalling)")
            or "no known power shortages"
    end
    if pic.treas then eco[#eco + 1] = "treasury " .. math.floor(pic.treas) .. " Cr"
    elseif pic.stations then eco[#eco + 1] = "no separate state treasury (our economy itself funds the state)" end
    if #eco > 0 then L[#L + 1] = "OUR ECONOMY: " .. table.concat(eco, ", ") .. "." end
    if #pic.wars == 0 then
        L[#L + 1] = "WARS: none."
    else
        -- CLAUDE build 1030 (#187 PROMPT-DIET-1): our losses and our sectors are the realm's TOTALS (#594b), so every war line repeated
        -- them - a realm at war with four enemies read the same numbers four times (live: 6122 x3). With two or more wars the totals
        -- are said once, from the oldest war, and each war line keeps what is that enemy's own. One war: its line exactly as before.
        local multi = #pic.wars >= 2
        if multi then
            local old = pic.wars[1]
            for _, w in ipairs(pic.wars) do
                if (tonumber(w.hours) or 0) > (tonumber(old.hours) or 0) then old = w end
            end
            local whole = old.tracked == nil or (old.hours ~= nil and old.hours - old.tracked <= 1)
            local since = whole and ("since the oldest of them began" .. (old.hours and (" " .. old.hours .. " h ago") or ""))
                or ("in the last " .. tostring(old.tracked) .. " h")
            local t = {}
            if old.myLoss then t[#t + 1] = "we lost " .. old.myLoss .. " fight ships in all our fighting" end
            if old.sec0 and pic.sec then
                local d = pic.sec - old.sec0
                t[#t + 1] = "we held " .. old.sec0 .. " sectors then, " .. pic.sec .. " now"
                    .. (d < 0 and (" (lost " .. -d .. ")") or (d > 0 and (" (gained " .. d .. ")") or " (unchanged)"))
            end
            if #t > 0 then L[#L + 1] = "OUR LOSSES IN ALL OUR WARS TOGETHER (" .. since .. "): " .. table.concat(t, "; ") .. "." end
        end
        for _, w in ipairs(pic.wars) do
            local s = "AT WAR with " .. fname(w.enemy)
            if w.hours then s = s .. " for " .. w.hours .. " h" end
            -- #588b honest about the ledger's start: a war older than our tracking says "in the last N h", never "since it began"
            local whole = w.tracked == nil or (w.hours ~= nil and w.hours - w.tracked <= 1)
            local since = whole and "since it began" or ("in the last " .. tostring(w.tracked) .. " h")
            -- #594b losses are each side's TOTAL across all its wars - never "caused by us" (live: Teladi credited itself with
            -- Xenon's galaxy-wide losses: "inflicted heavy losses on both enemies")
            if multi then
                if w.theirLoss then s = s .. "; " .. since .. " they lost " .. w.theirLoss .. " fight ships in all of theirs (not only against us)" end
            elseif w.myLoss and w.theirLoss then s = s .. "; " .. since .. " we lost " .. w.myLoss .. " fight ships in all our fighting and they lost "
                .. w.theirLoss .. " in all of theirs (not only against us)" end
            if w.theirFc then s = s .. "; they field " .. w.theirFc .. " warships" .. (pic.fc and (" against our " .. pic.fc) or "") end
            -- #599b the RATIO in words: given only the two numbers, the floor model still claimed Split (104) "outnumber" Xenon (399)
            if w.theirFc and pic.fc then
                if pic.fc == 0 or w.theirFc >= pic.fc * 1.5 then
                    s = s .. " - WE ARE OUTNUMBERED" .. (pic.fc > 0 and (" about 1 to " .. math.floor(w.theirFc / pic.fc + 0.5)) or "")
                elseif pic.fc >= w.theirFc * 1.5 then
                    s = s .. " - we outnumber them about " .. math.floor(pic.fc / math.max(w.theirFc, 1) + 0.5) .. " to 1"
                else
                    s = s .. " - roughly even"
                end
            end
            if w.sec0 and pic.sec and not multi then
                local d = pic.sec - w.sec0
                s = s .. "; we held " .. w.sec0 .. " sectors " .. (whole and "when it began" or (tostring(w.tracked) .. " h ago")) .. ", " .. pic.sec .. " now"
                    .. (d < 0 and (" (lost " .. -d .. ")") or (d > 0 and (" (gained " .. d .. ")") or " (unchanged)"))
            end
            L[#L + 1] = s .. "."
        end
    end
    local al = {}
    for _, a in ipairs(pic.allies) do al[#al + 1] = fname(a) end
    L[#L + 1] = "ALLIES (relation at alliance level): " .. (#al > 0 and table.concat(al, ", ") or "none") .. "."
    if pic.relp then L[#L + 1] = "STANDING WITH THE PLAYER: " .. string.format("%+.2f", pic.relp) .. "." end
    return table.concat(L, "\n")
end

function AI_Influence.StratFor(fac) return AI_Influence._strat[tostring(fac or "")] end

-- ---------------------------------------------------------------- S2 RESPONSE PRESSURE
-- Bannerlord v6.0.2 KingdomResponsePressureData: a ruler speaks because something HAPPENED to his realm, not because a
-- timer fired - that is why it is cheap. Pressure comes from what CHANGED between two engine censuses, decays, and a
-- faction convenes its Council only above a threshold, outside its own spacing and inside a galaxy-wide budget (SPEC-588
-- D2). The reasons are kept as facts for the Council; the numbers below decide only WHO thinks, never WHAT.
-- #591 THE PLAYER'S SETTINGS (Ken 2026-10-22: "strategic decisions should be ... an adjustable setting in a mod menu ...
-- this costs the user tokens, every 5 to 10 minutes by default"). Each Council is ONE model call. Councils are released
-- one at a time, galaxy-wide, GAP + random(0, JITTER) apart (Bannerlord GetPressureStatementSpacingHours: base + jitter),
-- so the default cadence is one every 5-10 game-minutes at most - never a burst. Set in the hub's SETTINGS tab.
-- CODEX DEC116: the existing realm-spacing setting owns regular sittings.
local COUNCIL_SPACING = { 14400, 28800, 43200, 86400 }
local EMERGENCY_SPACING = 7200
local PEACE_LOCK = 6 * 3600
local function strategyGameTime(fallback)
    local now = AI_Influence.GameSeconds and AI_Influence.GameSeconds()
    return now and now > 0 and now or fallback
end
local EMERGENCY_LABEL = {
    territory = "territory lost", war = "war declared", ultimatum = "ultimatum received", capital = "capital-ship disaster"
}
local EMERGENCY_ORDER = { "territory", "war", "ultimatum", "capital" }

-- Keep unread evidence by kind and source. Replace rows so an in-flight
-- sitting cannot consume a newer arrival. Old cards used a bare sector-loss ID.
local function emergencyRows(row)
    if type(row) == "table" then return row end
    return type(row) == "number" and { territory = { id = row, kind = "territory" } } or {}
end
local function markEmergency(s, fac, kind, id, text, from)
    s.emergency = s.emergency or {}
    local updated = {}
    for k, row in pairs(emergencyRows(s.emergency[fac])) do updated[k] = row end
    updated[from and kind .. ":" .. from or kind] = { id = id, kind = kind, text = text }
    s.emergency[fac] = updated
end
local function emergencyLabel(row)
    local kinds, labels = {}, {}
    for _, report in pairs(emergencyRows(row)) do kinds[report.kind] = true end
    for _, kind in ipairs(EMERGENCY_ORDER) do
        if kinds[kind] then labels[#labels + 1] = EMERGENCY_LABEL[kind] end
    end
    return table.concat(labels, ", ")
end
local function finishEmergency(s, fac, heard)
    if not s.emergency or not heard then return end
    local current, earlier = emergencyRows(s.emergency[fac]), emergencyRows(heard)
    local pending = {}
    for kind, row in pairs(current) do
        if not earlier[kind] or earlier[kind].id ~= row.id then pending[kind] = row end
    end
    s.emergency[fac] = next(pending) and pending or nil
end
AI_Influence.STRAT_CFG = { enabled = true, gap = 300, jitter = 300, spacing = COUNCIL_SPACING[2], thresh = 50, reinforce = true, reviewUnread = true }   -- DEC125: normal-budget review when unread reports fill the journal
AI_Influence.STRAT_CFG_RANGE = {
    gap = { min = 120, max = 3600, step = 60 },        -- seconds between councils, galaxy-wide
    jitter = { min = 0, max = 1800, step = 60 },       -- random extra seconds on top of the gap
    thresh = { min = 20, max = 200, step = 10 },       -- how much must happen before a leader convenes
}
-- pure: clamp one setting into its range (a bad saved value can never make the mod spend faster than the floor)
function AI_Influence.StratCfgClamp(key, v)
    local r = AI_Influence.STRAT_CFG_RANGE[key]
    if key == "reviewUnread" then
        if type(v) == "boolean" then return v end
        return nil
    end
    if key == "enabled" or key == "reinforce" then return v and true or false end
    v = tonumber(v)
    if key == "spacing" then
        for _, seconds in ipairs(COUNCIL_SPACING) do if v == seconds then return seconds end end
        return nil
    end
    if not r or not v then return nil end
    v = math.floor(v / r.step + 0.5) * r.step
    return math.max(r.min, math.min(r.max, v))
end
-- pure: the next galaxy-wide gap, given a random fraction 0..1
function AI_Influence.StratNextGap(cfg, frac)
    return (cfg.gap or 300) + math.floor((cfg.jitter or 0) * (tonumber(frac) or 0))
end
-- #607 ROLL_EVERY: Bannerlord ProcessKingdomResponsePressureDaily rolls RandomInt(100) < pressure for EVERY kingdom with any
-- pressure, once a campaign day - pressure is a CHANCE, not only a gate. An X4 day is 24 real hours, so the roll is hourly.
-- #608 X4's OWN relation ranges (libraries/factions.xml header): ally >= 0.5, friend >= 0.01, neutral -0.01..0.01,
-- enemy <= -0.01, killmilitary <= -0.1 (warships fight on sight = WAR), kill <= -0.32 (everything is a target).
AI_Influence.REL = { ALLY = 0.5, FRIEND = 0.01, ENEMY = -0.01, WAR = -0.1, KILL = -0.32 }
AI_Influence.STRAT = { DECAY = 0.8, ROLL_EVERY = 3600, W_FATIGUE_6H = 8, W_FATIGUE_24H = 12,
                       W_SECTOR = 40, W_WAR = 50, W_PEACE = 25, W_ALLY_WAR = 20, W_LOSS_PER = 0.5, W_LOSS_CAP = 20 }

local function warSet(pic)
    local s = {}
    for _, w in ipairs((type(pic) == "table" and pic.wars) or {}) do s[w.enemy] = true end
    return s
end

-- pure: what changed for this faction since its last picture -> pressure added, the reasons (as facts), the new wars
-- (the caller passes those on to this faction's allies - "our ally is now at war" is pressure on THEM)
-- #612 the war-detection calibration the stored picture was taken with: a picture from an older calibration is a BASELINE
-- for wars (#608 moved war from -0.5 to -0.1 - every long-running war would otherwise read as "now at war with" +50 each)
AI_Influence.STRAT_CAL = 608
function AI_Influence.StratPressureFrom(prev, pic, known)
    local W, add, why, newWars = AI_Influence.STRAT, 0, {}, {}
    if type(prev) ~= "table" or type(pic) ~= "table" then return 0, why, newWars end   -- first sight is a baseline, never an event
    -- #612 wars with factions that never sit at a council (pirates: Fallen Split, Scale Plate, Yaki...) are not events or
    -- fatigue for anyone - there is no one on the other side to make peace with
    local function counts(e) return (known == nil or known[e] ~= nil) and e ~= "xenon" and e ~= "khaak" end
    local sameCal = (prev.cal == AI_Influence.STRAT_CAL)
    if prev.sec and pic.sec and pic.sec < prev.sec then
        add = add + W.W_SECTOR * (prev.sec - pic.sec)
        why[#why + 1] = "lost " .. (prev.sec - pic.sec) .. " sector(s) (" .. prev.sec .. " -> " .. pic.sec .. ")"
    end
    local was, now = warSet(prev), warSet(pic)
    for e in pairs(now) do if sameCal and counts(e) and not was[e] then add = add + W.W_WAR; why[#why + 1] = "now at war with " .. e; newWars[#newWars + 1] = e end end
    for e in pairs(was) do if sameCal and counts(e) and not now[e] then add = add + W.W_PEACE; why[#why + 1] = "no longer at war with " .. e end end
    -- #593 S6 WAR FATIGUE AS PRESSURE (it replaces P7-a's computed drift while councils are on): a war that drags on keeps
    -- its leaders reconsidering - alone it reaches the threshold only after a day (8/census settles at 40, 12 at 60).
    -- Xenon and Kha'ak are permanent enemies, not a war anyone can end.
    for _, w in ipairs(pic.wars or {}) do
        if counts(w.enemy) and w.hours and w.hours >= 6 then
            local f = (w.hours >= 24) and W.W_FATIGUE_24H or W.W_FATIGUE_6H
            add = add + f
            why[#why + 1] = "the war with " .. w.enemy .. " has lasted " .. w.hours .. " h"   -- rawid-ok: a council reason is built from ids by design; on screen aic_influence InfluenceNames reads it with names
        end
    end
    -- #594 S5: a worsening economy presses its leaders too (each newly known shortage)
    if prev.short and pic.short and pic.short > prev.short then
        add = add + 5 * (pic.short - prev.short)
        why[#why + 1] = (pic.short - prev.short) .. " more of our stations ran out of energy cells"
    end
    if prev.ltot and pic.ltot and pic.ltot > prev.ltot then
        local lost = pic.ltot - prev.ltot
        add = add + math.min(W.W_LOSS_CAP, lost * W.W_LOSS_PER)
        why[#why + 1] = "lost " .. lost .. " fight ships since the last report"
    end
    return add, why, newWars
end

-- UI-05 (#98, audit INF-04 follow-up): pressure is a 0-100 reading on every path. Live after batch 5: the saved values
-- still read Holy Order 189, Yaki 180 - this push and the census step had no cap.
AI_Influence.STRAT_PRESSURE_MAX = 100
-- CODEX COUNCIL REASONS: surviving evidence is append-only until an actual sitting reads it.
-- s.why remains the string projection existing consumers read. Parallel saved IDs bind
-- consumption to that exact text; current war/grievance context never evicts a cause.
AI_Influence.STRAT_REASON_LIMITS = { count = 64, bytes = 8192, one = 512 }
local function reasonID(s)
    s.whySeq = (tonumber(s.whySeq) or 0) + 1
    return s.whySeq
end
local function reasonNormalize(s)
    if s.whyV ~= nil and s.whyV ~= 1 then return false, "unknown reason schema" end
    if (s.why ~= nil and type(s.why) ~= "table") or (s.whyMeta ~= nil and type(s.whyMeta) ~= "table") then
        return false, "unavailable reason ledger"
    end
    s.why, s.whyMeta = s.why or {}, s.whyMeta or {}
    for _, ms in pairs(s.whyMeta) do
        if type(ms) == "table" then for _, m in ipairs(ms) do
            local id = type(m) == "table" and tonumber(m.id)
            if id and id > 0 and id == math.floor(id) and id < 9007199254740000 then
                s.whySeq = math.max(tonumber(s.whySeq) or 0, id)
            end
        end end
    end
    for f, rows in pairs(s.why) do
        if type(rows) ~= "table" then return false, "unavailable reason rows" end
        if s.whyMeta[f] ~= nil and type(s.whyMeta[f]) ~= "table" then return false, "unavailable reason identities" end
        local old, w, ms, pos, seen = s.whyMeta[f] or {}, {}, {}, {}, {}
        for i, text in ipairs(rows) do
            if type(text) ~= "string" then return false, "unavailable reason text" end
            local m = old[i]
            local id = type(m) == "table" and tonumber(m.id)
            if type(m) == "table" and m.k ~= nil and type(m.k) ~= "string" then return false, "unavailable context identity" end
            if not (id and id > 0 and id == math.floor(id) and not seen[id]
                and (m.text == nil or m.text == text)) then
                -- Missing old metadata is migration, not authority to reconstruct lost events.
                local enemy = m == nil and text:match("^the war with (.-) has lasted [%d%.]+ h$")
                m = { id = reasonID(s), k = enemy and ("war:" .. enemy) or nil }
            end
            seen[m.id] = true
            m.text = text -- runtime binding only; saved once alongside the string projection.
            local at = m.k and pos[m.k]
            if at then w[at], ms[at] = text, m else
                w[#w + 1], ms[#ms + 1] = text, m
                if m.k then pos[m.k] = #w end
            end
        end
        s.why[f], s.whyMeta[f] = (#w > 0) and w or nil, (#ms > 0) and ms or nil
    end
    for f in pairs(s.whyMeta) do if s.why[f] == nil then s.whyMeta[f] = nil end end
    s.whyV = 1
    return true
end
local function reasonUsage(s)
    local n, bytes = 0, 0
    for f, rows in pairs(s.why) do for i, text in ipairs(rows) do
        if not s.whyMeta[f][i].k then n, bytes = n + 1, bytes + #text end
    end end
    return n, bytes
end
function AI_Influence.StratWhyBatch(s, fac, reasons, followers)
    local ok, why = reasonNormalize(s)
    if not ok then return false, why end
    followers = followers or {}
    if #reasons == 0 and #followers == 0 then return true end -- legacy excess does not suppress a context-only census.
    local batches = { { fac = fac, reasons = reasons } }
    for _, row in ipairs(followers) do batches[#batches + 1] = { fac = row.fac, reasons = { row.text } } end
    local n, bytes = reasonUsage(s)
    local K = AI_Influence.STRAT_REASON_LIMITS
    for _, batch in ipairs(batches) do
        for _, text in ipairs(batch.reasons) do
            if type(text) ~= "string" or #text > K.one then return false, "reason exceeds its bound" end
            n, bytes = n + 1, bytes + #text
        end
    end
    if n > K.count or bytes > K.bytes then
        -- A valid report can be too large for the remaining byte allowance even
        -- before exact saturation. Keep that backpressure until a real reading.
        if reasonUsage(s) > 0 then s.whyFull = true end
        return false, "unread reasons at capacity"
    end
    -- Allocate every related cause or none: one census must not advance its
    -- baseline after dropping the corresponding event addressed to an ally.
    for _, batch in ipairs(batches) do
        local w, ms = s.why[batch.fac] or {}, s.whyMeta[batch.fac] or {}
        for _, text in ipairs(batch.reasons) do
            w[#w + 1] = text; ms[#ms + 1] = { id = reasonID(s), text = text }
        end
        s.why[batch.fac], s.whyMeta[batch.fac] = w, ms
    end
    return true
end
function AI_Influence.StratWhyAdd(s, fac, text, key)
    if not key then return AI_Influence.StratWhyBatch(s, fac, { text }) end
    local ok, why = reasonNormalize(s)
    if not ok then return false, why end
    local w, ms = s.why[fac] or {}, s.whyMeta[fac] or {}
    for i, m in ipairs(ms) do if m.k == key then
        if w[i] ~= text then w[i], m.text, m.id = text, text, reasonID(s) end
        return true
    end end
    w[#w + 1] = text; ms[#ms + 1] = { id = reasonID(s), k = key, text = text }
    s.why[fac], s.whyMeta[fac] = w, ms
    return true
end
local function reasonContext(s, fac, rows)
    local ok, why = reasonNormalize(s)
    if not ok then return false, why end
    local active, w, ms = {}, {}, {}
    for _, row in ipairs(rows) do active[row.k] = true end
    for i, text in ipairs(s.why[fac] or {}) do
        local m = s.whyMeta[fac][i]
        if not m.k or active[m.k] then w[#w + 1], ms[#ms + 1] = text, m end
    end
    s.why[fac], s.whyMeta[fac] = (#w > 0) and w or nil, (#ms > 0) and ms or nil
    for _, row in ipairs(rows) do AI_Influence.StratWhyAdd(s, fac, row.text, row.k) end
    return true
end
function AI_Influence.StratWhySnapshot(s, fac)
    local ok, why = reasonNormalize(s)
    if not ok then return nil, why end
    local w, ids = {}, {}
    for i, text in ipairs(s.why[fac] or {}) do
        w[#w + 1] = text
        local m = s.whyMeta[fac][i]
        if not m.k then ids[tostring(m.id)] = text end
    end
    return w, ids
end
-- DEC125: read-only eligibility. Do not allocate/migrate IDs while selecting a
-- council, count current context as unread work, or invent political pressure.
function AI_Influence.StratUnreadReviewReady(s, fac, cfg)
    cfg = cfg or AI_Influence.STRAT_CFG
    if cfg == AI_Influence.STRAT_CFG and AI_Influence._stratCfgPending then return false end
    if s == AI_Influence._stratSt and (not AI_Influence._stratLoaded or type(AI_Influence._strat[fac]) ~= "table") then return false end
    if cfg.reviewUnread ~= true or s.whyV ~= 1 or type(s.why) ~= "table" or type(s.whyMeta) ~= "table" then return false end
    local n, bytes, owns = 0, 0, false
    for f, rows in pairs(s.why) do
        local ms = s.whyMeta[f]
        if type(rows) ~= "table" or type(ms) ~= "table" then return false end
        for i, text in ipairs(rows) do
            local m = ms[i]
            local id = type(m) == "table" and tonumber(m.id)
            if type(text) ~= "string" or not id or id <= 0 or id >= math.huge or id ~= math.floor(id)
                or (m.k ~= nil and type(m.k) ~= "string")
                or (m.text ~= nil and m.text ~= text) then return false end
            if not m.k then n, bytes, owns = n + 1, bytes + #text, owns or f == fac end
        end
    end
    local K = AI_Influence.STRAT_REASON_LIMITS
    return owns and n > 0 and (n >= K.count or bytes >= K.bytes or s.whyFull == true)
end
local function reasonConsume(s, fac, snap)
    if not reasonNormalize(s) or type(snap.whyIDs) ~= "table" then return end
    local w, ms, consumed = {}, {}, 0
    for i, text in ipairs(s.why[fac] or {}) do
        local m = s.whyMeta[fac][i]
        if m.k or snap.whyIDs[tostring(m.id)] ~= text then w[#w + 1], ms[#ms + 1] = text, m else consumed = consumed + 1 end
    end
    s.why[fac], s.whyMeta[fac] = (#w > 0) and w or nil, (#ms > 0) and ms or nil
    if consumed > 0 then s.whyFull = nil end
end
local function reasonSavedMeta(s)
    if not reasonNormalize(s) then return s.whyMeta end -- preserve an unknown shape, never overwrite it as empty.
    local out = {}
    for f, ms in pairs(s.whyMeta) do
        out[f] = {}
        for i, m in ipairs(ms) do out[f][i] = { id = m.id, k = m.k } end
    end
    return out
end
-- END CODEX COUNCIL REASONS

-- add pressure to a faction with a retained reason (used for allies of a faction that went to war)
local function pushPressure(s, fac, add, reason)
    local ok, why = AI_Influence.StratWhyAdd(s, fac, reason)
    if not ok then log("AIC STRAT REASON HELD " .. tostring(fac) .. " - " .. tostring(why)); return false, why end
    s.pressure[fac] = math.min(AI_Influence.STRAT_PRESSURE_MAX, (s.pressure[fac] or 0) + add)
    return true
end

-- #609 SPEC-608 S2 KINGDOM ENGAGEMENT (Bannerlord DynamicEvent.KingdomEngagement -> ApplyAiResponsePressureTargets,
-- additive, capped at 100). A galaxy event names the factions whose leaders must respond and how strongly; that is
-- pressure with the event as its reason. Only a faction the census knows, never the player/Xenon/Kha'ak. Pure on st.
local ENGAGE_NEVER = { player = true, xenon = true, khaak = true }
function AI_Influence.StratEngageApply(st, fac, amount, reason, known)
    fac = tostring(fac or ""):lower()
    local a = math.floor(tonumber(amount) or 0)
    if fac == "" or ENGAGE_NEVER[fac] or not (known and known[fac]) or a <= 0 then return false end
    a = math.min(100, a)
    st.pressure, st.why = st.pressure or {}, st.why or {}
    local kept, why = pushPressure(st, fac, a, tostring(reason or "a galaxy event"))
    if not kept then return false, why end
    st.pressure[fac] = math.min(100, st.pressure[fac])
    return true, a
end
function AI_Influence.StratEngage(fac, amount, reason)
    local s = AI_Influence._stratSt
    if not AI_Influence._stratLoaded then log("AIC STRAT ENGAGE held - stored state pending"); return false end
    -- #803b a realm the councils' STORED state knows counts as known: after a reload the census pictures are empty for up
    -- to 10 min, and every engagement in that window was dropped (live: "ENGAGE ignored hatikvah 40", twice, at loyalty 0)
    local known = AI_Influence._strat
    local f0 = tostring(fac or ""):lower()
    if not known[f0] and s.prev and s.prev[f0] then known = s.prev end
    local wasFull = s.whyFull
    local ok, a = AI_Influence.StratEngageApply(s, fac, amount, reason, known)
    if not ok then
        if s.whyFull == true and not wasFull and AI_Influence.StratSaveSt then AI_Influence.StratSaveSt() end
        log("AIC STRAT ENGAGE ignored/held " .. tostring(fac) .. " " .. tostring(amount) .. " - " .. tostring(a)); return false
    end
    local now = (GetCurTime and GetCurTime()) or 0
    local may = AI_Influence.StratMayConvene(s, fac, now)
    s.queue = s.queue or {}
    if may then s.queue[fac] = true end
    log("AIC STRAT ENGAGE " .. fac .. " +" .. a .. " -> " .. math.floor(s.pressure[fac]) .. " (" .. tostring(reason):sub(1, 80) .. ")"
        .. (may and " QUEUED for council" or ""))
    if AI_Influence.StratSaveSt then AI_Influence.StratSaveSt() end
    return true
end

-- #609 S2 the galaxy as the event writer must know it: wars (warships fighting), tensions (enemy, not fighting),
-- alliances, strength and shortages - from the latest census, facts only. Pure on the census table.
function AI_Influence.StratWorldBrief(strat)
    local wars, tens, allies, str, short, seen = {}, {}, {}, {}, {}, {}
    local facs = {}
    for f in pairs(strat or {}) do facs[#facs + 1] = f end
    table.sort(facs)
    for _, f in ipairs(facs) do
        local p = strat[f]
        if type(p) == "table" then
            if p.fc then str[#str + 1] = f .. " " .. tostring(p.fc) .. " warships/" .. tostring(p.sec or "?") .. " sectors" end
            if (tonumber(p.short) or 0) > 0 then short[#short + 1] = f .. " (" .. tostring(p.short) .. " stations short of energy)" end
            for g, r in pairs(p.rels or {}) do
                local k = (f < g) and (f .. "|" .. g) or (g .. "|" .. f)
                if not seen[k] and strat[g] then
                    seen[k] = true
                    if r <= AI_Influence.REL.WAR then wars[#wars + 1] = f .. " vs " .. g
                    elseif r < AI_Influence.REL.ENEMY then tens[#tens + 1] = f .. "-" .. g
                    elseif r >= AI_Influence.REL.ALLY then allies[#allies + 1] = f .. "+" .. g end
                end
            end
        end
    end
    table.sort(wars); table.sort(tens); table.sort(allies)
    local function line(h, t) return h .. ": " .. ((#t > 0) and table.concat(t, ", ") or "none") .. "\n" end
    return ("CURRENT WORLD DATA (engine truth, this hour):\n" .. line("AT WAR (warships fighting)", wars)
        .. line("TENSIONS (enemies, not yet fighting)", tens) .. line("ALLIANCES", allies)
        .. line("STRENGTH", str) .. line("SHORTAGES", short)):sub(1, 1400)
end

-- pure: may this faction convene now? st = { pressure = {}, last = {}, councils = { times } }
function AI_Influence.StratMayConvene(st, fac, now, cfg)
    cfg = cfg or AI_Influence.STRAT_CFG
    local p = (st.pressure or {})[fac] or 0
    -- Player-owed answers keep their existing admission and allowance.
    if st.owed and st.owed[fac] then return true, "an answer is owed" end
    if cfg == AI_Influence.STRAT_CFG and AI_Influence._stratCfgPending then return false, "settings loading" end
    local last = (st.last or {})[fac]
    local emergency = st.emergency and st.emergency[fac]
    if emergency then
        if not last or now - last >= EMERGENCY_SPACING then return true, "emergency: " .. emergencyLabel(emergency) end
        return false, "spaced (emergency floor)"
    end
    local rolled = st.rolled and st.rolled[fac]
    local unread = AI_Influence.StratUnreadReviewReady(st, fac, cfg)
    if p < cfg.thresh and not rolled and not unread then return false, "pressure " .. math.floor(p) .. " < " .. cfg.thresh end
    if last and now - last < cfg.spacing then return false, "spaced (last council " .. math.floor((now - last) / 60) .. " min ago)" end
    return true, unread and "unread reports filled the journal" or ("pressure " .. math.floor(p))
end

-- #607 pure: the pressure roll. r is 1..100; it hits when r <= pressure (Bannerlord: RandomInt(100) < pressure). Below 1
-- there is nothing to roll for. It decides only WHETHER this faction's leaders sit down - never what they decide.
function AI_Influence.StratRoll(p, r)
    p, r = tonumber(p) or 0, tonumber(r) or 101
    return p >= 1 and r <= math.floor(p)
end

-- pure: whom the scheduler releases next - the queued faction under the most pressure that still qualifies (WHO thinks
-- first, never WHAT it decides); nil while the galaxy-wide gap has not elapsed, councils are off, or nobody qualifies
function AI_Influence.StratNextCouncil(st, now, cfg)
    cfg = cfg or AI_Influence.STRAT_CFG
    if not cfg.enabled or now < (st.nextAt or 0) then return nil end
    local best, bestPressure, bestPriority
    for fac in pairs(st.queue or {}) do
        local ok = AI_Influence.StratMayConvene(st, fac, now, cfg)
        local p = (st.pressure or {})[fac] or 0
        local priority = st.owed and st.owed[fac] and 2 or st.emergency and st.emergency[fac] and 1 or 0
        local busy = AI_Influence._councilBusy and AI_Influence._councilBusy[fac]
        if ok and not busy and (not best or priority > bestPriority
            or (priority == bestPriority and (p > bestPressure or (p == bestPressure and fac < best)))) then
            best, bestPressure, bestPriority = fac, p, priority
        end
    end
    return best
end

AI_Influence.STRAT_CARD_V = 1   -- #595 the strategy cards' schema version (GH #4)
AI_Influence._stratSt = AI_Influence._stratSt or { pressure = {}, why = {}, last = {}, councils = {}, prev = {} }
local ST_TOKEN = "aic_strat"
local NEVER = { player = true, xenon = true, khaak = true }   -- D1 for now: the Council never targets the player

-- POWER reads an observed display snapshot. Restoring it never hydrates the
-- live strategy pictures or replays a census into council or treasury logic.
local powerCensus = {}
local POWER_CENSUS_FIELDS = { "sec", "stations", "fc", "relp", "income" }
local function powerRow(pic, at)
    if type(pic) ~= "table" or type(at) ~= "number" or at < 0 or at >= math.huge or at ~= at then return nil end
    local row = { observedAt = at }
    if type(pic.name) == "string" and #pic.name <= 128 then row.name = pic.name end
    for _, field in ipairs(POWER_CENSUS_FIELDS) do
        local value = pic[field]
        if type(value) == "number" and value == value and value < math.huge
            and (value >= 0 or (field == "relp" and value >= -1)) then row[field] = value end
    end
    return row
end

function AI_Influence.PowerRealmCensus()
    local view = { rows = {}, restored = false }
    for fac, pic in pairs(powerCensus) do
        view.rows[fac] = powerRow(pic, pic.observedAt)
        view.asOf = math.min(view.asOf or pic.observedAt, pic.observedAt)
        view.restored = view.restored or pic.restored == true
    end
    return view
end

local function restorePowerCensus(stored)
    if type(stored) ~= "table" then return end
    local now = strategyGameTime((GetCurTime and GetCurTime()) or 0)
    local rows, count = {}, 0
    for fac, pic in pairs(stored) do
        count = count + 1
        if count > 64 then return end
        if type(fac) == "string" and fac:match("^[%w_%-]+$") and not NEVER[fac] and type(pic) == "table" then
            local row = powerRow(pic, pic.observedAt)
            if row and row.observedAt <= now and (not powerCensus[fac] or powerCensus[fac].observedAt < row.observedAt) then
                row.restored = true
                rows[fac] = row
            end
        end
    end
    for fac, row in pairs(rows) do powerCensus[fac] = row end
end

local censusBurst, censusDirty = false, false   -- #83 F2: coalesce per-faction onPicture saves inside Strat_census bursts
local function saveSt()
    censusDirty = false
    if not (AI_Influence.StoreCard and AI_Influence.NewCard) then return end
    -- #779 never write before the read (the battle record lost 29 battles that way): held until the stored state is merged
    if not AI_Influence._stratLoaded then AI_Influence._stratSavePending = true; return end
    local c = AI_Influence.NewCard()
    c.v = AI_Influence.STRAT_CARD_V   -- #595 schema version (GH #4): a later shape change migrates from this
    local s = AI_Influence._stratSt
    c.whyMeta = reasonSavedMeta(s)
    c.whyV, c.whySeq, c.whyFull = s.whyV, s.whySeq, s.whyFull
    c.pressure, c.why, c.last, c.councils = s.pressure, s.why, s.last, s.councils
    c.rollAt, c.rolled = s.rollAt, s.rolled   -- #607 a reload neither re-rolls early nor forgets a won roll
    c.claims, c.goals = s.claims, s.goals      -- #611 claims and war goals outlive a reload
    c.ult, c.peace, c.alliance = s.ult, s.peace, s.alliance   -- #590/#592 standing offers outlive a reload
    c.accord,c.accordSeq=s.accord,s.accordSeq -- CODEX ACCORDS A1: offers and their immutable sequence, not signed bonds.
    c.reinf, c.offensive, c.offShort = s.reinf, s.offensive, s.offShort   -- #766 / #190 offensives and shortfalls outlive reload
    c.commission, c.aid, c.blockade = s.commission, s.aid, s.blockade   -- build 1011 (review P2, #79/#179): their spacing outlives a reload
    c.assoc = s.assoc   -- #788c the player's proposals of protection outlive a reload
    c.protect = s.protect   -- #797 realms' offers of protection to each other
    c.suzreq = s.suzreq   -- #815 the commander's standing requests to his vassals
    c.envoys = s.envoys   -- #850 envoys in flight and the terms they carry (a delivery after a reload still takes effect)
    c.pend = s.pend       -- #850 offers still on their way: not answerable until the envoy arrives
    c.owed,c.owedSeq=s.owed,s.owedSeq
    c.emergency, c.holds = s.emergency, s.holds
    c.declaredWar, c.receivedUlt, c.capitalSeen = s.declaredWar, s.receivedUlt, s.capitalSeen
    c.prev = {}
    for f, p in pairs(s.prev) do c.prev[f] = { sec = p.sec, ltot = p.ltot, wars = p.wars, allies = p.allies, short = p.short, cal = p.cal, locked = p.locked or nil } end
    c.powerCensus = next(powerCensus) and powerCensus or nil
    AI_Influence.StoreCard(ST_TOKEN, c)
end
AI_Influence.StratSaveSt = function() saveSt() end   -- #788c other modules record standing offers in the councils' store
local function hydrateSt()
    if AI_Influence._stratHydrated or not AI_Influence.LoadCard then return end
    AI_Influence._stratHydrated = true
    if AI_Influence.BattlesHydrate then pcall(AI_Influence.BattlesHydrate) end   -- #766d the fronts come from the battle record: load it with the councils' state
    AI_Influence.LoadCard(ST_TOKEN, function(card)
        AI_Influence._stratLoaded = true   -- #779
        if type(card) ~= "table" then
            if AI_Influence._stratSavePending then AI_Influence._stratSavePending = nil; saveSt() end
            if AI_Influence.StratFlushHeld then AI_Influence.StratFlushHeld() end   -- #803
            return
        end
        local s = AI_Influence._stratSt
        s.ult, s.peace, s.alliance = s.ult or {}, s.peace or {}, s.alliance or {}
        s.accord=s.accord or {};s.accordSeq=math.max(tonumber(s.accordSeq) or 0,tonumber(card.accordSeq) or 0) -- CODEX ACCORDS A1
        s.rollAt, s.rolled = s.rollAt or {}, s.rolled or {}
        s.claims, s.goals = s.claims or {}, s.goals or {}
        s.reinf, s.offensive, s.offShort = s.reinf or {}, s.offensive or {}, s.offShort or {}   -- #766 / #190
        s.commission, s.aid, s.blockade = s.commission or {}, s.aid or {}, s.blockade or {}   -- build 1011
        s.assoc = s.assoc or {}   -- #788c
        s.protect = s.protect or {}   -- #797
        s.suzreq = s.suzreq or {}   -- #815
        s.envoys, s.pend = s.envoys or {}, s.pend or {}   -- #850
        s.owed=s.owed or {};s.owedSeq=math.max(tonumber(s.owedSeq) or 0,tonumber(card.owedSeq) or 0)
        s.emergency, s.holds = s.emergency or {}, s.holds or {}
        s.declaredWar, s.receivedUlt, s.capitalSeen = s.declaredWar or {}, s.receivedUlt or {}, s.capitalSeen or {}
        for _, k in ipairs({ "pressure", "why", "last", "prev", "ult", "peace", "alliance", "accord", "rollAt", "rolled", "holds", "claims", "goals", "reinf", "assoc", "protect", "suzreq", "envoys", "pend", "owed", "emergency", "declaredWar", "receivedUlt", "capitalSeen", "commission", "aid", "blockade" }) do
            if type(card[k]) == "table" then for f, v in pairs(card[k]) do if s[k][f] == nil then s[k][f] = v end end end
        end
        for _, k in ipairs({ "offensive", "offShort" }) do
            if type(card[k]) == "table" then for f, v in pairs(card[k]) do if s[k][f] == nil then s[k][f] = v end end end
        end
        if s.whyV == nil then s.whyV = card.whyV end
        if s.whyFull == nil and card.whyFull == true then s.whyFull = true end
        s.whySeq = math.max(tonumber(s.whySeq) or 0, tonumber(card.whySeq) or 0)
        s.whyMeta = s.whyMeta or {}
        for f, ms in pairs(type(card.whyMeta) == "table" and card.whyMeta or {}) do
            if s.whyMeta[f] == nil then s.whyMeta[f] = ms end
        end
        local reasonsOK, reasonsWhy = reasonNormalize(s)
        if not reasonsOK then log("AIC STRAT REASON HELD - " .. tostring(reasonsWhy)) end
        -- UI-05 (INF-04 follow-up): a reading saved over the cap (before it existed) comes back at the cap
        for f, v in pairs(s.pressure or {}) do
            if (tonumber(v) or 0) > AI_Influence.STRAT_PRESSURE_MAX then s.pressure[f] = AI_Influence.STRAT_PRESSURE_MAX end
        end
        if type(card.councils) == "table" then for _, t in ipairs(card.councils) do s.councils[#s.councils + 1] = t end end
        restorePowerCensus(card.powerCensus)
        log("STRAT state restored from the save")
        if AI_Influence._stratSavePending then AI_Influence._stratSavePending = nil; saveSt() end   -- #779 the held save, now merged
        if AI_Influence.StratFlushHeld then AI_Influence.StratFlushHeld() end   -- #803
    end)
end

-- ---------------------------------------------------------------- S3 THE COUNCIL
-- One LLM call per convening: the leader, in lore, sees his realm's picture as FACTS, what just happened, and the moves
-- that are legal right now - listed, never ranked. He decides one. Code validates it against the list; the engine
-- (Strat_apply) executes; vanilla factionlogic fights any war it starts. Bannerlord: KingdomStatementGenerator ->
-- DiplomaticStatementResponse{action, target_kingdom_id, statement} -> ExecuteDiplomaticAction.

-- lore personas (X4 canon: government and temperament). Floor-model sized - one line each.
AI_Influence.STRAT_LEADERS = {
    argon = "the Argon Federation's Federal Government: a democracy that prizes freedom and order, scarred by the Terran attack on the Torus",
    antigone = "the Antigone Republic: an idealistic breakaway from the Argon who want reconciliation with Earth and value their independence",
    alliance = "the Alliance of the Word: Paranid moderates who reject the zealots and seek stability",
    hatikvah = "the Hatikvah Free League: an independent league of free traders and settlers, small and proud of its freedom",
    teladi = "the Teladi Company's board: everything is a balance sheet; war is bad for profit unless it pays",
    ministry = "the Teladi Ministry of Finance: orthodox, hierarchical bureaucrats who guard Teladi order and revenue",
    paranid = "the Godrealm of the Paranid under the Pontifex: a devout theocracy that considers itself superior to other races",
    holyorder = "the Holy Order of the Pontifex: Paranid zealots who reject the Godrealm's legitimacy",
    split = "the Zyarth Patriarchy: proud, aggressive Split who respect only strength and despise weakness",
    freesplit = "the Free Families: Split who broke from the Patriarchy and fight for their independence",
    fallensplit = "the Fallen Families: Split clans cast down from power, bitter and looking for a way back",
    boron = "the Kingdom of Boron: gentle, pacifist and patient; they fight only to survive",
    terran = "the Terran Protectorate: disciplined, isolationist and militarily strong; deeply wary of the Argon",
    pioneers = "the Segaris Pioneers: Terran settlers far from Earth, practical and friendly to the Argon",
}
function AI_Influence.StratLeader(fac)
    -- #85 review: a realm with no leader line of its own is named, never its raw id (the council's prompt and the truth view)
    return AI_Influence.STRAT_LEADERS[tostring(fac)] or ("the leadership of " .. fname(fac) .. ", a faction that holds territory in the galaxy")
end

AI_Influence.STRAT_OFFER_TTL = 24 * 3600   -- an ultimatum or a peace offer stands for one game-day

-- #766 REAR-ECHELON REDEPLOYMENT (Ken: AI factions reinforce the front). A FRONT is a fact, not a guess: the latest battle
-- in which both sides lost or destroyed ships, within frontH hours. The leader decides whether to send reserves; the
-- engine (Strat_reinforce, ai_influence_diplomacy.xml) picks the ships by rule - spare warships from quiet rear sectors
-- (each keeps 10 S/M + 2 L/XL), idle on their default order, not attacked lately, at most maxShips - and either rebases
-- job ships (own front: vanilla set_job_ship_mainsector, quota-gated) or borrows them (commandeer, handed back when the war
-- ends or the tour is over). A side can send reserves to one front once per cooldownH.
AI_Influence.STRAT_REINFORCE = { frontH = 24, cooldownH = 6, maxShips = 6 }
-- CLAUDE (Codex paused) 544: the engine's answer "no spare warships behind the front" is a fact about the whole realm. pure: note it.
function AI_Influence.StratReinforceDry(st, q, now)
    if type(st) ~= "table" or type(q) ~= "table" or not q.fac then return false end
    if not tostring(q.bad or ""):find("no spare warships", 1, true) then return false end
    st.reinf = st.reinf or {}
    st.reinf[tostring(q.fac)] = st.reinf[tostring(q.fac)] or {}
    st.reinf[tostring(q.fac)]._dry = tonumber(now) or 0   -- "_dry" is no realm's id; it rides in the saved reinf table
    log("AIC STRAT REINFORCE " .. tostring(q.fac) .. ": no reserves - not offered again for " .. AI_Influence.STRAT_REINFORCE.cooldownH .. " h")
    return true
end
-- pure: whole hours as the leader reads them ("<1 h" for a fresh one, never "0 h ago")
local function frontHours(h)
    h = tonumber(h) or 0
    return (h < 1) and "<1 h" or (math.floor(h) .. " h")
end
-- pure: the front between fac and g, or nil. b.t and now are the same clock (GetCurTime).
-- #766e/#84 the NEWER of the newest named battle between them and their front from LOSSES (aic_fronts.lua): reserves
-- go where the fighting is now, not to a stale battle while the war moved on. A tie goes to the battle (it carries its name).
function AI_Influence.StratFront(list, fac, g, now, maxH)
    local best
    for i = #(list or {}), 1, -1 do
        local b = list[i]
        if type(b) == "table" and type(b.lost) == "table" and type(b.kill) == "table" and tostring(b.sec or "") ~= "" then
            local h = ((tonumber(now) or 0) - (tonumber(b.t) or 0)) / 3600
            if h >= 0 and h <= (maxH or 24) and (b.lost[fac] or b.kill[fac]) and (b.lost[g] or b.kill[g]) then
                best = { sec = b.sec, name = (type(b.names) == "table" and b.names[fac]) or nil, h = math.floor(h), t = tonumber(b.t) or 0 }
                break
            end
        end
    end
    -- #84 the front from their LOSSES (aic_fronts.lua: the ships and stations each side lost to the other, at the front's
    -- minimum, inside the window) - engine counts, no name; the note names the losses that made it, the span they cover, and
    -- the distress calls heard there with them (a bonus, never the ground of a front)
    if AI_Influence.FrontFor then
        local okF, f = pcall(AI_Influence.FrontFor, fac, g, now, maxH or 24)
        if okF and type(f) == "table" and tostring(f.sec or "") ~= "" and type(f.lost) == "table" and type(f.killed) == "table"
           and not (best and best.t >= (tonumber(f.t) or 0)) then
            local lw = AI_Influence.FrontLossWords
            local calls = (tonumber(f.n) or 0) + (tonumber(f.st) or 0)
            return { sec = f.sec, sm = f.sm, h = f.h, calls = f.n, st = f.st, lost = f.lost, killed = f.killed,
                     -- #84 review: which of the ships were warships (a battle reads apart from a raid on traders)
                     note = "fighting there between you: you lost " .. lw(f.lost.ships, f.lost.caps, f.lost.stations, f.lost.war)
                         .. " to them, they lost " .. lw(f.killed.ships, f.killed.caps, f.killed.stations, f.killed.war) .. " to you; the first "
                         .. frontHours(f.since or f.h) .. " ago, the latest " .. frontHours(f.h) .. " ago"
                         .. ((calls > 0) and ("; " .. tostring(f.n or 0) .. " distress call(s) from ships and " .. tostring(f.st or 0)
                             .. " from stations under attack") or "") }
        end
    end
    if best then best.t = nil end
    return best
end
-- the move's words, with the size of the move read when the council sits (SETTINGS "Ships sent to a front")
function AI_Influence.StratReinforceText(g)
    return "send up to " .. AI_Influence.STRAT_REINFORCE.maxShips .. " spare warships from your quiet rear sectors to the front against "
        .. fname(g) .. " (every rear sector keeps a garrison; borrowed ships return when the war ends)"
end
-- GEMINI SPEC-COUNCIL-OFFENSIVE-1 (#190 S1): coordinated multi-ship muster + border gate strike + war-industry shortfall feedback
AI_Influence.STRAT_OFFENSIVE = { cooldownH = 6, minForce = 3 }
function AI_Influence.StratOffensiveText(g, maxShips, minShips)
    local lo = math.max(1, math.floor(tonumber(minShips) or AI_Influence.STRAT_OFFENSIVE.minForce or 3))
    local hi = math.max(lo, math.floor(tonumber(maxShips) or (AI_Influence.OpordMaxForce and AI_Influence.OpordMaxForce()) or 6))
    return "muster " .. lo .. " to " .. hi .. " spare warships at a friendly staging sector and launch an offensive against "
        .. fname(g) .. " (every sector keeps a garrison; surviving hulls return after the strike or peace)"
end
function AI_Influence.StratOnOffensiveShortfall(fac, target, have, need, now, why)
    local s = AI_Influence._stratSt
    if type(s) ~= "table" or not fac or fac == "" or NEVER[fac] then return false end
    local at = tonumber(now) or (GetCurTime and GetCurTime()) or 0
    s.offShort = s.offShort or {}
    s.offShort[fac] = { t = at, have = tonumber(have) or 0, need = tonumber(need) or 3, target = tostring(target or ""),
                        kind = "shortfall", why = tostring(why or "muster_shortfall") }
    local cy = AI_Influence.STRAT_COMMISSION and AI_Influence.STRAT_COMMISSION.yards
    if cy and cy[fac] and (tostring(why or "muster_shortfall") == "muster_shortfall") then
        pushPressure(s, fac, 25, "offensive muster against " .. fname(target) .. " fell short (" .. tostring(have or 0)
            .. " of " .. tostring(need or 3) .. " spare warships) - fleet replenishment needed")
    end
    saveSt()
    return true
end
function AI_Influence.StratOnOffensiveReleased(p, now)
    local s = AI_Influence._stratSt
    if type(s) ~= "table" or type(p) ~= "table" or not p.fac or p.fac == "" or NEVER[p.fac] then return false end
    local lost = tonumber(p.lost) or 0
    local why = tostring(p.why or "")
    if lost < 2 and why ~= "below_half_strength" and why ~= "muster_attrition" then return false end
    local at = tonumber(now) or (GetCurTime and GetCurTime()) or 0
    s.offShort = s.offShort or {}
    s.offShort[p.fac] = { t = at, lost = lost, target = tostring(p.target or ""), kind = "losses", why = why }
    local cy = AI_Influence.STRAT_COMMISSION and AI_Influence.STRAT_COMMISSION.yards
    if cy and cy[p.fac] then
        pushPressure(s, p.fac, 20, "offensive against " .. fname(p.target) .. " lost " .. tostring(lost)
            .. " warships (" .. why:gsub("_", " ") .. ") - fleet replenishment needed")
    end
    saveSt()
    return true
end
function AI_Influence.StratOnOffensiveStrike(p, now)
    local s = AI_Influence._stratSt
    if type(s) ~= "table" or type(p) ~= "table" or not p.fac or not p.target then return false end
    local defender = tostring(p.target):lower()
    local attacker = tostring(p.fac):lower()
    if defender ~= "" and not ENGAGE_NEVER[defender] and AI_Influence._strat and AI_Influence._strat[defender] then
        pushPressure(s, defender, 35, fname(attacker) .. " launched an offensive strike into " .. tostring(p.sector or "our border"))
        for _, al in ipairs(AI_Influence._strat[defender].allies or {}) do
            if al ~= attacker and not ENGAGE_NEVER[al] and AI_Influence._strat[al] then
                pushPressure(s, al, 20, "ally " .. fname(defender) .. " faces an offensive strike by " .. fname(attacker))
            end
        end
        saveSt()
        return true
    end
    return false
end
-- CODEX N1: one existing proposal per outgoing book/party pair, including one still in transit.
-- Peace and reparations share the same saved terms. Read only: never renew them or guess an answer.
local PROPOSAL_BOOK = { seek_peace = "peace", demand_reparations = "peace", offer_alliance = "alliance", ultimatum = "ult" }
local function receivedUltimatum(st, fac, target)
    local issued = st and st.ult and st.ult[fac] and st.ult[fac][target]
    local row = st and st.receivedUlt and st.receivedUlt[fac] and st.receivedUlt[fac][target]
    if type(issued) == "number" and type(row) == "table" and row.issued == issued and type(row.t) == "number" then
        return row
    end
end
function AI_Influence.StratUltimatumDeadline(st, fac, target)
    local row = receivedUltimatum(st, fac, target)
    return row and (row.deadline or (row.t + AI_Influence.STRAT_OFFER_TTL)) or nil
end
local function pendingProposal(fac, kind, target, st, now, gameNow)
    local book = PROPOSAL_BOOK[kind]
    if not book or type(st) ~= "table" then return nil end
    local key = book .. "|" .. tostring(fac) .. "|" .. tostring(target)
    if type(st.pend) == "table" and st.pend[key] then return "an earlier proposal is still on its way" end
    if kind == "ultimatum" then
        local deadline = AI_Influence.StratUltimatumDeadline(st, fac, target)
        if deadline then
            if (gameNow or now) < deadline then return "the ultimatum's deadline has not passed" end
            return nil
        end
    end
    local from = type(st[book]) == "table" and st[book][fac]
    local o = type(from) == "table" and from[target]
    local stamp = type(o) == "table" and tonumber(o.t) or (type(o) == "number" and o or nil)
    now = tonumber(now)
    if stamp and stamp == stamp and math.abs(stamp) < math.huge and now and now == now
        and math.abs(now) < math.huge and now - stamp <= AI_Influence.STRAT_OFFER_TTL then
        return "an earlier proposal is still awaiting their answer"
    end
    return nil
end
-- END CODEX N1

local function peaceLockUntil(st, a, b, now)
    local wars = st and st.declaredWar or {}
    local function activeUntil(from, to)
        local war = wars[from] and wars[from][to]
        if type(war) == "table" and type(war.t) == "number" and not war.lostSector then
            local deadline = war.t + PEACE_LOCK
            if now < deadline then return deadline end
        end
    end
    local ours, theirs = activeUntil(a, b), activeUntil(b, a)
    if ours and theirs then return math.max(ours, theirs) end
    return ours or theirs
end

-- #77 SPEC-TALKS-BAND-77: while Faction Councils are ON, Faction talks move relations ONLY within the current
-- diplomatic band (war <= -0.10, peacetime -0.09..0.49, allied >= 0.50) and never soften a war within 24h of a
-- council's war declaration (matching STRAT_OFFER_TTL / liveness A9). Crossing war or alliance bands requires a council.
local TALKS_WAR_LOCK = 24 * 3600
function AI_Influence.StratTalksWarLocked(a, b, now)
    if not a or a == "" or not b or b == "" or a == b then return false end
    local t = tonumber(now) or strategyGameTime((GetCurTime and GetCurTime()) or 0)
    local wars = AI_Influence._stratSt and AI_Influence._stratSt.declaredWar or {}
    local function locked(from, to)
        local w = wars[from] and wars[from][to]
        return type(w) == "table" and type(w.t) == "number" and (t - w.t) <= TALKS_WAR_LOCK
    end
    return locked(a, b) or locked(b, a)
end

function AI_Influence.ClampDiploTalksRel(oldRel, delta, councilsOn, warLocked)
    local old = tonumber(oldRel) or 0
    local d = tonumber(delta) or 0
    local raw = math.max(-1.0, math.min(1.0, old + d))
    if councilsOn == false or councilsOn == 0 then return raw end
    if old <= AI_Influence.REL.WAR then
        local eff = (warLocked and d > 0) and 0 or d
        return math.max(-1.0, math.min(AI_Influence.REL.WAR, old + eff))
    elseif old >= 0.5 then
        return math.max(0.5, math.min(1.0, raw))
    end
    return math.max(-0.09, math.min(0.49, raw))
end

function AI_Influence.StratDiploTalksPrompt(speaker, other, rel, now)
    local parts = {}
    local last = AI_Influence._stratLast and speaker and AI_Influence._stratLast[speaker]
    if type(last) == "table" then
        local line = " Your council's latest sitting set posture '" .. tostring(last.posture or "steady") .. "'"
        if last.kind and last.kind ~= "hold" then
            line = line .. ", choosing " .. tostring(last.kind):gsub("_", " ")
            if last.target and last.target ~= "none" and last.target ~= "" then
                line = line .. " toward " .. fname(last.target)
            end
        end
        if type(last.statement) == "string" and last.statement ~= "" then
            line = line .. ': "' .. last.statement:sub(1, 160) .. '"'
        end
        parts[#parts + 1] = line .. "."
    end
    if AI_Influence.STRAT_CFG and AI_Influence.STRAT_CFG.enabled then
        local r = tonumber(rel) or 0
        if r <= AI_Influence.REL.WAR then
            if AI_Influence.StratTalksWarLocked(speaker, other, now) then
                parts[#parts + 1] = ' A council declared this war less than a day ago: do NOT soften relations (use "worsen" or "hold", relation_delta <= 0); only a council sitting can make peace.'
            else
                parts[#parts + 1] = " Talks during war move hostility only within wartime (-1.0 to -0.10); ending the war requires a council peace or surrender."
            end
        elseif r >= 0.5 then
            parts[#parts + 1] = " Talks between allies stay within the allied band (0.50 to 1.0); breaking an alliance requires a council sitting."
        else
            parts[#parts + 1] = " Talks in peacetime stay within peacetime (-0.09 to 0.49); declaring war or forming an alliance requires a council sitting."
        end
    end
    return table.concat(parts)
end

function AI_Influence.StratCheckTalksDecision(v, a, b, oldRel, now)
    if type(v) ~= "table" then return false, "missing decision" end
    if AI_Influence.STRAT_CFG and AI_Influence.STRAT_CFG.enabled then
        local old = tonumber(oldRel) or 0
        if old <= AI_Influence.REL.WAR and AI_Influence.StratTalksWarLocked(a, b, now) then
            if v.action == "improve" or (tonumber(v.delta) or 0) > 0 then
                return false, "war declared by council within 24h"
            end
        end
    end
    return true
end

-- pure: the moves legal for this leader NOW. Listed in id order - no ranking, no recommendation.
-- st.ult[fac][g] = time this faction gave g an ultimatum; st.peace[g][fac] = time g offered fac peace.
-- CLAUDE (Gemini offline) build 991, #79 DECISION (Ken 2026-11-29): "AI realms should spend their resources on whatever their council
-- decides - that's what their government is for, to decide what they need and to manage a budget." Slice 1: a council may commission
-- warships from its own yards. md/aic_warindustry.xml activates the realm's rebuild job slots (libraries/jobs.xml) and the game's job
-- engine builds the hulls at a real shipyard - nothing is spawned; the treasury pays only for the hulls the engine actually took on.
AI_Influence.STRAT_COMMISSION = { price = { m = 4000000, l = 35000000 }, maxCount = 3, cooldownH = 24,
    yards = { alliance = true, antigone = true, argon = true, freesplit = true, holyorder = true, ministry = true, paranid = true,
              split = true, teladi = true } }
function AI_Influence.StratCommissionOffer(fac, pic, st, now)
    local C = AI_Influence.STRAT_COMMISSION
    if not AI_Influence.TREASURY_ENABLED or not C.yards[fac] or type(pic) ~= "table" or (tonumber(pic.yards) or 0) < 1 then return nil end
    local last = st and st.commission and st.commission[fac]
    if last and now - last < C.cooldownH * 3600 then return nil end
    if not (AI_Influence.TreasuryPower and AI_Influence.TreasuryPic and AI_Influence.TreasuryEntry) then return nil end
    local entry = AI_Influence.TreasuryEntry(fac)
    if type(entry) ~= "table" or entry.r == nil then return nil end   -- no ledger yet (before its first census): the budget is unknown
    local okP, power = pcall(AI_Influence.TreasuryPower, AI_Influence.TreasuryPic(fac), AI_Influence._strat, AI_Influence.TreasuryEntry(fac))
    power = okP and tonumber(power) or 0
    local size = (power >= C.price.l) and "l" or ((power >= C.price.m) and "m" or nil)
    if not size then return nil end
    local count = math.max(1, math.min(C.maxCount, math.floor(power / C.price[size])))
    local cost = count * C.price[size]
    local what = (size == "l") and ((count == 1) and "a destroyer-class warship" or (count .. " destroyer-class warships"))
                               or ((count == 1) and "a frigate-class warship" or (count .. " frigate-class warships"))
    local offNote = ""
    local sh = st and st.offShort and st.offShort[fac]
    if type(sh) == "table" and (tonumber(sh.t) or 0) > 0 and (now - tonumber(sh.t)) < 6 * 3600 then
        offNote = (sh.kind == "losses")
            and (" (recent offensive losses cost " .. tostring(sh.lost or 0) .. " warships)")
            or " (your last offensive muster lacked spare warships)"
    end
    return { kind = "commission_warships", target = "self", size = size, count = count, cost = cost,
             text = "commission " .. what .. " from your own shipyards for about " .. cost .. " Cr from your treasury (you can spend up to "
                 .. math.floor(power) .. " Cr now; the yards build them over the coming days)" .. offNote }
end

-- CLAUDE (Gemini offline) build 992, #79 slice 2: aid to an ally - part of what the council can spend goes to an allied realm's
-- treasury (a real payee, exactly once), strengthening that realm's own budget. Offered once a game day per ally.
AI_Influence.STRAT_AID = { share = 0.10, min = 2000000, max = 20000000, cooldownH = 24 }
function AI_Influence.StratAidOffer(fac, g, st, now)
    local C = AI_Influence.STRAT_AID
    if not AI_Influence.TREASURY_ENABLED or g == "player" or not (AI_Influence.TreasuryPower and AI_Influence.TreasuryEntry and AI_Influence.TreasuryPic) then return nil end
    local entry = AI_Influence.TreasuryEntry(fac)
    if type(entry) ~= "table" or entry.r == nil then return nil end
    local last = st and st.aid and st.aid[fac] and st.aid[fac][g]
    if last and now - last < C.cooldownH * 3600 then return nil end
    local okP, power = pcall(AI_Influence.TreasuryPower, AI_Influence.TreasuryPic(fac), AI_Influence._strat, entry)
    power = okP and tonumber(power) or 0
    local amt = math.floor(math.min(C.max, power * C.share) / 100000) * 100000
    if amt < C.min then return nil end
    return { kind = "aid_ally", target = g, amount = amt }
end

-- CLAUDE (Gemini offline) build 993, #79 slice 3 (Ken 2026-11-29: councils "decide if they need to mine or trade more"): a council
-- may commission miners or freighters from its own yards (libraries/jobs.xml aic_rebuild_<realm>_miner / _trader, the five realms
-- whose base-game jobs prove they field them); same lane and receipt as commission_warships.
AI_Influence.STRAT_ECON_COMMISSION = { price = 1500000, maxCount = 3, cooldownH = 24,
    realms = { antigone = true, argon = true, holyorder = true, paranid = true, teladi = true } }
function AI_Influence.StratEconCommissionOffer(fac, pic, st, now, role)
    local C = AI_Influence.STRAT_ECON_COMMISSION
    if not AI_Influence.TREASURY_ENABLED or not C.realms[fac] or type(pic) ~= "table" or (tonumber(pic.yards) or 0) < 1 then return nil end
    local last = st and st.commission and st.commission[fac .. ":" .. role]
    if last and now - last < C.cooldownH * 3600 then return nil end
    if not (AI_Influence.TreasuryPower and AI_Influence.TreasuryPic and AI_Influence.TreasuryEntry) then return nil end
    local entry = AI_Influence.TreasuryEntry(fac)
    if type(entry) ~= "table" or entry.r == nil then return nil end
    local okP, power = pcall(AI_Influence.TreasuryPower, AI_Influence.TreasuryPic(fac), AI_Influence._strat, entry)
    power = okP and tonumber(power) or 0
    if power < C.price then return nil end
    local count = math.max(1, math.min(C.maxCount, math.floor(power / C.price)))
    local short = math.floor(tonumber(pic.short) or 0)
    local why = (short > 0) and (" - " .. short .. " of your stations lack the resources they need") or ""
    local kind = (role == "miner") and "commission_miners" or "commission_freighters"
    local what = (role == "miner") and ((count == 1) and "a mining ship" or (count .. " mining ships"))
                                    or ((count == 1) and "a freighter" or (count .. " freighters"))
    return { kind = kind, target = "self", size = role, count = count, cost = count * C.price,
             text = "commission " .. what .. " from your own shipyards for about " .. (count * C.price) .. " Cr from your treasury" .. why }
end

-- CLAUDE (Gemini offline) build 995, #179 S3+S4 (Ken 2026-11-29: a realm that finds "the rarest material in some sector" blockades
-- it, and "an ally faction could blockade a sector and not let their allies in ... this is more lucrative than our alliance").
-- md/aic_blockade.xml reports each realm's richest OWNED sector from the engine's yield ratings; a council may close it: its own
-- warships hold it and other realms' miners and freighters are turned back home. Mode: 2 = a council may shut out even its allies
-- (greed), 1 = rivals only (allies pass), 0 = no blockades. The SETTINGS row "Realms blockade rich sectors" sets it.
AI_Influence.BLOCKADE = AI_Influence.BLOCKADE or { mode = 2, hours = 12, cooldownH = 24, minRating = 5 }
AI_Influence._blockRich = AI_Influence._blockRich or {}
AI_Influence._blockActive = AI_Influence._blockActive or {}
function AI_Influence.StratBlockadeOffers(fac, pic, st, now)
    local B = AI_Influence.BLOCKADE
    local mode = tonumber(AI_Influence.BLOCKADE.mode) or 0
    local out = {}
    if mode <= 0 or fac == "player" or fac == "xenon" or fac == "khaak" then return out end
    local act = AI_Influence._blockActive[fac]
    if act then
        out[1] = { kind = "lift_blockade", target = "self", sec = act.sec,
                   text = "lift your blockade of " .. tostring(act.sec) .. " (other realms' miners and freighters may come back)" }
        return out
    end
    local rich = AI_Influence._blockRich[fac]
    if type(rich) ~= "table" or (tonumber(rich.r) or 0) < (tonumber(B.minRating) or 5) then return out end
    local last = st and st.blockade and st.blockade[fac]
    if last and now - last < (tonumber(B.cooldownH) or 24) * 3600 then return out end
    if type(pic) == "table" and tonumber(pic.fc) and tonumber(pic.fc) < 2 then return out end   -- no warships to hold it
    local seam = tostring(rich.ware) .. " (yield " .. tostring(rich.r) .. " of 15)"
    out[#out + 1] = { kind = "blockade_sector", target = "self", sec = rich.sec, allies = 0, hours = B.hours,
        text = "blockade " .. tostring(rich.sec) .. " - its " .. seam .. " is the richest seam you hold; your warships turn back"
            .. " other realms' miners and freighters there for " .. B.hours .. " hours (your allies may still pass)" }
    local allies = {}
    for _, a in ipairs((type(pic) == "table" and type(pic.allies) == "table") and pic.allies or {}) do
        if a ~= "player" then allies[#allies + 1] = fname(a) end
    end
    if mode >= 2 and #allies > 0 then
        out[#out + 1] = { kind = "blockade_sector_all", target = "self", sec = rich.sec, allies = 1, hours = B.hours,
            text = "blockade " .. tostring(rich.sec) .. " against EVERY realm, your allies (" .. table.concat(allies, ", ")
                .. ") too - its " .. seam .. " may be worth more to you than their goodwill; they will resent it" }
    end
    return out
end

local function offensiveOfferFor(fac, g, pic, st, now, battles, maxH)
    local mode = AI_Influence.OpordMode and AI_Influence.OpordMode() or 0
    if mode <= 0 then return nil end
    local fr = (battles or AI_Influence.FrontFor) and AI_Influence.StratFront(battles, fac, g, now, maxH) or nil
    if not fr then return nil end
    local oc = AI_Influence.STRAT_OFFENSIVE or { cooldownH = 6, minForce = 3 }
    local minShips = math.max(1, tonumber(oc.minForce) or 3)
    local maxShips = AI_Influence.OpordMaxForce and AI_Influence.OpordMaxForce() or AI_Influence.STRAT_REINFORCE.maxShips
    if maxShips < minShips then minShips = maxShips end
    if pic.fc ~= nil and tonumber(pic.fc) < minShips then return nil end
    if pic.sec ~= nil and tonumber(pic.sec) <= 0 and #(type(pic.allies) == "table" and pic.allies or {}) == 0 then return nil end
    local cdS = (tonumber(oc.cooldownH) or 6) * 3600
    local last = st and st.offensive and st.offensive[fac] and st.offensive[fac][g]
    if last and now - last < cdS then return nil end
    local sh = st and st.offShort and st.offShort[fac]
    if type(sh) == "table" and (tonumber(sh.t) or 0) > 0 and (now - tonumber(sh.t)) < cdS then return nil end
    if type(AI_Influence.OpordCanStartTaskForce) == "function" then
        local canStart = AI_Influence.OpordCanStartTaskForce(fac)
        if not canStart then return nil end
    else
        local activeN = AI_Influence.OpordActive and #(AI_Influence.OpordActive(fac) or {}) or 0
        local perFac = AI_Influence.OPORD_LIMITS and tonumber(AI_Influence.OPORD_LIMITS.perFaction) or 2
        if activeN >= perFac then return nil end
        local allN = AI_Influence.OpordActive and #(AI_Influence.OpordActive() or {}) or 0
        local galCap = AI_Influence.OPORD_LIMITS and tonumber(AI_Influence.OPORD_LIMITS.galaxy) or 8
        if allN >= galCap then return nil end
    end
    local coal = AI_Influence.OpordCoalitionContext and AI_Influence.OpordCoalitionContext(g) or nil
    if mode == 1 then
        if not coal then return nil end
        local wave = AI_Influence.CoalitionActive and AI_Influence.CoalitionActive(g) or nil
        local wPhase = type(wave) == "table" and math.floor(tonumber(wave.phase) or 0) or 0
        local canWar = (wPhase >= 1 and wPhase <= 5)
            and type(AI_Influence.CoalitionWaveCanEscalateToWar) == "function"
            and AI_Influence.CoalitionWaveCanEscalateToWar(g) == true
            and not (type(AI_Influence.CoalitionWarsMode) == "function" and AI_Influence.CoalitionWarsMode() == 0)
        if not canWar then return nil end
    end
    return {
        kind = "launch_offensive",
        target = g,
        sector = fr.sec,
        sm = fr.sm,
        front = fr.name,
        note = fr.note,
        minForce = minShips,
        maxForce = maxShips,
        coalition = coal,
        text = AI_Influence.StratOffensiveText(g, maxShips, minShips),
    }
end

function AI_Influence.StratLegalActions(fac, pic, st, now, battles, gameNow, peaceFacts)
    local out = { { kind = "hold", target = "none" } }
    do   -- build 995 (#179): blockade the realm's richest sector, or lift its blockade
        local okB, bl = pcall(AI_Influence.StratBlockadeOffers, fac, pic, st, now)
        if okB and type(bl) == "table" then for _, m in ipairs(bl) do out[#out + 1] = m end end
    end
    for _, role in ipairs({ "miner", "trader" }) do   -- build 993 (#79): mine or trade more
        local okE, em = pcall(AI_Influence.StratEconCommissionOffer, fac, pic, st, now, role)
        if okE and em then out[#out + 1] = em end
    end
    do   -- build 991 (#79): the budget move
        local okC, cm = pcall(AI_Influence.StratCommissionOffer, fac, pic, st, now)
        if okC and cm then out[#out + 1] = cm end
    end
    if type(pic) ~= "table" then return out end
    -- #798 a realm whose relations the game LOCKED still answers for its oath: vassalage itself locks the vassal's
    -- relations, so this early return used to leave every vassal 'hold' as its only move - it could never renounce
    -- (live: Hatikvah's council, '1 legal moves'). Bare relation moves stay locked; existing commitments can still be answered.
    if pic.locked then
        if AI_Influence.AssocLegal then pcall(AI_Influence.AssocLegal, out, fac, pic, st, now) end
        -- F1 review: terms carried to a realm whose relations the game locks (a vassal, the Buccaneers) are still its council's
        -- to answer - a trade, not a relation move (aic_negsign.lua); else the player waits a day for an answer that never comes
        if AI_Influence.NegCouncilLegal then pcall(AI_Influence.NegCouncilLegal, out, fac, pic, st, now) end
        if AI_Influence.TreatyLegal then AI_Influence.TreatyLegal(out,fac,pic,st) end
        return out
    end
    local ttl = AI_Influence.STRAT_OFFER_TTL
    local ids = {}
    for g in pairs(pic.rels or {}) do if g ~= fac and not NEVER[g] and not pic.relLocked[g] then ids[#ids + 1] = g end end
    table.sort(ids)
    local ult = (st and st.ult and st.ult[fac]) or {}
    local cb, standing = AI_Influence.StratCasusBelli(st and st.griev and st.griev[fac])   -- #610 S1 a war needs a reason
    -- #898 SPEC-898 the DATED reasons for war (the grounds ledger, newest first): code no longer picks one by a hidden weight - the
    -- ultimatum's line lists every eligible one (at most 3) and carries their keys, used up when it is applied. A reason an earlier
    -- ultimatum already used (wUsed) still stands behind the war that ultimatum may lead to.
    local dated, datedAny, datedHk = {}, {}, {}
    local maxR = (type(AI_Influence.HARMS) == "table" and tonumber(AI_Influence.HARMS.MAX_REASONS)) or 3
    for _, gv in ipairs((st and st.griev and st.griev[fac]) or {}) do
        if type(gv) == "table" and gv.dated and gv.against then
            datedAny[gv.against] = datedAny[gv.against] or gv.text
            if gv.hk then datedHk[tostring(gv.hk)] = gv.text end
            if not gv.wUsed then
                local dd = dated[gv.against] or { reasons = {}, hks = {} }
                if #dd.reasons < maxR then
                    dd.reasons[#dd.reasons + 1] = gv.text
                    dd.hks[#dd.hks + 1] = gv.hk
                    dd.sector = dd.sector or gv.sector
                end
                dated[gv.against] = dd
            end
        end
    end
    local function offer(book, from, to)   -- a standing offer from -> to, or nil (old saves stored a bare time)
        if st and st.pend and st.pend[book .. "|" .. tostring(from) .. "|" .. tostring(to)] then return nil end   -- #850 still on its way
        local o = st and st[book] and st[book][from] and st[book][from][to]
        if type(o) == "number" then o = { t = o } end
        local stamp = type(o) == "table" and tonumber(o.t)
        if stamp and now - stamp <= ttl then return o end
        return nil
    end
    local excluded = pic.relExcluded or {}
    for _, g in ipairs(ids) do
        local r = pic.rels[g]
        -- #76 a reply-dependent offer (peace, reparations, alliance) needs a seated council whose relations are not locked
        local council = (AI_Influence._strat and AI_Influence._strat[g]) or (st and st.prev and st.prev[g])
        local canAnswer = council and not council.locked
        -- #608 X4's ranges: at war = killmilitary (<= -0.1, warships fight); -0.5 called real wars "peace"
        if r <= AI_Influence.REL.WAR then
            if not excluded[g] then
                -- A peace offer needs a recipient who can answer. Surrender takes effect directly.
                if canAnswer and not pendingProposal(fac, "seek_peace", g, st, now) then
                    out[#out + 1] = { kind = "seek_peace", target = g }
                    -- #592 S4 terms: peace if THEY pay; or surrender (peace now, WE pay) - the amount is the leader's own
                    out[#out + 1] = { kind = "demand_reparations", target = g }
                end
                local clock = gameNow or now
                local unlock = peaceLockUntil(st, fac, g, clock)
                if not unlock then
                    out[#out + 1] = { kind = "surrender", target = g }
                    local po = offer("peace", g, fac)
                    if po then out[#out + 1] = { kind = "accept_peace", target = g, amount = po.amount, payer = po.payer } end
                elseif peaceFacts then
                    local name = fname(g)
                    local minutes = math.ceil((unlock - clock) / 60)
                    local span = minutes == 1 and "1 minute" or (minutes .. " minutes")
                    local fact = "The six-hour peace restriction with " .. name .. " is due to lift in " .. span
                        .. ". Neither side can accept peace or surrender while it applies."
                    local po = offer("peace", g, fac)
                    if po then
                        fact = fact .. " " .. name .. " has already offered you peace"
                        if po.amount and (po.payer == fac or po.payer == g) then
                            fact = fact .. (po.payer == fac and " if you pay them " or " if they pay you ") .. po.amount .. " Cr"
                        end
                        fact = fact .. ". You can consider those terms once the restriction lifts if the offer still stands."
                    end
                    peaceFacts[#peaceFacts + 1] = fact
                end
            end
            -- #766 reserves to the front: only with the setting on, only where the two have actually fought, not twice running
            local rc = AI_Influence.STRAT_REINFORCE
            if AI_Influence.STRAT_CFG.reinforce and (battles or AI_Influence.FrontFor) then   -- #766e/#84 a front from losses too
                local fr = AI_Influence.StratFront(battles, fac, g, now, rc.frontH)
                local last = st and st.reinf and st.reinf[fac] and st.reinf[fac][g]
                -- CLAUDE (Codex paused) 544: a realm whose last order to reinforce found no reserves is not offered the move again,
                -- against any enemy, until the cooldown passes (live: 5 of 12 record rows were "no spare warships behind the front")
                local dry = st and st.reinf and st.reinf[fac] and st.reinf[fac]._dry   -- kept beside the per-enemy stamps: saved with them
                if fr and not (last and now - last < rc.cooldownH * 3600) and not (dry and now - dry < rc.cooldownH * 3600) then
                    out[#out + 1] = { kind = "reinforce_front", target = g, sector = fr.sec, sm = fr.sm, front = fr.name, note = fr.note,
                                      text = AI_Influence.StratReinforceText(g) }
                end
            end
            local off = offensiveOfferFor(fac, g, pic, st, now, battles, rc.frontH)
            if off then out[#out + 1] = off end
        elseif not excluded[g] then
            -- #592 S4 alliances: offer to a friend; accept a standing offer; break an alliance
            if canAnswer and r >= 0.125 and r < 0.5 and not pendingProposal(fac, "offer_alliance", g, st, now) then out[#out + 1] = { kind = "offer_alliance", target = g } end
            if r >= -0.125 and r < 0.5 and offer("alliance", g, fac) then out[#out + 1] = { kind = "accept_alliance", target = g } end
            if r >= 0.5 then out[#out + 1] = { kind = "break_alliance", target = g } end
            if r >= 0.5 then   -- build 992 (#79): aid to an ally
                local okA, aid = pcall(AI_Influence.StratAidOffer, fac, g, st, now)
                if okA and aid then
                    aid.text = string.format("send %s aid of %s Cr from your treasury (their council decides how to use it)", fname(g), aid.amount)
                    out[#out + 1] = aid
                end
            end
            if r > -0.09 then out[#out + 1] = { kind = "denounce", target = g } end
            local wcb = (not (cb[g] or dated[g])) and AI_Influence.ClaimsGrievance and AI_Influence.ClaimsGrievance(fac, g, now) or nil   -- CLAUDE SPEC-MIDDLEMAN P2: a believed word, unproven (aic_claims.lua)
            -- staged (D3): war only on someone this leader already gave an ultimatum, at an earlier council
            -- #710 (GH #51 P2.2) ...and only while the reason still stands: the casus belli is recomputed from this council's
            -- grievances, so a withdrawn grievance or a fulfilled ultimatum leaves a stale war proposal off the list
            -- #898 fix pass (laws review #4): an ultimatum given over dated reasons keeps them (aic_harms.lua HarmsUltGet); the war cites
            -- exactly those that still stand, dated now - never a newer harm the ultimatum did not name
            local ur = AI_Influence.HarmsUltGet and AI_Influence.HarmsUltGet(fac, g) or nil
            if ur and ult[g] and tonumber(ur.t) ~= tonumber(ult[g]) then ur = nil end
            local receipt = receivedUltimatum(st, fac, g)
            local grounds = (receipt and receipt.hks) or (ur and ur.hks)
            local warCb = datedAny[g] or cb[g] or wcb   -- wcb: CLAUDE SPEC-MIDDLEMAN P2
            if grounds then
                local urTx = {}
                for _, k in ipairs(grounds) do if datedHk[tostring(k)] then urTx[#urTx + 1] = datedHk[tostring(k)] end end
                warCb = (#urTx > 0) and table.concat(urTx, "; ") or nil
            elseif receipt and receipt.ground then
                warCb = nil
                if receipt.ground == "claim" then
                    local claim = AI_Influence.ClaimsGrievance and AI_Influence.ClaimsGrievance(fac, g, now)
                    if claim == receipt.groundText then warCb = claim end
                else
                    for _, reason in ipairs((st.griev or {})[fac] or {}) do
                        if not reason.dated and reason.against == g and reason.kind == receipt.ground
                            and reason.sector == receipt.sector and (reason.kind ~= "ally" or reason.text == receipt.groundText) then
                            warCb = reason.text
                            break
                        end
                    end
                end
            end
            local deadline = AI_Influence.StratUltimatumDeadline(st, fac, g)
            if deadline and (gameNow or now) >= deadline and r < 0 and warCb and not (st and st.pend and st.pend["ult|" .. fac .. "|" .. g]) then
                out[#out + 1] = { kind = "declare_war", target = g, cb = warCb, hks = grounds,
                    deadline = deadline, ultimatum = receipt.issued }
            elseif r < 0.125 and (cb[g] or dated[g] or wcb) and not pendingProposal(fac, "ultimatum", g, st, now, gameNow) then
                local dd, sd = dated[g], standing[g]   -- #898 dated reasons first
                out[#out + 1] = { kind = "ultimatum", target = g, cb = dd and table.concat(dd.reasons, "; ") or cb[g] or wcb, reasons = dd and dd.reasons or nil,
                                  hks = dd and dd.hks or nil, goalSector = dd and dd.sector or nil,
                                  ground = not dd and (sd and sd.kind or "claim") or nil, groundSector = not dd and sd and sd.sector or nil }
            end
        end
    end
    if AI_Influence.RumourLegal then pcall(AI_Influence.RumourLegal, out, fac, pic, st, now) end   -- CLAUDE W1c: a covert story (aic_rumours.lua)
    -- #721 (GH #45 P1) the PLAYER is a party to peace, and only to peace (D1 still keeps him off every other move): a
    -- standing offer he made while the two are at war is answered at this council - accepted or refused, the leader's call
    local pp = offer("peace", "player", fac)
    if pp and not excluded.player and pic.relp and pic.relp <= AI_Influence.REL.WAR then
        out[#out + 1] = { kind = "accept_peace", target = "player", said = pp.said, via = pp.via,
                          amount = tonumber(pp.amount), payer = tonumber(pp.amount) and "player" or nil }   -- CLAUDE (Gemini offline) PEACE-1 s2: his own sum is the terms
        out[#out + 1] = { kind = "refuse_peace", target = "player", said = pp.said, via = pp.via }
        if AI_Influence.PeaceTermsLegal then pcall(AI_Influence.PeaceTermsLegal, out, fac, pp) end   -- CLAUDE (Gemini offline) PEACE-1 s2: peace ON PAYMENT (aic_peacepay.lua)
    end
    -- #190 §5.4 safe default: offensive against player-owned frontier legal ONLY at open war + active front + m_opordOps
    if not excluded.player and not (pic.relLocked and pic.relLocked.player) and pic.relp and pic.relp <= AI_Influence.REL.WAR then
        local offP = offensiveOfferFor(fac, "player", pic, st, now, battles, AI_Influence.STRAT_REINFORCE.frontH)
        if offP then out[#out + 1] = offP end
    end
    -- #788 SPEC-4X-POWER-01 C: the player's protection - accept/refuse his proposal, or renounce an oath (aic_assoc.lua)
    if AI_Influence.AssocLegal then pcall(AI_Influence.AssocLegal, out, fac, pic, st, now) end
    -- F1 (Ken 2026-10-27) terms the player agreed at the table with someone who cannot sign, carried to this council (aic_negsign.lua)
    if AI_Influence.NegCouncilLegal then pcall(AI_Influence.NegCouncilLegal, out, fac, pic, st, now) end
    -- #890 SPEC-890 trade and sanctions (aic_econ.lua): warn, impose, tighten, lift; comply or defy. Never for a locked realm.
    if AI_Influence.EconLegal then AI_Influence.EconLegal(out, fac, pic, st, now) end
    if AI_Influence.InKindLegal then AI_Influence.InKindLegal(out, fac, pic) end
    if AI_Influence.TreatyLegal then AI_Influence.TreatyLegal(out,fac,pic,st,now) end -- CODEX ACCORDS A1
    return out
end

local KIND_TEXT = {
    hold = "hold - no diplomatic move now",
    denounce = "denounce %s (relations worsen a little; no war)",
    ultimatum = "issue an ultimatum to %s (relations become hostile; war becomes possible at a LATER council)",
    declare_war = "declare war on %s (open war; your fleets will attack theirs)",
    seek_peace = "offer peace to %s (they decide at their own council)",
    accept_peace = "accept %s's offer of peace (the war ends)",
    refuse_peace = "refuse %s's offer of peace (the war goes on; they are told)",
    demand_reparations = "offer %s peace IF they pay you reparations - name the amount (they decide at their own council)",
    surrender = "surrender to %s: the war ends now and YOU pay them reparations - name the amount",
    offer_alliance = "offer %s an alliance (they decide at their own council)",
    accept_alliance = "accept %s's offer of an alliance (relations become allied)",
    break_alliance = "break your alliance with %s (relations cool to friendly)",
    accept_protection = "accept %s's protection: your realm becomes their tributary",   -- #788
    offer_protection = "offer %s your protection: they would become your tributary (they decide at their own council)",   -- #797
    refuse_protection = "refuse %s's protection",
    renounce_protection = "renounce your oath to %s: your realm stands alone again (relations cool to friendly)",
    commission_warships = "commission warships from your own shipyards, paid from your treasury",   -- build 991 (#79)
    aid_ally = "send %s aid from your treasury",   -- build 992 (#79)
    commission_miners = "commission mining ships from your own shipyards, paid from your treasury",   -- build 993 (#79)
    commission_freighters = "commission freighters from your own shipyards, paid from your treasury",   -- build 993 (#79)
    blockade_sector = "blockade your richest sector against other realms' miners and freighters",   -- build 995 (#179)
    blockade_sector_all = "blockade your richest sector against every realm, your allies too",   -- build 995 (#179)
    lift_blockade = "lift your blockade",   -- build 995 (#179)
    reinforce_front = "send up to " .. AI_Influence.STRAT_REINFORCE.maxShips .. " spare warships from your quiet rear sectors to the front against %s (every rear sector keeps a garrison; borrowed ships return when the war ends)",
    launch_offensive = "muster spare warships at a friendly staging sector and launch an offensive against %s (every sector keeps a garrison; surviving hulls return after the strike or peace)",
}
AI_Influence.STRAT_AMOUNT = { min = 300000, max = 30000000 }   -- reparations named by a leader, in credits
local AMOUNT_KINDS = { demand_reparations = true, surrender = true }

-- #716 (GH #44 NK3a, Ken: "this should enable factions to better plan their attacks and their economy") what the
-- realm's own intelligence holds - its agents' harvests, turned officers, bought intel - each with credibility and age.
-- Planning with it is the leader's choice; it is never stated as certain beyond its credibility.
function AI_Influence.StratIntelBlock(fac, ledger, now)
    local L = {}
    local rows = {}
    for _, e in ipairs(type(ledger) == "table" and ledger or {}) do
        if type(e) == "table" and tostring(e.tt or "") ~= "" then
            -- CODEX DEC-118 H2: OFF/unknown preserves records but does not brief the council on World-secret receipts.
            if e.worldSecret ~= true or (AI_Influence.KnowWorldIntelText and AI_Influence.KnowWorldIntelText(e, fac)) then rows[#rows + 1] = e end
        end
    end
    -- #883 what matters first: the commander's own words to its officers, what a turned officer gave up and its agents' high
    -- reads outrank refreshed routine surveillance (its 5 slots filled with re-read surveys and high-value intel never reached
    -- the council); newest first among equals
    local function weight(e)
        local how = tostring(e.how or "")
        if e.worldSecret == true then return 4 end -- CODEX DEC-118 H2: same existing knower weight, never a forced move.
        if how == "turned knower" or how:find("^the commander") then return 4 end
        if how == "agent" and tostring(e.tier or "") == "high" then return 3 end
        if how:find("^leaked") or how == "bought" or how == "agent" then return 2 end
        return 1
    end
    -- ...and it ages: a day of age costs one weight step, so an old briefing cannot hold the council's slots for ever (#883 review)
    local function score(e) return weight(e) * 24 - math.max(0, (tonumber(now) or 0) - (tonumber(e.d) or 0)) end
    table.sort(rows, function(a, b)
        local sa, sb = score(a), score(b)
        if sa ~= sb then return sa > sb end
        return (tonumber(a.d) or 0) > (tonumber(b.d) or 0)
    end)
    -- CODEX C5: keep whole reports, including final qualifications. The existing
    -- first-five ranking window stays; reports that do not fit remain in storage.
    local header = "\nWHAT YOUR INTELLIGENCE HOLDS (your agents' and informants' reports - they can be stale or wrong; weigh them by credibility and age):\n"
    local function heldNotice(n)
        return "\n" .. n .. " high-priority reports remain in your intelligence records; their contents were not included here."
    end
    local pack = { included = {}, reason = {}, limit = 4096, used = 0 }
    rows._whole = pack
    AI_Influence._stratIntelRanked = rows   -- #912 C5d-0 the ranked rows, for the briefing record (council.intel's render)
    local candidates, total = {}, 0
    for i = 1, math.min(5, #rows) do
        local e = rows[i]
        local age = math.max(0, (tonumber(now) or 0) - (tonumber(e.d) or 0))
        local about = (tostring(e.src or "") == "player") and "the player" or fname(tostring(e.src or "?"))
        local left = "- about " .. about .. ": "
        local body = (e.worldSecret == true and AI_Influence.KnowWorldIntelText(e, fac))
            or (AI_Influence.IntelText and AI_Influence.IntelText(e)) or tostring(e.tt)
        local right = " [credibility " .. tostring(tonumber(e.cred) or 50) .. ", " .. age .. " h old, "
            .. ((AI_Influence.IntelVia and AI_Influence.IntelVia(e, "faction")) or tostring(e.how or "")) .. "]"
        local size = #left + #body + #right
        candidates[i] = { left = left, body = body, right = right, size = size }
        total = total + size + ((i > 1) and 1 or 0)
    end
    local room, held = pack.limit - #header, 0
    if total > room then room = room - #heldNotice(5) end
    for i, e in ipairs(rows) do
        if i > 5 then
            pack.reason[i] = "not among the 5"
        else
            local c = candidates[i]
            local size = c.size + ((#L > 0) and 1 or 0)
            if pack.used + size <= room then
                L[#L + 1], pack.included[i], pack.used = c.left .. c.body .. c.right, true, pack.used + size
            else
                held = held + 1
                pack.reason[i] = "whole report did not fit the briefing"
            end
        end
    end
    if #rows == 0 then return "" end
    return header .. table.concat(L, "\n") .. ((held > 0) and heldNotice(held) or "")
    -- END CODEX C5
end
-- DEC-159: the same private evidence rule applies to councils and intelligence sittings.
-- Capture only own-realm facts available when the decision is briefed.
if AI_Influence.STRAT_HOLD_EVIDENCE == nil then AI_Influence.STRAT_HOLD_EVIDENCE = true end

local function holdReasonKey(reason)
    return tostring(reason or ""):sub(1, 160):lower():gsub("[%p%s]+", " "):match("^%s*(.-)%s*$")
end

function AI_Influence.StratHoldReview(previous, pic, pressure)
    if AI_Influence.STRAT_HOLD_EVIDENCE == false then return nil end
    local sample = { losses = tonumber(pic and pic.ltot), pressure = tonumber(pressure) }
    if type(previous) ~= "table" then return { sample = sample } end

    local lines = {}
    local losses = tonumber(previous.losses)
    if not losses or not sample.losses or sample.losses < losses then
        lines[#lines + 1] = "There is no comparable fighting-ship loss count for the period."
    elseif sample.losses > losses then
        lines[#lines + 1] = "Our fighting-ship tallies recorded drops totaling " .. tostring(sample.losses - losses) .. " since we held."
    end
    local wars = {}
    for _, war in ipairs((pic and pic.wars) or {}) do
        if war.enemy then wars[#wars + 1] = fname(war.enemy) end
    end
    table.sort(wars)
    if #wars > 0 then
        lines[#lines + 1] = "Wars still on the current record: " .. table.concat(wars, ", ", 1, math.min(#wars, 4)) .. "."
    end
    local oldPressure = tonumber(previous.pressure)
    if oldPressure and sample.pressure and sample.pressure > oldPressure then
        lines[#lines + 1] = "The matter has grown more urgent since we held."
    end
    if #lines == 0 then lines[1] = "These reports show no additional change since we held." end

    local reason = tostring(previous.reason or ""):sub(1, 160):gsub("%c", " ")
    local brief = "\nSINCE WE HELD: " .. table.concat(lines, " ")
    if reason ~= "" then brief = brief .. " Our previous reason was recorded as: " .. reason .. "." end
    brief = brief .. " Holding again is allowed. If you hold, give a fresh reason based on the current facts or say what you are waiting to learn."
    return { sample = sample, brief = brief, reasonKey = holdReasonKey(reason) }
end

function AI_Influence.StratHoldReasonAllowed(review, reason)
    if not review or review.reasonKey == nil then return true end
    local key = holdReasonKey(reason)
    return #key >= 8 and key ~= review.reasonKey
end

function AI_Influence.StratCouncilPrompt(fac, pic, reasons, legal, review, peaceFacts)
    -- #912 M2 the council's decision environment is COMPILED (the plan, AI_Influence.PLANS.council, at the end of this file):
    -- the same words in the same order (tools/councilgate_test.py)
    local T = { fac = fac, pic = pic, reasons = reasons, legal = legal, holdReview = review, peaceFacts = peaceFacts,
        token = tostring(fac), ctx = { role = "council", real_facid = tostring(fac) } }
    if not (AI_Influence.CompileDecisionEnvironment and AI_Influence.PROVIDERS and AI_Influence.PROVIDERS["council.identity"]) then
        log("COUNCIL built without the compiler (aic_compiler.lua not loaded) - the same words, no briefing record")
        return AI_Influence.StratCouncilDirect(T)
    end
    local env = AI_Influence.CompileDecisionEnvironment({ mode = "council", T = T })
    return (env and env.system) or ""
end

-- the leader's decision, validated against the list he was given; nil = malformed (re-ask once, then hold - never decided for him).
-- #590s floor-model shapes are READ, never guessed (live, GPT-OSS: "action":"ultimatum antigone","target":"Antigone Republic"):
-- an id written into the action, or the target given by its DISPLAY name, both resolve to a listed move - and if the two
-- name different factions the answer is rejected, not reconciled.
function AI_Influence.StratCouncilAnswer(reply, legal)
    local t = tostring(reply or "")
    local decoded = (AI_Influence.DecodeJsonLoose and AI_Influence.DecodeJsonLoose(t))
        or (AI_Influence.DecodeJsonObject and AI_Influence.DecodeJsonObject(t)) or nil
    if type(decoded) ~= "table" then decoded = nil end
    local a = (decoded and type(decoded.action) == "string") and decoded.action or t:match('"action"%s*:%s*"([^"]+)"')
    if not a then return nil end
    a = a:lower():gsub("^%s+", ""):gsub("%s+$", "")
    if a:find("[|/]") then return nil end
    a = a:gsub("[%.!,;:]+$", "")
    local inAct
    local k, rest = a:match("^([%a_]+)%s+(.+)$")
    if k then a, inAct = k, rest:gsub("^%s+", ""):gsub("%s+$", ""):gsub("[%.!,;:]+$", "") end
    local tf = ((decoded and type(decoded.target) == "string") and decoded.target or t:match('"target"%s*:%s*"([^"]*)"') or ""):lower():gsub("^%s+", ""):gsub("%s+$", ""):gsub("[%.!,;:]+$", "")
    local function resolve(txt)
        if not txt or txt == "" or txt == "none" then return nil end
        for _, x in ipairs(legal or {}) do
            if x.target ~= "none" and (txt == x.target or txt == tostring(fname(x.target)):lower()) then return x.target end
        end
        return "?" .. txt
    end
    local t1, t2 = resolve(inAct), resolve(tf)
    if t1 and t2 and t1 ~= t2 then return nil end
    local tg = t1 or t2 or "none"
    -- C-BLUFF-1 a declared bluff (only with "Councils may bluff" ON; nil when OFF)
    local bluffD = nil
    if AI_Influence.COUNCIL_BLUFF ~= false then
        if decoded and decoded.bluff ~= nil then
            bluffD = (decoded.bluff == true or tostring(decoded.bluff):lower() == "true")
        else
            bluffD = ((t:match('"bluff"%s*:%s*"?(%a+)"?') or ""):lower() == "true")
        end
    end
    for _, x in ipairs(legal or {}) do
        if x.kind == a and (x.target == tg or a == "hold") then
            local amt
            if AMOUNT_KINDS[a] then
                local rawAmt = decoded and decoded.amount or nil
                amt = tonumber(rawAmt) or tonumber(tostring(rawAmt or ""):match("([%d%.]+)")) or tonumber(t:match('"amount"%s*:%s*"?([%d%.]+)'))
                if not amt or amt <= 0 then return nil end   -- the leader names the price; we never name it for him
                amt = math.floor(math.max(AI_Influence.STRAT_AMOUNT.min, math.min(AI_Influence.STRAT_AMOUNT.max, amt)))
            end
            -- Read valid JSON prose before the legacy fallback so an escaped quote cannot end a statement early.
            local function prose(name)
                if decoded then
                    local value = decoded[name]
                    return type(value) == "string" and value or nil
                end
                return t:match('"' .. name .. '"%s*:%s*"([^"]*)"')
            end
            local holdReason = prose("hold_reason")
            return { kind = a, target = x.target, amount = amt or x.amount, payer = x.payer, assessment = prose("assessment") or "", bluff = bluffD,
                     posture = (prose("posture") or ""):lower(), statement = prose("statement") or "",
                     holdReason = (holdReason and holdReason ~= "") and holdReason or nil,
                     dissent = (function() local v = prose("dissent") return (v and v ~= "") and v or nil end)(),   -- 542 E3
                     story = prose("story"), among = prose("among") }   -- CLAUDE W1c: only spread_rumour reads them
        end
    end
    return nil
end

-- engagement (Bannerlord kingdom_engagement): a move aimed at someone puts pressure on THEM to answer
-- #590t an ultimatum or a peace offer DEMANDS an answer: above the threshold, so the target convenes at the next census
-- (live: 45 left Antigone silent after Split's ultimatum). A denunciation only adds weight.
AI_Influence.STRAT_ENGAGE = { denounce = 15, ultimatum = 60, declare_war = 0, seek_peace = 60, accept_peace = 0, refuse_peace = 0,
                               demand_reparations = 60, offer_alliance = 60, surrender = 0, accept_alliance = 0, break_alliance = 30,
                               offer_protection = 60, propose_accord = 60 }   -- #797 an offer of protection demands an answer

-- ---------------------------------------------------------------- #610 SPEC-608 S1 GRIEVANCES AND CLAIMS (casus belli)
-- The 4X pillars as REASONS a leader can name: Expand (a sector they took from us), Exterminate (old enmity, a lore rivalry,
-- an ally they fight, a spy scandal), Explore/Exploit (a weak neighbour already at war elsewhere). Facts from the census and
-- the world-event ledger only. Each is pressure (WHO sits down) and a casus belli the council may cite; an ultimatum needs
-- one. Weights are per census and decay with the rest of the pressure (x0.8), capped per census.
AI_Influence.STRAT_RIVALS = {   -- X4 lore, sorted pair keys
    ["argon|terran"] = "the Terran attack on the Torus, the Argon Federation's great wound",
    ["holyorder|paranid"] = "the schism: the Holy Order of the Pontifex calls the Godrealm's rulers apostates",
    ["freesplit|split"] = "the Split civil war between the Zyarth Patriarchy and the Free Families",
    ["boron|split"] = "the Split's old wars against the Boron",
    ["antigone|argon"] = "the Antigone Republic's secession from the Argon Federation",
}
AI_Influence.GRIEVANCE_W = { enmity = 2, rival = 2, sector = 12, scandal = 8, ally = 4, opportunity = 3,
                             claim = 6, encroach = 2, foothold = 2, station = 10, max = 10, maxDated = 6 }   -- #898 maxDated: its own cap
-- #611 S4 EXPAND: presence thresholds (stations) before it is a grievance or a foothold worth naming
AI_Influence.PRESENCE_MIN = 3
function AI_Influence.StratGrievances(fac, strat, evts, day, claims)
    local out, W, R = {}, AI_Influence.GRIEVANCE_W, AI_Influence.REL
    local pic = type(strat) == "table" and strat[fac] or nil
    if type(pic) ~= "table" then return out end
    -- #898 dated reasons (the ledger) and standing grievances each have their own cap, and every one left out is said
    local nDated, nStanding, dropped = 0, 0, 0
    local function add(g, kind, text, sector, extra)
        local isDated = type(extra) == "table" and extra.dated
        if isDated then
            if nDated >= (tonumber(W.maxDated) or 6) then dropped = dropped + 1 return end
            nDated = nDated + 1
        else
            if nStanding >= W.max then dropped = dropped + 1 return end
            nStanding = nStanding + 1
        end
        local e = { against = g, kind = kind, text = text, w = W[kind] or 0, sector = sector }
        if type(extra) == "table" then for k, v in pairs(extra) do e[k] = v end end
        out[#out + 1] = e
    end
    local fresh = {}   -- sectors already named by a fresh loss (a dated reason), so the standing claim is not doubled
    if AI_Influence.HarmsWarReasons then
        -- #898 the grounds ledger (aic_harms.lua): dated reasons for war with their keys; NOTHING dated while it is being read (a
        -- false "none" is worse than silence); a reader error falls back to the standing grievances, said
        if AI_Influence.HarmsReady and AI_Influence.HarmsReady() then
            local okR, rs = pcall(AI_Influence.HarmsWarReasons, fac)
            if okR and type(rs) == "table" then
                for _, x in ipairs(rs) do
                    if strat[x.against] then
                        if x.sector then fresh[x.sector] = true end
                        add(x.against, x.kind, x.text, x.sector, { dated = true, hk = x.hk, t = x.t, wUsed = x.wUsed, w = x.w })
                    end
                end
            elseif not okR and DebugError then DebugError("[AICHAT][HARMS] reader error " .. tostring(rs)) end
        end
        evts = {}   -- the world-event reader below is the fallback only
    end
    -- fallback (#898): aic_harms.lua not running yet - the world-event reader; GameDay stamps are HOURS, the window in hours
    local GH = tonumber(AI_Influence.ECON and rawget(AI_Influence.ECON, "GROUND_H")) or 168
    local function agoH(a) a = math.floor(tonumber(a) or 0); return (a <= 0) and "within the hour" or ((a == 1) and "1 hour ago" or (a .. " hours ago")) end
    for i = #(evts or {}), 1, -1 do
        local e = evts[i]
        local age = (tonumber(day) or 0) - (tonumber(e and e.d) or -999)
        local af, bf = tostring(e and e.af or ""), tostring(e and e.bf or "")
        if e and e.k == "combat" and bf == fac and af ~= "" and af ~= fac and strat[af] and age >= 0 and age <= GH
            and tostring(e.to):find("changed hands", 1, true) then
            local sec = tostring(e.to):match("^(.-) has changed hands")
            if sec then fresh[sec] = true end
            add(af, "sector", fname(af) .. " took " .. (sec or "a sector") .. " from us (" .. agoH(age) .. ")", sec)
        elseif e and e.k == "combat" and bf == fac and af ~= "" and af ~= fac and strat[af] and age >= 0 and age <= GH
            and (tostring(e.to):find(" was destroyed by ", 1, true) or tostring(e.to):find(" was captured by ", 1, true)) then
            -- #619 a shipyard or wharf of ours destroyed or captured (event-driven, the moment it happened)
            local what = tostring(e.to):match("^(.-) was ") or "a strategic station"
            local cap = tostring(e.to):find(" was captured by ", 1, true)
            add(af, "station", fname(af) .. (cap and " captured " or " destroyed ") .. "our " .. what .. " (" .. agoH(age) .. ")")
        elseif e and e.k == "security" and af == fac and bf ~= "" and bf ~= fac and strat[bf] and age >= 0 and age <= GH then
            add(bf, "scandal", "a " .. fname(bf) .. " spy was caught inside our realm (" .. agoH(age) .. ")")
        end
    end
    local gs = {}
    -- #612 a relation the game LOCKS cannot be moved by any council - live, "relations with Duke's Buccaneers are hostile"
    -- (vanilla -0.03, locked) was a grievance for nearly every faction and offered nothing it could act on
    for g in pairs(pic.rels or {}) do if strat[g] and not (pic.relLocked or {})[g] then gs[#gs + 1] = g end end
    table.sort(gs)
    for _, g in ipairs(gs) do
        local r, pg = pic.rels[g], strat[g]
        if r < R.ENEMY and r > R.WAR then add(g, "enmity", "relations with " .. fname(g) .. " are hostile (enemies, not yet at war)") end
        local k = (fac < g) and (fac .. "|" .. g) or (g .. "|" .. fac)
        if AI_Influence.STRAT_RIVALS[k] then add(g, "rival", "historic rivalry with " .. fname(g) .. ": " .. AI_Influence.STRAT_RIVALS[k]) end
        if r < R.FRIEND and tonumber(pg.fc) and tonumber(pic.fc) and pg.fc * 2 <= pic.fc then
            local busy
            for h, rr in pairs(pg.rels or {}) do if h ~= fac and rr <= R.WAR and strat[h] then busy = h break end end
            if busy then add(g, "opportunity", fname(g) .. " is weak (" .. pg.fc .. " warships to our " .. pic.fc .. ") and already at war with " .. fname(busy)) end
        end
    end
    -- #611 S4 standing claims: a sector X took from us and still holds ("that was ours"), from the durable claim ledger
    for sec, c in pairs((claims or {})[fac] or {}) do
        if type(c) == "table" and c.holder and strat[c.holder] and not fresh[sec] then
            add(c.holder, "claim", fname(c.holder) .. " still holds " .. sec .. ", which was ours", sec)
        end
    end
    -- #611 S4 presence: their stations inside our space; our foothold inside theirs (not against friends)
    for _, g in ipairs(gs) do
        local n = (pic.fst or {})[g]
        if n and n >= AI_Influence.PRESENCE_MIN and (pic.rels[g] or 0) < R.FRIEND then
            add(g, "encroach", fname(g) .. " has " .. n .. " stations inside our sectors")
        end
        local o = (pic.ost or {})[g]
        if o and o.n >= AI_Influence.PRESENCE_MIN and (pic.rels[g] or 0) < R.FRIEND then
            add(g, "foothold", "we have " .. o.n .. " stations in " .. fname(g) .. " space, among them in " .. tostring(o.sec), o.sec)
        end
    end
    for _, a in ipairs(pic.allies or {}) do
        local pa = strat[a]
        if type(pa) == "table" then
            for g, rr in pairs(pa.rels or {}) do
                if g ~= fac and strat[g] and rr <= R.WAR and (pic.rels[g] or 0) > R.WAR then
                    add(g, "ally", "our ally " .. fname(a) .. " is at war with " .. fname(g))
                end
            end
        end
    end
    if dropped > 0 then log("AIC STRAT GRIEVANCE CAP " .. tostring(fac) .. ": " .. dropped .. " not listed") end   -- #898 side defect 15.3
    return out
end
-- the casus belli a leader may cite against each faction (the strongest grievance)
function AI_Influence.StratCasusBelli(griev)
    local cb, w, gg = {}, {}, {}
    for _, g in ipairs(griev or {}) do
        if g.dated then
            -- #898 a dated reason is never picked by weight: the ultimatum's line lists them all
        elseif not w[g.against] or g.w > w[g.against] then cb[g.against], w[g.against], gg[g.against] = g.text, g.w, g end
    end
    return cb, gg
end

-- ---------------------------------------------------------------- #611 SPEC-608 S4 CLAIMS AND WAR GOALS
-- Research gate "Factions remember the sectors they lost": record only REAL ownership transitions, never invent a loss, no
-- retake AI. A claim is the loser's memory of the sector; it moves to whoever holds the sector next and ends when the
-- claimant takes it back. Whether to fight for it is the council's choice; vanilla factionlogic fights any war it starts.
function AI_Influence.StratClaimFlip(claims, sector, winner, loser, day)
    claims = claims or {}
    if not sector or sector == "" then return claims, nil end
    local note
    for c, list in pairs(claims) do
        if type(list) == "table" and list[sector] then
            if c == winner then list[sector] = nil; note = "retaken by " .. c
            else list[sector].holder = winner end
        end
    end
    if loser and loser ~= "" and loser ~= winner and loser ~= "xenon" and loser ~= "khaak" then
        claims[loser] = claims[loser] or {}
        claims[loser][sector] = { holder = winner, d = day }
    end
    return claims, note
end
function AI_Influence.StratOnWorldEvent(param)
    local p = type(param) == "table" and param or parse(param)
    if p.kind ~= "combat" then return end
    -- #619 a strategic station lost: its owner's leaders must answer now (Bannerlord KingdomEngagement on the event)
    local to = tostring(p.to or "")
    if (to:find(" was destroyed by ", 1, true) or to:find(" was captured by ", 1, true)) and tostring(p.bf or "") ~= "" then
        -- #898 else HarmRecord engages (a loss to unknown hands too) - unless "Realms remember harms" is OFF: then it records nothing
        -- and #619 still calls the owner's council here (fix pass, engine #11)
        local ledgerOn = AI_Influence.HarmsReady and AI_Influence.HarmsReady() and not (type(AI_Influence.HARMS) == "table" and AI_Influence.HARMS.ON == false)
        if not ledgerOn then pcall(AI_Influence.StratEngage, tostring(p.bf), 40, to) end
        return
    end
    local sec = tostring(p.to or ""):match("^(.-) has changed hands")
    if not sec then return end
    local s = AI_Influence._stratSt
    local day = (AI_Influence.GameDay and AI_Influence.GameDay()) or 0
    local note
    s.claims, note = AI_Influence.StratClaimFlip(s.claims, sec, tostring(p.af or ""), tostring(p.bf or ""), day)
    -- a war goal over this sector is settled the moment its claimant holds it again
    for f, goals in pairs(s.goals or {}) do
        for t, gl in pairs(goals) do
            if gl.sector == sec and tostring(p.af or "") == f then goals[t] = nil; log("AIC STRAT WAR GOAL ACHIEVED " .. f .. ": " .. sec) end
        end
    end
    log("AIC STRAT CLAIM " .. sec .. ": " .. tostring(p.bf) .. " -> " .. tostring(p.af) .. (note and (" (" .. note .. ")") or ""))
end
if not AI_Influence._stratWorldWrapped and AI_Influence.OnWorldEvent then
    AI_Influence._stratWorldWrapped = true
    local orig = AI_Influence.OnWorldEvent
    AI_Influence.OnWorldEvent = function(param)
        local r = orig(param)
        pcall(AI_Influence.StratOnWorldEvent, param)
        return r
    end
end
function AI_Influence.StratGoalsText(goals, fac)
    local t = {}
    for target, g in pairs((goals or {})[fac] or {}) do
        if type(g) == "table" and g.sector then t[#t + 1] = "- " .. g.sector .. " from " .. fname(target) .. " (" .. tostring(g.kind) .. ")" end
    end
    table.sort(t)
    return (#t > 0) and ("\nOUR WAR GOALS (what our ultimatums claimed):\n" .. table.concat(t, "\n")) or ""
end

-- Pure diagnostic: retain one entry per warning target and make its distinct demands visible.
function AI_Influence.StratOfferedLine(fac, legal, nBattles, nFronts)
    local ks, warnings = {}, {}
    for _, x in ipairs(legal or {}) do
        local key = x.kind .. ((x.target and x.target ~= "none") and (":" .. x.target) or "") .. (x.sector and ("@" .. x.sector) or "")
        if x.kind == "warn_sanction" then
            local warning = warnings[key]
            if not warning then
                warning = { index = #ks + 1, demands = {}, seen = {} }
                warnings[key] = warning
                ks[#ks + 1] = key
            end
            if x.demand and not warning.seen[x.demand] then
                warning.seen[x.demand] = true
                warning.demands[#warning.demands + 1] = x.demand
            end
        else
            ks[#ks + 1] = key
        end
    end
    for key, warning in pairs(warnings) do
        if #warning.demands > 0 then
            ks[warning.index] = key .. "[" .. table.concat(warning.demands, "|") .. "]"
        end
    end
    return "COUNCIL " .. tostring(fac) .. " offered (" .. tostring(nBattles or 0) .. " battles on record, " .. tostring(nFronts or 0)
        .. " fronts): " .. table.concat(ks, ", ")
end
function AI_Influence.StratOwe(fac,why)
    local s=AI_Influence._stratSt
    if not s or not fac or fac=="" or NEVER[fac] then return false end
    s.owed=s.owed or {};s.owedSeq=(tonumber(s.owedSeq) or 0)+1
    s.owed[fac]={id=fac.."#"..s.owedSeq,why=why,t=(GetCurTime and GetCurTime()) or 0}
    s.queue=s.queue or {};s.queue[fac]=true
    saveSt();return true
end
-- CLAUDE ITERATION-FRICTION-1 #4 (#172 dev toolkit, DEVELOPMENT ONLY - called only from aic_dev.lua, which never ships): seat one
-- realm's council at the next scheduler tick. Its pressure is lifted to the convening threshold and its spacing and the galaxy gap
-- are cleared; NOTHING is added to its reasons, so the council sits with its real picture, real prompt, real dice and its own choice.
-- -> ok, message
function AI_Influence.StratDevConvene(fac)
    local s, cfg = AI_Influence._stratSt, AI_Influence.STRAT_CFG
    fac = tostring(fac or ""):lower()
    if not s or fac == "" or NEVER[fac] then return false, "no such council" end
    if not (AI_Influence._strat and AI_Influence._strat[fac]) then return false, fac .. " has no council picture yet (wait for the census)" end
    if not cfg.enabled then return false, "realm councils are OFF in SETTINGS" end
    s.pressure = s.pressure or {}
    s.pressure[fac] = math.max(tonumber(s.pressure[fac]) or 0, tonumber(cfg.thresh) or 50)
    s.last = s.last or {}
    s.last[fac] = nil
    s.nextAt = 0
    s.queue = s.queue or {}
    s.queue[fac] = true
    saveSt()
    log("AIC STRAT DEV CONVENE " .. fac .. " (dev-seeded: pressure " .. math.floor(s.pressure[fac]) .. ", spacing and gap cleared)")
    return true, "the " .. fac .. " council sits at the next tick (dev-seeded)"
end
local COUNCIL_MAX_TOKENS = 1600
local function councilOptions(fac,parent)
    local s=AI_Influence._stratSt;local owed=s.owed and s.owed[fac]
    return {what=fac,max_tokens=COUNCIL_MAX_TOKENS,ticket=parent,owed=owed and "O2" or nil,offer=owed and owed.id}
end
local function council(fac, reasons, tries, snap, parent)
    local epoch = censusEpoch[fac]
    local s = AI_Influence._stratSt
    local pic = AI_Influence._strat[fac]
    if not pic or not AI_Influence.SendDirect then
        if AI_Influence.LlmRelease then AI_Influence.LlmRelease(parent) end
        return AI_Influence.StratCouncilHeld(fac,snap,"no picture or model")
    end
    local ticket=AI_Influence.LlmAllow and AI_Influence.LlmAllow("councils",councilOptions(fac,parent)) or {}
    if ticket.held then return AI_Influence.StratCouncilHeld(fac,snap,ticket.held) end
    local now = (GetCurTime and GetCurTime()) or 0
    if AI_Influence.BattlesHydrate then pcall(AI_Influence.BattlesHydrate) end   -- #766d
    local peaceFacts = {}
    local legal = AI_Influence.StratLegalActions(fac, pic, s, now, AI_Influence._battles and AI_Influence._battles.list,
        strategyGameTime(now), peaceFacts)   -- #766
    -- #766c the moves he was offered, in the log (live proof: is reinforce_front offered where there is a front?)
    -- #766e ...and the fronts from distress calls on record beside the named battles
    log(AI_Influence.StratOfferedLine(fac, legal, #((AI_Influence._battles and AI_Influence._battles.list) or {}),
        #((AI_Influence._fronts and AI_Influence._fronts.list) or {})))
    local review = AI_Influence.StratHoldReview(s.holds and s.holds[fac], pic, s.pressure[fac] or 0)
    local answered = false -- one actual response may consume this sitting's evidence only once.
    local function sendCouncil(promptText)
        AI_Influence.SendDirect({ { role = "system", content = promptText } },
        { bg = true, max_tokens = COUNCIL_MAX_TOKENS, response_format = { type = "json_object" }, cat = "councils",ticket=ticket }, function(ok, reply, _, err)
        if answered or AI_Influence._stratSt ~= s then return end
        answered = true
        if censusEpoch[fac] ~= epoch then
            return AI_Influence.StratCouncilHeld(fac, snap, "the realm no longer has the same active census")
        end
        -- #906 S1 refused (nobody sat): no re-ask, nothing written to the book, and the scheduler's state comes back - the
        -- grievances stand and the faction sits at a later gap (SPEC-906 3.3, E4)
        if AI_Influence.LlmHeld and AI_Influence.LlmHeld(err) then return AI_Influence.StratCouncilHeld(fac, snap, err) end
        if not ok then return AI_Influence.StratCouncilHeld(fac,snap,err or "no answer") end
        local d = AI_Influence.StratCouncilAnswer(ok and reply or nil, legal)
        -- #890 a trade-and-sanctions move must name its listed demand (and a sum inside its range); else malformed, asked again
        if d and AI_Influence.EconAnswer then d = AI_Influence.EconAnswer(d, ok and reply or nil, legal) end
        if d and AI_Influence.InKindAnswer then d = AI_Influence.InKindAnswer(d, reply, legal) end
        if d and AI_Influence.PeaceTermsAnswer then d = AI_Influence.PeaceTermsAnswer(d, reply, legal) end   -- CLAUDE (Gemini offline) PEACE-1 s2: the price, named in range
        if d and AI_Influence.TreatyCouncilAnswer then d=AI_Influence.TreatyCouncilAnswer(d,reply,legal) end -- CODEX ACCORDS A1
        if d and d.kind == "hold" and not AI_Influence.StratHoldReasonAllowed(review, d.holdReason) then
            log("AIC STRAT HOLD REASON " .. fac .. " missing or repeats the previous reason")
            d = nil
        end
        if not d then
            if (tries or 0) < 1 then
                log("COUNCIL " .. fac .. " answer malformed - asking again: " .. tostring(reply):gsub("%s+", " "):sub(1, 500))
                return council(fac, reasons, (tries or 0) + 1, snap,ticket)
            end
            log("COUNCIL " .. fac .. " HELD - no valid decision after 2 asks (nothing decided for it): " .. tostring(reply):gsub("%s+", " "):sub(1, 500))
            AI_Influence.StratCouncilHeld(fac,snap,"two malformed answers")
            s.last[fac]=now;saveSt()
            if AI_Influence.InfluenceSitting then pcall(AI_Influence.InfluenceSitting, fac, reasons, legal, nil, now) end   -- #847 the book (its own card)
            return
        end
        s.holds = s.holds or {}
        if d.kind == "hold" and review then
            review.sample.reason = (d.holdReason or d.assessment):sub(1, 160)
            s.holds[fac] = review.sample
        else
            s.holds[fac] = nil
        end
        log("AIC STRAT COUNCIL " .. fac .. ": " .. d.kind .. (d.target ~= "none" and (" " .. d.target) or "") .. " | posture " .. d.posture
            .. " | " .. d.assessment:sub(1, 200) .. " | \"" .. d.statement:sub(1, 160) .. "\" (of " .. #legal .. " legal moves)")
        AI_Influence._councilBusy=AI_Influence._councilBusy or {};AI_Influence._councilBusy[fac]=nil
        if snap then
            s.pressure[fac]=math.max(0,(tonumber(s.pressure[fac]) or 0)-(tonumber(snap.pressure) or 0))
            reasonConsume(s, fac, snap)
            if s.rolled and (not s.rollAt or s.rollAt[fac]==snap.rollAt) then s.rolled[fac]=nil end
            if s.owed and s.owed[fac] and s.owed[fac].id==snap.owed then s.owed[fac]=nil end
            finishEmergency(s, fac, snap.emergency)
            s.queue[fac]=((s.owed and s.owed[fac]) or (s.emergency and s.emergency[fac]) or s.pressure[fac]>=AI_Influence.STRAT_CFG.thresh) and true or nil
            local finished = (GetCurTime and GetCurTime()) or now
            s.last[fac]=finished;s.councils[#s.councils+1]=finished
            while #s.councils>24 do table.remove(s.councils,1) end
        end
        -- CODEX N1: the model chose from its earlier menu; a proposal may have arrived meanwhile.
        local decidedAt = (GetCurTime and GetCurTime()) or now
        local gameNow = strategyGameTime(decidedAt)
        local _proposalBad = pendingProposal(fac, d.kind, d.target, s, decidedAt, gameNow)
            or (AI_Influence.TreatyHostileReason and AI_Influence.TreatyHostileReason(fac,d.kind,d.target))
        local war, ultimatum
        if not _proposalBad and (d.kind == "declare_war" or d.kind == "ultimatum") then
            local current = AI_Influence.StratLegalActions(fac, AI_Influence._strat[fac], s, decidedAt, nil, gameNow)
            local offered, stillLegal
            for _, x in ipairs(legal) do if x.kind == d.kind and x.target == d.target then offered = x; break end end
            for _, x in ipairs(current) do
                if x.kind == d.kind and x.target == d.target and offered and x.ultimatum == offered.ultimatum then
                    stillLegal = true
                    if x.kind == "declare_war" then war = x else ultimatum = offered end
                    break
                end
            end
            if not stillLegal then _proposalBad = "the grounds or terms have changed" end
        end
        if (d.kind == "accept_peace" or d.kind == "surrender" or d.kind == "peace_on_payment") and peaceLockUntil(s, fac, d.target, gameNow) then   -- CLAUDE (Gemini offline) PEACE-1 s2
            _proposalBad = "the war is too recent to end"
        end
        if not _proposalBad then
            s.ult, s.peace = s.ult or {}, s.peace or {}
            if d.kind == "ultimatum" then
                s.ult[fac] = s.ult[fac] or {}
                s.ult[fac][d.target] = now
                -- Keep the grounds offered at this sitting while the issue is in transit.
                s.receivedUlt = s.receivedUlt or {}
                s.receivedUlt[fac] = s.receivedUlt[fac] or {}
                s.receivedUlt[fac][d.target] = { issued = now, hks = ultimatum.hks, ground = ultimatum.ground,
                    sector = ultimatum.groundSector, groundText = ultimatum.cb }
                -- #611 S4 an ultimatum that cites a sector claim, a fresh loss or a foothold is a WAR GOAL until settled
                local _, gg = AI_Influence.StratCasusBelli(s.griev and s.griev[fac])
                local g = gg[d.target]
                -- #898 the line the council chose carries its dated reasons' keys: used up now (chain w); the war goal is the sector of
                -- the newest listed reason that has one
                for _, x in ipairs(legal or {}) do
                    if x.kind == "ultimatum" and x.target == d.target and x.hks then
                        if AI_Influence.HarmsUse then pcall(AI_Influence.HarmsUse, x.hks, "w", fac) end
                        if AI_Influence.HarmsUltSet then pcall(AI_Influence.HarmsUltSet, fac, d.target, x.cb, x.hks, now) end   -- #898 laws #4: its reasons, kept
                        if x.goalSector then g = { sector = x.goalSector, kind = "dated" } end
                    end
                end
                if g and g.sector then
                    s.goals = s.goals or {}
                    s.goals[fac] = s.goals[fac] or {}
                    s.goals[fac][d.target] = { sector = g.sector, kind = g.kind, t = now }
                    -- CODEX SPEC754: preserve the source game clock; old saved goals keep UNKNOWN age.
                    if AI_Influence.GameSeconds then
                        local ok,t=pcall(AI_Influence.GameSeconds)
                        if ok and type(t)=="number" and t==t and t>=0 and t<math.huge then s.goals[fac][d.target].observedAt=t end
                    end
                    if AI_Influence.UndertakingGoalObserve then pcall(AI_Influence.UndertakingGoalObserve,fac,d.target) end
                    log("AIC STRAT WAR GOAL " .. fac .. ": " .. g.sector .. " from " .. d.target .. " (" .. g.kind .. ")")
                end
            elseif d.kind == "seek_peace" or d.kind == "demand_reparations" then
                s.peace[fac] = s.peace[fac] or {}
                s.peace[fac][d.target] = { t = now, amount = d.amount, payer = d.amount and d.target or nil }
            elseif d.kind == "offer_alliance" then
                s.alliance = s.alliance or {}
                s.alliance[fac] = s.alliance[fac] or {}
                s.alliance[fac][d.target] = { t = now }
            elseif d.kind == "accept_alliance" and s.alliance and s.alliance[d.target] then
                s.alliance[d.target][fac] = nil
            elseif (d.kind == "accept_peace" or d.kind == "refuse_peace" or d.kind == "peace_on_payment") and s.peace[d.target] then   -- CLAUDE (Gemini offline) PEACE-1 s2
                s.peace[d.target][fac] = nil   -- #721 answered either way
            end
            if (d.kind == "accept_peace" or d.kind == "surrender") and s.goals then
                if s.goals[fac] then s.goals[fac][d.target] = nil end
                if s.goals[d.target] then s.goals[d.target][fac] = nil end
            end
        end -- CODEX N1: a refused duplicate never overwrites standing terms, dates or war grounds.
        -- #890 review #1: a trade-and-sanctions move its record refuses NOW (its ground answered since the list was drawn, ...)
        -- presses nobody, sends no envoy and is carried out by nobody; the refusal lands on the sitting
        local _econBad = _proposalBad or (AI_Influence.EconCheck and AI_Influence.EconCheck(fac, d) or nil)
        if not _econBad and AI_Influence.TreatyCheck then _econBad=AI_Influence.TreatyCheck(fac,d,s) end -- CODEX ACCORDS A1, before any envoy
        local eng = (not _econBad and AI_Influence.STRAT_ENGAGE[d.kind]) or 0
        -- #828 SPEC-828 P1 with comms range on, a proposal to another realm travels by envoy: the target (and its allies) are
        -- pressed when it ARRIVES (aic_envoy.lua). Off, or realms within each other's comms: at once, as before.
        AI_Influence._stratSave, AI_Influence._stratFname = AI_Influence._stratSave or saveSt, AI_Influence._stratFname or fname
        local _byEnvoy = not _econBad and AI_Influence.EnvoyNeeded and AI_Influence.EnvoyNeeded(fac, d) and AI_Influence.EnvoySend(s, fac, d, eng)
        -- #850 the offer this council just recorded is still on its way: the other council cannot answer it, and an ultimatum
        -- is no ground for war, until the envoy arrives (aic_envoy.lua clears this on delivery, withdraws the offer if he is lost)
        if _byEnvoy and AI_Influence.EnvoyPendKey then
            local pk = AI_Influence.EnvoyPendKey(fac, d.kind, d.target)
            if pk then s.pend = s.pend or {}; s.pend[pk] = true end
        end
        if _byEnvoy then eng = 0 end
        -- #610 SPEC-608 S3 the threat ripples: an ultimatum presses the target's ALLIES to answer too
        if not _proposalBad and not _byEnvoy and d.kind == "ultimatum" and d.target ~= "none" and AI_Influence._strat[d.target] then
            for _, al in ipairs(AI_Influence._strat[d.target].allies or {}) do
                if al ~= fac and AI_Influence._strat[al] then
                    local kept = pushPressure(s, al, 20, "our ally " .. fname(d.target) .. " was given an ultimatum by " .. fname(fac))
                    if kept then log("AIC STRAT ENGAGE " .. al .. " +20 (ally " .. d.target .. " threatened by " .. fac .. ")") end
                end
            end
        end
        -- UI-05 (#98, audit INF-04): only a realm that SITS is pressed, and never past 100 (StratEngageApply's cap) - a realm with no
        -- council kept every push and never decayed ("Fallen Families 420 / 50" topped PRESSURES)
        if eng > 0 and d.target ~= "none" and d.target ~= "player" and AI_Influence._strat and AI_Influence._strat[d.target] then   -- #890 the player sits at no council
            pushPressure(s, d.target, eng, fname(fac) .. " - " .. d.kind:gsub("_", " ") .. ": \"" .. d.statement:sub(1, 120) .. "\"")
        end
        if AI_Influence.AssocCouncilDone then pcall(AI_Influence.AssocCouncilDone, fac, d, s) end   -- #815
        if _proposalBad then
            -- The council really sat: record the refused attempt below, without an automatic re-ask.
            log("AIC STRAT REFUSED " .. fac .. " " .. d.kind .. " to " .. tostring(d.target) .. " - " .. _proposalBad)
        elseif d.kind:find("_protection$") then
            -- #788 the player's protection: MD's vassal registry forms or dissolves it (aic_assoc.lua), not strat_apply
            -- #850 an offer carried by an envoy is put before the other council when the word ARRIVES (aic_envoy.lua)
            if _byEnvoy and AI_Influence.EnvoyHold and AI_Influence.EnvoyHold(s, fac, d, { assoc = true }) then
                log("AIC STRAT ENVOY " .. fac .. " " .. d.kind .. " to " .. tostring(d.target) .. " - it stands when the envoy arrives")
            elseif AI_Influence.AssocApply then pcall(AI_Influence.AssocApply, fac, d, legal, s) end
        elseif AI_Influence.TreatyIsMove and AI_Influence.TreatyIsMove(d.kind) then -- CODEX ACCORDS A1, never strat_apply
            if not _econBad then
                local okT,whyT=AI_Influence.TreatyApply(fac,d,legal,s,_byEnvoy)
                if not okT then _econBad,_byEnvoy=whyT or "The Accord decision could not be carried out",false end
            end
        elseif d.kind == "blockade_sector" or d.kind == "blockade_sector_all" or d.kind == "lift_blockade" then
            -- build 995 (#179): MD (md/aic_blockade.xml) holds the sector with the realm's own warships and answers with a receipt
            local bm
            for _, x in ipairs(legal) do if x.kind == d.kind then bm = x end end
            if bm and AddUITriggeredEvent then
                if d.kind == "lift_blockade" then
                    AddUITriggeredEvent("ai_influence", "aic_blockade", { op = "lift", fac = fac })
                else
                    s.blockade = s.blockade or {}
                    s.blockade[fac] = now
                    AddUITriggeredEvent("ai_influence", "aic_blockade", { op = "start", fac = fac, sec = tostring(bm.sec),
                        allies = tonumber(bm.allies) or 0, hours = tonumber(bm.hours) or 12 })
                end
                log("AIC STRAT BLOCKADE " .. fac .. " " .. d.kind .. " " .. tostring(bm.sec))
            end
        elseif d.kind == "aid_ally" then
            -- build 992 (#79): the money leaves this treasury and lands in the ally's - once
            local am
            for _, x in ipairs(legal) do if x.kind == "aid_ally" and x.target == d.target then am = x end end
            if am and AI_Influence.TreasuryMove then
                s.aid = s.aid or {}
                s.aid[fac] = s.aid[fac] or {}
                s.aid[fac][d.target] = now
                AI_Influence.TreasuryMove(fac, d.target, am.amount, "aid to an ally")
                log("AIC STRAT AID " .. fac .. " -> " .. tostring(d.target) .. " " .. am.amount .. " Cr")
                if AI_Influence.BusEmit then
                    local pic0 = AI_Influence._strat and AI_Influence._strat[fac]
                    local nm = AI_Influence.FacDisplay and AI_Influence.FacDisplay(type(pic0) == "table" and pic0.name or nil, fac) or fac
                    pcall(AI_Influence.BusEmit, { source = "strategy", type = "promise", subtype = "aid", who = fac, whoName = nm,
                        target = d.target, vis = "public", act = true, what = nm .. " sent aid to an ally." })
                end
            end
        elseif d.kind == "commission_warships" or d.kind == "commission_miners" or d.kind == "commission_freighters" then
            -- build 991 (#79): activate the realm's rebuild job slots; the treasury pays on the engine's receipt (AIChat.build_placed)
            -- build 993: miners and freighters ride the same lane (size = miner / trader -> tag aic_rebuild_miner / _trader)
            local cm
            for _, x in ipairs(legal) do if x.kind == d.kind then cm = x end end
            if cm then
                s.commission = s.commission or {}
                s.commission[(d.kind == "commission_warships") and fac or (fac .. ":" .. cm.size)] = now
                local oid = "cw_" .. fac .. "_" .. tostring(cm.size) .. "_" .. math.floor(now)
                AI_Influence._commissionPending = AI_Influence._commissionPending or {}
                AI_Influence._commissionPending[oid] = { fac = fac, size = cm.size, count = cm.count,
                    price = AI_Influence.STRAT_COMMISSION.price[cm.size] or AI_Influence.STRAT_ECON_COMMISSION.price, t = now }
                pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "build_place", order_id = oid, faction = fac,
                    size = cm.size, count = cm.count }) end)
                log("AIC STRAT COMMISSION " .. fac .. " asks its yards for " .. cm.count .. " " .. cm.size .. " hull(s) - order " .. oid)
            end
        elseif d.kind == "reinforce_front" then
            -- #766 not a change of relations: the engine picks the reserves and moves them (Strat_reinforce)
            s.reinf = s.reinf or {}
            s.reinf[fac] = s.reinf[fac] or {}
            s.reinf[fac][d.target] = now
            local sec, sm
            for _, x in ipairs(legal) do if x.kind == "reinforce_front" and x.target == d.target then sec, sm = x.sector, x.sm end end
            local utroot = ""
            if AI_Influence.UndertakingReinforceContext then
                local ok,key=pcall(AI_Influence.UndertakingReinforceContext,fac,d.target)
                if ok and type(key)=="string" then utroot=key end
            end
            pcall(function() AddUITriggeredEvent("ai_influence", "strat_reinforce", { fac = fac, target = d.target, sector = sec or "", sm = sm or "",
                -- CODEX record-only metadata; the existing adapter still owns every actual assignment.
                utroot = utroot, max = AI_Influence.STRAT_REINFORCE.maxShips }) end)
        elseif d.kind == "settle_in_kind" then
            if not (AI_Influence.InKindApply and AI_Influence.InKindApply(fac,d)) then
                log("AIC INKIND proposal not dispatched: terms changed or settlement is off")
            end
        elseif d.kind == "launch_offensive" then
            -- #190 SPEC-COUNCIL-OFFENSIVE-1: muster spare warships via E5 v2 (aic_opord_ops.lua -> md On_Assign)
            s.offensive = s.offensive or {}
            s.offensive[fac] = s.offensive[fac] or {}
            s.offensive[fac][d.target] = now
            local om
            for _, x in ipairs(legal) do if x.kind == "launch_offensive" and x.target == d.target then om = x; break end end
            if om and AI_Influence.OpordStart then
                local okOff, offRes = AI_Influence.OpordStart({
                    faction = fac,
                    action = om.coalition and "coalition_offensive" or "launch_offensive",
                    task_force = true,
                    target = d.target,
                    sector = om.sector or "",
                    target_sm = om.sm or "",
                    staging_sector = om.staging_sec or "",
                    staging_sm = om.staging_sm or "",
                    min_force = om.minForce or (AI_Influence.STRAT_OFFENSIVE and AI_Influence.STRAT_OFFENSIVE.minForce) or 3,
                    force_commitment = om.maxForce or (AI_Influence.OpordMaxForce and AI_Influence.OpordMaxForce()) or AI_Influence.STRAT_REINFORCE.maxShips,
                    coalition = om.coalition,
                    pic = AI_Influence._strat and AI_Influence._strat[fac],
                    rel_player = (AI_Influence._strat and AI_Influence._strat[fac] and AI_Influence._strat[fac].relp) or nil,
                    has_active_front = true,
                    source = "council_launch_offensive",
                    now = now,
                    ignoreCooldown = true,
                })
                if not okOff then
                    log("AIC STRAT OFFENSIVE " .. fac .. " -> " .. tostring(d.target) .. " REFUSED: " .. tostring(offRes))
                end
            end
        elseif AI_Influence.EconIsMove and AI_Influence.EconIsMove(d.kind) then
            -- #890 SPEC-890 trade and sanctions: recorded by aic_econ.lua and carried out by md Econ_apply, not strat_apply (a
            -- warning carried by an envoy stands when he arrives)
            if AI_Influence.EconApply and not _econBad then
                local okE, whyE = AI_Influence.EconApply(fac, d, legal, s, _byEnvoy)
                if not okE then _econBad, _byEnvoy = whyE or "it could not be carried out", false end
            end
        elseif AI_Influence.NegCouncilIsMove and AI_Influence.NegCouncilIsMove(d.kind) then
            -- F1 the carried terms: sealed for the player to sign, or refused - never strat_apply (aic_negsign.lua)
            local okN, eN = pcall(AI_Influence.NegCouncilApply, fac, d, legal, s)
            if not okN then log("COUNCIL " .. fac .. " " .. d.kind .. " could not be applied: " .. tostring(eN)) end
        elseif AI_Influence.PeaceTermsIsMove and AI_Influence.PeaceTermsIsMove(d) and not _proposalBad then   -- CLAUDE (Gemini offline) PEACE-1 s2: the war goes on until he pays
            local okP, eP = pcall(AI_Influence.PeaceTermsApply, fac, d, legal, s, now)
            if not okP then log("AIC STRAT PEACE TERMS " .. fac .. " could not be recorded: " .. tostring(eP)) end
        elseif AI_Influence.RumourIsMove and AI_Influence.RumourIsMove(d.kind) then   -- CLAUDE W1c: a covert story - never strat_apply, never an envoy
            local okR, eR = pcall(AI_Influence.RumourCouncilApply, fac, d, legal, s)
            if not okR then log("AIC STRAT RUMOUR " .. fac .. " could not be started: " .. tostring(eR)) end
        elseif d.kind ~= "hold" then
            -- #592 terms ride to the engine: who pays whom, how much (surrender: we pay; accepted terms: as offered)
            local payer, payee
            if d.kind == "surrender" then payer, payee = fac, d.target
            elseif d.kind == "accept_peace" and d.amount then payer = d.payer; payee = (d.payer == fac) and d.target or fac end
            local terms = { fac = fac, target = d.target, kind = d.kind, statement = d.statement,
                amount = (payer and d.amount) or 0, payer = payer or "", payee = payee or "", issued = math.floor(now) }
            if war then terms.notBefore, terms.ultIssue = war.deadline, math.floor(war.ultimatum) end
            -- #850 (GH #53) A PROPOSAL CARRIED BY AN ENVOY TAKES EFFECT WHEN THE WORD ARRIVES, or never. Live (2026-10-26, game
            -- time 171891): Boron's seek_peace to the Zyarth Patriarchy was applied at once although its envoy never arrived.
            -- The envoy carries the terms; aic_envoy.lua applies them on delivery and drops them if he is lost.
            if _byEnvoy and AI_Influence.EnvoyHold and AI_Influence.EnvoyHold(s, fac, d, terms) then
                log("AIC STRAT ENVOY " .. fac .. " " .. d.kind .. " to " .. tostring(d.target) .. " - it takes effect when the envoy arrives")
            else
                pcall(function() AddUITriggeredEvent("ai_influence", "strat_apply", terms) end)
            end
        end
        -- #847 the sitting goes in the councils' book (the INFLUENCE tab); an applied move's result lands on it (aic_influence.lua)
        if AI_Influence.InfluenceSitting then pcall(AI_Influence.InfluenceSitting, fac, reasons, legal, d, now, { envoy = _byEnvoy, bad = _econBad }) end
        AI_Influence._stratLast = AI_Influence._stratLast or {}
        AI_Influence._stratLast[fac] = { kind = d.kind, target = d.target, posture = d.posture, assessment = d.assessment, statement = d.statement, t = now, bluff = d.bluff }
        -- C-BLUFF-1 a declared bluff is a stat, never a fact: counted for the realm, its statement published as said, the truth in its
        -- assessment (and in any agent's report of its strength)
        if d.bluff then
            s.bluffs = s.bluffs or {}
            s.bluffs[fac] = (tonumber(s.bluffs[fac]) or 0) + 1
            log("AIC STRAT BLUFF " .. fac .. " (" .. s.bluffs[fac] .. " declared): \"" .. tostring(d.statement):sub(1, 160) .. "\" | the truth: " .. tostring(d.assessment):sub(1, 200))
        end
        -- CALL-1..3 + B1 (aic_bluffcall.lua): every sitting moves the bluffs that stand - aimed, called, exposed, worked
        if AI_Influence.BluffCallApply then pcall(AI_Influence.BluffCallApply, s, fac, d, now) end
        -- #633 SPEC-626 V4: the same sitting may promote ONE recommended officer (only a listed name)
        if AI_Influence.FactionPromote then pcall(AI_Influence.FactionPromote, fac, reply) end
        -- #599 SPEC-598 S2: the same sitting may change ONE rule of the faction's doctrine, with the result as its reason
        if AI_Influence.FactionDoctrineAmend then
            local dch, dwhy = AI_Influence.FactionDoctrineAmend(fac, reply)
            if dch then log("AIC STRAT DOCTRINE " .. fac .. ": " .. dch)
            elseif dwhy and dwhy ~= "no change" and dwhy ~= "kept" and dwhy ~= "amending is off" then log("AIC STRAT DOCTRINE " .. fac .. " " .. dwhy) end
        end
        if AI_Influence.TreatyCouncilApply then AI_Influence.TreatyCouncilApply(fac,d,legal,s) end -- CODEX ACCORDS A1: a distinct answer slot
        saveSt()
        end)
    end
    if AI_Influence._frameWorkPaced == true and type(AI_Influence.FrameWorkEnqueue) == "function" then
        AI_Influence.FrameWorkEnqueue("strat:prompt", function()
            if AI_Influence._stratSt ~= s or censusEpoch[fac] ~= epoch then
                if AI_Influence.LlmRelease then AI_Influence.LlmRelease(ticket) end
                return AI_Influence.StratCouncilHeld(fac, snap, "the realm no longer has the same active census")
            end
            local promptText = AI_Influence.StratCouncilPrompt(fac, pic, reasons, legal, review, peaceFacts)
            AI_Influence.FrameWorkEnqueue("strat:send", function()
                if AI_Influence._stratSt ~= s or censusEpoch[fac] ~= epoch then
                    if AI_Influence.LlmRelease then AI_Influence.LlmRelease(ticket) end
                    return AI_Influence.StratCouncilHeld(fac, snap, "the realm no longer has the same active census")
                end
                sendCouncil(promptText)
            end)
        end)
    else
        sendCouncil(AI_Influence.StratCouncilPrompt(fac, pic, reasons, legal, review, peaceFacts))
    end
end

-- #721 (GH #45 P1, Ken: "negotiating peace, or negotiating with hostile factions at all") THE PLAYER OFFERS PEACE.
-- Bannerlord's lesson (DiplomacyManager: ProposePeace is a pending proposal; Accept/RejectPeace is valid only while the
-- two are at war AND that proposal stands): the player's words are an OFFER, carried by whoever he said them to - a
-- captain can carry it, not sign it. It stands for a day, presses the faction's leaders to answer (the house engagement
-- path), and their council decides: accept (the war ends, MD re-checks the engine) or refuse (they are told).
local PEACE_WORDS = { "peace", "ceasefire", "cease-fire", "cease fire", "truce", "armistice", "end this war", "end the war",
                      "stop fighting", "stop the fighting", "lay down arms", "lay down our arms", "terms" }
local NOT_PEACE = { "no peace", "never peace", "not want peace", "don't want peace", "do not want peace", "no truce" }
-- pure: is this line the player offering to end a war?
function AI_Influence.StratIsPeaceOffer(text)
    local low = " " .. string.lower(tostring(text or "")) .. " "
    for _, w in ipairs(NOT_PEACE) do if low:find(w, 1, true) then return false end end
    for _, w in ipairs(PEACE_WORDS) do if low:find(w, 1, true) then return true end end
    return false
end
-- live (pure on _stratSt / _strat but for the save): the player's offer reaches faction `fac` through `via`
function AI_Influence.StratPlayerOffersPeace(fac, said, via, now)
    fac = tostring(fac or "")
    local s, pic = AI_Influence._stratSt, AI_Influence._strat and AI_Influence._strat[fac]
    if fac == "" or NEVER[fac] or type(s) ~= "table" then return false, "no such party" end
    if not AI_Influence.StratIsPeaceOffer(said) then return false, "not an offer" end
    if not (type(pic) == "table" and pic.relp and pic.relp <= AI_Influence.REL.WAR) then return false, "not at war" end
    do local barred = AI_Influence.PeaceOfferBarred and AI_Influence.PeaceOfferBarred(fac, (GetCurTime and GetCurTime()) or 0); if barred then return false, barred end end   -- CLAUDE (Gemini offline) PEACE-1 s3: the broken ceasefire bars him two days
    now = now or (GetCurTime and GetCurTime()) or 0
    s.peace = s.peace or {}
    s.peace.player = s.peace.player or {}
    local o = s.peace.player[fac]
    if type(o) == "table" and o.t and now - o.t <= AI_Influence.STRAT_OFFER_TTL then return false, "already on the table" end
    said = tostring(said):gsub("%s+", " "):sub(1, 200)
    s.peace.player[fac] = { t = now, said = said, via = tostring(via or "an envoy"),
        amount = AI_Influence.PeaceOfferAmount and AI_Influence.PeaceOfferAmount(said) or nil }   -- CLAUDE (Gemini offline) PEACE-1 s2: the sum he offers to pay
    AI_Influence.StratOwe(fac,"your offer of peace")
    pushPressure(s, fac, AI_Influence.STRAT_ENGAGE.seek_peace, "the player offers peace, through " .. tostring(via or "an envoy") .. ": \"" .. said:sub(1, 120) .. "\"")
    saveSt()
    log("AIC STRAT PLAYER OFFERS PEACE to " .. fac .. " through " .. tostring(via) .. ": " .. said:sub(1, 120))
    pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification",   -- #721b he knows it went up
        message = "[Diplomacy] " .. tostring(via or "Their officer") .. " will carry your offer of peace to the " .. fname(fac) .. " leadership." }) end)
    return true
end
-- #721b an offer nobody answered lapses after a day - and the player is told (silence is an answer he should hear).
-- Pure on _stratSt but for the notice: -> true when it lapsed.
function AI_Influence.StratPeaceLapse(fac, now)
    local s = AI_Influence._stratSt
    local o = type(s) == "table" and s.peace and s.peace.player and s.peace.player[fac]
    if type(o) ~= "table" or not o.t or (tonumber(now) or 0) - o.t <= AI_Influence.STRAT_OFFER_TTL then return false end
    s.peace.player[fac] = nil
    saveSt()
    log("AIC STRAT the player's offer of peace to " .. fac .. " LAPSED unanswered")
    pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification",
        message = "[Diplomacy] The " .. fname(fac) .. " leadership never answered your offer of peace." }) end)
    return true
end
-- the foreign officer's prompt while his faction is at war with the player: he can carry an offer, not sign it
function AI_Influence.StratPeacePromptBlock(fac)
    local pic = AI_Influence._strat and AI_Influence._strat[tostring(fac or "")]
    if not (type(pic) == "table" and pic.relp and pic.relp <= AI_Influence.REL.WAR) then
        return (AI_Influence.PeaceCeasefirePrompt and AI_Influence.PeaceCeasefirePrompt(fac)) or ""   -- CLAUDE (Gemini offline) PEACE-1 s3: the ceasefire, while it holds
    end
    return " YOUR PEOPLE ARE AT WAR WITH THE COMMANDER. If he offers peace, you can carry the offer to your leadership - only"
        .. " your leaders can accept or refuse it, so never agree to it yourself; say what you think of it as yourself."
        .. ((AI_Influence.PeaceTermsPrompt and AI_Influence.PeaceTermsPrompt(fac)) or "")   -- CLAUDE (Gemini offline) PEACE-1 s2: their terms
end

-- Presentation only: the scheduler and public record keep the original reasons and their IDs.
local function councilReasons(why)
    local lines, dated = {}, {}
    for _, reason in ipairs(why or {}) do
        local event, age = reason:match("^(.*) %(([^()]+), seen%)$")
        if age then
            age = age:gsub("^about ", "")
            if age == "within the hour" or age:match("%d hours? ago$") then
                dated[event] = (dated[event] or 0) + 1
            end
        end
    end
    local aliases, names
    local function allyWar(reason)
        local ally, enemy = reason:match("^our ally (.-) is now at war with (.+)$")
        if not ally then return nil end
        if not aliases then
            aliases, names = {}, {}
            local function addAlias(name, id)
                if name == "" then return end
                local old = aliases[name]
                aliases[name] = (old == nil or old == id) and id or false
            end
            for id, name in pairs(AI_Influence.ClaimRealms and AI_Influence.ClaimRealms() or {}) do
                local display = (AI_Influence.FacDisplay and AI_Influence.FacDisplay(nil, id)) or fname(id)
                addAlias(id, id)
                addAlias(name, id)
                addAlias(display, id)
                names[id] = (name ~= "" and name ~= id) and name or display
            end
        end
        local a, b = aliases[ally], aliases[enemy]
        if not a or not b or a == b then return nil end
        local an = aliases[names[a]] == a and names[a] or a
        local bn = aliases[names[b]] == b and names[b] or b
        return a .. "|" .. b, "our ally " .. an .. " is now at war with " .. bn
    end
    local seenWars = {}
    local firstLoss, count, total, worst = nil, 0, 0, 0
    for _, reason in ipairs(why or {}) do
        local losses = tonumber(reason:match("^lost (%d+) fight ships since the last report$"))
        if losses and losses > 0 then
            if not firstLoss then firstLoss = #lines + 1; lines[firstLoss] = reason end
            count, total, worst = count + 1, total + losses, math.max(worst, losses)
        elseif (dated[reason] or 0) > 0 then
            dated[reason] = dated[reason] - 1 -- retain the dated copy and its eyewitness attribution
        else
            local key, display = allyWar(reason)
            if not key or not seenWars[key] then
                lines[#lines + 1] = display or reason
                if key then seenWars[key] = true end
            end
        end
    end
    if count > 1 then
        lines[firstLoss] = "lost " .. total .. " fight ships across " .. count .. " unread census reports (largest loss report: " .. worst .. ")"
    end
    return lines
end

-- snap (#906 S1): the scheduler's state for this faction from before its release, restored if the call is refused
function AI_Influence.StratConvene(fac, why, snap,ticket)
    log("AIC STRAT CONVENES " .. tostring(fac) .. " - " .. table.concat(councilReasons(why), "; "))
    council(fac, why, 0, snap,ticket)
end

local function pressureStep(pic)
    local s, W = AI_Influence._stratSt, AI_Influence.STRAT
    local now = (GetCurTime and GetCurTime()) or 0
    local prev = s.prev[pic.fac]
    local add, why, newWars = AI_Influence.StratPressureFrom(prev, pic, AI_Influence._strat)
    local causes, context, fatigue = {}, {}, 0
    for _, text in ipairs(why) do
        local enemy, age = text:match("^the war with (.-) has lasted ([%d%.]+) h$")
        if enemy then
            context[#context + 1] = { k = "war:" .. enemy, text = text }
            fatigue = fatigue + ((tonumber(age) >= 24) and W.W_FATIGUE_24H or W.W_FATIGUE_6H)
        else causes[#causes + 1] = text end
    end
    -- DEC-159: grievances inform the choice. Learned harms already add pressure through
    -- StratEngage; rereading the same grievance at every census does not add it again.
    local day = (AI_Influence.GameDay and AI_Influence.GameDay()) or 0
    local griev = AI_Influence.StratGrievances(pic.fac, AI_Influence._strat, AI_Influence._worldEvents, day, s.claims)
    s.griev = s.griev or {}
    s.griev[pic.fac] = griev
    for _, g in ipairs(griev) do
        if g.w >= 4 then
            context[#context + 1] = { k = "griev:" .. tostring(g.against) .. "|" .. tostring(g.kind) .. "|" .. g.text, text = g.text }
        end
    end
    local contextOK, contextWhy = reasonContext(s, pic.fac, context)
    if not contextOK then log("AIC STRAT REASON HELD " .. pic.fac .. " - " .. tostring(contextWhy)); return end
    local followers = {}
    for _, e in ipairs(newWars) do
        for _, a in ipairs(pic.allies or {}) do
            if a ~= e then followers[#followers + 1] = { fac = a, text = "our ally " .. AI_Influence.FacDisplay(nil, pic.fac)
                .. " is now at war with " .. AI_Influence.FacDisplay(nil, e) } end
        end
    end
    local admitted, admitWhy = AI_Influence.StratWhyBatch(s, pic.fac, causes, followers)
    if not admitted then
        -- War fatigue still applies. An unrecorded delta cannot add causal pressure.
        add = fatigue
        log("AIC STRAT REASON HELD " .. pic.fac .. " - " .. tostring(admitWhy))
    end
    local p = math.min(AI_Influence.STRAT_PRESSURE_MAX, (s.pressure[pic.fac] or 0) * W.DECAY + add)
    s.pressure[pic.fac] = p
    if admitted then
        -- First sight is a baseline. Only an accepted census loss reason can
        -- admit an emergency, even if the general pressure later decays.
        if prev and type(prev.sec) == "number" and type(pic.sec) == "number" and pic.sec < prev.sec then
            markEmergency(s, pic.fac, "territory", s.whySeq)
            for _, war in pairs(s.declaredWar and s.declaredWar[pic.fac] or {}) do war.lostSector = true end
        end
        s.prev[pic.fac] = { sec = pic.sec, ltot = pic.ltot, wars = pic.wars, allies = pic.allies, short = pic.short, cal = AI_Influence.STRAT_CAL, locked = pic.locked or nil }
        for _, row in ipairs(followers) do
            s.pressure[row.fac] = math.min(AI_Influence.STRAT_PRESSURE_MAX, (s.pressure[row.fac] or 0) + W.W_ALLY_WAR)
        end
    end
    local ok, reason = AI_Influence.StratMayConvene(s, pic.fac, now)
    -- #607 below the threshold: one roll per faction per ROLL_EVERY, chance = pressure %. Live: with only Xenon/Kha'ak wars
    -- the galaxy settled at pressure 2-22 against a threshold of 50, and with councils ON (Pair_tick stood down) no
    -- faction ever sat down unprompted - an AFK galaxy went diplomatically silent.
    s.rollAt, s.rolled = s.rollAt or {}, s.rolled or {}
    if not ok and p >= 1 and p < AI_Influence.STRAT_CFG.thresh and now - (s.rollAt[pic.fac] or -1e9) >= W.ROLL_EVERY then
        s.rollAt[pic.fac] = now
        local r = math.random(100)
        local hit = AI_Influence.StratRoll(p, r)
        log("AIC STRAT ROLL " .. pic.fac .. " pressure " .. math.floor(p) .. " roll " .. r .. " -> " .. (hit and "HIT" or "no council"))
        if hit then
            s.rolled[pic.fac] = true
            local w = s.why[pic.fac] or {}
            if #w == 0 then AI_Influence.StratWhyAdd(s, pic.fac,
                "a routine review of the realm - no single event forced it", "routine") end
            ok, reason = AI_Influence.StratMayConvene(s, pic.fac, now)
        end
    end
    if add > 0 or p >= 1 then
        log("AIC STRAT PRESSURE " .. pic.fac .. " +" .. math.floor(add) .. " -> " .. math.floor(p) .. (#why > 0 and (" (" .. table.concat(why, "; ") .. ")") or "")
            .. " | " .. (ok and "QUEUED for council" or reason))
    end
    s.queue = s.queue or {}
    if ok then s.queue[pic.fac] = true end
end

-- #591 the scheduler (poll tick, once a second): at most ONE council per galaxy-wide gap
function AI_Influence.StratSchedTick()
    if AI_Influence.StratHydrateCfg then AI_Influence.StratHydrateCfg() end   -- defined below: called through the table
    -- #593 tell MD the mode once per UI session (a save with no settings card never runs the restore callback)
    if not AI_Influence._stratModeSent then AI_Influence._stratModeSent = true; AI_Influence.StratSendMode() end
    local s, cfg = AI_Influence._stratSt, AI_Influence.STRAT_CFG
    -- Discover saved/backpressured work without waiting for a fresh political
    -- event. The existing selector and governor still own every admission.
    if cfg.enabled and AI_Influence._stratLoaded and cfg.reviewUnread == true then
        s.queue = s.queue or {}
        for fac in pairs(s.why or {}) do
            if AI_Influence._strat[fac] and AI_Influence.StratUnreadReviewReady(s, fac, cfg) then s.queue[fac] = true end
        end
    end
    if cfg.enabled and AI_Influence._stratLoaded and s.emergency then
        s.queue = s.queue or {}
        for fac in pairs(s.emergency) do
            if AI_Influence._strat[fac] then s.queue[fac] = true end
        end
    end
    if not s.queue or not next(s.queue) then return end
    local now = (GetCurTime and GetCurTime()) or 0
    local fac = AI_Influence.StratNextCouncil(s, now, cfg)
    if not fac then return end
    -- #906 S1 fix (review E13): while the service is out of credit (no probe due) or asking us to wait, a release could only be
    -- refused - and each one restored and stored the strategy card twice a minute (~15 KB journal-appended each time). Nothing is
    -- released, touched or stored; it looks again in 60 s. (The council released when the probe is due may be the probe.)
    local svcWait = AI_Influence.LlmServiceWait and tonumber(AI_Influence.LlmServiceWait()) or 0
    if svcWait > 0 and not (s.owed and s.owed[fac]) then
        if not AI_Influence._stratSvcHold then
            AI_Influence._stratSvcHold = true
            log("AIC STRAT SCHEDULER waits - the service cannot take a council for " .. math.floor(svcWait) .. " real s; " .. tostring(fac) .. " stays first in line, its pressure stands")
        end
        s.nextAt = now + 60
        return
    end
    AI_Influence._stratSvcHold = nil
    local why, whyIDs = AI_Influence.StratWhySnapshot(s, fac)
    if not why then log("AIC STRAT REASON HELD " .. fac .. " - " .. tostring(whyIDs)); return end
    -- Directly owed work stays visible from its actual owner even if ordinary
    -- event admission is full; its existing protected allowance is unchanged.
    if s.owed and s.owed[fac] then why[#why + 1] = "an answer is still owed: " .. tostring(s.owed[fac].why) end
    local emergency = s.emergency and s.emergency[fac]
    local urgent, reports = emergencyRows(emergency), {}
    for _, row in pairs(urgent) do if row.text then reports[#reports + 1] = row.text end end
    table.sort(reports)
    for _, report in ipairs(reports) do why[#why + 1] = report end
    local ticket=AI_Influence.LlmAllow and AI_Influence.LlmAllow("councils",councilOptions(fac)) or {}
    if ticket.held then
        s.nextAt=now+60
        if AI_Influence.HealthNote then AI_Influence.HealthNote("political","councils","budget held") end
        log("AIC STRAT SCHEDULER holds "..fac.." - "..tostring(ticket.held).."; its pressure stands")
        return
    end
    local snap={queue=s.queue[fac],last=s.last[fac],pressure=s.pressure[fac],why=why,whyN=#why,whyIDs=whyIDs,
        rolled=s.rolled and s.rolled[fac],rollAt=s.rollAt and s.rollAt[fac],owed=s.owed and s.owed[fac] and s.owed[fac].id,
        emergency=emergency,at=now,unconsumed=true}
    s.nextAt=now+AI_Influence.StratNextGap(cfg,math.random())
    AI_Influence._councilBusy=AI_Influence._councilBusy or {};AI_Influence._councilBusy[fac]=true
    log("AIC STRAT SCHEDULER releases "..fac..(snap.emergency and not snap.owed and (" for emergency: " .. emergencyLabel(snap.emergency)) or "")
        .." (pressure retained until a valid decision)")
    local function runConvene()
        local ok,err=pcall(AI_Influence.StratConvene,fac,why,snap,ticket)
        if not ok then
            if AI_Influence.LlmRelease then AI_Influence.LlmRelease(ticket) end
            AI_Influence.StratCouncilHeld(fac,snap,tostring(err))
        end
    end
    if AI_Influence._frameWorkPaced == true and type(AI_Influence.FrameWorkEnqueue) == "function" then
        AI_Influence.FrameWorkEnqueue("strat:convene", runConvene)
    else
        runConvene()
    end
end
-- #906 S1 the council's call was REFUSED (nobody sat - the queue was full, the service out of credit or asking us to wait): the
-- sitting never happened, so nothing it would have cleared stays cleared. Its place in the queue, its last sitting, its pressure,
-- its reasons and a won roll come back (with anything that pressed it meanwhile); the galaxy's gap is a short retry stamp.
function AI_Influence.StratCouncilHeld(fac, snap, err)
    local s = AI_Influence._stratSt
    local now = (GetCurTime and GetCurTime()) or 0
    if type(s) ~= "table" then return end
    AI_Influence._councilBusy=AI_Influence._councilBusy or {};AI_Influence._councilBusy[fac]=nil
    if type(snap) == "table" and not snap.unconsumed then
        s.queue = s.queue or {}
        if snap.queue then s.queue[fac] = true end
        s.last[fac] = snap.last
        s.pressure[fac] = math.max(tonumber(s.pressure[fac]) or 0, tonumber(snap.pressure) or 0)
        if type(snap.why) == "table" then
            local w = {}
            for _, x in ipairs(snap.why) do w[#w + 1] = x end
            for _, x in ipairs(s.why[fac] or {}) do w[#w + 1] = x end
            s.why[fac] = w
            s.whyMeta = s.whyMeta or {}; s.whyMeta[fac] = nil
            reasonNormalize(s) -- legacy consumed-at-release snapshots regain all their evidence.
        end
        if snap.rolled then s.rolled = s.rolled or {}; s.rolled[fac] = true end
        for i = #(s.councils or {}), 1, -1 do if s.councils[i] == snap.at then table.remove(s.councils, i); break end end
    end
    s.nextAt = now + 60
    log("AIC STRAT SCHEDULER holds " .. tostring(fac) .. " - " .. tostring(err) .. "; its pressure stands (nobody sat; asked again in 60 s)")
    saveSt()
end

-- #591 settings: persisted on their own card; every change logged
local CFG_TOKEN = "aic_strat_cfg"
-- #593 S6: MD must know whether councils are on (it stands its computed fallbacks down while they are)
function AI_Influence.StratSendMode()
    if AddUITriggeredEvent then
        pcall(function() AddUITriggeredEvent("ai_influence", "strat_mode", { on = AI_Influence.STRAT_CFG.enabled and 1 or 0 }) end)
    end
end
function AI_Influence.StratCfgSet(key, v)
    local c = AI_Influence.StratCfgClamp(key, v)
    if c == nil then return false end
    AI_Influence.STRAT_CFG[key] = c
    if key == "reviewUnread" then AI_Influence._stratUnreadCfgRevision = (AI_Influence._stratUnreadCfgRevision or 0) + 1 end
    if key == "spacing" then AI_Influence._stratSpacingCfgRevision = (AI_Influence._stratSpacingCfgRevision or 0) + 1 end
    if key == "enabled" then AI_Influence.StratSendMode() end
    if AI_Influence.StoreCard and AI_Influence.NewCard then
        local card = AI_Influence.NewCard()
        card.v = AI_Influence.STRAT_CARD_V
        for k, val in pairs(AI_Influence.STRAT_CFG) do card[k] = val end
        AI_Influence.StoreCard(CFG_TOKEN, card)
    end
    log("STRAT setting " .. key .. " = " .. tostring(c))
    return true
end
function AI_Influence.StratCfgStep(key, dir)
    if key == "enabled" or key == "reinforce" or key == "reviewUnread" then return AI_Influence.StratCfgSet(key, not AI_Influence.STRAT_CFG[key]) end
    if key == "spacing" then
        for i, seconds in ipairs(COUNCIL_SPACING) do
            if AI_Influence.STRAT_CFG.spacing == seconds then
                local at = math.max(1, math.min(#COUNCIL_SPACING, i + ((dir or 1) < 0 and -1 or 1)))
                return AI_Influence.StratCfgSet(key, COUNCIL_SPACING[at])
            end
        end
        return false
    end
    local r = AI_Influence.STRAT_CFG_RANGE[key]
    if not r then return false end
    return AI_Influence.StratCfgSet(key, (AI_Influence.STRAT_CFG[key] or r.min) + (dir or 1) * r.step)
end
local function savedCouncilSpacing(value)
    local seconds = tonumber(value)
    if not seconds or seconds ~= seconds or seconds < 1800 or seconds == math.huge then return nil end
    if seconds == 7200 then return COUNCIL_SPACING[2] end -- former default
    for _, choice in ipairs(COUNCIL_SPACING) do if seconds <= choice then return choice end end
    return COUNCIL_SPACING[#COUNCIL_SPACING]
end
local function hydrateCfg()
    if AI_Influence._stratCfgHydrated or not AI_Influence.LoadCard then return end
    AI_Influence._stratCfgHydrated = true
    AI_Influence._stratCfgPending = true
    local unreadRevision = AI_Influence._stratUnreadCfgRevision or 0
    local spacingRevision = AI_Influence._stratSpacingCfgRevision or 0
    AI_Influence.LoadCard(CFG_TOKEN, function(card)
        AI_Influence._stratCfgPending = nil
        if type(card) ~= "table" then return end
        for k in pairs(AI_Influence.STRAT_CFG) do
            if card[k] ~= nil and (k ~= "reviewUnread" or unreadRevision == (AI_Influence._stratUnreadCfgRevision or 0))
                and (k ~= "spacing" or spacingRevision == (AI_Influence._stratSpacingCfgRevision or 0)) then
                local c = AI_Influence.StratCfgClamp(k, card[k])
                if k == "spacing" and c == nil then c = savedCouncilSpacing(card[k]) end
                if c ~= nil then AI_Influence.STRAT_CFG[k] = c end
            end
        end
        AI_Influence.StratSendMode()
        log("STRAT settings restored: councils " .. (AI_Influence.STRAT_CFG.enabled and "ON" or "OFF") .. ", one per "
            .. math.floor(AI_Influence.STRAT_CFG.gap / 60) .. "-" .. math.floor((AI_Influence.STRAT_CFG.gap + AI_Influence.STRAT_CFG.jitter) / 60) .. " min")
    end)
end
AI_Influence.StratHydrateCfg = hydrateCfg

-- #803 a census that arrives BEFORE the stored state is merged is HELD, then run in order once it is. Live (after a
-- /reloadui): all 15 pictures ran in the frame the load was only requested - on empty pressure, spacing and roll timers;
-- the merge then kept those fresh values over the saved ones (Hatikvah's pressure 82 -> 2, its rolls re-armed) and Boron
-- sat 7196 s after its last council against a 7200 s spacing. A load that never answers releases them after HOLD_MAX_S.
AI_Influence.STRAT_HOLD = { MAX = 40, MAX_S = 60 }
local held, heldSince = {}, nil
local onPicture
local function applyDiplomacyReceipt(q)
    local fac, target = q.fac, q.target
    local old, new = tonumber(q.old), tonumber(q.new)
    if q.bad ~= "" or not fac or fac == "" or not target or target == "" or fac == target
        or NEVER[fac] or NEVER[target] or not old or not new then return end
    local s = AI_Influence._stratSt
    local at = tonumber(q.at) or strategyGameTime((GetCurTime and GetCurTime()) or 0)
    if q.kind == "declare_war" and old > AI_Influence.REL.WAR and new <= AI_Influence.REL.WAR then
        s.declaredWar = s.declaredWar or {}
        local wars = s.declaredWar[fac] or {}
        local issued = tonumber(q.issued) or at
        if wars[target] and issued <= wars[target].issued then return end
        wars[target] = { t = at, issued = issued }
        s.declaredWar[fac] = wars
        local issue = s.ult and s.ult[fac] and s.ult[fac][target]
        if type(issue) == "number" and tonumber(q.ultIssue) == math.floor(issue) then
            s.ult[fac][target] = nil
            if s.receivedUlt and s.receivedUlt[fac] then s.receivedUlt[fac][target] = nil end
        end
        markEmergency(s, target, "war", reasonID(s), fname(fac) .. " declared war on us.", fac)
    elseif q.kind == "ultimatum" then
        local issued = s.ult and s.ult[fac] and s.ult[fac][target]
        if type(issued) ~= "number" or (q.issued and q.issued ~= "" and tonumber(q.issued) ~= math.floor(issued)) then return end
        s.receivedUlt = s.receivedUlt or {}
        local received = s.receivedUlt[fac] or {}
        local row = received[target]
        if row and row.issued == issued and row.t then return end
        if not row or row.issued ~= issued then
            local ur = AI_Influence.HarmsUltGet and AI_Influence.HarmsUltGet(fac, target)
            row = { issued = issued, hks = ur and tonumber(ur.t) == issued and ur.hks or nil }
        end
        row.t, row.deadline = at, at + AI_Influence.STRAT_OFFER_TTL
        received[target] = row
        s.receivedUlt[fac] = received
        markEmergency(s, target, "ultimatum", reasonID(s), fname(fac) .. " delivered an ultimatum to us.", fac)
    elseif (q.kind == "accept_peace" or q.kind == "surrender") and old <= AI_Influence.REL.WAR and new > AI_Influence.REL.WAR then
        local wars = s.declaredWar or {}
        if not ((wars[fac] and wars[fac][target]) or (wars[target] and wars[target][fac])) then return end
        if wars[fac] then wars[fac][target] = nil end
        if wars[target] then wars[target][fac] = nil end
    else
        return
    end
    saveSt()
end
-- A battle can close in several sectors in the same engine tick. Retain the
-- realm's newest tick and the distinct sectors from that tick across reloads.
local function applyCapitalDisaster(q)
    local fac = tostring(q.fac or ""):gsub("^%$", "")
    local n, at = tonumber(q.n), tonumber(q.at)
    local battle = q.battle
    if not fac:match("^[%w_%-]+$") or NEVER[fac] or not n or n < 2 or n >= math.huge or n ~= math.floor(n)
        or not at or at < 0 or at >= math.huge or not battle or not battle:match("^%$b[%w_%-]+$") then return end
    local s = AI_Influence._stratSt
    s.capitalSeen = s.capitalSeen or {}
    local seen = s.capitalSeen[fac]
    if not seen or at > seen.at then
        seen = { at = at, sectors = {} }
        s.capitalSeen[fac] = seen
    elseif at < seen.at or seen.sectors[battle] then
        return
    end
    seen.sectors[battle] = true
    local where = q.sector and q.sector ~= "" and (" in " .. q.sector) or ""
    local text = "We lost " .. n .. " capital ships in one battle" .. where .. "."
    markEmergency(s, fac, "capital", reasonID(s), text, battle)
    log("AIC STRAT CAPITAL DISASTER " .. fac .. " - " .. text)
    saveSt()
end
local function saveStCensus()
    if censusBurst then censusDirty = true else saveSt() end
end
local function beginCensusBurst()
    censusBurst = true
    if AI_Influence.TreasuryCensusBegin then pcall(AI_Influence.TreasuryCensusBegin) end
end
local function endCensusBurst()
    censusBurst = false
    if AI_Influence.TreasuryCensusFlush then pcall(AI_Influence.TreasuryCensusFlush) end
    if censusDirty then saveSt() end
end
function AI_Influence.StratFlushHeld()
    local q = held
    held, heldSince = {}, nil
    if #q > 0 then log("AIC STRAT " .. #q .. " strategy event(s) held for the stored state - now applied") end
    for _, row in ipairs(q) do pcall(row.handler, row.params) end
    if censusBurst then endCensusBurst() end
end
local function holdForState(handler, params)
    local now = (GetCurTime and GetCurTime()) or 0
    heldSince = heldSince or now
    if now - heldSince >= AI_Influence.STRAT_HOLD.MAX_S then return false end
    held[#held + 1] = { handler = handler, params = params }
    while #held > AI_Influence.STRAT_HOLD.MAX do table.remove(held, 1) end
    return true
end
onPicture = function(_, params)
    local pic = AI_Influence.StratParse(params)
    if not pic.fac or pic.fac == "" then return end
    hydrateSt()
    if not AI_Influence._stratLoaded then
        if holdForState(function(wire) onPicture(nil, wire) end, params) then return end
        log("AIC STRAT the stored state did not answer in " .. AI_Influence.STRAT_HOLD.MAX_S .. " s - the census runs without it")
        AI_Influence._stratLoaded = true
        AI_Influence.StratFlushHeld()
    end
    if type(params) == "table" and params.unavailable then
        local fac, s = pic.fac, AI_Influence._stratSt
        if not (AI_Influence._strat[fac] or s.prev[fac] or powerCensus[fac] or (s.queue and s.queue[fac])) then return end
        AI_Influence._strat[fac], s.prev[fac], powerCensus[fac] = nil, nil, nil
        if s.queue then s.queue[fac] = nil end
        if AI_Influence._spySit then AI_Influence._spySit[fac] = nil end
        censusEpoch[fac] = (censusEpoch[fac] or 0) + 1
        log("AIC STRAT " .. fac .. " unavailable: no active realm with an operational station or warship")
        saveStCensus()
        return
    end
    hydrateCfg()
    pic.t = (GetCurTime and GetCurTime()) or 0
    AI_Influence._strat[pic.fac] = pic
    if not NEVER[pic.fac] then
        local row = powerRow(pic, strategyGameTime(pic.t))
        if row then
            if AI_Influence.TreasuryIncome then
                local ok, income = pcall(AI_Influence.TreasuryIncome, pic)
                if ok and type(income) == "number" and income >= 0 and income < math.huge then row.income = income end
            end
            powerCensus[pic.fac] = row
        end
    end
    if AI_Influence.StratPeaceLapse then pcall(AI_Influence.StratPeaceLapse, pic.fac, pic.t) end   -- #721b
    if AI_Influence.PeaceTermsLapse then pcall(AI_Influence.PeaceTermsLapse, pic.fac, pic.t) end   -- CLAUDE (Gemini offline) PEACE-1 s2: unpaid terms lapse
    -- #621 SPEC-618 T1 the faction's purchasing power, from this same picture (said, so it can be checked live)
    if AI_Influence.TreasuryTick then pcall(AI_Influence.TreasuryTick, pic.fac) end   -- #625 its reserve accrues
    if AI_Influence.TreasuryLine then
        local okt, tl = pcall(AI_Influence.TreasuryLine, pic.fac)
        if okt and tl then log("AIC TREASURY " .. tl) end
    end
    -- #610b a failing pressure step was SILENT: live, the first census after #610 logged no pressure, grievance or roll at
    -- all while the same code ran clean offline. The error is now said (silent success is the house failure mode).
    local okp, errp = pcall(pressureStep, pic)
    if not okp then log("AIC STRAT PRESSURE STEP ERROR " .. tostring(pic.fac) .. ": " .. tostring(errp)) end
    saveStCensus()
    local w = {}
    for _, x in ipairs(pic.wars) do
        w[#w + 1] = x.enemy .. "(" .. tostring(x.hours) .. "h, lost " .. tostring(x.myLoss) .. "/" .. tostring(x.theirLoss)
            .. ", sec " .. tostring(x.sec0) .. "->" .. tostring(pic.sec) .. ")"
    end
    log("AIC STRAT " .. pic.fac .. ": fc=" .. tostring(pic.fc) .. " sec=" .. tostring(pic.sec) .. " stations=" .. tostring(pic.stations)
        .. " short=" .. tostring(pic.short) .. " treas=" .. tostring(pic.treas) .. " yards=" .. tostring(pic.yards)
        .. "/" .. tostring(pic.wharfs) .. " wars=[" .. table.concat(w, " ") .. "] allies=[" .. table.concat(pic.allies, ",") .. "]")
    -- #608 the whole relation row (L = locked by the game), so the galaxy's real tensions can be read from the log
    local rr = {}
    for g, r in pairs(pic.rels or {}) do rr[#rr + 1] = g .. string.format("%+.2f", r) .. (pic.relLocked[g] and "L" or "") end
    table.sort(rr)
    log("AIC STRAT RELS " .. pic.fac .. ": " .. table.concat(rr, " "))
end

-- live-proof rig (house pattern, OFF): ask MD for a census ~10 s after a UI load instead of waiting for the 10-min tick
local STRAT_PROBE = false
local probeTicks = 0
-- Phase 2 (S3 Council proof): after a real census, ONE faction's leaders are convened with an HONEST reason - no event
-- is invented, so the decision rests on true engine facts only. Whatever they decide is real (bounded by Strat_apply).
local STRAT_PROBE_FAC = "split"
function AI_Influence.StratProbeTick()
    if not STRAT_PROBE or AI_Influence._stratProbed == 2 then return end
    probeTicks = probeTicks + 1
    if not AddUITriggeredEvent then return end
    if not AI_Influence._stratProbed and probeTicks >= 10 then
        AI_Influence._stratProbed = 1
        AddUITriggeredEvent("ai_influence", "strat_test")
        log("STRAT_PROBE asked for a census")
    elseif AI_Influence._stratProbed == 1 and probeTicks >= 20 and AI_Influence._strat[STRAT_PROBE_FAC] then
        AI_Influence._stratProbed = 2
        log("STRAT_PROBE convenes " .. STRAT_PROBE_FAC .. " for a strategic review (test lane, honest reason)")
        AI_Influence.StratConvene(STRAT_PROBE_FAC, { "your advisers have called a strategic review of the realm" })
    end
end

pcall(hydrateSt)   -- #803 eager: the stored state is read at load, not on the first census

if RegisterEvent then
    RegisterEvent("AIChat.census_begin", function()
        hydrateSt()
        if not AI_Influence._stratLoaded and holdForState(beginCensusBurst, nil) then return end
        beginCensusBurst()
    end)
    RegisterEvent("AIChat.census_done", function()
        hydrateSt()
        if not AI_Influence._stratLoaded and holdForState(endCensusBurst, nil) then return end
        endCensusBurst()
    end)
    RegisterEvent("AIChat.strat_picture", onPicture)
    RegisterEvent("AIChat.strat_unavailable", function(_, fac)
        if type(fac) == "string" and fac:match("^[%w_%-]+$") and not NEVER[fac] then
            onPicture(nil, { fac = fac, unavailable = true })
        end
    end)
    RegisterEvent("AIChat.strat_capital_disaster", function(_, params)
        local q = parse(params)
        if AI_Influence._stratLoaded or not holdForState(applyCapitalDisaster, q) then applyCapitalDisaster(q) end
    end)
    -- #766 what the engine actually moved (the leader's decision is logged at the council; this is the execution)
    RegisterEvent("AIChat.strat_reinforced", function(_, params)
        local q = parse(params)
        AI_Influence.StratReinforceDry(AI_Influence._stratSt, q, (GetCurTime and GetCurTime()) or 0)   -- 544
        if AI_Influence.AllyDefOnReinforced then pcall(AI_Influence.AllyDefOnReinforced, q) end   -- SPEC-ALLY-DEFENCE-1
        log("AIC STRAT REINFORCE " .. tostring(q.fac) .. " -> front vs " .. tostring(q.target) .. " in " .. tostring(q.sec) .. ": "
            .. tostring(q.reb or 0) .. " rebased, " .. tostring(q.bor or 0) .. " borrowed"
            .. ((tonumber(q.fail) or 0) > 0 and (", " .. q.fail .. " did not take (read back)") or "") .. ((q.names and q.names ~= "") and (" (" .. q.names .. ")") or "")
            .. ((q.bad and q.bad ~= "") and (" REFUSED: " .. q.bad) or ""))
    end)
    RegisterEvent("AIChat.strat_applied", function(_, params)
        local q = parse(params)
        log("AIC STRAT APPLIED " .. tostring(q.fac) .. " -> " .. tostring(q.target) .. " " .. tostring(q.kind) .. ": rel "
            .. tostring(q.old) .. " -> " .. tostring(q.new) .. ((q.bad and q.bad ~= "") and (" REFUSED: " .. q.bad) or ""))
        if AI_Influence._stratLoaded or not holdForState(applyDiplomacyReceipt, q) then applyDiplomacyReceipt(q) end
        if AI_Influence.PeaceCeasefireApplied then pcall(AI_Influence.PeaceCeasefireApplied, q) end   -- CLAUDE (Gemini offline) PEACE-1 s3: peace with him starts a ceasefire
        if (q.bad == nil or q.bad == "") and (q.kind == "accept_peace" or q.kind == "surrender")
            and tonumber(q.new) and tonumber(q.new) > AI_Influence.REL.WAR and AI_Influence.OpordOnPeace then
            pcall(AI_Influence.OpordOnPeace, q.fac, q.target, (GetCurTime and GetCurTime()) or 0)
        end
    end)
end


-- ============================================================================================================================
-- #912 M2 (SPEC-416 v2 s11, contract 3 "modes covered" - council sitting): THE COUNCIL, COMPILED. The council prompt was 17%
-- of every prompt token live (2026-10-28: 133 calls x 2,479 tokens) and built inline in StratCouncilPrompt. Its build is moved
-- here VERBATIM - the moves, grievances and facts blocks as one step, one provider per piece of the prompt - and the compiler
-- (aic_compiler.lua CompileDecisionEnvironment) runs it; StratCouncilPrompt keeps its signature and returns the compiled text.
-- In this file because the pieces use its own helpers (fname, KIND_TEXT, log). Gate: tools/councilgate_test.py, every census
-- fixture byte for byte against the pre-migration baseline (tools/council_baseline.json from db02dfb).
-- ============================================================================================================================
local function creg(id, section, authority)
    local ok, err = AI_Influence.RegisterProvider({ id = id, mode = "council", section = section, authority = authority,
        owner = "aic_strategy StratCouncilPrompt", sig = false, why = "a piece of the council prompt, verbatim" })
    if not ok then log("COUNCIL REGISTRY " .. tostring(err)) end
end
if AI_Influence.RegisterProvider then
    creg("council.identity", "B", "minted")
    creg("council.constitution", "B", "minted")   -- GEMINI #161 Slice 2: realm constitution (aic_constitution.lua)
    creg("council.temperament", "E", "minted")
    creg("council.leader", "B", "minted")   -- CLAUDE SETUP-1 slice 6 (293): the realm's head chairs the council (aic_world.lua)
    creg("council.rules", "I", "rules")   -- CLAUDE SETUP-1 STATEMENTS (300): the commander's house rules shape the telling (aic_world.lua)
    creg("council.realm", "C", "engine")
    creg("council.sectorroles", "C", "engine")   -- GEMINI SECTOR-ROLES-1: deterministic Critical/Contested/Border/Core roles
    creg("council.artofwar", "C", "engine")   -- GEMINI SPEC-ARTOFWAR-1 S2 (#174): five-factor pre-war assessment
    creg("council.happened", "C", "mixed")
    creg("council.story", "F", "history")   -- CLAUDE (Codex paused) 542 DEAD-WORLD E1: the story of its own open affairs (aic_storylines.lua)
    creg("council.goals", "D", "ledger")
    creg("council.service", "F", "history")
    creg("council.battles", "F", "history")
    creg("council.intel", "F", "assessed")
    creg("council.claims", "F", "assessed")   -- CLAUDE SPEC-MIDDLEMAN P1: the commander's word about other realms, as its council weighs it (aic_claims.lua)
    creg("council.promotions", "D", "ledger")
    creg("council.grievances", "D", "ledger")
    creg("council.harms", "F", "history")
    creg("council.credibility", "F", "history")   -- CALL-3 whose threats proved hollow (aic_bluffcall.lua)
    creg("council.doctrine", "F", "ledger")
    creg("council.law", "F", "code")
    creg("council.court", "F", "observed")
    creg("council.econ", "C", "engine")
    creg("council.tradewar", "C", "engine")
    creg("council.moves", "G", "rules")
    creg("council.think", "A", "rules")
    creg("council.output", "I", "rules")
end
local CR = {}
CR["council.identity"] = function(T)
    local fac, pic, reasons, legal = T.fac, T.pic, T.reasons, T.legal
    local lines, gl, gs, harmsBlk, econBlk, anyDemand, anyAmount = T.lines, T.gl, T.gs, T.harmsBlk, T.econBlk, T.anyDemand, T.anyAmount
    local s = "You are " .. AI_Influence.StratLeader(fac) .. ". You are deciding your realm's strategy."
    if s == "" then return nil end
    return s
end
-- GEMINI #161 Slice 2: who holds sovereign/deciding/fleet authority in this realm (aic_constitution.lua)
CR["council.constitution"] = function(T) return (AI_Influence.ConstitutionCouncilBlock and AI_Influence.ConstitutionCouncilBlock(T.fac)) or nil end
-- CLAUDE SETUP-1 slice 6 (293, AGENT-WAYS): the head who chairs this council - nil while none is drawn up or Faction leaders is OFF
CR["council.leader"] = function(T) return (AI_Influence.WorldLeaderCouncilFor and AI_Influence.WorldLeaderCouncilFor(T.fac)) or nil end
CR["council.rules"] = function(T) return (AI_Influence.WorldStatementsFor and AI_Influence.WorldStatementsFor(T.fac)) or nil end   -- CLAUDE SETUP-1 STATEMENTS (300)
CR["council.claims"] = function(T) return (AI_Influence.ClaimsCouncilBlock and AI_Influence.ClaimsCouncilBlock(T.fac)) or nil end   -- CLAUDE SPEC-MIDDLEMAN P1
CR["council.temperament"] = function(T)
    local fac, pic, reasons, legal = T.fac, T.pic, T.reasons, T.legal
    local lines, gl, gs, harmsBlk, econBlk, anyDemand, anyAmount = T.lines, T.gl, T.gs, T.harmsBlk, T.econBlk, T.anyDemand, T.anyAmount
        local s = (AI_Influence.CultureDescriptor and (" Temperament: " .. AI_Influence.CultureDescriptor(fac) .. ".") or "")
    if s == "" then return nil end
    return s
end
CR["council.realm"] = function(T)
    local fac, pic, reasons, legal = T.fac, T.pic, T.reasons, T.legal
    local lines, gl, gs, harmsBlk, econBlk, anyDemand, anyAmount = T.lines, T.gl, T.gs, T.harmsBlk, T.econBlk, T.anyDemand, T.anyAmount
        local s = "\nYOUR REALM (engine facts, not rumours):\n" .. AI_Influence.StratPictureText(pic)
    if s == "" then return nil end
    return s
end
-- GEMINI SECTOR-ROLES-1: nil when empty so council_baseline.json parity stays byte-for-byte unchanged
CR["council.sectorroles"] = function(T)
    return (AI_Influence.SectorRoleCouncilBlock and AI_Influence.SectorRoleCouncilBlock(T.fac)) or nil
end
-- GEMINI SPEC-ARTOFWAR-1 S2 (#174): five-factor pre-war assessment (nil when councilPrompt=false or peacetime routine)
CR["council.artofwar"] = function(T)
    return (AI_Influence.ArtOfWarCouncilBlock and AI_Influence.ArtOfWarCouncilBlock(T.fac, T.pic, T.legal)) or nil
end
CR["council.happened"] = function(T)
    local reasons = councilReasons(T.reasons)
    -- #912 S2a (F20): a galaxy event's headline is a report on its own line, not beside the realm's record (aic_truthclass.lua)
    local s = ((AI_Influence.TruthCouncilHappened and AI_Influence.TruthCouncilHappened(reasons))
        or ("\nWHAT JUST HAPPENED: " .. ((#reasons > 0) and table.concat(reasons, "; ") or "a routine review of the realm") .. "."))
    if T.peaceFacts and #T.peaceFacts > 0 then s = s .. "\nPEACE TALKS:\n" .. table.concat(T.peaceFacts, "\n") end
    if T.holdReview and T.holdReview.brief then s = s .. T.holdReview.brief end
    if s == "" then return nil end
    return s
end
CR["council.goals"] = function(T)
    local fac, pic, reasons, legal = T.fac, T.pic, T.reasons, T.legal
    local lines, gl, gs, harmsBlk, econBlk, anyDemand, anyAmount = T.lines, T.gl, T.gs, T.harmsBlk, T.econBlk, T.anyDemand, T.anyAmount
        local s = AI_Influence.StratGoalsText((AI_Influence._stratSt or {}).goals, fac)
    if s == "" then return nil end
    return s
end
CR["council.service"] = function(T)
    local fac, pic, reasons, legal = T.fac, T.pic, T.reasons, T.legal
    local lines, gl, gs, harmsBlk, econBlk, anyDemand, anyAmount = T.lines, T.gl, T.gs, T.harmsBlk, T.econBlk, T.anyDemand, T.anyAmount
        -- #616 the player's record with this faction (contracts done and failed) - a leader weighs it too
        local s = ((AI_Influence.ServiceLineFor and AI_Influence.ServiceLineFor(fac)) or "")
    if s == "" then return nil end
    return s
end
CR["council.battles"] = function(T)
    local fac, pic, reasons, legal = T.fac, T.pic, T.reasons, T.legal
    local lines, gl, gs, harmsBlk, econBlk, anyDemand, anyAmount = T.lines, T.gl, T.gs, T.harmsBlk, T.econBlk, T.anyDemand, T.anyAmount
        local s = ((AI_Influence.BattleLineFor and AI_Influence.BattleLineFor(fac)) or "")   -- #629 its battles, under its own names
    if s == "" then return nil end
    return s
end
-- CLAUDE (Codex paused) 542 DEAD-WORLD E1: a council reads the public story of its realm's open affairs before it decides - each
-- open storyline, its chapter and its beats with the councils' own public words (A.StoryThreadFor: public events only, read-only,
-- {} when Storylines is OFF). Nothing when there is none, or when "A council speaks" is BRIEFLY.
CR["council.story"] = function(T)
    if tonumber(AI_Influence.COUNCIL_VOICE) == 0 then return nil end
    local ok, L = pcall(function() return AI_Influence.StoryThreadFor and AI_Influence.StoryThreadFor(T.fac, 3, 6) end)
    if not ok or type(L) ~= "table" or #L == 0 then return nil end
    return "\nTHE STORY SO FAR (the public record of your realm's open affairs; your next move is its next chapter):\n" .. table.concat(L, "\n")
end
CR["council.intel"] = function(T)
    local fac, pic, reasons, legal = T.fac, T.pic, T.reasons, T.legal
    local lines, gl, gs, harmsBlk, econBlk, anyDemand, anyAmount = T.lines, T.gl, T.gs, T.harmsBlk, T.econBlk, T.anyDemand, T.anyAmount
        local s = AI_Influence.StratIntelBlock(fac, AI_Influence._facLedger and AI_Influence._facLedger[fac],
            (AI_Influence.GameDay and AI_Influence.GameDay()) or 0)   -- #716 plan with what you actually know
    if AI_Influence.CouncilIntelWhy then pcall(AI_Influence.CouncilIntelWhy, AI_Influence._stratIntelRanked, T.situation) end   -- #912 C5d-0 the record only
    if s == "" then return nil end
    return s
end
CR["council.promotions"] = function(T)
    local fac, pic, reasons, legal = T.fac, T.pic, T.reasons, T.legal
    local lines, gl, gs, harmsBlk, econBlk, anyDemand, anyAmount = T.lines, T.gl, T.gs, T.harmsBlk, T.econBlk, T.anyDemand, T.anyAmount
        local s = ((AI_Influence.FactionPromotionBlock and AI_Influence.FactionPromotionBlock(fac)) or "")   -- #633 its officers recommended for promotion
    if s == "" then return nil end
    return s
end
CR["council.grievances"] = function(T)
    local fac, pic, reasons, legal = T.fac, T.pic, T.reasons, T.legal
    local lines, gl, gs, harmsBlk, econBlk, anyDemand, anyAmount = T.lines, T.gl, T.gs, T.harmsBlk, T.econBlk, T.anyDemand, T.anyAmount
        local s = ((#gs > 0) and ("\nGRIEVANCES AND CLAIMS (facts - reasons your realm could give for hostility; acting on them is your choice):\n" .. table.concat(gs, "\n")) or "")
    if s == "" then return nil end
    return s
end
CR["council.harms"] = function(T)
    local fac, pic, reasons, legal = T.fac, T.pic, T.reasons, T.legal
    local lines, gl, gs, harmsBlk, econBlk, anyDemand, anyAmount = T.lines, T.gl, T.gs, T.harmsBlk, T.econBlk, T.anyDemand, T.anyAmount
        local s = tostring(harmsBlk or "")   -- #898 DATED HARMS: what was done to us, seen or traced, dated in hours
    if s == "" then return nil end
    return s
end
-- CALL-3 the public record of exposed bluffs (aic_bluffcall.lua; nil = nothing to say, or "Bluffs can be called" OFF)
CR["council.credibility"] = function(T)
    local s = (AI_Influence.BluffCredibilityBlock and AI_Influence.BluffCredibilityBlock(T.fac)) or nil
    if not s or s == "" then return nil end
    return s
end
CR["council.doctrine"] = function(T)
    local fac, pic, reasons, legal = T.fac, T.pic, T.reasons, T.legal
    local lines, gl, gs, harmsBlk, econBlk, anyDemand, anyAmount = T.lines, T.gl, T.gs, T.harmsBlk, T.econBlk, T.anyDemand, T.anyAmount
        -- #599 SPEC-598 S2: the faction's own doctrine document (empty when doctrine documents are off)
        local s = ((AI_Influence.FactionDoctrineBlock and AI_Influence.FactionDoctrineBlock(fac)) or "")
    if s == "" then return nil end
    return s
end
CR["council.law"] = function(T)
    local fac, pic, reasons, legal = T.fac, T.pic, T.reasons, T.legal
    local lines, gl, gs, harmsBlk, econBlk, anyDemand, anyAmount = T.lines, T.gl, T.gs, T.harmsBlk, T.econBlk, T.anyDemand, T.anyAmount
        local s = ((AI_Influence.LawPromptCouncil and AI_Influence.LawPromptCouncil(fac, reasons, gl, ((AI_Influence._stratSt or {}).griev or {})[fac])) or "")   -- #887 its own law, when what happened is a matter for it (a spy caught in the realm always is)
    if s == "" then return nil end
    return s
end
CR["council.court"] = function(T)
    local fac, pic, reasons, legal = T.fac, T.pic, T.reasons, T.legal
    local lines, gl, gs, harmsBlk, econBlk, anyDemand, anyAmount = T.lines, T.gl, T.gs, T.harmsBlk, T.econBlk, T.anyDemand, T.anyAmount
        local s = ((AI_Influence.PeopleCourtBlock and AI_Influence.PeopleCourtBlock(fac, legal)) or "")   -- #790 voices at court
    if s == "" then return nil end
    return s
end
CR["council.econ"] = function(T)
    local fac, pic, reasons, legal = T.fac, T.pic, T.reasons, T.legal
    local lines, gl, gs, harmsBlk, econBlk, anyDemand, anyAmount = T.lines, T.gl, T.gs, T.harmsBlk, T.econBlk, T.anyDemand, T.anyAmount
        local okI, inKind=pcall(function()return AI_Influence.InKindCouncilBlock and AI_Influence.InKindCouncilBlock(fac) or "" end)
        local s = tostring(econBlk or "") .. ((okI and inKind) or "")   -- #890 trade and sanctions, as facts (#898: under pcall above)
    if s == "" then return nil end
    return s
end
CR["council.tradewar"] = function(T)
    local fac, pic, reasons, legal = T.fac, T.pic, T.reasons, T.legal
    local lines, gl, gs, harmsBlk, econBlk, anyDemand, anyAmount = T.lines, T.gl, T.gs, T.harmsBlk, T.econBlk, T.anyDemand, T.anyAmount
        local s = ((AI_Influence.TradeWarCouncilBlock and AI_Influence.TradeWarCouncilBlock(fac, legal)) or "")   -- #895 S1 the enemy's shipping lanes, as facts
    if s == "" then return nil end
    return s
end
CR["council.moves"] = function(T)
    local fac, pic, reasons, legal = T.fac, T.pic, T.reasons, T.legal
    local lines, gl, gs, harmsBlk, econBlk, anyDemand, anyAmount = T.lines, T.gl, T.gs, T.harmsBlk, T.econBlk, T.anyDemand, T.anyAmount
        -- #912 C5f-1 GROUPED shows its joined lines; FULL (and the measure, below) read every move's own line
        -- CLAUDE build 1031 (#187): a grouping error must never take the moves out of the prompt (the compiler drops a failed block,
        -- and the council then answers with no move at all - seen in the bench): fall back to the FULL lines and say so in the log
        local shown = lines
        if tonumber(AI_Influence.COUNCIL_MOVES) == 2 and AI_Influence.CouncilMovesGrouped then
            local okG, grouped = pcall(AI_Influence.CouncilMovesGrouped, legal, lines, fac, pic)
            if okG and type(grouped) == "table" and #grouped > 0 then shown = grouped
            else log("AIC STRAT council moves: grouping failed (" .. tostring(grouped) .. ") - the full list is shown") end
        end
        local s = "\nThese are the ONLY moves open to you now:\n" .. table.concat(shown, "\n")
    if AI_Influence.CouncilMovesWhy then pcall(AI_Influence.CouncilMovesWhy, T) end   -- #912 C5f-0 what the moves spend, for the briefing record only
    if s == "" then return nil end
    return s
end
CR["council.think"] = function(T)
    local fac, pic, reasons, legal = T.fac, T.pic, T.reasons, T.legal
    local lines, gl, gs, harmsBlk, econBlk, anyDemand, anyAmount = T.lines, T.gl, T.gs, T.harmsBlk, T.econBlk, T.anyDemand, T.anyAmount
    local hasWarPay = false
    for _, a in ipairs(legal or {}) do
        if a.kind == "demand_reparations" or a.kind == "surrender" then hasWarPay = true; break end
    end
        local s = "\nThink as your leadership would: your allies, your enemies, whether you can sustain a war, what your people believe."
        -- #590t live: Split's assessment claimed it was "crushing Xenon" with 102 warships against 399
        -- C-BLUFF-1 (Ken 2026-10-28: "what they know is true, what they say is free, what they do is real"): the assessment stays
        -- private and true; the public statement may bluff, declared. OFF = the old sentence, byte for byte.
        .. ((AI_Influence.COUNCIL_BLUFF ~= false) and (" Your assessment is PRIVATE and must agree with the facts above. Your statement is PUBLIC and may"
            .. " serve you: a leadership may bluff, threaten or spin - claim strength it lacks, or hide strength it has - when that is its character"
            .. " and the moment calls for it. If your statement deliberately says what the facts above do not support, set \"bluff\": true."
            .. (hasWarPay and (" War-ending direction: \"demand_reparations\" demands tribute FROM the enemy TO you (a winning enemy will refuse);"
                .. " \"surrender\" pays reparations FROM your treasury TO the enemy to end a war you are losing; \"seek_peace\" offers white peace with no payment either way.") or ""))
            or " Your assessment must agree with the facts above - pride may colour your words, never the numbers.")
    if s == "" then return nil end
    return s
end
CR["council.output"] = function(T)
    local fac, pic, reasons, legal = T.fac, T.pic, T.reasons, T.legal
    local lines, gl, gs, harmsBlk, econBlk, anyDemand, anyAmount = T.lines, T.gl, T.gs, T.harmsBlk, T.econBlk, T.anyDemand, T.anyAmount
        -- CLAUDE build 1036 (#187 PROMPT-DIET-1): the fields marked ONLY came back as null on every call - left out when they do not apply
        local s = '\nAnswer ONLY with JSON, leaving out any field marked ONLY when it does not apply: {"assessment":"<2 sentences: our situation as we see it>","posture":"expand|hold|consolidate|sue_for_peace",'
        .. (T.holdReview and '"hold_reason":"<ONLY for hold: give your own reason, considering current facts>",' or '')
        .. '"action":"<one move from the list>","target":"<its faction id, or none>","amount":<credits, ONLY for demand_reparations or surrender'
        .. (anyAmount and ', or a move whose line says Name "amount"' or '') .. '>,'
        .. (anyDemand and '"demand":"<ONLY if your move\'s line shows one: copy it exactly>",' or '')   -- #890
        .. ((AI_Influence.COUNCIL_BLUFF ~= false) and '"bluff":<true ONLY if your public statement deliberately misstates the facts, else false>,' or '')   -- C-BLUFF-1
        .. ((AI_Influence.RumourSchemaFields and AI_Influence.RumourSchemaFields(legal)) or '')   -- CLAUDE W1c: only when spread_rumour is listed
        -- CLAUDE (Codex paused) 542 DEAD-WORLD E2/E3: the public word is a proclamation in the leader's voice; a hold names its dissent.
        -- BRIEFLY (COUNCIL_VOICE 0) = the old line, byte for byte.
        .. ((tonumber(AI_Influence.COUNCIL_VOICE) ~= 0)
            and ('"dissent":"<ONLY for hold: one sentence - who at your court argued for acting, what they wanted, and why they did not'
                .. ' carry the council. Name a voice listed above if one is; otherwise a part of your court (the admirals, the merchants,'
                .. ' the priests). Never invent a person>",'
                .. '"statement":"<your public proclamation: 3-5 sentences in your leader\'s own voice, first person plural - what was'
                .. ' decided and why, for the whole galaxy to read>"}')
            or '"statement":"<your public statement, 1-2 sentences, first person plural>"}')
    if s == "" then return nil end
    return s
end
-- #912 C5f-1 (Ken 2026-10-29: "Council moves listed" FULL / GROUPED): 1 = FULL, one line per move (as built); 2 = GROUPED - the moves
-- of one kind whose lines differ by target alone become one line naming every target's id. A move with anything of its own (its
-- reasons, casus belli, terms, front, words, note, demand or a module's own text) keeps its line. The answer is checked against
-- the same legal list (StratCouncilAnswer), so a grouped move is exactly as legal as a listed one. SETTING POLITICAL > COUNCILS.
-- the default GROUPED was chosen by the floor-model probe (tools/council_floor_probe.py, gpt-oss-120b, 2026-10-29): 22 replies,
-- all valid and legal in both arms, the kinds chosen unchanged (denounce:boron 3/3 when pushed toward a grouped move), the moves
-- block a third shorter
AI_Influence.COUNCIL_MOVES = AI_Influence.COUNCIL_MOVES or 2
-- C-BLUFF-1 "Councils may bluff": ON by default (the public statement may bluff, declared; the private assessment stays true)
if AI_Influence.COUNCIL_BLUFF == nil then AI_Influence.COUNCIL_BLUFF = true end
if AI_Influence.COUNCIL_VOICE == nil then AI_Influence.COUNCIL_VOICE = 1 end   -- 542: 1 = AS A PROCLAMATION, 0 = BRIEFLY (aic_tune.lua p_councilVoice)
-- #75: demand_reparations stays ungrouped so the floor model sees explicit payment direction (THEY pay YOU) and fleet counts per war
local GROUP_KINDS = { denounce = true, seek_peace = true, surrender = true }
local function warFleets(pic, target)
    if type(pic) ~= "table" or pic.fc == nil or not target then return "" end
    local tfc = AI_Influence._strat and AI_Influence._strat[target] and AI_Influence._strat[target].fc
    if tfc == nil then
        for _, w in ipairs(pic.wars or {}) do if w.enemy == target and w.theirFc ~= nil then tfc = w.theirFc; break end end
    end
    if tfc == nil then return "" end
    return " [warships: yours " .. tostring(pic.fc) .. ", theirs " .. tostring(tfc) .. "]"
end
local function bareMove(a, pic)
    return GROUP_KINDS[a.kind] and a.target and a.target ~= "none" and not (a.reasons and #a.reasons > 0) and not a.cb and not a.note
        and not a.text and not a.demand and not a.said and not a.amount and not a.sector and not a.front
        and not (a.kind == "surrender" and warFleets(pic, a.target) ~= "")
end
-- pure: legal (the moves), lines (their FULL lines, in the same order) -> the lines GROUPED shows
function AI_Influence.CouncilMovesGrouped(legal, lines, fac, pic)
    local byKind, out, done = {}, {}, {}
    -- CLAUDE build 1033 (#187 PROMPT-DIET-1): each grouped line named its realms "(id = name; ...)" again; the names are now one
    -- legend at the head of the list, and every demand_reparations line keeps its own direction (FROM them: THEY pay YOU, #75)
    -- while the rest of that explanation is said once
    local legend, legendSeen, repNote = {}, {}, false
    local function noteNames(g)
        for _, x in ipairs(g) do
            if not legendSeen[x.target] then legendSeen[x.target] = true; legend[#legend + 1] = x.target .. " = " .. tostring(fname(x.target)) end
        end
    end
    for _, a in ipairs(legal or {}) do
        if bareMove(a, pic) then byKind[a.kind] = byKind[a.kind] or {}; table.insert(byKind[a.kind], a) end
    end
    -- CLAUDE build 1031 (#187 PROMPT-DIET-1, live councils: the moves block 1,180 tokens a call): two more kinds whose lines differ
    -- by target alone - breaking an alliance; spreading a rumour (each target's audience kept, said once). demand_reparations stays
    -- a line per enemy (#75).
    local plain = function(a) return a.target and a.target ~= "none" and not (a.reasons and #a.reasons > 0) and not a.cb and not a.note
        and not a.demand and not a.said and not a.sector and not a.front end
    -- aid_ally is NOT grouped: Player2 bench (build 1031) - with an ally begging for credits the grouped "send that ally aid" line
    -- lost to commission_warships 4/4 where the named line won 4/4; a plea must meet its own named move
    local xg = { break_alliance = {}, spread_rumour = {} }
    for _, a in ipairs(legal or {}) do
        if xg[a.kind] and plain(a) and (a.kind ~= "break_alliance" or not a.text)
            and (a.kind ~= "spread_rumour" or type(a.aud) == "table") then
            table.insert(xg[a.kind], a)
        end
    end
    local function xline(kind)
        local g = xg[kind]
        local ids, names = {}, {}
        for _, x in ipairs(g) do ids[#ids + 1] = '"' .. x.target .. '"'; names[#names + 1] = x.target .. " = " .. tostring(fname(x.target)) end
        local head = '- "action":"' .. kind .. '","target": one of ' .. table.concat(ids, " / ") .. ' = '
        noteNames(g)
        if kind == "break_alliance" then
            return head .. string.format(KIND_TEXT[kind] or "break your alliance with %s", "that realm")
        end
        -- spread_rumour: the audiences, said once if every target shares them, else per target
        local function audText(aud, about)
            local t = {}
            for _, x in ipairs(aud) do t[#t + 1] = '"' .. x .. '" (' .. tostring(fname(x)) .. ')' end
            return table.concat(t, " or ")
        end
        local same = true
        for _, x in ipairs(g) do if table.concat(x.aud, ",") ~= table.concat(g[1].aud, ",") then same = false; break end end
        local among
        if same then among = audText(g[1].aud) else
            local per = {}
            for _, x in ipairs(g) do per[#per + 1] = 'about "' .. x.target .. '": ' .. audText(x.aud) end
            among = table.concat(per, "; ")
        end
        return head .. "have your agents put a story about that realm about among another realm's people - never announced, and it may be"
            .. " traced back to you. Who hears it goes in \"among\": " .. among .. "; the story itself, one sentence, in \"story\""
    end
    for i, a in ipairs(legal or {}) do
        local g = bareMove(a, pic) and byKind[a.kind] or nil
        local xk = xg[a.kind] and #xg[a.kind] >= 2 and a.kind or nil
        local inX = false
        if xk then for _, x in ipairs(xg[xk]) do if x == a then inX = true; break end end end
        if inX then
            if not done[xk] then done[xk] = true; out[#out + 1] = xline(xk) end
        elseif g and #g >= 2 then
            if not done[a.kind] then
                done[a.kind] = true
                local ids, names = {}, {}
                for _, x in ipairs(g) do ids[#ids + 1] = '"' .. x.target .. '"'; names[#names + 1] = x.target .. " = " .. tostring(fname(x.target)) end
                local grpDesc = (a.kind == "seek_peace")
                    and "offer unconditional white peace to that realm - neither side pays (they decide at their own council)"
                    or string.format(KIND_TEXT[a.kind] or a.kind, "that realm")
                noteNames(g)
                out[#out + 1] = '- "action":"' .. a.kind .. '","target": one of ' .. table.concat(ids, " / ") .. ' = ' .. grpDesc
            end
        elseif a.kind == "demand_reparations" and not a.text then
            if not repNote then
                repNote = true
                out[#out + 1] = "(every demand_reparations below is your price for peace: name the amount; a winning enemy is unlikely to pay;"
                    .. " they decide at their own council)"
            end
            out[#out + 1] = '- "action":"demand_reparations","target":"' .. a.target .. '" = demand victor\'s reparations FROM '
                .. tostring(fname(a.target)) .. ': THEY pay YOU'
                .. warFleets(pic, a.target) .. (a.note and (" - " .. a.note) or "")
        elseif a.kind == "surrender" and not a.text then
            out[#out + 1] = '- "action":"surrender","target":"' .. a.target .. '" = surrender to '
                .. tostring(fname(a.target)) .. ': the war ends now and YOU pay THEM reparations - name the amount'
                .. warFleets(pic, a.target) .. (a.note and (" - " .. a.note) or "")
        elseif a.kind == "seek_peace" and not a.text and not (a.reasons and #a.reasons > 0) and not a.cb then
            out[#out + 1] = '- "action":"seek_peace","target":"' .. a.target .. '" = offer unconditional white peace to '
                .. tostring(fname(a.target)) .. ' - neither side pays (they decide at their own council)'
                .. warFleets(pic, a.target) .. (a.note and (" - " .. a.note) or "")
        else
            out[#out + 1] = lines[i]
        end
    end
    if #legend > 0 then table.insert(out, 1, "(realm ids in the moves below: " .. table.concat(legend, "; ") .. ")") end
    return out
end
-- CODEX ACCORDS A1: same provider for direct and compiled prompts; the offered answer ids are never inferred later.
local treatyMovesBase=CR["council.moves"]
CR["council.moves"]=function(T)
    local text=treatyMovesBase(T)
    local extra=AI_Influence.TreatyCouncilPrompt and AI_Influence.TreatyCouncilPrompt(T.legal and T.legal.treaty) or ""
    return extra~="" and (text.."\n"..extra) or text
end

local treatyOutputBase=CR["council.output"]
CR["council.output"]=function(T)
    local text=treatyOutputBase(T)
    if T.legal and T.legal.treaty and type(text)=="string" and text:sub(-1)=="}" then
        return text:sub(1,-2)..',"answer":"<one complete Accord answer id printed above>","answer_statement":"<your words about that proposal>"}'
    end
    return text
end
-- CLAUDE (Gemini offline) build 991 (#79): the yards' answer - the realm pays for the hulls the job engine actually took on, and
-- the commission is an event the galaxy hears
function AI_Influence.StratOnBuildPlaced(param)
    local r = {}
    for part in tostring(param or ""):gmatch("[^|]+") do
        local k, v = part:match("^([^=]+)=(.*)$")
        if k then r[k] = v end
    end
    local pend = AI_Influence._commissionPending and AI_Influence._commissionPending[r.order or ""]
    if not pend then return false end
    AI_Influence._commissionPending[r.order] = nil
    local found = math.max(0, math.min(pend.count, math.floor(tonumber(r.found) or 0)))
    if found == 0 then
        log("AIC STRAT COMMISSION " .. pend.fac .. " - its yards took no order (no free slot); nothing paid")
        return true
    end
    local cost = found * pend.price
    local noun = (pend.size == "miner") and "mining ship(s)" or ((pend.size == "trader") and "freighter(s)" or "warship(s)")
    -- build 1011 (review P2, #79): the yards really took the order, so the commission stands; but with realm treasuries switched
    -- OFF since it was placed nothing is debited, and the record says so instead of naming a price nobody paid
    local debited = 0
    if AI_Influence.TREASURY_ENABLED and AI_Influence.TreasuryMove then
        AI_Influence.TreasuryMove(pend.fac, nil, cost, "commissioned " .. found .. " " .. noun .. " from its own yards")
        debited = cost
    end
    log("AIC STRAT COMMISSIONED " .. pend.fac .. " " .. found .. " of " .. pend.count .. " " .. pend.size .. " hull(s), "
        .. ((debited > 0) and (cost .. " Cr") or "nothing debited (realm treasuries are off)"))
    if AI_Influence.BusEmit then
        local pic = AI_Influence._strat and AI_Influence._strat[pend.fac]
        local name = AI_Influence.FacDisplay and AI_Influence.FacDisplay(type(pic) == "table" and pic.name or nil, pend.fac) or pend.fac
        pcall(AI_Influence.BusEmit, { source = "strategy", type = (noun == "warship(s)") and "war" or "trade",
            subtype = (noun == "warship(s)") and "commission_warships" or ((pend.size == "miner") and "commission_miners" or "commission_freighters"),
            who = pend.fac, whoName = name,
            target = pend.fac, vis = "public", act = true, what = name .. " commissioned " .. found .. " new " .. noun .. " from its shipyards." })
    end
    return true
end
if RegisterEvent then RegisterEvent("AIChat.build_placed", function(_, p) pcall(AI_Influence.StratOnBuildPlaced, p) end) end

-- build 995 (#179): blockades - the engine's reports (md/aic_blockade.xml)
local function bkv(param)
    local r = {}
    for part in tostring(param or ""):gmatch("[^|]+") do
        local k, v = part:match("^([^=]+)=(.*)$")
        if k then r[k] = v end
    end
    return r
end
local function bname(f)
    local pic = AI_Influence._strat and AI_Influence._strat[f]
    return AI_Influence.FacDisplay and AI_Influence.FacDisplay(type(pic) == "table" and pic.name or nil, f) or f
end
-- the MD side hears the setting (it stops enforcing and lifts every blockade at OFF)
function AI_Influence.BlockadeMdConfig()
    if not AddUITriggeredEvent then return false end
    AI_Influence._blockModeSent = tonumber(AI_Influence.BLOCKADE.mode) or 0
    AddUITriggeredEvent("ai_influence", "aic_blockade", { op = "mode", mode = AI_Influence._blockModeSent })
    return true
end
function AI_Influence.BlockadeOnRich(param)
    local r = bkv(param)
    local f = tostring(r.fac or "")
    if f == "" then return false end
    AI_Influence._blockRich[f] = { sec = r.sec, ware = r.ware, r = tonumber(r.r) or 0, v = tonumber(r.v) or 0 }
    if r.act == "1" then
        local a = AI_Influence._blockActive[f] or {}
        a.sec, a.allies = r.asec, (r.allies == "1")
        AI_Influence._blockActive[f] = a
    else
        AI_Influence._blockActive[f] = nil
    end
    if AI_Influence._blockModeSent ~= (tonumber(AI_Influence.BLOCKADE.mode) or 0) then AI_Influence.BlockadeMdConfig() end
    return true
end
function AI_Influence.BlockadeOnState(param)
    local r = bkv(param)
    local f, op = tostring(r.fac or ""), tostring(r.op or "")
    if f == "" then return false end
    local name = bname(f)
    if op == "start" and r.ok == "1" then
        AI_Influence._blockActive[f] = { sec = r.sec, allies = (r.allies == "1"), victims = {} }
        local whom = (r.allies == "1") and "every other realm's miners and freighters, its allies' too" or "other realms' miners and freighters"
        log("AIC STRAT BLOCKADE STARTED " .. f .. " " .. tostring(r.sec) .. " guards=" .. tostring(r.guards) .. " [" .. tostring(r.names) .. "]")
        if AI_Influence.BusEmit then
            pcall(AI_Influence.BusEmit, { source = "strategy", type = "trade", subtype = "blockade", who = f, whoName = name,
                target = f, where = r.sec, vis = "public", act = true,
                what = name .. " blockaded " .. tostring(r.sec) .. " and turns back " .. whom .. "." })
        end
        return true
    elseif op == "start" then
        log("AIC STRAT BLOCKADE REFUSED " .. f .. " " .. tostring(r.sec) .. ": " .. tostring(r.why))
        return true
    end
    local had = AI_Influence._blockActive[f]
    if op == "unmanned" then
        log("AIC STRAT BLOCKADE UNMANNED " .. f .. " " .. tostring(r.sec) .. " - no warship of the realm there, nobody is stopped")
        return true
    end
    AI_Influence._blockActive[f] = nil
    log("AIC STRAT BLOCKADE ENDED " .. f .. " " .. tostring(r.sec) .. " (" .. op .. ") after " .. tostring(r.stops) .. " ships turned back")
    if had and AI_Influence.BusEmit then
        local how = (op == "lifted") and " lifted its blockade of " or ((op == "lost") and " lost the sector it blockaded, " or " ended its blockade of ")
        pcall(AI_Influence.BusEmit, { source = "strategy", type = "trade", subtype = "blockade_end", who = f, whoName = name,
            target = f, where = r.sec, vis = "public", act = true, what = name .. how .. tostring(r.sec) .. "." })
    end
    return true
end
-- a ship turned back: the first time a realm is stopped by a blockade its council is pressed to answer, and it is a grievance
function AI_Influence.BlockadeOnStop(param)
    local r = bkv(param)
    local f, v = tostring(r.fac or ""), tostring(r.victim or "")
    if f == "" or v == "" or f == v then return false end
    local act = AI_Influence._blockActive[f] or { sec = r.sec, victims = {} }
    AI_Influence._blockActive[f] = act
    act.victims = act.victims or {}
    local n = (act.victims[v] or 0) + 1
    act.victims[v] = n
    log("AIC STRAT BLOCKADE STOP " .. f .. " turned back " .. tostring(r.ship) .. " (" .. v .. ") from " .. tostring(r.sec) .. " #" .. n)
    if n > 1 then return true end
    local name, vname = bname(f), bname(v)
    local ally = (r.ally == "1")
    local why = name .. " turned back our " .. tostring(r.ship) .. " from " .. tostring(r.sec)
        .. (ally and " - our own ally shuts us out of its riches" or " - it blockades the sector")
    local evPayload = { source = "strategy", type = "war", subtype = "blockade_stop", who = f, whoName = name,
        target = v, targetName = vname, where = r.sec, vis = "public", act = true,
        what = name .. "'s warships turned back " .. vname .. "'s " .. tostring(r.ship) .. " from " .. tostring(r.sec) .. "." }
    local enqueue = AI_Influence.FrameWorkEnqueue
    if AI_Influence.StratEngage then
        local engageFn = function() pcall(AI_Influence.StratEngage, v, ally and 30 or 15, why) end
        if enqueue then enqueue("blockade:engage", engageFn) else engageFn() end
    end
    if AI_Influence.CoalitionWaveRecordGrievance then
        local gravFn = function() pcall(AI_Influence.CoalitionWaveRecordGrievance, f, v, "blockade") end
        if enqueue then enqueue("blockade:grievance", gravFn) else gravFn() end
    end
    if AI_Influence.BusEmit then
        local busFn = function() pcall(AI_Influence.BusEmit, evPayload) end
        if enqueue then enqueue("blockade:bus", busFn) else busFn() end
    end
    return true
end
if RegisterEvent then
    RegisterEvent("AIChat.blockade_rich", function(_, p) pcall(AI_Influence.BlockadeOnRich, p) end)
    RegisterEvent("AIChat.blockade_state", function(_, p) pcall(AI_Influence.BlockadeOnState, p) end)
    RegisterEvent("AIChat.blockade_stop", function(_, p) pcall(AI_Influence.BlockadeOnStop, p) end)
end

-- GEMINI WAR-LEDGER-1 S1: append open-war loss ledger when this realm is at war (empty string when none -> baseline parity)
local warLedgerBattlesBase = CR["council.battles"]
CR["council.battles"] = function(T)
    local text = warLedgerBattlesBase(T) or ""
    local extra = AI_Influence.WarLedgerCouncilBlock and AI_Influence.WarLedgerCouncilBlock(T.fac) or ""
    if extra == "" then return text ~= "" and text or nil end
    return (text ~= "" and (text .. "\n" .. extra) or extra)
end

for id, fn in pairs(CR) do
    if AI_Influence.PROVIDERS and AI_Influence.PROVIDERS[id] then AI_Influence.PROVIDERS[id].render = fn end
end
AI_Influence.PLANS = AI_Influence.PLANS or {}
AI_Influence.PLANS.council = {
    { s = "the moves, the grievances and the facts blocks (#590s, #610, #898, #890)", fn = function(T)
        local fac, pic, reasons, legal = T.fac, T.pic, T.reasons, T.legal
        local lines = {}
        local anyDemand = false   -- #890 the answer's "demand" field is asked for only when a listed move has one
        local anyAmount = false   -- #890 review #2: a listed move that says Name "amount" is named in the amount field's rule too
        for _, a in ipairs(legal) do
            if a.demand then anyDemand = true end
            if a.lo and a.hi then anyAmount = true end
            -- #590s each move in its exact JSON form, so the floor model copies it rather than paraphrasing it
            -- #890 a move with a demand carries it in its JSON line (one exact line per demand); a module's move brings its own words
            lines[#lines + 1] = '- "action":"' .. a.kind .. '","target":"' .. a.target .. '"' .. (a.demand and (',"demand":"' .. a.demand .. '"') or '') .. ' = '
                .. (a.text or string.format(KIND_TEXT[a.kind] or a.kind, fname(a.target)))
                .. ((a.kind == "accept_peace" and a.amount) and ((a.payer == fac) and (" - THEIR TERMS: you pay them " .. a.amount .. " Cr")
                    or (" - THEIR TERMS: they pay you " .. a.amount .. " Cr")) or "")
                .. ((a.reasons and #a.reasons > 0) and (" - YOUR REASONS: " .. table.concat(a.reasons, "; ")) or (a.cb and (" - YOUR CASUS BELLI: " .. a.cb) or ""))   -- #898
                .. (((a.kind == "reinforce_front" or a.kind == "launch_offensive") and a.sector) and (" - THE FRONT: " .. a.sector .. (a.front and (" ('" .. a.front .. "')") or "")) or "")
                .. ((a.said and a.kind == "accept_peace") and (" - THEIR WORDS (through " .. tostring(a.via or "an envoy") .. "): \"" .. tostring(a.said) .. "\"") or "")
                .. (a.note and (" - " .. a.note) or "")   -- #788
        end
        -- #610 S1 the grievances as facts (engine and ledger truth), listed - never ranked, never a recommendation
        local gl = {}
        local gs = {}   -- #898 the law reads every line (gl, dated reasons included); GRIEVANCES lists the STANDING ones (dated: DATED HARMS)
        for _, g in ipairs(((AI_Influence._stratSt or {}).griev or {})[fac] or {}) do
            gl[#gl + 1] = "- " .. g.text
            if not g.dated then gs[#gs + 1] = "- " .. g.text end
        end
        -- #898 the facts blocks never take the prompt down with them (E1: EconCouncilBlock was joined with no pcall)
        local okH, harmsBlk = pcall(function() return (AI_Influence.HarmsCouncilBlock and AI_Influence.HarmsCouncilBlock(fac, legal)) or "" end)
        if not okH then log("AIC STRAT council facts error (harms): " .. tostring(harmsBlk)); harmsBlk = "" end
        local okE, econBlk = pcall(function() return (AI_Influence.EconCouncilBlock and AI_Influence.EconCouncilBlock(fac, legal)) or "" end)
        if not okE then log("AIC STRAT council facts error (econ): " .. tostring(econBlk)); econBlk = "" end
        T.lines, T.gl, T.gs, T.harmsBlk, T.econBlk, T.anyDemand, T.anyAmount = lines, gl, gs, harmsBlk, econBlk, anyDemand, anyAmount
    end },
    { r = "council.identity" }, { r = "council.constitution" }, { r = "council.leader" }, { r = "council.temperament" }, { r = "council.realm" }, { r = "council.sectorroles" }, { r = "council.artofwar" }, { r = "council.happened" }, { r = "council.story" }, { r = "council.goals" },
    { r = "council.service" }, { r = "council.battles" }, { r = "council.intel" }, { r = "council.claims" }, { r = "council.promotions" }, { r = "council.grievances" },   -- council.claims: CLAUDE SPEC-MIDDLEMAN
    { r = "council.harms" }, { r = "council.credibility" }, { r = "council.doctrine" }, { r = "council.law" }, { r = "council.court" }, { r = "council.econ" },
    { r = "council.tradewar" }, { r = "council.moves" }, { r = "council.think" }, { r = "council.rules" }, { r = "council.output" },   -- council.rules: CLAUDE SETUP-1 (300)
    { m = "the request", fn = function(T, sys) return { { role = "system", content = sys } } end },
}
-- the same plan run directly, for a runtime where aic_compiler.lua is not loaded (a gate's own runtime, or the compiler failed
-- in game): the council is never stopped by the compiler - the same words, no briefing record, said in the log
function AI_Influence.StratCouncilDirect(T)
    local sys = ""
    for _, e in ipairs(AI_Influence.PLANS.council) do
        if e.s then e.fn(T) elseif e.r and CR[e.r] then local x = CR[e.r](T); if x then sys = sys .. x end end
    end
    return sys
end
log("aic_strategy.lua loaded (the council compiled: " .. #AI_Influence.PLANS.council .. " plan entries)")
