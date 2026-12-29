-- aic_compiler.lua - SPEC-912 PHASE 1: THE PROVIDER REGISTRY (contract 4.1, 11 "Extract provider contracts with byte-level
-- parity"). Every fragment of a person's briefing gets a NAME, a place in the compiled order (contract 4.5, sections A-J), an
-- authority class (contract 4.3: how far the model may trust it) and an owner.
--
-- Phase 1 only names and measures what the conversation already sends. SendDirectChat (aic_uix.lua) marks where each
-- provider's text begins - AI_Influence.PromptMark(id, sys), a statement between appends that never touches the text - and
-- PromptEnd reads the marks back as spans: per turn, which providers spoke and how many characters each spent. Not one byte
-- of the prompt changes (tools/compilergate_test.py: every census fixture byte for byte, every byte owned by a registered
-- provider, every span opening the way its provider does). Phase 2's compiler assembles from this registry; each provider
-- it extracts must reproduce the span it replaces.
-- Switch: SETTINGS > OTHER > CONNECTION "Briefing record in the log" (COMPILER.trace): OFF / SUMMARY / FULL. It decides only
-- what is written to the debug log; the prompt is the same either way. Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][PROMPT] " .. tostring(m)) end end

A.COMPILER = A.COMPILER or {}
if A.COMPILER.layout == nil then A.COMPILER.layout = "classic" end   -- DEC-104: keep the baseline until floor-model proof
if A.COMPILER.trace == nil then A.COMPILER.trace = 1 end   -- 0 OFF, 1 SUMMARY (one line a turn), 2 FULL (+ each span's opening)

-- contract 4.5: the compiled order. Phase 1 records each provider's intended section; the conversation still builds in its
-- historical order, and the trace shows where the two differ (the Phase 2 work list).
A.PROMPT_SECTIONS = { A = "invariants", B = "identity", C = "situation", D = "obligations", E = "character", F = "evidence",
    G = "capabilities", H = "contracts", I = "output", J = "conversation" }
-- contract 4.3: what a provider's text is allowed to claim
A.PROMPT_AUTHORITY = {
    rules = "instruction or procedural contract - not world state",
    engine = "a fresh engine read - the current observable state",
    ledger = "a committed AiLive record (rank, pact, case, receipt book)",
    history = "a real past event or receipt",
    observed = "what this person saw or was told, by source",
    assessed = "intelligence or trade knowledge - credibility and age marked",
    mixed = "items labelled one by one (news: engine facts beside reports and rumours)",
    code = "the faction's canonical Code of service",
    minted = "the person's own minted character (persona, traits) - stable, not world state",
    dice = "an outcome the dice already decided this turn",
}

A.PROVIDERS = A.PROVIDERS or {}
A.PROVIDER_LIST = A.PROVIDER_LIST or {}

-- a provider descriptor: id, mode, section (A-J), authority, owner (module / issue), fn (the existing block function, when the
-- fragment already is one: ready for Phase 2), sig (the Lua pattern its text opens with - the gate proves each span is the
-- provider it is named for; false = no stable opening, with the reason in why)
function A.RegisterProvider(d)
    if type(d) ~= "table" or type(d.id) ~= "string" or d.id == "" then return false, "a provider needs an id" end
    if A.PROVIDERS[d.id] then return false, "duplicate provider " .. d.id end
    if not A.PROMPT_SECTIONS[d.section or ""] then return false, d.id .. ": section must be A-J" end
    if not A.PROMPT_AUTHORITY[d.authority or ""] then return false, d.id .. ": unknown authority class " .. tostring(d.authority) end
    if d.sig == nil then return false, d.id .. ": sig missing (a pattern, or false with why)" end
    d.mode = d.mode or "conversation"
    A.PROVIDERS[d.id] = d
    A.PROVIDER_LIST[#A.PROVIDER_LIST + 1] = d.id
    return true
end

local function P(id, section, authority, owner, sig, fn, why)
    local ok, err = A.RegisterProvider({ id = id, section = section, authority = authority, owner = owner, sig = sig, fn = fn, why = why })
    if not ok then log("REGISTRY " .. tostring(err)) end
end

-- THE CONVERSATION (SendDirectChat), in the order it builds today. sig patterns are anchored at the span's first byte.
-- the head
P("conv.identity",      "B", "engine",  "aic_uix #213",        "^You are ")
P("rule.length",        "A", "rules",   "aic_truthclass S6",   "^ Reply in ")
P("rule.truth",         "A", "rules",   "aic_truthclass S1",   "^ [HG][OR][WO]")
P("char.lens",          "E", "minted",  "aic_truthclass S2d",  "^ HOW YOU TAKE WHAT YOU HEAR", "HearingLens")
P("rule.deceive",       "A", "rules",   "aic_uix #228b / S2e", "^ You MAY deceive")
-- who they are
P("char.persona",       "B", "minted",  "aic_uix #213",        "^ Your established persona: ")
P("char.backstory",     "B", "minted",  "aic_uix #245",        "^ Your history: ")
P("char.quirks",        "B", "minted",  "aic_uix #245",        "^ Your quirks ")
P("role.post",          "B", "rules",   "aic_uix #302",        "^ YOUR POST: ")
P("role.clearance",     "B", "ledger",  "aic_clearance CL1",   "^ YOUR SECURITY CLEARANCE: ", "ClearanceLine")
-- business they can see
P("econ.broker",        "C", "assessed", "aic_uix #290",       false, "BrokerPromptBlock", "opening varies")
P("econ.hire",          "C", "engine",  "aic_hire #783",       "^ JOB OFFER", "HirePromptBlock")
P("econ.ledger",        "C", "ledger",  "aic_ledger #784",     false, "LedgerPromptBlock", "opening varies")
P("econ.station_books", "C", "engine",  "aic_business #891",   false, "StnPromptBlock", "opening varies")
P("econ.supply",        "C", "engine",  "aic_supply #787",     false, "SupplyPromptBlock", "opening varies")
P("econ.loans",         "C", "ledger",  "aic_loans #892",      false, "LoanPromptBlock", "opening varies")
P("fleet.named_ships",  "C", "engine",  "aic_uix #580",        false, nil, "opening varies")
P("rank.chain",         "D", "ledger",  "aic_rank",            false, "RankPromptBlock", "opening varies")
P("law.foreign",        "F", "code",    "aic_law #887",        "^ THE LAW YOU SERVE UNDER", "LawPromptForeign")
P("intel.trade",        "F", "assessed", "aic_uix #319",       "^ TRADE KNOWLEDGE", "TradePromptBlock")
P("council.peace",      "D", "ledger",  "aic_strategy #721",   false, "StratPeacePromptBlock", "opening varies")
P("council.assoc",      "D", "ledger",  "aic_assoc #788",      false, "AssocPromptBlock", "opening varies")
P("char.temper",        "E", "observed", "aic_temper #683",    false, "TemperPromptBlock", "opening varies")
P("dice.attempt",       "H", "dice",    "aic_phrase #886",     false, "DndPromptFor", "opening varies")
P("econ.inspect",       "C", "engine",  "aic_inspect #896",    false, "InspectPromptBlock", "opening varies")
-- standing contracts
P("rule.own_crew",      "A", "rules",   "aic_uix own crew",    "^ YOU SERVE THE PLAYER")
P("contract.payments",  "H", "rules",   "aic_uix #298",        "^ REAL PAYMENTS")
P("contract.items",     "H", "rules",   "aic_uix",             "^ ROLEPLAY ITEMS")
P("contract.deliverable", "H", "rules", "aic_uix #298-s2",     "^ When a payment buys trade information")
P("contract.security",  "H", "rules",   "aic_uix",             "^ STATION SECURITY")
-- the world around them
P("world.standing",     "C", "engine",  "aic_uix",             "^ The player's current standing")
P("world.location",     "C", "engine",  "aic_uix",             "^ You are located in ")
P("world.places",       "C", "engine",  "aic_uix #334",        false, "PlacesPromptBlock", "opening varies")
P("fleet.own",          "C", "engine",  "aic_uix #342",        "^\n\nYOUR FLEET", "FleetPromptBlock")
P("fleet.available",    "C", "engine",  "aic_uix #343",        "^\n\nFREE SHIPS HERE", "AvailablePromptBlock")
P("world.threat",       "C", "engine",  "aic_uix #356",        "^\n\nTHREAT", "ThreatPromptBlock")
P("plan.current",       "D", "ledger",  "aic_uix #373",        false, "PlanPromptBlock", "opening varies")
P("receipts.outcomes",  "C", "history", "aic_uix #506",        false, "OutcomeBlock", "opening varies")
P("situation.current",  "C", "mixed",   "MEMORY-PAGES-1",     false)
P("orders.queue",       "C", "engine",  "aic_uix #706",        false, "OrderQueueBlock", "opening varies")
P("orders.group",       "D", "rules",   "aic_orders #491",     false, "OrdersGroupBlock", "opening varies")
P("doctrine.taught",    "F", "ledger",  "aic_uix #349",        "^\n\n", "DoctrinePromptBlock")
P("ship.cargo",         "C", "engine",  "aic_uix #325",        "^\n\n", "CargoPromptBlock")
P("ship.state",         "C", "engine",  "aic_uix",             "^ Your ship is ")
P("world.nearby",       "C", "engine",  "aic_uix",             "^ Nearby stations you know of: ")
P("rule.real_places",   "A", "rules",   "aic_uix",             "^ Only reference these real places")
P("world.traffic",      "C", "engine",  "aic_uix",             "^ Ship traffic around you right now: ")
-- them and the player
P("rel.trust",          "E", "ledger",  "aic_uix",             "^ Your trust in this player is ")
P("rel.bond",           "E", "ledger",  "aic_uix",             "^ On a personal level the player is ")
P("rel.bond_gate",      "E", "rules",   "aic_uix",             "^ ", "BondGate")
P("rel.pact",           "D", "ledger",  "aic_uix",             "^ You and this player already share a standing ")
-- what they have heard
P("news.galactic",      "F", "mixed",   "aic_uix WorldEventLines", "^ Recent galactic news you are aware of: ")
P("realm.service",    "F", "ledger",  "aic_uix",             false, nil, "opening varies")
P("realm.rivals",     "F", "ledger",  "aic_rivals",          false, "RivalsPromptBlock", "opening varies")
P("realm.veteran",    "F", "ledger",  "aic_uix",             false, nil, "opening varies")
P("realm.reinforce",  "F", "ledger",  "aic_uix",             false, nil, "opening varies")
P("intel.confidential", "F", "assessed", "aic_uix",            "^ [CI][On][Nt][FE]")   -- " CONFIDENTIAL" or, with clearances (CL1), " Intelligence"
P("rule.intel_grounding", "A", "rules", "aic_uix",             "^ INTELLIGENCE GROUNDING: ")
P("memory.player",      "F", "observed", "aic_truthclass S4",  false, "MemBlockFor", "opening varies")
-- what they answer with
P("output.json",        "I", "rules",   "aic_uix",             "^ Respond ONLY with a JSON object%.")
P("contract.diplomacy", "H", "rules",   "aic_uix #221b",       "^ If the player makes a diplomatically SIGNIFICANT")
P("output.mint_persona", "I", "rules",  "aic_uix #213",        "^ Also include \"persona\"")
P("output.mint_history", "I", "rules",  "aic_uix #245",        "^ Also include \"backstory\"")
P("obligation.grievance", "D", "ledger", "aic_uix",            "^ UNRESOLVED GRIEVANCE: ")
P("obligation.debt",    "D", "ledger",  "aic_uix",             "^ OUTSTANDING DEBT: ")
P("contract.issue_orders", "H", "rules", "aic_uix",            "^ When the player orders you, ISSUE the order")
P("contract.refuse",    "H", "rules",   "aic_truthclass S7",   "^ If you will NOT carry out an order", "RefusePromptLine")
P("contract.captain",   "G", "rules",   "aic_uix captain manual", "^ You captain the player!s ship ")
P("contract.partnership", "H", "rules", "aic_uix",             "^ If \226\128\148 and ONLY if \226\128\148 the player has clearly just agreed")
P("history.recalled",   "J", "observed", "aic_uix #507",       false, nil, "opening varies")
P("realm.known",      "F", "ledger",  "aic_uix #541",        "^\n\n", "FacKnownBlock")
P("aid.turn",           "D", "ledger",  "aic_uix #539",        false, "AidTurn", "opening varies")
P("warneed.turn",       "D", "ledger",  "aic_uix #564",        false, "WarNeedTurn", "opening varies")
P("gov.block",          "D", "ledger",  "aic_uix #530",        "^\n\n[TY][HO][EU]")
-- the player's line (the last user message), in the order it is built
P("turn.player",        "J", "observed", "aic_uix",            false, nil, "the player's own words")
P("turn.receipts",      "C", "history", "aic_uix #569d #577b", "^\n\n")
P("turn.temper_note",   "E", "observed", "aic_temper #683b",   false, "TemperUserNote", "opening varies")
P("turn.cite_note",     "F", "observed", "aic_uix #685",       false, "CiteUserNote", "opening varies")
P("turn.dice_note",     "H", "dice",    "aic_phrase #683c",    "^\n\n%[", "DiceUserNote")
P("turn.order_now",     "C", "engine",  "aic_uix #724e",       false, "OrderNowNote", "opening varies")
P("turn.bluff_note",    "H", "dice",    "aic_truthclass S2e",  "^\n\n%[", "BluffUserNote")
P("turn.price_note",    "A", "rules",   "aic_replygate #130",  "^\n\n%[", "PriceUserNote")
P("turn.doctrine_note", "A", "ledger",  "aic_inherit #199",    "^\n\n%[", "DoctrineRecordNote")
P("turn.report_note",   "H", "assessed", "aic_replygate batch101", "^\n\n%[", "BluffReportUserNote")

-- #912 P2d CAPS (contract 9.3), DIAGNOSTIC: nothing is cut - a provider past its cap, or a briefing past the budget, is
-- flagged in the record ("!>cap"), so growth over a long campaign is seen before it costs. Caps sit on the providers whose
-- size grows with play (memories, receipts, news, doctrine, the chain, what the faction knows). Set by judgement 2026-10-28,
-- each at least 1.3x the largest size seen in the census or live (rank.chain 7,217; doctrine 3,075; world.places 1,335 live).
-- history.recalled, receipts.outcomes, orders.queue and plan.current never spoke in the census: their caps are guesses until
-- the record shows them live.
local CAPS = { ["news.galactic"] = 1500, ["memory.player"] = 2500, ["history.recalled"] = 3000, ["receipts.outcomes"] = 2500,
    ["doctrine.taught"] = 4000, ["rank.chain"] = 9500, ["world.places"] = 2000, ["fleet.own"] = 2500, ["realm.known"] = 1500,
    ["char.temper"] = 2000, ["intel.confidential"] = 1500, ["intel.trade"] = 1200, ["orders.queue"] = 1500, ["plan.current"] = 2000 }
for id, n in pairs(CAPS) do if A.PROVIDERS[id] then A.PROVIDERS[id].max = n end end
if A.COMPILER.budget == nil then A.COMPILER.budget = 48000 end   -- bytes of system prompt; the owned captain's is ~42-45 K today

A.COMPILE_SLICE_BUDGET_MS = A.COMPILE_SLICE_BUDGET_MS or 2.0
A.COMPILE_SLICE_MAX_ITEMS = A.COMPILE_SLICE_MAX_ITEMS or 12

-- ---- the trace: marks are (id, offset) pairs in two reused arrays (the system prompt, the player's line) - no per-turn garbage
local S, U = { n = 0 }, { n = 0 }
local TM = { mode = "", who = "", req = 0 }
local EV = {}   -- #912 P2b provider id -> { inc = {evidence ids}, skip = {"id reason"}, older = n } for this turn
local reqSeq = 0

local function compileClock()
    if A.PerfTickClock then return A.PerfTickClock() end
    if A.PerfClock then return A.PerfClock() end
    return (os and os.clock) and os.clock() or 0
end

local function markLen(M, id, len)
    local n = M.n + 1
    M.n = n
    M[2 * n - 1], M[2 * n] = id, len or 0
end

-- #912 P2a the turn: who is being briefed, as what, where and when (the trace's header; contract 4.1 "turn descriptor")
function A.PromptBegin(mode, who, ctx)
    TM.mode, TM.who, S.n, U.n = tostring(mode or ""), tostring(who or ""), 0, 0
    S.payload = nil
    reqSeq = reqSeq + 1
    TM.req = reqSeq
    ctx = type(ctx) == "table" and ctx or {}
    TM.role, TM.fac, TM.sector = tostring(ctx.role or ""), tostring(ctx.real_facid or ctx.faction_id or ""), tostring(ctx.psector or "")
    TM.owned = (tostring(ctx.npc_owned or "") == "1") and "1" or "0"
    TM.t = GetCurTime and math.floor(tonumber(GetCurTime()) or 0) or 0
    TM.sit = nil
    for k in pairs(EV) do EV[k] = nil end
end
-- #912 C5a the situation of this decision (aic_situation.lua), for the briefing record only
function A.PromptSituation(s)
    TM.sit = (A.SituationLine and type(s) == "table") and A.SituationLine(s) or nil
    if A.SituationTrace then A.SituationTrace(s, TM.mode) end
end

-- #912 P2b a collector for the evidence one provider used and left out this turn - nil when the record is OFF, so a provider
-- that is handed nil does no bookkeeping at all
function A.PromptWhy(id)
    if (tonumber(A.COMPILER.trace) or 0) <= 0 then return nil end
    EV[id] = { inc = {}, skip = {} }
    return EV[id]
end

-- #912 P2c a short, stable content id (contract 4.2 content_hash): djb2 over the bytes, six hex digits
function A.PromptHash(s)
    local h = 5381
    s = tostring(s or "")
    for i = 1, #s do h = (h * 33 + s:byte(i)) % 4294967296 end
    return string.format("%06x", h % 16777216)
end

-- #912 P2c which of his memories about the player went in - each by its content id and where it came from (the card's own
-- provenance: game_observed, player_claim, npc_claim ...; "marked" = an engine-filed memory with its source in the text) -
-- and which on his card did not (FULL lists them). recalled = the memory search chose them for this line; otherwise they
-- are the top of what he may share (VisibleFacts).
function A.PromptFacts(id, card, lines, recalled)
    local ev = A.PromptWhy(id)
    if not ev or type(lines) ~= "table" then return end
    local src, raw, prose = {}, {}, A.FactForDisplay or tostring
    local facts = (type(card) == "table" and type(card.facts) == "table") and card.facts or {}
    for _, f in ipairs(facts) do
        local t = tostring(f.t or "")
        local p = t:find("^%s*%[[%a ]+%]") and "marked" or tostring(f.p or "?")
        src[t], raw[t] = p, t
        local okp, pt = pcall(prose, t)
        if okp and pt then src[tostring(pt)], raw[tostring(pt)] = p, t end
    end
    -- the id is always the card's own text, so one memory keeps one id whether it went in or not
    local used = {}
    for _, l in ipairs(lines) do
        local s = tostring(l)
        used[raw[s] or s] = true
        ev.inc[#ev.inc + 1] = "m:" .. A.PromptHash(raw[s] or s) .. "(" .. (src[s] or "?") .. ")"
    end
    for _, f in ipairs(facts) do
        local t = tostring(f.t or "")
        if not used[t] then
            ev.skip[#ev.skip + 1] = "m:" .. A.PromptHash(t) .. " " .. (recalled and "not recalled for this line" or "not among those he shares")
        end
    end
end

local function mark(M, id, text)
    local n = M.n + 1
    M.n = n
    M[2 * n - 1], M[2 * n] = id, #(text or "")
end

-- the provider `id` starts here: everything appended to sys from now until the next mark is its text
function A.PromptMark(id, sys) mark(S, id, sys) end
local defaultPromptMark = A.PromptMark
-- #912 P5a where provider `id` began this turn (the latest mark of it), or nil when it has not spoken
function A.PromptMarkAt(id)
    for i = S.n, 1, -1 do if S[2 * i - 1] == id then return S[2 * i] end end
    return nil
end
-- the same, on the player's line (user = the content of the last user message so far)
function A.PromptMarkUser(id, user) mark(U, id, user) end

-- #912 P2b THE COMPILER ASSEMBLES (SPEC-416 v2 Phase 2). An extracted provider renders its own span (aic_providers.lua):
-- render(T) -> text (marked, then appended), "" (marked, adds nothing) or nil (does not speak this turn: no mark). The call
-- stands where the inline block stood, so the order, the text and the marks are what they were. A provider with no render
-- means aic_providers.lua did not load: the briefing would lose that part, so it is said on every turn, never silently.
function A.Render(id, sys, T)
    local p = A.PROVIDERS[id]
    if not (p and p.render) then
        log("BRIEFING BROKEN: provider " .. tostring(id) .. " has no render (aic_providers.lua not loaded?)")
        return sys
    end
    -- a render that fails costs its own part, said on every turn - never the whole briefing (an error inside the turn's callback
    -- chain ended the turn with no reply and no word: found extracting group 5, where a render read a value not yet on the turn)
    local ok, s = pcall(p.render, T)
    if not ok then
        log("BRIEFING BROKEN: provider " .. tostring(id) .. " failed: " .. tostring(s))
        return sys
    end
    if s == nil then return sys end
    A.PromptMark(id, sys)
    return sys .. s
end
local defaultRender = A.Render
-- the same on the player's line: a note that rides on his message (marked where it starts in the message, then appended)
function A.RenderUser(id, content, T)
    local p = A.PROVIDERS[id]
    if not (p and p.render) then
        log("BRIEFING BROKEN: provider " .. tostring(id) .. " has no render (aic_providers.lua not loaded?)")
        return content
    end
    local ok, s = pcall(p.render, T)
    if not ok then
        log("BRIEFING BROKEN: provider " .. tostring(id) .. " failed: " .. tostring(s))
        return content
    end
    if s == nil then return content end
    A.PromptMarkUser(id, content)
    return content .. s
end

local function spans(M, total)
    local out = {}
    for i = 1, M.n do
        local at = M[2 * i]
        local nxt = (i < M.n) and M[2 * i + 2] or total
        local text = M.payload and M.payload[i]
        out[i] = { id = M[2 * i - 1], at = at, n = nxt - at, known = A.PROVIDERS[M[2 * i - 1]] ~= nil,
            textAt = text and text.at, textN = text and text.n }
    end
    return out
end

-- DEC-104: layout runs after the ordinary renders and manual trim. Keep every provider's text and authority.
local sourceLabels = {
    rules = "", engine = "Current game state", ledger = "Saved record", history = "Past event",
    observed = "Observation or testimony", assessed = "Assessment", mixed = "Mixed sources, see labels",
    code = "Service code", minted = "Character", dice = "Decided roll",
}

local function sectionConversation(sys)
    if sys == "" then return sys end
    if S.n == 0 or S[2] ~= 0 then return sys end
    local groups = {}
    for _, span in ipairs(spans(S, #sys)) do
        local provider = A.PROVIDERS[span.id]
        if span.n < 0 or span.at < 0 or span.at + span.n > #sys or not provider
            or not A.PROMPT_SECTIONS[provider.section] or sourceLabels[provider.authority] == nil then
            return sys
        end
        if span.n > 0 then
            local section = provider.section
            groups[section] = groups[section] or {}
            groups[section][#groups[section] + 1] = span
        end
    end

    local parts, offset = {}, 0
    S.n, S.payload = 0, {}
    for section in ("ABCDEFGHIJ"):gmatch(".") do
        for i, span in ipairs(groups[section] or {}) do
            local label = sourceLabels[A.PROVIDERS[span.id].authority]
            local frame = i == 1 and ((offset > 0 and "\n\n" or "") .. "## " .. A.PROMPT_SECTIONS[section]:upper() .. "\n")
                or "\n"
            frame = frame .. "- " .. (label ~= "" and ("[" .. label .. "] ") or "")
            local index = S.n + 1
            S.n, S[2 * index - 1], S[2 * index] = index, span.id, offset
            S.payload[index] = { at = offset + #frame, n = span.n }
            parts[index] = frame .. sys:sub(span.at + 1, span.at + span.n)
            offset = offset + #parts[index]
        end
    end
    return table.concat(parts)
end

-- read the marks back: spans of the system prompt and of the player's line; log them; keep the last for the gate and /raw
function A.PromptEnd(sys, messages)
    sys = sys or ""
    local user = (type(messages) == "table" and messages[#messages] and messages[#messages].content) or ""
    local tr = { mode = TM.mode, who = TM.who, sys = #sys, sp = spans(S, #sys), user = #user, up = spans(U, #user), hist = 0, turns = 0,
        req = TM.req, role = TM.role, fac = TM.fac, owned = TM.owned, sector = TM.sector, t = TM.t, ev = {}, sit = TM.sit,
        layout = S.payload and "sectioned" or "classic" }
    for k, v in pairs(EV) do tr.ev[k] = v end
    if type(messages) == "table" then
        for i = 2, #messages - 1 do tr.hist = tr.hist + #(messages[i].content or "") end
        tr.turns = math.max(0, #messages - 2)
    end
    tr.first, tr.ufirst = (S.n > 0) and S[2] or -1, (U.n > 0) and U[2] or -1   -- each first mark must sit at byte 0
    A._lastTrace = tr
    local lvl = tonumber(A.COMPILER.trace) or 0
    if lvl > 0 then
        local parts, unk = {}, {}
        for _, s in ipairs(tr.sp) do
            if s.n > 0 then
                local ev = tr.ev[s.id]   -- #912 P2b the evidence it carried, and how much it left out
                local cap = A.PROVIDERS[s.id] and A.PROVIDERS[s.id].max   -- #912 P2d
                parts[#parts + 1] = s.id .. "=" .. s.n .. ((cap and s.n > cap) and ("!>" .. cap) or "") .. ((ev and (#ev.inc > 0 or #ev.skip > 0))
                    and ("[" .. table.concat(ev.inc, " ") .. ((#ev.skip > 0) and (" | " .. #ev.skip .. " left out") or "") .. "]") or "")
            end
            if not s.known then unk[#unk + 1] = s.id end
        end
        local up = {}
        for _, s in ipairs(tr.up) do if s.n > 0 then up[#up + 1] = s.id .. "=" .. s.n end end
        log("#" .. tr.req .. " " .. tr.mode .. " " .. tr.who .. " " .. tr.role .. " of " .. tr.fac .. (tr.owned == "1" and " (yours)" or "")
            .. " in " .. tr.sector .. " t=" .. tr.t .. " system=" .. tr.sys
            .. ((tr.sys > (tonumber(A.COMPILER.budget) or math.huge)) and ("!>" .. A.COMPILER.budget) or "")   -- #912 P2d
            .. (tr.layout == "sectioned" and " layout=sectioned" or "")
            .. " history=" .. tr.turns .. "/" .. tr.hist
            .. " line=" .. tr.user .. " | " .. table.concat(parts, " ") .. " || " .. table.concat(up, " ")
            .. ((#unk > 0) and (" || UNREGISTERED " .. table.concat(unk, ",")) or "")
            .. ((tr.sit and tr.sit ~= "") and (" || sit=[" .. tr.sit .. "]") or ""))   -- #912 C5a
        if lvl > 1 then
            -- #912 P2b why each piece of evidence was left out (the provider's own tests)
            for id, ev in pairs(tr.ev) do
                if #ev.skip > 0 or ev.older then
                    log("  " .. id .. " left out: " .. table.concat(ev.skip, "; ") .. (ev.older and ("; " .. ev.older .. " older not read") or ""))
                end
            end
            for _, s in ipairs(tr.sp) do
                -- the opening words, never a character cut in half (a cut UTF-8 sequence is dropped whole)
                local at, n = s.textAt or s.at, s.textN or s.n
                local head = sys:sub(at + 1, at + math.min(n, 90)):gsub("\n", " ")
                if s.n > 0 then log("  " .. s.id .. " " .. s.n .. ": " .. (head:gsub("[\192-\255][\128-\191]*$", ""))) end
            end
        end
    end
    return tr
end

-- #912 PHASE 2 C1 (SPEC-416 v2 s11, contract 4.1): THE COMPILER. CompileDecisionEnvironment(turn, cb) compiles one decision's
-- environment from its mode's plan (A.PLANS[mode] - the conversation's is in aic_providers.lua): each provider's inclusion test,
-- the turn's own reads in their place, the providers' renders, the passes over the text and the messages. The caller keeps the
-- transport (SendDirectChat sends what this returns). turn = { mode, T (the turn the renders read: ctx, card, text, token),
-- relevantFacts }. Returns - and hands cb - the result:
--   system, messages, included (the providers that spoke, in order), skipped ({ id, why }: an inclusion test said no, or the
--   provider had nothing to say), steps (the reads made, in order), chars (id -> chars this turn), T, mode.
-- No plan for the mode: said, and nil - never a half-built briefing.
-- #912 M1 (contract 4.1 fetch / 4.4 "retrieve, then compose"): a plan may carry plan.fetch = { { name, fn(T, turn, done) } ... } -
-- retrieval that waits on the game (a recall, the officer's context). Every fetch runs first, in order, each calling done() when
-- it has what it needs; only then is the briefing built, in one synchronous pass - so two decisions compiled at once can never
-- interleave in the shared briefing record. A plan with no fetch compiles at once and returns its result; with one, the result
-- comes through cb (the return value is then nil). A fetch that never calls done() sends nothing - as before the compiler.
local function materializeSys(state)
    if #state.sysParts == 0 then return "" end
    if #state.sysParts > 1 then
        state.sysParts = { table.concat(state.sysParts) }
        state.sysLen = #(state.sysParts[1])
    end
    return state.sysParts[1]
end

local function renderInto(id, state, T)
    local p = A.PROVIDERS[id]
    if not (p and p.render) then
        log("BRIEFING BROKEN: provider " .. tostring(id) .. " has no render (aic_providers.lua not loaded?)")
        return
    end
    local ok, s = pcall(p.render, T)
    if not ok then
        log("BRIEFING BROKEN: provider " .. tostring(id) .. " failed: " .. tostring(s))
        return
    end
    if s == nil then return end
    if type(s) ~= "string" then s = tostring(s) end
    markLen(S, id, state.sysLen)
    if s ~= "" then
        state.sysParts[#state.sysParts + 1] = s
        state.sysLen = state.sysLen + #s
    end
end

local function withTrace(job, fn)
    local pS, pU, pTM, pEV = S, U, TM, EV
    S, U, TM, EV = job.S, job.U, job.TM, job.EV
    local ok, r1, r2, r3 = pcall(fn)
    S, U, TM, EV = pS, pU, pTM, pEV
    if not ok then error(r1, 0) end
    return r1, r2, r3
end

local function skipEntry(res, id, why)
    res.skipped[#res.skipped + 1] = { id = id, why = why }
end

local function skipAllEntries(res, items, why)
    for _, e in ipairs(items) do
        if e.r then skipEntry(res, e.r, why)
        elseif e.g then skipAllEntries(res, e.items, why) end
    end
end

local function execEntry(e, T, turn, res, state, stack)
    if e.r then
        if e.when and not e.when(T) then
            skipEntry(res, e.r, e.why or "its test said no")
        else
            local n = S.n
            if A.Render == defaultRender and A.PromptMark == defaultPromptMark then
                renderInto(e.r, state, T)
            else
                local ns = A.Render(e.r, materializeSys(state), T)
                ns = tostring(ns or "")
                state.sysParts = (ns ~= "" and { ns } or {})
                state.sysLen = #ns
            end
            if S.n > n then res.included[#res.included + 1] = e.r
            else skipEntry(res, e.r, "nothing to say this turn") end
        end
    elseif e.s then
        e.fn(T, turn, materializeSys(state))   -- #912 M1 a step may read the briefing so far (the plan review logs its size)
        res.steps[#res.steps + 1] = e.s
    elseif e.g then
        if e.when(T) then
            stack[#stack + 1] = { list = e.items, idx = 1 }
        else
            skipAllEntries(res, e.items, e.why)
        end
    elseif e.x then
        local out = tostring(e.fn(T, materializeSys(state)) or "")
        state.sysParts = (out ~= "" and { out } or {})
        state.sysLen = #out
    elseif e.m then
        local sys = materializeSys(state)
        if turn.mode == "conversation" and A.COMPILER.layout == "sectioned" then sys = sectionConversation(sys) end
        res.messages = e.fn(T, sys, turn)
        state.sysParts = (sys ~= "" and { sys } or {})
        state.sysLen = #sys
    end
end

function A.CompileDecisionEnvironment(turn, cb)
    turn = type(turn) == "table" and turn or {}
    local plan = A.PLANS and A.PLANS[turn.mode or ""]
    if not plan then
        log("COMPILER: no plan for mode " .. tostring(turn.mode) .. " - nothing compiled")
        if cb then cb(nil) end
        return nil
    end
    local T = type(turn.T) == "table" and turn.T or {}
    turn.T = T
    local function prepSituation()
        -- C5e: retrieval needs the actual situation, not a builder run after the reads. Attempt once even on failure.
        if not turn._situationBuilt then
            turn._situationBuilt = true
            if T.situation == nil and A.SITUATION and A.SITUATION[turn.mode] then
                local okS, sit = pcall(A.SITUATION[turn.mode], T)
                if okS and type(sit) == "table" then T.situation = sit else log("SITUATION " .. tostring(turn.mode) .. " not built: " .. tostring(sit)) end
            end
        end
    end
    local fetch = (type(plan.fetch) == "table") and plan.fetch or {}
    local hasPendingFetch = (#fetch > 0 and not turn._fetched)
    local usePaced = (turn.paced == true and type(cb) == "function" and A._frameWorkPaced == true and type(A.FrameWorkEnqueue) == "function")
    if hasPendingFetch or not usePaced then
        prepSituation()
    end
    if hasPendingFetch then
        local T0, i, fetched = T, 0, {}
        local function nextFetch()
            i = i + 1
            local f = fetch[i]
            if not f then
                turn._fetched = fetched
                A.CompileDecisionEnvironment(turn, cb)
                return
            end
            local called = false
            f.fn(T0, turn, function()
                if called then return end
                called = true
                fetched[#fetched + 1] = f.name
                nextFetch()
            end)
        end
        nextFetch()
        return nil
    end

    if usePaced then
        local job = { S = { n = 0 }, U = { n = 0 }, TM = { mode = "", who = "", req = 0 }, EV = {} }
        local res, stack, state
        local function enqueueEnd()
            A.FrameWorkEnqueue("compile:end", function()
                withTrace(job, function()
                    if state.msgEntry then
                        execEntry(state.msgEntry, T, turn, res, state, stack)
                        state.msgEntry = nil
                    end
                    local sys = materializeSys(state)
                    A.PromptEnd(sys, res.messages)
                    res.system = sys
                    res.chars = {}
                    for _, s in ipairs((A._lastTrace and A._lastTrace.sp) or {}) do res.chars[s.id] = (res.chars[s.id] or 0) + s.n end
                end)
                cb(res)
            end)
        end
        local function enqueueStep()
            A.FrameWorkEnqueue("compile:step", function()
                local done = false
                withTrace(job, function()
                    local t0 = compileClock()
                    local budgetMs = math.max(0.1, tonumber(A.COMPILE_SLICE_BUDGET_MS) or 2.0)
                    local maxItems = math.max(1, math.floor(tonumber(A.COMPILE_SLICE_MAX_ITEMS) or 12))
                    local itemsRun = 0
                    while #stack > 0 do
                        local top = stack[#stack]
                        if top.idx > #(top.list) then
                            stack[#stack] = nil
                        else
                            local e = top.list[top.idx]
                            top.idx = top.idx + 1
                            if e.m then
                                state.msgEntry = e
                                done = true
                                break
                            end
                            execEntry(e, T, turn, res, state, stack)
                            itemsRun = itemsRun + 1
                            if itemsRun >= maxItems or (compileClock() - t0) * 1000 >= budgetMs then
                                break
                            end
                        end
                    end
                    while #stack > 0 and stack[#stack].idx > #(stack[#stack].list) do
                        stack[#stack] = nil
                    end
                    if #stack == 0 then done = true end
                end)
                if done or state.msgEntry then
                    enqueueEnd()
                else
                    enqueueStep()
                end
            end)
        end
        A.FrameWorkEnqueue("compile:sit", function()
            prepSituation()
            withTrace(job, function()
                res = { mode = turn.mode, included = {}, skipped = {}, steps = {}, fetched = turn._fetched or {}, T = T }
                res.situation = T.situation
                A.PromptBegin(turn.mode, T.token, T.ctx)
                A.PromptSituation(T.situation)
                stack = { { list = plan, idx = 1 } }
                state = { sysParts = {}, sysLen = 0, msgEntry = nil }
            end)
            enqueueStep()
        end)
        return nil
    end

    local res = { mode = turn.mode, included = {}, skipped = {}, steps = {}, fetched = turn._fetched or {}, T = T }
    res.situation = T.situation
    A.PromptBegin(turn.mode, T.token, T.ctx)
    A.PromptSituation(T.situation)
    local stack = { { list = plan, idx = 1 } }
    local state = { sysParts = {}, sysLen = 0, msgEntry = nil }
    while #stack > 0 do
        local top = stack[#stack]
        if top.idx > #(top.list) then
            stack[#stack] = nil
        else
            local e = top.list[top.idx]
            top.idx = top.idx + 1
            execEntry(e, T, turn, res, state, stack)
        end
    end
    local sys = materializeSys(state)
    A.PromptEnd(sys, res.messages)
    res.system = sys
    res.chars = {}
    for _, s in ipairs((A._lastTrace and A._lastTrace.sp) or {}) do res.chars[s.id] = (res.chars[s.id] or 0) + s.n end
    if cb then cb(res) end
    return res
end

log("aic_compiler.lua loaded")
