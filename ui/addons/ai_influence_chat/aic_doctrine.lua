-- aic_doctrine.lua - #598 GH #30 SPEC-598 DOCTRINE DOCUMENTS.
--
-- Ken 2026-10-22: "Allow the player to write their own doctrine, this way they can delegate their own doctrine down to
-- their officers, or allow their own officers to have their own doctrine which they will use and update as they win or
-- lose battles ... These doctrine files should act as a permanent knowledge ... This should be a toggleable setting."
--
-- S1: THE PLAYER'S DOCTRINE DOCUMENT + THE TOGGLES. A document is a short list of tenets (one sentence each, at most
-- 12 - it rides in prompts, and the floor model follows a few clear rules better than an essay). The player writes it
-- in the hub (DOCTRINE -> OUR DOCTRINE); every officer of theirs receives it as standing guidance. An order from the
-- player always comes first; doctrine fills the gaps orders leave. Officers' own lessons (SPEC-356, card.doctrine)
-- are kept or set aside by a toggle. Faction documents (S2) and after-action amendment (S3) build on this store.
-- Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}

local function log(msg)
    if DebugError then DebugError("[AICHAT][DOCTRINE] " .. tostring(msg)) end
end

-- CODEX SPEC754: optional command grounding, persisted by the existing Tune card.
AI_Influence.COMMAND_CONTEXT = AI_Influence.COMMAND_CONTEXT or {}
if AI_Influence.COMMAND_CONTEXT.skills == nil then AI_Influence.COMMAND_CONTEXT.skills = true end
if AI_Influence.COMMAND_CONTEXT.area == nil then AI_Influence.COMMAND_CONTEXT.area = true end
-- END CODEX SPEC754
AI_Influence.DOC_MAX, AI_Influence.DOC_MAXLEN, AI_Influence.DOC_V = 12, 200, 1
AI_Influence.DOC_SCOPES = { ["fleet-structure"] = true, engagement = true, logistics = true, risk = true, general = true }
-- the toggles (hub SETTINGS -> DOCTRINE). Documents OFF = the mod behaves exactly as before this spec.
AI_Influence.DOC_CFG = AI_Influence.DOC_CFG or { enabled = true, officerOwn = true, amend = true }
AI_Influence._docs = AI_Influence._docs or { player = {} }

-- DOCTRINE-2 phase 1 (Ken approved 2026-11-17, ledger DOCTRINE-2): doctrine by BRANCH. Every tenet belongs to one branch;
-- an officer hears COMMAND doctrine plus the branch of what his ship is doing - its current order, else its standing order,
-- else its purpose - so a mining pilot no longer carries combat tenets. The old headings read as their branch (engagement =
-- combat, logistics = supply, risk / fleet-structure / general = command); nothing in a save changes. An unknown ship or
-- order means he hears all of it, as before. "Doctrine by branch" OFF (SETTINGS > MILITARY > DOCTRINE) = all of it.
if AI_Influence.DOC_CFG.routing == nil then AI_Influence.DOC_CFG.routing = true end
AI_Influence.DOC_BRANCHES = { "command", "combat", "offensive", "defensive", "supply", "extraction", "construction", "recon" }
local BRANCH_ALIAS = { general = "command", risk = "command", ["fleet-structure"] = "command", conduct = "command",
    engagement = "combat", attack = "offensive", offence = "offensive", offense = "offensive", defence = "defensive",
    defense = "defensive", logistics = "supply", trade = "supply", mining = "extraction", salvage = "extraction",
    building = "construction", reconnaissance = "recon", scouting = "recon" }
for _, b in ipairs(AI_Influence.DOC_BRANCHES) do AI_Influence.DOC_SCOPES[b] = true end
for a in pairs(BRANCH_ALIAS) do AI_Influence.DOC_SCOPES[a] = true end
-- pure: a tenet's heading -> its branch
function AI_Influence.DocBranch(scope)
    local s = tostring(scope or ""):lower()
    for _, b in ipairs(AI_Influence.DOC_BRANCHES) do if b == s then return b end end
    return BRANCH_ALIAS[s] or "command"
end
-- RU: the same branches under their Russian names ("боевая: никогда не преследовать...")
local BRANCH_RU = { ["командование"] = "command", ["общая"] = "command", ["боевая"] = "combat", ["бой"] = "combat",
    ["наступление"] = "offensive", ["атака"] = "offensive", ["оборона"] = "defensive", ["защита"] = "defensive",
    ["снабжение"] = "supply", ["торговля"] = "supply", ["добыча"] = "extraction", ["строительство"] = "construction",
    ["разведка"] = "recon" }
-- UTF-8-safe lower: string.lower is byte-wise and leaves Cyrillic alone in the game (or mangles it elsewhere)
local function docLower(s)
    s = tostring(s or "")
    s = s:gsub("[A-Z]", function(c) return string.char(c:byte() + 32) end)
    s = s:gsub("\208([\144-\159])", function(c) return "\208" .. string.char(c:byte() + 32) end)   -- A-P
    s = s:gsub("\208([\160-\175])", function(c) return "\209" .. string.char(c:byte() - 32) end)   -- R-YA
    s = s:gsub("\208\129", "\209\145")   -- YO
    return s
