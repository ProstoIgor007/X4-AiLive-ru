-- aic_aid.lua - EMERGENCY COMBAT AID FROM REAL DISTRESS SIGNALS (#539, GH #18).
--
-- The engine creates the emergency; AiLive gives it a person, a conversation, a choice, a memory and a consequence.
-- MD (md/ai_influence_chat.xml Aid_distress) listens to vanilla's own galaxy signals - 'ship_in_distress'
-- (interrupt.attacked) and 'station_under_attack' (fight.attack.object.station) - checks eligibility and dedupes,
-- and hands Lua only grounded facts: victim, its faction, attacker, sector, hull. Nothing here decides whether
-- anything is under attack, and nothing is spawned.
--
--   AIChat.aid_call     -> the victim's pilot (or station manager) writes ONE plea from the facts; it reaches the
--                          player as a DISTRESS message. The request is held for the conversation.
--   conversation turn   -> talking to that person, the request is in his prompt; the player's answer is read
--                          deterministically (AidResponse) and recorded once (gov-style UI event aid_reply).
--   AIChat.aid_outcome  -> MD's watcher settles it from the engine: saved (attacker gone, victim alive), lost
--                          (victim destroyed - never reported as rescued), withdrawn / expired. Memory follows.
-- Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}

local function log(msg)
    if DebugError then DebugError("[AICHAT][AID] " .. tostring(msg)) end
end

local function parse(params)
    local p = {}
    for pair in string.gmatch(tostring(params or ""), "([^|]+)") do
        local eq = string.find(pair, "=")
        if eq then p[string.sub(pair, 1, eq - 1)] = string.sub(pair, eq + 1) end
    end
    return p
end

-- ---------------------------------------------------------------- pure (aidgate_test.py)

-- the player's answer to a call for help, read from his own words: "accept" | "decline" | nil
local ACCEPT = { "on my way", "on our way", "i'll help", "i will help", "we'll help", "we will help", "coming to help",
                 "i'm coming", "i am coming", "we're coming", "hold on", "hang on", "help is coming", "i'll come",
                 "sending help", "i'll send", "we'll be there", "i'll be there", "yes, i'll", "count on me", "i accept" }
local DECLINE = { "can't help", "cannot help", "won't help", "will not help", "not my problem", "you're on your own",
                  "you are on your own", "no help", "i decline", "not coming", "can't come", "cannot come", "sorry, no",
                  "i refuse", "deal with it yourself", "fend for yourself" }
function AI_Influence.AidResponse(text)
    local low = " " .. string.lower(tostring(text or "")) .. " "
    for _, k in ipairs(DECLINE) do if low:find(k, 1, true) then return "decline" end end
    for _, k in ipairs(ACCEPT) do if low:find(k, 1, true) then return "accept" end end
    return nil
end

function AI_Influence.AidFacts(p)
    return tostring(p.victim or "our ship") .. " (" .. tostring(p.vid or "?") .. ") of " .. tostring(p.fac or "our faction")
        .. " is under attack by " .. tostring(p.attacker or "an attacker") .. (p.afac and p.afac ~= "" and (" of " .. p.afac) or "")
        .. " in " .. tostring(p.sector or "this sector") .. ", hull " .. tostring(p.hull or "?") .. "%"
end

function AI_Influence.AidPleaPrompt(p)
    return "You are " .. tostring(p.who or "a pilot") .. ", " .. (p.kind == "station" and "manager of " or "pilot of ")
        .. tostring(p.victim or "a ship") .. " of " .. tostring(p.fac or "your faction") .. ". RIGHT NOW (engine fact, not a"
        .. " story): " .. AI_Influence.AidFacts(p) .. ". The player's ships are in this sector. Call the player for help:"
        .. " 1-3 urgent sentences in your own voice - who you are, what is attacking you, where. Ask; do not promise"
        .. " payment you cannot give and do not invent ships, numbers or allies. Respond with only the message."
end

-- the request, in the prompt of the person who made it, while it is open
function AI_Influence.AidBlock(req, verdict)
    if type(req) ~= "table" then return "" end
    local s = "\n\nYOU CALLED THE PLAYER FOR HELP a short while ago: " .. AI_Influence.AidFacts(req) .. "."
    if verdict == "accept" then
        s = s .. " THE PLAYER HAS JUST AGREED TO HELP. Thank him and tell him what you need - but nothing is won yet."
    elseif verdict == "decline" then
        s = s .. " THE PLAYER HAS JUST REFUSED TO HELP. React as yourself; you will remember it."
    elseif req.state == "accepted" then
        s = s .. " The player agreed to help; it is not over until the attacker is gone."
    else
        s = s .. " The player has not answered yet."
    end
    return s
