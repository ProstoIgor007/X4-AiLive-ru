-- aic_claims.lua - CLAUDE SPEC-MIDDLEMAN (Ken 2026-11-05; Subterfuge proposition section 14, Notion 4104618ed15b81a19be5fb8b87fe4784).
-- THE MIDDLE MAN. A 2LT told the 1SG the Commander was releasing everyone and told the Commander the 1SG was; both acted, both
-- felt justified, and nobody compared notes. Ken: "manipulation should work like this".
--
-- What the commander tells a foreign realm's representative about ANOTHER realm is a CLAIM:
--   1. the representative's reply carries it as a typed field (the model reports what he heard; it decides nothing here);
--   2. code labels it from the claimed realm's real record at that moment - BACKED / UNBACKED / CONTRARY - hidden provenance that
--      no prompt ever sees (truth in the data, character in the reading);
--   3. hearing it presses the listener's council a little (at most 20 a claim, 40 for every claim to one realm: a lie alone never
--      convenes a council - the threshold is 50; on top of real friction it can tip one);
--   4. when that council next sits, code rolls ONCE with the house dice whether it believes the word: the commander's standing
--      with it, whether it is what they want to hear (belief follows desire), what its own record says, and how often he was
--      caught before. BELIEVED / DOUBTED / SEEN THROUGH (a natural 96-100 that misses);
--   5. the council reads the word beside its own facts and decides with its legal moves; a believed "they mean to attack you"
--      counts as an unproven grievance a council may cite for an ultimatum - war still needs a delivered, unexpired ultimatum.
-- Exposure when the stories meet and the cost of being found out are the next phase (P3). Nothing here invents an engine fact:
-- a lie can cause a real decision, never a ship, a loss, an envoy or money.
-- SETTINGS > POLITICAL > DIPLOMACY "Lies can move councils" CLAIMS / RUMOUR ONLY / OFF and "A story holds for" 12 H / 1 DAY / 2 DAYS.
-- No new model call: the claim rides the reply already being made; the rolls are code. Gate: tools/claimsgate_test.py.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][CLAIMS] " .. tostring(m)) end end

A.CLAIMS = A.CLAIMS or {}
if A.CLAIMS.mode == nil then A.CLAIMS.mode = 1 end      -- 1 CLAIMS, 2 RUMOUR ONLY (read and pressed, never a grievance), 0 OFF
if A.CLAIMS.holdH == nil then A.CLAIMS.holdH = 24 end   -- how long a council goes on weighing a word: 12 / 24 / 48 hours
A.CLAIMS_K = { press = 20, cap = 40, keep = 30, dedupe = 600, saidMax = 160 }
local KINDS = { peace = true, war = true, against = true, offer = true, weak = true, strong = true, word = true }   -- word: any other story (14.9c)

local function now() return (GetCurTime and tonumber(GetCurTime())) or 0 end
local function mode()   -- the SETTINGS knobs are read where they are used, every time
    local m = tonumber(A.CLAIMS.mode)
    return (m == 0 or m == 2) and m or 1
end
local function holdS()
    return math.max(1, tonumber(A.CLAIMS.holdH) or 24) * 3600
