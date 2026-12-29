-- aic_tune.lua - THE SETTINGS PASS: every feature's knobs, on ONE guarded card (Ken 2026-10-27: "I am using the settings menu
-- as a metric for what features we have, because eventually I want the mod to surface all features as modifiable, toggle
-- on/off/other, adjust values"; the 2026-10-27 feature audit, section 3).
--
-- The rule: a knob LIVES in its own module (aic_treasury's TREAS.cap, aic_supply's SUPPLY.PREM_MAX, ...), at the value that
-- module was built with, and that module reads it WHEN IT USES IT. This file only knows where each knob lives, what values it
-- may take, and remembers what the player changed: one card ("aic_tune_cfg", the aic_strat_cfg pattern), registered with the
-- store guard (#781: never written before it is read), read at UI load and applied over the modules' tables. An untouched
-- knob is not written at all, so it keeps following the code. A knob whose module did not load reads as nil - the SETTINGS
-- row shows it as unavailable instead of vanishing (audit defect 7).
-- Values only MD reads (a distress call, a governor's review clock, a reparation's installment, the outbreak cap, galactic
-- politics) are MD's: minted in ai_influence_backend.xml Toggles like every system switch, persisted by toggles_persist and
-- pushed back on load as AIChat.tune_md - never on this card.
-- Loaded LAST in ui.xml: every module it knows has run by then.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][TUNE] " .. tostring(m)) end end

local TOKEN = "aic_tune_cfg"
A.TUNE_V = 1
A.TUNE_CFG = A.TUNE_CFG or {}   -- what the player changed: key -> value
A.MD_TUNE = A.MD_TUNE or {}     -- the MD-owned values as MD last pushed them

