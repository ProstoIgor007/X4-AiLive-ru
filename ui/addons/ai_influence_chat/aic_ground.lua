-- aic_ground.lua - CONVO-GROUND-1 slice 1 (Ken 2026-11-14: "desperation is not even a value that we roll ... there needs to be
-- more factors that change the landscape of a conversation"; decision ledger CONVO-GROUND-1 = A, "work it into what we have").
--
-- THE GROUND OF A CONVERSATION. The dice read the player's stats and the other person's fixed character; this file adds the other
-- person's SITUATION, from real game state and never from the model. Slice 1 is trade, for a station manager, on persuade and
-- bribe, and it only ADDS what the roll does not read today (the agreed contract with Codex, Agent Board row CONVO-GROUND-1 v2):
--   NEED          how badly the station must have the ware: its stock level (already scored by aic_supply.lua SupplyMerit and
--                 passed in as needPts), plus what that score does not count - the realm at war, a strained treasury, a crisis
--                 contract at that station
--   ALTERNATIVES  whether the buyer can turn elsewhere: other stations SELLING that ware in reach (src), others already seen
--                 delivering it there (oth). Unknown stays unknown: it changes nothing and says nothing.
--   and from the two, NEED TOWARD YOU, which also bounds the premium a manager may grant (GroundPremMax).
-- Nothing is moved out of SupplyMerit; its clamps and order stand. With the setting on CHARACTER ONLY, or this file missing,
-- GroundTerm is 0 and GroundPremMax is the old ceiling, so the roll is exactly what it was in build 652.
--
-- Who calls what: aic_supply.lua SupplyPromptBlock binds the turn (A._groundNow = A.GroundTurn(h, said, needPts), cleared at its
-- top on every turn); aic_uix.lua DndTurnCheck adds A.GroundTerm(intent) after SupplyMeritBonus; aic_supply.lua SupplyValidate
-- caps the premium with A.GroundPremMax(h, ware); aic_menu.lua shows A.GroundWords under the Read line. Those three callers are
-- Codex's files and arrive with its half; until then this file is loaded, gated and inert in play.
AI_Influence = AI_Influence or {}
local A = AI_Influence

A.GROUND = A.GROUND or {}
if A.GROUND.on == nil then A.GROUND.on = true end   -- s_ground: THEIR SITUATION AND CHARACTER (true) / CHARACTER ONLY (false)
-- starting weights (the spec: "to be tuned by replay and play"); every result is clamped below
A.GROUND_K = A.GROUND_K or {
    war = 5,          -- the buyer's realm is in a real war (not the Xenon or the Kha'ak)
    strained = 5,     -- its treasury is desperate (aic_treasury.lua TreasuryDesperate)
    crisis = 5,       -- a crisis or stalled-shipyard contract stands at that station for that ware
    plusMax = 15, minusMax = 20,
    cut = { 0, 0.35, 0.6, 0.8 },   -- the share of the need that other sources take away: none, one, two, three or more
    premFloor = 10, premCeil = 25,
}

local function s(x) return tostring(x == nil and "" or x) end
local function num(x) return tonumber(x) or 0 end
local function clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end return v end
local function round(v) return math.floor(v + 0.5) end
local function log(m) if DebugError then DebugError("[AICHAT][GROUND] " .. s(m)) end end

-- pure: the offer the talk is about - the ware named (id or name, any case), else the station's shortest ware -> offer | nil
function A.GroundOffer(h, ware)
    if type(h) ~= "table" or type(h.offers) ~= "table" then return nil end
    local w = s(ware):lower()
    local best
    for _, o in ipairs(h.offers) do
        if type(o) == "table" then
            if w ~= "" and (s(o.ware):lower() == w or s(o.wname):lower() == w) then return o end
            if not best or num(o.lvl) > num(best.lvl) then best = o end
        end
    end
    if w ~= "" then return nil end
    return best
