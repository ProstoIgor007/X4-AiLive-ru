-- aic_rows_codex.lua - Codex's own SETTINGS rows (per-lane manifest, adopted by Ken 2026-11-04).
-- Same row shape as aic_hub.lua TUNE_ROWS: { key, tab, group, kind, label, help, opts = ... }. Each block draws where its
-- { codex = "<tag>" } anchor sits in aic_hub.lua; a new block with no anchor draws at the end of its group until Claude
-- places it. Codex owns this file. Loaded before aic_hub.lua (ui.xml).
AI_Influence = AI_Influence or {}
AI_Influence.SETTINGS_ROWS_CODEX = {
    ["CL3"] = { -- CODEX CL3 / DEC73: existing cases retain their cause and pending work.
        { "m_clearReview", "MILITARY", "OFFICERS", "bool", "Review exposed disclosures",
          "ON: a newly exposed, recorded classified disclosure can suspend access for an officer's explanation and a reviewing"
          .. " officer's decision. OFF opens no new reviews; recorded cases continue. Security clearances OFF pauses reviews and their consequences." },
        { "m_clearVacate", "MILITARY", "OFFICERS", "choice", "A post after clearance revocation",
          "AUTOMATIC: after a completed review revokes access, vacate only a post needing higher clearance. YOU DECIDE: Orders of the Day"
          .. " offers RELIEVE or KEEP, with access still restricted. Rank and ship command are unchanged; no replacement is appointed by the decision.",
          opts={{1,"AUTOMATIC"},{0,"YOU DECIDE"}} },
    },
    ["S4A"] = { -- CODEX S4A: real account transfers; no manager invoice or independent spend.
        { "e_stnFunds", "ECONOMIC", "YOUR STATIONS", "choice", "Station account transfers",
          "WHEN YOU ORDER IT: ask your manager to allocate operating money or return surplus. He proposes exact terms for your"
          .. " confirmation; no credits move on his promise. OFF prevents proposals and approvals.",
          opts={{0,"OFF"},{1,"WHEN YOU ORDER IT"}} },
        { "e_stnCap", "ECONOMIC", "YOUR STATIONS", "step", "Largest account transfer",
          "The most credits one confirmed allocation or surplus return can move, including amounts you name. Protected savings"
          .. " and existing commitments still apply.", fmt=function(v) return AI_Influence.FormatCredits and AI_Influence.FormatCredits(v) or tostring(v).." Cr" end },
        { "e_stnFresh", "ECONOMIC", "YOUR STATIONS", "choice", "A fresh order during the wait",
          "TAKE THE NEW ORDER lets you change your mind with a fresh explicit account instruction. WAIT UNTIL IT ENDS holds new"
          .. " proposals for the full wait. An earlier instruction still waits in either mode.",
          opts={{0,"WAIT UNTIL IT ENDS"},{1,"TAKE THE NEW ORDER"}} },
        { "e_stnCool", "ECONOMIC", "YOUR STATIONS", "step", "A declined proposal waits",
          "How long a declined or expired account proposal rests before an earlier instruction can bring it back. Fresh orders"
          .. " follow your configured policy.", fmt=function(v) return tostring(v).." GAME HOURS" end },
        { "e_stnLimits", "ECONOMIC", "YOUR STATIONS", "choice", "Station trade-limit orders",
          "WHEN YOU ORDER IT: order your manager to set a buy limit, keep a reserve, or restore automatic limits on a ware his"
          .. " station trades. He proposes exact unit terms for your confirmation; switched-off trade wares stay off, and prices stay yours.",
          opts={{0,"OFF"},{1,"WHEN YOU ORDER IT"}} },
        { "e_tradeProfit", "ECONOMIC", "YOUR STATIONS", "bool", "Ship and station earnings",
          "ON: tracks your ships' and stations' rolling 24h and 7d trade earnings, station production completions and input stalls,"
          .. " keeping construction storage deliveries separate, so traders, managers and governors speak from real figures."
          .. " OFF: stops new earnings and production tracking and hides those figures from conversations." },
    },
    ["GB2"] = {
        { "p_govRealms", "POLITICAL", "GOVERNMENT", "choice", "Realms you can open",
          "YOURS ONLY shows your own government. KNOWN REALMS adds the realms you know. EVERY REALM lists the other powers,"
          .. " with their public institutions and only the territory you can see on your map.",
          opts={{0,"YOURS ONLY"},{1,"KNOWN REALMS"},{2,"EVERY REALM"}} },
        { "p_govAbroad", "POLITICAL", "GOVERNMENT", "choice", "Other governments show",
          "WHAT YOU KNOW includes the public record, people you have met and political reports from your agents."
          .. " PUBLIC RECORD ONLY keeps the board to public institutions, published acts and your known map.",
          opts={{1,"WHAT YOU KNOW"},{0,"PUBLIC RECORD ONLY"}} },
    },
    ["WFM1"] = { -- GEMINI SPEC-WORKFORCE-MIGRATION-1: SETTINGS > POLITICAL > GOVERNMENT > Workers move between sectors.
        { "p_workforceMig", "POLITICAL", "GOVERNMENT", "choice", "Workers move between sectors",
          "PLAYER SECTORS ONLY: workers move between your stations across sectors toward better food, medical supply, safety and governor"
          .. " policy (same race, capped at 2% per hour). ALL SECTORS: all realms compete for workers. OFF: no mod workforce movement.",
          opts={{1,"PLAYER SECTORS ONLY"},{2,"ALL SECTORS"},{0,"OFF"}} },
    },
    ["DEC80"] = { -- CODEX DEC80: actual office policy; existing CI and agents keep their own controls.
        { "p_dirMode", "POLITICAL", "ESPIONAGE", "choice", "Director of Intelligence",
          "APPOINTED BY YOU: choose an available officer. THE SHARPEST OFFICER: fill a vacant office with the best available investigator."
          .. " Releasing that Director leaves the office vacant until you appoint someone or change this choice. NONE: you direct intelligence;"
          .. " the Director's office is vacated. Existing investigations, agents and ship orders are unchanged.",
          opts = { {1,"APPOINTED BY YOU"}, {2,"THE SHARPEST OFFICER"}, {0,"NONE - YOU DIRECT IT"} } },
        { "p_dirPost", "POLITICAL", "ESPIONAGE", "choice", "A Director's appointment",
          "DUAL-HATTED: the officer keeps their current command post. A SHORE POST: a new appointment first releases their recorded"
          .. " command post through Personnel. It does not move the person or transfer a ship's helm. Applies to the next appointment.",
          opts = { {0,"DUAL-HATTED"}, {1,"A SHORE POST"} } },
        { "p_indEsp", "POLITICAL", "ESPIONAGE", "bool", "Industrial espionage",
          "Allow your intelligence service and foreign powers to steal ship and station blueprints by scanning designs in space."
          .. " OFF: no design theft tasks open and scans advance no blueprint progress." },
    },
    ["DICE-POLICY"] = { -- CODEX DEC105: meaningful native policy, not an internal repair switch.
        { "s_catastrophe", "SOCIAL", "CONVERSATION", "choice", "Catastrophic failures",
          "ON THE WORST ROLLS: only a failed roll of 96-100 is catastrophic. WHEN YOU MISS BY A LOT: use the old margin bands."
          .. " THE DICE REMEMBER: use those bands, but a lie caught costs personal trust without a lockout; each successful lie"
          .. " makes the next one harder with that person. Actual crimes and consequences still apply. D&D skill checks OFF removes the roll.",
          opts = { {1,"ON THE WORST ROLLS"}, {0,"WHEN YOU MISS BY A LOT"}, {2,"THE DICE REMEMBER"} } },
    },
    ["CM-PACE"] = {   -- CODEX CM-PACE native metadata (exact two-row delegation approved by Ken).
        { "m_cmEvery", "MILITARY", "CAREERS", "choice", "The Career Manager reviews every",
          "The shortest game time between this officer's reviews. Work, the officer's decision and the shared thinking allowance"
          .. " can hold a review. Other reporting seniors keep their own interval. Existing safety rests are kept.",
          opts = { {1800,"30 MIN"}, {3600,"1 H"}, {7200,"2 H"} } },
        { "m_cmPicks", "MILITARY", "CAREERS", "choice", "Officers settled per review",
          "The most different officers the Career Manager may put forward in one review. Each choice must still be available;"
          .. " the officer may choose fewer or wait. Posting proposals, recommendations and tasks follow the existing rules."
          .. " This does not grant authority to promote or appoint anyone.",
          opts = { {1,"1"}, {3,"3"}, {5,"5"} } },
    },
    ["DEC93"] = {   -- CODEX DEC93: backend setting metadata; shared renderer/layout unchanged.
        { "m_campaignAccess", "MILITARY", "AI FORCES", "choice", "Campaign facts an agent may report",
          "PERSONAL KNOWLEDGE: a recruited source may pass on a campaign they genuinely know, even with lower duties or access."
          .. " This grants no new clearance; a sensitive report still puts their cover at risk. CURRENT MILITARY ACCESS: the source"
          .. " must also hold high military access. Neither choice gives a source facts they do not know.",
          opts = { { 1, "PERSONAL KNOWLEDGE" }, { 0, "CURRENT MILITARY ACCESS" } } },
    },
    ["OPCHAIN"] = {   -- GEMINI OPCHAIN-1 (ORDERS-BREADTH item 2/3, Ken 2026-11-27): cross-ship chained operations.
        { "m_chainedOrders", "MILITARY", "ORDERS", "choice", "A chained order",
          "WAITS FOR EACH STEP: when you tell an officer 'once they are there, send the next', the later ship waits until the"
          .. " earlier step finishes; if the earlier step fails or the ship is lost, the waiting step is called off and reported."
          .. " ISSUES ALL AT ONCE: every step in the order set is queued immediately, as before.",
          opts = { { 1, "WAITS FOR EACH STEP" }, { 0, "ISSUES ALL AT ONCE" } } },
        { "m_reconPayoff", "MILITARY", "ORDERS", "bool", "Recon & diplomatic payoffs",
          "ON: scouts update station telemetry snapshots, log anomaly exit sectors and locate black-market contacts when reporting;"
          .. " officers can arrange station trade subscriptions and timed discounts (24h per-station cooldown)."
          .. " OFF: recon reports stay observation-only without station telemetry, discounts, subscriptions or black-market leads." },
    },
    ["F7"] = {   -- CODEX c_callWait row (text approved by Claude 2026-11-04)
        { "c_callGap", "OTHER", "COMMS", "choice", "Pause between officer calls",
          "Game time before another officer rings after a call ends. Waiting reports keep their place and their original words;"
          .. " urgent reports go first. Routine task reports use the Logbook or messages instead of ringing. NONE allows calls"
          .. " to follow immediately. Only used when officers report by INCOMING CALL.",
          opts = { {0,"NONE"}, {60,"1 MIN"}, {120,"2 MIN"}, {240,"4 MIN"} } },
        -- CLAUDE TACREP text (AGENT-WAYS, batch 282): a missed call's report follows the Logbook rule
        { "c_callWait", "OTHER", "COMMS", "choice", "A caller waits",
          "How long an officer's call rings before they leave word instead - their report then arrives by the usual route (the Logbook"
          .. " or your messages, as OTHER > COMMS 'Routine reports go to' says). Only used when MILITARY > ORDERS 'Officers report by' is"
          .. " INCOMING CALL.", opts = { { 120, "2 MIN" }, { 240, "4 MIN" }, { 480, "8 MIN" } } },
        -- GEMINI SPEC-P2-API-2: placed inside anchored F7 block; SETTINGS groups by row tab/group metadata.
        { "j_transport", "JEV", "JEV", "choice", "Jev service",
          "Where Jev decision checks run. AUTO: uses your running Player2 app when Player2 is your service (billed in Joules at 0.1 J"
          .. " per 1k input tokens, output free), otherwise uses your saved OpenRouter key if present. PLAYER2: forces Player2"
          .. " /v1/decisions. OPENROUTER: uses only your saved OpenRouter key.",
          opts = { { "auto", "AUTO" }, { "player2", "PLAYER2" }, { "openrouter", "OPENROUTER" } } },
        { "j_orderGate", "JEV", "JEV", "bool", "Jev checks whether you gave an order",
          "ON (default): with Use Jev on, Jev checks in the same call whether your line to your own captain gives a ship order."
          .. " Clear non-order talk skips the extra order-reader check and trims bulky order rules without touching character"
          .. " personality, memories or doctrine; real orders run the order reader with Jev's matching order family hints. OFF: always"
          .. " runs the normal order reader when words look like an order." },
        { "j_emergence", "JEV", "JEV", "choice", "Jev for AI emergence calls",
          "With Use Jev on, lets Jev decide eligible AI station threat calls (call warships vs hold locally, >= 60% probability)"
          .. " and AI warship captain tactics (intercept, defend post, withdraw, or hold, >= 50% probability), and your own officers'"
          .. " course when their ships meet an enemy (only the courses their rank and orders allow, >= 50%), inside the request"
          .. " governor budget. PRIMARY (default): Jev decides first (~0.15s) and falls back once to the normal model below cutoff"
          .. " or on failure. RECOVERY ONLY: normal model first, Jev only if it fails. OFF: normal model and doctrine only.",
          opts = { { 2, "PRIMARY" }, { 1, "RECOVERY ONLY" }, { 0, "OFF" } } },
        { "j_rate", "JEV", "JEV", "choice", "Quick decisions an hour",
          "How many quick decisions Jev may take per real hour of play, for captains and station managers across the galaxy. They have"
          .. " their own count: they never use up the thinking your officers, councils and news share. When the count is spent, the"
          .. " normal model decides, inside its own allowance. AS NEEDED: no count.",
          opts = { { 0, "HELD" }, { 20, "20 AN HOUR" }, { 60, "60 AN HOUR" }, { 120, "120 AN HOUR" }, { 99, "AS NEEDED" } } },
        { "j_comms", "JEV", "JEV", "bool", "Jev routes out-of-range officer reports",
          "ON (default): with Use Jev on, Jev chooses quickly whether an out-of-comms officer holds a report, sends a free pilot as"
          .. " courier, or returns in person, falling back to the normal model when uncertain or if no courier fits. OFF: always asks"
          .. " the normal model." },
        { "j_warneed", "JEV", "JEV", "bool", "Jev picks warship suppliers",
          "ON (default): with Use Jev on, Jev chooses whom a realm at war asks first for warships when two or more candidates are"
          .. " eligible, falling back once to the normal model below 55% probability or on failure. OFF: always asks the normal model." },
        { "o_p2Profile", "OTHER", "CONNECTION", "text", "Player2 AI profile",
          "Optional profile name configured in the Player2 app. Leave empty (default) for per-feature model routing (player2-resource)."
          .. " When set, chat calls route through /<profile>/v1/chat/completions and Player2 ignores player2-resource and suggested"
          .. " models; embeddings and health keep using the root Player2 endpoint." },
        { "o_p2Schema", "OTHER", "CONNECTION", "bool", "Player2 strict intent schema",
          "ON: sends a closed JSON schema (json_schema) on Player2 fallback intent reads, degrading to plain text if the current"
          .. " upstream model refuses it. OFF (default): uses AiLive's standard prompt format." },
        { "o_p2B64Embed", "OTHER", "CONNECTION", "bool", "Player2 compact embedding format",
          "ON: asks Player2 /v1/embeddings for base64 float32 vectors (smaller payloads) and falls back to float arrays if refused."
          .. " OFF (default): uses standard JSON float arrays." },
        { "o_p2LogUpload", "OTHER", "CONNECTION", "bool", "Upload scrubbed telemetry via Player2",
          "OFF (default): nothing leaves your PC through Player2. ON: when 'Send error reports to the author' is also enabled and"
          .. " no external receiver URL is set, uploads the same path/name-scrubbed error summary (capped at 16 KB) via Player2"
          .. " /v1/logs/upload. Note: Player2 ties uploads to your Player2 account and 20 MB quota (turning reports OFF does not unlink prior uploads)." },
        { "o_p2Advisory", "OTHER", "CONNECTION", "bool", "Player2 mod notices on Systems Health",
          "OFF (default): sends no advisory request. ON: fetches a read-only mod notice once per session from Player2 global game data"
          .. " and displays sanitized plain text under AiLive > DEBUG. Never added to NPC prompts or saves." },
        { "o_p2Stt", "OTHER", "CONNECTION", "bool", "Player2 voice input (push-to-talk)",
          "OFF (default): hides the chat MIC button and never opens the microphone. ON: shows a MIC / STOP button beside the chat"
          .. " input when using Player2; spoken words are placed into the input box for you to review before sending." },
        { "o_localThink", "OTHER", "CONNECTION", "choice", "Local Ollama thinking",
          "With YOUR OWN SERVER running Ollama: controls hidden thinking passes on reasoning models such as Qwen 3.5,"
          .. " Qwen 3 and DeepSeek-R1. OFF (FASTEST, default): skips extra thinking passes so replies arrive quickly instead of"
          .. " stalling or timing out. LOW or MEDIUM: allows brief reasoning before answering. SERVER DEFAULT: uses Ollama's own setting.",
          opts = { { "none", "OFF (FASTEST)" }, { "low", "LOW" }, { "medium", "MEDIUM" }, { "auto", "SERVER DEFAULT" } } },
        { "o_txLog", "OTHER", "INTERFACE", "bool", "Details in Transaction Log",
          "ON (default): fills in the counterparty and payment reason on Money Transfer rows in the vanilla Transaction Log"
          .. " (for escorts, safe passage, reparations, settlements and station funding), and makes them searchable. OFF: leaves"
          .. " the vanilla Transaction Log untouched." },
    },
    ["BSUP1"] = {   -- GEMINI SPEC-BUILD-SUPPLY-1 Slice 1: construction-storage deliveries & manager recognition.
        { "e_buildSupply", "ECONOMIC", "CONTRACTS", "bool", "Construction supply deliveries",
          "ON: paid wares your ships sell to a foreign station's construction storage are recorded on its books, and the station's"
          .. " manager remembers your deliveries and speaks to what their building work still buys. Ordinary station supply contracts"
          .. " stay separate. OFF: new construction deliveries go unrecorded and managers do not raise construction buy offers." },
    },
    -- CLAUDE 925 (AGENT-WAYS rows for GEMINI SPEC-TRAFFIC-CONTROL-1 S1b/S1c; keys and meanings from aic_traffic.lua),
    -- one block per section, anchored in aic_hub.lua beside its neighbours
    ["TRAFFIC1"] = {
        { "p_trafficInsp", "POLITICAL", "GOVERNMENT", "choice", "Stopping ships for your laws",
          "OFF: nobody stops a ship - your laws are recorded, nothing more. WHEN ORDERED: an officer stops and inspects a ship when"
          .. " you or your admiral order it, against the laws you have declared. GOVERNORS DECIDE: your governors may also order stops"
          .. " in their own sectors.", opts = { { 0, "OFF" }, { 1, "WHEN ORDERED" }, { 2, "GOVERNORS DECIDE" } } },
    },
    ["TRAFFIC2"] = {
        { "m_trafficTalk", "MILITARY", "ORDERS", "bool", "Stopped captains talk back",
          "ON: a stopped captain answers your officer in their own words - they may comply, argue, offer a bribe, run or fight."
          .. " OFF: the choice is made by the dice and the ship's state alone, with no conversation." },
    },
    ["TRAFFIC3"] = {
        { "o_trafficListen", "OTHER", "COMMS", "bool", "Hear a stop as it happens",
          "ON: when a stop happens in your sector, the exchange between your officer and the other captain shows on screen."
          .. " OFF: you read it afterwards in FLEET > ORDER FLOW > ENCOUNTERS." },
    },
    ["SURR1"] = {   -- GEMINI SPEC-SURRENDER-1 S1 (temporary MILITARY > ORDERS group until Claude S2 adds MILITARY > COMBAT).
        { "m_surrender", "MILITARY", "ORDERS", "bool", "Enemy captains may surrender",
          "ON: when a hostile captain's capturable ship falls below 25% hull, you may demand their surrender, offer quarter, or bluff;"
          .. " your own crippled ships uphold Section 73 discipline. OFF: no surrender negotiation prompts, terms, or prize captures." },
    },
    ["CARR1"] = {   -- GEMINI SPEC-CARRIER-STANDOFF-1: SETTINGS > MILITARY > ORDERS > Carriers keep their distance.
        { "m_carrierStandoff", "MILITARY", "ORDERS", "bool", "Carriers keep their distance",
          "ON: carriers hold outside enemy capital gun range, launch wings, fall back under heavy fire, call for help, and send"
          .. " hurt fighters home by crew skill; \"recall the wings\" holds wings aboard until released. OFF: vanilla carrier behaviour." },
    },
    ["COALITION1"] = {   -- GEMINI SPEC-COALITION-1 S0 (#173): SETTINGS > POLITICAL > COUNCILS.
        { "p_coalitionMode", "POLITICAL", "COUNCILS", "choice", "Coalitions",
          "EVERYONE: measures galaxy power and perceived threats for AI realms and the player alike; Xenon and Khaak count as"
          .. " uniting threats only and never join coalitions. AI REALMS ONLY: excludes the player as a coalition target or member."
          .. " OFF: pauses coalition scanning and threat perception (zero scan cost).",
          opts = { { 2, "EVERYONE" }, { 1, "AI REALMS ONLY" }, { 0, "OFF" } } },
        { "p_coalitionAlarm", "POLITICAL", "COUNCILS", "choice", "How easily alarmed",
          "Sets the galaxy share threshold and perception multiplier before realms become alarmed: RELAXED (45% share, 0.80x),"
          .. " NORMAL (35% share, 1.00x), PARANOID (25% share, 1.25x).",
          opts = { { 0, "RELAXED" }, { 1, "NORMAL" }, { 2, "PARANOID" } } },
        { "p_coalitionWars", "POLITICAL", "COUNCILS", "choice", "Coalition wars",
          "FULL: formed coalitions may issue ultimatums and escalate to coordinated coalition war through their realms' own"
          .. " councils and warships. WORDS ONLY: coalitions stop at diplomatic pressure, denouncements and ultimatums without"
          .. " launching coalition wars.",
          opts = { { 1, "FULL" }, { 0, "WORDS ONLY" } } },
    },
    ["ARTOFWAR1"] = {   -- GEMINI SPEC-ARTOFWAR-1 S2 (#174): SETTINGS > MILITARY > DOCTRINE (CLAUDE 972: ORDERS was past X4's 170 rows).
        { "m_sunTzu", "MILITARY", "DOCTRINE", "bool", "Officers who have read Sun Tzu",
          "ON: seasoned officers may frame war briefings and council assessments in the terms of The Art of War and earn"
          .. " the Student of Sun Tzu study trait through the military school. OFF: no study trait or Art of War framing;"
          .. " the plain five-factor pre-war assessment still runs from real fleet, terrain and supply facts." },
    },
    ["EMERGENCE1"] = {   -- GEMINI SPEC-EMERGENCE-1 E4 (#175): SETTINGS > SOCIAL > WORLD.
        { "s_emergenceMode", "SOCIAL", "WORLD", "choice", "Independent initiative",
          "Lets ship captains, fleet officers, station managers, governors and envoys react on their own when world events"
          .. " touch what they hold or owe. ACTIVE: normal stakes and cooldowns; at most two actors respond per event."
          .. " CONSERVATIVE: major threats and grievances only, longer cooldowns, at most one actor per event."
          .. " OFF: pauses independent event reactions while keeping your direct conversations working.",
          opts = { { 2, "ACTIVE" }, { 1, "CONSERVATIVE" }, { 0, "OFF" } } },
        { "s_emergenceScope", "SOCIAL", "WORLD", "choice", "Who acts on events",
          "Sets which actors initiate responses to perceived world events. EVERYONE: both your own commanders and foreign realms."
          .. " OWN COMMANDS ONLY: only your officers, captains, managers and envoys. AI REALMS ONLY: only foreign leaders, governors,"
          .. " captains and agents.",
          opts = { { 2, "EVERYONE" }, { 1, "OWN COMMANDS ONLY" }, { 0, "AI REALMS ONLY" } } },
        -- CLAUDE #214 slice A
        { "s_emergenceVoice", "SOCIAL", "WORLD", "choice", "Hearing of their acts",
          "How you learn what captains, station managers and envoys of other realms did on their own. HAILS AND NEWS: one in"
          .. " your sector calls you to say what they did and why; acts far away make the news. NEWS ONLY: every act you can"
          .. " know of makes the news, and nobody calls. OFF: you hear of their acts only by asking. Covert acts are never told.",
          opts = { { 2, "HAILS AND NEWS" }, { 1, "NEWS ONLY" }, { 0, "OFF" } } },
    },
    ["OPORD1"] = {   -- GEMINI SPEC-EMERGENCE-1 E5 (#175/#6): SETTINGS > MILITARY > AI FORCES (CLAUDE 972: ORDERS was past X4's 170 rows).
        { "m_opordOps", "MILITARY", "AI FORCES", "choice", "Realm military operations",
          "ACTIVE: realms and coalitions plan and run multi-step military operations using their own warships in response to"
          .. " real threats and losses; your ships are never taken. COALITIONS ONLY: only multi-realm coalitions launch"
          .. " coordinated operations. OFF: pauses new realm operations.",
          opts = { { 2, "ACTIVE" }, { 1, "COALITIONS ONLY" }, { 0, "OFF" } } },
    },
    ["SURVEY1"] = {   -- GEMINI SPEC-SURVEY-BROKER-1 (#193): SETTINGS > POLITICAL > DIPLOMACY.
        { "p_surveyBroker", "POLITICAL", "DIPLOMACY", "choice", "Survey and derelict leads",
          "PROBES AND DERELICTS: envoys and captains can sell sector resource surveys from their scouts and probes, plus"
          .. " verified coordinates of ownerless ships spotted within their radar range (ownership is checked live before"
          .. " any credits move; nothing is spawned). PROBES ONLY: resource survey packets only; no derelict hull leads."
          .. " OFF: clears pending offers and pauses new survey scanning.",
          opts = { { 2, "PROBES AND DERELICTS" }, { 1, "PROBES ONLY" }, { 0, "OFF" } } },
    },
}
if DebugError then DebugError("[AICHAT][ROWS] aic_rows_codex.lua loaded") end
