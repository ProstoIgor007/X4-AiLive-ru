-- aic_fleet_board.lua - UI-17 THE FLEET BOARD, the facts (the approved "AiLive UI - Every Screen" canvas, Main board: the
-- operations room). Pure: every function takes the stores it reads and returns plain rows; aic_fleet_boardui.lua draws them.
-- Who reads it: the FLEET tab (BOARD look), the player. Every word comes from an owner, never from a model's claim:
--   WAITING ON YOU        the Orders of the Day (CorpsOrders, aic_corps_board.lua) - decisions only the player can make
--   LOSSES AND RECORD     named battles with the player's own losses (the battles store, kept in the save)
--   OPERATIONS UNDER WAY  each officer on the tracker snapshot (TrackerRows): his mandate, his ship's CURRENT order, his
--                         ships, his last outcomes; the state is read from those, and counted for the filters
--   ORDER FLOW            the flow ring (TrackerRecordOutcome/End): YOUR ORDERS (auto = false) and YOUR OFFICERS' ORDERS
--                         (auto = true), each step in the report verbs. The ring is this session's; after a reload each
--                         officer's last order set comes back from the save ("last on record") - the board says so.
--   ENEMY SITUATION       hostiles near an officer (engine) and reported military intel (with how it was learned)
--   GOVERNORS AND CARGO   seated governors (engine snapshot) and cargo bought that is still on its way
-- SETTINGS > MILITARY > TRACKING "FLEET tab look": BOARD (default) / CLASSIC (the folding sections, unchanged).
AI_Influence = AI_Influence or {}
local A = AI_Influence
A.FLEETB = A.FLEETB or { look = 1 }
A.FLEETB.MAX_OPS, A.FLEETB.MAX_FLOW, A.FLEETB.MAX_LOSS = 40, 40, 6

local function s(x) return tostring(x == nil and "" or x) end

-- ---------------------------------------------------------------- one step's outcome in the report verbs (contract row)
-- status = MD's word for the step, ended = MD's word when the watched order ended. ACCEPTED is not UNDER WAY: only the
-- ship's current order (live) can say it is running; without that it stays ACCEPTED.
local ENDED = { FINISHED = { "DONE", "good", "ran to its end" }, CANCELLED = { "CANCELLED", "dim", "cancelled before it finished" },
                REPLACED = { "CANCELLED", "dim", "replaced by a newer order" }, INVALIDATED = { "FAILED", "bad", "could no longer be carried out" },
                UNKNOWN = { "NOT CONFIRMED", "dim", "the end was not seen" } }
local STATUS = { REFUSED = { "REFUSED", "bad" }, REJECTED = { "REFUSED", "bad" }, FAILED = { "FAILED", "bad" },
                 INVALID = { "FAILED", "bad" }, SKIPPED = { "NO ORDER GIVEN", "dim" }, HELD = { "WAITING ON YOU", "npc" } }
function A.FleetStepVerb(st, running)
    st = type(st) == "table" and st or {}
    -- an end MD watched; an "order ended" row (TrackerRecordEnd with no step left in the ring) carries it as its status
    -- (live 166: Callum's "FINISHED - the order ran to its end" read NOT CONFIRMED)
    local e = ENDED[s(st.ended):upper()] or ENDED[s(st.status):upper()]
    -- 221 live: the ship's own log holds a failure over this step's run (TrackerRecordEnd) - it ended, but not as ordered
    if e and e[1] == "DONE" and s(st.fail) ~= "" then return { verb = "FAILED", col = "bad", why = s(st.fail) } end
    -- 642 (live 641: the row read "DONE - ran to its end" where the record held "Reached Second Contact II Flashpoint"): what the
    -- order did, when its record says so (aic_tracker.lua TrackerEndDeed)
    if e and e[1] == "DONE" and s(st.did) ~= "" then return { verb = e[1], col = e[2], why = (s(st.did):gsub("%.%s*$", "")) } end
    if e then return { verb = e[1], col = e[2], why = e[3] } end
    local status = s(st.status):upper()
    local m = STATUS[status]
    if m then return { verb = m[1], col = m[2], why = s(st.why) } end
    if status == "ACCEPTED" then
        if running then return { verb = "UNDER WAY", col = "good", why = "their ship is on it now" } end
        return { verb = "ACCEPTED", col = "accent", why = s(st.why) }
    end
    return { verb = "NOT CONFIRMED", col = "dim", why = s(st.why) }
end

-- the order a ship is flying, in plain words: the engine's order id read through the game-text table (aic_plaintext.lua
-- ORDER_WORDS: Wait = hold, ProtectPosition = guard, Patrol = patrol); live 166 drew "now: ProtectPosition"
local IDLE_ORDERS = { [""] = true, none = true, ["nil"] = true }
local HOLDS = { hold = true, guard = true, dock = true }
local function orderWord(o)
    o = s(o)
    if IDLE_ORDERS[o] then return nil end
    return (A.ORDER_WORDS and A.ORDER_WORDS[o]) or o:lower()
