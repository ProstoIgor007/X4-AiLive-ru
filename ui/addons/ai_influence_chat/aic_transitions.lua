-- aic_transitions.lua - SPEC-416 v2 PHASE 4 / SPEC-912 (R1): THE CANONICAL TRANSITION REGISTRY. One descriptor per order a
-- captain can give (SPEC-416 law 9: "one canonical declaration per capability"; s8: "the registry generates or validates
-- compact affordance summaries, detailed model-facing contracts, validators, handler mappings, fixtures and gates"). The
-- registry never chooses which transition a captain takes - Player2 does (law 1); it says what exists, how it is carried out
-- and what it is called.
-- R1 is the registry as DATA, checked against the source by tools/transitionsgate_test.py: every verb the captain is told has a
-- descriptor; every descriptor names a handler that exists (the MD step loop, the older single-order path, or a Lua
-- transition); every verb the MD accepts is offered, an alias of one that is, or internal with the reason; every rewrite the
-- code makes on its own is DECLARED here (law 6: no silent substitution - these are interpretations of the same intent, and
-- now they are written down). Nothing reads it at runtime yet: R2 generates the compact index from it, R3 the retrieved
-- contracts (ContractRAG), R4 the system-detected needs_contract. Reconcile: Notion "SPEC-912 / SPEC-416 Phase 4 - RECONCILE:
-- the canonical transition registry". Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][TRANSITIONS] " .. tostring(m)) end end

-- handler kinds: "step" = md/aic_opord_execution.xml On_player_orders step loop ($sv); "single" = its older single-order path
-- ($ord); "lua" = a transition carried out in Lua (anchor = the file and a line of its code)
local function step(fam, semantics, extra)
    local d = { family = fam, handler = "step", semantics = semantics }
    for k, v in pairs(extra or {}) do d[k] = v end
    return d
end

A.TRANSITIONS = {
    -- movement and positioning
    patrol      = step("core", "sweep a sector, or hold an area: target + radius anchor it; until = minutes", { single = true }),
    hold        = step("core", "hold a position (guard zone); until = minutes", { single = true }),
    goto_sector = step("core", "fly to a sector"),
    ["return"]  = step("core", "your own ship goes back to the player's area", { single = true }),
    move_to     = step("rename", "get in close / position on a station or ship (target)"),   -- taught inside the NAMES part (a split artifact)
    follow      = step("wings", "follow the player", { single = true }),
    explore     = step("core", "wander and chart", { single = true }),
    dock        = step("core", "dock and wait at a station", { single = true }),
    launch      = { family = "core", handler = "single", semantics = "undock into open space" },
    recall      = step("core", "bring your fleet back to you (subordinates dock at your ship)", { single = true }),
    standoff    = step("core", "a carrier holds back out of enemy capital gun range and works through its wings"),   -- CLAUDE 926: GEMINI CARRIER-STANDOFF-1's verb
    withdraw    = step("distance", "pull back from a fight or an area"),
    adjust      = step("distance", "change a running order in place (radius, duration) - not a new order"),
    -- combat
    attack      = step("core", "attack hostiles in a sector", { single = true }),
    engage      = step("wings", "engage a named target"),
    board       = step("wings", "board and take a ship", { aliases = { "capture" } }),
    weapons_free = step("hold", "fire at will while holding", { aliases = { "cover" } }),
    police      = step("distance", "police a sector (stop smugglers, pirates)"),
    deploy      = { family = "core", handler = "single", semantics = "the whole battlegroup pickets the current sector" },
    escort      = step("salvage", "stay with a ship (target), radius = how close; no target = your commander", { aliases = { "guard" } }),
    -- fleet structure
    form_up     = step("core", "take ships under your command (ware = class, count, or ship)", { single = true }),
    wing        = step("wings", "put ships into a wing (group Alpha..Kappa, role)", { single = true }),
    formation   = step("formation", "fly in a shape: circle, line, column, v, guard, cross, x"),
    disband     = step("disband", "release ships from your command", { aliases = { "dismiss", "release" } }),
    -- trade, mining, logistics
    trade       = step("core", "automated trading", { single = true }),
    mine        = step("core", "automated mining", { single = true }),
    autotrade   = step("core", "a standing trade job", { single = true }),
    automine    = step("core", "a standing mining job", { single = true }),
    middleman   = step("chain", "buy low and sell high: a standing resale job"),
    mine_here   = step("chain", "mine in this sector"),
    dock_trade  = step("chain", "dock and trade at a station"),
    autobuild   = step("chain", "supply a build site"),
    buy         = step("core", "buy a ware at a station"),
    collect     = step("core", "sweep loose cargo", { single = true }),
    salvage     = step("salvage", "break up wrecks (radius)", { aliases = { "scrap" } }),
    autosalvage = step("search", "a standing salvage job"),
    resupply    = step("resupply", "rearm and refit: buys ammunition with the commander's credits", { aliases = { "rearm" } }),
    trade_update = step("core", "revisit known stations for fresh prices"),
    sell_best   = { family = "core", handler = "lua", anchor = { "aic_uix.lua", 'if (iv == "sell_best" or iv == "mine_best" or iv == "automine")' },
                    semantics = "sell a ware where it fetches most - the knowledge gate picks a buyer the player knows",
                    rewrites = { { to = "sell", when = "a known buyer is found", anchor = { "aic_uix.lua", '(want == "mine") and "automine" or "sell"' } } } },
    mine_best   = { family = "core", handler = "lua", anchor = { "aic_uix.lua", 'if iv == "mine_best" and _dlg then' },
                    semantics = "mine where the intel says yields best",
                    rewrites = { { to = "automine", when = "given to a subordinate (judged on his hull)", anchor = { "aic_uix.lua", 'payload["v" .. payload.n] = "automine"' } } } },
    -- deployables, search and rescue, messages
    deploy_sat    = step("core", "launch satellites from the racks (until = how many)"),
    deploy_beacon = step("core", "launch nav beacons from the racks"),
    deploy_probe  = step("core", "launch probes from the racks"),
    search      = step("search", "go and find what happened to a ship or person"),
    recon       = step("search", "scout a sector"),
    rescue      = step("core", "sweep for stranded spacers of your faction"),
    message     = step("courier", "carry a message to someone (the recipient, the words)"),
    -- command, people
    delegate    = step("officers", "hand an order down to a subordinate officer (text)"),
    relieve     = step("officers", "relieve a subordinate officer of command"),
    promote     = { family = "core", handler = "lua", anchor = { "aic_rank.lua", 'if v == "promote" or v == "demote" then' },
                    semantics = "promote (rank = the rank the player gave)" },
    rename      = step("rename", "rename a ship (name)"),
    callsign    = step("rename", "the call sign of your whole fleet (name)"),
    -- MD accepts these, the captain is never told them: internal, with the reason
    sell        = step("core", "the sale sell_best resolves to", { internal = "the knowledge gate's own target for sell_best" }),
    prospect    = step("core", "scout a governed sector for minable resources with resource probes", { internal = "governor-only civil verb (aic_governor.lua)" }),
    supply_fleet = step("resupply", "a faction yard's replacement ships", { internal = "faction yards only - the manual tells captains never to offer it" }),
    resupply_fleet = step("resupply", "the same, for a whole fleet", { internal = "faction yards only, beside supply_fleet" }),
}

