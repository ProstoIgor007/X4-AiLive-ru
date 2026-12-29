-- aic_surrender.lua - GEMINI SPEC-SURRENDER-1 S1: crippled enemy ship surrender hail logic, dice backstop,
-- closed choice menu, Code of Service Discipline s.73 reverse reminder, voiced INBOX reports, harms, and A.PrizeLog(n).

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(m)
    if DebugError then DebugError("[AICHAT][SURRENDER] " .. tostring(m)) end
end

A.SURRENDER = A.SURRENDER or { on = true }
A.SURRENDER_V = 1
A.VOICE_FAMILY = A.VOICE_FAMILY or {}
A.VOICE_FAMILY.surrender = A.VOICE_FAMILY.surrender or { tier = "report", cat = "reports" }

local TOKEN = "aic_surrender"
local MAX_PRIZES = 40
local COOLDOWN_MINS = 30
A._surrender = A._surrender or { ready = false, hydrated = false, prizes = {} }

local SURRENDER_TIERS = {
    { min = 25, id = "EXCEPTIONAL", label = "broken" },
    { min = 0, id = "SUCCESS", label = "yields" },
    { min = -24, id = "FAIL", label = "refuses" },
    { min = -999, id = "CATASTROPHIC", label = "defiant" },
}

local VALID_DECISIONS = { surrender = true, terms = true, refuse = true }

local SURR_RANK_ORDER = {
    ensign = 1, ltjg = 1, lieutenant = 2, lt = 2,
    ["lieutenant commander"] = 3, lieutenant_commander = 3, lt_commander = 3, lcdr = 3,
    commander = 4, cdr = 4,
    captain = 5, capt = 5,
    commodore = 6, cdre = 6,
    ["rear admiral"] = 7, rear_admiral = 7, radm = 7,
    ["vice admiral"] = 8, vice_admiral = 8, vadm = 8,
    admiral = 9, adm = 9,
}

