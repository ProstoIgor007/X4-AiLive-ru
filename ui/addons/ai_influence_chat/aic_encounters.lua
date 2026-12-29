-- aic_encounters.lua - TRAFFIC-CONTROL-1 S1c (Ken 2026-11-28):
-- AI-to-AI inspection encounter runner (3-6 exchanges, governed SendDirect, dice backstop, closed verdict menu,
-- #33 money freeze), A.EncountersView(n) for FLEET > ORDER FLOW > ENCOUNTERS, A.EncounterCutIn(id) to open native
-- comms directly onto the stopped captain with encounter context, and live listen-in when in-sector & o_trafficListen ON.
-- Its own file: aic_uix.lua is far past the editor limit. ASCII only.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][ENCOUNTERS] " .. tostring(m)) end end

A.ENCOUNTERS_V = 1
A.ENCOUNTERS_MAX = 25
A.ENCOUNTER_MIN_TURNS = 3
A.ENCOUNTER_MAX_TURNS = 6
local TOKEN = "aic_encounters"

local function emitUi(ctrl, payload, customEmit)
    if type(customEmit) == "function" then
        local ok, res = pcall(customEmit, "ai_influence", ctrl, payload)
        return ok and res ~= false
    end
    if type(A.EmitUi) == "function" then
        return A.EmitUi(ctrl, payload) == true
    end
    local add = rawget(_G, "AddUITriggeredEvent")
    if type(add) ~= "function" then return false end
    local c = tostring(ctrl or "")
    if c == "" then return false end
    local tp = type(payload)
    if tp == "table" then
        local keys = {}
        for rk, v in pairs(payload) do
            if v ~= nil and (type(rk) == "string" or type(rk) == "number") then
                local k = tostring(rk):gsub("^%$", "")
                if k ~= "" then keys[#keys + 1] = { rk = rk, k = k } end
            end
        end
        table.sort(keys, function(a, b) return a.k < b.k end)
        for i = 1, #keys do
            local k = keys[i].k
            local v = payload[keys[i].rk]
            local vt = type(v)
            if vt == "number" then add("aic_rn", k, v)
            elseif vt == "boolean" then add("aic_rb", k, v)
            else add("aic_rk", k); add("aic_rs", vt == "string" and v or tostring(v)) end
        end
        return add("aic_rgo", c) ~= false
    elseif tp == "string" then
        add("aic_rk", ""); add("aic_rs", payload); return add("aic_rgo", c) ~= false
    elseif tp == "number" then
        add("aic_rn", "", payload); return add("aic_rgo", c) ~= false
    elseif tp == "boolean" then
        add("aic_rb", "", payload); return add("aic_rgo", c) ~= false
    end
    return add("aic_rgo", c) ~= false
end

local OUTCOMES = {
    complied = true,
    confiscated = true,
    arrested = true,
    waved = true,
    fled = true,
    fought = true,
}

A.ENCOUNTER_VERDICT_CHOICES = {
    complied = true,
    confiscated = true,
    arrested = true,
    waved = true,
    fled = true,
    fought = true,
    ["continue"] = true,
}

A.ENCOUNTER_VERDICT_SYNONYMS = {
    wave = "waved",
    release = "waved",
    clear = "waved",
    pass = "waved",
    comply = "complied",
    surrender = "complied",
    submit = "complied",
    confiscate = "confiscated",
    seize = "confiscated",
    forfeit = "confiscated",
    arrest = "arrested",
    detain = "arrested",
    flee = "fled",
    run = "fled",
    escape = "fled",
    boost = "fled",
    fight = "fought",
    attack = "fought",
    engage = "fought",
    fire = "fought",
    talk = "continue",
    argue = "continue",
    parley = "continue",
    negotiate = "continue",
}

A.ENCOUNTER_INTENT_CHOICES = {
    inspect = true,
    persuade = true,
    bribe = true,
    threaten = true,
    flee = true,
    fight = true,
    comply = true,
    talk = true,
    deceive = true,
    argue = true,
}

A.ENCOUNTER_INTENT_SYNONYMS = {
    negotiate = "persuade",
    plead = "persuade",
    pay = "bribe",
    offer = "bribe",
    warn = "threaten",
    run = "flee",
    escape = "flee",
    attack = "fight",
    engage = "fight",
    surrender = "comply",
}

local ACT_FOR_OUTCOME = {
    complied = "wave",
    waved = "wave",
    confiscated = "confiscate",
    arrested = "arrest",
    fled = "flee",
    fought = "fight",
}

local ENCOUNTER_DND_TIERS = {
    { min = 35, id = "EXCEPTIONAL" },
    { min = 0, id = "SUCCESS" },
    { min = -10, id = "PARTIAL" },
    { min = -35, id = "FAIL" },
    { min = -999, id = "CATASTROPHIC" },
}

local function trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
local function squeeze(s) return trim(tostring(s or ""):gsub("[%c%s]+", " ")) end
local function lower(s) return string.lower(tostring(s or "")) end

local function cleanAsc(t, maxLen)
    t = squeeze(t)
    t = t:gsub("\226\128[\144\145\147\148]", "-"):gsub("\226\128[\137\138\175]", " "):gsub("\194\160", " ")
    t = t:gsub("\226\128[\152\153]", "'"):gsub("\226\128[\156\157]", '"'):gsub("\226\128\166", "..."):gsub("[\128-\255]", "")
    t = squeeze(t)
    if maxLen and #t > maxLen then
        t = trim(t:sub(1, math.max(1, maxLen - 3))) .. "..."
    end
    return t
end

local function ensureState()
    if type(A._encounters) ~= "table" then
        A._encounters = { seq = 0, list = {}, byId = {}, ready = false, hydrating = false }
    end
    A._encounters.seq = tonumber(A._encounters.seq) or 0
    if type(A._encounters.list) ~= "table" then A._encounters.list = {} end
    if type(A._encounters.byId) ~= "table" then A._encounters.byId = {} end
    if type(A._encounterCutIn) ~= "table" then A._encounterCutIn = {} end
    if type(A._encounterListen) ~= "table" then A._encounterListen = {} end
    return A._encounters
end
ensureState()

local function gameNow(opts)
    if type(opts) == "table" and tonumber(opts.now) then return tonumber(opts.now) end
    local ok, t = pcall(function() return A.GameSeconds and A.GameSeconds() end)
    if ok and tonumber(t) then return tonumber(t) end
    local okc, tc = pcall(function() return GetCurTime and GetCurTime() end)
    if okc and tonumber(tc) then return math.floor(tonumber(tc)) end
    return 0
end

local function djb2(s)
    local h = 5381
    s = tostring(s or "")
    for i = 1, #s do h = (h * 33 + string.byte(s, i)) % 4294967296 end
    return h
end

local function copyTurns(turns)
    local out = {}
    for _, t in ipairs(type(turns) == "table" and turns or {}) do
        if type(t) == "table" and trim(t.text) ~= "" then
            out[#out + 1] = {
                who = (t.who == "ours") and "ours" or "theirs",
                text = cleanAsc(t.text, 220),
            }
        end
    end
    return out
end

local function copyEntryPublic(e)
    local ours = type(e.ours) == "table" and e.ours or {}
    local theirs = type(e.theirs) == "table" and e.theirs or {}
    return {
        id = tonumber(e.id) or 0,
        at = tonumber(e.at) or 0,
        sector = tostring(e.sector or ""),
        ours = { name = tostring(ours.name or ""), ship = tostring(ours.ship or "") },
        theirs = {
            name = tostring(theirs.name or ""),
            ship = tostring(theirs.ship or ""),
            faction = tostring(theirs.faction or ""),
        },
        reason = tostring(e.reason or ""),
        turns = copyTurns(e.turns),
        outcome = tostring(e.outcome or "pending"),
        record = tostring(e.record or ""),
        live = (e.live == true),
    }
end

local function compactEntryForStore(e)
    local pub = copyEntryPublic(e)
    while #pub.turns > A.ENCOUNTER_MAX_TURNS do table.remove(pub.turns, 1) end
    pub.live = false
    pub.sid = tostring(e.sid or "")
    pub.cutIn = (e.cutIn == true) or nil
    pub.record = cleanAsc(pub.record, 200)
    pub.reason = cleanAsc(pub.reason, 160)
    return pub
end

local function trimList(list, byId)
    while #list > A.ENCOUNTERS_MAX do
        local dropped = table.remove(list, 1)
        if type(dropped) == "table" and type(byId) == "table" and dropped.id then
            if byId[dropped.id] == dropped then byId[dropped.id] = nil end
        end
    end
end

local function rebuildIndex(S)
    S.byId = {}
    local maxId = 0
    for _, e in ipairs(S.list) do
        if type(e) == "table" then
            local id = tonumber(e.id) or 0
            if id > 0 then
                S.byId[id] = e
                if id > maxId then maxId = id end
            end
        end
    end
    S.seq = math.max(tonumber(S.seq) or 0, maxId)
end

local function save()
    local S = ensureState()
    if S.ready ~= true then return false end
    if not (A.StoreCard and A.NewCard) then return false end
    local card = A.NewCard()
    card.encV = A.ENCOUNTERS_V
    card.seq = S.seq
    card.list = {}
    for _, e in ipairs(S.list) do
        if type(e) == "table" then
            card.list[#card.list + 1] = compactEntryForStore(e)
        end
    end
    A.StoreCard(TOKEN, card)
    return true
end

function A.EncountersMerge(S, card)
    S = S or ensureState()
    local liveEarly = {}
    for _, e in ipairs(S.list or {}) do
        if type(e) == "table" then liveEarly[#liveEarly + 1] = e end
    end
    local merged, seen = {}, {}
    local storedMax = tonumber(type(card) == "table" and card.seq) or 0
    if type(card) == "table" and type(card.list) == "table" then
        for _, h in ipairs(card.list) do
            if type(h) == "table" then
                local copy = compactEntryForStore(h)
                local key = (copy.sid ~= "" and ("s:" .. copy.sid)) or ("i:" .. tostring(copy.id))
                if not seen[key] then
                    seen[key] = true
                    merged[#merged + 1] = copy
                    if (tonumber(copy.id) or 0) > storedMax then storedMax = tonumber(copy.id) or 0 end
                end
            end
        end
    end
    local mergedEarly = false
    for _, e in ipairs(liveEarly) do
        local sid = tostring(e.sid or "")
        local key = (sid ~= "" and ("s:" .. sid)) or ("i:" .. tostring(e.id or ""))
        if not seen[key] then
            seen[key] = true
            e._preHydrate = nil
            storedMax = storedMax + 1
            e.id = storedMax
            merged[#merged + 1] = e
            mergedEarly = true
        end
    end
    S.list = merged
    S.seq = math.max(tonumber(S.seq) or 0, storedMax)
    S.ready = true
    rebuildIndex(S)
    trimList(S.list, S.byId)
    return S, mergedEarly
end

function A.EncountersHydrate()
    local S = ensureState()
    if S.hydrating then return end
    if not A.LoadCard then S.ready = true; return end
    S.hydrating = true
    A.LoadCard(TOKEN, function(card)
        S.hydrating = false
        local _, mergedEarly = A.EncountersMerge(S, card)
        log("encounters hydrated (" .. tostring(#S.list) .. " records)")
        if mergedEarly then save() end
    end)
end

function A.EncountersResetForTest(ready)
    A._encounters = { seq = 0, list = {}, byId = {}, ready = (ready == true), hydrating = false }
    A._encounterCutIn = {}
    A._encounterListen = {}
end

-- ---------------------------------------------------------------- Pure: Read-only contract getter & Cut-In prompt context
function A.EncountersView(n)
    local S = ensureState()
    if S.ready ~= true then return { available = false, list = {} } end
    local cap = math.max(1, math.min(A.ENCOUNTERS_MAX, math.floor(tonumber(n) or 20)))
    local copy = {}
    for _, e in ipairs(S.list) do
        if type(e) == "table" then copy[#copy + 1] = copyEntryPublic(e) end
    end
    table.sort(copy, function(a, b)
        if a.at ~= b.at then return a.at > b.at end
        return a.id > b.id
    end)
    local out = {}
    for i = 1, math.min(#copy, cap) do out[i] = copy[i] end
    return { available = true, list = out }
end

local function buildStopReason(stop, match)
    local parts = {}
    local wares = (type(match) == "table" and type(match.bannedIds) == "table") and match.bannedIds or {}
    if #wares > 0 then parts[#parts + 1] = "Banned: " .. table.concat(wares, ", ") end
    local wanted = (type(match) == "table" and type(match.wantedPersons) == "table") and match.wantedPersons or {}
    if #wanted > 0 then
        local wNames = {}
        for _, w in ipairs(wanted) do wNames[#wNames + 1] = tostring(w.name or "suspect") end
        parts[#parts + 1] = "Wanted: " .. table.concat(wNames, ", ")
    end
    if #parts > 0 then return table.concat(parts, "; ") end
    if tonumber(stop.harass) == 1 then return "Admiral's inspection order (harass)" end
    return "Admiral's order"
end

function A.EncounterCutIn(id)
    local S = ensureState()
    local target = nil
    local numId = tonumber(id)
    if numId and S.byId[numId] then
        target = S.byId[numId]
    else
        local sid = tostring(id or "")
        for _, e in ipairs(S.list) do
            if type(e) == "table" and (tostring(e.id) == sid or tostring(e.sid or "") == sid) then
                target = e
                break
            end
        end
    end
    if type(target) ~= "table" or target.live ~= true then return false end
    local hub = rawget(_G, "AIC_Hub_Menu")
    if type(hub) == "table" and hub.overComm then return false end

    target.cutIn = true
    target.live = false
    target.runToken = nil
    if tostring(target.outcome or "pending") == "pending" and trim(target.record) == "" then
        target.record = "commander cut in"
    end

    local stop = type(target.stop) == "table" and target.stop or {}
    local match = type(target.match) == "table" and target.match or {}
    local cutRec = {
        id = target.id,
        sid = tostring(target.sid or ""),
        at = gameNow(target.opts),
        sector = tostring(target.sector or ""),
        patrol = tostring(stop.patrol or ""),
        patrolName = tostring(stop.patrolname or stop.patrol or "Patrol"),
        offName = tostring(target.ours and target.ours.name or "Officer"),
        targetCode = tostring(stop.target or ""),
        tname = tostring(target.theirs and target.theirs.ship or ""),
        pname = tostring(target.theirs and target.theirs.name or ""),
        pseed = tostring(stop.pseed or ""),
        fac = tostring(target.theirs and target.theirs.faction or ""),
        reason = tostring(target.reason or ""),
        banned = table.concat(match.bannedIds or {}, ", "),
        wanted = (match.wantedPersons and match.wantedPersons[1] and tostring(match.wantedPersons[1].name or "")) or "",
        turns = copyTurns(target.turns),
    }

    A._encounterCutIn = A._encounterCutIn or {}
    if cutRec.pseed ~= "" then A._encounterCutIn["seed:" .. cutRec.pseed] = cutRec end
    if cutRec.targetCode ~= "" then A._encounterCutIn["ship:" .. string.upper(cutRec.targetCode)] = cutRec end
    if cutRec.pname ~= "" then A._encounterCutIn["name:" .. lower(cutRec.pname)] = cutRec end

    if cutRec.pseed ~= "" and A.WithCard and A.AddCardFact then
        local npcTok = "npc" .. cutRec.pseed:gsub("^%-", "m")
        pcall(A.WithCard, npcTok, function(card)
            if type(card) == "table" then
                A.AddCardFact(card, "[encounter] Stopped by " .. cutRec.patrolName .. " (" .. cutRec.offName
                    .. ") in " .. cutRec.sector .. " (" .. cutRec.reason .. "); commander cut in on channel.",
                    "game_observed", 12, "report")
            end
        end)
    end

    save()

    if type(hub) == "table" and type(hub.close) == "function" then pcall(hub.close) end
    local ce = type(target.opts) == "table" and target.opts.emit or nil
    emitUi("traffic_cutin", {
        sid = cutRec.sid,
        id = cutRec.id,
        target = cutRec.targetCode,
        pseed = cutRec.pseed,
    }, ce)
    log("AIC ENCOUNTERS cut-in #" .. tostring(cutRec.id) .. " sid=" .. cutRec.sid .. " pilot=" .. cutRec.pname)
    return true
end

-- Must begin with "\n\nTHE " when non-empty to satisfy gov.block prompt signature.
function A.EncounterPromptBlock(ctx, card, text, token, opts)
    if type(ctx) ~= "table" or type(A._encounterCutIn) ~= "table" then return "" end
    local seed = trim(ctx.npc_seed or ctx.seed or "")
    local ship = trim(ctx.npc_ship or ctx.ship or "")
    local pname = trim(ctx.target or "")
    local rec = (seed ~= "" and A._encounterCutIn["seed:" .. seed])
        or (ship ~= "" and A._encounterCutIn["ship:" .. string.upper(ship)])
        or (pname ~= "" and A._encounterCutIn["name:" .. lower(pname)])
        or nil
    if type(rec) ~= "table" then return "" end
    local now = gameNow(opts)
    if now > 0 and (tonumber(rec.at) or 0) > 0 and (now - rec.at) > 1800 then return "" end

    local lines = {}
    for _, t in ipairs(rec.turns or {}) do
        lines[#lines + 1] = ((t.who == "ours") and "Patrol: " or "You: ") .. tostring(t.text)
    end
    local transcript = (#lines > 0) and table.concat(lines, " | ") or "Inspection hail opened."
    local detail = (rec.banned ~= "" and (" Contraband at issue: " .. rec.banned .. ".") or "")
        .. (rec.wanted ~= "" and (" Wanted at issue: " .. rec.wanted .. ".") or "")
    return "\n\nTHE STOPPED CAPTAIN ON THIS CHANNEL: You (" .. tostring(rec.pname ~= "" and rec.pname or "captain")
        .. " of " .. tostring(rec.tname ~= "" and rec.tname or rec.targetCode)
        .. ") are currently halted in " .. tostring(rec.sector)
        .. " by player patrol " .. tostring(rec.patrolName) .. " (" .. tostring(rec.offName) .. "). Reason: "
        .. tostring(rec.reason) .. "." .. detail
        .. " The commander just cut in directly on this live inspection channel. Prior exchange: " .. transcript
        .. " Continue naturally in character without claiming the patrol released you unless confirmed."
end

-- ---------------------------------------------------------------- Pure: Dice backstop & Closed verdict menu
function A.EncounterRoll(stop, intent, turnNum, overrideTier)
    stop = type(stop) == "table" and stop or {}
    intent = lower(trim(intent or "persuade"))
    local morale = math.max(0, math.min(15, tonumber(stop.morale) or 5))
    local base = 38 + morale * 2
    if intent == "bribe" then base = 25 end
    if intent == "threaten" then base = 32 + morale * 2 end
    local chance = math.max(5, math.min(85, base))
    local seedStr = tostring(stop.sid or "S") .. "|" .. intent .. "|" .. tostring(turnNum or 1)
    local roll = (type(A.Roll100) == "function") and A.Roll100(seedStr) or ((djb2(seedStr) % 100) + 1)
    local tier = overrideTier
    if not tier then
        if A.DndPolicyTier then
            local ok, tObj = pcall(A.DndPolicyTier, chance, roll, ENCOUNTER_DND_TIERS)
            if ok and type(tObj) == "table" and tObj.id then tier = tObj.id end
        end
        if not tier then
            local margin = chance - roll
            for _, t in ipairs(ENCOUNTER_DND_TIERS) do
                if margin >= t.min then tier = t.id; break end
            end
        end
    end
    return { intent = intent, chance = chance, roll = roll, tier = tostring(tier or "FAIL") }
end

function A.EncounterAllowedVerdicts(enc)
    enc = type(enc) == "table" and enc or {}
    local stop = type(enc.stop) == "table" and enc.stop or {}
    local match = type(enc.match) == "table" and enc.match or {}
    local hasBanned = #(match.bannedIds or {}) > 0
    local hasWanted = #(match.wantedPersons or {}) > 0
    local harass = (tonumber(stop.harass) == 1)
    local bribed = (enc.initialChoice == "bribe" or enc.bribeSeen == true)
    local lastRoll = type(enc.lastRoll) == "table" and enc.lastRoll or {}
    local rollTier = tostring(lastRoll.tier or "FAIL")
    local rollIntent = lower(tostring(lastRoll.intent or ""))

    local out = {}
    if hasWanted then
        out.arrested = true
    elseif hasBanned then
        out.confiscated = true
        -- #33 money freeze: bribe NEVER unlocks release with contraband aboard.
        local talkedThrough = (not bribed) and (not harass)
            and (rollTier == "SUCCESS" or rollTier == "EXCEPTIONAL")
            and (rollIntent == "persuade" or rollIntent == "deceive")
        if talkedThrough then out.waved = true end
    else
        out.waved = true
        out.complied = true
    end

    if rollIntent == "flee" or rollTier == "CATASTROPHIC" or harass then
        out.fled = true
    end
    if rollIntent == "fight" or rollTier == "CATASTROPHIC" or harass then
        out.fought = true
    end
    return out
end

function A.EncounterParseTurn(raw, speaker, allowedVerdicts, allowContinue)
    local o, cutOff = nil, false
    if type(raw) == "table" then
        o = raw
    elseif type(raw) == "string" and raw ~= "" then
        if A.DecodeJsonLoose then
            local ok, v, rep = pcall(A.DecodeJsonLoose, raw)
            if ok and type(v) == "table" then
                o, cutOff = v, (rep == true)
            end
        elseif A.DecodeJsonObject then
            local ok, v = pcall(A.DecodeJsonObject, raw)
            if ok and type(v) == "table" then o = v end
        end
        if not o then
            local verM, verAfter = raw:match('"verdict"%s*:%s*"([^"]*)"%s*(.?)')
            if verM and verAfter == "|" then return nil, "unknown_verdict" end
            local sayM = raw:match('"say"%s*:%s*"([^"]*)"')
            if not sayM then
                local truncSay = raw:match('"say"%s*:%s*"(.*)$')
                if truncSay then sayM = truncSay; cutOff = true end
            end
            local intM = raw:match('"intent"%s*:%s*"([^"]*)"')
            if sayM or verM then o = { say = sayM or "", intent = intM or "", verdict = verM or "" } end
        end
    end
    if type(o) ~= "table" then return nil, "bad_json" end

    local rawSay = tostring(o.say or "")
    if type(A.CleanSayLine) == "function" then
        rawSay = A.CleanSayLine(rawSay, 220)
    end
    if cutOff and rawSay ~= "" and not rawSay:find("[%.!%?\"']$") and not rawSay:find("%.%.%.$") then
        rawSay = trim(rawSay:gsub("%s+%S*$", ""):gsub("[%s,;:%-]+$", ""))
        rawSay = (rawSay ~= "" and (rawSay .. "...")) or ""
    end
    local say = cleanAsc(rawSay, 220)
    if #say < 3 then return nil, "empty_say" end

    local rawIntent = trim(o.intent or "")
    local intent = ""
    if rawIntent ~= "" then
        if type(A.NormalizeChoice) == "function" then
            intent = A.NormalizeChoice(rawIntent, A.ENCOUNTER_INTENT_CHOICES, A.ENCOUNTER_INTENT_SYNONYMS) or ""
        end
        if intent == "" then intent = lower(rawIntent) end
    end
    if intent == "" then intent = (speaker == "ours") and "inspect" or "persuade" end

    local rawVer = trim(o.verdict or "")
    local verdict = nil
    if rawVer == "" then
        if allowContinue then verdict = "continue" else return nil, "missing_verdict" end
    elseif type(A.NormalizeChoice) == "function" then
        verdict = A.NormalizeChoice(rawVer, A.ENCOUNTER_VERDICT_CHOICES, A.ENCOUNTER_VERDICT_SYNONYMS)
        if not verdict then return nil, "unknown_verdict" end
    else
        verdict = lower(rawVer)
    end

    if verdict == "continue" then
        if not allowContinue then return nil, "continue_not_allowed" end
        return { say = say, intent = intent, verdict = "continue" }
    end

    if not OUTCOMES[verdict] then
        return nil, "unknown_verdict"
    end
    if not (type(allowedVerdicts) == "table" and allowedVerdicts[verdict] == true) then
        return nil, "disallowed_verdict"
    end
    return { say = say, intent = intent, verdict = verdict }
end

-- ---------------------------------------------------------------- Live Listen-In & Outcome Finalization
local function emitListenLine(enc, speakerWho, text)
    local stop = type(enc.stop) == "table" and enc.stop or {}
    if tonumber(stop.insec) ~= 1 then return false end
    if A.TRAFFIC and A.TRAFFIC.listen == false then return false end
    local S = ensureState()
    local label = (speakerWho == "ours")
        and tostring(enc.ours and enc.ours.name or stop.offname or "Patrol")
        or tostring(enc.theirs and enc.theirs.name or stop.pname or "Captain")
    local shipTag = (speakerWho == "ours")
        and tostring(enc.ours and enc.ours.ship or stop.patrolname or "")
        or tostring(enc.theirs and enc.theirs.ship or stop.tname or "")
    local line = label .. ((shipTag ~= "") and (" (" .. shipTag .. ")") or "") .. ": " .. cleanAsc(text, 180)
    A._encounterListen[#A._encounterListen + 1] = { sid = enc.sid, at = gameNow(enc.opts), line = line }
    while #A._encounterListen > 30 do table.remove(A._encounterListen, 1) end
    log("LISTEN " .. tostring(enc.sid) .. " " .. line)

    local ce = type(enc.opts) == "table" and enc.opts.emit or nil
    emitUi("traffic_listen", {
        sid = tostring(enc.sid or ""),
        id = enc.id,
        line = line,
    }, ce)
    return true
end

local function appendTurn(enc, speakerWho, text)
    local cleaned = cleanAsc(text, 220)
    if cleaned == "" then return end
    enc.turns = enc.turns or {}
    if #enc.turns >= A.ENCOUNTER_MAX_TURNS then return end
    enc.turns[#enc.turns + 1] = { who = (speakerWho == "ours") and "ours" or "theirs", text = cleaned }
    emitListenLine(enc, speakerWho, cleaned)
end

local function deterministicOutcome(enc)
    local stop = type(enc.stop) == "table" and enc.stop or {}
    local match = type(enc.match) == "table" and enc.match or {}
    local waresCsv = table.concat(match.bannedIds or {}, ",")
    local personNm = (match.wantedPersons and match.wantedPersons[1] and match.wantedPersons[1].name) or ""
    local harass = (tonumber(stop.harass) == 1)
    local bribed = (enc.initialChoice == "bribe" or enc.bribeSeen == true)

    if enc.targetWant == "fight" or (enc.lastRoll and enc.lastRoll.intent == "fight") then
        return "fought", "target opened fire - patrol engaging"
    elseif enc.targetWant == "flee" or (enc.lastRoll and enc.lastRoll.intent == "flee") then
        return "fled", "target broke off and fled"
    end
    if personNm ~= "" then
        return "arrested", (bribed and "bribe refused; detained " or "detained ") .. personNm
    end
    if #(match.bannedIds or {}) > 0 then
        local av = A.EncounterAllowedVerdicts(enc)
        if av.waved and not bribed and not harass then
            return "waved", "talked through; waved clear"
        end
        return "confiscated", (bribed and "bribe refused; contraband seized (" or "contraband seized (") .. waresCsv .. ")"
    end
    if harass then
        return "complied", "inspected under order; complied and cleared"
    end
    return "waved", "inspected and waved through"
end

local function finishEncounter(enc, outcome, recordLine)
    if not enc or enc.finished or enc.cutIn then return enc end
    enc.finished = true
    enc.live = false
    enc.runToken = nil
    if not OUTCOMES[outcome] then outcome = "waved" end
    enc.outcome = outcome
    enc.record = cleanAsc(recordLine or "", 200)
    save()

    local act = ACT_FOR_OUTCOME[outcome] or "wave"
    if A.TrafficApplyOutcome then
        A.TrafficApplyOutcome(enc.stop, act, enc.record, enc.match, enc.initialChoice, enc.opts)
    end
    log("AIC ENCOUNTERS finished #" .. tostring(enc.id) .. " sid=" .. tostring(enc.sid) .. " -> " .. tostring(outcome))
    return enc
end

-- ---------------------------------------------------------------- Governed AI-to-AI Multi-Turn Runner
local function buildTurnMessages(enc, speaker, allowed, allowContinue, turnNo, retryNote)
    local stop = type(enc.stop) == "table" and enc.stop or {}
    local optsList = {}
    for _, k in ipairs({ "complied", "confiscated", "arrested", "waved", "fled", "fought" }) do
        if allowed[k] then optsList[#optsList + 1] = k end
    end
    if allowContinue then optsList[#optsList + 1] = "continue" end

    local transcript = {}
    for _, t in ipairs(enc.turns or {}) do
        transcript[#transcript + 1] = ((t.who == "ours") and "Officer: " or "Target: ") .. tostring(t.text)
    end
    local roll = enc.lastRoll or {}
    local roleDesc = (speaker == "ours")
        and ("You are " .. tostring(enc.ours.name) .. ", commanding " .. tostring(enc.ours.ship) .. " (Player patrol) conducting this stop in " .. tostring(enc.sector) .. ".")
        or ("You are Captain " .. tostring(enc.theirs.name) .. " commanding " .. tostring(enc.theirs.ship) .. " (" .. tostring(enc.theirs.faction) .. "), halted by " .. tostring(enc.ours.ship) .. " in " .. tostring(enc.sector) .. ".")

    local sys = roleDesc .. "\n"
        .. "Reason for stop: " .. tostring(enc.reason) .. ".\n"
        .. "Exchange so far (" .. tostring(#(enc.turns or {})) .. " of max " .. tostring(A.ENCOUNTER_MAX_TURNS) .. " turns): "
        .. ((#transcript > 0) and table.concat(transcript, " | ") or "Initial hail.") .. "\n"
        .. "Backstop check tier: " .. tostring(roll.tier or "FAIL") .. " (intent=" .. tostring(roll.intent or "persuade") .. ").\n"
        .. "Standing law: credits and fines are frozen; NEVER accept or pay bribes or invent extra cargo/names.\n"
        .. "Closed verdict options right now: " .. table.concat(optsList, ", ") .. "."
        .. (retryNote and ("\nPrevious draft rejected (" .. tostring(retryNote) .. "). Pick ONLY from the closed verdict options above.") or "")
        .. '\nReply ONLY with JSON: {"say":"<one concise in-character line under 200 chars>","intent":"<persuade|deceive|bribe|threaten|flee|fight|inspect>","verdict":"<one closed option above>"}'

    return {
        { role = "system", content = sys },
        { role = "user", content = "Turn " .. tostring(turnNo) .. " (" .. ((speaker == "ours") and "inspecting officer" or "stopped captain") .. "): deliver your response and verdict." },
    }
end

local function stepEncounter(enc, retryNote)
    if not enc or enc.cutIn or enc.finished or not enc.live then return end
    local turnNo = #(enc.turns or {}) + 1
    if turnNo > A.ENCOUNTER_MAX_TURNS then
        local out, rec = deterministicOutcome(enc)
        return finishEncounter(enc, out, rec)
    end

    local speaker = (turnNo % 2 == 0) and "ours" or "theirs"
    enc.lastRoll = A.EncounterRoll(enc.stop, enc.lastIntent or enc.initialChoice, turnNo, type(enc.opts) == "table" and enc.opts.rollTier or nil)
    local allowed = A.EncounterAllowedVerdicts(enc)
    local allowContinue = (turnNo < A.ENCOUNTER_MAX_TURNS)
    local msgs = buildTurnMessages(enc, speaker, allowed, allowContinue, turnNo, retryNote)

    local ticket = A.LlmAllow and A.LlmAllow("autonomy", { what = tostring(enc.sid or enc.id) .. " t" .. tostring(turnNo), max_tokens = 140 }) or { held = true }
    if not ticket or ticket.held or not A.SendDirect then
        local out, rec = deterministicOutcome(enc)
        return finishEncounter(enc, out, rec)
    end

    local myToken = enc.runToken
    local okCall, sent = pcall(A.SendDirect, msgs, {
        bg = true,
        cat = "autonomy",
        ticket = ticket,
        max_tokens = 140,
        response_format = { type = "json_object" },
    }, function(ok, raw, _, err)
        if A.LlmHeld and A.LlmHeld(err) then
            if enc.cutIn or enc.finished or not enc.live or enc.runToken ~= myToken then return end
            local out, rec = deterministicOutcome(enc)
            finishEncounter(enc, out, rec)
            return
        end
        if enc.cutIn or enc.finished or not enc.live or enc.runToken ~= myToken then return end

        local parsed, why = nil, "call_failed"
        if ok then parsed, why = A.EncounterParseTurn(raw, speaker, allowed, allowContinue) end
        if not parsed then
            if (enc.turnRetries or 0) < 1 and ok then
                enc.turnRetries = (enc.turnRetries or 0) + 1
                stepEncounter(enc, why)
                return
            end
            local out, rec = deterministicOutcome(enc)
            finishEncounter(enc, out, rec)
            return
        end

        enc.turnRetries = 0
        enc.lastIntent = parsed.intent
        if parsed.intent == "bribe" then enc.bribeSeen = true end
        if parsed.intent == "flee" or parsed.intent == "fight" then enc.targetWant = parsed.intent end
        appendTurn(enc, speaker, parsed.say)
        save()

        local forceMore = (#enc.turns < A.ENCOUNTER_MIN_TURNS) and parsed.verdict ~= "fled" and parsed.verdict ~= "fought"
        if parsed.verdict ~= "continue" and not forceMore then
            return finishEncounter(enc, parsed.verdict, parsed.say)
        elseif #enc.turns >= A.ENCOUNTER_MAX_TURNS then
            local out, rec = deterministicOutcome(enc)
            return finishEncounter(enc, out, rec)
        end
        stepEncounter(enc)
    end)

    if not okCall or sent == false then
        if A.LlmRelease then pcall(A.LlmRelease, ticket) end
        local out, rec = deterministicOutcome(enc)
        return finishEncounter(enc, out, rec)
    end
end

function A.TrafficEncounterStart(stop, initialChoice, match, opts, initialParsed)
    local S = ensureState()
    stop = type(stop) == "table" and stop or {}
    match = match or (A.TrafficMatchLaws and A.TrafficMatchLaws(stop, opts and opts.laws, opts)) or { bannedIds = {}, wantedPersons = {}, hasViolation = false }
    initialChoice = lower(trim(initialChoice or "talk"))
    opts = type(opts) == "table" and opts or {}

    local facCode = trim(stop.truefac or "")
    if facCode == "" then facCode = trim(stop.fac or "") end
    local facNm = (A.FacDisplay and A.FacDisplay(stop.facname or stop.fname, facCode, "")) or ""
    if facNm == "" and facCode ~= "" and A.FactionName then
        local okFn, fn = pcall(A.FactionName, facCode)
        if okFn and type(fn) == "string" and trim(fn) ~= "" and lower(trim(fn)) ~= lower(facCode) then
            facNm = trim(fn)
        end
    end
    local reason = buildStopReason(stop, match)
    S.seq = S.seq + 1
    local encId = S.seq
    local sid = tostring(stop.sid or ("E" .. tostring(encId)))
    local firstSay = cleanAsc(type(initialParsed) == "table" and initialParsed.say or "", 220)
    if firstSay == "" then
        firstSay = (initialChoice == "bribe")
            and "Wait - surely we can settle this inspection off the manifest, officer?"
            or "Hold fire - check our manifest again, there has to be an error."
    end

    local enc = {
        id = encId,
        sid = sid,
        at = gameNow(opts),
        sector = tostring(stop.sector or "space"),
        ours = {
            name = tostring(stop.offname or stop.patrolname or "Patrol Officer"),
            ship = tostring(stop.patrolname or stop.patrol or "Patrol"),
        },
        theirs = {
            name = tostring(stop.pname or "Captain"),
            ship = tostring(stop.tname or stop.target or "Unknown"),
            faction = tostring(facNm),
        },
        reason = reason,
        turns = {},
        outcome = "pending",
        record = "",
        live = true,
        stop = stop,
        match = match,
        opts = opts,
        initialChoice = initialChoice,
        bribeSeen = (initialChoice == "bribe"),
        lastIntent = (initialChoice == "bribe") and "bribe" or "persuade",
        runToken = sid .. "#" .. tostring(encId),
        _preHydrate = (S.ready ~= true) or nil,
    }
    S.list[#S.list + 1] = enc
    S.byId[enc.id] = enc
    trimList(S.list, S.byId)

    appendTurn(enc, "theirs", firstSay)
    save()

    local syncMode = (opts.sync == true) or (A.TRAFFIC and A.TRAFFIC.talk == false) or type(A.LlmAllow) ~= "function" or type(A.SendDirect) ~= "function"
    if syncMode then
        appendTurn(enc, "ours", "Patrol standing by; inspection rules apply by order.")
        enc.lastRoll = A.EncounterRoll(stop, enc.lastIntent, 2, opts.rollTier)
        local out, rec = deterministicOutcome(enc)
        appendTurn(enc, "theirs", rec)
        return finishEncounter(enc, out, rec)
    end

    stepEncounter(enc)
    return { started = true, id = enc.id, sid = enc.sid }
end

if A.GuardStore then
    A.GuardStore(TOKEN, save, A.EncountersHydrate)
else
    pcall(A.EncountersHydrate)
end

if DebugError then DebugError("[AICHAT][ENCOUNTERS] aic_encounters.lua loaded") end
