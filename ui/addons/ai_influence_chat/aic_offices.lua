-- aic_offices.lua - read-only office warrants from generated clauses and existing rule owners.
-- Governor-only GB3. This projection grants no office, ship, money or order.
AI_Influence = AI_Influence or {}
local A = AI_Influence

local function copyList(rows)
    local out = {}
    for i, value in ipairs(rows or {}) do out[i] = value end
    return out
end

local function identity(text)
    local hash = 5381
    for i = 1, #text do hash = (hash * 33 + text:byte(i)) % 4294967296 end
    return string.format("%08x", hash)
end

local function governorClauses()
    local data = A.GOV
    local office = type(data) == "table" and type(data.offices) == "table" and data.offices.governor
    if type(office) ~= "table" or not data.build or data.build[office.since] ~= true
        or type(A.GOV_VERBS) ~= "table" then return nil end
    local cap = A.GOV_MAX_PER_REVIEW -- the actual configured rule; an unread limit stays unavailable
    if type(cap) ~= "number" or cap < 1 or cap % 1 ~= 0 or cap == math.huge then return nil end
    local verbs, labels = {}, {}
    for verb in pairs(A.GOV_VERBS) do
        if type(office.civilian_orders) ~= "table" or type(office.civilian_orders[verb]) ~= "string" then return nil end
        verbs[#verbs + 1] = verb
    end
    table.sort(verbs)
    for _, verb in ipairs(verbs) do labels[#labels + 1] = office.civilian_orders[verb] end
    local fields = { civilian_orders = #labels > 0 and table.concat(labels, ", ") or "no civilian task is enabled",
        e_govShips = tostring(cap) }
    local rows = {}
    for _, clause in ipairs(office.clauses or {}) do
        if data.build[clause.since] == true then
            if type(clause.t) ~= "string" or type(clause.id) ~= "string" or type(clause.th) ~= "string" then return nil end
            local missing = false
            local text = clause.t:gsub("{([%w_]+)}", function(key)
                if fields[key] == nil then missing = true end
                return fields[key]
            end)
            if missing then return nil end
            rows[#rows + 1] = { id = clause.id, n = clause.n, k = clause.k, text = text, t = text,
                th = clause.th, source = table.concat(clause.enforced_by or {}, "/"),
                enforced_by = copyList(clause.enforced_by) }
        end
    end
    if #rows == 0 then return nil end
    return rows, office, data.revision
end

local function dense(rows)
    if type(rows) ~= "table" then return false end
    local count = 0
    for key in pairs(rows) do
        if type(key) ~= "number" or key < 1 or key % 1 ~= 0 then return false end
        count = count + 1
    end
    return count == #rows
end

local function governorHolders()
    if type(A.GovernmentLine) ~= "function" then return nil end
    -- GovernmentLine already rejects a different play/save branch; never refresh or query the engine on draw.
    local ok, view = pcall(A.GovernmentLine, "player")
    if not ok or type(view) ~= "table" or type(view.available) ~= "table"
        or view.available.governors ~= true or view.available.sectors ~= true or not dense(view.sectors) then return nil end
    local rows, byToken = {}, {}
    for _, sector in ipairs(view.sectors) do
        if type(sector) ~= "table" or type(sector.id) ~= "string" or sector.id == ""
            or type(sector.name) ~= "string" or sector.name == "" or not dense(sector.governors) then return nil end
        for _, governor in ipairs(sector.governors) do
            if type(governor) ~= "table" or type(governor.token) ~= "string" or governor.token == ""
                or type(governor.name) ~= "string" or governor.name == "" then return nil end
            local row = byToken[governor.token]
            if not row then
                row = { token = governor.token, name = governor.name, sectors = {}, seen = {} }
                byToken[row.token], rows[#rows + 1] = row, row
            elseif row.name ~= governor.name then return nil end
            if not row.seen[sector.id] then
                row.seen[sector.id] = true
                row.sectors[#row.sectors + 1] = { id = sector.id, name = sector.name }
            end
        end
    end
    table.sort(rows, function(a, b) if a.name ~= b.name then return a.name < b.name end return a.token < b.token end)
    for _, row in ipairs(rows) do
        table.sort(row.sectors, function(a, b) if a.name ~= b.name then return a.name < b.name end return a.id < b.id end)
        row.seen = nil
    end
    return rows
end

function A.OfficeWarrant(key, realm)
    local result = { office = key, available = { office = false, holders = false } }
    if key ~= "governor" or (realm ~= nil and realm ~= "player") then return result end
    local clauses, office, revision = governorClauses()
    if not clauses then return result end
    result.available.office = true
    result.title, result.job, result.abbr, result.clauses = office.title, office.job, office.abbr, clauses
    result.holders = governorHolders()
    result.available.holders = result.holders ~= nil
    result.template_revision = revision
    local parts = { tostring(revision), result.available.holders and "known" or "unread" }
    for _, clause in ipairs(clauses) do parts[#parts + 1] = clause.id .. ":" .. clause.text end
    for _, holder in ipairs(result.holders or {}) do
        parts[#parts + 1] = holder.token .. ":" .. holder.name
        for _, sector in ipairs(holder.sectors) do parts[#parts + 1] = sector.id .. ":" .. sector.name end
    end
    result.revision = tostring(revision) .. ":" .. identity(table.concat(parts, "\n"))
    return result
end

function A.OfficeClauses(key, realm, audience)
    if audience ~= nil and audience ~= "screen" and audience ~= "prompt" then return {} end
    return A.OfficeWarrant(key, realm).clauses or {}
end

-- Only report an already-rejected Governor command; this never judges or executes an order.
local function currentGovernor(ctx)
    return type(ctx) == "table" and ctx.role == "manager" and tostring(ctx.real_facid or "") == "player"
        and tostring(ctx.gov or "") ~= "" and not ctx._gcNow and not ctx._ggNow
end

-- Until a real shipyard order is supported, a governor can report a shortage or request protection.
A.GOV_SHIPYARD_RECORD = "Shipyard record: No ship order was placed in response to this request."
-- Until GOV 6 station drone fitting is supported, a governor can only report station drone needs.
A.GOV_STATION_RECORD = "Station record: No drone order or fitting was placed in response to this request."
local function govBuilt(key)
    return type(A.GOV) == "table" and type(A.GOV.build) == "table" and A.GOV.build[key] == true
end
local hullWords = {ship=true, ships=true, warship=true, warships=true, vessel=true, vessels=true,
    frigate=true, frigates=true, fighter=true, fighters=true, corvette=true, corvettes=true, destroyer=true, destroyers=true}
local buildVerbs = {build=true, built=true, commission=true, commissioned=true, construct=true, constructed=true}
local objectEnds = {as=true, officer=true, pilot=true, captain=true, of=true, ["for"]=true, to=true, list=true, report=true}
local function requestsShipbuilding(text)
    for clause in tostring(text or ""):lower():gmatch("[^.,;!?\n]+") do
        local remaining = 0
        for word in clause:gmatch("[a-z]+") do
            if buildVerbs[word] then remaining = 6
            elseif remaining > 0 then
                if hullWords[word] then return true end
                remaining = objectEnds[word] and 0 or remaining - 1
            end
        end
    end
    return false
end

local purchaseObjectEnds = {at=true, from=true, ["for"]=true, to=true, with=true, ["in"]=true,
    on=true, by=true, about=true, through=true, named=true}
local function targetsWordBeforeEnds(object, targets, allowDigits)
    -- Read each direct item before its source or purpose. A list
    -- inside "components for destroyers and frigates" describes the parts.
    -- Treat commas as list separators so "repair supplies, cargo drones, and fuel cells" checks every item before "for".
    local head
    local normalized = tostring(object or ""):gsub(",", " and ")
    for word in normalized:gmatch(allowDigits and "%w+" or "%a+") do
        if purchaseObjectEnds[word] then break end
        if word == "and" or word == "or" then
            if targets[head] or (allowDigits and head and head:match("^%d+$")) then return true end
            head = nil
        else
            head = word
        end
    end
    return targets[head] == true or (allowDigits and head ~= nil and head:match("^%d+$") ~= nil)
end
local function placesOrderFor(action, targets, allowDigits)
    local object = action:match("^put in an order for (.+)") or action:match("^place an order for (.+)")
        or action:match("^placed an order for (.+)")
    if not object then
        local prep, rest = action:match("^put in an order (%a+) .- for (.+)")
        if not prep then prep, rest = action:match("^place an order (%a+) .- for (.+)") end
        if not prep then prep, rest = action:match("^placed an order (%a+) .- for (.+)") end
        if (prep == "with" or prep == "at" or prep == "from" or prep == "to") and rest then
            object = rest
        end
    end
    if not object then return false end
    return targetsWordBeforeEnds(object, targets, allowDigits)
end
local function placesHullOrder(action)
    return placesOrderFor(action, hullWords)
end

local droneWords = {drone=true, drones=true}
local droneEllipticalTargets = {
    drone=true, drones=true, them=true, those=true, these=true, some=true, more=true, additional=true, enough=true,
    fitting=true, delivery=true, deliveries=true, installation=true, restocking=true, restock=true,
    one=true, two=true, three=true, four=true, five=true, six=true, seven=true, eight=true, nine=true, ten=true,
    eleven=true, twelve=true, thirteen=true, fourteen=true, fifteen=true, sixteen=true, seventeen=true, eighteen=true, nineteen=true,
    twenty=true, thirty=true, forty=true, fifty=true, sixty=true, seventy=true, eighty=true, ninety=true, hundred=true,
}
local droneActVerbs = {
    arrange=true, arranged=true, arranging=true, fit=true, fitted=true, fitting=true,
    assign=true, assigned=true, assigning=true, order=true, ordered=true, ordering=true,
    dispatch=true, dispatched=true, dispatching=true, send=true, sent=true, sending=true,
    buy=true, bought=true, buying=true, purchase=true, purchased=true, purchasing=true,
    procure=true, procured=true, procuring=true, allocate=true, allocated=true, allocating=true,
    equip=true, equipped=true, equipping=true, supply=true, supplied=true, supplying=true,
    restock=true, restocked=true, restocking=true, schedule=true, scheduled=true, scheduling=true,
    deploy=true, deployed=true, deploying=true, commission=true, commissioned=true,
    initiate=true, initiated=true, begin=true, began=true, begun=true, start=true, started=true,
    queue=true, queued=true, authorize=true, authorized=true, authorised=true,
    transfer=true, transferred=true, deliver=true, delivered=true,
    ensure=true, ensured=true, ensuring=true, install=true, installed=true, installing=true,
}
local dronePassiveVerbs = {
    fitted=true, assigned=true, ordered=true, allocated=true, dispatched=true, delivered=true,
    equipped=true, supplied=true, restocked=true, scheduled=true, deployed=true,
    purchased=true, bought=true, procured=true, queued=true, sent=true, transferred=true, arranged=true,
}
local dronePrepVerbs = { arrange=true, arranged=true, arranging=true, ensure=true, ensured=true, ensuring=true,
    begin=true, began=true, begun=true, start=true, started=true, initiate=true, initiated=true, schedule=true, scheduled=true }
local function negatedClause(s)
    for _, pat in ipairs({ "cannot", "can't", "could not", "couldn't", "will not", "won't",
        "do not", "don't", "did not", "didn't", "have not", "haven't", "has not", "hasn't",
        "never", "%f[%a]no%f[%A]", "%f[%a]none%f[%A]", "%f[%a]not%f[%A]" }) do
        if s:find(pat) then return true end
    end
    return false
end
local function droneActionMatches(action, allowElliptical)
    local targets = allowElliptical and droneEllipticalTargets or droneWords
    if placesOrderFor(action, targets, allowElliptical) then return true end
    local article, instruction = action:match("^recorded (%a+) order to (.+)")
    if (article == "the" or article == "an" or article == "your") and instruction
        and droneActionMatches(instruction, allowElliptical) then
        return true
    end
    local dirArt, dirRest = action:match("^logged (%a+) directive (.+)")
    if not dirArt then dirArt, dirRest = action:match("^recorded (%a+) directive (.+)") end
    if (dirArt == "the" or dirArt == "your" or dirArt == "a") and dirRest and dirRest:find("%f[%a]drones?%f[%A]") then
        return true
    end
    local verb, rest = action:match("^(%a+)%s+(.+)")
    if verb and rest and droneActVerbs[verb] then
        if dronePrepVerbs[verb] then
            local body = rest:gsub("^for ", ""):gsub("^to ", "")
            if targetsWordBeforeEnds(body, targets, allowElliptical)
                or (body:find("%f[%a]drones?%f[%A]") and (body:find("%f[%a]deliveries?%f[%A]")
                    or body:find("%f[%a]fitted%f[%A]") or body:find("%f[%a]fit%f[%A]")
                    or body:find("%f[%a]assigned%f[%A]") or body:find("%f[%a]ordered%f[%A]")
                    or body:find("%f[%a]equipped%f[%A]") or body:find("%f[%a]supplied%f[%A]"))) then
                return true
            end
        elseif targetsWordBeforeEnds(rest, targets, allowElliptical) then
            return true
        end
    end
    local tail = action:match(" and (.+)")
    if tail and droneActionMatches(tail, allowElliptical) then return true end
    return false
end
local function claimsDroneFitting(text)
    local normalized = tostring(text or ""):lower():gsub("\226\128\153", "'")
        :gsub("\226\128\147", "-"):gsub("\226\128\148", "-")
        :gsub("'ll ", " will "):gsub("'ve ", " have "):gsub("'m ", " am "):gsub("'re ", " are ")
    local sawDrones = false
    for sentence in normalized:gmatch("[^.!?\n]+") do
        local hasDrones = sentence:find("%f[%a]drones?%f[%A]") ~= nil
        if hasDrones then sawDrones = true end
        if sawDrones then
            local conditional = sentence:match("^%s*if ") or sentence:match("^%s*once ")
                or sentence:match("^%s*when ") or sentence:match("^%s*should ") or sentence:match("^%s*unless ")
            local split = sentence:gsub(" %- ", ";"):gsub("%-%-", ";")
            local function checkDroneClause(clause)
                for _, subject in ipairs({"i", "we"}) do
                    for phrase in clause:gmatch("%f[%a]" .. subject .. " (.+)") do
                        local future = phrase:match("^will (.+)")
                        local modal = phrase:match("^can (.+)") or phrase:match("^could (.+)")
                        local condFuture = (future or modal) and (conditional or phrase:find(" if ", 1, true)
                            or phrase:find(" once ", 1, true) or phrase:find(" when ", 1, true) or phrase:find(" unless ", 1, true))
                        if not condFuture and not negatedClause(phrase) then
                            local action = future or modal or phrase:match("^have (.+)") or phrase:match("^am (.+)") or phrase:match("^are (.+)") or phrase
                            action = action:gsub("^already ", ""):gsub("^just ", ""):gsub("^now ", "")
                            if droneActionMatches(action, true) then return true end
                        end
                    end
                end
                return false
            end
            for seg in split:gmatch("[^;]+") do
                if checkDroneClause(seg) then return true end
                for clause in seg:gmatch("[^,]+") do
                    if checkDroneClause(clause) then return true end
                end
            end
            if hasDrones and not conditional and not negatedClause(sentence) then
                local part = sentence:match("%f[%a]drones?%f[%A]%s+have%s+been%s+(%a+)")
                    or sentence:match("%f[%a]drones?%f[%A]%s+are%s+being%s+(%a+)")
                    or sentence:match("%f[%a]drones?%f[%A]%s+will%s+be%s+(%a+)")
                if part and dronePassiveVerbs[part] then return true end
                if sentence:match("%f[%a]drones?%f[%A]%s+are%s+on%s+the%s+way")
                    or sentence:match("%f[%a]drones?%f[%A]%s+are%s+en%s+route") then return true end
            end
        end
    end
    return false
end

local function claimsBuild(text)
    local normalized = tostring(text or ""):lower():gsub("\226\128\153", "'"):gsub("'ll ", " will "):gsub("'ve ", " have ")
    for sentence in normalized:gmatch("[^.;!?\n]+") do
        local conditional = sentence:match("^%s*if ") or sentence:match("^%s*once ") or sentence:match("^%s*when ")
        for _, subject in ipairs({"i", "we"}) do
            for _, pat in ipairs({"%f[%a]" .. subject .. " ([^,]+)", "%f[%a]" .. subject .. " (.+)"}) do
                for phrase in sentence:gmatch(pat) do
                    local future = phrase:match("^will (.+)")
                    if not (future and (conditional or future:find(" if ", 1, true))) and not negatedClause(phrase) then
                        local action = future or phrase:match("^have (.+)") or phrase
                        action = action:gsub("^already ", "")
                        local verb, object = action:match("^(%a+) (.+)")
                        if action:match("^begin preparations") or action:match("^start preparations") or action:match("^begun preparations")
                            or action:match("^started preparations") or action:match("^placed .-shipyard order") then return true end
                        local article, instruction = action:match("^recorded (%a+) order to (.+)")
                        if (article == "the" or article == "an" or article == "your") and requestsShipbuilding(instruction) then return true end
                        if placesHullOrder(action) then return true end
                        if buildVerbs[verb] and (requestsShipbuilding(action) or object == "them" or object == "it") then return true end
                    end
                end
            end
        end
        local status = sentence:match("^%s*(.-)%s*$")
        if status:match("^construction is underway") or status:match("^your shipyard order has been placed")
            or status:match("^the shipyard order has been placed") then return true end
    end
    return false
end

function A.OfficeUnsupportedPromise(ctx, text, reply)
    if not currentGovernor(ctx) then return false end
    if not govBuilt("GOV5") and not ctx._govShipOrdered and requestsShipbuilding(ctx.cmsg or text) and claimsBuild(reply) then
        if ctx._govShipProposed then
            local low = tostring(reply or ""):lower()
            if not (low:find("construction is underway", 1, true) or low:find("shipyard order has been placed", 1, true)) then
                return false
            end
        end
        return "build"
    end
    if not govBuilt("GOV6") and claimsDroneFitting(reply) then
        return "drones"
    end
    return false
end

-- GOV 3+ / 811 live: when a governor in chat or a courier letter promises or claims to submit a military
-- security request to military command, file it for real through MilreqFile and match his words to the receipt.
local milreqVerbs = {
    submit=true, submitted=true, submitting=true,
    forward=true, forwarded=true, forwarding=true,
    send=true, sent=true, sending=true,
    file=true, filed=true, filing=true,
    pass=true, passed=true, passing=true,
    dispatch=true, dispatched=true, dispatching=true,
    raise=true, raised=true, raising=true,
    lodge=true, lodged=true, lodging=true,
    transmit=true, transmitted=true, transmitting=true,
    place=true, placed=true, placing=true,
    issue=true, issued=true, issuing=true,
    log=true, logged=true, logging=true,
}
local function hasMilreqNounAndDest(s)
    local hasNoun = s:find("%f[%a]requests?%f[%A]") or s:find("%f[%a]requisitions?%f[%A]")
        or s:find("%f[%a]appeals?%f[%A]") or s:find("%f[%a]petitions?%f[%A]")
    if not hasNoun then return false end
    return s:find("military command", 1, true) ~= nil
        or s:find("fleet command", 1, true) ~= nil
        or s:find("chain of command", 1, true) ~= nil
        or s:find("officer corps", 1, true) ~= nil
        or s:find("%f[%a]command%f[%A]") ~= nil
end
local function phraseClaimsMilreq(p)
    if type(p) ~= "string" or p == "" then return false end
    if p:match("^can ") or p:match("^could ") or p:match("^may ") or p:match("^might ")
        or p:match("^would ") or negatedClause(p) then return false end
    local future = p:match("^will (.+)") or p:match("^shall (.+)")
    local condFuture = future and (p:find(" if ", 1, true) or p:find(" once ", 1, true)
        or p:find(" when ", 1, true) or p:find(" unless ", 1, true))
    if condFuture then return false end
    local action = future or p:match("^have (.+)") or p:match("^am (.+)") or p:match("^are (.+)") or p
    action = action:gsub("^already ", ""):gsub("^just ", ""):gsub("^now ", ""):gsub("^immediately ", ""):gsub("^formally ", "")
    local verb = action:match("^(%a+)")
    return verb ~= nil and milreqVerbs[verb] == true and hasMilreqNounAndDest(action)
end
local function sentenceClaimsMilreq(rawSent)
    local sent = tostring(rawSent or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if sent == "" or sent:sub(-1) == "?" then return false end
    local low = sent:lower():gsub("\226\128\153", "'")
        :gsub("\226\128\147", "-"):gsub("\226\128\148", "-")
        :gsub("'ll ", " will "):gsub("'ve ", " have "):gsub("'m ", " am "):gsub("'re ", " are ")
    if not hasMilreqNounAndDest(low) then return false end
    if low:match("^%s*if ") or low:match("^%s*once ") or low:match("^%s*when ")
        or low:match("^%s*should ") or low:match("^%s*unless ") then return false end
    local split = low:gsub(" %- ", ";"):gsub("%-%-", ";")
    for clause in split:gmatch("[^,;]+") do
        if not negatedClause(clause) then
            for _, subject in ipairs({"i", "we"}) do
                for phrase in clause:gmatch("%f[%a]" .. subject .. " (.+)") do
                    if phraseClaimsMilreq(phrase) then return true end
                    for tail in phrase:gmatch(" and (.+)") do
                        if phraseClaimsMilreq(tail) then return true end
                    end
                end
            end
            local passive = clause:match("%f[%a]requests?%f[%A].-%f[%a]has%s+been%s+(%a+)")
                or clause:match("%f[%a]requests?%f[%A].-%f[%a]is%s+being%s+(%a+)")
                or clause:match("%f[%a]requests?%f[%A].-%f[%a]will%s+be%s+(%a+)")
                or clause:match("%f[%a]requisitions?%f[%A].-%f[%a]has%s+been%s+(%a+)")
                or clause:match("%f[%a]requisitions?%f[%A].-%f[%a]is%s+being%s+(%a+)")
            if passive and milreqVerbs[passive] and hasMilreqNounAndDest(clause) then
                return true
            end
        end
    end
    return false
end
local function sentencePromisesMilreqReply(rawSent)
    local low = tostring(rawSent or ""):lower():gsub("\226\128\153", "'")
        :gsub("'ll ", " will "):gsub("'ve ", " have ")
    if low == "" then return false end
    local hasRelay = low:find("keep you posted", 1, true) ~= nil
        or low:find("keep you informed", 1, true) ~= nil
        or low:find("keep you updated", 1, true) ~= nil
        or low:find("report back", 1, true) ~= nil
        or low:find("let you know", 1, true) ~= nil
        or low:find("update you", 1, true) ~= nil
        or low:find("notify you", 1, true) ~= nil
        or low:find("advise you", 1, true) ~= nil
        or low:find("inform you", 1, true) ~= nil
        or low:find("pass along", 1, true) ~= nil
        or low:find("relay their", 1, true) ~= nil
        or low:find("hear from me", 1, true) ~= nil
    if not hasRelay then return false end
    return low:find("reply", 1, true) ~= nil
        or low:find("respond", 1, true) ~= nil
        or low:find("response", 1, true) ~= nil
        or low:find("answer", 1, true) ~= nil
        or low:find("decision", 1, true) ~= nil
        or low:find("verdict", 1, true) ~= nil
        or low:find("arrives", 1, true) ~= nil
        or low:find("hear back", 1, true) ~= nil
        or low:find("word back", 1, true) ~= nil
        or low:find("command", 1, true) ~= nil
        or low:find("as soon as", 1, true) ~= nil
        or low:find("i will report back", 1, true) ~= nil
end

local function parseGovSectors(govStr)
    local head = tostring(govStr or ""):gsub("%s*::.*$", "")
    local out, seen = {}, {}
    for part in head:gmatch("[^,+]+") do
        local s = part:gsub("^%s+", ""):gsub("%s+$", "")
        if s ~= "" and not seen[s] then seen[s] = true; out[#out + 1] = s end
    end
    return out
end

local function resolveGovIdentity(ctx)
    local seed = tostring(ctx.npc_seed or ctx.seed or "")
    local token = seed ~= "" and ("npc" .. seed:gsub("%-", "m")) or ""
    local gid = tostring(ctx.govid or ctx.stn or "")
    local sectors = {}
    if type(A.GovernmentLine) == "function" and token ~= "" then
        local ok, view = pcall(A.GovernmentLine, "player")
        if ok and type(view) == "table" and type(view.sectors) == "table" then
            for _, sec in ipairs(view.sectors) do
                for _, g in ipairs(sec.governors or {}) do
                    if g.token == token then
                        if gid == "" and tostring(g.station_id or "") ~= "" then gid = tostring(g.station_id) end
                        if tostring(sec.name or "") ~= "" then sectors[#sectors + 1] = tostring(sec.name) end
                    end
                end
            end
        end
    end
    local cached = seed ~= "" and type(A._govBySeed) == "table" and A._govBySeed[seed] or nil
    if type(cached) == "table" then
        if gid == "" and tostring(cached.gid or "") ~= "" then gid = tostring(cached.gid) end
        if #sectors == 0 and type(cached.sectors) == "table" then
            for _, s in ipairs(cached.sectors) do sectors[#sectors + 1] = s end
        end
    end
    if #sectors == 0 then sectors = parseGovSectors(ctx.gov) end
    if gid == "" then gid = seed ~= "" and ("gov:" .. seed) or tostring(ctx.target or "governor") end
    return gid, seed, tostring(ctx.target or "Governor"), sectors
end

function A.OfficeMilreqSchema(T)
    if type(T) ~= "table" or not currentGovernor(T.ctx) then return "" end
    return ' "military_request":"<ONLY if you are actually filing a security request to military command right now: one plain sentence naming the need and sector; omit if merely offering, asking, refusing, or discussing>".'
end

local function structuredMilreq(raw)
    local obj = type(raw) == "table" and raw or nil
    if not obj and type(raw) == "string" and raw:find("military_request", 1, true) and (type(A.DecodeJsonLoose) == "function" or type(A.DecodeJsonObject) == "function") then
        local ok, dec = pcall(function() return (A.DecodeJsonLoose and A.DecodeJsonLoose(raw)) or (A.DecodeJsonObject and A.DecodeJsonObject(raw)) end)
        if ok and type(dec) == "table" then obj = dec end
    end
    if type(obj) ~= "table" or type(obj.military_request) ~= "string" then return nil end
    local mr = obj.military_request:gsub("^%s+", ""):gsub("%s+$", "")
    local low = mr:lower()
    if mr == "" or low == "none" or low == "null" or low == "false" or low == "n/a" or negatedClause(low) then return nil end
    return mr:sub(1, 400)
end

function A.OfficeClaimsMilreq(ctx, text, reply, raw)
    if not currentGovernor(ctx) then return nil end
    local smr = structuredMilreq(raw)
    if smr then return { text = smr, structured = true } end
    if type(reply) ~= "string" or reply == "" then return nil end
    local matchedSent
    for rawSent in reply:gmatch("[^.!?\n]+[.!?]?") do
        if sentenceClaimsMilreq(rawSent) then
            matchedSent = rawSent:match("^%s*(.-)%s*$")
            break
        end
    end
    if not matchedSent then return nil end
    local reqText = matchedSent
    local ask = tostring(ctx.cmsg or text or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if #reqText < 24 and ask ~= "" then reqText = ask end
    return { text = reqText:sub(1, 400), sentence = matchedSent }
end

function A.OfficeApplyMilreq(ctx, text, reply, raw)
    if type(A.MilreqFile) ~= "function" then return nil end
    local claim = A.OfficeClaimsMilreq(ctx, text, reply, raw)
    if not claim then return nil end
    local gid, seed, gov, sectors = resolveGovIdentity(ctx)
    local g = { gid = gid, govseed = seed, gov = gov, sectors = sectors, text = claim.text }
    local ok, routed, rec = pcall(A.MilreqFile, g)
    if not ok or type(rec) ~= "table" then return nil end
    if not routed and rec.outcome == "fallback" and A.MilreqNotifyPlayer then
        A.MilreqNotifyPlayer(g)
        if DebugError then DebugError("[AICHAT][GOV] GOVREQUEST " .. tostring(gid) .. " -> military command (chat fallback): " .. claim.text:sub(1, 200)) end
    end
    local receiptLine = A.MilreqReceiptLine and A.MilreqReceiptLine(rec) or ""
    if receiptLine == "" then return nil end
    if rec.outcome == "filed" then
        return reply .. " " .. receiptLine, rec
    end
    local kept = {}
    for rawSent in tostring(reply):gmatch("[^.!?\n]+[.!?]?") do
        local s = rawSent:match("^%s*(.-)%s*$")
        if s ~= "" and not sentenceClaimsMilreq(s) and not sentencePromisesMilreqReply(s) then
            kept[#kept + 1] = s
        end
    end
    if #kept > 0 then
        return table.concat(kept, " ") .. " " .. receiptLine, rec
    end
    return receiptLine, rec
end

local correctionId = 0
local dronePassiveLimitVerbs = {
    procured=true, ordered=true, fitted=true, assigned=true, bought=true, purchased=true,
    equipped=true, supplied=true, allocated=true, restocked=true, delivered=true,
    installed=true, arranged=true, scheduled=true, deployed=true, transferred=true,
}
local buildPassiveLimitVerbs = { commissioned=true, built=true, constructed=true, ordered=true, placed=true }
local function claimsPositiveDispatch(words)
    local split = tostring(words or "")
        :gsub("%f[%a]though%f[%A]", ";"):gsub("%f[%a]although%f[%A]", ";")
        :gsub("%f[%a]but%f[%A]", ";"):gsub("%f[%a]however%f[%A]", ";"):gsub("%f[%a]yet%f[%A]", ";")
    for chunk in split:gmatch("[^.;!?\n]+") do
        if not negatedClause(chunk) and (chunk:match("%f[%a]sent%f[%A]") or chunk:match("%f[%a]submitted%f[%A]")
            or chunk:match("%f[%a]dispatched%f[%A]") or chunk:match("%f[%a]ordered%f[%A]")) then
            return true
        end
    end
    return false
end
local function keepHonestSentences(originalReply, isDrones)
    if type(originalReply) ~= "string" or originalReply == "" then return "" end
    local kept, sawDrones = {}, false
    for rawSent in originalReply:gmatch("[^.!?\n]+[.!?]?") do
        local sent = rawSent:match("^%s*(.-)%s*$")
        if sent ~= "" then
            local low = sent:lower():gsub("\226\128\153", "'")
            local drop = low:find("%f[%a]directive%f[%A]") ~= nil
                or low:find("orders progress", 1, true) ~= nil
                or low:find("order progresses", 1, true) ~= nil
            if not drop then
                if isDrones then
                    if low:find("%f[%a]drones?%f[%A]") then
                        sawDrones = true
                        drop = true
                    elseif low:find("%f[%a]deliveries%f[%A]") or low:find("%f[%a]delivery%f[%A]")
                        or low:find("%f[%a]delivered%f[%A]") or low:find("%f[%a]fitting%f[%A]")
                        or low:find("%f[%a]fitted%f[%A]") or low:find("%f[%a]restock") then
                        drop = true
                    elseif sawDrones and claimsDroneFitting("cargo drones. " .. sent) then
                        drop = true
                    end
                else
                    if low:find("%f[%a]shipyard%f[%A]") or low:find("%f[%a]wharf%f[%A]")
                        or low:find("%f[%a]construction%f[%A]") or low:find("%f[%a]preparations%f[%A]") then
                        drop = true
                    else
                        for w in low:gmatch("%a+") do
                            if hullWords[w] or buildVerbs[w] then drop = true; break end
                        end
                    end
                end
            end
            if not drop and not claimsBuild(sent) and not claimsDroneFitting(sent)
                and (not A.UnbackedClaims or #A.UnbackedClaims(sent, nil, nil, true, nil, true) == 0) then
                kept[#kept + 1] = sent
            end
        end
    end
    return table.concat(kept, " ")
end
function A.OfficeCorrectPromise(ctx, card, finish, kind, originalReply)
    local isDrones = kind == "drones"
    local record = isDrones and A.GOV_STATION_RECORD or A.GOV_SHIPYARD_RECORD
    local kept = keepHonestSentences(originalReply, isDrones)
    local function deliverResult(body, recordOnly)
        if kept ~= "" then
            finish(kept .. (recordOnly and "\n\n" or " ") .. body, false)
        else
            finish(body, recordOnly)
        end
    end
    local function corrected(_, body, voiced)
        local words = tostring(body or ""):lower():gsub("\226\128\153", "'"):gsub("can't", "cannot")
        local limit = false
        for denied in words:gmatch("cannot ([^.,;!?\n]+)") do
            if isDrones then
                if denied:find("%f[%a]drones?%f[%A]") then limit = true end
            elseif requestsShipbuilding(denied) or denied:match("^place .-shipyard order") then
                limit = true
            end
        end
        if not limit then
            for sent in words:gmatch("[^.!?\n]+") do
                local passive = sent:match("cannot be (.+)")
                if passive then
                    if isDrones and sent:find("%f[%a]drones?%f[%A]") then
                        for w in passive:gmatch("%a+") do
                            if dronePassiveLimitVerbs[w] then limit = true; break end
                        end
                    elseif not isDrones and (sent:find("%f[%a]ships?%f[%A]") or sent:find("%f[%a]warships?%f[%A]")
                        or sent:find("%f[%a]vessels?%f[%A]") or sent:find("%f[%a]shipyard order%f[%A]")) then
                        for w in passive:gmatch("%a+") do
                            if buildPassiveLimitVerbs[w] then limit = true; break end
                        end
                    end
                end
                if limit then break end
            end
        end
        local claimsDispatch = claimsPositiveDispatch(words)
        local repeatsClaim = isDrones and claimsDroneFitting(words) or claimsBuild(words)
        -- A voice correction has no dispatcher. Only the original validated steps can send a message.
        if voiced and limit and not claimsDispatch and not repeatsClaim
            and #A.UnbackedClaims(words, nil, nil, true, nil, true) == 0 then
            deliverResult(body, false)
        else
            deliverResult(record, true)
        end
    end
    if not (A.Voice and A.VoiceWanted and A.VoiceWanted("briefing", A.VOICE and A.VOICE.mode)) then
        deliverResult(record, true)
        return
    end
    local msg = isDrones and {
        family="briefing", singleAttempt=true, speaker={name=ctx.target, role="governor"}, manner=card.persona,
        facts={"You cannot buy, order, fit or assign station drones yourself.", "You can report each station's drone shortage to the Commander."},
        brief="Answer your commander's station drone request in your own words. Explain the limit. Offer only what you can do. No order has been placed.",
        plain={title="Station drones", body=record}, deliver=corrected,
    } or {
        family="briefing", singleAttempt=true, speaker={name=ctx.target, role="governor"}, manner=card.persona,
        facts={"You cannot commission ships or place a shipyard order.", "You can report the shortage or request protection."},
        brief="Answer your commander's shipbuilding request in your own words. Explain the limit. Offer only what you can do. No request has been sent.",
        plain={title="Ship order", body=record}, deliver=corrected,
    }
    correctionId = correctionId + 1
    msg.key = (isDrones and "governor-drones:" or "governor-build:") .. tostring(correctionId)
    local ok, started = pcall(A.Voice, msg)
    if not ok or not started then deliverResult(record, true) end
end

function A.OfficeCommandRefusal(ctx, step)
    if not currentGovernor(ctx) or type(step) ~= "table" then return nil end
    if DebugError then DebugError("[AICHAT][OFFICES] Governor order refused before dispatch") end
    return "outside this governor's direct command"
end

function A.OfficeRefusalReply(a, bad)
    if type(a) ~= "table" or not currentGovernor(a.ctx) or type(bad) ~= "table" or #bad == 0 then return nil end
    local acknowledged = A.ReceiptDone and A.ReceiptDone(a.receiptLines) or {}
    local text = (#acknowledged > 0 and "The other steps were acknowledged. " or "")
        .. "The refused orders were not dispatched."
    if A.ReceiptNote then text = text .. "\n" .. A.ReceiptNote(bad) end
    if DebugError then DebugError("[AICHAT][OFFICES] Governor refusal used factual fallback") end
    return text
end

-- CODEX GB3: one native-persisted quotation choice; no additional model request.
A.GOV_WARRANT = A.GOV_WARRANT or {}
if A.GOV_WARRANT.quote == nil then A.GOV_WARRANT.quote = 2 end
local warrantKind = { D = "Decide: ", R = "Ask military command: ", N = "Never: " }
local officeDirectives = { send=true, dispatch=true, order=true, task=true, bring=true, hold=true,
    mine=true, trade=true, automine=true, autotrade=true }
local function warrantRecall(ctx)
    local text = tostring(ctx._said or "")
    if A.GovMilitaryAsk and A.GovMilitaryAsk(text, ctx) then return true end
    local lower = " " .. text:lower() .. " "
    for _, word in ipairs({ "warrant", "authority", "powers", "remit", "jurisdiction", "duties", "role" }) do
        if lower:find("[^%a]" .. word .. "[^%a]") then return true end
    end
    if A.InfoRequest and A.InfoRequest(text, true) then return false end
    if type(ctx._att) == "table" and ctx._att.non == "order" then return true end
    local start = text:lower():gsub("^%s+", ""):gsub("^please%s+", "")
    local first = start:match("^(%a+)")
    if first == "can" or first == "could" or first == "would" or first == "will" then
        first = start:match("^%a+%s+you%s+(%a+)")
    end
    return officeDirectives[first] == true
end

function A.OfficeWarrantBlock(token, path, ctx)
    if path ~= "conv" and path ~= "review" then return "" end
    local warrant = A.OfficeWarrant("governor", "player")
    if not warrant.available.office then return "" end
    -- The two-argument API resolves only a genuinely read current holder. Actual live callers
    -- also pass their already validated context, so unread board hydration does not erase a real warrant.
    if ctx == nil and warrant.available.holders then
        for _, holder in ipairs(warrant.holders) do
            if holder.token == token then
                ctx = { role = path == "review" and "governor" or "manager", real_facid = "player", gov = holder.name }
                break
            end
        end
    end
    ctx = type(ctx) == "table" and ctx or {}
    if path == "conv" then
        if not currentGovernor(ctx) then return "" end
    elseif ctx.role ~= "governor" or ctx.real_facid ~= "player" or tostring(token or "") == "" then
        return ""
    end
    local out = "\nYOUR OFFICE: " .. warrant.title .. ". " .. warrant.job
        .. " No shipbuilding."
    local mode = tonumber(A.GOV_WARRANT.quote)
    if mode ~= 0 and mode ~= 1 and mode ~= 2 then mode = 2 end
    if mode == 1 or (mode == 2 and (path == "review" or warrantRecall(ctx))) then
        out = out .. "\nYOUR WARRANT (cite a clause when claiming or refusing a power):"
        for _, clause in ipairs(A.OfficeClauses("governor", "player", "prompt")) do
            out = out .. "\n" .. clause.id .. " " .. (warrantKind[clause.k] or "") .. clause.text
        end
    end
    if DebugError then DebugError("[AICHAT][OFFICES] AIC OFFICES prompt governor path=" .. path
        .. " th=" .. tostring(warrant.template_revision) .. " mode=" .. tostring(mode)) end
    return out
end

-- Citations describe the built warrant; accepting a citation never authorizes its claimed act.
function A.OfficeCite(token, text)
    local result, known, seen = { valid = {}, invalid = {} }, {}, {}
    for _, clause in ipairs(A.OfficeClauses("governor", "player", "prompt")) do known[clause.id] = true end
    local upper, position = tostring(text or ""):upper(), 1
    while position <= #upper do
        local first, last, number = upper:find("%f[%a]GOV%s+(%d+)", position)
        if not first then break end
        local after = upper:sub(last + 1)
        -- Attached subsections belong to this citation; never validate only their built prefix.
        local suffix = after:match("^([%a][%w]*)") or ""
        while true do
            local tail = after:sub(#suffix + 1)
            local part = tail:match("^(%.[%w]+)") or tail:match("^(%([%w]+%))")
            if not part then break end
            suffix = suffix .. part
        end
        local id = "GOV " .. number .. suffix
        position = last + #suffix + 1
        if not seen[id] then
            seen[id] = true
            local list = known[id] and result.valid or result.invalid
            list[#list + 1] = id
            if DebugError then DebugError("[AICHAT][OFFICES] AIC OFFICES cite "
                .. (known[id] and id or ("invalid " .. id)) .. " by " .. tostring(token or "")) end
        end
    end
    return result
end

if DebugError then DebugError("[AICHAT][OFFICES] aic_offices.lua loaded") end
