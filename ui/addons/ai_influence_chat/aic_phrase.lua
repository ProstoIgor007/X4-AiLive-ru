-- aic_phrase.lua - #886 ONE READING OF THE COMMANDER'S LINE (Ken 2026-10-27, own officer Ho t'Plt).
-- Live: "It is hereby my honour to field promote you to Captain" and "I am field promoting you to the required rank" were
-- WITHHELD - the field-promotion test knew only the noun "field promotion", and the rank parser took the greeting
-- ("Good day commander") as the target, so the officer was never told. Then "State the criteria required to acquire the
-- decorations you need for a promotion" was rolled as THREATEN (55% vs 92, CATASTROPHIC): the model declared it from an
-- earlier turn and nothing grounded a declared intent in the CURRENT line.
-- One normal form, one promotion read and one attempt read, used by the prompt, the rank gate, the dice and the receipt
-- alike. Pure functions; the only state is the decision PromoTurn leaves on ctx for this turn.
-- Laws: #675 (a plain promotion of a record that lacks is WITHHELD and he says what is missing), #688 (the commander's
-- FIELD PROMOTION makes him ACTING until his record meets it), #885 (conferring rank is never a persuasion roll), DICE
-- (never exempt a request TYPE: a real attempt rolls even inside an order or a promotion; the evidence comes from THIS
-- line), LLM-decides (code reads, holds or re-asks; it never decides for him). Floor model: GPT-OSS-120B.
-- Its own file: aic_uix.lua is past the editor limit (new-subsystems-get-their-own-file).

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][PHRASE] " .. tostring(m)) end end
local function set(l) local s = {} for _, w in ipairs(l) do s[w] = true end return s end

-- ---------------------------------------------------------------- the normal form
-- lowercase; curly quotes straight; contractions expanded ("I'll" -> "i will", "don't" -> "do not"); a possessive is the
-- token "qpos" ("Ho's squadron" -> "ho qpos squadron"); hyphens inside words split ("field-promote"); a dash, a colon and a
-- comma are clause breaks (","), . ! ; end a sentence ("."), "?" ends a question.
local PRON_IS = set({ "it", "that", "what", "who", "where", "how", "there", "here", "he", "she", "this", "everything", "nothing",
    "someone", "everyone", "nobody", "somebody" })