-- path "TREAS.cap" -> the table that holds it and the key (nil when the module that owns it did not load)
local function walk(path)
    local parts = {}
    for p in tostring(path):gmatch("[^%.]+") do parts[#parts + 1] = p end
    local t = A
    for i = 1, #parts - 1 do
        t = t[parts[i]]
        if type(t) ~= "table" then return nil end
    end
    return t, parts[#parts]
end

-- the composite knobs keep the module's own values to scale from (read once, before any saved choice is applied)
local BASE = {}
if type(A.TREAS) == "table" then BASE.short, BASE.war = A.TREAS.short, A.TREAS.war end
local BITE = { 0.5, 1, 1.5 }

-- every knob. kind: bool | step (min..max by step; off = a 0 below min that means OFF) | choice (vals, in display order).
-- path: where it lives in AI_Influence; need: a function only its module defines (for a flag at the top level);
-- nilOn: a bool whose nil means ON; md: an MD Toggles key (mdDef = MD's minted value); own: persisted by its own store.
A.TUNE_DEFS = {
    { key="o_fullChain",kind="bool",path="DEBUG_FULL_CHAIN",need="DebugCommandSet",
      get=function() return A.DEBUG_FULL_CHAIN end,
      put=function(v) return A.DebugCommandSet(v) end,
      reads={"aic_corps.lua","AI_Influence.DEBUG_FULL_CHAIN == true"} },

    -- #899 player repairs and known-loadout supplies. No government/AI placeholders.
    { key="u_requests",kind="bool",path="UPKEEP_CFG.requests",need="UpkeepTick",reads={"aic_upkeep.lua","A.UPKEEP_CFG.requests==false"} },
    { key="u_who",kind="choice",path="UPKEEP_CFG.who",need="UpkeepEligible",vals={1,2,3},reads={"aic_upkeep.lua","A.UPKEEP_CFG.who"} },
    { key="u_scan",kind="choice",path="UPKEEP_CFG.scan",need="UpkeepTick",vals={1,2,3},reads={"aic_upkeep.lua","A.UPKEEP_CFG.scan"} },
    { key="u_hull",kind="choice",path="UPKEEP_CFG.hull",need="UpkeepHullNeed",vals={40,60,80},reads={"aic_upkeep.lua","A.UPKEEP_CFG.hull"} },
    { key="u_ammo",kind="choice",path="UPKEEP_CFG.ammo",need="UpkeepLines",vals={0,10,25,50},reads={"aic_upkeep.lua","A.UPKEEP_CFG.ammo"} },
    { key="u_cool",kind="choice",path="UPKEEP_CFG.cool",need="UpkeepClose",vals={1,2,4,8},reads={"aic_upkeep.lua","A.UPKEEP_CFG.cool*3600"} },
    { key="u_stand",kind="choice",path="UPKEEP_CFG.stand",need="UpkeepNeed",vals={12,24,48},reads={"aic_upkeep.lua","A.UPKEEP_CFG.stand*3600"} },
    { key="u_reach",kind="choice",path="UPKEEP_CFG.reach",need="UpkeepConfig",vals={0,1,3},reads={"aic_upkeep.lua","reach=c.reach"} },
    { key="u_write",kind="bool",path="UPKEEP_CFG.write",need="UpkeepWords",reads={"aic_upkeep.lua","A.UPKEEP_CFG.write==false"} },
    { key="u_perHour",kind="step",path="UPKEEP_CFG.perHour",need="UpkeepWords",min=2,max=12,step=2,reads={"aic_upkeep.lua","A.UPKEEP_CFG.perHour"} },
    { key="u_notify",kind="choice",path="UPKEEP_CFG.notify",need="UpkeepTick",vals={1,2,3},reads={"aic_upkeep.lua","A.UPKEEP_CFG.notify==3"} },
    { key="u_digest",kind="choice",path="UPKEEP_CFG.digest",need="UpkeepTick",vals={1,2,4},reads={"aic_upkeep.lua","A.UPKEEP_CFG.digest*3600"} },
    { key="u_tol",kind="choice",path="UPKEEP_CFG.tol",need="PurseCeiling",vals={5,15,30},reads={"aic_purse.lua","finite(A.UPKEEP_CFG.tol)"} },
    { key="u_floor",kind="choice",path="PURSE.floor",need="PurseFree",money=true,min=0,max=90071992547409,step=100000,
      vals={0,250000,1000000,5000000,20000000,50000000},reads={"aic_purse.lua","finite(A.PURSE.floor)"} },
    { key="u_goal",kind="choice",path="PURSE.goal",need="UpkeepView",vals={0,10000000,25000000,50000000,100000000,250000000},reads={"aic_upkeep_ui.lua","A.PURSE.goal"} },

    -- ECONOMIC
    { key = "e_treasBite", kind = "choice", vals = { 1, 2, 3 },
      get = function() if type(A.TREAS) ~= "table" or not BASE.short or BASE.short == 0 then return nil end
                       local f = A.TREAS.short / BASE.short
                       return (f < 0.75) and 1 or ((f > 1.25) and 3 or 2) end,
      put = function(v) if type(A.TREAS) ~= "table" or not BASE.short then return false end
                        A.TREAS.short, A.TREAS.war = BASE.short * BITE[v], BASE.war * BITE[v]; return true end,
      reads = { "aic_treasury.lua", "W.short", "W.war" } },
    { key = "e_treasCap", kind = "step", path = "TREAS.cap", min = 12, max = 96, step = 12, reads = { "aic_treasury.lua", "W.cap" } },
    { key = "e_tribCeil", kind = "step", path = "TRIBUTE.CEIL_HOUR", min = 25000, max = 250000, step = 25000, reads = { "aic_tribute.lua", "TRIBUTE.CEIL_HOUR" } },
    { key = "e_tribAsk", kind = "step", path = "ASSOC.TRIB_DEFAULT", min = 1, max = 10, step = 1, reads = { "aic_assoc.lua", "ASSOC.TRIB_DEFAULT" } },
    { key = "e_negTrust", kind = "bool", path = "NEG_TRUST_CEILING", need = "NegTrustGate", reads = { "aic_negotiate.lua", "NEG_TRUST_CEILING == false" } },
    { key = "e_negPatience", kind = "step", path = "NEG.patienceBase", min = 2, max = 8, step = 1, reads = { "aic_negotiate.lua", "NEG.patienceBase +" } },
    { key = "e_negDesperate", kind = "choice", path = "NEG.desperate", vals = { 1.25, 1.5, 2.0 }, reads = { "aic_negotiate.lua", "mult, why[#why + 1] = AI_Influence.NEG.desperate" } },
    { key = "e_negBribe", kind = "step", path = "NEG.bribe", min = 1, max = 6, step = 1, reads = { "aic_negotiate.lua", "n(AI_Influence.NEG.bribe, 3)" } },
    { key = "e_negStep", kind = "choice", path = "NEGT.step", vals = { 10000, 100000, 1000000 }, reads = { "aic_table.lua", "((br() or {}).NEGT or {}).step" } },   -- CLAUDE #108
    { key = "e_supplyOn", kind = "bool", path = "SUPPLY.ON", reads = { "aic_supply.lua", "A.SUPPLY.ON == false" } },
    { key = "e_marketRead", kind = "bool", path = "MARKET.read", reads = { "aic_market.lua", "A.MARKET.read == false" } },   -- CLAUDE (Codex paused) 614 MARKET-READ-1
    { key = "e_supplyPrem", kind = "step", path = "SUPPLY.PREM_MAX", min = 5, max = 25, step = 5, reads = { "aic_supply.lua", "prem > A.SUPPLY.PREM_MAX" } },
    { key = "e_supplyShorts", kind = "step", path = "SUPPLY.SHORTS", min = 1, max = 4, step = 1, reads = { "aic_supply.lua", "c.shorts >= A.SUPPLY.SHORTS" } },
    { key = "e_supplyMax", kind = "step", path = "SUPPLY.ACTIVE_MAX", min = 1, max = 6, step = 1, reads = { "aic_supply.lua", "n >= A.SUPPLY.ACTIVE_MAX" } },
    { key = "e_supplyAdvance", kind = "bool", path = "SUPPLY.ADVANCE", reads = { "aic_supply.lua", "A.SUPPLY.ADVANCE ~= true" } },   -- CLAUDE 861 DEC-199
    -- CLAUDE 649 BL-PORT-1 slice 2a: the delivery errand
    { key = "e_errands", kind = "bool", path = "ERRAND.on", reads = { "aic_reachout.lua", "A.ERRAND and A.ERRAND.on" } },
    { key = "e_errandMax", kind = "choice", path = "ERRAND.max", vals = { 1, 3, 5 }, reads = { "aic_reachout.lua", "A.ERRAND and A.ERRAND.max" } },
    { key = "e_errandSize", kind = "choice", path = "ERRAND.size", vals = { 1, 2, 3 }, reads = { "aic_reachout.lua", "A.ERRAND and A.ERRAND.size" } },
    { key = "e_errandTop", kind = "choice", path = "ERRAND.top", vals = { 0, 10, 25 }, reads = { "aic_errand.lua", "A.ErrandTopCeil(A.ERRAND.top" } },
    { key = "e_contracts", kind = "choice", path = "CONTRACT_POSTS", need = "MintContract", vals = { 0, 1, 2 }, reads = { "aic_uix.lua", "tonumber(AI_Influence.CONTRACT_POSTS)" } },
    { key = "e_warAsk", kind = "bool", path = "WARNEED_CFG.askPlayer", reads = { "aic_warneed.lua", "W.askPlayer ~= false" } },
    { key = "e_warAi", kind = "bool", path = "WARNEED_CFG.aiTrade", reads = { "aic_warneed.lua", "W.aiTrade ~= false" } },
    -- CLAUDE 760 WARNEED-WIDE (Codex e9f5005e/c91abf9d): who may seek warships - the MD toggle Codex reads in War_need_scan
    { key = "e_warneedWide", kind = "choice", md = "warneedwide", mdDef = 1, vals = { 0, 1 }, reads = { "ai_influence_diplomacy.xml", "Toggles.$warneedwide" } },
    -- CLAUDE 771 PLAYBOOK-1 (Codex's md/aic_playbook.xml): how operations advance - BY PLAYBOOK (1) / BY PLAN REVIEW (0)
    { key = "m_playbook", kind = "choice", md = "playbook", mdDef = 1, vals = { 0, 1 }, reads = { "aic_playbook.xml", "Toggles.$playbook" } },
    -- CLAUDE 776 RELIEF-24 ENGAGE-REFLEX (Codex's md/ai_influence_combat.xml): BY STANDING ORDERS (1) / ASK THE CAPTAIN (0)
    { key = "m_engageReflex", kind = "choice", md = "engagereflex", mdDef = 1, vals = { 0, 1 }, reads = { "ai_influence_combat.xml", "Toggles.$engagereflex == 1" } },
    -- CLAUDE CHAIN-ORDERS-1 (Codex's consultation backend): BY COMMS WHEN IN RANGE (1) / ALWAYS BY COURIER (2) / NEVER (0); old saves read 1
    { key = "m_chainConsult", kind = "choice", md = "chainconsult", mdDef = 1, vals = { 1, 2, 0 }, reads = { "aic_opord_execution.xml", "Toggles.$chainconsult" } }, -- CODEX DEC-192: actual routing reader
    -- CLAUDE RECON-BEYOND-1 (pasted by Codex): direct player travel and reconnaissance.
    { key = "m_gateRoutes", kind = "choice", md = "gatepaths", mdDef = 1, vals = { 1, 0 }, reads = { "aic_opord_execution.xml", "Toggles.$gatepaths == 0" } },
    -- CODEX DEC-221: saved career policy is read by Fleet Personnel; the command caps are independent.
    { key = "m_careerGates", kind = "bool", md = "careergates", mdDef = 1, reads = { "aic_corps.lua", "values.careergates ~= 0" } },
    { key = "e_tradeCouncil", kind = "bool", path = "TRADE_COUNCIL_ON", need = "TradeCouncil", reads = { "aic_uix.lua", "AI_Influence.TRADE_COUNCIL_ON == false" } },
    { key = "e_tradeTalks", kind = "choice", path = "TRADE_TALKS.mode", vals = { 1, 0 }, reads = { "aic_econ.lua", "A.TRADE_TALKS and A.TRADE_TALKS.mode" } },   -- CLAUDE TRADE-TALKS-1
    { key = "e_convoyEscort", kind = "choice", path = "CONVOY_ESCORT", vals = { 1, 2, 0 }, reads = { "aic_strategy.lua", "tonumber(AI_Influence.CONVOY_ESCORT) or 1" } },   -- CLAUDE build 1028 (#185)
    { key = "e_priceFloor", kind = "choice", path = "TRADE_MIN_CONF", need = "TradeKnowledge", vals = { 5, 15, 30 }, reads = { "aic_uix.lua", "eff >= AI_Influence.TRADE_MIN_CONF" } },
    { key = "e_favours", kind = "bool", path = "FAVOURS_ON", need = "SendDirectChat", reads = { "aic_providers.lua", "AI_Influence.FAVOURS_ON ~= false" } },
    -- GH #123 (aic_replygate.lua): own crew never name a price; claims of contracts and charges are checked
    { key = "e_ownNoPrice", kind = "bool", path = "OWN_NO_PRICE", need = "OwnCrewNoPrice", reads = { "aic_replygate.lua", "A.OWN_NO_PRICE == false" } },
    { key = "e_econClaims", kind = "bool", path = "ECON_CLAIMS", need = "EconClaims", reads = { "aic_replygate.lua", "A.ECON_CLAIMS == false" } },
    { key = "e_payCap", kind = "step", path = "PAY_CAP", need = "ProposeTransfer", min = 100000, max = 500000, step = 100000, reads = { "aic_uix.lua", "tonumber(AI_Influence.PAY_CAP)" } },
    { key = "e_govSectors", kind = "step", path = "GOV_SECTORS", need = "GovernorCommand", min = 1, max = 3, step = 1, reads = { "aic_uix.lua", "tonumber(AI_Influence.GOV_SECTORS)" } },
    { key = "e_govEvery", kind = "choice", md = "govmin", mdDef = 30, vals = { 15, 30, 60 }, reads = { "ai_influence_chat.xml", "Toggles.$govmin" } },   -- 476 Ken: not every 5 min
    { key = "e_govShips", kind = "step", path = "GOV_MAX_PER_REVIEW", need = "GovFilterOrders", min = 1, max = 8, step = 1, reads = { "aic_governor.lua", "#out >= (AI_Influence.GOV_MAX_PER_REVIEW" } },
    { key = "e_govReports", kind = "choice", path = "GOV_REPORT.MODE", vals = { 0, 1, 2 }, reads = { "aic_governor.lua", "AI_Influence.GOV_REPORT.MODE" } },
    { key = "p_bluffCall", kind = "choice", path = "BLUFFCALL.WHO", vals = { 2, 1, 0 }, need = "BluffCallStep", reads = { "aic_bluffcall.lua", "tonumber(cfg.WHO) or 0" } },   -- CALL-Q1
    { key = "p_bluffJudge", kind = "choice", path = "BLUFFCALL.JUDGE", vals = { 1, 2 }, need = "BluffCallStep", reads = { "aic_bluffcall.lua", "tonumber(cfg.JUDGE) or 1" } },   -- CALL-Q1
    { key = "p_bluffWindow", kind = "choice", path = "BLUFFCALL.WINDOW", vals = { 86400, 43200, 172800 }, need = "BluffCallStep", reads = { "aic_bluffcall.lua", "tonumber(cfg.WINDOW) or 86400" } },   -- CALL-Q1
    { key = "e_govMemory", kind = "choice", path = "GOV_MEMORY", vals = { 3, 2, 1, 0 }, reads = { "aic_governor.lua", "tonumber(AI_Influence.GOV_MEMORY) or 0" } },   -- #912 C5c-1
    { key = "e_govStations", kind = "bool", path = "GOV_STEWARD.watch", need = "GovStationPicture", reads = { "aic_steward.lua", "A.GOV_STEWARD.watch ~= false" } },   -- GOV-STEWARD-1
    { key = "e_govStnReports", kind = "choice", path = "GOV_STEWARD.reports", vals = { 1, 2, 0 }, need = "GovStationConfig",
      reads = { "aic_governor.lua", "tonumber((AI_Influence.GOV_STEWARD or {}).reports) or 1" } },   -- GOV-STEWARD-1 S2 (Codex reads it)
    { key = "e_govAct", kind = "choice", path = "GOV_ACT.mode", vals = { 1, 2, 0 }, need = "GovActConfig",
      -- GEMINI #194: sync e_govAct directly to MD Toggles.$govActMode when toggled in SETTINGS
      put = function(v)
          if type(A.GOV_ACT) ~= "table" or not A.SetGovActMode then return false end
          return A.SetGovActMode(v)
      end,
      reads = { "aic_governor.lua", "function AI_Influence.GovActMode()" } },   -- CLAUDE #209 SPEC-GOV-ACT-1 (Gemini c61a5cf5 reads it)
    { key = "e_govActCap", kind = "choice", path = "GOV_ACT.dayCap", vals = { 100000, 25000, 500000, 2000000 }, need = "GovActConfig",
      reads = { "aic_governor.lua", "tonumber(c.dayCap)" } },   -- CLAUDE #209
    { key = "e_govAskNoShips", kind = "bool", md = "govask", mdDef = 1, reads = { "ai_influence_chat.xml", "Toggles.$govask else 1) == 1" } },   -- GOV-Q1
    { key = "e_govShipOrders", kind = "choice", path = "GOV_COMMISSION.mode", vals = { 1, 2, 0 }, reads = { "aic_shipbuild.lua", "(A.GOV_COMMISSION or {}).mode" } },   -- CLAUDE 861 GOV-COMMISSION-1
    { key = "e_govFit", kind = "choice", path = "GOVFIT.mode", vals = { 1, 2, 0 }, reads = { "aic_govfit.lua", "tonumber(A.GOVFIT.mode) == 0" } },   -- CLAUDE GOV 6
    { key = "e_govSeat", kind = "choice", path = "GOVSEAT.mode", vals = { 1, 2, 0 }, reads = { "aic_govseat.lua", "tonumber(A.GOVSEAT.mode) == 0" } },   -- CLAUDE GOV 7
    { key = "e_govShipCap", kind = "choice", path = "GOV_COMMISSION.dayCap", vals = { 20000000, 5000000, 50000000, 0 }, reads = { "aic_shipbuild.lua", "(A.GOV_COMMISSION or {}).dayCap" } },
    -- #891 N1 YOUR STATIONS (aic_business.lua): the books in conversation; reports when something is wrong, a digest, the hourly cap
    { key = "e_stnBooks", kind = "bool", path = "STN.BOOKS", reads = { "aic_business.lua", "A.STN.BOOKS == false" } },
    { key = "e_stnReports", kind = "choice", path = "STN.REPORTS", vals = { 0, 1, 2 }, reads = { "aic_business.lua", "(tonumber(cfg.REPORTS) or 1)" } },
    { key = "e_stnDigest", kind = "step", path = "STN.DIGEST_H", min = 4, max = 24, step = 4, reads = { "aic_business.lua", "(tonumber(cfg.DIGEST_H) or 12)" } },
    { key = "e_stnPerHour", kind = "step", path = "STN.PER_HOUR", min = 1, max = 6, step = 1, reads = { "aic_business.lua", "(tonumber(cfg.PER_HOUR) or 2)" } },
    -- #890 STATECRAFT (aic_econ.lua): councils' sanctions between realms. OFF lifts every sanction and warning at once (one report).
    { key = "e_econOn", kind = "bool", path = "ECON.ON",
      put = function(v) if type(A.ECON) ~= "table" then return false end
                        A.ECON.ON = v
                        if v == false and A.EconOff then pcall(A.EconOff, "setting") end
                        return true end,
      reads = { "aic_econ.lua", "A.ECON.ON == false" } },
    { key = "e_sancHours", kind = "step", path = "ECON.HOURS", min = 6, max = 72, step = 6, reads = { "aic_econ.lua", "tonumber(A.ECON.HOURS)" } },
    { key = "e_sancMax", kind = "choice", path = "ECON.MAX_TIER", vals = { 1, 2 }, reads = { "aic_econ.lua", "tonumber(A.ECON.MAX_TIER)" } },
    { key = "e_sancSour", kind = "choice", path = "ECON.SOUR", vals = { 0, 1, 2 }, reads = { "aic_econ.lua", "tonumber(A.ECON.SOUR)" } },
    { key = "e_sancQuiet", kind = "step", path = "ECON.QUIET_H", min = 24, max = 168, step = 24, reads = { "aic_econ.lua", "tonumber(A.ECON.QUIET_H)" } },
    -- #898 SPEC-898 the grounds ledger (aic_harms.lua): which harms a warning may answer, for how long, and how often
    { key = "e_groundH", kind = "choice", path = "ECON.GROUND_H", vals = { 24, 72, 168 }, reads = { "aic_harms.lua", "rawget(E, \"GROUND_H\")" } },
    { key = "e_groundMin", kind = "choice", path = "ECON.GROUND_MIN", vals = { 1, 2, 3 }, reads = { "aic_harms.lua", "tonumber(E.GROUND_MIN)" } },
    { key = "e_stackN", kind = "step", path = "HARMS.STACK_N", min = 2, max = 6, step = 1, reads = { "aic_harms.lua", "(tonumber(cfg.STACK_N) or 3)" } },
    { key = "e_stackVal", kind = "choice", path = "HARMS.STACK_VAL", vals = { 1000000, 5000000, 20000000 }, reads = { "aic_harms.lua", "(tonumber(cfg.STACK_VAL) or 5000000)" } },
    { key = "e_afterPeace", kind = "choice", path = "ECON.PEACE_H", vals = { 0, 72, 168 }, reads = { "aic_harms.lua", "tonumber(E.PEACE_H)" } },
    { key = "e_maxOnTarget", kind = "step", path = "ECON.MAX_ON_TARGET", min = 1, max = 5, step = 1, reads = { "aic_econ.lua", "(tonumber(E.MAX_ON_TARGET) or 3)" } },
    { key = "e_familyH", kind = "choice", path = "ECON.FAMILY_H", vals = { 72, 168, 336 }, reads = { "aic_harms.lua", "tonumber(E.FAMILY_H)" } },
    { key = "e_piracy", kind = "bool", path = "ECON.PIRACY", reads = { "aic_harms.lua", "E.PIRACY ~= false" } },
    { key = "e_police", kind = "choice", path = "ECON.POLICE", vals = { 0, 1, 2 }, reads = { "aic_harms.lua", "tonumber(E.POLICE)" } },
    { key = "e_yards", kind = "choice", path = "ECON.YARDS", vals = { 0, 1, 2 }, reads = { "aic_harms.lua", "tonumber(E.YARDS)" } },
    { key = "e_contest", kind = "bool", path = "ECON.CONTEST", reads = { "aic_harms.lua", "E.CONTEST ~= false" } },
    { key = "e_foothold", kind = "choice", path = "ECON.FOOTHOLD", vals = { 1, 2 }, reads = { "aic_harms.lua", "tonumber(E.FOOTHOLD)" } },
    -- #893 YOUR ACCOUNT: the ledger's live rows (older ones move to the archive, never away) and the rows an officer is told
    { key = "e_acctKeep", kind = "step", path = "LEDGER.KEEP", need = "LedgerTrim", min = 40, max = 80, step = 20, reads = { "aic_ledger.lua", "tonumber(A.LEDGER.KEEP)" } },
    { key = "e_acctTell", kind = "step", path = "LEDGER.TELL", need = "LedgerLines", min = 4, max = 16, step = 2, reads = { "aic_ledger.lua", "(n or A.LEDGER.TELL)", "A.LedgerLines(A._ledger.rows, A.LEDGER.TELL)" } },
    { key = "e_acctRcpt", kind = "bool", path = "ACCT.RCPT", reads = { "aic_account.lua", "A.ACCT.RCPT == false" } },
    { key = "e_acctRcptWait", kind = "step", path = "ACCT.RCPT_H", min = 1, max = 8, step = 1, reads = { "aic_account.lua", "tonumber(A.ACCT.RCPT_H)" } },
    { key = "e_inKindOn", kind = "bool", md = "inkind", mdDef = 1, reads = { "aic_contracts.xml", "Toggles.$inkind else 1) == 1" } },
    { key = "e_inKindShare", kind = "choice", md = "ikshare", mdDef = 50, vals = { 25, 50, 75 }, reads = { "aic_contracts.xml", "Toggles.$ikshare else 50" } },
    { key = "e_inKindHold", kind = "step", md = "ikhours", mdDef = 6, min = 2, max = 12, step = 2, reads = { "aic_contracts.xml", "Toggles.$ikhours else 6" } },
    -- #892 LOANS (aic_loans.lua): who lends, how much of its reserve, at what rate, for how long, and what a default costs
    { key = "e_loanOn", kind = "bool", path = "LOAN.ON", reads = { "aic_loans.lua", "A.LOAN.ON == false" } },
    { key = "e_loanWho", kind = "choice", path = "LOAN.WHO", vals = { 1, 2, 3 }, reads = { "aic_loans.lua", "tonumber(A.LOAN.WHO)" } },
    { key = "e_loanShare", kind = "step", path = "LOAN.SHARE", min = 10, max = 50, step = 5, reads = { "aic_loans.lua", "tonumber(A.LOAN.SHARE)" } },
    { key = "e_loanRate", kind = "choice", path = "LOAN.RATE", vals = { 0.5, 1, 1.5 }, reads = { "aic_loans.lua", "tonumber(A.LOAN.RATE)" } },
    { key = "e_loanTerm", kind = "choice", path = "LOAN.TERM_MAX", vals = { 12, 24, 48 }, reads = { "aic_loans.lua", "tonumber(A.LOAN.TERM_MAX)" } },   -- the terms a lender writes (no 36)
    { key = "e_loanPeriod", kind = "step", path = "LOAN.PERIOD_H", min = 1, max = 12, step = 1, reads = { "aic_loans.lua", "tonumber(A.LOAN.PERIOD_H)" } },
    { key = "e_loanMisses", kind = "step", path = "LOAN.MISSES", min = 1, max = 4, step = 1, reads = { "aic_loans.lua", "tonumber(A.LOAN.MISSES)" } },
    { key = "e_loanMax", kind = "step", path = "LOAN.MAX", min = 1, max = 5, step = 1, reads = { "aic_loans.lua", "tonumber(A.LOAN.MAX)" } },
    { key = "e_loanDefault", kind = "choice", path = "LOAN.DEFAULT", vals = { 1, 2, 3 }, reads = { "aic_loans.lua", "tonumber(A.LOAN.DEFAULT)" } },
    { key = "e_loanHear", kind = "choice", path = "LOAN.HEAR", vals = { 1, 2, 3 }, reads = { "aic_loans.lua", "tonumber(A.LOAN.HEAR)" } },
    { key = "e_loanLoss", kind = "step", path = "LOAN.LOSS_H", min = 24, max = 168, step = 24, reads = { "aic_loans.lua", "tonumber(A.LOAN.LOSS_H)" } },
    -- #896 INSPECTIONS (aic_inspect.lua): the talk switch is MD's (the conversations.xml diff reads it); the officer's patience, his look-away, his call-in
    { key = "e_inspTalk", kind = "bool", md = "insp", mdDef = 1, reads = { "conversations.xml", "Toggles.$insp != 0" } },
    { key = "e_inspPatience", kind = "step", path = "INSPECT.PATIENCE", min = 2, max = 6, step = 1, reads = { "aic_inspect.lua", "patience = tonumber(A.INSPECT.PATIENCE)" } },
    { key = "e_inspLookAway", kind = "bool", path = "INSPECT.LOOKAWAY", reads = { "aic_inspect.lua", "lookaway = A.INSPECT.LOOKAWAY ~= false" } },
    { key = "e_inspSeize", kind = "bool", path = "INSPECT.SEIZE", reads = { "aic_inspect.lua", "seize = A.INSPECT.SEIZE ~= false" } },
    -- #895 TRADE WAR (aic_tradewar.lua, S1): the enemy's shipping lanes as council facts. OFF (the default until raids are proven
    -- live, R8) scans nothing and stands every raid down at once. The other seven rows ship with their slices (S2-S4).
    { key = "e_twRaids", kind = "bool", path = "TW.ON",
      put = function(v) if type(A.TW) ~= "table" then return false end
                        A.TW.ON = v
                        if v == false and A.TradeWarOff then pcall(A.TradeWarOff, "setting") end
                        return true end,
      reads = { "aic_tradewar.lua", "if A.TW.ON ~= true then return 0 end", "if A.TW.ON ~= true then return \"\", 0 end" } },
    { key = "e_twReach", kind = "choice", path = "TW.REACH", vals = { 1, 2, 3 }, reads = { "aic_tradewar.lua", "reach = tonumber(A.TW.REACH)" } },
    -- MILITARY
    { key = "m_confirm", kind = "bool", path = "CONFIRM_ON", need = "PayloadDestructive", reads = { "aic_confirm.lua", "AI_Influence.CONFIRM_ON == false" } },
    { key = "m_orderHints", kind = "bool", path = "ORDER_LITERAL_HINTS", reads = { "aic_uix.lua", "AI_Influence.ORDER_LITERAL_HINTS == false" } },   -- batch110
    { key = "m_orderNow", kind = "bool", path = "ORDER_NOW_EACH", need = "OrderNowNote", reads = { "aic_orders.lua", "AI_Influence.ORDER_NOW_EACH == true" } },   -- batch103
    -- C-ORD-01 raw command recovery is independent of literal quantities and open refusal.
    { key = "m_errand", kind = "choice", path = "COURIER.errand", vals = { 1, 0 }, reads = { "aic_courier.lua", "tonumber(A.COURIER.errand) == 0" } },   -- CLAUDE (Codex paused) 629
    { key = "m_courierHome", kind = "choice", md = "courierhome", mdDef = 1, vals = { 1, 0 },
      reads = { "ai_influence_conversation.xml", "Toggles.$courierhome else 1) == 1" } },   -- CLAUDE 716 for CODEX DEC-194
    { key = "m_orderRecovery", kind = "bool", path = "ORDER_COMMAND_RECOVERY", need = "OrderCommandRecoveryOn", reads = { "aic_truthclass.lua", "A.ORDER_COMMAND_RECOVERY == true" } },
    -- #912 S7 an officer may refuse an order openly
    { key = "m_refuseOpen", kind = "bool", path = "REFUSE_OPEN", reads = { "aic_truthclass.lua", "A.REFUSE_OPEN == false" } },
    { key = "m_manualNeed", kind = "bool", path = "MANUAL.need", reads = { "aic_contracts.lua", "A.MANUAL.need == false" } },   -- #912 P5a
    { key = "m_manualMeaning", kind = "bool", path = "MANUAL.meaning", reads = { "aic_contracts.lua", "A.MANUAL.meaning == true" } },   -- #912 R3
    { key = "m_sitrepWindow", kind = "choice", path = "SA_CFG.consWindow", vals = { 300, 420, 900, 1800 }, reads = { "aic_sa.lua", "A.SA_CFG.consWindow or A.SA_CFG.cool" } },   -- REPORTS R3b
    { key = "m_authChain", kind = "choice", path = "AUTH.byChain", vals = { 1, 0 }, reads = { "aic_mandate.lua", "tonumber(A.AUTH.byChain) ~= 1" } },   -- AUTH-AC-1
    { key = "m_authMission", kind = "choice", path = "AUTH.mission", vals = { 1, 0 }, reads = { "aic_mandate.lua", "tonumber(A.AUTH.mission) == 1" } },   -- AUTH-AC-2
    { key = "m_reform", kind = "choice", md = "reform", mdDef = 1, vals = { 1, 2, 0 }, reads = { "aic_opord_execution.xml", "Toggles.$reform else 1\"/>" } },   -- D12-a/b, D12-b2 ASK EACH TIME
    { key = "m_reformKeep", kind = "bool", md = "reformkeep", mdDef = 0, reads = { "ai_influence_combat.xml", "Toggles.$reformkeep else 0) != 1" } },   -- D12-a
    { key = "m_resume", kind = "bool", md = "resume", mdDef = 1, reads = { "ai_influence_combat.xml", "Toggles.$resume else 1) != 0" } },   -- D12-c (corrected: a suspension is not an end)
    { key = "m_contactFrom", kind = "bool", md = "crfrom", mdDef = 1, reads = { "ai_influence_combat.xml", "Toggles.$crfrom else 1) == 1" } },   -- REPORTS R4
    { key = "m_stall", kind = "choice", path = "MANDATE_STALL", vals = { 2, 1, 0 }, reads = { "aic_mandate.lua", "tonumber(AI_Influence.MANDATE_STALL)" } },   -- CLAUDE 576
    { key = "m_bypass", kind = "choice", path = "BYPASS.mode", vals = { 2, 1, 0 }, reads = { "aic_bypass.lua", "tonumber(A.BYPASS.mode)" } },   -- CLAUDE 587 RANK-STYLE-1 part 2
    { key = "m_lossBoard", kind = "choice", path = "LOSSARC.board", vals = { 1, 0 }, reads = { "aic_lossarc.lua", "tonumber(A.LOSSARC.board) == 0" } },   -- CLAUDE 572 LOSS-ARC-1 beat 2
    { key = "m_lossCall", kind = "choice", path = "LOSSARC.call", vals = { 1, 0 }, reads = { "aic_lossarc.lua", "tonumber(A.LOSSARC.call) == 0" } },   -- CLAUDE 571 LOSS-ARC-1 beat 1
    { key = "m_lossWarn", kind = "choice", path = "LOSSARC.warnHours", vals = { 12, 3, 48, 0 }, reads = { "aic_lossarc.lua", "tonumber(A.LOSSARC.warnHours)" } },   -- CLAUDE 568 LOSS-ARC-1
    { key = "m_memorial", kind = "choice", path = "LOSSARC.files", vals = { 1, 0 }, reads = { "aic_corps_boardui.lua", "tonumber(A.LOSSARC and A.LOSSARC.files) ~= 0" } },   -- CLAUDE (Codex paused) 616 UI-CANVAS-19
    { key = "m_reportChain", kind = "bool", path = "REPORTS_BY_CHAIN", reads = { "aic_reports.lua", "AI_Influence.REPORTS_BY_CHAIN == false" } },   -- REPORTS R2
    { key = "m_manualMeaningNew", kind = "bool", path = "MANUAL.meaningNew", reads = { "aic_contracts.lua", "A.MANUAL.meaningNew == false" } },   -- #912 R3c
    { key = "m_questions", kind = "choice", path = "ORDERS_ASK", need = "OrdersGroupBlock", vals = { 0, 1 }, reads = { "aic_reports.lua", "AI_Influence.ORDERS_ASK == 0" } },
    { key = "m_reportBy", kind = "choice", need = "OrdersGroupBlock", vals = { 0, 1 },
      get = function() return A.REPORT_BY_CALL and 1 or 0 end,
      put = function(v) A.REPORT_BY_CALL = (v == 1); return true end,
      reads = { "aic_reports.lua", "not AI_Influence.REPORT_BY_CALL" } },
    { key = "m_mandate", kind = "choice", path = "MANDATE_Q", need = "StaleBlock", vals = { 0, 1, 2 }, reads = { "aic_mandate.lua", "tonumber(AI_Influence.MANDATE_Q)" } },
    { key = "m_actAlone", kind = "bool", path = "CONF.ALONE", reads = { "aic_confidence.lua", "A.CONF.ALONE == false" } },
    -- FX1 field experience: MD's (md/ai_influence_combat.xml Fx_credit reads the Toggles)
    { key = "m_fx", kind = "bool", md = "fx", mdDef = 1, reads = { "ai_influence_combat.xml", "md.ai_influence_backend.Toggles.$fx != 0" } },
    { key = "m_fxRate", kind = "step", md = "fxrate", mdDef = 2, min = 1, max = 8, step = 1, reads = { "ai_influence_combat.xml", "Toggles.$fxrate" } },
    { key = "m_fxCap", kind = "step", md = "fxcap", mdDef = 6, min = 1, max = 15, step = 1, reads = { "ai_influence_combat.xml", "Toggles.$fxcap" } },
    { key = "m_fxNote", kind = "bool", md = "fxnote", mdDef = 1, reads = { "ai_influence_combat.xml", "md.ai_influence_backend.Toggles.$fxnote != 0" } },
    { key = "m_fxHold", kind = "bool", md = "fxhold", mdDef = 0, reads = { "ai_influence_combat.xml", "md.ai_influence_backend.Toggles.$fxhold == 1" } },   -- FX-Q1
    { key = "m_exam", kind = "bool", path = "EXAM.on", reads = { "aic_exam.lua", "A.EXAM.on ~= false" } },   -- CLAUDE EXAM-1
    { key = "m_examPass", kind = "choice", path = "EXAM.pass", vals = { 60, 70, 50 }, reads = { "aic_exam.lua", "tonumber(A.EXAM.pass)" } },   -- CLAUDE EXAM-1
    { key = "m_examKeep", kind = "choice", path = "EXAM.keep", vals = { 5, 10 }, reads = { "aic_exam.lua", "tonumber(A.EXAM.keep) == 10" } },   -- CLAUDE EXAM-1
    { key = "m_schoolReview", kind = "bool", path = "SCHOOL.review", reads = { "aic_school.lua", "A.SCHOOL.review ~= false" } },   -- CLAUDE EXAM-1 S2
    { key = "o_voice", kind = "choice", path = "VOICE.mode", vals = { 2, 1, 0 }, reads = { "aic_voice.lua", "if not A.VoiceWanted(msg.family, A.VOICE.mode) then" } },   -- CLAUDE VOICE-ALL V1
    { key = "o_voiceRecord", kind = "bool", path = "VOICE.record", reads = { "aic_voice.lua", "A.VOICE.record ~= false" } },   -- CLAUDE VOICE-ALL V1 (ledger VOICE-RECORD)
    { key = "o_voiceRoutine", kind = "choice", path = "VOICE.routine", vals = { 1, 0 }, reads = { "aic_sa.lua", 'return A.TuneGet("o_voiceRoutine")' } },   -- CLAUDE V4 pairing (Codex's routine SITREP producer)
    { key = "m_examKind", kind = "choice", path = "EXAM.kind", vals = { 1, 2 }, reads = { "aic_exam_battle.lua", "if tonumber(A.EXAM.kind) == 2 or not A.BattleNew then return \"grid\" end" } },   -- CLAUDE EXAM-2 S1b
    { key = "m_examPrep", kind = "choice", path = "EXAM.prep", vals = { 1, 2 }, reads = { "aic_exam_battle.lua", "return tonumber(A.EXAM.prep) ~= 2" } },   -- CLAUDE EXAM-2 S1d
    { key = "m_schoolPlaces", kind = "choice", path = "SCHOOL.places", vals = { 1, 2, 3 }, reads = { "aic_school_course.lua", "clamp(A.SCHOOL.places, 1, 1, 3)" } },   -- CLAUDE EXAM-1 S4a
    { key = "m_schoolExams", kind = "choice", path = "SCHOOL.exams", vals = { 2, 3, 4 }, reads = { "aic_school_course.lua", "clamp(tonumber(A.SCHOOL.exams), 2, 1, 4)" } },   -- CLAUDE EXAM-1 S4a
    { key = "m_schoolAttempts", kind = "choice", path = "SCHOOL.attempts", vals = { 3, 6, 2 }, reads = { "aic_school_course.lua", "clamp(tonumber(A.SCHOOL.attempts), 3, 1, 6)" } },   -- CLAUDE EXAM-1 S4a
    { key = "m_proteges", kind = "step", path = "MENTOR.MAXP", min = 0, max = 5, step = 1, reads = { "aic_mentor.lua", "n >= A.MENTOR.MAXP" } },
    { key = "m_promoRegs", kind = "bool", path = "PROMO_GATE", need = "HonoursGuide", nilOn = true, reads = { "aic_honours.lua", "AI_Influence.PROMO_GATE == false" } },
    { key = "m_armament", kind = "choice", md = "armament", mdDef = 2, vals = { 0, 1, 2 }, reads = { "ai_influence_combat.xml", "Toggles.$armament" } },
    { key = "m_merit", kind = "choice", need = "MeritNext", vals = { 0, 1 },
      get = function() return A.MERIT_AUTO and 1 or 0 end,
      put = function(v) A.MERIT_AUTO = (v == 1); return true end,
      reads = { "aic_rank.lua", "if AI_Influence.MERIT_AUTO and not meritOnly then" } },   -- CODEX DEC-221: officer review in merit-only mode
    { key = "m_meritN", kind = "step", path = "MERIT_PER_RANK", need = "MeritNext", min = 1, max = 5, step = 1, reads = { "aic_rank.lua", "tonumber(AI_Influence.MERIT_PER_RANK)" } },
    { key = "m_appoint", kind = "bool", path = "APPOINT_REVIEWS", need = "AppointTick", reads = { "aic_appoint.lua", "A.APPOINT_REVIEWS == false" } },
    { key = "m_rankStyle", kind = "choice", path = "RANK_STYLE", vals = { 1, 2, 3 }, reads = { "aic_rank.lua", "tonumber(mode or AI_Influence.RANK_STYLE)" } },   -- CLAUDE 580 RANK-STYLE-1
    { key = "m_actingCmd", kind = "bool", path = "RANK_ACTING_CMD", reads = { "aic_rank.lua", "AI_Influence.RANK_ACTING_CMD == false" } },   -- D13 SPEC-AUTH-01
    { key = "m_postScale", kind = "choice", path = "RANK_POST_SCALE", vals = { 1, 1.5, 2, 0 }, reads = { "aic_rank.lua", "tonumber(AI_Influence.RANK_POST_SCALE)" } },   -- D14 SPEC-AUTH-01
    { key = "m_rankOnce", kind = "bool", path = "RANK_ONCE", reads = { "aic_rank.lua", "AI_Influence.RANK_ONCE == false" } },   -- SPEC-AUTH-01 s16
    { key = "o_sitSelect", kind = "choice", path = "SITUATION_SELECT", vals = { 0, 1 }, reads = { "aic_mode_news.lua", "tonumber(A.SITUATION_SELECT)" } },   -- #912 C5b
    { key = "m_absentPass", kind = "bool", path = "CORPS_ABSENT_PASS", need = "CorpsAbsent", reads = { "aic_corps.lua", "AI_Influence.CORPS_ABSENT_PASS ~= false" } },   -- #133
    { key = "m_ordersPage", kind = "choice", path = "CORPS_ORDERS_PAGE_SIZE", vals = { 5, 10, 20 }, reads = { "aic_corps_boardui.lua", "tonumber(A.CORPS_ORDERS_PAGE_SIZE)" } },   -- COR-11
    { key = "m_missingHold", kind = "choice", path = "CORPS_MISSING_HOLD", vals = { 3, 7, 1, 0 }, reads = { "aic_whereabouts.lua", "tonumber(A.CORPS_MISSING_HOLD) or 3" } },   -- #133
    { key = "m_keepActing", kind = "step", path = "CORPS_KEEP.DAYS", min = 5, max = 60, step = 5, off = true, reads = { "aic_corps_board.lua", "tonumber(A.CORPS_KEEP.DAYS)" } },   -- KEEP ACTING (Ken 2026-10-28)
    { key = "m_overRank", kind = "choice", path = "CORPS_OVERRANK.mode", vals = { 1, 0 }, reads = { "aic_appoint.lua", "if tonumber((A.CORPS_OVERRANK or {}).mode) == 0 then return 0 end" } },   -- CLAUDE OVER-RANK-1
    { key = "m_battlesKeep", kind = "step", path = "BATTLES_KEEP", need = "BattleParse", min = 10, max = 60, step = 10, reads = { "aic_battles.lua", "tonumber(AI_Influence.BATTLES_KEEP)", "> AI_Influence.BattlesKeepN()" } },
    { key = "m_boardLosses", kind = "step", path = "BOARD.LOSSES", min = 2, max = 6, step = 1, off = true, reads = { "aic_doctrine.lua", "AI_Influence.BOARD.LOSSES" } },
    { key = "m_roeHits", kind = "step", path = "ROE.HITS", min = 1, max = 6, step = 1, reads = { "aic_roe.lua", ">= A.ROE.HITS" } },
    { key = "m_clearOn", kind = "bool", path = "CLEAR.on", reads = { "aic_clearance.lua", "A.CLEAR.on ~= false" } },   -- CL1
    { key = "m_clearShow", kind = "bool", path = "CLEAR.showRecords", reads = { "aic_clearance.lua", "A.CLEAR.showRecords ~= false" } },   -- CL5 personnel visibility
    { key = "m_clearDuties", kind = "bool", path = "CLEAR.duties", reads = { "aic_clearance.lua", "A.CLEAR.duties ~= false" } },   -- CL6 shared-report access
    { key = "m_clearForeign", kind = "choice", path = "CLEAR.foreign", vals = { 0, 1, 2 }, reads = { "aic_clearance.lua", "A.CLEAR.foreign" } },
    { key = "m_clearMode", kind = "choice", path = "CLEAR.mode", vals = { 1, 2, 3 }, reads = { "aic_clearance.lua", "tonumber(A.CLEAR.mode)" } },   -- CL2
    { key = "m_clearScreenH", kind = "choice", path = "CLEAR.screenH", vals = { 2, 6, 12, 24 }, reads = { "aic_clearance.lua", "tonumber(A.CLEAR.screenH)" } },   -- CL2
    { key = "m_inherit", kind = "step", path = "INHERIT.CHAIN_DEPTH", min = 0, max = 3, step = 1, reads = { "aic_inherit.lua", "A.INHERIT.CHAIN_DEPTH)" } },
    { key = "m_docTrial", kind = "bool", path = "DOCTRINE_TRIAL", need = "DoctrineTally", reads = { "aic_mandate.lua", "AI_Influence.DOCTRINE_TRIAL ~= false" } },
    { key = "m_distress", kind = "bool", md = "aid", mdDef = 1, reads = { "ai_influence_chat.xml", "Toggles.$aid != 0" } },
    { key = "m_requests", kind = "step", path = "MILREQ.QCAP", min = 1, max = 8, step = 1, off = true, reads = { "aic_milreq.lua", "pending >= AI_Influence.MILREQ.QCAP" } },
    -- #766e the front: how long it stays open (named battles and distress calls alike) and the most ships one decision sends
    -- (Strat_reinforce reads the number the council's decision carries: param max, clamped 1..12 there)
    { key = "m_frontH", kind = "choice", path = "STRAT_REINFORCE.frontH", vals = { 12, 24, 48 }, reads = { "aic_strategy.lua", "AI_Influence.StratFront(battles, fac, g, now, rc.frontH)" } },
    { key = "m_frontShips", kind = "choice", path = "STRAT_REINFORCE.maxShips", vals = { 3, 6, 10 }, reads = { "aic_strategy.lua", "max = AI_Influence.STRAT_REINFORCE.maxShips", "\"send up to \" .. AI_Influence.STRAT_REINFORCE.maxShips" } },
    -- #84 fighters in the fronts' watch (md/aic_fronts.xml Front_watch: S ships join the group only with it ON - the cost; ON by
    -- default since the #84 review: most of a war's losses are fighters)
    { key = "m_frontS", kind = "bool", md = "frontS", mdDef = 1, reads = { "aic_fronts.xml", "Toggles.$frontS != 0" } },
    { key = "m_npcAct", kind = "bool", path = "NPC_AUTONOMY", need = "SendDirectChat", reads = { "aic_uix.lua", "AI_Influence.NPC_AUTONOMY == false" } },
    { key = "m_ecoStayOut", kind = "bool", path = "ECO_STAYOUT", need = "DropEconomyAttack", reads = { "aic_mode_auto.lua", "A.ECO_STAYOUT == false" } },   -- GH #121
    { key = "m_npcRefusalKeep", kind = "bool", path = "NPC_REFUSAL_KEEP", need = "DropEconomyAttack", reads = { "aic_uix.lua", "AI_Influence.NPC_REFUSAL_KEEP ~= false" } },   -- GH #121
    { key = "m_force", kind = "choice", path = "FACFORCE.MODE", vals = { 0, 1, 2 }, reads = { "aic_facforce.lua", "tonumber(C.MODE)" } },
    { key = "m_forceShips", kind = "step", path = "FACFORCE.CAP", min = 1, max = 6, step = 1, reads = { "aic_uix.lua", "(AI_Influence.FACFORCE or {}).CAP" } },
    { key = "m_defect", kind = "bool", path = "DEFECT_ON", need = "DndTurnCheck", reads = { "aic_uix.lua", "AI_Influence.DEFECT_ON ~= false" } },
    { key = "m_enemyAgents", kind = "step", path = "AIESP.PLAYER_AGENTS", min = 0, max = 4, step = 1, reads = { "aic_spydecide.lua", "A.AIESP.PLAYER_AGENTS" } },
    -- POLITICAL
    { key = "p_offerTtl", kind = "step", path = "STRAT_OFFER_TTL", need = "StratParse", min = 6 * 3600, max = 48 * 3600, step = 6 * 3600, reads = { "aic_assoc.lua", "A.STRAT_OFFER_TTL" } },
    { key = "p_petition", kind = "bool", path = "PETITION.on", reads = { "aic_petitions.lua", "A.PETITION.on ~= false" } },   -- CLAUDE REP-PETITION
    { key = "p_petitionWhen", kind = "choice", path = "PETITION.answer", vals = { 1, 2 }, reads = { "aic_petitions.lua", "tonumber(A.PETITION.answer) ~= 2" } },   -- CLAUDE REP-PETITION
    { key = "p_petitionOpen", kind = "choice", path = "PETITION.open", vals = { 1, 3 }, reads = { "aic_petitions.lua", "(tonumber(A.PETITION.open) == 3)" } },   -- CLAUDE REP-PETITION
    { key = "p_rivalDoc", kind = "choice", path = "DOCB.rival", vals = { 1, 2 }, reads = { "aic_doctrine_board.lua", "local always = tonumber(mode) == 2" } },   -- CLAUDE #104 part 3
    { key = "p_petitionCarry", kind = "choice", path = "PETITION.carry", vals = { 1, 2, 3 }, reads = { "aic_petitions.lua", "tonumber(A.PETITION.carry) or 1" } },   -- CLAUDE DEC-133
    { key = "p_amountMax", kind = "step", path = "STRAT_AMOUNT.max", min = 5000000, max = 50000000, step = 5000000, reads = { "aic_strategy.lua", "AI_Influence.STRAT_AMOUNT.max" } },
    -- #904 R1/R3 realm conditions: war-weariness on/off and its pace (aic_conditions.lua reads both where it counts)
    { key = "p_warWeary", kind = "bool", path = "CONDITIONS.ON", reads = { "aic_conditions.lua", "A.CONDITIONS.ON == false" } },
    { key = "p_councilVoice", kind = "choice", path = "COUNCIL_VOICE", vals = { 1, 0 }, reads = { "aic_strategy.lua", "if tonumber(AI_Influence.COUNCIL_VOICE) == 0 then return nil end" } },   -- CLAUDE 542 DEAD-WORLD E
    { key = "p_councilBluff", kind = "bool", path = "COUNCIL_BLUFF", reads = { "aic_strategy.lua", "AI_Influence.COUNCIL_BLUFF ~= false" } },   -- C-BLUFF-1
    { key = "p_councilMoves", kind = "choice", path = "COUNCIL_MOVES", vals = { 1, 2 }, reads = { "aic_strategy.lua", "tonumber(AI_Influence.COUNCIL_MOVES) == 2" } },   -- #912 C5f-1
    -- CLAUDE (Gemini offline) build 995 (#179): realms blockade their richest sector - SHUT OUT ANYONE (2) / RIVALS ONLY (1) / OFF (0)
    { key = "p_blockade", kind = "choice", path = "BLOCKADE.mode", vals = { 2, 1, 0 }, reads = { "aic_strategy.lua", "tonumber(AI_Influence.BLOCKADE.mode)" } },
    { key = "p_warWearyPace", kind = "choice", path = "CONDITIONS.PACE", vals = { 0.5, 1, 2 }, reads = { "aic_conditions.lua", "tonumber(A.CONDITIONS.PACE)" } },
    { key = "p_talks", kind = "bool", path = "DIPLO_TALKS", need = "DiploAnalyze", reads = { "aic_uix.lua", "AI_Influence.DIPLO_TALKS == false" } },
    { key = "p_peaceTerms", kind = "bool", path = "PEACEPAY.terms", reads = { "aic_peacepay.lua", "A.PEACEPAY.terms == false" } },   -- CLAUDE PEACE-1 s2
    -- CLAUDE build 1069 (#191 S2): escort charters - Gemini's contract; OFF cancels every charter, PLAYER ONLY ends realms' own hires
    { key = "p_escortCharter", kind = "choice", path = "ESCORT.mode", vals = { 2, 1, 0 }, need = "EscortOffer",
      put = function(v) return AI_Influence.EscortSetMode(v) end,
      reads = { "aic_escort.lua", "A.ESCORT.mode" } },
    -- CLAUDE build 1071 (#192 S2): safe-passage agreements - Gemini's contract; OFF ends every pass, REALMS ONLY ends pirate truces
    { key = "p_safePassage", kind = "choice", path = "SAFEPASS.mode", vals = { 2, 1, 0 }, need = "SafePassGrant",
      put = function(v) return AI_Influence.SafePassSetMode(v) end,
      reads = { "aic_safepass.lua", "A.SAFEPASS.mode" } },
    { key = "p_ceasefire", kind = "bool", path = "PEACEPAY.cease", reads = { "aic_peacepay.lua", "A.PEACEPAY.cease == false" } },   -- CLAUDE PEACE-1 s3
    { key = "p_allyDef", kind = "choice", path = "ALLY_DEF.mode", vals = { 1, 2, 0 }, reads = { "aic_aid.lua", "tonumber(A.ALLY_DEF and A.ALLY_DEF.mode) or 1" } },   -- CLAUDE SPEC-ALLY-DEFENCE-1 (Gemini 8005027a)
    { key = "p_repar", kind = "step", md = "repar", mdDef = 300000, min = 100000, max = 1000000, step = 100000, reads = { "ai_influence_galaxynews.xml", "Toggles.$repar" } },
    { key = "p_dynEvents", kind = "choice", path = "DYN_EVERY", need = "DynEventTick", vals = { 0, 36, 18 }, reads = { "aic_uix.lua", "tonumber(AI_Influence.DYN_EVERY)" } },
    { key = "p_politics", kind = "bool", md = "pol", mdDef = 1,
      set = function(on) pcall(function() AddUITriggeredEvent("ai_influence", on and "pol_on" or "pol_off", {}) end) end,
      reads = { "aic_politics.xml", "control=\"'pol_off'\"" } },
    { key = "p_revolt", kind = "step", path = "ESTATES.REVOLT", min = 50, max = 95, step = 5, off = true, reads = { "aic_estates.lua", "C.REVOLT > 0 and tension >= C.REVOLT" } },
    { key = "p_aiProtect", kind = "bool", path = "ASSOC.AI_OFFERS", reads = { "aic_assoc.lua", "A.ASSOC.AI_OFFERS ~= false" } },
    { key = "p_voices", kind = "step", path = "PEOPLE.VOICES", min = 0, max = 5, step = 1, reads = { "aic_people.lua", "(n or A.PEOPLE.VOICES)" } },
    -- NONMIL-1 (Ken 2026-11-07 "The court"): voices on every move about you, or protection and peace only (as before)
    { key = "p_voiceMoves", kind = "choice", path = "PEOPLE.MOVES", vals = { "all", "protect" }, reads = { "aic_people.lua", 'A.PEOPLE.MOVES ~= "protect"' } },
    { key = "p_agents", kind = "step", path = "AIESP.MAX_AGENTS", min = 2, max = 12, step = 1, reads = { "aic_spydecide.lua", "A.AIESP.MAX_AGENTS" } },
    { key = "p_sight", kind = "bool", path = "CLEAR.sight", reads = { "aic_clearance.lua", "A.CLEAR.sight ~= false" } },   -- CL1
    { key = "p_agentTerm", kind = "choice", path = "SPYDEC_CFG.defHours", vals = { 24, 48, 96, 168 }, reads = { "aic_spydecide.lua", "CFG.defHours" } },
    { key = "p_restless", kind = "choice", path = "GALAXY.restless", vals = { 1, 2, 3 }, reads = { "aic_spydecide.lua", "A.GALAXY_REST_H[tonumber(A.GALAXY.restless) or 2]" } },   -- CLAUDE PASSIVE-GALAXY (2)
    { key = "p_heatBurn", kind = "step", path = "AIESP.HEAT_BURN", min = 5, max = 30, step = 5, reads = { "aic_aiespionage.lua", "tonumber(AI_Influence.AIESP.HEAT_BURN)" } },
    { key = "p_falseIntel", kind = "bool", path = "FALSE_INTEL_ON", need = "MintFalseIntel", reads = { "aic_uix.lua", "AI_Influence.FALSE_INTEL_ON ~= false" } },
    { key = "p_intelMarket", kind = "bool", path = "MARKET.ON", reads = { "aic_aiespionage.lua", "M.ON == false" } },
    -- SPEC-BLUFF-01 G1 (aic_replygate.lua): a claimed authority, the items that wait for the dice
    { key = "p_bluffAuth", kind = "bool", path = "BLUFF_AUTH", need = "BluffAuthorityRead", reads = { "aic_replygate.lua", "A.BLUFF_AUTH == false" } },
    { key = "p_bluffReports", kind = "bool", path = "BLUFF_REPORTS", need = "BluffReportSelect", reads = { "aic_replygate.lua", "A.BLUFF_REPORTS == false" } },
    { key = "p_bluffBand", kind = "choice", path = "BLUFF_BAND", need = "BluffMeritBonus", vals = { 10, 0, -10 }, reads = { "aic_replygate.lua", "tonumber(A.BLUFF_BAND)" } },
    { key = "p_itemGate", kind = "bool", path = "ITEM_GATE", need = "ItemHold", reads = { "aic_replygate.lua", "A.ITEM_GATE == false" } },
    { key = "p_bluffEmpty", kind = "choice", path = "BLUFF_EMPTY", need = "BluffEmptyReceipt", vals = { 1, 2, 0 }, reads = { "aic_replygate.lua", "tonumber(A.BLUFF_EMPTY) == 1" } },
    -- #898 GRIEVANCES (aic_harms.lua): what a realm remembers of what was done to it, and how its councils read it
    { key = "p_harmsOn", kind = "bool", path = "HARMS.ON", reads = { "aic_harms.lua", "H.ON == false" } },
    { key = "p_harmsKeep", kind = "choice", path = "HARMS.KEEP_H", vals = { 168, 336, 720 }, reads = { "aic_harms.lua", "local keep = tonumber(c.KEEP_H)" } },
    { key = "p_harmsCount", kind = "choice", path = "HARMS.CLASSES", vals = { 1, 2, 3 }, reads = { "aic_harms.lua", "rankC(h.c) > (tonumber(cfg.CLASSES) or 2)" } },
    { key = "p_harmsShown", kind = "step", path = "HARMS.BLOCK_LINES", min = 6, max = 12, step = 2, reads = { "aic_harms.lua", "tonumber(cfg.BLOCK_LINES)" } },
    { key = "p_warReasonH", kind = "choice", path = "HARMS.WAR_H", vals = { 24, 72, 168 }, reads = { "aic_harms.lua", "(tonumber(cfg.WAR_H) or 72) * 3600" } },
    { key = "p_harmsCall", kind = "choice", path = "HARMS.ENGAGE", vals = { 0, 4, 3, 2 }, reads = { "aic_harms.lua", "local min = tonumber(cfg.ENGAGE)" } },
    { key = "p_harmsYou", kind = "bool", path = "HARMS.YOU", reads = { "aic_harms.lua", "H.YOU == false" } },
    { key = "p_chainH", kind = "choice", path = "HARMS.CHAIN_H", vals = { 24, 72, 168 }, reads = { "aic_harms.lua", "(tonumber(cfg.CHAIN_H) or 72) * 3600" } },
    { key = "p_yardNews", kind = "choice", path = "HARMS.YARD_NEWS", vals = { 1, 2 }, reads = { "aic_harms.lua", "tonumber((view.cfg or {}).YARD_NEWS)" } },
    { key = "p_harmsCourier", kind = "choice", path = "HARMS.COURIER_H", vals = { 1, 2, 4, 8 }, reads = { "aic_harms.lua", "(tonumber(cfg.COURIER_H) or 2) * 3600" } },
    -- SOCIAL
    { key = "s_worldEvents", kind = "step", path = "WORLDEV_CAP", need = "AddWorldEvent", min = 10, max = 60, step = 10, reads = { "aic_uix.lua", "tonumber(AI_Influence.WORLDEV_CAP)" } },
    { key = "s_ground", kind = "bool", path = "GROUND.on", reads = { "aic_ground.lua", "A.GROUND.on == false" } },
    { key = "s_diceDiff", kind = "choice", path = "DND_DIFF", need = "DndChance", vals = { -10, 0, 10 }, reads = { "aic_uix.lua", "tonumber(AI_Influence.DND_DIFF)" } },
    { key = "s_rapport", kind = "step", path = "RAPPORT.CAP", min = 0, max = 50, step = 5, reads = { "aic_temper.lua", "t >= A.RAPPORT.CAP" } },
    { key = "s_bonds", kind = "choice", path = "BOND_SPEED", need = "AddBond", vals = { 0.5, 1, 1.5 }, reads = { "aic_uix.lua", "tonumber(AI_Influence.BOND_SPEED)" } },
    { key = "s_reachOut", kind = "choice", path = "INIT_MODE", need = "PickInitiativeCandidate", vals = { 0, 1, 2 }, reads = { "aic_uix.lua", "tonumber(AI_Influence.INIT_MODE)" } },
    { key = "s_reachWho", kind = "choice", path = "REACH.who", vals = { 1, 0 }, reads = { "aic_reachout.lua", "tonumber(A.REACH.who)" } },   -- CLAUDE 594 BL-PORT-1 slice 1
    { key = "s_reachAsk", kind = "choice", path = "REACH.ask", vals = { 1, 2, 0 }, reads = { "aic_reachout.lua", "tonumber(A.REACH.ask)" } },   -- CLAUDE (Codex paused) 612 REACH-2
    { key = "s_security", kind = "bool", path = "SECURITY_ON", need = "SendDirectChat", reads = { "aic_providers.lua", "AI_Influence.SECURITY_ON ~= false" } },
    { key = "s_messTalk", kind = "step", path = "GOSSIP.HEARERS", min = 1, max = 5, step = 1, off = true, reads = { "aic_gossip.lua", "max or A.GOSSIP.HEARERS" } },
    { key = "s_moments", kind = "choice", path = "MOMENTS_CFG.MODE", vals = { 0, 1, 2 }, reads = { "aic_moments.lua", "tonumber(A.MOMENTS_CFG.MODE)" } },
    { key = "s_momentRepeat", kind = "step", path = "MOMENTS_CFG.REPEAT_S", min = 300, max = 3600, step = 300, reads = { "aic_moments.lua", "< A.MOMENTS_CFG.REPEAT_S" } },
    { key = "s_eulogies", kind = "bool", path = "CORPS_EULOGY_ON", need = "CorpsEulogy", reads = { "aic_corps_voice.lua", "A.CORPS_EULOGY_ON == false" } },
    { key = "s_outbreaks", kind = "step", md = "plaguecap", mdDef = 6, min = 1, max = 10, step = 1, reads = { "ai_influence_chat.xml", "Toggles.$plaguecap" } },
    { key = "s_newsPace", kind = "choice", path = "NEWS_TRAVEL.pace", vals = { 0, 0.1, 0.25, 1 }, reads = { "aic_newstravel.lua", "tonumber(A.NEWS_TRAVEL.pace)" } },   -- #912 P3b
    { key = "s_recallSharp", kind = "bool", path = "RECALL.hybrid", reads = { "aic_recall.lua", "if not A.RECALL.hybrid then" } },   -- #912 P4a
    { key = "s_memOnce", kind = "bool", path = "MEM_ONCE", reads = { "aic_uix.lua", "if AI_Influence.MEM_ONCE == false then" } },   -- #912 C3 / #114
    -- #901 S1 THE PRESS (the NEWS tab as a newspaper)
    { key = "s_press", kind = "bool", path = "PRESS.paper", reads = { "aic_hub.lua", "P.paper == false" } },
    { key = "s_pressMast", kind = "choice", path = "PRESS.masthead", vals = { 1, 2 }, reads = { "aic_press_ui.lua", "(AI_Influence.PRESS or {}).masthead" } },
    { key = "s_pressTicker", kind = "bool", path = "PRESS.ticker", reads = { "aic_press_ui.lua", "(A.PRESS or {}).ticker ~= false" } },
    { key = "s_pressQuiet", kind = "step", path = "PRESS.quietH", min = 6, max = 72, step = 6, reads = { "aic_press_data.lua", "tonumber(P.quietH)" } },
    { key = "s_pressPlague", kind = "bool", path = "PRESS.plagueOne", reads = { "aic_press_data.lua", "P.plagueOne == false" } },
    { key = "s_pressThreads", kind = "step", path = "PRESS.maxThreads", min = 10, max = 60, step = 10, reads = { "aic_press_data.lua", "tonumber(P.maxThreads)" } },
    { key = "s_pressWeek", kind = "choice", path = "PRESS.weekDays", vals = { 1, 3, 7 }, reads = { "aic_press_data.lua", "tonumber(P.weekDays)" } },   -- CLAUDE PASSIVE-GALAXY (4)
    { key = "s_procPops", kind = "choice", path = "PROC.pops", vals = { 3, 2, 1, 0 }, reads = { "aic_hudstrip.lua", "A.PROC and A.PROC.pops" } },   -- CLAUDE NEWSPOP S1
    { key = "s_procWords", kind = "choice", path = "PROC.words", vals = { 1, 0 }, reads = { "aic_proclaim.lua", "if tonumber(A.PROC.words) == 0 or not A.Voice then" } },   -- CLAUDE NEWSPOP S1
    { key = "s_procOpens", kind = "choice", path = "PROC.opens", vals = { 1, 0 }, reads = { "aic_proclaim_card.lua", "A._proc.shownId, A.PROC.opens, A.PROC.pops" } },   -- CLAUDE NEWSPOP S2
    -- #912 S1 truth labels: how NPCs weigh what they are told (OFF = the old "everything is ground truth" rule)
    { key = "s_truthLabels", kind = "bool", path = "TRUTH.labels", reads = { "aic_truthclass.lua", "A.TRUTH.labels == false" } },
    -- #912 S2a invented news told as rumour (OFF = one list, as before)
    { key = "s_truthReports", kind = "bool", path = "TRUTH.reports", reads = { "aic_truthclass.lua", "A.TRUTH.reports ~= false" } },
    -- #912 S2d the character's lens (OFF = S2a as shipped) and how gullible the galaxy is (a shift on everyone's suspicion)
    -- #912 S2b how hard an invented galaxy event may press a council (FULL 100 = as before)
    { key = "p_dynPress", kind = "choice", path = "TRUTH.press", vals = { 0, 20, 40, 100 }, reads = { "aic_truthclass.lua", "tonumber(A.TRUTH.press)" } },
    -- #912 S2c diplomatic moves told in words (OFF = the raw token, as before)
    { key = "s_truthWords", kind = "bool", path = "TRUTH.words", reads = { "aic_truthclass.lua", "A.TRUTH.words == false" } },
    -- #912 S2e declared bluffs (OFF = the old absolutes) and the player's read on them (default OFF: Ken, 2026-10-28)
    { key = "s_bluff", kind = "bool", path = "TRUTH.bluff", reads = { "aic_truthclass.lua", "A.TRUTH.bluff ~= false" } },
    { key = "s_bluffLean", kind = "choice", path = "TRUTH.bluffLean", vals = { -15, 0, 15 }, reads = { "aic_truthclass.lua", "tonumber(A.TRUTH.bluffLean)" } },
    { key = "s_bluffRead", kind = "bool", path = "TRUTH.bluffRead", reads = { "aic_truthclass.lua", "A.TRUTH.bluffRead == true" } },
    -- #912 S4 his own guess is his impression (OFF = the old memory block)
    { key = "s_truthImpress", kind = "bool", path = "TRUTH.impress", reads = { "aic_truthclass.lua", "A.TRUTH.impress == false" } },
    -- CLAUDE SETUP-1 (DEC-103): HOUSE RULES ON*/OFF
    { key = "s_houseRules", kind = "bool", path = "WORLD.rulesOn", reads = { "aic_world.lua", "A.WORLD.rulesOn ~= false" } },
    -- CLAUDE SETUP-1 slice 3: the galaxy, WRITTEN DEFAULT* / YOURS / OFF
    { key = "s_galaxy", kind = "choice", path = "WORLD.galaxyMode", vals = { 1, 2, 3 }, reads = { "aic_world.lua", "A.WorldGalaxyText(A._world.st, A.WORLD.galaxyMode)" } },
    -- CLAUDE SETUP-1 slice 6: faction leaders, ON FIRST CONTACT* / ALL AT THE START / OFF
    { key = "p_leaders", kind = "choice", path = "WORLD.leadersMode", vals = { 1, 2, 3 }, reads = { "aic_world.lua", "tonumber(A.WORLD.leadersMode) == 3" } },
    -- CLAUDE SETUP-1 slice 5: who may know a secret, BY CLEARANCE* / NOBODY
    { key = "p_secrets", kind = "choice", path = "WORLD.secretsMode", vals = { 1, 2 }, reads = { "aic_world.lua", "tonumber(A.WORLD.secretsMode) == 2" } },
    { key = "p_secretsTrade", kind = "choice", path = "WORLD.secretsTrade", vals = { 1, 0 }, reads = { "aic_world.lua", "tonumber(A.WORLD.secretsTrade) ~= 0" } },   -- CLAUDE DEC-118
    -- CLAUDE SETUP-1 slice 4: your story spreads, AS WORD TRAVELS* / EVERYONE KNOWS IT / OFF
    { key = "s_cmdrStory", kind = "choice", path = "WORLD.cmdrMode", vals = { 1, 2, 3 }, reads = { "aic_world.lua", "A.WorldCmdrReach(fac, f, known, A._initIndex, A.WORLD.cmdrMode)" } },
    -- CLAUDE SETUP-1 slice 2: public facts and traditions in conversation, ON* / OFF
    { key = "s_worldLore", kind = "bool", path = "WORLD.loreOn", reads = { "aic_world.lua", "A.WORLD.loreOn ~= false" } },
    -- CLAUDE RELATIONSHIPS-1: officers know their ties in conversation, ON* / OFF
    { key = "s_officerTies", kind = "bool", path = "CORPS_TIES.on", reads = { "aic_corps_board.lua", "A.CORPS_TIES.on == false" } },
    -- CLAUDE COMPANION-1 #263: shared deeds (and your misdeeds) move bonds, ON* / OFF
    { key = "s_bondDeeds", kind = "bool", path = "DEEDS.on", reads = { "aic_deeds.lua", "A.DEEDS.on == false" } },
    { key = "s_bondCore", kind = "bool", path = "BONDCORE.on", reads = { "aic_bondcore.lua", "A.BONDCORE.on == false" } },
    { key = "s_memWords", kind = "bool", path = "MEMWORDS.on", reads = { "aic_memwords.lua", "A.MEMWORDS.on == false" } },   -- CLAUDE MEMORY-QUALITY-1 #272
    { key = "s_compSlots", kind = "choice", path = "COMPANION.slots", vals = { 3, 6, 10 }, reads = { "aic_companion.lua", "tonumber(A.COMPANION.slots)" } },   -- CLAUDE COMPANION-SHAPE-1 #265
    { key = "s_compStory", kind = "bool", path = "PAST.on", reads = { "aic_past.lua", "A.PAST.on == false" } },   -- CLAUDE COMPANION-SHAPE-1 #265 slice 2a
    { key = "s_romance", kind = "choice", path = "ROMANCE.mode", vals = { "talk", "both", "off" }, reads = { "aic_romance.lua", "s(A.ROMANCE.mode)" } },   -- CLAUDE SPEC-ROMANCE-1 #274
    { key = "s_romanceLeave", kind = "bool", path = "ROMANCE.leave", reads = { "aic_romance.lua", "A.ROMANCE.leave == false" } },   -- CLAUDE SPEC-ROMANCE-1 #275
    { key = "s_romanceWord", kind = "bool", path = "ROMANCE.word", reads = { "aic_romance.lua", "A.ROMANCE.word == false" } },   -- CLAUDE SPEC-ROMANCE-1 #275
    { key = "s_romancePref", kind = "bool", path = "ROMANCE.pref", reads = { "aic_romance.lua", "A.ROMANCE.pref == false" } },   -- CLAUDE SPEC-ROMANCE-1 #274
    { key = "s_private", kind = "choice", path = "PRIVATE.mode", vals = { "off", "openrouter", "own" }, reads = { "aic_private.lua", "local m = s(P.mode)" } },   -- CLAUDE SPEC-PRIVATE-1 #274
    { key = "s_privateModel", kind = "choice", path = "PRIVATE.pick", vals = { "deepseek", "minimax", "qwen", "venice" }, reads = { "aic_private.lua", "P.MODELS[s(P.pick)]" } },   -- CLAUDE SPEC-PRIVATE-1 #274 (1211)
    { key = "s_privateAfter", kind = "choice", path = "PRIVATE.after", vals = { "memory", "nothing" }, reads = { "aic_private.lua", 'P.after ~= "memory"' } },   -- CLAUDE SPEC-PRIVATE-1 #274 (1211)
    { key = "s_romancePace", kind = "choice", path = "ROMANCE.pace", vals = { "slow", "normal", "fast" }, reads = { "aic_romance.lua", "A.ROMANCE.PACE[s(A.ROMANCE.pace)]" } },   -- CLAUDE SPEC-ROMANCE-1 #274
    { key = "s_crewTies", kind = "bool", path = "SHIPMATES.ties", reads = { "aic_shipmates.lua", "A.SHIPMATES.ties == false" } },   -- CLAUDE SPEC-SHIPMATES-2 #273
    -- #912 S6 one length rule: how long a reply is
    { key = "s_replyLen", kind = "choice", path = "REPLY_LEN", vals = { 1, 2, 3 }, reads = { "aic_truthclass.lua", "tonumber(A.REPLY_LEN)" } },
    { key = "s_chanLook", kind = "choice", path = "CHAN.look", vals = { 1, 2 }, reads = { "aic_menu.lua", "_chanA.CHAN.look ~= 2" } },
    { key = "s_chanRecord", kind = "choice", path = "CHAN.record", vals = { 1, 2 }, reads = { "aic_menu.lua", "_chanA.CHAN.record ~= 2" } },
    { key = "s_chanFill", kind = "choice", path = "CHAN.fill", vals = { 1, 2 }, reads = { "aic_chan.lua", "(A.CHAN and A.CHAN.fill) == 2" } },
    { key = "s_chanNum", kind = "bool", path = "CHAN.num", reads = { "aic_chan.lua", "(A.CHAN and A.CHAN.num) == false" } },   -- UI-16
    { key = "s_truthLens", kind = "bool", path = "TRUTH.lens", reads = { "aic_truthclass.lua", "A.TRUTH.lens == false" } },
    -- #912 S2d the belief roll (OFF = the written lens alone)
    { key = "s_truthRoll", kind = "bool", path = "TRUTH.roll", reads = { "aic_truthclass.lua", "A.TRUTH.roll ~= false" } },
    { key = "s_truthLean", kind = "choice", path = "TRUTH.lean", vals = { -3, 0, 3 }, reads = { "aic_truthclass.lua", "tonumber(A.TRUTH.lean)" } },
    -- OTHER
    -- CLAUDE LOCAL-ADDR-1 (Ken 2026-11-16): PLAYER2 or YOUR OWN SERVER at a typed address; a save's OLLAMA/KOBOLDCPP still reads and runs
    { key = "o_backend", kind = "choice", need = "LocalUseServer", vals = { "player2", "custom", "openrouter" }, own = true,   -- + OPENROUTER-1
      get = function() return tostring(A.backendProvider or "player2") end,
      put = function(v) if A.ConnSet then return A.ConnSet(v) end return A.LocalUseServer(v == "custom") end,
      reads = { "aic_uix.lua", "AI_Influence.backendProvider or \"player2\"" } },
    { key = "o_localAddress", kind = "text", path = "LOCAL.address", need = "LocalSetAddress",
      clean = function(v) return A.LocalAddressClean and A.LocalAddressClean(v) end,
      put = function(v) return A.LocalSetAddress(v) end, reads = { "aic_local.lua", "base = A.LOCAL.address" } },   -- CLAUDE LOCAL-ADDR-1
    { key = "o_localModel", kind = "text", path = "LOCAL.model", need = "LocalSetModel",
      clean = function(v) return A.LocalModelClean and A.LocalModelClean(v) end,
      put = function(v) return A.LocalSetModel(v) end, reads = { "aic_local.lua", "model = A.LOCAL.model" } },   -- CLAUDE LOCAL-ADDR-1
    -- RU localization: the language instruction added to the system message of every request (aic_langprompt.lua)
    { key = "o_langPrompt", kind = "text", path = "LANG_PROMPT.text", need = "LangPromptSet",
      clean = function(v) return A.LangPromptClean and A.LangPromptClean(v) end,
      put = function(v) return A.LangPromptSet(v) end, reads = { "aic_langprompt.lua", "A.LANG_PROMPT.text" } },
    { key = "o_layer_talk", kind = "text", path = "LAYER_MODEL.talk", need = "LayerRoute",   -- CLAUDE LAYERS-1
      clean = function(v) return A.LayerModelClean and A.LayerModelClean(v) end, reads = { "aic_layers.lua", "local m = A.LAYER_MODEL[layer]" } },
    { key = "o_effort_talk", kind = "choice", path = "LAYER_EFFORT.talk", vals = { "auto", "low", "medium", "high" }, need = "LayerRoute", reads = { "aic_layers.lua", "local e = A.LAYER_EFFORT[layer]" } },   -- CLAUDE LAYERS-1 P1b
    { key = "o_layer_officers", kind = "text", path = "LAYER_MODEL.officers", need = "LayerRoute",   -- CLAUDE LAYERS-1
      clean = function(v) return A.LayerModelClean and A.LayerModelClean(v) end, reads = { "aic_layers.lua", "local m = A.LAYER_MODEL[layer]" } },
    { key = "o_effort_officers", kind = "choice", path = "LAYER_EFFORT.officers", vals = { "auto", "low", "medium", "high" }, need = "LayerRoute", reads = { "aic_layers.lua", "local e = A.LAYER_EFFORT[layer]" } },   -- CLAUDE LAYERS-1 P1b
    { key = "o_layer_leaders", kind = "text", path = "LAYER_MODEL.leaders", need = "LayerRoute",   -- CLAUDE LAYERS-1
      clean = function(v) return A.LayerModelClean and A.LayerModelClean(v) end, reads = { "aic_layers.lua", "local m = A.LAYER_MODEL[layer]" } },
    { key = "o_effort_leaders", kind = "choice", path = "LAYER_EFFORT.leaders", vals = { "auto", "low", "medium", "high" }, need = "LayerRoute", reads = { "aic_layers.lua", "local e = A.LAYER_EFFORT[layer]" } },   -- CLAUDE LAYERS-1 P1b
    { key = "o_layer_orders", kind = "text", path = "LAYER_MODEL.orders", need = "LayerRoute",   -- CLAUDE LAYERS-1
      clean = function(v) return A.LayerModelClean and A.LayerModelClean(v) end, reads = { "aic_layers.lua", "local m = A.LAYER_MODEL[layer]" } },
    { key = "o_effort_orders", kind = "choice", path = "LAYER_EFFORT.orders", vals = { "auto", "low", "medium", "high" }, need = "LayerRoute", reads = { "aic_layers.lua", "local e = A.LAYER_EFFORT[layer]" } },   -- CLAUDE LAYERS-1 P1b
    { key = "o_layer_combat", kind = "text", path = "LAYER_MODEL.combat", need = "LayerRoute",   -- CLAUDE LAYERS-1
      clean = function(v) return A.LayerModelClean and A.LayerModelClean(v) end, reads = { "aic_layers.lua", "local m = A.LAYER_MODEL[layer]" } },
    { key = "o_effort_combat", kind = "choice", path = "LAYER_EFFORT.combat", vals = { "auto", "low", "medium", "high" }, need = "LayerRoute", reads = { "aic_layers.lua", "local e = A.LAYER_EFFORT[layer]" } },   -- CLAUDE LAYERS-1 P1b
    { key = "o_layer_command", kind = "text", path = "LAYER_MODEL.command", need = "LayerRoute",   -- CLAUDE LAYERS-1
      clean = function(v) return A.LayerModelClean and A.LayerModelClean(v) end, reads = { "aic_layers.lua", "local m = A.LAYER_MODEL[layer]" } },
    { key = "o_effort_command", kind = "choice", path = "LAYER_EFFORT.command", vals = { "auto", "low", "medium", "high" }, need = "LayerRoute", reads = { "aic_layers.lua", "local e = A.LAYER_EFFORT[layer]" } },   -- CLAUDE LAYERS-1 P1b
    { key = "o_layer_strategy", kind = "text", path = "LAYER_MODEL.strategy", need = "LayerRoute",   -- CLAUDE LAYERS-1
      clean = function(v) return A.LayerModelClean and A.LayerModelClean(v) end, reads = { "aic_layers.lua", "local m = A.LAYER_MODEL[layer]" } },
    { key = "o_effort_strategy", kind = "choice", path = "LAYER_EFFORT.strategy", vals = { "auto", "low", "medium", "high" }, need = "LayerRoute", reads = { "aic_layers.lua", "local e = A.LAYER_EFFORT[layer]" } },   -- CLAUDE LAYERS-1 P1b
    { key = "o_layer_government", kind = "text", path = "LAYER_MODEL.government", need = "LayerRoute",   -- CLAUDE LAYERS-1
      clean = function(v) return A.LayerModelClean and A.LayerModelClean(v) end, reads = { "aic_layers.lua", "local m = A.LAYER_MODEL[layer]" } },
    { key = "o_effort_government", kind = "choice", path = "LAYER_EFFORT.government", vals = { "auto", "low", "medium", "high" }, need = "LayerRoute", reads = { "aic_layers.lua", "local e = A.LAYER_EFFORT[layer]" } },   -- CLAUDE LAYERS-1 P1b
    { key = "o_layer_economy", kind = "text", path = "LAYER_MODEL.economy", need = "LayerRoute",   -- CLAUDE LAYERS-1
      clean = function(v) return A.LayerModelClean and A.LayerModelClean(v) end, reads = { "aic_layers.lua", "local m = A.LAYER_MODEL[layer]" } },
    { key = "o_effort_economy", kind = "choice", path = "LAYER_EFFORT.economy", vals = { "auto", "low", "medium", "high" }, need = "LayerRoute", reads = { "aic_layers.lua", "local e = A.LAYER_EFFORT[layer]" } },   -- CLAUDE LAYERS-1 P1b
    { key = "o_layer_intelligence", kind = "text", path = "LAYER_MODEL.intelligence", need = "LayerRoute",   -- CLAUDE LAYERS-1
      clean = function(v) return A.LayerModelClean and A.LayerModelClean(v) end, reads = { "aic_layers.lua", "local m = A.LAYER_MODEL[layer]" } },
    { key = "o_effort_intelligence", kind = "choice", path = "LAYER_EFFORT.intelligence", vals = { "auto", "low", "medium", "high" }, need = "LayerRoute", reads = { "aic_layers.lua", "local e = A.LAYER_EFFORT[layer]" } },   -- CLAUDE LAYERS-1 P1b
    { key = "o_layer_careers", kind = "text", path = "LAYER_MODEL.careers", need = "LayerRoute",   -- CLAUDE LAYERS-1
      clean = function(v) return A.LayerModelClean and A.LayerModelClean(v) end, reads = { "aic_layers.lua", "local m = A.LAYER_MODEL[layer]" } },
    { key = "o_effort_careers", kind = "choice", path = "LAYER_EFFORT.careers", vals = { "auto", "low", "medium", "high" }, need = "LayerRoute", reads = { "aic_layers.lua", "local e = A.LAYER_EFFORT[layer]" } },   -- CLAUDE LAYERS-1 P1b
    { key = "o_layer_story", kind = "text", path = "LAYER_MODEL.story", need = "LayerRoute",   -- CLAUDE LAYERS-1
      clean = function(v) return A.LayerModelClean and A.LayerModelClean(v) end, reads = { "aic_layers.lua", "local m = A.LAYER_MODEL[layer]" } },
    { key = "o_effort_story", kind = "choice", path = "LAYER_EFFORT.story", vals = { "auto", "low", "medium", "high" }, need = "LayerRoute", reads = { "aic_layers.lua", "local e = A.LAYER_EFFORT[layer]" } },   -- CLAUDE LAYERS-1 P1b
    { key = "o_layer_upkeep", kind = "text", path = "LAYER_MODEL.upkeep", need = "LayerRoute",   -- CLAUDE LAYERS-1
      clean = function(v) return A.LayerModelClean and A.LayerModelClean(v) end, reads = { "aic_layers.lua", "local m = A.LAYER_MODEL[layer]" } },
    { key = "o_effort_upkeep", kind = "choice", path = "LAYER_EFFORT.upkeep", vals = { "auto", "low", "medium", "high" }, need = "LayerRoute", reads = { "aic_layers.lua", "local e = A.LAYER_EFFORT[layer]" } },   -- CLAUDE LAYERS-1 P1b
    { key = "o_orModel", kind = "text", path = "CLOUD.model", need = "OpenRouterSetModel",   -- CLAUDE OPENROUTER-1
      clean = function(v) return A.OpenRouterModelClean and A.OpenRouterModelClean(v) end,
      put = function(v) return A.OpenRouterSetModel(v) end, reads = { "aic_local.lua", "model = A.CLOUD.model" } },
    { key = "o_localSlots", kind = "step", path = "LOCAL.slots", min = 1, max = 4, step = 1, reads = { "aic_local.lua", "tonumber(A.LOCAL.slots)" } },   -- CLAUDE LOCAL-1
    { key = "o_localFormat", kind = "choice", path = "LOCAL.strict", vals = { 1, 0 }, reads = { "aic_local.lua", "tonumber(A.LOCAL.strict) == 0" } },   -- CLAUDE LOCAL-1
    -- CLAUDE SPEC-TELEMETRY-1 (#184): opt-in error reports - OFF (0, default) / ERRORS (1) / ERRORS + SESSION SUMMARY (2)
    { key = "o_telemetry", kind = "choice", path = "TELEMETRY.mode", vals = { 0, 1, 2 }, reads = { "aic_telemetry.lua", "local mode = tonumber(A.TELEMETRY.mode) or 0" } },
    { key = "o_localWait", kind = "choice", path = "LOCAL.wait", vals = { 90, 180, 300, 600 }, reads = { "aic_local.lua", "local w = math.floor(tonumber(A.LOCAL.wait) or 300)" } },   -- CLAUDE LOCAL-WAIT-1
    { key = "o_localFit", kind = "choice", path = "LOCAL.fit", vals = { 1, 0 }, reads = { "aic_local.lua", "if A.LocalBackend(be) and tonumber(A.LOCAL.fit) ~= 0 then" } },   -- CLAUDE LOCAL-FIT-1
    { key = "o_ordersStep", kind = "choice", path = "LOCAL.ordersStep", vals = { 1, 0 }, reads = { "aic_local.lua", 'if type(be) ~= "table" or tonumber(A.LOCAL.ordersStep) == 0 then return false end' } },   -- GEMINI SAYDO-ROOT-1 (Ken B1 BOTH)
    { key = "o_bgInflight", kind = "step", path = "BG_ADMIT.inflight", min = 1, max = 4, step = 1, reads = { "aic_uix.lua", "< AI_Influence.BG_ADMIT.inflight" } },
    -- #906 S1 R10: a server error is sent again this many times (2 s, then 6 s apart); Player2's gateway bounces keep their own 6
    { key = "o_room", kind = "choice", path = "LLM_ROOM", vals = { 4, 1, 0 }, reads = { "aic_uix.lua", "room = AI_Influence.LlmRoom(opts.max_tokens, AI_Influence.LLM_ROOM)" } },   -- CLAUDE 565
    { key = "o_retries", kind = "step", path = "LLM_RETRIES", min = 0, max = 6, step = 1, reads = { "aic_uix.lua", "tonumber(AI_Influence.LLM_RETRIES)" } },
    -- #912 Phase 1: what the briefing trace writes to the debug log; the briefing itself is the same at every value
    { key = "o_promptTrace", kind = "choice", path = "COMPILER.trace", vals = { 0, 1, 2 }, reads = { "aic_compiler.lua", "tonumber(A.COMPILER.trace)" } },
    { key = "o_codec", kind = "bool", path = "CARD_CODEC_ON", need = "CodecPreflight", nilOn = true, reads = { "aic_cardcodec.lua", "not A.CARD_CODEC_ON" } },
    { key = "o_journal", kind = "step", path = "JOURNAL_CFG.KEEP_HOURS", min = 12, max = 96, step = 12, reads = { "aic_journal.lua", "tonumber(A.JOURNAL_CFG.KEEP_HOURS)" } },
    { key = "o_hud", kind = "bool", own = true,
      get = function() local s = rawget(_G, "AIC_Hud_Strip"); if type(s) ~= "table" or type(s.toggle) ~= "function" then return nil end; return s.enabled == true end,
      put = function(v) local s = rawget(_G, "AIC_Hud_Strip"); if (s.enabled == true) ~= v then s.toggle() end; return true end,
      reads = { "aic_hudstrip.lua", "strip.enabled = not strip.enabled" } },
    { key = "o_keepTyping", kind = "choice", path = "COMM_KEEP_TYPING", vals = { 2, 1, 0 }, reads = { "aic_menu.lua", "A.ChanKeepTyping(A.COMM_KEEP_TYPING, when, menu._liveText)" } },   -- CLAUDE 562
    { key = "o_addon", kind = "choice", path = "ADDON.mode", vals = { 1, 2, 0 }, reads = { "aic_addon.lua", "tonumber(A.ADDON.mode)" } },   -- CLAUDE ADDON-API-1
    { key = "o_health", kind = "choice", path = "HEALTH_TELL", need = "HealthTick", vals = { 0, 1 }, reads = { "aic_health.lua", "tonumber(A.HEALTH_TELL)" } },
    -- Claude / UI-16 the hub frame's status bar
    { key = "o_hubBar", kind = "choice", path = "HUBBAR.mode", vals = { 1, 2, 3 }, reads = { "aic_hubframe.lua", "local env = { mode = A.HUBBAR.mode }" } },
    { key = "o_uiMode", kind = "choice", path = "SIMPLE_UI.mode", vals = { 0, 1 }, reads = { "aic_simple_ui.lua", "tonumber(A.SIMPLE_UI.mode) == 1" } },   -- CLAUDE SIMPLE-UI-1
    { key = "o_tabBadges", kind = "bool", path = "HUBBAR.badges", reads = { "aic_hubframe.lua", "if A.HUBBAR.badges == false then return {} end" } },   -- UI-16 slice 2
    -- Claude / UI-18 the flight notices (D2)
    { key = "o_hudNotices", kind = "choice", path = "HUDN.on", vals = { 1, 2 }, reads = { "aic_hudstrip.lua", "(tonumber(A.HUDN.on) or 1) ~= 1" } },
    -- Claude / UI-17 the FLEET board
    { key = "m_fleetLook", kind = "choice", path = "FLEETB.look", vals = { 1, 2 }, reads = { "aic_hub.lua", "tonumber(F.look) == 2" } },
    { key = "m_feuds", kind = "bool", path = "FEUDS.on", reads = { "aic_rivals.lua", "A.FEUDS.on == false" } },   -- CLAUDE FEUDS
    -- Claude / UI-19 the INFLUENCE board
    { key = "p_infLook", kind = "choice", path = "INFB.look", vals = { 1, 2 }, reads = { "aic_hub.lua", "tonumber(I.look) == 2" } },
    -- Claude / UI-20 the DOSSIER board
    { key = "o_dosLook", kind = "choice", path = "DOSB.look", vals = { 1, 2 }, reads = { "aic_hub.lua", "tonumber(D.look) == 2" } },
    -- Claude / #71 the written operation order: SEND fills the officer's chat (1) or sends at once (2)
    { key = "m_opSend", kind = "choice", path = "DOCB.send", vals = { 1, 2 }, reads = { "aic_doctrine_boardui.lua", "(tonumber(A.DOCB.send) == 2)" } },
    { key = "m_civPilots", kind = "choice", path = "CORPS_CIV.hide", vals = { 1, 2 }, reads = { "aic_corps_board.lua", "tonumber(A.CORPS_CIV.hide) ~= 2" } },   -- CLAUDE CORPS-RP-1
    { key = "m_civServe", kind = "choice", path = "CORPS_CIV.serve", vals = { 1, 2, 3 }, reads = { "aic_corps.lua", "local m = tonumber(A.CORPS_CIV and A.CORPS_CIV.serve)" } },   -- CLAUDE CIVIL-CREW-1
    -- Claude / INTEL-WHAT-YOU-SAW slice 1
    { key = "p_seenMode", kind = "choice", path = "SEEN.mode", vals = { 1, 2 }, reads = { "aic_seen.lua", "tonumber(A.SEEN.mode) ~= 1" } },
    -- CLAUDE TACREP (Ken 2026-11-05): routine reports to the native Logbook (1*) or Messages as before (2); MD holds it
    { key = "o_reportLog", kind = "choice", md = "replog", mdDef = 1, vals = { 3, 1, 2 }, reads = { "ai_influence_galaxynews.xml", "Toggles.$replog" } },
    { key = "s_newsEvery", kind = "choice", md = "newsevery", mdDef = 6, vals = { 3, 6, 12 }, reads = { "ai_influence_galaxynews.xml", "Toggles.$newsevery" } },   -- CLAUDE 802 NEWS-EVERY
    -- CLAUDE SETUP-1: the setup guide WINDOW* / NEVER
    { key = "o_setupGuide", kind = "choice", path = "SETUP.mode", vals = { 1, 3, 2 }, reads = { "aic_setup_ui.lua", "local m = tonumber(mode or (A.SETUP and A.SETUP.mode))" } },   -- 302 + BRIEFING
    -- CLAUDE 610 ONBOARD-1 / 642 slice 2: Getting started FIRST DAYS* / NOTICES ONLY / GUIDE ONLY / OFF
    { key = "o_guide", kind = "choice", path = "GUIDE.mode", vals = { 1, 3, 2, 0 }, reads = { "aic_guide.lua", "tonumber(mode or A.GUIDE.mode)" } },
    -- CLAUDE SPEC-MIDDLEMAN: Lies can move councils CLAIMS* / RUMOUR ONLY / OFF; A story holds for 12 H / 1 DAY* / 2 DAYS
    { key = "p_claims", kind = "choice", path = "CLAIMS.mode", vals = { 1, 2, 0 }, reads = { "aic_claims.lua", "local m = tonumber(A.CLAIMS.mode)" } },
    { key = "p_claimHold", kind = "choice", path = "CLAIMS.holdH", vals = { 12, 24, 48 }, reads = { "aic_claims.lua", "math.max(1, tonumber(A.CLAIMS.holdH) or 24) * 3600" } },
    { key = "p_claimExpose", kind = "choice", path = "CLAIMS.expose", vals = { 1, 0 }, reads = { "aic_claims.lua", "return tonumber(A.CLAIMS.expose) ~= 0" } },
    { key = "p_whisper", kind = "bool", path = "RUMOURS.on", reads = { "aic_rumours.lua", "if not A.RUMOURS.on" } },   -- CLAUDE W1
    { key = "p_rumTrace", kind = "bool", path = "RUMOURS.trace", reads = { "aic_rumours.lua", "if A.RUMOURS.trace and h.traced == nil then" } },   -- CLAUDE W1
    { key = "p_peopleVoice", kind = "choice", path = "OPINION.mode", vals = { 1, 2, 0 }, reads = { "aic_rumours.lua", "local m = tonumber(A.OPINION.mode) or 1" } },   -- CLAUDE W2
    { key = "p_rumRel", kind = "choice", path = "RUMOURS.rel", vals = { 1, 2, 0 }, reads = { "aic_rumours.lua", "local mode = tonumber(A.RUMOURS.rel)" } },   -- CLAUDE W1b
    { key = "s_gifts", kind = "bool", path = "PATRON.gifts", reads = { "aic_patronage.lua", "if not A.PATRON.gifts or type(ctx) ~= \"table\" then return nil end" } },   -- CLAUDE POPULARITY S1
    { key = "s_giftAsk", kind = "choice", path = "PATRON.giftAsk", vals = { 1, 0 }, reads = { "aic_patronage.lua", "if tonumber(A.PATRON.giftAsk) ~= 1 or type(cue) ~= \"table\" then return nil end" } },   -- CLAUDE gift then ask
    { key = "s_intentReader", kind = "choice", path = "INTENT.reader", vals = { 1, 0 }, reads = { "aic_intent.lua", "if (rdr ~= 1 and rdr ~= 2) or (tonumber(A.INTENT.buttons) or 1) == 2" } },   -- CLAUDE INTENT-1 C
    { key = "j_on", kind = "bool", path = "JEV.on", reads = { "aic_jev.lua", "A.JEV.on == true" } },   -- CLAUDE SPEC-JEV-1 (#202) SETTINGS > JEV
    { key = "j_p2", kind = "bool", path = "JEV.p2", reads = { "aic_jev.lua", "A.JEV.p2 ~= false" } },   -- CLAUDE JEV-P2-DEFAULT (Ken 2026-12-19, #217)
    { key = "j_intent", kind = "bool", path = "JEV.intent", reads = { "aic_jev.lua", "A.JEV[use] ~= false" } },   -- CLAUDE SPEC-JEV-1
    { key = "j_promise", kind = "bool", path = "JEV.promise", reads = { "aic_jev.lua", "A.JevActive(\"promise\")" } },   -- CLAUDE SPEC-JEV-1 S2
    { key = "s_ownClaims", kind = "choice", path = "INTENT.ownClaims", vals = { 1, 0 }, reads = { "aic_intent.lua", "tonumber(A.INTENT.ownClaims) ~= 0" } },   -- CLAUDE (Codex paused) 619 CLAIM-DICE-1
    { key = "s_autobio", kind = "choice", path = "AUTOBIO.on", vals = { 1, 0 }, reads = { "aic_autobio.lua", "if tonumber(A.AUTOBIO.on) == 0 then return false, \"setting off\" end" } },   -- CLAUDE AUTOBIO-1
    { key = "s_claimMerit", kind = "choice", path = "INTENT.claimMerit", vals = { 1, 0 }, reads = { "aic_intent.lua", "if tonumber(A.INTENT.claimMerit) ~= 1 then return 0 end" } },   -- CLAUDE 491 CLAIM MERIT
    { key = "s_intentClarify", kind = "choice", path = "INTENT.clarify", vals = { 1, 0 }, reads = { "aic_intent.lua", "if tonumber(A.INTENT.clarify) == 0 or (type(asked)" } },   -- CLAUDE INTENT-1 C
    { key = "s_storyOpens", kind = "choice", path = "STORY.opens", vals = { 1, 2, 3 }, reads = { "aic_storylines.lua", "local opens = tonumber(A.STORY.opens) or 1" } },   -- CLAUDE STORY-OPEN
    { key = "s_storyEnds", kind = "choice", path = "STORY.ends", vals = { 86400, 259200 }, reads = { "aic_storylines.lua", "(tonumber(A.STORY.ends) or A.STORY_K.closeAfter)" } },   -- CLAUDE STORY-OPEN
    { key = "s_storyEvery", kind = "choice", path = "STORY.every", vals = { 1800, 3600, 7200 }, reads = { "aic_storylines.lua", "A._story.featuredAt, tonumber(A.STORY.every) or 3600)" } },   -- CLAUDE STORY-1 S3
    { key = "s_story", kind = "choice", path = "STORY.on", vals = { 2, 1, 0 }, reads = { "aic_storylines.lua", "if tonumber(A.STORY.on) == 0 then return nil end" } },   -- CLAUDE STORY-1
    { key = "s_newsVaried", kind = "choice", path = "NEWS.varied", vals = { 1, 0 }, reads = { "aic_mode_news.lua", "if tonumber(A.NEWS.varied) == 0 then return nil end" } },   -- CLAUDE 540 DEAD-WORLD (F)
    { key = "s_bulletin", kind = "choice", path = "BULLETIN.mode", vals = { 2, 1, 0 }, reads = { "aic_bulletin.lua", "A.BULLETIN.mode, procs" } },   -- CLAUDE 564
    { key = "s_storyAsks", kind = "choice", path = "STORY.asks", vals = { 1, 0 }, reads = { "aic_storylines.lua", "tonumber(A.STORY.asks) == 0" } },   -- CLAUDE S4c-2 C
    { key = "s_storyWarnFrom", kind = "choice", path = "STORY.warnFrom", vals = { 1, 2 }, reads = { "aic_storylines.lua", "local from = tonumber(A.STORY.warnFrom) or 1" } },   -- CLAUDE S4c-2
    { key = "s_storyWarnSay", kind = "choice", path = "STORY.warnSay", vals = { 1, 2 }, reads = { "aic_storylines.lua", "(tonumber(A.STORY.warnSay) or 1) ~= 2" } },   -- CLAUDE S4c-2
    { key = "s_storyWarn", kind = "choice", path = "STORY.warn", vals = { 1, 2, 0 }, reads = { "aic_storylines.lua", "local mode = tonumber(A.STORY.warn) or 1" } },   -- CLAUDE STORY-1 S4c (DEC-165)
    { key = "s_storyLevers", kind = "choice", path = "STORY.levers", vals = { 1, 0 }, reads = { "aic_storylines.lua", "if tonumber(A.STORY.levers) == 0 then return {} end" } },   -- CLAUDE STORY-1 S4
    { key = "s_attemptBtns", kind = "choice", path = "INTENT.buttons", vals = { 1, 0, 2 }, reads = { "aic_intent.lua", "local mode = tonumber(A.INTENT.buttons) or 1" } },   -- CLAUDE INTENT-1
    { key = "s_price", kind = "bool", path = "PATRON.price", reads = { "aic_patronage.lua", "if not A.PATRON.price or type(ctx) ~= \"table\" or ctx.courier then return 0 end" } },   -- CLAUDE PRICE-1
    { key = "s_sway", kind = "choice", path = "PATRON.sway", vals = { 1, 2, 3 }, reads = { "aic_patronage.lua", "local M = A.PATRON_K.swayM[tonumber(A.PATRON.sway) or 1] or A.PATRON_K.swayM[1]" } },   -- CLAUDE PRICE-1
    { key = "s_giftCap", kind = "choice", path = "PATRON.cap", vals = { 10000000, 25000000, 50000000, 100000000 }, reads = { "aic_patronage.lua", "local cap = tonumber(A.PATRON.cap) or 0" } },   -- CLAUDE POPULARITY S1
    { key = "s_giftLast", kind = "choice", path = "PATRON.lasting", vals = { 1, 0 }, reads = { "aic_rumours.lua", "if type(r) ~= \"table\" or tonumber((A.PATRON or {}).lasting) == 0 then return 0 end" } },   -- CLAUDE GIFT-FADE-1
    { key = "s_crown", kind = "choice", path = "PATRON.crown", vals = { 1, 2, 3 }, reads = { "aic_patronage.lua", "local mode = tonumber(A.PATRON.crown) or 1" } },   -- CLAUDE POPULARITY S2
    { key = "p_demands", kind = "bool", path = "PATRON.demands", reads = { "aic_patronage.lua", "if type(out) ~= \"table\" or not A.PATRON.demands or NOT_REALM[fac] then return 0 end" } },   -- CLAUDE POPULARITY S3
    { key = "p_demandH", kind = "choice", path = "PATRON.demandH", vals = { 24, 12, 48 }, reads = { "aic_patronage.lua", "local H = tonumber(A.PATRON.demandH) or 24" } },   -- CLAUDE POPULARITY S3
    -- CLAUDE ACCORDS A1 pair (SPEC-908 10.2; Codex's read sites, shared contract 2026-11-16)
    { key = "p_acOn", kind = "bool", path = "TREATY.on", reads = { "aic_treaty.lua", "enabled=A.TREATY.on~=false" } },
    { key = "p_acAiFound", kind = "bool", path = "TREATY.aiFound", reads = { "aic_treaty.lua", "aiFound=A.TREATY.aiFound~=false" } },
    { key = "p_acPlayerParty", kind = "bool", path = "TREATY.playerParty", reads = { "aic_treaty.lua", "playerParty=A.TREATY.playerParty~=false" } },
    { key = "p_acMaxMembers", kind = "choice", path = "TREATY.maxMembers", vals = { 8, 4, 6, 12 }, reads = { "aic_treaty.lua", "local maxN=tonumber(A.TREATY.maxMembers) or 8" } },
    { key = "p_acThreatH", kind = "choice", path = "TREATY.threatH", vals = { 72, 24, 48, 168 }, reads = { "aic_treaty.lua", "local h=tonumber(A.TREATY.threatH) or 72" } },
    { key = "p_acNoticeH", kind = "choice", path = "TREATY.noticeH", vals = { 6, 2, 12, 24 }, reads = { "aic_treaty.lua", "tonumber(A.TREATY.noticeH)" } },
    { key = "p_acRejoinH", kind = "choice", path = "TREATY.rejoinH", vals = { 12, 6, 24, 48 }, reads = { "aic_treaty.lua", "tonumber(A.TREATY.rejoinH)" } },
    { key = "p_acCeremony", kind = "bool", path = "TREATY.ceremony", reads = { "aic_treaty.lua", "ceremony=A.TREATY.ceremony~=false and settingsReady()" } },
    { key = "p_rumRealms", kind = "bool", path = "RUMOURS.realms", reads = { "aic_rumours.lua", "or not A.RUMOURS.on or not A.RUMOURS.realms then return nd end" } },   -- CLAUDE W1c
    -- Claude / DEC-99 the DOSSIER CHRONICLE
    { key = "p_dosChron", kind = "choice", path = "DOSB.chron", vals = { 1, 2 }, reads = { "aic_dossier_boardui.lua", "tonumber(A.DOSB and A.DOSB.chron) == 2" } },
    -- CLAUDE GB1 the GOVERNMENT board (DEC-100)
    { key = "p_govRefresh", kind = "choice", path = "GOVB.refresh", vals = { 10, 30, 0 }, reads = { "aic_hub.lua", "(tonumber(br.GOVB and br.GOVB.refresh) or 10) > 0" } },
    { key = "p_govSectors", kind = "choice", path = "GOVB.sectors", vals = { 1, 2, 3 }, reads = { "aic_government_board.lua", "mode = tonumber(ctx.mode or A.GOVB.sectors) or 2" } },
    { key = "p_officeDuties", kind = "bool", path = "GOVB.duties", reads = { "aic_offices_refui.lua", "G.duties == false" } },   -- CLAUDE GB3
    -- Claude / UI-21 the INTEL board
    { key = "o_intelLook", kind = "choice", path = "INTB.look", vals = { 1, 2 }, reads = { "aic_hub.lua", "tonumber(N.look) == 2" } },
    -- Claude / UI-23 the POWER board
    { key = "o_powerLook", kind = "choice", path = "PWRB.look", vals = { 1, 2 }, reads = { "aic_hub.lua", "tonumber(P.look) == 2" } },
    -- Claude / UI-CANVAS-14 POWER > PRESSURE (Ken approved 2026-11-08): which realms the view lists
    { key = "o_pressShows", kind = "choice", path = "PRESSB.shows", vals = { 1, 2 }, reads = { "aic_pressure_boardui.lua", "tonumber(PB.shows) == 2" } },
    -- Claude / DEC-97 the Officer Corps insignia
    { key = "o_rankInsignia", kind = "choice", path = "CORPS_INSIG.look", vals = { 1, 2, 3 }, reads = { "aic_corps_board.lua", "tonumber(CI.look)" } },
    -- Claude / UI-24 the SETTINGS board
    { key = "o_setLook", kind = "choice", path = "SETB.look", vals = { 1, 2 }, reads = { "aic_hub.lua", "tonumber(S.look) == 2" } },
    -- Claude / UI-27 the DOCTRINE board
    { key = "o_docLook", kind = "choice", path = "DOCB.look", vals = { 1, 2 }, reads = { "aic_hub.lua", "tonumber(br.DOCB.look) == 2" } },
    -- Claude / DEC-8 FACTION PICTURES on DEBUG (default) or FLEET
    { key = "o_facPics", kind = "choice", path = "DBGB.facPics", vals = { 1, 2 }, reads = { "aic_debug_board.lua", "(tonumber(A.DBGB.facPics) or 1) == 2" } },
    { key = "o_dev", kind = "bool", path = "DEV_COMMANDS", need = "CloseConvMenu", nilOn = true, reads = { "aic_menu.lua", "_brd.DEV_COMMANDS == false" } },
    -- #906 S2 uses #905's profile mechanism; PC load and token use are independent.
    { key="o_think", kind="choice", path="LLM_BUDGET.PROFILE", need="BudgetAdmit", vals={1,2,3,4}, reads={"aic_budget.lua","LLM_BUDGET.PROFILE"} },
    { key="o_thinkHour", kind="choice", path="LLM_BUDGET.HOUR", need="BudgetAdmit", vals={30000,100000,250000,0}, master="think", class="think", prof={30000,100000,250000,0}, reads={"aic_budget.lua","LLM_BUDGET.HOUR"} },
    { key="o_thinkAway", kind="choice", path="LLM_BUDGET.AWAY", need="BudgetAdmit", vals={0,1,2,3}, reads={"aic_budget.lua","LLM_BUDGET.AWAY"} },
    { key="o_thinkWindow", kind="choice", path="LLM_BUDGET.WINDOW", need="BudgetAdmit", vals={1,2}, reads={"aic_budget.lua","LLM_BUDGET.WINDOW"} },
    -- CODEX WIRE-OFF: forward this setting to the native cue before its first write.
    { key="o_thinkWire", kind="bool", path="NEWS_WIRE_ON", need="NewsQueueWire", reads={"aic_mode_news.lua","A.NEWS_WIRE_ON==false"},
      get=function() if A.NewsWireSetting then return A.NewsWireSetting() end; return A.NEWS_WIRE_ON end,
      put=function(v) if A.NewsWirePolicy then return A.NewsWirePolicy(v) end; A.NEWS_WIRE_ON=v; return true end },
    { key="o_tcFire", kind="choice", path="LLM_BUDGET.RATE.fire", need="BudgetAdmit", vals={ 0, 4, 8, 18, 36, 99 }, master="think", class="think", prof={ 8, 18, 36, 99 }, reads={"aic_budget.lua","LLM_BUDGET.RATE"} },
    { key="o_tcReports", kind="choice", path="LLM_BUDGET.RATE.reports", need="BudgetAdmit", vals={ 0, 3, 6, 12, 24, 99 }, master="think", class="think", prof={ 6, 12, 24, 99 }, reads={"aic_budget.lua","LLM_BUDGET.RATE"} },
    { key="o_tcPlans", kind="choice", path="LLM_BUDGET.RATE.plans", need="BudgetAdmit", vals={ 0, 2, 4, 12, 30, 99 }, master="think", class="think", prof={ 4, 12, 30, 99 }, reads={"aic_budget.lua","LLM_BUDGET.RATE"} },
    { key="o_tcCouncils", kind="choice", path="LLM_BUDGET.RATE.councils", need="BudgetAdmit", vals={ 1, 3, 5, 8, 12, 99 }, master="think", class="think", prof={ 5, 8, 12, 99 }, reads={"aic_budget.lua","LLM_BUDGET.RATE"} },
    { key="o_tcNews", kind="choice", path="LLM_BUDGET.RATE.news", need="BudgetAdmit", vals={ 0, 1, 2, 4, 6, 99 }, master="think", class="think", prof={ 1, 4, 6, 99 }, reads={"aic_budget.lua","LLM_BUDGET.RATE"} },
    { key="o_tcVoices", kind="choice", path="LLM_BUDGET.RATE.voices", need="BudgetAdmit", vals={ 0, 1, 3, 6, 12, 99 }, master="think", class="think", prof={ 3, 6, 12, 99 }, reads={"aic_budget.lua","LLM_BUDGET.RATE"} },
    { key="o_tcDiplomacy", kind="choice", path="LLM_BUDGET.RATE.diplomacy", need="BudgetAdmit", vals={ 0, 1, 2, 4, 8, 99 }, master="think", class="think", prof={ 2, 4, 8, 99 }, reads={"aic_budget.lua","LLM_BUDGET.RATE"} },
    { key="o_tcGovernors", kind="choice", path="LLM_BUDGET.RATE.governors", need="BudgetAdmit", vals={ 0, 2, 6, 12, 24, 99 }, master="think", class="think", prof={ 2, 12, 24, 99 }, reads={"aic_budget.lua","LLM_BUDGET.RATE"} },
    { key="o_tcEconomy", kind="choice", path="LLM_BUDGET.RATE.economy", need="BudgetAdmit", vals={ 0, 1, 2, 6, 10, 99 }, master="think", class="think", prof={ 2, 6, 10, 99 }, reads={"aic_budget.lua","LLM_BUDGET.RATE"} },
    { key="o_tcCareers", kind="choice", path="LLM_BUDGET.RATE.careers", need="BudgetAdmit", vals={ 0, 1, 4, 6, 99 }, master="think", class="think", prof={ 1, 4, 6, 99 }, reads={"aic_budget.lua","LLM_BUDGET.RATE"} },
    { key="o_tcSpies", kind="choice", path="LLM_BUDGET.RATE.espionage", need="BudgetAdmit", vals={ 0, 1, 4, 8, 99 }, master="think", class="think", prof={ 1, 4, 8, 99 }, reads={"aic_budget.lua","LLM_BUDGET.RATE"} },
    { key="o_tcMemory", kind="choice", path="LLM_BUDGET.RATE.memory", need="BudgetAdmit", vals={ 0, 3, 6, 12, 99 }, master="think", class="think", prof={ 3, 6, 12, 99 }, reads={"aic_budget.lua","LLM_BUDGET.RATE"} },
    { key="o_tcAutonomy", kind="choice", path="LLM_BUDGET.RATE.autonomy", need="BudgetAdmit", vals={ 0, 1, 6, 12, 99 }, master="think", class="think", prof={ 1, 6, 12, 99 }, reads={"aic_budget.lua","LLM_BUDGET.RATE"} },
    { key="o_tcColour", kind="choice", path="LLM_BUDGET.RATE.colour", need="BudgetAdmit", vals={ 0, 1, 4, 8, 99 }, master="think", class="think", prof={ 1, 4, 8, 99 }, reads={"aic_budget.lua","LLM_BUDGET.RATE"} },
}
-- per-lane manifests (Ken 2026-11-04): Codex's own bindings live in aic_tune_codex.lua (AI_Influence.TUNE_DEFS_CODEX),
-- appended here. A key bound twice is said loudly (and fails settingsgate); the first binding stands.
A.TUNE_LANE_PROBLEMS = {}
do
    local have = {}
    for _, d in ipairs(A.TUNE_DEFS) do have[d.key] = true end
    for _, d in ipairs(type(A.TUNE_DEFS_CODEX) == "table" and A.TUNE_DEFS_CODEX or {}) do
        if type(d) ~= "table" or not d.key or have[d.key] then
            local p = "key " .. tostring(type(d) == "table" and d.key) .. " is bound twice or has no key (aic_tune_codex.lua)"
            A.TUNE_LANE_PROBLEMS[#A.TUNE_LANE_PROBLEMS + 1] = p
            if DebugError then DebugError("[AICHAT][TUNE] SETTINGS MANIFEST: " .. p) end
        else
            have[d.key] = true
            A.TUNE_DEFS[#A.TUNE_DEFS + 1] = d
        end
    end
end
local DEF = {}
for _, d in ipairs(A.TUNE_DEFS) do DEF[d.key] = d end
function A.TuneDef(key) return DEF[key] end

-- the live value (nil = the module that owns it did not load)
function A.TuneGet(key)
    local d = DEF[key]
    if not d then return nil end
    if d.md then
        if not A._tuneMdSeen then return nil end   -- MD has not pushed its values (AIChat.tune_md): its rows read unavailable
        local v = A.MD_TUNE[d.md]
        if v == nil then v = d.mdDef end
        if d.kind == "bool" then return tonumber(v) ~= 0 end
        return tonumber(v)
    end
    if d.need and type(A[d.need]) ~= "function" then return nil end
    if d.get then
        local ok, v = pcall(d.get)
        if ok then return v end
        return nil
    end
    local t, k = walk(d.path)
    if not t then return nil end
    local v = t[k]
    if d.kind == "bool" then
        if v == nil then return d.nilOn and true or nil end
        return v ~= false
    end
    return v
end

-- pure: the value a knob may take (nil = not one of its values)
function A.TuneClamp(d, v)
    if type(d) ~= "table" then return nil end
    if d.kind == "bool" then
        if v == true or v == 1 or v == "1" or v == "true" or v == "on" or v == "ON" then return true end
        if v == false or v == 0 or v == "0" or v == "false" or v == "off" or v == "OFF" then return false end
        return nil
    elseif d.kind == "step" then
        v = tonumber(v)
        if not v then return nil end
        if d.off and v <= 0 then return 0 end
        v = math.max(d.min, math.min(d.max, v))
        v = d.min + math.floor((v - d.min) / d.step + 0.5) * d.step
        return math.min(d.max, v)
    elseif d.kind == "choice" then
        for _, x in ipairs(d.vals or {}) do
            if tostring(x) == tostring(v) or (tonumber(v) ~= nil and tonumber(x) == tonumber(v)) then return x end
        end
        -- #899 money presets also accept KEEP WHAT I HAVE's exact100,000Cr
        -- steps. No other choice gains arbitrary values; nonfinite money fails.
        local n=tonumber(v)
        if d.money and d.min and d.max and d.step and n and n==n and n~=math.huge and n~=-math.huge
            and n>=d.min and n<=d.max and n%d.step==0 then return n end
        return nil
    elseif d.kind == "text" then
        -- CLAUDE LOCAL-ADDR-1: a typed value (the server's address, its model name) - the row's own cleaner says what it takes
        if type(v) ~= "string" then return nil end
        if d.clean then return d.clean(v) end
        v = v:gsub("^%s+", ""):gsub("%s+$", "")
        if #v > (d.max or 120) then return nil end
        return v
    end
    return nil
end

local function put(d, v)
    if d.put then
        local ok, r = pcall(d.put, v)
        return ok and r ~= false
    end
    local t, k = walk(d.path)
    if not t then return false end
    t[k] = v
    return true
end

-- #905 section 2, reused by #906. Card presence, not value inequality,
-- distinguishes an explicit choice from a value inherited from a profile.
A.TUNE_MASTERS = A.TUNE_MASTERS or { think = { key="o_think", built=2 } }
local MASTER_KEY = {}
for name,m in pairs(A.TUNE_MASTERS) do MASTER_KEY[m.key]=name end
local MASTER_CLASS = { load=true, presence=true, think=true }
local MASTER_DENY = { sys_dnd=true,s_diceDiff=true,o_journal=true,s_worldEvents=true,
    m_battlesKeep=true,e_acctKeep=true,o_log=true,o_meter=true,k_on=true }
function A.TuneMemberValid(d)
    if not (d and d.master and A.TUNE_MASTERS[d.master]) then return false end
    if not MASTER_CLASS[d.master] or d.class~=d.master or d.own or d.kind=="law"
        or MASTER_DENY[d.key] or d.money or d.trim then return false end
    local m=A.TUNE_MASTERS[d.master];local md=DEF[m.key]
    if not md or md.kind~="choice" or type(d.prof)~="table" then return false end
    for _,v in ipairs(md.vals) do
        if A.TuneClamp(d,d.prof[v])~=d.prof[v] then return false end
    end
    return true
end
function A.TuneBase(key)
    local d=DEF[key];local m=d and d.master and A.TUNE_MASTERS[d.master]
    if m and A.TuneMemberValid(d) then return d.prof[A.TuneGet(m.key) or m.built] end
    return A.TUNE_DEFAULT[key]
end
function A.TuneMasterName(key) return MASTER_KEY[key] end
function A.TuneOverrideCount(name)
    local n=0
    for _,d in ipairs(A.TUNE_DEFS) do
        if d.master==name and A.TuneMemberValid(d) and A.TUNE_CFG[d.key]~=nil then n=n+1 end
    end
    return n
end
function A.TuneIsOverride(key)
    local d=DEF[key]
    return A.TuneMemberValid(d) and A.TUNE_CFG[key]~=nil
end
local function touched(key)
    A._tuneTouched=A._tuneTouched or {};A._tuneTouched[key]=true
end
local function masterCommit(p)
    local applied={}
    for _,x in ipairs(p.moves) do
        if not x.d.md then
            if not put(x.d,x.value) then
                for i=#applied,1,-1 do put(applied[i].d,applied[i].old) end
                return false,"unavailable"
            end
            applied[#applied+1]=x
        end
    end
    if not put(p.d,p.value) then
        for i=#applied,1,-1 do put(applied[i].d,applied[i].old) end
        return false,"unavailable"
    end
    if p.follow then
        for _,d in ipairs(A.TUNE_DEFS) do
            if d.master==p.name and A.TuneMemberValid(d) then A.TUNE_CFG[d.key]=nil;touched(d.key) end
        end
    end
    A.TUNE_CFG[p.d.key]=p.value~=A.TUNE_DEFAULT[p.d.key] and p.value or nil
    touched(p.d.key)
    A._tuneMasterStatus={name=p.name,changed=p.changed,kept=p.kept,waiting=false}
    A.TuneSave()
    log("PROFILE "..p.name.."="..p.value..": "..p.changed.." changed, "..p.kept.." kept as set")
    return true,p.changed.." changed, "..p.kept.." kept as you set them"
end
local function setMaster(name,value,follow)
    local m=A.TUNE_MASTERS[name];local d=m and DEF[m.key]
    if not d or not A._tuneMdSeen or not A._tuneLoaded then return false,"unavailable" end
    if A._tuneMasterPending then return false,"waiting for the game to confirm the profile" end
    A.TuneMigrateMembers()
    local c=A.TuneClamp(d,value)
    if c==nil or A.TuneGet(d.key)==nil then return false,"unavailable" end
    local p={name=name,d=d,value=c,follow=follow,moves={},md={},changed=0,kept=0}
    for _,x in ipairs(A.TUNE_DEFS) do
        if x.master==name then
            if not A.TuneMemberValid(x) then return false,"invalid profile member: "..x.key end
            if not follow and A.TUNE_CFG[x.key]~=nil then p.kept=p.kept+1
            else
                local v,old=A.TuneClamp(x,x.prof[c]),A.TuneGet(x.key)
                if v==nil or old==nil then return false,"unavailable: "..x.key end
                p.moves[#p.moves+1]={d=x,value=v,old=old}
                if v~=old then p.changed=p.changed+1 end
                if x.md then p.md[x.md]=x.kind=="bool" and (v and 1 or 0) or v end
            end
        end
    end
    if next(p.md) then
        -- The game owns these values. Do not claim or apply the profile until
        -- its pushed values actually acknowledge this batch.
        A._tuneMasterPending=p
        local ok=pcall(function()
            AddUITriggeredEvent("ai_influence","toggles_persist",p.md)
            AddUITriggeredEvent("ai_influence","resync",{})
        end)
        if not ok then A._tuneMasterPending=nil;return false,"game settings unavailable" end
        A._tuneMasterStatus={name=name,waiting=true}
        return true,"waiting for the game to confirm the profile"
    end
    return masterCommit(p)
end
function A.TuneFollow(name)
    local m=A.TUNE_MASTERS[name]
    if not m then return false,"no such profile" end
    return setMaster(name,A.TuneGet(m.key) or m.built,true)
end
function A.TuneMasterAck()
    local p=A._tuneMasterPending
    if not p then return end
    for k,v in pairs(p.md) do if A.MD_TUNE[k]~=v then return end end
    A._tuneMasterPending=nil
    local ok,why=masterCommit(p)
    if not ok then log("PROFILE not applied: "..tostring(why)) end
end
function A.TuneMigrateMembers()
    if not A._tuneLoaded or not A._tuneMdSeen or A.TUNE_CFG._tuneMig==1 then return end
    local any=false
    for _,d in ipairs(A.TUNE_DEFS) do
        if d.md and A.TuneMemberValid(d) then
            any=true
            if not (A._tuneTouched and A._tuneTouched[d.key]) and A.TUNE_CFG[d.key]==nil then
                local v=A.TuneGet(d.key)
                local def=tonumber(d.mdDef)
                if d.kind=="bool" then def=tonumber(d.mdDef)~=0 end
                if v~=nil and v~=def then A.TUNE_CFG[d.key]=v end
            end
        end
    end
    if any then A.TUNE_CFG._tuneMig=1;A.TuneSave() end
end

function A.TuneSave()
    if not (A.StoreCard and A.NewCard) then return false end
    local card = A.NewCard()
    card.v = A.TUNE_V
    for k, v in pairs(A.TUNE_CFG) do card[k] = v end
    A.StoreCard(TOKEN, card)
    return true
end

-- DOCTRINE-2 phase 2 (wire agreed with Codex 2026-11-18): a break-off line the player chose is obeyed exactly, even when it
-- equals the default, so its setting carries a set-flag to MD - 1 when the player edits it, 0 when RESET puts it back.
A.TUNE_MD_SETFLAG = { m_reliefHull = "reliefhullset", m_reliefShield = "reliefshieldset" }
-- the player sets a knob: clamp, apply to its module, remember it (MD's go to MD; a knob with its own store keeps its own)
-- opts.reset = true: RESET in CHANGED FROM DEFAULT put it back (not the player choosing that value)
function A.TuneSet(key, v, opts)
    local d = DEF[key]
    if not d then return false, "no such setting" end
    local c = A.TuneClamp(d, v)
    if c == nil then return false, "not a value it takes" end
    if MASTER_KEY[key] then return setMaster(MASTER_KEY[key],c,false) end
    if d.master and A._tuneMasterPending then return false,"waiting for the game to confirm the profile" end
    if d.master and not A.TuneMemberValid(d) then return false,"invalid profile member" end
    if d.md then
        if not A._tuneMdSeen then return false, "unavailable" end
        local num = (d.kind == "bool") and (c and 1 or 0) or c
        A.MD_TUNE[d.md] = num
        local payload = { [d.md] = num }
        local flag = A.TUNE_MD_SETFLAG[key]
        if flag then payload[flag] = (type(opts) == "table" and opts.reset) and 0 or 1; A.MD_TUNE[flag] = payload[flag] end
        if d.set then d.set(c)
        else pcall(function() AddUITriggeredEvent("ai_influence", "toggles_persist", payload) end) end
        if d.master then A.TUNE_CFG[key]=c;touched(key);A.TuneSave() end
        log("SETTING " .. key .. " = " .. tostring(c) .. " (kept by MD)")
        return true
    end
    if A.TuneGet(key) == nil then return false, "unavailable" end
    if not put(d, c) then return false, "unavailable" end
    if not d.own then
        -- set back to the built value, the knob leaves the card: it follows the code again (no pinned defaults)
        if d.master or c ~= A.TUNE_DEFAULT[key] then A.TUNE_CFG[key] = c else A.TUNE_CFG[key] = nil end
        A._tuneTouched = A._tuneTouched or {}
        A._tuneTouched[key] = true   -- a card that lands after this (a load still in flight) never undoes the player's choice
        A.TuneSave()
    end
    -- CODEX DEAD-WORLD J: mirror the two saved switches used by the native test routes.
    if (key == "o_dev" or key == "e_tradeCouncil" or key == "e_convoyEscort") and A.DebugRunMdConfig then A.DebugRunMdConfig() end
    if key == "p_blockade" and A.BlockadeMdConfig then pcall(A.BlockadeMdConfig) end   -- build 995 (#179): OFF lifts every blockade
    if key == "o_telemetry" and A.TelemetrySetMode then pcall(A.TelemetrySetMode, v) end   -- #184: OFF forgets the install id
    -- CLAUDE 664 GOV-STEWARD-1 (agreed on the board): a changed knob reaches the governor station-report policy (Codex-owned; it dedupes)
    if A.GovStationConfig then pcall(A.GovStationConfig) end
    if A.GovActConfig then pcall(A.GovActConfig) end   -- CLAUDE #209: the governor station-care mode and allowance reach MD (it dedupes)
    log("SETTING " .. key .. " = " .. tostring(c))
    return true
end

-- one step along a step knob (the row's - LESS / + MORE); an `off` knob goes min -> OFF -> min
-- pure-ish: where one step takes a step knob (clamped), or nil when it cannot move that way (at its end, or unavailable)
function A.TuneNext(key, dir)
    local d = DEF[key]
    if not (d and d.kind == "step") then return nil end
    local cur = tonumber(A.TuneGet(key))
    if cur == nil then return nil end
    dir = ((tonumber(dir) or 1) >= 0) and 1 or -1
    local nv
    if d.off and cur <= 0 then nv = (dir > 0) and d.min or 0
    elseif d.off and dir < 0 and cur <= d.min then nv = 0
    else nv = cur + dir * d.step end
    nv = A.TuneClamp(d, nv)
    if nv == nil or nv == cur then return nil end
    return nv
end
function A.TuneStep(key, dir)
    local d = DEF[key]
    if not (d and d.kind == "step") then return false end
    if A.TuneGet(key) == nil then return false, "unavailable" end
    local nv = A.TuneNext(key, dir)
    if nv == nil then return false, "at its limit" end
    return A.TuneSet(key, nv)
end

-- the code's own value of every knob, read before any saved choice is applied (the gate holds every row's default to it)
A.TUNE_DEFAULT = A.TUNE_DEFAULT or {}
-- CODEX UI24: MD's minted booleans stay typed, including an old warm cache; never rebase from the live choice.
for _, d in ipairs(A.TUNE_DEFS) do
    if d.md and d.kind == "bool" then
        A.TUNE_DEFAULT[d.key] = tonumber(d.mdDef) ~= 0
    elseif A.TUNE_DEFAULT[d.key] == nil then
        if d.md then A.TUNE_DEFAULT[d.key] = tonumber(d.mdDef)
        elseif not A._tuneHydrated then A.TUNE_DEFAULT[d.key] = A.TuneGet(d.key) end
    end
end
-- END CODEX UI24 typed MD defaults
function A.TuneDefault(key) return A.TUNE_DEFAULT[key] end

-- a saved card over the modules: every key it holds that is still a knob, clamped, applied
function A.TuneApply(card)
    if type(card)~="table" then return 0 end
    local n=0
    -- Remember all explicit choices first. A saved value equal to the profile
    -- is still a choice. MD holds its own live value; hydrate never pushes it.
    for key,v in pairs(card) do
        local d=DEF[key]
        if d and not d.own and not (A._tuneTouched and A._tuneTouched[key]) then
            local c=A.TuneClamp(d,v)
            if c~=nil and (not d.md or A.TuneMemberValid(d)) then
                if d.master or c~=A.TUNE_DEFAULT[key] then A.TUNE_CFG[key]=c else A.TUNE_CFG[key]=nil end
            end
        end
    end
    if card._tuneMig==1 then A.TUNE_CFG._tuneMig=1 end
    for name,m in pairs(A.TUNE_MASTERS) do
        local md=DEF[m.key]
        local chosen=A.TUNE_CFG[m.key]
        if chosen~=nil and not (A._tuneTouched and A._tuneTouched[m.key]) and A.TuneGet(m.key)~=nil then
            if put(md,chosen) then n=n+1 end
        end
        for _,d in ipairs(A.TUNE_DEFS) do
            if d.master==name and A.TuneMemberValid(d) and not d.md and A.TUNE_CFG[d.key]==nil
                and not (A._tuneTouched and A._tuneTouched[d.key]) and A.TuneGet(d.key)~=nil then
                if put(d,A.TuneBase(d.key)) then n=n+1 end
            end
        end
    end
    for key,v in pairs(A.TUNE_CFG) do
        local d=DEF[key]
        if d and not d.md and not d.own and not MASTER_KEY[key]
            and not (A._tuneTouched and A._tuneTouched[key]) and A.TuneGet(key)~=nil then
            if put(d,v) then n=n+1 end
        end
    end
    return n
end

function A.TuneHydrate()
    if A._tuneHydrated or not A.LoadCard then return end
    A._tuneHydrated = true
    A.LoadCard(TOKEN, function(card)
        local n = A.TuneApply(card)
        A._tuneLoaded = true
        if A.DebugRunMdConfig then A.DebugRunMdConfig() end -- CODEX DEAD-WORLD J
        A.TuneMigrateMembers()
        if A.StnFundsConfig then pcall(A.StnFundsConfig,true) end -- CODEX S4A: hydrate the saved native transfer policy.
        -- CLAUDE 664 GOV-STEWARD-1 (agreed on the board): the governor station-report policy mirrors the saved knobs (Codex-owned; absent = nothing)
        if A.GovStationConfig then pcall(A.GovStationConfig, true) end
        if A.GovActConfig then pcall(A.GovActConfig, true) end   -- CLAUDE #209: MD mirrors the saved station-care mode and allowance
        log("settings restored: " .. n .. " changed from the built values")
    end)
end

-- a cap that TRIMS a record (world events, battles kept, the backup journal's hours): until the saved settings have landed,
-- a trim keeps up to the setting's most, so a load-order race never cuts a raised cap back for good (the review of the
-- settings pass). Modules call it at each trim; without aic_tune.lua running they trim to their own value as before.
-- #766e a CHOICE row has no max: its largest value is its most ("A front stays open" 12/24/48 h, aic_fronts.lua)
function A.TuneTrimCap(key, live)
    local d = DEF[key]
    live = tonumber(live)
    local most = d and tonumber(d.max)
    if d and not most and type(d.vals) == "table" then
        for _, v in ipairs(d.vals) do if tonumber(v) and (not most or tonumber(v) > most) then most = tonumber(v) end end
    end
    if most and A._tuneHydrated and not A._tuneLoaded then return math.max(live or 0, most) end
    return live
end

-- MD's values, pushed on every load and resync (ai_influence_backend.xml Toggles_push)
function A.TuneMdParse(param)
    local g = {}
    for pair in tostring(param or ""):gmatch("([^|]+)") do
        local k, v = pair:match("^([^=]+)=(.*)$")
        if k and tonumber(v) then g[k] = tonumber(v) end
    end
    return g
end
if RegisterEvent then
    RegisterEvent("AIChat.tune_md", function(_, param)
        for k, v in pairs(A.TuneMdParse(param)) do A.MD_TUNE[k] = v end
        A._tuneMdSeen = true   -- MD is running and has said what it holds: its rows read live from here on
        -- 477 (Ken 2026-11-08: 'every 5 minutes to govern is a lot'): 'Governor reviews every' is 15 / 30* / 60 min; a save holding the
        -- old 2-15 value moves to 30 once - MD is told at once (toggles_persist), so the row and the review clock agree
        if tonumber(A.MD_TUNE.govmin) and tonumber(A.MD_TUNE.govmin) < 15 and A.TuneSet then pcall(A.TuneSet, "e_govEvery", 30) end
        A.TuneMigrateMembers()
        A.TuneMasterAck()
        log("MD settings applied: " .. tostring(param))
    end)
end

if A.GuardStore then A.GuardStore(TOKEN, A.TuneSave, A.TuneHydrate) else A.TuneHydrate() end   -- #781 never write before the read
log("aic_tune.lua loaded (" .. #A.TUNE_DEFS .. " settings)")