end

-- ---------------------------------------------------------------- live

AI_Influence._aidReq = AI_Influence._aidReq or {}   -- seed -> request facts + state

local function remember(seed, fact, imp)
    seed = tostring(seed or "")
    if seed == "" or seed == "nil" or not AI_Influence.LoadCard then return end
    local tok = "npc" .. string.gsub(seed, "%-", "m")
    AI_Influence.LoadCard(tok, function(card)
        card = (type(card) == "table") and card or AI_Influence.NewCard()
        if AI_Influence.AddCardFact then AI_Influence.AddCardFact(card, tostring(fact):sub(1, 300), "game_observed", imp or 8, "relationship") end
        AI_Influence.StoreCard(tok, card)
    end)
end

-- a conversation turn with the person who called: returns the prompt block; records the player's answer once
function AI_Influence.AidTurn(ctx, text)
    local seed = tostring(ctx and (ctx.seed or ctx.npc_seed) or "")
    local out = AI_Influence.AllyDefTurn and AI_Influence.AllyDefTurn(ctx, text) or ""
    local req = AI_Influence._aidReq[seed]
    if not req then return out end
    local verdict = nil
    if req.state == "open" then
        verdict = AI_Influence.AidResponse(text)
        if verdict then
            req.state = (verdict == "accept") and "accepted" or "declined"
            pcall(function() AddUITriggeredEvent("ai_influence", "aid_reply", { iid = tostring(req.iid or ""), kind = req.state }) end)
            remember(seed, (verdict == "accept") and ("I called the player for help (" .. AI_Influence.AidFacts(req) .. ") and the player AGREED to come.")
                or ("I called the player for help (" .. AI_Influence.AidFacts(req) .. ") and the player REFUSED."), 9)
            log("AID " .. tostring(req.iid) .. " player " .. req.state .. " (read from: " .. tostring(text):sub(1, 80) .. ")")
        end
    end
    return out .. AI_Influence.AidBlock(req, verdict)
end

local function onAidCall(_, params)
    local p = parse(params)
    local seed = tostring(p.seed or "")
    if seed == "" or seed == "nil" then log("call for " .. tostring(p.vid) .. " has no person to speak - dropped") return end
    p.state = "open"
    AI_Influence._aidReq[seed] = p
    log("AID CALL " .. tostring(p.iid) .. ": " .. AI_Influence.AidFacts(p) .. " - " .. tostring(p.who) .. " will call")
    local function respond(ok,reply,_,err)
        -- #906 S1 the call was refused (nobody thought): no words in his name and nothing he remembers saying - the distress
        -- itself is the engine's, so its beacon carries the facts (SPEC-906 3.3, ruling R7). The request stays open to answer.
        -- #906 S1 fix (review L8, ruling R7 "change all three"): a FAILED call (timeout, server error, nothing usable) takes the
        -- same beacon - the template "This is <who> ... We need help!" spoke in his name words he never chose
        local said = ok and reply and tostring(reply):gsub("^%s+", ""):gsub("%s+$", "") or ""
        if (AI_Influence.LlmHeld and AI_Influence.LlmHeld(err)) or said == "" then
            pcall(function()
                AddUITriggeredEvent("ai_influence", "comms_incoming", {
                    title = "DISTRESS BEACON - " .. tostring(p.fac or "") .. ": " .. tostring(p.victim or ""),
                    body = AI_Influence.AidFacts(p) .. ".\n[Open the map on the sender and Speak to AI to answer.]",
                    sender = "Distress beacon", priority = "high", cmdid = tostring(p.vid or ""),
                })
            end)
            log("AID CALL " .. tostring(p.iid) .. ((said == "" and not (AI_Influence.LlmHeld and AI_Influence.LlmHeld(err))) and " got no plea" or " held")
                .. " (" .. tostring(err) .. ") - the beacon carries the facts; nothing said in " .. tostring(p.who) .. "'s name")
            return
        end
        local body = said .. "\n[Open the map on the sender and Speak to AI to answer.]"
        pcall(function()
            AddUITriggeredEvent("ai_influence", "comms_incoming", {
                title = "DISTRESS - " .. tostring(p.fac or "") .. ": " .. tostring(p.victim or ""),
                body = body, sender = tostring(p.who or ""), priority = "high", cmdid = tostring(p.vid or ""),
            })
        end)
        remember(seed, "I called the player for help: " .. AI_Influence.AidFacts(p) .. ".", 8)
        log("AID MESSAGE delivered from " .. tostring(p.who) .. ": " .. body:sub(1, 200))
    end
    local ticket=AI_Influence.LlmAllow and AI_Influence.LlmAllow("reports",{what=tostring(p.iid),max_tokens=200}) or {}
    if ticket.held then
        if AI_Influence.HealthNote then AI_Influence.HealthNote("military","aid","budget held") end
        return respond(false,nil,nil,"held: "..tostring(ticket.held))
    end
    AI_Influence.SendDirect({{role="system",content=AI_Influence.AidPleaPrompt(p)}},{bg=true,max_tokens=200,cat="reports",ticket=ticket},respond)