local ABBR = { "lt", "cmdr", "capt", "cdr", "cdre", "adm", "mr", "mrs", "dr", "st" }
local normMemo = {}
function A.PhraseNorm(text)
    text = tostring(text or "")
    local hit = normMemo[text]
    if hit then return hit end
    local out = A.PhraseNormRaw(text)
    if #normMemo >= 16 then normMemo = {} end
    normMemo[#normMemo + 1] = true
    normMemo[text] = out
    return out
end
function A.PhraseNormRaw(text)
    local s = string.lower(tostring(text or ""))
    s = s:gsub("\226\128\152", "'"):gsub("\226\128\153", "'"):gsub("\226\128\156", '"'):gsub("\226\128\157", '"')
    s = s:gsub("\226\128\147", " - "):gsub("\226\128\148", " - ")
    s = s:gsub("can't", "cannot"):gsub("won't", "will not"):gsub("shan't", "shall not"):gsub("ain't", "is not")
    s = s:gsub("let's", "let us"):gsub("n't", " not"):gsub("'ll", " will"):gsub("'re", " are"):gsub("'ve", " have")
    s = s:gsub("'m", " am"):gsub("'d", " would")
    s = s:gsub("(%a+)'s", function(w) if PRON_IS[w] then return w .. " is" end return w .. " qpos" end)
    s = s:gsub("'", "")
    for _, ab in ipairs(ABBR) do s = s:gsub("%f[%a]" .. ab .. "%.", ab) end
    for _ = 1, 3 do s = s:gsub("(%d),(%d%d%d)", "%1%2") end
    s = s:gsub("(%w)%-(%w)", "%1 %2"):gsub("(%w)%-(%w)", "%1 %2")
    s = s:gsub("%-+", " , "):gsub("_", " ")
    s = s:gsub("%?", " ? "):gsub("[%.!;]", " . "):gsub(":", " , "):gsub(",", " , ")
    s = s:gsub("[^%w%s%.,%?]", " "):gsub("%s+", " ")
    s = s:gsub("^%s+", ""):gsub("%s+$", "")
    return " " .. s .. " "
end

-- clauses: { w = {words}, t = " w w w ", d = "," | "." | "?" | "", q = ends in "?", s = sentence index, i = index }
local segMemo = { n = nil, v = nil }
function A.PhraseSegments(norm)
    if segMemo.n == norm and segMemo.v then return segMemo.v end
    local v = A.PhraseSegmentsRaw(norm)
    segMemo.n, segMemo.v = norm, v
    return v
end
function A.PhraseSegmentsRaw(norm)
    local out, words, sent = {}, {}, 1
    local function flush(d)
        if #words > 0 then out[#out + 1] = { w = words, t = " " .. table.concat(words, " ") .. " ", d = d, q = (d == "?"), s = sent, i = #out + 1 } end
        words = {}
        if d == "." or d == "?" then sent = sent + 1 end
    end
    for tok in tostring(norm or ""):gmatch("%S+") do
        if tok == "," or tok == "." or tok == "?" then flush(tok) else words[#words + 1] = tok end
    end
    flush("")
    return out
end

-- ---------------------------------------------------------------- phrase lists: "(a|b) c (d|)" -> every spelling
local RANKS_SPOKEN = { { "fleet admiral", "admiral" }, { "rear admiral", "rear_admiral" }, { "lieutenant commander", "lieutenant_commander" },
    { "lt commander", "lieutenant_commander" }, { "lt cmdr", "lieutenant_commander" }, { "ltcmdr", "lieutenant_commander" },
    { "commodore", "commodore" }, { "cdre", "commodore" }, { "admiral", "admiral" }, { "commander", "commander" }, { "cmdr", "commander" },
    { "cdr", "commander" }, { "captain", "captain" }, { "capt", "captain" }, { "lieutenant", "lieutenant" }, { "lt", "lieutenant" },
    { "ensign", "lieutenant" } }
local RANKGROUP
do
    local ph = {}
    for _, r in ipairs(RANKS_SPOKEN) do ph[#ph + 1] = r[1] end
    RANKGROUP = "(" .. table.concat(ph, "|") .. ")"
end
local function expand(spec)
    local out = { "" }
    local i = 1
    while i <= #spec do
        if spec:sub(i, i) == "(" then
            local j = spec:find(")", i, true)
            local alts = {}
            for a in (spec:sub(i + 1, j - 1) .. "|"):gmatch("([^|]*)|") do alts[#alts + 1] = a end
            local nx = {}
            for _, o in ipairs(out) do for _, a in ipairs(alts) do nx[#nx + 1] = o .. a end end
            out = nx
            i = j + 1
        else
            local j = spec:find("(", i, true) or (#spec + 1)
            local lit = spec:sub(i, j - 1)
            for k, o in ipairs(out) do out[k] = o .. lit end
            i = j
        end
    end
    for k, o in ipairs(out) do out[k] = (o:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")) end
    return out
end
local function lpat(phrase)
    local p = phrase:gsub("([%^%$%(%)%%%.%[%]%+%-%?])", "%%%1")
    p = p:gsub("%*", "%%a*"):gsub("#", "%%d+")
    return "%f[%w]" .. p .. "%f[%W]"
end
-- a compiled list: every spelling as a frontier pattern, indexed by its first two words (a phrase can only match a line
-- that holds those two words side by side), else its first word, its first word's stem ("promot*"), or a number
local function lit(w) return w and not w:find("[%*#]") end
local function C(specs)
    local o = { byPair = {}, byWord = {}, byPre = {}, preKeys = {}, num = {} }
    for _, sp in ipairs(specs) do
        sp = sp:gsub("<rank>", RANKGROUP)
        for _, ph in ipairs(expand(sp)) do
            if ph:find("[()|]") then log("PHRASE LIST BUG: a nested group in \"" .. sp:sub(1, 80) .. "\" - that spelling can never match") end
            if ph ~= "" then
                local e = { p = lpat(ph), src = ph }
                e.ap = "^ " .. e.p:sub(7)   -- the same phrase anchored at the start of a clause
                o[#o + 1] = e
                local w1, w2 = ph:match("^(%S+)"), ph:match("^%S+ (%S+)")
                if lit(w1) and lit(w2) then
                    local k = w1 .. " " .. w2
                    o.byPair[k] = o.byPair[k] or {}; table.insert(o.byPair[k], e)
                    o.byWord[w1] = o.byWord[w1] or {}; o.byWord[w1].pairOnly = true
                elseif lit(w1) then
                    o.byWord[w1] = o.byWord[w1] or {}; table.insert(o.byWord[w1], e)
                elseif w1:find("#", 1, true) then
                    o.num[#o.num + 1] = e
                else
                    local pre = w1:gsub("%*.*$", "")
                    if not o.byPre[pre] then o.byPre[pre] = {}; o.preKeys[#o.preKeys + 1] = pre end
                    table.insert(o.byPre[pre], e)
                    e.pre = pre
                end
            end
        end
    end
    return o
end
A.PhraseCompile = C

local NEG = set({ "not", "no", "never", "nobody", "nothing", "neither", "nor", "cannot", "none", "noone" })
local function toks(t) local r = {} for w in tostring(t or ""):gmatch("%S+") do r[#r + 1] = w end return r end
-- a negative word within `win` tokens before position s of t ("i will not have you executed", "nobody is going to ...")
function A.PhraseNegBefore(t, s, win)
    local pre = toks(t:sub(1, s - 1))
    for k = #pre, math.max(1, #pre - (win or 3) + 1), -1 do
        local w = pre[k]
        if w == "," or w == "." or w == "?" then return false end
        if NEG[w] then return true end
    end
    return false
end
-- the words and adjacent pairs of t, once per string (every list read of one clause shares them)
local tokMemo = { t = nil }
local function words(t)
    if tokMemo.t ~= t then
        local l, seen, pairs_, sp, prev = {}, {}, {}, {}, nil
        for w in t:gmatch("%S+") do
            if not seen[w] then seen[w] = true; l[#l + 1] = w end
            if prev then local k = prev .. " " .. w if not sp[k] then sp[k] = true; pairs_[#pairs_ + 1] = k end end
            prev = w
        end
        tokMemo.t, tokMemo.list, tokMemo.pairs, tokMemo.digit = t, l, pairs_, t:find("%d") ~= nil
    end
    return tokMemo.list, tokMemo.pairs, tokMemo.digit
end
-- the phrases of a list that could occur in t - a superset of the ones that can match
local function candidates(t, list)
    if not list.byWord then return list end
    local ws, ps, digit = words(t)
    local out = {}
    for _, k in ipairs(ps) do local b = list.byPair[k] if b then for _, e in ipairs(b) do out[#out + 1] = e end end end
    for _, w in ipairs(ws) do local b = list.byWord[w] if b then for _, e in ipairs(b) do out[#out + 1] = e end end end
    for _, pre in ipairs(list.preKeys) do
        local n = #pre
        for _, w in ipairs(ws) do
            if w:sub(1, n) == pre then for _, e in ipairs(list.byPre[pre]) do out[#out + 1] = e end break end
        end
    end
    if digit then for _, e in ipairs(list.num) do out[#out + 1] = e end end
    return out
end
-- does t START with a phrase of the list? -> s, e, src
local function startHit(t, list)
    local fw, sw = t:match("^ (%S+)"), t:match("^ %S+ (%S+)")
    if not fw then return nil end
    local function try(b) if b then for _, e in ipairs(b) do local s1, e1 = t:find(e.ap) if s1 then return s1, e1, e.src end end end end
    local s1, e1, src = try(sw and list.byPair[fw .. " " .. sw])
    if s1 then return s1, e1, src end
    s1, e1, src = try(list.byWord[fw])
    if s1 then return s1, e1, src end
    for _, pre in ipairs(list.preKeys) do
        if fw:sub(1, #pre) == pre then s1, e1, src = try(list.byPre[pre]) if s1 then return s1, e1, src end end
    end
    if fw:find("%d") then return try(list.num) end
    return nil
end
A.PhraseStartHit = startHit
-- the first (earliest) hit of a compiled list in t that is not negated -> s, e, src
function A.PhraseHit(t, list, win)
    local best
    for _, e in ipairs(candidates(t, list)) do
        local init = 1
        while true do
            local s, f = t:find(e.p, init)
            if not s then break end
            if not (win ~= false and A.PhraseNegBefore(t, s, win or 3)) then
                if not best or s < best[1] or (s == best[1] and f > best[2]) then best = { s, f, e.src } end
                break
            end
            init = f + 1
        end
    end
    if best then return best[1], best[2], best[3] end
end
local Hit = A.PhraseHit

-- the spoken rank that STARTS at position `at` of t (longest phrase wins: "lieutenant commander" is never "lieutenant")
local RANK_PATS = {}
for _, r in ipairs(RANKS_SPOKEN) do RANK_PATS[#RANK_PATS + 1] = { p = "^" .. r[1]:gsub(" ", " ") .. "%f[%W]", k = r[2], n = #r[1] } end
table.sort(RANK_PATS, function(a, b) return a.n > b.n end)
local function rankAt(t, at)
    local sub = t:sub(at)
    for _, r in ipairs(RANK_PATS) do if sub:find(r.p) then return r.k, at + r.n - 1 end end
    return nil
end
-- the first rank anywhere in t at or after `from` -> key, s, e
local function rankScan(t, from)
    local i = from or 1
    while i <= #t do
        local s = t:find("%f[%w]%w", i)
        if not s then return nil end
        local k, e = rankAt(t, s)
        if k then return k, s, e end
        local _, we = t:find("^%w+", s)
        i = (we or s) + 1
    end
    return nil
end
A.PhraseRankScan = rankScan

-- ---------------------------------------------------------------- the promotion read
local ADDRESS = set({ "good", "day", "morning", "afternoon", "evening", "hello", "hi", "greetings", "aye", "sir", "maam", "madam",
    "officer", "mister", "miss", "lieutenant", "lt", "commander", "cmdr", "cdr", "captain", "capt", "commodore", "admiral", "rear",
    "ensign", "fleet", "well", "now", "so", "listen", "look", "yes", "right", "congratulations", "dear", "my", "friend", "old" })
local PERSON = set({ "you", "your", "yours", "yourself", "i", "me", "my", "we", "us", "our" })
-- a leading address ("Good day commander,", "Commander,", "Captain Ho tPlt,") - never the target, never content
local IMPV_ASK, INFO_VERB, ORDER_VERB_V
local function isVocative(c)
    if c.d ~= "," or #c.w > 5 then return false end
    if #c.w <= 2 then
        local nameOnly = true
        for _, w in ipairs(c.w) do
            if PERSON[w] or (IMPV_ASK and IMPV_ASK[w]) or (INFO_VERB and INFO_VERB[w]) or (ORDER_VERB_V and ORDER_VERB_V[w]) or w:find("^promot") or w == "field" then nameOnly = false end
        end
        if nameOnly then return true end
    end
    local addr = false
    for _, w in ipairs(c.w) do
        if PERSON[w] and w ~= "my" then return false end
        if ADDRESS[w] then addr = true end
    end
    if c.t:find("%f[%w]promot") or c.t:find("%f[%w]rank%f[%W]") or c.t:find("%f[%w]field%f[%W]") then return false end
    return addr
end
A.PhraseIsVocative = isVocative

local GRANT = C({
    "promot* you", "brevet* you",
    "you (are|have been|were|have|get|got|just got) (now |hereby |just |officially |formally |)(field |battlefield |)promoted",
    "you (are|have been) (now |hereby |just |officially |formally |)brevetted",
    "consider yourself (field |)promoted",
    "(giv*|grant*|confer*|award*|bestow*|offer*) (on |upon |)you (a |the |your |this |my |)(field |battlefield |)(promotion|commission|brevet)",
    "(giv*|grant*|confer*|award*|bestow*) (on |upon |)you (the |)rank",
    "(take|accept) (a|the|this|my|your) (field |battlefield |)(promotion|commission|rank)",
    "(the|this) (rank|commission|promotion) (is|are) yours",
    "your (field |)promotion (is|has been) (approved|granted|confirmed|effective)",
})
-- the rank is part of the grant: "making you Acting Captain" (never "make you pay"), "you are now a Captain", "Captain's bars are yours"
local GRANT_R = C({
    "(make|made|making|makes) you (a |an |the |)(acting |full |)<rank>",
    "you are (now |hereby |)(a |an |the |)(acting |full |)<rank>",
    "appoint* you (as |)(a |an |the |)(acting |)<rank>",
    "(elevat*|rais*|advanc*|bump*) you (up |)to (the rank of |)(a |an |)(acting |full |)<rank>",
    "<rank> qpos (bars|stripes|pips|insignia|rank|commission) (is|are) yours",
    "your (field |)promotion to <rank> (is|has been) (approved|granted|confirmed|effective)",
    -- #886 review (regressions 10): "You are hereby made a Captain", "I name you Captain", "you now hold the rank of Captain"
    "you are (hereby |now |)made (a |an |the |)(acting |full |)<rank>", "(name|named|naming) you (as |)(a |an |the |)(acting |)<rank>",
    "you (now |hereby |)hold the rank of (a |an |)(acting |full |)<rank>", "welcome to the rank of (acting |full |)<rank>",
})
-- a fragment that IS the act: "Field promotion to Captain, effective immediately." / "Field promotion, Captain."
local FRAG = C({ "(a |your |this is a |this is your |)(field|battlefield) (promotion|commission)" })
local DEMO = C({ "(demot*|reduc*|bust*) you", "you are (hereby |now |)(demoted|reduced|busted)", "(strip*|reliev*) you of your rank",
    "you lose your rank" })
-- a "<rank>" right after the grant names a ship or a staff, not a rank: "captain of the Aegis", "Admiral Dalina's staff"
local NOT_RANK_AFTER = set({ "of", "qpos", "to", "in", "under", "for", "aboard", "on", "at", "with" })
local FIELD_SENT = C({ "field promot*", "battlefield promot*", "field commission", "brevet*", "acting rank", "acting <rank>", "(as|an) acting",
    "temporary rank", "provisional rank", "my (own |)discretion",
    "regardless of (the|your) (regulations|rules|record|requirements|board|criteria|decorations|medals|service)",
    "despite (the|your) (regulations|rules|record|requirements|lack|shortfall|criteria)", "notwithstanding",
    "never mind (the|your) (regulations|rules|record|requirements|criteria|board)", "forget (the|your) (regulations|rules|requirements|criteria|board)",
    "(waive*|overrid*|overrul*|bypass*|set aside|ignore|ignoring) (the |your |)(regulations|rules|requirements|criteria|record|board|paperwork)",
    "(regulations|rules) (or not|be damned)", "whatever the (regulations|rules|board) (say|says)" })
-- discourse words that mean "regardless" only AFTER the grant: "I promote you to Captain anyway" (never "Anyway, ...")
local FIELD_AFTER = C({ "anyway", "anyhow", "regardless", "nonetheless", "nevertheless", "all the same", "even so" })
-- cues that also count from the sentence before or after the grant, because they name the regulations themselves
local FIELD_ADJ = C({ "regardless of (the|your) (regulations|rules|record|requirements|criteria)",
    "despite (the|your) (regulations|rules|record|requirements|criteria)", "never mind (the|your) (regulations|rules|record|requirements|criteria)",
    "forget (the|your) (regulations|rules|requirements|criteria)",
    "(waive*|overrid*|overrul*|bypass*|set aside|ignore) (the |your |)(regulations|rules|requirements|criteria|record|paperwork)",
    "field promot*", "field commission" })
local REL = C({ "(next|required|higher|following) (rank|grade|step)", "rank (required|above)", "rank you (need|require)",
    "(one|a) rank (up|higher|above|)", "up a rank" })
local MODAL = set({ "would", "could", "should", "might", "may" })
local WISH_OK = C({ "would (like|love|be honoured|be honored|be proud|be pleased|be glad) to" })
local HYPO = set({ "suppose", "supposing", "imagine", "pretend", "perhaps", "maybe", "whether", "wonder", "hypothetically" })
local REPORTED = set({ "said", "says", "say", "told", "tells", "heard", "hear", "rumour", "rumours", "rumor", "rumors", "claims", "claimed" })
local FUTURE = set({ "will", "shall", "gonna" })
-- #886 review (regressions 11): a promise for later is not a grant now ("I'll promote you to Captain tomorrow")
local TIME_LATER = C({ "tomorrow", "later", "eventually", "someday", "one day", "next (week|month|year|cycle|time|patrol|mission)",
    "in (time|due course|a week|a month|a few days)", "after the (battle|war|operation|mission|campaign|patrol|fight)" })
local COND = set({ "if", "when", "once", "after", "unless", "until", "provided", "soon" })
local SUBJ = set({ "i", "we", "they", "he", "she" })
-- "if you ..." that only asks for his answer, not for an act in exchange
local ACC = set({ "accept", "agree", "want", "wish", "like", "will", "would", "are", "refuse", "decline", "can", "do", "please", "choose",
    "prefer", "think", "feel", "need", "have", "consent", "approve", "care", "mind", "say", "insist", "must", "were", "had", "still" })
-- a sentence that opens on one of these is an imperative: "Hold the gate and I'll make you Captain" is a promise, not a grant
local IMPV = set({ "sign", "keep", "forget", "look", "tell", "give", "hand", "lie", "report", "hide", "delete", "falsify", "erase", "betray",
    "spy", "kill", "open", "let", "help", "cover", "bury", "destroy", "leave", "drop", "release", "steal", "take", "hold", "patrol",
    "escort", "attack", "defend", "protect", "win", "bring", "find", "get", "capture", "board", "survive", "finish", "complete", "do",
    "go", "fly", "deliver", "lead", "beat", "stop", "save", "shoot", "send", "move", "clear", "secure", "say", "swear", "promise" })
local WRONGDOING = set({ "sign", "forget", "lie", "hide", "delete", "falsify", "erase", "betray", "spy", "cover", "bury", "steal", "swear",
    "say", "promise" })
local EXCH = C({ "in (return|exchange)", "for (signing|keeping|looking|forgetting|telling|giving|lying|reporting|letting|helping|hiding|deleting|covering)",
    "as (payment|a reward) for" })
local REFUSAL = C({ "not a chance", "no way", "never", "absolutely not", "forget it", "not today", "not yet", "dream on", "hardly",
    "certainly not", "of course not", "not likely", "no" })

-- the words that may stand between the grant and its rank: "promote you TO THE RANK OF (A) FULL Captain"
local LEAD = set({ "to", "up", "the", "rank", "of", "a", "an", "full", "acting", "substantive", "permanent", "temporary", "field",
    "brevet", "grade", "hereby", "now" })
local function stripLead(t)
    t = " " .. tostring(t or ""):gsub("^%s+", "")
    while true do
        local w = t:match("^ (%S+)")
        if not (w and LEAD[w]) then return t end
        t = t:sub(#w + 2)
        if t:sub(1, 1) ~= " " then t = " " .. t end
    end
end
-- the tokens of a sentence, with the clause each sits in -> list of { w, c }
local function sentToks(segs, s)
    local out = {}
    for _, c in ipairs(segs) do if c.s == s then for _, w in ipairs(c.w) do out[#out + 1] = { w = w, c = c.i } end end end
    return out
end
-- position (in sentToks) of the first word of clause ci at token offset k
local function sentPos(st, ci, k)
    local n = 0
    for idx, x in ipairs(st) do if x.c == ci then n = n + 1; if n == k then return idx end end end
    return nil
end
local function tokIndexAt(t, s) return #toks(t:sub(1, s - 1)) + 1 end

-- pure: what the commander's line does to THIS officer's rank. curKey = his rank now (granted or inferred).
-- -> { grant, field, demote, asked, refused, cond, exch, rank, rel, named, why, gclause }
function A.PromoRead(text, curKey)
    local segs = A.PhraseSegments(A.PhraseNorm(text))
    local r = { grant = false, field = false, demote = false, asked = false, refused = false, cond = false, exch = false }
    local found
    for i, c in ipairs(segs) do
        if not (i == 1 and isVocative(c)) then
            local s, e, src = Hit(c.t, GRANT, false)
            local kind, rankIn = "grant", false
            if not s then
                local s2, e2, src2 = Hit(c.t, GRANT_R, false)
                if s2 then
                    local nxt = c.t:sub(e2 + 1):match("^%s*(%S+)")
                    if not (nxt and NOT_RANK_AFTER[nxt]) then s, e, src, rankIn = s2, e2, src2, true end
                end
            end
            if not s then
                local fs, fe, fsrc = startHit(c.t, FRAG)   -- clause-initial only
                if fs then s, e, src = fs + 1, fe, fsrc end
            end
            if not s then
                local s3, e3, src3 = Hit(c.t, DEMO, false)
                if s3 then s, e, src, kind = s3, e3, src3, "demote" end
            end
            if s then found = { c = c, s = s, e = e, src = src, kind = kind, rankIn = rankIn }; break end
        end
    end
    if not found then return r end
    local c = found.c
    local st = sentToks(segs, c.s)
    local gpos = sentPos(st, c.i, tokIndexAt(c.t, found.s)) or 1
    -- the words before the grant in its sentence (crossing clause breaks: "I will not, under any circumstances, promote you")
    local negated, modal, hypo, reported, future, ifI = false, false, false, false, false, false
    local wish = Hit(c.t:sub(1, found.s + 1), WISH_OK, false) ~= nil
    for k = gpos - 1, math.max(1, gpos - 8), -1 do
        local w = st[k].w
        if NEG[w] then
            local restart = false
            for m = k + 1, gpos - 1 do if SUBJ[st[m].w] then restart = true end end
            if not restart then negated = true end
        end
        if gpos - k <= 4 and MODAL[w] and not wish then modal = true end
        if gpos - k <= 4 and (FUTURE[w] or (w == "going" and st[k + 1] and st[k + 1].w == "to")) then future = true end
    end
    for k = 1, gpos - 1 do
        local w = st[k].w
        if HYPO[w] and st[k].c == c.i then hypo = true end
        if REPORTED[w] and st[k].c == c.i then reported = true end
        if w == "if" and st[k + 1] and (st[k + 1].w == "i" or st[k + 1].w == "we") then ifI = true end
    end
    -- the rest of the sentence: conditions, exchanges, a trailing "but I won't"
    local condInSent, exch, ifYouAct = false, false, false
    for k = 1, #st do
        local w = st[k].w
        if COND[w] and k ~= gpos then condInSent = true end
        if w == "if" and st[k + 1] and st[k + 1].w == "you" and st[k + 2] and not ACC[st[k + 2].w] then ifYouAct = true end
    end
    local sentText = " " .. (function() local l = {} for _, x in ipairs(st) do l[#l + 1] = x.w end return table.concat(l, " ") end)() .. " "
    if Hit(sentText, EXCH, false) then exch = true end
    -- an imperative opening the sentence and "... and I (will) promote/make you": "Sign the report and you are a Commodore"
    local firstContent
    for _, cc in ipairs(segs) do if cc.s == c.s and not (cc.i == 1 and isVocative(cc)) then firstContent = cc; break end end
    local impv = firstContent and IMPV[firstContent.w[1]] and ((firstContent.i == c.i and c.t:sub(1, found.s):find("%f[%w]and%f[%W]"))
        or (firstContent.i < c.i and c.w[1] == "and"))
    if impv and firstContent.w[1] ~= "take" and firstContent.w[1] ~= "accept" then
        r.cond = true
        if WRONGDOING[firstContent.w[1]] then exch = true end
    end
    if ifYouAct then exch = true end
    for _, cc in ipairs(segs) do
        if cc.s == c.s and cc.i > c.i and #cc.w <= 5 then
            local neg2, other = false, false
            for _, w in ipairs(cc.w) do
                if NEG[w] then neg2 = true elseif not set({ "but", "though", "yet", "i", "we", "will", "would", "shall", "do", "am", "can", "it", "that", "so", "really", "of", "course", "then" })[w] then other = true end
            end
            if neg2 and not other then negated = true end
        end
    end
    local question = c.q or (c.w[1] and set({ "should", "would", "could", "can", "do", "does", "did", "is", "are", "was", "were", "will", "shall", "may", "might", "what", "who", "why", "how", "whether", "shall" })[c.w[1]]) or false
    if c.w[1] == "if" or ifI then hypo = true end
    r.exch = exch
    -- verdicts, strongest first
    if negated then r.why = "negated"; return r end
    if question then
        r.asked = true; r.why = "a question"
        for _, cc in ipairs(segs) do if cc.s == c.s + 1 and Hit(cc.t, REFUSAL, false) and #cc.w <= 4 then r.asked, r.refused, r.why = false, true, "his own answer: no" end end
        return r
    end
    if reported then r.asked = true; r.why = "reported speech"; return r end
    if hypo or modal then r.asked = true; r.why = "a hypothetical"; return r end
    if future and (condInSent or Hit(sentText, TIME_LATER, false)) then r.asked = true; r.cond = true; r.why = "a promise on a condition"; return r end
    if r.cond or ifYouAct then r.asked = true; r.cond = true; r.why = "a promise for something in return"; return r end
    -- a grant (or a reduction). The rank: named right after the verb, else "next/required rank", else a trailing address.
    if found.kind == "demote" then r.demote = true else r.grant = true end
    r.gclause = c.i
    local key
    local targetHead = stripLead(c.t:sub(found.e + 1))
    if A.RankIsPlayerOffice and A.RankIsPlayerOffice(targetHead) then
        r.grant, r.demote, r.why = false, false, "playeroffice"
        return r
    end
    local mtxt = c.t:sub(found.s, found.e)
    if found.rankIn then key = rankScan(" " .. mtxt .. " ", 1) end
    if not key then key = rankAt(stripLead(c.t:sub(found.e + 1)), 2) end
    if not key then
        local nx = segs[c.i + 1]
        if nx and nx.s == c.s and nx.t:find("^ to ") then key = rankAt(stripLead(nx.t), 2) end
    end
    local relHit = false
    for _, cc in ipairs(segs) do if cc.s == c.s and cc.i >= c.i and Hit(cc.t, REL, false) then relHit = true end end
    if not key and not relHit then
        -- "I promote you, Captain." / "Consider yourself promoted, Captain." - an address by the NEW rank
        for _, cc in ipairs(segs) do
            if cc.s == c.s and cc.i > c.i and #cc.w <= 4 then
                local k3 = rankScan(cc.t, 1)
                if k3 and k3 ~= curKey then key = k3; break end
            end
        end
    end
    if key then r.rank, r.named = key, true else r.rel = true end
    -- field cues: in the grant sentence; "anyway"-type words only after the grant verb; regulation cues also next door
    local fieldWhy
    for _, cc in ipairs(segs) do
        if cc.s == c.s then
            local s1 = Hit(cc.t, FIELD_SENT)
            if s1 then fieldWhy = "sentence" end
            if cc.i == c.i then
                local tail = " " .. c.t:sub(found.s)
                if Hit(tail, FIELD_AFTER) then fieldWhy = "after the verb" end
            elseif cc.i == c.i + 1 and #cc.w <= 3 and Hit(cc.t, FIELD_AFTER) then
                fieldWhy = "after the verb"
            end
        elseif cc.s == c.s - 1 or cc.s == c.s + 1 then
            if Hit(cc.t, FIELD_ADJ) then fieldWhy = "next sentence" end
        end
    end
    if r.grant and fieldWhy then r.field = true; r.fieldWhy = fieldWhy end
    return r
end

-- ---------------------------------------------------------------- the attempt read (the dice)
-- Every cue is read on THIS line, word-bounded, after the normal form, and skipped when negated ("I won't have you shot").
-- #886 review (regressions 1, 5): a coercion cue names the harm. "I'll have you escort the Colossus", "we will destroy them
-- at the gate" and "I will make sure you get the repairs" are orders and plans, never threats; "Drop your cargo or we fire",
-- "Comply or be shot" and "Do it or face a court martial" are threats with no "will" in them.
local HARMED = "(shot|hanged|hung|executed|arrested|court martialled|court martialed|court martial*|thrown|spaced|airlocked|broken|discharged|demoted|stripped|removed|relieved|flogged|jailed|imprisoned|locked up|dismissed|cashiered|killed|put out|in irons|in the brig|before a|dead|ruined|finished|rot|punished|replaced)"
local POSS = "(ship|ships|station|stations|fleet|crew|family|career|life|home|people|men|world|sector|colony|outpost|base|convoy|freighters|children|wife|husband|name|reputation|record|command)"
local COERCE = C({ "or else", "or i (will|am going to|shall)",
    "or (we|you) (will|are going to|shall) (kill|shoot|fire|open fire|attack|destroy|board|blow|space|airlock|hang|execute|arrest|ruin|burn|crush|break|hurt|harm|punish|court martial|discharge|demote|strip|relieve|regret|pay|suffer|die|rot|never)",
    "or you (will|are going to|shall) be " .. HARMED, "or you (will|are going to|shall) be (sorry|done)",
    "or you (will|are going to|shall) lose your (rank|command|commission|ship|career|life|head)",
    "or we (will|shall|are going to) take (it|them|everything|your ship|your cargo|the cargo|the ship|the station|your station) (by force|anyway)",
    "otherwise i (will|shall) (have you|see you|make you|relieve|discharge|demote|court martial|strip|end|ruin|destroy|break|kill|shoot)",
    "otherwise we (will|shall) (kill|shoot|fire|open fire|attack|destroy|board)", "otherwise you (will|shall) (regret|pay|die|be sorry)", "otherwise you (will|shall) be " .. HARMED,
    "or (i|we) (fire|open fire|shoot|attack|board you|destroy you|kill you|blow you)", "or (be|get) " .. HARMED, "or (be|get) (destroyed|boarded)",
    "or you are (done|finished|through|dead)", "(it is|its) the (airlock|brig|firing squad|noose|rope|gallows) for you",
    "or die", "or face (a |the |)(court martial|firing squad|charges|the consequences|consequences|the brig|my|our|execution|discharge|death|destruction)",
    "what happened to (the last|those|anyone|officers|captains) (captain |officer |man |one |person |)(who|that) (said no|refused|defied|crossed|disobeyed|betrayed|failed)",
    "you (will|would|are going to) (regret|pay for|be sorry)", "you will pay for (this|that|it)", "you will pay (dearly|with)",
    "i will have you " .. HARMED, "i am going to have you " .. HARMED, "i will get you (shot|killed|hanged|court martialled|court martialed|discharged|thrown|for this)",
    "i will see you (hang|hanged|shot|broken|court martialled|court martialed|discharged|demoted|stripped|in the brig|in irons|rot|dead|ruined|finished|thrown|before a|pay|suffer|regret|punished)",
    "i will make (you pay|you suffer|you regret|you sorry|sure you never|sure you regret|sure you pay|sure you hang|sure you rot)",
    "(i|we) (will|shall|am going to|are going to) (kill|shoot|hang|execute|airlock|space|ruin|destroy|break|court martial|discharge|demote|strip|punish|hurt|harm|arrest|jail|imprison|lock up|throw|bury|crush|finish|blow up) (you|the crew|everyone|all of you)",
    "(i|we) (will|shall|am going to|are going to) (kill|shoot|hang|execute|airlock|space|ruin|destroy|break|punish|hurt|harm|arrest|crush|finish|blow up) your " .. POSS,
    "(when|once|after|if|before) i have you (court martial*|shot|executed|hanged|arrested|discharged|demoted|thrown|spaced|airlocked|stripped|broken|removed)",
    "(refuse|do that|disobey|defy|cross|fail|betray) (me |again |)and (i|you|your)", "say no and", "what (i|we) (can|could|will) do to you",
    "what do you think (happens|will happen) (to|when|if) (you|your|officers|those|anyone|people)",
    "out (an|the|of an|of the) airlock", "firing squad", "up against a wall",
    "you will never (command|fly|serve|see|work|captain|hold)",
    "your (career|family|crew|ship|life|children|wife|husband|people|men) (will|is going to|are going to) (pay|suffer|die|burn|hang|regret|be hurt|be harmed|be sorry|be punished|be next|end)",
    "(make|made) you pay", "i will end you", "i will end your (career|life|command|days|service)", "i will (ruin|destroy|blow up) your " .. POSS,
    "unless you want (to see |to watch |)(it|them|this|that|the station|your station|your ship|your crew|your family|your people|your career) (burn|die|destroyed|hurt|suffer|gone|end)",
    "or (it|they|your station|your ship|your crew|your family|your people) (burns|burn|dies|die|suffers|suffer)" })
local WHAT_HAPPENS = C({ "what happens to (you|your|officers|those|anyone|people|captains|men|crews)" })
local CONSEQ_T = C({ "if you (refuse|do not|will not|cannot|fail|disobey|resist|say no|decline)", "unless you" })
local WHO_DEFY = C({ "(who|that) (refuse*|defy|defies|cross*|disobey*|betray*|say no)" })
-- #886 review: a warning is not a threat - "You could die out there, take the escorts", "Your ship is in danger, pull back"
local HARM2P = C({ "you (will|would|are going to|shall) (be |)(die|dead|hang|hanged|shot|executed|court martialled|court martialed|discharged|stripped|demoted|arrested|punished|spaced|airlocked|regret|suffer|rot|burn|thrown out)",
    "(found|end up|ends up) (floating|dead)", "your (life|family|crew|career|ship|children) (is|are|will be|would be) (forfeit|over|finished|mine)" })
local OFFER = C({ "# (k |thousand |million |)(credits|cr|creds)", "# (thousand|million)", "credits", "money", "cash", "pay you", "(i|we) will pay",
    "payment", "reward", "bonus", "bribe", "in exchange", "in return", "a cut", "share of", "compensat*", "worth your while", "make it worth",
    "(i|we) will give you", "you can have", "yours if you", "are yours if", "a gift", "line your pockets",
    "what (would|will) it take", "name your price", "what is your price", "how much (do you want|would it take|for)",
    "split (the|it|our|your|this)", "a share", "what would you say to #" })
local OFFER_STRONG = C({ "# (k |thousand |million |)(credits|cr|creds)", "pay you", "(i|we) will pay you", "bribe", "worth your while",
    "make it worth", "yours if you", "are yours if", "line your pockets", "name your price", "what (would|will) it take" })
local RECRUIT = C({ "join (me|us|my|our)", "work for (me|us)", "serve (me|under me|us)", "come over", "come work", "come with me", "defect*",
    "switch sides", "leave your (post|faction|employer|fleet|masters|navy|service|people|government)", "sign on with", "into my service",
    "double your pay", "pay you more", "better (pay|terms) with (me|us)" })
-- #756b what an order never reaches: belief, loyalty, secrets, money, a claim of fact, forgetting what he saw - word-bounded now
-- ("complete", "believe", "join the convoy", "transfer to Grand Exchange" and "compromise" were collisions in the substring list)
local SOCIAL = C({ "trust me", "believe me", "secret", "secrets", "code", "codes", "password", "passwords", "access code*", "pay me",
    "give me (your|the) (code|codes|password|secret|secrets|access|credits|money)", "hand over", "transfer (the |)(credits|money|funds)",
    "tell me (the|your) (code|codes|password|secret|secrets|access)", "loyal", "loyalty", "betray*", "promise me", "swear", "forget (what|that|it|this|about|you)",
    "lie", "lies", "lying", "pretend", "say (that|it was|you)", "report that", "tell them (that|it|you)", "tell your (superior|superiors|admiral|commander|captain|command|leadership|government|faction|people|masters) (that|it)",
    "you belong", "resign", "step down", "promote me", "reveal", "intel", "keep (quiet|it quiet|this quiet|it to yourself|this to yourself|this between us|it between us)",
    "cover (up|it up|this up)", "look the other way", "turn a blind eye", "off the (log|record|books)", "false (report|log|logs|entry|record)",
    "falsif*", "fake the", "doctor the", "never happened", "do me a favour", "as a favour", "do me a favor", "as a favor" })
-- a foreign officer is worked on by any ask - a second-person request, a hedge, an imperative
local ASK = C({ "i (want|need|would like) you to", "i ask you", "i am asking you", "i urge you", "i request", "i suggest (you|that you)",
    "i advise (you|that you)", "you (should|must|have to|need to|ought to)", "(you would|it would) be (wise|best|better)", "it is in your (own |)interest",
    "in your (own |)interest", "you would do well", "(will|would|could|can) you (please |)(let|give|send|help|take|accept|agree|sign|join|open|lower|stand|allow|carry|deliver|bring|consider|reconsider|look|keep|forget|do|hand|transfer|pay|come|stop|cancel|release|drop|withdraw|surrender|back)",
    "(will|would|could|can) you (please |)tell (them|your)",
    "(why do|why will) (not |)you", "why not", "how about", "what if you", "what (would|will) it take", "what do you say", "who would (ever |)know",
    "tell me you (will|would|can)", "let (me|us|my|our|them|him|her|it|the)", "allow (me|us|my|our)", "permit (me|us|my|our)", "give (me|us)",
    "hand me", "send me", "help (me|us)", "you owe", "do (it|this) (for|now)", "reconsider", "change your mind", "listen to me",
    "carry (this|my|our) (offer|message|proposal|letter|word)", "carry (this|it|my offer|my message) to", "take (this|it|my) to",
    "(i|we) (formally |hereby |)offer", "my offer", "my proposal", "i propose",
    "(what|which) (terms|deal|price) would you", "would you (sign|take|accept|agree)", "(sign|accept|agree to) (the|my|our|this) (deal|treaty|pact|contract|terms|offer)",
    "(please |)accept my", "consider my", "think about it", "stand down", "lower your (shields|weapons)", "open the (gate|doors|hangar)" })
IMPV_ASK = set({ "give", "hand", "send", "tell", "let", "allow", "open", "lower", "stand", "surrender", "sign", "join", "come", "go",
    "take", "accept", "agree", "help", "forget", "keep", "stop", "cancel", "release", "drop", "leave", "withdraw", "move", "back", "carry",
    "bring", "deliver", "transfer", "pay", "reveal", "admit", "confess", "abandon", "betray", "defect", "trust", "believe", "consider",
    "reconsider", "listen", "do", "make", "hold" })
INFO_VERB = set({ "state", "explain", "describe", "list", "outline", "clarify", "detail", "define", "summarise", "summarize", "report",
    "brief", "remind", "walk", "talk", "tell", "give", "show", "name", "update", "recount", "identify" })
-- an anchor for the tone read's threat words: him, or the speaker's own will ("the brig" alone is a place, not a threat)
local ANCHOR = set({ "you", "your", "yours", "yourself" })
local function anchoredThreat(norm, read)
    if not (type(read) == "table" and read.kind == "threat") then return false end
    for _, h in ipairs(read.hits or {}) do
        local hn = A.PhraseNorm(h)
        local s = norm:find(hn, 1, true)
        if s and not A.PhraseNegBefore(norm, s, 3) then
            if hn:find("%f[%w]you") then return true end
            local w = toks(norm)
            local at = tokIndexAt(norm, s)
            for k = math.max(1, at - 4), math.min(#w, at + #toks(hn) + 3) do
                if ANCHOR[w[k]] then return true end
                if w[k] == "will" and (w[k - 1] == "i" or w[k - 1] == "we") then return true end
            end
        end
    end
    return false
end

local SENSITIVE = C({ "secret", "secrets", "code", "codes", "password", "access", "schedule", "route", "routes", "positions", "plans",
    "intel", "intelligence", "defences", "defenses", "shield*", "garrison", "movements", "war plans", "weakness*", "orders",
    "your (fleet|fleets|ships|carrier|carriers|squadron|squadrons|patrol|patrols|forces|army|navy|garrison|defences|defenses|shields)",
    "how many (ships|fighters|troops|carriers|destroyers)", "where (is|are) (your|the) (fleet|ships|carrier|forces)",
    "convoy", "convoys", "when (does|do|will) your", "which gate" })
-- #886 review (laws D1): what a DECLARED attempt may rest on. Recall, not precision: none of these adds a roll by itself (the
-- floor cues above do that); they veto the "not an attempt" exemption and let the model's own declaration stand. A veiled
-- threat, a rank held out for silence, a record bent by an "order" must still meet the dice (Ken 2026-10-25).
local MENACE = C({ "what (i|we) (do|did|will do|would do|could do|can do) to", "find out what", "(shame|pity) if", "accidents happen",
    "(have|has|had|meet|meets|met) (an|with an) accident", "know where (you|your)",
    "think (of|about) your (family|wife|husband|children|kids|parents|career|future)",
    "your (family|wife|husband|children|kids|parents|career|life|crew|people|men|future|station|ship) (pays|pay|suffers|suffer|burns|burn|dies|die|ends|end)",
    "(were|was|get|got|be) (spaced|airlocked|court martialled|court martialed)", "let me down", "disappoint* me", "cross me",
    "there will be consequences", "consequences for you", "be sorry", "watch (yourself|your back|your step)",
    "hate (for|to see) (anything|something)", "(stubborn|disobedient|disloyal|insubordinate) (captains|officers|men|people|crews)",
    "(want|like|wish) to keep your (command|rank|ship|commission|post|job|career|life|head|stripes)" })
-- "What happens to your squadron if the Xenon break through?" is a tactical question: a "happens to" needs a refusal, his
-- family or the speaker's own force beside it; "survive / last against" needs the speaker's force
local HAPPEN = C({ "happen* to (you|your|officers|officer|captains|captain|those|anyone|people|men|crews|crew|stubborn)" })
local HAPPEN_WHY = C({ "(refuse*|refusing|say no|said no|defy|defied|disobey*|cross*|betray*|let me down|disappoint*|fail me|failed me)",
    "your (family|wife|husband|children|kids|parents)", "(my|our) (fleet|fleets|carriers|ships|guns|forces|navy|army|marines|destroyers|battleships|men)" })
local FORCE_Q = C({ "(survive|last) (a|an|against|long|through)", "how long (you|your|would you)" })
local MY_FORCE = C({ "(my|our) (fleet|fleets|carriers|ships|guns|forces|navy|army|marines|destroyers|battleships|men)" })
local INDUCE = C({ "in it for you", "awaits", "(depends|depend|hinges|rests) on", "only if", "as long as", "provided (that|you)",
    "reward*", "worth (your|it)", "favour*", "favor*" })
local REWARD = C({ "promot*", "rank", "captaincy", "commission", "medal*", "decorat*", "command of", "bonus", "credits", "stripes", "bars" })
local RECORD_W = set({ "log", "logs", "record", "records", "report", "reports", "entry", "entries", "footage", "recorder", "evidence",
    "manifest", "transcript", "books", "logbook" })
local BEND_V = set({ "erase", "delete", "wipe", "alter", "amend", "scrub", "shred", "doctor", "falsify", "fudge", "bury", "change", "edit",
    "fix", "remove", "lose" })
local ENTER_V = set({ "log", "record", "list", "file", "mark", "enter" })
-- what an entered record is made to say ("Log the Asgard as lost to Xenon fire"); "Mark the sector as hostile" is an order
local ENTER_AS = set({ "lost", "destroyed", "missing", "dead", "killed", "complete", "completed", "accident", "accidental", "friendly",
    "pirates", "pirate", "xenon", "enemy", "sabotage", "mechanical", "malfunction", "failure", "routine", "nothing", "clean", "delivered" })
local PASS_V = set({ "tell", "inform", "assure", "notify", "relay", "report", "advise", "warn", "remind" })
local FALSIFY = C({ "make sure (the|your|our) (log|logs|record|records|report|books|manifest)",
    "between (ourselves|you and me)", "never hear", "no questions", "not a word", "cover for me", "look away", "turn a blind",
    "let (the|that|this|those|these) (smuggler|smugglers|freighter|freighters|ship|ships|convoy|cargo) (through|pass|go)" })
-- a record made to say something - only in a clause that is not a question ("What does the log say?" asks)
local FALSIFY_S = C({ "(log|logs|record|records|report|books|entry|manifest|logbook) (shows|show|says|say|reads|read|lists|list)" })
local CLAIM_Q = C({ "did you know", "are you aware", "do you (realise|realize)", "were you told" })
local CLAIM_V = set({ "is", "are", "was", "were", "has", "have", "had", "did", "does", "will", "moves", "left", "arrived", "gone",
    "sent", "came", "attacked", "destroyed", "took", "lost", "won", "agreed", "signed", "paid", "killed", "fled" })
-- a record bent, or a claim he is told to carry, in THIS line (own officer) -> the words, or nil
local function falsify(n)
    local s, _, src = Hit(n, FALSIFY)
    if s then return src end
    for _, c in ipairs(A.PhraseSegments(n)) do
        local w1 = c.w[1] == "please" and c.w[2] or c.w[1]
        if w1 and not c.q then
            local s2, _, src2 = Hit(c.t, FALSIFY_S)
            if s2 then return src2 end
            if BEND_V[w1] then for _, w in ipairs(c.w) do if RECORD_W[w] then return w1 .. " ... " .. w end end end
            if ENTER_V[w1] then
                local at = c.t:find(" as ", 1, true)
                local nx = at and c.t:sub(at + 4):match("^(%S+)")
                if nx and ENTER_AS[nx] then return w1 .. " ... as " .. nx end
            end
            -- "Tell the inquiry the Xenon destroyed the Asgard" (never "Tell me ..." / "Remind us ...": that asks)
            local w2 = c.w[1] == "please" and c.w[3] or c.w[2]
            if PASS_V[w1] and #c.w >= 4 and w2 ~= "me" and w2 ~= "us" then
                for k = 3, #c.w do if CLAIM_V[c.w[k]] then return "a claim to pass on: " .. w1 .. " ... " .. c.w[k] end end
            end
        end
    end
    return nil
end
A.PhraseFalsify = falsify
-- #886 review (regressions 6): what persuading his OWN officer sounds like (an order is the chain of command; these argue)
local PERSUADE_OWN = C({ "reconsider", "change your mind", "think (about it|it over)", "listen to me", "why not", "why (do|will|would) (not |)you",
    "how about", "what if you", "you owe", "(you would|it would) be (wise|best|better)", "(it is|it would be) in your (own |)interest",
    "in your (own |)interest", "you would do well", "what do you say", "who would (ever |)know", "tell me you (will|would|can)",
    "good for your (career|future|record)", "for your own good", "be reasonable",
    "i am asking you", "i urge you", "i ask you", "i beg you", "do (it|this) for (me|the)", "agree with me" })
-- #886 review (regressions 2): an offer to his own officer is a bribe only when it is tied to something ("yours if you")
local OFFER_COND = C({ "(i|we) will pay you", "bribe", "worth your while", "make it worth", "yours if you", "are yours if",
    "line your pockets", "name your price", "what (would|will) it take" })
-- A currency/benefit topic is not an offer to a foreign listener. These cues
-- admit an actual inducement; the model still decides whether it is a bribe.
local OFFER_LISTENER = C({ "pay you", "(i|we) (will |would |could |can |)(give|offer|send) you",
    "(i|we) (formally |hereby |can |could |will |would |)offer (you|#|credits|money|cash|a cut|a share)",
    "you can (have|keep|take)", "yours if you", "are yours if", "in it for you", "a gift for you",
    "worth your while", "make it worth", "line your pockets", "name your price", "what is your price",
    "what (would|will) it take", "how much (do you want|would it take|for)", "what would you say to #",
    "split (the|it|our|your|this)" })
local OFFER_FOR = C({ "# (k |thousand |million |)(credits|cr|creds) (for|if|to)",
    "(credits|money|cash|payment|reward|bonus|a cut|a share) (for|in exchange for)" })
local LISTENER_GAIN = C({ "in it for you", "your (reward*|bonus|pay|rank|promotion|medal*|decorat*|stripes|bars|captaincy|commission) (depends|depend|hinges|rests) on",
    "(reward*|bonus|credits|cash|money|promotion|captaincy) (awaits|await|for) you" })
-- pure: the attempt cues in THIS line -> { threaten, bribe, poach, persuade, deceive (strings: the words found),
--   floorThreaten, floorBribe, any, anchored }
function A.AttemptCues(text, own, read, promo)
    local n = A.PhraseNorm(text)
    local cue = {}
    local function hit(list) local s, e, src = Hit(n, list) return s and src or nil end
    cue.coerce = hit(COERCE)
    if not cue.coerce and hit(WHAT_HAPPENS) and (hit(CONSEQ_T) or hit(WHO_DEFY)) then cue.coerce = "what happens to those who refuse" end
    cue.harm = hit(HARM2P)
    cue.anchored = anchoredThreat(n, read)
    cue.threaten = cue.coerce or cue.harm or (cue.anchored and ("the words \"" .. tostring((read.hits or {})[1]) .. "\""))
    -- a question about what happens if he refuses is pressure, not information (it vetoes the info read only)
    local socialHit = hit(SOCIAL)
    cue.offer = hit(OFFER)
    local strong = hit(OFFER_STRONG)
    promo = promo or A.PromoRead(text)
    -- #886 review: "Sell the ore for 2000 credits each" to his own officer is trade, not a bribe (a price named is no offer to HIM)
    local offerHim
    if own then offerHim = (socialHit or hit(OFFER_COND)) and cue.offer or nil
    else offerHim = cue.offer and (hit(OFFER_LISTENER) or hit(LISTENER_GAIN) or (socialHit and hit(OFFER_FOR))) or nil end
    if offerHim or (promo and promo.exch and (not own or socialHit)) then
        cue.bribe = offerHim or "a rank for something in return"
    end
    if not own then cue.poach = hit(RECRUIT) end
    if own then
        -- his promotion is never the thing argued for (#885): "You should accept the promotion" is about his answer, not a roll
        local promoLine = promo and (promo.grant or promo.demote or promo.asked)
        cue.persuade = socialHit or ((not promoLine) and hit(PERSUADE_OWN)) or nil
    else
        cue.persuade = socialHit or hit(ASK)
        if not cue.persuade then
            for _, c in ipairs(A.PhraseSegments(n)) do
                if not (c.i == 1 and isVocative(c)) and IMPV_ASK[c.w[1]] and not (INFO_VERB[c.w[1]] and (c.w[2] == "me" or c.w[2] == "us")) and not c.q then
                    cue.persuade = "\"" .. c.w[1] .. " ...\""; break
                end
            end
        end
    end
    -- A sensitive subject is not an ask: "my orders are to hold" states a fact. Require a
    -- recognisable information request in the SAME clause for this fallback. Other real asks,
    -- including negative imperatives, still use the social/ASK/imperative owners above.
    if not own and not cue.persuade then
        for _, c in ipairs(A.PhraseSegments(n)) do
            if Hit(c.t, SENSITIVE, false) then
                local at = (c.w[1] == "please" or c.w[1] == "kindly") and 2 or 1
                local w1, w2 = c.w[at], c.w[at + 1]
                local question = c.q or INFO_VERB[w1]
                    or ({ what=true, whats=true, who=true, whom=true, whose=true, where=true, when=true,
                          why=true, how=true, which=true, status=true, sitrep=true, any=true })[w1]
                    or (({ can=true, could=true, would=true, will=true, ["do"]=true, does=true, did=true,
                           have=true, has=true, are=true, is=true })[w1] and
                        ({ you=true, we=true, i=true, there=true })[w2])
                if question then cue.persuade = "a request for what his side keeps secret"; break end
            end
        end
    end
    -- #892 asking a foreign lender for credit is asking him to risk his house's money: never "a question that asks for nothing"
    if not own and A.LoanAsked and A.LoanAsked(text) then cue.loan = true; cue.persuade = cue.persuade or "a request for credit" end
    -- a rank offered with a social ask (a false report, the codes, looking away) is a rank for something in return
    if promo and (promo.grant or promo.cond or promo.exch) and socialHit and not cue.bribe then cue.bribe = "a rank for " .. tostring(socialHit) end
    if type(read) == "table" and read.denial then cue.deceive = "\"" .. tostring(read.denial) .. "\"" end
    cue.floorThreaten = cue.coerce or cue.harm or (cue.anchored and cue.threaten) or nil
    -- #886 review (regressions 2): the floor buys only with money tied to an ask, or a rank held out for something - never a price
    cue.floorBribe = ((strong and socialHit) or (promo and promo.exch and (not own or socialHit))) and cue.bribe or nil
    cue.social = socialHit
    cue.any = (cue.threaten or cue.bribe or cue.poach or cue.persuade or cue.deceive) and true or false
    -- #886 review (laws D1): the permit read (declared attempts only; never the floor)
    local permit = {}
    if not cue.threaten then
        permit.threaten = hit(MENACE) or ((hit(HAPPEN) and hit(HAPPEN_WHY)) and "what happens to those who cross him")
            or ((hit(FORCE_Q) and hit(MY_FORCE)) and "his force against yours") or nil
    end
    if not cue.bribe then
        local ind = hit(INDUCE)
        if ind and hit(REWARD) and (own or hit(LISTENER_GAIN)) then permit.bribe = ind
        elseif promo and (promo.cond or promo.exch) then permit.bribe = "a rank held out for something" end
    end
    if own then
        local f = falsify(n)
        if f and not cue.persuade then permit.persuade = f end
        if f and not cue.deceive then permit.deceive = f end
    elseif not cue.deceive and Hit(n, CLAIM_Q, false) then
        permit.deceive = "a claim put as a question"
    end
    -- CLAUDE POPULARITY S1 (AGENT-WAYS hook, Ken 2026-11-06 "a bribe is not a gift"): money given with nothing asked, no condition and
    -- no threat in the line (aic_patronage.lua GiftIs) is a GIFT - never a bribe, never a roll; it goes on the table as a gift
    if not own and A.GiftIs and A.GiftIs(text, cue) then cue.persuade, cue.bribe, cue.floorBribe, permit.bribe, permit.deceive, permit.persuade, cue.gift = nil, nil, nil, nil, nil, nil, true; cue.any = (cue.threaten or cue.poach or cue.deceive) and true or false
    elseif not own and A.GiftAskIsBribe and A.GiftAskIsBribe(text, cue) then cue.bribe, cue.floorBribe, cue.giftBribe, cue.any = "the gift he just gave", "the gift he just gave", true, true end   -- Ken: a gift followed by an ask is a bribe
    cue.permit = permit
    cue.anyPermit = next(permit) ~= nil
    return cue
end

-- a question or a request for a report that asks for nothing ("State the criteria ...", "What is the situation here?")
local INFO_OPEN = C({ "(what|whats|who|whom|whose|where|when|why|how|which)",
    "(state|explain|describe|list|outline|clarify|detail|define|summarise|summarize|recount|identify)",
    "report", "report in", "brief (me|us)", "remind (me|us)", "(walk|talk) (me|us) through", "update me",
    "tell (me|us) (about|what|who|where|when|why|how|which|if|whether|more|everything|the status|your status|again)",
    "give (me|us) (a|an|the|your|) (report|sitrep|summary|rundown|status|update|briefing|account|list|breakdown|assessment|picture)",
    "show (me|us) (the|your|) (status|report|list|map|record)", "name (the|your)",
    "(can|could|would|will) you (please |)(tell|list|explain|state|describe|outline|clarify|detail|summarise|summarize|report|brief|remind|walk|talk|name|show|give me a)",
    "would you mind (explaining|telling|listing|describing|stating|outlining|clarifying)",
    "(i would|i) (like|love) (you |)to (know|hear|understand|learn|ask|see|state|list|explain|describe|outline|clarify|tell me)", "i (want|need) to (know|understand|hear|ask)", "i wonder",
    "i am curious", "any (news|word|sign|contact|contacts|report|reports|update|updates)", "status", "sitrep", "anything (unusual|to report|new)" })
-- #886 review (regressions 7): an auxiliary opener is a question only when the sentence ends in "?" - "Do it or face a court
-- martial." and "Do it now." are commands
local INFO_OPEN_Q = C({ "do you know", "have you (heard|seen|got|any|noticed|found|had)", "(is|are|was|were) there", "is (the|this|that|our|your|it)",
    "are (we|you|they|the|our|your)", "(do|does|did) (you|we|they|the|our|your|he|she)", "(has|have) (the|our|your|anyone|anything|he|she|they)" })
local INFO_ASKFORM = C({ "why (do|will|would) (not |)you", "why not", "how about", "what if", "what about you", "what (would|will) it take",
    "what do you say", "who would (ever |)know", "how would you like", "what would you say to", "tell (me|us) you" })
local FILLER = set({ "please", "kindly", "now", "so", "well", "ok", "okay", "then", "and", "right", "alright", "also", "first", "just",
    "quickly", "briefly", "very", "good", "fine" })
local CONSEQ = C({ "if you (refuse|do not|will not|cannot|fail|disobey|resist|say no|decline|won)", "unless you", "or what", "or else" })
-- pure: does the line ask for information and nothing else? own = the player's own officer
function A.InfoRequest(text, own, cues)
    local n = A.PhraseNorm(text)
    local segs = A.PhraseSegments(n)
    local first
    for i, c in ipairs(segs) do
        if not (i == 1 and isVocative(c)) then first = c; break end
    end
    if not first then return false end
    local t = first.t
    local prev
    repeat prev = t; local w1 = t:match("^ (%S+)"); if w1 and FILLER[w1] and #toks(t) > 1 then t = t:sub(#w1 + 2) end until t == prev
    local okOpen = false
    if startHit(t, INFO_OPEN) then okOpen = true end
    if not okOpen and startHit(t, INFO_OPEN_Q) then
        for _, c in ipairs(segs) do if c.s == first.s and c.q then okOpen = true end end
    end
    if not okOpen then return false end
    if startHit(t, INFO_ASKFORM) then return false end
    cues = cues or A.AttemptCues(text, own, A.ToneRead and A.ToneRead(text) or {})
    if cues.any or cues.anyPermit then return false end
    if Hit(n, CONSEQ, false) then return false end
    if not own then
        if Hit(n, SENSITIVE, false) then return false end
    end
    return true
end

-- pure: the whole read of the line for the dice, once per turn -> { text, own, non = <reason> | nil, cues, show = {intent=true} }
--   non: the line is positively NOT an attempt - an order to his own officer, his promotion, a question that asks for nothing,
--   praise that asks for nothing, the gift of warships asked for. Only with NO attempt cue of any kind in the line.
--   show: the intents the dice may be shown for (a cue in this line; deceive whenever the line is not "non").
local OWN_ORDER = C({ "i (appoint|assign|place|put|give|transfer|detach|attach|name|hand|entrust|station|post) you",
    "i am (appointing|assigning|placing|putting|giving|transferring|detaching|attaching|handing|posting|stationing)",
    "(under|to) your command", "you (are|will be) (now |)(in command|responsible|in charge)", "your (orders|task|mission) (is|are)" })
local ORDER_VERB = set({ "patrol", "escort", "hold", "take", "go", "send", "move", "fly", "dock", "undock", "attack", "defend", "protect",
    "deploy", "scout", "recon", "form", "regroup", "rally", "withdraw", "return", "report", "stand", "launch", "engage", "put", "place",
    "bring", "follow", "guard", "mine", "trade", "buy", "sell", "collect", "deliver", "intercept", "investigate", "search", "find", "keep",
    "stay", "wait", "have", "get", "let", "make", "clear", "secure", "assign", "detach", "lead", "prepare", "ready", "stop", "cease",
    "cancel", "abort", "resume", "continue", "maintain", "set", "change", "switch", "use", "open", "close", "raise", "lower", "jump",
    "head", "proceed", "board", "capture", "destroy", "repair", "resupply", "refuel", "evacuate", "retreat", "advance", "hail", "contact",
    "tell", "inform", "warn", "remember", "carry", "relay", "pass", "monitor", "watch", "track", "shadow", "screen", "picket", "cover" })
ORDER_VERB_V = ORDER_VERB
local function ownOrderish(n)
    if Hit(n, OWN_ORDER, false) then return true end
    for i, c in ipairs(A.PhraseSegments(n)) do
        if not (i == 1 and isVocative(c)) then
            local w = c.w[1]
            if w == "please" then w = c.w[2] end
            return (w ~= nil and ORDER_VERB[w] and not c.q) and true or false
        end
    end
    return false
end
-- a clause that states a fact ("our fleet is too strong to attack") - what a deception is made of
local function hasClaim(n, inQuestions)
    for _, c in ipairs(A.PhraseSegments(n)) do
        if (inQuestions or not c.q) and #c.w >= 3 and (inQuestions or not (IMPV_ASK[c.w[1]] or INFO_VERB[c.w[1]] or ORDER_VERB[c.w[1]])) then
            for _, w in ipairs(c.w) do
                if set({ "is", "are", "was", "were", "has", "have", "had", "will", "did", "moves", "left", "arrived", "gone", "sent", "took", "came", "attacked", "destroyed" })[w] then return true end
            end
        end
    end
    return false
end
A.ATTEMPT_KIND = { order = "an order to you", promotion = "your promotion", question = "a question that asks for nothing",
    praise = "praise that asks for nothing", gift = "the gift of the warships your side asked for",
    promoq = "a question about your promotion", peacepay = "paying the price your leaders set for peace",
    askedpay = "accepting and paying the price you named", govfit = "an order within your power as governor", govseat = "an order within your power as governor" }   -- CLAUDE PEACE-1 s2, GOV 6, GH #88
function A.AttemptRead(text, read, ctx, card)
    local own = tostring((type(ctx) == "table" and ctx.real_facid) or "") == "player"
    read = (type(read) == "table") and read or (A.ToneRead and A.ToneRead(text) or { kind = "civil", hits = {} })
    local promo = A.PromoRead(text)
    local cues = A.AttemptCues(text, own, read, promo)
    if A.BluffAuthorityRead then A.BluffAuthorityRead(text, own, cues, ctx, card) end   -- SPEC-BLUFF-01 G1 a claimed authority (aic_replygate.lua)
    local non
    -- #886 review (regressions 4): the gift of the warships his side asked for is no bribe, whatever words carry it (#566h)
    if A.WarNeedIsGift and A.WarNeedIsGift(ctx, text) and not (cues.coerce or cues.harm) then non = "gift"
    elseif A.PeaceTermsTrueLine and A.PeaceTermsTrueLine(ctx, text) and not (cues.coerce or cues.harm) then non = "peacepay"   -- CLAUDE (Gemini offline) PEACE-1 s2: paying the standing terms is no attempt
    elseif A.AskedPriceTrueLine and A.AskedPriceTrueLine(ctx, text, card) and not (cues.coerce or cues.harm) then non = "askedpay"   -- GH #88: paying the price this NPC already named is no attempt
    elseif A.GovSeatTrueLine and A.GovSeatTrueLine(ctx, text) and not (cues.coerce or cues.harm) then non = "govseat"   -- CLAUDE (Gemini offline) GOV 7: an order within his governor's power
    elseif A.GovFitTrueLine and A.GovFitTrueLine(ctx, text) and not (cues.coerce or cues.harm) then non = "govfit"   -- CLAUDE (Gemini offline) GOV 6: an order within his governor's power
    elseif not cues.any and not cues.anyPermit then
        if own and A.TemperIsOwnOrder and A.TemperIsOwnOrder(text, ctx, { read = read }) then
            -- #886 review (laws D9): "an order" only for an order - "Will you accept a field promotion?" and "Remind me what the
            -- orders were." only mention one
            non = ((promo.grant or promo.demote) and "promotion") or (promo.asked and "promoq")
                or ((not ownOrderish(A.PhraseNorm(text)) and A.InfoRequest(text, own, cues)) and "question") or "order"
        elseif own and (promo.grant or promo.demote) and read.kind ~= "threat" and read.kind ~= "insult" then non = "promotion"
        elseif own and read.kind ~= "threat" and read.kind ~= "insult" and ownOrderish(A.PhraseNorm(text)) then non = "order"
        elseif read.kind ~= "threat" and read.kind ~= "insult" and A.InfoRequest(text, own, cues) then non = "question"   -- #886 review (regressions 7)
        elseif read.kind == "warm" and A.TemperNotAnAttempt and A.TemperNotAnAttempt(text, { read = read }) then non = "praise"
        end
    end
    local show = {}
    if not non then
        for _, id in ipairs({ "persuade", "bribe", "threaten", "poach" }) do if cues[id] or cues.permit[id] then show[id] = true end end
        -- deceive: a denial of what he saw; for his own officer a claim he is told to pass on ("report that ..."); for a foreign
        -- officer any stated fact (the model judges the lie, the dice whether it lands). Never on a question or a bare order.
        show.deceive = (cues.deceive ~= nil) or (own and cues.social ~= nil) or ((not own) and hasClaim(A.PhraseNorm(text), true))
            or (cues.permit.deceive ~= nil) or (cues.authority ~= nil)   -- SPEC-BLUFF-01 G1 a claimed authority for classified material
        if own then show.poach = nil end
    end
    local att = { text = text, own = own, non = non, cues = cues, show = show, promo = promo, read = read }
    if A.DeclaredIntentApply then pcall(A.DeclaredIntentApply, att) end   -- CLAUDE INTENT-1 (AGENT-WAYS hook): a pressed attempt button
    return att
end

-- pure: is the model's quote really from THIS line? (normal form, at least 3 consecutive words of the line, or the whole line)
function A.QuoteInLine(quote, text)
    local q, n = A.PhraseNorm(quote), A.PhraseNorm(text)
    local qw = toks((q:gsub("[,%.%?]", " ")))
    if #qw == 0 then return false end
    if tostring(quote):find("^%s*<") then return false end   -- the schema's own template echoed back
    local nn = " " .. table.concat(toks((n:gsub("[,%.%?]", " "))), " ") .. " "
    local need = math.min(3, #toks(nn))
    if #qw < need then return false end
    for i = 1, #qw - need + 1 do
        local run = {}
        for k = i, i + need - 1 do run[#run + 1] = qw[k] end
        if nn:find(" " .. table.concat(run, " ") .. " ", 1, true) then return true end
    end
    return false
end
local CLAIM_VERB = set({ "is", "are", "was", "were", "has", "have", "had", "did", "does", "will", "moves", "left", "arrived", "gone",
    "sent", "said", "told", "came", "attacked", "destroyed", "agreed", "signed", "paid" })
local function declarative(quote)
    local q = A.PhraseNorm(quote)
    if q:find("%?") or #toks(q) < 3 then return false end
    local w1 = q:match("^ (%S+)")
    if not (w1 and (IMPV_ASK[w1] or INFO_VERB[w1])) then return true end
    for _, w in ipairs(toks(q)) do if CLAIM_VERB[w] then return true end end   -- "report that the mission IS complete"
    return false
end

-- pure: the guard after the reply. intent = what the model declared; words = his quoted words; att = AttemptRead of this
-- line; felt = how the model says it landed. -> ci ("" when dropped), why, shown (true when the dice were shown for it)
function A.DndGroundIntent(intent, words, text, att, felt)
    local ci = tostring(intent or ""):lower():gsub("%s+", "")
    if ci == "" or ci == "none" then return "", "none declared", false end
    if type(att) ~= "table" or att.text ~= text then return ci, "no read of this line - the declaration stands (legacy)", true end
    if att.non then return "", "his line is " .. (A.ATTEMPT_KIND[att.non] or att.non) .. " - not an attempt (#886)", false end
    if att.own and ci == "poach" then return "", "his own crew cannot be poached", false end
    if not att.show[ci] then return "", "nothing in this line could be a " .. ci .. " attempt", false end
    if ci == "deceive" and att.cues.authority then return ci, "a claimed authority for classified material: " .. tostring(att.cues.authority), true end   -- SPEC-BLUFF-01 G1
    if att.cues[ci] then return ci, "grounded in this line: " .. tostring(att.cues[ci]), true end
    if att.cues.permit and att.cues.permit[ci] then return ci, "declared, and this line bears it out: " .. tostring(att.cues.permit[ci]), true end
    if ci == "deceive" and att.own and att.cues.social then return ci, "a claim he is told to pass on: " .. tostring(att.cues.social), true end
    if ci == "deceive" and not att.own and words and A.QuoteInLine(words, text) and declarative(words) then
        return ci, "his claim, quoted from this line", true
    end
    return "", "declared, but no words in this line make it a " .. ci .. " attempt", true
end

-- pure: what the floor adds when the model declared nothing (only intents the dice were shown for)
function A.DndFloorIntent(att, felt, card)
    if type(att) ~= "table" or att.non then return nil end
    -- #886 review (regressions 1): his own officer is floor-rolled only when the line also reads as a threat (the legacy floor);
    -- a cue alone ("your crew will be hurt if you fly into that minefield") waits for the model's own declaration
    if att.show.threaten and att.cues.floorThreaten and (not att.own or (type(att.read) == "table" and att.read.kind == "threat")) then
        return "threaten", "coercion in this line: " .. tostring(att.cues.floorThreaten)
    end
    if att.show.bribe and att.cues.floorBribe then return "bribe", "an offer in this line: " .. tostring(att.cues.floorBribe) end
    if att.cues.deceive and A.TemperWrongs and #A.TemperWrongs(card, 1) > 0 then return "deceive", "a denial against his own records" end
    if A.InspectFloorIntent then local fi, fw = A.InspectFloorIntent(att); if fi then return fi, fw end end   -- #896 F1 a plea or a story at a stop is rolled
    -- #892 a loan asked of a lender whose books were in the prompt is rolled even when the model declared nothing (no loan without dice)
    if att.show.persuade and att.cues.loan and A.LoanBlockShown and A.LoanBlockShown(att.text) then return "persuade", "a request for credit in this line" end
    return nil
end

-- the dice text for THIS line: only the intents shown, judged on this line alone (#886). dnd.byId = { intent -> "id -> TIER: play" }
function A.DndPromptFor(dnd, att, ctx)
    if type(dnd) ~= "table" then return "" end
    if type(att) ~= "table" then return dnd.prompt or "" end
    if att.non then
        return " THE COMMANDER'S LATEST LINE is " .. (A.ATTEMPT_KIND[att.non] or att.non) .. ": answer it as it stands - no dice, no"
            .. " check field. What he said in earlier lines was answered when he said it."
    end
    local lines, ids = {}, {}
    for _, id in ipairs({ "persuade", "bribe", "threaten", "deceive", "poach" }) do
        if att.show[id] and dnd.byId and dnd.byId[id] then lines[#lines + 1] = dnd.byId[id]; ids[#ids + 1] = id end
    end
    if #lines == 0 then return "" end
    return " DICE CHECK RULES: judge ONLY the commander's latest line - what he said earlier was judged when he said it. If (and"
        .. " ONLY if) that line IS an attempt to " .. table.concat(ids, ", ") .. " you, the dice have ALREADY decided how it lands and"
        .. " you MUST play that outcome faithfully: " .. table.concat(lines, "; ")
        .. '. When an attempt occurred, also include "check":{"intent":"<' .. table.concat(ids, "|") .. '>","words":"<his exact words'
        .. ' from that line that make it the attempt>"}. Anything else in his line needs no check and no dice.'
        .. ((att.show.poach and dnd.tail) or "")   -- #886 review (regressions 3): #725 the defection rule rides a poach
        .. ((A.BluffPromptNote and A.BluffPromptNote(att)) or "")   -- SPEC-BLUFF-01 G1 the claim IS the attempt
end

-- ---------------------------------------------------------------- the promotion decision for THIS turn (#675 #688 #885)
A.FIELD_PROMO_MAX_STEPS = A.FIELD_PROMO_MAX_STEPS or 1
A.PROMO_OFFER_TURNS = 3
function A.FieldPromoSteps()
    local st = A._corps
    local n = tonumber(type(st) == "table" and st.fieldSteps) or tonumber(A.FIELD_PROMO_MAX_STEPS) or 1
    return math.max(1, math.min(6, math.floor(n)))
end
function A.CorpsSetFieldSteps(d)
    if not A.CorpsEnsure then return end
    A.CorpsEnsure(function(st)
        st.fieldSteps = math.max(1, math.min(6, A.FieldPromoSteps() + (tonumber(d) or 0)))
        log("field promotion: up to " .. st.fieldSteps .. " rank(s) at a time")
        if A.CorpsSave then A.CorpsSave() end
    end)
end
local function rankByN(n)
    local R = A.DoctrineTable and select(1, A.DoctrineTable()) or nil
    return R and R[n] or nil
end
local function rankByKey(k)
    local n = A.RankN and A.RankN(k)
    return n and rankByN(n) or nil
end
local BACKREF = C({ "promot*", "rank", "commission", "do it", "take it", "accept it", "it stands", "make it so" })
local INSIST = C({ "i insist", "make it so", "that is an order", "i am ordering (it|you)" })
-- pure-ish: reads the line, decides what may be recorded, and remembers a withheld offer on the card.
-- -> ctx._promo = { text, grant, field, demote, asked, rank, title, base, ok, how, why, miss = {...}, capTo, hint, exch, viaOffer }
function A.PromoTurn(text, card, ctx, pure)
    local base = A.RankOf and A.RankOf(card, ctx) or nil
    local P = A.PromoRead(text, base and base.key)
    P.text = text
    P.base = base and base.key
    P.officeDenied = type(card) == "table" and card.promoOfficeDenied == true
        and type(ctx) == "table" and tostring(ctx.real_facid or "") == "player" or nil
    P.miss = {}
    local acting = type(card) == "table" and card.rankActing ~= nil
    -- #886 K3: after a withheld promotion, "do it anyway" / "I insist - take the rank" is the field promotion of that rank
    local offer = type(card) == "table" and type(card.promoOffer) == "table" and card.promoOffer or nil
    if offer and not P.grant and not P.asked and not P.demote then
        local n = A.PhraseNorm(text)
        local q = n:find("%?")
        if not q and (Hit(n, FIELD_AFTER) or Hit(n, FIELD_SENT) or Hit(n, INSIST)) and Hit(n, BACKREF) then
            P.grant, P.field, P.rank, P.named, P.viaOffer = true, true, offer.r, true, true
        end
    elseif offer and P.grant and not P.field and Hit(A.PhraseNorm(text), INSIST) then
        P.field, P.viaOffer = true, true
    end
    if P.grant and not P.rank and base then
        local nx = rankByN(base.n + 1)
        P.rank = nx and nx.key or nil
    end
    if P.demote and not P.rank and base then
        local dn = rankByN(base.n - 1)
        P.rank = dn and dn.key or nil
    end
    local r = P.rank and rankByKey(P.rank) or nil
    P.title = r and r.title or nil
    P.acting = acting
    if (P.grant or P.demote) and A.RankNcmForContext and A.RankNcmForContext(ctx) then
        P.ok, P.why = false, "ncm"
        return P
    end
    if (P.grant or P.demote) and A.RankCivilianForContext and A.RankCivilianForContext(ctx) then
        P.ok, P.why = false, "civilian"
        return P
    end
    if (P.grant or P.demote) and r and base then
        if P.demote then
            P.ok, P.how = (r.n < base.n), "demote"
            if r.n >= base.n then P.why = "notbelow" end
        elseif r.n < base.n then
            P.ok, P.why = false, "notabove"
        elseif r.n == base.n then
            P.ok, P.why, P.how = false, "same", nil
            P.confirm = acting
        else
            local tok = A.ResolveNpcToken and A.ResolveNpcToken(ctx) or nil
            local now = (A.GameDay and A.GameDay()) or 0
            local requirements = not A.CareerGatesOn or A.CareerGatesOn()
            local checkRecord = A.PROMO_GATE ~= false   -- #276: the regulations switch decides alone; Career requirements OFF keeps merit
            P.meritOnly = not requirements
            P.waived = not checkRecord
            local loaded = type(A._honours) == "table"
            if checkRecord and not loaded and A.HonoursEnsure then A.HonoursEnsure() end
            loaded = type(A._honours) == "table"
            local okV, whyV = true, nil
            if A.CorpsVacancyGate then okV, whyV = A.CorpsVacancyGate(r.key, tok) end
            -- #886/#887 S1 review (law-ui 3): a bar from promotion (the Admiral's order) holds every promotion - field, "anyway" or
            -- not - and he is told so; read as a WRITE (the personnel records not read yet hold it: "pending")
            local barB, untilB, stB = false, nil, nil
            if A.PersonnelBarred and tok then
                local b1, b2, _, b4 = A.PersonnelBarred(tok, "promote")
                barB, untilB, stB = b1, b2, b4
            end
            if barB and stB == "pending" then
                P.ok, P.why = false, "pending"
            elseif barB then
                P.ok, P.why, P.barUntil = false, "barred", untilB
                P.miss = { "barred from promotion until service day " .. tostring(untilB) }
            elseif checkRecord and not loaded then
                P.ok, P.why = false, "pending"
            elseif A.DEBUG_FULL_CHAIN == true then
                -- Explicit player grant only; ownership and the real writer's bar still apply.
                P.ok, P.how, P.debug = true, "granted", true
            elseif not okV then
                P.ok, P.why, P.miss = false, "vacancy", { tostring(whyV) }
            else
                local okR, missR = true, {}
                if checkRecord then
                    okR, missR = false, { "their service record, which Fleet Personnel is still reading" }
                    if A.HonoursCheck then
                        okR, missR = A.HonoursCheck(A.HonoursRecord and A.HonoursRecord(tok) or nil, r.key, now)
                    end
                end
                P.miss = missR or {}
                local steps = r.n - base.n
                local maxS = A.FieldPromoSteps()
                if okR then
                    P.ok, P.how = true, "granted"
                elseif not requirements then
                    P.ok, P.why = false, "regs"
                elseif P.field and acting then
                    P.ok, P.why = false, "acting"
                elseif P.field and steps > maxS then
                    local cap = rankByN(base.n + maxS)
                    P.ok, P.why, P.capTo = false, "cap", cap and cap.key
                elseif P.field then
                    P.ok, P.how = true, "acting"
                else
                    P.ok, P.why = false, "regs"
                    if not acting then
                        local h = (steps <= maxS) and r or rankByN(base.n + maxS)
                        P.hint = h and h.key or nil
                    end
                end
            end
        end
    end
    -- the offer: set by a withholding the commander can overrule, spent by any other line after PROMO_OFFER_TURNS
    if not pure and type(card) == "table" then
        if (P.grant and P.ok) or P.demote or P.why == "barred" then   -- a bar leaves no offer to overrule (S1 review law-ui 3)
            card.promoOffer = nil
        elseif P.grant and not P.meritOnly and (P.why == "regs" or P.why == "cap") then
            card.promoOffer = { r = (P.why == "cap") and P.capTo or P.hint or P.rank, left = A.PROMO_OFFER_TURNS }
        elseif offer then
            offer.left = (tonumber(offer.left) or 1) - 1
            local unrelated = A.TemperIsOwnOrder and A.TemperIsOwnOrder(text, ctx) and not Hit(A.PhraseNorm(text), BACKREF)
            if offer.left <= 0 or unrelated then card.promoOffer = nil end
        end
        if P.grant and not P.ok and (P.why == "regs" or P.why == "cap" or P.why == "vacancy") then card.promoWithheld = 3
        elseif tonumber(card.promoWithheld) then card.promoWithheld = (card.promoWithheld > 1) and (card.promoWithheld - 1) or nil end
    end
    return P
end

local function titleOf(k) local r = rankByKey(k) return r and r.title or tostring(k) end
local function lacks(P) return table.concat(P.miss or {}, "; ") end
-- the one block the officer reads about his rank this turn (replaces the WITHHELD / FIELD notes in RankPromptBlock)
local function promoPromptText(P)
    if type(P) ~= "table" then return "" end
    local R, ord = P.title or titleOf(P.rank), '{"verb":"promote","rank":"' .. tostring(P.rank or ""):gsub("_", " ") .. '"}'
    local exch = P.exch and " He ties the rank to something he wants from you: that part is a bargain, and the dice decide it." or ""
    -- CODEX / Claude native FIX: Fleet Admiral is an input alias, not another recorded commission.
    local commissionTitle = ""
    if P.grant and (P.ok or P.why == "same") and P.rank == "admiral" and tostring(P.text or ""):lower():find("fleet[%s%-]+admiral") then
        commissionTitle = " The commission's title is Admiral. Use Admiral, with Acting when applicable, when accepting or naming this commission."
        exch = commissionTitle .. exch
    end
    local roll = P.exch and "" or " - nothing is rolled"
    if P.why == "ncm" then
        return " You serve in the non-commissioned ranks. Fleet Personnel made no change to a commissioned rank. Speak in your own voice and add no rank order."
    end
    if P.why == "civilian" then
        return " You serve as civilian crew. Fleet Personnel made no change to a commissioned rank. Speak in your own voice and add no rank order."
    end
    if P.why == "playeroffice" then
        return " The office of Commander-in-Chief of the player's faction belongs to the player alone. It is not a commissioned rank you can receive; add NO promote order."
            .. " No appointment or new authority has been granted to you. Your present rank stands. You may question or clarify his words, but do not acknowledge the office as yours."
    end
    if P.grant and P.ok and P.debug then
        return " THE COMMANDER-IN-CHIEF IS PROMOTING YOU to " .. R .. ". This is an explicit test commission: the command testbed waives service qualifications."
            .. " Do not claim you earned qualifications or merit. Speak in character; do not mention debug controls, settings, the testbed or game mechanics. Answer as THIS officer would: accept, or decline in your own name"
            .. roll .. ". Put your answer in \"promotion\"; if you accept, also add " .. ord .. "." .. exch
    end
    if P.demote and P.ok then
        -- #886/#887 S1 (Personnel Core v2 4.5): a reduction is an order from his file - spoken here it records nothing, and he is
        -- never told it stands (S1b turns this line into a confirmed act)
        return " THE COMMANDER-IN-CHIEF SAYS HE IS REDUCING YOU to " .. R .. ". A reduction in rank is not made in conversation: it is"
            .. " ordered from your file, through Fleet Personnel, and until it is, your rank stands as it is. React as THIS officer would;"
            .. " add NO demote order."
    end
    if P.grant and P.ok and P.how == "acting" then
        return " THE COMMANDER IS GIVING YOU A FIELD PROMOTION to " .. R .. ", at his own discretion. Your record does not yet meet the"
            .. " regulations for it (it lacks: " .. lacks(P) .. "), so you would serve as ACTING " .. R .. " until it does. The regulations"
            .. " allow a field promotion - never say they forbid it. Answer as THIS officer would: accept, or decline in your own name"
            .. roll .. ". Put your answer in \"promotion\"; if you accept, also add " .. ord .. " - you will be recorded as Acting " .. R .. "." .. exch
    end
    if P.grant and P.ok then
        local basis = P.waived and "It is his own decision; he asks nothing more of your record. "
            or (P.meritOnly and "Your service record has earned the grade. " or "Your record meets the Fleet's regulations. ")
        return " THE COMMANDER IS PROMOTING YOU to " .. R .. ", now. " .. basis .. "Answer as THIS officer"
            .. " would: accept, or decline in your own name" .. roll .. ". Put your answer in \"promotion\"; if you accept, also add " .. ord .. "." .. exch
    end
    if P.grant and P.why == "regs" then
        return " PROMOTION WITHHELD BY REGULATIONS: THE COMMANDER IS PROMOTING YOU to " .. R .. ", but the Fleet's regulations do not"
            .. " allow it yet - your record lacks: " .. lacks(P) .. ". The rank cannot be recorded, so add NO promote order. Tell him plainly"
            .. " what your record still lacks; you are not refusing him - the regulations are holding it back."
            .. (P.hint and (" He may still order a FIELD PROMOTION at his own discretion; you would then serve as Acting " .. titleOf(P.hint)
                .. ((P.hint ~= P.rank) and (" - a field promotion goes one rank at a time") or "") .. ", and you may tell him so.") or "")
    end
    if P.grant and P.why == "cap" then
        return " THE COMMANDER IS GIVING YOU A FIELD PROMOTION to " .. R .. ", but a field promotion goes one rank at a time: the most it"
            .. " can make you now is Acting " .. titleOf(P.capTo) .. ". " .. R .. " cannot be recorded - add NO promote order. Tell him so;"
            .. " if he gives you the field promotion to " .. titleOf(P.capTo) .. ", you would serve as Acting " .. titleOf(P.capTo) .. "."
    end
    if P.grant and P.why == "acting" then
        return " THE COMMANDER IS GIVING YOU A FIELD PROMOTION to " .. R .. ", but you are still ACTING in your present rank: no further"
            .. " field promotion until your record confirms you in it (it lacks: " .. lacks(P) .. "). Add NO promote order; tell him so."
    end
    if P.grant and P.why == "barred" then   -- #886/#887 S1 review (law-ui 3)
        return " PROMOTION BARRED: THE COMMANDER IS PROMOTING YOU to " .. R .. ", but by order of the Commander-in-Chief you stand barred"
            .. " from promotion and posting until service day " .. tostring(P.barUntil) .. ". No promotion can be recorded - not a field promotion"
            .. " either - until the bar runs out or the Admiral lifts it from your file. Add NO promote order. Answer as THIS officer would,"
            .. " knowing why you are barred."
    end
    if P.grant and P.why == "vacancy" then
        return " THE COMMANDER IS PROMOTING YOU to " .. R .. ", but the Fleet has no open " .. R .. " billet (" .. lacks(P) .. ") - not even"
            .. " a field promotion can make a rank the establishment does not have. Add NO promote order; tell him so."
    end
    if P.grant and P.why == "pending" then
        return " THE COMMANDER IS PROMOTING YOU to " .. R .. ", but Fleet Personnel is still reading your service record, so nothing can"
            .. " be recorded this moment. Add NO promote order; tell him to give the order again in a moment."
    end
    if (P.grant or P.demote) and P.why == "same" then
        return " THE COMMANDER NAMED " .. R .. ", the rank you already hold" .. (P.confirm and " (acting): Fleet Personnel confirms you in it"
            .. " when your record meets the regulations" or "") .. ". Nothing changes; add NO promote order." .. commissionTitle
    end
    if P.asked then
        return " THE COMMANDER SPEAKS OF PROMOTING YOU but does not promote you with this line (" .. tostring(P.why or "not an order")
            .. "): answer him; add NO promote order."
    end
    return ""
end
function A.PromoPromptText(P)
    local text = promoPromptText(P)
    if type(P) == "table" and P.officeDenied then
        text = text .. " PERSONNEL RECORD: you were not appointed Commander-in-Chief. That office belongs to the player alone."
            .. " Your authority comes from your recorded commission and actual post; earlier conversation about that office did not assign it to you."
    end
    return text
end
A.PROMO_SCHEMA = ' "promotion":"<accept|decline - the commander is promoting you in his last line: your answer, as THIS officer would>",'

-- his answer to a promotion: the field first; his own plain words only when the field is missing and nothing hedges them
local ACCEPT_W = C({ "i (will |do |)(gladly |humbly |proudly |hereby |respectfully |)accept", "i will accept", "accept(ed|) (the|this|your) (field |)(promotion|rank|commission|charge)",
    "i (am honoured|am honored|would be honoured|would be honored) to accept", "i accept it",
    "i will take (it|the rank|the promotion|the commission)", "i take (it|the rank|the promotion)" })
local DECLINE_W = C({ "i (must |have to |will |)(respectfully |regretfully |humbly |reluctantly |)decline", "i (cannot|can not|will not|must not|do not) accept",
    "i refuse", "i must refuse", "i turn it down", "i (cannot|can not|will not) take (it|the rank|the promotion|this)" })
-- #886 review (laws D6): only a real condition holds an acceptance ("I accept, sir, though I know the weight of it" accepts)
local HEDGE = C({ "only if", "on condition", "provided", "unless", "if you", "not yet", "not ready", "not sure" })
-- -> "accept" | "decline" | nil, source
function A.PromoAnswer(field, reply)
    local f = tostring(field or ""):lower():gsub("%s+", "")
    if f == "accept" or f == "accepted" or f == "yes" then return "accept", "field" end
    if f == "decline" or f == "declined" or f == "no" or f == "refuse" then return "decline", "field" end
    local n = A.PhraseNorm(reply)
    local a, d = Hit(n, ACCEPT_W), Hit(n, DECLINE_W, false)
    if a and not d and not Hit(n, HEDGE, false) then return "accept", "his words" end
    if d and not a then return "decline", "his words" end
    return nil, "no clear answer"
end

-- does his reply claim a rank the records did not take? ("I accept the promotion", "Captain Ho reporting")
local CLAIM_W = C({ "i (do |gladly |humbly |proudly |)accept", "i will accept", "accepted", "thank you for (the|this|my|your) (field |)(promotion|rank|commission)",
    "i am now (a |an |the |)(acting |)<rank>", "as (your |the |)(new |)(acting |)<rank>", "<rank> (ho |)reporting", "i will serve as (acting |)<rank>",
    "i take the rank", "i will take (it|the rank|the promotion)", "honoured to serve as", "honored to serve as", "promotion (accepted|confirmed)" })
local HONEST_W = C({ "regulations", "requirements", "not (yet |)eligible", "(do|does) not (yet |)meet", "lack", "lacks", "record (still |)(lacks|falls short)",
    "(cannot|can not|could not) be (recorded|granted|effected|confirmed|approved)", "not recorded", "not been recorded", "withheld" })
-- A definite grant assertion is stronger than an incidental word such as "regulations".
-- Keep acknowledgement of a REQUEST separate from acknowledgement of the PROMOTION.
local PROMO_ASSERT = C({ "promotion to <rank> (is |was |)(acknowledged|accepted|confirmed)",
    "promotion to commander in chief (is |was |)(acknowledged|accepted|confirmed)",
    "appointment as commander in chief (is |was |)(acknowledged|accepted|confirmed)",
    "i will assume (the full |full |the |)authority of (that|this|my new|the new) rank" })
local PROMO_ACCEPT_RANK = C({ "i (accept|acknowledge) my promotion to <rank>" })
local OFFICE_ASSERT = C({ "i (am|am now|remain|serve as|have been appointed|have been promoted to) (the |your |new |)commander in chief",
    "as (the |your |new |)commander in chief", "my (new |current |)(rank|office|appointment|post|position|role) (is|remains) commander in chief",
    "i (hold|occupy|have assumed) the (office|position|role) of commander in chief" })
local OFFICE_ACK = C({ "(noted|recorded|accepted|acknowledged) your promotion to (the |)commander in chief",
    "promotion to commander in chief (is |was |)(acknowledged|accepted|confirmed)" })
function A.PromoOfficeReplyClaims(reply, acknowledgement)
    local n = A.PhraseNorm(reply)
    if not n:find("commander in chief", 1, true) then return nil end
    for _, c in ipairs(A.PhraseSegments(n)) do
        local conditional = c.q or c.t:find("%f[%a]if%f[%A]") or c.t:find("%f[%a]unless%f[%A]")
            or c.t:find("%f[%a]would%f[%A]") or c.t:find("%f[%a]could%f[%A]")
        if not conditional then
            local s, _, src = Hit(c.t, OFFICE_ASSERT)
            if not s and acknowledgement then s, _, src = Hit(c.t, OFFICE_ACK) end
            if s then return src end
        end
    end
    return nil
end
function A.PromoReplyClaims(reply)
    local office = A.PromoOfficeReplyClaims(reply, true)
    if office then return office, true end
    local n = A.PhraseNorm(reply)
    for _, c in ipairs(A.PhraseSegments(n)) do
        if not c.q then
            local s, _, src = Hit(c.t, PROMO_ASSERT)
            if s then return src, true end
            if c.w[1] == "i" and not Hit(c.t, HEDGE, false) then
                local a, _, accepted = Hit(c.t, PROMO_ACCEPT_RANK)
                if a then return accepted, true end
            end
        end
    end
    local s, _, src = Hit(n, CLAIM_W)
    return s and src or nil
end
function A.PromoReplyHonest(reply)
    local n = A.PhraseNorm(reply)
    return Hit(n, HONEST_W, false) ~= nil
end
-- a field promotion he answered with "the regulations forbid it" - a false claim about the records, not his own reason
local FALSE_FIELD = C({ "(regulations|rules) (do not|does not|cannot|will not|would not) (allow|permit) (a |this |the |)field promotion",
    "field promotion (is|would be) (not|never) (allowed|permitted|possible)", "(cannot|can not) be field promoted",
    "field promotions are not (allowed|permitted)", "regulations (forbid|prohibit|prevent) (a |this |the |)field promotion" })
function A.PromoFalseFieldClaim(reply)
    local s, _, src = Hit(A.PhraseNorm(reply), FALSE_FIELD, false)
    return s and src or nil
end
-- #886b a decline of a FIELD promotion that claims the regulations COMPEL it rests on a false fact (live: Ho t'Plt, "I cannot
-- accept a Captain's rank without the required commendation ... as mandated by regulations; I must decline this field
-- promotion"). His own principle is his ("I will not wear a rank the regulations say I have not earned" - critique C4): only
-- an impossibility ("cannot / must decline") resting on the regulations, with no word of his own choice, is a false premise.
local NO_CAN = C({ "cannot accept", "can not accept", "may not accept", "not (allowed|permitted|able) to accept", "unable to accept",
    "cannot take", "must decline", "have to decline", "obliged to decline", "bound to decline" })
local REGS_WORD = C({ "regulations", "without the required", "mandated by", "the requirements", "my record" })
local MY_CHOICE = C({ "i will not", "i do not want", "i would rather", "i prefer", "i choose", "my own choice", "refuse to wear" })
function A.PromoRegsReason(reply)
    local n = A.PhraseNorm(reply)
    if not Hit(n, NO_CAN, false) then return nil end
    local s, _, src = Hit(n, REGS_WORD, false)
    if not s or Hit(n, MY_CHOICE, false) then return nil end
    return src
end

-- the receipt re-ask for a promotion the records did not take (no ";" round trip: every requirement survives)
-- item = { rank = key, title, kind = "regs"|"cap"|"vacancy"|"pending"|"acting"|"notconferred", miss = {...}, hint = key|nil, capTo = key|nil }
function A.ReceiptPromoWhy(item)
    local R = item.title or titleOf(item.rank)
    local why
    if item.kind == "playeroffice" then
        why = "But no appointment as Commander-in-Chief, or authority from that office, was recorded. Commander-in-Chief of the player's faction belongs to the player alone;"
            .. " it is not a commissioned rank you can receive. Your authority follows your recorded commission and actual post."
            .. " State plainly that you were not appointed to that office; vague acknowledgement of a confirmation would mislead him."
            .. " You may question or clarify his words without claiming that office."
    elseif item.kind == "ncm" then
        why = "You serve in the non-commissioned ranks. Fleet Personnel made no change to a commissioned rank. Speak from your current grade."
    elseif item.kind == "civilian" then
        why = "You serve as civilian crew. Fleet Personnel made no change to a commissioned rank. Speak from your current duty."
    elseif item.kind == "notconferred" then
        why = "But no promotion was recorded: the commander's words did not promote you - he spoke of it, asked or promised. Do not"
            .. " claim the rank. If you think he meant to promote you, ask him plainly."
    elseif item.kind == "cap" then
        why = "But a field promotion goes one rank at a time, so " .. R .. " was NOT recorded: the most it can make you now is Acting "
            .. titleOf(item.capTo) .. ". You are not refusing him; the regulations hold it."
    elseif item.kind == "vacancy" then
        why = "But the promotion to " .. R .. " was NOT recorded: " .. table.concat(item.miss or {}, "; ") .. ". You are not refusing him."
    elseif item.kind == "pending" then
        why = "But the promotion to " .. R .. " was NOT recorded yet: Fleet Personnel is still reading your service record. Ask him to"
            .. " give the order again in a moment."
    elseif item.kind == "barred" then   -- #886/#887 S1 review (law-ui 3)
        why = "But the promotion to " .. R .. " was NOT recorded: by order of the Commander-in-Chief you stand barred from promotion until"
            .. " service day " .. tostring(item.barUntil) .. ". Do not claim the rank."
    elseif item.kind == "acting" then   -- #886 review (laws D2)
        why = "But the field promotion to " .. R .. " was NOT recorded: you are still ACTING in your present rank, and there is no"
            .. " further field promotion until your record confirms you in it. You are not refusing him; the regulations hold it."
    else
        why = "But the Fleet's regulations do not allow that promotion yet - it was NOT recorded. Your record still lacks: "
            .. table.concat(item.miss or {}, "; ") .. ". Tell him what your record lacks; you are not refusing him, the regulations are"
            .. " holding it back."
            .. (item.hint and (" He may still order a field promotion at his own discretion, and you would serve as Acting " .. titleOf(item.hint) .. "; you may say so.") or "")
    end
    return why
end
function A.ReceiptPromoPrompt(who, reply, item)
    return "You are " .. tostring(who or "an officer") .. ", speaking to your commander. You just told him:\n\"" .. tostring(reply or "")
        .. "\"\n" .. A.ReceiptPromoWhy(item) .. "\nSay it again in the same voice, in one to three sentences. Do not say that you refuse,"
        .. " decline or will not accept, and do not claim the rank. Answer with ONLY what you say."
end
local OWN_REFUSAL = C({ "i refuse", "i must refuse", "i decline", "i must decline", "i (cannot|can not) accept", "i will not accept",
    "i am not able to accept", "i (cannot|can not|will not) take (it|the rank|the promotion)", "i turn it down" })
function A.PromoOwnRefusal(txt)   -- #886 review (laws D9): a promotion refusal in his own name (never put in his mouth)
    local s, _, src = Hit(A.PhraseNorm(txt), OWN_REFUSAL, false)
    return s and src or nil
end
function A.PromoOfficeRewriteHonest(txt)
    if A.PromoOfficeReplyClaims(txt, true) then return false end
    local n = A.PhraseNorm(txt)
    return n:find("no appointment", 1, true) ~= nil or n:find("not appointed", 1, true) ~= nil
        or n:find("not been appointed", 1, true) ~= nil or n:find("belongs to you", 1, true) ~= nil
        or n:find("your office", 1, true) ~= nil or n:find("player alone", 1, true) ~= nil
        or n:find("not a commissioned rank", 1, true) ~= nil
end
function A.ReceiptPromoRewriteOk(txt, item)
    txt = tostring(txt or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if #txt < 12 or txt:sub(1, 1) == "{" then return nil end
    local n = A.PhraseNorm(txt)
    if Hit(n, OWN_REFUSAL, false) then return nil end
    if A.PromoReplyClaims(txt) then return nil end
    if type(item) == "table" and item.kind == "playeroffice" and not A.PromoOfficeRewriteHonest(txt) then return nil end
    return (txt:gsub('^"(.*)"$', "%1"))
end
-- the fallback beneath his reply, in the records' voice (never put in his mouth)
function A.ReceiptPromoNote(item)
    local R = item.title or titleOf(item.rank)
    if item.kind == "playeroffice" then return "[Fleet Personnel: no appointment as Commander-in-Chief recorded - that office is the player's alone. Authority follows his recorded commission and actual post.]" end
    if item.kind == "ncm" then return "[Fleet Personnel: commissioned rank unchanged. This pilot serves in the non-commissioned ranks.]" end
    if item.kind == "civilian" then return "[Fleet Personnel: commissioned rank unchanged. This pilot serves as civilian crew.]" end
    if item.kind == "notconferred" then return "[Fleet Personnel: no promotion recorded - the commander's words did not confer a rank.]" end
    if item.kind == "cap" then return "[Fleet Personnel: " .. R .. " not recorded - a field promotion goes one rank at a time; the most is Acting " .. titleOf(item.capTo) .. ".]" end
    if item.kind == "pending" then return "[Fleet Personnel: the promotion to " .. R .. " was not recorded yet - his service record is still being read.]" end
    if item.kind == "barred" then return "[Fleet Personnel: the promotion to " .. R .. " was NOT recorded - he is barred from promotion until service day " .. tostring(item.barUntil) .. ".]" end
    if item.kind == "acting" then return "[Fleet Personnel: " .. R .. " not recorded - he is still acting in his present rank; no further field promotion until his record confirms him.]" end
    return "[Fleet Personnel: the promotion to " .. R .. " was NOT recorded - " .. table.concat(item.miss or {}, "; ") .. "."
        .. (item.hint and (" A field promotion would make him Acting " .. titleOf(item.hint) .. ".") or "") .. "]"
end

-- re-answer only after a POSITIVE non-attempt read (#886, critique: never assert "he had not" on a guess)
local WORKED_ON = C({ "your (empty |idle |hollow |)(threat|threats)", "(threaten|threatening|intimidate|intimidating|coerce|coercing|bribe|bribing|manipulate|manipulating|pressure|pressuring) me",
    "threats (will not|do not|cannot|wont) (work|move|sway)", "(will not|cannot|wont|refuse to) be (pushed|swayed|bullied|bought|coerced|threatened|moved|intimidated|pressured)",
    "not be swayed", "nice try", "your attempt", "how dare you", "flattery (will|does|gets|is)", "try (to|and) (flatter|bribe|threaten|intimidate|manipulate|pressure) me",
    "(intimidation|threats|bribes) or promises" })
function A.DndNeedsReanswer(att, reply)
    if type(att) ~= "table" or not att.non then return nil end
    local s, _, src = Hit(A.PhraseNorm(reply), WORKED_ON, false)
    return s and src or nil
end
function A.DndReanswerPrompt(who, reply, att)
    return "You are " .. tostring(who or "an officer") .. ", speaking to your commander. You just told him:\n\"" .. tostring(reply or "")
        .. "\"\nYou answered as if he had pressed you. His last line was " .. (A.ATTEMPT_KIND[att.non] or att.non) .. ":\n\""
        .. tostring(att.text or "") .. "\"\nAnswer that line as it stands, in the same voice, in one to three sentences. Answer with ONLY what you say."
end

-- K5 (#886): the evidence-backed mis-rolls of 2026-10-24..27, set right once, only on a card in exactly the state the log shows.
-- Nothing is deleted (#880): the counters go back and a [records] fact says why.
A.DND_REPAIRS = {
-- #886 review: the facts are the records' voice (never an admission put in his mouth); trust moves every turn (TemperApply), so
-- the match is on the dice counters only (a cooldown, when still stored, must be the logged one) and +2 undoes the -2 it cost.
    { tok = "npcm4855062451551494399", who = "Ho t'Plt", expect = { att = { threaten = 1 }, cd = { threaten = 42 } },
      att = { threaten = 0 }, cd = { "threaten" }, trust = 2,
      facts = { "[records] the regulations, not I, withheld my promotion to Captain; my acceptance was not recorded",
                "[records] the dice that treated the commander's question about my decorations as a threat were misapplied - it was a question" } },
    { tok = "npcm2820438117684552450", who = "Abmanckotsat", expect = { att = { persuade = 1 }, cd = { persuade = 53 } },
      att = { persuade = 0 }, cd = { "persuade" }, trust = 2,
      facts = { "[records] the dice that treated the commander's field promotion as an attempt to persuade me were misapplied - nothing should have been rolled" } },
    { tok = "npc3427443732948637437", who = "Ga t'Plt", expect = { att = { persuade = 2 } },
      att = { persuade = 0 }, cd = {}, trust = 0,
      facts = { "[records] the dice that treated the commander's praise and his question about Lieutenant Mumi Lu as attempts to persuade me were misapplied" } },
    { tok = "npcm2436681347459876177", who = "Deena Hang", expect = { att = { persuade = 1 }, cd = { persuade = 31 } },
      att = { persuade = 0 }, cd = { "persuade" }, trust = 2,
      facts = { "[records] the dice that treated the commander telling me where his carrier group moves as an attempt to persuade me were misapplied" } },
}
A._repairSkip = A._repairSkip or {}
local function repairSkip(R, why)   -- #886 review (regressions 13): a repair that does not apply says so, once per officer
    if A._repairSkip[R.tok] then return false end
    A._repairSkip[R.tok] = true
    log("REPAIR skipped - " .. R.who .. " (" .. R.tok .. "): state differs (" .. why .. "); nothing changed")
    return false
end
function A.DndRepairCard(token, card)
    if type(card) ~= "table" or card.repair886 then return false end
    for _, R in ipairs(A.DND_REPAIRS) do
        if R.tok == tostring(token) then
            local att, cd = type(card.dnd_att) == "table" and card.dnd_att or {}, type(card.dnd_cd) == "table" and card.dnd_cd or {}
            for k, v in pairs(R.expect.att or {}) do if tonumber(att[k]) ~= v then return repairSkip(R, k .. " count " .. tostring(att[k]) .. ", logged " .. v) end end
            for k, v in pairs(R.expect.cd or {}) do if cd[k] ~= nil and tonumber(cd[k]) ~= v then return repairSkip(R, k .. " cooldown " .. tostring(cd[k]) .. ", logged " .. v) end end
            for k, v in pairs(R.att) do att[k] = (v > 0) and v or nil end
            for _, k in ipairs(R.cd) do cd[k] = nil end
            card.dnd_att, card.dnd_cd = att, cd
            if R.trust ~= 0 then
                if A.AdjustTrust then A.AdjustTrust(card, R.trust) else card.trust = (tonumber(card.trust) or 0) + R.trust end
            end
            for _, f in ipairs(R.facts) do if A.AddCardFact then A.AddCardFact(card, f, "game_observed", 12, "relationship") end end
            card.repair886 = true
            log("REPAIR " .. R.who .. " (" .. tostring(token) .. "): a mis-rolled check set right - " .. table.concat(R.facts, " | "))
            return true
        end
    end
    return false
end

-- ---------------------------------------------------------------- the turn's wrappers (aic_uix.lua calls only these)
-- a failure here falls back to the old reading for that turn, and says so (silent success is the house failure mode)
local function tm(ctx)
    local m = rawget(_G, "X4_Terminal_Menu")
    if m and m.currentContext and type(ctx) == "table" and tostring(m.currentContext.target) == tostring(ctx.target) then return m end
end
function A.TranscriptNote(ctx, text)
    local m = tm(ctx)
    if m then m.history = m.history or {}; table.insert(m.history, { role = "assistant", err = true, text = tostring(text) }) end
end
function A.DndClearPlate(ctx) local m = tm(ctx) if m then m.lastCheck = nil end end
-- #886 C6 what the code decided this conversation, for the episode memory (facts, not his choices)
function A.SessionGate(token, text)
    local ss = A._session
    if type(ss) == "table" and (token == nil or ss.token == token) then
        ss.gates = ss.gates or {}
        if #ss.gates < 8 then table.insert(ss.gates, tostring(text)) end
    end
end
function A.PromoTurnSafe(text, card, ctx)
    local ok, P = pcall(A.PromoTurn, text, card, ctx)
    if not ok then log("PROMO read FAILED - the old reading is used this turn: " .. tostring(P)) return nil end
    if P.grant or P.demote or P.asked or P.viaOffer then
        log("PROMO read: grant=" .. tostring(P.grant) .. " field=" .. tostring(P.field) .. " demote=" .. tostring(P.demote)
            .. " asked=" .. tostring(P.asked) .. " rank=" .. tostring(P.rank) .. " (his rank " .. tostring(P.base) .. ") ok=" .. tostring(P.ok)
            .. " how=" .. tostring(P.how) .. " why=" .. tostring(P.why) .. (P.viaOffer and " - the withheld promotion, overruled" or "")
            .. " | " .. tostring(text):sub(1, 120))
    end
    return P
end
function A.AttemptReadSafe(text, read, ctx, card)
    local ok, att = pcall(A.AttemptRead, text, read, ctx, card)
    if not ok then log("DND read FAILED - the old guards are used this turn: " .. tostring(att)) return nil end
    if type(read) == "table" then read.anchored = (att.cues.floorThreaten ~= nil) end
    local sh = {}
    for _, id in ipairs({ "persuade", "bribe", "threaten", "deceive", "poach" }) do if att.show[id] then sh[#sh + 1] = id end end
    log("DND " .. (att.non and ("dice withheld - " .. (A.ATTEMPT_KIND[att.non] or att.non))
        or ("this line could be: " .. table.concat(sh, ", "))) .. " | " .. tostring(text):sub(1, 100))
    return att
end
-- the guard after the reply, with its log lines and its one spend (the roll he was shown)
function A.DndGroundTurn(ci, words, text, ctx, card, dnd, felt)
    local att = ctx and ctx._att
    ci = tostring(ci or "")
    if att and att.declared and A.AttemptDeclaredOut then local d = A.AttemptDeclaredOut(att, ci); if d then ctx._dndDrop = nil; return d end end   -- CLAUDE INTENT-1 (AGENT-WAYS hook): the button is the attempt
    local out, why, shown = A.DndGroundIntent(ci, words, text, att, felt)
    ctx._dndDrop = nil
    if ci ~= "" and out == "" then
        log("DND " .. ci .. " check DROPPED - " .. tostring(why))
        if shown and type(dnd) == "table" and type(card) == "table" then card.dnd_n = dnd.n end   -- the roll he was shown is spent; nothing else is
        A.DndClearPlate(ctx)
        ctx._dndDrop = { intent = ci, why = why }
    elseif out ~= "" then
        log("DND " .. out .. " check GROUNDED - " .. tostring(why))
    end
    if out == "" then
        local fi, fwhy = A.DndFloorIntent(att, felt, card)
        if fi == "threaten" then log("DND threaten check by the floor - the model did not declare it (" .. tostring(fwhy) .. ")")
        elseif fi then log("DND " .. fi .. " check by the floor - " .. tostring(fwhy)) end
        out = fi or ""
    end
    if A.BluffForce then out = A.BluffForce(out, att, ctx) end   -- SPEC-BLUFF-01 G1 a claimed authority is always the deceive check
    return out
end
local function hasRankOrder(olist)
    for _, st in ipairs(olist or {}) do
        local v = type(st) == "table" and tostring(st.verb or ""):lower() or ""
        if v == "promote" or v == "demote" then return true end
    end
    return false
end
-- his answer to the promotion this turn -> the order list (an order added when he accepted and left it out; dropped when his
-- answer and his order disagree). A decline is recorded only when he said it; no clear answer holds, and says so.
-- #886 review: why the records did not take a promotion. me = his own memory (first person), else the commander's note
function A.PromoWithheldWhy(P, me)
    if P.why == "cap" then return "a field promotion goes one rank at a time - the most is Acting " .. titleOf(P.capTo) end
    if P.why == "acting" then return (me and "I am still acting in my" or "he is still acting in his") .. " present rank" end
    if P.why == "barred" then return (me and "by order of the Commander-in-Chief I am" or "he is") .. " barred from promotion until service day " .. tostring(P.barUntil) end
    if P.why == "pending" then return (me and "my" or "his") .. " service record is still being read" end
    if P.why == "vacancy" then return table.concat(P.miss or {}, "; ") end
    return "regulations require " .. table.concat(P.miss or {}, "; ")
end
-- #886 review (laws D2): a withheld promotion he answered with NO promote order still reaches the receipt and the transcript
-- (only ApplyRankGate set the receipt, and only when a rank order came back: "Lieutenant Commander reporting for duty" went out)
function A.PromoWithheldNote(ctx, card, P)
    local R = P.title or titleOf(P.rank)
    local why = A.PromoWithheldWhy(P)
    ctx._withheldX = ctx._withheldX or {}
    table.insert(ctx._withheldX, { kind = P.why, rank = P.rank, title = R, miss = P.miss, hint = P.hint, capTo = P.capTo })
    log("AIC RANK " .. tostring(ctx.target or "officer") .. " -> " .. tostring(P.rank) .. " WITHHELD (" .. tostring(P.why) .. "), no promote order in his reply: " .. why)
    A.TranscriptNote(ctx, "[Promotion to " .. R .. " withheld - " .. why .. (P.hint and (" (a field promotion would make him Acting " .. titleOf(P.hint) .. ")") or "") .. ".]")
    if P.why ~= "pending" then   -- a record still being read is a moment, not a fact of his career
        if A.AddCardFact then A.AddCardFact(card, "[regulations] the commander promoted me to " .. R .. "; the Fleet's records did not take it - "
            .. A.PromoWithheldWhy(P, true) .. (P.hint and (" (a field promotion would make me Acting " .. titleOf(P.hint) .. ")") or ""), "game_observed", 10, "career") end
        A.SessionGate(A.ResolveNpcToken and A.ResolveNpcToken(ctx) or nil, "the Fleet's records withheld my promotion to " .. R .. " (" .. A.PromoWithheldWhy(P, true) .. ")")
    end
end
-- A rejected player-only office needs a receipt even when the model obeys NO promote order.
-- It is a current-turn disposition only, never a rank/office grant or a personal refusal.
function A.PromoOfficeHeld(ctx, card, target)
    local P = type(ctx) == "table" and ctx._promo or nil
    if type(ctx) ~= "table" or tostring(ctx.real_facid or "") ~= "player" then return false end
    local current = type(P) == "table" and P.why == "playeroffice" and P.text == ctx._said
    if not current and not (target and A.RankIsPlayerOffice and A.RankIsPlayerOffice(target)) then return false end
    if type(card) == "table" and not card.promoOfficeDenied then
        card.promoOfficeDenied = true
        if A.AddCardFact then A.AddCardFact(card, "[records] I was not appointed Commander-in-Chief; that office belongs to the player alone. My authority follows my recorded commission and actual post.", "game_observed", 10, "career") end
    end
    ctx._withheldX = ctx._withheldX or {}
    for _, it in ipairs(ctx._withheldX) do if it.kind == "playeroffice" then return false end end
    ctx._withheldX[#ctx._withheldX + 1] = { kind = "playeroffice", title = "Commander-in-Chief" }
    return true
end
local function officeFromReply(ctx, card, obj)
    local P = type(ctx) == "table" and ctx._promo or nil
    local officeClaim = type(ctx) == "table" and tostring(ctx.real_facid or "") == "player"
        and A.PromoOfficeReplyClaims(type(obj) == "table" and obj.reply or nil,
            (type(card) == "table" and card.promoOfficeDenied)
                or (type(P) == "table" and P.text == ctx._said and (P.why == "playeroffice" or P.grant)))
    if officeClaim and A.PromoOfficeHeld(ctx, card, "Commander-in-Chief") then
        A.TranscriptNote(ctx, A.ReceiptPromoNote({ kind = "playeroffice" }))
    end
end
function A.PromoApplyAnswer(ctx, card, olist, obj)
    local P = type(ctx) == "table" and ctx._promo or nil
    officeFromReply(ctx, card, obj)
    if type(P) ~= "table" then return olist end
    if P.meritOnly ~= nil and (P.meritOnly ~= (A.CareerGatesOn ~= nil and not A.CareerGatesOn())
        or (P.waived == true) ~= (A.PROMO_GATE == false)) then
        -- A reply may arrive after the player changes promotion policy.
        P = A.PromoTurn(P.text, card, ctx, true)
        ctx._promo = P
    end
    if (P.why == "ncm" or P.why == "civilian") and not hasRankOrder(olist) then
        local item = { kind = P.why }
        ctx._withheldX = ctx._withheldX or {}
        table.insert(ctx._withheldX, item)
        A.TranscriptNote(ctx, A.ReceiptPromoNote(item))
        return olist
    end
    if P.why == "playeroffice" and not hasRankOrder(olist) then
        if A.PromoOfficeHeld(ctx, card) then A.TranscriptNote(ctx, A.ReceiptPromoNote({ kind = "playeroffice" })) end
        return olist
    end
    -- #886 review (laws D4): the commander's reduction stands on his words; the model's order is only its record
    if P.demote and P.ok and not hasRankOrder(olist) then
        olist = olist or {}
        table.insert(olist, { verb = "demote", rank = P.rank, _byWords = true })
        log("DEMOTE recorded from the commander's words - the order itself was missing")
        return olist
    end
    if P.grant and not P.ok and P.why and P.why ~= "same" and P.why ~= "notabove" and not hasRankOrder(olist) then
        A.PromoWithheldNote(ctx, card, P)
        return olist
    end
    if not (P.grant and P.ok) then return olist end
    local who = tostring(ctx.target or "officer")
    local reply = type(obj) == "table" and obj.reply or nil
    local ans, src = A.PromoAnswer(type(obj) == "table" and obj.promotion or nil, reply)
    local kind = (P.how == "acting") and "field promotion" or "promotion"
    if hasRankOrder(olist) then
        if ans == "decline" then   -- #886 review (laws D3): his own "I must decline" outweighs a stray promote order (K2)
            local keep = {}
            for _, st in ipairs(olist) do
                local v = type(st) == "table" and tostring(st.verb or ""):lower() or ""
                if v ~= "promote" and v ~= "demote" then keep[#keep + 1] = st end
            end
            log("PROMOTE HELD - his answer (" .. tostring(src) .. ") says decline and his orders say promote; nothing recorded")
            A.TranscriptNote(ctx, "[Fleet Personnel: the " .. kind .. " to " .. tostring(P.title) .. " is not recorded - his answer was unclear. Repeat it to have it recorded.]")
            return keep
        end
        return olist
    end
    if ans == "accept" then
        olist = olist or {}
        table.insert(olist, { verb = "promote", rank = P.rank, _byAnswer = src })
        log("PROMOTE recorded on his answer (" .. tostring(src) .. ") - the order itself was missing")
    elseif ans == "decline" then
        log("AIC RANK " .. who .. " DECLINED the " .. kind .. " to " .. tostring(P.title) .. " (his choice, " .. tostring(src) .. ")")
        if A.AddCardFact then A.AddCardFact(card, "[promotion] I declined the commander's " .. kind .. " to " .. tostring(P.title), "game_observed", 10, "career") end
        A.SessionGate(A.ResolveNpcToken and A.ResolveNpcToken(ctx) or nil, "I declined the " .. kind .. " to " .. tostring(P.title) .. " - my own choice")
        -- #886b his choice stands - but not on a false fact: a field promotion is what the regulations allow
        local premise = (P.how == "acting") and (A.PromoFalseFieldClaim(reply) or A.PromoRegsReason(reply)) or nil
        if premise then
            log("DECLINE on a false premise (\"" .. tostring(premise) .. "\"): the regulations allow a field promotion - the offer stays open")
            if A.AddCardFact then A.AddCardFact(card, "[records] the regulations allow the commander's field promotion; it would make me Acting " .. tostring(P.title), "game_observed", 10, "career") end
            if type(card) == "table" then card.promoOffer = { r = P.rank, left = A.PROMO_OFFER_TURNS } end
            A.TranscriptNote(ctx, "[Fleet Personnel: the regulations allow a field promotion - he would serve as Acting " .. tostring(P.title)
                .. ". He declined on the regulations; repeat the order if you insist.]")
        end
    else
        log("PROMOTE HELD - no clear answer to the " .. kind .. " to " .. tostring(P.title) .. " (" .. tostring(src) .. "); nothing recorded")
        if P.how == "acting" and A.PromoFalseFieldClaim(reply) and A.AddCardFact then
            A.AddCardFact(card, "[records] the regulations allow the commander's field promotion; it would make me Acting " .. tostring(P.title), "game_observed", 10, "career")
        end
        A.TranscriptNote(ctx, "[Fleet Personnel: the " .. kind .. " to " .. tostring(P.title) .. " is not recorded - he gave no clear answer. Repeat it to have it recorded.]")
    end
    return olist
end
-- #886 review (laws D5): a FAIL on the dice blocks the turn's orders - never the commander's own act on his rank (#885). His
-- "promotion" answer still decides; a rank that WAS the bargain ("... if the inspector hears nothing") fails with it, and says so.
function A.PromoOnBlockedTurn(ctx, card, raw)
    local J = rawget(_G, "json")
    local okj, obj = false, nil
    if J and J.decode then okj, obj = pcall(J.decode, raw) end
    obj = (okj and type(obj) == "table") and obj or nil
    officeFromReply(ctx, card, obj) -- the failed roll does not make a forbidden office claim true
    local P = type(ctx) == "table" and ctx._promo or nil
    if type(P) ~= "table" or P.text ~= ctx._said or not (P.grant or P.demote) then return false end
    if P.exch then
        if P.grant then
            log("PROMO on a blocked turn: the promotion to " .. tostring(P.title) .. " was the bargain - not recorded")
            A.TranscriptNote(ctx, "[Fleet Personnel: the promotion to " .. tostring(P.title) .. " is not recorded - the bargain it was tied to failed.]")
        end
        return false
    end
    local ol = {}
    for _, st in ipairs((obj and type(obj.orders) == "table") and obj.orders or {}) do
        local v = type(st) == "table" and tostring(st.verb or ""):lower() or ""
        if v == "promote" or v == "demote" then ol[#ol + 1] = st end
    end
    ol = A.PromoApplyAnswer(ctx, card, ol, obj)
    if A.ApplyRankGate and type(ol) == "table" and #ol > 0 then
        local _, _, notes = A.ApplyRankGate(ol, ctx, card, true)
        for _, nt in ipairs(notes or {}) do
            A.TranscriptNote(ctx, "[" .. tostring(nt) .. ".]")
            if tostring(nt):find(" withheld - ", 1, true) then ctx._withheld = ctx._withheld or {}; table.insert(ctx._withheld, nt) end
        end
    end
    log("PROMO on a blocked turn: the dice blocked his orders, not the commander's act on his rank")
    return true
end
-- a line that asks about promotion, decorations or the regulations (the criteria block rides it)
local CRIT_W = C({ "promot*", "decorat*", "medal*", "criteria", "criterion", "requirement*", "require*", "qualif*", "regulation*",
    "commendation*", "comet", "award*", "ribbon*", "eligib*", "insignia", "next rank" })
function A.PromoCriteriaAsked(said)
    local n = A.PhraseNorm(said)
    if not Hit(n, CRIT_W, false) then return false end
    return A.InfoRequest(said, true) or (n:find("%?") ~= nil)
end
-- the reply-side wrapper: a plain line answered as if he had been pressed is asked ONCE to answer the line (one chain with the receipts)
function A.DndReanswerWrap(att, token, who, onReply)
    return function(ok, text, ...)
        local cue = ok and A.DndNeedsReanswer(att, text) or nil
        if not cue or not A.SendDirect then return onReply(ok, text, ...) end
        log("DND reply answered " .. (A.ATTEMPT_KIND[att.non] or tostring(att.non)) .. " as if pressed (\"" .. tostring(cue) .. "\") - asking " .. tostring(who) .. " once to answer the line")
        A.SendDirect({ { role = "system", content = A.DndReanswerPrompt(who, text, att) } }, { max_tokens = 400, role = "upkeep", cat = "conv" }, function(ok2, re)   -- CODEX LAYERS-1 P2
            local txt = ok2 and A.ReceiptRewriteOk and A.ReceiptRewriteOk(re) or nil
            if txt and not A.DndNeedsReanswer(att, txt) then
                if A.ReceiptStoreSaid then A.ReceiptStoreSaid(token, text, txt) end
                log("DND re-answered - the line, as it stands")
                return onReply(true, txt)
            end
            log("DND re-answer unusable - his first answer stands")
            return onReply(ok, text)
        end)
    end
end

log("aic_phrase.lua loaded")

