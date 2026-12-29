-- aic_retrieve.lua - PROMPT-8K S2 / SPEC-912 retrieval: GRADE EVERY PIECE, THEN FIT THE BEST INTO THE BUDGET (Ken 2026-11-16:
-- "limit retrieval and rag algorithms to focus on information most important to the question or situation the player is asking,
-- and fit graded information into the prompt inside the set context limit when working with local models").
--
-- On a SHORT or FIT briefing each provider hands the compiler ITEMS instead of one block (spec R2):
--   { id, provider, text, tok, authority, names = {..}, topics = {..}, w, age (hours), mandatory, key, keepSuperseded, order }
-- This file is pure: build the turn's query (R1), grade each item (R3), settle engine-versus-memory clashes (truth in the data),
-- and fit the best into the input budget (R4), reporting every pick and drop (never silent). Rendering, token counting on the
-- server and the profile live elsewhere (aic_compiler.lua, aic_local.lua). FULL briefings never come here: byte for byte as before.
-- Spec: Notion PROMPT-8K section 3.7. Gate: tools/retrievegate_test.py (RETRIEVALBENCH).

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][RETRIEVE] " .. tostring(m)) end end

A.RETRIEVE = A.RETRIEVE or {}
local R = A.RETRIEVE
R.CHARS_PER_TOKEN = R.CHARS_PER_TOKEN or 4.0   -- the estimate when the server cannot count (Qwen measured 4.19; 4.0 errs long)
R.CEILING = R.CEILING or 0.35                   -- no provider takes more than this share of the budget
R.STOP = R.STOP or 0.97                         -- fill to this share of the budget, then stop (the exact count runs after)
R.BONUS_NEW = R.BONUS_NEW or 1.15               -- a provider not yet in the briefing is worth a little more (variety of evidence)
R.BACKGROUND = R.BACKGROUND or 0.15             -- relevance of an item nothing in the turn points to
-- Ken: "focus on information most important to the question". Room left over is NOT filled with what nothing in the turn points
-- to - a small model reads less better (RETRIEVALBENCH: an order turn padded with news). opts.fill = true fills anyway.
R.MIN_REL = R.MIN_REL or 0.3
-- a topic match is worth 0.8, except where the topic alone says little: a place matters when it is NAMED
R.TOPIC_REL = R.TOPIC_REL or { place = 0.35 }

-- SPEC-912 authority classes (aic_compiler.lua A.PROMPT_AUTHORITY) -> how far the grade trusts them
R.AUTH = R.AUTH or { engine = 1.0, dice = 1.0, ledger = 0.95, rules = 0.9, code = 0.9, history = 0.8, observed = 0.7,
    mixed = 0.65, assessed = 0.6, news = 0.6, minted = 0.5, rumour = 0.4, claim = 0.45 }
-- which classes are the WORLD's word (they win a clash) and which are someone's memory or account (they lose it)
local WORLD = { engine = true, dice = true, ledger = true }
-- hours for a piece's worth to halve (nil = does not fade within a briefing)
R.HALF = R.HALF or { history = 720, observed = 720, claim = 720, news = 24, rumour = 24, assessed = 168, mixed = 48 }

