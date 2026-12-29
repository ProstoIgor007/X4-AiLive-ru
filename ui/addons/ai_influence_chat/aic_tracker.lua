-- aic_tracker.lua - THE BATTLE TRACKER, PHASE 1: FRIENDLY FORCES (#508, SPEC-503).
--
-- Ken: "a dedicated UI element ... that shows what ships are tasked or delegated and their ranks/actions like a
-- battle tracker, not only for situational awareness but also so we can see visually where and how things are
-- breaking when I give an order or when my officers give orders to their subordinates."
--
-- Two halves, both engine data, never anyone's account of themselves:
--   COMMAND     the tree MD snapshots on request (md/ai_influence_chat.xml Tracker_req): every player ship that
--               commands ships or holds a mandate, the ships under it, mandate issuer / reporting line / state,
--               current orders, IDLE. Rank comes from the rank registry by pilot seed; the active phase from
--               the last plan text this session saw for that officer.
--   ORDER FLOW  every dispatched order set, step by step, with the receipt MD wrote for it (#506): ACCEPTED,
--               REFUSED + reason, FAILED - and the words that produced it (the player's line, an officer's
--               review, a faction's own initiative). This is where a broken chain shows itself.
-- Rendered by the hub's FLEET tab (aic_hub.lua, design 1j). Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}

local function log(msg)
    if DebugError then DebugError("[AICHAT][TRACK] " .. tostring(msg)) end
end

local FLOW_MAX = 40

-- ---------------------------------------------------------------- pure functions (trackergate_test.py)

local function split(s, sep)
    local out = {}
    for part in (tostring(s or "") .. sep):gmatch("(.-)" .. sep:gsub("%p", "%%%0")) do out[#out + 1] = part end
    return out
end

-- MD snapshot string -> { officers = {...}, ships = {...}, byId = {...} }
function AI_Influence.TrackerParse(raw)
    local snap = { officers = {}, ships = {}, byId = {}, hostiles = {}, governors = {}, factions = {} }
    for rec in tostring(raw or ""):gmatch("([^~]+)") do
        local f = split(rec, "^")
        if f[1] == "O" and f[2] and f[2] ~= "" then
            local o = { id = f[2], name = f[3] or "", pilot = f[4] or "", seed = f[5] or "", cmdr = f[6] or "",
                        from = f[7] or "", rto = f[8] or "", state = f[9] or "", order = f[10] or "none",
                        sector = f[11] or "", hull = tonumber(f[12]) or 100, plan = (f[13] == "1"), vet = f[14] or "", outc = f[15] or "",
                        plantext = f[16] or "" }   -- #755c the plan itself (its operation name survives a UI reload)
            snap.officers[#snap.officers + 1] = o
            snap.byId[o.id] = o
        elseif f[1] == "F" and f[2] and f[2] ~= "" then
            -- #537 Phase 3: one entry of an AI faction's OWN picture (what its ships saw, and when)
            snap.factions[#snap.factions + 1] = { fac = f[2], sector = f[3] or "", n = tonumber(f[4]) or 0,
                age = tonumber(f[5]) or 0, by = f[6] or "", ex = f[7] or "" }
        elseif f[1] == "G" and f[2] and f[2] ~= "" then
            -- #530 a seated governor
            snap.governors[#snap.governors + 1] = { id = f[2], station = f[3] or "", who = f[4] or "", sectors = f[5] or "", text = f[6] or "",
                                                    last = f[7] or "", assets = tonumber(f[8]) or 0,   -- #535 his log, from the save
                                                    kills = tonumber(f[9]) or 0, losses = tonumber(f[10]) or 0 }   -- #538 his record
        elseif f[1] == "H" and f[2] and f[2] ~= "" then
            -- #517 SEEN: hostile contacts near an officer, from the engine
            snap.hostiles[#snap.hostiles + 1] = { cmdr = f[2], n = tonumber(f[3]) or 0, s = tonumber(f[4]) or 0,
                m = tonumber(f[5]) or 0, l = tonumber(f[6]) or 0, nearest = f[7] or "?", fac = f[8] or "?",
                km = tonumber(f[9]) or 0, sector = f[10] or "" }
        elseif f[1] == "S" and f[2] and f[2] ~= "" then
            snap.ships[#snap.ships + 1] = { id = f[2], name = f[3] or "", role = f[4] or "ship", order = f[5] or "none",
                                            idle = (f[6] == "1"), hull = tonumber(f[7]) or 100, cmdr = f[8] or "" }
        end
    end
    return snap
end

-- #532 SPEC-503 "stale entries fade rather than vanish". A contact that drops out of the snapshot stays on the board
-- as LAST SEEN, with its age, until it is SEEN_TTL seconds old. Keyed by who saw it + where. Pure (trackergate).
local SEEN_TTL = 600
AI_Influence.TRACKER_SEEN_TTL = SEEN_TTL
function AI_Influence.TrackerSeenMerge(memory, current, t)
    memory = memory or {}
    t = tonumber(t) or 0
    local out, seenNow = {}, {}
    for _, c in ipairs(current or {}) do
        local k = tostring(c.cmdr) .. "|" .. tostring(c.sector)
        seenNow[k] = true
        local r = {}
        for kk, v in pairs(c) do r[kk] = v end
        r.live, r.age, r.t = true, 0, t
        memory[k] = r
        out[#out + 1] = r
    end
    for k, r in pairs(memory) do
        if not seenNow[k] then
            local age = t - (tonumber(r.t) or t)
            if age > SEEN_TTL then memory[k] = nil
            else
                r.live, r.age = false, age
                out[#out + 1] = r
            end
        end
    end
    table.sort(out, function(a, b)
        if a.live ~= b.live then return a.live end
        return (a.age or 0) < (b.age or 0)
    end)
    return out, memory
end

-- #541 SPEC-503 Phase 3 in conversation: an AI faction's officer knows his faction's own picture, nothing beyond it.
-- MD sends it at chat open (facknown); the player's own crew never gets this block (their picture is the tracker).
-- #884 m1 vtier = the speaker's access tier (AccessProfile): his faction's agents' reports reach him only up to it. nil = the
-- faction's leadership itself (its diplomatic voice), which holds the whole ledger.
function AI_Influence.FacKnownBlock(ctx, vtier, vdomain)
    if type(ctx) ~= "table" then return "" end
    local fid = tostring(ctx.real_facid or "")
    if fid == "" or fid == "player" then return "" end
    local fc = (type(ctx.full_context) == "table") and ctx.full_context or {}
    local k = tostring(ctx.facknown or fc.facknown or fc["$facknown"] or "")
    local ag = AI_Influence.FacAgentReports(fid, 3, vtier, vdomain)   -- #552 what its spies brought back (#884 m1 up to his tier)
    local alert = AI_Influence.OnAlertLine and AI_Influence.OnAlertLine(fid) or ""   -- #553 s8g
    local agb = (ag ~= "") and ("\nYOUR FACTION'S AGENTS REPORT (reports from inside other factions, not observations - they"
        .. " can be wrong): " .. ag) or ""
    agb = agb .. alert
    if not k:find("%S") then
        return "\n\nWHAT YOUR FACTION KNOWS OF HOSTILE FORCES NEARBY: nothing current from its own ships. Do not claim"
            .. " sightings you have no report of." .. agb
    end
    return "\n\nWHAT YOUR FACTION KNOWS OF HOSTILE FORCES (its own ships' sightings, aged - you know nothing beyond this;"
        .. " older is less certain): " .. k:sub(1, 900) .. agb
end

-- #552 the newest items an AI faction's agents brought back (its own ledger, #550/#551), as one prompt line
-- #884 m1 a ledger row is classified at the tier it was obtained at (s.tier: an operational brief "med", a risen agent's
-- harvest or a turned knower "high"; a row with none counts as "high"). A viewer below it never hears it - the same
-- low/med/high ladder HeldSecrets gates on - so a crewman cannot repeat what the commander told one of his captains.
local LEDGER_TIER = { low = 1, med = 2, high = 3 }
-- The formatter and a handover read the SAME tier-filtered rows. A report is knowledge, not an observation.
function AI_Influence.FacAgentRows(fid, max, vtier, vdomain)
    local led = AI_Influence._facLedger and AI_Influence._facLedger[tostring(fid or "")]
    if type(led) ~= "table" or #led == 0 then return {} end
    local vt = (vtier == nil) and 3 or (LEDGER_TIER[tostring(vtier)] or 1)
    local out, held, outside = {}, 0, 0
    for i = #led, 1, -1 do
        if #out >= (tonumber(max) or 3) then break end
        local s = led[i]
        local above = type(s) == "table" and (LEDGER_TIER[tostring(s.tier or "high")] or 3) > vt
        if above then held = held + 1 end
        -- The no-tier caller is the faction leadership's existing ledger, not an individual officer.
        local scoped = vtier == nil or not AI_Influence.ClearanceReportFits or AI_Influence.ClearanceReportFits(s, vdomain)
        if not above and not scoped then outside = outside + 1 end
        if type(s) == "table" and tostring(s.tt or "") ~= "" and not above and scoped then out[#out + 1] = s end
    end
    if held > 0 then log("LEDGER " .. tostring(fid) .. ": " .. held .. " report(s) above tier " .. tostring(vtier) .. " withheld") end
    if outside > 0 then log("LEDGER " .. tostring(fid) .. ": " .. outside .. " report(s) outside duties " .. tostring(vdomain or "unknown") .. " withheld") end
    return out
end
function AI_Influence.FacAgentReports(fid, max, vtier, vdomain)
    local out = {}
    for _, s in ipairs(AI_Influence.FacAgentRows(fid, max, vtier, vdomain)) do
        -- #881 the real provenance, not an invented agent inside whoever the report happens to mention
        local via = (AI_Influence.IntelVia and AI_Influence.IntelVia(s, "faction")) or ((s.how == "bought") and "bought from the player" or ("agent inside " .. tostring(s.src or "?")))
        out[#out + 1] = '"' .. ((AI_Influence.IntelText and AI_Influence.IntelText(s)) or tostring(s.tt)):sub(1, 120) .. '" (' .. via .. ', credibility '
            .. tostring(s.cred or "?") .. ")"
    end
    return table.concat(out, "; ")
end

-- the tree, flattened for a table: officers by depth (roots = no officer above them), each followed by its
-- non-officer ships. rows: { kind = "officer"|"ship", depth, data }
-- #693 THE CHAIN IS THE OFFICER CORPS (Ken: the billet tree is "the single source of truth for how all officers ... and
-- what dictates the chain of command"; LOCKED: authority is a registry, not the subordinate tree). An officer posted on
-- the CORPS chart sits under his corps superior and carries his billet; the engine's subordinate tree still places the
-- ships under him, and places an officer who holds no billet.
local function seedTok(seed) return "npc" .. tostring(seed or ""):gsub("%-", "m") end
-- GH #120 (seen 2026-10-29): the FLEET tab's COMMAND header counted every officer row - a sub-commander inside a folded fleet
-- included - while the list shows a folded fleet as one row: "3 officers" over 2 rows, the Aurora's new wing inside the Aegis fleet.
-- The header names the fleets and the officers; a folded fleet names the officers inside it (aic_hub.lua tabFleet).
-- pure: the rows -> top commands (depth 0), officers, idle ships
function AI_Influence.TrackerCommandCounts(rows)
    local top, off, idle = 0, 0, 0
    for _, r in ipairs(type(rows) == "table" and rows or {}) do
        if r.kind == "officer" then
            off = off + 1
            if (tonumber(r.depth) or 0) == 0 then top = top + 1 end
        elseif type(r.data) == "table" and r.data.idle then
            idle = idle + 1
        end
    end
    return top, off, idle
end
-- pure: the COMMAND section's header
function AI_Influence.TrackerCommandTitle(top, off, idle)
    top, off, idle = tonumber(top) or 0, tonumber(off) or 0, tonumber(idle) or 0
    local s = (off > top) and (top .. ((top == 1) and " fleet, " or " fleets, ") .. off .. " officers") or (off .. " officer(s)")
    return "command - " .. s .. ((idle > 0) and (", " .. idle .. " ship(s) idle") or "")
end
function AI_Influence.TrackerRows(snap, st)
    local rows = {}
    if type(snap) ~= "table" then return rows end
    st = st or AI_Influence._corps
    local L = (type(st) == "table" and AI_Influence.CorpsLayout) and AI_Influence.CorpsLayout() or nil
    local byTok = {}
    for _, o in ipairs(snap.officers) do if o.seed and o.seed ~= "" then byTok[seedTok(o.seed)] = o end end
    local kids, ships = {}, {}
    for _, o in ipairs(snap.officers) do
        local parent = (o.cmdr ~= "" and snap.byId[o.cmdr]) and o.cmdr or ""
        local bid = L and st.by and st.by[seedTok(o.seed)]
        if bid then
            o.billet, o.acting = L.byId[bid] and L.byId[bid].scope, st.seat[bid] and st.seat[bid].a or nil
            -- the nearest corps superior who is ON the tracker (one with no wing of his own is not drawn - climb past him)
            local chain = AI_Influence.CorpsChainOf and AI_Influence.CorpsChainOf(st, seedTok(o.seed)) or nil
            local so
            for _, c in ipairs((chain and chain.chain) or {}) do
                if c.occ and byTok[c.occ.t] then so = byTok[c.occ.t]; break end
            end
            if so then parent = so.id elseif chain and #(chain.chain or {}) == 0 then parent = "" end
        end
        kids[parent] = kids[parent] or {}
        table.insert(kids[parent], o)
    end
    for _, s in ipairs(snap.ships) do
        if not snap.byId[s.id] then
            ships[s.cmdr] = ships[s.cmdr] or {}
            table.insert(ships[s.cmdr], s)
        end
    end
    local seen = {}
    local function walk(parent, depth)
        for _, o in ipairs(kids[parent] or {}) do
            if not seen[o.id] and depth < 8 then
                seen[o.id] = true
                rows[#rows + 1] = { kind = "officer", depth = depth, data = o }
                for _, s in ipairs(ships[o.id] or {}) do rows[#rows + 1] = { kind = "ship", depth = depth + 1, data = s } end
                walk(o.id, depth + 1)
            end
        end
    end
    walk("", 0)
    return rows
end

-- one MD outcome line set ("step 1 patrol to X: ACCEPTED - ...; step 2 ...: REFUSED - ...;") -> step entries
-- #517 REPORTED: military items from the player's intel ledger (keys "mil|..."), newest first, bounded
function AI_Influence.TrackerReported(ledger, max)
    local out = {}
    if type(ledger) ~= "table" then return out end
    for i = #ledger, 1, -1 do
        local s = ledger[i]
        if type(s) == "table" then
            local key = tostring(s.skey or s.sid or ""):lower()
            -- #557 also military SECRETS (an agent's report, a bribed or coerced leak): they carry dom = the event's domain
            if key:sub(1, 4) == "mil|" or tostring(s.k or ""):lower() == "mil" or tostring(s.dom or ""):lower() == "military" then
                out[#out + 1] = s
            end
        end
        if #out >= (max or 4) then break end
    end
    return out
end

-- #557 SPEC-503 Phase 2 PROVENANCE: how we came to know a reported item. Never whether it is true - a planted lie
-- (s.lie) looks exactly like the real thing to the player, so it is deliberately not consulted here.
local HOW = { agent = "our agent inside", bribed = "bought with a bribe", coerced = "coerced from a source",
              observed = "observed by our ships", told = "told in conversation",
              deceived = "given on a false claim of authority" }   -- SPEC-BLUFF-01 G1
function AI_Influence.IntelProvenance(s)
    if type(s) ~= "table" then return "reported" end
    local how = tostring(s.how or "")
    if HOW[how] then return HOW[how] end
    local sn = tostring(s.srcNpc or "")
    if sn == "survey" then return HOW.observed end
    if sn:find("^aiagent:") then return "an AI faction's agent" end
    if sn ~= "" then return HOW.told end
    return "reported"
end

function AI_Influence.TrackerSteps(lines)
    local out = {}
    for step in tostring(lines or ""):gmatch("([^;]+)") do
        step = step:gsub("^%s+", ""):gsub("%s+$", "")
        if step ~= "" then
            local head, rest = step:match("^(.-):%s*(.*)$")
            head, rest = head or step, rest or ""
            local status = rest:match("^(%u+)") or "?"
            local why = rest:gsub("^%u+%s*%-?%s*", ""):gsub("AIC ", "")
            out[#out + 1] = { step = head, status = status, why = why }
        end
    end
    return out
end

-- ---------------------------------------------------------------- live state

AI_Influence._tracker = AI_Influence._tracker or nil
AI_Influence._flow = AI_Influence._flow or {}
-- UI-07 (#100, audit X9): another realm's commanders' orders (NPC autonomy dispatches through the same lane) are kept apart -
-- FLEET's ORDER FLOW is the player's own fleet; theirs is a DEBUG view (their words are their own, not the player's intel)
AI_Influence._flowAI = AI_Influence._flowAI or {}
AI_Influence._lastWords = AI_Influence._lastWords or {}
AI_Influence._planSeen = AI_Influence._planSeen or {}

local function now()
    local ok, t = pcall(function() return GetCurTime and GetCurTime() end)
    return (ok and tonumber(t)) or 0
end

-- the words that produced the next order set from this source (called at each dispatch site)
function AI_Influence.TrackerWords(key, source, words)
    AI_Influence._lastWords[tostring(key or "conv")] = { src = source, w = tostring(words or ""):sub(1, 160), t = now() }
end

-- the last plan text this session saw for an officer (for the active phase)
function AI_Influence.TrackerPlan(cmdid, plan)
    if cmdid and plan and plan ~= "" then AI_Influence._planSeen[tostring(cmdid)] = tostring(plan) end
end

-- #506 outcome event -> one flow entry
function AI_Influence.TrackerRecordOutcome(p)
    if type(p) ~= "table" then return end
    local key = (p.auto == "1") and tostring(p.cmdid or "") or "conv"
    local w = AI_Influence._lastWords[key] or AI_Influence._lastWords[tostring(p.cmdid or "")] or {}
    -- UI-07 (#100, audit X9): an outcome MD says belongs to another realm goes to the DEBUG ring, never the player's flow.
    -- No owner on the wire (an older MD) is read as the player's, as before.
    local foreign = p.own ~= nil and p.own ~= "" and p.own ~= "player"
    local ring = foreign and AI_Influence._flowAI or AI_Influence._flow
    table.insert(ring, 1, {
        t = now(), cmdid = tostring(p.cmdid or ""), auto = (p.auto == "1"), own = foreign and tostring(p.own) or nil,
        src = w.src or ((p.auto == "1") and "own initiative" or "you"),
        words = w.w or "", steps = AI_Influence.TrackerSteps(p.lines),
    })
    while #ring > FLOW_MAX do table.remove(ring) end
    if foreign then return end
    local h = rawget(_G, "AIC_Hub_Menu")
    if h and h.active and h.tab == "FLEET" and h.refresh then h.refresh() end
end

-- 221 live (Danielle Sato's two-leg patrol): both remote legs ended FINISHED 5-11 s after dispatch and FLEET and the flight
-- notice said DONE - "the order ran its course" - while each Asp's own log held "Unable to reach destination." for that very
-- leg. The ship's order-failure record (OrderFailuresRead, aic_orders.lua, read-only) is read over the step's own run: from the
-- later of its dispatch and that ship's previous end, to now. A failure there is how the step ended, in the engine's words;
-- none leaves DONE. Failures of the ship's standing behaviour or a repeating queue are never the step's.
AI_Influence._shipEndAt = AI_Influence._shipEndAt or {}
-- pure: snapshot -> the newest failure recorded within [from, to], or nil
function AI_Influence.StepFailureIn(snap, from, to)
    if type(snap) ~= "table" or not snap.available then return nil end
    from, to = tonumber(from), tonumber(to)
    if not from or not to or to < from then return nil end
    local best = nil
    for _, r in ipairs(snap.rows or {}) do
        local t = type(r) == "table" and tonumber(r.t) or nil
        if t and t >= from and t <= to + 0.5 and not r.standing and not r.loop and (not best or t > best.t) then best = r end
    end
    return best
end
-- one of the player's ships by its code -> component, or nil (the engine's own list; replaceable for the gate)
AI_Influence.TrackerOwnShip = AI_Influence.TrackerOwnShip or function(code)
    local found = nil
    pcall(function()
        local ffi = require("ffi")
        local n = tonumber(ffi.C.GetNumAllFactionShips("player")) or 0
        if n <= 0 or n > 100000 then return end
        local buf = ffi.new("UniverseID[?]", n)
        n = tonumber(ffi.C.GetAllFactionShips(buf, n, "player")) or 0
        for i = 0, n - 1 do
            local id = ConvertStringTo64Bit(tostring(buf[i]))
            if GetComponentData(id, "idcode") == code then found = id; return end
        end
    end)
    return found
end
local function stepFailure(code, from, to)
    if not code or not from or not AI_Influence.OrderFailuresRead then return nil end
    local ship = AI_Influence.TrackerOwnShip(code)
    if not ship then return nil end
    local ok, snap = pcall(AI_Influence.OrderFailuresRead, ship)
    local row = ok and AI_Influence.StepFailureIn(snap, from, to) or nil
    return row and tostring(row.message or "") ~= "" and tostring(row.message) or nil
end

-- #509 an accepted order ENDED (MD watched the exact order): mark that step "ACCEPTED > FINISHED/CANCELLED".
-- An end for a step no longer in the ring (older, or before a reload) becomes its own entry.
-- CLAUDE (Codex paused) 638 - pure: what an order that ran its course DID, when its record says so (636 arrival, 625 hand-over);
-- nil for the bare "ran to its end"
function AI_Influence.TrackerEndDeed(why)
    local w = tostring(why or "")
    local sec = w:match("^the ship reached (.-)%s*$")
    if sec and sec ~= "" then return "Reached " .. sec .. "." end
    local who = w:match("^the message was handed to (.-)%s*$")
    if who and who ~= "" then return "Message handed to " .. who .. "." end
    return nil
end
-- pure (643): a step's name without the ship that flies it herself ("... to self", "... to <her own ship>")
function AI_Influence.TrackerStepKey(step, cmd)
    local k = tostring(step or ""):gsub("%s+to%s+self%s*$", "")
    cmd = tostring(cmd or "")
    if cmd ~= "" then k = k:gsub("%s+to%s+" .. cmd:gsub("%p", "%%%0") .. "%s*$", "") end
    return k
end
function AI_Influence.TrackerRecordEnd(p)
    if type(p) ~= "table" then return end
    local st = AI_Influence.TrackerSteps(p.line)[1]
    if not st then return end
    local t = now()
    local code = tostring(st.step):match(".*(%u%u%u%-%d%d%d)")
    local finished = tostring(st.status):upper() == "FINISHED"
    local prevEnd = code and AI_Influence._shipEndAt[code] or nil
    local hit = false
    local did = finished and AI_Influence.TrackerEndDeed(st.why) or nil   -- 638
    -- 638b (live 2026-11-13: ORDER FLOW kept "ACCEPTED" for a go-to that had ended, and its notice never came): an order the
    -- captain flies herself is dispatched as "step 1 goto_sector" and ends as "step 1 goto_sector to <her own ship>". An entry
    -- made from an end (auto) is closed - a later end of the same step never lands on it.
    local cmd = tostring(p.cmdid or "")
    -- 643 (live 642: dispatched as "step 1 goto_sector to self", ended as "step 1 goto_sector to KGB-762" - the row stayed
    -- ACCEPTED): a step she flies herself is the same step however it names her
    local own = AI_Influence.TrackerStepKey(st.step, cmd)
    for _, e in ipairs(AI_Influence._flow) do
        if e.cmdid == tostring(p.cmdid or "") and e.src ~= "order ended" then
            for _, s in ipairs(e.steps) do
                if not hit and (s.step == st.step or AI_Influence.TrackerStepKey(s.step, cmd) == own) and not s.ended then
                    s.ended = st.status; hit = true
                    s.did = did
                    s.endT = t
                    if finished then s.fail = stepFailure(code, math.max(tonumber(e.t) or 0, prevEnd or 0), t) end
                end
            end
        end
        if hit then break end
    end
    if not hit then
        -- an end with no dispatch in the ring: only a known previous end bounds its run
        if finished then st.fail = stepFailure(code, prevEnd, t) end
        st.did = did
        table.insert(AI_Influence._flow, 1, { t = t, cmdid = tostring(p.cmdid or ""), auto = true, src = "order ended",
                                              words = "", steps = { st } })
        while #AI_Influence._flow > FLOW_MAX do table.remove(AI_Influence._flow) end
    end
    if code then AI_Influence._shipEndAt[code] = t end
    local h = rawget(_G, "AIC_Hub_Menu")
    if h and h.active and h.tab == "FLEET" and h.refresh then h.refresh() end
end

-- #770 GH #54 slice 2: one snapshot in flight at a time, shared by every caller (FLEET tab 5 s, HUD strip 10 s, first
-- open). A reply clears it; a lost reply frees it after 4 s. -> true when a request went out.
AI_Influence.TRACKER_INFLIGHT_S = 4
function AI_Influence.TrackerMayAsk(outAt, t)
    return not outAt or ((tonumber(t) or 0) - (tonumber(outAt) or 0)) >= AI_Influence.TRACKER_INFLIGHT_S
end
function AI_Influence.TrackerRequest()
    local t = now()
    if not AI_Influence.TrackerMayAsk(AI_Influence._trackerOut, t) then return false end
    AI_Influence._trackerAsked, AI_Influence._trackerOut = t, t
    if AddUITriggeredEvent then pcall(function() AddUITriggeredEvent("ai_influence", "tracker_req") end) end   -- GEMINI UI-EVENT-2ARG-1 (#200)
    return true
end
-- #770 pure: does this snapshot need the display rebuilt? Not when it is byte-identical to the last one - except every
-- 30 s, so contacts that faded to LAST SEEN still age on screen.
function AI_Influence.TrackerChanged(raw, lastRaw, t, lastDrawn)
    if raw ~= lastRaw then return true end
    return ((tonumber(t) or 0) - (tonumber(lastDrawn) or 0)) >= 30
end

-- rank title for a pilot seed, via the rank registry (nil when the officer was never promoted)
function AI_Influence.TrackerRank(seed)
    if AI_Influence.RankTitleForSeed then
        local ok, t = pcall(AI_Influence.RankTitleForSeed, seed)
        if ok then return t end
    end
    return nil
end

local function kv(params)
    local p = {}
    for pair in tostring(params or ""):gmatch("([^|]+)") do
        local eq = pair:find("=", 1, true)
        if eq then p[pair:sub(1, eq - 1)] = pair:sub(eq + 1) end
    end
    return p
end

-- #753b pure: a plan as a mission briefing reads ("Intent: ... / Phase 1 (form), under way: ..."), never the bookkeeping
-- ("// PHASE 1 (form) [active] tasks:"). Live: the first tracked entry showed the raw plan.
function AI_Influence.PlanBriefing(plan)
    local p = tostring(plan or "")
    if p == "" then return "" end
    local out = {}
    -- #755 the operation's name and kind first
    local _on, _ok = p:match("^OPERATION%s+(%u+%s+%u+)%s+%(([^%)]+)%)")
    if _on then out[#out + 1] = "Operation " .. _on .. " - " .. _ok .. "." end
    local intent = p:match("INTENT:%s*(.-)%s*//") or p:match("INTENT:%s*(.-)%s*$")
    if intent and intent ~= "" then out[#out + 1] = "Intent: " .. intent:gsub("^%l", string.upper) .. (intent:find("[%.!]$") and "" or ".") end
    local STATE = { active = "under way", pending = "to come", complete = "done", completed = "done" }
    for n, name, st, tasks in p:gmatch("PHASE%s*(%d+)%s*(%b())%s*%[(%a+)%]%s*tasks:%s*(.-)%s*%f[/%z]") do
        name = name:sub(2, -2)
        local label = "Phase " .. n .. ((name ~= "" and name:lower() ~= ("phase " .. n)) and (" (" .. name .. ")") or "")
        out[#out + 1] = label .. ", " .. (STATE[st:lower()] or st) .. ": " .. tasks:gsub("%s*/+%s*$", "")
    end
    if #out == 0 then return p:sub(1, 900) end
    return table.concat(out, "\n"):sub(1, 900)
end

if RegisterEvent then
    -- #753 which operation is tracked in the Mission Manager (MD is the truth: it ends the entry itself)
    RegisterEvent("AIChat.optrack", function(_, id) AI_Influence._opTracked = (id and id ~= "") and tostring(id) or nil end)
    -- #755b every stored plan reaches the tracker at once (the conversation path never called TrackerPlan)
    RegisterEvent("AIChat.plan_stored", function(_, params)
        local p = kv(params)
        if p.cmdid and p.plan then AI_Influence.TrackerPlan(p.cmdid, p.plan) end
    end)
    RegisterEvent("AIChat.order_end", function(_, params)
        local p = kv(params)
        -- CLAUDE (Codex paused) 623: a message step the courier has just delivered did not fail (aic_courier.lua)
        if AI_Influence.CourierOrderEndFix then pcall(AI_Influence.CourierOrderEndFix, p) end
        log("order end " .. tostring(p.cmdid) .. ": " .. tostring(p.line))
        pcall(AI_Influence.TrackerRecordEnd, p)
        if AI_Influence.HonoursOnOrderEnd then pcall(AI_Influence.HonoursOnOrderEnd, p) end   -- #732 the non-combat honours
        if AI_Influence.ConfOnOrderEnd then pcall(AI_Influence.ConfOnOrderEnd, p) end   -- #745 confidence and morale
        if AI_Influence.CareerOnOrderEnd then pcall(AI_Influence.CareerOnOrderEnd, p) end   -- #878 a career task ends by its receipt
    end)
    -- #556 the battle tracker's own key (MD ai_influence_hotkey.xml On_TrackerKey): a toggle onto the FLEET tab
    RegisterEvent("AIChat.tracker_key", function()
        local h = rawget(_G, "AIC_Hub_Menu")
        if not (h and h.open) then log("tracker key: hub menu not loaded"); return end
        if h.active and h.tab == "FLEET" and h.close then h.close(); log("tracker key: closed"); return end
        h.open("FLEET")
        log("tracker key: opened the battle tracker")
    end)
    RegisterEvent("AIChat.tracker", function(_, raw)
        AI_Influence._trackerOut = nil   -- #770 the reply is in
        local _t = now()
        if not AI_Influence.TrackerChanged(raw, AI_Influence._trackerRaw, _t, AI_Influence._trackerDrawn) and AI_Influence._tracker then
            AI_Influence._tracker.t = _t   -- still fresh; nothing on screen would change
            return
        end
        AI_Influence._trackerRaw, AI_Influence._trackerDrawn = raw, _t
        local snap = AI_Influence.TrackerParse(raw)
        for _, o in ipairs(snap.officers or {}) do   -- #755c every snapshot refreshes what the tab knows of each plan
            if o.plantext and o.plantext ~= "" then AI_Influence.TrackerPlan(o.id, o.plantext) end
        end
        snap.t = now()
        -- #532 contacts that left the snapshot fade to LAST SEEN instead of vanishing
        snap.hostiles, AI_Influence._seenMemory = AI_Influence.TrackerSeenMerge(AI_Influence._seenMemory, snap.hostiles, snap.t)
        AI_Influence._tracker = snap
        -- after a /reloadui the flow ring is empty; the save still holds each officer's last order set (#506)
        if #AI_Influence._flow == 0 then
            for _, o in ipairs(snap.officers) do
                if o.outc ~= "" then
                    table.insert(AI_Influence._flow, { t = 0, cmdid = o.id, auto = true, src = "last on record",
                                                       words = "", steps = AI_Influence.TrackerSteps(o.outc) })
                end
            end
        end
        log("snapshot received len=" .. #tostring(raw or "") .. " officers=" .. #snap.officers .. " ships=" .. #snap.ships)
        local h = rawget(_G, "AIC_Hub_Menu")
        if h and h.active and h.tab == "FLEET" and h.refresh then h.refresh() end
        local hs = rawget(_G, "AIC_Hud_Strip")   -- #578 the always-visible strip reads the same snapshot
        -- 900 PERF: only YOUR COMMANDERS draws the snapshot; a notices-only strip is not rebuilt for it (a frame rebuild is costly)
        if hs and hs.active and hs.refresh and hs.enabled then hs.refresh() end
    end)
end

-- #571 live-proof rig (house pattern): arms the MD order-end sweep with two synthetic entries once, ~10 s after a UI
-- load. Off by default; the gate allows it on only with AIC_LIVE_PROBE=1.
local ORDEND_PROBE = false
local ordEndTicks = 0
function AI_Influence.OrderEndProbeTick()
    if not ORDEND_PROBE or AI_Influence._ordEndProbed then return end
    ordEndTicks = ordEndTicks + 1
    if ordEndTicks < 10 or not AddUITriggeredEvent then return end
    AI_Influence._ordEndProbed = true
    AddUITriggeredEvent("ai_influence", "order_end_test")
    log("ORDEND_PROBE armed the order-end sweep")
end

log("aic_tracker.lua loaded")