-- the code's own rewrites of a verb the captain chose, declared (SPEC-416 law 6). Each: from, to, when, and the code that does it.
A.TRANSITION_REWRITES = {
    { from = "hold", to = "escort", when = "the target is one of our ships (#827: a ship is not a station - stay with it)",
      anchor = { "aic_uix.lua", 'o = setmetatable({ verb = "escort", target = _sid }, { __index = o })' } },
    { from = "patrol", to = "escort", when = "the target is one of our ships (#827)",
      anchor = { "aic_uix.lua", 'if (_vl == "hold" or _vl == "patrol") and o.target' } },
    { from = "escort", to = "patrol", when = "the target is a station: a station is guarded, not escorted (#834)",
      anchor = { "aic_uix.lua", 'o = setmetatable({ verb = "patrol" }, { __index = o })' } },
    { from = "mine_best", to = "automine", when = "given to a subordinate (#490)", anchor = { "aic_uix.lua", 'iv = "automine"' } },
    { from = "sell_best", to = "sell", when = "the knowledge gate finds a buyer (#325)", anchor = { "aic_uix.lua", '(want == "mine") and "automine" or "sell"' } },
}

-- defects of the handwritten manual the registry exposes (R2 generates the contract text and removes them); the gate holds this
-- list to exactly what it finds, so a new one fails and a fixed one must be struck off
A.TRANSITION_DEFECTS = {
    "follow is listed twice in the order enumeration",
    "the step limit is stated twice and differently (up to 3 steps / UP TO 12 steps)",
    "move_to is taught inside the NAMES part (the heading split serves it only with renaming)",
}

local n = 0
for _ in pairs(A.TRANSITIONS) do n = n + 1 end
log("aic_transitions.lua loaded (" .. n .. " transitions, " .. #A.TRANSITION_REWRITES .. " declared rewrites)")