-- the player's words -> the topics they point to (spec R3: the intent's topics). Words, not stems: whole-word matches.
R.TOPIC_WORDS = R.TOPIC_WORDS or {
    orders = { "patrol", "attack", "engage", "dock", "hold", "move", "go", "goto", "withdraw", "retreat", "explore", "recon",
        "escort", "follow", "return", "recall", "mine", "trade", "buy", "sell", "deploy", "order", "orders", "take", "send", "strike" },
    fleet = { "fleet", "ship", "ships", "wing", "wings", "squadron", "fighters", "escorts", "group", "groups", "hull", "shields",
        "weapons", "ammunition", "losses", "lost" },
    chain = { "officer", "officers", "commander", "captain", "admiral", "commodore", "chain", "superior", "promotion", "promote",
        "rank", "post", "posting", "seat" },
    temper = { "trust", "loyal", "loyalty", "feel", "angry", "resent", "afraid", "happy", "morale", "think", "opinion" },
    memory = { "remember", "recall", "last", "before", "earlier", "promised", "promise", "told", "said", "ago" },
    news = { "news", "heard", "rumour", "rumor", "happening", "war", "wars", "latest" },
    intel = { "intelligence", "intel", "secret", "secrets", "spy", "report", "reports", "know", "sighting", "sightings" },
    trade = { "price", "prices", "sell", "buy", "trade", "credits", "money", "pay", "deal", "contract", "supply", "market" },
    cargo = { "cargo", "hold", "carry", "carrying", "units", "deliver", "delivery", "wares" },
    law = { "code", "law", "regulation", "regulations", "court", "martial", "duty", "lawful" },
    place = { "where", "sector", "station", "gate", "here", "there", "location" },
    doctrine = { "doctrine", "formation", "tactics", "risk", "commit" },
    combat = { "xenon", "khaak", "kha'ak", "enemy", "enemies", "hostile", "hostiles", "threat", "threats", "fight", "battle", "under" },
}
-- the intent reader's verdicts (aic_intent.lua) -> topics
R.INTENT_TOPICS = R.INTENT_TOPICS or { persuade = { "temper", "memory" }, threaten = { "temper" }, bribe = { "trade", "temper" },
    deceive = { "memory" }, claim = { "memory", "intel" }, order = { "orders", "fleet", "place" }, deal = { "trade", "cargo" } }

