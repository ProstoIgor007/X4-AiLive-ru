-- aic_recall.lua - SPEC-912 PHASE 4 (P4a) HYBRID MEMORY RECALL (contract 11 Phase 4: "true hybrid lexical/vector capability ...
-- recency/validity, dedup against recent dialogue"; 9.2: "keyed entity/ID, BM25 for exact names ... semantic embedding where
-- available ... fuse rankings by RRF"). Reconcile: Notion "SPEC-912 Phase 4 - RECONCILE: memory recall, measured".
--
-- The recall it improves (aic_uix.lua SemanticRecall, #226/#489): cosine for the memories that have a vector, and for the rest
-- word overlap x 0.1 - two scales in one sort. Only 8 new memories are embedded a turn, so a card with a backlog (Long memory
-- KEYWORD, a resting embedder, the catch-up after an embedding-model change) is partly unembedded, and an unembedded memory
-- almost never won whatever it said; exact names (a ship, an officer) counted no more than any word. (Live, a healthy
-- embedder keeps up: 144 of 152 recalls in one session had nothing waiting - there SHARP ties the old order on the bank.)
-- HYBRID scores every memory twice - by meaning (cosine, where it has a vector) and by words (a BM25-style score over the card:
-- rare words weigh more, a name the line and the memory share weighs most) - puts both on one scale (standard scores within the
-- card) and adds them, the words lightly; a memory with no vector yet is ranked by its words alone instead of sinking. Weight
-- and recency break near-ties; of two memories of one matter the newer comes first; one already in the dialogue is not repeated.
-- Measured before it was wired (tools/memeval.py: 48 memories, 45 labelled lines, real Player2 embeddings). Rank fusion (RRF)
-- was tried first and LOST to plain cosine with every memory embedded (Hit@3 84% vs 96%) - ranks throw away how strong a match
-- is. This one ties it there (96%) and wins where the old scorer broke: half embedded 84% vs 53%, words only 62% vs 58%.
-- SETTINGS: SOCIAL > MEMORY "How memories are recalled" (RECALL.hybrid): AS BEFORE (byte for byte) / HYBRID.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][RECALL] " .. tostring(m)) end end

A.RECALL = A.RECALL or {}
if A.RECALL.hybrid == nil then A.RECALL.hybrid = true end
A.RECALL.LEX = A.RECALL.LEX or 0.1               -- his words, weighed against the meaning (standard scores; tuned on half the
                                                 -- labelled lines: 0.25+ let a weak overlap beat a clear meaning, 0-0.1 never did)
A.RECALL.LEX_ALONE = A.RECALL.LEX_ALONE or 1.0   -- a memory with no vector yet: its words alone
A.RECALL.NAME = A.RECALL.NAME or 2.0             -- a shared name counts as this many rare words
A.RECALL.SAME = A.RECALL.SAME or 0.85            -- two memories this close in meaning are one matter (measured: 0.91 a debt and
                                                 -- the debt paid; unrelated memories of one captain top out at 0.70)
A.RECALL.SAME_WORDS = A.RECALL.SAME_WORDS or 0.5 -- ...or, without vectors, this share of their words
A.RECALL.COS_FLOOR = A.RECALL.COS_FLOOR or { 0.30, 0.22, 0.15 }   -- RAG-GATE-1 abstain floor by recall focus (STRICT/NORMAL/LOOSE)

local STOP = {}
for w in ("the and that this with from your you have what when where about there their they them were been will would could should "
          .. "into over just like than then very also some more most such only even ever still back after before again much many "
          .. "here him his her she did does done had has was are not any all our out who how why"):gmatch("%a+") do STOP[w] = true end

-- the words of a text: lowercased, 3+ letters, simple stems (plurals, -ed, -ing) so "rescued"/"rescue", "ships"/"ship" meet
local function stem(w)
    if #w > 5 and w:sub(-3) == "ing" then return w:sub(1, -4) end
    if #w > 4 and w:sub(-2) == "ed" then return w:sub(1, -3) end
    if #w > 4 and w:sub(-2) == "es" then return w:sub(1, -3) end
    if #w > 3 and w:sub(-1) == "s" and w:sub(-2) ~= "ss" then return w:sub(1, -2) end
    return w
end
function A.RecallWords(text)
    local out = {}
    for w in tostring(text or ""):lower():gmatch("%a%a%a+") do
        if not STOP[w] then out[stem(w)] = true end
    end
    return out
end
-- the names in a text: capitalised words that are not the first word of a sentence ("Erebus", "Kade", "Profit Seeker")
function A.RecallNames(text)
    local out, prevEnd = {}, true
    for tok in tostring(text or ""):gmatch("%S+") do
        local w = tok:gsub("^[%p]+", ""):gsub("[%p]+$", "")
        if w:match("^%u%l+") and not prevEnd and #w >= 3 then out[w:lower()] = true end
        prevEnd = tok:match("[%.!%?]$") ~= nil
    end
    return out
end

-- pure: the K most relevant tier-visible important memories, best first (the SemanticRecall contract: texts)
--   card.imp = { { t, i (weight), d (hour), g (gate) } }; vecCard.vecs[VecKey(t)] = quantized vector (may be partial or absent)
--   recent: optional list of recent dialogue texts - a memory said there is not repeated
function A.HybridRecall(card, tier, vecCard, queryVec, queryText, k, recent)
    k = k or 6
    local pool = {}
    for _, m in ipairs((card and card.imp) or {}) do
        if (tonumber(m.g) or 0) <= (tonumber(tier) or 0) then pool[#pool + 1] = m end
    end
    if #pool == 0 then return {} end
    -- dedup against the recent dialogue: a memory whose words are all already in it adds nothing
    local said = {}
    for _, r in ipairs(recent or {}) do for w in pairs(A.RecallWords(r)) do said[w] = true end end
    -- document frequency over the card (BM25-style idf)
    local df, words = {}, {}
    for i, m in ipairs(pool) do
        words[i] = A.RecallWords(m.t)
        for w in pairs(words[i]) do df[w] = (df[w] or 0) + 1 end
    end
    local N = #pool
    local q, qn = A.RecallWords(queryText), A.RecallNames(queryText)
    local lex, cos = {}, {}
    for i, m in ipairs(pool) do
        local s = 0
        for w in pairs(q) do
            if words[i][w] then s = s + math.log(1 + (N - df[w] + 0.5) / (df[w] + 0.5)) end
        end
        local mn = A.RecallNames(m.t)
        for n in pairs(qn) do if mn[n] or words[i][stem(n)] then s = s + A.RECALL.NAME * math.log(1 + N) end end
        lex[i] = s
        if queryVec and vecCard and type(vecCard.vecs) == "table" and A.VecKey then
            local qv = vecCard.vecs[A.VecKey(m.t)]
            if qv then cos[i] = A.Cosine(queryVec, A.DequantizeVec(qv)) end
        end
    end
    -- each list on one scale: standard scores within this card for this line (a ranks-only fusion was measured and lost to
    -- plain cosine when every memory has a vector - a weak word overlap took a rank as good as a strong one)
    local function z(scores)
        local n, sum, sq = 0, 0, 0
        for _, v in pairs(scores) do n = n + 1; sum = sum + v; sq = sq + v * v end
        if n < 2 then return {} end
        local mean = sum / n
        local sd = math.sqrt(math.max(sq / n - mean * mean, 0))
        local out = {}
        for i, v in pairs(scores) do out[i] = sd > 1e-9 and (v - mean) / sd or 0 end
        return out
    end
    local zc, zl = z(cos), z(lex)
    local W, WL = A.RECALL.LEX, A.RECALL.LEX_ALONE
    local newest = 0
    for _, m in ipairs(pool) do newest = math.max(newest, tonumber(m.d) or 0) end
    local scored = {}
    -- RAG-GATE-1 (review agent 2026-11-17): standard scores rank within the card, so SOME memory always came first - three
    -- unrelated memories filled the three slots of a zero-overlap line, and a sentence already in the dialogue came back as the
    -- only candidate. A memory now has to EARN a slot: a shared word or name, or a cosine at this floor (by SETTINGS > SOCIAL
    -- "Recall focus", aic_history.lua RecallFocus: STRICT / NORMAL / LOOSE). Short memory lines sit lower than archive chunks:
    -- swept on the labelled set (tools/memeval.py), NORMAL 0.22 keeps Hit@3 96% / MRR 0.898 with every memory embedded where
    -- the archive's 0.30 lost 9 points; text-embedding-3-small puts unrelated lines near 0.10-0.25. One already said in the
    -- dialogue is not recalled at all. None qualifying = abstain.
    local cosFloor = A.RECALL.COS_FLOOR[(A.RecallFocus and A.RecallFocus()) or 2] or 0.25
    local abstained, repeatedOut = 0, 0
    for i, m in ipairs(pool) do
        -- meaning where he has the vector, his words weighed in; a memory with no vector yet is ranked by its words alone
        -- (zc 0 = the card's average meaning), so the newest memories - the ones still waiting for a vector - can be recalled
        local s
        if zc[i] then s = zc[i] + W * (zl[i] or 0) else s = WL * (zl[i] or 0) end
        s = s + 0.01 * (tonumber(m.i) or 0) + 0.001 * math.max(0, 100 - (newest - (tonumber(m.d) or 0)))   -- near-ties
        local fresh = false
        for w in pairs(words[i]) do if not said[w] then fresh = true; break end end
        local earned = (lex[i] or 0) > 0 or (cos[i] ~= nil and cos[i] >= cosFloor)
        if not fresh and next(words[i]) then repeatedOut = repeatedOut + 1
        elseif not earned then abstained = abstained + 1
        else scored[#scored + 1] = { t = m.t, s = s, i = i, d = tonumber(m.d) or 0 } end
    end
    -- the same matter told twice (the debt, then the debt paid): the newer one first, the older right behind it
    local function same(a, b)
        local va = vecCard and type(vecCard.vecs) == "table" and A.VecKey and vecCard.vecs[A.VecKey(pool[a].t)]
        local vb = va and vecCard.vecs[A.VecKey(pool[b].t)]
        if va and vb then return A.Cosine(A.DequantizeVec(va), A.DequantizeVec(vb)) >= A.RECALL.SAME end
        local inter, uni = 0, 0
        for w in pairs(words[a]) do uni = uni + 1; if words[b][w] then inter = inter + 1 end end
        for w in pairs(words[b]) do if not words[a][w] then uni = uni + 1 end end
        return uni > 0 and inter / uni >= A.RECALL.SAME_WORDS
    end
    table.sort(scored, function(a, b) return a.s > b.s end)
    -- RAG-GATE-1: an earned memory brings its NEWER account of the same matter even when that one shares no word with the line
    -- (no vectors: "Do I still owe you for the salvage?" earns 'owes for the salvage' but not 'the debt is paid' - recalling only
    -- the old one would have him say the player still owes). Not one already said in the dialogue.
    local inScored = {}
    for _, x in ipairs(scored) do inScored[x.i] = true end
    for x = 1, math.min(#scored, (k or 6) * 2) do
        for j, m in ipairs(pool) do
            if not inScored[j] and (tonumber(m.d) or 0) > scored[x].d and same(scored[x].i, j) then
                local fresh = false
                for w in pairs(words[j]) do if not said[w] then fresh = true; break end end
                if fresh or not next(words[j]) then
                    scored[#scored + 1] = { t = m.t, s = scored[x].s - 1e-6, i = j, d = tonumber(m.d) or 0 }
                    inScored[j] = true
                end
            end
        end
    end
    table.sort(scored, function(a, b) return a.s > b.s end)
    local newer = 0
    for x = 1, math.min(#scored, (k or 6) * 2) do
        for y = x + 1, math.min(#scored, (k or 6) * 2) do
            if scored[y].d > scored[x].d and same(scored[x].i, scored[y].i) then
                scored[y].s = scored[x].s + 1e-6
                newer = newer + 1
            end
        end
    end
    table.sort(scored, function(a, b) return a.s > b.s end)
    local out, nvec, byWords, repeated = {}, 0, 0, 0
    for _ in pairs(cos) do nvec = nvec + 1 end
    for i = 1, math.min(k, #scored) do
        out[#out + 1] = scored[i].t
        if not cos[scored[i].i] and (lex[scored[i].i] or 0) > 0 then byWords = byWords + 1 end
    end
    repeated = repeatedOut
    log("sharp recall: " .. #out .. " of " .. N .. " (vectors " .. nvec .. "), by words " .. byWords .. ", newer first " .. newer
        .. ", already said " .. repeated .. ", below the floor " .. abstained .. ((#out == 0) and " - ABSTAINED" or ""))
    return out
end

-- THE SWITCH. Every recall goes through AI_Influence.SemanticRecall (conversation, reports, plan reviews - #489 RecallFor), so
-- the switch sits there: AS BEFORE calls the old scorer untouched; HYBRID ranks with the new one, the recent dialogue being the
-- turns on his card (all of them go into the prompt).
local before = A.SemanticRecall
A._RecallAsBefore = before   -- the old scorer, for the gate's byte-for-byte check of OFF
if before then
    function A.SemanticRecall(card, tier, vecCard, queryVec, queryText, k)
        if not A.RECALL.hybrid then return before(card, tier, vecCard, queryVec, queryText, k) end
        local recent = {}
        for _, t in ipairs((type(card) == "table" and type(card.turns) == "table") and card.turns or {}) do
            recent[#recent + 1] = tostring(type(t) == "table" and t.text or "")
        end
        return A.HybridRecall(card, tier, vecCard, queryVec, queryText, k, recent)
    end
end

log("aic_recall.lua loaded")