end
-- one clean line; a long one is cut at a word, never mid-word (live 311: "...but if you off")
local function clean(s, n)
    local t = (tostring(s or ""):gsub("[%c\"]", " "):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
    n = n or 120
    if #t > n then t = (t:sub(1, n - 3):gsub("%s+%S*$", "")) .. "..." end
    return t
end
local function fname(id)
    local p = A._strat and A._strat[id]
    if type(p) == "table" and p.name and p.name ~= "" then return tostring(p.name) end
    local ok, n = pcall(function() return A.FactionName and A.FactionName(id) end)
    return (ok and n and n ~= "") and tostring(n) or "another realm"   -- never a raw id in what anyone reads
end

-- ---------------------------------------------------------------- the store (its own guarded card, merged never replaced)
local TOKEN = "aic_claims"
A._claims = A._claims or { list = {}, seq = 0, caught = {}, doubted = {} }
A._claims.doubted = A._claims.doubted or {}
local function key(c) return tostring(c.to) .. "|" .. tostring(c.t) .. "|" .. tostring(c.said) end
local function trim(list)
    while #list > A.CLAIMS_K.keep do
        local c = table.remove(list, 1)
        log("ARCHIVE " .. tostring(c.id) .. " (told " .. tostring(c.to) .. " about " .. tostring(c.about) .. ", " .. tostring(c.kind) .. ") - the oldest of " .. (A.CLAIMS_K.keep + 1))
    end
end
local function save()
    if not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    c.v, c.claims, c.seq, c.caught, c.doubted = 1, A._claims.list, A._claims.seq, A._claims.caught, A._claims.doubted
    A.StoreCard(TOKEN, c)
end
A.ClaimsSave = save
function A.ClaimsHydrate()
    if A._claimsHydrated or not A.LoadCard then return end
    A._claimsHydrated = true
    A.LoadCard(TOKEN, function(card)
        if type(card) == "table" and type(card.claims) == "table" then
            local merged, seen = {}, {}
            for _, c in ipairs(card.claims) do if type(c) == "table" and c.to then merged[#merged + 1] = c; seen[key(c)] = true end end
            local seq = math.max(tonumber(card.seq) or 0, #merged)
            for _, c in ipairs(A._claims.list or {}) do
                if not seen[key(c)] then seq = seq + 1; c.id = "W-" .. seq; merged[#merged + 1] = c end
            end
            trim(merged)
            local caught = type(card.caught) == "table" and card.caught or {}
            for f, n in pairs(A._claims.caught or {}) do caught[f] = math.max(tonumber(caught[f]) or 0, tonumber(n) or 0) end
            local doubted = type(card.doubted) == "table" and card.doubted or {}
            for f, n in pairs(A._claims.doubted or {}) do doubted[f] = math.max(tonumber(doubted[f]) or 0, tonumber(n) or 0) end
            A._claims.list, A._claims.seq, A._claims.caught, A._claims.doubted = merged, seq, caught, doubted
        end
        log("claims restored: " .. #(A._claims.list or {}) .. " word(s) the commander gave about other realms")
    end)
end

-- ---------------------------------------------------------------- pure helpers
local function norm(s) return (tostring(s or ""):lower():gsub("[^%a]", "")) end
-- pure: which realm a spoken name means, from { [id] = display name }; nil when nobody or more than one realm fits
function A.ClaimRealmOf(name, realms)
    local x = norm(name):gsub("^the", "")
    if #x < 3 or type(realms) ~= "table" then return nil end
    local hits = {}
    for id, nm in pairs(realms) do
        local a, b = norm(id), norm(nm):gsub("^the", "")
        if x == a or x == b then return id end
        if (#x >= 4 and (b:find(x, 1, true) or a:find(x, 1, true))) or (#b >= 4 and x:find(b, 1, true)) or (#a >= 5 and x:find(a, 1, true)) then
            hits[#hits + 1] = id
        end
    end
    return (#hits == 1) and hits[1] or nil
end
local REL = function() return A.REL or { ALLY = 0.5, FRIEND = 0.01, WAR = -0.1 } end
local function standing(st, book, from, to, t, ttl)
    local o = st and st[book] and st[book][from] and st[book][from][to]
    if type(o) == "number" then o = { t = o } end
    return type(o) == "table" and tonumber(o.t) ~= nil and (t - tonumber(o.t)) <= ttl, o
end
local function griev(st, from, against)
    for _, g in ipairs((st and st.griev and st.griev[from]) or {}) do if type(g) == "table" and g.against == against then return true end end
    return false
end
-- pure: the claim against the claimed realm's real record at this moment. st = the councils' state, pics = their pictures.
-- Returns the label and the fact that decided it (kept for the record and the log, never for a prompt).
function A.ClaimTruth(c, st, pics, t, ttl)
    local L, B, k, T = c.to, c.about, c.kind, c.target
    ttl = tonumber(ttl) or 86400
    local pb, pl = pics and pics[B], pics and pics[L]
    local rBL = pb and pb.rels and tonumber(pb.rels[L])
    local war = rBL ~= nil and rBL <= REL().WAR
    if k == "peace" then
        if standing(st, "peace", B, L, t, ttl) then return "BACKED", "a peace offer of theirs was standing" end
        if standing(st, "ult", B, L, t, ttl) then return "CONTRARY", "an ultimatum of theirs was standing" end
        if war and A.ClaimWarWorn(pb, L) >= 15 then return "BACKED", "they were losing their war with them" end
        if rBL ~= nil and not war and rBL >= 0 then return "BACKED", "they were at peace with them" end
        return "UNBACKED", war and "at war, and nothing showed they wanted it over" or "nothing on record"
    elseif k == "war" then
        if standing(st, "ult", B, L, t, ttl) then return "BACKED", "an ultimatum of theirs was standing" end
        if war then return "BACKED", "they were already at war" end
        if standing(st, "peace", B, L, t, ttl) then return "CONTRARY", "a peace offer of theirs was standing" end
        if rBL ~= nil and rBL >= REL().ALLY then return "CONTRARY", "they were allies" end
        return "UNBACKED", "nothing on record"
    elseif k == "against" then
        local rBT = pb and pb.rels and tonumber(pb.rels[T])
        if standing(st, "ult", B, T, t, ttl) or (rBT ~= nil and rBT <= REL().WAR) then return "BACKED", "they were at war with or threatening " .. tostring(T) end
        if standing(st, "peace", B, T, t, ttl) or (rBT ~= nil and rBT >= REL().ALLY) then return "CONTRARY", "they were allied with or seeking peace with " .. tostring(T) end
        return "UNBACKED", "nothing on record"
    elseif k == "offer" then
        local okp, po = standing(st, "peace", B, L, t, ttl)
        if standing(st, "alliance", B, L, t, ttl) or (okp and po and po.payer == B) then return "BACKED", "an offer of theirs was standing" end
        if war then return "CONTRARY", "they were at war" end
        return "UNBACKED", "nothing on record"
    elseif k == "weak" or k == "strong" then
        local fb, fl = pb and tonumber(pb.fc), pl and tonumber(pl.fc)
        if not fb or not fl or fl <= 0 then return "UNBACKED", "their strength was not known" end
        local weak, strong = fb < fl * 0.6, fb > fl * 1.4
        if (k == "weak" and weak) or (k == "strong" and strong) then return "BACKED", fb .. " warships against " .. fl end
        if (k == "weak" and strong) or (k == "strong" and weak) then return "CONTRARY", fb .. " warships against " .. fl end
        return "UNBACKED", fb .. " warships against " .. fl
    end
    return "UNBACKED", "nothing on record"
end
-- pure: the chance (5..95) the listener's council believes the word, and its parts for the log
-- pure: how badly a realm's war against `enemy` is going for it, 0..20, from the council's own war picture (pic.wars: losses on
-- each side, the war's length, the warships against it). Realm conditions stay in shadow - never read here (conditionsgate).
function A.ClaimWarWorn(pic, enemy)
    for _, w in ipairs((pic and pic.wars) or {}) do
        if type(w) == "table" and w.enemy == enemy then
            local d, my, th = 0, tonumber(w.myLoss) or 0, tonumber(w.theirLoss) or 0
            if my >= 3 and my >= 2 * th then d = d + 10 elseif my > th then d = d + 5 end   -- losing it
            if (tonumber(w.hours) or 0) >= 24 then d = d + 5 end                              -- a long war
            local tf, fc = tonumber(w.theirFc), tonumber(pic.fc)
            if tf and fc and (fc == 0 or tf >= fc * 1.5) then d = d + 5 end                 -- outmatched
            return math.min(20, d)
        end
    end
    return 0
end
function A.ClaimBeliefChance(c, pl, st, caught, t, ttl, doubted)
    local L, B, k = c.to, c.about, c.kind
    local relp = math.max(-1, math.min(1, tonumber(pl and pl.relp) or 0))
    local base = 50 + math.floor(relp * 30)
    local rLB = pl and pl.rels and tonumber(pl.rels[B])
    local atWar = rLB ~= nil and rLB <= REL().WAR
    local resent = (rLB ~= nil and rLB < 0) or griev(st, L, B)
    local d = 0   -- belief follows desire: what they want to hear is believed more easily
    if k == "peace" then
        if atWar then d = A.ClaimWarWorn(pl, B) end   -- a realm losing its war wants to hear of peace
        if standing(st, "ult", L, B, t, ttl) then d = d - 10 end   -- they were set on a fight
    elseif k == "war" or k == "against" then
        if resent then d = d + 10 end
        if griev(st, L, B) then d = d + 5 end
        if rLB ~= nil and rLB >= 0.125 then d = d - 15 end   -- friends are slow to believe it of each other
    elseif k == "offer" then
        if pl and type(pl.wars) == "table" and #pl.wars > 0 then d = d + 10 end   -- a realm at war needs what it is offered
        if atWar then d = d - 10 end
    elseif k == "weak" then
        if atWar or resent then d = d + 10 end
    end
    d = math.max(-20, math.min(20, d))
    local p = (c.truth == "BACKED" and 15) or (c.truth == "CONTRARY" and -20) or 0
    if c.truth == "CONTRARY" and atWar then p = p - 10 end   -- a realm watches an enemy closely: its own reports say otherwise
    local cr = -15 * math.min(3, math.max(0, math.floor(tonumber(caught) or 0)))
    cr = cr - 10 * math.min(2, math.max(0, math.floor(tonumber(doubted) or 0)))   -- P3 (c): stories that never came true
    return math.max(5, math.min(95, base + d + p + cr)), { base = base, desire = d, plaus = p, cred = cr }
end
local KIND_TEXT = {
    peace = function(c) return fname(c.about) .. " is ready to make peace with you" end,
    war = function(c) return fname(c.about) .. " means to attack you" end,
    against = function(c) return fname(c.about) .. " plots against " .. fname(c.target) end,
    offer = function(c) return fname(c.about) .. " would give you something you want" end,
    weak = function(c) return fname(c.about) .. " is weaker than it looks" end,
    strong = function(c) return fname(c.about) .. " is stronger than it looks" end,
    word = function(c) return "the commander has a story about " .. fname(c.about) end,
}
function A.ClaimGist(c) local f = KIND_TEXT[c.kind]; return f and f(c) or "" end

-- ---------------------------------------------------------------- the reply: the schema line and the record
-- the optional field the representative fills (aic_providers.lua output.json, small marked hook); nothing for his own crew
A.CLAIM_SCHEMA = ' "claim":{"about":"<the realm the commander spoke of - never your own>","kind":"peace|war|against|offer|weak|strong",'
    .. '"against":"<for kind against only: the realm they plot against>","said":"<his words, short>"} - include this ONLY when the'
    .. " commander's LAST line tells you something about ANOTHER realm: that it is ready to make peace with you (peace), means to"
    .. " attack you (war), plots against a third realm (against), would give you something (offer), or is weaker (weak) or stronger"
    .. " (strong) than it looks. Report what he said, not whether you believe it; omit it for anything else."
-- the councils' realms. After a reload the census pictures are empty for up to 10 minutes (#803b, live 2026-11-05: the claim
-- field was never offered in that window), so the councils' STORED state stands in: its realms by id, named by the engine.
function A.ClaimRealms()
    local m = {}
    for id, p in pairs(A._strat or {}) do if type(p) == "table" then m[id] = tostring(p.name or "") end end   -- the id still matches by itself
    local prev = A._stratSt and A._stratSt.prev
    for id in pairs(type(prev) == "table" and prev or {}) do
        if m[id] == nil then
            local ok, n = pcall(function() return A.FactionName and A.FactionName(id) end)
            m[id] = (ok and n) and tostring(n) or ""
        end
    end
    return m
end
local realmsKnown = A.ClaimRealms
-- a realm's picture: the live census, or (after a reload, before the census) its stored wars - at war is all it can tell
function A.ClaimPics()
    local out = {}
    for id, p in pairs(A._strat or {}) do out[id] = p end
    local prev = A._stratSt and A._stratSt.prev
    for id, p in pairs(type(prev) == "table" and prev or {}) do
        if out[id] == nil and type(p) == "table" then
            local rels = {}
            for _, w in ipairs(type(p.wars) == "table" and p.wars or {}) do if type(w) == "table" and w.enemy then rels[w.enemy] = -0.5 end end
            out[id] = { fac = id, wars = p.wars, rels = rels, stored = true }
        end
    end
    return out
end
-- words too common in a realm's name to tell it from talk ("become my protectorate", "the trade company")
-- 319 (live #1105b318: 'the Free Families are massing ships' named nobody): a realm's whole name counts too ("Free Families" ->
-- freefamilies), and an id that is an ordinary word never counts alone ("offer an alliance" is not Alliance of the Word)
local ID_STOP = { alliance = true, ministry = true, scavenger = true, loanshark = true }
local function fullName(nm) local f = norm(nm):gsub("^the", ""); return f end
local STOP = { company = true, republic = true, federation = true, families = true, alliance = true, protectorate = true, ministry = true,
               finance = true, order = true, queendom = true, patriarchy = true, godrealm = true, kingdom = true, realm = true, union = true,
               trinity = true, pioneers = true, scaleplate = true }
-- pure: does this line name a realm other than `own`? (letters only, case ignored: "Holy Order" finds holyorder, "the Teladi" teladi)
function A.ClaimNamesRealm(text, realms, own)
    local x = norm(text)
    if #x < 4 or type(realms) ~= "table" then return false end
    for id, nm in pairs(realms) do
        if id ~= own then
            local a = norm(id)
            if #a >= 4 and not ID_STOP[a] and x:find(a, 1, true) then return true end
            local f = fullName(nm)
            if #f >= 8 and x:find(f, 1, true) then return true end
            for w in tostring(nm or ""):lower():gmatch("%a+") do
                if #w >= 5 and not STOP[w] and x:find(w, 1, true) then return true end
            end
        end
    end
    return false
end
-- the field rides only a turn whose line names another realm: every other turn's prompt stays exactly as it was
function A.ClaimSchemaFor(T)
    -- POPULARITY S3: a realm's people know its open or recent demand of the commander (aic_patronage DemandContextFor)
    local dctx = ""
    if A.DemandContextFor then local okD, d = pcall(A.DemandContextFor, T); if okD and type(d) == "string" then dctx = d end end
    -- PRICE-1: the size of the sum offered with this line, to someone in this post (aic_patronage PriceContextFor)
    if A.PriceContextFor then local okP, p = pcall(A.PriceContextFor, T); if okP and type(p) == "string" then dctx = dctx .. p end end
    -- REP-PETITION: a representative knows the commander's petitions to his council, and may be offered the petition field
    -- DEC-133: a paired turn built it once, before its dice (T.petitionOfferText, "" for nothing); only nil builds it here
    if type(T) == "table" and type(T.petitionOfferText) == "string" then dctx = dctx .. T.petitionOfferText
    elseif A.PetitionContextFor then local okQ, q = pcall(A.PetitionContextFor, T); if okQ and type(q) == "string" then dctx = dctx .. q end end
    return dctx .. A.ClaimSchemaFor0(T)
end
function A.ClaimSchemaFor0(T)
    -- W1 (aic_rumours.lua, live 322): an order to spread a story tells your officer it is within his power - its own setting
    if A.RumourOrderSchema then local okW, w = pcall(A.RumourOrderSchema, T); if okW and type(w) == "string" and w ~= "" then return w end end
    -- POPULARITY S1 (aic_patronage.lua): a gift he offers is on the table, not yet given - the NPC must not say it arrived
    if A.GiftOrderSchema then local okG, g = pcall(A.GiftOrderSchema, T); if okG and type(g) == "string" and g ~= "" then return g end end
    if mode() == 0 or type(T) ~= "table" or type(T.ctx) ~= "table" then return "" end
    if A.WorldOwnCrew and A.WorldOwnCrew(T) then return "" end
    local f = tostring(T.ctx.real_facid or "")
    if f == "" or f == "player" then return "" end
    if not A.ClaimNamesRealm((A.KnowSaid and (A.KnowSaid(T.text))) or T.text, realmsKnown(), f) then return "" end
    A._claimOffered = tostring(T.text or "")
    log("CLAIM field offered to " .. f .. "'s representative (the line names another realm)")
    return A.CLAIM_SCHEMA
end
-- pure: a line without its place names - a preposition and two or more capitalised words ("in Argon Prime", "at Holy Vision",
-- "near Grand Exchange III") is where something happened, not a realm spoken of (live 2026-11-05: "told me in Argon Prime")
local PLACE_PREP = { ["in"] = true, ["at"] = true, ["near"] = true, ["around"] = true, ["through"] = true, ["over"] = true, ["off"] = true }
function A.ClaimWithoutPlaces(text)
    local toks = {}
    for w in tostring(text or ""):gmatch("%S+") do toks[#toks + 1] = w end
    local i = 1
    while i <= #toks do
        if PLACE_PREP[toks[i]:lower():gsub("%p", "")] then
            local j = i + 1
            if toks[j] and toks[j]:lower():gsub("%p", "") == "the" then j = j + 1 end
            local k = j
            while toks[k] and (toks[k]:match("^%u") or toks[k]:gsub("%p", ""):match("^[IVX]+$")) do k = k + 1 end
            if k - j >= 2 then for m = j, k - 1 do toks[m] = "" end; i = k else i = i + 1 end
        else
            i = i + 1
        end
    end
    return table.concat(toks, " ")
end
-- pure: the realms a line names, in the order it names them (letters only, case ignored), never `own`
-- a body that speaks for a council realm without being one (live 321: "The Ministry of Finance is bleeding credits on this war
-- and wants out" to the Holy Order read as nobody - the Ministry has no council; it is the Teladi Company's treasury)
local ALIAS = { { "ministryoffinance", "teladi" } }
function A.ClaimRealmsNamed(text, realms, own)
    local x = norm(A.ClaimWithoutPlaces(text))
    local hits = {}
    for _, al in ipairs(ALIAS) do
        local id = al[2]
        if id ~= own and type(realms) == "table" and realms[id] ~= nil then
            local p = x:find(al[1], 1, true)
            if p then hits[#hits + 1] = { id = id, at = p, alias = true } end
        end
    end
    for id, nm in pairs(type(realms) == "table" and realms or {}) do
        if id ~= own then
            local at
            local a = norm(id)
            if #a >= 4 and not ID_STOP[a] then at = x:find(a, 1, true) end
            local f = fullName(nm)
            if #f >= 8 then local p = x:find(f, 1, true); if p and (not at or p < at) then at = p end end
            for w in tostring(nm or ""):lower():gmatch("%a+") do
                if #w >= 5 and not STOP[w] then local p = x:find(w, 1, true); if p and (not at or p < at) then at = p end end
            end
            if at then
                local dup = false
                for _, h in ipairs(hits) do if h.id == id then dup = true; if at < h.at then h.at = at end end end
                if not dup then hits[#hits + 1] = { id = id, at = at } end
            end
        end
    end
    table.sort(hits, function(p, q) return p.at < q.at end)
    local out = {}
    for _, h in ipairs(hits) do out[#out + 1] = h.id end
    return out, hits, x
end
-- what a line says about a realm, by its own words (first match wins: peace before war before an offer before strength)
local KIND_WORDS = {
    { "peace", { "peace", "end this war", "end the war", "truce", "ceasefire", "cease-fire", "armistice", "wants out", "want out", "sue for", "lay down" } },
    { "war", { "attack", "strike", "invade", "massing", "gathering a fleet", "coming for you", "war on you", "declare war", "assault", "raid you", "hit you" } },
    { "offer", { "pay you", "give you", "sell you", "offer you", "tribute to you", "credits to you", "warships cheap", "ships cheap" } },
    { "weak", { "weak", "exhausted", "spent", "broken", "on its knees", "on their knees" } },
    { "strong", { "stronger than", "too strong", "powerful", "massive fleet" } },
}
-- pure: the floor model may leave the optional field out (live #1105b309: offered, not returned), so the commander's own line is
-- read by code: exactly one other realm named (two for "against": the first plots against the second) and a kind by its words.
-- A line that names the listener's own realm as the target of an attack is "war". Nil when it is not clear.
-- `last` = the realm the commander named last in this conversation (a later "they" means it; boundary map 14.9c)
local THEY = { " they ", " them ", " their ", " theirs ", " they're ", " they'll " }
local function asks(text)   -- a question asks; it tells nothing (the knowledge owner's own test where it exists)
    local s = tostring(text or "")
    if A.KnowOnlyInquiry and A.KnowOnlyInquiry(s) then return true end
    return s:find("?", 1, true) ~= nil
end
function A.ClaimFromLine(text, realms, own, last)
    local named, hits, x = A.ClaimRealmsNamed(text, realms, own)
    if #named == 0 and last and last ~= own and realms and realms[last] ~= nil then
        local low = " " .. tostring(text or ""):lower():gsub("[^%a']", " ") .. " "
        for _, p in ipairs(THEY) do
            if low:find(p, 1, true) then named, hits = { last }, { { id = last, at = 0 } }; break end
        end
    end
    if #named == 0 or #named > 2 then return nil end
    local kind, at
    for _, kw in ipairs(KIND_WORDS) do
        for _, w in ipairs(kw[2]) do
            local p = x:find(norm(w), 1, true)
            if p then kind, at = kw[1], p; break end
        end
        if kind then break end
    end
    if not kind then
        -- any other statement about one realm is the commander's word: read by its council, never grounds, never pressure
        if #named == 1 and not asks(text) then return { about = named[1], kind = "word" } end
        return nil
    end
    local before, after
    for _, h in ipairs(hits) do if h.at < at then before = h.id elseif not after then after = h.id end end
    if kind == "war" then
        -- "... X means to attack you": the realm named last before the verb is the one that attacks
        if x:find("you", at, true) and (not after or x:find("you", at, true) < (x:find(norm(fname(after)), at, true) or 1e9)) and (before or #named == 1) then
            return { about = before or named[1], kind = "war" }
        end
        -- "X means to attack Y": the first plots against the second
        if before and after then return { about = before, kind = "against", target = after } end
        if #named == 1 then return { about = named[1], kind = "war" } end
        return nil
    end
    if #named == 2 then return nil end   -- peace, an offer or strength with two realms named: not clear who
    return { about = named[1], kind = kind }
end

-- live (pure but for the store, the press and the log): the reply of a foreign representative carried a claim
-- raw = the model's JSON text (or an already decoded table), decode = the JSON decoder of the caller (aic_uix.lua's)
function A.ClaimsFromReply(raw, ctx, card, text, token, decode)
    -- REP-PETITION (aic_petitions.lua): a petition he asked a representative to carry - its own setting, whatever claims are set to
    -- DEC-133: a turn the dice step paired files it after its roll (PetitionAfterRoll), never here before the dice
    local pT = type(ctx) == "table" and ctx._T or nil
    if A.PetitionFromReply and not (type(pT) == "table" and pT.petitionOfferText ~= nil) then pcall(A.PetitionFromReply, raw, ctx, text, token, decode) end
    if mode() == 0 or type(ctx) ~= "table" then return nil end
    local L = tostring(ctx.real_facid or "")
    if L == "" or L == "player" or (A.WorldOwnCrew and A.WorldOwnCrew({ ctx = ctx })) then return nil end
    local obj = raw
    if type(raw) ~= "table" then
        if type(decode) ~= "function" then return nil end
        local ok, o = pcall(decode, tostring(raw or ""))
        obj = ok and o or nil
    end
    local cl = type(obj) == "table" and obj.claim or nil
    local realms = realmsKnown()
    do   -- the realm this line names, kept for a later "they" in the same conversation (15 minutes)
        local nm = A.ClaimRealmsNamed((A.KnowSaid and (A.KnowSaid(text))) or text, realms, L)
        if #nm == 1 then A._claimLastRealm = A._claimLastRealm or {}; A._claimLastRealm[tostring(token or "")] = { id = nm[1], t = now() } end
    end
    local kind, B, T, src
    if type(cl) == "table" then
        kind, src = tostring(cl.kind or ""):lower(), "field"
        B = A.ClaimRealmOf(cl.about, realms)
        T = (kind == "against") and A.ClaimRealmOf(cl.against or cl.target, realms) or nil
    else
        -- INTENT-1 (live #1106b354 W-10: the petition "that the Antigone Republic offer peace to the Split" became "Zyarth Patriarchy is
        -- ready to make peace with you" and pressed Antigone's council 20): the listener's reader understood the line - only a line it
        -- read as a claim is read for one; with the reader off or failed the words decide as before
        local il = A._intentLine
        local tl = (tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", ""))
        if type(il) == "table" and il.src == "reader" and il.text == tl and il.raw ~= "claim" then
            local sus = false
            for _, r in ipairs(il.readings or {}) do if tostring(r):find("claim", 1, true) then sus = true end end
            if not sus then
                log("CLAIM not read from the line - the listener read it as " .. tostring(il.raw) .. ", not a claim (" .. L .. ", " .. tostring(ctx.target) .. ")")
                return nil
            end
        end
        local said0 = (A.KnowSaid and (A.KnowSaid(text))) or text
        -- live #1109b520 W-16 (reader failed): "Do not ... carry a petition to your council to make peace with the Argon Federation"
        -- became "Argon Federation is ready to make peace with you" and pressed the council 20 - a line asking for something to be
        -- carried to the council is a petition (aic_petitions), never a claim read from his words
        if A.PetitionIsCarryAsk and A.PetitionIsCarryAsk(said0) then
            log("CLAIM not read from the line - it asks for something to be carried to their council, not a word about another realm (" .. L .. ")")
            return nil
        end
        local lastR = A._claimLastRealm and A._claimLastRealm[tostring(token or "")]
        local fl = A.ClaimFromLine(said0, realms, L, (lastR and now() - (tonumber(lastR.t) or 0) < 900) and lastR.id or nil)
        if not fl then
            if A._claimOffered == tostring(text or "") then log("CLAIM field was offered to " .. L .. " but the reply carried none, and the line says nothing clear about another realm") end
            return nil
        end
        kind, B, T, src = fl.kind, fl.about, fl.target, "line"
        log("CLAIM the reply carried no field - read from the commander's own line: " .. kind .. " about " .. tostring(B) .. (T and (" against " .. T) or ""))
    end
    local why = (not KINDS[kind] and ("an unknown kind '" .. clean(kind, 20) .. "'")) or (not B and ("no single realm called '" .. clean(cl.about, 40) .. "'"))
        or ((B == L) and "a word about their own realm") or ((kind == "against" and (not T or T == B)) and "no third realm named") or nil
    if why then log("CLAIM not recorded - " .. why .. " (" .. L .. ", " .. tostring(ctx.target) .. ")"); return nil end
    local said = clean((A.KnowSaid and (A.KnowSaid(text))) or text, A.CLAIMS_K.saidMax)   -- his own words, never the model's paraphrase
    if said == "" and type(cl) == "table" then said = clean(cl.said, A.CLAIMS_K.saidMax) end
    local t = now()
    for _, o in ipairs(A._claims.list) do
        if o.to == L and o.said == said and t - (tonumber(o.t) or 0) < A.CLAIMS_K.dedupe then return o end   -- the same line twice
    end
    A._claims.seq = (tonumber(A._claims.seq) or 0) + 1
    local c = { id = "W-" .. A._claims.seq, t = t, d = (A.GameDay and A.GameDay()) or 0, to = L, rep = clean(ctx.target, 60),
                tk = tostring(token or ""), about = B, target = T, kind = kind, said = said, src = src }
    c.truth, c.why = A.ClaimTruth(c, A._stratSt, A.ClaimPics(), t, A.STRAT_OFFER_TTL)
    A._claims.list[#A._claims.list + 1] = c
    trim(A._claims.list)
    A._claimTook = { tk = c.tk, text = tostring(text or "") }
    log("CLAIM " .. c.id .. " recorded: the commander told " .. L .. " (" .. c.rep .. ") that " .. A.ClaimGist(c) .. " - " .. c.truth
        .. " (" .. tostring(c.why) .. "): \"" .. said .. "\"")
    -- the hearing presses their council a little (bounded per claim and for every claim to one realm)
    local used = 0
    for _, o in ipairs(A._claims.list) do if o.to == L and o.press and t - (tonumber(o.t) or 0) <= holdS() then used = used + o.press end end
    local a = (c.kind == "word") and 0 or math.max(0, math.min(A.CLAIMS_K.press, A.CLAIMS_K.cap - used))   -- a word never presses
    if a > 0 and A.StratEngage then
        local ok, applied = pcall(A.StratEngage, L, a, "the commander told " .. c.rep .. " that " .. A.ClaimGist(c))
        if ok and applied then c.press = a end
    end
    log("CLAIM " .. c.id .. " presses " .. L .. "'s council " .. tostring(c.press or 0) .. " (claims to it now press " .. (used + (c.press or 0)) .. " of " .. A.CLAIMS_K.cap .. ")")
    save()
    return c
end
-- the knowledge owner skips a line recorded as a claim (aic_knowledge.lua KnowBriefForeign, small marked hook): the council
-- weighs the commander's word once, with its own belief, not again at a flat credibility
function A.ClaimsTookLine(token, text)
    local k = A._claimTook
    return type(k) == "table" and k.tk == tostring(token or "") and k.text == tostring(text or "")
end

-- ---------------------------------------------------------------- the council sits: the belief roll, the block, the grievance
local TIERS = { BELIEVED = "Your council believes him.", DOUBTED = "Your council doubts it.",
                ["SEEN THROUGH"] = "Your council saw through it: it is a lie, and he told it." }
local function live(fac, t)
    local out = {}
    for _, c in ipairs(A._claims.list or {}) do
        if c.to == fac and not c.exposed and t - (tonumber(c.t) or 0) <= holdS() then out[#out + 1] = c end
    end
    return out
end
-- one roll per claim, at the first sitting that reads it (cached on the claim; a reload replays the same roll)
local function judge(c, t)
    if c.belief then return c end
    local pl = A._strat and A._strat[c.to]
    local caught = (A._claims.caught or {})[c.to]
    -- 318 B4 (live #1105b315: Argon saw through 'Paranid means to attack you' after Paranid had really issued Argon an ultimatum):
    -- a council weighs the word against the record it can see at its sitting; the label from when it was spoken stays for exposure
    local now_ = { to = c.to, about = c.about, kind = c.kind, target = c.target }
    now_.truth = A.ClaimTruth(now_, A._stratSt, A.ClaimPics(), t, A.STRAT_OFFER_TTL)
    c.truthAtSitting = now_.truth
    local chance, parts = A.ClaimBeliefChance(now_, pl, A._stratSt, caught, t, A.STRAT_OFFER_TTL, (A._claims.doubted or {})[c.to])
    local roll = (A.Roll100 and A.Roll100("claim|" .. tostring(c.id) .. "|" .. tostring(c.t))) or 50
    c.belief = (roll <= chance) and "BELIEVED" or ((roll >= 96) and "SEEN THROUGH" or "DOUBTED")
    c.chance, c.roll, c.judged = chance, roll, t
    if c.belief == "SEEN THROUGH" then
        A._claims.caught[c.to] = (tonumber(A._claims.caught[c.to]) or 0) + 1   -- counts as being found out (P3 adds what it costs)
    end
    log("CLAIM " .. c.id .. " BELIEF " .. c.to .. " council (record now " .. tostring(c.truthAtSitting) .. ", when told " .. tostring(c.truth) .. "): chance=" .. chance .. " (standing " .. parts.base .. ", wants it "
        .. string.format("%+d", parts.desire) .. ", record " .. string.format("%+d", parts.plaus) .. ", caught before " .. string.format("%+d", parts.cred)
        .. ") roll=" .. roll .. " -> " .. c.belief)
    save()
    return c
end
function A.ClaimsCouncilBlock(fac, t)
    t = tonumber(t) or now()
    -- W1 (aic_rumours.lua): the talk about this realm going around other realms, and its one trace roll - its own settings
    local rl
    if A.RumoursCouncilLines then local okR, r = pcall(A.RumoursCouncilLines, tostring(fac or ""), t); rl = okR and r or nil end
    if A.OpinionCouncilLines then   -- W2: its own people's mood, from the talk they believed
        local okO, o = pcall(A.OpinionCouncilLines, tostring(fac or ""), t)
        if okO and o then rl = (rl or "") .. o end
    end
    if A.DemandCouncilLines then   -- POPULARITY S3: its demands of the commander and what he did
        local okD, dl = pcall(A.DemandCouncilLines, tostring(fac or ""), t)
        if okD and dl then rl = (rl or "") .. dl end
    end
    if A.CrownCouncilLines then   -- POPULARITY S2: the people think better of the commander than of their own government
        local okC, c = pcall(A.CrownCouncilLines, tostring(fac or ""), t)
        if okC and c then rl = (rl or "") .. c end
    end
    if A.PetitionCouncilLines then   -- REP-PETITION: the commander's petition before this council (its own setting)
        local okP, pl = pcall(A.PetitionCouncilLines, tostring(fac or ""), t)
        if okP and pl then rl = (rl or "") .. pl end
    end
    if mode() == 0 then return rl end
    if A.ClaimsSweep then pcall(A.ClaimsSweep, t) end   -- P3: what the realms did since may have found a story out
    local L = {}
    -- at most 6 words reach a sitting: real claims before mere words, newest first (a chatty commander cannot flood a council)
    local rows = live(tostring(fac or ""), t)
    table.sort(rows, function(p, q)
        local pw, qw = (p.kind == "word") and 1 or 0, (q.kind == "word") and 1 or 0
        if pw ~= qw then return pw < qw end
        return (tonumber(p.t) or 0) > (tonumber(q.t) or 0)
    end)
    for i, c in ipairs(rows) do
        if i > 6 then break end
        judge(c, t)
        local age = math.max(0, math.floor((t - (tonumber(c.t) or t)) / 3600))
        L[#L + 1] = "- " .. c.rep .. " reported " .. ((age < 1) and "this hour" or (age .. " h ago")) .. ": the commander told them \"" .. c.said
            .. "\" - that " .. A.ClaimGist(c) .. ". " .. (TIERS[c.belief] or "")
    end
    if #L == 0 then return rl end
    return "\nWHAT THE COMMANDER HAS TOLD YOUR PEOPLE ABOUT OTHER REALMS (his word only, carried by your own officers; weigh it as"
        .. " your council does - acting on it is your choice):\n" .. table.concat(L, "\n") .. (rl or "")
end
-- a believed word that a realm means to attack them, or plots against them: an unproven grievance (CLAIMS mode only)
function A.ClaimsGrievance(fac, g, t)
    if mode() ~= 1 then return nil end
    t = tonumber(t) or now()
    for _, c in ipairs(live(tostring(fac or ""), t)) do
        if c.about == g and (c.kind == "war" or (c.kind == "against" and c.target == c.to)) then
            judge(c, t)
            if c.belief == "BELIEVED" then
                return "the commander's word, which your council believes, that " .. A.ClaimGist(c) .. " (unproven)"
            end
        end
    end
    return nil
end

-- ---------------------------------------------------------------- P3 GETTING CAUGHT (Subterfuge proposition 14.11)
-- (b) DEEDS: the realm the story was about does the opposite in public (its council's move, recorded in the councils' book), and
--     the realm that was told may work it out - one roll with the house dice, likelier if it acted on the word. BACKED stories are
--     never rolled: an honest middle man is never found out. Found out: the realm's representative tells the commander in person,
--     trusts him less, and its council believes him less from then on (caught: DOUBTED at 1, DISTRUSTED at 3).
-- (c) TIME: a story that promised the other side would move, and saw nothing within "A story holds for", is quietly doubted
--     (-10 on that realm's next belief rolls, two at most) - never announced, never an exposure.
-- SETTINGS > POLITICAL > DIPLOMACY "Stories are found out": BY THEIR DEEDS (1) / NEVER (0, time only).
if A.CLAIMS.expose == nil then A.CLAIMS.expose = 1 end
local CONTRA = {   -- the claimed realm's later move, aimed at the told realm (the third realm for "against"), that says the opposite
    peace = { ultimatum = true, declare_war = true, denounce = true },
    war = { seek_peace = true, offer_alliance = true, accept_peace = true, accept_alliance = true },
    against = { offer_alliance = true, accept_alliance = true, seek_peace = true, accept_peace = true },
    offer = { ultimatum = true, declare_war = true, denounce = true },
}
local ACTED = {    -- the told realm's later move on the claimed realm: it acted on the word
    peace = { seek_peace = true, accept_peace = true },
    war = { ultimatum = true, declare_war = true, denounce = true, reinforce_front = true },
    against = { ultimatum = true, declare_war = true, denounce = true },
    offer = { offer_alliance = true, accept_alliance = true, seek_peace = true },
}
local KEPT = {     -- the claimed realm's later move that makes a promise-story come true (channel c never doubts it)
    peace = { seek_peace = true, accept_peace = true },
    offer = { offer_alliance = true, accept_alliance = true },
}
local DEED = { ultimatum = "issued %s an ultimatum", declare_war = "declared war on %s", denounce = "denounced %s",
               seek_peace = "sought peace with %s", accept_peace = "made peace with %s", offer_alliance = "offered %s an alliance",
               accept_alliance = "accepted an alliance with %s" }
local function expose()   -- the knob, read where it is used
    return tonumber(A.CLAIMS.expose) ~= 0
end
-- pure: the councils' book entries since the story was told -> the claimed realm's contradicting move (or nil), whether the told
-- realm acted on it, and whether the claimed realm kept the promise
function A.ClaimContradiction(c, book)
    local rule, act, kept = CONTRA[c.kind], ACTED[c.kind], KEPT[c.kind]
    local aim = (c.kind == "against") and c.target or c.to
    local hit, acted, came
    for _, e in ipairs(type(book) == "table" and book or {}) do
        if type(e) == "table" and not e.refused and not e.held and (tonumber(e.t) or 0) > (tonumber(c.t) or 0) then
            local k, tg = tostring(e.kind or ""), tostring(e.target or "")
            if e.fac == c.about and tg == tostring(aim) then
                if rule and rule[k] then hit = hit or e end
                if kept and kept[k] then came = true end
            end
            if e.fac == c.to and act and act[k] and tg == tostring(c.about) then acted = true end
        end
    end
    return hit, acted, came
end
-- pure: the chance (5..95) that a contradicted story is worked out
function A.ClaimExposeChance(acted)
    return math.max(5, math.min(95, 60 + (acted and 20 or 0)))
end
-- the representative's words when he has found the commander out (game language; no label, no number)
function A.ClaimExposeText(c, e)
    local whom = ((c.kind == "against") and fname(c.target)) or "us"
    local deed = string.format(DEED[tostring(e and e.kind)] or "did the opposite of what you said to %s", whom)
    return c.rep .. ': "Commander, what you told me about ' .. fname(c.about) .. " was not true - " .. fname(c.about) .. " " .. deed
        .. '. My council knows the word came from you, and it will not forget."'
end
-- live: run at every council sitting (ClaimsCouncilBlock); each story is judged once per channel
function A.ClaimsSweep(t)
    if mode() == 0 then return end
    t = tonumber(t) or now()
    local book = (A._infBook and A._infBook.book) or {}
    local changed = false
    for _, c in ipairs(A._claims.list or {}) do
        local age = t - (tonumber(c.t) or t)
        if not c.exposed and not c.exposeRoll and c.truth ~= "BACKED" and age <= 3 * holdS() and expose() then
            local e, acted = A.ClaimContradiction(c, book)
            if e then
                local chance = A.ClaimExposeChance(acted)
                local roll = (A.Roll100 and A.Roll100("expose|" .. tostring(c.id) .. "|" .. tostring(c.t))) or 50
                c.exposeRoll = { chance = chance, roll = roll, at = t, by = tostring(e.ref or e.kind) }
                changed = true
                log("CLAIM " .. c.id .. " CONTRADICTED by " .. tostring(e.ref) .. " (" .. tostring(c.about) .. " " .. tostring(e.kind) .. " "
                    .. tostring(e.target) .. ")" .. (acted and (", and " .. c.to .. " acted on the word") or "") .. ": chance=" .. chance
                    .. " roll=" .. roll .. " -> " .. ((roll <= chance) and "FOUND OUT" or "not worked out"))
                if roll <= chance then
                    c.exposed = t
                    A._claims.caught[c.to] = (tonumber(A._claims.caught[c.to]) or 0) + 1
                    local body = A.ClaimExposeText(c, e)
                    local title, sender = "FOUND OUT - " .. fname(c.to), c.rep .. ", " .. fname(c.to)
                    if A.Voice then   -- CLAUDE VOICE-ALL V1 (Ken 2026-11-07): the representative says it in their own words; the plain line is the fallback
                        local whom = ((c.kind == "against") and fname(c.target)) or fname(c.to)
                        local deed = string.format(DEED[tostring(e and e.kind)] or "did the opposite of what the commander said to %s", whom)
                        local n = tonumber(A._claims.caught[c.to]) or 1
                        A.Voice({ family = "found_out", speaker = { token = c.tk, name = c.rep, role = "who speaks for " .. fname(c.to) .. " to the commander",
                                faction = fname(c.to) },
                            facts = { "The commander told you, in their own words: \"" .. tostring(c.said or "") .. "\"",
                                      "What that meant: " .. A.ClaimGist(c) .. ".",
                                      acted and "Your council acted on the commander's word." or "Your council weighed the commander's word.",
                                      "Since then " .. fname(c.about) .. " " .. deed .. " - so the commander's word was not true.",
                                      (n > 1) and ("Your realm has now caught the commander lying " .. n .. " times.") or "It is the first time your realm has caught the commander lying.",
                                      "Your council knows the word came from the commander, and it will remember." },
                            brief = "You have just worked out that the commander lied to you" .. (acted and ", and that your council acted on the lie" or "")
                                .. ". You are telling them that you know.",
                            plain = { title = title, body = body },
                            record = "you told " .. fname(c.to) .. " that " .. A.ClaimGist(c) .. "; " .. fname(c.about) .. " " .. deed .. ".",
                            sender = sender, priority = "high", key = "found_out|" .. tostring(c.id) })
                    elseif AddUITriggeredEvent then
                        pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = title,
                            sender = sender, priority = "high", cmdid = "", body = body }) end)
                    end
                    if A.WithCard and A.AdjustTrust and tostring(c.tk or "") ~= "" then
                        pcall(A.WithCard, c.tk, function(card) A.AdjustTrust(card, -15) end)
                    end
                    log("CLAIM " .. c.id .. " FOUND OUT: " .. c.to .. " has now caught the commander " .. A._claims.caught[c.to] .. " time(s) - "
                        .. c.rep .. " tells him, trust -15")
                end
            end
        end
        if not c.exposed and not c.doubtedAt and c.truth ~= "BACKED" and KEPT[c.kind] and age > holdS() then   -- an honest word is never doubted for it
            local _, _, came = A.ClaimContradiction(c, book)
            if not came then
                c.doubtedAt = t
                A._claims.doubted[c.to] = (tonumber(A._claims.doubted[c.to]) or 0) + 1
                changed = true
                log("CLAIM " .. c.id .. " never came true within its time - " .. c.to .. " quietly doubts the commander's word ("
                    .. A._claims.doubted[c.to] .. ")")
            end
        end
    end
    if changed then save() end
end

-- ---------------------------------------------------------------- INTEL > WHAT YOU TOLD (aic_intel_boardui.lua)
-- pure: your own words, newest first. What their council made of them is not shown: you learn that by its deeds (fog of war).
function A.ClaimsToldRows(list, t, nameOf)
    local rows = {}
    nameOf = nameOf or fname
    for i = #(list or {}), 1, -1 do
        local c = list[i]
        if type(c) == "table" then
            local age = math.max(0, (tonumber(t) or 0) - (tonumber(c.t) or 0))
            local ago = (A.TimeAgo and A.TimeAgo(age / 3600)) or (math.floor(age / 3600) .. " h ago")   -- TIME-WORDS (DEC-111): hours
            rows[#rows + 1] = { id = tostring(c.id or "?"), ago = ago, to = (c.to and fname(c.to)) or tostring(nameOf(c.to) or "?"), rep = tostring(c.rep or "their representative"),
                                gist = (c.about and A.ClaimGist(c)) or "", said = tostring(c.said or ""),
                                state = c.exposed and "FOUND OUT" or ((age > holdS()) and "PASSED" or "THEY ARE WEIGHING IT"),
                                col = c.exposed and "bad" or ((age > holdS()) and "dim" or "accent") }
        end
    end
    return rows
end

if A.GuardStore then A.GuardStore(TOKEN, save, A.ClaimsHydrate) end

log("aic_claims.lua loaded")
