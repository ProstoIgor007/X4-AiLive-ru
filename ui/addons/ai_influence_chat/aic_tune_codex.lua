-- aic_tune_codex.lua - Codex's own settings bindings (per-lane manifest, adopted by Ken 2026-11-04).
-- Same shape as aic_tune.lua A.TUNE_DEFS; appended to it when aic_tune.lua loads (a key bound twice is refused loudly).
-- The native SETTINGS row a binding drives lives in aic_rows_codex.lua or, for Claude-owned rows, in aic_hub.lua.
-- Codex owns this file. Loaded before aic_tune.lua (ui.xml).
AI_Influence = AI_Influence or {}
local A = AI_Influence
-- CODEX NCM-1: the configured choice is separate from confirmed native mode.
if A.NCM_CREW_MODE == nil then A.NCM_CREW_MODE = 1 end
if A.NCM_RANK_NAMES == nil then A.NCM_RANK_NAMES = "marine" end
A.TUNE_DEFS_CODEX = {
    -- CODEX GB3: Claude pairs the native POLITICAL > GOVERNMENT row.
    -- CLAUDE AGENT-WAYS GB3 pairing: key p_ (settingsgate maps the first letter to the tab; 'g' has none) - path unchanged
    { key="p_warrantQuote",kind="choice",path="GOV_WARRANT.quote",need="OfficeWarrantBlock",vals={2,1,0},
      reads={"aic_offices.lua","A.GOV_WARRANT.quote"} },
    -- CODEX DEC-117: Claude owns the paired native MILITARY > OFFICERS row.
    { key = "m_repClearance", kind = "choice", path = "CLEAR.rep", need = "RepresentativeClearanceCap", vals = { 1, 0 },
      reads = { "aic_clearance.lua", "A.CLEAR.rep == 1" } },
    -- CODEX CL3: saved controls drive actual cause admission and the posting decision owner.
    { key="m_clearReview",kind="bool",path="CLEAR_REVIEW.start",need="ClearanceReviewAdmit",
      reads={"aic_clearreview.lua","A.CLEAR_REVIEW.start == false"} },
    { key="m_clearVacate",kind="choice",path="CLEAR_REVIEW.billet",need="ClearanceReviewBilletResume",vals={1,0},
      reads={"aic_clearreview.lua","A.CLEAR_REVIEW.billet == 1"} },
    -- CODEX S4A: native persisted controls; MD is resynchronized after a change.
    { key="e_stnFunds",kind="choice",path="STN.FUNDS",need="StnFundsConfig",vals={0,1},
      put=function(v) A.STN.FUNDS=v; A.StnFundsConfig(true); return true end,
      reads={"aic_business.lua","A.STN.FUNDS ~= 1"} },
    { key="e_stnCap",kind="step",path="STN.CAP",need="StnFundsConfig",min=100000,max=5000000,step=100000,
      put=function(v) A.STN.CAP=v; A.StnFundsConfig(true); return true end,
      reads={"aic_business.lua","A.STN.CAP"} },
    { key="e_stnCool",kind="step",path="STN.COOL_DECLINE_H",need="StnFundsConfig",min=2,max=24,step=2,
      put=function(v) A.STN.COOL_DECLINE_H=v; A.StnFundsConfig(true); return true end,
      reads={"aic_business.lua","A.STN.COOL_DECLINE_H"} },
    { key="e_stnFresh",kind="choice",path="STN.FRESH_OVERRIDE",need="StnFundsConfig",vals={0,1},
      put=function(v) A.STN.FRESH_OVERRIDE=v; A.StnFundsConfig(true); return true end,
      reads={"aic_business.lua","A.STN.FRESH_OVERRIDE == 0"} },
    { key="e_stnLimits",kind="choice",path="STN.LIMITS",need="StnFundsConfig",vals={0,1},
      put=function(v) A.STN.LIMITS=v; A.StnFundsConfig(true); return true end,
      reads={"aic_business.lua","A.STN.LIMITS ~= 1"} },
    -- CODEX GB2: the same persisted policy guards the selector, direct reads and map refresh.
    { key="p_govRealms",kind="choice",path="GOV_ABROAD.realms",need="GovernmentRealms",vals={0,1,2},
      reads={"aic_governor.lua","A.GOV_ABROAD.realms ~= 0"} },
    { key="p_govAbroad",kind="choice",path="GOV_ABROAD.facts",need="GovernmentLine",vals={1,0},
      reads={"aic_governor.lua","A.GOV_ABROAD.facts == 1"} },
    -- GEMINI SPEC-WORKFORCE-MIGRATION-1: paired POLITICAL > GOVERNMENT row.
    { key="p_workforceMig",kind="choice",path="WORKFORCE.mode",need="WorkforceMode",vals={1,2,0},
      put=function(v) return A.SetWorkforceMode(v) end,
      reads={"aic_workforce.lua","A.WORKFORCE.mode"} },
    -- CODEX DEC-159: Claude pairs the native POLITICAL > COUNCILS row.
    { key = "p_holdEvidence", kind = "bool", path = "STRAT_HOLD_EVIDENCE", need = "StratHoldReview",
      reads = { "aic_strategy.lua", "AI_Influence.STRAT_HOLD_EVIDENCE == false" } },
    -- CODEX DEC80: native persisted choices read by the real office owner at execution.
    { key="p_dirMode",kind="choice",path="DIRECTOR_CFG.mode",need="DirectoratePoll",vals={1,2,0},
      reads={"aic_directorate.lua","A.DIRECTOR_CFG.mode"} },
    { key="p_dirPost",kind="choice",path="DIRECTOR_CFG.shore",need="DirectorateCoreAppoint",vals={0,1},
      reads={"aic_directorate.lua","A.DIRECTOR_CFG.shore == 1"} },
    -- CODEX MEMORY-PAGES-1: Claude pairs the native SOCIAL > MEMORY row.
    { key="s_currentSituation",kind="bool",path="MEM_CURRENT_SITUATION",need="CurrentSituationStatus",
      reads={"aic_providers.lua",'A.MEM_CURRENT_SITUATION ~= true'} },
    -- CODEX DEC104: Claude pairs the native SOCIAL > CONVERSATION row.
    { key="s_promptLayout",kind="choice",path="COMPILER.layout",need="CompileDecisionEnvironment",vals={"classic","sectioned"},
      reads={"aic_compiler.lua",'A.COMPILER.layout == "sectioned"'} },
    -- CODEX DEC105: each choice changes the real dice/counter owner; existing store persists it.
    { key="s_catastrophe",kind="choice",path="DICE_POLICY.mode",need="DndPolicyTier",vals={1,0,2},
      reads={"aic_dicepolicy.lua","A.DICE_POLICY.mode"} },
    -- CODEX F7: Claude pairs the agreed native OTHER/COMMS metadata row.
    { key="c_callGap",kind="choice",path="CALL_CFG.gap",need="OfficerCallGap",vals={0,60,120,240},
      reads={"aic_officer_calls.lua","A.CALL_CFG.gap"} }, -- CODEX DEC122: saved choice drives the real native pump.
    { key="c_callWait",kind="choice",path="CALL_CFG.wait",need="OfficerCallOffer",vals={120,240,480},
      reads={"aic_officer_calls.lua","A.CALL_CFG.wait"} },
    -- END CODEX F7
    -- CODEX CM-PACE: only the lawful office holder uses these; reporting seniors keep their old pacing.
    { key="m_cmEvery",kind="choice",path="CAREER_CFG.cmCool",need="CareerTick",vals={1800,3600,7200},
      reads={"aic_career.lua","A.CAREER_CFG.cmCool"} },
    { key="m_cmPicks",kind="choice",path="CAREER_CFG.cmPicks",need="CareerTick",vals={1,3,5},
      reads={"aic_career.lua","A.CAREER_CFG.cmPicks"} },
    -- END CODEX CM-PACE
    -- CODEX SPEC754: record existing actions only; authorized dispatch is not selectable yet.
    { key="m_campaignMode",kind="choice",path="UNDERTAKING_CFG.mode",need="UndertakingOn",vals={1,0},
      reads={"aic_undertakings.lua","A.UNDERTAKING_CFG.mode==1"} },
    { key="m_campaignAccess",kind="choice",path="UNDERTAKING_CFG.access",need="UndertakingAccessMode",vals={1,0},
      reads={"aic_undertakings.lua","A.UNDERTAKING_CFG.access==1"} },
    -- CODEX command priority: one policy for engine dispatch and model briefings.
    { key = "m_orderPriority", kind = "choice", md = "orderpriority", mdDef = 1, vals = { 1, 0 }, reads = { "aic_order_priority.xml", "Toggles.$orderpriority else 1" } },
    -- RELIEF-2: the native MILITARY > ORDERS row uses this persisted MD policy.
    { key = "m_planReview", kind = "choice", md = "planmaterial", mdDef = 1, vals = { 1, 0 },
      reads = { "ai_influence_chat.xml", "Toggles.$planmaterial else 1" } },
    -- RELIEF-3: Claude owns the paired MILITARY > ORDERS row.
    { key = "m_rescue", kind = "choice", md = "rescue", mdDef = 2, vals = { 0, 1, 2 },
      reads = { "ai_influence_chat.xml", "Toggles.$rescue else 2" } },
    -- RELIEF-1: Claude owns the four paired MILITARY > ORDERS rows.
    { key = "m_reliefWithdraw", kind = "bool", md = "reliefwithdraw", mdDef = 1,
      reads = { "ai_influence_combat.xml", "Toggles.$reliefwithdraw else 1" } },
    { key = "m_reliefThreat", kind = "bool", md = "reliefthreat", mdDef = 1,
      reads = { "ai_influence_combat.xml", "Toggles.$reliefthreat == 0" } },
    { key = "m_reliefHull", kind = "step", md = "reliefhull", mdDef = 40, min = 20, max = 70, step = 5,
      reads = { "ai_influence_combat.xml", "Toggles.$reliefhull else 40" } },
    { key = "m_reliefShield", kind = "step", md = "reliefshield", mdDef = 35, min = 0, max = 70, step = 5,
      reads = { "ai_influence_combat.xml", "Toggles.$reliefshield else 35" } },
    -- GEMINI SPEC-CARRIER-STANDOFF-1: paired MILITARY > ORDERS row.
    { key = "m_carrierStandoff", kind = "bool", path = "CARRIER.on", need = "CarrierStandoffOn",
      put = function(v) return A.SetCarrierStandoffOn(v) end,
      reads = { "aic_carrier.lua", "A.CARRIER.on" } },
    -- CODEX DEC77: parent-mission stand-down (paired MILITARY > ORDERS row owned by Claude).
    { key = "m_childEnd", kind = "choice", md = "childend", mdDef = 2, vals = { 2, 1, 0 }, reads = { "aic_mission_family.xml", "Toggles.$childend else 2" } },
    -- END CODEX DEC77
    -- CODEX SPEC754: paired native MILITARY > ORDERS rows belong to Claude.
    { key = "m_commandExperience", kind = "bool", path = "COMMAND_CONTEXT.skills", need = "CommandExperienceBlock", reads = { "aic_doctrine.lua", "AI_Influence.COMMAND_CONTEXT.skills == false" } },
    { key = "m_areaDefenceGuidance", kind = "bool", path = "COMMAND_CONTEXT.area", need = "CommandAreaGuidanceOn", reads = { "aic_doctrine.lua", "AI_Influence.COMMAND_CONTEXT.area ~= false" } },
    -- END CODEX SPEC754 command grounding
    -- CODEX DEC98: paired MILITARY > ORDERS rows belong to Claude.
    { key = "m_missionMenu", kind = "choice", path = "OP_CFG.menu", need = "OpMissionMenu", vals = { 1, 0 },
      reads = { "aic_operations.lua", "tonumber(A.OP_CFG.menu) == 0" } },
    { key = "m_orderRelay", kind = "choice", md = "oprelay", mdDef = 1, vals = { 1, 0 },
      reads = { "aic_opord_execution.xml", "Toggles.$oprelay == 1" } },
    { key = "m_chainedOrders", kind = "choice", md = "opchain", mdDef = 1, vals = { 1, 0 },
      reads = { "aic_opord_execution.xml", "Toggles.$opchain" } },
    -- DEC-233: Claude pairs this binding with the MILITARY > ORDERS row.
    { key = "m_reviewBriefing", kind = "choice", path = "PLAN_REVIEW_BRIEFING", need = "PlanReviewAnswered", vals = { 1, 0 },
      reads = { "aic_mode_plans.lua", "A.PLAN_REVIEW_BRIEFING == 0" } },
    { key = "m_routineResults", kind = "choice", md = "routineresults", mdDef = 1, vals = { 1, 0 },
      reads = { "aic_reports.lua", "AI_Influence.SaQueueOrderResult(token, p.orderkey, detail, p.cmdid)" } },
    -- CODEX RELIEF-7: Claude owns the MILITARY > ORDERS row.
    { key = "m_squadronOrders", kind = "bool", path = "SQUADRON_ORDERS",
      reads = { "aic_uix.lua", "A.SQUADRON_ORDERS == false" } },
    -- CODEX NCM-1: Claude owns the MILITARY > PERSONNEL rows.
    { key = "m_ncmCrew", kind = "choice", path = "NCM_CREW_MODE", need = "CorpsNcmSetMode", vals = { 1, 0 },
      reads = { "aic_corps.lua", "A.NCM_CREW_MODE == 1" } },
    { key = "m_ncmNames", kind = "choice", path = "NCM_RANK_NAMES", need = "NcmRankLadder", vals = { "marine", "navy" },
      reads = { "aic_rank.lua", "AI_Influence.NCM_RANK_NAMES" } },
    -- CODEX CAREERS-1: Claude owns the MILITARY > PROMOTIONS rows.
    { key = "m_officerPromoCap", kind = "choice", path = "CAREER_CFG.promoCap", need = "CareerTick", vals = { 0, 2, 3, 4 },
      reads = { "aic_career.lua", 'A.TuneGet("m_officerPromoCap")' } },
    { key = "m_promoParade", kind = "choice", path = "CAREER_CFG.promoParade", need = "CareerTick", vals = { 4, 8, 0 },
      reads = { "aic_career.lua", 'A.TuneGet("m_promoParade")' } },
    -- CODEX SUP-1: native ECONOMIC > CONTRACTS row belongs to Claude.
    { key = "e_supplyShare", kind = "choice", path = "SUPPLY.SHARE", need = "SupplyShareMode",
      put = function(v) return AI_Influence.SetSupplyShareMode(v) end,
      vals = { "buyer", "sensor", "off" }, reads = { "aic_supply.lua", "A.SUPPLY.SHARE" } },
    -- GEMINI SPEC-BUILD-SUPPLY-1 Slice 1: construction-storage deliveries & manager recognition.
    { key = "e_buildSupply", kind = "bool", path = "SUPPLY.BUILD", need = "SupplyBuildOn",
      put = function(v) return AI_Influence.SetSupplyBuildOn(v) end,
      reads = { "aic_supply.lua", "A.SUPPLY.BUILD == false" } },
    -- CLAUDE 925 (AGENT-WAYS for GEMINI TRAFFIC-CONTROL-1): the three rows drive A.TRAFFIC and resync MD's traffic_cfg
    { key = "p_trafficInsp", kind = "choice", path = "TRAFFIC.mode", need = "TrafficSetMode", vals = { 0, 1, 2 },
      put = function(v) return AI_Influence.TrafficSetMode(v) end, reads = { "aic_traffic.lua", "A.TRAFFIC.mode" } },
    { key = "m_trafficTalk", kind = "bool", path = "TRAFFIC.talk", need = "TrafficSyncCfg",
      put = function(v) AI_Influence.TRAFFIC.talk = (v == true); return AI_Influence.TrafficSyncCfg() end,
      reads = { "aic_traffic.lua", "A.TRAFFIC.talk ~= false" } },
    { key = "o_trafficListen", kind = "bool", path = "TRAFFIC.listen", need = "TrafficSyncCfg",
      put = function(v) AI_Influence.TRAFFIC.listen = (v == true); return AI_Influence.TrafficSyncCfg() end,
      reads = { "aic_encounters.lua", "A.TRAFFIC.listen == false" } },
    -- GEMINI SPEC-SURRENDER-1 S1: crippled enemy captain surrender & s.73 reverse discipline reminder.
    { key = "m_surrender", kind = "bool", path = "SURRENDER.on", need = "SurrenderPromptBlock",
      put = function(v) return AI_Influence.SetSurrenderOn(v) end,
      reads = { "aic_surrender.lua", "A.SURRENDER.on" } },
    -- GEMINI SPEC-BLUEPRINT-THEFT-1 Slice 1: industrial espionage ON by default.
    { key = "p_indEsp", kind = "bool", path = "BLUEPRINT.on", need = "BlueprintSetEnabled",
      put = function(v) AI_Influence.BlueprintSetEnabled(v); return true end,
      reads = { "aic_blueprint.lua", "A.BLUEPRINT.on == false" } },
    -- GEMINI SPEC-RECON-PAYOFF-1 S1: station telemetry, anomaly exits, trade subscriptions/discounts & shadyguy leads.
    { key = "m_reconPayoff", kind = "bool", path = "RECONPAYOFF.on", need = "ReconPromptBlock",
      put = function(v) return AI_Influence.ReconPayoffSetEnabled(v) end,
      reads = { "aic_recon_payoff.lua", "A.RECONPAYOFF.on" } },
    -- GEMINI SPEC-TRADE-PROFIT-1 S1: rolling per-ship and per-station trade earnings & production telemetry.
    { key = "e_tradeProfit", kind = "bool", path = "PROFIT.on", need = "ProfitView",
      put = function(v) return AI_Influence.ProfitSetEnabled(v) end,
      reads = { "aic_profit.lua", "A.PROFIT.on" } },
    -- GEMINI SPEC-COALITION-1 S0 (#173): galaxy power index & per-observer threat perception controls.
    { key = "p_coalitionMode", kind = "choice", path = "COALITION.mode", need = "CoalitionPowerIndex", vals = { 2, 1, 0 },
      put = function(v) return AI_Influence.CoalitionSetMode(v) end,
      reads = { "aic_coalition.lua", "A.COALITION.mode" } },
    { key = "p_coalitionAlarm", kind = "choice", path = "COALITION.alarm", need = "CoalitionPowerIndex", vals = { 0, 1, 2 },
      put = function(v) return AI_Influence.CoalitionSetAlarm(v) end,
      reads = { "aic_coalition.lua", "A.COALITION.alarm" } },
    -- GEMINI SPEC-COALITION-1 S1+S2 (#173): FULL coalition war escalation vs WORDS ONLY.
    { key = "p_coalitionWars", kind = "choice", path = "COALITION_WAVE.wars", need = "CoalitionWaveEvaluate", vals = { 1, 0 },
      put = function(v) return AI_Influence.CoalitionSetWarsMode(v) end,
      reads = { "aic_coalition_wave.lua", "A.COALITION_WAVE.wars" } },
    -- GEMINI SPEC-ARTOFWAR-1 S2 (#174): Sun Tzu officer study & framing toggle (five-factor engine truth always runs).
    { key = "m_sunTzu", kind = "bool", path = "ARTOFWAR.officers", need = "ArtOfWarFiveFactors",
      put = function(v) return AI_Influence.ArtOfWarSetOfficers(v) end,
      reads = { "aic_artofwar.lua", "A.ARTOFWAR.officers" } },
    -- GEMINI SPEC-EMERGENCE-1 E4 (#175): event-triggered independent actor initiative controls.
    { key = "s_emergenceMode", kind = "choice", path = "EMERGENCE.mode", need = "EmergenceDecide", vals = { 2, 1, 0 },
      put = function(v) return AI_Influence.EmergenceSetMode(v) end,
      reads = { "aic_emergence.lua", "A.EMERGENCE.mode" } },
    { key = "s_emergenceScope", kind = "choice", path = "EMERGENCE.scope", need = "EmergenceDecide", vals = { 2, 1, 0 },
      put = function(v) return AI_Influence.EmergenceSetScope(v) end,
      reads = { "aic_emergence.lua", "A.EMERGENCE.scope" } },
    -- CLAUDE #214 slice A: how the player hears of AI actors' acts
    { key = "s_emergenceVoice", kind = "choice", path = "EMVOICE.mode", need = "EmVoiceRoute", vals = { 2, 1, 0 },
      put = function(v) return AI_Influence.EmVoiceSetMode(v) end,
      reads = { "aic_emergence_voice.lua", "V.mode == 0" } },
    -- GEMINI SPEC-EMERGENCE-1 E5 (#175/#6): multi-step faction & coalition operations control.
    { key = "m_opordOps", kind = "choice", path = "OPORD_OPS.mode", need = "OpordRankForFaction", vals = { 2, 1, 0 },
      put = function(v) return AI_Influence.OpordSetMode(v) end,
      reads = { "aic_opord_ops.lua", "A.OPORD_OPS.mode" } },
    -- GEMINI SPEC-P2-API-2: Player2 API v0.10.97 controls (Jev transport, AI profile, strict schema, b64 embed, log upload, advisory).
    { key = "j_transport", kind = "choice", path = "JEV.transport", need = "JevTransport", vals = { "auto", "player2", "openrouter" },
      reads = { "aic_jev.lua", "A.JEV.transport" } },
    -- GEMINI SPEC-JEV-3 / #219 JEV-2.2 / REPORTCOMMS / Phase 2b: calibrated Jev decision checks.
    { key = "j_orderGate", kind = "bool", path = "JEV.orderGate", need = "JevOrderGateActive",
      reads = { "aic_jev.lua", "A.JEV.orderGate ~= false" } },
    { key = "j_emergence", kind = "choice", path = "JEV.emergence", need = "JevEmergenceMode", vals = { 2, 1, 0 },
      reads = { "aic_jev.lua", "tonumber(A.JEV.emergence)" } },
    -- CLAUDE #278: Jev's own allowance (picks an hour), a member of the THINKING amount like every other category
    { key = "j_rate", kind = "choice", path = "LLM_BUDGET.RATE.jev", need = "BudgetAdmit", vals = { 0, 20, 60, 120, 99 }, master = "think", class = "think",
      prof = { 20, 60, 120, 99 }, reads = { "aic_budget.lua", "LLM_BUDGET.RATE" } },
    { key = "j_comms", kind = "bool", path = "JEV.comms", need = "JevReportCommsActive",
      reads = { "aic_jev.lua", "A.JEV.comms ~= false" } },
    { key = "j_warneed", kind = "bool", path = "JEV.warNeed", need = "JevWarNeedActive",
      reads = { "aic_jev.lua", "A.JEV.warNeed ~= false" } },
    { key = "o_p2Profile", kind = "text", path = "P2.profile", need = "P2SetProfile",
      clean = function(v) return A.P2ProfileClean and A.P2ProfileClean(v) or nil end,
      put = function(v) return A.P2SetProfile(v) end,
      reads = { "aic_p2.lua", "A.P2.profile" } },
    { key = "o_p2Schema", kind = "bool", path = "P2.strictSchema", need = "P2ResolveResponseFormat",
      reads = { "aic_p2.lua", "A.P2.strictSchema == true" } },
    { key = "o_p2B64Embed", kind = "bool", path = "P2.b64Embed", need = "P2DecodeF32Base64",
      reads = { "aic_uix.lua", "AI_Influence.P2.b64Embed == true" } },
    { key = "o_p2LogUpload", kind = "bool", path = "P2.logUpload", need = "P2TelemetrySend",
      reads = { "aic_p2.lua", "A.P2.logUpload == true" } },
    { key = "o_p2Advisory", kind = "bool", path = "P2.advisory", need = "P2FetchAdvisory",
      reads = { "aic_p2.lua", "A.P2.advisory == true" } },
    { key = "o_p2Stt", kind = "bool", path = "P2.stt", need = "P2SttStart", on = "ON", off = "OFF",
      reads = { "aic_menu.lua", "A.P2.stt == true" } },
    -- GEMINI #203: Ollama local thinking control (OTHER > CONNECTION).
    { key = "o_localThink", kind = "choice", path = "LOCAL.think", need = "LocalIsOllama", vals = { "none", "low", "medium", "auto" },
      reads = { "aic_local.lua", "A.LOCAL.think" } },
    -- GEMINI #196 SPEC-TXLOG-1: AiLive payment details in vanilla Transaction Log (OTHER > INTERFACE).
    { key = "o_txLog", kind = "bool", path = "TXLOG.ON", need = "TxLogEnsure",
      put = function(v) return AI_Influence.TxLogSetEnabled(v) end,
      reads = { "aic_txlog.lua", "A.TXLOG.ON == false" } },
    -- GEMINI #193 SPEC-SURVEY-BROKER-1: negotiable resource survey packets and derelict hull leads (POLITICAL > DIPLOMACY).
    { key = "p_surveyBroker", kind = "choice", path = "SURVEY.mode", need = "SurveyMode", vals = { 2, 1, 0 },
      put = function(v) return AI_Influence.SurveySetMode(v) end,
      reads = { "aic_survey.lua", "A.SURVEY.mode" } },
}
if DebugError then DebugError("[AICHAT][TUNE] aic_tune_codex.lua loaded") end