end
local function orderWords(o) return orderWord(o) or "no orders" end
local function plainWhy(t) t = s(t); t = A.OrderWords and A.OrderWords(t) or t; return A.StepWords and A.StepWords(t) or t end   -- 643
-- pure (647, live 643: a move she was flying read "ACCEPTED - Aquila now on hold"): the engine's move-and-wait order is named for
-- its wait, so for a MOVE step the ship is "now moving"; any other step, and any other outcome, is left as it is
function A.FleetMoveWhy(step, why)
    why = s(why)
    if s(step):lower():find("goto[_ ]sector") or s(step):lower():find("^step%s*%d+%s+move%f[%A]") then
        why = why:gsub(" now on hold%s*$", " now moving")
    end
    return why
end
local function isRunning(order, stepText)
    local word = orderWord(order)
    if not word then return false end
    local verb = s(stepText):lower():match("^step%s*%d+%s+(%a+)") or s(stepText):lower():match("(%a+)")
    return verb ~= nil and (word:find(verb, 1, true) ~= nil or s(order):lower():find(verb, 1, true) ~= nil)
end
-- his mission is RUNNING only while his ship flies an order the operation names (patrol for a patrol), never a hold or a
-- guard post it fell back to (live 166: a finished patrol's officer on ProtectPosition, two on Wait, all read UNDER WAY)
local function missionRunning(order, plantext)
    local word = orderWord(order)
    if not word or HOLDS[word] then return false end
    local task = s(plantext):lower():gsub("^%s*operation%s+.-%s*//%s*", "")
    return task:find(word, 1, true) ~= nil
end

-- ---------------------------------------------------------------- OPERATIONS UNDER WAY
-- rows = TrackerRows(snap); waitingToks = { [officer token] = true } for officers an open Orders of the Day item is about;
-- tokOf(seed) -> the officer token; opName(plantext) -> the operation's name or nil.
-- -> { cards = {...}, counts = { UNDER WAY = n, ... ALL = n } }
A.FLEET_STATES = { "UNDER WAY", "WAITING", "FAILED", "STANDING", "IDLE" }
-- 222 live: Danielle Sato's last order set failed in flight (both legs "Unable to reach destination.") and her card still read
-- STANDING - the card's outcomes are the dispatch lines, which never hear an end. flow (newest first) -> { [cmdid] = true } for
-- each officer whose NEWEST order set holds a FAILED or REFUSED step; a newer set clears it.
function A.FleetFlowFailed(flow)
    local out, seen = {}, {}
    for _, e in ipairs(flow or {}) do
        local id = type(e) == "table" and s(e.cmdid) or ""
        if id ~= "" and not seen[id] then
            seen[id] = true
            for _, st in ipairs(e.steps or {}) do
                local v = A.FleetStepVerb(st, false).verb
                if v == "FAILED" or v == "REFUSED" then out[id] = true; break end
            end
        end
    end
    return out
end

-- CLAUDE (Codex paused) 633 (live 2026-11-13: a Lance Corporal leading a wing stood among the "officers on the board" with no
-- rank): pure - the rank a card shows before its leader's name. A pilot of the non-commissioned ranks by the grade on his
-- record (none while he is not yet graded); an officer by the rank the CORPS board gives him; nil when the roster has no word.
function A.FleetWhoTitle(seed, st, officers, registry)
    local sd = s(seed)
    if sd == "" then return nil end
    local tok = "npc" .. sd:gsub("%-", "m")
    local n = (type(st) == "table" and st.ncmMode == true and type(st.ncm) == "table") and st.ncm[tok] or nil
    if type(n) == "table" and A.NcmRankAt then
        local r = A.NcmRankAt(n.grade, n.track, A.NCM_RANK_NAMES)
        if type(r) == "table" and s(r.title) ~= "" then return s(r.title) end
    end
    if A.CorpsNcmMember and A.CorpsNcmMember(st, tok) then return nil end
    if not (A.CorpsRankOf and A.CorpsTitle) then return nil end
    for _, o in ipairs(officers or {}) do
        if type(o) == "table" and o.token == tok then
            local rk = A.CorpsRankOf(o, registry)
            local t = A.CorpsTitle(rk)
            return (t and s(t) ~= "") and s(t) or nil
        end
    end
    return nil
end

-- pure (634, live 2026-11-13: "8 OFFICERS ON THE BOARD" with three pilots of the non-commissioned ranks among them): the count
-- over the operations cards - OFFICERS when every leader is one, LEADERS when a pilot of the non-commissioned ranks leads too
function A.FleetBoardCountText(cards, st)
    local n, ncm = 0, 0
    for _, c in ipairs(cards or {}) do
        n = n + 1
        local sd = s(type(c) == "table" and c.seed or "")
        if sd ~= "" and A.CorpsNcmMember and A.CorpsNcmMember(st, "npc" .. sd:gsub("%-", "m")) then ncm = ncm + 1 end
    end
    return n .. " " .. ((ncm > 0) and "LEADER" or "OFFICER") .. ((n == 1) and "" or "S") .. " ON THE BOARD"
end

function A.FleetOps(rows, waitingToks, opName, tokOf, flowFailed)
    local cards, counts = {}, { ALL = 0 }
    for _, k in ipairs(A.FLEET_STATES) do counts[k] = 0 end
    waitingToks = waitingToks or {}
    for ri, r in ipairs(rows or {}) do
        if r.kind == "officer" and type(r.data) == "table" then
            local d = r.data
            local ships, idleShips = 0, 0
            for k = ri + 1, #rows do
                if rows[k].depth <= r.depth then break end
                if rows[k].kind == "ship" then ships = ships + 1; if rows[k].data.idle then idleShips = idleShips + 1 end end
            end
            local steps = A.TrackerSteps and A.TrackerSteps(d.outc) or {}
            local failed = flowFailed and flowFailed[s(d.id)] or false
            for _, st in ipairs(steps) do
                local v = A.FleetStepVerb(st, false).verb
                if v == "REFUSED" or v == "FAILED" then failed = true end
            end
            local mission = (s(d.state) == "active") or d.plan == true
            local busy = not IDLE_ORDERS[s(d.order)]
            local state
            local tok = (tokOf and s(d.seed) ~= "") and tokOf(s(d.seed)) or nil
            if tok and waitingToks[s(tok)] then state = "WAITING"
            elseif mission and missionRunning(d.order, d.plantext) then state = "UNDER WAY"
            elseif failed then state = "FAILED"
            elseif busy then state = "STANDING"
            else state = "IDLE" end
            counts[state] = counts[state] + 1
            counts.ALL = counts.ALL + 1
            local op = opName and opName(s(d.plantext)) or nil
            cards[#cards + 1] = { id = s(d.id), who = (s(d.pilot) ~= "" and s(d.pilot) or s(d.name)), ship = s(d.name), seed = s(d.seed),
                post = d.billet and (s(d.billet) .. (d.acting and " (acting)" or "")) or "", state = state,
                op = op or (mission and "their mission" or ""), now = orderWords(d.order), where = s(d.sector),
                ships = ships, idle = idleShips, hull = tonumber(d.hull) or 100,
                from = (s(d.from) == "player") and "you" or s(d.from),
                mission = mission,   -- an operation of his own: the card can TRACK it in the Mission Manager (#753, live 2026-11-04)
                opName = op }
        end
    end
    return { cards = cards, counts = counts }
end

function A.FleetFilter(cards, state)
    if not state or state == "ALL" then return cards or {} end
    local out = {}
    for _, c in ipairs(cards or {}) do if c.state == state then out[#out + 1] = c end end
    return out
end

-- ---------------------------------------------------------------- ORDER FLOW
-- flow = AI_Influence._flow (newest first); live = { [cmdid] = current order } from the snapshot; names = { [cmdid] = who }.
-- -> { mine = rows, chain = rows }; one row per step: when, who, said, order, out (verb), col, why
local function stepVerb(t) return s(t):lower():match("^step%s*%d+%s+(%a+)") end
function A.FleetFlow(flow, live, names, clock)
    local mine, chain = {}, {}
    live, names = live or {}, names or {}
    -- an end MD reported after a reload arrives as its own "order ended" row (its step text need not match the restored
    -- one: "patrol to DDY-209" vs "patrol"); a restored ACCEPTED step of the same ship and verb has ended with it (live 166:
    -- Callum's restored "ACCEPTED - Asgard now on Patrol" stood under his own FINISHED)
    local endedBy = {}
    for _, e in ipairs(flow or {}) do
        if type(e) == "table" and s(e.src) == "order ended" then
            for _, st in ipairs(e.steps or {}) do
                local vb = stepVerb(st.step)
                if vb then endedBy[s(e.cmdid) .. "|" .. vb] = endedBy[s(e.cmdid) .. "|" .. vb] or s(st.status) end
            end
        end
    end
    for _, e in ipairs(flow or {}) do
        if type(e) == "table" then
            local list = e.auto and chain or mine
            local who = names[s(e.cmdid)] or s(e.cmdid)
            local src = s(e.src)
            local said = (s(e.words) ~= "") and ('"' .. s(e.words) .. '"') or ((src ~= "" and src ~= "you") and ("(" .. src .. ")") or "-")
            -- MD's stored record keeps a step's ACCEPTED line and appends its end ("...: ACCEPTED - ...; ...: FINISHED - ...")
            -- (live 167: every restored officer drew twice - "hold ... UNDER WAY" over its own "hold ... DONE"). A step whose end
            -- is recorded later in the same entry is drawn once, with that end.
            local endedHere = {}
            for _, st in ipairs(e.steps or {}) do
                if ENDED[s(st.status):upper()] and stepVerb(st.step) then endedHere[stepVerb(st.step)] = true end
            end
            for _, st in ipairs(e.steps or {}) do
              if not (s(st.status):upper() == "ACCEPTED" and not st.ended and endedHere[s(stepVerb(st.step))]) then
                local late = (tonumber(e.t) == 0 and not st.ended and s(st.status):upper() == "ACCEPTED")
                    and endedBy[s(e.cmdid) .. "|" .. s(stepVerb(st.step))] or nil
                local st2 = late and { step = st.step, status = st.status, ended = late, why = st.why } or st
                local v = A.FleetStepVerb(st2, isRunning(live[s(e.cmdid)], st.step) and not st2.ended)
                list[#list + 1] = { when = (clock and tonumber(e.t) and e.t > 0) and clock(e.t) or (tonumber(e.t) == 0 and "on record" or ""),
                    who = (e.auto and who or ("You -> " .. who)), said = said, order = plainWhy(st.step), out = v.verb, col = v.col,
                    why = A.FleetMoveWhy(st.step, plainWhy((v.why ~= "" and v.why) or s(st.why))) }   -- 647
                if #list >= A.FLEETB.MAX_FLOW then break end
              end
            end
        end
    end
    return { mine = mine, chain = chain }
end

-- What the ORDER FLOW says about itself (live 1108b444): after a reload the restored "on record" sets sit under YOUR
-- OFFICERS' ORDERS (the save keeps each officer's last set, not who gave it), while YOUR ORDERS said they "come back from
-- the save" - a player saw an empty list and thought his orders were gone. rows = A.FleetFlow(...); tab = "MINE" | "CHAIN"
-- -> { empty = line or nil, foot = line or nil }
function A.FleetFlowNote(rows, tab)
    rows = rows or {}
    local mine, chain, onRecord = rows.mine or {}, rows.chain or {}, 0
    for _, r in ipairs(chain) do if r.when == "on record" then onRecord = onRecord + 1 end end
    if tab == "CHAIN" then
        return { empty = (#chain == 0) and "No order of your officers' own this session." or nil }   -- SHOW-DONT-TELL-1 (516)
    end
    return { empty = (#mine == 0) and "No order of yours this session." or nil }
end

-- ---------------------------------------------------------------- WAITING ON YOU (Orders of the Day) and their officers
-- orders = CorpsOrders(st, officers, ctx) -> rows { kind, col, text, act, token } (the CORPS board's own actions, drawn the
-- same way) and { [officer token] = true } for the officers those decisions are about
function A.FleetWaiting(orders)
    local out, toks = {}, {}
    for _, o in ipairs(orders or {}) do
        if type(o) == "table" then
            out[#out + 1] = { kind = s(o.kind):upper(), col = s(o.color ~= nil and o.color or "npc"), text = s(o.text),
                              act = type(o.act) == "table" and o.act or {}, token = o.token }
            if o.token then toks[s(o.token)] = true end
        end
    end
    return out, toks
end

-- ---------------------------------------------------------------- LOSSES AND RECORD (named battles, own side)
-- list = AI_Influence._battles.list (aic_battles.lua, kept in the save; OLDEST first): { sec, hour, lost = { fac = n },
-- kill = { fac = n }, notable = "Titan of player, ...", names = { side = name } }. Only battles the player's side fought.
-- -> rows { when, text, bad } newest first; the battle's name is the one the player's own people gave it
-- UI-17 slice 2: a single ship lost is not a battle (live 166: "No battle of ours is on record yet" with FALLEN Tosi Wo in the
-- messages). lossLog = AI_Influence._mia.losses (aic_search.lua, kept in the save; OLDEST first): { id, ship, sector, seed,
-- name, d }; mia = AI_Influence._mia.list: { seed, name, state = adrift | recovered | fallen }. Each loss names its commander's
-- fate only as the MIA register has it - nothing is guessed.
-- pure (live 267): a loss read "day 1" and a battle "hour 43" - both stamps are the ledger's HOUR clock (loss d = A.GameDay;
-- battle hour = player.age / 1h), and neither reads like the game. -> how long ago, as a player says it; "" when unknown
function A.FleetAgo(hoursAgo)
    local h = tonumber(hoursAgo)
    if h == nil or h < 0 then return "" end
    h = math.floor(h)
    if h < 1 then return "this hour" end
    if h < 48 then return h .. " h ago" end
    return math.floor(h / 24) .. " days ago"
end
-- TIME-WORDS (DEC-111, Ken 2026-11-05): EVENTS read in real game time, careers keep service days. INTEL ages and the CORPS LOG
-- word their hour stamps through this one function (read at call time), so every screen says "how long ago" the same way.
A.TimeAgo = A.FleetAgo
local function agoOf(stamp, nowHour)
    if tonumber(stamp) == nil or tonumber(nowHour) == nil then return "" end
    return A.FleetAgo(tonumber(nowHour) - tonumber(stamp))
end
local FATE = { adrift = "adrift in a space suit", recovered = "recovered", fallen = "fallen" }
function A.FleetShipLosses(lossLog, mia, nowHour)
    local out, fate = {}, {}
    for _, m in ipairs(type(mia) == "table" and mia or {}) do
        if type(m) == "table" and s(m.seed) ~= "" then fate[s(m.seed)] = s(m.state) end
    end
    lossLog = type(lossLog) == "table" and lossLog or {}
    for i = #lossLog, 1, -1 do
        local e = lossLog[i]
        if type(e) == "table" then
            local f = FATE[fate[s(e.seed)] or ""]
            out[#out + 1] = { when = agoOf(e.d, nowHour), bad = true,
                text = "The " .. s(e.ship ~= nil and e.ship or "ship") .. (s(e.id) ~= "" and (" (" .. s(e.id) .. ")") or "") .. " lost"
                    .. (s(e.sector) ~= "" and (" in " .. s(e.sector)) or "")
                    .. ((s(e.name) ~= "") and (" - " .. s(e.name) .. (f and (" " .. f) or "")) or "") }
            if #out >= A.FLEETB.MAX_LOSS then break end
        end
    end
    return out
end

function A.FleetLosses(list, ownLosses, nowHour)
    local out = {}
    list = type(list) == "table" and list or {}
    for i = #list, 1, -1 do
        local b = list[i]
        if type(b) == "table" and type(b.lost) == "table" and (b.lost.player ~= nil or (type(b.kill) == "table" and b.kill.player ~= nil)) then
            local mine = tonumber(b.lost.player) or 0
            local theirs = 0
            for f, n in pairs(b.lost) do if f ~= "player" then theirs = theirs + (tonumber(n) or 0) end end
            local caps = ownLosses and ownLosses(b.notable, "player") or {}
            local name = (type(b.names) == "table" and b.names.player) or ("the battle of " .. s(b.sec))
            out[#out + 1] = { when = agoOf(b.hour, nowHour),
                bad = mine > 0,
                text = s(name) .. ((type(b.names) == "table" and b.names.player and s(b.sec) ~= "") and (" - " .. s(b.sec)) or "") .. ": "
                    .. ((mine > 0) and (mine .. " of ours lost" .. ((#caps > 0) and (" (" .. table.concat(caps, ", ", 1, math.min(#caps, 3))
                        .. ((#caps > 3) and ", ..." or "") .. ")") or "")) or "none of ours lost")
                    .. ((theirs > 0) and (", " .. theirs .. " of theirs") or "") }
            if #out >= A.FLEETB.MAX_LOSS then break end
        end
    end
    return out
end

-- ================================================================ UI-CANVAS-11 FLEET > OPERATION (approved 2026-11-14, canvas
-- Operation.dc.html): one operation at a time, from Codex's read-only A.OperationLine(cmdid) (aic_operations.lua, DEC98). It draws
-- only what the getter states - engine receipts and observed phase ends - so a phase never reads done before the real orders end
-- (ORDERS-BREADTH). When the getter has nothing it says why, never zero. pic = A.OperationLine(cmdid); cfg = { menu = A.OP_CFG.menu,
-- relay = A.MD_TUNE.oprelay, lead = the officer's name, pick = the phase tab the player chose (nil = the active one) }.
local OP_TASK = {   -- the getter's task states in the report verbs; ACCEPTED is not UNDER WAY (only a live order says that)
    pending = { "NOT STARTED", "dim" }, awaiting = { "NOT ORDERED YET", "npc" }, accepted = { "ACCEPTED", "good" },
    finished = { "DONE", "accent" }, done = { "DONE", "accent" }, failed = { "FAILED", "bad" }, cancelled = { "CANCELLED", "dim" },
    replaced = { "CANCELLED", "dim" }, unconfirmed = { "NOT CONFIRMED", "dim" }, delivered = { "DELIVERED", "good" },
    undelivered = { "NOT DELIVERED", "bad" }, in_transit = { "IN FLIGHT", "npc" },
}
local OP_PHASE = { pending = { "NOT STARTED", "dim" }, active = { "UNDER WAY", "good" }, done = { "DONE", "accent" },
                   unconfirmed = { "NOT CONFIRMED", "dim" } }
local OP_EMPTY = {
    ["awaiting native read"] = "Reading this operation from the fleet's records...",
    ["operation selection changed"] = "The operation changed while it was being read - reading it again...",
    ["operation unavailable"] = "This officer's operation cannot be read right now.",
    ["detailed phases unavailable"] = "This operation was planned before phases were kept on record - its steps are on the officer's card in the operations room.",
    ["incomplete native read"] = "The operation's record did not read in full, so nothing is shown rather than a guess.",
}
A.OP_MENU_FULL = {
    { "RECON", "survey a known area, or go through a known gate and see what is beyond (it is discovered on arrival)." },
    { "ESCORT", "guard a ship or a convoy while it makes its own way to its destination." },
    { "DEFEND", "hold a station or a position for a time, or until a condition is met." },
    { "WAYPOINTS", "reach each place in order and wait there the set time before going on." },
    { "STRIKE", "attack a named target; it is done only when the result is seen." },
    { "BLOCKADE", "cover a point on the approach and stop the traffic allowed to be stopped." },
    { "RELAY", "carry written orders to another element, by courier or by comms (the setting below)." },
    { "PATROL", "sweep a sector." },
}
A.OP_MENU_SHORT = { { "PATROL", "sweep a sector." }, { "ATTACK", "engage a named target." } }

function A.FleetOperationView(pic, cfg)
    cfg = type(cfg) == "table" and cfg or {}
    pic = type(pic) == "table" and pic or {}
    local av = type(pic.available) == "table" and pic.available or {}
    local menuFull = tonumber(cfg.menu) ~= 0
    local relay = tonumber(cfg.relay)
    local out = {
        menu = menuFull and A.OP_MENU_FULL or A.OP_MENU_SHORT,
        settings = {
            { name = "Officers' mission menu", value = menuFull and "FULL" or "PATROL AND ATTACK ONLY" },
            { name = "Orders between elements", value = (relay == 1 and "BY COURIER") or (relay == 0 and "BY COMMS") or "not read yet" },
        },
        elements = {}, phases = {}, relays = {},
    }
    local lead = s(cfg.lead)
    if not av.operation or pic.hasOperation == nil then
        out.title = "OPERATION"
        out.empty = OP_EMPTY[s(pic.reason)] or OP_EMPTY["awaiting native read"]
        out.reading = (pic.reason == nil or pic.reason == "awaiting native read" or pic.reason == "operation selection changed")
        return out
    end
    if pic.hasOperation == false then
        out.title = "OPERATION"
        out.empty = (lead ~= "" and (lead .. " has") or "This officer has") .. " no operation on file."
        return out
    end
    local name = s(pic.name)
    out.title = (name ~= "") and ("OPERATION " .. name:upper()) or "OPERATION"
    out.lead = (lead ~= "") and (lead .. "'s operation") or ""
    local count = #(pic.phases or {})
    if not av.phases then
        out.status = (pic.state == "completed") and "COMPLETED" or "UNDER WAY"
        out.empty = OP_EMPTY[s(pic.reason)] or OP_EMPTY["incomplete native read"]
        return out
    end
    local active
    for _, p in ipairs(pic.phases) do if p.state == "active" then active = p.n end end
    if pic.state == "completed" then out.status, out.statusTone = "COMPLETED", "accent"
    elseif active then out.status, out.statusTone = "PHASE " .. active .. " OF " .. count, "good"
    else out.status, out.statusTone = "NOT CONFIRMED", "dim" end
    -- the elements: each ship that has a task, in order of first appearance; what it is doing now comes from the active phase
    local seen, names = {}, {}
    for _, p in ipairs(pic.phases) do
        for _, st in ipairs(p.steps or {}) do
            local key = s(st.elementId ~= nil and st.elementId or st.element)
            if key ~= "" then
                names[s(st.elementId)] = s(st.element ~= nil and st.element or st.elementId)
                local e = seen[key]
                if not e then
                    e = { name = s(st.element ~= nil and st.element or st.elementId), id = s(st.elementId), now = "", tone = "dim" }
                    seen[key] = e
                    out.elements[#out.elements + 1] = e
                end
                local verb = s(st.verb):upper()
                local word = (OP_TASK[s(st.state)] or OP_TASK.unconfirmed)
                if p.state == "active" then
                    e.now = ((verb ~= "") and verb or "TASK") .. ((s(st.target) ~= "") and (" - " .. s(st.target)) or "") .. " (" .. word[1] .. ")"
                    e.tone = word[2]
                elseif e.now == "" and p.state == "pending" then
                    e.now, e.tone = "held for Phase " .. p.n, "npc"
                elseif p.state == "done" and (e.now == "" or e.tone == "accent") then
                    e.now, e.tone = "Phase " .. p.n .. " done", "accent"
                end
            end
        end
    end
    for _, e in ipairs(out.elements) do if e.now == "" then e.now = "no task now" end end
    -- the phases: the chosen tab, else the active phase, else the last one
    local pick = tonumber(cfg.pick)
    if not pick or pick < 1 or pick > count then pick = active or count end
    out.pick = pick
    for _, p in ipairs(pic.phases) do
        local pw = OP_PHASE[s(p.state)] or OP_PHASE.unconfirmed
        local when
        if p.n == 1 then
            when = (p.state == "pending") and "Starts when the operation is given." or "Started when the operation was given."
        elseif p.state == "pending" then
            when = "Waits for Phase " .. (p.n - 1) .. ": it begins only when every task there has really ended. Until then its orders are held, never sent early."
        else
            when = "Began when every task of Phase " .. (p.n - 1) .. " had really ended."
        end
        if p.state == "done" then when = when .. " Ended: the end of each task was seen."
        elseif p.state == "unconfirmed" then when = when .. " It has passed, but its end was not seen on record." end
        local tasks = {}
        for _, st in ipairs(p.steps or {}) do
            local word = OP_TASK[s(st.state)] or OP_TASK.unconfirmed
            local what = (s(st.target) ~= "") and ("Target: " .. s(st.target)) or "No target named."
            if tonumber(st.duration) then
                local m = math.floor(tonumber(st.duration) / 60 + 0.5)
                what = what .. ((m >= 1) and (" - for " .. m .. " min") or (" - for " .. math.floor(tonumber(st.duration)) .. " s"))
            end
            tasks[#tasks + 1] = { verb = (s(st.verb) ~= "") and s(st.verb):upper() or "TASK",
                element = s(st.element ~= nil and st.element or st.elementId), what = what,
                done = st.doneWhen and s(st.doneWhen) or "no end condition on record", state = word[1], tone = word[2] }
        end
        out.phases[#out.phases + 1] = { n = p.n, label = "PHASE " .. p.n .. " - " .. pw[1], tone = pw[2], when = when, tasks = tasks }
    end
    -- the relay: written orders carried between elements (the getter's own state: IN FLIGHT only when a real courier is on its way)
    for i, r in ipairs(pic.relays or {}) do
        local word = OP_TASK[s(r.state)] or OP_TASK.unconfirmed
        local to = (r.to and names[s(r.to)]) or s(r.to)
        local from = names[s(r.from)] or ((s(r.from) == s(cfg.cmdid) and lead ~= "") and lead) or s(r.from)
        local how = (r.route == "courier") and (" by courier" .. ((s(r.carrier) ~= "") and (" " .. (names[s(r.carrier)] or s(r.carrier))) or ""))
            or (r.route == "comms" and " by comms") or ""
        out.relays[#out.relays + 1] = { n = tostring(i), text = "Phase " .. s(r.phase) .. ": orders from " .. ((from ~= "") and from or "the officer")
            .. " to " .. ((to ~= "") and to or "an element") .. how .. ".", state = word[1], tone = word[2] }
    end
    return out
end

-- the operations the player can open: each officer card with a mission of his own (FleetOps); the chosen one kept while it lasts
function A.FleetOperationPick(cards, chosen, tracked)
    local list, has = {}, {}
    for _, c in ipairs(cards or {}) do
        if c.mission and s(c.id):match("^%u%u%u%-%d%d%d$") then list[#list + 1] = c; has[c.id] = true end
    end
    local pick = (chosen and has[chosen] and chosen) or (tracked and has[tracked] and tracked) or (list[1] and list[1].id) or nil
    return list, pick
end

-- what the OPERATION view last drew: the getter's revision (unchanged while the native record is unchanged), its reason and state;
-- the hub redraws only when this moves, so an idle view draws nothing
function A.FleetOperationFp(pic)
    pic = type(pic) == "table" and pic or {}
    return s(pic.revision) .. "|" .. s(pic.reason) .. "|" .. s(pic.state) .. "|" .. s(pic.hasOperation)
end

-- ---------------------------------------------------------------- 914 ENCOUNTERS (TRAFFIC-CONTROL-1 S2, Ken 2026-11-28)
-- A stopped ship's captain and our officer talk it out (AI-to-AI); the outcome is executed by the engine. Read from Gemini's
-- read-only A.EncountersView (contract row 2026-11-28). Pure: view -> { rows = { {id, when, who, said, order, out, col, live} },
-- empty = text|nil }. 'said' is why the ship was stopped (the law or the order); 'order' the other ship; 'out' the outcome.
local ENC_OUT = { complied = { "COMPLIED", "good" }, confiscated = { "CARGO SEIZED", "good" }, arrested = { "ARRESTED", "good" },
    waved = { "WAVED THROUGH", "dim" }, fled = { "FLED", "bad" }, fought = { "SHOTS FIRED", "bad" }, pending = { "TALKING", "accent" } }
function A.FleetEncounterRows(view, nowHours)
    if type(view) ~= "table" or view.available == false or type(view.list) ~= "table" then
        return { rows = {}, empty = "Encounters are not available yet." }
    end
    local rows = {}
    for _, e in ipairs(view.list) do
        if type(e) == "table" then
            local o = ENC_OUT[s(e.outcome)] or { string.upper(s(e.outcome)), "dim" }
            local ours, theirs = type(e.ours) == "table" and e.ours or {}, type(e.theirs) == "table" and e.theirs or {}
            local at = tonumber(e.at)
            rows[#rows + 1] = { id = e.id, at = at or 0,
                when = (at and nowHours and A.TimeAgo) and A.TimeAgo(math.max(0, nowHours - at / 3600)) or "",
                who = s(ours.name) .. ((s(ours.ship) ~= "") and (" (" .. s(ours.ship) .. ")") or ""),
                said = s(e.reason), order = s(theirs.ship) .. ((s(theirs.faction) ~= "") and (", " .. s(theirs.faction)) or "")
                    .. ((s(theirs.name) ~= "") and (" - " .. s(theirs.name)) or ""),
                out = o[1] .. ((s(e.record) ~= "") and (": " .. s(e.record)) or ""), col = o[2], live = e.live == true,
                turns = type(e.turns) == "table" and e.turns or {} }
        end
    end
    table.sort(rows, function(a, b) return a.at > b.at end)
    return { rows = rows, empty = (#rows == 0) and "No ship has been stopped yet. Order a stop, or declare what is banned in your space." or nil }
end
-- one encounter's exchange as lines: "Our officer: ..." / "Their captain: ..."
function A.FleetEncounterTranscript(row)
    local out = {}
    for _, t in ipairs((type(row) == "table" and type(row.turns) == "table") and row.turns or {}) do
        if type(t) == "table" and s(t.text) ~= "" then
            out[#out + 1] = ((t.who == "ours") and "Our officer: " or "Their captain: ") .. s(t.text)
        end
    end
    return out
end

-- CLAUDE SURRENDER-1 UI (926): PRIZES TAKEN under ENCOUNTERS - ships that struck their colours to your officers, from
-- A.PrizeLogView(n) (Gemini's prize log; crewFate is already prose: "retained aboard", "quarter broken", ...).
-- view nil / not available -> nil (draw nothing).
function A.FleetPrizeRows(view, nowHours)
    if type(view) ~= "table" or view.available ~= true or type(view.list) ~= "table" then return nil end
    local rows = {}
    for _, p in ipairs(view.list) do
        if type(p) == "table" and s(p.ship) ~= "" then
            local at = tonumber(p.at)
            local fate = s(p.crewFate)
            rows[#rows + 1] = { at = at or 0,
                when = (at and nowHours and A.TimeAgo) and A.TimeAgo(math.max(0, nowHours - at / 3600)) or "",
                ship = s(p.ship), from = s(p.from), by = s(p.by), fate = fate }
        end
    end
    table.sort(rows, function(a, b) return a.at > b.at end)
    return { rows = rows, empty = (#rows == 0) and "No ship has struck its colours to you yet." or nil }
end

if DebugError then DebugError("[AICHAT][FLEETB] aic_fleet_board.lua loaded") end
