-- aic_mia.lua - MISSING IN ACTION: ADRIFT, RECOVERED, FALLEN (#831, GH #41 / SPEC-824 piece 2)
--
-- Vanilla ejects the pilot of a destroyed player ship LAST, in a space suit, as the same person (notifications.xml
-- PlayerOwnedKilled). Until now the corps treated every officer lost with his ship as dead. Now, a few seconds after the loss,
-- MD looks for a space suit of the commander's piloted by him (Corps_officer_eva): found = ADRIFT (reported; succession still
-- fills his command). After every census he is looked for again (the #825 search): still in his suit = adrift; aboard a ship or
-- station of the commander's = RECOVERED (he remembers it); his suit gone and he found nowhere = FALLEN. Only the engine's
-- facts move him between states.
local A = AI_Influence
if not A then return end
local function log(m) if DebugError then DebugError("[AICHAT][MIA] " .. tostring(m)) end end
local TOKEN = "aic_mia"
A._mia = A._mia or { list = {} }

local function save()
    if not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    c.v, c.list, c.losses = 1, A._mia.list, A._mia.losses   -- #835 the loss log rides the same card
    A.StoreCard(TOKEN, c)
end
A.MiaSave = save
function A.MiaHydrate()
    if A._miaHydrated or not A.LoadCard then return end
    A._miaHydrated = true
    A.LoadCard(TOKEN, function(card, _, reason)
        -- #835 MERGE, never replace: anything learned before the read landed is kept (the #781 rule)
        local function merge(stored, mem, key)
            if type(stored) ~= "table" then return mem end
            local seen = {}
            for _, e in ipairs(stored) do seen[key(e)] = true end
            for _, e in ipairs(mem or {}) do if not seen[key(e)] then stored[#stored + 1] = e end end
            return stored
        end
        if type(card) == "table" then
            A._mia.list = merge(card.list, A._mia.list, function(e) return tostring(e.seed) .. "|" .. tostring(e.d) end)
            A._mia.losses = merge(card.losses, A._mia.losses, function(e) return tostring(e.id) .. "|" .. tostring(e.d) end)
        end
        -- 661: the read has landed - aic_force.lua may now say "no losses". 667 (Codex's review): only when it landed READABLE - a
        -- card that failed to parse, failed its checksum or is from a newer version is not "no losses" (aic_force.lua judges it)
        A._miaLoaded = (A.ForceLossRecordRead == nil) or A.ForceLossRecordRead(card, reason)
        if A._miaLoaded ~= true then log("MIA register NOT readable (" .. tostring(reason) .. ") - no loss count is claimed from it") end
        log("MIA register restored: " .. #A._mia.list)
    end)
end

-- pure: the next state of one adrift officer from the engine's answer ({st, where, id, ...} or nil) -> state, text | nil
function A.MiaStep(m, f)
    if type(m) ~= "table" or m.state ~= "adrift" or type(f) ~= "table" then return nil end
    if f.st == "suit" then return nil end   -- still in his suit
    if f.st == "crew" or f.st == "post" then
        return "recovered", tostring(m.name) .. " is safe: aboard the " .. tostring(f.where) .. ((f.id or "") ~= "" and (" " .. f.id) or "")
            .. ((f.sec or "") ~= "" and (" in " .. f.sec) or "") .. ". Lost with the " .. tostring(m.ship) .. ", found again."
    end
    if f.st == "missing" then
        -- 583: "a ship of ours" (a crew member found by a search, no ship on the log) takes no article
        local with = (tostring(m.ship) == "a ship of ours" or tostring(m.ship) == "a lost ship") and "a ship of ours" or ("the " .. tostring(m.ship))
        return "fallen", tostring(m.name) .. " was adrift in a space suit after " .. with .. " was lost in " .. tostring(m.sector)
            .. ". The suit is gone, and there is no word of " .. (m.female and "her" or "him") .. " aboard anything of yours."
    end
    return nil
end

local function day() return (A.GameDay and A.GameDay()) or 0 end

-- pure: may this recovery earn the Scar Ribbon? -> evidence, citation | nil (lost with enemies present, and survived)
function A.MiaScarCase(m, f)
    if type(m) ~= "table" or (tonumber(m.hostn) or 0) < 1 then return nil end
    local n = math.floor(tonumber(m.hostn))
    return "scar:" .. tostring(m.seed) .. ":" .. tostring(m.d),
        "survived the loss of the " .. tostring(m.ship) .. " in " .. tostring(m.sector) .. " with " .. n .. " hostile ship" .. (n == 1 and "" or "s")
        .. " in the sector, adrift in a space suit until brought back aboard the " .. tostring(type(f) == "table" and f.where or "fleet")
end
function A.MiaScar(m, f)
    local ev, cite = A.MiaScarCase(m, f)
    if not ev or not (A.HonoursRecord and A.HonoursAward) then return false end
    local rec = A.HonoursRecord("npc" .. tostring(m.seed):gsub("%-", "m"))
    if not rec then return false end
    if A.CorpsOutsideNavy and A.CorpsOutsideNavy("npc" .. tostring(m.seed):gsub("%-", "m")) then return false end   -- CIVIL-CREW-2: no navy ribbon for civilian crew
    local ok = A.HonoursAward(rec, "scar", ev, cite, day(), { ctx = { sec = m.sector, ship = m.ship } })
    if ok and A.HonoursSave then A.HonoursSave() end
    log("SCAR RIBBON " .. tostring(m.name) .. (ok and (": " .. cite) or " not awarded"))
    return ok == true
end
-- cmdid: the object the word travels with (#826: out of comms range it is HELD with it; "" = known at once)
local function comm(title, body, pri, cmdid)
    -- CLAUDE VOICE-ALL V5 (AGENT-WAYS): your second-in-command tells it; the plain line when nobody is seated
    if A.VoicePersonnel and A.VoicePersonnel(title, body, pri or "high", tostring(cmdid or ""), A.VoicePersonnelBrief(title)) then return end
    pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = title, body = body, sender = "Fleet Personnel",
        priority = pri or "high", cmdid = tostring(cmdid or "") }) end)
end

-- pure (#838 SPEC-824 phase 4): what the commander is told when an officer survives a loss -> { {title, body, cmdid}, ... }
-- In comms range: ADRIFT, at once. Beyond it: MISSING with no word, at once (never silence - Ken 2026-10-26), and the ADRIFT
-- word travels with the suit: held until the commander's comms reach that sector, or a ship of his carries it.
function A.MiaAdriftComms(m)
    local who = (m.female and "her" or "him")
    local out = {}
    if m.reach == false then
        out[#out + 1] = { "MISSING - " .. tostring(m.name), tostring(m.name) .. " was lost with the " .. tostring(m.ship) .. " in " .. tostring(m.sector)
            .. ". There is no word of survivors: " .. tostring(m.sector) .. " is beyond your comms.", "" }
    end
    out[#out + 1] = { "ADRIFT - " .. tostring(m.name), tostring(m.name) .. " ejected from the " .. tostring(m.ship) .. " in " .. tostring(m.sector)
        .. " and is alive in a space suit (" .. tostring(m.suit) .. "). Bring " .. who .. " in before the suit is lost.", tostring(m.suit or "") }
    return out
end

local RESCUE_STATES = { off = true, no_craft = true, too_hot = true, asked = true, dispatched = true, interrupted = true }
local RESCUE_REASONS = {
    too_hot = "Hostiles are close to the suit.",
    no_craft = "No free rescue craft can reach the suit.",
    stopped = "The rescue order is no longer in force.",
    declined = "The Commander declined the rescue offer.",
    expired = "The rescue offer expired or the standing order changed.",
    unavailable = "The nominated craft can no longer take the order.",
}

local function rescueShipName(id)
    if id and id ~= "" then
        for _, ship in ipairs(A.OwnShipList and A.OwnShipList() or {}) do
            if ship.id == id and type(ship.name) == "string" and ship.name ~= id then return ship.name end
        end
    end
    return ""
end

local rescueChecked = setmetatable({}, { __mode = "k" })
local rescueConfirming = setmetatable({}, { __mode = "k" })
local rescueNoticeAt = setmetatable({}, { __mode = "k" })
local RESCUE_REPLY_WAIT = 8
local function rescueClock() return GetCurRealTime and GetCurRealTime() or 0 end

local function reportAdrift(m, plain)
    local told = false
    if not plain and A.LossCall then
        local ok, sent = pcall(A.LossCall, m)
        told = ok and sent == true
    end
    if not told then
        for _, c in ipairs(A.MiaAdriftComms(m)) do comm(c[1], c[2], "high", c[3]) end
    end
end
local function rescueTime() return GetCurTime and GetCurTime() or 0 end

-- A pending marker survives a save. A fresh Lua session can ask MD once for the same suit;
-- its saved native order receipt prevents a duplicate dispatch.
local rescueQueried = setmetatable({}, { __mode = "k" })
local function askRescue(m)
    if rescueQueried[m] then return end
    rescueQueried[m] = true
    rescueChecked[m] = rescueTime()
    local ok = pcall(function()
        AddUITriggeredEvent("ai_influence", "rescue_plan", { rsseed = m.seed, rssuit = m.suit })
    end)
    if not ok then rescueQueried[m] = nil end
end

local function rescueOfferOpen(offer, nonce)
    if not offer or offer.state ~= "asked" or offer.nonce ~= nonce then return false end
    local expires = tonumber(offer.expires)
    local now = A.GameSeconds and A.GameSeconds()
    return expires and now and now > 0 and now < expires
end

local function resolveRescueOffer(seed, nonce, decline, reply)
    if not A.TuneGet or A.TuneGet("m_rescue") ~= 1 or type(nonce) ~= "string" or not nonce:match("^r%d+$") then return false end
    for _, m in ipairs(A._mia.list) do
        local offer = m.reliefRescue
        if m.state == "adrift" and m.seed == tostring(seed) and rescueOfferOpen(offer, nonce)
            and not rescueConfirming[m] then
            rescueConfirming[m] = { nonce = nonce, reply = reply, at = rescueClock() }
            local ok = pcall(AddUITriggeredEvent, "ai_influence", "rescue_plan",
                { rsseed = m.seed, rssuit = m.suit, rsnonce = nonce, rsdecline = decline and 1 or 0 })
            if not ok then rescueConfirming[m] = nil end
            return ok
        end
    end
    return false
end

function A.RescueConfirm(seed, nonce)
    return resolveRescueOffer(seed, nonce, false)
end

-- Named manual pickups bind to the saved identity; MD checks the same live pilot and suit again.
-- Accepts exact full name, suit code, embedded suit code (e.g. "Jianyu Antonov (YMR-752)"), or a unique
-- surname/word match among currently adrift records. Returns record, or nil ("ambiguous" when >=2 match).
local SUIT_NAME_STOP = {
    pilot = true, suit = true, spacesuit = true, officer = true, captain = true, commander = true,
    survivor = true, crew = true, person = true, someone = true, anyone = true, anybody = true,
    everyone = true, everybody = true, him = true, her = true, them = true, the = true, our = true,
    my = true, his = true, this = true, that = true,
}
local SUIT_LEAD_TITLE = {
    pilot = true, officer = true, captain = true, commander = true, ensign = true, lieutenant = true,
    admiral = true, commodore = true, major = true, colonel = true,
}
local function suitNameWords(s)
    local out = {}
    for w in tostring(s or ""):lower():gmatch("[%a'%d]+") do out[#out + 1] = w end
    if #out >= 2 and SUIT_LEAD_TITLE[out[1]] then table.remove(out, 1) end
    return out
end
function A.MiaSuitForOrder(name, id)
    local function key(s) return tostring(s or ""):lower():match("^%s*(.-)%s*$") end
    local named, tagged = key(name), key(id)
    if named == "" and tagged == "" then return nil end
    local live = {}
    for _, m in ipairs(A._mia and A._mia.list or {}) do
        if m.state == "adrift" and tostring(m.seed or ""):match("^%-?%d+$")
            and tostring(m.suit or ""):match("^%u%u%u%-%d%d%d$") then
            local suit = key(m.suit)
            if tagged == "" or tagged == suit then live[#live + 1] = m end
        end
    end
    if #live == 0 then return nil end
    -- Pass 1: exact full name or exact suit code (or tagged-only match)
    local found, hits = nil, 0
    for _, m in ipairs(live) do
        local full, suit = key(m.name), key(m.suit)
        if named == "" or named == full or named == suit then
            found, hits = m, hits + 1
        end
    end
    if hits == 1 then return found end
    if hits > 1 then return nil, "ambiguous" end
    -- Pass 2: embedded single suit code inside named (e.g. "Jianyu Antonov (YMR-752)")
    local embed = named:match("%f[%w]([a-z][a-z][a-z]%-%d%d%d)%f[%W]")
    if embed then
        local second = named:match("%f[%w][a-z][a-z][a-z]%-%d%d%d%f[%W].-%f[%w]([a-z][a-z][a-z]%-%d%d%d)%f[%W]")
        if not second then
            found, hits = nil, 0
            for _, m in ipairs(live) do
                if key(m.suit) == embed then found, hits = m, hits + 1 end
            end
            if hits == 1 then return found end
            if hits > 1 then return nil, "ambiguous" end
        end
    end
    -- Pass 3: unique surname / whole-word match (every query word must appear as a whole word in m.name)
    local qwords = suitNameWords(named)
    if #qwords == 0 then return nil end
    if #qwords == 1 and (#qwords[1] < 2 or SUIT_NAME_STOP[qwords[1]]) then return nil end
    found, hits = nil, 0
    for _, m in ipairs(live) do
        local mset = {}
        for w in tostring(m.name or ""):lower():gmatch("[%a'%d]+") do mset[w] = true end
        local allOk = true
        for _, qw in ipairs(qwords) do
            if not mset[qw] then allOk = false; break end
        end
        if allOk then found, hits = m, hits + 1 end
    end
    if hits == 1 then return found end
    if hits > 1 then return nil, "ambiguous" end
    return nil
end

-- Pure list of reachable adrift pilots/suits for the cloud order reader snapshot.
function A.MiaAdriftTargets()
    local out = {}
    for _, m in ipairs(A._mia and A._mia.list or {}) do
        if m.state == "adrift" and m.reach ~= false and tostring(m.seed or ""):match("^%-?%d+$")
            and tostring(m.suit or ""):match("^%u%u%u%-%d%d%d$") then
            out[#out + 1] = {
                name = tostring(m.name or ""),
                suit = tostring(m.suit),
                sector = tostring(m.sector or ""),
                ship = tostring(m.ship or ""),
                hostn = tonumber(m.hostn),
            }
        end
    end
    return out
end

-- Short ADRIFT fact line attached to the player's line for own officers while any reachable pilot is adrift.
function A.MiaAdriftPlayerLine(ctx)
    if type(ctx) ~= "table" or ctx.role ~= "captain" then return nil end
    if tostring(ctx.npc_owned or "") ~= "1" and tostring(ctx.real_facid or "") ~= "player" then return nil end
    local list = A._mia and A._mia.list or {}
    local ships
    local parts = {}
    for i = #list, 1, -1 do
        local m = list[i]
        if type(m) == "table" and m.state == "adrift" and m.reach ~= false
            and tostring(m.suit or ""):match("^%u%u%u%-%d%d%d$") then
            if ships == nil then
                ships = {}
                if A.OwnShipList then pcall(function() ships = A.OwnShipList() or {} end) end
            end
            local near = (A.LossShipsThere and A.LossShipsThere(ships, m.sector, m.ship)) or {}
            local craft = {}
            local seen = {}
            for _, nm in ipairs(near) do
                local s = tostring(nm or "")
                if s ~= "" and not seen[s] then seen[s] = true; craft[#craft + 1] = s end
            end
            local rr = type(m.reliefRescue) == "table" and m.reliefRescue or nil
            if rr and tostring(rr.shipName or "") ~= "" and not seen[rr.shipName] then
                seen[rr.shipName] = true
                craft[#craft + 1] = tostring(rr.shipName)
            end
            local hostn = tonumber(m.hostn)
            local hostStr = hostn and ("hostiles near: " .. tostring(math.floor(hostn))) or "hostiles near: unknown"
            local craftStr = (#craft > 0) and ("offered craft: " .. table.concat(craft, ", ")) or "offered craft: none in sector"
            local sec = tostring(m.sector or "unknown sector")
            parts[#parts + 1] = tostring(m.name or "pilot") .. " (suit " .. tostring(m.suit) .. ") in " .. sec
                .. "; " .. hostStr .. "; " .. craftStr
            if #parts >= 3 then break end
        end
    end
    if #parts == 0 then return nil end
    return "ADRIFT: " .. table.concat(parts, " || ")
end

-- A plain named pickup must stay named even when the proposed order omits its target.
-- A collective pickup explicitly permits a sweep. An unresolved pronoun cannot name a suit.
local AREA_PICKUP_WORDS = {
    all = true, everyone = true, everybody = true, anyone = true, anybody = true, someone = true,
    survivors = true, pilots = true, crew = true, people = true, ["our crew"] = true, ["our people"] = true,
    ["escape pods"] = true, ["space suits"] = true, spacesuits = true,
}
local CARGO_PICKUP_OBJECTS = {
    cargo = true, ["cargo container"] = true, ["cargo containers"] = true,
    ["inventory item"] = true, ["inventory items"] = true,
}

local function trimPickupCourtesy(text)
    -- A terminal ", please" is an aside. Other commas still mark possible additional orders.
    local comma = text:lower():find(",%s*please$")
    return comma and text:sub(1, comma - 1):gsub("%s+$", "") or text
end

-- A ship code in an assignment names the rescuer. A code in the pickup identifies the suit.
local function pickupShipCode(hull)
    for word in hull:gmatch("%a+") do
        if word == "not" or word == "or" or word == "except" or word == "rather" then return end
    end
    local code = "%f[%a][a-z][a-z][a-z]%-%d%d%d"
    local _, ending = hull:find(code)
    local id = hull:match("(" .. code .. ")%)?$")
    if id and not hull:find(code, ending + 1) then return id:upper() end
end

local function pickupRescuer(target)
    local start, after = target:lower():match("()%s+with%s+()")
    if not start then return target end

    local tail = target:sub(after)
    local where = tail:lower():find("%s+in%s+") or tail:lower():find("%s+from%s+")
    local hull = tail:sub(1, where and where - 1 or -1):lower()
    for _, phrase in ipairs({"immediately", "now", "at once", "right away", "without delay"}) do
        hull = hull:gsub("%s+" .. phrase .. "$", "")
    end
    local id = pickupShipCode(hull)
    if not id then return target end
    return target:sub(1, start - 1) .. (where and tail:sub(where) or ""), id
end

local function pickupCourtesy(line)
    local lower = line:lower()
    while true do
        local body = lower:match("^captain[,.:]%s*()") or lower:match("^please[%s,]+()")
            or lower:match("^could you%s+()") or lower:match("^would you%s+()") or lower:match("^can you%s+()")
            or lower:match("^we need to%s+()")
        if not body then break end
        line, lower = line:sub(body), lower:sub(body)
    end
    return line, lower
end

A.MiaPickupCourtesy = pickupCourtesy

local PICKUP_START = {
    rescue = true, rescuing = true, recover = true, recovering = true,
    retrieve = true, retrieving = true, pick = true, picking = true,
}
local TO_ASSIGNMENT = {
    use = true, send = true, order = true, task = true, assign = true, dispatch = true, tell = true, ask = true,
}
local HAVE_BODY = {"rescue", "recover", "retrieve", "pick", "do", "not", "never", "avoid"}

local function pickupAssignment(lower)
    local verb = lower:match("^(%a+)%s+")
    if TO_ASSIGNMENT[verb] then return lower:match("^%a+%s+(.-)%s+to%s+()") end
    if verb ~= "have" then return end

    local hull, body

    -- "Have <ship> rescue ..." has no "to"; bind at the first pickup verb or prohibition.
    for _, verb in ipairs(HAVE_BODY) do
        local match, at = lower:match("^have%s+(.-)%s+()" .. verb .. "%s+")
        if at and (not body or at < body) then hull, body = match, at end
    end
    return hull, body
end

local function forbiddenPickup(directive)
    local _, body = pickupAssignment(directive)
    local action = body and directive:sub(body) or directive
    action = action:gsub("^try%s+to%s+", ""):gsub("^trying%s+to%s+", "")
    action = action:gsub("^attempt%s+to%s+", ""):gsub("^attempting%s+to%s+", "")
    return PICKUP_START[action:match("^(%a+)")] == true
end

function A.MiaPickupTarget(text, compound)
    local line = tostring(text or ""):match("^%s*(.-)%s*$"):gsub("%?%s*$", "")
    if line:find("[?;\r\n|]") then return nil end
    local lower
    line, lower = pickupCourtesy(line)
    local hull, body = pickupAssignment(lower)
    local assigned
    if body then
        assigned = pickupShipCode(hull) or ""
        line, lower = line:sub(body), lower:sub(body)
    end
    local _, last = lower:find("^rescue%s+")
    local isPickup = not last
    if isPickup then _, last = lower:find("^pick%s+up%s+") end
    if not last and (compound or assigned) then
        _, last = lower:find("^recover%s+")
        if not last then _, last = lower:find("^retrieve%s+") end
    end

    local target
    if last then
        target = line:sub(last + 1)
    else
        -- A separated "pick ... up" still identifies exactly one requested object.
        local first, particle, after = lower:match("^pick%s+().+()%s+up%f[%A]()")
        if not first then return nil end
        target = line:sub(first, particle - 1) .. line:sub(after)
    end
    target = target:gsub("[%.!%s]+$", "")
    local words = target:lower()
    local report = words:find("[,%.]?%s+and%s+then%s+report back$")
        or words:find("[,%.]?%s+then%s+report back$")
        or words:find("[,%.]?%s+and%s+report back$")
    if report then target = target:sub(1, report - 1) end
    target = trimPickupCourtesy(target)
    -- A second sentence can identify the suit, but cannot add another instruction.
    local lowerTarget = target:lower()
    local factStart, pronoun, suitId = lowerTarget:match("()[%.!]%s+([a-z]+) suit is%s+([a-z][a-z][a-z]%-%d%d%d)$")
    if pronoun == "his" or pronoun == "her" or pronoun == "their" then
        target = trimPickupCourtesy(target:sub(1, factStart - 1))
    else
        suitId = nil
    end
    lowerTarget = target:lower()
    if target:find("[,.!]") or lowerTarget:find("%f[%a]then%f[%A]")
        or lowerTarget:find("%s+and%s+") then return nil end

    local rescuer
    target, rescuer = pickupRescuer(target)
    if assigned then
        rescuer = (not rescuer or rescuer == assigned) and assigned or ""
    end
    lowerTarget = target:lower()
    local first, lastPlace = lowerTarget:find("%s+in%s+")
    if not first then first, lastPlace = lowerTarget:find("%s+from%s+") end
    local sector
    if first then
        sector = target:sub(lastPlace + 1)
        target = target:sub(1, first - 1)
    end
    local name = target:lower()
    local collective = name:gsub("^all%s+", ""):gsub("^any%s+", ""):gsub("^the%s+", ""):gsub("^our%s+", "")
    collective = collective:gsub("^nearby%s+", ""):gsub("%s+nearby$", ""):gsub("%s+here$", "")
    collective = collective:match("^(.-)%s+around%s+") or collective:match("^(.-)%s+near%s+")
        or collective:match("^(.-)%s+within%s+") or collective
    if name == "" then return nil end
    if not rescuer and AREA_PICKUP_WORDS[collective] then
        local place = (sector or ""):lower()
        if place == "this sector" or place == "the current sector" or place == "current sector" then sector = nil end
        return nil, sector, nil, nil, nil, true
    end
    local cargo = collective:gsub("^dropped%s+", ""):gsub("^floating%s+", ""):gsub("^loose%s+", "")
    if isPickup and not suitId and CARGO_PICKUP_OBJECTS[cargo] then
        if assigned then return nil, sector, nil, nil, "" end
        if rescuer then return nil end
        return nil, sector, nil, true
    end
    if rescuer and not suitId and (collective == "survivors" or collective == "pilots" or collective == "crew"
        or collective == "escape pods" or collective == "space suits" or collective == "spacesuits") then
        return nil, sector, nil, nil, rescuer
    end

    local code = name:match("^suit%s+([a-z][a-z][a-z]%-%d%d%d)$")
    return code and code:upper() or target, sector, suitId and suitId:upper(), nil, rescuer
end

-- Mark conditions before order parsing so a comma or "then" cannot turn a prerequisite into an order.
local PICKUP_CONDITIONS = {"if", "unless", "until", "after", "once", "when", "before", "provided", "assuming", "upon"}

local function pickupPrerequisite(text, leading)
    local clause = text:gsub("%f[%a]at%s+once%f[%A]", "")
    for _, marker in ipairs(PICKUP_CONDITIONS) do
        if clause:find((leading and "^" or "%f[%a]") .. marker .. "%f[%A]") then return true end
    end
    return false
end

local function mentionsRescue(text)
    return text:find("%f[%a]rescue[d]?%f[%A]") or text:find("%f[%a]rescuing%f[%A]")
end

local function mentionsPickup(text)
    return mentionsRescue(text) or text:find("%f[%a]pick%s+up%f[%A]") or text:find("%f[%a]picked%s+up%f[%A]")
        or text:find("%f[%a]picking%s+up%f[%A]") or text:find("%f[%a]pickup%f[%A]")
end

local function mentionsCustody(text)
    return text:find("%f[%a]pick%s+[^.,;!?|\r\n]+%s+up%f[%A]")
        or text:find("%f[%a]picked%s+[^.,;!?|\r\n]+%s+up%f[%A]")
        or text:find("%f[%a]picking%s+[^.,;!?|\r\n]+%s+up%f[%A]")
        or text:find("%f[%a]recovering%f[%A]") or text:find("%f[%a]retrieving%f[%A]")
        or text:find("%f[%a]recover%f[%A]") or text:find("%f[%a]recovered%f[%A]") or text:find("%f[%a]retrieve[d]?%f[%A]")
        or text:find("%f[%a]aboard%f[%A]") or text:find("%f[%a]on%s*board%f[%A]")
        or text:find("%f[%a]in%s+the%s+hold%f[%A]")
end

local function activeRescueClause(lower)
    if lower:match("^thanks%s+for%s+") or lower:match("^thank%s+you%s+for%s+") then return false end
    local past = lower:match("^%a+%s+last%s+rescue%s+(%a+)")
    if past == "went" or past == "was" or past == "succeeded" or past == "failed" then return false end
    if mentionsRescue(lower) then return true end
    if not (mentionsPickup(lower) or mentionsCustody(lower)) then return false end
    if lower:find("%f[%a]pilots?%f[%A]") or lower:find("%f[%a]survivors?%f[%A]")
        or lower:find("%f[%a]suits?%f[%A]") or lower:find("%f[%a]adrift%f[%A]")
        or lower:find("%f[%a]escape%s+pods?%f[%A]") then return true end
    local padded = " " .. lower .. " "
    for _, m in ipairs(A._mia and A._mia.list or {}) do
        local name = tostring(m.name or "")
        if m.state == "adrift" and name ~= "" and padded:find(A.PhraseNorm(name), 1, true) then return true end
    end
    return false
end

-- Check each clause so a remark about a past rescue does not gate a fresh ordinary order.
function A.MiaRescueCue(text)
    for _, part in ipairs(A.PhraseSegmentsRaw(A.PhraseNorm(text))) do
        local _, clause = pickupCourtesy(table.concat(part.w, " "))
        if activeRescueClause(clause) then return true end
    end
    return false
end

-- Reuse the player's existing addressed letters, never a model-selected native order.
local LETTER_LEAD = {
    take = true, carry = true, deliver = true, bring = true, send = true, get = true,
    pass = true, relay = true, give = true, tell = true,
}
function A.MiaRescueLetters(text, proposed)
    local _, directive = pickupCourtesy(tostring(text or ""):match("^%s*(.-)%s*$"))
    if not LETTER_LEAD[directive:match("^(%a+)%s+")] and not directive:match("^go%s+find%s+") then return {} end
    local letters = A.CourierOrderTexts and A.CourierOrderTexts(text) or {}
    local kept = {}
    for _, step in ipairs(proposed or {}) do
        local letter = letters[#kept + 1]
        if letter and step.verb == "message" then
            kept[#kept + 1] = {verb = "message", to = letter.to, text = letter.text}
        end
    end
    return kept
end

function A.MiaCompoundPickupParts(text)
    local raw = tostring(text or "")
    local lower = raw:lower()
    if not A.PhraseSegmentsRaw or raw:match("^%s*[\"']")
        or not (mentionsPickup(lower) or mentionsCustody(lower)) then return end
    raw = raw:gsub("%f[%a][Aa][Nn][Dd]%f[%A]", " , ")
        :gsub("%f[%a][Tt][Hh][Ee][Nn]%f[%A]", " , then ")
        :gsub("[;\r\n|]+", " . "):gsub("([.,!?])", " %1 "):gsub(" ! ", " . ")
    local parts, lastPickup, conditionalSentence, independentNext, address = {}, nil, nil, nil, nil
    for _, part in ipairs(A.PhraseSegmentsRaw(raw)) do
        local words = table.concat(part.w, " ")
        local tail = words:lower()
        local sequence = tail:match("^then%s+()")
        if sequence then words, tail = words:sub(sequence), tail:sub(sequence) end
        local previous = parts[#parts]
        if previous and previous.sentence == part.s and tail == "please" then
            previous.text = previous.text .. ", please"
        elseif (tail == "captain" or tail == "please") and part.d == "," then
            address = (address or "") .. words .. ", "
        elseif lastPickup and tail:match("^%a+ suit is %a%a%a%-%d%d%d$") then
            lastPickup.text = lastPickup.text .. ". " .. words
            lastPickup.sentence = part.s
        elseif tail == "either way" or tail == "regardless" or tail == "separately" then
            independentNext = part.s
        elseif tail ~= "report back" then
            local start = tail:match("^either way%s+()") or tail:match("^regardless%s+()")
                or tail:match("^separately%s+()")
            local stop = tail:find("%s+either way$") or tail:find("%s+regardless$")
                or tail:find("%s+regardless of the rescue outcome$") or tail:find("%s+even if the pickup fails$")
            local whether, outcome = tail:match("()%s+whether or not%s+(.+)$")
            if not stop and whether and not pickupPrerequisite(outcome)
                and (mentionsPickup(outcome) or mentionsCustody(outcome)) then stop = whether end
            local independent = start or stop or independentNext == part.s
            words = words:sub(start or 1, stop and stop - 1 or -1)
            tail = words:lower()
            local _, command = pickupCourtesy(tail)
            local _, assignment = pickupAssignment(command)
            local normalized = A.PhraseNorm(assignment and command:sub(assignment) or command)
            local directive = normalized:match("^%s*(.-)%s*$"):gsub("^only%s+", "")
            local negative = directive:match("^do not%s+()") or directive:match("^not%s+()")
                or directive:match("^never%s+()") or directive:match("^avoid%s+()")
            local condition = negative or pickupPrerequisite(tail)
            local custody = condition and (mentionsPickup(tail) or mentionsCustody(tail))
            if condition then conditionalSentence = part.s end
            local step = {text = (address or "") .. words, independent = independent, sentence = part.s,
                conditional = condition or (conditionalSentence == part.s and not independent),
                blockedPickup = custody and (negative or pickupPrerequisite(directive, true)),
                negatedPickup = custody and negative and forbiddenPickup(directive:sub(negative)),
                followsPickup = sequence and lastPickup ~= nil}
            address = nil
            parts[#parts + 1] = step
            independentNext = nil
            local name, _, _, _, rescuer, area = A.MiaPickupTarget(step.text, true)
            if not step.conditional and (name or rescuer or area) then lastPickup = step end
        end
    end
    if #parts > 1 or (#parts == 1 and parts[1].conditional) then return parts end
end

function A.RescueState(seed)
    for i = #A._mia.list, 1, -1 do
        local m = A._mia.list[i]
        if m.seed == tostring(seed) then return m.reliefRescue end
    end
end

function A.RescueCallData(data)
    if type(data) ~= "table" or type(data.seed) ~= "string" or not data.seed:match("^%-?%d+$")
        or type(data.nonce) ~= "string" or not data.nonce:match("^r%d+$") then return end
    local offer = A.RescueState(data.seed)
    if A.TuneGet and A.TuneGet("m_rescue") == 1 and rescueOfferOpen(offer, data.nonce) then
        return { seed = data.seed, nonce = data.nonce }
    end
end

function A.RescueBindCall(ctx, data)
    ctx._rescueOffer = A.RescueCallData(data)
    if ctx._rescueOffer then ctx._rescueOffer.caller = tostring(ctx.npc_seed or ctx.seed or "") end
    return ctx._rescueOffer ~= nil
end

-- This officer learned the loss report on this call. Do not give every
-- captain the MIA register as intelligence about a remote sector.
local function offeredLoss(ctx)
    local offer = ctx and ctx._rescueOffer
    if not offer or offer.caller == "" or offer.caller ~= tostring(ctx.npc_seed or ctx.seed or "")
        or not A.RescueCallData(offer) then return end
    for _, m in ipairs(A._mia.list) do
        if m.seed == offer.seed and m.state == "adrift" and m.reach ~= false
            and m.reliefRescue and m.reliefRescue.nonce == offer.nonce then return m end
    end
end

function A.RescueLossBrief(ctx)
    local m = offeredLoss(ctx)
    if not m then return "" end
    local place = tostring(m.sector or "")
    local n = tonumber(m.hostn)
    local attacker = ""
    if m.lossId and m.lossId ~= "" and A.LossKiller then
        for _, loss in ipairs(A._mia.losses or {}) do
            if loss.id == m.lossId and loss.sector == place then
                local killer = A.LossKiller(loss)
                if killer ~= "" then attacker = " The ship was lost" .. killer .. "." end
                break
            end
        end
    end
    local sighting = place ~= "" and n and n > 0 and (" At the loss, " .. n .. " hostile ships were reported in "
        .. place .. ". Their current presence is unconfirmed.") or ""
    return "\nRESCUE OFFER OPEN: " .. tostring(m.name or "the pilot") .. " is adrift"
        .. (place ~= "" and (" in " .. place) or "") .. "." .. sighting .. attacker
        .. " Rescue still needs the Commander's decision. Do not report that a rescue ship was sent."
end

function A.RescueThreatSector(ctx, text)
    if not (ctx and ctx._rescueOffer) or tonumber(ctx.hostn) ~= 0 then return end
    local m = offeredLoss(ctx)
    if not m or not tonumber(m.hostn) or tonumber(m.hostn) <= 0 or not m.sector or m.sector == "" then return end
    -- Only resolve a reference to the reported threats. An explicit sector,
    -- a different task, a question, or a negative order is never rewritten.
    local line = tostring(text or ""):lower():gsub("%s+", " "):gsub("[.!%s]+$", "")
    local reference = false
    for clause in line:gsub("%f[%a]and%f[%A]", ","):gmatch("[^,;]+") do
        clause = clause:match("^%s*(.-)%s*$")
        if clause == "engage the threats" or clause == "engage those threats" or clause == "engage the reported hostiles" then
            reference = true
        elseif clause ~= "get on it" and clause ~= "fix this problem" and clause ~= "do whatever it takes" then return end
    end
    if reference then return m.sector end
end

function A.RescuePendingReply(ctx, reply)
    local offer = ctx._rescueOffer
    if not offer or not reply then return reply end
    return function(ok, words, ...)
        local m = ok and ctx._rescueOffer == offer and offeredLoss(ctx)
        if m and type(words) == "string" then
            words = words .. "\n[Rescue decision pending for " .. tostring(m.name or "the pilot")
                .. ". Reply 'send the rescue craft' or 'decline the rescue'.]"
        end
        return reply(ok, words, ...)
    end
end

local RESCUE_ANSWER = {
    yes = true, aye = true, confirm = true, ["go ahead"] = true, ["do it"] = true,
    ["send the rescue craft"] = true, ["send the rescue ship"] = true,
    ["yes, send the rescue craft"] = true, ["yes, send the rescue ship"] = true,
    no = false, decline = false, ["decline the rescue"] = false, ["no thanks"] = false, ["hold off"] = false,
    ["do not send the rescue craft"] = false, ["do not send the rescue ship"] = false,
}

function A.RescueConsentLine(text, ctx, reply)
    local offer = ctx._rescueOffer
    if not offer then return false end
    local line = tostring(text or ""):lower():match("^%s*(.-)%s*$"):gsub("[.!]+$", "")
    local answer = RESCUE_ANSWER[line]
    -- After an intervening question, a bare "yes" could approve something else.
    if answer == nil or (offer.namedAnswer and not line:find("rescue", 1, true)) then
        if offeredLoss(ctx) then offer.namedAnswer = true else ctx._rescueOffer = nil end
        return false
    end
    local stillOpen = offeredLoss(ctx) ~= nil
    ctx._rescueOffer = nil
    if (not stillOpen or not resolveRescueOffer(offer.seed, offer.nonce, not answer, reply)) and reply then
        reply(true, "That rescue offer is no longer open.")
    end
    return true
end

local function rescueReply(result)
    if result.state == "dispatched" then
        return result.shipName ~= "" and ("The rescue order went to " .. result.shipName .. ".") or "The rescue order was issued."
    end
    if result.state == "interrupted" then
        return result.reason ~= "" and result.reason or "The pickup was interrupted."
    end
    if result.state == "off" then return "Rescue orders are off. No ship was sent for this offer." end
    if result.state == "asked" then return "That answer did not settle the rescue offer." end
    if result.reason ~= "" then return result.reason .. " No ship was sent for this offer." end
    return "I have no confirmation that a ship was sent."
end

if RegisterEvent then
    RegisterEvent("AIChat.poll", function()
        local now = rescueClock()
        for _, m in ipairs(A._mia.list) do
            if m.reliefNotice then
                if m.state ~= "adrift" then
                    m.reliefNotice = nil
                    save()
                elseif not rescueNoticeAt[m] then
                    rescueNoticeAt[m] = now
                    askRescue(m)
                elseif now - rescueNoticeAt[m] >= RESCUE_REPLY_WAIT then
                    m.reliefNotice = nil
                    save()
                    reportAdrift(m, true)
                end
            end
            local pending = rescueConfirming[m]
            if pending and pending.reply and now - pending.at >= RESCUE_REPLY_WAIT then
                local reply = pending.reply
                pending.reply = nil
                reply(true, "I haven't received confirmation from the rescue craft.")
            end
        end
    end)

    RegisterEvent("AIChat.rescue_state", function(_, param)
        local p = {}
        for k, v in tostring(param or ""):gmatch("(%w+)=([^|]*)") do p[k] = v end
        if not RESCUE_STATES[p.state] then return end
        for _, m in ipairs(A._mia.list) do
            if m.state == "adrift" and m.seed == p.seed and m.suit == p.suit and m.reliefRescue then
                if p.state == "asked" and (not p.nonce or not p.nonce:match("^r%d+$") or not p.ship or p.ship == "") then return end
                local pending = rescueConfirming[m]
                if pending and p.answer == pending.nonce then rescueConfirming[m] = nil else pending = nil end
                rescueChecked[m] = rescueTime()
                local reason = RESCUE_REASONS[p.reason] or RESCUE_REASONS[p.state] or ""
                local result = { state = p.state, ship = p.ship or "", shipName = rescueShipName(p.ship),
                    reason = reason, nonce = p.state == "asked" and p.nonce or nil,
                    expires = p.state == "asked" and tonumber(p.expires) or nil }
                local prior = m.reliefRescue
                local changed = prior.state ~= result.state or prior.ship ~= result.ship or prior.shipName ~= result.shipName
                    or prior.reason ~= result.reason or prior.nonce ~= result.nonce or prior.expires ~= result.expires
                local notice = m.reliefNotice
                m.reliefNotice = nil
                if changed or notice then
                    m.reliefRescue = result
                    save()
                end
                if notice then reportAdrift(m, false) end
                if pending and pending.reply then pending.reply(true, rescueReply(result)) end
                return
            end
        end
    end)
    -- MD found his suit a few seconds after the loss
    function A.MiaAdrift(param, quiet)
        local p = {}
        for pair in tostring(param or ""):gmatch("([^|]+)") do
            local eq = pair:find("=", 1, true)
            if eq then p[pair:sub(1, eq - 1)] = pair:sub(eq + 1) end
        end
        if not p.seed or p.seed == "" then return end
        A.MiaHydrate()
        for _, m in ipairs(A._mia.list) do if m.seed == p.seed and m.state == "adrift" then return end end
        local m = { seed = p.seed, name = p.name, ship = p.ship, sector = p.sector, suit = p.suit, d = day(), state = "adrift", female = p.female == "1",
                    crew = (p.crew == "1") or nil,   -- CLAUDE 584: crew found adrift by a search, not an officer of the Corps
                    lossId = p.loss ~= "" and p.loss or nil,
                    hostn = tonumber(p.hostn),   -- #836 hostile ships in the sector at the loss (nil = not known)
                    reach = p.reach ~= "0" }   -- #838 the commander's comms reached that sector at the loss
        A._mia.list[#A._mia.list + 1] = m
        while #A._mia.list > 40 do table.remove(A._mia.list, 1) end
        local rescueMode = A.TuneGet and A.TuneGet("m_rescue")
        local assessment = not quiet and m.reach ~= false and (rescueMode == 1 or rescueMode == 2)
            and p.loss and p.loss:match("^%u%u%u%-%d%d%d$") and type(m.suit) == "string" and m.suit ~= "" and m.seed:match("^%-?%d+$")
        if assessment then
            m.reliefRescue = { state = "pending", ship = "", reason = "" }
            m.reliefNotice = true
            rescueNoticeAt[m] = rescueClock()
        end
        save()
        if assessment then askRescue(m) end
        -- CLAUDE 571 LOSS-ARC-1: the loss call waits for the native rescue assessment when one was requested.
        if not quiet and not assessment then reportAdrift(m, false) end
        -- his record says he was not killed with the ship
        if A.HonoursRecord and type(A._honours) == "table" then
            local rec = A.HonoursRecord("npc" .. p.seed:gsub("%-", "m"))
            if rec then rec.lost = { d = day(), ship = p.ship, sector = p.sector, eva = true }; if A.HonoursSave then A.HonoursSave() end end
        end
        log("ADRIFT " .. tostring(p.name) .. " in suit " .. tostring(p.suit) .. " (" .. tostring(p.sector) .. ")")
    end
    -- #831b the suits in the sector of a loss, from MD: the officer the census had on that ship, if one of them holds him
    RegisterEvent("AIChat.corps_eva_scan", function(_, param)
        local p = {}
        -- CLAUDE 572: the order text rides last (aic_lossarc.lua reads it) and may hold any character
        for pair in tostring(param or ""):gsub("|mtext=.*$", ""):gmatch("([^|]+)") do
            local eq = pair:find("=", 1, true)
            if eq then p[pair:sub(1, eq - 1)] = pair:sub(eq + 1) end
        end
        local who
        for _, o in ipairs(A._corpsOfficersAll or A._corpsOfficers or {}) do if o.id == p.id then who = o end end
        if not who then return end
        for rec in tostring(p.suits or ""):gmatch("([^%^]+)") do
            local sd, nm, sid, fem = rec:match("^([^~]*)~([^~]*)~([^~]*)~([^~]*)$")
            if sd and sd == tostring(who.seed) then
                A.MiaAdrift("seed=" .. sd .. "|name=" .. nm .. "|ship=" .. tostring(p.ship) .. "|sector=" .. tostring(p.sector) .. "|suit=" .. sid .. "|female=" .. fem
                    .. "|hostn=" .. tostring(p.hostn or "") .. "|reach=" .. tostring(p.reach or "1") .. "|loss=" .. p.id)
                return
            end
        end
        log("no suit holds " .. tostring(who.name) .. " after the " .. tostring(p.ship) .. " was lost - not adrift")
    end)
    -- every census: where are the adrift ones now?
    RegisterEvent("AIChat.corps_officers", function()
        A.MiaHydrate()
        local q, n = {}, 0
        local rescueMode = A.TuneGet and A.TuneGet("m_rescue")
        for _, m in ipairs(A._mia.list) do
            if m.state == "adrift" and n < 10 then
                n = n + 1
                q["s" .. n] = m.seed
                if rescueMode ~= nil and m.reliefRescue then
                    local state = m.reliefRescue.state
                    if state == "pending" then
                        askRescue(m)
                    elseif (state == "asked" or state == "dispatched") and rescueMode ~= 0 then
                        local checked = rescueChecked[m]
                        local now = rescueTime()
                        if not checked or now < checked or now - checked >= 60 then
                            rescueQueried[m] = nil
                            askRescue(m)
                        end
                    end
                end
            end
        end
        if n == 0 then return end
        q.n = n
        pcall(function() AddUITriggeredEvent("ai_influence", "corps_whereabouts", q) end)
    end)
    RegisterEvent("AIChat.corps_whereabouts", function(_, p)
        if not A.WhereParse then return end
        local found, changed = A.WhereParse(p), false
        local settled = {}   -- CLAUDE (Codex paused) 586: who this census settled - told after the loop, once where a rescue answers
        for _, m in ipairs(A._mia.list) do
            local st, text = A.MiaStep(m, found[m.seed])
            if st then
                m.state, m.dt, changed = st, day(), true
                m.reliefNotice = nil
                if m.reliefRescue then
                    m.reliefRescue = { state = st == "recovered" and "recovered" or "lost",
                        ship = found[m.seed].id or "", shipName = found[m.seed].where or "", reason = "" }
                end
                settled[#settled + 1] = { m = m, st = st, text = text, f = found[m.seed] }
                log(st:upper() .. " " .. tostring(m.name) .. ": " .. text)
                -- #836 the Scar Ribbon: he survived the loss of his ship TO THE ENEMY, and the engine recorded it (adrift, then aboard)
                if st == "recovered" and A.MiaScar then pcall(A.MiaScar, m, found[m.seed]) end
                if st == "recovered" and A.LoadCard and A.AddCardFact then
                    local tok = "npc" .. m.seed:gsub("%-", "m")
                    A.LoadCard(tok, function(card)
                        card = (type(card) == "table") and card or A.NewCard()
                        A.AddCardFact(card, ("I was lost with the " .. tostring(m.ship) .. " in " .. tostring(m.sector) .. ", drifted in my suit, and was"
                            .. " brought back aboard " .. tostring(found[m.seed].where) .. "."):sub(1, 300), "game_observed", 11, "career")
                        A.StoreCard(tok, card)
                    end)
                end
            end
        end
        -- CLAUDE (Codex paused) 586 LOSS-ARC-1: the captain who went reports ONCE (aic_lossarc.lua); whoever that report did not
        -- take is told as before. #838 RECOVERED travels with the ship that took him aboard; FALLEN of one the commander never
        -- heard was adrift stays unknown to him (MISSING, no word) until a search learns it - the census is the engine's, not
        -- the commander's eyes
        local told
        if #settled > 0 and A.LossRescueOutcome then
            local okO, r = pcall(A.LossRescueOutcome, settled)
            told = (okO and type(r) == "table") and r or nil
        end
        for _, x in ipairs(settled) do
            if not (told and told[x.m]) then
                if x.st == "recovered" then
                    comm("RECOVERED - " .. tostring(x.m.name), x.text, "normal", x.f and x.f.id or "")
                elseif x.m.reach ~= false then
                    comm("FALLEN - " .. tostring(x.m.name), x.text, "high", "")
                end
            end
        end
        if A.LossRescueWatch then pcall(A.LossRescueWatch) end   -- people still adrift whose ship has stopped picking up
        if changed then save() end
    end)
end
-- #835 a write before the stored register is read is held until it is (#781; the register and the loss log share one card)
if A.GuardStore then A.GuardStore(TOKEN, save, A.MiaHydrate) end
log("aic_mia.lua loaded")
