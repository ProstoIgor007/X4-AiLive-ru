-- aic_vet.lua - #627 SPEC-626 V1 (GH #34): VETERANCY, the player's ships.
--
-- Ken, 2026-10-22: "a ship that has been around for a long time gets time in veterancy, ships that are involved in
-- combat get combat veterancy, people should talk about ships that have been around for a long time and are involved
-- in a lot of battles ... a way to track a ships kills, so the crew can be praised for their heroic actions".
--
-- MD keeps the record in the save (Cards.$vet) from engine events only, and hands it over at the moment of use as
-- "kills:wingkills:battles:minutes" - on the conversation open (ctx.vet), the officer's report (p.vet) and the battle
-- tracker snapshot. This file turns it into tiers and a fact line. Two tracks, as Ken asked: time in service and
-- combat. The captain decides what to say about it; code never praises anyone. Toggle 'vet' (SETTINGS).

AI_Influence = AI_Influence or {}

local function log(msg)
    if DebugError then DebugError("[AICHAT][VET] " .. tostring(msg)) end
end

AI_Influence.VET_ENABLED = (AI_Influence.VET_ENABLED ~= false)

-- thresholds (tunable): time in service, in hours; combat by battles and kills
AI_Influence.VET = {
    time = { { h = 168, t = "a veteran of long service" }, { h = 24, t = "seasoned" } },
    combat = {
        { b = 15, k = 0, t = "Legendary" },
        { b = 8, k = 30, all = true, t = "Elite" },
        { b = 3, k = 10, t = "Veteran" },
        { b = 1, k = 0, t = "Blooded" },
    },
}

-- pure: "k:w:b:m" -> record (nil when there is none)
function AI_Influence.VetParse(s)
    s = tostring(s or "")
    local k, w, b, m = s:match("^(%-?%d+):(%-?%d+):(%-?%d+):(%-?%d+)$")
    if not k then return nil end
    return { kills = tonumber(k), wkills = tonumber(w), battles = tonumber(b), mins = tonumber(m) }
end

-- pure: the two tracks. combat: Legendary 15 battles | Elite 8 battles AND 30 kills | Veteran 3 battles OR 10 kills |
-- Blooded 1 battle | nil. time: veteran of long service 7 days | seasoned 24 h | nil.
function AI_Influence.VetTier(r)
    if type(r) ~= "table" then return nil, nil end
    local combat
    for _, c in ipairs(AI_Influence.VET.combat) do
        local ok
        if c.all then ok = (r.battles >= c.b and r.kills >= c.k)
        else ok = (r.battles >= c.b) or (c.k > 0 and r.kills >= c.k) end
        if ok then combat = c.t break end
    end
    local time
    for _, t in ipairs(AI_Influence.VET.time) do
        if (r.mins or 0) >= t.h * 60 then time = t.t break end
    end
    return combat, time
end

-- pure: a short badge for the battle tracker ("ELITE", "VET", "")
function AI_Influence.VetBadge(r)
    local c = AI_Influence.VetTier(r)
    if c == "Legendary" then return "LEGEND" elseif c == "Elite" then return "ELITE" elseif c == "Veteran" then return "VET" end
    return ""
end

local function span(mins)
    mins = tonumber(mins) or 0
    if mins >= 2880 then return math.floor(mins / 1440) .. " days" end
    if mins >= 120 then return math.floor(mins / 60) .. " hours" end
    return mins .. " minutes"
end

-- pure: the fact the captain reads (empty when there is no record)
function AI_Influence.VetLine(r, ship)
    if type(r) ~= "table" then return "" end
    local combat, time = AI_Influence.VetTier(r)
    local s = " YOUR SHIP'S RECORD (engine facts, since our records began): " .. tostring(ship or "your ship")
        .. " has been in service " .. span(r.mins) .. (time and (" (" .. time .. ")") or "")
        .. ", fought in " .. r.battles .. " battle(s), destroyed " .. r.kills .. " ship(s) herself"
        .. (r.wkills > 0 and (" and " .. r.wkills .. " more by ships under her command") or "")
        .. (combat and (" - a " .. combat .. " crew") or "") .. "."
    if r.kills + r.wkills > 0 or r.battles > 0 then
        s = s .. " You may speak of it, and praise your crew for what they actually did; never invent a battle or a kill"
            .. " that is not in this record."
    end
    return s
end

function AI_Influence.VetLineFor(vet, ship)
    if not AI_Influence.VET_ENABLED then return "" end
    return AI_Influence.VetLine(AI_Influence.VetParse(vet), ship)
end

-- ---------------------------------------------------------------- V3: losses that spread (#631)
-- Ken: "When a high ranking officer is killed in battle, or a ship that has high veterancy is lost in a conflict, it
-- should spread across the faction, like in real life." A player ship of note (combat Veteran or better, or a veteran of
-- long service) is mourned by the player's own people (an insider world event - they hear it, outsiders do not), and the
-- commander she served under remembers her. A Legendary ship's loss is public news too. (A named captain's death is the
-- obituary system's, #239.)