end
-- the orders the mod already issues, by branch (others - moves, waits, docking - fall back to the ship's purpose)
local ORDER_BRANCH = { Attack = "offensive", AttackInRange = "offensive", Patrol = "offensive", TacticalOrder = "offensive",
    ProtectPosition = "defensive", ProtectShip = "defensive", ProtectStation = "defensive", Escort = "defensive",
    Police = "defensive", AICOpordProtect = "defensive", AICTrafficIntercept = "defensive", Flee = "combat",
    AICCarrierStandoff = "combat", AICCarrierRecall = "combat", AICWingWithdraw = "combat",
    TradeRoutine = "supply", SingleBuy = "supply", SingleSell = "supply", Middleman = "supply", GetSupplies = "supply",
    RestockSubordinates = "supply", MiningRoutine = "extraction", SalvageRoutine = "extraction",
    SalvageInRadius = "extraction", CollectDropsInRadius = "extraction", Explore = "recon" }
local PURPOSE_BRANCH = { fight = "combat", trade = "supply", mine = "extraction", build = "construction", auxiliary = "supply" }
-- pure: (current or standing order id, ship purpose) -> branch, or nil when neither says
function AI_Influence.DocBranchOf(orderdef, purpose)
    return ORDER_BRANCH[tostring(orderdef or "")] or PURPOSE_BRANCH[tostring(purpose or ""):lower()]
end
-- pure: does an officer of `branch` hear a tenet filed under `scope`? (nil branch = he hears everything)
function AI_Influence.DocHears(scope, branch)
    if branch == nil then return true end
    local b = AI_Influence.DocBranch(scope)
    if b == "command" or b == branch then return true end
    if b == "combat" then return branch == "offensive" or branch == "defensive" end
    if branch == "combat" then return b == "offensive" or b == "defensive" end
    return false
end
-- live: the branch of the officer this turn is with (nil = unknown -> no filtering). Only his OWN ship: the turn's ctx.ship,
-- or the open channel's ship when this ctx is the conversation on screen; a report or letter without a ship is not routed.
local lastBranchLog = {}
function AI_Influence.DocBranchForCtx(ctx)
    if not AI_Influence.DOC_CFG.enabled or AI_Influence.DOC_CFG.routing == false or type(ctx) ~= "table" then return nil end
    local ok, br, why = pcall(function()
        local id
        if ctx.ship ~= nil and tostring(ctx.ship) ~= "" and ConvertStringTo64Bit then
            local okc, v = pcall(ConvertStringTo64Bit, tostring(ctx.ship))
            if okc and v and v ~= 0 then id = v end
        end
        if not id and ctx == AI_Influence._lastCtx then id = AI_Influence._ctxShip end
        if not id then
            local cp = tostring(ctx.npc_purpose or "")
            if cp ~= "" then return AI_Influence.DocBranchOf(nil, cp), "none, purpose " .. cp end
            return nil
        end
        local q = AI_Influence.OrderQueueRead and AI_Influence.OrderQueueRead(id) or nil
        local def = q and ((q.orders and q.orders[1] and q.orders[1].def) or (q.default and q.default.def)) or nil
        local okp, purpose = pcall(GetComponentData, id, "primarypurpose")
        purpose = okp and purpose or nil
        return AI_Influence.DocBranchOf(def, purpose), tostring(def or "none") .. ", purpose " .. tostring(purpose or "unknown")
    end)
    if not ok then return nil end
    local who = tostring(ctx.target or "?")
    if br and lastBranchLog[who] ~= br then
        lastBranchLog[who] = br
        log("DOCTRINE branch " .. br .. " for " .. who .. " (order " .. tostring(why) .. ")")
    end
    return br
end

-- pure: add a tenet. "engagement: never chase into enemy space" sets the scope; plain text is general.
-- Returns the list and nil, or the list and the reason it was refused.
function AI_Influence.DocAdd(list, text, src, day)
    list = type(list) == "table" and list or {}
    local t = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ")
    local scope = "general"
    local sc, rest = t:match("^([%a%-]+)%s*:%s*(.+)$")
    if sc and AI_Influence.DOC_SCOPES[sc:lower()] then scope, t = sc:lower(), rest end
    if scope == "general" then
        -- RU: a Russian heading ("боевая: ...", "разведка: ...") names the branch too
        local rsc, rrest = t:match("^([^%s:]+)%s*:%s*(.+)$")
        local b = rsc and BRANCH_RU[docLower(rsc)]
        if b then scope, t = b, rrest end
    end
    if #t < 4 then return list, "too short - one clear sentence" end
    if #t > AI_Influence.DOC_MAXLEN then return list, "too long - keep a tenet to one sentence (" .. AI_Influence.DOC_MAXLEN .. " characters)" end
    if #list >= AI_Influence.DOC_MAX then return list, "the document is full (" .. AI_Influence.DOC_MAX .. " tenets) - remove one first" end
    for _, d in ipairs(list) do
        if tostring(d.t):lower() == t:lower() then return list, "already in the document" end
    end
    list[#list + 1] = { t = t, scope = scope, src = src or "player", d = tonumber(day) or 0, w = 0, l = 0 }
    return list, nil
end

function AI_Influence.DocRemove(list, i)
    if type(list) ~= "table" or not list[i] then return list, false end
    table.remove(list, i)
    return list, true
end

-- pure: the document as prompt lines (with its record once it has one); with a branch, only what that officer hears
function AI_Influence.DocLines(list, branch)
    local out = {}
    for _, d in ipairs(type(list) == "table" and list or {}) do
      if AI_Influence.DocHears == nil or AI_Influence.DocHears(d.scope, branch) then
        local rec = ""
        local w, l = tonumber(d.w) or 0, tonumber(d.l) or 0
        if w + l > 0 then rec = " [record: " .. w .. " won, " .. l .. " lost]" end
        out[#out + 1] = "- " .. tostring(d.t) .. " (" .. tostring(d.scope or "general") .. ")" .. rec
      end
    end
    return out
end

-- DOCTRINE-FIT-1: canonical doctrine readers for cross-system consumers.
-- Honors DOC_CFG.enabled (false -> empty) and DocHears (branch routing + command scope).
function AI_Influence.DocTenets(branch, docs)
    if AI_Influence.DOC_CFG and AI_Influence.DOC_CFG.enabled == false then return {} end
    local effBranch = branch
    if AI_Influence.DOC_CFG and AI_Influence.DOC_CFG.routing == false then effBranch = nil end
    local list = (type(docs) == "table") and docs
        or (AI_Influence._docs and type(AI_Influence._docs.player) == "table" and AI_Influence._docs.player)
        or {}
    local out = {}
    for _, d in ipairs(list) do
        if type(d) == "table" and type(d.t) == "string" and d.t ~= "" then
            if (not effBranch) or AI_Influence.DocHears == nil or AI_Influence.DocHears(d.scope, effBranch) then
                out[#out + 1] = d
            end
        end
    end
    return out
end

function AI_Influence.DocTenetLines(branch, docs)
    local out = {}
    for _, d in ipairs(AI_Influence.DocTenets(branch, docs)) do
        out[#out + 1] = "- " .. tostring(d.t) .. " (" .. tostring(d.scope or "general") .. ")"
    end
    return out
end

-- #776 DOCTRINE-AWARE REFUSAL (Research Gate "Doctrine-aware commander refusal"; its verdict: free-text doctrine is context,
-- never authority - only a STRUCTURED clause with a deterministic predicate may stop an order, and the player can override).
-- One clause kind, read from the player's own doctrine lines with an exact pattern, only when the place resolves to a real
-- sector the fleet knows: a GEOFENCE ("Never enter Getsu Fune", "Stay out of Hatikvah's Choice"). Any other line stays
-- prose - it informs the officer and blocks nothing. An order step whose sector is fenced is refused, naming the clause;
-- "override doctrine" / "regardless of doctrine" in the player's own words lifts that guard for that order (and is recorded).
local FENCE_PATTERNS = { "^never enter (.+)$", "^do not enter (.+)$", "^don't enter (.+)$", "^stay out of (.+)$", "^keep out of (.+)$",
                         "^never go to (.+)$", "^do not go to (.+)$", "^no ships? in (.+)$", "^never send ships? to (.+)$" }
-- RU: the same fences in Russian ("никогда не входить в Бездна", "держаться подальше от ...")
local FENCE_PATTERNS_RU = { "^никогда не входить в (.+)$", "^не входить в (.+)$", "^не заходить в (.+)$",
    "^никогда не заходить в (.+)$", "^никогда не лететь в (.+)$", "^не лететь в (.+)$",
    "^держаться подальше от (.+)$", "^держитесь подальше от (.+)$", "^никогда не в (.+)$",
    "^никаких кораблей в (.+)$", "^не посылать корабли в (.+)$", "^не отправлять корабли в (.+)$",
    "^не входить в сектор (.+)$", "^никогда не входить в сектор (.+)$", "^избегать (.+)$" }
local function normSec(s)
    s = docLower(s):gsub("[%.!;,]+$", ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub("^the ", ""):gsub("%s+sector$", "")
    return s
end
-- pure: one doctrine line -> a clause { kind = "geofence", sector = <the real name>, text } or nil (stays prose)
function AI_Influence.DocClauseParse(text, sectors)
    local t = normSec(text)
    for _, pat in ipairs(FENCE_PATTERNS) do
        local place = t:match(pat)
        if place then
            place = normSec(place)
            for _, s in ipairs(sectors or {}) do
                if normSec(s) == place then return { kind = "geofence", sector = s, text = tostring(text) } end
            end
            return nil   -- a fence on a place we cannot name exactly blocks nothing
        end
    end
    -- RU: Russian fences (case-insensitive, the sector name is compared in lower case too)
    local tr = docLower(t)
    for _, pat in ipairs(FENCE_PATTERNS_RU) do
        local place = tr:match(pat)
        if place then
            place = normSec(docLower(place)):gsub("^сектор%s+", ""):gsub("%s+сектор$", "")
            for _, s in ipairs(sectors or {}) do
                if docLower(normSec(s)) == place then return { kind = "geofence", sector = s, text = tostring(text) } end
            end
            return nil   -- a fence on a place we cannot name exactly blocks nothing
        end
    end
    return nil
end
-- CLAUDE #104 part 2 (AGENT-WAYS hook, review note on the board): the place a fence names, whether it resolves or not, so the
-- doctrine board can warn "blocks nothing" instead of keeping silent -> the place as written (normalised), or nil (no fence)
function AI_Influence.DocFencePlace(text)
    local t = normSec(text)
    for _, pat in ipairs(FENCE_PATTERNS) do
        local place = t:match(pat)
        if place then return normSec(place) end
    end
    local tr = docLower(t)
    for _, pat in ipairs(FENCE_PATTERNS_RU) do
        local place = tr:match(pat)
        if place then return (normSec(docLower(place)):gsub("^сектор%s+", ""):gsub("%s+сектор$", "")) end
    end
    return nil
end
local function roleFenceTarget(text)
    local t = normSec(text)
    for _, pat in ipairs({ "^never enter (.+)$", "^do not enter (.+)$", "^don't enter (.+)$", "^stay out of (.+)$", "^keep out of (.+)$",
                           "^never go to (.+)$", "^do not go to (.+)$", "^no ships? in (.+)$", "^never send ships? to (.+)$",
                           "^do not commit fleets? to (.+)$", "^never commit fleets? to (.+)$",
                           "^do not commit ships? to (.+)$", "^never commit ships? to (.+)$" }) do
        local place = t:match(pat)
        if place then
            place = normSec(place):gsub("%s+without orders$", ""):gsub("%s+unless ordered$", "")
            place = place:gsub("^all%s+", ""):gsub("^any%s+", ""):gsub("^our%s+", "")
            local scope = "player"
            if place:match("^enemy%s+") then
                scope = "enemy"
                place = place:gsub("^enemy%s+", "")
            end
            place = place:gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+sectors?$", ""):gsub("s$", "")
            if place == "critical" or place == "contested" or place == "border" or place == "core" then
                return place, scope
            end
        end
    end
    return nil, nil
end
function AI_Influence.DocClauses(list, sectors)
    local out = {}
    local allowed
    if type(sectors) == "table" and #sectors > 0 then
        allowed = {}
        for _, s in ipairs(sectors) do allowed[normSec(s)] = true end
    end
    for _, d in ipairs(type(list) == "table" and list or {}) do
        local c = AI_Influence.DocClauseParse(d.t, sectors)
        if c then
            out[#out + 1] = c
        elseif AI_Influence.ResolveDoctrineSectorRole then
            local roleKey, scope = roleFenceTarget(d.t)
            if roleKey then
                local resolved = {}
                if scope == "enemy" and AI_Influence._sectorRoles and AI_Influence._sectorRoles.bySec then
                    local seen = {}
                    for _, rec in pairs(AI_Influence._sectorRoles.bySec) do
                        if type(rec) == "table" and rec.known == true and type(rec.facs) == "table" then
                            for fid, e in pairs(rec.facs) do
                                if fid ~= "player" and e.role == roleKey and not seen[normSec(rec.name)] then
                                    seen[normSec(rec.name)] = true
                                    resolved[#resolved + 1] = rec.name
                                end
                            end
                        end
                    end
                    table.sort(resolved)
                else
                    resolved = AI_Influence.ResolveDoctrineSectorRole("player", roleKey, false)
                end
                for _, s in ipairs(resolved) do
                    if not allowed or allowed[normSec(s)] then
                        out[#out + 1] = { kind = "geofence", sector = s, role = roleKey, text = tostring(d.t) }
                    end
                end
            end
        end
    end
    return out
end
-- pure: the player's own words lift the doctrine guard for this order
function AI_Influence.DocOverride(said)
    local t = " " .. tostring(said or ""):lower() .. " "
    for _, k in ipairs({ "override doctrine", "override the doctrine", "override our doctrine", "regardless of doctrine", "regardless of our doctrine",
                         "ignore doctrine", "ignore the doctrine", "despite doctrine", "despite our doctrine", "doctrine aside", "set doctrine aside" }) do
        if t:find(k, 1, true) then return true end
    end
    -- RU: "несмотря на доктрину", "игнорируй доктрину", "вопреки доктрине", "отменить доктрину"
    local tr = docLower(said)
    for _, k in ipairs({ "несмотря на доктрину", "несмотря на нашу доктрину", "вопреки доктрине", "вопреки нашей доктрине",
                         "игнорируй доктрину", "игнорировать доктрину", "отменить доктрину", "отмени доктрину", "доктрина не важна" }) do
        if tr:find(k, 1, true) then return true end
    end
    return false
end
-- pure: the gate -> kept steps, refusal (nil), overridden clauses (list)
function AI_Influence.ApplyDoctrineGate(olist, said, clauses)
    if type(clauses) ~= "table" or #clauses == 0 then return olist, nil, {} end
    local over = AI_Influence.DocOverride(said)
    local keep, refused, overridden = {}, {}, {}
    for _, st in ipairs(olist or {}) do
        local hit
        if type(st) == "table" and st.sector and tostring(st.sector) ~= "" then
            for _, c in ipairs(clauses) do
                if c.kind == "geofence" and normSec(st.sector) == normSec(c.sector) then hit = c end
            end
        end
        if hit and not over then
            refused[#refused + 1] = hit
        else
            if hit then overridden[#overridden + 1] = hit end
            keep[#keep + 1] = st
        end
    end
    local why
    if #refused > 0 then
        why = "our doctrine says \"" .. refused[1].text .. "\" - I will not send ships into " .. refused[1].sector
            .. " unless you order it regardless of doctrine"
    end
    return keep, why, overridden
end
local function knownSectorsFor(ctx)
    local ks = AI_Influence.KnownSectors and AI_Influence.KnownSectors(ctx) or {}
    if #ks > 0 then return ks end
    local out = {}
    pcall(function()
        if not (GetClusters and GetSectors and GetComponentData) then return end
        for _, cl in ipairs(GetClusters(true) or {}) do
            for _, secObj in ipairs(GetSectors(cl) or {}) do
                if GetComponentData(secObj, "isknown") ~= false then
                    local nm = GetComponentData(secObj, "name")
                    if nm and nm ~= "" then out[#out + 1] = nm end
                end
            end
        end
    end)
    return out
end
function AI_Influence.PlayerDoctrineClauses(ctx)
    if AI_Influence.DocHydrate and not AI_Influence._docHydrated then pcall(AI_Influence.DocHydrate) end
    if not AI_Influence.DOC_CFG.enabled then return {} end
    return AI_Influence.DocClauses(AI_Influence._docs and AI_Influence._docs.player, knownSectorsFor(ctx))
end

-- #104 part 2: when ApplyDoctrineGate cuts an officer's own plan step in PLANREVIEW, write one line on his
-- record and ORDER FLOW ('<ship> did not go to <sector>: our doctrine "<tenet>".'), once per (officer, sector,
-- tenet) until the plan changes. Doctrine OFF -> clauses is {}, nothing written.
AI_Influence._docPlanCutSeen = AI_Influence._docPlanCutSeen or {}
local function parseRosterShipNames(roster)
    local names = {}
    for entry in tostring(roster or ""):gmatch("([^;]+)") do
        local shipCode, rest = entry:match("^%s*(%u%u%u%-%d%d%d)%s+(.-)%s*$")
        if shipCode and shipCode ~= "" then
            local nm = tostring(rest or ""):gsub("%s+order=.*$", ""):gsub("%s*%[OFFICER[^%]]*%]$", ""):gsub("%s*%([%w_]+%)$", ""):gsub("^%s+", ""):gsub("%s+$", "")
            if nm ~= "" and not nm:find(shipCode, 1, true) then
                names[shipCode] = nm .. " " .. shipCode
            elseif nm ~= "" then
                names[shipCode] = nm
            else
                names[shipCode] = shipCode
            end
        end
    end
    return names
end
function AI_Influence.DocRecordPlanCut(olist, clauses, f, roster)
    if type(f) ~= "table" then return 0 end
    local cmdCode = tostring(f.cmdid or "")
    local seed = tostring(f.cmdrseed or "")
    local officerKey = (seed ~= "" and seed ~= "nil") and seed or cmdCode
    if officerKey == "" then return 0 end
    local curPlan = tostring(f.plan or "")
    local memo = AI_Influence._docPlanCutSeen[officerKey]
    if type(memo) ~= "table" or memo.plan ~= curPlan then
        memo = { plan = curPlan, seen = {} }
        AI_Influence._docPlanCutSeen[officerKey] = memo
    end
    if type(olist) ~= "table" or #olist == 0 or type(clauses) ~= "table" or #clauses == 0 then return 0 end
    local rosterNames = parseRosterShipNames(roster)
    local ownShip = tostring(f.ship or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local ownLabel = (ownShip ~= "" and cmdCode ~= "" and not ownShip:find(cmdCode, 1, true)) and (ownShip .. " " .. cmdCode)
        or (ownShip ~= "" and ownShip or cmdCode)
    local lines, flowSteps = {}, {}
    for _, st in ipairs(olist) do
        local hit
        if type(st) == "table" and st.sector and tostring(st.sector) ~= "" then
            for _, c in ipairs(clauses) do
                if c.kind == "geofence" and normSec(st.sector) == normSec(c.sector) then hit = c end
            end
        end
        if hit then
            local dedupKey = normSec(hit.sector) .. "|" .. tostring(hit.text or ""):lower()
            if not memo.seen[dedupKey] then
                memo.seen[dedupKey] = true
                local who = tostring(st.who or ""):gsub("^%s+", ""):gsub("%s+$", "")
                local shipCode = who:upper():match("%u%u%u%-%d%d%d")
                local shipLabel, stepTo
                if who == "" or who:lower() == "self" or (shipCode and shipCode == cmdCode) then
                    shipLabel = (ownLabel ~= "") and ownLabel or "The ship"
                elseif shipCode then
                    shipLabel = rosterNames[shipCode] or shipCode
                    stepTo = shipCode
                else
                    shipLabel = who
                    stepTo = who
                end
                local line = shipLabel .. " did not go to " .. tostring(hit.sector) .. ": our doctrine \"" .. tostring(hit.text) .. "\"."
                lines[#lines + 1] = line
                local verb = tostring(st.verb or "move"):lower()
                flowSteps[#flowSteps + 1] = "step " .. #flowSteps + 1 .. " " .. verb .. (stepTo and (" to " .. stepTo) or "") .. ": SKIPPED - " .. line
            end
        end
    end
    if #lines == 0 then return 0 end
    if AI_Influence.TrackerRecordOutcome and cmdCode ~= "" then
        pcall(AI_Influence.TrackerRecordOutcome, { cmdid = cmdCode, auto = "1", lines = table.concat(flowSteps, "; ") })
    end
    if seed ~= "" and seed ~= "nil" then
        local tok = "npc" .. seed:gsub("%-", "m")
        local lane = AI_Influence.WithCard or function(t, fn)
            if not (AI_Influence.LoadCard and AI_Influence.StoreCard) then return end
            AI_Influence.LoadCard(t, function(card)
                card = (type(card) == "table") and card or (AI_Influence.NewCard and AI_Influence.NewCard() or {})
                fn(card)
                AI_Influence.StoreCard(t, card)
            end)
        end
        lane(tok, function(card)
            if AI_Influence.AddCardFact then
                for _, line in ipairs(lines) do
                    AI_Influence.AddCardFact(card, line:sub(1, 300), "game_observed", 7, "report")
                end
            end
        end)
    end
    return #lines
end

-- the block every player officer receives (empty when documents are off or the player wrote nothing)
function AI_Influence.PlayerDoctrineBlock(ctx)   -- #884 m3 ctx: the turn's own (no ctx: the conversation on screen's)
    if not AI_Influence.DOC_CFG.enabled then return "" end
    if #AI_Influence.DocLines(AI_Influence._docs.player) == 0 then return "" end
    -- DOCTRINE-2: only the command doctrine and his own branch's (all of it when the branch is unknown or routing is OFF)
    local branch = AI_Influence.DocBranchForCtx and AI_Influence.DocBranchForCtx(ctx) or nil
    local lines = AI_Influence.DocLines(AI_Influence._docs.player, branch)
    -- #776 a fence is a standing RESTRICTION the officer holds even against an order, unless the player overrides it
    local fences = {}
    for _, c in ipairs(AI_Influence.PlayerDoctrineClauses(ctx or AI_Influence._lastCtx)) do fences[#fences + 1] = c.sector end
    if #lines == 0 and #fences == 0 then return "" end
    if branch and #lines == 0 then lines = { "- (nothing written yet for the " .. branch .. " branch or the whole command)" } end
    local roleMap = AI_Influence.SectorRoleDoctrineLines and AI_Influence.SectorRoleDoctrineLines(AI_Influence._docs.player, "player") or nil
    return "\n\nFLEET DOCTRINE ISSUED BY YOUR COMMANDER (the player) - your standing guidance for how this fleet fights,"
        .. " moves and supplies itself. An order from the player always comes first; doctrine fills the gaps orders"
        .. " leave. Apply it, and say so when a situation tests it:\n" .. table.concat(lines, "\n")
        .. (roleMap and ("\n" .. roleMap) or "")
        .. (branch and ("\n(These are the command doctrine and the " .. branch .. " doctrine - the part that governs what your ship is doing now.)") or "")
        .. ((#fences > 0) and ("\nSTANDING RESTRICTION: you do not take ships into " .. table.concat(fences, ", ") .. " - not even on an order -"
            .. " unless the player orders it regardless of doctrine. If he asks, say so plainly and name the rule.") or "")
end

-- may an officer use his OWN lessons? (documents off = as before this spec: yes)
function AI_Influence.DocOfficerOwn()
    if not AI_Influence.DOC_CFG.enabled then return true end
    return AI_Influence.DOC_CFG.officerOwn ~= false
end

-- ---------------------------------------------------------------- persistence (versioned save cards, GH #4 rule)
local DOC_TOKEN, CFG_TOKEN = "aic_doctrine", "aic_doctrine_cfg"
function AI_Influence.DocSave()
    if not (AI_Influence.StoreCard and AI_Influence.NewCard) then return end
    local c = AI_Influence.NewCard()
    c.v, c.docs = AI_Influence.DOC_V, AI_Influence._docs
    AI_Influence.StoreCard(DOC_TOKEN, c)
end
function AI_Influence.DocCfgSet(key, v)
    if AI_Influence.DOC_CFG[key] == nil then return false end
    AI_Influence.DOC_CFG[key] = v and true or false
    if AI_Influence.StoreCard and AI_Influence.NewCard then
        local c = AI_Influence.NewCard()
        c.v = AI_Influence.DOC_V
        for k, val in pairs(AI_Influence.DOC_CFG) do c[k] = val end
        AI_Influence.StoreCard(CFG_TOKEN, c)
    end
    log("DOCTRINE setting " .. key .. " = " .. tostring(AI_Influence.DOC_CFG[key]))
    return true
end
function AI_Influence.DocHydrate()
    if AI_Influence._docHydrated or not AI_Influence.LoadCard then return end
    AI_Influence._docHydrated = true
    AI_Influence.LoadCard(DOC_TOKEN, function(card)
        if type(card) == "table" and type(card.docs) == "table" then
            for k, v in pairs(card.docs) do if type(v) == "table" then AI_Influence._docs[k] = v end end
            log("DOCTRINE documents restored: player " .. #(AI_Influence._docs.player or {}) .. " tenet(s)")
        end
    end)
    AI_Influence.LoadCard(CFG_TOKEN, function(card)
        if type(card) ~= "table" then return end
        for k in pairs(AI_Influence.DOC_CFG) do
            if card[k] ~= nil then AI_Influence.DOC_CFG[k] = card[k] and true or false end
        end
        log("DOCTRINE settings restored: documents " .. (AI_Influence.DOC_CFG.enabled and "ON" or "OFF")
            .. ", officers' own " .. (AI_Influence.DOC_CFG.officerOwn and "ON" or "OFF") .. ", amend " .. (AI_Influence.DOC_CFG.amend and "ON" or "OFF"))
    end)
end

-- the player's edits (from the hub)
function AI_Influence.PlayerDoctrineAdd(text)
    -- #884 m9 a tenet is the player's words: square brackets fold and role headers go (aic_temper PlayerLineClean). Every
    -- officer reads it beside the game's own "[record: N won, M lost]", and a typed record would read as the fleet's real one.
    text = (AI_Influence.PlayerLineClean and AI_Influence.PlayerLineClean(text)) or (tostring(text or ""):gsub("%[", "("):gsub("%]", ")"))
    local day = (AI_Influence.GameDay and AI_Influence.GameDay()) or 0
    local _, why = AI_Influence.DocAdd(AI_Influence._docs.player, text, "player", day)
    if why then log("DOCTRINE tenet refused: " .. why) return false, why end
    AI_Influence.DocSave()
    log("DOCTRINE the player added: " .. tostring(AI_Influence._docs.player[#AI_Influence._docs.player].t))
    return true
end
function AI_Influence.PlayerDoctrineRemove(i)
    local d = AI_Influence._docs.player[i]
    local _, ok = AI_Influence.DocRemove(AI_Influence._docs.player, i)
    if ok then AI_Influence.DocSave(); log("DOCTRINE the player removed: " .. tostring(d and d.t)) end
    return ok
end

-- ---------------------------------------------------------------- S2 FACTION DOCTRINE DOCUMENTS
-- Every faction keeps a document. It starts from a few lore tenets (seeded once), rides in its leaders' Council
-- (SPEC-588) as OUR DOCTRINE, and the Council may change ONE rule per sitting through its own JSON - only with a
-- result from the engine facts as the reason. No extra model calls: the Council was convening anyway.
AI_Influence.FACTION_DOCTRINE_SEED = {
    argon = { "Hold the Federation's sectors first; carry a war to the enemy only with superior numbers.",
              "Protect trade lanes and civilian traffic - the economy is the Federation's strength." },
    antigone = { "Defend our few sectors at all costs; we cannot afford to lose ground.",
                 "Fight beside the Argon when our interests align." },
    alliance = { "Avoid open war; hold our space and let the zealots exhaust themselves." },
    hatikvah = { "We are small - avoid pitched battles and fight only to protect our stations.",
                 "Trade and friends are our shields; warships are the last resort." },
    teladi = { "War is a cost: fight only when the profit or our survival is clear.",
               "Protect stations and trade convoys before chasing enemy fleets." },
    ministry = { "Order before expansion: secure Teladi space and its revenue." },
    paranid = { "Commit our capital ships decisively against the unworthy.",
                "Hold the holy sectors; never yield ground to heretics." },
    holyorder = { "Strike the Godrealm's apostates wherever they are weak.",
                  "Faith before caution: a bold attack is a holy duty." },
    split = { "Strike first and strike hard; the strong take and the weak yield.",
              "Never retreat while the enemy still bleeds." },
    freesplit = { "Defend our independence; strike the Patriarchy where it is thin." },
    fallensplit = { "Raid and harry; we lack the strength for set battles." },
    boron = { "Defend, never conquer: our fleets protect the Kingdom and its friends.",
              "Seek peace whenever honour and safety allow." },
    terran = { "Hold the Protectorate's borders with overwhelming force.",
               "Trust the Argon no further than our guns can reach." },
    pioneers = { "Survive first: defend Segaris and keep our supply lines open." },
}
AI_Influence.FACTION_DOCTRINE_DEFAULT = { "Defend our sectors and stations; fight to win, not to die." }
AI_Influence.DOC_AMEND_MAX = 8
AI_Influence.FACTION_DOCTRINE_ORDER = {
    "argon", "antigone", "terran", "pioneers", "paranid", "holyorder",
    "alliance", "teladi", "ministry", "split", "freesplit", "boron", "hatikvah", "fallensplit"
}
local RESERVED_DOCS = { player = true, recs = true, amendments = true, none = true }

local function recordFactionAmendment(fac, entry)
    AI_Influence._docs.amendments = type(AI_Influence._docs.amendments) == "table" and AI_Influence._docs.amendments or {}
    local H = type(AI_Influence._docs.amendments[fac]) == "table" and AI_Influence._docs.amendments[fac] or {}
    table.insert(H, 1, entry)
    while #H > AI_Influence.DOC_AMEND_MAX do table.remove(H) end
    AI_Influence._docs.amendments[fac] = H
end

-- the faction's document, seeded from lore the first time it is needed (nil when documents are off)
function AI_Influence.FactionDoctrine(fac)
    if not AI_Influence.DOC_CFG.enabled then return nil end
    fac = tostring(fac or "")
    if fac == "" or RESERVED_DOCS[fac] then return nil end
    local list = AI_Influence._docs[fac]
    if type(list) ~= "table" or #list == 0 then
        list = {}
        for _, t in ipairs(AI_Influence.FACTION_DOCTRINE_SEED[fac] or AI_Influence.FACTION_DOCTRINE_DEFAULT) do
            AI_Influence.DocAdd(list, t, "faction", 0)
        end
        AI_Influence._docs[fac] = list
        AI_Influence.DocSave()
        log("DOCTRINE " .. fac .. " seeded with " .. #list .. " tenet(s) from its lore")
    end
    return list
end

-- the Council's block: numbered rules, and (when amending is on) how to change ONE of them
function AI_Influence.FactionDoctrineBlock(fac)
    local list = AI_Influence.FactionDoctrine(fac)
    if not list or #list == 0 then return "" end
    local L = {}
    for i, d in ipairs(list) do
        local w, l = tonumber(d.w) or 0, tonumber(d.l) or 0
        L[#L + 1] = i .. ". " .. tostring(d.t) .. ((w + l > 0) and (" [record: " .. w .. " won, " .. l .. " lost]") or "")
    end
    local s = "\nOUR DOCTRINE - our standing rules for how our fleets fight:\n" .. table.concat(L, "\n")
    if AI_Influence.DOC_CFG.amend then
        s = s .. '\nIf the facts above show one of our rules has FAILED us or a new one is needed, you may change ONE: add'
            .. ' "doctrine":{"change":"revise|add|drop","which":<rule number, for revise or drop>,"tenet":"<the new rule,'
            .. ' one sentence, for revise or add>","because":"<the result in the facts that proves it>"} to your JSON.'
            .. ' Change nothing without a reason in the facts; most councils change nothing.'
    end
    return s
end

-- pure: read ONE doctrine change from the Council's raw reply and apply it. Returns a description, or nil + reason.
function AI_Influence.FactionDoctrineAmend(fac, raw)
    if not (AI_Influence.DOC_CFG.enabled and AI_Influence.DOC_CFG.amend) then return nil, "amending is off" end
    fac = tostring(fac or "")
    if fac == "" or RESERVED_DOCS[fac] then return nil, "no document" end
    local t = tostring(raw or "")
    local blk = t:match('"doctrine"%s*:%s*(%b{})')
    if not blk then return nil, "no change" end
    local ch = (blk:match('"change"%s*:%s*"([^"]+)"') or ""):lower()
    if ch == "keep" or ch == "" then return nil, "kept" end
    local because = blk:match('"because"%s*:%s*"([^"]*)"') or ""
    if #because < 8 then return nil, "refused - a change needs the result that justifies it" end
    local list = AI_Influence._docs[fac]
    if type(list) ~= "table" then return nil, "no document" end
    local which = tonumber(blk:match('"which"%s*:%s*"?(%d+)'))
    local tenet = blk:match('"tenet"%s*:%s*"([^"]*)"') or ""
    local day = (AI_Influence.GameDay and AI_Influence.GameDay()) or 0
    local whyShort = because:sub(1, 160)
    if ch == "drop" then
        if not (which and list[which]) then return nil, "refused - no rule " .. tostring(which) end
        if #list <= 1 then return nil, "refused - a faction keeps at least one rule" end
        local old, oldScope = tostring(list[which].t or ""), tostring(list[which].scope or "general")
        table.remove(list, which)
        recordFactionAmendment(fac, { change = "drop", which = which, tenet = "", was = old, scope = oldScope, why = whyShort, d = day })
        AI_Influence.DocSave()
        return "dropped rule " .. which .. " (\"" .. tostring(old) .. "\") because " .. because
    elseif ch == "revise" then
        if not (which and list[which]) then return nil, "refused - no rule " .. tostring(which) end
        local clean = tenet:gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ")
        local scope = list[which].scope or "general"
        local sc, rest = clean:match("^([%a%-]+)%s*:%s*(.+)$")
        if sc and AI_Influence.DOC_SCOPES[sc:lower()] then scope, clean = sc:lower(), rest end
        if #clean < 4 or #clean > AI_Influence.DOC_MAXLEN then return nil, "refused - the revised rule must be one sentence" end
        for k, d in ipairs(list) do
            if k ~= which and tostring(d.t):lower() == clean:lower() then return nil, "refused - already in the document" end
        end
        local old = tostring(list[which].t or "")
        list[which] = { t = clean, scope = scope, src = "learned", d = day, w = 0, l = 0, was = old, why = whyShort }
        recordFactionAmendment(fac, { change = "revise", which = which, tenet = clean, was = old, scope = scope, why = whyShort, d = day })
        AI_Influence.DocSave()
        return "revised rule " .. which .. " to \"" .. clean .. "\" (was \"" .. tostring(old) .. "\") because " .. because
    elseif ch == "add" then
        local _, why = AI_Influence.DocAdd(list, tenet, "learned", day)
        if why then return nil, "refused - " .. why end
        local added = list[#list]
        added.why = whyShort
        recordFactionAmendment(fac, { change = "add", which = #list, tenet = tostring(added.t or ""), was = "", scope = tostring(added.scope or "general"), why = whyShort, d = day })
        AI_Influence.DocSave()
        return "added \"" .. tostring(added.t or tenet) .. "\" because " .. because
    end
    return nil, "refused - unknown change " .. ch
end

-- #104 pure getters for THEIR DOCTRINE: council amendment history (including drops) and realm doctrine view without save writes
function AI_Influence.FactionDoctrineHistory(fac)
    if not AI_Influence.DOC_CFG.enabled then return {} end
    fac = tostring(fac or "")
    if fac == "" or RESERVED_DOCS[fac] then return {} end
    local H = type(AI_Influence._docs) == "table" and type(AI_Influence._docs.amendments) == "table"
        and AI_Influence._docs.amendments[fac] or nil
    local out = {}
    for _, e in ipairs(type(H) == "table" and H or {}) do
        if type(e) == "table" then
            local why = tostring(e.why or e.because or "")
            out[#out + 1] = {
                fac = fac,
                change = tostring(e.change or ""),
                which = tonumber(e.which),
                tenet = tostring(e.tenet or ""),
                was = tostring(e.was or ""),
                scope = tostring(e.scope or "general"),
                why = why,
                because = why,
                d = tonumber(e.d) or 0,
            }
        end
    end
    return out
end

local function factionTenetView(list)
    local out = {}
    for i, d in ipairs(type(list) == "table" and list or {}) do
        if type(d) == "table" then
            local src = tostring(d.src or "faction")
            local was = tostring(d.was or "")
            local origin = (src == "learned") and ((was ~= "") and "revised in council" or "added in council") or "standing lore"
            out[#out + 1] = {
                n = i,
                t = tostring(d.t or ""),
                scope = tostring(d.scope or "general"),
                src = src,
                origin = origin,
                was = was,
                why = tostring(d.why or ""),
                d = tonumber(d.d) or 0,
                w = tonumber(d.w) or 0,
                l = tonumber(d.l) or 0,
            }
        end
    end
    return out
end

local function seedPreview(fac)
    local tmp = {}
    for _, t in ipairs(AI_Influence.FACTION_DOCTRINE_SEED[fac] or AI_Influence.FACTION_DOCTRINE_DEFAULT) do
        AI_Influence.DocAdd(tmp, t, "faction", 0)
    end
    return factionTenetView(tmp)
end

function AI_Influence.FactionDoctrinesView(facFilter)
    if not AI_Influence.DOC_CFG.enabled then return {} end
    local census = (AI_Influence.PowerRealmCensus and AI_Influence.PowerRealmCensus()) or nil
    local crows = type(census) == "table" and type(census.rows) == "table" and census.rows or {}
    local prev = type(AI_Influence._stratSt) == "table" and type(AI_Influence._stratSt.prev) == "table" and AI_Influence._stratSt.prev or {}
    local live = type(AI_Influence._strat) == "table" and AI_Influence._strat or {}
    local docs = type(AI_Influence._docs) == "table" and AI_Influence._docs or {}
    local amends = type(docs.amendments) == "table" and docs.amendments or {}
    local function rowFor(fac)
        fac = tostring(fac or "")
        if fac == "" or RESERVED_DOCS[fac] then return nil end
        local pic = live[fac] or prev[fac] or crows[fac]
        local rawName = type(pic) == "table" and pic.name or nil
        local name = (AI_Influence.FacDisplay and AI_Influence.FacDisplay(rawName, fac))
            or ((type(rawName) == "string" and rawName ~= "") and rawName or fac)
        local stored = type(docs[fac]) == "table" and #docs[fac] > 0 and docs[fac] or nil
        return {
            fac = fac,
            name = tostring(name),
            seeded = stored ~= nil,
            tenets = stored and factionTenetView(stored) or seedPreview(fac),
            amendments = AI_Influence.FactionDoctrineHistory(fac),
        }
    end
    if facFilter ~= nil and tostring(facFilter) ~= "" then
        local r = rowFor(facFilter)
        return r and { r } or {}
    end
    local seen, ids, extra = {}, {}, {}
    local function mark(t)
        for fac in pairs(type(t) == "table" and t or {}) do
            fac = tostring(fac or "")
            if fac ~= "" and not RESERVED_DOCS[fac] then seen[fac] = true end
        end
    end
    mark(live); mark(prev); mark(crows); mark(docs); mark(amends)
    local inOrder = {}
    for _, fac in ipairs(AI_Influence.FACTION_DOCTRINE_ORDER) do
        inOrder[fac] = true
        if seen[fac] then ids[#ids + 1] = fac end
    end
    for fac in pairs(seen) do
        if not inOrder[fac] then extra[#extra + 1] = fac end
    end
    table.sort(extra)
    for _, fac in ipairs(extra) do ids[#ids + 1] = fac end
    local out = {}
    for _, fac in ipairs(ids) do
        local r = rowFor(fac)
        if r then out[#out + 1] = r end
    end
    return out
end

-- ---------------------------------------------------------------- S3 AFTER-ACTION REVIEW (officers)
-- A fight under one of the player's officers is tallied as it happens (MD: Doctrine_loss / Doctrine_kill -> the
-- doctrine_outcome event). When it has gone quiet, ONE review call - released through the same galaxy-wide gap as the
-- faction Councils (SPEC-588 #591), never a burst - lets the officer keep, revise, add or drop ONE of his own lessons
-- with the result as his reason, recommend ONE change to the PLAYER's doctrine (the player accepts or rejects it in the
-- hub - an officer never edits his commander's doctrine), and report to the player.
AI_Influence.AAR = { QUIET = 120, CAP = 6 }
AI_Influence._aar = AI_Influence._aar or {}             -- seed -> { who, kills, losses, lost = {}, killed = {}, last }
AI_Influence._aarQueue = AI_Influence._aarQueue or {}   -- { { seed, b } }

-- the fight as it happens (called from aic_mandate.lua DoctrineOutcome for kind=loss|kill)
function AI_Influence.AarNote(p, now)
    local seed = tostring(p and p.seed or "")
    if seed == "" or seed == "nil" then return end
    local b = AI_Influence._aar[seed] or { who = p.who, kills = 0, losses = 0, lost = {}, killed = {} }
    b.ff = b.ff or {}
    if p.kind == "ff" then   -- #699 a friendly-fire incident on his record (that it happened, not why)
        if #b.ff < 3 then b.ff[#b.ff + 1] = tostring(p.ff or "a friendly-fire incident") end
    elseif p.kind == "loss" then
        b.losses = b.losses + 1
        if #b.lost < AI_Influence.AAR.CAP then b.lost[#b.lost + 1] = tostring(p.ship or "a ship") .. (p.by and p.by ~= "" and (" (by " .. tostring(p.by) .. ")") or "") end
    elseif p.kind == "kill" then
        b.kills = b.kills + 1
        if #b.killed < AI_Influence.AAR.CAP then b.killed[#b.killed + 1] = tostring(p.target or "a target") end
    elseif p.kind == "coa" then   -- #894 S2 the course he chose under fire (aic_sa.lua): his review weighs it (AarDue is unchanged)
        b.coa = b.coa or {}
        if #b.coa < 3 then b.coa[#b.coa + 1] = tostring(p.coa or "a decision") end
    else
        return
    end
    b.who = (p.who and p.who ~= "") and p.who or b.who
    b.last = tonumber(now) or ((GetCurTime and GetCurTime()) or 0)
    AI_Influence._aar[seed] = b
end

-- pure: the fights that have gone quiet (and had something in them)
function AI_Influence.AarDue(aar, now, quiet)
    local out = {}
    for seed, b in pairs(aar or {}) do
        if type(b) == "table" and b.last and now - b.last >= (quiet or AI_Influence.AAR.QUIET) and (b.kills or 0) + (b.losses or 0) + #(b.ff or {}) > 0 then
            out[#out + 1] = seed
        end
    end
    table.sort(out)
    return out
end

local function numbered(list, field)
    local L = {}
    for i, d in ipairs(type(list) == "table" and list or {}) do
        local w, l = tonumber(d.w) or 0, tonumber(d.l) or 0
        L[#L + 1] = i .. ". " .. tostring(d[field or "t"]) .. ((w + l > 0) and (" [" .. w .. " won, " .. l .. " lost]") or "")
    end
    return L
end

-- the review prompt: the fight as facts, his lessons, his commander's doctrine, and what he may change
function AI_Influence.AarPrompt(b, lessons, playerDoc, own)
    local fight = "your command lost " .. (b.losses or 0) .. " ship(s)" .. ((#(b.lost or {}) > 0) and (": " .. table.concat(b.lost, "; ")) or "")
        .. " and destroyed " .. (b.kills or 0) .. ((#(b.killed or {}) > 0) and (": " .. table.concat(b.killed, "; ")) or "")
    local s = "You are " .. tostring(b.who or "an officer") .. ", an officer in the player's fleet, writing the AFTER-ACTION REVIEW of the"
        .. " fight just over. WHAT HAPPENED (from the engine, not a story): " .. fight .. "."
    if #(b.ff or {}) > 0 then   -- #699 friendly fire on the record: discussed, never ruled on
        s = s .. " FRIENDLY FIRE ON RECORD (that it happened, not why): " .. table.concat(b.ff, "; ") .. "."
            .. " Address it in your report. Nothing on record says it was deliberate or that it broke a rule - do not claim either."
    end
    if #(b.coa or {}) > 0 then s = s .. " YOUR DECISIONS IN THIS FIGHT: " .. table.concat(b.coa, "; ") .. "." end   -- #894 S2
    if type(AI_Influence.WarLedgerSitrepLine) == "function" then
        local okW, wl = pcall(AI_Influence.WarLedgerSitrepLine, b.enemyFac or b.fac)
        if okW and type(wl) == "string" and wl ~= "" then
            s = s .. " WAR LEDGER (engine loss tally across active wars): " .. wl .. "."
        end
    end
    local myl = numbered(lessons)
    if own and #myl > 0 then
        s = s .. "\nYOUR OWN LESSONS:\n" .. table.concat(myl, "\n")
    end
    local pd = numbered(playerDoc)
    if #pd > 0 then s = s .. "\nYOUR COMMANDER'S DOCTRINE (yours to follow, not to change):\n" .. table.concat(pd, "\n") end
    s = s .. "\nJudge honestly whether these rules served you in this fight. Most reviews change nothing."
        .. '\nAnswer ONLY with JSON: {"report":"<2 sentences to your commander: what happened and what you take from it>"'
    if own then
        s = s .. ',"lesson":{"change":"keep|revise|add|drop","which":<your lesson number, for revise or drop>,"lesson":"<one sentence, for revise or add>","because":"<the result above that proves it>"}'
    end
    if #pd > 0 then
        s = s .. ',"recommend":{"change":"none|revise|add|drop","which":<doctrine number, for revise or drop>,"tenet":"<one sentence, for revise or add>","because":"<the result above>"}'
    end
    return s .. "}"
end

local AAR_CHANGES = { keep = true, none = true, add = true, revise = true, drop = true }
local AAR_CHANGE_SYN = { unchanged = "keep", retain = "keep", update = "revise", edit = "revise", amend = "revise", replace = "revise", remove = "drop", delete = "drop", new = "add", create = "add" }
local function normAarChange(v)
    local rawS = tostring(v or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if AI_Influence.NormalizeChoice then
        local c = AI_Influence.NormalizeChoice(v, AAR_CHANGES, AAR_CHANGE_SYN)
        if c then return c end
    end
    return rawS
end
-- pure: read the review (nil when there is no report - the review is then held, never invented)
function AI_Influence.AarAnswer(raw)
    local t = tostring(raw or "")
    local dec = AI_Influence.DecodeJsonLoose and AI_Influence.DecodeJsonLoose(t) or nil
    if type(dec) == "table" then
        local report = type(dec.report) == "string" and dec.report or nil
        if not report or #report < 8 then return nil end
        local function objD(name)
            local b = dec[name]
            if type(b) ~= "table" then return nil end
            local w = tonumber(tostring(b.which or ""):match("(%d+)"))
            local txt = (type(b.lesson) == "string" and b.lesson) or (type(b.tenet) == "string" and b.tenet) or ""
            return { change = normAarChange(b.change), which = w, text = txt,
                     because = type(b.because) == "string" and b.because or "" }
        end
        return { report = report, lesson = objD("lesson"), rec = objD("recommend") }
    end
    local report = t:match('"report"%s*:%s*"([^"]*)"')
    if not report or #report < 8 then return nil end
    local function obj(name)
        local blk = t:match('"' .. name .. '"%s*:%s*(%b{})')
        if not blk then return nil end
        return { change = normAarChange(blk:match('"change"%s*:%s*"([^"]+)"')), which = tonumber(blk:match('"which"%s*:%s*"?(%d+)')),
                 text = blk:match('"lesson"%s*:%s*"([^"]*)"') or blk:match('"tenet"%s*:%s*"([^"]*)"') or "",
                 because = blk:match('"because"%s*:%s*"([^"]*)"') or "" }
    end
    return { report = report, lesson = obj("lesson"), rec = obj("recommend") }
end

-- pure: apply ONE lesson change to an officer's card (SPEC-356 shape { t, s, d, w, l })
function AI_Influence.AarApplyLesson(card, ch, day)
    if type(card) ~= "table" or type(ch) ~= "table" then return nil, "no change" end
    if ch.change == "keep" or ch.change == "" or ch.change == "none" then return nil, "kept" end
    if #(ch.because or "") < 8 then return nil, "refused - a change needs the result that justifies it" end
    card.doctrine = type(card.doctrine) == "table" and card.doctrine or {}
    local L = card.doctrine
    if ch.change == "drop" then
        if not (ch.which and L[ch.which]) then return nil, "refused - no lesson " .. tostring(ch.which) end
        local old = L[ch.which].t
        table.remove(L, ch.which)
        return "dropped \"" .. tostring(old) .. "\" because " .. ch.because
    elseif ch.change == "revise" then
        if not (ch.which and L[ch.which]) then return nil, "refused - no lesson " .. tostring(ch.which) end
        if #ch.text < 4 or #ch.text > 240 then return nil, "refused - one sentence" end
        local old = L[ch.which].t
        L[ch.which] = { t = ch.text, s = L[ch.which].s or "engagement", d = tonumber(day) or 0, w = 0, l = 0, was = old }
        return "revised \"" .. tostring(old) .. "\" to \"" .. ch.text .. "\" because " .. ch.because
    elseif ch.change == "add" then
        if #ch.text < 4 or #ch.text > 240 then return nil, "refused - one sentence" end
        for _, d in ipairs(L) do if tostring(d.t):lower() == ch.text:lower() then return nil, "refused - already held" end end
        table.insert(L, 1, { t = ch.text, s = "engagement", d = tonumber(day) or 0, w = 0, l = 0 })
        while #L > 6 do table.remove(L) end
        return "learned \"" .. ch.text .. "\" because " .. ch.because
    end
    return nil, "refused - unknown change " .. tostring(ch.change)
end

-- recommendations to the PLAYER's doctrine (the player decides in the hub)
function AI_Influence.DocRecAdd(rec, who)
    if type(rec) ~= "table" or rec.change == "none" or rec.change == "" or rec.change == "keep" then return false end
    if rec.change ~= "add" and rec.change ~= "revise" and rec.change ~= "drop" then return false end
    if #(rec.because or "") < 8 then return false end
    if (rec.change == "revise" or rec.change == "add") and (#rec.text < 4 or #rec.text > AI_Influence.DOC_MAXLEN) then return false end
    if (rec.change == "revise" or rec.change == "drop") and not (rec.which and AI_Influence._docs.player[rec.which]) then return false end
    AI_Influence._docs.recs = AI_Influence._docs.recs or {}
    local R = AI_Influence._docs.recs
    R[#R + 1] = { by = tostring(who or "an officer"), change = rec.change, which = rec.which, text = rec.text,
                  because = rec.because:sub(1, 200), was = rec.which and AI_Influence._docs.player[rec.which] and AI_Influence._docs.player[rec.which].t or nil }
    while #R > 6 do table.remove(R, 1) end
    AI_Influence.DocSave()
    return true
end
function AI_Influence.DocRecLastError()
    return AI_Influence._docRecLastErr
end
function AI_Influence.DocRecAccept(i)
    local R = AI_Influence._docs.recs or {}
    local r = R[i]
    if not r then
        AI_Influence._docRecLastErr = "no such recommendation"
        return false, AI_Influence._docRecLastErr
    end
    AI_Influence._docs.player = type(AI_Influence._docs.player) == "table" and AI_Influence._docs.player or {}
    local P = AI_Influence._docs.player
    -- a recommendation names a tenet by its text at the time; find it again (the list may have changed since)
    local idx
    for k, d in ipairs(P) do if r.was and d.t == r.was then idx = k end end
    local ok, why = false, nil
    if r.change == "add" then
        ok, why = AI_Influence.PlayerDoctrineAdd(r.text)
    elseif r.change == "drop" then
        if idx then
            table.remove(P, idx)
            ok = true
        else
            why = "that tenet is no longer in your doctrine"
        end
    elseif r.change == "revise" then
        if not idx then
            why = "that tenet is no longer in your doctrine"
        else
            local clean = (AI_Influence.PlayerLineClean and AI_Influence.PlayerLineClean(r.text)) or (tostring(r.text or ""):gsub("%[", "("):gsub("%]", ")"))
            clean = tostring(clean or ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ")
            local scope = P[idx].scope or "general"
            local sc, rest = clean:match("^([%a%-]+)%s*:%s*(.+)$")
            if sc and AI_Influence.DOC_SCOPES[sc:lower()] then scope, clean = sc:lower(), rest end
            if #clean < 4 then
                why = "too short - one clear sentence"
            elseif #clean > AI_Influence.DOC_MAXLEN then
                why = "too long - keep a tenet to one sentence (" .. AI_Influence.DOC_MAXLEN .. " characters)"
            else
                for k, d in ipairs(P) do
                    if k ~= idx and tostring(d.t):lower() == clean:lower() then why = "already in the document"; break end
                end
                if not why then
                    local day = (AI_Influence.GameDay and AI_Influence.GameDay()) or 0
                    P[idx].was, P[idx].t, P[idx].scope, P[idx].d, P[idx].w, P[idx].l = P[idx].t, clean, scope, day, 0, 0
                    ok = true
                end
            end
        end
    else
        why = "unknown recommendation change"
    end
    if not ok then
        why = why or "could not apply recommendation"
        AI_Influence._docRecLastErr = why
        log("DOCTRINE could not apply " .. tostring(r.by) .. "'s recommendation (" .. tostring(r.change) .. "): " .. tostring(why))
        return false, why
    end
    AI_Influence._docRecLastErr = nil
    table.remove(R, i)
    AI_Influence.DocSave()
    log("DOCTRINE the player ACCEPTED " .. tostring(r.by) .. "'s recommendation (" .. tostring(r.change) .. ")")
    return true
end
function AI_Influence.DocRecReject(i)
    local R = AI_Influence._docs.recs or {}
    if not R[i] then return false end
    AI_Influence._docRecLastErr = nil
    log("DOCTRINE the player rejected " .. tostring(R[i].by) .. "'s recommendation (" .. tostring(R[i].change) .. ")")
    table.remove(R, i)
    AI_Influence.DocSave()
    return true
end

-- the player's own doctrine is tallied like an officer's lessons: every mission won / ship lost while it stood
function AI_Influence.DocTallyPlayer(kind)
    if not AI_Influence.DOC_CFG.enabled then return end
    local P = AI_Influence._docs.player
    if type(P) ~= "table" or #P == 0 then return end
    for _, d in ipairs(P) do
        if kind == "win" then d.w = (tonumber(d.w) or 0) + 1 elseif kind == "loss" then d.l = (tonumber(d.l) or 0) + 1 end
    end
    AI_Influence.DocSave()
end

local function runReview(seed, b)
    if not (AI_Influence.LoadCard and AI_Influence.SendDirect) then return end
    local ticket=AI_Influence.LlmAllow and AI_Influence.LlmAllow("reports",{what=tostring(seed),max_tokens=320}) or {}
    if ticket.held then
        table.insert(AI_Influence._aarQueue,1,{seed=seed,b=b})
        local st,tn=AI_Influence._stratSt,(GetCurTime and GetCurTime()) or 0
        if st and (tonumber(st.nextAt) or 0)>tn+60 then st.nextAt=tn+60 end
        if AI_Influence.HealthNote then AI_Influence.HealthNote("military","aar","budget held") end
        return
    end
    local tok = "npc" .. tostring(seed):gsub("%-", "m")
    AI_Influence.LoadCard(tok, function(card)
        card = type(card) == "table" and card or nil
        local own = AI_Influence.DocOfficerOwn() and card ~= nil
        local prompt = AI_Influence.AarPrompt(b, card and card.doctrine or {}, AI_Influence.DOC_CFG.enabled and AI_Influence._docs.player or {}, own)
        AI_Influence.SendDirect({ { role = "system", content = prompt } }, { bg = true, max_tokens = 320, response_format = { type = "json_object" }, cat = "reports",ticket=ticket }, function(ok, raw, _, err)
            -- #906 S1 refused (nobody thought): the review goes back to the head of the queue and is released at a later gap
            if AI_Influence.LlmHeld and AI_Influence.LlmHeld(err) then
                table.insert(AI_Influence._aarQueue, 1, { seed = seed, b = b })
                -- #906 S1 fix (review L10): nobody reviewed it, so the council gap its release spent comes back as a 60 s retry stamp
                local st, tn = AI_Influence._stratSt, (GetCurTime and GetCurTime()) or 0
                if st and (tonumber(st.nextAt) or 0) > tn + 60 then st.nextAt = tn + 60 end
                log("AAR " .. tostring(b.who) .. " deferred (" .. tostring(err) .. ") - nobody reviewed it; released at a later gap")
                return
            end
            local a = AI_Influence.AarAnswer(ok and raw or nil)
            if not a then log("AAR " .. tostring(b.who) .. " held - no usable review: " .. tostring(raw):gsub("%s+", " "):sub(1, 200)) return end
            local day = (AI_Influence.GameDay and AI_Influence.GameDay()) or 0
            local lch, lwhy
            if own and a.lesson then lch, lwhy = AI_Influence.AarApplyLesson(card, a.lesson, day) end
            local recd = a.rec and AI_Influence.DocRecAdd(a.rec, b.who) or false
            log("AIC DOCTRINE AAR " .. tostring(b.who) .. " (lost " .. (b.losses or 0) .. ", destroyed " .. (b.kills or 0) .. "): \""
                .. a.report:sub(1, 200) .. "\" | lesson: " .. tostring(lch or lwhy or "none") .. " | recommendation to the player: " .. (recd and "yes" or "none"))
            if card then
                if AI_Influence.AddCardFact then AI_Influence.AddCardFact(card, "After the fight (lost " .. (b.losses or 0) .. ", destroyed " .. (b.kills or 0) .. "): " .. a.report:sub(1, 200), "game_observed", 10, "report") end
                AI_Influence.StoreCard(tok, card)
            end
            pcall(function()
                AddUITriggeredEvent("ai_influence", "comms_incoming", { title = "AFTER ACTION - " .. tostring(b.who), sender = tostring(b.who or ""), priority = "normal",
                    body = a.report .. (lch and ("\n[Doctrine: " .. lch .. "]") or "") .. (recd and "\n[He recommends a change to your doctrine - see DOCTRINE -> OUR DOCTRINE.]" or "") })
            end)
        end)
    end)
end

-- the poll tick: queue the fights that went quiet; release ONE review per galaxy-wide gap (shared with the Councils)
function AI_Influence.AarTick()
    local aarOn = AI_Influence.DOC_CFG.enabled and AI_Influence.DOC_CFG.amend
    local now = (GetCurTime and GetCurTime()) or 0
    for _, seed in ipairs(AI_Influence.AarDue(AI_Influence._aar, now)) do
        local fb = AI_Influence._aar[seed]
        local isCiv = AI_Influence.CorpsOutsideNavy and AI_Influence.CorpsOutsideNavy("npc" .. tostring(seed):gsub("%-", "m"))
        local bl = (AI_Influence.BOARD and AI_Influence.BOARD.LOSSES) or 3   -- SETTINGS: 0 = boards for losses OFF
        if not isCiv and bl > 0 and (fb.losses or 0) >= bl and AI_Influence.BoardConvene then   -- #700/#104: loss boards run on BOARD.LOSSES even when doctrine/AAR is OFF
            local hr = (AI_Influence.GameDay and AI_Influence.GameDay()) or 0
            AI_Influence.BoardConvene({ id = "loss:" .. seed .. ":" .. hr, kind = "losses in action", seed = seed, who = fb.who, hour = hr,
                evidence = "the command lost " .. fb.losses .. " ship(s)" .. ((#(fb.lost or {}) > 0) and (" (" .. table.concat(fb.lost, "; ") .. ")") or "")
                    .. " and destroyed " .. (fb.kills or 0) })
        end
        AI_Influence._aar[seed] = nil
        if aarOn and not isCiv then
            AI_Influence._aarQueue[#AI_Influence._aarQueue + 1] = { seed = seed, b = fb }
            log("AAR queued for " .. tostring(fb.who) .. " - the fight has gone quiet")
        end
    end
    if not aarOn then
        if #AI_Influence._aarQueue > 0 then AI_Influence._aarQueue = {} end
        return
    end
    if #AI_Influence._aarQueue == 0 then return end
    local st = AI_Influence._stratSt
    if st and now < (st.nextAt or 0) then return end
    -- #906 S1 fix (review L10/E13): the service cannot take the call now (out of credit, no probe due; a 429 pause) - nothing released
    if AI_Influence.LlmServiceWait and (tonumber(AI_Influence.LlmServiceWait()) or 0) > 0 then return end
    local job = table.remove(AI_Influence._aarQueue, 1)
    if st and AI_Influence.StratNextGap then st.nextAt = now + AI_Influence.StratNextGap(AI_Influence.STRAT_CFG or {}, math.random()) end
    log("AAR released for " .. tostring(job.b.who))
    runReview(job.seed, job.b)
end

-- ---------------------------------------------------------------- #677 PERSONALITY IN COMMAND (Ken 2026-10-24: "I don't
-- really know how personality ties into doctrine ... when I asked the officer what our faction doctrine was, he didn't say
-- back any of the doctrine that I put in ... I don't think he had any of his own doctrine ... the officer's command
-- decisions should be based off of their personality.")
-- Traits are the card's d&d block (0-10, 5 = middling): nerve, duty, suspicion, greed. They already shape how he TALKS at
-- the negotiating table (NegVoice); here they shape how he COMMANDS, and seed his own doctrine.
-- CODEX SPEC754: the actor's existing personnel record is a fact, never a tactic or a rating invented here.
function AI_Influence.CommandAreaGuidanceOn()
    return AI_Influence.COMMAND_CONTEXT.area ~= false
end
function AI_Influence.CommandSkillFacts(seed)
    if AI_Influence.COMMAND_CONTEXT.skills == false then return "" end
    if seed == nil or tostring(seed) == "" or type(AI_Influence._corpsOfficers) ~= "table" then return "" end
    local token = "npc" .. tostring(seed):gsub("%-", "m")
    local found
    for _, row in ipairs(AI_Influence._corpsOfficers) do
        if type(row) == "table" and row.token == token then
            if found then return "" end   -- ambiguous identity is no record to quote
            found = row
        end
    end
    if not found or type(found.skills) ~= "table" then return "" end
    local facts = {}
    for _, field in ipairs({ { "combined", 100 }, { "piloting", 15 }, { "management", 15 },
        { "morale", 15 }, { "engineering", 15 }, { "boarding", 15 } }) do
        local v = tonumber(found.skills[field[1]])
        if v and v == v and v >= 0 and v <= field[2] then
            facts[#facts + 1] = field[1] .. " " .. string.format("%g", v) .. "/" .. field[2]
        end
    end
    if #facts == 0 then return "" end
    return "YOUR TRAINING RECORD: " .. table.concat(facts, "; ") .. "."
end
local function commandCharacterFacts(card)
    if type(card) ~= "table" then return "", nil end
    local facts, safe = {}, { dnd = {} }
    local function add(src, key, label, lo, hi, whole)
        local v = tonumber(type(src) == "table" and src[key])
        if not v or v ~= v or v <= -math.huge or v >= math.huge or v < lo or v > hi
            or (whole and v ~= math.floor(v)) then return nil end
        facts[#facts + 1] = label .. " " .. string.format("%g", v) .. (whole and "" or ("/" .. hi))
        return v
    end
    for _, k in ipairs({ "nerve", "duty", "suspicion", "greed" }) do
        safe.dnd[k] = add(card.dnd, k, k, 0, 10)
    end
    safe.trust = add(card, "trust", "trust", -100, 100)
    safe.fear = add(card, "fear", "fear", 0, 10)
    safe.resent = add(card, "resent", "resentment", 0, 10)
    safe.bond = add(card, "bond", "bond", 0, 100)
    safe.plies = add(card, "plies", "caught player lying", 0, math.huge, true)
    if #facts == 0 then return "", nil end
    return "YOUR CHARACTER RECORD: " .. table.concat(facts, "; ") .. ".", safe
end
function AI_Influence.CommandExperienceBlock(seed, card)
    if AI_Influence.COMMAND_CONTEXT.skills == false then return "" end
    local parts = {}
    local facts = AI_Influence.CommandSkillFacts(seed)
    if facts ~= "" then parts[#parts + 1] = facts end
    local character, safe = commandCharacterFacts(card)
    if character ~= "" then
        parts[#parts + 1] = character
        if safe.dnd.nerve and safe.dnd.duty and safe.dnd.greed and AI_Influence.TemperConscience then
            parts[#parts + 1] = "YOUR CONSCIENCE: " .. AI_Influence.TemperConscience(safe) .. "."
        end
        if AI_Influence.TemperDisposition then parts[#parts + 1] = AI_Influence.TemperDisposition(safe) end
        if safe.bond and AI_Influence.BondTier and AI_Influence.BOND_TIER_NAMES then
            local bond = AI_Influence.BOND_TIER_NAMES[AI_Influence.BondTier(safe.bond) + 1]
            if bond then parts[#parts + 1] = "On a personal level the player is " .. bond .. "." end
        end
    end
    if #parts == 0 then return "" end
    return table.concat(parts, " ") .. " Your training and established character inform what you notice, coordinate and risk."
        .. " Decide your own tactics from the actual forces and orders; success is not guaranteed by these records."
        .. " Describe your judgment naturally, rather than reciting record numbers."
end
-- END CODEX SPEC754 command grounding
local function trait(card, k) local d = type(card) == "table" and type(card.dnd) == "table" and card.dnd or {}; return tonumber(d[k]) or 5 end
-- pure: one line for every command prompt - how this officer decides
function AI_Influence.CommandTemperament(card)
    local t = {}
    local nv, du, su, gr = trait(card, "nerve"), trait(card, "duty"), trait(card, "suspicion"), trait(card, "greed")
    if nv >= 7 then t[#t + 1] = "BOLD - you commit early and press an advantage; you accept risk to win"
    elseif nv <= 3 then t[#t + 1] = "CAUTIOUS - you preserve the force, fight only with the advantage, and withdraw before losses mount" end
    if du >= 7 then t[#t + 1] = "DUTIFUL - the ships and stations in your charge come before glory" end
    if su >= 7 then t[#t + 1] = "WARY - you scout before you commit and distrust a quiet sector" end
    if gr >= 7 then t[#t + 1] = "MERCENARY - a fight should pay: prizes and salvage when it is safe" end
    if #t == 0 then t[1] = "STEADY - measured, by the book, neither rash nor timid" end
    return " YOUR COMMAND TEMPERAMENT (decide as this officer, not as a generic one): " .. table.concat(t, "; ") .. "."
end
-- pure: the doctrine an officer brings with him when he has learned none yet - one or two tenets from his temperament
function AI_Influence.DocSeedFromTraits(card)
    local nv, du, su, gr = trait(card, "nerve"), trait(card, "duty"), trait(card, "suspicion"), trait(card, "greed")
    local out = {}
    local function add(s, t) if #out < 2 then out[#out + 1] = { s = s, t = t } end end
    if nv >= 7 then add("engagement", "Strike first and hard when the odds are even - hesitation costs more than risk.") end
    if nv <= 3 then add("risk", "Preserve the force: withdraw before losses mount, and fight only with the advantage.") end
    if du >= 7 then add("fleet-structure", "Protect the ships and stations in my charge before chasing kills.") end
    if su >= 7 then add("engagement", "Scout before committing; never trust a quiet sector.") end
    if gr >= 7 then add("logistics", "A fight should pay - take prizes and salvage where it is safe.") end
    if #out == 0 then add("engagement", "Keep the formation together and commit as one.") end
    return out
end
-- seed once (card.docSeeded), never over lessons he already holds. -> true when the card changed
function AI_Influence.DocSeedCard(card, day)
    if type(card) ~= "table" or card.docSeeded then return false end
    card.docSeeded = true
    card.doctrine = type(card.doctrine) == "table" and card.doctrine or {}
    if #card.doctrine > 0 then return true end
    for _, d in ipairs(AI_Influence.DocSeedFromTraits(card)) do
        card.doctrine[#card.doctrine + 1] = { t = d.t, s = d.s, d = tonumber(day) or 0, w = 0, l = 0, src = "temperament" }
    end
    return true
end
-- pure: the player is asking about doctrine (the floor model must recite it, not paraphrase it away)
-- #759 a line that MENTIONS doctrine is not a question about it. Live (Ken to Commodore Jackson): "doctrine gives the average
-- leader something to cling to, but it is not the most effective way to victory" made her recite her doctrine and printed
-- the doctrine record under her answer. Now: the doctrine word AND a question or an ask to hear it.
local DOC_ASK = { "?", "what is your", "what's your", "whats your", "what are your", "tell me your", "tell me the", "remind me",
    "recite", "list your", "list the", "show me", "read me", "what does our", "what does your", "your doctrine say" }
function AI_Influence.DocAsked(said)
    local t = " " .. tostring(said or ""):lower() .. " "
    if not (t:find("doctrine", 1, true) or t:find("tenet", 1, true) or t:find("standing guidance", 1, true)) then return false end
    for _, w in ipairs(DOC_ASK) do if t:find(w, 1, true) then return true end end
    return false
end
function AI_Influence.DocRecallInstruction(said)
    if not AI_Influence.DocAsked(said) then return "" end
    return "\n\nTHE PLAYER IS ASKING ABOUT DOCTRINE. Answer from the doctrine above: first FLEET DOCTRINE ISSUED BY YOUR"
        .. " COMMANDER - recite each of his tenets plainly, in order, even if blunt or odd (it is his to write) - then your OWN"
        .. " doctrine and where it came from"
        .. ", giving each rule the source written in its brackets above, word for word - never swap or guess a source"   -- CLAUDE EXAM-1 S2 (AGENT-WAYS): live 368/369 Callum twice moved a school lesson to 'our commander'
        .. ". If he has written none, say so plainly. Do not invent tenets."
end

-- ---------------------------------------------------------------- #679 THE RECORD, NOT THE MODEL'S WORDS (Ken 2026-10-24:
-- "we need to be able to see each officer's doctrine ... if you ask him this 100 times, he'll say 100 different things").
-- Live: Bernd Hassan's prompt carried the player's tenet (DOCTRINE BLOCK 3664 chars) and he still answered "no written
-- tenets". The saved record is the truth; it is shown beside his words.
-- pure: an officer's own doctrine, as recorded on his card -> lines
function AI_Influence.DocOfficerLines(card)
    local out = {}
    for i, d in ipairs((type(card) == "table" and type(card.doctrine) == "table") and card.doctrine or {}) do
        local origin = (d.src == "temperament") and "own conviction" or (d.was and "revised after action") or "taught or learned"
        if d.src == "school" and not d.was then origin = "learned at the fleet school from " .. tostring(d.from or "the head of school") end   -- CLAUDE EXAM-1 S2 (AGENT-WAYS): the record names the school, as the prompt does
        if d.src == "chain" and not d.was then origin = (d.from and d.from ~= "") and ("passed down from " .. tostring(d.from)) or "passed down the chain" end   -- CLAUDE EXAM-1 S2 (AGENT-WAYS)
        local w, l = tonumber(d.w) or 0, tonumber(d.l) or 0
        out[#out + 1] = i .. ") " .. tostring(d.t) .. " (" .. tostring(d.s or "general") .. ", " .. origin
            .. ((w + l > 0) and (", " .. w .. " won / " .. l .. " lost") or "") .. ")"
    end
    return out
end
-- pure: the transcript lines shown after his answer when the player asked about doctrine
function AI_Influence.DocRecordNotes(playerList, card, who)
    local fl = {}
    for i, d in ipairs(type(playerList) == "table" and playerList or {}) do fl[#fl + 1] = i .. ") " .. tostring(d.t) .. " (" .. tostring(d.scope or "general") .. ")" end
    local own = AI_Influence.DocOfficerLines(card)
    return {
        "Fleet doctrine on record: " .. ((#fl > 0) and table.concat(fl, "  ") or "none written") .. ".",
        tostring(who or "His") .. " own doctrine on record: " .. ((#own > 0) and table.concat(own, "  ") or "none") .. ".",
    }
end

log("aic_doctrine.lua loaded")
if AI_Influence.GuardStore then AI_Influence.GuardStore(DOC_TOKEN, AI_Influence.DocSave, AI_Influence.DocHydrate) end   -- #781 never write before the read
