-- aic_truth_ui.lua - #726 the DEBUG tab of the AiLive hub: GROUND TRUTH about each AI faction (Ken 2026-10-24: "I can't see if
-- the AI factions are using these things ... who is the admiral of the enemy fleet? ... the espionage might be broken, so
-- this should be player facing just for debugging"). Not espionage, not what the player knows: the mod's own state for
-- each faction (its council, promotions, spies, intelligence, treasury) and an on-demand ENGINE read of its fleets and
-- their commanders. Each section says plainly when a system has never run for that faction, and which player systems
-- AI factions do not have at all - an empty section is information, never hidden.
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][TRUTH] " .. tostring(m)) end end
local ui = { fac = nil }
A._truthFleets = A._truthFleets or {}
local function now() return (GetCurTime and GetCurTime()) or 0 end
local function hrs(t) local s = now() - (tonumber(t) or 0); return (s < 3600) and (math.floor(s / 60) .. " min ago") or (math.floor(s / 3600) .. " h ago") end

-- pure: one faction's mod-side truth as labelled lines { {label, value, kind} } (kind: good|bad|dim|nil)
function A.TruthLines(fac, S)
    S = S or {}
    local L = {}
    local function add(l, v, k) L[#L + 1] = { l, tostring(v), k } end
    local pic = S.pic
    if type(pic) == "table" then
        add("Warships", pic.fc or "unknown")
        add("Sectors held", pic.sec or "unknown")
        add("Yards / wharfs", tostring(pic.yards or "?") .. " / " .. tostring(pic.wharfs or "?"))
        local wars = {}
        for _, w in ipairs(pic.wars or {}) do wars[#wars + 1] = w.enemy end
        add("At war with", (#wars > 0) and table.concat(wars, ", ") or "nobody")
        add("Allies", (#(pic.allies or {}) > 0) and table.concat(pic.allies, ", ") or "none")
        add("Standing with the player", pic.relp and string.format("%+.2f", pic.relp) or "unknown")
        add("Census", hrs(pic.t))
    elseif fac == "xenon" or fac == "khaak" then
        add("Census", "none - the Xenon and the Kha'ak hold no councils", "dim")
    elseif S.censusRan then
        -- Ken 2026-11-08 ('the court of curbs has zero anything at all'): the census counts only realms that hold something
        add("Census", "none - dormant in this galaxy: it holds no station and no warship, so no council sits for it", "dim")
    else
        add("Census", "none since the last UI reload (the census runs every few game minutes; Xenon and Kha'ak have none - they hold no councils)", "dim")
    end
    local last = S.last
    if type(last) == "table" then
        add("Council last decided", tostring(last.kind) .. ((last.target and last.target ~= "none") and (" -> " .. tostring(last.target)) or "") .. " (" .. hrs(last.t) .. ")", "good")
        if last.statement and last.statement ~= "" then add("Its statement", '"' .. tostring(last.statement):sub(1, 160) .. '"') end
    else
        add("Council", "has not sat since this session started", "dim")
    end
    add("Pressure to convene", math.floor(tonumber(S.pressure) or 0) .. ((S.why and #S.why > 0) and (" - " .. tostring(S.why[#S.why]):sub(1, 100)) or ""))
    local g = {}
    for tgt, goal in pairs(S.goals or {}) do g[#g + 1] = tostring(goal.sector) .. " from " .. tostring(tgt) end
    if #g > 0 then add("War goals", table.concat(g, "; ")) end
    add("Officers promoted by its council", (S.promoted and #S.promoted > 0) and table.concat(S.promoted, "; ") or "none yet", (S.promoted and #S.promoted > 0) and "good" or "dim")
    add("Officers up for promotion", tonumber(S.cands) or 0)
    local own, inside = {}, {}
    local day = (A.GameDay and A.GameDay()) or 0
    for _, a in ipairs(S.agents or {}) do
        local ord = type(a.ord) == "table" and a.ord or {}
        local what = tostring(ord.k or "?") .. (ord.dom and (":" .. tostring(ord.dom)) or "") .. (ord.nm and (" " .. tostring(ord.nm)) or "")
        local term = a.gone and "gone (a trail)" or (a.over and "term up" or (tonumber(a.untilHr) and ((a.untilHr - day) .. " h left") or "no term"))
        if a.owner == fac then own[#own + 1] = tostring(a.name or "?") .. " in " .. tostring(a.target) .. " [" .. what .. ", " .. term .. ", exp " .. tostring(a.exp or 0) .. "]" .. (a.turned and " (turned someone)" or "") end
        if a.target == fac then inside[#inside + 1] = tostring(a.owner) .. " (" .. tostring(a.name or "?") .. ")" end
    end
    add("Its spies work", (#own > 0) and table.concat(own, ", ") or "nobody", (#own > 0) and "good" or "dim")
    add("Spies inside it", (#inside > 0) and table.concat(inside, ", ") or "none")
    -- #882b why it spies (or does not): its pressure toward each target and its last decisions (DEBUG - never game-facing)
    local bk = A._spyBook
    if type(bk) == "table" then
        local pr = {}
        for k, v in pairs(bk.p or {}) do local o, t = k:match("^([^>]+)>(.+)$"); if o == fac then pr[#pr + 1] = t .. " " .. tostring(v) end end
        table.sort(pr)
        add("Espionage pressure", (#pr > 0) and table.concat(pr, ", ") or "none", "dim")
        local ls = bk.last and bk.last[fac]
        if type(ls) == "table" then add("Last espionage decision", tostring(ls.k) .. " (hour " .. tostring(ls.h) .. ")" .. (ls.r and (" - " .. tostring(ls.r)) or "")) end
        local n = 0
        for i = #(bk.log or {}), 1, -1 do
            local e = bk.log[i]
            if e and e.o == fac and n < 3 then n = n + 1; add("  - hour " .. tostring(e.h), tostring(e.k) .. " " .. tostring(e.t or "") .. (e.r and (" - " .. tostring(e.r)) or "")) end
        end
    end
    local led = S.ledger or {}
    add("Its intelligence holds", #led .. " item(s)", (#led > 0) and "good" or "dim")
    for i = 1, math.min(3, #led) do
        local e = led[i]
        add("  - about " .. ((e.src == "player") and "the player" or tostring(e.src)), tostring(e.tt):sub(1, 110) .. " [cred " .. tostring(e.cred or "?") .. ", " .. tostring(e.how or "?") .. "]")
    end
    if S.treasury then add("Treasury", S.treasury) end
    add("Chain of command / billets", "player-only - AI factions have no Officer Corps (their admirals are the fleet commanders below)", "dim")
    return L
end

local function gather(fac)
    local S = { pic = A._strat and A._strat[fac], censusRan = type(A._strat) == "table" and next(A._strat) ~= nil }
    local st = A._stratSt or {}
    S.last = A._stratLast and A._stratLast[fac]
    S.pressure = st.pressure and st.pressure[fac]
    S.why = st.why and st.why[fac]
    S.goals = st.goals and st.goals[fac]
    S.ledger = A._facLedger and A._facLedger[fac]
    S.agents = A._aiAgents or A._truthAgents   -- #882b the live mirror the pass keeps (was a once-per-session copy)
    S.cands = A._battles and A._battles.cands and A._battles.cands[fac] and #A._battles.cands[fac] or 0
    S.promoted = {}
    for _, e in ipairs(A._worldEvents or {}) do
        local tt = tostring(e.tt or "")
        if tt:find("was promoted to", 1, true) and (e.af == fac or e.org == fac or e.a == fac) then S.promoted[#S.promoted + 1] = tt:sub(1, 90) end
    end
    if A.TreasuryLine then local ok, tl = pcall(A.TreasuryLine, fac); if ok and tl then S.treasury = tostring(tl):sub(1, 120) end end
    return S
end

-- pure (the approved Debug canvas, "IS IT LANDING?"): the quiet systems since the last reload, by domain - how often each ran and
-- what it found, from aic_health.lua's own counts (a tick that never ran says so: idle and dead must not read the same), then
-- that domain's switches. ticks = A._health.ticks, expect = A.HEALTH_TICKS, switchLine(dom) -> "a=ON b=OFF".
-- -> rows { head } | { k, v, col } with col good / bad / dim / label
local TICK_WORDS = { Plan_review = "Plan reviews", IntelDigest = "Intelligence digest", Gov_review = "Governor reviews",
    Trade_tick = "Trade", SupplyTick = "Supply contracts", RewardTick = "Rewards", career = "Careers", clearance = "Clearance screenings" }
-- 476: elapsed = game seconds since the reload; with a system's schedule (HEALTH_TICKS every) a system that has not run reads NOT DUE
-- YET inside it and OVERDUE (red, a fault) past it. Without elapsed it reads as before.
local function mins(sec) local m = math.floor((tonumber(sec) or 0) / 60 + 0.5); return (m < 1) and "under a minute" or (m .. ((m == 1) and " minute" or " minutes")) end
-- 476 RUN NOW (Ken 2026-11-08: 'anything we need to test, you need to be able to like make it happen now'): the test commands run the
-- REAL system on the real state at once - they move the schedule, never the outcome. Lua systems run here; a game-side (MD) system
-- waits for its trigger (asked of Codex). Behind SETTINGS > OTHER > Test commands.
A.DEBUG_RUN = { IntelDigest = "IntelDigest", career = "CareerTick", clearance = "ClearanceTick", SupplyTick = "SupplyTick", RewardTick = "RewardTick" }
-- 483 the game-side systems run through Codex's native listener (DEAD-WORLD J: aic_strategy.lua A.DebugRunMd - the game's own pass on
-- demand, behind the same Test commands switch); until that listener exists their buttons stay 'own schedule only'
A.DEBUG_RUN_MD = { Plan_review = true, Gov_review = true, Trade_tick = true, Strat_census = true, Newscast = true }
local function mdCan(name) return A.DEBUG_RUN_MD[tostring(name)] == true and type(A.DebugRunMd) == "function" end
-- CLAUDE 541 PROCESS-EFF-1 (3): two game-side systems already answer a request (the census 'sim council' asks for, the newscast
-- 'sim dispatch' asks for) - RUN NOW raises that same request. The others still wait for a listener.
A.DEBUG_RUN_EVT = { Strat_census = { "strat_test", { go = "1" } }, Newscast = { "wardesk_force", {} } }
local function evtCan(name) return A.DEBUG_RUN_EVT[tostring(name)] ~= nil and type(AddUITriggeredEvent) == "function" end
function A.DebugRunCan(name)
    local fn = A.DEBUG_RUN[tostring(name)] and A[A.DEBUG_RUN[tostring(name)]]
    return type(fn) == "function" or mdCan(name) or evtCan(name)
end
-- 496 RUN NOW for Galaxy events: the real writer (DynEventGenerate) at once, the type in turn; its own checks still accept or reject.
-- Galaxy events OFF (SETTINGS > POLITICAL > DIPLOMACY) or Test commands OFF refuses it - no call
A.GALAXY_TYPES = { "military", "political", "economic", "social", "anomalous" }
A._galaxyNext = A._galaxyNext or 1
function A.GalaxyRunOff()
    if tonumber(A.DYN_EVERY) == 0 then return "Galaxy events are off (SETTINGS > POLITICAL > DIPLOMACY)" end
    if type(A.DynEventGenerate) ~= "function" then return "Galaxy events are not loaded" end
    return nil
end
function A.DebugGalaxyEventNow()
    if A.DEV_COMMANDS == false then return false, "test commands are off (SETTINGS > OTHER)" end
    local off = A.GalaxyRunOff()
    if off then return false, off end
    local ty = A.GALAXY_TYPES[((A._galaxyNext - 1) % #A.GALAXY_TYPES) + 1]
    A._galaxyNext = A._galaxyNext + 1
    local ok, e = pcall(A.DynEventGenerate, ty)
    if DebugError then DebugError("[AICHAT][TRUTH] DEBUG RUN NOW Galaxy event (" .. ty .. "): " .. (ok and "asked the writer" or ("error " .. tostring(e)))) end
    return ok, ok and ("a " .. ty .. " event is being written - its result follows in the log") or tostring(e)
end
function A.DebugRunNow(name)
    if A.DEV_COMMANDS == false then return false, "test commands are off (SETTINGS > OTHER)" end
    local fn = A.DEBUG_RUN[tostring(name)] and A[A.DEBUG_RUN[tostring(name)]]
    if type(fn) ~= "function" and mdCan(name) then   -- 483: the game side runs it; its own log line ('AIC DEBUG RUN ...') says what happened
        local okM, ran, why = pcall(A.DebugRunMd, tostring(name))
        local ok = okM and ran == true
        if DebugError then DebugError("[AICHAT][TRUTH] DEBUG RUN NOW " .. tostring(name) .. ": " .. (ok and "asked the game side" or ("refused - " .. tostring(okM and why or ran)))) end
        return ok, ok and "asked the game side - its result follows in the log" or tostring(okM and why or ran)
    end
    if type(fn) ~= "function" and evtCan(name) then   -- 541: the request the game side already listens for
        local ev = A.DEBUG_RUN_EVT[tostring(name)]
        local ok = pcall(AddUITriggeredEvent, "ai_influence", ev[1])   -- #208 2-arg: none of these cues reads a value
        if DebugError then DebugError("[AICHAT][TRUTH] DEBUG RUN NOW " .. tostring(name) .. ": " .. (ok and "asked the game side" or "the request could not be raised")) end
        return ok, ok and "asked the game side - its result follows in the log" or "the request could not be raised"
    end
    if type(fn) ~= "function" then return false, "it runs on its own schedule - no trigger yet" end
    local ok, e = pcall(fn)
    if DebugError then DebugError("[AICHAT][TRUTH] DEBUG RUN NOW " .. tostring(name) .. ": " .. (ok and "ran" or ("error " .. tostring(e)))) end
    return ok, ok and "ran" or tostring(e)
end
-- 476: a realm's council called to sit at once through its own protected path (aic_strategy StratOwe); the council still decides
function A.DebugConveneNow(fac)
    if A.DEV_COMMANDS == false then return false, "test commands are off (SETTINGS > OTHER)" end
    if not (A.StratOwe and type(A._strat) == "table" and A._strat[tostring(fac)]) then return false, "no council sits for this realm" end
    local ok, r = pcall(A.StratOwe, tostring(fac), "the realm's leaders called the council to sit at once")
    if DebugError then DebugError("[AICHAT][TRUTH] DEBUG CONVENE " .. tostring(fac) .. ": " .. ((ok and r) and "owed a sitting now" or ("refused " .. tostring(r)))) end
    return ok and r == true, (ok and r) and "the council sits at its next turn" or tostring(r)
end
-- 758 GALAXY-SURGE (Ken 2026-11-18: "get this game firing on all cylinders ... every faction engaging in every facet of gameplay
-- we've built"): one test command runs every galaxy system's REAL trigger at once - the census, every realm's council owed a
-- sitting (its protected path, so the request governor still paces them), the warship-need scan (AI realms asking, selling and
-- paying for warships), the trade-war rescan, a galaxy event of each kind, the newscast and the Lua RUN NOW systems. It moves
-- schedules only: councils, dice, validation and treasuries decide what happens. Behind SETTINGS > OTHER > Test commands.
function A.GalaxySurge()
    if A.DEV_COMMANDS == false then return false, "test commands are off (SETTINGS > OTHER)" end
    local done, skipped = {}, {}
    local function try(name, fn)
        local ok, e = pcall(fn)
        if ok and e ~= false then done[#done + 1] = name else skipped[#skipped + 1] = name .. ((not ok and e) and (" (" .. tostring(e):sub(1, 60) .. ")") or "") end
    end
    local function evt(ctl, p)
        return function()
            if type(AddUITriggeredEvent) ~= "function" then return false end
            AddUITriggeredEvent("ai_influence", ctl)   -- #208 2-arg (MD reads no value)
            return true
        end
    end
    try("census", evt("strat_test", { go = "1" }))
    local nc, refused = 0, 0
    if type(A._strat) == "table" then
        for fac in pairs(A._strat) do
            local ok = A.DebugConveneNow(fac)
            if ok then nc = nc + 1 else refused = refused + 1 end
        end
    end
    done[#done + 1] = nc .. " council(s) owed a sitting" .. ((refused > 0) and (" (" .. refused .. " refused)") or "")
    try("warship-need scan", evt("war_need_test", { go = "1" }))
    if type(A.TradeWarTick) == "function" then try("trade-war rescan", function() A.TradeWarTick() end) end
    if type(A.DynEventGenerate) == "function" and tonumber(A.DYN_EVERY) ~= 0 then
        for _, ty in ipairs(A.GALAXY_TYPES or {}) do try(ty .. " event", function() A.DynEventGenerate(ty) end) end
    else
        skipped[#skipped + 1] = "galaxy events (" .. tostring(A.GalaxyRunOff and A.GalaxyRunOff() or "off") .. ")"
    end
    try("newscast", evt("wardesk_force", {}))
    local names = {}
    for name in pairs(A.DEBUG_RUN or {}) do names[#names + 1] = name end
    -- 761: the game-side passes Codex's RUN NOW listener (DEAD-WORLD J, A.DebugRunMd) now answers - plan review, governor review,
    -- the trade tick (the census and the newscast already ran above through their own requests)
    if type(A.DebugRunMd) == "function" then
        for name in pairs(A.DEBUG_RUN_MD or {}) do
            if name ~= "Strat_census" and name ~= "Newscast" then names[#names + 1] = name end
        end
    end
    table.sort(names)
    for _, name in ipairs(names) do
        try(name, function() local ok, why = A.DebugRunNow(name); if not ok then error(why) end end)
    end
    local msg = "GALAXY SURGE: " .. table.concat(done, ", ") .. ((#skipped > 0) and (" | not run: " .. table.concat(skipped, ", ")) or "")
    if DebugError then DebugError("[AICHAT][TRUTH] " .. msg) end
    return true, msg
end
function A.TruthLandingRows(ticks, expect, domains, switchLine, elapsed)
    ticks = type(ticks) == "table" and ticks or {}
    local rows = {}
    local everyOf = {}
    for _, e in ipairs(expect or {}) do if type(e) == "table" and e[1] then everyOf[e[1]] = (A.HealthEvery and A.HealthEvery(e)) or tonumber(e.every) end end
    for _, dom in ipairs(domains or {}) do
        local mine, seen, extra = {}, {}, {}
        for _, e in ipairs(expect or {}) do if e[2] == dom then mine[#mine + 1] = e[1]; seen[e[1]] = true end end
        for name, t in pairs(ticks) do if type(t) == "table" and t.d == dom and not seen[name] then extra[#extra + 1] = name end end
        table.sort(extra)
        for _, n in ipairs(extra) do mine[#mine + 1] = n end
        local sw = switchLine and switchLine(dom) or ""
        if #mine > 0 or sw ~= "" then
            rows[#rows + 1] = { head = string.upper(dom) }
            for _, name in ipairs(mine) do
                local t = ticks[name]
                local label = TICK_WORDS[name] or (tostring(name):gsub("_", " "))
                if type(t) ~= "table" or (tonumber(t.runs) or 0) == 0 then
                    local ev, el = everyOf[name], tonumber(elapsed)
                    if ev and el and el > ((A.SETB_DUE and A.SETB_DUE(ev)) or (ev * 1.5 + 60)) then
                        rows[#rows + 1] = { k = label, v = "OVERDUE - it runs every " .. mins(ev) .. " and has not run in the " .. mins(el)
                            .. " since the last reload. A fault.", col = "bad" }
                    elseif ev and el then
                        rows[#rows + 1] = { k = label, v = "NOT RUN YET - not due: it runs every " .. mins(ev) .. " (" .. mins(el)
                            .. " since the last reload)", col = "dim" }
                    else
                        rows[#rows + 1] = { k = label, v = "NOT RUN YET - nothing has called on it since the last reload", col = "dim" }
                    end
                else
                    local outs, ws = {}, {}
                    for o, n in pairs(type(t.out) == "table" and t.out or {}) do outs[#outs + 1] = { o = o, n = n } end
                    table.sort(outs, function(p, q) if p.n ~= q.n then return p.n > q.n end return p.o < q.o end)
                    for _, o in ipairs(outs) do ws[#ws + 1] = o.o .. " " .. o.n end
                    rows[#rows + 1] = { k = label, v = t.runs .. ((t.runs == 1) and " run" or " runs") .. ((#ws > 0) and (" - " .. table.concat(ws, ", ")) or ""),
                                        col = (type(t.out) == "table" and t.out.error) and "bad" or "good" }
                end
            end
            if sw ~= "" then rows[#rows + 1] = { k = "Switches", v = sw, col = "label" } end
        end
    end
    return rows
end

local function draw(frame, x, y, w, h)
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local TOK, Helper = K.TOK, rawget(_G, "Helper")
    if not A._truthAgents and A.LoadCard and not ui.loading then
        ui.loading = true
        A.LoadCard("aic_ai_agents", function(c) A._truthAgents = (type(c) == "table" and type(c.agents) == "table") and c.agents or {}; ui.loading = false; hub.refresh() end)
    end
    -- #736 every faction the game knows (Xenon and Kha'ak too - often the enemy whose admirals you want), not only those the
    -- strategic census has reported since the last UI reload (live: after /reloadui the tab was empty until the next census)
    local facs, seen = {}, {}
    for f in pairs(A._strat or {}) do if not seen[f] then seen[f] = true; facs[#facs + 1] = f end end
    for f in pairs(A._facNames or {}) do if f ~= "player" and not seen[f] then seen[f] = true; facs[#facs + 1] = f end end
    table.sort(facs)
    if #facs == 0 and not A.HealthRows then K.note(frame, x, y, w, "No faction is known yet - the game sends the faction list when a channel first opens.", TOK.dim); return end
    ui.fac = ui.fac or (A.HealthRows and "__health") or facs[1]   -- #876 the tab opens on the systems health page
    if ui.fac == "__facpics" and A.DebugFacPicsOnFleet and A.DebugFacPicsOnFleet() then ui.fac = "__health" end   -- DEC-8 moved to FLEET
    local lw = math.floor(w * 0.18)
    local gap = Helper.scaleX(16)
    local rx, rw = x + lw + gap, w - lw - gap
    -- left: the factions (one table)
    local lt = frame:addTable(1, { tabOrder = K.nextTab(), x = x, y = y, width = lw, backgroundID = "solid", backgroundColor = TOK.panel })
    -- #876 what started, what is failing (aic_health.lua)
    if A.HealthRows then
        local hr0 = lt:addRow(true, {})
        hr0[1]:createButton({ active = true, bgColor = (ui.fac == "__health") and TOK.sel or TOK.btn })
            :setText("SYSTEMS HEALTH", { color = TOK.accent })
        hr0[1].handlers.onClick = function() ui.fac = "__health"; hub.refresh() end
    end
    -- the Debug canvas "IS IT LANDING?": the quiet systems, from aic_health.lua's counts
    if A.HEALTH_TICKS and A.TruthLandingRows then
        local lr = lt:addRow(true, {})
        lr[1]:createButton({ active = true, bgColor = (ui.fac == "__landing") and TOK.sel or TOK.btn })
            :setText("IS IT LANDING?", { color = TOK.accent })
        lr[1].handlers.onClick = function() ui.fac = "__landing"; hub.refresh() end
    end
    -- UI-26 the Debug canvas "THINKING": what was asked of the service this real hour, by category (aic_debug_boardui.lua)
    if A.DebugThinkingDraw then
        local tr = lt:addRow(true, {})
        tr[1]:createButton({ active = true, bgColor = (ui.fac == "__think") and TOK.sel or TOK.btn })
            :setText("THINKING", { color = TOK.accent })
        tr[1].handlers.onClick = function() ui.fac = "__think"; hub.refresh() end
    end
    -- #774 GH #59 P2: AiLive's own workload, measured (aic_perf.lua) - shown only while a developer has it on (/perf on)
    if A.PerfRows and A.PERF and A.PERF.on then
        local pr = lt:addRow(true, {})
        pr[1]:createButton({ active = true, bgColor = (ui.fac == "__perf") and TOK.sel or TOK.btn })
            :setText("AILIVE PERFORMANCE", { color = TOK.accent })
        pr[1].handlers.onClick = function() ui.fac = "__perf"; hub.refresh() end
    end
    -- the chain-of-command exercise (aic_exercise.lua): every seat filled, to see the whole chain work
    if A.ExerciseRows then
        local er = lt:addRow(true, {})
        er[1]:createButton({ active = true, bgColor = (ui.fac == "__exercise") and TOK.sel or TOK.btn })
            :setText("CHAIN EXERCISE", { color = TOK.accent })
        er[1].handlers.onClick = function() ui.fac = "__exercise"; hub.refresh() end
    end
    -- W1 (Ken 2026-11-06: "we need to track them so we can debug") every story spread, its whole chain (aic_rumours.lua)
    if A.RumoursDebugRows then
        local rr = lt:addRow(true, {})
        rr[1]:createButton({ active = true, bgColor = (ui.fac == "__rumours") and TOK.sel or TOK.btn })
            :setText("RUMOURS", { color = TOK.accent })
        rr[1].handlers.onClick = function() ui.fac = "__rumours"; hub.refresh() end
    end
    -- DEC-8 (Ken 2026-11-04) FACTION PICTURES lives here unless SETTINGS keeps it on FLEET (aic_debug_boardui.lua)
    if A.DebugFacPicDraw and not (A.DebugFacPicsOnFleet and A.DebugFacPicsOnFleet()) then
        local fr = lt:addRow(true, {})
        fr[1]:createButton({ active = true, bgColor = (ui.fac == "__facpics") and TOK.sel or TOK.btn })
            :setText("FACTION PICTURES", { color = TOK.accent })
        fr[1].handlers.onClick = function() ui.fac = "__facpics"; hub.refresh() end
    end
    local hr = lt:addRow(false, { bgColor = TOK.header })
    hr[1]:createText("  AI FACTIONS (DEBUG)", { color = TOK.heading, fontsize = K.font(11) })
    for _, f in ipairs(facs) do
        local r = lt:addRow(true, {})
        r[1]:createButton({ active = true, bgColor = (f == ui.fac) and TOK.sel or TOK.btn })
            :setText(K.ascii((A.FactionName and A.FactionName(f)) or f), { color = TOK.value })
        r[1].handlers.onClick = function() ui.fac = f; hub.refresh() end
    end
    -- right: ground truth (one table)
    local fac = ui.fac
    -- UI-26 the Debug canvas, step two: SYSTEMS HEALTH as four tiles and THINKING, one table each (aic_debug_boardui.lua);
    -- if one cannot be drawn, the plain page below says so instead
    local failed
    if fac == "__health" and A.DebugHealthDraw then
        local ok, e = pcall(A.DebugHealthDraw, frame, rx, y, rw, h)
        if ok then return end
        failed = e; log("SYSTEMS HEALTH board failed, the plain rows instead: " .. tostring(e))
    end
    if fac == "__think" and A.DebugThinkingDraw then
        local ok, e = pcall(A.DebugThinkingDraw, frame, rx, y, rw, h)
        if ok then return end
        failed = e; log("THINKING failed: " .. tostring(e))
    end
    if fac == "__facpics" and A.DebugFacPicDraw then
        local ok, e = pcall(A.DebugFacPicDraw, frame, rx, y, rw, h)
        if ok then return end
        failed = e; log("FACTION PICTURES failed: " .. tostring(e))
    end
    local t = frame:addTable(2, { tabOrder = K.nextTab(), x = rx, y = y, width = rw, backgroundID = "solid", backgroundColor = TOK.panel })
    t:setColWidthPercent(1, 32)
    if fac == "__think" or fac == "__facpics" then
        local r = t:addRow(false, {})
        r[1]:setColSpan(2):createText(K.ascii(((fac == "__think") and "THINKING" or "FACTION PICTURES") .. " could not be drawn: "
            .. tostring(failed or "it is not loaded")), { color = TOK.bad, wordwrap = true })
        return
    end
    if fac == "__rumours" and A.RumoursDebugRows then   -- W1
        local r0 = t:addRow(false, { bgColor = TOK.header })
        r0[1]:setColSpan(2):createText("  RUMOURS - every story spread, who started it and where it went (DEBUG)", { color = TOK.heading, fontsize = K.font(11) })
        local okR, rows = pcall(A.RumoursDebugRows)
        rows = (okR and type(rows) == "table") and rows or {}
        if #rows == 0 then
            local r1 = t:addRow(false, {})
            r1[1]:setColSpan(2):createText(K.ascii("No story has been spread yet. Order one of your officers to spread one (SETTINGS > POLITICAL > ESPIONAGE"
                .. " 'Whisper campaigns' " .. ((A.RUMOURS and A.RUMOURS.on == false) and "is OFF" or "is ON") .. ")."), { color = TOK.label, wordwrap = true })
        end
        -- W2: what each realm's people believe now (DEBUG only - the player never sees opinion numbers)
        if A.OpinionDebugRows then
            local okO, orows = pcall(A.OpinionDebugRows)
            for _, o in ipairs((okO and type(orows) == "table") and orows or {}) do
                local r = t:addRow(true, {})
                r[1]:createText(K.ascii("OPINION  " .. tostring(o.who)), { color = TOK.label })
                r[2]:createText(K.ascii("of " .. tostring(o.about) .. ": " .. tostring(o.v) .. "  (voice " .. tostring(o.voice)
                    .. (o.held and (", held " .. tostring(o.held) .. " h past the line") or "") .. ")"), { color = TOK.value, wordwrap = true })
            end
        end
        for _, w in ipairs(rows) do
            local r = t:addRow(true, {})
            r[1]:createText(K.ascii(tostring(w.id) .. "  about " .. tostring(w.about) .. "  (severity " .. tostring(w.sev) .. ")"), { color = TOK.label, wordwrap = true })
            r[2]:createText(K.ascii("\"" .. tostring(w.said) .. "\"  -  spread by " .. tostring(w.by) .. (w.disc and (" (discretion " .. tostring(w.disc) .. ")") or "")
                .. ".  CHAIN: " .. tostring(w.path) .. ((w.heard or "") ~= "" and (".  " .. tostring(w.heard)) or "") .. "."), { color = TOK.value, wordwrap = true })
        end
        return
    end
    if fac == "__health" and A.HealthRows then   -- #876
        local r0 = t:addRow(false, { bgColor = TOK.header })
        r0[1]:setColSpan(2):createText("  SYSTEMS HEALTH", { color = TOK.heading, fontsize = K.font(11) })
        for _, l in ipairs(A.HealthRows()) do
            local r = t:addRow(true, {})
            r[1]:createText(K.ascii(l[1]), { color = TOK.label })
            r[2]:createText(K.ascii(l[2]), { color = (l[3] == "ok" and TOK.good) or (l[3] == "down" and TOK.bad) or TOK.value, wordwrap = true })
        end
        return
    end
    if fac == "__landing" and A.TruthLandingRows then
        local r0 = t:addRow(false, { bgColor = TOK.header })
        r0[1]:setColSpan(2):createText("  IS IT LANDING? - since the last reload", { color = TOK.heading, fontsize = K.font(11) })
        local r1 = t:addRow(false, {})
        r1[1]:setColSpan(2):createText(K.ascii("A system that ran and found nothing to do says quiet; one that has not run says NOT RUN YET while it is"
            .. " not due, and OVERDUE once it should have run. A switch that is ON while its system never runs is a fault, not a choice."), { color = TOK.label, wordwrap = true })
        local H = A._health or {}
        local rows = A.TruthLandingRows(H.ticks, A.HEALTH_TICKS, A.HEALTH_DOMAINS or {},
            function(dom) local ok, _, line = pcall(A.HealthSwitchValues, nil, dom); return ok and line or "" end, A.HealthElapsed and A.HealthElapsed())
        local COL = { good = TOK.good, bad = TOK.bad, dim = TOK.dim, label = TOK.label }
        for _, l in ipairs(rows) do
            if l.head then
                local rh = t:addRow(false, { bgColor = TOK.header })
                rh[1]:setColSpan(2):createText("  " .. K.ascii(l.head), { color = TOK.heading })
            else
                local r = t:addRow(true, {})
                r[1]:createText(K.ascii(l.k), { color = TOK.label })
                r[2]:createText(K.ascii(l.v), { color = COL[l.col] or TOK.value, wordwrap = true })
            end
        end
        -- 476 RUN NOW: each system on demand (test commands); a game-side one says it has no trigger yet
        if A.DEV_COMMANDS ~= false and A.DebugRunNow then
            local rh = t:addRow(false, { bgColor = TOK.header })
            rh[1]:setColSpan(2):createText("  RUN NOW - the real system on the real state, at once (it moves the schedule, never the outcome)", { color = TOK.heading })
            local names = {}
            for _, e in ipairs(A.HEALTH_TICKS or {}) do names[#names + 1] = e[1] end
            for i = 1, #names, 2 do
                local br = t:addRow(true, {})
                for c = 1, 2 do
                    local nm = names[i + c - 1]
                    if nm then
                        local can = A.DebugRunCan(nm)   -- 483: a Lua system, or a game-side one with Codex's listener
                        br[c]:createButton({ active = can, bgColor = TOK.btn })
                            :setText(K.ascii((TICK_WORDS[nm] or nm) .. (can and "" or " - own schedule only")), { halign = "center", color = can and TOK.value or TOK.dim })
                        if can then br[c].handlers.onClick = function() A.DebugRunNow(nm); hub.refresh() end end
                    end
                end
            end
            if type(A.DebugRunMd) == "function" or (A.DebugRunCan("Strat_census") and A.DebugRunCan("Newscast")) then   -- 483, 541: the council census and the newscast on demand (game side)
                local er = t:addRow(true, {})
                for c, it in ipairs({ { "Strat_census", "Council census" }, { "Newscast", "Newscast" } }) do
                    er[c]:createButton({ active = true, bgColor = TOK.btn }):setText(K.ascii(it[2]), { halign = "center", color = TOK.value })
                    er[c].handlers.onClick = function() A.DebugRunNow(it[1]); hub.refresh() end
                end
            end
            if A.SupplyHourNow then   -- 541: every active supply contract's hour closes now (real deliveries decide met or short)
                local sr = t:addRow(true, {})
                sr[1]:setColSpan(2):createButton({ active = true, bgColor = TOK.btn })
                    :setText(K.ascii("Supply contracts - close this hour now"), { halign = "center", color = TOK.value })
                sr[1].handlers.onClick = function()
                    local ok, why = A.SupplyHourNow()
                    log("DEBUG RUN NOW supply hour: " .. tostring(why))
                    hub.refresh()
                end
            end
            if A.ProclaimArriveNow then   -- 485: proclamations still travelling to you (Comms range ON) arrive now
                local pr = t:addRow(true, {})
                pr[1]:setColSpan(2):createButton({ active = true, bgColor = TOK.btn })
                    :setText(K.ascii("Proclamations on their way - arrive now"), { halign = "center", color = TOK.value })
                pr[1].handlers.onClick = function() A.ProclaimArriveNow(); hub.refresh() end
            end
            if A.BoardSitNow then   -- CLAUDE 572: the next board of inquiry waiting sits now (aic_board.lua)
                local bs = t:addRow(true, {})
                bs[1]:setColSpan(2):createButton({ active = true, bgColor = TOK.btn })
                    :setText(K.ascii("Board of inquiry - sit the next hearing now"), { halign = "center", color = TOK.value })
                bs[1].handlers.onClick = function()
                    local ok, why = A.BoardSitNow()
                    log("DEBUG RUN NOW board of inquiry: " .. tostring(why))
                    hub.refresh()
                end
            end
            if A.LossCallAgain then   -- CLAUDE 571 LOSS-ARC-1 beat 1: the call about the newest officer adrift, made again (aic_lossarc.lua)
                local lc = t:addRow(true, {})
                lc[1]:setColSpan(2):createButton({ active = true, bgColor = TOK.btn })
                    :setText(K.ascii("Loss call - the newest officer adrift, again"), { halign = "center", color = TOK.value })
                lc[1].handlers.onClick = function()
                    local ok, why = A.LossCallAgain()
                    log("DEBUG RUN NOW loss call: " .. tostring(why))
                    hub.refresh()
                end
            end
            if A.LossRescueAgain then   -- CLAUDE 586 LOSS-ARC-1: the last rescue report, told again (aic_lossarc.lua)
                local lr = t:addRow(true, {})
                lr[1]:setColSpan(2):createButton({ active = true, bgColor = TOK.btn })
                    :setText(K.ascii("Rescue report - the last one, again"), { halign = "center", color = TOK.value })
                lr[1].handlers.onClick = function()
                    local ok, why = A.LossRescueAgain()
                    log("DEBUG RUN NOW rescue report: " .. tostring(why))
                    hub.refresh()
                end
            end
            if A.ReachNeedNow then   -- CLAUDE 594 BL-PORT-1 slice 1: the last station read in your sector asks now (aic_reachout.lua)
                local rn = t:addRow(true, {})
                rn[1]:setColSpan(2):createButton({ active = true, bgColor = TOK.btn })
                    :setText(K.ascii("People reaching out - the station's request, now"), { halign = "center", color = TOK.value })
                rn[1].handlers.onClick = function()
                    local ok, why = A.ReachNeedNow()
                    log("DEBUG RUN NOW station request: " .. tostring(why))
                    hub.refresh()
                end
            end
            if A.ReachThanksNow then   -- CLAUDE 606 BL-PORT-1 slice 1: a manager whose request your ship answered thanks you now
                local tn = t:addRow(true, {})
                tn[1]:setColSpan(2):createButton({ active = true, bgColor = TOK.btn })
                    :setText(K.ascii("People reaching out - a manager's thanks, now"), { halign = "center", color = TOK.value })
                tn[1].handlers.onClick = function()
                    local ok, why = A.ReachThanksNow()
                    log("DEBUG RUN NOW manager's thanks: " .. tostring(why))
                    hub.refresh()
                end
            end
            if A.ErrandDeadlineNow then   -- CLAUDE 649 BL-PORT-1 slice 2a: the clock moves, never the outcome (aic_errand.lua)
                local en = t:addRow(true, {})
                en[1]:setColSpan(2):createButton({ active = true, bgColor = TOK.btn })
                    :setText(K.ascii("Errand - reach the deadline now"), { halign = "center", color = TOK.value })
                en[1].handlers.onClick = function()
                    local ok, why = A.ErrandDeadlineNow()
                    log("DEBUG RUN NOW errand deadline: " .. tostring(why))
                    hub.refresh()
                end
            end
            if A.BulletinRunNow then   -- CLAUDE 566: the newest real war or peace told again in the logbook (aic_bulletin.lua)
                local bn = t:addRow(true, {})
                bn[1]:setColSpan(2):createButton({ active = true, bgColor = TOK.btn })
                    :setText(K.ascii("Logbook bulletin - tell the newest war or peace again"), { halign = "center", color = TOK.value })
                bn[1].handlers.onClick = function()
                    local ok, why = A.BulletinRunNow()
                    log("DEBUG RUN NOW bulletin: " .. tostring(why))
                    hub.refresh()
                end
            end
            if A.DebugGalaxyEventNow then   -- 496: a galaxy event written now by the real writer (the type in turn)
                local gr = t:addRow(true, {})
                local gOff = A.GalaxyRunOff()
                gr[1]:setColSpan(2):createButton({ active = gOff == nil, bgColor = TOK.btn })
                    :setText(K.ascii("Galaxy event - write one now" .. (gOff and " - off" or "")), { halign = "center", color = gOff and TOK.dim or TOK.value })
                if gOff == nil then gr[1].handlers.onClick = function() A.DebugGalaxyEventNow(); hub.refresh() end end
            end
        end
        return
    end
    if fac == "__exercise" and A.ExerciseRows then   -- the chain-of-command exercise
        local st = A._corps
        local rows = A.ExerciseRows(st)
        local nx, nv = 0, 0
        for _, r in ipairs(rows) do
            if r.state == "exercise" then nx = nx + 1 elseif r.state == "vacant" then nv = nv + 1 end
        end
        local r0 = t:addRow(false, { bgColor = TOK.header })
        r0[1]:setColSpan(2):createText("  CHAIN EXERCISE - every seat filled, to see the whole chain work", { color = TOK.heading, fontsize = K.font(11) })
        local r1 = t:addRow(false, {})
        r1[1]:setColSpan(2):createText(K.ascii(#rows .. " seats in the establishment, " .. nv .. " vacant, " .. nx .. " held for the exercise."
            .. " Exercise appointments are acting, waive only the rank rule, and leave nothing on anyone's record."), { color = TOK.label, wordwrap = true })
        local b1 = t:addRow(true, {})
        b1[1]:createButton({ active = (st ~= nil and nv > 0), bgColor = TOK.btn }):setText("FILL EVERY SEAT", { halign = "center", color = TOK.value })
        b1[1].handlers.onClick = function() if A.ExerciseFillLive then A.ExerciseFillLive() end; hub.refresh() end
        b1[2]:createButton({ active = (nx > 0), bgColor = TOK.btn }):setText("END THE EXERCISE", { halign = "center", color = TOK.value })
        b1[2].handlers.onClick = function() if A.ExerciseVacateLive then A.ExerciseVacateLive() end; hub.refresh() end
        local rh = t:addRow(false, { bgColor = TOK.header })
        rh[1]:createText("  SEAT", { color = TOK.heading })
        rh[2]:createText("  HELD BY - REPORTS TO", { color = TOK.heading })
        local COLS = { exercise = TOK.accent, vacant = TOK.bad, acting = TOK.value, filled = TOK.good }
        for _, r in ipairs(rows) do
            local rr = t:addRow(false, {})
            rr[1]:createText(K.ascii(r.title .. " - " .. r.scope), { color = TOK.label })
            rr[2]:createText(K.ascii(r.who .. ((r.state == "exercise") and " (exercise)" or (r.state == "acting" and " (acting)" or ""))
                .. "  ->  " .. r.up), { color = COLS[r.state] or TOK.value, wordwrap = true })
        end
        return
    end
    if fac == "__perf" and A.PerfRows then   -- #774
        for _, l in ipairs(A.PerfRows(nil, A.PerfClock and A.PerfClock() or 0)) do
            local r = t:addRow(true, (l[3] == "head") and { bgColor = TOK.header } or {})
            if l[3] == "head" then
                r[1]:setColSpan(2):createText("  " .. K.ascii(l[1]), { color = TOK.heading, fontsize = K.font(11) })
            else
                r[1]:createText(K.ascii(l[1]), { color = TOK.label })
                r[2]:createText(K.ascii(l[2]), { color = (l[3] == "dim") and TOK.dim or TOK.value, wordwrap = true })
            end
        end
        return
    end
    local function head(text)
        local r = t:addRow(false, { bgColor = TOK.header })
        r[1]:setColSpan(2):createText("  " .. string.upper(K.ascii(text)), { color = TOK.heading, fontsize = K.font(11) })
    end
    local COL = { good = TOK.good, bad = TOK.bad, dim = TOK.dim }
    head("GROUND TRUTH - " .. ((A.FactionName and A.FactionName(fac)) or fac) .. " (mod state, not intelligence)")
    local r0 = t:addRow(false, {})
    r0[1]:setColSpan(2):createText(K.ascii("Leader: " .. ((A.StratLeader and A.StratLeader(fac)) or "?")), { color = TOK.label, wordwrap = true })
    -- 476 RUN NOW: call this realm's council to sit at once (test commands; the council still decides)
    if A.DEV_COMMANDS ~= false and A.DebugConveneNow then
        local sits = type(A._strat) == "table" and A._strat[fac] ~= nil and A.StratOwe ~= nil
        -- 477 live #1108b476: right after a reload the census has not run yet - that is not 'no council'
        local ran = type(A._strat) == "table" and next(A._strat) ~= nil
        local why = (fac == "xenon" or fac == "khaak") and "The Xenon and the Kha'ak hold no councils"
            or ((not ran) and "CONVENE waits for the first census since the reload (every 10 minutes)" or "No council sits for this realm - dormant: no station, no warship")
        local cr = t:addRow(true, {})
        cr[1]:setColSpan(2):createButton({ active = sits, bgColor = TOK.btn })
            :setText(sits and "CONVENE THEIR COUNCIL NOW (test - the council still decides)" or why, { halign = "center", color = sits and TOK.value or TOK.dim })
        if sits then cr[1].handlers.onClick = function() A.DebugConveneNow(fac); hub.refresh() end end
    end
    for _, l in ipairs(A.TruthLines(fac, gather(fac))) do
        local r = t:addRow(false, {})
        r[1]:createText(K.ascii(l[1]), { color = TOK.label })
        r[2]:createText(K.ascii(l[2]), { color = COL[l[3]] or TOK.value, wordwrap = true })
    end
    head("FLEETS AND THEIR COMMANDERS (engine read)")
    local fl = A._truthFleets[fac]
    local br = t:addRow(true, {})
    br[1]:setColSpan(2):createButton({ active = true, bgColor = TOK.btn })
        :setText(fl and ("Read again (last read " .. hrs(fl.t) .. ")") or "Read this faction's fleets now", { halign = "center", color = TOK.value })
    br[1].handlers.onClick = function()
        pcall(function() AddUITriggeredEvent("ai_influence", "truth_fleets", { fac = fac }) end)
        log("asked MD for the fleets of " .. tostring(fac))
    end
    if fl then
        local s = t:addRow(false, {})
        s[1]:setColSpan(2):createText(K.ascii(fl.summary or ""), { color = TOK.label, wordwrap = true })
        for _, row in ipairs(fl.rows or {}) do
            local r = t:addRow(false, {})
            r[1]:createText(K.ascii(row.ship), { color = TOK.value })
            r[2]:createText(K.ascii(row.who), { color = TOK.npc, wordwrap = true })
        end
    end
    -- UI-07 (#100, audit X9): this realm's commanders' own orders (NPC autonomy), kept off the player's FLEET > ORDER FLOW
    head("ITS COMMANDERS' ORDERS (their own initiative, newest first)")
    local n = 0
    for _, e in ipairs(A._flowAI or {}) do
        if e.own == fac and n < 12 then
            n = n + 1
            local steps = {}
            for _, st in ipairs(e.steps or {}) do steps[#steps + 1] = tostring(st.step or "") .. " - " .. tostring(st.status or "") end
            local r = t:addRow(true, {})
            r[1]:createText(K.ascii(tostring(e.cmdid) .. "  " .. hrs(e.t)), { color = TOK.value })
            r[2]:createText(K.ascii(((e.words ~= "") and ("\"" .. e.words .. "\"  ") or "") .. table.concat(steps, "; ")), { color = TOK.npc, wordwrap = true })
        end
    end
    if n == 0 then
        local r = t:addRow(true, {})
        r[1]:setColSpan(2):createText("No orders of its commanders on record this session.", { color = TOK.dim })
    end
end

-- pure: MD's fleet read -> { summary, rows = { {ship, who} } }. Wire: n=<fight ships>|f=<fleets>|rows=id~name~sector~subs~pilot~skill^...
function A.TruthFleetsParse(param)
    local q = {}
    for k, v in tostring(param or ""):gmatch("([^=|]+)=([^|]*)") do q[k] = v end
    local out = { fac = q.fac, t = now(), rows = {} }
    out.summary = tostring(q.n or "?") .. " operational warships; " .. tostring(q.f or "?") .. " of them lead fleets (largest first):"
    for rec in tostring(q.rows or ""):gmatch("([^%^]+)") do
        local id, nm, sec, subs, pil, sk = rec:match("^([^~]*)~([^~]*)~([^~]*)~([^~]*)~([^~]*)~([^~]*)$")
        if id then
            out.rows[#out.rows + 1] = { ship = nm .. " (" .. id .. ")", who = (pil ~= "" and pil or "no pilot") .. ", skill " .. sk .. " - " .. subs .. " ships under command, in " .. sec }
        end
    end
    return out
end

if RegisterEvent then
    RegisterEvent("AIChat.truth_fleets", function(_, param)
        local r = A.TruthFleetsParse(param)
        if r.fac then A._truthFleets[r.fac] = r end
        log("fleets of " .. tostring(r.fac) .. ": " .. tostring(r.summary) .. " rows=" .. #r.rows)
        if AIC_Hub_Menu and AIC_Hub_Menu.refresh then pcall(AIC_Hub_Menu.refresh) end
    end)
end
if AIC_Hub_Menu then
    AIC_Hub_Menu.extraTabs = AIC_Hub_Menu.extraTabs or {}
    AIC_Hub_Menu.extraTabs.DEBUG = draw
    log("DEBUG tab registered")
end
log("aic_truth_ui.lua loaded")