-- pure: is this loss one the faction would talk about?
function AI_Influence.VetLossNotable(r)
    if type(r) ~= "table" then return false end
    local combat, time = AI_Influence.VetTier(r)
    return combat == "Veteran" or combat == "Elite" or combat == "Legendary" or time == "a veteran of long service", combat, time
end

-- pure: the words her people use (engine facts only)
function AI_Influence.VetLossText(r, p)
    local combat, time = AI_Influence.VetTier(r)
    local who = tostring(p.name or "a ship")
    local tier = combat and ("a " .. combat .. " crew") or (time or "an old ship")
    return "The " .. who .. ", " .. tier .. " of " .. r.battles .. " battle(s) and " .. (r.kills + r.wkills) .. " kill(s), was lost in "
        .. tostring(p.sec or "unknown space") .. ((p.byname and p.byname ~= "") and (" to " .. p.byname) or "") .. "."
end

local function parseKV(param)
    local p = {}
    for pair in tostring(param or ""):gmatch("([^|]+)") do
        local k, v = pair:match("^([^=]+)=(.*)$")
        if k then p[k] = v end
    end
    return p
end

local function onVetLost(_, param)
    if not AI_Influence.VET_ENABLED then return end
    local p = parseKV(param)
    local r = AI_Influence.VetParse(p.vet)
    local notable, combat = AI_Influence.VetLossNotable(r)
    if not notable then log("lost " .. tostring(p.name) .. " (" .. tostring(p.vet) .. ") - not a ship of note") return end
    local text = AI_Influence.VetLossText(r, p):gsub("[|=]", " ")
    if AI_Influence.OnWorldEvent then
        pcall(AI_Influence.OnWorldEvent, "kind=combat|a=player|b=" .. tostring(p.sec or ""):gsub("[|=]", " ") .. "|af=player|org=player"
            .. "|tt=" .. text .. "|to=" .. ((combat == "Legendary") and text or ""))
    end
    local seed = tostring(p.cmdrseed or "")
    if seed ~= "" and AI_Influence.LoadCard and AI_Influence.StoreCard then
        local tok = "npc" .. string.gsub(seed, "%-", "m")
        AI_Influence.LoadCard(tok, function(card)
            card = (type(card) == "table") and card or AI_Influence.NewCard()
            if AI_Influence.AddCardFact then AI_Influence.AddCardFact(card, ("We lost one of our own: " .. text):sub(1, 300), "game_observed", 9, "relationship") end
            AI_Influence.StoreCard(tok, card)
        end)
    end
    log("AIC VET LOSS spread: " .. text .. (seed ~= "" and " (her commander remembers)" or ""))
end

-- ---------------------------------------------------------------- V4: recognition (#632)
-- Ken: "possibly have officers recognized by other officers and recommended for promotion". When a crew crosses a
-- combat tier (Veteran and above), the officer above its captain writes the player a commendation from the engine record
-- (one short call), and the captain earns a merit (#546's path - the player still grants the rank). With no officer above
-- him, the record itself is the citation. The highest tier reached is kept on the captain's card, so a reload never
-- commends the same crew twice.
local TIER_RANK = { Blooded = 1, Veteran = 2, Elite = 3, Legendary = 4 }
function AI_Influence.VetTierRank(t) return TIER_RANK[tostring(t or "")] or 0 end

-- pure: should this mark commend? (a crossing upward, Veteran or higher)
function AI_Influence.VetShouldCommend(newTier, oldTier)
    local n, o = AI_Influence.VetTierRank(newTier), AI_Influence.VetTierRank(oldTier)
    return n >= 2 and n > o
end

-- pure: the senior officer's prompt - the record only, no invented deeds
function AI_Influence.VetCommendPrompt(p, r, tier)
    return "You are " .. tostring(p.cmdrwho) .. ", the officer commanding the " .. tostring(p.cmdrship) .. " in the player's fleet."
        .. " One of the captains under you, " .. tostring(p.who) .. " of the " .. tostring(p.name) .. ", has led a crew that is now "
        .. tier .. ". ENGINE FACTS (the whole record - nothing else happened that you know of): " .. r.battles .. " battle(s), "
        .. r.kills .. " ship(s) destroyed by that ship, " .. r.wkills .. " more by ships under its command, in service "
        .. math.floor((r.mins or 0) / 60) .. " hours. Write the player a short commendation (2-3 sentences) in your own voice,"
        .. " recommending this captain; praise only these facts.\n"
        .. 'Answer ONLY with JSON: {"commendation":"<2-3 sentences>"}'
end

-- pure: the senior's answer -> text (nil when malformed)
function AI_Influence.VetCommendAnswer(raw)
    local obj = AI_Influence.DecodeJsonLoose and AI_Influence.DecodeJsonLoose(raw) or nil
    local t
    if type(obj) == "table" and type(obj.commendation) == "string" then
        t = AI_Influence.CleanSayLine and AI_Influence.CleanSayLine(obj.commendation, 500) or obj.commendation
    else
        t = tostring(raw or ""):match('"commendation"%s*:%s*"(.-)"')
    end
    if not t then return nil end
    t = t:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if #t < 20 then return nil end
    return t:sub(1, 500)
end

local function comms(title, body, sender)
    if not AddUITriggeredEvent then return end
    -- CLAUDE VOICE-ALL V6 (AGENT-WAYS): the second-in-command tells it; the plain line when nobody is seated
    if AI_Influence.VoicePersonnel and AI_Influence.VoicePersonnel(title, body, "normal", "", nil, nil, sender) then return end
    pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = title, body = body, sender = sender, priority = "normal" }) end)