local function officerRankLevel(officer, opts)
    local raw = nil
    if type(officer) == "table" then
        raw = officer.rankKey or officer.rank or officer.rankTitle
        if not raw and A.CorpsRankOf and A._rankRegistry then
            local okR, rk = pcall(A.CorpsRankOf, officer, A._rankRegistry)
            if okR and rk then raw = rk end
        end
    end
    if not raw and type(opts) == "table" then
        raw = opts.rank or opts.rankKey or opts.rankTitle
        if not raw and A.RankOf and type(opts.card) == "table" then
            local okR, v = pcall(A.RankOf, opts.card, opts.ctx)
            if okR and type(v) == "table" then raw = v.key or v.title end
        end
    end
    local key = tostring(raw or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    return SURR_RANK_ORDER[key] or 1
end

local function isCivilianOfficer(officer, opts)
    if type(officer) == "table" then
        if officer.civilian == true then return true end
        local svc = tostring(officer.service or ""):lower()
        local role = tostring(officer.role or ""):lower()
        if svc == "civilian" or role == "civilian" or role == "civilian crew" then return true end
        if A.CorpsOutsideNavy then
            local okC, res = pcall(A.CorpsOutsideNavy, officer)
            if okC and res == true then return true end
            if officer.token then
                local okT, resT = pcall(A.CorpsOutsideNavy, officer.token)
                if okT and resT == true then return true end
            end
        end
    elseif type(officer) == "string" and officer ~= "" and A.CorpsOutsideNavy then
        local okT, resT = pcall(A.CorpsOutsideNavy, officer)
        if okT and resT == true then return true end
    end
    if type(opts) == "table" and opts.civilian == true then return true end
    if type(opts) == "table" and type(opts.ctx) == "table" and A.RankCivilianForContext then
        local okC, resC = pcall(A.RankCivilianForContext, opts.ctx)
        if okC and resC == true then return true end
    end
    return false
end

function A.SurrenderDoctrine(docs)
    local out = { noQuarter = false, spareCrew = false, offerTerms = false, lines = {} }
    local list
    if type(A.DocTenets) == "function" then
        list = A.DocTenets("combat", docs)
    elseif not (A.DOC_CFG and A.DOC_CFG.enabled == false) then
        local src = (type(docs) == "table") and docs
            or (A._docs and type(A._docs.player) == "table" and A._docs.player)
            or {}
        list = {}
        for _, d in ipairs(src) do
            if type(d) == "table" and ((not A.DocHears) or A.DocHears(d.scope, "combat")) then
                list[#list + 1] = d
            end
        end
    else
        list = {}
    end
    for _, d in ipairs(list) do
        if type(d) == "table" and type(d.t) == "string" and d.t ~= "" then
            local low = d.t:lower()
            local matched = false
            if low:find("no quarter", 1, true)
                or low:find("never accept surrender", 1, true)
                or low:find("do not accept surrender", 1, true)
                or low:find("refuse surrender", 1, true) then
                out.noQuarter = true
                matched = true
            end
            if (low:find("spare", 1, true) and low:find("crew", 1, true))
                or low:find("grant quarter", 1, true)
                or low:find("accept surrender", 1, true) then
                out.spareCrew = true
                matched = true
            end
            if low:find("safe passage", 1, true)
                or low:find("offer terms", 1, true)
                or low:find("honour quarter", 1, true)
                or low:find("honor quarter", 1, true) then
                out.offerTerms = true
                matched = true
            end
            if matched then
                out.lines[#out.lines + 1] = d.t
            end
        end
    end
    return out
end

function A.SurrenderInitiativeAllowed(officer, targetClass, opts)
    if not A.SurrenderOn() then
        return false, "disabled", "Surrender hailing is switched off."
    end
    if isCivilianOfficer(officer, opts) then
        return false, "civilian_crew", "Civilian crew stay outside naval prize and surrender authority (CIVIL-CREW-2)."
    end
    local cls = tostring(targetClass or (type(opts) == "table" and opts.targetClass) or "m"):lower()
    local isCapital = (cls == "l" or cls == "xl" or cls == "ship_l" or cls == "ship_xl" or cls == "capital")
    local standing = (type(officer) == "table" and officer.standingOrder == true)
        or (type(opts) == "table" and (opts.standingOrder == true or opts.byPlayer == true))
    if isCapital and (not standing) and officerRankLevel(officer, opts) < 4 then
        return false, "rank_floor", "Requires Commander rank or a standing order to take an L or XL prize."
    end
    local ovr = type(opts) == "table" and opts.overrideDoctrine == true
    local doc = A.SurrenderDoctrine(type(opts) == "table" and opts.doctrine or nil)
    if doc.noQuarter and (not ovr) then
        return false, "doctrine_no_quarter", "Combat doctrine forbids accepting surrender (no quarter)."
    end
    return true, "ok"
end

A.SURRENDER_READ = {
    choices = VALID_DECISIONS,
    synonyms = {
        yield = "surrender",
        comply = "surrender",
        capitulate = "surrender",
        submit = "surrender",
        strike = "surrender",
        decline = "refuse",
        reject = "refuse",
        defy = "refuse",
        fight = "refuse",
        negotiate = "terms",
        parley = "terms",
        conditions = "terms",
    },
    fields = { "surrender_decision" },
    sayFields = { "reply", "say" },
    sayMax = 220,
    tag = "SURRENDER",
}

local function nowSec()
    local gs = A.GameSeconds and tonumber(A.GameSeconds()) or nil
    if gs then return math.floor(gs) end
    if GetCurTime then
        local ok, t = pcall(GetCurTime)
        if ok and tonumber(t) then return math.floor(tonumber(t)) end
    end
    return 0
end

local function parsePipe(param)
    local out = {}
    for part in tostring(param or ""):gmatch("[^|]+") do
        local k, v = part:match("^([^=]+)=(.*)$")
        if k then out[k] = v end
    end
    return out
end

local function isPlayerOwned(ctx)
    if type(ctx) ~= "table" then return false end
    if tostring(ctx.npc_owned or ctx.owned or "") == "1" then return true end
    return tostring(ctx.faction_id or ""):lower() == "player"
end

local function resolveFacName(rawName, facId)
    local rn = tostring(rawName or "")
    local id = tostring(facId or "")
    if A.FacDisplay then
        local disp = tostring(A.FacDisplay(rn, id, "") or "")
        if disp ~= "" and (id == "" or disp:lower() ~= id:lower()) then return disp end
    end
    if rn ~= "" and (id == "" or rn:lower() ~= id:lower()) then return rn end
    return ""
end

local function copyPrize(p)
    return {
        at = tonumber(p.at) or 0,
        ship = tostring(p.ship or ""),
        from = tostring(p.from or ""),
        by = tostring(p.by or ""),
        crewFate = tostring(p.crewFate or ""),
    }
end

local function prizeKey(p)
    return tostring(p.shipid or p.ship or "") .. "@" .. tostring(math.floor(tonumber(p.at) or 0))
end

local function trimPrizes(list)
    while #list > MAX_PRIZES do
        table.remove(list)
    end
end

local function save()
    if not (A.StoreCard and A.NewCard) then return end
    local S = A._surrender
    local c = A.NewCard()
    c.v = A.SURRENDER_V
    c.prizes = {}
    for _, p in ipairs(S.prizes or {}) do
        c.prizes[#c.prizes + 1] = {
            at = tonumber(p.at) or 0,
            ship = tostring(p.ship or ""),
            shipid = tostring(p.shipid or ""),
            fac = tostring(p.fac or ""),
            from = tostring(p.from or ""),
            by = tostring(p.by or ""),
            crewFate = tostring(p.crewFate or ""),
        }
    end
    A.StoreCard(TOKEN, c)
end

-- #781 pure store merge: preserves live captures made before async read lands and merges stored entries newest-first
function A.SurrenderMerge(S, card)
    S = S or A._surrender
    local liveList = type(S.prizes) == "table" and S.prizes or {}
    local storedList = (type(card) == "table" and type(card.prizes) == "table") and card.prizes or {}
    local merged, byKey = {}, {}
    local function addEntry(src)
        if type(src) ~= "table" then return end
        local k = prizeKey(src)
        if k == "@" or byKey[k] then return end
        local e = {
            at = tonumber(src.at) or 0,
            ship = tostring(src.ship or ""),
            shipid = tostring(src.shipid or ""),
            fac = tostring(src.fac or ""),
            from = tostring(src.from or ""),
            by = tostring(src.by or ""),
            crewFate = tostring(src.crewFate or ""),
        }
        byKey[k] = e
        merged[#merged + 1] = e
    end
    for _, p in ipairs(liveList) do addEntry(p) end
    for _, p in ipairs(storedList) do addEntry(p) end
    table.sort(merged, function(a, b) return (tonumber(a.at) or 0) > (tonumber(b.at) or 0) end)
    trimPrizes(merged)
    S.prizes = merged
    S.ready = true
    return S
end

function A.SurrenderHydrate()
    local S = A._surrender
    if S.hydrated or not A.LoadCard then return end
    S.hydrated = true
    A.LoadCard(TOKEN, function(card)
        A.SurrenderMerge(A._surrender, card)
        log("prizes hydrated count=" .. tostring(#A._surrender.prizes))
    end)
end

if A.GuardStore then
    A.GuardStore(TOKEN, save, A.SurrenderHydrate)
else
    pcall(A.SurrenderHydrate)
end

-- CONTRACT PROPOSED (5): chronological newest-first prize log for Fleet/UI boards; returns {} before hydration or when empty.
function A.PrizeLog(n)
    local S = A._surrender
    if type(S) ~= "table" or S.ready ~= true then return {} end
    local list = S.prizes or {}
    if #list == 0 then return {} end
    local limit = math.floor(tonumber(n) or 20)
    if limit <= 0 then return {} end
    local out = {}
    local count = math.min(limit, #list)
    for i = 1, count do
        out[#out + 1] = copyPrize(list[i])
    end
    return out
end

function A.PrizeLogView(n)
    local S = A._surrender
    return {
        available = (type(S) == "table" and S.ready == true),
        list = A.PrizeLog(n),
    }
end

function A.SurrenderSyncCfg()
    A.SURRENDER = A.SURRENDER or { on = true }
    if AddUITriggeredEvent then
        pcall(AddUITriggeredEvent, "ai_influence", (A.SURRENDER.on ~= false) and "surrender_cfg_1" or "surrender_cfg_0")
    end
end

function A.SetSurrenderOn(v)
    A.SURRENDER = A.SURRENDER or { on = true }
    A.SURRENDER.on = (v ~= false and v ~= 0 and v ~= "0" and v ~= "false")
    A.SurrenderSyncCfg()
    return true
end

-- REA70-ENVELOPE-1 (#208): route UI->MD events via shared 5-cue router.
local function emitUi(ctrl, payload)
    if A and A.EmitUi then return A.EmitUi(ctrl, payload) end
    local add = AddUITriggeredEvent
    if type(add) ~= "function" then return false, "ui bridge unavailable" end
    local c = tostring(ctrl or "")
    if c == "" then return false, "missing control" end
    local t = type(payload)
    if t == "table" then
        local keys = {}
        for rk, v in pairs(payload) do
            if v ~= nil and (type(rk) == "string" or type(rk) == "number") then
                local k = tostring(rk):gsub("^%$", "")
                if k ~= "" then keys[#keys + 1] = { rk = rk, k = k } end
            end
        end
        table.sort(keys, function(a, b) return a.k < b.k end)
        for i = 1, #keys do
            local k = keys[i].k
            local v = payload[keys[i].rk]
            local vt = type(v)
            if vt == "number" then add("aic_rn", k, v)
            elseif vt == "boolean" then add("aic_rb", k, v)
            else add("aic_rk", k); add("aic_rs", vt == "string" and v or tostring(v)) end
        end
    elseif t == "string" then add("aic_rk", ""); add("aic_rs", payload)
    elseif t == "number" then add("aic_rn", "", payload)
    elseif t == "boolean" then add("aic_rb", "", payload)
    end
    local res = add("aic_rgo", c)
    if res == false then return false, "bridge rejected " .. c end
    return true
end

function A.SurrenderOn()
    return type(A.SURRENDER) ~= "table" or A.SURRENDER.on ~= false
end

function A.SurrenderEligible(ctx)
    if not A.SurrenderOn() then return false end
    if type(ctx) ~= "table" or isPlayerOwned(ctx) then return false end
    if tonumber(ctx.surr_ok) ~= 1 then return false end
    if (tonumber(ctx.surr_cool) or 0) > 0 then return false end
    local hull = tonumber(ctx.hull)
    if hull and hull >= 25 then return false end
    return true
end

local function hasSafePassageWords(text)
    local low = tostring(text or ""):lower()
    return low:find("safe passage", 1, true) ~= nil
        or low:find("let your crew go", 1, true) ~= nil
        or low:find("spare your crew", 1, true) ~= nil
        or low:find("crew go free", 1, true) ~= nil
        or low:find("next station", 1, true) ~= nil
        or low:find("quarter", 1, true) ~= nil
        or low:find("mercy", 1, true) ~= nil
end

function A.SurrenderIntent(text, ctx)
    local low = tostring(text or ""):lower()
    if low == "" then return nil end
    local isSurrenderAsk =
        low:find("surrender", 1, true) ~= nil
        or low:find("strike your colou", 1, true) ~= nil
        or low:find("strike your color", 1, true) ~= nil
        or low:find("lay down", 1, true) ~= nil
        or low:find("stand down", 1, true) ~= nil
        or low:find("yield", 1, true) ~= nil
        or low:find("offer quarter", 1, true) ~= nil
        or low:find("offer them terms", 1, true) ~= nil
        or low:find("offer terms", 1, true) ~= nil
        or low:find("give up your ship", 1, true) ~= nil
        or low:find("abandon ship", 1, true) ~= nil
        or low:find("spare your crew", 1, true) ~= nil
        or low:find("safe passage", 1, true) ~= nil
    if not isSurrenderAsk then
        -- Also match explicit combat demand phrasings paired with ship/hull/crew leverage
        if (low:find("reinforcement", 1, true) or low:find("carrier is", 1, true) or low:find("two minutes out", 1, true) or low:find("surrounded", 1, true))
           and (low:find("drop", 1, true) or low:find("weapon", 1, true) or low:find("over", 1, true) or low:find("ship", 1, true)) then
            isSurrenderAsk = true
        elseif (low:find("reactor", 1, true) or low:find("finish you", 1, true) or low:find("blow you", 1, true))
           and (low:find("last chance", 1, true) or low:find("live", 1, true) or low:find("crew", 1, true) or low:find("cease", 1, true)) then
            isSurrenderAsk = true
        end
    end
    if not isSurrenderAsk then return nil end

    if low:find("bribe", 1, true) or low:find("ransom", 1, true) or low:find("credits", 1, true) or low:find("pay you", 1, true) then
        return "bribe"
    end
    if low:find("carrier", 1, true) or low:find("reinforcement", 1, true) or low:find("fleet is jumping", 1, true)
       or low:find("minutes out", 1, true) or low:find("wing is inbound", 1, true) then
        return "deceive"
    end
    if low:find("reactor", 1, true) or low:find("destroy you", 1, true) or low:find("finish you", 1, true)
       or low:find("blow you", 1, true) or low:find("open fire", 1, true) or low:find("last chance", 1, true) then
        return "threaten"
    end
    return "persuade"
end

function A.SurrenderChance(ctx, intent, card, text)
    local hull = math.max(0, math.min(24, tonumber(ctx and ctx.hull) or 20))
    local morale = math.max(0, math.min(15, tonumber(ctx and ctx.surr_morale) or 5))
    local cls = tostring(ctx and ctx.surr_class or "m"):lower()
    local crew = math.max(0, tonumber(ctx and ctx.surr_crew) or 0)
    local skill = math.max(0, math.min(15, tonumber(ctx and (ctx.skill or ctx.npc_skill)) or 0))
    local chance = 25 + (25 - hull) * 2 - morale * 3

    if cls == "s" then chance = chance + 10
    elseif cls == "l" then chance = chance - 12
    elseif cls == "xl" then chance = chance - 20
    end

    if crew > 20 then chance = chance - 5 end
    if intent == "persuade" and hasSafePassageWords(text) then chance = chance + 12
    elseif intent == "bribe" then chance = chance + 8
    elseif intent == "threaten" then chance = chance + 4
    elseif intent == "deceive" then
        chance = chance + 5
        if A.DndPolicyMemory and A.DndPolicyMemory("deceive") and type(card) == "table" and (tonumber(card.dnd_lies_ok) or 0) > 0 then
            chance = chance - math.min(20, (tonumber(card.dnd_lies_ok) or 0) * 5)
        end
    end
    chance = chance + math.floor(skill * 1.5)
    return math.max(5, math.min(95, chance))
end

function A.SurrenderRoll(chance, forcedRoll)
    local roll = tonumber(forcedRoll)
    if roll then
        roll = math.max(1, math.min(100, math.floor(roll)))
    else
        roll = math.random(1, 100)
    end
    local tier
    if A.DndPolicyTier then
        tier = A.DndPolicyTier(chance, roll, SURRENDER_TIERS)
    end
    if type(tier) ~= "table" then
        local margin = chance - roll
        if margin >= 25 then tier = SURRENDER_TIERS[1]
        elseif margin >= 0 then tier = SURRENDER_TIERS[2]
        elseif margin >= -24 then tier = SURRENDER_TIERS[3]
        else tier = SURRENDER_TIERS[4]
        end
    end
    return roll, tier
end

function A.SurrenderOwnsTurn(ctx)
    return A.SurrenderEligible(ctx)
end

-- Must start with "\n\nTHE " when non-empty to satisfy gov.block attribution signature ("^\n\n[TY][HO][EU]").
function A.SurrenderPromptBlock(ctx, card, text, token, opts)
    if not A.SurrenderOn() or type(ctx) ~= "table" then return "" end

    if isPlayerOwned(ctx) then
        ctx._surrTurn = nil
        local hull = tonumber(ctx.hull)
        local hostn = tonumber(ctx.hostn) or 0
        local lockon = tostring(ctx.lockon or ""):lower()
        local locked = (lockon ~= "" and lockon ~= "0" and lockon ~= "false")
        if hull and hull < 25 and (hostn > 0 or locked) then
            return "\n\nTHE CODE OF SERVICE DISCIPLINE (s. 73): Your vessel is heavily damaged ("
                .. tostring(math.floor(hull)) .. "% hull) with hostile contacts present. Under Section 73 "
                .. "of the Code of Service Discipline, surrendering or abandoning your ship is an offence "
                .. "unless you have done everything possible to defend her and continued defence is hopeless. "
                .. "Report your condition accurately to your commander."
        end
        return ""
    end

    if not A.SurrenderEligible(ctx) then
        ctx._surrTurn = nil
        return ""
    end

    local hull = math.floor(tonumber(ctx.hull) or 0)
    local cls = tostring(ctx.surr_class or "m"):upper()
    local crew = math.floor(tonumber(ctx.surr_crew) or 0)
    local morale = math.floor(tonumber(ctx.surr_morale) or 0)
    local hostn = math.floor(tonumber(ctx.hostn) or 0)
    local intent = A.SurrenderIntent(text, ctx)
    local chance = A.SurrenderChance(ctx, intent or "persuade", card, text)
    local safeAsked = hasSafePassageWords(text)

    local lines = {
        "\n\nTHE SITUATION ABOARD YOUR SHIP: Your hull is at " .. tostring(hull) .. "% ("
            .. cls .. "-class, " .. tostring(crew) .. " crew aboard, morale rating " .. tostring(morale)
            .. "/15, " .. tostring(hostn) .. " hostile contact(s) in range).",
        "SURRENDER CHOICE MENU: Include \"surrender_decision\": \"surrender\" | \"terms\" | \"refuse\" and "
            .. "\"promise\": \"safe_passage\" | \"none\" in your JSON reply.",
    }

    if intent then
        local roll, tier = A.SurrenderRoll(chance, ctx._surrTestRoll)
        local allowed = (tier.id == "SUCCESS" or tier.id == "EXCEPTIONAL")
        ctx._surrTurn = {
            eligible = true,
            shipid = tostring(ctx.npc_shipid or ""),
            intent = intent,
            chance = chance,
            roll = roll,
            tier = tier.id,
            allowed = allowed,
            askedSafePassage = safeAsked,
            by = tostring(ctx.surr_by or "Commander"),
        }
        if allowed then
            lines[#lines + 1] = "CAPITULATION CHECK (" .. tostring(intent) .. ", chance " .. tostring(chance)
                .. "%, roll " .. tostring(roll) .. " -> " .. tostring(tier.id) .. "): Your crew is beaten; "
                .. "you may choose \"surrender\" (or \"terms\" if bargaining for safe passage)."
        else
            lines[#lines + 1] = "CAPITULATION CHECK (" .. tostring(intent) .. ", chance " .. tostring(chance)
                .. "%, roll " .. tostring(roll) .. " -> " .. tostring(tier.id) .. "): You will NOT surrender on this line; "
                .. "choose \"refuse\" (or \"terms\" if stalling). Do not choose \"surrender\"."
        end
    else
        ctx._surrTurn = {
            eligible = true,
            shipid = tostring(ctx.npc_shipid or ""),
            intent = nil,
            chance = chance,
            allowed = false,
            askedSafePassage = safeAsked,
            by = tostring(ctx.surr_by or "Commander"),
        }
        lines[#lines + 1] = "The caller has not demanded surrender on this line; choose \"refuse\" or \"terms\", never \"surrender\"."
    end

    local doc = A.SurrenderDoctrine(type(opts) == "table" and opts.doctrine or nil)
    if #(doc.lines or {}) > 0 then
        lines[#lines + 1] = "PLAYER DOCTRINE (combat/quarter): " .. table.concat(doc.lines, "; ") .. "."
    end

    return table.concat(lines, " ")
end

function A.SurrenderOnReply(obj, ctx, card, text, token, raw, checkTier)
    if not A.SurrenderOn() or not A.SurrenderEligible(ctx) then return false, "ineligible" end
    if type(obj) ~= "table" and type(raw) == "string" and raw ~= "" then
        if type(A.DecodeJsonLoose) == "function" then
            local okL, decObj = pcall(A.DecodeJsonLoose, raw)
            if okL and type(decObj) == "table" then obj = decObj end
        end
        if type(obj) ~= "table" and type(A.ReadChoice) == "function" then
            local okR, rc = pcall(A.ReadChoice, raw, A.SURRENDER_READ)
            if okR and type(rc) == "table" and rc.choice then
                obj = {
                    surrender_decision = rc.choice,
                    promise = raw:match('"promise"%s*:%s*"([^"]*)"') or "",
                }
            end
        end
    end
    if type(obj) ~= "table" then return false, "no_json" end

    local rawDec = obj.surrender_decision
    local dec = nil
    if rawDec ~= nil and tostring(rawDec) ~= "" then
        if type(A.NormalizeChoice) == "function" then
            dec = A.NormalizeChoice(rawDec, VALID_DECISIONS, A.SURRENDER_READ.synonyms)
        else
            dec = tostring(rawDec):lower()
        end
    end
    if not dec or not VALID_DECISIONS[dec] then return false, "invalid_decision" end

    local turn = type(ctx._surrTurn) == "table" and ctx._surrTurn or nil
    local shipid = tostring((turn and turn.shipid ~= "" and turn.shipid) or ctx.npc_shipid or "")
    if shipid == "" then return false, "no_shipid" end

    local promStr = tostring(obj.promise or ""):lower():gsub("[%s%-%.]+", "_"):gsub("^_+", ""):gsub("_+$", "")
    local promise = (promStr == "safe_passage" or (turn and turn.askedSafePassage == true)) and 1 or 0
    local byName = tostring((turn and turn.by) or ctx.surr_by or "Commander")

    if dec == "surrender" then
        if turn and turn.intent ~= nil and turn.allowed == true then
            if AddUITriggeredEvent then
                pcall(function()
                    emitUi( "surrender_apply", {
                        shipid = shipid,
                        promise = promise,
                        by = byName,
                    })
                end)
            end
            log("SURRENDER dispatched apply shipid=" .. shipid .. " promise=" .. tostring(promise) .. " by=" .. byName)
            return true, "applied"
        end
        if turn and turn.intent ~= nil and AddUITriggeredEvent then
            pcall(function()
                emitUi( "surrender_cooldown", { shipid = shipid, mins = COOLDOWN_MINS })
            end)
        end
        log("SURRENDER refused/blocked shipid=" .. shipid .. " dec=surrender")
        return false, "blocked_by_dice"
    elseif dec == "refuse" then
        if turn and turn.intent ~= nil then
            if AddUITriggeredEvent then
                pcall(function()
                    emitUi( "surrender_cooldown", { shipid = shipid, mins = COOLDOWN_MINS })
                end)
            end
            log("SURRENDER refused -> cooldown shipid=" .. shipid)
            return true, "refused"
        end
        return false, "no_attempt"
    end

    return true, "terms"
end

-- Top-level reporter with zero nested function definitions so voicecensus scans A.Voice in this enclosing span.
function A.SurrenderReportDone(param)
    local p = parsePipe(param)
    local ok = tonumber(p.ok) == 1
    local shipId = tostring(p.shipid or "")
    if not ok then
        log("SURRENDER apply did not transfer ship=" .. shipId .. " reason=" .. tostring(p.reason or "unknown"))
        return false
    end

    local S = A._surrender
    local shipName = (tostring(p.ship or "") ~= "") and tostring(p.ship) or shipId
    local facId = tostring(p.fac or "")
    local facName = resolveFacName(p.fname, facId)
    local byName = (tostring(p.by or "") ~= "") and tostring(p.by) or "Commander"
    local crewN = math.floor(tonumber(p.crew) or 0)
    local promise = tonumber(p.promise) == 1
    local secName = tostring(p.sector or "")
    local atSec = math.floor(tonumber(p.t) or nowSec())
    local fate = promise and "promised safe passage" or "retained aboard"

    S.prizes = S.prizes or {}
    table.insert(S.prizes, 1, {
        at = atSec,
        ship = shipName,
        shipid = shipId,
        fac = facId,
        from = (facName ~= "") and facName or "Unknown",
        by = byName,
        crewFate = fate,
    })
    trimPrizes(S.prizes)
    save()

    if A.HarmRecord and facId ~= "" then
        pcall(A.HarmRecord, {
            k = "ship_surrendered",
            by = "player",
            on = facId,
            n = 1,
            x = shipName,
            w = (secName ~= "") and secName or nil,
            t = atSec,
            dk = "surr:" .. shipId .. ":" .. tostring(atSec),
            src = "lua:surrender",
            vs = 1,
        })
    end

    local titleStr = "Prize taken: " .. shipName
    local bodyStr = byName .. " accepted the surrender of " .. shipName
        .. ((facName ~= "") and (" (" .. facName .. ")") or "")
        .. ((secName ~= "") and (" in " .. secName) or "")
        .. "; " .. tostring(crewN) .. " crew " .. (promise and "promised safe passage to the next station." or "held aboard.")
    if A.Voice then
        A.Voice({
            family = "surrender",
            speaker = { name = byName, role = "officer", faction = "player" },
            facts = { ship = shipName, faction = facName, sector = secName, crew = crewN, fate = fate, by = byName },
            brief = "Report in one crisp sentence that the damaged enemy ship struck her colours and was secured as a prize.",
            plain = { title = titleStr, body = bodyStr, sender = byName },
            record = titleStr,
            sender = byName,
            priority = "low",
            key = "surr:" .. shipId .. ":" .. tostring(atSec),
        })
    elseif AddUITriggeredEvent then
        emitUi( "comms_incoming", {
            title = titleStr,
            body = bodyStr,
            sender = byName,
            fac = facId,
            priority = "low",
        })
    end
    return true
end

-- Top-level promise-watch reporter with zero nested function definitions for voicecensus scanning.
function A.SurrenderReportPromise(param)
    local p = parsePipe(param)
    local status = tostring(p.status or "")
    if status ~= "kept" and status ~= "broken" then return false end

    local S = A._surrender
    local shipId = tostring(p.shipid or "")
    local shipName = (tostring(p.ship or "") ~= "") and tostring(p.ship) or shipId
    local facId = tostring(p.fac or "")
    local facName = resolveFacName(p.fname, facId)
    local facTag = (facName ~= "") and (" (" .. facName .. ")") or ""
    local crewN = math.floor(tonumber(p.crew) or 0)
    local atSec = math.floor(tonumber(p.t) or nowSec())
    local fate = (status == "kept") and "released under safe passage" or "quarter broken"

    for _, e in ipairs(S.prizes or {}) do
        if (shipId ~= "" and e.shipid == shipId) or (shipName ~= "" and e.ship == shipName) then
            e.crewFate = fate
            break
        end
    end
    save()

    if status == "broken" and A.HarmRecord and facId ~= "" then
        pcall(A.HarmRecord, {
            k = "quarter_broken",
            by = "player",
            on = facId,
            n = 1,
            x = shipName,
            t = atSec,
            dk = "qbrk:" .. shipId .. ":" .. tostring(atSec),
            src = "lua:surrender",
            vs = 1,
        })
    end

    local titleStr = (status == "kept") and ("Safe passage kept: " .. shipName) or ("Quarter broken: " .. shipName)
    local bodyStr = (status == "kept")
        and ("Prize ship " .. shipName .. " docked cleanly; the " .. tostring(crewN) .. " captured crew" .. facTag .. " have been granted safe passage as promised.")
        or ("Safe passage promised to the " .. tostring(crewN) .. " crew of " .. shipName .. facTag .. " was broken before docking.")
    local senderName = "Fleet Watch"
    if A.Voice then
        A.Voice({
            family = "surrender",
            speaker = { name = senderName, role = "officer", faction = "player" },
            facts = { ship = shipName, faction = facName, crew = crewN, status = status, fate = fate },
            brief = (status == "kept")
                and "Report briefly that the captured prize reached port and the safe-passage promise to her crew was honoured."
                or "Report briefly that the safe-passage pledge to the captured crew was broken before the ship docked.",
            plain = { title = titleStr, body = bodyStr, sender = senderName },
            record = titleStr,
            sender = senderName,
            priority = (status == "broken") and "normal" or "low",
            key = "surrprom:" .. shipId .. ":" .. status .. ":" .. tostring(atSec),
        })
    elseif AddUITriggeredEvent then
        emitUi( "comms_incoming", {
            title = titleStr,
            body = bodyStr,
            sender = senderName,
            fac = facId,
            priority = (status == "broken") and "normal" or "low",
        })
    end
    return true
end

if RegisterEvent then
    RegisterEvent("AIChat.surrender_done", function(_, p) A.SurrenderReportDone(p) end)
    RegisterEvent("AIChat.surrender_promise", function(_, p) A.SurrenderReportPromise(p) end)
    RegisterEvent("AIChat.open", function() A.SurrenderSyncCfg() end)
    RegisterEvent("AIChat.backend_config", function() A.SurrenderSyncCfg() end)
    RegisterEvent("AIChat.toggles_config", function() A.SurrenderSyncCfg() end)
end

if DebugError then DebugError("[AICHAT][SURRENDER] aic_surrender.lua loaded") end