local function lower(s) return string.lower(tostring(s or "")) end
local function words(s)
    local out = {}
    for w in lower(s):gsub("[^%w']", " "):gmatch("%S+") do out[#out + 1] = w end
    return out
end
-- pure: an item's cost in tokens (its own tok when the server counted it)
function A.RetrieveTokens(item)
    if type(item) ~= "table" then return 0 end
    if tonumber(item.tok) then return math.max(0, math.floor(tonumber(item.tok))) end
    return math.ceil(#tostring(item.text or "") / R.CHARS_PER_TOKEN)
end

-- R1 pure: the query of a turn. line = the player's words; intent = the reader's verdict ("persuade", "order", "none" ...);
-- sit = the situation's names { ships = {..}, people = {..}, sectors = {..}, factions = {..} }; recent = the last lines spoken;
-- focus = extra topics the mode adds (a fight under way -> "combat"). -> { words = set, names = set, topics = set, ordered }
function A.RetrieveQuery(line, intent, sit, recent, focus)
    local q = { words = {}, names = {}, topics = {}, intent = lower(intent) }
    local function addWords(s, weight)
        for _, w in ipairs(words(s)) do if #w > 2 then q.words[w] = math.max(q.words[w] or 0, weight) end end
    end
    addWords(line, 1)
    for _, l in ipairs(type(recent) == "table" and recent or {}) do addWords(l, 0.5) end
    local lw = {}
    for _, w in ipairs(words(line)) do lw[w] = true end
    for topic, list in pairs(R.TOPIC_WORDS) do
        for _, w in ipairs(list) do if lw[w] then q.topics[topic] = true; break end end
    end
    for _, t in ipairs(R.INTENT_TOPICS[q.intent] or {}) do q.topics[t] = true end
    for _, t in ipairs(type(focus) == "table" and focus or {}) do q.topics[t] = true end
    -- names: those the situation knows that the line (or the last lines) actually says
    local said = lower(line) .. " " .. lower(table.concat(type(recent) == "table" and recent or {}, " "))
    if type(sit) == "table" then
        for _, kind in ipairs({ "ships", "people", "sectors", "factions" }) do
            for _, n in ipairs(type(sit[kind]) == "table" and sit[kind] or {}) do
                local ln = lower(n)
                if ln ~= "" and said:find(ln, 1, true) then q.names[ln] = true end
            end
        end
    end
    return q
end

-- pure: the best name match of an item against the query (1 = the line names it)
local function nameHit(item, q)
    for _, n in ipairs(type(item.names) == "table" and item.names or {}) do
        local ln = lower(n)
        if ln ~= "" and q.names[ln] then return true end
    end
    return false
end
-- -> the best topic relevance the item earns (0 = none of its topics is the turn's)
local function topicHit(item, q)
    local best = 0
    for _, t in ipairs(type(item.topics) == "table" and item.topics or {}) do
        if q.topics[t] then best = math.max(best, R.TOPIC_REL[t] or 0.8) end
    end
    return best
end
-- pure: word overlap, rare-word heavy, scaled into 0..0.7 (it never beats a name or a topic)
local function lexical(item, q)
    local hit, total = 0, 0
    for _, w in ipairs(words(item.text)) do
        if #w > 2 then
            total = total + 1
            if q.words[w] then hit = hit + q.words[w] * (#w >= 6 and 1.5 or 1) end
        end
    end
    if total == 0 or hit == 0 then return 0 end
    return math.min(0.7, 0.7 * hit / math.sqrt(total * 4))
end

-- R3 pure: one item's grade -> score, parts
function A.RetrieveGrade(item, q)
    local rel, why = R.BACKGROUND, "background"
    local th = topicHit(item, q)
    if nameHit(item, q) then rel, why = 1.0, "named"
    elseif th > 0 then rel, why = th, "topic" end
    local lx = lexical(item, q)
    if lx > rel then rel, why = lx, "words" end
    if type(item.sim) == "number" and item.sim > rel then rel, why = math.min(1, item.sim), "meaning" end   -- R6, when vectors exist
    local auth = R.AUTH[item.authority or ""] or 0.5
    local half = R.HALF[item.authority or ""]
    local age = tonumber(item.age) or 0
    local fresh = (half and age > 0) and (0.5 ^ (age / half)) or 1
    local w = tonumber(item.w) or 10
    local imp = (w <= 1) and (0.5 + 0.5 * math.max(0, w)) or (0.5 + 0.5 * math.min(1, w / 20))
    return rel * auth * fresh * imp, { rel = rel, why = why, auth = auth, fresh = fresh, imp = imp }
end

-- pure: truth in the data - items about the same thing (same key) cannot both stand; the world's word beats a memory or an
-- account, a newer word beats an older one of the same standing. The loser is dropped, or kept marked when the clash is the point.
function A.RetrieveConflicts(items)
    local byKey = {}
    for _, it in ipairs(items) do
        if type(it.key) == "string" and it.key ~= "" then
            local cur = byKey[it.key]
            if not cur then byKey[it.key] = it
            else
                local a, b = WORLD[it.authority or ""] and 1 or 0, WORLD[cur.authority or ""] and 1 or 0
                local itWins = (a > b) or (a == b and (tonumber(it.age) or 0) < (tonumber(cur.age) or 0))
                local loser = itWins and cur or it
                if itWins then byKey[it.key] = it end
                loser.superseded = true
            end
        end
    end
    local n = 0
    for _, it in ipairs(items) do if it.superseded then n = n + 1 end end
    return n
end

-- R4 pure: fit the graded items into budget tokens. q = the query; opts = { ceiling, floors = true }.
-- -> { kept = {items in render order}, dropped = {{item, why}}, tokens, over = bool, mandatoryTokens }
function A.RetrieveFit(items, q, budget, opts)
    opts = opts or {}
    budget = math.max(0, tonumber(budget) or 0)
    local ceiling = math.floor(budget * (tonumber(opts.ceiling) or R.CEILING))
    local stop = math.floor(budget * R.STOP)
    A.RetrieveConflicts(items)
    local kept, dropped, used, perProv, keptSet = {}, {}, 0, {}, {}
    local function take(it)
        kept[#kept + 1] = it; keptSet[it] = true
        local t = A.RetrieveTokens(it)
        used = used + t
        perProv[it.provider or "?"] = (perProv[it.provider or "?"] or 0) + t
    end
    for _, it in ipairs(items) do
        it._score, it._parts = A.RetrieveGrade(it, q)
        it._tok = A.RetrieveTokens(it)
    end
    -- 1. the mandatory core, whatever it costs (the player is never cut off; an overflow is reported)
    for _, it in ipairs(items) do if it.mandatory and not (it.superseded and not it.keepSuperseded) then take(it) end end
    local mandatoryTokens = used
    -- 2. one floor item from each provider the turn makes relevant (named or on topic), best first
    if opts.floors ~= false then
        local best = {}
        for _, it in ipairs(items) do
            if not keptSet[it] and not it.superseded and (it._parts.why == "named" or it._parts.why == "topic") then
                local p = it.provider or "?"
                if not best[p] or it._score > best[p]._score then best[p] = it end
            end
        end
        local floors = {}
        for _, it in pairs(best) do floors[#floors + 1] = it end
        table.sort(floors, function(a, b) return a._score > b._score end)
        for _, it in ipairs(floors) do
            if used + it._tok <= stop then take(it) end
        end
    end
    -- 3. the rest by worth per token, a provider's ceiling respected, a new provider worth a little more
    local rest = {}
    for _, it in ipairs(items) do
        if not keptSet[it] then
            if it.superseded and not it.keepSuperseded then dropped[#dropped + 1] = { item = it, why = "superseded" }
            else rest[#rest + 1] = it end
        end
    end
    local function density(it)
        local d = it._score / math.max(1, it._tok)
        if not perProv[it.provider or "?"] then d = d * R.BONUS_NEW end
        return d
    end
    table.sort(rest, function(a, b) return density(a) > density(b) end)
    for _, it in ipairs(rest) do
        local p = it.provider or "?"
        if not opts.fill and it._parts.rel < R.MIN_REL then dropped[#dropped + 1] = { item = it, why = "unrelated" }
        elseif used + it._tok > stop then dropped[#dropped + 1] = { item = it, why = "budget" }
        elseif (perProv[p] or 0) + it._tok > ceiling and perProv[p] then dropped[#dropped + 1] = { item = it, why = "ceiling" }
        else take(it) end
    end
    -- render order: steady first (spec 3.5) - by the provider's order, then the item's own order
    table.sort(kept, function(a, b)
        local oa, ob = tonumber(a.order) or 50, tonumber(b.order) or 50
        if oa ~= ob then return oa < ob end
        return tostring(a.id) < tostring(b.id)
    end)
    return { kept = kept, dropped = dropped, tokens = used, over = mandatoryTokens > budget, mandatoryTokens = mandatoryTokens,
             budget = budget }
end

-- pure: the briefing record line (never silent about what was left out)
function A.RetrieveRecord(fit, q, total)
    local qs = {}
    for n in pairs(q.names or {}) do qs[#qs + 1] = n end
    for t in pairs(q.topics or {}) do qs[#qs + 1] = t end
    table.sort(qs)
    local top = {}
    local byScore = {}
    for _, it in ipairs(fit.kept) do byScore[#byScore + 1] = it end
    table.sort(byScore, function(a, b) return (a._score or 0) > (b._score or 0) end)
    for i = 1, math.min(4, #byScore) do top[#top + 1] = tostring(byScore[i].id) .. string.format(" %.2f", byScore[i]._score or 0) end
    local drop = {}
    for _, d in ipairs(fit.dropped) do drop[#drop + 1] = tostring(d.item.id) .. "(" .. d.why .. ")" end
    return "RETRIEVAL q=[" .. table.concat(qs, ", ") .. "] picked " .. #fit.kept .. " of " .. tostring(total or (#fit.kept + #fit.dropped))
        .. " items, " .. fit.tokens .. " of " .. fit.budget .. " tokens" .. (fit.over and " OVER (the mandatory core alone)" or "")
        .. "; top: " .. table.concat(top, ", ") .. ((#drop > 0) and ("; dropped: " .. table.concat(drop, ", ")) or "")
end

if DebugError then DebugError("[AICHAT][RETRIEVE] aic_retrieve.lua loaded") end
