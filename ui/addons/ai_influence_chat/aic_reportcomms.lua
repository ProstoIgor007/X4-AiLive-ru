-- aic_reportcomms.lua - HOW DOES WORD GET THROUGH? (#826b, GH #53, SPEC-739)
--
-- Ken 2026-10-25: "officer reports can't reach their destination without comms - an officer stuck in space that is supposed to
-- report to their superior should reason about where they are, and entire battles are won and lost on comms."
-- A report from a ship out of the commander's comms range is HELD with it (md ai_influence_galaxynews CommsIncoming, #826). The
-- officer then decides, as himself, how the word gets through: HOLD it until he is back in range, send a COURIER (one of the free
-- pilots in his sector - he picks, and that pilot will know what it says), or come in PERSON (his own ship leaves its post). The
-- code gives him the facts and checks his choice; it never decides for him. No answer -> the floor (#826): urgent goes by courier.
local A = AI_Influence
if not A then return end
local function log(m) if DebugError then DebugError("[AICHAT][REPORTCOMMS] " .. tostring(m)) end end

-- pure: the MD wire -> the held report and the couriers he could send
function A.HeldParse(param)
    local t = {}
    for pair in tostring(param or ""):gmatch("([^|]+)") do
        local eq = pair:find("=", 1, true)
        if eq then t[pair:sub(1, eq - 1)] = pair:sub(eq + 1) end
    end
    t.cands = {}
    for rec in tostring(t.cands_raw or t.c or ""):gmatch("([^%^]+)") do
        local id, ship, pilot = rec:match("^([^~]*)~([^~]*)~(.*)$")
        if id and id ~= "" then t.cands[#t.cands + 1] = { id = id, ship = ship, pilot = pilot } end
    end
    t.high = tostring(t.high) == "1"
    t.noReturn = tostring(t.nr) == "1"
    return t
end

-- pure: the decision prompt - facts only; he chooses
function A.HeldPrompt(h)
    local c = {}
    for _, x in ipairs(h.cands) do c[#c + 1] = x.id .. " " .. x.ship .. " (pilot " .. x.pilot .. ")" end
    return "You are " .. tostring(h.officer) .. ", commanding the " .. tostring(h.ship) .. ", in " .. tostring(h.sector) .. ". You must get a"
        .. " report to your commander, who is in " .. tostring(h.psector) .. " - OUT OF COMMS RANGE: no signal reaches him from here."
        .. "\nTHE REPORT" .. (h.high and " (URGENT)" or "") .. ": " .. tostring(h.title) .. " - " .. tostring(h.body)
        .. "\nHOSTILES IN YOUR SECTOR: " .. tostring(h.hostn or "0")
        .. "\nFREE PILOTS HERE YOU COULD SEND AS A COURIER (each would know what the report says): " .. ((#c > 0) and table.concat(c, "; ") or "none")
        .. "\nDecide how the word gets through, as yourself:"
        .. "\n- \"hold\": keep it until your ship is back in comms range (it may be late, or never, if you are lost);"
        .. "\n- \"courier\": send one of the free pilots above to carry it to the commander (name its id);"
        .. (h.noReturn and "\nYour damaged ship stays at her post; the letter must wait or go by courier."
            or "\n- \"return\": take it yourself - your ship leaves its post and flies to the commander.")
        .. "\nReply ONLY with JSON: {\"choice\":\"" .. (h.noReturn and "hold|courier" or "hold|courier|return")
        .. "\",\"courier\":\"<id, only for courier>\",\"why\":\"<one short sentence>\"}"
end

-- pure: his answer, checked -> choice, courier id, why (never a courier he was not offered; nothing usable -> nil)
A.REPORTCOMMS_READ = {
    tag = "REPORTCOMMS",
    choices = { hold = true, courier = true, ["return"] = true },
    synonyms = { wait = "hold", keep = "hold", messenger = "courier", dispatch = "courier", send = "courier", personal = "return", person = "return", self = "return" },
}
function A.HeldRead(obj, h)
    if type(obj) ~= "table" then return nil end
    local ch = (A.NormalizeChoice and A.NormalizeChoice(obj.choice, A.REPORTCOMMS_READ.choices, A.REPORTCOMMS_READ.synonyms))
        or tostring(obj.choice or ""):lower()
    local why = A.CleanSayLine and A.CleanSayLine(obj.why, 200) or tostring(obj.why or "")
    if ch == "courier" then
        local want = tostring(obj.courier or ""):upper():match("%u%u%u%-%d%d%d")
        for _, x in ipairs(h.cands) do if x.id == want then return "courier", x.id, why end end
        if #h.cands == 1 then return "courier", h.cands[1].id, why end
        return nil
    elseif ch == "hold" or (ch == "return" and not h.noReturn) then
        return ch, "", why
    end
    return nil
end

local function deliverDecision(h, ch, cid, why, via)
    pcall(function() AddUITriggeredEvent("ai_influence", "report_decision", { key = h.key, choice = ch, courier = cid,
        why = tostring(why):gsub("|", "/"):sub(1, 200) }) end)
    log("DECISION " .. tostring(h.officer) .. (via and (" (" .. via .. ")") or "") .. ": "
        .. ch .. (cid ~= "" and (" " .. cid) or "") .. " - " .. tostring(why))
end

local function askLlm(h)
    if not A.SendDirect then return false end
    local ticket = A.LlmAllow and A.LlmAllow("reports", { what = h.key, max_tokens = 300 }) or {}
    if ticket.held then
        if A.HealthNote then A.HealthNote("military", "reportcomms", "budget held") end
        log("DECISION " .. tostring(h.key) .. " held - report stays held; the floor decides")
        return false
    end
    log("HELD " .. tostring(h.key) .. " - " .. tostring(h.officer) .. " weighs how to get word through (" .. #h.cands .. " courier(s) at hand)")
    A.SendDirect({ { role = "system", content = A.HeldPrompt(h) } }, { bg = true, max_tokens = 300, response_format = { type = "json_object" }, cat = "reports", ticket = ticket },
        function(ok, reply, _, err)
            -- #906 S1 refused (he never weighed it): no decision is sent; the report stays held and MD's floor decides in time
            if A.LlmHeld and A.LlmHeld(err) then log("DECISION " .. tostring(h.key) .. " - held (" .. tostring(err) .. "); the floor decides") return end
            local obj = ok and ((A.DecodeJsonLoose and A.DecodeJsonLoose(reply)) or (A.DecodeJsonObject and A.DecodeJsonObject(reply))) or nil
            local ch, cid, why = A.HeldRead(obj, h)
            if not ch then log("DECISION " .. tostring(h.key) .. " - no usable answer; the floor decides") return end
            deliverDecision(h, ch, cid, why)
        end)
    return true
end

function A.ReportCommsHandle(param)
    local h = A.HeldParse(param)
    if not h.key then return false end
    if A.JevReportCommsActive and A.JevReportCommsActive() and A.JevReportComms then
        local sent = A.JevReportComms(h, function(jOk, jCh, jCid, jWhy)
            if jOk and jCh then
                return deliverDecision(h, jCh, jCid or "", jWhy or "jev decision", "jev")
            end
            if tostring(jWhy or ""):find("^held:") then
                if A.HealthNote then A.HealthNote("military", "reportcomms", "budget held") end
                log("DECISION " .. tostring(h.key) .. " held (" .. tostring(jWhy) .. ") - report stays held; the floor decides")
                return
            end
            log("DECISION " .. tostring(h.key) .. " Jev abstained/failed (" .. tostring(jWhy) .. ") - falling back to conversation model")
            askLlm(h)
        end)
        if sent == true then return true end
    end
    return askLlm(h)
end

if RegisterEvent then
    RegisterEvent("AIChat.report_held", function(_, param)
        A.ReportCommsHandle(param)
    end)
end
log("aic_reportcomms.lua loaded")
