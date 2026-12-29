-- aic_health.lua - #876 SYSTEMS HEALTH (Ken 2026-10-26: "lets add a validator into the mod that watches functions and gives health
-- status on things that fail to load").
--
-- Loaded FIRST (ui.xml), so it sees everything after it:
--  * what loaded: every mod file logs "<file> loaded" as its last line, so a file that died part-way never says it. The list of
--    files is ui.xml's own (healthgate keeps the two identical). A file missing at the first game ping is reported.
--  * functions that fail: every event handler the mod registers (the "AIChat." / "aic." events, 125 of them) is wrapped so an
--    error inside it is caught, logged with the event's name and counted, instead of only scrolling past in the engine log.
--  * the mod's own log stream (DebugError is wrapped, [AICHAT]/[AICHTTP] lines only): LLM replies, provider bounces and calls
--    that gave up, quarantined records and restores, faults by area.
--  * live state it can ask for: the backup journal (JournalStatus), the network transport (AIC_HTTP), the game's ping (AIChat.poll).
-- A.HealthReport() is the summary; the DEBUG tab draws it at the top; a file that failed to start, or a Player2 link that keeps
-- failing, is told to the player in game (every loss the mod causes is announced). Nothing here can throw into the game.

local A = rawget(_G, "AI_Influence") or {}
AI_Influence = A

local H = A._health or { loaded = {}, order = {}, handlerErr = {}, faults = {}, llm = { ok = 0, bounce = 0, gaveup = 0, recent = {} },
                         quarantined = {}, restored = 0, lost = 0, transport = nil, polls = 0 }
A._health = H
local function rt() local ok, t = pcall(function() return GetCurRealTime and GetCurRealTime() end); return (ok and tonumber(t)) or 0 end

