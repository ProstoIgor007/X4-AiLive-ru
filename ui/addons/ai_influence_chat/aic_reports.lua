-- aic_reports.lua - OFFICERS REPORT ON THEIR OWN INITIATIVE (#480).
--
-- Ken: "these NPCs can't exactly contact you ... he can only reply to my message." And: "I don't want Lua
-- to generate reports. I want the LLM from Player2 to generate the reports."
--
-- So the split is strict:
--   MD (ai_influence_combat.xml) NOTICES: a ship under an officer holding a plan was lost, came under fire,
--      or finished an order and is now idle. Those are engine events, not anyone's claim.
--   This file GATHERS the facts (who, what, the officer's rank, persona and standing plan) and hands them
--      to the Player2 model as the officer.
--   The MODEL DECIDES whether the officer contacts the player at all, and says it in his own voice. It may
--      answer SILENT - an officer who reports every hit is not an officer, he is an alarm.
-- Nothing here writes the officer's words. Lua never fills in a template.
--
-- Its own file (aic_uix.lua is past the Forge editor's 500 KB limit). Loaded after aic_uix.lua and
-- aic_rank.lua; uses AI_Influence.LoadCard/StoreCard/SendDirect/RankOf/NewCard at runtime.

AI_Influence = AI_Influence or {}

-- #488 Ken: "this is a little invasive. The player could be in the middle of doing something... sit reps
-- should come through high priority messages with a tag to call that officer." Reports are messages by
-- default; the message's map button opens on the officer's ship (Comm is one right-click away). The
-- incoming CALL (#480) is kept behind this switch rather than deleted - it works, it is just not the default.
AI_Influence.REPORT_BY_CALL = false
-- SETTINGS (aic_tune.lua) #491: questions after orders - 0 OFF (he acknowledges and asks nothing), 1 BY SKILL (as built)
AI_Influence.ORDERS_ASK = 1

-- REPORTS R1 (Ken 2026-10-29: "a frago counts as a sit rep ... contact reports count as a sit rep ... differentiate"): one kind, one
-- name. A kind with no name of its own was titled SITREP - live, every withdraw and fight report read as a SITREP. Now each kind is
-- named and an unknown kind is a plain REPORT, never a SITREP (a SITREP is the commander's consolidated picture).
local REPORT_TITLES = { loss = "LOSS REPORT - ", contact = "CONTACT - ", phase = "PHASE REPORT - ", complete = "MISSION COMPLETE - ",
    sitrep = "SITREP - ", order = "TASKREP - ", taskrep = "TASKREP - ", withdraw = "WITHDRAWING - ", fight = "ENGAGING - ", frago = "FRAGO - ", conflict = "ORDER CONFLICT - " }
function AI_Influence.ReportTitle(kind)
    return REPORT_TITLES[tostring(kind or "")] or "REPORT - "
end
-- VOICE-ALL uses the report's existing call. A subject may identify its scope,
-- while the native report kind and any outcome remain separate.
local function reportSubjectsOn()
    local A = AI_Influence
    return A._tuneLoaded == true and A.VOICE and (tonumber(A.VOICE.mode) or 0) > 0
end

local function splitReportSubject(reply, p)
    local cleaned = tostring(reply or ""):gsub("^%s*%*%*(%a+)%*%*:%s*", "%1: "):gsub("^%s*%*%*(%a+:)%*%*%s*", "%1 ")
    local label, heading, body = cleaned:match("^(%a+):[ \t]*([^\r\n]*)\r?\n(.*)$")
    if not label or label:lower() ~= "subject" then
        if cleaned:lower():match("^subject:[^\r\n]*$") then return "" end
        return reply
    end
    body = body:gsub("^%s+", "")
    if body == "" then return "" end
    heading = heading:gsub("^%s+", ""):gsub("%s+$", "")
    if #heading == 0 or #heading > 70 or heading:find("[%c|<>]") then return body end
    local function matches(name)
        return name ~= nil and name ~= "?" and heading:lower() == name:lower()
    end
    if matches(p.ship) or matches(p.cmdrship) or matches(p.sector)
        or (p.ship and p.sector and p.ship ~= "?" and p.sector ~= "?" and matches(p.ship .. " at " .. p.sector)) then
        return body, heading
    end
    return body
end

local function log(msg)
    if DebugError then DebugError("[AICHAT][REPORT] " .. tostring(msg)) end
end

local function parse(params)
    local p = {}
    params = tostring(params or "")
    -- `plan` rides LAST and is free text: take the rest of the line, so a '|' inside it cannot cut fields.
    local pi = string.find(params, "|plan=", 1, true)
    if pi then
        p.plan = string.sub(params, pi + 6)
        params = string.sub(params, 1, pi - 1)
    end
    for pair in string.gmatch(params, "([^|]+)") do
        local eq = string.find(pair, "=")
        if eq then p[string.sub(pair, 1, eq - 1)] = string.sub(pair, eq + 1) end
    end
    return p
end

-- The FACTS of the event, as plain statements. These are what happened in the engine; how the officer
-- reads them and whether he speaks is the model's business.
-- CODEX native366: limits constrain the writer; they are not an event the officer should recite.
local ORDER_REPORT_LIMITS = "Only claim an objective was achieved when a supplied observation establishes it."
    .. " An ended order does not identify what every ship is doing. Describe your own ship's duty only from"
    .. " its supplied observation, not from another order ending. Do not invent contacts, an all-clear,"
    .. " arrival or time spent on patrol. Give a duration only when a supplied timed-completion observation"
    .. " establishes it. Omit unavailable observations unless that uncertainty matters to your superior."
local SHIP_CODE = "%u%u%u%-%d%d%d"
local REPORT_CODE = "%f[%w](" .. SHIP_CODE .. ")%f[%W]"
local UNNAMED_REPORT_SHIP = "one of the assigned ships"

-- Name only craft referenced by the event. The event names its own participants,
-- and the existing owned-ship reader can name other executing craft by exact code.
local function reportShipNames(p)
    local names, wanted = {}, {}
    local function record(code, name)
        if code and name and name ~= "" and name ~= code and name ~= "?" and name ~= "nil" then
            names[code] = name
        end
    end
    record(p.cmdid, p.cmdrship)
    record(p.sid, p.ship)
    local mentioned = table.concat({ p.cmdid or "", p.sid or "", p.detail or "", p.failwindows or "" }, " ")
    for code in mentioned:gmatch(REPORT_CODE) do
        if not names[code] then wanted[code] = true end
    end
    if next(wanted) and AI_Influence.OwnShipList then
        for _, ship in ipairs(AI_Influence.OwnShipList()) do
            if wanted[ship.id] then record(ship.id, ship.name) end
        end
    end
    -- A destroyed ship no longer appears in the live census. The recorded loss still has its identity.
    local losses = (AI_Influence._mia or {}).losses or {}
    for i = #losses, 1, -1 do
        local loss = losses[i]
        if wanted[loss.id] and not names[loss.id] then record(loss.id, loss.ship) end
    end
    for code in pairs(wanted) do
        if not names[code] then names[code] = UNNAMED_REPORT_SHIP end
    end
    return names
end

local function namedReportText(text, names, evidence)
    return (text:gsub(REPORT_CODE, function(code)
        local name = names[code]
        -- Distinguish scoped failure records even when no display name is known.
        if not evidence or name ~= UNNAMED_REPORT_SHIP then return name end
    end))
end

-- The floor model can echo audit boilerplate even when told to leave it out.
-- Strip stock attributions and objective disclaimers while keeping actual uncertainty.
local function orderReportVoice(text, names)
    text = text:gsub("(r[au]n to its end) according to the [^.,;!?]- logs?%f[%p%z]", "%1")
        :gsub("([Tt])he log shows the order ran to its end", "%1he order ran to its end")
    for _, lead in ipairs({ ", though the record does not confirm whether ", ", but it does not confirm whether " }) do
        local clause = lead .. "[^.!?,]- objective was achieved"
        text = text:gsub(clause .. " or if any contacts were encountered", ""):gsub(clause, "")
    end
    return namedReportText(text, names)
end

local function isReplyPending(p)
    return type(p) == "table" and (p.replypending == "1"
        or tostring(p.detail or ""):find("answer not back yet", 1, true) ~= nil)
end
local function courierPrematureReturnClaim(reply)
    local s = tostring(reply or ""):lower():gsub("%s+", " ")
    if s == "" then return false end
    if s:find("not returned", 1, true) or s:find("hasn't returned", 1, true)
        or s:find("have not returned", 1, true) or s:find("haven't returned", 1, true) then
        return false
    end
    return s:find("has returned", 1, true) ~= nil
        or s:find("have returned", 1, true) ~= nil
        or s:find("returned with", 1, true) ~= nil
        or s:find("is back with", 1, true) ~= nil
        or s:find("came back with", 1, true) ~= nil
        or s:find("no further action is required", 1, true) ~= nil
end

local function orderReportDetail(p, names)
    local detail = tostring(p.detail or "outcome unknown")
    local unknownEnd = p.endkind == "UNKNOWN" or detail:find("how it ended is not known", 1, true) ~= nil
    if p.orderset == "1" then
        -- Exact producer-owned wrapper only. Keep every outcome, failure and omission after it.
        local count, outcomes = detail:match("^The (%d+) tracked order%(s%) accepted from this instruction have ended%. This is not proof of their objective being achieved%.%s*(.*)$")
        if count then
            if isReplyPending(p) and count == "1" then
                detail = "This update concerns the outbound delivery leg of 1 courier order (reply leg still pending). " .. outcomes
            else
                detail = "This update concerns " .. count .. (count == "1" and " order. " or " orders. ") .. outcomes
            end
        end
    end
    if unknownEnd then
        -- Watch eviction can be UNKNOWN while its handle is still running; no invented end.
        detail = detail:gsub("ended; how it ended is not known", "its outcome is not known")
            :gsub("how it ended is not known", "its outcome is not known")
    end
    local projected, count = detail:gsub("step %d+ ([%w_]+) to (" .. SHIP_CODE .. "): ([^;]+)", function(verb, code, outcome)
        local action = verb == "goto_sector" and "travel" or verb:gsub("_", " ")
        local order = action .. " order for " .. code
        local reached = outcome:match("^the ship reached (.+)$")
        if reached then return "The " .. order .. " ended on arrival in " .. reached end
        local handed = outcome:match("^the message was handed to (.+)$")
        if handed then return "The " .. order .. " delivered the message to " .. handed end
        if outcome == "the ship was destroyed before the order ended" then
            return "The " .. order .. " ended because the ship was destroyed"
        end
        if outcome == "its outcome is not known" then return "The outcome of the " .. order .. " is unknown" end
        return "The " .. order .. " " .. outcome
    end)
    if count > 0 then projected = projected:gsub("; The ", ". The "):gsub(";%s*$", "") end
    return namedReportText(projected, names), unknownEnd -- raw native packet/audit remains unchanged
end
local function factLines(p, names)
    local ship = tostring(p.ship or "a ship")
    if names then
        ship = names[p.sid] or ship
    elseif p.sid and p.sid ~= "" then
        ship = ship .. " (" .. p.sid .. ")"
    end
    local where = (p.sector and p.sector ~= "") and (" in " .. p.sector) or ""
    if p.kind == "loss" then
        return "One of the ships under your command, " .. ship .. ", has just been DESTROYED" .. where
            .. ((p.detail and p.detail ~= "") and (" by " .. p.detail) or "") .. "."
    elseif p.kind == "contact" then
        return "One of the ships under your command, " .. ship .. ", is UNDER FIRE" .. where
            .. ((p.detail and p.detail ~= "") and (" from " .. p.detail) or "") .. ". Its hull is at "
            .. tostring(p.hull or "?") .. "%."
    elseif p.kind == "taskrep" then
        return "The reported ships' queued orders have ended.", ORDER_REPORT_LIMITS
    elseif p.kind == "sitrep" then
        return "An update is due for your assigned task or operation: " .. tostring(p.detail or "progress not supplied")
            .. ". Report only the supplied evidence about that task; missing observations remain unknown."
    elseif p.kind == "phase" then
        return "Your operation has moved on: " .. tostring(p.detail or "a phase is complete") .. "."
    elseif p.kind == "complete" then
        return "Your operation is COMPLETE: " .. tostring(p.detail or "the end state is reached") .. ". This is your final report on it."
    elseif p.kind == "idle" then
        return "One of the ships under your command, " .. ship .. ", has finished its " .. tostring(p.detail or "")
            .. " order" .. where .. " and now has nothing to do."
    elseif p.kind == "conflict" then
        return "An attempted mission step conflicts with the orders in force. Those orders remain unchanged; no replacement was issued. "
            .. tostring(p.detail or "") .. " Report what prevents the mission and request clarification. This is not a finished or completed order."
    elseif p.kind == "order" then
        -- CODEX planless reports: the issuer's ship may never have received an order in this set.
        local detail, unknownEnd = orderReportDetail(p, names)
        if isReplyPending(p) then
            local subject = p.orderset == "1"
                and "The courier outbound delivery leg from this instruction has finished, while the reply leg is still pending (the courier has NOT returned and no answer exists yet)"
                or ("The courier outbound delivery leg on your own ship, " .. ship .. ", has finished" .. where .. ", while the reply leg is still pending (the courier has NOT returned and no answer exists yet)")
            local limits = ORDER_REPORT_LIMITS
                .. " COURIER HAND-OVER ONLY: the message was handed over, the answer is NOT back yet, and the courier has NOT returned."
                .. " Do NOT say or imply that the courier has returned, that any reply or response was received, or that no further action is required;"
                .. " state that the message was delivered and the answer awaits the courier's return."
            return subject .. ". Outcome: " .. detail .. ". ", limits
        end
        local subject = p.orderset == "1" and (unknownEnd and "There is an update on the orders from this instruction"
            or "The orders from this instruction have ended")
            or (unknownEnd and ("There is an update on your own ship's order, " .. ship)
                or ("An order on your own ship, " .. ship .. ", has ended" .. where))
        return subject .. ". Outcome: " .. detail .. ". "
            .. ((p.endkind == "REPLACED" and p.endcause == "chain_retask") and "A newer accepted instruction superseded this one; it was not completed. " or ""), ORDER_REPORT_LIMITS
    end
    return nil
end

-- #489 ONE CONTEXT FOR AN OFFICER, WHEREVER HE SPEAKS OR DECIDES. Ken: "everything should be RAGed." The
-- conversation retrieved the officer's memories (RoleRAG, #226) but reports and plan reviews did not - a
-- review was decided by "Colossus E", a ship name with no memory, no rank and no doctrine. Every officer
-- prompt now starts from the same assembly: who he is, his rank IN FULL, the standing doctrine plus the
-- doctrine this situation touches, the memories RELEVANT TO THIS SITUATION (the situation is the RoleRAG
-- query), and his recent conversation. cb(text, card, rank, token).
-- Native321: an old report's account figure is not evidence about this task. Projection only; retain the stored original.
local function moneyWords(text)
    local s = tostring(text or ""):lower()
    return s:find("credits", 1, true) or s:find("%f[%a]cr%f[%A]") or s:find("%f[%a]money%f[%A]")
        or s:find("%f[%a]funds%f[%A]") or s:find("%f[%a]wallet%f[%A]") or s:find("account balance", 1, true)
end
function AI_Influence.ReportMemoryFits(text, cat)
    return cat ~= "reports" or not moneyWords(text)
end
local function wholeAccount(text)
    local s = tostring(text or ""):lower():gsub("'", ""):gsub("%s+", " ")
    if not moneyWords(s) then return false end
    for _, phrase in ipairs({ "fleet credit", "fleets credit", "fleet account", "fleets account", "fleet funds",
        "faction credit", "factions credit", "faction account", "factions account", "faction funds",
        "player account", "players account", "our account", "my account", "overall account", "overall funds",
        "account balance", "bank balance", "wallet balance", "my wallet", "our wallet", "your wallet",
        "credits have decreased", "credits have increased" }) do
        if s:find(phrase, 1, true) then return true end
    end
    return false
end
function AI_Influence.ReportScopeText(text)
    text = tostring(text or "")
    local parts, at, removed = {}, 1, 0
    local function clause(last)
        local s = text:sub(at, last):gsub("^%s+", ""):gsub("%s+$", "")
        if s ~= "" then
            if wholeAccount(s) then removed = removed + 1 else parts[#parts + 1] = s end
        end
        at = last + 1
    end
    for i = 1, #text do
        local c = text:sub(i, i)
        if c == "\n" or c == ";" or c == "." or c == "!" or c == "?" then
            local decimal = c == "." and text:sub(i - 1, i - 1):match("%d") and text:sub(i + 1, i + 1):match("%d")
            if not decimal then clause(i) end
        end
    end
    clause(#text)
    if removed == 0 then return text, 0 end -- normal prose and current task-attributed expenses keep their original bytes.
    return table.concat(parts, " "), removed
end

function AI_Influence.OfficerContext(seed, situation, fleet, cb, cat, currentOnly)
    local token = "npc" .. string.gsub(tostring(seed or ""), "%-", "m")
    AI_Influence.LoadCard(token, function(card)
        card = (type(card) == "table") and card or AI_Influence.NewCard()
        local r = AI_Influence.RankOf and AI_Influence.RankOf(card, { fleetcmd = tonumber(fleet) or 0 }) or nil
        -- D13 (SPEC-AUTH-01): an acting seat commands as its post - his reviews and reports say what his conversation and the
        -- order gate already grant (the substantive rank stays everywhere else)
        local _ra, _rsrc = nil, nil
        if AI_Influence.RankForCommand then _ra, _rsrc = AI_Influence.RankForCommand(card, { seed = seed, fleetcmd = tonumber(fleet) or 0 }) end
        local ncmReport = cat == "reports" and _rsrc == "ncm"
        if _rsrc == "acting" or _rsrc == "civilian" or ncmReport then r = _ra end
        local function build(rec)
            local kept, withheld = {}, 0
            for _, t in ipairs(rec or {}) do
                if AI_Influence.ReportMemoryFits(t, cat) then kept[#kept + 1] = t else withheld = withheld + 1 end
            end
            rec = kept
            local parts = {}
            if card.persona and card.persona ~= "" then parts[#parts + 1] = "YOUR CHARACTER: " .. tostring(card.persona) .. "." end
            if _rsrc == "civilian" then
                parts[#parts + 1] = "YOUR POST: civilian pilot. Report from the duties of your own ship."
            elseif ncmReport then
                parts[#parts + 1] = "YOUR RANK: " .. r.title .. ". You serve in the non-commissioned ranks."
            elseif r and AI_Influence.RankEntryText then
                parts[#parts + 1] = "YOUR " .. ((_rsrc == "acting") and "APPOINTMENT" or "RANK") .. " IN FULL: " .. AI_Influence.RankEntryText(r)
            end
            local isCiv = _rsrc == "civilian"
            if not isCiv and AI_Influence.DoctrineCoreText then parts[#parts + 1] = AI_Influence.DoctrineCoreText() end
            -- #677 his command decisions read what his conversation reads: the player's fleet doctrine, his own doctrine
            -- (seeded from his temperament when he has none) and his temperament
            if not isCiv and AI_Influence.DocSeedCard and AI_Influence.DocSeedCard(card, (AI_Influence.GameDay and AI_Influence.GameDay()) or 0) and AI_Influence.StoreCard then
                AI_Influence.StoreCard(token, card)
            end
            local pdb = AI_Influence.PlayerDoctrineBlock and AI_Influence.PlayerDoctrineBlock() or ""
            if pdb ~= "" then parts[#parts + 1] = pdb end
            local own = (not isCiv and AI_Influence.LearnedDoctrineText) and AI_Influence.LearnedDoctrineText(card) or ""
            if own ~= "" and (not AI_Influence.DocOfficerOwn or AI_Influence.DocOfficerOwn()) then parts[#parts + 1] = own end
            if not isCiv and AI_Influence.CommandTemperament then parts[#parts + 1] = AI_Influence.CommandTemperament(card) end
            -- CODEX SPEC754: same actor's existing character/training supplements, never replaces, the character above.
            local experience = AI_Influence.CommandExperienceBlock and AI_Influence.CommandExperienceBlock(seed, card) or ""
            if experience ~= "" then parts[#parts + 1] = experience end
            local dr = (not isCiv and AI_Influence.DoctrineRecall) and AI_Influence.DoctrineRecall(situation, r) or ""
            if dr ~= "" then parts[#parts + 1] = dr end
            dr = AI_Influence.LawPromptOfficer and AI_Influence.LawPromptOfficer(situation) or ""   -- #887 the Code, when the matter is the law
            if dr ~= "" then parts[#parts + 1] = dr end
            -- #623 his wing's open losses (engine facts) - his reports and reviews may ask for replacements
            local rl = AI_Influence.ReinfLineFor and AI_Influence.ReinfLineFor(seed) or ""
            if rl ~= "" then parts[#parts + 1] = rl end
            local recallIndex
            if rec and #rec > 0 then
                recallIndex = #parts + 1
                parts[recallIndex] = "WHAT YOU REMEMBER THAT BEARS ON THIS (your own memories): " .. table.concat(rec, "; ") .. "."
            end
            if not currentOnly and type(card.turns) == "table" and #card.turns > 0 then
                local mem = {}
                for k = math.max(1, #card.turns - 5), #card.turns do
                    local t = card.turns[k]
                    if type(t) == "table" and t.text and AI_Influence.ReportMemoryFits(t.text, cat) then
                        mem[#mem + 1] = ((t.role == "user") and "Commander: " or "You: ") .. tostring(t.text):sub(1, 300)
                    end
                end
                if #mem > 0 then parts[#parts + 1] = "YOUR RECENT CONVERSATION WITH THE PLAYER (what was ordered and what you promised): "
                    .. table.concat(mem, " | ") .. "." end
            end
            -- CODEX native179: witness only the record already appended in this callback, not a new lookup/card dump.
            local training = experience:match("^YOUR TRAINING RECORD: (.-)%. ") or "not supplied"
            log("OFFICER CONTEXT token=" .. token .. " rank=" .. tostring(r and r.key) .. " recalled=" .. tostring(rec and #rec or 0)
                .. " historical_finance_withheld=" .. tostring(withheld)
                .. " experience=" .. ((experience ~= "") and "present" or "absent") .. " training=[" .. training .. "]"
                .. " character=" .. ((experience:find("YOUR CHARACTER RECORD:", 1, true)) and "present" or "absent"))
            local context = table.concat(parts, " ")
            local recall, withoutRecall
            if cat == "plans" and recallIndex then
                recall = table.remove(parts, recallIndex)
                withoutRecall = table.concat(parts, " ")
            end
            cb(context, card, r, token, recall, withoutRecall)
        end
        -- Old voiced reports live in both recall and recent turns. A routine end reports this event.
        if currentOnly then build()
        else AI_Influence.RecallFor(token, card, tostring(situation or ""), 6, build, cat) end
    end)
end

-- REPORTS R3b: the unit an officer commands - his corps billet's own name ("Task Group 1A Element 2"), or nil with no billet
function AI_Influence.ReportUnitOf(token)
    local st = AI_Influence._corps
    local id = st and st.by and st.by[tostring(token or "")]
    if not id or not AI_Influence.CorpsLayout then return nil end
    local ok, L = pcall(AI_Influence.CorpsLayout)
    local b = ok and L and L.byId and L.byId[id]
    return b and b.scope or nil
end

-- REPORTS R3 (Ken 2026-10-29: "in the consolidated sit rep it should say who is doing what"): the facts of a report as the
-- consolidated SITREP's fields (aic_sa.lua SaConsolidate) - where, what the unit is doing in the third person, engaged / withdrew /
-- lost. Code-built from the report's own facts; never his words.
local REPORT_SHORT = { phase = "phase begun", complete = "mission complete", taskrep = "queued orders ended; objective not confirmed", withdraw = "withdrawing", fight = "engaging",
    contact = "in contact", loss = "ship lost", sitrep = "reporting", conflict = "orders unchanged; clarification required" }
local ORDER_END_SHORT = { FINISHED = "order ran to its end; objective not confirmed", COMPLETED = "order ran its full term; objective not confirmed",
    CANCELLED = "order cancelled; completion not confirmed", REPLACED = "order replaced before it finished", UNKNOWN = "order outcome unknown" }
function AI_Influence.ReportFields(p)
    p = type(p) == "table" and p or {}
    local k = tostring(p.kind or "")
    local ship = tostring(p.cmdrship or "")
    local short = k == "order" and (ORDER_END_SHORT[tostring(p.endkind or "")] or "order ended; outcome unknown") or REPORT_SHORT[k] or "reporting"
    return { loc = tostring(p.sector or ""), short = short .. ((ship ~= "" and ship ~= "nil") and (" (" .. ship .. ")") or ""),
             eng = (k == "fight") and 1 or 0, wd = (k == "withdraw") and 1 or 0,
             lost = (k == "loss" and tostring(p.ship or "") ~= "") and { tostring(p.ship) } or {},
             -- CODEX: preserve the engine's restriction up every consolidation hop, without granting an override.
             request = k == "conflict" and ("Orders need attention: " .. tostring(p.detail or "the mission step is blocked")) or "none" }
end

-- REPORTS R2 (Ken 2026-10-29: "LTs work for LT commanders and they work for commanders ... their sit reps go to them"): who an
-- officer reports to is the CORPS CHAIN - the nearest occupied billet above his, the one his orders come down - not the ships'
-- fleet tree. Live: Commander Elmanckatsalss, seated under Ho t'Plt, reported straight to the player because the Aurora sits in no
-- X4 fleet above his. #484 below then holds the report for that superior, who folds it into his own; only the top of each chain
-- reports to the player. An officer with no billet keeps the fleet tree. SETTING m_reportChain; OFF = the fleet tree (as before).
if AI_Influence.REPORTS_BY_CHAIN == nil then AI_Influence.REPORTS_BY_CHAIN = true end
local function rankWords(rk)
    local s = tostring(rk or ""):gsub("_", " ")
    return (s:gsub("(%a)(%a*)", function(a, b) return a:upper() .. b end))
end
-- p = the parsed report (rewritten in place: upseed / up / upship); -> "chain" | "player" | nil (the fleet tree stands)
function AI_Influence.ReportChainUp(p, token)
    if AI_Influence.REPORTS_BY_CHAIN == false or type(p) ~= "table" then return nil end
    local st = AI_Influence._corps
    if not (st and AI_Influence.CorpsChainOf and AI_Influence.SaSuperior and AI_Influence.CorpsChainOf(st, token)) then return nil end
    local sup = AI_Influence.SaSuperior({ tok = token, id = p.cmdid, name = p.cmdr }, st, AI_Influence._rankRegistry, AI_Influence._corpsOfficersAll, nil)
    if not sup then return nil end
    if sup.player then
        p.upseed, p.up, p.upship = "", nil, nil
        log("CHAIN " .. tostring(p.cmdr) .. " reports to the Commander (the top of his chain)")
        return "player"
    end
    if tostring(sup.seed or "") == "" then return nil end
    p.upseed, p.up, p.upship = tostring(sup.seed), (rankWords(sup.rank) .. " " .. tostring(sup.name or "")):gsub("^%s+", ""), sup.ship
    log("CHAIN " .. tostring(p.cmdr) .. " reports to " .. tostring(p.up) .. " (the corps chain)")
    return "chain"
end

-- CODEX order-end reports reuse the communications-aware routing/window owner.
-- Do not teach a superior out of range, or guess his ship when his census is absent.
local function orderReportSuperior(seed)
    local A = AI_Influence
    for _, o in ipairs(A._corpsOfficersAll or {}) do
        if tostring(o.seed or "") == seed then
            if A.CorpsOutsideNavy and A.CorpsOutsideNavy(o) then return nil end
            local tok = o.token or ("npc" .. seed:gsub("%-", "m"))
            local reg = (A._rankRegistry or {})[tok]
            local rank = type(reg) == "table" and reg.r or nil
            if A.RankPostKey then rank = A.RankPostKey(tok, rank) end
            return { tok = tok, seed = seed, name = o.name, id = o.id, ship = o.ship, sec = o.sector, rank = rank }
        end
    end
end

-- #906 S2: newest facts per commander/kind, before any context/recall I/O.
local function deferReport(key,params,evidence)
    local A=AI_Influence
    A._reportDue=A._reportDue or {}
    A._reportDue[key]={params=params,evidence=evidence,at=(GetCurTime and GetCurTime()) or 0}
    if A.HealthNote then A.HealthNote("military","reports","budget held") end
end
function AI_Influence.ReportBudgetPoll()
    local A=AI_Influence
    local rt=(GetCurRealTime and GetCurRealTime()) or 0
    if rt<(A._reportRetryAt or 0) then return end
    A._reportRetryAt=rt+30
    local now=(GetCurTime and GetCurTime()) or 0
    local due=A._reportDue or {};A._reportDue={}
    for key,p in pairs(due) do
        if now-p.at>600 then log("report lapsed for "..key.." - the moment passed; he made no report")
        else
            A.OfficerReport(p.params,nil,p.evidence)
            if A._reportDue[key] then A._reportDue[key].at=p.at end
        end
    end
end
-- CODEX DEC122: precedence comes from the observed event, never the report's prose.
-- Routine ends and scheduled updates use the current Logbook/messages policy even in call mode.
local function reportNeedsAttention(p,evidence)
    if p.kind == "loss" or p.kind == "contact" or p.kind == "conflict" or p.kind == "withdraw" or p.kind == "fight" then return true end
    if evidence and evidence.attention == true then return true end
    if p.kind == "order" and p.endkind == "REPLACED" and p.endcause == "chain_retask" then return false end -- CODEX native327: actual accepted retask, after failure evidence.
    if p.kind == "order" then return p.endkind ~= "FINISHED" and p.endkind ~= "COMPLETED" end
    return false -- a dispatch-window identifier or incomplete coverage is not an observed failure.
end
local conflictAddresses = { commander=true, captain=true, admiral=true, commodore=true, sir=true, ["ma'am"]=true }
local conflictQuestions = {
    ["may i lift it?"]=true, ["may i replace it?"]=true, ["may i change those orders?"]=true,
    ["may i replace those orders?"]=true, ["how should i proceed?"]=true,
    ["what would you have me do?"]=true, ["please clarify how i should proceed."]=true,
}

local function conflictDetail(detail)
    return tostring(detail or ""):gsub("%s+", " "):match("^%s*(.-)%s*$")
end

-- Offer the officer a first-person rendering of a grouped native fact. The names
-- and cause stay bound to the observed batch. Multi-cause batches convert each native sentence.
local function conflictSpokenSentence(sent)
    local names = sent:match("^The current orders for ([^%.]+) still need confirmation%.$")
    if names then
        return "I need to confirm the current orders for " .. names .. " before changing them."
    end
    names = sent:match("^The immediate work aboard ([^%.]+) has to finish first%.$")
    if names then
        local plural = names:find(" and ", 1, true) ~= nil or names:find(",", 1, true) ~= nil
        return "I have to let " .. names .. " finish " .. (plural and "their" or "its") .. " immediate work first.",
               "I have to let " .. names .. " finish " .. (plural and "its" or "their") .. " immediate work first."
    end
    names = sent:match("^Your (standing instructions for [^%.]+) still apply%.$")
        or sent:match("^Your (direct orders for [^%.]+) still apply%.$")
    if names then return "I kept your " .. names .. " in place." end
    names = sent:match("^The earlier task for ([^%.]+) has changed%.$")
    if names then return "The earlier task for " .. names .. " has changed." end
    if sent == "The current orders still apply." then return "The current orders remain in place." end
end

local function conflictSentences(detail)
    local out = {}
    for sent in tostring(detail or ""):gmatch("[^%.]+%.") do
        local s = sent:match("^%s*(.-)%s*$")
        if s ~= "" then out[#out + 1] = s end
    end
    return out
end

local function conflictSpoken(detail)
    local sents = conflictSentences(detail)
    if #sents == 0 then return nil end
    local spoken = {}
    for _, s in ipairs(sents) do
        local sp = conflictSpokenSentence(s)
        if not sp then return nil end
        spoken[#spoken + 1] = sp
    end
    return table.concat(spoken, " ")
end

local function conflictVoice(reply, detail)
    if detail == "" then return false end
    local body = conflictDetail(reply):lower()
    local address, rest = body:match("^([%a']+)[,:]%s+(.+)$")
    if conflictAddresses[address] then body = rest end
    local sents = conflictSentences(detail)
    local pos = 1
    local matchedBySentence = #sents > 0
    for _, s in ipairs(sents) do
        local sub = body:sub(pos):match("^%s*(.*)$")
        pos = #body - #sub + 1
        local lit = s:lower()
        local sp1, sp2 = conflictSpokenSentence(s)
        sp1 = sp1 and sp1:lower() or nil
        sp2 = sp2 and sp2:lower() or nil
        if sub:sub(1, #lit) == lit then
            pos = pos + #lit
        elseif sp1 and sub:sub(1, #sp1) == sp1 then
            pos = pos + #sp1
        elseif sp2 and sub:sub(1, #sp2) == sp2 then
            pos = pos + #sp2
        else
            matchedBySentence = false
            break
        end
    end
    local clarification
    if matchedBySentence then
        clarification = body:sub(pos):match("^%s*(.-)%s*$")
    else
        local fact = detail:lower()
        local spoken = conflictSpoken(detail)
        if spoken and body:sub(1, #spoken) == spoken:lower() then
            fact = spoken:lower()
        elseif body:sub(1, #fact) ~= fact then
            local name, cause = detail:match("^(.-) %u%u%u%-%d%d%d: (.+)$")
            if not name or cause ~= "The commander gave this ship a standing instruction. It remains in force until changed. No replacement order was issued." then
                return false
            end
            fact = name:lower() .. " remains under your standing instruction."
            if body:sub(1, #fact) ~= fact then return false end
        end
        clarification = body:sub(#fact + 1):match("^%s*(.-)%s*$")
    end
    return conflictQuestions[clarification] == true
end

function AI_Influence.OfficerReport(params,parentTicket,frozenEvidence)
    local p = parse(params)
    local orderReport = p.kind == "order" or p.kind == "taskrep"
    local conflict = p.kind == "conflict"
    local blocker = conflict and conflictDetail(p.detail)
    local names = orderReport and reportShipNames(p) or nil
    local facts, reportLimits = factLines(p, names)
    if not facts then log("unknown kind [" .. tostring(p.kind) .. "] - ignored") return end
    -- CODEX native355: keep the event-time order separate from both ended queues and later model delivery.
    if p.kind == "order" or p.kind == "taskrep" then
        if p.cmdrorder and p.cmdrorder ~= "" then
            -- The field is an unambiguous order ID; reuse the existing exact vocabulary, not a new dictionary.
            local duty = AI_Influence.ORDER_WORDS and AI_Influence.ORDER_WORDS[p.cmdrorder]
            if duty then facts = facts .. " Your own ship's duty when this report began: " .. duty .. "."
            else reportLimits = (reportLimits or "") .. " Your ship's duty was not described in ordinary terms; do not guess its activity." end
        else
            reportLimits = (reportLimits or "") .. " Your own ship's current order was not supplied; do not guess its activity."
        end
        reportLimits = (reportLimits or "") .. " A ship-duty observation describes when this report began, not a later reading at delivery."
    end
    local seed = tostring(p.cmdrseed or "")
    if seed == "" then log("no officer seed for " .. tostring(p.cmdid) .. " - cannot report") return end
    -- CODEX: snapshot real native failure evidence before async recall/model work; a held item owns its snapshot.
    local evidence = type(frozenEvidence) == "table" and frozenEvidence.source == tostring(params)
        and type(frozenEvidence.text) == "string" and frozenEvidence or nil
    if not evidence and AI_Influence.OrderFailureReportFacts then
        local read, text, attention = pcall(AI_Influence.OrderFailureReportFacts, p)
        if read and type(text) == "string" and text ~= "" then evidence = { source = tostring(params), text = text, attention = attention == true } end
    end
    local routineCompletion = p.kind == "order" and (p.endkind == "FINISHED" or p.endkind == "COMPLETED")
        and not (evidence and evidence.attention == true)
    local replyPending = orderReport and isReplyPending(p)
    -- Keep the frozen lookup for audit and retries. Its negative diagnostics are not a task result.
    local failureEvidence = not routineCompletion and evidence and evidence.text or ""
    if names then
        failureEvidence = namedReportText(failureEvidence, names, true)
    else
        facts, failureEvidence = facts .. failureEvidence, ""
    end
    local token = "npc" .. string.gsub(seed, "%-", "m")
    if AI_Influence.ReportChainUp then pcall(AI_Influence.ReportChainUp, p, token) end   -- REPORTS R2
    -- Never race the open conversation's card (#228c): if the player is talking to this officer right
    -- now, the report goes into that conversation instead of the comms channel.
    local tm = rawget(_G, "X4_Terminal_Menu")
    local live = tm and tm.active and tm.currentContext
        and (tostring(tm.currentContext.npc_seed or tm.currentContext.seed or "") == seed)
    local upseed=tostring(p.upseed or "")
    local toUp=upseed~="" and upseed~="nil"
    if live and not toUp and p.kind == "order" and p.endkind == "REPLACED" and p.endcause == "chain_retask"
        and not replyPending and not (evidence and evidence.attention == true) then
        log("superseded order report withheld during active conversation: " .. tostring(p.orderkey or p.cmdid or ""))
        return
    end
    if routineCompletion and not replyPending and not toUp and AI_Influence.SaQueueOrderResult and p.orderkey and p.detail then
        local detail, unknown = orderReportDetail(p, names)
        if not unknown and detail ~= "" and AI_Influence.SaQueueOrderResult(token, p.orderkey, detail, p.cmdid) then
            log("routine order result kept for SITREP: " .. p.orderkey)
            return
        end
    end
    -- CODEX: one unanswered conflict hail is still the same owed report, not another model request.
    if p.kind == "conflict" and AI_Influence.OfficerCallKnown
        and AI_Influence.OfficerCallKnown(seed,p.orderkey) then return end
    if p.kind == "conflict" and toUp and AI_Influence.SaConflictKnown
        and AI_Influence.SaConflictKnown(token,"conflict:"..tostring(p.orderkey or "")) then
        if AI_Influence.SaKeep and AI_Influence.SaKeep(true) and AddUITriggeredEvent then
            AddUITriggeredEvent("ai_influence","command_conflict_ack",{cmdid=tostring(p.cmdid or ""),seed=seed,key=p.orderkey})
        else deferReport(seed..":conflict:"..tostring(p.orderkey or ""),params,evidence) end
        return
    end
    local mandatory=p.kind=="sitrep" or p.kind=="phase" or p.kind=="complete" or p.kind=="order" or p.kind=="taskrep" or p.kind=="conflict"
    local dueKey=seed..":"..tostring(p.kind)..(p.kind=="conflict" and (":"..tostring(p.orderkey or "")) or "")
    if conflict and p.retried ~= "1" and AI_Influence._conflictInFlight and AI_Influence._conflictInFlight[dueKey] then
        return
    end
    local ticket=AI_Influence.LlmAllow and AI_Influence.LlmAllow("reports",{
        what=dueKey,max_tokens=320,owed=(mandatory and not toUp) and "O3" or nil,ticket=parentTicket}) or {}
    if ticket.held then deferReport(dueKey,params,evidence);return end
    if AI_Influence._reportDue then AI_Influence._reportDue[dueKey]=nil end
    if conflict then
        AI_Influence._conflictInFlight = AI_Influence._conflictInFlight or {}
        AI_Influence._conflictInFlight[dueKey] = true
    end
    -- The projected facts already contain these outcomes. Do not reinsert the raw audit wrapper into recall.
    local recallDetail = orderReport and failureEvidence or tostring(p.detail or "")
    AI_Influence.OfficerContext(seed, facts .. " " .. recallDetail, p.fleet, function(octx, card, r)
        local who = tostring(p.cmdr or "an officer")
        local civ = r and r.key == "civilian"
        local rankPrefix = (r and not civ and r.title and r.title ~= "") and (r.title .. " ") or ""
        -- #484 WHO HE REPORTS TO: one rank up. Another officer if his ship serves under one, else the player.
        local upseed = tostring(p.upseed or "")
        local toUp = upseed ~= "" and upseed ~= "nil"
        local boss = toUp and (tostring(p.up or "your commanding officer") .. ", aboard the " .. tostring(p.upship or "flagship"))
            or "the player"
        local shipNm = tostring((names and names[p.cmdid]) or p.cmdrship or "ship")
        local sys = civ
            and ("You are " .. who .. ", civilian pilot of the " .. shipNm .. ". You report to " .. boss .. (toUp and ", who reports to the player in turn." or "."))
            or ("You are " .. who .. (r and (", " .. r.title) or "") .. ", commanding the " .. shipNm .. ". You report to " .. boss .. ", your superior officer" .. (toUp and ", who reports to the player in turn." or "."))
        if AI_Influence.PostActionScope then sys = sys .. AI_Influence.PostActionScope("captain") end
        sys = sys .. " " .. octx
        -- #745 his confidence and morale (this event already counted), and what they mean for his conduct
        if not civ and AI_Influence.ConfOnReport then pcall(AI_Influence.ConfOnReport, p, token) end
        if not civ and AI_Influence.ConfBlockFor then sys = sys .. AI_Influence.ConfBlockFor(token, p.hull, nil, nil) end
        if p.plan and p.plan ~= "" then
            sys = sys .. " Your standing orders from the player: " .. tostring(p.plan):sub(1, 600) .. "."
        end
        sys = sys .. (toUp and (" Address " .. tostring(p.up or "your superior") .. " by rank.") or " Address the player as Commander.")
        -- #627 SPEC-626 V1: his ship's record - he may praise his crew for what they really did
        if AI_Influence.VetLineFor and p.vet and p.vet ~= "" then sys = sys .. AI_Influence.VetLineFor(p.vet, p.cmdrship) end
        -- (#488's recent-conversation block now comes from OfficerContext, with his RoleRAG memories.)
        -- #484 the SITREPs his own subordinate officers sent up to him, waiting to be consolidated.
        AI_Influence._subReports = AI_Influence._subReports or {}
        -- CODEX DEC122: these legacy buffers/rosters have no mission membership. Do not guess it or
        -- consume reports for other tasks; the existing SA window still owns chain consolidation.
        sys = sys .. " WHAT JUST HAPPENED (engine fact, not rumour): " .. facts
        sys = sys .. " REPORT SCOPE: only the assigned task or operation and the event above. Do not report the faction's"
            .. " or player's overall account, unrelated ships, mining or trade. Money belongs here only with an actual"
            .. " receipt attributing it to this task. Unknown strength, opposition, progress and outcomes stay unknown."
        if reportLimits then sys = sys .. " REPORT LIMITS (instructions, not dialogue): " .. reportLimits end
        if failureEvidence ~= "" then
            sys = sys .. " FAILURE EVIDENCE (for deciding what happened, not dialogue):" .. failureEvidence
                .. " Mention a relevant observed failure or needed clarification in your own words. Leave out the search process and audit wording."
        end
        if p.kind == "sitrep" or p.kind == "phase" or p.kind == "complete" then
            sys = sys .. " Report the task or phase, its evidenced progress, any known opposition and losses ON IT,"
                .. " blockers, and what you will do next or need. Do NOT reply SILENT - your superior expects it."
        elseif p.kind == "order" or p.kind == "taskrep" then
            sys = sys .. " Write a short TASKREP: which orders this concerns, what is known about their outcome and any known reason."
                .. " Include an uncertainty only when it affects your superior's next decision."
        end
        -- #529 a situation / phase / completion report is OWED: the SILENT option was offered right after "do NOT reply
        -- SILENT", the floor model took the last instruction, and a completed operation went unreported (live).
        local mandatory = (p.kind == "sitrep" or p.kind == "phase" or p.kind == "complete" or p.kind == "order" or p.kind == "taskrep" or p.kind == "conflict")
        if mandatory and p.retried == "1" then
            sys = sys .. " SILENT IS NOT AN OPTION FOR THIS REPORT - your superior is owed it. Write the report."
            if conflict then
                sys = sys .. " Reply ONLY with optional 'Commander, ' followed by the exact Blocker (or allowed wording) and one listed clarification question - no extra sentences."
            end
        end
        if p.referralretry == "1" then
            sys = sys .. " This report cannot send another message. Give your assessment or ask your superior directly."
        end
        local wantsSubject = not live and not toUp and reportSubjectsOn()
        sys = sys .. " You " .. (mandatory and "must" or "may") .. " report this to " .. (toUp and tostring(p.up or "your superior") or "the player")
            .. " on your own initiative" .. (civ and "." or ", as an officer reporting up the chain of command.")
            .. (mandatory and "" or (" Decide as " .. (civ and "a ship captain" or "an officer") .. " would: a loss is always reported; fire on your ships is"
            .. " worth a report if it threatens the mission; an idle ship is worth a report if you need orders"
            .. " or are re-tasking it. If it does not merit your superior's attention, reply with exactly SILENT."))
            .. (conflict
                and " Write ONLY the conflict line requested below - no status update on your own ship, no preamble, and no extra sentences."
                or (" Otherwise write ONE report (1-3 sentences, up to 6 for a situation report) in your own voice: what happened, what you are"
                .. " doing about it within your authority, and anything you need from your superior. State ONLY the"
                .. " facts above - never invent ships, numbers or causes."))
        if wantsSubject then
            sys = sys .. " If you report, begin with Subject: and the exact affected ship name, sector name,"
                .. " or affected ship name followed by ' at ' and sector name. Then put the report on the next line."
                .. " Keep the subject neutral and leave the outcome to the report."
        else
            sys = sys .. " Respond with only the message text."
        end
        if conflict then
            sys = sys .. " For this order conflict, keep the reported blocker unchanged. You may open with a form of address. "
                .. "Then repeat this exact blocker and choose one request for clarification: How should I proceed? May I change those orders? "
                .. "Or: Please clarify how I should proceed. Do not introduce another event or claim to have changed an order. Blocker: " .. blocker
            local spoken = conflictSpoken(blocker)
            if spoken then sys = sys .. " You may give the same facts in your own voice with this wording: " .. spoken end
        elseif routineCompletion then
            sys = sys .. (civ and " Speak in ordinary words. End after the observed result and any necessary next action."
                or " Speak as an officer in ordinary words. End after the observed result and any necessary next action.")
        else
            sys = sys .. (civ and " Speak in ordinary words." or " Speak as an officer in ordinary words.") .. " Do not read out internal status codes such as FINISHED, or"
                .. " technical verification caveats. Say which order ended and what you actually know; state missing observations"
                .. " plainly only when they matter. An ended patrol is not evidence of no contacts or an all-clear."
        end
        -- #906 S1 OWED (SPEC-906 2.3 O3): a situation / phase / completion report addressed to the player himself is what he is
        -- waiting on - front of the background queue, its own slot, never refused by the queue's cap; a report to an NPC superior
        -- is an ordinary "reports" call
        AI_Influence.SendDirect({ { role = "system", content = sys } }, { bg = true, max_tokens = 320, cat = "reports",
            owed = (mandatory and not toUp) and "O3" or nil,ticket=ticket }, function(ok, reply, _, err)
            if conflict and AI_Influence._conflictInFlight then AI_Influence._conflictInFlight[dueKey] = nil end
            -- #906 S1 refused (he was never asked): nothing reported, nothing remembered; the next trigger asks again
            if AI_Influence.LlmHeld and AI_Influence.LlmHeld(err) then deferReport(dueKey,params,evidence);log("report held for " .. who .. " (" .. tostring(err) .. ") - nothing sent") return end
            reply = (ok and reply) and tostring(reply):gsub("^%s+", ""):gsub("%s+$", "") or ""
            local sendFailed = reply == ""
            if sendFailed then
                log("send failed for " .. who)
                -- A recorded order result is still owed even when the provider has no report.
                if not orderReport and not conflict and p.referralretry ~= "1" then return end
            end
            local subject
            if wantsSubject then reply, subject = splitReportSubject(reply, p) end
            local dropped, nativeRecord = nil, false
            reply, dropped = AI_Influence.ReportScopeText(reply)
            if names then reply = orderReportVoice(reply, names) end
            if dropped > 0 then
                log("REPORT SCOPE " .. who .. ": withheld " .. tostring(dropped) .. " account-wide clause(s)")
            end
            -- Only this report is in transit. Its callback has no order that could contact another officer.
            local referral = not conflict and #AI_Influence.UnbackedClaims(reply, nil, nil, true, nil, true) > 0
            local missingCorrection = p.referralretry == "1" and (reply == "" or reply:upper():find("^SILENT"))
            if referral or missingCorrection then reply, subject = "", nil end
            if replyPending and reply ~= "" and not reply:upper():find("^SILENT") and courierPrematureReturnClaim(reply) then
                log("COURIER HAND-OVER premature-return claim rejected for " .. who .. ": " .. reply:sub(1, 140))
                if not sendFailed and p.retried ~= "1" then
                    reply = "SILENT"
                else
                    local detailText = orderReportDetail(p, names)
                    reply, nativeRecord, subject = "Fleet record: " .. detailText .. ".", true, nil
                end
            end
            if conflict and not conflictVoice(reply, blocker) then
                if not sendFailed and p.retried ~= "1" then
                    reply = "SILENT" -- the existing owed retry owns this attempt and its ticket.
                else
                    local observed = blocker ~= "" and blocker or "An instruction conflicts with the orders in force. The blocker was not specified."
                    reply, nativeRecord, subject = "Fleet record: " .. observed .. " Clarification is needed before proceeding.", true, nil
                end
            end
            if reply == "" and (sendFailed or dropped > 0 or wantsSubject or referral or missingCorrection) then
                if p.kind == "loss" or p.kind == "contact" then
                    -- Keep the original native loss/distress alert, explicitly as a record rather than an officer's words.
                    reply, nativeRecord = "Fleet record: " .. facts, true
                elseif replyPending and (sendFailed or p.retried == "1") then
                    local detailText = orderReportDetail(p, names)
                    reply, nativeRecord = "Fleet record: " .. detailText .. ".", true
                elseif mandatory and (sendFailed or p.retried == "1") then
                    -- Keep the actual event visible without inventing an officer's report.
                    local ended = ({ FINISHED = "The assigned order ran to its end.", COMPLETED = "The assigned order ran to its end.",
                        CANCELLED = "The assigned order was cancelled.", REPLACED = "The assigned order was replaced." })[p.endkind]
                    local record = (p.kind == "order") and (ended or "The assigned order's outcome is unknown.")
                        or ((p.kind == "taskrep") and "The queued orders have ended." or facts)
                    reply, nativeRecord = "Fleet record: " .. record .. " No detailed task report came back.", true
                else reply = "SILENT" end -- existing bounded owed retry; no made-up task result.
            end
            if reply:upper():find("^SILENT") and mandatory and p.retried ~= "1" then
                -- #529 owed reports get ONE retry, the prohibition stated plainly. The flag rides at the FRONT of the
                -- params: `plan=` takes the rest of the line, so anything appended after it would vanish into the plan.
                log((conflict and "Ungrounded" or "SILENT on a mandatory") .. " " .. tostring(p.kind) .. " report from " .. who .. " - retrying once")
                local retryParams = "retried=1|" .. (referral and "referralretry=1|" or "") .. tostring(params)
                AI_Influence.OfficerReport(retryParams,ticket,
                    evidence and { source = retryParams, text = evidence.text, attention = evidence.attention } or nil)
                return
            end
            if reply:upper():find("^SILENT") then
                if dropped > 0 then log("report withheld for " .. who .. " - no task details remained after the account-scope check")
                else log("SILENT - " .. who .. " chose not to report " .. tostring(p.kind) .. " on " .. tostring(p.sid)) end
                return
            end
            local hi = reportNeedsAttention(p,evidence)
            -- #880 review (F4): the card above was loaded BEFORE the LLM call; storing it now would write over whatever the
            -- conversation saved meanwhile. What the report adds is applied to a FRESH load at store time, serialized per officer
            -- (MemLand queues it behind the open conversation when he is the one being talked to).
            local function land(tok, fn)
                if AI_Influence.MemLand then AI_Influence.MemLand(tok, fn)
                elseif AI_Influence.WithCard then AI_Influence.WithCard(tok, fn) end
            end
            local function conflictAccepted()
                -- Admission only. The existing communications owner still decides range/hold/delivery.
                if p.kind ~= "conflict" or not AddUITriggeredEvent or tostring(p.orderkey or "") == "" then return end
                AddUITriggeredEvent("ai_influence", "command_conflict_ack", {cmdid=tostring(p.cmdid or ""),seed=seed,key=p.orderkey})
            end
            if toUp and (p.kind == "order" or p.kind == "taskrep" or p.kind == "conflict") then
                local sup = orderReportSuperior(upseed)
                if not sup or not AI_Influence.SaRoute then
                    deferReport(dueKey, params, evidence)
                    log("order report held - superior's current ship is not known; no knowledge passed")
                    return
                end
                local from = { tok = token, seed = seed, name = who, id = tostring(p.cmdid or ""),
                    ship = p.cmdrship, sec = p.sector, rank = r and r.key }
                local reportKey = (p.orderkey and p.orderkey ~= "") and p.orderkey or tostring(p.detail or "")
                local okRoute, state = pcall(AI_Influence.SaRoute, { from = from, sup = sup, kind = p.kind, key = p.kind .. ":" .. reportKey,
                    title = AI_Influence.ReportTitle(p.kind) .. (nativeRecord and "Fleet record" or who),
                    body = reply, fields = AI_Influence.ReportFields(p) })
                if not okRoute then deferReport(dueKey, params, evidence); log("order report routing failed; report remains owed") return end
                if p.kind == "conflict" then
                    if not AI_Influence.SaKeep or not AI_Influence.SaKeep(true) then deferReport(dueKey,params,evidence); return end
                    conflictAccepted()
                end
                log("ORDER REPORT " .. who .. " -> " .. tostring(p.up) .. " " .. tostring(state))
                return
            end
            if toUp then
                -- #484 ONE RANK UP: held for the superior officer, who folds it into his own SITREP. Only the top
                -- officer of an operation ever calls the player. (In memory: a UI reload drops held reports.)
                AI_Influence._subReports[upseed] = AI_Influence._subReports[upseed] or {}
                local q = AI_Influence._subReports[upseed]
                q[#q + 1] = { who = nativeRecord and "Fleet record" or (rankPrefix .. who), text = reply,
                              key = "or" .. tostring(p.cmdid or seed) .. "_" .. tostring(p.kind),   -- REPORTS R3: his facts, for the consolidation
                              sa = AI_Influence.ReportFields and AI_Influence.ReportFields(p) or nil,
                              unit = AI_Influence.ReportUnitOf and AI_Influence.ReportUnitOf(token) or nil }   -- REPORTS R3b
                -- REPORTS R3: his superior's window opens, so the consolidated SITREP climbs even if the superior has nothing of his own
                if AI_Influence.SaOpenWindow then pcall(AI_Influence.SaOpenWindow, upseed, p) end
                while #q > 6 do table.remove(q, 1) end
                land(token, function(c)
                    if nativeRecord then
                        if AI_Influence.AddCardFact then AI_Influence.AddCardFact(c, reply:sub(1, 240), "game_observed", 6, "report") end
                        return
                    end
                    c.turns = c.turns or {}
                    c.turns[#c.turns + 1] = { role = "assistant", text = "[to " .. tostring(p.up) .. "] " .. reply }
                    AI_Influence.TrimTurns(c, token, 8)   -- #880 trimmed turns go to the archive
                    if AI_Influence.AddCardFact then
                        AI_Influence.AddCardFact(c, "I reported to " .. tostring(p.up) .. ": " .. reply:sub(1, 240), "npc_claim", 6, "report")
                    end
                end)
                -- #492 THE SUPERIOR NOW KNOWS IT. Ken: "if they find something out, their sit rep will include the
                -- things they learned, and now the other NPC knows that stuff." The held copy above is for his
                -- next consolidation; this is his LEDGER - a memory RoleRAG retrieves wherever it is relevant, a
                -- week later, after a reload. npc_claim: he knows what he was TOLD, not what the engine verified.
                local upToken = "npc" .. string.gsub(upseed, "%-", "m")
                land(upToken, function(upCard)
                    if AI_Influence.AddCardFact then
                        -- The superior received a record; he did not personally witness the ship's loss/contact.
                        local prefix = nativeRecord and ("Record received from " .. who .. ": ")
                            or (rankPrefix .. who .. " reported: ")
                        AI_Influence.AddCardFact(upCard, prefix .. reply:sub(1, 240), "npc_claim", 8, "report")
                    end
                    log("KNOWLEDGE passed up: " .. tostring(p.up) .. " now knows " .. who .. "'s report")
                end)
                log("ROUTED UP: " .. who .. " -> " .. tostring(p.up) .. " kind=" .. tostring(p.kind) .. " len=" .. tostring(#reply))
                return
            end
            local voicedTitle = subject and dropped == 0 and reportSubjectsOn() and (AI_Influence.ReportTitle(p.kind) .. subject) or nil
            log("REPORT TEXT " .. who .. ": " .. reply:sub(1, 400))
            -- #492 he remembers what he reported to the player, as knowledge (recallable), not only as a chat turn - and the turn;
            -- both land on a fresh load (#880 F4)
            local function remember(c)
                if AI_Influence.AddCardFact then
                    AI_Influence.AddCardFact(c, (nativeRecord and "" or "I reported to the player: ") .. reply:sub(1, 240),
                        nativeRecord and "game_observed" or "npc_claim", 6, "report")
                end
                if nativeRecord then return end -- no fabricated conversation turn from the unusable generated response.
                c.turns = c.turns or {}
                c.turns[#c.turns + 1] = { role = "assistant", text = reply }
                AI_Influence.TrimTurns(c, token, 8)   -- #880 trimmed turns go to the archive
            end
            if live and not nativeRecord then
                tm.history = tm.history or {}
                table.insert(tm.history, { role = "assistant", text = reply })
                -- #488 and remembered: a report spoken into an open window used to vanish with the window.
                land(token, remember)
                conflictAccepted()
                log("delivered into the open conversation from " .. who .. " kind=" .. tostring(p.kind))
            elseif nativeRecord or not AI_Influence.REPORT_BY_CALL or not hi then
                land(token, remember)
                if AddUITriggeredEvent then
                    pcall(function()
                        AddUITriggeredEvent("ai_influence", "comms_incoming", {
                            title = voicedTitle or (AI_Influence.ReportTitle(p.kind)
                                .. (nativeRecord and "Fleet record" or (rankPrefix .. who))),   -- REPORTS R1
                            body = reply, sender = nativeRecord and "Fleet record" or who, priority = hi and "high" or "low", cmdid = tostring(p.cmdid or ""),
                            prioritykey = p.kind == "conflict" and p.orderkey or nil,
                            priorityseed = seed, seed = not nativeRecord and seed or nil,
                        })
                    end)
                end
                log("MESSAGED the player: " .. who .. " kind=" .. tostring(p.kind) .. " ship=" .. tostring(p.sid))
            else
                -- He remembers having made the report, whether or not the player picks up.
                land(token, remember)
                -- CODEX F7: each original has its own id. Native admission owns it until receipt or inbox custody.
                local offered=AI_Influence.OfficerCallOffer and AI_Influence.OfficerCallOffer({seed=seed,
                    text=reply,who=who,post=(r and not civ and r.title) or "",urgent=hi,
                    title=voicedTitle or ("Report from "..rankPrefix..who),cmdid=tostring(p.cmdid or ""),
                    prioritykey=p.kind=="conflict" and p.orderkey or nil})
                if not offered and AddUITriggeredEvent then
                    -- A missing optional call owner uses the established message path, retaining the real author/range.
                    local submitted=pcall(AddUITriggeredEvent,"ai_influence","comms_incoming",{title=voicedTitle or ("Report from "..who),body=reply,sender=who,
                        priority=hi and "high" or "low",cmdid=tostring(p.cmdid or ""),
                        prioritykey=p.kind=="conflict" and p.orderkey or nil,priorityseed=seed,seed=seed})
                    log("call unavailable - message "..(submitted and "submitted" or "submission failed").." for "..who)
                end
                if offered then log("CALL QUEUED id="..offered.." - " .. who .. " kind=" .. tostring(p.kind)
                    .. " ship=" .. tostring(p.sid) .. " len=" .. tostring(#reply)) end
            end
        end)
    end, "reports", routineCompletion or conflict)
end

-- #495 TEMPERAMENT, ONE MAPPING. The NPC's minted traits (DndTraits: nerve, suspicion, greed, duty, 0-10, once
-- per NPC) stated plainly, so even the floor model plays them. `mode` picks the situation's phrasing:
-- "orders" (he has just been given orders) or "opsec" (he is asked about something classified). Whether a
-- secret actually comes out is still the dice's (DndTurnCheck: bribe / deceive / threaten); this is HOW he
-- resists or bends.
function AI_Influence.Temperament(card, mode)
    local t = (card and type(card.dnd) == "table") and card.dnd or {}
    local nerve, susp, greed, duty = tonumber(t.nerve) or 5, tonumber(t.suspicion) or 5, tonumber(t.greed) or 5, tonumber(t.duty) or 5
    local out = {}
    if mode == "opsec" then
        if duty >= 7 then out[#out + 1] = "you are dutiful - classified matters stay classified, and you say so" end
        if greed >= 7 and duty <= 4 then
            out[#out + 1] = "you look out for yourself - the right price could loosen your tongue, and you may hint at one"
        end
        if susp >= 7 then out[#out + 1] = "you are suspicious - you want to know why they are asking, and who sent them" end
        if nerve <= 3 then out[#out + 1] = "you are not brave - real pressure or a threat could make you give something up" end
        if nerve >= 8 then out[#out + 1] = "you are hard to frighten - threats only make you more guarded" end
    else
        if nerve <= 3 then out[#out + 1] = "you are cautious - your mind goes to what happens if it goes wrong" end
        if nerve >= 8 then out[#out + 1] = "you are bold - you want to know how far you may push" end
        if susp >= 7 then out[#out + 1] = "you are suspicious - you question how reliable the information is" end
        if greed >= 7 and duty <= 4 then
            out[#out + 1] = "you look out for yourself - you may ask what is in it for you, and you may keep a doubt"
                .. " to yourself if voicing it does not serve you"
        end
        if duty >= 8 then out[#out + 1] = "you are dutiful - you want your commander's intent exactly right" end
    end
    return out
end

-- #491 THE ORDERS GROUP: "...any questions?" Ken: an officer given orders should get the chance to ask, and
-- "the questions it's going to ask are based on its awareness and personality... someone who's smarter will
-- ask smarter questions... someone who's completely clueless won't ask any questions." HOW MANY is decided
-- here, from the engine (his combined skill, in stars) so the floor model cannot turn it into an
-- interrogation and a clueless officer genuinely asks nothing. WHAT he asks is his: shaped by his character,
-- by how many operations he has commanded (card.ops), and by his RoleRAG memories of this kind of task,
-- which the conversation prompt already retrieves for the player's words.
-- Returns the prompt block and whether he was allowed to ask (the caller then records his questions so the
-- player's next answer is filed onto the plan as a CLARIFICATION).
function AI_Influence.OrdersGroupBlock(ctx, card, text)
    local isOrder = AI_Influence.PlanFromOrderText and AI_Influence.PlanFromOrderText(text) ~= nil
    local asked = string.find(string.lower(tostring(text or "")), "any questions", 1, true) ~= nil
    if not (isOrder or asked) then return "", false end
    local stars = 2
    -- #493 FLOORED: a 0-100 skill becomes fractional stars (30 -> 1.5), and 1.5 matched none of the whole-
    -- number bands below, so it fell through to the TOP band - three questions for a 1.5-star officer.
    if AI_Influence.NormalizeSkill then stars = math.floor(tonumber(AI_Influence.NormalizeSkill(ctx and (ctx.skill or ctx.npc_skill))) or 2) end
    local k = (stars <= 1) and 0 or ((stars == 2) and 1 or ((stars == 3) and 2 or 3))
    if AI_Influence.ORDERS_ASK == 0 then k = 0 end   -- SETTINGS: questions after orders OFF
    local ops = tonumber(card and card.ops) or 0
    -- Ken: "skill and knowledge as well... their personality should factor into this." His minted traits
    -- (DndTraits, 0-10, once per NPC) become a TEMPERAMENT stated plainly, so even the floor model plays it.
    local temper = AI_Influence.Temperament(card, "orders")
    local s = "\n\nORDERS GROUP - you have just been given orders and your commander has asked: any questions? "
    if k == 0 then
        s = s .. "Nothing occurs to you to ask. Acknowledge the orders and say what you will do first. Ask NO questions."
    else
        s = s .. "You may ask UP TO " .. k .. " question(s), ONLY about real gaps that would stop you carrying"
            .. " these orders out well: an unclear task, a missing condition or timing, what to do if something"
            .. " specific goes wrong, who decides what. Never ask what the orders already answer. "
            .. ((ops > 0) and ("You have commanded " .. ops .. " operation(s) under the player before - use what you"
                    .. " remember about how these go wrong. ")
                or "This is your first operation under the player; you have no experience of how these go. ")
            .. "Draw your questions from what YOU know - your memories and intelligence above: anything you know"
            .. " that the orders contradict or leave out is exactly what to ask about. "
            .. ((#temper > 0) and ("Your temperament: " .. table.concat(temper, "; ") .. ". ") or "")
            .. "Let your own character shape what you ask and how you ask it. Put the questions at the END of"
            .. " your reply, numbered. Fewer good questions beat many weak ones, and none is right if the orders"
            .. " are clear."
    end
    log("ORDERS GROUP stars=" .. tostring(stars) .. " questions<=" .. k .. " ops=" .. ops
        .. " temper=" .. ((#temper > 0) and table.concat(temper, " / "):sub(1, 120) or "even"))
    return s, (k > 0)
end

-- #497 MANDATE OUTCOMES BECOME KNOWLEDGE (the Bannerlord v6 pipeline records an action's OUTCOME and feeds it
-- back; ours did not). Issued / revoked land in BOTH officers' ledgers as recallable `report` memories, so the
-- issuer knows what he passed down and the recipient knows what he was ordered - or that he was relieved.
function AI_Influence.MandateEvent(params)
    local p = parse(params)
    local function remember(seed, text)
        seed = tostring(seed or "")
        if seed == "" or seed == "nil" then return end
        local tok = "npc" .. string.gsub(seed, "%-", "m")
        -- Mission facts share the existing card lane, including an open conversation's copy.
        local lane = AI_Influence.MemLand or AI_Influence.WithCard or function(t, fn)
            AI_Influence.LoadCard(t, function(card)
                card = (type(card) == "table") and card or AI_Influence.NewCard()
                fn(card)
                AI_Influence.StoreCard(t, card)
            end)
        end
        lane(tok, function(card)
            if AI_Influence.AddCardFact then AI_Influence.AddCardFact(card, text:sub(1, 300), "game_observed", 8, "report") end
        end)
    end
    local txt = tostring(p.text or "")
    if p.kind == "issued" then
        remember(p.byseed, "I passed an operation order to " .. tostring(p.to) .. ": " .. txt)
        -- CLAUDE (Codex paused) 591 RANK-STYLE-1 part 2: a mission handed down went THROUGH the officer who issued it (aic_bypass.lua)
        if AI_Influence.BypassPassed then pcall(AI_Influence.BypassPassed, p.byseed, txt, p.to) end
        remember(p.toseed, "I received an operation order from " .. tostring(p.by) .. ", my superior: " .. txt)
    elseif p.kind == "revoked" then
        -- Native163: a stopped mission was called "never executed". Keep the observed
        -- pre-retask duty; NOT achieved says nothing about whether earlier work ran.
        local detail = ""
        if txt ~= "" and txt ~= "relieved of the mission" then
            -- Reuse the native-duty vocabulary without exposing an unknown script id.
            detail = txt:gsub("Before that order my ship was on ([%w_]+)%.", function(id)
                local s = AI_Influence.InWorld and AI_Influence.InWorld("now on " .. id)
                local duty = s and s:match("^now on (.+)$")
                if not duty or duty == id then duty = "another duty" end
                return "Before that order my ship was on " .. duty .. "."
            end)
            detail = " Record: " .. ((AI_Influence.InWorld and AI_Influence.InWorld(detail)) or detail)
        end
        remember(p.toseed, tostring(p.by) .. " relieved me of my mission." .. detail)
        remember(p.byseed, "I relieved " .. tostring(p.to) .. " of his mission.")
    end
    log("MANDATE " .. tostring(p.kind) .. " " .. tostring(p.by) .. " -> " .. tostring(p.to))
end

-- #506 ORDER OUTCOMES AS KNOWLEDGE. Only what did NOT happen is written: an accepted order is visible in the
-- world, a refused one exists nowhere but here. One memory per order set, in the issuing officer's ledger.
function AI_Influence.OrderOutcome(params)
    local p = parse(params)
    local function isWithheldSkip(step)
        if AI_Influence.ReceiptWithheldStep then return AI_Influence.ReceiptWithheldStep(step) end
        local status, reason = tostring(step or ""):match("^%s*[^:]+:%s*([%u_]+)%f[%W]%s*%-?%s*(.*)$")
        if status ~= "SKIPPED" then return false end
        local low = tostring(reason or ""):lower()
        if low:find("already has a mission from ", 1, true)
            or low:find("that mission remains in force", 1, true)
            or low:find("must finish its immediate safety", 1, true) then
            return false
        end
        for _, pat in ipairs({ "standing instruction", "orders in force cannot be confirmed",
            "direct orders in force take precedence", "does not authorize replacing these direct orders",
            "carrying out your reconnaissance order", "earlier direct task has changed",
            "contains ships with protected orders", "includes ships with protected orders",
            "clarification is needed" }) do
            if low:find(pat, 1, true) then return true end
        end
        return false
    end
    local bad, withheld = {}, {}
    for step in string.gmatch(tostring(p.lines or ""), "([^;]+)") do
        -- CODEX live177: the receipt status decides, never a word in an officer's name/reason (ReceiptBad grammar).
        local status = step:match("^%s*[^:]+:%s*([%u_]+)%f[%W]")
        if status == "REFUSED" or status == "FAILED" then
            bad[#bad + 1] = step:gsub("^%s+", ""):gsub("AIC ", ""):sub(1, 140)
        elseif status == "SKIPPED" and isWithheldSkip(step) then
            withheld[#withheld + 1] = step:gsub("^%s+", ""):gsub("AIC ", ""):sub(1, 140)
        end
    end
    if AI_Influence.TrackerRecordOutcome then pcall(AI_Influence.TrackerRecordOutcome, p) end   -- #508 order flow
    if AI_Influence.KnowFromOrder then pcall(AI_Influence.KnowFromOrder, p) end   -- #714 an accepted order is need-to-know
    if AI_Influence.ReceiptArrived then pcall(AI_Influence.ReceiptArrived, p) end   -- #641 a held reply waits for this
    log("OUTCOME " .. tostring(p.cmdid) .. (p.auto == "1" and " (own initiative)" or " (player order)")
        .. " - " .. #bad .. " step(s) refused or failed"
        .. (#withheld > 0 and (", " .. #withheld .. " withheld") or ""))
    local seed = tostring(p.seed or "")
    if (#bad == 0 and #withheld == 0) or seed == "" or seed == "nil" then return end
    local tok = "npc" .. string.gsub(seed, "%-", "m")
    -- #884 m10 his card has other writers in this same frame (KnowMint's ledger above; a late receipt settling his shown
    -- reply, aic_receipt.lua): two raw load/store pairs read the same card and the last store undoes the other. The
    -- per-card lane (WithCard) runs them one after another.
    local lane = AI_Influence.WithCard or function(t, fn)
        AI_Influence.LoadCard(t, function(card)
            card = (type(card) == "table") and card or AI_Influence.NewCard()
            fn(card)
            AI_Influence.StoreCard(t, card)
        end)
    end
    lane(tok, function(card)
        if AI_Influence.AddCardFact then
            if #bad > 0 then
                -- #839 a memory, not a receipt: "Orders of mine that could not be carried out: the attack on VFK-775 (no enemies ...)"
                local said = {}
                for _, b in ipairs(bad) do said[#said + 1] = (AI_Influence.MemStep and AI_Influence.MemStep(b)) or b end
                AI_Influence.AddCardFact(card, ("Orders of mine that could not be carried out: " .. table.concat(said, "; ") .. "."):sub(1, 300),
                    "game_observed", 7, "report")
            end
            if #withheld > 0 then
                local heldSaid = {}
                for _, h in ipairs(withheld) do heldSaid[#heldSaid + 1] = (AI_Influence.MemStep and AI_Influence.MemStep(h)) or h end
                AI_Influence.AddCardFact(card, ("Orders of mine withheld pending existing orders: " .. table.concat(heldSaid, "; ") .. "."):sub(1, 300),
                    "game_observed", 7, "report")
            end
        end
    end)
end

-- #530 a governorship is something the manager KNOWS he holds (and knows he lost)
function AI_Influence.GovEvent(params)
    local p = parse(params)
    local seed = tostring(p.seed or "")
    if seed == "" or seed == "nil" then return end
    local tok = "npc" .. string.gsub(seed, "%-", "m")
    local fact = (p.kind == "appointed")
        and ("The player appointed me governor of " .. tostring(p.sectors or "my sector") .. ", seated at " .. tostring(p.station or "my station")
             .. ". My mandate, in the player's words: " .. tostring(p.text or ""))
        or (p.kind == "granted") and ("The player placed these ships under my command as governor: " .. tostring(p.text or ""))
        or (p.kind == "revoked") and ("The player took these ships back from my command: " .. tostring(p.text or ""))
        or ("The player dismissed me as governor of " .. tostring(p.station or "my station") .. ".")
    AI_Influence.LoadCard(tok, function(card)
        card = (type(card) == "table") and card or AI_Influence.NewCard()
        if AI_Influence.AddCardFact then AI_Influence.AddCardFact(card, fact:sub(1, 300), "game_observed", 9, "report") end
        AI_Influence.StoreCard(tok, card)
    end)
    log("GOVERNOR " .. tostring(p.kind) .. " " .. tostring(p.who) .. " - written to his ledger")
end

if RegisterEvent then
    RegisterEvent("AIChat.poll",function() AI_Influence.ReportBudgetPoll() end)
    RegisterEvent("AIChat.gov_event", function(_, params) AI_Influence.GovEvent(params) end)
    RegisterEvent("AIChat.order_outcome", function(_, params) AI_Influence.OrderOutcome(params) end)
    RegisterEvent("AIChat.mandate_event", function(_, params) AI_Influence.MandateEvent(params) end)
    RegisterEvent("AIChat.officer_report", function(_, params) AI_Influence.OfficerReport(params) end)
end
log("aic_reports.lua loaded")