end
-- pure: the stock score aic_supply.lua gives (SupplyMerit) - used only when the caller passes none
function A.GroundNeedPts(lvl)
    lvl = tonumber(lvl)
    if not lvl then return 0 end
    return (lvl >= 70) and 20 or ((lvl >= 40) and 10 or ((lvl >= 15) and 0 or -10))
end
-- pure: what is known of the buyer's other sources -> count | nil (nil = nothing was read: unknown, never zero)
function A.GroundSources(o)
    if type(o) ~= "table" then return nil end
    local src, oth = tonumber(o.src), tonumber(o.oth)
    local known = (src ~= nil and src >= 0) or (oth ~= nil and oth >= 0)
    if not known then return nil end
    return ((src and src > 0) and math.floor(src) or 0) + ((oth == 1) and 1 or 0)
end
-- pure: the ground for one offer. h = the station picture (aic_supply.lua SupplyHereParse; each offer may carry src, oth, srck),
-- ware = id or name ("" = its shortest ware), pic = the realm's census picture or nil, strained = true when its treasury is
-- desperate, needPts = SupplyMerit's stock score (nil = computed here), crisis = true when a crisis contract stands for it.
-- -> { ware, wname, need 0-10, alt 0-10 | nil, needYou 0-10, plus, minus, extra (-20..+15), premMax (10..25), words, why } | nil
function A.GroundFor(h, ware, pic, strained, needPts, crisis)
    local o = A.GroundOffer(h, ware)
    if not o then return nil end
    local K = A.GROUND_K
    local lvl = tonumber(o.lvl)
    local need = clamp(round(num(lvl) / 10), 0, 10)
    needPts = tonumber(needPts) or A.GroundNeedPts(lvl)
    local plus, why, words = 0, {}, {}
    local wname = (s(o.wname) ~= "") and s(o.wname) or s(o.ware)
    if lvl then
        words[#words + 1] = ((lvl >= 70) and "badly short of " or ((lvl >= 40) and "short of " or ((lvl >= 15) and "not short of " or "well supplied with "))) .. wname
    end
    local wars = (A.EstateWars and type(pic) == "table") and num(A.EstateWars(pic)) or 0
    if wars > 0 then plus = plus + K.war; why[#why + 1] = "realm at war +" .. K.war; words[#words + 1] = "their realm is at war" end
    if strained == true then plus = plus + K.strained; why[#why + 1] = "treasury strained +" .. K.strained; words[#words + 1] = "their treasury is strained" end
    if crisis == true then plus = plus + K.crisis; why[#why + 1] = "crisis contract +" .. K.crisis; words[#words + 1] = "the station has called for this ware" end
    plus = clamp(plus, 0, K.plusMax)
    -- the other sources take a share of the whole need away (the stock score aic_supply.lua adds, and the plus above); a station
    -- that is not short has nothing to take away
    local n = A.GroundSources(o)
    local f, minus, alt = 0, 0, nil
    if n ~= nil then
        f = K.cut[math.min(n, 3) + 1]
        alt = clamp(n * 3, 0, 10)
        minus = clamp(round((math.max(0, needPts) + plus) * f), 0, K.minusMax)
        if minus > 0 then why[#why + 1] = n .. " other source(s) -" .. minus end
        -- the screen names only what the player has grounds to know: stations they have found (srck), deliveries they were told of.
        -- 661 (Codex's review): never the true count - "no other seller in reach" from src = 0 told the player that none exists
        -- even where they have not looked. With none known the words are the same whether sellers are hidden or absent.
        local seen = tonumber(o.srck)
        if seen and seen > 0 then
            words[#words + 1] = (seen == 1) and "one other seller in reach" or (math.floor(seen) .. " other sellers in reach")
        elseif tonumber(o.oth) == 1 then
            words[#words + 1] = "others already deliver it"
        elseif seen and seen == 0 then
            words[#words + 1] = "no other seller you know of in reach"
        end
    end
    local needYou = clamp(round(need * (1 - f)), 0, 10)
    return { ware = s(o.ware), wname = wname, need = need, alt = alt, needYou = needYou, plus = plus, minus = minus,
             extra = clamp(plus - minus, -K.minusMax, K.plusMax),
             premMax = clamp(K.premFloor + round(needYou * 1.5), K.premFloor, K.premCeil), words = words, why = why }
end
-- pure: what the ground adds to one tactic's chance. Persuasion reads it whole; a bribe reads half (its own price already
-- weighs the person); threats and lies wait for slice 3 (what they know of you).
function A.GroundTermOf(g, intent, on)
    if on == false or type(g) ~= "table" then return 0 end
    local e = num(g.extra)
    if intent == "persuade" then return e end
    if intent == "bribe" then return (e >= 0) and math.floor(e / 2) or -math.floor(-e / 2) end
    return 0
end
-- pure: the words under the Read line -> "" when there is nothing the player has grounds to know
function A.GroundWords(g, on)
    if on == false or type(g) ~= "table" or type(g.words) ~= "table" or #g.words == 0 then return "" end
    return table.concat(g.words, "; ")
end

-- pure (666, live 665: the full words ran off the right edge of the conversation): the same facts fitted to the one
-- "Their side:" line. The full words stay as they are wherever else they are read.
local SHORT = { { "their realm is at war", "realm at war" }, { "their treasury is strained", "short of money" },
                { "the station has called for this ware", "has called for it" },
                { "no other seller you know of in reach", "no other seller known" }, { " in reach", "" } }
function A.GroundLine(g, on)
    local t = A.GroundWords(g, on)
    for _, p in ipairs(SHORT) do
        local a, b = t:find(p[1], 1, true)
        if a then t = t:sub(1, a - 1) .. p[2] .. t:sub(b + 1) end
    end
    return t
end

-- ---- live (the three callers are Codex's; these read the turn's bound object and never consume it)
function A.GroundPic(fac)
    local pic = (A.TreasuryPic and A.TreasuryPic(fac)) or (A._strat and A._strat[s(fac)]) or nil
    local strained = false
    if pic and A.TreasuryDesperate then
        local ok, d = pcall(A.TreasuryDesperate, pic)
        strained = ok and d == true
    end
    return pic, strained
end
-- the turn: which ware the commander's line is about (as SupplyMerit reads it: a ware named in the line, else the shortest)
function A.GroundTurn(h, said, needPts)
    if A.GROUND.on == false or type(h) ~= "table" then return nil end
    local t, ware = s(said):lower(), ""
    for _, o in ipairs(type(h.offers) == "table" and h.offers or {}) do
        if (s(o.wname) ~= "" and t:find(s(o.wname):lower(), 1, true)) or (s(o.ware) ~= "" and t:find(s(o.ware):lower(), 1, true)) then ware = s(o.ware) break end
    end
    local pic, strained = A.GroundPic(h.fac)
    local g = A.GroundFor(h, ware, pic, strained, needPts, h.crisis == true)
    if g then
        log(s(h.sname) .. " " .. s(h.stn) .. ": " .. g.wname .. " need " .. g.need .. ", toward you " .. g.needYou .. ", extra " .. g.extra
            .. ", premium ceiling " .. g.premMax .. "%" .. ((#g.why > 0) and (" (" .. table.concat(g.why, "; ") .. ")") or ""))
    end
    return g
end
function A.GroundTerm(intent)
    return A.GroundTermOf(A._groundNow, intent, A.GROUND.on)
end
function A.GroundPremMax(h, ware)
    local old = (A.SUPPLY and tonumber(A.SUPPLY.PREM_MAX)) or A.GROUND_K.premCeil
    if A.GROUND.on == false then return old end
    local pic, strained = A.GroundPic(type(h) == "table" and h.fac or nil)
    local g = A.GroundFor(h, ware, pic, strained, nil, type(h) == "table" and h.crisis == true)
    if not g then return old end
    return math.min(old, g.premMax)
end
function A.GroundShown()
    return A.GroundWords(A._groundNow, A.GROUND.on)
end

log("aic_ground.lua loaded (" .. ((A.GROUND.on == false) and "character only" or "their situation and character") .. ")")