-- the files ui.xml loads, in its order, with the name a player reads (healthgate keeps this list identical to ui.xml)
A.HEALTH_MODULES = {
    { "aic_health.lua", "systems health" }, { "aic_http.lua", "network link" }, { "aic_cardcodec.lua", "card codec" }, { "aic_uix.lua", "core" }, { "aic_llmread.lua", "reading the model's decisions" }, { "aic_dicepolicy.lua", "conversation dice policy" },
    -- GEMINI #161 Slice 2
    { "aic_constitution.lua", "faction constitutions" },
    -- /GEMINI #161 Slice 2
    -- CLAUDE SPEC-DEVTOOLS-1 (#172): development only - tools/package_release.py strips this line from every release
    -- CLAUDE SPEC-EMERGENCE-1 E1 (#175)
    { "aic_standing.lua", "standing orders" },
    { "aic_build.lua", "the build marker" }, { "aic_memkeep.lua", "memory keeper" }, { "aic_spycraft.lua", "spycraft" }, { "aic_spydecide.lua", "espionage decisions" }, -- CODEX DEC105 registry hook
    { "aic_utf8.lua", "text handling" }, { "aic_memory.lua", "NPC memory" }, { "aic_storeguard.lua", "record guard" },
    { "aic_journal.lua", "backup journal" }, { "aic_phrase.lua", "reading the commander's words" }, { "aic_rank.lua", "ranks and command" },
    { "aic_law_data.lua", "the Code of Service Discipline (its text)" }, { "aic_law.lua", "the Code of Service Discipline" },
    { "aic_law_ui.lua", "the Code reader" }, { "aic_orders.lua", "orders" },
    { "aic_formation.lua", "formations" }, { "aic_reports.lua", "officer reports" }, { "aic_receipt.lua", "order receipts" },
    { "aic_confidence.lua", "confidence" }, { "aic_operations.lua", "operations" }, { "aic_history.lua", "conversation history" },
    { "aic_tracker.lua", "fleet tracker" }, { "aic_seen.lua", "what your ships saw" }, { "aic_world.lua", "house rules (THE WORLD)" }, { "aic_governor.lua", "governors" }, { "aic_gov_data.lua", "governor warrants" }, { "aic_offices.lua", "offices of state" }, { "aic_shipbuild.lua", "governor ship commissions" }, { "aic_plaintext.lua", "plain-text replies" }, -- GEMINI GOV-COMMISSION-1
    { "aic_truthclass.lua", "how NPCs weigh what they are told" },
    { "aic_compiler.lua", "the briefing record" },
    { "aic_providers.lua", "the briefing's parts" },
    { "aic_mode_plans.lua", "a commander's review of his plan" },
    { "aic_mode_news.lua", "the evening news and the vassal reports" },
    { "aic_mode_auto.lua", "an AI commander's own decisions" },
    { "aic_situation.lua", "the situation of each decision" },
    { "aic_replygate.lua", "what a reply may hand over, claim or bill" },
    { "aic_clearance.lua", "security clearances" },
    { "aic_clearreview.lua", "clearance reviews" }, -- CODEX CL3: same registry position as ui.xml.
    -- CODEX DEC80: registered in the same order as ui.xml.
    { "aic_directorate.lua", "Directorate contract" },
    { "aic_directorate_view.lua", "Directorate office and recorded desks" }, -- CODEX DEC80 registration hook
    { "aic_newstravel.lua", "how news travels" },
    { "aic_contracts.lua", "the captain's manual by need" },
    { "aic_recall.lua", "how memories are recalled" },
    { "aic_transitions.lua", "the orders captains can give" },
    { "aic_honours.lua", "honours and awards" }, { "aic_corps.lua", "officer corps" }, { "aic_milreq.lua", "military requests" },
    { "aic_aid.lua", "aid and distress" }, { "aic_ccir.lua", "commander's information requests" },
    { "aic_remotecomm.lua", "remote hail" }, { "aic_confirm.lua", "confirmations" }, { "aic_mandate.lua", "mandates" },
    { "aic_aiespionage.lua", "AI espionage" }, { "aic_ci.lua", "counter-intelligence" }, { "aic_facforce.lua", "faction forces" },
    { "aic_clarify.lua", "clarifications" }, { "aic_warneed.lua", "war needs" }, { "aic_strategy.lua", "faction strategy" }, { "aic_sector_roles.lua", "sector roles" }, { "aic_bluffcall.lua", "calling a council's bluff" },
    { "aic_influence.lua", "influence" }, -- GEMINI SPEC-EMERGENCE-1 E2 (#175)
    { "aic_eventbus.lua", "world event bus" },
    { "aic_claims.lua", "the commander's word between realms" }, { "aic_voice.lua", "every message in its speaker's words" }, { "aic_conditions.lua", "realm conditions" }, { "aic_doctrine.lua", "doctrine" }, { "aic_temper.lua", "temperament and dossiers" },
    { "aic_gossip.lua", "gossip" }, { "aic_rumours.lua", "whisper campaigns" }, { "aic_patronage.lua", "patronage" }, { "aic_peacepay.lua", "peace on payment" }, { "aic_govfit.lua", "governors fit drones" }, { "aic_govseat.lua", "governors seat captains" }, { "aic_civcommission.lua", "civilian commissions" }, { "aic_patchnotes.lua", "release notes" }, { "aic_whatsnew.lua", "what's new" }, { "aic_crewswap.lua", "captain exchange" }, { "aic_intent.lua", "attempt buttons" }, { "aic_storylines.lua", "storylines" }, { "aic_storylines_boardui.lua", "storylines board" }, { "aic_proclaim.lua", "proclamations" }, { "aic_proclaim_card.lua", "the proclamation card" }, { "aic_petitions.lua", "petitions" }, { "aic_exam.lua", "officer exams" }, { "aic_school.lua", "fleet school" }, { "aic_school_course.lua", "school courses" }, { "aic_battle.lua", "battle exam referee" }, { "aic_exam_battle.lua", "battle exam" }, { "aic_school_board.lua", "school board data" }, { "aic_school_boardui.lua", "school board" }, { "aic_raw.lua", "raw view" }, { "aic_moments.lua", "moments" }, { "aic_rivals.lua", "rivals" },
    { "aic_roe.lua", "rules of engagement" }, { "aic_board.lua", "boards of inquiry" }, { "aic_mentor.lua", "mentoring" },
    { "aic_inherit.lua", "succession" }, { "aic_appoint.lua", "appointments" }, { "aic_exercise.lua", "the chain-of-command exercise" }, { "aic_knowledge.lua", "who knows what" },
    -- CODEX SPEC754: registered in the matching ui.xml order.
    { "aic_undertakings.lua", "campaign records" }, { "aic_undertaking_ai.lua", "realm campaigns" },
    { "aic_service.lua", "service records" }, { "aic_treasury.lua", "treasury" }, { "aic_tribute.lua", "tribute" }, { "aic_reward.lua", "contract rewards" },
    { "aic_reinf.lua", "reinforcements" }, { "aic_negotiate.lua", "negotiation" }, { "aic_vet.lua", "veterans" },
    { "aic_battles.lua", "battle records" }, { "aic_track.lua", "battle tracker" }, { "aic_table.lua", "tables" },
    { "aic_negsign.lua", "who signs at the table" },
    { "aic_chan.lua", "comm channel" }, { "aic_hubframe.lua", "hub status bar" }, { "aic_menu.lua", "chat window" }, { "aic_rows_codex.lua", "Codex settings rows" }, { "aic_hub.lua", "AiLive hub" }, { "aic_toplevel.lua", "top-strip tab" }, { "aic_keys.lua", "hotkeys" },
    { "aic_corps_ui.lua", "corps screen" }, { "aic_corps_board.lua", "corps board" }, { "aic_corps_voice.lua", "corps voices" }, { "aic_career.lua", "career paths" }, { "aic_corps_boardui.lua", "corps board screen" }, { "aic_fleet_board.lua", "fleet board" }, { "aic_fleet_boardui.lua", "fleet board screen" }, { "aic_campaigns_board.lua", "campaigns view" }, { "aic_campaigns_boardui.lua", "campaigns view screen" }, { "aic_influence_board.lua", "influence board" }, { "aic_influence_boardui.lua", "influence board screen" }, { "aic_dossier_board.lua", "dossier board" }, { "aic_dossier_boardui.lua", "dossier board screen" }, { "aic_intel_board.lua", "intel board" }, { "aic_intel_boardui.lua", "intel board screen" }, { "aic_government_board.lua", "government board data" }, { "aic_offices_refui.lua", "offices of state reference" }, { "aic_erase.lua", "the memory erase" }, { "aic_government_boardui.lua", "government board" }, { "aic_world_boardui.lua", "the WORLD tab" }, { "aic_setup_ui.lua", "the setup guide" }, { "aic_guide.lua", "getting started" }, { "aic_guide_ui.lua", "getting started screen" }, { "aic_market.lua", "local market" }, { "aic_people_boardui.lua", "the people board" }, { "aic_lossfile.lua", "loss files" }, { "aic_directorate_boardui.lua", "the Directorate board" }, { "aic_power_board.lua", "power board" }, { "aic_power_boardui.lua", "power board screen" }, { "aic_sworn_boardui.lua", "sworn realms screen" }, { "aic_owe_boardui.lua", "what you owe screen" }, { "aic_pressure_boardui.lua", "pressure screen" }, { "aic_trade_boardui.lua", "trade screen" }, { "aic_settings_board.lua", "settings board" }, { "aic_settings_boardui.lua", "settings board screen" }, { "aic_offices_board.lua", "offices board" }, { "aic_offices_boardui.lua", "offices board screen" },{ "aic_doctrine_board.lua", "doctrine board" }, { "aic_doctrine_boardui.lua", "doctrine board screen" }, { "aic_ranks_boardui.lua", "the ranks board" }, { "aic_debug_board.lua", "debug board" }, { "aic_debug_boardui.lua", "debug board screen" }, { "aic_truth_ui.lua", "debug screen" }, { "aic_hudnotices.lua", "flight notices" }, { "aic_callcard.lua", "incoming call card" }, { "aic_hudstrip.lua", "HUD strip" },
    { "aic_comm.lua", "comm channel" }, { "aic_sheet.lua", "agreement sheet" }, { "aic_hire.lua", "hiring" },
    { "aic_ledger.lua", "ledger" }, { "aic_supply.lua", "supply" }, { "aic_addon.lua", "add-on interface" }, { "aic_bulletin.lua", "logbook bulletins" }, { "aic_lossarc.lua", "loss story" }, { "aic_bypass.lua", "orders over a superior's head" }, { "aic_reachout.lua", "people reaching out" }, { "aic_errand.lua", "delivery errands" }, { "aic_ground.lua", "the ground of a conversation" }, { "aic_force.lua", "the whole force of an officer" }, { "aic_cargodrones.lua", "cargo drones for a trade order" }, { "aic_assoc.lua", "associations" },
    { "aic_estates.lua", "estates" }, { "aic_people.lua", "people" }, { "aic_diplo.lua", "diplomacy" }, { "aic_power.lua", "power" },
    { "aic_account.lua", "your account" }, { "aic_upkeep.lua", "fleet service requests" }, { "aic_purse.lua", "protected savings" }, { "aic_upkeep_ui.lua", "requests page" }, { "aic_courier.lua", "couriers" }, { "aic_whereabouts.lua", "whereabouts" }, { "aic_mia.lua", "missing in action" },
    { "aic_search.lua", "search" }, { "aic_reportcomms.lua", "report comms" }, { "aic_envoy.lua", "envoys" }, { "aic_treaty.lua", "the Accords" }, { "aic_treaty_ui.lua", "the Accords screen" }, { "aic_econ.lua", "statecraft" },
    { "aic_loans.lua", "loans" },
    { "aic_sa.lua", "officers under fire" },
    { "aic_personnel.lua", "personnel orders" },
    { "aic_fronts.lua", "war fronts" },
    { "aic_war_ledger.lua", "war ledgers" },
    { "aic_workforce.lua", "workforce migration" },
    { "aic_tradewar.lua", "trade war" },
    { "aic_business.lua", "station managers" }, { "aic_profit.lua", "ship and station earnings" }, { "aic_steward.lua", "the station rounds" },
    { "aic_inspect.lua", "inspections" },
    { "aic_laws.lua", "declared laws" },
    { "aic_traffic.lua", "traffic control" },
    { "aic_encounters.lua", "traffic encounters" },
    { "aic_harms.lua", "grievances" }, { "aic_surrender.lua", "ship surrenders" }, { "aic_carrier.lua", "carrier standoff" }, { "aic_recon_payoff.lua", "recon and diplomatic payoffs" }, { "aic_inbox.lua", "the AiLive inbox" }, { "aic_inbox_boardui.lua", "the inbox screen" }, { "aic_logtabs.lua", "the AiLive logbook tabs" }, { "aic_simple_ui.lua", "the simplified interface" },
    { "aic_budget.lua", "comms traffic meter" },   -- #906 S1 fix (review L11): a label can reach the START CHECK comm - no "budget"
    { "aic_local.lua", "your own model server" },   -- CLAUDE LOCAL-1
    { "aic_layers.lua", "a model per layer" },   -- CLAUDE LAYERS-1
    { "aic_ordersstep.lua", "the orders step" }, { "aic_retrieve.lua", "the briefing chosen by the question" },   -- CLAUDE PROMPT-8K S4/S2
    { "aic_personal.lua", "talking with your officers as people" },   -- CLAUDE PERSONAL-1
    { "aic_autobio.lua", "characters' life stories" },   -- CLAUDE AUTOBIO-1/2
    { "aic_diagnose.lua", "what is probably wrong" },   -- CLAUDE HEALTH-DIAG-1
    { "aic_press_data.lua", "the news desk" }, { "aic_press_ui.lua", "the newspaper" },   -- #901 S1
    { "aic_order_priority.lua", "order priority" }, -- CODEX native chronology projection
    { "aic_officer_calls.lua", "officer call transport" }, -- CODEX F7
    { "aic_safepass.lua", "safe-passage pacts" }, -- GEMINI SPEC-SAFE-PASSAGE-PACTS-1 S0 (#192)
    { "aic_blueprint.lua", "industrial espionage" }, -- GEMINI SPEC-BLUEPRINT-THEFT-1 S1
-- GEMINI SPEC-SABOTAGE-1 S0
    { "aic_coalition.lua", "coalitions" }, -- GEMINI SPEC-COALITION-1 S0 (#173)
    { "aic_coalition_wave.lua", "coalition wave machine" }, -- GEMINI SPEC-COALITION-1 S1+S2 (#173)
    { "aic_artofwar.lua", "five-factor war assessment" }, -- GEMINI SPEC-ARTOFWAR-1 S2 (#174)
    { "aic_verbs.lua", "shared verb registry" }, -- GEMINI SPEC-EMERGENCE-1 E3 (#175)
    { "aic_emergence.lua", "living world decisions" }, -- GEMINI SPEC-EMERGENCE-1 E4 (#175)
    { "aic_opord_ops.lua", "multi-step faction operations" }, -- GEMINI SPEC-EMERGENCE-1 E5 (#175/#6)
    { "aic_escort.lua", "convoy escort charters" }, -- GEMINI SPEC-ESCORT-CHARTER-1 S0 (#191)
    { "aic_emergence_voice.lua", "hearing of AI actors' acts" }, -- CLAUDE #214 slice A
    { "aic_p2.lua", "Player2 API transport helpers" }, -- GEMINI SPEC-P2-API-2
    { "aic_telemetry.lua", "error reports (opt-in)" },   -- CLAUDE SPEC-TELEMETRY-1 (#184)
    { "aic_promise.lua", "officer promise check" },   -- CLAUDE PROMISE-1 (#202)
    { "aic_jev.lua", "Jev decision checks" },   -- CLAUDE SPEC-JEV-1 (#202)
    { "aic_txlog.lua", "transaction log details" },   -- GEMINI SPEC-TXLOG-1 (#196)
    { "aic_survey.lua", "survey and derelict leads" },   -- GEMINI SPEC-SURVEY-BROKER-1 (#193)
    { "aic_shipmates.lua", "shipmates" },   -- CLAUDE COMPANION-1 SPEC-SHIPMATES-1 (#261)
    { "aic_deeds.lua", "deeds" },   -- CLAUDE COMPANION-1 SPEC-BOND-DEEDS-1 (#263)
    { "aic_bondcore.lua", "bondcore" },   -- CLAUDE MEMORY-KEEP-1 (#271)
    { "aic_memwords.lua", "memwords" },
    { "aic_companion.lua", "companion" },   -- CLAUDE COMPANION-1 SPEC-COMPANION-SHAPE-1 (#265)   -- CLAUDE MEMORY-QUALITY-1 (#272)
    { "aic_dutylog.lua", "duty log" },   -- CLAUDE MEMORY-QUALITY-1 (#272) slice 3
    { "aic_past.lua", "their story" },   -- CLAUDE COMPANION-SHAPE-1 (#265) slice 2a
    { "aic_romance.lua", "romance" },   -- CLAUDE SPEC-ROMANCE-1 (#274)
    { "aic_private.lua", "private conversation" }, { "aic_private_ui.lua", "private conversation screen" },   -- CLAUDE SPEC-PRIVATE-1 (#274)
    { "aic_tune_codex.lua", "Codex settings bindings" }, { "aic_tune.lua", "settings" }, { "aic_perf.lua", "performance" },
}

-- ---------------------------------------------------------------- the log stream
local FAULT = { "CALLBACK ERROR", "attempt to ", "stack traceback", "crashed", "FAILED" }

-- pure: read one log line into the health state
function A.HealthObserve(S, m, now)
    m = tostring(m or "")
    if not (m:find("[AICHAT]", 1, true) or m:find("[AICHTTP]", 1, true)) then return end
    local tag = m:match("%[AICHAT%]%[([%w_]+)%]") or (m:find("[AICHTTP]", 1, true) and "HTTP") or "?"
    if tag == "HEALTH" then return end
    local f = m:match("(aic_[%w_]+%.lua) loaded")
    if f and not S.loaded[f] then S.loaded[f] = now or 0; S.order[#S.order + 1] = f end
    if m:find("AIC-HTTP libs loaded", 1, true) then S.transport = "ok"
    elseif tag == "HTTP" and (m:find("FAILED", 1, true) or m:find("unavailable", 1, true) or m:find("cannot", 1, true)) then
        S.transport = S.transport or ("failed: " .. m:sub(1, 160))
    end
    local L = S.llm
    local function push(v) L.recent[#L.recent + 1] = v; while #L.recent > 20 do table.remove(L.recent, 1) end end
    -- #906 S1 fix (review E4, SPEC-906 2.8): the SERVICE saying no (402 out of credit, 429 wait) is not a failing link - the player
    -- has the relay line for it, and a second comm saying "your link is failing" contradicted it. Its lines are neither a bounce,
    -- a dead call nor a reported failure.
    local svcNo = m:find("[COMMS RELAY]", 1, true) or m:find("SendDirect HTTP 402", 1, true) or m:find("SendDirect HTTP 429", 1, true)
        or m:find("why=402", 1, true) or m:find("why=429", 1, true) or m:find("HTTP Status 402", 1, true) or m:find("HTTP Status 429", 1, true)
        or m:find("(HTTP 402)", 1, true) or m:find("(HTTP 429)", 1, true)
    -- CLAUDE HEALTH-DIAG-1 (Nexus report 2026-11-17: 33 HTTP 500s, 0 replies, and the row said "OK"): the codes the service
    -- answered with are kept for the diagnosis (aic_diagnose.lua), and how the last calls finally failed
    local hcode = m:match("SendDirect HTTP (%d%d%d)")
    if hcode then L.codes = L.codes or {}; L.codes[hcode] = (L.codes[hcode] or 0) + 1; L.lastCode = hcode end
    local fwhy = m:match("SendDirect FAILED cat=%S+ why=(%S+)")
    if fwhy then L.fails = L.fails or {}; L.fails[fwhy] = (L.fails[fwhy] or 0) + 1; L.lastFailWhy = fwhy end
    -- END CLAUDE HEALTH-DIAG-1
    if svcNo then
        -- counted nowhere: aic_budget.lua's own lines (AIC LLM SERVICE 402/429) say what the service did
    elseif m:find("SendDirect <= ", 1, true) then L.ok = L.ok + 1; push("ok"); L.lastOk = now
    elseif m:find("SendDirect HTTP ", 1, true) then
        L.bounce = L.bounce + 1
        L.lastWhy = m:match("UPSTREAM: (.*)$") or m:match("%]: (.*)$") or m:match("SendDirect HTTP (.*)$")
    -- #906 S1 (SPEC-906 E6/B6): a refused call ("background queue full", "held: ...") is not a dead call - the service was never
    -- asked - so it never counts toward "the link is failing"
    elseif m:find("SendDirect FAILED", 1, true) and fwhy == "empty" then
        -- CLAUDE 766 LINK-EMPTY-1 (live 765: two empty plan replies + one timeout told the player "your link is failing" while
        -- the heartbeat answered 200 and the next calls replied): the service answered, the model just said nothing - the link
        -- works, so an empty reply is tallied (L.empty) but never counts toward "the last three calls got no answer"
        L.empty = (L.empty or 0) + 1; push("empty"); L.lastFail = now; L.sdFailAt = now
    elseif m:find("SendDirect FAILED", 1, true) then   -- CLAUDE HEALTH-DIAG-1: a call that failed after its retries gave up
        L.gaveup = L.gaveup + 1; push("fail"); L.lastFail = now; L.sdFailAt = now
    elseif m:find("direct chat FAILED", 1, true) or m:find("(no reply)", 1, true) then
        -- the conversation's own line right after its SendDirect FAILED is the same call (counted once)
        if not (L.sdFailAt and now and now - L.sdFailAt <= 3) then L.gaveup = L.gaveup + 1; push("fail") end
        L.lastFail = now
    end
    local q = m:match("card QUARANTINED token=([^%s]+)")
    if q then S.quarantined[#S.quarantined + 1] = q end
    if m:find("RESTORED ", 1, true) and tag == "JOURNAL" then S.restored = S.restored + 1 end
    if m:find("RESTORE none", 1, true) or m:find("RESTORE failed", 1, true) then S.lost = S.lost + 1 end
    -- a file's own "loaded" line is not a failure, even when it quotes a probe it expected to fail (live: aic_perf's FFI clock
    -- probe, "attempt to call field 'load'", kept the row on CHECK forever - alarm fatigue)
    for _, k in ipairs((f or svcNo) and {} or FAULT) do
        if m:find(k, 1, true) then
            local e = S.faults[tag] or { n = 0 }
            e.n, e.last, e.t = e.n + 1, m:sub(1, 200), now
            S.faults[tag] = e
            break
        end
    end
end

-- ---------------------------------------------------------------- watching the mod's event handlers
local function isMod(name) name = tostring(name or ""); return name:sub(1, 7) == "AIChat." or name:sub(1, 4) == "aic." end

-- GEMINI #59 PERF-7: per-handler event & SetScript attribution (zero clock work when A.PERF.on is false)
local function perfCallerMod(S, fn)
    if type(debug) == "table" and type(debug.getinfo) == "function" and type(fn) == "function" then
        local ok, info = pcall(debug.getinfo, fn, "S")
        local src = ok and info and info.source or ""
        if type(src) == "string" and src ~= "" and src:sub(1, 1) ~= "[" then
            local base = src:match("([^/\\]+)%.lua$")
            if base and base ~= "" then return base end
        end
    end
    local loaded = S and S.loaded
    local mods = A.HEALTH_MODULES
    if type(loaded) == "table" and type(mods) == "table" and next(loaded) ~= nil then
        local lastIdx = 0
        for i = 1, #mods do
            if loaded[mods[i][1]] then lastIdx = i end
        end
        if lastIdx > 0 and lastIdx < #mods then
            return tostring(mods[lastIdx + 1][1]):gsub("%.lua$", "")
        end
    end
    return nil
end

local function perfUniqueTag(S, baseTag)
    S._perfSeq = S._perfSeq or {}
    local n = (S._perfSeq[baseTag] or 0) + 1
    S._perfSeq[baseTag] = n
    return (n == 1) and baseTag or (baseTag .. "#" .. tostring(n))
end

local function perfEventTag(S, name, fn)
    local s = tostring(name or "event")
    local mod = perfCallerMod(S, fn)
    local tag
    if s == "AIChat.poll" then
        tag = "poll:" .. (mod or "handler")
    elseif s == "aic.http.update" then
        tag = "http:" .. (mod or "handler")
    else
        tag = "ev:" .. s .. (mod and ("@" .. mod) or "")
    end
    return perfUniqueTag(S, tag)
end
-- /GEMINI #59 PERF-7

-- pure-ish: wrap one handler so an error is caught, counted under its event and logged (never rethrown into the engine)
function A.HealthGuard(S, name, fn, logf)
    if type(fn) ~= "function" then return fn end
    local tickTag = perfEventTag(S, name, fn)
    return function(...)
        -- 907 PERF-EVENTS + GEMINI #59 PERF-7: off, one lookup (zero clock calls)
        local pf = A.PERF
        local on = pf and pf.on
        local legacyTiming = pf and pf.on and pf.luaTiming ~= false
        local t0, isRoot, usedTick
        if on then
            if A.PerfTickBegin then
                t0, isRoot = A.PerfTickBegin()
                usedTick = true
            elseif legacyTiming and A.PerfClock then
                t0 = A.PerfClock()
            end
        end
        local ok, err = pcall(fn, ...)
        if t0 then
            if usedTick and A.PerfTickEnd then
                local okMs, ms = pcall(A.PerfTickEnd, tickTag, t0, isRoot)
                if okMs and legacyTiming and A.PerfRecord then
                    pcall(A.PerfRecord, "ev:" .. tostring(name), ms)
                end
            elseif A.PerfClock and A.PerfRecord then
                pcall(A.PerfRecord, "ev:" .. tostring(name), (A.PerfClock() - t0) * 1000)
            end
        end
        if not ok then
            local e = S.handlerErr[name] or { n = 0 }
            e.n, e.last, e.t = e.n + 1, tostring(err):sub(1, 240), rt()
            S.handlerErr[name] = e
            if logf then logf("handler error in " .. tostring(name) .. " (" .. e.n .. "x): " .. tostring(err)) end
        end
    end
end

local function log(m) if H.origDebug then pcall(H.origDebug, "[AICHAT][HEALTH] " .. tostring(m)) elseif DebugError then DebugError("[AICHAT][HEALTH] " .. tostring(m)) end end

if not H.installed then
    H.installed = true
    if type(DebugError) == "function" then
        H.origDebug = DebugError
        DebugError = function(m, ...)
            H.lineN = (H.lineN or 0) + 1   -- #902 R3: a wrapped tick that wrote no line ran quiet
            pcall(A.HealthObserve, H, m, rt())
            return H.origDebug(m, ...)
        end
    end
    if type(RegisterEvent) == "function" then
        H.origRegister = RegisterEvent
        RegisterEvent = function(name, fn, ...)
            if isMod(name) and type(fn) == "function" and name ~= "AIChat.health_note" then   -- 854: the watcher's own note is not watched
                H.guarded = (H.guarded or 0) + 1
                fn = A.HealthGuard(H, name, fn, log)
            end
            return H.origRegister(name, fn, ...)
        end
    end
end

-- the conversation service the player chose (SETTINGS > OTHER > Conversation service), by name - the link is not always Player2
local SERVICE_NAME = { player2 = "Player2", ollama = "Ollama", koboldcpp = "KoboldCpp", custom = "your own server", openrouter = "OpenRouter", deepseek = "DeepSeek" }
function A.ServiceName()
    local ok, be = pcall(function() return A.ActiveBackend and A.ActiveBackend() end)
    local p = (ok and type(be) == "table" and be.provider) or A.backendProvider or "player2"
    return SERVICE_NAME[tostring(p)] or "Player2"
end

-- ---------------------------------------------------------------- the summary
-- pure: one row per system: { key, name, st = "ok" | "check" | "down", detail }
function A.HealthReport(S, mods, journal, now, httpPresent)
    S = S or H
    mods = mods or A.HEALTH_MODULES
    now = tonumber(now) or rt()
    local rows = {}
    -- files
    local missing = {}
    for _, m in ipairs(mods) do if not S.loaded[m[1]] then missing[#missing + 1] = m end end
    if S.firstPoll then
        local names = {}
        for _, m in ipairs(missing) do names[#names + 1] = m[2] .. " (" .. m[1] .. ")" end
        rows[#rows + 1] = { key = "modules", name = "Systems started", st = (#missing == 0) and "ok" or "down",
            detail = (#missing == 0) and ("all " .. #mods .. " started") or (#missing .. " of " .. #mods .. " failed to start: " .. table.concat(names, ", ")) }
    else
        rows[#rows + 1] = { key = "modules", name = "Systems started", st = "check", detail = "waiting for the game to finish loading" }
    end
    -- handlers
    local hn, worst, wn = 0, nil, 0
    for ev, e in pairs(S.handlerErr) do hn = hn + 1; if e.n > wn then worst, wn = ev, e.n end end
    rows[#rows + 1] = { key = "handlers", name = "Event handlers", st = (hn == 0) and "ok" or "down",
        detail = (hn == 0) and ((S.guarded or 0) .. " watched, none has failed")
            or (hn .. " failing - worst: " .. tostring(worst) .. " (" .. wn .. "x): " .. tostring(S.handlerErr[worst].last)) }
    -- network transport
    local tst = (S.transport == "ok" and httpPresent ~= false) and "ok" or (S.transport and "down") or "check"
    rows[#rows + 1] = { key = "transport", name = "Network link", st = tst,
        detail = (tst == "ok") and "LuaSocket loaded" or tostring(S.transport or "not reported yet") }
    -- SPEC-854 the card codec and the hotkeys (when their files are loaded)
    if A.CodecStatus then
        local c = A.CodecStatus()
        rows[#rows + 1] = { key = "codec", name = "Card codec", st = (c.on and c.shadowBad == 0) and "ok" or "check",
            detail = c.on and ("native - " .. c.encN .. " written, " .. c.decN .. " read; " .. (c.encF + c.decF) .. " took the safe route; "
                    .. c.shadowOk .. " of the first " .. c.shadowN .. " double-checked, all equal")
                or ("safe route only (rxi) - " .. tostring(c.why)) }
    end
    if A.KeysStatus then
        local k = A.KeysStatus()
        local parts = {}
        for _, d in ipairs(A.KEYS or {}) do parts[#parts + 1] = d.id .. " " .. tostring(k.binds and k.binds[d.id] and k.binds[d.id].text or "-") end
        rows[#rows + 1] = { key = "keys", name = "Hotkeys", st = k.on and "ok" or "down",
            detail = k.on and table.concat(parts, ", ") or ("not available - " .. tostring(k.why)) }
    end
    -- LLM
    local L = S.llm
    local tail3 = #L.recent >= 3 and L.recent[#L.recent] == "fail" and L.recent[#L.recent - 1] == "fail" and L.recent[#L.recent - 2] == "fail"
    local recentFail = false
    for i = math.max(1, #L.recent - 9), #L.recent do if L.recent[i] == "fail" then recentFail = true end end
    local lst = tail3 and "down" or (recentFail and "check") or "ok"
    if L.ok == 0 and (L.gaveup + L.bounce) >= 3 then lst = "down" end   -- CLAUDE HEALTH-DIAG-1: no reply at all is never OK
    local tot = L.ok + L.gaveup
    local svc = A.ServiceName()
    local p2Extra = (A.P2HealthDetail and A.P2HealthDetail()) or nil
    rows[#rows + 1] = { key = "llm", name = svc .. " link", st = (tot == 0 and L.bounce == 0) and "check" or lst,
        detail = ((tot == 0 and L.bounce == 0) and "no call made yet"
            or (L.ok .. " replies, " .. L.gaveup .. " gave up, " .. L.bounce .. " bounced by " .. svc .. " and retried"
                .. (L.lastWhy and ("; last bounce: " .. tostring(L.lastWhy):sub(1, 90)) or "")))
            .. (p2Extra and (" [" .. p2Extra .. "]") or "") }
    -- journal
    local jst, jd = "check", "not reported"
    if type(journal) == "table" then
        -- Codex GH #70: readable journals can still have paused writes or deferred compaction.
        if journal.writeBlocked then jst, jd = "down", tostring(journal.writeBlocked)
        elseif journal.appendWarning then jst, jd = "check", tostring(journal.appendWarning)
        elseif journal.compactWarning then jst, jd = "check", tostring(journal.compactWarning)
        elseif journal.on then jst, jd = "ok", "writing to " .. tostring(journal.path or "?")
        elseif journal.why == "not started" then jst, jd = "check", "waiting for the game"
        else jst, jd = "down", "off: " .. tostring(journal.why) end
    end
    rows[#rows + 1] = { key = "journal", name = "Backup journal", st = jst, detail = jd }
    -- records
    local nq = #S.quarantined
    rows[#rows + 1] = { key = "records", name = "Saved records", st = (nq == 0) and "ok" or ((S.lost > 0) and "down" or "check"),
        detail = (nq == 0) and "none came back damaged"
            or (nq .. " came back damaged (" .. table.concat(S.quarantined, ", "):sub(1, 120) .. "); " .. S.restored .. " restored, " .. S.lost .. " lost") }
    -- game link
    rows[#rows + 1] = { key = "game", name = "Game link", st = S.lastPoll and "ok" or "check",
        detail = S.lastPoll and (S.polls .. " pings, last " .. math.max(0, math.floor(now - S.lastPoll)) .. " s ago") or "no ping from the game yet" }
    -- faults by area (log lines that report a failure)
    local fl = {}
    for tag, e in pairs(S.faults) do fl[#fl + 1] = { tag = tag, n = e.n, last = e.last } end
    table.sort(fl, function(a, b) return a.n > b.n end)
    local parts = {}
    for i = 1, math.min(4, #fl) do parts[#parts + 1] = fl[i].tag .. " " .. fl[i].n end
    rows[#rows + 1] = { key = "faults", name = "Reported failures", st = (#fl == 0) and "ok" or "check",
        detail = (#fl == 0) and "none this session" or (table.concat(parts, ", ") .. (fl[1] and ("; latest: " .. tostring(fl[1].last):sub(1, 120)) or "")) }
    return rows, missing
end

-- ---------------------------------------------------------------- telling the player
-- pure: the in-game message for files that failed to start (nil when all started)
function A.HealthStartMessage(missing)
    if type(missing) ~= "table" or #missing == 0 then return nil end
    local names = {}
    for i = 1, math.min(6, #missing) do names[#names + 1] = missing[i][2] end
    local more = (#missing > 6) and (" and " .. (#missing - 6) .. " more") or ""
    return "SYSTEMS CHECK", "AiLive: " .. #missing .. " system" .. (#missing == 1 and "" or "s") .. " failed to start - "
        .. table.concat(names, ", ") .. more .. ". Those parts will not work until it is fixed; details under AiLive > DEBUG."
end

-- SETTINGS (aic_tune.lua): systems check messages - 0 OFF (the DEBUG tab still shows everything), 1 FAILURES ONLY (as built)
A.HEALTH_TELL = 1
local function tell(title, body, prio)
    if (tonumber(A.HEALTH_TELL) or 1) <= 0 then log("(not told - systems check messages are OFF) " .. tostring(title)) return end
    if AddUITriggeredEvent then
        pcall(AddUITriggeredEvent, "ai_influence", "comms_incoming", { title = title, body = body, sender = "Fleet Engineering", priority = prio or "high" })
    end
end

function A.HealthTick()
    local now = rt()
    H.polls = H.polls + 1
    H.lastPoll = now
    if not H.firstPoll then H.firstPoll = now end
    -- the start check, once per UI session, a few seconds after the first ping (every file has run by then)
    if not H.startChecked and now - H.firstPoll >= 5 then
        H.startChecked = true
        local _, missing = A.HealthReport(H, A.HEALTH_MODULES, A.JournalStatus and A.JournalStatus() or nil, now, rawget(_G, "AIC_HTTP") ~= nil)
        local title, body = A.HealthStartMessage(missing)
        if title then tell(title, body, "high"); log("START CHECK: " .. #missing .. " file(s) did not start") else log("START CHECK: all " .. #A.HEALTH_MODULES .. " files started") end
    end
    -- the Player2 link: three calls in a row gave up -> say so, at most every 10 minutes
    local r = H.llm.recent
    if #r >= 3 and r[#r] == "fail" and r[#r - 1] == "fail" and r[#r - 2] == "fail" and (not H.llmToldAt or now - H.llmToldAt >= 600)
        and (not H.llmToldN or H.llm.gaveup > H.llmToldN) then
        H.llmToldAt, H.llmToldN = now, H.llm.gaveup
        tell("COMMS RELAY", "Your link to the " .. A.ServiceName() .. " service is failing - the last three calls got no answer. Officers cannot reply until it recovers.", "high")
        log("LLM DOWN told to the player (" .. H.llm.gaveup .. " gave up)")
    end
    pcall(A.HealthSwitchesTick, now)   -- #902 R3
    if rawget(A, "TelemetryTick") then pcall(A.TelemetryTick, now) end   -- SPEC-TELEMETRY-1 (#184): opt-in error reports, OFF by default
end

-- the DEBUG tab's SYSTEMS HEALTH page (aic_truth_ui.lua draws these rows): { label, "OK - detail", st }
local WORD = { ok = "OK", check = "CHECK", down = "DOWN" }
function A.HealthRows()
    local rows = A.HealthReport(H, A.HEALTH_MODULES, A.JournalStatus and A.JournalStatus() or nil, rt(), rawget(_G, "AIC_HTTP") ~= nil)
    local out = {}
    for _, r in ipairs(rows) do out[#out + 1] = { r.name, (WORD[r.st] or r.st) .. " - " .. tostring(r.detail), r.st } end
    return out
end

-- ---------------------------------------------------------------- #902 R3 switches and silent ticks, in the log
-- The 2026-10-27 health assessment: "switched OFF" and "nothing happened" read the same in the log. The live values of vet,
-- fronts and range were never logged, and at least ten ticks say nothing when they find nothing to do, so "idle" looked
-- exactly like "dead" (the house failure mode). Now:
--  * AIC SWITCHES at load: every system switch's LIVE value, once the saved settings are back (20 s after the first game
--    ping), and AIC SWITCHES changed: <switch> <old> -> <new> whenever one changes, by any path (a SETTINGS row, a typed
--    command, MD). "unset" means no value was ever pushed - itself a finding.
--  * AIC HEALTH <domain>: once a game hour, how often each silent tick ran and what it found (zeros included: a tick that
--    never ran says "0 runs"), and that domain's switches.
-- A Lua tick is counted by a thin wrapper (runs; "quiet" when it wrote no log line, "logged" when it did, "error" when it
-- threw - the error is passed on unchanged); a tick may name its own outcome with A.HealthNote, and an MD tick sends one
-- (AIChat.health_note "d=<domain>|t=<tick>|o=<outcome>").
local ONOFF = { [0] = "OFF", [1] = "ON" }
A.HEALTH_SWITCHES = {
    { "vet", "military", function() return A.VET_ENABLED end },
    { "fronts", "military", function() return A.FRONTS_ON ~= false end },           -- its readers: "== false" is OFF, nil is ON
    -- #84 fighters in the fronts' watch (MD frontS, pushed with AIChat.tune_md)
    { "frontfighters", "military", function() if type(A.MD_TUNE) == "table" then return A.MD_TUNE.frontS end end, ONOFF },
    { "selfdef", "military", function() return A.SELFDEF_MODE end, { [0] = "OFF", [1] = "RETURN-FIRE", [2] = "ENGAGE" } },
    { "sa", "military", function() if type(A.SA_CFG) == "table" then return A.SA_CFG.on end end },
    { "range", "military", function() return A.RANGE_MODE end, { [0] = "OFF", [1] = "ON", [2] = "SATELLITE" } },
    { "distress", "military", function() if type(A.MD_TUNE) == "table" then return A.MD_TUNE.aid end end, ONOFF },
    { "councils", "political", function() if type(A.STRAT_CFG) == "table" then return A.STRAT_CFG.enabled end end },
    -- batch 440: "Leaders reinforce the front" (OFF by default) - liveness read its never-offered move as firing-not-landing
    { "reinforce", "military", function() if type(A.STRAT_CFG) == "table" then return A.STRAT_CFG.reinforce end end },
    { "talks", "political", function() return A.DIPLO_TALKS ~= false end },         -- its readers: "== false" is OFF
    { "esp", "political", function() return A.ESPIONAGE_ENABLED end },
    { "politics", "political", function() if type(A.MD_TUNE) == "table" then return A.MD_TUNE.pol end end, ONOFF },
    { "events", "political", function() return A.DYN_EVERY end, { [0] = "OFF", [36] = "RARE", [18] = "NORMAL" } },
    { "treas", "economic", function() return A.TREASURY_ENABLED end },
    { "contracts", "economic", function() return A.CONTRACT_POSTS end, { [0] = "OFF", [1] = "CRISES", [2] = "ALL" } },
    { "plague", "social", function() return A.PLAGUE_ENABLED end },
    { "dnd", "social", function() return A.DND_ENABLED end },
    { "obits", "social", function() return A.OBITS_ENABLED end },
    { "tests", "other", function() return A.DEV_COMMANDS ~= false end },             -- nil is ON (aic_tune nilOn)
}
-- the silent ticks, by domain, in the order the line names them (a Lua tick is wrapped by its name in AI_Influence)
-- every = how often it runs, in game seconds (476, Ken: 'it's on but hasn't run, then that's a fault'): a system that has not run is
-- NOT DUE YET inside its schedule after a reload, OVERDUE (a fault) past it. "gov" = SETTINGS 'Governor reviews every' (minutes).
A.HEALTH_TICKS = {
    { "Plan_review", "military", every = 60 },                                   -- md Plan_review: a 60 s self-resetting delay
    { "IntelDigest", "political", lua = "IntelDigest", every = "intel" },        -- CODEX DEAD-WORLD K: saved hourly clock
    { "Gov_review", "economic", every = "gov" }, { "Trade_tick", "economic", every = "trade" },   -- Gov_review: e_govEvery min; Trade_tick: checkinterval 30min (CLAUDE 767: only while Allied trade councils is ON)
    { "SupplyTick", "economic", lua = "SupplyTick", every = 5 }, { "RewardTick", "economic", lua = "RewardTick", every = 5 },
    { "career", "social", lua = "CareerTick", every = 600 },                      -- the corps roster pass (AIChat.corps_officers, 10 min)
    { "clearance", "military", lua = "ClearanceTick", every = 600 },   -- CL2 screenings settled on the roster pass
}
-- an expected system's schedule in game seconds, or nil when unknown
function A.HealthEvery(e)
    local v = type(e) == "table" and e.every or nil
    if v == "intel" then -- CODEX DEAD-WORLD K
        return A.ESPIONAGE_ENABLED and #(A._intelMirror or {}) > 0 and 3600 or nil
    end
    if v == "gov" then
        local m = A.TuneGet and tonumber(A.TuneGet("e_govEvery")) or nil
        return (m or 5) * 60
    end
    -- CLAUDE 767 TRADE-DUE-1 (GH #106 repro): Allied trade councils OFF means the trade tick is not expected - never OVERDUE
    if v == "trade" then
        return (not A.TuneGet or A.TuneGet("e_tradeCouncil") ~= false) and 1800 or nil
    end
    return tonumber(v)
end
A.HEALTH_DOMAINS = { "military", "political", "economic", "social", "other" }

-- pure: one switch's value as the log writes it
function A.HealthSwitchText(v, names)
    if v == nil then return "unset" end
    if type(v) == "boolean" then return v and "ON" or "OFF" end
    local n = tonumber(v)
    if n and names and names[n] then return names[n] end
    return tostring(v)
end
-- pure: { name -> text } and the "a=b c=d" line, for every switch (or one domain's)
function A.HealthSwitchValues(defs, domain)
    local vals, parts = {}, {}
    for _, d in ipairs(defs or A.HEALTH_SWITCHES) do
        if not domain or d[2] == domain then
            local ok, v = pcall(d[3])
            local t = ok and A.HealthSwitchText(v, d[4]) or "?"
            vals[d[1]] = t
            parts[#parts + 1] = d[1] .. "=" .. t
        end
    end
    return vals, table.concat(parts, " ")
end
-- pure: what changed between two value maps, as "name old -> new" (in the defs' order)
function A.HealthSwitchDiff(old, new, defs)
    local out = {}
    for _, d in ipairs(defs or A.HEALTH_SWITCHES) do
        local a, b = old and old[d[1]], new and new[d[1]]
        if a ~= b then out[#out + 1] = d[1] .. " " .. tostring(a) .. " -> " .. tostring(b) end
    end
    return out
end

-- count one run of a tick and what it found
function A.HealthNote(domain, tick, outcome)
    H.ticks = H.ticks or {}
    local t = H.ticks[tick] or { d = domain, runs = 0, out = {} }
    t.d = t.d or domain
    t.runs = t.runs + 1
    local o = tostring(outcome or "ran")
    t.out[o] = (t.out[o] or 0) + 1
    H.ticks[tick] = t
    H.noteN = (H.noteN or 0) + 1
end
-- pure: the hourly lines, one per domain: every expected tick (0 runs included), its outcomes most-frequent first, then the
-- domain's switches
function A.HealthLines(ticks, expect, switchLine, domains)
    ticks = ticks or {}
    local lines = {}
    for _, dom in ipairs(domains or A.HEALTH_DOMAINS) do
        local parts, seen = {}, {}
        local function one(name)
            local t = ticks[name]
            if not t then parts[#parts + 1] = name .. " 0 runs"; return end
            local outs = {}
            for k, n in pairs(t.out or {}) do outs[#outs + 1] = { k = k, n = n } end
            table.sort(outs, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.k < b.k end)
            local ws = {}
            for _, o in ipairs(outs) do ws[#ws + 1] = o.k .. " " .. o.n end
            parts[#parts + 1] = name .. " " .. t.runs .. " run" .. (t.runs == 1 and "" or "s") .. (#ws > 0 and (" (" .. table.concat(ws, ", ") .. ")") or "")
        end
        for _, e in ipairs(expect or A.HEALTH_TICKS) do
            if e[2] == dom then seen[e[1]] = true; one(e[1]) end
        end
        local extra = {}
        for name, t in pairs(ticks) do if t.d == dom and not seen[name] then extra[#extra + 1] = name end end
        table.sort(extra)
        for _, name in ipairs(extra) do one(name) end
        local sw = switchLine and switchLine(dom) or ""
        if #parts > 0 or sw ~= "" then
            lines[#lines + 1] = "AIC HEALTH " .. dom .. ": " .. (#parts > 0 and table.concat(parts, " | ") or "no silent tick")
                .. (sw ~= "" and (" | switches " .. sw) or "")
        end
    end
    return lines
end

-- the Lua ticks, wrapped once every file has run (the first game ping): a run is counted, its outcome is its own note or
-- whether it wrote a log line; an error is counted and passed on unchanged
local function pack(...) return { n = select("#", ...), ... } end
local unpk = rawget(_G, "unpack") or table.unpack   -- LuaJIT (the game) has unpack; a Lua 5.4 test host has table.unpack
local function wrapTicks()
    if H.ticksWrapped then return end
    H.ticksWrapped = true
    for _, e in ipairs(A.HEALTH_TICKS) do
        local fname, label, dom = e.lua, e[1], e[2]
        local orig = fname and A[fname]
        if type(orig) == "function" then
            A[fname] = function(...)
                local l0, n0 = H.lineN or 0, H.noteN or 0
                local res = pack(pcall(orig, ...))
                if (H.noteN or 0) == n0 then
                    A.HealthNote(dom, label, (not res[1]) and "error" or (((H.lineN or 0) > l0) and "logged" or "quiet"))
                end
                if not res[1] then error(res[2], 0) end
                return unpk(res, 2, res.n)
            end
        end
    end
end
local function gameNow()
    local ok, s = pcall(function() return A.GameSeconds and A.GameSeconds() end)
    s = ok and tonumber(s) or 0
    return (s and s > 0) and s or rt()
end
-- 476: game seconds since this UI session began (the reload), or nil before the first poll
function A.HealthElapsed()
    if not H.firstGame then return nil end
    return math.max(0, gameNow() - H.firstGame)
end
-- once a second from HealthTick: the switches at load and on change; the hourly HEALTH lines
function A.HealthSwitchesTick(now)
    wrapTicks()
    if not H.firstPoll then return end
    if not H.firstGame then H.firstGame = gameNow() end   -- 476: the clock 'not due yet' is read against
    if not H.switchesAt then
        if now - H.firstPoll < 20 then return end
        local vals, line = A.HealthSwitchValues()
        H.switchesAt, H.switches = now, vals
        log("AIC SWITCHES at load: " .. line)
    else
        local vals, line = A.HealthSwitchValues()
        local ch = A.HealthSwitchDiff(H.switches, vals)
        if #ch > 0 then
            H.switches = vals
            log("AIC SWITCHES changed: " .. table.concat(ch, ", ") .. " (now: " .. line .. ")")
        end
    end
    local g = gameNow()
    H.hourFrom = H.hourFrom or g
    if g < H.hourFrom then H.hourFrom = g end   -- a load of an earlier save: the hour starts again
    if g - H.hourFrom >= 3600 then
        for _, l in ipairs(A.HealthLines(H.ticks, A.HEALTH_TICKS, function(dom) return select(2, A.HealthSwitchValues(nil, dom)) end)) do log(l) end
        H.ticks, H.hourFrom = {}, g
    end
end

if H.origRegister then
    H.origRegister("AIChat.poll", function() pcall(A.HealthTick) end)   -- its own handler stays unwrapped: it must not count itself
    -- #902 R3 an MD tick's run and what it found: "d=<domain>|t=<tick>|o=<outcome>"
    -- 854 (Forge 0.0.96 md_lua.missing_register): registered by name through RegisterEvent so the MD -> Lua link is visible to the
    -- Forge; the wrapper above passes this one name through unguarded, as origRegister did
    RegisterEvent("AIChat.health_note", function(_, p)
        p = tostring(p or "")
        local d, t, o = p:match("d=([^|]*)"), p:match("t=([^|]*)"), p:match("o=([^|]*)")
        if t and t ~= "" then pcall(A.HealthNote, d or "other", t, o) end
    end)
end
H.loaded["aic_health.lua"] = H.loaded["aic_health.lua"] or rt()   -- its own line goes past the watcher
log("aic_health.lua loaded (" .. #A.HEALTH_MODULES .. " files expected; DebugError and RegisterEvent watched)")
