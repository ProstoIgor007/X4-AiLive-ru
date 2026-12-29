-- ============================================================================================
-- AI INFLUENCE - OPERATIONS HAVE NAMES AND KINDS (#755, SPEC-754 phase 1, GH #57)
--
-- Ken, 2026-10-24, on the first tracked operation ("Operation: Xiaowen Jackson"): "The operations need to be given a
-- name, we need to come up with a way to differentiate between a mission, an operation, a campaign etc ... there's
-- direct actions, logistics etc ... using NATO standards, and put an x4/space sim spin on it."
--
-- An officer's phased plan IS an operation (SPEC-754: campaign > operation > mission > task). It gets:
--  * a CODENAME, two words in capitals (the US NICKA practice: two unclassified words, never revealing the operation,
--    never offensive, never "operation/exercise/project"). The player's own name wins ("Operation IRON LEDGER" in his
--    order); else the officer proposes one in the same reply (plan.operation); else - or when his fails validation -
--    code composes one from his faction's word block (floor model: the operation is ALWAYS named).
--  * a KIND, derived by code from its tasks (AJP-3's offensive/defensive/stability/enabling groups, the sustainment
--    joint function, and AJP-3.5's direct action / special reconnaissance): Strike, Raid, Defence, Security, Escort,
--    Reconnaissance, Sustainment, Deployment, Direct action.
-- The plan carries it in front - "OPERATION IRON LEDGER (Sustainment) // INTENT: ..." - so every reader (his prompt,
-- his reviews, the FLEET tab, the Mission Manager entry #753) sees the same name. A review keeps it.
-- ============================================================================================

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][OPS] " .. tostring(m)) end end

-- each faction's own lexicon, so the name says whose operation it is (SPEC-754 s4)
A.OP_WORDS = {
    player  = { { "IRON", "SILENT", "AMBER", "COLD", "BRIGHT", "IVORY", "NORTHERN", "LONG", "HOLLOW", "STEEL", "SCARLET", "PALE" },
                { "LEDGER", "VIGIL", "ANVIL", "LANTERN", "HARBOR", "TALON", "MERIDIAN", "COMPASS", "BULWARK", "ORCHARD", "SPARROW", "BEACON" } },
    argon   = { { "FEDERAL", "STEADFAST", "FRONTIER", "IRON", "BLUE", "UNION", "BRAVE", "NORTHERN" },
                { "BULWARK", "VIGIL", "MERIDIAN", "SHIELD", "CHARTER", "RAMPART", "STANDARD", "GUARDIAN" } },
    antigone = { { "FREE", "OPEN", "BRIGHT", "FIRST", "RISING", "NEW" }, { "DAWN", "COVENANT", "ACCORD", "HORIZON", "HAVEN", "BANNER" } },
    terran  = { { "SOLAR", "ORION", "TITAN", "LUNAR", "SOLSTICE", "MARTIAN", "EARTHBOUND", "CERES" },
                { "GATEKEEPER", "SENTINEL", "PROMETHEUS", "AEGIS", "LANCE", "MERIDIAN", "WARDEN", "ODYSSEY" } },
    teladi  = { { "SUNWARM", "GOLDEN", "PATIENT", "PROFITABLE", "SCALED", "BASKING", "PRUDENT", "SUNLIT" },
                { "LEDGER", "DIVIDEND", "MARGIN", "ACCOUNT", "LIZARD", "INTEREST", "BARGAIN", "TREASURY" } },
    paranid = { { "HOLY", "TRIUNE", "EXALTED", "PIOUS", "RADIANT", "SACRED", "ETERNAL", "DIVINE" },
                { "TRINITY", "DOGMA", "PONTIFEX", "CATECHISM", "PRIESTHOOD", "REVELATION", "ORACLE", "CANON" } },
    holyorder = { { "HOLY", "PIOUS", "SACRED", "PURE" }, { "CRUSADE", "VIGIL", "PENANCE", "DOGMA" } },
    split   = { { "BURNING", "SAVAGE", "BLOODED", "SCARLET", "HOWLING", "IRON", "PROUD", "FERAL" },
                { "EMBERFANG", "RAZOR", "HOWL", "CLAW", "BLADE", "PYRE", "TALON", "SKULL" } },
    freesplit = { { "FREE", "BURNING", "PROUD", "WILD" }, { "FANG", "PYRE", "CLAW", "HOWL" } },
    boron   = { { "DEEP", "GENTLE", "TIDAL", "AZURE", "QUIET", "FLOWING", "CORAL", "MISTY" },
                { "TIDE", "CURRENT", "REEF", "LAGOON", "SHOAL", "RIPPLE", "ESTUARY", "SWELL" } },
}
A.OP_WORDS_DEFAULT = A.OP_WORDS.player

-- never in a codename (NICKA: not "operation/exercise/project"; never revealing: no faction or race names)
local BANNED = { operation = true, exercise = true, project = true, xenon = true, khaak = true, kha = true, argon = true, teladi = true,
                 paranid = true, split = true, boron = true, terran = true, pirate = true, pirates = true, scaleplate = true,
                 antigone = true, hatikvah = true, yaki = true, riptide = true, vigor = true, player = true, death = true, kill = true,
                 murder = true, genocide = true, rape = true }

-- pure: the codename a player gave in his own words ("Operation IRON LEDGER", "operation iron ledger")
function A.OpNameFromPlayer(text)
    local a, b = tostring(text or ""):match("[Oo][Pp][Ee][Rr][Aa][Tt][Ii][Oo][Nn]%s+([%a]+)%s+([%a]+)")
    if not a then return nil end
    local n = (a .. " " .. b):upper()
    return A.OpNameValid(n, "") and n or nil
end

-- pure: the codename already on a plan ("OPERATION IRON LEDGER (...) //")
function A.OpNameIn(plan)
    return tostring(plan or ""):match("^OPERATION%s+(%u+%s+%u+)")
end
function A.OpKindIn(plan)
    return tostring(plan or ""):match("^OPERATION%s+%u+%s+%u+%s+%(([^%)]+)%)")
end

-- pure: is a proposed codename acceptable? two words, 3-12 letters each, not banned, not revealing (no word of the plan)
function A.OpNameValid(name, plan)
    local a, b = tostring(name or ""):upper():match("^%s*(%a+)%s+(%a+)%s*$")
    if not a or a == b or #a < 3 or #b < 3 or #a > 12 or #b > 12 then return false end
    if BANNED[a:lower()] or BANNED[b:lower()] then return false end
    local low = " " .. tostring(plan or ""):lower():gsub("[^%a]", " ") .. " "
    if low:find(" " .. a:lower() .. " ", 1, true) or low:find(" " .. b:lower() .. " ", 1, true) then return false end
    return true
end

-- pure: a codename from the faction's word block, stable for the same seed, never one already in use
function A.OpNameCompose(fac, seed, taken)
    local W = A.OP_WORDS[tostring(fac or ""):lower()] or A.OP_WORDS_DEFAULT
    local h = 0
    local s = tostring(seed or "")
    for i = 1, #s do h = (h * 33 + s:byte(i)) % 1000003 end
    taken = taken or {}
    for k = 0, #W[1] * #W[2] - 1 do
        local i = ((h + k) % #W[1]) + 1
        local j = ((math.floor(h / 7) + k * 3) % #W[2]) + 1
        local n = W[1][i] .. " " .. W[2][j]
        if W[1][i] ~= W[2][j] and not taken[n] then return n end
    end
    return W[1][1] .. " " .. W[2][1]
end

-- the kinds (SPEC-754 s3), by the words of the plan's tasks; precedence breaks a tie
local KINDS = {
    { "Direct action",  { "board", "boarding", "seize", "capture", "sabotage", "assassinat", "snatch" } },
    { "Strike",         { "attack", "strike", "destroy", "engage", "assault", "kill", "eliminate", "weapons free", "hunt" } },
    { "Raid",           { "raid", "interdict", "ambush", "harass" } },
    { "Defence",        { "defend", "defence", "defense", "protect", "hold the", "guard" } },
    { "Escort",         { "escort", "convoy", "follow" } },
    { "Reconnaissance", { "recon", "scout", "explore", "satellite", "survey", "find out", "probe", "watch" } },
    { "Security",       { "patrol", "police", "secure", "sweep", "piracy" } },
    { "Sustainment",    { "trade", "buy", "sell", "mine", "mining", "resupply", "supply", "deliver", "haul", "refuel", "restock" } },
    { "Deployment",     { "move to", "rally", "regroup", "form up", "consolidate", "redeploy", "fly to", "go to", "reposition" } },
}
-- pure: the kind of an operation, from its plan's words (nil when nothing matches)
function A.OpKind(plan)
    local low = tostring(plan or ""):lower()
    local best, bestN = nil, 0
    for _, k in ipairs(KINDS) do
        local n = 0
        for _, w in ipairs(k[2]) do
            local s = 1
            while true do
                local i = low:find(w, s, true)
                if not i then break end
                n = n + 1
                s = i + #w
            end
        end
        if n > bestN then best, bestN = k[1], n end
    end
    return best
end

-- pure: put the name and kind in front of a plan. new = the plan being stored; old = the plan he had; proposed = his own
-- codename (plan.operation); said = the player's words this turn; newOp = the player gave a NEW operation order (the old
-- name is then not carried); fac / seed for a composed name; taken = codenames already in use by other officers.
function A.OpStamp(new, old, proposed, said, newOp, fac, seed, taken)
    new = tostring(new or "")
    if new == "" then return new end
    if A.OpNameIn(new) then return new, A.OpNameIn(new), "kept" end
    local body = new
    local name = A.OpNameFromPlayer(said)
    local how = "the player's"
    if not name and not newOp and A.OpNameIn(old) then name, how = A.OpNameIn(old), "kept" end
    if not name and proposed and A.OpNameValid(proposed, body) then name, how = tostring(proposed):upper():gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " "), "the officer's" end
    if not name then name, how = A.OpNameCompose(fac, tostring(seed or "") .. body:sub(1, 40), taken), "composed" end
    local kind = A.OpKind(body) or ((not newOp) and A.OpKindIn(old)) or "Operation"
    return "OPERATION " .. name .. " (" .. kind .. ") // " .. body, name, how
end

-- live: the codenames in use right now (another officer's plan), so a composed one is never a duplicate
function A.OpNamesTaken(except)
    local t = {}
    for id, plan in pairs(A._planSeen or {}) do
        local n = A.OpNameIn(plan)
        if n and id ~= except then t[n] = true end
    end
    return t
end

-- CODEX DEC98: mission choices are intent, not another dispatcher or deterministic task organisation.
A.OP_CFG = A.OP_CFG or {}
if A.OP_CFG.menu == nil then A.OP_CFG.menu = 1 end

local function relayMode()
    -- This is the value published by MD, which also dispatches the order.
    return A.MD_TUNE and A.MD_TUNE.oprelay
end

function A.ChainedOrderMode()
    -- Published by MD from Toggles.$opchain (1 = WAITS FOR EACH STEP, 0 = ISSUES ALL AT ONCE, nil = awaiting MD).
    return A.MD_TUNE and A.MD_TUNE.opchain
end

function A.OpMissionMenu(compact)
    if tonumber(A.OP_CFG.menu) == 0 then
        return "\n\nMISSION CHOICES: choose PATROL or ATTACK when selecting a new mission."
            .. " Continue to judge the actual requirements of the mission already assigned to you."
    end
    local relay = relayMode()
    local choices
    if compact then
        choices = "\nMISSION CHOICES (intent, not order verbs): use qualified ships, real recipients, current armament and authorised orders."
            .. " RECON: follow available routes, discover unknown space by travelling, and report observations. ESCORT/CONVOY: protect the moving ship; check arrival."
            .. " DEFEND: hold a supported asset or position for the required duration. WAYPOINTS: reach and hold each leg."
            .. " STRIKE: verify effects on the authorised target. BLOCKADE: interdict observed authorised traffic; verify disruption."
            .. " Give independent units separate tasks. Check the done condition before dependent phases; timing, receipt and dispatch alone prove no result."
    else
        choices = "\n\nMISSION CHOICES (intent, not additional order verbs):"
        .. " Choose using your actual training, armament, force, standing orders and observed situation."
        .. " Compose your own assignments with the permitted order verbs and real recipients."
        .. " RECON: survey the assigned area and report what was actually learned; use only available routes"
        .. " and qualified pilots, and discover unseen places by travelling rather than inventing their names."
        .. " ESCORT/CONVOY: protect the identified moving ship while its own assigned movement takes place;"
        .. " a protection order being accepted is not evidence that the convoy arrived safely."
        .. " DEFEND: cover a known asset or supported position for the specified condition or duration."
        .. " WAYPOINTS: reach each actual destination and hold for the requested interval before the next leg."
        .. " STRIKE: act against the identified authorised target; require observed results for the end state."
        .. " BLOCKADE: cover a supported point on the approach and interdict authorised observed traffic;"
        .. " taking position is not proof that traffic was stopped or supplies denied."
        .. " Give each mission a clear done condition. An accepted order or elapsed time alone does not prove its objective."
        .. " Assign independent elements their own tasks. Keep later dependent phases pending until their prerequisites"
        .. " are actually observed. Receiving a relayed instruction and carrying it out are distinct results."
    end
    return choices .. (relay == 1 and
            ' When permitted to relay a subordinate mission, use "delegate" with its recipient and a "courier" ship ID.'
            .. ' Name one available ship near you that you command. Say the orders are on their way until delivery.'
            or relay == 0 and
            ' When permitted to relay a subordinate mission, use "delegate" with its recipient and "via":"comms".'
            .. ' Omit the courier. The receiving officer still has to carry out the mission.' or "")
end

function A.OpRelayField(order)
    if order.via ~= nil then
        return order.via == "comms" and order.courier == nil and "comms" or "-"
    end
    if order.courier == nil then return nil end
    if type(order.courier) == "string" then
        return order.courier:match("^%u%u%u%-%d%d%d$") or "-"
    end
    return "-"
end

-- The native courier owns contact and custody. Lua supplies only the current corps relationship.
function A.OpRelayContact(wire)
    if type(wire) ~= "string" or not (A.AuthReviewContext and A.AuthChainUnder and A.ResolveNpcToken
        and A._corps and A._corpsOfficersAll and AddUITriggeredEvent) then return end
    local fields = {}
    for k, v in wire:gmatch("(%w+)=([^|]+)") do fields[k] = v end
    local serial, attempt = tonumber(fields.serial), tonumber(fields.attempt)
    if not fields.key or not fields.key:match("^%$c%u%u%u%-%d%d%d$") or not serial or not attempt
        or serial < 1 or attempt < 1 or serial % 1 ~= 0 or attempt % 1 ~= 0
        or not fields.issuer or not fields.seed or not fields.target or not fields.tseed then return end
    local ctx = A.AuthReviewContext({ cmdid = fields.issuer, cmdrseed = fields.seed })
    local target = A.ResolveNpcToken({ seed = fields.tseed })
    local chain = 0
    if ctx then
        for _, officer in ipairs(A.AuthChainUnder(ctx)) do
            if officer.id == fields.target and officer.tok == target and officer.reports > 0 then
                chain = 1
                break
            end
        end
    end
    AddUITriggeredEvent("ai_influence", "relay_contact",
        { key = fields.key, serial = serial, attempt = attempt, chain = chain })
end

-- CODEX DEC98: typed phase transitions are proposals. The native mission owner
-- A task reference is phase-local. Invalid explicit tags fail native admission.
local function taskLabel(s)
    return type(s) == "string" and #s <= 24 and s:match("^[a-z][a-z0-9_-]*$") and s or nil
end

function A.OpTaskField(order)
    if order.task == nil then return nil end
    local phase, label = tostring(order.task):match("^([1-8]):(.+)$")
    if phase and taskLabel(label) then return phase .. ":" .. label end
    return "-"
end

-- A saved order is a bounded copy of the selected adapter's arguments.
-- Actor, verb and task key are held and projected separately by the mission owner.
local SAVED_VERBS = { hold = true, patrol = true, goto_sector = true, move_to = true, dock = true, escort = true, delegate = true }
local function relayInstruction(value)
    return type(value) == "string" and #value <= 220 and value:find("%S") and not value:find("[%c|]") and value or nil
end

local function savedArgs(o, verb)
    if type(o) ~= "table" or not SAVED_VERBS[verb] or o.standing then return nil end
    if verb == "delegate" then
        local text, courier = relayInstruction(o.text), A.OpRelayField(o)
        if not text or not courier or courier == "-" then return nil end
        if courier == "comms" then return { text = text, via = "comms" } end
        return { text = text, courier = courier }
    end
    local args = {}
    for _, k in ipairs({ "sector", "target" }) do
        local v = o[k]
        if v ~= nil then
            if type(v) ~= "string" or #v > (k == "sector" and 40 or 60) or v:find("[%c|]") then return nil end
            args[k] = v
        end
    end
    for _, k in ipairs({ "until", "radius" }) do
        local v = o[k]
        if v ~= nil then
            local low, high = 1, 150
            if k == "until" then low, high = 5, 120 end
            if type(v) ~= "number" or v % 1 ~= 0 or v < low or v > high then return nil end
            args[k] = v
        end
    end
    if verb == "goto_sector" and (not args.sector or args.sector == "") then return nil end
    if (verb == "dock" or verb == "escort" or verb == "move_to") and (not args.target or args.target == "") then return nil end
    return args
end

local function encodeSavedOrder(order, verb)
    local args = savedArgs(order, verb)
    if not args or not (AIC_HTTP and AIC_HTTP.json and A.B64Encode) then return nil end
    local json = AIC_HTTP.json()
    if not json or not json.encode then return nil end
    local ok, raw = pcall(json.encode, args)
    if not ok or type(raw) ~= "string" or #raw > 320 then return nil end
    return A.B64Encode(raw)
end

function A.OpSavedReview(f)
    if f.opdrafts == nil or f.opdrafts == "" or tostring(f.opstate) ~= "1" then return nil end
    local phase, count = tonumber(f.opphase), tonumber(f.opcount)
    if not phase or not count or phase % 1 ~= 0 or count % 1 ~= 0 or phase < 1 or phase >= count or count > 8 then return nil end
    if tostring(f.mid or "") == "" or tostring(f.cmdrseed or "") == "" or not tonumber(f.prrev) then return nil end
    if #f.opdrafts > 4000 or not (A.B64Decode and AIC_HTTP and AIC_HTTP.json) then return nil end
    local json = AIC_HTTP.json()
    if not json or not json.decode then return nil end
    local orders, seen, consumed = {}, {}, 0
    for row in f.opdrafts:gmatch("([^;]+);") do
        consumed = consumed + #row + 1
        local task, who, verb, blob = row:match("^([1-8]:[a-z][a-z0-9_-]*),([A-Z]+%-%d+),([a-z_]+),([A-Za-z0-9+/=]+)$")
        if not task or seen[task] or #orders >= 8 or task:sub(1,1) ~= tostring(phase + 1) or #blob > 428 or #blob % 4 ~= 0 then return nil end
        local ok, data = pcall(json.decode, A.B64Decode(blob))
        local order = ok and savedArgs(data, verb)
        if not order then return nil end
        order.task, order.who, order.verb = task, who, verb
        seen[task] = true
        orders[#orders + 1] = order
    end
    if consumed ~= #f.opdrafts or #orders == 0 then return nil end
    return { phase_done = true, orders = orders }
end

-- The mission menu governs what an officer chooses, independently of a player's numbered order.
-- Ordinary orders keep their native queue.
function A.OpCaptainPhaseBrief(text)
    if not A.PlanFromOrderText or not A.PlanFromOrderText(text) then return nil end
    local relay = relayMode()
    return ' FOR THIS NUMBERED OPERATION, the phase boundaries override ordinary queue examples.'
        .. ' Record all requested phases in "plan.phases", but dispatch only the first active phase.'
        .. ' Keep the later phases pending. If every phase has a supported end condition, put a'
        .. ' "conditions" list on each phase. For observed arrival use'
        .. ' {"kind":"at_sector","who":"self","sector":"<exact known sector>"}; for the end of one'
        .. ' specific finite order use {"kind":"order_finished","task":"hold-watch","who":"self","verb":"hold"}.'
        .. ' Use "self" or one ship ID from your command. Give each finish task a distinct short lowercase'
        .. ' key per phase. On its matching active order use "task":"1:hold-watch" (phase number, colon, key),'
        .. ' the same ship and verb, and finite timing when required. Never give a task key to a group.'
        .. ' For timed defense of a station or position, use "kind":"defense_elapsed", "verb":"hold"'
        .. ' and "minutes":5 in that condition. Use the same duration in the order\'s "until".'
        .. ' Put the exact known sector in "sector" on both the condition and the order.'
        .. ' To defend a station, put its unique known station ID in "target" on both; omit it for'
        .. ' a position defense. If the location is unconfirmed, keep the task pending.'
        .. ' For an assigned convoy, first use "kind":"escort_ready","verb":"escort" with the escort'
        .. ' as "who" and the exact transport ship ID as "transport". In the live escort order, target'
        .. ' that same transport and use the matching task key. For the next phase use'
        .. ' "kind":"convoy_arrived","verb":"goto_sector" with the transport as "who", the destination'
        .. ' as "sector", and the earlier full task key as "escort_task". Save the move with'
        .. ' "order":{"sector":"<same exact known sector>"} and keep it out of live orders.'
        .. ' For a timed waypoint use "kind":"waypoint_elapsed","verb":"goto_sector", an exact known'
        .. ' "sector", and "minutes" (5 to 120). An optional "target" names an exact station in that'
        .. ' sector. Use the same sector, target and minutes ("until") in its order. Put a separate'
        .. ' waypoint in each phase, and save every later order with those same fields.'
        .. ((relay == 0 or relay == 1) and
            ' To wait for a written order to reach an officer, use "kind":"relay_delivered","verb":"delegate",'
            .. ' the receiving ship ID as "who" and the exact short "instruction".'
            .. (relay == 1 and ' Put the courier ship ID in "courier" in the condition and its delegate order.'
                or ' Put "via":"comms" in the condition and its delegate order. Omit the courier.')
            .. ' The order uses the same instruction as "text". Save later relays with the same fields.'
            .. ' Receipt completes this condition; the assigned mission still has to be carried out.' or "")
        .. ' For a later finite hold, patrol, move, dock or escort you can save the order in its'
        .. ' finish condition as "order":{"sector":"<exact known sector>","until":5}. Use only'
        .. ' the applicable sector, target, duration and radius fields. Keep it out of live orders.'
        .. ' If any phase needs a signal or an unsupported condition, keep the plan in prose with its'
        .. ' actual conditions and withhold that action. An order ending does not prove a wider objective.'
        .. ' Describe later work as pending and keep JSON fields out of your spoken reply.'
end

-- Flat scalars cross the established UI->MD bridge. Native code binds real actors;
-- a malformed typed request stays typed/unknown rather than gaining legacy authority.
function A.OpPlanFields(plan, p)
    if type(plan) ~= "table" or type(plan.phases) ~= "table" then return end
    local typed = false
    for _, ph in ipairs(plan.phases) do
        if type(ph) == "table" and ph.conditions ~= nil then typed = true end
    end
    if not typed then return end
    p.opv, p.opn, p.opgc = 1, #plan.phases, 0
    if p.opn < 1 or p.opn > 8 then p.opn, p.opbad = 0, 1 return end
    local function scalar(v)
        if type(v) ~= "string" then return "" end
        return v:gsub("|", "/"):gsub("%s+", " "):sub(1, 120)
    end
    local i = 0
    for phase, ph in ipairs(plan.phases) do
        local goals = type(ph) == "table" and ph.conditions
        if type(goals) ~= "table" or #goals < 1 or #goals > 8 then
            p.opbad = 1
        else
            local taskKeys = {}
            for _, goal in ipairs(goals) do
                i = i + 1
                p["opp" .. i] = phase
                if type(goal) ~= "table" then p.opbad = 1 else
                    p["opk" .. i] = scalar(goal.kind)
                    p["opw" .. i] = goal.who == nil and "self" or scalar(goal.who)
                    p["ops" .. i] = scalar(goal.sector)
                    if goal.kind == "order_finished" or goal.kind == "defense_elapsed"
                        or goal.kind == "escort_ready" or goal.kind == "convoy_arrived"
                        or goal.kind == "waypoint_elapsed" or goal.kind == "relay_delivered" then
                        local label = taskLabel(goal.task)
                        local verb = type(goal.verb) == "string" and goal.verb:match("^[a-z][a-z_]*$") and #goal.verb <= 24
                        if not label or not verb or taskKeys[label] then p.opbad = 1 end
                        if label then taskKeys[label] = true end
                        p["opid" .. i] = label and tostring(phase) .. ":" .. label or ""
                        p["opbv" .. i] = verb and goal.verb or ""
                        if goal.kind == "defense_elapsed" or goal.kind == "waypoint_elapsed" then
                            local minutes = goal.minutes
                            local timedVerb = goal.kind == "defense_elapsed" and "hold" or "goto_sector"
                            if goal.verb ~= timedVerb or type(minutes) ~= "number" or minutes % 1 ~= 0 or minutes < 5 or minutes > 120 then
                                p.opbad = 1
                            else
                                p["opmins" .. i] = minutes
                            end
                        end
                        if goal.kind == "relay_delivered" then
                            local courier, recipient = A.OpRelayField(goal), A.OpRelayField({courier=goal.who})
                            local instruction = relayInstruction(goal.instruction)
                            if goal.verb ~= "delegate" or not instruction or not recipient or recipient == "-"
                                or not courier or courier == "-" or courier == recipient then
                                p.opbad = 1
                            else
                                p["oprc" .. i] = courier
                                p["opri" .. i] = instruction
                            end
                        elseif goal.kind == "defense_elapsed" then
                            local target = goal.target
                            if p["ops" .. i] == "" or (target ~= nil and
                                (type(target) ~= "string" or #target > 24 or not target:match("^[A-Z]+%-%d+$"))) then
                                p.opbad = 1
                            else
                                p["opwp" .. i] = target or ""
                            end
                        elseif goal.kind == "waypoint_elapsed" then
                            local target = goal.target
                            if p["ops" .. i] == "" or (target ~= nil and
                                (type(target) ~= "string" or target == "" or #target > 60 or target:find("[%c|]"))) then
                                p.opbad = 1
                            elseif target then
                                p["opwp" .. i] = target
                            end
                        elseif goal.kind == "escort_ready" then
                            if goal.verb ~= "escort" or type(goal.transport) ~= "string"
                                or not goal.transport:match("^[%w]+%-[%w]+$") or #goal.transport > 24 then
                                p.opbad = 1
                            else
                                p["opcv" .. i] = goal.transport
                            end
                        elseif goal.kind == "convoy_arrived" then
                            local link = A.OpTaskField({ task = goal.escort_task })
                            if goal.verb ~= "goto_sector" or p["ops" .. i] == ""
                                or not link or link == "-" or tonumber(link:sub(1, 1)) >= phase then
                                p.opbad = 1
                            else
                                p["opce" .. i] = link
                            end
                        end
                        if phase > 1 and goal.order ~= nil then
                            local timedMatch = (goal.kind ~= "defense_elapsed" and goal.kind ~= "waypoint_elapsed")
                                or (type(goal.order) == "table" and goal.order["until"] == goal.minutes)
                            local anchorMatch = (goal.kind ~= "waypoint_elapsed" and goal.kind ~= "defense_elapsed")
                                or (type(goal.order) == "table" and goal.order.sector == goal.sector
                                    and goal.order.target == goal.target)
                            local convoyMatch = (goal.kind ~= "convoy_arrived" and goal.kind ~= "escort_ready")
                                or (type(goal.order) == "table" and
                                    ((goal.kind == "convoy_arrived" and goal.order.sector == goal.sector and not goal.order.target)
                                     or (goal.kind == "escort_ready" and goal.order.target == goal.transport)))
                            local relayMatch = goal.kind ~= "relay_delivered"
                                or (type(goal.order) == "table" and A.OpRelayField(goal.order) == A.OpRelayField(goal)
                                    and goal.order.text == goal.instruction)
                            p["opdr" .. i] = verb and timedMatch and anchorMatch and convoyMatch and relayMatch
                                and (goal.verb ~= "delegate" or goal.kind == "relay_delivered")
                                and encodeSavedOrder(goal.order, goal.verb) or "-"
                        end
                    end
                end
            end
        end
    end
    p.opgc = i
    local seen, n = {}, 0
    p.plantext = tostring(p.plantext or ""):gsub("(PHASE%s*(%d+)%s*%b()%s*)%[[^%]]+%]", function(head, number)
        number = tonumber(number)
        if number < 1 or number > p.opn or seen[number] then p.opbad = 1 end
        seen[number], n = true, n + 1
        return head .. (number == 1 and "[active]" or "[pending]")
    end)
    if n ~= p.opn then p.opbad = 1 end
end

-- CODEX DEC98: typed phase transitions are proposals. The native mission owner
-- rechecks observations; this callback cannot turn arbitrary rewritten text into authority.
function A.OpReviewFields(p, f)
    if f.opphase == nil then return true end -- genuine legacy text-only record
    local current, count = tonumber(f.opphase), tonumber(f.opcount)
    if not current or not count or count < 1 or count > 8 or current < 1 or current > count
        or current % 1 ~= 0 or count % 1 ~= 0 then return false end
    p.opphase = current
    if not p.plantext or p.plantext == "" then
        p.opnext, p.done, p.phase = current, nil, nil
        return true -- adaptation within this phase is not objective completion
    end
    local statuses, seen, nextPhase = {}, 0, nil
    local closed = { complete = true, completed = true, done = true, finished = true }
    for n, state in tostring(p.plantext):gmatch("PHASE%s*(%d+)%s*%b()%s*%[([^%]]+)%]") do
        n, state = tonumber(n), state:lower()
        if n < 1 or n > count or statuses[n] then return false end
        if not closed[state] and state ~= "active" and state ~= "pending" and state ~= "awaiting" then return false end
        statuses[n], seen = state, seen + 1
        if state == "active" or state == "awaiting" then
            if nextPhase then return false end
            nextPhase = n
        end
    end
    if seen ~= count then return false end
    nextPhase = nextPhase or 0
    for i = 1, count do
        if nextPhase == 0 or i < nextPhase then
            if not closed[statuses[i]] then return false end
        elseif i > nextPhase and statuses[i] ~= "pending" then return false end
    end
    if nextPhase ~= current then
        if nextPhase ~= current + 1 and not (nextPhase == 0 and current == count) then return false end
        if tostring(f.opstate or "") ~= "1" then return false end
    end
    p.opnext = nextPhase
    p.done = nextPhase == 0 and 1 or nil
    return true
end

-- CODEX DEC98: read the native operation selected on FLEET. No plan or order is changed here.
local operationRequest, operationPicture, operationSequence = nil, nil, 0
local operationIncarnation = tostring({}):gsub("[^%w]", "")
local function operationBranch()
    local j = A.JournalStatus and A.JournalStatus()
    local play, branch = tostring(j and j.playId or ""), tostring(j and j.branch or "")
    if play:match("^[1-9]%d*$") and branch:match("^[1-9]%d*$") then return play, branch end
end

local function operationClock()
    local ok, t = pcall(function() return GetCurRealTime and GetCurRealTime() end)
    return (ok and tonumber(t)) or (A.GameSeconds and A.GameSeconds()) or 0
end

local function operationEmpty(reason)
    return { available = { operation = false, phases = false, relays = false },
        phases = {}, relays = {}, reason = reason }
end

local function operationCopy(value)
    if type(value) ~= "table" then return value end
    local out = {}
    for key, child in pairs(value) do out[key] = operationCopy(child) end
    return out
end

function A.OperationLine(cmdid, expectedMid)
    local play, branch = operationBranch()
    local p = operationPicture
    if not play or not p or p.play ~= play or p.branch ~= branch or p.cmdid ~= cmdid then return operationEmpty("awaiting native read") end
    local age = operationClock() - p.at
    if age < 0 or age >= 15 then return operationEmpty("awaiting native read") end
    if expectedMid and expectedMid ~= p.view.mid then return operationEmpty("operation selection changed") end
    return operationCopy(p.view)
end

function A.OperationLineRefresh(cmdid)
    local play, branch = operationBranch()
    if not play or type(cmdid) ~= "string" or not cmdid:match("^%u%u%u%-%d%d%d$") or not AddUITriggeredEvent then return false end
    local at = operationClock()
    local r = operationRequest
    if r and r.play == play and r.branch == branch and r.cmdid == cmdid and at >= r.at and at - r.at < 2 then return false end
    operationSequence = operationSequence + 1
    local req = operationIncarnation .. "_" .. operationSequence
    operationRequest = { req = req, play = play, branch = branch, cmdid = cmdid, at = at }
    local ok = pcall(AddUITriggeredEvent, "ai_influence", "operation_picture_request",
        { request = req, play = play, branch = branch, cmdid = cmdid })
    if not ok then operationRequest = nil end
    return ok
end

local function operationFields(row)
    local out = {}
    for field in (row .. "^"):gmatch("(.-)%^") do out[#out + 1] = field end
    return out
end

local function operationText(text)
    return (text:gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end))
end

local PHASE_VIEW_STATE = { pending = true, active = true, done = true, unconfirmed = true }
local TASK_VIEW_STATE = {
    pending = "pending", awaiting = "awaiting", done = "done", unconfirmed = "unconfirmed",
    ACCEPTED = "accepted", FINISHED = "finished", COMPLETED = "finished",
    FAILED = "failed", CANCELLED = "cancelled", REPLACED = "replaced",
    DELIVERED = "delivered", UNDELIVERED = "undelivered", in_transit = "in_transit",
}
local DONE_WHEN = {
    at_sector = "Reach the sector", escort_ready = "Escort in position", order_finished = "Order finishes",
    defense_elapsed = "Hold the position for the assigned time", convoy_arrived = "Convoy arrives under escort",
    waypoint_elapsed = "Reach the waypoint and wait", relay_delivered = "Orders reach the receiving officer",
}

local function readOperationPicture(body)
    local view = operationEmpty("operation unavailable")
    if body == "unavailable" then return view end
    view.available.operation = true
    view.hasOperation = body ~= "none"
    if not view.hasOperation then view.reason = nil; return view end
    local header, rows = body:match("^([^~]+)~?(.*)$")
    if not header then return end
    local h = operationFields(header)
    local rev, count = tonumber(h[3]), tonumber(h[6])
    if (h[1] ~= "legacy" and h[1] ~= "typed") or not h[2] or not h[2]:match("^m%d+$")
        or not rev or rev < 0 or rev % 1 ~= 0 or (h[4] ~= "active" and h[4] ~= "completed") or not h[5] then return end
    view.mid, view.planRevision, view.state, view.name = h[2], rev, h[4], A.OpNameIn(operationText(h[5]))
    if h[1] == "legacy" then
        if #h ~= 5 or rows ~= "" then return end
        view.reason = "detailed phases unavailable"
        return view
    end
    if #h ~= 6 or not count or count < 1 or count > 8 or count % 1 ~= 0 then return end

    local expected = {}
    for row in rows:gmatch("[^~]+") do
        local f = operationFields(row)
        local phase = tonumber(f[2])
        if not phase or phase < 1 or phase > count or phase % 1 ~= 0 then return end
        if f[1] == "p" then
            local steps = tonumber(f[4])
            if #f ~= 4 or phase ~= #view.phases + 1 or not PHASE_VIEW_STATE[f[3]]
                or not steps or steps < 1 or steps > 8 or steps % 1 ~= 0 then return end
            view.phases[phase], expected[phase] = { n = phase, state = f[3], steps = {} }, steps
        elseif f[1] == "s" then
            if #f ~= 9 or not view.phases[phase] or #view.phases[phase].steps >= expected[phase] then return end
            local steps = view.phases[phase].steps
            local duration = tonumber(f[9])
            steps[#steps + 1] = { element = f[4] ~= "" and operationText(f[4]) or nil,
                elementId = f[3] ~= "" and f[3] or nil, verb = f[5] ~= "" and f[5] or nil,
                target = f[6] ~= "" and operationText(f[6]) or nil, state = TASK_VIEW_STATE[f[8]] or "unconfirmed",
                doneWhen = DONE_WHEN[f[7]], duration = duration and duration > 0 and duration or nil }
        elseif f[1] == "r" then
            if #f ~= 7 or not view.phases[phase] or #view.relays >= 64 then return end
            view.relays[#view.relays + 1] = { phase = phase, from = f[3], to = f[4] ~= "" and f[4] or nil,
                state = TASK_VIEW_STATE[f[5]] or "unconfirmed", route = f[6] ~= "" and f[6] or nil,
                carrier = f[7] ~= "" and f[7] or nil }
        else
            return
        end
    end
    if #view.phases ~= count then return end
    for phase, p in ipairs(view.phases) do if #p.steps ~= expected[phase] then return end end
    view.available.phases, view.available.relays, view.reason = true, true, nil
    return view
end

local function onOperationPicture(_, wire)
    if type(wire) ~= "string" or #wire > 48000 then return end
    local req, play, branch, cmdid, body = wire:match("^([%w_]+)%^(%d+)%^(%d+)%^(%u%u%u%-%d%d%d)%^(.+)$")
    local activePlay, activeBranch = operationBranch()
    local r = operationRequest
    if not req or not r or req ~= r.req or play ~= r.play or branch ~= r.branch or cmdid ~= r.cmdid
        or play ~= activePlay or branch ~= activeBranch or r.received then return end
    r.received = true
    local view = readOperationPicture(body) or operationEmpty("incomplete native read")
    local prior = operationPicture
    view.revision = prior and prior.play == play and prior.branch == branch and prior.cmdid == cmdid
        and prior.body == body and prior.view.revision or req
    operationPicture = { play = play, branch = branch, cmdid = cmdid, at = operationClock(), body = body, view = view }
end

if RegisterEvent then RegisterEvent("AIChat.operation_picture", onOperationPicture) end

-- ============================================================================================
-- OPCHAIN-1: Cross-ship chained operations ("once A is there", "when the patrol is done", after={ship,step})
-- ============================================================================================
local GATE_DONE_WORDS = {
    there = true, done = true, finished = true, finish = true, finishes = true,
    complete = true, completed = true, completes = true, over = true,
    arrived = true, arrive = true, arrives = true, back = true, clear = true,
    scouted = true, patrolled = true, position = true, station = true,
    ready = true, reach = true, reaches = true, reached = true,
}

local AFTER_CUE_WORDS = {
    they = true, it = true, he = true, she = true, that = true,
    patrol = true, patrolling = true, recon = true, scouting = true, scout = true,
    sweep = true, attack = true, arrival = true, arriving = true,
    reaching = true, finishing = true, completing = true, done = true, there = true,
}

local GATE_OPENERS = { "as soon as ", "once ", "when ", "after ", "upon " }

local CLAUSE_VERB_CUES = {
    { { "scout", "recon", "survey", "check out" }, { recon = true, explore = true, search = true } },
    { { "explore", "chart" }, { explore = true, recon = true } },
    { { "search", "find what happened", "look for" }, { search = true, recon = true } },
    { { "patrol", "sweep", "secure", "police" }, { patrol = true, police = true } },
    { { "escort", "protect", "guard", "screen", "convoy" }, { escort = true, guard = true } },
    { { "follow", "on my wing" }, { follow = true, escort = true } },
    { { "recall", "bring them home", "recall the fleet" }, { recall = true } },
    { { "withdraw", "retreat", "break off" }, { withdraw = true, ["return"] = true } },
    { { "form up", "take command", "recruit" }, { form_up = true, wing = true } },
    { { "bring", "return", "come back", "fall back", "head back", "pull back", "fly to", "go to", "move to", "head to", "regroup", "rally", "send" },
      { goto_sector = true, ["return"] = true, move_to = true, follow = true } },
    { { "dock", "land" }, { dock = true } },
    { { "attack", "strike", "destroy", "engage", "hunt", "assault" }, { attack = true, engage = true, weapons_free = true } },
    { { "hold", "stand by", "defend", "wait" }, { hold = true, patrol = true } },
    { { "satellite", "beacon", "probe", "deploy" }, { deploy_sat = true, deploy_beacon = true, deploy_probe = true } },
    { { "buy", "purchase", "pick up" }, { buy = true } },
    { { "sell", "deliver" }, { sell = true, sell_best = true } },
    { { "mine", "mining" }, { mine = true, automine = true, mine_best = true, mine_here = true } },
    { { "salvage", "scrap", "wrecks" }, { salvage = true, autosalvage = true } },
    { { "resupply", "rearm", "restock" }, { resupply = true, rearm = true } },
    { { "rescue", "survivors" }, { rescue = true } },
    { { "undock", "cast off", "take off", "clear the dock" }, { undock = true } },
    { { "collect", "drops", "containers", "loot" }, { collect = true } },
    { { "autotrade", "trading", "trade", "distribute", "haul" }, { autotrade = true, middleman = true } },
    { { "board", "capture", "marines" }, { board = true, capture = true } },
    { { "cover", "overwatch" }, { cover = true } },
}

local PLAYER_ESCORT_ALIASES = {
    ["player"] = true, ["the player"] = true, ["player ship"] = true, ["the player ship"] = true,
    ["player's ship"] = true, ["the player's ship"] = true, ["player.occupiedship"] = true,
    ["me"] = true, ["my ship"] = true, ["my own ship"] = true, ["your ship"] = true, ["your own ship"] = true,
    ["commander"] = true, ["the commander"] = true, ["commander ship"] = true, ["the commander ship"] = true,
    ["commander's ship"] = true, ["the commander's ship"] = true,
}

function A.PlayerEscortTarget(raw, orderText)
    local s = tostring(raw or "")
    if s:match("^%s*%u%u%u%-%d%d%d%s*$") then return s:match("^%s*(.-)%s*$") end
    local q = s:lower():gsub("’", "'"):gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ")
    if PLAYER_ESCORT_ALIASES[q] then return "player" end
    if q == "" and type(orderText) == "string" and orderText ~= "" then
        local lo = orderText:lower():gsub("’", "'"):gsub("%s+", " ")
        if lo:find("escort my ship", 1, true) or lo:find("escort my own ship", 1, true)
            or lo:find("escort me", 1, true) or lo:find("one i'm flying", 1, true)
            or lo:find("one i am flying", 1, true) or lo:find("ship i'm flying", 1, true)
            or lo:find("ship i am flying", 1, true) then
            return "player"
        end
    end
    return s
end

local function isConditionalSentence(seg)
    local last = (tostring(seg or ""):match("[^.;?!]*$") or ""):gsub("^%s+", "")
    return last:match("^if%f[%A]") ~= nil or last:match("^unless%f[%A]") ~= nil or last:match("^should%f[%A]") ~= nil
end

local function findChainCue(low, fromIdx)
    local bestS, bestE = nil, nil
    for _, opener in ipairs(GATE_OPENERS) do
        local init = fromIdx
        while init <= #low do
            local s, opEnd = low:find("%f[%a]" .. opener, init)
            if not s then break end
            local pre = low:sub(1, s - 1)
            if pre:find("%a") and (pre:match("[.,;:%-]%s*$") or pre:match("%f[%a]and%s+$") or pre:match("%f[%a]then%s+$")) then
                local windowEnd = math.min(#low, opEnd + 60)
                local sub = low:sub(opEnd + 1, windowEnd)
                local stopPunct = sub:find("[.;?!]")
                if stopPunct then sub = sub:sub(1, stopPunct - 1) end
                local commaRel = sub:find(",", 1, true)
                local head = commaRel and sub:sub(1, commaRel - 1) or sub
                local matched, lastWordEnd = false, nil
                local wordDict = (opener == "after " or opener == "upon ") and AFTER_CUE_WORDS or GATE_DONE_WORDS
                local pos = 1
                while pos <= #head do
                    local ws, we, w = head:find("(%a+)", pos)
                    if not ws then break end
                    if wordDict[w] then
                        matched = true
                        lastWordEnd = opEnd + we
                        if commaRel then break end
                    end
                    pos = we + 1
                end
                if matched then
                    local cutEnd = commaRel and (opEnd + commaRel) or lastWordEnd
                    if cutEnd and (not bestS or s < bestS) then
                        bestS, bestE = s, cutEnd
                    end
                    break
                end
            end
            init = s + 1
        end
    end
    for _, seqPat in ipairs({ "%f[%a]then%s+", "%f[%a]afterwards?,?%s+" }) do
        local init = fromIdx
        while init <= #low do
            local s, seqEnd = low:find(seqPat, init)
            if not s then break end
            local pre = low:sub(fromIdx, s - 1)
            if pre:find("%a") and not pre:match("%f[%a]now%s+and%s+$")
                and (pre:match("[.,;:%-]%s*$") or pre:match("[.,;:%-]%s*and%s+$") or pre:match("%s+and%s+$"))
                and not isConditionalSentence(pre) then
                local cutStart = s
                local andPre = pre:match("([.,;:%-]?%s*%f[%a]and%s+)$")
                if andPre then cutStart = s - #andPre end
                if not bestS or cutStart < bestS then
                    bestS, bestE = cutStart, seqEnd
                end
                break
            end
            init = s + 1
        end
    end
    return bestS, bestE
end

function A.SplitChainedClauses(text)
    local raw = tostring(text or "")
    if raw == "" then return nil end
    local low = raw:lower()
    local clauses = {}
    local cur = 1
    while cur <= #low and #clauses < 7 do
        local s, e = findChainCue(low, cur)
        if not s then break end
        local head = raw:sub(cur, s - 1):gsub("[%s.,;:%-]+$", ""):gsub("^%s+", "")
        if head ~= "" then clauses[#clauses + 1] = head end
        cur = e + 1
    end
    if #clauses == 0 then return nil end
    local tail = raw:sub(cur):gsub("^%s+", ""):gsub("%s+$", "")
    if tail ~= "" then clauses[#clauses + 1] = tail end
    if #clauses < 2 then return nil end
    return clauses
end

function A.OpChainClausesFromText(text)
    local clauses = A.SplitChainedClauses(text)
    if clauses and #clauses >= 2 then return clauses end
    if A.PlanFromOrderText then
        local ok, plan = pcall(A.PlanFromOrderText, text)
        if ok and type(plan) == "table" and type(plan.phases) == "table" and #plan.phases >= 2 then
            local out = {}
            for _, ph in ipairs(plan.phases) do
                if type(ph) == "table" then
                    local parts = {}
                    if ph.name and tostring(ph.name) ~= "" then parts[#parts + 1] = tostring(ph.name) end
                    if type(ph.tasks) == "table" then
                        for _, t in ipairs(ph.tasks) do parts[#parts + 1] = tostring(t) end
                    elseif ph.tasks and tostring(ph.tasks) ~= "" then
                        parts[#parts + 1] = tostring(ph.tasks)
                    end
                    if ph.done_when and tostring(ph.done_when) ~= "" then parts[#parts + 1] = tostring(ph.done_when) end
                    local joined = table.concat(parts, " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
                    if joined ~= "" then out[#out + 1] = joined end
                end
            end
            if #out >= 2 then return out end
        end
    end
    return nil
end

function A.OpChainClausesFromPlan(plan, plantext)
    if type(plan) == "table" and type(plan.phases) == "table" and #plan.phases >= 2 then
        local out = {}
        for _, ph in ipairs(plan.phases) do
            if type(ph) == "table" then
                local parts = {}
                if ph.name and tostring(ph.name) ~= "" then parts[#parts + 1] = tostring(ph.name) end
                if type(ph.tasks) == "table" then
                    for _, t in ipairs(ph.tasks) do
                        if type(t) == "table" then
                            local sub = {}
                            for _, k in ipairs({ "who", "ship", "verb", "action", "sector", "target", "task", "text" }) do
                                if t[k] and tostring(t[k]) ~= "" then sub[#sub + 1] = tostring(t[k]) end
                            end
                            if #sub > 0 then parts[#parts + 1] = table.concat(sub, " ") end
                        elseif tostring(t) ~= "" then
                            parts[#parts + 1] = tostring(t)
                        end
                    end
                elseif ph.tasks and tostring(ph.tasks) ~= "" then
                    parts[#parts + 1] = tostring(ph.tasks)
                end
                if ph.done_when and tostring(ph.done_when) ~= "" then parts[#parts + 1] = tostring(ph.done_when) end
                local joined = table.concat(parts, " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
                if joined ~= "" then out[#out + 1] = joined end
            end
        end
        if #out >= 2 then return out end
    end
    if type(plantext) == "string" and plantext:find("PHASE 2", 1, true) then
        local out = {}
        for seg in (plantext .. " // "):gmatch("(.-)%s*//%s*") do
            if seg:match("^PHASE%s+%d+") then
                out[#out + 1] = seg
            end
        end
        if #out >= 2 then return out end
    end
    return nil
end

function A.HasChainedCue(text)
    return A.SplitChainedClauses(text) ~= nil
end

local OPCHAIN_PENDING_TTL = 600
local OPCHAIN_CANCEL_PHRASES = {
    " never mind ", " forget that ", " forget it ", " scratch that ",
    " cancel that ", " cancel it ", " cancel the operation ", " belay that ",
    " belay it ", " belay the operation ", " abort that ", " abort it ",
    " abort the operation ", " call it off ", " call off the operation ",
    " disregard that ", " drop that ",
}

local function opChainNow()
    local ok, t = pcall(function() return GetCurTime and GetCurTime() end)
    if ok and tonumber(t) and tonumber(t) > 0 then return tonumber(t) end
    local ok2, t2 = pcall(function() return GetCurRealTime and GetCurRealTime() end)
    return (ok2 and tonumber(t2)) or 0
end

function A.OpChainCancelLine(text)
    local raw = tostring(text or "")
    if raw == "" or A.OpChainClausesFromText(raw) ~= nil then return false end
    local low = " " .. raw:lower():gsub("’", "'"):gsub("n't%f[%A]", " not"):gsub("[^%w']", " "):gsub("%s+", " ") .. " "
    for _, p in ipairs(OPCHAIN_CANCEL_PHRASES) do
        if low:find(p, 1, true) then return true end
    end
    return false
end

function A.OpChainPendingActive(card, text)
    if type(card) ~= "table" or type(card.pendingChain) ~= "table" then return false end
    local pc = card.pendingChain
    if type(pc.text) ~= "string" or pc.text == "" then return false end
    local now = opChainNow()
    local at = tonumber(pc.at)
    if at and now > 0 and (now < at or now - at > OPCHAIN_PENDING_TTL) then return false end
    if (tonumber(pc.turns) or 0) > 3 then return false end
    if text ~= nil and A.OpChainCancelLine(text) then return false end
    return true
end

function A.OpChainNoteTurn(card, text, reply, dispatched)
    if type(card) ~= "table" then return end
    if dispatched then
        card.pendingChain = nil
        if A.OpChainClausesFromText(text) ~= nil then
            card.lastDispatchedLine = tostring(text or ""):sub(1, 300)
        end
        return
    end
    if A.OpChainCancelLine(text) then
        card.pendingChain = nil
        return
    end
    local clauses = A.OpChainClausesFromText(text)
    if clauses and #clauses >= 2 then
        card.pendingChain = { text = tostring(text):sub(1, 1200), at = opChainNow(), turns = 0 }
        log("OPCHAIN pending held from unissued player turn clauses=" .. tostring(#clauses))
        return
    end
    if type(card.pendingChain) == "table" then
        if not A.OpChainPendingActive(card) then
            card.pendingChain = nil
            return
        end
        card.pendingChain.turns = (tonumber(card.pendingChain.turns) or 0) + 1
        if card.pendingChain.turns > 3 then card.pendingChain = nil end
    end
end

function A.OpChainResolveClauses(text, ctx, extra)
    local direct = A.OpChainClausesFromText(text)
    if direct and #direct >= 2 then
        return direct, "current_turn", false, tostring(text or "")
    end
    local cancelled = A.OpChainCancelLine(text)
    local card = type(extra) == "table" and extra.card or nil
    local session = type(extra) == "table" and extra.session or nil
    local plan = type(extra) == "table" and extra.plan or nil
    local plantext = (type(extra) == "table" and extra.plantext) or nil

    if not cancelled and A.OpChainPendingActive(card, text) then
        local pendingText = card.pendingChain.text
        local pcClauses = A.OpChainClausesFromText(pendingText)
        if pcClauses and #pcClauses >= 2 then
            return pcClauses, "pending_chain", true, pendingText
        end
    end

    if not cancelled and type(card) == "table" and type(card.turns) == "table" and #card.turns >= 2 then
        local lastDisp = tostring(card.lastDispatchedLine or "")
        local nT = #card.turns
        local checkedPairs = 0
        local candidateText = nil
        local idx = nT
        while idx >= 2 and checkedPairs < 3 do
            local aTurn = card.turns[idx]
            local uTurn = card.turns[idx - 1]
            if type(aTurn) ~= "table" or type(uTurn) ~= "table" or aTurn.role ~= "assistant" or uTurn.role ~= "user" then
                break
            end
            local uText = tostring(uTurn.text or "")
            local aText = tostring(aTurn.text or "")
            if lastDisp ~= "" and uText:sub(1, 300) == lastDisp then break end
            if not aText:find("?", 1, true) then break end
            if A.OpChainClausesFromText(uText) ~= nil then
                candidateText = uText
            end
            checkedPairs = checkedPairs + 1
            idx = idx - 2
        end
        if candidateText then
            local turnClauses = A.OpChainClausesFromText(candidateText)
            if turnClauses and #turnClauses >= 2 then
                return turnClauses, "card_turns", true, candidateText
            end
        end
    end

    if not cancelled and type(session) == "table" and type(session.previousLine) == "string" and session.previousLine ~= "" then
        local lastDisp = type(card) == "table" and tostring(card.lastDispatchedLine or "") or ""
        if lastDisp == "" or session.previousLine:sub(1, 300) ~= lastDisp then
            local prevClauses = A.OpChainClausesFromText(session.previousLine)
            if prevClauses and #prevClauses >= 2 then
                return prevClauses, "session_prev", true, session.previousLine
            end
        end
    end

    local planClauses = A.OpChainClausesFromPlan(plan, plantext)
    if planClauses and #planClauses >= 2 then
        return planClauses, "model_plan", true, tostring(text or "")
    end
    return nil, nil, false, nil
end

local function stepRecipientKey(p, idx, ctx)
    local h = tostring(p["h" .. idx] or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if h == "" or h == "self" then
        return tostring((ctx and (ctx.npc_shipid or ctx.npc_ship)) or "self")
    end
    return A.IdOnly and A.IdOnly(h) or h
end

local function shipNamesForId(idLow, ctx)
    local names, seen = {}, {}
    local function addName(nm)
        local s = tostring(nm or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
        if #s >= 3 and not seen[s] then seen[s] = true; names[#names + 1] = s end
    end
    if idLow == "" or idLow == "self" then
        if type(ctx) == "table" and ctx.npc_ship then addName(ctx.npc_ship) end
        return names
    end
    if type(ctx) == "table" and tostring(ctx.npc_shipid or ""):lower() == idLow and ctx.npc_ship then
        addName(ctx.npc_ship)
    end
    if A.OwnShipList then
        for _, r in ipairs(A.OwnShipList() or {}) do
            local rid = tostring(r.id or ""):lower()
            local rnm = tostring(r.name or ""):lower()
            if rid ~= "" and (idLow == rid or idLow == rnm) then addName(rnm) end
        end
    end
    if type(ctx) == "table" and A.FleetManifest then
        for _, raw in ipairs(A.FleetManifest(ctx) or {}) do
            local s = tostring(raw or "")
            local mid, mnm = s:match("^%s*(%u%u%u%-%d%d%d)%s+([^%(%[%-%c]+)")
            if not mid then mnm, mid = s:match("^%s*([^%(%[%c]-)%s*%((%u%u%u%-%d%d%d)%)") end
            if mid and mid:lower() == idLow and mnm then addName(mnm) end
        end
    end
    if type(ctx) == "table" and A.AuthChainUnder then
        local ok, chain = pcall(A.AuthChainUnder, ctx)
        if ok and type(chain) == "table" then
            for _, o in ipairs(chain) do
                if type(o) == "table" and tostring(o.id or ""):lower() == idLow then
                    if o.ship then addName(o.ship) end
                    if o.shipname then addName(o.shipname) end
                    if o.name then addName(o.name) end
                end
            end
        end
    end
    return names
end

local function shipMatchesToken(tok, p, idx, step, ctx)
    local q = tostring(tok or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if q == "" then return false end
    local idOnly = (A.IdOnly and A.IdOnly(tok) or tostring(tok)):lower()
    local h = tostring(p["h" .. idx] or ""):lower()
    local rawWho = tostring((type(step) == "table" and step.who) or ""):lower()
    if h ~= "" and (h == q or h == idOnly or h:find(q, 1, true) or q:find(h, 1, true)) then return true end
    if rawWho ~= "" and (rawWho == q or rawWho:find(q, 1, true) or q:find(rawWho, 1, true)) then return true end
    if (q == "self" or (ctx and ctx.npc_ship and tostring(ctx.npc_ship):lower() == q)
        or (ctx and ctx.npc_shipid and tostring(ctx.npc_shipid):lower() == idOnly))
        and (h == "" or h == "self") then
        return true
    end
    for _, rnm in ipairs(shipNamesForId(h, ctx)) do
        if q == rnm or rnm:find(q, 1, true) or q:find(rnm, 1, true) then return true end
    end
    return false
end

local function resolveExplicitAfter(ref, curIdx, p, olist, modelMap, ctx, outSet)
    if ref == nil then return end
    local tp = type(ref)
    if tp == "number" or (tp == "string" and ref:match("^%s*%d+%s*$")) then
        local mIdx = math.floor(tonumber(ref))
        local mapped = modelMap and modelMap[mIdx]
        if type(mapped) == "table" and #mapped > 0 then
            for _, j in ipairs(mapped) do
                if j >= 1 and j < curIdx then outSet[j] = true end
            end
        elseif not modelMap and mIdx >= 1 and mIdx < curIdx then
            outSet[mIdx] = true
        end
    elseif tp == "string" then
        for j = 1, curIdx - 1 do
            if shipMatchesToken(ref, p, j, olist and olist[j], ctx) then outSet[j] = true end
        end
    elseif tp == "table" then
        if ref.ship ~= nil or ref.who ~= nil or ref.step ~= nil then
            local wantShip = ref.ship or ref.who
            local wantStep = tonumber(ref.step)
            local matched = false
            if wantShip and wantStep then
                if modelMap and type(modelMap[wantStep]) == "table" then
                    for _, j in ipairs(modelMap[wantStep]) do
                        if j >= 1 and j < curIdx and shipMatchesToken(wantShip, p, j, olist and olist[j], ctx) then
                            outSet[j], matched = true, true
                        end
                    end
                end
                if not matched then
                    local shipSteps = {}
                    for j = 1, curIdx - 1 do
                        if shipMatchesToken(wantShip, p, j, olist and olist[j], ctx) then
                            shipSteps[#shipSteps + 1] = j
                        end
                    end
                    if shipSteps[wantStep] then
                        outSet[shipSteps[wantStep]], matched = true, true
                    elseif #shipSteps > 0 then
                        outSet[shipSteps[#shipSteps]], matched = true, true
                    end
                end
            elseif wantShip then
                for j = 1, curIdx - 1 do
                    if shipMatchesToken(wantShip, p, j, olist and olist[j], ctx) then
                        outSet[j], matched = true, true
                    end
                end
            elseif wantStep then
                resolveExplicitAfter(wantStep, curIdx, p, olist, modelMap, ctx, outSet)
                matched = true
            end
            if not matched and wantStep then
                resolveExplicitAfter(wantStep, curIdx, p, olist, modelMap, ctx, outSet)
            end
        else
            for _, sub in ipairs(ref) do
                resolveExplicitAfter(sub, curIdx, p, olist, modelMap, ctx, outSet)
            end
        end
    end
end

local function firstNonEmptyStr(...)
    for i = 1, select("#", ...) do
        local v = select(i, ...)
        if v ~= nil and tostring(v) ~= "" then return tostring(v) end
    end
    return ""
end

local function matchClauseCue(clauseLow, cue)
    local pat = "%f[%a]" .. tostring(cue):gsub("%s+", "%%s+")
    return clauseLow:find(pat) ~= nil
end

local function scoreStepClause(clauseLow, cIdx, p, idx, step, ctx)
    local score = 0
    local st = type(step) == "table" and step or nil
    local verb = firstNonEmptyStr(p and p["v" .. idx], st and st.verb):lower()
    local sec = firstNonEmptyStr(p and p["s" .. idx], st and st.sector):lower()
    local tgt = firstNonEmptyStr(p and p["t" .. idx], p and p["e" .. idx], st and st.target):lower()
    for _, row in ipairs(CLAUSE_VERB_CUES) do
        if row[2][verb] then
            for _, w in ipairs(row[1]) do
                if matchClauseCue(clauseLow, w) then
                    score = score + 12
                    break
                end
            end
        end
    end
    if sec ~= "" and clauseLow:find(sec, 1, true) then score = score + 5 end
    if tgt ~= "" and #tgt >= 3 and clauseLow:find(tgt, 1, true) then
        score = score + 4
    elseif (verb == "escort" or verb == "guard" or verb == "follow")
        and (tgt == "player" or A.PlayerEscortTarget(tgt) == "player"
            or (type(ctx) == "table" and ctx.pshipid and tgt ~= "" and tgt == tostring(ctx.pshipid):lower())) then
        if clauseLow:find("my ship", 1, true) or clauseLow:find("my own ship", 1, true)
            or clauseLow:find("escort me", 1, true) or clauseLow:find("follow me", 1, true)
            or clauseLow:find("on me", 1, true) or clauseLow:find("commander", 1, true)
            or clauseLow:find("flagship", 1, true) then
            score = score + 4
        end
    end
    local h = firstNonEmptyStr(p and p["h" .. idx], st and st.who):lower()
    local shipHit = false
    if h ~= "" and h ~= "self" and clauseLow:find(h, 1, true) then
        shipHit = true
    elseif st and st.who and tostring(st.who) ~= "" then
        local sw = tostring(st.who):lower()
        if #sw >= 3 and clauseLow:find(sw, 1, true) then shipHit = true end
    end
    if not shipHit then
        for _, rnm in ipairs(shipNamesForId(h, ctx)) do
            if clauseLow:find(rnm, 1, true) then shipHit = true; break end
        end
    end
    if shipHit then
        score = score + 5
    elseif cIdx > 1 and (clauseLow:find("all three", 1, true) or clauseLow:find("all of them", 1, true)
        or clauseLow:find("both", 1, true) or clauseLow:find("everyone", 1, true)
        or clauseLow:find("all ships", 1, true) or clauseLow:find("the fleet", 1, true)) then
        score = score + 2
    end
    return score
end

local function wireStagesByTerminalShip(n, stage, p, ctx, deps, kUsed)
    local termByStage = {}
    for s = 1, kUsed do
        local lastForShip, order = {}, {}
        for i = 1, n do
            if stage[i] == s then
                local sk = stepRecipientKey(p, i, ctx)
                if not lastForShip[sk] then order[#order + 1] = sk end
                lastForShip[sk] = i
            end
        end
        termByStage[s] = {}
        for _, sk in ipairs(order) do
            termByStage[s][#termByStage[s] + 1] = lastForShip[sk]
        end
    end
    for i = 1, n do
        if stage[i] > 1 then
            for _, d in ipairs(termByStage[stage[i] - 1] or {}) do
                if d < i then deps[i][#deps[i] + 1] = d end
            end
            -- If Shape-2 per-ship ordering placed a stage s-1 step at d > i, still link to any d ~= i in stage s-1!
            if #deps[i] == 0 then
                for _, d in ipairs(termByStage[stage[i] - 1] or {}) do
                    if d ~= i then deps[i][#deps[i] + 1] = d end
                end
            end
        end
    end
end

function A.OpChainAttach(p, olist, modelMap, text, ctx, extra)
    if type(p) ~= "table" then return end
    local n = tonumber(p.n) or 0
    if n < 2 or p.opv == 1 or p.consultonly == 1 or (p.cmdid and p.cmdid ~= "") or p.career == 1 then return end
    local mode = A.ChainedOrderMode()
    if mode ~= nil and tonumber(mode) == 0 then return end

    local deps = {}
    local stage = {}
    local anyExplicit = false
    local anyPhaseField = false
    for i = 1, n do
        deps[i] = {}
        local st = olist and olist[i]
        if type(st) == "table" then
            if st.after ~= nil then
                local set = {}
                resolveExplicitAfter(st.after, i, p, olist, modelMap, ctx, set)
                for j = 1, i - 1 do
                    if set[j] then
                        deps[i][#deps[i] + 1] = j
                        anyExplicit = true
                    end
                end
            end
            local phNum = tonumber(st.phase or st.stage)
            if phNum and phNum >= 1 and phNum <= 8 then anyPhaseField = true end
        end
    end

    local sourceKind = "explicit_after"
    local sourceText = tostring(text or "")

    if anyExplicit then
        -- Propagate stage dependencies to subsequent steps on the same ship so same-ship tails (e.g. goto + escort) stay together
        local lastDepsByShip = {}
        for i = 1, n do
            local sk = stepRecipientKey(p, i, ctx)
            if #deps[i] > 0 then
                lastDepsByShip[sk] = deps[i]
            elseif lastDepsByShip[sk] then
                for _, d in ipairs(lastDepsByShip[sk]) do deps[i][#deps[i] + 1] = d end
            end
        end
        for i = 1, n do
            local stg = 1
            for _, d in ipairs(deps[i]) do
                if (stage[d] or 1) + 1 > stg then stg = (stage[d] or 1) + 1 end
            end
            stage[i] = math.min(8, stg)
        end
    elseif anyPhaseField then
        local shipsSeen, shipCount = {}, 0
        for i = 1, n do
            local sk = stepRecipientKey(p, i, ctx)
            if not shipsSeen[sk] then shipsSeen[sk], shipCount = true, shipCount + 1 end
        end
        if shipCount < 2 then return end
        local shipFloor, stagePop, highestSeen = {}, {}, 1
        for i = 1, n do
            local sk = stepRecipientKey(p, i, ctx)
            local minC = shipFloor[sk] or 1
            local st = olist and olist[i]
            local phNum = type(st) == "table" and tonumber(st.phase or st.stage) or nil
            local bestC = phNum and math.max(minC, math.min(8, math.floor(phNum))) or math.max(minC, highestSeen)
            stage[i] = bestC
            shipFloor[sk] = bestC
            stagePop[bestC] = (stagePop[bestC] or 0) + 1
            if bestC > highestSeen then highestSeen = bestC end
        end
        local remap, kUsed = {}, 0
        for c = 1, 8 do
            if stagePop[c] then kUsed = kUsed + 1; remap[c] = kUsed end
        end
        if kUsed < 2 then return end
        for i = 1, n do stage[i] = remap[stage[i]] or 1 end
        wireStagesByTerminalShip(n, stage, p, ctx, deps, kUsed)
        sourceKind = "explicit_phase"
    else
        local shipsSeen, shipCount = {}, 0
        for i = 1, n do
            local sk = stepRecipientKey(p, i, ctx)
            if not shipsSeen[sk] then shipsSeen[sk], shipCount = true, shipCount + 1 end
        end
        if shipCount < 2 then return end

        local clauses, resolvedFrom, requireMatch, resolvedText = A.OpChainResolveClauses(text, ctx, extra)
        if not clauses or #clauses < 2 then return end
        sourceKind = resolvedFrom or "current_turn"
        if resolvedText and resolvedText ~= "" then sourceText = resolvedText end

        -- If current turn lacks clauses (two-turn confirmation) and specifies player escort target, backfill empty escort e<i/>
        if requireMatch and A.PlayerEscortTarget("", text) == "player" then
            for i = 1, n do
                local vb = tostring(p["v" .. i] or ""):lower()
                if (vb == "escort" or vb == "guard") and tostring(p["e" .. i] or "") == "" then
                    p["e" .. i] = "player"
                end
            end
        end

        local kClauses = math.min(8, #clauses)
        local cLow = {}
        for c = 1, kClauses do cLow[c] = clauses[c]:lower() end

        local shipFloor, stagePop, stageMatched, matchedSteps, highestSeen = {}, {}, {}, 0, 1
        for i = 1, n do
            local sk = stepRecipientKey(p, i, ctx)
            local minC = shipFloor[sk] or 1
            local bestC, bestScore = minC, -1
            for c = minC, kClauses do
                local sc = scoreStepClause(cLow[c], c, p, i, olist and olist[i], ctx)
                if sc > bestScore then
                    bestScore, bestC = sc, c
                elseif sc == bestScore and sc > 0 and not stagePop[c] and stagePop[bestC] and c == highestSeen + 1 then
                    bestC = c
                end
            end
            if bestScore == 0 and minC == 1 and highestSeen < kClauses and stagePop[highestSeen] then
                bestC = highestSeen
            end
            stage[i] = bestC
            shipFloor[sk] = bestC
            stagePop[bestC] = (stagePop[bestC] or 0) + 1
            if bestScore >= 4 then
                stageMatched[bestC] = true
                matchedSteps = matchedSteps + 1
            end
            if bestC > highestSeen then highestSeen = bestC end
        end

        -- Compress non-empty stages to contiguous 1..K
        local remap, kUsed, kMatchedStages = {}, 0, 0
        for c = 1, kClauses do
            if stagePop[c] then
                kUsed = kUsed + 1
                remap[c] = kUsed
                if stageMatched[c] then kMatchedStages = kMatchedStages + 1 end
            end
        end
        if kUsed < 2 then return end
        -- Guard prior-turn / plan-derived staging against unrelated Turn-2 orders
        if requireMatch and (kMatchedStages < 2 or matchedSteps * 2 < n) then return end
        for i = 1, n do stage[i] = remap[stage[i]] or 1 end

        wireStagesByTerminalShip(n, stage, p, ctx, deps, kUsed)
    end

    local edges = {}
    for i = 1, n do
        for _, d in ipairs(deps[i]) do
            if d >= 1 and d <= n and d ~= i and #edges < 128 then
                edges[#edges + 1] = { d, i }
            end
        end
    end
    if #edges == 0 then return end

    local payload = p
    local maxStage = 1
    for i = 1, payload.n do
        local stg = stage[i] or 1
        if stg > maxStage then maxStage = stg end
        payload["afstage" .. i] = stg
        payload["aforig" .. i] = 0
    end
    payload.afec = #edges
    for i = 1, #edges do
        payload["afsrc" .. i] = edges[i][1]
        payload["afdst" .. i] = edges[i][2]
    end

    if (not payload.plantext or payload.plantext == "") and A.OpStamp then
        local parts = {}
        for s = 1, maxStage do
            local items = {}
            for i = 1, payload.n do
                if (stage[i] or 1) == s then
                    local who = tostring(payload["h" .. i] or "")
                    if who == "" then who = "self" end
                    local vb = tostring(payload["v" .. i] or "task")
                    local dest = tostring(payload["s" .. i] or "")
                    if dest == "" then dest = tostring(payload["e" .. i] or payload["t" .. i] or "") end
                    items[#items + 1] = who .. " " .. vb .. (dest ~= "" and (" " .. dest) or "")
                end
            end
            if #items > 0 then
                parts[#parts + 1] = "PHASE " .. s .. " (Stage " .. s .. ") [" .. (s == 1 and "active" or "pending") .. "]: " .. table.concat(items, ", ")
            end
        end
        local body = table.concat(parts, " // ")
        local seedTok = A.ResolveNpcToken and ctx and A.ResolveNpcToken(ctx) or ""
        local fac = (ctx and tostring(ctx.real_facid or "") == "player") and "player" or (ctx and ctx.real_facid) or "player"
        local stamped = A.OpStamp(body, ctx and ctx.plan, nil, sourceText, true, fac, seedTok, A.OpNamesTaken and A.OpNamesTaken() or nil)
        payload.opchainplan = tostring(stamped or body):sub(1, 1200)
    end
    log("OPCHAIN attached stages=" .. tostring(maxStage) .. " edges=" .. tostring(#edges) .. " steps=" .. tostring(payload.n) .. " src=" .. tostring(sourceKind))
end

local COLLECTIVE_GROUP_COUNTS = {
    { "%f[%a]both%s+ships%f[%A]", 2 },
    { "%f[%a]both%s+vessels%f[%A]", 2 },
    { "%f[%a]both%s+of%s+them%f[%A]", 2 },
    { "%f[%a]all%s+two%f[%A]", 2 },
    { "%f[%a]all%s+2%f[%A]", 2 },
    { "%f[%a]both%f[%A]", 2 },
    { "%f[%a]all%s+three%f[%A]", 3 },
    { "%f[%a]all%s+3%f[%A]", 3 },
    { "%f[%a]the%s+three%f[%A]", 3 },
    { "%f[%a]all%s+four%f[%A]", 4 },
    { "%f[%a]all%s+4%f[%A]", 4 },
    { "%f[%a]all%s+five%f[%A]", 5 },
    { "%f[%a]all%s+5%f[%A]", 5 },
    { "%f[%a]all%s+of%s+them%f[%A]", 0 },
    { "%f[%a]all%s+of%s+the%s+ships%f[%A]", 0 },
    { "%f[%a]all%s+ships%f[%A]", 0 },
    { "%f[%a]all%s+vessels%f[%A]", 0 },
    { "%f[%a]everyone%f[%A]", 0 },
}

local EXCLUSION_CUES = {
    "except", "excluding", "without", "cannot", "can't", "won't", "will not",
    "unable", "refus", "declin", "stay", "remain", "keep patrolling", "hold back",
    "left behind", "not joining",
}

local function detectCollectiveClauseCount(clauseLow)
    for _, row in ipairs(COLLECTIVE_GROUP_COUNTS) do
        if clauseLow:find(row[1]) then return row[2] end
    end
    return nil
end

local function shipAliasesForGroup(who, ctx)
    local out, seen = {}, {}
    local function add(s)
        local k = tostring(s or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
        if #k >= 3 and not seen[k] then seen[k] = true; out[#out + 1] = k end
    end
    local w = tostring(who or "")
    add(w)
    local id = A.IdOnly and A.IdOnly(w) or w
    add(id)
    for _, nm in ipairs(shipNamesForId(tostring(id):lower(), ctx)) do add(nm) end
    return out
end

local function shipExcludedInText(lowText, aliases)
    if type(lowText) ~= "string" or lowText == "" then return false end
    for _, a in ipairs(aliases) do
        local pos = 1
        while pos <= #lowText do
            local s, e = lowText:find(a, pos, true)
            if not s then break end
            local win = lowText:sub(math.max(1, s - 60), math.min(#lowText, e + 75))
            for _, cue in ipairs(EXCLUSION_CUES) do
                if win:find(cue, 1, true) then return true end
            end
            pos = e + 1
        end
    end
    return false
end

local function makeTempStepPayload(st, text)
    local verb = tostring(st.verb or ""):lower()
    local sp = {
        v1 = st.verb or "",
        s1 = st.sector or "",
        h1 = st.who or "",
    }
    if verb == "escort" or verb == "guard" or verb == "follow" then
        local tgt = st.target or ""
        if A.PlayerEscortTarget then tgt = A.PlayerEscortTarget(tgt, text) end
        sp.e1 = tgt
    else
        sp.t1 = st.target
    end
    return sp
end

-- FIX-OPCHAIN-913 (FIX 1): when a chained instruction directs a collective back-reference
-- ("all three", "both", "all of them") at a later stage and the model emitted only a strict subset of
-- the earlier-stage ships without refusing/excluding the missing ship(s), complete the common step(s).
function A.OpChainCompleteAllGroup(olist, text, reply, ctx, extra)
    if type(olist) ~= "table" or #olist < 3 then return 0 end
    local mode = A.ChainedOrderMode and A.ChainedOrderMode() or nil
    if mode ~= nil and tonumber(mode) == 0 then return 0 end
    local clauses = A.OpChainResolveClauses and A.OpChainResolveClauses(text, ctx, extra) or nil
    if not clauses or #clauses < 2 then return 0 end

    local kClauses = math.min(8, #clauses)
    local cLow = {}
    for c = 1, kClauses do cLow[c] = clauses[c]:lower() end

    local stepStage, shipFloor, stagePop, highestSeen = {}, {}, {}, 1
    local authSet = {}
    if type(ctx) == "table" and type(ctx._authChain) == "table" then
        for _, aid in ipairs(ctx._authChain) do authSet[tostring(aid)] = true end
    end

    for i = 1, #olist do
        local st = olist[i]
        if type(st) == "table" then
            local sp = makeTempStepPayload(st, text)
            local sk = stepRecipientKey(sp, 1, ctx)
            local minC = shipFloor[sk] or 1
            local bestC, bestScore = minC, -1
            for c = minC, kClauses do
                local sc = scoreStepClause(cLow[c], c, sp, 1, st, ctx)
                if sc > bestScore then
                    bestScore, bestC = sc, c
                elseif sc == bestScore and sc > 0 and not stagePop[c] and stagePop[bestC] and c == highestSeen + 1 then
                    bestC = c
                end
            end
            if bestScore == 0 and minC == 1 and highestSeen < kClauses and stagePop[highestSeen] then
                bestC = highestSeen
            end
            stepStage[i] = bestC
            shipFloor[sk] = bestC
            stagePop[bestC] = (stagePop[bestC] or 0) + 1
            if bestC > highestSeen then highestSeen = bestC end
        end
    end

    local replyLow = tostring(reply or ""):lower():gsub("’", "'")
    local added = 0
    local baseLen = #olist
    for c = 2, kClauses do
        local want = detectCollectiveClauseCount(cLow[c])
        if want ~= nil then
            local earlierShips, earlierSeen = {}, {}
            for i = 1, baseLen do
                local st = olist[i]
                if type(st) == "table" and (stepStage[i] or 1) < c and tostring(st.who or "") ~= "" then
                    local sp = makeTempStepPayload(st, text)
                    local sk = stepRecipientKey(sp, 1, ctx)
                    local id = A.IdOnly and A.IdOnly(st.who) or tostring(st.who)
                    if sk ~= "" and sk ~= "self" and not earlierSeen[sk] then
                        earlierSeen[sk] = true
                        earlierShips[#earlierShips + 1] = {
                            sk = sk,
                            who = id,
                            auth = authSet[id] == true or tostring(st.verb or ""):lower() == "delegate",
                            aliases = shipAliasesForGroup(id, ctx),
                        }
                    end
                end
            end
            if #earlierShips >= 2 and (want == 0 or #earlierShips == want) then
                local presentShips, presentCount = {}, 0
                local presentShipVerbs = {}
                local tmplByKey, tmplOrder = {}, {}
                for i = 1, baseLen do
                    local st = olist[i]
                    if type(st) == "table" and stepStage[i] == c and tostring(st.who or "") ~= "" then
                        local sp = makeTempStepPayload(st, text)
                        local sk = stepRecipientKey(sp, 1, ctx)
                        if not presentShips[sk] then
                            presentShips[sk] = true
                            presentCount = presentCount + 1
                            presentShipVerbs[sk] = {}
                        end
                        local v = tostring(st.verb or ""):lower()
                        if v ~= "" and v ~= "delegate" then
                            presentShipVerbs[sk][v] = true
                            local tgtNorm = (v == "escort" or v == "guard" or v == "follow")
                                and (A.PlayerEscortTarget and A.PlayerEscortTarget(st.target, text) or tostring(st.target or ""))
                                or tostring(st.target or "")
                            local tKey = v .. "|" .. tgtNorm:lower() .. "|" .. tostring(st.sector or ""):lower()
                            if not tmplByKey[tKey] then
                                tmplByKey[tKey] = { sample = st, holders = {}, holderCount = 0 }
                                tmplOrder[#tmplOrder + 1] = tKey
                            end
                            if not tmplByKey[tKey].holders[sk] then
                                tmplByKey[tKey].holders[sk] = true
                                tmplByKey[tKey].holderCount = tmplByKey[tKey].holderCount + 1
                            end
                        end
                    end
                end
                local needHolders = (presentCount >= 2) and math.min(2, presentCount) or 1
                if presentCount >= 1 then
                    for _, m in ipairs(earlierShips) do
                        local anyMissingVerb = false
                        for _, tKey in ipairs(tmplOrder) do
                            local info = tmplByKey[tKey]
                            if info.holderCount >= needHolders and (not presentShipVerbs[m.sk] or not presentShipVerbs[m.sk][tostring(info.sample.verb or ""):lower()]) then
                                anyMissingVerb = true
                                break
                            end
                        end
                        if anyMissingVerb and not shipExcludedInText(replyLow, m.aliases) and not shipExcludedInText(cLow[c], m.aliases) then
                            presentShipVerbs[m.sk] = presentShipVerbs[m.sk] or {}
                            for _, tKey in ipairs(tmplOrder) do
                                local info = tmplByKey[tKey]
                                local v = tostring(info.sample.verb or ""):lower()
                                if info.holderCount >= needHolders and not presentShipVerbs[m.sk][v] then
                                    local clone = {}
                                    for k, val in pairs(info.sample) do
                                        if k ~= "_modelIdx" then clone[k] = val end
                                    end
                                    clone.who = m.who
                                    if info.sample._modelIdx then clone._modelIdx = info.sample._modelIdx end
                                    if m.auth and A.AuthChainStep and ctx then
                                        A.AuthChainStep(clone, ctx)
                                    end
                                    presentShipVerbs[m.sk][v] = true
                                    olist[#olist + 1] = clone
                                    added = added + 1
                                    log("OPCHAIN ALL-GROUP COMPLETE: added missing " .. tostring(clone.verb) .. " for " .. tostring(clone.who) .. " (stage " .. tostring(c) .. ")")
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    return added
end

local OPCHAIN_NON_STEP = {
    afstage = true, aforig = true, afsrc = true, afdst = true,
    chi = true, chmi = true, attackbf = true, attackbi = true,
    opp = true, opk = true, opw = true, ops = true, opid = true, opbv = true,
    opdr = true, opmins = true, opcv = true, opce = true, opwp = true, oprc = true, opri = true,
}

local OPCHAIN_GLOBALS = {
    rqex = true, chn = true, chmn = true, chseed = true, chself = true,
    attackbfn = true, attackbinc = true, rseed = true, ncmcap = true, ncmseed = true,
    tr1 = true, tr2 = true, tr3 = true, mn1 = true, mn2 = true, mn3 = true,
}

local function onOpChainFire(_, wire)
    if type(wire) ~= "string" or #wire > 64000 or not AddUITriggeredEvent then return end
    local head, kvBlob = wire:match("^([^~]+)~?(.*)$")
    if not head then return end
    local hf = operationFields(head)
    local cmdid, chainid, seed, stepCsv = hf[1], hf[2], hf[3], hf[4]
    if not cmdid or not cmdid:match("^%u%u%u%-%d%d%d$") or not chainid or chainid == "" or not stepCsv or stepCsv == "" then
        return
    end
    local unlocked = {}
    for tok in stepCsv:gmatch("%d+") do
        local sn = tonumber(tok)
        if sn and sn >= 1 and sn <= 64 then unlocked[#unlocked + 1] = sn end
    end
    if #unlocked == 0 then return end

    local saved = {}
    for entry in (kvBlob or ""):gmatch("[^~]+") do
        local eq = entry:find("=", 1, true)
        if eq and eq > 1 then
            local k = entry:sub(1, eq - 1):gsub("^%$", "")
            local rawV = entry:sub(eq + 1)
            if rawV:sub(1, 1) == "#" then
                saved[k] = tonumber(rawV:sub(2)) or 0
            else
                saved[k] = operationText(rawV)
            end
        end
    end

    local tbl = {
        n = #unlocked,
        opchaincmd = cmdid,
        opchainid = chainid,
        opchainseed = tostring(seed or ""),
    }
    for k, v in pairs(saved) do
        if OPCHAIN_GLOBALS[k] or k:match("^chi%d+$") or k:match("^chmi%d+$") or k:match("^attackbf%d+$") or k:match("^attackbi%d+$") then
            tbl[k] = v
        end
    end
    for idx, origSi in ipairs(unlocked) do
        local suffix = tostring(origSi)
        for k, v in pairs(saved) do
            local prefix, num = k:match("^([a-zA-Z]+)(%d+)$")
            if prefix and num == suffix and not OPCHAIN_NON_STEP[prefix] then
                tbl[prefix .. idx] = v
            end
        end
        tbl["aforig" .. idx] = origSi
        tbl["afstage" .. idx] = tonumber(saved["afstage" .. origSi]) or 1
    end
    log("OPCHAIN fire cmdid=" .. cmdid .. " chain=" .. chainid .. " unlocked=[" .. stepCsv .. "]")
    pcall(AddUITriggeredEvent, "ai_influence", "player_orders", tbl)
end

local TEMPORAL_PREAMBLE_PATTERNS = {
    "^as soon as ", "^once ", "^when ", "^after ", "^upon ", "^following ",
}

local function hasAnyClauseVerbCue(low)
    for _, row in ipairs(CLAUSE_VERB_CUES) do
        for _, w in ipairs(row[1]) do
            if matchClauseCue(low, w) then return true end
        end
    end
    return false
end

-- SPEC-HINT-CLAUSE-1: strip leading completion preambles ("When the 5-minute patrol is done, ...")
-- without stripping direct constraints like "For 5 minutes, patrol Argon Prime".
local function stripTemporalPreamble(clause)
    local trimmed = tostring(clause or ""):gsub("^%s+", ""):gsub("[%s.,;:%-]+$", "")
    if trimmed == "" then return "" end
    local body = trimmed
        :gsub("^[Aa]nd%s+", "")
        :gsub("^[Tt]hen[,%s]+", "")
        :gsub("^[Aa]fterwards?[,%s]+", "")
        :gsub("^%s+", "")
    local commaPos = body:find(",", 1, true)
    if commaPos then
        local head = body:sub(1, commaPos - 1):lower():gsub("^%s+", ""):gsub("%s+$", "")
        local tail = body:sub(commaPos + 1):gsub("^%s+", "")
        if tail ~= "" and tail:find("%a%a+") then
            for _, pat in ipairs(TEMPORAL_PREAMBLE_PATTERNS) do
                if head:match(pat) then
                    return tail
                end
            end
        end
    end
    return trimmed
end

local function splitByDelimIfVerbful(seg, delimPat, requireAll)
    local parts, verbParts, verbful = {}, {}, 0
    local cur = 1
    while cur <= #seg do
        local ds, de = seg:find(delimPat, cur)
        local piece = ds and seg:sub(cur, ds - 1) or seg:sub(cur)
        piece = piece:gsub("^%s+", ""):gsub("[%s.,;:%-]+$", "")
        if piece ~= "" then
            parts[#parts + 1] = piece
            if hasAnyClauseVerbCue(piece:lower()) then
                verbful = verbful + 1
                verbParts[#verbParts + 1] = piece
            end
        end
        if not ds then break end
        cur = de + 1
    end
    if requireAll ~= false then
        if #parts >= 2 and verbful == #parts then return parts end
    else
        if #verbParts >= 2 then return verbParts end
    end
    return nil
end

local function splitStepHintClauses(text)
    local raw = tostring(text or "")
    if raw == "" then return nil end
    local base = A.SplitChainedClauses(raw) or { raw }
    local afterSentences = {}
    for _, seg in ipairs(base) do
        local sub = splitByDelimIfVerbful(seg, "[.;?!]+%s+", false)
        if sub then
            for _, p in ipairs(sub) do afterSentences[#afterSentences + 1] = p end
        else
            afterSentences[#afterSentences + 1] = seg
        end
    end
    local out = {}
    for _, seg in ipairs(afterSentences) do
        local clean = stripTemporalPreamble(seg)
        local sub = splitByDelimIfVerbful(clean, ",%s+", true)
        if sub then
            for _, p in ipairs(sub) do
                local c = stripTemporalPreamble(p)
                if c ~= "" then out[#out + 1] = c end
            end
        elseif clean ~= "" then
            out[#out + 1] = clean
        end
    end
    if #out < 2 then return nil end
    return out
end

function A.StepHintText(text, step, olist, p, idx, ctx)
    local raw = tostring(text or "")
    if raw == "" then return "" end
    if type(olist) ~= "table" or #olist <= 1 or type(step) ~= "table" then return raw end
    local clauses = splitStepHintClauses(raw)
    if not clauses then return raw end
    local effIdx = tonumber(idx) or 1
    local bestC, bestScore, tieCount = nil, -1, 0
    for cIdx, clause in ipairs(clauses) do
        local sc = scoreStepClause(clause:lower(), cIdx, p, effIdx, step, ctx)
        if sc > bestScore then
            bestScore, bestC, tieCount = sc, cIdx, 1
        elseif sc == bestScore then
            tieCount = tieCount + 1
        end
    end
    if not bestC or bestScore < 4 or tieCount > 1 then return "" end
    return clauses[bestC]
end

A._onOpChainFire = onOpChainFire
if RegisterEvent then RegisterEvent("AIChat.opchain_fire", onOpChainFire) end

log("aic_operations.lua loaded")