end

local function onVetMark(_, param)
    if not AI_Influence.VET_ENABLED then return end
    local p = parseKV(param)
    local r = AI_Influence.VetParse(p.vet)
    local tier = r and AI_Influence.VetTier(r)
    if not tier or AI_Influence.VetTierRank(tier) < 2 or tostring(p.seed or "") == "" or not AI_Influence.LoadCard then return end
    local tok = "npc" .. string.gsub(tostring(p.seed), "%-", "m")
    AI_Influence.LoadCard(tok, function(card)
        card = (type(card) == "table") and card or AI_Influence.NewCard()
        if not AI_Influence.VetShouldCommend(tier, card.vetTier) then return end
        local ticket
        if tostring(p.cmdrseed or "")~="" and AI_Influence.SendDirect then
            ticket=AI_Influence.LlmAllow and AI_Influence.LlmAllow("careers",{what=tok,max_tokens=200}) or {}
        end
        card.vetTier = tier
        AI_Influence.StoreCard(tok, card)
        local citation = tostring(p.who) .. "'s crew on the " .. tostring(p.name) .. " became " .. tier .. ": " .. r.battles
            .. " battle(s), " .. r.kills .. " kill(s), " .. r.wkills .. " more under command."
        if AI_Influence.MeritCommend then pcall(AI_Influence.MeritCommend, p.seed, p.who, p.name, citation) end
        log("AIC VET TIER " .. tostring(p.name) .. " -> " .. tier .. " (" .. tostring(p.vet) .. ")" .. ((p.cmdrseed or "") ~= "" and (" - " .. tostring(p.cmdrwho) .. " to commend") or " - no superior; the record is the citation"))
        if tostring(p.cmdrseed or "") == "" or not AI_Influence.SendDirect then
            comms("HONOURS - " .. tostring(p.name), citation, tostring(p.who))
            return
        end
        if ticket and ticket.held then
            comms("HONOURS - "..tostring(p.name),citation,"Fleet Records")
            if AI_Influence.HealthNote then AI_Influence.HealthNote("military","commendations","budget held") end
            return
        end
        AI_Influence.SendDirect({ { role = "system", content = AI_Influence.VetCommendPrompt(p, r, tier) } },
            { bg = true, max_tokens = 200, response_format = { type = "json_object" }, cat = "careers",ticket=ticket }, function(ok, reply, _, err)
            -- #906 S1 refused (the commander was never asked): no commendation in his name and nothing in his mentoring record -
            -- the honour itself is the record's, announced by Fleet Records with the citation (SPEC-906 3.3, ruling R7)
            if AI_Influence.LlmHeld and AI_Influence.LlmHeld(err) then
                comms("HONOURS - " .. tostring(p.name), citation, "Fleet Records")
                log("AIC VET commendation by " .. tostring(p.cmdrwho) .. " held (" .. tostring(err) .. ") - Fleet Records announces the honour")
                return
            end
            local text = AI_Influence.VetCommendAnswer(ok and reply or nil)
            -- #906 S1 fix (review L8, ruling R7 "change all three"): no usable commendation (a failure or a malformed answer) is
            -- the refusal's case - he never commended anyone, so nothing goes out in his name and nothing enters his mentoring
            -- record; Fleet Records announces the honour with the record's citation. (It was sent as "COMMENDATION - <him>".)
            if not text then
                comms("HONOURS - " .. tostring(p.name), citation, "Fleet Records")
                log("AIC VET commendation by " .. tostring(p.cmdrwho) .. " malformed or failed - Fleet Records announces the honour; nothing in his name")
                return
            end
            comms("COMMENDATION - " .. tostring(p.cmdrwho) .. " on " .. tostring(p.who), text, tostring(p.cmdrwho))
            if AI_Influence.MentorEvidence then pcall(AI_Influence.MentorEvidence, p.cmdrseed, p.cmdrwho, p.seed, p.who, "commended: " .. text) end   -- #701
            log("AIC VET COMMENDATION " .. tostring(p.cmdrwho) .. " -> " .. tostring(p.who) .. ": " .. text:sub(1, 160))
        end)
    end)
end

if RegisterEvent then
    RegisterEvent("AIChat.vet_lost", onVetLost)
    RegisterEvent("AIChat.vet_mark", onVetMark)
end

log("aic_vet.lua loaded")