end

local function onAidOutcome(_, params)
    local p = parse(params)
    local seed = tostring(p.seed or "")
    local req = AI_Influence._aidReq[seed]
    local fact = ({
        saved = "The attack on " .. tostring(p.victim) .. " ended with us still standing" .. ((p.answered == "accepted") and " - the player came as promised." or "."),
        lost = tostring(p.victim) .. " was destroyed in that attack" .. ((p.answered == "accepted") and " even though the player said they would help." or "."),
        withdrawn = "The emergency at " .. tostring(p.victim) .. " ended before the player answered.",
        expired = "Nothing was settled about the call for help at " .. tostring(p.victim) .. ".",
    })[tostring(p.kind)]
    if fact then remember(seed, fact, 8) end
    if req then AI_Influence._aidReq[seed] = nil end
    log("AID OUTCOME " .. tostring(p.iid) .. " " .. tostring(p.kind) .. " (player answered: " .. tostring(p.answered or "nothing") .. ")")
end

if RegisterEvent then
    RegisterEvent("AIChat.aid_call", onAidCall)
    RegisterEvent("AIChat.aid_outcome", onAidOutcome)
end

-- ============================================================================================================================
-- SPEC-ALLY-DEFENCE-1 (GH #61 / SPEC-4X-POWER-01 Matrix #2): Sworn protector and mutual-defence Accord dispatches & summons.
-- Zero spawned ships, zero forced player wars, and zero dispatch promises before AIChat.strat_reinforced engine readback.
-- ============================================================================================================================
AI_Influence.ALLY_DEF = AI_Influence.ALLY_DEF or {
    mode = 1,          -- 1 = SWORN & ACCORDS*, 2 = SWORN ONLY, 0 = OFF
    cooldownS = 7200,  -- 2 game hours between AI reserve dispatches per (ally, victim) pair
    maxShips = 3,      -- bounded rear-echelon task group size sent via Strat_reinforce
}
AI_Influence._allyDuties = AI_Influence._allyDuties or {}   -- iid -> active player defence summons
AI_Influence._allyPending = AI_Influence._allyPending or {} -- reqId -> pending AI Strat_reinforce request awaiting readback
AI_Influence._allyCool = AI_Influence._allyCool or {}       -- "ally:victim" -> last game-second dispatch
AI_Influence._allyHist = AI_Influence._allyHist or {}       -- newest-first bounded history (max 24)

local function adClock()
    local ok, t = pcall(function()
        return (AI_Influence.GameSeconds and AI_Influence.GameSeconds()) or (GetCurTime and GetCurTime())
    end)
    return (ok and tonumber(t)) or 0
end

local function adDisplayName(rawName, rawCode, fallback)
    if AI_Influence.FacDisplay then return AI_Influence.FacDisplay(rawName, rawCode, fallback) end
    local nm = tostring(rawName or "")
    local cd = tostring(rawCode or "")
    if nm ~= "" and nm ~= cd then return nm end
    if cd == "player" then return "your dominion" end
    if cd ~= "" and AI_Influence.FactionName then
        local fn = AI_Influence.FactionName(cd)
        if fn and fn ~= "" and fn ~= cd then return fn end
    end
    if cd ~= "" then
        return (cd:gsub("_", " "):gsub("(%a)([%w']*)", function(a, b) return a:upper() .. b:lower() end))
    end
    return fallback or "an allied power"
end

local function adPushHistory(entry)
    table.insert(AI_Influence._allyHist, 1, entry)
    while #AI_Influence._allyHist > 24 do table.remove(AI_Influence._allyHist) end
end

local function adSay(msg)
    if AI_Influence.Voice then
        local ok = pcall(AI_Influence.Voice, msg)
        if ok then return end
    end
    log("ALLY DEFENCE voice unavailable for " .. tostring(msg and msg.key or "?"))
end

-- pure: list active sworn protectors & Accord mutual-defence partners for victimCode ("player" or AI faction id)
function AI_Influence.AllyDefPartners(victimCode)
    local A = AI_Influence
    local out, byPartner = {}, {}
    local mode = tonumber(A.ALLY_DEF and A.ALLY_DEF.mode) or 1
    if mode <= 0 then return out end
    local vCode = tostring(victimCode or "")
    if vCode == "" or vCode == "xenon" or vCode == "khaak" or vCode == "ownerless" then return out end
    local polOn = not (type(A.MD_TUNE) == "table" and tonumber(A.MD_TUNE.pol) == 0)
    if polOn and type(A._vassals) == "table" then
        local ve = A._vassals[vCode]
        local suz = type(ve) == "table" and tostring(ve.s or "") or ""
        if suz ~= "" and suz ~= vCode then
            local row = {
                partner = suz,
                bond = "sworn",
                bondLabel = "oath of protection",
                accordId = nil,
                speakerName = nil,
            }
            byPartner[suz], out[#out + 1] = row, row
        end
    end
    local treatyOn = (mode == 1) and not (type(A.TREATY) == "table" and A.TREATY.on == false)
    if treatyOn and A.TreatyList then
        local ok, list = pcall(A.TreatyList)
        if ok and type(list) == "table" then
            for _, tr in ipairs(list) do
                if type(tr) == "table" and tr.purpose == "DEF" and type(tr.members) == "table" then
                    local victimFull = false
                    for _, m in ipairs(tr.members) do
                        if type(m) == "table" and m.fac == vCode and m.seat == "FULL" and m.noticeEnds == nil then
                            victimFull = true
                            break
                        end
                    end
                    if victimFull then
                        for _, m in ipairs(tr.members) do
                            local pf = type(m) == "table" and tostring(m.fac or "") or ""
                            if pf ~= "" and pf ~= vCode and m.seat == "FULL" and m.noticeEnds == nil and not byPartner[pf] then
                                local amb = type(m.ambassador) == "table" and tostring(m.ambassador.name or "") or ""
                                local row = {
                                    partner = pf,
                                    bond = "accord",
                                    bondLabel = tostring(tr.name or "Mutual-Defence Accord"),
                                    accordId = tr.id,
                                    speakerName = amb ~= "" and amb or nil,
                                    partnerName = tostring(m.name or ""),
                                }
                                byPartner[pf], out[#out + 1] = row, row
                            end
                        end
                    end
                end
            end
        end
    end
    return out
end

-- pure: is AI faction allyCode already at war with foeCode?
function AI_Influence.AllyDefAtWar(allyCode, foeCode)
    local aCode, fCode = tostring(allyCode or ""), tostring(foeCode or "")
    if aCode == "" or fCode == "" or aCode == fCode or aCode == "player" then return false end
    if fCode == "xenon" or fCode == "khaak" then return true end
    local pic = AI_Influence._strat and AI_Influence._strat[aCode]
    if type(pic) ~= "table" then return false end
    local warThr = (AI_Influence.REL and AI_Influence.REL.WAR) or -0.1
    if type(pic.rels) == "table" and tonumber(pic.rels[fCode]) and tonumber(pic.rels[fCode]) <= warThr then
        return true
    end
    for _, w in ipairs(pic.wars or {}) do
        if type(w) == "table" and tostring(w.enemy or "") == fCode then return true end
    end
    return false
end

function AI_Influence.AllyDefList()
    local rows = {}
    for _, d in pairs(AI_Influence._allyDuties or {}) do rows[#rows + 1] = d end
    table.sort(rows, function(a, b) return (tonumber(a.at) or 0) > (tonumber(b.at) or 0) end)
    return rows
end

function AI_Influence.AllyDefHistory()
    local rows = {}
    for i, h in ipairs(AI_Influence._allyHist or {}) do rows[i] = h end
    return rows
end

function AI_Influence.AllyDefBlock(duty, verdict)
    if type(duty) ~= "table" then return "" end
    local secName = tostring(duty.sector or "this sector")
    local victimName = tostring(duty.victim or "an allied asset")
    local foeLabel = tostring(duty.foeLabel or "hostile forces")
    local bondLabel = tostring(duty.bondLabel or "oath of protection")
    local s = "\n\nALLIED DEFENCE SUMMONS (" .. bondLabel .. "): " .. victimName .. " in " .. secName
        .. " came under attack by " .. foeLabel .. "."
    if verdict == "accept" then
        s = s .. " THE COMMANDER HAS JUST PLEDGED WARSHIPS TO " .. secName .. ". Thank them, while noting the duty is fulfilled once warships arrive on station."
    elseif verdict == "decline" then
        s = s .. " THE COMMANDER HAS JUST REFUSED TO SEND WARSHIPS under the " .. bondLabel .. ". React in character; your leadership will remember the broken duty."
    elseif duty.state == "accepted" then
        s = s .. " The commander promised to send warships to " .. secName .. "; none has arrived yet."
    else
        s = s .. " You summoned the commander to send warships to " .. secName .. "; they have not answered yet."
    end
    return s
end

function AI_Influence.AllyDefTurn(ctx, text)
    if type(ctx) ~= "table" then return "" end
    local seed = tostring(ctx.seed or ctx.npc_seed or "")
    local cFac = tostring(ctx.real_facid or ctx.faction_id or "")
    local found = nil
    for _, d in pairs(AI_Influence._allyDuties or {}) do
        if d.state == "open" or d.state == "accepted" then
            if (seed ~= "" and (d.seed == seed or d.repseed == seed))
                or (cFac ~= "" and d.vfac == cFac and tostring(ctx.role or ctx.npc_role or ""):lower():find("representative", 1, true)) then
                found = d
                break
            end
        end
    end
    if not found then return "" end
    local verdict = nil
    if found.state == "open" then
        verdict = AI_Influence.AidResponse(text)
        if verdict then
            found.state = (verdict == "accept") and "accepted" or "declined"
            pcall(function()
                AddUITriggeredEvent("ai_influence", "ally_def_reply", { iid = tostring(found.iid or ""), kind = found.state })
            end)
            local spkSeed = (found.repseed ~= "" and found.repseed) or found.seed
            remember(spkSeed, (verdict == "accept")
                and ("I summoned the commander under our " .. tostring(found.bondLabel) .. " to defend " .. tostring(found.sector) .. " and they pledged warships.")
                or ("I summoned the commander under our " .. tostring(found.bondLabel) .. " to defend " .. tostring(found.sector) .. " and they REFUSED."), 9)
            log("ALLY DEFENCE " .. tostring(found.iid) .. " player " .. found.state)
        end
    end
    return AI_Influence.AllyDefBlock(found, verdict)
end

function AI_Influence.AllyDefAttack(params)
    local A = AI_Influence
    local p = type(params) == "table" and params or parse(params)
    local mode = tonumber(A.ALLY_DEF and A.ALLY_DEF.mode) or 1
    if mode <= 0 then return nil, "off" end
    local vCode = tostring(p.vfac or "")
    local fCode = tostring(p.afac or "")
    local secName = tostring(p.sector or "")
    local iid = tostring(p.iid or "")
    if iid == "" or vCode == "" or fCode == "" or secName == "" or vCode == fCode then return nil, "invalid" end
    local partners = A.AllyDefPartners(vCode)
    if #partners == 0 then return nil, "no_bond" end
    local now = tonumber(p.at) or adClock()
    local victimLabel = adDisplayName(p.vname, vCode, "an allied realm")
    local foeLabel = adDisplayName(p.aname, fCode, "hostile forces")
    local assetName = tostring(p.victim or "station")
    local pships = tonumber(p.pships) or 0
    local acted = 0

    for _, bond in ipairs(partners) do
        local pCode = bond.partner
        local bondLabel = tostring(bond.bondLabel or "oath of protection")
        if pCode == "player" and vCode ~= "player" then
            if not A._allyDuties[iid] then
                local spkSeed = (tostring(p.repseed or "") ~= "" and tostring(p.repseed)) or tostring(p.seed or "")
                local spkName = (tostring(p.repname or "") ~= "" and tostring(p.repname))
                    or (tostring(p.who or "") ~= "" and tostring(p.who))
                    or ("Envoy of " .. victimLabel)
                local spkRole = (tostring(p.repname or "") ~= "" and "representative") or (p.kind == "station" and "station manager" or "captain")
                local duty = {
                    iid = iid, vfac = vCode, victimLabel = victimLabel, victim = assetName, vid = tostring(p.vid or ""),
                    afac = fCode, foeLabel = foeLabel, sector = secName, sm = tostring(p.sm or ""),
                    bond = bond.bond, bondLabel = bondLabel, accordId = bond.accordId,
                    seed = tostring(p.seed or ""), repseed = tostring(p.repseed or ""), spkName = spkName,
                    state = pships > 0 and "honoured" or "open", at = now, pships = pships,
                }
                if pships > 0 then
                    adPushHistory({
                        iid = iid, kind = "honoured", role = "player_protector", allyFac = "player", victimFac = vCode,
                        attackerFac = fCode, sector = secName, bond = bond.bond, bondLabel = bondLabel, sent = pships, at = now,
                    })
                    remember(spkSeed, "When " .. assetName .. " in " .. secName .. " was attacked by " .. foeLabel
                        .. ", the commander already kept " .. pships .. " warship(s) on station under our " .. bondLabel .. ".", 8)
                    log("ALLY DEFENCE " .. iid .. " immediately honoured by " .. pships .. " player warship(s) already in " .. secName)
                else
                    A._allyDuties[iid] = duty
                    pcall(function()
                        AddUITriggeredEvent("ai_influence", "ally_def_open", {
                            iid = iid, vfac = vCode, afac = fCode, sector = secName, sm = tostring(p.sm or ""),
                        })
                    end)
                    local plainTitle = "DEFENCE CALL - " .. victimLabel .. " (" .. secName .. ")"
                    local plainBody = assetName .. " of " .. victimLabel .. " is under attack by " .. foeLabel .. " in " .. secName
                        .. ". Under your " .. bondLabel .. ", send at least 1 combat ship to " .. secName .. " to honour your word."
                    adSay({
                        family = "petition",
                        speaker = { token = spkSeed ~= "" and ("npc" .. spkSeed:gsub("%-", "m")) or nil, name = spkName, role = spkRole, faction = victimLabel },
                        facts = {
                            assetName .. " of " .. victimLabel .. " is under attack by " .. foeLabel .. " in " .. secName .. ".",
                            victimLabel .. " calls on the commander under their " .. bondLabel .. ".",
                            "Sending 1 or more warships to " .. secName .. " honours the obligation.",
                        },
                        brief = "Summon the commander urgently to send warships to " .. secName .. " under your " .. bondLabel .. ".",
                        plain = { title = plainTitle, body = plainBody },
                        record = bondLabel .. ": " .. assetName .. " under attack by " .. foeLabel .. " in " .. secName .. ".",
                        sender = spkName .. ", " .. victimLabel,
                        priority = "high",
                        key = "allydef_call_" .. iid,
                        cmdid = tostring(p.vid or ""),
                    })
                    log("ALLY DEFENCE SUMMONS " .. iid .. " opened for player by " .. vCode .. " (" .. bondLabel .. ") in " .. secName)
                end
                acted = acted + 1
            end
        elseif pCode ~= "player" then
            local coolKey = pCode .. ":" .. vCode
            local coolS = tonumber(A.ALLY_DEF and A.ALLY_DEF.cooldownS) or 7200
            local lastAt = tonumber(A._allyCool[coolKey])
            if not lastAt or now - lastAt >= coolS then
                local allyPic = A._strat and A._strat[pCode]
                local allyLabel = adDisplayName((allyPic and allyPic.name) or bond.partnerName, pCode, "An allied realm")
                if A.AllyDefAtWar(pCode, fCode) then
                    local reqId = iid .. ":" .. pCode
                    local maxShips = math.max(1, math.min(6, tonumber(A.ALLY_DEF and A.ALLY_DEF.maxShips) or 3))
                    A._allyPending[reqId] = {
                        reqId = reqId, iid = iid, allyFac = pCode, allyLabel = allyLabel,
                        victimFac = vCode, victimLabel = victimLabel, assetName = assetName,
                        attackerFac = fCode, foeLabel = foeLabel, sector = secName,
                        bond = bond.bond, bondLabel = bondLabel, speakerName = bond.speakerName, at = now,
                    }
                    pcall(function()
                        AddUITriggeredEvent("ai_influence", "strat_reinforce", {
                            fac = pCode, target = fCode, sector = secName, sm = tostring(p.sm or ""),
                            max = maxShips, allyreq = reqId,
                        })
                    end)
                    log("ALLY DEFENCE REQUEST " .. reqId .. ": asking " .. pCode .. " reserves -> " .. secName .. " vs " .. fCode .. " (" .. bondLabel .. ")")
                    acted = acted + 1
                else
                    -- SPEC-908 invariant: never silently force an AI partner into a new war; press its council instead.
                    if A.StratEngage and not (A.STRAT_CFG and A.STRAT_CFG.enabled == false) then
                        pcall(A.StratEngage, pCode, 45, victimLabel .. " is under attack by " .. foeLabel .. " in " .. secName .. " (" .. bondLabel .. ")")
                    end
                    adPushHistory({
                        iid = iid, kind = "council_referred", role = "ai_partner", allyFac = pCode, victimFac = vCode,
                        attackerFac = fCode, sector = secName, bond = bond.bond, bondLabel = bondLabel, sent = 0,
                        bad = "not at war with attacker", at = now,
                    })
                    log("ALLY DEFENCE " .. iid .. ": " .. pCode .. " is not at war with " .. fCode .. " - referred to council, no ship dispatched")
                end
            else
                log("ALLY DEFENCE " .. iid .. ": " .. pCode .. " on cooldown for " .. vCode)
            end
        end
    end
    return acted
end

function AI_Influence.AllyDefOnReinforced(q)
    local A = AI_Influence
    if type(q) ~= "table" then return false end
    local reqId = tostring(q.allyreq or "")
    local req = reqId ~= "" and A._allyPending[reqId] or nil
    if not req then return false end
    A._allyPending[reqId] = nil
    local reb = tonumber(q.reb) or 0
    local bor = tonumber(q.bor) or 0
    local sent = reb + bor
    local now = adClock()
    local names = tostring(q.names or ""):gsub(";%s*$", "")
    local badWhy = tostring(q.bad or "")
    if sent > 0 then
        A._allyCool[req.allyFac .. ":" .. req.victimFac] = now
    end
    adPushHistory({
        reqId = reqId, iid = req.iid, kind = sent > 0 and "dispatched" or "unable",
        role = "ai_partner", allyFac = req.allyFac, victimFac = req.victimFac,
        attackerFac = req.attackerFac, sector = req.sector, bond = req.bond, bondLabel = req.bondLabel,
        sent = sent, names = names, bad = badWhy, at = now,
    })
    if req.victimFac == "player" then
        local spkName = req.speakerName or ("Envoy of " .. req.allyLabel)
        if sent > 0 then
            local plainTitle = "ALLIED DEFENCE - " .. req.allyLabel
            local plainBody = req.allyLabel .. " has dispatched " .. sent .. " warship(s) to " .. req.sector
                .. " against " .. req.foeLabel .. " under your " .. req.bondLabel
                .. (names ~= "" and (" (" .. names .. ").") or ".")
            adSay({
                family = "petition",
                speaker = { name = spkName, role = "envoy", faction = req.allyLabel },
                facts = {
                    req.assetName .. " came under attack by " .. req.foeLabel .. " in " .. req.sector .. ".",
                    req.allyLabel .. " dispatched " .. sent .. " reserve warship(s) to " .. req.sector .. " under your " .. req.bondLabel .. ".",
                },
                brief = "Inform the commander that your fleets are outbound to " .. req.sector .. " to honour your " .. req.bondLabel .. ".",
                plain = { title = plainTitle, body = plainBody },
                record = req.bondLabel .. ": " .. sent .. " warship(s) dispatched by " .. req.allyLabel .. " to " .. req.sector .. ".",
                sender = spkName .. ", " .. req.allyLabel,
                priority = "high",
                key = "allydef_sent_" .. reqId,
            })
        else
            local plainTitle = "ALLIED DEFENCE - " .. req.allyLabel
            local plainBody = req.allyLabel .. " could not spare reserve warships for " .. req.sector
                .. " against " .. req.foeLabel .. " right now; its fleets are committed on other fronts."
            adSay({
                family = "petition",
                speaker = { name = spkName, role = "envoy", faction = req.allyLabel },
                facts = {
                    req.assetName .. " came under attack by " .. req.foeLabel .. " in " .. req.sector .. ".",
                    req.allyLabel .. " has 0 spare reserve warships behind its fronts to send to " .. req.sector .. " right now.",
                },
                brief = "Tell the commander honestly that you have no spare warships to send to " .. req.sector .. " right now; never claim ships are on the way.",
                plain = { title = plainTitle, body = plainBody },
                record = req.bondLabel .. ": " .. req.allyLabel .. " had 0 spare reserve warships for " .. req.sector .. ".",
                sender = spkName .. ", " .. req.allyLabel,
                priority = "low",
                key = "allydef_none_" .. reqId,
            })
        end
    end
    log("ALLY DEFENCE READBACK " .. reqId .. ": sent=" .. sent .. (badWhy ~= "" and (" why=" .. badWhy) or ""))
    return true
end

function AI_Influence.AllyDefOnOutcome(params)
    local A = AI_Influence
    local q = type(params) == "table" and params or parse(params)
    local iid = tostring(q.iid or "")
    local duty = A._allyDuties[iid]
    local kind = tostring(q.kind or "")
    local pships = tonumber(q.pships) or 0
    local vCode = tostring((duty and duty.vfac) or q.vfac or "")
    local secName = tostring((duty and duty.sector) or q.sector or "")
    if duty then A._allyDuties[iid] = nil end
    local bondLabel = tostring(duty and duty.bondLabel or "oath of protection")
    local foeLabel = tostring(duty and duty.foeLabel or "hostile forces")
    local spkSeed = duty and ((duty.repseed ~= "" and duty.repseed) or duty.seed) or ""
    adPushHistory({
        iid = iid, kind = kind, role = "player_protector", allyFac = "player", victimFac = vCode,
        attackerFac = tostring((duty and duty.afac) or q.afac or ""), sector = secName,
        bond = duty and duty.bond or "sworn", bondLabel = bondLabel, sent = pships, at = adClock(),
    })
    if kind == "honoured" then
        remember(spkSeed, "When " .. secName .. " came under attack by " .. foeLabel
            .. ", the commander honoured our " .. bondLabel .. " with " .. math.max(1, pships) .. " warship(s).", 9)
        if duty and duty.bond == "sworn" and A._vassals and A._vassals[vCode] then
            pcall(function() AddUITriggeredEvent("ai_influence", "pol_hap", { v = vCode, d = 2 }) end)
        end
    elseif kind == "declined" or kind == "lost_unprotected" or kind == "unanswered" then
        remember(spkSeed, "When " .. secName .. " came under attack by " .. foeLabel
            .. ", the commander did not send warships under our " .. bondLabel .. " (" .. kind:gsub("_", " ") .. ").", 9)
        if (kind == "declined" or kind == "lost_unprotected") and A.HarmRecord and vCode ~= "" then
            pcall(A.HarmRecord, {
                k = "call_refused", by = "player", on = vCode, src = "lua:allydef", vs = 1,
                dk = "allydef:" .. iid,
            })
        end
        if duty and duty.bond == "sworn" and kind == "lost_unprotected" and A._vassals and A._vassals[vCode] then
            pcall(function() AddUITriggeredEvent("ai_influence", "pol_hap", { v = vCode, d = -3 }) end)
            if A.StratEngage then
                pcall(A.StratEngage, vCode, 50, "our station in " .. secName .. " fell with no warship from our protector")
            end
        end
    end
    log("ALLY DEFENCE OUTCOME " .. iid .. " -> " .. kind .. " (pships=" .. pships .. ")")
    return true
end

if RegisterEvent then
    RegisterEvent("AIChat.ally_attack", function(_, params) AI_Influence.AllyDefAttack(params) end)
    RegisterEvent("AIChat.ally_def_outcome", function(_, params) AI_Influence.AllyDefOnOutcome(params) end)
    RegisterEvent("AIChat.mod_reset", function()
        AI_Influence._allyDuties = {}
        AI_Influence._allyPending = {}
        AI_Influence._allyCool = {}
        AI_Influence._allyHist = {}
    end)
end

log("aic_aid.lua loaded")
